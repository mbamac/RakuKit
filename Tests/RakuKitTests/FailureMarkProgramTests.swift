// `Failure` and exceptions as the blocks that run on the way out of a scope
// meet them, run as whole programs: what marks a `Failure` as handled, the
// forms of `die` and `fail`, `.resume` and who may be resumed, control
// exceptions and `CONTROL`, `use fatal`, and the report of an error nothing
// caught (the output streams and the status of the program apart).
//
// Expected values come from running the language. A line that ends with
// `// spec` states a rule fixed on purpose; a line
// that ends with `// pending` needs parts of the generator that are not
// there yet.

import Foundation
import RakuKit
import Testing

private func plain(_ body: String, _ printed: String) -> PrintedCase {
	PrintedCase(body, printed)
}

private func expectPrinted(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

/// A program that ends with an error nothing caught.
struct FailingProgram: Sendable, CustomTestStringConvertible {
	let source: String
	let printed: String
	let typeName: String
	/// The start of the text that goes to the error output.
	let errorStart: String

	init(_ source: String, printed: String = "", typeName: String, errorStart: String) {
		self.source = source
		self.printed = printed
		self.typeName = typeName
		self.errorStart = errorStart
	}

	var testDescription: String { source.debugDescription }
}

private func expectFailing(_ program: FailingProgram, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.interpreter.run(program.source, sourceName: "-e")
	#expect(result.error?.typeName == program.typeName, "\(program.source.debugDescription): \(String(describing: result.error))", sourceLocation: sourceLocation)
	#expect(host.output.text == program.printed, "\(program.source.debugDescription)", sourceLocation: sourceLocation)
	#expect(
		host.errors.text.hasPrefix(program.errorStart), "\(program.source.debugDescription): \(host.errors.text.debugDescription)",
		sourceLocation: sourceLocation)
}

// MARK: Marking a Failure as handled

@Suite("Programs: what handles a Failure")
struct FailureHandlingProgramTests {
	static let cases: [PrintedCase] = [
		plain(#"sub f { fail 'oops' }; my $x = f(); say $x.^name; say $x.handled; say $x.defined; say $x.handled"#, "Failure\nFalse\nFalse\nTrue\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); say $x.so; say $x.handled"#, "False\nTrue\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); say $x.Bool; say $x.handled"#, "False\nTrue\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); say $x.not; say $x.handled"#, "True\nTrue\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); say ?$x; say $x.handled"#, "False\nTrue\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); say !$x; say $x.handled"#, "True\nTrue\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); say defined($x); say $x.handled"#, "False\nTrue\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); say ($x // 'dflt'); say $x.handled"#, "dflt\nTrue\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); with $x { say "with" } else { say "else" }; say $x.handled"#, "else\nTrue\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); without $x { say "without" }; say $x.handled"#, "without\nTrue\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); if $x { say "if" } else { say "else" }; say $x.handled"#, "else\nTrue\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); say $x ~~ Failure; say $x.handled"#, "True\nFalse\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); say $x.exception.^name, " ", $x.exception.message; say $x.handled"#, "X::AdHoc oops\nFalse\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); $x.handled = True; say $x.handled"#, "True\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); my $y = $x; say $y.handled"#, "False\n"),
		plain(#"sub f { fail 'oops' }; my @a = f(), f(); say @a.elems; say @a[0].^name"#, "2\nFailure\n"),
		plain(#"sub f { fail 'oops' }; my $x = f() orelse say "orelse got {.^name} handled={.handled}""#, "orelse got Failure handled=True\n"),
		plain(#"sub f { fail 'oops' }; my $x = f() // 42; say $x"#, "42\n"),
		plain(#"sub f { fail 'oops' }; say (f() || 'alt')"#, "alt\n"),
		plain(#"sub f { fail 'oops' }; f().so; say "so on sunk""#, "so on sunk\n"),
		plain(#"sub f { fail 'oops' }; f() // say "defor""#, "defor\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); $x.so; say $x.self.^name"#, "Failure\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); say $x.WHAT"#, "(Failure)\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); say $x === $x"#, "True\n"),
		plain(#"sub f { fail 'oops' }; my $r = f(); say $r[0].^name, ' ', $r<k>.^name"#, "Failure Failure\n"),
		plain(#"sub f { fail 'x' }; my $r = f(); try $r.sink; say $!.^name, ' ', $!.message, ' ', $r.handled"#, "X::AdHoc x True\n"),
		plain(#"sub f { fail 'x' }; my $r = f(); try $r.sink; try $r.sink; say "second sink: ", $!.^name"#, "second sink: Nil\n"),
		plain(#"my $f = Failure.new('h'); say $f.handled; $f.so; say $f.handled"#, "False\nTrue\n"),
		plain(#"my $r = Failure.new('x'); $r.so; say $r.Str"#, "(HANDLED) x\n\n"),
		plain(#"say (1 div 0).^name"#, "Failure\n"),
	]

	@Test("looking at a Failure with so, defined, //, with, if or orelse handles it; other uses do not", arguments: FailureHandlingProgramTests.cases)
	func handling(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let failCases: [PrintedCase] = [
		plain(#"sub g { fail }; my $x = g(); say $x.exception.message"#, "Failed\n"),
		plain(#"sub g { fail Nil }; my $x = g(); say $x.exception.message.chars"#, "0\n"), // spec
		plain(#"sub g { fail 42 }; my $x = g(); say $x.exception.^name, $x.exception.payload.raku"#, "X::AdHoc42\n"),
		plain(#"sub g { fail 'a', 'b' }; my $x = g(); say $x.exception.message"#, "ab\n"),
		plain(#"sub g { fail X::NYI.new(feature => 'q') }; my $x = g(); say $x.exception.^name"#, "X::NYI\n"),
		plain(#"sub g { fail X::NYI }; my $x = g(); say $x.exception.raku"#, "X::AdHoc.new(payload => \"Failed with undefined X::NYI\")\n"),
		plain(#"sub h { fail 'inner' }; sub g { my $f = h(); fail $f }; my $x = g(); say $x.handled, $x.exception.message"#, "Falseinner\n"),
		plain(#"sub foo { fail 'x' }; my $r = foo(); $r.so; my $r2 = (sub { fail $r })(); say $r2.handled"#, "False\n"),
		plain(#"{ my $d = fail 'outside'; CATCH { default { say "caught: ", .^name, " ", .message } } }"#, "caught: X::AdHoc outside\n"),
		plain(#"sub s1 { sub s2 { fail "foo" }; s2() }; s1(); CATCH { default { say .gist } }"#, "foo\n  in sub s2 at -e line 1\n  in sub s1 at -e line 1\n  in block <unit> at -e line 1\n\n"), // pending
		plain(#"say Failure.new.exception.message; say Failure.new('str').exception.^name"#, "Failed\nX::AdHoc\n"),
		plain(#"sub f { fail 'oops' }; my $x = f(); $x = 5; say "overwritten""#, "overwritten\n"),
	]

	@Test("fail makes a Failure of its arguments and arms a Failure it is given again", arguments: FailureHandlingProgramTests.failCases)
	func failForms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let dieCases: [PrintedCase] = [
		plain(#"try die 'x'; say $!.^name, ' ', $!.message, ' ', $!.payload.raku"#, "X::AdHoc x \"x\"\n"),
		plain(#"try die 42; say $!.^name, ' ', $!.message.raku, ' ', $!.payload.raku, ' ', $!.payload.^name"#, "X::AdHoc \"42\" 42 Int\n"),
		plain(#"try die; say $!.^name, ' ', $!.message.raku, ' ', $!.payload.raku"#, "X::AdHoc \"Died\" \"Died\"\n"),
		plain(#"try die X::AdHoc.new; say $!.message.raku"#, "\"Unexplained error\"\n"),
		plain(#"try die Exception; say $!.^name, ' ', $!.message.raku"#, "X::AdHoc \"Died with undefined Exception\"\n"),
		plain(#"try die X::NYI; say $!.^name, ' ', $!.message.raku"#, "X::AdHoc \"Died with undefined X::NYI\"\n"),
		plain(#"try die Nil; say $!.^name, ' ', $!.message.raku"#, "X::AdHoc \"\"\n"), // spec
		plain(#"try die (1, 2); say $!.^name, ' ', $!.message.raku, ' ', $!.payload.raku"#, "X::AdHoc \"1 2\" (1, 2)\n"),
		plain(#"try { try { die 'inner' }; die }; say $!.message.raku"#, "\"inner\"\n"),
		plain(#"try { try { die 'inner' }; die $! }; say $!.message.raku"#, "\"inner\"\n"),
		plain(#"try die Failure.new('f'); say $!.message"#, "f\n"),
		plain(#"try die X::AdHoc.new(payload => [1,2]); say $!.message.raku, ' ', $!.payload.raku"#, "\"1 2\" [1, 2]\n"),
		plain(#"{ die 'in catch'; CATCH { default { say "\$_ is {.^name}, ", ($_ === $!) } } }"#, "$_ is X::AdHoc, False\n"),
		plain(#"try die 'x'; say $!.Str; say $!.gist.lines.elems"#, "x\n2\n"),
		plain(#"class E is Exception { }; try E.new.throw; say $!.gist.lines[0]"#, "Died with E\n"),
		plain(#"class X::Foo is Exception {}; say X::Foo.new.gist"#, "Unthrown X::Foo with no message\n"), // pending
		plain(#"sub foo { die 'deep' }; sub bar { foo() }; try bar(); print $!.backtrace.Str"#, ""), // the trace of an exception a failed try caught is left empty on purpose
		plain(#"sub f { Backtrace.new.list.elems }; say f() > 1"#, "True\n"),
		// A handler block runs on top of the frames that threw: their variables are visible, and so are their calls.
		plain(#"sub thrower { my $*d = 'deep'; die 'y' }; sub mid { thrower() }; { mid(); CATCH { default { say "dyn: ", $*d } } }"#, "dyn: deep\n"),
		plain(#"sub f { die 'x' }; sub g { f() }; { g(); CATCH { default { say .backtrace.Str.contains('in sub f') ?? 'yes' !! 'no' } } }"#, "yes\n"),
		plain(#"sub f { die 'x' }; sub g { f() }; { g(); CATCH { default { say .backtrace.Str.contains('in sub g') ?? 'yes' !! 'no' } } }"#, "yes\n"),
		plain(#"sub f { die 'x' }; sub g { f() }; { g(); CATCH { default { say .backtrace.Str.lines.elems > 2 ?? 'deep' !! 'shallow' } } }"#, "deep\n"),
		plain(#"say Backtrace.new.^name"#, "Backtrace\n"),
		plain(#"sub foo { die 'deep' }; try foo(); say $!.backtrace.^name"#, "Backtrace\n"),
	]

	@Test("die takes an exception, a text, several values, a type, Nil or a Failure", arguments: FailureHandlingProgramTests.dieCases)
	func dieForms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Resuming

@Suite("Programs: resuming an exception")
struct ResumeProgramTests {
	private static let harness =
		#"sub tr(&code) { my @log; my $outer = 'none'; try { try { CATCH { default { @log.push(.^name); .resume } }; code(); @log.push('continued') }; CATCH { default { $outer = "{.^name}: {.message}" } } }; say @log.join('/') ~ ' | ' ~ $outer }; "#

	private static func resume(_ body: String, _ printed: String) -> PrintedCase {
		PrintedCase(harness + body, printed)
	}

	static let cases: [PrintedCase] = [
		resume(#"tr({ X::AdHoc.new(payload => 'p').throw })"#, "X::AdHoc/continued | none\n"),
		resume(#"tr({ die 'x' })"#, "X::AdHoc/continued | none\n"),
		resume(#"tr({ die X::AdHoc.new(payload => 'q') })"#, "X::AdHoc/continued | none\n"),
		resume(#"tr({ die })"#, "X::AdHoc/continued | none\n"),
		resume(#"tr({ sub fl { fail 'f' }; fl() })"#, "X::AdHoc/continued | none\n"),
		resume(#"tr({ [1, 2].AT-POS(-1) })"#, "X::OutOfRange/continued | none\n"),
		resume(#"tr({ sub pp { PRE False; 1 }; pp() })"#, "X::Phaser::PrePost/continued | none\n"),
		resume(#"tr({ X::NYI.new(feature => 'x').throw })"#, "X::NYI/continued | none\n"),
		resume(#"tr({ my class A { }; A.new.nosuchmethod })"#, "X::Method::NotFound | X::AdHoc: This exception is not resumable\n"), // spec
		resume(#"tr({ my $x := 5; $x = 6 })"#, "X::AdHoc | X::AdHoc: This exception is not resumable\n"),
		resume(#"tr({ my $e = X::AdHoc.new(payload => 'r'); try $e.throw; $e.rethrow })"#, "X::AdHoc | X::AdHoc: Too late to resume this exception\n"),
		plain(#"my $c = 0; try { CATCH { default { $c++; .resume } }; die 'x' }; say $c"#, "1\n"),
		plain(#"my $c = 0; try { CATCH { default { $c++; .resume } }; Failure.new('foo').sink; $c += 10 }; say $c"#, "11\n"),
		plain(#"my $r = ''; { CONTROL { when CX::Warn { $r ~= 'w'; .resume } }; warn 'a'; $r ~= 'x' }; say $r"#, "wx\n"),
		plain(#"{ CONTROL { when CX::Warn { say "R21 warn caught: {.message}"; .resume } }; warn 'w1'; say "R21 continued after warn" }"#, "R21 warn caught: w1\nR21 continued after warn\n"),
		plain(#"try { try { CATCH { default { .resume } }; my class A { }; A.new.nosuchmethod }; CATCH { default { say "R22: {.^name} message={.message.raku}" } } }"#, "R22: X::AdHoc message=\"This exception is not resumable\"\n"),
		// The text of a refusal is thrown where the resume was, so a handler is not shown it twice.
		plain(#"my $n = 0; try { try { CATCH { default { $n++; .resume } }; my class A { }; A.new.nosuchmethod }; CATCH { default { } } }; say $n"#, "1\n"), // spec
	]

	@Test("an exception thrown by die, throw or a Failure can be resumed, one thrown inside the machine cannot", arguments: ResumeProgramTests.cases)
	func resuming(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Control exceptions

@Suite("Programs: control exceptions")
struct ControlExceptionProgramTests {
	static let cases: [PrintedCase] = [
		plain(#"sub w { { return 5; CONTROL { default { say "saw {.^name}" } } }; 'fell' }; say w()"#, "saw CX::Return\nfell\n"),
		plain(#"sub w { return 5; CONTROL { default { say "saw {.^name}" } } }; say w()"#, "saw CX::Return\nNil\n"),
		plain(#"my @l; { take 5; @l.push('after take'); CONTROL { when CX::Take { @l.push("take caught"); .resume } } }; say @l"#, "[take caught after take]\n"),
		plain(#"{ CONTROL { when CX::Warn { say "msg: ", .message.raku, " bt: ", .backtrace.^name; .resume } }; warn 'gw' }"#, "msg: \"gw\" bt: Backtrace\n"),
		plain(#"{ warn "x"; CONTROL { when CX::Warn { say "w"; } } }; say "after block""#, "w\nafter block\n"),
		plain(#"{ warn "x"; say "inside after warn"; CONTROL { when CX::Warn { say "w (not resumed)"; } } }; say "after block""#, "w (not resumed)\nafter block\n"),
		plain(#"for 1..3 { sub f { next }; f(); say "not here" }; say "done""#, "done\n"),
		plain(#"for 1..3 { { next; say "no" }; say "no2" }; say "done2""#, "done2\n"),
		plain(#"my @r = (1..5).map({ last if $_ == 3; $_ }); say @r"#, "[1 2]\n"),
		plain(#"my @r = (1..5).map({ next if $_ == 3; $_ }); say @r"#, "[1 2 4 5]\n"),
		plain(#"for 1..3 -> $i { (1..3).map({ last if $_ == 2; $_ }).eager; say "i=$i" }"#, "i=1\ni=2\ni=3\n"),
		plain(#"sub foo($x = last) { $x }; my $i = 0; for 1,2,3 { $i++; foo() }; say $i"#, "1\n"),
		plain(#"sub foo($x = next) { $x }; my $i = 0; for 1,2,3 { $i++; foo(); say "no" }; say $i"#, "3\n"),
		plain(#"my $i = 0; for 1..3 { $i++; (1..2).grep({ last }) }; say $i"#, "3\n"),
		plain(#"my $i = 0; for 1..3 { $i++; (1..2).first({ last }) }; say $i"#, "3\n"),
		plain(#"my class CX::Whatever does X::Control { method message { "<whatever>" } }; { CX::Whatever.new.throw; CONTROL { default { say "control {.^name}" } } }"#, "control CX::Whatever\n"), // pending
		plain(#"my class CX::Whatever does X::Control { method message { "<whatever>" } }; try { CX::Whatever.new.throw; CATCH { default { say 'no' } } }; say "after try""#, "no\nafter try\n"), // pending
		plain(#"say CX::Next.new.^name; say CX::Take.new.message; say CX::Emit.new.message; say CX::Done.new.message"#, "CX::Next\n<take control exception>\n<emit control exception>\n<done control exception>\n"),
		plain(#"say gather { take 1; CONTROL { when CX::Take { say "saw take"; } } ; take 2 }"#, "(1 2)\n"), // spec
		// What a CONTROL block can resume: next, last, redo and return thrown by their own routines refuse; the others go on after the throw.
		plain(#"my $r = ''; for 1 { CONTROL { default { $r ~= 'c'; try .resume; $r ~= 'm=' ~ $!.message } }; next; $r ~= 'after' }; say $r"#, "cm=This exception is not resumable\n"),
		plain(#"my $r = ''; for 1 { CONTROL { default { $r ~= 'c'; try .resume; $r ~= 'm=' ~ $!.message } }; last; $r ~= 'after' }; say $r"#, "cm=This exception is not resumable\n"),
		plain(#"my $r = ''; for 1 { CONTROL { default { $r ~= 'c'; try .resume; $r ~= 'm=' ~ $!.message } }; redo if !$r.chars; $r ~= 'after' }; say $r"#, "cm=This exception is not resumable\n"),
		plain(#"my $r = ''; sub f { CONTROL { default { $r ~= 'c'; try .resume; $r ~= 'm=' ~ $!.message } }; return 1; $r ~= 'after' }; f(); say $r"#, "cm=This exception is not resumable\n"),
		plain(#"my $r = ''; { CONTROL { default { $r ~= 'c'; try .resume; $r ~= 'm=' ~ $!.message } }; take 1; $r ~= 'after' }; say $r"#, "cafter\n"),
		plain(#"my $r = ''; { CONTROL { default { $r ~= 'c'; try .resume; $r ~= 'm=' ~ $!.message } }; emit 1; $r ~= 'after' }; say $r"#, "cafter\n"),
		plain(#"my $r = ''; { CONTROL { default { $r ~= 'c'; try .resume; $r ~= 'm=' ~ $!.message } }; done; $r ~= 'after' }; say $r"#, "cafter\n"),
		plain(#"my $r = ''; { CONTROL { default { $r ~= 'c'; try .resume; $r ~= 'm=' ~ $!.message } }; warn 'w'; $r ~= 'after' }; say $r"#, "cafter\n"),
		plain(#"my $r = ''; { CONTROL { default { $r ~= 'c'; try .resume; $r ~= 'm=' ~ $!.message } }; proceed; $r ~= 'after' }; say $r"#, "cafter\n"),
		plain(#"my $r = ''; { CONTROL { default { $r ~= 'c'; try .resume; $r ~= 'm=' ~ $!.message } }; succeed; $r ~= 'after' }; say $r"#, "cafter\n"),
		plain(#"my $r = ''; { CONTROL { default { $r ~= 'c'; try .resume; $r ~= 'm=' ~ $!.message } }; CX::Next.new.throw; $r ~= 'after' }; say $r"#, "cafter\n"),
		plain(#"my $r = ''; for 1 { { CONTROL { default { $r ~= 'c'; try .resume; $r ~= 'm=' ~ $!.message } }; last; $r ~= 'after' } }; say $r"#, "cm=This exception is not resumable\n"),
	]

	@Test("next, last, return, take and warn reach the construct that takes them, CONTROL sees them", arguments: ControlExceptionProgramTests.cases)
	func control(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let failing: [FailingProgram] = [
		FailingProgram("take 1", typeName: "X::ControlFlow", errorStart: "take without gather\n  in block <unit> at -e line 1\n"),
		FailingProgram("sub mention-me() { take 1; }; mention-me", typeName: "X::ControlFlow", errorStart: "take without gather\n  in sub mention-me at -e line 1\n"),
		FailingProgram("succeed", typeName: "X::ControlFlow", errorStart: "succeed without when clause\n"),
		FailingProgram("proceed", typeName: "X::ControlFlow", errorStart: "proceed without when clause\n"),
		FailingProgram("emit 1", typeName: "X::ControlFlow", errorStart: "emit without supply or react\n  in block <unit> at -e line 1\n"),
		FailingProgram("done", typeName: "X::ControlFlow", errorStart: "done without supply or react\n  in block <unit> at -e line 1\n"),
		FailingProgram("return 1", typeName: "X::ControlFlow::Return", errorStart: "Attempt to return outside of any Routine\n"),
		FailingProgram("CX::Next.new.throw; say \"after\"", typeName: "X::ControlFlow", errorStart: "control exception without handler\n"),
		FailingProgram("next; CONTROL { }", typeName: "X::ControlFlow", errorStart: "next without loop construct\n"),
	]

	@Test("a control exception nobody takes is an error that says what was missing", arguments: ControlExceptionProgramTests.failing)
	func nobodyTakes(_ program: FailingProgram) throws {
		try expectFailing(program)
	}

	@Test("a warning without a handler goes to the error output and the program goes on")
	func warnWithoutHandler() throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("warn \"x\"; say \"continued\"", sourceName: "-e")
		#expect(result.error == nil)
		#expect(host.output.text == "continued\n")
		#expect(host.errors.text == "x\n  in block <unit> at -e line 1\n")
	}
}

// MARK: Errors nothing caught

@Suite("Programs: the report of an error nothing caught")
struct UncaughtErrorProgramTests {
	static let failing: [FailingProgram] = [
		FailingProgram("die", typeName: "X::AdHoc", errorStart: "Died\n  in block <unit> at -e line 1\n"),
		FailingProgram("die 'a', 'b', 42", typeName: "X::AdHoc", errorStart: "ab42\n"),
		FailingProgram("die Exception.new", typeName: "Exception", errorStart: "Died with Exception\n"),
		FailingProgram("class E is Exception { }; die E.new", typeName: "E", errorStart: "Died with E\n"),
		FailingProgram("die Failure.new('f')", typeName: "X::AdHoc", errorStart: "f\n"),
		FailingProgram("sub f { fail 'oops' }; my $x = f(); say $x.gist", typeName: "X::AdHoc", errorStart: "oops\n  in sub f at -e line 1\n  in block <unit> at -e line 1\n"),
		FailingProgram("sub f { fail 'oops' }; f(); say \"after sink\"", typeName: "X::AdHoc", errorStart: "oops\n  in sub f at -e line 1\n  in block <unit> at -e line 1\n"),
		FailingProgram("sub f { fail 'oops' }; my $x = f(); sink $x; say \"after sink var\"", typeName: "X::AdHoc", errorStart: "oops\n"),
		FailingProgram("sub f { fail 'oops' }; my $x = f(); say $x + 1", typeName: "X::AdHoc", errorStart: "oops\n"),
		FailingProgram("sub f { fail 'oops' }; for f() { say \"iter\" }", typeName: "X::AdHoc", errorStart: "oops\n"),
		FailingProgram("{ my $d = fail 'outside'; say \"no\" }; say \"after\"", typeName: "X::AdHoc", errorStart: "outside\n  in block <unit> at -e line 1\n"),
		FailingProgram("sub foo { die 'deep' }; sub bar { foo() }; bar()", typeName: "X::AdHoc", errorStart: "deep\n  in sub foo at -e line 1\n  in sub bar at -e line 1\n  in block <unit> at -e line 1\n"),
		FailingProgram("sub foo is hidden-from-backtrace { die 'hid' }; foo()", typeName: "X::AdHoc", errorStart: "hid\n  in block <unit> at -e line 1\n"),
		FailingProgram("END { say 'end ran' }; die 'x'", printed: "end ran\n", typeName: "X::AdHoc", errorStart: "x\n  in block <unit> at -e line 1\n"),
		FailingProgram("UNDO { say 'undone' }; die 'foobar'", printed: "undone\n", typeName: "X::AdHoc", errorStart: "foobar\n"),
		FailingProgram("sub foo { LEAVE { say 'OK' }; die 'foobar' }; foo()", printed: "OK\n", typeName: "X::AdHoc", errorStart: "foobar\n  in sub foo at -e line 1\n  in block <unit> at -e line 1\n"),
		FailingProgram(
			"sub foo() { LEAVE die 'wtf'; LEAVE die 'omg'; }; foo()", typeName: "X::PhaserExceptions",
			// The report does not list the exceptions it stands for yet, so only its first line is expected.
			errorStart: "Multiple exceptions were thrown by LEAVE/POST phasers\n"),
		FailingProgram("INIT die 'in init'; say 'run'", typeName: "X::AdHoc", errorStart: "in init\n"),
	]

	@Test("the message, the calls that were running, and what ran on the way out", arguments: UncaughtErrorProgramTests.failing)
	func report(_ program: FailingProgram) throws {
		try expectFailing(program)
	}

	@Test("a CATCH at the end of the file takes what the program threw")
	func catchOfTheUnit() throws {
		try expectPrinted(plain("die 'x'; CATCH { default { say 'caught at top' } }", "caught at top\n"))
		try expectPrinted(plain("sub foo { die }; foo; CATCH { when * { say 'top-level handler caught' } }", "top-level handler caught\n"))
	}
}

// MARK: use fatal

@Suite("Programs: use fatal")
struct UseFatalProgramTests {
	static let lives: [PrintedCase] = [
		plain(#"sub f { fail 'w' }; sub { use fatal; my $x = f() // 0; say "lives //" }()"#, "lives //\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; my $x = f() || 0; say "lives ||" }()"#, "lives ||\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; my $x = f() && 0; say "lives && ", $x.^name }()"#, "lives && Failure\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; if f() { say 'if' } else { say "lives if-else" } }()"#, "lives if-else\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; unless f() { say "lives unless" } }()"#, "lives unless\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; say f() ?? 1 !! "lives ternary" }()"#, "lives ternary\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; my $x = ?f(); say "lives ? $x" }()"#, "lives ? False\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; my $x = so f(); say "lives so $x" }()"#, "lives so False\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; my $x = !f(); say "lives ! $x" }()"#, "lives ! True\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; my $x = not f(); say "lives not $x" }()"#, "lives not True\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; my $x = defined f(); say "lives defined $x" }()"#, "lives defined False\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; my $x = try f(); say "lives try ", $x.raku, " ", $!.^name }()"#, "lives try Any X::AdHoc\n"),
		plain(#"sub f { fail 'w' }; sub g { my $x = f(); $x.^name }; sub { use fatal; say "inner scope: ", g() }()"#, "inner scope: Failure\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; no fatal; my $x = f(); say "lives no fatal" }()"#, "lives no fatal\n"),
		plain(#"sub f { fail 'w' }; no fatal; my $x = f(); say "no fatal ok""#, "no fatal ok\n"),
		plain(#"sub f { fail 'w' }; sub fs(&c) { use fatal; c() }; sub nf { f() or 42 }; say fs(&nf)"#, "42\n"),
	]

	@Test("under use fatal a Failure that is only asked about the truth is no error", arguments: UseFatalProgramTests.lives)
	func livesOn(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	// Every use below is an error under the pragma; `try` shows what was
	// thrown and keeps the program going. Each line says what the call is.
	static let throwing: [PrintedCase] = [
		plain(#"sub f { fail 'w' }; try { sub { use fatal; my $x = f().defined; say "lives" }() }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; my $x = f().so; say "lives" }() }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; my $x = f() ~~ Failure; say "lives" }() }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; with f() { say "with" } else { say "lives" } }() }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; without f() { say "without" } }() }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; my @a = f(), 1; say "lives" }() }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; say f().^name; say "lives" }() }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; my $x = (f()); say "lives" }() }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; my $x = f; say "lives" }() }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; my $x = Failure.new('n'); say "lives" }() }; say $!.message"#, "n\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; my $x = '12abc'.Int; say "lives" }() }; say $!.^name"#, "X::Str::Numeric\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; my $x = 1 div 0; say "lives" }() }; say $!.^name"#, "X::Numeric::DivideByZero\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; my $x = [1, 2].AT-POS(-1); say "lives" }() }; say $!.^name"#, "X::OutOfRange\n"),
		plain(#"sub f { fail 'w' }; sub g { f() }; try { sub { use fatal; my $x = g(); say "lives" }() }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; my $x = do { f() }; say "lives" }() }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; my $x = f() if True; say "lives" }() }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; return f() }(); say "lives" }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; try { sub { use fatal; f() }(); say "lives" }; say $!.message"#, "w\n"),
		plain(#"sub f { fail 'w' }; sub { use fatal; my $x = f(); say "no" }(); CATCH { default { say "caught type {.^name} msg {.message}" } }"#, "caught type X::AdHoc msg w\n"),
		plain(#"sub f { fail 'w' }; try { use fatal; f(); 1 }; say $!.^name"#, "X::AdHoc\n"),
	]

	@Test("under use fatal every other use of a call that gives a Failure throws it", arguments: UseFatalProgramTests.throwing)
	func throwsAtOnce(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	// The decision of the project: the pragma works in every block of its
	// scope, a bare block and the body of an `if` or `for` included.
	static let blocks: [PrintedCase] = [
		plain(#"sub f { fail 'w' }; { use fatal; my $x = f(); say "no" }; CATCH { default { say "caught {.^name}: {.message}" } }"#, "caught X::AdHoc: w\n"), // spec, pending
		plain(#"sub f { fail 'w' }; { use fatal; { my $x = f(); say "no" } }; CATCH { default { say "caught nested" } }"#, "caught nested\n"), // spec, pending
		plain(#"sub f { fail 'w' }; if 1 { use fatal; my $x = f(); say "no" }; CATCH { default { say "caught if" } }"#, "caught if\n"), // spec, pending
		plain(#"sub f { fail 'w' }; for 1 { use fatal; my $x = f(); say "no" }; CATCH { default { say "caught for" } }"#, "caught for\n"), // spec, pending
		plain(#"sub f { fail 'w' }; { use fatal; try { my $x = f(); say "no" }; say "after try: ", $!.^name }"#, "after try: X::AdHoc\n"), // pending
	]

	@Test("use fatal works in every block of its scope", arguments: UseFatalProgramTests.blocks)
	func inBlocks(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: The tool

@Suite("The command-line tool: phasers and errors")
struct PhaserToolTests {
	private func run(_ source: String) throws -> ToolResult? {
		guard let tool = locateTool() else {
			return nil
		}
		let sandbox = try ToolSandbox()
		return try runTool(tool, ["-e", source], in: sandbox)
	}

	@Test("an exception thrown in an END block is reported, the other END blocks run, and the status is 1")
	func failingEnd() throws {
		guard let result = try run("END { say 'e1' }; END { die 'e2 dies' }; END { say 'e3' }") else {
			return
		}
		#expect(result.standardOutput == "e3\ne1\n")
		#expect(result.standardError.hasPrefix("Some exceptions were thrown in END blocks:\n"), "\(result.standardError.debugDescription)")
		#expect(result.standardError.contains("e2 dies"))
		#expect(result.status == 1)
	}

	@Test("an END block that fails does not hide the message of the error that ended the program")
	func failingEndAfterError() throws {
		guard let result = try run("END { say 'ran' }; die 'first'") else {
			return
		}
		#expect(result.standardOutput == "ran\n")
		#expect(result.standardError.hasPrefix("first\n"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("an exit in an END block sets the status and the other END blocks run")
	func exitInEnd() throws {
		guard let result = try run("END { say 'e1' }; END { exit 7 }; END { say 'e3' }") else {
			return
		}
		#expect(result.standardOutput == "e3\ne1\n")
		#expect(result.status == 7)
	}

	@Test("a program with a failed check ends with the message on the error output and the status 1")
	func failedCheck() throws {
		guard let result = try run("sub p($x) { PRE { $x > 0 }; $x }; say 'before'; p(-1); say 'after'") else {
			return
		}
		#expect(result.standardOutput == "before\n")
		#expect(result.standardError.hasPrefix("Precondition '{ $x > 0 }' failed\n"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("an unhandled Failure used at the end of the program is an error: stdout, stderr and status")
	func unhandledFailure() throws {
		guard let result = try run("sub f { fail 'oops' }; say 'a'; f(); say 'b'") else {
			return
		}
		#expect(result.standardOutput == "a\n")
		#expect(result.standardError == "oops\n  in sub f at -e line 1\n  in block <unit> at -e line 1\n\n")
		#expect(result.status == 1)
	}

	@Test("a warning goes to the error output with the place it came from, and the status is 0")
	func warning() throws {
		guard let result = try run("warn 'x'; say 'continued'") else {
			return
		}
		#expect(result.standardOutput == "continued\n")
		#expect(result.standardError == "x\n  in block <unit> at -e line 1\n")
		#expect(result.status == 0)
	}

	@Test("an uncaught exception from a phaser leaves the output of the phasers that ran")
	func phasersOnTheWayOut() throws {
		guard let result = try run("sub foo { LEAVE { say 'OK' }; die 'foobar' }; foo()") else {
			return
		}
		#expect(result.standardOutput == "OK\n")
		#expect(result.standardError.hasPrefix("foobar\n  in sub foo at -e line 1\n"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}
}
