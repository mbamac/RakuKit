// Cells of plain bytes: data a code object carries as a constant.
//
//   payload + 0   Int      number of bytes
//   payload + 8   UInt8…   the bytes
//
// The bytes lie inside the cell, so they live exactly as long as the object
// and are freed without any action.

extension Heap {
	/// Creates a cell of plain bytes.
	///
	/// - Parameter bytes: The content.
	/// - Returns: The object; not rooted.
	public mutating func makeBytes(_ bytes: [UInt8]) -> ObjRef {
		let cell = allocate(type: .storage, payloadBytes: 8 + bytes.count, payloadKind: .bytes)
		let memory = payloadPointer(cell)
		memory.storeBytes(of: bytes.count, as: Int.self)
		var index = 0
		while index < bytes.count {
			memory.storeBytes(of: bytes[index], toByteOffset: 8 + index, as: UInt8.self)
			index += 1
		}
		return cell
	}

	/// Tells whether a value is a cell of plain bytes.
	@inlinable @inline(__always)
	public func isBytes(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.bytes.raw
	}

	/// The bytes of a cell made by ``makeBytes(_:)``.
	///
	/// - Returns: The bytes in place; valid as long as the object is alive.
	@inlinable @inline(__always)
	public func bytes(of cell: ObjRef) -> UnsafeRawBufferPointer {
		let memory = payloadPointer(cell)
		return UnsafeRawBufferPointer(start: UnsafeRawPointer(memory + 8), count: memory.load(as: Int.self))
	}
}
