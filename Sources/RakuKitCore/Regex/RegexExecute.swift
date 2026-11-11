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
				let subject = regs[RegexFrame.target]
				guard heap.isMatchTarget(subject), regs[RegexFrame.position].isInt, regs[RegexFrame.flags].isInt else {
					throw regexCalledWrongly()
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
					matched = pos == text.count || text.isMember(.newline, at: pos)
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
					let binding = RegexBindingCode(rawValue: operand >> 8)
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
						entries[top] = .capture(name: Instruction.wide(word), from: pos, to: end)
						top += 1
						pos = end
					} else {
						matched = false
					}
				}

			case .rxPass:
				let base = Int(regs[RegexFrame.base].intValue)
				regs[RegexFrame.position] = .int(Int64(pos))
				regs[RegexFrame.result] = makeMatchResult(regs, consts, entries, base: base, top: top, to: pos)
				// The choice points of a regex that has matched are given up.
				top = base

			case .rxJump:
				let offset = Instruction.signedWide(word)
				pc += offset
				if offset < 0 {
					budget -= 1
					if budget <= 0 {
						budget = safepoint()
					}
				}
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
