// A `Capture` that holds the containers of the variables it was made from,
// and what that does to `|c` passed on, to `is rw`, `is copy` and `is raw`
// parameters, to slurpy parameters that take a list held in a scalar, and
// to `WHICH`, `===` and `eqv` of a `Capture`.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of `capture.txt` in `t/agents/test-writer/e22/`,
// run one process per line with a time limit in both front-ends.

import RakuKit
import Testing

@Suite("Programs: a Capture that holds containers")
struct CaptureContainerProgramTests {
	static let identityCases: [PrintedCase] = [
		PrintedCase(
			#"say \(1, 2).WHICH.^name; say \(1, 2).WHICH; say \(1, :a(2)).WHICH; say \().WHICH"#,
			"ValueObjAt\nCapture|(Int|1)(Int|2)\nCapture|(Int|1)|a(Int|2)\nCapture\n"),
		PrintedCase(
			#"say \(1, 2).WHICH === \(1, 2).WHICH; say \(1, 2) === \(1, 2); say \(1, 2) eqv \(1, 2)"#,
			"True\nTrue\nTrue\n"),
		// A variable in a Capture is told apart from the value it holds, except by `eqv`.
		PrintedCase(
			#"my $a = 1; say \($a).WHICH === \($a).WHICH; say \($a).WHICH === \(1).WHICH; say \($a) === \($a); say \($a) eqv \(1)"#,
			"True\nFalse\nTrue\nTrue\n"),
		PrintedCase(
			#"my $a = 1; say \(:$a).WHICH === \(:a(1)).WHICH; say \(:$a) === \(:a(1)); say \(:$a) eqv \(:a(1))"#,
			"True\nTrue\nTrue\n"),
		PrintedCase(
			#"say \(1, 2).WHICH.raku; say \(1, 2).WHICH.raku.EVAL === \(1, 2).WHICH"#,
			#"ValueObjAt.new("Capture|(Int|1)(Int|2)")\#nTrue\#n"#),
		PrintedCase(
			#"sub f(|c) { c.WHICH }; my $a = 1; say f($a) === f($a); say f(1) === f(1)"#,
			"True\nTrue\n"),
	]

	@Test("a Capture is the same as another when the same variables or the same values went into it", arguments: CaptureContainerProgramTests.identityCases)
	func identity(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let textCases: [PrintedCase] = [
		PrintedCase(
			#"my $a = 1; my $c = \($a, :b($a)); say $c.raku; say $c.gist; say $c.Str.raku"#,
			#"\(1, :b(1))\#n\(1, :b(1))\#n"1 b\t1"\#n"#),
		PrintedCase(
			#"my @x = 1, 2; my $c = \(@x, $@x, [3]); say $c.raku"#,
			#"\([1, 2], $[1, 2], [3])\#n"#),
		PrintedCase(
			#"sub f(|c) { c }; my $a = 1; my $c = f($a, 5, :n($a)); say $c.raku; say $c[0].VAR.^name, " ", $c[1].VAR.^name, " ", $c<n>.VAR.^name"#,
			#"\(1, 5, :n(1))\#nScalar Int Scalar\#n"#),
		PrintedCase(
			#"sub f(|c) { c.list[0].VAR.^name ~ " " ~ c.list.^name ~ " " ~ c.hash.^name ~ " " ~ c.hash<n>.VAR.^name }; my $a = 1; say f($a, :n($a))"#,
			"Scalar List Map Scalar\n"),
		// What the Capture holds follows the variable.
		PrintedCase(
			#"my $a = 1; my $c = \($a); $a = 2; say $c[0]; say $c.raku"#,
			#"2\#n\(2)\#n"#),
	]

	@Test("a Capture shows its values, and its elements are the containers of the variables", arguments: CaptureContainerProgramTests.textCases)
	func text(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let assignmentCases: [PrintedCase] = [
		PrintedCase("sub f(|c) { c[0] = 10 }; my $a = 1; f($a); say $a", "10\n"),
		PrintedCase("sub f(|c) { c<n> = 10 }; my $a = 1; f(:n($a)); say $a", "10\n"),
		PrintedCase("my $a = 1; my $c = \\($a); $c[0] = 5; say $a", "5\n"),
		PrintedCase("my $a = 1; my $c = \\(:$a); $c<a> = 5; say $a", "5\n"),
		PrintedCase(
			"sub f(|c) { c[0] = 10 }; try f(1); say $!.^name, \": \", $!.message",
			"X::Assignment::RO: Cannot modify an immutable Int (1)\n"),
		PrintedCase(
			"sub f(|c) { c<n> = 10 }; try f(:n(1)); say $!.^name, \": \", $!.message",
			"X::Assignment::RO: Cannot modify an immutable Int (1)\n"),
		PrintedCase(
			"my $c = \\(1); try { $c[0] = 5 }; say $!.^name, \": \", $!.message",
			"X::Assignment::RO: Cannot modify an immutable Int (1)\n"),
		PrintedCase(
			"my $c = \\(:a(1)); try { $c<a> = 5 }; say $!.^name, \": \", $!.message",
			"X::Assignment::RO: Cannot modify an immutable Int (1)\n"),
		// There is nothing to assign to where the Capture has no element.
		PrintedCase("my $c = \\(1); try { $c[1] = 5 }; say $!.^name", "X::Assignment::RO\n"),
		PrintedCase("my $c = \\(1); try { $c<z> = 5 }; say $!.^name", "X::Assignment::RO\n"),
	]

	@Test("an element of a Capture is assigned through to the variable it came from", arguments: CaptureContainerProgramTests.assignmentCases)
	func assignment(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let passedOnCases: [PrintedCase] = [
		PrintedCase("sub g($x is rw) { $x = 9 }; sub f(|c) { g(|c) }; my $a = 1; f($a); say $a", "9\n"),
		PrintedCase("sub g($x is copy) { $x = 9; $x }; sub f(|c) { g(|c) }; my $a = 1; say f($a), \" \", $a", "9 1\n"),
		PrintedCase("sub g($x) { $x = 9 }; sub f(|c) { g(|c) }; my $a = 1; try f($a); say $!.^name, \" \", $a", "X::AdHoc 1\n"),
		PrintedCase("sub g($x is raw) { $x = 9 }; sub f(|c) { g(|c) }; my $a = 1; f($a); say $a", "9\n"),
		PrintedCase("sub g(*@a) { @a[0] = 9 }; sub f(|c) { g(|c) }; my $a = 1; f($a); say $a", "1\n"),
	]

	@Test("|c passed on binds the variable for is rw and is raw, and a copy for is copy", arguments: CaptureContainerProgramTests.passedOnCases)
	func passedOn(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let listInScalarCases: [PrintedCase] = [
		PrintedCase(
			"sub g(*@a) { @a.elems }; sub f(|c) { g(|c) }; my $l = (1, 2, 3); my @m = 1, 2, 3; say f($l), \" \", f(@m), \" \", f((1, 2, 3)), \" \", f($l, @m)",
			"1 3 3 4\n"),
		PrintedCase(
			"sub g(*@a) { @a.elems }; my $l = (1, 2, 3); my $c = \\($l); say g(|$c); my @m = 1, 2; say g(|\\(@m))",
			"1\n2\n"),
		PrintedCase(
			"sub g(**@a) { @a.elems }; sub f(|c) { g(|c) }; my $l = (1, 2, 3); say f($l), \" \", f((1, 2, 3))",
			"1 1\n"),
		PrintedCase(
			"sub g(+@a) { @a.elems }; sub f(|c) { g(|c) }; my $l = (1, 2, 3); say f($l), \" \", f((1, 2, 3))",
			"1 3\n"),
	]

	@Test("a list held in a scalar passed through |c is one element of a slurpy parameter", arguments: CaptureContainerProgramTests.listInScalarCases)
	func listInScalar(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let reduceCases: [PrintedCase] = [
		PrintedCase("my $a = 1; my $b = 2; sub swap(|c) { (c[1], c[0]) }; say swap($a, $b)", "(2 1)\n"),
		PrintedCase("my @a = 1, 2, 3; my sub total(|c) { [+] c.list }; say total(|@a); say total(1, 2)", "6\n3\n"),
	]

	@Test("a routine that takes |c and reads its elements keeps working", arguments: CaptureContainerProgramTests.reduceCases)
	func elements(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
