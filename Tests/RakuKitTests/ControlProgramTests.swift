// Programs with handlers, loop control and calls on the topic, run through
// the public API: what goes to the error output, and the errors a program
// ends with. The output of the many small programs is in the vector files
// (`catch`, `loopcontrol`, `phasers`); expected values come from running the
// language.

import RakuKit
import Testing

@Suite("Programs: calls on the topic")
struct TopicCallProgramTests {
	@Test("a call on the topic is a call on $_", arguments: [
		(".say for 1, 2", "1\n2\n"),
		("for 1, 2 { .say }", "1\n2\n"),
		("for 'ab', 'c' { say .chars }", "2\n1\n"),
		("{ die 'x'; CATCH { default { say .message } } }", "x\n"),
		("{ die 'x'; CATCH { default { say .message.chars } } }", "1\n"),
	] as [(String, String)])
	func topicCalls(_ source: String, _ expected: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error == nil, "\(source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == expected, "\(source.debugDescription)")
	}
}

@Suite("Programs: when and default")
struct WhenProgramTests {
	// `when` matches the topic with ACCEPTS, a method of the library.
	@Test("when and default decide, and no match means the exception goes on", arguments: [
		("my $r = 0; { die 'x'; CATCH { when X::AdHoc { $r = 1 } } }; say $r", "1\n"),
		("my $r = 0; { die 'x'; CATCH { when X::NYI { $r = 1 }; default { $r = 2 } } }; say $r", "2\n"),
		("my $r = 0; try { { die 'x'; CATCH { when X::NYI { $r = 1 } } }; $r = 2 }; say $r", "0\n"),
		("my $r = 0; for 1, 2, 3 { when 2 { $r += 10 }; default { $r += 1 } }; say $r", "12\n"),
		("my $r = 0; for 1, 2, 3 { when 1 { $r += 1 }; when 2 { $r += 10 }; $r += 100 }; say $r", "111\n"),
		("my $r = 0; $_ = 3; END { say $r }; when 3 { $r = 1 }; $r = 2", "1\n"),
	] as [(String, String)])
	func whenPrograms(_ source: String, _ expected: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error == nil, "\(source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == expected, "\(source.debugDescription)")
	}

	// A CATCH directly in a try block takes the place of the try's catch-all,
	// so an exception the CATCH does not match leaves the try as well.
	@Test("a CATCH in a try block replaces what the try catches")
	func catchReplacesTry() throws {
		let host = try CollectedInterpreter()
		let result = host.run("my $r = 0; try { die 'x'; CATCH { when X::NYI { $r = 1 } } }; say $r")
		#expect(result.error?.typeName == "X::AdHoc")
		#expect(result.error?.message == "x")
		#expect(result.printed == "")
	}
}

@Suite("Programs: what the error output gets")
struct ControlErrorOutputTests {
	@Test("a warning nobody takes goes to the error output with one line of trace, and the program goes on")
	func plainWarning() throws {
		let host = try CollectedInterpreter()
		let result = host.run("warn 'careful'; say 'after'")
		#expect(result.error == nil)
		#expect(result.printed == "after\n")
		#expect(host.errors.text.hasPrefix("careful\n  in block <unit> at -e line 1"), "\(host.errors.text.debugDescription)")
	}

	@Test("the trace of a warning names the routine it was given in")
	func warningInRoutine() throws {
		let host = try CollectedInterpreter()
		let result = host.run("sub g { warn 'w' }; g(); say 'after'")
		#expect(result.error == nil)
		#expect(host.errors.text.hasPrefix("w\n  in sub g at -e line 1"), "\(host.errors.text.debugDescription)")
	}

	@Test("a warning taken by CONTROL does not reach the error output")
	func takenWarning() throws {
		let host = try CollectedInterpreter()
		let result = host.run("{ warn 'w'; CONTROL { default { say 'taken' } } }")
		#expect(result.error == nil)
		#expect(result.printed == "taken\n")
		#expect(host.errors.text.isEmpty, "\(host.errors.text.debugDescription)")
	}

	@Test("next, last and redo outside of a loop end the program with a control-flow error", arguments: ["next", "last", "redo"])
	func outsideOfALoop(_ word: String) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "say 'before'; \(word)")
		#expect(error.typeName == "X::ControlFlow")
		#expect(error.message == "\(word) without loop construct")
		#expect(host.output.text == "before\n")
	}

	@Test("a label that no running loop has is a labeled control-flow error")
	func unknownLabel() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "FOO: for 1 { }; sub f { last FOO }; f()")
		#expect(error.typeName == "X::ControlFlow")
		#expect(error.message == "labeled last without loop construct")
	}

	@Test("an error thrown by the runtime cannot be resumed")
	func runtimeErrorsAreNotResumable() throws {
		let host = try CollectedInterpreter()
		let result = host.run("{ 5.nonesuch; CATCH { default { try .resume; say $!.message } } }")
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "This exception is not resumable\n")
	}

	@Test("a control exception other than a warning cannot be resumed")
	func controlIsNotResumable() throws {
		let host = try CollectedInterpreter()
		let result = host.run("for 1 { last; CONTROL { default { try .resume; say $!.message } } }")
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "This exception is not resumable\n")
	}

	@Test("an exception caught before and resumed after its handler ended is too late")
	func resumeOutsideAHandler() throws {
		let host = try CollectedInterpreter()
		let result = host.run("my $e; try { die 'x'; CATCH { default { $e = $_ } } }; try $e.resume; say $!.message")
		#expect(result.printed == "Too late to resume this exception\n", "\(result.printed.debugDescription)")
	}
}

@Suite("Programs: the exception of a handler and the program")
struct HandlerProgramTests {
	@Test("an exception no handler takes ends the program, after the END blocks, with the class it had")
	func unmatchedException() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "END { say 'end' }; { die 'x'; CATCH { when X::NYI { say 'no' } } }")
		#expect(error.typeName == "X::AdHoc")
		#expect(error.message == "x")
		#expect(host.output.text == "end\n")
	}

	@Test("two handlers of one kind in a block are an error of the program text, and nothing runs")
	func twoHandlers() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "say 'no'; { CATCH { default { } }; CATCH { default { } } }")
		#expect(error.typeName == "X::Phaser::Multiple")
		#expect(host.output.text.isEmpty)
	}

	@Test("the exception of a failed BEGIN stops the compilation, and nothing of the program runs")
	func failedBegin() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "say 'no'; BEGIN { die 'x' }")
		#expect(error.typeName == "X::Comp::BeginTime")
		#expect(host.output.text.isEmpty)
	}

	@Test("a failed INIT stops the program, and the END blocks do not run")
	func failedInit() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "END { say 'end' }; INIT { die 'boom' }; say 'main'")
		#expect(error.typeName == "X::AdHoc")
		#expect(error.message == "boom")
		#expect(host.output.text.isEmpty)
	}

	@Test("exit inside BEGIN ends the program with its status, running nothing else")
	func exitInBegin() throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("say 'no'; BEGIN { say 'b'; exit 3 }")
		#expect(result.error == nil)
		#expect(result.exitStatus == 3)
		#expect(host.output.text == "b\n")
	}
}

@Suite("Programs: resumed throws, rethrown controls and BEGIN")
struct ResumeAndRethrowProgramTests {
	// A throw that was resumed has no value of its own to give: the code that
	// uses the value of `.throw` gets Nil, as the value of `die` does.
	@Test("the value of a resumed .throw is Nil")
	func resumedThrowGivesNil() throws {
		let host = try CollectedInterpreter()
		let result = host.run("try { die 'x' }; my $e = $!; { my $r = $e.throw; say $r.defined; say 'after'; CATCH { default { .resume } } }")
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "False\nafter\n")
	}

	// A control exception keeps its label when a CONTROL block throws it
	// again, so the loop that has the label takes it.
	@Test("a rethrown last with a label ends the loop that has the label")
	func rethrownLabelReachesItsLoop() throws {
		let host = try CollectedInterpreter()
		let result = host.run("my $c = 0; OUT: for 1, 2 { for 3, 4 { $c++; last OUT; CONTROL { default { .rethrow } } } }; say $c")
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "1\n")
	}

	@Test("a rethrown next without a label is taken by the nearest loop")
	func rethrownNextReachesTheLoop() throws {
		let host = try CollectedInterpreter()
		let result = host.run("my $c = 0; for 1, 2, 3 { next if $_ == 2; $c++; CONTROL { default { .rethrow } } }; say $c")
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "2\n")
	}

	// The code of a BEGIN is compiled apart from the unit; a procedure of the
	// unit is not known to it yet.
	@Test("a BEGIN that calls a procedure of its own unit is not implemented yet")
	func beginCallsProcedureOfTheUnit() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "sub f { 1 }; BEGIN { f() }")
		#expect(error.typeName == "X::NYI")
		#expect(host.output.text.isEmpty)
	}
}
