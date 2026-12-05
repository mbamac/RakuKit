// Tests of the text a program writes and where it goes: the output handler,
// the error handler, changing handlers between calls and the order of what
// is written.

import Foundation
import RakuKit
import Testing

/// A program and the exact text it writes to the standard output.
struct OutputCase: Sendable, CustomTestStringConvertible {
	let source: String
	let output: String

	init(_ source: String, _ output: String) {
		self.source = source
		self.output = output
	}

	var testDescription: String {
		source.debugDescription
	}
}

@Suite("Output: say, print and .say")
struct PrintingTests {
	static let cases: [OutputCase] = [
		OutputCase("say 'ok'", "ok\n"),
		OutputCase("say 1, 2, 3", "123\n"),
		OutputCase("say 'ok ', 4", "ok 4\n"),
		OutputCase("say 'a', 'b', 'c'", "abc\n"),
		OutputCase("say 1 + 2", "3\n"),
		OutputCase("say -5", "-5\n"),
		OutputCase("say 1 < 2", "True\n"),
		OutputCase("say 1 > 2", "False\n"),
		OutputCase("say Int", "(Int)\n"),
		OutputCase("say Nil", "Nil\n"),
		OutputCase("say 'a', Int", "a(Int)\n"),
		OutputCase("print 'a', 'b'", "ab"),
		OutputCase("print 1, 2, 3, \"\\n\"", "123\n"),
		OutputCase("print ''", ""),
		OutputCase("print True", "True"),
		OutputCase("'ok 3'.say", "ok 3\n"),
		OutputCase("5.say", "5\n"),
		OutputCase("(2**4-5).say", "11\n"),
		OutputCase("my $x = 7; $x.say", "7\n"),
		OutputCase("True.say", "True\n"),
		OutputCase("say 'ok ', 10*say 'ok 9'", "ok 9\nok 10\n"),
		OutputCase("say 'zażółć gęślą jaźń'", "zażółć gęślą jaźń\n"),
		OutputCase("say '日本語'", "日本語\n"),
		OutputCase("say \"tab\\there\"", "tab\there\n"),
		OutputCase("say 'a\\nb'", "a\\nb\n"),
		OutputCase("say \"two\\nlines\"", "two\nlines\n"),
		// Lists, arrays and the empty list: the gist of what is written.
		OutputCase("say ()", "()\n"),
		OutputCase("say (1, 2)", "(1 2)\n"),
		OutputCase("say [1, 2]", "[1 2]\n"),
		OutputCase("say []", "[]\n"),
		OutputCase("my @a = 1, 2, 3; say @a", "[1 2 3]\n"),
		OutputCase("my @a = 1, 2, 3; print @a; print \"\\n\"", "1 2 3\n"),
		OutputCase("say 1, (2, 3)", "1(2 3)\n"),
		OutputCase("say <a b>", "(a b)\n"),
		OutputCase("say (if 0 { 1 })", "()\n"),
	]

	@Test("a program writes exactly the text the language prescribes", arguments: PrintingTests.cases)
	func writesText(_ testCase: OutputCase) throws {
		let host = try CollectedInterpreter()
		try host.evaluate(testCase.source)
		#expect(host.output.text == testCase.output, "\(testCase.testDescription)")
		#expect(host.errors.text.isEmpty, "\(testCase.testDescription): \(host.errors.text.debugDescription)")
	}

	@Test("say returns True and print returns True")
	func returnValues() throws {
		let host = try CollectedInterpreter()
		#expect(try host.evaluate("say 'x'").bool == true)
		#expect(try host.evaluate("print 'x'").bool == true)
		#expect(try host.evaluate("'x'.say").bool == true)
	}

	@Test("text written by successive statements arrives in the order of the statements")
	func order() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("say 'a'; print 'b'; say 'c'; print 'd', 'e'; say 'f'")
		#expect(host.output.text == "a\nbc\ndef\n")
		#expect(host.output.pieces.first == "a\n")
	}

	@Test("text from several calls of evaluate arrives in the order of the calls")
	func orderAcrossCalls() throws {
		let host = try CollectedInterpreter()
		for number in 1...5 {
			try host.evaluate("say \(number)")
		}
		#expect(host.output.lines == ["1", "2", "3", "4", "5"])
	}

	@Test("the text of a call is delivered before the call returns")
	func deliveredBeforeReturn() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("say 'now'")
		// No waiting and no second call: the text is already there.
		#expect(host.output.text == "now\n")
	}

	@Test("a handler runs on the interpreter's thread, the same one for every call, never the caller's")
	func handlerThread() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("say 'one'")
		try host.evaluate("say 'two'")
		let threads = host.output.threads
		#expect(threads.count == 2)
		#expect(Set(threads).count == 1)
		#expect(!host.output.anyOnMainThread)
		#expect(!threads.contains(ObjectIdentifier(Thread.current)))
	}
}

// MARK: The error channel

@Suite("Output: warnings and the error handler")
struct WarningOutputTests {
	@Test("printing Nil writes nothing for it and warns on the error handler, not on the output handler")
	func nilInPrint() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("print '[', Nil, \"]\\n\"")
		#expect(host.output.text == "[]\n")
		#expect(host.errors.text.hasPrefix("Use of Nil in string context\n"), "\(host.errors.text.debugDescription)")
	}

	@Test("printing a type object writes nothing for it and warns about the undefined value")
	func typeObjectInPrint() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("print '<', Int, '>'")
		#expect(host.output.text == "<>")
		#expect(host.errors.text.hasPrefix("Use of uninitialized value of type Int in string context."), "\(host.errors.text.debugDescription)")
	}

	@Test("a program that does not warn writes nothing to the error handler")
	func quietProgram() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("say 'a'; print 'b'; say 1 + 2")
		#expect(host.errors.pieces.isEmpty)
	}

	@Test("the error handler can be replaced between calls")
	func replacingTheErrorHandler() throws {
		let host = try CollectedInterpreter()
		let other = OutputCollector()
		try host.evaluate("print Nil")
		host.interpreter.errorOutput = other.handler
		try host.evaluate("print Nil")
		#expect(host.errors.text.hasPrefix("Use of Nil in string context"))
		#expect(other.text.hasPrefix("Use of Nil in string context"))
		#expect(host.errors.pieces.count == 1)
		#expect(other.pieces.count == 1)
	}
}

// MARK: Changing handlers

@Suite("Output: handlers")
struct HandlerTests {
	@Test("a new interpreter has no handlers")
	func noHandlersAtFirst() throws {
		let interpreter = try Interpreter()
		#expect(interpreter.output == nil)
		#expect(interpreter.errorOutput == nil)
	}

	@Test("a handler that was set can be read back, and cleared")
	func setAndClear() throws {
		let interpreter = try Interpreter()
		let collector = OutputCollector()
		interpreter.output = collector.handler
		#expect(interpreter.output != nil)
		interpreter.errorOutput = collector.handler
		#expect(interpreter.errorOutput != nil)
		interpreter.output = nil
		interpreter.errorOutput = nil
		#expect(interpreter.output == nil)
		#expect(interpreter.errorOutput == nil)
	}

	@Test("replacing the output handler between calls sends later text to the new handler only")
	func replacingTheHandler() throws {
		let interpreter = try Interpreter()
		let first = OutputCollector()
		let second = OutputCollector()
		interpreter.output = first.handler
		try interpreter.evaluate("say 'a'")
		interpreter.output = second.handler
		try interpreter.evaluate("say 'b'")
		interpreter.output = first.handler
		try interpreter.evaluate("say 'c'")
		#expect(first.text == "a\nc\n")
		#expect(second.text == "b\n")
	}

	@Test("the output and the error handlers are separate")
	func separateChannels() throws {
		let interpreter = try Interpreter()
		let output = OutputCollector()
		let errors = OutputCollector()
		interpreter.output = output.handler
		interpreter.errorOutput = errors.handler
		try interpreter.evaluate("say 'out'; print Nil; say 'more'")
		#expect(output.text == "out\nmore\n")
		#expect(errors.text.hasPrefix("Use of Nil in string context"))
		#expect(!errors.text.contains("out"))
	}

	@Test("a handler set on one interpreter does not see the output of another")
	func handlersAreNotShared() throws {
		let first = try CollectedInterpreter()
		let second = try CollectedInterpreter(sharingSlotWith: first)
		try first.evaluate("say 'from first'")
		try second.evaluate("say 'from second'")
		#expect(first.output.text == "from first\n")
		#expect(second.output.text == "from second\n")
	}

	@Test("a handler can be replaced from inside itself without harm")
	func replacingFromInsideTheHandler() throws {
		let interpreter = try Interpreter()
		let later = OutputCollector()
		let first = ReplacingHandler(interpreter: interpreter, next: later)
		interpreter.output = first.handler
		try interpreter.evaluate("say 'one'; say 'two'")
		#expect(first.received == ["one\n"])
		#expect(later.text == "two\n")
	}

	@Test("a handler that is slow does not lose or reorder text")
	func slowHandler() throws {
		let interpreter = try Interpreter()
		let collector = OutputCollector()
		let inner = collector.handler
		interpreter.output = { text in
			Thread.sleep(forTimeInterval: 0.002)
			inner(text)
		}
		try interpreter.evaluate("say 1; say 2; say 3; say 4; say 5")
		#expect(collector.lines == ["1", "2", "3", "4", "5"])
	}
}

/// A handler that, on its first piece of text, installs another handler. It
/// sets a handler of the same interpreter; it does not call `evaluate`.
final class ReplacingHandler: @unchecked Sendable {
	private let lock = NSLock()
	private var pieces: [String] = []
	private let interpreter: Interpreter
	private let next: OutputCollector

	init(interpreter: Interpreter, next: OutputCollector) {
		self.interpreter = interpreter
		self.next = next
	}

	var received: [String] {
		lock.withLock { pieces }
	}

	var handler: Interpreter.OutputHandler {
		{ [self] text in
			let first = lock.withLock { () -> Bool in
				pieces.append(text)
				return pieces.count == 1
			}
			if first {
				interpreter.output = next.handler
			}
		}
	}
}
