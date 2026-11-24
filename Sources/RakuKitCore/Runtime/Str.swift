// String objects: a heap cell that carries a Swift `String`.

extension Heap {
	/// Creates a string object.
	///
	/// Every `Str` is created here: this is the single point through which
	/// text enters the heap.
	///
	/// - Parameter string: The text.
	/// - Returns: The new object as a value. Like every allocation this can
	///   start a collection first.
	public mutating func makeStr(_ string: String) -> Value {
		let ref = allocateWithPayload(type: .str, payload: StrPayload(string: string), kind: .str)
		return .object(ref)
	}

	/// Tells whether a value is a defined string. A container reference is
	/// not; read its content first.
	@inlinable @inline(__always)
	public func isStr(_ value: Value) -> Bool {
		guard value.isObject || value.isNativeStr else {
			return false
		}
		return header(of: value.ref).payloadKind.raw == PayloadKind.str.raw
	}

	/// The text of a string object.
	///
	/// - Parameter value: A value for which ``isStr(_:)`` is true.
	@inlinable @inline(__always)
	public func string(of value: Value) -> String {
		// Inlinable, so that a caller in another module reads the payload
		// in place too: as a plain call this method receives a copy of the
		// whole heap structure.
		precondition(isStr(value), "string(of:) called on a value that is not a string")
		return payload(of: value.ref, as: StrPayload.self).pointee.string
	}
}
