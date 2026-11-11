// Tests of exception classes and of making, throwing and taking exceptions
// from Swift: the classes every runtime starts with, classes found and
// defined by name, `die` and the objects it throws, and the class a failure
// code is thrown as.

import RakuKitCore
import Testing

struct FaultClassCase: Sendable, CustomTestStringConvertible {
	let code: InternalFault.Code
	let className: String

	var testDescription: String { className }
}

private let faultClassCases: [FaultClassCase] = [
	FaultClassCase(code: .exception, className: "X::AdHoc"),
	FaultClassCase(code: .integerOverflow, className: "X::Numeric::Overflow"),
	FaultClassCase(code: .typeCheckFailed, className: "X::TypeCheck::Assignment"),
	FaultClassCase(code: .readOnlyAssignment, className: "X::Assignment::RO"),
	FaultClassCase(code: .methodNotFound, className: "X::Method::NotFound"),
	FaultClassCase(code: .invalidOperand, className: "X::AdHoc"),
	FaultClassCase(code: .unsupported, className: "X::NYI"),
	FaultClassCase(code: .wrongArgumentCount, className: "X::AdHoc"),
	FaultClassCase(code: .notCallable, className: "X::Method::NotFound"),
	FaultClassCase(code: .stackExhausted, className: "RakuKit::InternalError"),
	FaultClassCase(code: .divisionByZero, className: "X::Numeric::DivideByZero"),
	FaultClassCase(code: .numberTooLarge, className: "X::Numeric::Overflow"),
]

struct DieCase: Sendable, CustomTestStringConvertible {
	let arguments: [DieArgument]
	let message: String

	var testDescription: String { "die with \(arguments.count) arguments" }
}

private let dieCases: [DieCase] = [
	DieCase(arguments: [], message: "Died"),
	DieCase(arguments: [.text("x")], message: "x"),
	DieCase(arguments: [.text("a"), .text("b")], message: "ab"),
	DieCase(arguments: [.text("Here is "), .integer(3)], message: "Here is 3"),
	DieCase(arguments: [.text("")], message: ""),
	DieCase(arguments: [.integer(42)], message: "42"),
]

@Suite("Exception classes")
struct ExceptionClassTests {
	// MARK: Classes

	@Test(arguments: HeapMode.allCases)
	func theCoreClassesExistBelowTheirParents(mode: HeapMode) throws {
		let runtime = try makeVMRuntime(mode)
		for testCase in coreExceptionClassCases {
			let found = runtime.findType(named: testCase.name)
			let parent = runtime.findType(named: testCase.parent)
			let type = try #require(found, "\(testCase.name)")
			let parentType = try #require(parent, "\(testCase.parent)")
			let parents = runtime.types.parents(of: type)
			let isException = runtime.types.isSubtype(type, of: .exception)
			#expect(parents == [parentType], "\(testCase.name)")
			#expect(isException, "\(testCase.name)")
		}
	}

	@Test func exceptionAndAdHocAreFoundByName() throws {
		let runtime = try makeVMRuntime(.plain)
		let exception = runtime.findType(named: "Exception")
		let adHoc = runtime.findType(named: "X::AdHoc")
		let integer = runtime.findType(named: "Int")
		let missing = runtime.findType(named: "X::Nonesuch")
		#expect(exception == .exception)
		#expect(adHoc == .adHoc)
		#expect(integer == .int)
		#expect(missing == nil)
	}

	@Test func userTypesAreFoundByNameToo() throws {
		var runtime = try makeVMRuntime(.plain)
		let id = try runtime.defineType(name: "Point", parents: [.cool])
		let found = runtime.findType(named: "Point")
		#expect(found == id)
	}

	@Test func definingAClassTwiceGivesTheSameType() throws {
		var runtime = try makeVMRuntime(.plain)
		let name = ExceptionName("X::Custom")
		let first = runtime.defineExceptionType(name, parent: .adHoc)
		let countAfterFirst = runtime.types.count
		let second = runtime.defineExceptionType(name, parent: .adHoc)
		let countAfterSecond = runtime.types.count
		let parents = runtime.types.parents(of: first)
		let isException = runtime.types.isSubtype(first, of: .exception)
		#expect(first == second)
		#expect(countAfterFirst == countAfterSecond)
		#expect(parents == [.adHoc])
		#expect(isException)
	}

	@Test func aParentThatIsNotDefinedYetIsDefinedOnTheWay() throws {
		var runtime = try makeVMRuntime(.plain)
		let child = runtime.defineExceptionType(ExceptionName("X::Deep::Child"), parent: ExceptionName("X::Deep"))
		let parent = runtime.findType(named: "X::Deep")
		let parentType = try #require(parent)
		let childParents = runtime.types.parents(of: child)
		let parentParents = runtime.types.parents(of: parentType)
		#expect(childParents == [parentType])
		#expect(parentParents == [.exception])
	}

	// MARK: Making exceptions

	@Test(arguments: HeapMode.allCases)
	func makeExceptionGivesAnInstanceOfTheClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let exception = runtime.makeException(.divideByZero, message: "Attempt to divide 5 by zero using div")
		keepValue(&runtime, exception)
		let isException = runtime.isException(exception)
		let defined = runtime.heap.isDefined(exception)
		let name = runtime.typeName(of: exception)
		let message = runtime.exceptionMessage(of: exception)
		#expect(isException)
		#expect(defined)
		#expect(name == "X::Numeric::DivideByZero")
		#expect(message == "Attempt to divide 5 by zero using div")
	}

	@Test(arguments: HeapMode.allCases)
	func makeAdHocKeepsTheValueAsItsPayload(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let text = rootedString(&runtime, "plain text")
		let fromText = runtime.makeAdHoc(payload: text)
		keepValue(&runtime, fromText)
		let fromNumber = runtime.makeAdHoc(payload: .int(7))
		keepValue(&runtime, fromNumber)
		let textPayload = runtime.heap.field(fromText.ref, ExceptionLayout.payload)
		let numberPayload = runtime.heap.field(fromNumber.ref, ExceptionLayout.payload)
		let textMessage = runtime.exceptionMessage(of: fromText)
		let numberMessage = runtime.exceptionMessage(of: fromNumber)
		let name = runtime.typeName(of: fromText)
		#expect(textPayload == text)
		#expect(numberPayload == .int(7))
		#expect(textMessage == "plain text")
		#expect(numberMessage == "7")
		#expect(name == "X::AdHoc")
	}

	@Test func exceptionObjectsStartWithoutOriginOrBacktrace() throws {
		var runtime = try makeVMRuntime(.plain)
		let exception = runtime.makeException(.adHoc, message: "m")
		keepValue(&runtime, exception)
		let frame = runtime.heap.field(exception.ref, ExceptionLayout.frame)
		let line = runtime.heap.field(exception.ref, ExceptionLayout.line)
		let backtrace = runtime.heap.field(exception.ref, ExceptionLayout.backtrace)
		#expect(frame.isAbsent)
		#expect(line.isAbsent)
		#expect(backtrace.isAbsent)
	}

	@Test func onlyInstancesOfExceptionClassesAreExceptions() throws {
		var runtime = try makeVMRuntime(.plain)
		let text = rootedString(&runtime, "x")
		let exception = runtime.makeException(.adHoc, message: "m")
		keepValue(&runtime, exception)
		let typeObject = Value.object(runtime.types.typeObject(of: .adHoc))
		let container = try makeContainer(&runtime, holding: exception)
		let nilValue = runtime.nilValue
		let ofException = runtime.isException(exception)
		let ofInt = runtime.isException(.int(5))
		let ofNum = runtime.isException(.num(1.5))
		let ofText = runtime.isException(text)
		let ofNil = runtime.isException(nilValue)
		let ofTypeObject = runtime.isException(typeObject)
		// A container is not an exception; its content is.
		let ofContainer = runtime.isException(container)
		#expect(ofException)
		#expect(!ofInt)
		#expect(!ofNum)
		#expect(!ofText)
		#expect(!ofNil)
		#expect(!ofTypeObject)
		#expect(!ofContainer)
	}

	@Test func theMessageOfSomethingThatIsNoExceptionIsItsTypeName() throws {
		var runtime = try makeVMRuntime(.plain)
		let nilValue = runtime.nilValue
		let number = runtime.exceptionMessage(of: .int(5))
		let nilMessage = runtime.exceptionMessage(of: nilValue)
		#expect(number == "Int")
		#expect(nilMessage == "Nil")
	}

	// MARK: Throwing and taking

	@Test(arguments: HeapMode.allCases)
	func raiseDescribesTheFailureAndTakeExceptionMakesTheObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		_ = runtime.raise(.divideByZero, "Attempt to divide 1 by zero using div")
		let described = runtime.pendingFault
		let taken = runtime.takeException()
		let exception = try #require(taken)
		keepValue(&runtime, exception)
		let isException = runtime.isException(exception)
		let name = runtime.typeName(of: exception)
		let message = runtime.exceptionMessage(of: exception)
		let afterwards = runtime.takeFault()
		let nothingLeft = runtime.takeException()
		#expect(described?.code == .exception)
		#expect(described?.typeName == "X::Numeric::DivideByZero")
		#expect(described?.message == "Attempt to divide 1 by zero using div")
		#expect(isException)
		#expect(name == "X::Numeric::DivideByZero")
		#expect(message == "Attempt to divide 1 by zero using div")
		#expect(afterwards == nil)
		#expect(nothingLeft == nil)
	}

	@Test func takeFaultForgetsTheFailure() throws {
		var runtime = try makeVMRuntime(.plain)
		_ = runtime.raise(.outOfRange, "Index out of range. Is: -1, should be in 0..^Inf")
		let fault = runtime.takeFault()
		let again = runtime.takeFault()
		let exception = runtime.takeException()
		#expect(fault?.typeName == "X::OutOfRange")
		#expect(again == nil)
		#expect(exception == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func raiseOfAnObjectThrowsThatObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = runtime.makeException(.typeCheck, message: "mismatch")
		keepValue(&runtime, made)
		_ = runtime.raise(exception: made)
		let described = runtime.pendingFault
		let taken = runtime.takeException()
		#expect(described?.typeName == "X::TypeCheck")
		#expect(described?.message == "mismatch")
		#expect(taken == made)
	}

	@Test(arguments: HeapMode.allCases)
	func raiseOfAValueThatIsNoExceptionWrapsItInAdHoc(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		_ = runtime.raise(exception: .int(9))
		let described = runtime.pendingFault
		let taken = runtime.takeException()
		let exception = try #require(taken)
		keepValue(&runtime, exception)
		let name = runtime.typeName(of: exception)
		let payload = runtime.heap.field(exception.ref, ExceptionLayout.payload)
		#expect(described?.typeName == "X::AdHoc")
		#expect(described?.message == "9")
		#expect(name == "X::AdHoc")
		#expect(payload == .int(9))
	}

	@Test(arguments: faultClassCases)
	func aFailureCodeIsThrownAsItsClass(testCase: FaultClassCase) throws {
		var runtime = try makeVMRuntime(.plain)
		let name = testCase.code.exceptionName
		let direct = InternalFault(code: testCase.code, message: "m")
		_ = runtime.fail(testCase.code, "described")
		let pending = runtime.takeFault()
		#expect(name.name == testCase.className)
		#expect(direct.typeName == testCase.className)
		#expect(pending?.typeName == testCase.className)
		#expect(pending?.code == testCase.code)
	}

	@Test func aFaultThatNamesItsClassKeepsIt() {
		let fault = InternalFault(code: .exception, message: "m", typeName: "X::Own")
		let other = InternalFault(code: .exception, message: "m")
		#expect(fault.typeName == "X::Own")
		#expect(other.typeName == "X::AdHoc")
		#expect(fault != other)
	}

	// MARK: die

	@Test(arguments: HeapMode.allCases, dieCases)
	func dieMakesAnAdHocWithTheMessageOfItsArguments(mode: HeapMode, testCase: DieCase) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTryDie(&runtime, testCase.arguments)
		let outcome = runCodeKeepingResult(&runtime, code)
		let exception = try #require(outcome.returned)
		let name = runtime.typeName(of: exception)
		let message = runtime.exceptionMessage(of: exception)
		#expect(name == "X::AdHoc")
		#expect(message == testCase.message)
	}

	@Test(arguments: HeapMode.allCases)
	func dieWithoutArgumentsReachesTheHostAsDied(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let die = try dieRoutine(&runtime)
		let forwarder = try assembleNativeForwarder(&runtime, die, argumentCount: 0)
		let outcome = runCode(&runtime, forwarder)
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "Died")
	}

	@Test(arguments: HeapMode.allCases)
	func dieOfAnExceptionObjectKeepsItsClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = runtime.makeException(.outOfRange, message: "out of range")
		keepValue(&runtime, made)
		let die = try dieRoutine(&runtime)
		let forwarder = try assembleNativeForwarder(&runtime, die, argumentCount: 1)
		let outcome = runCode(&runtime, forwarder, [made])
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::OutOfRange")
		#expect(fault.message == "out of range")
	}

	@Test(arguments: HeapMode.allCases)
	func dieAgainWithoutAHeldExceptionIsDied(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dieAgain = runtime.intrinsics.dieAgain
		let forwarder = try assembleNativeForwarder(&runtime, dieAgain, argumentCount: 1)
		let empty = try makeContainer(&runtime)
		let fromContainer = runCode(&runtime, forwarder, [empty])
		let fromNumber = runCode(&runtime, forwarder, [.int(5)])
		let first = try #require(fromContainer.failure)
		let second = try #require(fromNumber.failure)
		#expect(first.typeName == "X::AdHoc")
		#expect(first.message == "Died")
		#expect(second.typeName == "X::AdHoc")
		#expect(second.message == "Died")
	}

	@Test(arguments: HeapMode.allCases)
	func dieAgainThrowsTheHeldException(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = runtime.makeException(.numericOverflow, message: "held")
		keepValue(&runtime, made)
		let container = try makeContainer(&runtime, holding: made)
		let dieAgain = runtime.intrinsics.dieAgain
		let forwarder = try assembleNativeForwarder(&runtime, dieAgain, argumentCount: 1)
		let outcome = runCode(&runtime, forwarder, [container])
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::Numeric::Overflow")
		#expect(fault.message == "held")
	}

	@Test(arguments: HeapMode.allCases)
	func payloadOfAnAdHocIsAvailableAsAMethod(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTryDie(&runtime, [.integer(42)])
		let outcome = runCodeKeepingResult(&runtime, code)
		let exception = try #require(outcome.returned)
		let caller = try assembleMethodCall(&runtime, method: "payload")
		let payload = runCode(&runtime, caller, [exception])
		let message = try assembleMethodCall(&runtime, method: "message")
		let text = runCodeKeepingResult(&runtime, message, [exception])
		let shown = resultString(text, &runtime)
		#expect(payload == .value(.int(42)))
		#expect(shown == "42")
	}

	@Test(arguments: [
		("X::AdHoc", "(AdHoc)"), ("X::Numeric::DivideByZero", "(DivideByZero)"),
		("X::Multi::NoMatch", "(NoMatch)"), ("Exception", "(Exception)"),
	])
	func theTypeObjectOfAnExceptionClassShowsItsShortName(className: String, expected: String) throws {
		var runtime = try makeVMRuntime(.plain)
		let found = runtime.findType(named: className)
		let type = try #require(found)
		let typeObject = Value.object(runtime.types.typeObject(of: type))
		let gist = try invokeMethod(&runtime, "gist", on: typeObject)
		#expect(textOf(&runtime, gist) == expected)
	}

	@Test func anInstanceShowsItsMessageNotItsName() throws {
		var runtime = try makeVMRuntime(.plain)
		let exception = runtime.makeException(.divideByZero, message: "Attempt to divide 1 by zero using div")
		keepValue(&runtime, exception)
		let gist = try invokeMethod(&runtime, "gist", on: exception)
		#expect(textOf(&runtime, gist) == "Attempt to divide 1 by zero using div")
	}

	@Test(arguments: ["message", "Str", "gist"])
	func theMessageIsAvailableUnderThreeNames(method: String) throws {
		var runtime = try makeVMRuntime(.plain)
		let exception = runtime.makeException(.adHoc, message: "text")
		keepValue(&runtime, exception)
		let caller = try assembleMethodCall(&runtime, method: method)
		let outcome = runCodeKeepingResult(&runtime, caller, [exception])
		let shown = resultString(outcome, &runtime)
		#expect(shown == "text", "\(method)")
	}
}

// (receiver) -> receiver.method()
private func assembleMethodCall(_ runtime: inout Runtime, method: String) throws -> Value {
	let symbol = runtime.symbols.intern(method)
	var builder = CodeBuilder(name: "call \(method)", parameterCount: 1)
	let name = builder.constant(symbol: symbol)
	let window = builder.newRegister()
	builder.emit(.move, window, builder.parameter(0))
	builder.emitCallMethod(name, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}
