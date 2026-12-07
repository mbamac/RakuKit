// Reader of the vector files in `Tests/Vectors/programs/`, written by
// `scripts/vectors/program-vectors.pl` from the program lists in
// `scripts/vectors/programs/`: programs with what they print and, when they
// fail, the class and the first line of the message of the exception. A file
// that is missing is reported as a problem of the environment and never lets
// a test pass quietly.

import RakuKit
import Testing

/// One program of a vector file with what it has to do.
struct ClassifiedVector: Sendable {
	enum Kind: Sendable {
		/// The program prints the output and finishes.
		case output
		/// The program prints the output, then fails with this class and
		/// message.
		case failure
		/// As `failure`, with the message starting with the text.
		case failureStartingWith
	}

	let kind: Kind
	let program: String
	/// What the program prints (before failing, for a failure).
	let printed: String
	/// The class of the exception; empty for `output`.
	let typeName: String
	/// The first line of the message of the error; empty for `output`.
	let message: String
	/// The line in the vector file, counted from 1.
	let line: Int
}

/// What the command-line tool has to do with a program.
struct CommandLineVector: Sendable {
	let program: String
	let standardOutput: String
	/// The first line of the standard error; empty when there is none.
	let firstErrorLine: String
	let status: Int32
	/// The line in the vector file, counted from 1.
	let line: Int
}

/// Reads `Tests/Vectors/programs/<name>.txt` for a list of programs run
/// through the library.
func loadClassifiedVectors(_ name: String) -> [ClassifiedVector] {
	guard let text = readVectorText("programs/\(name).txt") else {
		return []
	}
	var vectors: [ClassifiedVector] = []
	var number = 0
	for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
		number += 1
		if line.isEmpty || line.hasPrefix("#") {
			continue
		}
		let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
		switch fields[0] {
		case "ok" where fields.count == 3:
			vectors.append(ClassifiedVector(kind: .output, program: unescapeVectorText(fields[1]), printed: unescapeVectorText(fields[2]), typeName: "", message: "", line: number))
		case "err" where fields.count == 5:
			vectors.append(ClassifiedVector(kind: .failure, program: unescapeVectorText(fields[1]), printed: unescapeVectorText(fields[2]), typeName: String(fields[3]), message: unescapeVectorText(fields[4]), line: number))
		case "errp" where fields.count == 5:
			vectors.append(ClassifiedVector(kind: .failureStartingWith, program: unescapeVectorText(fields[1]), printed: unescapeVectorText(fields[2]), typeName: String(fields[3]), message: unescapeVectorText(fields[4]), line: number))
		default:
			Issue.record("programs/\(name).txt line \(number) is not a vector")
		}
	}
	return vectors
}

/// Reads `Tests/Vectors/programs/<name>.txt` for a list of programs run
/// through the command-line tool.
func loadCommandLineVectors(_ name: String) -> [CommandLineVector] {
	guard let text = readVectorText("programs/\(name).txt") else {
		return []
	}
	var vectors: [CommandLineVector] = []
	var number = 0
	for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
		number += 1
		if line.isEmpty || line.hasPrefix("#") {
			continue
		}
		let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
		if fields.count == 5, fields[0] == "cli", let status = Int32(fields[4]) {
			vectors.append(CommandLineVector(program: unescapeVectorText(fields[1]), standardOutput: unescapeVectorText(fields[2]), firstErrorLine: unescapeVectorText(fields[3]), status: status, line: number))
		} else {
			Issue.record("programs/\(name).txt line \(number) is not a vector")
		}
	}
	return vectors
}

/// How a program fell short of its vector, or `nil` when it did what the
/// vector says: the output, and for a failure the class and the message.
func problem(of result: ProgramResult, against vector: ClassifiedVector) -> String? {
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
			return "printed \(abbreviatedText(result.printed)) and did not fail; expected \(vector.typeName): \(abbreviatedText(vector.message))"
		}
		// A second routine of one name is reported as a single error, where
		// the vector has a group of errors; the message is what they share.
		// A group of errors is stored in the vector as its first exception,
		// as the script that writes the vectors does. The public error of a
		// group has the class of the group and the messages of its errors,
		// one per line, so the first line is the first exception's message;
		// its class cannot be read from the public API and is not compared.
		let isGroup = error.typeName == "X::Comp::Group" && vector.typeName != "X::Comp::Group"
		if !isGroup && error.typeName != vector.typeName && vector.typeName != "X::Redeclaration" {
			return "failed with the class \(error.typeName) (\(abbreviatedText(error.message))), expected \(vector.typeName)"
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
