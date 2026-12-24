// Tests of the wrappers of routines, built by hand from bytecode: the order of
// a stack of wrappers, taking them off, a wrapper put on twice, a built-in
// routine and a candidate of a `multi` whose choice is remembered.
//
// The expectations are the rules of the language written out by hand. The
// routine under test returns 1; a wrapper returns what going on gave times 10
// plus its own digit, so that the digits of a result, read from left to right,
// are the routine and then the wrappers from the inside out. Every test runs
// with the plain heap and with the stress heap, which collects before every
// allocation.

import RakuKitCore
import Testing

// MARK: Helpers

// A routine of one parameter that returns `digit`.
private func makePlain(_ runtime: inout Runtime, _ type: TypeID = .any, digit: Int64) throws -> Value {
	var builder = CodeBuilder(name: "routine \(digit)", parameterCount: 1)
	builder.bindsSignature = true
	builder.declareParameter(0, name: "$x", type: type)
	let result = builder.newRegister()
	builder.emitLoadInt(result, digit)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A wrapper: calls what is next and returns that times 10 plus `digit`.
private func makeWrapper(_ runtime: inout Runtime, digit: Int) throws -> Value {
	let found = runtime.findRoutine(Runtime.redispatchRoutineName)
	let native = try #require(found)
	var builder = CodeBuilder(name: "wrapper \(digit)", parameterCount: 2)
	builder.bindsSignature = true
	builder.declareParameter(0, name: "$x", type: .any)
	var record = ParameterInfo(name: "", type: .any)
	record.kind = .arguments
	record.isOptional = true
	builder.declareParameter(1, record)
	let result = builder.newRegister()
	let window = builder.newRegister()
	builder.emitLoadInt(window, RedispatchWord.callsame.rawValue)
	builder.emitCallNative(native, window, argumentCount: 1)
	builder.emitCall(window, argumentCount: 0)
	builder.emit(.mulImm, result, window, immediate: 10)
	builder.emit(.addImm, result, result, immediate: digit)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// Wraps and keeps the handle alive for the rest of the test.
private func wrapped(_ runtime: inout Runtime, _ routine: Value, with wrapper: Value) throws -> Value {
	let handle = try runtime.wrap(routine, with: wrapper)
	return keepValue(&runtime, handle)
}

private func takeOff(_ runtime: inout Runtime, _ handle: Value) throws -> Bool {
	try runtime.restoreWrap(handle)
}

private func result(_ runtime: inout Runtime, _ routine: Value) -> RunOutcome {
	runCode(&runtime, routine, [.int(5)])
}

private func faultName(_ runtime: inout Runtime, _ body: (inout Runtime) throws(Raise) -> Void) -> String? {
	do throws(Raise) {
		try body(&runtime)
		return nil
	} catch {
		return runtime.takeFault()?.typeName
	}
}

// MARK: Stack

@Suite("Wrappers of a routine")
struct WrapStackTests {
	@Test(arguments: HeapMode.allCases)
	func theLastWrapperRunsFirst(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try makePlain(&runtime, digit: 1)
		let first = try makeWrapper(&runtime, digit: 2)
		let second = try makeWrapper(&runtime, digit: 3)
		let before = runtime.isWrapped(routine)
		_ = try wrapped(&runtime, routine, with: first)
		_ = try wrapped(&runtime, routine, with: second)
		let after = runtime.isWrapped(routine)
		let outcome = result(&runtime, routine)
		#expect(!before)
		#expect(after)
		#expect(outcome == .value(.int(123)))
	}

	@Test(arguments: HeapMode.allCases)
	func aWrapperInTheMiddleComesOff(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try makePlain(&runtime, digit: 1)
		let a = try makeWrapper(&runtime, digit: 2)
		let b = try makeWrapper(&runtime, digit: 3)
		let c = try makeWrapper(&runtime, digit: 4)
		let handleA = try wrapped(&runtime, routine, with: a)
		let handleB = try wrapped(&runtime, routine, with: b)
		let handleC = try wrapped(&runtime, routine, with: c)
		let all = result(&runtime, routine)
		let tookB = try takeOff(&runtime, handleB)
		let withoutB = result(&runtime, routine)
		let tookBAgain = try takeOff(&runtime, handleB)
		let tookC = try takeOff(&runtime, handleC)
		let tookA = try takeOff(&runtime, handleA)
		let none = result(&runtime, routine)
		let stillWrapped = runtime.isWrapped(routine)
		#expect(all == .value(.int(1234)))
		#expect(tookB)
		#expect(withoutB == .value(.int(124)))
		#expect(!tookBAgain)
		#expect(tookC)
		#expect(tookA)
		#expect(none == .value(.int(1)))
		#expect(!stillWrapped)
	}

	@Test(arguments: HeapMode.allCases)
	func theSameWrapperTwiceComesOffOneAtATime(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try makePlain(&runtime, digit: 1)
		let wrapper = try makeWrapper(&runtime, digit: 2)
		let first = try wrapped(&runtime, routine, with: wrapper)
		let second = try wrapped(&runtime, routine, with: wrapper)
		let twice = result(&runtime, routine)
		_ = try takeOff(&runtime, second)
		let once = result(&runtime, routine)
		_ = try takeOff(&runtime, first)
		let none = result(&runtime, routine)
		#expect(twice == .value(.int(122)))
		#expect(once == .value(.int(12)))
		#expect(none == .value(.int(1)))
	}

	@Test(arguments: HeapMode.allCases)
	func aRoutineCanBeWrappedAgainAfterItWasBare(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try makePlain(&runtime, digit: 1)
		let wrapper = try makeWrapper(&runtime, digit: 2)
		let first = try wrapped(&runtime, routine, with: wrapper)
		_ = try takeOff(&runtime, first)
		_ = try wrapped(&runtime, routine, with: wrapper)
		let outcome = result(&runtime, routine)
		#expect(outcome == .value(.int(12)))
	}
}

// MARK: Built-in routines

@Suite("Wrapping a built-in routine")
struct WrapBuiltinTests {
	@Test(arguments: HeapMode.allCases)
	func aCallByTheNumberOfTheFunctionRunsTheWrappers(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		runtime.registerRoutine("test digit one") { _, _ in Value.int(1) }
		let call = try assembleRoutineCall(&runtime, "test digit one", argumentCount: 1)
		let found = runtime.routineValue(named: "test digit one")
		let value = keepValue(&runtime, try #require(found))
		let wrapper = try makeWrapper(&runtime, digit: 2)
		let before = runCode(&runtime, call, [.int(5)])
		let handle = try wrapped(&runtime, value, with: wrapper)
		let direct = runCode(&runtime, call, [.int(5)])
		let throughValue = result(&runtime, value)
		_ = try takeOff(&runtime, handle)
		let after = runCode(&runtime, call, [.int(5)])
		#expect(before == .value(.int(1)))
		#expect(direct == .value(.int(12)))
		#expect(throughValue == .value(.int(12)))
		#expect(after == .value(.int(1)))
	}
}

// MARK: Multi

@Suite("Wrapping the candidates of a multi")
struct WrapMultiTests {
	@Test(arguments: HeapMode.allCases)
	func aRememberedCandidateRunsItsWrapper(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let ofInt = try makePlain(&runtime, .int, digit: 1)
		let ofStr = try makePlain(&runtime, .str, digit: 9)
		let dispatcher = runtime.makeDispatcher(name: "f")
		keepAlive(&runtime.heap, dispatcher.ref)
		try runtime.addCandidate(ofInt, to: dispatcher)
		try runtime.addCandidate(ofStr, to: dispatcher)
		let wrapper = try makeWrapper(&runtime, digit: 2)
		let first = result(&runtime, dispatcher)
		let second = result(&runtime, dispatcher)
		let handle = try wrapped(&runtime, ofInt, with: wrapper)
		let while_ = result(&runtime, dispatcher)
		_ = try takeOff(&runtime, handle)
		let after = result(&runtime, dispatcher)
		#expect(first == .value(.int(1)))
		#expect(second == .value(.int(1)))
		#expect(while_ == .value(.int(12)))
		#expect(after == .value(.int(1)))
	}

	@Test(arguments: HeapMode.allCases)
	func aWrappedDispatcherRunsTheWrapperAroundTheChoice(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let ofInt = try makePlain(&runtime, .int, digit: 1)
		let dispatcher = runtime.makeDispatcher(name: "f")
		keepAlive(&runtime.heap, dispatcher.ref)
		try runtime.addCandidate(ofInt, to: dispatcher)
		let wrapper = try makeWrapper(&runtime, digit: 2)
		let handle = try wrapped(&runtime, dispatcher, with: wrapper)
		let while_ = result(&runtime, dispatcher)
		_ = try takeOff(&runtime, handle)
		let after = result(&runtime, dispatcher)
		#expect(while_ == .value(.int(12)))
		#expect(after == .value(.int(1)))
	}
}

// MARK: Refusals

@Suite("Wrappings that are refused")
struct WrapRefusalTests {
	@Test(arguments: HeapMode.allCases)
	func whatIsNoHandleAndWhatCannotBeCalledAreRefused(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try makePlain(&runtime, digit: 1)
		let noHandle = faultName(&runtime) { (runtime: inout Runtime) throws(Raise) -> Void in
			_ = try runtime.restoreWrap(.int(5))
		}
		let noCode = faultName(&runtime) { (runtime: inout Runtime) throws(Raise) -> Void in
			_ = try runtime.wrap(routine, with: .int(5))
		}
		let stillBare = runtime.isWrapped(routine)
		let ofNumber = runtime.isWrapped(.int(5))
		#expect(noHandle == "X::Routine::Unwrap")
		#expect(noCode == "X::TypeCheck::Binding::Parameter")
		#expect(!stillBare)
		#expect(!ofNumber)
	}
}
