// Swift values stored inside heap cells.

extension Heap {
	/// Registers a Swift type that will be stored as a payload in heap cells.
	///
	/// A payload is an initialized Swift value placed after the traced fields
	/// of an object: the `String` of a string object, a file handle. The heap
	/// remembers how to deinitialize the type and does so exactly once for
	/// every cell that carries it: when the collector frees the cell, or when
	/// the heap itself is destroyed.
	///
	/// - Parameter type: The payload type; its alignment must not exceed 16.
	/// - Returns: The kind to pass to
	///   ``allocateWithPayload(type:payload:kind:fieldCount:flags:aux:)``.
	///   At most 255 kinds can be registered in one heap.
	public mutating func registerPayloadKind<T>(_ type: T.Type) -> PayloadKind {
		precondition(payloadKindCount < 256, "too many payload kinds")
		precondition(MemoryLayout<T>.alignment <= Heap.granuleBytes, "a payload cannot be aligned stricter than a granule")
		let kind = PayloadKind(raw: UInt8(payloadKindCount))
		let entry = PayloadEntry(
			finalize: { pointer in
				_ = pointer.assumingMemoryBound(to: T.self).deinitialize(count: 1)
			},
			stride: MemoryLayout<T>.stride
		)
		(payloadEntries + payloadKindCount).initialize(to: entry)
		payloadKindCount += 1
		return kind
	}

	/// Reserves a kind number for a representation that keeps plain data in
	/// the untraced bytes of its cells instead of a Swift value: the limbs
	/// of a big integer, for example.
	///
	/// Such a kind only names the representation in the object header, so
	/// that it can be recognized whatever the type of the object. Cells of
	/// the kind are allocated with
	/// ``allocate(type:fieldCount:payloadBytes:flags:payloadKind:aux:)``,
	/// never get the flag of a payload to deinitialize, and are freed
	/// without any action.
	///
	/// - Returns: The kind. The numbers come from the same sequence as
	///   those of ``registerPayloadKind(_:)``, so the two never collide.
	public mutating func registerRawKind() -> PayloadKind {
		precondition(payloadKindCount < 256, "too many payload kinds")
		let kind = PayloadKind(raw: UInt8(payloadKindCount))
		// The stride of zero matches no Swift payload, which keeps the
		// payload accessors from accepting such a cell.
		let entry = PayloadEntry(finalize: { _ in }, stride: 0)
		(payloadEntries + payloadKindCount).initialize(to: entry)
		payloadKindCount += 1
		return kind
	}

	/// Allocates an object that carries a Swift payload.
	///
	/// Like every allocation this can start a collection first.
	///
	/// - Parameters:
	///   - type: The internal type of the object.
	///   - payload: The value to store; the heap takes over its lifetime.
	///   - kind: The kind registered for the type of `payload`.
	///   - fieldCount: Number of traced fields in front of the payload.
	///   - flags: See ``allocate(type:fieldCount:payloadBytes:flags:payloadKind:aux:)``.
	///   - aux: Initial content of the header's free 16 bits.
	/// - Returns: The reference to the new object.
	public mutating func allocateWithPayload<T>(
		type: TypeID,
		payload: T,
		kind: PayloadKind,
		fieldCount: Int = 0,
		flags: ObjectHeader.Flags = [],
		aux: UInt16 = 0
	) -> ObjRef {
		precondition(
			kind.raw != 0 && Int(kind.raw) < payloadKindCount && payloadEntries[Int(kind.raw)].stride == MemoryLayout<T>.stride,
			"the payload kind does not match the payload type"
		)
		// The cell is created without the flag and gets it only once the
		// payload is in place, so a cell never promises a payload it lacks.
		let ref = allocate(
			type: type,
			fieldCount: fieldCount,
			payloadBytes: MemoryLayout<T>.stride,
			flags: flags,
			payloadKind: kind,
			aux: aux
		)
		payloadPointer(ref).initializeMemory(as: T.self, repeating: payload, count: 1)
		let header = headerPointer(Int(ref.index))
		header.pointee.flags = ObjectHeader.Flags(rawValue: header.pointee.flags.rawValue | ObjectHeader.Flags.finalizable.rawValue)
		return ref
	}

	/// The payload of an object, for reading and for in-place changes.
	///
	/// - Parameters:
	///   - ref: An object allocated with a payload of type `T`.
	///   - type: The payload type; checked against the registered kind in
	///     debug builds only.
	/// - Returns: A pointer that stays valid as long as the object is alive.
	@inlinable @inline(__always)
	public func payload<T>(of ref: ObjRef, as type: T.Type) -> UnsafeMutablePointer<T> {
		#if DEBUG
		checkPayload(ref, stride: MemoryLayout<T>.stride)
		#endif
		return payloadPointer(ref).assumingMemoryBound(to: T.self)
	}

	@usableFromInline
	func checkPayload(_ ref: ObjRef, stride: Int) {
		checkObject(ref)
		let header = headerPointer(Int(ref.index)).pointee
		let kind = Int(header.payloadKind.raw)
		if !header.isFinalizable || kind == 0 || kind >= payloadKindCount || payloadEntries[kind].stride != stride {
			fatalError("RakuKit heap: object \(ref.index) does not carry the requested payload")
		}
	}
}
