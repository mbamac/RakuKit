// Shared helpers of the tests of big integers: the vector files with
// independently computed results and results of the language itself, a generator of random
// operands, and the reporting of mismatches with the seed and the line.
//
// The vector files live in `Tests/Vectors/`, outside the directory of any
// test target so that the package does not take them for resources. The
// scripts `scripts/vectors/bigint-vectors.sh` and
// `scripts/vectors/bigint-bitwise-vectors.raku` write them; a file that is
// missing is reported as a problem of the environment and never lets a test
// pass quietly.

import Foundation
import RakuKitCore
import Testing

// MARK: Vector files

/// One line of a vector file: an operation name and its fields, all decimal
/// numbers written out.
struct BigVector: Sendable {
	let operation: String
	let fields: [String]
	/// The line number in the file, counted from 1.
	let line: Int
}

/// A vector file read into memory.
struct VectorFile: Sendable {
	let name: String
	let seed: String
	let vectors: [BigVector]

	/// The vectors of one operation, in file order.
	func ofOperation(_ operation: String) -> [BigVector] {
		vectors.filter { $0.operation == operation }
	}
}

private let vectorsDirectory = URL(fileURLWithPath: #filePath)
	.deletingLastPathComponent()
	.deletingLastPathComponent()
	.appendingPathComponent("Vectors", isDirectory: true)

/// Reads a vector file of `Tests/Vectors/`.
func loadVectorFile(_ name: String) -> VectorFile {
	let url = vectorsDirectory.appendingPathComponent(name)
	let text: String
	do {
		text = try String(contentsOf: url, encoding: .utf8)
	} catch {
		Issue.record("the vector file \(url.path) cannot be read (\(error)); see scripts/vectors/")
		return VectorFile(name: name, seed: "unknown", vectors: [])
	}
	var seed = "unknown"
	var vectors: [BigVector] = []
	var number = 0
	for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
		number += 1
		if line.isEmpty {
			continue
		}
		if line.hasPrefix("# seed ") {
			seed = String(line.dropFirst("# seed ".count))
			continue
		}
		if line.hasPrefix("#") {
			continue
		}
		let parts = line.split(separator: " ").map(String.init)
		vectors.append(BigVector(operation: parts[0], fields: Array(parts.dropFirst()), line: number))
	}
	return VectorFile(name: name, seed: seed, vectors: vectors)
}

let arithmeticVectors = loadVectorFile("bigint-arithmetic.txt")
let bitwiseVectors = loadVectorFile("bigint-bitwise.txt")

// MARK: Numbers

/// A number from decimal text; the text is part of the test, so a malformed
/// one is a mistake of the test.
func big(_ text: String) -> BigInteger {
	guard let number = BigInteger(decimal: text) else {
		preconditionFailure("not a decimal number: \(text)")
	}
	return number
}

/// A short form of a number for messages: the first digits and the length.
func abbreviated(_ number: BigInteger) -> String {
	let text = number.description
	if text.count <= 48 {
		return text
	}
	return "\(text.prefix(40))... (\(text.count) characters)"
}

/// 2^bits as a number.
func powerOfTwo(_ bits: Int) -> BigInteger {
	BigInteger(1).shiftedLeft(by: bits)
}

/// Runs a check over the vectors of one operation and records one issue
/// naming the file, the seed and the first lines that failed.
///
/// - Parameters:
///   - file: The vectors.
///   - operation: The operation name on the lines to check.
///   - fieldCount: How many fields a line has.
///   - check: Returns `nil` when the vector holds, or a description of how
///     it does not.
func checkVectors(
	_ file: VectorFile,
	_ operation: String,
	fieldCount: Int,
	sourceLocation: SourceLocation = #_sourceLocation,
	_ check: (BigVector) -> String?
) {
	let vectors = file.ofOperation(operation)
	#expect(!vectors.isEmpty, "\(file.name) has no \(operation) vectors", sourceLocation: sourceLocation)
	var failures: [String] = []
	var failed = 0
	for vector in vectors {
		guard vector.fields.count == fieldCount else {
			failed += 1
			failures.append("line \(vector.line): \(vector.fields.count) fields, expected \(fieldCount)")
			continue
		}
		if let problem = check(vector) {
			failed += 1
			if failures.count < 5 {
				failures.append("line \(vector.line): \(problem)")
			}
		}
	}
	if failed > 0 {
		Issue.record(
			"\(failed) of \(vectors.count) \(operation) vectors failed (\(file.name), seed \(file.seed)):\n\(failures.joined(separator: "\n"))",
			sourceLocation: sourceLocation
		)
	}
}

// MARK: Random operands

/// A random number of the given number of limbs, whose limbs are often the
/// awkward ones: all zero bits, all one bits, the top bit alone, one.
func randomNumber(limbs: Int, _ generator: inout SplitMix64, negative: Bool? = nil) -> BigInteger {
	var parts: [UInt64] = []
	parts.reserveCapacity(limbs)
	var index = 0
	while index < limbs {
		switch generator.next() % 8 {
		case 0: parts.append(0)
		case 1: parts.append(UInt64.max)
		case 2: parts.append(0x8000_0000_0000_0000)
		case 3: parts.append(1)
		default: parts.append(generator.next())
		}
		index += 1
	}
	// A top limb of zero would shorten the number; the tests that ask for a
	// length want it.
	if parts.isEmpty {
		parts.append(1)
	}
	if parts[parts.count - 1] == 0 {
		parts[parts.count - 1] = generator.next() | 1
	}
	let sign = negative ?? (generator.next() & 1 == 1)
	return BigInteger(limbs: parts, isNegative: sign)
}

/// Operand lengths in limbs that sit on both sides of the thresholds of the
/// splitting multiplication and of the division, and a few beyond 128.
let interestingLimbCounts: [Int] = [1, 2, 3, 4, 7, 8, 9, 15, 16, 17, 31, 39, 40, 41, 42, 63, 64, 65, 80, 127, 128, 129, 150, 257]

/// The seed of a random test, printed with every failure.
struct Seed: Sendable, CustomTestStringConvertible {
	let value: UInt64

	init(_ value: UInt64) {
		self.value = value
	}

	var testDescription: String { "seed \(value)" }
}

// MARK: Raw limbs

/// A copy of limbs as an array, for the kernels that work on pointers.
func limbs(of number: BigInteger) -> [UInt64] {
	number.limbs
}

/// A number from the first `count` limbs of an array (zero limbs on top
/// allowed).
func number(from limbs: [UInt64], count: Int) -> BigInteger {
	BigInteger(limbs: Array(limbs[0..<count]))
}
