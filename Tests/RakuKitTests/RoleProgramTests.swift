// Programs about roles, mixins, introspection and the choice among the
// candidates of a multi, run through the public API and compared with the
// output (or the class and message of the error) expected for them: types
// against `where`, definiteness, named, slurpy and optional parameters,
// sigils, literals, native types, subsets, `is default`, composition of
// roles, roles with parameters, punning, `does` and `but`, and the
// metaobject calls `.^parents`, `.^roles`, `.^attributes`, `.^methods`,
// `.^mro` and `.^can`.
//
// Expected values come from running the language, not from the code under
// test; `scripts/vectors/program-vectors.pl` writes
// `Tests/Vectors/programs/<group>.txt` from
// `scripts/vectors/programs/<group>.programs`. The few lines where the
// language does something other than the program it was measured against
// are given by hand, and the comment at the top of each list says which.
//
// An interpreter of its own runs every program: classes, roles and multi
// candidates of one program must not reach the next.

import RakuKit
import Testing

@Suite("Roles, mixins, introspection and multi selection: programs")
struct RoleProgramTests {
	/// The group and the least number of programs it has to hold; a file
	/// that shrank or that was not found fails here and does not pass
	/// quietly.
	static let groups: [(name: String, least: Int)] = [
		("multi-select", 130),
		("roles", 50),
		("mixins", 20),
		("introspection", 25),
	]

	@Test("every program prints the expected output, or fails with its class and message", arguments: RoleProgramTests.groups)
	func programs(_ group: (name: String, least: Int)) throws {
		let vectors = loadClassifiedVectors(group.name)
		#expect(vectors.count >= group.least, "\(group.name) has only \(vectors.count) programs")
		var failures: [String] = []
		var failed = 0
		for vector in vectors {
			let host = try CollectedInterpreter()
			let result = host.run(vector.program)
			if let reason = problem(of: result, against: vector) {
				failed += 1
				if failures.count < 120 {
					failures.append("line \(vector.line): \(vector.program.debugDescription): \(reason)")
				}
			}
		}
		if failed > 0 {
			Issue.record("\(failed) of \(vectors.count) programs of \(group.name) went wrong:\n\(failures.joined(separator: "\n"))")
		}
	}
}
