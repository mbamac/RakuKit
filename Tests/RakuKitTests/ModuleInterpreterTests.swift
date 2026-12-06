// Tests of modules through the public API, with files on a real disk: the
// directories the host names, what `use lib` may name when the program may
// not reach the system, the modules the host has every program import, and
// what stays and what starts anew from one program to the next in one
// interpreter. Every test has a directory of its own, removed afterwards.

import Foundation
import RakuKit
import Testing

/// A directory with module files in it, removed when the value goes away.
final class ModuleDirectory {
	let root: URL

	init() throws {
		root = FileManager.default.temporaryDirectory.appendingPathComponent("rakukit-modules-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
	}

	deinit {
		try? FileManager.default.removeItem(at: root)
	}

	/// The path of the directory.
	var path: String {
		root.path
	}

	/// Writes a file below the directory, with the directories on the way.
	func write(_ relativePath: String, _ text: String) throws {
		let file = root.appendingPathComponent(relativePath)
		try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
		try Data(text.utf8).write(to: file)
	}

	/// A subdirectory path, which need not exist yet.
	func subdirectory(_ name: String) -> String {
		root.appendingPathComponent(name, isDirectory: true).path
	}
}

/// The settings of an interpreter whose modules are in the given directories.
private func settings(
	paths: [String], access: Interpreter.SystemAccess = .none, preloaded: [String] = [], workingDirectory: String? = nil
) -> Interpreter.Configuration {
	var configuration = Interpreter.Configuration()
	configuration.systemAccess = access
	configuration.modulePaths = paths
	configuration.preloadedModules = preloaded
	configuration.workingDirectory = workingDirectory
	return configuration
}

/// A module that answers with the text it is given, to tell directories apart.
private func greeter(_ answer: String) -> String {
	"unit module Greeter;\nsub greet is export { '\(answer)' }"
}

@Suite("Modules through the API: the directories of the host")
struct HostModulePathTests {
	@Test("a module of a directory the host named is loaded although the program may not reach the system")
	func loadedWithoutAccess() throws {
		let directory = try ModuleDirectory()
		try directory.write("Greeter.rakumod", "unit module Greeter;\nsub greet(Str $name) is export { \"hello, $name\" }")
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path]))
		#expect(try host.evaluate("use Greeter; greet('world')").string == "hello, world")
	}

	@Test("the same program may not read a file of that directory")
	func filesStayClosed() throws {
		let directory = try ModuleDirectory()
		try directory.write("Greeter.rakumod", greeter("one"))
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path]))
		#expect(try host.evaluate("use Greeter; greet()").string == "one")
		let error = try raisedError(host.interpreter, "slurp('\(directory.path)/Greeter.rakumod')")
		#expect(error.typeName == "X::RakuKit::Denied", "\(error)")
	}

	@Test("the directories are asked in the order the host gave them")
	func order() throws {
		let first = try ModuleDirectory()
		let second = try ModuleDirectory()
		try first.write("Greeter.rakumod", greeter("first"))
		try second.write("Greeter.rakumod", greeter("second"))
		let forward = try CollectedInterpreter(configuration: settings(paths: [first.path, second.path]))
		#expect(try forward.evaluate("use Greeter; greet()").string == "first")
		let backward = try CollectedInterpreter(configuration: settings(paths: [second.path, first.path]))
		#expect(try backward.evaluate("use Greeter; greet()").string == "second")
	}

	@Test("a module in a package directory, with a nested name")
	func nestedName() throws {
		let directory = try ModuleDirectory()
		try directory.write("Deep/Down/Tool.rakumod", "unit module Deep::Down::Tool;\nsub deep is export { 'deep' }")
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path]))
		#expect(try host.evaluate("use Deep::Down::Tool; deep()").string == "deep")
	}

	@Test("a module that is nowhere is an unsatisfied dependency that names the directories")
	func missing() throws {
		let directory = try ModuleDirectory()
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path]))
		let error = try raisedError(host.interpreter, "use Missing")
		#expect(error.typeName == "X::CompUnit::UnsatisfiedDependency", "\(error)")
		#expect(error.message.hasPrefix("Could not find Missing in:"), "\(error.message)")
		#expect(error.message.contains(directory.path), "\(error.message)")
	}

	@Test("a module of the library is found when no directory has it")
	func libraryAfterDirectories() throws {
		let directory = try ModuleDirectory()
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path]))
		#expect(try host.evaluate("use Test; 1").int == 1)
	}

	@Test("a module in a directory of the host shadows the one of the library")
	func directoryShadowsLibrary() throws {
		let directory = try ModuleDirectory()
		try directory.write("Test.rakumod", "unit module Test;\nsub which-test is export { 'mine' }")
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path]))
		#expect(try host.evaluate("use Test; which-test()").string == "mine")
	}
}

@Suite("Modules through the API: use lib")
struct UseLibApiTests {
	@Test("a program that may not reach the system may name a directory below the ones of the host")
	func belowHostPaths() throws {
		let directory = try ModuleDirectory()
		try directory.write("extra/Greeter.rakumod", greeter("extra"))
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path]))
		#expect(try host.evaluate("use lib '\(directory.subdirectory("extra"))'; use Greeter; greet()").string == "extra")
	}

	@Test("a program that may not reach the system may not name any other directory")
	func outsideHostPaths() throws {
		let host = try ModuleDirectory()
		let elsewhere = try ModuleDirectory()
		try elsewhere.write("Greeter.rakumod", greeter("elsewhere"))
		let interpreter = try CollectedInterpreter(configuration: settings(paths: [host.path]))
		let error = try raisedError(interpreter.interpreter, "use lib '\(elsewhere.path)'; use Greeter; greet()")
		#expect(error.typeName == "X::RakuKit::Denied", "\(error)")
		#expect(interpreter.output.text.isEmpty)
	}

	@Test("a program that may not reach the system and has no directories names none")
	func noHostPaths() throws {
		let elsewhere = try ModuleDirectory()
		try elsewhere.write("Greeter.rakumod", greeter("elsewhere"))
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "use lib '\(elsewhere.path)'")
		#expect(error.typeName == "X::RakuKit::Denied", "\(error)")
	}

	@Test("a program with full access names any directory")
	func fullAccess() throws {
		let elsewhere = try ModuleDirectory()
		try elsewhere.write("Greeter.rakumod", greeter("elsewhere"))
		let host = try CollectedInterpreter(configuration: settings(paths: [], access: .full))
		#expect(try host.evaluate("use lib '\(elsewhere.path)'; use Greeter; greet()").string == "elsewhere")
	}

	@Test("the last directory named is asked first, whether it comes as a string or as a path")
	func listOfStringsAndPaths() throws {
		let first = try ModuleDirectory()
		let second = try ModuleDirectory()
		try first.write("Greeter.rakumod", greeter("first"))
		try second.write("Greeter.rakumod", greeter("second"))
		let host = try CollectedInterpreter(configuration: settings(paths: [], access: .full))
		let program = "use lib \"\(first.path)\".IO, \"\(second.path)\"; use Greeter; greet()"
		#expect(try host.evaluate(program).string == "second")
	}

	@Test("a relative directory is relative to the working directory of the interpreter")
	func relativeDirectory() throws {
		let directory = try ModuleDirectory()
		try directory.write("rel/Greeter.rakumod", greeter("relative"))
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path], workingDirectory: directory.path))
		#expect(try host.evaluate("use lib 'rel'; use Greeter; greet()").string == "relative")
	}

	@Test("use lib in a text compiled while the program runs counts as well")
	func inEval() throws {
		let directory = try ModuleDirectory()
		try directory.write("late/Late.rakumod", "unit module Late;\nsub late is export { 'late' }")
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path]))
		let program = "use MONKEY-SEE-NO-EVAL; EVAL \"use lib '\(directory.subdirectory("late"))'; use Late; late()\""
		#expect(try host.evaluate(program).string == "late")
	}

	@Test("an empty directory is refused")
	func empty() throws {
		let host = try CollectedInterpreter(configuration: settings(paths: [], access: .full))
		let error = try raisedError(host.interpreter, "use lib ''")
		#expect(error.typeName == "X::LibEmpty", "\(error)")
	}
}

@Suite("Modules through the API: modules every program imports")
struct PreloadedModuleTests {
	@Test("a module of the settings is imported into every program without a use statement")
	func preloaded() throws {
		let directory = try ModuleDirectory()
		try directory.write("Greeter.rakumod", greeter("preloaded"))
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path], preloaded: ["Greeter"]))
		#expect(try host.evaluate("greet()").string == "preloaded")
		#expect(try host.evaluate("greet() ~ greet()").string == "preloadedpreloaded")
	}

	@Test("the code of the module runs once, however many programs there are")
	func runsOnce() throws {
		let directory = try ModuleDirectory()
		try directory.write("Loud.rakumod", "unit module Loud;\nsay 'loaded';\nsub loud is export { 'loud' }")
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path], preloaded: ["Loud"]))
		_ = try host.evaluate("loud()")
		_ = try host.evaluate("loud()")
		_ = try host.evaluate("use Loud; loud()")
		#expect(host.output.text == "loaded\n")
	}

	@Test("a module that is not there fails the program, naming the place the host gave")
	func missing() throws {
		let directory = try ModuleDirectory()
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path], preloaded: ["Missing"]))
		let error = try raisedError(host.interpreter, "1")
		#expect(error.typeName == "X::CompUnit::UnsatisfiedDependency", "\(error)")
	}

	@Test("several modules are imported in the order of the settings")
	func several() throws {
		let directory = try ModuleDirectory()
		try directory.write("First.rakumod", "unit module First;\nsay 'first';\nsub one is export { 1 }")
		try directory.write("Second.rakumod", "unit module Second;\nsay 'second';\nsub two is export { 2 }")
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path], preloaded: ["First", "Second"]))
		#expect(try host.evaluate("one() + two()").int == 3)
		#expect(host.output.lines == ["first", "second"])
	}
}

@Suite("Modules through the API: from one program to the next")
struct ModuleLifetimeTests {
	@Test("the END block of a module runs at the end of every program that used it")
	func endInEveryProgram() throws {
		let directory = try ModuleDirectory()
		try directory.write("Ender.rakumod", "unit module Ender;\nEND { say 'module end' }")
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path]))
		_ = host.interpreter.run("use Ender")
		_ = host.interpreter.run("use Ender")
		_ = host.interpreter.run("say 'plain'")
		#expect(host.output.lines == ["module end", "module end", "plain"])
	}

	@Test("the variables of a module go on counting from one program to the next")
	func stateStays() throws {
		let directory = try ModuleDirectory()
		try directory.write("Counter.rakumod", "unit module Counter;\nmy $count = 0;\nsub bump is export { $count++; $count }")
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path]))
		#expect(try host.evaluate("use Counter; bump()").int == 1)
		#expect(try host.evaluate("use Counter; bump()").int == 2)
		#expect(try host.evaluate("use Counter; bump() + bump()").int == 7)
	}

	@Test("every program that says use Test has a plan and a count of its own")
	func testModuleStartsAnew() throws {
		let host = try CollectedInterpreter()
		let program = "use Test; plan 2; ok 1, 'first'; ok 1, 'second'"
		_ = host.interpreter.run(program)
		_ = host.interpreter.run(program)
		let once = ["1..2", "ok 1 - first", "ok 2 - second"]
		#expect(host.output.lines == once + once, "\(host.output.lines)")
	}

	@Test("a program without a plan ends with its own total, however many programs came before")
	func testModuleTotals() throws {
		let host = try CollectedInterpreter()
		_ = host.interpreter.run("use Test; ok 1, 'a'; ok 1, 'b'; done-testing")
		_ = host.interpreter.run("use Test; ok 1, 'c'; done-testing")
		#expect(host.output.lines == ["ok 1 - a", "ok 2 - b", "1..2", "ok 1 - c", "1..1"], "\(host.output.lines)")
	}

	@Test("a failure in one program does not count against the next")
	func testModuleFailureDoesNotCarryOver() throws {
		let host = try CollectedInterpreter()
		let first = host.interpreter.run("use Test; plan 1; ok 0, 'bad'")
		let second = host.interpreter.run("use Test; plan 1; ok 1, 'good'")
		#expect(first.exitStatus != nil && first.exitStatus != 0, "\(first)")
		#expect(second.exitStatus == nil || second.exitStatus == 0, "\(second)")
		#expect(host.output.lines.suffix(2) == ["1..1", "ok 1 - good"], "\(host.output.lines)")
	}

	@Test("a program and a module that both say use Test share one count")
	func sharedTestModule() throws {
		let directory = try ModuleDirectory()
		try directory.write(
			"Checker.rakumod", "unit module Checker;\nuse Test;\nsub check is export { ok 1, 'from the module' }")
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path]))
		_ = host.interpreter.run("use Test; use Checker; plan 2; ok 1, 'from the program'; check()")
		#expect(host.output.lines == ["1..2", "ok 1 - from the program", "ok 2 - from the module"], "\(host.output.lines)")
	}

	@Test("a module that was loaded in a text compiled while the program runs is loaded once")
	func loadedInEval() throws {
		let directory = try ModuleDirectory()
		try directory.write("Loud.rakumod", "unit module Loud;\nsay 'loaded';\nsub loud is export { 'loud' }")
		let host = try CollectedInterpreter(configuration: settings(paths: [directory.path]))
		let program = "use MONKEY-SEE-NO-EVAL; use Loud; EVAL 'use Loud; loud()'"
		#expect(try host.evaluate(program).string == "loud")
		#expect(host.output.lines == ["loaded"], "\(host.output.lines)")
	}
}
