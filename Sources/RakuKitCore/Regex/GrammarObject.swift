// Grammars: regexes as methods, the match in progress they are called on,
// `parse`, actions and `make`.
//
// A grammar is a class that inherits from `Grammar`, which inherits from
// `Match`. A regex declared in it is a method whose code is regex code with
// one argument, the match in progress (`MatchObject.swift`): the method
// reads the text and the position from it and gives back a match of its
// own, an instance of the grammar, or `Nil`.
//
// A regex method calls another one as any method is called, on the same
// match in progress, after writing the position the callee is to start at
// into it. Because a callee reads the object only when it starts, one
// object serves the whole parse and no call allocates one.
//
// Going back into a call. A regex that is called and matches may have
// other ways to match. When its caller can come back for them, it says so
// with the call (a flag of the call, or of the match in progress); the
// callee then leaves its choice points on the backtracking stack and
// hands the registers of its frame over with the result. The caller takes
// both in: the entries of the callee stay where they are, fenced off by
// two marks (`BacktrackEntry.calleeOpenMark`), with a choice point on top.
// When the match comes back to that choice point, the callee is called
// again with the saved registers as its argument; its prologue puts them
// back and fails into its last choice point, as if the frame had never
// been left. Nothing of the callee runs twice.
//
// Actions. `parse` may be given an object with actions. When a regex
// method has matched and the object has a method of the same name, that
// method is called with the match; it usually stores a value with `make`.
// The call is an ordinary method call in the code of the regex.

/// The built-in methods of `Grammar`, and what `Match` has for them.
enum CoreGrammars {
	// `Grammar.parse` and `Grammar.subparse`: matches a regex method of
	// the grammar, `TOP` unless `:rule` names another, at the start of the
	// text. `parse` takes only a match of the whole text and gives `Nil`
	// otherwise; `subparse` gives a match that failed, which is false.
	// The result also becomes the `$/` of the caller.
	static func parse(_ runtime: inout Runtime, _ arguments: Arguments, wholeText: Bool) throws(Raise) -> Value {
		let name = wholeText ? "parse" : "subparse"
		guard arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "\(name) takes one argument, the text to parse")
		}
		let invocant = runtime.heap.decont(arguments[0])
		let type = runtime.heap.typeID(of: invocant)
		guard type != .null, runtime.types.isSubtype(type, of: .match) else {
			throw runtime.fail(.invalidOperand, "\(name) has to be called on a grammar")
		}

		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var text = runtime.heap.decont(arguments[1])
		if !runtime.heap.isStr(text) {
			// Anything else is parsed as the string it turns into.
			let converted = try runtime.callMethod(runtime.names.str, on: text)
			text = runtime.heap.keep(converted)
		}
		let made = try runtime.makeMatchTarget(for: text)
		let target = runtime.heap.keep(made)
		let length = runtime.heap.graphemeCount(ofMatchTarget: target.ref)

		var ruleName = "TOP"
		let rule = runtime.namedArgument("rule", of: arguments)
		if !rule.isAbsent {
			ruleName = try runtime.stringify(runtime.heap.decont(rule))
		}
		let actions = runtime.heap.decont(runtime.namedArgument("actions", of: arguments))

		// The match in progress every regex method of this parse is
		// called on.
		let fresh = runtime.makeMatch(target: target, from: 0, to: 0, type: type)
		let cursor = runtime.heap.keep(fresh)
		runtime.heap.setField(cursor.ref, MatchLayout.actions, actions)

		// A match that gave control to other code and is then left by an
		// exception does not give its part of the backtracking stack back.
		let symbol = runtime.symbols.intern(ruleName)
		let free = runtime.freeBacktrackEntry
		var result: Value
		do {
			result = try runtime.callMethod(symbol, on: cursor)
		} catch {
			runtime.freeBacktrackEntry = free
			throw error
		}
		runtime.freeBacktrackEntry = free
		result = runtime.heap.keep(result)

		var matched = runtime.isMatch(result)
		if matched && result.ref == cursor.ref {
			// A method that gave the match in progress back matched
			// nothing at the start.
			let empty = runtime.makeMatch(target: target, from: 0, to: 0, type: type)
			result = runtime.heap.keep(empty)
		}
		if matched {
			let range = runtime.matchRange(of: result)
			matched = range.to >= range.from && (!wholeText || range.to == length)
		}
		if matched {
			runtime.heap.setField(result.ref, MatchLayout.link, .absent)
			runtime.setCallerMatch(result)
			return result
		}
		if wholeText {
			runtime.setCallerMatch(runtime.nilValue)
			return runtime.nilValue
		}
		let failed = runtime.makeMatch(target: target, from: 0, to: -3, type: type)
		// Nothing is allocated between making it and handing it back.
		runtime.setCallerMatch(failed)
		return failed
	}

	static func grammarParse(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try parse(&runtime, arguments, wholeText: true)
	}

	static func grammarSubparse(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try parse(&runtime, arguments, wholeText: false)
	}

	// `Match.made` and `Match.ast`: what `make` stored for the match.
	static func matchMade(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.isMatch(invocant) else {
			return runtime.nilValue
		}
		let made = runtime.heap.field(invocant.ref, MatchLayout.made)
		return made.isAbsent ? runtime.nilValue : made
	}

	// `Match.make`: stores a value for the match.
	static func matchMake(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "make takes one argument, the value to store for the match")
		}
		let match = try CoreMatches.instance(&runtime, arguments, "make")
		let value = runtime.heap.decont(arguments[1])
		runtime.heap.setField(match.ref, MatchLayout.made, value)
		return value
	}

	// The routine `make`: stores a value for the match the `$/` of the
	// caller holds.
	static func make(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 else {
			throw runtime.fail(.wrongArgumentCount, "make takes one argument, the value to store for the match")
		}
		let match = runtime.callerMatch()
		guard runtime.isMatch(match) else {
			throw runtime.raise(.adHoc, "make needs a match to store its value for: $/ holds none here")
		}
		let value = runtime.heap.decont(arguments[0])
		runtime.heap.setField(match.ref, MatchLayout.made, value)
		return value
	}
}

extension Runtime {
	/// The type `Grammar`: what a class declared with `grammar` inherits
	/// from when it names no parent.
	public var grammarType: TypeID {
		regexSupport.grammarType
	}

	/// What the `$/` of the code that called the running native function
	/// holds; `Nil` when that code has no `$/`. See
	/// ``setCallerMatch(_:)`` for what "the caller" is.
	public func callerMatch() -> Value {
		let task = self.task
		let depth = task.pointee.frameCount
		guard depth > 0 else {
			return nilValue
		}
		let record = task.pointee.frames[depth - 1]
		let register = heap.codePayload(heap.codeObject(of: record.callee)).pointee.matchRegister
		guard register >= 0 else {
			return nilValue
		}
		let value = heap.decont(task.pointee.registers[Int(record.base) + Int(register)])
		return value.isAbsent ? nilValue : value
	}

	/// Installs `Grammar`, its methods and what `Match` has for grammars.
	/// Called once, when the runtime is created.
	mutating func installCoreGrammars() {
		guard let grammar = try? defineType(name: "Grammar", parents: [.match]) else {
			fatalError("RakuKit: the type Grammar could not be defined")
		}
		regexSupport.grammarType = grammar
		addMethod("parse", to: grammar, CoreGrammars.grammarParse)
		addMethod("subparse", to: grammar, CoreGrammars.grammarSubparse)
		addMethod("made", to: .match, CoreGrammars.matchMade)
		addMethod("ast", to: .match, CoreGrammars.matchMade)
		addMethod("make", to: .match, CoreGrammars.matchMake)
		registerRoutine("make", CoreGrammars.make)
	}

	// MARK: What the regex loop does for grammars

	// The prologue of a regex that is a method: takes the text and the
	// position from the match in progress it was called on.
	@inline(never)
	mutating func enterRegexMethod(_ regs: UnsafeMutablePointer<Value>) throws(Raise) {
		let cursor = heap.decont(regs[0])
		guard isMatch(cursor) else {
			throw fail(
				.invalidOperand,
				"A regex that is a method has to be called on a match in progress; a grammar starts one with parse")
		}
		let target = heap.field(cursor.ref, MatchLayout.target)
		let position = heap.field(cursor.ref, MatchLayout.to)
		guard heap.isMatchTarget(target), position.isInt else {
			throw fail(
				.invalidOperand,
				"A regex that is a method has to be called on a match in progress; a grammar starts one with parse")
		}
		var flags: Int64 = 0
		let link = heap.field(cursor.ref, MatchLayout.link)
		if link.isBool && link.boolValue {
			// The caller can come back to this call; the next method
			// called on the object is not told the same.
			flags = RegexCallFlags.resumable
			heap.setField(cursor.ref, MatchLayout.link, .absent)
		}
		regs[RegexFrame.cursor] = cursor
		regs[RegexFrame.target] = target
		regs[RegexFrame.position] = position
		regs[RegexFrame.flags] = .int(flags)
	}

	// The prologue of a regex that is no method when its first argument is
	// not a text: called on a match in progress, as a method added to a
	// grammar after the fact is, the frame becomes that of a method.
	//
	// - Returns: False when the argument is no match in progress.
	@inline(never)
	mutating func enterRegexOnCursor(_ regs: UnsafeMutablePointer<Value>) throws(Raise) -> Bool {
		guard isMatch(heap.decont(regs[0])) else {
			return false
		}
		try enterRegexMethod(regs)
		return true
	}

	// Puts the registers a frame saved when it stopped back into the
	// frame that takes its place.
	//
	// - Returns: False when the list is not what a frame of this code
	//   saved.
	@inline(never)
	mutating func restoreRegexFrame(_ snapshot: Value, _ regs: UnsafeMutablePointer<Value>, registerCount: Int) -> Bool {
		let list = snapshot.ref
		guard heap.listCount(list) == registerCount + 1, registerCount >= RegexFrame.count else {
			return false
		}
		// Nothing is allocated here, so the list stays although the
		// register that held it is written first.
		var index = 0
		while index < registerCount {
			regs[index] = heap.listSlot(list, Int64(index))
			index += 1
		}
		return regs[RegexFrame.top].isInt && regs[RegexFrame.base].isInt && regs[RegexFrame.position].isInt
			&& regs[RegexFrame.flags].isInt && heap.isMatchTarget(regs[RegexFrame.target])
	}

	// Saves the registers of the running frame with its result, a match
	// in `RegexFrame.result`: the frame stops with ways to match left.
	// The last element is what the frame was called as, which is what is
	// called to go on.
	@inline(never)
	mutating func suspendRegexFrame(_ task: UnsafeMutablePointer<VMTask>, _ regs: UnsafeMutablePointer<Value>) {
		let record = task.pointee.frames[task.pointee.frameCount - 1]
		let count = Int(record.limit) - Int(record.base)
		let match = regs[RegexFrame.result]
		// The list hangs on the match, which is in a register, from the
		// moment it exists; it has room for everything, so filling it
		// allocates nothing.
		let list = makeEmptyList(capacity: count + 1)
		heap.setField(match.ref, MatchLayout.link, list)
		var index = 0
		while index < count {
			listPush(list, regs[index])
			index += 1
		}
		listPush(list, .object(record.callee))
	}

	// Takes in what a called regex left when it matched with ways to
	// match left: its entries, above `top`, are fenced off and stay, the
	// saved registers go into the list of results, and a choice point
	// that leads to `again` is left on top.
	//
	// - Parameter match: The result of the call, in a register.
	// - Returns: The new top of the stack; `top` when the result came
	//   with nothing to take in.
	@inline(never)
	mutating func adoptCallee(
		_ match: Value,
		_ regs: UnsafeMutablePointer<Value>,
		_ entries: UnsafeMutablePointer<BacktrackEntry>,
		top: Int,
		capacity: Int,
		position: Int,
		again: Int
	) throws(Raise) -> Int {
		let snapshot = heap.field(match.ref, MatchLayout.link)
		guard heap.isList(snapshot) else {
			return top
		}
		let calleeBase = heap.listSlot(snapshot.ref, Int64(RegexFrame.base))
		let calleeTop = heap.listSlot(snapshot.ref, Int64(RegexFrame.top))
		guard calleeBase.isInt, calleeTop.isInt, Int(calleeBase.intValue) == top, Int(calleeTop.intValue) > top else {
			// Not what the call just made left on top of the stack: the
			// result of some other call, handed on by a method.
			heap.setField(match.ref, MatchLayout.link, .absent)
			return top
		}
		let end = Int(calleeTop.intValue)
		if end + 2 >= capacity {
			throw backtrackExhausted()
		}
		if !regs[RegexFrame.subMatches].isObject {
			regs[RegexFrame.subMatches] = makeEmptyList()
		}
		let results = regs[RegexFrame.subMatches]
		let place = heap.listCount(results.ref)
		// The match still holds the saved registers while the list grows.
		listPush(results, snapshot)
		heap.setField(match.ref, MatchLayout.link, .absent)
		let first = entries[top]
		entries[top] = .record(BacktrackEntry.calleeOpenMark, pos: end, count: Int(first.resume), caps: Int(first.pos))
		entries[end] = .record(BacktrackEntry.calleeCloseMark, pos: top, count: place)
		entries[end + 1] = .choice(resume: again, pos: position)
		return end + 2
	}

	// Gets the call ready that goes back into the regex whose entries lie
	// on top of the stack: the regex lands in register `window`, its
	// saved registers in the one after it, and its entries are its own
	// again.
	//
	// - Returns: The new top of the stack: where the entries of the
	//   called regex start.
	@inline(never)
	mutating func resumeCallee(
		_ regs: UnsafeMutablePointer<Value>, _ entries: UnsafeMutablePointer<BacktrackEntry>, top: Int, window: Int
	) throws(Raise) -> Int {
		guard top > 1, entries[top - 1].resume == BacktrackEntry.calleeCloseMark, regs[RegexFrame.subMatches].isObject else {
			throw malformedRegexCode()
		}
		let close = entries[top - 1]
		let snapshot = heap.listSlot(regs[RegexFrame.subMatches].ref, Int64(close.count))
		guard heap.isList(snapshot), heap.listCount(snapshot.ref) > RegexFrame.count else {
			throw malformedRegexCode()
		}
		let base = Int(close.pos)
		let open = entries[base]
		// The first choice point of the called frame is back in its place.
		entries[base] = .choice(resume: Int(open.count), pos: Int(open.caps))
		regs[window] = heap.listSlot(snapshot.ref, Int64(heap.listCount(snapshot.ref) - 1))
		regs[window + 1] = snapshot
		// What the list of results holds from here on belongs to entries
		// that were above the choice point just taken and are gone: the
		// saved registers, now in a register of their own, and every
		// result recorded after them. The list ends in front of them, so
		// that coming back to one call again and again does not grow it.
		heap.setField(regs[RegexFrame.subMatches].ref, ListLayout.count, .int(Int64(close.count)))
		return base
	}

	// Gets the match in progress ready for a call of a method on it.
	//
	// - Parameter flags: The bits of `RegexCursorFlags`.
	@inline(never)
	mutating func prepareCursor(_ regs: UnsafeMutablePointer<Value>, window: Int, position: Int, flags: Int) throws(Raise) {
		let resumable = flags & RegexCursorFlags.resumable != 0
		let cursor = regs[RegexFrame.cursor]
		guard cursor.isObject else {
			guard flags & RegexCursorFlags.makesOwn != 0 else {
				throw fail(.unsupported, "A regex that calls a method of its grammar has to be a method of a grammar itself")
			}
			// The frame is that of a regex which is no method. The match
			// in progress is made for this one call and lives in the
			// register of the call; the frame gets none, so everything
			// else in it goes on as in a regex without such a call. The
			// text is in a register of the frame, and nothing is
			// allocated between making the object and storing it.
			let fresh = makeMatch(target: regs[RegexFrame.target], from: Int64(position), to: Int64(position))
			if resumable {
				heap.setField(fresh.ref, MatchLayout.link, .bool(true))
			}
			regs[window] = fresh
			return
		}
		heap.setField(cursor.ref, MatchLayout.to, .int(Int64(position)))
		heap.setField(cursor.ref, MatchLayout.link, resumable ? .bool(true) : .absent)
		regs[window] = cursor
	}

	// Gets the call of an action ready: the object with the actions in
	// register `window`, the result of the regex after it.
	//
	// - Returns: False when there is no action to call.
	@inline(never)
	mutating func prepareAction(_ regs: UnsafeMutablePointer<Value>, _ symbol: Symbol, window: Int) -> Bool {
		let cursor = regs[RegexFrame.cursor]
		guard cursor.isObject else {
			return false
		}
		let actions = heap.field(cursor.ref, MatchLayout.actions)
		guard actions.isObject, findMethod(symbol, on: actions).isPresent else {
			return false
		}
		regs[window] = actions
		regs[window + 1] = regs[RegexFrame.result]
		return true
	}

	// Finds the lengths of the starts of the branches of the alternation
	// begun last, whose entries lie on top of the stack, one per branch.
	@inline(never)
	mutating func runAlternationStarts(
		_ description: Value,
		_ regs: UnsafeMutablePointer<Value>,
		_ entries: UnsafeMutablePointer<BacktrackEntry>,
		top: Int,
		capacity: Int,
		text: MatchTargetView,
		position: Int
	) throws(Raise) {
		guard heap.isBytes(description) else {
			throw malformedRegexCode()
		}
		var type = TypeID.null
		let cursor = regs[RegexFrame.cursor]
		if cursor.isObject {
			type = heap.typeID(of: cursor)
		}
		guard let automaton = alternationAutomaton(heap.bytes(of: description.ref), in: type) else {
			throw malformedRegexCode()
		}
		let count = automaton.literalLengths.count
		guard top - count > 0 else {
			throw malformedRegexCode()
		}
		let lengths = entries + (top - count)
		guard automaton.run(text, from: position, scratch: entries + top, room: capacity - top, lengths: lengths) else {
			throw backtrackExhausted()
		}
		var branch = 0
		while branch < count {
			lengths[branch].count = automaton.literalLengths[branch]
			branch += 1
		}
	}

	// Starts the choice among the candidates of a `proto` regex: for
	// every candidate whose start matches, an entry that names it and a
	// choice point that leads to `resume`, the best candidate on top.
	//
	// - Returns: The new top of the stack.
	@inline(never)
	mutating func chooseCandidates(
		_ symbol: Symbol,
		_ regs: UnsafeMutablePointer<Value>,
		_ entries: UnsafeMutablePointer<BacktrackEntry>,
		top: Int,
		capacity: Int,
		text: MatchTargetView,
		position: Int,
		resume: Int
	) throws(Raise) -> Int {
		let cursor = regs[RegexFrame.cursor]
		guard cursor.isObject else {
			throw fail(.unsupported, "A proto regex has to be called on a match in progress")
		}
		let automaton = protoAutomaton(symbol, in: heap.typeID(of: cursor))
		let count = automaton.candidates.count
		guard count > 0 else {
			return top
		}
		// The lengths lie on top of the stack for the time of the run;
		// the entries that stay are put together above them and moved
		// down over them.
		let pairs = top + count
		let scratch = pairs + 2 * count
		guard scratch + automaton.nodeCount + 8 < capacity else {
			throw backtrackExhausted()
		}
		var index = 0
		while index < count {
			entries[top + index] = .record(
				BacktrackEntry.branchMark, pos: -1, count: Int(automaton.literalLengths[index]), caps: index)
			index += 1
		}
		guard automaton.run(text, from: position, scratch: entries + scratch, room: capacity - scratch, lengths: entries + top)
		else {
			throw backtrackExhausted()
		}
		var made = 0
		while true {
			// The worst of the candidates left goes in first: the one
			// with the shortest start, then the one that begins with the
			// least literal text, then the one declared last.
			var pick = -1
			var pickLength = Int32.max
			var pickLiteral = Int32.max
			index = 0
			while index < count {
				let entry = entries[top + index]
				if entry.pos >= 0 && (entry.pos < pickLength || (entry.pos == pickLength && entry.count <= pickLiteral)) {
					pick = index
					pickLength = entry.pos
					pickLiteral = entry.count
				}
				index += 1
			}
			if pick < 0 {
				break
			}
			entries[top + pick].pos = -1
			entries[pairs + 2 * made] = .record(BacktrackEntry.candidateMark, pos: Int(automaton.candidates[pick]))
			entries[pairs + 2 * made + 1] = .choice(resume: resume, pos: position)
			made += 1
		}
		index = 0
		while index < 2 * made {
			entries[top + index] = entries[pairs + index]
			index += 1
		}
		return top + 2 * made
	}

	// Gets the call of the candidate ready that the choice point just
	// taken stands for: the candidate in register `window`, the match in
	// progress after it.
	//
	// - Returns: The new top of the stack.
	@inline(never)
	mutating func nextCandidate(
		_ regs: UnsafeMutablePointer<Value>,
		_ entries: UnsafeMutablePointer<BacktrackEntry>,
		top: Int,
		window: Int,
		position: Int
	) throws(Raise) -> Int {
		let cursor = regs[RegexFrame.cursor]
		guard top > 1, entries[top - 1].resume == BacktrackEntry.candidateMark, cursor.isObject else {
			throw malformedRegexCode()
		}
		let symbol = Symbol(id: UInt32(truncatingIfNeeded: entries[top - 1].pos))
		let entry = types.findMethod(symbol, in: heap.typeID(of: cursor))
		guard entry.kind == .code else {
			throw methodNotFound(symbol, cursor)
		}
		// The candidate may stop with ways to match left when the one
		// who called the proto regex can come back to it.
		let resumable = regs[RegexFrame.flags].intValue & RegexCallFlags.resumable != 0
		heap.setField(cursor.ref, MatchLayout.to, .int(Int64(position)))
		heap.setField(cursor.ref, MatchLayout.link, resumable ? .bool(true) : .absent)
		regs[window] = .object(entry.code)
		regs[window + 1] = cursor
		return top - 1
	}
}
