// The sets, bags and mixes with a type of keys (`Bag[Str]`, `Set[Int]`,
// `my %h is Bag[Int]`): the class that is made once, what it is called, what
// it takes and what it refuses.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit.

import RakuKit
import Testing

@Suite("Programs: sets and bags with a type of keys")
struct KeyedQuantHashProgramTests {
	static let nameCases: [PrintedCase] = [
		PrintedCase("say Bag[Str].^name; say Bag[Str] =:= Bag[Str]; say Bag[Str] ~~ Bag; say Bag[Str] === Bag[Int]", "Bag[Str]\nTrue\nTrue\nFalse\n"),
		PrintedCase("say Set[Int].^name; say SetHash[Int].^name; say Mix[Int].^name; say BagHash[Str].^name", "Set[Int]\nSetHash[Int]\nMix[Int]\nBagHash[Str]\n"),
		PrintedCase("say Bag.^parameterize(Str).^name; say Set.^parameterize(Int).new(1).raku", "Bag[Str]\nSet[Int].new(1)\n"),
		PrintedCase("say Array.^parameterize(Int).^name; say Bag.^parameterize(Int).keyof", "Array[Int]\n(Int)\n"),
		PrintedCase("say Array[Int].new(1, 2).raku; say Array[Int] ~~ Array", "Array[Int].new(1, 2)\nTrue\n"),
	]

	@Test("a class with a type of keys is made once and named after the type", arguments: KeyedQuantHashProgramTests.nameCases)
	func names(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let keyTypeCases: [PrintedCase] = [
		PrintedCase("my $b = Bag[Str].new(<a b a>); say $b.keyof; say $b.of; say $b.WHAT; say $b ~~ Bag", "(Str)\n(UInt)\n(Bag[Str])\nTrue\n"),
		// The same with the type in the declaration of the variable.
		PrintedCase("my Bag[Str] $b = Bag[Str].new(<a b a>); say $b.keyof; say $b.of; say $b.WHAT; say $b ~~ Bag", "(Str)\n(UInt)\n(Bag[Str])\nTrue\n"),
		PrintedCase("say Set[Int].new(1, 2).keyof; say Set[Int].new(1).of", "(Int)\n(Bool)\n"),
		PrintedCase("say Bag.keyof; say Bag.new.of; say Set.new.of; say Mix.new.of; say Set.keyof", "(Mu)\n(UInt)\n(Bool)\n(Real)\n(Mu)\n"),
		PrintedCase("say Mix[Int].new(1).of; say MixHash[Int].new(1).of; say BagHash[Str].new(<a>).of", "(Real)\n(Real)\n(UInt)\n"),
		PrintedCase("say Bag[Str].new(<a a>).raku; say Set[Int].new(1).raku; say SetHash[Int].new(1).raku; say Mix[Real].new(1).raku", "Bag[Str].new-from-pairs(\"a\"=>2)\nSet[Int].new(1)\nSetHash[Int].new(1)\nMix[Real].new-from-pairs(1=>1)\n"),
		PrintedCase("say Bag[Int].new(1, 1)<1>; say Bag[Int].new(1, 1).total; say Bag[Int].new(1, 1).keys", "0\n2\n(1)\n"),
	]

	@Test("the type of the keys and the type of the weights are told by the class", arguments: KeyedQuantHashProgramTests.keyTypeCases)
	func keyTypes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let refusalCases: [PrintedCase] = [
		PrintedCase("try Bag[Int].new(<a>); say $!.^name", "X::TypeCheck::Binding\n"),
		PrintedCase("try Set[Int].new(\"a\"); say $!.^name", "X::TypeCheck::Binding\n"),
		PrintedCase("try Set[Int].new(\"a\"); say $!.message", "Type check failed in binding; expected Int but got Str (\"a\")\n"),
		PrintedCase("try { my BagHash[Int] $b .= new; $b<a> = 1 }; say $!.^name", "X::TypeCheck::Binding\n"),
		PrintedCase("my $s = SetHash[Int].new(1); try $s<a> = True; say $!.^name", "X::TypeCheck::Binding\n"),
		PrintedCase("my subset Pos of Int where * > 0; say Bag[Pos].new(1, 1).raku; try Bag[Pos].new(-1); say $!.^name", "Bag[Pos].new-from-pairs(1=>2)\nX::TypeCheck::Binding\n"),
	]

	@Test("a key that is not of the type is refused with a binding error", arguments: KeyedQuantHashProgramTests.refusalCases)
	func refusals(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let useCases: [PrintedCase] = [
		PrintedCase("my SetHash[Int] $s .= new; say 1", "1\n"),
		PrintedCase("my $s = SetHash[Int].new(1); $s{2} = True; say $s.keys.sort", "(1 2)\n"),
		PrintedCase("my BagHash[Int] $b .= new; $b.add(5); say $b.raku", "BagHash[Int].new-from-pairs(5=>1)\n"),
		PrintedCase("my %h is Bag[Int] = 1, 1; say %h.raku", "Bag[Int].new-from-pairs(1=>2)\n"),
		PrintedCase("my %h is Bag[Int] = 1, 2, 2; say %h.keyof", "(Int)\n"),
		PrintedCase("my %h is Set[Int] = 1, 2; say %h.keys.sort", "(1 2)\n"),
		PrintedCase("say Bag[Str].new(<a>) ~~ Bag[Str]; say Bag[Str].new(<a>) ~~ Bag[Int]", "True\nFalse\n"),
		PrintedCase("say Bag[Int].new(1) ~~ Bag[Str]; say Bag[Int].new(1) ~~ Bag", "False\nTrue\n"),
		PrintedCase("my sub f(Bag[Int] $b) { $b.elems }; say f(Bag[Int].new(1, 2)); try f(Bag[Str].new(<a>)); say so $!", "2\nTrue\n"),
	]

	@Test("a bag with a type of keys is used like any other", arguments: KeyedQuantHashProgramTests.useCases)
	func use(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let subclassCases: [PrintedCase] = [
		PrintedCase("class MyBag is Bag[Int] {}; say MyBag.new(1).^name; say MyBag ~~ Bag[Int]; say MyBag ~~ Bag; say MyBag.new(1).keyof", "MyBag\nTrue\nTrue\n(Int)\n"),
		PrintedCase("class MyBag is Bag[Int] {}; say MyBag.new(1, 1).keyof; say MyBag.new(1, 1).raku", "(Int)\nMyBag.new-from-pairs(1=>2)\n"),
	]

	@Test("a class made from the bag with a type of keys keeps the type of keys", arguments: KeyedQuantHashProgramTests.subclassCases)
	func subclasses(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("the same class comes back every time, also after many other types were made")
	func sameClass() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("""
			my $first = Bag[Str];
			for 1..50 { my $t = Bag[Int]; my $u = Set[Str]; my $v = Array[Int] }
			$first.WHICH eq Bag[Str].WHICH && Bag[Int] =:= Bag[Int] && !(Bag[Str] =:= Bag[Int])
			""")
		#expect(value.bool == true)
	}
}
