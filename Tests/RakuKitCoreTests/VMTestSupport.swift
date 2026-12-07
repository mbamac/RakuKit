// Shared helpers of the bytecode and virtual machine tests: runtimes with a
// small task, assembling and running code, builders of the usual one-
// instruction blocks and recorders for native functions.
//
// `Runtime` is non-copyable, so every helper takes it as `inout` and every
// value a test wants to examine is computed into a local before an
// expectation looks at it.

import RakuKitCore
import Testing

/// The ten comparisons fused with a jump, in the order of their opcodes.
let fusedJumpOpcodes: [Opcode] = [
	.jumpIfEq, .jumpIfNe, .jumpIfLt, .jumpIfNotLt, .jumpIfLe,
	.jumpIfNotLe, .jumpIfGt, .jumpIfNotGt, .jumpIfGe, .jumpIfNotGe,
]

/// What running code produced: a value, or the failure that ended it.
enum RunOutcome: Equatable {
	case value(Value)
	case fault(InternalFault)

	/// The returned value, `nil` after a failure.
	var returned: Value? {
		if case .value(let value) = self {
			return value
		}
		return nil
	}

	/// The failure, `nil` after a normal return.
	var failure: InternalFault? {
		if case .fault(let fault) = self {
			return fault
		}
		return nil
	}
}

/// What a test expects of a run: a value, or a failure of a given kind.
enum ExpectedResult: Sendable, Equatable {
	case value(Value)
	/// A big `Int` (outside 64 bits), given as decimal text: it is a heap
	/// object, so it cannot be written as a `Value` literal.
	case bigInt(String)
	case fault(InternalFault.Code)
	/// A `Failure` that is returned, not thrown, with an exception of this class.
	case failure(String)

	/// Compares an outcome with the expectation. A big `Int` is compared by
	/// its form (a heap object, never an immediate value) and its decimal
	/// text, read from the heap before anything else is allocated.
	func matches(_ outcome: RunOutcome, _ runtime: borrowing Runtime) -> Bool {
		switch (self, outcome) {
		case (.failure(let className), .value(let actual)):
			guard runtime.isFailure(actual) else {
				return false
			}
			return runtime.typeName(of: runtime.heap.field(actual.ref, FailureLayout.exception)) == className
		case (.value(let expected), .value(let actual)):
			return expected == actual
		case (.bigInt(let text), .value(let actual)):
			return runtime.heap.isBigInt(actual) && runtime.heap.intDecimalString(actual) == text
		case (.fault(let expected), .fault(let actual)):
			return expected == actual.code
		default:
			return false
		}
	}
}

/// How two numbers relate; `unordered` is a comparison with a NaN.
enum OrderKind: Sendable {
	case less
	case equal
	case greater
	case unordered
}

/// Collects what native functions of a test observe. A class, because the
/// closures of the natives outlive the call that registers them.
final class CallLog: @unchecked Sendable {
	var numbers: [Int] = []
	var references: [ObjRef] = []
	var flags: [Bool] = []
	var faults: [InternalFault] = []
	var texts: [String] = []
}

/// A short name of a scalar value, for the names of parameterized cases.
func describeScalar(_ value: Value) -> String {
	if value.isInt {
		return "Int(\(value.intValue))"
	}
	if value.isNum {
		return "Num(\(value.numValue))"
	}
	if value.isBool {
		return "Bool(\(value.boolValue))"
	}
	return "\(value.tag)"
}

// MARK: Runtimes

/// A runtime with small reservations, so that tests running in parallel do
/// not reserve gigabytes each.
///
/// - Parameters:
///   - mode: The heap mode.
///   - registers: Capacity of the register segment of the task.
///   - frames: Capacity of the frame stack of the task.
///   - safepointInterval: Number of calls and backward jumps between safepoints.
///   - backtrackEntries: Capacity of the backtracking stack of regexes, in entries.
func makeVMRuntime(
	_ mode: HeapMode,
	registers: Int = 1 << 16,
	frames: Int = 1 << 12,
	safepointInterval: Int = 4096,
	backtrackEntries: Int = 1 << 14
) throws -> Runtime {
	var task = TaskConfiguration()
	task.registerCapacity = registers
	task.frameCapacity = frames
	task.safepointInterval = safepointInterval
	task.backtrackCapacity = backtrackEntries
	return try Runtime(configuration: mode.configuration, task: task)
}

// MARK: Assembling and running

/// Finishes a builder and roots the code object for the rest of the test.
func assembleCode(_ runtime: inout Runtime, _ builder: CodeBuilder) throws -> Value {
	let code = try builder.finish(&runtime)
	keepAlive(&runtime.heap, code)
	return .object(code)
}

/// Calls code and turns the end of the run into a value of `RunOutcome`.
func runCode(_ runtime: inout Runtime, _ code: Value, _ arguments: [Value] = []) -> RunOutcome {
	do throws(Raise) {
		let value = try runtime.call(code, arguments)
		return .value(value)
	} catch {
		let fault = runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
		return .fault(fault)
	}
}

/// Calls code like `runCode` and roots what it returned for the rest of the
/// test.
///
/// A run returns its result unrooted. A test that looks at the result only
/// after further runs must keep it alive itself: under collection on every
/// allocation the next run frees it.
func runCodeKeepingResult(_ runtime: inout Runtime, _ code: Value, _ arguments: [Value] = []) -> RunOutcome {
	let outcome = runCode(&runtime, code, arguments)
	if let value = outcome.returned, value.holdsReference {
		_ = runtime.heap.addPermanentRoot(value)
	}
	return outcome
}

/// The text a run returned, `nil` when it failed or did not return a string.
func resultString(_ outcome: RunOutcome, _ runtime: inout Runtime) -> String? {
	guard let value = outcome.returned else {
		return nil
	}
	let content = runtime.heap.decont(value)
	guard runtime.heap.isStr(content) else {
		return nil
	}
	return runtime.heap.string(of: content)
}

/// The class and the message of the exception inside a `Failure` that a run
/// returned, `nil` when the run failed or returned anything else.
func failureReport(_ runtime: inout Runtime, _ outcome: RunOutcome) -> (typeName: String, message: String)? {
	guard let value = outcome.returned, runtime.isFailure(value) else {
		return nil
	}
	let exception = runtime.heap.field(value.ref, FailureLayout.exception)
	return (runtime.typeName(of: exception), runtime.exceptionMessage(of: exception))
}

/// A string object that stays alive for the rest of the test.
func rootedString(_ runtime: inout Runtime, _ text: String) -> Value {
	let value = runtime.heap.makeStr(text)
	keepAlive(&runtime.heap, value.ref)
	return value
}

/// A `Scalar` of the default descriptor, rooted, optionally holding a value.
func makeContainer(_ runtime: inout Runtime, holding content: Value? = nil) throws -> Value {
	let descriptor = runtime.core.defaultDescriptor
	let scalar = runtime.makeScalar(descriptor: descriptor)
	_ = runtime.heap.addPermanentRoot(scalar)
	if let content {
		try runtime.assign(content, to: scalar)
	}
	return scalar
}

/// An instance of a user-defined type, rooted.
func makeInstance(_ runtime: inout Runtime, of type: TypeID) -> Value {
	let ref = runtime.heap.allocate(type: type, fieldCount: 1)
	keepAlive(&runtime.heap, ref)
	return .object(ref)
}

// MARK: Small blocks

/// `(a, b) -> a <op> b`.
func assembleBinary(_ runtime: inout Runtime, _ opcode: Opcode) throws -> Value {
	var builder = CodeBuilder(name: "binary", parameterCount: 2)
	let result = builder.newRegister()
	builder.emit(opcode, result, builder.parameter(0), builder.parameter(1))
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

/// `(a) -> <op> a` for the instructions that take two registers.
func assembleUnary(_ runtime: inout Runtime, _ opcode: Opcode) throws -> Value {
	var builder = CodeBuilder(name: "unary", parameterCount: 1)
	let result = builder.newRegister()
	builder.emit(opcode, result, builder.parameter(0))
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

/// `(a) -> a <op> immediate` for `addImm`, `mulImm` and `modImm`.
func assembleImmediate(_ runtime: inout Runtime, _ opcode: Opcode, immediate: Int) throws -> Value {
	var builder = CodeBuilder(name: "immediate", parameterCount: 1)
	let result = builder.newRegister()
	builder.emit(opcode, result, builder.parameter(0), immediate: immediate)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

/// `(a, b) -> True` when the fused comparison jumps, `False` when it falls
/// through.
func assembleBranch(_ runtime: inout Runtime, _ opcode: Opcode) throws -> Value {
	var builder = CodeBuilder(name: "branch", parameterCount: 2)
	let result = builder.newRegister()
	let taken = builder.newLabel()
	builder.emitJump(opcode, builder.parameter(0), builder.parameter(1), to: taken)
	builder.emitLoadBool(result, false)
	builder.emit(.ret, result)
	builder.bind(taken)
	builder.emitLoadBool(result, true)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

/// `(a) -> 1` when `jumpIfTrue` or `jumpIfFalse` jumps, `0` when it does not.
func assembleTruthBranch(_ runtime: inout Runtime, _ opcode: Opcode) throws -> Value {
	var builder = CodeBuilder(name: "truth", parameterCount: 1)
	let result = builder.newRegister()
	let taken = builder.newLabel()
	builder.emitJump(opcode, builder.parameter(0), to: taken)
	builder.emitLoadInt(result, 0)
	builder.emit(.ret, result)
	builder.bind(taken)
	builder.emitLoadInt(result, 1)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

/// `(a, b, …) -> routine(a, b, …)`: calls a built-in routine by its name.
func assembleRoutineCall(_ runtime: inout Runtime, _ name: String, argumentCount: Int) throws -> Value {
	let found = runtime.findRoutine(name)
	let native = try #require(found, "routine \(name)")
	var builder = CodeBuilder(name: name, parameterCount: argumentCount)
	let window = builder.newRegisters(max(argumentCount, 1))
	var index = 0
	while index < argumentCount {
		builder.emit(.move, window.advanced(by: index), builder.parameter(index))
		index += 1
	}
	builder.emitCallNative(native, window, argumentCount: argumentCount)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}
