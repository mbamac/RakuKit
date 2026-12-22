// `combinations`, `permutations`, `pick` and `roll`, run as whole programs
// through the public API. What is random is checked by the number of values
// and by where they come from, never by which they are.
//
// Expected values come from running the language. Two differ on purpose:
// there is no combination of two values of nothing, and rolling a negative
// number of times gives nothing.

import RakuKit
import Testing

@Suite("Programs: pick and roll of a range without end of count")
struct RangeHyperWhateverProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1..5).pick(**).head(7).elems"#, "7\n"),
		PrintedCase(#"try { (1..5).roll(**) }; say $!.^name"#, "X::Multi::NoMatch\n"),
	]

	@Test("pick goes round the range without end, roll refuses a HyperWhatever", arguments: RangeHyperWhateverProgramTests.cases)
	func hyperWhatever(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: combinations and permutations")
struct CombinationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say ().combinations.raku; say (1,).combinations.raku"#, "((),).Seq\n((), (1,)).Seq\n"),
		PrintedCase(#"say ().combinations(0).raku; say (1,).combinations(0).raku"#, "((),).Seq\n((),).Seq\n"),
		PrintedCase(#"say ().combinations(2).raku; say (1,).combinations(2).raku"#, "().Seq\n().Seq\n"),
		PrintedCase(#"say ().permutations.raku; say (1,).permutations.raku"#, "((),).Seq\n((1,),).Seq\n"),
		PrintedCase(#"say (1,2,3).combinations(1^..^4).elems; say (1,2,3).combinations(2..*).elems"#, "4\n4\n"),
		PrintedCase(#"say (1,2,3).combinations(-2..1).raku"#, "((), (1,), (2,), (3,)).Seq\n"),
		PrintedCase(#"say (1,2,3).combinations(2.7).raku"#, "((1, 2), (1, 3), (2, 3)).Seq\n"),
		PrintedCase(#"say combinations(3, 2).raku"#, "((0, 1), (0, 2), (1, 2)).Seq\n"),
		PrintedCase(#"say combinations(0).raku; say permutations(0).raku; say permutations(-1).raku; say permutations(1).raku"#, "((),).Seq\n((),).Seq\n((),).Seq\n((0,),).Seq\n"),
		PrintedCase(#"say combinations(2,5).raku; say combinations(3,-1).raku"#, "().Seq\n().Seq\n"),
		PrintedCase(#"say (^30).combinations(3).elems"#, "4060\n"),
		PrintedCase(#"say permutations(21).elems; say ?permutations(21)"#, "51090942171709440000\nTrue\n"),
		PrintedCase(#"try { permutations(21).head }; say $!.^name"#, "X::AdHoc\n"),
		PrintedCase(#"say (1,2,3).combinations(2)[0].^name; say (1,2).permutations[0].^name"#, "List\nList\n"),
		PrintedCase(#"say 42.combinations.raku; say Int.combinations.elems"#, "((), (42,)).Seq\n2\n"),
		PrintedCase(#"say (1,2,3).map(* + 0).combinations(2).raku"#, "((1, 2), (1, 3), (2, 3)).Seq\n"),
	]

	@Test("sizes, empty sources and the forms that take a number", arguments: CombinationProgramTests.cases)
	func combinatorics(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: pick")
struct PickProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say ().pick.raku; say (1,2,3).pick(0).raku"#, "Nil\n().Seq\n"),
		PrintedCase(#"say ().pick(0).^name; say ().pick(2).^name; say ().pick(*).raku"#, "List\nList\n()\n"),
		PrintedCase(#"say (1,2,3).pick ∈ (1,2,3); say (1,2,3).pick(5).elems; say (1,2,3).pick(*).sort.raku"#, "True\n3\n(1, 2, 3).Seq\n"),
		PrintedCase(#"say (1,2,3).pick({ 2 }).elems; say (1,2,3).pick(* - 1).elems"#, "2\n2\n"),
		PrintedCase(#"say (1,2,3).pick(2.9).elems; say (1,2,3).pick("2").elems; say (1,2,3).pick(Inf).elems"#, "2\n2\n3\n"),
		PrintedCase(#"try { (1,2,3).pick(-1) }; say $!.^name; say $!.got"#, "X::OutOfRange\n-1\n"),
		PrintedCase(#"say (1..3).pick(-1).raku"#, "().Seq\n"),
		PrintedCase(#"my %h = a => 1; say %h.pick.^name; say %h.pick(5).elems; say ().Hash.pick.raku"#, "Pair\n1\nNil\n"),
		PrintedCase(#"my $b = <a a b>.Bag; say $b.pick ∈ <a b>; say $b.pick(10).elems; say <x>.Set.pick"#, "True\n3\nx\n"),
		PrintedCase(#"my $b = <a a b>.BagHash; say $b.pick(*).elems; say $b.total"#, "3\n3\n"),
		PrintedCase(#"my $r = (a => 2).Mix.pick; say $r.^name; say $r.exception.^name; say $r.exception.message; $r.so"#, "Failure\nX::AdHoc\n.pick is not supported on a Mix, maybe use .roll instead?\n"),
		PrintedCase(#"enum C <r g b>; say C.pick(*).elems; say Bool.pick ~~ Bool; say r.pick(2).elems"#, "3\nTrue\n1\n"),
		PrintedCase(#"say 42.pick; say Int.pick.raku"#, "42\nInt\n"),
		PrintedCase(#"say pick(2, "x", "x").raku; say pick(2).raku"#, "(\"x\", \"x\").Seq\n()\n"),
	]

	@Test("pick takes values without putting them back", arguments: PickProgramTests.cases)
	func pick(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: roll")
struct RollProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say ().roll.raku; say ().roll(2).raku; say ().roll(*).raku; say ().roll(*).is-lazy"#, "Nil\n().Seq\n().Seq\nFalse\n"),
		PrintedCase(#"say (7,).roll(3).raku; say (7,7).roll(*).head(4).raku"#, "(7, 7, 7).Seq\n(7, 7, 7, 7).Seq\n"),
		PrintedCase(#"say (7,7).roll(*).is-lazy; say (7,7).roll(Inf).is-lazy"#, "True\nTrue\n"),
		PrintedCase(#"say (1,2,3).roll ∈ (1,2,3); say (1,2,3).roll(10).elems; say so all((1,2,3).roll(10)) < 4"#, "True\n10\nTrue\n"),
		PrintedCase(#"say (1,2,3).roll(0).raku; say (1,2,3).roll(-1).head(3).raku; say (1..3).roll(-1).head(3).raku"#, "().Seq\n().Seq\n().Seq\n"),
		PrintedCase(#"try { (1,2,3).roll({ 2 }) }; say $!.^name"#, "X::Multi::NoMatch\n"),
		PrintedCase(#"my @a = 1,1; $_++ for @a.roll(1); say @a.sum"#, "3\n"),
		PrintedCase(#"my $b = <a a b>.Bag; say $b.roll(5).elems; say $b.roll({ 2 }).elems"#, "5\n2\n"),
		PrintedCase(#"say (a => 2).Mix.roll; say (a => -1).Mix.roll.raku"#, "a\nNil\n"),
	]

	@Test("roll takes values and puts them back", arguments: RollProgramTests.cases)
	func roll(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
