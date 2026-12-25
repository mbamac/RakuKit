// Arrays whose elements have no containers: the arrays of native types.
//
// Such an array is a positional object with the flags `array`, `guarded`
// and `packed` and the fields of `ExtendedListLayout`. Its elements lie in
// one cell:
//
//   - numbers of 1, 2, 4 or 8 bytes each in a cell of plain bytes, whose
//     header says in its free bits which native type one element is
//     (`int8` … `int32`, `uint8` … `uint32`, `int`, `num32`, `num`);
//   - values in the fields of an ordinary storage cell, for the two types
//     whose elements can be objects of the heap: `str`, and `uint64`,
//     which holds a long `Int` from 2⁶³ up.
//
// The elements start at the place `ExtendedListLayout.start` of the cell,
// so taking one off the front moves nothing, and the cell is replaced by a
// larger one when it is full. The collector never looks into the bytes;
// an image of the heap copies them as the plain memory they are.
//
// The field `ListLayout.count` of such an array reads zero for ever. The
// inline path of the subscript instruction therefore finds no element and
// leaves the array to `CoreLists.atPos`, without a test of its own. Every
// other reader goes by `Heap.listCount` and `Heap.listSlot`, which know of
// the flag, and is given the elements as plain values.
//
// An element that has to be a container (an argument, the topic of a
// loop, the target of `++`) is the container that stands for a missing
// element of an array, with the array as its owner
// (`packedReference`): it reads as the element was when it was made, and
// an assignment to it stores into the array (`attachVivifier`).

// The container that stands for an element of an array without containers
// has the fields of `VivifierLayout`. One made for an assignment written
// straight to the subscript (`@a[0] = 200`) is told apart by two fields
// more, which hold nothing: after the store it reads as the value that was
// assigned, not as what the array made of it.
enum PackedReferenceLayout {
	static var assignmentFieldCount: Int { VivifierLayout.fieldCount + 2 }

	// In the container an array keeps for elements needed only for a
	// moment: `True` while it stands for the topic of a turn of a loop.
	// A value of another type stored through it then fails as the value
	// alone does; stored through the target of an assignment written to
	// a subscript, the failure names the element.
	static var isTopic: Int { VivifierLayout.fieldCount }
}

enum CorePackedArrays {
	// See `Runtime.newPackedArrayRoutineName`.
	static func new(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.newPackedArrayRoutineName, &runtime)
		let model = arguments[0]
		guard runtime.heap.isPacked(model) else {
			throw runtime.fail(.invalidOperand, "\(Runtime.newPackedArrayRoutineName) needs an array of a native type")
		}
		return runtime.makePackedArray(like: model.ref)
	}

	// See `Runtime.packedBindingCheckRoutineName`.
	static func checkBinding(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.packedBindingCheckRoutineName, &runtime)
		let value = runtime.heap.decont(arguments[0])
		guard runtime.heap.isPacked(value), runtime.heap.isDefined(value) else {
			let shown = runtime.describeAsWritten(value)
			throw runtime.raise(
				.typeCheckBinding,
				"Type check failed in binding; expected an array of a native type but got \(shown)."
					+ " You have to pass an explicitly typed array, not one that just might happen to contain elements of the correct type.")
		}
		return arguments[0]
	}

	// See `Runtime.packedElementStoreRoutineName`.
	static func storeElement(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, Runtime.packedElementStoreRoutineName, &runtime)
		let target = arguments[0]
		let index = arguments[1]
		// An array with a fixed shape goes the way of any subscript, which
		// knows its dimensions.
		if index.isInt && index.intValue >= 0 && runtime.heap.isPacked(target) && !runtime.heap.isShaped(target) {
			do {
				try runtime.packedStore(arguments[2], into: target.ref, at: Int(index.intValue))
			} catch {
				throw runtime.packedElementRefused(error, arguments[2], target.ref, at: Int(index.intValue))
			}
			return runtime.heap.decont(arguments[2])
		}
		// Anything else is the store of any subscript.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let element = runtime.heap.keep(try runtime.elements(of: target, at: index, positional: true, forStore: true))
		try runtime.assign(arguments[2], to: element)
		return element
	}
}

extension Runtime {
	// The failure of a store into an element of an array without
	// containers, made from `error`, that of a value the native type does
	// not take, which is pending: it names the element. `error` itself
	// for a number that is only too large. The array and the value lie
	// in rooted memory.
	@inline(never)
	mutating func packedElementRefused(_ error: Raise, _ value: Value, _ array: ObjRef, at index: Int) -> Raise {
		let descriptor = heap.field(array, ListLayout.descriptor).ref
		let content = heap.decont(value)
		let native = packedElement(of: array)
		guard Int(heap.header(of: descriptor).fieldCount) == DescriptorLayout.nativeElementFieldCount,
			!(native.kind == .int && heap.isInteger(content)), !heap.isJunction(content)
		else {
			return error
		}
		clearPendingFailure()
		return nativeElementFailure(
			"assignment to \(nativeKindName(native)) array element #\(index)",
			got: content, expected: heap.field(descriptor, DescriptorLayout.nativeElementType))
	}

	/// The largest number of elements an array without containers takes;
	/// storing beyond it fails instead of using up the heap.
	public static let maximumPackedElements = 1 << 31

	/// The native types an array without containers can have elements of.
	public static let packedElementTypes: [ParameterInfo.Native] = [
		.int, .num, .str, .int8, .int16, .int32, .uint8, .uint16, .uint32, .uint64, .num32,
	]

	/// Number of bytes one element of a native type takes in an array
	/// without containers: 1, 2, 4 or 8 for a number that lies in the
	/// cell of bytes, 16 for `str` and `uint64`, whose elements are values
	/// in the fields of the storage cell.
	public static func packedBytesPerElement(_ native: ParameterInfo.Native) -> Int {
		switch native {
		case .int8, .uint8:
			return 1
		case .int16, .uint16:
			return 2
		case .int32, .uint32, .num32:
			return 4
		case .int, .num:
			return 8
		case .str, .uint64, .none:
			return 16
		}
	}

	// Whether the elements of a native type are values in the fields of
	// the storage cell.
	static func packedInFields(_ native: ParameterInfo.Native) -> Bool {
		native == .str || native == .uint64
	}

	// MARK: Making

	/// Makes an array without elements whose elements have no containers.
	///
	/// - Parameters:
	///   - type: The type of the object: `Array`, or a type of positional
	///     objects of a library.
	///   - element: The native type of the elements; not `.none`.
	///   - elementType: The type the program names the elements with
	///     (`int8`), for the failure of a store; left out, the failure is
	///     that of a natively typed variable.
	///   - name: The name of the variable, for messages.
	///   - capacity: Number of elements to make room for.
	/// - Returns: The array; not rooted.
	public mutating func makePackedArray(
		type: TypeID = .array, element: ParameterInfo.Native, elementType: TypeID? = nil, name: String = "", capacity: Int = 0
	) -> Value {
		precondition(element != .none, "an array without containers needs a native type")
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let flags: ListFlags = [.array, .guarded, .packed]
		let array = heap.keep(
			.object(
				heap.allocate(
					type: type, fieldCount: instanceFieldCount(of: type, atLeast: ExtendedListLayout.fieldCount), payloadKind: .list,
					aux: flags.rawValue)))
		heap.setField(array.ref, ListLayout.count, .int(0))
		heap.setField(array.ref, ExtendedListLayout.count, .int(0))
		heap.setField(array.ref, ExtendedListLayout.start, .int(0))
		let descriptor: ObjRef
		if let elementType {
			descriptor = makeNativeElementDescriptor(element, name: name, element: elementType)
		} else {
			descriptor = makeNativeDescriptor(element, name: name)
		}
		heap.setField(array.ref, ListLayout.descriptor, .object(descriptor))
		if capacity > 0 {
			let storage = allocatePackedStorage(element, capacity: capacity)
			heap.setField(array.ref, ListLayout.storage, .object(storage))
		}
		return array
	}

	// An array without elements like another one: of its type, with its
	// descriptor. The model lies in rooted memory; the result is not
	// rooted.
	mutating func makePackedArray(like model: ObjRef, capacity: Int = 0) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let flags: ListFlags = [.array, .guarded, .packed]
		let array = heap.keep(
			.object(
				heap.allocate(
					type: heap.header(of: model).typeID,
					fieldCount: instanceFieldCount(of: heap.header(of: model).typeID, atLeast: ExtendedListLayout.fieldCount),
					payloadKind: .list, aux: flags.rawValue)))
		heap.setField(array.ref, ListLayout.count, .int(0))
		heap.setField(array.ref, ExtendedListLayout.count, .int(0))
		heap.setField(array.ref, ExtendedListLayout.start, .int(0))
		heap.setField(array.ref, ListLayout.descriptor, heap.field(model, ListLayout.descriptor))
		if capacity > 0 {
			let storage = allocatePackedStorage(packedElement(of: model), capacity: capacity)
			heap.setField(array.ref, ListLayout.storage, .object(storage))
		}
		return array
	}

	// A cell for `capacity` elements of a native type. Its bytes are zero
	// and its fields absent. Not rooted.
	mutating func allocatePackedStorage(_ native: ParameterInfo.Native, capacity: Int) -> ObjRef {
		if Runtime.packedInFields(native) {
			return heap.allocate(type: .storage, fieldCount: capacity)
		}
		return heap.allocate(
			type: .storage, payloadBytes: capacity * Runtime.packedBytesPerElement(native), aux: UInt16(native.rawValue))
	}

	// MARK: Asking

	/// The native type of the elements of an array without containers.
	///
	/// - Parameter array: An array ``Heap/isPacked(_:)`` is true for.
	///
	/// Always inlined, like the other small askers of this file: called
	/// as a function from code that changes the runtime, one that only
	/// reads it is handed a copy of the whole runtime.
	@inline(__always)
	public func packedElement(of array: ObjRef) -> ParameterInfo.Native {
		let descriptor = heap.field(array, ListLayout.descriptor).ref
		return nativeType(of: DescriptorFlags(rawValue: heap.aux(of: descriptor)))
	}

	/// Number of elements the storage cell of an array without containers
	/// has room for, the place in front of its first element included.
	@inline(__always)
	public func packedCapacity(of array: ObjRef) -> Int {
		let storage = heap.field(array, ListLayout.storage)
		guard storage.isObject else {
			return 0
		}
		let cell = heap.header(of: storage.ref)
		if cell.fieldCount != 0 {
			return Int(cell.fieldCount)
		}
		// A cell of bytes says itself what one element is.
		let native = ParameterInfo.Native(rawValue: UInt8(truncatingIfNeeded: cell.aux)) ?? .int
		let bytes = (Int(cell.sizeGranules) - 1) << 4
		return bytes / Runtime.packedBytesPerElement(native)
	}

	/// Number of bytes of the heap the storage cell of an array without
	/// containers takes, its header included; zero for an array that
	/// never held an element.
	public func packedStorageBytes(of array: ObjRef) -> Int {
		let storage = heap.field(array, ListLayout.storage)
		guard storage.isObject else {
			return 0
		}
		return Int(heap.header(of: storage.ref).sizeGranules) << 4
	}

	// The number of elements and the place of the first one.
	@inline(__always)
	func packedCount(_ array: ObjRef) -> Int {
		Int(heap.field(array, ExtendedListLayout.count).intValue)
	}

	@inline(__always)
	func packedStart(_ array: ObjRef) -> Int {
		Int(heap.field(array, ExtendedListLayout.start).intValue)
	}

	// What a place nothing was stored into reads as: zero, or the empty
	// string. The descriptor of the elements keeps it alive.
	@inline(__always)
	func packedDefault(_ array: ObjRef) -> Value {
		heap.field(heap.field(array, ListLayout.descriptor).ref, DescriptorLayout.defaultValue)
	}

	// MARK: The cell

	// Puts a value into a place of a storage cell. The value is one
	// `unbox` gave for the native type: a small `Int`, a `Num`, or for
	// the types that lie in fields any value. Nothing is allocated.
	mutating func packedPut(_ storage: ObjRef, _ position: Int, _ value: Value, _ native: ParameterInfo.Native) {
		if Runtime.packedInFields(native) {
			heap.setField(storage, position, value)
			return
		}
		let bytes = heap.payloadPointer(storage)
		switch native {
		case .int:
			bytes.storeBytes(of: value.intValue, toByteOffset: position << 3, as: Int64.self)
		case .num:
			bytes.storeBytes(of: value.numValue, toByteOffset: position << 3, as: Double.self)
		case .num32:
			bytes.storeBytes(of: Float(value.numValue), toByteOffset: position << 2, as: Float.self)
		case .int8, .uint8:
			bytes.storeBytes(of: UInt8(truncatingIfNeeded: value.intValue), toByteOffset: position, as: UInt8.self)
		case .int16, .uint16:
			bytes.storeBytes(of: UInt16(truncatingIfNeeded: value.intValue), toByteOffset: position << 1, as: UInt16.self)
		case .int32, .uint32:
			bytes.storeBytes(of: UInt32(truncatingIfNeeded: value.intValue), toByteOffset: position << 2, as: UInt32.self)
		case .str, .uint64, .none:
			break
		}
	}

	// Copies `count` elements from one storage cell to another one, or
	// within one cell to places that do not overlap the source.
	mutating func packedMove(
		from source: ObjRef, _ sourcePosition: Int, to target: ObjRef, _ targetPosition: Int, count: Int, _ native: ParameterInfo.Native
	) {
		guard count > 0 else {
			return
		}
		if Runtime.packedInFields(native) {
			var index = 0
			while index < count {
				heap.setField(target, targetPosition + index, heap.field(source, sourcePosition + index))
				index += 1
			}
			return
		}
		let width = Runtime.packedBytesPerElement(native)
		let from = UnsafeRawPointer(heap.payloadPointer(source)) + sourcePosition * width
		(heap.payloadPointer(target) + targetPosition * width).copyMemory(from: from, byteCount: count * width)
	}

	// Makes the places `first ..< first + count` of a storage cell read as
	// nothing stored: zero bytes, or the value given in every field
	// (absent for places that are no elements any more, so that the cell
	// does not keep their objects alive).
	mutating func packedFill(_ storage: ObjRef, _ first: Int, count: Int, _ native: ParameterInfo.Native, with value: Value) {
		guard count > 0 else {
			return
		}
		if Runtime.packedInFields(native) {
			var index = 0
			while index < count {
				heap.setField(storage, first + index, value)
				index += 1
			}
			return
		}
		let width = Runtime.packedBytesPerElement(native)
		(heap.payloadPointer(storage) + first * width).initializeMemory(as: UInt8.self, repeating: 0, count: count * width)
	}

	// Makes room for `needed` elements behind the place of the first one,
	// in a new cell when the one there is too small. The array lies in
	// rooted memory.
	mutating func packedReserve(_ array: ObjRef, _ needed: Int) throws(Raise) {
		guard needed <= Runtime.maximumPackedElements else {
			throw raise(.adHoc, "Cannot have more than \(Runtime.maximumPackedElements) elements in a native array")
		}
		let start = packedStart(array)
		if start + needed <= packedCapacity(of: array) {
			return
		}
		let native = packedElement(of: array)
		let count = packedCount(array)
		// The old cell stays alive through the array while the new one is
		// made; objects do not move, so it is read afterwards.
		let grown = allocatePackedStorage(native, capacity: max(needed, count * 2, 4))
		let old = heap.field(array, ListLayout.storage)
		if old.isObject {
			packedMove(from: old.ref, start, to: grown, 0, count: count, native)
		}
		heap.setField(array, ListLayout.storage, .object(grown))
		heap.setField(array, ExtendedListLayout.start, .int(0))
	}

	// Makes the array `count` elements long, which is not shorter than it
	// is: the new places read as nothing stored. The array lies in rooted
	// memory.
	mutating func packedExtend(_ array: ObjRef, to count: Int) throws(Raise) {
		let old = packedCount(array)
		guard count > old else {
			return
		}
		if heap.aux(of: array) & ListFlags.shaped.rawValue != 0 {
			throw raise(.adHoc, "Index \(count - 1) for dimension 1 out of range (must be 0..\(old - 1))")
		}
		try packedReserve(array, count)
		let storage = heap.field(array, ListLayout.storage).ref
		packedFill(storage, packedStart(array) + old, count: count - old, packedElement(of: array), with: packedDefault(array))
		heap.setField(array, ExtendedListLayout.count, .int(Int64(count)))
	}

	// Makes the array no longer than `count` elements.
	mutating func packedTruncate(_ array: ObjRef, to count: Int) {
		let old = packedCount(array)
		guard count >= 0, count < old else {
			return
		}
		let storage = heap.field(array, ListLayout.storage).ref
		packedFill(storage, packedStart(array) + count, count: old - count, packedElement(of: array), with: .absent)
		heap.setField(array, ExtendedListLayout.count, .int(Int64(count)))
		if count == 0 {
			heap.setField(array, ExtendedListLayout.start, .int(0))
		}
	}

	// MARK: Storing

	/// Stores a value into an element of an array without containers. The
	/// value is cut down to the native type of the elements; an array
	/// that is too short grows, and the places in between read as zero or
	/// as the empty string.
	///
	/// - Parameters:
	///   - value: The value; a container is replaced by its content.
	///   - array: The array, in rooted memory.
	///   - index: The position, not negative.
	/// - Returns: What the array took, not rooted when it is a long `Int`
	///   or a string the array no longer holds.
	/// - Throws: ``Raise`` when the value is not of the kind the native
	///   type takes, or the index is too large; the array is then as it
	///   was.
	@discardableResult
	public mutating func packedStore(_ value: Value, into array: ObjRef, at index: Int) throws(Raise) -> Value {
		// The common stores first, in line: a small `Int` or a `Num` into
		// an element there is of an array of full machine words. Nothing
		// is allocated and nothing called.
		// The element behind the last one is as common (`push`): it only
		// needs room in the cell there is.
		let held = heap.field(array, ListLayout.storage)
		let length = Int(heap.field(array, ExtendedListLayout.count).intValue)
		if held.isObject, index >= 0, index <= length {
			let cell = heap.header(of: held.ref)
			let place = index &+ Int(heap.field(array, ExtendedListLayout.start).intValue)
			let fits = index < length
				|| (place < ((Int(cell.sizeGranules) - 1) << 1) && heap.aux(of: array) & ListFlags.shaped.rawValue == 0)
			if fits, cell.fieldCount == 0 {
				if value.isInt, cell.aux == UInt16(ParameterInfo.Native.int.rawValue) {
					heap.payloadPointer(held.ref).storeBytes(of: value.intValue, toByteOffset: place &<< 3, as: Int64.self)
					if index == length {
						heap.setField(array, ExtendedListLayout.count, .int(Int64(length + 1)))
					}
					return value
				}
				if value.isNum, cell.aux == UInt16(ParameterInfo.Native.num.rawValue) {
					heap.payloadPointer(held.ref).storeBytes(of: value.numValue, toByteOffset: place &<< 3, as: Double.self)
					if index == length {
						heap.setField(array, ExtendedListLayout.count, .int(Int64(length + 1)))
					}
					return value
				}
			}
		}
		guard index >= 0 else {
			throw fail(.invalidOperand, "A negative index into a native array")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(array))
		heap.protect(value)
		let native = packedElement(of: array)
		let stored = heap.keep(try unbox(heap.decont(value), as: native))
		if index >= packedCount(array) {
			// The largest index there is has no successor; the limit
			// refuses it either way.
			try packedExtend(array, to: index == Int.max ? index : index + 1)
		}
		packedPut(heap.field(array, ListLayout.storage).ref, packedStart(array) + index, stored, native)
		return stored
	}

	/// Appends a value to an array without containers.
	///
	/// - Parameters:
	///   - array: The array, in rooted memory.
	///   - value: The value; a container is replaced by its content.
	/// - Throws: ``Raise`` when the value is not of the kind the native
	///   type takes; nothing is appended then.
	public mutating func packedPush(_ array: ObjRef, _ value: Value) throws(Raise) {
		try packedStore(value, into: array, at: packedCount(array))
	}

	/// Puts a value in front of the elements of an array without
	/// containers.
	///
	/// - Parameters:
	///   - array: The array, in rooted memory.
	///   - value: The value; a container is replaced by its content.
	/// - Throws: ``Raise`` when the value is not of the kind the native
	///   type takes; nothing is changed then.
	public mutating func packedUnshift(_ array: ObjRef, _ value: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(array))
		heap.protect(value)
		let native = packedElement(of: array)
		let stored = heap.keep(try unbox(heap.decont(value), as: native))
		if heap.aux(of: array) & ListFlags.shaped.rawValue != 0 {
			throw fixedDimensionRefused("unshift")
		}
		let count = packedCount(array)
		guard count < Runtime.maximumPackedElements else {
			throw raise(.adHoc, "Cannot have more than \(Runtime.maximumPackedElements) elements in a native array")
		}
		var start = packedStart(array)
		if start == 0 {
			// No room in front: a new cell with as much room there as
			// there are elements, so that a row of these costs one copy
			// for every doubling.
			let gap = max(count, 4)
			let grown = allocatePackedStorage(native, capacity: gap + max(count * 2, 4))
			let old = heap.field(array, ListLayout.storage)
			if old.isObject {
				packedMove(from: old.ref, 0, to: grown, gap, count: count, native)
			}
			heap.setField(array, ListLayout.storage, .object(grown))
			start = gap
		}
		start -= 1
		packedPut(heap.field(array, ListLayout.storage).ref, start, stored, native)
		heap.setField(array, ExtendedListLayout.start, .int(Int64(start)))
		heap.setField(array, ExtendedListLayout.count, .int(Int64(count + 1)))
	}

	/// Takes the last element off an array without containers.
	///
	/// - Returns: The element, not rooted; ``Value/absent`` for an array
	///   without elements.
	public mutating func packedPop(_ array: ObjRef) -> Value {
		let count = packedCount(array)
		guard count > 0 else {
			return .absent
		}
		let value = heap.elementValue(array, Int64(count - 1))
		packedTruncate(array, to: count - 1)
		return value
	}

	/// Takes the first element off an array without containers.
	///
	/// - Returns: The element, not rooted; ``Value/absent`` for an array
	///   without elements.
	public mutating func packedShift(_ array: ObjRef) -> Value {
		let count = packedCount(array)
		guard count > 0 else {
			return .absent
		}
		let value = heap.elementValue(array, 0)
		let start = packedStart(array)
		let native = packedElement(of: array)
		packedFill(heap.field(array, ListLayout.storage).ref, start, count: 1, native, with: .absent)
		heap.setField(array, ExtendedListLayout.count, .int(Int64(count - 1)))
		heap.setField(array, ExtendedListLayout.start, .int(count == 1 ? 0 : Int64(start + 1)))
		return value
	}

	/// Takes every element out of an array without containers.
	public mutating func packedClear(_ array: ObjRef) {
		packedTruncate(array, to: 0)
	}

	/// `@a = …` for an array without containers: the array gets the
	/// values of the right side, each cut down to the native type. The
	/// array is changed only once every value has been accepted.
	///
	/// - Parameters:
	///   - array: The array, in rooted memory.
	///   - source: The right side, as it is: a positional value outside
	///     of a container gives its elements, anything else is the one
	///     element.
	/// - Throws: ``Raise`` of class `X::Cannot::Lazy` for values that are
	///   produced on demand, and what a value of another kind fails
	///   with.
	public mutating func packedAssign(_ array: ObjRef, from source: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(array))
		heap.protect(source)
		if !source.isContainer && isLazySource(source) {
			// A range without an end is what the array would be made
			// of; any other source of values on demand is stored.
			throw cannotBeLazy(isRange(source) ? "initialize" : "store", onto: typeName(of: .object(array)))
		}
		let whole = heap.keep(try reify(source))
		// A positional value outside of a container gives its elements,
		// anything else is the one element. The values go into a cell of
		// their own first, so the right side may read this very array.
		let isRow = !whole.isContainer && heap.isList(whole)
		let count = isRow ? heap.listCount(whole.ref) : 1
		guard count <= Runtime.maximumPackedElements else {
			throw raise(.adHoc, "Cannot have more than \(Runtime.maximumPackedElements) elements in a native array")
		}
		if heap.aux(of: array) & ListFlags.shaped.rawValue != 0 && count > packedCount(array) {
			let size = packedCount(array)
			throw raise(.adHoc, "Index \(size) for dimension 1 out of range (must be 0..\(size - 1))")
		}
		let native = packedElement(of: array)
		let fresh = heap.keep(makePackedArray(like: array, capacity: count))
		var index = 0
		while index < count {
			var given = whole
			if isRow {
				// A place of an array nothing was stored into is taken
				// for zero or the empty string, not for the default of
				// that array.
				let slot = heap.elementValue(whole.ref, Int64(index))
				given = slot.isAbsent ? packedDefault(array) : slot
			}
			let stored = try unbox(heap.decont(given), as: native)
			// Into the cell at once: a long `Int` made now is reachable
			// before the next one is made.
			packedPut(heap.field(fresh.ref, ListLayout.storage).ref, index, stored, native)
			index += 1
		}
		if heap.aux(of: array) & ListFlags.shaped.rawValue != 0 {
			// The size stays: the values go to the front, the rest reads
			// as nothing stored.
			let size = packedCount(array)
			let storage = heap.field(array, ListLayout.storage).ref
			let start = packedStart(array)
			packedFill(storage, start, count: size, native, with: packedDefault(array))
			if count > 0 {
				packedMove(from: heap.field(fresh.ref, ListLayout.storage).ref, 0, to: storage, start, count: count, native)
			}
		} else {
			heap.setField(array, ListLayout.storage, heap.field(fresh.ref, ListLayout.storage))
			heap.setField(array, ExtendedListLayout.start, .int(0))
			heap.setField(array, ExtendedListLayout.count, .int(Int64(count)))
		}
		// The array of an attribute has been given a value.
		heap.setAux(of: array, to: heap.aux(of: array) & ~AttributeMark.unassigned)
	}

	/// Replaces a run of elements of an array without containers.
	///
	/// - Parameters:
	///   - array: The array, in rooted memory.
	///   - start: The position of the first element taken out; cut down
	///     to the number of elements.
	///   - count: Number of elements taken out; cut down to those there
	///     are from `start` on.
	///   - values: A positional object whose elements take their place,
	///     in rooted memory; absent for none.
	/// - Returns: The elements taken out, an array like this one; not
	///   rooted.
	/// - Throws: ``Raise`` when a value is not of the kind the native
	///   type takes; the array is then as it was.
	public mutating func packedSplice(_ array: ObjRef, at start: Int, removing count: Int, inserting values: Value) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(array))
		heap.protect(values)
		if heap.aux(of: array) & ListFlags.shaped.rawValue != 0 {
			throw fixedDimensionRefused("splice")
		}
		let native = packedElement(of: array)
		let old = packedCount(array)
		let first = min(max(start, 0), old)
		let taken = min(max(count, 0), old - first)
		let added = values.isObject && heap.isList(values) ? heap.listCount(values.ref) : 0
		guard old - taken + added <= Runtime.maximumPackedElements else {
			throw raise(.adHoc, "Cannot have more than \(Runtime.maximumPackedElements) elements in a native array")
		}
		// The new elements first, each in a cell of its own kind: a value
		// that is refused leaves the array alone.
		let incoming = heap.keep(makePackedArray(like: array, capacity: added))
		var index = 0
		while index < added {
			try packedStore(heap.elementValue(values.ref, Int64(index)), into: incoming.ref, at: index)
			index += 1
		}
		let removed = heap.keep(makePackedArray(like: array, capacity: taken))
		let source = heap.field(array, ListLayout.storage)
		let offset = packedStart(array)
		if taken > 0 {
			packedMove(from: source.ref, offset + first, to: heap.field(removed.ref, ListLayout.storage).ref, 0, count: taken, native)
			heap.setField(removed.ref, ExtendedListLayout.count, .int(Int64(taken)))
		}
		let total = old - taken + added
		if total == 0 {
			packedTruncate(array, to: 0)
			return removed
		}
		let fresh = heap.keep(.object(allocatePackedStorage(native, capacity: max(total, 4))))
		if source.isObject {
			packedMove(from: source.ref, offset, to: fresh.ref, 0, count: first, native)
			packedMove(from: source.ref, offset + first + taken, to: fresh.ref, first + added, count: old - first - taken, native)
		}
		if added > 0 {
			packedMove(from: heap.field(incoming.ref, ListLayout.storage).ref, 0, to: fresh.ref, first, count: added, native)
		}
		heap.setField(array, ListLayout.storage, fresh)
		heap.setField(array, ExtendedListLayout.start, .int(0))
		heap.setField(array, ExtendedListLayout.count, .int(Int64(total)))
		return removed
	}

	// A second array with the elements of an array without containers, in
	// a cell of its own. The array lies in rooted memory; the result is
	// not rooted.
	mutating func packedCopy(of array: ObjRef) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let count = packedCount(array)
		let copy = heap.keep(makePackedArray(like: array, capacity: count))
		if count > 0 {
			packedMove(
				from: heap.field(array, ListLayout.storage).ref, packedStart(array),
				to: heap.field(copy.ref, ListLayout.storage).ref, 0, count: count, packedElement(of: array))
			heap.setField(copy.ref, ExtendedListLayout.count, .int(Int64(count)))
		}
		heap.setField(copy.ref, ExtendedListLayout.shape, heap.field(array, ExtendedListLayout.shape))
		heap.setAux(of: copy.ref, to: heap.aux(of: copy.ref) | (heap.aux(of: array) & ListFlags.shaped.rawValue))
		return copy
	}

	/// The failure of an operation that would change the number of
	/// elements of an array with a fixed shape: `X::IllegalOnFixedDimensionArray`.
	///
	/// - Parameter operation: The name of the method (`push`, `splice`).
	public mutating func fixedDimensionRefused(_ operation: String) -> Raise {
		raise(
			ExceptionName("X::IllegalOnFixedDimensionArray"), "Cannot \(operation) a fixed-dimension array",
			fields: [FaultField("operation", .string(operation))])
	}

	// MARK: Arrays of declarations

	/// Makes the array a declaration with a native type of elements
	/// stands for (`my int8 @a`): an array without containers of the type
	/// `array[int8]` when the runtime has a library that makes such
	/// types, of the type `Array` otherwise.
	///
	/// - Parameters:
	///   - element: The native type of the elements; not `.none`.
	///   - elementType: The type the program names the elements with.
	///   - name: The name of the variable, for messages.
	/// - Returns: The array; not rooted.
	public mutating func makeDeclaredNativeArray(element: ParameterInfo.Native, elementType: TypeID, name: String) -> Value {
		var type = TypeID.array
		do {
			type = try nativeArrayType(element: .object(types.typeObject(of: elementType)))
		} catch {
			// No library that makes the type: the plain one answers.
			clearPendingFailure()
		}
		return makePackedArray(type: type, element: element, elementType: elementType, name: name)
	}

	/// The array of a package variable declared with a type of elements
	/// (`our int @a`, `our Int @a`), put in place on first use like
	/// ``globalVariable(_:)`` makes every other.
	///
	/// - Parameters:
	///   - name: The name with its sigil and package, for example `@A::a`.
	///   - made: An empty array of the declared kind, in rooted memory.
	/// - Returns: The array of the variable, which is rooted: `made` when
	///   the variable did not exist, what it holds when that is an array
	///   of the same type with the same type of elements. Nil when the
	///   variable exists already as something else: what holds it cannot
	///   be replaced under those who use it.
	public mutating func globalArray(_ name: String, installing made: Value) -> Value? {
		let symbol = symbols.intern(name)
		guard let slot = globals[symbol] else {
			globals[symbol] = heap.addPermanentRoot(made)
			return made
		}
		let existing = heap.permanentRoot(slot)
		guard heap.isArray(existing), heap.typeID(of: existing) == heap.typeID(of: made),
			heap.isPacked(existing) == heap.isPacked(made)
		else {
			return nil
		}
		let own = heap.field(existing.ref, ListLayout.descriptor)
		let wanted = heap.field(made.ref, ListLayout.descriptor)
		guard own.isObject, wanted.isObject, heap.aux(of: own.ref) == heap.aux(of: wanted.ref),
			heap.field(own.ref, DescriptorLayout.constraint) == heap.field(wanted.ref, DescriptorLayout.constraint)
		else {
			return nil
		}
		return existing
	}

	/// The name of the routine that makes an array without containers
	/// like another one: one argument, an array made by
	/// ``makeDeclaredNativeArray(element:elementType:name:)`` that the
	/// code holds as a constant and never stores into. The result is an
	/// array of the same type with the same descriptor and no elements.
	/// No program can write the name.
	public static let newPackedArrayRoutineName = "new array without containers"

	/// The name of the routine that stores into an element of a variable
	/// declared as an array of a native type: three arguments, the array,
	/// the index and the value, as they are. It gives the value that was
	/// assigned, as it was given. When the variable holds something else
	/// by then, or the index is no plain number, the store is that of
	/// any subscript, and the result is the element. No program can
	/// write the name.
	public static let packedElementStoreRoutineName = "store into an element without a container"

	/// The name of the routine that checks what is bound to a variable
	/// declared as an array of a native type: one argument, the value,
	/// which it gives back when it is an array whose elements have no
	/// containers. Anything else fails with `X::TypeCheck::Binding`.
	public static let packedBindingCheckRoutineName = "binding to an array of a native type"

	/// Installs the routines of this file. Called once, when the runtime
	/// is created, behind everything else, so that the numbers of the
	/// native functions before them stay as they are.
	mutating func installCorePackedArrays() {
		registerRoutine(Runtime.newPackedArrayRoutineName, CorePackedArrays.new)
		registerRoutine(Runtime.packedElementStoreRoutineName, CorePackedArrays.storeElement)
		registerRoutine(Runtime.packedBindingCheckRoutineName, CorePackedArrays.checkBinding)
	}

	// The array and the position a container stands for when it is the
	// stand-in of an element of an array without containers; nil for
	// every other container.
	@inline(__always)
	func packedReferenceTarget(_ container: ObjRef) -> (array: ObjRef, index: Int)? {
		guard heap.field(container, ScalarLayout.descriptor) == .object(core.vivifyDescriptor) else {
			return nil
		}
		let owner = heap.field(container, VivifierLayout.array)
		let place = heap.field(container, VivifierLayout.index)
		guard place.isInt, heap.isPacked(owner) else {
			return nil
		}
		return (array: owner.ref, index: Int(place.intValue))
	}

	// An assignment to the stand-in of an element of an array without
	// containers: the value goes into the array, cut down to its type,
	// and the container stays what it is for the next assignment. It
	// reads as what the array took; one made for an assignment written
	// straight to the subscript reads as the value that was assigned,
	// which is the value of that assignment. The container the array
	// keeps is no such value: nobody reads the result of the assignments
	// it is for, and as the topic of a loop it is read after them.
	// Everything lies in rooted memory.
	@inline(never)
	mutating func storeThroughPackedReference(_ value: Value, _ container: ObjRef, _ array: ObjRef, at index: Int) throws(Raise) {
		let stored = try packedStore(value, into: array, at: index)
		let passesValue = Int(heap.header(of: container).fieldCount) == PackedReferenceLayout.assignmentFieldCount
			&& heap.field(array, ExtendedListLayout.reference) != .container(container)
		heap.setField(container, ScalarLayout.value, passesValue ? heap.decont(value) : stored)
	}

	// MARK: Elements as containers

	/// The slot of an element for a reader that hands it on to be stored
	/// into (the topic of a block, a slice, `.first`): of an array
	/// without containers a container that stands for the element and
	/// stores into the array, of every other positional object the slot
	/// as it is stored.
	///
	/// - Parameters:
	///   - list: A positional object, in rooted memory.
	///   - index: The position.
	/// - Returns: The slot; ``Value/absent`` where ``Heap/listSlot(_:_:)``
	///   gives it. Not rooted when it was made now.
	@inlinable @inline(__always)
	public mutating func elementSlot(_ list: ObjRef, _ index: Int) -> Value {
		// An ordinary list is read in line, as `Heap.listSlot` reads it;
		// only an object that keeps its elements away from the loop
		// costs a call, which takes the runtime as it is.
		let cell = heap.header(of: list)
		if cell.payloadKind.raw != PayloadKind.list.raw {
			return .absent
		}
		if cell.aux & ListFlags.guarded.rawValue != 0 {
			return guardedElementSlot(list, index)
		}
		return heap.plainSlot(list, Int64(index))
	}

	// The work of `elementSlot` for an object with `ListFlags.guarded`.
	@usableFromInline @inline(never)
	mutating func guardedElementSlot(_ list: ObjRef, _ index: Int) -> Value {
		if heap.aux(of: list) & ListFlags.packed.rawValue != 0 {
			guard index >= 0, index < packedCount(list) else {
				return .absent
			}
			return packedReference(list, at: index)
		}
		// A leaf of an array with a fixed shape: one nothing was stored
		// into goes out as a container that becomes the leaf when it is
		// assigned to.
		let slot = heap.elementValue(list, Int64(index))
		if slot.isAbsent, index >= 0, index < heap.listCount(list) {
			return makeVivifier(list, index)
		}
		return slot
	}

	/// The container that stands for an element of an array without
	/// containers: it reads as the element is now (as zero or the empty
	/// string beyond the end), and an assignment to it stores into the
	/// array, which grows when it has to. What is stored into the array
	/// by other means afterwards does not show in it.
	///
	/// - Parameters:
	///   - array: The array, in rooted memory.
	///   - index: The position, not negative.
	/// - Returns: The container; not rooted.
	public mutating func packedReference(_ array: ObjRef, at index: Int) -> Value {
		packedReference(array, at: index, fieldCount: VivifierLayout.fieldCount)
	}

	// The same container with a number of fields that says what it was
	// made for (`PackedReferenceLayout`).
	mutating func packedReference(_ array: ObjRef, at index: Int, fieldCount: Int) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(array))
		let container = heap.allocate(type: .scalar, fieldCount: fieldCount)
		heap.setField(container, ScalarLayout.descriptor, .object(core.vivifyDescriptor))
		heap.setField(container, VivifierLayout.array, .object(array))
		heap.setField(container, VivifierLayout.index, .int(Int64(index)))
		let current = heap.elementValue(array, Int64(index))
		heap.setField(container, ScalarLayout.value, current.isAbsent ? packedDefault(array) : current)
		return .container(container)
	}

	// The element of an array the inline path of the subscript
	// instruction leaves alone, at a position that is not negative. The
	// word of the instruction says what the element is read for
	// (`Instruction.valueMark`). The array lies in rooted memory; the
	// result is not rooted when it is a container made now.
	@inline(never)
	mutating func guardedElement(_ array: ObjRef, _ position: Int64, _ instruction: UInt64) throws(Raise) -> Value {
		let flags = heap.aux(of: array)
		if flags & ListFlags.shaped.rawValue != 0 {
			// One index of an array with a fixed shape: with one
			// dimension the element, which has to lie in it; with more a
			// part of the array, which there is no such thing as.
			let rank = shape(of: array)?.count ?? 1
			guard rank == 1 else {
				if instruction & Instruction.storeMark != 0 {
					throw notEnoughDimensions("assign to", got: 1, needed: rank)
				}
				throw partialViewRefused()
			}
			let size = heap.listCount(array)
			guard position < Int64(size) else {
				throw dimensionOutOfRange(position, dimension: 1, size: size)
			}
		}
		if flags & ListFlags.packed.rawValue != 0 {
			let marks = instruction & (Instruction.storeMark | Instruction.valueMark)
			if marks == Instruction.storeMark | Instruction.valueMark {
				// The target of an assignment whose result nobody reads:
				// the container that stood for the element of the last
				// such assignment to this array stands for this one. It
				// is told its place; what it reads as is set by the
				// store.
				let kept = heap.field(array, ExtendedListLayout.reference)
				if kept.isContainer {
					// It reads as the element is now: the topic of a turn
					// of a loop is read before it is stored into.
					let current = heap.elementValue(array, position)
					heap.setField(kept.ref, VivifierLayout.index, .int(position))
					heap.setField(kept.ref, ScalarLayout.value, current.isAbsent ? packedDefault(array) : current)
					heap.setField(kept.ref, PackedReferenceLayout.isTopic, .bool(instruction & Instruction.turnMark != 0))
					return kept
				}
				let made = packedReference(array, at: Int(position), fieldCount: PackedReferenceLayout.assignmentFieldCount)
				heap.setField(made.ref, PackedReferenceLayout.isTopic, .bool(instruction & Instruction.turnMark != 0))
				heap.setField(array, ExtendedListLayout.reference, made)
				return made
			}
			if marks == Instruction.valueMark {
				let value = heap.elementValue(array, position)
				return value.isAbsent ? packedDefault(array) : value
			}
			let fields = instruction & Instruction.storeMark != 0 ? PackedReferenceLayout.assignmentFieldCount : VivifierLayout.fieldCount
			return packedReference(array, at: Int(position), fieldCount: fields)
		}
		let slot = heap.elementValue(array, position)
		return slot.isAbsent ? makeVivifier(array, Int(position)) : slot
	}

	// Ends the process: a function that stores slots was handed an object
	// whose elements are not slots of an ordinary storage cell. Going on
	// would write a value over plain bytes.
	@inline(never)
	static func slotWriteRefused(_ function: StaticString) -> Never {
		fatalError(
			"\(function) on a positional object that keeps its elements away from the instruction loop: "
				+ "an array of a native type takes values through Runtime.packedStore, packedPush and packedAssign"
		)
	}
}
