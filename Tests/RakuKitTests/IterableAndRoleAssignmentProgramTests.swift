// The built-in role Iterable (which types do it, as a smartmatch target, as a
// parameter type, in a `multi`), and the built-in roles as the type of a
// variable or an attribute that is assigned to (`Positional`, `Associative`,
// `Callable`, `Numeric`, `Real`, `Stringy`); also the keys and the pairs of
// a `Pair`.
//
// Expected values come from running the language, not from the code under
// test; the programs and the script that runs them in both front-ends of the
// reference are in `t/agents/test-writer/e21e/` (`cases.txt`, `run.pl`).

import RakuKit
import Testing

@Suite("Programs: the role Iterable")
struct IterableRoleProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"say (1, 2) ~~ Iterable; say [1] ~~ Iterable; say (1..3) ~~ Iterable; say (1, 2).Seq ~~ Iterable; say %(a => 1) ~~ Iterable",
			"True\nTrue\nTrue\nTrue\nTrue\n"),
		// Scalars, pairs, sets and junctions are not iterable.
		PrintedCase(
			"say 5 ~~ Iterable; say \"ab\" ~~ Iterable; say (a => 1) ~~ Iterable; say set(1) ~~ Iterable; say any(1, 2) ~~ Iterable; say Int ~~ Iterable",
			"False\nFalse\nFalse\nFalse\nFalse\nFalse\n"),
		PrintedCase("say Iterable.^name; say Iterable.WHAT.gist", "Iterable\n(Iterable)\n"),
		PrintedCase(
			"sub f(Iterable $x) { \"it\" }; say f((1, 2)); say f(1..3); say f(%(a => 1)); my $five = 5; try f($five); say $!.^name",
			"it\nit\nit\nX::TypeCheck::Binding::Parameter\n"),
		PrintedCase(
			"multi m(Iterable $x) { \"iter\" }; multi m($x) { \"other\" }; say m(1..3); say m(5); say m(\"ab\"); say m(set(1)); say m([1])",
			"iter\nother\nother\nother\niter\n"),
		// The type name is followed by a logical operator.
		PrintedCase(
			#"my $v = [1]; say ($v ~~ Iterable && "yes"); my $w = 3; say ($w ~~ Iterable && "yes")"#,
			"yes\nFalse\n"),
		PrintedCase("my $v = [1]; say ($v ~~ Iterable && !($v ~~ Associative))", "True\n"),
	]

	@Test("lists, ranges, sequences and maps are Iterable; nothing else is", arguments: IterableRoleProgramTests.cases)
	func iterable(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: built-in roles as the type of a variable")
struct RoleAssignmentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my Positional $x = 1..3; say $x; my Positional $y = [1, 2]; say $y", "1..3\n[1 2]\n"),
		PrintedCase(
			#"my Numeric $n = 3; say $n; my Numeric $m = 1.5; say $m; my Real $r = 2; say $r; my Stringy $s = "a"; say $s"#,
			"3\n1.5\n2\na\n"),
		PrintedCase("my Callable $c = { $_ + 1 }; say $c(1); my Callable $d = &say; say $d.^name.chars > 0", "2\nTrue\n"),
		PrintedCase("my Associative $h = %(a => 1); say $h; my Associative $i = { b => 2 }; say $i", "{a => 1}\n{b => 2}\n"),
		PrintedCase(
			"my Positional $z; try $z = 5; say $!.^name; say $!.message",
			"X::TypeCheck::Assignment\nType check failed in assignment to $z; expected Positional but got Int (5)\n"),
		PrintedCase(#"my Numeric $n; try $n = "a"; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase("class H { has Positional $.x }; say H.new(x => [1, 2]).x; say H.new(x => (3, 4)).x", "[1 2]\n(3 4)\n"),
		PrintedCase("class H { has Positional $.x }; try H.new(x => 5); say $!.^name", "X::TypeCheck::Assignment\n"),
		PrintedCase("my Positional @a = [1], [2]; say @a; say @a.elems", "[[1] [2]]\n2\n"),
	]

	@Test("a value that does the role is accepted, any other one is a type error", arguments: RoleAssignmentProgramTests.cases)
	func roleAssignment(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: keys and pairs of a Pair")
struct PairViewProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (a => 1).keys; say (a => 1).pairs; say (a => 1).values; say (a => 1).kv", "(a)\n(a => 1)\n(1)\n(a 1)\n"),
		// A pair passed to a hash parameter stays a pair.
		PrintedCase("sub g(%h) { %h.WHAT.gist }; my $p = a => 1; say g($p)", "(Pair)\n"),
	]

	@Test("keys and pairs of a pair are lists of one element", arguments: PairViewProgramTests.cases)
	func pairView(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
