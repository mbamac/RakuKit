// Tests of the module options of the `rakuswift` tool: `-I`, `-M` and the
// variable `RAKULIB`. The built binary runs in a sandbox with a working
// directory of its own, with the standard input on the null device and a
// limit on the time it may take, so a program that never ends fails the
// test instead of holding it.

import Foundation
import RakuKit
import Testing

/// A sandbox with two directories of modules, `lib1` and `lib2`, in its working directory.
private func moduleSandbox() throws -> ToolSandbox {
	let sandbox = try ToolSandbox()
	try writeModule(sandbox,"lib1/Greeter.rakumod", "unit module Greeter;\nsub greet is export { 'one' }")
	try writeModule(sandbox,"lib2/Greeter.rakumod", "unit module Greeter;\nsub greet is export { 'two' }")
	try writeModule(sandbox,"lib2/Extra.rakumod", "unit module Extra;\nsub extra is export { 'extra' }")
	return sandbox
}

/// Writes a file below the working directory of the sandbox, with the directories on the way.
private func writeModule(_ sandbox: ToolSandbox, _ relativePath: String, _ text: String) throws {
	let file = sandbox.work.appendingPathComponent(relativePath)
	try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
	try Data(text.utf8).write(to: file)
}

/// Runs the tool in a sandbox, or does nothing when it is not built.
private func runInModuleSandbox(
	_ arguments: [String], environment: [String: String] = [:], files: [String: String] = [:]
) throws -> ToolResult? {
	guard let tool = locateTool() else {
		return nil
	}
	let sandbox = try moduleSandbox()
	for (name, text) in files {
		try writeModule(sandbox,name, text)
	}
	return try runTool(tool, arguments, in: sandbox, environment: environment)
}

@Suite("The command-line tool: -I and RAKULIB")
struct ToolModulePathTests {
	@Test("-I names a directory of modules, relative to the working directory")
	func oneDirectory() throws {
		guard let result = try runInModuleSandbox(["-I", "lib1", "-e", "use Greeter; say greet()"]) else {
			return
		}
		#expect(result.standardOutput == "one\n")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("the directory may be written without a space after the option")
	func attached() throws {
		guard let result = try runInModuleSandbox(["-Ilib2", "-e", "use Greeter; say greet()"]) else {
			return
		}
		#expect(result.standardOutput == "two\n")
		#expect(result.status == 0)
	}

	@Test("an absolute directory is taken as it is")
	func absolute() throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try moduleSandbox()
		let directory = sandbox.work.appendingPathComponent("lib2").path
		guard let result = try runTool(tool, ["-I", directory, "-e", "use Greeter; say greet()"], in: sandbox) else {
			return
		}
		#expect(result.standardOutput == "two\n")
		#expect(result.status == 0)
	}

	@Test("of several -I the first is asked first")
	func order() throws {
		guard let forward = try runInModuleSandbox(["-I", "lib1", "-I", "lib2", "-e", "use Greeter; say greet()"]),
			let backward = try runInModuleSandbox(["-I", "lib2", "-I", "lib1", "-e", "use Greeter; say greet()"])
		else {
			return
		}
		#expect(forward.standardOutput == "one\n")
		#expect(backward.standardOutput == "two\n")
	}

	@Test("a comma separates directories in one -I, and they are asked in the order written")
	func commas() throws {
		guard let result = try runInModuleSandbox(["-I", "lib2,lib1", "-e", "use Greeter; say greet()"]) else {
			return
		}
		#expect(result.standardOutput == "two\n")
		#expect(result.status == 0)
	}

	@Test("a module found in a later directory is found")
	func laterDirectory() throws {
		guard let result = try runInModuleSandbox(["-I", "lib1", "-I", "lib2", "-e", "use Extra; say extra()"]) else {
			return
		}
		#expect(result.standardOutput == "extra\n")
		#expect(result.status == 0)
	}

	@Test("RAKULIB lists directories separated by commas")
	func variable() throws {
		guard let result = try runInModuleSandbox(
			["-e", "use Greeter; use Extra; say greet() ~ extra()"], environment: ["RAKULIB": "lib2,lib1"])
		else {
			return
		}
		#expect(result.standardOutput == "twoextra\n")
		#expect(result.status == 0)
	}

	@Test("a colon does not separate directories of RAKULIB")
	func colonIsNoSeparator() throws {
		guard let result = try runInModuleSandbox(["-e", "use Greeter"], environment: ["RAKULIB": "lib1:lib2"]) else {
			return
		}
		#expect(result.standardOutput.isEmpty)
		#expect(result.standardError.contains("Could not find Greeter"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("the directories of -I come before those of RAKULIB")
	func optionBeforeVariable() throws {
		guard let result = try runInModuleSandbox(
			["-I", "lib2", "-e", "use Greeter; say greet()"], environment: ["RAKULIB": "lib1"])
		else {
			return
		}
		#expect(result.standardOutput == "two\n")
		#expect(result.status == 0)
	}

	@Test("use lib in the program comes before both")
	func useLibBeforeOptions() throws {
		guard let result = try runInModuleSandbox(
			["-I", "lib1", "-e", "use lib 'lib2'; use Greeter; say greet()"], environment: ["RAKULIB": "lib1"])
		else {
			return
		}
		#expect(result.standardOutput == "two\n")
		#expect(result.status == 0)
	}

	@Test("a program file finds modules the same way")
	func programFile() throws {
		guard let result = try runInModuleSandbox(
			["-I", "lib2", "program.raku"], files: ["program.raku": "use Greeter;\nsay greet();\n"])
		else {
			return
		}
		#expect(result.standardOutput == "two\n")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("a module that is nowhere ends the program with status 1, a message and nothing on the standard output")
	func missing() throws {
		guard let result = try runInModuleSandbox(["-I", "lib1", "-e", "say 'before'; use NoSuch; say 'after'"]) else {
			return
		}
		#expect(result.standardOutput.isEmpty, "\(result.standardOutput.debugDescription)")
		#expect(result.standardError.contains("Could not find NoSuch in:"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("after the program the options are its arguments")
	func optionsAfterProgram() throws {
		guard let result = try runInModuleSandbox(["-e", "say @*ARGS.join(',')", "-I", "lib1", "-M", "Greeter"]) else {
			return
		}
		#expect(result.standardOutput == "-I,lib1,-M,Greeter\n")
		#expect(result.status == 0)
	}
}

@Suite("The command-line tool: -M")
struct ToolPreloadTests {
	@Test("-M loads the module before the program, as with use")
	func oneModule() throws {
		guard let result = try runInModuleSandbox(["-I", "lib1", "-M", "Greeter", "-e", "say greet()"]) else {
			return
		}
		#expect(result.standardOutput == "one\n")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("the name may be written without a space after the option")
	func attached() throws {
		guard let result = try runInModuleSandbox(["-I", "lib1", "-MGreeter", "-e", "say greet()"]) else {
			return
		}
		#expect(result.standardOutput == "one\n")
		#expect(result.status == 0)
	}

	@Test("several -M load their modules in the order given, before the program")
	func severalModules() throws {
		let files = [
			"lib1/Alpha.rakumod": "unit module Alpha;\nsay 'alpha';",
			"lib1/Beta.rakumod": "unit module Beta;\nsay 'beta';",
		]
		guard let result = try runInModuleSandbox(
			["-I", "lib1", "-M", "Beta", "-M", "Alpha", "-e", "say 'program'"], files: files)
		else {
			return
		}
		#expect(result.standardOutput == "beta\nalpha\nprogram\n")
		#expect(result.status == 0)
	}

	@Test("-M works with a program file")
	func withFile() throws {
		guard let result = try runInModuleSandbox(
			["-I", "lib2", "-M", "Extra", "program.raku"], files: ["program.raku": "say extra();\n"])
		else {
			return
		}
		#expect(result.standardOutput == "extra\n")
		#expect(result.status == 0)
	}

	@Test("a module that -M names and that is nowhere ends the program before its first statement")
	func missingModule() throws {
		guard let result = try runInModuleSandbox(["-M", "NoSuch", "-e", "say 'never'"]) else {
			return
		}
		#expect(result.standardOutput.isEmpty, "\(result.standardOutput.debugDescription)")
		#expect(result.standardError.contains("Could not find NoSuch in:"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("-M names the module of the library as well")
	func libraryModule() throws {
		guard let result = try runInModuleSandbox(["-M", "Test", "-e", "plan 1; ok 1, 'loaded first'"]) else {
			return
		}
		#expect(result.standardOutput == "1..1\nok 1 - loaded first\n")
		#expect(result.status == 0)
	}
}

@Suite("The command-line tool: use lib relative to the program")
struct ToolUseLibProgramTests {
	private static let mainProgram = """
		use lib $*PROGRAM.parent(2).add('lib');
		use Util;
		say util();
		say $*PROGRAM.parent(2).Str;

		"""

	private static let utilModule = "unit module Util;\nsub util is export { 'util loaded' }\n"

	@Test("a directory built from the path of the program is searched for modules, as the path was given")
	func relativeProgram() throws {
		guard let result = try runInModuleSandbox(
			["app/bin/main.raku"], files: ["app/bin/main.raku": Self.mainProgram, "app/lib/Util.rakumod": Self.utilModule])
		else {
			return
		}
		#expect(result.standardOutput == "util loaded\napp\n", "\(result.standardOutput.debugDescription)")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("the same with the program named by an absolute path")
	func absoluteProgram() throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try moduleSandbox()
		try writeModule(sandbox, "app/bin/main.raku", Self.mainProgram)
		try writeModule(sandbox, "app/lib/Util.rakumod", Self.utilModule)
		let program = sandbox.work.appendingPathComponent("app/bin/main.raku").path
		guard let result = try runTool(tool, [program], in: sandbox) else {
			return
		}
		#expect(result.standardOutput == "util loaded\n\(sandbox.work.path)/app\n", "\(result.standardOutput.debugDescription)")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("a directory added by use lib that has no such module ends the program with the usual message")
	func missingModule() throws {
		guard let result = try runInModuleSandbox(
			["app/bin/main.raku"], files: ["app/bin/main.raku": Self.mainProgram])
		else {
			return
		}
		#expect(result.standardOutput.isEmpty, "\(result.standardOutput.debugDescription)")
		#expect(result.standardError.contains("Could not find Util in:"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}
}

@Suite("Modules are not precompiled")
struct ModulePrecompilationTests {
	@Test("a program of the tool that uses a module leaves nothing precompiled in the directories it touched")
	func tool() throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try moduleSandbox()
		guard let result = try runTool(tool, ["-I", "lib1", "-e", "use Greeter; say greet()"], in: sandbox) else {
			return
		}
		#expect(result.standardOutput == "one\n")
		#expect(result.status == 0)
		#expect(precompilationTraces(in: sandbox.root).isEmpty, "\(precompilationTraces(in: sandbox.root))")
	}

	@Test("a library interpreter that uses a module from a directory of the host leaves nothing precompiled")
	func library() throws {
		let directory = try ScratchDirectory()
		try directory.write("lib/Greeter.rakumod", "unit module Greeter;\nsub greet is export { 'one' }\n")
		var configuration = Interpreter.Configuration()
		configuration.modulePaths = [directory.path + "/lib"]
		let host = try CollectedInterpreter(configuration: configuration)
		try host.evaluate("use Greeter; say greet()")
		try host.evaluate("use Greeter; say greet()")
		#expect(host.output.lines == ["one", "one"])
		#expect(precompilationTraces(in: directory.url).isEmpty, "\(precompilationTraces(in: directory.url))")
	}
}
