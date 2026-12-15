// Lists with a part that is not computed yet: `|` of a lazy source as an
// operand of the comma, the text of such lists, `:exists` on them, `.list` of
// an endless range, the iterator protocol and the refusals of `Nil`.
//
// Expected values come from running the language, not from the code under
// test: each program is a line of `round-b.txt` or `round-b2.txt` in
// `t/agents/test-writer/e22/`, run one process per line with a time limit
// in both front-ends (the default one is followed).

import RakuKit
import Testing

private let firstHundred = (0..<100).map { String($0) }.joined(separator: " ")

@Suite("Programs: the text of lists that are not whole")
struct LazyListPartTextProgramTests {
	static let cases: [PrintedCase] = [
		// Inside a part that is lazy the text stops at once, in front of one it shows a hundred elements
		PrintedCase("my @a = lazy 1..*; say @a.gist", "[...]\n"),
		PrintedCase("say (0, |(1..*)).gist", "(\(firstHundred) ...)\n"),
		PrintedCase("say lazy 1..3", "(...)\n"),
		PrintedCase("my $l = (1..*).list; say $l.gist; say $l[2]; say $l.is-lazy", "(...)\n3\nTrue\n"),
	]

	@Test("the text of a list says where the elements that are not computed begin", arguments: LazyListPartTextProgramTests.cases)
	func texts(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a slip of a source that is not computed, in a comma list")
struct SlipPartProgramTests {
	static let cases: [PrintedCase] = [
		// The list is not counted when it is made; the count is known when asked
		PrintedCase("my $l = gather { take 1; take 2 }; my $m = (0, |$l); say $m.is-lazy; say $m.elems", "False\n3\n"),
		PrintedCase("my $l = (0, |gather { take 1; take 2 }); say $l.is-lazy; say $l[1]:exists; say $l[9]:exists", "False\nTrue\nFalse\n"),
		PrintedCase("my $l = gather { take $_ for 1..5 }.list; say $l[1]:exists; say $l[7]:exists", "True\nFalse\n"),
		PrintedCase("say (1, (2, 3), 4).flat.raku", "(1, 2, 3, 4).Seq\n"),
	]

	@Test("a slip of a source not computed yet is made into a part, not counted", arguments: SlipPartProgramTests.cases)
	func slipParts(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the iterator protocol")
struct IteratorProtocolProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my $i = (1, 2, 3).iterator; say $i.pull-one; say $i.pull-one; say $i.pull-one; say $i.pull-one =:= IterationEnd",
			"1\n2\n3\nTrue\n"),
		PrintedCase("my @a; (1..5).iterator.push-all(@a); say @a", "[1 2 3 4 5]\n"),
		PrintedCase("my @a; my $i = (1..5).iterator; $i.push-exactly(@a, 2); say @a; say $i.pull-one", "[1 2]\n3\n"),
		PrintedCase("my $i = (1, 2, 3).iterator; say $i.skip-one; say $i.pull-one", "1\n2\n"),
		PrintedCase("my $i = (1..*).iterator; say $i.is-lazy; say $i.pull-one", "True\n1\n"),
	]

	@Test("an iterator hands out values and tells the end", arguments: IteratorProtocolProgramTests.cases)
	func iterators(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: Nil as a list")
struct NilListProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say Nil.[2].raku; say Nil.[0].[2].[4].raku", "Nil\nNil\n"),
		PrintedCase("try Nil.STORE(1); say $!.^name", "X::Assignment::RO\n"),
		PrintedCase("try Nil.BIND-POS(1, 2); say $!.^name", "X::Bind\n"),
		PrintedCase("try Nil.ASSIGN-POS(1, 2); say $!.^name", "X::Assignment::RO\n"),
	]

	@Test("every element of Nil is Nil, and Nil refuses to be changed", arguments: NilListProgramTests.cases)
	func nils(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
