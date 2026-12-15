// The three states of a list: whole, with a part that is not yet computed
// (`gather {…}.List`), and lazy. What each question about a list computes and
// what it leaves alone, `.lazy` as a new object, a lazy `Slip` in a list, the
// text forms of lazy lists (`join`, `Str`, `gist`, `raku`), and `map`/`grep`
// and `eager` over sources that do or do not end.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of `states.txt` in `t/agents/test-writer/e22/`,
// run one process per line with a time limit in both front-ends. Every source
// here has an end (`1..5`) unless the program is about a source without one;
// those only read the first values. `n` counts the values a producer made.

import RakuKit
import Testing

@Suite("Programs: what a question about a list computes")
struct ListQuestionProgramTests {
	/// The list is `gather { for 1..5 { $n++; take $_ } }.List`.
	static let cases: [PrintedCase] = [
		// Nothing is computed by questions that do not look at the values.
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; say "n=$n"; my $x = $l.defined; say "n=$n"; $x = $l.WHAT.^name; say "$x n=$n"; $x = $l === $l; say "$x n=$n"; $x = $l ~~ Positional; say "$x n=$n"; $x = $l.Seq; say "n=$n"; $x = $l.list; say "n=$n"; $x = $l.map(* + 1); say "n=$n"; $x = $l.Slip; say "n=$n""#,
			"n=0\nn=0\nList n=0\nTrue n=0\nTrue n=0\nn=0\nn=0\nn=0\nn=0\n"),
		// One value is enough to say whether there is any.
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; my $x = $l.Bool; say "$x n=$n""#,
			"True n=1\n"),
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; my $x = $l[0]; say "$x n=$n"; $x = $l[1]:exists; say "$x n=$n"; $x = $l.head(2); say "$x n=$n""#,
			"1 n=1\nTrue n=2\n1 2 n=2\n"),
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; my $x = $l.head; say "$x n=$n""#,
			"1 n=1\n"),
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; for @$l { last }; say "n=$n""#,
			"n=1\n"),
		// Everything else counts the whole list.
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; my $x = $l.elems; say "$x n=$n""#,
			"5 n=5\n"),
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; my $x = $l.end; say "$x n=$n""#,
			"4 n=5\n"),
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; my $x = $l[*-1]; say "$x n=$n""#,
			"5 n=5\n"),
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; my $x = $l.is-lazy; say "$x n=$n""#,
			"False n=5\n"),
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; my @b = @$l; say "n=$n""#,
			"n=5\n"),
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; my $x = $l.Numeric; say "$x n=$n""#,
			"5 n=5\n"),
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; my $x = $l.Str; say "$x n=$n""#,
			"1 2 3 4 5 n=5\n"),
		// A comparison goes one element past the shorter operand.
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; my $x = $l eqv (1, 2); say "$x n=$n""#,
			"False n=3\n"),
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; my $x = (0, |$l); say "n=$n ", $x.is-lazy, " n=$n""#,
			"n=0 False n=5\n"),
	]

	@Test("a list with a part that is not yet computed computes only what the question needs", arguments: ListQuestionProgramTests.cases)
	func questions(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: sequences, arrays and lists that are lazy")
struct LazyObjectProgramTests {
	static let cases: [PrintedCase] = [
		// A `Seq` says it is not lazy without computing, and `.Bool` takes one value.
		PrintedCase(
			#"my $n = 0; my $q = gather { for 1..5 { $n++; take $_ } }; say "Seq.is-lazy ", $q.is-lazy, " n=$n"; say "Seq.Bool ", $q.Bool, " n=$n""#,
			"Seq.is-lazy False n=0\nSeq.Bool True n=1\n"),
		PrintedCase(
			#"my $n = 0; my $q = gather { for 1..5 { $n++; take $_ } }.lazy; say $q.Bool, " n=$n"; say $q.is-lazy"#,
			"True n=1\nTrue\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; say @a.is-lazy, " n=$n"; say @a.Bool, " n=$n""#,
			"True n=0\nTrue n=1\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }; say "n=$n"; say @a.is-lazy"#,
			"n=5\nFalse\n"),
		PrintedCase(
			#"my $n = 0; my $s = (gather { for 1..5 { $n++; take $_ } }).list; say $s.^name, " n=$n"; say $s[2], " n=$n""#,
			"List n=0\n3 n=3\n"),
		// `.lazy` is a new object that nothing has run.
		PrintedCase(
			"my $s = (1..5).Seq; my $t = $s.lazy; say $t === $s; say $t.is-lazy; say $s.is-lazy; say $t.^name",
			"False\nTrue\nFalse\nSeq\n"),
		PrintedCase(
			"my $l = (1, 2, 3); my $m = $l.lazy; say $m.^name, \" \", $m.is-lazy, \" \", $l.is-lazy; say $m.eager.raku",
			"Seq True False\n(1, 2, 3)\n"),
		PrintedCase(
			"my @a = 1, 2, 3; my $m = @a.lazy; say $m.^name, \" \", $m.is-lazy, \" \", @a.is-lazy",
			"Seq True False\n"),
		// Reading by index computes as far as the index.
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; say @a[1], " n=$n"; say @a[0], " n=$n"; say @a[3], " n=$n""#,
			"2 n=2\n1 n=2\n4 n=4\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; for @a { last if $_ == 2 }; say "n=$n""#,
			"n=2\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; say @a.head(2).raku, " n=$n"; say @a.is-lazy"#,
			"(1, 2).Seq n=2\nTrue\n"),
	]

	@Test("a lazy object computes only what is read, and .lazy makes a new one", arguments: LazyObjectProgramTests.cases)
	func laziness(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a lazy Slip in a list")
struct LazySlipProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"my $n = 0; my @l = gather { for 1..5 { $n++; take $_ } }.lazy; my $x = (0, |@l, 9); say $x.^name, " ", $x.is-lazy, " n=$n"; my $e = $x.elems; say $e.^name, " ", ($e ~~ Failure ?? $e.exception.^name ~ ": " ~ $e.exception.message !! $e), " n=$n""#,
			"List True n=0\nFailure X::Cannot::Lazy: Cannot .elems a lazy list n=0\n"),
		PrintedCase(
			#"my $n = 0; my @l = gather { for 1..5 { $n++; take $_ } }.lazy; my $x = (|@l, 9); say $x.^name, " ", $x.is-lazy, " n=$n"; say $x[0], " ", $x[5].raku, " n=$n""#,
			"List True n=0\n1 9 n=5\n"),
		PrintedCase(
			#"my $n = 0; my @l = gather { for 1..5 { $n++; take $_ } }.lazy; my $x = (0, |@l, 9); say $x.eager.raku, " n=$n""#,
			"(0, 1, 2, 3, 4, 5, 9) n=5\n"),
		PrintedCase(
			#"my $n = 0; my @l = gather { for 1..5 { $n++; take $_ } }.lazy; my $x = (0, |@l, 9); say $x.gist, " ", $x.raku, " n=$n""#,
			#"(0 1 2 3 4 5 9) $(0, 1, 2, 3, 4, 5, 9) n=5\#n"#),
		PrintedCase(
			#"my $n = 0; my @l = gather { for 1..5 { $n++; take $_ } }.lazy; my $s = @l.Slip; say $s.^name, " ", $s.is-lazy, " n=$n""#,
			"Slip True n=0\n"),
		PrintedCase(
			#"my $n = 0; my @l = gather { for 1..5 { $n++; take $_ } }.lazy; my @b = 0, |@l, 9; say @b.is-lazy, " n=$n"; say @b[6].raku, " n=$n""#,
			"True n=0\n9 n=5\n"),
		PrintedCase(
			#"my $n = 0; my @l = gather { for 1..5 { $n++; take $_ } }.lazy; my $x = (0, |@l, 9); say $x.Bool, " n=$n""#,
			"True n=0\n"),
		PrintedCase(
			#"my $n = 0; my @l = gather { for 1..5 { $n++; take $_ } }.lazy; my $x = (0, |@l, 9); try { my $y = $x.sum; say $y }; say $!.^name, " n=$n""#,
			"X::Cannot::Lazy n=0\n"),
		PrintedCase(
			#"my @l = lazy 1..3; my $x = (0, |@l, 9); say $x.join(","); say $x.Str; say $x.list.^name"#,
			"0,...\n0 ...\nList\n"),
		// A `Seq` that is not lazy is counted when the list is made.
		PrintedCase(
			#"my $n = 0; my $q = gather { for 1..5 { $n++; take $_ } }; my $x = (0, |$q, 9); say $x.^name, " ", $x.is-lazy, " n=$n"; say $x.elems, " n=$n""#,
			"List False n=5\n7 n=5\n"),
		PrintedCase(
			"my $x = (0, |(1..*), 9); say $x.is-lazy; say $x[^4]; say $x.elems.^name",
			"True\n(0 1 2 3)\nFailure\n"),
		// The values come in order, each slip after the one before it.
		PrintedCase(
			#"my $n = 0; my @l = gather { for 1..5 { $n++; take $_ } }.lazy; my $x = (0, |@l, 9); say $x[0], " n=$n"; say $x[1], " n=$n"; say $x[6].raku, " n=$n""#,
			"0 n=0\n1 n=1\n9 n=5\n"),
	]

	@Test("a lazy Slip makes a lazy list that is computed as it is read", arguments: LazySlipProgramTests.cases)
	func slips(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	/// After the last value has been read the list is no longer lazy; the
	/// list built with a lazy `Slip` keeps saying it is until then.
	@Test("a list built with a lazy Slip stops being lazy when every part has ended")
	func endsWhenRead() throws {
		try expectStageOutput(
			PrintedCase(
				#"my $n = 0; my @l = gather { for 1..5 { $n++; take $_ } }.lazy; my $x = (0, |@l, 9); my $y = $x[6]; say $x.is-lazy"#,
				"False\n"))
	}
}

@Suite("Programs: the text of a lazy list")
struct LazyJoinAndGistProgramTests {
	static let cases: [PrintedCase] = [
		// An array or a list joins what is computed and says "..." for the rest.
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $s = @a.join(","); say $s.raku, " n=$n"; $s = @a.Str; say $s.raku, " n=$n"; $s = @a.gist; say $s.raku, " n=$n"; $s = @a.raku; say $s.raku, " n=$n"; $s = ~@a; say $s.raku, " n=$n""#,
			#""..." n=0\#n"..." n=0\#n"[...]" n=0\#n"[...]" n=0\#n"..." n=0\#n"#),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; say @a; say "n=$n"; put @a; say "n=$n""#,
			"[...]\nn=0\n...\nn=0\n"),
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $x = @a[1]; say @a.join(",").raku, " n=$n"; say @a.gist.raku, " n=$n"; say @a.raku.raku, " n=$n""#,
			#""1,2,..." n=2\#n"[...]" n=2\#n"[...]" n=2\#n"#),
		// The "..." stays until the source has said it is at its end.
		PrintedCase(
			#"my $n = 0; my @a = gather { for 1..5 { $n++; take $_ } }.lazy; my $x = @a[4]; say @a.join(",").raku, " n=$n ", @a.is-lazy; $x = @a[5]; say @a.is-lazy, " ", @a.join(",").raku"#,
			#""1,2,3,4,5,..." n=5 True\#nFalse "1,2,3,4,5"\#n"#),
		// A lazy sequence is "..." at once, and only `raku` computes it, up to 101 values.
		// (a sequence can be read once, so each form has a program of its own)
		PrintedCase(
			#"my $n = 0; my $q = gather { for 1..5 { $n++; take $_ } }.lazy; say $q.join(",").raku, " n=$n""#,
			#""..." n=0\#n"#),
		PrintedCase(
			#"my $n = 0; my $q = gather { for 1..5 { $n++; take $_ } }.lazy; say $q.Str.raku, " n=$n""#,
			#""..." n=0\#n"#),
		PrintedCase(
			#"my $n = 0; my $q = gather { for 1..5 { $n++; take $_ } }.lazy; say $q.gist.raku, " n=$n""#,
			#""(...)" n=0\#n"#),
		PrintedCase(
			#"my $n = 0; my \q = gather { for 1..5 { $n++; take $_ } }.lazy; my $s = q.raku; say $s.raku, " n=$n""#,
			#""(1, 2, 3, 4, 5).lazy.Seq" n=5\#n"#),
		PrintedCase(
			#"my $n = 0; my $q = gather { for 1..200 { $n++; take $_ } }.lazy; my $s = $q.raku; say $s.chars, " ", $s.substr(*-30).raku, " n=$n""#,
			#"407 " 97, 98, 99, 100...).lazy.Seq)" n=101\#n"#),
		// A list with a part that is not computed gives the whole text.
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; say $l.join(",").raku, " n=$n""#,
			#""1,2,3,4,5" n=5\#n"#),
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; say $l.gist.raku, " n=$n""#,
			#""(1 2 3 4 5)" n=5\#n"#),
		PrintedCase(
			#"my $n = 0; my $l = gather { for 1..5 { $n++; take $_ } }.List; say $l.raku.raku, " n=$n""#,
			#""\$(1, 2, 3, 4, 5)" n=5\#n"#),
		// A lazy list made from a lazy sequence is lazy, whatever its type says.
		PrintedCase(
			#"my $n = 0; my @a := (gather { for 1..5 { $n++; take $_ } }.lazy).List; say @a.^name, " ", @a.is-lazy; say @a.gist.raku, " n=$n"; say @a.join(",").raku, " n=$n"; say @a.raku.raku, " n=$n""#,
			#"List True\#n"(...)" n=0\#n"..." n=0\#n"(1, 2, 3, 4, 5).lazy" n=5\#n"#),
		// Sources without an end.
		PrintedCase(
			#"my @a = 1..*; say @a.gist.raku; say @a.Str.raku; say @a.join(",").raku; say @a.raku.raku"#,
			#""[...]"\#n"..."\#n"..."\#n"[...]"\#n"#),
		PrintedCase(
			#"my @a = 1..*; my $x = @a[2]; say @a.gist.raku; say @a.join(",").raku; say @a.raku.raku"#,
			#""[...]"\#n"1,2,3,..."\#n"[...]"\#n"#),
		PrintedCase(
			#"say (1..*).gist.raku; say (1..*).Str.raku; say (1..*).raku.raku"#,
			#""1..Inf"\#n"1..*"\#n"1..Inf"\#n"#),
		PrintedCase(
			#"say (1...*).gist.raku; say (1...*).Str.raku; say (1...*).join(",").raku"#,
			#""(...)"\#n"..."\#n"..."\#n"#),
		PrintedCase(
			#"say (1..*).list.gist.raku; say (1..*).list.raku.substr(*-12).raku"#,
			#""(...)"\#n"100...).lazy"\#n"#),
		PrintedCase(
			#"my @a = 1..150; say @a.gist.substr(*-12).raku; say @a.List.gist.substr(*-12).raku; say @a.Seq.gist.substr(*-12).raku"#,
			#"" 99 100 ...]"\#n" 99 100 ...)"\#n" 99 100 ...)"\#n"#),
		PrintedCase(
			#"my @a = lazy 1..150; say @a.raku.raku"#,
			#""[...]"\#n"#),
		PrintedCase(
			#"say { @_.gist; "passed" }(1..Inf)"#,
			"passed\n"),
	]

	@Test("join, Str, gist and raku of a lazy list take only what is computed", arguments: LazyJoinAndGistProgramTests.cases)
	func texts(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: map, grep and eager over sources")
struct LazyMapAndEagerProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $l = (1..5).lazy.map(* + 1); say $l.is-lazy; say $l.eager.raku", "True\n(2, 3, 4, 5, 6)\n"),
		PrintedCase("my $l = (1..5).lazy.grep(* > 2); say $l.is-lazy; say $l.eager.raku", "True\n(3, 4, 5)\n"),
		PrintedCase("my $l = (1..5).map(* + 1); say $l.is-lazy; say $l.elems", "False\n5\n"),
		PrintedCase("my $l = (1..*).map(* + 1); say $l.is-lazy; say $l[^3]; say $l.elems.^name", "True\n(2 3 4)\nFailure\n"),
		PrintedCase("my $l = (1..*).grep(* %% 2); say $l.is-lazy; say $l[^3]", "True\n(2 4 6)\n"),
		PrintedCase(
			"my @a = 1, 2, 3; say (eager @a.map(* * 2)).raku; say (eager 1..3).raku; say (eager gather { take 1; take 2 }).raku",
			"(2, 4, 6)\n(1, 2, 3)\n(1, 2)\n"),
		PrintedCase(
			"my $c = 0; my $v = eager for ^3 { $c++; $_ * 2 }; say $v.^name, \" \", $v.raku, \" c=$c\"",
			"List $(0, 2, 4) c=3\n"),
		PrintedCase(
			"my $c = 0; my $v = eager gather { $c++; take 1; take 2 }; say $v.^name, \" \", $v.raku, \" c=$c\"",
			"List $(1, 2) c=1\n"),
		PrintedCase(
			"my $c = 0; my $v = eager while $c < 3 { $c++ }; say $v.^name, \" \", $v.raku",
			"List $(0, 1, 2)\n"),
		PrintedCase("my $v = eager 1, 2, 3; say $v.^name, \" \", $v.raku", "List $(1, 2, 3)\n"),
		PrintedCase("my @a = eager (1..3).map(* * 2); say @a.^name, \" \", @a.raku", "Array [2, 4, 6]\n"),
		PrintedCase("my $v = eager Nil; say $v.raku", "$(Nil,)\n"),
		PrintedCase("my $v = eager $(1, 2); say $v.raku", "$(1, 2)\n"),
		PrintedCase("my $v = eager [1, 2]; say $v.^name, \" \", $v.raku", "Array $[1, 2]\n"),
		PrintedCase("say 5.eager.raku; say (eager 5).raku; say (eager do { 5 }).raku", "(5,)\n(5,)\n(5,)\n"),
	]

	@Test("map and grep keep the laziness of their source, and eager computes a source that ends", arguments: LazyMapAndEagerProgramTests.cases)
	func mapAndEager(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

/// What the language does not do: it hangs. This program stops with an error
/// that says what is asked, as the notes on the deviations from the reference
/// say. The class and the texts follow `X::Cannot::Lazy` of the language.
@Suite("Programs: eager on a source without an end")
struct EagerWithoutEndProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"try { (1..*).eager }; say $!.^name; say $!.message; say $!.action",
			"X::Cannot::Lazy\nCannot .eager a lazy list\n.eager\n"),
		PrintedCase("try { eager 1..* }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("try { (1..Inf).eager }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("try { (1...*).eager }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("try { (1..*).list.eager }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("my @a = 1..*; try { @a.eager }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("try { (1..*).map(* + 1).eager }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("try { my %h = 1..* }; say $!.^name; say $!.action; say $!.what", "X::Cannot::Lazy\ninitialize\nHash\n"),
		PrintedCase("try { ({1} xx *).eager }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("try { 1.roll(*).eager }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("try { ((1..*) X (1, 2)).eager }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase(
			"say ((1..*) X (1, 2)).is-lazy; say (1.roll(*)).is-lazy; say ({1} xx *).is-lazy",
			"True\nTrue\nTrue\n"),
	]

	@Test("eager and what counts to the end refuse a source that has none", arguments: EagerWithoutEndProgramTests.cases)
	func refused(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
