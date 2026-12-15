// The methods and routines that change an array: push, append, unshift,
// prepend, pop and shift. What they give back, what the array holds after
// them, what a list or an empty array does to them, and the messages of
// their errors.
//
// Expected values come from running the language, not from the code under
// test: the programs are in `scripts/vectors/programs/elements.programs`,
// and each row below is one of their calls with the gist of the array in
// place of the output.

import RakuKitCore
import Testing

/// What a call of a method that changes its receiver left behind.
private struct Mutation: CustomStringConvertible {
	/// What the last call gave back.
	var returned: Reply
	/// Whether it gave back the receiver itself.
	var returnedReceiver: Bool
	/// The gist of the receiver after the calls, `nil` when it has none.
	var gist: String?

	var description: String {
		"returned \(returned), receiver \(gist.map { $0.debugDescription } ?? "without a gist")"
	}
}

private func mutate(_ mode: HeapMode, _ receiver: Operand, _ calls: [(String, [Operand])]) throws -> Mutation {
	let sink = OutputSink()
	var runtime = try makeBuiltinsRuntime(mode, sink: sink)
	let target = receiver.realize(&runtime)
	var last = Reply(value: .absent, text: nil, fault: nil, isNil: false)
	for (name, operands) in calls {
		var arguments: [Value] = []
		for operand in operands {
			arguments.append(operand.realize(&runtime))
		}
		last = callMethodNamed(&runtime, name, on: target, arguments)
	}
	let gist = callMethodNamed(&runtime, "gist", on: target)
	return Mutation(returned: last, returnedReceiver: last.fault == nil && last.value == runtime.heap.decont(target), gist: gist.text)
}

struct ArrayGrowthCase: Sendable, CustomTestStringConvertible {
	let receiver: Operand
	let method: String
	let arguments: [Operand]
	let gist: String

	init(_ receiver: Operand, _ method: String, _ arguments: [Operand], gist: String) {
		self.receiver = receiver
		self.method = method
		self.arguments = arguments
		self.gist = gist
	}

	var testDescription: String {
		"\(receiver.testDescription).\(method)(\(arguments.map(\.testDescription).joined(separator: ", "))) -> \(gist)"
	}
}

let arrayGrowthCases: [ArrayGrowthCase] = [
	ArrayGrowthCase(.array([]), "push", [.int(1)], gist: "[1]"),
	ArrayGrowthCase(.array([]), "push", [.int(1), .int(2)], gist: "[1 2]"),
	ArrayGrowthCase(.array([.int(1)]), "push", [], gist: "[1]"),
	// A list or an array is one element of the array it is pushed to.
	ArrayGrowthCase(.array([.int(1)]), "push", [.list([.int(2), .int(3)])], gist: "[1 (2 3)]"),
	ArrayGrowthCase(.array([.int(1)]), "push", [.array([.int(2), .int(3)])], gist: "[1 [2 3]]"),
	// `append` takes the elements of what it is given.
	ArrayGrowthCase(.array([.int(1)]), "append", [.list([.int(2), .int(3)])], gist: "[1 2 3]"),
	ArrayGrowthCase(.array([.int(1)]), "append", [.array([.int(2), .int(3)])], gist: "[1 2 3]"),
	ArrayGrowthCase(.array([.int(1)]), "append", [.int(2), .int(3)], gist: "[1 2 3]"),
	ArrayGrowthCase(.array([.int(1)]), "append", [], gist: "[1]"),
	// `unshift` puts the elements in front, in the order they were given.
	ArrayGrowthCase(.array([.int(3)]), "unshift", [.int(1), .int(2)], gist: "[1 2 3]"),
	ArrayGrowthCase(.array([.int(3)]), "unshift", [.list([.int(1), .int(2)])], gist: "[(1 2) 3]"),
	ArrayGrowthCase(.array([.int(3)]), "unshift", [], gist: "[3]"),
	ArrayGrowthCase(.array([]), "unshift", [.int(1)], gist: "[1]"),
	ArrayGrowthCase(.array([.int(3)]), "prepend", [.list([.int(1), .int(2)])], gist: "[1 2 3]"),
	ArrayGrowthCase(.array([.int(3)]), "prepend", [.int(1), .int(2)], gist: "[1 2 3]"),
	ArrayGrowthCase(.array([.int(3)]), "prepend", [], gist: "[3]"),
	// Nil is stored as an element that is not defined.
	ArrayGrowthCase(.array([]), "push", [.nilValue], gist: "[(Any)]"),
]

struct ArrayMutationTests {
	@Test("an array after push, append, unshift and prepend holds what the language says", arguments: HeapMode.allCases, arrayGrowthCases)
	func growth(_ mode: HeapMode, _ growthCase: ArrayGrowthCase) throws {
		let result = try mutate(mode, growthCase.receiver, [(growthCase.method, growthCase.arguments)])
		#expect(result.gist == growthCase.gist, "\(growthCase.testDescription); \(result)")
	}

	@Test("push and unshift give back the array they changed, and so do append and prepend", arguments: HeapMode.allCases, ["push", "unshift", "append", "prepend"])
	func givesBackTheArray(_ mode: HeapMode, _ method: String) throws {
		let result = try mutate(mode, .array([.int(1)]), [(method, [.int(2)])])
		#expect(result.returnedReceiver, "\(method): \(result)")
	}

	@Test("pop takes the last element and shift the first, and both give it back", arguments: HeapMode.allCases)
	func removes(_ mode: HeapMode) throws {
		let popped = try mutate(mode, .array([.int(1), .int(2), .int(3)]), [("pop", [])])
		#expect(popped.returned.matches(.int(3)), "\(popped)")
		#expect(popped.gist == "[1 2]", "\(popped)")
		let shifted = try mutate(mode, .array([.int(1), .int(2), .int(3)]), [("shift", [])])
		#expect(shifted.returned.matches(.int(1)), "\(shifted)")
		#expect(shifted.gist == "[2 3]", "\(shifted)")
		let both = try mutate(mode, .array([.int(1), .int(2)]), [("pop", []), ("shift", [])])
		#expect(both.returned.matches(.int(1)), "\(both)")
		#expect(both.gist == "[]", "\(both)")
	}

	@Test("a text taken from an array is the text, not a container that holds it", arguments: HeapMode.allCases)
	func removedTextHasNoContainer(_ mode: HeapMode) throws {
		let popped = try mutate(mode, .array([.text("a"), .text("b")]), [("pop", [])])
		#expect(popped.returned.text == "b", "\(popped)")
	}

	@Test("pop and shift of an empty array give a Failure of X::Cannot::Empty with the message of the language", arguments: HeapMode.allCases)
	func empty(_ mode: HeapMode) throws {
		let popped = try mutate(mode, .array([]), [("pop", [])])
		#expect(popped.returned.matches(.failureMessage("X::Cannot::Empty", "Cannot pop from an empty Array")), "\(popped)")
		let shifted = try mutate(mode, .array([]), [("shift", [])])
		#expect(shifted.returned.matches(.failureMessage("X::Cannot::Empty", "Cannot shift from an empty Array")), "\(shifted)")
		let twice = try mutate(mode, .array([.int(1)]), [("pop", []), ("pop", [])])
		#expect(twice.returned.matches(.failureMessage("X::Cannot::Empty", "Cannot pop from an empty Array")), "\(twice)")
	}

	@Test("a list cannot be changed, and the error names the method", arguments: HeapMode.allCases, ["push", "pop", "shift", "unshift", "append", "prepend"])
	func immutableList(_ mode: HeapMode, _ method: String) throws {
		let arguments: [Operand] = method == "pop" || method == "shift" ? [] : [.int(3)]
		let result = try mutate(mode, .list([.int(1), .int(2)]), [(method, arguments)])
		let expected = "Cannot call '\(method)' on an immutable 'List'"
		#expect(result.returned.matches(.exceptionMessage("X::Immutable", expected)), "\(method): \(result)")
		#expect(result.gist == "(1 2)", "\(method): \(result)")
	}

	@Test("the routines of the same names work as the methods do", arguments: HeapMode.allCases)
	func routines(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let array = Operand.array([.int(3)]).realize(&runtime)
		_ = try callRoutine(&runtime, "unshift", values: [array, .int(1), .int(2)])
		_ = try callRoutine(&runtime, "push", values: [array, .int(4)])
		#expect(callMethodNamed(&runtime, "gist", on: array).text == "[1 2 3 4]")
		let popped = try callRoutine(&runtime, "pop", values: [array])
		#expect(popped.matches(.int(4)), "\(popped)")
		let shifted = try callRoutine(&runtime, "shift", values: [array])
		#expect(shifted.matches(.int(1)), "\(shifted)")
		#expect(callMethodNamed(&runtime, "gist", on: array).text == "[2 3]")
		let empty = Operand.array([]).realize(&runtime)
		let failure = try callRoutine(&runtime, "pop", values: [empty])
		#expect(failure.matches(.failureMessage("X::Cannot::Empty", "Cannot pop from an empty Array")), "\(failure)")
	}

	@Test("a scalar that holds nothing becomes an array when it is pushed to as a routine", arguments: HeapMode.allCases)
	func containerWithoutContent(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let nothing = typeObjectValue(&runtime, .any)
		let container = try makeContainer(&runtime, holding: nothing)
		_ = try callRoutine(&runtime, "push", values: [container, .int(1), .int(2)])
		let content = runtime.heap.decont(container)
		#expect(callMethodNamed(&runtime, "elems", on: content).matches(.int(2)))
		#expect(callMethodNamed(&runtime, "gist", on: content).text == "[1 2]")
	}

	@Test("the value pushed is a copy: changing the variable afterwards leaves the element", arguments: HeapMode.allCases)
	func pushedValueIsACopy(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let array = Operand.array([]).realize(&runtime)
		let variable = try makeContainer(&runtime, holding: .int(1))
		_ = callMethodNamed(&runtime, "push", on: array, [variable])
		try runtime.assign(.int(2), to: variable)
		#expect(callMethodNamed(&runtime, "gist", on: array).text == "[1]")
	}

	@Test("a long run of pushes, shifts and pops keeps every element", arguments: HeapMode.allCases)
	func manyElements(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let array = Operand.array([]).realize(&runtime)
		var index: Int64 = 0
		while index < 200 {
			_ = callMethodNamed(&runtime, "push", on: array, [.int(index)])
			index += 1
		}
		index = 0
		var sum: Int64 = 0
		while index < 100 {
			let shifted = callMethodNamed(&runtime, "shift", on: array)
			let popped = callMethodNamed(&runtime, "pop", on: array)
			sum += shifted.value.intValue + popped.value.intValue
			index += 1
		}
		// The first hundred and the last hundred, taken from both ends.
		#expect(sum == 19900)
		#expect(callMethodNamed(&runtime, "elems", on: array).matches(.int(0)))
	}
}
