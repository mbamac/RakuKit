// Ranges with ends of any kind, run as whole programs through the public
// API: strings, fractions, an excluded end on either side, an end without
// bound, the text forms, the questions a range answers, `ACCEPTS`,
// arithmetic on a range, equality and ordering of ranges, and the errors for
// ends that are no ends.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends. The language's list of a range of
// strings differs from a successor chain only where the ends have different
// lengths; the programs here say which they mean.

import RakuKit
import Testing

@Suite("Programs: ranges of strings and fractions")
struct RangeFormsProgramTests {
	static let stringCases: [PrintedCase] = [
		PrintedCase("say ('a'..'e').list; say ('a'..^'e').list; say ('a'^..'e').list; say ('a'^..^'e').list", "(a b c d e)\n(a b c d)\n(b c d e)\n(b c d)\n"),
		PrintedCase("say ('az'..'bc').list", "(az ay ax aw av au at as ar aq ap ao an am al ak aj ai ah ag af ae ad ac bz by bx bw bv bu bt bs br bq bp bo bn bm bl bk bj bi bh bg bf be bd bc)\n"),
		PrintedCase("say ('x'..'ab').list; say ('ba'..'ab').list; say ('a'..'zz').elems", "()\n()\n702\n"),
		PrintedCase("say ('A'..'C').list; say ('a'..'a').list; say ('Y'..'d').join", "(A B C)\n(a)\nYZ[\\]^_`abcd\n"),
		PrintedCase("say ('a'..'e').min; say ('a'..'e').max; say ('1'..'9').sum", "a\ne\n45\n"),
		PrintedCase("for 'a'..'c' { print $_ }; say ''; for 'a'..^'c' { print $_ }; say ''", "abc\nab\n"),
		PrintedCase("my @a = 'a'..'c'; say @a; say ('a'..'c').map(*.uc); say ('a'..'c').reverse", "[a b c]\n(A B C)\n(c b a)\n"),
		PrintedCase("say ('a'..'c').^name", "Range\n"),
	]

	@Test("a range of strings", arguments: RangeFormsProgramTests.stringCases)
	func strings(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let fractionCases: [PrintedCase] = [
		PrintedCase("say (1.1..4).list; say (0.5^..2).list; say (1..4.9).list; say (1.5..4).elems; say (1.5..^4.5).elems", "(1.1 2.1 3.1)\n(1.5)\n(1 2 3 4)\n3\n3\n"),
		PrintedCase("say (1.5..4.5).elems", "4\n"),
		PrintedCase("for 1.5..4 { print $_, ' ' }; say ''", "1.5 2.5 3.5 \n"),
		PrintedCase("for 1.5..* { last if $_ > 3; print $_, ' ' }; say ''", "1.5 2.5 \n"),
		PrintedCase("for 2**65 .. 2**65 + 2 { say $_ - 2**65 }", "0\n1\n2\n"),
	]

	@Test("a range of fractions", arguments: RangeFormsProgramTests.fractionCases)
	func fractions(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let textCases: [PrintedCase] = [
		PrintedCase(
			"say (1..3).raku; say ^5; say (^5).raku; say (1..*).raku; say (1..^5).gist; say 1^..^5; say (1.5..3).raku; say ('a'..'e').raku; say ('a'..^'e').raku; say -Inf..1; say *..5; say 1..*",
			"1..3\n^5\n^5\n1..Inf\n1..^5\n1^..^5\n1.5..3\n\"a\"..\"e\"\n\"a\"..^\"e\"\n-Inf..1\n-Inf..5\n1..Inf\n"),
		PrintedCase("say (1.5..3).Numeric; say (1..5).Numeric; say (1..*).Numeric; say (1..5).Int; say (1..5).Str; say (1..*).Str; say ~(1^..^5)", "2\n5\nInf\n5\n1 2 3 4 5\n1..*\n2 3 4\n"),
		PrintedCase("say Range.new(1, 3).raku; say Range.new(1, 3, :excludes-min).raku; say Range.new(1, 3, :excludes-max).raku", "1..3\n1^..3\n1..^3\n"),
	]

	@Test("the text forms of a range", arguments: RangeFormsProgramTests.textCases)
	func text(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let questionCases: [PrintedCase] = [
		PrintedCase(
			"say (1..5).excludes-max; say (1..^5).excludes-max; say (1^..5).excludes-min; say (1..5).infinite; say (1..*).infinite; say (1..5).bounds; say (1^..^5).is-int",
			"False\nTrue\nTrue\nFalse\nTrue\n(1 5)\nTrue\n"),
		PrintedCase("say (1..10).sum; say (1^..^10).sum; say (1..0).sum; say (-Inf..Inf).sum", "55\n44\n0\nNaN\n"),
		PrintedCase("say (1..5).reverse; say (1..5).elems; say (1..^5).elems; say (5..1).elems; say (1^..^2).elems", "(5 4 3 2 1)\n5\n4\n0\n0\n"),
		PrintedCase("say (1..3).pick(*).sort; say (1..5).pick.defined; say (1..5).minmax; say (1..5).min; say (1..^5).max", "(1 2 3)\nTrue\n(1 5)\n1\n5\n"),
		PrintedCase("say (1..3).Bool; say (1..0).Bool; say (1..3).is-int", "True\nTrue\nTrue\n"),
		PrintedCase("say (1..10).head(3); say (1..10).tail(2)", "(1 2 3)\n(9 10)\n"),
	]

	@Test("the questions a range answers", arguments: RangeFormsProgramTests.questionCases)
	func questions(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let matchingCases: [PrintedCase] = [
		PrintedCase("say 3 ~~ 1..5; say 5 ~~ 1^..5; say 5 ~~ 1..^5; say 2.5 ~~ 1..5; say 'c' ~~ 'a'..'e'; say 'cc' ~~ 'a'..'e'", "True\nTrue\nFalse\nTrue\nTrue\nTrue\n"),
		PrintedCase("say (2..3) ~~ (1..5); say (1..6) ~~ (1..5); say 1.5 ~~ 1..*; say (1..5).ACCEPTS(3); say (1..5).ACCEPTS(7)", "True\nFalse\nTrue\nTrue\nFalse\n"),
		PrintedCase("say 1..3 ~~ Range", "True\n"),
	]

	@Test("a range as a pattern", arguments: RangeFormsProgramTests.matchingCases)
	func matching(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let arithmeticCases: [PrintedCase] = [
		PrintedCase("say (1..3) + 0.5; say (1..3) * 2; say (1..3) - 1; say ^4 × 2; say ^4 ÷ 2; say 1 + (1..3)", "1.5..3.5\n2..6\n0..2\n^8\n0.0..^2.0\n2..4\n"),
	]

	@Test("arithmetic on a range moves its ends", arguments: RangeFormsProgramTests.arithmeticCases)
	func arithmetic(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let comparisonCases: [PrintedCase] = [
		PrintedCase(
			"say (1..3) eqv (1..3); say (1..3) === (1..3); say (1..3) eqv (1.0..3); say (1..*) eqv (1..Inf); say (1..3) eqv (1..4); say (1..3) cmp (1..4); say (1..3) cmp (1..3)",
			"True\nTrue\nFalse\nTrue\nFalse\nLess\nSame\n"),
	]

	@Test("equality and order of ranges", arguments: RangeFormsProgramTests.comparisonCases)
	func comparisons(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let errorCases: [PrintedCase] = [
		PrintedCase("try { my $r = 0 .. ^10 }; say $!.^name; try { my $r = 5 .. 'a' }; say $!.^name", "X::Range::InvalidArg\nX::Str::Numeric\n"),
	]

	@Test("ends that are no ends", arguments: RangeFormsProgramTests.errorCases)
	func errors(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let indexCases: [PrintedCase] = [
		PrintedCase("say (1..10)[2]; say (1..10)[2,3]; say (1..10)[^3]; say (1..*)[^3]; say (1..*)[2..4]", "3\n(3 4)\n(1 2 3)\n(1 2 3)\n(3 4 5)\n"),
		PrintedCase("say (42 xx *)[^2]; say (1..*).head(2)", "(42 42)\n(1 2)\n"),
	]

	@Test("a range is indexed like a list", arguments: RangeFormsProgramTests.indexCases)
	func indexes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
