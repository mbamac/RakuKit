// The methods and routines of positional objects: how many elements, the
// text of a list and its gist, `flat`, and how `say` writes a list.
//
// Expected values come from running the language, not from the code under
// test: the programs are in `scripts/vectors/programs/lists.programs`, and
// each row below is one of their calls.

import RakuKitCore
import Testing

private func method(_ receiver: Operand, _ name: String, _ expected: Expected) -> MethodCase {
	MethodCase(receiver, name, [], expected)
}

let listMethodCases: [MethodCase] = [
	// elems
	method(.list([.int(1), .int(2)]), "elems", .int(2)),
	method(.list([]), "elems", .int(0)),
	method(.array([.int(1), .int(2), .int(3)]), "elems", .int(3)),
	method(.array([]), "elems", .int(0)),
	method(.list([.nilValue]), "elems", .int(1)),
	method(.list([.list([.int(1), .int(2)]), .int(3)]), "elems", .int(2)),
	// A single value is a list of one.
	method(.int(5), "elems", .int(1)),
	method(.text("abc"), "elems", .int(1)),
	method(.typeObject("Int"), "elems", .int(1)),
	// Str joins the elements with a space and flattens what is inside.
	method(.list([.int(1), .int(2), .int(3)]), "Str", .text("1 2 3")),
	method(.array([.int(1), .int(2), .int(3)]), "Str", .text("1 2 3")),
	method(.list([]), "Str", .text("")),
	method(.array([.int(1), .array([.int(2), .int(3)])]), "Str", .text("1 2 3")),
	method(.list([.text("a"), .text("b")]), "Str", .text("a b")),
	// gist: parentheses for a list, brackets for an array, nested as built.
	method(.list([.int(1), .int(2)]), "gist", .text("(1 2)")),
	method(.list([]), "gist", .text("()")),
	method(.array([.int(1), .int(2), .int(3)]), "gist", .text("[1 2 3]")),
	method(.array([]), "gist", .text("[]")),
	method(.array([.int(1), .array([.int(2), .int(3)])]), "gist", .text("[1 [2 3]]")),
	method(.list([.int(1), .list([.int(2), .int(3)])]), "gist", .text("(1 (2 3))")),
	method(.list([.list([])]), "gist", .text("(())")),
	method(.list([.nilValue]), "gist", .text("(Nil)")),
	method(.list([.typeObject("Int"), .typeObject("Str")]), "gist", .text("((Int) (Str))")),
	method(.array([.text("a"), .int(1), .num(2.5), .typeObject("Int")]), "gist", .text("[a 1 2.5 (Int)]")),
]

struct ListMethodTests {
	@Test("elems, Str and gist of lists and arrays", arguments: HeapMode.allCases, listMethodCases)
	func methods(_ mode: HeapMode, _ methodCase: MethodCase) throws {
		try expectMethod(methodCase, mode)
	}

	@Test("a list holds the variables it was made of, and reads their content", arguments: HeapMode.allCases)
	func listOfContainers(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let first = try makeContainer(&runtime, holding: .int(1))
		let second = try makeContainer(&runtime, holding: .int(2))
		let list = runtime.makeList([first, second])
		_ = runtime.heap.addPermanentRoot(list)
		let text = callMethodNamed(&runtime, "Str", on: list)
		let gist = callMethodNamed(&runtime, "gist", on: list)
		#expect(text.matches(.text("1 2")), "got \(text)")
		#expect(gist.matches(.text("(1 2)")), "got \(gist)")
		// The list sees a later assignment to the variable.
		try runtime.assign(.int(9), to: first)
		let after = callMethodNamed(&runtime, "Str", on: list)
		#expect(after.matches(.text("9 2")), "got \(after)")
	}

	@Test("an array does not share its elements with a list it was made from", arguments: HeapMode.allCases)
	func arrayIsACopy(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let source = Operand.array([.int(1), .int(2), .int(3)]).realize(&runtime)
		let target = runtime.makeArray()
		_ = runtime.heap.addPermanentRoot(target)
		try runtime.assign(source, to: target)
		let sourceReply = callMethodNamed(&runtime, "gist", on: source)
		let targetReply = callMethodNamed(&runtime, "gist", on: target)
		#expect(sourceReply.matches(.text("[1 2 3]")), "got \(sourceReply)")
		#expect(targetReply.matches(.text("[1 2 3]")), "got \(targetReply)")
		let sourceElems = callMethodNamed(&runtime, "elems", on: source)
		#expect(sourceElems.matches(.int(3)), "got \(sourceElems)")
	}

	@Test("a large array grows past the size of a small object and keeps its elements", arguments: HeapMode.allCases)
	func largeArray(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let array = runtime.makeArray()
		_ = runtime.heap.addPermanentRoot(array)
		var index: Int64 = 0
		while index < 3000 {
			try runtime.arrayPush(array, .int(index))
			index += 1
		}
		let elems = callMethodNamed(&runtime, "elems", on: array)
		#expect(elems.matches(.int(3000)), "got \(elems)")
		let text = callMethodNamed(&runtime, "Str", on: array)
		let expected = (0..<3000).map(String.init).joined(separator: " ")
		#expect(text.matches(.text(expected)), "the text of the array differs")
	}
}

// MARK: flat

/// Calls `flat` with the operands and gives the gist of what it returns.
private func flatGist(_ operands: [Operand], _ mode: HeapMode) throws -> Reply {
	let sink = OutputSink()
	var runtime = try makeBuiltinsRuntime(mode, sink: sink)
	let reply = try callRoutine(&runtime, "flat", operands)
	if reply.fault != nil {
		return reply
	}
	// The result is not rooted: root it before anything else allocates.
	_ = runtime.heap.addPermanentRoot(reply.value)
	return listGist(&runtime, reply.value)
}

/// Gist of a value taken as a `List`: `flat` gives a `Seq`, whose `gist` lives in the prelude,
/// which the library test environment does not load.
private func listGist(_ runtime: inout Runtime, _ value: Value) -> Reply {
	let list = callMethodNamed(&runtime, "List", on: value)
	if list.fault != nil {
		return list
	}
	// The conversion result is not rooted either.
	_ = runtime.heap.addPermanentRoot(list.value)
	return callMethodNamed(&runtime, "gist", on: list.value)
}

struct FlatCase: Sendable, CustomTestStringConvertible {
	let operands: [Operand]
	let gist: String

	init(_ operands: [Operand], _ gist: String) {
		self.operands = operands
		self.gist = gist
	}

	var testDescription: String {
		"flat(\(operands.map(\.testDescription).joined(separator: ", "))) -> \(gist)"
	}
}

let flatCases: [FlatCase] = [
	// One argument that is a list is taken apart, however deep.
	FlatCase([.list([.int(1), .list([.int(2), .int(3)])])], "(1 2 3)"),
	FlatCase([.list([.int(1), .array([.int(2), .int(3)])])], "(1 2 3)"),
	FlatCase([.list([])], "()"),
	FlatCase([.list([.list([.int(1), .int(2)]), .list([.int(3), .list([.int(4), .int(5)])])])], "(1 2 3 4 5)"),
	// Several arguments: each list among them is taken apart.
	FlatCase([.int(1), .int(2), .int(3)], "(1 2 3)"),
	FlatCase([.array([.int(1), .int(2)]), .int(3)], "(1 2 3)"),
	FlatCase([.list([.int(1), .int(2)]), .list([.int(3), .list([.int(4), .int(5)])])], "(1 2 3 4 5)"),
	FlatCase([.text("a"), .list([.int(2), .text("three")])], "(a 2 three)"),
	// An array in an array is in a container of its own and stays whole.
	FlatCase([.array([.int(1), .array([.int(2), .int(3)])])], "(1 [2 3])"),
	// Nothing at all.
	FlatCase([], "()"),
]

struct FlatTests {
	@Test("flat takes lists apart and leaves arrays inside arrays whole", arguments: HeapMode.allCases, flatCases)
	func flatten(_ mode: HeapMode, _ flatCase: FlatCase) throws {
		let reply = try flatGist(flatCase.operands, mode)
		#expect(reply.matches(.text(flatCase.gist)), "\(flatCase.testDescription); got \(reply)")
	}

	@Test("flat of a variable holding a list takes the list apart, but not when it is one of several arguments", arguments: HeapMode.allCases)
	func variableOfList(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let list = Operand.list([.int(1), .int(2), .int(3)]).realize(&runtime)
		let box = try makeContainer(&runtime, holding: list)
		let alone = try callRoutine(&runtime, "flat", values: [box])
		_ = runtime.heap.addPermanentRoot(alone.value)
		let aloneGist = listGist(&runtime, alone.value)
		#expect(aloneGist.matches(.text("(1 2 3)")), "got \(aloneGist)")
		let together = try callRoutine(&runtime, "flat", values: [box, .int(4)])
		_ = runtime.heap.addPermanentRoot(together.value)
		let togetherGist = listGist(&runtime, together.value)
		#expect(togetherGist.matches(.text("((1 2 3) 4)")), "got \(togetherGist)")
	}
}

// MARK: Printing lists

let printListCases: [PrintCase] = [
	PrintCase("say", [.list([])], "()\n"),
	PrintCase("say", [.list([.int(1), .int(2)])], "(1 2)\n"),
	PrintCase("say", [.array([.int(1), .int(2)])], "[1 2]\n"),
	PrintCase("say", [.array([])], "[]\n"),
	PrintCase("say", [.int(1), .list([.int(2), .int(3)])], "1(2 3)\n"),
	PrintCase("say", [.array([.int(1), .int(2)]), .int(3)], "[1 2]3\n"),
	PrintCase("print", [.list([.int(1), .int(2), .int(3)]), .text("\n")], "1 2 3\n"),
	PrintCase("print", [.array([.int(1), .int(2), .int(3)]), .text("\n")], "1 2 3\n"),
]

struct PrintListTests {
	@Test("say writes the gist of a list, print its string", arguments: HeapMode.allCases, printListCases)
	func printing(_ mode: HeapMode, _ printCase: PrintCase) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let reply = try callRoutine(&runtime, printCase.routine, printCase.operands)
		#expect(reply.matches(.bool(true)), "\(printCase.testDescription); got \(reply)")
		let output = sink.standardOutput
		#expect(output == printCase.output, "\(printCase.testDescription)")
		#expect(sink.standardError.isEmpty)
	}
}
