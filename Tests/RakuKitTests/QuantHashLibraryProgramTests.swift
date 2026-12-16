// The sets, bags and mixes of the library, second round: the value of
// `default`, `grab`, `antipairs`, a class of the program that does `Baggy`,
// the weights that are not real, the iterators, the empty ones that are one
// object, the way a result is spelled by `raku`, and the operators that
// change the weights of a `BagHash`.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit. Where a program has a result that depends on the order
// of a hash, it is sorted.

import RakuKit
import Testing

@Suite("Programs: sets, bags and mixes of the library")
struct QuantHashLibraryProgramTests {
	static let defaultCases: [PrintedCase] = [
		PrintedCase("my SetHash $s; $s<a> = 1; $s<b> = 1; say $s.keys.sort; say $s.default; say Bag.new(<a>).default; say set(<a>).default; say Mix.new.default", "(a b)\nFalse\n0\nFalse\n0\n"),
	]

	@Test("a set has False as its default and a bag or a mix has 0", arguments: QuantHashLibraryProgramTests.defaultCases)
	func defaults(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let grabCases: [PrintedCase] = [
		PrintedCase("my $b = BagHash.new(<a b b c c c>); say $b.antipairs.sort(*.value).map(*.raku); say $b.grab.WHAT; say $b.total", "(1 => \"a\" 2 => \"b\" 3 => \"c\")\n(Str)\n5\n"),
		PrintedCase("my $b = BagHash.new(<a>); say $b.grab; say $b.elems; say $b.grab.raku", "a\n0\nNil\n"),
		PrintedCase("my $b = bag(<a b b>); say $b.antipairs.sort(*.key).map(*.raku); say $b.Setty.WHAT; say $b.Setty.elems", "(1 => \"a\" 2 => \"b\")\n(Set)\n2\n"),
		PrintedCase("say set(<a>).total; say <a b>.Set.pairs.sort.map(*.raku); say <a>.Set.antipairs[0].key; say <a>.Set.antipairs[0].value", "1\n(:a :b)\nTrue\na\n"),
	]

	@Test("grab takes an element out and returns it, and antipairs turns the pairs around", arguments: QuantHashLibraryProgramTests.grabCases)
	func grabbing(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let changeCases: [PrintedCase] = [
		PrintedCase("my $b = BagHash.new; $b.add(<a b>); $b.add(\"a\"); say $b.sort; say $b.add(\"c\").WHAT", "(a => 2 b => 1)\nNil\n"),
		PrintedCase("my $b = BagHash.new(<a a b>); $b.remove(\"a\"); $b.remove(\"b\"); $b.remove(\"b\"); $b.remove(\"z\"); say $b.sort", "(a => 1)\n"),
		PrintedCase("my $s = SetHash.new; $s.set(<a b>); $s.set(\"c\"); $s.unset(\"a\"); $s.unset(\"z\"); say $s.keys.sort", "(b c)\n"),
		PrintedCase("try { my BagHash[Int] $b .= new; $b.add(\"x\") }; say $!.^name", "X::TypeCheck::Binding\n"),
	]

	@Test("add and remove change a BagHash by one, set and unset change a SetHash; a list gives its elements", arguments: QuantHashLibraryProgramTests.changeCases)
	func changes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let objectHashCases: [PrintedCase] = [
		PrintedCase("my Bool %h{Mu}; say %h.keyof; say %h.WHAT; say %h.of", "(Mu)\n(Hash[Bool,Mu])\n(Bool)\n"),
		PrintedCase("my %h{Mu}; say %h.keyof", "(Mu)\n"),
		PrintedCase("say Hash[Int,Any].new.of; say Hash[Int,Any].new.keyof", "(Int)\n(Any)\n"),
	]

	@Test("a hash with keys of a type keeps the type of the keys and of the values", arguments: QuantHashLibraryProgramTests.objectHashCases)
	func objectHashes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let emptyCases: [PrintedCase] = [
		PrintedCase("say set().pick.raku; say set().roll(5).raku; say set().roll.raku", "Nil\n().Seq\nNil\n"),
		PrintedCase("say ().Bag =:= bag(); say ().Set =:= set(); say bag().raku; say set().raku; say mix().raku", "True\nTrue\nbag()\nset()\nmix()\n"),
		PrintedCase("say <a>.Bag.raku; say <a>.Set.raku; say Bag.new.raku; say <a>.BagHash.raku; say ().BagHash.raku", "(\"a\"=>1).Bag\nSet.new(\"a\")\nbag()\n(\"a\"=>1).BagHash\n().BagHash\n"),
		// The hash of a set holds booleans, of a bag counts, of a mix reals; the plain Hash holds anything.
		PrintedCase("say Set.new(<a b>).hash.of; say Set.new(<a>).hash.keyof; say Bag.new(<a>).hash.of; say Bag.new(<a>).Hash.of; say Mix.new.hash.of", "(Bool)\n(Mu)\n(UInt)\n(Any)\n(Real)\n"),
	]

	@Test("the empty ones are one object each, and the forms are spelled as the language spells them", arguments: QuantHashLibraryProgramTests.emptyCases)
	func empties(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("a bag with a very large weight is not unrolled by pick")
	func largeWeights() throws {
		try expectStageOutput(PrintedCase("say {a => 10**11, b => 1}.Bag.pick(100).elems", "100\n"))
	}

	static let userClassCases: [PrintedCase] = [
		PrintedCase("my class Foo does Baggy {}; say Foo.new(<a a b>).invert.sort(*.key); say Foo.new(<a a b>).WHAT; say Foo.new(<a>).elems", "(1 => b 2 => a)\n(Foo)\n1\n"),
		PrintedCase("class MyBag is Bag {}; say MyBag.new(<a a>).WHAT; say MyBag.new(<a a>)<a>", "(MyBag)\n2\n"),
	]

	@Test("a class of the program that does Baggy or inherits from a bag works as a bag", arguments: QuantHashLibraryProgramTests.userClassCases)
	func userClasses(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let weightCases: [PrintedCase] = [
		PrintedCase("say (:a(-10)).Mix (|) (:d(10)).Mix", "Mix(a(-10) d(10))\n"),
	]

	@Test("a negative weight of a mix is kept by the union", arguments: QuantHashLibraryProgramTests.weightCases)
	func weights(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let iteratorCases: [PrintedCase] = [
		PrintedCase("say <a b c>.Bag.iterator.pull-one.WHAT; say <a b>.Set.iterator.push-all(my @x); say @x.elems", "(Pair)\nIterationEnd\n2\n"),
		PrintedCase("say <a b>.Set.iterator.pull-one.raku; say <a b>.Mix.iterator.pull-one.defined", ":a\nTrue\n"),
	]

	@Test("the iterator of a set, a bag and a mix gives their pairs", arguments: QuantHashLibraryProgramTests.iteratorCases)
	func iterators(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let hyperCases: [PrintedCase] = [
		PrintedCase("my $bh = BagHash.new(<a a b>); $bh»--; say $bh.sort", "(a => 1)\n"),
		PrintedCase("my $bag = bag <a b>; $bag».&{ 3 }; say $bag.sort", "(a => 1 b => 1)\n"),
		PrintedCase("say <a>.BagHash.&{ $_ }.WHAT", "(BagHash)\n"),
	]

	@Test("a hyper operator changes the weights of a BagHash and leaves a Bag as it is", arguments: QuantHashLibraryProgramTests.hyperCases)
	func hypers(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
