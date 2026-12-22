// Small forms of the types of the core that the library gives late: the
// routine forms `rotate`, `pick`, `roll`, `pair`, `kv` and `pairs`, `.of`
// of a positional object, `.return`, `.return-rw` and `.Stringy` of any
// value, `.is-prime`, the constructors of `Nil` and `HyperWhatever`, the
// routine that looks a type up by its name at run time (`::("Int")`),
// `.clone` of a pair, what `Bool` answers as an enumeration (`.key`,
// `.value`, `.enums`, `Bool.pick`, `Bool.roll`, `Bool.new`), and the type
// `Macro`.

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
		runtime.addMethod("is-prime", to: .cool, coolIsPrime)
		runtime.registerRoutine("is-prime", coolIsPrime)
		runtime.addMethod("new", to: .nilType, nilNew)
		if let hyper = runtime.findType(named: "HyperWhatever") {
			runtime.addMethod("new", to: hyper, cannotNew)
		}
		// The routines that change an array need the array; `elems` takes
		// the one value.
		for name in ["pop", "shift", "elems"] {
			runtime.declareSignature(of: name, RoutineSignature("($, *%)", required: 1, most: 1))
		}
		for name in ["push", "append", "unshift", "prepend", "splice"] {
			runtime.declareSignature(of: name, RoutineSignature("($, |)", required: 1, most: nil))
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

	// See `indirectLookupRoutineName`. A name that is no type is an error.
	static func indirectLookup(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, indirectLookupRoutineName, &runtime)
		var name = try runtime.stringify(arguments[0])
		if name.hasPrefix("::") {
			name.removeFirst(2)
		}
		guard let type = runtime.findType(named: name) else {
			throw runtime.raise(
				.noSuchSymbol,
				"No such symbol '\(name)'",
				fields: [FaultField("symbol", .string(name))]
			)
		}
		return .object(runtime.types.typeObject(of: type))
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

	// `.is-prime` and `is-prime(…)`: whether the number is a prime. A
	// value that is not a whole number is not one; text is read as a
	// number first.
	static func coolIsPrime(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "is-prime", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = runtime.heap.keep(try runtime.numify(runtime.heap.decont(arguments[0])))
		var whole = number
		if number.isNum {
			guard number.numValue.isFinite, number.numValue == number.numValue.rounded(),
				abs(number.numValue) < 9.2e18
			else {
				return .bool(false)
			}
			whole = .int(Int64(number.numValue))
		} else if runtime.heap.isRational(number) {
			let parts = runtime.rationalParts(of: number)
			guard parts.denominator == .int(1) else {
				return .bool(false)
			}
			whole = parts.numerator
		}
		let plain = runtime.heap.plainInt(whole)
		guard plain.isInt else {
			if runtime.heap.isBigInt(plain) && runtime.intSign(plain) < 0 {
				return .bool(false)
			}
			throw runtime.raise(.notYetImplemented, "is-prime of an integer this wide not yet implemented. Sorry.")
		}
		return .bool(isPrime(plain.intValue))
	}

	// Whether a native integer is a prime: Miller-Rabin with the bases
	// that decide it for every 64-bit number.
	static func isPrime(_ value: Int64) -> Bool {
		if value < 2 {
			return false
		}
		let n = UInt64(value)
		for small: UInt64 in [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37] {
			if n % small == 0 {
				return n == small
			}
		}
		var odd = n - 1
		var shifts = 0
		while odd % 2 == 0 {
			odd /= 2
			shifts += 1
		}
		func multiply(_ a: UInt64, _ b: UInt64) -> UInt64 {
			let product = a.multipliedFullWidth(by: b)
			return n.dividingFullWidth((product.high, product.low)).remainder
		}
		func power(_ base: UInt64, _ exponent: UInt64) -> UInt64 {
			var result: UInt64 = 1
			var base = base % n
			var exponent = exponent
			while exponent > 0 {
				if exponent & 1 == 1 {
					result = multiply(result, base)
				}
				base = multiply(base, base)
				exponent >>= 1
			}
			return result
		}
		witnesses: for base: UInt64 in [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37] {
			var x = power(base, odd)
			if x == 1 || x == n - 1 {
				continue
			}
			var round = 1
			while round < shifts {
				x = multiply(x, x)
				if x == n - 1 {
					continue witnesses
				}
				round += 1
			}
			return false
		}
		return true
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
		let name = runtime.typeName(of: runtime.heap.decont(arguments[0]))
		throw runtime.raise(
			.cannotNew,
			"Cannot make a \(name) object using .new",
			fields: [FaultField("class", .type(name))]
		)
	}
}
