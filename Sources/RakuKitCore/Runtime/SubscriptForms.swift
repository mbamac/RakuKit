// Subscripts that are neither one element nor a list of indices: the two
// stars, which stand for every leaf of what is subscripted; a slice of a
// buffer that is assigned to; and what a library needs to know of an array
// or a hash to answer for it (the name it was declared with, the default
// of its elements, what kind of subscript an index makes).

/// What an index makes of a subscript, as a failure names it.
public enum SubscriptForm: Sendable {
	/// One index or key: `@a[1]`.
	case element
	/// A list of indices or keys: `@a[1, 2]`, `@a[1..2]`.
	case slice
	/// The star, every element: `@a[*]`.
	case whatever
	/// No index at all: `@a[]`.
	case zen
	/// The two stars, every leaf: `@a[**]`.
	case hyper
}

extension Runtime {
	// MARK: What a library asks

	/// The form of a subscript, from what stands between the brackets.
	///
	/// - Parameters:
	///   - index: The index as it is; absent for empty brackets.
	///   - isSlice: What ``subscriptKeys(of:in:positional:)`` said of the
	///     index: code that gives a list makes a slice.
	public func subscriptForm(of index: Value, isSlice: Bool) -> SubscriptForm {
		if index.isAbsent {
			return .zen
		}
		if !index.isContainer && index.isObject && heap.isDefined(index) {
			if heap.typeID(of: index) == .whatever {
				return .whatever
			}
			if isHyperWhatever(index) {
				return .hyper
			}
		}
		return isSlice ? .slice : .element
	}

	/// The name of the variable an array or a hash was declared as (`@a`,
	/// `%h`), which the object carries with the descriptor of its
	/// elements: it is the same through a parameter the object was passed
	/// to and through a variable bound to it. For a container, the name of
	/// the scalar variable.
	///
	/// - Parameter value: Any value, as it is.
	/// - Returns: The name; nil for an array or a hash that was not made
	///   for a variable (`[1, 2]`, `{ a => 1 }`, the result of a method),
	///   whose elements share one descriptor without a name, for a type
	///   object and for everything else. A name that is there can be
	///   empty.
	public func declaredName(of value: Value) -> String? {
		var descriptor = Value.absent
		if value.isContainer {
			descriptor = heap.field(value.ref, ScalarLayout.descriptor)
			if descriptor == .object(core.vivifyDescriptor) || descriptor == .object(core.defaultDescriptor) {
				return nil
			}
		} else if value.isObject, heap.isDefined(value) {
			if heap.isArray(value) {
				descriptor = heap.field(value.ref, ListLayout.descriptor)
			} else if heap.isHash(value) {
				descriptor = heap.field(value.ref, HashLayout.descriptor)
			}
		}
		guard descriptor.isObject else {
			return nil
		}
		let name = heap.field(descriptor.ref, DescriptorLayout.name)
		return name.isObject && heap.isStr(name) ? heap.string(of: name) : nil
	}

	/// The default of the elements of an array or the values of a hash:
	/// what an element that was never assigned reads as, what `:delete`
	/// gives for an element that is not there, and what `.default`
	/// answers. `Any` unless the variable was declared with a type (then
	/// its type object) or with `is default(…)`.
	///
	/// - Parameter value: Any value; a container is replaced by its
	///   content.
	/// - Returns: The default, which the object keeps alive; nil for a
	///   type object and for what is neither an array nor a hash.
	public func elementDefault(of value: Value) -> Value? {
		let object = heap.decont(value)
		guard object.isObject, heap.isDefined(object) else {
			return nil
		}
		if heap.isArray(object) {
			return heap.field(elementDescriptor(object.ref), DescriptorLayout.defaultValue)
		}
		if heap.isHash(object) {
			return heap.field(hashElementDescriptor(object.ref), DescriptorLayout.defaultValue)
		}
		return nil
	}

	// MARK: The two stars

	/// `target[**]`: every leaf of what is subscripted, as a `Seq`. A
	/// positional element gives its own elements in its place, whether it
	/// sits in a container or not, and so on down; a hash gives its pairs.
	/// Every other element is a leaf and comes as it is stored, so the
	/// elements of arrays are their containers and can be assigned to.
	///
	/// - Parameter target: What is subscripted, as it is; in rooted memory.
	/// - Returns: The `Seq`; not rooted.
	/// - Throws: ``Raise`` of class `X::Cannot::Lazy` for a list without
	///   an end among the elements, and what the producer of a sequence
	///   throws.
	public mutating func leafElements(of target: Value) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let leaves = heap.keep(makeEmptyList(type: .list))
		try appendLeaves(of: target, to: leaves, depth: 0)
		// The list was made here for the sequence, which takes it over.
		return makeSeq(owning: leaves)
	}

	// How deep the two stars look. A list that holds itself has no leaves
	// to find; what lies deeper than this is taken for a leaf.
	static let leafDepthLimit = 64

	// Appends the leaves of one element to `leaves`. Both lie in rooted
	// memory.
	mutating func appendLeaves(of element: Value, to leaves: Value, depth: Int) throws(Raise) {
		let content = heap.decont(element)
		guard depth < Runtime.leafDepthLimit, content.isObject, heap.isDefined(content) else {
			listPush(leaves, element)
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if heap.isHash(content) {
			let pairs = heap.keep(hashPairs(content.ref))
			var entry = 0
			while entry < heap.listCount(pairs.ref) {
				listPush(leaves, heap.listSlot(pairs.ref, Int64(entry)))
				entry += 1
			}
			return
		}
		var list = content
		if isSeq(content) || isRange(content) || isLazyList(content) {
			// Every value: those still to come are computed here, and a
			// sequence is read where it is.
			try keepSeq(content)
			list = heap.keep(try reify(content))
		}
		guard heap.isList(list) else {
			listPush(leaves, element)
			return
		}
		var position = 0
		// The count is read again on every turn: computing the values of
		// an element can run code of the program.
		while position < heap.reifiedCount(list.ref) {
			// An element without a container goes as one that stores into
			// its array.
			let slot = elementSlot(list.ref, position)
			if !slot.isAbsent {
				try appendLeaves(of: slot, to: leaves, depth: depth + 1)
			} else if heap.isArray(list) {
				// A place of an array nothing was stored in: assigning to
				// the leaf makes the element.
				listPush(leaves, makeVivifier(list.ref, position))
			} else {
				listPush(leaves, nilValue)
			}
			position += 1
		}
	}

	// MARK: A slice of a buffer that is assigned to

	// Whether a value, outside of a container, is a buffer whose bytes can
	// be changed: an object of the type `Buf` of the library, or of a type
	// derived from it. Its elements are plain numbers, not containers.
	func isWritableBuffer(_ object: Value) -> Bool {
		guard heap.isList(object), !heap.isArray(object), heap.isDefined(object), let buffer = findType(named: "Buf") else {
			return false
		}
		return types.isSubtype(heap.typeID(of: object), of: buffer)
	}

	// The elements of a buffer under the keys `subscriptKeys` gave, as the
	// targets of an assignment: for every index a container that reads as
	// the byte there is and stores what is assigned to it into the buffer
	// (`storeBufferElement`). It is the container that stands for a
	// missing element of an array, with the buffer as its owner. The
	// buffer and the keys lie in rooted memory; the result is not rooted.
	@inline(never)
	mutating func bufferSliceElements(of buffer: Value, keys: Value) throws(Raise) -> Value {
		// As in `sliceElements`: nested keys nest calls.
		try requireNativeStack()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let result = heap.keep(makeEmptyList(type: .list, capacity: heap.listCount(keys.ref)))
		var position = 0
		while position < heap.listCount(keys.ref) {
			let key = heap.listSlot(keys.ref, Int64(position))
			position += 1
			if !key.isContainer && heap.isList(key) {
				listPush(result, try bufferSliceElements(of: buffer, keys: key))
				continue
			}
			let index = try elementPosition(key)
			guard index >= 0 else {
				// Thrown, as for any index of a slice.
				throw asThrown(indexOutOfRange(ElementPlace(position: index, isComputed: false), ofItem: false))
			}
			let element = heap.keep(makeVivifier(owner: buffer, place: .int(index)))
			let byte = heap.listSlot(buffer.ref, index)
			heap.setField(element.ref, ScalarLayout.value, byte.isAbsent ? .int(0) : byte)
			listPush(result, element)
		}
		return result
	}

	// An assignment to a container `bufferSliceElements` made: the value,
	// as a whole number cut down to a byte, goes into the buffer, which
	// grows by zeros up to the index when it has to. The container reads
	// as what was stored and stays what it is for the next assignment.
	// Everything lies in rooted memory.
	@inline(never)
	mutating func storeBufferElement(_ value: Value, into buffer: ObjRef, at index: Int, through container: ObjRef) throws(Raise) {
		let byte = Value.int(try elementPosition(value) & 0xFF)
		let count = heap.reifiedCount(buffer)
		if index >= count {
			reserveList(buffer, index + 1)
			let storage = heap.field(buffer, ListLayout.storage).ref
			var gap = count
			while gap < index {
				heap.setField(storage, gap, .int(0))
				gap += 1
			}
			heap.setField(storage, index, byte)
			heap.setField(buffer, ListLayout.count, .int(Int64(index + 1)))
		} else {
			heap.setField(heap.field(buffer, ListLayout.storage).ref, index, byte)
		}
		heap.setField(container, ScalarLayout.value, byte)
	}
}
