// Tests of `evaluate` with the name of a source and of `run`, which runs a
// program the way a command runs a script: the result tells the error and
// the exit status apart, the message of an error is written before the
// blocks that run at the end, and the interpreter stays usable.

import Foundation
import RakuKit
import Testing

@Suite("Interpreter: the name of a source")
struct SourceNameTests {
	@Test("a program told its source is called x.raku sees that name from a routine")
	func namedSource() throws {
		let host = try CollectedInterpreter()
		let value = try host.interpreter.evaluate("sub f { callframe(1).file() }\nf()", sourceName: "./sub/x.raku")
		#expect(value.string == "./sub/x.raku")
	}

	@Test("without a name the source is called -e")
	func unnamedSource() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("sub f { callframe(1).file() }\nf()")
		#expect(value.string == "-e")
		let explicitNil = try host.interpreter.evaluate("sub f { callframe(1).file() }\nf()", sourceName: nil)
		#expect(explicitNil.string == "-e")
	}

	@Test("every call has its own name")
	func nameIsPerCall() throws {
		let host = try CollectedInterpreter()
		let first = try host.interpreter.evaluate("sub f { callframe(1).file() }\nf()", sourceName: "one")
		let second = try host.interpreter.evaluate("sub g { callframe(1).file() }\ng()", sourceName: "two")
		#expect(first.string == "one")
		#expect(second.string == "two")
	}

	@Test("the line of the call is the line in the named source")
	func lineOfTheCall() throws {
		let host = try CollectedInterpreter()
		let value = try host.interpreter.evaluate("sub f { callframe(1).line() }\n\nf()", sourceName: "n")
		// The line of a frame is a string.
		#expect(value.string == "3")
	}
}

@Suite("Interpreter: run")
struct RunTests {
	@Test("a program that ends well has neither an error nor a status")
	func success() throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("say 'ok'")
		#expect(result.error == nil)
		#expect(result.exitStatus == nil)
		#expect(host.output.text == "ok\n")
	}

	@Test("a die is an error with its class and message, and there is no status")
	func died() throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("die 'boom'")
		#expect(result.error?.typeName == "X::AdHoc")
		#expect(result.error?.message == "boom")
		#expect(result.exitStatus == nil)
	}

	@Test("exit is a status and not an error")
	func exited() throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("say 'a'; exit 3; say 'b'")
		#expect(result.error == nil)
		#expect(result.exitStatus == 3)
		#expect(host.output.text == "a\n")
	}

	@Test("an error and a status together: exit in an END block after a die")
	func bothAtOnce() throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("END { exit 5 }; die 'boom'")
		#expect(result.error?.message == "boom")
		#expect(result.exitStatus == 5)
	}

	@Test("a status is not cut to 8 bits")
	func statusIsNotCut() throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("exit 256")
		#expect(result.error == nil)
		#expect(result.exitStatus == 256)
	}

	@Test("an error of the syntax is the error of the result")
	func syntaxError() throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("1;\n$nope")
		#expect(result.error?.typeName == "X::Undeclared")
		#expect(result.error?.line == 2)
		#expect(result.exitStatus == nil)
	}

	@Test("the message of an error is written before the blocks that run at the end")
	func messageBeforeEnd() throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("END { note 'end' }; die 'boom'")
		let pieces = host.errors.pieces
		let boom = pieces.firstIndex { $0.contains("boom") }
		let end = pieces.firstIndex { $0.contains("end") }
		#expect(boom != nil, "\(pieces)")
		#expect(end != nil, "\(pieces)")
		if let boom, let end {
			#expect(boom < end, "\(pieces)")
		}
		#expect(result.error?.message == "boom")
	}

	@Test("run does not throw and keeps no value")
	func noValue() throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("1 + 2")
		#expect(result.error == nil)
		#expect(result.exitStatus == nil)
		#expect(host.output.text.isEmpty)
	}

	@Test("the next run after an exit starts without the status")
	func statusDoesNotStay() throws {
		let host = try CollectedInterpreter()
		let first = host.interpreter.run("exit 3")
		let second = host.interpreter.run("say 'again'")
		let third = host.interpreter.run("try { die 'x' }; say $!.message")
		#expect(first.exitStatus == 3)
		#expect(second.exitStatus == nil)
		#expect(second.error == nil)
		#expect(third.error == nil)
		#expect(host.output.text == "again\nx\n")
	}

	@Test("run names its source for the program")
	func namedRun() throws {
		let host = try CollectedInterpreter()
		_ = host.interpreter.run("sub f { say callframe(1).file() }\nf()", sourceName: "script.raku")
		#expect(host.output.text == "script.raku\n")
	}

	@Test("a failed test of the Test module gives the status 1 and names the source and the line")
	func testModule() throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("use Test;\nplan 1;\nok 0, 'a';\n", sourceName: "x.t")
		#expect(result.exitStatus == 1)
		#expect(host.output.text == "1..1\nnot ok 1 - a\n")
		#expect(host.errors.text.contains("# at x.t line 3"), "\(host.errors.text.debugDescription)")
	}
}

@Suite("Interpreter: run in more settings")
struct RunSettingsTests {
	@Test("run can be called from a thread other than the one that made the interpreter")
	func fromAnotherThread() throws {
		let host = try CollectedInterpreter()
		let interpreter = host.interpreter
		let box = ThreadResultBox<Interpreter.ProgramResult>()
		let done = DispatchSemaphore(value: 0)
		let thread = Thread {
			box.value = interpreter.run("say 'from a thread'; exit 4")
			done.signal()
		}
		thread.start()
		done.wait()
		let result = try #require(box.value)
		#expect(result.error == nil)
		#expect(result.exitStatus == 4)
		#expect(host.output.text == "from a thread\n")
	}

	@Test("an error of the syntax is written on the error output as well as given in the result")
	func syntaxErrorIsWritten() throws {
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("1;\n$nope")
		#expect(result.error?.typeName == "X::Undeclared")
		#expect(host.errors.text.contains("nope"), "\(host.errors.text.debugDescription)")
		#expect(host.output.text.isEmpty)
	}

	@Test("a program run without a name sees -e from callframe")
	func unnamedRun() throws {
		let host = try CollectedInterpreter()
		_ = host.interpreter.run("sub f { say callframe(1).file() }\nf()")
		#expect(host.output.text == "-e\n")
	}

	@Test("results are equal when the same program ended the same way, and different when it did not")
	func resultsAreEquatable() throws {
		let first = try CollectedInterpreter().interpreter.run("die 'boom'")
		let second = try CollectedInterpreter().interpreter.run("die 'boom'")
		let other = try CollectedInterpreter().interpreter.run("die 'other'")
		let fine = try CollectedInterpreter().interpreter.run("1")
		let exitThree = try CollectedInterpreter().interpreter.run("exit 3")
		let exitFour = try CollectedInterpreter().interpreter.run("exit 4")
		#expect(first == second)
		#expect(first != other)
		#expect(first != fine)
		#expect(exitThree == (try CollectedInterpreter().interpreter.run("exit 3")))
		#expect(exitThree != exitFour)
		#expect(fine != exitThree)
	}

	@Test("the diagnostics of the Test module name the source given to evaluate")
	func testModuleThroughEvaluate() throws {
		let host = try CollectedInterpreter()
		_ = try host.interpreter.evaluate("use Test;\nplan 1;\nok 0, 'a';\n", sourceName: "y.t")
		#expect(host.output.text == "1..1\nnot ok 1 - a\n")
		#expect(host.errors.text.contains("# Failed test 'a'"), "\(host.errors.text.debugDescription)")
		#expect(host.errors.text.contains("# at y.t line 3"), "\(host.errors.text.debugDescription)")
	}
}

@Suite("Interpreter: evaluate and exit")
struct EvaluateExitTests {
	@Test("a program that ends in exit gives Nil, which a host cannot read as a simple value")
	func exitGivesNil() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("say 'a'; exit 3; say 'b'")
		#expect(value.int == nil)
		#expect(value.string == nil)
		#expect(value.bool == nil)
		#expect(host.output.text == "a\n")
	}

	@Test("an error is thrown after the END blocks, and nothing is written to the error output for it")
	func errorThrownAfterEnd() throws {
		let host = try CollectedInterpreter()
		do {
			_ = try host.evaluate("END { say 'end' }; die 'boom'")
			Issue.record("the program ran without an error")
		} catch let error as RakuError {
			#expect(error.message == "boom")
		}
		#expect(host.output.text == "end\n")
		#expect(host.errors.text.isEmpty, "\(host.errors.text.debugDescription)")
	}

	@Test("the calls that name no source work as they did")
	func calledAsBefore() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("1 + 2")
		#expect(value.int == 3)
	}
}
