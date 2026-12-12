// `Set`, `Bag`, `Mix` and their mutable forms, run as whole programs through
// the public API: making them, counting, reading and assigning elements,
// the conversions between the kinds, their text forms, truth and equality.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends. A container has no order of its
// own, so a program sorts what it shows.

import RakuKit
import Testing

@Suite("Programs: Set, Bag and Mix")
struct QuantHashProgramTests {
	static let makingCases: [PrintedCase] = [
		PrintedCase("say set(1,2,2).elems; say bag(1,2,2).elems; say bag(1,2,2).total; say mix(1,2,2).total", "2\n2\n3\n3\n"),
		PrintedCase("my $b = bag(1,2,2); say $b{2}; say $b{1}; say $b{3}", "2\n1\n0\n"),
		PrintedCase("my $s = set(1,2); say $s{1}; say $s{3}; say $s{1}:exists; say $s{3}:exists", "True\nFalse\nTrue\nFalse\n"),
		PrintedCase(
			"say Set.new(1,2).WHAT; say Bag.new(1).WHAT; say Mix.new(1).WHAT; say SetHash.new.WHAT; say BagHash.new.WHAT; say MixHash.new.WHAT",
			"(Set)\n(Bag)\n(Mix)\n(SetHash)\n(BagHash)\n(MixHash)\n"),
		PrintedCase("say Bag.new(<a b a>).pairs.sort", "(a => 2 b => 1)\n"),
		PrintedCase("say Set.new(<a b a>).keys.sort", "(a b)\n"),
		PrintedCase("say set(1,2).pairs.sort", "(1 => True 2 => True)\n"),
		PrintedCase("say bag(<a a b>).values.sort", "(1 2)\n"),
		PrintedCase("say bag(<a a b>).kv.sort", "(1 2 a b)\n"),
		PrintedCase("say set(1,2).keys.sort; say set(<b a c>).keys.sort", "(1 2)\n(a b c)\n"),
		PrintedCase("say mix(1,1,2).pairs.sort; say mix(1,2).total; say mix(1).Bool", "(1 => 2 2 => 1)\n2\nTrue\n"),
		PrintedCase("say bag(1,1,2).total; say bag(1,1,2).elems", "3\n2\n"),
		PrintedCase("say Set.new.elems; say Bag.new.elems; say bag().total", "0\n0\n0\n"),
		PrintedCase("say set(1, 'a', 2.5).elems", "3\n"),
		PrintedCase("say set(1, '1').elems", "2\n"),
		PrintedCase("say bag(1, '1', 1.0).elems", "3\n"),
		PrintedCase("say set((1,2)).elems", "2\n"),
		PrintedCase("say (my $x = set(1,2)).^name", "Set\n"),
	]

	@Test("making the containers and reading them", arguments: QuantHashProgramTests.makingCases)
	func making(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let textCases: [PrintedCase] = [
		PrintedCase("say set(1).raku; say set().raku; say bag(1).raku", "Set.new(1)\nset()\n(1=>1).Bag\n"),
		PrintedCase("say set(1); say bag(1,1); say mix(1); say set(<a>); say bag(<a a a>)", "Set(1)\nBag(1(2))\nMix(1)\nSet(a)\nBag(a(3))\n"),
		PrintedCase("say so set(1); say so set(); say so bag(); say so bag(1); say ?mix(); say set().elems", "True\nFalse\nFalse\nTrue\nFalse\n0\n"),
		PrintedCase("say set(1,2) eqv set(2,1); say set(1) === set(1); say bag(1,1) eqv bag(1,1); say bag(1,1) eqv bag(1)", "True\nTrue\nTrue\nFalse\n"),
		PrintedCase("say set(1,2).Int; say bag(1,2,2).Int; say bag(1,2,2).Numeric", "2\n3\n3\n"),
		PrintedCase("say set(<a b>).elems + bag(<a a>).elems", "3\n"),
		PrintedCase("say bag(1,1,2){1} + bag(1,1,2){2}", "3\n"),
	]

	@Test("text forms, truth, equality and numbers", arguments: QuantHashProgramTests.textCases)
	func text(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let conversionCases: [PrintedCase] = [
		PrintedCase("say set(1,2,3).Bag.^name; say <a b a>.Bag.pairs.sort; say <a b a>.Set.elems; say <a b a>.Mix.total", "Bag\n(a => 2 b => 1)\n2\n3\n"),
		PrintedCase("say set(1,2).Bag.^name; say bag(1,1).Set.^name; say bag(1,1).Mix.^name; say set(1).Mix.^name", "Bag\nSet\nMix\nMix\n"),
		PrintedCase("say bag(1,1,2).Set.keys.sort; say bag(1,1,2).Mix.pairs.sort", "(1 2)\n(1 => 2 2 => 1)\n"),
		PrintedCase("my %h = a => 1, b => 2; say %h.Set.keys.sort; say %h.Bag.pairs.sort", "(a b)\n(a => 1 b => 2)\n"),
		PrintedCase("say set(1,2,3).keys.map(* * 2).sort", "(2 4 6)\n"),
		PrintedCase("for set(5).keys { say $_ }", "5\n"),
		PrintedCase("say bag(<a b a>).grep(*.value > 1).map(*.key)", "(a)\n"),
		PrintedCase("say set(1,2).pick(5).sort.elems", "2\n"),
		PrintedCase("say bag(1,1,1).pick(*).elems", "3\n"),
		PrintedCase("say bag(1,1,1).roll(2).elems", "2\n"),
	]

	@Test("conversions and the methods of lists", arguments: QuantHashProgramTests.conversionCases)
	func conversions(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let mutableCases: [PrintedCase] = [
		PrintedCase("my $s = SetHash.new; $s{1} = True; $s{2} = True; say $s.keys.sort; $s{1}:delete; say $s.keys.sort", "(1 2)\n(2)\n"),
		PrintedCase("my $s = SetHash.new(1,2,3); $s{2} = False; say $s.keys.sort", "(1 3)\n"),
		PrintedCase("my $s = SetHash.new(1,2,3); say $s{2}:delete; say $s{2}:delete; say $s.keys.sort", "True\nFalse\n(1 3)\n"),
		PrintedCase("my $b = BagHash.new(<a b a>); $b{'a'} = 5; say $b.pairs.sort", "(a => 5 b => 1)\n"),
		PrintedCase("my $b = BagHash.new(<a b a>); $b{'a'} = 0; say $b.pairs.sort", "(b => 1)\n"),
		PrintedCase("my $b = BagHash.new(<a b a>); say $b{'a'}:delete; say $b.pairs.sort", "2\n(b => 1)\n"),
		PrintedCase("my $s = SetHash.new; $s<x> = True; say $s<x>; say $s<y>; say $s.elems", "True\nFalse\n1\n"),
		PrintedCase("my $m = MixHash.new; $m<a> = 2.5; say $m<a>; say $m.total", "2.5\n2.5\n"),
		// An immutable container refuses assignment
		PrintedCase("my $s = set(1); try { $s{2} = True }; say $!.^name", "X::Assignment::RO\n"),
	]

	@Test("the mutable containers change in place", arguments: QuantHashProgramTests.mutableCases)
	func mutable(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
