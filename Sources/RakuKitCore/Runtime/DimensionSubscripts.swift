// Subscripts with several dimensions: `@a[1;2]`, and what makes an array
// with a fixed shape when a declaration runs.
//
// Compiled code hands what is subscripted and the dimensions, each as it
// was written, to one of the routines here. Which elements they pick is
// decided now, by what is subscripted:
//
//   - an array with a fixed shape takes all the indices at once and gives
//     the leaf they name (`ShapedArrays.swift`);
//   - an object whose class answers the subscript itself is asked once,
//     with every index (`AT-POS(1, 2)`);
//   - anything else is gone down into one dimension after the other, as
//     the subscripts `[1][2]` one on the other would.
//
// A dimension that picks several elements (a list, a range, the star,
// code) is no business of these routines, with one exception: of an array
// with a fixed shape they give the leaves picked, as a list. For
// everything else compiled code calls the routine of the library that
// walks such dimensions, and comes here only with dimensions that are one
// index each by the way they are written.

extension Runtime {
	/// The name of the routine that gives the value of `target[a;b]`: what
	/// is subscripted as it is, then the dimensions. No program can write
	/// the name.
	public static let dimensionValueRoutineName = "value at dimensions"

	/// The name of the routine that gives `target[a;b]` as it is, a
	/// container that can be stored into where there is one. Arguments as
	/// for ``dimensionValueRoutineName``.
	public static let dimensionElementRoutineName = "element at dimensions"

	/// The name of the routine that gives `target[a;b]` as the target of
	/// an assignment written straight to the subscript: an object whose
	/// class has `ASSIGN-POS` is then handed the value with all the
	/// indices. Arguments as for ``dimensionValueRoutineName``.
	public static let dimensionStoreRoutineName = "element at dimensions to store into"

	/// The name of the routine of `target[a;b] := value`: what is
	/// subscripted, the dimensions, the value, all as they are. It gives
	/// the value.
	public static let dimensionBindRoutineName = "bind at dimensions"

	/// The name of the routine that tells whether what is subscripted
	/// answers a subscript with several dimensions as a whole: an array
	/// with a fixed shape, or an object whose class answers `[ ]` itself.
	/// One argument.
	public static let dimensionOwnerRoutineName = "takes dimensions itself"

	/// The name of the routine of `target[a;b]:exists` for what
	/// ``dimensionOwnerRoutineName`` accepts. Arguments as for
	/// ``dimensionValueRoutineName``.
	public static let dimensionExistsRoutineName = "exists at dimensions"

	/// The name of the routine of `target[a;b]:delete` for what
	/// ``dimensionOwnerRoutineName`` accepts. Arguments as for
	/// ``dimensionValueRoutineName``.
	public static let dimensionDeleteRoutineName = "delete at dimensions"

	/// The name of the routine that makes the array of a declaration with
	/// a shape: the descriptor of the elements, or an empty array of a
	/// native type to make one like, then the sizes as they were written.
	/// The star alone and a type in the place of the sizes give an array
	/// without a shape.
	public static let shapedArrayRoutineName = "new array with a shape"

	/// The name of the routine that makes the model of the arrays of an
	/// attribute declared with a shape: arguments as for
	/// ``shapedArrayRoutineName``. The sizes are kept as they are written
	/// and read when an object is made: what it gives is handed to the
	/// routine that tells a class the type of an attribute.
	public static let shapeModelRoutineName = "shape of the arrays of an attribute"

	/// Installs the routines of this file. Called once, when the runtime
	/// is created, behind everything else, so that the numbers of the
	/// native functions before them stay as they are.
	mutating func installCoreDimensions() {
		registerRoutine(Runtime.dimensionValueRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try runtime.dimensionElement(arguments, .value)
		}
		registerRoutine(Runtime.dimensionElementRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try runtime.dimensionElement(arguments, .element)
		}
		registerRoutine(Runtime.dimensionStoreRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try runtime.dimensionElement(arguments, .store)
		}
		registerRoutine(Runtime.dimensionBindRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try runtime.dimensionBind(arguments)
		}
		registerRoutine(Runtime.dimensionOwnerRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			.bool(arguments.count > 0 && runtime.takesDimensions(runtime.heap.decont(arguments[0])))
		}
		// Both take the value of the adverb behind the dimensions: a
		// false one (`:!exists`, `:!delete`) asks for the opposite, or
		// for the element as it is.
		registerRoutine(Runtime.dimensionExistsRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			guard arguments.count >= 3 else {
				throw runtime.fail(.wrongArgumentCount, "\(Runtime.dimensionExistsRoutineName) needs a dimension and the adverb")
			}
			let wanted = try runtime.truth(of: arguments[arguments.count - 1])
			let found = try runtime.dimensionExists(Arguments(base: arguments.base, count: arguments.count - 1))
			return .bool(found == wanted)
		}
		registerRoutine(Runtime.dimensionDeleteRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			guard arguments.count >= 3 else {
				throw runtime.fail(.wrongArgumentCount, "\(Runtime.dimensionDeleteRoutineName) needs a dimension and the adverb")
			}
			let dimensions = Arguments(base: arguments.base, count: arguments.count - 1)
			guard try runtime.truth(of: arguments[arguments.count - 1]) else {
				return try runtime.dimensionElement(dimensions, .element)
			}
			return try runtime.dimensionDelete(dimensions)
		}
		registerRoutine(Runtime.shapedArrayRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try runtime.makeDeclaredShapedArray(arguments)
		}
		registerRoutine(Runtime.shapeModelRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			guard arguments.count >= 1 else {
				throw runtime.fail(.wrongArgumentCount, "\(Runtime.shapeModelRoutineName) needs what the elements are")
			}
			var written: [Value] = []
			var index = 1
			while index < arguments.count {
				written.append(arguments[index])
				index += 1
			}
			// The values lie in the registers of the call.
			return runtime.makeShapeModel(arguments[0], sizes: written)
		}
	}

	// MARK: Declarations

	// See `shapedArrayRoutineName`.
	@inline(never)
	mutating func makeDeclaredShapedArray(_ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 1 else {
			throw fail(.wrongArgumentCount, "\(Runtime.shapedArrayRoutineName) needs what the elements are")
		}
		let model = arguments[0]
		var written: [Value] = []
		var index = 1
		while index < arguments.count {
			written.append(arguments[index])
			index += 1
		}
		// The values lie in the registers of the call for as long as this
		// runs.
		let sizes = try shapeSizes(from: written)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if heap.isPacked(model) {
			let array = heap.keep(makePackedArray(like: model.ref))
			if let sizes {
				try setShape(ofPacked: array.ref, sizes)
			}
			return array
		}
		let descriptor = model.isObject && heap.typeID(of: model) == .containerDescriptor ? model.ref : ObjRef.null
		guard let sizes else {
			return makeArray(descriptor: descriptor)
		}
		return try makeShapedArray(descriptor: descriptor, shape: sizes)
	}

	// MARK: Elements

	// Whether a value, outside of a container, answers a subscript with
	// several dimensions as a whole.
	mutating func takesDimensions(_ object: Value) -> Bool {
		guard object.isObject else {
			return false
		}
		let cell = heap.header(of: object.ref)
		if cell.payloadKind.raw == PayloadKind.list.raw {
			return cell.aux & ListFlags.shaped.rawValue != 0 && !cell.isTypeObject
		}
		return classSupport.subscriptMethodCount != 0 && cell.payloadKind.raw != PayloadKind.hash.raw
			&& hasSubscriptMethod(classSupport.atPos, object)
	}

	/// The element of `target[a;b]`: see ``dimensionValueRoutineName``.
	///
	/// - Parameters:
	///   - arguments: What is subscripted and then the dimensions, as
	///     they are; in registers or other rooted memory.
	///   - access: What the element is read for.
	/// - Returns: The element; not rooted when it was made now.
	/// - Throws: ``Raise`` for an index outside of an array with a fixed
	///   shape, too few indices for one, and what a subscript with one
	///   index throws.
	public mutating func dimensionElement(_ arguments: Arguments, _ access: DimensionAccess) throws(Raise) -> Value {
		guard arguments.count >= 2 else {
			throw fail(.wrongArgumentCount, "A subscript with dimensions needs what is subscripted and a dimension")
		}
		let target = arguments[0]
		let object = heap.decont(target)
		if object.isObject {
			let cell = heap.header(of: object.ref)
			if cell.payloadKind.raw == PayloadKind.list.raw {
				if cell.aux & ListFlags.shaped.rawValue != 0 && !cell.isTypeObject {
					return try shapedElement(object.ref, arguments, access)
				}
			} else if classSupport.subscriptMethodCount != 0, cell.payloadKind.raw != PayloadKind.hash.raw,
				hasSubscriptMethod(classSupport.atPos, object) || (access == .store && hasSubscriptMethod(classSupport.assignPos, object))
			{
				if anyPicksSeveral(arguments) {
					// A dimension that picks several elements: one index
					// after the other, each asked of the class.
					return try walkedDimensions(arguments)
				}
				// An assignment to a class without `ASSIGN-POS` goes down
				// one index after the other, like a store into anything
				// else; every other use hands the class all the indices.
				if access != .store || hasSubscriptMethod(classSupport.assignPos, object) {
					return try dimensionThroughMethod(object, arguments, access)
				}
			}
		}
		if anyPicksSeveral(arguments) {
			// The star or code out of a variable in a dimension written
			// as one index.
			return try walkedDimensions(arguments)
		}
		// One dimension after the other. An element that is there under
		// a plain number is read in line, as the subscript instruction
		// reads it; nothing is allocated on that way.
		let last = arguments.count - 1
		var value = target
		var level = 1
		while level <= last {
			let index = arguments[level]
			let holder = heap.decont(value)
			guard index.isInt, holder.isObject else {
				break
			}
			let slot = heap.plainSlot(holder.ref, index.intValue)
			if slot.isAbsent {
				break
			}
			value = slot
			level += 1
		}
		if level > last {
			return value
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var held = heap.keep(value)
		while level <= last {
			var mark: UInt64 = 0
			if level == last {
				mark = access == .store ? Instruction.storeMark : (access == .value ? Instruction.valueMark : 0)
			}
			held = heap.keep(try CoreLists.atPos(&self, held, arguments[level], instruction: mark))
			level += 1
		}
		return held
	}

	// Whether a dimension, outside of a container, picks several
	// elements: a list, a sequence, a range, the star or code. `written`
	// is the dimension as it was passed: a list in a container is one
	// index.
	@inline(__always)
	func picksSeveral(_ dimension: Value, written: Value) -> Bool {
		guard dimension.isObject, heap.isDefined(dimension) else {
			return false
		}
		if isWhateverValue(dimension) || isHyperWhatever(dimension) || heap.isInvocable(dimension) || heap.isDispatcher(dimension) {
			return true
		}
		return !written.isContainer && (heap.isList(dimension) || isSeq(dimension) || isRange(dimension))
	}

	// Whether one of the dimensions in `arguments`, from the second on,
	// picks several elements. A plain number, which is what nearly every
	// dimension is, is passed by at once.
	@inline(__always)
	func anyPicksSeveral(_ arguments: Arguments) -> Bool {
		var level = 1
		while level < arguments.count {
			let written = arguments[level]
			if !written.isInt, picksSeveral(heap.decont(written), written: written) {
				return true
			}
			level += 1
		}
		return false
	}

	// The elements dimensions pick of which at least one picks several,
	// of anything but an array with a fixed shape: every dimension is
	// gone down into for each of its indices (a list its elements, the
	// star every index there is, code what it answers for the number of
	// elements), by a subscript with one index. The result is a `List`
	// of the elements as they are, so that it can be assigned to; not
	// rooted.
	@inline(never)
	mutating func walkedDimensions(_ arguments: Arguments) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let picked = heap.keep(makeEmptyList(type: .list))
		try walkDimension(arguments[0], arguments, level: 1, into: picked)
		return picked
	}

	// One step of `walkedDimensions`: `value` is what the dimensions in
	// front of `level` led to, in rooted memory.
	mutating func walkDimension(_ value: Value, _ arguments: Arguments, level: Int, into picked: Value) throws(Raise) {
		guard level < arguments.count else {
			listPush(picked, value)
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let written = arguments[level]
		let dimension = heap.decont(written)
		guard picksSeveral(dimension, written: written) else {
			let element = heap.keep(try CoreLists.atPos(&self, value, written))
			try walkDimension(element, arguments, level: level + 1, into: picked)
			return
		}
		if isWhateverValue(dimension) || isHyperWhatever(dimension) || heap.isInvocable(dimension) || heap.isDispatcher(dimension) {
			if isWhateverValue(dimension) || isHyperWhatever(dimension) {
				let count = try codeIndexCount(of: value)
				var index: Int64 = 0
				while index < count {
					let element = heap.keep(try CoreLists.atPos(&self, value, .int(index)))
					try walkDimension(element, arguments, level: level + 1, into: picked)
					index += 1
				}
				return
			}
			// Code is asked by the subscript itself, with the number of
			// elements.
			let element = heap.keep(try CoreLists.atPos(&self, value, written))
			try walkDimension(element, arguments, level: level + 1, into: picked)
			return
		}
		let indices = heap.keep(try reify(dimension))
		var position = 0
		while heap.isList(indices), position < heap.listCount(indices.ref) {
			let index = heap.keep(heap.elementValue(indices.ref, Int64(position)))
			let element = heap.keep(try CoreLists.atPos(&self, value, index))
			try walkDimension(element, arguments, level: level + 1, into: picked)
			position += 1
		}
	}

	// The element of an array with a fixed shape under the dimensions in
	// `arguments` from the second on. The array lies in rooted memory.
	@inline(never)
	mutating func shapedElement(_ array: ObjRef, _ arguments: Arguments, _ access: DimensionAccess) throws(Raise) -> Value {
		let sizes = shape(of: array) ?? []
		let given = arguments.count - 1
		var level = 1
		while level <= given {
			if picksSeveral(heap.decont(arguments[level]), written: arguments[level]) {
				return try shapedLeaves(array, arguments, sizes)
			}
			level += 1
		}
		guard given >= sizes.count else {
			if access == .store {
				throw notEnoughDimensions("assign to", got: given, needed: sizes.count)
			}
			throw partialViewRefused()
		}
		var place = 0
		level = 0
		while level < sizes.count {
			let index = try elementPosition(heap.decont(arguments[level + 1]))
			guard index >= 0, index < Int64(sizes[level]) else {
				throw dimensionOutOfRange(index, dimension: level + 1, size: sizes[level])
			}
			place = place * sizes[level] + Int(index)
			level += 1
		}
		if given == sizes.count {
			return shapedLeaf(array, place, access)
		}
		// More indices than dimensions: the rest goes to the leaf.
		if heap.aux(of: array) & ListFlags.packed.rawValue != 0 {
			throw tooManyDimensions(access == .store ? "assign to" : "access", got: given, needed: sizes.count)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var held = heap.keep(shapedLeaf(array, place, .element))
		level = sizes.count + 1
		while level <= given {
			var mark: UInt64 = 0
			if level == given {
				mark = access == .store ? Instruction.storeMark : (access == .value ? Instruction.valueMark : 0)
			}
			held = heap.keep(try CoreLists.atPos(&self, held, arguments[level], instruction: mark))
			level += 1
		}
		return held
	}

	// The leaves of an array with a fixed shape that dimensions pick of
	// which at least one picks several: every dimension gives its indices
	// (a list its elements, the star all of the dimension, code what it
	// answers for the size of the dimension), and the leaves come in the
	// order of the indices, the last dimension running fastest, as a
	// `List` of what can be stored into. Fewer or more dimensions than
	// the shape has are refused.
	@inline(never)
	mutating func shapedLeaves(_ array: ObjRef, _ arguments: Arguments, _ sizes: [Int]) throws(Raise) -> Value {
		guard arguments.count - 1 == sizes.count else {
			throw partialViewRefused()
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var picked: [[Int]] = []
		var level = 0
		while level < sizes.count {
			let written = arguments[level + 1]
			let dimension = heap.decont(written)
			var indices: [Int] = []
			if isWhateverValue(dimension) {
				indices = Array(0..<sizes[level])
			} else if picksSeveral(dimension, written: written), heap.isInvocable(dimension) || heap.isDispatcher(dimension) {
				let answer = heap.keep(try call(dimension, [.int(Int64(sizes[level]))]))
				indices = [Int(try elementPosition(heap.decont(answer)))]
			} else if picksSeveral(dimension, written: written) {
				let whole = heap.keep(try reify(dimension))
				var position = 0
				let count = heap.isList(whole) ? heap.listCount(whole.ref) : 0
				while position < count {
					let slot = heap.elementValue(whole.ref, Int64(position))
					indices.append(Int(try elementPosition(heap.decont(slot))))
					position += 1
				}
			} else {
				indices = [Int(try elementPosition(dimension))]
			}
			for index in indices where index < 0 || index >= sizes[level] {
				throw dimensionOutOfRange(Int64(index), dimension: level + 1, size: sizes[level])
			}
			picked.append(indices)
			level += 1
		}
		var total = 1
		for indices in picked {
			total *= indices.count
		}
		let leaves = heap.keep(makeEmptyList(type: .list, capacity: total))
		var counter = [Int](repeating: 0, count: picked.count)
		var number = 0
		while number < total {
			var place = 0
			for (dimension, indices) in picked.enumerated() {
				place = place * sizes[dimension] + indices[counter[dimension]]
			}
			listPush(leaves, shapedLeaf(array, place, .element))
			// The next combination: the last dimension runs fastest.
			var dimension = picked.count - 1
			while dimension >= 0 {
				counter[dimension] += 1
				if counter[dimension] < picked[dimension].count {
					break
				}
				counter[dimension] = 0
				dimension -= 1
			}
			number += 1
		}
		return leaves
	}

	// The indices in `arguments[first ..< first + count]` as a class
	// behind a subscript gets them, in rooted memory for as long as the
	// scope the caller opened lasts.
	mutating func methodIndices(_ arguments: Arguments, first: Int, count: Int, of receiver: Value) throws(Raise) -> [Value] {
		var places: [Value] = []
		var level = 0
		while level < count {
			places.append(heap.keep(try subscriptArgument(arguments[first + level], of: receiver, positional: true)))
			level += 1
		}
		return places
	}

	// The element of an object whose class answers `[ ]` itself, under
	// all the dimensions at once: `AT-POS(1, 2)`. For an assignment
	// written straight to the subscript a class with `ASSIGN-POS` is not
	// asked for the element: the result is a container that hands the
	// value assigned to it to that method, with every index.
	@inline(never)
	mutating func dimensionThroughMethod(_ receiver: Value, _ arguments: Arguments, _ access: DimensionAccess) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let places = try methodIndices(arguments, first: 1, count: arguments.count - 1, of: receiver)
		let writes = hasSubscriptMethod(classSupport.assignPos, receiver)
		if access == .store && writes {
			return dimensionProxy(of: receiver, at: places, holding: .object(core.anyObject))
		}
		let element = heap.keep(try callMethod(classSupport.atPos, on: receiver, places))
		if element.isContainer || !writes || access == .value {
			return element
		}
		return dimensionProxy(of: receiver, at: places, holding: heap.decont(element))
	}

	// The container that stands for an element under several indices of
	// an object whose class stores through a method: the place is the
	// list of the indices (`storeThroughProxy`). Everything lies in
	// rooted memory; the result is not rooted.
	mutating func dimensionProxy(of receiver: Value, at places: [Value], holding value: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let list = heap.keep(makeList(places))
		let proxy = subscriptProxy(of: receiver, at: list, holding: value, positional: true)
		heap.setField(proxy.ref, SubscriptProxyLayout.isPositional, .int(SubscriptProxyLayout.severalIndices))
		return proxy
	}

	// MARK: Binding

	// See `dimensionBindRoutineName`.
	@inline(never)
	mutating func dimensionBind(_ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 3 else {
			throw fail(.wrongArgumentCount, "A binding to a subscript with dimensions needs a dimension and a value")
		}
		let value = arguments[arguments.count - 1]
		let given = arguments.count - 2
		let object = heap.decont(arguments[0])
		var level = 1
		while level <= given {
			if picksSeveral(heap.decont(arguments[level]), written: arguments[level]) {
				// Several elements take no binding.
				throw bindSliceFailure(arguments[0], zen: false)
			}
			level += 1
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if heap.isShaped(object) {
			let array = object.ref
			let sizes = shape(of: array) ?? []
			guard given >= sizes.count else {
				throw notEnoughDimensions("bind to", got: given, needed: sizes.count)
			}
			guard given == sizes.count else {
				throw tooManyDimensions("bind to", got: given, needed: sizes.count)
			}
			if heap.aux(of: array) & ListFlags.packed.rawValue != 0 {
				let target = "a natively typed shaped array"
				throw raise(.bind, "Cannot bind to \(target)", fields: [FaultField("target", .string(target))])
			}
			var place = 0
			level = 0
			while level < sizes.count {
				let index = try elementPosition(heap.decont(arguments[level + 1]))
				guard index >= 0, index < Int64(sizes[level]) else {
					throw dimensionOutOfRange(index, dimension: level + 1, size: sizes[level])
				}
				place = place * sizes[level] + Int(index)
				level += 1
			}
			var bound = value
			let own = heap.field(array, ListLayout.descriptor)
			if own.isObject {
				bound = heap.keep(try valueBound(value, heldTo: own.ref))
			}
			let slot = boundElement(bound)
			heap.setField(heap.field(array, ListLayout.storage).ref, place, slot)
			return value
		}
		if takesDimensions(object), let binder = symbols.lookup("BIND-POS"), hasSubscriptMethod(binder, object) {
			var places = try methodIndices(arguments, first: 1, count: given, of: object)
			places.append(value)
			// What the method answers is the value of the binding.
			return try callMethod(binder, on: object, places)
		}
		// Down to what holds the last dimension, and the binding of one
		// index there.
		var owner = arguments[0]
		if given > 1 {
			owner = heap.keep(try dimensionElement(Arguments(base: arguments.base, count: given), .element))
		}
		let first = heap.protect(owner)
		heap.protect(arguments[given])
		heap.protect(value)
		return try CoreVariables.bindPosition(&self, Arguments(base: heap.scopedRootPointer(first), count: 3))
	}

	// MARK: Existence and removal

	// The place of a leaf under the indices in `arguments` from the
	// second on, which are as many as the shape has dimensions; nil when
	// one of them lies outside of its dimension.
	mutating func leafPlace(_ arguments: Arguments, _ sizes: [Int]) throws(Raise) -> Int? {
		var place = 0
		var level = 0
		while level < sizes.count {
			let index = try elementPosition(heap.decont(arguments[level + 1]))
			guard index >= 0, index < Int64(sizes[level]) else {
				return nil
			}
			place = place * sizes[level] + Int(index)
			level += 1
		}
		return place
	}

	/// `target[a;b]:exists` for an array with a fixed shape or an object
	/// whose class answers `[ ]` itself: see
	/// ``dimensionExistsRoutineName``.
	///
	/// - Parameter arguments: What is subscripted and the dimensions, in
	///   rooted memory.
	/// - Throws: ``Raise`` for dimensions that pick several elements, and
	///   what the method of a class throws.
	public mutating func dimensionExists(_ arguments: Arguments) throws(Raise) -> Bool {
		let object = heap.decont(arguments[0])
		let given = arguments.count - 1
		if heap.isShaped(object) {
			let sizes = shape(of: object.ref) ?? []
			var level = 0
			// Every index that names a dimension has to lie in it.
			while level < min(given, sizes.count) {
				let index = try elementPosition(heap.decont(arguments[level + 1]))
				guard index >= 0, index < Int64(sizes[level]) else {
					return false
				}
				level += 1
			}
			guard given >= sizes.count else {
				// A part of the array that is there.
				return true
			}
			guard let place = try leafPlace(arguments, sizes) else {
				return false
			}
			let leaf = heap.elementValue(object.ref, Int64(place))
			if given == sizes.count || leaf.isAbsent {
				return !leaf.isAbsent
			}
			// More indices than dimensions: the leaf is asked.
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			var held = heap.keep(leaf)
			level = sizes.count + 1
			while level < given {
				held = heap.keep(try CoreLists.atPos(&self, held, arguments[level]))
				level += 1
			}
			return try elementExists(held, at: arguments[given], positional: true)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let asker = hasSubscriptMethod(classSupport.existsPos, object) ? classSupport.existsPos : classSupport.atPos
		let places = try methodIndices(arguments, first: 1, count: given, of: object)
		let answer = heap.keep(try callMethod(asker, on: object, places))
		if asker == classSupport.atPos {
			return heap.isDefined(heap.decont(answer))
		}
		return try truth(of: answer)
	}

	/// `target[a;b]:delete` for an array with a fixed shape or an object
	/// whose class answers `[ ]` itself: see
	/// ``dimensionDeleteRoutineName``.
	///
	/// - Parameter arguments: What is subscripted and the dimensions, in
	///   rooted memory.
	/// - Returns: What the element held; `Nil` for a leaf nothing was
	///   stored into. Not rooted.
	/// - Throws: ``Raise`` for too few dimensions, an index outside of
	///   its dimension, an array of a native type, and what the method of
	///   a class throws.
	public mutating func dimensionDelete(_ arguments: Arguments) throws(Raise) -> Value {
		let object = heap.decont(arguments[0])
		let given = arguments.count - 1
		if heap.isShaped(object) {
			let array = object.ref
			let sizes = shape(of: array) ?? []
			guard given >= sizes.count else {
				throw notEnoughDimensions("delete from", got: given, needed: sizes.count)
			}
			guard given == sizes.count else {
				throw tooManyDimensions("delete from", got: given, needed: sizes.count)
			}
			if heap.aux(of: array) & ListFlags.packed.rawValue != 0 {
				let target = "a natively typed shaped array"
				throw raise(ExceptionName("X::Delete"), "Cannot delete from \(target)", fields: [FaultField("target", .string(target))])
			}
			var level = 0
			while level < sizes.count {
				let index = try elementPosition(heap.decont(arguments[level + 1]))
				guard index >= 0, index < Int64(sizes[level]) else {
					throw dimensionOutOfRange(index, dimension: level + 1, size: sizes[level])
				}
				level += 1
			}
			guard let place = try leafPlace(arguments, sizes) else {
				return nilValue
			}
			let slot = heap.elementValue(array, Int64(place))
			heap.setField(heap.field(array, ListLayout.storage).ref, place, .absent)
			return slot.isAbsent ? nilValue : heap.decont(slot)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		guard hasSubscriptMethod(classSupport.deletePos, object) else {
			// A class without `DELETE-POS`: down to what holds the last
			// index, one index after the other, and the removal there.
			guard given > 1 else {
				throw raise(.adHoc, "Cannot delete from \(typeName(of: object))")
			}
			var owner = arguments[0]
			var level = 1
			while level < given {
				owner = heap.keep(try CoreLists.atPos(&self, owner, arguments[level]))
				level += 1
			}
			let removed = try elementDelete(owner, at: arguments[given], positional: true)
			return removed.isAbsent ? nilValue : heap.decont(removed)
		}
		let places = try methodIndices(arguments, first: 1, count: given, of: object)
		return try callMethod(classSupport.deletePos, on: object, places)
	}
}
