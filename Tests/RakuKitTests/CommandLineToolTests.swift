// Tests of the `rakuswift` tool: the built binary is run with a temporary
// home directory and a working directory of its own, and its standard
// output, standard error and exit code are compared separately.
//
// The binary is looked for next to the test bundle, in the directory of
// build products. When it is not there the test reports a problem of the
// environment and does nothing else: a tool that was not built is not a
// tool that passed.

import Darwin
import Foundation
import MachO
import RakuKit
import Testing

/// What one run of the tool produced.
struct ToolResult {
	var standardOutput: String
	var standardError: String
	var status: Int32
	var reason: Process.TerminationReason
}

/// A temporary directory with a home and a working directory in it, removed
/// at the end of the test.
final class ToolSandbox {
	let root: URL
	let home: URL
	let work: URL

	init() throws {
		let manager = FileManager.default
		root = manager.temporaryDirectory.appendingPathComponent("rakuswift-test-\(UUID().uuidString)", isDirectory: true)
		home = root.appendingPathComponent("home", isDirectory: true)
		work = root.appendingPathComponent("work", isDirectory: true)
		try manager.createDirectory(at: home, withIntermediateDirectories: true)
		try manager.createDirectory(at: work, withIntermediateDirectories: true)
	}

	deinit {
		try? FileManager.default.removeItem(at: root)
	}

	/// The directory of the tool's file of the starting state, for the
	/// tests that turn it on; it is not made, the library makes it.
	var cache: URL {
		root.appendingPathComponent("startup-cache", isDirectory: true)
	}

	/// Writes a file in the working directory.
	func write(_ name: String, _ text: String) throws {
		try text.write(to: work.appendingPathComponent(name), atomically: true, encoding: .utf8)
	}
}

/// The directory of build products the test bundle lives in, found from the
/// images loaded into the process, and the places a build puts the tool.
private func candidateDirectories() -> [URL] {
	var directories: [URL] = []
	var index: UInt32 = 0
	let count = _dyld_image_count()
	while index < count {
		if let name = _dyld_get_image_name(index) {
			let path = String(cString: name)
			if let range = path.range(of: ".xctest/") {
				let bundle = String(path[path.startIndex..<path.index(before: range.upperBound)])
				directories.append(URL(fileURLWithPath: bundle).deletingLastPathComponent())
			}
		}
		index += 1
	}
	directories.append(Bundle.main.bundleURL.deletingLastPathComponent())
	directories.append(URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent())
	let root = URL(fileURLWithPath: #filePath)
		.deletingLastPathComponent()
		.deletingLastPathComponent()
		.deletingLastPathComponent()
	directories.append(root.appendingPathComponent(".build/debug", isDirectory: true))
	directories.append(root.appendingPathComponent(".build/release", isDirectory: true))
	return directories
}

/// The built tool, or `nil` after recording a problem of the environment.
func locateTool() -> URL? {
	let manager = FileManager.default
	for directory in candidateDirectories() {
		let candidate = directory.appendingPathComponent("rakuswift")
		if manager.isExecutableFile(atPath: candidate.path) {
			return candidate
		}
	}
	let searched = candidateDirectories().map(\.path).joined(separator: ", ")
	Issue.record("The tool 'rakuswift' was not found next to the test bundle (searched: \(searched)). Build the whole package (swift build) before running the tests.")
	return nil
}

/// Runs the tool with arguments, standard input empty unless `input` is
/// given, and its output in files so that neither stream can fill a pipe and
/// block the tool.
///
/// - Parameters:
///   - standardOutput: Where the tool's standard output goes; the default
///     is a file of the sandbox.
///   - input: The text the tool reads from its standard input, served from
///     a file of the sandbox; the null device when `nil`.
///   - environment: Variables added to the environment of the tool, which
///     has only a home, a path, a language and the switch that turns the
///     file of the starting state off otherwise.
func runTool(
	_ tool: URL, _ arguments: [String], in sandbox: ToolSandbox, standardOutput: FileHandle? = nil, input: String? = nil,
	environment: [String: String] = [:]
) throws -> ToolResult? {
	// The process has an interpreter of its own, so it takes a slot of the limit for the length of the run.
	InterpreterLimit.semaphore.wait()
	defer { InterpreterLimit.semaphore.signal() }
	let outputURL = sandbox.root.appendingPathComponent("stdout.txt")
	let errorURL = sandbox.root.appendingPathComponent("stderr.txt")
	FileManager.default.createFile(atPath: outputURL.path, contents: nil)
	FileManager.default.createFile(atPath: errorURL.path, contents: nil)
	let outputHandle = try FileHandle(forWritingTo: outputURL)
	let errorHandle = try FileHandle(forWritingTo: errorURL)
	defer {
		try? outputHandle.close()
		try? errorHandle.close()
	}

	let process = Process()
	process.executableURL = tool
	process.arguments = arguments
	process.currentDirectoryURL = sandbox.work
	// The file of the starting state is off unless a test says where it
	// goes, so that no test of the tool writes to the real directory of
	// caches of its user.
	process.environment = [
		"HOME": sandbox.home.path,
		"PATH": "/usr/bin:/bin",
		"LANG": "en_US.UTF-8",
		"RAKUKIT_STARTUP_CACHE": "off",
		// A tool built with coverage instrumentation writes its profile to the
		// working directory by default; the profile goes beside the directories
		// of the sandbox, so that tests of what the tool leaves behind do not see it.
		"LLVM_PROFILE_FILE": sandbox.root.appendingPathComponent("coverage-%p.profraw").path,
	].merging(environment) { _, added in added }
	var inputHandle: FileHandle?
	if let input {
		let inputURL = sandbox.root.appendingPathComponent("stdin.txt")
		try input.write(to: inputURL, atomically: true, encoding: .utf8)
		inputHandle = try FileHandle(forReadingFrom: inputURL)
	}
	defer {
		try? inputHandle?.close()
	}
	process.standardInput = inputHandle ?? FileHandle.nullDevice
	process.standardOutput = standardOutput ?? outputHandle
	process.standardError = errorHandle

	let finished = DispatchSemaphore(value: 0)
	process.terminationHandler = { _ in
		finished.signal()
	}
	try process.run()
	if finished.wait(timeout: .now() + 60) == .timedOut {
		process.terminate()
		Issue.record("The tool did not finish within 60 seconds: \(arguments)")
		return nil
	}

	let output = (try? String(contentsOf: outputURL, encoding: .utf8)) ?? ""
	let errors = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
	return ToolResult(
		standardOutput: output,
		standardError: errors,
		status: process.terminationStatus,
		reason: process.terminationReason
	)
}

/// Runs the tool, or does nothing when it is not built.
private func run(_ arguments: [String], files: [String: String] = [:], input: String? = nil) throws -> ToolResult? {
	guard let tool = locateTool() else {
		return nil
	}
	let sandbox = try ToolSandbox()
	for (name, text) in files {
		try sandbox.write(name, text)
	}
	return try runTool(tool, arguments, in: sandbox, input: input)
}

@Suite("The command-line tool: the binary")
struct ToolPresenceTests {
	// The other tests of the tool report a problem when the binary is not
	// found, and then do nothing else; this one says it outright, so that a
	// pass of the tool's tests means the binary was run.
	@Test("the built tool is found next to the test bundle or in the build directory")
	func toolIsFound() {
		let tool = locateTool()
		#expect(tool != nil, "The tool 'rakuswift' was not found; build the whole package before running the tests")
	}
}

@Suite("The command-line tool: running programs")
struct ToolRunTests {
	@Test("-e runs the code: its output on the standard output, nothing on the standard error, exit code 0")
	func runsCode() throws {
		guard let result = try run(["-e", "say 'hello'"]) else {
			return
		}
		#expect(result.standardOutput == "hello\n")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
		#expect(result.reason == .exit)
	}

	@Test("a byte order mark in front of the code of -e is skipped")
	func byteOrderMarkInCode() throws {
		guard let result = try run(["-e", "\u{FEFF}say 2"]) else {
			return
		}
		#expect(result.standardOutput == "2\n")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("a file argument runs the file with the same results")
	func runsFile() throws {
		guard let result = try run(["program.raku"], files: ["program.raku": "say 'from a file';\nsay 'second line';\n"]) else {
			return
		}
		#expect(result.standardOutput == "from a file\nsecond line\n")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("a program file is read as UTF-8 text")
	func runsUnicodeFile() throws {
		guard let result = try run(["unicode.raku"], files: ["unicode.raku": "say 'zażółć gęślą jaźń'\n"]) else {
			return
		}
		#expect(result.standardOutput == "zażółć gęślą jaźń\n")
		#expect(result.status == 0)
	}

	@Test("the value of the last statement is not printed")
	func valueIsNotPrinted() throws {
		guard let result = try run(["-e", "1 + 2"]) else {
			return
		}
		#expect(result.standardOutput.isEmpty)
		#expect(result.standardError.isEmpty)
		#expect(result.status == 0)
	}

	@Test("print writes no line end and the output is complete when the tool ends")
	func printWithoutLineEnd() throws {
		guard let result = try run(["-e", "print 'a'; print 'b'"]) else {
			return
		}
		#expect(result.standardOutput == "ab")
		#expect(result.status == 0)
	}

	@Test("an empty program does nothing and succeeds")
	func emptyProgram() throws {
		guard let result = try run(["-e", ""]) else {
			return
		}
		#expect(result.standardOutput.isEmpty)
		#expect(result.standardError.isEmpty)
		#expect(result.status == 0)
	}

	@Test("a warning of the program goes to the standard error, not the standard output")
	func warningsGoToStandardError() throws {
		guard let result = try run(["-e", "print 'x', Nil"]) else {
			return
		}
		#expect(result.standardOutput == "x")
		#expect(result.standardError.hasPrefix("Use of Nil in string context"), "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("without a program the standard input is the program")
	func programFromStandardInput() throws {
		guard let result = try run([], input: "say 'from input';\nsay 1 + 2;\n") else {
			return
		}
		#expect(result.standardOutput == "from input\n3\n")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("a dash names the standard input as the program")
	func dashIsStandardInput() throws {
		guard let result = try run(["-"], input: "say 'dash'\n") else {
			return
		}
		#expect(result.standardOutput == "dash\n")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("an empty standard input is an empty program: nothing printed, exit code 0")
	func emptyStandardInput() throws {
		guard let result = try run([]) else {
			return
		}
		#expect(result.standardOutput.isEmpty)
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("a program from the standard input that fails reports it and exits with 1")
	func failingStandardInput() throws {
		guard let result = try run([], input: "die 'from input'\n") else {
			return
		}
		#expect(result.standardOutput.isEmpty)
		#expect(result.standardError.hasPrefix("from input\n"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("the arguments after the program file are the arguments of the program")
	func argumentsAfterFile() throws {
		guard let result = try run(["args.raku", "one", "two words", "-x"], files: ["args.raku": "say @*ARGS.join('|'); say @*ARGS.elems\n"]) else {
			return
		}
		#expect(result.standardOutput == "one|two words|-x\n3\n")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("the arguments after the code of -e are the arguments of the program")
	func argumentsAfterCode() throws {
		guard let result = try run(["-e", "say @*ARGS.join('|')", "a", "b"]) else {
			return
		}
		#expect(result.standardOutput == "a|b\n")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("a program without arguments has an empty @*ARGS")
	func noArguments() throws {
		guard let result = try run(["-e", "say @*ARGS.elems"]) else {
			return
		}
		#expect(result.standardOutput == "0\n")
		#expect(result.status == 0)
	}

	@Test("the tool does not read or write the home directory of its user")
	func homeIsNotTouched() throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try ToolSandbox()
		guard try runTool(tool, ["-e", "say 'x'"], in: sandbox) != nil else {
			return
		}
		let entries = try FileManager.default.contentsOfDirectory(atPath: sandbox.home.path)
		#expect(entries.isEmpty, "\(entries)")
	}
}

@Suite("The command-line tool: failures")
struct ToolFailureTests {
	@Test("a file that is not there: a message on the standard error, nothing on the standard output, exit code 1")
	func missingFile() throws {
		guard let result = try run(["no-such-file.raku"]) else {
			return
		}
		#expect(result.standardOutput.isEmpty)
		#expect(!result.standardError.isEmpty)
		#expect(result.standardError.contains("no-such-file.raku"), "\(result.standardError.debugDescription)")
		#expect(result.standardError.hasPrefix("Could not open no-such-file.raku"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("a second file name is an argument of the program, so a missing one is not a usage error")
	func secondFileIsAnArgument() throws {
		guard let result = try run(["missing.raku", "other.raku"]) else {
			return
		}
		#expect(result.standardOutput.isEmpty)
		#expect(result.standardError.hasPrefix("Could not open missing.raku"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("a syntax error: a message on the standard error, nothing on the standard output, exit code 1")
	func syntaxError() throws {
		guard let result = try run(["-e", "else if"]) else {
			return
		}
		#expect(result.standardOutput.isEmpty)
		#expect(!result.standardError.isEmpty)
		#expect(result.status == 1)
	}

	@Test("an undeclared variable is a compile error: the program does not start, so nothing is printed")
	func compileErrorPrintsNothing() throws {
		guard let result = try run(["-e", "say 'before'; $nope"]) else {
			return
		}
		#expect(result.standardOutput.isEmpty, "\(result.standardOutput.debugDescription)")
		#expect(result.standardError.contains("$nope"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("a syntax error in a file is reported the same way")
	func syntaxErrorInFile() throws {
		guard let result = try run(["broken.raku"], files: ["broken.raku": "say 'x';\nelse if\n"]) else {
			return
		}
		#expect(result.standardOutput.isEmpty)
		#expect(!result.standardError.isEmpty)
		#expect(result.status == 1)
	}

	@Test("an error while running keeps the output written before it, reports on the standard error, exit code 1")
	func runtimeErrorAfterOutput() throws {
		guard let result = try run(["-e", "say 'before'; say 7 % 0"]) else {
			return
		}
		#expect(result.standardOutput == "before\n")
		#expect(result.standardError.contains("by zero"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
		#expect(result.reason == .exit)
	}

	@Test("an error that is not caused by the program's syntax does not print a crash report")
	func noCrashReport() throws {
		guard let result = try run(["-e", "5.nonesuch"]) else {
			return
		}
		#expect(result.standardOutput.isEmpty)
		#expect(result.status == 1)
		#expect(!result.standardError.contains("Fatal error"), "\(result.standardError.debugDescription)")
	}
}

// Expected values come from running the language: the vectors are written
// by `scripts/vectors/program-vectors.pl` from `scripts/vectors/programs/uncaught.cli`
// and `scripts/vectors/programs/classes-uncaught.cli` (programs about classes: missing
// methods, attributes of a type object, the warning of a type object used as
// a number, errors in construction).
@Suite("The command-line tool: programs that die")
struct ToolDeathTests {
	@Test("what the program printed, the first line of the report and the exit code are the language's", arguments: ["uncaught", "classes-uncaught"])
	func vectors(_ name: String) throws {
		let vectors = loadCommandLineVectors(name)
		#expect(vectors.count >= 15, "\(name) has only \(vectors.count) programs")
		var failures: [String] = []
		var failed = 0
		for vector in vectors {
			guard let result = try run(["-e", vector.program]) else {
				return
			}
			let firstLine = result.standardError.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
			var reasons: [String] = []
			if result.standardOutput != vector.standardOutput {
				reasons.append("printed \(abbreviatedText(result.standardOutput)), expected \(abbreviatedText(vector.standardOutput))")
			}
			if firstLine != vector.firstErrorLine {
				reasons.append("first line of the standard error \(abbreviatedText(firstLine)), expected \(abbreviatedText(vector.firstErrorLine))")
			}
			// A failure in an END block makes the exit code 1 here, whatever the
			// vector file says: the files are not edited, the test adapts them.
			let failedEnd = vector.firstErrorLine.hasPrefix("Some exceptions were thrown in END blocks")
			let expectedStatus = failedEnd && vector.status == 0 ? 1 : vector.status
			if result.status != expectedStatus || result.reason != .exit {
				reasons.append("exit code \(result.status), expected \(expectedStatus)")
			}
			if !reasons.isEmpty {
				failed += 1
				if failures.count < 12 {
					failures.append("line \(vector.line): \(vector.program.debugDescription): \(reasons.joined(separator: "; "))")
				}
			}
		}
		if failed > 0 {
			Issue.record("\(failed) of \(vectors.count) programs went wrong:\n\(failures.joined(separator: "\n"))")
		}
	}

	@Test("a program that dies with a message: the message ends the standard error report, nothing is on the standard output, exit code 1")
	func dieMessage() throws {
		guard let result = try run(["-e", "die 'it is over'"]) else {
			return
		}
		#expect(result.standardOutput.isEmpty)
		#expect(result.standardError.hasPrefix("it is over\n"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
		#expect(result.reason == .exit)
	}

	@Test("an END block runs after a program that died, and the exit code stays 1")
	func endAfterDie() throws {
		guard let result = try run(["-e", "END { say 'cleanup' }; say 'main'; die 'boom'"]) else {
			return
		}
		#expect(result.standardOutput == "main\ncleanup\n")
		#expect(result.standardError.hasPrefix("boom\n"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("a program that dies in a file prints what came before and reports the message")
	func dieInFile() throws {
		guard let result = try run(["dies.raku"], files: ["dies.raku": "say 'one';\nsub f { die 'deep' }\nf();\n"]) else {
			return
		}
		#expect(result.standardOutput == "one\n")
		#expect(result.standardError.hasPrefix("deep\n"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("a failure in an END block makes the exit code 1 even when the program itself succeeded")
	func failureInEnd() throws {
		guard let result = try run(["-e", "END { die 'in end' }; say 'main'"]) else {
			return
		}
		#expect(result.standardOutput == "main\n")
		#expect(result.standardError.contains("in end"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}
}

/// A way of misusing the tool's command line.
struct UsageCase: Sendable, CustomTestStringConvertible {
	let arguments: [String]

	init(_ arguments: [String]) {
		self.arguments = arguments
	}

	var testDescription: String {
		arguments.isEmpty ? "no arguments" : arguments.joined(separator: " ").debugDescription
	}
}

@Suite("The command-line tool: usage")
struct ToolUsageTests {
	static let misuses: [UsageCase] = [
		UsageCase(["--bogus"]),
		UsageCase(["-x"]),
		UsageCase(["-Q", "say 1"]),
	]

	static let versionText = "Welcome to RakuKit v\(rakuKitVersion).\nImplementing the Raku® Programming Language v\(rakuLanguageVersion).\n"

	@Test("an unknown option gives one line on the standard error, nothing on the standard output, exit code 2", arguments: ToolUsageTests.misuses)
	func unknownOption(_ testCase: UsageCase) throws {
		guard let result = try run(testCase.arguments) else {
			return
		}
		let option = testCase.arguments[0]
		#expect(result.standardOutput.isEmpty, "\(testCase.testDescription): \(result.standardOutput.debugDescription)")
		#expect(result.standardError.hasPrefix("rakuswift: unknown option \(option)."), "\(testCase.testDescription): \(result.standardError.debugDescription)")
		let lines = result.standardError.split(separator: "\n", omittingEmptySubsequences: true)
		#expect(lines.count == 1, "\(testCase.testDescription): \(result.standardError.debugDescription)")
		#expect(result.standardError.hasSuffix("\n"))
		#expect(result.status == 2, "\(testCase.testDescription)")
	}

	@Test("an option that needs a value and has none is a usage error", arguments: ["-e", "-I", "-M"])
	func missingValue(_ option: String) throws {
		guard let result = try run([option]) else {
			return
		}
		#expect(result.standardOutput.isEmpty)
		#expect(result.standardError.hasPrefix("rakuswift: the option \(option) needs a value."), "\(result.standardError.debugDescription)")
		#expect(result.status == 2)
	}

	@Test("--version prints two lines about the tool and the language on the standard output, and succeeds")
	func version() throws {
		guard let result = try run(["--version"]) else {
			return
		}
		#expect(result.standardOutput == ToolUsageTests.versionText, "\(result.standardOutput.debugDescription)")
		#expect(result.standardError.isEmpty)
		#expect(result.status == 0)
	}

	@Test("-v is --version")
	func shortVersion() throws {
		guard let result = try run(["-v"]) else {
			return
		}
		#expect(result.standardOutput == ToolUsageTests.versionText, "\(result.standardOutput.debugDescription)")
		#expect(result.standardError.isEmpty)
		#expect(result.status == 0)
	}

	@Test("-v in front of -e wins: the version is shown and the code does not run")
	func versionBeforeCode() throws {
		guard let result = try run(["-v", "-e", "say 'ran'"]) else {
			return
		}
		#expect(result.standardOutput == ToolUsageTests.versionText, "\(result.standardOutput.debugDescription)")
		#expect(result.standardError.isEmpty)
		#expect(result.status == 0)
	}
}

// The expected output of these tests comes from running the same programs in
// the language itself with the same standard input.
@Suite("The command-line tool: the standard input as $*IN")
struct ToolInputTests {
	@Test("with -e the standard input is not the program: the program reads it as $*IN")
	func getAndLines() throws {
		guard let result = try run(["-e", "say $*IN.get; say $*IN.lines.elems; say $*IN.get.raku"], input: "first\nsecond\nthird\n") else {
			return
		}
		#expect(result.standardOutput == "first\n2\nNil\n", "\(result.standardOutput.debugDescription)")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("$*IN.slurp gives everything the tool is fed, the last line end included")
	func slurp() throws {
		guard let result = try run(["-e", "say $*IN.slurp.raku"], input: "alpha\nbeta\n") else {
			return
		}
		#expect(result.standardOutput == #""alpha\nbeta\n""# + "\n", "\(result.standardOutput.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("lines() without an object reads the standard input")
	func bareLines() throws {
		guard let result = try run(["-e", #"say lines().join("|")"#], input: "a\nb\nc\n") else {
			return
		}
		#expect(result.standardOutput == "a|b|c\n", "\(result.standardOutput.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("a program file reads the standard input as $*IN too")
	func programFile() throws {
		guard let result = try run(["prog.raku"], files: ["prog.raku": "say $*IN.slurp.chars\n"], input: "abc") else {
			return
		}
		#expect(result.standardOutput == "3\n", "\(result.standardOutput.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("an empty standard input gives Nil to get")
	func emptyInput() throws {
		guard let result = try run(["-e", "say $*IN.get.raku"], input: "") else {
			return
		}
		#expect(result.standardOutput == "Nil\n", "\(result.standardOutput.debugDescription)")
		#expect(result.status == 0)
	}
}

@Suite("The command-line tool: a closed output")
struct ToolClosedPipeTests {
	@Test("when nobody reads the standard output the tool ends without a message on the standard error")
	func closedPipeIsQuiet() throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try ToolSandbox()
		let pipe = Pipe()
		// The reader goes away before the tool writes anything.
		try pipe.fileHandleForReading.close()
		let result = try runTool(tool, ["-e", "say 'x'; say 'y'"], in: sandbox, standardOutput: pipe.fileHandleForWriting)
		try? pipe.fileHandleForWriting.close()
		guard let result else {
			return
		}
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		// A closed pipe ends the process by the signal, as it ends any
		// program that does not handle it, whatever the process that started
		// the tool had set.
		#expect(result.reason == .uncaughtSignal)
		#expect(result.status == SIGPIPE)
	}
}
