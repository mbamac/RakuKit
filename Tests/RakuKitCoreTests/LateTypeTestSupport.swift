// Shared helpers of the tests of types that change after their declaration:
// methods and candidates that return a tag, default values, construction and
// calls that end in a value or a failure.
//
// A value that comes out of an allocating call is rooted before it is
// returned, so that the tests also run with the stress heap.

import RakuKitCore
import Testing

/// What the logging methods of a test have written, in order.
final class TagRecorder: @unchecked Sendable {
	var tags: [Int64] = []
}

/// Registers the native function the logging methods call with their tag.
func installTagRecorder(_ runtime: inout Runtime, _ recorder: TagRecorder) -> NativeID {
	runtime.registerRoutine("test:record-tag") { (_: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
		recorder.tags.append(arguments[0].intValue)
		return Value.int(0)
	}
}

/// A method of `owner` that returns its tag; with a logger it first records
/// the tag. It ignores named arguments, so it can serve as `BUILD` and
/// `TWEAK` too.
func tagMethod(_ runtime: inout Runtime, _ owner: TypeID, _ tag: Int64, logger: NativeID? = nil) throws -> Value {
	var builder = CodeBuilder(name: "method \(tag)", parameterCount: 1)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.ignoresUnexpectedNamed = true
	builder.declareParameter(0, name: "self", type: owner)
	let window = builder.newRegister()
	if let logger {
		builder.emitLoadInt(window, tag)
		builder.emitCallNative(logger, window, argumentCount: 1)
	}
	builder.emitLoadInt(window, tag)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

/// A `multi` candidate that returns its tag: the invocant and, when
/// `argument` is given, one more parameter of that type.
func tagCandidate(_ runtime: inout Runtime, _ owner: TypeID, _ argument: TypeID?, _ tag: Int64) throws -> Value {
	var builder = CodeBuilder(name: "candidate \(tag)", parameterCount: argument == nil ? 1 : 2)
	builder.closureType = .method
	builder.declareParameter(0, name: "self", type: owner)
	if let argument {
		builder.declareParameter(1, name: "$x", type: argument)
	}
	let result = builder.newRegister()
	builder.emitLoadInt(result, tag)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

/// A method that calls a native function with the object and returns what
/// the function gave.
func nativeMethod(_ runtime: inout Runtime, _ owner: TypeID, _ native: NativeID) throws -> Value {
	var builder = CodeBuilder(name: "native method", parameterCount: 1)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.ignoresUnexpectedNamed = true
	builder.declareParameter(0, name: "self", type: owner)
	let window = builder.newRegister()
	builder.emit(.move, window, builder.parameter(0))
	builder.emitCallNative(native, window, argumentCount: 1)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

/// The code of a default value: takes the object and returns a number.
func intThunk(_ runtime: inout Runtime, _ value: Int64) throws -> Value {
	var builder = CodeBuilder(name: "default \(value)", parameterCount: 1)
	let result = builder.newRegister()
	builder.emitLoadInt(result, value)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

/// Declares a class and composes it.
func composedClass(_ runtime: inout Runtime, _ name: String, _ parents: [TypeID] = []) throws -> TypeID {
	let type = try runtime.declareClass(name: name, parents: parents)
	runtime.composeClass(type)
	return type
}

func typeValue(_ runtime: inout Runtime, _ type: TypeID) -> Value {
	.object(runtime.types.typeObject(of: type))
}

/// An instance made by the default constructor, rooted.
func madeInstance(_ runtime: inout Runtime, _ type: TypeID, _ initializers: [(name: String, value: Value)] = []) throws -> Value {
	let made = try runtime.instantiate(type, initializers)
	return keepValue(&runtime, made)
}

/// What a method call ends in; the value is rooted.
func methodOutcome(_ runtime: inout Runtime, _ name: String, on invocant: Value, _ arguments: [Value] = []) -> RunOutcome {
	let symbol = runtime.symbols.intern(name)
	do throws(Raise) {
		let value = try runtime.callMethod(symbol, on: invocant, arguments)
		return .value(keepValue(&runtime, value))
	} catch {
		return .fault(runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded"))
	}
}

/// The failure of a step that must fail, `nil` when it did not.
func caughtFault(_ runtime: inout Runtime, _ body: (inout Runtime) throws(Raise) -> Void) -> InternalFault? {
	do throws(Raise) {
		try body(&runtime)
		return nil
	} catch {
		return runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
	}
}

/// Declares an attribute that has to be new and returns its index.
func newAttribute(_ runtime: inout Runtime, _ declaration: AttributeDeclaration, in type: TypeID) throws -> Int {
	let index = runtime.declareAttribute(declaration, in: type)
	return try #require(index)
}

/// Declares a public attribute and returns its index.
func publicScalar(_ runtime: inout Runtime, _ name: String, in type: TypeID) throws -> Int {
	try newAttribute(&runtime, AttributeDeclaration(name: name, isPublic: true), in: type)
}

/// The value of an attribute, rooted.
func attributeRead(_ runtime: inout Runtime, _ object: Value, _ owner: TypeID, _ index: Int) throws -> Value {
	let value = try runtime.attributeValue(of: object, declaredBy: owner, index: index)
	return keepValue(&runtime, value)
}

/// Assigns to an attribute through its container.
func attributeWrite(_ runtime: inout Runtime, _ object: Value, _ owner: TypeID, _ index: Int, _ value: Value) throws {
	let container = try runtime.attribute(of: object, declaredBy: owner, index: index)
	try runtime.assign(value, to: container)
}
