// Tests of exception classes whose attributes start out with a value of their
// own: `makeException` and a failure described with `raise(_:_:fields:)` then
// give an object that has the value, a field given by the caller wins over it,
// and a class that cannot be made by its `new` is made bare without touching
// the failure that is pending.
//
// The classes here are declared from Swift, on a runtime that has no
// library. Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

private let defaultedName = ExceptionName("X::Test::Defaulted")

/// The tags the methods of a test have logged, in order.
private final class ConstructionLog {
	var tags: [Int64] = []
}

/// The code of a default value: takes the object and returns a number.
private func makeDefaultThunk(_ runtime: inout Runtime, value: Int64) throws -> Value {
	var builder = CodeBuilder(name: "default \(value)", parameterCount: 1)
	let result = builder.newRegister()
	builder.emitLoadInt(result, value)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

/// A submethod body that calls a native function without arguments, then returns.
private func makeCallingMethod(_ runtime: inout Runtime, owner: TypeID, calling native: NativeID) throws -> Value {
	var builder = CodeBuilder(name: "constructor step", parameterCount: 1)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.ignoresUnexpectedNamed = true
	builder.declareParameter(0, name: "self", type: owner)
	let window = builder.newRegister()
	builder.emitLoadInt(window, 0)
	builder.emitCallNative(native, window, argumentCount: 1)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

/// An exception class with one public attribute, `d`, with the default value 42.
/// Its `TWEAK` is whatever `tweak` gives, so a test can watch or break `new`.
private func declareDefaultedClass(
	_ runtime: inout Runtime,
	tweak: NativeID? = nil,
	withDefault: Bool = true
) throws -> TypeID {
	let type = try runtime.declareClass(name: defaultedName.name, parents: [.exception])
	runtime.declareAttribute(AttributeDeclaration(name: "d", isPublic: true), in: type)
	if withDefault {
		try runtime.setAttributeDefault(try makeDefaultThunk(&runtime, value: 42), forAttribute: 0, of: type)
	}
	if let tweak {
		try runtime.addSubmethod("TWEAK", to: type, try makeCallingMethod(&runtime, owner: type, calling: tweak))
	}
	runtime.composeClass(type)
	return type
}

/// The native function a `TWEAK` calls to log that `new` ran.
private func registerLogger(_ runtime: inout Runtime, _ log: ConstructionLog, name: String) -> NativeID {
	runtime.addMethod(name, to: .mu) { (_: inout Runtime, _: Arguments) throws(Raise) -> Value in
		log.tags.append(1)
		return Value.int(0)
	}
}

/// The native function a `TWEAK` calls to make `new` fail.
private func registerBreaker(_ runtime: inout Runtime, name: String) -> NativeID {
	runtime.addMethod(name, to: .mu) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
		throw inner.raise(.adHoc, "new failed")
	}
}

private func defaultValue(_ runtime: inout Runtime, _ object: Value, of type: TypeID) throws -> Value {
	let value = try runtime.attributeValue(of: object, declaredBy: type, index: 0)
	return keepValue(&runtime, value)
}

@Suite("Exceptions: attributes with a default value")
struct ExceptionDefaultValueTests {
	@Test(arguments: HeapMode.allCases)
	func makeExceptionGivesTheDefaultValue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try declareDefaultedClass(&runtime)
		let exception = runtime.makeException(defaultedName, message: "the message")
		keepValue(&runtime, exception)
		let value = try defaultValue(&runtime, exception, of: type)
		let isException = runtime.isException(exception)
		let typeName = runtime.typeName(of: exception)
		let message = runtime.exceptionMessage(of: exception)
		#expect(isException)
		#expect(typeName == defaultedName.name)
		#expect(value == .int(42))
		#expect(message == "the message")
	}

	@Test(arguments: HeapMode.allCases)
	func aFieldGivenByTheCallerWinsOverTheDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try declareDefaultedClass(&runtime)
		let exception = runtime.makeException(defaultedName, message: "m", fields: [("d", .int(5))])
		keepValue(&runtime, exception)
		let value = try defaultValue(&runtime, exception, of: type)
		#expect(value == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureDescribedWithFieldsAndOneWithoutBothGetTheDefaultWhereNoFieldWasGiven(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try declareDefaultedClass(&runtime)
		_ = runtime.raise(defaultedName, "without fields")
		let plainTaken = runtime.takeException()
		let plain = try #require(plainTaken)
		keepValue(&runtime, plain)
		_ = runtime.raise(defaultedName, "with a field", fields: [FaultField("d", .integer(7))])
		let givenTaken = runtime.takeException()
		let given = try #require(givenTaken)
		keepValue(&runtime, given)
		let plainValue = try defaultValue(&runtime, plain, of: type)
		let givenValue = try defaultValue(&runtime, given, of: type)
		#expect(plainValue == .int(42))
		#expect(givenValue == .int(7))
	}

	@Test(arguments: HeapMode.allCases)
	func aNativeFunctionThatRaisesIsCaughtByTryWithTheDefaultSet(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try declareDefaultedClass(&runtime)
		let thrower = runtime.addMethod("testRaiseDefaulted", to: .mu) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			throw inner.raise(ExceptionName("X::Test::Defaulted"), "thrown from native code")
		}
		let callee = try assembleNativeForwarder(&runtime, thrower, argumentCount: 0)
		let program = try assembleTryCall(&runtime, callee: callee)
		let outcome = runCodeKeepingResult(&runtime, program)
		let exception = try #require(outcome.returned)
		let value = try defaultValue(&runtime, exception, of: type)
		let message = runtime.exceptionMessage(of: exception)
		#expect(value == .int(42))
		#expect(message == "thrown from native code")
	}

	@Test(arguments: HeapMode.allCases)
	func aNativeFunctionThatRaisesWithAFieldIsCaughtByTryAndTheFieldWins(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try declareDefaultedClass(&runtime)
		let thrower = runtime.addMethod("testRaiseDefaultedWithField", to: .mu) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			throw inner.raise(ExceptionName("X::Test::Defaulted"), "thrown", fields: [FaultField("d", .integer(9))])
		}
		let callee = try assembleNativeForwarder(&runtime, thrower, argumentCount: 0)
		let program = try assembleTryCall(&runtime, callee: callee)
		let outcome = runCodeKeepingResult(&runtime, program)
		let exception = try #require(outcome.returned)
		let value = try defaultValue(&runtime, exception, of: type)
		#expect(value == .int(9))
	}

	@Test(arguments: HeapMode.allCases)
	func aNewThatThrowsGivesABareObjectAndLeavesThePendingFailureAlone(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let breaker = registerBreaker(&runtime, name: "testBreakNew")
		let type = try declareDefaultedClass(&runtime, tweak: breaker)
		// A failure that is pending while the exception is made, as it is
		// when a handler is being searched for it.
		_ = runtime.raise(.outOfRange, "earlier failure")
		let exception = runtime.makeException(defaultedName, message: "bare")
		keepValue(&runtime, exception)
		let pending = runtime.pendingFault
		let isException = runtime.isException(exception)
		let typeName = runtime.typeName(of: exception)
		let message = runtime.exceptionMessage(of: exception)
		let isSet = try runtime.isAttributeSet(of: exception, declaredBy: type, index: 0)
		#expect(pending?.typeName == "X::OutOfRange")
		#expect(pending?.message == "earlier failure")
		#expect(isException)
		#expect(typeName == defaultedName.name)
		#expect(message == "bare")
		#expect(!isSet)
		_ = runtime.takeFault()
	}

	@Test(arguments: HeapMode.allCases)
	func aClassWithoutDefaultsIsNotMadeByItsNew(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = ConstructionLog()
		let logger = registerLogger(&runtime, log, name: "testLogNew")
		_ = try declareDefaultedClass(&runtime, tweak: logger, withDefault: false)
		let exception = runtime.makeException(defaultedName, message: "plain")
		keepValue(&runtime, exception)
		let isException = runtime.isException(exception)
		#expect(isException)
		#expect(log.tags.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func aClassWithDefaultsIsMadeByItsNew(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = ConstructionLog()
		let logger = registerLogger(&runtime, log, name: "testLogNew")
		_ = try declareDefaultedClass(&runtime, tweak: logger)
		let exception = runtime.makeException(defaultedName, message: "made")
		keepValue(&runtime, exception)
		#expect(log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func manyExceptionsInARowEachGetTheDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try declareDefaultedClass(&runtime)
		var count = 0
		while count < 20 {
			let exception = runtime.makeException(defaultedName, message: "again")
			keepValue(&runtime, exception)
			let value = try defaultValue(&runtime, exception, of: type)
			#expect(value == .int(42))
			count += 1
		}
	}
}
