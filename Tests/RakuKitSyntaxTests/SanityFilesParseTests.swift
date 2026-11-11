// Every program of the basic sanity suite must parse. The files are read from
// the vendored test sources; a missing file is a
// problem of the environment and is reported as one.

import Foundation
import RakuKitSyntax
import Testing

/// The sanity programs in the order the suite runs them.
let sanityFileNames = [
	"11-tap", "01-literals", "19-say", "12-counter", "02-op-math",
	"04-op-cmp", "13-equal", "03-op-logic", "14-if", "05-var",
	"06-op-inplace", "07-op-string", "15-sub", "18-simple-multisubs", "20-defined",
	"16-eqv", "17-isa", "08-var-array", "21-try", "09-end-blocks", "10-regex",
]

/// The root of the repository, found from the location of this file.
private func repositoryRoot() -> URL {
	return URL(fileURLWithPath: #filePath)
		.deletingLastPathComponent()
		.deletingLastPathComponent()
		.deletingLastPathComponent()
}

private func sanityFile(_ name: String) -> URL {
	return repositoryRoot().appendingPathComponent("vendor/rakudo/t/01-sanity/\(name).t")
}

@Suite("Parser: the sanity programs")
struct SanityFilesParseTests {
	@Test("the sanity programs are present in the vendored sources")
	func sanityFilesExist() {
		let directory = repositoryRoot().appendingPathComponent("vendor/rakudo/t/01-sanity")
		var isDirectory: ObjCBool = false
		let exists = FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory)
		#expect(exists && isDirectory.boolValue, "environment problem: \(directory.path) is missing; run the source fetch script")
		for name in sanityFileNames {
			#expect(
				FileManager.default.fileExists(atPath: sanityFile(name).path),
				"environment problem: \(name).t is missing from the vendored sources")
		}
	}

	@Test("a sanity program parses without error", arguments: sanityFileNames)
	func parses(name: String) throws {
		let url = sanityFile(name)
		guard FileManager.default.fileExists(atPath: url.path) else {
			Issue.record("environment problem: \(url.path) is missing; the program cannot be checked")
			return
		}
		let text = try String(contentsOf: url, encoding: .utf8)
		do {
			let program = try Parser.parse(text, name: "\(name).t", environment: TestEnvironment())
			#expect(!program.statements.isEmpty, "\(name).t parsed to an empty program")
		} catch let failure as ParseFailure {
			let error = failure.primary
			Issue.record(
				"\(name).t: \(failure.typeName) at line \(error.line), column \(error.column): \(error.message)")
		}
	}

	@Test("a sanity program parses to the same statements statement by statement", arguments: sanityFileNames)
	func parsesStatementByStatement(name: String) throws {
		let url = sanityFile(name)
		guard FileManager.default.fileExists(atPath: url.path) else {
			Issue.record("environment problem: \(url.path) is missing; the program cannot be checked")
			return
		}
		let text = try String(contentsOf: url, encoding: .utf8)
		do {
			let whole = try Parser.parse(text, name: "\(name).t", environment: TestEnvironment())
			var parser = Parser(source: Source(text, name: "\(name).t"), environment: TestEnvironment())
			var statements: [Statement] = []
			while let statement = try parser.parseNextStatement() {
				statements.append(statement)
			}
			#expect(statements == whole.statements)
		} catch let failure as ParseFailure {
			let error = failure.primary
			Issue.record("\(name).t: \(failure.typeName) at line \(error.line): \(error.message)")
		}
	}
}
