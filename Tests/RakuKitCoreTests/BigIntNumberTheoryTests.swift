// Tests of the greatest common divisor, powers, and the conversions between
// big integers and floating-point numbers: rounding to the nearest even
// value, the sticky bit, the range limits and the denormalized range.
//
// Expected values are computed independently (`scripts/vectors/bigint-vectors.sh`
// writes Tests/Vectors/bigint-arithmetic.txt) or worked out by hand:
// where a double is expected, it is written as a hexadecimal literal of
// the exact mantissa and exponent.

import RakuKitCore
import Testing

/// A number as text and the double it has to convert to.
struct ToDoubleCase: Sendable, CustomTestStringConvertible {
	let text: String
	let expected: Double

	init(_ text: String, _ expected: Double) {
		self.text = text
		self.expected = expected
	}

	var testDescription: String { "\(text) -> \(expected)" }
}

// Integers just beyond 2^53 are not exact doubles; ties go to the even
// mantissa, and a single set bit far below the tie breaks it upward.
private let toDoubleCases: [ToDoubleCase] = [
	ToDoubleCase("0", 0),
	ToDoubleCase("1", 1),
	ToDoubleCase("-1", -1),
	ToDoubleCase("9007199254740992", 9007199254740992),
	ToDoubleCase("9007199254740993", 9007199254740992),
	ToDoubleCase("9007199254740994", 9007199254740994),
	ToDoubleCase("9007199254740995", 9007199254740996),
	ToDoubleCase("-9007199254740993", -9007199254740992),
	ToDoubleCase("-9007199254740995", -9007199254740996),
	ToDoubleCase("9223372036854775807", 0x1.0p63),
	ToDoubleCase("18446744073709551615", 0x1.0p64),
	ToDoubleCase("18446744073709551616", 0x1.0p64),
	ToDoubleCase("1180591620717411303424", 0x1.0p70),
	ToDoubleCase("1000000000000000000000000000000", 0x1.93e5939a08ceap99),
]

struct BigIntNumberTheoryTests {
	// MARK: Greatest common divisor

	@Test("the greatest common divisor gives the results of the vector file")
	func gcdMatchesTheVectors() {
		checkVectors(arithmeticVectors, "gcd", fieldCount: 3) { vector in
			let a = big(vector.fields[0])
			let b = big(vector.fields[1])
			let divisor = a.gcd(b)
			if divisor.description != vector.fields[2] {
				return "gcd is \(abbreviated(divisor)), expected \(vector.fields[2].prefix(40))"
			}
			if b.gcd(a) != divisor {
				return "gcd is not commutative"
			}
			if divisor.isNegative {
				return "gcd is negative"
			}
			return nil
		}
	}

	@Test("the greatest common divisor is never negative and gcd(a, 0) is |a|", arguments: [
		("0", "0", "0"), ("0", "-5", "5"), ("-5", "0", "5"), ("-4", "6", "2"), ("-4", "-6", "2"), ("4", "-6", "2"),
		("1180591620717411303424", "34359738368", "34359738368"), ("1", "1180591620717411303424", "1"),
		("18446744073709551616", "18446744073709551615", "1"),
	])
	func gcdOfSmallCases(_ a: String, _ b: String, _ expected: String) {
		#expect(big(a).gcd(big(b)).description == expected)
	}

	@Test("a common factor is found: gcd(f x, f y) is a multiple of f", arguments: [Seed(61), Seed(62)])
	func commonFactor(_ seed: Seed) {
		var generator = SplitMix64(seed: seed.value)
		var failures = 0
		for count in [1, 2, 3, 5, 9, 17, 33] {
			let factor = randomNumber(limbs: count, &generator, negative: false)
			let x = randomNumber(limbs: count, &generator)
			let y = randomNumber(limbs: count + 1, &generator)
			let divisor = (factor * x).gcd(factor * y)
			// The divisor is a multiple of the factor, and divides both.
			let multiple = divisor.floorDivided(by: factor)
			let first = (factor * x).floorDivided(by: divisor)
			let second = (factor * y).floorDivided(by: divisor)
			if multiple.remainder != BigInteger(0) || first.remainder != BigInteger(0) || second.remainder != BigInteger(0) {
				failures += 1
			}
		}
		#expect(failures == 0, "\(seed.testDescription)")
	}

	// MARK: Powers

	@Test("powers give the results of the vector file")
	func powersMatchTheVectors() {
		checkVectors(arithmeticVectors, "pow", fieldCount: 3) { vector in
			let base = big(vector.fields[0])
			guard let exponent = UInt64(vector.fields[1]) else {
				return "exponent \(vector.fields[1]) is not a count"
			}
			guard let power = base.power(exponent) else {
				return "power refused within the default limit"
			}
			if power.description != vector.fields[2] {
				return "power is \(abbreviated(power)), expected \(vector.fields[2].prefix(40))"
			}
			return nil
		}
	}

	@Test("small powers: zero, one, minus one, and the sign of an odd power", arguments: [
		("0", 0, "1"), ("0", 5, "0"), ("5", 0, "1"), ("1", 1000, "1"), ("-1", 1000, "1"), ("-1", 1001, "-1"),
		("-2", 63, "-9223372036854775808"), ("-2", 64, "18446744073709551616"), ("2", 63, "9223372036854775808"),
		("10", 20, "100000000000000000000"), ("3", 41, "36472996377170786403"), ("-3", 41, "-36472996377170786403"),
	])
	func smallPowers(_ base: String, _ exponent: Int, _ expected: String) {
		let power = big(base).power(UInt64(exponent))
		#expect(power?.description == expected)
	}

	@Test("a power longer than the limit is refused, and one that fits is not")
	func powerLimit() {
		let two = BigInteger(2)
		#expect(two.power(200, limit: 1) == nil)
		#expect(two.power(200, limit: 100) == powerOfTwo(200))
		#expect(big("10").power(100_000, limit: 100) == nil)
	}

	// MARK: Integer to floating point

	@Test("an integer converts to the nearest double, ties to even", arguments: toDoubleCases)
	func integerToDouble(_ testCase: ToDoubleCase) {
		let number = big(testCase.text)
		#expect(number.doubleValue == testCase.expected)
	}

	@Test("the rounding looks at every bit below the tie: a sticky bit far down breaks it")
	func stickyBit() {
		// Spacing of doubles at 2^90 is 2^38, so 2^37 is exactly half way.
		let tie = powerOfTwo(90) + powerOfTwo(37)
		#expect(tie.doubleValue == 0x1.0p90)
		let above = tie + BigInteger(1)
		#expect(above.doubleValue == 0x1.0000000000001p90)
		let below = tie - BigInteger(1)
		#expect(below.doubleValue == 0x1.0p90)
		// The same across a limb boundary: the tie and the extra bit are in
		// different limbs.
		let wideTie = powerOfTwo(1000) + powerOfTwo(947)
		#expect(wideTie.doubleValue == 0x1.0p1000)
		#expect((wideTie + BigInteger(1)).doubleValue == 0x1.0000000000001p1000)
		let wideTieOfTwo = powerOfTwo(64) + powerOfTwo(11)
		#expect(wideTieOfTwo.doubleValue == 0x1.0p64)
		#expect((wideTieOfTwo + BigInteger(1)).doubleValue == 0x1.0000000000001p64)
		// A tie goes up when the lower mantissa is odd.
		let odd = powerOfTwo(90) + powerOfTwo(38) + powerOfTwo(37)
		#expect(odd.doubleValue == 0x1.0000000000002p90)
	}

	@Test("beyond the range of a double there is an infinity, and just inside it the largest double")
	func rangeLimits() {
		#expect(powerOfTwo(1023).doubleValue == 0x1.0p1023)
		#expect(powerOfTwo(1024).doubleValue == Double.infinity)
		#expect((-powerOfTwo(1024)).doubleValue == -Double.infinity)
		#expect(powerOfTwo(5000).doubleValue == Double.infinity)
		// 2^1024 - 2^971 is the largest double; 2^1024 - 2^970 is half way
		// to 2^1024 and, ties going to even, rounds to it: an infinity.
		#expect((powerOfTwo(1024) - powerOfTwo(971)).doubleValue == Double.greatestFiniteMagnitude)
		#expect((powerOfTwo(1024) - powerOfTwo(970)).doubleValue == Double.infinity)
		#expect((powerOfTwo(1024) - powerOfTwo(970) - BigInteger(1)).doubleValue == Double.greatestFiniteMagnitude)
	}

	@Test("a double truncated to an integer is exact", arguments: [
		(1e30, "1000000000000000019884624838656"),
		(-1e19, "-10000000000000000000"),
		(2.5, "2"),
		(-2.5, "-2"),
		(0.5, "0"),
		(-0.5, "0"),
		(-0.0, "0"),
		(18446744073709551616.0, "18446744073709551616"),
		(9223372036854775808.0, "9223372036854775808"),
		(-9223372036854775808.0, "-9223372036854775808"),
		(9007199254740992.0, "9007199254740992"),
	])
	func doubleToInteger(_ value: Double, _ expected: String) {
		let number = BigInteger(truncating: value)
		#expect(number?.description == expected)
	}

	@Test("a non-finite double has no integer part")
	func nonFiniteDouble() {
		#expect(BigInteger(truncating: Double.nan) == nil)
		#expect(BigInteger(truncating: Double.infinity) == nil)
		#expect(BigInteger(truncating: -Double.infinity) == nil)
	}

	@Test("the largest double is an integer of 1024 bits that converts back to itself")
	func largestDoubleRoundTrip() throws {
		let number = try #require(BigInteger(truncating: Double.greatestFiniteMagnitude))
		#expect(number.limbs.count == 16)
		#expect(number.doubleValue == Double.greatestFiniteMagnitude)
		#expect(number == powerOfTwo(1024) - powerOfTwo(971))
	}

	// MARK: Quotient to floating point

	@Test("a quotient converts to the nearest double, rounded once", arguments: [
		("3", "1", 3.0), ("1", "3", 0x1.5555555555555p-2), ("-1", "3", -0x1.5555555555555p-2), ("1", "-3", -0x1.5555555555555p-2),
		("0", "5", 0.0), ("1180591620717411303424", "3", 0x1.5555555555555p68),
		("1180591620717411303425", "1180591620717411303424", 1.0), ("18446744073709551615", "18446744073709551616", 1.0),
	])
	func quotientToDouble(_ numerator: String, _ denominator: String, _ expected: Double) {
		let quotient = BigInteger.ratio(big(numerator), big(denominator))
		#expect(quotient == expected)
	}

	@Test("a quotient of two numbers far beyond the range of a double is still exact")
	func quotientOfHugeNumbers() {
		#expect(BigInteger.ratio(powerOfTwo(2000), powerOfTwo(1990)) == 1024.0)
		#expect(BigInteger.ratio(big("10").power(400)!, big("10").power(399)!) == 10.0)
		#expect(BigInteger.ratio(big("10").power(400)! + BigInteger(1), big("10").power(399)!) == 10.0)
		let ratio = BigInteger.ratio(big("3").power(700)!, big("3").power(699)!)
		#expect(ratio == 3.0)
		#expect(BigInteger.ratio(powerOfTwo(1030), big("3").power(30)!) == 0x1.5dfaa697ec6f7p982)
		#expect(BigInteger.ratio(big("123456789012345678901234567890"), big("987654321098765432109876543210")) == 0x1.ffffffb1b9669p-4)
	}

	// The quotient is rounded once, to the precision the result has: in the
	// denormalized range that is fewer than 53 bits, and rounding to 53 bits
	// first would round twice. A unit is the smallest positive double, 2^-1074.
	@Test("a quotient in the denormalized range is rounded once, ties to even", arguments: [
		("1", 1074, 1.0), ("1", 1075, 0.0), ("3", 1075, 2.0), ("1", 1076, 0.0), ("3", 1076, 1.0), ("5", 1076, 1.0), ("7", 1076, 2.0),
	])
	func denormalizedQuotient(_ numerator: String, _ denominatorBits: Int, _ units: Double) {
		let quotient = BigInteger.ratio(big(numerator), powerOfTwo(denominatorBits))
		#expect(quotient == units * Double.leastNonzeroMagnitude)
		#expect(quotient.sign == .plus)
	}

	@Test("a quotient below half the smallest double is zero")
	func quotientUnderflows() {
		#expect(BigInteger.ratio(BigInteger(1), big("10").power(330)!) == 0)
		#expect(BigInteger.ratio(BigInteger(1), powerOfTwo(5000)) == 0)
	}
}
