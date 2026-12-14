// Coercion by the name of a type (`Int("3")`, `Bag(<a b>)`, a class with its
// own `COERCE`), hashes that are given a type of values or of keys or a
// quantity class, and the roles `Positional` and `Associative` that a range, a
// pair and the quantity classes fill.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: a type name called as a coercion")
struct TypeCoercionProgramTests {
	static let builtinCases: [PrintedCase] = [
		PrintedCase(#"say Int("3"); say Str(5).raku; say Bag("a"); say Set(1,2); say Int(3, 4)"#, "3\n\"5\"\nBag(a)\nSet(1 2)\n2\n"),
		PrintedCase(#"say Bag(<a b>, "c"); say Set(<a b>).^name; say Rat("1.5"); say Num("2")"#, "Bag(a b c)\nSet\n1.5\n2\n"),
		// What cannot be made is a failure, not an exception, until it is used.
		PrintedCase(#"say Int("abc").^name; say Int("12").^name"#, "Failure\nInt\n"),
	]

	@Test("a type name with arguments calls the method of that name", arguments: TypeCoercionProgramTests.builtinCases)
	func builtin(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let classCases: [PrintedCase] = [
		PrintedCase("class Foo { has $.v; method COERCE($x) { Foo.new(v => $x) } }; say Foo(3).v; say Foo(3).^name", "3\nFoo\n"),
		PrintedCase("class Foo { has $.v; method COERCE($x) { Foo.new(v => $x * 2) } }; say Foo(4).v", "8\n"),
		PrintedCase("class Foo { has $.v; method COERCE($x) { Foo.new(v => $x) } }; my $f = Foo.new(v => 1); say Foo($f) === $f", "True\n"),
		PrintedCase("class Foo { }; class Bar { method Foo { Foo.new } }; say Foo(Bar.new).^name", "Foo\n"),
		PrintedCase(
			"class Foo { }; try Foo(3); say $!.^name; say $!.message",
			"X::Coerce::Impossible\nImpossible coercion from 'Int' into 'Foo': no acceptable coercion method found\n"),
		PrintedCase(
			"class Foo { }; class Bar { method Foo { 5 } }; try Foo(Bar.new); say $!.^name; say $!.message",
			"X::Coerce::Impossible\nImpossible coercion from 'Bar' into 'Foo': method Foo returned an instance of Int\n"),
	]

	@Test("a class is coerced by its COERCE or by a method named like it, and by nothing else", arguments: TypeCoercionProgramTests.classCases)
	func classes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: hashes with a type")
struct TypedHashProgramTests {
	static let quantityCases: [PrintedCase] = [
		PrintedCase("my %h is SetHash = <a b c>; say %h.^name; say %h.keys.sort; say %h<b>", "SetHash\n(a b c)\nTrue\n"),
		// A weight of zero is no member.
		PrintedCase("my %h is SetHash = <a b> Z=> (1, 0); say %h.keys.sort", "(a)\n"),
		PrintedCase("my %h is SetHash; %h = <p q>; say %h.keys.sort; %h<r> = True; say %h.keys.sort", "(p q)\n(p q r)\n"),
		PrintedCase("my %h is BagHash = <a a b>; say %h<a>; say %h.^name", "2\nBagHash\n"),
		PrintedCase("my %a is SetHash = <a b>; say %a.WHAT.new.^name", "SetHash\n"),
		PrintedCase("my %a is SetHash = <a b>; my %b is SetHash = <b c>; say (%a >>+<< %b).^name", "SetHash\n"),
	]

	@Test("a hash that is a quantity class is made by its own STORE", arguments: TypedHashProgramTests.quantityCases)
	func quantities(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let typeCases: [PrintedCase] = [
		PrintedCase("my Cool %h; say %h.of", "(Cool)\n"),
		PrintedCase("my %h{Int}; say %h.of; say %h.keyof", "(Any)\n(Int)\n"),
		PrintedCase("my %a{Any} = 1 => 2; say %a.keys[0].^name; my %b = 1 => 2; say %b.keys[0].^name", "Int\nStr\n"),
	]

	@Test("a hash says the type of its values and of its keys", arguments: TypedHashProgramTests.typeCases)
	func types(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// The type of the keys of one hash must not reach another hash declared later or elsewhere.
	static let separationCases: [PrintedCase] = [
		PrintedCase("{ my %h{Int}; %h{5} = 1; say %h.keys[0].^name }; { my %h; %h<k> = 1; say %h.keys[0].^name }", "Int\nStr\n"),
		PrintedCase(
			"sub p { my %h; %h{1} = 1; %h.keys[0].^name }; { my %o{Int}; %o{7} = 1; say %o.keys[0].^name }; say p()",
			"Int\nStr\n"),
		PrintedCase(
			"sub p { my %h{Int}; %h{1} = 1; %h.keys[0].^name }; sub q { my %h; %h{1} = 1; %h.keys[0].^name }; say p(); say q(); say p()",
			"Int\nStr\nInt\n"),
	]

	@Test("a hash with a type of keys does not give it to the hashes declared after it", arguments: TypedHashProgramTests.separationCases)
	func separation(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the roles of a range, a pair and the quantity classes")
struct BuiltinRoleProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1..3) ~~ Positional; say (a => 1) ~~ Associative; say (1..3) ~~ Associative; say (a => 1) ~~ Positional", "True\nTrue\nFalse\nFalse\n"),
		PrintedCase("sub f(@a) { @a.elems }; say f(1..3); say f((1, 2).Seq)", "3\n2\n"),
		PrintedCase("sub g(%h) { %h.keys }; say g((a => 1))", "(a)\n"),
		PrintedCase("sub g(%h) { %h.elems }; say g(set(<a b>)); say g(bag(<a a b>))", "2\n2\n"),
		PrintedCase("say set(<a b>) ~~ Associative; say set(<a b>) ~~ Positional", "True\nFalse\n"),
		PrintedCase("say Set ~~ QuantHash; say Mix ~~ Associative; say SetHash ~~ Associative", "True\nTrue\nTrue\n"),
		PrintedCase("my Positional $x = 1..3; say $x", "1..3\n"),
		PrintedCase("my Associative $x = a => 1; say $x", "a => 1\n"),
		PrintedCase("sub f(Positional $x) { 1 }; say f(1..3)", "1\n"),
	]

	@Test("a range is Positional, a pair and a quantity class are Associative", arguments: BuiltinRoleProgramTests.cases)
	func roles(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
