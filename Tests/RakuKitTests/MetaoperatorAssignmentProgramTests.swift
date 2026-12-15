// The metaoperators `X`, `Z`, `R` and `S` with an assignment (`@a X= 5`,
// `@a Z= 1, 2`, `$x R-= 10`), the hyper method on a list of exceptions, and
// `join |<< <a x y z>`.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of `stage21.txt` in `t/agents/test-writer/e22/`,
// run one process per line with a time limit. `join |<< <a x y z>` slips
// each element of the hyper result into the call, so the letters are
// joined with the separator between them.

import RakuKit
import Testing

@Suite("Programs: metaoperators with an assignment")
struct MetaoperatorAssignmentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my @a = 1, 2, 3; @a X= 5; say @a", "[5 5 5]\n"),
		PrintedCase("my @a = 1, 2, 3; @a Z= 7, 8, 9; say @a", "[7 8 9]\n"),
		// The shorter list ends the zip.
		PrintedCase("my @a = 1, 2, 3; @a Z= 7, 8; say @a", "[7 8 3]\n"),
		PrintedCase("my @a = 1, 2, 3; @a X*= 10; say @a", "[10 20 30]\n"),
		PrintedCase("my @a = 1, 2, 3; @a Z+= 10, 20, 30; say @a", "[11 22 33]\n"),
		PrintedCase("my ($x, $y) = 1, 2; ($x, $y) Z= 8, 9; say \"$x $y\"", "8 9\n"),
		// `R` turns the operands round, so the left side is a value that cannot be assigned to.
		PrintedCase("my $x = 1; try { $x R= 5 }; say $!.^name; say $x", "X::Assignment::RO\n1\n"),
		PrintedCase("my $x = 4; try { $x R-= 10 }; say $!.^name; say $x", "X::Assignment::RO\n4\n"),
		PrintedCase("my $x = 4; try { $x R/= 20 }; say $!.^name; say $x", "X::Assignment::RO\n4\n"),
		PrintedCase("my @a = 1, 2, 3; @a S= 5; say @a", "[5]\n"),
		PrintedCase("my @a = 1, 2, 3; @a S+= 5; say @a", "[8]\n"),
	]

	@Test("X, Z, R and S with an assignment change the left side as the operator says", arguments: MetaoperatorAssignmentProgramTests.cases)
	func assignment(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let hyperCases: [PrintedCase] = [
		PrintedCase(
			"my @ex = (X::AdHoc.new(payload => \"a\"), X::AdHoc.new(payload => \"b\")); say @ex>>.message",
			"[a b]\n"),
		PrintedCase(
			"my @ex = (X::AdHoc.new(payload => \"a\"), X::AdHoc.new(payload => \"b\")); say @ex».message; say @ex>>.payload.raku",
			#"[a b]\#n["a", "b"]\#n"#),
		PrintedCase(
			"say (1, 2, 3)>>.Str.raku; say <a b>>>.uc.raku; say [<a b>, <c>]>>.elems.raku",
			#"("1", "2", "3")\#n("A", "B")\#n(2, 1)\#n"#),
	]

	@Test("the hyper method calls the method on every element, also of a list of exceptions", arguments: MetaoperatorAssignmentProgramTests.hyperCases)
	func hyperMethod(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let joinCases: [PrintedCase] = [
		PrintedCase("say join |<< <a x y z>", "xayaz\n"),
		PrintedCase("say join(|<< <a x y z>)", "xayaz\n"),
		PrintedCase("my $s = join |<< <a x y z>; say $s", "xayaz\n"),
	]

	@Test("a hyper prefix before a list of words gives the arguments of the call", arguments: MetaoperatorAssignmentProgramTests.joinCases)
	func joinWithHyperPrefix(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
