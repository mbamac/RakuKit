// `map`, `grep` and `first` as routines and as methods, with the forms of the
// matcher and the adverbs `:k`, `:v`, `:kv`, `:p` and `:end`; the forms a
// `Seq` can be asked for; and the type `UInt`; run as whole programs through
// the public API.
//
// Expected output comes from running the language; the programs are in
// `t/agents/test-writer/e12b/cases.txt` and `cases2.txt`, which a driver there
// runs (both front-ends gave the same output). A `Seq` is asked once per
// program, because the language does not let it be read twice. Sequences
// without an end are not used.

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

@Suite("Programs: map")
struct MapProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1, 2, 3).map(* + 1)", "(2 3 4)\n"),
		PrintedCase("say map { $_ * 2 }, 1, 2, 3", "(2 4 6)\n"),
		// A list among several arguments stays one value
		PrintedCase("say map(* + 1, (1, 2), 3)", "(3 4)\n"),
		PrintedCase("say (1, 2, 3).map({ $^a * 2 })", "(2 4 6)\n"),
		PrintedCase("my $v = 5; say (1, 2, 3).map({ $_ * $v })", "(5 10 15)\n"),
		// Code that takes several parameters gets the elements in turns
		PrintedCase("say (1, 2, 3, 4).map(-> $a, $b { $a + $b })", "(3 7)\n"),
		PrintedCase(#"say (1, 2, 3).map(-> $a, $b? { "$a" ~ ($b // '-') })"#, "(12 3-)\n"),
		PrintedCase("say (1, 2, 3).map(-> *@a { @a.elems })", "(1 1 1)\n"),
		PrintedCase(
			"try { say (1, 2, 3).map(-> $a, $b { $a + $b }).elems }; say $!.message",
			"Too few positionals passed; expected 2 arguments but got 1\n"),
		// last and next
		PrintedCase("say (1..5).map({ last if $_ > 3; $_ })", "(1 2 3)\n"),
		PrintedCase("say (1..6).map({ next if $_ % 2 == 0; $_ })", "(1 3 5)\n"),
		PrintedCase("say (1, 2, 3).map({ next if $_ == 2; $_ })", "(1 3)\n"),
		// What the code gives back: a Slip or Empty is taken apart, a list and Nil stay elements
		PrintedCase("say (1, 2, 3).map({ $_ == 2 ?? Empty !! $_ })", "(1 3)\n"),
		PrintedCase("say (1, 2, 3).map({ ($_, $_).Slip })", "(1 1 2 2 3 3)\n"),
		PrintedCase("say ((1, 2), 3).map(*.elems)", "(2 1)\n"),
		PrintedCase("say (1, 2).map({ Nil })", "(Nil Nil)\n"),
		// What is mapped: a hash gives pairs, a single value is one element
		PrintedCase("my %h = a => 1; say %h.map(*.key)", "(a)\n"),
		PrintedCase("say 5.map(* + 1)", "(6)\n"),
		PrintedCase("say (1..3).map({ $_ * 2 }).grep(* > 2)", "(4 6)\n"),
	]

	@Test("map gives a Seq of what the code gives for each element", arguments: MapProgramTests.cases)
	func map(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: grep")
struct GrepProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1, 2, 3, 4).grep(* > 2)", "(3 4)\n"),
		PrintedCase("say grep(* > 1, 1, 2, 3)", "(2 3)\n"),
		PrintedCase("say (1, Any, 2).grep(*.defined)", "(1 2)\n"),
		// Matchers that are not code: a type, a regex, a value
		PrintedCase("say (1, 'a', 2).grep(Int)", "(1 2)\n"),
		PrintedCase("say <apple berry banana>.grep(/an/)", "(banana)\n"),
		PrintedCase("say (1, 2, 3).grep(2)", "(2)\n"),
		// What is given for each hit
		PrintedCase("say (1, 2, 3, 4).grep(* > 2, :k)", "(2 3)\n"),
		PrintedCase("say (1, 2, 3, 4).grep(* > 2, :v)", "(3 4)\n"),
		PrintedCase("say (1, 2, 3, 4).grep(* > 2, :kv)", "(2 3 3 4)\n"),
		PrintedCase("say (1, 2, 3, 4).grep(* > 2, :p)", "(2 => 3 3 => 4)\n"),
		// A Bool is not a matcher
		PrintedCase("try { (1, 2).grep(True).elems }; say $!.^name", "X::Match::Bool\n"),
	]

	@Test("grep gives the elements the matcher accepts", arguments: GrepProgramTests.cases)
	func grep(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: first")
struct FirstProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1, 2, 3, 4).first(* > 2)", "3\n"),
		PrintedCase("say first(* > 1, 1, 2, 3)", "2\n"),
		PrintedCase("say (1, 2, 3, 4).first(* > 2, :k)", "2\n"),
		PrintedCase("say (1, 2, 3, 4).first(* > 2, :p)", "2 => 3\n"),
		PrintedCase("say (1, 2, 3, 4).first(* > 2, :kv)", "(2 3)\n"),
		PrintedCase("say (1, 2, 3, 4).first(* < 4, :end)", "3\n"),
		// No hit, no elements, no matcher
		PrintedCase("say (1, 2).first(* > 5)", "Nil\n"),
		PrintedCase("say ().first", "Nil\n"),
		PrintedCase("say (5, 6).first", "5\n"),
	]

	@Test("first gives the first element the matcher accepts, or Nil", arguments: FirstProgramTests.cases)
	func first(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: the forms of a Seq")
struct SeqFormProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1, 2, 3).map(* + 1).Str", "2 3 4\n"),
		PrintedCase("say (1, 2, 3).map(* + 1).gist", "(2 3 4)\n"),
		PrintedCase("say (1, 2, 3).map(* + 1).raku", "(2, 3, 4).Seq\n"),
		PrintedCase("say (5,).map(* + 1).raku", "(6,).Seq\n"),
		PrintedCase("say (1, 2, 3).map(* + 1).join('-')", "2-3-4\n"),
		PrintedCase("say +(1, 2, 3).map(* + 1)", "3\n"),
		PrintedCase("say ?(1, 2, 3).map(* + 1)", "True\n"),
		PrintedCase("say ?().map(* + 1)", "False\n"),
		PrintedCase("say Seq.gist", "(Seq)\n"),
	]

	@Test("a Seq has the text, number and truth forms of the language", arguments: SeqFormProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: UInt")
struct UIntProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say 5 ~~ UInt; say -1 ~~ UInt; say 0 ~~ UInt; say 5.0 ~~ UInt; say UInt.gist", "True\nFalse\nTrue\nFalse\n(UInt)\n"),
		PrintedCase("my UInt $y = 3; say $y", "3\n"),
		PrintedCase("try { my UInt $x = -1 }; say $!.^name", "X::TypeCheck::Assignment\n"),
		PrintedCase("sub f(UInt $n) { $n }; say f(4); try f(-1); say $!.^name", "4\nX::TypeCheck::Binding::Parameter\n"),
	]

	@Test("a non-negative integer is a UInt, nothing else is", arguments: UIntProgramTests.cases)
	func uint(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
