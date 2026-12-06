// Tests of the processes a program starts: `run`, `shell` and `qx`/`qqx` with
// their redirections, the `Proc` they give back, and what the sink context
// does with a process that did not succeed.
//
// The programs are in `scripts/vectors/system-programs/`; the expected
// output comes from running them in the language itself
// (`scripts/vectors/system-program-vectors.sh`). Every command is short and
// ends by itself.

import Foundation
import RakuKit
import Testing

@Suite("Programs: run, shell and qx")
struct SystemProcessProgramTests {
	@Test("run with :out gives the output of the command, and its exit code, signal and truth")
	func run() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "process-run", in: directory)
		expectLines(lines, [
			#""hi\n""#,
			"0 0 True 0",
			"True",
			"1 False 1 False",
			"one|two",
		])
	}

	@Test("shell with :out, :err and :merge separates or joins the streams, and gives the exit code")
	func shell() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "process-shell", in: directory)
		expectLines(lines, [
			#""out\n""#,
			#""err\n""#,
			"0",
			"a|b|c",
			"3 False 3",
		])
	}

	@Test("a process that did not succeed throws X::Proc::Unsuccessful when its result is sunk")
	func sink() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "process-sink", in: directory)
		expectLines(lines, [
			"X::Proc::Unsuccessful",
			"The spawned command '/usr/bin/false' exited unsuccessfully (exit code: 1, signal: 0)",
			"1",
			"X::Proc::Unsuccessful",
			"The spawned command 'exit 2' exited unsuccessfully (exit code: 2, signal: 0)",
			"ran",
		])
	}

	@Test("qx and qqx give the output of the command; only qqx interpolates")
	func commandQuotes() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "process-qx", in: directory)
		expectLines(lines, [
			#""hi\n""#,
			#""hi there\n""#,
			#""\$v\n""#,
		])
	}

	@Test("the options :env, :cwd and :!in, the environment of the program and its working directory reach the command")
	func options() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "process-options", in: directory)
		expectLines(lines, [
			#""envval\n""#,
			#""/\n""#,
			#""done\n""#,
			#""program-set\n""#,
			"True",
			"True",
			"sub",
		])
		#expect(FileManager.default.currentDirectoryPath != directory.path, "the working directory of the process is not the one of the program")
	}

	@Test("a command that is not there ends with exit code -1 and no exception")
	func missingCommand() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(
			#"""
			my $p = run '/nonexistent/rakukit-command', :out;
			say $p.exitcode;
			say $p.so;
			"""#, in: directory)
		expectLines(lines, ["-1", "False"])
	}

	@Test("without access to the system a program cannot start a process")
	func denied() throws {
		let directory = try ScratchDirectory()
		var configuration = Interpreter.Configuration()
		configuration.workingDirectory = directory.path
		let lines = try printedLines(
			#"""
			try { my $r = run('/bin/echo', 'x'); say $r ~~ Failure ?? $r.exception.^name !! 'allowed'; CATCH { default { say .^name } } }
			try { my $r = shell('echo x'); say $r ~~ Failure ?? $r.exception.^name !! 'allowed'; CATCH { default { say .^name } } }
			try { my $r = qqx{/bin/echo x}; say $r ~~ Failure ?? $r.exception.^name !! 'allowed'; CATCH { default { say .^name } } }
			"""#, in: directory, configuration: configuration)
		expectLines(lines, ["X::RakuKit::Denied", "X::RakuKit::Denied", "X::RakuKit::Denied"])
	}
}
