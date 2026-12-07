// Tests of the positional objects: `List`, `Array` and `Slip`; making them,
// reading and writing an element, growth, the container that stands for an
// element that does not exist yet, assignment to an array and to a list of
// targets, `Empty`, and what assigning `Nil` does.

import RakuKitCore
import Testing

// MARK: Blocks

// (target, index) -> target[index]
private func assembleAtPos(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "at pos", parameterCount: 2)
	let result = builder.newRegister()
	builder.emit(.atPos, result, builder.parameter(0), builder.parameter(1))
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// (array) -> array, after `array[5] = 9`: the element that does not exist
// yet is read first and the container that comes back is assigned to.
private func assembleAssignBeyondTheEnd(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "assign beyond the end", parameterCount: 1)
	let index = builder.newRegister()
	let element = builder.newRegister()
	let value = builder.newRegister()
	builder.emitLoadInt(index, 5)
	builder.emit(.atPos, element, builder.parameter(0), index)
	builder.emitLoadInt(value, 9)
	builder.emit(.assign, element, value)
	builder.emit(.ret, builder.parameter(0))
	return try assembleCode(&runtime, builder)
}

// () -> a new array whose elements are made with the given constraint.
private func assembleNewArray(_ runtime: inout Runtime, constraint: TypeID) throws -> Value {
	var builder = CodeBuilder(name: "new array", parameterCount: 0)
	let descriptor = builder.constant(descriptorWithConstraint: constraint, defaultType: constraint == .mu ? TypeID.any : constraint, name: "@a")
	let result = builder.newRegister()
	builder.emit(.newArray, result, descriptor)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// An array of `Int`s; rooted.
private func makeIntArray(_ runtime: inout Runtime, _ numbers: [Int64]) throws -> Value {
	let array = runtime.makeArray()
	keepAlive(&runtime.heap, array.ref)
	for number in numbers {
		try runtime.arrayPush(array, .int(number))
	}
	return array
}

// A list of `Int`s; rooted.
private func makeIntList(_ runtime: inout Runtime, _ numbers: [Int64]) -> Value {
	let list = runtime.makeList(numbers.map { Value.int($0) })
	keepAlive(&runtime.heap, list.ref)
	return list
}

// A typed array of `Int`s, rooted, and its descriptor object kept alive.
private func makeTypedArray(_ runtime: inout Runtime, _ numbers: [Int64]) throws -> Value {
	let defaultValue = Value.object(runtime.types.typeObject(of: .int))
	let descriptor = runtime.makeDescriptor(constraint: .int, defaultValue: defaultValue, name: "@a")
	keepAlive(&runtime.heap, descriptor)
	let array = runtime.makeArray(descriptor: descriptor)
	keepAlive(&runtime.heap, array.ref)
	for number in numbers {
		try runtime.arrayPush(array, .int(number))
	}
	return array
}

struct NonIntegerIndexCase: Sendable, CustomTestStringConvertible {
	let index: Double
	let shown: String

	var testDescription: String { shown }
}

private let nonIntegerIndexCases: [NonIntegerIndexCase] = [
	NonIntegerIndexCase(index: Double.infinity, shown: "Inf"),
	NonIntegerIndexCase(index: -Double.infinity, shown: "-Inf"),
	NonIntegerIndexCase(index: Double.nan, shown: "NaN"),
]

@Suite("Positional objects")
struct PositionalObjectTests {
	// MARK: Making

	@Test(arguments: HeapMode.allCases)
	func aListHoldsTheValuesItWasMadeFrom(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let list = makeIntList(&runtime, [1, 2, 3])
		let isList = runtime.heap.isList(list)
		let isArray = runtime.heap.isArray(list)
		let isSlip = runtime.heap.isSlip(list)
		let count = runtime.heap.listCount(list.ref)
		let elements = listElements(&runtime, list)
		let slot = runtime.heap.listSlot(list.ref, 1)
		let name = runtime.typeName(of: list)
		#expect(isList)
		#expect(!isArray)
		#expect(!isSlip)
		#expect(count == 3)
		#expect(elements == [.int(1), .int(2), .int(3)])
		#expect(slot == .int(2))
		#expect(name == "List")
	}

	@Test func kindsOfEmptyObjectsFollowTheirTypes() throws {
		var runtime = try makeVMRuntime(.plain)
		let list = runtime.makeEmptyList()
		keepValue(&runtime, list)
		let array = runtime.makeEmptyList(type: .array)
		keepValue(&runtime, array)
		let slip = runtime.makeEmptyList(type: .slip)
		keepValue(&runtime, slip)
		let derived = try runtime.defineType(name: "MyArray", parents: [.array])
		let custom = runtime.makeEmptyList(type: derived)
		keepValue(&runtime, custom)
		let listKinds = (runtime.heap.isArray(list), runtime.heap.isSlip(list))
		let arrayKinds = (runtime.heap.isArray(array), runtime.heap.isSlip(array))
		let slipKinds = (runtime.heap.isArray(slip), runtime.heap.isSlip(slip))
		let customKinds = (runtime.heap.isArray(custom), runtime.heap.isList(custom))
		var counts: [Int] = []
		for object in [list, array, slip, custom] {
			counts.append(runtime.heap.listCount(object.ref))
		}
		let slotOfEmpty = runtime.heap.listSlot(list.ref, 0)
		#expect(listKinds == (false, false))
		#expect(arrayKinds == (true, false))
		#expect(slipKinds == (false, true))
		#expect(customKinds == (true, true))
		#expect(counts == [0, 0, 0, 0])
		#expect(slotOfEmpty.isAbsent)
	}

	@Test(arguments: HeapMode.allCases)
	func aListGrowsPastItsCapacity(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let list = runtime.makeEmptyList()
		keepAlive(&runtime.heap, list.ref)
		let total = 2000
		for number in 0..<total {
			runtime.listPush(list, .int(Int64(number)))
		}
		let count = runtime.heap.listCount(list.ref)
		var wrong = 0
		for number in 0..<total where runtime.listValue(list.ref, number) != .int(Int64(number)) {
			wrong += 1
		}
		#expect(count == total)
		#expect(wrong == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func anArrayGrowsPastItsCapacityWithAContainerForEveryElement(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		let total = mode.isStress ? 300 : 1100
		for number in 0..<total {
			try runtime.arrayPush(array, .int(Int64(number)))
		}
		let count = runtime.heap.listCount(array.ref)
		var wrong = 0
		var notContainers = 0
		for number in 0..<total {
			if runtime.listValue(array.ref, number) != .int(Int64(number)) {
				wrong += 1
			}
			if !runtime.heap.listSlot(array.ref, Int64(number)).isContainer {
				notContainers += 1
			}
		}
		let isArray = runtime.heap.isArray(array)
		let name = runtime.typeName(of: array)
		#expect(count == total)
		#expect(wrong == 0)
		#expect(notContainers == 0)
		#expect(isArray)
		#expect(name == "Array")
	}

	@Test func typeObjectsAndOtherValuesAreNoPositionalObjects() throws {
		var runtime = try makeVMRuntime(.plain)
		let listObject = Value.object(runtime.types.typeObject(of: .list))
		let arrayObject = Value.object(runtime.types.typeObject(of: .array))
		let scalar = try makeContainer(&runtime, holding: .int(1))
		let array = try makeIntArray(&runtime, [1])
		let ofListType = runtime.heap.isList(listObject)
		let ofArrayType = runtime.heap.isList(arrayObject)
		let ofInt = runtime.heap.isList(.int(1))
		let ofScalar = runtime.heap.isList(scalar)
		let ofArray = runtime.heap.isList(array)
		let slotOfScalar = runtime.heap.listSlot(scalar.ref, 0)
		let slotOfType = runtime.heap.listSlot(listObject.ref, 0)
		#expect(!ofListType)
		#expect(!ofArrayType)
		#expect(!ofInt)
		#expect(!ofScalar)
		#expect(ofArray)
		#expect(slotOfScalar.isAbsent)
		#expect(slotOfType.isAbsent)
	}

	@Test(arguments: HeapMode.allCases)
	func theElementsOfAListMadeOfVariablesAreTheContainers(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try makeContainer(&runtime, holding: .int(1))
		let second = try makeContainer(&runtime, holding: .int(2))
		let list = runtime.makeList([first, second])
		keepValue(&runtime, list)
		let firstSlot = runtime.heap.listSlot(list.ref, 0)
		let secondSlot = runtime.heap.listSlot(list.ref, 1)
		let values = listElements(&runtime, list)
		#expect(firstSlot == first)
		#expect(secondSlot == second)
		#expect(values == [.int(1), .int(2)])
	}

	// MARK: Reading and writing an element

	@Test(arguments: HeapMode.allCases)
	func anElementOfAnArrayIsItsContainerAndCanBeAssigned(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let array = try makeIntArray(&runtime, [10, 20, 30])
		let outcome = runCodeKeepingResult(&runtime, atPos, [array, .int(1)])
		let element = try #require(outcome.returned)
		let isContainer = element.isContainer
		let before = runtime.heap.decont(element)
		let fault = assignFault(&runtime, .int(99), to: element)
		let elements = listElements(&runtime, array)
		#expect(isContainer)
		#expect(before == .int(20))
		#expect(fault == nil)
		#expect(elements == [.int(10), .int(99), .int(30)])
	}

	@Test(arguments: HeapMode.allCases)
	func anElementOfAListIsTheValueAndAMissingOneIsNil(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let list = makeIntList(&runtime, [10, 20, 30])
		let present = runCode(&runtime, atPos, [list, .int(1)])
		let missing = runCode(&runtime, atPos, [list, .int(5)])
		let nilValue = runtime.nilValue
		#expect(present == .value(.int(20)))
		#expect(missing == .value(nilValue))
	}

	@Test(arguments: HeapMode.allCases)
	func readingBeyondTheEndGivesAContainerThatReadsAsTheDefaultAndDoesNotGrowTheArray(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let array = try makeIntArray(&runtime, [1, 2, 3])
		let outcome = runCodeKeepingResult(&runtime, atPos, [array, .int(5)])
		let element = try #require(outcome.returned)
		let content = runtime.heap.decont(element)
		let anyObject = Value.object(runtime.core.anyObject)
		let count = runtime.heap.listCount(array.ref)
		#expect(element.isContainer)
		#expect(content == anyObject)
		#expect(count == 3)
	}

	@Test(arguments: HeapMode.allCases)
	func readingBeyondTheEndOfATypedArrayReadsAsItsDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let array = try makeTypedArray(&runtime, [1])
		let outcome = runCodeKeepingResult(&runtime, atPos, [array, .int(4)])
		let element = try #require(outcome.returned)
		let content = runtime.heap.decont(element)
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		#expect(content == intObject)
	}

	@Test(arguments: HeapMode.allCases)
	func assigningToAMissingElementCreatesItAndLeavesHolesThatReadAsTheDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let program = try assembleAssignBeyondTheEnd(&runtime)
		let array = try makeIntArray(&runtime, [1, 2, 3])
		let outcome = runCode(&runtime, program, [array])
		let count = runtime.heap.listCount(array.ref)
		let elements = listElements(&runtime, array)
		let anyObject = Value.object(runtime.core.anyObject)
		let hole = runtime.heap.listSlot(array.ref, 3)
		let created = runtime.heap.listSlot(array.ref, 5)
		#expect(outcome == .value(array))
		#expect(count == 6)
		#expect(elements == [.int(1), .int(2), .int(3), anyObject, anyObject, .int(9)])
		#expect(hole.isAbsent)
		#expect(created.isContainer)
	}

	@Test(arguments: HeapMode.allCases)
	func theContainerOfAMissingElementKeepsItsArrayAlive(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let array = runtime.makeArray()
		let arrayRoot = keepAlive(&runtime.heap, array.ref)
		try runtime.arrayPush(array, .int(1))
		let outcome = runCodeKeepingResult(&runtime, atPos, [array, .int(4)])
		let element = try #require(outcome.returned)
		// Nothing but the container holds the array from here on.
		runtime.heap.removePermanentRoot(arrayRoot)
		runtime.heap.collect()
		let alive = runtime.heap.isLiveObject(array.ref)
		let fault = assignFault(&runtime, .int(7), to: element)
		let count = runtime.heap.listCount(array.ref)
		let stored = runtime.heap.listSlot(array.ref, 4)
		let value = runtime.listValue(array.ref, 4)
		#expect(alive)
		#expect(fault == nil)
		#expect(count == 5)
		#expect(stored == element)
		#expect(value == .int(7))
	}

	@Test(arguments: HeapMode.allCases)
	func theMissingElementBecomesTheElementOnlyWhenAssigned(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let array = try makeIntArray(&runtime, [1])
		let outcome = runCodeKeepingResult(&runtime, atPos, [array, .int(3)])
		let element = try #require(outcome.returned)
		// Another element is added in the meantime, past the index of the first.
		try runtime.arrayPush(array, .int(2))
		let countBefore = runtime.heap.listCount(array.ref)
		let fault = assignFault(&runtime, .int(7), to: element)
		let countAfter = runtime.heap.listCount(array.ref)
		let elements = listElements(&runtime, array)
		let anyObject = Value.object(runtime.core.anyObject)
		#expect(fault == nil)
		#expect(countBefore == 2)
		#expect(countAfter == 4)
		#expect(elements == [.int(1), .int(2), anyObject, .int(7)])
	}

	@Test(arguments: HeapMode.allCases)
	func theIndexIsCutOffTowardsZeroAndNegativeOnesAreOutOfRange(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let list = makeIntList(&runtime, [10, 20, 30])
		let fractional = runCode(&runtime, atPos, [list, .num(1.7)])
		let negative = runCodeKeepingResult(&runtime, atPos, [list, .int(-1)])
		let negativeNum = runCode(&runtime, atPos, [list, .num(-0.5)])
		let big = runtime.makeInt(decimal: "1180591620717411303424")
		let bigIndex = try #require(big)
		keepValue(&runtime, bigIndex)
		let tooLarge = runCode(&runtime, atPos, [list, bigIndex])
		let negativeReport = failureReport(&runtime, negative)
		#expect(fractional == .value(.int(20)))
		// The subscript gives a `Failure`; it is not thrown until somebody uses it.
		#expect(negative.failure == nil)
		#expect(negativeReport?.typeName == "X::OutOfRange")
		#expect(negativeReport?.message == "Index out of range. Is: -1, should be in 0..^Inf")
		// Cut off towards zero, -0.5 is index 0.
		#expect(negativeNum == .value(.int(10)))
		#expect(tooLarge.failure?.typeName == "X::AdHoc")
		#expect(
			tooLarge.failure?.message
				== "Cannot unbox 71 bit wide bigint into native integer. Did you mix int and Int or literals?")
	}

	@Test(arguments: HeapMode.allCases, nonIntegerIndexCases)
	func anIndexThatIsNoIntegerAtAllIsNamed(mode: HeapMode, testCase: NonIntegerIndexCase) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let list = makeIntList(&runtime, [10, 20, 30])
		let outcome = runCode(&runtime, atPos, [list, .num(testCase.index)])
		#expect(outcome.failure?.typeName == "X::Numeric::CannotConvert")
		#expect(outcome.failure?.message == "Cannot convert \(testCase.shown) to Int")
	}

	@Test(arguments: HeapMode.allCases)
	func aValueThatIsNotPositionalIsAListOfItself(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let text = rootedString(&runtime, "abc")
		let first = runCode(&runtime, atPos, [.int(5), .int(0)])
		let second = runCode(&runtime, atPos, [text, .int(0)])
		let third = runCodeKeepingResult(&runtime, atPos, [.int(5), .int(1)])
		let thirdReport = failureReport(&runtime, third)
		#expect(first == .value(.int(5)))
		#expect(second == .value(text))
		#expect(third.failure == nil)
		#expect(thirdReport?.typeName == "X::OutOfRange")
		#expect(thirdReport?.message == "Index out of range. Is: 1, should be in 0..0")
	}

	@Test(arguments: HeapMode.allCases)
	func theRoutineOfTheSubscriptDoesWhatTheInstructionDoes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, "postcircumfix:<[ ]>", argumentCount: 2)
		let array = try makeIntArray(&runtime, [10, 20, 30])
		let list = makeIntList(&runtime, [10, 20, 30])
		let ofArray = runCodeKeepingResult(&runtime, routine, [array, .int(2)])
		let ofList = runCode(&runtime, routine, [list, .int(2)])
		let element = try #require(ofArray.returned)
		let content = runtime.heap.decont(element)
		#expect(element.isContainer)
		#expect(content == .int(30))
		#expect(ofList == .value(.int(30)))
	}

	// MARK: Typed elements

	@Test(arguments: HeapMode.allCases)
	func theElementsOfATypedArrayAreChecked(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = try makeTypedArray(&runtime, [1, 2])
		let text = rootedString(&runtime, "text")
		var fault: InternalFault?
		do throws(Raise) {
			try runtime.arrayPush(array, text)
		} catch {
			fault = runtime.takeFault()
		}
		let count = runtime.heap.listCount(array.ref)
		#expect(fault?.code == .typeCheckFailed)
		#expect(fault?.typeName == "X::TypeCheck::Assignment")
		#expect(count == 2)
	}

	@Test(arguments: HeapMode.allCases)
	func theNewArrayInstructionMakesAnArrayWithTheGivenElementConstraint(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let untypedCode = try assembleNewArray(&runtime, constraint: .mu)
		let typedCode = try assembleNewArray(&runtime, constraint: .int)
		let untypedOutcome = runCodeKeepingResult(&runtime, untypedCode)
		let typedOutcome = runCodeKeepingResult(&runtime, typedCode)
		let untyped = try #require(untypedOutcome.returned)
		let typed = try #require(typedOutcome.returned)
		let text = rootedString(&runtime, "text")
		let untypedPush = assignFaultOfPush(&runtime, untyped, text)
		let typedPush = assignFaultOfPush(&runtime, typed, text)
		let typedNumber = assignFaultOfPush(&runtime, typed, .int(4))
		let isArray = runtime.heap.isArray(untyped)
		let untypedCount = runtime.heap.listCount(untyped.ref)
		let typedCount = runtime.heap.listCount(typed.ref)
		#expect(isArray)
		#expect(untypedPush == nil)
		#expect(typedPush?.code == .typeCheckFailed)
		#expect(typedNumber == nil)
		#expect(untypedCount == 1)
		#expect(typedCount == 1)
	}

	// MARK: Assigning Nil

	@Test(arguments: HeapMode.allCases)
	func assigningNilRestoresTheDefaultOfAVariable(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let untyped = try makeContainer(&runtime, holding: .int(5))
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		let descriptor = runtime.makeDescriptor(constraint: .int, defaultValue: intObject, name: "$x")
		keepAlive(&runtime.heap, descriptor)
		let typed = runtime.makeScalar(descriptor: descriptor)
		keepValue(&runtime, typed)
		_ = assignFault(&runtime, .int(6), to: typed)
		let nilValue = runtime.nilValue
		let untypedFault = assignFault(&runtime, nilValue, to: untyped)
		let typedFault = assignFault(&runtime, nilValue, to: typed)
		let anyObject = Value.object(runtime.core.anyObject)
		let untypedContent = runtime.heap.decont(untyped)
		let typedContent = runtime.heap.decont(typed)
		#expect(untypedFault == nil)
		#expect(typedFault == nil)
		#expect(untypedContent == anyObject)
		#expect(typedContent == intObject)
	}

	@Test(arguments: HeapMode.allCases)
	func assigningNilToAnElementRestoresTheDefaultOfTheElements(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = try makeIntArray(&runtime, [5, 6])
		let element = runtime.heap.listSlot(array.ref, 0)
		let nilValue = runtime.nilValue
		let fault = assignFault(&runtime, nilValue, to: element)
		let elements = listElements(&runtime, array)
		let anyObject = Value.object(runtime.core.anyObject)
		#expect(fault == nil)
		#expect(elements == [anyObject, .int(6)])
	}

	@Test(arguments: HeapMode.allCases)
	func aTypedVariableTakesNothingOfAnotherType(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		let descriptor = runtime.makeDescriptor(constraint: .int, defaultValue: intObject, name: "$x")
		keepAlive(&runtime.heap, descriptor)
		let variable = runtime.makeScalar(descriptor: descriptor)
		keepValue(&runtime, variable)
		let text = rootedString(&runtime, "text")
		let accepted = assignFault(&runtime, .int(5), to: variable)
		let refused = assignFault(&runtime, text, to: variable)
		let content = runtime.heap.decont(variable)
		#expect(accepted == nil)
		#expect(refused?.code == .typeCheckFailed)
		#expect(content == .int(5))
	}

	// MARK: Assigning to an array

	@Test(arguments: HeapMode.allCases)
	func anArrayTakesTheElementsOfABareListAndTheOneElementOfAnythingElse(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = try makeIntArray(&runtime, [])
		let list = makeIntList(&runtime, [1, 2, 3])
		let single = assignFault(&runtime, .int(5), to: array)
		let afterSingle = listElements(&runtime, array)
		let fromList = assignFault(&runtime, list, to: array)
		let afterList = listElements(&runtime, array)
		let empty = makeIntList(&runtime, [])
		let fromEmpty = assignFault(&runtime, empty, to: array)
		let afterEmpty = listElements(&runtime, array)
		let nilValue = runtime.nilValue
		let fromNil = assignFault(&runtime, nilValue, to: array)
		let afterNil = listElements(&runtime, array)
		let anyObject = Value.object(runtime.core.anyObject)
		#expect(single == nil)
		#expect(afterSingle == [.int(5)])
		#expect(fromList == nil)
		#expect(afterList == [.int(1), .int(2), .int(3)])
		#expect(fromEmpty == nil)
		#expect(afterEmpty.isEmpty)
		#expect(fromNil == nil)
		#expect(afterNil == [anyObject])
	}

	@Test(arguments: HeapMode.allCases)
	func aListInAContainerIsOneElement(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = try makeIntArray(&runtime, [])
		let list = makeIntList(&runtime, [1, 2, 3])
		let container = try makeContainer(&runtime, holding: list)
		let fault = assignFault(&runtime, container, to: array)
		let count = runtime.heap.listCount(array.ref)
		let element = runtime.listValue(array.ref, 0)
		let name = runtime.typeName(of: element)
		#expect(fault == nil)
		#expect(count == 1)
		#expect(name == "List")
	}

	@Test(arguments: HeapMode.allCases)
	func theElementsOfAListKeepTheirOwnStructure(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = try makeIntArray(&runtime, [])
		let first = makeIntList(&runtime, [1, 2])
		let second = makeIntList(&runtime, [3, 4])
		let outer = runtime.makeList([first, second])
		keepValue(&runtime, outer)
		let fault = assignFault(&runtime, outer, to: array)
		let count = runtime.heap.listCount(array.ref)
		let firstElement = runtime.listValue(array.ref, 0)
		let secondElement = runtime.listValue(array.ref, 1)
		let firstName = runtime.typeName(of: firstElement)
		let inner = listElements(&runtime, secondElement)
		#expect(fault == nil)
		#expect(count == 2)
		#expect(firstName == "List")
		#expect(inner == [.int(3), .int(4)])
	}

	@Test(arguments: HeapMode.allCases)
	func assigningAnArrayToAnotherCopiesTheElements(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let source = try makeIntArray(&runtime, [1, 2, 3])
		let copy = try makeIntArray(&runtime, [])
		let fault = assignFault(&runtime, source, to: copy)
		let element = runtime.heap.listSlot(copy.ref, 0)
		let changed = assignFault(&runtime, .int(99), to: element)
		let sourceElements = listElements(&runtime, source)
		let copyElements = listElements(&runtime, copy)
		let sourceSlot = runtime.heap.listSlot(source.ref, 0)
		#expect(fault == nil)
		#expect(changed == nil)
		#expect(sourceElements == [.int(1), .int(2), .int(3)])
		#expect(copyElements == [.int(99), .int(2), .int(3)])
		#expect(sourceSlot != element)
	}

	@Test(arguments: HeapMode.allCases)
	func aFailedAssignmentLeavesTheArrayAsItWas(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = try makeTypedArray(&runtime, [1, 2])
		let text = rootedString(&runtime, "text")
		let list = runtime.makeList([.int(3), text])
		keepValue(&runtime, list)
		let fault = assignFault(&runtime, list, to: array)
		let elements = listElements(&runtime, array)
		#expect(fault?.code == .typeCheckFailed)
		#expect(elements == [.int(1), .int(2)])
	}

	// MARK: Assigning to a list of targets

	@Test(arguments: HeapMode.allCases)
	func twoVariablesCanBeSwappedInOneAssignment(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try makeContainer(&runtime, holding: .int(1))
		let b = try makeContainer(&runtime, holding: .int(2))
		let targets = runtime.makeList([a, b])
		keepValue(&runtime, targets)
		// ($a, $b) = ($b, $a): the right side is read in full first.
		let source = runtime.makeList([b, a])
		keepValue(&runtime, source)
		let fault = assignFault(&runtime, source, to: targets)
		let first = runtime.heap.decont(a)
		let second = runtime.heap.decont(b)
		#expect(fault == nil)
		#expect(first == .int(2))
		#expect(second == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func anArrayAmongTheTargetsTakesWhatIsLeft(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let scalar = try makeContainer(&runtime)
		let array = try makeIntArray(&runtime, [])
		let targets = runtime.makeList([scalar, array])
		keepValue(&runtime, targets)
		let source = makeIntList(&runtime, [1, 2, 3])
		let fault = assignFault(&runtime, source, to: targets)
		let first = runtime.heap.decont(scalar)
		let rest = listElements(&runtime, array)
		#expect(fault == nil)
		#expect(first == .int(1))
		#expect(rest == [.int(2), .int(3)])
	}

	@Test(arguments: HeapMode.allCases)
	func aTargetWithoutAValueGetsTheDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try makeContainer(&runtime)
		let b = try makeContainer(&runtime)
		let targets = runtime.makeList([a, b])
		keepValue(&runtime, targets)
		let source = makeIntList(&runtime, [5])
		let fault = assignFault(&runtime, source, to: targets)
		let first = runtime.heap.decont(a)
		let second = runtime.heap.decont(b)
		let anyObject = Value.object(runtime.core.anyObject)
		#expect(fault == nil)
		#expect(first == .int(5))
		#expect(second == anyObject)
	}

	@Test func aTargetThatIsNoContainerIsRefused() throws {
		var runtime = try makeVMRuntime(.plain)
		let a = try makeContainer(&runtime)
		let targets = runtime.makeList([a, .int(5)])
		keepValue(&runtime, targets)
		let source = makeIntList(&runtime, [1, 2])
		let fault = assignFault(&runtime, source, to: targets)
		#expect(fault?.code == .readOnlyAssignment)
		#expect(fault?.typeName == "X::Assignment::RO")
	}

	@Test func anElementOfAListCannotBeAssigned() throws {
		var runtime = try makeVMRuntime(.plain)
		let list = makeIntList(&runtime, [1, 2, 3])
		let element = runtime.listValue(list.ref, 0)
		let fault = assignFault(&runtime, .int(9), to: .int(1))
		let ofList = assignFault(&runtime, .int(9), to: element)
		#expect(fault?.typeName == "X::Assignment::RO")
		#expect(ofList?.typeName == "X::Assignment::RO")
	}

	// MARK: Empty and the comma

	@Test(arguments: HeapMode.allCases)
	func emptyIsTheSlipWithoutElements(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let empty = runtime.emptyValue
		let again = runtime.emptyValue
		runtime.heap.collect()
		let isSlip = runtime.heap.isSlip(empty)
		let count = runtime.heap.listCount(empty.ref)
		let name = runtime.typeName(of: empty)
		let alive = runtime.heap.isLiveObject(empty.ref)
		#expect(isSlip)
		#expect(count == 0)
		#expect(name == "Slip")
		#expect(alive)
		#expect(empty == again)
	}

	@Test(arguments: HeapMode.allCases)
	func theCommaMakesAListOfItsArguments(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let comma = try assembleRoutineCall(&runtime, "infix:<,>", argumentCount: 3)
		let outcome = runCodeKeepingResult(&runtime, comma, [.int(1), .int(2), .int(3)])
		let list = try #require(outcome.returned)
		let name = runtime.typeName(of: list)
		let elements = listElements(&runtime, list)
		#expect(name == "List")
		#expect(elements == [.int(1), .int(2), .int(3)])
	}

	@Test(arguments: HeapMode.allCases)
	func theCommaWithoutArgumentsMakesAnEmptyList(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let comma = try assembleRoutineCall(&runtime, "infix:<,>", argumentCount: 0)
		let outcome = runCodeKeepingResult(&runtime, comma)
		let list = try #require(outcome.returned)
		let count = runtime.heap.listCount(list.ref)
		let name = runtime.typeName(of: list)
		#expect(count == 0)
		#expect(name == "List")
	}

	@Test(arguments: HeapMode.allCases)
	func theCommaKeepsTheContainersOfVariables(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let comma = try assembleRoutineCall(&runtime, "infix:<,>", argumentCount: 2)
		let a = try makeContainer(&runtime, holding: .int(1))
		let b = try makeContainer(&runtime, holding: .int(2))
		let outcome = runCodeKeepingResult(&runtime, comma, [a, b])
		let list = try #require(outcome.returned)
		let first = runtime.heap.listSlot(list.ref, 0)
		let second = runtime.heap.listSlot(list.ref, 1)
		#expect(first == a)
		#expect(second == b)
	}

	@Test(arguments: HeapMode.allCases)
	func aSlipDissolvesIntoTheListAndAnEmptyOneVanishes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let comma = try assembleRoutineCall(&runtime, "infix:<,>", argumentCount: 3)
		let empty = runtime.emptyValue
		let slip = runtime.makeList([.int(7), .int(8)], type: .slip)
		keepValue(&runtime, slip)
		let withEmpty = runCodeKeepingResult(&runtime, comma, [.int(1), empty, .int(2)])
		let withSlip = runCodeKeepingResult(&runtime, comma, [.int(1), slip, .int(2)])
		let emptyList = try #require(withEmpty.returned)
		let slipList = try #require(withSlip.returned)
		let emptyElements = listElements(&runtime, emptyList)
		let slipElements = listElements(&runtime, slipList)
		#expect(emptyElements == [.int(1), .int(2)])
		#expect(slipElements == [.int(1), .int(7), .int(8), .int(2)])
	}

	@Test(arguments: HeapMode.allCases)
	func aSlipInAContainerDissolvesAsAnOperandOfTheComma(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let comma = try assembleRoutineCall(&runtime, "infix:<,>", argumentCount: 3)
		let slip = runtime.makeList([.int(7), .int(8)], type: .slip)
		keepValue(&runtime, slip)
		let container = try makeContainer(&runtime, holding: slip)
		let outcome = runCodeKeepingResult(&runtime, comma, [.int(1), container, .int(2)])
		let list = try #require(outcome.returned)
		let count = runtime.heap.listCount(list.ref)
		let elements = listElements(&runtime, list)
		#expect(count == 4)
		#expect(elements == [.int(1), .int(7), .int(8), .int(2)])
	}

	@Test(arguments: HeapMode.allCases)
	func aSlipInAContainerAloneBeforeATrailingCommaDissolves(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let comma = try assembleRoutineCall(&runtime, "infix:<,>", argumentCount: 1)
		let slip = runtime.makeList([.int(7), .int(8)], type: .slip)
		keepValue(&runtime, slip)
		let container = try makeContainer(&runtime, holding: slip)
		let outcome = runCodeKeepingResult(&runtime, comma, [container])
		let list = try #require(outcome.returned)
		let elements = listElements(&runtime, list)
		#expect(elements == [.int(7), .int(8)])
	}

	@Test(arguments: HeapMode.allCases)
	func anEmptyInAContainerVanishesFromTheComma(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let comma = try assembleRoutineCall(&runtime, "infix:<,>", argumentCount: 3)
		let container = try makeContainer(&runtime, holding: runtime.emptyValue)
		let outcome = runCodeKeepingResult(&runtime, comma, [.int(1), container, .int(3)])
		let list = try #require(outcome.returned)
		let elements = listElements(&runtime, list)
		#expect(elements == [.int(1), .int(3)])
	}

	// MARK: The brackets of an array composer

	@Test(arguments: HeapMode.allCases)
	func theArrayLiteralFollowsTheRuleOfOneArgument(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let arrayLiteral = runtime.intrinsics.arrayLiteral
		let none = try assembleNativeForwarder(&runtime, arrayLiteral, argumentCount: 0)
		let one = try assembleNativeForwarder(&runtime, arrayLiteral, argumentCount: 1)
		let two = try assembleNativeForwarder(&runtime, arrayLiteral, argumentCount: 2)
		let list = makeIntList(&runtime, [1, 2, 3])
		let container = try makeContainer(&runtime, holding: list)
		let inner = try makeIntArray(&runtime, [4])

		let emptyOutcome = runCodeKeepingResult(&runtime, none)
		let ofList = runCodeKeepingResult(&runtime, one, [list])
		let ofNumber = runCodeKeepingResult(&runtime, one, [.int(5)])
		let ofContainer = runCodeKeepingResult(&runtime, one, [container])
		let ofTwo = runCodeKeepingResult(&runtime, two, [.int(1), .int(2)])
		let ofArrays = runCodeKeepingResult(&runtime, two, [inner, inner])

		let empty = try #require(emptyOutcome.returned)
		let fromList = try #require(ofList.returned)
		let fromNumber = try #require(ofNumber.returned)
		let fromContainer = try #require(ofContainer.returned)
		let fromTwo = try #require(ofTwo.returned)
		let fromArrays = try #require(ofArrays.returned)
		let emptyIsArray = runtime.heap.isArray(empty)
		let emptyCount = runtime.heap.listCount(empty.ref)
		let listElementsOf = listElements(&runtime, fromList)
		let numberElements = listElements(&runtime, fromNumber)
		let containerCount = runtime.heap.listCount(fromContainer.ref)
		let containerElementName = runtime.typeName(of: runtime.listValue(fromContainer.ref, 0))
		let twoElements = listElements(&runtime, fromTwo)
		let arraysCount = runtime.heap.listCount(fromArrays.ref)
		let arrayElementName = runtime.typeName(of: runtime.listValue(fromArrays.ref, 0))
		#expect(emptyIsArray)
		#expect(emptyCount == 0)
		#expect(listElementsOf == [.int(1), .int(2), .int(3)])
		#expect(numberElements == [.int(5)])
		#expect(containerCount == 1)
		#expect(containerElementName == "List")
		#expect(twoElements == [.int(1), .int(2)])
		// Arrays among the elements are kept as they are.
		#expect(arraysCount == 2)
		#expect(arrayElementName == "Array")
	}
}

// Appends a value to an array and returns the failure, or nil when it was
// appended.
private func assignFaultOfPush(_ runtime: inout Runtime, _ array: Value, _ value: Value) -> InternalFault? {
	do throws(Raise) {
		try runtime.arrayPush(array, value)
		return nil
	} catch {
		return runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
	}
}
