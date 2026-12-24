// The circular and the hyperbolic functions, their inverses and `atan2`,
// each as a routine and as a method. What they compute is in
// `TrigonometricMath`; how they read their argument in `NumberFunctions`.

import Darwin
import RakuKitCore

enum Trigonometry {
	static func install(into runtime: inout Runtime) {
		for function in TrigonometricFunction.allCases {
			NumberFunctions.install(description(of: function), into: &runtime)
		}
		runtime.registerRoutine("atan2", angleRoutine)
		NumberFunctions.declareSignature(of: "atan2", most: 2, &runtime)
		NumberFunctions.addMethod("atan2", to: &runtime, angleMethod)
	}

	// MARK: Functions of one number

	static func description(of function: TrigonometricFunction) -> NumberFunction {
		// The functions differ in how their failures list the candidates
		// for a `Num`.
		let native: String
		switch function {
		case .cosec, .acosec:
			native = "(Num:D $x)"
		case .atanh, .acotanh:
			native = "(num $x)"
		default:
			native = "(num $x --> num)"
		}
		let ofNum: [String]
		switch function {
		case .cosec, .cotan, .acosec, .acotan:
			ofNum = []
		case .atanh:
			ofNum = ["(1e0: *%_)", "(Num:D $:: *%_)"]
		default:
			ofNum = ["(Num:D $:: *%_)"]
		}
		return NumberFunction(
			name: function.rawValue,
			candidates: ["(Numeric \\x)", "(Cool \\x)", native],
			worker: function.rawValue,
			workerCandidates: { $0 == .num ? ofNum : [] },
			countsByCandidates: true,
			body: { (runtime: inout Runtime, number: Value, _: Arguments) throws(Raise) -> Value in
				try value(&runtime, of: function, number)
			}
		)
	}

	// The function of a number of any kind. A real number is computed with
	// as a `Num`, without the scaling the logarithms have: one too large
	// for it is an infinity.
	static func value(_ runtime: inout Runtime, of function: TrigonometricFunction, _ number: Value) throws(Raise) -> Value {
		if runtime.heap.isComplex(number) {
			return runtime.makeComplex(function.complex(runtime.heap.complexParts(of: number)))
		}
		let x = Ordering.double(&runtime, number)
		if x == 0 && function.dividesByArgument {
			throw Support.divisionByZero(&runtime, dividend: "1", numerator: .num(1), "using /")
		}
		return .num(function.real(x))
	}

	// MARK: atan2

	// `atan2(y, x = 1)`: the angle of the point (x, y) from the positive x
	// axis, in radians, as a `Num`. Whatever has a number is taken, and a
	// type object, that of a number too, counts as zero with a warning.
	static func angleRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if runtime.namedArgumentCount(of: arguments) == 0, let angle = plainAngle(&runtime, arguments) {
			return angle
		}
		return try angleRoutineOfAnything(&runtime, arguments)
	}

	// Apart from the above, like the slow way of the method below: what it
	// needs makes a frame that every call would pay for.
	@inline(never)
	private static func angleRoutineOfAnything(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expectOne(upTo: 2, arguments, &runtime)
		var fits = runtime.namedArgumentCount(of: arguments) == 0
		var index = 0
		while index < arguments.count {
			let given = runtime.heap.decont(arguments[index])
			if runtime.heap.isJunction(given) {
				throw runtime.junctionRefused(given)
			}
			if !runtime.types.isSubtype(runtime.heap.typeID(of: given), of: .any) {
				fits = false
			}
			index += 1
		}
		if !fits {
			throw Support.noRoutineMatch(
				&runtime, "atan2", arguments,
				candidates: ["(Real:D $a, Real:D $b = 1e0)", "(\\a, \\b = 1e0)", "(Num:D $a, Num:D $b = 1e0)"])
		}
		return try angle(&runtime, arguments)
	}

	// `y.atan2(x = 1)`. A real number needs a number, or a value of a
	// `Cool` type, as the other coordinate, and an instance on both sides;
	// any other invocant is read as the routine reads its arguments.
	static func angleMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let angle = plainAngle(&runtime, arguments) {
			return angle
		}
		return try angleMethodOfAnything(&runtime, arguments)
	}

	@inline(never)
	private static func angleMethodOfAnything(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let type = runtime.heap.typeID(of: invocant)
		switch NumberFunctions.kind(&runtime, of: type) {
		case .integer, .rational, .num, .real:
			break
		case .complex, .numeric, .other:
			try Support.expectOne(upTo: 2, arguments, &runtime)
			if arguments.count == 2 {
				try refuseMu(&runtime, runtime.heap.decont(arguments[1]))
			}
			return try angle(&runtime, arguments)
		}
		if arguments.count > 2 {
			throw Support.noMatch(&runtime, "atan2", arguments, signatures: angleForms(&runtime, type))
		}
		var x = 1.0
		if arguments.count == 2 {
			let given = try NumberFunctions.secondNumber(&runtime, arguments, "atan2") { (runtime: inout Runtime) -> [String] in
				angleForms(&runtime, type)
			}
			let real = try runtime.numify(given)
			x = Ordering.double(&runtime, real)
		}
		if !runtime.heap.isInstance(invocant) {
			throw NumberFunctions.uninitialized(&runtime, invocant)
		}
		let y = try NumberFunctions.realNumber(&runtime, invocant)
		return .num(Darwin.atan2(y, x))
	}

	// Refuses what is no `Any` as the other coordinate of a value that is
	// no number itself: the parameter takes anything else and asks for its
	// number. A junction is left to the number it is asked for, which has
	// the call made for each of its values.
	private static func refuseMu(_ runtime: inout Runtime, _ value: Value) throws(Raise) {
		if runtime.heap.isJunction(value) || runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .any) {
			return
		}
		let shown = "\(runtime.typeName(of: value)) (\(runtime.writtenForm(of: value)))"
		throw Support.bindingFailure(&runtime, parameter: "$y", expected: "Any", got: shown)
	}

	// The angle for one or two arguments that are small integers, `Num`s or
	// fractions, about which nothing has to be asked; nil for any others.
	static func plainAngle(_ runtime: inout Runtime, _ arguments: Arguments) -> Value? {
		guard arguments.count == 1 || arguments.count == 2 else {
			return nil
		}
		let y = runtime.heap.decont(arguments[0])
		guard y.isInt || y.isNum || runtime.heap.isRational(y) else {
			return nil
		}
		var x = Value.num(1)
		if arguments.count == 2 {
			x = runtime.heap.decont(arguments[1])
			guard x.isInt || x.isNum || runtime.heap.isRational(x) else {
				return nil
			}
		}
		return .num(Darwin.atan2(Ordering.double(&runtime, y), Ordering.double(&runtime, x)))
	}

	// The angle for one or two arguments that are read as numbers.
	static func angle(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let y = try NumberFunctions.realNumber(&runtime, runtime.heap.decont(arguments[0]))
		var x = 1.0
		if arguments.count == 2 {
			x = try NumberFunctions.realNumber(&runtime, runtime.heap.decont(arguments[1]))
		}
		return .num(Darwin.atan2(y, x))
	}

	// The forms of the method for a type of real numbers.
	static func angleForms(_ runtime: inout Runtime, _ type: TypeID) -> [String] {
		let families: [(type: TypeID, name: String)] = [
			(.int, "Int"), (.num, "Num"), (.rat, "Rat"), (.fatRat, "FatRat"),
		]
		var family = "Real"
		for entry in families where runtime.types.isSubtype(type, of: entry.type) {
			family = entry.name
		}
		var forms = ["(\(family) $:: Real $x = 1e0, *%_)", "(\(family) $:: Cool $x = 1e0, *%_)"]
		if family == "Num" {
			forms.insert("(Num:D $:: Num:D $x = 1e0, *%_)", at: 0)
		}
		return forms
	}
}
