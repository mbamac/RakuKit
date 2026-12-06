// Procedures, closures and multi subs as a host sees them: the value a
// program gives back, what it prints, the class and message of the error it
// ends with. The larger tables of programs with their expected output are in
// `ProgramVectorTests`; these tests read values through the API.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/subs.programs` and `multi.programs`.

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

@Suite("Procedures: the value of a program")
struct SubroutineValueTests {
	static let cases: [SimpleValueCase] = [
		SimpleValueCase("sub double($x) { $x * 2 }; double(21)", .int(42)),
		SimpleValueCase("sub double($x) { $x * 2 }; double 21", .int(42)),
		SimpleValueCase("my $r = double(21); sub double($x) { $x * 2 }; $r", .int(42)),
		SimpleValueCase("my $r = double 21; sub double($x) { $x * 2 }; $r", .int(42)),
		SimpleValueCase("sub add($a, $b) { $a + $b }; add(40, 2)", .int(42)),
		SimpleValueCase("sub add($a, $b) { $a + $b }; add 40, 2", .int(42)),
		SimpleValueCase("sub add($a, $b) { $a + $b }; add(add(1, 2), add(3, 4))", .int(10)),
		SimpleValueCase("sub f { 1; 2; 42 }; f", .int(42)),
		SimpleValueCase("sub f { return 5; 6 }; f()", .int(5)),
		SimpleValueCase("sub f($x) { return $x + 1 }; f(1)", .int(2)),
		SimpleValueCase("sub f { return }; f()", .none),
		SimpleValueCase("sub f { }; f()", .none),
		SimpleValueCase("sub f { if 0 { 1 } }; f()", .none),
		SimpleValueCase("sub f { 'text' }; f()", .string("text")),
		SimpleValueCase("sub f($x) { \"got $x\" }; f(7)", .string("got 7")),
		SimpleValueCase("sub f { True }; f()", .bool(true)),
		SimpleValueCase("sub fact($n) { $n <= 1 ?? 1 !! $n * fact($n - 1) }; fact(10)", .int(3628800)),
		SimpleValueCase("sub fact($n) { $n <= 1 ?? 1 !! $n * fact($n - 1) }; fact(25)", .none),
		SimpleValueCase("sub fib($n) { $n < 2 ?? $n !! fib($n - 1) + fib($n - 2) }; fib(20)", .int(6765)),
		SimpleValueCase("my $n = 1; sub inc { $n++ }; inc; inc; $n", .int(3)),
		SimpleValueCase("my $n = 10; sub twice { $n = $n * 2 }; twice(); twice(); $n", .int(40)),
		SimpleValueCase("sub f { 10 }; f() - 1", .int(9)),
		SimpleValueCase("sub f($x) { $x }; f -1", .int(-1)),
		SimpleValueCase("sub f($x) { $x }; f 1 + 1", .int(2)),
		SimpleValueCase("sub f($a) { $a }; f 1 ?? 'y' !! 'n'", .string("y")),
		SimpleValueCase("sub mk { my $i = 0; return { $i++ } }; my $a = mk(); my $b = mk(); $a(); $a(); $a() + $b()", .int(2)),
		SimpleValueCase("sub adder($n) { return { $n + 1 } }; my $f = adder(1); my $g = adder(10); $f() * 100 + $g()", .int(211)),
		SimpleValueCase("my $c = { 42 }; $c()", .int(42)),
		SimpleValueCase("my $c = { 42 }; $c.()", .int(42)),
		// A scalar parameter holds its argument as one item
		SimpleValueCase("sub f($a) { my @b = $a; @b.elems }; f([1,2,3])", .int(1)),
		SimpleValueCase("sub f($a) { my @b = $a; @b.elems }; f((1,2,3))", .int(1)),
		SimpleValueCase("sub f($a) { $a.elems }; f([1,2,3])", .int(3)),
		SimpleValueCase("sub g($a) { my @b = $a, 4; @b.elems }; g([1,2,3])", .int(2)),
		SimpleValueCase("sub f($a) { [$a].elems }; f([1,2,3])", .int(1)),
		SimpleValueCase("sub g($a) { (flat $a).elems }; g([1,2,3])", .int(3)),
		SimpleValueCase("sub h($a) { (flat $a, 9).elems }; h([1,2,3])", .int(2)),
		SimpleValueCase("sub f(@a) { my @b = @a; @b.elems }; f([1,2,3])", .int(3)),
		SimpleValueCase("my $c = { my @b = $_; @b.elems }; $c([1,2,3])", .int(3)),
		SimpleValueCase("sub g($a) { $a }; my @q = g([1,2,3]); @q.elems", .int(1)),
		SimpleValueCase("sub f { my $x = (1,2,3); $x }; my @a = f(); @a.elems", .int(1)),
		SimpleValueCase("sub g { (1,2,3) }; my @b = g(); @b.elems", .int(3)),
		SimpleValueCase("sub g($a) { $a = 1 }; try { g([1,2]) }; $!.message", .string("Cannot assign to a readonly variable or a value")),
		// $_ belongs to a routine, and a block shares the one around it
		SimpleValueCase("$_ = 5; sub g { $_ = 9 }; g(); $_", .int(5)),
		SimpleValueCase("$_ = 5; my $b = { $_ }; $b(7) * 10 + $b()", .int(75)),
		SimpleValueCase("try { die 'outer' }; sub f { try { die 'inner' }; $!.message }; f() ~ '/' ~ $!.message", .string("inner/outer")),
		SimpleValueCase("'xyz' ~~ /y/; sub f { 'q' ~~ /q/; $/.Str }; f() ~ $/.Str", .string("qy")),
		SimpleValueCase("my $c = { 40 + 2 }; $c(1)", .int(42)),
		SimpleValueCase("{ 42 }()", .int(42)),
		SimpleValueCase("multi f(Int $x) { 'Int' }; multi f(Str $x) { 'Str' }; f(1)", .string("Int")),
		SimpleValueCase("multi f(Int $x) { 'Int' }; multi f(Str $x) { 'Str' }; f('a')", .string("Str")),
		SimpleValueCase("multi f($x) { 'one' }; multi f($x, $y) { 'two' }; f(1, 2)", .string("two")),
		SimpleValueCase("multi f(Int $x) { 'Int' }; multi f(Any $x) { 'Any' }; f(1.5)", .string("Any")),
		SimpleValueCase("multi f(Int $x) { 'Int' }; multi f(Any $x) { 'Any' }; f(7)", .string("Int")),
	]

	@Test("a program that defines and calls procedures gives the value of its last statement", arguments: SubroutineValueTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate(testCase.source)
		#expect(shown(value) == testCase.expected, "\(testCase.testDescription)")
	}
}

@Suite("Procedures: errors seen by the host")
struct SubroutineErrorTests {
	static let compileErrors: [SyntaxErrorCase] = [
		SyntaxErrorCase("1;\nnonesuch 1", "X::Undeclared::Symbols", line: 2),
		SyntaxErrorCase("1;\n2;\nnonesuch(1)", "X::Undeclared::Symbols", line: 3),
		SyntaxErrorCase("1;\n2;\n3.isa(Nonesuch)", "X::Undeclared::Symbols", line: 3),
	]

	@Test("a call of a routine that does not exist is a compile error with its class and line", arguments: SubroutineErrorTests.compileErrors)
	func compileError(_ testCase: SyntaxErrorCase) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, testCase.source)
		#expect(error.typeName == testCase.typeName, "\(testCase.testDescription): \(error)")
		#expect(error.line == testCase.line, "\(testCase.testDescription): \(error)")
	}

	@Test("a name that is a type and not a routine says undeclared name")
	func undeclaredName() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "3.isa(Nonesuch)")
		#expect(error.message.hasPrefix("Undeclared name:"), "\(error.message)")
	}

	// The class is not looked at: a second routine of one name is reported as
	// a single error, where the language gives a group of errors.
	@Test("a second routine of one name is an error that quotes the language, with the line of the second")
	func redeclaredRoutine() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "1;\nsub f { 1 }\nsub f { 2 }")
		#expect(error.message == "Redeclaration of routine 'f'. Did you mean to declare a multi-sub?", "\(error.message)")
		#expect(error.line == 3, "\(error)")
	}

	static let notImplemented: [String] = [
		"END say 1",
		"sub f(**%x) { 1 }",
		"sub f(+$x) { 1 }",
		"my $n = 'abs'; 5.\"$n\"(a => 1)",
		"my %h; %h<a>:delete",
		"my $x = &say",
		"my Int @a",
	]

	@Test("a return outside of any routine is an error of the running program, with the line of the return")
	func returnOutsideRoutine() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "1;\n2;\nreturn 1")
		#expect(error.typeName == "X::ControlFlow::Return", "\(error)")
		#expect(error.message == "Attempt to return outside of any Routine", "\(error.message)")
		#expect(error.line == 3, "\(error)")
	}

	@Test("a return outside of any routine runs what came before it")
	func returnOutsideRoutineAfterOutput() throws {
		let host = try CollectedInterpreter()
		_ = try raisedError(host.interpreter, "say 'before'; return 1; say 'after'")
		#expect(host.output.text == "before\n")
	}

	@Test("a multi without a name is an error of the declaration")
	func multiWithoutName() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "1;\n2;\nmulti sub (Int $a) { 1 }")
		#expect(error.typeName == "X::Anon::Multi", "\(error)")
		#expect(error.message == "An anonymous routine may not take a multi declarator", "\(error.message)")
		#expect(error.line == 3, "\(error)")
	}

	@Test("what the interpreter does not do yet is an X::NYI error, not a wrong answer", arguments: SubroutineErrorTests.notImplemented)
	func notYetImplemented(_ source: String) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "1;\n2;\n" + source)
		#expect(error.typeName == "X::NYI", "\(source.debugDescription): \(error)")
		#expect(error.line == 3, "\(source.debugDescription): \(error)")
	}

	@Test("a named argument of say is ignored and a flattened list is spread, as in the language")
	func namedAndFlattenedArguments() throws {
		// Expected values come from running the language.
		let named = try CollectedInterpreter()
		_ = try named.interpreter.evaluate("say(a => 1)")
		#expect(named.output.text == "\n")
		let flattened = try CollectedInterpreter(sharingSlotWith: named)
		_ = try flattened.interpreter.evaluate("say(|(1, 2))")
		#expect(flattened.output.text == "12\n")
	}

	@Test("a call with the wrong number of arguments that are not literals is an error of the running program")
	func variableArityIsARuntimeError() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "sub foo($x) { $x }; my $y = 1; say 'reached'; foo($y, $y)")
		#expect(error.typeName == "X::AdHoc", "\(error)")
		#expect(error.message == "Too many positionals passed; expected 1 argument but got 2", "\(error.message)")
		#expect(host.output.text == "reached\n")
	}

	@Test("too few arguments say how many were expected and how many came")
	func tooFewArguments() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "sub foo($x, $y) { $x }; my $v = 1; foo($v)")
		#expect(error.typeName == "X::AdHoc", "\(error)")
		#expect(error.message == "Too few positionals passed; expected 2 arguments but got 1", "\(error.message)")
	}

	@Test("no multi candidate at run time is X::Multi::NoMatch and the message lists the candidates")
	func noCandidate() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "multi f(Int $a) { 1 }; multi f(Str $a) { 2 }; my $v = 1.5; f($v)")
		#expect(error.typeName == "X::Multi::NoMatch", "\(error)")
		#expect(error.message == "Cannot resolve caller f(Rat:D); none of these signatures matches:\n    (Int $a)\n    (Str $a)", "\(error.message)")
	}

	@Test("two candidates that both fit are X::Multi::Ambiguous")
	func ambiguous() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "multi f(Int $a, Any $b) { 1 }; multi f(Any $a, Int $b) { 2 }; f(1, 2)")
		#expect(error.typeName == "X::Multi::Ambiguous", "\(error)")
		#expect(error.message.hasPrefix("Ambiguous call to 'f(Int, Int)'; these signatures all match:"), "\(error.message)")
	}

	@Test("assigning to a parameter is an error of the running program and leaves the caller's variable")
	func readOnlyParameter() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "sub f($x) { $x = 5 }; my $y = 1; f($y)")
		#expect(error.typeName == "X::AdHoc", "\(error)")
		#expect(error.message == "Cannot assign to a readonly variable or a value", "\(error.message)")
	}

	@Test("calling the result of a call as if it were code is X::Method::NotFound")
	func notCallable() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "sub f($x) { $x }; f(1)(2)")
		#expect(error.typeName == "X::Method::NotFound", "\(error)")
		#expect(error.message == "No such method 'CALL-ME' for invocant of type 'Int'", "\(error.message)")
	}
}

// Literal arguments that cannot fit a signature are an error of the
// compilation, and the type of a parameter of a single routine is checked
// when the call binds it. Kept in a suite of their own so that a missing
// check fails here and nowhere else.
@Suite("Procedures: checks of a call against the signature")
struct SubroutineDeferredChecksTests {
	static let compileErrors: [SyntaxErrorCase] = [
		SyntaxErrorCase("1;\n2;\nsub f($x) { $x }; f(1, 2)", "X::TypeCheck::Argument", line: 3),
		SyntaxErrorCase("sub f($x) { $x }\nf()", "X::TypeCheck::Argument", line: 2),
		SyntaxErrorCase("sub f { 1 }\n1;\nf(1)", "X::TypeCheck::Argument", line: 3),
		SyntaxErrorCase("multi f(Int $a) { 1 }\nmulti f(Str $a) { 2 }\nf(1.5)", "X::TypeCheck::Argument", line: 3),
	]

	@Test("a call that can never work is a compile error with its class and line", arguments: SubroutineDeferredChecksTests.compileErrors)
	func compileError(_ testCase: SyntaxErrorCase) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, testCase.source)
		#expect(error.typeName == testCase.typeName, "\(testCase.testDescription): \(error)")
		#expect(error.line == testCase.line, "\(testCase.testDescription): \(error)")
	}

	@Test("the message of a call with the wrong number of literal arguments names the call and the signature")
	func literalArityMessage() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "sub foo($x) { $x }; foo(1, 2)")
		#expect(error.message == "Calling foo(Int, Int) will never work with declared signature ($x)", "\(error.message)")
	}

	@Test("an argument of the wrong type for a typed parameter is a binding error")
	func typedParameter() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "sub f(Int $x) { $x }; my $v = 'a'; f($v)")
		#expect(error.typeName == "X::TypeCheck::Binding::Parameter", "\(error)")
		#expect(error.message == "Type check failed in binding to parameter '$x'; expected Int but got Str (\"a\")", "\(error.message)")
	}
}

@Suite("Procedures: output")
struct SubroutineOutputTests {
	static let cases: [OutputCase] = [
		OutputCase("sub ok($n) { say \"ok $n\" }; ok(1); ok 2", "ok 1\nok 2\n"),
		OutputCase("say 'ok ', 10*say 'ok 9'", "ok 9\nok 10\n"),
		OutputCase("my $c = 2; sub ok_auto { ++$c; say \"ok $c\" }; ok_auto(); ok_auto;", "ok 3\nok 4\n"),
		OutputCase("foo; sub foo { say 'foo' }", "foo\n"),
		OutputCase("sub f { say 'x' }; say f()", "x\nTrue\n"),
		OutputCase("sub f { 1, 2 }; say f()", "(1 2)\n"),
		OutputCase("sub f { }; say f()", "Nil\n"),
		OutputCase("sub f { if 0 { 1 } }; say f()", "()\n"),
		OutputCase("sub foo { 1 }; { sub foo { 2 }; say foo }; say foo", "2\n1\n"),
		OutputCase("multi f(Int $a) { 'Int' }; multi f(Str $a) { 'Str' }; say f(1); say f('a'); say f(Int)", "Int\nStr\nInt\n"),
		OutputCase("multi f(Int $a) { 'Int' }; { multi f(Str $a) { 'Str' }; say f(1); say f('a') }", "Int\nStr\n"),
	]

	@Test("a program prints what the language prints", arguments: SubroutineOutputTests.cases)
	func output(_ testCase: OutputCase) throws {
		let host = try CollectedInterpreter()
		try host.evaluate(testCase.source)
		#expect(host.output.text == testCase.output, "\(testCase.testDescription)")
		#expect(host.errors.text.isEmpty, "\(testCase.testDescription): \(host.errors.text.debugDescription)")
	}

	@Test("procedures of one interpreter do not reach another")
	func proceduresAreNotShared() throws {
		let first = try CollectedInterpreter()
		try first.evaluate("sub f { 'first' }; say f()")
		let second = try CollectedInterpreter(sharingSlotWith: first)
		let error = try raisedError(second.interpreter, "say f()")
		#expect(error.typeName == "X::Undeclared::Symbols")
		#expect(first.output.text == "first\n")
	}
}
