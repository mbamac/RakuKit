// Tests of the exit codes of `rakuswift` and of what it writes around the end
// of a program: `exit`, an error that nothing catches, the `END` blocks that
// still run, and the `Test` module that sets the code of a failed run.
//
// Expected values come from running the language; the programs that use the
// `Test` module and their output are in `Tests/raku/tap/`.

import Foundation
import Testing

private func runProgramText(_ arguments: [String], files: [String: String] = [:]) throws -> ToolResult? {
	guard let tool = locateTool() else {
		return nil
	}
	let sandbox = try ToolSandbox()
	for (name, text) in files {
		try sandbox.write(name, text)
	}
	return try runTool(tool, arguments, in: sandbox)
}

struct ExitCodeCase: Sendable, CustomTestStringConvertible {
	let code: String
	let status: Int32

	init(_ code: String, _ status: Int32) {
		self.code = code
		self.status = status
	}

	var testDescription: String { "\(code) -> \(status)" }
}

@Suite("The command-line tool: exit codes")
struct ToolExitCodeTests {
	static let cases: [ExitCodeCase] = [
		ExitCodeCase("say 1", 0),
		ExitCodeCase("exit", 0),
		ExitCodeCase("exit 3", 3),
		ExitCodeCase("exit 256", 0),
		ExitCodeCase("exit 255", 255),
		ExitCodeCase("die 'boom'", 1),
		ExitCodeCase("say 1; exit 3; say 2", 3),
		ExitCodeCase("try { exit 3 }; say 2", 3),
		ExitCodeCase("END { exit 5 }; die 'boom'", 5),
		ExitCodeCase("END { say 'e' }; exit 2", 2),
		ExitCodeCase("use Test; plan 1; ok 1, 'a'", 0),
		ExitCodeCase("use Test; plan 1; ok 0, 'a'", 1),
		ExitCodeCase("use Test; plan 2; ok 1, 'a'", 255),
		ExitCodeCase("use Test; plan 2; die 'boom'", 255),
	]

	@Test("the exit code is the status of exit, 255 for a plan that was not kept, 1 after an error", arguments: ToolExitCodeTests.cases)
	func status(_ testCase: ExitCodeCase) throws {
		guard let result = try runProgramText(["-e", testCase.code]) else {
			return
		}
		#expect(result.status == testCase.status, "\(testCase.code): \(result.standardError.debugDescription)")
		#expect(result.reason == .exit)
	}

	@Test("exit stops the program: nothing after it prints, and the END blocks do")
	func stopsButEndsRun() throws {
		guard let result = try runProgramText(["-e", "END { say 'end' }; say 'a'; exit 3; say 'b'"]) else {
			return
		}
		#expect(result.standardOutput == "a\nend\n")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 3)
	}

	@Test("the message of an error nothing caught is written before the END blocks run")
	func messageBeforeEnd() throws {
		guard let result = try runProgramText(["-e", "END { note 'end' }; die 'boom'"]) else {
			return
		}
		let lines = result.standardError.split(separator: "\n").map(String.init).filter { !$0.hasPrefix(" ") && !$0.hasPrefix("in ") }
		#expect(lines == ["boom", "end"], "\(result.standardError.debugDescription)")
		#expect(result.standardOutput.isEmpty)
		#expect(result.status == 1)
	}

	@Test("note writes to the standard error and nothing to the standard output")
	func note() throws {
		guard let result = try runProgramText(["-e", "note 'a'; say 'b'"]) else {
			return
		}
		#expect(result.standardOutput == "b\n")
		#expect(result.standardError == "a\n")
		#expect(result.status == 0)
	}
}

@Suite("The command-line tool: the Test module")
struct ToolTestModuleTests {
	@Test("a plan and a passing test print the plan and the line of the test")
	func passing() throws {
		guard let result = try runProgramText(["-e", "use Test; plan 1; ok 1, 'a'"]) else {
			return
		}
		#expect(result.standardOutput == "1..1\nok 1 - a\n")
		#expect(result.standardError.isEmpty, "\(result.standardError.debugDescription)")
		#expect(result.status == 0)
	}

	@Test("a failed test names the line of the call, and the source is -e for code given with -e")
	func failingInCode() throws {
		guard let result = try runProgramText(["-e", "use Test; plan 1; ok 0, 'a'"]) else {
			return
		}
		#expect(result.standardOutput == "1..1\nnot ok 1 - a\n")
		#expect(result.standardError.hasPrefix("# Failed test 'a'\n# at -e line 1\n"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("a failed test in a file names the path as it was given")
	func failingInFile() throws {
		guard let result = try runProgramText(["./x.t"], files: ["x.t": "use Test;\nplan 1;\nok 0, 'a';\n"]) else {
			return
		}
		#expect(result.standardOutput == "1..1\nnot ok 1 - a\n")
		#expect(result.standardError.hasPrefix("# Failed test 'a'\n# at ./x.t line 3\n"), "\(result.standardError.debugDescription)")
		#expect(result.status == 1)
	}

	@Test("a plan that was not kept is told on the standard error and ends with 255")
	func planNotKept() throws {
		guard let result = try runProgramText(["-e", "use Test; plan 2; ok 1, 'a'"]) else {
			return
		}
		#expect(result.standardOutput == "1..2\nok 1 - a\n")
		#expect(result.standardError.contains("# You planned 2 tests, but ran 1"), "\(result.standardError.debugDescription)")
		#expect(result.status == 255)
	}

	@Test("an error after the plan is written with the message of the error, and ends with 255")
	func dieAfterPlan() throws {
		guard let result = try runProgramText(["-e", "use Test; plan 2; die 'boom'"]) else {
			return
		}
		#expect(result.standardError.hasPrefix("boom\n"), "\(result.standardError.debugDescription)")
		#expect(result.status == 255)
	}
}
