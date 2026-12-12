// The repetition operators `x` and `xx`, run as whole programs through the
// public API: counts of zero, below zero and not whole, the left side
// computed again for every copy, an endless `xx *` that stays lazy, `x=`,
// and the operators called by name.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends. The cases of `xx=` are the one
// exception: this program treats it like any other assignment form (the
// target gets `target xx count`), and the expected values follow that rule.

import RakuKit
import Testing

@Suite("Programs: x and xx")
struct RepetitionProgramTests {
	static let stringCases: [PrintedCase] = [
		PrintedCase("say 'ab' x 3; say 'a' x 0; say 'a' x -1; say 'a' x 2.7; say 'a' x '3'; say 'a' x True", "ababab\n\n\naa\naaa\na\n"),
		PrintedCase("say 'ab' x 2 x 2", "abababab\n"),
		PrintedCase("say (1,2) x 2", "1 21 2\n"),
		PrintedCase("say 5 x 3; say 5 x 3 + 1", "555\n5555\n"),
		PrintedCase("say 'a' x 3 ~ 'b'", "aaab\n"),
		PrintedCase("my $s = 'ab'; $s x= 3; say $s", "ababab\n"),
		PrintedCase("my $s = 'a'; $s x= 0; say $s.raku", "\"\"\n"),
		PrintedCase("say 'z' x 3, 'y' x 2", "zzzyy\n"),
		PrintedCase("say \"a\" x 3 eq \"aaa\"", "True\n"),
		PrintedCase("say ('a' x 3).chars; say ('ab' x 2.9).chars", "3\n4\n"),
		PrintedCase("say 'é' x 2", "éé\n"),
		PrintedCase("say '' x 5 eq ''", "True\n"),
		PrintedCase("say 'a' x (1+1)", "aa\n"),
		PrintedCase("my $n = 2; say 'a' x $n; say 'a' xx $n", "aa\n(a a)\n"),
		PrintedCase("my @x = <a b>; say 'z' x @x", "zz\n"),
		PrintedCase("say infix:<x>('a', 2); say &infix:<x>('a', 3)", "aa\naaa\n"),
	]

	@Test("x makes a string", arguments: RepetitionProgramTests.stringCases)
	func strings(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let listCases: [PrintedCase] = [
		PrintedCase("say (1,2) xx 2", "((1 2) (1 2))\n"),
		PrintedCase("say 0 xx 3", "(0 0 0)\n"),
		PrintedCase("say 'a' xx 0; say 'a' xx -1; say 'a' xx 2.5; say 'a' xx '2'", "()\n()\n(a a)\n(a a)\n"),
		PrintedCase("say (1 xx 3).^name; say (1 xx 3).elems", "Seq\n3\n"),
		PrintedCase("say <a b> xx 2", "((a b) (a b))\n"),
		PrintedCase("my @l = <a b>; say @l xx 2", "([a b] [a b])\n"),
		PrintedCase("say ((1,2) xx 2).flat", "(1 2 1 2)\n"),
		PrintedCase("say (^2 xx 2)", "(^2 ^2)\n"),
		PrintedCase("say 'a' xx 2 xx 2", "((a a) (a a))\n"),
		PrintedCase("say ('a' xx 2) xx 2", "((a a) (a a))\n"),
		PrintedCase("say 3 xx 2 xx 2", "((3 3) (3 3))\n"),
		PrintedCase("say (1, 2 xx 2)", "(1 (2 2))\n"),
		PrintedCase("say (1 xx 2, 3 xx 2)", "((1 1) (3 3))\n"),
		PrintedCase("say (1 xx 2) + (2 xx 2)", "4\n"),
		PrintedCase("say ((1, 2) xx 0).elems", "0\n"),
		PrintedCase("say (1 xx 3).sum; say (1 xx 3).reverse; say (1 xx 3).join('-'); say ('a' xx 3).join", "3\n(1 1 1)\n1-1-1\naaa\n"),
		PrintedCase("say 'a' xx (1+1)", "(a a)\n"),
		PrintedCase("my @x = <a b>; say 'z' xx @x", "(z z)\n"),
		PrintedCase("my $t = 'q'; say $t xx 2; say ($t ~ 'r') xx 2", "(q q)\n(qr qr)\n"),
		PrintedCase("say infix:<xx>('a', 2); say &infix:<xx>('a', 2)", "(a a)\n(a a)\n"),
		// The assignment form: the target becomes `target xx count`
		PrintedCase("my $s = 'a'; $s xx= 3; say $s", "(a a a)\n"),
		PrintedCase("my $n = 5; $n xx= 2; say $n", "(5 5)\n"),
		PrintedCase("my $l = (1, 2); $l xx= 2; say $l", "((1 2) (1 2))\n"),
		PrintedCase("say (-> { 7 } xx 2).elems", "2\n"),
		PrintedCase("say (Any xx 2).raku", "(Any, Any).Seq\n"),
	]

	@Test("xx makes a list", arguments: RepetitionProgramTests.listCases)
	func lists(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// The left side of xx is computed again for every copy; with a count of
	// zero it is not computed at all.
	static let recomputeCases: [PrintedCase] = [
		PrintedCase("my $c = 0; say ($c++ xx 3); say $c", "(0 1 2)\n3\n"),
		PrintedCase("my $c = 0; say ((++$c) xx 3)", "(1 2 3)\n"),
		PrintedCase("my $c = 0; my @a = ($c++ xx 3); say @a; say $c", "[0 1 2]\n3\n"),
		PrintedCase("my $i = 0; sub next-val { $i++ }; say next-val() xx 3", "(0 1 2)\n"),
		PrintedCase("my $i = 0; sub nv { $i++ }; say (nv() xx 0); say $i", "()\n0\n"),
		PrintedCase("my $i = 0; sub nv { $i++ }; say (nv() xx 2); say $i", "(0 1)\n2\n"),
		// A value that is not computed is shared by the copies
		PrintedCase("my @a = 1 xx 3; @a[0] = 9; say @a", "[9 1 1]\n"),
		PrintedCase("my @a = [1] xx 2; @a[0][0] = 9; say @a", "[[9] [1]]\n"),
		PrintedCase("my @a = (my $x = 1) xx 2; say @a", "[1 1]\n"),
		PrintedCase("my @a = Int xx 2; say @a.raku", "[Int, Int]\n"),
	]

	@Test("the left side of xx is computed for every copy", arguments: RepetitionProgramTests.recomputeCases)
	func recomputing(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let lazyCases: [PrintedCase] = [
		PrintedCase("say (42 xx *).is-lazy; say (42 xx 3).is-lazy", "True\nFalse\n"),
		PrintedCase("say (5 xx *).head(3)", "(5 5 5)\n"),
		PrintedCase("say (5 xx Inf).head(2)", "(5 5)\n"),
		PrintedCase("my $n = 0; for 'a' xx * { last if ++$n > 3; print $_ }; say ''", "aaa\n"),
		PrintedCase("try { (1 xx *).elems }; say $!.^name", "X::Cannot::Lazy\n"),
	]

	@Test("an endless count gives a lazy list", arguments: RepetitionProgramTests.lazyCases)
	func lazy(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
