// `EVAL` of a string, and `.subst` with the named arguments it reads, as a host
// sees the result of the whole program (the built-in library is there).
//
// Expected values come from running the language; the programs are in
// `Tests/Vectors/regex-engine/cases-eval.txt`, and `run-cases.raku` there
// prints their values. The cases that differ from the language on purpose
// say so.

import RakuKit
import Testing

/// Reads whatever the one matching accessor of a value gives.
private func shown(_ value: RakuValue) -> SimpleValueCase.Expected {
	if let int = value.int {
		return .int(int)
	}
	if let double = value.double {
		return .double(double)
	}
	if let string = value.string {
		return .string(string)
	}
	if let bool = value.bool {
		return .bool(bool)
	}
	return .none
}

@Suite("EVAL and subst: the value of a program")
struct EvalAndSubstTests {
	static let cases: [SimpleValueCase] = [
		// EVAL gives the value of its last statement
		SimpleValueCase("EVAL '1 + 2'", .int(3)),
		SimpleValueCase("EVAL 'my $x = 5; $x * 2'", .int(10)),
		SimpleValueCase("EVAL 'EVAL \"7\"'", .int(7)),
		// A regex made by EVAL can be used outside it
		SimpleValueCase("my $r = EVAL 'rx/a+/'; 'baab' ~~ $r; ~$/", .string("aa")),
		SimpleValueCase("my $r = EVAL 'rx/a+/'; $r.WHAT.^name", .string("Regex")),
		// The named routines of the main scope are seen
		SimpleValueCase("sub outer { 5 }; EVAL 'outer() + 1'", .int(6)),
		// A syntax error can be caught
		SimpleValueCase("my $ok = 1; try EVAL '1 +'; $!.defined", .bool(true)),
		// A text that is not a literal needs consent
		SimpleValueCase("use MONKEY-SEE-NO-EVAL; sub f($n) { $n == 0 ?? 0 !! EVAL('f(' ~ ($n - 1) ~ ')') }; f(10)", .int(0)),
		// subst: a regex or a string, a string or a closure to put in
		SimpleValueCase("'abc'.subst(/b/, 'X')", .string("aXc")),
		SimpleValueCase("'abcb'.subst(/b/, 'X')", .string("aXcb")),
		SimpleValueCase("'abcb'.subst(/b/, 'X', :g)", .string("aXcX")),
		SimpleValueCase("'abcb'.subst(/b/, 'X', :global)", .string("aXcX")),
		SimpleValueCase("'abcb'.subst('b', 'X', :g)", .string("aXcX")),
		SimpleValueCase("'abcb'.subst('b', 'X')", .string("aXcb")),
		SimpleValueCase("'abc'.subst(/x/, 'X')", .string("abc")),
		SimpleValueCase("'abc'.subst(/x*/, '-', :g)", .string("-a-b-c-")),
		SimpleValueCase("'abcb'.subst(/b/, -> $m { \"<$m>\" })", .string("a<b>cb")),
		SimpleValueCase("'abcb'.subst(/b/, { \"[$/]\" }, :g)", .string("a[b]c[b]")),
		SimpleValueCase("'abcb'.subst(/(b)/, { \"[$0]\" }, :g)", .string("a[b]c[b]")),
		SimpleValueCase("'abcab'.subst(/(a)(b)/, { $1 ~ $0 }, :g)", .string("bacba")),
		// A named argument a native method does not read is ignored
		SimpleValueCase("'abc'.uc(:nosuch)", .string("ABC")),
	]

	@Test("a program with EVAL or subst gives what the language gives", arguments: EvalAndSubstTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate(testCase.source)
		#expect(shown(value) == testCase.expected, "\(testCase.testDescription)")
	}

	@Test("the variables of the caller are seen by EVAL")
	func callerVariablesAreSeen() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("my $y = 5; EVAL '$y'")
		#expect(value.int == 5)
	}

	@Test("the routines declared inside EVAL end with it")
	func routinesEndWithTheString() throws {
		let host = try CollectedInterpreter()
		_ = try raisedError(host.interpreter, "EVAL 'sub inner { 9 }'; EVAL 'inner()'")
	}

	@Test("a syntax error in the string is an exception of the program that can be caught")
	func syntaxErrorIsCaught() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("my $name = ''; try { EVAL '1 +' }; $name = ~$!.^name; $name.chars > 0")
		#expect(value.bool == true)
		let comp = try host.evaluate("try EVAL '1 1)'; $! ~~ X::Comp")
		#expect(comp.bool == true)
		let line = try host.evaluate("try EVAL '1 1)'; $!.line")
		#expect(line.int == 1)
		let uncaught = try raisedError(host.interpreter, "EVAL '1 +'")
		#expect(uncaught.typeName.hasPrefix("X::"), "\(uncaught)")
	}

	@Test("EVAL with a second argument is an error")
	func twoArguments() throws {
		let host = try CollectedInterpreter()
		_ = try raisedError(host.interpreter, "EVAL '1', 'x'")
	}

	@Test("EVAL nested more than 32 deep has no limit")
	func deepNesting() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate(
			"use MONKEY-SEE-NO-EVAL; sub f($n) { $n == 0 ?? 0 !! EVAL('f(' ~ ($n - 1) ~ ')') }; f(40)")
		#expect(value.int == 0)
	}

	@Test("an adverb of subst that is not done yet is X::NYI, not a wrong answer")
	func substAdverbNotDone() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "'abc'.subst(/B/, 'X', :i)")
		#expect(error.typeName == "X::NYI", "\(error)")
	}
}
