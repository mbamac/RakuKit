// The regex loop.
//
// A regex is ordinary code: a code object whose instructions are a mixture of
// regex instructions and others, run in an ordinary frame. A subrule is an
// ordinary call, a block of code inside a regex is ordinary instructions in
// the same frame. Nothing of a match lives on the native stack, so a grammar
// of any depth runs in the memory of the task and can be suspended like any
// other code.
//
// The main loop does not know the regex instructions. When it meets a word
// with the opcode `regex` it calls `executeRegex`, which runs that
// instruction and every regex instruction after it, and returns the address
// of the first instruction that is not one. The main loop continues there.
//
// The contract of `executeRegex`:
//
// - it works on the frame that is running: `regs` are its registers,
//   `consts` its constants. It does not enter or leave a frame and does not
//   change the top of the register segment;
// - it returns only at an instruction that is not a regex instruction. A
//   jump inside the regex code that lands on such an instruction returns
//   its address;
// - a match that fails is not an error: it is a jump, to wherever the code
//   handles the failure. `throw` is for errors of the program;
// - everything it keeps across an allocation lies in the registers of the
//   frame, which are roots. The backtracking stack (`task.pointee.backtrack`,
//   `backtrackCapacity` entries of `VMTask.backtrackEntryBytes`) holds
//   numbers only and is not scanned;
// - a loop that can run long without leaving this function counts its
//   backward jumps towards a safepoint (`safepoint()`), as the main loop
//   does.
//
// How a match runs. The registers of the frame are laid out as `RegexFrame`
// says. `rxEnter` leaves a first choice point that leads to the code
// returning the failure; from then on a part of the regex that does not
// match takes the last choice point back: the position is restored and the
// code continues where the choice point says. Because the first choice
// point is always there, failing needs no test for "nothing left". While
// the loop runs, the position and the top of the backtracking stack are
// local variables; they are written back to their registers whenever the
// loop gives control away.

extension Runtime {
	// Runs regex instructions from `start` on, see the contract above.
	@inline(never)
	mutating func executeRegex(
		_ task: UnsafeMutablePointer<VMTask>,
		_ start: UnsafePointer<UInt64>,
		_ regs: UnsafeMutablePointer<Value>,
		_ consts: UnsafePointer<Value>
	) throws(Raise) -> UnsafePointer<UInt64> {
		var pc = start
		let entries = task.pointee.backtrackEntries
		let capacity = task.pointee.backtrackCapacity
		// What is left until the next safepoint is carried from one run of
		// this loop to the next. A repetition whose body leaves the regex
		// instructions in every turn passes through here once per turn, and
		// a count that started afresh each time would never run out.
		var budget = Int(entries[0].count)
		if budget <= 0 {
			budget = safepointInterval
		}

		// The state of the match. A frame that has run its prologue has it
		// in its registers; a frame that has not starts with `rxEnter`,
		// which sets it.
		var pos = 0
		var top = 0
		var codeBase = start
		var text = MatchTargetView(bytes: UnsafeRawPointer(start).assumingMemoryBound(to: UInt8.self), byteCount: 0, count: 0, offsets: nil)
		if regs[RegexFrame.codeBase].isInt {
			pos = Int(regs[RegexFrame.position].intValue)
			top = Int(regs[RegexFrame.top].intValue)
			codeBase = regexCodeBase(regs)
			text = heap.matchTargetView(regs[RegexFrame.target].ref)
		}

		while true {
			let word = pc.pointee
			if !Instruction.isRegex(word) {
				regs[RegexFrame.position] = .int(Int64(pos))
				regs[RegexFrame.top] = .int(Int64(top))
				// Whatever runs next and starts a match of its own finds
				// the free part of the stack here.
				entries[0].resume = Int32(truncatingIfNeeded: top)
				entries[0].count = Int32(clamping: budget)
				return pc
			}
			pc += 1
			var matched = true

			switch RegexOpcode.decode(word) {
			case .rxEnter:
				var subject = regs[RegexFrame.target]
				if heap.isList(subject) {
					// The registers of a frame that stopped with ways to
					// match left: this frame takes its place and goes on
					// with the next way, at its last choice point.
					let record = task.pointee.frames[task.pointee.frameCount - 1]
					guard restoreRegexFrame(subject, regs, registerCount: Int(record.limit) - Int(record.base)) else {
						throw regexCalledWrongly()
					}
					text = heap.matchTargetView(regs[RegexFrame.target].ref)
					pos = Int(regs[RegexFrame.position].intValue)
					top = Int(regs[RegexFrame.top].intValue)
					codeBase = pc - 1
					regs[RegexFrame.codeBase] = .int(Int64(Int(bitPattern: codeBase)))
					matched = false
					break
				}
				if Instruction.a(word) != 0 {
					// A method: the match in progress it was called on
					// gives the text and the position.
					try enterRegexMethod(regs)
					subject = regs[RegexFrame.target]
				}
				if !(heap.isMatchTarget(subject) && regs[RegexFrame.position].isInt && regs[RegexFrame.flags].isInt) {
					// A regex that is no method may have been added to a
					// grammar as one: called on a match in progress, it
					// takes the text and the position from it the way a
					// method does.
					guard Instruction.a(word) == 0, try enterRegexOnCursor(regs) else {
						throw regexCalledWrongly()
					}
					subject = regs[RegexFrame.target]
				}
				text = heap.matchTargetView(subject.ref)
				pos = Int(regs[RegexFrame.position].intValue)
				guard pos >= 0 && pos <= text.count else {
					throw regexCalledWrongly()
				}
				codeBase = pc - 1
				let base = max(Int(entries[0].resume), 1)
				if base >= capacity {
					throw backtrackExhausted()
				}
				entries[base] = .choice(resume: (pc + Instruction.signedWide(word)) - codeBase, pos: pos)
				top = base + 1
				regs[RegexFrame.from] = .int(Int64(pos))
				regs[RegexFrame.base] = .int(Int64(base))
				regs[RegexFrame.codeBase] = .int(Int64(Int(bitPattern: codeBase)))

			case .rxScan:
				if regs[RegexFrame.flags].intValue & RegexCallFlags.scan != 0 {
					if top >= capacity {
						throw backtrackExhausted()
					}
					entries[top] = .choice(resume: (pc + Instruction.signedWide(word)) - codeBase, pos: pos)
					top += 1
				}

			case .rxAdvance:
				// The position is the start that has just failed.
				if pos < text.count {
					pos += 1
					regs[RegexFrame.from] = .int(Int64(pos))
				} else {
					matched = false
				}

			case .rxLiteral:
				let literal = heap.bytes(of: consts[Instruction.wide(word)].ref)
				let length = literal.count - 4
				let end = pos + Int(literal.load(as: UInt32.self))
				let first = text.byteOffset(pos)
				// The literal has to end where a grapheme ends, which also
				// keeps the comparison inside the text.
				if end > text.count || text.byteOffset(end) != first + length {
					matched = false
				} else {
					var index = 0
					while index < length {
						if text.bytes[first + index] != literal.load(fromByteOffset: 4 + index, as: UInt8.self) {
							matched = false
							break
						}
						index += 1
					}
					if matched {
						pos = end
					}
				}

			case .rxClass:
				guard let code = RegexClassCode(rawValue: UInt8(truncatingIfNeeded: Instruction.a(word))) else {
					throw malformedRegexCode()
				}
				let negated = Instruction.b(word) != 0
				if pos < text.count && RegexClasses.contains(code, text.scalar(at: pos)) != negated {
					pos += 1
				} else {
					matched = false
				}

			case .rxAnchor:
				guard let code = RegexAnchorCode(rawValue: UInt8(truncatingIfNeeded: Instruction.a(word))) else {
					throw malformedRegexCode()
				}
				switch code {
				case .startOfString:
					matched = pos == 0
				case .endOfString:
					matched = pos == text.count
				case .startOfLine:
					matched = pos == 0 || (pos < text.count && text.isMember(.newline, at: pos - 1))
				case .endOfLine:
					// The end of the text is the end of a line unless a
					// line end stands right in front of it: that line has
					// ended already.
					matched = text.isMember(.newline, at: pos)
						|| (pos == text.count && !text.isMember(.newline, at: pos - 1))
				case .leftWordBoundary:
					matched = !text.isMember(.word, at: pos - 1) && text.isMember(.word, at: pos)
				case .rightWordBoundary:
					matched = text.isMember(.word, at: pos - 1) && !text.isMember(.word, at: pos)
				case .wordBoundary:
					matched = text.isMember(.word, at: pos - 1) != text.isMember(.word, at: pos)
				case .notWordBoundary:
					matched = text.isMember(.word, at: pos - 1) == text.isMember(.word, at: pos)
				}

			case .rxSplit:
				if top >= capacity {
					throw backtrackExhausted()
				}
				entries[top] = .choice(resume: (pc + Instruction.signedWide(word)) - codeBase, pos: pos)
				top += 1

			case .rxFail:
				matched = false

			case .rxLoopCheck:
				// The last choice point was left when this turn of the
				// repetition began; captures made since lie above it.
				var index = top - 1
				while entries[index].resume < 0 {
					index -= 1
				}
				matched = Int(entries[index].pos) != pos

			case .rxBuiltinRule:
				let operand = Instruction.a(word)
				guard let rule = RegexRuleCode(rawValue: UInt8(truncatingIfNeeded: operand)),
					let binding = RegexBindingCode(rawValue: (operand >> 8) & 0xF)
				else {
					throw malformedRegexCode()
				}
				// Where the rule would end; negative when it does not match.
				var end = -1
				switch rule {
				case .ident:
					if text.isMember(.alpha, at: pos) {
						end = pos + 1
						while text.isMember(.word, at: end) {
							end += 1
						}
					}
				case .ws:
					if !(text.isMember(.word, at: pos - 1) && text.isMember(.word, at: pos)) {
						end = pos
						while text.isMember(.space, at: end) {
							end += 1
						}
					}
				case .wb:
					if text.isMember(.word, at: pos - 1) != text.isMember(.word, at: pos) {
						end = pos
					}
				case .ww:
					if text.isMember(.word, at: pos - 1) && text.isMember(.word, at: pos) {
						end = pos
					}
				case .same:
					if pos > 0 && pos < text.count && text.scalar(at: pos - 1) == text.scalar(at: pos) {
						end = pos
					}
				default:
					if text.isMember(rule.characterClass, at: pos) {
						end = pos + 1
					}
				}
				switch binding {
				case .lookahead:
					matched = end >= 0
				case .negatedLookahead:
					matched = end < 0
				case .nonCapturing:
					if end >= 0 {
						pos = end
					} else {
						matched = false
					}
				case .capture:
					if end >= 0 {
						if top >= capacity {
							throw backtrackExhausted()
						}
						let isList = operand & RegexBindingCode.listFlag != 0
						entries[top] = .capture(name: Instruction.wide(word) * 2 + (isList ? 1 : 0), from: pos, to: end)
						top += 1
						regs[RegexFrame.flags] = .int(regs[RegexFrame.flags].intValue | RegexCallFlags.capturing)
						pos = end
					} else {
						matched = false
					}
				}

			case .rxPass:
				let base = Int(regs[RegexFrame.base].intValue)
				regs[RegexFrame.position] = .int(Int64(pos))
				regs[RegexFrame.result] = makeMatchResult(
					regs, consts, entries, base: base, top: top, to: pos, table: Instruction.a(word))
				if regs[RegexFrame.flags].intValue & RegexCallFlags.resumable != 0
					&& BacktrackEntry.hasChoice(in: entries, above: base, below: top)
				{
					// The caller can come back for the other ways to
					// match: the choice points stay, and the registers
					// go with the result.
					regs[RegexFrame.top] = .int(Int64(top))
					suspendRegexFrame(task, regs)
				} else {
					// The choice points of a regex that has matched are given up.
					top = base
				}

			case .rxPassResult:
				let base = Int(regs[RegexFrame.base].intValue)
				regs[RegexFrame.position] = .int(Int64(pos))
				regs[RegexFrame.result] = heap.decont(regs[Instruction.a(word)])
				if Instruction.b(word) != 0 {
					// The choice among candidates is over with the first
					// one that matched: the others, which lie right above
					// the base, are not tried any more. Their entries
					// stay in place, as entries that are no choice.
					var index = base + 1
					while index + 1 < top && entries[index].resume == BacktrackEntry.candidateMark
						&& entries[index + 1].resume >= 0
					{
						entries[index + 1] = .record(BacktrackEntry.candidateMark, pos: 0)
						index += 2
					}
				}
				if regs[RegexFrame.flags].intValue & RegexCallFlags.resumable != 0
					&& BacktrackEntry.hasChoice(in: entries, above: base, below: top)
				{
					regs[RegexFrame.top] = .int(Int64(top))
					suspendRegexFrame(task, regs)
				} else {
					top = base
				}

			case .rxJump:
				let offset = Instruction.signedWide(word)
				pc += offset
				if offset < 0 {
					budget -= 1
					if budget <= 0 {
						budget = safepoint()
					}
				}

			case .rxLiteralFold:
				let flags = Instruction.a(word)
				let end = RegexClasses.foldedEnd(
					text, at: pos, literal: heap.bytes(of: consts[Instruction.wide(word)].ref),
					ignoresCase: flags & 1 != 0, ignoresMarks: flags & 2 != 0)
				if end >= 0 {
					pos = end
				} else {
					matched = false
				}

			case .rxCharClass:
				let program = heap.bytes(of: consts[Instruction.wide(word)].ref)
				let flags = Instruction.a(word)
				if pos < text.count {
					let first = text.byteOffset(pos)
					matched = RegexClasses.programHolds(
						program, text.bytes + first, text.byteOffset(pos + 1) - first,
						ignoresCase: flags & 1 != 0, ignoresMarks: flags & 2 != 0)
					if matched {
						pos += 1
					}
				} else {
					matched = false
				}

			case .rxCapture:
				let operand = Instruction.a(word)
				guard let event = RegexCaptureEvent(rawValue: operand & 0xFF) else {
					throw malformedRegexCode()
				}
				let kind: Int32
				switch event {
				case .groupOpen: kind = BacktrackEntry.groupOpenMark
				case .groupClose: kind = BacktrackEntry.groupCloseMark
				case .aliasOpen: kind = BacktrackEntry.aliasOpenMark
				case .aliasClose: kind = BacktrackEntry.aliasCloseMark
				case .matchFrom: kind = BacktrackEntry.matchFromMark
				case .matchTo: kind = BacktrackEntry.matchToMark
				}
				if top >= capacity {
					throw backtrackExhausted()
				}
				let key = Instruction.wide(word) * 2 + (operand & RegexCaptureEvent.listFlag != 0 ? 1 : 0)
				entries[top] = .record(kind, pos: pos, caps: key)
				top += 1
				regs[RegexFrame.flags] = .int(regs[RegexFrame.flags].intValue | RegexCallFlags.capturing)

			case .rxCaptureTable:
				// The entry on top is the capture that has just been opened.
				entries[top - 1].count = Int32(truncatingIfNeeded: Instruction.wide(word))

			case .rxMark:
				if top >= capacity {
					throw backtrackExhausted()
				}
				entries[top] = .record(BacktrackEntry.positionMark, pos: pos, caps: Instruction.signedWide(word))
				top += 1

			case .rxCommit:
				let mark = BacktrackEntry.find(BacktrackEntry.positionMark, Instruction.signedWide(word), in: entries, below: top)
				guard mark > 0 else {
					throw malformedRegexCode()
				}
				// What is no choice point moves down over the choice points;
				// the order of what stays is kept.
				var write = Instruction.a(word) & 1 != 0 ? mark : mark + 1
				var read = mark + 1
				while read < top {
					let entry = entries[read]
					if entry.resume == BacktrackEntry.calleeOpenMark {
						// What a called regex left goes with the choice
						// point that led back into it.
						read = Int(entry.pos) + 1
						continue
					}
					if entry.resume < 0 {
						entries[write] = entry
						write += 1
					}
					read += 1
				}
				top = write

			case .rxRelease:
				let mark = BacktrackEntry.find(BacktrackEntry.positionMark, Instruction.signedWide(word), in: entries, below: top)
				guard mark > 0 else {
					throw malformedRegexCode()
				}
				let flags = Instruction.a(word)
				if flags & 1 != 0 {
					pos = Int(entries[mark].pos)
				}
				if flags & 2 != 0 {
					// The choice point under the mark leads to where the
					// pattern not matching is what was asked for; it goes too.
					top = mark - 1
					matched = false
				} else {
					top = mark
				}

			case .rxRestorePosition:
				let mark = BacktrackEntry.find(BacktrackEntry.positionMark, Instruction.signedWide(word), in: entries, below: top)
				guard mark > 0 else {
					throw malformedRegexCode()
				}
				pos = Int(entries[mark].pos)

			case .rxCheckPosition:
				let mark = BacktrackEntry.find(BacktrackEntry.positionMark, Instruction.signedWide(word), in: entries, below: top)
				guard mark > 0 else {
					throw malformedRegexCode()
				}
				matched = Int(entries[mark].pos) == pos

			case .rxStepBack:
				if pos > 0 {
					pos -= 1
				} else {
					matched = false
				}

			case .rxLoopInit:
				if top >= capacity {
					throw backtrackExhausted()
				}
				entries[top] = .record(BacktrackEntry.loopMark, pos: pos, count: 0, caps: Instruction.signedWide(word))
				top += 1

			case .rxLoopTest:
				let done = pc + Instruction.signedWide(word)
				let bounds = pc.pointee
				pc += 1
				let operand = Instruction.a(word)
				let loop = BacktrackEntry.find(BacktrackEntry.loopMark, operand & 0x7FFF, in: entries, below: top)
				guard loop > 0 else {
					throw malformedRegexCode()
				}
				let turns = Int(entries[loop].count)
				let range = loopBounds(bounds, regs)
				guard range.lower >= 0 else {
					throw quantifierBoundsNotInt()
				}
				let limit = range.upper
				if limit != 0xFFFF && turns >= limit {
					pc = done
				} else if turns >= range.lower {
					if top >= capacity {
						throw backtrackExhausted()
					}
					if operand & 0x8000 != 0 {
						// Frugal: stop here first; another turn is the choice.
						entries[top] = .choice(resume: pc - codeBase, pos: pos)
						pc = done
					} else {
						entries[top] = .choice(resume: done - codeBase, pos: pos)
					}
					top += 1
				}

			case .rxLoopNext:
				let done = pc + Instruction.signedWide(word)
				let bounds = pc.pointee
				pc += 1
				let id = Instruction.a(word)
				let loop = BacktrackEntry.find(BacktrackEntry.loopMark, id, in: entries, below: top)
				guard loop > 0 else {
					throw malformedRegexCode()
				}
				if top >= capacity {
					throw backtrackExhausted()
				}
				let turns = Int(entries[loop].count) + 1
				let moved = Int(entries[loop].pos) != pos
				entries[top] = .record(BacktrackEntry.loopMark, pos: pos, count: turns, caps: id)
				top += 1
				let range = loopBounds(bounds, regs)
				guard range.lower >= 0 else {
					throw quantifierBoundsNotInt()
				}
				// A turn that took no text is the last one: more of them
				// would change nothing and never end.
				if (range.upper != 0xFFFF && turns >= range.upper) || (!moved && turns >= range.lower) {
					pc = done
				}

			case .rxBounds, .rxAltBranch, .rxBoundsFrom:
				// Data of the instruction in front; nothing to do when the
				// code runs into one.
				break

			case .rxSubResult:
				let operand = Instruction.a(word)
				let register = operand & RegexSubResult.registerMask
				// A block that made the call may hand the result on in a
				// container.
				var value = heap.decont(regs[register])
				let cursor = regs[RegexFrame.cursor]
				if operand & RegexSubResult.resumeFlag != 0 && cursor.isObject
					&& heap.field(cursor.ref, MatchLayout.link).isBool
				{
					// What was called took no notice of the offer to
					// stop with ways to match left.
					heap.setField(cursor.ref, MatchLayout.link, .absent)
				}
				if !isMatch(value) {
					matched = false
				} else {
					if cursor.isObject && value.ref == cursor.ref {
						// A method that gave the match in progress back
						// matched nothing at the position.
						value = makeMatch(
							target: regs[RegexFrame.target], from: Int64(pos), to: Int64(pos), type: heap.typeID(of: cursor))
						regs[register] = value
					}
					let end = Int(heap.field(value.ref, MatchLayout.to).intValue)
					if end < Int(heap.field(value.ref, MatchLayout.from).intValue) {
						// A match that failed ends before it starts.
						matched = false
						break
					}
					let before = pos
					pos = end
					if pos > text.count {
						pos = text.count
					}
					if operand & RegexSubResult.resumeFlag != 0 && heap.isList(heap.field(value.ref, MatchLayout.link)) {
						// The result came with ways to match left: what
						// the call left on the stack stays, under a
						// choice point that goes back into the call.
						let again = pc + 1 + Instruction.signedWide(pc.pointee)
						top = try adoptCallee(
							value, regs, entries, top: top, capacity: capacity, position: before, again: again - codeBase)
					}
					if operand & RegexSubResult.captureFlag != 0 {
						if top >= capacity {
							throw backtrackExhausted()
						}
						// The match stays in its register, a root, while the
						// list that keeps it for the result is made or grows.
						if !regs[RegexFrame.subMatches].isObject {
							regs[RegexFrame.subMatches] = makeEmptyList()
						}
						let results = regs[RegexFrame.subMatches]
						let place = heap.listCount(results.ref)
						listPush(results, value)
						let key = Instruction.wide(word) * 2 + (operand & RegexSubResult.listFlag != 0 ? 1 : 0)
						entries[top] = .record(BacktrackEntry.subMatchMark, pos: place, caps: key)
						top += 1
						regs[RegexFrame.flags] = .int(regs[RegexFrame.flags].intValue | RegexCallFlags.capturing)
					}
				}

			case .rxAt:
				matched = (pos == Instruction.signedWide(word)) != (Instruction.a(word) != 0)

			case .rxResume:
				top = try resumeCallee(regs, entries, top: top, window: Instruction.a(word))

			case .rxLtm:
				try runAlternationStarts(
					consts[Instruction.wide(word)], regs, entries, top: top, capacity: capacity, text: text, position: pos)

			case .rxCursor:
				try prepareCursor(regs, window: Instruction.a(word), position: pos, flags: Instruction.b(word))

			case .rxOverride:
				let cursor = regs[RegexFrame.cursor]
				var isDeclared = false
				if cursor.isObject {
					let symbol = Symbol(id: UInt32(truncatingIfNeeded: consts[Instruction.wide(word)].intValue))
					isDeclared = overridesBuiltinRule(symbol, in: heap.typeID(of: cursor))
				}
				if !isDeclared {
					// The built-in rule is meant; the next word says
					// where its code is.
					pc = pc + 1 + Instruction.signedWide(pc.pointee)
				}

			case .rxAction:
				let cursor = regs[RegexFrame.cursor]
				let symbol = Symbol(id: UInt32(truncatingIfNeeded: consts[Instruction.wide(word)].intValue))
				if !(cursor.isObject && heap.field(cursor.ref, MatchLayout.actions).isObject
					&& prepareAction(regs, symbol, window: Instruction.a(word)))
				{
					// No action to call; the next word says where the
					// code goes on.
					pc = pc + 1 + Instruction.signedWide(pc.pointee)
				}

			case .rxProto:
				let symbol = Symbol(id: UInt32(truncatingIfNeeded: consts[Instruction.wide(word)].intValue))
				let resume = (pc + 1 + Instruction.signedWide(pc.pointee)) - codeBase
				top = try chooseCandidates(
					symbol, regs, entries, top: top, capacity: capacity, text: text, position: pos, resume: resume)
				// Into the best candidate, or out when there is none.
				matched = false

			case .rxProtoNext:
				top = try nextCandidate(regs, entries, top: top, window: Instruction.a(word), position: pos)

			case .rxSetMatch:
				let base = Int(regs[RegexFrame.base].intValue)
				regs[RegexFrame.position] = .int(Int64(pos))
				let snapshot = makeMatchResult(
					regs, consts, entries, base: base, top: top, to: pos, table: Instruction.b(word))
				let container = regs[Instruction.a(word)]
				if container.isContainer {
					heap.setField(container.ref, ScalarLayout.value, snapshot)
				}

			case .rxBackref:
				let span = BacktrackEntry.lastCapture(
					Instruction.wide(word), in: entries, from: Int(regs[RegexFrame.base].intValue), below: top)
				if span.from >= 0 {
					let length = span.to - span.from
					let source = text.byteOffset(span.from)
					let byteLength = text.byteOffset(span.to) - source
					let first = text.byteOffset(pos)
					// The text has to end where a character ends.
					if pos + length > text.count || text.byteOffset(pos + length) != first + byteLength {
						matched = false
					} else {
						var index = 0
						while index < byteLength {
							if text.bytes[first + index] != text.bytes[source + index] {
								matched = false
								break
							}
							index += 1
						}
						if matched {
							pos += length
						}
					}
				} else {
					// A capture that was not made has no text to match.
					matched = false
				}

			case .rxAltBegin:
				let count = Instruction.b(word)
				if top + count + 1 >= capacity {
					throw backtrackExhausted()
				}
				entries[top] = .record(BacktrackEntry.positionMark, pos: pos, caps: Instruction.a(word))
				top += 1
				var branch = 0
				while branch < count {
					entries[top] = .record(BacktrackEntry.branchMark, pos: -1, caps: branch)
					top += 1
					branch += 1
				}

			case .rxAltRecord:
				let mark = BacktrackEntry.find(BacktrackEntry.positionMark, Instruction.a(word), in: entries, below: top)
				guard mark > 0 else {
					throw malformedRegexCode()
				}
				let slot = mark + 1 + Instruction.b(word)
				let length = pos - Int(entries[mark].pos)
				if Int(entries[slot].pos) < length {
					entries[slot].pos = Int32(truncatingIfNeeded: length)
				}
				matched = false

			case .rxAltDispatch:
				let count = Instruction.b(word)
				let mark = BacktrackEntry.find(BacktrackEntry.positionMark, Instruction.a(word), in: entries, below: top)
				guard mark > 0 else {
					throw malformedRegexCode()
				}
				let start = Int(entries[mark].pos)
				// The mark and the lengths stay; the choice points go on top
				// of them, the shortest first, so that the longest is taken
				// first. Of two branches of the same length the one that
				// begins with more literal text comes out on top, and of
				// two that are equal in that too, the earlier one.
				top = mark + 1 + count
				if top + count >= capacity {
					throw backtrackExhausted()
				}
				while true {
					var pick = -1
					var pickLength = Int32.max
					var pickLiteral = Int32.max
					var branch = 0
					while branch < count {
						let length = entries[mark + 1 + branch].pos
						let literal = entries[mark + 1 + branch].count
						if length >= 0 && (length < pickLength || (length == pickLength && literal <= pickLiteral)) {
							pick = branch
							pickLength = length
							pickLiteral = literal
						}
						branch += 1
					}
					if pick < 0 {
						break
					}
					entries[mark + 1 + pick].pos = -1
					let target = pc + pick + 1 + Instruction.signedWide(pc[pick])
					entries[top] = .choice(resume: target - codeBase, pos: start)
					top += 1
				}
				matched = false
			}

			if !matched {
				// Back to the last choice point. Entries that are none are
				// what the abandoned part of the match recorded; they go
				// with it. A regex that keeps failing passes here again
				// and again, so this counts towards a safepoint too.
				while true {
					top -= 1
					let entry = entries[top]
					if entry.resume >= 0 {
						pos = Int(entry.pos)
						pc = codeBase + Int(entry.resume)
						break
					}
				}
				budget -= 1
				if budget <= 0 {
					budget = safepoint()
				}
			}
		}
	}

	// The address of the first instruction of the code a regex frame runs,
	// as its prologue stored it.
	@inline(__always)
	func regexCodeBase(_ regs: UnsafeMutablePointer<Value>) -> UnsafePointer<UInt64> {
		// The prologue stored the address of an instruction, which is never null.
		UnsafePointer<UInt64>(bitPattern: Int(regs[RegexFrame.codeBase].intValue)).unsafelyUnwrapped
	}

	// The bounds of a counted repetition, from the word after its
	// instruction: the least and the greatest number of turns, 65535 for
	// no limit. A negative lower bound says the register that should give
	// the count holds something else than an `Int`.
	@inline(__always)
	func loopBounds(_ word: UInt64, _ regs: UnsafeMutablePointer<Value>) -> (lower: Int, upper: Int) {
		if RegexOpcode.decode(word) == .rxBoundsFrom {
			let value = heap.decont(regs[Instruction.a(word)])
			guard value.isInt else {
				return (-1, -1)
			}
			let count = Int(max(0, min(value.intValue, 0xFFFE)))
			return (count, count)
		}
		return (Instruction.a(word), Instruction.b(word))
	}

	// The failure of a quantifier whose block gave something else than a number.
	@inline(never)
	mutating func quantifierBoundsNotInt() -> Raise {
		fail(.invalidOperand, "The block of a quantifier has to give an Int: the number of repetitions")
	}

	// The failure of a match that needs more backtracking entries than the
	// task has.
	@inline(never)
	mutating func backtrackExhausted() -> Raise {
		fail(.stackExhausted, "The regex needs more than \(task.pointee.backtrackCapacity) backtracking entries")
	}

	// The failure of regex code called with something else than a match
	// target, a position inside it and flags.
	@inline(never)
	mutating func regexCalledWrongly() -> Raise {
		fail(.invalidOperand, "A regex has to be called with a match target, a position inside the text and flags")
	}

	// The failure of regex code with an operand no instruction knows; the
	// compiler never writes one.
	@inline(never)
	mutating func malformedRegexCode() -> Raise {
		fail(.invalidOperand, "The code of a regex has an instruction with an operand out of range")
	}
}
