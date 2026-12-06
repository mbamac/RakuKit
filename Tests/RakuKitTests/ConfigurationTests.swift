// Tests of the settings an interpreter is created with: what a program is
// told about its arguments and its environment, what it may reach, that two
// interpreters share none of it, and the handler that gives it its input.

import Foundation
import RakuKit
import Testing

/// A file in a directory of its own, removed when the value goes away.
private final class ScratchFile {
	let url: URL

	init(text: String) throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rakukit-config-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		url = directory.appendingPathComponent("data.txt")
		try Data(text.utf8).write(to: url)
	}

	deinit {
		try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
	}

	var path: String {
		url.path
	}
}

@Suite("Configuration: the initial settings")
struct InitialConfigurationTests {
	@Test("the initial settings give an isolated interpreter")
	func initialSettings() {
		let configuration = Interpreter.Configuration()
		#expect(configuration.systemAccess == .none)
		#expect(configuration.arguments.isEmpty)
		#expect(configuration.modulePaths.isEmpty)
		#expect(configuration.preloadedModules.isEmpty)
		#expect(configuration.environment == nil)
		#expect(configuration.workingDirectory == nil)
		#expect(configuration.executablePath == nil)
	}

	@Test("an interpreter made without settings has no arguments, an empty environment and no access to files")
	func plainInterpreterIsIsolated() throws {
		let host = try CollectedInterpreter()
		#expect(try host.evaluate("@*ARGS.elems").int == 0)
		#expect(try host.evaluate("%*ENV.elems").int == 0)
		#expect(try host.evaluate("%*ENV<PATH>:exists").bool == false)
		#expect(try host.evaluate("%*ENV<HOME>:exists").bool == false)
	}

	@Test("an interpreter made with the initial settings is the same as one made without")
	func explicitInitialSettings() throws {
		let host = try CollectedInterpreter(configuration: Interpreter.Configuration())
		#expect(try host.evaluate("@*ARGS.elems").int == 0)
		#expect(try host.evaluate("%*ENV.elems").int == 0)
		let file = try ScratchFile(text: "secret")
		let error = try raisedError(host.interpreter, "slurp('\(file.path)')")
		#expect(error.typeName == "X::RakuKit::Denied", "\(error)")
	}
}

@Suite("Configuration: arguments and environment")
struct ArgumentsAndEnvironmentTests {
	@Test("the arguments are @*ARGS, in order, as text")
	func arguments() throws {
		var configuration = Interpreter.Configuration()
		configuration.arguments = ["alpha", "b c", "zażółć", ""]
		let host = try CollectedInterpreter(configuration: configuration)
		#expect(try host.evaluate("@*ARGS.elems").int == 4)
		#expect(try host.evaluate("@*ARGS[0]").string == "alpha")
		#expect(try host.evaluate("@*ARGS[1]").string == "b c")
		#expect(try host.evaluate("@*ARGS[2]").string == "zażółć")
		#expect(try host.evaluate("@*ARGS[3]").string == "")
		#expect(try host.evaluate("@*ARGS.join('|')").string == "alpha|b c|zażółć|")
	}

	@Test("an argument that looks like a number can be used as one")
	func numericArguments() throws {
		var configuration = Interpreter.Configuration()
		configuration.arguments = ["41"]
		let host = try CollectedInterpreter(configuration: configuration)
		#expect(try host.evaluate("@*ARGS[0] + 1").int == 42)
	}

	@Test("the arguments are the same in every program the interpreter runs")
	func argumentsStay() throws {
		var configuration = Interpreter.Configuration()
		configuration.arguments = ["a", "b"]
		let host = try CollectedInterpreter(configuration: configuration)
		for _ in 0..<3 {
			#expect(try host.evaluate("@*ARGS.elems").int == 2)
		}
		let result = host.interpreter.run("say @*ARGS.join('+')")
		#expect(result.error == nil)
		#expect(host.output.text == "a+b\n")
	}

	@Test("the environment of the settings is %*ENV, whatever the access to the system is", arguments: [Interpreter.SystemAccess.none, .full])
	func environment(_ access: Interpreter.SystemAccess) throws {
		var configuration = Interpreter.Configuration()
		configuration.systemAccess = access
		configuration.environment = ["RAKUKIT_A": "1", "RAKUKIT_B": "dwa żółwie"]
		let host = try CollectedInterpreter(configuration: configuration)
		#expect(try host.evaluate("%*ENV<RAKUKIT_A>").string == "1")
		#expect(try host.evaluate("%*ENV<RAKUKIT_B>").string == "dwa żółwie")
		#expect(try host.evaluate("%*ENV.elems").int == 2)
		#expect(try host.evaluate("%*ENV<PATH>:exists").bool == false)
		#expect(try host.evaluate("%*ENV<RAKUKIT_NOPE>:exists").bool == false)
	}

	@Test("an empty environment is empty even when the program may reach the system")
	func emptyEnvironmentUnderFullAccess() throws {
		var configuration = fullAccessConfiguration()
		configuration.environment = [:]
		let host = try CollectedInterpreter(configuration: configuration)
		#expect(try host.evaluate("%*ENV.elems").int == 0)
	}

	@Test("without an environment of its own a program with full access sees the environment of the process")
	func processEnvironment() throws {
		let host = try CollectedInterpreter(configuration: fullAccessConfiguration())
		#expect(try host.evaluate("%*ENV<PATH>.defined").bool == true)
		let expected = ProcessInfo.processInfo.environment["PATH"]
		#expect(try host.evaluate("%*ENV<PATH>").string == expected)
	}

	@Test("what the program stores in %*ENV stays in the program")
	func writesStayInside() throws {
		var configuration = Interpreter.Configuration()
		configuration.environment = ["RAKUKIT_K": "original"]
		let first = try CollectedInterpreter(configuration: configuration)
		let second = try CollectedInterpreter(configuration: configuration, sharingSlotWith: first)
		try first.evaluate("%*ENV<RAKUKIT_K> = 'changed'; %*ENV<RAKUKIT_NEW> = 'new'")
		#expect(try first.evaluate("%*ENV<RAKUKIT_K>").string == "changed")
		#expect(try second.evaluate("%*ENV<RAKUKIT_K>").string == "original")
		#expect(try second.evaluate("%*ENV<RAKUKIT_NEW>:exists").bool == false)
		#expect(getenv("RAKUKIT_NEW") == nil)
		// The settings value is a copy: changing it afterwards changes nothing.
		configuration.environment = ["RAKUKIT_K": "later"]
		#expect(try second.evaluate("%*ENV<RAKUKIT_K>").string == "original")
	}

	@Test("settings that name a directory, a program and modules are accepted")
	func otherSettings() throws {
		var configuration = Interpreter.Configuration()
		configuration.workingDirectory = "/tmp"
		configuration.executablePath = "/usr/local/bin/host-program"
		configuration.modulePaths = ["/nonexistent/modules"]
		configuration.preloadedModules = []
		let host = try CollectedInterpreter(configuration: configuration)
		#expect(try host.evaluate("1 + 1").int == 2)
	}
}

@Suite("Configuration: access to the system")
struct SystemAccessTests {
	@Test("without access a program that reads a file gets an exception it can catch")
	func deniedFile() throws {
		let file = try ScratchFile(text: "secret")
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "slurp('\(file.path)')")
		#expect(error.typeName == "X::RakuKit::Denied", "\(error)")
		#expect(error.message.contains("slurp"), "\(error.message)")
		#expect(error.kind == .execution)
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	@Test("the denial is an exception: try and CATCH take it, and the program goes on")
	func deniedFileIsCaught() throws {
		let file = try ScratchFile(text: "secret")
		let host = try CollectedInterpreter()
		try host.evaluate("try { slurp('\(file.path)'); 1 }; say $!.^name; say 'after'")
		#expect(host.output.text == "X::RakuKit::Denied\nafter\n", "\(host.output.text.debugDescription)")
		try host.evaluate("{ slurp('\(file.path)'); CATCH { when X::RakuKit::Denied { say 'denied' } } }; say 'next'")
		#expect(host.output.text.hasSuffix("denied\nnext\n"), "\(host.output.text.debugDescription)")
	}

	@Test("a file that is not there is denied, not missing, when the program has no access")
	func deniedBeforeLooking() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "slurp('/nonexistent/rakukit/file.txt')")
		#expect(error.typeName == "X::RakuKit::Denied", "\(error)")
	}

	@Test("with full access the same program reads the file")
	func fullAccessReads() throws {
		let file = try ScratchFile(text: "line one\nline two\n")
		let host = try CollectedInterpreter(configuration: fullAccessConfiguration())
		#expect(try host.evaluate("slurp('\(file.path)')").string == "line one\nline two\n")
	}

	@Test("two interpreters with different settings keep to their own")
	func isolation() throws {
		let file = try ScratchFile(text: "shared file")
		var restricted = Interpreter.Configuration()
		restricted.arguments = ["a1"]
		restricted.environment = ["RAKUKIT_WHO": "closed"]
		var unrestricted = fullAccessConfiguration()
		unrestricted.arguments = ["b1", "b2"]
		unrestricted.environment = ["RAKUKIT_WHO": "open"]
		let first = try CollectedInterpreter(configuration: restricted)
		let second = try CollectedInterpreter(configuration: unrestricted, sharingSlotWith: first)
		#expect(try first.evaluate("@*ARGS.join(',')").string == "a1")
		#expect(try second.evaluate("@*ARGS.join(',')").string == "b1,b2")
		#expect(try first.evaluate("%*ENV<RAKUKIT_WHO>").string == "closed")
		#expect(try second.evaluate("%*ENV<RAKUKIT_WHO>").string == "open")
		#expect(try second.evaluate("slurp('\(file.path)')").string == "shared file")
		let error = try raisedError(first.interpreter, "slurp('\(file.path)')")
		#expect(error.typeName == "X::RakuKit::Denied", "\(error)")
		// Asking again after the other one has worked changes nothing.
		#expect(try second.evaluate("slurp('\(file.path)')").string == "shared file")
		#expect(try raisedError(first.interpreter, "slurp('\(file.path)')").typeName == "X::RakuKit::Denied")
	}

	@Test("a program run as a script is denied the same way and ends with the error")
	func deniedInAScript() throws {
		let file = try ScratchFile(text: "secret")
		let host = try CollectedInterpreter()
		let result = host.interpreter.run("slurp('\(file.path)'); say 'not reached'")
		#expect(result.error?.typeName == "X::RakuKit::Denied", "\(String(describing: result.error))")
		#expect(result.exitStatus == nil)
		#expect(!host.output.text.contains("not reached"))
		#expect(host.errors.text.contains("slurp"), "\(host.errors.text.debugDescription)")
	}
}

@Suite("Configuration: input")
struct InputHandlerTests {
	@Test("an interpreter has no input handler until the host gives one")
	func noHandlerInitially() throws {
		let host = try CollectedInterpreter()
		#expect(host.interpreter.input == nil)
	}

	@Test("the handler the host sets is the one it reads back, and nil takes it away")
	func handlerRoundTrip() throws {
		let host = try CollectedInterpreter()
		host.interpreter.input = { "a piece of input" }
		let handler = try #require(host.interpreter.input)
		#expect(handler() == "a piece of input")
		host.interpreter.input = nil
		#expect(host.interpreter.input == nil)
	}

	@Test("setting a handler does not disturb a program that reads nothing")
	func handlerIsHarmless() throws {
		let host = try CollectedInterpreter()
		host.interpreter.input = { nil }
		#expect(try host.evaluate("1 + 2").int == 3)
	}
}
