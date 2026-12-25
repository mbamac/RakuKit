// What the library adds for arrays with a fixed shape (`my @a[2;3]`):
// `.shape`, the texts with the structure of the dimensions, the methods
// that give the indices of the leaves, the subscript methods with several
// indices, and the refusals of what would change the size.
//
// With more than one dimension the elements of such an array, its leaves,
// are what `Heap.listCount` and `Heap.listSlot` give, so what walks a
// list walks the leaves and needs nothing from here.

import RakuKitCore

enum ShapedForms {
	// Number of elements of a row `.gist` shows before `...`.
	static let gistRowLimit = 10

	// Installed at the very end, so that the native functions registered
	// before keep their numbers.
	static func install(into runtime: inout Runtime) {
		var types = [TypeID.array]
		if let native = runtime.findType(named: NativeArrays.typeName) {
			types.append(native)
		}
		for type in types {
			runtime.addMethod("shape", to: type, shapeMethod)
		}
		// What the methods of the prelude ask, so that a list without a
		// shape goes the way of any list but for this one question.
		runtime.registerRoutine("HAS-DIMENSIONS") { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Support.expect(1, arguments, "HAS-DIMENSIONS", &runtime)
			let value = runtime.heap.decont(arguments[0])
			return .bool(hasDimensions(&runtime, value))
		}
		runtime.registerRoutine("IS-SHAPED") { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Support.expect(1, arguments, "IS-SHAPED", &runtime)
			return .bool(runtime.heap.isShaped(runtime.heap.decont(arguments[0])))
		}
		runtime.registerRoutine("SHAPED-LEAVES") { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Support.expect(1, arguments, "SHAPED-LEAVES", &runtime)
			return runtime.leafSlots(of: runtime.heap.decont(arguments[0]).ref)
		}
		runtime.registerRoutine("SHAPED-INDEXED", indexed)
	}

	// MARK: Asking

	// Whether a value, outside of a container, is an array with more than
	// one dimension.
	static func hasDimensions(_ runtime: inout Runtime, _ value: Value) -> Bool {
		guard runtime.heap.isShaped(value) else {
			return false
		}
		return (runtime.shape(of: value.ref)?.count ?? 0) > 1
	}

	// `.shape`: the sizes of the dimensions; `(*,)` without a shape.
	static func shapeMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.heap.isShaped(invocant) {
			return runtime.shapeValue(of: invocant.ref)
		}
		return runtime.makeList([.object(runtime.core.whateverInstance)])
	}

	// MARK: Refusals

	// `push` and the others that change the size of an array: refused for
	// an array with a fixed shape, before anything about the values is
	// asked.
	static func refuseSizeChange(_ runtime: inout Runtime, _ array: Value, _ operation: String) throws(Raise) {
		if runtime.heap.isShaped(runtime.heap.decont(array)) {
			throw runtime.fixedDimensionRefused(operation)
		}
	}

	// `reverse` and `rotate`: refused with more than one dimension.
	static func refuseDimensions(_ runtime: inout Runtime, _ value: Value, _ operation: String) throws(Raise) {
		if hasDimensions(&runtime, value) {
			throw runtime.fixedDimensionRefused(operation)
		}
	}

	// MARK: Indices

	// `SHAPED-INDEXED(array, name)`: `.keys`, `.kv`, `.pairs`,
	// `.antipairs` and `.invert` of an array with more than one dimension,
	// where the index of a leaf is the list of its indices.
	static func indexed(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "SHAPED-INDEXED", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		let name = try runtime.stringify(arguments[1])
		guard let sizes = runtime.shape(of: invocant.ref) else {
			throw runtime.raise(.internalError, "SHAPED-INDEXED needs an array with a shape")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let leaves = runtime.heap.keep(runtime.leafSlots(of: invocant.ref))
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		let count = runtime.heap.listCount(leaves.ref)
		var indices = [Int](repeating: 0, count: sizes.count)
		var place = 0
		while place < count {
			// One scope a leaf: the number of leaves has no bound.
			let turn = runtime.heap.openScope()
			defer { runtime.heap.closeScope(turn) }
			let key = runtime.heap.keep(runtime.makeList(indices.map { Value.int(Int64($0)) }))
			let slot = runtime.heap.elementValue(leaves.ref, Int64(place))
			switch name {
			case "keys":
				runtime.listPush(result, key)
			case "kv":
				runtime.listPush(result, key)
				runtime.listPush(result, slot)
			case "pairs":
				runtime.listPush(result, runtime.makePair(key: key, value: slot))
			default:
				// The pair turned round: the value is the key.
				let value = runtime.heap.keep(runtime.listValue(leaves.ref, place))
				runtime.listPush(result, runtime.makePair(key: value, value: key))
			}
			// The last index runs fastest.
			var level = sizes.count - 1
			while level >= 0 {
				indices[level] += 1
				if indices[level] < sizes[level] {
					break
				}
				indices[level] = 0
				level -= 1
			}
			place += 1
		}
		return runtime.makeSeq(of: result)
	}

	// MARK: Subscript methods

	// `AT-POS(i, j)` and the four others on an array with a fixed shape
	// that are not for one index of one dimension. Nil for those, and for
	// a call without an index, which go the way of any array.
	static func subscriptMethod(
		_ runtime: inout Runtime, _ arguments: Arguments, _ operation: SubscriptMethods.Operation
	) throws(Raise) -> Value? {
		let invocant = runtime.heap.decont(arguments[0])
		let takesValue = operation == .assign || operation == .bind
		let places = arguments.count - 1 - (takesValue ? 1 : 0)
		guard places >= 1, places > 1 || hasDimensions(&runtime, invocant) else {
			return nil
		}
		switch operation {
		case .at:
			return try runtime.dimensionElement(arguments, .element)
		case .exists:
			return .bool(try runtime.dimensionExists(arguments))
		case .delete:
			return try runtime.dimensionDelete(arguments)
		case .assign:
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let element = runtime.heap.keep(
				try runtime.dimensionElement(Arguments(base: arguments.base, count: arguments.count - 1), .store))
			try runtime.assign(arguments[arguments.count - 1], to: element)
			return element
		case .bind:
			guard let bind = runtime.findRoutine(Runtime.dimensionBindRoutineName) else {
				throw runtime.raise(.internalError, "The routine \(Runtime.dimensionBindRoutineName) is missing")
			}
			var given: [Value] = []
			var index = 0
			while index < arguments.count {
				given.append(arguments[index])
				index += 1
			}
			return try runtime.callNative(bind, given)
		}
	}

	// MARK: Making

	// `Array.new(:shape(…), …)`: an array of the shape that holds the
	// values given: a single list gives its elements, several arguments
	// are one element each. The descriptor is null for untyped elements.
	static func new(
		_ runtime: inout Runtime, _ arguments: Arguments, _ descriptor: ObjRef, _ sizes: [Int], type: TypeID = .array
	) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let array = runtime.heap.keep(try runtime.makeShapedArray(descriptor: descriptor, shape: sizes, type: type))
		try store(&runtime, array, arguments)
		return array
	}

	// Stores the arguments of a constructor after the invocant into a new
	// array with a shape, which lies in rooted memory.
	static func store(_ runtime: inout Runtime, _ array: Value, _ arguments: Arguments) throws(Raise) {
		if arguments.count < 2 {
			return
		}
		if arguments.count == 2 {
			let only = runtime.heap.decont(arguments[1])
			if runtime.heap.isList(only) || runtime.isSeq(only) || runtime.isRange(only) {
				try runtime.assign(only, to: array)
				return
			}
		}
		var elements: [Value] = []
		var index = 1
		while index < arguments.count {
			elements.append(arguments[index])
			index += 1
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeList(elements))
		try runtime.assign(list, to: array)
	}

	// `.clone` of an array of containers with a shape: the same shape, new
	// containers for the leaves that are there. The array lies in rooted
	// memory; the result is not rooted.
	static func clone(_ runtime: inout Runtime, _ source: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let own = runtime.heap.field(source.ref, ListLayout.descriptor)
		let descriptor = own.isObject ? own.ref : ObjRef.null
		let result = runtime.heap.keep(
			try runtime.makeShapedArray(
				descriptor: descriptor, shape: runtime.shape(of: source.ref) ?? [], type: runtime.heap.typeID(of: source)))
		let storage = runtime.heap.field(result.ref, ListLayout.storage).ref
		let count = runtime.heap.listCount(source.ref)
		var index = 0
		while index < count {
			if !runtime.heap.elementValue(source.ref, Int64(index)).isAbsent {
				let container = runtime.makeScalar(descriptor: own.isObject ? own.ref : runtime.core.defaultDescriptor)
				runtime.heap.setField(storage, index, container)
				try runtime.assign(runtime.listValue(source.ref, index), to: container)
			}
			index += 1
		}
		return result
	}

	// MARK: Texts

	// `.gist`: rows within rows, one under the other; a long row ends with
	// `...`. The array lies in rooted memory.
	static func gist(_ runtime: inout Runtime, _ array: Value) throws(Raise) -> String {
		let sizes = runtime.shape(of: array.ref) ?? []
		return try gistRow(&runtime, array, sizes, level: 0, place: 0)
	}

	// The number of leaves one step of a dimension passes over.
	static func stride(_ sizes: [Int], _ level: Int) -> Int {
		var leaves = 1
		for size in sizes[(level + 1)...] {
			leaves *= size
		}
		return leaves
	}

	static func gistRow(
		_ runtime: inout Runtime, _ array: Value, _ sizes: [Int], level: Int, place: Int
	) throws(Raise) -> String {
		let isLeafRow = level == sizes.count - 1
		if !isLeafRow {
			// One level for every dimension.
			try runtime.requireNativeStack()
		}
		let step = stride(sizes, level)
		var parts: [String] = []
		var index = 0
		while index < sizes[level] {
			if index == gistRowLimit {
				parts.append("...")
				break
			}
			if isLeafRow {
				let element = runtime.listValue(array.ref, place + index)
				parts.append(try TextForms.gist(&runtime, element))
			} else {
				parts.append(try gistRow(&runtime, array, sizes, level: level + 1, place: place + index * step))
			}
			index += 1
		}
		let separator = isLeafRow ? " " : "\n" + String(repeating: " ", count: level + 1)
		return "[" + parts.joined(separator: separator) + "]"
	}

	// `.raku`: the call that makes the same array, `name` being the type
	// as it is written. The array lies in rooted memory.
	static func raku(_ runtime: inout Runtime, _ array: Value, name: String) throws(Raise) -> String {
		let sizes = runtime.shape(of: array.ref) ?? []
		let shape = sizes.count == 1 ? "\(sizes[0])," : sizes.map { String($0) }.joined(separator: ", ")
		var data = try rakuRow(&runtime, array, sizes, level: 0, place: 0)
		if sizes.count > 1 {
			// The rows of the first dimension are arguments of their own.
			data = String(data.dropFirst().dropLast())
		}
		return "\(name).new(:shape(\(shape)), \(data))"
	}

	static func rakuRow(
		_ runtime: inout Runtime, _ array: Value, _ sizes: [Int], level: Int, place: Int
	) throws(Raise) -> String {
		let isLeafRow = level == sizes.count - 1
		if !isLeafRow {
			// One level for every dimension.
			try runtime.requireNativeStack()
		}
		let step = stride(sizes, level)
		var parts: [String] = []
		var index = 0
		while index < sizes[level] {
			if isLeafRow {
				let element = runtime.listValue(array.ref, place + index)
				parts.append(try ObjectForms.rakuText(&runtime, element, itemized: false))
			} else {
				parts.append(try rakuRow(&runtime, array, sizes, level: level + 1, place: place + index * step))
			}
			index += 1
		}
		// A single element that holds values of its own, a row among them,
		// keeps a comma after it.
		var comma = ""
		if parts.count == 1 && (!isLeafRow || ObjectForms.isIterable(runtime, runtime.listValue(array.ref, place))) {
			comma = ","
		}
		return "[" + parts.joined(separator: ", ") + comma + "]"
	}
}
