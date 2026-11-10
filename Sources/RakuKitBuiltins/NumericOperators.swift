// Numeric operators without an instruction of their own: numeric and bitwise
// prefixes, `abs`, the bitwise infixes, `**`, `div` and `mod`.

import Darwin
import RakuKitCore

enum NumericOperators {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("prefix:<+>", prefixPlus)
		runtime.registerRoutine("prefix:<+^>", prefixBitwiseNot)
		runtime.registerRoutine("abs", absolute)
		runtime.registerRoutine("infix:<+|>", infixBitwiseOr)
		runtime.registerRoutine("infix:<+&>", infixBitwiseAnd)
		runtime.registerRoutine("infix:<+^>", infixBitwiseXor)
		// Symbols containing angle brackets are quoted with French quotes
		// in routine names; this is the name the parser asks for.
		runtime.registerRoutine("infix:«+<»", infixShiftLeft)
		runtime.registerRoutine("infix:«+>»", infixShiftRight)
		runtime.registerRoutine("infix:<**>", infixPower)
		runtime.registerRoutine("infix:<div>", infixDiv)
		runtime.registerRoutine("infix:<mod>", infixMod)
	}

	// MARK: Coercion

	// Two operands after numeric coercion.
	enum NumericPair {
		case ints(Int64, Int64)
		case nums(Double, Double)
	}

	static func numericPair(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> NumericPair {
		// Numeric coercion yields an immediate value, so the first result
		// needs no protection while the second operand is coerced.
		let left = try runtime.numify(lhs)
		let right = try runtime.numify(rhs)
		if left.isInt && right.isInt {
			return .ints(left.intValue, right.intValue)
		}
		let leftNum = left.isInt ? Double(left.intValue) : left.numValue
		let rightNum = right.isInt ? Double(right.intValue) : right.numValue
		return .nums(leftNum, rightNum)
	}

	/// The integer value of an operand: a number truncated toward zero.
	static func integer(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Int64 {
		let value = try runtime.numify(operand)
		if value.isInt {
			return value.intValue
		}
		let number = value.numValue
		if number.isNaN {
			throw runtime.fail(.invalidOperand, "Cannot convert NaN to Int")
		}
		if number.isInfinite {
			throw runtime.fail(.invalidOperand, "Cannot convert \(number < 0 ? "-Inf" : "Inf") to Int")
		}
		let truncated = number.rounded(.towardZero)
		// 2^63 is exactly representable; every Double below it in magnitude
		// that is an integer fits in Int64.
		guard truncated >= -9_223_372_036_854_775_808.0 && truncated < 9_223_372_036_854_775_808.0 else {
			throw runtime.fail(.integerOverflow, "Int overflow converting \(NumText.format(number)) to Int; big integers are not implemented yet")
		}
		return Int64(truncated)
	}

	static func overflow(_ runtime: inout Runtime, _ left: Int64, _ symbol: String, _ right: Int64) -> Raise {
		runtime.fail(.integerOverflow, "Int overflow in \(left) \(symbol) \(right); big integers are not implemented yet")
	}

	// MARK: Semantics

	/// `x ** n` for a non-negative `n`, by repeated squaring; `nil` when the
	/// result does not fit in 64 bits.
	static func power(_ base: Int64, _ exponent: Int64) -> Int64? {
		var result: Int64 = 1
		var factor = base
		var remaining = exponent
		while remaining > 0 {
			if remaining & 1 == 1 {
				let product = result.multipliedReportingOverflow(by: factor)
				if product.overflow {
					return nil
				}
				result = product.partialValue
			}
			remaining >>= 1
			// The square is computed only while it is still needed, and then
			// the result is at least as large in magnitude, so overflow here
			// means overflow of the result.
			if remaining > 0 {
				let square = factor.multipliedReportingOverflow(by: factor)
				if square.overflow {
					return nil
				}
				factor = square.partialValue
			}
		}
		return result
	}

	/// `x +< n`: a shift with infinite sign extension; a negative count
	/// shifts the other way. `nil` when the result does not fit in 64 bits.
	static func shiftLeft(_ value: Int64, _ count: Int64) -> Int64? {
		if count < 0 {
			return shiftRight(value, count == Int64.min ? Int64.max : -count)
		}
		if value == 0 {
			return 0
		}
		if count >= 63 {
			// Only -1 << 63 still fits.
			return value == -1 && count == 63 ? Int64.min : nil
		}
		let shifted = value << count
		return shifted >> count == value ? shifted : nil
	}

	/// `x +> n`: division by 2^n rounded toward negative infinity.
	static func shiftRight(_ value: Int64, _ count: Int64) -> Int64? {
		if count < 0 {
			return shiftLeft(value, count == Int64.min ? Int64.max : -count)
		}
		if count >= 64 {
			return value < 0 ? -1 : 0
		}
		return value >> count
	}

	static func flooredRemainder(_ dividend: Int64, _ divisor: Int64) -> Int64 {
		if divisor == -1 {
			return 0
		}
		let remainder = dividend % divisor
		return remainder != 0 && (remainder < 0) != (divisor < 0) ? remainder + divisor : remainder
	}

	// MARK: Routines

	static func prefixPlus(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "prefix:<+>", &runtime)
		return try runtime.numify(arguments[0])
	}

	static func prefixBitwiseNot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "prefix:<+^>", &runtime)
		return .int(~(try integer(&runtime, arguments[0])))
	}

	static func absolute(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "abs", &runtime)
		let value = try runtime.numify(arguments[0])
		if value.isInt {
			let number = value.intValue
			if number == Int64.min {
				throw runtime.fail(.integerOverflow, "Int overflow in abs \(number); big integers are not implemented yet")
			}
			return .int(number < 0 ? -number : number)
		}
		return .num(value.numValue.magnitude)
	}

	static func infixBitwiseOr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "infix:<+|>", &runtime)
		let left = try integer(&runtime, arguments[0])
		let right = try integer(&runtime, arguments[1])
		return .int(left | right)
	}

	static func infixBitwiseAnd(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "infix:<+&>", &runtime)
		let left = try integer(&runtime, arguments[0])
		let right = try integer(&runtime, arguments[1])
		return .int(left & right)
	}

	static func infixBitwiseXor(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "infix:<+^>", &runtime)
		let left = try integer(&runtime, arguments[0])
		let right = try integer(&runtime, arguments[1])
		return .int(left ^ right)
	}

	static func infixShiftLeft(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "infix:«+<»", &runtime)
		let left = try integer(&runtime, arguments[0])
		let right = try integer(&runtime, arguments[1])
		guard let result = shiftLeft(left, right) else {
			throw overflow(&runtime, left, "+<", right)
		}
		return .int(result)
	}

	static func infixShiftRight(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "infix:«+>»", &runtime)
		let left = try integer(&runtime, arguments[0])
		let right = try integer(&runtime, arguments[1])
		guard let result = shiftRight(left, right) else {
			throw overflow(&runtime, left, "+>", right)
		}
		return .int(result)
	}

	static func infixPower(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "infix:<**>", &runtime)
		switch try numericPair(&runtime, arguments[0], arguments[1]) {
		case .ints(let base, let exponent):
			if exponent < 0 {
				throw runtime.fail(.unsupported, "\(base) ** \(exponent) is a Rat, and Rat is not implemented yet")
			}
			guard let result = power(base, exponent) else {
				throw overflow(&runtime, base, "**", exponent)
			}
			return .int(result)
		case .nums(let base, let exponent):
			return .num(pow(base, exponent))
		}
	}

	static func infixDiv(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "infix:<div>", &runtime)
		let left = try integer(&runtime, arguments[0])
		let right = try integer(&runtime, arguments[1])
		if right == 0 {
			throw runtime.fail(.divisionByZero, "Attempt to divide \(left) by zero using div")
		}
		if left == Int64.min && right == -1 {
			throw overflow(&runtime, left, "div", right)
		}
		let quotient = left / right
		// Truncating division rounds toward zero; floor division differs
		// when the signs differ and something is left over.
		if left % right != 0 && (left < 0) != (right < 0) {
			return .int(quotient - 1)
		}
		return .int(quotient)
	}

	static func infixMod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "infix:<mod>", &runtime)
		switch try numericPair(&runtime, arguments[0], arguments[1]) {
		case .ints(let left, let right):
			if right == 0 {
				// The language reports this through the division it uses.
				throw runtime.fail(.divisionByZero, "Attempt to divide \(left) by zero using div")
			}
			return .int(flooredRemainder(left, right))
		case .nums(let left, let right):
			return .num(left - (left / right).rounded(.down) * right)
		}
	}
}
