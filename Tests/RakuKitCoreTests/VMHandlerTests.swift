// Tests of the handlers of the machine: the path of an exception from the
// instruction that fails to the handler that takes it, with the frames in
// between, nested ranges, failures of native functions, handlers below a
// native frame, and the exception as a root of the collector.
//
// A handler is data of the code: a range of instructions, a target and the
// register of the container that receives the exception (`$!` of a `try`).

import RakuKitCore
import Testing

// `try { try { die "first" }; die "second" }`, with both exceptions returned
// in a list: the first from the inner range, the second from the outer one.
//
// The code the inner handler continues at lies inside the outer range, but
// outside the inner one.
private func assembleNestedTry(_ runtime: inout Runtime) throws -> Value {
	let die = try dieRoutine(&runtime)
	let found = runtime.findRoutine("infix:<,>")
	let list = try #require(found, "routine infix:<,>")
	var builder = CodeBuilder(name: "nested try", parameterCount: 0)
	let first = builder.constant(string: "first")
	let second = builder.constant(string: "second")
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let innerError = builder.newRegister()
	let outerError = builder.newRegister()
	let window = builder.newRegisters(2)
	let outerStart = builder.newLabel()
	let innerStart = builder.newLabel()
	let innerEnd = builder.newLabel()
	let innerTarget = builder.newLabel()
	let outerEnd = builder.newLabel()
	let outerTarget = builder.newLabel()
	builder.emit(.newScalar, innerError, descriptor)
	builder.emit(.newScalar, outerError, descriptor)
	builder.bind(outerStart)
	builder.bind(innerStart)
	builder.emit(.loadConst, window, first)
	builder.emitCallNative(die, window, argumentCount: 1)
	builder.bind(innerEnd)
	builder.bind(innerTarget)
	builder.emit(.loadConst, window, second)
	builder.emitCallNative(die, window, argumentCount: 1)
	builder.bind(outerEnd)
	builder.bind(outerTarget)
	builder.emit(.decont, window, innerError)
	builder.emit(.decont, window.advanced(by: 1), outerError)
	builder.emitCallNative(list, window, argumentCount: 2)
	builder.emit(.ret, window)
	// The inner range is added first: handlers are tried in that order.
	builder.addHandler(from: innerStart, to: innerEnd, target: innerTarget, storingInto: innerError)
	builder.addHandler(from: outerStart, to: outerEnd, target: outerTarget, storingInto: outerError)
	return try assembleCode(&runtime, builder)
}

// `try { callee() }` where the callee first sets up a handler of its own that
// does not cover the call: the instruction the callee waits in lies outside
// its range, so the exception passes it.
private func assembleCalleeWithAnotherRange(_ runtime: inout Runtime, callee: Value) throws -> Value {
	var builder = CodeBuilder(name: "uncovered call", parameterCount: 0)
	let function = builder.constant(rooted: callee)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let error = builder.newRegister()
	let window = builder.newRegister()
	let other = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, error, descriptor)
	builder.bind(start)
	builder.emitLoadInt(other, 1)
	builder.bind(end)
	builder.emit(.loadConst, window, function)
	builder.emitCall(window, argumentCount: 0)
	builder.emit(.ret, window)
	builder.bind(target)
	builder.emitLoadInt(other, 99)
	builder.emit(.ret, other)
	builder.addHandler(from: start, to: end, target: target, storingInto: error)
	return try assembleCode(&runtime, builder)
}

// `(n) -> n` after n turns, each of which throws and catches one exception.
private func assembleCatchingLoop(_ runtime: inout Runtime) throws -> Value {
	let die = try dieRoutine(&runtime)
	var builder = CodeBuilder(name: "catching loop", parameterCount: 1)
	let text = builder.constant(string: "x")
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let error = builder.newRegister()
	let counter = builder.newRegister()
	let window = builder.newRegister()
	let loop = builder.newLabel()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, error, descriptor)
	builder.emitLoadInt(counter, 0)
	builder.bind(loop)
	builder.bind(start)
	builder.emit(.loadConst, window, text)
	builder.emitCallNative(die, window, argumentCount: 1)
	builder.bind(end)
	builder.bind(target)
	builder.emit(.addImm, counter, counter, immediate: 1)
	builder.emitJump(.jumpIfLt, counter, builder.parameter(0), to: loop)
	builder.emit(.ret, counter)
	builder.addHandler(from: start, to: end, target: target, storingInto: error)
	return try assembleCode(&runtime, builder)
}

// `try { die "x" }; try { die($!) }`, with both `$!` returned in a list.
private func assembleRethrow(_ runtime: inout Runtime, usingMethod: Bool = false) throws -> Value {
	let die = try dieRoutine(&runtime)
	let found = runtime.findRoutine("infix:<,>")
	let list = try #require(found, "routine infix:<,>")
	var builder = CodeBuilder(name: "rethrow", parameterCount: 0)
	let text = builder.constant(string: "x")
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let firstError = builder.newRegister()
	let secondError = builder.newRegister()
	let window = builder.newRegisters(2)
	let firstStart = builder.newLabel()
	let firstEnd = builder.newLabel()
	let secondStart = builder.newLabel()
	let secondEnd = builder.newLabel()
	let done = builder.newLabel()
	builder.emit(.newScalar, firstError, descriptor)
	builder.emit(.newScalar, secondError, descriptor)
	builder.bind(firstStart)
	builder.emit(.loadConst, window, text)
	builder.currentLine = 3
	builder.emitCallNative(die, window, argumentCount: 1)
	builder.bind(firstEnd)
	builder.bind(secondStart)
	builder.currentLine = 4
	if usingMethod {
		let method = builder.constant(symbol: runtime.symbols.intern("rethrow"))
		builder.emit(.decont, window, firstError)
		builder.emitCallMethod(method, window, argumentCount: 1)
	} else {
		// The container itself is the argument; `die` reads the exception out of it.
		builder.emit(.move, window, firstError)
		builder.emitCallNative(die, window, argumentCount: 1)
	}
	builder.bind(secondEnd)
	builder.bind(done)
	builder.emit(.decont, window, firstError)
	builder.emit(.decont, window.advanced(by: 1), secondError)
	builder.emitCallNative(list, window, argumentCount: 2)
	builder.emit(.ret, window)
	builder.addHandler(from: firstStart, to: firstEnd, target: secondStart, storingInto: firstError)
	builder.addHandler(from: secondStart, to: secondEnd, target: done, storingInto: secondError)
	return try assembleCode(&runtime, builder)
}

enum NativeThrow: Sendable, CustomTestStringConvertible {
	case raiseClass
	case failCode
	case newClass

	var testDescription: String {
		switch self {
		case .raiseClass: return "raise with a class"
		case .failCode: return "fail with a code"
		case .newClass: return "raise with a class nobody defined"
		}
	}

	var expectedClass: String {
		switch self {
		case .raiseClass: return "X::Numeric::DivideByZero"
		case .failCode: return "X::Method::NotFound"
		case .newClass: return "X::Brand::New"
		}
	}
}

@Suite("VM exception handlers")
struct VMHandlerTests {
	// MARK: The handler table

	@Test func handlersAreTheRangesTheBuilderWasGiven() throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleTryDie(&runtime)
		let handlers = runtime.heap.handlers(of: code.ref)
		// 0 newScalar, 1 loadConst, 2 callNative, 3 loadInt, 4 ret, 5 decont, 6 ret
		let expected = HandlerInfo(start: 1, end: 3, target: 5, categories: .`catch`, register: 0, action: .unwindAndStore)
		#expect(handlers == [expected])
	}

	@Test func nestedHandlersKeepTheOrderTheyWereAdded() throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleNestedTry(&runtime)
		let handlers = runtime.heap.handlers(of: code.ref)
		let inner = HandlerInfo(start: 2, end: 4, target: 4, categories: .`catch`, register: 0, action: .unwindAndStore)
		let outer = HandlerInfo(start: 2, end: 6, target: 6, categories: .`catch`, register: 1, action: .unwindAndStore)
		#expect(handlers == [inner, outer])
	}

	@Test func codeWithoutHandlersHasNone() throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleThrower(&runtime, message: "x")
		let handlers = runtime.heap.handlers(of: code.ref)
		#expect(handlers.isEmpty)
	}

	// MARK: Catching

	@Test(arguments: HeapMode.allCases)
	func errorInTheRangeIsStoredAndTheTargetRuns(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTryDie(&runtime, [.text("boom")], line: 7)
		let outcome = runCodeKeepingResult(&runtime, code)
		let exception = try #require(outcome.returned)
		let isException = runtime.isException(exception)
		let name = runtime.typeName(of: exception)
		let message = runtime.exceptionMessage(of: exception)
		let frame = runtime.heap.field(exception.ref, ExceptionLayout.frame)
		let line = runtime.heap.field(exception.ref, ExceptionLayout.line)
		let pending = runtime.takeFault()
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(isException)
		#expect(name == "X::AdHoc")
		#expect(message == "boom")
		// The field holds what the throwing frame was running, not its depth.
		#expect(frame == code)
		#expect(line == .int(7))
		#expect(pending == nil)
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func theExceptionIsTheObjectDieWasGiven(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTryDie(&runtime, [.integer(42)])
		let outcome = runCodeKeepingResult(&runtime, code)
		let exception = try #require(outcome.returned)
		let payload = runtime.heap.field(exception.ref, ExceptionLayout.payload)
		let message = runtime.exceptionMessage(of: exception)
		#expect(payload == .int(42))
		#expect(message == "42")
	}

	@Test(arguments: HeapMode.allCases)
	func errorOutsideTheRangeReachesTheCaller(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let thrower = try assembleThrower(&runtime, message: "boom")
		let outcome = runCode(&runtime, thrower)
		let fault = try #require(outcome.failure)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(fault.code == .exception)
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "boom")
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test func rangeThatDoesNotFailLetsTheCodeRunOn() throws {
		var runtime = try makeVMRuntime(.plain)
		let found = runtime.findRoutine("infix:<+>")
		let plus = try #require(found)
		let protected = try assembleTryNative(&runtime, plus, argumentCount: 2)
		let outcome = runCode(&runtime, protected, [.int(2), .int(3)])
		#expect(outcome == .value(.int(5)))
	}

	@Test(arguments: HeapMode.allCases)
	func errorInACalledFrameIsCaughtByTheCaller(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let thrower = try assembleThrower(&runtime, message: "deep", line: 20)
		let caller = try assembleTryCall(&runtime, callee: thrower)
		let outcome = runCodeKeepingResult(&runtime, caller)
		let exception = try #require(outcome.returned)
		let message = runtime.exceptionMessage(of: exception)
		// Where the exception was thrown, not where it was caught.
		let frame = runtime.heap.field(exception.ref, ExceptionLayout.frame)
		let line = runtime.heap.field(exception.ref, ExceptionLayout.line)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(message == "deep")
		#expect(frame == thrower)
		#expect(line == .int(20))
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func errorTwoFramesDeeperIsCaughtByTheOuterFrame(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let thrower = try assembleThrower(&runtime, message: "deeper")
		let relay = try assembleCalleeWithAnotherRange(&runtime, callee: thrower)
		let caller = try assembleTryCall(&runtime, callee: relay)
		let outcome = runCodeKeepingResult(&runtime, caller)
		// The relay's handler does not cover its call, so it would have
		// returned 99; the exception went on to the frame that does.
		let exception = try #require(outcome.returned)
		let message = runtime.exceptionMessage(of: exception)
		let frame = runtime.heap.field(exception.ref, ExceptionLayout.frame)
		#expect(message == "deeper")
		#expect(frame == thrower)
	}

	@Test(arguments: HeapMode.allCases)
	func theInnerHandlerTakesWhatItCoversAndTheOuterOneTheRest(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleNestedTry(&runtime)
		let outcome = runCodeKeepingResult(&runtime, code)
		let list = try #require(outcome.returned)
		let count = runtime.heap.listCount(list.ref)
		let innerValue = runtime.listValue(list.ref, 0)
		let outerValue = runtime.listValue(list.ref, 1)
		let innerMessage = runtime.exceptionMessage(of: innerValue)
		let outerMessage = runtime.exceptionMessage(of: outerValue)
		#expect(count == 2)
		#expect(innerMessage == "first")
		#expect(outerMessage == "second")
	}

	@Test(arguments: HeapMode.allCases, [NativeThrow.raiseClass, .failCode, .newClass])
	func errorOfANativeFunctionIsCaughtAsItsClass(mode: HeapMode, kind: NativeThrow) throws {
		var runtime = try makeVMRuntime(mode)
		let thrower = runtime.registerRoutine("test:throw") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			switch kind {
			case .raiseClass:
				throw inner.raise(.divideByZero, "Attempt to divide 1 by zero using div")
			case .failCode:
				throw inner.fail(.methodNotFound, "No such method 'x' for invocant of type 'Int'")
			case .newClass:
				throw inner.raise(ExceptionName("X::Brand::New"), "new class")
			}
		}
		let code = try assembleTryNative(&runtime, thrower, argumentCount: 0)
		let outcome = runCodeKeepingResult(&runtime, code)
		let exception = try #require(outcome.returned)
		let isException = runtime.isException(exception)
		let name = runtime.typeName(of: exception)
		let type = runtime.heap.typeID(of: exception)
		let isSubtype = runtime.types.isSubtype(type, of: .exception)
		#expect(isException)
		#expect(name == kind.expectedClass)
		#expect(isSubtype)
	}

	@Test(arguments: HeapMode.allCases)
	func aClassNobodyDefinedIsDefinedBelowException(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let before = runtime.findType(named: "X::Brand::New")
		let thrower = runtime.registerRoutine("test:throw") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			throw inner.raise(ExceptionName("X::Brand::New"), "new class")
		}
		let code = try assembleTryNative(&runtime, thrower, argumentCount: 0)
		_ = runCodeKeepingResult(&runtime, code)
		let after = runtime.findType(named: "X::Brand::New")
		let type = try #require(after)
		let parents = runtime.types.parents(of: type)
		#expect(before == nil)
		#expect(parents == [.exception])
	}

	@Test(arguments: HeapMode.allCases)
	func handlerBelowANativeFrameTakesTheError(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		// A native function that calls the block it is given.
		let callback = runtime.registerRoutine("test:callback") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			return try inner.call(arguments[0])
		}
		let thrower = try assembleThrower(&runtime, message: "through native", line: 5)
		let protected = try assembleTryNative(&runtime, callback, argumentCount: 1)
		let outcome = runCodeKeepingResult(&runtime, protected, [thrower])
		let exception = try #require(outcome.returned)
		let message = runtime.exceptionMessage(of: exception)
		let frame = runtime.heap.field(exception.ref, ExceptionLayout.frame)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		let pending = runtime.takeFault()
		#expect(message == "through native")
		#expect(frame == thrower)
		#expect(depth == 0)
		#expect(top == 0)
		#expect(pending == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func errorThroughANativeFrameWithoutHandlerReachesTheHost(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let callback = runtime.registerRoutine("test:callback") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			return try inner.call(arguments[0])
		}
		let thrower = try assembleThrower(&runtime, message: "through native")
		let forwarder = try assembleNativeForwarder(&runtime, callback, argumentCount: 1)
		let outcome = runCode(&runtime, forwarder, [thrower])
		let fault = try #require(outcome.failure)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "through native")
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func nativeFunctionThatSwallowsTheErrorLeavesNothingPending(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let swallow = runtime.registerRoutine("test:swallow") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			do throws(Raise) {
				_ = try inner.call(arguments[0])
				return .int(0)
			} catch {
				let fault = inner.takeFault()
				return .int(fault == nil ? -1 : 1)
			}
		}
		let thrower = try assembleThrower(&runtime, message: "swallowed")
		let forwarder = try assembleNativeForwarder(&runtime, swallow, argumentCount: 1)
		let outcome = runCode(&runtime, forwarder, [thrower])
		let pending = runtime.takeFault()
		#expect(outcome == .value(.int(1)))
		#expect(pending == nil)
	}

	@Test func handlerOfAnotherCategoryLeavesAnOrdinaryExceptionAlone() throws {
		var runtime = try makeVMRuntime(.plain)
		let die = try dieRoutine(&runtime)
		var builder = CodeBuilder(name: "control only", parameterCount: 0)
		let text = builder.constant(string: "boom")
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
		let error = builder.newRegister()
		let window = builder.newRegister()
		let start = builder.newLabel()
		let end = builder.newLabel()
		let target = builder.newLabel()
		builder.emit(.newScalar, error, descriptor)
		builder.bind(start)
		builder.emit(.loadConst, window, text)
		builder.emitCallNative(die, window, argumentCount: 1)
		builder.bind(end)
		builder.emit(.ret, window)
		builder.bind(target)
		builder.emit(.ret, error)
		builder.addHandler(from: start, to: end, target: target, categories: .next, storingInto: error)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		let fault = try #require(outcome.failure)
		#expect(fault.message == "boom")
	}

	// MARK: Rethrowing

	@Test(arguments: HeapMode.allCases)
	func dieOfAnExceptionThrowsTheSameObjectFromTheNewPlace(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRethrow(&runtime)
		let outcome = runCodeKeepingResult(&runtime, code)
		let list = try #require(outcome.returned)
		let first = runtime.listValue(list.ref, 0)
		let second = runtime.listValue(list.ref, 1)
		let line = runtime.heap.field(second.ref, ExceptionLayout.line)
		let message = runtime.exceptionMessage(of: second)
		#expect(first == second)
		// A new throw: the origin is the place of the second `die`.
		#expect(line == .int(4))
		#expect(message == "x")
	}

	@Test(arguments: HeapMode.allCases)
	func rethrowThrowsTheSameObjectAndKeepsItsOrigin(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRethrow(&runtime, usingMethod: true)
		let outcome = runCodeKeepingResult(&runtime, code)
		let list = try #require(outcome.returned)
		let first = runtime.listValue(list.ref, 0)
		let second = runtime.listValue(list.ref, 1)
		let line = runtime.heap.field(second.ref, ExceptionLayout.line)
		let message = runtime.exceptionMessage(of: second)
		#expect(first == second)
		#expect(line == .int(3))
		#expect(message == "x")
	}

	// MARK: Roots

	@Test(arguments: HeapMode.allCases)
	func theExceptionSurvivesACollectionAfterTheCatch(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let collect = runtime.registerRoutine("test:collect") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			inner.heap.collect()
			inner.heap.collect()
			return inner.nilValue
		}
		let code = try assembleTryDie(&runtime, [.text("kept")], afterCatch: collect)
		let outcome = runCodeKeepingResult(&runtime, code)
		let exception = try #require(outcome.returned)
		let alive = runtime.heap.isLiveObject(exception.ref)
		let message = runtime.exceptionMessage(of: exception)
		#expect(alive)
		#expect(message == "kept")
	}

	@Test(arguments: HeapMode.allCases)
	func exceptionsThrownAndCaughtOverAndOverLeaveNothingBehind(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleCatchingLoop(&runtime)
		let turns = mode.isStress ? 300 : 50_000
		let rootsBefore = runtime.heap.permanentRootCount
		let outcome = runCode(&runtime, code, [.int(Int64(turns))])
		let rootsAfter = runtime.heap.permanentRootCount
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		let pending = runtime.takeFault()
		#expect(outcome == .value(.int(Int64(turns))))
		#expect(rootsAfter == rootsBefore)
		#expect(depth == 0)
		#expect(top == 0)
		#expect(pending == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureCarriesTheLineOfTheInstructionThatFailed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let thrower = try assembleThrower(&runtime, message: "lined", line: 33)
		let outcome = runCode(&runtime, thrower)
		let fault = try #require(outcome.failure)
		#expect(fault.line == 33)
	}
}
