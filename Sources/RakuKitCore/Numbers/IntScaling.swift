// What the library needs of long integers beyond arithmetic: both results
// of one division, the positions of bits, a number as a fraction and a
// power of two (for logarithms of numbers no `Num` holds), and digits in
// any radix.

extension IntArithmetic {
	// MARK: A number as a fraction and a power of two

	// `top · 2^exponent` as a fraction from 0.5 up to 1 and a power of
	// two, where `top` is not zero and stands for a number that goes on
	// below it when `sticky` is set. The fraction is rounded once, to the
	// nearest `Num`, ties to even.
	static func scaled(_ top: UInt128, sticky: Bool, exponent: Int) -> (significand: Double, exponent: Int) {
		let length = 128 - top.leadingZeroBitCount
		let fraction = roundedDouble(top, sticky: sticky, exponent: -length)
		if fraction >= 1 {
			// Rounded up to the next power of two.
			return (0.5, exponent + length + 1)
		}
		return (fraction, exponent + length)
	}

	/// The magnitude of an integer as `significand · 2^exponent` with the
	/// significand from 0.5 up to, but not including, 1: the nearest
	/// `Num` to the exact fraction. Zero gives `(0, 0)`.
	///
	/// Unlike ``toDouble(_:)`` this has no largest number: the exponent
	/// is an integer of its own.
	public static func scaledDouble(_ a: IntView) -> (significand: Double, exponent: Int) {
		if a.count == 0 {
			return (0, 0)
		}
		if a.count == 1 {
			return scaled(UInt128(a.limbs[0]), sticky: false, exponent: 0)
		}
		let top = (UInt128(a.limbs[a.count - 1]) << 64) | UInt128(a.limbs[a.count - 2])
		var sticky = false
		var index = a.count - 3
		while index >= 0 {
			if a.limbs[index] != 0 {
				sticky = true
				break
			}
			index -= 1
		}
		return scaled(top, sticky: sticky, exponent: 64 * (a.count - 2))
	}

	/// The magnitude of the quotient `a / b` as `significand · 2^exponent`
	/// with the significand from 0.5 up to, but not including, 1; `b` is
	/// not zero. A zero dividend gives `(0, 0)`.
	///
	/// The quotient is computed on the integers, with more bits than a
	/// `Num` holds, and rounded once.
	public static func scaledRatio(_ a: IntView, _ b: IntView, _ arena: inout LimbArena) -> (significand: Double, exponent: Int) {
		precondition(b.count > 0, "division by zero reached the arithmetic")
		if a.count == 0 {
			return (0, 0)
		}
		let mark = arena.mark()
		// Scale so that the integer quotient has 66 or 67 bits.
		let shift = 66 - (BigIntKernel.bitLength(a.limbs, a.count) - BigIntKernel.bitLength(b.limbs, b.count))
		var dividend = a.limbs
		var dividendCount = a.count
		var divisor = b.limbs
		var divisorCount = b.count
		if shift > 0 {
			let scaledLimbs = arena.take(a.count + shift / 64 + 1)
			BigIntKernel.shiftLeft(scaledLimbs, a.limbs, a.count, shift)
			dividend = UnsafePointer(scaledLimbs)
			dividendCount = BigIntKernel.significantCount(scaledLimbs, a.count + shift / 64 + 1)
		} else if shift < 0 {
			let scaledLimbs = arena.take(b.count + (-shift) / 64 + 1)
			BigIntKernel.shiftLeft(scaledLimbs, b.limbs, b.count, -shift)
			divisor = UnsafePointer(scaledLimbs)
			divisorCount = BigIntKernel.significantCount(scaledLimbs, b.count + (-shift) / 64 + 1)
		}
		let quotient = arena.take((dividendCount > divisorCount ? dividendCount - divisorCount : 0) + 2)
		let remainder = arena.take(divisorCount)
		let counts = divideMagnitudes(quotient, remainder, dividend, dividendCount, divisor, divisorCount, &arena)
		precondition(counts.quotient >= 1 && counts.quotient <= 2, "the scaled quotient is not as long as planned")
		var top = UInt128(quotient[0])
		if counts.quotient > 1 {
			top |= UInt128(quotient[1]) << 64
		}
		let result = scaled(top, sticky: counts.remainder > 0, exponent: -shift)
		arena.release(mark)
		return result
	}

	// MARK: Digits

	/// The digits of the magnitude of an integer in a radix from 2 to 36,
	/// letters in upper case, without a sign; `0` for zero.
	///
	/// The number is divided by the largest power of the radix a limb
	/// holds, again and again, and each remainder gives that many digits.
	public static func digits(_ a: IntView, radix: Int, _ arena: inout LimbArena) -> String {
		precondition(radix >= 2 && radix <= 36, "radix out of range")
		if a.count == 0 {
			return "0"
		}
		let base = UInt64(radix)
		// The largest power of the radix below 2^64, and its exponent.
		var chunk = base
		var chunkDigits = 1
		while true {
			let grown = chunk.multipliedReportingOverflow(by: base)
			if grown.overflow {
				break
			}
			chunk = grown.partialValue
			chunkDigits += 1
		}
		let mark = arena.mark()
		let work = arena.take(a.count)
		var count = a.count
		var index = 0
		while index < count {
			work[index] = a.limbs[index]
			index += 1
		}
		// The digits from the last to the first.
		var reversed: [UInt8] = []
		reversed.reserveCapacity(a.count * 64 / (63 - base.leadingZeroBitCount) + chunkDigits)
		while count > 0 {
			var rest = BigIntKernel.divideByLimb(work, UnsafePointer(work), count, chunk)
			count = BigIntKernel.significantCount(work, count)
			// Every piece but the top one has all its digits, zeros
			// included.
			var written = 0
			while written < chunkDigits && (count > 0 || rest > 0) {
				let digit = UInt8(truncatingIfNeeded: rest % base)
				reversed.append(digit < 10 ? 48 + digit : 55 + digit)
				rest /= base
				written += 1
			}
		}
		arena.release(mark)
		reversed.reverse()
		return String(decoding: reversed, as: UTF8.self)
	}
}

extension Runtime {
	// MARK: Division with remainder

	/// `a div b` and `a mod b` from one division: the quotient rounded
	/// toward negative infinity and the remainder with the sign of the
	/// divisor. The divisor is not zero.
	///
	/// - Returns: Two `Int`s. **Neither is rooted**: both have to be
	///   rooted, or used up, before the next allocation.
	public mutating func intDivideWithRemainder(_ a: Value, _ b: Value) -> (quotient: Value, remainder: Value) {
		let dividendValue = Runtime.plainInteger(a)
		let divisorValue = Runtime.plainInteger(b)
		if Value.bothInt(dividendValue, divisorValue) {
			let dividend = dividendValue.intValue
			let divisor = divisorValue.intValue
			precondition(divisor != 0, "division by zero reached the integer arithmetic")
			if divisor == -1 {
				// The one quotient of two small numbers that can be big.
				return (makeInt(-Int128(dividend)), .int(0))
			}
			var quotient = dividend / divisor
			var remainder = dividend % divisor
			if remainder != 0 && (remainder ^ divisor) < 0 {
				quotient -= 1
				remainder += divisor
			}
			return (.int(quotient), .int(remainder))
		}
		let mark = intWorkspace.mark()
		let x = intView(dividendValue)
		let y = intView(divisorValue)
		let division = IntArithmetic.floorDivide(x, y, &intWorkspace)
		// The operands are read for the last time above; both results lie
		// in the workspace, and the first has to survive the making of
		// the second.
		let scope = heap.openScope()
		let quotient = heap.keep(heap.makeInt(division.quotient))
		let remainder = heap.makeInt(division.remainder)
		heap.closeScope(scope)
		intWorkspace.releaseAndTrim(mark)
		return (quotient, remainder)
	}

	// MARK: Bits

	/// The number of bits of the magnitude of an `Int`: 0 for zero, 1 for
	/// 1 and -1, 3 for 4.
	public mutating func intBitLength(_ a: Value) -> Int {
		let operand = Runtime.plainInteger(a)
		if operand.isInt {
			return 64 - operand.intValue.magnitude.leadingZeroBitCount
		}
		let view = heap.bigIntView(operand)
		return BigIntKernel.bitLength(view.limbs, view.count)
	}

	/// The number of zero bits at the low end of an `Int`, which is the
	/// same for a number and its negation; `nil` for zero.
	public mutating func intTrailingZeroBits(_ a: Value) -> Int? {
		let operand = Runtime.plainInteger(a)
		if operand.isInt {
			return operand.intValue == 0 ? nil : operand.intValue.magnitude.trailingZeroBitCount
		}
		let view = heap.bigIntView(operand)
		var index = 0
		while index < view.count {
			if view.limbs[index] != 0 {
				return index * 64 + view.limbs[index].trailingZeroBitCount
			}
			index += 1
		}
		return nil
	}

	// MARK: A number as a fraction and a power of two

	/// The magnitude of an `Int` as `significand · 2^exponent`, the
	/// significand from 0.5 up to, but not including, 1 and rounded once;
	/// `(0, 0)` for zero. For the logarithm of a number beyond the range
	/// of `Num`: `log(significand) + exponent · log(2)`.
	public mutating func intScaledNum(_ a: Value) -> (significand: Double, exponent: Int) {
		let mark = intWorkspace.mark()
		let view = intView(Runtime.plainInteger(a))
		let result = IntArithmetic.scaledDouble(view)
		intWorkspace.release(mark)
		return result
	}

	/// The magnitude of the quotient of two `Int`s as
	/// `significand · 2^exponent`, as ``intScaledNum(_:)`` gives it for
	/// one; the denominator is not zero. For the logarithm of a rational
	/// whose parts are beyond the range of `Num`.
	public mutating func intRatioScaledNum(_ numerator: Value, _ denominator: Value) -> (significand: Double, exponent: Int) {
		let mark = intWorkspace.mark()
		let x = intView(Runtime.plainInteger(numerator))
		let y = intView(Runtime.plainInteger(denominator))
		let result = IntArithmetic.scaledRatio(x, y, &intWorkspace)
		intWorkspace.releaseAndTrim(mark)
		return result
	}

	// MARK: Digits

	/// The digits of the magnitude of an `Int` in a radix from 2 to 36,
	/// letters in upper case, without a sign.
	public mutating func intDigits(_ a: Value, radix: Int) -> String {
		let mark = intWorkspace.mark()
		let view = intView(Runtime.plainInteger(a))
		let text = IntArithmetic.digits(view, radix: radix, &intWorkspace)
		intWorkspace.releaseAndTrim(mark)
		return text
	}
}
