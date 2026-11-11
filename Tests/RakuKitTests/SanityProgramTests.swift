// Tests that run the sanity programs through the public API and compare
// what they print with the expected output.
//
// The programs are read from the vendored sources, the expected output from
// the vector files in `Tests/Vectors/sanity/<program>.out`, outside the
// directory of any test target so that the package does not take them for
// unhandled resources. The script `scripts/vectors/sanity-vectors.sh` writes
// those files. A program or
// a vector that is missing is reported as a problem of the environment; it
// never lets a test pass quietly.

import Foundation
import RakuKit
import Testing

/// Where the files of the repository are, found from the location of this
/// source file: `Tests/RakuKitTests/<this file>`.
private let repositoryRoot: URL = {
	URL(fileURLWithPath: #filePath)
		.deletingLastPathComponent()
		.deletingLastPathComponent()
		.deletingLastPathComponent()
}()

private let sanityProgramsDirectory = repositoryRoot.appendingPathComponent("vendor/rakudo/t/01-sanity", isDirectory: true)

private let sanityVectorsDirectory = repositoryRoot.appendingPathComponent("Tests/Vectors/sanity", isDirectory: true)

/// Reads a UTF-8 text file; records an issue naming the file when it cannot
/// be read.
private func readText(_ url: URL, what: String) -> String? {
	do {
		return try String(contentsOf: url, encoding: .utf8)
	} catch {
		Issue.record("\(what) cannot be read: \(url.path) (\(error)). The vendored sources or the vector files are missing; see scripts/vectors/sanity-vectors.sh and scripts/fetch-sources.sh.")
		return nil
	}
}

@Suite("Sanity programs: the expected output")
struct SanityProgramTests {
	/// The programs, ordered by how much of the language they need.
	static let programs: [String] = [
		"11-tap.t",
		"01-literals.t",
		"19-say.t",
		"12-counter.t",
		"02-op-math.t",
		"04-op-cmp.t",
		"13-equal.t",
		"03-op-logic.t",
		"14-if.t",
		"05-var.t",
		"06-op-inplace.t",
		"07-op-string.t",
		"15-sub.t",
		"18-simple-multisubs.t",
		"20-defined.t",
		"16-eqv.t",
		"17-isa.t",
		"08-var-array.t",
		"21-try.t",
		"09-end-blocks.t",
		"10-regex.t",
	]

	@Test("a sanity program prints the expected output and writes nothing to the error output", arguments: SanityProgramTests.programs)
	func outputMatches(_ program: String) throws {
		let sourceURL = sanityProgramsDirectory.appendingPathComponent(program)
		let vectorURL = sanityVectorsDirectory.appendingPathComponent(program + ".out")
		guard let source = readText(sourceURL, what: "the sanity program \(program)") else {
			return
		}
		guard let expected = readText(vectorURL, what: "the expected output of \(program)") else {
			return
		}
		let host = try CollectedInterpreter()
		do {
			try host.evaluate(source)
		} catch let error as RakuError {
			Issue.record("\(program) failed: \(error.typeName) at line \(error.line.map(String.init) ?? "?"): \(error.message)")
		}
		#expect(host.output.text == expected, "\(program): output differs from the expected one")
		#expect(host.errors.text.isEmpty, "\(program): wrote to the error output: \(host.errors.text.debugDescription)")
	}

	@Test("the expected outputs are the plain test protocol: a plan line, then result lines", arguments: SanityProgramTests.programs)
	func vectorsAreProtocolOutput(_ program: String) throws {
		let vectorURL = sanityVectorsDirectory.appendingPathComponent(program + ".out")
		guard let expected = readText(vectorURL, what: "the expected output of \(program)") else {
			return
		}
		let lines = expected.components(separatedBy: "\n").filter { !$0.isEmpty }
		#expect(lines.first?.hasPrefix("1..") == true, "\(program): no plan line")
		#expect(!lines.contains { $0.hasPrefix("not ok") && !$0.contains("# TODO") }, "\(program): the expected output reports a failure")
	}
}
