// Tests of what answers for a method the invocant does not have: `FALLBACK`
// methods and attributes that delegate every name, the order in which the
// classes are asked, what the runtime remembers about it and when it forgets.
//
// The expected values are the rules of the language written out by hand.
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

// A `FALLBACK` of `owner`, `(self, $name)`, that returns `tag`.
private func fallbackReturning(_ runtime: inout Runtime, _ owner: TypeID, _ tag: Int64) throws -> Value {
	var builder = CodeBuilder(name: "FALLBACK", parameterCount: 2)
	builder.closureType = .method
	builder.declareParameter(0, name: "self", type: owner)
	builder.declareParameter(1, name: "$name", type: .any)
	let result = builder.newRegister()
	builder.emitLoadInt(result, tag)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A `FALLBACK` of `owner` that returns the name it was given.
private func fallbackNaming(_ runtime: inout Runtime, _ owner: TypeID) throws -> Value {
	var builder = CodeBuilder(name: "FALLBACK", parameterCount: 2)
	builder.closureType = .method
	builder.declareParameter(0, name: "self", type: owner)
	builder.declareParameter(1, name: "$name", type: .any)
	builder.emit(.ret, builder.parameter(1))
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// What a call a program has written ends in; the value is rooted.
private func writtenOutcome(_ runtime: inout Runtime, _ name: String, on invocant: Value) -> RunOutcome {
	let symbol = runtime.symbols.intern(name)
	do throws(Raise) {
		let value = try runtime.callWrittenMethod(symbol, on: invocant)
		return .value(keepValue(&runtime, value))
	} catch {
		return .fault(runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded"))
	}
}

// (receiver) -> receiver.name()
private func callInstruction(_ runtime: inout Runtime, _ name: String) throws -> Value {
	let symbol = runtime.symbols.intern(name)
	var builder = CodeBuilder(name: "call \(name)", parameterCount: 1)
	let constant = builder.constant(symbol: symbol)
	let window = builder.newRegister()
	builder.emit(.move, window, builder.parameter(0))
	builder.emitCallMethod(constant, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// A class with a `FALLBACK` that returns `tag`.
private func classWithFallback(
	_ runtime: inout Runtime, _ name: String, _ tag: Int64, _ parents: [TypeID] = []
) throws -> TypeID {
	let type = try runtime.declareClass(name: name, parents: parents)
	try runtime.addCodeMethod("FALLBACK", to: type, try fallbackReturning(&runtime, type, tag))
	runtime.composeClass(type)
	return type
}

// A class with an attribute that answers for every name, and an object of it
// whose attribute holds an object of a class with the method `greet`, which
// returns 10.
private func delegatingObject(
	_ runtime: inout Runtime, fallback: Int64? = nil
) throws -> (type: TypeID, object: Value) {
	let inner = try composedClass(&runtime, "Inner")
	try runtime.addCodeMethod("greet", to: inner, try tagMethod(&runtime, inner, 10))
	let outer = try runtime.declareClass(name: "Outer")
	let index = try newAttribute(&runtime, AttributeDeclaration(name: "inner"), in: outer)
	if let fallback {
		try runtime.addCodeMethod("FALLBACK", to: outer, try fallbackReturning(&runtime, outer, fallback))
	}
	runtime.delegateAll(toAttribute: index, of: outer)
	runtime.composeClass(outer)
	let target = try madeInstance(&runtime, inner)
	let object = try madeInstance(&runtime, outer)
	try attributeWrite(&runtime, object, outer, index, target)
	return (outer, object)
}

@Suite("Calls of a missing method")
struct MissingMethodCoreTests {
	// MARK: FALLBACK

	@Test(arguments: HeapMode.allCases)
	func aWrittenCallReachesTheFallbackWithTheName(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		try runtime.addCodeMethod("FALLBACK", to: type, try fallbackNaming(&runtime, type))
		runtime.composeClass(type)
		let object = try madeInstance(&runtime, type)
		let outcome = writtenOutcome(&runtime, "nonesuch", on: object)
		let name = resultString(outcome, &runtime)
		#expect(name == "nonesuch")
	}

	@Test(arguments: HeapMode.allCases)
	func theCallInstructionReachesTheFallbackToo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try classWithFallback(&runtime, "A", 1)
		let object = try madeInstance(&runtime, type)
		let caller = try callInstruction(&runtime, "nonesuch")
		let first = runCode(&runtime, caller, [object])
		let again = runCode(&runtime, caller, [object])
		#expect(first.returned == .int(1))
		#expect(again.returned == .int(1))
	}

	// What answers is made for the call and held by nothing else: with the
	// stress heap it is gone before its frame is made, unless it is rooted.
	@Test(arguments: HeapMode.allCases)
	func aCallByANameComputedAtRunTimeReachesTheFallback(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		try runtime.addCodeMethod("FALLBACK", to: type, try fallbackNaming(&runtime, type))
		runtime.composeClass(type)
		let object = try madeInstance(&runtime, type)
		let text = keepValue(&runtime, runtime.heap.makeStr("nonesuch"))
		let native = runtime.intrinsics.callMethodNamed
		let outcome = try nativeOutcome(&runtime, native, [text, object])
		let name = resultString(outcome, &runtime)
		#expect(name == "nonesuch")
	}

	@Test(arguments: HeapMode.allCases)
	func theRuntimeCallingByItselfDoesNotAskTheFallback(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try classWithFallback(&runtime, "A", 1)
		let object = try madeInstance(&runtime, type)
		let outcome = methodOutcome(&runtime, "nonesuch", on: object)
		#expect(outcome.failure?.typeName == "X::Method::NotFound")
	}

	@Test(arguments: HeapMode.allCases, ["CALL-ME", "sink"])
	func someNamesNeverReachTheFallback(mode: HeapMode, name: String) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try classWithFallback(&runtime, "A", 1)
		let object = try madeInstance(&runtime, type)
		let outcome = writtenOutcome(&runtime, name, on: object)
		#expect(outcome.returned != .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodThatExistsBeatsTheFallback(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try classWithFallback(&runtime, "A", 1)
		try runtime.addCodeMethod("m", to: type, try tagMethod(&runtime, type, 2))
		let object = try madeInstance(&runtime, type)
		let outcome = writtenOutcome(&runtime, "m", on: object)
		#expect(outcome.returned == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func theNearestClassAnswersAndADerivedOneInherits(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try classWithFallback(&runtime, "P", 1)
		let child = try classWithFallback(&runtime, "C", 2, [parent])
		let grandchild = try composedClass(&runtime, "D", [child])
		let ofParent = try madeInstance(&runtime, parent)
		let ofChild = try madeInstance(&runtime, child)
		let ofGrandchild = try madeInstance(&runtime, grandchild)
		let fromParent = writtenOutcome(&runtime, "x", on: ofParent)
		let fromChild = writtenOutcome(&runtime, "x", on: ofChild)
		let fromGrandchild = writtenOutcome(&runtime, "x", on: ofGrandchild)
		#expect(fromParent.returned == .int(1))
		#expect(fromChild.returned == .int(2))
		#expect(fromGrandchild.returned == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func aSubmethodFallbackAnswersForDerivedClassesToo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try runtime.declareClass(name: "P")
		try runtime.addSubmethod("FALLBACK", to: parent, try fallbackReturning(&runtime, parent, 4))
		runtime.composeClass(parent)
		let child = try composedClass(&runtime, "C", [parent])
		let object = try madeInstance(&runtime, child)
		let outcome = writtenOutcome(&runtime, "x", on: object)
		#expect(outcome.returned == .int(4))
	}

	// MARK: Delegation

	@Test(arguments: HeapMode.allCases)
	func aDelegatingAttributeTakesTheNamesItsValueHas(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = try delegatingObject(&runtime)
		let delegated = writtenOutcome(&runtime, "greet", on: made.object)
		let unknown = writtenOutcome(&runtime, "nonesuch", on: made.object)
		#expect(delegated.returned == .int(10))
		#expect(unknown.failure?.typeName == "X::Method::NotFound")
	}

	@Test(arguments: HeapMode.allCases)
	func theDelegateOfAClassComesBeforeItsFallback(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = try delegatingObject(&runtime, fallback: 2)
		let delegated = writtenOutcome(&runtime, "greet", on: made.object)
		let other = writtenOutcome(&runtime, "nonesuch", on: made.object)
		#expect(delegated.returned == .int(10))
		#expect(other.returned == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func theFallbackOfASubclassBeatsTheDelegateOfItsParent(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = try delegatingObject(&runtime)
		let child = try classWithFallback(&runtime, "Child", 3, [made.type])
		let object = try madeInstance(&runtime, child)
		let outcome = writtenOutcome(&runtime, "greet", on: object)
		#expect(outcome.returned == .int(3))
	}

	@Test(arguments: HeapMode.allCases)
	func aTypeObjectHasNoAttributeToDelegateTo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = try delegatingObject(&runtime)
		let typeObject = typeValue(&runtime, made.type)
		let outcome = writtenOutcome(&runtime, "greet", on: typeObject)
		#expect(outcome.failure?.typeName == "X::AdHoc")
		#expect(outcome.failure?.message == "Cannot look up attributes in a Outer type object. Did you forget a '.new'?")
	}

	// MARK: What the runtime remembers

	@Test(arguments: HeapMode.allCases)
	func augmentingWithAFallbackForgetsTheRememberedMiss(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let object = try madeInstance(&runtime, type)
		let first = writtenOutcome(&runtime, "nonesuch", on: object)
		let again = writtenOutcome(&runtime, "nonesuch", on: object)
		try runtime.augmentMethod("FALLBACK", to: type, try fallbackReturning(&runtime, type, 5))
		let after = writtenOutcome(&runtime, "nonesuch", on: object)
		#expect(first.failure?.typeName == "X::Method::NotFound")
		#expect(again.failure?.typeName == "X::Method::NotFound")
		#expect(after.returned == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func augmentingAParentForgetsWhatASubclassRemembered(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try composedClass(&runtime, "P")
		let child = try composedClass(&runtime, "C", [parent])
		let object = try madeInstance(&runtime, child)
		let before = writtenOutcome(&runtime, "x", on: object)
		try runtime.augmentMethod("FALLBACK", to: parent, try fallbackReturning(&runtime, parent, 6))
		let after = writtenOutcome(&runtime, "x", on: object)
		#expect(before.failure?.typeName == "X::Method::NotFound")
		#expect(after.returned == .int(6))
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodAddedByAugmentBeatsTheFallbackThatAnsweredBefore(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try classWithFallback(&runtime, "A", 1)
		let object = try madeInstance(&runtime, type)
		let before = writtenOutcome(&runtime, "m", on: object)
		try runtime.augmentMethod("m", to: type, try tagMethod(&runtime, type, 2))
		let after = writtenOutcome(&runtime, "m", on: object)
		#expect(before.returned == .int(1))
		#expect(after.returned == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func delegatingLaterForgetsTheRememberedMiss(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let inner = try composedClass(&runtime, "Inner")
		try runtime.addCodeMethod("greet", to: inner, try tagMethod(&runtime, inner, 10))
		let outer = try runtime.declareClass(name: "Outer")
		let index = try newAttribute(&runtime, AttributeDeclaration(name: "inner"), in: outer)
		runtime.composeClass(outer)
		let target = try madeInstance(&runtime, inner)
		let object = try madeInstance(&runtime, outer)
		try attributeWrite(&runtime, object, outer, index, target)
		let before = writtenOutcome(&runtime, "greet", on: object)
		runtime.delegateAll(toAttribute: index, of: outer)
		let after = writtenOutcome(&runtime, "greet", on: object)
		#expect(before.failure?.typeName == "X::Method::NotFound")
		#expect(after.returned == .int(10))
	}

	// MARK: The metaobject

	@Test(arguments: HeapMode.allCases)
	func aFallbackAddedByTheMetaobjectAnswersForNoOtherName(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let code = try fallbackReturning(&runtime, type, 1)
		let how = keepValue(&runtime, runtime.metaObject(of: type))
		let typeObject = typeValue(&runtime, type)
		let name = rootedString(&runtime, "FALLBACK")
		let added = methodOutcome(&runtime, "add_method", on: how, [typeObject, name, code])
		let object = try madeInstance(&runtime, type)
		let other = writtenOutcome(&runtime, "x", on: object)
		#expect(added.failure == nil)
		#expect(other.failure?.typeName == "X::Method::NotFound")
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodAddedByTheMetaobjectIsFoundByASubclass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let child = try composedClass(&runtime, "B", [type])
		let object = try madeInstance(&runtime, child)
		let before = methodOutcome(&runtime, "z", on: object)
		let code = try tagMethod(&runtime, type, 7)
		let how = keepValue(&runtime, runtime.metaObject(of: type))
		let typeObject = typeValue(&runtime, type)
		let name = rootedString(&runtime, "z")
		_ = methodOutcome(&runtime, "add_method", on: how, [typeObject, name, code])
		let after = methodOutcome(&runtime, "z", on: object)
		#expect(before.failure?.typeName == "X::Method::NotFound")
		#expect(after.returned == .int(7))
	}

	@Test(arguments: HeapMode.allCases)
	func lookupDoesNotSeeTheFallbackAndFindMethodDoes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try classWithFallback(&runtime, "A", 1)
		let how = keepValue(&runtime, runtime.metaObject(of: type))
		let typeObject = typeValue(&runtime, type)
		let name = rootedString(&runtime, "nonesuch")
		let mu = typeValue(&runtime, .mu)
		let looked = methodOutcome(&runtime, "lookup", on: how, [typeObject, name])
		let found = methodOutcome(&runtime, "find_method", on: how, [typeObject, name])
		let callable = try #require(found.returned, "\(found)")
		let object = try madeInstance(&runtime, type)
		let called = runCode(&runtime, callable, [object])
		#expect(looked.returned == mu)
		#expect(callable != mu)
		#expect(called.returned == .int(1))
	}

	// MARK: Forms of calls

	@Test(arguments: HeapMode.allCases)
	func theMaybeCallReachesTheFallbackAndTheEveryCallDoesNot(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try classWithFallback(&runtime, "A", 1)
		let object = try madeInstance(&runtime, type)
		let text = rootedString(&runtime, "nonesuch")
		let maybe = try routineOutcome(&runtime, Runtime.callMethodIfAnyRoutineName, [text, object])
		let every = try routineOutcome(&runtime, Runtime.callEveryMethodRoutineName, [.int(0), text, object])
		let list = try #require(every.returned, "\(every)")
		let elements = listElements(&runtime, list)
		#expect(maybe.returned == .int(1))
		#expect(elements.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func aQualifiedNameReachesOnlyTheFallbackOfTheNamedClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try composedClass(&runtime, "P")
		let child = try classWithFallback(&runtime, "C", 2, [parent])
		let object = try madeInstance(&runtime, child)
		let found = keepValue(&runtime, try runtime.qualifiedMethod(named: "nonesuch", of: child, on: object))
		let called = runCode(&runtime, found, [object])
		let refused = caughtFault(&runtime) { (runtime: inout Runtime) throws(Raise) -> Void in
			_ = try runtime.qualifiedMethod(named: "nonesuch", of: parent, on: object)
		}
		#expect(called.returned == .int(2))
		#expect(refused?.typeName == "X::Method::InvalidQualifier")
	}
}
