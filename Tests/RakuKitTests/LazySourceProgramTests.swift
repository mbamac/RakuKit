// Which list functions refuse a lazy list, which stay lazy over an endless
// source, and that a used up `Seq` cannot be grouped a second time, run as
// whole programs through the public API. An endless source is always read by
// a bounded part.
//
// Expected values come from running the language. Some differ on purpose:
// `combinations` and `produce` with a right associative operator refuse with
// `X::Cannot::Lazy`, and so do `pick` and `roll` on an endless range and
// `deepmap`, `duckmap` and `minpairs` on an endless source, which would
// otherwise never end.

import RakuKit
import Testing

@Suite("Programs: functions that refuse a lazy list")
struct LazyRefusalProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $f = (1,2).lazy.classify(* + 1); say $f.^name; say $f.exception.^name; say $f.exception.action; say $f.exception.what; $f.so"#, "Failure\nX::Cannot::Lazy\nclassify\nHash[Mu,Mu,Any]\n"),
		PrintedCase(#"my $f = (1,2).lazy.categorize(* + 1); say $f.exception.action; say $f.exception.what; $f.so"#, ".categorize\nHash[Mu,Mu,Any]\n"),
		PrintedCase(#"my %h; my $f = (1,2).lazy.classify(* + 1, :into(%h)); say $f.exception.what; $f.so"#, "Hash\n"),
		PrintedCase(#"my %h; my $f = %h.classify-list(* + 1, (1,2).lazy); say $f.exception.action; say $f.exception.what; $f.so"#, "classify\nHash\n"),
		PrintedCase(#"my $f = BagHash.new.categorize-list(* + 1, (1,2).lazy); say $f.exception.action; say $f.exception.what; $f.so"#, "categorize\nBagHash\n"),
		PrintedCase(#"my $f = MixHash.new.classify-list(* + 1, (1,2).lazy); say $f.exception.action; say $f.exception.what; $f.so"#, "classify\nMixHash\n"),
		PrintedCase(#"my $f = (1..*).classify(* + 1); say $f.exception.^name; $f.so"#, "X::Cannot::Lazy\n"),
		PrintedCase(#"my $f = (1,2).lazy.pick; say $f.^name; say $f.exception.action; say $f.exception.what; $f.so"#, "Failure\n.pick from\nList\n"),
		PrintedCase(#"my $f = (1,2).lazy.pick(*); say $f.exception.action; $f.so; my $g = (1,2).lazy.pick(2); say $g.exception.action; $g.so"#, ".pick from\n.pick from\n"),
		PrintedCase(#"my @a = (1,2).lazy; my $f = @a.pick; say $f.exception.what; $f.so"#, "Array\n"),
		PrintedCase(#"my $f = (1,2).lazy.roll; say $f.^name; say $f.exception.action; $f.so"#, "Failure\n.roll from\n"),
		PrintedCase(#"my $f = (1,2).lazy.roll(*); say $f.exception.action; $f.so"#, ".roll from\n"),
		PrintedCase(#"try { (1,2).lazy.roll(2) }; say $!.^name; say $!.action"#, "X::Cannot::Lazy\n.roll from\n"),
		PrintedCase(#"try { (1,2).lazy.min }; say $!.^name; say $!.action; try { (1,2).lazy.max }; say $!.action"#, "X::Cannot::Lazy\n.min\n.max\n"),
		PrintedCase(#"try { (1,2).lazy.minmax }; say $!.action; try { minmax((1,2).lazy) }; say $!.action"#, ".minmax\n.minmax\n"),
		PrintedCase(#"try { (1,2).lazy.min(-*) }; say $!.^name"#, "X::Cannot::Lazy\n"),
		PrintedCase(#"try { (1..*).min(:by(-*)) }; say $!.^name; try { minmax(1..*) }; say $!.^name"#, "X::Cannot::Lazy\nX::Cannot::Lazy\n"),
		PrintedCase(#"try { (1,2).lazy.combinations(2) }; say $!.^name; say $!.action"#, "X::Cannot::Lazy\n.elems\n"),
		PrintedCase(#"try { (1,2).lazy.permutations }; say $!.^name; say $!.action"#, "X::Cannot::Lazy\n.elems\n"),
		PrintedCase(#"try { (1,2).lazy.combinations }; say $!.^name; try { (1,2).lazy.combinations(1..2) }; say $!.^name"#, "X::Cannot::Lazy\nX::Cannot::Lazy\n"),
		PrintedCase(#"try { (1,2).lazy.reduce(&[**]) }; say $!.^name; say $!.action"#, "X::Cannot::Lazy\n.elems\n"),
		PrintedCase(#"try { (1,2).lazy.produce(&[**]) }; say $!.^name"#, "X::Cannot::Lazy\n"),
		PrintedCase(#"try { (1..*).pick.sink }; say $!.^name; try { (1..*).roll.sink }; say $!.^name"#, "X::Cannot::Lazy\nX::Cannot::Lazy\n"),
		PrintedCase(#"try { (1..*).pick(2).sink }; say $!.^name; try { (1..*).roll(2).sink }; say $!.^name"#, "X::Cannot::Lazy\nX::Cannot::Lazy\n"),
		PrintedCase(#"try { (1,2).lazy.are }; say $!.^name; say $!.action.raku"#, "X::Cannot::Lazy\n(\"infer\", \"type\", \"on\")\n"),
		PrintedCase(#"try { (1..*).deepmap(* + 1) }; say $!.^name"#, "X::Cannot::Lazy\n"),
		PrintedCase(#"try { (1..*).duckmap(* + 1) }; say $!.^name"#, "X::Cannot::Lazy\n"),
		PrintedCase(#"try { (1..*).minpairs }; say $!.^name"#, "X::Cannot::Lazy\n"),
		PrintedCase(#"my $f = (1,2).lazy.nodemap(* + 1); say $f.exception.action; $f.so"#, "nodemap\n"),
	]

	@Test("the refusal is a Failure or an exception with the action in it", arguments: LazyRefusalProgramTests.cases)
	func refusal(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: functions over an endless source")
struct EndlessSourceProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1..*).produce(&[+]).head(3).raku; say (1..*).produce(&[+]).is-lazy"#, "(1, 3, 6).Seq\nTrue\n"),
		PrintedCase(#"say (1..*).produce(&[,]).head(3).raku"#, "((1,), (1, 2), (1, 2, 3)).Seq\n"),
		PrintedCase(#"say (1..*).produce({ $^a + $^b * $^c }).head(2).raku"#, "(1, 7).Seq\n"),
		PrintedCase(#"say (1..*).repeated.is-lazy; say (1..*).rotor(1, 2).head(3).raku"#, "True\n((1,), (2, 3), (4,)).Seq\n"),
		PrintedCase(#"say zip(1..*, <a b>).raku; say (1..*).lazy.batch(2).is-lazy"#, "((1, \"a\"), (2, \"b\")).Seq\nTrue\n"),
		PrintedCase(#"say zip(1..*, 2..*).head(3).raku; say zip(1..*, 2..*).is-lazy; say zip(1..*, <a b>).is-lazy"#, "((1, 2), (2, 3), (3, 4)).Seq\nTrue\nFalse\n"),
		PrintedCase(#"say zip(1..*, 2..*, :with(&[+])).head(3).raku"#, "(3, 5, 7).Seq\n"),
		PrintedCase(#"say cross(1..*, <a b>).head(3).raku; say cross(1..*, <a b>).is-lazy"#, "((1, \"a\"), (1, \"b\"), (2, \"a\")).Seq\nTrue\n"),
		PrintedCase(#"say cross(<a b>, 1..*).head(3).raku; say cross(<a b>, 1..*).is-lazy"#, "((\"a\", 1), (\"a\", 2), (\"a\", 3)).Seq\nTrue\n"),
		PrintedCase(#"say (1..*).pairup.head(2).raku; say (1..*).pairup.is-lazy"#, "(1 => 2, 3 => 4).Seq\nFalse\n"),
		PrintedCase(#"say (1..*).min; say (1..*).max; say (1..*).minmax.raku"#, "1\nInf\n(1, Inf)\n"),
		PrintedCase(#"say (7,7).roll(*).head(2).raku; say (7,7).pick(**).head(3).raku; say (7,7).pick(**).is-lazy"#, "(7, 7).Seq\n(7, 7, 7).Seq\nTrue\n"),
	]

	@Test("these stay lazy and give what is asked for", arguments: EndlessSourceProgramTests.cases)
	func endless(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: grouping a used up Seq")
struct ConsumedSeqGroupingProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $s = (1,2,3).map(* + 0); $s.classify(* %% 2); try { $s.classify(* %% 2) }; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my $s = (1,2,3).map(* + 0); $s.categorize(* %% 2); try { $s.categorize(* %% 2) }; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my $s = (1,2,3).map(* + 0); $s.rotor(2).eager; try { $s.rotor(2).eager }; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my $s = (1,2,3).map(* + 0); $s.batch(2).eager; try { $s.batch(2).eager }; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my $s = (1,2,3).map(* + 0); $s.unique.eager; try { $s.unique.eager }; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my $s = (1,2,3).map(* + 0); $s.squish.eager; try { $s.squish.eager }; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my $s = (1,2,3).map(* + 0); $s.repeated.eager; try { $s.repeated.eager }; say $!.^name"#, "X::Seq::Consumed\n"),
		PrintedCase(#"my $s = (1,2,3).map(* + 0); $s.toggle(* < 9).eager; try { $s.toggle(* < 9).eager }; say $!.^name"#, "X::Seq::Consumed\n"),
	]

	@Test("the second reader of the Seq fails", arguments: ConsumedSeqGroupingProgramTests.cases)
	func consumed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
