// Tests of the control exceptions `take`, `emit` and `done` throw: the classes
// a `CONTROL` block gets, the error the routines make when nothing receives
// what they throw, and what a block that only takes ordinary exceptions is
// shown.
//
// The code of the tests calls a routine inside a range with a handler block of
// the given categories. The block keeps the exception in a container that the
// code makes in its register 0.

import RakuKitCore
import Testing

// MARK: Support

// `(exception) -> …`: keeps the exception and takes it; captures register 0
// of the code that makes it.
private func assembleRecordingBlock(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "recording block", parameterCount: 1)
	_ = builder.capture(register: Register(0))
	let cell = builder.newRegister()
	let flag = builder.newRegister()
	builder.emitLoadCapture(cell, 0)
	builder.emit(.assign, cell, builder.parameter(0))
	builder.emitLoadBool(flag, true)
	builder.emitEndHandler(flag)
	return try assembleCode(&runtime, builder)
}

// `() -> recorded exception`: calls a routine with one `Int` argument inside
// a range with a handler block of the categories, and returns what the block
// kept, which is empty when the routine did not throw or nobody took it.
private func assembleCallUnderBlock(
	_ runtime: inout Runtime,
	routine: String,
	arguments: Int,
	categories: ExceptionCategories
) throws -> Value {
	let found = runtime.findRoutine(routine)
	let native = try #require(found, "routine \(routine)")
	let block = try assembleRecordingBlock(&runtime)
	var builder = CodeBuilder(name: "owner of \(routine)", parameterCount: 0)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let blockConstant = builder.constant(rooted: block)
	let log = builder.newRegister()
	precondition(log.index == 0, "the block captures register 0")
	let error = builder.newRegister()
	let blockRegister = builder.newRegister()
	let window = builder.newRegisters(max(arguments, 1))
	let result = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, log, descriptor)
	builder.emit(.newScalar, error, descriptor)
	builder.emit(.closure, blockRegister, blockConstant)
	builder.bind(start)
	var index = 0
	while index < arguments {
		builder.emitLoadInt(window.advanced(by: index), 1)
		index += 1
	}
	builder.emitCallNative(native, window, argumentCount: arguments)
	builder.bind(end)
	builder.bind(target)
	builder.emit(.decont, result, log)
	builder.emit(.ret, result)
	builder.addBlockHandler(from: start, to: end, target: target, categories: categories, block: blockRegister, storingInto: error, group: 1)
	return try assembleCode(&runtime, builder)
}

struct ControlRoutine: Sendable, CustomTestStringConvertible {
	var name: String
	var arguments: Int
	var className: String
	var message: String
	var illegal: String
	var enclosing: String

	var testDescription: String { name }
}

private let controlRoutineCases = [
	ControlRoutine(name: "emit", arguments: 1, className: "CX::Emit", message: "emit without supply or react", illegal: "emit", enclosing: "supply or react"),
	ControlRoutine(name: "done", arguments: 0, className: "CX::Done", message: "done without supply or react", illegal: "done", enclosing: "supply or react"),
	ControlRoutine(name: "take", arguments: 1, className: "CX::Take", message: "take without gather", illegal: "take", enclosing: "gather"),
]

// MARK: What a control block gets

@Suite("Control exceptions: take, emit and done")
struct ControlExceptionKindTests {
	@Test(arguments: controlRoutineCases, HeapMode.allCases)
	func aControlBlockGetsAnObjectOfTheClassOfTheRoutine(routine: ControlRoutine, mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let owner = try assembleCallUnderBlock(&runtime, routine: routine.name, arguments: routine.arguments, categories: .control)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let recorded = try #require(outcome.returned, "\(outcome)")
		let isException = runtime.isException(recorded)
		let name = runtime.typeName(of: recorded)
		#expect(isException)
		#expect(name == routine.className)
	}

	@Test(arguments: controlRoutineCases, HeapMode.allCases)
	func aBlockOfTheMatchingCategoryAloneTakesItToo(routine: ControlRoutine, mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let category: ExceptionCategories
		switch routine.name {
		case "emit":
			category = .emit
		case "done":
			category = .done
		default:
			category = .take
		}
		let owner = try assembleCallUnderBlock(&runtime, routine: routine.name, arguments: routine.arguments, categories: category)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let recorded = try #require(outcome.returned, "\(outcome)")
		let name = runtime.typeName(of: recorded)
		#expect(name == routine.className)
	}

	@Test(arguments: controlRoutineCases, HeapMode.allCases)
	func aBlockOfOrdinaryExceptionsIsShownTheErrorTheRoutineBecomes(routine: ControlRoutine, mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let owner = try assembleCallUnderBlock(&runtime, routine: routine.name, arguments: routine.arguments, categories: .catch)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let recorded = try #require(outcome.returned, "\(outcome)")
		let name = runtime.typeName(of: recorded)
		let message = runtime.exceptionMessage(of: recorded)
		#expect(name == "X::ControlFlow")
		#expect(message == routine.message)
	}

	@Test(arguments: controlRoutineCases, HeapMode.allCases)
	func withoutAnyBlockTheRoutineIsAnErrorThatSaysWhatWasMissing(routine: ControlRoutine, mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.findRoutine(routine.name)
		let native = try #require(found, "routine \(routine.name)")
		let forwarder = try assembleNativeForwarder(&runtime, native, argumentCount: routine.arguments)
		let outcome = runCode(&runtime, forwarder, Array(repeating: .int(1), count: routine.arguments))
		let fault = try #require(outcome.failure)
		let depth = runtime.frameDepth
		#expect(fault.typeName == "X::ControlFlow")
		#expect(fault.message == routine.message)
		#expect(fault.fields == [FaultField("illegal", .string(routine.illegal)), FaultField("enclosing", .string(routine.enclosing))])
		#expect(depth == 0)
	}
}
