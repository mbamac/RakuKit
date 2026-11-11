// Tests of division of big integers: the division by one limb, the long
// division of the multi-limb case with its estimate of each quotient limb and
// the corrections of that estimate, and the signs of quotient and remainder.
//
// The language rounds the quotient down and gives the remainder the sign of
// the divisor. Expected values are computed independently by
// `scripts/vectors/bigint-vectors.sh` (Tests/Vectors/bigint-arithmetic.txt),
// which turns a truncating division into a flooring one, and from the identity
// `quotient * divisor + remainder == dividend` with `0 <= |remainder| < |divisor|`.

import RakuKitCore
import Testing

private let guardWord: UInt64 = 0xA5A5_A5A5_A5A5_A5A5
private let guardCount = 4

/// The quotient and remainder of two magnitudes by the kernels, and whether
/// the guard words behind every buffer were left alone.
private func kernelDivide(_ a: [UInt64], _ b: [UInt64]) -> (quotient: BigInteger, remainder: BigInteger, intact: Bool) {
	precondition(!b.isEmpty && b[b.count - 1] != 0, "the divisor has to be normalized and not zero")
	if a.count < b.count {
		return (BigInteger(0), BigInteger(limbs: a), true)
	}
	var quotient = [UInt64](repeating: guardWord, count: a.count - b.count + 1 + guardCount)
	var remainder = [UInt64](repeating: guardWord, count: b.count + guardCount)
	var scratch = [UInt64](repeating: guardWord, count: BigIntKernel.divideScratchLimbs(a.count, b.count) + guardCount)
	let scratchCount = scratch.count - guardCount
	var singleRemainder: UInt64 = 0
	a.withUnsafeBufferPointer { aBuffer in
		b.withUnsafeBufferPointer { bBuffer in
			quotient.withUnsafeMutableBufferPointer { q in
				remainder.withUnsafeMutableBufferPointer { r in
					scratch.withUnsafeMutableBufferPointer { s in
						if b.count == 1 {
							singleRemainder = BigIntKernel.divideByLimb(q.baseAddress!, aBuffer.baseAddress!, a.count, bBuffer.baseAddress![0])
						} else {
							BigIntKernel.divide(q.baseAddress!, r.baseAddress!, aBuffer.baseAddress!, a.count, bBuffer.baseAddress!, b.count, s.baseAddress!)
						}
					}
				}
			}
		}
	}
	let quotientCount = a.count - b.count + 1
	// The division by one limb writes `a.count` limbs of quotient, which
	// is the same count; it does not use the remainder buffer or scratch.
	let quotientGuards = quotient[quotientCount...].allSatisfy { $0 == guardWord }
	let scratchGuards = scratch[scratchCount...].allSatisfy { $0 == guardWord }
	let remainderValue: BigInteger
	let remainderGuards: Bool
	if b.count == 1 {
		remainderValue = BigInteger(limbs: [singleRemainder])
		remainderGuards = true
	} else {
		remainderValue = BigInteger(limbs: Array(remainder[0..<b.count]))
		remainderGuards = remainder[b.count...].allSatisfy { $0 == guardWord }
	}
	let quotientValue = BigInteger(limbs: Array(quotient[0..<quotientCount]))
	return (quotientValue, remainderValue, quotientGuards && scratchGuards && remainderGuards)
}

/// Checks the identities of a division of two numbers with the layer that
/// handles signs; returns what is wrong, or `nil`.
private func divisionProblem(_ n: BigInteger, _ d: BigInteger) -> String? {
	let division = n.floorDivided(by: d)
	let rebuilt = division.quotient * d + division.remainder
	if rebuilt != n {
		return "quotient * divisor + remainder is \(abbreviated(rebuilt)), not the dividend"
	}
	let zero = BigInteger(0)
	if division.remainder != zero {
		if division.remainder.isNegative != d.isNegative {
			return "the remainder does not have the sign of the divisor"
		}
		let magnitudeOfRemainder = division.remainder.isNegative ? -division.remainder : division.remainder
		let magnitudeOfDivisor = d.isNegative ? -d : d
		if !(magnitudeOfRemainder < magnitudeOfDivisor) {
			return "the remainder is not smaller than the divisor"
		}
	}
	return nil
}

struct BigIntDivisionTests {
	// MARK: Vectors

	@Test("floored division and remainder give the results of the vector file")
	func quotientsMatchTheVectors() {
		checkVectors(arithmeticVectors, "divmod", fieldCount: 4) { vector in
			let n = big(vector.fields[0])
			let d = big(vector.fields[1])
			let division = n.floorDivided(by: d)
			if division.quotient.description != vector.fields[2] {
				return "quotient is \(abbreviated(division.quotient)), expected \(vector.fields[2].prefix(40))"
			}
			if division.remainder.description != vector.fields[3] {
				return "remainder is \(abbreviated(division.remainder)), expected \(vector.fields[3].prefix(40))"
			}
			return divisionProblem(n, d)
		}
	}

	// MARK: Small numbers against the hardware

	@Test("small numbers divide as 64-bit arithmetic with the floor does", arguments: [Seed(5), Seed(6)])
	func smallNumbersAgreeWithHardware(_ seed: Seed) {
		var generator = SplitMix64(seed: seed.value)
		var failures = 0
		for _ in 0..<500 {
			let n = Int64(truncatingIfNeeded: generator.next()) >> Int64(generator.next() % 62)
			var d = Int64(truncatingIfNeeded: generator.next()) >> Int64(generator.next() % 62)
			if d == 0 {
				d = 7
			}
			// The hardware truncates; the language rounds down.
			var quotient = n / d
			var remainder = n % d
			if remainder != 0 && (remainder < 0) != (d < 0) {
				quotient -= 1
				remainder += d
			}
			let division = BigInteger(n).floorDivided(by: BigInteger(d))
			if division.quotient != BigInteger(quotient) || division.remainder != BigInteger(remainder) {
				failures += 1
				if failures <= 3 {
					Issue.record("\(n) floor-divided by \(d): got \(division.quotient) and \(division.remainder), expected \(quotient) and \(remainder) (\(seed.testDescription))")
				}
			}
		}
		#expect(failures == 0, "\(seed.testDescription)")
	}

	@Test("the signs of quotient and remainder for every combination of signs", arguments: [
		("7", "2", "3", "1"), ("-7", "2", "-4", "1"), ("7", "-2", "-4", "-1"), ("-7", "-2", "3", "-1"),
		("6", "3", "2", "0"), ("-6", "3", "-2", "0"), ("6", "-3", "-2", "0"), ("-6", "-3", "2", "0"),
		("0", "5", "0", "0"), ("0", "-5", "0", "0"), ("3", "5", "0", "3"), ("-3", "5", "-1", "2"),
		("3", "-5", "-1", "-2"), ("-3", "-5", "0", "-3"),
		("1180591620717411303424", "3", "393530540239137101141", "1"),
		("-1180591620717411303424", "3", "-393530540239137101142", "2"),
		("1180591620717411303424", "-3", "-393530540239137101142", "-2"),
		("-1180591620717411303424", "-3", "393530540239137101141", "-1"),
	])
	func signs(_ n: String, _ d: String, _ quotient: String, _ remainder: String) {
		let division = big(n).floorDivided(by: big(d))
		#expect(division.quotient.description == quotient)
		#expect(division.remainder.description == remainder)
	}

	// MARK: Random

	static let seeds: [Seed] = [Seed(21), Seed(22), Seed(0xD1F)]

	@Test("quotient times divisor plus remainder is the dividend for dividends and divisors of every length", arguments: BigIntDivisionTests.seeds)
	func randomIdentities(_ seed: Seed) {
		var generator = SplitMix64(seed: seed.value)
		var failures = 0
		for dividendLimbs in interestingLimbCounts {
			for divisorLimbs in [1, 2, 3, dividendLimbs / 2 + 1, dividendLimbs, dividendLimbs + 1] {
				let n = randomNumber(limbs: dividendLimbs, &generator)
				let d = randomNumber(limbs: divisorLimbs, &generator)
				if let problem = divisionProblem(n, d) {
					failures += 1
					if failures <= 3 {
						Issue.record("\(dividendLimbs) by \(divisorLimbs) limbs: \(problem) (\(seed.testDescription))")
					}
				}
			}
		}
		#expect(failures == 0, "\(seed.testDescription)")
	}

	// MARK: Division by one limb

	static let singleLimbDivisors: [UInt64] = [
		1, 2, 3, 10, 0xFFFF_FFFF, 0x1_0000_0000, 0x7FFF_FFFF_FFFF_FFFF, 0x8000_0000_0000_0000, 0x8000_0000_0000_0001,
		0xFFFF_FFFF_FFFF_FFFE, 0xFFFF_FFFF_FFFF_FFFF, 10_000_000_000_000_000_000,
	]

	@Test("division by one limb, with the top bit of the divisor set and not", arguments: BigIntDivisionTests.singleLimbDivisors)
	func divisionByOneLimb(_ divisor: UInt64) {
		var generator = SplitMix64(seed: divisor)
		let d = BigInteger(limbs: [divisor])
		var failures = 0
		for count in [1, 2, 3, 8, 9, 40, 129] {
			let n = randomNumber(limbs: count, &generator, negative: false)
			let result = kernelDivide(n.limbs, d.limbs)
			let rebuilt = result.quotient * d + result.remainder
			if rebuilt != n || !(result.remainder < d) || !result.intact {
				failures += 1
				if failures <= 3 {
					Issue.record("\(count) limbs by \(divisor): identity \(rebuilt == n), remainder below divisor \(result.remainder < d), guards intact \(result.intact)")
				}
			}
		}
		#expect(failures == 0, "divisor \(divisor)")
	}

	@Test("the reciprocal of a normalized divisor gives the quotient of two limbs by one", arguments: [
		0x8000_0000_0000_0000 as UInt64, 0x8000_0000_0000_0001, 0xC000_0000_0000_0000, 0xFFFF_FFFF_FFFF_FFFE, 0xFFFF_FFFF_FFFF_FFFF,
		10_000_000_000_000_000_000,
	])
	func twoByOneDivision(_ divisor: UInt64) {
		var generator = SplitMix64(seed: divisor)
		let inverse = BigIntKernel.reciprocal(of: divisor)
		var failures = 0
		var cases: [(UInt64, UInt64)] = [(0, 0), (0, UInt64.max), (divisor - 1, UInt64.max), (divisor - 1, 0), (1, 0), (divisor / 2, divisor)]
		for _ in 0..<200 {
			let high = generator.next() % divisor
			cases.append((high, generator.next()))
		}
		for (high, low) in cases {
			let wide = (UInt128(high) << 64) | UInt128(low)
			let expectedQuotient = wide / UInt128(divisor)
			let expectedRemainder = wide % UInt128(divisor)
			let step = BigIntKernel.divideTwoByOne(high, low, divisor, inverse)
			if UInt128(step.quotient) != expectedQuotient || UInt128(step.remainder) != expectedRemainder {
				failures += 1
			}
		}
		#expect(failures == 0, "divisor \(divisor)")
	}

	// MARK: Long division

	@Test("long division stays inside its buffers and gives the quotient and remainder", arguments: BigIntDivisionTests.seeds)
	func longDivisionKernel(_ seed: Seed) {
		var generator = SplitMix64(seed: seed.value)
		var failures = 0
		for dividendLimbs in [2, 3, 4, 5, 8, 9, 17, 33, 64, 65, 130] {
			for divisorLimbs in [2, 3, dividendLimbs - 1, dividendLimbs, dividendLimbs + 1] where divisorLimbs >= 2 {
				let n = randomNumber(limbs: dividendLimbs, &generator, negative: false)
				let d = randomNumber(limbs: divisorLimbs, &generator, negative: false)
				let result = kernelDivide(n.limbs, d.limbs)
				let rebuilt = result.quotient * d + result.remainder
				if rebuilt != n || !(result.remainder < d) || !result.intact {
					failures += 1
					if failures <= 3 {
						Issue.record("\(dividendLimbs) by \(divisorLimbs) limbs: identity \(rebuilt == n), remainder below divisor \(result.remainder < d), guards intact \(result.intact) (\(seed.testDescription))")
					}
				}
			}
		}
		#expect(failures == 0, "\(seed.testDescription)")
	}

	// A dividend built as quotient * divisor + remainder with the largest
	// possible remainder must give back exactly that quotient and remainder:
	// the estimate of a quotient limb is then at its worst, and the
	// correction of the estimate has to run once and twice.
	@Test("a dividend built from a known quotient and the largest remainder is taken apart exactly", arguments: [
		(2, 2), (3, 2), (4, 3), (5, 2), (9, 4), (17, 8), (33, 9), (65, 33),
	])
	func estimateCorrections(_ quotientLimbs: Int, _ divisorLimbs: Int) {
		let topLimbs: [UInt64] = [UInt64.max, 0x8000_0000_0000_0000, 0x8000_0000_0000_0001, 0xFFFF_FFFF_FFFF_FFFE, 1, 0x7FFF_FFFF_FFFF_FFFF]
		var generator = SplitMix64(seed: UInt64(quotientLimbs * 100 + divisorLimbs))
		var failures = 0
		for top in topLimbs {
			for lowFill in [UInt64.max, 0, 1, 0x8000_0000_0000_0000] {
				var divisorLimbValues = [UInt64](repeating: lowFill, count: divisorLimbs)
				divisorLimbValues[divisorLimbs - 1] = top
				let d = BigInteger(limbs: divisorLimbValues)
				let q = randomNumber(limbs: quotientLimbs, &generator, negative: false)
				let r = d - big("1")
				let n = q * d + r
				let result = kernelDivide(n.limbs, d.limbs)
				if result.quotient != q || result.remainder != r || !result.intact {
					failures += 1
				}
			}
		}
		#expect(failures == 0, "\(quotientLimbs)-limb quotient, \(divisorLimbs)-limb divisor")
	}

	@Test("exact divisions: a power of two, a product, B^n - 1 by B^m - 1")
	func exactDivisions() {
		let powers = powerOfTwo(4096).floorDivided(by: powerOfTwo(64))
		#expect(powers.quotient == powerOfTwo(4032))
		#expect(powers.remainder == BigInteger(0))
		let factor = big("340282366920938463463374607431768211455")
		let other = big("6277101735386680763835789423207666416102355444464034512895")
		let product = factor * other
		let quotient = product.floorDivided(by: factor)
		#expect(quotient.quotient == other)
		#expect(quotient.remainder == BigInteger(0))
		// B^4 - 1 = (B^2 - 1)(B^2 + 1).
		let fourth = powerOfTwo(256) - big("1")
		let square = powerOfTwo(128) - big("1")
		let split = fourth.floorDivided(by: square)
		#expect(split.quotient == powerOfTwo(128) + big("1"))
		#expect(split.remainder == BigInteger(0))
	}

	@Test("a dividend smaller than the divisor has quotient zero, or minus one when the signs differ")
	func smallerDividend() {
		let d = powerOfTwo(200)
		let n = powerOfTwo(100)
		let same = n.floorDivided(by: d)
		#expect(same.quotient == BigInteger(0))
		#expect(same.remainder == n)
		let different = n.floorDivided(by: -d)
		#expect(different.quotient == BigInteger(-1))
		#expect(different.remainder == n - d)
		let negative = (-n).floorDivided(by: d)
		#expect(negative.quotient == BigInteger(-1))
		#expect(negative.remainder == d - n)
	}
}
