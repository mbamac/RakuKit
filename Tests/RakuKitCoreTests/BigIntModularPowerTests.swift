// Tests of the integer kernels behind modular powers: a power modulo a
// number, the inverse modulo a number and the test for primality.
//
// Expected values are computed independently
// (`scripts/vectors/number-kernel-vectors.sh power` writes
// Tests/Vectors/numbers/modular-power.txt).

import RakuKitCore
import Testing

private let modularVectors = loadVectorFile("numbers/modular-power.txt")

/// A number from decimal text, rooted for the rest of the test.
func rootedInt(_ runtime: inout Runtime, _ text: String) -> Value {
	guard let value = runtime.makeInt(decimal: text) else {
		preconditionFailure("not a decimal number: \(text)")
	}
	_ = runtime.heap.addPermanentRoot(value)
	return value
}

/// Records one issue naming the file, the seed and the first failures.
func reportVectorFailures(
	_ failures: [String],
	of total: Int,
	operation: String,
	file: VectorFile,
	sourceLocation: SourceLocation = #_sourceLocation
) {
	#expect(total > 0, "\(file.name) has no \(operation) vectors", sourceLocation: sourceLocation)
	if !failures.isEmpty {
		Issue.record(
			"\(failures.count) of \(total) \(operation) vectors failed (\(file.name), seed \(file.seed)):\n\(failures.prefix(5).joined(separator: "\n"))",
			sourceLocation: sourceLocation
		)
	}
}

struct BigIntModularPowerTests {
	@Test("a power modulo a number is the floored remainder of the power", arguments: HeapMode.allCases)
	func powerModulo(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let vectors = modularVectors.ofOperation("powmod")
		var failures: [String] = []
		for vector in vectors {
			let base = rootedInt(&runtime, vector.fields[0])
			let exponent = rootedInt(&runtime, vector.fields[1])
			let modulus = rootedInt(&runtime, vector.fields[2])
			let result = try runtime.intPowerModulo(base, exponent, modulus)
			let text = runtime.heap.intDecimalString(result)
			if text != vector.fields[3] {
				failures.append("line \(vector.line): got \(text.prefix(40)), expected \(vector.fields[3].prefix(40))")
			}
		}
		reportVectorFailures(failures, of: vectors.count, operation: "powmod", file: modularVectors)
	}

	@Test("a result that fits a machine word is a small Int, whatever the operands")
	func smallResultIsImmediate() throws {
		var runtime = try makeVMRuntime(.plain)
		let big = rootedInt(&runtime, "1" + String(repeating: "0", count: 100))
		let small = try runtime.intPowerModulo(.int(7), .int(3), .int(10))
		#expect(small.isInt)
		let fromBig = try runtime.intPowerModulo(big, big, .int(97))
		#expect(fromBig.isInt)
	}

	@Test("an inverse exists exactly when the operands share no divisor", arguments: HeapMode.allCases)
	func inverseModulo(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let vectors = modularVectors.ofOperation("inverse")
		var failures: [String] = []
		for vector in vectors {
			let value = rootedInt(&runtime, vector.fields[0])
			let modulus = rootedInt(&runtime, vector.fields[1])
			let result = runtime.intInverseModulo(value, modulus)
			var text = "none"
			if let result {
				text = runtime.heap.intDecimalString(result)
			}
			if text != vector.fields[2] {
				failures.append("line \(vector.line): got \(text.prefix(40)), expected \(vector.fields[2].prefix(40))")
			}
		}
		reportVectorFailures(failures, of: vectors.count, operation: "inverse", file: modularVectors)
	}

	@Test("primes and composites, Carmichael numbers and strong pseudoprimes are told apart", arguments: HeapMode.allCases)
	func probablePrime(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let vectors = modularVectors.ofOperation("prime")
		var failures: [String] = []
		for vector in vectors {
			let value = rootedInt(&runtime, vector.fields[0])
			let result = runtime.intIsProbablePrime(value)
			if result != (vector.fields[1] == "1") {
				failures.append("line \(vector.line): \(vector.fields[0]) is said to be \(result ? "prime" : "composite")")
			}
		}
		reportVectorFailures(failures, of: vectors.count, operation: "prime", file: modularVectors)
	}

	@Test("the answer about a number does not depend on the random source")
	func primeAnswerIsRepeatable() throws {
		var runtime = try makeVMRuntime(.plain)
		// A strong pseudoprime to every prime base below 41.
		let pseudoprime = rootedInt(&runtime, "3317044064679887385961981")
		let mersenne = rootedInt(&runtime, "170141183460469231731687303715884105727")
		var answers: [Bool] = []
		var index = 0
		while index < 4 {
			runtime.seedRandom(UInt64(index))
			let composite = runtime.intIsProbablePrime(pseudoprime)
			let prime = runtime.intIsProbablePrime(mersenne)
			answers.append(composite)
			answers.append(prime)
			index += 1
		}
		#expect(answers == [false, true, false, true, false, true, false, true])
	}
}
