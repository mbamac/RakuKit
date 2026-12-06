// Helpers of the tests of the programs that reach the system: files, paths,
// processes, the working directory and the input.
//
// Every program is a file in `scripts/vectors/system-programs/`, run in a
// directory of its own that is the working directory of the interpreter. The
// expected output of a test comes from running the same file in the language
// itself (`scripts/vectors/system-program-vectors.sh`, both front-ends).

import Foundation
import RakuKit
import Testing

/// A directory in the temporary directory, under its physical path so that the
/// path a program sees equals the path a child process reports, removed
/// when the value goes away.
final class ScratchDirectory {
	let url: URL

	init() throws {
		// `resolvingSymlinksInPath()` strips a leading `/private` on purpose,
		// while a child process reports the physical path; `realpath` gives
		// the physical one.
		let created = FileManager.default.temporaryDirectory
			.appendingPathComponent("rakukit-system-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: created, withIntermediateDirectories: true)
		guard let physical = realpath(created.path, nil) else {
			url = created
			return
		}
		defer { free(physical) }
		url = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
	}

	deinit {
		try? FileManager.default.removeItem(at: url)
	}

	var path: String {
		url.path
	}

	/// Writes a file below the directory, with the directories on the way.
	func write(_ name: String, _ text: String) throws {
		let file = url.appendingPathComponent(name)
		try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
		try Data(text.utf8).write(to: file)
	}

	/// The text of a file below the directory; `nil` when there is none.
	func read(_ name: String) -> String? {
		try? String(contentsOf: url.appendingPathComponent(name), encoding: .utf8)
	}

	/// Whether something of that name is below the directory.
	func exists(_ name: String) -> Bool {
		FileManager.default.fileExists(atPath: url.appendingPathComponent(name).path)
	}

	/// Whether the name is a directory below this one.
	func isDirectory(_ name: String) -> Bool {
		var flag: ObjCBool = false
		let found = FileManager.default.fileExists(atPath: url.appendingPathComponent(name).path, isDirectory: &flag)
		return found && flag.boolValue
	}

}

private let systemProgramsDirectory = URL(fileURLWithPath: #filePath)
	.deletingLastPathComponent()
	.deletingLastPathComponent()
	.deletingLastPathComponent()
	.appendingPathComponent("scripts/vectors/system-programs", isDirectory: true)

/// The text of a program of `scripts/vectors/system-programs/`, or an empty
/// text after recording an issue when it cannot be read.
func systemProgram(_ name: String) -> String {
	let url = systemProgramsDirectory.appendingPathComponent("\(name).raku")
	do {
		return try String(contentsOf: url, encoding: .utf8)
	} catch {
		Issue.record("the program \(url.path) cannot be read (\(error)); see scripts/vectors/")
		return ""
	}
}

/// The settings of an interpreter that reaches the system and works in the
/// directory: a minimal environment, so that no test depends on the one of
/// the user.
func systemConfiguration(
	in directory: ScratchDirectory, environment: [String: String]? = nil, executablePath: String? = nil
) -> Interpreter.Configuration {
	var configuration = fullAccessConfiguration()
	configuration.workingDirectory = directory.path
	configuration.environment = environment ?? ["PATH": "/usr/bin:/bin"]
	configuration.executablePath = executablePath
	return configuration
}

/// Runs the source as a program in an interpreter that works in the
/// directory and returns the lines it printed. An error of the program is
/// recorded as an issue naming its class and message, and the lines printed
/// before it are returned.
func printedLines(
	_ source: String, in directory: ScratchDirectory, configuration: Interpreter.Configuration? = nil,
	sourceName: String? = nil, input: Interpreter.InputHandler? = nil, sourceLocation: SourceLocation = #_sourceLocation
) throws -> [String] {
	let host = try CollectedInterpreter(configuration: configuration ?? systemConfiguration(in: directory))
	host.interpreter.input = input
	do {
		try host.interpreter.evaluate(source, sourceName: sourceName)
	} catch let error as RakuError {
		Issue.record("the program raised \(error.typeName): \(error.message) (line \(String(describing: error.line)))", sourceLocation: sourceLocation)
	}
	return host.output.lines
}

/// Runs the program of the file in an interpreter that works in the directory.
func printedLines(
	program name: String, in directory: ScratchDirectory, configuration: Interpreter.Configuration? = nil,
	input: Interpreter.InputHandler? = nil, sourceLocation: SourceLocation = #_sourceLocation
) throws -> [String] {
	try printedLines(systemProgram(name), in: directory, configuration: configuration, sourceName: "\(name).raku", input: input, sourceLocation: sourceLocation)
}

/// Compares what a program printed with what it has to print, line by line,
/// so that the report names the first line that differs.
func expectLines(_ actual: [String], _ expected: [String], sourceLocation: SourceLocation = #_sourceLocation) {
	for (index, line) in expected.enumerated() {
		let got = index < actual.count ? actual[index] : "<no line>"
		#expect(got == line, "line \(index + 1): \(got.debugDescription) is not \(line.debugDescription)", sourceLocation: sourceLocation)
	}
	#expect(actual.count == expected.count, "\(actual.count) lines printed, \(expected.count) expected; the extra: \(Array(actual.dropFirst(expected.count)))", sourceLocation: sourceLocation)
}

/// A handler of input that serves pieces one call at a time and then reports
/// the end.
final class InputPieces: @unchecked Sendable {
	private let lock = NSLock()
	private var remaining: [String]

	init(_ pieces: [String]) {
		remaining = pieces
	}

	var handler: Interpreter.InputHandler {
		{ [self] in
			lock.withLock {
				remaining.isEmpty ? nil : remaining.removeFirst()
			}
		}
	}
}

/// The names below a directory that tell of a precompiled module: a program
/// that only uses a module leaves none.
func precompilationTraces(in directory: URL) -> [String] {
	let enumerator = FileManager.default.enumerator(atPath: directory.path)
	var traces: [String] = []
	while let name = enumerator?.nextObject() as? String {
		let last = (name as NSString).lastPathComponent.lowercased()
		if last.contains("precomp") || last.hasSuffix(".moarvm") || last.hasSuffix(".repo-id") {
			traces.append(name)
		}
	}
	return traces
}
