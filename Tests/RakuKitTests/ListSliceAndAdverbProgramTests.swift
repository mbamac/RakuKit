// The forms of lists: `head`, `tail`, `skip` and `slice`
// with their edges, `reverse`, `join`, `sort`, `flat`, `first` and `grep`
// with their adverbs, `map` that gives the element back, `nodemap`,
// `flatmap`, `Seq.from-loop`, `zip` and `cross`, run as whole programs
// through the public API.
//
// Expected values come from running the language.

import RakuKit
import Testing

private func expectPrinted(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

@Suite("Programs: head")
struct HeadProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a = 1,2,3; say head(2, @a); say head(2, $[1,2,3]); say head(2, 1, 2, 3)"#, "(1 2)\n([1 2 3])\n(1 2)\n"),
		PrintedCase(#"say (1..5).head(0); say (1..5).head(10); say (1..5).head(-1)"#, "()\n(1 2 3 4 5)\n()\n"),
	]

	@Test("head takes the first elements", arguments: HeadProgramTests.cases)
	func head(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: head and tail by a WhateverCode")
struct HeadTailCountProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1,2,3).head(*-1); say (1..5).head(*-2); say (1,2,3).head(*)"#, "(1 2)\n(1 2 3)\n(1 2 3)\n"),
		PrintedCase(#"say (1..5).tail(*-3); say (1..5).tail(*)"#, "(4 5)\n(1 2 3 4 5)\n"),
		PrintedCase(#"say <a b c>.tail(*+10); say <a b c>.tail(*-1); say <a b c>.tail(*-5); say 42.tail(*+10)"#, "(a b c)\n(b c)\n()\n(42)\n"),
	]

	@Test("the count of head and tail may be counted from the end", arguments: HeadTailCountProgramTests.cases)
	func counted(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: tail")
struct TailProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a = 1,2,3; say tail(5, @a); say tail(2, 1, 2, 3); say tail(5); say tail(2, $@a)"#, "(1 2 3)\n(2 3)\n()\n([1 2 3])\n"),
		PrintedCase(#"my $l = (1,2,3); say tail(5, $l); say tail(5, $l<>)"#, "((1 2 3))\n(1 2 3)\n"),
	]

	@Test("tail takes the last elements", arguments: TailProgramTests.cases)
	func tail(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: tail of a lazy list")
struct LazyTailProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"try (1..*).tail; say $!.^name; say $!.message"#,
			"X::Cannot::Lazy\nCannot tail a lazy list\n"),
		PrintedCase(
			#"try (1..*).map(*+1).tail(2); say $!.^name; say $!.message"#,
			"X::Cannot::Lazy\nCannot tail a lazy list\n"),
		PrintedCase(#"try (1..*).map(*+1).tail; say $!.^name"#, "X::Cannot::Lazy\n"),
	]

	@Test("a lazy list has no tail", arguments: LazyTailProgramTests.cases)
	func lazyTail(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: skip")
struct SkipProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1..5).Seq.skip; say (1..5).skip(*-3); say (1..5).skip(*); say (1..5).skip(-2)"#, "(2 3 4 5)\n(3 4 5)\n()\n(1 2 3 4 5)\n"),
		PrintedCase(#"say (1..5).skip(2.7); say (1..5).skip("2"); say 42.skip; say 42.skip(0); say Any.skip"#, "(3 4 5)\n(3 4 5)\n()\n(42)\n()\n"),
		PrintedCase(#"say Any.skip(*-1); say skip(2, 1, 2, 3, 4); say (^Inf).skip(3).is-lazy; say (1..5).skip(2).is-lazy"#, "((Any))\n(3 4)\nTrue\nFalse\n"),
		PrintedCase(#"my $inf = (1..*); say skip(0, $inf[^2]); my $l = (1,2,3); say skip(0, $l)"#, "(1 2)\n((1 2 3))\n"),
		PrintedCase(#"say (1..5).skip(*-2); say (1,2,3).skip(*+3)"#, "(4 5)\n()\n"),
	]

	@Test("skip drops the first elements", arguments: SkipProgramTests.cases)
	func skip(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: slice and Seq.from-loop")
struct SliceAndFromLoopProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1..5).Seq.slice(0, 2, 4); say (1..10).slice(1, 3); say (1..10).slice((1, 3, 5)); say (1..5).slice(0, 2, 20)"#, "(1 3 5)\n(2 4)\n(2 4 6)\n(1 3)\n"),
		PrintedCase(#"say ().Seq.slice; say <a b c>.slice(1)"#, "()\n(b)\n"),
		PrintedCase(#"try (1..10).Seq.slice(3, 1).eager; say $!.message"#, "Provided index 1, which is lower than 4\n"),
		PrintedCase(#"say Seq.from-loop({ 1 }).is-lazy; say Seq.from-loop({ 1 })[^3]"#, "True\n(1 1 1)\n"),
		PrintedCase(#"my @v = 1..10; say Seq.from-loop({ @v.shift }, { state $c = 0; $c++ < 10 })"#, "(1 2 3 4 5 6 7 8 9 10)\n"),
		PrintedCase(
			#"my $n = 0; my $after = 0; my $s = Seq.from-loop({ ++$n }, { $n < 10 }, { $after++ }); say $s.elems; say $after"#,
			"10\n10\n"),
		PrintedCase(
			#"my $n = 0; say Seq.from-loop({ ++$n }, { False }, :repeat); say Seq.from-loop({ 1 }, { False }); say Seq.from-loop({ 1 }, { False }).is-lazy"#,
			"(1)\n()\nFalse\n"),
	]

	@Test("slice picks by index, from-loop makes a Seq of a loop", arguments: SliceAndFromLoopProgramTests.cases)
	func sliceAndFromLoop(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: reverse, join, sort and flat")
struct OrderingFormProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"try reverse(); say $!.^name; say reverse($[1,2]); say reverse($(1..3)); say reverse(${a=>1})"#, "X::NoZeroArgMeaning\n(2 1)\n(3 2 1)\n({a => 1})\n"),
		PrintedCase(#"my Int @a; @a[2] = 3; $_ = 7 for @a.reverse; say @a"#, "[7 7 7]\n"),
		PrintedCase(#"say join(); say join('-', 1, 2, 3)"#, "\n1-2-3\n"),
		PrintedCase(#"say <b a c>.sort(:k); say sort(<b a c>, :k).^name; try sort(); say $!.message"#, "(1 0 2)\nList\nMust specify something to sort\n"),
		PrintedCase(#"say (1,2).sort({$^a < $^b}); say (2,1).sort(-> $,$ {-1})"#, "(2 1)\n(2 1)\n"),
		PrintedCase(#"say (<42> cmp <0042>); say (<0042> cmp <42>)"#, "More\nLess\n"),
		PrintedCase(#"say (1,(2,(3,(4,)))).flat(1); say (1,(2,(3,(4,)))).flat(-1); say (1,(2,(3,(4,)))).flat(1.5)"#, "(1 2 (3 (4)))\n(1 2 3 4)\n(1 2 (3 (4)))\n"),
		PrintedCase(#"my @a = [1,2], [3]; $_++ for @a.flat(:hammer); say @a"#, "[[2 3] [4]]\n"),
		PrintedCase(#"say <a b c d>.sort.reverse.join; say <b a>.sort.Seq.raku"#, "dcba\n(\"a\", \"b\").Seq\n"),
		PrintedCase(#"my @a = 1,2,3; say @a.reverse; say (1,2,3).reverse.WHAT.^name"#, "(3 2 1)\nSeq\n"),
	]

	@Test("the forms of ordering", arguments: OrderingFormProgramTests.cases)
	func ordering(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: first and grep with adverbs")
struct FirstGrepAdverbProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a = 1,2,3,4; @a.first(* %% 2)++; say @a"#, "[1 3 3 4]\n"),
		PrintedCase(#"my @a = 1,2,3,4; @a.first(* %% 2, :p).value++; say @a"#, "[1 3 3 4]\n"),
		PrintedCase(#"my @a = 1,2,3,4; @a.first(* %% 2, :kv)[1]++; say @a"#, "[1 3 3 4]\n"),
		PrintedCase(#"my @a = 1,2,3,4; @a.first()++; say @a"#, "[2 2 3 4]\n"),
		PrintedCase(#"my @a = 1,2,3,4; try first(* %% 2, @a)++; say $!.^name"#, "X::Multi::NoMatch\n"),
		PrintedCase(#"my $f = (^10).first(Int, :!v); say $f.exception.message"#, "Specified a negated :v adverb\n"),
		PrintedCase(#"my $f = (^10).first(Int, :end, :!v); say $f.exception.message"#, "Specified a negated :v adverb\n"),
		PrintedCase(
			#"my $f = <a b c>.first(:k, :kv); say $f.exception.^name; say $f.exception.message"#,
			"X::Adverb\nUnsupported combination of adverbs ('k', 'kv') passed to first on\n'List'.\n"),
		PrintedCase(
			#"my $f = <a b c>.first(Str, :end, :p, :kv); say $f.exception.message"#,
			"Unsupported combination of adverbs ('kv', 'p') passed to first :end on\n'List'.\n"),
		PrintedCase(#"try (^10).grep(Int, :!v); say $!.^name; say $!.message"#, "X::Adverb\nUnexpected adverb 'v' passed to grep on 'Range'.\n"),
		PrintedCase(#"try List.grep(Mu, :asdfblargs); say $!.^name"#, "X::Adverb\n"),
		PrintedCase(#"say (^10).first(Int, :!k)"#, "0\n"),
		PrintedCase(#"my @a = <a b c d>; @a.map({ $_ ~= "c"; $_ ~ "d" }).eager; say @a"#, "[ac bc cc dc]\n"),
		PrintedCase(#"my @a = <a b c d>; @a.grep({ $_ ~= "c"; True }, :k).eager; say @a"#, "[ac bc cc dc]\n"),
		PrintedCase(#"my @a = <a b c d>; @a.grep({ $_ ~= "c"; True }, :p).eager; say @a"#, "[ac bc cc dc]\n"),
		PrintedCase(#"my @a = <a b c d>; @a.grep({ $_ ~= "c"; True }, :v).eager; say @a"#, "[ac bc cc dc]\n"),
		PrintedCase(#"my @a = 1,2,3,4; @a.grep(* %% 2).>>++; say @a"#, "[1 3 3 5]\n"),
		PrintedCase(#"my @a = 1,2,3; .value++ for @a.grep(* > 1, :p); say @a"#, "[1 3 4]\n"),
	]

	@Test("first and grep give the element itself", arguments: FirstGrepAdverbProgramTests.cases)
	func firstAndGrep(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: map gives the container back")
struct MapContainerProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @m = 1,2,3; for @m.map({ $_ }) { $_ *= 10 }; say @m"#, "[10 20 30]\n"),
		PrintedCase(#"my $s = 0; say (1,2,3).map({ $s += $_ }).List"#, "(1 3 6)\n"),
		PrintedCase(#"my $s = 0; my @r = (1,2,3).map({ $s += $_ }); say @r"#, "[1 3 6]\n"),
		PrintedCase(#"my @n = 0, 1; eager @n.map(-> $v is rw { $v })[0, 1] = <a b>.sort; say @n"#, "[a b]\n"),
		PrintedCase(#"say (1,2,3,4,5).map(-> $a, $b, $c? { $a ~ $b ~ ($c // '-') })"#, "(123 45-)\n"),
		PrintedCase(#"say (1,2,3).map({ $_ == 2 ?? Empty !! ($_, $_).Slip })"#, "(1 1 3 3)\n"),
	]

	@Test("map keeps the container of an element it gives back", arguments: MapContainerProgramTests.cases)
	func mapContainers(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: nodemap and flatmap")
struct NodemapFlatmapProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1,(2,3)).nodemap(*.elems); say (1,2,3).nodemap({ ($_, $_).Slip }); say %(a => 1).nodemap({ $_ }).^name"#, "(1 2)\n((1 1) (2 2) (3 3))\nHash\n"),
		PrintedCase(#"say (1,2,3).nodemap({ next if $_ == 2; $_ }); say (1,2,3,4).nodemap({ last if $_ == 3; $_ })"#, "(1 3)\n(1 2)\n"),
		PrintedCase(#"say (1..*).nodemap({ $_ }).^name"#, "Failure\n"),
		PrintedCase(#"say (1,(2,3)).flatmap({ $_ }); say (1,2,3).flatmap({ ($_, $_) })"#, "(1 2 3)\n(1 1 2 2 3 3)\n"),
	]

	@Test("nodemap does not flatten, flatmap does", arguments: NodemapFlatmapProgramTests.cases)
	func nodemapAndFlatmap(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: zip and cross")
struct ZipCrossProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say zip(1..3, <a b c>); say cross((1,2),(3,4)); say zip((1,2),(3,4), :with(&[+]))"#, "((1 a) (2 b) (3 c))\n((1 3) (1 4) (2 3) (2 4))\n(4 6)\n"),
		PrintedCase(#"say zip(1, 2); say cross([1, 2]); say zip([1, 2]); say cross((1,2), :with(&[+]))"#, "((1 2))\n((1 2))\n((1 2))\n(3)\n"),
		PrintedCase(#"say cross((1,2),(3,4), :with(&[~])); say (1,2) X (3,4); say (1,2) Z (3,4,5)"#, "(13 14 23 24)\n((1 3) (1 4) (2 3) (2 4))\n((1 3) (2 4))\n"),
		PrintedCase(#"say (1,*,3) Z <a b c d>; say (*,) Z <a b>"#, "((1 a) (1 b) (3 c))\n(((Any) a) ((Any) b))\n"),
		PrintedCase(#"say ((1, 2).map(*+1), 5) Z ((3, 4).map(*+1), 6)"#, "(((2 3) (4 5)) (5 6))\n"),
		PrintedCase(#"say $(1, 2) Z $(3, 4); my $l = (1, 2); say $l Z (3, 4)"#, "(((1 2) (3 4)))\n(((1 2) 3))\n"),
		PrintedCase(#"say (<a b c>, *.reverse ... *)[5]"#, "(c b a)\n"),
		PrintedCase(#"my $n = 0; say (<a b c>, { $n++; .reverse } ... *)[2]; say $n"#, "(a b c)\n2\n"),
		PrintedCase(#"say (set(1, 2).grep(*.key > 1)); say set(1, 2).first(*.key > 1, :p) ~~ Pair"#, "(2 => True)\nTrue\n"),
	]

	@Test("zip and cross read their lists step by step", arguments: ZipCrossProgramTests.cases)
	func zipAndCross(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
