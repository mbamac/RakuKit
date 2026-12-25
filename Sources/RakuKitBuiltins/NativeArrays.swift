// `array[T]`: an array whose elements are of a native type.
//
// The object is a positional object of a type of its own below `array`,
// which is below `List`. Its elements have no containers: they lie packed
// in one cell (`Runtime.makePackedArray`), a store cuts the value down to
// the type, and an element that is missing reads as zero (or as the empty
// string). Where an element has to be assigned to, the runtime gives a
// container that stands for it (`Runtime.elementSlot`).
//
// Nothing here is reached by `array[int]` as written until the brackets
// ask `Runtime.nativeArrayTypeRoutineName` for the type.

import RakuKitCore

extension ExceptionName {
	/// `X::Delete`: an element that cannot be removed.
	static let delete = ExceptionName("X::Delete")
	/// `X::MustBeParametric`: a type that needs an argument in brackets.
	static let mustBeParametric = ExceptionName("X::MustBeParametric")
}

enum NativeArrays {
	static let typeName = "array"

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		runtime.defineExceptionType(.delete)
		runtime.defineExceptionType(.mustBeParametric)
		let array = Allomorphs.define(&runtime, typeName, parents: [.list])
		runtime.addMethod("new", to: array, new)
		runtime.addMethod("raku", to: array, raku)
		runtime.addMethod("of", to: array, of)
		runtime.addMethod("ASSIGN-POS", to: array, assignPosition)
		runtime.addMethod("BIND-POS", to: array, bindPosition)
		runtime.addMethod("DELETE-POS", to: array, deletePosition)
		runtime.registerRoutine(Runtime.nativeArrayTypeRoutineName, parameterize)
		runtime.addMethod("push", to: array) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try add(&runtime, arguments, "push", ArrayMutation.push)
		}
		runtime.addMethod("unshift", to: array) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try add(&runtime, arguments, "unshift", ArrayMutation.unshift)
		}
		runtime.addMethod("sort", to: array, sort)
		runtime.addMethod("reverse", to: array, reverse)
		runtime.addMethod("deepmap", to: array, deepmap)
	}

	// The names of the classes of references to a native value.
	static let referenceTypeNames = [
		"IntLexRef", "UIntLexRef", "NumLexRef", "StrLexRef",
		"IntAttrRef", "UIntAttrRef", "NumAttrRef", "StrAttrRef",
		"IntPosRef", "UIntPosRef", "NumPosRef", "StrPosRef",
	]

	// Installed at the very end, so that the native functions registered
	// before keep their numbers.
	static func installForms(into runtime: inout Runtime) {
		for name in referenceTypeNames {
			let type = Allomorphs.define(&runtime, name, parents: [.any])
			runtime.addMethod("new", to: type, newReference)
		}
		guard let array = runtime.findType(named: typeName) else {
			return
		}
		for name in ["unique", "repeated", "squish"] {
			runtime.addMethod(name, to: array) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try copied(&runtime, arguments, name)
			}
		}
		runtime.addMethod("rotate", to: array, rotate)
		runtime.addMethod("head", to: array, head)
		runtime.addMethod("tail", to: array, tail)
		runtime.addMethod("first", to: array, first)
	}

	static func newReference(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.raise(.adHoc, "Cannot instantiate a native reference type")
	}

	// MARK: The types

	// What the elements are for each name of a native type.
	static func native(named name: String) -> ParameterInfo.Native? {
		switch name {
		case "int", "int64":
			return .int
		case "int8":
			return .int8
		case "int16":
			return .int16
		case "int32":
			return .int32
		case "uint", "uint64":
			return .uint64
		case "uint8", "byte":
			return .uint8
		case "uint16":
			return .uint16
		case "uint32":
			return .uint32
		case "num", "num64":
			return .num
		case "num32":
			return .num32
		case "str":
			return .str
		default:
			return nil
		}
	}

	// See `Runtime.nativeArrayTypeRoutineName`. The type is found again by
	// its name, so it is the same one every time.
	static func parameterize(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, Runtime.nativeArrayTypeRoutineName, &runtime)
		let element = runtime.heap.decont(arguments[0])
		let name = runtime.typeName(of: element)
		guard Support.isTypeObject(runtime, element), native(named: name) != nil,
			runtime.findType(named: name) == runtime.heap.typeID(of: element)
		else {
			throw runtime.raise(.adHoc, "Can only parameterize array with a native type, not \(name)")
		}
		let fullName = "\(typeName)[\(name)]"
		if let made = runtime.findType(named: fullName) {
			return .object(runtime.types.typeObject(of: made))
		}
		guard let array = runtime.findType(named: typeName),
			let made = try? runtime.defineType(name: fullName, parents: [array])
		else {
			throw runtime.raise(.internalError, "The type \(fullName) cannot be defined")
		}
		return .object(runtime.types.typeObject(of: made))
	}

	// The name of the type of the elements of `array[T]` or of a class
	// derived from it; nil for `array` itself.
	static func elementTypeName(_ runtime: borrowing Runtime, of type: TypeID) -> String? {
		for entry in Runtime.nativeTypeNames {
			if let known = runtime.findType(named: "\(typeName)[\(entry.name)]"), runtime.types.isSubtype(type, of: known) {
				return entry.name
			}
		}
		return nil
	}

	// MARK: Making

	// An array without elements of a type below `array`; not rooted.
	static func makeEmpty(
		_ runtime: inout Runtime, _ type: TypeID, elementName: String, _ native: ParameterInfo.Native, capacity: Int
	) -> Value {
		let element = runtime.findType(named: elementName) ?? .int
		return runtime.makePackedArray(
			type: type, element: native, elementType: element, name: "an element of \(typeName)[\(elementName)]",
			capacity: capacity)
	}

	// An array without elements like a native one: of its type, with
	// elements of its native type. The model lies in rooted memory; the
	// result is not rooted.
	static func makeEmpty(_ runtime: inout Runtime, like model: Value, capacity: Int) -> Value {
		let type = runtime.heap.typeID(of: model)
		let native = runtime.packedElement(of: model.ref)
		guard let name = elementTypeName(runtime, of: type) else {
			return runtime.makePackedArray(type: type, element: native, capacity: capacity)
		}
		return makeEmpty(&runtime, type, elementName: name, native, capacity: capacity)
	}

	// The values of a list or a sequence in an array of the type of
	// `model`. Both lie in rooted memory; the result is not rooted.
	static func array(_ runtime: inout Runtime, of source: Value, like model: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let values = runtime.heap.keep(try ListOrdering.elements(&runtime, source))
		let count = runtime.heap.listCount(values.ref)
		let result = runtime.heap.keep(makeEmpty(&runtime, like: model, capacity: count))
		var index = 0
		while index < count {
			try runtime.packedPush(result.ref, runtime.listValue(values.ref, index))
			index += 1
		}
		return result
	}

	// A second array with the elements of a native one. The array lies in
	// rooted memory; the result is not rooted.
	static func copy(_ runtime: inout Runtime, of source: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let count = runtime.heap.listCount(source.ref)
		let result = runtime.heap.keep(makeEmpty(&runtime, like: source, capacity: count))
		var index = 0
		while index < count {
			try runtime.packedPush(result.ref, runtime.heap.elementValue(source.ref, Int64(index)))
			index += 1
		}
		try shape(&runtime, result, like: source)
		return result
	}

	// Gives a new array the shape of the model, when that one has a shape.
	// Both lie in rooted memory, and the array has as many elements as the
	// model.
	static func shape(_ runtime: inout Runtime, _ array: Value, like model: Value) throws(Raise) {
		if runtime.heap.isShaped(model), let sizes = runtime.shape(of: model.ref) {
			try runtime.setShape(ofPacked: array.ref, sizes)
		}
	}

	// MARK: Methods

	// `array[T].new(…)`: the values given; a single list, sequence or range
	// gives its elements.
	static func new(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let invocantName = runtime.types.name(of: type)
		if invocantName != typeName && !invocantName.hasPrefix(typeName + "[") {
			// A class derived from a native array names no type for its
			// elements itself, whatever its parent names.
			throw runtime.raise(.mustBeParametric, "\(invocantName) *must* be parameterized")
		}
		guard let name = elementTypeName(runtime, of: type), let native = NativeArrays.native(named: name) else {
			throw runtime.raise(.mustBeParametric, "\(typeName) *must* be parameterized")
		}
		// The shape asked for, or that of the array `new` was called on.
		let invocant = runtime.heap.decont(arguments[0])
		let given = runtime.namedArgument("shape", of: arguments)
		var sizes: [Int]?
		if !given.isAbsent {
			sizes = try runtime.shapeSizes(from: [given])
		} else if runtime.heap.isShaped(invocant) {
			sizes = runtime.shape(of: invocant.ref)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if let sizes {
			let array = runtime.heap.keep(makeEmpty(&runtime, type, elementName: name, native, capacity: 0))
			try runtime.setShape(ofPacked: array.ref, sizes)
			try ShapedForms.store(&runtime, array, arguments)
			return array
		}
		let array = runtime.heap.keep(makeEmpty(&runtime, type, elementName: name, native, capacity: arguments.count - 1))
		if arguments.count == 2 {
			let only = runtime.heap.decont(arguments[1])
			if runtime.heap.isList(only) || runtime.isSeq(only) || runtime.isRange(only) {
				try runtime.refuseLazy(only, "new", onto: typeName)
				try runtime.packedAssign(array.ref, from: only)
				return array
			}
		}
		if arguments.count > 1 {
			var elements: [Value] = []
			elements.reserveCapacity(arguments.count - 1)
			var index = 1
			while index < arguments.count {
				elements.append(arguments[index])
				index += 1
			}
			let list = runtime.heap.keep(runtime.makeList(elements))
			try runtime.packedAssign(array.ref, from: list)
		}
		return array
	}

	// Whether an invocant is an array and not a type object.
	static func isInstance(_ runtime: borrowing Runtime, _ invocant: Value) -> Bool {
		runtime.nativeArrayKind(invocant) != nil
	}

	// `.push` and `.unshift`: a single value of another type is refused by
	// the name of what was done with it.
	static func add(
		_ runtime: inout Runtime, _ arguments: Arguments, _ action: String,
		_ method: (inout Runtime, Arguments) throws(Raise) -> Value
	) throws(Raise) -> Value {
		do {
			return try method(&runtime, arguments)
		} catch {
			let invocant = runtime.heap.decont(arguments[0])
			// An array with a shape takes no value, of whatever type.
			guard arguments.count == 2, !runtime.heap.isShaped(invocant), let kind = runtime.nativeArrayKind(invocant) else {
				throw error
			}
			let value = runtime.heap.decont(arguments[1])
			// A source without an end is refused for that, not for its type.
			if action == "unshift" && runtime.reach(of: value) >= .lazy {
				throw error
			}
			throw refused(&runtime, error, value, in: invocant, kind: kind, operation: "\(action) to \(kind) array")
		}
	}

	// The failure to report for a value a native array did not take:
	// `error` as it is, or a type check that names what was done.
	static func refused(
		_ runtime: inout Runtime, _ error: Raise, _ value: Value, in array: Value, kind: String, operation: String
	) -> Raise {
		guard !Support.mustPassOn(runtime), let name = elementTypeName(runtime, of: runtime.heap.typeID(of: array)),
			let element = runtime.findType(named: name)
		else {
			return error
		}
		let isInteger = runtime.heap.isInteger(value) && runtime.heap.isDefined(value)
		if runtime.heap.isSlip(value) || (isInteger && (kind == "int" || kind == "uint")) {
			// Several values, or a number that is only too large.
			return error
		}
		if runtime.takeFailure() == nil {
			_ = runtime.takeFault()
		}
		return runtime.nativeElementFailure(operation, got: value, expected: .object(runtime.types.typeObject(of: element)))
	}

	// `.sort`: an array of the same type, unless code says how to order
	// the values: then a sequence, as for any list. `:k` gives an array of
	// the positions.
	static func sort(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let sorted = try ListOrdering.anySort(&runtime, arguments)
		guard arguments.count == 1, let kind = runtime.nativeArrayKind(invocant) else {
			return sorted
		}
		if runtime.heap.isList(sorted) && kind != "int" && kind != "uint" {
			// Positions, which only an array of integers can hold.
			return sorted
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(sorted)
		return try array(&runtime, of: sorted, like: invocant)
	}

	// `.reverse`: an array of the same type.
	static func reverse(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let reversed = try ListOrdering.anyReverse(&runtime, arguments)
		guard isInstance(runtime, invocant) else {
			return reversed
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(reversed)
		let result = runtime.heap.keep(try array(&runtime, of: reversed, like: invocant))
		try shape(&runtime, result, like: invocant)
		return result
	}

	// `.rotate`: an array of the same type.
	static func rotate(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let rotated = try ListMethods.rotate(&runtime, arguments)
		guard isInstance(runtime, invocant) else {
			return rotated
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(rotated)
		let result = runtime.heap.keep(try array(&runtime, of: rotated, like: invocant))
		try shape(&runtime, result, like: invocant)
		return result
	}

	// The method any list has, which stands behind the one of `array`.
	static func inherited(_ runtime: inout Runtime, _ name: String, _ arguments: Arguments) throws(Raise) -> Value {
		let method = runtime.types.findMethod(runtime.symbols.intern(name), in: .list)
		guard method.isPresent else {
			let invocant = runtime.heap.decont(arguments[0])
			throw runtime.fail(.methodNotFound, "No such method '\(name)' for invocant of type '\(runtime.typeName(of: invocant))'")
		}
		let namedCount = runtime.namedArgumentCount(of: arguments)
		guard method.kind == .code, namedCount > 0 else {
			return try runtime.invoke(method, arguments)
		}
		// A method written in the language is handed the arguments passed by
		// name only by a call that names them.
		var positional: [Value] = []
		var index = 0
		while index < arguments.count {
			positional.append(arguments[index])
			index += 1
		}
		var named: [(name: String, value: Value)] = []
		index = 0
		while index < namedCount {
			named.append((
				name: runtime.namedArgumentName(at: index, of: arguments),
				value: runtime.namedArgumentValue(at: index, of: arguments)))
			index += 1
		}
		return try runtime.call(.object(method.code), positional, named: named)
	}

	// `.unique`, `.repeated`, `.squish`, `.head(n)`, `.tail(n)`: the values
	// the method of a list gives, in an array of the same type.
	static func copied(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let isArray = isInstance(runtime, invocant)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let values = runtime.heap.keep(try inherited(&runtime, name, arguments))
		guard isArray else {
			return values
		}
		// The first and last leaves of several dimensions stay a sequence.
		if (name == "head" || name == "tail") && ShapedForms.hasDimensions(&runtime, invocant) {
			return values
		}
		return try array(&runtime, of: values, like: invocant)
	}

	// The element at an end of an array, to be assigned to; what a missing
	// element reads as when the array has none.
	static func endElement(_ runtime: inout Runtime, _ array: Value, last: Bool) -> Value {
		let count = runtime.heap.listCount(array.ref)
		guard count > 0 else {
			let descriptor = runtime.heap.field(array.ref, ListLayout.descriptor)
			return runtime.heap.field(descriptor.ref, DescriptorLayout.defaultValue)
		}
		return runtime.elementSlot(array.ref, last ? count - 1 : 0)
	}

	// `.head` gives the first element itself, `.head(n)` an array, and
	// `.head(*)` what it gives for any list.
	static func head(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard isInstance(runtime, invocant), arguments.count <= 2 else {
			return try inherited(&runtime, "head", arguments)
		}
		if arguments.count == 1 {
			return endElement(&runtime, invocant, last: false)
		}
		let count = runtime.heap.decont(arguments[1])
		if count.isObject && runtime.heap.typeID(of: count) == .whatever {
			return try inherited(&runtime, "head", arguments)
		}
		return try copied(&runtime, arguments, "head")
	}

	// `.tail` gives the last element itself, `.tail(n)` an array.
	static func tail(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if arguments.count == 1 && isInstance(runtime, invocant) {
			return endElement(&runtime, invocant, last: true)
		}
		return try copied(&runtime, arguments, "tail")
	}

	// `.first` without a condition or an adverb: the first element itself.
	static func first(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if arguments.count == 1 && runtime.namedArgumentCount(of: arguments) == 0 && isInstance(runtime, invocant) {
			return endElement(&runtime, invocant, last: false)
		}
		return try inherited(&runtime, "first", arguments)
	}

	// `.sum(:wrap)`: the sum cut down to 64 bits, as native arithmetic
	// gives it. The array holds integers and lies in rooted memory.
	static func wrappingSum(_ runtime: inout Runtime, _ array: Value) throws(Raise) -> Value {
		let count = runtime.heap.listCount(array.ref)
		if runtime.nativeArrayKind(array) == "int" {
			var total: Int64 = 0
			var index = 0
			while index < count {
				total &+= runtime.heap.elementValue(array.ref, Int64(index)).intValue
				index += 1
			}
			return .int(total)
		}
		// Unsigned values can be long `Int`s: they are added exactly, and
		// an element of the widest unsigned type takes what fits it.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let total = runtime.heap.keep(try ListAggregates.sumOf(&runtime, array))
		let cell = runtime.heap.keep(runtime.makePackedArray(element: .uint64, capacity: 1))
		try runtime.packedPush(cell.ref, total)
		return runtime.packedPop(cell.ref)
	}

	// `.deepmap`: an array of the same type when the type takes all the
	// results, a list of them otherwise.
	static func deepmap(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let mapped = runtime.heap.keep(runtime.heap.decont(try inherited(&runtime, "deepmap", arguments)))
		guard isInstance(runtime, invocant), runtime.heap.isList(mapped) else {
			return mapped
		}
		do {
			return try array(&runtime, of: mapped, like: invocant)
		} catch {
			if Support.mustPassOn(runtime) {
				throw error
			}
			if runtime.takeFailure() == nil {
				_ = runtime.takeFault()
			}
			return mapped
		}
	}

	// `.raku`: the call that makes the same array.
	static func raku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let name = runtime.typeName(of: invocant)
		guard runtime.heap.isList(invocant) else {
			return runtime.heap.makeStr(name)
		}
		if runtime.heap.isShaped(invocant) {
			return runtime.heap.makeStr(try ShapedForms.raku(&runtime, invocant, name: name))
		}
		var parts: [String] = []
		var index = 0
		while index < runtime.heap.listCount(invocant.ref) {
			let element = runtime.listValue(invocant.ref, index)
			parts.append(try ObjectForms.rakuText(&runtime, element, itemized: false))
			index += 1
		}
		return runtime.heap.makeStr("\(name).new(\(parts.joined(separator: ", ")))")
	}

	// `.of`: the native type of the elements.
	static func of(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		guard let name = elementTypeName(runtime, of: type), let element = runtime.findType(named: name) else {
			return .object(runtime.types.typeObject(of: .mu))
		}
		return .object(runtime.types.typeObject(of: element))
	}

	// `.ASSIGN-POS`: gives the value as it came, not what the type of the
	// elements leaves of it.
	static func assignPosition(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 3 {
			let invocant = runtime.heap.decont(arguments[0])
			let position = runtime.heap.decont(arguments[1])
			if position.isInt && position.intValue >= 0 && !runtime.heap.isShaped(invocant), let kind = runtime.nativeArrayKind(invocant) {
				let value = runtime.heap.decont(arguments[2])
				do {
					try runtime.packedStore(value, into: invocant.ref, at: Int(position.intValue))
				} catch {
					throw refused(
						&runtime, error, value, in: invocant, kind: kind,
						operation: "assignment to \(kind) array element #\(position.intValue)")
				}
				return value
			}
		}
		let element = try SubscriptMethods.answer(&runtime, arguments, "ASSIGN-POS", .assign, positional: true)
		return arguments.count == 3 ? runtime.heap.decont(arguments[2]) : element
	}

	// An element of a native array is no variable another could stand for.
	static func bindPosition(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.raise(.bind, "Cannot bind to a natively typed array", fields: [FaultField("target", .string("a natively typed array"))])
	}

	static func deletePosition(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.raise(.delete, "Cannot delete from a natively typed array", fields: [FaultField("target", .string("a natively typed array"))])
	}
}
