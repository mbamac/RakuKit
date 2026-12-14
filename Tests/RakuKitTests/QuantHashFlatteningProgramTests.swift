// How sets, bags and mixes treat a list inside a list: the coercions and the
// routines `set`, `bag` and `mix` flatten what is not in a container, `.new`
// and assignment to a `SetHash` do not, and `(+)` flattens only some of its
// operands. Also `antipairs` and `invert` of a `Pair`.
//
// Expected values come from running the language, not from the code under
// test; the programs and the script that runs them in both front-ends of the
// reference are in `t/agents/test-writer/e21e/` (`cases.txt`, `run.pl`).
// Keys are sorted (by their text when they are of different kinds) because
// the order of a set is not defined.

import RakuKit
import Testing

@Suite("Programs: coercion of a list to a set, bag or mix")
struct QuantHashCoercionFlatteningProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"say Bag(<a b>, "c").sort; say Set((1, (2, 3)), 4).keys.sort; say Mix(<a b>, "c").keys.sort"#,
			"(a => 1 b => 1 c => 1)\n(1 2 3 4)\n(a b c)\n"),
		PrintedCase(
			#"say (<a b>, "c").Bag.keys.sort; say (<a b>, "c").Set.keys.sort; say ((1, 2), (3, 4)).Seq.Set.keys.sort"#,
			"(a b c)\n(a b c)\n(1 2 3 4)\n"),
		// An array or an item container inside the list stays one element.
		PrintedCase(
			"say [[1, 2], 3].Set.keys.map(*.gist).sort; say (1, $(2, 3)).Set.keys.map(*.gist).sort",
			"(3 [1 2])\n((2 3) 1)\n"),
		PrintedCase(
			#"say ((a => 2), "c", ("b" => 3, "d")).Bag.pairs.map(*.gist).sort"#,
			"(a => 2 b => 3 c => 1 d => 1)\n"),
	]

	@Test("a coercion flattens the lists that are not in a container", arguments: QuantHashCoercionFlatteningProgramTests.cases)
	func coercion(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: set, bag and mix as routines and as constructors")
struct QuantHashConstructorFlatteningProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"say set(1, (2, 3)).keys.sort; say bag(1, (2, 3)).keys.sort; say mix(1, (2, 3)).keys.sort; say set($(1, 2), 3).keys.map(*.gist).sort",
			"(1 2 3)\n(1 2 3)\n(1 2 3)\n((1 2) 3)\n"),
		PrintedCase(
			"say Set.new(1, (2, 3)).keys.map(*.gist).sort; say Set.new((1, 2)).keys.sort; say Set.new([1, 2]).keys.sort; say Set.new(1..3, 4).keys.map(*.gist).sort",
			"((2 3) 1)\n(1 2)\n(1 2)\n(1..3 4)\n"),
		PrintedCase("say Bag.new(1, (2, 3)).keys.map(*.gist).sort; say Mix.new((1, 2)).keys.sort", "((2 3) 1)\n(1 2)\n"),
		PrintedCase("my %h is SetHash = 1, (2, 3); say %h.keys.map(*.gist).sort", "((2 3) 1)\n"),
	]

	@Test("the routines flatten their arguments, the constructors do not", arguments: QuantHashConstructorFlatteningProgramTests.cases)
	func constructors(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: set operators with a list in a list")
struct QuantHashOperatorFlatteningProgramTests {
	static let cases: [PrintedCase] = [
		// Two lists are added as they are; with a bag the list is flattened.
		PrintedCase(
			"say ((1, (2, 3)) (+) (4,)).pairs.map(*.gist).sort; say ((1, (2, 3)) (+) bag(4)).keys.sort",
			"((2 3) => 1 1 => 1 4 => 1)\n(1 2 3 4)\n"),
		PrintedCase("say ((1, (2, 3)) (|) (4,)).keys.sort; say so (1, (2, 3)) (<=) (1, 2, 3)", "(1 2 3 4)\nTrue\n"),
		PrintedCase("say 2 (elem) (1, (2, 3)); say 4 (elem) (1, 4)", "False\nTrue\n"),
	]

	@Test("the operators differ in whether they flatten a list operand", arguments: QuantHashOperatorFlatteningProgramTests.cases)
	func operators(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: antipairs and invert of a Pair")
struct PairInvertProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"say (a => 1).antipairs; say (a => 1).invert; say (a => 1).antipairs.^name; say (a => (1, (2, 3))).invert",
			"(1 => a)\n(1 => a)\nSeq\n(1 => a (2 3) => a)\n"),
		PrintedCase("say (a => %(x => 1)).invert.elems; say Pair.invert", "1\n()\n"),
	]

	@Test("a pair swaps its key and value, a list value gives a pair for each element", arguments: PairInvertProgramTests.cases)
	func invert(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
