// The helper shared by the program tests of the second operator stage: run a
// program in an interpreter of its own, check that it ended without an error
// and compare what it printed.

import RakuKit
import Testing

/// Runs a program in a new interpreter and checks that it ended without an
/// error and printed what it should.
func expectStageOutput(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}
