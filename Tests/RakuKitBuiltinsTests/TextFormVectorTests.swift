// The text of numbers against a large series of expected values from running
// the language: the `.Str` of a `Num` for random bit patterns, decimal
// literals around the points where the notation changes, and special
// values; the `.Str` and `.gist` of a `Rat` for boundary cases of the
// denominator and random fractions.
//
// `scripts/vectors/textform-vectors.raku` writes Tests/Vectors/textforms.txt
// with an explicit seed, recorded on the first line of the file and printed
// with every failure. The `.raku` form of a `Rat` is tested through the
// interpreter, in the tests of the public API.

@testable import RakuKitBuiltins
import Foundation
import RakuKitCore
import Testing

/// One line of the vector file: an operation name and its fields.
private struct TextVector: Sendable {
	let operation: String
	let fields: [String]
	let line: Int
}

private struct TextVectorFile: Sendable {
	let seed: String
	let vectors: [TextVector]

	func ofOperation(_ operation: String) -> [TextVector] {
		vectors.filter { $0.operation == operation }
	}
}

private let textVectorURL = URL(fileURLWithPath: #filePath)
	.deletingLastPathComponent()
	.deletingLastPathComponent()
	.appendingPathComponent("Vectors/textforms.txt")

private let textVectors: TextVectorFile = {
	let text: String
	do {
		text = try String(contentsOf: textVectorURL, encoding: .utf8)
	} catch {
		Issue.record("the vector file \(textVectorURL.path) cannot be read (\(error)); see scripts/vectors/textform-vectors.raku")
		return TextVectorFile(seed: "unknown", vectors: [])
	}
	var seed = "unknown"
	var vectors: [TextVector] = []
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
		let parts = line.split(separator: " ").map(String.init)
		vectors.append(TextVector(operation: parts[0], fields: Array(parts.dropFirst()), line: number))
	}
	return TextVectorFile(seed: seed, vectors: vectors)
}()

struct TextFormVectorTests {
	@Test("the decimal form of a Num matches the expected text for every vector")
	func numFormatMatchesTheVectors() {
		let vectors = textVectors.ofOperation("num")
		#expect(vectors.count >= 100, "too few num vectors: \(vectors.count)")
		var failures: [String] = []
		var failed = 0
		for vector in vectors {
			guard vector.fields.count == 2, let bits = UInt64(vector.fields[0], radix: 16) else {
				failed += 1
				failures.append("line \(vector.line): malformed")
				continue
			}
			let text = NumText.format(Double(bitPattern: bits))
			if text != vector.fields[1] {
				failed += 1
				if failures.count < 5 {
					failures.append("line \(vector.line): \(vector.fields[0]) formats as \(text), expected \(vector.fields[1])")
				}
			}
		}
		if failed > 0 {
			Issue.record("\(failed) of \(vectors.count) num vectors failed (seed \(textVectors.seed)):\n\(failures.joined(separator: "\n"))")
		}
	}

	@Test("Num.Str and Num.gist through the runtime match the expected text", arguments: HeapMode.allCases)
	func numMethodsMatchTheVectors(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let vectors = textVectors.ofOperation("num")
		#expect(!vectors.isEmpty)
		var failures: [String] = []
		for vector in vectors.prefix(mode == .stress ? 60 : vectors.count) {
			guard vector.fields.count == 2, let bits = UInt64(vector.fields[0], radix: 16) else {
				continue
			}
			let value = Value.num(Double(bitPattern: bits))
			let str = callMethodNamed(&runtime, "Str", on: value)
			let gist = callMethodNamed(&runtime, "gist", on: value)
			if str.text != vector.fields[1] || gist.text != vector.fields[1] {
				if failures.count < 5 {
					failures.append("line \(vector.line): Str \(String(describing: str.text)), gist \(String(describing: gist.text)), expected \(vector.fields[1])")
				}
			}
		}
		let errors = sink.standardError
		#expect(failures.isEmpty, "seed \(textVectors.seed):\n\(failures.joined(separator: "\n"))")
		#expect(errors.isEmpty)
	}

	@Test("Rat.Str and Rat.gist match the expected text for every vector, and a zero denominator cannot be stringified", arguments: HeapMode.allCases)
	func ratFormsMatchTheVectors(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let vectors = textVectors.ofOperation("rat")
		#expect(vectors.count >= 100, "too few rat vectors: \(vectors.count)")
		var failures: [String] = []
		var failed = 0
		for vector in vectors.prefix(mode == .stress ? 50 : vectors.count) {
			guard vector.fields.count == 5 else {
				failed += 1
				failures.append("line \(vector.line): malformed")
				continue
			}
			guard let numerator = runtime.makeInt(decimal: vector.fields[0]) else {
				failed += 1
				continue
			}
			_ = runtime.heap.addPermanentRoot(numerator)
			guard let denominator = runtime.makeInt(decimal: vector.fields[1]) else {
				failed += 1
				continue
			}
			_ = runtime.heap.addPermanentRoot(denominator)
			let rat = runtime.makeRational(numerator: numerator, denominator: denominator, fat: false)
			_ = runtime.heap.addPermanentRoot(rat)
			let str = callMethodNamed(&runtime, "Str", on: rat)
			let gist = callMethodNamed(&runtime, "gist", on: rat)
			var problem: String? = nil
			if vector.fields[2] == "DIES" {
				for (name, reply) in [("Str", str), ("gist", gist)] {
					let message = reply.fault?.message ?? ""
					if !(message.hasPrefix("Attempt to divide") && message.hasSuffix("by zero when coercing Rational to Str")) {
						problem = "\(name) of a zero denominator gave \(reply)"
					}
				}
			} else if str.text != vector.fields[2] {
				problem = "Str is \(String(describing: str.text)), expected \(vector.fields[2])"
			} else if gist.text != vector.fields[3] {
				problem = "gist is \(String(describing: gist.text)), expected \(vector.fields[3])"
			}
			if let problem {
				failed += 1
				if failures.count < 5 {
					failures.append("line \(vector.line): \(vector.fields[0])/\(vector.fields[1]): \(problem)")
				}
			}
		}
		if failed > 0 {
			Issue.record("\(failed) rat vectors failed (seed \(textVectors.seed)):\n\(failures.joined(separator: "\n"))")
		}
	}
}
