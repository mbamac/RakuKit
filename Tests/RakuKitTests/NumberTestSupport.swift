// Shared helpers of the tests that run small programs about numbers and
// strings and compare what they print with the expected output: a
// reader of the vector files in `Tests/Vectors/` and a way to run a program
// in an interpreter that is kept for many programs.
//
// The vector files are written by `scripts/vectors/number-vectors.pl` and
// `scripts/vectors/textform-vectors.raku`; they live outside the directory
// of any test target so that the package does not take them for resources.
// A file that is missing is reported as a problem of the environment and
// never lets a test pass quietly.

import Foundation
import RakuKit
import Testing

// MARK: Running programs

/// What one program printed and the error it raised, if any.
struct ProgramResult {
	var printed: String
	var error: RakuError?
}

extension CollectedInterpreter {
	/// Runs a program and returns what it printed (the new output only) and
	/// the error it raised. The interpreter stays usable for the next
	/// program; `my` variables do not survive the call.
	func run(_ source: String) -> ProgramResult {
		let before = output.text
		var raised: RakuError? = nil
		do {
			_ = try interpreter.evaluate(source)
		} catch let error as RakuError {
			raised = error
		} catch {
			Issue.record("\(source.debugDescription) raised something that is not a RakuError: \(error)")
		}
		let after = output.text
		// Scalars, not characters: a new piece of output may start with a
		// combining mark that joins the last character of the old output.
		let added = String(String.UnicodeScalarView(after.unicodeScalars.dropFirst(before.unicodeScalars.count)))
		return ProgramResult(printed: added, error: raised)
	}
}

extension CollectedInterpreter {
	/// Runs a program the way a script is run: the value of its last
	/// statement is sunk too, so a `Failure` it ends with is thrown, as it is
	/// when the program is a file. `run(_:)` above is `evaluate`, which hands
	/// that value to the host instead.
	func runAsScript(_ source: String) -> ProgramResult {
		let before = output.text
		let outcome = interpreter.run(source)
		let after = output.text
		let added = String(String.UnicodeScalarView(after.unicodeScalars.dropFirst(before.unicodeScalars.count)))
		return ProgramResult(printed: added, error: outcome.error)
	}
}

// MARK: Vector files

private let vectorsDirectory = URL(fileURLWithPath: #filePath)
	.deletingLastPathComponent()
	.deletingLastPathComponent()
	.appendingPathComponent("Vectors", isDirectory: true)

/// The text of a vector file, `nil` after recording an issue when it cannot
/// be read.
func readVectorText(_ relativePath: String) -> String? {
	let url = vectorsDirectory.appendingPathComponent(relativePath)
	do {
		return try String(contentsOf: url, encoding: .utf8)
	} catch {
		Issue.record("the vector file \(url.path) cannot be read (\(error)); see scripts/vectors/")
		return nil
	}
}

/// A text with `\\`, `\t` and `\n` written out, as the vector files have it.
func unescapeVectorText(_ text: Substring) -> String {
	var result = ""
	var iterator = text.makeIterator()
	while let character = iterator.next() {
		guard character == "\\" else {
			result.append(character)
			continue
		}
		switch iterator.next() {
		case "n"?: result.append("\n")
		case "t"?: result.append("\t")
		case "\\"?: result.append("\\")
		case let other?:
			result.append("\\")
			result.append(other)
		case nil: result.append("\\")
		}
	}
	return result
}

/// One program of a vector file with what it has to do.
struct ProgramVector: Sendable {
	enum Kind: Sendable {
		/// The program prints the output and finishes.
		case output
		/// The program prints the output, then fails with this message.
		case failure
		/// As `failure`, with the message starting with the text.
		case failureStartingWith
	}

	let kind: Kind
	let program: String
	/// What the program prints (before failing, for a failure).
	let printed: String
	/// The first line of the message of the error; empty for `output`.
	let message: String
	/// The line in the vector file, counted from 1.
	let line: Int
}

/// Reads `Tests/Vectors/numbers/<name>.txt`.
func loadProgramVectors(_ name: String) -> [ProgramVector] {
	guard let text = readVectorText("numbers/\(name).txt") else {
		return []
	}
	var vectors: [ProgramVector] = []
	var number = 0
	for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
		number += 1
		if line.isEmpty || line.hasPrefix("#") {
			continue
		}
		let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
		switch fields[0] {
		case "ok" where fields.count == 3:
			vectors.append(ProgramVector(kind: .output, program: unescapeVectorText(fields[1]), printed: unescapeVectorText(fields[2]), message: "", line: number))
		case "err" where fields.count == 4:
			vectors.append(ProgramVector(kind: .failure, program: unescapeVectorText(fields[1]), printed: unescapeVectorText(fields[2]), message: unescapeVectorText(fields[3]), line: number))
		case "errp" where fields.count == 4:
			vectors.append(ProgramVector(kind: .failureStartingWith, program: unescapeVectorText(fields[1]), printed: unescapeVectorText(fields[2]), message: unescapeVectorText(fields[3]), line: number))
		default:
			Issue.record("numbers/\(name).txt line \(number) is not a vector")
		}
	}
	return vectors
}

/// A short form of a text for a message about a failure.
func abbreviatedText(_ text: String) -> String {
	let flattened = text.replacingOccurrences(of: "\n", with: "\\n")
	return flattened.count > 100 ? String(flattened.prefix(100)) + "..." : flattened
}

/// How a program fell short of its vector, or `nil` when it did what the
/// vector says.
func problem(of result: ProgramResult, against vector: ProgramVector) -> String? {
	switch vector.kind {
	case .output:
		if let error = result.error {
			return "failed with \(error.typeName): \(abbreviatedText(error.message)); expected the output \(abbreviatedText(vector.printed))"
		}
		if result.printed != vector.printed {
			return "printed \(abbreviatedText(result.printed)), expected \(abbreviatedText(vector.printed))"
		}
		return nil
	case .failure, .failureStartingWith:
		guard let error = result.error else {
			return "printed \(abbreviatedText(result.printed)) and did not fail; expected the message \(abbreviatedText(vector.message))"
		}
		let firstLine = error.message.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
		let matches = vector.kind == .failure ? firstLine == vector.message : firstLine.hasPrefix(vector.message)
		if !matches {
			return "failed with \(abbreviatedText(firstLine)), expected \(abbreviatedText(vector.message))"
		}
		if result.printed != vector.printed {
			return "printed \(abbreviatedText(result.printed)) before failing, expected \(abbreviatedText(vector.printed))"
		}
		return nil
	}
}
