// Modular arithmetic on integers of any size: powers and inverses modulo
// a number, and the test for primes built on them.
//
// As everywhere in the arithmetic, the functions on views work in memory
// of a limb arena and never touch the object heap; the functions of the
// runtime at the end wrap them, and their only allocation is the result.

extension IntArithmetic {
	// MARK: Products and powers modulo a magnitude

	// `acc = (acc · x) mod modulus` on magnitudes: `acc` holds `accCount`
	// limbs of a number below the modulus and has room for `n`, the length
	// of the modulus; `x` is below the modulus too, and may be `acc`
	// itself. `product` has room for `2n` limbs, `quotient` for `n + 2`,
	// `remainder` for `n`.
	//
	// - Returns: The number of significant limbs now in `acc`.
	static func multiplyModulo(
		_ acc: UnsafeMutablePointer<UInt64>, _ accCount: Int,
		_ x: UnsafePointer<UInt64>, _ xCount: Int,
		_ modulus: UnsafePointer<UInt64>, _ n: Int,
		_ product: UnsafeMutablePointer<UInt64>,
		_ quotient: UnsafeMutablePointer<UInt64>,
		_ remainder: UnsafeMutablePointer<UInt64>,
		_ arena: inout LimbArena
	) -> Int {
		if accCount == 0 || xCount == 0 {
			return 0
		}
		multiplyMagnitudes(product, UnsafePointer(acc), accCount, x, xCount, &arena, BigIntKernel.karatsubaThreshold)
		let productCount = BigIntKernel.significantCount(product, accCount + xCount)
		let counts = divideMagnitudes(quotient, remainder, UnsafePointer(product), productCount, modulus, n, &arena)
		var index = 0
		while index < counts.remainder {
			acc[index] = remainder[index]
			index += 1
		}
		return counts.remainder
	}

	// `acc = base ** exponent mod modulus` on magnitudes, by squaring from
	// the top bit of the exponent down. `base` is below the modulus; the
	// buffers are those of `multiplyModulo`. The memory needed does not
	// grow with the exponent.
	//
	// - Returns: The number of significant limbs in `acc`.
	static func powerModuloMagnitudes(
		_ acc: UnsafeMutablePointer<UInt64>,
		_ base: UnsafePointer<UInt64>, _ baseCount: Int,
		_ exponent: UnsafePointer<UInt64>, _ exponentCount: Int,
		_ modulus: UnsafePointer<UInt64>, _ n: Int,
		_ product: UnsafeMutablePointer<UInt64>,
		_ quotient: UnsafeMutablePointer<UInt64>,
		_ remainder: UnsafeMutablePointer<UInt64>,
		_ arena: inout LimbArena
	) -> Int {
		if n == 1 && modulus[0] == 1 {
			// Everything is 0 modulo 1.
			return 0
		}
		if exponentCount == 0 {
			acc[0] = 1
			return 1
		}
		var index = 0
		while index < baseCount {
			acc[index] = base[index]
			index += 1
		}
		var count = baseCount
		var bit = BigIntKernel.bitLength(exponent, exponentCount) - 2
		while bit >= 0 && count > 0 {
			count = multiplyModulo(acc, count, UnsafePointer(acc), count, modulus, n, product, quotient, remainder, &arena)
			if (exponent[bit / 64] >> UInt64(bit % 64)) & 1 == 1 {
				count = multiplyModulo(acc, count, base, baseCount, modulus, n, product, quotient, remainder, &arena)
			}
			bit -= 1
		}
		return count
	}

	/// `base ** exponent mod modulus`, with the sign rule of the floored
	/// remainder: the result is zero or has the sign of the modulus, as
	/// `(base ** exponent) % modulus` has. The power itself is never
	/// computed; no intermediate number is longer than twice the modulus.
	///
	/// - Parameters:
	///   - base: Any integer.
	///   - exponent: Not negative.
	///   - modulus: Not zero.
	public static func powerModulo(_ base: IntView, _ exponent: IntView, _ modulus: IntView, _ arena: inout LimbArena) -> IntView {
		precondition(!exponent.isNegative, "a negative exponent reached the modular power")
		precondition(modulus.count > 0, "division by zero reached the arithmetic")
		let n = modulus.count
		let positive = IntView(limbs: modulus.limbs, count: n, isNegative: false)
		let reduced = floorDivide(base, positive, &arena).remainder
		let acc = arena.take(n)
		let product = arena.take(2 * n)
		let quotient = arena.take(n + 2)
		let remainder = arena.take(n)
		let count = powerModuloMagnitudes(
			acc, reduced.limbs, reduced.count, exponent.limbs, exponent.count, modulus.limbs, n, product, quotient, remainder, &arena)
		if modulus.isNegative && count > 0 {
			// The representative between the modulus and zero.
			_ = BigIntKernel.subtract(acc, modulus.limbs, n, UnsafePointer(acc), count)
			return finished(acc, n, negative: true)
		}
		return finished(acc, count, negative: false)
	}

	// MARK: Inverse

	// Copies a number into a buffer of its own and tells its length.
	static func store(_ source: IntView, into buffer: UnsafeMutablePointer<UInt64>, capacity: Int) -> Int {
		precondition(source.count <= capacity, "a number outgrew the buffer planned for it")
		var index = 0
		while index < source.count {
			buffer[index] = source.limbs[index]
			index += 1
		}
		return source.count
	}

	/// The inverse of `a` modulo `modulus`: the number from 0 up to the
	/// magnitude of the modulus whose product with `a` leaves the
	/// remainder 1. Modulo 1 and -1 it is 0.
	///
	/// - Parameters:
	///   - a: Any integer.
	///   - modulus: Not zero.
	/// - Returns: The inverse, or `nil` when `a` and the modulus have a
	///   common divisor and there is none.
	public static func inverseModulo(_ a: IntView, _ modulus: IntView, _ arena: inout LimbArena) -> IntView? {
		precondition(modulus.count > 0, "division by zero reached the arithmetic")
		let n = modulus.count
		if n == 1 && modulus.limbs[0] == 1 {
			return zero(&arena)
		}
		let positive = IntView(limbs: modulus.limbs, count: n, isNegative: false)
		// The extended algorithm of Euclid on the pairs (r0, t0) and
		// (r1, t1), where every r is `t · a` modulo the modulus. The four
		// numbers live in buffers of their own, so that what each step
		// computes can be given back to the arena at once: the memory
		// needed does not grow with the number of steps. No `t` is larger
		// than the modulus.
		let capacity = n + 2
		var r0 = arena.take(capacity)
		var r1 = arena.take(capacity)
		var t0 = arena.take(capacity)
		var t1 = arena.take(capacity)
		var r0Count = store(positive, into: r0, capacity: capacity)
		var r1Count = store(floorDivide(a, positive, &arena).remainder, into: r1, capacity: capacity)
		var t0Count = 0
		var t0Negative = false
		t1[0] = 1
		var t1Count = 1
		var t1Negative = false
		while r1Count > 0 {
			let mark = arena.mark()
			let division = floorDivide(
				IntView(limbs: UnsafePointer(r0), count: r0Count, isNegative: false),
				IntView(limbs: UnsafePointer(r1), count: r1Count, isNegative: false),
				&arena
			)
			let step = multiply(division.quotient, IntView(limbs: UnsafePointer(t1), count: t1Count, isNegative: t1Negative), &arena)
			let next = subtract(IntView(limbs: UnsafePointer(t0), count: t0Count, isNegative: t0Negative), step, &arena)
			// The results lie in the arena, so the buffers of the pair
			// that leaves can take them.
			swap(&r0, &r1)
			r0Count = r1Count
			r1Count = store(division.remainder, into: r1, capacity: capacity)
			swap(&t0, &t1)
			t0Count = t1Count
			t0Negative = t1Negative
			t1Count = store(next, into: t1, capacity: capacity)
			t1Negative = next.isNegative
			arena.release(mark)
		}
		guard r0Count == 1 && r0[0] == 1 else {
			return nil
		}
		return floorDivide(IntView(limbs: UnsafePointer(t0), count: t0Count, isNegative: t0Negative), positive, &arena).remainder
	}

	// MARK: Primes

	// The first primes: the bases of the test of Miller and Rabin. The
	// first twelve decide every number below 318665857834031151167461
	// (about 3.18 · 10^23), which covers every number of 64 bits; a longer
	// number that passes all sixteen is a prime as far as the test can
	// tell.
	static let primeBases: [UInt64] = [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53]

	// `(a · b) mod n` for 64-bit numbers.
	@inline(__always)
	static func multiplyModulo(_ a: UInt64, _ b: UInt64, _ n: UInt64) -> UInt64 {
		UInt64(truncatingIfNeeded: (UInt128(a) * UInt128(b)) % UInt128(n))
	}

	// Whether a 64-bit number is a prime; exact.
	static func isPrime(_ n: UInt64) -> Bool {
		if n < 2 {
			return false
		}
		for prime in primeBases {
			if n == prime {
				return true
			}
			if n % prime == 0 {
				return false
			}
		}
		// n - 1 = d · 2^s with d odd.
		let s = UInt64((n - 1).trailingZeroBitCount)
		let d = (n - 1) >> s
		for base in primeBases.prefix(12) {
			var x: UInt64 = 1
			var square = base % n
			var rest = d
			while rest > 0 {
				if rest & 1 == 1 {
					x = multiplyModulo(x, square, n)
				}
				square = multiplyModulo(square, square, n)
				rest >>= 1
			}
			if x == 1 || x == n - 1 {
				continue
			}
			var passed = false
			var round: UInt64 = 1
			while round < s {
				x = multiplyModulo(x, x, n)
				if x == n - 1 {
					passed = true
					break
				}
				round += 1
			}
			if !passed {
				return false
			}
		}
		return true
	}

	/// Whether an integer is a prime. Exact for a number of up to 64
	/// bits; for a longer one, the test of Miller and Rabin with sixteen
	/// fixed bases, which no composite number is known to pass. Nothing
	/// is drawn at random: the same number gets the same answer in every
	/// run.
	///
	/// A negative number, 0 and 1 are no primes.
	public static func isProbablePrime(_ a: IntView, _ arena: inout LimbArena) -> Bool {
		if a.isNegative || a.count == 0 {
			return false
		}
		if a.count == 1 {
			return isPrime(a.limbs[0])
		}
		if a.limbs[0] & 1 == 0 {
			return false
		}
		let n = a.count
		let mark = arena.mark()
		defer { arena.release(mark) }
		// The small odd primes all at once: the remainder by their
		// product, as far as it fits a limb, has the remainders by each.
		var smallProduct: UInt64 = 1
		var included = 0
		for prime in primeBases.dropFirst() {
			let grown = smallProduct.multipliedReportingOverflow(by: prime)
			if grown.overflow {
				break
			}
			smallProduct = grown.partialValue
			included += 1
		}
		let scratch = arena.take(n)
		let rest = BigIntKernel.divideByLimb(scratch, a.limbs, n, smallProduct)
		for prime in primeBases.dropFirst().prefix(included) where rest % prime == 0 {
			return false
		}
		// a - 1 = d · 2^s with d odd; a is odd, so only its lowest limb
		// changes.
		let less = arena.take(n)
		_ = BigIntKernel.subtractLimb(less, a.limbs, n, 1)
		var s = 0
		var limb = 0
		while less[limb] == 0 {
			s += 64
			limb += 1
		}
		s += less[limb].trailingZeroBitCount
		let d = arena.take(n)
		_ = BigIntKernel.shiftRight(d, UnsafePointer(less), n, s)
		let dCount = BigIntKernel.significantCount(d, n - s / 64)
		let acc = arena.take(n)
		let product = arena.take(2 * n)
		let quotient = arena.take(n + 2)
		let remainder = arena.take(n)
		let baseLimb = arena.take(1)
		for base in primeBases {
			baseLimb[0] = base
			var count = powerModuloMagnitudes(
				acc, UnsafePointer(baseLimb), 1, UnsafePointer(d), dCount, a.limbs, n, product, quotient, remainder, &arena)
			if count == 1 && acc[0] == 1 {
				continue
			}
			if BigIntKernel.compare(UnsafePointer(acc), count, UnsafePointer(less), n) == 0 {
				continue
			}
			var passed = false
			var round = 1
			while round < s {
				count = multiplyModulo(acc, count, UnsafePointer(acc), count, a.limbs, n, product, quotient, remainder, &arena)
				if BigIntKernel.compare(UnsafePointer(acc), count, UnsafePointer(less), n) == 0 {
					passed = true
					break
				}
				if count <= 1 && (count == 0 || acc[0] == 1) {
					// 0 or 1 never becomes a - 1 again.
					break
				}
				round += 1
			}
			if !passed {
				return false
			}
		}
		return true
	}
}

extension Runtime {
	// MARK: Modular arithmetic

	/// `base ** exponent mod modulus` without computing the power: what
	/// `expmod` is built on. The result is zero or has the sign of the
	/// modulus, as the result of `%` has.
	///
	/// A negative exponent is the caller's: the inverse of the base
	/// (``intInverseModulo(_:_:)``) raised to the exponent negated.
	///
	/// - Parameters:
	///   - base: An `Int` of either form.
	///   - exponent: An `Int` that is not negative.
	///   - modulus: An `Int` that is not zero.
	/// - Returns: The `Int`, not rooted. The operands need not be rooted.
	/// - Throws: ``Raise`` when the modulus is so long that a product of
	///   two numbers below it would be longer than ``maximumIntLimbs``.
	public mutating func intPowerModulo(_ base: Value, _ exponent: Value, _ modulus: Value) throws(Raise) -> Value {
		let mark = intWorkspace.mark()
		let x = intView(Runtime.plainInteger(base))
		let e = intView(Runtime.plainInteger(exponent))
		let m = intView(Runtime.plainInteger(modulus))
		precondition(m.count > 0, "division by zero reached the integer arithmetic")
		precondition(!e.isNegative, "a negative exponent reached the modular power")
		if m.count * 2 > maximumIntLimbs {
			intWorkspace.release(mark)
			throw numberTooLarge()
		}
		let power = IntArithmetic.powerModulo(x, e, m, &intWorkspace)
		let value = heap.makeInt(power)
		intWorkspace.releaseAndTrim(mark)
		return value
	}

	/// The inverse of `a` modulo `modulus`, from 0 up to the magnitude of
	/// the modulus; 0 modulo 1.
	///
	/// - Parameters:
	///   - a: An `Int` of either form.
	///   - modulus: An `Int` that is not zero.
	/// - Returns: The `Int`, not rooted; `nil` when `a` and the modulus
	///   have a common divisor, so that there is no inverse.
	public mutating func intInverseModulo(_ a: Value, _ modulus: Value) -> Value? {
		let mark = intWorkspace.mark()
		let x = intView(Runtime.plainInteger(a))
		let m = intView(Runtime.plainInteger(modulus))
		precondition(m.count > 0, "division by zero reached the integer arithmetic")
		guard let inverse = IntArithmetic.inverseModulo(x, m, &intWorkspace) else {
			intWorkspace.releaseAndTrim(mark)
			return nil
		}
		let value = heap.makeInt(inverse)
		intWorkspace.releaseAndTrim(mark)
		return value
	}

	/// Whether an `Int` is a prime: exact up to 64 bits, and for a longer
	/// number as sure as a test with fixed bases can be; see
	/// ``IntArithmetic/isProbablePrime(_:_:)``. Nothing is allocated on
	/// the heap.
	public mutating func intIsProbablePrime(_ a: Value) -> Bool {
		let mark = intWorkspace.mark()
		let view = intView(Runtime.plainInteger(a))
		let answer = IntArithmetic.isProbablePrime(view, &intWorkspace)
		intWorkspace.releaseAndTrim(mark)
		return answer
	}
}
