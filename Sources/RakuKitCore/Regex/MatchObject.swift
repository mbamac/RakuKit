// The `Match` object: the result of a regex that matched.
//
//   field 0   the match target: the text that was matched against
//   field 1   Int   the position of the first matched grapheme
//   field 2   Int   the position after the last matched grapheme
//   field 3   the named captures as a list of alternating names and `Match`
//             objects, in the order they were made; absent when there are
//             none
//
// A capture that is made more than once (a quantified subrule) appears once
// per time in the list.

enum MatchLayout {
	static var target: Int { 0 }
	static var from: Int { 1 }
	static var to: Int { 2 }
	static var captures: Int { 3 }
	static var fieldCount: Int { 4 }
}

extension Runtime {
	// Makes a `Match`. The target and the captures are kept alive by the
	// caller; nothing else is allocated here.
	mutating func makeMatch(target: Value, from: Int64, to: Int64, captures: Value) -> Value {
		let match = heap.allocate(type: .match, fieldCount: MatchLayout.fieldCount)
		heap.setField(match, MatchLayout.target, target)
		heap.setField(match, MatchLayout.from, .int(from))
		heap.setField(match, MatchLayout.to, .int(to))
		heap.setField(match, MatchLayout.captures, captures)
		return .object(match)
	}

	// Makes the result of a regex frame that has matched: the `Match` for
	// the whole text and one for every capture recorded between `base` and
	// `top` of the backtracking stack.
	//
	// Every object made here is held in a register of the frame before the
	// next one is allocated: the list of captures in `RegexFrame.captures`,
	// the `Match` of a capture in `RegexFrame.result` until it is in the
	// list.
	@inline(never)
	mutating func makeMatchResult(
		_ regs: UnsafeMutablePointer<Value>,
		_ consts: UnsafePointer<Value>,
		_ entries: UnsafeMutablePointer<BacktrackEntry>,
		base: Int,
		top: Int,
		to: Int
	) -> Value {
		let target = regs[RegexFrame.target]
		regs[RegexFrame.captures] = .absent
		var index = base + 1
		while index < top {
			let entry = entries[index]
			index += 1
			if entry.resume != BacktrackEntry.captureMark {
				continue
			}
			if regs[RegexFrame.captures].isAbsent {
				regs[RegexFrame.captures] = makeEmptyList()
			}
			regs[RegexFrame.result] = makeMatch(target: target, from: Int64(entry.pos), to: Int64(entry.count), captures: .absent)
			listPush(regs[RegexFrame.captures], consts[Int(entry.caps)])
			listPush(regs[RegexFrame.captures], regs[RegexFrame.result])
		}
		return makeMatch(target: target, from: regs[RegexFrame.from].intValue, to: Int64(to), captures: regs[RegexFrame.captures])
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
		return heap.text(ofMatchTarget: target, from: from, to: to)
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

	// `Match.gist`: the matched text in corner brackets, then one line per
	// named capture.
	static func matchGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.isMatch(invocant) else {
			return runtime.heap.makeStr("(\(runtime.typeName(of: invocant)))")
		}
		// The text is put together in Swift memory before the one allocation.
		var text = "｢\(runtime.matchedText(of: invocant))｣"
		let captures = runtime.heap.field(invocant.ref, MatchLayout.captures)
		if captures.isObject {
			let count = runtime.heap.listCount(captures.ref)
			var index = 0
			while index + 1 < count {
				let name = runtime.heap.listSlot(captures.ref, Int64(index))
				let capture = runtime.heap.listSlot(captures.ref, Int64(index + 1))
				text += "\n \(runtime.heap.string(of: name)) => ｢\(runtime.matchedText(of: capture))｣"
				index += 2
			}
		}
		return runtime.heap.makeStr(text)
	}

	// `Match.Bool`: a match is true, the type object is not.
	static func matchBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(runtime.isMatch(arguments[0]))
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
