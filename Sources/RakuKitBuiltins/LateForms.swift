// Small forms of the types of the core that the library gives late: the
// routine forms `rotate`, `pick`, `roll`, `pair`, `kv` and `pairs`, `.of`
// of a positional object, `.return`, `.return-rw` and `.Stringy` of any
// value, the constructors of `Nil` and `HyperWhatever`, the routine that
// looks a type or a routine up by its name at run time (`::("Int")`),
// `.clone` of a pair, what `Bool` answers as an enumeration (`.key`,
// `.value`, `.enums`, `Bool.pick`, `Bool.roll`, `Bool.new`), and the types
// `Macro`, `Operator` and `OperatorProperties`.

import RakuKitCore

extension ExceptionName {
	/// `X::Cannot::New`: `.new` of a type that has no instances to make.
	static let cannotNew = ExceptionName("X::Cannot::New")
	/// `X::NoSuchSymbol`: a name looked up at run time that names nothing.
	static let noSuchSymbol = ExceptionName("X::NoSuchSymbol")
	/// `X::Constructor::BadType`: `.new` of an enumeration.
	static let constructorBadType = ExceptionName("X::Constructor::BadType")
}

enum LateForms {
	/// The name of the routine `::( … )` is compiled to: one argument, the
	/// name, whose type object it gives.
	static let indirectLookupRoutineName = "INDIRECT-NAME-LOOKUP"

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		runtime.defineExceptionType(.cannotNew)
		runtime.defineExceptionType(.noSuchSymbol)
		runtime.registerRoutine("rotate", rotateRoutine)
		runtime.registerRoutine("pick", pickRoutine)
		runtime.registerRoutine("roll", rollRoutine)
		runtime.registerRoutine("pair", pairRoutine)
		runtime.registerRoutine(indirectLookupRoutineName, indirectLookup)
		for name in ["kv", "pairs"] {
			let method = runtime.symbols.intern(name)
			// The method of the same name of the one argument.
			runtime.registerRoutine(name) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try Support.expect(1, arguments, name, &runtime)
				return try runtime.callMethod(method, on: arguments[0])
			}
		}
		runtime.addMethod("of", to: .list, listOf)
		runtime.addMethod("return", to: .mu, muReturn)
		runtime.addMethod("return-rw", to: .mu, muReturn)
		runtime.addMethod("Stringy", to: .mu, muStringy)
		runtime.addMethod("Real", to: .any, anyReal)
		runtime.addMethod("DUMP", to: .mu, muDump)
		runtime.addMethod("WHY", to: .mu, muWhy)
		runtime.addMethod("new", to: .nilType, nilNew)
		if let hyper = runtime.findType(named: "HyperWhatever") {
			runtime.addMethod("new", to: hyper, cannotNew)
		}
		// The routines that change an array need the array; `elems` takes
		// the one value.
		for name in ["pop", "shift", "elems"] {
			runtime.declareSignature(of: name, RoutineSignature(.value, .named))
		}
		for name in ["push", "append", "unshift", "prepend", "splice"] {
			runtime.declareSignature(of: name, RoutineSignature(.value, .rest))
		}
		runtime.addMethod("clone", to: .pair, ObjectForms.pairClone)
		runtime.addMethod("key", to: .bool, boolKey)
		runtime.addMethod("value", to: .bool, boolValue)
		runtime.addMethod("enums", to: .bool, boolEnums)
		runtime.addMethod("pick", to: .bool) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try boolChoice(&runtime, arguments, "pick")
		}
		runtime.addMethod("roll", to: .bool) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try boolChoice(&runtime, arguments, "roll")
		}
		// `Macro` exists as a type a variable or a parameter can name;
		// there are no macros to make.
		if runtime.findType(named: macroName) == nil, let macro = try? runtime.defineType(name: macroName, parents: [.routine]) {
			runtime.addMethod("new", to: macro, cannotNew)
		}
		runtime.defineExceptionType(.constructorBadType)
		runtime.addMethod("new", to: .bool, boolNew)
	}

	static let macroName = "Macro"

	// `Operator`, the kind of routine an operator is, and the type of what
	// describes one exist as types a program can name. No routine is of
	// the first, and nothing makes the second.
	static func installOperatorTypes(into runtime: inout Runtime) {
		let name = "Operator"
		if runtime.findType(named: name) == nil, let type = try? runtime.defineType(name: name, parents: [.sub]) {
			runtime.addMethod("new", to: type, cannotNew)
		}
		runtime.declareStubType(name: "OperatorProperties", feature: "OperatorProperties")
	}

	// MARK: Routine forms

	// `rotate(@list, n = 1)`: what `.rotate` of the list gives. A `Seq`
	// bound to the list stays readable, as for any parameter `@`.
	static func rotateRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 || arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "rotate takes 1 or 2 arguments, but got \(arguments.count)")
		}
		try runtime.keepSeq(runtime.heap.decont(arguments[0]))
		var rest: [Value] = []
		if arguments.count == 2 {
			rest.append(arguments[1])
		}
		return try runtime.callMethod(runtime.symbols.intern("rotate"), on: runtime.heap.decont(arguments[0]), rest)
	}

	// `pick(n, …)`: what `.pick(n)` of the values gives.
	static func pickRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try delegated(&runtime, arguments, "pick")
	}

	// `roll(n, …)`: what `.roll(n)` of the values gives.
	static func rollRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try delegated(&runtime, arguments, "roll")
	}

	// A routine whose first argument is the argument of a method of the
	// values after it. The values follow the single-argument rule: one
	// that holds values, outside of a container, gives them; several are
	// a list of them.
	static func delegated(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		guard arguments.count > 0 else {
			throw runtime.fail(.wrongArgumentCount, "\(method) takes at least 1 argument, but got 0")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var values: Value
		if arguments.count == 2 && !arguments[1].isContainer && runtime.heap.isIterable(arguments[1]) {
			values = arguments[1]
		} else {
			var elements: [Value] = []
			var index = 1
			while index < arguments.count {
				elements.append(arguments[index])
				index += 1
			}
			values = runtime.heap.keep(runtime.makeList(elements))
		}
		return try runtime.callMethod(runtime.symbols.intern(method), on: values, [arguments[0]])
	}

	// `pair(key, value)`: the pair of the two.
	static func pairRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "pair", &runtime)
		return runtime.makePair(key: runtime.heap.decont(arguments[0]), value: runtime.heap.decont(arguments[1]))
	}

	// See `indirectLookupRoutineName`. The name is that of a type, or of a
	// constant or a key of an enumeration with the package that keeps it.
	// The second argument is the sigil of `&::(…)` and its like; of those
	// only a built-in routine can be found at run time.
	static func indirectLookup(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 || arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "\(indirectLookupRoutineName) takes 1 or 2 arguments, but got \(arguments.count)")
		}
		var name = try runtime.stringify(arguments[0])
		if name.hasPrefix("::") {
			name.removeFirst(2)
		}
		if arguments.count == 2 {
			let sigil = try runtime.stringify(arguments[1])
			guard sigil == "&" else {
				throw runtime.raise(.notYetImplemented, "A variable looked up by name at run time is not yet implemented. Sorry.")
			}
			if name.hasPrefix("&") {
				name.removeFirst()
			}
			guard let routine = runtime.routineValue(named: name) else {
				throw noSuchSymbol(&runtime, "&" + name)
			}
			return routine
		}
		if let type = runtime.findType(named: name) {
			return .object(runtime.types.typeObject(of: type))
		}
		if let value = packageMember(&runtime, name) {
			return value
		}
		// Nothing goes by the name: the answer is a failure, which
		// whoever asks may test before using it.
		throw runtime.asFailure(noSuchSymbol(&runtime, name))
	}

	// What a package keeps under a name written with it and without a
	// sigil (`E::key`, `M::constant`); nil for a name without a package and
	// for one the package does not have.
	private static func packageMember(_ runtime: inout Runtime, _ name: String) -> Value? {
		let parts = name.split(separator: ":", omittingEmptySubsequences: true)
		guard parts.count > 1, let last = parts.last else {
			return nil
		}
		let table = runtime.stash(ofPackage: parts.dropLast().joined(separator: "::"))
		let found = runtime.hashFind(table.ref, String(last))
		if found.isAbsent {
			return nil
		}
		return runtime.heap.decont(found)
	}

	static func noSuchSymbol(_ runtime: inout Runtime, _ name: String) -> Raise {
		runtime.raise(.noSuchSymbol, "No such symbol '\(name)'", fields: [FaultField("symbol", .string(name))])
	}

	// MARK: Methods

	// `.of` of a positional object: the type its elements are held to,
	// `Mu` when there is none.
	static func listOf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		// The type as declared, a narrowed one (`Rat:D`) included.
		if let declared = runtime.listElementType(invocant) {
			return declared
		}
		return .object(runtime.types.typeObject(of: .mu))
	}

	// `.return` and `.return-rw`: the invocant, as what the routine that
	// asks gives back when this is the last thing it does.
	static func muReturn(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.decont(arguments[0])
	}

	// `.Stringy` of a value without a method of its own: its `.Str`.
	static func muStringy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.heap.isJunction(invocant) {
			// Answered through each value of the junction.
			throw runtime.junctionRefused(invocant)
		}
		return try runtime.callMethod(runtime.symbols.intern("Str"), on: invocant)
	}

	// `Any.Real`: the real number a type object stands for. It is asked
	// for its number first; the number then answers with its own method. An
	// object that is no `Cool` has no real value, not even one with a
	// `Numeric` of its own: `$object < 1` is an error for it.
	static func anyReal(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "Real", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.heap.isJunction(invocant) {
			// Answered through each value of the junction.
			throw runtime.junctionRefused(invocant)
		}
		if runtime.heap.isDefined(invocant) {
			let name = runtime.typeName(of: invocant)
			throw runtime.raise(
				.multiNoMatch,
				"Cannot resolve caller Real(\(name):D: ); none of these signatures matches:\n    (Mu:U \\v:: *%_)"
			)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = runtime.heap.keep(runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern("Numeric"), on: invocant)))
		// Only a number has a method of its own to go on with: anything
		// else would come back here.
		guard runtime.types.isSubtype(runtime.heap.typeID(of: number), of: .cool), !Support.isTypeObject(runtime, number) else {
			return number
		}
		return try runtime.callMethod(runtime.symbols.intern("Real"), on: number)
	}

	// `Mu.DUMP`: a text that shows the value to somebody who debugs: the
	// name of a type object, and what `.raku` gives for an instance.
	static func muDump(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(runtime.typeName(of: invocant))
		}
		return try runtime.callMethod(runtime.symbols.intern("raku"), on: invocant)
	}

	// `Mu.WHY`: the documentation written at the declaration. Nothing
	// keeps any yet, so every value answers that it has none.
	static func muWhy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "WHY", &runtime)
		return .object(runtime.core.anyObject)
	}

	// MARK: Bool as an enumeration

	// `.key` of `True` and `False`: the name of the value. The type
	// object has no key.
	static func boolKey(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard invocant.isBool else {
			throw Rationals.noAttributes(&runtime, invocant)
		}
		return runtime.heap.makeStr(invocant.boolValue ? "True" : "False")
	}

	// `.value` of `True` and `False`: the number of the value, 1 or 0.
	static func boolValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard invocant.isBool else {
			throw Rationals.noAttributes(&runtime, invocant)
		}
		return .int(invocant.boolValue ? 1 : 0)
	}

	// `.enums`: the names of the values with their numbers, as a `Map`.
	static func boolEnums(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let map = runtime.heap.keep(runtime.makeHash(type: .map))
		runtime.hashBind(map.ref, key: "False", .int(0))
		runtime.hashBind(map.ref, key: "True", .int(1))
		return map
	}

	// `Bool.pick` and `Bool.roll`, with or without a count: what the
	// method of the same name gives for the list of the two values. Only
	// the type object picks; `True` and `False` match no candidate.
	static func boolChoice(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if invocant.isBool {
			var shown: [String] = []
			var index = 1
			while index < arguments.count {
				let content = runtime.heap.decont(arguments[index])
				shown.append("\(runtime.typeName(of: content)):\(runtime.heap.isDefined(content) ? "D" : "U")")
				index += 1
			}
			throw runtime.raise(
				.multiNoMatch,
				"Cannot resolve caller \(method)(Bool:D: \(shown.joined(separator: ", "))); none of these signatures matches:\n"
					+ "    (Bool:U $:: *%_)\n    (Bool:U $:: $n, *%_)")
		}
		guard arguments.count <= 2 else {
			throw runtime.fail(.wrongArgumentCount, "Too many positionals passed; expected 1 or 2 arguments but got \(arguments.count)")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let values = runtime.heap.keep(runtime.makeList([.bool(false), .bool(true)]))
		var rest: [Value] = []
		if arguments.count == 2 {
			rest.append(arguments[1])
		}
		return try runtime.callMethod(runtime.symbols.intern(method), on: values, rest)
	}

	// `.new` of `Bool`, `True` or `False`: an enumeration has no further
	// values to make. The message is wrapped as the language wraps it.
	static func boolNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.raise(
			.constructorBadType,
			"Enum 'Bool' is insufficiently type-like to be instantiated. Did you\nmean 'class'?",
			fields: [FaultField("type", .type("Bool"))]
		)
	}

	// `Nil.new`: `Nil` itself.
	static func nilNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.nilValue
	}

	// `.new` of a type that has one value only, the one the language
	// writes for it.
	static func cannotNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let name = runtime.typeName(of: invocant)
		// The exception is made now: it gives the type back, which need
		// not be one that can be found by its name.
		let type = Value.object(runtime.types.typeObject(of: runtime.heap.typeID(of: invocant)))
		let exception = runtime.makeException(
			.cannotNew, message: "Cannot make a \(name) object using .new", fields: [(name: "class", value: type)])
		throw runtime.raise(exception: exception)
	}

	// Code comes out of the text of a program, never out of `.new`: the
	// type `Code` and every type below it, classes of the program
	// included, refuse the call. Installed after everything else, so that
	// the native functions registered before keep their numbers.
	static func installRefusedConstructors(into runtime: inout Runtime) {
		runtime.addMethod("new", to: .code, cannotNew)
	}

	// `.^pun` is a method of the metaobject of a role alone: of the role
	// as declared, and of the role with its arguments given (`R[3].^pun`).
	static func installPun(into runtime: inout Runtime) {
		for kind in ["ParametricRoleGroupHOW", "CurriedRoleHOW"] {
			if let how = runtime.findType(named: "Perl6::Metamodel::" + kind) {
				runtime.addMethod("pun", to: how, howPun)
			}
		}
	}

	// `R.^pun`: the class that stands in for a role where the role is used
	// as a class (`R.new`), with the role composed into it. This call may be
	// the first use of the class, so the body of the role may run here. A
	// built-in role is a type of its own and stands for itself.
	static func howPun(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "pun", &runtime)
		let object = runtime.heap.decont(arguments[1])
		let role = runtime.heap.typeID(of: object)
		guard role != .null, runtime.types.isRole(role) else {
			return object
		}
		let pun = try runtime.punType(of: role)
		let typeObject = Value.object(runtime.types.typeObject(of: pun))
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let body = runtime.heap.keep(try runtime.beginComposition(of: role, into: pun))
		if !body.isAbsent {
			// The arguments of the role are kept alive by the role.
			var passed = [typeObject]
			passed.append(contentsOf: runtime.roleArguments(of: role))
			let named = runtime.namedRoleArguments(of: role)
			_ = try runtime.call(body, passed, named: named)
			runtime.composeClass(pun)
		}
		return typeObject
	}
}
