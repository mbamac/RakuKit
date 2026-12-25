// The `Match` object: the result of a regex that matched.
//
//   field 0   the match target: the text that was matched against
//   field 1   Int   the position of the first matched grapheme
//   field 2   Int   the position after the last matched grapheme
//   field 3   the named captures as a list of alternating names and
//             values, in the order the names first captured; absent when
//             there are none
//   field 4   the positional captures as a list indexed by their number;
//             absent when there are none
//   field 5   what `make` stored for the match; absent until then
//   field 6   for a match in progress: the object with the actions of
//             the parse; absent without one
//   field 7   for a match in progress: `True` while a regex method that
//             is called on it may stop with ways to match left. For a
//             result on its way back from such a call: the saved
//             registers of the frame that made it, which the caller
//             takes out; absent at any other time
//
// A grammar is a class that inherits from `Match`: its instances start with
// these fields and have the attributes of the class after them. The result
// of a regex that is a method of a grammar is an instance of the grammar.
//
// A match in progress is what a regex method is called on: an instance of
// the grammar that holds the text and, in field 2, the position the method
// is to match at. One such object serves a whole parse: every call of a
// method sets its position first, and a method reads what it needs of it
// when it starts.
//
// The value of a capture is a `Match`, or, for a capture that can be made
// more than once (one under a quantifier, or one of several of the same
// name), an `Array` of `Match` objects, empty when it never matched. Which
// of the two a capture is follows from the pattern alone. A positional
// capture that took no part in the match is `Nil`.
//
// A match is put together when the regex has matched, from what the match
// recorded on the backtracking stack (`BacktrackStack.swift`): the events of
// captures lie there in the order they happened, properly nested, and the
// ones the match went back over are gone.

enum MatchLayout {
	static var target: Int { 0 }
	static var from: Int { 1 }
	static var to: Int { 2 }
	static var named: Int { 3 }
	static var positional: Int { 4 }
	static var made: Int { 5 }
	static var actions: Int { 6 }
	static var link: Int { 7 }
	static var fieldCount: Int { 8 }
}

extension Runtime {
	// Makes a `Match` without captures, or an instance of a grammar that
	// is one. The target is kept alive by the caller; nothing else is
	// allocated here.
	mutating func makeMatch(target: Value, from: Int64, to: Int64, type: TypeID = .match) -> Value {
		// An instance of a grammar has the attributes of its class after
		// the fields of the match.
		let fieldCount = type == .match ? MatchLayout.fieldCount : max(types.slotCount(of: type), MatchLayout.fieldCount)
		let match = heap.allocate(type: type, fieldCount: fieldCount)
		heap.setField(match, MatchLayout.target, target)
		heap.setField(match, MatchLayout.from, .int(from))
		heap.setField(match, MatchLayout.to, .int(to))
		heap.setField(match, MatchLayout.named, .absent)
		heap.setField(match, MatchLayout.positional, .absent)
		heap.setField(match, MatchLayout.made, .absent)
		heap.setField(match, MatchLayout.actions, .absent)
		heap.setField(match, MatchLayout.link, .absent)
		return .object(match)
	}

	// Stores a slot of a list that has it already.
	@inline(__always)
	mutating func setListSlot(_ list: ObjRef, _ index: Int, _ value: Value) {
		heap.setField(heap.field(list, ListLayout.storage).ref, index, value)
	}

	// Adds a capture to a match.
	//
	// - Parameters:
	//   - parent: The match; rooted by the caller.
	//   - key: The name, a string constant of the regex, or the number.
	//   - isList: True when the capture is an array of matches.
	//   - value: The match to add, rooted by the caller; absent to only
	//     make the empty array of a list capture.
	mutating func addCapture(to parent: ObjRef, key: Value, isList: Bool, _ value: Value) {
		if key.isInt {
			let index = Int(key.intValue)
			var list = heap.field(parent, MatchLayout.positional)
			if !list.isObject {
				list = makeEmptyList()
				heap.setField(parent, MatchLayout.positional, list)
			}
			while heap.listCount(list.ref) <= index {
				listPush(list, nilValue)
			}
			if isList {
				var array = heap.listSlot(list.ref, Int64(index))
				if !heap.isList(array) {
					array = makeEmptyList(type: .array)
					setListSlot(list.ref, index, array)
				}
				if !value.isAbsent {
					listPush(array, value)
				}
			} else if !value.isAbsent {
				let earlier = heap.listSlot(list.ref, Int64(index))
				if isMatch(earlier) {
					setListSlot(list.ref, index, makeCapturePair(earlier, value))
				} else if heap.isList(earlier) {
					listPush(earlier, value)
				} else {
					setListSlot(list.ref, index, value)
				}
			}
			return
		}

		var list = heap.field(parent, MatchLayout.named)
		if !list.isObject {
			list = makeEmptyList()
			heap.setField(parent, MatchLayout.named, list)
		}
		// Equal names of one regex are one constant, so the names are
		// compared as objects.
		let count = heap.listCount(list.ref)
		var found = -1
		var index = 0
		while index + 1 < count {
			let name = heap.listSlot(list.ref, Int64(index))
			if name.isObject && name.ref == key.ref {
				found = index
				break
			}
			index += 2
		}
		if isList {
			if found < 0 {
				// The slots come first: making them can allocate, and the
				// array made below is reachable only once it is in its slot.
				listPush(list, key)
				listPush(list, nilValue)
				found = count
			}
			var array = heap.listSlot(list.ref, Int64(found + 1))
			if !heap.isList(array) {
				array = makeEmptyList(type: .array)
				setListSlot(list.ref, found + 1, array)
			}
			if !value.isAbsent {
				listPush(array, value)
			}
		} else if !value.isAbsent {
			if found >= 0 {
				// A name captured again without being declared a list:
				// both matches are kept, in the order they were made.
				let earlier = heap.listSlot(list.ref, Int64(found + 1))
				if isMatch(earlier) {
					setListSlot(list.ref, found + 1, makeCapturePair(earlier, value))
				} else if heap.isList(earlier) {
					listPush(earlier, value)
				} else {
					setListSlot(list.ref, found + 1, value)
				}
			} else {
				listPush(list, key)
				listPush(list, value)
			}
		}
	}

	// Makes the array of a capture that was made a second time. Both
	// matches are rooted by the caller; the array has room for them, so
	// nothing is allocated between making it and returning it.
	mutating func makeCapturePair(_ first: Value, _ second: Value) -> Value {
		let array = makeEmptyList(type: .array, capacity: 2)
		listPush(array, first)
		listPush(array, second)
		return array
	}

	// Gives a match the empty arrays of its list captures.
	//
	// - Parameters:
	//   - match: The match; rooted by the caller.
	//   - table: A constant of bytes: the number of keys as 32 bits, then
	//     for every key the number of the constant that holds it.
	mutating func prepareListCaptures(of match: ObjRef, table: Value, _ consts: UnsafePointer<Value>) {
		// The bytes of a constant stay where they are while objects are made.
		let bytes = heap.bytes(of: table.ref)
		guard bytes.count >= 4 else {
			return
		}
		let count = Int(bytes.loadUnaligned(as: UInt32.self))
		var index = 0
		while index < count && 8 + index * 4 <= bytes.count {
			let constant = Int(bytes.loadUnaligned(fromByteOffset: 4 + index * 4, as: UInt32.self))
			addCapture(to: match, key: consts[constant], isList: true, .absent)
			index += 1
		}
	}

	// Makes the result of a regex frame from what lies between `base` and
	// `top` of the backtracking stack: the `Match` for the whole text with
	// its captures. Called when the regex has matched, and usable in the
	// middle of a match as well: a capture that is still open then ends at
	// `to`.
	//
	// Every object made here is reachable from a register of the frame
	// before the next one is allocated: the matches whose captures are
	// being collected are on a list in `RegexFrame.captures`, outermost
	// first; a new match is in `RegexFrame.result` until it is a capture
	// of the one it belongs to.
	//
	// - Parameter table: The constant with the list captures of the regex
	//   itself, or 0.
	@inline(never)
	mutating func makeMatchResult(
		_ regs: UnsafeMutablePointer<Value>,
		_ consts: UnsafePointer<Value>,
		_ entries: UnsafeMutablePointer<BacktrackEntry>,
		base: Int,
		top: Int,
		to: Int,
		table: Int = 0
	) -> Value {
		let target = regs[RegexFrame.target]
		// The list of the match made last for this frame, as code inside
		// the regex saw it, stays in its register while the new list and
		// the new match are made: what that code stored with `make`
		// belongs to the match made now.
		let earlier = regs[RegexFrame.captures]
		regs[RegexFrame.result] = makeEmptyList()
		// The result of a method of a grammar is an instance of the
		// grammar the match in progress belongs to.
		var type = TypeID.match
		let cursor = regs[RegexFrame.cursor]
		if cursor.isObject {
			type = heap.typeID(of: cursor)
		}
		let whole = makeMatch(target: target, from: regs[RegexFrame.from].intValue, to: Int64(to), type: type)
		if heap.isList(earlier), heap.listCount(earlier.ref) > 0 {
			let seen = heap.listSlot(earlier.ref, 0)
			if isMatch(seen) {
				heap.setField(whole.ref, MatchLayout.made, heap.field(seen.ref, MatchLayout.made))
			}
		}
		// Nothing is allocated between making the match and storing it.
		regs[RegexFrame.captures] = regs[RegexFrame.result]
		regs[RegexFrame.result] = whole
		listPush(regs[RegexFrame.captures], regs[RegexFrame.result])
		let open = regs[RegexFrame.captures].ref
		if table != 0 {
			prepareListCaptures(of: regs[RegexFrame.result].ref, table: consts[table], consts)
		}

		// A frame that has recorded no capture has nothing to collect:
		// its entries, one per turn of a repetition perhaps, are passed
		// over as a whole.
		let hasCaptures = regs[RegexFrame.flags].isInt && regs[RegexFrame.flags].intValue & RegexCallFlags.capturing != 0
		var index = hasCaptures ? base + 1 : top
		while index < top {
			let entry = entries[index]
			index += 1
			if entry.resume == BacktrackEntry.calleeOpenMark {
				// What a called regex left behind is its own; its result
				// is recorded after it.
				index = Int(entry.pos) + 1
				continue
			}
			if entry.resume >= 0 || entry.resume < BacktrackEntry.lastCaptureKind {
				continue
			}
			let depth = heap.listCount(open)
			let current = heap.listSlot(open, Int64(depth - 1)).ref
			let key = consts[Int(entry.caps) >> 1]
			let isList = entry.caps & 1 != 0
			switch entry.resume {
			case BacktrackEntry.captureMark:
				regs[RegexFrame.result] = makeMatch(target: target, from: Int64(entry.pos), to: Int64(entry.count))
				addCapture(to: current, key: key, isList: isList, regs[RegexFrame.result])
			case BacktrackEntry.groupOpenMark:
				regs[RegexFrame.result] = makeMatch(target: target, from: Int64(entry.pos), to: Int64(to))
				addCapture(to: current, key: key, isList: isList, regs[RegexFrame.result])
				listPush(regs[RegexFrame.captures], regs[RegexFrame.result])
				if entry.count != 0 {
					prepareListCaptures(of: regs[RegexFrame.result].ref, table: consts[Int(entry.count)], consts)
				}
			case BacktrackEntry.groupCloseMark:
				if depth > 1 {
					heap.setField(current, MatchLayout.to, .int(Int64(entry.pos)))
					heap.setField(open, ListLayout.count, .int(Int64(depth - 1)))
				}
			case BacktrackEntry.aliasOpenMark:
				// The end is the close of the same nesting further up.
				var end = to
				var nesting = 1
				var scan = index
				while scan < top {
					let kind = entries[scan].resume
					if kind == BacktrackEntry.calleeOpenMark {
						scan = Int(entries[scan].pos)
					} else if kind == BacktrackEntry.aliasOpenMark {
						nesting += 1
					} else if kind == BacktrackEntry.aliasCloseMark {
						nesting -= 1
						if nesting == 0 {
							end = Int(entries[scan].pos)
							break
						}
					}
					scan += 1
				}
				regs[RegexFrame.result] = makeMatch(target: target, from: Int64(entry.pos), to: Int64(end))
				addCapture(to: current, key: key, isList: isList, regs[RegexFrame.result])
			case BacktrackEntry.subMatchMark:
				let results = regs[RegexFrame.subMatches]
				if results.isObject {
					let value = heap.listSlot(results.ref, Int64(entry.pos))
					if isMatch(value) {
						addCapture(to: current, key: key, isList: isList, value)
					}
				}
			case BacktrackEntry.matchFromMark:
				heap.setField(current, MatchLayout.from, .int(Int64(entry.pos)))
			case BacktrackEntry.matchToMark:
				heap.setField(current, MatchLayout.to, .int(Int64(entry.pos)))
			default:
				break
			}
		}
		return heap.listSlot(open, 0)
	}

	/// Tells whether a value is a `Match`: an object, not the type object.
	public func isMatch(_ value: Value) -> Bool {
		guard value.isObject, !heap.header(of: value.ref).isTypeObject else {
			return false
		}
		return types.isSubtype(heap.typeID(of: value), of: .match)
	}

	/// The text a `Match` covers.
	///
	/// - Parameter match: A value for which ``isMatch(_:)`` is true.
	public func matchedText(of match: Value) -> String {
		let target = heap.field(match.ref, MatchLayout.target).ref
		let from = Int(heap.field(match.ref, MatchLayout.from).intValue)
		let to = Int(heap.field(match.ref, MatchLayout.to).intValue)
		// A parse that failed leaves a match that ends before it starts.
		guard to >= from else {
			return ""
		}
		return heap.text(ofMatchTarget: target, from: from, to: to)
	}

	/// The positions, in graphemes, of the first matched character and of
	/// the one after the last.
	///
	/// - Parameter match: A value for which ``isMatch(_:)`` is true.
	public func matchRange(of match: Value) -> (from: Int, to: Int) {
		let from = Int(heap.field(match.ref, MatchLayout.from).intValue)
		let to = Int(heap.field(match.ref, MatchLayout.to).intValue)
		return (from, to)
	}

	/// The match target a `Match` was made against; it can be matched
	/// against again from another position.
	///
	/// - Parameter match: A value for which ``isMatch(_:)`` is true.
	public func matchTarget(of match: Value) -> Value {
		heap.field(match.ref, MatchLayout.target)
	}

	/// The positional captures of a `Match`: a list indexed by the number
	/// of the capture, or ``Value/absent`` when there are none. An element
	/// is a `Match`, an `Array` of `Match` objects for a capture that can
	/// be made more than once, or `Nil` for one that took no part.
	///
	/// The list is the one the match holds; it is not to be changed.
	///
	/// - Parameter match: A value for which ``isMatch(_:)`` is true.
	public func matchPositionalCaptures(of match: Value) -> Value {
		heap.field(match.ref, MatchLayout.positional)
	}

	/// The named captures of a `Match`: a list of alternating names
	/// (strings) and values, in the order the names first captured, or
	/// ``Value/absent`` when there are none. A value is a `Match`, or an
	/// `Array` of `Match` objects for a capture that can be made more than
	/// once.
	///
	/// The list is the one the match holds; it is not to be changed.
	///
	/// - Parameter match: A value for which ``isMatch(_:)`` is true.
	public func matchNamedCaptures(of match: Value) -> Value {
		heap.field(match.ref, MatchLayout.named)
	}
}

/// The built-in methods of `Match`.
enum CoreMatches {
	// The invocant as a match, or a failure that names the method: the
	// methods here have nothing to say about the type object.
	static func instance(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.isMatch(invocant) else {
			throw runtime.fail(.unsupported, "Match.\(method) is implemented only for a match, not for the type object")
		}
		return invocant
	}

	// `Match.Str`: the matched text.
	static func matchStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let match = try instance(&runtime, arguments, "Str")
		let text = runtime.matchedText(of: match)
		return runtime.heap.makeStr(text)
	}

	// One capture as `gist` shows it.
	struct GistCapture {
		var label: String
		var match: Value
		var from: Int
	}

	// Collects the matches of one capture value: a match, or an array of them.
	static func collect(_ runtime: inout Runtime, _ value: Value, label: String, into captures: inout [GistCapture]) {
		if runtime.isMatch(value) {
			captures.append(GistCapture(label: label, match: value, from: runtime.matchRange(of: value).from))
		} else if runtime.heap.isList(value) {
			let count = runtime.heap.listCount(value.ref)
			var index = 0
			while index < count {
				let element = runtime.heap.decont(runtime.heap.listSlot(value.ref, Int64(index)))
				if runtime.isMatch(element) {
					captures.append(GistCapture(label: label, match: element, from: runtime.matchRange(of: element).from))
				}
				index += 1
			}
		}
	}

	// Appends the lines of the captures of a match, each under the match
	// it belongs to and one space further in, in the order of the text.
	//
	// Captures hold captures as deep as the rules of a grammar called
	// each other, one level of the native stack each: a match the stack
	// has no room to show is the error of calls nested too deep.
	static func appendCaptures(_ runtime: inout Runtime, of match: Value, indent: Int, to text: inout String) throws(Raise) {
		try runtime.requireNativeStack()
		var captures: [GistCapture] = []
		let positional = runtime.matchPositionalCaptures(of: match)
		if positional.isObject {
			let count = runtime.heap.listCount(positional.ref)
			var index = 0
			while index < count {
				collect(&runtime, runtime.heap.listSlot(positional.ref, Int64(index)), label: String(index), into: &captures)
				index += 1
			}
		}
		let named = runtime.matchNamedCaptures(of: match)
		if named.isObject {
			let count = runtime.heap.listCount(named.ref)
			var index = 0
			while index + 1 < count {
				let name = runtime.heap.string(of: runtime.heap.listSlot(named.ref, Int64(index)))
				collect(&runtime, runtime.heap.listSlot(named.ref, Int64(index + 1)), label: name, into: &captures)
				index += 2
			}
		}
		// Sorting by position has to keep captures at the same place in
		// the order they were collected.
		let ordered = captures.enumerated().sorted { first, second in
			if first.element.from != second.element.from {
				return first.element.from < second.element.from
			}
			return first.offset < second.offset
		}
		let padding = String(repeating: " ", count: indent)
		for (_, capture) in ordered {
			text += "\n\(padding)\(capture.label) => ｢\(runtime.matchedText(of: capture.match))｣"
			try appendCaptures(&runtime, of: capture.match, indent: indent + 1, to: &text)
		}
	}

	// `Match.gist`: the matched text in corner brackets, then one line per
	// capture.
	static func matchGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.isMatch(invocant) else {
			return runtime.heap.makeStr("(\(runtime.typeName(of: invocant)))")
		}
		// The text is put together in Swift memory before the one allocation.
		var text = "｢\(runtime.matchedText(of: invocant))｣"
		try appendCaptures(&runtime, of: invocant, indent: 1, to: &text)
		return runtime.heap.makeStr(text)
	}

	// `Match.Bool`: a match is true; the type object is not, and neither
	// is the match a parse that failed leaves, which ends before it starts.
	static func matchBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.isMatch(invocant) else {
			return .bool(false)
		}
		let range = runtime.matchRange(of: invocant)
		return .bool(range.to >= range.from)
	}

	// `Match.from`: the position of the first matched grapheme.
	static func matchFrom(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let match = try instance(&runtime, arguments, "from")
		return runtime.heap.field(match.ref, MatchLayout.from)
	}

	// `Match.to` and `Match.pos`: the position after the last matched grapheme.
	static func matchTo(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let match = try instance(&runtime, arguments, "to")
		return runtime.heap.field(match.ref, MatchLayout.to)
	}

	// `Match.orig`: the string that was matched against.
	static func matchOrig(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let match = try instance(&runtime, arguments, "orig")
		return runtime.heap.source(ofMatchTarget: runtime.heap.field(match.ref, MatchLayout.target).ref)
	}
}
