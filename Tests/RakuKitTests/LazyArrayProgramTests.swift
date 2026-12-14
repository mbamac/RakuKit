// Lazy arrays and lists: an array that takes values from a source without an
// end and computes them when they are read, `[lazy ^N]` on every kind of
// target, slurpy parameters that meet a source without an end, and `eqv` on
// sequences, finite and endless.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends. Programs that only list the first
// values of an endless source never read it to the end.
//
// A slurpy array that is given a lazy source with an end holds all its values
// and says it is not lazy; the cases here leave that one out.

import RakuKit
import Testing

@Suite("Programs: lazy arrays")
struct LazyArrayProgramTests {
	static let readingCases: [PrintedCase] = [
		PrintedCase("my @a = 1...*; say @a[3]; say @a.is-lazy; say @a[^5]", "4\nTrue\n(1 2 3 4 5)\n"),
		PrintedCase("my @a = 1, 2 ... *; say @a[^6]", "(1 2 3 4 5 6)\n"),
		PrintedCase("my @a = 1 xx *; say @a[^3]; say @a.is-lazy", "(1 1 1)\nTrue\n"),
		PrintedCase("my @a = 1...*; say @a[5]; say @a[2]; say @a.is-lazy", "6\n3\nTrue\n"),
		PrintedCase("my @a = 1...*; say @a.head(3); say @a[1..3]", "(1 2 3)\n(2 3 4)\n"),
		PrintedCase("my @a = 1...*; say @a.head(2).^name; say @a[0..2].^name", "Seq\nList\n"),
		PrintedCase("my @a = 1...*; my @b = @a[^3]; say @b", "[1 2 3]\n"),
		PrintedCase("my @a = 1...*; say @a.gist", "[...]\n"),
		PrintedCase("my ($a, $b) = 1...*; say $a, $b", "12\n"),
		// The array in a list of targets takes what is left, lazily.
		PrintedCase("my ($a, @b) = 1..*; say $a; say @b[^2]; say @b.is-lazy", "1\n(2 3)\nTrue\n"),
		PrintedCase("my ($a, @b) = 1...*; say $a; say @b[^2]", "1\n(2 3)\n"),
	]

	@Test("an array takes values from a source without an end only as far as they are read", arguments: LazyArrayProgramTests.readingCases)
	func reading(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let loopCases: [PrintedCase] = [
		PrintedCase("my @a = 1..*; my $s = 0; for @a { $s += $_; last if $_ >= 4 }; say $s", "10\n"),
		PrintedCase("my @a = 1...*; for @a -> $x { last if $x > 2; print $x }; say ''", "12\n"),
	]

	@Test("a loop over a lazy array stops when it says so", arguments: LazyArrayProgramTests.loopCases)
	func loops(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let endCases: [PrintedCase] = [
		// The array is lazy until the source runs out, and not after.
		PrintedCase("my @e = (1,2,3).lazy; say @e.is-lazy; say @e[^5]; say @e.is-lazy", "True\n(1 2 3 (Any) (Any))\nFalse\n"),
		PrintedCase("my @a = lazy <a b c>; say @a.is-lazy; say @a[2]; say @a[3].defined; say @a.is-lazy", "True\nc\nFalse\nFalse\n"),
		PrintedCase("say (1...*).list.is-lazy; say (1...*).Array.is-lazy; say (1...*).List[^2]", "True\nTrue\n(1 2)\n"),
		PrintedCase("my @a = 1...*; @a = 5,6; say @a.is-lazy; say @a", "False\n[5 6]\n"),
		PrintedCase("my @a = 1...*; @a[2] = 99; say @a[^4]", "(1 2 99 4)\n"),
	]

	@Test("a lazy array stops being lazy when its source ends or when it is assigned", arguments: LazyArrayProgramTests.endCases)
	func ends(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let refusalCases: [PrintedCase] = [
		PrintedCase("my @a = 1...*; try { say @a.elems }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("my @a = 1...*; try { say @a[*-1] }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("my @a = 1...*; try { @a.push(5) }; say $!.^name; say $!.message", "X::Cannot::Lazy\nCannot push to a lazy list onto a Array\n"),
		PrintedCase("my @a = 1...*; try { say +@a }; say $!.^name; try { say @a.sum }; say $!.^name", "X::Cannot::Lazy\nX::Cannot::Lazy\n"),
	]

	@Test("what needs every value of a lazy array is refused", arguments: LazyArrayProgramTests.refusalCases)
	func refusals(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a lazy list as the index")
struct LazyIndexProgramTests {
	static let cases: [PrintedCase] = [
		// The first index with no element ends the slice.
		PrintedCase("say (1,2,3)[lazy 0,1,7,2]", "(1 2)\n"),
		PrintedCase("say (1,2,3,4)[lazy 3,2,1,0,5,1]", "(4 3 2 1)\n"),
		PrintedCase("say <a b c>[lazy 2,1,0,3]", "(c b a)\n"),
		PrintedCase("my @a = 1,2,3; say @a[lazy ^5]", "(1 2 3)\n"),
		PrintedCase("my @a = 1,2,3; say @a[lazy 1,0]", "(2 1)\n"),
		PrintedCase("my @a = 1,2,3; say @a[lazy (0,1,2,3).Seq]", "(1 2 3)\n"),
		PrintedCase("say (10,20,30)[lazy 0..*]", "(10 20 30)\n"),
		PrintedCase("say (10,20,30)[lazy ^2].^name", "List\n"),
		PrintedCase("say (1..5)[lazy 0,1]", "(1 2)\n"),
		PrintedCase("my @a = 1...*; say @a[lazy ^4]", "(1 2 3 4)\n"),
		// An index that is not lazy fills what is missing.
		PrintedCase("say (1,2,3)[^5]", "(1 2 3 Nil Nil)\n"),
		PrintedCase("my %h = a => 1; say %h<a b>", "(1 (Any))\n"),
	]

	@Test("a lazy index is read one by one up to the first index without an element", arguments: LazyIndexProgramTests.cases)
	func lazyIndex(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: slurpy parameters and sources without an end")
struct LazySlurpyProgramTests {
	static let cases: [PrintedCase] = [
		// A source without an end as the last argument stays lazy in the array.
		PrintedCase("sub f(*@a) { @a.is-lazy }; say f(1...*)", "True\n"),
		PrintedCase("sub f(*@a) { @a[^3] }; say f(1...*)", "(1 2 3)\n"),
		PrintedCase("sub f(+@a) { @a[^3] }; say f(1...*)", "(1 2 3)\n"),
		// Ranges and sequences are taken apart, also inside a list.
		PrintedCase("sub f(*@a) { @a.raku }; say f(1..3); say f((1,2).Seq); say f(1..2, 5); say f((1..2, 3..4))", "[1, 2, 3]\n[1, 2]\n[1, 2, 5]\n[1, 2, 3, 4]\n"),
		PrintedCase("sub f(*@a) { @a.raku }; say f((1..2, [3, 4], (5, 6).Seq))", "[1, 2, 3, 4, 5, 6]\n"),
		PrintedCase("sub f(*@a) { @a.raku }; say f((1,2,3).Seq); say f(1..3, 'x')", "[1, 2, 3]\n[1, 2, 3, \"x\"]\n"),
		PrintedCase("sub f(*@a) { @a.raku }; say f(1, 2 ... 4)", "[1, 2, 3, 4]\n"),
		PrintedCase("sub f(*@a) { @a.elems }; say f(1, 2, 3); say f(<a b c>, 1)", "3\n4\n"),
	]

	@Test("a slurpy array takes ranges and sequences apart and keeps an endless source lazy", arguments: LazySlurpyProgramTests.cases)
	func slurpy(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: eqv on sequences")
struct SequenceEquivalenceProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1,2).Seq eqv (1,2).Seq; say (1,2).Seq eqv (1,3).Seq; say (1,2).Seq eqv (1,2,3).Seq", "True\nFalse\nFalse\n"),
		PrintedCase("say (1..3).Seq eqv (1..3).Seq; say ().Seq eqv ().Seq", "True\nTrue\n"),
		PrintedCase("say (1,2).Seq eqv (1,2)", "False\n"),
		// A lazy side is not read: the answer is no.
		PrintedCase("say (1...*) eqv (1,2); say (1,2) eqv (1...*); say (1,2).Seq eqv (1,2)", "False\nFalse\nFalse\n"),
		PrintedCase("my @a = 1...*; say @a eqv (1, 2, 3)", "False\n"),
		// Two lazy sequences cannot be compared.
		PrintedCase("try { (1...*) eqv (1...*) }; say $!.^name", "X::Cannot::Lazy\n"),
	]

	@Test("sequences are equivalent by their values and a lazy one is never read", arguments: SequenceEquivalenceProgramTests.cases)
	func sequences(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
