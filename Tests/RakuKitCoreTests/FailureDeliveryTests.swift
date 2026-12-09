// A native function that throws with `asFailure`: the loop of the machine
// makes a `Failure` of the error, with the trace of the frames that stand,
// and goes on after the call. Called from Swift with no loop, the throw is
// left pending for `takeFailure`. Also what `assertionCallerLocation` answers
// for the nesting of routines a test module is called from, and the values
// made for operators.
//
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

/// A native function without arguments that throws a described failure with
/// `asFailure`.
private func installAsFailureNative(_ runtime: inout Runtime, name: String) -> NativeID {
	runtime.addMethod(name, to: .mu) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
		throw inner.asFailure(inner.raise(.divideByZero, "Attempt to divide 7 by zero using test"))
	}
}

/// A routine named `name` of the source `prog.raku` that calls a native
/// function on a line, then returns what the call left in its register.
private func assembleNativeCaller(_ runtime: inout Runtime, name: String, native: NativeID, line: Int) throws -> Value {
	var builder = CodeBuilder(name: name, parameterCount: 0)
	builder.closureType = .sub
	builder.sourceName = "prog.raku"
	let window = builder.newRegister()
	builder.currentLine = line
	builder.emitCallNative(native, window, argumentCount: 0)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

/// A routine named `name` of the source `source` that calls `callee` on a
/// line, with the marks it is given.
private func assembleCallerOf(
	_ runtime: inout Runtime, name: String, source: String = "prog.raku", callee: Value, line: Int,
	marks: RoutineMarks = []
) throws -> Value {
	var builder = CodeBuilder(name: name, parameterCount: 0)
	builder.closureType = .sub
	builder.sourceName = source
	builder.marks = marks
	let function = builder.constant(rooted: callee)
	let window = builder.newRegister()
	builder.currentLine = line
	builder.emit(.loadConst, window, function)
	builder.emitCall(window, argumentCount: 0)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

private func traceText(_ runtime: inout Runtime, _ failure: Value) -> String {
	let trace = runtime.heap.field(failure.ref, FailureLayout.trace)
	// The trace is a list of pairs (code, line), put into words on demand.
	return runtime.traceText(of: trace)
}

// MARK: Failures from native functions

@Suite("asFailure: the loop makes the Failure")
struct AsFailureTests {
	@Test(arguments: HeapMode.allCases)
	func theResultOfTheCallIsAFailureAndTheCodeAfterItRuns(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let native = installAsFailureNative(&runtime, name: "testAsFailure")
		var builder = CodeBuilder(name: "unit", parameterCount: 0)
		builder.sourceName = "prog.raku"
		let window = builder.newRegister()
		let after = builder.newRegister()
		builder.currentLine = 3
		builder.emitCallNative(native, window, argumentCount: 0)
		builder.currentLine = 4
		builder.emitLoadInt(after, 99)
		builder.emit(.ret, window)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCodeKeepingResult(&runtime, code)
		let result = try #require(outcome.returned)
		let isFailure = runtime.isFailure(result)
		let leftover = runtime.takeFault()
		let pending = runtime.failureIsPending
		#expect(isFailure)
		#expect(leftover == nil)
		#expect(!pending)
	}

	@Test(arguments: HeapMode.allCases)
	func theFailureCarriesTheFramesThatStandWithTheirLines(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let native = installAsFailureNative(&runtime, name: "testAsFailure")
		let inner = try assembleNativeCaller(&runtime, name: "inner", native: native, line: 4)
		let outer = try assembleCallerOf(&runtime, name: "outer", callee: inner, line: 9)
		let outcome = runCodeKeepingResult(&runtime, outer)
		let result = try #require(outcome.returned)
		let isFailure = runtime.isFailure(result)
		let trace = traceText(&runtime, result)
		#expect(isFailure)
		#expect(trace.contains("  in sub inner at prog.raku line 4"), "\(trace)")
		#expect(trace.contains("  in sub outer at prog.raku line 9"), "\(trace)")
	}

	@Test(arguments: HeapMode.allCases)
	func aRemainderByZeroInARoutineHasTheTraceOfThatRoutine(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "inner", parameterCount: 0)
		builder.closureType = .sub
		builder.sourceName = "prog.raku"
		let result = builder.newRegister()
		let zero = builder.newRegister()
		builder.currentLine = 2
		builder.emitLoadInt(result, 7)
		builder.emitLoadInt(zero, 0)
		builder.currentLine = 3
		builder.emit(.mod, result, result, zero)
		builder.emit(.ret, result)
		let inner = makeRootedClosure(&runtime, of: try assembleCode(&runtime, builder).ref)
		let outer = try assembleCallerOf(&runtime, name: "outer", callee: inner, line: 8)
		let outcome = runCodeKeepingResult(&runtime, outer)
		let value = try #require(outcome.returned)
		let isFailure = runtime.isFailure(value)
		let trace = traceText(&runtime, value)
		#expect(isFailure)
		#expect(trace.contains("  in sub inner at prog.raku line 3"), "\(trace)")
		#expect(trace.contains("  in sub outer at prog.raku line 8"), "\(trace)")
	}

	@Test(arguments: HeapMode.allCases)
	func calledFromSwiftWithoutALoopTheThrowIsPendingUntilTaken(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let native = installAsFailureNative(&runtime, name: "testAsFailure")
		let function = runtime.natives.function(native)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let first = runtime.heap.protect(.int(0))
		let block = Arguments(base: runtime.heap.scopedRootPointer(first), count: 0)
		do throws(Raise) {
			_ = try function(&runtime, block)
			Issue.record("the native function did not throw")
		} catch {
			let flagged = runtime.failureIsPending
			let taken = runtime.takeFailure()
			let again = runtime.takeFailure()
			let failure = try #require(taken)
			keepValue(&runtime, failure)
			let isFailure = runtime.isFailure(failure)
			let exception = runtime.heap.field(failure.ref, FailureLayout.exception)
			let name = runtime.typeName(of: exception)
			#expect(flagged)
			#expect(isFailure)
			#expect(name == "X::Numeric::DivideByZero")
			#expect(again == nil)
		}
	}

	@Test(arguments: HeapMode.allCases)
	func anOrdinaryRaiseIsNoFailureToTake(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		_ = runtime.raise(.adHoc, "plain")
		let flagged = runtime.failureIsPending
		let taken = runtime.takeFailure()
		let fault = runtime.takeFault()
		#expect(!flagged)
		#expect(taken == nil)
		#expect(fault?.message == "plain")
	}
}

// MARK: Where a test was written

private final class LocationBox: @unchecked Sendable {
	var location: (file: String, line: Int?)?
	var asked = 0
}

/// Builds `proclaim` (in `Test.rakumod`, on line 5 asks for the place) and
/// returns it, with the box the answer goes to.
private func assembleProclaim(_ runtime: inout Runtime, _ box: LocationBox) throws -> Value {
	let ask = runtime.addMethod("testAskLocation", to: .mu) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
		box.asked += 1
		box.location = inner.assertionCallerLocation()
		return Value.int(0)
	}
	var builder = CodeBuilder(name: "proclaim", parameterCount: 0)
	builder.closureType = .sub
	builder.sourceName = "Test.rakumod"
	let window = builder.newRegister()
	builder.currentLine = 5
	builder.emitCallNative(ask, window, argumentCount: 0)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

struct AssertionLocationCase: Sendable, CustomTestStringConvertible {
	let name: String
	/// The routines between the program and `proclaim`, outermost first: the
	/// line on which each of them makes its call, and whether it is marked as
	/// a test assertion. The program calls the outermost one on line 50.
	let callLines: [Int]
	let marked: [Bool]
	/// The line the answer is expected to name.
	let line: Int

	var testDescription: String { name }
}

private let assertionLocationCases: [AssertionLocationCase] = [
	// A helper that is not marked: the line inside the helper that asks.
	AssertionLocationCase(name: "unmarked helper", callLines: [20], marked: [false], line: 20),
	// A marked helper: the line it was called from.
	AssertionLocationCase(name: "marked helper", callLines: [20], marked: [true], line: 50),
	// A marked helper called from one that is not marked: a line in the one that is not.
	AssertionLocationCase(name: "marked in unmarked", callLines: [33, 20], marked: [false, true], line: 33),
	// Both marked: the call of the outermost.
	AssertionLocationCase(name: "marked in marked", callLines: [33, 20], marked: [true, true], line: 50),
	// A marked helper that calls one that is not marked: the call of the marked one.
	AssertionLocationCase(name: "unmarked in marked", callLines: [33, 20], marked: [true, false], line: 50),
]

@Suite("callframe-of-assertion: where the test was written")
struct AssertionLocationTests {
	@Test(arguments: assertionLocationCases, HeapMode.allCases)
	func theLocationFollowsTheMarksOfTheRoutines(testCase: AssertionLocationCase, mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let box = LocationBox()
		var callee = try assembleProclaim(&runtime, box)
		// From the innermost routine outwards: each calls the one built before it.
		var index = testCase.callLines.count - 1
		while index >= 0 {
			let marks: RoutineMarks = testCase.marked[index] ? [.testAssertion] : []
			callee = try assembleCallerOf(&runtime, name: "helper\(index)", callee: callee, line: testCase.callLines[index], marks: marks)
			index -= 1
		}
		let program = try assembleCallerOf(&runtime, name: "program", callee: callee, line: 50)
		_ = runCode(&runtime, program)
		let location = try #require(box.location, "no answer for \(testCase.name)")
		#expect(location.file == "prog.raku")
		#expect(location.line == testCase.line, "\(testCase.name): \(String(describing: location.line))")
	}
}

// MARK: Operators as values

@Suite("operatorValue: an operator as a routine")
struct OperatorValueTests {
	@Test(arguments: HeapMode.allCases)
	func anInfixOperatorIsCalledWithTwoArguments(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.operatorValue(named: "infix:<+>")
		let value = try #require(found)
		let outcome = runCode(&runtime, value, [.int(2), .int(3)])
		#expect(outcome == .value(.int(5)))
	}

	@Test(arguments: HeapMode.allCases)
	func theSameOperatorGivesTheSameObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = runtime.operatorValue(named: "infix:<+>")
		runtime.heap.collect()
		let second = runtime.operatorValue(named: "infix:<+>")
		#expect(first != nil)
		#expect(first == second)
	}

	@Test(arguments: HeapMode.allCases)
	func aPrefixOperatorTakesOneArgument(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.operatorValue(named: "prefix:<->")
		let value = try #require(found)
		let outcome = runCode(&runtime, value, [.int(4)])
		#expect(outcome == .value(.int(-4)))
	}

	@Test(arguments: ["say", "nosuchroutine", "infix:<nosuchoperator>", "term:<x>"], HeapMode.allCases)
	func whatIsNoOperatorOfTheRuntimeHasNoValue(name: String, mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.operatorValue(named: name)
		#expect(found == nil, "\(name)")
	}
}
