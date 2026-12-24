// The helper of the tests about signatures for programs that have to end with
// an exception: the class, the whole message and what was printed before.
//
// Expected values come from running the language.

import RakuKit
import Testing

/// A program that has to end with an exception.
struct RaisedCase: Sendable, CustomTestStringConvertible {
	let source: String
	let typeName: String
	/// The whole message; `nil` when only the class is compared.
	let message: String?
	/// What the program prints before it fails; empty for an error found
	/// when compiling.
	let printed: String

	init(_ source: String, _ typeName: String, _ message: String?, printed: String = "") {
		self.source = source
		self.typeName = typeName
		self.message = message
		self.printed = printed
	}

	var testDescription: String {
		source.debugDescription
	}
}

/// Runs a program in a new interpreter and checks how it failed.
func expectRaised(_ testCase: RaisedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	guard let error = result.error else {
		Issue.record(
			"\(testCase.source.debugDescription) did not fail; printed \(result.printed.debugDescription)",
			sourceLocation: sourceLocation)
		return
	}
	#expect(
		error.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(error.message.debugDescription)",
		sourceLocation: sourceLocation)
	if let message = testCase.message {
		#expect(error.message == message, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
	}
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}
