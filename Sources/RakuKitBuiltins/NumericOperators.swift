// Numeric operators without an instruction of their own: numeric and bitwise
// prefixes, `abs`, the bitwise infixes, `/`, `**`, `div` and `mod`.
//
// Prefix `+`, `abs`, `/` and `**` take complex numbers too; the other
// operators take one for the real number it stands for, or refuse it.

import Darwin
import RakuKitCore

enum NumericOperators {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("prefix:<+>", prefixPlus)
		runtime.registerRoutine("prefix:<+^>", prefixBitwiseNot)
		runtime.registerRoutine("abs", absolute)
		runtime.addMethod("abs", to: .cool, absoluteMethod)
		// The identity is the operator's value without operands, which its
		// assignment form (`+|=`) starts from when the target is undefined.
		// `+&` starts from all ones. The shifts, `div` and `mod` have none.
		runtime.registerRoutine("infix:<+|>", infixBitwiseOr, identity: .int(0))
		runtime.registerRoutine("infix:<+&>", infixBitwiseAnd, identity: .int(-1))
		runtime.registerRoutine("infix:<+^>", infixBitwiseXor, identity: .int(0))
		// Symbols containing angle brackets are quoted with French quotes
		// in routine names; this is the name the parser asks for.
		runtime.registerRoutine("infix:«+<»", infixShiftLeft)
		runtime.registerRoutine("infix:«+>»", infixShiftRight)
		runtime.registerRoutine("infix:<**>", infixPower, identity: .int(1))
		runtime.registerRoutine("infix:<div>", infixDiv)
		runtime.registerRoutine("infix:<mod>", infixMod)
		runtime.registerRoutine("infix:</>", infixDivide)
		runtime.registerRoutine("infix:<gcd>", infixGCD)
		runtime.registerRoutine("infix:<lcm>", infixLCM)
	}

	// MARK: Coercion

	/// The integer value of an operand, as an `Int` of either form: a
	/// number truncated toward zero.
	///
	/// The result can be a fresh object and is not rooted; a caller that
	/// allocates before using it protects it.
	static func integer(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Value {
		let value = try NumberConversions.integerOperand(&runtime, operand)
		return try NumberConversions.truncatedInteger(&runtime, value)
	}

	// Both integer operands of an infix. The first is protected in the
	// caller's scope while the second is coerced, because the coercion can
	// allocate and the first can be a fresh big Int.
	static func integers(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> (Value, Value) {
		let left = try integer(&runtime, arguments[0])
		runtime.heap.protect(left)
		let right = try integer(&runtime, arguments[1])
		return (left, right)
	}

	// MARK: Routines

	static func prefixPlus(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "prefix:<+>", &runtime)
		if Support.isMuTypeObject(runtime, arguments[0]) {
			throw Support.noCandidateForMu(&runtime, "prefix:<+>")
		}
		let value = runtime.heap.decont(arguments[0])
		if Ordering.isRealObject(&runtime, value) || (runtime.heap.isComplex(value) && runtime.types.isClass(runtime.heap.typeID(of: value))) {
			// A number already: what its own `Numeric` gives, which is
			// the object unless the class says otherwise.
			return runtime.heap.decont(try runtime.callMethod(runtime.names.numeric, on: value))
		}
		let number = try ComplexNumbers.numberOrFailure(&runtime, arguments[0])
		// A value of an enumeration (`Order::Less`) is its number as a
		// plain `Int`.
		if runtime.heap.isBigInt(number), let enumeration = runtime.findType(named: "Enumeration"),
			runtime.types.isSubtype(runtime.heap.typeID(of: number), of: enumeration)
		{
			return runtime.heap.plainInt(number)
		}
		return number
	}

	static func prefixBitwiseNot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "prefix:<+^>", &runtime)
		let operand = try integer(&runtime, arguments[0])
		return runtime.intBitwiseNot(operand)
	}

	// `.abs`: the same as the routine, but a type object has no absolute
	// value.
	static func absoluteMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// Another type object counts as 0, with a warning.
		if arguments.count == 1 && NumericFunctions.isNumberTypeObject(runtime, runtime.heap.decont(arguments[0])) {
			let name = runtime.typeName(of: arguments[0])
			throw Support.typeObjectInvocant(&runtime, "abs", name, arguments[0])
		}
		try Support.expect(1, arguments, "abs", &runtime)
		return try absoluteNumber(&runtime, arguments)
	}

	// `abs(…)`. An object of a class that does `Real` says itself what its
	// absolute value is: one that is not negative gives itself.
	static func absolute(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "abs", &runtime)
		let value = runtime.heap.decont(arguments[0])
		if value.isInt {
			// The common case, without the questions that only an object
			// needs.
			return runtime.intAbsolute(value)
		}
		if Ordering.isRealObject(&runtime, value) {
			let method = runtime.symbols.intern("abs")
			if runtime.findMethod(method, on: value).isPresent {
				return runtime.heap.decont(try runtime.callMethod(method, on: value))
			}
		}
		return try absoluteNumber(&runtime, arguments)
	}

	static func absoluteNumber(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try NumberFunctions.refuseFailureType(&runtime, runtime.heap.decont(arguments[0]))
		let value = try runtime.numifyAny(arguments[0])
		if runtime.heap.isInteger(value) {
			let magnitude = runtime.intAbsolute(value)
			// A number that is not negative comes back as it is, which for
			// a class derived from `Int` is an object of the class; the
			// absolute value is always a plain `Int`.
			return runtime.heap.typeID(of: magnitude) == .int ? magnitude : runtime.makeInt(magnitude, ofType: .int)
		}
		if runtime.heap.isRational(value) {
			return try Rationals.absolute(&runtime, value)
		}
		if runtime.heap.isComplex(value) {
			return .num(runtime.heap.complexParts(of: value).magnitude)
		}
		return .num(value.numValue.magnitude)
	}

	static func bitwise(
		_ operation: BigIntKernel.BitOperation,
		_ name: String,
		_ runtime: inout Runtime,
		_ arguments: Arguments
	) throws(Raise) -> Value {
		try Support.expect(2, arguments, name, &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let (left, right) = try integers(&runtime, arguments)
		return runtime.intBitwise(operation, left, right)
	}

	// Fewer than two operands, as a reduction passes them: the identity of
	// the operator, or the one operand as it is.
	static func infixBitwiseOr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<+|>", identity: .int(0), single: .itself) {
			return answer
		}
		return try bitwise(.or, "infix:<+|>", &runtime, arguments)
	}

	static func infixBitwiseAnd(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<+&>", identity: .int(-1), single: .itself) {
			return answer
		}
		return try bitwise(.and, "infix:<+&>", &runtime, arguments)
	}

	static func infixBitwiseXor(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<+^>", identity: .int(0), single: .itself) {
			return answer
		}
		return try bitwise(.xor, "infix:<+^>", &runtime, arguments)
	}

	static func infixShiftLeft(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:«+<»", identity: nil, single: .itself) {
			return answer
		}
		try Support.expect(2, arguments, "infix:«+<»", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let (left, right) = try integers(&runtime, arguments)
		return try runtime.intShiftLeft(left, right)
	}

	static func infixShiftRight(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:«+>»", identity: nil, single: .itself) {
			return answer
		}
		try Support.expect(2, arguments, "infix:«+>»", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let (left, right) = try integers(&runtime, arguments)
		return try runtime.intShiftRight(left, right)
	}

	// An integer to a negative integer power is the reciprocal of the
	// positive power, a rational made by the arithmetic creation point. It
	// moves the sign of a negative power to the numerator (`(-2) ** -3` is
	// -1/8), reduces a zero denominator to 1/0 (`0 ** -1`), and gives up
	// the fraction for a Num when the power outgrows a Rat's denominator
	// (`2 ** -64`). A positive power too long to compute, or a Num that
	// came out as zero, means a result too close to zero: a numeric
	// underflow, not the overflow `intPower` reports.
	static func negativePower(_ runtime: inout Runtime, _ base: Value, _ exponent: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(base)
		let count = runtime.intNegate(exponent)
		let power: Value
		do {
			power = try runtime.intPower(base, count)
		} catch {
			_ = runtime.takeFault()
			throw runtime.raise(.numericUnderflow, "Numeric underflow")
		}
		let result = runtime.makeRationalResult(numerator: .int(1), denominator: power, fat: false)
		if result.isNum && result.numValue == 0 {
			throw runtime.raise(.numericUnderflow, "Numeric underflow")
		}
		return result
	}

	static func infixPower(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			return try ComplexNumbers.numberOrFailure(&runtime, arguments[0])
		}
		if let answer = try runtime.fewOperands(arguments, "infix:<**>", identity: .int(1), single: .numberOrFailure) {
			return answer
		}
		try Support.expect(2, arguments, "infix:<**>", &runtime)
		return try power(&runtime, arguments[0], arguments[1])
	}

	// `base ** exponent` with the type rules of the operator: an Int to a
	// non-negative Int power is an Int, to a negative one a Rat; a rational
	// to an integer power stays a rational; a Complex on either side makes
	// it a Complex; anything else is a Num.
	static func power(_ runtime: inout Runtime, _ baseOperand: Value, _ exponentOperand: Value) throws(Raise) -> Value {
		let operands: NumericOperands
		switch try runtime.anyNumericOperands(baseOperand, exponentOperand) {
		case .real(let real):
			operands = real
		case .complex(let base, let exponent):
			// A real NaN on either side makes the power a real NaN.
			if (base.isReal && base.re.isNaN) || (exponent.isReal && exponent.re.isNaN) {
				return .num(.nan)
			}
			return runtime.makeComplex(base.raised(to: exponent))
		}
		switch operands {
		case .ints(let base, let exponent):
			if exponent < 0 {
				return try negativePower(&runtime, .int(base), .int(exponent))
			}
			return try runtime.intPower(.int(base), .int(exponent))
		case .integers(let base, let exponent):
			if runtime.intSign(exponent) < 0 {
				return try negativePower(&runtime, base, exponent)
			}
			return try runtime.intPower(base, exponent)
		case .rationals(let base, let exponent):
			// Only a rational to an integer power stays exact; an exponent
			// with a fraction makes the power a Num.
			if runtime.heap.isRational(base) && runtime.heap.isInteger(exponent) {
				return try Rationals.power(&runtime, base, exponent)
			}
			let x = runtime.double(ofNumber: base)
			let y = runtime.double(ofNumber: exponent)
			return try numPower(&runtime, x, y)
		case .nums(let base, let exponent):
			return try numPower(&runtime, base, exponent)
		}
	}

	// A power of `Num`s. A result of zero that neither a zero base nor an
	// infinite exponent explains is a number too close to zero: a
	// `Failure` of numeric underflow (an overflow gives `Inf`).
	static func numPower(_ runtime: inout Runtime, _ base: Double, _ exponent: Double) throws(Raise) -> Value {
		let result = pow(base, exponent)
		if result == 0 && base != 0 && !exponent.isInfinite {
			throw runtime.asFailure(runtime.raise(.numericUnderflow, "Numeric underflow"))
		}
		return .num(result)
	}

	// A range divided by a real number: the range of its ends divided,
	// leaving out the same ends. `nil` for any other pair of operands.
	static func rangeDivided(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Value? {
		let range = runtime.heap.decont(lhs)
		let divisor = runtime.heap.decont(rhs)
		guard runtime.isRange(range), runtime.isRealNumber(divisor), let divide = runtime.findRoutine("infix:</>") else {
			return nil
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let low = runtime.heap.keep(try runtime.callNative(divide, [runtime.rangeLowerEnd(range.ref), divisor]))
		let high = runtime.heap.keep(try runtime.callNative(divide, [runtime.rangeUpperEnd(range.ref), divisor]))
		let divided = try runtime.makeRange(from: low, to: high, flags: runtime.rangeFlags(range.ref))
		let type = runtime.heap.typeID(of: range)
		guard type != .range else {
			return divided
		}
		// As `+`, `-` and `*` do: a range of a class derived from `Range`
		// gives one of that class.
		return try runtime.makeInstance(of: type, holding: runtime.heap.keep(divided))
	}

	// `/`: two Ints make a Rat, also when the division leaves nothing over
	// (`6 / 3`), and a zero divisor gives a Rat with denominator 0 rather
	// than a failure. Only a Num or a Complex divided by zero fails.
	static func infixDivide(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			return try ComplexNumbers.numberOrFailure(&runtime, arguments[0])
		}
		if let answer = try runtime.fewOperands(arguments, "infix:</>", identity: nil, single: .numberOrFailure) {
			return answer
		}
		try Support.expect(2, arguments, "infix:</>", &runtime)
		if let divided = try rangeDivided(&runtime, arguments[0], arguments[1]) {
			return divided
		}
		let operands: NumericOperands
		switch try runtime.anyNumericOperands(arguments[0], arguments[1]) {
		case .real(let real):
			operands = real
		case .complex(let left, let right):
			return try ComplexNumbers.quotient(&runtime, left, right)
		}
		switch operands {
		case .ints(let left, let right):
			return runtime.makeRationalResult(wideNumerator: Int128(left), wideDenominator: Int128(right), fat: false)
		case .integers(let left, let right):
			return runtime.makeRationalResult(numerator: left, denominator: right, fat: false)
		case .rationals(let left, let right):
			return Rationals.divide(&runtime, left, right)
		case .nums(let left, let right):
			if right == 0 {
				throw runtime.asFailure(Support.divisionByZero(&runtime, dividend: left == 0 ? nil : NumText.format(left), numerator: .num(left), "using /"))
			}
			return .num(left / right)
		}
	}

	// `div` divides the integer parts of its operands; the failure names
	// the dividend as it was given.
	static func infixDiv(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "infix:<div>", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let leftNumber = try divOperand(&runtime, arguments[0])
		runtime.heap.protect(leftNumber)
		let rightNumber = try divOperand(&runtime, arguments[1])
		runtime.heap.protect(rightNumber)
		let left = try NumberConversions.truncatedInteger(&runtime, leftNumber)
		runtime.heap.protect(left)
		let right = try NumberConversions.truncatedInteger(&runtime, rightNumber)
		if runtime.intIsZero(right) {
			throw runtime.asFailure(NumberConversions.divisionByZero(&runtime, leftNumber, "using div"))
		}
		return runtime.intFloorDivide(left, right)
	}

	// The real number of an operand of `div`, not rooted.
	@inline(__always)
	static func divOperand(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Value {
		if Support.isOfClass(runtime, operand) {
			return try divOperandOfObject(&runtime, operand)
		}
		return try NumberConversions.integerOperand(&runtime, operand)
	}

	// An object of a class counts as its `Int`, not as its `Numeric`.
	@inline(never)
	static func divOperandOfObject(_ runtime: inout Runtime, _ object: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let given = runtime.heap.keep(try Support.operand(&runtime, object, by: "Int"))
		return try NumberConversions.integerOperand(&runtime, given)
	}

	static func infixMod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "infix:<mod>", &runtime)
		if Support.isOfClass(runtime, arguments[0]) || Support.isOfClass(runtime, arguments[1]) {
			return try moduloOfObjects(&runtime, arguments[0], arguments[1])
		}
		return try modulo(&runtime, arguments[0], arguments[1])
	}

	// `mod` with an object of a class among the operands: it counts as its
	// `Real`, not as its `Numeric`.
	@inline(never)
	static func moduloOfObjects(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let left = runtime.heap.keep(try Support.operand(&runtime, lhs, by: "Real"))
		let right = runtime.heap.keep(try Support.operand(&runtime, rhs, by: "Real"))
		return try modulo(&runtime, left, right)
	}

	// `mod` of two operands taken as numbers as they are. Inlined, so that
	// the way of the numbers has no call more than it needs.
	@inline(__always)
	static func modulo(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Value {
		switch try runtime.numericOperands(lhs, rhs) {
		case .ints(let left, let right):
			if right == 0 {
				// The language reports this through the division it uses.
				throw NumberConversions.divisionByZero(&runtime, .int(left), "using div")
			}
			return runtime.intFloorRemainder(.int(left), .int(right))
		case .integers(let left, let right):
			if runtime.intIsZero(right) {
				throw NumberConversions.divisionByZero(&runtime, left, "using div")
			}
			return runtime.intFloorRemainder(left, right)
		case .rationals(let left, let right):
			return try Rationals.modulo(&runtime, left, right)
		case .nums(let left, let right):
			// `a - (a div b) · b`, where `div` divides the integer parts
			// of both operands: the same rule as for rationals. A divisor
			// whose integer part is zero therefore fails, through `div`.
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let whole = try NumberConversions.truncatedInteger(&runtime, .num(left))
			runtime.heap.protect(whole)
			let divisor = try NumberConversions.truncatedInteger(&runtime, .num(right))
			if runtime.intIsZero(divisor) {
				throw Support.divisionByZero(&runtime, dividend: left == 0 ? nil : NumText.format(left), numerator: .num(left), "using div")
			}
			let quotient = runtime.intFloorDivide(whole, divisor)
			return .num(left - runtime.intToNum(quotient) * right)
		}
	}

	// `gcd` and `lcm` work on the integer parts of their operands; both
	// results are never negative.
	static func infixGCD(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<gcd>", identity: nil, single: .number) {
			return answer
		}
		try Support.expect(2, arguments, "infix:<gcd>", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let (left, right) = try integers(&runtime, arguments)
		return runtime.intGCD(left, right)
	}

	static func infixLCM(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<lcm>", identity: nil, single: .number) {
			return answer
		}
		try Support.expect(2, arguments, "infix:<lcm>", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let (left, right) = try integers(&runtime, arguments)
		if runtime.intIsZero(left) || runtime.intIsZero(right) {
			return .int(0)
		}
		runtime.heap.protect(right)
		// |a| / gcd · |b|: dividing first keeps the intermediate small.
		let divisor = runtime.intGCD(left, right)
		runtime.heap.protect(divisor)
		let magnitude = runtime.intAbsolute(left)
		runtime.heap.protect(magnitude)
		let share = runtime.intFloorDivide(magnitude, divisor)
		runtime.heap.protect(share)
		let other = runtime.intAbsolute(right)
		return try runtime.intMultiply(share, other)
	}
}
