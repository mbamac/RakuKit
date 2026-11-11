// Signed integer arithmetic of any size, on sign-and-magnitude views.
//
// This layer sits between the kernels, which know only magnitudes, and the
// runtime, which knows values. It decides signs, sizes the buffers, takes
// them from a limb arena and calls the kernels. It never touches the object
// heap, so nothing here can start a collection.

/// An integer as the arithmetic sees it: a sign and a normalized magnitude
/// in memory somebody else owns.
///
/// A view of a small `Int` points at a limb in a limb arena; a view of a
/// big `Int` points into the object's heap cell. Either way the view is
/// valid only while that memory is: until the arena mark is released, or
/// until the next allocation on the object heap that the object is not
/// rooted for.
public struct IntView: BitwiseCopyable {
	/// The limbs of the magnitude, least significant first.
	public let limbs: UnsafePointer<UInt64>
	/// Number of limbs; the top one is not zero. Zero has no limbs.
	public let count: Int
	/// True for a number below zero. Zero is never negative.
	public let isNegative: Bool

	/// Creates a view. The caller guarantees the invariants above.
	public init(limbs: UnsafePointer<UInt64>, count: Int, isNegative: Bool) {
		self.limbs = limbs
		self.count = count
		self.isNegative = isNegative
	}

	/// True for zero.
	public var isZero: Bool { count == 0 }
}

/// Integer arithmetic on ``IntView``s.
///
/// Every function that returns a view returns it in memory taken from the
/// arena it was given, never in the memory of an operand, and normalized.
/// The caller brackets a computation with ``LimbArena/mark()`` and
/// ``LimbArena/release(_:)`` and copies the result out in between.
public enum IntArithmetic {
	// MARK: Views

	/// A view of a 64-bit integer.
	public static func view(of value: Int64, _ arena: inout LimbArena) -> IntView {
		let limbs = arena.take(1)
		limbs[0] = value.magnitude
		return IntView(limbs: UnsafePointer(limbs), count: value == 0 ? 0 : 1, isNegative: value < 0)
	}

	/// A view of a 128-bit magnitude with a sign.
	public static func view(magnitude: UInt128, negative: Bool, _ arena: inout LimbArena) -> IntView {
		let limbs = arena.take(2)
		limbs[0] = UInt64(truncatingIfNeeded: magnitude)
		limbs[1] = UInt64(truncatingIfNeeded: magnitude >> 64)
		return finished(limbs, 2, negative: negative)
	}

	/// A view of limbs given as an array, which need not be normalized.
	public static func view(copying source: [UInt64], negative: Bool, _ arena: inout LimbArena) -> IntView {
		let limbs = arena.take(source.count < 1 ? 1 : source.count)
		var index = 0
		while index < source.count {
			limbs[index] = source[index]
			index += 1
		}
		return finished(limbs, source.count, negative: negative)
	}

	// The view of a freshly computed magnitude: zero limbs on top dropped,
	// and no sign on zero.
	static func finished(_ limbs: UnsafeMutablePointer<UInt64>, _ count: Int, negative: Bool) -> IntView {
		let significant = BigIntKernel.significantCount(limbs, count)
		return IntView(limbs: UnsafePointer(limbs), count: significant, isNegative: negative && significant > 0)
	}

	static func zero(_ arena: inout LimbArena) -> IntView {
		IntView(limbs: UnsafePointer(arena.take(1)), count: 0, isNegative: false)
	}

	// A copy of a number in the arena, with the sign given.
	static func copy(_ a: IntView, negative: Bool, _ arena: inout LimbArena) -> IntView {
		let limbs = arena.take(a.count < 1 ? 1 : a.count)
		var index = 0
		while index < a.count {
			limbs[index] = a.limbs[index]
			index += 1
		}
		return IntView(limbs: UnsafePointer(limbs), count: a.count, isNegative: negative && a.count > 0)
	}

	// MARK: Order

	/// Compares two integers.
	///
	/// - Returns: -1, 0 or 1 as `a` is less than, equal to or greater than
	///   `b`.
	public static func compare(_ a: IntView, _ b: IntView) -> Int {
		if a.isNegative != b.isNegative {
			return a.isNegative ? -1 : 1
		}
		let order = BigIntKernel.compare(a.limbs, a.count, b.limbs, b.count)
		return a.isNegative ? -order : order
	}

	// MARK: Addition, subtraction, negation

	/// `a + b`.
	public static func add(_ a: IntView, _ b: IntView, _ arena: inout LimbArena) -> IntView {
		sum(a, b, bNegative: b.isNegative, &arena)
	}

	/// `a - b`.
	public static func subtract(_ a: IntView, _ b: IntView, _ arena: inout LimbArena) -> IntView {
		sum(a, b, bNegative: !b.isNegative, &arena)
	}

	/// `-a`.
	public static func negate(_ a: IntView, _ arena: inout LimbArena) -> IntView {
		copy(a, negative: !a.isNegative, &arena)
	}

	/// `|a|`.
	public static func absolute(_ a: IntView, _ arena: inout LimbArena) -> IntView {
		copy(a, negative: false, &arena)
	}

	// `a + b` with the sign of `b` given separately, so that subtraction
	// needs no negated copy.
	static func sum(_ a: IntView, _ b: IntView, bNegative: Bool, _ arena: inout LimbArena) -> IntView {
		if b.count == 0 {
			return copy(a, negative: a.isNegative, &arena)
		}
		if a.count == 0 {
			return copy(b, negative: bNegative, &arena)
		}
		if a.isNegative == bNegative {
			let longer = a.count >= b.count ? a : b
			let shorter = a.count >= b.count ? b : a
			let limbs = arena.take(longer.count + 1)
			limbs[longer.count] = BigIntKernel.add(limbs, longer.limbs, longer.count, shorter.limbs, shorter.count)
			return finished(limbs, longer.count + 1, negative: a.isNegative)
		}
		// Opposite signs: the smaller magnitude is taken from the larger,
		// and the larger one gives the sign.
		let order = BigIntKernel.compare(a.limbs, a.count, b.limbs, b.count)
		if order == 0 {
			return zero(&arena)
		}
		let larger = order > 0 ? a : b
		let smaller = order > 0 ? b : a
		let limbs = arena.take(larger.count)
		_ = BigIntKernel.subtract(limbs, larger.limbs, larger.count, smaller.limbs, smaller.count)
		return finished(limbs, larger.count, negative: order > 0 ? a.isNegative : bNegative)
	}

	// MARK: Multiplication

	/// `a · b`.
	///
	/// - Parameter karatsubaThreshold: The operand length from which the
	///   splitting multiplication is used; tests pass a small value to
	///   force it, or `Int.max` to force the quadratic loop.
	public static func multiply(
		_ a: IntView,
		_ b: IntView,
		_ arena: inout LimbArena,
		karatsubaThreshold: Int = BigIntKernel.karatsubaThreshold
	) -> IntView {
		if a.count == 0 || b.count == 0 {
			return zero(&arena)
		}
		let limbs = arena.take(a.count + b.count)
		multiplyMagnitudes(limbs, a.limbs, a.count, b.limbs, b.count, &arena, karatsubaThreshold)
		return finished(limbs, a.count + b.count, negative: a.isNegative != b.isNegative)
	}

	// `r[0 ..< an + bn] = a · b` for operands in either order; the scratch
	// comes from the arena and goes back before returning.
	static func multiplyMagnitudes(
		_ r: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>, _ an: Int,
		_ b: UnsafePointer<UInt64>, _ bn: Int,
		_ arena: inout LimbArena,
		_ threshold: Int
	) {
		let mark = arena.mark()
		if an >= bn {
			let scratch = arena.take(BigIntKernel.multiplyScratchLimbs(an, bn, threshold: threshold))
			BigIntKernel.multiply(r, a, an, b, bn, scratch, threshold: threshold)
		} else {
			let scratch = arena.take(BigIntKernel.multiplyScratchLimbs(bn, an, threshold: threshold))
			BigIntKernel.multiply(r, b, bn, a, an, scratch, threshold: threshold)
		}
		arena.release(mark)
	}

	// MARK: Division

	// Divides magnitudes. `quotient` has room for `max(an - bn + 1, 1)`
	// limbs and `remainder` for `bn`; returns how many of each are
	// significant.
	static func divideMagnitudes(
		_ quotient: UnsafeMutablePointer<UInt64>,
		_ remainder: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>, _ an: Int,
		_ b: UnsafePointer<UInt64>, _ bn: Int,
		_ arena: inout LimbArena
	) -> (quotient: Int, remainder: Int) {
		if BigIntKernel.compare(a, an, b, bn) < 0 {
			var index = 0
			while index < an {
				remainder[index] = a[index]
				index += 1
			}
			return (0, an)
		}
		if bn == 1 {
			let rest = BigIntKernel.divideByLimb(quotient, a, an, b[0])
			remainder[0] = rest
			return (BigIntKernel.significantCount(quotient, an), rest == 0 ? 0 : 1)
		}
		let mark = arena.mark()
		let scratch = arena.take(BigIntKernel.divideScratchLimbs(an, bn))
		BigIntKernel.divide(quotient, remainder, a, an, b, bn, scratch)
		arena.release(mark)
		return (BigIntKernel.significantCount(quotient, an - bn + 1), BigIntKernel.significantCount(remainder, bn))
	}

	/// Division rounded toward negative infinity, and its remainder, which
	/// has the sign of the divisor: `a = quotient · b + remainder`. The
	/// divisor is not zero.
	public static func floorDivide(_ a: IntView, _ b: IntView, _ arena: inout LimbArena) -> (quotient: IntView, remainder: IntView) {
		precondition(b.count > 0, "division by zero reached the arithmetic")
		let quotientLimbs = arena.take((a.count > b.count ? a.count - b.count : 0) + 2)
		let remainderLimbs = arena.take(b.count)
		let counts = divideMagnitudes(quotientLimbs, remainderLimbs, a.limbs, a.count, b.limbs, b.count, &arena)
		var quotientCount = counts.quotient
		var remainderCount = counts.remainder
		let negative = a.isNegative != b.isNegative
		if negative && remainderCount > 0 {
			// The magnitudes were divided toward zero. With opposite signs
			// and something left over, the floor lies one further from zero
			// and the remainder is what is missing to the next multiple.
			quotientLimbs[quotientCount] = BigIntKernel.addLimb(quotientLimbs, quotientLimbs, quotientCount, 1)
			quotientCount += 1
			_ = BigIntKernel.subtract(remainderLimbs, b.limbs, b.count, remainderLimbs, remainderCount)
			remainderCount = b.count
		}
		return (
			finished(quotientLimbs, quotientCount, negative: negative),
			finished(remainderLimbs, remainderCount, negative: b.isNegative)
		)
	}

	// MARK: Bits

	/// A bitwise operation with two's complement meaning.
	public static func bitwise(_ operation: BigIntKernel.BitOperation, _ a: IntView, _ b: IntView, _ arena: inout LimbArena) -> IntView {
		let count = a.count > b.count ? a.count : b.count
		let limbs = arena.take(count + 1)
		let negative = BigIntKernel.bitwise(operation, limbs, a.limbs, a.count, a.isNegative, b.limbs, b.count, b.isNegative)
		return finished(limbs, count + 1, negative: negative)
	}

	/// The bitwise negation: `-a - 1`.
	public static func bitwiseNot(_ a: IntView, _ arena: inout LimbArena) -> IntView {
		let limbs = arena.take(a.count + 1)
		if a.isNegative {
			// -a - 1 = |a| - 1, not negative.
			_ = BigIntKernel.subtractLimb(limbs, a.limbs, a.count, 1)
			return finished(limbs, a.count, negative: false)
		}
		limbs[a.count] = BigIntKernel.addLimb(limbs, a.limbs, a.count, 1)
		return finished(limbs, a.count + 1, negative: true)
	}

	/// `a · 2^bits` for a non-negative bit count.
	public static func shiftLeft(_ a: IntView, by bits: Int, _ arena: inout LimbArena) -> IntView {
		precondition(bits >= 0, "negative shift count reached the arithmetic")
		if a.count == 0 {
			return zero(&arena)
		}
		let count = a.count + bits / 64 + 1
		let limbs = arena.take(count)
		BigIntKernel.shiftLeft(limbs, a.limbs, a.count, bits)
		return finished(limbs, count, negative: a.isNegative)
	}

	/// `⌊a / 2^bits⌋` for a non-negative bit count: the shift of a two's
	/// complement number, which rounds toward negative infinity.
	public static func shiftRight(_ a: IntView, by bits: Int, _ arena: inout LimbArena) -> IntView {
		precondition(bits >= 0, "negative shift count reached the arithmetic")
		if bits / 64 >= a.count {
			// Everything is shifted out: 0, or -1 for a negative number.
			return view(of: a.isNegative ? -1 : 0, &arena)
		}
		let count = a.count - bits / 64
		let limbs = arena.take(count + 1)
		let inexact = BigIntKernel.shiftRight(limbs, a.limbs, a.count, bits)
		var used = count
		if a.isNegative && inexact {
			// The magnitude was rounded toward zero; the floor of a
			// negative number lies one further away.
			limbs[count] = BigIntKernel.addLimb(limbs, limbs, count, 1)
			used = count + 1
		}
		return finished(limbs, used, negative: a.isNegative)
	}

	// MARK: Greatest common divisor

	/// The greatest common divisor, never negative; `gcd(a, 0) = |a|`.
	///
	/// Euclid's algorithm: the pair is replaced by the smaller number and
	/// the remainder until the remainder is zero. Once both numbers fit in
	/// a limb the rest runs on machine words.
	public static func gcd(_ a: IntView, _ b: IntView, _ arena: inout LimbArena) -> IntView {
		if a.count == 0 {
			return copy(b, negative: false, &arena)
		}
		if b.count == 0 {
			return copy(a, negative: false, &arena)
		}
		let capacity = (a.count > b.count ? a.count : b.count) + 1
		var u = arena.take(capacity)
		var v = arena.take(capacity)
		var w = arena.take(capacity)
		let quotient = arena.take(capacity)
		let scratch = arena.take(2 * capacity + 1)
		var index = 0
		while index < a.count {
			u[index] = a.limbs[index]
			index += 1
		}
		index = 0
		while index < b.count {
			v[index] = b.limbs[index]
			index += 1
		}
		var un = a.count
		var vn = b.count
		while vn > 0 {
			if un == 1 && vn == 1 {
				var x = u[0]
				var y = v[0]
				while y != 0 {
					let rest = x % y
					x = y
					y = rest
				}
				u[0] = x
				break
			}
			if BigIntKernel.compare(u, un, v, vn) < 0 {
				swap(&u, &v)
				swap(&un, &vn)
				continue
			}
			let wn: Int
			if vn == 1 {
				let rest = BigIntKernel.divideByLimb(quotient, u, un, v[0])
				w[0] = rest
				wn = rest == 0 ? 0 : 1
			} else {
				BigIntKernel.divide(quotient, w, u, un, v, vn, scratch)
				wn = BigIntKernel.significantCount(w, vn)
			}
			// (u, v) becomes (v, u mod v); the old u is the next spare.
			let spare = u
			u = v
			v = w
			w = spare
			un = vn
			vn = wn
		}
		return IntView(limbs: UnsafePointer(u), count: un, isNegative: false)
	}

	// MARK: Power

	/// `a ** exponent` by repeated squaring.
	///
	/// - Parameters:
	///   - limit: The longest result, in limbs, the caller accepts.
	///   - karatsubaThreshold: See ``multiply(_:_:_:karatsubaThreshold:)``.
	/// - Returns: The power, or `nil` when it would be longer than `limit`.
	public static func power(
		_ a: IntView,
		_ exponent: UInt64,
		limit: Int,
		_ arena: inout LimbArena,
		karatsubaThreshold: Int = BigIntKernel.karatsubaThreshold
	) -> IntView? {
		if exponent == 0 {
			return view(of: 1, &arena)
		}
		if a.count == 0 {
			return zero(&arena)
		}
		let negative = a.isNegative && exponent & 1 == 1
		if a.count == 1 && a.limbs[0] == 1 {
			return copy(a, negative: negative, &arena)
		}
		// The result has at most bits(a) · exponent bits; both buffers are
		// sized for that, with room for the limb a product can have on top.
		let bits = UInt64(BigIntKernel.bitLength(a.limbs, a.count))
		let resultBits = bits.multipliedReportingOverflow(by: exponent)
		if resultBits.overflow || resultBits.partialValue / 64 + 2 > UInt64(limit < 0 ? 0 : limit) {
			return nil
		}
		let capacity = Int(resultBits.partialValue / 64) + 2
		var accumulator = arena.take(capacity)
		var spare = arena.take(capacity)
		var index = 0
		while index < a.count {
			accumulator[index] = a.limbs[index]
			index += 1
		}
		var count = a.count
		// From the bit below the top one down: square, and multiply by the
		// base where the exponent has a one. Every intermediate value is a
		// power of the base no higher than the result, so it fits.
		var bit = 62 - exponent.leadingZeroBitCount
		while bit >= 0 {
			multiplyMagnitudes(spare, accumulator, count, accumulator, count, &arena, karatsubaThreshold)
			count = BigIntKernel.significantCount(spare, 2 * count)
			swap(&accumulator, &spare)
			if (exponent >> UInt64(bit)) & 1 == 1 {
				multiplyMagnitudes(spare, accumulator, count, a.limbs, a.count, &arena, karatsubaThreshold)
				count = BigIntKernel.significantCount(spare, count + a.count)
				swap(&accumulator, &spare)
			}
			bit -= 1
		}
		return IntView(limbs: UnsafePointer(accumulator), count: count, isNegative: negative)
	}

	/// `base ** exponent` for 64-bit operands and a non-negative exponent,
	/// or `nil` when the result does not fit in 64 bits.
	public static func smallPower(_ base: Int64, _ exponent: Int64) -> Int64? {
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
			// The square is computed only while it is still needed, and
			// then the result is at least as large in magnitude, so an
			// overflow here means an overflow of the result.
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

	// MARK: Floating point

	// The double nearest to `(significand + ε) · 2^exponent`, where ε is a
	// fraction that is zero unless `sticky` is set. Ties go to the even
	// neighbour; a value too large is infinity. A zero significand has to
	// mean a value below half of the smallest double.
	static func roundedDouble(_ significand: UInt128, sticky: Bool, exponent: Int) -> Double {
		if significand == 0 {
			return 0
		}
		let length = 128 - significand.leadingZeroBitCount
		// The exponent of the leading bit decides how many bits the double
		// has for this value: 53, or fewer below the normal range, where
		// the spacing of doubles stops shrinking.
		let leading = length - 1 + exponent
		if leading >= 1024 {
			return Double.infinity
		}
		let precision = leading >= -1022 ? 53 : leading + 1075
		if precision < 0 {
			return 0
		}
		let drop = length - precision
		if drop <= 0 {
			return Double(sign: .plus, exponent: exponent, significand: Double(UInt64(truncatingIfNeeded: significand)))
		}
		var kept = drop >= 128 ? 0 : significand >> UInt128(drop)
		let half = (significand >> UInt128(drop - 1)) & 1 == 1
		let below = sticky || (significand & ((UInt128(1) << UInt128(drop - 1)) - 1)) != 0
		if half && (below || kept & 1 == 1) {
			kept += 1
		}
		// At most 53 bits are left, so the conversion is exact, and so is
		// the scaling unless it overflows to infinity.
		return Double(sign: .plus, exponent: exponent + drop, significand: Double(UInt64(truncatingIfNeeded: kept)))
	}

	/// The `Num` nearest to an integer: the top bits of the magnitude with
	/// everything below them folded into one sticky bit, rounded to even.
	/// An integer beyond the range of `Num` gives an infinity.
	public static func toDouble(_ a: IntView) -> Double {
		if a.count == 0 {
			return 0
		}
		let magnitude: Double
		if a.count == 1 {
			magnitude = Double(a.limbs[0])
		} else {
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
			magnitude = roundedDouble(top, sticky: sticky, exponent: 64 * (a.count - 2))
		}
		return a.isNegative ? -magnitude : magnitude
	}

	/// The `Num` nearest to the quotient `a / b` of two integers, `b` not
	/// zero.
	///
	/// The quotient is computed on the integers themselves, scaled so that
	/// it carries more bits than a `Num` holds, and rounded once.
	/// Converting both integers first would round twice, and would turn a
	/// quotient of two integers beyond the range of `Num` into `NaN`.
	public static func ratioToDouble(_ a: IntView, _ b: IntView, _ arena: inout LimbArena) -> Double {
		precondition(b.count > 0, "division by zero reached the arithmetic")
		if a.count == 0 {
			return 0
		}
		let mark = arena.mark()
		// Scale the dividend so that the integer quotient has 66 or 67
		// bits. The scale is capped where the quotient is already counted
		// in units of a quarter of the smallest double: more bits could not
		// change the rounding.
		var shift = 66 - (BigIntKernel.bitLength(a.limbs, a.count) - BigIntKernel.bitLength(b.limbs, b.count))
		if shift > 1076 {
			shift = 1076
		}
		var dividend = a.limbs
		var dividendCount = a.count
		var divisor = b.limbs
		var divisorCount = b.count
		if shift > 0 {
			let scaled = arena.take(a.count + shift / 64 + 1)
			BigIntKernel.shiftLeft(scaled, a.limbs, a.count, shift)
			dividend = UnsafePointer(scaled)
			dividendCount = BigIntKernel.significantCount(scaled, a.count + shift / 64 + 1)
		} else if shift < 0 {
			// A dividend with bits to spare: scaling the divisor up instead
			// divides by the same power of two without losing the low bits.
			let scaled = arena.take(b.count + (-shift) / 64 + 1)
			BigIntKernel.shiftLeft(scaled, b.limbs, b.count, -shift)
			divisor = UnsafePointer(scaled)
			divisorCount = BigIntKernel.significantCount(scaled, b.count + (-shift) / 64 + 1)
		}
		let quotient = arena.take((dividendCount > divisorCount ? dividendCount - divisorCount : 0) + 2)
		let remainder = arena.take(divisorCount)
		let counts = divideMagnitudes(quotient, remainder, dividend, dividendCount, divisor, divisorCount, &arena)
		var significand: UInt128 = 0
		if counts.quotient > 0 {
			significand = UInt128(quotient[0])
		}
		if counts.quotient > 1 {
			significand |= UInt128(quotient[1]) << 64
		}
		precondition(counts.quotient <= 2, "the scaled quotient is longer than planned")
		let magnitude = roundedDouble(significand, sticky: counts.remainder > 0, exponent: -shift)
		arena.release(mark)
		return a.isNegative != b.isNegative ? -magnitude : magnitude
	}

	/// The integer part of a `Num` (rounded toward zero), of any size.
	///
	/// - Returns: The integer, or `nil` for a NaN or an infinity.
	public static func fromDouble(_ number: Double, _ arena: inout LimbArena) -> IntView? {
		if !number.isFinite {
			return nil
		}
		let whole = number.rounded(.towardZero)
		if whole == 0 {
			return zero(&arena)
		}
		// A nonzero whole number is normal: 53 bits of significand, the
		// implicit one included, times a power of two.
		let significand = whole.significandBitPattern | (UInt64(1) << 52)
		let exponent = Int(whole.exponent) - 52
		let limbs = arena.take(1)
		if exponent <= 0 {
			limbs[0] = significand >> UInt64(-exponent)
			return finished(limbs, 1, negative: whole < 0)
		}
		limbs[0] = significand
		let one = IntView(limbs: UnsafePointer(limbs), count: 1, isNegative: whole < 0)
		return shiftLeft(one, by: exponent, &arena)
	}

	// MARK: Text

	/// The decimal text of an integer.
	public static func decimalString(_ a: IntView, _ arena: inout LimbArena) -> String {
		if a.count == 0 {
			return "0"
		}
		let mark = arena.mark()
		let work = arena.take(a.count)
		var index = 0
		while index < a.count {
			work[index] = a.limbs[index]
			index += 1
		}
		let chunks = arena.take(BigIntKernel.decimalChunkCapacity(a.count))
		let chunkCount = BigIntKernel.decimalChunks(chunks, work, a.count)
		let negative = a.isNegative
		let digits = BigIntKernel.decimalChunkDigits
		let text = String(unsafeUninitializedCapacity: chunkCount * digits + 1) { buffer in
			var position = 0
			if negative {
				buffer[position] = 45
				position += 1
			}
			// The top piece without leading zeros.
			var top = chunks[chunkCount - 1]
			var width = 1
			var probe = top
			while probe >= 10 {
				probe /= 10
				width += 1
			}
			var place = position + width - 1
			while place >= position {
				buffer[place] = 48 + UInt8(truncatingIfNeeded: top % 10)
				top /= 10
				place -= 1
			}
			position += width
			// Every other piece is exactly 19 digits, zeros included.
			var chunk = chunkCount - 2
			while chunk >= 0 {
				var value = chunks[chunk]
				place = position + digits - 1
				while place >= position {
					buffer[place] = 48 + UInt8(truncatingIfNeeded: value % 10)
					value /= 10
					place -= 1
				}
				position += digits
				chunk -= 1
			}
			return position
		}
		arena.release(mark)
		return text
	}

	/// Reads an integer from digits.
	///
	/// - Parameters:
	///   - digits: Digit values, each below the radix, most significant
	///     first.
	///   - count: Number of digits; none gives zero.
	///   - radix: From 2 to 36.
	///   - negative: The sign of the number.
	public static func parse(
		digits: UnsafePointer<UInt8>,
		count: Int,
		radix: Int,
		negative: Bool,
		_ arena: inout LimbArena
	) -> IntView {
		precondition(radix >= 2 && radix <= 36, "radix out of range")
		let limbs = arena.take(BigIntKernel.parseCapacity(digitCount: count, radix: radix))
		let used = BigIntKernel.parse(limbs, digits, count, radix: radix)
		return IntView(limbs: UnsafePointer(limbs), count: used, isNegative: negative && used > 0)
	}
}
