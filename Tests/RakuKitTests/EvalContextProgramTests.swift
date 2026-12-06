// `EVAL` in the scope of its caller, the errors of its text, the policy that
// asks for consent before `EVAL` of a value that is not a literal, and the
// small constructs that came with it (`given`, `Bool::True`, `use lib`, and
// `CALLER::` as the context of an `EVAL`), run as whole programs through the
// public API.
//
// Expected output comes from running the language; the programs are in
// `t/agents/test-writer/e11eval/cases.txt`, which a script there runs. The
// cases where this program follows one of two possible readings say which.

import RakuKit
import Testing

/// A program and the text it prints.
struct PrintedCase: Sendable, CustomTestStringConvertible {
	let source: String
	let printed: String

	init(_ source: String, _ printed: String) {
		self.source = source
		self.printed = printed
	}

	var testDescription: String {
		source.debugDescription
	}
}

/// Runs a program in a new interpreter and checks that it ended without an
/// error and printed what it should.
private func expectPrinted(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

@Suite("EVAL: the scope of the caller")
struct EvalScopeProgramTests {
	static let cases: [PrintedCase] = [
		// The text sees what the caller declared, and what it assigns the caller sees
		PrintedCase("my $x = 5; say EVAL '$x + 1'", "6\n"),
		PrintedCase("my $x = 1; EVAL '$x = 7'; say $x", "7\n"),
		PrintedCase("my $x = 1; EVAL '$x++' for 1, 2, 3; say $x", "4\n"),
		PrintedCase("our $o = 3; say EVAL '$o * 2'", "6\n"),
		PrintedCase("sub f { 41 }; say EVAL 'f() + 1'", "42\n"),
		PrintedCase("class K { method m { 9 } }; say EVAL 'K.new.m'", "9\n"),
		// In a procedure and in a block
		PrintedCase("sub g($p) { my $l = 2; EVAL '$p * $l' }; say g(5)", "10\n"),
		PrintedCase("sub g { my $l = 1; EVAL '$l = $l + 4'; $l }; say g()", "5\n"),
		PrintedCase("my $x = 2; { my $y = 3; say EVAL '$x * $y' }", "6\n"),
		// Each activation of a recursive procedure sees its own variables
		PrintedCase("sub f($n) { my $m = $n * 10; $n == 0 ?? 0 !! EVAL('$m') + f($n - 1) }; say f(3)", "60\n"),
		// The value is that of the last statement; a lone variable is the container
		PrintedCase("say EVAL 'my $a = 2; $a * 3'", "6\n"),
		PrintedCase("say EVAL('').defined", "False\n"),
		PrintedCase("my $x = 1; (EVAL '$x') = 7; say $x", "7\n"),
		// EVAL inside EVAL sees both scopes
		PrintedCase(#"my $x = 3; say EVAL 'EVAL \'$x + 1\''"#, "4\n"),
		PrintedCase(#"my $x = 3; EVAL 'EVAL \'$x = 10\''; say $x"#, "10\n"),
		// Control passes through the text to the code that called it
		PrintedCase("sub f { EVAL 'return 5'; 7 }; say f()", "5\n"),
		PrintedCase("my $n = 0; for 1, 2, 3, 4 { EVAL 'next if $_ == 2'; $n += $_ }; say $n", "8\n"),
		PrintedCase("for 3, 4 { say EVAL '$_ * 2' }", "6\n8\n"),
		// Languages and checking
		PrintedCase("say EVAL '1 + 1', :lang<Raku>", "2\n"),
		PrintedCase("say EVAL '1 + 2', :lang<perl6>", "3\n"),
		PrintedCase("my $r = 0; EVAL '$r = 5', :check; say $r", "0\n"),
		PrintedCase("say EVAL('1 + 1', :check).defined", "False\n"),
	]

	@Test("EVAL sees the variables, routines and classes of its caller", arguments: EvalScopeProgramTests.cases)
	func scope(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	@Test("what the text declares does not outlive it", arguments: [
		PrintedCase("EVAL 'my $z = 4'; try { EVAL '$z' }; say $!.^name; say $! ~~ X::Comp", "X::Undeclared\nTrue\n"),
		PrintedCase("EVAL 'sub inner { 9 }'; try { EVAL 'inner()' }; say $!.^name", "X::Undeclared::Symbols\n"),
		PrintedCase("try EVAL '$nope'; say $!.^name; say $! ~~ X::Comp", "X::Undeclared\nTrue\n"),
	])
	func declarationsStay(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	@Test("a language that is not Raku is an exception that names it")
	func otherLanguage() throws {
		try expectPrinted(
			PrintedCase(
				"try EVAL '1', :lang<foo>; say $!.^name; say $!.lang; say $!.message",
				"X::Eval::NoSuchLang\nfoo\nNo compiler available for language 'foo'\n"))
	}
}

@Suite("EVAL: the error of a text that does not compile")
struct EvalCompilationErrorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"try EVAL '1 1)'; say $!.^name; say $! ~~ X::Comp; say $! ~~ X::Syntax::Confused; say $! ~~ X::Syntax",
			"X::Syntax::Confused\nTrue\nTrue\nTrue\n"),
		// The position is in the text, the name of the source is made for it
		PrintedCase(
			"""
			try EVAL '1 1)';
			say $!.line;
			say $!.pos;
			say "[{$!.pre}]";
			say "[{$!.post}]";
			say so $!.filename ~~ / ^ '/' /;
			say so $!.filename ~~ / '/EVAL_' \\d+ $ /
			""",
			"1\n2\n[1]\n[ 1)]\nTrue\nTrue\n"),
		PrintedCase("try EVAL '1 1)'; say $!.message", "Two terms in a row\n"),
		PrintedCase("try EVAL '1 1)'; say so $!.is-compile-time", "True\n"),
		PrintedCase("{ EVAL '1 1)'; CATCH { when X::Comp { say 'caught' } } }", "caught\n"),
		// An undeclared routine in a text run from a procedure has the line of the text and an absolute path
		PrintedCase(
			"sub g { EVAL 'nope()' }; try g(); say $!.^name; say $!.line; say so $!.filename ~~ / ^ '/' /",
			"X::Undeclared::Symbols\n1\nTrue\n"),
		PrintedCase(
			#"sub g { EVAL "my \$a = 1;\nnope()" }; try g(); say $!.^name; say $!.line"#,
			"X::Undeclared::Symbols\n2\n"),
	]

	@Test("the error is an exception of the program with the fields of the compiler", arguments: EvalCompilationErrorProgramTests.cases)
	func error(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("EVAL: the policy of consent")
struct EvalPolicyProgramTests {
	@Test("EVAL of a value that is not a literal needs consent, and the error is found before anything runs", arguments: [
		"say 'before'; my $c = '1'; say EVAL $c",
		"sub never($c) { EVAL $c }; say 1",
	])
	func noConsent(source: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error?.typeName.hasPrefix("X::SecurityPolicy::Eval") == true, "\(String(describing: result.error))")
		#expect(result.printed == "", "\(source.debugDescription)")
	}

	@Test("the error says what to do", arguments: [
		"my $c = '1'; say EVAL $c",
	])
	func message(source: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error?.message.contains("MONKEY-SEE-NO-EVAL") == true, "\(String(describing: result.error))")
	}

	@Test("consent is given by the pragma, by MONKEY and by Test", arguments: [
		PrintedCase("use MONKEY-SEE-NO-EVAL; my $c = '1 + 1'; say EVAL $c", "2\n"),
		PrintedCase("use MONKEY; my $c = '1 + 2'; say EVAL $c", "3\n"),
		PrintedCase("use Test; my $c = '1 + 3'; say EVAL $c", "4\n"),
		// Consent given in an outer scope reaches the procedures inside it
		PrintedCase("use MONKEY-SEE-NO-EVAL; sub f($c) { EVAL $c }; say f('2')", "2\n"),
	])
	func consent(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	@Test("a literal needs no consent")
	func literal() throws {
		try expectPrinted(PrintedCase("say EVAL '1 + 2'", "3\n"))
	}

	// The text is asked like any other unit: the pragma of the program does
	// not reach it, a pragma written in the text does.
	@Test("EVAL inside the text of an EVAL asks for consent of its own", arguments: [
		// Without consent anywhere, and with the pragma only in the program: the outer EVAL throws
		PrintedCase("my $y = '1'; try EVAL 'EVAL $y'; say $! ~~ X::SecurityPolicy::Eval", "True\n"),
		PrintedCase("my $y = '1'; try EVAL 'EVAL $y'; say $! ~~ X::Comp", "True\n"),
		PrintedCase(
			"use MONKEY-SEE-NO-EVAL; my $y = '1'; try EVAL 'EVAL $y'; say $! ~~ X::SecurityPolicy::Eval", "True\n"),
		// The pragma in the text, and a literal in the text
		PrintedCase("my $y = '1'; say EVAL 'use MONKEY-SEE-NO-EVAL; EVAL $y'", "1\n"),
		PrintedCase("my $y = '2'; say EVAL 'use MONKEY; EVAL $y'", "2\n"),
		PrintedCase(#"say EVAL 'EVAL "3"'"#, "3\n"),
	])
	func policyInText(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	// `use Test` gives consent that a text sees at every depth, because the
	// text sees the scope of its caller; the pragma does not travel to a text,
	// and a `use Test` inside a block reaches no further than the block.
	@Test("consent given by use Test reaches the texts at every depth", arguments: [
		PrintedCase("use Test; my $y = '1'; say EVAL 'EVAL $y'", "1\n"),
		PrintedCase(#"use Test; my $y = '1'; say EVAL 'EVAL \'EVAL $y\''"#, "1\n"),
	])
	func consentFromTest(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	@Test("the pragma does not reach a text three levels down, and a use Test in a block does not reach outside it", arguments: [
		#"use MONKEY-SEE-NO-EVAL; my $y = '1'; try EVAL 'EVAL \'EVAL $y\''; say $! ~~ X::SecurityPolicy::Eval"#,
		#"use MONKEY-SEE-NO-EVAL; my $y = '1'; try EVAL 'EVAL \'EVAL $y\''; say $! ~~ X::Comp"#,
		"{ use Test; }; my $y = '1'; try EVAL 'EVAL $y'; say $! ~~ X::SecurityPolicy::Eval",
	])
	func consentDoesNotTravel(source: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "True\n", "\(source.debugDescription)")
	}

	// A string with an interpolation is not a literal; one without is.
	@Test("a string made by interpolation or by joining is not a literal", arguments: [
		"my $x = 1; say EVAL \"1 + $x\"",
		"say EVAL '4' ~ '2'",
	])
	func notLiteral(source: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error?.typeName.hasPrefix("X::SecurityPolicy::Eval") == true, "\(String(describing: result.error))")
		#expect(result.printed == "", "\(source.debugDescription)")
	}

	@Test("a double-quoted string without interpolation is a literal, and consent covers one with it", arguments: [
		PrintedCase(#"say EVAL "1 + 2""#, "3\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; my $x = 1; say EVAL "1 + $x""#, "2\n"),
	])
	func doubleQuoted(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("EVAL: an error of the text that has no role of compile errors gets it")
struct EvalMixedRoleProgramTests {
	// The policy error has no X::Comp of its own; the exception that reaches
	// the program is that class with the role mixed in.
	@Test("the policy error is an X::Comp as well, and has the fields of one")
	func policyError() throws {
		let source = """
			my $y = '1';
			try EVAL 'EVAL $y';
			say $! ~~ X::Comp;
			say $! ~~ X::SecurityPolicy::Eval;
			say $!.^name;
			say $!.line;
			say so $!.filename ~~ / '/EVAL_' \\d+ $ /;
			say so $!.is-compile-time;
			say so $!.message ~~ / ^ 'EVAL is a very dangerous function' /;
			say $!.payload;
			say so $!.message ~~ / ^ \\N+ \\n \\N+ \\n \\N+ $ /;
			"""
		try expectPrinted(
			PrintedCase(
				source,
				"True\nTrue\nX::SecurityPolicy::Eval+{X::Comp}\n1\nTrue\nTrue\nTrue\nEVAL is a very dangerous function!!!\nTrue\n"))
	}

	// The language names a different class here (one that has the role from
	// the start); the two answers of `~~` agree, the name is that of this program.
	@Test("a construct not done yet in the text is an X::NYI that is an X::Comp")
	func notYetImplemented() throws {
		try expectPrinted(
			PrintedCase(
				"try EVAL 'my $y ::= 1'; say $!.^name; say $! ~~ X::NYI; say $! ~~ X::Comp",
				"X::NYI+{X::Comp}\nTrue\nTrue\n"))
	}

	@Test("a class that has the role already keeps its name")
	func nameKept() throws {
		try expectPrinted(
			PrintedCase("try EVAL '1 1'; say $!.^name; say $! ~~ X::Comp", "X::Syntax::Confused\nTrue\n"))
	}

	@Test("two such errors in a row are two exceptions that do not share their fields")
	func twoInARow() throws {
		let source = """
			my $y = '1';
			try EVAL 'EVAL $y';
			my $first = $!;
			try EVAL 'EVAL $y';
			my $second = $!;
			say $first.^name;
			say $second.^name;
			say $first.filename ne $second.filename;
			say $first.line;
			say $second.line;
			"""
		try expectPrinted(
			PrintedCase(source, "X::SecurityPolicy::Eval+{X::Comp}\nX::SecurityPolicy::Eval+{X::Comp}\nTrue\n1\n1\n"))
	}

	@Test("many such errors in a loop, each of them with both classes")
	func inALoop() throws {
		let source = """
			my $y = '1'; my $ok = 0; my $i = 0;
			while $i < 50 { try EVAL 'EVAL $y'; $ok++ if $! ~~ X::Comp && $! ~~ X::SecurityPolicy::Eval; $i++ }
			say $ok
			"""
		try expectPrinted(PrintedCase(source, "50\n"))
	}
}

@Suite("Programs: given")
struct GivenProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("given 5 { say $_ }", "5\n"),
		PrintedCase("given 3 { when 3 { say 'three' }; default { say 'other' } }", "three\n"),
		PrintedCase("given 4 { when 3 { say 'three' }; default { say 'other' } }", "other\n"),
		// The value of the statement is that of the block
		PrintedCase("sub f { given 2 { when 2 { 'two' } } }; say f()", "two\n"),
		PrintedCase("sub f($x) { given $x { when 1 { 'one' }; default { 'many' } } }; say f(1), f(9)", "onemany\n"),
		PrintedCase("sub f { given 5 { $_ + 1 } }; say f()", "6\n"),
		// No `when` matched: False
		PrintedCase("sub f { given 5 { when 3 { 'x' } } }; say f()", "False\n"),
		PrintedCase("sub f { $_ = 5; when 3 { 'x' } }; say f()", "False\n"),
		// The topic is the value itself, and does not outlive the statement
		PrintedCase("my $x = 1; given $x { $_ = 5 }; say $x", "5\n"),
		PrintedCase("$_ = 1; given 2 { }; say $_", "1\n"),
		PrintedCase("given 7 -> $n { say $n * 2 }", "14\n"),
		// A matching `when` leaves the block
		PrintedCase("given 1 { when 1 { say 'a' }; say 'b' }", "a\n"),
		PrintedCase(
			"sub f($x) { given $x { when 1 { return 'one' }; default { return 'many' } }; 'end' }; say f(1), f(2)",
			"onemany\n"),
		// As a modifier
		PrintedCase("say $_ given 5;", "5\n"),
		PrintedCase("say .uc given 'abc';", "ABC\n"),
	]

	@Test("given sets the topic and when and default choose", arguments: GivenProgramTests.cases)
	func given(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: the fields of a failed assignment")
struct AssignmentTypeCheckProgramTests {
	@Test("the exception of a wrong type in an assignment has the value, the type and the name", arguments: [
		PrintedCase(
			#"try { my Int $x = "a" }; say $!.^name, " ", $!.got.raku, " ", $!.expected.raku, " ", $!.symbol.raku"#,
			"X::TypeCheck::Assignment \"a\" Int \"\\$x\"\n"),
		PrintedCase(
			#"my Int $y = 1; try { $y = "a" }; say $!.symbol.raku, " ", $!.message"#,
			"\"\\$y\" Type check failed in assignment to $y; expected Int but got Str (\"a\")\n"),
	])
	func fields(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: Bool::True and use lib")
struct BoolAndLibraryProgramTests {
	@Test("the values of Bool are reached through the name of the type", arguments: [
		PrintedCase("say Bool::True; say Bool::False; say Bool::True ~~ Bool; say so Bool::False", "True\nFalse\nTrue\nFalse\n"),
		PrintedCase("say Bool::True.WHAT", "(Bool)\n"),
	])
	func boolValues(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	@Test("use lib names directories that need not exist when the program may reach the system", arguments: [
		PrintedCase("use lib 'x'; say 1", "1\n"),
		PrintedCase("use lib <x y>; say 2", "2\n"),
	])
	func useLib(_ testCase: PrintedCase) throws {
		let host = try CollectedInterpreter(configuration: fullAccessConfiguration())
		let result = host.interpreter.run(testCase.source)
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(host.output.text == testCase.printed)
	}

	@Test("use lib with a directory the host did not name is denied when the program may not reach the system", arguments: [
		"use lib 'x'; say 1", "use lib <x y>; say 2",
	])
	func useLibDenied(code: String) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, code)
		#expect(error.typeName == "X::RakuKit::Denied", "\(error)")
		#expect(host.output.text.isEmpty)
	}
}

@Suite("EVAL inside a method: self and the attributes")
struct EvalInMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("class A { has $.a = 5; method m { EVAL '$!a + self.a' } }; say A.new.m", "10\n"),
		PrintedCase("class A { has $.a = 5; method m { EVAL '$.a' } }; say A.new.m", "5\n"),
		// The text writes to the very attribute of the object
		PrintedCase("class A { has $.a = 5; method m { EVAL '$!a = 7'; $!a } }; say A.new.m", "7\n"),
		PrintedCase(
			"class A { has $.a = 5; method m { EVAL '$!a = 7'; self } }; my $o = A.new; $o.m; say $o.a", "7\n"),
		PrintedCase(
			"class A { has @.b = 1, 2, 3; method m { EVAL '@!b.elems + $?CLASS.^name.chars' } }; say A.new.m", "4\n"),
		// A closure and a routine the text makes keep self
		PrintedCase("class A { has $.a = 5; method m { EVAL 'my $f = { $!a }; $f()' } }; say A.new.m", "5\n"),
		PrintedCase("class A { has $.a = 5; method m { EVAL 'sub s() { self.a }; s()' } }; say A.new.m", "5\n"),
		// From a block and from a procedure inside the method, and from a text inside a text
		PrintedCase("class A { has $.a = 5; method m { my $r; { $r = EVAL '$!a + 1' }; $r } }; say A.new.m", "6\n"),
		PrintedCase("class A { has $.a = 5; method m { my $r; sub s { EVAL '$!a * 2' }; s() } }; say A.new.m", "10\n"),
		PrintedCase("class A { has $.a = 5; method m { EVAL 'EVAL q[$!a]' } }; say A.new.m", "5\n"),
		// The attribute is the one of the class the method is written in
		PrintedCase(
			"class A { has $.a = 5; method m { EVAL '$!a' } }; class B is A { has $.a2 = 9 }; say B.new.m", "5\n"),
		PrintedCase(
			"class A { has $.a = 5; method m { EVAL '$!a' } }; class B is A { has $.a = 9 }; say B.new.m", "5\n"),
		// A method of a role, on an instance of the class and of a subclass of it
		PrintedCase("role R { has $.r = 5; method m { EVAL '$!r' } }; class C does R { }; say C.new.m", "5\n"),
		PrintedCase(
			"role R { has $.r = 5; method m { EVAL '$!r' } }; class C does R { }; class D is C { }; say D.new.m", "5\n"),
		PrintedCase(
			"role R { has $.r = 5 }; class C does R { has $.c = 2; method m { EVAL '$!c * 10 + $!r' } }; say C.new.m",
			"25\n"),
		// A method of a role reads the attribute of an intermediate class, from an instance of a subclass
		PrintedCase(
			"role R { method m { EVAL '$!c' } }; class C does R { has $.c = 4 }; class D is C { }; say D.new.m",
			"4\n"),
		PrintedCase(
			"""
			role R { has $.r = 5; method m { EVAL '$!c * 10 + $!r' } }; class C does R { has $.c = 4 }; \
			class D is C { has $.d = 1 }; say D.new.m
			""",
			"45\n"),
		// Many texts in a row: the object and the type the context carries stay alive
		PrintedCase(
			"class A { has $.a = 5; method m { my $t = 0; my $i = 0; while $i < 200 { $t += EVAL('$!a + self.a'); $i++ }; $t } }; say A.new.m",
			"2000\n"),
	]

	@Test("the text sees self and the attributes of the method that runs it", arguments: EvalInMethodProgramTests.cases)
	func inMethod(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	// The language finds this only when the code runs; here the text is
	// compiled with the attributes of the class in view, so the exception
	// is the one of an undeclared attribute.
	@Test("an attribute the class does not have is an exception of EVAL that can be caught")
	func unknownAttribute() throws {
		try expectPrinted(
			PrintedCase(
				"class A { has $.a = 5; method m { EVAL '$!nope' } }; try A.new.m; say $!.^name",
				"X::Attribute::Undeclared\n"))
	}

	// The language finds a wrong name only when the code runs, and says it is an
	// ad hoc error; here it is the exception of an undeclared attribute, also when
	// the class has a role.
	@Test("a wrong attribute name in a class with a role is an exception of EVAL that can be caught")
	func unknownAttributeWithRole() throws {
		try expectPrinted(
			PrintedCase(
				"role R { has $.r = 5 }; class C does R { method m { EVAL '$!nope' } }; try C.new.m; say $!.^name",
				"X::Attribute::Undeclared\n"))
	}

	@Test("outside a method there is no self and no attribute", arguments: [
		PrintedCase("try EVAL 'self'; say $!.^name", "X::Syntax::Self::WithoutObject\n"),
		PrintedCase("sub f { EVAL '$!a' }; try f(); say $!.^name", "X::Syntax::NoSelf\n"),
	])
	func outsideMethod(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: CALLER:: as the context of EVAL")
struct CallerContextProgramTests {
	// The procedure that asks for the context of its caller is called by name.
	// The caller has an EVAL of its own so that the language keeps its
	// variables where the text can find them.
	static let cases: [PrintedCase] = [
		PrintedCase(
			"""
			use MONKEY-SEE-NO-EVAL;
			sub peek($code) { EVAL $code, context => CALLER:: }
			sub user { my $secret = 42; EVAL '1'; peek('$secret') }
			say user()
			""",
			"42\n"),
		PrintedCase(
			"""
			use MONKEY-SEE-NO-EVAL;
			sub poke($code) { EVAL $code, context => CALLER:: }
			sub user { my $s = 1; EVAL '1'; poke('$s = 8'); $s }
			say user()
			""",
			"8\n"),
		PrintedCase(
			"""
			use MONKEY-SEE-NO-EVAL;
			sub peek($code) { EVAL $code, context => CALLER:: }
			sub user($secret) { EVAL '1'; peek('$secret * 2') }
			say user(5)
			""",
			"10\n"),
		// The context is that of the nearest caller, not of one further down the stack
		PrintedCase(
			"""
			use MONKEY-SEE-NO-EVAL;
			sub peek($code) { EVAL $code, context => CALLER:: }
			sub inner { my $v = 3; EVAL '1'; peek('$v + 1') }
			sub outer { my $v = 100; EVAL '1'; inner() }
			say outer()
			""",
			"4\n"),
		PrintedCase(
			"""
			use MONKEY-SEE-NO-EVAL;
			sub peek($code) { EVAL $code, context => CALLER:: }
			my $top = 6;
			say peek('$top * 2')
			""",
			"12\n"),
	]

	@Test("the text sees the variables of the place the procedure was called from", arguments: CallerContextProgramTests.cases)
	func callerContext(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
