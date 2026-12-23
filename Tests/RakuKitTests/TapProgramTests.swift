// Programs that use the `Test` module, run through the built `rakuswift`:
// the standard output, the standard error and the exit code of each are
// compared separately with what the language gives the same program.
//
// Expected values come from running the language; the programs are in
// `scripts/vectors/tap/programs.tap`, and `scripts/vectors/tap-vectors.sh`
// writes `Tests/raku/tap/NN-name.t` and the files `.out`, `.err` and `.rc`
// beside each program. A program is run as a path relative to its working
// directory, so that the lines "# at PLIK line N" name it the way the
// language does.
//
// The standard error is compared character by character. The one exception is
// the program in `programsWithAnInstallationTrace`: the language wrote a line
// of trace into its file that names the place the language was installed
// (a path and a short name of the module), which the tool cannot have; the
// lines of that trace, the ones that start with white space or with "in ",
// are left out of both sides for it.

import Foundation
import Testing

private let tapDirectory = URL(fileURLWithPath: #filePath)
	.deletingLastPathComponent()
	.deletingLastPathComponent()
	.deletingLastPathComponent()
	.appendingPathComponent("Tests/raku/tap", isDirectory: true)

/// The programs whose expected standard error holds a line of trace from the
/// installation of the language.
private let programsWithAnInstallationTrace: Set<String> = ["20-skip-noninteger.t"]

/// The standard error without the lines of a trace.
///
/// The language writes an empty line after the trace of an exception; the one
/// empty line that comes right after removed trace lines goes with them, and
/// every other empty line stays.
func withoutTraceLines(_ text: String) -> String {
	var kept: [Substring] = []
	var afterTrace = false
	for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
		if line.hasPrefix(" ") || line.hasPrefix("\t") || line.hasPrefix("in ") {
			afterTrace = true
			continue
		}
		if afterTrace && line.isEmpty {
			afterTrace = false
			continue
		}
		afterTrace = false
		kept.append(line)
	}
	return kept.joined(separator: "\n")
}

private func tapPrograms() -> [String] {
	let names = (try? FileManager.default.contentsOfDirectory(atPath: tapDirectory.path)) ?? []
	return names.filter { $0.hasSuffix(".t") }.sorted()
}

private func expected(_ name: String, _ suffix: String) -> String? {
	let url = tapDirectory.appendingPathComponent(String(name.dropLast(2)) + suffix)
	return try? String(contentsOf: url, encoding: .utf8)
}

@Suite("The command-line tool: programs that use the Test module")
struct TapProgramTests {
	@Test("there are programs to run")
	func programsExist() {
		#expect(tapPrograms().count >= 117, "\(tapPrograms().count) programs in \(tapDirectory.path)")
	}

	@Test("a program prints the output, the error and the exit code the language gives it", arguments: tapPrograms())
	func program(_ name: String) throws {
		guard let tool = locateTool() else {
			return
		}
		let wantedOutput = try #require(expected(name, ".out"), "\(name): no .out file")
		let wantedError = try #require(expected(name, ".err"), "\(name): no .err file")
		let wantedStatus = try #require(expected(name, ".rc").flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }, "\(name): no .rc file")
		let source = try String(contentsOf: tapDirectory.appendingPathComponent(name), encoding: .utf8)
		let sandbox = try ToolSandbox()
		try sandbox.write(name, source)
		guard let result = try runTool(tool, [name], in: sandbox) else {
			return
		}
		#expect(result.standardOutput == wantedOutput, "\(name): standard output")
		if programsWithAnInstallationTrace.contains(name) {
			#expect(withoutTraceLines(result.standardError) == withoutTraceLines(wantedError), "\(name): standard error")
		} else {
			#expect(result.standardError == wantedError, "\(name): standard error")
		}
		#expect(result.status == wantedStatus, "\(name): exit code")
		#expect(result.reason == .exit, "\(name): ended by a signal")
	}
}
