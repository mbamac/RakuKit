// Small programs about procedures, multi dispatch, lists, values, exceptions,
// regexes, loops and conditionals, hashes, binding and quoting, run through
// the public API and compared with the output (or the class and message of
// the error) expected for them.
//
// Expected values come from running the language, not from the code under
// test; `scripts/vectors/program-vectors.pl` writes the files in
// `Tests/Vectors/programs/` from the program lists in
// `scripts/vectors/programs/`, and marks by hand the few places where the
// language is not decisive or the expectation is set by hand (a program whose
// outcome depends on how the language is run, an `END` block in a branch that
// never runs, which must still run).
//
// An interpreter of its own runs every program: procedures, multi candidates
// and `END` blocks of one program must not reach the next.

import RakuKit
import Testing

struct ProgramVectorTests {
	static let groups = ["subs", "multi", "lists", "values", "exceptions", "regex", "control", "hashes", "binding", "quoting", "signatures", "dispatch", "arrows", "variables", "elements", "catch", "loopcontrol", "phasers", "hash-building", "item-and-slip", "subsets-and-binding", "index-code", "hash-tree", "stash-and-whatever", "lexical-forms", "syntax-errors", "syntax-error-classes", "literals"]

	/// Programs of a group whose vector expects an answer where the identity
	/// infix on two bare values is a failure here on purpose (the vectors are
	/// generated and stay as they are). Everything else in the group is still
	/// compared with its vector.
	static let deliberateDeviations: [String: Set<String>] = [
		"binding": ["say 1 =:= 1", "say Int =:= Int", "say Int =:= Str", "say 1 =:= 1.0"],
	]

	/// Whether the result is the failure of the identity infix: an error of
	/// the program, or a `Failure` value shown by `say`, but never the
	/// `True`/`False` the vector holds.
	static func isIdentityFailure(_ result: ProgramResult) -> Bool {
		if let error = result.error {
			return error.typeName == "X::AdHoc"
		}
		return result.printed.contains("Failure") && result.printed != "True\n" && result.printed != "False\n"
	}

	@Test("every program prints the expected output, or fails with its class and message", arguments: ProgramVectorTests.groups)
	func programs(_ group: String) throws {
		let vectors = loadClassifiedVectors(group)
		#expect(vectors.count >= 20, "\(group) has only \(vectors.count) programs")
		let deviations = ProgramVectorTests.deliberateDeviations[group] ?? []
		var failures: [String] = []
		var failed = 0
		for vector in vectors {
			let host = try CollectedInterpreter()
			// The vectors are scripts, so the value of the last statement is sunk.
			let result = host.runAsScript(vector.program)
			if deviations.contains(vector.program) {
				if !ProgramVectorTests.isIdentityFailure(result) {
					failed += 1
					failures.append("line \(vector.line): \(vector.program.debugDescription): expected the failure of the identity infix, got printed \(abbreviatedText(result.printed)) / \(result.error.map { $0.typeName } ?? "no error")")
				}
				continue
			}
			if let reason = problem(of: result, against: vector) {
				failed += 1
				if failures.count < 120 {
					failures.append("line \(vector.line): \(vector.program.debugDescription): \(reason)")
				}
			}
		}
		if failed > 0 {
			Issue.record("\(failed) of \(vectors.count) programs of \(group) went wrong:\n\(failures.joined(separator: "\n"))")
		}
	}

	// Literal arguments that fit no signature are found when compiling, and
	// the type of a parameter of a single routine is checked when the call
	// is bound. This group has its own test so that a missing check fails
	// here and not in the group of its neighbours.
	@Test("literal arguments that can never work are a compile error, and a typed parameter is checked")
	func deferredFeatures() throws {
		let vectors = loadClassifiedVectors("deferred")
		#expect(vectors.count >= 10, "deferred has only \(vectors.count) programs")
		var failures: [String] = []
		var failed = 0
		for vector in vectors {
			let host = try CollectedInterpreter()
			let result = host.run(vector.program)
			if let reason = problem(of: result, against: vector) {
				failed += 1
				if failures.count < 15 {
					failures.append("line \(vector.line): \(vector.program.debugDescription): \(reason)")
				}
			}
		}
		if failed > 0 {
			Issue.record("\(failed) of \(vectors.count) programs of deferred went wrong:\n\(failures.joined(separator: "\n"))")
		}
	}

	@Test("a program that fails in the library reports the line of the failing statement", arguments: [
		("1;\n2;\ndie 'x'", 3),
		("my $x = 1;\n$x = 2;\n7 % 0;\n1", 3),
		("1;\n5.nonesuch", 2),
	] as [(String, Int)])
	func failureLine(_ source: String, _ line: Int) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, source)
		#expect(error.line == line, "\(source.debugDescription): \(error)")
	}
}
