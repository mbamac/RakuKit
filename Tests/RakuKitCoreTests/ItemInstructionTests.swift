// Tests of the `item` instruction: the content of a register as one thing.
// A value that is not positional comes out as it is, without a container; a
// positional one (`List`, `Array`) comes out in a container that cannot be
// assigned to, so that it stays one thing wherever a list would give its
// elements.
//
// The operand `c` says where the value comes from: 0 for a parameter, which
// takes its argument as an item whatever it was, 1 for the result of a
// routine, which is an item only if it already was one.

import RakuKitCore
import Testing

// (x) -> item x with the given `c`
private func assembleItem(_ runtime: inout Runtime, c: Int) throws -> Value {
	var builder = CodeBuilder(name: "item \(c)", parameterCount: 1)
	let result = builder.newRegister()
	builder.emit(.item, result, builder.parameter(0), immediate: c)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

private let readOnlyMessage = "Cannot assign to a readonly variable or a value"

@Suite("The item instruction")
struct ItemInstructionTests {
	// MARK: Values that are not positional

	@Test(arguments: HeapMode.allCases, [0, 1])
	func aValueThatIsNotPositionalIsItsOwnItem(mode: HeapMode, c: Int) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: c)
		let text = rootedString(&runtime, "text")
		let nilValue = runtime.nilValue
		let typeObject = Value.object(runtime.types.typeObject(of: .int))
		let ofInt = runCode(&runtime, item, [.int(5)])
		let ofNum = runCode(&runtime, item, [.num(1.5)])
		let ofText = runCode(&runtime, item, [text])
		let ofNil = runCode(&runtime, item, [nilValue])
		let ofType = runCode(&runtime, item, [typeObject])
		#expect(ofInt == .value(.int(5)))
		#expect(ofNum == .value(.num(1.5)))
		#expect(ofText == .value(text))
		#expect(ofNil == .value(nilValue))
		#expect(ofType == .value(typeObject))
	}

	@Test(arguments: HeapMode.allCases, [0, 1])
	func aContainerOfAValueThatIsNotPositionalIsTakenOff(mode: HeapMode, c: Int) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: c)
		let container = try makeContainer(&runtime, holding: .int(7))
		let outcome = runCode(&runtime, item, [container])
		#expect(outcome == .value(.int(7)))
	}

	// MARK: Positional values

	@Test(arguments: HeapMode.allCases)
	func aParameterTakesAListInAReadOnlyContainer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: 0)
		let list = makeRootedList(&runtime, [1, 2, 3])
		let array = try makeRootedArray(&runtime, [1, 2])
		let ofList = runCodeKeepingResult(&runtime, item, [list])
		let ofArray = runCodeKeepingResult(&runtime, item, [array])
		let wrappedList = try #require(ofList.returned)
		let wrappedArray = try #require(ofArray.returned)
		let listContent = runtime.heap.decont(wrappedList)
		let arrayContent = runtime.heap.decont(wrappedArray)
		#expect(wrappedList.isContainer)
		#expect(wrappedArray.isContainer)
		#expect(listContent == list)
		#expect(arrayContent == array)
	}

	@Test(arguments: HeapMode.allCases)
	func aParameterTakesAListFromAContainerInAReadOnlyContainerToo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: 0)
		let list = makeRootedList(&runtime, [1, 2, 3])
		let variable = try makeContainer(&runtime, holding: list)
		let outcome = runCodeKeepingResult(&runtime, item, [variable])
		let wrapped = try #require(outcome.returned)
		let content = runtime.heap.decont(wrapped)
		#expect(wrapped.isContainer)
		// Not the variable of the caller: assigning to the parameter must not change it.
		#expect(wrapped != variable)
		#expect(content == list)
	}

	// MARK: Ranges and hashes: anything that can be walked is an item too

	@Test(arguments: HeapMode.allCases)
	func aParameterTakesARangeAndAHashInAReadOnlyContainer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: 0)
		let range = keepValue(&runtime, runtime.makeRange(min: 1, max: 3))
		let hash = keepValue(&runtime, runtime.makeHash())
		let ofRange = runCodeKeepingResult(&runtime, item, [range])
		let ofHash = runCodeKeepingResult(&runtime, item, [hash])
		let wrappedRange = try #require(ofRange.returned)
		let wrappedHash = try #require(ofHash.returned)
		#expect(wrappedRange.isContainer)
		#expect(wrappedHash.isContainer)
		#expect(runtime.heap.decont(wrappedRange) == range)
		#expect(runtime.heap.decont(wrappedHash) == hash)
	}

	@Test(arguments: HeapMode.allCases)
	func aResultThatWasInAContainerKeepsARangeAndAHashAsItems(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: 1)
		let range = keepValue(&runtime, runtime.makeRange(min: 1, max: 3))
		let hash = keepValue(&runtime, runtime.makeHash())
		let rangeVariable = try makeContainer(&runtime, holding: range)
		let hashVariable = try makeContainer(&runtime, holding: hash)
		let ofRange = runCodeKeepingResult(&runtime, item, [rangeVariable])
		let ofHash = runCodeKeepingResult(&runtime, item, [hashVariable])
		let wrappedRange = try #require(ofRange.returned)
		let wrappedHash = try #require(ofHash.returned)
		#expect(wrappedRange.isContainer)
		#expect(wrappedHash.isContainer)
		#expect(wrappedRange != rangeVariable)
		#expect(wrappedHash != hashVariable)
		#expect(runtime.heap.decont(wrappedRange) == range)
		#expect(runtime.heap.decont(wrappedHash) == hash)
	}

	@Test(arguments: HeapMode.allCases)
	func aResultThatWasNotInAContainerStaysBareForARangeAndAHash(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: 1)
		let range = keepValue(&runtime, runtime.makeRange(min: 1, max: 3))
		let hash = keepValue(&runtime, runtime.makeHash())
		let ofRange = runCode(&runtime, item, [range])
		let ofHash = runCode(&runtime, item, [hash])
		#expect(ofRange == .value(range))
		#expect(ofHash == .value(hash))
	}

	@Test(arguments: HeapMode.allCases)
	func theTypeObjectOfARangeIsNotAnItem(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: 0)
		let typeObject = Value.object(runtime.types.typeObject(of: .range))
		let outcome = runCode(&runtime, item, [typeObject])
		#expect(outcome == .value(typeObject))
	}

	@Test(arguments: HeapMode.allCases)
	func aResultThatWasNotInAContainerStaysBare(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: 1)
		let list = makeRootedList(&runtime, [1, 2, 3])
		let array = try makeRootedArray(&runtime, [1, 2])
		let ofList = runCode(&runtime, item, [list])
		let ofArray = runCode(&runtime, item, [array])
		#expect(ofList == .value(list))
		#expect(ofArray == .value(array))
	}

	@Test(arguments: HeapMode.allCases)
	func aResultThatWasInAContainerIsGivenBackAsAnItem(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: 1)
		let list = makeRootedList(&runtime, [1, 2, 3])
		let variable = try makeContainer(&runtime, holding: list)
		let outcome = runCodeKeepingResult(&runtime, item, [variable])
		let wrapped = try #require(outcome.returned)
		let content = runtime.heap.decont(wrapped)
		#expect(wrapped.isContainer)
		#expect(wrapped != variable)
		#expect(content == list)
	}

	@Test(arguments: HeapMode.allCases, [0, 1])
	func anItemIsItsOwnItemAgain(mode: HeapMode, c: Int) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try assembleItem(&runtime, c: 0)
		let again = try assembleItem(&runtime, c: c)
		let list = makeRootedList(&runtime, [1, 2, 3])
		let once = runCodeKeepingResult(&runtime, first, [list])
		let wrapped = try #require(once.returned)
		let twice = runCode(&runtime, again, [wrapped])
		#expect(twice == .value(wrapped))
	}

	// MARK: What can be done with an item

	@Test(arguments: HeapMode.allCases)
	func anItemCannotBeAssignedTo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: 0)
		let list = makeRootedList(&runtime, [1, 2, 3])
		let outcome = runCodeKeepingResult(&runtime, item, [list])
		let wrapped = try #require(outcome.returned)
		let fault = assignFault(&runtime, .int(9), to: wrapped)
		let content = runtime.heap.decont(wrapped)
		#expect(fault?.code == .exception)
		#expect(fault?.typeName == "X::AdHoc")
		#expect(fault?.message == readOnlyMessage)
		#expect(content == list)
	}

	@Test(arguments: HeapMode.allCases)
	func assigningToAnItemFromBytecodeIsTheSameError(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "assign to item", parameterCount: 1)
		let wrapped = builder.newRegister()
		let value = builder.newRegister()
		builder.emit(.item, wrapped, builder.parameter(0), immediate: 0)
		builder.emitLoadInt(value, 9)
		builder.emit(.assign, wrapped, value)
		builder.emit(.ret, wrapped)
		let code = try assembleCode(&runtime, builder)
		let list = makeRootedList(&runtime, [1, 2, 3])
		let outcome = runCode(&runtime, code, [list])
		#expect(outcome.failure?.typeName == "X::AdHoc")
		#expect(outcome.failure?.message == readOnlyMessage)
	}

	@Test(arguments: HeapMode.allCases)
	func anArrayTakesAnItemAsOneElement(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: 0)
		let list = makeRootedList(&runtime, [1, 2, 3])
		let outcome = runCodeKeepingResult(&runtime, item, [list])
		let wrapped = try #require(outcome.returned)
		let array = try makeRootedArray(&runtime, [])
		let fromItem = assignFault(&runtime, wrapped, to: array)
		let itemCount = runtime.heap.listCount(array.ref)
		let element = runtime.listValue(array.ref, 0)
		let elementName = runtime.typeName(of: element)
		let fromBare = assignFault(&runtime, list, to: array)
		let bareCount = runtime.heap.listCount(array.ref)
		#expect(fromItem == nil)
		#expect(itemCount == 1)
		#expect(elementName == "List")
		#expect(element == list)
		// The bare list gives its elements.
		#expect(fromBare == nil)
		#expect(bareCount == 3)
	}

	@Test(arguments: HeapMode.allCases)
	func theCommaKeepsAnItemWhole(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: 0)
		let comma = try assembleRoutineCall(&runtime, "infix:<,>", argumentCount: 2)
		let list = makeRootedList(&runtime, [1, 2])
		let outcome = runCodeKeepingResult(&runtime, item, [list])
		let wrapped = try #require(outcome.returned)
		let together = runCodeKeepingResult(&runtime, comma, [wrapped, .int(3)])
		let result = try #require(together.returned)
		let count = runtime.heap.listCount(result.ref)
		let first = runtime.heap.listSlot(result.ref, 0)
		#expect(count == 2)
		#expect(first == wrapped)
	}

	// MARK: Roots

	@Test(arguments: HeapMode.allCases)
	func theItemSurvivesCollectionsAndKeepsItsList(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let item = try assembleItem(&runtime, c: 0)
		let list = runtime.makeList([.int(1), .int(2), .int(3)])
		let listRoot = keepAlive(&runtime.heap, list.ref)
		let outcome = runCodeKeepingResult(&runtime, item, [list])
		let wrapped = try #require(outcome.returned)
		// Only the container holds the list from here on.
		runtime.heap.removePermanentRoot(listRoot)
		runtime.heap.collect()
		runtime.heap.collect()
		let alive = runtime.heap.isLiveObject(list.ref)
		let content = runtime.heap.decont(wrapped)
		let elements = listElements(&runtime, content)
		#expect(alive)
		#expect(elements == [.int(1), .int(2), .int(3)])
	}

	@Test(arguments: HeapMode.allCases)
	func theRuntimeHasOneRootForTheItemDescriptor(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let descriptor = runtime.core.itemDescriptor
		runtime.heap.collect()
		let alive = runtime.heap.isLiveObject(descriptor)
		#expect(!descriptor.isNull)
		#expect(alive)
	}

	// MARK: The text form

	@Test func itemIsShownWithItsOperands() throws {
		var runtime = try makeVMRuntime(.plain)
		let parameter = try assembleItem(&runtime, c: 0)
		let result = try assembleItem(&runtime, c: 1)
		let first = runtime.disassemble(parameter.ref)
		let second = runtime.disassemble(result.ref)
		#expect(first == ["item r1, r0, 0", "ret r1"])
		#expect(second == ["item r1, r0, 1", "ret r1"])
	}
}

// A list of `Int`s, rooted.
private func makeRootedList(_ runtime: inout Runtime, _ numbers: [Int64]) -> Value {
	let list = runtime.makeList(numbers.map { Value.int($0) })
	keepAlive(&runtime.heap, list.ref)
	return list
}

// An array of `Int`s, rooted.
private func makeRootedArray(_ runtime: inout Runtime, _ numbers: [Int64]) throws -> Value {
	let array = runtime.makeArray()
	keepAlive(&runtime.heap, array.ref)
	for number in numbers {
		try runtime.arrayPush(array, .int(number))
	}
	return array
}
