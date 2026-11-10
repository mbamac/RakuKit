// `say`, `print` and the method `.say`: what they write, to which channel,
// and what they return.
//
// Expected texts come from running the language, not from the code under
// test.

import RakuKitCore
import Testing

// Native methods of user-defined types, to see which method the printing
// routines ask for.

private func customGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
	runtime.heap.makeStr("[1]")
}

private func customStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
	runtime.heap.makeStr("<str>")
}

private func failingGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
	throw runtime.fail(.invalidOperand, "gist failed")
}

/// A call of `say` or `print` with the text it writes to the standard output.
struct PrintCase: Sendable, CustomTestStringConvertible {
	let routine: String
	let operands: [Operand]
	let output: String

	init(_ routine: String, _ operands: [Operand], _ output: String) {
		self.routine = routine
		self.operands = operands
		self.output = output
	}

	var testDescription: String {
		let arguments = operands.map(\.testDescription).joined(separator: ", ")
		return "\(routine)(\(arguments)) writes \(output.debugDescription)"
	}
}

let sayCases: [PrintCase] = [
	PrintCase("say", [.int(1), .int(2), .int(3)], "123\n"),
	PrintCase("say", [.text("ok 9")], "ok 9\n"),
	PrintCase("say", [.text("")], "\n"),
	PrintCase("say", [.int(-42)], "-42\n"),
	PrintCase("say", [.bool(true)], "True\n"),
	PrintCase("say", [.bool(false)], "False\n"),
	PrintCase("say", [.nilValue], "Nil\n"),
	PrintCase("say", [.typeObject("Int")], "(Int)\n"),
	PrintCase("say", [.typeObject("Mu")], "(Mu)\n"),
	PrintCase("say", [.text("a"), .typeObject("Int")], "a(Int)\n"),
	// A Num prints in its shortest form, an exponent from 1e16.
	PrintCase("say", [.num(1), .text(" "), .num(0.5), .text(" "), .num(1e16)], "1 0.5 1e+16\n"),
	PrintCase("say", [.num(-0.0), .num(.infinity), .num(.nan)], "-0InfNaN\n"),
]

let printCases: [PrintCase] = [
	PrintCase("print", [.int(1), .int(2), .int(3), .text("\n")], "123\n"),
	PrintCase("print", [.text("a"), .text("b")], "ab"),
	PrintCase("print", [.text("")], ""),
	PrintCase("print", [.bool(true)], "True"),
	PrintCase("print", [.num(1.5)], "1.5"),
	PrintCase("print", [.text("[1] "), .int(2)], "[1] 2"),
]

struct OutputTests {
	@Test("say writes the gists joined without a separator and a line end", arguments: HeapMode.allCases, sayCases)
	func sayWritesGists(_ mode: HeapMode, _ printCase: PrintCase) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let reply = try callRoutine(&runtime, printCase.routine, printCase.operands)
		#expect(reply.matches(.bool(true)), "\(printCase.testDescription); got \(reply)")
		let output = sink.standardOutput
		let errors = sink.standardError
		#expect(output == printCase.output, "\(printCase.testDescription)")
		#expect(errors.isEmpty)
	}

	@Test("print writes the strings joined without a separator", arguments: HeapMode.allCases, printCases)
	func printWritesStrings(_ mode: HeapMode, _ printCase: PrintCase) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let reply = try callRoutine(&runtime, printCase.routine, printCase.operands)
		#expect(reply.matches(.bool(true)), "\(printCase.testDescription); got \(reply)")
		let output = sink.standardOutput
		let errors = sink.standardError
		#expect(output == printCase.output, "\(printCase.testDescription)")
		#expect(errors.isEmpty)
	}

	@Test("print of Nil prints nothing for it and warns on the error channel", arguments: HeapMode.allCases)
	func printOfNilWarns(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let reply = try callRoutine(&runtime, "print", [.text("["), .nilValue, .text("]\n")])
		#expect(reply.matches(.bool(true)), "got \(reply)")
		let output = sink.standardOutput
		let errors = sink.standardError
		#expect(output == "[]\n")
		#expect(errors.hasPrefix("Use of Nil in string context\n"))
	}

	@Test("print of a type object prints nothing for it and warns on the error channel", arguments: HeapMode.allCases)
	func printOfTypeObjectWarns(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let reply = try callRoutine(&runtime, "print", [.text("<"), .typeObject("Str"), .text(">")])
		#expect(reply.matches(.bool(true)), "got \(reply)")
		let output = sink.standardOutput
		let errors = sink.standardError
		#expect(output == "<>")
		#expect(errors.hasPrefix(undefinedStringWarning("Str")))
	}

	// MARK: The method

	@Test(".say writes the gist of the invocant and a line end", arguments: HeapMode.allCases)
	func methodSayWritesTheGist(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let operands: [(Operand, String)] = [
			(.int(5), "5\n"),
			(.int(11), "11\n"),
			(.text("ok 3"), "ok 3\n"),
			(.num(1e16), "1e+16\n"),
			(.bool(true), "True\n"),
			(.nilValue, "Nil\n"),
			(.typeObject("Int"), "(Int)\n"),
		]
		var expectedOutput = ""
		for (operand, text) in operands {
			let reply = callMethodNamed(&runtime, "say", on: operand)
			#expect(reply.matches(.bool(true)), "say of \(operand.testDescription); got \(reply)")
			expectedOutput += text
		}
		let output = sink.standardOutput
		let errors = sink.standardError
		#expect(output == expectedOutput)
		#expect(errors.isEmpty)
	}

	// MARK: Containers

	@Test("say and print read the content of a container", arguments: HeapMode.allCases)
	func printingReadsContainers(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let number = try makeContainer(&runtime, holding: .int(42))
		let text = rootedText(&runtime, "text")
		let textBox = try makeContainer(&runtime, holding: text)
		let sayReply = try callRoutine(&runtime, "say", values: [number, textBox])
		let printReply = try callRoutine(&runtime, "print", values: [textBox, number])
		let methodReply = callMethodNamed(&runtime, "say", on: textBox)
		#expect(sayReply.matches(.bool(true)), "got \(sayReply)")
		#expect(printReply.matches(.bool(true)), "got \(printReply)")
		#expect(methodReply.matches(.bool(true)), "got \(methodReply)")
		let output = sink.standardOutput
		#expect(output == "42text\ntext42text\n")
	}

	// MARK: Channels

	@Test("output goes to the channel it belongs to, in order", arguments: HeapMode.allCases)
	func outputKeepsChannelsApart(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		_ = try callRoutine(&runtime, "say", [.text("a")])
		_ = try callRoutine(&runtime, "print", [.nilValue])
		_ = try callRoutine(&runtime, "print", [.text("b")])
		let events = sink.events
		#expect(events.first == OutputEvent(channel: .standardOutput, text: "a\n"))
		#expect(events.last == OutputEvent(channel: .standardOutput, text: "b"))
		let channels = events.map(\.channel)
		#expect(channels.contains(.standardError))
		let output = sink.standardOutput
		#expect(output == "a\nb")
	}

	@Test("output without a handler is dropped without failing", arguments: HeapMode.allCases)
	func outputWithoutHandlerIsDropped(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		runtime.outputHandler = nil
		let reply = try callRoutine(&runtime, "say", [.text("lost")])
		#expect(reply.matches(.bool(true)), "got \(reply)")
		let events = sink.events
		#expect(events.isEmpty)
	}

	// MARK: Methods of user-defined types

	@Test("say asks every argument for its own gist", arguments: HeapMode.allCases)
	func sayUsesTheGistMethod(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let type = try runtime.defineType(name: "Widget", parents: [.any])
		runtime.addMethod("gist", to: type, customGist)
		let instance = makeInstance(&runtime, of: type)
		let text = rootedText(&runtime, "foo")
		let reply = try callRoutine(&runtime, "say", values: [instance, text])
		#expect(reply.matches(.bool(true)), "got \(reply)")
		let output = sink.standardOutput
		#expect(output == "[1]foo\n")
	}

	@Test(".say asks the invocant for its own gist", arguments: HeapMode.allCases)
	func methodSayUsesTheGistMethod(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let type = try runtime.defineType(name: "Widget", parents: [.any])
		runtime.addMethod("gist", to: type, customGist)
		let instance = makeInstance(&runtime, of: type)
		let reply = callMethodNamed(&runtime, "say", on: instance)
		#expect(reply.matches(.bool(true)), "got \(reply)")
		let output = sink.standardOutput
		#expect(output == "[1]\n")
	}

	@Test("print asks every argument for its own string", arguments: HeapMode.allCases)
	func printUsesTheStrMethod(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let type = try runtime.defineType(name: "Widget", parents: [.any])
		runtime.addMethod("Str", to: type, customStr)
		runtime.addMethod("gist", to: type, customGist)
		let instance = makeInstance(&runtime, of: type)
		let text = rootedText(&runtime, "foo")
		let reply = try callRoutine(&runtime, "print", values: [instance, text])
		#expect(reply.matches(.bool(true)), "got \(reply)")
		let output = sink.standardOutput
		#expect(output == "<str>foo")
	}

	@Test("say writes nothing when a gist fails", arguments: HeapMode.allCases)
	func sayWritesNothingWhenGistFails(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let type = try runtime.defineType(name: "Broken", parents: [.any])
		runtime.addMethod("gist", to: type, failingGist)
		let instance = makeInstance(&runtime, of: type)
		let text = rootedText(&runtime, "before")
		let reply = try callRoutine(&runtime, "say", values: [text, instance])
		#expect(reply.fault?.code == .invalidOperand, "got \(reply)")
		#expect(reply.fault?.message == "gist failed", "got \(reply)")
		let events = sink.events
		#expect(events.isEmpty)
	}
}
