// Routines and forms of the library that the types of the language need:
// `rotate`, `pick`, `roll`, `pair`, `kv`, `pairs`, `is-prime`, the lookup of
// a type by its name (`::("Int")`), `Nil.new`, `Stash.new`, `ObjAt.new`,
// `HyperWhatever.new`, `Stringy`, `Array.of`, and the `raku` form of pairs,
// lists and arrays inside containers.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of `library.txt` in `t/agents/test-writer/e22/`,
// run one process per line with a time limit in both front-ends.

import RakuKit
import Testing

@Suite("Programs: routines of the library")
struct LibraryRoutineProgramTests {
	static let rotateCases: [PrintedCase] = [
		PrintedCase(
			"say rotate([1, 2, 3], 1).raku; say rotate([1, 2, 3], -1).raku; say rotate((1, 2, 3), 4).raku; say rotate([], 2).raku",
			"(2, 3, 1).Seq\n(3, 1, 2).Seq\n(2, 3, 1).Seq\n().Seq\n"),
		PrintedCase(
			"say [1, 2, 3].rotate(1).raku; say <a b c d>.rotate(-1).raku; say (1, 2, 3).rotate(0).raku",
			#"(2, 3, 1).Seq\#n("d", "a", "b", "c").Seq\#n(1, 2, 3).Seq\#n"#),
	]

	@Test("rotate gives a sequence turned by the number of places", arguments: LibraryRoutineProgramTests.rotateCases)
	func rotate(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	/// `pick` and `roll` give random values; the programs sort them or give
	/// one value to choose from, so the output is the same on every run.
	static let randomCases: [PrintedCase] = [
		PrintedCase(
			"say pick(1, <a>).raku; say pick(3, 1..3).sort.raku; say pick(10, 1..3).sort.raku; say pick(*, 1..4).sort.raku",
			#"("a",).Seq\#n(1, 2, 3).Seq\#n(1, 2, 3).Seq\#n(1, 2, 3, 4).Seq\#n"#),
		PrintedCase(
			"say roll(2, <a>).raku; say roll(4, <z>).raku; say roll(3, 1..2).elems; say roll(*, <q>)[^3].raku",
			#"("a", "a").Seq\#n("z", "z", "z", "z").Seq\#n3\#n("q", "q", "q")\#n"#),
		PrintedCase(
			"say 1.roll(3).raku; say <x>.roll(2).raku; say (1..3).pick(*).sort.raku",
			#"(1, 1, 1).Seq\#n("x", "x").Seq\#n(1, 2, 3).Seq\#n"#),
	]

	@Test("pick and roll give the number of values asked for, or all of them", arguments: LibraryRoutineProgramTests.randomCases)
	func random(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let pairCases: [PrintedCase] = [
		PrintedCase(
			"say pair(1, 2).raku; say pair(\"a\", \"b\").raku; say kv({a => 1}).raku; say pairs(<a b>).raku",
			#"1 => 2\#n:a("b")\#n("a", 1).Seq\#n(0 => "a", 1 => "b").Seq\#n"#),
		PrintedCase(
			"say kv([5, 6]).raku; say pairs({a => 1}).raku; say pairs((7, 8)).raku",
			"(0, 5, 1, 6).Seq\n(:a(1),).Seq\n(0 => 7, 1 => 8).Seq\n"),
	]

	@Test("pair, kv and pairs as routines do what the methods do", arguments: LibraryRoutineProgramTests.pairCases)
	func pairs(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let primeCases: [PrintedCase] = [
		PrintedCase(
			"say 7.is-prime; say 8.is-prime; say 1.is-prime; say 0.is-prime; say 97.is-prime; say 561.is-prime; say is-prime(13); say 2.is-prime; say (-3).is-prime",
			"True\nFalse\nFalse\nFalse\nTrue\nFalse\nTrue\nTrue\nFalse\n"),
		// The numbers at the edge of what fits in 64 bits.
		PrintedCase(
			"say (2**61 - 1).is-prime; say (2**62).is-prime; say 9223372036854775783.is-prime; say 9223372036854775807.is-prime",
			"True\nFalse\nTrue\nFalse\n"),
	]

	@Test("is-prime tells primes from other numbers, up to the size of 64 bits", arguments: LibraryRoutineProgramTests.primeCases)
	func primes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the lookup of a type by its name")
struct TypeLookupProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"say ::(\"Int\").^name; say ::(\"Str\").^name; say ::('Num').^name; say ::(\"X::AdHoc\").^name; say ::(\"Int\") === Int",
			"Int\nStr\nNum\nX::AdHoc\nTrue\n"),
		PrintedCase(
			"my $n = \"Int\"; say ::($n).^name; say ::($n) ~~ Int; say ::(\"Int\").new.raku",
			"Int\nTrue\n0\n"),
		PrintedCase(
			"try ::(\"Nope\"); say $!.^name; say $!.message; say $!.symbol",
			"X::NoSuchSymbol\nNo such symbol 'Nope'\nNope\n"),
		PrintedCase(
			"try { ::(\"Nope\").new }; say $!.^name; say $!.symbol",
			"X::NoSuchSymbol\nNope\n"),
		PrintedCase(
			"try ::(\"Nope::Deeper\"); say $!.^name; say $!.symbol",
			"X::NoSuchSymbol\nNope::Deeper\n"),
	]

	@Test("a name given as text gives the type, and an unknown name is X::NoSuchSymbol", arguments: TypeLookupProgramTests.cases)
	func lookup(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: constructors of the types without a value")
struct TypeConstructorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say Nil.new.raku; say Nil.new.^name; say Nil.new === Nil", "Nil\nNil\nTrue\n"),
		PrintedCase(
			"say Stash.new.^name; say Stash.new.elems; say Stash.new.defined; say ObjAt.new(\"x\").raku; say ObjAt.new(\"x\") === ObjAt.new(\"x\")",
			#"Stash\#n0\#nTrue\#nObjAt.new("x")\#nTrue\#n"#),
		PrintedCase(
			"try HyperWhatever.new; say $!.^name; say $!.message; say $!.class.^name",
			"X::Cannot::New\nCannot make a HyperWhatever object using .new\nHyperWhatever\n"),
		PrintedCase(
			"try { my $x = HyperWhatever.new }; say $!.^name; say $!.class === HyperWhatever",
			"X::Cannot::New\nTrue\n"),
		PrintedCase(
			"say 5.Stringy.raku; say \"a\".Stringy.raku; say (1, 2).Stringy.raku",
			#""5"\#n"a"\#n"1 2"\#n"#),
		PrintedCase("say Array.of.^name; say List.of.^name", "Mu\nMu\n"),
	]

	@Test("the constructors of Nil, Stash, ObjAt and HyperWhatever, and Stringy", arguments: TypeConstructorProgramTests.cases)
	func constructors(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the raku form of pairs, lists and arrays")
struct RakuFormOfValuesProgramTests {
	static let cases: [PrintedCase] = [
		// A list in a container is marked with a dollar sign, an array is not.
		PrintedCase(
			"say (1, $(2, 3)).raku; say [1, (2, 3)].raku; say [1, $(2, 3)].raku; say (1 => 2).raku; say ((1 => 2) => 3).raku",
			"(1, $(2, 3))\n[1, (2, 3)]\n[1, (2, 3)]\n1 => 2\n(1 => 2) => 3\n"),
		PrintedCase(
			"say :a($(1, 2)).raku; say (a => [1, 2]).raku; say (Mu) => 1; say ((Mu) => 1).raku",
			":a($(1, 2))\n:a([1, 2])\n(Mu) => 1\n(Mu) => 1\n"),
		PrintedCase(
			"say Pair.new(Mu, 1).raku; say (Int) => 2; say Pair.new(\"k\", Mu).raku",
			"(Mu) => 1\n(Int) => 2\n:k(Mu)\n"),
		PrintedCase(
			"my Int @a = 1, 2; say @a.raku; say Array[Int].new(1, 2).raku; say Array[Int].new.raku",
			"Array[Int].new(1, 2)\nArray[Int].new(1, 2)\nArray[Int].new()\n"),
		PrintedCase("my @e; say @e.raku; say [].raku; say (my Str @s).raku", "[]\n[]\nArray[Str].new()\n"),
		PrintedCase(
			"my @a = 1, 2; say (1, @a).raku; say (1, $@a).raku; say [@a, 3].raku; say [$@a, 3].raku",
			"(1, [1, 2])\n(1, $[1, 2])\n[[1, 2], 3]\n[[1, 2], 3]\n"),
		PrintedCase(
			"my $l = (1, 2); say [$l, 3].raku; say ($l, 3).raku; say $l.raku",
			"[(1, 2), 3]\n($(1, 2), 3)\n$(1, 2)\n"),
		PrintedCase(
			"say (1, (2, 3)).raku; say ((1, 2), 3).raku; say (1, ).raku; say ().raku",
			"(1, (2, 3))\n((1, 2), 3)\n(1,)\n()\n"),
		PrintedCase(
			"say (\"a\" => 1, \"b\" => 2).raku; say %(a => 1).raku; say {a => 1}.raku; say {a => [1, 2]}.raku",
			"(:a(1), :b(2))\n{:a(1)}\n{:a(1)}\n{:a($[1, 2])}\n"),
		PrintedCase(
			"say (1..3).raku; say (1^..3).raku; say (^3).raku; say (1..*).raku; say \"a\"..\"c\"",
			#"1..3\#n1^..3\#n^3\#n1..Inf\#n"a".."c"\#n"#),
		PrintedCase(
			"say 1.5.raku; say (1/3).raku; say 1e0.raku; say NaN.raku; say Inf.raku; say <1/3>.raku",
			"1.5\n<1/3>\n1e0\nNaN\nInf\n<1/3>\n"),
		PrintedCase(
			"say <a b>.raku; say (<a b>, <c>).raku; say (\"a\", \"b\").Seq.raku; say (1, 2).Seq.raku",
			#"("a", "b")\#n(("a", "b"), "c")\#n("a", "b").Seq\#n(1, 2).Seq\#n"#),
	]

	@Test("raku writes a list in a container with a dollar sign and a pair of objects with parentheses", arguments: RakuFormOfValuesProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
