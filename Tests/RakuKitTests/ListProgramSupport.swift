// The helper of the tests of the list functions: each runs a whole program in
// an interpreter of its own and compares what it printed.
//
// A program over an endless source always reads a bounded part of it: a test
// that never ends would hold up every other one.

import RakuKit
import Testing

/// Runs a program in a new interpreter and checks that it ended without an
/// error and printed what it should.
func expectListProgram(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}
