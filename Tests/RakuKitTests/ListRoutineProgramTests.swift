// Routines of the library for lists and text forms: `cross` and `zip` as
// routines (with and without `:with`), `cache`, `substr` called as a routine
// and on junctions, `.batch`, the text form of a `Map`, and the text of a
// code object.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: cross and zip as routines")
struct CrossZipRoutineProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say cross((1,2),(3,4)); say cross((1,2),(3,4), :with(&infix:<+>))", "((1 3) (1 4) (2 3) (2 4))\n(4 5 5 6)\n"),
		PrintedCase("say zip((1,2),(3,4)); say zip((1,2),(3,4),(5,6)); say zip((1,2),(3,4), :with(&infix:<+>))", "((1 3) (2 4))\n((1 3 5) (2 4 6))\n(4 6)\n"),
		// Three lists with a subtraction: it is taken from the left.
		PrintedCase("say zip((1,2,3),(10,20,30),(100,200,300), :with(&infix:<->))", "(-109 -218 -327)\n"),
		PrintedCase("say zip((10,20),(1,2),(3,4), :with(&infix:<->))", "(6 14)\n"),
		// A power is taken from the right.
		PrintedCase("say cross((2,),(3,),(2,), :with(&infix:<**>)); say zip((2,),(3,),(2,), :with(&infix:<**>))", "(512)\n(512)\n"),
		PrintedCase("say cross((1,2),(3,4),(5,6), :with(&infix:<+>))", "(9 10 10 11 10 11 11 12)\n"),
		PrintedCase("say zip((1,2,3),(4,5), :with(&infix:<~>)); say cross((1,2),(3,), :with(&infix:<~>))", "(14 25)\n(13 23)\n"),
		PrintedCase("say cross(<a b>, <c d>, :with(&infix:<,>))", "((a c) (a d) (b c) (b d))\n"),
		PrintedCase("say cross(); say zip(); say zip(1, 2); say cross(1, 2)", "()\n()\n((1 2))\n((1 2))\n"),
	]

	@Test("the routines are the operators X and Z, and :with gives the operator for the pairs", arguments: CrossZipRoutineProgramTests.cases)
	func routines(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: cache")
struct CacheRoutineProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say 5.cache; say Int.cache.raku; say (1..3).cache; say {a => 1}.cache.raku", "(5)\n(Int,)\n(1 2 3)\n(:a(1),)\n"),
		PrintedCase("say cache(1,2).raku; say cache(5).raku; say cache((1,2).Seq).raku; say cache().raku; say cache(1, (2, 3)).raku", "[1, 2]\n[5]\n(1, 2)\n[]\n[1, (2, 3)]\n"),
	]

	@Test("cache makes a list that keeps its values", arguments: CacheRoutineProgramTests.cases)
	func cache(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: substr as a routine")
struct SubstrRoutineProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say substr("abcd", 1, 2); say substr("abcd"); say substr(12345, 1, 2).raku; say substr("abcd", *-2)"#, "bc\nabcd\n\"23\"\ncd\n"),
		// A junction among the arguments gives a junction of the pieces, the first argument outermost.
		PrintedCase(#"say substr(any("abcd","efgh"), 1, 2); say substr("abcd", 1|2, 2); say substr("abcd", 1, 1|2)"#, "any(bc, fg)\nany(bc, cd)\nany(b, bc)\n"),
	]

	@Test("the routine calls the method of the first argument, once for each state of a junction", arguments: SubstrRoutineProgramTests.cases)
	func substr(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: batch")
struct BatchMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"say (1..10).batch(3); say (1..10).batch(:elems(4)); say (1..10).batch(3).^name; say ().batch(2)",
			"((1 2 3) (4 5 6) (7 8 9) (10))\n((1 2 3 4) (5 6 7 8) (9 10))\nSeq\n()\n"),
		PrintedCase("say 5.batch(2); say \"ab\".batch(2); say (1..3).batch(True)", "((5))\n((ab))\n((1) (2) (3))\n"),
		PrintedCase("say (1..10).batch(2**70)", "((1 2 3 4 5 6 7 8 9 10))\n"),
		PrintedCase(
			"try (1..3).batch(0); say $!.^name; say $!.message",
			"X::OutOfRange\nBatching sublist length is out of range. Is: 0, should be in 1..^Inf\n"),
		PrintedCase("try (1..3).batch(2.5); say $!.^name", "X::Multi::NoMatch\n"),
	]

	@Test("batch cuts a list into lists of the given length", arguments: BatchMethodProgramTests.cases)
	func batch(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the text of a Map and of a code object")
struct MapAndCodeTextProgramTests {
	static let mapCases: [PrintedCase] = [
		PrintedCase("say Map.new((a => 1)).raku; say Map.new.raku; say Map.new((a => Map.new((b => 1)))).raku", "Map.new((:a(1)))\nMap.new\nMap.new((:a(Map.new((:b(1))))))\n"),
		PrintedCase("say Map.new((a => [1, 2])).raku; say Map.new((a => 1)).gist", "Map.new((:a([1, 2])))\nMap.new((a => 1))\n"),
	]

	@Test("a Map is written as a Map, not as a hash", arguments: MapAndCodeTextProgramTests.mapCases)
	func maps(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let codeCases: [PrintedCase] = [
		PrintedCase("say (sub { }).gist; say (sub foo { }).gist; say &say.gist; say [sub { }].gist; say &infix:<+>.gist", "sub { }\n&foo\n&say\n[sub { }]\n&infix:<+>\n"),
		PrintedCase("multi sub mm($x) { }; say &mm.gist", "&mm\n"),
		PrintedCase("say regex { a }.gist", "regex { a }\n"),
	]

	@Test("a routine tells its name, an anonymous one says it is a sub", arguments: MapAndCodeTextProgramTests.codeCases)
	func code(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
