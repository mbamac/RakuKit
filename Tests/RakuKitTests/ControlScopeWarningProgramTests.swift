// Scopes with a CONTROL block that follow each other in one routine or one
// unit, a `quietly` block next to them, and `warn` with a junction.
//
// Each scope has to see only its own handler: a warning of the library in the
// second scope reaches the block of the second scope, and when that block takes
// the warning the program goes on behind the second scope. Before the fix the
// handler of the first scope was found again and the program ran the second
// scope without end, so every test here has a time limit.
//
// Expected values come from running the language, in both front-ends (they gave
// the same); the programs and the results are kept in
// `t/agents/test-writer/runda-G/` (`cases.txt`, `cases-warn.txt`,
// `cases-warn2.txt` and the logs of the runs). The text of a warning of the language is
// followed by a line that says where it was given; a warning here has no such
// line, so the expectations drop every line that starts with two spaces and
// "in". A `warn` with a junction and a CONTROL block gives one warning for each
// value here; the language runs a block of one value only, and a list of
// arguments that has a junction among others is an error there. The cases here
// are the ones both agree on.

import RakuKit
import Testing

@Suite("Programs: scopes with CONTROL in a row")
struct ControlScopeInRowProgramTests {
	static let cases: [PrintedCase] = [
		// The second scope takes the warning: the program goes on behind it.
		PrintedCase(
			#"{ CONTROL { when CX::Warn { say "a"; .resume } }; say Any + 1 }; { CONTROL { when CX::Warn { say "b" } }; say Any + 2; say "not reached" }; say "end""#,
			"a\n1\nb\nend\n"),
		// The first scope takes it, the second resumes.
		PrintedCase(
			#"{ CONTROL { when CX::Warn { say "a" } }; say Any + 1; say "x" }; { CONTROL { when CX::Warn { say "b"; .resume } }; say Any + 2; say "y" }; say "end""#,
			"a\nb\n2\ny\nend\n"),
		// Both take.
		PrintedCase(
			#"{ CONTROL { when CX::Warn { say "a" } }; say Any + 1; say "x" }; { CONTROL { when CX::Warn { say "b" } }; say Any + 2; say "y" }; say "end""#,
			"a\nb\nend\n"),
		// Three scopes, the third takes.
		PrintedCase(
			#"{ CONTROL { when CX::Warn { say "a"; .resume } }; say Any + 1 }; { CONTROL { when CX::Warn { say "b"; .resume } }; say Any + 2 }; { CONTROL { when CX::Warn { say "c" } }; say Any + 3; say "not reached" }; say "end""#,
			"a\n1\nb\n2\nc\nend\n"),
		// The first scope has no warning at all.
		PrintedCase(
			#"{ CONTROL { when CX::Warn { say "a" } }; say 1 }; { CONTROL { when CX::Warn { say "b" } }; say Any + 2; say "not reached" }; say "end""#,
			"1\nb\nend\n"),
		// A second scope that resumes sees the next warning too.
		PrintedCase(
			#"{ CONTROL { when CX::Warn { say "a" } }; say Any + 1; say "x" }; { CONTROL { when CX::Warn { say "b"; .resume } }; say Any + 2; say Any + 3; say "y" }; say "end""#,
			"a\nb\n2\nb\n3\ny\nend\n"),
		// A loop body is a scope that is entered again for every turn.
		PrintedCase(
			#"{ CONTROL { when CX::Warn { say "a" } }; say Any + 1; say "x" }; for 1..2 { CONTROL { when CX::Warn { say "b"; .resume } }; say Any + $_ }; say "end""#,
			"a\nb\n1\nb\n2\nend\n"),
		// The same inside a routine that is called twice.
		PrintedCase(
			#"sub f { { CONTROL { when CX::Warn { say "a"; .resume } }; say Any + 1 }; { CONTROL { when CX::Warn { say "b" } }; say Any + 2; say "not reached" }; say "f end" }; f(); f(); say "end""#,
			"a\n1\nb\nf end\na\n1\nb\nf end\nend\n"),
		// The scopes of a script that checks warnings one after the other.
		PrintedCase(
			#"say "4"; { CONTROL { when CX::Warn { say "caught: ", .message; .resume } }; say Any + 1; say "after" }; say "5"; { CONTROL { when CX::Warn { say "taken" } }; say Any + 1; say "not reached" }; say "6"; { CONTROL { when CX::Warn { say "outer"; .resume } }; { CONTROL { when CX::Return { } }; say Any + 1 } }; say "done""#,
			"4\ncaught: Use of uninitialized value of type Any in numeric context\n1\nafter\n5\ntaken\n6\nouter\n1\ndone\n"),
	]

	@Test("a warning of the library reaches the CONTROL block of its own scope, not that of an earlier one", .timeLimit(.minutes(1)), arguments: ControlScopeInRowProgramTests.cases)
	func ownHandler(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: quietly and CONTROL in a row")
struct QuietlyAndControlInRowProgramTests {
	static let cases: [PrintedCase] = [
		// A quietly between two CONTROL scopes is quiet, and neither scope takes its warning.
		PrintedCase(
			#"{ CONTROL { when CX::Warn { say "a"; .resume } }; say Any + 1 }; quietly { say Any + 2 }; { CONTROL { when CX::Warn { say "c" } }; say Any + 3; say "not reached" }; say "end""#,
			"a\n1\n2\nc\nend\n"),
		// A CONTROL scope between two quietly blocks.
		PrintedCase(
			#"quietly { say Any + 1 }; { CONTROL { when CX::Warn { say "a"; .resume } }; say Any + 2 }; quietly { say Any + 3 }; say "end""#,
			"1\na\n2\n3\nend\n"),
		// A quietly inside a CONTROL block, and a quietly inside a scope with CONTROL.
		PrintedCase(
			#"{ CONTROL { when CX::Warn { quietly { my $x = Any + 1 }; say "in control"; .resume } }; say Any + 1; say "after 1" }; { CONTROL { when CX::Warn { say "control 2"; .resume } }; quietly { say Any + 2 }; say Any + 3; say "after 2" }; say "end""#,
			"in control\n1\nafter 1\n2\ncontrol 2\n3\nafter 2\nend\n"),
		// The quietly of the second scope keeps its warning from the block of that scope.
		PrintedCase(
			#"{ CONTROL { when CX::Warn { say "a"; .resume } }; say Any + 1 }; { CONTROL { when CX::Warn { say "b"; .resume } }; quietly { say Any + 2 } }; say "end""#,
			"a\n1\n2\nend\n"),
		// The CONTROL scope after a scope whose quietly kept its warning from it.
		PrintedCase(
			#"{ CONTROL { when CX::Warn { say "a"; .resume } }; quietly { say Any + 1 } }; { CONTROL { when CX::Warn { say "b"; .resume } }; say Any + 2 }; say "end""#,
			"1\nb\n2\nend\n"),
	]

	@Test("quietly and CONTROL scopes in a row each deal with their own warnings", .timeLimit(.minutes(1)), arguments: QuietlyAndControlInRowProgramTests.cases)
	func inRow(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("a warning given outside quietly after a CONTROL scope and a quietly block is written once", .timeLimit(.minutes(1)))
	func warningBehindBoth() throws {
		let host = try CollectedInterpreter()
		let result = host.run(
			#"quietly { say Any + 1 }; { CONTROL { when CX::Warn { say "a"; .resume } }; say Any + 2 }; quietly { say Any + 3 }; say Any + 4; say "end""#)
		#expect(result.error == nil)
		#expect(result.printed == "1\na\n2\n3\n4\nend\n")
		let warnings = host.errors.lines.filter { !$0.hasPrefix("  in ") }
		#expect(warnings == ["Use of uninitialized value of type Any in numeric context"])
	}
}

/// A program, what it prints and the warnings it writes, one text each.
struct JunctionWarnCase: Sendable, CustomTestStringConvertible {
	let source: String
	let printed: String
	let warnings: [String]

	init(_ source: String, _ printed: String, _ warnings: [String] = []) {
		self.source = source
		self.printed = printed
		self.warnings = warnings
	}

	var testDescription: String {
		source.debugDescription
	}
}

@Suite("Programs: warn with a junction")
struct JunctionWarnProgramTests {
	static let cases: [JunctionWarnCase] = [
		// One warning for each value, in the order the values are written.
		JunctionWarnCase(#"warn <foo-1 foo-2 foo-3>.all; say "end""#, "end\n", ["foo-1", "foo-2", "foo-3"]),
		// A junction in a junction gives its values.
		JunctionWarnCase(#"warn ('foo-4', ('foo-5', 'foo-6').any).all; say "end""#, "end\n", ["foo-4", "foo-5", "foo-6"]),
		// A warning of a plain value is as before.
		JunctionWarnCase(#"warn "plain"; say "end""#, "end\n", ["plain"]),
		// Quietly keeps them all.
		JunctionWarnCase(#"quietly { warn <a b>.any }; say "end""#, "end\n"),
		JunctionWarnCase(#"quietly { warn ('x', ('y','z').any).all }; say "end""#, "end\n"),
		// A CONTROL block that resumes is called for each value, and the program goes on.
		JunctionWarnCase(
			#"{ CONTROL { when CX::Warn { say "got ", .message; .resume } }; warn <e f>.all; say "after" }; say "end""#,
			"got e\ngot f\nafter\nend\n"),
		JunctionWarnCase(
			#"{ CONTROL { when CX::Warn { say "got ", .message; .resume } }; warn <e f g>.any; say "after" }; say "end""#,
			"got e\ngot f\ngot g\nafter\nend\n"),
		// A CONTROL block that takes the warning ends its scope at the first value.
		JunctionWarnCase(
			#"{ CONTROL { when CX::Warn { say "took ", .message } }; warn <e f>.all; say "not reached" }; say "end""#,
			"took e\nend\n"),
	]

	@Test("warn with a junction gives one warning for each value", .timeLimit(.minutes(1)), arguments: JunctionWarnProgramTests.cases)
	func junctionWarnings(_ testCase: JunctionWarnCase) throws {
		let host = try CollectedInterpreter()
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)")
		let warnings = host.errors.lines.filter { !$0.hasPrefix("  in ") }
		#expect(warnings == testCase.warnings, "\(testCase.source.debugDescription)")
	}
}
