// Tests of multiplication of big integers: the quadratic loop and the
// splitting method, below and above the operand length where one gives way
// to the other, for operands of equal and of very unequal lengths.
//
// The results of both methods have to agree with each other and with the
// independently computed vectors (`scripts/vectors/bigint-vectors.sh` writes
// Tests/Vectors/bigint-arithmetic.txt).
// The kernels are also run on raw buffers with guard words behind the
// result and the scratch memory: the size of the scratch memory is computed
// by a function that follows the recursion, and a mistake in it is a write
// outside the buffer, which a comparison of values alone would miss.

import RakuKitCore
import Testing

private let guardWord: UInt64 = 0xA5A5_A5A5_A5A5_A5A5
private let guardCount = 4

/// How a kernel test multiplies.
private enum Method: Sendable, CustomTestStringConvertible {
	case schoolbook
	/// The choosing kernel with this threshold.
	case choosing(threshold: Int)
	/// The balanced splitting kernel with this threshold; equal lengths only.
	case splitting(threshold: Int)

	var testDescription: String {
		switch self {
		case .schoolbook: return "schoolbook"
		case .choosing(let threshold): return "multiply(threshold: \(threshold))"
		case .splitting(let threshold): return "karatsuba(threshold: \(threshold))"
		}
	}
}

/// The product of two limb arrays by a kernel, with whether the guard words
/// behind the result and the scratch memory were left alone. The longer
/// operand comes first.
private func kernelProduct(_ a: [UInt64], _ b: [UInt64], _ method: Method) -> (product: [UInt64], intact: Bool) {
	let scratchCount: Int
	switch method {
	case .schoolbook:
		scratchCount = 0
	case .choosing(let threshold):
		scratchCount = BigIntKernel.multiplyScratchLimbs(a.count, b.count, threshold: threshold)
	case .splitting(let threshold):
		scratchCount = BigIntKernel.karatsubaScratchLimbs(a.count, threshold: threshold)
	}
	var result = [UInt64](repeating: guardWord, count: a.count + b.count + guardCount)
	var scratch = [UInt64](repeating: guardWord, count: scratchCount + guardCount)
	a.withUnsafeBufferPointer { aBuffer in
		b.withUnsafeBufferPointer { bBuffer in
			result.withUnsafeMutableBufferPointer { out in
				scratch.withUnsafeMutableBufferPointer { work in
					let r = out.baseAddress!
					let x = aBuffer.baseAddress!
					let y = bBuffer.baseAddress!
					let s = work.baseAddress!
					switch method {
					case .schoolbook:
						BigIntKernel.multiplySchoolbook(r, x, a.count, y, b.count)
					case .choosing(let threshold):
						BigIntKernel.multiply(r, x, a.count, y, b.count, s, threshold: threshold)
					case .splitting(let threshold):
						BigIntKernel.multiplyKaratsuba(r, x, y, a.count, s, threshold: threshold)
					}
				}
			}
		}
	}
	let resultGuards = result[(a.count + b.count)...]
	let scratchGuards = scratch[scratchCount...]
	let intact = resultGuards.allSatisfy { $0 == guardWord } && scratchGuards.allSatisfy { $0 == guardWord }
	return (Array(result[0..<(a.count + b.count)]), intact)
}

/// Pairs of operand lengths, the longer first: equal lengths on both sides of
/// the thresholds, and very unequal ones, where the longer operand is cut
/// into pieces of the length of the shorter and the last piece is shorter
/// still.
private let lengthPairs: [(Int, Int)] = [
	(1, 1), (2, 2), (8, 8), (9, 9), (16, 16), (17, 17), (31, 31), (39, 39), (40, 40), (41, 41), (64, 64), (65, 65), (128, 128), (129, 129),
	(300, 40), (129, 41), (257, 9), (100, 8), (41, 40), (80, 17), (65, 33), (200, 1), (200, 2), (130, 64), (50, 7), (97, 31), (301, 150),
]

struct BigIntMultiplicationTests {
	// MARK: Vectors

	@Test("both methods and the default give the products of the vector file")
	func productsMatchTheVectors() {
		checkVectors(arithmeticVectors, "mul", fieldCount: 3) { vector in
			let a = big(vector.fields[0])
			let b = big(vector.fields[1])
			let expected = vector.fields[2]
			let quadratic = a.multiplied(by: b, karatsubaThreshold: Int.max)
			let splitting = a.multiplied(by: b, karatsubaThreshold: 8)
			let standard = a * b
			if quadratic.description != expected {
				return "quadratic product is \(abbreviated(quadratic)), expected \(expected.prefix(40))"
			}
			if splitting != quadratic {
				return "splitting product differs from the quadratic one: \(abbreviated(splitting))"
			}
			if standard != quadratic {
				return "default product differs from the quadratic one: \(abbreviated(standard))"
			}
			if b * a != quadratic {
				return "multiplication is not commutative"
			}
			return nil
		}
	}

	// MARK: Methods against each other

	static let seeds: [Seed] = [Seed(11), Seed(12), Seed(0x4B4A5A)]

	@Test("the quadratic loop and the splitting method agree for every pair of lengths", arguments: BigIntMultiplicationTests.seeds)
	func methodsAgree(_ seed: Seed) {
		var generator = SplitMix64(seed: seed.value)
		var failures = 0
		for (longer, shorter) in lengthPairs {
			let a = randomNumber(limbs: longer, &generator)
			let b = randomNumber(limbs: shorter, &generator)
			let quadratic = a.multiplied(by: b, karatsubaThreshold: Int.max)
			var thresholds = [8, 9, 16, 40]
			thresholds.append(BigIntKernel.karatsubaThreshold)
			for threshold in thresholds {
				let other = a.multiplied(by: b, karatsubaThreshold: threshold)
				let swapped = b.multiplied(by: a, karatsubaThreshold: threshold)
				if other != quadratic || swapped != quadratic {
					failures += 1
					if failures <= 3 {
						Issue.record("\(longer) x \(shorter) limbs with threshold \(threshold) differs from the quadratic product (\(seed.testDescription))")
					}
				}
			}
		}
		#expect(failures == 0, "\(seed.testDescription)")
	}

	@Test("the product of two numbers has the sign rule of the language and is zero with a zero factor")
	func signsAndZero() {
		let a = big("123456789012345678901234567890")
		let b = big("-98765432109876543210")
		#expect((a * b).isNegative)
		#expect(!(a * a).isNegative)
		#expect(!(b * b).isNegative)
		#expect((b * b) == (-b) * (-b))
		#expect((a * BigInteger(0)).limbs.isEmpty)
		#expect(!(b * BigInteger(0)).isNegative)
		#expect((BigInteger(0) * a) == BigInteger(0))
		#expect(a * BigInteger(1) == a)
		#expect(a * BigInteger(-1) == -a)
	}

	@Test("the largest operands: all-ones limbs squared, and powers of two")
	func extremeOperands() {
		// (2^k - 1)^2 = 2^2k - 2^(k+1) + 1.
		for limbs in [1, 2, 8, 9, 40, 41, 129] {
			let k = 64 * limbs
			let allOnes = powerOfTwo(k) - big("1")
			let square = allOnes.multiplied(by: allOnes, karatsubaThreshold: 8)
			let expected = powerOfTwo(2 * k) - powerOfTwo(k + 1) + big("1")
			#expect(square == expected, "\(limbs) limbs")
			#expect(allOnes.multiplied(by: allOnes, karatsubaThreshold: Int.max) == expected, "\(limbs) limbs, quadratic")
		}
		let a = powerOfTwo(5000)
		let b = powerOfTwo(3000)
		#expect(a * b == powerOfTwo(8000))
	}

	// MARK: The kernels on raw buffers

	@Test("the schoolbook kernel and the choosing kernel stay inside their buffers and agree", arguments: BigIntMultiplicationTests.seeds)
	func choosingKernelStaysInsideItsBuffers(_ seed: Seed) {
		var generator = SplitMix64(seed: seed.value)
		var failures = 0
		for (longer, shorter) in lengthPairs {
			let a = randomNumber(limbs: longer, &generator, negative: false)
			let b = randomNumber(limbs: shorter, &generator, negative: false)
			let expected = a.multiplied(by: b, karatsubaThreshold: Int.max)
			let methods: [Method] = [.schoolbook, .choosing(threshold: 8), .choosing(threshold: 16), .choosing(threshold: BigIntKernel.karatsubaThreshold)]
			for method in methods {
				let result = kernelProduct(a.limbs, b.limbs, method)
				let value = BigInteger(limbs: result.product)
				if !result.intact || value != expected {
					failures += 1
					if failures <= 4 {
						Issue.record("\(method.testDescription) on \(longer) x \(shorter) limbs: guards intact \(result.intact), value correct \(value == expected) (\(seed.testDescription))")
					}
				}
			}
		}
		#expect(failures == 0, "\(seed.testDescription)")
	}

	@Test("the balanced splitting kernel stays inside its buffers and agrees", arguments: BigIntMultiplicationTests.seeds)
	func splittingKernelStaysInsideItsBuffers(_ seed: Seed) {
		var generator = SplitMix64(seed: seed.value)
		var failures = 0
		for length in [1, 7, 8, 9, 10, 15, 16, 17, 31, 32, 33, 40, 41, 63, 64, 65, 127, 129, 255] {
			let a = randomNumber(limbs: length, &generator, negative: false)
			let b = randomNumber(limbs: length, &generator, negative: false)
			// Limbs of the numbers may be shorter than asked when the top
			// limb is dropped; the generator keeps the length, so equal
			// lengths are equal here.
			guard a.limbs.count == b.limbs.count else {
				continue
			}
			let expected = a.multiplied(by: b, karatsubaThreshold: Int.max)
			for threshold in [8, 9, 40] {
				let result = kernelProduct(a.limbs, b.limbs, .splitting(threshold: threshold))
				let value = BigInteger(limbs: result.product)
				if !result.intact || value != expected {
					failures += 1
					if failures <= 4 {
						Issue.record("karatsuba(threshold: \(threshold)) on \(length) limbs: guards intact \(result.intact), value correct \(value == expected) (\(seed.testDescription))")
					}
				}
			}
		}
		#expect(failures == 0, "\(seed.testDescription)")
	}
}
