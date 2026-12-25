// The rounding functions `floor`, `ceiling`, `round` and `truncate`, and
// `sqrt`, `exp` and `sign`, each as a routine and as a method of `Cool`;
// `Int.new` and `Num.new`; the divisibility operator `%%`.

import Darwin
import RakuKitCore

enum NumericFunctions {
	static func install(into runtime: inout Runtime) {
		let functions: [(String, NativeFunction)] = [
			("floor", floor), ("ceiling", ceiling), ("round", round), ("truncate", truncate),
			("sign", sign),
		]
		for (name, function) in functions {
			runtime.registerRoutine(name, function)
			runtime.addMethod(name, to: .cool, function)
		}
		installRootAndPower(into: &runtime)
		for type in [TypeID.int, .num, .rat, .fatRat] {
			runtime.addMethod("isNaN", to: type, isNaN)
		}
		runtime.addMethod("new", to: .int, intNew)
		runtime.addMethod("new", to: .num, numNew)
		runtime.registerRoutine("infix:<%%>", infixDivisible)
	}

	// `sqrt` and `exp`. The routine `exp` takes numbers only, where the
	// method takes anything with a numeric value.
	static func installRootAndPower(into runtime: inout Runtime) {
		let ofNum = "(Num:D $:: *%_)"
		let ofReal = "(Real:D $:: *%_)"
		let ofComplex = "(Complex:D $:: *%_)"
		let ofCool = "(Cool:D $:: *%_)"
		NumberFunctions.install(
			NumberFunction(
				name: "sqrt",
				candidates: ["(Numeric \\x)", "(Cool \\x)", "(num $a)"],
				worker: "sqrt",
				workerCandidates: { (kind: NumberKind) -> [String] in
					switch kind {
					case .integer:
						return [ofCool, "(Int:D $:: *%_ --> Num:D)", ofReal]
					case .rational:
						return [ofCool, ofReal]
					case .num:
						return [ofCool, ofNum, ofReal]
					case .complex:
						return [ofCool, ofComplex]
					case .real:
						return [ofReal]
					case .numeric:
						return []
					case .other:
						return [ofCool]
					}
				},
				body: squareRoot
			),
			into: &runtime)
		let withBase = "(Numeric:D $:: $base, *%_)"
		NumberFunctions.install(
			NumberFunction(
				name: "exp",
				domain: .numeric,
				most: 2,
				candidates: ["(Numeric $x)", "(Numeric $x, Numeric $base)"],
				worker: "exp",
				workerCandidates: { (kind: NumberKind) -> [String] in
					switch kind {
					case .integer, .rational, .real:
						return [ofReal, withBase]
					case .num:
						return [ofNum, ofReal, withBase]
					case .complex:
						return [ofComplex, withBase]
					case .numeric:
						return [withBase]
					case .other:
						return [ofCool, "(Cool:D $:: $base, *%_)"]
					}
				},
				countsByCandidates: true,
				body: exponential
			),
			into: &runtime)
	}

	// `Int.new` and `Num.new`: zero, or the number given, of the type. A
	// class derived from `Int` gives an object of its own.
	static func intNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// A class that has an `Int` among its parents behind one of
		// another form (`is Str is Int`) is no integer.
		if let made = try runtime.constructInOwnForm(arguments, insteadOf: .int) {
			return made
		}
		if arguments.count > 2 {
			throw Support.noMatch(&runtime, "new", arguments, signatures: ["(Int $:: Any:U $type, *%_)", "(Int $:: Any:D $value, *%_)"])
		}
		let invocant = runtime.heap.decont(arguments[0])
		let type = runtime.heap.typeID(of: invocant)
		if type != .int && runtime.typeName(of: invocant) == "UInt" {
			throw runtime.raise(.adHoc, "You cannot create an instance of this type (UInt)")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var whole = Value.int(0)
		if arguments.count > 1 {
			let value = runtime.heap.decont(arguments[1])
			if Support.isTypeObject(runtime, value) {
				throw runtime.raise(.adHoc, "Cannot create an Int from a '\(runtime.typeName(of: value))' type object")
			}
			let number = runtime.heap.keep(try NumberConversions.integerOperand(&runtime, value))
			whole = runtime.heap.keep(try NumberConversions.truncatedInteger(&runtime, number))
		}
		return runtime.makeInt(whole, ofType: type)
	}

	// `Num.new(VALUE)`: what the value's own method `Num` makes of it; a
	// value without one is refused.
	static func numNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let made = try runtime.constructInOwnForm(arguments, insteadOf: .num) {
			return made
		}
		if arguments.count < 2 {
			return try Support.asInstance(&runtime, .num(0), of: arguments[0])
		}
		let value = runtime.heap.decont(arguments[1])
		if value.isNum {
			return try Support.asInstance(&runtime, value, of: arguments[0])
		}
		if Support.isTypeObject(runtime, value), runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .num) {
			throw runtime.raise(.adHoc, "Cannot unbox a type object (\(runtime.typeName(of: value))) to a num.")
		}
		let answer = runtime.plainNum(runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern("Num"), on: value)))
		if runtime.isFailure(answer) {
			return answer
		}
		if answer.isNum {
			return try Support.asInstance(&runtime, answer, of: arguments[0])
		}
		return try Support.asInstance(&runtime, .num(Ordering.double(&runtime, try runtime.numify(answer))), of: arguments[0])
	}

	// MARK: Operands

	// True for the type object of a type of numbers, which no function
	// computes with.
	static func isNumberTypeObject(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		guard Support.isTypeObject(runtime, value) else {
			return false
		}
		let type = runtime.heap.typeID(of: value)
		for number in [TypeID.int, .num, .rat, .fatRat, .complex] where runtime.types.isSubtype(type, of: number) {
			return true
		}
		return false
	}

	// The first argument of a function, which must be there and must not be
	// the type object of a number.
	static func argument(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String) throws(Raise) -> Value {
		if arguments.count == 0 {
			throw runtime.fail(.wrongArgumentCount, "\(name) takes 1 argument, but got 0")
		}
		let value = runtime.heap.decont(arguments[0])
		if isNumberTypeObject(runtime, value) {
			throw Support.typeObjectInvocant(&runtime, name, runtime.typeName(of: value), value)
		}
		return value
	}

	// The real number of the first argument. Any other type object counts
	// as 0, with a warning.
	static func operand(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String) throws(Raise) -> Value {
		let value = try argument(&runtime, arguments, name)
		if try countsAsZero(&runtime, value) {
			return .int(0)
		}
		return try runtime.numify(value)
	}

	// Whether a value is a type object that counts as 0, about which the
	// warning has been given then. A `Failure` carries the mark of a type
	// object and is none: its number is its reason, thrown. The type
	// `Failure` is refused.
	static func countsAsZero(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Bool {
		guard Support.isTypeObject(runtime, value), !runtime.isFailure(value) else {
			return false
		}
		try NumberFunctions.refuseFailureType(&runtime, value)
		try Support.warnUndefinedNumeric(&runtime, value)
		return true
	}

	// MARK: Rounding

	// An integer stays what it is; a rational and a finite `Num` become an
	// `Int`; an infinity and a NaN stay as they are; a `Complex` rounds
	// both its parts.
	static func rounded(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String, _ rule: FloatingPointRoundingRule) throws(Raise) -> Value {
		if arguments.count > 1 {
			try Support.expectOne(upTo: 1, arguments, &runtime)
		}
		let value = try argument(&runtime, arguments, name)
		// `True.floor` is `True`.
		if value.isBool {
			return value
		}
		if try countsAsZero(&runtime, value) {
			return .int(0)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = runtime.heap.keep(try runtime.numifyAny(value))
		if runtime.heap.isComplex(number) {
			switch rule {
			case .down:
				return ComplexNumbers.floor(&runtime, number)
			case .up:
				return ComplexNumbers.ceiling(&runtime, number)
			case .towardZero:
				return ComplexNumbers.truncate(&runtime, number)
			default:
				return try ComplexNumbers.round(&runtime, number, unit: nil)
			}
		}
		if runtime.heap.isInteger(number) {
			// An object of a class derived from `Int` is its own answer.
			let type = runtime.heap.typeID(of: number)
			if type != .int && runtime.types.isClass(type) {
				return number
			}
			return runtime.heap.plainInt(number)
		}
		if number.isNum || number.isNativeNum {
			let x = number.numValue
			if !x.isFinite {
				return .num(x)
			}
			var whole = x.rounded(rule)
			if rule == .toNearestOrAwayFromZero {
				// Half rounds up; adding 0.5 first would round twice.
				let down = x.rounded(.down)
				whole = x - down >= 0.5 ? down + 1 : down
			}
			return try NumberConversions.truncatedInteger(&runtime, .num(whole))
		}
		if runtime.heap.isRational(number) {
			let parts = runtime.rationalParts(of: number)
			if runtime.intIsZero(parts.denominator) {
				throw zeroDenominator(&runtime, parts.numerator, rule)
			}
			switch rule {
			case .down:
				return runtime.intFloorDivide(parts.numerator, parts.denominator)
			case .up:
				// -floor(-n / d)
				let negated = runtime.heap.keep(runtime.intNegate(parts.numerator))
				let quotient = runtime.heap.keep(runtime.intFloorDivide(negated, parts.denominator))
				return runtime.intNegate(quotient)
			case .towardZero:
				return try Rationals.truncated(&runtime, number)
			default:
				// floor((2n + d) / 2d): half rounds up.
				let twice = try runtime.heap.keep(runtime.intMultiply(parts.numerator, .int(2)))
				let shifted = runtime.heap.keep(runtime.intAdd(twice, parts.denominator))
				let divisor = try runtime.heap.keep(runtime.intMultiply(parts.denominator, .int(2)))
				return runtime.intFloorDivide(shifted, divisor)
			}
		}
		return number
	}

	// The failure of rounding a fraction with the denominator 0. It names
	// the method that does the work: `truncate` goes by `floor` or, below
	// zero, by `ceiling`.
	static func zeroDenominator(_ runtime: inout Runtime, _ numerator: Value, _ rule: FloatingPointRoundingRule) -> Raise {
		var method = "floor"
		if rule == .up || (rule == .towardZero && runtime.intSign(numerator) < 0) {
			method = "ceiling"
		} else if rule == .toNearestOrAwayFromZero {
			method = "round"
		}
		return runtime.asFailure(Support.divisionByZero(&runtime, dividend: nil, numerator: nil, "when calling .\(method) on Rational"))
	}

	static func floor(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try rounded(&runtime, arguments, "floor", .down)
	}

	static func ceiling(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1, isNativeNumVariable(runtime, arguments[0]) {
			// `ceiling` of a `num` variable is a `num`.
			return .num(runtime.heap.decont(arguments[0]).numValue.rounded(.up))
		}
		return try rounded(&runtime, arguments, "ceiling", .up)
	}

	// A variable declared `num`, as a routine gets it.
	static func isNativeNumVariable(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		guard value.isContainer, runtime.heap.typeID(of: value) == .scalar else {
			return false
		}
		let descriptor = runtime.heap.field(value.ref, ScalarLayout.descriptor)
		guard descriptor.isObject, runtime.heap.decont(value).isNum else {
			return false
		}
		return DescriptorFlags(rawValue: runtime.heap.aux(of: descriptor.ref)).contains(.nativeNum)
	}

	static func truncate(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try rounded(&runtime, arguments, "truncate", .towardZero)
	}

	// `round`: half rounds up, toward positive infinity (`-2.5` gives -2).
	static func round(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count > 1 {
			return try roundToScale(&runtime, arguments)
		}
		return try rounded(&runtime, arguments, "round", .toNearestOrAwayFromZero)
	}

	// `round(x, scale)` and `x.round(scale)`: the multiple of the scale
	// nearest to x, half way rounding up: the floor of `x / scale + 1/2`,
	// times the scale. The type is what the arithmetic gives (`round(17, 5)`
	// is the Int 15, `round(3.14159, 0.01)` the Rat 3.14).
	static func roundToScale(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "round", &runtime)
		guard let divide = runtime.findRoutine("infix:</>") else {
			throw runtime.raise(.internalError, "The routine infix:</> is missing")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let value = try argument(&runtime, arguments, "round")
		var number = Value.int(0)
		if !(try countsAsZero(&runtime, value)) {
			number = runtime.heap.keep(try runtime.numifyAny(value))
		}
		let unit = runtime.heap.decont(arguments[1])
		try NumberFunctions.refuseFailureType(&runtime, unit)
		if Support.isTypeObject(runtime, unit) && !runtime.isFailure(unit) {
			throw runtime.raise(.numericUninitialized, "Use of uninitialized value of type \(runtime.typeName(of: unit)) in numeric context")
		}
		let scale = runtime.heap.keep(try runtime.numify(unit))
		if runtime.heap.isComplex(number) {
			return try ComplexNumbers.round(&runtime, number, unit: scale)
		}
		if !(try runtime.truth(of: scale)) {
			throw NumberConversions.divisionByZero(&runtime, number, "using round")
		}
		if scale.isNum && !scale.numValue.isFinite {
			return .num(.nan)
		}
		if runtime.heap.isRational(number) && runtime.intIsZero(runtime.heap.denominator(of: number)) {
			// With a unit this is thrown at once, not handed back as a failure.
			throw Support.divisionByZero(&runtime, dividend: nil, numerator: nil, "when calling .floor on Rational")
		}
		let quotient = runtime.heap.keep(try runtime.callNative(divide, [number, scale]))
		let half = runtime.heap.keep(try runtime.callNative(divide, [.int(1), .int(2)]))
		let shifted = runtime.heap.keep(try runtime.numericSum(quotient, half))
		guard let whole = try RangeMethods.floor(&runtime, shifted) else {
			// An infinity or NaN stays what it is.
			return shifted
		}
		runtime.heap.protect(whole)
		return try runtime.numericProduct(whole, scale)
	}

	// MARK: Other functions

	// The root of a negative real number is NaN.
	static func squareRoot(_ runtime: inout Runtime, _ number: Value, _: Arguments) throws(Raise) -> Value {
		if runtime.heap.isComplex(number) {
			return runtime.makeComplex(runtime.heap.complexParts(of: number).squareRoot())
		}
		return .num(Darwin.sqrt(Ordering.double(&runtime, number)))
	}

	// `exp(x)`: e to the power x, a Num; `exp(x, base)`: `base ** x`, with
	// the types of the power operator (`exp(2, 3)` is the Int 9).
	static func exponential(_ runtime: inout Runtime, _ number: Value, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count > 1 {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			runtime.heap.protect(number)
			return try NumericOperators.power(&runtime, arguments[1], number)
		}
		if runtime.heap.isComplex(number) {
			return runtime.makeComplex(runtime.heap.complexParts(of: number).exponential())
		}
		return .num(Darwin.exp(Ordering.double(&runtime, number)))
	}

	// -1, 0 or 1 as an `Int`; the sign of a NaN is NaN. A complex number
	// is taken for the real number it stands for, and one whose imaginary
	// part counts is refused (`X::Numeric::Real`).
	static func sign(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			let value = runtime.heap.decont(arguments[0])
			if !isNumberTypeObject(runtime, value), try countsAsZero(&runtime, value) {
				return .int(0)
			}
		}
		let number = try operand(&runtime, arguments, "sign")
		if runtime.heap.isInteger(number) {
			// An object of a type derived from `Int` (a key of `Order`)
			// may hold a small number.
			return .int(Int64(runtime.intSign(runtime.heap.plainInt(number))))
		}
		if runtime.heap.isRational(number) {
			// 0/0 counts as zero here.
			return .int(Int64(runtime.intSign(runtime.heap.numerator(of: number))))
		}
		let value = Ordering.double(&runtime, number)
		if value.isNaN {
			return .num(value)
		}
		return .int(value < 0 ? -1 : (value > 0 ? 1 : 0))
	}

	static func isNaN(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try operand(&runtime, arguments, "isNaN")
		if runtime.heap.isInteger(number) {
			return .bool(false)
		}
		return .bool(Ordering.double(&runtime, number).isNaN)
	}

	// MARK: %%

	// `a %% b`: whether the remainder of the division is zero. A divisor
	// that is zero gives a failure that names the dividend; with one
	// operand the answer is `True`.
	static func infixDivisible(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			return .bool(true)
		}
		try Support.expect(2, arguments, "infix:<%%>", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let dividend = try Support.operandNumber(&runtime, arguments[0], by: "Real")
		runtime.heap.protect(dividend)
		let divisor = try Support.operandNumber(&runtime, arguments[1], by: "Real")
		runtime.heap.protect(divisor)
		if !(try runtime.truth(of: divisor)) {
			throw runtime.asFailure(NumberConversions.divisionByZero(&runtime, dividend, "using infix:<%%>"))
		}
		guard let modulo = runtime.findRoutine("infix:<%>") else {
			throw runtime.raise(.notYetImplemented, "infix:<%> not yet implemented. Sorry.")
		}
		let remainder = try runtime.callNative(modulo, [dividend, divisor])
		return .bool(!(try runtime.truth(of: remainder)))
	}
}
