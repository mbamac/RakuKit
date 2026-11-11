// Tests of the bitwise operations and shifts of big integers, which have the
// meaning they have on two's complement numbers of unlimited width: a
// negative number has infinitely many one bits on top, and a right shift
// rounds toward negative infinity.
//
// Expected values come from running the language
// (`scripts/vectors/bigint-bitwise-vectors.raku` writes
// Tests/Vectors/bigint-bitwise.txt), from the independently computed
// vectors for the shifts (`scripts/vectors/bigint-vectors.sh`), and from the rows of the
// specification written out below.

import RakuKitCore
import Testing

/// A bitwise operation on two integers and its result, as decimal text.
struct BitwiseCase: Sendable, CustomTestStringConvertible {
	enum Operation: Sendable {
		case and
		case or
		case xor
		case not
		case shiftLeft
		case shiftRight
	}

	let operation: Operation
	let a: String
	let b: String
	let expected: String

	init(_ operation: Operation, _ a: String, _ b: String, _ expected: String) {
		self.operation = operation
		self.a = a
		self.b = b
		self.expected = expected
	}

	var testDescription: String { "\(operation) \(a) \(b)" }

	func result() -> BigInteger {
		let x = big(a)
		switch operation {
		case .and: return x.bitwise(.and, big(b))
		case .or: return x.bitwise(.or, big(b))
		case .xor: return x.bitwise(.xor, big(b))
		case .not: return x.bitwiseNot
		case .shiftLeft: return x.shiftedLeft(by: Int(b)!)
		case .shiftRight: return x.shiftedRight(by: Int(b)!)
		}
	}
}

// The bitwise rows of the specification, and the cases around them.
private let bitwiseCases: [BitwiseCase] = [
	BitwiseCase(.and, "-5", "3", "3"),
	BitwiseCase(.or, "-5", "3", "-5"),
	BitwiseCase(.xor, "-5", "3", "-8"),
	BitwiseCase(.not, "5", "", "-6"),
	BitwiseCase(.not, "-5", "", "4"),
	BitwiseCase(.not, "0", "", "-1"),
	BitwiseCase(.or, "-1180591620717411303424", "1", "-1180591620717411303423"),
	BitwiseCase(.xor, "-1180591620717411303424", "1180591620717411303424", "-2361183241434822606848"),
	BitwiseCase(.not, "1180591620717411303424", "", "-1180591620717411303425"),
	BitwiseCase(.shiftRight, "-5", "1", "-3"),
	BitwiseCase(.shiftRight, "-1", "100", "-1"),
	BitwiseCase(.shiftRight, "5", "100", "0"),
	BitwiseCase(.shiftRight, "-1180591620717411303425", "3", "-147573952589676412929"),
	BitwiseCase(.shiftLeft, "1", "100", "1267650600228229401496703205376"),
	// The result of a negative operand with every bit of the low limbs set.
	BitwiseCase(.and, "-18446744073709551616", "18446744073709551615", "0"),
	BitwiseCase(.or, "-18446744073709551616", "18446744073709551615", "-1"),
	BitwiseCase(.xor, "-18446744073709551616", "18446744073709551615", "-1"),
	BitwiseCase(.and, "-1", "340282366920938463463374607431768211455", "340282366920938463463374607431768211455"),
	BitwiseCase(.or, "-1", "340282366920938463463374607431768211455", "-1"),
	BitwiseCase(.xor, "-1", "340282366920938463463374607431768211455", "-340282366920938463463374607431768211456"),
	BitwiseCase(.and, "-340282366920938463463374607431768211456", "-18446744073709551616", "-340282366920938463463374607431768211456"),
	BitwiseCase(.or, "-340282366920938463463374607431768211456", "-18446744073709551616", "-18446744073709551616"),
	BitwiseCase(.xor, "-340282366920938463463374607431768211456", "-18446744073709551616", "340282366920938463444927863358058659840"),
	// Shifts across limb boundaries and to nothing.
	BitwiseCase(.shiftLeft, "1", "63", "9223372036854775808"),
	BitwiseCase(.shiftLeft, "1", "64", "18446744073709551616"),
	BitwiseCase(.shiftLeft, "-1", "64", "-18446744073709551616"),
	BitwiseCase(.shiftLeft, "0", "1000", "0"),
	BitwiseCase(.shiftRight, "18446744073709551616", "64", "1"),
	BitwiseCase(.shiftRight, "18446744073709551616", "65", "0"),
	BitwiseCase(.shiftRight, "-18446744073709551616", "64", "-1"),
	BitwiseCase(.shiftRight, "-18446744073709551616", "65", "-1"),
	BitwiseCase(.shiftRight, "-18446744073709551617", "64", "-2"),
	BitwiseCase(.shiftRight, "-1", "0", "-1"),
	BitwiseCase(.shiftRight, "-340282366920938463463374607431768211455", "128", "-1"),
	BitwiseCase(.shiftRight, "-340282366920938463463374607431768211456", "128", "-1"),
	BitwiseCase(.shiftRight, "-340282366920938463463374607431768211457", "128", "-2"),
]

struct BigIntBitwiseTests {
	@Test("bitwise operations and shifts on rows of the specification and their neighbours", arguments: bitwiseCases)
	func rows(_ testCase: BitwiseCase) {
		#expect(testCase.result().description == testCase.expected)
	}

	// MARK: Vectors

	@Test("and, or and exclusive or give the expected results")
	func binaryOperationsMatchTheVectors() {
		let operations: [(String, BigIntKernel.BitOperation)] = [("and", .and), ("or", .or), ("xor", .xor)]
		for (name, operation) in operations {
			checkVectors(bitwiseVectors, name, fieldCount: 3) { vector in
				let a = big(vector.fields[0])
				let b = big(vector.fields[1])
				let result = a.bitwise(operation, b)
				if result.description != vector.fields[2] {
					return "\(name) is \(abbreviated(result)), expected \(vector.fields[2].prefix(40))"
				}
				if b.bitwise(operation, a) != result {
					return "\(name) is not commutative"
				}
				return nil
			}
		}
	}

	@Test("negation of every bit gives the expected results")
	func notMatchesTheVectors() {
		checkVectors(bitwiseVectors, "not", fieldCount: 2) { vector in
			let a = big(vector.fields[0])
			let result = a.bitwiseNot
			if result.description != vector.fields[1] {
				return "not is \(abbreviated(result)), expected \(vector.fields[1].prefix(40))"
			}
			if result.bitwiseNot != a {
				return "not is not its own inverse"
			}
			return nil
		}
	}

	@Test("left and right shifts give the results of the vector file")
	func shiftsMatchTheVectors() {
		checkVectors(arithmeticVectors, "shl", fieldCount: 3) { vector in
			let a = big(vector.fields[0])
			let count = Int(vector.fields[1])!
			let result = a.shiftedLeft(by: count)
			return result.description == vector.fields[2] ? nil : "shifted left is \(abbreviated(result)), expected \(vector.fields[2].prefix(40))"
		}
		checkVectors(arithmeticVectors, "shr", fieldCount: 3) { vector in
			let a = big(vector.fields[0])
			let count = Int(vector.fields[1])!
			let result = a.shiftedRight(by: count)
			return result.description == vector.fields[2] ? nil : "shifted right is \(abbreviated(result)), expected \(vector.fields[2].prefix(40))"
		}
	}

	// MARK: Identities of random numbers

	@Test("the laws of two's complement hold for random numbers", arguments: [Seed(41), Seed(42), Seed(0xB175)])
	func randomLaws(_ seed: Seed) {
		var generator = SplitMix64(seed: seed.value)
		var failures = 0
		for count in interestingLimbCounts {
			for other in [1, count, count + 2] {
				let a = randomNumber(limbs: count, &generator)
				let b = randomNumber(limbs: other, &generator)
				let and = a.bitwise(.and, b)
				let or = a.bitwise(.or, b)
				let xor = a.bitwise(.xor, b)
				// De Morgan, and the sum split into the bits that add
				// without a carry and those that carry.
				let notA = a.bitwiseNot
				let notB = b.bitwiseNot
				var holds: [Bool] = []
				holds.append(and.bitwiseNot == notA.bitwise(.or, notB))
				holds.append(or.bitwiseNot == notA.bitwise(.and, notB))
				holds.append(xor == or - and)
				holds.append(a + b == xor + and.shiftedLeft(by: 1))
				holds.append(notA == -a - BigInteger(1))
				holds.append(a.bitwise(.xor, a) == BigInteger(0))
				holds.append(a.bitwise(.and, a) == a)
				holds.append(a.bitwise(.or, BigInteger(0)) == a)
				holds.append(a.bitwise(.and, BigInteger(-1)) == a)
				let ok = !holds.contains(false)
				if !ok {
					failures += 1
					if failures <= 3 {
						Issue.record("laws failed for \(count) and \(other) limbs (\(seed.testDescription))")
					}
				}
			}
		}
		#expect(failures == 0, "\(seed.testDescription)")
	}

	@Test("a left shift is a multiplication by a power of two and a right shift a floored division by it", arguments: [Seed(51), Seed(52)])
	func shiftsAreArithmetic(_ seed: Seed) {
		var generator = SplitMix64(seed: seed.value)
		var failures = 0
		for count in interestingLimbCounts {
			let a = randomNumber(limbs: count, &generator)
			for bits in [0, 1, 7, 63, 64, 65, 127, 128, 129, 64 * count, 64 * count + 1] {
				let power = powerOfTwo(bits)
				let left = a.shiftedLeft(by: bits)
				let right = a.shiftedRight(by: bits)
				let division = a.floorDivided(by: power)
				if left != a * power || right != division.quotient {
					failures += 1
					if failures <= 3 {
						Issue.record("shift by \(bits) of \(count) limbs (\(seed.testDescription))")
					}
				}
			}
		}
		#expect(failures == 0, "\(seed.testDescription)")
	}
}
