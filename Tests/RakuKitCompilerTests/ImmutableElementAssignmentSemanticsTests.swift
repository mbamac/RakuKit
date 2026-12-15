// Compiled programs that assign to an element of a list or a range that cannot
// be changed. These programs run without the built-in library, so only what the
// core knows is checked: the class of the error and the start of the message.
// The text of the list and the value the error carries are checked with the
// library in `RakuKitTests` (`ImmutableListElementProgramTests`).
//
// Expected values come from running the language: the class is
// `X::Assignment::RO` and the message begins with `Cannot modify an immutable`
// and the type of the target.

import Testing

@Suite("Compiled programs: an assignment to an element of a list that cannot be changed")
struct ImmutableElementAssignmentSemanticsTests {
	static let cases: [(source: String, start: String)] = [
		(source: "my $a = (1,2,3); $a[42] = 21", start: "Cannot modify an immutable List"),
		(source: "my $a = (1,2,3); $a[0] = 21", start: "Cannot modify an immutable List"),
		(source: "my $a = ^10; $a[1] = 21", start: "Cannot modify an immutable Range"),
		(source: "my @l := (1,2,3); @l[5] = 1", start: "Cannot modify an immutable List"),
	]

	@Test("the assignment is an error that names the type of the list", arguments: HeapMode.allCases, ImmutableElementAssignmentSemanticsTests.cases)
	func refused(_ mode: HeapMode, _ testCase: (source: String, start: String)) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == "X::Assignment::RO", "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.message.hasPrefix(testCase.start), "\(testCase.source.debugDescription): \(fault.message)")
	}

	static let allowed: [String] = [
		// An element that is a container takes the assignment
		"my $y = 5; my $a = (1, $y, 3); $a[1] = 9",
		// An array grows
		"my @a; @a[3] = 1",
	]

	@Test("an element that is a container, and an array, take the assignment", arguments: HeapMode.allCases, ImmutableElementAssignmentSemanticsTests.allowed)
	func accepted(_ mode: HeapMode, _ source: String) throws {
		let run = try runProgram(source, mode)
		#expect(run.fault == nil, "\(source.debugDescription): \(run.summary)")
		#expect(run.failure == nil, "\(source.debugDescription): \(run.summary)")
	}
}
