// Tests of `.resume` and of who decides that an exception can be resumed: the
// native function or method that throws declares it (`Runtime.resumable`),
// and the declaration holds only for a throw that comes straight out of a call
// from compiled code. A resumed exception goes on after the call that threw
// it; one that cannot be, and one whose handler is over, say so.
//
// The code of the tests keeps its observations in a container that the code
// makes in its register 0 and the nested code captures: a block assigns the
// exception to it, and the code after the throw sets it to 5, which shows
// that the code went on.

import RakuKitCore
import Testing

// MARK: Support

private enum BlockBody {
	/// Keeps the exception in the container and takes it.
	case record
	/// Resumes the exception.
	case resume
}

// `(exception) -> …`, a block of a handler; captures register 0 of the code
// that makes it.
private func assembleHandlerBlock(_ runtime: inout Runtime, body: BlockBody) throws -> Value {
	var builder = CodeBuilder(name: "handler block", parameterCount: 1)
	_ = builder.capture(register: Register(0))
	let cell = builder.newRegister()
	let flag = builder.newRegister()
	let window = builder.newRegister()
	switch body {
	case .record:
		builder.emitLoadCapture(cell, 0)
		builder.emit(.assign, cell, builder.parameter(0))
	case .resume:
		let name = builder.constant(symbol: runtime.symbols.intern("resume"))
		builder.emit(.move, window, builder.parameter(0))
		builder.emitCallMethod(name, window, argumentCount: 1)
	}
	builder.emitLoadBool(flag, true)
	builder.emitEndHandler(flag)
	return try assembleCode(&runtime, builder)
}

// `() -> (log, error)`: the log is register 0 and gets whatever the block
// keeps; after the protected code the code sets the log to 5, which shows
// whether it ran. The error container is the `$!` of the handler; `outerTry`
// adds a plain handler after the block for the same range.
private func assembleOwner(
	_ runtime: inout Runtime,
	block: Value,
	categories: ExceptionCategories,
	outerTry: Bool,
	protected: (inout Runtime, inout CodeBuilder, Register) throws -> Void
) throws -> Value {
	let foundList = runtime.findRoutine("infix:<,>")
	let list = try #require(foundList, "routine infix:<,>")
	var builder = CodeBuilder(name: "block owner", parameterCount: 0)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let blockConstant = builder.constant(rooted: block)
	let log = builder.newRegister()
	precondition(log.index == 0, "the block captures register 0")
	let error = builder.newRegister()
	let blockRegister = builder.newRegister()
	let window = builder.newRegisters(2)
	let marker = builder.newRegister()
	let pair = builder.newRegisters(2)
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, log, descriptor)
	builder.emit(.newScalar, error, descriptor)
	builder.emit(.closure, blockRegister, blockConstant)
	builder.bind(start)
	try protected(&runtime, &builder, window)
	builder.emitLoadInt(marker, 5)
	builder.emit(.assign, log, marker)
	builder.bind(end)
	builder.bind(target)
	builder.emit(.decont, pair, log)
	builder.emit(.decont, pair.advanced(by: 1), error)
	builder.emitCallNative(list, pair, argumentCount: 2)
	builder.emit(.ret, pair)
	builder.addBlockHandler(from: start, to: end, target: target, categories: categories, block: blockRegister, storingInto: error, group: 1)
	if outerTry {
		builder.addHandler(from: start, to: end, target: target, storingInto: error)
	}
	return try assembleCode(&runtime, builder)
}

private func ownerPair(_ runtime: inout Runtime, _ outcome: RunOutcome) throws -> (log: Value, error: Value) {
	let list = try #require(outcome.returned, "\(outcome)")
	return (runtime.listValue(list.ref, 0), runtime.listValue(list.ref, 1))
}

// Protected code that calls a native function without arguments.
private func callNative(_ native: NativeID) -> (inout Runtime, inout CodeBuilder, Register) throws -> Void {
	{ _, builder, window in
		builder.emitCallNative(native, window, argumentCount: 0)
	}
}

// A native function that throws the exception it describes, optionally after
// declaring that it can be resumed.
private func registerThrower(
	_ runtime: inout Runtime,
	_ name: String,
	_ body: @escaping (inout Runtime) -> Raise
) -> NativeID {
	runtime.registerRoutine(name) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
		throw body(&inner)
	}
}

// MARK: Who can be resumed

@Suite("Resumability declared by the thrower")
struct ThrowerResumabilityTests {
	@Test(arguments: HeapMode.allCases)
	func aNativeThatDeclaresItselfResumableIsResumedAfterItsCall(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let native = registerThrower(&runtime, "test:resumable") { $0.resumable($0.raise(.adHoc, "resumable")) }
		let block = try assembleHandlerBlock(&runtime, body: .resume)
		let owner = try assembleOwner(&runtime, block: block, categories: .catch, outerTry: false, protected: callNative(native))
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		let errorIsException = runtime.isException(pair.error)
		let depth = runtime.frameDepth
		#expect(pair.log == .int(5))
		#expect(!errorIsException)
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aNativeThatDeclaresNothingCannotBeResumed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let native = registerThrower(&runtime, "test:plain") { $0.raise(.adHoc, "plain") }
		let block = try assembleHandlerBlock(&runtime, body: .resume)
		let owner = try assembleOwner(&runtime, block: block, categories: .catch, outerTry: true, protected: callNative(native))
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		let name = runtime.typeName(of: pair.error)
		let message = runtime.exceptionMessage(of: pair.error)
		// The code after the throw did not run; the failure of `.resume` is what
		// the outer handler got.
		#expect(pair.log != .int(5))
		#expect(name == "X::AdHoc")
		#expect(message == "This exception is not resumable")
	}

	@Test(arguments: HeapMode.allCases)
	func aNewDescriptionOfAFailureCancelsTheDeclarationOfTheOldOne(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let native = registerThrower(&runtime, "test:changed its mind") { runtime in
			_ = runtime.resumable(runtime.raise(.adHoc, "first"))
			return runtime.raise(.adHoc, "second")
		}
		let block = try assembleHandlerBlock(&runtime, body: .resume)
		let owner = try assembleOwner(&runtime, block: block, categories: .catch, outerTry: true, protected: callNative(native))
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		let message = runtime.exceptionMessage(of: pair.error)
		#expect(pair.log != .int(5))
		#expect(message == "This exception is not resumable")
	}

	@Test(arguments: HeapMode.allCases)
	func theBurstOfAnUnhandledFailureThatIsUsedCanBeResumed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let exception = runtime.makeException(.adHoc, message: "foo")
		let made = runtime.makeFailure(exception)
		let failure = keepValue(&runtime, made)
		let block = try assembleHandlerBlock(&runtime, body: .resume)
		let owner = try assembleOwner(&runtime, block: block, categories: .catch, outerTry: true) { runtime, builder, window in
			let constant = builder.constant(rooted: failure)
			let name = builder.constant(symbol: runtime.symbols.intern("sink"))
			builder.emit(.loadConst, window, constant)
			builder.emitCallMethod(name, window, argumentCount: 1)
		}
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		let errorIsException = runtime.isException(pair.error)
		let handled = runtime.isHandled(failure)
		#expect(pair.log == .int(5))
		#expect(!errorIsException)
		#expect(handled)
	}

	@Test(arguments: HeapMode.allCases)
	func anExceptionIsTooLateToResumeOnceItsHandlerIsOver(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let native = registerThrower(&runtime, "test:resumable") { $0.resumable($0.raise(.adHoc, "resumable")) }
		let block = try assembleHandlerBlock(&runtime, body: .record)
		let owner = try assembleOwner(&runtime, block: block, categories: .catch, outerTry: false, protected: callNative(native))
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		let recorded = keepValue(&runtime, pair.log)
		let isException = runtime.isException(recorded)
		var message: String?
		do {
			_ = try invokeMethod(&runtime, "resume", on: recorded)
		} catch {
			message = runtime.takeFault()?.message
		}
		#expect(isException)
		#expect(message == "Too late to resume this exception")
	}

}

// MARK: The failure of a check

struct CheckWord: Sendable, CustomTestStringConvertible {
	var word: String
	var kind: String

	var testDescription: String { word }
}

private let checkWordCases = [
	CheckWord(word: "PRE", kind: "Precondition"),
	CheckWord(word: "POST", kind: "Postcondition"),
]

@Suite("The failure of a PRE or POST check")
struct PhaserCheckFailureTests {
	@Test(arguments: checkWordCases, HeapMode.allCases)
	func theFailureNamesTheCheckAndShowsItsConditionWithoutTheWhiteSpaceAround(check: CheckWord, mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, Runtime.phaserCheckRoutineName, argumentCount: 2)
		let word = rootedString(&runtime, check.word)
		let condition = rootedString(&runtime, "  $x > 0 \n")
		let outcome = runCode(&runtime, routine, [word, condition])
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::Phaser::PrePost")
		#expect(fault.message == "\(check.kind) '$x > 0' failed")
		#expect(fault.fields == [FaultField("phaser", .string(check.word)), FaultField("condition", .string("  $x > 0 \n"))])
	}

	@Test(arguments: HeapMode.allCases)
	func theFailureOfACheckCanBeResumed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let native = try routineID(&runtime, Runtime.phaserCheckRoutineName)
		let block = try assembleHandlerBlock(&runtime, body: .resume)
		let owner = try assembleOwner(&runtime, block: block, categories: .catch, outerTry: true) { runtime, builder, window in
			let word = builder.constant(string: "PRE")
			let condition = builder.constant(string: "$x")
			builder.emit(.loadConst, window, word)
			builder.emit(.loadConst, window.advanced(by: 1), condition)
			builder.emitCallNative(native, window, argumentCount: 2)
		}
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		#expect(pair.log == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func aCheckWithNothingAroundItEndsTheProgramWithItsException(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleRoutineCall(&runtime, Runtime.phaserCheckRoutineName, argumentCount: 2)
		let word = rootedString(&runtime, "POST")
		let condition = rootedString(&runtime, "$_ > 1")
		let outcome = runCode(&runtime, routine, [word, condition])
		let depth = runtime.frameDepth
		#expect(outcome.failure?.typeName == "X::Phaser::PrePost")
		#expect(depth == 0)
	}
}

private func routineID(_ runtime: inout Runtime, _ name: String) throws -> NativeID {
	let found = runtime.findRoutine(name)
	return try #require(found, "routine \(name)")
}
