// Tests of the construction plan beyond the order of `BUILD`, `TWEAK` and the
// defaults: required attributes, natively typed attributes that were given
// zero, a `Failure` that ends a construction, the constructor `Mu` offers
// beside `multi` constructors, the accessor traits and clones that replace
// containers.
//
// The expected values are the rules of the language written out by hand.
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

private func requiredMessage(_ name: String, _ reason: String = "") -> String {
	if reason.isEmpty {
		return "The attribute '\(name)' is required, but you did not provide a value for it."
	}
	return "The attribute '\(name)' is required because \(reason),\nbut you did not provide a value for it."
}

// The failure of a construction through `new`, `nil` when it succeeded.
private func constructionFault(
	_ runtime: inout Runtime,
	_ type: TypeID,
	_ initializers: [(name: String, value: Value)] = []
) -> InternalFault? {
	caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
		_ = try inner.instantiate(type, initializers)
	}
}

// A class with one attribute, required.
private func requiringClass(
	_ runtime: inout Runtime,
	_ declaration: AttributeDeclaration,
	reason: String = ""
) throws -> TypeID {
	let type = try runtime.declareClass(name: "A")
	let index = try newAttribute(&runtime, declaration, in: type)
	try runtime.requireAttribute(index, of: type, reason: reason)
	runtime.composeClass(type)
	return type
}

// A `Failure` of a division by zero, rooted.
private func rootedFailure(_ runtime: inout Runtime) -> Value {
	let exception = keepValue(&runtime, runtime.makeException(.divideByZero, message: "broken"))
	return keepValue(&runtime, runtime.makeFailure(exception))
}

// The code of a default that returns a constant of the program.
private func constantThunk(_ runtime: inout Runtime, _ value: Value) throws -> Value {
	var builder = CodeBuilder(name: "constant default", parameterCount: 1)
	let constant = builder.constant(rooted: value)
	let result = builder.newRegister()
	builder.emit(.loadConst, result, constant)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

/// The traits that say what the accessor of an attribute gives.
struct AccessorCase: Sendable, CustomTestStringConvertible {
	var attributeIsRW: Bool
	var attributeIsReadonly: Bool
	var classIsRW: Bool
	var gives: Bool

	var testDescription: String {
		"rw \(attributeIsRW), readonly \(attributeIsReadonly), class rw \(classIsRW)"
	}
}

private let accessorCases = [
	AccessorCase(attributeIsRW: false, attributeIsReadonly: false, classIsRW: false, gives: false),
	AccessorCase(attributeIsRW: true, attributeIsReadonly: false, classIsRW: false, gives: true),
	AccessorCase(attributeIsRW: false, attributeIsReadonly: false, classIsRW: true, gives: true),
	AccessorCase(attributeIsRW: false, attributeIsReadonly: true, classIsRW: true, gives: false),
]

/// A required attribute of a container or a native type.
struct RequiredCase: Sendable, CustomTestStringConvertible {
	var sigil: ParameterInfo.Sigil
	var native: ParameterInfo.Native
	var name: String

	var testDescription: String { name }
}

private let requiredCases = [
	RequiredCase(sigil: .scalar, native: .none, name: "$!x"),
	RequiredCase(sigil: .array, native: .none, name: "@!x"),
	RequiredCase(sigil: .hash, native: .none, name: "%!x"),
	RequiredCase(sigil: .code, native: .none, name: "&!x"),
	RequiredCase(sigil: .scalar, native: .int, name: "$!x"),
	RequiredCase(sigil: .scalar, native: .num, name: "$!x"),
	RequiredCase(sigil: .scalar, native: .str, name: "$!x"),
	RequiredCase(sigil: .array, native: .int, name: "@!x"),
]

@Suite("Construction: required attributes, zeros, failures, clones")
struct ConstructionPlanTests {
	// MARK: The steps

	@Test(arguments: HeapMode.allCases)
	func theRequirementStandsBetweenTheNamedArgumentsAndTheDefaults(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let x = try publicScalar(&runtime, "x", in: type)
		let y = try publicScalar(&runtime, "y", in: type)
		try runtime.requireAttribute(x, of: type)
		try runtime.setAttributeDefault(try intThunk(&runtime, 1), forAttribute: y, of: type)
		try runtime.addSubmethod("TWEAK", to: type, try tagMethod(&runtime, type, 1))
		runtime.composeClass(type)
		let plan = runtime.constructionPlan(of: type)
		#expect(plan.map { $0.kind } == [.initialize, .require, .applyDefault, .tweak])
		#expect(plan[1].attribute == x)
	}

	@Test(arguments: HeapMode.allCases)
	func aRequirementCanBeTakenBack(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let x = try publicScalar(&runtime, "x", in: type)
		let none = runtime.requirement(ofAttribute: x, of: type)
		try runtime.requireAttribute(x, of: type, reason: "of this")
		let reason = runtime.requirement(ofAttribute: x, of: type)
		try runtime.requireAttribute(x, of: type, isRequired: false)
		let back = runtime.requirement(ofAttribute: x, of: type)
		runtime.composeClass(type)
		let fault = constructionFault(&runtime, type)
		let missing = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			try inner.requireAttribute(9, of: type)
		}
		#expect(none == nil)
		#expect(reason == "of this")
		#expect(back == nil)
		#expect(fault == nil)
		#expect(missing != nil)
	}

	// MARK: Required attributes

	@Test(arguments: HeapMode.allCases, requiredCases)
	func aMissingRequiredAttributeFails(mode: HeapMode, testCase: RequiredCase) throws {
		var runtime = try makeVMRuntime(mode)
		let declaration = AttributeDeclaration(
			name: "x", sigil: testCase.sigil, isPublic: true, native: testCase.native)
		let type = try requiringClass(&runtime, declaration)
		let fault = constructionFault(&runtime, type)
		#expect(fault?.typeName == "X::Attribute::Required")
		#expect(fault?.message == requiredMessage(testCase.name))
		#expect(fault?.fields == [FaultField("name", .string(testCase.name)), FaultField("why", .integer(1))])
	}

	@Test(arguments: HeapMode.allCases)
	func theReasonOfARequirementIsPartOfTheFailure(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try requiringClass(&runtime, AttributeDeclaration(name: "x", isPublic: true), reason: "it matters")
		let fault = constructionFault(&runtime, type)
		#expect(fault?.message == requiredMessage("$!x", "it matters"))
		#expect(fault?.fields == [FaultField("name", .string("$!x")), FaultField("why", .string("it matters"))])
	}

	@Test(arguments: HeapMode.allCases)
	func aRequiredAttributeThatWasGivenPasses(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try requiringClass(&runtime, AttributeDeclaration(name: "x", isPublic: true))
		let any = typeValue(&runtime, .any)
		// Any value counts, a type object too.
		let fault = constructionFault(&runtime, type, [("x", any)])
		#expect(fault == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aPrivateRequiredAttributeCannotBeGivenFromOutside(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try requiringClass(&runtime, AttributeDeclaration(name: "x"))
		let fault = constructionFault(&runtime, type, [("x", .int(1))])
		#expect(fault?.typeName == "X::Attribute::Required")
	}

	@Test(arguments: HeapMode.allCases)
	func aBuildThatGivesNothingFailsTheRequirementDespiteTheArgument(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let x = try publicScalar(&runtime, "x", in: type)
		try runtime.requireAttribute(x, of: type)
		try runtime.addSubmethod("BUILD", to: type, try tagMethod(&runtime, type, 1))
		runtime.composeClass(type)
		let fault = constructionFault(&runtime, type, [("x", .int(1))])
		#expect(fault?.typeName == "X::Attribute::Required")
	}

	@Test(arguments: HeapMode.allCases)
	func whatBuildAssignsSatisfiesTheRequirement(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let x = try publicScalar(&runtime, "x", in: type)
		try runtime.requireAttribute(x, of: type)
		let owner = type
		let assigns = runtime.registerRoutine("test:assign") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			let container = try inner.attribute(of: arguments[0], declaredBy: owner, index: x)
			try inner.assign(.int(4), to: container)
			return .int(0)
		}
		try runtime.addSubmethod("BUILD", to: type, try nativeMethod(&runtime, type, assigns))
		runtime.composeClass(type)
		let object = try madeInstance(&runtime, type)
		let value = try attributeRead(&runtime, object, type, x)
		#expect(value == .int(4))
	}

	@Test(arguments: HeapMode.allCases)
	func neitherADefaultNorTweakSavesAMissingAttribute(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let recorder = TagRecorder()
		let logger = installTagRecorder(&runtime, recorder)
		let type = try runtime.declareClass(name: "A")
		let x = try publicScalar(&runtime, "x", in: type)
		try runtime.requireAttribute(x, of: type)
		try runtime.setAttributeDefault(try intThunk(&runtime, 1), forAttribute: x, of: type)
		try runtime.addSubmethod("TWEAK", to: type, try tagMethod(&runtime, type, 1, logger: logger))
		runtime.composeClass(type)
		let fault = constructionFault(&runtime, type)
		#expect(fault?.typeName == "X::Attribute::Required")
		#expect(recorder.tags.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func theParentIsBuiltBeforeTheRequirementOfTheChildFails(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let recorder = TagRecorder()
		let logger = installTagRecorder(&runtime, recorder)
		let parent = try runtime.declareClass(name: "Parent")
		try runtime.addSubmethod("TWEAK", to: parent, try tagMethod(&runtime, parent, 1, logger: logger))
		runtime.composeClass(parent)
		let child = try runtime.declareClass(name: "Child", parents: [parent])
		let x = try publicScalar(&runtime, "x", in: child)
		try runtime.requireAttribute(x, of: child)
		runtime.composeClass(child)
		let fault = constructionFault(&runtime, child)
		#expect(fault?.typeName == "X::Attribute::Required")
		#expect(recorder.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func theNativeRequiresTheAttributeAndTheReasonDecides(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let names = ["bare", "text", "empty", "off", "number"]
		var indexes: [Int] = []
		for name in names {
			indexes.append(try publicScalar(&runtime, name, in: type))
		}
		let one = try assembleRoutineCall(&runtime, Runtime.requireAttributeRoutineName, argumentCount: 1)
		let two = try assembleRoutineCall(&runtime, Runtime.requireAttributeRoutineName, argumentCount: 2)
		let keys = indexes.map { Value.int(Runtime.attributeKey(declaredBy: type, index: $0)) }
		let text = rootedString(&runtime, "why not")
		let empty = rootedString(&runtime, "")
		_ = runCode(&runtime, one, [keys[0]])
		_ = runCode(&runtime, two, [keys[1], text])
		_ = runCode(&runtime, two, [keys[2], empty])
		_ = runCode(&runtime, two, [keys[3], .bool(false)])
		_ = runCode(&runtime, two, [keys[4], .int(42)])
		var answers: [String?] = []
		for index in indexes {
			answers.append(runtime.requirement(ofAttribute: index, of: type))
		}
		#expect(answers == ["", "why not", nil, nil, ""])
	}

	// MARK: Natively typed attributes given zero

	@Test(arguments: HeapMode.allCases)
	func aZeroThatWasGivenWinsOverTheDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let i = try newAttribute(&runtime, AttributeDeclaration(name: "i", isPublic: true, native: .int), in: type)
		let n = try newAttribute(&runtime, AttributeDeclaration(name: "n", isPublic: true, native: .num), in: type)
		let s = try newAttribute(&runtime, AttributeDeclaration(name: "s", isPublic: true, native: .str), in: type)
		try runtime.setAttributeDefault(try intThunk(&runtime, 7), forAttribute: i, of: type)
		let number = keepValue(&runtime, Value.num(1.5))
		try runtime.setAttributeDefault(try constantThunk(&runtime, number), forAttribute: n, of: type)
		let word = rootedString(&runtime, "z")
		try runtime.setAttributeDefault(try constantThunk(&runtime, word), forAttribute: s, of: type)
		runtime.composeClass(type)
		let empty = rootedString(&runtime, "")
		let given = try madeInstance(&runtime, type, [("i", .int(0)), ("n", .num(0)), ("s", empty)])
		let plain = try madeInstance(&runtime, type)
		let givenInt = try attributeRead(&runtime, given, type, i)
		let givenNum = try attributeRead(&runtime, given, type, n)
		let givenStr = try attributeRead(&runtime, given, type, s)
		let givenText = runtime.heap.string(of: givenStr)
		let plainInt = try attributeRead(&runtime, plain, type, i)
		let plainNum = try attributeRead(&runtime, plain, type, n)
		let isSet = try runtime.isAttributeSet(of: given, declaredBy: type, index: i)
		#expect(givenInt == .int(0))
		#expect(givenNum == .num(0))
		#expect(givenText == "")
		#expect(plainInt == .int(7))
		#expect(plainNum == .num(1.5))
		#expect(isSet)
	}

	@Test(arguments: HeapMode.allCases)
	func anAssignedZeroSatisfiesTheRequirement(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try requiringClass(&runtime, AttributeDeclaration(name: "x", isPublic: true, native: .int))
		let fault = constructionFault(&runtime, type, [("x", .int(0))])
		#expect(fault == nil)
	}

	// MARK: A Failure ends the construction

	@Test(arguments: HeapMode.allCases, ["BUILD", "TWEAK"])
	func aFailureFromBuildOrTweakIsTheResultOfNew(mode: HeapMode, name: String) throws {
		var runtime = try makeVMRuntime(mode)
		let recorder = TagRecorder()
		let logger = installTagRecorder(&runtime, recorder)
		let failure = rootedFailure(&runtime)
		let fails = runtime.registerRoutine("test:fail") { (_: inout Runtime, _: Arguments) throws(Raise) -> Value in
			failure
		}
		let parent = try runtime.declareClass(name: "Parent")
		try runtime.addSubmethod(name, to: parent, try nativeMethod(&runtime, parent, fails))
		runtime.composeClass(parent)
		let child = try runtime.declareClass(name: "Child", parents: [parent])
		try runtime.addSubmethod("BUILD", to: child, try tagMethod(&runtime, child, 1, logger: logger))
		runtime.composeClass(child)
		let object = try madeInstance(&runtime, child)
		let isFailure = runtime.isFailure(object)
		#expect(isFailure)
		#expect(object == failure)
		#expect(recorder.tags.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureFromADefaultIsTheValueOfTheAttribute(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let failure = rootedFailure(&runtime)
		let type = try runtime.declareClass(name: "A")
		let x = try publicScalar(&runtime, "x", in: type)
		try runtime.setAttributeDefault(try constantThunk(&runtime, failure), forAttribute: x, of: type)
		runtime.composeClass(type)
		let object = try madeInstance(&runtime, type)
		let isObjectFailure = runtime.isFailure(object)
		let value = try attributeRead(&runtime, object, type, x)
		let isValueFailure = runtime.isFailure(value)
		#expect(!isObjectFailure)
		#expect(isValueFailure)
	}

	// MARK: The constructor of Mu beside multi constructors

	@Test(arguments: HeapMode.allCases)
	func namedArgumentsAloneStillConstructBesideAMultiNew(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let y = try publicScalar(&runtime, "y", in: type)
		try runtime.addMultiMethod("new", to: type, try tagCandidate(&runtime, type, .int, 9))
		runtime.composeClass(type)
		let object = try madeInstance(&runtime, type, [("y", .int(3))])
		let kind = runtime.heap.typeID(of: object)
		let value = try attributeRead(&runtime, object, type, y)
		let typeObject = typeValue(&runtime, type)
		let own = methodOutcome(&runtime, "new", on: typeObject, [.int(5)])
		#expect(kind == type)
		#expect(value == .int(3))
		#expect(own.returned == .int(9))
	}

	@Test(arguments: HeapMode.allCases)
	func aMultiNewWithARequiredNamedArgumentIsChosenWhenItIsPassed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		_ = try publicScalar(&runtime, "y", in: type)
		var builder = CodeBuilder(name: "new with x", parameterCount: 2)
		builder.closureType = .method
		builder.bindsSignature = true
		builder.declareParameter(0, name: "self", type: type)
		var named = ParameterInfo(name: "$x", type: .any)
		named.kind = .named
		named.names = [runtime.symbols.intern("x")]
		builder.declareParameter(1, named)
		let result = builder.newRegister()
		builder.emitLoadInt(result, 9)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		try runtime.addMultiMethod("new", to: type, makeRootedClosure(&runtime, of: code.ref))
		runtime.composeClass(type)
		let chosen = try madeInstance(&runtime, type, [("x", .int(1))])
		let other = try madeInstance(&runtime, type, [("y", .int(2))])
		let otherType = runtime.heap.typeID(of: other)
		#expect(chosen == .int(9))
		#expect(otherType == type)
	}

	// MARK: Accessor traits

	@Test(arguments: HeapMode.allCases, accessorCases)
	func theAccessorGivesTheContainerByTheTraits(mode: HeapMode, testCase: AccessorCase) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let declaration = AttributeDeclaration(
			name: "x", isPublic: true, isRW: testCase.attributeIsRW, isReadonly: testCase.attributeIsReadonly)
		let x = try newAttribute(&runtime, declaration, in: type)
		// The trait of the class may come behind the attribute.
		if testCase.classIsRW {
			runtime.setClassRW(type)
		}
		runtime.composeClass(type)
		let gives = runtime.accessorIsRW(ofAttribute: x, of: type)
		let classIsRW = runtime.isClassRW(type)
		let native = try assembleRoutineCall(&runtime, Runtime.accessorIsRWRoutineName, argumentCount: 1)
		let outcome = runCode(&runtime, native, [.int(Runtime.attributeKey(declaredBy: type, index: x))])
		#expect(gives == testCase.gives)
		#expect(classIsRW == testCase.classIsRW)
		#expect(outcome.returned == .bool(testCase.gives))
	}

	@Test(arguments: HeapMode.allCases)
	func theTraitOfAClassIsNotInherited(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try runtime.declareClass(name: "Parent")
		let p = try publicScalar(&runtime, "p", in: parent)
		runtime.composeClass(parent)
		let child = try runtime.declareClass(name: "Child", parents: [parent])
		let c = try publicScalar(&runtime, "c", in: child)
		runtime.composeClass(child)
		runtime.setClassRW(parent)
		let ofParent = runtime.accessorIsRW(ofAttribute: p, of: parent)
		let ofChild = runtime.accessorIsRW(ofAttribute: c, of: child)
		let childIsRW = runtime.isClassRW(child)
		#expect(ofParent)
		#expect(!ofChild)
		#expect(!childIsRW)
	}

	// MARK: Clones with new values

	@Test(arguments: HeapMode.allCases)
	func aCloneGivenAnArrayAndAHashHasItsOwn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let list = try newAttribute(&runtime, AttributeDeclaration(name: "a", sigil: .array, isPublic: true), in: type)
		let map = try newAttribute(&runtime, AttributeDeclaration(name: "h", sigil: .hash, isPublic: true), in: type)
		runtime.composeClass(type)
		let first = keepValue(&runtime, runtime.makeList([.int(1)]))
		let original = try madeInstance(&runtime, type, [("a", first)])
		let originalList = try runtime.attribute(of: original, declaredBy: type, index: list)
		let originalHash = try runtime.attribute(of: original, declaredBy: type, index: map)
		let second = keepValue(&runtime, runtime.makeList([.int(2), .int(3)]))
		let entries = keepValue(&runtime, runtime.makeHash())
		try runtime.hashStore(entries.ref, key: "k", .int(1))
		let replacements = keepValue(&runtime, runtime.makeHash())
		try runtime.hashStore(replacements.ref, key: "a", second)
		try runtime.hashStore(replacements.ref, key: "h", entries)
		let clone = keepValue(&runtime, try runtime.clone(original, replacing: replacements))
		let cloneList = try runtime.attribute(of: clone, declaredBy: type, index: list)
		let cloneHash = try runtime.attribute(of: clone, declaredBy: type, index: map)
		let originalCount = runtime.heap.listCount(originalList.ref)
		let cloneCount = runtime.heap.listCount(cloneList.ref)
		let originalKeys = runtime.heap.hashCount(originalHash.ref)
		let cloneKeys = runtime.heap.hashCount(cloneHash.ref)
		#expect(cloneList != originalList)
		#expect(cloneHash != originalHash)
		#expect(originalCount == 1)
		#expect(cloneCount == 2)
		#expect(originalKeys == 0)
		#expect(cloneKeys == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func aCloneOfAnAttributeWithATypeOfItsOwnGetsANewObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let recorder = TagRecorder()
		let logger = installTagRecorder(&runtime, recorder)
		// The type of the attribute takes the value through `STORE`.
		let box = try runtime.declareClass(name: "Box")
		var builder = CodeBuilder(name: "STORE", parameterCount: 2)
		builder.closureType = .method
		builder.declareParameter(0, name: "self", type: box)
		builder.declareParameter(1, name: "$value", type: .any)
		let window = builder.newRegister()
		builder.emitLoadInt(window, 1)
		builder.emitCallNative(logger, window, argumentCount: 1)
		builder.emit(.ret, window)
		let code = try assembleCode(&runtime, builder)
		try runtime.addCodeMethod("STORE", to: box, makeRootedClosure(&runtime, of: code.ref))
		runtime.composeClass(box)
		let type = try runtime.declareClass(name: "A")
		let held = try newAttribute(&runtime, AttributeDeclaration(name: "s", sigil: .hash, isPublic: true), in: type)
		try runtime.setAttributeContainerType(typeValue(&runtime, box), forAttribute: held, of: type)
		runtime.composeClass(type)
		let original = try madeInstance(&runtime, type)
		let originalBox = try runtime.attribute(of: original, declaredBy: type, index: held)
		let replacements = keepValue(&runtime, runtime.makeHash())
		try runtime.hashStore(replacements.ref, key: "s", .int(5))
		let clone = keepValue(&runtime, try runtime.clone(original, replacing: replacements))
		let cloneBox = try runtime.attribute(of: clone, declaredBy: type, index: held)
		let stillBox = try runtime.attribute(of: original, declaredBy: type, index: held)
		let cloneBoxType = runtime.heap.typeID(of: cloneBox)
		#expect(cloneBox != originalBox)
		#expect(stillBox == originalBox)
		#expect(cloneBoxType == box)
		#expect(recorder.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func aCloneOfAShapedArrayKeepsTheShape(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let model = keepValue(&runtime, try runtime.makeShapedArray(shape: [3]))
		let type = try runtime.declareClass(name: "A")
		let held = try newAttribute(&runtime, AttributeDeclaration(name: "a", sigil: .array, isPublic: true), in: type)
		try runtime.setAttributeContainerType(model, forAttribute: held, of: type)
		runtime.composeClass(type)
		let original = try madeInstance(&runtime, type)
		let originalArray = try runtime.attribute(of: original, declaredBy: type, index: held)
		let values = keepValue(&runtime, runtime.makeList([.int(1), .int(2)]))
		let replacements = keepValue(&runtime, runtime.makeHash())
		try runtime.hashStore(replacements.ref, key: "a", values)
		let clone = keepValue(&runtime, try runtime.clone(original, replacing: replacements))
		let cloneArray = try runtime.attribute(of: clone, declaredBy: type, index: held)
		let shape = runtime.shape(of: cloneArray.ref)
		let originalShape = runtime.shape(of: originalArray.ref)
		#expect(cloneArray != originalArray)
		#expect(shape == [3])
		#expect(originalShape == [3])
	}

	@Test(arguments: HeapMode.allCases)
	func aCloneDoesNotCheckTheRequirement(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try requiringClass(&runtime, AttributeDeclaration(name: "x", isPublic: true))
		let object = keepValue(&runtime, try runtime.makeInstance(of: type))
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			_ = try inner.clone(object)
		}
		#expect(fault == nil)
	}
}
