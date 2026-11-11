// Tests of closures and of the check of the number of arguments: a closure
// captures the containers of the frame that made it, two passes through one
// scope make closures that share nothing, a capture can be passed through a
// block in between, and a call with the wrong number of arguments says what
// was expected.

import RakuKitCore
import Testing

// MARK: Blocks

// The body of a counter: reads its capture 0, a container, and returns the
// value the container held, adding one to it: `$n++`. The capture comes from
// register 0 of the block that makes the closure.
private func assembleCounterBody(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "counter body", parameterCount: 0)
	_ = builder.capture(register: Register(0))
	let cell = builder.newRegister()
	let old = builder.newRegister()
	builder.emitLoadCapture(cell, 0)
	builder.emit(.postInc, old, cell)
	builder.emit(.ret, old)
	return try assembleCode(&runtime, builder)
}

// () -> a new counter that starts at `start`: a closure of `body` over a
// `$n` made on each call.
private func assembleCounterMaker(_ runtime: inout Runtime, body: Value, start: Int64) throws -> Value {
	var builder = CodeBuilder(name: "counter maker", parameterCount: 0)
	let bodyConstant = builder.constant(rooted: body)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$n")
	// Register 0, which the body captures.
	let variable = builder.newRegister()
	let initial = builder.newRegister()
	let made = builder.newRegister()
	precondition(variable.index == 0, "the body captures register 0")
	builder.emit(.newScalar, variable, descriptor)
	builder.emitLoadInt(initial, start)
	builder.emit(.assign, variable, initial)
	builder.emit(.closure, made, bodyConstant)
	builder.emit(.ret, made)
	return try assembleCode(&runtime, builder)
}

// () -> the value of the container captured as capture 0, without changing it.
private func assembleCaptureReader(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "capture reader", parameterCount: 0)
	_ = builder.capture(register: Register(0))
	let cell = builder.newRegister()
	let value = builder.newRegister()
	builder.emitLoadCapture(cell, 0)
	builder.emit(.decont, value, cell)
	builder.emit(.ret, value)
	return try assembleCode(&runtime, builder)
}

// A block three levels deep: the outermost one owns a variable, the middle
// block captures it and makes the innermost closure, which gets it from the
// middle closure's captures. The outermost block changes the variable after
// both closures exist and then calls them, so the result shows that all of
// them share one container.
private func assembleThreeLevels(_ runtime: inout Runtime) throws -> Value {
	var innermost = CodeBuilder(name: "innermost", parameterCount: 0)
	_ = innermost.capture(outerCapture: 0)
	let cell = innermost.newRegister()
	let value = innermost.newRegister()
	innermost.emitLoadCapture(cell, 0)
	innermost.emit(.decont, value, cell)
	innermost.emit(.ret, value)
	let innermostCode = try assembleCode(&runtime, innermost)

	var middle = CodeBuilder(name: "middle", parameterCount: 0)
	let innermostConstant = middle.constant(rooted: innermostCode)
	// The variable of the outermost block; the middle block never reads it,
	// it only passes it on.
	_ = middle.capture(register: Register(0))
	let made = middle.newRegister()
	middle.emit(.closure, made, innermostConstant)
	middle.emit(.ret, made)
	let middleCode = try assembleCode(&runtime, middle)

	var outermost = CodeBuilder(name: "outermost", parameterCount: 0)
	let middleConstant = outermost.constant(rooted: middleCode)
	let descriptor = outermost.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$v")
	let variable = outermost.newRegister()
	let number = outermost.newRegister()
	let window = outermost.newRegister()
	precondition(variable.index == 0, "the middle block captures register 0")
	outermost.emit(.newScalar, variable, descriptor)
	outermost.emitLoadInt(number, 42)
	outermost.emit(.assign, variable, number)
	outermost.emit(.closure, window, middleConstant)
	outermost.emitLoadInt(number, 43)
	outermost.emit(.assign, variable, number)
	outermost.emitCall(window, argumentCount: 0)
	outermost.emitCall(window, argumentCount: 0)
	outermost.emit(.ret, window)
	return try assembleCode(&runtime, outermost)
}

// () -> the value of the capture of a closure after `set-capture` gave it the
// container of `y` in place of the container of `x`. `index` is the capture
// the call names.
private func assembleSetCapture(_ runtime: inout Runtime, reader: Value, index: Int64) throws -> Value {
	var builder = CodeBuilder(name: "set capture", parameterCount: 0)
	let readerConstant = builder.constant(rooted: reader)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$v")
	// Register 0, which the reader captures first.
	let x = builder.newRegister()
	let y = builder.newRegister()
	let number = builder.newRegister()
	let arguments = builder.newRegisters(3)
	let call = builder.newRegister()
	precondition(x.index == 0, "the reader captures register 0")
	builder.emit(.newScalar, x, descriptor)
	builder.emit(.newScalar, y, descriptor)
	builder.emitLoadInt(number, 1)
	builder.emit(.assign, x, number)
	builder.emitLoadInt(number, 2)
	builder.emit(.assign, y, number)
	builder.emit(.closure, arguments, readerConstant)
	builder.emitLoadInt(arguments.advanced(by: 1), index)
	builder.emit(.move, arguments.advanced(by: 2), y)
	builder.emitCallNative(runtime.intrinsics.setCapture, arguments, argumentCount: 3)
	builder.emit(.move, call, arguments)
	builder.emitCall(call, argumentCount: 0)
	builder.emit(.ret, call)
	return try assembleCode(&runtime, builder)
}

// (a0, …) -> 1, a block of `parameterCount` parameters of which the last
// `optional` may be left out.
private func assembleAnswerBlock(_ runtime: inout Runtime, parameterCount: Int, optional: Int) throws -> Value {
	var builder = CodeBuilder(name: "answer", parameterCount: parameterCount)
	builder.optionalParameterCount = optional
	let result = builder.newRegister()
	builder.emitLoadInt(result, 1)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

struct ArgumentCountCase: Sendable, CustomTestStringConvertible {
	let parameters: Int
	let optional: Int
	let arguments: Int
	/// `nil` when the call is right.
	let message: String?

	var testDescription: String {
		"\(parameters) parameters, \(optional) optional, \(arguments) arguments"
	}
}

private let argumentCountCases: [ArgumentCountCase] = [
	ArgumentCountCase(parameters: 0, optional: 0, arguments: 0, message: nil),
	ArgumentCountCase(parameters: 0, optional: 0, arguments: 1, message: "Too many positionals passed; expected 0 arguments but got 1"),
	ArgumentCountCase(parameters: 1, optional: 0, arguments: 0, message: "Too few positionals passed; expected 1 argument but got 0"),
	ArgumentCountCase(parameters: 1, optional: 0, arguments: 1, message: nil),
	ArgumentCountCase(parameters: 1, optional: 0, arguments: 2, message: "Too many positionals passed; expected 1 argument but got 2"),
	ArgumentCountCase(parameters: 2, optional: 0, arguments: 1, message: "Too few positionals passed; expected 2 arguments but got 1"),
	ArgumentCountCase(parameters: 3, optional: 0, arguments: 5, message: "Too many positionals passed; expected 3 arguments but got 5"),
	ArgumentCountCase(parameters: 1, optional: 1, arguments: 0, message: nil),
	ArgumentCountCase(parameters: 1, optional: 1, arguments: 1, message: nil),
	ArgumentCountCase(parameters: 1, optional: 1, arguments: 2, message: "Too many positionals passed; expected 0 or 1 arguments but got 2"),
	ArgumentCountCase(parameters: 2, optional: 1, arguments: 0, message: "Too few positionals passed; expected 1 or 2 arguments but got 0"),
	ArgumentCountCase(parameters: 2, optional: 1, arguments: 1, message: nil),
	ArgumentCountCase(parameters: 2, optional: 1, arguments: 2, message: nil),
	ArgumentCountCase(parameters: 3, optional: 2, arguments: 0, message: "Too few positionals passed; expected 1 to 3 arguments but got 0"),
	ArgumentCountCase(parameters: 3, optional: 2, arguments: 2, message: nil),
	ArgumentCountCase(parameters: 3, optional: 2, arguments: 4, message: "Too many positionals passed; expected 1 to 3 arguments but got 4"),
]

// The values of fib(n) for n from 0, listed here and not computed by the
// code under test.
private let fibonacciNumbers: [Int64] = [0, 1, 1, 2, 3, 5, 8, 13, 21, 34, 55, 89, 144, 233, 377, 610]

@Suite("Closures")
struct ClosureTests {
	// MARK: Independence

	@Test(arguments: HeapMode.allCases)
	func twoPassesThroughOneScopeMakeIndependentClosures(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let body = try assembleCounterBody(&runtime)
		let maker = try assembleCounterMaker(&runtime, body: body, start: 0)
		let firstMade = runCodeKeepingResult(&runtime, maker)
		let secondMade = runCodeKeepingResult(&runtime, maker)
		let first = try #require(firstMade.returned)
		let second = try #require(secondMade.returned)
		let firstTurns = [
			runCode(&runtime, first), runCode(&runtime, first), runCode(&runtime, first),
		]
		let secondTurn = runCode(&runtime, second)
		let firstAgain = runCode(&runtime, first)
		#expect(first != second)
		#expect(firstTurns == [.value(.int(0)), .value(.int(1)), .value(.int(2))])
		#expect(secondTurn == .value(.int(0)))
		#expect(firstAgain == .value(.int(3)))
	}

	@Test(arguments: HeapMode.allCases)
	func theCounterStartsWhereItsMakerPutIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let body = try assembleCounterBody(&runtime)
		let maker = try assembleCounterMaker(&runtime, body: body, start: 10)
		let made = runCodeKeepingResult(&runtime, maker)
		let counter = try #require(made.returned)
		let first = runCode(&runtime, counter)
		let second = runCode(&runtime, counter)
		#expect(first == .value(.int(10)))
		#expect(second == .value(.int(11)))
	}

	@Test(arguments: HeapMode.allCases)
	func closuresOutliveTheFrameThatMadeThemAndSurviveCollections(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let body = try assembleCounterBody(&runtime)
		let maker = try assembleCounterMaker(&runtime, body: body, start: 0)
		let made = runCodeKeepingResult(&runtime, maker)
		let counter = try #require(made.returned)
		let before = runCode(&runtime, counter)
		runtime.heap.collect()
		runtime.heap.collect()
		let container = runtime.heap.capture(0, of: counter.ref)
		let containerAlive = runtime.heap.isLiveObject(container.ref)
		let after = runCode(&runtime, counter)
		let depth = runtime.frameDepth
		#expect(before == .value(.int(0)))
		#expect(after == .value(.int(1)))
		#expect(containerAlive)
		#expect(depth == 0)
	}

	// MARK: What a closure is

	@Test func aClosureIsAnObjectOfItsOwnKindAndNotTheCode() throws {
		var runtime = try makeVMRuntime(.plain)
		let body = try assembleCounterBody(&runtime)
		let maker = try assembleCounterMaker(&runtime, body: body, start: 0)
		let made = runCodeKeepingResult(&runtime, maker)
		let closure = try #require(made.returned)
		let closureIsClosure = runtime.heap.isClosure(closure)
		let closureIsCode = runtime.heap.isCode(closure)
		let closureIsInvocable = runtime.heap.isInvocable(closure)
		let codeIsClosure = runtime.heap.isClosure(body)
		let codeIsCode = runtime.heap.isCode(body)
		let codeIsInvocable = runtime.heap.isInvocable(body)
		let captures = runtime.heap.captureCount(ofClosure: closure.ref)
		let declared = runtime.heap.captureCount(of: body.ref)
		let behind = runtime.heap.code(of: closure.ref)
		let name = runtime.typeName(of: closure)
		let codeName = runtime.typeName(of: body)
		#expect(closureIsClosure)
		#expect(!closureIsCode)
		#expect(closureIsInvocable)
		#expect(!codeIsClosure)
		#expect(codeIsCode)
		#expect(codeIsInvocable)
		#expect(captures == 1)
		#expect(declared == 1)
		#expect(behind == body.ref)
		#expect(name == "Block")
		#expect(codeName == "Code")
	}

	@Test func theCaptureIsTheContainerOfTheVariable() throws {
		var runtime = try makeVMRuntime(.plain)
		let body = try assembleCounterBody(&runtime)
		let maker = try assembleCounterMaker(&runtime, body: body, start: 5)
		let made = runCodeKeepingResult(&runtime, maker)
		let closure = try #require(made.returned)
		let captured = runtime.heap.capture(0, of: closure.ref)
		let content = runtime.heap.decont(captured)
		let isContainer = captured.isContainer
		#expect(isContainer)
		#expect(content == .int(5))
	}

	@Test func aRoutineBuilderMakesClosuresOfTypeSub() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "routine", parameterCount: 0)
		builder.closureType = .sub
		let result = builder.newRegister()
		builder.emitLoadInt(result, 1)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let closure = makeRootedClosure(&runtime, of: code.ref)
		let type = runtime.heap.closureType(of: code.ref)
		let name = runtime.typeName(of: closure)
		let isRoutine = runtime.types.isSubtype(.sub, of: .routine)
		let isBlock = runtime.types.isSubtype(.sub, of: .block)
		let isCode = runtime.types.isSubtype(.sub, of: .code)
		let outcome = runCode(&runtime, closure)
		#expect(type == .sub)
		#expect(name == "Sub")
		#expect(isRoutine)
		#expect(isBlock)
		#expect(isCode)
		#expect(outcome == .value(.int(1)))
	}

	@Test func aBlockIsABlockUnlessTheBuilderSaysOtherwise() throws {
		var runtime = try makeVMRuntime(.plain)
		let body = try assembleCounterBody(&runtime)
		let type = runtime.heap.closureType(of: body.ref)
		#expect(type == .block)
	}

	@Test(arguments: HeapMode.allCases)
	func theRunningClosureIsWhatLoadCurrentCodeGives(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "me", parameterCount: 0)
		let result = builder.newRegister()
		builder.emit(.loadCurrentCode, result)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let closure = makeRootedClosure(&runtime, of: code.ref)
		let fromClosure = runCode(&runtime, closure)
		let fromCode = runCode(&runtime, code)
		#expect(fromClosure == .value(closure))
		#expect(fromCode == .value(code))
	}

	// MARK: Captures through a block in between

	@Test(arguments: HeapMode.allCases)
	func aCaptureReachesTheInnermostBlockThroughTheMiddleOne(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let program = try assembleThreeLevels(&runtime)
		let outcome = runCode(&runtime, program)
		// 43, not 42: the variable was assigned after both closures were made.
		#expect(outcome == .value(.int(43)))
	}

	@Test(arguments: HeapMode.allCases)
	func setCaptureReplacesWhatAClosureCaptured(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let reader = try assembleCaptureReader(&runtime)
		let program = try assembleSetCapture(&runtime, reader: reader, index: 0)
		let outcome = runCode(&runtime, program)
		#expect(outcome == .value(.int(2)))
	}

	@Test func setCaptureNamesTheCaptureItWasGiven() throws {
		var runtime = try makeVMRuntime(.plain)
		let reader = try assembleCaptureReader(&runtime)
		let program = try assembleSetCapture(&runtime, reader: reader, index: 5)
		let outcome = runCode(&runtime, program)
		let fault = try #require(outcome.failure)
		#expect(fault.code == .invalidOperand)
		#expect(fault.typeName == "X::AdHoc")
	}

	@Test func setCaptureNeedsAClosure() throws {
		var runtime = try makeVMRuntime(.plain)
		let setCapture = runtime.intrinsics.setCapture
		let forwarder = try assembleNativeForwarder(&runtime, setCapture, argumentCount: 3)
		let outcome = runCode(&runtime, forwarder, [.int(1), .int(0), .int(2)])
		let fault = try #require(outcome.failure)
		#expect(fault.code == .invalidOperand)
	}

	// MARK: Closures made from Swift

	@Test(arguments: HeapMode.allCases)
	func aClosureMadeFromSwiftSharesTheContainerItWasGiven(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let body = try assembleCounterBody(&runtime)
		let container = try makeContainer(&runtime, holding: .int(10))
		let closure = makeRootedClosure(&runtime, of: body.ref, capturing: [container])
		let first = runCode(&runtime, closure)
		let second = runCode(&runtime, closure)
		let content = runtime.heap.decont(container)
		#expect(first == .value(.int(10)))
		#expect(second == .value(.int(11)))
		#expect(content == .int(12))
	}

	@Test func aClosureWithoutCapturesNeedsNone() throws {
		var runtime = try makeVMRuntime(.plain)
		let answer = try assembleAnswerBlock(&runtime, parameterCount: 0, optional: 0)
		let closure = makeRootedClosure(&runtime, of: answer.ref)
		let captures = runtime.heap.captureCount(ofClosure: closure.ref)
		let outcome = runCode(&runtime, closure)
		#expect(captures == 0)
		#expect(outcome == .value(.int(1)))
	}

	@Test(arguments: HeapMode.allCases)
	func theFibonacciRoutineThatFindsItselfAmongItsCaptures(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = try GuardWorkloads.closureFibonacci(&runtime)
		let closure = keepValue(&runtime, made)
		let name = runtime.typeName(of: closure)
		let itself = runtime.heap.capture(0, of: closure.ref)
		var results: [RunOutcome] = []
		for n in 0..<fibonacciNumbers.count {
			results.append(runCode(&runtime, closure, [.int(Int64(n))]))
		}
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(name == "Sub")
		#expect(itself == closure)
		#expect(results == fibonacciNumbers.map { RunOutcome.value(.int($0)) })
		#expect(depth == 0)
		#expect(top == 0)
	}

	// MARK: Parameters and the number of arguments

	@Test func parametersCanBeDescribed() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "described", parameterCount: 3)
		builder.declareParameter(0, name: "$a", type: .int)
		builder.declareParameter(2, name: "$c", type: .str)
		let result = builder.newRegister()
		builder.emitLoadInt(result, 1)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let parameters = runtime.heap.parameters(of: code.ref)
		#expect(parameters == [
			ParameterInfo(name: "$a", type: .int),
			ParameterInfo(),
			ParameterInfo(name: "$c", type: .str),
		])
		#expect(ParameterInfo().type == .any)
		#expect(ParameterInfo().name.isEmpty)
	}

	@Test(arguments: HeapMode.allCases, argumentCountCases)
	func aCallMustPassAcceptableNumberOfArguments(mode: HeapMode, testCase: ArgumentCountCase) throws {
		var runtime = try makeVMRuntime(mode)
		let block = try assembleAnswerBlock(&runtime, parameterCount: testCase.parameters, optional: testCase.optional)
		let closure = makeRootedClosure(&runtime, of: block.ref)
		var arguments: [Value] = []
		for index in 0..<testCase.arguments {
			arguments.append(.int(Int64(index)))
		}
		let fewest = runtime.heap.requiredParameterCount(of: block.ref)
		let most = runtime.heap.parameterCount(of: block.ref)
		let ofCode = runCode(&runtime, block, arguments)
		let ofClosure = runCode(&runtime, closure, arguments)
		#expect(fewest == testCase.parameters - testCase.optional)
		#expect(most == testCase.parameters)
		if let message = testCase.message {
			#expect(ofCode.failure?.message == message)
			#expect(ofClosure.failure?.message == message)
			#expect(ofCode.failure?.typeName == "X::AdHoc")
			#expect(ofClosure.failure?.typeName == "X::AdHoc")
		} else {
			#expect(ofCode == .value(.int(1)))
			#expect(ofClosure == .value(.int(1)))
		}
	}

	@Test func aParameterThatWasLeftOutIsAbsent() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "optional", parameterCount: 2)
		builder.optionalParameterCount = 1
		builder.emit(.ret, builder.parameter(1))
		let code = try assembleCode(&runtime, builder)
		let left = runCode(&runtime, code, [.int(1)])
		let given = runCode(&runtime, code, [.int(1), .int(2)])
		#expect(left == .value(.absent))
		#expect(given == .value(.int(2)))
	}

	@Test(arguments: HeapMode.allCases)
	func theCallInstructionChecksTheCountToo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let block = try assembleAnswerBlock(&runtime, parameterCount: 1, optional: 0)
		let closure = makeRootedClosure(&runtime, of: block.ref)
		let forwarder = try assembleCallForwarder(&runtime, argumentCount: 2)
		let outcome = runCode(&runtime, forwarder, [closure, .int(1), .int(2)])
		let fault = try #require(outcome.failure)
		#expect(fault.message == "Too many positionals passed; expected 1 argument but got 2")
	}

	// MARK: Leaving out optional parameters in a call instruction

	@Test(arguments: HeapMode.allCases)
	func theCallInstructionAcceptsALeftOutOptionalParameter(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		// (a, b?) -> b
		var builder = CodeBuilder(name: "second", parameterCount: 2)
		builder.optionalParameterCount = 1
		builder.emit(.ret, builder.parameter(1))
		let code = try assembleCode(&runtime, builder)
		let closure = makeRootedClosure(&runtime, of: code.ref)
		let forwardOne = try assembleCallForwarder(&runtime, argumentCount: 1)
		let forwardTwo = try assembleCallForwarder(&runtime, argumentCount: 2)
		let forwardNone = try assembleCallForwarder(&runtime, argumentCount: 0)
		let codeLeftOut = runCode(&runtime, forwardOne, [code, .int(1)])
		let closureLeftOut = runCode(&runtime, forwardOne, [closure, .int(1)])
		let codeGiven = runCode(&runtime, forwardTwo, [code, .int(1), .int(2)])
		let closureGiven = runCode(&runtime, forwardTwo, [closure, .int(1), .int(2)])
		let tooFew = runCode(&runtime, forwardNone, [closure])
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(codeLeftOut == .value(.absent))
		#expect(closureLeftOut == .value(.absent))
		#expect(codeGiven == .value(.int(2)))
		#expect(closureGiven == .value(.int(2)))
		#expect(tooFew.failure?.message == "Too few positionals passed; expected 1 or 2 arguments but got 0")
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func theRegistersOfALeftOutParameterAreZeroedNotLeftOver(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		// (a, b?) -> b, called after a call that left values in those registers.
		var builder = CodeBuilder(name: "second", parameterCount: 2)
		builder.optionalParameterCount = 1
		builder.emit(.ret, builder.parameter(1))
		let code = try assembleCode(&runtime, builder)
		let forwardTwo = try assembleCallForwarder(&runtime, argumentCount: 2)
		let forwardOne = try assembleCallForwarder(&runtime, argumentCount: 1)
		let text = rootedString(&runtime, "left over")
		let first = runCode(&runtime, forwardTwo, [code, .int(1), text])
		let second = runCode(&runtime, forwardOne, [code, .int(1)])
		#expect(first == .value(text))
		#expect(second == .value(.absent))
	}

	@Test(arguments: HeapMode.allCases)
	func aDispatcherCandidateWithAnOptionalParameterIsCalledWithoutIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "candidate", parameterCount: 2)
		builder.optionalParameterCount = 1
		builder.declareParameter(0, name: "$a", type: .int)
		builder.declareParameter(1, name: "$b", type: .any)
		let result = builder.newRegister()
		builder.emitLoadInt(result, 7)
		builder.emit(.ret, result)
		let candidate = try assembleCode(&runtime, builder)
		let dispatcher = runtime.makeDispatcher(name: "foo")
		keepAlive(&runtime.heap, dispatcher.ref)
		try runtime.addCandidate(candidate, to: dispatcher)
		let forwardOne = try assembleCallForwarder(&runtime, argumentCount: 1)
		let forwardTwo = try assembleCallForwarder(&runtime, argumentCount: 2)
		let forwardThree = try assembleCallForwarder(&runtime, argumentCount: 3)
		let one = runCode(&runtime, forwardOne, [dispatcher, .int(1)])
		let two = runCode(&runtime, forwardTwo, [dispatcher, .int(1), .int(2)])
		let three = runCode(&runtime, forwardThree, [dispatcher, .int(1), .int(2), .int(3)])
		#expect(one == .value(.int(7)))
		#expect(two == .value(.int(7)))
		#expect(three.failure?.typeName == "X::Multi::NoMatch")
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodWrittenAsCodeMayLeaveOutAnOptionalParameter(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let box = try runtime.defineType(name: "Box", parents: [.any])
		let instance = makeInstance(&runtime, of: box)
		// pick(self, y?) -> y
		var methodBuilder = CodeBuilder(name: "pick", parameterCount: 2)
		methodBuilder.optionalParameterCount = 1
		methodBuilder.emit(.ret, methodBuilder.parameter(1))
		let method = try assembleCode(&runtime, methodBuilder)
		let name = runtime.symbols.intern("pick")
		runtime.types.addMethod(.codeObject(method.ref), named: name, to: box)

		// (receiver, extra…) -> receiver.pick(extra…)
		var callerBuilder = CodeBuilder(name: "caller", parameterCount: 2)
		let symbol = callerBuilder.constant(symbol: name)
		let window = callerBuilder.newRegisters(2)
		callerBuilder.emit(.move, window, callerBuilder.parameter(0))
		callerBuilder.emit(.move, window.advanced(by: 1), callerBuilder.parameter(1))
		callerBuilder.emitCallMethod(symbol, window, argumentCount: 2)
		callerBuilder.emit(.ret, window)
		let withArgument = try assembleCode(&runtime, callerBuilder)

		var bareBuilder = CodeBuilder(name: "bare caller", parameterCount: 1)
		let bareSymbol = bareBuilder.constant(symbol: name)
		let bareWindow = bareBuilder.newRegister()
		bareBuilder.emit(.move, bareWindow, bareBuilder.parameter(0))
		bareBuilder.emitCallMethod(bareSymbol, bareWindow, argumentCount: 1)
		bareBuilder.emit(.ret, bareWindow)
		let withoutArgument = try assembleCode(&runtime, bareBuilder)

		let given = runCode(&runtime, withArgument, [instance, .int(9)])
		let left = runCode(&runtime, withoutArgument, [instance])
		#expect(given == .value(.int(9)))
		#expect(left == .value(.absent))
	}

	@Test(arguments: HeapMode.allCases)
	func aCallOfAValueThatIsNoCodeNamesTheMethodItLacks(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let forwarder = try assembleCallForwarder(&runtime, argumentCount: 0)
		let outcome = runCode(&runtime, forwarder, [.int(5)])
		let fault = try #require(outcome.failure)
		let depth = runtime.frameDepth
		#expect(fault.code == .notCallable)
		#expect(fault.typeName == "X::Method::NotFound")
		#expect(fault.message == "No such method 'CALL-ME' for invocant of type 'Int'")
		#expect(depth == 0)
	}
}
