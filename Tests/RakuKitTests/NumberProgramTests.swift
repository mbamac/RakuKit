// Small programs about numbers and strings run through the public API and
// compared with the output expected for them: the integer and rational
// vectors of the specification, the type and the text of every result,
// literals, strings read as numbers, division by zero, assignment operators
// and the operators on strings.
//
// Expected values come from running the language, not from the code under
// test; `scripts/vectors/number-vectors.pl` writes the files in
// `Tests/Vectors/numbers/` from the program lists in
// `scripts/vectors/numbers/`, and marks by hand the few places where the
// language deliberately differs (a negative exponent keeps the sign in the
// numerator, a quotient of strings with a sign on one side is refused, a
// string bitwise result beyond the code points is an error at once).
//
// One interpreter runs every program of a group. `my` variables do not
// survive a call, so the programs do not depend on each other.

import RakuKit
import Testing

struct NumberProgramTests {
	static let groups = ["integers", "rationals", "literals", "numification", "division", "assignment", "strings"]

	@Test("every program prints the expected output, or fails with its message", arguments: NumberProgramTests.groups)
	func programs(_ group: String) throws {
		let vectors = loadProgramVectors(group)
		#expect(vectors.count >= 20, "\(group) has only \(vectors.count) programs")
		let host = try CollectedInterpreter()
		var failures: [String] = []
		var failed = 0
		for vector in vectors {
			let result = host.run(vector.program)
			if let reason = problem(of: result, against: vector) {
				failed += 1
				if failures.count < 12 {
					failures.append("line \(vector.line): \(vector.program.debugDescription): \(reason)")
				}
			}
		}
		if failed > 0 {
			Issue.record("\(failed) of \(vectors.count) programs of \(group) went wrong:\n\(failures.joined(separator: "\n"))")
		}
	}

	// The forms that turn a Rat into text are tested in bulk on the
	// built-ins; the .raku form is only reachable through the language.
	@Test("the .raku form of a Rat matches the expected text for every vector")
	func rationalRakuForm() throws {
		guard let text = readVectorText("textforms.txt") else {
			return
		}
		let host = try CollectedInterpreter()
		var checked = 0
		var failures: [String] = []
		var failed = 0
		var seed = "unknown"
		for line in text.split(separator: "\n") {
			if line.hasPrefix("# seed ") {
				seed = String(line.dropFirst("# seed ".count))
				continue
			}
			let fields = line.split(separator: " ").map(String.init)
			guard fields.count == 6, fields[0] == "rat" else {
				continue
			}
			checked += 1
			let program = "say Rat.new(\(fields[1]), \(fields[2])).raku"
			let result = host.run(program)
			let expected = fields[5] + "\n"
			if result.error != nil || result.printed != expected {
				failed += 1
				if failures.count < 8 {
					failures.append("\(fields[1])/\(fields[2]): printed \(abbreviatedText(result.printed)) (error: \(result.error?.message ?? "none")), expected \(abbreviatedText(expected))")
				}
			}
		}
		#expect(checked >= 100, "too few rat vectors: \(checked)")
		if failed > 0 {
			Issue.record("\(failed) of \(checked) .raku forms went wrong (seed \(seed)):\n\(failures.joined(separator: "\n"))")
		}
	}
}
