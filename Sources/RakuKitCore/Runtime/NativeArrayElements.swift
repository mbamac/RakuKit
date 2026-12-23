// What sets the elements of `array[T]` apart from natively typed variables,
// and the join of two buffers of bytes. The types themselves are made by the
// library.
//
// The elements lie in the array without containers (`PackedArrays.swift`).
// The descriptor the array keeps for them is that of a natively typed
// variable with one field more: the type the program names the elements
// with, which the failure of a store names. Nothing here runs on the way
// of an assignment that succeeds.

extension DescriptorLayout {
	/// Only in the descriptor of the elements of a native array: the type
	/// object of the type the array was declared with (`int8`).
	static var nativeElementType: Int { 4 }

	/// Number of fields of the descriptor of the elements of a native
	/// array.
	static var nativeElementFieldCount: Int { 5 }
}

extension Runtime {
	/// Creates the descriptor of the elements of an array of a native type.
	///
	/// - Parameters:
	///   - native: The native type.
	///   - name: The name of an element, for messages.
	///   - element: The type as the program names it.
	/// - Returns: The descriptor; the caller roots it, by storing it into
	///   the array.
	mutating func makeNativeElementDescriptor(_ native: ParameterInfo.Native, name: String, element: TypeID) -> ObjRef {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let plain = makeNativeDescriptor(native, name: name)
		heap.protect(.object(plain))
		let descriptor = heap.allocate(
			type: .containerDescriptor,
			fieldCount: DescriptorLayout.nativeElementFieldCount,
			aux: heap.aux(of: plain)
		)
		for field in 0..<DescriptorLayout.fieldCount {
			heap.setField(descriptor, field, heap.field(plain, field))
		}
		heap.setField(descriptor, DescriptorLayout.nativeElementType, .object(types.typeObject(of: element)))
		return descriptor
	}

	/// The word messages have for the elements of an array of a native
	/// type: `int`, `uint`, `num` or `str`; `nil` for any other value.
	public func nativeArrayKind(_ array: Value) -> String? {
		guard heap.isArray(array) else {
			return nil
		}
		let descriptor = heap.field(array.ref, ListLayout.descriptor)
		guard descriptor.isObject else {
			return nil
		}
		let flags = DescriptorFlags(rawValue: heap.aux(of: descriptor.ref))
		return flags.isDisjoint(with: .native) ? nil : nativeKindName(nativeType(of: flags))
	}

	func nativeKindName(_ native: ParameterInfo.Native) -> String {
		switch native.kind {
		case .num:
			return "num"
		case .str:
			return "str"
		default:
			return native.isUnsigned ? "uint" : "int"
		}
	}

	// The failure of an assignment to an element of a native array, made
	// from `error`, that of any natively typed container, which is pending.
	// `error` itself for a container that lies in no such array, and for a
	// number that is only too large. `descriptor` is that of the elements,
	// also when the container still stands for a missing one.
	@inline(never)
	mutating func nativeElementRefused(_ error: Raise, _ value: Value, _ container: ObjRef, _ descriptor: ObjRef) -> Raise {
		let flags = DescriptorFlags(rawValue: heap.aux(of: descriptor))
		let content = heap.decont(value)
		let native = nativeType(of: flags)
		guard Int(heap.header(of: descriptor).fieldCount) == DescriptorLayout.nativeElementFieldCount,
			!(native.kind == .int && heap.isInteger(content)), !heap.isJunction(content)
		else {
			return error
		}
		// Only an assignment written straight to the subscript names the
		// element: the container made for it says so by its size. A
		// store through the topic of a loop or through a slice fails as
		// the value alone does.
		guard let target = packedReferenceTarget(container),
			Int(heap.header(of: container).fieldCount) == PackedReferenceLayout.assignmentFieldCount,
			heap.field(container, PackedReferenceLayout.isTopic) != .bool(true)
		else {
			return error
		}
		let number = target.index
		clearPendingFailure()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(descriptor))
		heap.protect(content)
		return nativeElementFailure(
			"assignment to \(nativeKindName(native)) array element #\(number)",
			got: content, expected: heap.field(descriptor, DescriptorLayout.nativeElementType))
	}

	/// The failure of a value of a type the elements of a native array do
	/// not have.
	///
	/// - Parameters:
	///   - operation: What was done, as the message names it (`push to
	///     int array`).
	///   - got: The value, outside of a container; in rooted memory.
	///   - expected: The type object of the type of the elements.
	public mutating func nativeElementFailure(_ operation: String, got: Value, expected: Value) -> Raise {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let shown = describeAsWritten(got)
		let done = heap.keep(heap.makeStr(operation))
		let exception = heap.keep(
			makeException(
				.typeCheck,
				message: "Type check failed in \(operation); expected \(typeName(of: expected)) but got \(shown)",
				fields: [(name: "operation", value: done), (name: "got", value: got), (name: "expected", value: expected)]
			))
		return raise(exception: exception)
	}

	// The failure of `@native[0] := …`: an element of a native array is no
	// variable another one could stand for.
	@inline(never)
	mutating func nativeBindingRefused(_ kind: String) -> Raise {
		let target = "a native \(kind) array"
		return raise(.bind, "Cannot bind to \(target)", fields: [FaultField("target", .string(target))])
	}

	// The failure of `@native[0]:delete`: every place of a native array has
	// a value.
	@inline(never)
	mutating func nativeDeletionRefused(_ kind: String) -> Raise {
		let target = "a native \(kind) array"
		return raise(ExceptionName("X::Delete"), "Cannot delete from \(target)", fields: [FaultField("target", .string(target))])
	}

	// A slice of an array of a native type that is read with a range, the
	// star or code: the star gives the array itself, anything else a new
	// array of the same type with the values of `slice`, the list of the
	// elements. An array with a fixed shape gives that list. The slice and
	// the array lie in rooted memory; the result is not rooted.
	@inline(never)
	mutating func nativeSlice(_ slice: Value, of array: Value, index: Value) throws(Raise) -> Value {
		if isWhateverValue(heap.decont(index)) {
			return array
		}
		if heap.isShaped(array) {
			return slice
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let count = heap.listCount(slice.ref)
		let result = heap.keep(makePackedArray(like: array.ref, capacity: count))
		var position = 0
		while position < count {
			try packedPush(result.ref, heap.elementValue(slice.ref, Int64(position)))
			position += 1
		}
		return result
	}

	// MARK: Buffers

	// Whether both operands are buffers of bytes, which `~` joins to a
	// buffer.
	@inline(never)
	func areBuffers(_ lhs: Value, _ rhs: Value) -> Bool {
		guard let blob = findType(named: "Blob") else {
			return false
		}
		let left = heap.decont(lhs)
		let right = heap.decont(rhs)
		guard heap.isList(left), heap.isList(right), heap.isDefined(left), heap.isDefined(right) else {
			return false
		}
		return types.isSubtype(heap.typeID(of: left), of: blob) && types.isSubtype(heap.typeID(of: right), of: blob)
	}

	// The bytes of two buffers in a new one: of their type when they have
	// the same, a `Buf` otherwise. Not rooted.
	@inline(never)
	mutating func joinedBuffers(_ lhs: Value, _ rhs: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let parts = [heap.decont(lhs), heap.decont(rhs)]
		for part in parts {
			heap.protect(part)
		}
		var type = heap.typeID(of: parts[0])
		if type != heap.typeID(of: parts[1]), let buf = findType(named: "Buf") {
			type = buf
		}
		let result = heap.keep(makeEmptyList(type: type, capacity: heap.listCount(parts[0].ref) + heap.listCount(parts[1].ref)))
		for part in parts {
			var index = 0
			let count = heap.listCount(part.ref)
			while index < count {
				listPush(result, heap.listSlot(part.ref, Int64(index)))
				index += 1
			}
		}
		return result
	}
}
