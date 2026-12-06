// What a program does with a `Failure` nobody reads (the sink context), how a
// script differs from `evaluate` there, the dynamic environment `%*ENV`, `exit`
// through `&*EXIT`, an operator as a value, and the method `abs`, run as whole
// programs through the public API.
//
// Expected output comes from running the language; the programs are in the
// comments of the cases and were run both ways. A program is run as a script
// (`runAsScript`) where the value of its last statement is sunk.

import Foundation
import RakuKit
import Testing

/// A program, what it prints, and the message of the error it ends with, if any.
struct ScriptCase: Sendable, CustomTestStringConvertible {
	let source: String
	let printed: String
	let error: String?

	init(_ source: String, _ printed: String, error: String? = nil) {
		self.source = source
		self.printed = printed
		self.error = error
	}

	var testDescription: String { source.debugDescription }
}

private func expectScript(_ testCase: ScriptCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.runAsScript(testCase.source)
	#expect(result.error?.message == testCase.error, "\(testCase.source.debugDescription): \(String(describing: result.error))", sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

private let remainderByZero = "Attempt to divide 7 by zero using %"

@Suite("Programs: a Failure in the sink context")
struct SinkProgramTests {
	static let cases: [ScriptCase] = [
		// The result of a call or an operation in a block nobody reads is thrown
		ScriptCase("my $z = 0; { 7 % $z }; say 'after'", "", error: remainderByZero),
		ScriptCase("my $z = 0; if True { 7 % $z }; say 'after'", "", error: remainderByZero),
		ScriptCase("my $z = 0; for 1 { 7 % $z }; say 'after'", "", error: remainderByZero),
		ScriptCase("my $z = 0; while $z < 1 { $z++; 7 % 0 }; say 'after'", "", error: remainderByZero),
		ScriptCase("sub f { fail 'bad' }; sub g { f() }; g(); say 1", "", error: "bad"),
		ScriptCase("7 % 0", "", error: remainderByZero),
		ScriptCase("sub f { fail 'bad' }; f() if True; say 1", "", error: "bad"),
		ScriptCase("sub f { fail 'bad' }; given 1 { when 1 { f() } }; say 1", "", error: "bad"),
		ScriptCase("sub f { fail 'bad' }; if True { for 1 { if True { f() } } }; say 1", "", error: "bad"),
		// A variable and an element are not the result of anything
		ScriptCase("my $z = 0; my $r = 7 % $z; say 'x'; $r", "x\n"),
		ScriptCase("my $z = 0; my $r = 7 % $z; $r; say 'x'", "x\n"),
		ScriptCase("my $z = 0; my $r = 7 % $z; { $r }; say 'x'; if True { $r }; say 'y'", "x\ny\n"),
		ScriptCase("my $z = 0; my @a = (7 % $z); say 'x'; @a[0]; say 'y'", "x\ny\n"),
		// The value of a block that somebody reads is not sunk
		ScriptCase("sub f { fail 'bad' }; sub g { if True { f() } }; my $r = g(); say $r.defined", "False\n"),
		ScriptCase("sub f { fail 'bad' }; if try { f() } { }; say 'ok'", "ok\n"),
		ScriptCase("sub f { fail 'bad' }; my $v = sub { given 1 { when 1 { f() } } }(); say $v.defined", "False\n"),
	]

	@Test("a Failure that is the result of the last statement of a block nobody reads is thrown", arguments: SinkProgramTests.cases)
	func sink(_ testCase: ScriptCase) throws {
		try expectScript(testCase)
	}

	@Test("evaluate gives the host the Failure that ends the program")
	func evaluateKeepsTheValue() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("7 % 0")
		#expect(value.int == nil)
		#expect(value.string == nil)
	}

	@Test("a script that ends with a Failure has the frame of the unit in the trace", arguments: [
		("7 % 0\n", "\(remainderByZero)\n  in block <unit> at prog.raku line 1\n\n"),
		("sub f { 7 % 0 }\nf();\nsay 3\n", "\(remainderByZero)\n  in sub f at prog.raku line 1\n  in block <unit> at prog.raku line 2\n\n"),
	] as [(String, String)])
	func trace(_ source: String, _ expected: String) throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run(source, sourceName: "prog.raku")
		#expect(result.error != nil)
		#expect(host.errors.text == expected, "\(source.debugDescription)")
	}
}

@Suite("Programs: %*ENV, exit and operators as values")
struct EnvironmentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say %*ENV<PATH>.defined", "True\n"),
		PrintedCase("BEGIN %*ENV<RAKUKIT_TEST_X> = 1; say %*ENV<RAKUKIT_TEST_X>", "1\n"),
		PrintedCase("say %*ENV<RAKUKIT_TEST_NOPE>:exists", "False\n"),
		PrintedCase("%*ENV<RAKUKIT_TEST_Y> = 'set'; say %*ENV<RAKUKIT_TEST_Y>", "set\n"),
		// A code variable and an operator as a value
		PrintedCase("my &x = { $_ * 2 }; say x(4); say &x(5)", "8\n10\n"),
		PrintedCase("say &infix:<==>.name; say &infix:<+>(2,3); my &o = &infix:<==>; say o(1,1)", "infix:<==>\n5\nTrue\n"),
		// exit asks &*EXIT first, and goes on with what it gives
		PrintedCase("my &*EXIT = -> $s { say \"caught $s\"; 7 }; my $r = exit 3; say \"after $r\"", "caught 3\nafter 7\n"),
		PrintedCase(
			"sub quit { exit 4 }; { my &*EXIT = -> $s { say \"caught $s\"; 1 }; quit(); say 'inside' }; say 'outside'",
			"caught 4\ninside\noutside\n"),
	]

	@Test("the environment of the process, exit through &*EXIT and operators as values", arguments: EnvironmentProgramTests.cases)
	func program(_ testCase: PrintedCase) throws {
		// The first case reads the environment of the process, which only a
		// program with full access to the system has.
		let host = try CollectedInterpreter(configuration: fullAccessConfiguration())
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)")
	}

	// A write to %*ENV is a write to a hash of the program; the process
	// keeps its own environment.
	@Test("a write to %*ENV does not reach the environment of the process")
	func writeStaysInTheProgram() throws {
		let host = try CollectedInterpreter(configuration: fullAccessConfiguration())
		_ = host.run("%*ENV<RAKUKIT_TEST_Z> = 'inside'")
		#expect(getenv("RAKUKIT_TEST_Z") == nil)
	}
}

@Suite("Programs: abs")
struct AbsoluteValueProgramTests {
	@Test("the method abs of Cool gives the absolute value of a number, a string and a Bool", arguments: [
		PrintedCase("say (-5).abs; say (-5.5e0).abs; say (-1/2).abs; say \"-3\".abs; say True.abs", "5\n5.5\n0.5\n3\n1\n"),
		PrintedCase("say (-2**70).abs", "1180591620717411303424\n"),
		PrintedCase("say so Int.^can('abs'); say so Int.can('abs')", "True\nTrue\n"),
		PrintedCase("try Int.abs; say $!.^name", "X::Parameter::InvalidConcreteness\n"),
	])
	func absolute(_ testCase: PrintedCase) throws {
		let host = try CollectedInterpreter()
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)")
	}
}
