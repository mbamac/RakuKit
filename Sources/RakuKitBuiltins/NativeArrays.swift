// `array[T]`: an array whose elements are of a native type.
//
// The object is a positional object of a type of its own below `array`,
// which is below `List`, with the flag of an array and a descriptor for its
// elements that names the native type. Every element is the container a
// natively typed variable is, so a store cuts the value down to the type,
// an element that is missing reads as zero (or as the empty string), and
// what works on arrays works on it. The elements are not packed.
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

	// MARK: Methods

	// `array[T].new(…)`: the values given; a single list, sequence or range
	// gives its elements.
	static func new(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		guard let name = elementTypeName(runtime, of: type), let native = NativeArrays.native(named: name) else {
			throw runtime.raise(.mustBeParametric, "\(typeName) *must* be parameterized")
		}
		if !runtime.namedArgument("shape", of: arguments).isAbsent {
			let feature = "The shape of a native array"
			throw runtime.raise(.notYetImplemented, "\(feature) not yet implemented. Sorry.", fields: [FaultField("feature", .string(feature))])
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let array = runtime.heap.keep(makeEmpty(&runtime, type, elementName: name, native, capacity: arguments.count - 1))
		if arguments.count == 2 {
			let only = runtime.heap.decont(arguments[1])
			if runtime.heap.isList(only) || runtime.isSeq(only) || runtime.isRange(only) {
				try runtime.refuseLazy(only, "new", onto: typeName)
				let values = runtime.heap.keep(try ListOrdering.elements(&runtime, only))
				var position = 0
				while position < runtime.heap.listCount(values.ref) {
					let value = runtime.listValue(values.ref, position)
					try runtime.arrayPush(array, value)
					position += 1
				}
				return array
			}
		}
		var index = 1
		while index < arguments.count {
			try runtime.arrayPush(array, arguments[index])
			index += 1
		}
		return array
	}

	// An array without elements; not rooted.
	static func makeEmpty(
		_ runtime: inout Runtime, _ type: TypeID, elementName: String, _ native: ParameterInfo.Native, capacity: Int
	) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let array = runtime.heap.keep(runtime.makeEmptyList(type: type, capacity: capacity))
		let descriptor = runtime.makeNativeElementDescriptor(
			native, name: "an element of \(typeName)[\(elementName)]", element: runtime.findType(named: elementName) ?? .int, of: array.ref)
		runtime.heap.setField(array.ref, ListLayout.descriptor, .object(descriptor))
		// The type is not below `Array`, whose methods and type tests
		// would take it for an ordinary one, so the flag is set here.
		runtime.heap.setAux(of: array.ref, to: runtime.heap.aux(of: array.ref) | ListFlags.array.rawValue)
		return array
	}

	// The values of a list or a sequence in an array of the type of
	// `model`. Both lie in rooted memory; the result is not rooted.
	static func array(_ runtime: inout Runtime, of source: Value, like model: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeArray(like: model))
		let values = runtime.heap.keep(try ListOrdering.elements(&runtime, source))
		var index = 0
		while index < runtime.heap.listCount(values.ref) {
			let value = runtime.listValue(values.ref, index)
			try runtime.arrayPush(result, value)
			index += 1
		}
		return result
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
			guard arguments.count == 2, !runtime.isTakePending, let kind = runtime.nativeArrayKind(invocant),
				let name = elementTypeName(runtime, of: runtime.heap.typeID(of: invocant)), let element = runtime.findType(named: name)
			else {
				throw error
			}
			let value = runtime.heap.decont(arguments[1])
			let isInteger = runtime.heap.isInteger(value) && runtime.heap.isDefined(value)
			if runtime.heap.isSlip(value) || (isInteger && (kind == "int" || kind == "uint")) {
				// Several values, or a number that is only too large.
				throw error
			}
			if runtime.takeFailure() == nil {
				_ = runtime.takeFault()
			}
			throw runtime.nativeElementFailure(
				"\(action) to \(kind) array", got: value, expected: .object(runtime.types.typeObject(of: element)))
		}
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
		return try array(&runtime, of: reversed, like: invocant)
	}

	// `.deepmap`: an array of the same type when the type takes all the
	// results, a list of them otherwise.
	static func deepmap(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		// The method any list has, which stands behind this one.
		let method = runtime.types.findMethod(runtime.symbols.intern("deepmap"), in: .list)
		guard method.isPresent else {
			throw runtime.fail(.methodNotFound, "No such method 'deepmap' for invocant of type '\(runtime.typeName(of: invocant))'")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let mapped = runtime.heap.keep(runtime.heap.decont(try runtime.invoke(method, arguments)))
		guard isInstance(runtime, invocant), runtime.heap.isList(mapped) else {
			return mapped
		}
		do {
			return try array(&runtime, of: mapped, like: invocant)
		} catch {
			if runtime.isTakePending {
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
