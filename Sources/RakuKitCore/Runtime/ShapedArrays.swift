// Arrays with a fixed shape: `my @a[2;3]`, `Array.new(:shape(2, 3))`.
//
// Such an array has the flag `ListFlags.shaped` and the fields of
// `ExtendedListLayout`. Its elements, the leaves, lie in one storage cell
// in the order of their indices, the last index running fastest; the
// sizes of the dimensions are a `List` of `Int` in
// `ExtendedListLayout.shape`. The cell is never replaced: the number of
// leaves is fixed.
//
//   - One with containers is an ordinary array with places nothing was
//     stored into: a leaf that was never assigned is an absent slot, so
//     everything that tells whether an element exists, removes one or
//     binds one works as it does for any array.
//   - One of a native type keeps its leaves without containers
//     (`PackedArrays.swift`).
//
// With one dimension the array is read by the inline path of the
// subscript instruction like any other. With more it has the flag
// `guarded`: the instruction loop finds no element in it, and
// `Heap.listCount` and `Heap.listSlot` give the leaves, so every reader
// that walks a list walks the leaves.

/// What an element under several indices is read for.
public enum DimensionAccess: Sendable {
	/// For its value alone.
	case value
	/// As it is: a container that stores into the element.
	case element
	/// As the target of an assignment written straight to the subscript.
	case store
}

extension Runtime {
	// MARK: Making

	/// Makes an array with a fixed shape whose elements are containers.
	///
	/// - Parameters:
	///   - descriptor: The descriptor of the element containers; left
	///     out, elements are untyped.
	///   - shape: The sizes of the dimensions, at least one, each above
	///     zero.
	///   - type: The type of the object.
	/// - Returns: The array, no leaf of it assigned; not rooted.
	/// - Throws: ``Raise`` for a shape without dimensions, a size that is
	///   not above zero, and a number of leaves beyond
	///   ``maximumPackedElements``.
	public mutating func makeShapedArray(descriptor: ObjRef = .null, shape: [Int], type: TypeID = .array) throws(Raise) -> Value {
		let total = try leafCount(ofShape: shape)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if !descriptor.isNull {
			heap.protect(.object(descriptor))
		}
		var flags: ListFlags = [.array, .shaped]
		if shape.count > 1 {
			flags.insert(.guarded)
		}
		let array = heap.keep(
			.object(
				heap.allocate(
					type: type,
					fieldCount: type == .array
						? ExtendedListLayout.fieldCount : instanceFieldCount(of: type, atLeast: ExtendedListLayout.fieldCount),
					payloadKind: .list, aux: flags.rawValue)))
		heap.setField(array.ref, ListLayout.count, .int(shape.count > 1 ? 0 : Int64(total)))
		heap.setField(array.ref, ExtendedListLayout.count, .int(Int64(total)))
		heap.setField(array.ref, ExtendedListLayout.start, .int(0))
		if !descriptor.isNull {
			heap.setField(array.ref, ListLayout.descriptor, .object(descriptor))
		}
		let storage = heap.allocate(type: .storage, fieldCount: total)
		heap.setField(array.ref, ListLayout.storage, .object(storage))
		let sizes = shapeList(shape)
		heap.setField(array.ref, ExtendedListLayout.shape, sizes)
		return array
	}

	/// Gives an array without containers a fixed shape: it gets as many
	/// elements as the shape has leaves, each zero or the empty string.
	///
	/// - Parameters:
	///   - array: An empty array made by
	///     ``makePackedArray(type:element:elementType:name:capacity:)``,
	///     in rooted memory.
	///   - shape: The sizes of the dimensions, as for
	///     ``makeShapedArray(descriptor:shape:type:)``.
	/// - Throws: ``Raise`` as ``makeShapedArray(descriptor:shape:type:)``.
	public mutating func setShape(ofPacked array: ObjRef, _ shape: [Int]) throws(Raise) {
		let total = try leafCount(ofShape: shape)
		try packedExtend(array, to: total)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(array))
		let sizes = shapeList(shape)
		heap.setField(array, ExtendedListLayout.shape, sizes)
		heap.setAux(of: array, to: heap.aux(of: array) | ListFlags.shaped.rawValue)
	}

	// Whether a value is the model of the arrays of an attribute declared
	// with a shape (`ListFlags.shapeModel`).
	@inline(__always)
	func isShapeModel(_ value: Value) -> Bool {
		heap.isList(value) && heap.header(of: value.ref).aux & ListFlags.shapeModel.rawValue != 0
	}

	// The model of the arrays of an attribute declared with a shape: an
	// empty array with the descriptor given, or one like an array of a
	// native type, that keeps the sizes as they were written, each as it
	// is: a variable among them is read when an object is made. `model`
	// and the sizes lie in rooted memory; the result is not rooted.
	mutating func makeShapeModel(_ model: Value, sizes: [Value]) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let made: Value
		if heap.isPacked(model) {
			made = heap.keep(makePackedArray(like: model.ref))
		} else {
			let flags: ListFlags = [.array]
			made = heap.keep(
				.object(heap.allocate(type: .array, fieldCount: ExtendedListLayout.fieldCount, payloadKind: .list, aux: flags.rawValue)))
			heap.setField(made.ref, ListLayout.count, .int(0))
			heap.setField(made.ref, ExtendedListLayout.count, .int(0))
			heap.setField(made.ref, ExtendedListLayout.start, .int(0))
			if model.isObject && heap.typeID(of: model) == .containerDescriptor {
				heap.setField(made.ref, ListLayout.descriptor, model)
			}
		}
		let written = heap.keep(makeList(sizes))
		heap.setField(made.ref, ExtendedListLayout.shape, written)
		heap.setAux(of: made.ref, to: heap.aux(of: made.ref) | ListFlags.shapeModel.rawValue)
		return made
	}

	// The array of one object for an attribute declared with a shape,
	// from the model the class keeps: the sizes are read and checked now.
	// The model is kept alive by the class; the result is not rooted.
	mutating func makeArray(fromShapeModel model: ObjRef) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(model))
		let written = heap.field(model, ExtendedListLayout.shape)
		var values: [Value] = []
		var index = 0
		while written.isObject, index < heap.listCount(written.ref) {
			var size = heap.elementValue(written.ref, Int64(index))
			let content = heap.decont(size)
			if content.isObject, heap.isInvocable(content) {
				// The size as code: what it gives now, with the values the
				// variables and constants in it have by now.
				size = heap.keep(try call(content, []))
			}
			let given = heap.decont(size)
			if given.isObject, !heap.isDefined(given), given != nilValue, heap.typeID(of: given) != .bool,
				!types.isSubtype(heap.typeID(of: given), of: classSupport.enumerationType)
			{
				// A size without a value is no size: the array would be
				// one without a shape, which was not asked for.
				throw illegalDimension(typeName(of: given))
			}
			if given == nilValue {
				throw illegalDimension("Nil")
			}
			values.append(size)
			index += 1
		}
		// The values stay in the list of the model, or in the scope of
		// roots, while they are read.
		let sizes = try shapeSizes(from: values)
		let descriptor = heap.field(model, ListLayout.descriptor)
		if heap.aux(of: model) & ListFlags.packed.rawValue != 0 {
			let array = heap.keep(makePackedArray(like: model))
			if let sizes {
				try setShape(ofPacked: array.ref, sizes)
			}
			return array
		}
		guard let sizes else {
			return makeArray(descriptor: descriptor.isObject ? descriptor.ref : .null)
		}
		return try makeShapedArray(descriptor: descriptor.isObject ? descriptor.ref : .null, shape: sizes)
	}

	// An array with the shape, the type and the kind of elements of
	// another one, no leaf of it assigned. The model is kept alive by
	// whoever holds it; the result is not rooted.
	mutating func emptyShapedArray(like model: ObjRef) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(model))
		let sizes = shape(of: model) ?? [1]
		do {
			if heap.aux(of: model) & ListFlags.packed.rawValue != 0 {
				let array = heap.keep(makePackedArray(like: model))
				try setShape(ofPacked: array.ref, sizes)
				return array
			}
			let descriptor = heap.field(model, ListLayout.descriptor)
			return try makeShapedArray(
				descriptor: descriptor.isObject ? descriptor.ref : .null, shape: sizes, type: heap.header(of: model).typeID)
		} catch {
			// A shape that was accepted once is accepted again.
			clearPendingFailure()
			return makeArray()
		}
	}

	// The number of leaves of a shape, which is checked on the way.
	mutating func leafCount(ofShape shape: [Int]) throws(Raise) -> Int {
		guard !shape.isEmpty else {
			throw notEnoughDimensions("create", got: 0, needed: nil)
		}
		var total = 1
		for size in shape {
			guard size > 0 else {
				throw illegalDimension(String(size))
			}
			let product = total.multipliedReportingOverflow(by: size)
			guard !product.overflow, product.partialValue <= Runtime.maximumPackedElements else {
				throw illegalDimension(String(size))
			}
			total = product.partialValue
		}
		return total
	}

	// The sizes of the dimensions as a `List` of `Int`; not rooted.
	mutating func shapeList(_ shape: [Int]) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let list = heap.keep(makeEmptyList(type: .list, capacity: shape.count))
		for size in shape {
			listPush(list, .int(Int64(size)))
		}
		return list
	}

	/// The sizes of the dimensions a declaration or a constructor was
	/// given, from the values written for them: every value gives its
	/// elements when it is a list, and each is taken for a whole number.
	///
	/// - Parameter values: The values, as they are, in rooted memory.
	/// - Returns: The sizes; nil for the star alone and for a type
	///   object, which ask for an array without a shape.
	/// - Throws: ``Raise`` for a range, the star among other sizes, code,
	///   and a value that is no number. A size that is not above zero is
	///   refused by what makes the array.
	public mutating func shapeSizes(from values: [Value]) throws(Raise) -> [Int]? {
		var flat: [Value] = []
		let rows = heap.openScope()
		defer { heap.closeScope(rows) }
		for value in values {
			var content = heap.decont(value)
			if isSeq(content) {
				// A sequence gives its values (`my @a[(1..3).reverse]`).
				content = heap.keep(try reify(content))
			}
			if content.isObject, heap.isList(content), heap.isDefined(content) {
				// A list, in a variable or not, is the list of the sizes.
				var index = 0
				let count = heap.listCount(content.ref)
				while index < count {
					let slot = heap.elementValue(content.ref, Int64(index))
					flat.append(slot.isAbsent ? nilValue : heap.decont(slot))
					index += 1
				}
			} else {
				flat.append(content)
			}
		}
		var sizes: [Int] = []
		for size in flat {
			if isWhateverValue(size) {
				guard flat.count == 1 else {
					throw raise(.notYetImplemented, "Jagged array shapes not yet implemented. Sorry.", fields: [FaultField("feature", .string("Jagged array shapes"))])
				}
				return nil
			}
			if size.isObject && !heap.isDefined(size) && !size.isBool {
				// A type in the place of a size: an enumeration stands
				// for the number of its values, any other type for no
				// shape at all.
				if heap.typeID(of: size) == .bool {
					sizes.append(2)
					continue
				}
				let enumeration = heap.typeID(of: size)
				if types.isSubtype(enumeration, of: classSupport.enumerationType), enumeration != classSupport.enumerationType {
					// The keys of an enumeration are variables of its
					// package (`E::key`): as many as it has values.
					let prefix = types.name(of: enumeration) + "::"
					var keys = 0
					for symbol in globals.keys {
						let name = symbols.name(of: symbol)
						if name.hasPrefix(prefix), !name.dropFirst(prefix.count).contains(":") {
							keys += 1
						}
					}
					guard keys > 0 else {
						return nil
					}
					sizes.append(keys)
					continue
				}
				guard let lister = symbols.lookup("enums"), findMethod(lister, on: size).isPresent, let counter = symbols.lookup("elems") else {
					return nil
				}
				let scope = heap.openScope()
				defer { heap.closeScope(scope) }
				let values = heap.keep(try callMethod(lister, on: size))
				let count = heap.plainInt(heap.decont(try callMethod(counter, on: values)))
				guard count.isInt, count.intValue > 0 else {
					return nil
				}
				sizes.append(Int(count.intValue))
				continue
			}
			if isRange(size) {
				let shown = try CoreProgram.gistText(&self, size)
				throw raise(.adHoc, "Setting a shape with a Range not allowed: \(shown)")
			}
			if heap.isBigInt(size), !heap.plainInt(size).isInt {
				// Too long for a machine word: named as it is.
				let shown = try CoreProgram.gistText(&self, size)
				throw illegalDimension(shown)
			}
			let whole = try elementPosition(size)
			guard whole > 0, whole <= Int64(Runtime.maximumPackedElements) else {
				throw illegalDimension(String(whole))
			}
			sizes.append(Int(whole))
		}
		guard !sizes.isEmpty else {
			throw notEnoughDimensions("create", got: 0, needed: nil)
		}
		return sizes
	}

	// MARK: Asking

	/// The sizes of the dimensions of an array with a fixed shape as the
	/// `List` the array keeps; ``Value/absent`` for every other object.
	public func shapeValue(of array: ObjRef) -> Value {
		let cell = heap.header(of: array)
		guard cell.payloadKind.raw == PayloadKind.list.raw, cell.aux & ListFlags.shaped.rawValue != 0 else {
			return .absent
		}
		return heap.field(array, ExtendedListLayout.shape)
	}

	/// The sizes of the dimensions of an array with a fixed shape; nil for
	/// every other object.
	public func shape(of array: ObjRef) -> [Int]? {
		let list = shapeValue(of: array)
		guard list.isObject else {
			return nil
		}
		var sizes: [Int] = []
		var index = 0
		let count = heap.listCount(list.ref)
		while index < count {
			sizes.append(Int(heap.elementValue(list.ref, Int64(index)).intValue))
			index += 1
		}
		return sizes
	}

	/// Number of elements a positional object says it has: for an array
	/// with a fixed shape the size of its first dimension, for every
	/// other one what ``Heap/listCount(_:)`` gives.
	public func elementCount(of list: ObjRef) -> Int {
		let shape = shapeValue(of: list)
		if shape.isObject {
			return Int(heap.elementValue(shape.ref, 0).intValue)
		}
		return heap.listCount(list)
	}

	// MARK: Failures

	// `X::NotEnoughDimensions`; `needed` is nil for an array that is only
	// about to be made.
	@inline(never)
	mutating func notEnoughDimensions(_ operation: String, got: Int, needed: Int?) -> Raise {
		let shown = needed.map { String($0) } ?? ""
		return raise(
			ExceptionName("X::NotEnoughDimensions"),
			"Cannot \(operation) a \(shown) dimension array with only \(got) dimensions",
			fields: [
				FaultField("operation", .string(operation)), FaultField("got-dimensions", .integer(got)),
				needed.map { FaultField("needed-dimensions", .integer($0)) } ?? FaultField("needed-dimensions", .string("")),
			])
	}

	// `X::TooManyDimensions`.
	@inline(never)
	mutating func tooManyDimensions(_ operation: String, got: Int, needed: Int) -> Raise {
		raise(
			ExceptionName("X::TooManyDimensions"),
			"Cannot \(operation) a \(needed) dimension array with \(got) dimensions",
			fields: [
				FaultField("operation", .string(operation)), FaultField("got-dimensions", .integer(got)),
				FaultField("needed-dimensions", .integer(needed)),
			])
	}

	// `X::IllegalDimensionInShape`.
	@inline(never)
	mutating func illegalDimension(_ size: String) -> Raise {
		raise(
			ExceptionName("X::IllegalDimensionInShape"),
			"Illegal dimension in shape: \(size). All dimensions must be integers bigger than 0",
			fields: [FaultField("dim", .number(size))])
	}

	// An index outside of its dimension; the dimensions are counted from
	// one.
	@inline(never)
	mutating func dimensionOutOfRange(_ index: Int64, dimension: Int, size: Int) -> Raise {
		raise(.adHoc, "Index \(index) for dimension \(dimension) out of range (must be 0..\(size - 1))")
	}

	// A subscript that would give a part of an array with a fixed shape.
	@inline(never)
	mutating func partialViewRefused() -> Raise {
		let feature = "Partially dimensioned views of shaped arrays"
		return raise(.notYetImplemented, "\(feature) not yet implemented. Sorry.", fields: [FaultField("feature", .string(feature))])
	}

	// The sizes of a shape as a failure shows them: numbers with spaces
	// between.
	func shapeText(_ array: ObjRef) -> String {
		(shape(of: array) ?? []).map { String($0) }.joined(separator: " ")
	}

	// `X::Assignment::ToShaped`: what was assigned has not the structure
	// of the shape. The array lies in rooted memory.
	@inline(never)
	mutating func toShapedRefused(_ array: ObjRef) -> Raise {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let exception = heap.keep(
			makeException(
				ExceptionName("X::Assignment::ToShaped"),
				message: "Assignment to array with shape \(shapeText(array)) must provide structured data",
				fields: [(name: "shape", value: shapeValue(of: array))]))
		return raise(exception: exception)
	}

	// `X::Assignment::ArrayShapeMismatch`. Both arrays lie in rooted
	// memory.
	@inline(never)
	mutating func shapeMismatch(from source: ObjRef, to target: ObjRef) -> Raise {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let action = heap.keep(heap.makeStr("assign"))
		let exception = heap.keep(
			makeException(
				ExceptionName("X::Assignment::ArrayShapeMismatch"),
				message: "Cannot assign an array of shape \(shapeText(source)) to an array of shape \(shapeText(target))",
				fields: [
					(name: "action", value: action), (name: "source-shape", value: shapeValue(of: source)),
					(name: "target-shape", value: shapeValue(of: target)),
				]))
		return raise(exception: exception)
	}

	// MARK: Leaves

	// The leaf at a place of an array with a fixed shape, read for
	// `access`: of an array without containers its value or a container
	// that stores into it; of any other the slot, and for a leaf nothing
	// was stored into the default of the elements or a container that
	// becomes the leaf when it is assigned to. The array lies in rooted
	// memory; the result is not rooted when it was made now.
	mutating func shapedLeaf(_ array: ObjRef, _ place: Int, _ access: DimensionAccess) -> Value {
		if heap.aux(of: array) & ListFlags.packed.rawValue != 0 {
			if access == .value {
				return heap.elementValue(array, Int64(place))
			}
			return packedReference(
				array, at: place, fieldCount: access == .store ? PackedReferenceLayout.assignmentFieldCount : VivifierLayout.fieldCount)
		}
		let slot = heap.elementValue(array, Int64(place))
		if !slot.isAbsent {
			return slot
		}
		if access == .value {
			return heap.field(elementDescriptor(array), DescriptorLayout.defaultValue)
		}
		return makeVivifier(array, place)
	}

	/// The leaves of an array with a fixed shape, each as something that
	/// can be stored into: a `List` of the containers of the leaves, of
	/// containers that become the leaf when they are assigned to, and for
	/// an array without containers of containers that store into it.
	/// Reading them assigns nothing.
	///
	/// - Parameter array: The array, in rooted memory.
	/// - Returns: The list; not rooted.
	public mutating func leafSlots(of array: ObjRef) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let count = heap.listCount(array)
		let leaves = heap.keep(makeEmptyList(type: .list, capacity: count))
		var place = 0
		while place < count {
			listPush(leaves, shapedLeaf(array, place, .element))
			place += 1
		}
		return leaves
	}

	// MARK: Assignment

	// `@a = …` for an array with a fixed shape: the array is emptied and
	// takes the values from its first leaf on. With one dimension the
	// right side is a row of values; with more it is a row of rows, as
	// deep as the shape. Another array with a fixed shape has to have the
	// same shape, and gives its leaves. The array lies in rooted memory.
	@inline(never)
	mutating func shapedStore(_ array: ObjRef, from source: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(array))
		heap.protect(source)
		let sizes = shape(of: array) ?? []
		let leaves = heap.listCount(array)
		if !source.isContainer, heap.isSlip(source), heap.isDefined(source), heap.listCount(source.ref) == 0 {
			throw raise(.adHoc, "Cannot Empty a shaped array as its size is fixed")
		}
		// What is produced on demand is produced now: all of it, or of a
		// source that may have no end as many values as there are places.
		var whole = source
		if !source.isContainer {
			if isLazySource(source) {
				whole = heap.keep(try firstValues(of: source, sizes.count == 1 ? leaves : (sizes.first ?? 0)))
			} else {
				whole = heap.keep(try reify(source))
			}
		}
		let given = heap.decont(whole)
		var values = Value.absent
		if !whole.isContainer, heap.isShaped(given) {
			// Another array with a fixed shape: the same shape, or with
			// one dimension here its leaves.
			let other = shape(of: given.ref) ?? []
			if other != sizes && !(sizes.count == 1 && other.count > 1 && heap.listCount(given.ref) == leaves) {
				if other.count < sizes.count {
					// Fewer dimensions: rows that are no rows.
					throw toShapedRefused(array)
				}
				throw shapeMismatch(from: given.ref, to: array)
			}
			values = heap.keep(leafValues(of: given.ref))
		} else if sizes.count == 1 {
			values = heap.keep(snapshotElements(of: whole))
			let count = heap.listCount(values.ref)
			if count > leaves {
				throw dimensionOutOfRange(Int64(leaves), dimension: 1, size: leaves)
			}
		} else {
			guard !whole.isContainer, heap.isList(given) else {
				throw toShapedRefused(array)
			}
			// The rows, each read to its end, into one row of leaves;
			// a place the right side leaves out is absent.
			let row = heap.keep(makeEmptyList(type: .list, capacity: leaves))
			var filled = 0
			while filled < leaves {
				listPush(row, .absent)
				filled += 1
			}
			try gatherRows(of: given, into: row.ref, sizes, level: 0, offset: 0, array)
			values = row
		}
		// Every value is accepted before the array changes.
		let count = heap.listCount(values.ref)
		if heap.aux(of: array) & ListFlags.packed.rawValue != 0 {
			let native = packedElement(of: array)
			let fresh = heap.keep(makePackedArray(like: array, capacity: leaves))
			try packedExtend(fresh.ref, to: leaves)
			var index = 0
			while index < count {
				let slot = heap.elementValue(values.ref, Int64(index))
				if !slot.isAbsent {
					let stored = try unbox(heap.decont(slot), as: native)
					packedPut(heap.field(fresh.ref, ListLayout.storage).ref, index, stored, native)
				}
				index += 1
			}
			packedMove(
				from: heap.field(fresh.ref, ListLayout.storage).ref, 0, to: heap.field(array, ListLayout.storage).ref,
				packedStart(array), count: leaves, native)
		} else {
			let fresh = heap.keep(makeEmptyList(type: .list, capacity: leaves))
			var index = 0
			while index < leaves {
				let slot = index < count ? heap.elementValue(values.ref, Int64(index)) : .absent
				if slot.isAbsent {
					listPush(fresh, .absent)
				} else {
					// The container is in `fresh`, and so rooted, before
					// the assignment, which can allocate for its message.
					listPush(fresh, makeScalar(descriptor: elementDescriptor(array)))
					try assign(heap.decont(slot), to: heap.elementValue(fresh.ref, Int64(index)))
				}
				index += 1
			}
			let storage = heap.field(array, ListLayout.storage).ref
			index = 0
			while index < leaves {
				heap.setField(storage, index, heap.elementValue(fresh.ref, Int64(index)))
				index += 1
			}
		}
		// The array of an attribute has been given a value.
		heap.setAux(of: array, to: heap.aux(of: array) & ~AttributeMark.unassigned)
	}

	// The first `count` values of a source that produces its values on
	// demand and may have no end, as a `List`; fewer when the values end
	// before. The source is outside of a container, in rooted memory; the
	// result is not rooted.
	mutating func firstValues(of source: Value, _ count: Int) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let values = heap.keep(makeEmptyList(type: .list, capacity: count))
		if isRange(source) {
			var position = 0
			while position < count {
				let value = try rangeValue(source, at: position)
				if value.isAbsent {
					break
				}
				listPush(values, value)
				position += 1
			}
			return values
		}
		let computed = try firstElements(of: source, count)
		let there = min(computed, count)
		var position = 0
		while position < there {
			var value = Value.absent
			if heap.isList(source) {
				value = heap.elementValue(source.ref, Int64(position))
			} else {
				value = try seqValue(source, at: position)
			}
			listPush(values, value.isAbsent ? nilValue : heap.decont(value))
			position += 1
		}
		return values
	}

	// The values of the leaves of an array with a fixed shape, without
	// their containers, as a `List`; a leaf nothing was stored into is
	// absent. Not rooted.
	mutating func leafValues(of array: ObjRef) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(array))
		let count = heap.listCount(array)
		let values = heap.keep(makeEmptyList(type: .list, capacity: count))
		var index = 0
		while index < count {
			let slot = heap.elementValue(array, Int64(index))
			listPush(values, slot.isAbsent ? .absent : heap.decont(slot))
			index += 1
		}
		return values
	}

	// Puts the values of rows nested as deep as the shape into a row of
	// leaves. `rows` is what stands for the dimension `level`: a
	// positional value, whose elements stand for the next one or, in the
	// last dimension, are the values. Anything else at a level above the
	// last has not the structure of the shape. Everything lies in rooted
	// memory.
	mutating func gatherRows(
		of rows: Value, into leaves: ObjRef, _ sizes: [Int], level: Int, offset: Int, _ array: ObjRef
	) throws(Raise) {
		// One level of the native stack for each dimension, and the
		// number of dimensions can come from data (a shape that is
		// computed).
		try requireNativeStack()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var whole = heap.decont(rows)
		if isLazySource(whole) {
			whole = heap.keep(try firstValues(of: whole, sizes[level]))
		} else if isSeq(whole) || isRange(whole) {
			whole = heap.keep(try reify(whole))
		} else if heap.isHash(whole) && heap.isDefined(whole) {
			whole = heap.keep(hashPairs(whole.ref))
		}
		guard heap.isList(whole), heap.isDefined(whole) else {
			throw toShapedRefused(array)
		}
		let count = heap.listCount(whole.ref)
		if level < sizes.count - 1 {
			// Every element has to be a row itself, before their number
			// is looked at: a flat row of values has not the structure of
			// the shape, however long it is.
			var position = 0
			while position < count {
				let row = heap.decont(heap.elementValue(whole.ref, Int64(position)))
				let isRow = row.isObject && heap.isDefined(row) && (heap.isList(row) || isSeq(row) || isRange(row) || heap.isHash(row))
				guard isRow else {
					throw toShapedRefused(array)
				}
				position += 1
			}
		}
		if count > sizes[level] {
			throw dimensionOutOfRange(Int64(sizes[level]), dimension: level + 1, size: sizes[level])
		}
		var stride = 1
		for size in sizes[(level + 1)...] {
			stride *= size
		}
		var index = 0
		while index < count {
			let slot = heap.elementValue(whole.ref, Int64(index))
			if level == sizes.count - 1 {
				if !slot.isAbsent {
					heap.setField(heap.field(leaves, ListLayout.storage).ref, offset + index, heap.decont(slot))
				}
			} else {
				try gatherRows(of: slot.isAbsent ? nilValue : slot, into: leaves, sizes, level: level + 1, offset: offset + index * stride, array)
			}
			index += 1
		}
	}
}
