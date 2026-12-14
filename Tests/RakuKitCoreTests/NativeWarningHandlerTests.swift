// Tests of the warnings a native function gives in the middle of its work
// (`Runtime.warn`): a range with a `quietly` handler ends the warning, a range
// with a block handler (`CONTROL`) has its block called with the `CX::Warn`,
// and with no handler the text goes to the standard error. Where the frame is
// inside a range is known only by the mark register (`HandlerInfo.mark`) for
// the frame that made the native call, so these tests build the ranges the way
// the generator does: the mark is put into its register at the entry and taken
// out behind the range.
//
// Only the public interface is used. The runtime here has no library, so the
// native functions are registered by the tests.

import RakuKitCore
import Testing

// MARK: Support

private enum BlockBody {
	/// Resumes the exception: the native function goes on.
	case resume
	/// Takes the exception without resuming it: the scope ends.
	case take
	/// Ends without taking it: the next handler is asked.
	case decline
}

private enum RangeHandler {
	case quietly
	case block(Value)
}

// A native function `() -> 7` that warns and then notes that it went on.
private func registerWarner(_ runtime: inout Runtime, _ name: String, message: String, _ progress: CallLog) -> NativeID {
	runtime.registerRoutine(name) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
		try inner.warn(message)
		progress.texts.append("\(name) went on")
		return .int(7)
	}
}

// A native function `(exception) -> 0` that notes the class and the message of
// the exception a block was called with.
private func registerRecorder(_ runtime: inout Runtime, _ seen: CallLog) -> NativeID {
	runtime.registerRoutine("test:record") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
		let exception = inner.heap.decont(arguments[0])
		seen.texts.append("\(inner.typeName(of: exception)): \(inner.exceptionMessage(of: exception))")
		return .int(0)
	}
}

// `(exception) -> …`, the block of a handler: notes its argument, then does
// what `body` says.
private func assembleWarnBlock(_ runtime: inout Runtime, body: BlockBody, recorder: NativeID) throws -> Value {
	var builder = CodeBuilder(name: "warning block", parameterCount: 1)
	let window = builder.newRegister()
	let flag = builder.newRegister()
	builder.emit(.move, window, builder.parameter(0))
	builder.emitCallNative(recorder, window, argumentCount: 1)
	switch body {
	case .resume:
		let name = builder.constant(symbol: runtime.symbols.intern("resume"))
		builder.emit(.move, window, builder.parameter(0))
		builder.emitCallMethod(name, window, argumentCount: 1)
		builder.emitLoadBool(flag, true)
	case .take:
		builder.emitLoadBool(flag, true)
	case .decline:
		builder.emitLoadBool(flag, false)
	}
	builder.emitEndHandler(flag)
	return try assembleCode(&runtime, builder)
}

// `() -> what the native function gave`, or -2 when a block took the warning
// and the frame went on at the target. The handlers are listed innermost
// first. With `setsMark` the code puts the mark of warning scopes into a
// register at the entry of the range and takes it out behind the range, as the
// generator does; without it the handlers carry no mark. `after` is called
// both behind the range and at the target, outside of the range.
private func assembleOwner(
	_ runtime: inout Runtime,
	native: NativeID,
	handlers: [RangeHandler],
	setsMark: Bool,
	after: NativeID? = nil
) throws -> Value {
	var builder = CodeBuilder(name: "warning owner", parameterCount: 0)
	let result = builder.newRegister()
	let window = builder.newRegister()
	let markRegister = builder.newRegister()
	var blockRegisters: [Register] = []
	for case .block(let block) in handlers {
		let constant = builder.constant(rooted: block)
		let register = builder.newRegister()
		builder.emit(.closure, register, constant)
		blockRegisters.append(register)
	}
	let markConstant = builder.constant(rooted: runtime.warningScopeMark)
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emitLoadInt(result, -1)
	if setsMark {
		builder.emit(.loadConst, markRegister, markConstant)
	}
	builder.bind(start)
	builder.emitCallNative(native, window, argumentCount: 0)
	builder.emit(.move, result, window)
	builder.bind(end)
	if setsMark {
		builder.emit(.loadNil, markRegister)
	}
	if let after {
		builder.emitCallNative(after, window, argumentCount: 0)
	}
	builder.emit(.ret, result)
	builder.bind(target)
	if let after {
		builder.emitCallNative(after, window, argumentCount: 0)
	}
	builder.emitLoadInt(result, -2)
	builder.emit(.ret, result)
	let mark: Register? = setsMark ? markRegister : nil
	var nextBlock = 0
	for handler in handlers {
		switch handler {
		case .quietly:
			builder.addResumeHandler(from: start, to: end, categories: .warn, mark: mark)
		case .block:
			builder.addBlockHandler(
				from: start,
				to: end,
				target: target,
				categories: .warn,
				block: blockRegisters[nextBlock],
				mark: mark
			)
			nextBlock += 1
		}
	}
	return try assembleCode(&runtime, builder)
}

// Routes the standard error of the runtime into a log.
private func captureErrors(_ runtime: inout Runtime, _ errors: CallLog) {
	runtime.outputHandler = { channel, text in
		if channel == .standardError {
			errors.texts.append(text)
		}
	}
}

@Suite("Warnings of native code")
struct NativeWarningHandlerTests {
	// MARK: Without a handler

	@Test(arguments: HeapMode.allCases)
	func aWarningOutsideOfAnyFrameGoesToTheStandardError(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		captureErrors(&runtime, errors)
		try runtime.warn("alone")
		#expect(errors.texts == ["alone\n"])
	}

	@Test(arguments: HeapMode.allCases)
	func aWarningWithNoHandlerIsWrittenAndTheNativeFunctionGoesOn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		let progress = CallLog()
		captureErrors(&runtime, errors)
		let native = registerWarner(&runtime, "test:warner", message: "careful", progress)
		let owner = try assembleOwner(&runtime, native: native, handlers: [], setsMark: false)
		let outcome = runCode(&runtime, owner)
		#expect(outcome == .value(.int(7)))
		#expect(errors.texts == ["careful\n"])
		#expect(progress.texts == ["test:warner went on"])
	}

	// MARK: quietly

	@Test(arguments: HeapMode.allCases)
	func aMarkedQuietlyRangeEndsAWarningOfTheFrameThatMadeTheCall(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		let progress = CallLog()
		captureErrors(&runtime, errors)
		let native = registerWarner(&runtime, "test:warner", message: "silenced", progress)
		let owner = try assembleOwner(&runtime, native: native, handlers: [.quietly], setsMark: true)
		let outcome = runCode(&runtime, owner)
		// The native function went on, with the answer it would have given
		// without the warning, and nothing was written.
		#expect(outcome == .value(.int(7)))
		#expect(errors.texts.isEmpty)
		#expect(progress.texts == ["test:warner went on"])
	}

	@Test(arguments: HeapMode.allCases)
	func theWarningIsWrittenAgainWhenTheMarkHasBeenTakenOut(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		let progress = CallLog()
		captureErrors(&runtime, errors)
		let inside = registerWarner(&runtime, "test:inside", message: "inside", progress)
		let outside = registerWarner(&runtime, "test:outside", message: "outside", progress)
		let owner = try assembleOwner(&runtime, native: inside, handlers: [.quietly], setsMark: true, after: outside)
		let outcome = runCode(&runtime, owner)
		#expect(outcome == .value(.int(7)))
		// The call behind the range is not covered: the register has the
		// mark no more.
		#expect(errors.texts == ["outside\n"])
	}

	@Test(arguments: HeapMode.allCases)
	func aHandlerBuiltWithoutAMarkIsNotFoundForTheFrameThatMadeTheCall(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		let progress = CallLog()
		captureErrors(&runtime, errors)
		let native = registerWarner(&runtime, "test:warner", message: "unmarked", progress)
		let owner = try assembleOwner(&runtime, native: native, handlers: [.quietly], setsMark: false)
		let outcome = runCode(&runtime, owner)
		// Where the frame is cannot be told without the mark, so the handler
		// is not in force for the native call; this is the limit a hand-made
		// handler has.
		#expect(outcome == .value(.int(7)))
		#expect(errors.texts == ["unmarked\n"])
	}

	@Test(arguments: HeapMode.allCases)
	func aMarkInTheRegisterWithoutAMarkedHandlerSilencesNothing(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		let progress = CallLog()
		captureErrors(&runtime, errors)
		let native = registerWarner(&runtime, "test:warner", message: "no handler", progress)
		// The code puts the mark into a register, but no handler names it.
		let owner = try assembleOwner(&runtime, native: native, handlers: [], setsMark: true)
		let outcome = runCode(&runtime, owner)
		#expect(outcome == .value(.int(7)))
		#expect(errors.texts == ["no handler\n"])
	}

	// MARK: A block of the program

	@Test(arguments: HeapMode.allCases)
	func aBlockHandlerIsCalledWithTheWarningAndResumingGoesOn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		let progress = CallLog()
		let seen = CallLog()
		captureErrors(&runtime, errors)
		let recorder = registerRecorder(&runtime, seen)
		let block = try assembleWarnBlock(&runtime, body: .resume, recorder: recorder)
		let native = registerWarner(&runtime, "test:warner", message: "look here", progress)
		let owner = try assembleOwner(&runtime, native: native, handlers: [.block(block)], setsMark: true)
		let outcome = runCode(&runtime, owner)
		#expect(outcome == .value(.int(7)))
		#expect(seen.texts == ["CX::Warn: look here"])
		#expect(errors.texts.isEmpty)
		#expect(progress.texts == ["test:warner went on"])
		let depth = runtime.frameDepth
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aBlockThatTakesTheWarningEndsTheNativeFunctionAndTheScope(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		let progress = CallLog()
		let seen = CallLog()
		captureErrors(&runtime, errors)
		let recorder = registerRecorder(&runtime, seen)
		let block = try assembleWarnBlock(&runtime, body: .take, recorder: recorder)
		let native = registerWarner(&runtime, "test:warner", message: "enough", progress)
		let owner = try assembleOwner(&runtime, native: native, handlers: [.block(block)], setsMark: true)
		let outcome = runCode(&runtime, owner)
		// The frame went on at the target of the handler, and the native
		// function did not get past its warning.
		#expect(outcome == .value(.int(-2)))
		#expect(seen.texts == ["CX::Warn: enough"])
		#expect(progress.texts.isEmpty)
		#expect(errors.texts.isEmpty)
		let depth = runtime.frameDepth
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func theMarkIsGoneWhenABlockHasTakenTheWarningAndTheFrameGoesOnOutsideOfTheRange(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		let progress = CallLog()
		let seen = CallLog()
		captureErrors(&runtime, errors)
		let recorder = registerRecorder(&runtime, seen)
		let block = try assembleWarnBlock(&runtime, body: .take, recorder: recorder)
		let inside = registerWarner(&runtime, "test:inside", message: "inside", progress)
		let outside = registerWarner(&runtime, "test:outside", message: "outside", progress)
		let owner = try assembleOwner(&runtime, native: inside, handlers: [.block(block)], setsMark: true, after: outside)
		let outcome = runCode(&runtime, owner)
		#expect(outcome == .value(.int(-2)))
		// The second warning is given at the target, where the range is
		// over: the block is not called again and the text is written.
		#expect(seen.texts == ["CX::Warn: inside"])
		#expect(errors.texts == ["outside\n"])
	}

	@Test(arguments: HeapMode.allCases)
	func aBlockThatDeclinesLeavesTheWarningToTheNextHandlerAndFinallyToTheStandardError(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		let progress = CallLog()
		let seen = CallLog()
		captureErrors(&runtime, errors)
		let recorder = registerRecorder(&runtime, seen)
		let block = try assembleWarnBlock(&runtime, body: .decline, recorder: recorder)
		let native = registerWarner(&runtime, "test:warner", message: "declined", progress)
		let owner = try assembleOwner(&runtime, native: native, handlers: [.block(block)], setsMark: true)
		let outcome = runCode(&runtime, owner)
		#expect(outcome == .value(.int(7)))
		#expect(seen.texts == ["CX::Warn: declined"])
		#expect(errors.texts == ["declined\n"])
		#expect(progress.texts == ["test:warner went on"])
	}

	@Test(arguments: HeapMode.allCases)
	func aDeclinedWarningIsOfferedToTheHandlerBehindTheBlock(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		let progress = CallLog()
		let seen = CallLog()
		captureErrors(&runtime, errors)
		let recorder = registerRecorder(&runtime, seen)
		let declining = try assembleWarnBlock(&runtime, body: .decline, recorder: recorder)
		let resuming = try assembleWarnBlock(&runtime, body: .resume, recorder: recorder)
		let native = registerWarner(&runtime, "test:warner", message: "passed on", progress)
		let handlers: [RangeHandler] = [.block(declining), .block(resuming)]
		let owner = try assembleOwner(&runtime, native: native, handlers: handlers, setsMark: true)
		let outcome = runCode(&runtime, owner)
		#expect(outcome == .value(.int(7)))
		#expect(seen.texts == ["CX::Warn: passed on", "CX::Warn: passed on"])
		#expect(errors.texts.isEmpty)
		#expect(progress.texts == ["test:warner went on"])
	}

	@Test(arguments: HeapMode.allCases)
	func aQuietlyBehindADecliningBlockStillEndsTheWarning(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		let progress = CallLog()
		let seen = CallLog()
		captureErrors(&runtime, errors)
		let recorder = registerRecorder(&runtime, seen)
		let declining = try assembleWarnBlock(&runtime, body: .decline, recorder: recorder)
		let native = registerWarner(&runtime, "test:warner", message: "hushed", progress)
		let owner = try assembleOwner(&runtime, native: native, handlers: [.block(declining), .quietly], setsMark: true)
		let outcome = runCode(&runtime, owner)
		#expect(outcome == .value(.int(7)))
		#expect(seen.texts == ["CX::Warn: hushed"])
		#expect(errors.texts.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func eachWarningOfALoopOfCallsIsOfferedOnItsOwn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let errors = CallLog()
		let progress = CallLog()
		let seen = CallLog()
		captureErrors(&runtime, errors)
		let recorder = registerRecorder(&runtime, seen)
		let block = try assembleWarnBlock(&runtime, body: .resume, recorder: recorder)
		let native = registerWarner(&runtime, "test:warner", message: "again", progress)
		let owner = try assembleOwner(&runtime, native: native, handlers: [.block(block)], setsMark: true)
		for _ in 0 ..< 3 {
			let outcome = runCode(&runtime, owner)
			#expect(outcome == .value(.int(7)))
		}
		#expect(seen.texts.count == 3)
		#expect(errors.texts.isEmpty)
	}

	// MARK: The interface of the builder

	@Test func aHandlerHasNoMarkRegisterUnlessItIsGivenOne() throws {
		var runtime = try makeVMRuntime(.plain)
		let native = registerWarner(&runtime, "test:warner", message: "m", CallLog())
		let recorder = registerRecorder(&runtime, CallLog())
		let block = try assembleWarnBlock(&runtime, body: .resume, recorder: recorder)
		let plain = try assembleOwner(&runtime, native: native, handlers: [.quietly, .block(block)], setsMark: false)
		let marked = try assembleOwner(&runtime, native: native, handlers: [.quietly, .block(block)], setsMark: true)
		let plainHandlers = runtime.heap.handlers(of: plain.ref)
		let markedHandlers = runtime.heap.handlers(of: marked.ref)
		#expect(plainHandlers.count == 2)
		#expect(plainHandlers.allSatisfy { $0.mark == HandlerInfo.noRegister })
		#expect(markedHandlers.count == 2)
		#expect(markedHandlers.allSatisfy { $0.mark != HandlerInfo.noRegister })
		// Both handlers of one range name the same register.
		#expect(markedHandlers[0].mark == markedHandlers[1].mark)
	}

	@Test func theMarkOfWarningScopesIsAnObjectNothingElseEquals() throws {
		let runtime = try makeVMRuntime(.plain)
		let mark = runtime.warningScopeMark
		#expect(mark.holdsReference)
		#expect(mark != .int(0))
		#expect(mark == runtime.warningScopeMark)
	}
}
