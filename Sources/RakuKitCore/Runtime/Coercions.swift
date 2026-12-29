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
		// The type table is asked first: the general question is one the
		// whole runtime structure is copied for.
		if types.isSubtype(source, of: type) || typeConforms(source, to: type) {
			return given
		}
		if !coercionRecords.isEmpty || types.isSubset(type) {
			if let made = try coerceThroughWrittenType(given, from: source, to: type) {
				return made
			}
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if let made = try convert(given, into: wanted, named: types.name(of: type), context: .null) {
			let answer = heap.keep(made.answer)
			return try checkCoerced(answer, from: source, to: type, by: made.method)
		}
		if let made = try instanceOfDerivedClass(given, from: source, of: type, wanted) {
			return made
		}
		throw impossibleCoercion(from: source, to: type, "no acceptable coercion method found")
	}

	// What a class derived from a built-in type makes of a value no step
	// of the conversion took: nil for every other class and for a type
	// object. `given` and `wanted`, the type object of the class, are in
	// rooted memory; the result is not rooted.
	@inline(never)
	mutating func instanceOfDerivedClass(_ given: Value, from source: TypeID, of type: TypeID, _ wanted: Value) throws(Raise) -> Value? {
		guard types.isClass(type), !(given.isObject && heap.header(of: given.ref).isTypeObject) else {
			return nil
		}
		let form = instanceForm(of: type)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if form.kind != .slots, types.isSubtype(source, of: form.base) {
			// A class derived from a built-in type takes a value of that
			// type: the same text or number as an object of the class,
			// and for a list or a hash a copy with its own elements.
			heap.protect(given)
			var held = given
			if form.kind == .list || form.kind == .hash {
				held = heap.keep(try callMethod(symbols.intern("clone"), on: given))
			}
			return try makeInstance(of: type, holding: held)
		}
		if form.kind == .int || form.kind == .num || form.kind == .list || form.kind == .hash {
			// A class derived from a number takes what the constructor
			// of that number makes one of: a text, another number. One
			// derived from a list or a hash takes the elements of
			// anything its constructor makes a list or a hash of.
			return try callMethod(symbols.intern("new"), on: wanted, [given])
		}
		if form.kind == .str {
			// A string is made of a string alone.
			throw raise(.adHoc, "This type cannot unbox to a native string: P6opaque, \(types.name(of: source))")
		}
		return nil
	}

	// A type called like a routine whose name stands for a subset or for
	// a type that narrows or coerces (`Small("5")`, `Int(Str)("8")`): the
	// value goes the way a place typed with that type takes it, and a
	// subset takes what its base type makes of anything. Nil for every
	// other type. `given` is in rooted memory; the result is not rooted.
	@inline(never)
	mutating func coerceThroughWrittenType(_ given: Value, from source: TypeID, to type: TypeID) throws(Raise) -> Value? {
		var written = type
		if types.isSubset(type) {
			written = coercionType(target: type, definedness: .any, source: .any)
		} else if let record = coercionRecords[type.raw] {
			if record.source == .null {
				// A type that only narrows (`Int:D("8")`) is called like
				// its target, and asks the same of what comes out.
				written = coercionType(target: record.target, definedness: record.definedness, source: .any)
			}
		} else {
			return nil
		}
		let made = try coerced(given, through: written)
		if made.isAbsent {
			// Neither of the type the coercion ends in nor of the one it
			// starts from.
			let shown = types.name(of: source)
			throw impossibleCoercion(from: source, to: coercionTarget(of: written), "value is of unacceptable type \(shown)")
		}
		return made
	}

	// The steps that turn a value into an instance of a class, the same
	// wherever a value is coerced: the method of the value named like the
	// class, then the method `COERCE` of the class, then its `new`. A step
	// is taken when its method exists and takes the call, and what it
	// answers is final: no later step is asked, whatever the answer is.
	//
	// While `new` runs, `$*COERCION-TYPE` stands for the type of the
	// coercion: `context`, or, for the null type, the coercion of
	// anything into the class.
	//
	// - Parameters:
	//   - subject: The value, outside of a container; in rooted memory.
	//   - wanted: The type object of the class; in rooted memory.
	//   - targetName: The name the method of the value has.
	// - Returns: What the step answered, unchecked and not rooted, and
	//   the name of its method; nil when no step takes the value.
	@inline(never)
	mutating func convert(
		_ subject: Value, into wanted: Value, named targetName: String, context: TypeID
	) throws(Raise) -> (answer: Value, method: String)? {
		let own = symbols.intern(targetName)
		if methodTakes(own, on: subject, .absent) {
			return (answer: try callMethod(own, on: subject), method: targetName)
		}
		let general = symbols.intern("COERCE")
		if methodTakes(general, on: wanted, subject) {
			return (answer: try callMethod(general, on: wanted, [subject]), method: "COERCE")
		}
		// Last, a constructor the class has written itself, with the
		// value as its one argument. The constructor every class has
		// takes no value and is not asked, and neither is a written one
		// that does not take the one value.
		guard hasConstructor(of: wanted, taking: subject) else {
			return nil
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var shown = context
		if shown == .null {
			shown = coercionType(target: heap.typeID(of: wanted), definedness: .any, source: .any)
		}
		// The variable is one of the package every dynamic lookup ends
		// in; what it held comes back when the constructor is done, also
		// when it throws, so that a coercion inside a constructor leaves
		// the outer one its type.
		let holder = globalVariable("$COERCION-TYPE")
		let before = heap.keep(heap.decont(holder))
		try assign(.object(types.typeObject(of: shown)), to: holder)
		let answer: Value
		do {
			answer = heap.keep(try callMethod(symbols.intern("new"), on: wanted, [subject]))
		} catch {
			// The failure is kept by the runtime; storing into a variable
			// that takes anything raises nothing over it.
			try? assign(before, to: holder)
			throw Raise()
		}
		try assign(before, to: holder)
		return (answer: answer, method: "new")
	}

	// Tells whether the method a value answers a name with takes a call
	// with the value alone, or with the value and one argument: by the
	// rule a `multi` candidate is chosen with, so the conditions of
	// constrained parameters are left to the call. A method written in
	// Swift checks its arguments itself and counts as taking the call.
	// `argument` is absent for a call without one; both values are in
	// rooted memory.
	@inline(never)
	mutating func methodTakes(_ name: Symbol, on invocant: Value, _ argument: Value) -> Bool {
		let entry = findMethod(name, on: invocant)
		switch entry.kind {
		case .absent:
			return false
		case .native:
			return true
		case .code:
			return codeTakes(entry.code, invocant, argument, countingBuiltIn: true)
		}
	}

	// The same for the code of a method that was found already. Among
	// `multi` candidates the method of a built-in type stands as the one
	// of last resort; `countingBuiltIn` says whether it counts.
	mutating func codeTakes(_ code: ObjRef, _ invocant: Value, _ argument: Value, countingBuiltIn: Bool) -> Bool {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// The two stand side by side in the scope, as the arguments of a
		// call do in its window.
		let first = heap.protect(heap.decont(invocant))
		if !argument.isAbsent {
			heap.protect(argument)
		}
		let call = CallArguments(
			positional: UnsafePointer(heap.scopedRootPointer(first)),
			positionalCount: argument.isAbsent ? 1 : 2,
			names: nil,
			named: nil,
			namedCount: 0
		)
		let method = Value.object(code)
		guard heap.isDispatcher(method) else {
			return accepts(code, call)
		}
		let lastResort = countingBuiltIn ? -1 : fallbackIndex(of: code)
		for (index, candidate) in candidates(of: method).enumerated() where candidate.isObject && index != lastResort {
			if accepts(candidate.ref, call) {
				return true
			}
		}
		return false
	}

	// Tells whether a type has a method `new` other than the one every
	// class starts with, and whether that method takes the type object and
	// the one value. A constructor written in Swift checks its arguments
	// itself and is not counted. Both values are in rooted memory.
	@inline(never)
	mutating func hasConstructor(of wanted: Value, taking given: Value) -> Bool {
		let name = symbols.intern("new")
		let entry = findMethod(name, on: wanted)
		guard entry.kind == .code else {
			return false
		}
		let general = types.findMethod(name, in: .mu)
		if general.kind == .code && general.code == entry.code {
			return false
		}
		return codeTakes(entry.code, wanted, given, countingBuiltIn: false)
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

extension Runtime {
	/// The name of the routine that checks what is assigned to a variable
	/// written with `&`: two arguments, the value and the name of the
	/// variable. An instance of a class of the program that does not do
	/// `Callable` is refused with `X::TypeCheck::Assignment`; the value
	/// comes back otherwise. No program can write the name.
	public static let callableCheckRoutineName = "callable check"

	// The failure of that check. `stored` is kept alive by the caller.
	@inline(never)
	mutating func callableAssignmentFailure(_ stored: Value, to name: String, _ callable: TypeID) -> Raise {
		let shown = describeAsWritten(stored, expected: callable)
		let message = "Type check failed in assignment to \(name); expected Callable but got \(shown)"
		guard types.classInfo(defineExceptionType(.typeCheckAssignment)) != nil else {
			return fail(.typeCheckFailed, message)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(stored)
		let symbol = heap.keep(heap.makeStr(name))
		let made = heap.keep(
			makeException(
				.typeCheckAssignment,
				message: message,
				fields: [
					(name: "got", value: stored),
					(name: "expected", value: .object(types.typeObject(of: callable))),
					(name: "symbol", value: symbol),
				]
			))
		return raise(exception: made)
	}
}

enum CoreCoercions {
	// See `Runtime.callableCheckRoutineName`.
	static func callableCheck(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.callableCheckRoutineName, &runtime)
		let value = runtime.heap.decont(arguments[0])
		guard CoreOperators.asksForReal(runtime, value), let callable = runtime.findType(named: "Callable"),
			!runtime.typeConforms(runtime.heap.typeID(of: value), to: callable)
		else {
			return arguments[0]
		}
		let name = try runtime.stringify(arguments[1])
		throw runtime.callableAssignmentFailure(value, to: name, callable)
	}

	// See `Runtime.coercionRoutineName`.
	static func coerce(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 1 else {
			throw runtime.fail(.wrongArgumentCount, "\(Runtime.coercionRoutineName) needs a type")
		}
		var wanted = runtime.heap.decont(arguments[0])
		var type = runtime.heap.typeID(of: wanted)
		guard wanted.isObject, type != .null, runtime.heap.header(of: wanted.ref).isTypeObject else {
			throw runtime.fail(.invalidOperand, "\(Runtime.coercionRoutineName) needs a type object")
		}
		if runtime.types.isRole(type), runtime.types.roleInfo(type) != nil {
			// A role called like a routine is the class that stands in
			// for it, which the calling code has composed. Type objects
			// are kept alive by their types.
			type = try runtime.punType(of: type)
			wanted = .object(runtime.types.typeObject(of: type))
		}
		// The type is at hand: the lookup goes to the type table, whose
		// cache answers for a type without the method as well.
		if runtime.types.findMethod(runtime.classSupport.callMe, in: type).isPresent {
			// A type that can be called is called, with the arguments
			// as they are written: nothing is turned into anything.
			return try callType(&runtime, wanted, arguments)
		}
		if runtime.namedArgumentCount(of: arguments) > 0 {
			if arguments.count == 1 {
				// Nothing to turn at all: the call is one of a method the
				// type does not have.
				let typeName = runtime.types.name(of: type)
				throw runtime.raise(
					.methodNotFound,
					"No such method 'CALL-ME' for invocant of type '\(typeName)'",
					fields: [
						FaultField("method", .string("CALL-ME")),
						FaultField("typename", .string(typeName)),
						FaultField("private", .boolean(false)),
					]
				)
			}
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

	// The call of the method `CALL-ME` of a type object with the
	// arguments of a call of the type's name, those passed by name
	// included. The arguments lie in the registers of the caller.
	@inline(never)
	static func callType(_ runtime: inout Runtime, _ type: Value, _ arguments: Arguments) throws(Raise) -> Value {
		var positional: [Value] = []
		var index = 1
		while index < arguments.count {
			positional.append(arguments[index])
			index += 1
		}
		var named: [(name: String, value: Value)] = []
		let count = runtime.namedArgumentCount(of: arguments)
		index = 0
		while index < count {
			named.append((name: runtime.namedArgumentName(at: index, of: arguments), value: runtime.namedArgumentValue(at: index, of: arguments)))
			index += 1
		}
		return try runtime.callMethod(runtime.classSupport.callMe, on: type, positional, named: named)
	}
}
