// Tests of `Failure`, the value that carries an exception until somebody
// looks at it: how it is made, what counts as looking at it, what throws it,
// the methods it has, and the report of an error with the calls that were
// running (the trace) with its rules for hiding frames.
//
// Every test that touches the heap runs with the plain heap and with the
// stress heap. A `Failure` made here is rooted before the next call.

import RakuKitCore
import Testing

// MARK: Helpers

/// What a call of a method came to.
private enum MethodResult {
	case value(Value)
	case fault(InternalFault)
}

private func call(_ runtime: inout Runtime, _ name: String, on invocant: Value) -> MethodResult {
	let symbol = runtime.symbols.intern(name)
	do throws(Raise) {
		let value = try runtime.callMethod(symbol, on: invocant, [])
		return .value(keepValue(&runtime, value))
	} catch {
		return .fault(runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded"))
	}
}

/// A rooted unhandled `Failure` of an `X::AdHoc` with a message.
private func makeRootedFailure(_ runtime: inout Runtime, _ message: String, trace: String = "") -> Value {
	let exception = runtime.makeException(.adHoc, message: message)
	let made = runtime.makeFailure(exception, trace: trace)
	return keepValue(&runtime, made)
}

/// What `sink` of a value did: the fault, or `nil` when it did not throw.
private func sinkFault(_ runtime: inout Runtime, _ value: Value) -> InternalFault? {
	do throws(Raise) {
		try runtime.sink(value)
		return nil
	} catch {
		return runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
	}
}

private func installFailingNative(_ runtime: inout Runtime, name: String, message: String) -> NativeID {
	runtime.addMethod(name, to: .mu) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
		throw inner.raise(.adHoc, "failing native")
	}
}

// MARK: The value

@Suite("Failure: the value")
struct FailureValueTests {
	@Test(arguments: HeapMode.allCases)
	func aFailureIsUndefinedAndFalseToTheTestsTheMachineMakesInline(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeRootedFailure(&runtime, "bad")
		let isFailure = runtime.isFailure(failure)
		let defined = runtime.heap.isDefined(failure)
		let handled = runtime.isHandled(failure)
		let type = runtime.heap.typeID(of: failure)
		#expect(isFailure)
		#expect(!defined)
		#expect(!handled)
		#expect(type == .failure)
	}

	@Test(arguments: HeapMode.allCases)
	func theTypeObjectIsNoFailure(mode: HeapMode) throws {
		let runtime = try makeVMRuntime(mode)
		let typeObject = Value.object(runtime.types.typeObject(of: .failure))
		let isFailure = runtime.isFailure(typeObject)
		let notAnObject = runtime.isFailure(.int(3))
		#expect(!isFailure)
		#expect(!notAnObject)
	}

	@Test(arguments: HeapMode.allCases)
	func markHandledSetsTheFlag(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeRootedFailure(&runtime, "bad")
		runtime.markHandled(failure)
		let handled = runtime.isHandled(failure)
		#expect(handled)
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureFromADescribedFailureCarriesItsException(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let error = runtime.raise(.divideByZero, "Attempt to divide 1 by zero using div", fields: [FaultField("using", .string("div"))])
		let made = runtime.failure(error)
		let failure = keepValue(&runtime, made)
		let isFailure = runtime.isFailure(failure)
		let exception = runtime.heap.field(failure.ref, FailureLayout.exception)
		let name = runtime.typeName(of: exception)
		let message = runtime.exceptionMessage(of: exception)
		let pending = runtime.takeFault()
		#expect(isFailure)
		#expect(name == "X::Numeric::DivideByZero")
		#expect(message == "Attempt to divide 1 by zero using div")
		#expect(pending == nil)
	}
}

// MARK: Looking at a failure

@Suite("Failure: sink, throw and the methods")
struct FailureUseTests {
	@Test(arguments: HeapMode.allCases)
	func sinkThrowsAnUnhandledFailureOnceAndMarksItHandled(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeRootedFailure(&runtime, "bad")
		let first = sinkFault(&runtime, failure)
		let handled = runtime.isHandled(failure)
		let second = sinkFault(&runtime, failure)
		#expect(first?.typeName == "X::AdHoc")
		#expect(first?.message == "bad")
		#expect(handled)
		#expect(second == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func sinkLeavesOtherValuesAlone(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let text = rootedString(&runtime, "plain")
		let fromNumber = sinkFault(&runtime, .int(5))
		let fromText = sinkFault(&runtime, text)
		let anyObject = Value.object(runtime.core.anyObject)
		let fromNil = sinkFault(&runtime, anyObject)
		#expect(fromNumber == nil)
		#expect(fromText == nil)
		#expect(fromNil == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func raiseOfAFailureKeepsWhereItWasMade(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = "  in sub f at prog.raku line 1\n"
		let failure = makeRootedFailure(&runtime, "bad", trace: made)
		_ = runtime.raise(failure: failure)
		let fault = runtime.takeFault()
		let handled = runtime.isHandled(failure)
		#expect(fault?.message == "bad")
		#expect(fault?.originTrace == made)
		#expect(handled)
	}

	@Test(arguments: HeapMode.allCases)
	func theMethodsThatLookAtAFailureHandleIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		for name in ["Bool", "so", "defined"] {
			let failure = makeRootedFailure(&runtime, "bad")
			let result = call(&runtime, name, on: failure)
			let handled = runtime.isHandled(failure)
			guard case .value(let value) = result else {
				Issue.record("\(name) threw")
				continue
			}
			#expect(value == .bool(false), "\(name)")
			#expect(handled, "\(name)")
		}
		let failure = makeRootedFailure(&runtime, "bad")
		let negated = call(&runtime, "not", on: failure)
		let notHandled = runtime.isHandled(failure)
		guard case .value(let value) = negated else {
			Issue.record("not threw")
			return
		}
		#expect(value == .bool(true))
		#expect(notHandled)
	}

	@Test(arguments: HeapMode.allCases)
	func exceptionAndHandledLeaveTheFailureUnhandled(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeRootedFailure(&runtime, "bad")
		let exception = call(&runtime, "exception", on: failure)
		let handled = call(&runtime, "handled", on: failure)
		let after = runtime.isHandled(failure)
		guard case .value(let thrown) = exception, case .value(let flag) = handled else {
			Issue.record("one of the methods threw")
			return
		}
		let name = runtime.typeName(of: thrown)
		let message = runtime.exceptionMessage(of: thrown)
		// `handled` answers with a container (so that it can be assigned to).
		let content = runtime.heap.decont(flag)
		#expect(name == "X::AdHoc")
		#expect(message == "bad")
		#expect(content == .bool(false))
		#expect(!after)
	}

	@Test(arguments: ["Str", "gist", "Numeric", "Num", "Int", "list", "self", "sink"], HeapMode.allCases)
	func everyUseOfAnUnhandledFailureThrowsItsException(name: String, mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeRootedFailure(&runtime, "bad")
		let result = call(&runtime, name, on: failure)
		let handled = runtime.isHandled(failure)
		guard case .fault(let fault) = result else {
			Issue.record("\(name) did not throw")
			return
		}
		#expect(fault.typeName == "X::AdHoc", "\(name)")
		#expect(fault.message == "bad", "\(name)")
		#expect(handled, "\(name)")
	}

	@Test(arguments: HeapMode.allCases)
	func aHandledFailureGivesWhatTheLanguageGives(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeRootedFailure(&runtime, "bad")
		runtime.markHandled(failure)
		let numeric = call(&runtime, "Numeric", on: failure)
		let text = call(&runtime, "Str", on: failure)
		guard case .value(let number) = numeric, case .value(let shown) = text else {
			Issue.record("a handled failure threw")
			return
		}
		let isNaN = number.isNum && number.numValue.isNaN
		let string = textOf(&runtime, shown)
		#expect(isNaN)
		#expect(string.hasPrefix("(HANDLED) bad"), "\(string)")
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodItDoesNotHaveThrowsEvenForAHandledFailure(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = makeRootedFailure(&runtime, "bad")
		runtime.markHandled(failure)
		let result = call(&runtime, "nosuchmethod", on: failure)
		guard case .fault = result else {
			Issue.record("an unknown method of a handled failure did not throw")
			return
		}
	}

	@Test(arguments: HeapMode.allCases)
	func theOperandOfAnOperatorThatIsAnUnhandledFailureThrowsIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.findRoutine("infix:<+>")
		let routine = try #require(found)
		let forwarder = try assembleNativeForwarder(&runtime, routine, argumentCount: 2)
		let failure = makeRootedFailure(&runtime, "bad")
		let outcome = runCode(&runtime, forwarder, [failure, .int(1)])
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "bad")
	}
}

// MARK: The report of an error

@Suite("Failure: the report of an error and its trace")
struct ErrorReportTests {
	private static let lines = ["  in sub f at prog.raku line 3", "  in block <unit> at prog.raku line 6"]

	@Test func aFailureWithoutATraceIsTheMessageAlone() {
		let fault = InternalFault(code: .exception, message: "boom")
		#expect(fault.report == "boom\n")
	}

	@Test func aTraceFollowsTheMessageAndAnEmptyLineEndsIt() {
		var fault = InternalFault(code: .exception, message: "boom")
		fault.trace = ErrorReportTests.lines
		let expected = "boom\n  in sub f at prog.raku line 3\n  in block <unit> at prog.raku line 6\n\n"
		#expect(fault.report == expected)
	}

	@Test func theTraceOfTheMakingStandsInPlaceOfTheTraceOfTheThrowWhenTheyAreTheSame() {
		var fault = InternalFault(code: .exception, message: "boom")
		fault.trace = ErrorReportTests.lines
		fault.originTrace = ErrorReportTests.lines.joined(separator: "\n") + "\n"
		let expected = "boom\n  in sub f at prog.raku line 3\n  in block <unit> at prog.raku line 6\n\n"
		#expect(fault.report == expected)
	}

	@Test func whenTheFailureWasMadeElsewhereBothPlacesAreShown() {
		var fault = InternalFault(code: .exception, message: "boom")
		fault.trace = ["  in block <unit> at prog.raku line 9"]
		fault.originTrace = "  in sub f at prog.raku line 3\n  in block <unit> at prog.raku line 6\n"
		let expected = """
			boom
			  in sub f at prog.raku line 3
			  in block <unit> at prog.raku line 6

			Actually thrown at:
			  in block <unit> at prog.raku line 9


			"""
		#expect(fault.report == expected)
	}
}

// MARK: Collecting the trace

/// A routine of the given name that calls `callee` on the given line, in a
/// source called `prog.raku`.
private func assembleCaller(
	_ runtime: inout Runtime,
	name: String,
	callee: Value,
	line: Int,
	marks: RoutineMarks = []
) throws -> Value {
	var builder = CodeBuilder(name: name, parameterCount: 0)
	builder.closureType = .sub
	builder.sourceName = "prog.raku"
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

/// A routine of the given name that calls a native function that fails.
private func assembleFailingRoutine(_ runtime: inout Runtime, name: String, line: Int) throws -> Value {
	let failing = installFailingNative(&runtime, name: "testFailing\(name)", message: "failing native")
	var builder = CodeBuilder(name: name, parameterCount: 0)
	builder.closureType = .sub
	builder.sourceName = "prog.raku"
	let window = builder.newRegister()
	builder.currentLine = line
	builder.emitLoadInt(window, 0)
	builder.emitCallNative(failing, window, argumentCount: 1)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

@Suite("Failure: the trace of a failure nothing caught")
struct TraceCollectionTests {
	@Test(arguments: HeapMode.allCases)
	func everyFrameOfTheCallsIsAListedLineInnermostFirst(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let inner = try assembleFailingRoutine(&runtime, name: "inner", line: 5)
		let outer = try assembleCaller(&runtime, name: "outer", callee: inner, line: 9)
		let outcome = runCode(&runtime, outer)
		let fault = try #require(outcome.failure)
		#expect(fault.trace.count == 2, "\(fault.trace)")
		#expect(fault.trace.first == "  in sub inner at prog.raku line 5", "\(fault.trace)")
		#expect(fault.trace.last == "  in sub outer at prog.raku line 9", "\(fault.trace)")
	}

	@Test(arguments: HeapMode.allCases)
	func aFrameOfTheRuntimeItsNameStartsWithABangIsLeftOut(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let inner = try assembleFailingRoutine(&runtime, name: "inner", line: 5)
		let hidden = try assembleCaller(&runtime, name: "!helper", callee: inner, line: 7)
		let outer = try assembleCaller(&runtime, name: "outer", callee: hidden, line: 9)
		let outcome = runCode(&runtime, outer)
		let fault = try #require(outcome.failure)
		#expect(fault.trace.count == 2, "\(fault.trace)")
		#expect(!fault.trace.contains { $0.contains("helper") }, "\(fault.trace)")
	}

	@Test(arguments: HeapMode.allCases)
	func aRoutineMarkedHiddenFromTheBacktraceIsLeftOut(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let inner = try assembleFailingRoutine(&runtime, name: "inner", line: 5)
		let hidden = try assembleCaller(&runtime, name: "quiet", callee: inner, line: 7, marks: [.hiddenFromBacktrace])
		let outer = try assembleCaller(&runtime, name: "outer", callee: hidden, line: 9)
		let outcome = runCode(&runtime, outer)
		let fault = try #require(outcome.failure)
		#expect(fault.trace.count == 2, "\(fault.trace)")
		#expect(!fault.trace.contains { $0.contains("quiet") }, "\(fault.trace)")
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureThatIsCaughtHasNoTraceToReport(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let program = try assembleTryDie(&runtime)
		let outcome = runCodeKeepingResult(&runtime, program)
		let exception = try #require(outcome.returned)
		let isException = runtime.isException(exception)
		let leftover = runtime.takeFault()
		#expect(isException)
		#expect(leftover == nil)
	}
}
