// `andthen`, `notandthen` and `orelse`, `with` and `without`, run as whole
// programs through the public API: the topic the right side sees, `Empty`
// as the answer of a chain that stops, a failure on the left, a class that
// says for itself whether it is defined, a right side that is not computed,
// and chains that mix the three.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: andthen, notandthen and orelse")
struct DefinednessChainProgramTests {
	static let chainCases: [PrintedCase] = [
		PrintedCase("say (1 andthen $_ * 2); say (0 andthen $_ + 5); say (1 andthen 2 andthen 3); say (1 andthen $_ + 1 andthen $_ * 10)", "2\n5\n3\n20\n"),
		PrintedCase("say (Nil andthen 5).raku; say (Any andthen 5).raku; say (Int andthen 5).raku", "Empty\nEmpty\nEmpty\n"),
		PrintedCase("say (1 notandthen 2).raku; say (Any notandthen 2); say (Nil notandthen 2); say (0 notandthen 2).raku", "Empty\n2\n2\nEmpty\n"),
		PrintedCase("say (Nil orelse 5); say (1 orelse 5); say (0 orelse 1); say (Any orelse Nil).raku; say (Nil orelse Nil orelse 7)", "5\n1\n0\nNil\n7\n"),
		PrintedCase("say (Empty andthen 3).raku; say (Empty orelse 3); say (Empty notandthen 3)", "Empty\n3\n3\n"),
		PrintedCase("say ((1,2) andthen .elems); say (1 andthen -> $x { $x + 1 }(5))", "2\n6\n"),
		PrintedCase("say (1 andthen Nil orelse 9); say (Nil orelse 2 andthen $_ + 1)", "9\n3\n"),
		PrintedCase("say (1 andthen 2 orelse 3); say (Nil andthen 2 orelse 3)", "2\n3\n"),
		PrintedCase("my $x = (Nil orelse Nil orelse 7); say $x", "7\n"),
		PrintedCase("say (3 andthen $_).^name; say ('a' andthen $_ ~ 'b')", "Int\nab\n"),
		PrintedCase("my @a = (1, 2) ; say (@a andthen .elems); say (() andthen 5).raku", "2\n5\n"),
		PrintedCase("my @e; say (@e andthen 5); say (@e orelse 5).raku", "5\n[]\n"),
		PrintedCase("my %h = a => 1; say (%h<a> andthen $_ + 1); say (%h<z> andthen $_ + 1).raku; say (%h<z> orelse 'none')", "2\nEmpty\nnone\n"),
		// What is defined: zero, the empty string and False are
		PrintedCase("say (0 andthen 'zero is defined'); say ('' andthen 'empty is defined'); say (False andthen 'False is defined')", "zero is defined\nempty is defined\nFalse is defined\n"),
		PrintedCase("say (1 andthen { $_ + 5 }).^name", "Int\n"),
		PrintedCase("say (Nil andthen { 9 }).raku", "Empty\n"),
	]

	@Test("the topic of the right side and what a chain that stops gives", arguments: DefinednessChainProgramTests.chainCases)
	func chains(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let statementCases: [PrintedCase] = [
		PrintedCase("1 andthen say $_; Nil andthen say 'no'", "1\n"),
		PrintedCase("1 andthen -> $x { say \"got $x\" }", "got 1\n"),
		PrintedCase("Nil notandthen say 'nothing'; 5 notandthen say 'never'", "nothing\n"),
		PrintedCase("with 5 { say $_ } ; with Nil { say 'x' } else { say 'else' }", "5\nelse\n"),
	]

	@Test("chains used as statements", arguments: DefinednessChainProgramTests.statementCases)
	func statements(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// A failure on the left is not defined, and looking at it handles it.
	static let failureCases: [PrintedCase] = [
		PrintedCase("sub f { fail 'bad' }; say (f() orelse 'handled'); say (f() orelse .exception.message)", "handled\nbad\n"),
		PrintedCase("sub f { fail 'bad' }; say (f() andthen 'x').^name; say (f() notandthen 'ok')", "Slip\nok\n"),
	]

	@Test("a failure on the left", arguments: DefinednessChainProgramTests.failureCases)
	func failures(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// A class that has a method `defined` of its own is asked, by the chain
	// and by `with`, and not by the built-in rule.
	static let ownDefinedCases: [PrintedCase] = [
		PrintedCase("class U { method defined { False } }; say (U.new orelse 'fallback'); say (U.new andthen 'yes') ~~ U; say (U.new notandthen 'no')", "fallback\nFalse\nno\n"),
		PrintedCase("class D { method defined { True } }; say (D.new andthen 'yes'); say (D.new orelse 'fallback') ~~ D", "yes\nTrue\n"),
		PrintedCase("class U { method defined { False } }; with U.new { say 'in' } else { say 'out' }", "out\n"),
		PrintedCase("class U { method defined { False } }; my $x = U.new; without $x { say 'without' }", "without\n"),
		PrintedCase("class U { method defined { False } }; say U.new.defined", "False\n"),
	]

	@Test("a class that says for itself whether it is defined", arguments: DefinednessChainProgramTests.ownDefinedCases)
	func ownDefined(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// The right side is a thunk: it is computed only when the chain goes on.
	static let lazyCases: [PrintedCase] = [
		PrintedCase("my @x; sub n { @x.push(1); 5 }; say (Nil andthen n()).raku; say @x.elems", "Empty\n0\n"),
		PrintedCase("my @x; sub n { @x.push(1); 5 }; say (1 orelse n()); say @x.elems", "1\n0\n"),
		PrintedCase("my @x; sub n { @x.push(1); 5 }; say (1 notandthen n()).raku; say @x.elems", "Empty\n0\n"),
	]

	@Test("the right side is computed only when the chain goes on", arguments: DefinednessChainProgramTests.lazyCases)
	func lazy(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
