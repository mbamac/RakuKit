// Tests of exceptions that carry attributes: making an exception object of a
// class declared with attributes, describing such a failure without touching
// the heap and filling the attributes when a handler takes it, a class that
// takes over the name of a class the runtime defined, and the children that
// have to follow it.
//
// The classes here are declared from Swift, on a runtime that has no
// library. Every test runs with the plain heap and with the stress heap,
// which collects before every allocation; the values handed to the runtime
// are not rooted, because the interface promises they need not be.

import RakuKitCore
import Testing

// MARK: Helpers

private struct NoFailureError: Error {}

private struct MissingAttributeError: Error {
	let name: String
}

// Declares an exception class with public scalar attributes and composes it.
private func declareExceptionClass(
	_ runtime: inout Runtime,
	_ name: String,
	parent: TypeID = .exception,
	attributes: [AttributeDeclaration] = []
) throws -> TypeID {
	let type = try runtime.declareClass(name: name, parents: [parent])
	for attribute in attributes {
		runtime.declareAttribute(attribute, in: type)
	}
	runtime.composeClass(type)
	return type
}

private func publicAttribute(_ name: String, type: TypeID = .mu) -> AttributeDeclaration {
	AttributeDeclaration(name: name, isPublic: true, type: type)
}

// The value of the scalar attribute of an object, found by name through the
// linearization of the class, like the runtime itself finds it.
private func fieldValue(_ runtime: inout Runtime, _ object: Value, of type: TypeID, _ name: String) throws -> Value {
	let members = runtime.types.mro(of: type)
	for member in members {
		if let index = runtime.types.attributeIndex(named: name, sigil: .scalar, in: member) {
			let value = try runtime.attributeValue(of: object, declaredBy: member, index: index)
			return keepValue(&runtime, value)
		}
	}
	throw MissingAttributeError(name: name)
}

// A routine that binds one parameter of a type and returns it.
private func assembleTypedRoutine(_ runtime: inout Runtime, type: TypeID) throws -> Value {
	var builder = CodeBuilder(name: "typed routine", parameterCount: 1)
	builder.bindsSignature = true
	builder.declareParameter(0, ParameterInfo(name: "$x", type: type))
	builder.emit(.ret, builder.parameter(0))
	return try assembleCode(&runtime, builder)
}

// The exception a call fails with, rooted. The failure is taken as the
// object the program would see.
private func exceptionOfFailingCall(_ runtime: inout Runtime, _ code: Value, _ argument: Value) throws -> Value {
	do throws(Raise) {
		_ = try runtime.call(code, [argument])
	} catch {
		let taken = runtime.takeException()
		let exception = try #require(taken)
		return keepValue(&runtime, exception)
	}
	Issue.record("the call did not fail")
	throw NoFailureError()
}

// Declares the class `X::TypeCheck` with the attributes the failure of a
// type check fills, and puts the classes below it where they belong.
private func takeOverTypeCheck(_ runtime: inout Runtime) throws -> TypeID {
	let root = try declareExceptionClass(&runtime, "X::TypeCheck", attributes: [publicAttribute("got"), publicAttribute("expected")])
	runtime.adoptExceptionParents()
	return root
}

private let typeCheckFamily = [
	"X::TypeCheck::Assignment",
	"X::TypeCheck::Binding",
	"X::TypeCheck::Binding::Parameter",
]

private let controlClassNames = [
	ExceptionName.controlNext.name,
	ExceptionName.controlLast.name,
	ExceptionName.controlRedo.name,
	ExceptionName.controlReturn.name,
	ExceptionName.controlWarn.name,
]

@Suite("Exceptions with attributes")
struct ExceptionFieldTests {
	// MARK: makeException with fields

	@Test(arguments: HeapMode.allCases)
	func aFieldLandsInTheAttributeOfThatName(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = ExceptionName("X::Fields")
		let type = try declareExceptionClass(&runtime, name.name, attributes: [publicAttribute("source"), publicAttribute("pos")])
		let text = runtime.heap.makeStr("abc")
		let exception = runtime.makeException(name, message: "the message", fields: [("source", text)])
		keepValue(&runtime, exception)
		let source = try fieldValue(&runtime, exception, of: type, "source")
		let position = try fieldValue(&runtime, exception, of: type, "pos")
		let isException = runtime.isException(exception)
		let typeName = runtime.typeName(of: exception)
		let message = runtime.exceptionMessage(of: exception)
		let sourceText = textOf(&runtime, source)
		let positionDefined = runtime.heap.isDefined(position)
		#expect(isException)
		#expect(typeName == "X::Fields")
		#expect(message == "the message")
		#expect(sourceText == "abc")
		#expect(!positionDefined)
	}

	@Test(arguments: HeapMode.allCases)
	func severalFieldsOfDifferentKindsAreStored(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = ExceptionName("X::Fields")
		let type = try declareExceptionClass(&runtime, name.name, attributes: [publicAttribute("text"), publicAttribute("number"), publicAttribute("flag")])
		let text = runtime.heap.makeStr("t")
		let exception = runtime.makeException(name, message: "m", fields: [("text", text), ("number", .int(7)), ("flag", .bool(true))])
		keepValue(&runtime, exception)
		let textValue = try fieldValue(&runtime, exception, of: type, "text")
		let number = try fieldValue(&runtime, exception, of: type, "number")
		let flag = try fieldValue(&runtime, exception, of: type, "flag")
		let shown = textOf(&runtime, textValue)
		#expect(shown == "t")
		#expect(number == .int(7))
		#expect(flag == .bool(true))
	}

	@Test(arguments: HeapMode.allCases)
	func aNameWithoutAnAttributeIsPassedOver(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = ExceptionName("X::Fields")
		let type = try declareExceptionClass(&runtime, name.name, attributes: [publicAttribute("source")])
		let text = runtime.heap.makeStr("kept")
		let exception = runtime.makeException(name, message: "m", fields: [("nonesuch", .int(1)), ("source", text)])
		keepValue(&runtime, exception)
		let source = try fieldValue(&runtime, exception, of: type, "source")
		let sourceText = textOf(&runtime, source)
		let message = runtime.exceptionMessage(of: exception)
		#expect(sourceText == "kept")
		#expect(message == "m")
	}

	@Test(arguments: HeapMode.allCases)
	func anAttributeOfAParentIsFound(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declareExceptionClass(&runtime, "X::Base", attributes: [publicAttribute("reason")])
		let child = try declareExceptionClass(&runtime, "X::Child", parent: parent, attributes: [publicAttribute("detail")])
		let text = runtime.heap.makeStr("because")
		let exception = runtime.makeException(ExceptionName("X::Child"), message: "m", fields: [("reason", text), ("detail", .int(2))])
		keepValue(&runtime, exception)
		let reason = try fieldValue(&runtime, exception, of: child, "reason")
		let detail = try fieldValue(&runtime, exception, of: child, "detail")
		let reasonText = textOf(&runtime, reason)
		let typeName = runtime.typeName(of: exception)
		#expect(reasonText == "because")
		#expect(detail == .int(2))
		#expect(typeName == "X::Child")
	}

	@Test(arguments: HeapMode.allCases)
	func aTypeThatIsNoClassTakesNoFields(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = ExceptionName("X::Plain")
		let type = runtime.defineExceptionType(name)
		let text = runtime.heap.makeStr("ignored")
		let exception = runtime.makeException(name, message: "as before", fields: [("source", text)])
		keepValue(&runtime, exception)
		let isClass = runtime.types.isClass(type)
		let isException = runtime.isException(exception)
		let typeName = runtime.typeName(of: exception)
		let message = runtime.exceptionMessage(of: exception)
		#expect(!isClass)
		#expect(isException)
		#expect(typeName == "X::Plain")
		#expect(message == "as before")
	}

	@Test(arguments: HeapMode.allCases)
	func aValueTheTypeOfTheAttributeRefusesIsPassedOverAndThePendingFailureStays(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = ExceptionName("X::Typed")
		let type = try declareExceptionClass(&runtime, name.name, attributes: [publicAttribute("count", type: .int), publicAttribute("label")])
		_ = runtime.raise(.outOfRange, "the failure that was pending")
		let before = runtime.pendingFault
		let freshText = runtime.heap.makeStr("not a number")
		// Rooted: the next allocation would collect it otherwise.
		let text = keepValue(&runtime, freshText)
		let label = runtime.heap.makeStr("fine")
		let exception = runtime.makeException(name, message: "m", fields: [("count", text), ("label", label)])
		keepValue(&runtime, exception)
		let count = try fieldValue(&runtime, exception, of: type, "count")
		let stored = try fieldValue(&runtime, exception, of: type, "label")
		let countDefined = runtime.heap.isDefined(count)
		let storedText = textOf(&runtime, stored)
		#expect(!countDefined)
		#expect(storedText == "fine")
		let after = runtime.pendingFault
		#expect(after == before)
		#expect(after?.typeName == "X::OutOfRange")
		let fault = runtime.takeFault()
		#expect(fault?.message == "the failure that was pending")
	}

	@Test(arguments: HeapMode.allCases)
	func theFailurePendingBeforeAStoreIsLeftAloneWhenTheStoreSucceeds(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = ExceptionName("X::Typed")
		let type = try declareExceptionClass(&runtime, name.name, attributes: [publicAttribute("count", type: .int)])
		_ = runtime.raise(.divideByZero, "pending")
		let before = runtime.pendingFault
		let exception = runtime.makeException(name, message: "m", fields: [("count", .int(3))])
		keepValue(&runtime, exception)
		let count = try fieldValue(&runtime, exception, of: type, "count")
		let after = runtime.pendingFault
		#expect(count == .int(3))
		#expect(after == before)
		let taken = runtime.takeException()
		let object = try #require(taken)
		keepValue(&runtime, object)
		let typeName = runtime.typeName(of: object)
		#expect(typeName == "X::Numeric::DivideByZero")
	}

	// MARK: raise with fields

	@Test(arguments: HeapMode.allCases)
	func raiseWithFieldsDescribesTheFailureAndAllocatesNothing(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = ExceptionName("X::Described")
		_ = try declareExceptionClass(&runtime, name.name, attributes: [publicAttribute("text")])
		let fields = [FaultField("text", .string("abc")), FaultField("number", .integer(5))]
		let before = runtime.heap.statistics.allocatedObjects
		_ = runtime.raise(name, "described", fields: fields)
		let after = runtime.heap.statistics.allocatedObjects
		let pending = runtime.pendingFault
		#expect(after == before)
		#expect(pending?.typeName == "X::Described")
		#expect(pending?.message == "described")
		#expect(pending?.fields == fields)
		_ = runtime.takeFault()
	}

	@Test func raiseWithoutFieldsLeavesTheFieldsEmpty() throws {
		var runtime = try makeVMRuntime(.plain)
		_ = runtime.raise(.outOfRange, "plain")
		let pending = runtime.pendingFault
		#expect(pending?.fields == [])
		_ = runtime.takeFault()
	}

	@Test(arguments: HeapMode.allCases)
	func everyKindOfFieldBecomesTheValueOfItsAttributeWhenTheFailureIsTaken(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = ExceptionName("X::Described")
		let type = try declareExceptionClass(
			&runtime,
			name.name,
			attributes: [publicAttribute("text"), publicAttribute("number"), publicAttribute("flag"), publicAttribute("kind")]
		)
		_ = runtime.raise(name, "described", fields: [
			FaultField("text", .string("abc")),
			FaultField("number", .integer(42)),
			FaultField("flag", .boolean(true)),
			FaultField("kind", .type("Int")),
		])
		let taken = runtime.takeException()
		let exception = try #require(taken)
		keepValue(&runtime, exception)
		let text = try fieldValue(&runtime, exception, of: type, "text")
		let number = try fieldValue(&runtime, exception, of: type, "number")
		let flag = try fieldValue(&runtime, exception, of: type, "flag")
		let kind = try fieldValue(&runtime, exception, of: type, "kind")
		let shown = textOf(&runtime, text)
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		let message = runtime.exceptionMessage(of: exception)
		#expect(shown == "abc")
		#expect(number == .int(42))
		#expect(flag == .bool(true))
		#expect(kind == intObject)
		#expect(message == "described")
	}

	@Test(arguments: HeapMode.allCases)
	func aTypeNameNoTypeHasLeavesTheAttributeAsItWas(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = ExceptionName("X::Described")
		let type = try declareExceptionClass(&runtime, name.name, attributes: [publicAttribute("kind"), publicAttribute("other")])
		_ = runtime.raise(name, "described", fields: [FaultField("kind", .type("Nonesuch::Type")), FaultField("other", .integer(1))])
		let taken = runtime.takeException()
		let exception = try #require(taken)
		keepValue(&runtime, exception)
		let kind = try fieldValue(&runtime, exception, of: type, "kind")
		let other = try fieldValue(&runtime, exception, of: type, "other")
		let kindDefined = runtime.heap.isDefined(kind)
		#expect(!kindDefined)
		#expect(other == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func aClassThatIsNoClassTakesTheFailureWithoutItsFields(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		_ = runtime.raise(.strNumeric, "Cannot convert", fields: [FaultField("source", .string("abc"))])
		let taken = runtime.takeException()
		let exception = try #require(taken)
		keepValue(&runtime, exception)
		let typeName = runtime.typeName(of: exception)
		let message = runtime.exceptionMessage(of: exception)
		#expect(typeName == "X::Str::Numeric")
		#expect(message == "Cannot convert")
	}

	@Test(arguments: HeapMode.allCases)
	func aNativeFunctionThatRaisesWithFieldsIsCaughtByTryWithTheFieldsSet(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = ExceptionName("X::Described")
		let type = try declareExceptionClass(&runtime, name.name, attributes: [publicAttribute("source"), publicAttribute("pos")])
		let thrower = runtime.addMethod("testRaiseWithFields", to: .mu) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			throw inner.raise(ExceptionName("X::Described"), "thrown from native code", fields: [
				FaultField("source", .string("xyz")),
				FaultField("pos", .integer(3)),
			])
		}
		let callee = try assembleNativeForwarder(&runtime, thrower, argumentCount: 0)
		let program = try assembleTryCall(&runtime, callee: callee)
		let outcome = runCodeKeepingResult(&runtime, program)
		let exception = try #require(outcome.returned)
		let source = try fieldValue(&runtime, exception, of: type, "source")
		let position = try fieldValue(&runtime, exception, of: type, "pos")
		let sourceText = textOf(&runtime, source)
		let message = runtime.exceptionMessage(of: exception)
		#expect(sourceText == "xyz")
		#expect(position == .int(3))
		#expect(message == "thrown from native code")
	}

	// MARK: adoptExceptionParents

	@Test(arguments: HeapMode.allCases)
	func theChildrenOfATakenOverClassMoveBelowTheNewHolderOfTheName(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let oldRootFound = runtime.findType(named: "X::TypeCheck")
		let oldRoot = try #require(oldRootFound)
		var oldChildren: [TypeID] = []
		for name in typeCheckFamily {
			let found = runtime.findType(named: name)
			oldChildren.append(try #require(found, "\(name)"))
		}
		let parentsBefore = runtime.types.parents(of: oldChildren[0])
		let root = try declareExceptionClass(&runtime, "X::TypeCheck", attributes: [publicAttribute("got")])
		let holderNow = runtime.findType(named: "X::TypeCheck")
		let parentsBeforeAdopting = runtime.types.parents(of: oldChildren[0])
		runtime.adoptExceptionParents()
		#expect(parentsBefore == [oldRoot])
		#expect(holderNow == root)
		#expect(root != oldRoot)
		// Until the call the children still hang below the old class.
		#expect(parentsBeforeAdopting == [oldRoot])
		var newChildren: [TypeID] = []
		for name in typeCheckFamily {
			let found = runtime.findType(named: name)
			newChildren.append(try #require(found, "\(name)"))
		}
		for (position, name) in typeCheckFamily.enumerated() {
			let type = newChildren[position]
			let old = oldChildren[position]
			let underRoot = runtime.types.isSubtype(type, of: root)
			let underException = runtime.types.isSubtype(type, of: .exception)
			let isClass = runtime.types.isClass(type)
			let typeName = runtime.types.name(of: type)
			let oldHolder = runtime.findType(named: runtime.types.name(of: old))
			#expect(type != old, "\(name)")
			#expect(underRoot, "\(name)")
			#expect(underException, "\(name)")
			#expect(isClass, "\(name)")
			#expect(typeName == name)
			// The type the runtime started with has lost its name.
			#expect(oldHolder != old, "\(name)")
		}
		let assignmentParents = runtime.types.parents(of: newChildren[0])
		let bindingParents = runtime.types.parents(of: newChildren[1])
		let parameterParents = runtime.types.parents(of: newChildren[2])
		#expect(assignmentParents == [root])
		#expect(bindingParents == [root])
		#expect(parameterParents == [newChildren[1]])
	}

	@Test(arguments: HeapMode.allCases)
	func aSecondCallChangesNothing(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		_ = try takeOverTypeCheck(&runtime)
		let countAfterFirst = runtime.types.count
		var holders: [TypeID?] = []
		for name in typeCheckFamily {
			holders.append(runtime.findType(named: name))
		}
		runtime.adoptExceptionParents()
		var holdersAfter: [TypeID?] = []
		for name in typeCheckFamily {
			holdersAfter.append(runtime.findType(named: name))
		}
		let countAfterSecond = runtime.types.count
		#expect(countAfterSecond == countAfterFirst)
		#expect(holdersAfter == holders)
	}

	@Test(arguments: HeapMode.allCases)
	func nothingMovesWhenNoClassWasTakenOver(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let count = runtime.types.count
		var names = coreExceptionClassCases.map { $0.name }
		names.append(contentsOf: controlClassNames)
		var before: [TypeID?] = []
		for name in names {
			before.append(runtime.findType(named: name))
		}
		runtime.adoptExceptionParents()
		var after: [TypeID?] = []
		for name in names {
			after.append(runtime.findType(named: name))
		}
		let countAfter = runtime.types.count
		#expect(countAfter == count)
		#expect(after == before)
	}

	@Test(arguments: HeapMode.allCases)
	func theControlExceptionsAndTheOtherClassesAreNotTouched(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let untouched = controlClassNames + ["X::Method::NotFound", "X::Numeric::DivideByZero", "X::NYI"]
		var before: [(type: TypeID, parents: [TypeID])] = []
		for name in untouched {
			let found = runtime.findType(named: name)
			let type = try #require(found, "\(name)")
			before.append((type: type, parents: runtime.types.parents(of: type)))
		}
		_ = try takeOverTypeCheck(&runtime)
		for (position, name) in untouched.enumerated() {
			let found = runtime.findType(named: name)
			#expect(found == before[position].type, "\(name)")
			let parentsNow = runtime.types.parents(of: before[position].type)
			#expect(parentsNow == before[position].parents, "\(name)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aClassDeclaredByTheProgramKeepsItsOwnParents(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let oldRootFound = runtime.findType(named: "X::TypeCheck")
		let oldRoot = try #require(oldRootFound)
		let own = try declareExceptionClass(&runtime, "X::Own", parent: oldRoot)
		_ = try takeOverTypeCheck(&runtime)
		let holder = runtime.findType(named: "X::Own")
		#expect(holder == own)
		let ownParents = runtime.types.parents(of: own)
		#expect(ownParents == [oldRoot])
	}

	// MARK: raiseTypeCheck

	@Test(arguments: HeapMode.allCases)
	func theFailureOfABindingHoldsGotAndExpectedInTheAttributesOfTheTakenOverClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let root = try takeOverTypeCheck(&runtime)
		let code = try assembleTypedRoutine(&runtime, type: .int)
		let exception = try exceptionOfFailingCall(&runtime, code, .num(1.5))
		let foundType = runtime.findType(named: "X::TypeCheck::Binding::Parameter")
		let type = try #require(foundType)
		let got = try fieldValue(&runtime, exception, of: type, "got")
		let expected = try fieldValue(&runtime, exception, of: type, "expected")
		let isException = runtime.isException(exception)
		let typeName = runtime.typeName(of: exception)
		let underRoot = runtime.types.isSubtype(type, of: root)
		let message = runtime.exceptionMessage(of: exception)
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		#expect(isException)
		#expect(typeName == "X::TypeCheck::Binding::Parameter")
		#expect(underRoot)
		#expect(got == .num(1.5))
		#expect(expected == intObject)
		#expect(message.hasPrefix("Type check failed in binding to parameter '$x'; expected Int but got Num"))
	}

	@Test(arguments: HeapMode.allCases)
	func theFailureOfABindingIsAsBeforeWhenTheClassWasNotTakenOver(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTypedRoutine(&runtime, type: .int)
		let exception = try exceptionOfFailingCall(&runtime, code, .num(1.5))
		let foundType = runtime.findType(named: "X::TypeCheck::Binding::Parameter")
		let type = try #require(foundType)
		let isClass = runtime.types.isClass(type)
		let typeName = runtime.typeName(of: exception)
		let got = try invokeMethod(&runtime, "got", on: exception)
		let expected = try invokeMethod(&runtime, "expected", on: exception)
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		#expect(!isClass)
		#expect(typeName == "X::TypeCheck::Binding::Parameter")
		#expect(got == .num(1.5))
		#expect(expected == intObject)
	}
}
