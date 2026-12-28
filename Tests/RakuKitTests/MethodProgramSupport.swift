// The helper of the tests of method calls for programs that must not compile
// and whose class of error is not part of the rule.

import RakuKit
import Testing

/// Checks that a program is refused before its first statement runs.
func expectNotCompiled(_ source: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run("say 'x'; " + source)
	#expect(result.error != nil, "\(source.debugDescription) did not fail", sourceLocation: sourceLocation)
	#expect(result.printed == "", "\(source.debugDescription)", sourceLocation: sourceLocation)
}
