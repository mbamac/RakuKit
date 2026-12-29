// Tests of types that coerce (the steps that convert a value and the type
// as a value of its own) and of attributes whose declaration says more than a
// name and a type: what the constructor takes (`is built`), a binding, a hash
// with keys of a type and an attribute of a coercing type.
//
// The expected values are the rules of the language written out by hand.
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

/// A method that returns a value that was made before. With `takesValue` the
/// method takes one argument besides the invocant.
private func answeringMethod(_ runtime: inout Runtime, _ owner: TypeID, _ answer: Value, takesValue: Bool) throws -> Value {
	var builder = CodeBuilder(name: "answer", parameterCount: takesValue ? 2 : 1)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.ignoresUnexpectedNamed = true
	builder.declareParameter(0, name: "self", type: owner)
	if takesValue {
		builder.declareParameter(1, name: "value", type: .any)
	}
	let constant = builder.constant(rooted: answer)
	let result = builder.newRegister()
	builder.emit(.loadConst, result, constant)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

/// The classes of a conversion: a source and a target, each with the methods
/// asked for, and the two objects the methods give.
private struct Conversion {
	var source: TypeID
	var target: TypeID
	var subject: Value
	var bySource: Value
	var byTarget: Value
}

private func conversion(_ runtime: inout Runtime, sourceMethod: Bool, sourceTakesValue: Bool = false, coerce: Bool) throws -> Conversion {
	let target = try runtime.declareClass(name: "T")
	let source = try runtime.declareClass(name: "S")
	runtime.composeClass(target)
	runtime.composeClass(source)
	let subject = try madeInstance(&runtime, source)
	let bySource = try madeInstance(&runtime, target)
	let byTarget = try madeInstance(&runtime, target)
	if sourceMethod {
		let method = try answeringMethod(&runtime, source, bySource, takesValue: sourceTakesValue)
		try runtime.augmentMethod("T", to: source, method)
	}
	if coerce {
		let method = try answeringMethod(&runtime, target, byTarget, takesValue: true)
		try runtime.augmentMethod("COERCE", to: target, method)
	}
	return Conversion(source: source, target: target, subject: subject, bySource: bySource, byTarget: byTarget)
}

/// A class with one attribute of the given build mode, private or public.
private func builtClass(
	_ runtime: inout Runtime, _ name: String, isPublic: Bool, build: AttributeBuild, type: TypeID = .mu
) throws -> TypeID {
	let made = try runtime.declareClass(name: name)
	var declaration = AttributeDeclaration(name: "x", isPublic: isPublic, type: type)
	declaration.build = build
	_ = try newAttribute(&runtime, declaration, in: made)
	runtime.composeClass(made)
	return made
}

/// A build mode, whether the attribute is public, and whether the constructor takes it.
struct BuildCase: Sendable, CustomTestStringConvertible {
	var isPublic: Bool
	var build: AttributeBuild
	var takes: Bool

	var testDescription: String {
		"public \(isPublic), \(build)"
	}
}

private let buildCases = [
	BuildCase(isPublic: true, build: .byAccessor, takes: true),
	BuildCase(isPublic: false, build: .byAccessor, takes: false),
	BuildCase(isPublic: false, build: .always, takes: true),
	BuildCase(isPublic: true, build: .never, takes: false),
	BuildCase(isPublic: false, build: .bound, takes: true),
]

@Suite("Coercions: the steps and the type as a value")
struct CoercionCoreTests {
	// MARK: The type as a value

	@Test(arguments: HeapMode.allCases)
	func aCoercionIsOneTypeForItsParts(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = runtime.coercionType(target: .int, definedness: .defined, source: .str)
		let again = runtime.coercionType(target: .int, definedness: .defined, source: .str)
		let name = runtime.types.name(of: type)
		let isCoercion = runtime.isCoercionType(type)
		let target = runtime.coercionTarget(of: type)
		let source = runtime.coercionSource(of: type)
		let definedness = runtime.coercionDefinedness(of: type)
		let plain = runtime.coercionTarget(of: .int)
		#expect(type == again)
		#expect(name == "Int:D(Str)")
		#expect(isCoercion)
		#expect(target == .int)
		#expect(source == .str)
		#expect(definedness == .defined)
		#expect(plain == .int)
	}

	@Test(arguments: HeapMode.allCases)
	func aCoercionHasAMetaobjectOfItsOwnKind(mode: HeapMode) throws {
		let runtime = try makeVMRuntime(mode)
		let known = runtime.findType(named: Runtime.coercionMetaTypeName)
		let short = runtime.findType(named: "Metamodel::CoercionHOW")
		#expect(known != nil)
		#expect(short == known)
	}

	@Test(arguments: HeapMode.allCases)
	func aValueOfTheTargetStays(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = runtime.coercionType(target: .int, definedness: .any, source: .str)
		let same = try runtime.coerced(.int(4), through: type)
		let unrelated = runtime.coercionType(target: .str, definedness: .any, source: .num)
		let other = try runtime.coerced(.bool(true), through: unrelated)
		#expect(same == .int(4))
		#expect(other == .absent)
	}

	// MARK: The steps

	@Test(arguments: HeapMode.allCases)
	func theMethodOfTheValueComesBeforeCOERCE(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parts = try conversion(&runtime, sourceMethod: true, coerce: true)
		let wanted = typeValue(&runtime, parts.target)
		let made = try runtime.coerce(parts.subject, to: wanted)
		#expect(made == parts.bySource)
	}

	@Test(arguments: HeapMode.allCases)
	func withoutTheMethodOfTheValueCOERCEAnswers(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parts = try conversion(&runtime, sourceMethod: false, coerce: true)
		let wanted = typeValue(&runtime, parts.target)
		let made = try runtime.coerce(parts.subject, to: wanted)
		#expect(made == parts.byTarget)
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodThatNeedsAnArgumentDoesNotBlockTheNextStep(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parts = try conversion(&runtime, sourceMethod: true, sourceTakesValue: true, coerce: true)
		let wanted = typeValue(&runtime, parts.target)
		let made = try runtime.coerce(parts.subject, to: wanted)
		#expect(made == parts.byTarget)
	}

	@Test(arguments: HeapMode.allCases)
	func withoutAnyStepTheCoercionIsImpossible(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parts = try conversion(&runtime, sourceMethod: false, coerce: false)
		let wanted = typeValue(&runtime, parts.target)
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			_ = try inner.coerce(parts.subject, to: wanted)
		}
		#expect(fault?.typeName == "X::Coerce::Impossible")
		#expect(fault?.message == "Impossible coercion from 'S' into 'T': no acceptable coercion method found")
	}

	@Test(arguments: HeapMode.allCases)
	func theAnswerOfAStepHasToBeOfTheTarget(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parts = try conversion(&runtime, sourceMethod: false, coerce: false)
		let method = try answeringMethod(&runtime, parts.target, parts.subject, takesValue: true)
		try runtime.augmentMethod("COERCE", to: parts.target, method)
		let wanted = typeValue(&runtime, parts.target)
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			_ = try inner.coerce(parts.subject, to: wanted)
		}
		#expect(fault?.typeName == "X::Coerce::Impossible")
		#expect(fault?.message == "Impossible coercion from 'S' into 'T': method COERCE returned an instance of S")
	}
}

@Suite("Attributes: what the constructor takes and what an attribute holds")
struct AttributeFormCoreTests {
	@Test(arguments: HeapMode.allCases, buildCases)
	func isBuiltDecidesWhatTheConstructorTakes(mode: HeapMode, testCase: BuildCase) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try builtClass(&runtime, "A", isPublic: testCase.isPublic, build: testCase.build)
		let object = try madeInstance(&runtime, type, [("x", .int(5))])
		let held = try attributeRead(&runtime, object, type, 0)
		let shown = runtime.shownAttributes(of: object).map { $0.name }
		#expect((held == .int(5)) == testCase.takes)
		#expect(shown == (testCase.takes ? ["x"] : []))
	}

	@Test(arguments: HeapMode.allCases)
	func aBoundAttributeIsTheContainerThatWasPassed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try builtClass(&runtime, "A", isPublic: false, build: .bound)
		let container = try makeContainer(&runtime, holding: .int(1))
		let object = try madeInstance(&runtime, type, [("x", container)])
		try runtime.assign(.int(9), to: container)
		let held = try attributeRead(&runtime, object, type, 0)
		let content = runtime.heap.decont(held)
		#expect(content == .int(9))
	}

	@Test(arguments: HeapMode.allCases)
	func aBindingAsksTheTypeWithoutCoercing(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try builtClass(&runtime, "A", isPublic: false, build: .bound, type: .int)
		let text = rootedString(&runtime, "5")
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			_ = try inner.instantiate(type, [("x", text)])
		}
		#expect(fault?.typeName == "X::TypeCheck::Binding")
	}

	@Test(arguments: HeapMode.allCases)
	func everyObjectHasItsOwnHashWithKeysOfAType(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let index = try newAttribute(&runtime, AttributeDeclaration(name: "h", sigil: .hash, isPublic: true), in: type)
		let keys = typeValue(&runtime, .int)
		let values = typeValue(&runtime, .any)
		try runtime.setAttributeKeyType(keys, values: values, forAttribute: index, of: type)
		runtime.composeClass(type)
		let first = try madeInstance(&runtime, type)
		let second = try madeInstance(&runtime, type)
		let one = try attributeRead(&runtime, first, type, index)
		let two = try attributeRead(&runtime, second, type, index)
		let oneContent = runtime.heap.decont(one)
		let twoContent = runtime.heap.decont(two)
		let isHash = runtime.heap.isHash(oneContent)
		let keepsKeys = runtime.isObjectHash(oneContent.ref)
		#expect(isHash)
		#expect(keepsKeys)
		#expect(oneContent != twoContent)
	}

	@Test(arguments: HeapMode.allCases)
	func aTypeOfKeysNeedsAHash(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let index = try publicScalar(&runtime, "x", in: type)
		let keys = typeValue(&runtime, .int)
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			try inner.setAttributeKeyType(keys, values: keys, forAttribute: index, of: type)
		}
		#expect(fault != nil)
	}

	@Test(arguments: HeapMode.allCases)
	func anAttributeOfACoercingTypeStartsOutAsItsTarget(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let coercing = runtime.coercionType(target: .int, definedness: .any, source: .str)
		let type = try builtClass(&runtime, "A", isPublic: true, build: .byAccessor, type: coercing)
		let object = try madeInstance(&runtime, type)
		let held = try attributeRead(&runtime, object, type, 0)
		let empty = typeValue(&runtime, .int)
		let content = runtime.heap.decont(held)
		#expect(content == empty)
	}

	@Test(arguments: HeapMode.allCases)
	func aSnapshotKeepsTheBuildMode(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let sourceBaseline = source.captureBaseline()
		let hidden = try builtClass(&source, "A", isPublic: true, build: .never)
		let taken = try builtClass(&source, "B", isPublic: false, build: .always)
		let snapshot = try source.captureSnapshot(baseline: sourceBaseline)
		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		try copy.adopt(snapshot, baseline: copyBaseline)
		let ignoring = try madeInstance(&copy, hidden, [("x", .int(5))])
		let taking = try madeInstance(&copy, taken, [("x", .int(5))])
		let ignored = try attributeRead(&copy, ignoring, hidden, 0)
		let held = try attributeRead(&copy, taking, taken, 0)
		let ignoredContent = copy.heap.decont(ignored)
		let heldContent = copy.heap.decont(held)
		#expect(ignoredContent != .int(5))
		#expect(heldContent == .int(5))
	}
}
