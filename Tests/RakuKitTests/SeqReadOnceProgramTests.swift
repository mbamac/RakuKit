// A `Seq` hands its values to one reader: the second reader gets
// `X::Seq::Consumed`, unless the first one only looked (`.cache`, an index,
// the text of the values, the number of elements), and the forms that give
// a `Seq` back (`.raku`, `eqv`, `any(s)`), run as whole programs through the
// public API.
//
// Expected values come from running the language. The one exception is the
// iterator of a numeric range, whose length the language does not tell: the
// expected values of those programs are the number of values in the range.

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

@Suite("Programs: a Seq refuses a second reader")
struct SeqSecondReaderProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $s = (1,2,3).map(*+1); $s.list; try $s.list; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my \s = (1,2,3).map(*+0); s.list; say s.raku"#, "Seq.new()\n"),
		PrintedCase(#"my \s = (1,2,3).map(*+0); s.list; try s.Str; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my $s = (1,2,3).map(*+0); $s.sink; try $s.list; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"try Seq.new().list; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(
			#"my $s = (1,2).map(*+0); $s.list; try $s.list; say $!.message"#,
			"The iterator of this Seq is already in use/consumed by another Seq (you\nmight solve this by adding .cache on usages of the Seq, or by assigning\nthe Seq into an array)\n"
		),
		PrintedCase(#"my \q = (1,3,2).map(*+0); q.join; try q.cache; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my \s = (1,2,3).map(*+0); s.any; try s.list; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my \s = (1,2,3).map(*+0); s.list; try any(s); say $!.^name"#, "X::Seq::Consumed\n"),
		// What `skip`, `map` and `grep` are called on is theirs from the call on
		PrintedCase(#"my $s = (1,2,3).map(*+1); my $k = $s.skip; try @$s; say $!.^name; say @$k"#, "X::Seq::Consumed\n(3 4)\n"),
		PrintedCase(#"my $s = (1,2,3).map(*+1); my $m = $s.map(*+1); try @$s; say $!.^name; say @$m"#, "X::Seq::Consumed\n(3 4 5)\n"),
		PrintedCase(#"my $s = (1,2,3).map(*+1); my $m = $s.grep(* > 2); try @$s; say $!.^name; say @$m"#, "X::Seq::Consumed\n(3 4)\n"),
	]

	@Test("the second reader of a Seq fails", arguments: SeqSecondReaderProgramTests.cases)
	func secondReader(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: a Seq that was only looked at stays readable")
struct SeqKeptProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $s = (1,2,3).map(*+1); say $s.cache; say $s.cache; say $s.list; say $s.eager"#, "(2 3 4)\n(2 3 4)\n(2 3 4)\n(2 3 4)\n"),
		PrintedCase(#"my $s = (1,2,3).map(*+1); say $s.elems; say $s.elems; say $s.cache"#, "3\n3\n(2 3 4)\n"),
		PrintedCase(
			#"my \s = (1,2,3).map(*+0); say s.Str; say s.gist; say s.raku; say ?s; say +s; say s.list"#,
			"1 2 3\n(1 2 3)\n(1, 2, 3).Seq\nTrue\n3\n(1 2 3)\n"),
		PrintedCase(#"my $s = (1,2,3).map(*+0); $s.sink; $s.sink; say "ok""#, "ok\n"),
		PrintedCase(#"my $s = (1,2,3).map(*+0); say @$s; say @$s"#, "(1 2 3)\n(1 2 3)\n"),
		PrintedCase(#"my $s = (1,2,3).map(*+0); .say for @$s; .say for @$s"#, "1\n2\n3\n1\n2\n3\n"),
		PrintedCase(#"my \s = (1,2,3).map(*+0); say s eq "1 2 3"; say ~s; say ~s"#, "True\n1 2 3\n1 2 3\n"),
		PrintedCase(#"my $s = (1,2,3).map(*+0); sub f(@a) { @a.elems }; say f($s); say f($s)"#, "3\n3\n"),
		PrintedCase(#"my $s = (1,2,3).map(*+0); sub f(*@a) { @a.elems }; say f($s); say f($s)"#, "1\n1\n"),
		PrintedCase(#"my $s := (1..3).Seq; $s.cache; say @$s; say @$s"#, "(1 2 3)\n(1 2 3)\n"),
		PrintedCase(#"my \q = (1,3,2).map(*+0); say join(',', q); say q.cache"#, "1,3,2\n(1 3 2)\n"),
		PrintedCase(#"my \q = (1,3,2).map(*+0); say sort(q); say q.cache"#, "(1 2 3)\n(1 3 2)\n"),
		PrintedCase(#"my \q = (1,3,2).map(*+0); say reverse(q); say q.cache"#, "(2 3 1)\n(1 3 2)\n"),
		PrintedCase(#"my \q = (1,3,2).map(*+0); say elems(q); say q.cache"#, "3\n(1 3 2)\n"),
		PrintedCase(#"my \q = (1,3,2).map(*+0); say rotate(q, 1); say q.cache"#, "(3 2 1)\n(1 3 2)\n"),
		PrintedCase(#"my \q = (1,3,2).map(*+0); say q.fmt('%d'); say q.cache"#, "1 3 2\n(1 3 2)\n"),
		PrintedCase(#"my \q = (1,3,2).map(*+0); say sort(q).Str ~ q.sort.Str"#, "1 2 31 2 3\n"),
		PrintedCase(#"my \s = (1,2,3).map(*+0); say s >>+>> 1; say s >>+>> 1; say s.list"#, "(2 3 4)\n(2 3 4)\n(1 2 3)\n"),
		PrintedCase(#"my @a = (1,2,3).map(*+1); say @a; my $s = (1,2).map(*+1); my @b = $s; say @b; say @b"#, "[2 3 4]\n[(2 3)]\n[(2 3)]\n"),
		PrintedCase(#"say (1,2).map(*+0) (<) set(1,2,3)"#, "True\n"),
		PrintedCase(#"my \s = (1,2,3).map(*+1); say s.raku; say s.raku"#, "(2, 3, 4).Seq\n(2, 3, 4).Seq\n"),
	]

	@Test("a Seq that was only looked at can be read again", arguments: SeqKeptProgramTests.cases)
	func kept(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: .lazy takes its Seq when the result is read")
struct SeqLazyClaimProgramTests {
	static let cases: [PrintedCase] = [
		// Making the lazy Seq leaves the source free
		PrintedCase(#"my $s = (1..5).Seq; my $t = $s.lazy; say $s.is-lazy; say $s.list"#, "False\n(1 2 3 4 5)\n"),
		PrintedCase(
			#"my $s = (1..5).map(* + 1); my $t = $s.lazy; say $s.is-lazy; say $s.list; say $t.is-lazy"#,
			"False\n(2 3 4 5 6)\nTrue\n"),
		PrintedCase(#"my $s = (1..3).map(* + 1); my $t = $s.lazy; my @a = $t; say $s.list"#, "(2 3 4)\n"),
		PrintedCase(
			#"my $s = (1..3).map({ say "pull $_"; $_ }); my $t = $s.lazy; say "made"; say $t.eager"#,
			"made\npull 1\npull 2\npull 3\n(1 2 3)\n"),
		// The source was read first, so reading the result fails, each time
		PrintedCase(
			#"my $s = (1..3).map(* + 1); my $t = $s.lazy; say $s.list; try $t.eager; say $!.^name; try $t.eager; say $!.^name"#,
			"(2 3 4)\nX::Seq::Consumed\nX::Seq::Consumed\n"),
		PrintedCase(
			#"my $s = (1..3).map(* + 1); my $t = $s.lazy; say $s.list; my $l = $t.list; say "kept"; try $l.eager; say $!.^name"#,
			"(2 3 4)\nkept\nX::Seq::Consumed\n"),
		// A source that was only looked at serves both
		PrintedCase(#"my $s = (1..3).map(* + 1); my $t = $s.lazy; say $s.cache; say $t.eager; say $s.list"#, "(2 3 4)\n(2 3 4)\n(2 3 4)\n"),
		PrintedCase(#"my $s = (1..3).map(* + 1); my $t = $s.lazy; say $s[1]; say $t.eager"#, "3\n(2 3 4)\n"),
		// Reading the result, even one value, takes the source
		PrintedCase(
			#"my $s = (1..3).map(* + 1); my $t = $s.lazy; say $t.eager; try $s.list; say $!.^name; try $s.is-lazy; say $!.^name"#,
			"(2 3 4)\nX::Seq::Consumed\nX::Seq::Consumed\n"),
		PrintedCase(
			#"my $s = (1..3).map(* + 1); my $t = $s.lazy; say $t[0]; try $s.list; say $!.^name; say $t[1]"#,
			"2\nX::Seq::Consumed\n3\n"),
		// A source already consumed: the call succeeds, reading the result fails
		PrintedCase(
			#"my $s = (1..3).map(* + 1); $s.list; my $t = $s.lazy; say "made"; try $t.eager; say $!.^name"#,
			"made\nX::Seq::Consumed\n"),
		PrintedCase(
			#"my $s = (1..3).Seq; $s.list; my $t = $s.lazy; say $t.is-lazy; try $t.eager; say $!.^name"#,
			"True\nX::Seq::Consumed\n"),
		// In sink context the result is read
		PrintedCase(
			#"my $s = (1..3).map({ say "pull $_"; $_ }); $s.lazy; say "after"; try $s.list; say $!.^name"#,
			"pull 1\npull 2\npull 3\nafter\nX::Seq::Consumed\n"),
		PrintedCase(#"my $s = (1..3).Seq; $s.lazy; try $s.list; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my $s = (1..3).map(* + 1); $s.lazy.sink; try $s.list; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my $s = (1..3).map(* + 1); $s.list; try { $s.lazy; say "no throw" }; say $!.^name"#, "X::Seq::Consumed\n"),
	]

	@Test(".lazy leaves the Seq free until the result is read", arguments: SeqLazyClaimProgramTests.cases)
	func lazyClaim(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: junctions made of a Seq")
struct SeqJunctionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my \s = (1,2,3).map(*+0); say so 2 == any(s); say so 2 == any(s); say s.cache"#, "True\nTrue\n(1 2 3)\n"),
		PrintedCase(
			#"my \s = (1,2,3).map(*+0); say so 2 == all(s); say so 2 == one(s); say so 2 == none(s); say s.cache"#,
			"False\nTrue\nFalse\n(1 2 3)\n"),
		PrintedCase(#"my $s = (1,2,3).Seq; say any($s); say $s"#, "any(1, 2, 3)\n(1 2 3)\n"),
		PrintedCase(#"my @a = 1,2,3; say any($@a); say any($(1,2)); say any($[1,2]); say any(1, $(2,3)); say any(5)"#, "any(1, 2, 3)\nany(1, 2)\nany(1, 2)\nany(1, (2 3))\nany(5)\n"),
		PrintedCase(#"say (1, any(1,2)) eqv (1, any(1,2))"#, "True\n"),
		PrintedCase(#"say ((any(1,-1),) eqv (any(1,-1),))"#, "True\n"),
		PrintedCase(#"say ((all(1,2),) eqv (1,))"#, "False\n"),
		PrintedCase(#"say ((none(1,2),) eqv (3,))"#, "True\n"),
		PrintedCase(#"say ((one(1,1),) eqv (1,))"#, "False\n"),
		PrintedCase(#"say ((all(1,2),) eqv (any(1,2),))"#, "True\n"),
		PrintedCase(#"say ((1, any(1,2)) eqv (1, 3))"#, "False\n"),
		PrintedCase(#"say ([any(1,2)] eqv [any(1,2)])"#, "True\n"),
	]

	@Test("junction procedures leave a Seq readable", arguments: SeqJunctionProgramTests.cases)
	func junctions(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: Seq.new")
struct SeqNewProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"try Seq.new(42); say $!.^name"#, "X::Multi::NoMatch\n"),
		PrintedCase(
			#"try Seq.new(42); say $!.message"#,
			"Cannot resolve caller new(Seq:U: Int:D); none of these signatures matches:\n    (Seq $:: Iterator:D $iter, *%_)\n    (Seq $:: *%_)\n"
		),
		PrintedCase(#"try Seq.new((1,2)); say $!.^name"#, "X::Multi::NoMatch\n"),
		PrintedCase(#"try Seq.new(1, 2); say $!.^name"#, "X::Multi::NoMatch\n"),
		PrintedCase(#"try Seq.new(1..3); say $!.^name"#, "X::Multi::NoMatch\n"),
		PrintedCase(#"say Seq.new((1..3).iterator)"#, "(1 2 3)\n"),
	]

	@Test("Seq.new takes an iterator and nothing else", arguments: SeqNewProgramTests.cases)
	func seqNew(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: the forms of a Seq in a list")
struct SeqInContainerFormProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $s = (1,2,3).map(*+1); say (1, $s).raku"#, "(1, $((2, 3, 4).Seq))\n"),
		PrintedCase(#"say (1, $((2,3).Seq)).raku"#, "(1, $((2, 3).Seq))\n"),
		PrintedCase(#"my $s = (2,3).Seq; say (1, $s).raku"#, "(1, $((2, 3).Seq))\n"),
		PrintedCase(#"say {:a($((1, 2).Seq))}.raku"#, "{:a($((1, 2).Seq))}\n"),
		PrintedCase(#"say (1, $((2,3).Seq)).flat.raku"#, "(1, $((2, 3).Seq)).Seq\n"),
		PrintedCase(#"say (1, $(2,3)).lazy.raku"#, "(1, $(2, 3)).lazy.Seq\n"),
		PrintedCase(#"say (1, $(Seq)).raku"#, "(1, Seq)\n"),
		PrintedCase(#"say (1, $(().Seq)).raku"#, "(1, $(().Seq))\n"),
		PrintedCase(#"my $s = (2,3).Seq; say [1, $s].raku"#, "[1, (2, 3).Seq]\n"),
		PrintedCase(#"say (1,2,3).Seq.raku; say ().Seq.raku"#, "(1, 2, 3).Seq\n().Seq\n"),
		PrintedCase(#"say 42.Seq.raku; say Int.Seq.raku"#, "(42,).Seq\n(Int,).Seq\n"),
	]

	@Test("a Seq inside a container is written with the container", arguments: SeqInContainerFormProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: a block in a string is not a sink")
struct InterpolationSinkProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @t = (a => (1,2).map(*+1)),; "{.key}" for @t; say @t[0].value"#, "(2 3)\n"),
		PrintedCase(#"my @t = (a => (1,2).map(*+1)),; say "{.key}" for @t; say @t[0].value"#, "a\n(2 3)\n"),
		PrintedCase(#"my $s = (1,2).map(*+1); my $x = "{$s.WHAT.^name}" for 1; say $s"#, "(2 3)\n"),
		PrintedCase(#"my @t = (a => (1,2).map(*+1)),; for @t { if "{.key}" eq 'a' { say "yes" } }; say @t[0].value"#, "yes\n(2 3)\n"),
	]

	@Test("the value of a block in a string is not sunk", arguments: InterpolationSinkProgramTests.cases)
	func interpolation(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: eager and the length of an iterator")
struct EagerAndCountProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (^Inf).grep({ last if $_ > 5; True }).eager"#, "(0 1 2 3 4 5)\n"),
		PrintedCase(#"say (^Inf).map({ last if $_ > 2; $_ }).eager"#, "(0 1 2)\n"),
		PrintedCase(#"say (^Inf).grep({ last if $_ > 5; True }).is-lazy"#, "True\n"),
		PrintedCase(#"say (^5).iterator.count-only; say (^5).iterator.bool-only"#, "5\nTrue\n"),
		PrintedCase(#"my $i = (1..5).iterator; $i.pull-one; $i.pull-one; say $i.count-only"#, "3\n"),
		PrintedCase(#"say ('d'..'g').iterator.count-only"#, "4\n"),
		PrintedCase(#"my $i = ('d'..'g').iterator; $i.pull-one; $i.pull-one; say $i.count-only"#, "2\n"),
		PrintedCase(#"say (1,2,3).iterator.count-only; say (1,2,3).iterator.bool-only"#, "3\nTrue\n"),
		PrintedCase(#"say (1..5).iterator ~~ PredictiveIterator; say (1..5).iterator.does(Iterator)"#, "True\nTrue\n"),
		PrintedCase(#"my @a = 1,2; say @a.iterator ~~ PredictiveIterator"#, "False\n"),
		PrintedCase(#"say 42.iterator.count-only; say Mu.iterator.count-only"#, "1\n1\n"),
		PrintedCase(#"say (42 xx 2**70).iterator.count-only; say (42 xx 2**70).iterator.bool-only"#, "1180591620717411303424\nTrue\n"),
		PrintedCase(#"say (42 xx 2**31).is-lazy; say (42 xx 2**25).elems"#, "True\n33554432\n"),
		PrintedCase(#"say (Nil xx *)[^2]"#, "(Nil Nil)\n"),
		PrintedCase(#"say (42 xx Inf).iterator.can('count-only').so"#, "False\n"),
		PrintedCase(#"my $i = (42 xx 5).iterator; $i.sink-all; say $i.pull-one === IterationEnd"#, "True\n"),
		PrintedCase(#"say (1,2,3).Seq.elems; say (1,2,3).Seq.Numeric; say (1,2,3).Seq.Bool; say ().Seq.Bool"#, "3\n3\nTrue\nFalse\n"),
		PrintedCase(#"say (1,2,3).Seq.tail(2); say (1..10).Seq.head(3)"#, "(2 3)\n(1 2 3)\n"),
	]

	@Test("eager runs a producer that says last; iterators tell their length", arguments: EagerAndCountProgramTests.cases)
	func eagerAndCount(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: the length of the iterator of a numeric range")
struct NumericRangeCountProgramTests {
	// The language itself has no `count-only` on these; the expected value is
	// the number of values in the range.
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (-1.5.Num..^3).iterator.count-only"#, "5\n"),
		PrintedCase(#"say (-1.5..^3).iterator.count-only"#, "5\n"),
		PrintedCase(#"say (-1.5.Num^..3).iterator.count-only"#, "4\n"),
	]

	@Test("a range of Num and Rat counts its values without producing them", arguments: NumericRangeCountProgramTests.cases)
	func numericRange(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: a junction as an iterator")
struct JunctionIteratorProgramTests {
	@Test("the iterator of a junction is asked without a failure")
	func junctionIterator() throws {
		try expectPrinted(PrintedCase(#"say (1|2).iterator.^name.chars > 0"#, "True\n"))
	}
}
