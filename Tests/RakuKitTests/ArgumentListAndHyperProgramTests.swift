// Forms of the argument list and of the hyper operators that the parser
// reads in a new way: a list of arguments cut by semicolons, `».&f` that goes
// down into nested lists, `».[i;j]` with several dimensions, `[=]` over
// variables, quantity classes as elements under a hyper method, and the
// warning about a prefix in front of the left end of a range.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: an argument list cut by semicolons")
struct SemicolonArgumentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"sub f(|c) { say c.raku }; f(1,2;3); f(1;); f(1;;2); f(1, :b; 2)",
			"\\((1, 2), (3,))\n\\((1,), ())\n\\((1,), (), (2,))\n\\((1, :b), (2,))\n"),
		PrintedCase(
			"sub f(|c) { say c.raku }; my @a = 1,2; f(|@a; 5); f(1..3; 4); f(;)",
			"\\((1, 2), (5,))\n\\((1..3,), (4,))\n\\((), ())\n"),
		PrintedCase("sub f(*@a) { say @a.raku }; f(1,2;3;4,5)", "[1, 2, 3, 4, 5]\n"),
		PrintedCase(#"sub f($x, $y) { say "$x|$y" }; f(1,2;3,4)"#, "1 2|3 4\n"),
		PrintedCase("say [Z](1,2; 3,4)", "((1 3) (2 4))\n"),
		PrintedCase("say [X~](<a b>; <c d>)", "(a bc d)\n"),
	]

	@Test("each part between semicolons is one argument that is a list", arguments: SemicolonArgumentProgramTests.cases)
	func semicolons(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a call or a code block under the hyper marks")
struct HyperCallProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("sub f($x) { $x * 2 }; say [1,[2,3]]».&f", "[2 [4 6]]\n"),
		PrintedCase("say ((1,2),(3,4,5))».&{ .elems }", "((1 1) (1 1 1))\n"),
		PrintedCase("my @n = [1,2],[3,-4]; say @n».&{ $_ * 2 }", "[[2 4] [6 -8]]\n"),
		PrintedCase("say <a b>».&uc; say (<a b>, <c d>)».&uc", "(A B)\n((A B) (C D))\n"),
		PrintedCase("say [[{1},{2}],[{3}]]».()", "[[1 2] [3]]\n"),
		PrintedCase("my %h = a => { 1 }, b => { 2 }; say %h».().sort", "(a => 1 b => 2)\n"),
		// A call of elems is made on each list, not on the leaves.
		PrintedCase("say ((1,2),(3,4))».&elems", "(2 2)\n"),
	]

	@Test("a call after the marks goes down into nested lists", arguments: HyperCallProgramTests.cases)
	func calls(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let quantityCases: [PrintedCase] = [
		PrintedCase(#"my @p = set(<a b c>), set(<c d e>); say "@p>>.gist()""#, "Set(a b c) Set(c d e)\n"),
		PrintedCase("my @p = set(<a b c>), set(<c d e>); say @p>>.gist.raku", "[\"Set(a b c)\", \"Set(c d e)\"]\n"),
		PrintedCase("say (set(<a b>), bag(<c c>))>>.Int", "(2 2)\n"),
		PrintedCase("say %(a => set(<x>))>>.gist", "{a => Set(x)}\n"),
		PrintedCase("say [{a => 1}, 2]>>.gist.raku", "[{:a(\"1\")}, \"2\"]\n"),
	]

	@Test("a quantity class that is an element is a leaf of the hyper method", arguments: HyperCallProgramTests.quantityCases)
	func quantityLeaves(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let dimensionCases: [PrintedCase] = [
		PrintedCase("say [[2,[3,4]],[4,[5,6]]]».[1;1].gist", "(4 6)\n"),
		PrintedCase("say [[2,[3,4]],[4,[5,6]]]».[1;0,1].raku", "((3, 4), (5, 6))\n"),
		PrintedCase("my @a = [[2,[3,4]],[4,[5,6]]]; say @a».[0;0]", "(2 4)\n"),
	]

	@Test("a subscript with several dimensions after the marks is read in each element", arguments: HyperCallProgramTests.dimensionCases)
	func dimensions(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: reduction with the assignment")
struct AssignmentReductionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my ($a, $b, $c); [=] $a, $b, $c, 42; say "$a $b $c""#, "42 42 42\n"),
		PrintedCase("my ($a, %h); [=] $a, %h<k>, 1; say $a; say %h<k>", "1\n1\n"),
		PrintedCase("my ($a, @x); [=] @x[0], $a, 5; say @x[0]; say $a", "5\n5\n"),
		// The reduction is a value, and what it gives is the value assigned.
		PrintedCase("my ($a, $b); say ([=] $a, $b, 7); say $a + $b", "7\n14\n"),
		PrintedCase("my ($a, $b); my $r = [=] $a, $b, 9; say $r; say $a, $b", "9\n99\n"),
	]

	@Test("every variable of the list takes the last value", arguments: AssignmentReductionProgramTests.cases)
	func assigns(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a prefix in front of the left end of a range")
struct RangePrecedenceProgramTests {
	static let quietCases: [PrintedCase] = [
		// The warning goes to the error output; the program runs and the prefix applies to the end.
		PrintedCase("use MONKEY-SEE-NO-EVAL; say EVAL('|1..3'); say EVAL('~1..3').raku", "1..3\n\"1\"..3\n"),
		PrintedCase("use MONKEY-SEE-NO-EVAL; try EVAL '|4..5'; say $!.defined", "False\n"),
		// Parentheses, other prefixes and the other end are no reason to warn, also under use fatal.
		PrintedCase("use MONKEY-SEE-NO-EVAL; say EVAL 'use fatal; (|4)..5'; say EVAL 'use fatal; |(4..5)'", "1..5\n(4 5)\n"),
		PrintedCase("use MONKEY-SEE-NO-EVAL; try EVAL 'use fatal; 4..5'; say $!.defined; say EVAL('use fatal; |4+1 .. 5')", "False\n2..5\n"),
		PrintedCase("use MONKEY-SEE-NO-EVAL; say EVAL('-4..5').raku; say EVAL('|4 minmax 5')", "-4..5\n4..5\n"),
		// A block or a later `no fatal` takes the pragma off.
		PrintedCase("use MONKEY-SEE-NO-EVAL; say EVAL 'use fatal; { no fatal; |4..5 }'", "1..5\n"),
		PrintedCase("use MONKEY-SEE-NO-EVAL; say EVAL('{ use fatal; }; |4..5')", "1..5\n"),
		PrintedCase("use MONKEY-SEE-NO-EVAL; say EVAL('use fatal; no fatal; |4..5')", "1..5\n"),
		PrintedCase("use MONKEY-SEE-NO-EVAL; say EVAL('use fatal; { no fatal; ~4..5 }').raku", "\"4\"..5\n"),
		// A cross of the range operator is not a range operator for this check.
		PrintedCase("use MONKEY-SEE-NO-EVAL; try EVAL 'use fatal; |4 X.. 5'; say $!.defined", "False\n"),
	]

	@Test("without use fatal the prefix gives a warning and the program runs", arguments: RangePrecedenceProgramTests.quietCases)
	func quiet(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let fatalCases: [PrintedCase] = [
		PrintedCase(
			"use MONKEY-SEE-NO-EVAL; try EVAL 'use fatal; |4..5'; say $! ~~ X::Worry::Precedence::Range; say $!.action",
			"True\napply a Slip flattener to\n"),
		PrintedCase(
			"use MONKEY-SEE-NO-EVAL; try EVAL 'use fatal; ~4 ^..^ 5'; say $! ~~ X::Worry::Precedence::Range; say $!.action; say $!.message",
			"True\nstringify\nTo stringify a range, parenthesize the whole range.\n(Or parenthesize the whole endpoint expression, if you meant that.)\n"),
		PrintedCase(
			"use MONKEY-SEE-NO-EVAL; try EVAL 'use fatal; |4 R.. 5'; say $! ~~ X::Worry::Precedence::Range",
			"True\n"),
	]

	@Test("under use fatal the warning is an error of its own class", arguments: RangePrecedenceProgramTests.fatalCases)
	func fatal(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
