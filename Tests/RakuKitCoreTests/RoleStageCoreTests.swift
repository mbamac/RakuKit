// Core mechanisms behind roles and metaobjects, through the public
// interface: the model of an attribute declared with roles, a copy of a
// routine under another name, a type made of a metaobject alone, the object
// of a package, a dynamic variable nobody declared and the exports of a
// package of declarators.
//
// The expected values are those the objects were given.

import RakuKitCore
import Testing

// MARK: A container with roles

@Suite("Containers with roles: the model of an attribute")
struct ContainerRoleModelTests {
	// A class `A` whose attribute `$.x` is declared with a role that has an
	// attribute `$.n`, as `has $.x does M` gives it.
	private static func declare(_ runtime: inout Runtime) throws -> (type: TypeID, mixed: TypeID, n: Int) {
		let role = runtime.declareRole(name: "M")
		var builder = CodeBuilder(name: "role body", parameterCount: 1)
		builder.declareParameter(0, name: "$class", type: .any)
		let result = builder.newRegister()
		builder.emitLoadInt(result, 0)
		builder.emit(.ret, result)
		let body = try assembleCode(&runtime, builder)
		try runtime.addRoleCandidate(makeRootedClosure(&runtime, of: body.ref), to: role)
		let mixed = try runtime.mixinType(base: .scalar, roles: [role])
		_ = try runtime.beginComposition(of: role, into: mixed)
		_ = try runtime.declareRoleAttribute(AttributeDeclaration(name: "n", isPublic: true), from: role, in: mixed)
		runtime.composeClass(mixed)
		let n = runtime.types.attributeIndex(named: "n", sigil: .scalar, in: mixed)
		let type = try runtime.declareClass(name: "A")
		_ = runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: type)
		runtime.composeClass(type)
		try runtime.setAttributeContainerType(typeValue(&runtime, mixed), forAttribute: 0, of: type)
		return (type, mixed, try #require(n))
	}

	@Test(arguments: HeapMode.allCases)
	func eachObjectHasItsOwnContainerAndAttributesOfTheRole(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let declared = try Self.declare(&runtime)
		let first = try madeInstance(&runtime, declared.type)
		let second = try madeInstance(&runtime, declared.type)
		let firstCell = keepValue(&runtime, try runtime.attribute(of: first, declaredBy: declared.type, index: 0))
		let secondCell = keepValue(&runtime, try runtime.attribute(of: second, declaredBy: declared.type, index: 0))
		let firstType = runtime.heap.header(of: firstCell.ref).typeID
		let secondType = runtime.heap.header(of: secondCell.ref).typeID
		// The attributes of the role are asked of the container itself, as
		// an object, not of what it holds.
		let firstObject = Value.object(firstCell.ref)
		let secondObject = Value.object(secondCell.ref)
		let text = rootedString(&runtime, "only the first")
		try attributeWrite(&runtime, firstObject, declared.mixed, declared.n, text)
		runtime.heap.collect()
		runtime.heap.collect()
		let kept = try attributeRead(&runtime, firstObject, declared.mixed, declared.n)
		let keptText = runtime.heap.string(of: runtime.heap.decont(kept))
		let other = try attributeRead(&runtime, secondObject, declared.mixed, declared.n)
		let otherDefined = runtime.heap.isDefined(runtime.heap.decont(other))
		#expect(firstCell != secondCell)
		#expect(firstType == declared.mixed)
		#expect(secondType == declared.mixed)
		#expect(keptText == "only the first")
		#expect(!otherDefined)
	}

	@Test(arguments: HeapMode.allCases)
	func assigningKeepsTheRoleAndItsAttributes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let declared = try Self.declare(&runtime)
		let object = try madeInstance(&runtime, declared.type)
		let cell = keepValue(&runtime, try runtime.attribute(of: object, declaredBy: declared.type, index: 0))
		let cellObject = Value.object(cell.ref)
		try attributeWrite(&runtime, cellObject, declared.mixed, declared.n, .int(5))
		try runtime.assign(.int(4), to: cell)
		runtime.heap.collect()
		let content = runtime.heap.decont(cell)
		let cellType = runtime.heap.header(of: cell.ref).typeID
		let held = try attributeRead(&runtime, cellObject, declared.mixed, declared.n)
		let number = runtime.heap.decont(held)
		#expect(content == .int(4))
		#expect(cellType == declared.mixed)
		#expect(number == .int(5))
	}
}

// MARK: Code under another name

@Suite("Code copies: a routine like another under a new name")
struct CodeCopyTests {
	@Test(arguments: HeapMode.allCases)
	func theCopyHasTheNewNameRunsAndOutlivesCollections(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "original", parameterCount: 0)
		builder.closureType = .sub
		let result = builder.newRegister()
		let captured = builder.capture(register: Register(0))
		builder.emitLoadCapture(result, captured)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let original = makeRootedClosure(&runtime, of: code.ref, capturing: [.int(42)])
		let copy = keepValue(&runtime, runtime.routine(like: original, named: "renamed"))
		runtime.heap.collect()
		runtime.heap.collect()
		let copyName = runtime.heap.name(ofCode: runtime.heap.code(of: copy.ref))
		let originalName = runtime.heap.name(ofCode: runtime.heap.code(of: original.ref))
		let fromCopy = runCode(&runtime, copy)
		let fromOriginal = runCode(&runtime, original)
		#expect(copy != original)
		#expect(copyName == "renamed")
		#expect(originalName == "original")
		#expect(fromCopy == .value(.int(42)))
		#expect(fromOriginal == .value(.int(42)))
	}

	@Test(arguments: HeapMode.allCases)
	func bareCodeIsCopiedTooAndAnythingElseIsGivenBack(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "bare", parameterCount: 0)
		let result = builder.newRegister()
		builder.emitLoadInt(result, 7)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let copy = keepValue(&runtime, runtime.routine(like: code, named: "other"))
		let number = runtime.routine(like: .int(1), named: "other")
		runtime.heap.collect()
		let isCode = runtime.heap.isCode(copy)
		let name = runtime.heap.name(ofCode: copy.ref)
		let outcome = runCode(&runtime, copy)
		#expect(isCode)
		#expect(name == "other")
		#expect(outcome == .value(.int(7)))
		#expect(number == .int(1))
	}
}

// MARK: A type of a metaobject alone

@Suite("Primitives: a type only a variable holds")
struct PrimitiveTypeCoreTests {
	@Test(arguments: HeapMode.allCases)
	func theTypeKeepsItsMetaobjectAndAnswersIsType(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.findType(named: "Metamodel::Primitives")
		let primitivesType = try #require(found)
		let primitives = typeValue(&runtime, primitivesType)
		let howClass = try composedClass(&runtime, "How")
		let how = try madeInstance(&runtime, howClass)
		let createType = runtime.symbols.intern("create_type")
		let made = try runtime.callMethod(createType, on: primitives, [how])
		// The variable is all the test holds the type with.
		let variable = keepValue(&runtime, try makeContainer(&runtime, holding: made))
		for _ in 0..<3 {
			runtime.heap.collect()
		}
		let held = runtime.heap.decont(variable)
		let type = runtime.heap.typeID(of: held)
		let metaObject = runtime.metaObject(of: type)
		let isType = runtime.symbols.intern("is_type")
		let own = try runtime.callMethod(isType, on: primitives, [held, held])
		let isMu = try runtime.callMethod(isType, on: primitives, [held, typeValue(&runtime, .mu)])
		let isInt = try runtime.callMethod(isType, on: primitives, [held, typeValue(&runtime, .int)])
		let number = try runtime.callMethod(isType, on: primitives, [.int(1), held])
		#expect(metaObject == how)
		#expect(own == .bool(true))
		#expect(isMu == .bool(true))
		#expect(isInt == .bool(false))
		#expect(number == .bool(false))
	}
}

// MARK: The object of a package

@Suite("Package objects: one type for one name")
struct PackageObjectCoreTests {
	@Test(arguments: HeapMode.allCases)
	func theSameTypeIsGivenAgainWithItsMetaobject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let module = try runtime.packageObjectType(named: "M::N", isModule: true)
		let plain = try runtime.packageObjectType(named: "P", isModule: false)
		let first = keepValue(&runtime, runtime.metaObject(of: module))
		runtime.heap.collect()
		let again = try runtime.packageObjectType(named: "M::N")
		let second = runtime.metaObject(of: module)
		let name = runtime.types.name(of: module)
		let moduleKind = runtime.typeName(of: first)
		let plainHow = runtime.metaObject(of: plain)
		let packageKind = runtime.typeName(of: plainHow)
		let byName = runtime.findType(named: "M::N")
		#expect(again == module)
		#expect(second == first)
		#expect(plain != module)
		#expect(name == "M::N")
		#expect(moduleKind.hasSuffix("ModuleHOW"), "\(moduleKind)")
		#expect(packageKind.hasSuffix("PackageHOW"), "\(packageKind)")
		// A lookup of types by the name does not find it.
		#expect(byName == nil)
	}
}

// MARK: A dynamic variable nobody declared

@Suite("Dynamic variables: an unknown one is a Failure")
struct UnknownDynamicVariableCoreTests {
	@Test(arguments: HeapMode.allCases)
	func codeThatReadsItGetsAFailure(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = runtime.symbols.intern("$*nope")
		var builder = CodeBuilder(name: "unit", parameterCount: 0)
		let window = builder.newRegister()
		builder.emitLoadInt(window, Int64(name.id))
		builder.emitCallNative(runtime.intrinsics.dynamicVariable, window, argumentCount: 1)
		builder.emit(.ret, window)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCodeKeepingResult(&runtime, code)
		let result = try #require(outcome.returned, "\(outcome)")
		let isFailure = runtime.isFailure(result)
		let exception = runtime.heap.field(result.ref, FailureLayout.exception)
		let typeName = runtime.typeName(of: exception)
		let pending = runtime.failureIsPending
		#expect(isFailure)
		#expect(typeName == "X::Dynamic::NotFound")
		#expect(!pending)
	}

	@Test(arguments: HeapMode.allCases)
	func nativeCodeThatReadsItCanTakeTheFailure(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = runtime.symbols.intern("$*nope")
		do throws(Raise) {
			_ = try runtime.callNative(runtime.intrinsics.dynamicVariable, [.int(Int64(name.id))])
			Issue.record("the read did not throw")
		} catch {
			let taken = runtime.takeFailure()
			let failure = try #require(taken)
			keepValue(&runtime, failure)
			let isFailure = runtime.isFailure(failure)
			let exception = runtime.heap.field(failure.ref, FailureLayout.exception)
			let typeName = runtime.typeName(of: exception)
			#expect(isFailure)
			#expect(typeName == "X::Dynamic::NotFound")
		}
	}
}

// MARK: The exports of a package of declarators

@Suite("Declarator exports: only the types made while the module was read")
struct DeclaratorExportCoreTests {
	@Test(arguments: HeapMode.allCases)
	func aTypeThatWasThereBeforeIsNoExport(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		// The name of an error about the package holds its name too.
		let earlier = try composedClass(&runtime, "X::EXPORTHOW::Earlier")
		let before = runtime.types.count
		runtime.beginModule("Mod", sourceName: "Mod.rakumod")
		_ = try composedClass(&runtime, "EXPORTHOW::DECLARE::thing")
		runtime.collectDeclaratorExports(ofModule: "Mod", prefix: "declarator ", typesBefore: before)
		runtime.finishModule("Mod")
		runtime.heap.collect()
		let names = runtime.exports(ofModule: "Mod", tags: []).map(\.name)
		let found = runtime.findType(named: "X::EXPORTHOW::Earlier")
		#expect(names == ["declarator DECLARE::thing"])
		#expect(found == earlier)
	}
}
