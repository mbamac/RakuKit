// `keys`, `kv`, `pairs`, `antipairs` and `invert` of lists, ranges and
// sequences (lazy over a source that is lazy), the hyper method on a list of
// pairs, `X` and `Z` in sink context and over sources without an end, the
// feed operator with lists inside lists, and `WHICH` of sets, bags and mixes.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of `prelude.txt` in `t/agents/test-writer/e22/`,
// run one process per line with a time limit in both front-ends.

import RakuKit
import Testing

@Suite("Programs: keys, kv, pairs and antipairs")
struct KeyedViewProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my @a = <a b c>; say @a.keys.raku; say @a.kv.raku; say @a.pairs.raku; say @a.antipairs.raku",
			#"(0, 1, 2).Seq\#n(0, "a", 1, "b", 2, "c").Seq\#n(0 => "a", 1 => "b", 2 => "c").Seq\#n(:a(0), :b(1), :c(2)).Seq\#n"#),
		PrintedCase(
			"say (4, 5).keys.raku; say (4, 5).kv.raku; say (4, 5).pairs.raku; say (4, 5).antipairs.raku",
			"(0, 1).Seq\n(0, 4, 1, 5).Seq\n(0 => 4, 1 => 5).Seq\n(4 => 0, 5 => 1).Seq\n"),
		PrintedCase(
			"say (1..3).keys.raku; say (1..3).kv.raku; say (1..3).pairs.raku; say (1..3).antipairs.raku",
			"(0, 1, 2).Seq\n(0, 1, 1, 2, 2, 3).Seq\n(0 => 1, 1 => 2, 2 => 3).Seq\n(1 => 0, 2 => 1, 3 => 2).Seq\n"),
		PrintedCase(
			"say (1..3).Seq.pairs.raku; say (1..3).Seq.kv.raku",
			"(0 => 1, 1 => 2, 2 => 3).Seq\n(0, 1, 1, 2, 2, 3).Seq\n"),
		PrintedCase(
			"say <a b>.keys.^name; say <a b>.kv.^name; say <a b>.pairs.^name; say <a b>.antipairs.^name",
			"Seq\nSeq\nSeq\nSeq\n"),
		// A single value is a list of one; a type object has nothing.
		PrintedCase(
			"say \"ab\".kv.raku; say 5.pairs.raku; say 5.keys.raku; say Int.kv.raku; say Int.pairs.raku; say Any.keys.raku",
			#"(0, "ab").Seq\#n(0 => 5,).Seq\#n(0,).Seq\#n()\#n()\#n()\#n"#),
		PrintedCase("say ().keys.raku; say ().kv.raku; say ().pairs.raku", "().Seq\n().Seq\n().Seq\n"),
		// Over a source without an end the view is lazy.
		PrintedCase(
			"say (1..*).kv.is-lazy; say (1..*).pairs[^2].raku; say (1..*).keys[^3].raku; say (1..*).antipairs[^2].raku",
			"True\n(0 => 1, 1 => 2)\n(0, 1, 2)\n(1 => 0, 2 => 1)\n"),
		PrintedCase(
			"my $n = 0; my @s = gather { for 1..3 { $n++; take $_ } }.lazy; my @r = @s.kv; say \"n=$n\"; say @r[^4].raku, \" n=$n\"",
			"n=0\n(0, 1, 1, 2) n=2\n"),
	]

	@Test("keys, kv, pairs and antipairs give a sequence, lazy when the source is", arguments: KeyedViewProgramTests.cases)
	func views(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let writingCases: [PrintedCase] = [
		PrintedCase("my @a = 1, 2, 3; for @a.kv -> $k, $v is rw { $v = $v * 10 }; say @a", "[10 20 30]\n"),
		PrintedCase("my @a = 1, 2, 3; .value = 9 for @a.pairs; say @a", "[9 9 9]\n"),
		PrintedCase("my @a = 1, 2, 3; for @a.pairs { .value++ }; say @a", "[2 3 4]\n"),
	]

	@Test("the values that kv and pairs give are the elements of the array", arguments: KeyedViewProgramTests.writingCases)
	func writing(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let invertCases: [PrintedCase] = [
		PrintedCase(
			"say (a => 1, b => 2).invert.raku; say (1 => \"a\", 2 => \"b\").invert.raku",
			#"(1 => "a", 2 => "b").Seq\#n(:a(1), :b(2)).Seq\#n"#),
		PrintedCase(
			"try (1, 2).invert.eager; say $!.^name; say $!.operation; say $!.got.^name; say $!.expected.^name",
			"X::TypeCheck\ninvert\nInt\nPair\n"),
	]

	@Test("invert turns pairs round and refuses what is not a pair", arguments: KeyedViewProgramTests.invertCases)
	func invert(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let hyperCases: [PrintedCase] = [
		PrintedCase(
			"say (a => 1, b => 2)».key.raku; say [a => 1, b => [c => 2]]».key.raku; say (a => 1, b => 2)».value.raku",
			#"("a", "b")\#n["a", "b"]\#n(1, 2)\#n"#),
	]

	@Test("the hyper method on a list of pairs calls the method on each pair", arguments: KeyedViewProgramTests.hyperCases)
	func hyper(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: map, grep, X and Z over lazy sources")
struct LazySourceOperatorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my $n = 0; my @s = gather { for 1..5 { $n++; take $_ } }.lazy; my $m = @s.map(* + 1); say $m.is-lazy, \" n=$n\"; say $m[1], \" n=$n\"",
			"True n=0\n3 n=2\n"),
		PrintedCase("my $m = (1..*).map(* + 1); say $m.is-lazy; say $m[^3]; my $e = $m.elems; say $e.^name", "True\n(2 3 4)\nFailure\n"),
		PrintedCase("my $m = (1, 2, 3).map(* + 1); say $m.is-lazy; say $m.elems", "False\n3\n"),
		PrintedCase("my $g = (1..*).grep(* %% 3); say $g.is-lazy; say $g[^3]", "True\n(3 6 9)\n"),
		// `X` and `Z` as statements change what they were given, and the result is not run twice.
		PrintedCase("my @a = 1, 2, 3; @a X*= 10; say @a", "[10 20 30]\n"),
		PrintedCase("my @a = 1, 2, 3; @a Z= 4, 4, 4; say @a", "[4 4 4]\n"),
		PrintedCase("my $c = 0; (($c++,),) Xxx 1; say $c", "1\n"),
		PrintedCase("my $c = 0; my @a = ($c++, $c++); @a X= 7; say @a", "[7 7]\n"),
		PrintedCase(
			"say ((1..*) X (1, 2)).is-lazy; say (1.roll(*)).is-lazy; say ({1} xx *).is-lazy",
			"True\nTrue\nTrue\n"),
		PrintedCase(
			"say ((1, 2) X (3, 4)).raku; say ((1, 2) Z (3, 4)).raku; say (1..3 Z 4..6).raku",
			"((1, 3), (1, 4), (2, 3), (2, 4)).Seq\n((1, 3), (2, 4)).Seq\n((1, 4), (2, 5), (3, 6)).Seq\n"),
	]

	@Test("map and grep keep the laziness of their source, and X and Z work as statements", arguments: LazySourceOperatorProgramTests.cases)
	func operators(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the feed operator and a list inside a list")
struct FeedNestedListProgramTests {
	static let cases: [PrintedCase] = [
		// The values of a plain list are added one by one; a list inside it stays one element.
		PrintedCase("my @a = 9; (1, (2, 3)) ==> @a; say @a.raku", "[9, 1, (2, 3)]\n"),
		PrintedCase("my @a = 9; my @s = 1, [2, 3]; @s ==> @a; say @a.raku", "[9, 1, [2, 3]]\n"),
		PrintedCase("my @e = 9; my $l = (1, 2); $l ==> @e; say @e.raku", "[9, 1, 2]\n"),
		PrintedCase(
			"my @a = 9; (1, 2) ==> @a; say @a.raku; my @b; <a b> ==> map({ .uc }) ==> @b; say @b.raku",
			#"[9, 1, 2]\#n["A", "B"]\#n"#),
	]

	@Test("a feed into an array adds the elements of the list, and what is inside them stays whole", arguments: FeedNestedListProgramTests.cases)
	func feed(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: WHICH of sets, bags and mixes")
struct QuantHashWhichProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"say set(1, 2).WHICH.^name; say set(1, 2).WHICH === set(2, 1).WHICH; say bag(1, 1, 2).WHICH === bag(2, 1, 1).WHICH; say mix(1, 2).WHICH.^name",
			"ValueObjAt\nTrue\nTrue\nValueObjAt\n"),
		// The mutable kinds are objects with an identity of their own.
		PrintedCase(
			"say SetHash.new(1).WHICH.^name; say SetHash.new(1) === SetHash.new(1); my $s = SetHash.new(1); say $s === $s",
			"ObjAt\nFalse\nTrue\n"),
		PrintedCase("say set(1, 2).WHICH.raku.EVAL === set(2, 1).WHICH", "True\n"),
		PrintedCase("say Set.WHICH.^name; say Set.WHICH.Str.chars > 5", "ValueObjAt\nTrue\n"),
		PrintedCase("say set(1) === set(1); say set(1) === set(2); say set(1, 2) === set(1)", "True\nFalse\nFalse\n"),
	]

	@Test("a set, a bag and a mix are equal when their members are, whatever the order", arguments: QuantHashWhichProgramTests.cases)
	func which(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
