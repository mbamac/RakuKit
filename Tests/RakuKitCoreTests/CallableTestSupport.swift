// Helpers shared by the tests of closures, exception handlers, `multi`
// dispatch, positional objects and the queue of `END` blocks: forwarding
// blocks, a `try` around a call, and small wrappers that turn the end of a
// throwing operation into a value a test can look at.
//
// As everywhere in these tests, `Runtime` is non-copyable: helpers take it as
// `inout`, and a value an expectation looks at is computed into a local first.

import RakuKitCore
import Testing

// MARK: Forwarders

/// `(a0, a1, …) -> native(a0, a1, …)`: calls a native function with its own
/// arguments.
func assembleNativeForwarder(_ runtime: inout Runtime, _ native: NativeID, argumentCount: Int) throws -> Value {
	var builder = CodeBuilder(name: "native forwarder", parameterCount: argumentCount)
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

/// `(callee, a0, a1, …) -> callee(a0, a1, …)`: the call instruction on a
/// callee that is an argument.
func assembleCallForwarder(_ runtime: inout Runtime, argumentCount: Int) throws -> Value {
	var builder = CodeBuilder(name: "call forwarder", parameterCount: argumentCount + 1)
	let window = builder.newRegisters(argumentCount + 1)
	var index = 0
	while index <= argumentCount {
		builder.emit(.move, window.advanced(by: index), builder.parameter(index))
		index += 1
	}
	builder.emitCall(window, argumentCount: argumentCount)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// MARK: Values and failures

/// Roots a value for the rest of the test when it refers to the heap, and
/// returns it.
@discardableResult
func keepValue(_ runtime: inout Runtime, _ value: Value) -> Value {
	if value.holdsReference {
		_ = runtime.heap.addPermanentRoot(value)
	}
	return value
}

/// Makes a closure of a code object and roots it for the rest of the test.
func makeRootedClosure(_ runtime: inout Runtime, of code: ObjRef, capturing captures: [Value] = []) -> Value {
	let closure = runtime.makeClosure(of: code, capturing: captures)
	return keepValue(&runtime, closure)
}

/// Assigns a value to a target.
///
/// - Returns: The failure, or `nil` when the assignment succeeded.
func assignFault(_ runtime: inout Runtime, _ value: Value, to target: Value) -> InternalFault? {
	do throws(Raise) {
		try runtime.assign(value, to: target)
		return nil
	} catch {
		return runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
	}
}

/// The elements of a positional object as values, containers taken off.
func listElements(_ runtime: inout Runtime, _ list: Value) -> [Value] {
	var result: [Value] = []
	let count = runtime.heap.listCount(list.ref)
	var index = 0
	while index < count {
		result.append(runtime.listValue(list.ref, index))
		index += 1
	}
	return result
}

// MARK: Protected code

/// A value `die` is given in a test program.
enum DieArgument: Sendable {
	case text(String)
	case integer(Int64)
}

/// The native function behind `die`.
func dieRoutine(_ runtime: inout Runtime) throws -> NativeID {
	let found = runtime.findRoutine("die")
	return try #require(found, "routine die")
}

/// `try { die(arguments) }`, and then the value of `$!`.
///
/// The container of `$!` is register 0; the handler protects the loads of the
/// arguments and the call, and continues after the call. The program returns
/// what `$!` holds, which is the exception, or `1` when nothing was thrown.
///
/// - Parameters:
///   - arguments: What `die` is called with.
///   - line: The source line stamped on the call of `die`.
///   - afterCatch: A native function without arguments to call once the
///     exception is stored, before the program reads `$!`.
func assembleTryDie(
	_ runtime: inout Runtime,
	_ arguments: [DieArgument] = [.text("boom")],
	line: Int = 0,
	afterCatch: NativeID? = nil
) throws -> Value {
	let die = try dieRoutine(&runtime)
	var builder = CodeBuilder(name: "try die", parameterCount: 0)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	var pooled: [Constant] = []
	for argument in arguments {
		switch argument {
		case .text(let text):
			pooled.append(builder.constant(string: text))
		case .integer(let value):
			pooled.append(builder.constant(int: value))
		}
	}
	let error = builder.newRegister()
	let window = builder.newRegisters(max(arguments.count, 1))
	let result = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, error, descriptor)
	builder.bind(start)
	for (index, constant) in pooled.enumerated() {
		builder.emit(.loadConst, window.advanced(by: index), constant)
	}
	builder.currentLine = line
	builder.emitCallNative(die, window, argumentCount: arguments.count)
	builder.bind(end)
	builder.emitLoadInt(result, 1)
	builder.emit(.ret, result)
	builder.bind(target)
	if let afterCatch {
		builder.emitCallNative(afterCatch, window, argumentCount: 0)
	}
	builder.emit(.decont, result, error)
	builder.emit(.ret, result)
	builder.addHandler(from: start, to: end, target: target, storingInto: error)
	return try assembleCode(&runtime, builder)
}

/// `() -> die message`, on the given line, with no handler of its own.
func assembleThrower(_ runtime: inout Runtime, message: String, line: Int = 0) throws -> Value {
	let die = try dieRoutine(&runtime)
	var builder = CodeBuilder(name: "thrower", parameterCount: 0)
	let text = builder.constant(string: message)
	let window = builder.newRegister()
	builder.emit(.loadConst, window, text)
	builder.currentLine = line
	builder.emitCallNative(die, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

/// `try { callee() }`, and then the value of `$!`. The callee is a constant
/// of the program.
func assembleTryCall(_ runtime: inout Runtime, callee: Value) throws -> Value {
	var builder = CodeBuilder(name: "try call", parameterCount: 0)
	let function = builder.constant(rooted: callee)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let error = builder.newRegister()
	let window = builder.newRegister()
	let result = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, error, descriptor)
	builder.bind(start)
	builder.emit(.loadConst, window, function)
	builder.emitCall(window, argumentCount: 0)
	builder.bind(end)
	builder.emit(.ret, window)
	builder.bind(target)
	builder.emit(.decont, result, error)
	builder.emit(.ret, result)
	builder.addHandler(from: start, to: end, target: target, storingInto: error)
	return try assembleCode(&runtime, builder)
}

/// `(a0, …) -> try { native(a0, …) }`, and then the value of `$!`. Without a
/// failure the program returns what the native function returned.
func assembleTryNative(_ runtime: inout Runtime, _ native: NativeID, argumentCount: Int) throws -> Value {
	var builder = CodeBuilder(name: "try native", parameterCount: argumentCount)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let error = builder.newRegister()
	let window = builder.newRegisters(max(argumentCount, 1))
	let result = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, error, descriptor)
	builder.bind(start)
	var index = 0
	while index < argumentCount {
		builder.emit(.move, window.advanced(by: index), builder.parameter(index))
		index += 1
	}
	builder.emitCallNative(native, window, argumentCount: argumentCount)
	builder.bind(end)
	builder.emit(.ret, window)
	builder.bind(target)
	builder.emit(.decont, result, error)
	builder.emit(.ret, result)
	builder.addHandler(from: start, to: end, target: target, storingInto: error)
	return try assembleCode(&runtime, builder)
}
