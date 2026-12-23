// Tests of the integer kernels behind the number functions: division that
// gives quotient and remainder at once, bit lengths, trailing zeros, the
// conversion of a number or a quotient to a significand and an exponent,
// and the digits in a radix.
//
// Expected values are computed independently
// (`scripts/vectors/number-kernel-vectors.sh scaling` writes
// Tests/Vectors/numbers/scaling.txt).

import RakuKitCore
import Testing

private let scalingVectors = loadVectorFile("numbers/scaling.txt")

/// The significand of a vector: `s` of `s * 2^-53`, zero for zero.
private func significand(_ text: String) -> Double {
	guard let number = UInt64(text) else {
		preconditionFailure("not a significand: \(text)")
	}
	return Double(number) * 0x1.0p-53
}

struct BigIntScalingTests {
	@Test("one division gives the floored quotient and the remainder", arguments: HeapMode.allCases)
	func divideWithRemainder(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let vectors = scalingVectors.ofOperation("divrem")
		var failures: [String] = []
		for vector in vectors {
			let a = rootedInt(&runtime, vector.fields[0])
			let b = rootedInt(&runtime, vector.fields[1])
			let pair = runtime.intDivideWithRemainder(a, b)
			_ = runtime.heap.addPermanentRoot(pair.quotient)
			_ = runtime.heap.addPermanentRoot(pair.remainder)
			let quotient = runtime.heap.intDecimalString(pair.quotient)
			let remainder = runtime.heap.intDecimalString(pair.remainder)
			if quotient != vector.fields[2] || remainder != vector.fields[3] {
				failures.append("line \(vector.line): got \(quotient.prefix(40)) rem \(remainder.prefix(40))")
			}
		}
		reportVectorFailures(failures, of: vectors.count, operation: "divrem", file: scalingVectors)
	}

	@Test("the length in bits is that of the magnitude, zero for zero", arguments: HeapMode.allCases)
	func bitLength(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let vectors = scalingVectors.ofOperation("bitlength")
		var failures: [String] = []
		for vector in vectors {
			let a = rootedInt(&runtime, vector.fields[0])
			let length = runtime.intBitLength(a)
			if "\(length)" != vector.fields[1] {
				failures.append("line \(vector.line): got \(length), expected \(vector.fields[1])")
			}
		}
		reportVectorFailures(failures, of: vectors.count, operation: "bitlength", file: scalingVectors)
	}

	@Test("the trailing zero bits of the magnitude, nil for zero", arguments: HeapMode.allCases)
	func trailingZeroBits(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let vectors = scalingVectors.ofOperation("trailingzeros")
		var failures: [String] = []
		for vector in vectors {
			let a = rootedInt(&runtime, vector.fields[0])
			let count = runtime.intTrailingZeroBits(a)
			let text = count.map { "\($0)" } ?? "none"
			if text != vector.fields[1] {
				failures.append("line \(vector.line): got \(text), expected \(vector.fields[1])")
			}
		}
		reportVectorFailures(failures, of: vectors.count, operation: "trailingzeros", file: scalingVectors)
	}

	@Test("a number is a significand in 0.5..<1 and a power of two, rounded once to even", arguments: HeapMode.allCases)
	func scaledNum(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let vectors = scalingVectors.ofOperation("scaled")
		var failures: [String] = []
		for vector in vectors {
			let a = rootedInt(&runtime, vector.fields[0])
			let found = runtime.intScaledNum(a)
			if found.significand != significand(vector.fields[1]) || "\(found.exponent)" != vector.fields[2] {
				failures.append("line \(vector.line): got \(found.significand) * 2^\(found.exponent)")
			}
		}
		reportVectorFailures(failures, of: vectors.count, operation: "scaled", file: scalingVectors)
	}

	@Test("a quotient is scaled in the same way, however large its parts", arguments: HeapMode.allCases)
	func ratioScaledNum(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let vectors = scalingVectors.ofOperation("ratio")
		var failures: [String] = []
		for vector in vectors {
			let numerator = rootedInt(&runtime, vector.fields[0])
			let denominator = rootedInt(&runtime, vector.fields[1])
			let found = runtime.intRatioScaledNum(numerator, denominator)
			if found.significand != significand(vector.fields[2]) || "\(found.exponent)" != vector.fields[3] {
				failures.append("line \(vector.line): got \(found.significand) * 2^\(found.exponent)")
			}
		}
		reportVectorFailures(failures, of: vectors.count, operation: "ratio", file: scalingVectors)
	}

	@Test("digits in a radix from 2 to 36, upper case and without sign", arguments: HeapMode.allCases)
	func digits(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let vectors = scalingVectors.ofOperation("digits")
		var failures: [String] = []
		for vector in vectors {
			let a = rootedInt(&runtime, vector.fields[0])
			guard let radix = Int(vector.fields[1]) else {
				failures.append("line \(vector.line): bad radix")
				continue
			}
			let text = runtime.intDigits(a, radix: radix)
			if text != vector.fields[2] {
				failures.append("line \(vector.line): radix \(radix): got \(text.prefix(40)), expected \(vector.fields[2].prefix(40))")
			}
		}
		reportVectorFailures(failures, of: vectors.count, operation: "digits", file: scalingVectors)
	}

	@Test("a conversion with an exponent far beyond a double is not an infinity")
	func hugeExponent() throws {
		var runtime = try makeVMRuntime(.plain)
		let number = rootedInt(&runtime, "1" + String(repeating: "0", count: 2000))
		let found = runtime.intScaledNum(number)
		#expect(found.significand >= 0.5 && found.significand < 1)
		#expect(found.exponent == 6644)
	}
}
