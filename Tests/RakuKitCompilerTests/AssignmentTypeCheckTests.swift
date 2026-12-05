// A value of the wrong type assigned to a typed variable, in a runtime that
// has no class of exceptions with fields: the failure is the same class with
// the same message as when the class has them.

import RakuKitCore
import Testing

@Suite("Assignment to a typed variable: the failure without the library")
struct AssignmentTypeCheckSemanticsTests {
	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase(
			"my Int $x = 'a'", "X::TypeCheck::Assignment",
			"Type check failed in assignment to $x; expected Int but got Str (\"a\")"),
		RuntimeErrorCase(
			"my Int $y = 1; $y = 'a'", "X::TypeCheck::Assignment",
			"Type check failed in assignment to $y; expected Int but got Str (\"a\")"),
	]

	@Test("the class and the message name the variable, the type and the value", arguments: HeapMode.allCases, AssignmentTypeCheckSemanticsTests.errors)
	func typeCheck(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}
}
