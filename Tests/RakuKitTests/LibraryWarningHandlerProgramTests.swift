// Warnings of the library (numification of `Any`, `Hash.push` with an odd
// list) reaching `quietly` and `CONTROL`, and the reductions and hyper
// operators of the prelude that depend on it. Programs run through the public
// API; expected output and the number of warnings come from running the
// language (both front-ends gave the same); the
// programs and the results of the runs are kept in
// `t/agents/test-writer/runda-F/` (`cases.txt`, `cases2.txt` and the logs).
//
// The warning of the language is followed by a line that says where it was
// given ("  in block <unit> at … line N"); a warning of built-in code has no
// such line here, so the expectations drop every line that starts with two
// spaces and "in". This is a match of the layer that reads the standard
// error, not a change of an expected value.
//
// Library code needs the built-in library, so these programs live here and
// not with the tests of the compiler.

import RakuKit
import Testing

/// A program, what it prints, and how many warnings of one text it gives.
struct WarningCase: Sendable, CustomTestStringConvertible {
	let source: String
	let printed: String
	let warnings: Int
	let text: String

	init(
		_ source: String,
		_ printed: String,
		warnings: Int = 0,
		text: String = "Use of uninitialized value of type Any in numeric context"
	) {
		self.source = source
		self.printed = printed
		self.warnings = warnings
		self.text = text
	}

	var testDescription: String {
		source.debugDescription
	}
}

/// The warnings a program wrote, one entry per warning, without the lines
/// that tell where it was given.
private func warningLines(_ host: CollectedInterpreter) -> [String] {
	host.errors.lines.filter { !$0.hasPrefix("  in ") }
}

private func expectWarned(_ testCase: WarningCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
	let expected = Array(repeating: testCase.text, count: testCase.warnings)
	#expect(warningLines(host) == expected, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

// MARK: quietly

@Suite("Programs: quietly and the warnings of the library")
struct QuietlyLibraryWarningProgramTests {
	static let silencedCases: [WarningCase] = [
		// The result of the operation is the right one, and nothing is written.
		WarningCase("quietly { say Any + 1 }", "1\n"),
		WarningCase("sub f { Any + 1 }; quietly { say f() }", "1\n"),
		WarningCase("quietly { say Any ~ \"x\" }", "x\n"),
		WarningCase("quietly { say Nil + 1 }", "1\n"),
		WarningCase("quietly { say \"{Int}\" }", "\n"),
	]

	@Test("quietly ends a warning of the library: no text, and the operation gives its usual result", arguments: QuietlyLibraryWarningProgramTests.silencedCases)
	func silenced(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}

	static let beyondNativeCases: [WarningCase] = [
		WarningCase("quietly { say (1, 2).map({ Any + $_ }) }", "(1 2)\n"),
	]

	@Test(
		"quietly ends a warning given in a block that a native routine calls",
		.disabled("the search for a handler does not cross a native routine yet, so a block called by `map` does not see the quietly around it"),
		arguments: QuietlyLibraryWarningProgramTests.beyondNativeCases)
	func silencedBeyondNative(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}

	static let afterwardsCases: [WarningCase] = [
		// The warning is back as soon as the block is over.
		WarningCase("quietly { my $a = Any + 1 }; say Any + 1", "1\n", warnings: 1),
		// A jump out of the block takes the silence with it.
		WarningCase("for 1..2 { quietly { last } }; say Any + 1", "1\n", warnings: 1),
		WarningCase("try { quietly { die \"x\" } }; say Any + 1", "1\n", warnings: 1),
		WarningCase("sub g { quietly { return 5 } }; say g(); say Any + 1", "5\n1\n", warnings: 1),
		// `next` out of the block in the first turn; the second turn is quiet
		// inside the block and warns behind it.
		WarningCase("for 1..2 { quietly { next if $_ == 1; say Any + 1 }; my $e = Any + 1 }", "1\n", warnings: 1),
	]

	@Test("the warning comes back behind a quietly block, however the block was left", arguments: QuietlyLibraryWarningProgramTests.afterwardsCases)
	func warnsAgain(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}

	static let nestedCases: [WarningCase] = [
		// The inner CONTROL block is asked before the outer quietly.
		WarningCase(
			"quietly { { CONTROL { when CX::Warn { say \"inner saw\"; .resume } }; say Any + 1 } }",
			"inner saw\n1\n"),
		// The inner quietly ends the warning, so the outer block never sees it.
		WarningCase(
			"{ CONTROL { when CX::Warn { say \"outer saw\"; .resume } }; quietly { say Any + 1 } }",
			"1\n"),
	]

	@Test("the innermost of quietly and CONTROL deals with a warning of the library first", arguments: QuietlyLibraryWarningProgramTests.nestedCases)
	func innermostFirst(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}
}

// MARK: CONTROL

@Suite("Programs: CONTROL and the warnings of the library")
struct ControlLibraryWarningProgramTests {
	static let resumedCases: [WarningCase] = [
		// The block gets a CX::Warn with the text; resuming goes on with the
		// right result of the operation and with the code behind it.
		WarningCase(
			"{ CONTROL { when CX::Warn { say .^name; say .message; .resume } }; say Any + 1; say \"after\" }",
			"CX::Warn\nUse of uninitialized value of type Any in numeric context\n1\nafter\n"),
		// A warning given deep in a routine reaches the block of the caller.
		WarningCase(
			"sub w { Any + 1 }; { CONTROL { when CX::Warn { say \"saw\"; .resume } }; say w() }",
			"saw\n1\n"),
		// The block is not asked about a warning of the scope it is over.
		WarningCase(
			"{ CONTROL { when CX::Warn { .resume } }; given 1 { when 1 { say Any + 1 } } }; my $g = Any + 1",
			"1\n", warnings: 1),
	]

	@Test("a CONTROL block that resumes a warning of the library lets the operation go on", arguments: ControlLibraryWarningProgramTests.resumedCases)
	func resumed(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}

	static let takenCases: [WarningCase] = [
		// A block that takes the exception without resuming ends the scope:
		// the rest of the scope does not run, and nothing is written.
		WarningCase(
			"{ CONTROL { when CX::Warn { say \"taken\" } }; say Any + 1; say \"not reached\" }",
			"taken\n"),
		// The scope gave no value, so the variable stays as it was.
		WarningCase(
			"my $r = do { CONTROL { when CX::Warn { say \"taken\" } }; say Any + 1; 42 }; say $r.raku",
			"taken\nAny\n"),
	]

	@Test("a CONTROL block that takes a warning of the library ends its scope", arguments: ControlLibraryWarningProgramTests.takenCases)
	func taken(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}

	static let declinedCases: [WarningCase] = [
		// An inner block that does not match leaves the warning to the outer one.
		WarningCase(
			"{ CONTROL { when CX::Warn { say \"outer\"; .resume } }; { CONTROL { when CX::Return { } }; say Any + 1 } }",
			"outer\n1\n"),
		// With no outer block the warning is written, and the operation goes on.
		WarningCase("{ CONTROL { when CX::Return { } }; say Any + 1 }", "1\n", warnings: 1),
	]

	@Test("a CONTROL block that does not match passes the warning on, and at last it is written", arguments: ControlLibraryWarningProgramTests.declinedCases)
	func declined(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}

	static let insideBlockCases: [WarningCase] = [
		// The warning given by the block itself is not offered to it again:
		// it is written, once.
		WarningCase(
			"{ CONTROL { when CX::Warn { my $inner = Any + 1; .resume } }; say Any + 2 }",
			"2\n", warnings: 1),
	]

	@Test("a warning of the library given inside a CONTROL block is written once, without recursion", arguments: ControlLibraryWarningProgramTests.insideBlockCases)
	func insideTheBlock(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}

	static let scopeCases: [WarningCase] = [
		// `temp` in the scope with the CONTROL block and a `when` that ends
		// the scope: the old value comes back, and the warning behind the
		// scope is written.
		WarningCase(
			"my $t = 1; { temp $t = 2; CONTROL { when CX::Warn { .resume } }; given 1 { when 1 { say Any + $t } } }; say $t; my $g = Any + 1",
			"2\n1\n", warnings: 1),
		// Jumps out of a scope with a CONTROL block: the block is not asked
		// about what comes behind the scope.
		WarningCase(
			"sub s2 { { CONTROL { when CX::Warn { .resume } }; return 5 }; 7 }; say s2(); my $h = Any + 1",
			"5\n", warnings: 1),
		WarningCase(
			"for 1..2 { { CONTROL { when CX::Warn { .resume } }; last } }; my $h = Any + 1",
			"", warnings: 1),
	]

	@Test("a scope with a CONTROL block left by when, return or last does not keep asking it", arguments: ControlLibraryWarningProgramTests.scopeCases)
	func leavingTheScope(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}

	static let loopCases: [WarningCase] = [
		// No merging: one warning for each turn.
		WarningCase("for 1..3 { my $x = Any + $_ }", "", warnings: 3),
	]

	@Test("every turn of a loop gives its own warning", arguments: ControlLibraryWarningProgramTests.loopCases)
	func oneForEachTurn(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}

	@Test("a die in a CONTROL block called for a warning of the library reaches the CATCH around it")
	func dieInTheBlock() throws {
		try expectWarned(WarningCase(
			"{ CATCH { default { say \"caught: \", .message } }; { CONTROL { when CX::Warn { die \"boom\" } }; say Any + 1 } }",
			"caught: boom\n"))
	}

	@Test("Hash.push with an odd list gives a CX::Warn that CONTROL catches")
	func hashPush() throws {
		try expectWarned(WarningCase(
			"{ CONTROL { when CX::Warn { say .^name; .resume } }; my %h; %h.push: 1, 2, 3; say %h }",
			"CX::Warn\n{1 => 2}\n"))
	}
}

// MARK: Reductions and hyper operators of the prelude

@Suite("Programs: reductions over undefined values, and hyper operators on hashes")
struct UndefinedValueReductionProgramTests {
	static let reductionCases: [WarningCase] = [
		// Mu goes through the reductions as it is.
		WarningCase("say [//] (Mu, Mu, 3, Mu, 5)", "3\n"),
		WarningCase("say ([\\//] Mu, Mu, 3, Mu, 5).raku", "(Mu, Mu, 3, 3, 3).Seq\n"),
		// `[R//]` and `[\R//]` reduce from the right like the other reversed
		// reductions.
		WarningCase("say [R//] Mu, Mu, 3, Mu, 5", "5\n"),
		WarningCase("say ([\\R//] Mu, 1, Mu).raku", "(Mu, 1, 1).Seq\n"),
		WarningCase("say [&&] 1, Mu, 3", "(Mu)\n"),
		WarningCase("say ([xx] Mu, 2).raku", "(Mu, Mu).Seq\n"),
	]

	@Test("reductions pass Mu through to the operator", arguments: UndefinedValueReductionProgramTests.reductionCases)
	func reductionsOfMu(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}

	static let chainCases: [WarningCase] = [
		// An undefined operand before the last one ends andthen with Empty.
		WarningCase("say ([andthen] 1, Any, 3).raku", "Empty\n"),
		WarningCase("say ([\\andthen] 1, Any, 3).raku", "(1, Any).Seq\n"),
		// With no operands the identities are Nil for orelse and True for andthen.
		WarningCase("say infix:<orelse>().raku", "Nil\n"),
		WarningCase("say ([orelse] ()).raku", "Nil\n"),
		WarningCase("say infix:<andthen>().raku", "Bool::True\n"),
	]

	@Test("andthen with an undefined operand before the last gives Empty; orelse of nothing is Nil", arguments: UndefinedValueReductionProgramTests.chainCases)
	func chains(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}

	static let junctionCases: [WarningCase] = [
		// A junction among the operands reaches the operator whole.
		WarningCase("say ([//] (Any|1), 5).raku", "any(Any, 1)\n"),
		WarningCase("say ([=>] (1|2), 3).raku", "any(1, 2) => 3\n"),
		WarningCase("say ((1|2), 3)».defined.raku", "(Bool::True, Bool::True)\n"),
		WarningCase("say (Mu, 1)».defined.raku", "(Bool::False, Bool::True)\n"),
	]

	@Test("a junction in a reduction is not split, and the method of hyper method call gets it whole", arguments: UndefinedValueReductionProgramTests.junctionCases)
	func junctions(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}

	static let hashHyperCases: [WarningCase] = [
		// A key that is on one side only gives Any to the operator, with no
		// warning: the whole pass is quiet.
		WarningCase(
			"my %l = foo => 1, bar => 2; my %r = bar => 3, baz => 4; say (%l >>+<< %r).sort.map({ .key ~ \"=\" ~ .value }).join(\" \")",
			"bar=5 baz=4 foo=1\n"),
		WarningCase(
			"my %l = foo => 1, bar => 2; my %r = bar => 3, baz => 4; say (%l >>*<< %r).sort.map({ .key ~ \"=\" ~ .value }).join(\" \")",
			"bar=6 baz=0 foo=0\n"),
		WarningCase(
			"my %l = foo => 1, bar => 2; my %r = bar => 3, baz => 4; say (%l >>~<< %r).sort.map({ .key ~ \"=\" ~ .value }).join(\" \")",
			"bar=23 baz=4 foo=1\n"),
		// An operator of the program sees the undefined value.
		WarningCase(
			"my %l = foo => 1, bar => 2; my %r = bar => 3, baz => 4; sub plus($a, $b) { $a.defined ?? \"d\" !! \"u\" }; say (%l >>[&plus]<< %r).sort.map({ .key ~ \"=\" ~ .value }).join(\" \")",
			"bar=d baz=u foo=d\n"),
	]

	@Test("hyper operators on hashes with different keys give no warning for the missing ones", arguments: UndefinedValueReductionProgramTests.hashHyperCases)
	func hashHyper(_ testCase: WarningCase) throws {
		try expectWarned(testCase)
	}
}
