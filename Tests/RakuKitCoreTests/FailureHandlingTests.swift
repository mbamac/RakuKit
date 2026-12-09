// Tests of the parts of `Failure` and `die` that phasers and `use fatal` rest
// on: the mark of handling as a container the program can assign to, the
// `Failure` that is failed with again, the forms `die` accepts, the routine
// that throws an unhandled `Failure` where it is used, the `Failure` made of
// the error variable, and the clone of a closure that starts what runs once
// anew.
//
// Every test that touches the heap runs with the plain heap and with the
// stress heap. A value made here is rooted before the next call.

import RakuKitCore
import Testing

// MARK: Support

// A rooted unhandled `Failure` of an `X::AdHoc` with a message.
private func makeUnhandledFailure(_ runtime: inout Runtime, _ message: String) -> Value {
	let exception = runtime.makeException(.adHoc, message: message)
	let made = runtime.makeFailure(exception)
	return keepValue(&runtime, made)
}

// MARK: The mark of handling

@Suite("Failure: the mark of handling as a container")
struct FailureHandledMarkTests {
	@Test(arguments: HeapMode.allCases)
	func handledIsAContainerHoldingFalseForAFailureNobodyLookedAt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeUnhandledFailure(&runtime, "bad")
		let mark = try invokeMethod(&runtime, "handled", on: failure)
		let content = runtime.heap.decont(mark)
		#expect(mark.isContainer)
		#expect(content == .bool(false))
	}

	@Test(arguments: HeapMode.allCases)
	func assigningToTheMarkHandlesTheFailureAndAssigningAgainArmsItAgain(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeUnhandledFailure(&runtime, "bad")
		let mark = try invokeMethod(&runtime, "handled", on: failure)
		let firstFault = assignFault(&runtime, .bool(true), to: mark)
		let handled = runtime.isHandled(failure)
		let secondFault = assignFault(&runtime, .bool(false), to: mark)
		let armed = !runtime.isHandled(failure)
		#expect(firstFault == nil)
		#expect(handled)
		#expect(secondFault == nil)
		#expect(armed)
	}

	@Test(arguments: HeapMode.allCases)
	func theSameContainerComesBackEveryTimeItIsAskedFor(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeUnhandledFailure(&runtime, "bad")
		let first = try invokeMethod(&runtime, "handled", on: failure)
		let second = try invokeMethod(&runtime, "handled", on: failure)
		#expect(first == second)
	}

	@Test(arguments: HeapMode.allCases)
	func markingAFailureHandledWritesIntoTheContainerThatWasAskedFor(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeUnhandledFailure(&runtime, "bad")
		let mark = try invokeMethod(&runtime, "handled", on: failure)
		runtime.markHandled(failure)
		let content = runtime.heap.decont(mark)
		let handled = runtime.isHandled(failure)
		#expect(content == .bool(true))
		#expect(handled)
	}

	@Test(arguments: HeapMode.allCases)
	func theWordsOfAFailureThatWasHandledThroughTheContainerSayHandled(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeUnhandledFailure(&runtime, "bad")
		let mark = try invokeMethod(&runtime, "handled", on: failure)
		_ = assignFault(&runtime, .bool(true), to: mark)
		let text = try invokeMethod(&runtime, "Str", on: failure)
		let shown = textOf(&runtime, text)
		#expect(shown.hasPrefix("(HANDLED) bad"), "\(shown)")
	}

	@Test(arguments: HeapMode.allCases)
	func failingWithAFailureReturnsItAndArmsItAgain(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, Runtime.failRoutineName, argumentCount: 2)
		let failure = makeUnhandledFailure(&runtime, "bad")
		runtime.markHandled(failure)
		let outcome = runCode(&runtime, routine, [failure, .int(3)])
		let armed = !runtime.isHandled(failure)
		#expect(outcome == .value(failure))
		#expect(armed)
	}

	@Test(arguments: HeapMode.allCases)
	func failingWithATextMakesANewFailureOfThatText(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, Runtime.failRoutineName, argumentCount: 2)
		let text = rootedString(&runtime, "oops")
		let outcome = runCodeKeepingResult(&runtime, routine, [text, .int(3)])
		let report = failureReport(&runtime, outcome)
		let value = try #require(outcome.returned)
		let handled = runtime.isHandled(value)
		#expect(report?.typeName == "X::AdHoc")
		#expect(report?.message == "oops")
		#expect(!handled)
	}
}

// MARK: die

@Suite("die: what it accepts")
struct DieFormTests {
	@Test(arguments: HeapMode.allCases)
	func dieOfAnUnhandledFailureThrowsItsExceptionAndHandlesIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, "die", argumentCount: 1)
		let failure = makeUnhandledFailure(&runtime, "bad")
		let outcome = runCode(&runtime, routine, [failure])
		let fault = try #require(outcome.failure)
		let handled = runtime.isHandled(failure)
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "bad")
		#expect(handled)
	}

	@Test(arguments: HeapMode.allCases)
	func dieOfATypeObjectThatIsNoExceptionHasAnEmptyMessage(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, "die", argumentCount: 1)
		let typeObject = Value.object(runtime.core.anyObject)
		let outcome = runCode(&runtime, routine, [typeObject])
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "")
	}

	@Test(arguments: HeapMode.allCases)
	func dieOfTheTypeObjectOfAnExceptionClassSaysWhichUndefinedValueItWasGiven(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, "die", argumentCount: 1)
		let typeObject = Value.object(runtime.types.typeObject(of: .exception))
		let outcome = runCode(&runtime, routine, [typeObject])
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "Died with undefined Exception")
	}

	@Test(arguments: HeapMode.allCases)
	func dieOfNilHasAnEmptyMessage(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, "die", argumentCount: 1)
		let nilValue = runtime.nilValue
		let outcome = runCode(&runtime, routine, [nilValue])
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "")
	}

	@Test(arguments: HeapMode.allCases)
	func dieOfAnExceptionThrowsThatObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, "die", argumentCount: 1)
		let exception = runtime.makeException(.divideByZero, message: "no way")
		keepValue(&runtime, exception)
		let outcome = runCode(&runtime, routine, [exception])
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::Numeric::DivideByZero")
		#expect(fault.message == "no way")
	}

	@Test(arguments: HeapMode.allCases)
	func dieWithSeveralArgumentsJoinsThemWithoutASeparator(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, "die", argumentCount: 3)
		let first = rootedString(&runtime, "a")
		let second = rootedString(&runtime, "b")
		let outcome = runCode(&runtime, routine, [first, second, .int(42)])
		let fault = try #require(outcome.failure)
		#expect(fault.message == "ab42")
	}
}

// MARK: The routines of compiled code

@Suite("Failure: the routines compiled code calls")
struct FailureRoutineTests {
	@Test(arguments: HeapMode.allCases)
	func theRoutineOfFatalScopesThrowsAnUnhandledFailure(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, Runtime.fatalRoutineName, argumentCount: 1)
		let failure = makeUnhandledFailure(&runtime, "bad")
		let outcome = runCode(&runtime, routine, [failure])
		let fault = try #require(outcome.failure)
		let handled = runtime.isHandled(failure)
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "bad")
		#expect(handled)
	}

	@Test(arguments: HeapMode.allCases)
	func theRoutineOfFatalScopesReturnsAHandledFailureAndOtherValuesAsTheyAre(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, Runtime.fatalRoutineName, argumentCount: 1)
		let failure = makeUnhandledFailure(&runtime, "bad")
		runtime.markHandled(failure)
		let fromFailure = runCode(&runtime, routine, [failure])
		let fromNumber = runCode(&runtime, routine, [.int(5)])
		let anyObject = Value.object(runtime.core.anyObject)
		let fromType = runCode(&runtime, routine, [anyObject])
		#expect(fromFailure == .value(failure))
		#expect(fromNumber == .value(.int(5)))
		#expect(fromType == .value(anyObject))
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureMadeOfTheErrorVariableCarriesTheExceptionItHolds(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, Runtime.failureFromErrorRoutineName, argumentCount: 1)
		let exception = runtime.makeException(.adHoc, message: "old")
		keepValue(&runtime, exception)
		let container = try makeContainer(&runtime, holding: exception)
		let outcome = runCodeKeepingResult(&runtime, routine, [container])
		let report = failureReport(&runtime, outcome)
		let failure = try #require(outcome.returned)
		let carried = runtime.heap.field(failure.ref, FailureLayout.exception)
		#expect(report?.message == "old")
		#expect(carried == exception)
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureMadeOfAnEmptyErrorVariableSaysItFailed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, Runtime.failureFromErrorRoutineName, argumentCount: 1)
		let container = try makeContainer(&runtime)
		let outcome = runCodeKeepingResult(&runtime, routine, [container])
		let report = failureReport(&runtime, outcome)
		let value = try #require(outcome.returned)
		let handled = runtime.isHandled(value)
		#expect(report?.typeName == "X::AdHoc")
		#expect(report?.message == "Failed")
		#expect(!handled)
	}
}

// MARK: Clone

// `(p) -> the value the container held`, then holds p; the container is a
// capture of its own for every closure of this code.
private func assembleFreshCellBody(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "fresh cell", parameterCount: 1)
	_ = builder.captureFresh()
	let cell = builder.newRegister()
	let old = builder.newRegister()
	builder.emitLoadCapture(cell, 0)
	builder.emit(.decont, old, cell)
	builder.emit(.assign, cell, builder.parameter(0))
	builder.emit(.ret, old)
	return try assembleCode(&runtime, builder)
}

// `() -> (a, b, c)`: makes a closure of `body`, calls it with 5, clones it,
// calls the clone with 9 and the first closure with 6; the list holds the
// three answers.
private func assembleCloneRun(_ runtime: inout Runtime, body: Value) throws -> Value {
	let foundList = runtime.findRoutine("infix:<,>")
	let list = try #require(foundList, "routine infix:<,>")
	var builder = CodeBuilder(name: "clone run", parameterCount: 0)
	let bodyConstant = builder.constant(rooted: body)
	let cloneName = builder.constant(symbol: runtime.symbols.intern("clone"))
	let original = builder.newRegister()
	let copy = builder.newRegister()
	let answers = builder.newRegisters(3)
	let window = builder.newRegisters(2)
	builder.emit(.closure, original, bodyConstant)
	builder.emit(.move, window, original)
	builder.emitLoadInt(window.advanced(by: 1), 5)
	builder.emitCall(window, argumentCount: 1)
	builder.emit(.move, answers, window)
	builder.emit(.move, copy, original)
	builder.emitCallMethod(cloneName, copy, argumentCount: 1)
	builder.emit(.move, window, copy)
	builder.emitLoadInt(window.advanced(by: 1), 9)
	builder.emitCall(window, argumentCount: 1)
	builder.emit(.move, answers.advanced(by: 1), window)
	builder.emit(.move, window, original)
	builder.emitLoadInt(window.advanced(by: 1), 6)
	builder.emitCall(window, argumentCount: 1)
	builder.emit(.move, answers.advanced(by: 2), window)
	builder.emitCallNative(list, answers, argumentCount: 3)
	builder.emit(.ret, answers)
	return try assembleCode(&runtime, builder)
}

@Suite("Block.clone")
struct BlockCloneTests {
	@Test(arguments: HeapMode.allCases)
	func aCloneGetsAFreshContainerForWhatRunsOncePerClosure(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let body = try assembleFreshCellBody(&runtime)
		let owner = try assembleCloneRun(&runtime, body: body)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let list = try #require(outcome.returned, "\(outcome)")
		let first = runtime.listValue(list.ref, 0)
		let second = runtime.listValue(list.ref, 1)
		let third = runtime.listValue(list.ref, 2)
		// The first closure held nothing, and then 5. The clone starts with
		// nothing as well, not with what the first closure holds.
		#expect(first != .int(5))
		#expect(second != .int(5))
		#expect(second != .int(6))
		#expect(third == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func aCloneOfABlockIsAnotherObjectThatCallsTheSameCode(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleBinary(&runtime, .add)
		let closure = makeRootedClosure(&runtime, of: code.ref)
		let copy = try invokeMethod(&runtime, "clone", on: closure)
		let isClosure = runtime.heap.isClosure(copy)
		let outcome = runCode(&runtime, copy, [.int(2), .int(3)])
		#expect(isClosure)
		#expect(copy != closure)
		#expect(outcome == .value(.int(5)))
	}

	@Test(arguments: HeapMode.allCases)
	func cloneClosureOfTheRuntimeMakesAnotherClosureToo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleBinary(&runtime, .add)
		let closure = makeRootedClosure(&runtime, of: code.ref)
		let made = runtime.cloneClosure(closure.ref)
		let copy = keepValue(&runtime, made)
		let isClosure = runtime.heap.isClosure(copy)
		#expect(isClosure)
		#expect(copy != closure)
	}
}
