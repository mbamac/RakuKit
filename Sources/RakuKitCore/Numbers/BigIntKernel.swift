// The arithmetic kernels of big integers: loops over limbs in raw memory.
//
// A magnitude is a run of 64-bit limbs, least significant first. The kernels
// know nothing about signs, objects or the heap: they read and write memory
// the caller owns and never allocate, so they can run on limbs that lie in
// heap cells without the collector getting a chance to move in.
//
// Every carry and borrow travels through a 128-bit intermediate. A chain of
// overflow-reporting 64-bit additions looks equivalent but compiles to
// branches on the carry, and on random limbs those branches are
// unpredictable.

/// Magnitude arithmetic on limbs in raw memory.
///
/// Conventions shared by all kernels:
///
/// - a magnitude is `count` limbs starting at a pointer, least significant
///   first; unless a kernel says otherwise its operands are *normalized*:
///   the most significant limb is not zero, and zero has no limbs;
/// - the caller provides the result memory and any scratch memory, with the
///   capacity each kernel documents;
/// - a result may overlap an operand only where the kernel says so.
public enum BigIntKernel {
	/// The operand length, in limbs, from which multiplication splits its
	/// operands instead of running the quadratic loop. A tuning constant:
	/// the kernels take the value as a parameter, and this is the default.
	public static let karatsubaThreshold = 40

	/// The shortest operand the splitting multiplication accepts, whatever
	/// threshold is asked for: below it the recursion would not shrink.
	public static let minimumKaratsubaLimbs = 8

	/// The largest power of ten that fits in a limb: 10^19. Decimal text is
	/// produced and read in pieces of this size.
	public static let decimalChunk: UInt64 = 10_000_000_000_000_000_000

	/// Number of decimal digits in one piece of ``decimalChunk``.
	public static let decimalChunkDigits = 19

	@inline(__always)
	static func lowHalf(_ wide: UInt128) -> UInt64 {
		UInt64(truncatingIfNeeded: wide)
	}

	@inline(__always)
	static func highHalf(_ wide: UInt128) -> UInt64 {
		UInt64(truncatingIfNeeded: wide &>> 64)
	}

	// MARK: Shape

	/// Number of limbs left after dropping zero limbs from the top.
	public static func significantCount(_ limbs: UnsafePointer<UInt64>, _ count: Int) -> Int {
		var remaining = count
		while remaining > 0 && limbs[remaining - 1] == 0 {
			remaining -= 1
		}
		return remaining
	}

	/// Number of bits of a normalized magnitude; 0 for zero.
	public static func bitLength(_ limbs: UnsafePointer<UInt64>, _ count: Int) -> Int {
		if count == 0 {
			return 0
		}
		return count * 64 - limbs[count - 1].leadingZeroBitCount
	}

	/// Compares two normalized magnitudes.
	///
	/// - Returns: -1, 0 or 1 as `a` is less than, equal to or greater than
	///   `b`.
	public static func compare(_ a: UnsafePointer<UInt64>, _ an: Int, _ b: UnsafePointer<UInt64>, _ bn: Int) -> Int {
		if an != bn {
			return an < bn ? -1 : 1
		}
		var index = an - 1
		while index >= 0 {
			let left = a[index]
			let right = b[index]
			if left != right {
				return left < right ? -1 : 1
			}
			index -= 1
		}
		return 0
	}

	// MARK: Addition and subtraction

	/// `r[0 ..< an] = a + b` for `an >= bn`. Operands need not be
	/// normalized. `r` may be `a` or `b`.
	///
	/// - Returns: The carry out of the top limb, 0 or 1.
	public static func add(
		_ r: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>, _ an: Int,
		_ b: UnsafePointer<UInt64>, _ bn: Int
	) -> UInt64 {
		assert(an >= bn, "the longer operand comes first")
		var carry: UInt128 = 0
		var index = 0
		while index < bn {
			let sum = UInt128(a[index]) &+ UInt128(b[index]) &+ carry
			r[index] = lowHalf(sum)
			carry = sum &>> 64
			index += 1
		}
		while index < an {
			let sum = UInt128(a[index]) &+ carry
			r[index] = lowHalf(sum)
			carry = sum &>> 64
			index += 1
		}
		return lowHalf(carry)
	}

	/// `r[0 ..< an] = a - b` for `an >= bn`. Operands need not be
	/// normalized. `r` may be `a` or `b`.
	///
	/// - Returns: The borrow out of the top limb: 1 when `a < b`, in which
	///   case `r` holds the difference modulo 2^(64·an).
	public static func subtract(
		_ r: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>, _ an: Int,
		_ b: UnsafePointer<UInt64>, _ bn: Int
	) -> UInt64 {
		assert(an >= bn, "the longer operand comes first")
		var borrow: UInt128 = 0
		var index = 0
		while index < bn {
			// A negative difference wraps, which sets every bit of the high
			// half; its lowest bit is the borrow.
			let difference = UInt128(a[index]) &- UInt128(b[index]) &- borrow
			r[index] = lowHalf(difference)
			borrow = (difference &>> 64) & 1
			index += 1
		}
		while index < an {
			let difference = UInt128(a[index]) &- borrow
			r[index] = lowHalf(difference)
			borrow = (difference &>> 64) & 1
			index += 1
		}
		return lowHalf(borrow)
	}

	/// `r[0 ..< an] = a + limb`. `r` may be `a`.
	///
	/// - Returns: The carry out of the top limb; `limb` itself when
	///   `an == 0`.
	public static func addLimb(_ r: UnsafeMutablePointer<UInt64>, _ a: UnsafePointer<UInt64>, _ an: Int, _ limb: UInt64) -> UInt64 {
		var carry = UInt128(limb)
		var index = 0
		while index < an {
			let sum = UInt128(a[index]) &+ carry
			r[index] = lowHalf(sum)
			carry = sum &>> 64
			index += 1
		}
		return lowHalf(carry)
	}

	/// `r[0 ..< an] = a - limb`. `r` may be `a`.
	///
	/// - Returns: The borrow out of the top limb, 0 or 1.
	public static func subtractLimb(_ r: UnsafeMutablePointer<UInt64>, _ a: UnsafePointer<UInt64>, _ an: Int, _ limb: UInt64) -> UInt64 {
		var borrow = UInt128(limb)
		var index = 0
		while index < an {
			let difference = UInt128(a[index]) &- borrow
			r[index] = lowHalf(difference)
			borrow = (difference &>> 64) & 1
			index += 1
		}
		return lowHalf(borrow)
	}

	// MARK: Multiplication by one limb

	/// `r[0 ..< an] = a · factor + addend`. `r` may be `a`.
	///
	/// - Returns: The limb that did not fit: the top limb of the product.
	public static func multiplyByLimb(
		_ r: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>, _ an: Int,
		_ factor: UInt64,
		adding addend: UInt64 = 0
	) -> UInt64 {
		var carry = addend
		var index = 0
		while index < an {
			// (2^64 - 1)^2 + (2^64 - 1) still fits in 128 bits.
			let product = UInt128(a[index]) &* UInt128(factor) &+ UInt128(carry)
			r[index] = lowHalf(product)
			carry = highHalf(product)
			index += 1
		}
		return carry
	}

	/// `r[0 ..< an] += a · factor`. `r` must not overlap `a`.
	///
	/// - Returns: The limb to add above `r[an - 1]`.
	public static func addProduct(
		_ r: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>, _ an: Int,
		_ factor: UInt64
	) -> UInt64 {
		var carry: UInt64 = 0
		var index = 0
		while index < an {
			// (2^64 - 1)^2 + 2·(2^64 - 1) is exactly 2^128 - 1.
			let product = UInt128(a[index]) &* UInt128(factor) &+ UInt128(r[index]) &+ UInt128(carry)
			r[index] = lowHalf(product)
			carry = highHalf(product)
			index += 1
		}
		return carry
	}

	/// `r[0 ..< an] -= a · factor`. `r` must not overlap `a`.
	///
	/// - Returns: The limb to subtract above `r[an - 1]`.
	public static func subtractProduct(
		_ r: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>, _ an: Int,
		_ factor: UInt64
	) -> UInt64 {
		var borrow: UInt64 = 0
		var index = 0
		while index < an {
			let product = UInt128(a[index]) &* UInt128(factor) &+ UInt128(borrow)
			let difference = UInt128(r[index]) &- UInt128(lowHalf(product))
			r[index] = lowHalf(difference)
			// The high half of the product is at most 2^64 - 2, so the
			// borrow of this limb fits on top of it.
			borrow = highHalf(product) &+ (highHalf(difference) & 1)
			index += 1
		}
		return borrow
	}

	// MARK: Multiplication

	/// `r[0 ..< an + bn] = a · b` by the quadratic loop. Operands need not
	/// be normalized. `r` must not overlap either operand.
	public static func multiplySchoolbook(
		_ r: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>, _ an: Int,
		_ b: UnsafePointer<UInt64>, _ bn: Int
	) {
		var index = 0
		while index < an {
			r[index] = 0
			index += 1
		}
		var row = 0
		while row < bn {
			// The limb above the row has not been written yet, so the carry
			// is stored, not added.
			r[row + an] = addProduct(r + row, a, an, b[row])
			row += 1
		}
	}

	// The operand length from which the splitting multiplication recurses.
	@inline(__always)
	static func recursionCutoff(_ threshold: Int) -> Int {
		threshold < minimumKaratsubaLimbs ? minimumKaratsubaLimbs : threshold
	}

	/// Scratch limbs ``multiplyKaratsuba(_:_:_:_:_:threshold:)`` needs for
	/// operands of `n` limbs.
	public static func karatsubaScratchLimbs(_ n: Int, threshold: Int = karatsubaThreshold) -> Int {
		let cutoff = recursionCutoff(threshold)
		var total = 0
		var size = n
		// Mirrors the recursion: each level keeps two sums and their
		// product, and recurses on the longest of its three products.
		while size >= cutoff {
			let sumCount = size - size / 2 + 1
			total += 4 * sumCount
			size = sumCount
		}
		return total
	}

	/// `r[0 ..< 2n] = a · b` for two operands of `n` limbs each, splitting
	/// the operands in halves while they are at least `threshold` limbs
	/// long (three half-size products instead of four). Operands need not
	/// be normalized. `r` must not overlap the operands or the scratch.
	///
	/// - Parameters:
	///   - scratch: ``karatsubaScratchLimbs(_:threshold:)`` limbs.
	///   - threshold: Operands shorter than this, and in any case shorter
	///     than ``minimumKaratsubaLimbs``, go to the quadratic loop. Tests
	///     lower it to drive the recursion with short operands.
	public static func multiplyKaratsuba(
		_ r: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>,
		_ b: UnsafePointer<UInt64>,
		_ n: Int,
		_ scratch: UnsafeMutablePointer<UInt64>,
		threshold: Int = karatsubaThreshold
	) {
		multiplyBalanced(r, a, b, n, scratch, recursionCutoff(threshold))
	}

	static func multiplyBalanced(
		_ r: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>,
		_ b: UnsafePointer<UInt64>,
		_ n: Int,
		_ scratch: UnsafeMutablePointer<UInt64>,
		_ cutoff: Int
	) {
		if n < cutoff {
			multiplySchoolbook(r, a, n, b, n)
			return
		}
		// a = a1·B^low + a0, b = b1·B^low + b0, where the high parts are as
		// long as the low ones or one limb longer.
		let lowCount = n / 2
		let highCount = n - lowCount
		let a1 = a + lowCount
		let b1 = b + lowCount
		// a0·b0 and a1·b1 land directly in the result, side by side. Both
		// are done before the scratch holds anything of this level.
		multiplyBalanced(r, a, b, lowCount, scratch, cutoff)
		multiplyBalanced(r + 2 * lowCount, a1, b1, highCount, scratch, cutoff)
		// (a0 + a1)·(b0 + b1) - a0·b0 - a1·b1 = a0·b1 + a1·b0, the middle
		// term. The sums can be one limb longer than the high parts.
		let sumCount = highCount + 1
		let sumA = scratch
		let sumB = scratch + sumCount
		let middle = scratch + 2 * sumCount
		let rest = scratch + 4 * sumCount
		sumA[highCount] = add(sumA, a1, highCount, a, lowCount)
		sumB[highCount] = add(sumB, b1, highCount, b, lowCount)
		multiplyBalanced(middle, sumA, sumB, sumCount, rest, cutoff)
		_ = subtract(middle, middle, 2 * sumCount, r, 2 * lowCount)
		_ = subtract(middle, middle, 2 * sumCount, r + 2 * lowCount, 2 * highCount)
		// The middle term is below 2·B^n, so its significant part fits in
		// what is left of the result above the low half; the sum cannot
		// carry out, because the whole product fits in 2n limbs.
		let middleCount = significantCount(middle, 2 * sumCount)
		_ = add(r + lowCount, r + lowCount, 2 * n - lowCount, middle, middleCount)
	}

	/// Scratch limbs ``multiply(_:_:_:_:_:_:threshold:)`` needs for operands
	/// of `an >= bn` limbs.
	public static func multiplyScratchLimbs(_ an: Int, _ bn: Int, threshold: Int = karatsubaThreshold) -> Int {
		if bn < recursionCutoff(threshold) {
			return 0
		}
		var need = karatsubaScratchLimbs(bn, threshold: threshold)
		if an == bn {
			return need
		}
		let tail = an % bn
		if tail != 0 {
			let tailNeed = multiplyScratchLimbs(bn, tail, threshold: threshold)
			if tailNeed > need {
				need = tailNeed
			}
		}
		// One partial product of two `bn`-limb pieces, then what producing
		// it needs.
		return 2 * bn + need
	}

	/// `r[0 ..< an + bn] = a · b` for `an >= bn`, choosing the method by
	/// the operand lengths. Operands need not be normalized. `r` must not
	/// overlap the operands or the scratch.
	///
	/// - Parameters:
	///   - scratch: ``multiplyScratchLimbs(_:_:threshold:)`` limbs.
	///   - threshold: See ``multiplyKaratsuba(_:_:_:_:_:threshold:)``.
	public static func multiply(
		_ r: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>, _ an: Int,
		_ b: UnsafePointer<UInt64>, _ bn: Int,
		_ scratch: UnsafeMutablePointer<UInt64>,
		threshold: Int = karatsubaThreshold
	) {
		assert(an >= bn, "the longer operand comes first")
		let cutoff = recursionCutoff(threshold)
		if bn < cutoff {
			multiplySchoolbook(r, a, an, b, bn)
			return
		}
		if an == bn {
			multiplyBalanced(r, a, b, an, scratch, cutoff)
			return
		}
		// Unequal lengths: the longer operand is cut into pieces as long as
		// the shorter one, so that every partial product is balanced.
		var index = 0
		while index < an + bn {
			r[index] = 0
			index += 1
		}
		let product = scratch
		let rest = scratch + 2 * bn
		var offset = 0
		while offset < an {
			let piece = an - offset < bn ? an - offset : bn
			if piece == bn {
				multiplyBalanced(product, a + offset, b, bn, rest, cutoff)
			} else {
				// The last piece is the shorter operand of its product.
				multiply(product, b, bn, a + offset, piece, rest, threshold: threshold)
			}
			_ = add(r + offset, r + offset, an + bn - offset, product, piece + bn)
			offset += piece
		}
	}

	// MARK: Division

	/// The reciprocal of a divisor whose top bit is set:
	/// ⌊(2^128 − 1) / d⌋ − 2^64. With it a division of two limbs by one
	/// becomes two multiplications.
	public static func reciprocal(of divisor: UInt64) -> UInt64 {
		assert(divisor >> 63 == 1, "the divisor has to be normalized")
		// The quotient lies in [2^64, 2^65), so dropping the high half
		// subtracts exactly 2^64.
		return UInt64(truncatingIfNeeded: UInt128.max / UInt128(divisor))
	}

	/// Divides the two-limb number `high·2^64 + low` by a normalized
	/// divisor, given the divisor's reciprocal. Requires `high < divisor`,
	/// which makes the quotient fit in one limb.
	@inline(__always)
	public static func divideTwoByOne(
		_ high: UInt64,
		_ low: UInt64,
		_ divisor: UInt64,
		_ reciprocal: UInt64
	) -> (quotient: UInt64, remainder: UInt64) {
		// The quotient estimate is the high half of reciprocal·high plus
		// the dividend itself; it is at most one too small or one too large,
		// and the two corrections below settle it.
		let estimate = UInt128(reciprocal) &* UInt128(high) &+ ((UInt128(high) &<< 64) | UInt128(low))
		var quotient = highHalf(estimate) &+ 1
		var remainder = low &- quotient &* divisor
		if remainder > lowHalf(estimate) {
			quotient = quotient &- 1
			remainder = remainder &+ divisor
		}
		if remainder >= divisor {
			quotient = quotient &+ 1
			remainder = remainder &- divisor
		}
		return (quotient, remainder)
	}

	/// `quotient[0 ..< an] = a / divisor`. `quotient` may be `a`. The
	/// dividend need not be normalized; the divisor is not zero.
	///
	/// - Returns: The remainder.
	public static func divideByLimb(
		_ quotient: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>, _ an: Int,
		_ divisor: UInt64
	) -> UInt64 {
		assert(divisor != 0, "division by zero reached the kernel")
		if an == 0 {
			return 0
		}
		let shift = UInt64(truncatingIfNeeded: divisor.leadingZeroBitCount)
		let normalized = divisor &<< shift
		let inverse = reciprocal(of: normalized)
		var remainder: UInt64 = 0
		var index = an - 1
		if shift == 0 {
			while index >= 0 {
				let step = divideTwoByOne(remainder, a[index], normalized, inverse)
				quotient[index] = step.quotient
				remainder = step.remainder
				index -= 1
			}
			return remainder
		}
		// The dividend is shifted by the same amount as the divisor, limb
		// by limb as it is consumed, so no shifted copy is needed.
		let back = 64 &- shift
		remainder = a[index] &>> back
		while index > 0 {
			let limb = (a[index] &<< shift) | (a[index - 1] &>> back)
			let step = divideTwoByOne(remainder, limb, normalized, inverse)
			quotient[index] = step.quotient
			remainder = step.remainder
			index -= 1
		}
		let last = divideTwoByOne(remainder, a[0] &<< shift, normalized, inverse)
		quotient[0] = last.quotient
		return last.remainder &>> shift
	}

	/// Scratch limbs ``divide(_:_:_:_:_:_:_:)`` needs.
	public static func divideScratchLimbs(_ an: Int, _ bn: Int) -> Int {
		an + bn + 1
	}

	/// Long division: `quotient[0 ..< an - bn + 1] = a / b` and
	/// `remainder[0 ..< bn] = a mod b`, for a normalized divisor of at
	/// least two limbs and `an >= bn`. The dividend need not be normalized.
	/// Nothing may overlap.
	///
	/// Each quotient limb is estimated from the top limbs of what is left
	/// of the dividend and the top two limbs of the divisor; after the
	/// divisor is shifted so that its top bit is set, the estimate is at
	/// most one too large, which the multiply-and-subtract step detects.
	///
	/// - Parameter scratch: ``divideScratchLimbs(_:_:)`` limbs.
	public static func divide(
		_ quotient: UnsafeMutablePointer<UInt64>,
		_ remainder: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>, _ an: Int,
		_ b: UnsafePointer<UInt64>, _ bn: Int,
		_ scratch: UnsafeMutablePointer<UInt64>
	) {
		assert(bn >= 2 && an >= bn && b[bn - 1] != 0, "long division needs a normalized divisor of two limbs or more")
		let shift = UInt64(truncatingIfNeeded: b[bn - 1].leadingZeroBitCount)
		let back = 64 &- shift
		// Shifted copies: the divisor, and the dividend with one more limb
		// on top for the bits shifted out.
		let v = scratch
		let u = scratch + bn
		var index = 0
		if shift == 0 {
			while index < bn {
				v[index] = b[index]
				index += 1
			}
			index = 0
			while index < an {
				u[index] = a[index]
				index += 1
			}
			u[an] = 0
		} else {
			index = bn - 1
			while index > 0 {
				v[index] = (b[index] &<< shift) | (b[index - 1] &>> back)
				index -= 1
			}
			v[0] = b[0] &<< shift
			u[an] = a[an - 1] &>> back
			index = an - 1
			while index > 0 {
				u[index] = (a[index] &<< shift) | (a[index - 1] &>> back)
				index -= 1
			}
			u[0] = a[0] &<< shift
		}

		let divisorTop = v[bn - 1]
		let divisorNext = v[bn - 2]
		let inverse = reciprocal(of: divisorTop)
		var position = an - bn
		while position >= 0 {
			let top = u[position + bn]
			let next = u[position + bn - 1]
			let third = u[position + bn - 2]
			var estimate: UInt64
			var rest: UInt64
			// False once the remainder of the estimate no longer fits in a
			// limb: from then on the estimate cannot be too large.
			var restFits = true
			if top >= divisorTop {
				// The top limbs are equal (they cannot exceed the divisor's),
				// so the quotient limb is the largest one or one less.
				estimate = UInt64.max
				let sum = UInt128(next) &+ UInt128(divisorTop)
				rest = lowHalf(sum)
				restFits = highHalf(sum) == 0
			} else {
				let step = divideTwoByOne(top, next, divisorTop, inverse)
				estimate = step.quotient
				rest = step.remainder
			}
			while restFits && UInt128(estimate) &* UInt128(divisorNext) > ((UInt128(rest) &<< 64) | UInt128(third)) {
				estimate = estimate &- 1
				let sum = UInt128(rest) &+ UInt128(divisorTop)
				rest = lowHalf(sum)
				restFits = highHalf(sum) == 0
			}
			let borrow = subtractProduct(u + position, v, bn, estimate)
			let difference = UInt128(top) &- UInt128(borrow)
			u[position + bn] = lowHalf(difference)
			if highHalf(difference) != 0 {
				// One too large after all: give one divisor back.
				estimate = estimate &- 1
				let carry = add(u + position, u + position, bn, v, bn)
				u[position + bn] = u[position + bn] &+ carry
			}
			quotient[position] = estimate
			position -= 1
		}

		// What is left of the dividend is the remainder, still shifted.
		if shift == 0 {
			index = 0
			while index < bn {
				remainder[index] = u[index]
				index += 1
			}
		} else {
			index = 0
			while index < bn - 1 {
				remainder[index] = (u[index] &>> shift) | (u[index + 1] &<< back)
				index += 1
			}
			remainder[bn - 1] = u[bn - 1] &>> shift
		}
	}

	// MARK: Shifts

	/// `r[0 ..< an + bits / 64 + 1] = a · 2^bits` for `an >= 1`. `r` may be
	/// `a`.
	public static func shiftLeft(_ r: UnsafeMutablePointer<UInt64>, _ a: UnsafePointer<UInt64>, _ an: Int, _ bits: Int) {
		assert(an >= 1 && bits >= 0, "nothing to shift")
		let limbShift = bits / 64
		let bitShift = UInt64(truncatingIfNeeded: bits % 64)
		// From the top down, so that a result in place never overwrites a
		// limb it still has to read.
		var index = an - 1
		if bitShift == 0 {
			r[an + limbShift] = 0
			while index >= 0 {
				r[index + limbShift] = a[index]
				index -= 1
			}
		} else {
			let back = 64 &- bitShift
			r[an + limbShift] = a[index] &>> back
			while index > 0 {
				r[index + limbShift] = (a[index] &<< bitShift) | (a[index - 1] &>> back)
				index -= 1
			}
			r[limbShift] = a[0] &<< bitShift
		}
		index = 0
		while index < limbShift {
			r[index] = 0
			index += 1
		}
	}

	/// `r[0 ..< an - bits / 64] = ⌊a / 2^bits⌋` for `bits / 64 < an`. `r`
	/// may be `a`.
	///
	/// - Returns: True when a nonzero bit was shifted out, that is when the
	///   division was not exact.
	public static func shiftRight(_ r: UnsafeMutablePointer<UInt64>, _ a: UnsafePointer<UInt64>, _ an: Int, _ bits: Int) -> Bool {
		let limbShift = bits / 64
		assert(bits >= 0 && limbShift < an, "the shift leaves no limb")
		let bitShift = UInt64(truncatingIfNeeded: bits % 64)
		var lost: UInt64 = 0
		var index = 0
		while index < limbShift {
			lost |= a[index]
			index += 1
		}
		let count = an - limbShift
		index = 0
		if bitShift == 0 {
			while index < count {
				r[index] = a[index + limbShift]
				index += 1
			}
		} else {
			let back = 64 &- bitShift
			lost |= a[limbShift] &<< back
			while index < count - 1 {
				r[index] = (a[index + limbShift] &>> bitShift) | (a[index + limbShift + 1] &<< back)
				index += 1
			}
			r[count - 1] = a[an - 1] &>> bitShift
		}
		return lost != 0
	}

	// MARK: Bitwise operations

	/// A bitwise operation on two integers.
	public enum BitOperation: Sendable {
		/// Bitwise and.
		case and
		/// Bitwise or.
		case or
		/// Bitwise exclusive or.
		case xor
	}

	/// A bitwise operation on two signed integers given as sign and
	/// magnitude, with the meaning it has on two's complement numbers of
	/// unlimited width.
	///
	/// The limbs of the two's complement form of a negative `x` are the
	/// bitwise negation of the limbs of `|x| − 1`, continued by all-ones
	/// limbs for ever. Both the decrement and the negation are done limb by
	/// limb while the operands are read, and the result is turned back into
	/// a magnitude the same way while it is written, so no intermediate
	/// number is stored.
	///
	/// - Parameters:
	///   - r: `max(an, bn) + 1` limbs; must not overlap the operands.
	/// - Returns: True when the result is negative; `r` then holds its
	///   magnitude. The result is not normalized.
	public static func bitwise(
		_ operation: BitOperation,
		_ r: UnsafeMutablePointer<UInt64>,
		_ a: UnsafePointer<UInt64>, _ an: Int, _ aNegative: Bool,
		_ b: UnsafePointer<UInt64>, _ bn: Int, _ bNegative: Bool
	) -> Bool {
		let negative: Bool
		switch operation {
		case .and: negative = aNegative && bNegative
		case .or: negative = aNegative || bNegative
		case .xor: negative = aNegative != bNegative
		}
		let count = an > bn ? an : bn
		// The decrements of the operands and the increment of the result.
		var borrowA: UInt128 = 1
		var borrowB: UInt128 = 1
		var carry: UInt128 = 1
		var index = 0
		while index < count {
			var left: UInt64 = index < an ? a[index] : 0
			if aNegative {
				let difference = UInt128(left) &- borrowA
				borrowA = (difference &>> 64) & 1
				left = ~lowHalf(difference)
			}
			var right: UInt64 = index < bn ? b[index] : 0
			if bNegative {
				let difference = UInt128(right) &- borrowB
				borrowB = (difference &>> 64) & 1
				right = ~lowHalf(difference)
			}
			var limb: UInt64
			switch operation {
			case .and: limb = left & right
			case .or: limb = left | right
			case .xor: limb = left ^ right
			}
			if negative {
				// Magnitude of a negative two's complement number: negate
				// the bits and add one.
				let sum = UInt128(~limb) &+ carry
				limb = lowHalf(sum)
				carry = sum &>> 64
			}
			r[index] = limb
			index += 1
		}
		// Above the operands a negative result is all ones, whose negation
		// is zero: only the carry of the increment is left.
		r[count] = negative ? lowHalf(carry) : 0
		return negative
	}

	// MARK: Text

	/// Capacity, in limbs, of the piece buffer
	/// ``decimalChunks(_:_:_:)`` needs for a magnitude of `n` limbs.
	public static func decimalChunkCapacity(_ n: Int) -> Int {
		// A piece carries a little more than 63 bits, so there are barely
		// more pieces than limbs.
		n + n / 32 + 2
	}

	/// Cuts a magnitude into pieces of 19 decimal digits by dividing it by
	/// 10^19 until nothing is left.
	///
	/// - Parameters:
	///   - chunks: Receives the pieces, least significant first; capacity
	///     ``decimalChunkCapacity(_:)``.
	///   - work: The magnitude, normalized; destroyed by the call.
	///   - n: Number of limbs of the magnitude.
	/// - Returns: Number of pieces; the last one is not zero.
	public static func decimalChunks(_ chunks: UnsafeMutablePointer<UInt64>, _ work: UnsafeMutablePointer<UInt64>, _ n: Int) -> Int {
		// 10^19 has its top bit set, so it is its own normalized form.
		let inverse = reciprocal(of: decimalChunk)
		var count = n
		var produced = 0
		while count > 0 {
			var remainder: UInt64 = 0
			var index = count - 1
			while index >= 0 {
				let step = divideTwoByOne(remainder, work[index], decimalChunk, inverse)
				work[index] = step.quotient
				remainder = step.remainder
				index -= 1
			}
			chunks[produced] = remainder
			produced += 1
			while count > 0 && work[count - 1] == 0 {
				count -= 1
			}
		}
		return produced
	}

	/// Capacity, in limbs, of the result of ``parse(_:_:_:radix:)``.
	public static func parseCapacity(digitCount: Int, radix: Int) -> Int {
		if radix & (radix - 1) == 0 {
			return (digitCount * radix.trailingZeroBitCount + 63) / 64 + 1
		}
		// Every radix up to 36 packs at least 12 digits into a limb.
		return digitCount / 12 + 2
	}

	/// Reads a magnitude from digits.
	///
	/// A radix that is a power of two places the bits of each digit
	/// directly. Any other radix gathers as many digits as fit in a limb
	/// (19 for radix ten) and folds each such piece in with one
	/// multiplication of the whole number by a limb.
	///
	/// - Parameters:
	///   - r: Receives the magnitude; capacity
	///     ``parseCapacity(digitCount:radix:)``.
	///   - digits: Digit values, each below the radix, most significant
	///     first.
	///   - count: Number of digits.
	///   - radix: From 2 to 36.
	/// - Returns: Number of limbs of the normalized magnitude.
	public static func parse(_ r: UnsafeMutablePointer<UInt64>, _ digits: UnsafePointer<UInt8>, _ count: Int, radix: Int) -> Int {
		assert(radix >= 2 && radix <= 36, "radix out of range")
		if radix & (radix - 1) == 0 {
			let width = radix.trailingZeroBitCount
			let limbCount = (count * width + 63) / 64
			var index = 0
			while index < limbCount {
				r[index] = 0
				index += 1
			}
			var position = 0
			index = count - 1
			while index >= 0 {
				let digit = UInt64(digits[index])
				let limb = position / 64
				let offset = position % 64
				r[limb] |= digit &<< UInt64(truncatingIfNeeded: offset)
				if offset + width > 64 {
					// The digit straddles two limbs.
					r[limb + 1] |= digit &>> UInt64(truncatingIfNeeded: 64 - offset)
				}
				position += width
				index -= 1
			}
			return significantCount(r, limbCount)
		}

		// The largest power of the radix that fits in a limb, and its
		// exponent.
		let base = UInt64(radix)
		var chunkPower = base
		var chunkDigits = 1
		while true {
			let wider = UInt128(chunkPower) &* UInt128(base)
			if highHalf(wider) != 0 {
				break
			}
			chunkPower = lowHalf(wider)
			chunkDigits += 1
		}

		var used = 0
		var index = 0
		// The first piece takes the digits that do not fill a whole one.
		var pieceDigits = count % chunkDigits
		if pieceDigits == 0 {
			pieceDigits = chunkDigits
		}
		while index < count {
			var value: UInt64 = 0
			var power: UInt64 = 1
			var taken = 0
			while taken < pieceDigits {
				value = value &* base &+ UInt64(digits[index])
				power = power &* base
				index += 1
				taken += 1
			}
			let carry = multiplyByLimb(r, r, used, power, adding: value)
			if carry != 0 {
				r[used] = carry
				used += 1
			}
			pieceDigits = chunkDigits
		}
		return used
	}
}
