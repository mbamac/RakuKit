// The set operators of the second operator stage, run as whole programs
// through the public API: the union, intersection, difference and symmetric
// difference, the membership and subset operators, the equality of sets, the
// addition and multiplication of bags, the kinds of the results, `op=` forms,
// the operators as values and reductions with them.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends. A set has no order of its own, so a
// program sorts what it shows.

import RakuKit
import Testing

@Suite("Programs: set operators")
struct SetOperatorProgramTests {
	static let setCases: [PrintedCase] = [
		// The two spellings of each operator are the same operator
		PrintedCase("say (set(1,2,3) (|) set(3,4)).keys.sort", "(1 2 3 4)\n"),
		PrintedCase("say (set(1,2,3) ∪ set(3,4)).keys.sort", "(1 2 3 4)\n"),
		PrintedCase("say (set(1,2,3) (&) set(2,3,4)).keys.sort", "(2 3)\n"),
		PrintedCase("say (set(1,2,3) ∩ set(2,3,4)).keys.sort", "(2 3)\n"),
		PrintedCase("say (set(1,2,3) (-) set(2)).keys.sort", "(1 3)\n"),
		PrintedCase("say (set(1,2,3) ∖ set(2)).keys.sort", "(1 3)\n"),
		PrintedCase("say (set(1,2) (^) set(2,3)).keys.sort", "(1 3)\n"),
		PrintedCase("say (set(1,2) ⊖ set(2,3)).keys.sort", "(1 3)\n"),
		// Lists and single values are made into sets
		PrintedCase("say ((1,2) (|) (2,3)).^name; say ((1,2) (|) (2,3)).keys.sort", "Set\n(1 2 3)\n"),
		PrintedCase("say (<a b c> (|) <c d>).keys.sort", "(a b c d)\n"),
		PrintedCase("say (\"a\" (|) \"b\").keys.sort", "(a b)\n"),
		PrintedCase("say (1 (|) 2).keys.sort", "(1 2)\n"),
		PrintedCase("say (1 ∩ 1).keys", "(1)\n"),
		PrintedCase("say (set(1,2) (|) <a b>).elems", "4\n"),
		PrintedCase("say (set(<a b c>) (-) <b>).keys.sort", "(a c)\n"),
		PrintedCase("say (<a b c> (-) set(<b>)).keys.sort", "(a c)\n"),
		PrintedCase("say (%(a => 1, b => 0) (|) <c>).keys.sort", "(a c)\n"),
		PrintedCase("say ((1..5) (&) (3..8)).keys.sort", "(3 4 5)\n"),
		PrintedCase("say ((1..3) (-) (2..2)).keys.sort", "(1 3)\n"),
		// More than two operands are one operation
		PrintedCase("say (set(1) (|) set(2) (|) set(3)).keys.sort", "(1 2 3)\n"),
		PrintedCase("say (set(1,2,3) (&) set(2,3,4) (&) set(3,4)).keys.sort", "(3)\n"),
		// Nothing left
		PrintedCase("say (set() (|) set()).elems", "0\n"),
		PrintedCase("say (set(1,2) (|) set()).elems", "2\n"),
		PrintedCase("say (set(1) (-) set(1)).elems", "0\n"),
		PrintedCase("say so (set(1,2) (&) set(3,4))", "False\n"),
		PrintedCase("say (set(1) (&) set(2)).elems", "0\n"),
		PrintedCase("say (bag(1,1,2) (^) bag(1,1,2)).elems", "0\n"),
	]

	@Test("the union, intersection, difference and symmetric difference", arguments: SetOperatorProgramTests.setCases)
	func setAlgebra(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let membershipCases: [PrintedCase] = [
		PrintedCase("say 1 (elem) set(1,2); say 3 (elem) set(1,2); say 1 ∈ set(1,2); say 3 ∉ set(1,2)", "True\nFalse\nTrue\nTrue\n"),
		PrintedCase("say set(1,2) (cont) 1; say set(1,2) ∋ 3; say set(1,2) ∌ 3; say set(1,2) ∌ 1", "True\nFalse\nTrue\nFalse\n"),
		PrintedCase("say \"a\" (elem) <a b>; say \"z\" (elem) <a b>", "True\nFalse\n"),
		PrintedCase("say set(1,2) (<=) set(1,2,3); say set(1,2,3) (<=) set(1,2); say set(1,2) ⊆ set(1,2)", "True\nFalse\nTrue\n"),
		PrintedCase("say set(1,2) (<) set(1,2,3); say set(1,2) (<) set(1,2); say set(1,2) ⊂ set(1,2,3)", "True\nFalse\nTrue\n"),
		PrintedCase(
			"say set(1,2,3) (>=) set(1,2); say set(1,2,3) (>) set(1,2); say set(1,2) (>) set(1,2); say set(1,2,3) ⊇ set(3)",
			"True\nTrue\nFalse\nTrue\n"),
		PrintedCase(
			"say set(1,2,3) ⊃ set(3); say set(1) ⊄ set(1,2); say set(1,2) ⊄ set(1,2); say set(1,2) ⊅ set(1); say set(3) ⊈ set(1,2); say set(3) ⊉ set(1,2)",
			"True\nFalse\nTrue\nFalse\nTrue\nTrue\n"),
		PrintedCase(
			"say set(1,2) (==) set(2,1); say set(1,2) (==) set(1); say set(1,2) ≡ set(2,1); say set(1,2) ≢ set(1)",
			"True\nFalse\nTrue\nTrue\n"),
		PrintedCase("say (1,2,3) (<=) (1,2,3,4); say (1,2,3,4) (>=) (1,2)", "True\nTrue\n"),
		PrintedCase("say <a b> ⊂ <a b c>; say <a b c> ⊃ <a>", "True\nTrue\n"),
		PrintedCase("say (<a b> ⊆ <a b>)", "True\n"),
		PrintedCase(
			"say (bag(1,1) ⊆ bag(1,1,2)); say (bag(1,1,2) ⊆ bag(1,1)); say (bag(1,1) ⊂ bag(1,1)); say (bag(1,1) (==) bag(1,1)); say (bag(1,1) (==) bag(1))",
			"True\nFalse\nFalse\nTrue\nFalse\n"),
		PrintedCase("say (mix(1,1) (<=) mix(1,1,2)); say (mix(1,1) (==) mix(1,1))", "True\nTrue\n"),
		PrintedCase("say (set(1) (<=) bag(1,1)); say (bag(1,1) (>=) set(1))", "True\nTrue\n"),
		// Equality and identity of the containers themselves
		PrintedCase("say set(1,2) eqv set(2,1); say set(1,2) eqv set(1); say bag(1,1) eqv bag(1)", "True\nFalse\nFalse\n"),
		PrintedCase("say set(1) (|) set(2) eqv set(2) (|) set(1)", "True\n"),
	]

	@Test("membership, subset, superset and equality operators", arguments: SetOperatorProgramTests.membershipCases)
	func membership(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let bagCases: [PrintedCase] = [
		// Addition and multiplication keep the counts
		PrintedCase("say (bag(1,1,2) (+) bag(1,3)).pairs.sort", "(1 => 3 2 => 1 3 => 1)\n"),
		PrintedCase("say (bag(1,1,2) ⊎ bag(1,3)).pairs.sort", "(1 => 3 2 => 1 3 => 1)\n"),
		PrintedCase("say (bag(1,1,2) (.) bag(1,2,2)).pairs.sort", "(1 => 2 2 => 2)\n"),
		PrintedCase("say (bag(1,1,2) ⊍ bag(1,2,2)).pairs.sort", "(1 => 2 2 => 2)\n"),
		PrintedCase("say (bag(1,1,2) (.) bag(2,2)).pairs.sort", "(2 => 2)\n"),
		// Union is the larger count, intersection the smaller
		PrintedCase("say (bag(1,1,2) (|) bag(1,2,2)).pairs.sort", "(1 => 2 2 => 2)\n"),
		PrintedCase("say (bag(1,1,2) (&) bag(1,2,2)).pairs.sort", "(1 => 1 2 => 1)\n"),
		PrintedCase("say (bag(1,1,2) (-) bag(1)).pairs.sort", "(1 => 1 2 => 1)\n"),
		PrintedCase("say (bag(1,1,2) (^) bag(1,2,2)).pairs.sort", "(1 => 1 2 => 1)\n"),
		// The same on mixes
		PrintedCase("say (mix(1,1,2) (+) mix(1,3)).pairs.sort", "(1 => 3 2 => 1 3 => 1)\n"),
		PrintedCase("say (mix(1,1,2) (|) mix(1,2,2)).pairs.sort", "(1 => 2 2 => 2)\n"),
		PrintedCase("say (mix(1,1,2) (&) mix(1,2,2)).pairs.sort", "(1 => 1 2 => 1)\n"),
		// Sets added or multiplied become bags
		PrintedCase("say (set(1) (+) set(1)).pairs", "(1 => 2)\n"),
		PrintedCase("say (set(1) (.) set(1)).pairs", "(1 => 1)\n"),
	]

	@Test("bags and mixes keep counts", arguments: SetOperatorProgramTests.bagCases)
	func bags(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let kindCases: [PrintedCase] = [
		PrintedCase(
			"say (set(1) (|) bag(2)).^name; say (set(1) (+) set(1)).^name; say (set(1) (.) set(1)).^name; say (bag(1) (|) mix(2)).^name",
			"Bag\nBag\nBag\nMix\n"),
		PrintedCase(
			"say (set(1) (|) set(2)).^name; say (set(1) (&) set(1)).^name; say (set(1) (-) set(2)).^name; say (bag(1) (-) bag(2)).^name; say (bag(1) (&) bag(1)).^name",
			"Set\nSet\nSet\nBag\nBag\n"),
	]

	@Test("the kind of the result follows the kinds of the operands", arguments: SetOperatorProgramTests.kindCases)
	func kinds(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let assignmentCases: [PrintedCase] = [
		PrintedCase("my $s = set(1); $s ∪= set(2); say $s.keys.sort", "(1 2)\n"),
		PrintedCase("my $s = set(1,2,3); $s (-)= set(2); say $s.keys.sort", "(1 3)\n"),
		PrintedCase("my $s = set(1,2,3); $s (&)= set(2,3,4); say $s.keys.sort", "(2 3)\n"),
		PrintedCase("my $s = set(1,2); $s (^)= set(2,3); say $s.keys.sort", "(1 3)\n"),
		PrintedCase("my $b = bag(1); $b (+)= bag(1,2); say $b.pairs.sort", "(1 => 2 2 => 1)\n"),
	]

	@Test("the assignment forms of the set operators", arguments: SetOperatorProgramTests.assignmentCases)
	func assignments(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let valueCases: [PrintedCase] = [
		PrintedCase("say &infix:<(|)>(set(1), set(2)).keys.sort", "(1 2)\n"),
		PrintedCase("say &infix:<∪>(set(1), set(2)).keys.sort", "(1 2)\n"),
		PrintedCase("say &infix:<(elem)>(1, set(1)); say &infix:<∈>(2, set(1)); say &infix:<∉>(2, set(1))", "True\nFalse\nTrue\n"),
		PrintedCase("say &infix:<<(<=)>>(set(1), set(1,2)); say &infix:<⊆>(set(1,2), set(1))", "True\nFalse\n"),
		PrintedCase("say infix:<(|)>(set(1), set(2)).keys.sort", "(1 2)\n"),
		PrintedCase("say [(|)] set(1), set(2), set(3)", "Set(1 2 3)\n"),
		PrintedCase("say ([(|)] set(1), set(2), set(3)).keys.sort", "(1 2 3)\n"),
		PrintedCase("say ([(&)] set(1,2,3), set(2,3), set(3,4)).keys.sort", "(3)\n"),
		PrintedCase("say ([(+)] bag(1), bag(1), bag(2)).pairs.sort", "(1 => 2 2 => 1)\n"),
	]

	@Test("the set operators as values, by name and in a reduction", arguments: SetOperatorProgramTests.valueCases)
	func asValues(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
