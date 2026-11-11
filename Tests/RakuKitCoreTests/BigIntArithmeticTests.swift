// Tests of the addition, subtraction and sign handling of big integers: the
// kernels on raw limbs and the signed layer above them.
//
// Expected values are computed independently (`scripts/vectors/bigint-vectors.sh`
// writes Tests/Vectors/bigint-arithmetic.txt) or come from the decimal text of numbers
// worked out by hand; random tests carry an explicit seed that is printed
// with every failure.

import RakuKitCore
import Testing

/// A sum worked out by hand, written as decimal text.
struct SumCase: Sendable, CustomTestStringConvertible {
	let a: String
	let b: String
	let sum: String

	init(_ a: String, _ b: String, _ sum: String) {
		self.a = a
		self.b = b
		self.sum = sum
	}

	var testDescription: String { "\(a) + \(b)" }
}

// Sums that cross a limb boundary: carries run through all-ones limbs, and a
// difference that clears the top limb shortens the number.
private let sumCases: [SumCase] = [
	SumCase("0", "0", "0"),
	SumCase("18446744073709551615", "1", "18446744073709551616"),
	SumCase("18446744073709551616", "-1", "18446744073709551615"),
	SumCase("-18446744073709551615", "-1", "-18446744073709551616"),
	SumCase("18446744073709551615", "18446744073709551615", "36893488147419103230"),
	SumCase("340282366920938463463374607431768211455", "1", "340282366920938463463374607431768211456"),
	SumCase("340282366920938463463374607431768211456", "-1", "340282366920938463463374607431768211455"),
	SumCase("6277101735386680763835789423207666416102355444464034512895", "1", "6277101735386680763835789423207666416102355444464034512896"),
	SumCase("340282366920938463463374607431768211456", "-340282366920938463463374607431768211455", "1"),
	SumCase("340282366920938463463374607431768211456", "-340282366920938463463374607431768211456", "0"),
	SumCase("-340282366920938463463374607431768211456", "340282366920938463463374607431768211456", "0"),
	SumCase("9223372036854775807", "1", "9223372036854775808"),
	SumCase("-9223372036854775808", "-1", "-9223372036854775809"),
	SumCase("9223372036854775808", "9223372036854775808", "18446744073709551616"),
	SumCase("1", "-340282366920938463463374607431768211456", "-340282366920938463463374607431768211455"),
]

struct BigIntArithmeticTests {
	// MARK: Vectors

	@Test("addition and subtraction give the results of the vector file")
	func additionAndSubtractionMatchTheVectors() {
		checkVectors(arithmeticVectors, "addsub", fieldCount: 4) { vector in
			let a = big(vector.fields[0])
			let b = big(vector.fields[1])
			let sum = a + b
			let difference = a - b
			if sum.description != vector.fields[2] {
				return "sum is \(abbreviated(sum)), expected \(vector.fields[2].prefix(40))"
			}
			if difference.description != vector.fields[3] {
				return "difference is \(abbreviated(difference)), expected \(vector.fields[3].prefix(40))"
			}
			if b + a != sum {
				return "addition is not commutative"
			}
			if sum - b != a {
				return "(a + b) - b is not a"
			}
			return nil
		}
	}

	// MARK: Boundaries

	@Test("sums across limb boundaries", arguments: sumCases)
	func limbBoundaries(_ testCase: SumCase) {
		let a = big(testCase.a)
		let b = big(testCase.b)
		let sum = a + b
		#expect(sum.description == testCase.sum)
		#expect((b + a).description == testCase.sum)
		#expect((sum - b) == a)
		#expect((sum - a) == b)
	}

	@Test("a number that shrinks below a limb boundary has no limbs left on top")
	func resultsAreNormalized() {
		let difference = powerOfTwo(192) - big("1")
		#expect(difference.limbs == [UInt64.max, UInt64.max, UInt64.max])
		let shrunk = powerOfTwo(192) - powerOfTwo(128)
		#expect(shrunk.limbs == [0, 0, 0xFFFF_FFFF_FFFF_FFFF])
		let zero = powerOfTwo(200) - powerOfTwo(200)
		#expect(zero.limbs.isEmpty)
		#expect(!zero.isNegative)
		let one = (powerOfTwo(130) + big("1")) - powerOfTwo(130)
		#expect(one.limbs == [1])
	}

	// MARK: Signs

	@Test("zero has no sign and no limbs, however it is made")
	func zeroIsNeverNegative() {
		let fromLimbs = BigInteger(limbs: [0, 0, 0], isNegative: true)
		let negated = -BigInteger(0)
		let parsed = big("-0")
		let cancelled = big("-5") + big("5")
		for zero in [fromLimbs, negated, parsed, cancelled] {
			#expect(zero.limbs.isEmpty)
			#expect(!zero.isNegative)
			#expect(zero == BigInteger(0))
		}
	}

	@Test("negation flips the sign of anything but zero", arguments: [
		"1", "-1", "18446744073709551616", "-18446744073709551616", "340282366920938463463374607431768211455",
	])
	func negation(_ text: String) {
		let number = big(text)
		let negated = -number
		#expect(negated.isNegative != number.isNegative)
		#expect(negated.limbs == number.limbs)
		#expect(-negated == number)
		#expect(number + negated == BigInteger(0))
	}

	@Test("order of integers across signs and lengths")
	func ordering() {
		let ordered = [
			"-340282366920938463463374607431768211456", "-18446744073709551616", "-18446744073709551615", "-1", "0", "1",
			"18446744073709551615", "18446744073709551616", "340282366920938463463374607431768211456",
		].map(big)
		var left = 0
		while left < ordered.count {
			var right = 0
			while right < ordered.count {
				#expect((ordered[left] < ordered[right]) == (left < right), "\(left) < \(right)")
				#expect((ordered[left] == ordered[right]) == (left == right), "\(left) == \(right)")
				right += 1
			}
			left += 1
		}
	}

	// MARK: 64-bit integers

	@Test("a number that fits in 64 bits reads back as a 64-bit integer", arguments: [
		Int64.min, Int64.min + 1, -4_294_967_296, -1, 0, 1, 4_294_967_295, 4_294_967_296, Int64.max - 1, Int64.max,
	])
	func int64RoundTrip(_ value: Int64) {
		let number = BigInteger(value)
		#expect(number.int64Value == value)
		#expect(number.description == String(value))
	}

	@Test("a number just outside 64 bits does not read back as one", arguments: [
		"9223372036854775808", "-9223372036854775809", "18446744073709551616", "-18446744073709551616",
	])
	func outsideInt64(_ text: String) {
		#expect(big(text).int64Value == nil)
	}

	// MARK: Random

	static let seeds: [Seed] = [Seed(1), Seed(2), Seed(0xB16_1417)]

	@Test("sum and difference undo each other, and addition is associative", arguments: BigIntArithmeticTests.seeds)
	func randomIdentities(_ seed: Seed) {
		var generator = SplitMix64(seed: seed.value)
		var failures = 0
		for count in interestingLimbCounts {
			for other in [1, count, count + 1] {
				let a = randomNumber(limbs: count, &generator)
				let b = randomNumber(limbs: other, &generator)
				let c = randomNumber(limbs: (count + other) / 2 + 1, &generator)
				var holds: [Bool] = []
				holds.append((a + b) - b == a)
				holds.append((a - b) + b == a)
				holds.append(a - a == BigInteger(0))
				holds.append(a + (-a) == BigInteger(0))
				holds.append((a + b) + c == a + (b + c))
				holds.append(a - b == -(b - a))
				let ok = !holds.contains(false)
				if !ok {
					failures += 1
					if failures <= 3 {
						Issue.record("identity failed for \(count) and \(other) limbs (\(seed.testDescription)): a = \(abbreviated(a)), b = \(abbreviated(b))")
					}
				}
			}
		}
		#expect(failures == 0, "\(seed.testDescription)")
	}

	// MARK: The kernels on raw limbs

	// Adds two arrays of limbs with the kernel, the longer first; the carry
	// out of the top limb becomes one more limb.
	private func kernelSum(_ a: [UInt64], _ b: [UInt64]) -> [UInt64] {
		let (long, short) = a.count >= b.count ? (a, b) : (b, a)
		var result = [UInt64](repeating: 0, count: long.count)
		let carry = long.withUnsafeBufferPointer { longBuffer in
			short.withUnsafeBufferPointer { shortBuffer in
				result.withUnsafeMutableBufferPointer { out in
					BigIntKernel.add(out.baseAddress!, longBuffer.baseAddress!, long.count, shortBuffer.baseAddress!, short.count)
				}
			}
		}
		return result + [carry]
	}

	// Subtracts with the kernel, the longer first; the borrow comes back as
	// the second part.
	private func kernelDifference(_ a: [UInt64], _ b: [UInt64]) -> (limbs: [UInt64], borrow: UInt64) {
		var result = [UInt64](repeating: 0, count: a.count)
		let borrow = a.withUnsafeBufferPointer { aBuffer in
			b.withUnsafeBufferPointer { bBuffer in
				result.withUnsafeMutableBufferPointer { out in
					BigIntKernel.subtract(out.baseAddress!, aBuffer.baseAddress!, a.count, bBuffer.baseAddress!, b.count)
				}
			}
		}
		return (result, borrow)
	}

	@Test("the kernel adds with a carry that runs through every limb")
	func kernelCarry() {
		let allOnes = [UInt64](repeating: UInt64.max, count: 5)
		let sum = kernelSum(allOnes, [1])
		#expect(sum == [0, 0, 0, 0, 0, 1])
		let twice = kernelSum(allOnes, allOnes)
		#expect(twice == [UInt64.max - 1, UInt64.max, UInt64.max, UInt64.max, UInt64.max, 1])
		let none = kernelSum([1, 2, 3], [4, 5])
		#expect(none == [5, 7, 3, 0])
	}

	@Test("the kernel subtracts with a borrow that runs through every limb, and reports a negative result")
	func kernelBorrow() {
		let power = [0, 0, 0, 0, 1] as [UInt64]
		let difference = kernelDifference(power, [1])
		#expect(difference.limbs == [UInt64.max, UInt64.max, UInt64.max, UInt64.max, 0])
		#expect(difference.borrow == 0)
		let negative = kernelDifference([1, 0], [2, 0])
		#expect(negative.borrow == 1)
		#expect(negative.limbs == [UInt64.max, UInt64.max])
		let equal = kernelDifference([7, 7, 7], [7, 7, 7])
		#expect(equal.limbs == [0, 0, 0])
		#expect(equal.borrow == 0)
	}

	@Test("the kernel agrees with the signed layer on random limbs", arguments: BigIntArithmeticTests.seeds)
	func kernelAgreesWithTheSignedLayer(_ seed: Seed) {
		var generator = SplitMix64(seed: seed.value)
		var failures = 0
		for count in interestingLimbCounts {
			let a = randomNumber(limbs: count, &generator, negative: false)
			let shortening = Int(generator.next() % 3)
			let b = randomNumber(limbs: max(1, count - shortening), &generator, negative: false)
			let sum = kernelSum(a.limbs, b.limbs)
			let expected = a + b
			if number(from: sum, count: sum.count) != expected {
				failures += 1
			}
			if a >= b {
				let difference = kernelDifference(a.limbs, b.limbs)
				if difference.borrow != 0 || number(from: difference.limbs, count: difference.limbs.count) != a - b {
					failures += 1
				}
			}
		}
		#expect(failures == 0, "\(seed.testDescription)")
	}
}
