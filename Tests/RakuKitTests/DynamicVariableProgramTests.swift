// A dynamic variable nobody declared: reading it gives a `Failure`, which a
// program may ask about; using the value or assigning to the name throws.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: an unknown dynamic variable")
struct UnknownDynamicVariableProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say $*nope // 42"#, "42\n"),
		PrintedCase(#"my $x = $*nope; say $x.^name; say $x.defined"#, "Failure\nFalse\n"),
		PrintedCase(#"my $x = $*nope // "d"; say $x"#, "d\n"),
		PrintedCase(#"say $*nope.defined; say $*nope.^name"#, "False\nFailure\n"),
		PrintedCase(#"sub f { $*nope }; say f().^name"#, "Failure\n"),
		PrintedCase(#"my $r = try $*nope; say $r.defined; say $!.^name"#, "False\nX::Dynamic::NotFound\n"),
	]

	@Test("the read alone does not throw", arguments: UnknownDynamicVariableProgramTests.cases)
	func read(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"$*nope = 1"#, "X::Dynamic::NotFound", "Dynamic variable $*nope not found"),
		RaisedCase(#"say $*nope + 1"#, "X::Dynamic::NotFound", "Dynamic variable $*nope not found"),
		RaisedCase(#"say "before"; say $*nope"#, "X::Dynamic::NotFound", "Dynamic variable $*nope not found", printed: "before\n"),
	]

	@Test("using the value and assigning throw", arguments: UnknownDynamicVariableProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
