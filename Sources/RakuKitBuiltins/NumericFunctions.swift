// The rounding functions `floor`, `ceiling`, `round` and `truncate`, and
// `sqrt`, `exp`, `log` and `sign`, each as a routine and as a method of
// `Cool`; the divisibility operator `%%`.

import Darwin
import RakuKitCore

enum NumericFunctions {
	static func install(into runtime: inout Runtime) {
		let functions: [(String, NativeFunction)] = [
			("floor", floor), ("ceiling", ceiling), ("round", round), ("truncate", truncate),
			("sqrt", squareRoot), ("exp", exponential), ("log", logarithm), ("sign", sign),
		]
		for (name, function) in functions {
			runtime.registerRoutine(name, function)
			runtime.addMethod(name, to: .cool, function)
		}
		runtime.addMethod("isNaN", to: .cool, isNaN)
		runtime.addMethod("new", to: .int, intNew)
		runtime.addMethod("new", to: .num, numNew)
		runtime.addMethod("base", to: .int, intBase)
		runtime.registerRoutine("infix:<%%>", infixDivisible)
	}

	// `Int.base(RADIX)`: the digits of the number in the radix, 2 to 36,
	// letters in upper case, a minus sign in front of a negative number.
	static func intBase(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "base", &runtime)
		let number = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, number) {
			throw Support.typeObjectInvocant(&runtime, "base", "Int", number)
		}
		let radixValue = runtime.heap.plainInt(try runtime.numify(arguments[1]))
		guard radixValue.isInt, radixValue.intValue >= 2, radixValue.intValue <= 36 else {
			let shown = try runtime.stringify(arguments[1])
			throw runtime.raise(.outOfRange, "base requires an Int between 2 and 36 inclusive, got \(shown)")
		}
		let radix = radixValue.intValue
		let plain = runtime.heap.plainInt(number)
		if plain.isInt {
			return runtime.heap.makeStr(String(plain.intValue, radix: Int(radix), uppercase: true))
		}
		// A big number: divided by the radix again and again, the
		// remainders are the digits from the last.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var rest = runtime.heap.keep(runtime.intAbsolute(plain))
		var digits: [Character] = []
		let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ")
		while !runtime.intIsZero(rest) {
			let digit = runtime.heap.plainInt(runtime.intFloorRemainder(rest, .int(radix)))
			digits.append(alphabet[Int(digit.intValue)])
			rest = runtime.heap.keep(runtime.intFloorDivide(rest, .int(radix)))
		}
		let sign = runtime.intSign(plain) < 0 ? "-" : ""
		return runtime.heap.makeStr(sign + String(digits.reversed()))
	}

	// `Int.new` and `Num.new`: zero, or the number given, of the type.
	static func intNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 {
			return .int(0)
		}
		return try NumberConversions.truncatedInteger(&runtime, runtime.numify(arguments[1]))
	}

	// `Num.new(VALUE)`: what the value's own method `Num` makes of it; a
	// value without one is refused.
	static func numNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 {
			return .num(0)
		}
		let value = runtime.heap.decont(arguments[1])
		if value.isNum {
			return value
		}
		let answer = runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern("Num"), on: value))
		if answer.isNum || runtime.isFailure(answer) {
			return answer
		}
		return .num(Ordering.double(&runtime, try runtime.numify(answer)))
	}

	// The number of the first argument; a type object has none.
	static func operand(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String) throws(Raise) -> Value {
		if arguments.count == 0 {
			throw runtime.fail(.wrongArgumentCount, "\(name) takes 1 argument, but got 0")
		}
		let value = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, value) {
			throw Support.typeObjectInvocant(&runtime, name, runtime.typeName(of: value), value)
		}
		return try runtime.numify(value)
	}

	// MARK: Rounding

	// An integer stays what it is; a rational and a finite `Num` become an
	// `Int`; an infinity and a NaN stay as they are.
	static func rounded(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String, _ rule: FloatingPointRoundingRule) throws(Raise) -> Value {
		let number = try operand(&runtime, arguments, name)
		if runtime.heap.isInteger(number) {
			return runtime.heap.plainInt(number)
		}
		if number.isNum || number.isNativeNum {
			let value = number.numValue
			if !value.isFinite {
				return .num(value)
			}
			return try NumberConversions.truncatedInteger(&runtime, .num(value.rounded(rule)))
		}
		if runtime.heap.isRational(number) {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			runtime.heap.protect(number)
			let parts = runtime.rationalParts(of: number)
			if runtime.intIsZero(parts.denominator) {
				return .num(Ordering.double(&runtime, number))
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
	// A scale to round to is not supported yet.
	static func round(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count > 1 {
			return try roundToScale(&runtime, arguments)
		}
		let number = try operand(&runtime, arguments, "round")
		if number.isNum || number.isNativeNum {
			let value = number.numValue
			if !value.isFinite {
				return .num(value)
			}
			return try NumberConversions.truncatedInteger(&runtime, .num((value + 0.5).rounded(.down)))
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
		let number = runtime.heap.keep(try operand(&runtime, arguments, "round"))
		let scale = runtime.heap.keep(try runtime.numify(arguments[1]))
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

	static func squareRoot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try operand(&runtime, arguments, "sqrt")
		return .num(Darwin.sqrt(Ordering.double(&runtime, number)))
	}

	// `exp(x)`: e to the power x, a Num; `exp(x, base)`: `base ** x`, with
	// the types of the power operator (`exp(2, 3)` is the Int 9).
	static func exponential(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try operand(&runtime, arguments, "exp")
		if arguments.count > 1 {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			runtime.heap.protect(number)
			return try NumericOperators.power(&runtime, arguments[1], number)
		}
		return .num(Darwin.exp(Ordering.double(&runtime, number)))
	}

	// `log(x)`: the natural logarithm; `log(x, base)`: the quotient of the
	// two natural logarithms, which fails as a Num division by zero when
	// the base is 1.
	static func logarithm(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try operand(&runtime, arguments, "log")
		let x = Ordering.double(&runtime, number)
		if arguments.count > 1 {
			let base = try runtime.numify(arguments[1])
			let dividend = Darwin.log(x)
			let divisor = Darwin.log(Ordering.double(&runtime, base))
			if divisor == 0 {
				throw runtime.asFailure(Support.divisionByZero(&runtime, dividend: dividend == 0 ? nil : NumText.format(dividend), numerator: .num(dividend), "using /"))
			}
			return .num(dividend / divisor)
		}
		return .num(Darwin.log(x))
	}

	// -1, 0 or 1 as an `Int`; the sign of a NaN is NaN.
	static func sign(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try operand(&runtime, arguments, "sign")
		if runtime.heap.isInteger(number) {
			// An object of a type derived from `Int` (a key of `Order`)
			// may hold a small number.
			return .int(Int64(runtime.intSign(runtime.heap.plainInt(number))))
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
		let dividend = try runtime.numify(arguments[0])
		runtime.heap.protect(dividend)
		let divisor = try runtime.numify(arguments[1])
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
