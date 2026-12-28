// Shared helpers of the tests of private methods and of the forms of method
// calls: calling a native routine of the runtime from bytecode, roles whose
// methods a test adds by hand, and the name of a method as an argument.
//
// A value that comes out of an allocating call is rooted before it is
// returned, so that the tests also run with the stress heap.

import RakuKitCore
import Testing

/// Calls a native function with the arguments, from a frame of bytecode, and
/// roots what it returned.
func nativeOutcome(_ runtime: inout Runtime, _ native: NativeID, _ arguments: [Value]) throws -> RunOutcome {
	var builder = CodeBuilder(name: "native caller", parameterCount: arguments.count)
	for index in arguments.indices {
		builder.declareParameter(index, name: "$a\(index)", type: .any)
	}
	let window = builder.newRegisters(max(arguments.count, 1))
	for index in arguments.indices {
		builder.emit(.move, window.advanced(by: index), builder.parameter(index))
	}
	builder.emitCallNative(native, window, argumentCount: arguments.count)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return runCodeKeepingResult(&runtime, code, arguments)
}

/// Calls the native routine of a name as ``nativeOutcome(_:_:_:)`` does.
func routineOutcome(_ runtime: inout Runtime, _ name: String, _ arguments: [Value]) throws -> RunOutcome {
	let found = runtime.findRoutine(name)
	let native = try #require(found, "no routine \(name)")
	return try nativeOutcome(&runtime, native, arguments)
}

/// A role with one body, which does nothing: what the role brings is added by
/// the test. The body takes the class and `parameters` further arguments.
func bareRole(_ runtime: inout Runtime, _ name: String, parameters: Int = 0) throws -> TypeID {
	let role = runtime.declareRole(name: name)
	var builder = CodeBuilder(name: "role body", parameterCount: parameters + 1)
	for index in 0...parameters {
		builder.declareParameter(index, name: "$p\(index)", type: .any)
	}
	let result = builder.newRegister()
	builder.emitLoadInt(result, 0)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	let body = makeRootedClosure(&runtime, of: code.ref)
	try runtime.addRoleCandidate(body, to: role)
	return role
}

/// Runs `body` as the body of `role` adding its methods to `type`.
func asRole(_ runtime: inout Runtime, _ role: TypeID, in type: TypeID, _ body: (inout Runtime) throws -> Void) throws {
	let typeObject = typeValue(&runtime, type)
	let roleObject = typeValue(&runtime, role)
	let set = runtime.roleIntrinsics.setMemberRole
	let started = try nativeOutcome(&runtime, set, [typeObject, roleObject])
	try #require(started.failure == nil, "\(started)")
	try body(&runtime)
	let ended = try nativeOutcome(&runtime, set, [typeObject, .int(0)])
	try #require(ended.failure == nil, "\(ended)")
}

/// The name of a method the way generated code passes a name known when the
/// program is compiled: the number of its symbol.
func symbolArgument(_ runtime: inout Runtime, _ name: String) -> Value {
	let symbol = runtime.symbols.intern(name)
	return .int(Int64(symbol.id))
}
