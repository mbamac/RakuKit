// Tests of `Backtrace` and `Backtrace::Frame`: the raw trace of the frames
// that stand (code objects and lines, the innermost first), the words made of
// it only when somebody asks, the list of frames, the trace a thrown
// `Failure` hands to its exception, and the trace of an exception whose
// handler block is running.
//
// The code of the tests is a few routines of the source `prog.raku` that call
// each other on known lines, so that the lines of a trace can be compared.

import RakuKitCore
import Testing

// MARK: Support

// A routine of the given name that calls a closure on a line.
private func assembleCaller(_ runtime: inout Runtime, name: String, callee: Value, line: Int) throws -> Value {
	var builder = CodeBuilder(name: name, parameterCount: 0)
	builder.closureType = .sub
	builder.sourceName = "prog.raku"
	let function = builder.constant(rooted: callee)
	let window = builder.newRegister()
	builder.currentLine = line
	builder.emit(.loadConst, window, function)
	builder.emitCall(window, argumentCount: 0)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A routine of the given name that calls a native function without
// arguments on a line and returns what it gives.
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

// `outer` (line 9) calls `inner` (line 5), which calls a native function.
private func assembleTwoRoutines(_ runtime: inout Runtime, native: NativeID) throws -> Value {
	let inner = try assembleNativeCaller(&runtime, name: "inner", native: native, line: 5)
	return try assembleCaller(&runtime, name: "outer", callee: inner, line: 9)
}

private let twoFramesText = "  in sub inner at prog.raku line 5\n  in sub outer at prog.raku line 9\n"

// The native function that makes a `Backtrace` of the frames that stand,
// telling the line the topmost one is at.
private func registerTracer(_ runtime: inout Runtime) -> NativeID {
	runtime.registerRoutine("test:trace") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
		let trace = inner.rawTrace(topLine: 5)
		return inner.makeBacktrace(trace)
	}
}

private func methodResult(_ runtime: inout Runtime, _ name: String, on value: Value) throws -> Value {
	try invokeMethod(&runtime, name, on: value)
}

// The `Backtrace` a run returned, rooted.
private func tracedBacktrace(_ runtime: inout Runtime) throws -> Value {
	let tracer = registerTracer(&runtime)
	let outer = try assembleTwoRoutines(&runtime, native: tracer)
	let outcome = runCodeKeepingResult(&runtime, outer)
	return try #require(outcome.returned, "\(outcome)")
}

// MARK: The trace

@Suite("Backtrace: the frames that stand")
struct BacktraceFrameTests {
	@Test(arguments: HeapMode.allCases)
	func aBacktraceIsMadeOfTheRawTraceOfTheRunningFrames(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let backtrace = try tracedBacktrace(&runtime)
		let isBacktrace = runtime.isBacktrace(backtrace)
		let name = runtime.typeName(of: backtrace)
		#expect(isBacktrace)
		#expect(name == "Backtrace")
	}

	@Test(arguments: HeapMode.allCases)
	func theTextHasALinePerFrameInnermostFirst(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let backtrace = try tracedBacktrace(&runtime)
		let text = try methodResult(&runtime, "Str", on: backtrace)
		let full = try methodResult(&runtime, "full", on: backtrace)
		let shown = textOf(&runtime, text)
		let shownFull = textOf(&runtime, full)
		#expect(shown == twoFramesText)
		#expect(shownFull == twoFramesText)
	}

	@Test(arguments: HeapMode.allCases)
	func theListHasAFrameObjectForEveryCall(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let backtrace = try tracedBacktrace(&runtime)
		let list = try methodResult(&runtime, "list", on: backtrace)
		let frames = listElements(&runtime, list)
		#expect(frames.count == 2)
		let expected: [(name: String, line: Int64)] = [("inner", 5), ("outer", 9)]
		for (index, frame) in frames.enumerated() where index < expected.count {
			let kind = runtime.typeName(of: frame)
			let subname = try methodResult(&runtime, "subname", on: frame)
			let file = try methodResult(&runtime, "file", on: frame)
			let line = try methodResult(&runtime, "line", on: frame)
			let isRoutine = try methodResult(&runtime, "is-routine", on: frame)
			let isHidden = try methodResult(&runtime, "is-hidden", on: frame)
			let isSetting = try methodResult(&runtime, "is-setting", on: frame)
			let subnameText = textOf(&runtime, subname)
			let fileText = textOf(&runtime, file)
			#expect(kind == "Backtrace::Frame", "\(index)")
			#expect(subnameText == expected[index].name, "\(index)")
			#expect(fileText == "prog.raku", "\(index)")
			#expect(line == .int(expected[index].line), "\(index)")
			#expect(isRoutine == .bool(true), "\(index)")
			#expect(isHidden == .bool(false), "\(index)")
			#expect(isSetting == .bool(false), "\(index)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aFrameShowsItselfAsALineOfAReportWithItsLineEnd(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let backtrace = try tracedBacktrace(&runtime)
		let list = try methodResult(&runtime, "list", on: backtrace)
		let frames = listElements(&runtime, list)
		let first = try #require(frames.first)
		let text = try methodResult(&runtime, "Str", on: first)
		let shown = textOf(&runtime, text)
		#expect(shown == "  in sub inner at prog.raku line 5\n")
	}

	@Test(arguments: HeapMode.allCases)
	func theTypeObjectOfBacktraceMakesTheTraceOfTheCallsThatAreRunning(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let native = runtime.registerRoutine("test:new") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			guard let type = inner.findType(named: "Backtrace") else {
				throw inner.raise(.adHoc, "there is no Backtrace")
			}
			let typeObject = Value.object(inner.types.typeObject(of: type))
			let name = inner.symbols.intern("new")
			return try inner.callMethod(name, on: typeObject)
		}
		let outer = try assembleTwoRoutines(&runtime, native: native)
		let outcome = runCodeKeepingResult(&runtime, outer)
		let backtrace = try #require(outcome.returned, "\(outcome)")
		let isBacktrace = runtime.isBacktrace(backtrace)
		let list = try methodResult(&runtime, "list", on: backtrace)
		let frames = listElements(&runtime, list)
		let text = try methodResult(&runtime, "Str", on: backtrace)
		let shown = textOf(&runtime, text)
		#expect(isBacktrace)
		#expect(frames.count == 2)
		// The line of the topmost frame is not known to a native function.
		#expect(shown.hasSuffix("  in sub outer at prog.raku line 9\n"), "\(shown)")
	}

	@Test(arguments: HeapMode.allCases)
	func theTraceHoldsTheCodeOfTheFramesNotTheFramesThemselves(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let backtrace = try tracedBacktrace(&runtime)
		// The routines are over; what was written down is still readable.
		let depth = runtime.frameDepth
		let text = try methodResult(&runtime, "Str", on: backtrace)
		let shown = textOf(&runtime, text)
		#expect(depth == 0)
		#expect(shown == twoFramesText)
	}
}

// MARK: Exceptions and failures

// `(exception) -> exception.backtrace.Str` stored in register 0 of the code
// that makes the block, and taken.
private func assembleTraceReadingBlock(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "trace reading block", parameterCount: 1)
	_ = builder.capture(register: Register(0))
	let cell = builder.newRegister()
	let flag = builder.newRegister()
	let window = builder.newRegister()
	let backtrace = builder.constant(symbol: runtime.symbols.intern("backtrace"))
	let text = builder.constant(symbol: runtime.symbols.intern("Str"))
	builder.emitLoadCapture(cell, 0)
	builder.emit(.move, window, builder.parameter(0))
	builder.emitCallMethod(backtrace, window, argumentCount: 1)
	builder.emitCallMethod(text, window, argumentCount: 1)
	builder.emit(.assign, cell, window)
	builder.emitLoadBool(flag, true)
	builder.emitEndHandler(flag)
	return try assembleCode(&runtime, builder)
}

// A routine that dies on a line.
private func assembleDyingRoutine(_ runtime: inout Runtime, name: String, line: Int) throws -> Value {
	let die = try dieRoutine(&runtime)
	var builder = CodeBuilder(name: name, parameterCount: 0)
	builder.closureType = .sub
	builder.sourceName = "prog.raku"
	let text = builder.constant(string: "thrown")
	let window = builder.newRegister()
	builder.emit(.loadConst, window, text)
	builder.currentLine = line
	builder.emitCallNative(die, window, argumentCount: 1)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A routine `owner` that calls a closure on line 9 under a handler block and
// returns what the block left in register 0.
private func assembleBlockOwner(_ runtime: inout Runtime, block: Value, callee: Value) throws -> Value {
	var builder = CodeBuilder(name: "owner", parameterCount: 0)
	builder.closureType = .sub
	builder.sourceName = "prog.raku"
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let blockConstant = builder.constant(rooted: block)
	let calleeConstant = builder.constant(rooted: callee)
	let log = builder.newRegister()
	precondition(log.index == 0, "the block captures register 0")
	let error = builder.newRegister()
	let blockRegister = builder.newRegister()
	let window = builder.newRegister()
	let result = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, log, descriptor)
	builder.emit(.newScalar, error, descriptor)
	builder.emit(.closure, blockRegister, blockConstant)
	builder.bind(start)
	builder.emit(.loadConst, window, calleeConstant)
	builder.currentLine = 9
	builder.emitCall(window, argumentCount: 0)
	builder.bind(end)
	builder.bind(target)
	builder.emit(.decont, result, log)
	builder.emit(.ret, result)
	builder.addBlockHandler(from: start, to: end, target: target, categories: .catch, block: blockRegister, storingInto: error, group: 1)
	return try assembleCode(&runtime, builder)
}

@Suite("Backtrace: exceptions and failures")
struct BacktraceExceptionTests {
	@Test(arguments: HeapMode.allCases)
	func anExceptionThatWasNotThrownHasABacktraceWithoutFrames(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let exception = runtime.makeException(.adHoc, message: "not thrown")
		keepValue(&runtime, exception)
		let backtrace = try methodResult(&runtime, "backtrace", on: exception)
		let isBacktrace = runtime.isBacktrace(backtrace)
		let list = try methodResult(&runtime, "list", on: backtrace)
		let frames = listElements(&runtime, list)
		let text = try methodResult(&runtime, "Str", on: backtrace)
		let shown = textOf(&runtime, text)
		#expect(isBacktrace)
		#expect(frames.isEmpty)
		#expect(shown == "")
	}

	@Test(arguments: HeapMode.allCases)
	func theBacktraceOfAnExceptionInItsHandlerBlockIsTheFramesUnderTheThrow(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let thrower = try assembleDyingRoutine(&runtime, name: "thrower", line: 5)
		let block = try assembleTraceReadingBlock(&runtime)
		let owner = try assembleBlockOwner(&runtime, block: block, callee: thrower)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try #require(outcome.returned, "\(outcome)")
		let shown = textOf(&runtime, result)
		// The frame of the block is not in it; the thrower and its caller are.
		#expect(shown == "  in sub thrower at prog.raku line 5\n  in sub owner at prog.raku line 9\n")
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureThatIsUsedHandsTheTraceOfItsMakingToItsException(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let native = runtime.registerRoutine("test:make failure") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			// The exception is kept while the trace is allocated.
			let scope = inner.heap.openScope()
			defer { inner.heap.closeScope(scope) }
			let exception = inner.heap.keep(inner.makeException(.adHoc, message: "oops"))
			let trace = inner.rawTrace(topLine: 5)
			return inner.makeFailure(exception, rawTrace: trace)
		}
		let outer = try assembleTwoRoutines(&runtime, native: native)
		let outcome = runCodeKeepingResult(&runtime, outer)
		let failure = try #require(outcome.returned, "\(outcome)")
		let isFailure = runtime.isFailure(failure)
		_ = runtime.raise(failure: failure)
		let taken = runtime.takeException()
		let exception = try #require(taken)
		keepValue(&runtime, exception)
		let trace = runtime.backtrace(of: exception)
		let text = runtime.traceText(of: trace)
		let message = runtime.exceptionMessage(of: exception)
		#expect(isFailure)
		#expect(message == "oops")
		#expect(text == twoFramesText)
	}

	@Test(arguments: HeapMode.allCases)
	func theWordsOfAHandledFailureCarryTheTraceOfItsMaking(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let native = runtime.registerRoutine("test:make failure") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			let scope = inner.heap.openScope()
			defer { inner.heap.closeScope(scope) }
			let exception = inner.heap.keep(inner.makeException(.adHoc, message: "oops"))
			let trace = inner.rawTrace(topLine: 5)
			return inner.makeFailure(exception, rawTrace: trace)
		}
		let outer = try assembleTwoRoutines(&runtime, native: native)
		let outcome = runCodeKeepingResult(&runtime, outer)
		let failure = try #require(outcome.returned, "\(outcome)")
		runtime.markHandled(failure)
		let text = try methodResult(&runtime, "Str", on: failure)
		let shown = textOf(&runtime, text)
		#expect(shown == "(HANDLED) oops\n" + twoFramesText)
	}
}
