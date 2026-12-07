// Tests of code as the index of a subscript (`@a[*-1]`): the code is called
// with the number of elements of the target, once for every positional
// parameter it has, and what it gives is the index. Also the `Failure` that
// an index below zero makes, in the subscript, in `:exists` and in binding,
// and the assignment to such a `Failure`.
//
// The code that is the index allocates while it runs, so every test runs in
// both heap modes.

import RakuKitCore
import Testing

// MARK: Blocks

// (n) -> n - offset, as a closure: `* - offset`.
private func makeMinusClosure(_ runtime: inout Runtime, offset: Int64) throws -> Value {
	var builder = CodeBuilder(name: "minus", parameterCount: 1)
	let amount = builder.newRegister()
	let result = builder.newRegister()
	builder.emitLoadInt(amount, offset)
	builder.emit(.sub, result, builder.parameter(0), amount)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// (x, y) -> x - y + 3, as a closure: the result is 3 only when both
// parameters are given the same number.
private func makeTwoParameterClosure(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "two parameters", parameterCount: 2)
	let three = builder.newRegister()
	let difference = builder.newRegister()
	let result = builder.newRegister()
	builder.emitLoadInt(three, 3)
	builder.emit(.sub, difference, builder.parameter(0), builder.parameter(1))
	builder.emit(.add, result, difference, three)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// () -> value, as a closure: `-> { value }`.
private func makeConstantClosure(_ runtime: inout Runtime, returning value: Value) throws -> Value {
	var builder = CodeBuilder(name: "constant", parameterCount: 0)
	let result = builder.newRegister()
	if value.isInt {
		builder.emitLoadInt(result, value.intValue)
	} else {
		let constant = builder.constant(rooted: value)
		builder.emit(.loadConst, result, constant)
	}
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// Code that gives code that gives code, `wrappers` times, and at the end the
// number 1: it takes `wrappers + 1` calls to get to the number.
private func makeChain(_ runtime: inout Runtime, wrappers: Int) throws -> Value {
	var link = try makeConstantClosure(&runtime, returning: .int(1))
	var count = 0
	while count < wrappers {
		link = try makeConstantClosure(&runtime, returning: link)
		count += 1
	}
	return link
}

// (target, index) -> target[index]
private func assembleAtPos(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "at pos", parameterCount: 2)
	let result = builder.newRegister()
	builder.emit(.atPos, result, builder.parameter(0), builder.parameter(1))
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// A list of `Int`s; rooted.
private func makeNumbers(_ runtime: inout Runtime, _ numbers: [Int64]) -> Value {
	let list = runtime.makeList(numbers.map { Value.int($0) })
	return keepValue(&runtime, list)
}

// A failure of a plain exception that nobody has looked at; rooted.
private func makeBadFailure(_ runtime: inout Runtime) -> Value {
	let exception = runtime.makeException(.adHoc, message: "bad")
	let made = runtime.makeFailure(exception)
	return keepValue(&runtime, made)
}

// MARK: Code as the index

@Suite("Code as the index of a subscript")
struct CodeIndexTests {
	@Test(arguments: HeapMode.allCases)
	func codeIsCalledWithTheNumberOfElements(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let list = makeNumbers(&runtime, [10, 20, 30])
		let last = try makeMinusClosure(&runtime, offset: 1)
		let first = try makeMinusClosure(&runtime, offset: 3)
		let ofLast = runCode(&runtime, atPos, [list, last])
		let ofFirst = runCode(&runtime, atPos, [list, first])
		#expect(ofLast == .value(.int(30)))
		#expect(ofFirst == .value(.int(10)))
	}

	@Test(arguments: HeapMode.allCases)
	func codeThatGivesANumberBelowZeroMakesAFailureOfTheEffectiveIndex(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let empty = keepValue(&runtime, runtime.makeArray())
		let list = makeNumbers(&runtime, [10, 20, 30])
		let item = Value.int(42)
		let tooFar = try makeMinusClosure(&runtime, offset: 5)
		let one = try makeMinusClosure(&runtime, offset: 2)
		let last = try makeMinusClosure(&runtime, offset: 1)
		let ofEmpty = runCodeKeepingResult(&runtime, atPos, [empty, last])
		let ofList = runCodeKeepingResult(&runtime, atPos, [list, tooFar])
		let ofItem = runCodeKeepingResult(&runtime, atPos, [item, one])
		let emptyReport = failureReport(&runtime, ofEmpty)
		let listReport = failureReport(&runtime, ofList)
		let itemReport = failureReport(&runtime, ofItem)
		#expect(emptyReport?.typeName == "X::OutOfRange")
		#expect(emptyReport?.message == "Effective index out of range. Is: -1, should be in 0..^Inf")
		#expect(listReport?.typeName == "X::OutOfRange")
		#expect(listReport?.message == "Effective index out of range. Is: -2, should be in 0..^Inf")
		// A value that is not positional is a list of itself: one element.
		#expect(itemReport?.typeName == "X::OutOfRange")
		#expect(itemReport?.message == "Effective index out of range. Is: -1, should be in 0..0")
	}

	@Test(arguments: HeapMode.allCases)
	func codeWithTwoParametersIsGivenTheNumberTwice(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let list = makeNumbers(&runtime, [10, 20, 30, 40])
		let code = try makeTwoParameterClosure(&runtime)
		let outcome = runCode(&runtime, atPos, [list, code])
		#expect(outcome == .value(.int(40)))
	}

	@Test(arguments: HeapMode.allCases)
	func codeWithoutParametersIsCalledWithoutArguments(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let list = makeNumbers(&runtime, [10, 20, 30])
		let code = try makeConstantClosure(&runtime, returning: .int(1))
		let outcome = runCode(&runtime, atPos, [list, code])
		#expect(outcome == .value(.int(20)))
	}

	@Test(arguments: HeapMode.allCases)
	func codeThatGivesCodeIsCalledAgain(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let list = makeNumbers(&runtime, [10, 20, 30])
		let inner = try makeMinusClosure(&runtime, offset: 1)
		let outer = try makeConstantClosure(&runtime, returning: inner)
		let outcome = runCode(&runtime, atPos, [list, outer])
		#expect(outcome == .value(.int(30)))
	}

	@Test(arguments: HeapMode.allCases)
	func codeThatGivesCodeIsFollowedAFewTimesAndThenGivenUpOn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let list = makeNumbers(&runtime, [10, 20, 30])
		// Sixteen calls get to the number; a seventeenth is not made.
		let reachable = try makeChain(&runtime, wrappers: 15)
		let beyond = try makeChain(&runtime, wrappers: 16)
		let reached = runCode(&runtime, atPos, [list, reachable])
		let given = runCode(&runtime, atPos, [list, beyond])
		#expect(reached == .value(.int(20)))
		#expect(given.failure != nil)
	}

	@Test(arguments: HeapMode.allCases)
	func theNumberOfElementsIsTheOneOfTheKindOfTarget(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let last = try makeMinusClosure(&runtime, offset: 1)
		let range = keepValue(&runtime, runtime.makeRange(min: 1, max: 3))
		let numbers = makeNumbers(&runtime, [10, 20, 30])
		let made = runtime.makeSeq(of: numbers)
		let sequence = keepValue(&runtime, made)
		let hash = keepValue(&runtime, runtime.makeHash())
		let ofRange = runCode(&runtime, atPos, [range, last])
		let ofSeq = runCode(&runtime, atPos, [sequence, last])
		let ofHash = runCodeKeepingResult(&runtime, atPos, [hash, last])
		let hashReport = failureReport(&runtime, ofHash)
		#expect(ofRange == .value(.int(3)))
		#expect(ofSeq == .value(.int(30)))
		// A hash without keys has none, and is not a list of itself.
		#expect(hashReport?.message == "Effective index out of range. Is: -1, should be in 0..0")
	}

	@Test(arguments: HeapMode.allCases)
	func codeAsTheIndexOfARangeWithoutAnEndIsAnError(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let atPos = try assembleAtPos(&runtime)
		let last = try makeMinusClosure(&runtime, offset: 1)
		let range = keepValue(&runtime, runtime.makeRange(min: 1, max: nil))
		let outcome = runCode(&runtime, atPos, [range, last])
		#expect(outcome.failure?.typeName == "X::Cannot::Lazy")
	}
}

// MARK: Existence and binding

@Suite("Code and negative indexes in :exists and in binding")
struct CodeIndexExistenceAndBindingTests {
	// (target, index) -> target[index]:exists
	private func assembleExists(_ runtime: inout Runtime) throws -> Value {
		let native = runtime.intrinsics.existsPosition
		return try assembleNativeForwarder(&runtime, native, argumentCount: 2)
	}

	// (target, index, value) -> target[index] := value
	private func assembleBind(_ runtime: inout Runtime) throws -> Value {
		let native = runtime.intrinsics.bindPosition
		return try assembleNativeForwarder(&runtime, native, argumentCount: 3)
	}

	@Test(arguments: HeapMode.allCases)
	func existsAcceptsCodeAndAnswersFalseForANegativeIndex(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let exists = try assembleExists(&runtime)
		let array = keepValue(&runtime, runtime.makeArray())
		try runtime.arrayPush(array, .int(1))
		try runtime.arrayPush(array, .int(2))
		try runtime.arrayPush(array, .int(3))
		let last = try makeMinusClosure(&runtime, offset: 1)
		let tooFar = try makeMinusClosure(&runtime, offset: 9)
		let byCode = runCode(&runtime, exists, [array, last])
		let byCodeTooFar = runCode(&runtime, exists, [array, tooFar])
		let byNegative = runCode(&runtime, exists, [array, .int(-1)])
		let byNumber = runCode(&runtime, exists, [array, .int(1)])
		#expect(byCode == .value(.bool(true)))
		#expect(byCodeTooFar == .value(.bool(false)))
		#expect(byNegative == .value(.bool(false)))
		#expect(byNumber == .value(.bool(true)))
	}

	@Test(arguments: HeapMode.allCases)
	func bindingAcceptsCodeAsTheIndex(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let bind = try assembleBind(&runtime)
		let array = keepValue(&runtime, runtime.makeArray())
		try runtime.arrayPush(array, .int(1))
		try runtime.arrayPush(array, .int(2))
		try runtime.arrayPush(array, .int(3))
		let last = try makeMinusClosure(&runtime, offset: 1)
		let outcome = runCode(&runtime, bind, [array, last, .int(9)])
		let elements = listElements(&runtime, array)
		#expect(outcome == .value(.int(9)))
		#expect(elements == [.int(1), .int(2), .int(9)])
	}

	@Test(arguments: HeapMode.allCases)
	func bindingToAnIndexBelowZeroMakesAFailure(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let bind = try assembleBind(&runtime)
		let array = keepValue(&runtime, runtime.makeArray())
		try runtime.arrayPush(array, .int(1))
		let tooFar = try makeMinusClosure(&runtime, offset: 9)
		let byCode = runCodeKeepingResult(&runtime, bind, [array, tooFar, .int(9)])
		let byNumber = runCodeKeepingResult(&runtime, bind, [array, .int(-1), .int(9)])
		let codeReport = failureReport(&runtime, byCode)
		let numberReport = failureReport(&runtime, byNumber)
		let elements = listElements(&runtime, array)
		#expect(codeReport?.typeName == "X::OutOfRange")
		#expect(codeReport?.message == "Effective index out of range. Is: -8, should be in 0..^Inf")
		#expect(numberReport?.typeName == "X::OutOfRange")
		#expect(numberReport?.message == "Index out of range. Is: -1, should be in 0..^Inf")
		#expect(elements == [.int(1)])
	}
}

// MARK: Assignment to a Failure

@Suite("Assignment to a Failure")
struct AssignToFailureTests {
	@Test(arguments: HeapMode.allCases)
	func assigningToAnUnhandledFailureThrowsItsException(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeBadFailure(&runtime)
		let fault = assignFault(&runtime, .int(7), to: failure)
		let handled = runtime.isHandled(failure)
		#expect(fault?.message == "bad")
		#expect(fault?.typeName == "X::AdHoc")
		#expect(handled)
	}

	@Test(arguments: HeapMode.allCases)
	func assigningToAHandledFailureIsAnErrorOfTheAssignment(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeBadFailure(&runtime)
		runtime.markHandled(failure)
		let fault = assignFault(&runtime, .int(7), to: failure)
		#expect(fault != nil)
		#expect(fault?.message != "bad")
	}
}
