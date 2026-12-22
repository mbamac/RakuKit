// Tests of the associative objects: `Hash`, `Map` and `Pair`; storing and
// reading keys, the order of the entries, growth of the tables, removal,
// keys that are not strings, the container that stands for a key that does
// not exist yet, nested creation of hashes and arrays, `Nil` that creates
// nothing, assignment to a hash and the pairs it is made of.
//
// Expected values are what the language prescribes: a hash walks its keys
// in the order they were first stored, and every key is the text of the
// value used for it.

import RakuKitCore
import Testing

// MARK: Blocks

// (a, b, …) -> native(a, b, …): calls a native function of the core by its
// number.
private func assembleNative(_ runtime: inout Runtime, _ native: NativeID, name: String, argumentCount: Int) throws -> Value {
	var builder = CodeBuilder(name: name, parameterCount: argumentCount)
	let window = builder.newRegisters(max(argumentCount, 1))
	var index = 0
	while index < argumentCount {
		builder.emit(.move, window.advanced(by: index), builder.parameter(index))
		index += 1
	}
	builder.emitCallNative(native, window, argumentCount: argumentCount)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// (target, key) -> target{key}
private func assembleAtKey(_ runtime: inout Runtime) throws -> Value {
	let native = runtime.intrinsics.atKey
	return try assembleNative(&runtime, native, name: "at key", argumentCount: 2)
}

// (target, index) -> target[index]
private func assembleAtPosition(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "at position", parameterCount: 2)
	let result = builder.newRegister()
	builder.emit(.atPos, result, builder.parameter(0), builder.parameter(1))
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// MARK: Helpers

// A hash that stays alive for the rest of the test.
private func rootedHash(_ runtime: inout Runtime, type: TypeID = .hash, descriptor: ObjRef = .null) -> Value {
	let hash = runtime.makeHash(type: type, descriptor: descriptor)
	keepAlive(&runtime.heap, hash.ref)
	return hash
}

// A hash of `Int` values under keys; rooted.
private func makeIntHash(_ runtime: inout Runtime, _ pairs: [(String, Int64)]) throws -> Value {
	let hash = rootedHash(&runtime)
	for (key, number) in pairs {
		try runtime.hashStore(hash.ref, key: key, .int(number))
	}
	return hash
}

// The keys of a hash in the order of its entries, the gaps of removed keys
// left out.
private func keysInOrder(_ runtime: inout Runtime, _ hash: Value) -> [String] {
	var keys: [String] = []
	var entry = 0
	while entry < runtime.heap.hashEntryCount(hash.ref) {
		let key = runtime.heap.hashEntryKey(hash.ref, entry)
		if !key.isAbsent {
			keys.append(runtime.heap.string(of: key))
		}
		entry += 1
	}
	return keys
}

// The content of the element under a key, `nil` when there is no such key.
private func valueUnder(_ runtime: inout Runtime, _ hash: Value, _ key: String) -> Value? {
	let slot = runtime.hashFind(hash.ref, key)
	return slot.isAbsent ? nil : runtime.heap.decont(slot)
}

// Runs a block and returns what it gave, rooted; the test fails when the run
// ends in a failure. The macro stays out of the call that needs the runtime.
private func obtain(_ runtime: inout Runtime, _ code: Value, _ arguments: [Value]) throws -> Value {
	let outcome = runCodeKeepingResult(&runtime, code, arguments)
	return try #require(outcome.returned)
}

// The element of a hash or an array under a key or an index, as the block
// `at-key` or `atPos` gives it; rooted.
private func fetch(_ runtime: inout Runtime, _ code: Value, _ target: Value, key: String) throws -> Value {
	let text = rootedString(&runtime, key)
	return try obtain(&runtime, code, [target, text])
}

private func fetch(_ runtime: inout Runtime, _ code: Value, _ target: Value, index: Int64) throws -> Value {
	try obtain(&runtime, code, [target, .int(index)])
}

// As `fetch`, for a test that looks at how the run ended.
private func runWithKey(_ runtime: inout Runtime, _ code: Value, _ target: Value, key: String) -> RunOutcome {
	let text = rootedString(&runtime, key)
	return runCode(&runtime, code, [target, text])
}

// Assigns a string to a target.
private func assignText(_ runtime: inout Runtime, _ text: String, to target: Value) -> InternalFault? {
	let value = rootedString(&runtime, text)
	return assignFault(&runtime, value, to: target)
}

// What an element of a list a test makes is.
private enum ListItem {
	case text(String)
	case value(Value)
	case pair(String, Value)
}

// A list of the items; rooted, and so are its elements.
private func makeListOf(_ runtime: inout Runtime, _ items: [ListItem]) -> Value {
	var values: [Value] = []
	for item in items {
		switch item {
		case .text(let text):
			values.append(rootedString(&runtime, text))
		case .value(let value):
			values.append(value)
		case .pair(let key, let value):
			values.append(makeRootedPair(&runtime, key, value))
		}
	}
	for value in values where value.holdsReference {
		_ = runtime.heap.addPermanentRoot(value)
	}
	let list = runtime.makeList(values)
	keepAlive(&runtime.heap, list.ref)
	return list
}

// The failure of `hashStore`, `nil` when it succeeded.
private func storeFault(_ runtime: inout Runtime, _ hash: Value, _ key: String, _ value: Value) -> InternalFault? {
	do throws(Raise) {
		try runtime.hashStore(hash.ref, key: key, value)
		return nil
	} catch {
		return runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
	}
}

// A `Pair` of a key and an `Int`; rooted.
private func makeRootedPair(_ runtime: inout Runtime, _ key: String, _ value: Value) -> Value {
	let keyValue = runtime.heap.makeStr(key)
	keepAlive(&runtime.heap, keyValue.ref)
	let pair = runtime.makePair(key: keyValue, value: value)
	keepAlive(&runtime.heap, pair.ref)
	return pair
}

struct GrowthCase: Sendable, CustomTestStringConvertible {
	let count: Int
	let stressCount: Int

	var testDescription: String { "\(count) keys" }
}

// 8 keys fill the first tables, the 9th makes them grow.
private let growthCases: [GrowthCase] = [
	GrowthCase(count: 1, stressCount: 1),
	GrowthCase(count: 2, stressCount: 2),
	GrowthCase(count: 8, stressCount: 8),
	GrowthCase(count: 9, stressCount: 9),
	GrowthCase(count: 17, stressCount: 17),
	GrowthCase(count: 100, stressCount: 100),
	GrowthCase(count: 1000, stressCount: 250),
	GrowthCase(count: 10_000, stressCount: 300),
]

struct KeyTextCase: Sendable, CustomTestStringConvertible {
	let key: Value
	let expected: String

	var testDescription: String { expected.debugDescription }
}

private let keyTextCases: [KeyTextCase] = [
	KeyTextCase(key: .int(1), expected: "1"),
	KeyTextCase(key: .int(-20), expected: "-20"),
	KeyTextCase(key: .int(0), expected: "0"),
	KeyTextCase(key: .int(Int64.max), expected: "9223372036854775807"),
]

@Suite("Hashes and pairs")
struct HashTests {
	// MARK: Making

	@Test(arguments: HeapMode.allCases)
	func aNewHashIsEmptyAndHasTheTypeOfItsKind(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = rootedHash(&runtime)
		let map = rootedHash(&runtime, type: .map)
		let isHash = runtime.heap.isHash(hash)
		let isMap = runtime.heap.isHash(map)
		let count = runtime.heap.hashCount(hash.ref)
		let entries = runtime.heap.hashEntryCount(hash.ref)
		let hashName = runtime.typeName(of: hash)
		let mapName = runtime.typeName(of: map)
		let hashMRO = runtime.types.mro(of: .hash)
		#expect(isHash)
		#expect(isMap)
		#expect(count == 0)
		#expect(entries == 0)
		#expect(hashName == "Hash")
		#expect(mapName == "Map")
		#expect(hashMRO == [.hash, .map, .cool, .any, .mu])
	}

	@Test func typeObjectsAndOtherValuesAreNoHashes() throws {
		var runtime = try makeVMRuntime(.plain)
		let hashObject = Value.object(runtime.types.typeObject(of: .hash))
		let mapObject = Value.object(runtime.types.typeObject(of: .map))
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		let hash = rootedHash(&runtime)
		let container = try makeContainer(&runtime, holding: hash)
		let ofHashType = runtime.heap.isHash(hashObject)
		let ofMapType = runtime.heap.isHash(mapObject)
		let ofArray = runtime.heap.isHash(array)
		let ofInt = runtime.heap.isHash(.int(1))
		let ofContainer = runtime.heap.isHash(container)
		#expect(!ofHashType)
		#expect(!ofMapType)
		#expect(!ofArray)
		#expect(!ofInt)
		#expect(!ofContainer)
	}

	@Test(arguments: HeapMode.allCases)
	func elemsAndBoolAnswerForAHashAndItsTypeObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let elems = runtime.symbols.intern("elems")
		let bool = runtime.symbols.intern("Bool")
		let numeric = runtime.symbols.intern("Numeric")
		let empty = rootedHash(&runtime)
		let full = try makeIntHash(&runtime, [("a", 1), ("b", 2), ("c", 3)])
		let typeObject = Value.object(runtime.types.typeObject(of: .hash))
		let emptyElems = try runtime.callMethod(elems, on: empty)
		let fullElems = try runtime.callMethod(elems, on: full)
		let fullNumeric = try runtime.callMethod(numeric, on: full)
		let emptyBool = try runtime.callMethod(bool, on: empty)
		let fullBool = try runtime.callMethod(bool, on: full)
		let typeElems = try runtime.callMethod(elems, on: typeObject)
		let typeBool = try runtime.callMethod(bool, on: typeObject)
		#expect(emptyElems == .int(0))
		#expect(fullElems == .int(3))
		#expect(fullNumeric == .int(3))
		#expect(emptyBool == .bool(false))
		#expect(fullBool == .bool(true))
		// A type object is one thing, not an empty hash.
		#expect(typeElems == .int(1))
		#expect(typeBool == .bool(false))
	}

	// MARK: Storing and reading

	@Test(arguments: HeapMode.allCases)
	func storedKeysAreFoundWithTheirValues(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = try makeIntHash(&runtime, [("a", 1), ("b", 2)])
		let slotA = runtime.hashFind(hash.ref, "a")
		let valueA = valueUnder(&runtime, hash, "a")
		let valueB = valueUnder(&runtime, hash, "b")
		let missing = runtime.hashFind(hash.ref, "c")
		let count = runtime.heap.hashCount(hash.ref)
		#expect(slotA.isContainer)
		#expect(valueA == .int(1))
		#expect(valueB == .int(2))
		#expect(missing.isAbsent)
		#expect(count == 2)
	}

	@Test(arguments: HeapMode.allCases)
	func storingUnderAnExistingKeyKeepsTheContainer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = try makeIntHash(&runtime, [("a", 1)])
		let before = runtime.hashFind(hash.ref, "a")
		try runtime.hashStore(hash.ref, key: "a", .int(2))
		let after = runtime.hashFind(hash.ref, "a")
		let count = runtime.heap.hashCount(hash.ref)
		let value = runtime.heap.decont(after)
		let keys = keysInOrder(&runtime, hash)
		#expect(before == after)
		#expect(value == .int(2))
		#expect(count == 1)
		#expect(keys == ["a"])
	}

	@Test(arguments: HeapMode.allCases)
	func bindingPutsAContainerUnderTheKeyAndReplacesTheOldOne(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = try makeIntHash(&runtime, [("a", 1)])
		let first = try makeContainer(&runtime, holding: .int(10))
		let second = try makeContainer(&runtime, holding: .int(20))
		runtime.hashBind(hash.ref, key: "a", first)
		let afterFirst = runtime.hashFind(hash.ref, "a")
		runtime.hashBind(hash.ref, key: "a", second)
		let afterSecond = runtime.hashFind(hash.ref, "a")
		runtime.hashBind(hash.ref, key: "b", first)
		let shared = runtime.hashFind(hash.ref, "b")
		let count = runtime.heap.hashCount(hash.ref)
		// A container bound twice is one element under two keys.
		try runtime.assign(.int(11), to: first)
		let viaB = valueUnder(&runtime, hash, "b")
		#expect(afterFirst == first)
		#expect(afterSecond == second)
		#expect(shared == first)
		#expect(count == 2)
		#expect(viaB == .int(11))
	}

	@Test(arguments: HeapMode.allCases)
	func theValuesOfAHashSurviveCollections(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = rootedHash(&runtime)
		for index in 0..<50 {
			let text = runtime.heap.makeStr("value \(index)")
			try runtime.hashStore(hash.ref, key: "key \(index)", text)
		}
		runtime.heap.collect()
		runtime.heap.collect()
		var wrong = 0
		for index in 0..<50 {
			let content = valueUnder(&runtime, hash, "key \(index)")
			if let content, runtime.heap.isStr(content), runtime.heap.string(of: content) == "value \(index)" {
				continue
			}
			wrong += 1
		}
		let count = runtime.heap.hashCount(hash.ref)
		#expect(count == 50)
		#expect(wrong == 0)
	}

	// MARK: Order and growth

	@Test(arguments: HeapMode.allCases, growthCases)
	func everyKeyIsFoundAndTheEntriesKeepTheOrderOfStoring(mode: HeapMode, testCase: GrowthCase) throws {
		var runtime = try makeVMRuntime(mode)
		let total = mode.isStress ? testCase.stressCount : testCase.count
		let hash = rootedHash(&runtime)
		var expectedKeys: [String] = []
		for index in 0..<total {
			let key = "key \(index)"
			expectedKeys.append(key)
			try runtime.hashStore(hash.ref, key: key, .int(Int64(index)))
		}
		let count = runtime.heap.hashCount(hash.ref)
		let entries = runtime.heap.hashEntryCount(hash.ref)
		let keys = keysInOrder(&runtime, hash)
		var wrong = 0
		for index in 0..<total where valueUnder(&runtime, hash, "key \(index)") != .int(Int64(index)) {
			wrong += 1
		}
		let missing = runtime.hashFind(hash.ref, "key \(total)")
		#expect(count == total)
		#expect(entries == total)
		#expect(keys == expectedKeys)
		#expect(wrong == 0)
		#expect(missing.isAbsent)
	}

	@Test(arguments: HeapMode.allCases)
	func keysThatDifferOnlyInTheEndAreTold(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = rootedHash(&runtime)
		let stems = ["a", "aa", "aaa", "ab", "b", "", " ", "A", "é", "日本", "a\u{0}"]
		for (index, key) in stems.enumerated() {
			try runtime.hashStore(hash.ref, key: key, .int(Int64(index)))
		}
		var wrong: [String] = []
		for (index, key) in stems.enumerated() where valueUnder(&runtime, hash, key) != .int(Int64(index)) {
			wrong.append(key)
		}
		let count = runtime.heap.hashCount(hash.ref)
		#expect(wrong.isEmpty)
		#expect(count == stems.count)
	}

	// MARK: Removing

	@Test(arguments: HeapMode.allCases)
	func removedKeysAreGoneAndTheOthersAreStillFound(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = rootedHash(&runtime)
		let total = 40
		for index in 0..<total {
			try runtime.hashStore(hash.ref, key: "k\(index)", .int(Int64(index)))
		}
		var removedSlots: [Value] = []
		for index in stride(from: 1, to: total, by: 2) {
			removedSlots.append(runtime.hashDelete(hash.ref, "k\(index)"))
		}
		let count = runtime.heap.hashCount(hash.ref)
		let keys = keysInOrder(&runtime, hash)
		var wrong = 0
		for index in 0..<total {
			let found = valueUnder(&runtime, hash, "k\(index)")
			if index % 2 == 1 {
				wrong += found == nil ? 0 : 1
			} else {
				wrong += found == .int(Int64(index)) ? 0 : 1
			}
		}
		let allContainers = removedSlots.allSatisfy { $0.isContainer }
		let again = runtime.hashDelete(hash.ref, "k1")
		let never = runtime.hashDelete(hash.ref, "never stored")
		#expect(count == total / 2)
		#expect(keys == stride(from: 0, to: total, by: 2).map { "k\($0)" })
		#expect(wrong == 0)
		#expect(allContainers)
		#expect(again.isAbsent)
		#expect(never.isAbsent)
	}

	@Test(arguments: HeapMode.allCases)
	func aKeyStoredAgainAfterRemovalComesLast(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = try makeIntHash(&runtime, [("a", 1), ("b", 2), ("c", 3)])
		_ = runtime.hashDelete(hash.ref, "a")
		try runtime.hashStore(hash.ref, key: "a", .int(4))
		let keys = keysInOrder(&runtime, hash)
		let value = valueUnder(&runtime, hash, "a")
		let count = runtime.heap.hashCount(hash.ref)
		#expect(keys == ["b", "c", "a"])
		#expect(value == .int(4))
		#expect(count == 3)
	}

	@Test(arguments: HeapMode.allCases)
	func storingAndRemovingInALoopDoesNotGrowTheTables(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = rootedHash(&runtime)
		let rounds = mode.isStress ? 120 : 2000
		for round in 0..<rounds {
			let key = "x\(round % 3)"
			try runtime.hashStore(hash.ref, key: key, .int(Int64(round)))
			if round % 3 == 2 {
				_ = runtime.hashDelete(hash.ref, key)
			}
		}
		let entries = runtime.heap.hashEntryCount(hash.ref)
		let count = runtime.heap.hashCount(hash.ref)
		// Growing the tables drops the gaps of removed keys, so the number of
		// entries follows the number of keys, not the number of operations.
		#expect(entries <= 16)
		#expect(count <= 3)
	}

	// MARK: Keys that are not strings

	@Test(arguments: HeapMode.allCases, keyTextCases)
	func aKeyIsTheTextOfTheValueUsedForIt(mode: HeapMode, testCase: KeyTextCase) throws {
		var runtime = try makeVMRuntime(mode)
		let text = try runtime.hashKey(testCase.key)
		#expect(text == testCase.expected)
	}

	@Test(arguments: HeapMode.allCases)
	func aStringKeyAndAContainerKeyAreTheirOwnText(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let text = rootedString(&runtime, "plain")
		let container = try makeContainer(&runtime, holding: .int(7))
		let ofString = try runtime.hashKey(text)
		let ofContainer = try runtime.hashKey(container)
		#expect(ofString == "plain")
		#expect(ofContainer == "7")
	}

	@Test(arguments: HeapMode.allCases)
	func anIntKeyAndItsTextAreOneElement(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let hash = try makeIntHash(&runtime, [("1", 100)])
		let first = try obtain(&runtime, atKey, [hash, .int(1)])
		let second = try fetch(&runtime, atKey, hash, key: "1")
		let direct = runtime.hashFind(hash.ref, "1")
		let count = runtime.heap.hashCount(hash.ref)
		#expect(first == direct)
		#expect(second == direct)
		#expect(count == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func storingUnderAnIntKeyGivesAStringKey(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let hash = rootedHash(&runtime)
		let element = try obtain(&runtime, atKey, [hash, .int(5)])
		let fault = assignFault(&runtime, .int(1), to: element)
		let keys = keysInOrder(&runtime, hash)
		let key = runtime.heap.hashEntryKey(hash.ref, 0)
		let isString = runtime.heap.isStr(key)
		#expect(fault == nil)
		#expect(keys == ["5"])
		#expect(isString)
	}

	// MARK: Elements that do not exist yet

	@Test(arguments: HeapMode.allCases)
	func readingAKeyThatIsNotThereLeavesTheHashAlone(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let hash = try makeIntHash(&runtime, [("a", 1)])
		let element = try fetch(&runtime, atKey, hash, key: "nothing")
		let content = runtime.heap.decont(element)
		let anyObject = Value.object(runtime.core.anyObject)
		let count = runtime.heap.hashCount(hash.ref)
		let found = runtime.hashFind(hash.ref, "nothing")
		#expect(element.isContainer)
		#expect(content == anyObject)
		#expect(count == 1)
		#expect(found.isAbsent)
	}

	@Test(arguments: HeapMode.allCases)
	func assigningToTheContainerOfAMissingKeyCreatesTheElement(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let hash = try makeIntHash(&runtime, [("a", 1)])
		let element = try fetch(&runtime, atKey, hash, key: "b")
		let fault = assignFault(&runtime, .int(2), to: element)
		let found = runtime.hashFind(hash.ref, "b")
		let keys = keysInOrder(&runtime, hash)
		let count = runtime.heap.hashCount(hash.ref)
		#expect(fault == nil)
		#expect(found == element)
		#expect(keys == ["a", "b"])
		#expect(count == 2)
	}

	@Test(arguments: HeapMode.allCases)
	func twoContainersForOneMissingKeyLeaveTheOneAssignedLast(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let hash = rootedHash(&runtime)
		let key = rootedString(&runtime, "k")
		let first = try obtain(&runtime, atKey, [hash, key])
		let second = try obtain(&runtime, atKey, [hash, key])
		let firstFault = assignFault(&runtime, .int(1), to: first)
		let secondFault = assignFault(&runtime, .int(2), to: second)
		let found = runtime.hashFind(hash.ref, "k")
		let value = valueUnder(&runtime, hash, "k")
		let count = runtime.heap.hashCount(hash.ref)
		#expect(first != second)
		#expect(firstFault == nil)
		#expect(secondFault == nil)
		#expect(found == second)
		#expect(value == .int(2))
		#expect(count == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func theContainerOfAMissingKeyKeepsItsHashAlive(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let hash = runtime.makeHash()
		let root = keepAlive(&runtime.heap, hash.ref)
		let element = try fetch(&runtime, atKey, hash, key: "k")
		// Nothing but the container holds the hash from here on.
		runtime.heap.removePermanentRoot(root)
		runtime.heap.collect()
		let alive = runtime.heap.isLiveObject(hash.ref)
		let fault = assignFault(&runtime, .int(7), to: element)
		let count = runtime.heap.hashCount(hash.ref)
		let value = valueUnder(&runtime, hash, "k")
		#expect(alive)
		#expect(fault == nil)
		#expect(count == 1)
		#expect(value == .int(7))
	}

	@Test(arguments: HeapMode.allCases)
	func aSliceHasTheContainersOfPresentKeysAndOfMissingOnes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let hash = try makeIntHash(&runtime, [("a", 1), ("c", 3)])
		let keys = makeListOf(&runtime, [.text("a"), .text("b"), .text("c")])
		let result = try obtain(&runtime, atKey, [hash, keys])
		let isList = runtime.heap.isList(result)
		let count = runtime.heap.listCount(result.ref)
		let first = runtime.heap.decont(runtime.heap.listSlot(result.ref, 0))
		let second = runtime.heap.decont(runtime.heap.listSlot(result.ref, 1))
		let third = runtime.heap.decont(runtime.heap.listSlot(result.ref, 2))
		let anyObject = Value.object(runtime.core.anyObject)
		let hashCount = runtime.heap.hashCount(hash.ref)
		#expect(isList)
		#expect(count == 3)
		#expect(first == .int(1))
		#expect(second == anyObject)
		#expect(third == .int(3))
		#expect(hashCount == 2)
	}

	// MARK: Nested creation

	@Test(arguments: HeapMode.allCases)
	func assigningThroughTwoKeysMakesAHashInsideTheHash(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let hash = rootedHash(&runtime)
		let outer = try fetch(&runtime, atKey, hash, key: "a")
		let inner = try fetch(&runtime, atKey, outer, key: "b")
		let fault = assignFault(&runtime, .int(1), to: inner)
		let made = runtime.heap.decont(runtime.hashFind(hash.ref, "a"))
		let madeIsHash = runtime.heap.isHash(made)
		let madeName = runtime.typeName(of: made)
		let nested = madeIsHash ? valueUnder(&runtime, made, "b") : nil
		let outerCount = runtime.heap.hashCount(hash.ref)
		#expect(fault == nil)
		#expect(madeIsHash)
		#expect(madeName == "Hash")
		#expect(nested == .int(1))
		#expect(outerCount == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func assigningThroughAKeyThenAnIndexMakesAnArrayInsideTheHash(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let atPosition = try assembleAtPosition(&runtime)
		let hash = rootedHash(&runtime)
		let outer = try fetch(&runtime, atKey, hash, key: "a")
		let inner = try fetch(&runtime, atPosition, outer, index: 2)
		let fault = assignFault(&runtime, .int(1), to: inner)
		let made = runtime.heap.decont(runtime.hashFind(hash.ref, "a"))
		let isArray = runtime.heap.isArray(made)
		let count = runtime.heap.listCount(made.ref)
		let elements = listElements(&runtime, made)
		let anyObject = Value.object(runtime.core.anyObject)
		#expect(fault == nil)
		#expect(isArray)
		#expect(count == 3)
		#expect(elements == [anyObject, anyObject, .int(1)])
	}

	@Test(arguments: HeapMode.allCases)
	func aVariableWithNothingInItBecomesAHashOnTheFirstKeyAssigned(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let variable = try makeContainer(&runtime)
		let before = runtime.heap.decont(variable)
		let anyObject = Value.object(runtime.core.anyObject)
		let element = try fetch(&runtime, atKey, variable, key: "a")
		let untouched = runtime.heap.decont(variable)
		let fault = assignFault(&runtime, .int(1), to: element)
		let content = runtime.heap.decont(variable)
		let isHash = runtime.heap.isHash(content)
		let value = isHash ? valueUnder(&runtime, content, "a") : nil
		#expect(before == anyObject)
		#expect(untouched == anyObject)
		#expect(fault == nil)
		#expect(isHash)
		#expect(value == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func aVariableWithNothingInItBecomesAnArrayOnTheFirstIndexAssigned(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPosition = try assembleAtPosition(&runtime)
		let variable = try makeContainer(&runtime)
		let element = try fetch(&runtime, atPosition, variable, index: 3)
		let fault = assignFault(&runtime, .int(1), to: element)
		let content = runtime.heap.decont(variable)
		let isArray = runtime.heap.isArray(content)
		let count = isArray ? runtime.heap.listCount(content.ref) : -1
		let last = isArray ? runtime.listValue(content.ref, 3) : .absent
		#expect(fault == nil)
		#expect(isArray)
		#expect(count == 4)
		#expect(last == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func theElementsOfAHashAreCreatedInTheOrderOfTheAssignments(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let variable = try makeContainer(&runtime)
		for (index, key) in ["z", "a", "m"].enumerated() {
			let element = try fetch(&runtime, atKey, variable, key: key)
			let fault = assignFault(&runtime, .int(Int64(index)), to: element)
			#expect(fault == nil)
		}
		let content = runtime.heap.decont(variable)
		let keys = keysInOrder(&runtime, content)
		#expect(keys == ["z", "a", "m"])
	}

	@Test(arguments: HeapMode.allCases)
	func aVariableThatMustHoldAnIntCannotBecomeAHashOrAnArray(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let atPosition = try assembleAtPosition(&runtime)
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		let descriptor = runtime.makeDescriptor(constraint: .int, defaultValue: intObject, name: "$n")
		keepAlive(&runtime.heap, descriptor)
		let variable = runtime.makeScalar(descriptor: descriptor)
		_ = runtime.heap.addPermanentRoot(variable)
		let byKey = try fetch(&runtime, atKey, variable, key: "a")
		let byIndex = try fetch(&runtime, atPosition, variable, index: 1)
		let keyFault = assignFault(&runtime, .int(1), to: byKey)
		let indexFault = assignFault(&runtime, .int(1), to: byIndex)
		let content = runtime.heap.decont(variable)
		#expect(keyFault?.code == .typeCheckFailed)
		#expect(indexFault?.code == .typeCheckFailed)
		#expect(content == intObject)
	}

	// MARK: Nil creates nothing

	@Test(arguments: HeapMode.allCases)
	func theElementsOfNilAreNil(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let atPosition = try assembleAtPosition(&runtime)
		let nilValue = runtime.nilValue
		let byKey = runWithKey(&runtime, atKey, nilValue, key: "a")
		let byIndex = runCode(&runtime, atPosition, [nilValue, .int(0)])
		#expect(byKey == .value(nilValue))
		#expect(byIndex == .value(nilValue))
	}

	@Test(arguments: HeapMode.allCases)
	func aVariableHoldingNilDoesNotBecomeAHash(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let atPosition = try assembleAtPosition(&runtime)
		let nilValue = runtime.nilValue
		let variable = try makeContainer(&runtime)
		// Assigning `Nil` would restore the default; this is what a failed
		// match leaves in `$/`.
		runtime.heap.setField(variable.ref, ScalarLayout.value, nilValue)
		let byKey = runWithKey(&runtime, atKey, variable, key: "a")
		let byIndex = runCode(&runtime, atPosition, [variable, .int(0)])
		let content = runtime.heap.decont(variable)
		#expect(byKey == .value(nilValue))
		#expect(byIndex == .value(nilValue))
		#expect(content == nilValue)
	}

	@Test(arguments: HeapMode.allCases)
	func aValueThatCannotBeIndexedByKeyGivesAFailure(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let outcome = runWithKey(&runtime, atKey, .int(5), key: "a")
		// Reading gives a `Failure` and throws nothing; assigning to such an element still throws.
		#expect(outcome.failure == nil)
		let returned = try #require(outcome.returned)
		let isFailure = runtime.isFailure(returned)
		#expect(isFailure)
	}

	// MARK: Typed hashes

	@Test(arguments: HeapMode.allCases)
	func aHashWithAConstraintRefusesAValueOfAnotherType(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		let descriptor = runtime.makeDescriptor(constraint: .int, defaultValue: intObject, name: "%h")
		keepAlive(&runtime.heap, descriptor)
		let hash = rootedHash(&runtime, descriptor: descriptor)
		let accepted = storeFault(&runtime, hash, "a", .int(1))
		let text = rootedString(&runtime, "text")
		let refused = storeFault(&runtime, hash, "b", text)
		let count = runtime.heap.hashCount(hash.ref)
		let found = runtime.hashFind(hash.ref, "b")
		let value = valueUnder(&runtime, hash, "a")
		#expect(accepted == nil)
		#expect(refused?.code == .typeCheckFailed)
		#expect(count == 1)
		#expect(found.isAbsent)
		#expect(value == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func theContainerOfAMissingKeyOfATypedHashRefusesAValueOfAnotherType(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atKey = try assembleAtKey(&runtime)
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		let descriptor = runtime.makeDescriptor(constraint: .int, defaultValue: intObject, name: "%h")
		keepAlive(&runtime.heap, descriptor)
		let hash = rootedHash(&runtime, descriptor: descriptor)
		let element = try fetch(&runtime, atKey, hash, key: "a")
		let readsAs = runtime.heap.decont(element)
		let refused = assignText(&runtime, "text", to: element)
		let afterRefusal = runtime.heap.hashCount(hash.ref)
		let accepted = assignFault(&runtime, .int(5), to: element)
		let afterAcceptance = runtime.heap.hashCount(hash.ref)
		let value = valueUnder(&runtime, hash, "a")
		#expect(readsAs == intObject)
		#expect(refused?.code == .typeCheckFailed)
		#expect(afterRefusal == 0)
		#expect(accepted == nil)
		#expect(afterAcceptance == 1)
		#expect(value == .int(5))
	}

	// MARK: Assignment to a hash

	@Test(arguments: HeapMode.allCases)
	func aListOfPairsGivesKeysAndValues(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = rootedHash(&runtime)
		let list = makeListOf(&runtime, [.pair("a", .int(1)), .pair("b", .int(2))])
		let fault = assignFault(&runtime, list, to: hash)
		let keys = keysInOrder(&runtime, hash)
		let a = valueUnder(&runtime, hash, "a")
		let b = valueUnder(&runtime, hash, "b")
		#expect(fault == nil)
		#expect(keys == ["a", "b"])
		#expect(a == .int(1))
		#expect(b == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func aFlatListIsKeysFollowedByValues(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = rootedHash(&runtime)
		let list = makeListOf(&runtime, [.text("a"), .value(.int(1)), .text("b"), .value(.int(2))])
		let fault = assignFault(&runtime, list, to: hash)
		let keys = keysInOrder(&runtime, hash)
		let a = valueUnder(&runtime, hash, "a")
		let b = valueUnder(&runtime, hash, "b")
		#expect(fault == nil)
		#expect(keys == ["a", "b"])
		#expect(a == .int(1))
		#expect(b == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func pairsAndFlatKeysCanBeMixed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = rootedHash(&runtime)
		let list = makeListOf(&runtime, [.pair("a", .int(1)), .text("b"), .value(.int(2)), .pair("c", .int(3))])
		let fault = assignFault(&runtime, list, to: hash)
		let keys = keysInOrder(&runtime, hash)
		let b = valueUnder(&runtime, hash, "b")
		#expect(fault == nil)
		#expect(keys == ["a", "b", "c"])
		#expect(b == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func aHashAmongTheElementsGivesAllOfItsPairs(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let other = try makeIntHash(&runtime, [("x", 1), ("y", 2)])
		let hash = rootedHash(&runtime)
		let list = makeListOf(&runtime, [.value(other), .pair("z", .int(3))])
		let fault = assignFault(&runtime, list, to: hash)
		let keys = keysInOrder(&runtime, hash)
		let y = valueUnder(&runtime, hash, "y")
		// The new hash has containers of its own.
		let ownContainer = runtime.hashFind(hash.ref, "x") != runtime.hashFind(other.ref, "x")
		#expect(fault == nil)
		#expect(keys == ["x", "y", "z"])
		#expect(y == .int(2))
		#expect(ownContainer)
	}

	@Test(arguments: HeapMode.allCases)
	func theRightSideIsReadBeforeTheHashIsChanged(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = try makeIntHash(&runtime, [("a", 1)])
		let list = makeListOf(&runtime, [.value(hash), .pair("b", .int(2))])
		let fault = assignFault(&runtime, list, to: hash)
		let keys = keysInOrder(&runtime, hash)
		let a = valueUnder(&runtime, hash, "a")
		let b = valueUnder(&runtime, hash, "b")
		#expect(fault == nil)
		#expect(keys == ["a", "b"])
		#expect(a == .int(1))
		#expect(b == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func assigningAgainReplacesTheKeysAndTheContainers(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = try makeIntHash(&runtime, [("old", 1)])
		let oldSlot = runtime.hashFind(hash.ref, "old")
		let list = makeListOf(&runtime, [.pair("new", .int(2))])
		let fault = assignFault(&runtime, list, to: hash)
		let keys = keysInOrder(&runtime, hash)
		let count = runtime.heap.hashCount(hash.ref)
		let oldValue = runtime.heap.decont(oldSlot)
		#expect(fault == nil)
		#expect(keys == ["new"])
		#expect(count == 1)
		#expect(oldValue == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func aLaterPairForTheSameKeyWins(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = rootedHash(&runtime)
		let list = makeListOf(&runtime, [.pair("a", .int(1)), .pair("b", .int(2)), .pair("a", .int(3))])
		let fault = assignFault(&runtime, list, to: hash)
		let keys = keysInOrder(&runtime, hash)
		let a = valueUnder(&runtime, hash, "a")
		#expect(fault == nil)
		#expect(keys == ["a", "b"])
		#expect(a == .int(3))
	}

	@Test(arguments: HeapMode.allCases)
	func aSingleElementIsAnOddNumberAndTheHashIsLeftAlone(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = try makeIntHash(&runtime, [("z", 9)])
		let list = makeListOf(&runtime, [.text("a")])
		let fault = assignFault(&runtime, list, to: hash)
		let keys = keysInOrder(&runtime, hash)
		let z = valueUnder(&runtime, hash, "z")
		let failure = try #require(fault)
		#expect(failure.typeName == "X::Hash::Store::OddNumber")
		#expect(failure.message.hasPrefix("Odd number of elements found where hash initializer expected:"))
		#expect(failure.message.contains("Only saw: \"a\""))
		#expect(keys == ["z"])
		#expect(z == .int(9))
	}

	@Test(arguments: HeapMode.allCases)
	func aLongerOddListNamesTheLastElement(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = try makeIntHash(&runtime, [("z", 9)])
		let list = makeListOf(&runtime, [.text("a"), .value(.int(1)), .text("b")])
		let fault = assignFault(&runtime, list, to: hash)
		let keys = keysInOrder(&runtime, hash)
		let failure = try #require(fault)
		#expect(failure.typeName == "X::Hash::Store::OddNumber")
		#expect(failure.message.contains("Found 3 (implicit) elements:"))
		#expect(failure.message.contains("Last element seen: \"b\""))
		#expect(keys == ["z"])
	}

	@Test(arguments: HeapMode.allCases)
	func theOddNumberClassIsAnExceptionDefinedByTheCore(mode: HeapMode) throws {
		let runtime = try makeVMRuntime(mode)
		let found = runtime.findType(named: "X::Hash::Store::OddNumber")
		let type = try #require(found)
		let isException = runtime.types.isSubtype(type, of: .exception)
		#expect(isException)
	}

	// MARK: Pairs

	@Test(arguments: HeapMode.allCases)
	func aPairHoldsItsKeyAndItsValue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let pair = makeRootedPair(&runtime, "a", .int(1))
		let isPair = runtime.heap.isPair(pair)
		let key = runtime.heap.pairKey(pair.ref)
		let value = runtime.heap.pairValue(pair.ref)
		let name = runtime.typeName(of: pair)
		let mro = runtime.types.mro(of: .pair)
		let isHash = runtime.heap.isHash(pair)
		let keyText = runtime.heap.string(of: key)
		#expect(isPair)
		#expect(keyText == "a")
		#expect(value == .int(1))
		#expect(name == "Pair")
		#expect(mro == [.pair, .any, .mu])
		#expect(!isHash)
	}

	@Test func typeObjectsAndOtherValuesAreNoPairs() throws {
		var runtime = try makeVMRuntime(.plain)
		let pairObject = Value.object(runtime.types.typeObject(of: .pair))
		let pair = makeRootedPair(&runtime, "a", .int(1))
		let container = try makeContainer(&runtime, holding: pair)
		let ofType = runtime.heap.isPair(pairObject)
		let ofInt = runtime.heap.isPair(.int(1))
		let ofContainer = runtime.heap.isPair(container)
		#expect(!ofType)
		#expect(!ofInt)
		#expect(!ofContainer)
	}

	@Test(arguments: HeapMode.allCases)
	func aPairMadeFromAVariableHoldsTheVariable(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let variable = try makeContainer(&runtime, holding: .int(1))
		let text = rootedString(&runtime, "k")
		let keyContainer = try makeContainer(&runtime, holding: text)
		let pair = runtime.makePair(key: keyContainer, value: variable)
		keepAlive(&runtime.heap, pair.ref)
		let key = runtime.heap.pairKey(pair.ref)
		let value = runtime.heap.pairValue(pair.ref)
		try runtime.assign(.int(2), to: variable)
		let seen = runtime.heap.decont(runtime.heap.pairValue(pair.ref))
		let keyText = runtime.heap.string(of: key)
		// The key is the content of the container it came in.
		#expect(!key.isContainer)
		#expect(keyText == "k")
		#expect(value == variable)
		#expect(seen == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func keyAndValueAreMethodsOfAPair(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let keySymbol = runtime.symbols.intern("key")
		let valueSymbol = runtime.symbols.intern("value")
		let pair = makeRootedPair(&runtime, "a", .int(1))
		let key = try runtime.callMethod(keySymbol, on: pair)
		let value = try runtime.callMethod(valueSymbol, on: pair)
		let text = runtime.heap.string(of: key)
		#expect(text == "a")
		#expect(value == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func aPairSurvivesCollectionsWithItsKey(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let scope = runtime.heap.openScope()
		let keyValue = runtime.heap.keep(runtime.heap.makeStr("durable key"))
		let textValue = runtime.heap.keep(runtime.heap.makeStr("durable value"))
		let pair = runtime.makePair(key: keyValue, value: textValue)
		keepAlive(&runtime.heap, pair.ref)
		runtime.heap.closeScope(scope)
		runtime.heap.collect()
		runtime.heap.collect()
		let key = runtime.heap.pairKey(pair.ref)
		let value = runtime.heap.pairValue(pair.ref)
		let keyText = runtime.heap.string(of: key)
		let valueText = runtime.heap.string(of: value)
		#expect(keyText == "durable key")
		#expect(valueText == "durable value")
	}

	@Test(arguments: HeapMode.allCases)
	func theWalkOfAHashGivesOnePairPerKeyInTheOrderOfTheHash(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = try makeIntHash(&runtime, [("b", 2), ("a", 1), ("c", 3)])
		let pairs = runtime.hashPairs(hash.ref)
		keepAlive(&runtime.heap, pairs.ref)
		let count = runtime.heap.listCount(pairs.ref)
		var keys: [String] = []
		var values: [Value] = []
		for index in 0..<count {
			let pair = runtime.listValue(pairs.ref, index)
			keys.append(runtime.heap.string(of: runtime.heap.pairKey(pair.ref)))
			values.append(runtime.heap.decont(runtime.heap.pairValue(pair.ref)))
		}
		#expect(count == 3)
		#expect(keys == ["b", "a", "c"])
		#expect(values == [.int(2), .int(1), .int(3)])
	}

	@Test(arguments: HeapMode.allCases)
	func theWalkOfAHashLeavesOutRemovedKeys(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = try makeIntHash(&runtime, [("a", 1), ("b", 2), ("c", 3)])
		_ = runtime.hashDelete(hash.ref, "b")
		let pairs = runtime.hashPairs(hash.ref)
		keepAlive(&runtime.heap, pairs.ref)
		let count = runtime.heap.listCount(pairs.ref)
		#expect(count == 2)
	}

	@Test(arguments: HeapMode.allCases)
	func assigningToTheValueOfAPairOfTheWalkChangesTheHash(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = try makeIntHash(&runtime, [("a", 1), ("b", 2)])
		let pairs = runtime.hashPairs(hash.ref)
		keepAlive(&runtime.heap, pairs.ref)
		let second = runtime.listValue(pairs.ref, 1)
		let container = runtime.heap.pairValue(second.ref)
		let fault = assignFault(&runtime, .int(20), to: container)
		let value = valueUnder(&runtime, hash, "b")
		let untouched = valueUnder(&runtime, hash, "a")
		#expect(container.isContainer)
		#expect(fault == nil)
		#expect(value == .int(20))
		#expect(untouched == .int(1))
	}

	// MARK: Growing an array by index

	@Test(arguments: HeapMode.allCases)
	func assigningToIndexesFarBeyondTheEndGrowsTheArrayEachTime(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPosition = try assembleAtPosition(&runtime)
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		var counts: [Int] = []
		for index in [0, 5, 40, 300] {
			let element = try fetch(&runtime, atPosition, array, index: Int64(index))
			let fault = assignFault(&runtime, .int(Int64(index)), to: element)
			#expect(fault == nil)
			counts.append(runtime.heap.listCount(array.ref))
		}
		let anyObject = Value.object(runtime.core.anyObject)
		let hole = runtime.listValue(array.ref, 100)
		let last = runtime.listValue(array.ref, 300)
		let fortieth = runtime.listValue(array.ref, 40)
		#expect(counts == [1, 6, 41, 301])
		#expect(hole == anyObject)
		#expect(fortieth == .int(40))
		#expect(last == .int(300))
	}
}
