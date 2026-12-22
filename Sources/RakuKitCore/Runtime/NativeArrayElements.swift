// What sets the elements of `array[T]` apart from natively typed variables,
// and the join of two buffers of bytes. The types themselves are made by the
// library.
//
// An element is an ordinary natively typed container, which knows nothing of
// the array it lies in. A refused assignment has to say which element it
// was, so the descriptor all elements share names the array, and the place
// is looked for once an assignment has failed. Nothing here runs on the way
// of an assignment that succeeds.

extension DescriptorLayout {
	/// Only in the descriptor of the elements of a native array: the array.
	/// The descriptor of an attribute without a value has another field in
	/// this place; the two are told apart by their number of fields.
	static var nativeArray: Int { 3 }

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
	///   - array: The array the elements lie in, in rooted memory.
	/// - Returns: The descriptor; the caller roots it, by storing it into
	///   the array.
	public mutating func makeNativeElementDescriptor(
		_ native: ParameterInfo.Native, name: String, element: TypeID, of array: ObjRef
	) -> ObjRef {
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
		heap.setField(descriptor, DescriptorLayout.nativeArray, .object(array))
		heap.setField(descriptor, DescriptorLayout.nativeElementType, .object(types.typeObject(of: element)))
		return descriptor
	}

	// The descriptor for the elements of an array made like one of a native
	// type: that of the model, but for the array it names. Both arrays lie
	// in rooted memory; the result is not rooted.
	@inline(never)
	mutating func makeNativeElementDescriptor(like model: ObjRef, of array: ObjRef) -> ObjRef {
		let old = heap.field(model, ListLayout.descriptor).ref
		guard Int(heap.header(of: old).fieldCount) == DescriptorLayout.nativeElementFieldCount else {
			return old
		}
		let fresh = heap.allocate(
			type: .containerDescriptor,
			fieldCount: DescriptorLayout.nativeElementFieldCount,
			aux: heap.aux(of: old)
		)
		for field in 0..<DescriptorLayout.nativeElementFieldCount {
			heap.setField(fresh, field, heap.field(old, field))
		}
		heap.setField(fresh, DescriptorLayout.nativeArray, .object(array))
		return fresh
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
		let array = heap.field(descriptor, DescriptorLayout.nativeArray)
		var place: Int?
		if heap.field(container, ScalarLayout.descriptor) == .object(core.vivifyDescriptor) {
			let index = heap.field(container, VivifierLayout.index)
			place = index.isInt ? Int(index.intValue) : nil
		} else {
			var index = 0
			let count = heap.reifiedCount(array.ref)
			while index < count {
				let slot = heap.listSlot(array.ref, Int64(index))
				if slot.isContainer && slot.ref == container {
					place = index
					break
				}
				index += 1
			}
		}
		guard let number = place else {
			// An element on its way into the array has no place yet: what
			// adds it says what was refused.
			return error
		}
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

	// A slice of a native array taken with a range, the star or code, which
	// is of the type of the array. It holds the containers of `slice`, so
	// that assigning to it assigns to the elements, and is therefore a list
	// of that type and no array of its own.
	@inline(never)
	mutating func nativeSlice(_ slice: Value, of array: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(slice)
		let count = heap.listCount(slice.ref)
		let result = heap.keep(makeEmptyList(type: heap.typeID(of: array), capacity: count))
		var index = 0
		while index < count {
			listPush(result, heap.listSlot(slice.ref, Int64(index)))
			index += 1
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
