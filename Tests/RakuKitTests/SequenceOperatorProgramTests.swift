// The sequence operator `...` and its variants, run as whole programs through
// the public API: arithmetic and geometric sequences deduced from the first
// values, a generator of one, two or no arguments, the ways a sequence ends (a
// value, a test, a star), the end that is overshot, the variants that leave out
// an end, strings, a sequence in several parts, and the error of a sequence
// that cannot be deduced.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends. A sequence without an end is only
// read with `.head` or an index.

import RakuKit
import Testing

@Suite("Programs: sequences deduced from the first values")
struct DeducedSequenceProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say 1,2,3 ... 10; say 1, 3 ... 11; say 10, 8 ... 0", "(1 2 3 4 5 6 7 8 9 10)\n(1 3 5 7 9 11)\n(10 8 6 4 2 0)\n"),
		PrintedCase("say 1, 2, 4 ... 64; say 1, 3, 9 ... 81; say 1, 10, 100 ... 10000", "(1 2 4 8 16 32 64)\n(1 3 9 27 81)\n(1 10 100 1000 10000)\n"),
		PrintedCase("say 1 ... 5; say 5 ... 1; say 3 ... 1; say 0 ... 3; say -3 ... 0; say 1 ... -1", "(1 2 3 4 5)\n(5 4 3 2 1)\n(3 2 1)\n(0 1 2 3)\n(-3 -2 -1 0)\n(1 0 -1)\n"),
		PrintedCase("say 1, 0 ... -2; say 4, 3 ... 1; say 1, -1 ... -5; say 7 ... 5", "(1 0 -1 -2)\n(4 3 2 1)\n(1 -1 -3 -5)\n(7 6 5)\n"),
		PrintedCase("say 0.5, 1 ... 3; say 1.5 ... 4", "(0.5 1 1.5 2 2.5 3)\n(1.5 2.5 3.5)\n"),
		PrintedCase("say 5 ... 5; say 1, 2 ... 2; say 3, 2 ... 3; say 1, 2, 3 ... 3; say 1, 1 ... 1", "(5)\n(1 2)\n(3)\n(1 2 3)\n(1)\n"),
		PrintedCase("say ((1, 2, 4) ... 32); say 2, 4, 8 ... 128; say 2, 4, 6 ... 12", "(1 2 4 8 16 32)\n(2 4 8 16 32 64 128)\n(2 4 6 8 10 12)\n"),
		PrintedCase("say 1...3; say 1 … 3", "(1 2 3)\n(1 2 3)\n"),
	]

	@Test("the step is deduced from the first values", arguments: DeducedSequenceProgramTests.cases)
	func deduced(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// An end that the sequence steps over stops it before the end.
	static let overshootCases: [PrintedCase] = [
		PrintedCase("say 1, 3 ... 10; say 10, 7 ... 0; say 1, 2, 4 ... 100", "(1 3 5 7 9)\n(10 7 4 1)\n(1 2 4 8 16 32 64)\n"),
	]

	@Test("an arithmetic or geometric sequence stops where it steps over the end", arguments: DeducedSequenceProgramTests.overshootCases)
	func overshoot(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("a sequence that cannot be deduced is an error")
	func cannotDeduce() throws {
		try expectStageOutput(
			PrintedCase(
				"try { say 1, 2, 4, 5 ... 10; CATCH { default { say .^name } } }", "X::Sequence::Deduction\n"))
		try expectStageOutput(
			PrintedCase(
				"try { say 1, 4, 9 ... 100; CATCH { default { say .^name } } }", "X::Sequence::Deduction\n"))
	}
}

@Suite("Programs: sequences made by a generator")
struct GeneratedSequenceProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say 1, { $_ * 2 } ... 64; say 1, -> $x { $x + 1 } ... 4; say 1, * + 2 ... 7", "(1 2 4 8 16 32 64)\n(1 2 3 4)\n(1 3 5 7)\n"),
		PrintedCase("say 1, 1, -> $a, $b { $a + $b } ... 55; say 1, 1, * + * ... 55", "(1 1 2 3 5 8 13 21 34 55)\n(1 1 2 3 5 8 13 21 34 55)\n"),
		PrintedCase("my $i = 5; say 1, -> { $i++ } ... 7", "(1 5 6 7)\n"),
		PrintedCase("say (1, 1, * + * ... *)[^8]", "(1 1 2 3 5 8 13 21)\n"),
		// The start may be written as a list in parentheses and may hold more than the generator needs.
		PrintedCase("say 1, 2 ... * > 7; say 1, 2 ...^ * > 7", "(1 2 3 4 5 6 7 8)\n(1 2 3 4 5 6 7)\n"),
		PrintedCase("say 1, { $_ + 1 } ...^ 4", "(1 2 3)\n"),
	]

	@Test("the generator is called with as many of the last values as it takes", arguments: GeneratedSequenceProgramTests.cases)
	func generators(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the end of a sequence")
struct SequenceEndProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say 1 ...^ 5; say 1 ^... 5; say 1 ^...^ 5; say 1, 2, 3 ...^ 5; say 1, 2 ...^ 4", "(1 2 3 4)\n(2 3 4 5)\n(2 3 4)\n(1 2 3 4)\n(1 2 3)\n"),
		PrintedCase("say (1, 3 ... *)[^5]; say (1, 2, 4 ... *).head(6); say (1 ... Inf).head(3); say (1 ... *)[3]", "(1 3 5 7 9)\n(1 2 4 8 16 32)\n(1 2 3)\n4\n"),
		PrintedCase("say (1 ... *).is-lazy; say (1 ... 5).is-lazy", "True\nFalse\n"),
		PrintedCase("say (1 ... 3).elems; say (1 ... 3).sum; say (1 ... 3).^name; say (1 ... 4).reverse", "3\n6\nSeq\n(4 3 2 1)\n"),
		PrintedCase("my @a = 1, 2 ... 4; say @a; my @b = 1 ... 3; say @b.elems", "[1 2 3 4]\n3\n"),
		PrintedCase("say 1, { last if $_ > 3; $_ + 1 } ... 100", "(1 2 3 4)\n"),
	]

	@Test("a sequence ends at a value, at a test or not at all", arguments: SequenceEndProgramTests.cases)
	func ends(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: sequences of strings and sequences in several parts")
struct StringAndChainedSequenceProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say 'a' ... 'e'; say 'a' ...^ 'e'; say 'e' ... 'a'; say 'c' ... 'a'; say 'a' ... 'a'", "(a b c d e)\n(a b c d)\n(e d c b a)\n(c b a)\n(a)\n"),
		PrintedCase("say 'a', 'c' ... 'i'; say ('a' ... 'c').join", "(a c d e f g h i)\nabc\n"),
		PrintedCase("say 1 ... 5 ... 1; say 1 ... 3 ... 1", "(1 2 3 4 5 4 3 2 1)\n(1 2 3 2 1)\n"),
		// A list after the end starts the next part with its first value as the end of this one.
		PrintedCase("say 1, 2 ... 4, 10 ... 50; say 1, 3 ... 7, 15", "(1 2 3 4 10 16 22 28 34 40 46 50)\n(1 3 5 7 15)\n"),
	]

	@Test("a string sequence counts as strings do, and the parts of a chain follow one another", arguments: StringAndChainedSequenceProgramTests.cases)
	func strings(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
