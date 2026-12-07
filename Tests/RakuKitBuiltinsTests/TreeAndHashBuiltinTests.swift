// The routine `hash`, `Hash.new` and `Map.new`, the method `tree` and `.perl`
// as another name of `.raku`.
//
// Expected values come from running the language, not from the code under
// test: the programs are in `scripts/vectors/programs/hash-tree.programs`,
// and each row below is one of their calls. These tests run in both heap
// modes because `tree` and the hash routines allocate while they work.

import RakuKitCore
import Testing

/// Calls a method by name and roots what it gives, so that the result can be
/// looked at after more calls.
private func callKeeping(_ runtime: inout Runtime, _ name: String, on receiver: Value, _ arguments: [Value] = []) throws -> Value {
	let symbol = runtime.symbols.intern(name)
	let result = try runtime.callMethod(symbol, on: receiver, arguments)
	if result.holdsReference {
		_ = runtime.heap.addPermanentRoot(result)
	}
	return result
}

/// Calls a built-in routine on operands and roots what it gives.
private func callRoutineKeeping(_ runtime: inout Runtime, _ name: String, _ operands: [Operand]) throws -> Value {
	var values: [Value] = []
	for operand in operands {
		values.append(operand.realize(&runtime))
	}
	let found = runtime.findRoutine(name)
	let id = try #require(found, "routine \(name) is registered")
	let function = runtime.natives.function(id)
	let scope = runtime.heap.openScope()
	defer { runtime.heap.closeScope(scope) }
	let first = runtime.heap.protect(values.first ?? .absent)
	var index = 1
	while index < values.count {
		runtime.heap.protect(values[index])
		index += 1
	}
	let block = Arguments(base: runtime.heap.scopedRootPointer(first), count: values.count)
	let result = try function(&runtime, block)
	if result.holdsReference {
		_ = runtime.heap.addPermanentRoot(result)
	}
	return result
}

struct HashRoutineBuiltinTests {
	/// A call of `hash` with the number of keys it makes and, for one key, what it holds.
	struct HashCase: Sendable, CustomTestStringConvertible {
		let operands: [Operand]
		let keys: Int
		let key: String?
		let value: Int64?

		init(_ operands: [Operand], keys: Int, key: String? = nil, value: Int64? = nil) {
			self.operands = operands
			self.keys = keys
			self.key = key
			self.value = value
		}

		var testDescription: String {
			"hash(" + operands.map(\.testDescription).joined(separator: ", ") + ")"
		}
	}

	static let hashCases: [HashCase] = [
		HashCase([.text("a"), .int(1)], keys: 1, key: "a", value: 1),
		HashCase([.text("a"), .int(1), .text("b"), .int(2)], keys: 2, key: "b", value: 2),
		HashCase([.list([.text("a"), .text("b"), .text("c"), .text("d")])], keys: 2),
		HashCase([.list([.int(1), .int(2)]), .list([.int(3), .int(4)])], keys: 2, key: "3", value: 4),
		HashCase([.list([.int(1), .int(2), .int(3), .int(4)])], keys: 2, key: "1", value: 2),
		HashCase([], keys: 0),
	]

	@Test("hash makes a hash of its arguments taken as a list of pairs", arguments: HeapMode.allCases, HashRoutineBuiltinTests.hashCases)
	func makesAHash(_ mode: HeapMode, _ testCase: HashCase) throws {
		var runtime = try makeBuiltinsRuntime(mode, sink: OutputSink())
		let made = try callRoutineKeeping(&runtime, "hash", testCase.operands)
		let isHash = runtime.heap.isHash(made)
		let name = runtime.typeName(of: made)
		let count = runtime.heap.hashCount(made.ref)
		#expect(isHash, "\(testCase.testDescription)")
		#expect(name == "Hash", "\(testCase.testDescription)")
		#expect(count == testCase.keys, "\(testCase.testDescription)")
		if let key = testCase.key, let value = testCase.value {
			let slot = runtime.hashFind(made.ref, key)
			let content = runtime.heap.decont(slot)
			#expect(content == .int(value), "\(testCase.testDescription)")
		}
	}

	static let faultCases: [RoutineCase] = [
		RoutineCase("hash", [.text("a")], .exception("X::Hash::Store::OddNumber")),
		RoutineCase("hash", [.int(1), .int(2), .int(3)], .exception("X::Hash::Store::OddNumber")),
	]

	@Test("an odd number of elements is an error", arguments: HeapMode.allCases, HashRoutineBuiltinTests.faultCases)
	func oddNumber(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("Map.new and Hash.new take their pairs from the positional arguments", arguments: HeapMode.allCases)
	func newOfMapAndHash(_ mode: HeapMode) throws {
		var runtime = try makeBuiltinsRuntime(mode, sink: OutputSink())
		let mapType = Operand.typeObject("Map").realize(&runtime)
		let hashType = Operand.typeObject("Hash").realize(&runtime)
		let key = Operand.text("k").realize(&runtime)
		let map = try callKeeping(&runtime, "new", on: mapType, [key, .int(5)])
		let empty = try callKeeping(&runtime, "new", on: mapType)
		let hash = try callKeeping(&runtime, "new", on: hashType, [key, .int(6)])
		let mapName = runtime.typeName(of: map)
		let hashName = runtime.typeName(of: hash)
		let mapSlot = runtime.hashFind(map.ref, "k")
		let hashSlot = runtime.hashFind(hash.ref, "k")
		let mapValue = runtime.heap.decont(mapSlot)
		let hashValue = runtime.heap.decont(hashSlot)
		let emptyCount = runtime.heap.hashCount(empty.ref)
		#expect(mapName == "Map")
		#expect(hashName == "Hash")
		#expect(mapValue == .int(5))
		#expect(hashValue == .int(6))
		#expect(emptyCount == 0)
	}
}

struct TreeAndPerlBuiltinTests {
	static let methodCases: [MethodCase] = [
		// A value that is not a list is its own tree.
		MethodCase(.int(42), "tree", .int(42)),
		MethodCase(.text("x"), "tree", .text("x")),
		// A depth that is no number, and arguments that fit no form.
		MethodCase(.list([.int(1), .int(2)]), "tree", [.text("x")], .exception("X::Str::Numeric")),
		MethodCase(.list([.int(1), .int(2)]), "tree", [.int(1), .int(2)], .exception("X::Multi::NoMatch")),
		// `.perl` is `.raku`.
		MethodCase(.int(42), "perl", .text("42")),
		MethodCase(.text("foo"), "perl", .text("\"foo\"")),
		MethodCase(.list([.int(1), .int(2)]), "perl", .text("(1, 2)")),
		MethodCase(.array([.int(1), .int(2)]), "perl", .text("[1, 2]")),
		MethodCase(.nilValue, "perl", .text("Nil")),
	]

	@Test("tree of a value that is not a list, a tree that cannot be made, and perl", arguments: HeapMode.allCases, TreeAndPerlBuiltinTests.methodCases)
	func methods(_ mode: HeapMode, _ methodCase: MethodCase) throws {
		try expectMethod(methodCase, mode)
	}

	/// A list, its tree with these arguments, and how many elements the tree has once flattened.
	struct TreeCase: Sendable, CustomTestStringConvertible {
		let list: Operand
		let arguments: [Operand]
		let flatCount: Int64

		var testDescription: String {
			"\(list.testDescription).tree(" + arguments.map(\.testDescription).joined(separator: ", ") + ")"
		}
	}

	static let treeCases: [TreeCase] = [
		TreeCase(list: .list([.int(1), .int(2), .list([.int(3), .int(4)])]), arguments: [], flatCount: 3),
		TreeCase(list: .list([.int(1), .list([.int(2), .list([.int(3), .int(4)])])]), arguments: [.int(1)], flatCount: 4),
		// What was an array stays one element: the tree makes it an item.
		TreeCase(list: .array([.int(1), .array([.int(2), .int(3)])]), arguments: [], flatCount: 2),
		TreeCase(list: .list([.int(1), .int(2)]), arguments: [.int(0)], flatCount: 2),
		TreeCase(list: .list([.int(1), .int(2)]), arguments: [.text("1")], flatCount: 2),
		TreeCase(list: .list([.int(1), .int(2)]), arguments: [.bool(true)], flatCount: 2),
	]

	@Test("the tree of a list is a Seq of its elements, trees themselves", arguments: HeapMode.allCases, TreeAndPerlBuiltinTests.treeCases)
	func treeOfAList(_ mode: HeapMode, _ testCase: TreeCase) throws {
		var runtime = try makeBuiltinsRuntime(mode, sink: OutputSink())
		let receiver = testCase.list.realize(&runtime)
		var arguments: [Value] = []
		for operand in testCase.arguments {
			arguments.append(operand.realize(&runtime))
		}
		let made = try callKeeping(&runtime, "tree", on: receiver, arguments)
		let flat = try callKeeping(&runtime, "flat", on: made)
		let count = try callKeeping(&runtime, "elems", on: flat)
		#expect(count == .int(testCase.flatCount), "\(testCase.testDescription)")
	}
}
