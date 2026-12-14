// `Type(…)`: turning values into a type by calling its name.
//
// The generator compiles a call of a name that is a type, and no routine,
// into a call of the routine registered here, with the type object in front
// of the arguments. One argument is the value to turn; several are a list
// of them, which is turned as one value.
//
// A value that is of the type already is the result. Otherwise the value is
// asked first, through its method named like the type (`"3".Int`), then the
// type, through its method `COERCE`. What either of them answers has to be
// of the type; a `Failure` passes as it is, so that a text that is no number
// fails the way the method fails it.

extension ExceptionName {
	/// `X::Coerce::Impossible`.
	public static let impossibleCoercion = ExceptionName("X::Coerce::Impossible")
}

extension Runtime {
	/// The name of the routine a call of a type's name compiles into: the
	/// type object, then the arguments of the call as they were written.
	public static let coercionRoutineName = "coerce by type name"

	/// Turns a value into a type the way a call of the type's name does.
	///
	/// - Parameters:
	///   - value: The value, as it is; in rooted memory.
	///   - wanted: The type object, outside of a container; in rooted
	///     memory.
	/// - Returns: The value itself when it is of the type, or what its
	///   method named like the type or the method `COERCE` of the type
	///   gave; not rooted.
	/// - Throws: ``Raise`` of class `X::Coerce::Impossible` when neither
	///   method exists or the answer is not of the type, and whatever the
	///   method throws.
	public mutating func coerce(_ value: Value, to wanted: Value) throws(Raise) -> Value {
		let type = heap.typeID(of: wanted)
		let given = heap.decont(value)
		let source = heap.typeID(of: given)
		if type == .null || source == .null {
			throw fail(.invalidOperand, "\(Runtime.coercionRoutineName) needs a type and a value")
		}
		if typeConforms(source, to: type) {
			return given
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let own = symbols.intern(types.name(of: type))
		if findMethod(own, on: given).isPresent {
			let answer = heap.keep(try callMethod(own, on: given))
			return try checkCoerced(answer, from: source, to: type, by: types.name(of: type))
		}
		let general = symbols.intern("COERCE")
		if findMethod(general, on: wanted).isPresent {
			let answer = heap.keep(try callMethod(general, on: wanted, [given]))
			return try checkCoerced(answer, from: source, to: type, by: "COERCE")
		}
		throw impossibleCoercion(from: source, to: type, "no acceptable coercion method found")
	}

	// What a coercion method answered, when it is of the wanted type or a
	// `Failure`; anything else fails the coercion.
	mutating func checkCoerced(_ answer: Value, from source: TypeID, to type: TypeID, by method: String) throws(Raise) -> Value {
		let result = heap.decont(answer)
		let got = heap.typeID(of: result)
		if isFailure(result) || (got != .null && typeConforms(got, to: type)) {
			return result
		}
		let shown = got == .null ? "<absent>" : types.name(of: got)
		let isTypeObject = result.isObject && heap.header(of: result.ref).isTypeObject
		let what = isTypeObject ? "a type object \(shown)" : "an instance of \(shown)"
		throw impossibleCoercion(from: source, to: type, "method \(method) returned \(what)")
	}

	// The failure of a coercion, with the reason in `hint`.
	mutating func impossibleCoercion(from source: TypeID, to type: TypeID, _ hint: String) -> Raise {
		let sourceName = types.name(of: source)
		let targetName = types.name(of: type)
		return raise(
			.impossibleCoercion,
			"Impossible coercion from '\(sourceName)' into '\(targetName)': \(hint)",
			fields: [
				FaultField("target-type", .type(targetName)),
				FaultField("from-type", .type(sourceName)),
				FaultField("hint", .string(hint)),
			]
		)
	}

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreCoercions() {
		registerRoutine(Runtime.coercionRoutineName, CoreCoercions.coerce)
	}
}

enum CoreCoercions {
	// See `Runtime.coercionRoutineName`.
	static func coerce(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 1 else {
			throw runtime.fail(.wrongArgumentCount, "\(Runtime.coercionRoutineName) needs a type")
		}
		let wanted = runtime.heap.decont(arguments[0])
		let type = runtime.heap.typeID(of: wanted)
		guard wanted.isObject, type != .null, runtime.heap.header(of: wanted.ref).isTypeObject else {
			throw runtime.fail(.invalidOperand, "\(Runtime.coercionRoutineName) needs a type object")
		}
		if runtime.namedArgumentCount(of: arguments) > 0 {
			// Only values can be turned into a type.
			let source = arguments.count > 1 ? runtime.heap.typeID(of: runtime.heap.decont(arguments[1])) : TypeID.any
			throw runtime.impossibleCoercion(from: source == .null ? .any : source, to: type, "named arguments passed")
		}
		if arguments.count == 2 {
			return try runtime.coerce(arguments[1], to: wanted)
		}
		// No value, or several: the list of them is what is turned.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let values = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: arguments.count - 1))
		var index = 1
		while index < arguments.count {
			runtime.listPush(values, arguments[index])
			index += 1
		}
		return try runtime.coerce(values, to: wanted)
	}
}
