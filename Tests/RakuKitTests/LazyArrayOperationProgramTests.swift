// What changes a lazy array (`splice`, `shift`, `unshift`, `prepend`, `push`,
// `append`, `pop`), `lazy` and `eager` in front of a statement (loops that
// make their values one at a time), bare blocks with placeholders, and a
// producer that reads the list it fills.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of `lazyops.txt` in `t/agents/test-writer/e22/`,
// run one process per line with a time limit in both front-ends. The suites
// that say otherwise name what the values follow. `n` and `c` count the
// values a producer made and the turns a loop took.

import RakuKit
import Testing

@Suite("Programs: changing a lazy array")
struct LazyArrayChangeProgramTests {
	static let spliceCases: [PrintedCase] = [
		PrintedCase(
			"my @a = (1..Inf); my $r = @a.splice(2, 3); say $r.raku, \" \", $r.^name; say @a.is-lazy; say @a[^6]; say @a.elems.^name",
			"$[3, 4, 5] Array\nTrue\n(1 2 6 7 8 9)\nFailure\n"),
		PrintedCase(
			"my @a = (1..Inf); my $r = @a.splice(2, 3, <a b>); say $r.raku; say @a.is-lazy; say @a[^6]",
			"$[3, 4, 5]\nTrue\n(1 2 a b 6 7)\n"),
		PrintedCase(
			#"my @a = (1..Inf); try { my $r = @a.splice(*-2, 1); say $r.raku }; say $!.^name, ": ", $!.message"#,
			"X::Cannot::Lazy: Cannot .elems a lazy list\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $r = @a.splice(1, 2); say $r.raku, " n=$n ", @a.is-lazy; say @a[^3], " n=$n"; say @a.eager.raku"#,
			"$[2, 3] n=3 True\n(1 4 5) n=5\n[1, 4, 5]\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $r = @a.splice(1, 2, <x y z>); say $r.raku, " n=$n ", @a.is-lazy; say @a.eager.raku"#,
			#"$[2, 3] n=3 True\#n[1, "x", "y", "z", 4, 5]\#n"#),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $r = @a.splice(0, 0); say $r.raku, " n=$n ", @a.is-lazy"#,
			"$[] n=0 True\n"),
		// Past the end of a source that ends, what is there is given and the array stops being lazy.
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $r = @a.splice(3, 4); say $r.raku, " n=$n ", @a.is-lazy; say @a.eager.raku"#,
			"$[4, 5] n=5 False\n[1, 2, 3]\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; try { my $r = @a.splice(7, 1); say $r.raku }; say $!.^name, ": ", $!.message"#,
			"X::OutOfRange: Offset argument to splice out of range. Is: 7, should be in 0..5\n"),
		// With no arguments the array hands over what it holds, computed or not.
		PrintedCase(
			"my @a = gather { take $_ for 1..5 }.lazy; my $r = @a.splice; say $r.raku, \" \", $r.is-lazy; say @a.raku",
			"$[...] True\n[]\n"),
		PrintedCase(
			#"my @a2 = <a>, |lazy <b c d>; say @a2.is-lazy; say @a2.splice(1, 10).raku; say @a2.raku"#,
			#"True\#n["b", "c", "d"]\#n["a"]\#n"#),
		PrintedCase(
			#"my @a = 1, 2; try { @a.splice(0, 0, 1..Inf) }; say $!.^name, " | ", $!.message, " | action=", $!.action"#,
			"X::Cannot::Lazy | Cannot splice in a lazy list onto a Array | action=splice in\n"),
		PrintedCase(
			#"my @a = gather { take $_ for 1..5 }.lazy; try { @a.splice(*-1, 1) }; say $!.^name, " | ", $!.message"#,
			"X::Cannot::Lazy | Cannot .elems a lazy list\n"),
	]

	@Test("splice on a lazy array computes up to what it takes and keeps the rest lazy", arguments: LazyArrayChangeProgramTests.spliceCases)
	func splice(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let endsCases: [PrintedCase] = [
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $r = @a.shift; say $r.raku, " n=$n ", @a.is-lazy; say @a.eager.raku"#,
			"1 n=1 True\n[2, 3, 4, 5]\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $r = @a.unshift(0); say $r.^name, " n=$n ", @a.is-lazy; say @a.eager.raku"#,
			"Array n=0 True\n[0, 1, 2, 3, 4, 5]\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $r = @a.prepend(-1, 0); say $r.^name, " n=$n ", @a.is-lazy; say @a.eager.raku"#,
			"Array n=0 True\n[-1, 0, 1, 2, 3, 4, 5]\n"),
		PrintedCase(
			"my @a = (1..Inf); my $r = @a.shift; say $r; say @a[^3]; @a.unshift(7); say @a[^3]; say @a.is-lazy",
			"1\n(2 3 4)\n(7 2 3)\nTrue\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $r = shift @a; unshift @a, 0; prepend @a, -1; say @a.is-lazy, " n=$n"; say @a.eager.raku"#,
			"True n=1\n[-1, 0, 2, 3, 4, 5]\n"),
	]

	@Test("shift takes one value, unshift and prepend take none, and the array stays lazy", arguments: LazyArrayChangeProgramTests.endsCases)
	func frontOfArray(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let refusalCases: [PrintedCase] = [
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; try { @a.push(9) }; say $!.^name, ": ", $!.message, " n=$n""#,
			"X::Cannot::Lazy: Cannot push to a lazy list onto a Array n=0\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; try { @a.append(9) }; say $!.^name, ": ", $!.message, " n=$n""#,
			"X::Cannot::Lazy: Cannot append to a lazy list onto a Array n=0\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; try { @a.pop }; say $!.^name, ": ", $!.message, " n=$n""#,
			"X::Cannot::Lazy: Cannot pop from a lazy list onto a Array n=0\n"),
	]

	@Test("push, append and pop of a lazy array are refused without computing", arguments: LazyArrayChangeProgramTests.refusalCases)
	func refusals(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

/// The reference splices a lazy array without a length (`splice(1)`) wrongly:
/// it gives an empty array and leaves the array as it was. The program gives
/// the values from the offset on, still lazy, and keeps the front.
@Suite("Programs: splice of a lazy array without a length")
struct LazySpliceRestProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $r = @a.splice(1); say "n=$n ", @a.is-lazy; say @a.raku; say $r.is-lazy; say $r.eager.raku"#,
			"n=1 False\n[1]\nTrue\n[2, 3, 4, 5]\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $r = @a.splice(1, *); say "n=$n ", @a.is-lazy; say @a.raku; say $r.eager.raku"#,
			"n=1 False\n[1]\n[2, 3, 4, 5]\n"),
		PrintedCase(
			"my @a = (1..Inf); my $r = @a.splice(2); say @a.is-lazy; say @a.raku; say $r.is-lazy; say $r[^3]",
			"False\n[1, 2]\nTrue\n(3 4 5)\n"),
	]

	@Test("splice without a length gives the rest, lazy, and leaves the front", arguments: LazySpliceRestProgramTests.cases)
	func rest(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: lazy and eager in front of a statement")
struct LazyEagerPrefixProgramTests {
	static let lazyLoopCases: [PrintedCase] = [
		PrintedCase(
			"my $c = 0; my $v = lazy while $c < 3 { $c++ }; say $v.^name, \" \", $v.is-lazy, \" c=$c\"; say $v.raku, \" c=$c\"",
			"Seq True c=0\n$((0, 1, 2).lazy.Seq) c=3\n"),
		PrintedCase(
			"my $c = 0; my $v = lazy loop (my $i = 0; $i < 3; $i++) { $c++; $i }; say $v.^name, \" \", $v.is-lazy, \" c=$c\"; say $v.eager.raku, \" c=$c\"",
			"Seq True c=0\n(0, 1, 2) c=3\n"),
		PrintedCase(
			"my $c = 0; my $v = lazy until $c >= 3 { $c++ }; say $v.^name, \" \", $v.is-lazy, \" c=$c\"; say $v.eager.raku",
			"Seq True c=0\n(0, 1, 2)\n"),
		PrintedCase(
			"my $c = 0; my $v = lazy for ^6 { $c++; next if $_ == 2; last if $_ == 4; $_ }; say $v.^name, \" \", $v.is-lazy, \" c=$c\"; say $v.eager.raku, \" c=$c\"",
			"Seq True c=0\n(0, 1, 3) c=5\n"),
		PrintedCase(
			"my $c = 0; my $v = lazy for ^3 { $c++; slip($_, $_) }; say $v.^name, \" c=$c\"; say $v.eager.raku, \" c=$c\"",
			"Seq c=0\n(0, 0, 1, 1, 2, 2) c=3\n"),
		PrintedCase(
			"my $c = 0; my $v = lazy for ^3 { $c++; ($_, $_) }; say $v.eager.raku, \" c=$c\"",
			"((0, 0), (1, 1), (2, 2)) c=3\n"),
		PrintedCase("my $c = 0; my $v = lazy for ^3 { $c++; Empty }; say $v.eager.raku, \" c=$c\"", "() c=3\n"),
		PrintedCase("my $c = 0; my $v = lazy for ^3 { $c++; next }; say $v.eager.raku, \" c=$c\"", "() c=3\n"),
		PrintedCase(
			"my $c = 0; my $v = lazy for ^3 -> $x { $c++; $x }; say $v[1], \" c=$c\"; say $v[0], \" c=$c\"",
			"1 c=2\n0 c=2\n"),
		PrintedCase(
			"my $c = 0; my $v = lazy for ^3 { $c++; $_ }; my $s = $v.join(\",\"); say $s.raku, \" c=$c\"",
			#""..." c=0\#n"#),
		PrintedCase(
			"my $c = 0; my @v = lazy for ^3 { $c++; $_ }; say @v.is-lazy, \" c=$c\"; say @v.elems.^name, \" c=$c\"",
			"True c=0\nFailure c=0\n"),
		PrintedCase(
			"my $c = 0; my $v = (lazy for ^3 { $c++; $_ }); say $v.^name, \" \", $v.is-lazy, \" c=$c\"",
			"Seq True c=0\n"),
		PrintedCase("my $c = 0; my $v = lazy for ^3 { $c++; $_ }; for $v.list { last }; say \"c=$c\"", "c=1\n"),
		PrintedCase(
			"my $c = 0; my $v = lazy for ^3 -> $a, $b? { $c++; ($a, $b // 0) }; say $v.eager.raku, \" c=$c\"",
			"((0, 1), (2, 0)) c=2\n"),
		PrintedCase(
			"my $c = 0; my $v = lazy for ^3 { $c++; redo if $c == 1; $_ }; say $v.eager.raku, \" c=$c\"",
			"(0, 1, 2) c=4\n"),
	]

	@Test("lazy in front of a loop makes a lazy sequence of the values of its turns", arguments: LazyEagerPrefixProgramTests.lazyLoopCases)
	func lazyLoops(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let lazyValueCases: [PrintedCase] = [
		PrintedCase(
			"my $c = 0; my $v = lazy gather { $c++; take 1; take 2 }; say $v.^name, \" \", $v.is-lazy, \" c=$c\"; say $v.eager.raku, \" c=$c\"",
			"Seq True c=0\n(1, 2) c=1\n"),
		PrintedCase(
			"my $c = 0; my $v = lazy do { $c++; (1, 2) }; say $v.^name, \" \", $v.is-lazy, \" \", $v.raku, \" c=$c\"",
			"Seq True $((1, 2).lazy.Seq) c=1\n"),
		PrintedCase(
			"my $c = 0; my $v = gather { $c++; take 1 }; my $w = lazy $v; say $w.^name, \" \", $w.is-lazy, \" \", $w === $v, \" c=$c\"",
			"Seq True False c=0\n"),
		PrintedCase("try 5.lazy; say $!.^name", "X::Method::NotFound\n"),
		PrintedCase("my %h = a => 1; my $v = lazy %h; say $v.^name, \" \", $v.is-lazy, \" \", $v.eager.raku", "Seq True (:a(1),)\n"),
		PrintedCase("my $v = lazy (1..3); say $v.^name, \" \", $v.is-lazy", "Seq True\n"),
		PrintedCase("my $v = lazy Nil; say $v.raku", "Any\n"),
	]

	@Test("lazy in front of another expression computes it and then calls .lazy on the value", arguments: LazyEagerPrefixProgramTests.lazyValueCases)
	func lazyValues(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	/// The reference counts the source of a `lazy for` at once, the body
	/// lazily; the program counts the source when the first value is asked
	/// for. What the source does as a side effect shows the difference, so
	/// this case checks only the values.
	@Test("the source of a lazy for gives the same values when it is computed later")
	func sourceOfLazyFor() throws {
		try expectStageOutput(
			PrintedCase(
				"sub src { ^5 }; my $c = 0; my $v = lazy for src() { $c++; $_ }; say $v[1], \" c=$c\"",
				"1 c=2\n"))
	}
}

@Suite("Programs: a bare block that wants a placeholder, and a producer that reads its own list")
struct PlaceholderAndProducerProgramTests {
	static let blockCases: [PrintedCase] = [
		// The block inside the routine is run, and it has no argument for its placeholder.
		PrintedCase(
			"my $r = sub { { $^x } }; try { $r.() }; say $!.^name; say $!.message",
			"X::AdHoc\nToo few positionals passed; expected 1 argument but got 0\n"),
		PrintedCase("sub f { { 3 } }; say f(); say (sub { { { 3 } } }).()", "3\n3\n"),
		PrintedCase("my $r = sub { -> { 3 } }; say $r.().^name", "Block\n"),
	]

	@Test("a block in a routine runs and a missing argument for its placeholder is an error", arguments: PlaceholderAndProducerProgramTests.blockCases)
	func blocks(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	/// A producer that reads the list it fills sees the values made so far;
	/// a list that is lazy shows three dots after them.
	static let producerCases: [PrintedCase] = [
		PrintedCase(
			"my $cat; my @a := gather for 1..3 { take $_; $cat ~= ~@a }.list; say +@a; say $cat.raku",
			#"3\#n"11 21 2 3"\#n"#),
		PrintedCase(
			"my $cat; my @a := gather for 1..3 { take $_; $cat ~= @a[0] }.list; say +@a; say $cat.raku",
			#"3\#n"111"\#n"#),
		PrintedCase(
			#"my $cat; my @a := gather for 1..3 { take $_; $cat ~= @a.join(",") ~ ";" }.list; say @a[2]; say $cat.raku"#,
			#"3\#n"1;1,2;"\#n"#),
		// With `.lazy` the producer sees only the values made so far, then an ellipsis
		PrintedCase(
			#"my $cat; my @a := gather for 1..3 { take $_; $cat ~= @a.join(",") ~ ";" }.lazy.list; say @a[2]; say $cat.raku"#,
			#"3\#n"1,...;1,2,...;"\#n"#),
		PrintedCase(
			#"my $cat; my @a := gather for 1..3 { take $_; $cat ~= ~@a ~ ";" }.list; say @a[2]; say $cat.raku"#,
			#"3\#n"1;1 2;"\#n"#),
	]

	@Test("a producer that reads the list it fills sees the values it has made", arguments: PlaceholderAndProducerProgramTests.producerCases)
	func producers(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
