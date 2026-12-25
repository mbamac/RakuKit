// Tests of the metamodel of classes: declaring classes and their linearization,
// the attributes and the layout of an instance, submethods that are not
// inherited, `multi` methods of a class and their inheritance, the plan of
// construction and the order it runs in, instances and clones, and the
// metaobject.
//
// Every test runs with the plain heap and with the stress heap, which
// collects before every allocation. A value that comes out of an allocating
// call is rooted before the next call.

import RakuKitCore
import Testing

// MARK: Helpers

/// The tags the logging methods of a test have written, in order.
final class TagLog {
	var tags: [Int64] = []
}

// Registers the native function the logging methods call. It takes one
// argument, the tag, and appends it to the log. A method of `Mu` only because
// that is the way to register a native function; no test calls it by name.
private func installLogger(_ runtime: inout Runtime, _ log: TagLog) -> NativeID {
	runtime.addMethod("testLog", to: .mu) { _, arguments in
		log.tags.append(arguments[0].intValue)
		return Value.int(0)
	}
}

// A method of `owner` that returns its tag; with a logger it first writes the
// tag to the log. It takes the invocant and ignores named arguments, as the
// methods a class body makes do, so that it can serve as `BUILD` and `TWEAK`.
private func makeMethod(
	_ runtime: inout Runtime,
	owner: TypeID,
	tag: Int64,
	logger: NativeID? = nil
) throws -> Value {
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

// A `multi` candidate of a method: the invocant of the class and, when
// `argument` is given, one more parameter of that type. Returns its tag.
private func makeCandidate(
	_ runtime: inout Runtime,
	owner: TypeID,
	argument: TypeID? = nil,
	tag: Int64
) throws -> Value {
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

// The code of a default value: takes the object and returns a number.
private func makeThunk(_ runtime: inout Runtime, value: Int64) throws -> Value {
	var builder = CodeBuilder(name: "default \(value)", parameterCount: 1)
	let result = builder.newRegister()
	builder.emitLoadInt(result, value)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

private func typeObjectValue(_ runtime: inout Runtime, _ type: TypeID) -> Value {
	.object(runtime.types.typeObject(of: type))
}

// What a method call ends in.
private func callOutcome(
	_ runtime: inout Runtime,
	_ name: String,
	on invocant: Value,
	_ arguments: [Value] = []
) -> RunOutcome {
	let symbol = runtime.symbols.intern(name)
	do throws(Raise) {
		let value = try runtime.callMethod(symbol, on: invocant, arguments)
		// The result of a call is not rooted; later calls would free it.
		return .value(keepValue(&runtime, value))
	} catch {
		let fault = runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
		return .fault(fault)
	}
}

// What a construction through `new` ends in; the object is rooted.
private func instantiateOutcome(
	_ runtime: inout Runtime,
	_ type: TypeID,
	_ initializers: [(name: String, value: Value)] = []
) -> RunOutcome {
	do throws(Raise) {
		let value = try runtime.instantiate(type, initializers)
		return .value(keepValue(&runtime, value))
	} catch {
		let fault = runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
		return .fault(fault)
	}
}

private func instance(_ runtime: inout Runtime, _ type: TypeID, _ initializers: [(name: String, value: Value)] = []) throws -> Value {
	let outcome = instantiateOutcome(&runtime, type, initializers)
	return try #require(outcome.returned, "an instance of \(runtime.types.name(of: type))")
}

// The failure of reading an attribute.
private func attributeFault(_ runtime: inout Runtime, _ object: Value, _ owner: TypeID, _ index: Int) -> InternalFault? {
	do throws(Raise) {
		_ = try runtime.attribute(of: object, declaredBy: owner, index: index)
		return nil
	} catch {
		return runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
	}
}

// The failure of declaring a class.
private func declareFault(_ runtime: inout Runtime, _ name: String, _ parents: [TypeID]) -> TypeDefinitionError? {
	do {
		_ = try runtime.declareClass(name: name, parents: parents)
		return nil
	} catch {
		return error as? TypeDefinitionError
	}
}

private func declare(_ runtime: inout Runtime, _ name: String, _ parents: [TypeID] = []) throws -> TypeID {
	try runtime.declareClass(name: name, parents: parents)
}

private func names(_ runtime: borrowing Runtime, _ types: [TypeID]) -> [String] {
	types.map { runtime.types.name(of: $0) }
}

private func kinds(_ plan: [ConstructionStep]) -> [ConstructionStep.Kind] {
	plan.map { $0.kind }
}

@Suite("Classes")
struct ClassTests {
	// MARK: Declaring a class

	@Test(arguments: HeapMode.allCases)
	func aClassWithoutParentsInheritsFromAny(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		let mro = runtime.types.mro(of: point)
		let isClass = runtime.types.isClass(point)
		let inPlace = runtime.types.recordFieldsAreInPlace(point)
		#expect(mro == [point, .any, .mu])
		#expect(isClass)
		#expect(inPlace)
	}

	@Test(arguments: HeapMode.allCases)
	func aBuiltInTypeIsNoClass(mode: HeapMode) throws {
		let runtime = try makeVMRuntime(mode)
		let isInt = runtime.types.isClass(.int)
		let isAny = runtime.types.isClass(.any)
		#expect(!isInt)
		#expect(!isAny)
	}

	@Test(arguments: HeapMode.allCases)
	func oneParentGivesTheLinearOrder(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Parent")
		let child = try declare(&runtime, "Child", [parent])
		let mro = runtime.types.mro(of: child)
		let subtype = runtime.types.isSubtype(child, of: parent)
		let reverse = runtime.types.isSubtype(parent, of: child)
		#expect(mro == [child, parent, .any, .mu])
		#expect(subtype)
		#expect(!reverse)
	}

	@Test(arguments: HeapMode.allCases)
	func severalParentsKeepTheirDeclarationOrder(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try declare(&runtime, "A")
		let second = try declare(&runtime, "B")
		let both = try declare(&runtime, "C", [first, second])
		let swapped = try declare(&runtime, "D", [second, first])
		let mro = runtime.types.mro(of: both)
		let swappedMro = runtime.types.mro(of: swapped)
		#expect(mro == [both, first, second, .any, .mu])
		#expect(swappedMro == [swapped, second, first, .any, .mu])
	}

	@Test(arguments: HeapMode.allCases)
	func aDiamondLinearizesWithTheCommonAncestorLast(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B", [a])
		let c = try declare(&runtime, "C", [a])
		let d = try declare(&runtime, "D", [b, c])
		let mro = runtime.types.mro(of: d)
		let spelled = names(runtime, mro)
		#expect(mro == [d, b, c, a, .any, .mu])
		#expect(spelled == ["D", "B", "C", "A", "Any", "Mu"])
	}

	@Test(arguments: HeapMode.allCases)
	func aLargerHierarchyLinearizesAsC3Does(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B", [a])
		let c = try declare(&runtime, "C", [a])
		let d = try declare(&runtime, "D", [b, c])
		let e = try declare(&runtime, "E", [c])
		let f = try declare(&runtime, "F", [d, e])
		let mro = runtime.types.mro(of: f)
		let spelled = names(runtime, mro)
		#expect(spelled == ["F", "D", "B", "E", "C", "A", "Any", "Mu"])
	}

	@Test(arguments: HeapMode.allCases)
	func parentsInAnOrderTheirOwnHierarchyContradictsAreRefused(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B", [a])
		let error = declareFault(&runtime, "C", [a, b])
		let found = runtime.findType(named: "C")
		var isInconsistent = false
		if case .inconsistentHierarchy? = error {
			isInconsistent = true
		}
		#expect(isInconsistent)
		#expect(found == nil)
	}

	// MARK: Attributes and layout

	@Test(arguments: HeapMode.allCases)
	func attributesGetIndexesInDeclarationOrder(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		let x = runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: point)
		let y = runtime.declareAttribute(AttributeDeclaration(name: "y"), in: point)
		let list = runtime.declareAttribute(AttributeDeclaration(name: "x", sigil: .array), in: point)
		let declared = runtime.types.attributes(of: point)
		let indexOfY = runtime.types.attributeIndex(named: "y", sigil: .scalar, in: point)
		let indexOfList = runtime.types.attributeIndex(named: "x", sigil: .array, in: point)
		let missing = runtime.types.attributeIndex(named: "z", sigil: .scalar, in: point)
		#expect(x == 0)
		#expect(y == 1)
		#expect(list == 2)
		#expect(declared.map { $0.name } == ["x", "y", "x"])
		#expect(declared[0].isPublic)
		#expect(!declared[1].isPublic)
		#expect(declared[2].variableName == "@!x")
		#expect(indexOfY == 1)
		#expect(indexOfList == 2)
		#expect(missing == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func anAttributeDeclaredTwiceIsRefused(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		let first = runtime.declareAttribute(AttributeDeclaration(name: "x"), in: point)
		let second = runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: point)
		let count = runtime.types.attributes(of: point).count
		#expect(first == 0)
		#expect(second == nil)
		#expect(count == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func theSlotsOfAChildFollowTheSlotsOfItsParent(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Parent")
		let child = try declare(&runtime, "Child", [parent])
		runtime.declareAttribute(AttributeDeclaration(name: "a"), in: parent)
		runtime.declareAttribute(AttributeDeclaration(name: "b"), in: parent)
		runtime.declareAttribute(AttributeDeclaration(name: "c"), in: child)
		let parentCount = runtime.types.slotCount(of: parent)
		let childCount = runtime.types.slotCount(of: child)
		let a = runtime.types.slot(ofAttribute: 0, declaredBy: parent, in: child)
		let b = runtime.types.slot(ofAttribute: 1, declaredBy: parent, in: child)
		let c = runtime.types.slot(ofAttribute: 0, declaredBy: child, in: child)
		let aInParent = runtime.types.slot(ofAttribute: 0, declaredBy: parent, in: parent)
		let cInParent = runtime.types.slot(ofAttribute: 0, declaredBy: child, in: parent)
		let inPlace = runtime.types.recordFieldsAreInPlace(child)
		#expect(parentCount == 2)
		#expect(childCount == 3)
		#expect([a, b, c] == [0, 1, 2])
		#expect(aInParent == 0)
		#expect(cInParent == -1)
		#expect(inPlace)
	}

	@Test(arguments: HeapMode.allCases)
	func aParentAndAChildMayDeclareTheSameName(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Parent")
		let child = try declare(&runtime, "Child", [parent])
		let inParent = runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: parent)
		let inChild = runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: child)
		let parentIndex = try #require(inParent)
		let childIndex = try #require(inChild)
		let parentSlot = runtime.types.slot(ofAttribute: parentIndex, declaredBy: parent, in: child)
		let childSlot = runtime.types.slot(ofAttribute: childIndex, declaredBy: child, in: child)
		let count = runtime.types.slotCount(of: child)
		let object = keepValue(&runtime, try runtime.makeInstance(of: child))
		keepValue(&runtime, object)
		let parentContainer = try runtime.attribute(of: object, declaredBy: parent, index: 0)
		let childContainer = try runtime.attribute(of: object, declaredBy: child, index: 0)
		try runtime.assign(.int(1), to: parentContainer)
		try runtime.assign(.int(2), to: childContainer)
		let parentValue = try runtime.attributeValue(of: object, declaredBy: parent, index: 0)
		let childValue = try runtime.attributeValue(of: object, declaredBy: child, index: 0)
		#expect(parentSlot != childSlot)
		#expect(count == 2)
		#expect(parentValue == .int(1))
		#expect(childValue == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func theRowOfAClassMovesWithSeveralParents(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B")
		let c = try declare(&runtime, "C", [a, b])
		runtime.declareAttribute(AttributeDeclaration(name: "x"), in: a)
		runtime.declareAttribute(AttributeDeclaration(name: "x"), in: b)
		runtime.declareAttribute(AttributeDeclaration(name: "x"), in: c)
		// The most distant ancestor comes first: B, A, C.
		let aInC = runtime.types.slot(ofAttribute: 0, declaredBy: a, in: c)
		let bInC = runtime.types.slot(ofAttribute: 0, declaredBy: b, in: c)
		let cInC = runtime.types.slot(ofAttribute: 0, declaredBy: c, in: c)
		let aInA = runtime.types.slot(ofAttribute: 0, declaredBy: a, in: a)
		let bInA = runtime.types.slot(ofAttribute: 0, declaredBy: b, in: a)
		#expect([bInC, aInC, cInC] == [0, 1, 2])
		#expect(aInA == 0)
		#expect(bInA == -1)
	}

	@Test(arguments: HeapMode.allCases)
	func theLayoutIsComputedAgainAfterAnAttributeIsAdded(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Parent")
		let child = try declare(&runtime, "Child", [parent])
		runtime.declareAttribute(AttributeDeclaration(name: "c"), in: child)
		let before = runtime.types.slot(ofAttribute: 0, declaredBy: child, in: child)
		runtime.declareAttribute(AttributeDeclaration(name: "p"), in: parent)
		let after = runtime.types.slot(ofAttribute: 0, declaredBy: child, in: child)
		let count = runtime.types.slotCount(of: child)
		#expect(before == 0)
		#expect(after == 1)
		#expect(count == 2)
	}

	// MARK: Reading and writing attributes

	@Test(arguments: HeapMode.allCases)
	func anUntouchedScalarAttributeReadsAsAnyWithoutMakingAContainer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		runtime.declareAttribute(AttributeDeclaration(name: "x"), in: point)
		let object = keepValue(&runtime, try runtime.makeInstance(of: point))
		let value = try runtime.attributeValue(of: object, declaredBy: point, index: 0)
		let isSet = try runtime.isAttributeSet(of: object, declaredBy: point, index: 0)
		let expected = typeObjectValue(&runtime, .any)
		#expect(value == expected)
		#expect(!isSet)
		let container = try runtime.attribute(of: object, declaredBy: point, index: 0)
		let stillUnset = try runtime.isAttributeSet(of: object, declaredBy: point, index: 0)
		let again = try runtime.attribute(of: object, declaredBy: point, index: 0)
		#expect(container.isContainer)
		#expect(!stillUnset)
		#expect(again == container)
	}

	@Test(arguments: HeapMode.allCases)
	func anAssignmentGivesAnAttributeAValue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		runtime.declareAttribute(AttributeDeclaration(name: "x"), in: point)
		let object = keepValue(&runtime, try runtime.makeInstance(of: point))
		let container = try runtime.attribute(of: object, declaredBy: point, index: 0)
		try runtime.assign(.int(7), to: container)
		let isSet = try runtime.isAttributeSet(of: object, declaredBy: point, index: 0)
		let value = try runtime.attributeValue(of: object, declaredBy: point, index: 0)
		#expect(isSet)
		#expect(value == .int(7))
	}

	@Test(arguments: HeapMode.allCases)
	func assigningAnyCountsAsGivingAValue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		runtime.declareAttribute(AttributeDeclaration(name: "x"), in: point)
		let object = keepValue(&runtime, try runtime.makeInstance(of: point))
		let container = try runtime.attribute(of: object, declaredBy: point, index: 0)
		let any = typeObjectValue(&runtime, .any)
		try runtime.assign(any, to: container)
		let isSet = try runtime.isAttributeSet(of: object, declaredBy: point, index: 0)
		#expect(isSet)
	}

	@Test(arguments: HeapMode.allCases)
	func nativeAttributesStartAtZeroAndCountAsSetWhenTheyHoldMore(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let holder = try declare(&runtime, "Holder")
		runtime.declareAttribute(AttributeDeclaration(name: "i", native: .int), in: holder)
		runtime.declareAttribute(AttributeDeclaration(name: "n", native: .num), in: holder)
		let object = keepValue(&runtime, try runtime.makeInstance(of: holder))
		let integer = try runtime.attributeValue(of: object, declaredBy: holder, index: 0)
		let number = try runtime.attributeValue(of: object, declaredBy: holder, index: 1)
		let integerSet = try runtime.isAttributeSet(of: object, declaredBy: holder, index: 0)
		let numberSet = try runtime.isAttributeSet(of: object, declaredBy: holder, index: 1)
		#expect(integer == .int(0))
		#expect(number == .num(0))
		#expect(!integerSet)
		#expect(!numberSet)
		let container = try runtime.attribute(of: object, declaredBy: holder, index: 0)
		try runtime.assign(.int(5), to: container)
		let nowSet = try runtime.isAttributeSet(of: object, declaredBy: holder, index: 0)
		let stored = try runtime.attributeValue(of: object, declaredBy: holder, index: 0)
		#expect(nowSet)
		#expect(stored == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func arrayAndHashAttributesAreMadeWhenFirstTouched(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let holder = try declare(&runtime, "Holder")
		runtime.declareAttribute(AttributeDeclaration(name: "a", sigil: .array), in: holder)
		runtime.declareAttribute(AttributeDeclaration(name: "h", sigil: .hash), in: holder)
		let object = keepValue(&runtime, try runtime.makeInstance(of: holder))
		let array = try runtime.attribute(of: object, declaredBy: holder, index: 0)
		let hash = try runtime.attribute(of: object, declaredBy: holder, index: 1)
		let again = try runtime.attribute(of: object, declaredBy: holder, index: 0)
		let arraySet = try runtime.isAttributeSet(of: object, declaredBy: holder, index: 0)
		let hashSet = try runtime.isAttributeSet(of: object, declaredBy: holder, index: 1)
		let arrayIsList = runtime.heap.isList(array)
		let hashIsHash = runtime.heap.isHash(hash)
		#expect(arrayIsList)
		#expect(hashIsHash)
		#expect(again == array)
		#expect(!arraySet)
		#expect(!hashSet)
	}

	@Test(arguments: HeapMode.allCases)
	func aBoundAttributeIsTheBoundValue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		runtime.declareAttribute(AttributeDeclaration(name: "x"), in: point)
		let object = keepValue(&runtime, try runtime.makeInstance(of: point))
		try runtime.bindAttribute(of: object, declaredBy: point, index: 0, to: .int(3))
		let value = try runtime.attributeValue(of: object, declaredBy: point, index: 0)
		let isSet = try runtime.isAttributeSet(of: object, declaredBy: point, index: 0)
		#expect(value == .int(3))
		#expect(isSet)
	}

	@Test(arguments: HeapMode.allCases)
	func aTypeObjectHasNoAttributes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		runtime.declareAttribute(AttributeDeclaration(name: "x"), in: point)
		let typeObject = typeObjectValue(&runtime, point)
		let fault = attributeFault(&runtime, typeObject, point, 0)
		let found = try #require(fault)
		#expect(found.typeName == "X::AdHoc")
		#expect(found.message == "Cannot look up attributes in a Point type object. Did you forget a '.new'?")
	}

	@Test(arguments: HeapMode.allCases)
	func anObjectOfAnotherClassHasNoSuchAttribute(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		let other = try declare(&runtime, "Other")
		runtime.declareAttribute(AttributeDeclaration(name: "x"), in: point)
		runtime.declareAttribute(AttributeDeclaration(name: "y"), in: other)
		let object = keepValue(&runtime, try runtime.makeInstance(of: other))
		let fault = attributeFault(&runtime, object, point, 0)
		#expect(fault != nil)
	}

	// MARK: Submethods

	@Test(arguments: HeapMode.allCases)
	func aSubmethodAnswersForItsClassOnly(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Parent")
		let child = try declare(&runtime, "Child", [parent])
		let submethod = try makeMethod(&runtime, owner: parent, tag: 5)
		try runtime.addSubmethod("s", to: parent, submethod)
		runtime.composeClass(parent)
		runtime.composeClass(child)
		let symbol = runtime.symbols.intern("s")
		let inParent = runtime.types.findMethod(symbol, in: parent)
		let inChild = runtime.types.findMethod(symbol, in: child)
		let own = runtime.types.ownMethod(symbol, of: parent)
		let listed = runtime.types.submethodNames(of: parent)
		let parentObject = keepValue(&runtime, try runtime.makeInstance(of: parent))
		let childObject = keepValue(&runtime, try runtime.makeInstance(of: child))
		let onParent = callOutcome(&runtime, "s", on: parentObject)
		let onChild = callOutcome(&runtime, "s", on: childObject)
		#expect(inParent.isPresent)
		#expect(!inChild.isPresent)
		#expect(!own.isPresent)
		#expect(listed == [symbol])
		#expect(onParent.returned == .int(5))
		#expect(onChild.failure?.code == .methodNotFound)
	}

	@Test(arguments: HeapMode.allCases)
	func aSubmethodHasToBeAddedToAClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let submethod = try makeMethod(&runtime, owner: .any, tag: 1)
		var failed = false
		do throws(Raise) {
			try runtime.addSubmethod("s", to: .any, submethod)
		} catch {
			_ = runtime.takeFault()
			failed = true
		}
		#expect(failed)
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodAddedAfterAFailedCallIsFoundAtOnce(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Parent")
		let child = try declare(&runtime, "Child", [parent])
		runtime.composeClass(parent)
		runtime.composeClass(child)
		let object = keepValue(&runtime, try runtime.makeInstance(of: child))
		let before = callOutcome(&runtime, "m", on: object)
		let method = try makeMethod(&runtime, owner: parent, tag: 8)
		try runtime.addCodeMethod("m", to: parent, method)
		let after = callOutcome(&runtime, "m", on: object)
		#expect(before.failure?.code == .methodNotFound)
		#expect(after.returned == .int(8))
	}

	// MARK: multi methods

	@Test(arguments: HeapMode.allCases)
	func theCandidatesOfAParentAreSeenFromAChild(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Foo")
		let child = try declare(&runtime, "Baz", [parent])
		try runtime.addMultiMethod("bar", to: parent, try makeCandidate(&runtime, owner: parent, tag: 42))
		try runtime.addMultiMethod("bar", to: parent, try makeCandidate(&runtime, owner: parent, argument: .int, tag: 10))
		runtime.composeClass(parent)
		try runtime.addMultiMethod("bar", to: child, try makeCandidate(&runtime, owner: child, tag: 37))
		runtime.composeClass(child)
		let parentObject = keepValue(&runtime, try runtime.makeInstance(of: parent))
		let childObject = keepValue(&runtime, try runtime.makeInstance(of: child))
		let parentNone = callOutcome(&runtime, "bar", on: parentObject)
		let parentOne = callOutcome(&runtime, "bar", on: parentObject, [.int(5)])
		let childNone = callOutcome(&runtime, "bar", on: childObject)
		let childOne = callOutcome(&runtime, "bar", on: childObject, [.int(5)])
		#expect(parentNone.returned == .int(42))
		#expect(parentOne.returned == .int(10))
		#expect(childNone.returned == .int(37))
		#expect(childOne.returned == .int(10))
	}

	@Test(arguments: HeapMode.allCases)
	func theParentIsLeftAloneWhenAChildAddsACandidate(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Foo")
		let child = try declare(&runtime, "Baz", [parent])
		let dispatcher = try runtime.addMultiMethod("bar", to: parent, try makeCandidate(&runtime, owner: parent, tag: 1))
		try runtime.addMultiMethod("bar", to: child, try makeCandidate(&runtime, owner: child, tag: 2))
		let parentCount = runtime.candidates(of: dispatcher).count
		let childDispatcher = try runtime.methodDispatcher(named: "bar", in: child)
		let childCount = runtime.candidates(of: childDispatcher).count
		#expect(parentCount == 1)
		#expect(childCount == 2)
		#expect(childDispatcher != dispatcher)
	}

	@Test(arguments: HeapMode.allCases)
	func aDispatcherDeclaredWithoutInheritingHidesTheCandidatesOfTheParent(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Foo")
		let child = try declare(&runtime, "Quux", [parent])
		try runtime.addMultiMethod("bar", to: parent, try makeCandidate(&runtime, owner: parent, tag: 42))
		try runtime.addMultiMethod("bar", to: parent, try makeCandidate(&runtime, owner: parent, argument: .int, tag: 10))
		runtime.composeClass(parent)
		_ = try runtime.methodDispatcher(named: "bar", in: child, inheriting: false)
		try runtime.addMultiMethod("bar", to: child, try makeCandidate(&runtime, owner: child, tag: 37))
		runtime.composeClass(child)
		let object = keepValue(&runtime, try runtime.makeInstance(of: child))
		let none = callOutcome(&runtime, "bar", on: object)
		let one = callOutcome(&runtime, "bar", on: object, [.int(5)])
		#expect(none.returned == .int(37))
		#expect(one.failure != nil)
	}

	@Test(arguments: HeapMode.allCases)
	func anOrdinaryMethodOfAChildHidesTheMultiMethodOfItsParent(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Foo")
		let child = try declare(&runtime, "Plain", [parent])
		try runtime.addMultiMethod("bar", to: parent, try makeCandidate(&runtime, owner: parent, argument: .int, tag: 10))
		runtime.composeClass(parent)
		try runtime.addCodeMethod("bar", to: child, try makeMethod(&runtime, owner: child, tag: 99))
		runtime.composeClass(child)
		let object = keepValue(&runtime, try runtime.makeInstance(of: child))
		let none = callOutcome(&runtime, "bar", on: object)
		let one = callOutcome(&runtime, "bar", on: object, [.int(5)])
		#expect(none.returned == .int(99))
		#expect(one.failure != nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aCandidateTheChildDoesNotFitIsLeftToTheParent(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Foo")
		let child = try declare(&runtime, "Baz", [parent])
		try runtime.addMultiMethod("bar", to: parent, try makeCandidate(&runtime, owner: parent, argument: .int, tag: 10))
		try runtime.addMultiMethod("bar", to: child, try makeCandidate(&runtime, owner: child, argument: .str, tag: 20))
		runtime.composeClass(parent)
		runtime.composeClass(child)
		let object = keepValue(&runtime, try runtime.makeInstance(of: child))
		let text = rootedString(&runtime, "x")
		let integer = callOutcome(&runtime, "bar", on: object, [.int(1)])
		let string = callOutcome(&runtime, "bar", on: object, [text])
		let number = callOutcome(&runtime, "bar", on: object, [.num(1.5)])
		#expect(integer.returned == .int(10))
		#expect(string.returned == .int(20))
		#expect(number.failure != nil)
	}

	// MARK: The plan of construction

	@Test(arguments: HeapMode.allCases)
	func theStepsOfAPlanFollowTheOrderOfTheConstruction(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: a)
		runtime.declareAttribute(AttributeDeclaration(name: "y"), in: a)
		try runtime.setAttributeDefault(try makeThunk(&runtime, value: 9), forAttribute: 1, of: a)
		try runtime.addSubmethod("TWEAK", to: a, try makeMethod(&runtime, owner: a, tag: 1))
		runtime.composeClass(a)
		let plan = runtime.constructionPlan(of: a)
		#expect(kinds(plan) == [.initialize, .applyDefault, .tweak])
		#expect(plan.map { $0.type } == [a, a, a])
		#expect(plan[1].attribute == 1)
		#expect(plan[0].callee.isNull)
		#expect(!plan[1].callee.isNull)
		#expect(!plan[2].callee.isNull)
	}

	@Test(arguments: HeapMode.allCases)
	func aClassWithBuildHasNoInitializeStep(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: a)
		try runtime.addSubmethod("BUILD", to: a, try makeMethod(&runtime, owner: a, tag: 1))
		runtime.composeClass(a)
		let plan = runtime.constructionPlan(of: a)
		#expect(kinds(plan) == [.build])
	}

	@Test(arguments: HeapMode.allCases)
	func aClassWithoutPublicAttributesHasNoInitializeStep(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.declareAttribute(AttributeDeclaration(name: "x"), in: a)
		runtime.composeClass(a)
		let plan = runtime.constructionPlan(of: a)
		#expect(plan.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func theParentIsPlannedBeforeTheChild(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Parent")
		let child = try declare(&runtime, "Child", [parent])
		try runtime.addSubmethod("BUILD", to: parent, try makeMethod(&runtime, owner: parent, tag: 1))
		try runtime.addSubmethod("TWEAK", to: parent, try makeMethod(&runtime, owner: parent, tag: 2))
		try runtime.addSubmethod("BUILD", to: child, try makeMethod(&runtime, owner: child, tag: 3))
		try runtime.addSubmethod("TWEAK", to: child, try makeMethod(&runtime, owner: child, tag: 4))
		runtime.composeClass(parent)
		runtime.composeClass(child)
		let plan = runtime.constructionPlan(of: child)
		#expect(kinds(plan) == [.build, .tweak, .build, .tweak])
		#expect(plan.map { $0.type } == [parent, parent, child, child])
	}

	@Test(arguments: HeapMode.allCases)
	func theSubmethodsOfAParentDoNotTakePartInTheConstructionOfAChild(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Parent")
		let child = try declare(&runtime, "Child", [parent])
		try runtime.addSubmethod("BUILD", to: parent, try makeMethod(&runtime, owner: parent, tag: 1))
		runtime.composeClass(parent)
		runtime.composeClass(child)
		let plan = runtime.constructionPlan(of: child)
		#expect(kinds(plan) == [.build])
		#expect(plan.map { $0.type } == [parent])
	}

	@Test(arguments: HeapMode.allCases)
	func theMethodsOfAParentNamedBuildServeEveryChild(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Parent")
		let child = try declare(&runtime, "Child", [parent])
		try runtime.addCodeMethod("BUILD", to: parent, try makeMethod(&runtime, owner: parent, tag: 1))
		runtime.composeClass(parent)
		runtime.composeClass(child)
		let plan = runtime.constructionPlan(of: child)
		#expect(kinds(plan) == [.build, .build])
		#expect(plan.map { $0.type } == [parent, child])
	}

	@Test(arguments: HeapMode.allCases)
	func aTypeThatIsNoClassHasNoPlan(mode: HeapMode) throws {
		let runtime = try makeVMRuntime(mode)
		let plan = runtime.constructionPlan(of: .int)
		#expect(plan.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func aPlanIsComputedAgainWhenAMethodIsAdded(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.composeClass(a)
		let before = runtime.constructionPlan(of: a)
		try runtime.addSubmethod("TWEAK", to: a, try makeMethod(&runtime, owner: a, tag: 1))
		let after = runtime.constructionPlan(of: a)
		#expect(before.isEmpty)
		#expect(kinds(after) == [.tweak])
	}

	// MARK: Constructing

	@Test(arguments: HeapMode.allCases)
	func buildAndTweakRunParentFirstAndBuildBeforeTweak(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = TagLog()
		let logger = installLogger(&runtime, log)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B", [a])
		try runtime.addSubmethod("BUILD", to: a, try makeMethod(&runtime, owner: a, tag: 1, logger: logger))
		try runtime.addSubmethod("TWEAK", to: a, try makeMethod(&runtime, owner: a, tag: 2, logger: logger))
		try runtime.addSubmethod("BUILD", to: b, try makeMethod(&runtime, owner: b, tag: 3, logger: logger))
		try runtime.addSubmethod("TWEAK", to: b, try makeMethod(&runtime, owner: b, tag: 4, logger: logger))
		runtime.composeClass(a)
		runtime.composeClass(b)
		let made = try instance(&runtime, b)
		let type = runtime.heap.typeID(of: made)
		#expect(log.tags == [1, 2, 3, 4])
		#expect(type == b)
	}

	@Test(arguments: HeapMode.allCases)
	func severalParentsConstructInReverseLinearOrder(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = TagLog()
		let logger = installLogger(&runtime, log)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B")
		let c = try declare(&runtime, "C", [a, b])
		try runtime.addSubmethod("BUILD", to: a, try makeMethod(&runtime, owner: a, tag: 1, logger: logger))
		try runtime.addSubmethod("BUILD", to: b, try makeMethod(&runtime, owner: b, tag: 2, logger: logger))
		try runtime.addSubmethod("BUILD", to: c, try makeMethod(&runtime, owner: c, tag: 3, logger: logger))
		runtime.composeClass(a)
		runtime.composeClass(b)
		runtime.composeClass(c)
		_ = try instance(&runtime, c)
		// The linearization is C, A, B: construction goes from the end.
		#expect(log.tags == [2, 1, 3])
	}

	@Test(arguments: HeapMode.allCases)
	func aDiamondConstructsTheCommonAncestorOnce(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = TagLog()
		let logger = installLogger(&runtime, log)
		let root = try declare(&runtime, "R")
		let a = try declare(&runtime, "A", [root])
		let b = try declare(&runtime, "B", [root])
		let d = try declare(&runtime, "D", [a, b])
		try runtime.addSubmethod("BUILD", to: root, try makeMethod(&runtime, owner: root, tag: 1, logger: logger))
		try runtime.addSubmethod("BUILD", to: a, try makeMethod(&runtime, owner: a, tag: 2, logger: logger))
		try runtime.addSubmethod("BUILD", to: b, try makeMethod(&runtime, owner: b, tag: 3, logger: logger))
		try runtime.addSubmethod("BUILD", to: d, try makeMethod(&runtime, owner: d, tag: 4, logger: logger))
		for type in [root, a, b, d] {
			runtime.composeClass(type)
		}
		_ = try instance(&runtime, d)
		#expect(log.tags == [1, 3, 2, 4])
	}

	@Test(arguments: HeapMode.allCases)
	func aChildWithoutItsOwnBuildDoesNotRunTheBuildOfItsParentTwice(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = TagLog()
		let logger = installLogger(&runtime, log)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B", [a])
		try runtime.addSubmethod("BUILD", to: a, try makeMethod(&runtime, owner: a, tag: 1, logger: logger))
		try runtime.addSubmethod("TWEAK", to: a, try makeMethod(&runtime, owner: a, tag: 2, logger: logger))
		runtime.composeClass(a)
		runtime.composeClass(b)
		_ = try instance(&runtime, b)
		#expect(log.tags == [1, 2])
	}

	@Test(arguments: HeapMode.allCases)
	func theDefaultConstructorFillsPublicAttributesOnly(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.declareAttribute(AttributeDeclaration(name: "p"), in: a)
		runtime.declareAttribute(AttributeDeclaration(name: "q", isPublic: true), in: a)
		runtime.composeClass(a)
		let made = try instance(&runtime, a, [("p", .int(1)), ("q", .int(2)), ("unknown", .int(3))])
		let privateSet = try runtime.isAttributeSet(of: made, declaredBy: a, index: 0)
		let publicSet = try runtime.isAttributeSet(of: made, declaredBy: a, index: 1)
		let publicValue = try runtime.attributeValue(of: made, declaredBy: a, index: 1)
		#expect(!privateSet)
		#expect(publicSet)
		#expect(publicValue == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func aClassWithBuildTakesNoAttributesFromTheNamedArguments(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: a)
		try runtime.addSubmethod("BUILD", to: a, try makeMethod(&runtime, owner: a, tag: 1))
		runtime.composeClass(a)
		let made = try instance(&runtime, a, [("x", .int(5))])
		let isSet = try runtime.isAttributeSet(of: made, declaredBy: a, index: 0)
		#expect(!isSet)
	}

	@Test(arguments: HeapMode.allCases)
	func aDefaultValueIsUsedUnlessAValueWasGiven(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: a)
		try runtime.setAttributeDefault(try makeThunk(&runtime, value: 42), forAttribute: 0, of: a)
		runtime.composeClass(a)
		let plain = try instance(&runtime, a)
		let given = try instance(&runtime, a, [("x", .int(5))])
		let plainValue = try runtime.attributeValue(of: plain, declaredBy: a, index: 0)
		let givenValue = try runtime.attributeValue(of: given, declaredBy: a, index: 0)
		#expect(plainValue == .int(42))
		#expect(givenValue == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func aDefaultValueIsUsedAfterBuildForWhatBuildLeftUnset(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: a)
		try runtime.addSubmethod("BUILD", to: a, try makeMethod(&runtime, owner: a, tag: 1))
		try runtime.setAttributeDefault(try makeThunk(&runtime, value: 42), forAttribute: 0, of: a)
		runtime.composeClass(a)
		let made = try instance(&runtime, a, [("x", .int(5))])
		let value = try runtime.attributeValue(of: made, declaredBy: a, index: 0)
		#expect(value == .int(42))
	}

	@Test(arguments: HeapMode.allCases)
	func blessMakesAnObjectOfTheInvocantClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B", [a])
		runtime.composeClass(a)
		runtime.composeClass(b)
		let invocant = typeObjectValue(&runtime, b)
		let outcome = callOutcome(&runtime, "bless", on: invocant)
		let made = try #require(outcome.returned)
		keepValue(&runtime, made)
		let type = runtime.heap.typeID(of: made)
		let isInstance = made.isObject && !runtime.heap.header(of: made.ref).isTypeObject
		#expect(type == b)
		#expect(isInstance)
	}

	@Test(arguments: HeapMode.allCases)
	func aClassInheritingFromIntIsConstructedAsAnIntWithAttributes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let counter = try declare(&runtime, "Counter", [.int])
		runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: counter)
		runtime.composeClass(counter)
		let made = try instance(&runtime, counter)
		let type = runtime.heap.typeID(of: made)
		let isInteger = runtime.heap.isBigInt(made)
		let number = runtime.heap.plainInt(made)
		let container = try runtime.attribute(of: made, declaredBy: counter, index: 0)
		try runtime.assign(.int(3), to: container)
		let attribute = try runtime.attributeValue(of: made, declaredBy: counter, index: 0)
		#expect(type == counter)
		#expect(isInteger)
		#expect(number == .int(0))
		#expect(attribute == .int(3))
	}

	// MARK: Clones

	@Test(arguments: HeapMode.allCases)
	func aCloneHasContainersOfItsOwnAndSharesArraysAndHashes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: a)
		runtime.declareAttribute(AttributeDeclaration(name: "list", sigil: .array), in: a)
		runtime.composeClass(a)
		let original = try instance(&runtime, a, [("x", .int(1))])
		let originalList = try runtime.attribute(of: original, declaredBy: a, index: 1)
		let made = try runtime.clone(original)
		keepValue(&runtime, made)
		let cloneList = try runtime.attribute(of: made, declaredBy: a, index: 1)
		let originalContainer = try runtime.attribute(of: original, declaredBy: a, index: 0)
		let cloneContainer = try runtime.attribute(of: made, declaredBy: a, index: 0)
		try runtime.assign(.int(2), to: originalContainer)
		let originalValue = try runtime.attributeValue(of: original, declaredBy: a, index: 0)
		let cloneValue = try runtime.attributeValue(of: made, declaredBy: a, index: 0)
		let cloneType = runtime.heap.typeID(of: made)
		#expect(made != original)
		#expect(cloneType == a)
		#expect(cloneList == originalList)
		#expect(cloneContainer != originalContainer)
		#expect(originalValue == .int(2))
		#expect(cloneValue == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func aCloneDoesNotRunTheConstruction(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = TagLog()
		let logger = installLogger(&runtime, log)
		let a = try declare(&runtime, "A")
		try runtime.addSubmethod("BUILD", to: a, try makeMethod(&runtime, owner: a, tag: 1, logger: logger))
		try runtime.addSubmethod("TWEAK", to: a, try makeMethod(&runtime, owner: a, tag: 2, logger: logger))
		runtime.composeClass(a)
		let original = try instance(&runtime, a)
		let made = try runtime.clone(original)
		keepValue(&runtime, made)
		#expect(log.tags == [1, 2])
	}

	@Test(arguments: HeapMode.allCases)
	func theCloneOfATypeObjectIsTheTypeObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let typeObject = typeObjectValue(&runtime, a)
		let made = try runtime.clone(typeObject)
		#expect(made == typeObject)
	}

	@Test(arguments: HeapMode.allCases)
	func aTypeObjectCannotBeClonedWithNewValues(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let typeObject = typeObjectValue(&runtime, a)
		let replacements = keepValue(&runtime, runtime.makeHash())
		try runtime.hashStore(replacements.ref, key: "x", .int(1))
		var fault: InternalFault?
		do throws(Raise) {
			_ = try runtime.clone(typeObject, replacing: replacements)
		} catch {
			fault = runtime.takeFault()
		}
		let found = try #require(fault)
		#expect(found.typeName == "X::AdHoc")
		#expect(found.message == "Cannot set attribute values when cloning a type object")
	}

	@Test(arguments: HeapMode.allCases)
	func aNumberIsItsOwnClone(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = try runtime.clone(.int(5))
		#expect(made == .int(5))
	}

	// MARK: Public attributes

	@Test(arguments: HeapMode.allCases)
	func publicAttributesListTheClassFirstAndThenItsParents(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let c = try declare(&runtime, "C", [a])
		runtime.declareAttribute(AttributeDeclaration(name: "a", isPublic: true), in: a)
		runtime.declareAttribute(AttributeDeclaration(name: "hidden"), in: a)
		runtime.declareAttribute(AttributeDeclaration(name: "c", isPublic: true), in: c)
		runtime.composeClass(a)
		runtime.composeClass(c)
		let made = try instance(&runtime, c, [("a", .int(1)), ("c", .int(3))])
		let listed = runtime.publicAttributes(of: made)
		#expect(listed.map { $0.name } == ["c", "a"])
		#expect(listed.map { $0.value } == [.int(3), .int(1)])
		let typeObject = typeObjectValue(&runtime, c)
		let none = runtime.publicAttributes(of: typeObject)
		#expect(none.isEmpty)
	}

	// MARK: The metaobject and the methods of every object

	@Test(arguments: HeapMode.allCases)
	func theMetaObjectIsTheSameObjectEveryTime(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B")
		let first = keepValue(&runtime, runtime.metaObject(of: a))
		let second = runtime.metaObject(of: a)
		let other = keepValue(&runtime, runtime.metaObject(of: b))
		let name = runtime.typeName(of: first)
		#expect(first == second)
		#expect(first != other)
		#expect(name == "Perl6::Metamodel::ClassHOW")
	}

	@Test(arguments: HeapMode.allCases)
	func howGivesTheMetaObjectOfTheType(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.composeClass(a)
		let made = try instance(&runtime, a)
		let typeObject = typeObjectValue(&runtime, a)
		let fromInstance = callOutcome(&runtime, "HOW", on: made)
		let fromType = callOutcome(&runtime, "HOW", on: typeObject)
		let expected = runtime.metaObject(of: a)
		#expect(fromInstance.returned == expected)
		#expect(fromType.returned == expected)
	}

	@Test(arguments: HeapMode.allCases)
	func theMetaObjectAnswersAboutTheTypeOfItsArgument(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "Foo::A")
		let b = try declare(&runtime, "B", [a])
		let method = try makeMethod(&runtime, owner: a, tag: 1)
		try runtime.addCodeMethod("m", to: a, method)
		runtime.composeClass(a)
		runtime.composeClass(b)
		let made = try instance(&runtime, b)
		let how = keepValue(&runtime, runtime.metaObject(of: b))
		let name = callOutcome(&runtime, "name", on: how, [made])
		let parentType = typeObjectValue(&runtime, a)
		let intType = typeObjectValue(&runtime, .int)
		let wordM = rootedString(&runtime, "m")
		let wordNone = rootedString(&runtime, "nonesuch")
		let isa = callOutcome(&runtime, "isa", on: how, [made, parentType])
		let isNot = callOutcome(&runtime, "isa", on: how, [made, intType])
		let canM = callOutcome(&runtime, "can", on: how, [made, wordM])
		let cannot = callOutcome(&runtime, "can", on: how, [made, wordNone])
		let found = callOutcome(&runtime, "find_method", on: how, [made, wordM])
		let missing = callOutcome(&runtime, "find_method", on: how, [made, wordNone])
		let nameValue = try #require(name.returned)
		let nameText = runtime.heap.string(of: nameValue)
		let objectType = typeObjectValue(&runtime, .mu)
		#expect(nameText == "B")
		#expect(isa.returned == .int(1))
		#expect(isNot.returned == .int(0))
		// `can` answers with the list of the methods that would answer.
		let canList = try #require(canM.returned)
		let cannotList = try #require(cannot.returned)
		let canType = runtime.heap.typeID(of: canList)
		let canCount = runtime.heap.listCount(canList.ref)
		let cannotCount = runtime.heap.listCount(cannotList.ref)
		#expect(canType == .list)
		#expect(canCount == 1)
		#expect(cannotCount == 0)
		#expect(found.returned?.isObject == true)
		#expect(missing.returned == objectType)
	}

	@Test(arguments: HeapMode.allCases)
	func theMetaObjectListsTheLinearizationAndTheParents(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B")
		let c = try declare(&runtime, "C", [a, b])
		let how = keepValue(&runtime, runtime.metaObject(of: c))
		let typeObject = typeObjectValue(&runtime, c)
		let mro = callOutcome(&runtime, "mro", on: how, [typeObject])
		let parents = callOutcome(&runtime, "parents", on: how, [typeObject])
		let mroList = try #require(mro.returned)
		keepValue(&runtime, mroList)
		let parentList = try #require(parents.returned)
		keepValue(&runtime, parentList)
		var mroNames: [String] = []
		for element in listElements(&runtime, mroList) {
			mroNames.append(runtime.typeName(of: element))
		}
		var parentNames: [String] = []
		for element in listElements(&runtime, parentList) {
			parentNames.append(runtime.typeName(of: element))
		}
		#expect(mroNames == ["C", "A", "B", "Any", "Mu"])
		#expect(parentNames == ["A", "B"])
	}

	@Test(arguments: HeapMode.allCases)
	func whereDiffersForTwoLiveObjects(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.composeClass(a)
		let first = try instance(&runtime, a)
		let second = try instance(&runtime, a)
		let one = callOutcome(&runtime, "WHERE", on: first)
		let two = callOutcome(&runtime, "WHERE", on: second)
		let oneValue = try #require(one.returned)
		let twoValue = try #require(two.returned)
		#expect(oneValue.isInt)
		#expect(oneValue != twoValue)
	}

	@Test(arguments: HeapMode.allCases)
	func whichTellsInstancesApartAndNamesTheType(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.composeClass(a)
		let first = try instance(&runtime, a)
		let second = try instance(&runtime, a)
		let oneOutcome = callOutcome(&runtime, "WHICH", on: first)
		let one = try #require(oneOutcome.returned)
		keepValue(&runtime, one)
		let againOutcome = callOutcome(&runtime, "WHICH", on: first)
		let again = try #require(againOutcome.returned)
		keepValue(&runtime, again)
		let twoOutcome = callOutcome(&runtime, "WHICH", on: second)
		let two = try #require(twoOutcome.returned)
		keepValue(&runtime, two)
		let oneText = runtime.heap.string(of: one)
		let againText = runtime.heap.string(of: again)
		let twoText = runtime.heap.string(of: two)
		#expect(oneText.hasPrefix("A|"))
		#expect(oneText == againText)
		#expect(oneText != twoText)
	}

	@Test(arguments: HeapMode.allCases)
	func reprIsTheSameForEveryObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		runtime.composeClass(a)
		let made = try instance(&runtime, a)
		let typeObject = typeObjectValue(&runtime, a)
		let instanceOutcome = callOutcome(&runtime, "REPR", on: made)
		let ofInstance = try #require(instanceOutcome.returned)
		keepValue(&runtime, ofInstance)
		let typeOutcome = callOutcome(&runtime, "REPR", on: typeObject)
		let ofType = try #require(typeOutcome.returned)
		keepValue(&runtime, ofType)
		let instanceText = runtime.heap.string(of: ofInstance)
		let typeText = runtime.heap.string(of: ofType)
		#expect(instanceText == "P6opaque")
		#expect(typeText == "P6opaque")
	}

	@Test(arguments: HeapMode.allCases)
	func createMakesAnObjectWithNothingSet(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = TagLog()
		let logger = installLogger(&runtime, log)
		let a = try declare(&runtime, "A")
		runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: a)
		try runtime.addSubmethod("BUILD", to: a, try makeMethod(&runtime, owner: a, tag: 1, logger: logger))
		runtime.composeClass(a)
		let typeObject = typeObjectValue(&runtime, a)
		let outcome = callOutcome(&runtime, "CREATE", on: typeObject)
		let made = try #require(outcome.returned)
		keepValue(&runtime, made)
		let isSet = try runtime.isAttributeSet(of: made, declaredBy: a, index: 0)
		let madeType = runtime.heap.typeID(of: made)
		#expect(madeType == a)
		#expect(!isSet)
		#expect(log.tags.isEmpty)
	}

	// MARK: Garbage collection

	@Test func manyConstructionsKeepTheirAttributesAliveUnderCollection() throws {
		var runtime = try makeVMRuntime(.stress)
		let a = try declare(&runtime, "A")
		runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: a)
		runtime.declareAttribute(AttributeDeclaration(name: "list", sigil: .array), in: a)
		try runtime.setAttributeDefault(try makeThunk(&runtime, value: 7), forAttribute: 0, of: a)
		runtime.composeClass(a)
		var objects: [Value] = []
		var number: Int64 = 0
		while number < 20 {
			let made = try instance(&runtime, a, number.isMultiple(of: 2) ? [("x", .int(number))] : [])
			objects.append(made)
			number += 1
		}
		var index = 0
		while index < objects.count {
			let value = try runtime.attributeValue(of: objects[index], declaredBy: a, index: 0)
			let list = try runtime.attribute(of: objects[index], declaredBy: a, index: 1)
			#expect(value == .int(index % 2 == 0 ? Int64(index) : 7))
			let isList = runtime.heap.isList(list)
			#expect(isList)
			index += 1
		}
	}
}
