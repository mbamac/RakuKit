// Tests of the variables a program has from the process it runs in:
// `$*CWD` with `chdir` and `indir`, `$*EXECUTABLE`, `$*TMPDIR`, `$*PROGRAM`
// and `$*PROGRAM-NAME`, and `$*IN` fed by the input handler of the host.
//
// The programs are in `scripts/vectors/system-programs/`; the expected
// output comes from running them in the language itself
// (`scripts/vectors/system-program-vectors.sh`), except where a test says
// that the program differs from the language on purpose.

import Foundation
import RakuKit
import Testing

@Suite("Programs: $*CWD, chdir and indir")
struct SystemWorkingDirectoryProgramTests {
	@Test("chdir and indir change only $*CWD: relative paths follow it, the process stays where it was")
	func changesOnlyTheVariable() throws {
		let directory = try ScratchDirectory()
		let processDirectory = FileManager.default.currentDirectoryPath
		let lines = try printedLines(program: "variables-cwd", in: directory)
		expectLines(lines, [
			"True",
			"True",
			"top",
			"inner",
			"sub",
			"True",
			"True False",
			"True",
			"True",
			"inner",
			"True",
			"sub",
			"False",
			"True",
		])
		#expect(FileManager.default.currentDirectoryPath == processDirectory, "the working directory of the process was changed")
	}

	@Test("the working directory of the settings is $*CWD, and a relative path of slurp starts there")
	func startingDirectory() throws {
		let directory = try ScratchDirectory()
		try directory.write("sub/where.txt", "here")
		let lines = try printedLines(
			#"""
			say $*CWD.Str;
			say slurp('sub/where.txt');
			chdir 'sub';
			say slurp('where.txt');
			say $*CWD.parent.Str;
			"""#, in: directory)
		expectLines(lines, [directory.path, "here", "here", directory.path])
	}

	@Test("chdir and indir to a place that is not a directory give X::IO::Chdir and leave $*CWD alone")
	func errors() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "variables-cwd-errors", in: directory)
		expectLines(lines, [
			"True",
			"X::IO::Chdir",
			"True",
			"True",
			"True",
			"True",
			"True",
			"X::IO::Chdir",
		])
	}

	@Test("a text assigned to $*CWD becomes an IO::Path")
	func assignment() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "variables-cwd-assign", in: directory)
		expectLines(lines, ["True", "sub"])
	}

	@Test("the directory of one interpreter is not the directory of another that changed it")
	func isolation() throws {
		let directory = try ScratchDirectory()
		try directory.write("sub/f.txt", "inside")
		try directory.write("f.txt", "outside")
		let host = try CollectedInterpreter(configuration: systemConfiguration(in: directory))
		let other = try CollectedInterpreter(configuration: systemConfiguration(in: directory), sharingSlotWith: host)
		try host.evaluate("chdir 'sub'")
		#expect(try host.evaluate("slurp('f.txt')").string == "inside")
		#expect(try other.evaluate("slurp('f.txt')").string == "outside")
	}
}

@Suite("Programs: the executable, the temporary directory and the program")
struct SystemProcessVariableProgramTests {
	@Test("the settings name $*EXECUTABLE; $*TMPDIR and $*PROGRAM are paths")
	func executable() throws {
		let directory = try ScratchDirectory()
		let configuration = systemConfiguration(
			in: directory, environment: ["TMPDIR": directory.path], executablePath: "/usr/local/bin/host-program")
		let lines = try printedLines(program: "variables-process", in: directory, configuration: configuration)
		expectLines(lines, Array(repeating: "True", count: 7))
		let values = try printedLines(
			"say $*EXECUTABLE.Str; say $*EXECUTABLE-NAME; say $*EXECUTABLE.basename; say $*EXECUTABLE.parent.Str",
			in: directory, configuration: configuration)
		expectLines(values, ["/usr/local/bin/host-program", "host-program", "host-program", "/usr/local/bin"])
	}

	@Test("$*TMPDIR is TMPDIR when that is a directory the program may use, /tmp otherwise")
	func temporaryDirectory() throws {
		let directory = try ScratchDirectory()
		let cases: [(environment: [String: String], printed: [String])] = [
			(["TMPDIR": directory.path], [directory.path, directory.path, "True"]),
			(["TMPDIR": directory.path + "/"], [directory.path + "/", directory.path, "True"]),
			(["TMPDIR": directory.path + "/nonexistent"], ["/tmp", "/tmp", "True"]),
			([:], ["/tmp", "/tmp", "True"]),
		]
		for testCase in cases {
			let configuration = systemConfiguration(in: directory, environment: testCase.environment)
			let lines = try printedLines(program: "variables-tmpdir", in: directory, configuration: configuration)
			expectLines(lines, testCase.printed)
		}
	}

	@Test("$*PROGRAM is the source name as given; $*PROGRAM-NAME can be assigned to, $*PROGRAM does not follow it")
	func program() throws {
		let directory = try ScratchDirectory()
		// The language loses an assignment to $*PROGRAM-NAME (each read makes a new container); the interpreter keeps it.
		let lines = try printedLines(systemProgram("variables-program"), in: directory, sourceName: "app/bin/main.raku")
		expectLines(lines, [
			"app/bin/main.raku",
			"app/bin/main.raku",
			"True",
			"main.raku",
			"app/bin",
			"renamed",
			"app/bin/main.raku",
		])
	}

	@Test("every program run by an interpreter is told its own name")
	func programsHaveNames() throws {
		let directory = try ScratchDirectory()
		let host = try CollectedInterpreter(configuration: systemConfiguration(in: directory))
		try host.interpreter.evaluate("say $*PROGRAM-NAME; say $*PROGRAM.Str", sourceName: "first.raku")
		try host.interpreter.evaluate("say $*PROGRAM-NAME; say $*PROGRAM.Str", sourceName: "second.raku")
		try host.interpreter.evaluate("say $*PROGRAM-NAME")
		expectLines(host.output.lines, ["first.raku", "first.raku", "second.raku", "second.raku", "-e"])
	}
}

@Suite("Programs: $*IN")
struct SystemInputProgramTests {
	/// The pieces the host hands out, what the program reads, and the program.
	struct InputCase: Sendable, CustomTestStringConvertible {
		let program: String
		let pieces: [String]
		let printed: [String]

		var testDescription: String { "\(program) with \(pieces.count) pieces" }
	}

	static let inputCases: [InputCase] = [
		InputCase(program: "input-get", pieces: ["first\nsecond\nthird\n"], printed: [#""first""#, #""second""#, "1", "Nil"]),
		InputCase(program: "input-get", pieces: ["fi", "rst\nsec", "ond\nthird\n"], printed: [#""first""#, #""second""#, "1", "Nil"]),
		InputCase(program: "input-get", pieces: ["first\n", "second\nthird\n"], printed: [#""first""#, #""second""#, "1", "Nil"]),
		InputCase(program: "input-slurp", pieces: ["first\nsecond\nthird\n"], printed: [#""first\nsecond\nthird\n""#, #""""#]),
		InputCase(program: "input-slurp", pieces: ["first\n", "second\n", "third\n"], printed: [#""first\nsecond\nthird\n""#, #""""#]),
		InputCase(program: "input-lines", pieces: ["first\nsecond\nthird\n"], printed: ["first|second|third"]),
		InputCase(program: "input-lines", pieces: ["first\nse", "cond\nthird\n"], printed: ["first|second|third"]),
		InputCase(program: "input-slurp-nonl", pieces: ["no newline at end"], printed: [#""no newline at end""#, #""""#]),
		InputCase(program: "input-lines-nonl", pieces: ["no newline", " at end"], printed: ["no newline at end"]),
	]

	@Test("the program reads $*IN from the handler of the host, whatever its access to the system is", arguments: SystemInputProgramTests.inputCases, [Interpreter.SystemAccess.none, .full])
	func reading(_ testCase: InputCase, _ access: Interpreter.SystemAccess) throws {
		let directory = try ScratchDirectory()
		var configuration = systemConfiguration(in: directory)
		configuration.systemAccess = access
		let pieces = InputPieces(testCase.pieces)
		let lines = try printedLines(program: testCase.program, in: directory, configuration: configuration, input: pieces.handler)
		expectLines(lines, testCase.printed)
	}

	@Test("a handler that has nothing gives an empty $*IN: get is Nil, slurp is empty")
	func emptyInput() throws {
		let directory = try ScratchDirectory()
		let pieces = InputPieces([])
		let lines = try printedLines(
			"say $*IN.get.raku; say $*IN.slurp.raku; say $*IN.lines.elems",
			in: directory, input: pieces.handler)
		expectLines(lines, ["Nil", #""""#, "0"])
	}

	@Test("the program asks the handler when it needs input, not before")
	func lazyReading() throws {
		let directory = try ScratchDirectory()
		let calls = Notes()
		let handler: Interpreter.InputHandler = {
			calls.add("asked")
			return nil
		}
		let lines = try printedLines("say 'before'", in: directory, input: handler)
		expectLines(lines, ["before"])
		#expect(calls.all.isEmpty, "the handler was asked although the program reads nothing")
	}
}
