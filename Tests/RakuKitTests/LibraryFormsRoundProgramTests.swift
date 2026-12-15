// Small forms of the library: the error of a list that cannot change, the
// key and value of `Bool`, a sum with a junction, `Range` as a number, the
// text of an object of `Mu`, the methods of a hash that give a `Seq`, a
// lazy `flat`, the comparison operators called without arguments, `**` with
// an operator, and `*` before `.&`.
//
// Expected values come from running the language, not from the code under
// test: each program is a line of `round-b.txt` or `round-b2.txt` in
// `t/agents/test-writer/e22/`, run one process per line with a time limit
// in both front-ends (the default one is followed).

import RakuKit
import Testing

@Suite("Programs: lists and ranges that cannot change")
struct ImmutableListProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("try (1, 2, 3).push(4); say $!.^name; say $!.typename", "X::Immutable\nList\n"),
		PrintedCase("try (1..3).pop; say $!.^name; say $!.typename", "X::Immutable\nRange\n"),
		// The refusal comes before the arguments are counted
		PrintedCase("try (1, 2, 3).pop(42); say $!.^name", "X::Immutable\n"),
	]

	@Test("a list or a range refuses to change with the error of an immutable value", arguments: ImmutableListProgramTests.cases)
	func immutable(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: Bool, Range, Mu and junctions in small forms")
struct SmallFormProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say True.key; say True.value; say False.key", "True\n1\nFalse\n"),
		PrintedCase(
			"try { Bool.key }; say $!.^name; say so $!.message ~~ /'Cannot look up attributes'/",
			"X::AdHoc\nTrue\n"),
		PrintedCase("say Bool.pick(*).^name; say Bool.pick.^name", "Seq\nBool\n"),
		// The sum of a list with junctions is a junction of sums
		PrintedCase("my $l = (2, 3|4, 5, 6|7).sum; say $l.raku", "any(any(16, 17), any(17, 18))\n"),
		// The type object of a range is zero in numeric context; the warning goes to the error output
		PrintedCase("say +Range", "0\n"),
		PrintedCase("say Range.Numeric", "0\n"),
		PrintedCase("say Mu.new.raku; say Any.new.raku", "Mu.new\nAny.new\n"),
		PrintedCase("say infix:<eqv>(); say infix:<eqv>(42)", "True\nTrue\n"),
	]

	@Test("forms of the library that give the value the language gives", arguments: SmallFormProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: methods of a hash that give a Seq")
struct HashSeqMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"my %h = a => 1, b => 2; say %h.keys.^name, " ", %h.values.^name, " ", %h.pairs.^name, " ", %h.kv.^name, " ", %h.antipairs.^name"#,
			"Seq Seq Seq Seq Seq\n"),
		PrintedCase("my %h = a => 1; say %h.invert.^name; say %h.sort.^name", "Seq\nSeq\n"),
	]

	@Test("the methods of a hash that give many values give a Seq", arguments: HashSeqMethodProgramTests.cases)
	func seqs(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: flat over a source that has no end")
struct LazyFlatProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (flat [2, 3, 4], 10, 11 ... *)[^6]; say (flat 1..*).is-lazy", "(2 3 4 10 11 12)\nTrue\n"),
		PrintedCase("say (1..*).map({ $_ xx 2 }).flat[^5]", "(1 1 2 2 3)\n"),
	]

	@Test("flat of a source without an end stays lazy and flattens as it goes", arguments: LazyFlatProgramTests.cases)
	func lazyFlat(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: HyperWhatever with an operator")
struct HyperWhateverProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (** + 1)(1, 2, 3)", "(2 3 4)\n"),
		PrintedCase("try EVAL '** + *'; say $! ~~ X::HyperWhatever::Multiple", "True\n"),
	]

	@Test("an operator on ** makes code that applies to every element", arguments: HyperWhateverProgramTests.cases)
	func hyperWhatever(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a star in front of .& and in front of an index")
struct StarInvocantProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f($x) { $x x 2 }; say (*.&f).('a'); say (*.&f.chars)('ab')"#, "aa\n4\n"),
		PrintedCase("sub g($a, $b) { $a ~ $b }; my $c = * + *.&g(1); say $c.arity", "2\n"),
		PrintedCase("sub g($a, $b) { $a ~ $b }; my $c = *.&g(*); say $c.arity", "1\n"),
		// The star in the arguments in parentheses stays a value
		PrintedCase("sub g($a, $b) { $a ~ $b }; my $d = 5.&g(*); say $d.^name", "Str\n"),
		PrintedCase("sub f($x) { $x + 1 }; say (*.&f + 1)(2)", "4\n"),
		// A star before a multidimensional index (`*[1;0]`) waits for the stage of multidimensional indexes
	]

	@Test("a star as the invocant of .& makes code", arguments: StarInvocantProgramTests.cases)
	func starInvocant(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: syntax of blocks, hashes and classes without a name")
struct SyntaxRoundProgramTests {
	static let cases: [PrintedCase] = [
		// A block with only code from stars, called in place, is an error; an empty statement first makes it fine
		PrintedCase("try EVAL '{*.abs}()'; say $!.^name", "X::Syntax::Malformed\n"),
		PrintedCase("say {; *.abs }()(-3).raku", "3\n"),
		// Colon pairs of variables, one after another
		PrintedCase("my $x = 1; my $h = {:$x :$x}; say $h.^name; say $h.elems", "Hash\n1\n"),
		PrintedCase("my $x = 1; my @a = :$x, :$x; say @a.elems", "2\n"),
		PrintedCase("my $x = 1; my %h = :$x; say %h.raku", "{:x(1)}\n"),
		// A class after two colons is a class without a name
		PrintedCase(#"my $o = class :: is Int { }; say $o.^name.starts-with("<anon")"#, "True\n"),
		PrintedCase("my $o = class :: { method m { 3 } }; say $o.new.m", "3\n"),
		PrintedCase("role R { method r { 4 } }; my $o = class :: does R { }; say $o.new.r", "4\n"),
		PrintedCase("my token bar { a }; say &bar.^name", "Regex\n"),
	]

	@Test("forms of syntax that were refused or taken for something else", arguments: SyntaxRoundProgramTests.cases)
	func syntax(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
