// Tests of the text of big integers: decimal text in both directions, with
// the pieces of 19 digits the kernels work in, and digits in the other bases
// (the powers of two by shifts, the rest by pieces).
//
// Expected values are written out by hand, built from powers of ten and of
// two by the arithmetic that the arithmetic vectors check, or taken from the
// vectors themselves.

import RakuKitCore
import Testing

/// Digit values (not characters) of a number written in a radix, most
/// significant first.
private func digitValues(_ text: String) -> [UInt8] {
	text.utf8.map { byte in
		if byte >= 48 && byte <= 57 {
			return byte - 48
		}
		if byte >= 97 && byte <= 122 {
			return byte - 97 + 10
		}
		return byte - 65 + 10
	}
}

/// A number from digits by Horner's rule, with plain big-integer arithmetic:
/// a way to the value that shares nothing with the parsing kernel.
private func hornerValue(_ digits: [UInt8], radix: Int) -> BigInteger {
	var value = BigInteger(0)
	let base = BigInteger(Int64(radix))
	for digit in digits {
		value = value * base + BigInteger(Int64(digit))
	}
	return value
}

/// A text and the number it has to read as.
struct ReadCase: Sendable, CustomTestStringConvertible {
	let digits: String
	let radix: Int
	let value: String

	init(_ digits: String, _ radix: Int, _ value: String) {
		self.digits = digits
		self.radix = radix
		self.value = value
	}

	var testDescription: String { "\(digits) in base \(radix)" }
}

private let readCases: [ReadCase] = [
	ReadCase("ff", 16, "255"),
	ReadCase("FFFFFFFFFFFFFFFF", 16, "18446744073709551615"),
	ReadCase("10000000000000000", 16, "18446744073709551616"),
	ReadCase("FFFFFFFFFFFFFFFFFF", 16, "4722366482869645213695"),
	ReadCase("1", 2, "1"),
	ReadCase("1000000000000000000000000000000000000000000000000000000000000000", 2, "9223372036854775808"),
	ReadCase("1111111111111111111111111111111111111111111111111111111111111111", 2, "18446744073709551615"),
	ReadCase("11111111111111111111111111111111111111111111111111111111111111111", 2, "36893488147419103231"),
	ReadCase("777", 8, "511"),
	ReadCase("1000000000000000000000", 8, "9223372036854775808"),
	ReadCase("2000000000000000000000", 8, "18446744073709551616"),
	ReadCase("zz", 36, "1295"),
	ReadCase("0", 36, "0"),
	ReadCase("000", 2, "0"),
	ReadCase("0001", 16, "1"),
	ReadCase("v", 32, "31"),
	ReadCase("vvvvvvvvvvvvv", 32, "36893488147419103231"),
	ReadCase("10000000000000", 32, "36893488147419103232"),
	ReadCase("12", 3, "5"),
	ReadCase("2222222222222222222222222222222222222222", 3, "12157665459056928800"),
	ReadCase("zzzzzzzzzzzzzzzzzzzzzzzzzzzzzz", 36, "48873677980689257489322752273774603865660850175"),
]

struct BigIntTextTests {
	// MARK: Decimal text

	@Test("powers of ten print as a one and zeros, whatever the piece boundaries", arguments: Array(0...120))
	func powersOfTen(_ exponent: Int) {
		var number = BigInteger(1)
		let ten = BigInteger(10)
		var index = 0
		while index < exponent {
			number = number * ten
			index += 1
		}
		let expected = "1" + String(repeating: "0", count: exponent)
		#expect(number.description == expected)
		#expect(BigInteger(decimal: expected) == number)
		#expect(BigInteger(decimal: "-" + expected) == -number)
	}

	// 10^19 is the size of a piece: 19 digits fill a limb nearly, and the
	// numbers around it show whether a boundary produces an extra piece, a
	// missing one, or a lost zero.
	@Test("numbers around the sizes of the pieces of 19 digits", arguments: [
		"9999999999999999999", "10000000000000000000", "10000000000000000001", "18446744073709551615", "18446744073709551616",
		"99999999999999999999999999999999999999", "100000000000000000000000000000000000000", "100000000000000000000000000000000000001",
		"99999999999999999999999999999999999999999999999999999999",
		"1000000000000000000000000000000000000000000000000000000000",
		"1000000000000000000000000000000000000000000000000000000000",
		"1000000000000000000000000000000000000010000000000000000000",
		"1000000000000000000000000000000000000000000000000000000001",
		"10000000000000000000000000000000000000000000000000000000005",
	] as [String])
	func pieceBoundaries(_ text: String) {
		let number = big(text)
		#expect(number.description == text)
		#expect((-number).description == "-" + text)
		// The same number by pieces: a number and the sum of its parts.
		let ten19 = big("10000000000000000000")
		let again = number.floorDivided(by: ten19)
		let product: BigInteger = again.quotient * ten19
		let rebuilt: BigInteger = product + again.remainder
		#expect(rebuilt.description == text)
	}

	@Test("leading zeros and a plus sign are accepted, the text is not changed by them")
	func acceptedForms() {
		#expect(big("000123").description == "123")
		#expect(big("+5").description == "5")
		#expect(big("-000").description == "0")
		#expect(big("+0").description == "0")
		#expect(big("0000000000000000000000000000000000000042").description == "42")
	}

	@Test("text that is not a decimal number is refused", arguments: ["", "+", "-", "1a", " 1", "1 ", "1_000", "--1", "+-1", "1.5", "0x10", "١٢"])
	func refusedForms(_ text: String) {
		#expect(BigInteger(decimal: text) == nil)
	}

	@Test("decimal text and back for random numbers", arguments: [Seed(31), Seed(32)])
	func randomRoundTrip(_ seed: Seed) {
		var generator = SplitMix64(seed: seed.value)
		var failures = 0
		for count in interestingLimbCounts {
			let number = randomNumber(limbs: count, &generator)
			let text = number.description
			let parsed = BigInteger(decimal: text)
			if parsed != number {
				failures += 1
				if failures <= 3 {
					Issue.record("\(count) limbs do not survive the trip through decimal text (\(seed.testDescription))")
				}
			}
			// The length of the text is a check that needs no arithmetic: a
			// number of n limbs has between 19.26 (n - 1) and 19.27 n digits.
			let digits = text.count - (number.isNegative ? 1 : 0)
			if count >= 2 && (Double(digits) > 19.27 * Double(count) + 1 || Double(digits) < 19.26 * Double(count - 1)) {
				failures += 1
				Issue.record("\(count) limbs print \(digits) digits (\(seed.testDescription))")
			}
		}
		#expect(failures == 0, "\(seed.testDescription)")
	}

	@Test("the numbers of the vector file read and print identically")
	func vectorsRoundTrip() {
		checkVectors(arithmeticVectors, "mul", fieldCount: 3) { vector in
			for field in vector.fields {
				let number = big(field)
				if number.description != field {
					return "\(abbreviated(number)) does not print as it was written"
				}
			}
			return nil
		}
	}

	// MARK: Other bases

	@Test("digits in the other bases", arguments: readCases)
	func digitsInOtherBases(_ testCase: ReadCase) {
		let digits = digitValues(testCase.digits)
		let number = BigInteger(digits: digits, radix: testCase.radix)
		#expect(number.description == testCase.value)
		let negative = BigInteger(digits: digits, radix: testCase.radix, isNegative: true)
		#expect(negative == -number)
		#expect(number == hornerValue(digits, radix: testCase.radix))
	}

	@Test("random digits in every radix agree with Horner's rule", arguments: Array(2...36))
	func randomDigits(_ radix: Int) {
		var generator = SplitMix64(seed: UInt64(radix) * 77)
		var failures = 0
		for count in [1, 2, 5, 11, 12, 13, 19, 20, 37, 64, 65, 100, 257, 600] {
			var digits: [UInt8] = []
			var index = 0
			while index < count {
				digits.append(UInt8(generator.next() % UInt64(radix)))
				index += 1
			}
			let number = BigInteger(digits: digits, radix: radix)
			if number != hornerValue(digits, radix: radix) {
				failures += 1
			}
		}
		#expect(failures == 0, "radix \(radix)")
	}

	@Test("a text with every digit of a power-of-two radix set reads as one less than a power of two", arguments: [2, 4, 8, 16, 32])
	func allDigitsSet(_ radix: Int) {
		let width = radix.trailingZeroBitCount
		for count in [1, 13, 14, 15, 16, 17, 21, 22, 23, 64, 65, 100] {
			let digits = [UInt8](repeating: UInt8(radix - 1), count: count)
			let number = BigInteger(digits: digits, radix: radix)
			#expect(number == powerOfTwo(count * width) - BigInteger(1), "\(count) digits of radix \(radix)")
		}
	}

	// MARK: The kernels

	@Test("the piece cutter gives pieces of 19 digits, least significant first")
	func decimalChunks() {
		// 10^19 is below 2^64, so it is one limb; cut into pieces it is
		// a zero and a one.
		var work: [UInt64] = [10_000_000_000_000_000_000]
		var chunks = [UInt64](repeating: 0xFFFF, count: BigIntKernel.decimalChunkCapacity(1))
		let produced = work.withUnsafeMutableBufferPointer { workBuffer in
			chunks.withUnsafeMutableBufferPointer { chunkBuffer in
				BigIntKernel.decimalChunks(chunkBuffer.baseAddress!, workBuffer.baseAddress!, 1)
			}
		}
		#expect(produced == 2)
		#expect(Array(chunks[0..<2]) == [0, 1])

		// 2^64 = 18446744073709551616 = 1 * 10^19 + 8446744073709551616.
		var second: [UInt64] = [0, 1]
		var pieces = [UInt64](repeating: 0xFFFF, count: BigIntKernel.decimalChunkCapacity(2))
		let count = second.withUnsafeMutableBufferPointer { workBuffer in
			pieces.withUnsafeMutableBufferPointer { chunkBuffer in
				BigIntKernel.decimalChunks(chunkBuffer.baseAddress!, workBuffer.baseAddress!, 2)
			}
		}
		#expect(count == 2)
		#expect(Array(pieces[0..<2]) == [8_446_744_073_709_551_616, 1])
	}

	@Test("the parsing kernel reads digits into limbs and reports the length")
	func parseKernel() {
		// 10^19 + 5 has twenty digits and still fits one limb.
		let small: [UInt8] = [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5]
		var smallLimbs = [UInt64](repeating: 0xAAAA, count: BigIntKernel.parseCapacity(digitCount: small.count, radix: 10))
		let smallCount = small.withUnsafeBufferPointer { digitBuffer in
			smallLimbs.withUnsafeMutableBufferPointer { out in
				BigIntKernel.parse(out.baseAddress!, digitBuffer.baseAddress!, small.count, radix: 10)
			}
		}
		#expect(smallCount == 1)
		#expect(smallLimbs[0] == 10_000_000_000_000_000_005)

		// 2^64 = 18446744073709551616 needs a second limb.
		let wide = digitValues("18446744073709551616")
		var wideLimbs = [UInt64](repeating: 0xAAAA, count: BigIntKernel.parseCapacity(digitCount: wide.count, radix: 10))
		let wideCount = wide.withUnsafeBufferPointer { digitBuffer in
			wideLimbs.withUnsafeMutableBufferPointer { out in
				BigIntKernel.parse(out.baseAddress!, digitBuffer.baseAddress!, wide.count, radix: 10)
			}
		}
		#expect(wideCount == 2)
		#expect(Array(wideLimbs[0..<2]) == [0, 1])

		// Hexadecimal digits are placed as bits.
		let hex = digitValues("1FFFFFFFFFFFFFFFF")
		var hexLimbs = [UInt64](repeating: 0xAAAA, count: BigIntKernel.parseCapacity(digitCount: hex.count, radix: 16))
		let hexCount = hex.withUnsafeBufferPointer { digitBuffer in
			hexLimbs.withUnsafeMutableBufferPointer { out in
				BigIntKernel.parse(out.baseAddress!, digitBuffer.baseAddress!, hex.count, radix: 16)
			}
		}
		#expect(hexCount == 2)
		#expect(Array(hexLimbs[0..<2]) == [UInt64.max, 1])
	}
}
