// Indexing a `Match` by position (`$m[0]`) and by name (`$m<x>`), with the
// existence checks of both. The subscript functions of lists and hashes call
// these for a value that is a match.

extension Runtime {
	/// The capture of a `Match` at a number: the `Match` the group made, an
	/// `Array` of them for a group that can match more than once, or `Nil`
	/// when there is no such group.
	///
	/// - Parameters:
	///   - match: A value for which ``isMatch(_:)`` is true.
	///   - position: The number of the group.
	/// - Returns: The capture, not rooted by this function.
	public func matchCapture(of match: Value, at position: Int) -> Value {
		let list = matchPositionalCaptures(of: match)
		guard list.isObject, position >= 0 else {
			return nilValue
		}
		let slot = heap.listSlot(list.ref, Int64(position))
		return slot.isAbsent ? nilValue : slot
	}

	/// The capture of a `Match` under a name; `Nil` when there is none.
	///
	/// - Parameters:
	///   - match: A value for which ``isMatch(_:)`` is true.
	///   - name: The name of the capture.
	/// - Returns: The capture, not rooted by this function.
	public func matchCapture(of match: Value, named name: String) -> Value {
		let list = matchNamedCaptures(of: match)
		guard list.isObject else {
			return nilValue
		}
		let count = heap.listCount(list.ref)
		var index = 0
		while index + 1 < count {
			if heap.string(of: heap.listSlot(list.ref, Int64(index))) == name {
				let slot = heap.listSlot(list.ref, Int64(index + 1))
				return slot.isAbsent ? nilValue : slot
			}
			index += 2
		}
		return nilValue
	}
}
