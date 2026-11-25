// `Int` arithmetic on values: what operators and built-ins call.
//
// Every function here takes `Int`s of either form and returns an `Int` in
// canonical form. Two small operands are handled with machine arithmetic;
// anything else is viewed as sign and magnitude, computed in the runtime's
// limb arena, and turned into a value at the single normalization point,
// `Heap.makeInt`.

/// Integer arithmetic of the runtime.
///
/// **Operands.** Every parameter documented as an `Int` is a small `Int`
/// (`Value.isInt`) or a big one (``Heap/isBigInt(_:)``), already read out of
/// its container; a `Bool` is accepted as 0 or 1. Coercing other values is
/// the caller's job (``Runtime/numify(_:)``).
///
/// **The collector.** None of these functions needs its operands rooted:
/// the operands are read in place, the computation runs in memory outside
/// the object heap, and the only allocation, the result object, is made
/// after the last read of an operand. The result is not rooted. A caller
/// that keeps a result, or an operand, across a *later* allocation protects
/// it in a scope, as for any other object:
///
/// ```swift
/// let scope = runtime.heap.openScope()
/// defer { runtime.heap.closeScope(scope) }
/// let product = try runtime.intMultiply(a, d)
/// runtime.heap.protect(product)
/// let other = try runtime.intMultiply(b, c)   // may collect; `product` survives
/// return runtime.intAdd(product, other)
/// ```
extension Runtime {
	// MARK: Views and creation

	// A `Bool` as the `Int` it is; any other value unchanged.
	@inline(__always)
	static func plainInteger(_ value: Value) -> Value {
		value.isBool ? .int(value.boolValue ? 1 : 0) : value
	}

	/// The sign and magnitude of an `Int` of either form. The view of a
	/// small `Int` lives in ``intWorkspace`` until the mark the caller took
	/// is released; the view of a big one points into its heap cell.
	public mutating func intView(_ value: Value) -> IntView {
		if value.isInt {
			return IntArithmetic.view(of: value.intValue, &intWorkspace)
		}
		if value.isBool {
			return IntArithmetic.view(of: value.boolValue ? 1 : 0, &intWorkspace)
		}
		return heap.bigIntView(value)
	}

	/// The `Int` with a 128-bit value: what an operation on two small
	/// `Int`s computes when 64 bits are not enough.
	public mutating func makeInt(_ wide: Int128) -> Value {
		if let small = Int64(exactly: wide) {
			return .int(small)
		}
		return makeInt(magnitude: wide.magnitude, negative: wide < 0)
	}

	/// The `Int` with the given sign and a magnitude of up to 128 bits.
	public mutating func makeInt(magnitude: UInt128, negative: Bool) -> Value {
		let mark = intWorkspace.mark()
		let view = IntArithmetic.view(magnitude: magnitude, negative: negative, &intWorkspace)
		let value = heap.makeInt(view)
		intWorkspace.release(mark)
		return value
	}

	/// The `Int` written by a sequence of digits: the value of an integer
	/// literal or of a number read from a string, of any length.
	///
	/// A radix that is a power of two is read by placing bits; any other
	/// radix is read in pieces as long as fit in a limb.
	///
	/// - Parameters:
	///   - digits: Digit values (not characters), each below the radix,
	///     most significant first. No digits give 0.
	///   - radix: From 2 to 36.
	///   - negative: True for a number written with a minus sign.
	/// - Returns: The `Int`, small when it fits in 64 bits.
	public mutating func makeInt(digits: [UInt8], radix: Int, negative: Bool) -> Value {
		precondition(radix >= 2 && radix <= 36, "radix out of range")
		// The digits are copied to memory with a stable address; the
		// kernel reads them through a pointer.
		let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: digits.count < 1 ? 1 : digits.count)
		var index = 0
		while index < digits.count {
			precondition(Int(digits[index]) < radix, "digit out of range for the radix")
			buffer[index] = digits[index]
			index += 1
		}
		let mark = intWorkspace.mark()
		let view = IntArithmetic.parse(digits: UnsafePointer(buffer), count: digits.count, radix: radix, negative: negative, &intWorkspace)
		let value = heap.makeInt(view)
		intWorkspace.releaseAndTrim(mark)
		buffer.deallocate()
		return value
	}

	/// The `Int` written in decimal: an optional `+` or `-` and ASCII
	/// digits, nothing else.
	///
	/// - Returns: The `Int`, or `nil` when the text is not of that form.
	public mutating func makeInt(decimal text: String) -> Value? {
		var digits: [UInt8] = []
		digits.reserveCapacity(text.utf8.count)
		var negative = false
		var first = true
		for byte in text.utf8 {
			if first && (byte == 43 || byte == 45) {
				negative = byte == 45
				first = false
				continue
			}
			first = false
			guard byte >= 48 && byte <= 57 else {
				return nil
			}
			digits.append(byte - 48)
		}
		if digits.isEmpty {
			return nil
		}
		return makeInt(digits: digits, radix: 10, negative: negative)
	}

	@inline(never)
	mutating func numberTooLarge() -> Raise {
		fail(.numberTooLarge, "Numeric overflow")
	}

	// The failure of an operation that needs a machine integer and was
	// given an `Int` too long for one: a shift count, an index.
	@inline(never)
	mutating func cannotUnbox(_ number: Value) -> Raise {
		let view = heap.bigIntView(number)
		let width = BigIntKernel.bitLength(view.limbs, view.count)
		return raise(.adHoc, "Cannot unbox \(width) bit wide bigint into native integer. Did you mix int and Int or literals?")
	}

	// The failure of a conversion to `Int` of a number that has no integer
	// value: an infinity, a NaN, or a number beyond every machine integer.
	@inline(never)
	mutating func cannotConvertToInt(_ number: Double) -> Raise {
		let shown: String
		if number.isNaN {
			shown = "NaN"
		} else if number.isInfinite {
			shown = number < 0 ? "-Inf" : "Inf"
		} else {
			shown = String(number)
		}
		return raise(.numericCannotConvert, "Cannot convert \(shown) to Int")
	}

	// MARK: Properties

	/// True for the `Int` zero.
	public func intIsZero(_ value: Value) -> Bool {
		if value.isInt {
			return value.intValue == 0
		}
		if value.isBool {
			return !value.boolValue
		}
		return false
	}

	/// The sign of an `Int`: -1, 0 or 1.
	public func intSign(_ value: Value) -> Int {
		if value.isInt {
			return value.intValue < 0 ? -1 : (value.intValue == 0 ? 0 : 1)
		}
		if value.isBool {
			return value.boolValue ? 1 : 0
		}
		return heap.bigIntView(value).isNegative ? -1 : 1
	}

	/// True for an odd `Int`.
	public func intIsOdd(_ value: Value) -> Bool {
		if value.isInt {
			return value.intValue & 1 == 1
		}
		if value.isBool {
			return value.boolValue
		}
		return heap.bigIntView(value).limbs[0] & 1 == 1
	}

	/// True when an `Int` is not negative and below 2^64: the bound a `Rat`
	/// denominator has to keep.
	public func intFitsUInt64(_ value: Value) -> Bool {
		if value.isInt {
			return value.intValue >= 0
		}
		if value.isBool {
			return true
		}
		let view = heap.bigIntView(value)
		return !view.isNegative && view.count == 1
	}

	/// Compares two `Int`s.
	///
	/// - Returns: -1, 0 or 1 as `a` is less than, equal to or greater than
	///   `b`.
	public mutating func intCompare(_ a: Value, _ b: Value) -> Int {
		if Value.bothInt(a, b) {
			return a.intValue < b.intValue ? -1 : (a.intValue == b.intValue ? 0 : 1)
		}
		let mark = intWorkspace.mark()
		let x = intView(a)
		let y = intView(b)
		let order = IntArithmetic.compare(x, y)
		intWorkspace.release(mark)
		return order
	}

	// MARK: Arithmetic

	/// `a + b`.
	public mutating func intAdd(_ a: Value, _ b: Value) -> Value {
		if Value.bothInt(a, b) {
			let sum = a.intValue.addingReportingOverflow(b.intValue)
			if !sum.overflow {
				return .int(sum.partialValue)
			}
			return makeInt(Int128(a.intValue) + Int128(b.intValue))
		}
		let mark = intWorkspace.mark()
		let x = intView(a)
		let y = intView(b)
		let sum = IntArithmetic.add(x, y, &intWorkspace)
		let value = heap.makeInt(sum)
		intWorkspace.releaseAndTrim(mark)
		return value
	}

	/// `a - b`.
	public mutating func intSubtract(_ a: Value, _ b: Value) -> Value {
		if Value.bothInt(a, b) {
			let difference = a.intValue.subtractingReportingOverflow(b.intValue)
			if !difference.overflow {
				return .int(difference.partialValue)
			}
			return makeInt(Int128(a.intValue) - Int128(b.intValue))
		}
		let mark = intWorkspace.mark()
		let x = intView(a)
		let y = intView(b)
		let difference = IntArithmetic.subtract(x, y, &intWorkspace)
		let value = heap.makeInt(difference)
		intWorkspace.releaseAndTrim(mark)
		return value
	}

	/// `a · b`.
	///
	/// - Throws: ``Raise`` when the product would be longer than
	///   ``maximumIntLimbs``.
	public mutating func intMultiply(_ a: Value, _ b: Value) throws(Raise) -> Value {
		if Value.bothInt(a, b) {
			let product = a.intValue.multipliedReportingOverflow(by: b.intValue)
			if !product.overflow {
				return .int(product.partialValue)
			}
			return makeInt(Int128(a.intValue) * Int128(b.intValue))
		}
		let mark = intWorkspace.mark()
		let x = intView(a)
		let y = intView(b)
		if x.count + y.count > maximumIntLimbs {
			intWorkspace.release(mark)
			throw numberTooLarge()
		}
		let product = IntArithmetic.multiply(x, y, &intWorkspace)
		let value = heap.makeInt(product)
		intWorkspace.releaseAndTrim(mark)
		return value
	}

	/// `-a`.
	public mutating func intNegate(_ a: Value) -> Value {
		let operand = Runtime.plainInteger(a)
		if operand.isInt {
			return makeInt(-Int128(operand.intValue))
		}
		let mark = intWorkspace.mark()
		let negated = IntArithmetic.negate(heap.bigIntView(operand), &intWorkspace)
		let value = heap.makeInt(negated)
		intWorkspace.release(mark)
		return value
	}

	/// `|a|`.
	public mutating func intAbsolute(_ a: Value) -> Value {
		let operand = Runtime.plainInteger(a)
		if operand.isInt {
			let number = operand.intValue
			if number != Int64.min {
				return .int(number < 0 ? -number : number)
			}
			return makeInt(magnitude: UInt128(number.magnitude), negative: false)
		}
		if !heap.bigIntView(operand).isNegative {
			return operand
		}
		let mark = intWorkspace.mark()
		let magnitude = IntArithmetic.absolute(heap.bigIntView(operand), &intWorkspace)
		let value = heap.makeInt(magnitude)
		intWorkspace.release(mark)
		return value
	}

	/// `a div b`: the quotient rounded toward negative infinity. The
	/// divisor is not zero; the caller reports a division by zero itself,
	/// with the wording of its operator.
	public mutating func intFloorDivide(_ a: Value, _ b: Value) -> Value {
		precondition(!intIsZero(b), "division by zero reached the integer arithmetic")
		if Value.bothInt(a, b) {
			let dividend = a.intValue
			let divisor = b.intValue
			if divisor == -1 {
				// The one quotient of two small numbers that can be big.
				return makeInt(-Int128(dividend))
			}
			let quotient = dividend / divisor
			// The hardware rounds toward zero; the floor differs when the
			// signs differ and something is left over.
			if dividend % divisor != 0 && (dividend < 0) != (divisor < 0) {
				return .int(quotient - 1)
			}
			return .int(quotient)
		}
		let mark = intWorkspace.mark()
		let x = intView(a)
		let y = intView(b)
		let division = IntArithmetic.floorDivide(x, y, &intWorkspace)
		let value = heap.makeInt(division.quotient)
		intWorkspace.releaseAndTrim(mark)
		return value
	}

	/// `a mod b`, which is also `a % b` for integers: the remainder of
	/// ``intFloorDivide(_:_:)``, with the sign of the divisor. The divisor
	/// is not zero.
	public mutating func intFloorRemainder(_ a: Value, _ b: Value) -> Value {
		precondition(!intIsZero(b), "division by zero reached the integer arithmetic")
		if Value.bothInt(a, b) {
			let divisor = b.intValue
			if divisor == -1 {
				return .int(0)
			}
			let remainder = a.intValue % divisor
			return .int(remainder != 0 && (remainder ^ divisor) < 0 ? remainder + divisor : remainder)
		}
		let mark = intWorkspace.mark()
		let x = intView(a)
		let y = intView(b)
		let division = IntArithmetic.floorDivide(x, y, &intWorkspace)
		let value = heap.makeInt(division.remainder)
		intWorkspace.releaseAndTrim(mark)
		return value
	}

	/// The greatest common divisor, never negative; `gcd(a, 0)` is `|a|`.
	public mutating func intGCD(_ a: Value, _ b: Value) -> Value {
		if Value.bothInt(a, b) {
			var x = a.intValue.magnitude
			var y = b.intValue.magnitude
			while y != 0 {
				let rest = x % y
				x = y
				y = rest
			}
			// Only gcd(-2^63, -2^63) and gcd(-2^63, 0) leave 64 bits.
			if x <= 0x7FFF_FFFF_FFFF_FFFF {
				return .int(Int64(bitPattern: x))
			}
			return makeInt(magnitude: UInt128(x), negative: false)
		}
		let mark = intWorkspace.mark()
		let x = intView(a)
		let y = intView(b)
		let divisor = IntArithmetic.gcd(x, y, &intWorkspace)
		let value = heap.makeInt(divisor)
		intWorkspace.releaseAndTrim(mark)
		return value
	}

	/// `base ** exponent` for an exponent that is not negative. A negative
	/// exponent does not give an `Int`; the caller turns it into the
	/// reciprocal of the positive power.
	///
	/// - Throws: ``Raise`` when the power would be longer than
	///   ``maximumIntLimbs``.
	public mutating func intPower(_ base: Value, _ exponent: Value) throws(Raise) -> Value {
		let radix = Runtime.plainInteger(base)
		// An exponent that is an object but fits 64 bits is an `Int` a
		// role was mixed into.
		let count = heap.plainInt(Runtime.plainInteger(exponent))
		precondition(intSign(count) >= 0, "a negative exponent reached the integer arithmetic")
		if radix.isInt && count.isInt, let small = IntArithmetic.smallPower(radix.intValue, count.intValue) {
			return .int(small)
		}
		let mark = intWorkspace.mark()
		let x = intView(radix)
		var power: IntView? = nil
		if count.isInt {
			power = IntArithmetic.power(x, UInt64(count.intValue), limit: maximumIntLimbs, &intWorkspace)
		} else if x.count == 0 {
			power = x
		} else if x.count == 1 && x.limbs[0] == 1 {
			// 1 and -1 are the only other bases whose power stays small
			// whatever the exponent.
			power = IntView(limbs: x.limbs, count: 1, isNegative: x.isNegative && intIsOdd(count))
		}
		guard let result = power else {
			intWorkspace.release(mark)
			throw numberTooLarge()
		}
		let value = heap.makeInt(result)
		intWorkspace.releaseAndTrim(mark)
		return value
	}

	// MARK: Bits

	/// `a +& b`, `a +| b` or `a +^ b`, with the meaning the operation has
	/// on two's complement numbers of unlimited width.
	public mutating func intBitwise(_ operation: BigIntKernel.BitOperation, _ a: Value, _ b: Value) -> Value {
		if Value.bothInt(a, b) {
			// 64-bit two's complement agrees with the unlimited one, and
			// the result of two 64-bit operands fits in 64 bits.
			switch operation {
			case .and: return .int(a.intValue & b.intValue)
			case .or: return .int(a.intValue | b.intValue)
			case .xor: return .int(a.intValue ^ b.intValue)
			}
		}
		let mark = intWorkspace.mark()
		let x = intView(a)
		let y = intView(b)
		let combined = IntArithmetic.bitwise(operation, x, y, &intWorkspace)
		let value = heap.makeInt(combined)
		intWorkspace.releaseAndTrim(mark)
		return value
	}

	/// `+^a`: every bit flipped, which is `-a - 1`.
	public mutating func intBitwiseNot(_ a: Value) -> Value {
		let operand = Runtime.plainInteger(a)
		if operand.isInt {
			return .int(~operand.intValue)
		}
		let mark = intWorkspace.mark()
		let flipped = IntArithmetic.bitwiseNot(heap.bigIntView(operand), &intWorkspace)
		let value = heap.makeInt(flipped)
		intWorkspace.release(mark)
		return value
	}

	/// `a +< count`: `a · 2^count`. A negative count shifts the other way.
	///
	/// - Throws: ``Raise`` when the count is not a small `Int` or the
	///   result would be longer than ``maximumIntLimbs``.
	public mutating func intShiftLeft(_ a: Value, _ count: Value) throws(Raise) -> Value {
		try intShift(a, count, leftward: true)
	}

	/// `a +> count`: `a` divided by `2^count` and rounded toward negative
	/// infinity, as a shift of a two's complement number does. A negative
	/// count shifts the other way.
	///
	/// - Throws: ``Raise`` when the count is not a small `Int` or the
	///   result would be longer than ``maximumIntLimbs``.
	public mutating func intShiftRight(_ a: Value, _ count: Value) throws(Raise) -> Value {
		try intShift(a, count, leftward: false)
	}

	mutating func intShift(_ a: Value, _ count: Value, leftward: Bool) throws(Raise) -> Value {
		let operand = Runtime.plainInteger(a)
		let amount = heap.plainInt(Runtime.plainInteger(count))
		guard amount.isInt else {
			throw cannotUnbox(amount)
		}
		let bits = amount.intValue.magnitude
		let left = amount.intValue < 0 ? !leftward : leftward
		if left {
			if intIsZero(operand) {
				return .int(0)
			}
			if operand.isInt && bits < 63 {
				let shifted = operand.intValue << Int64(bits)
				if shifted >> Int64(bits) == operand.intValue {
					return .int(shifted)
				}
			}
			let mark = intWorkspace.mark()
			let x = intView(operand)
			if bits / 64 >= UInt64(maximumIntLimbs) || x.count + Int(bits / 64) + 1 > maximumIntLimbs {
				intWorkspace.release(mark)
				throw numberTooLarge()
			}
			let shifted = IntArithmetic.shiftLeft(x, by: Int(bits), &intWorkspace)
			let value = heap.makeInt(shifted)
			intWorkspace.releaseAndTrim(mark)
			return value
		}
		if operand.isInt {
			if bits >= 64 {
				return .int(operand.intValue < 0 ? -1 : 0)
			}
			// The arithmetic shift of the hardware rounds down already.
			return .int(operand.intValue >> Int64(bits))
		}
		let x = heap.bigIntView(operand)
		if bits / 64 >= UInt64(x.count) {
			return .int(x.isNegative ? -1 : 0)
		}
		let mark = intWorkspace.mark()
		let shifted = IntArithmetic.shiftRight(x, by: Int(bits), &intWorkspace)
		let value = heap.makeInt(shifted)
		intWorkspace.releaseAndTrim(mark)
		return value
	}

	// MARK: Conversions

	/// The `Num` nearest to an `Int`, ties to even; an infinity for an
	/// `Int` beyond the range of `Num`.
	public func intToNum(_ a: Value) -> Double {
		if a.isInt {
			return Double(a.intValue)
		}
		if a.isBool {
			return a.boolValue ? 1 : 0
		}
		return IntArithmetic.toDouble(heap.bigIntView(a))
	}

	/// The `Num` nearest to the quotient of two `Int`s, computed on the
	/// integers and rounded once. This is the value of a `Rat` as a `Num`,
	/// and what a rational result becomes when its denominator outgrows a
	/// `Rat`.
	///
	/// A zero denominator gives `Inf`, `-Inf` or `NaN` by the sign of the
	/// numerator.
	public mutating func intRatioToNum(_ numerator: Value, _ denominator: Value) -> Double {
		if intIsZero(denominator) {
			let sign = intSign(numerator)
			return sign > 0 ? Double.infinity : (sign < 0 ? -Double.infinity : Double.nan)
		}
		if Value.bothInt(numerator, denominator) {
			// Both convert exactly while they stay within 53 bits, and
			// then the hardware division is the correctly rounded quotient.
			let exactLimit: UInt64 = 1 << 53
			if numerator.intValue.magnitude <= exactLimit && denominator.intValue.magnitude <= exactLimit {
				return Double(numerator.intValue) / Double(denominator.intValue)
			}
		}
		let mark = intWorkspace.mark()
		let x = intView(numerator)
		let y = intView(denominator)
		let quotient = IntArithmetic.ratioToDouble(x, y, &intWorkspace)
		intWorkspace.releaseAndTrim(mark)
		return quotient
	}

	/// The integer part of a `Num`, rounded toward zero, as an `Int` of
	/// whatever size it takes.
	///
	/// - Returns: The `Int`, or `nil` for a NaN or an infinity.
	public mutating func intFromNum(_ number: Double) -> Value? {
		if !number.isFinite {
			return nil
		}
		let whole = number.rounded(.towardZero)
		// 2^63 is exactly representable; every whole double below it in
		// magnitude fits in 64 bits.
		if whole >= -9_223_372_036_854_775_808.0 && whole < 9_223_372_036_854_775_808.0 {
			return .int(Int64(whole))
		}
		let mark = intWorkspace.mark()
		var value: Value? = nil
		if let view = IntArithmetic.fromDouble(whole, &intWorkspace) {
			value = heap.makeInt(view)
		}
		intWorkspace.release(mark)
		return value
	}

	/// The decimal text of an `Int` of either form: its `.Str`.
	public mutating func intDecimalString(_ a: Value) -> String {
		if a.isInt {
			return String(a.intValue)
		}
		if a.isBool {
			return a.boolValue ? "1" : "0"
		}
		let mark = intWorkspace.mark()
		let text = IntArithmetic.decimalString(heap.bigIntView(a), &intWorkspace)
		intWorkspace.releaseAndTrim(mark)
		return text
	}
}
