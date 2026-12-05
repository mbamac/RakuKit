// `Failure` and the trace of an error nothing caught, run as whole programs
// through the public API.
//
// Expected output comes from running the language; the programs are in
// `t/agents/test-writer/e11eval/cases-failure.txt` and
// `t/agents/test-writer/e11eval/trace/`, which a script there runs. A trace
// of an `EVAL` shows the frame of the text and the frame that called it.
// The places where this program differs from the language on purpose say so.

import RakuKit
import Testing

private func expectOutput(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

@Suite("Programs: Failure")
struct FailureProgramTests {
	static let cases: [PrintedCase] = [
		// Looking at a failure: the answer is false, and the failure counts as handled
		PrintedCase("sub f { fail \"bad\" }; say f().defined", "False\n"),
		PrintedCase("sub f { fail \"bad\" }; say so f()", "False\n"),
		PrintedCase("sub f { fail \"bad\" }; say ?f(); say !f()", "False\nTrue\n"),
		PrintedCase("sub f { fail \"bad\" }; my $r = f(); say $r.handled; say $r.Bool; say $r.handled", "False\nFalse\nTrue\n"),
		PrintedCase("sub f { fail \"bad\" }; my $r = f(); say $r.exception.message; say $r.handled", "bad\nFalse\n"),
		PrintedCase("sub f { fail \"bad\" }; my $r = f(); say $r ~~ Failure", "True\n"),
		PrintedCase("sub f { fail \"bad\" }; my $r = f(); say $r.exception.payload", "bad\n"),
		// Not looking at it, or only keeping it
		PrintedCase("sub f { fail \"bad\" }; my @a = f(), 1; say @a.elems; say @a[1]", "2\n1\n"),
		PrintedCase("sub f { fail \"bad\" }; say f() // 5", "5\n"),
		// Using it throws its exception
		PrintedCase("sub f { fail \"bad\" }; try { f(); say 1 }; say $!.message", "bad\n"),
		PrintedCase("sub f { fail \"bad\" }; try { say f() }; say $!.message", "bad\n"),
		PrintedCase("sub f { fail \"bad\" }; try { my $x = f() + 1 }; say $!.message", "bad\n"),
		// try: the value is Nil, and the exception is in $!
		PrintedCase("sub f { fail \"bad\" }; try f(); say $!.message; say $!.^name", "bad\nX::AdHoc\n"),
		PrintedCase("sub f { fail \"bad\" }; my $r = try f(); say $r.defined", "False\n"),
		// What follows fail does not run
		PrintedCase("sub f { fail \"bad\"; say 'not reached' }; f().defined; say 'done'", "done\n"),
		// What fail is given
		PrintedCase("sub f { fail }; try { f().Str }; say $!.message", "Failed\n"),
		PrintedCase("sub f { fail 42 }; try { f().Str }; say $!.payload", "42\n"),
		PrintedCase("sub f { for 1 { fail \"x\" } }; try { f().Str }; say $!.message", "x\n"),
		// Outside a routine fail is die
		PrintedCase("try { fail \"oops\" }; say $!.message", "oops\n"),
		// Failure.new
		PrintedCase("my $r = Failure.new; say $r.exception.message", "Failed\n"),
		PrintedCase("my $r = Failure.new(\"txt\"); say $r.exception.message", "txt\n"),
		// A handled failure
		PrintedCase("sub f { fail \"bad\" }; my $r = f(); $r.Bool; say +$r", "NaN\n"),
		PrintedCase("sub f { fail \"bad\" }; my $r = f(); $r.Bool; say so ~$r ~~ / ^ '(HANDLED) bad' /", "True\n"),
		PrintedCase("sub f { fail \"bad\" }; my $r = f(); $r.Bool; say $r.Int.^name", "Int\n"),
		// A method it has not got throws, handled or not
		PrintedCase("sub f { fail \"bad\" }; my $r = f(); $r.Bool; try { $r.nosuchmethod }; say $!.^name", "X::AdHoc\n"),
	]

	@Test("a failure waits to be looked at, and throws its exception when it is used", arguments: FailureProgramTests.cases)
	func failure(_ testCase: PrintedCase) throws {
		try expectOutput(testCase)
	}

	// `//` and `with` do not mark the failure as handled here; the answer they
	// give is the same, only a later use of the same failure differs.
	@Test("a failure that is looked at by // gives the other side")
	func definedOr() throws {
		try expectOutput(PrintedCase("sub f { fail \"bad\" }; say f() // 5", "5\n"))
	}

	@Test("a failure left in sink context is thrown, and what follows does not run")
	func sunk() throws {
		let host = try CollectedInterpreter()
		let result = host.run("sub f { fail 'bad' }; say 'before'; f(); say 'after'")
		#expect(result.error?.message == "bad", "\(String(describing: result.error))")
		#expect(result.printed == "before\n")
	}
}

@Suite("Programs: failures of the built-in routines")
struct BuiltinFailureProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $f = +"abc"; say $f.WHAT.raku; say so $f; say $f.handled"#, "Failure\nFalse\nTrue\n"),
		PrintedCase(
			#"my $g = +"abc"; say $g.exception.^name; say $g.exception.message"#,
			"X::Str::Numeric\nCannot convert string to number: base-10 number must begin with valid digits or '.' in '<HERE>abc' (indicated by <HERE>)\n"),
		// An operator that needs the number throws at once
		PrintedCase(#"try say +"abc"; say $!.^name"#, "X::Str::Numeric\n"),
		PrintedCase(#"try say "abc" + 1; say $!.^name"#, "X::Str::Numeric\n"),
		PrintedCase(#"say "abc".Int.WHAT.raku; say "abc".Num.WHAT.raku; say "12".Int; say "1.5".Int"#, "Failure\nFailure\n12\n1\n"),
		PrintedCase(
			"my $z = 0; my $a = 1 div $z; say $a.WHAT.raku; say so $a; my $c = 1e0/$z; say $c.WHAT.raku; say so $c",
			"Failure\nFalse\nFailure\nFalse\n"),
		PrintedCase(
			#"my $z = 0; try { my $d = 1 div $z; say $d }; say $!.using.raku, " ", $!.numerator"#, "\"div\" 1\n"),
		// mod throws at once; a Rat with a zero denominator is no failure
		PrintedCase("my $z = 0; try 1 mod $z; say $!.^name", "X::Numeric::DivideByZero\n"),
		PrintedCase("my $q = 1/0; say $q.WHAT.raku; say $q.Num", "Rat\nInf\n"),
	]

	@Test("a text that is no number and a division by zero give a failure", arguments: BuiltinFailureProgramTests.cases)
	func builtin(_ testCase: PrintedCase) throws {
		try expectOutput(testCase)
	}
}

@Suite("Programs: the trace of an error nothing caught")
struct ErrorTraceProgramTests {
	/// Runs a program as the file `prog.raku` and returns what went to the error output.
	private func errorText(_ source: String) throws -> (text: String, failed: Bool) {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run(source, sourceName: "prog.raku")
		return (host.errors.text, result.error != nil)
	}

	@Test("every call that was running is a line, innermost first, and an empty line ends the report", arguments: [
		("sub inner { die 'boom' }\nsub outer { inner() }\nouter();\n",
			"boom\n  in sub inner at prog.raku line 1\n  in sub outer at prog.raku line 2\n  in block <unit> at prog.raku line 3\n\n"),
		("class K { method m { die 'boom' } }\nK.new.m;\n",
			"boom\n  in method m at prog.raku line 1\n  in block <unit> at prog.raku line 2\n\n"),
		("sub f { fail 'bad' }\nf();\n",
			"bad\n  in sub f at prog.raku line 1\n  in block <unit> at prog.raku line 2\n\n"),
	] as [(String, String)])
	func trace(_ source: String, _ expected: String) throws {
		let (text, failed) = try errorText(source)
		#expect(failed)
		#expect(text == expected, "\(source.debugDescription)")
	}

	@Test("a routine that is hidden from the backtrace is not in it")
	func hiddenRoutine() throws {
		let source = "sub h is hidden-from-backtrace { die 'boom' }\nsub o { h() }\no();\n"
		let (text, failed) = try errorText(source)
		#expect(failed)
		#expect(text == "boom\n  in sub o at prog.raku line 2\n  in block <unit> at prog.raku line 3\n\n")
	}

	@Test("a failure used far from where it was made shows both places")
	func failureUsedElsewhere() throws {
		let source = "sub f { fail 'bad' }\nmy $r = f();\nsub g($x) { $x + 1 }\ng($r);\n"
		let (text, failed) = try errorText(source)
		let expected = """
			bad
			  in sub f at prog.raku line 1
			  in block <unit> at prog.raku line 2

			Actually thrown at:
			  in sub g at prog.raku line 3
			  in block <unit> at prog.raku line 4


			"""
		#expect(failed)
		#expect(text == expected)
	}

	// The text of an EVAL is a frame of its own, named by the number of the
	// compilation without the directory, and the frame of the call is under it.
	@Test("the frame of the text of an EVAL is in the trace")
	func evalFrame() throws {
		let source = "sub g { EVAL 'die \"boom\"' }\ng();\n"
		let (text, failed) = try errorText(source)
		let expected = "boom\n  in block <unit> at EVAL_0 line 1\n  in sub g at prog.raku line 1\n  in block <unit> at prog.raku line 2\n\n"
		#expect(failed)
		#expect(text == expected)
	}
}
