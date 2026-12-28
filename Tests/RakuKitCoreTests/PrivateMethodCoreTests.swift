// Tests of private methods and trust in the core: the row of private methods
// of a class, apart from the methods a call by name finds, what a role brings
// to it, what a body that runs again leaves in it, the native functions that
// add and find such a method, the metamethods that ask about them, who is
// trusted, and a snapshot of a class that has both.
//
// The expected values are the rules of the language written out by hand.
// Every test that allocates runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

@Suite("Private methods")
struct PrivateMethodCoreTests {
	// MARK: A namespace of their own

	@Test(arguments: HeapMode.allCases)
	func aPrivateMethodIsNotAMethodACallByNameFinds(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let code = try tagMethod(&runtime, type, 1)
		try runtime.addPrivateMethod("p", to: type, code)
		let object = try madeInstance(&runtime, type)
		let found = runtime.privateMethod(named: "p", in: type)
		let called = methodOutcome(&runtime, "p", on: object)
		let symbol = runtime.symbols.intern("p")
		let listed = runtime.introspectMethodNames(of: type).map { $0.name }
		let answering = runtime.methodsAnswering(symbol, in: type).count
		let answers = runtime.methodAnswers(symbol, on: object)
		#expect(found == code)
		#expect(called.failure?.code == .methodNotFound)
		#expect(!listed.contains(symbol))
		#expect(answering == 0)
		#expect(!answers)
	}

	@Test(arguments: HeapMode.allCases)
	func aPrivateAndAPublicMethodShareAName(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let hidden = try tagMethod(&runtime, type, 1)
		let shown = try tagMethod(&runtime, type, 2)
		try runtime.addPrivateMethod("m", to: type, hidden)
		try runtime.addCodeMethod("m", to: type, shown)
		let object = try madeInstance(&runtime, type)
		let called = methodOutcome(&runtime, "m", on: object)
		let found = runtime.privateMethod(named: "m", in: type)
		#expect(called.returned == .int(2))
		#expect(found == hidden)
	}

	@Test(arguments: HeapMode.allCases)
	func aPrivateMethodIsNotInheritedAndKeepsItsOrder(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try composedClass(&runtime, "P")
		let child = try composedClass(&runtime, "C", [parent])
		try runtime.addPrivateMethod("b", to: parent, try tagMethod(&runtime, parent, 1))
		try runtime.addPrivateMethod("a", to: parent, try tagMethod(&runtime, parent, 2))
		let inherited = runtime.privateMethod(named: "b", in: child)
		let unknown = runtime.privateMethod(named: "nonesuch", in: parent)
		let names = runtime.privateMethodNames(of: parent)
		let ofChild = runtime.privateMethodNames(of: child)
		#expect(inherited == nil)
		#expect(unknown == nil)
		#expect(names == ["b", "a"])
		#expect(ofChild.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func onlyCodeIsAddedAndABuiltInTypeTakesIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let code = try tagMethod(&runtime, type, 1)
		let notCode = caughtFault(&runtime) { (runtime: inout Runtime) throws(Raise) -> Void in
			try runtime.addPrivateMethod("p", to: type, .int(1))
		}
		let builtin = caughtFault(&runtime) { (runtime: inout Runtime) throws(Raise) -> Void in
			try runtime.addPrivateMethod("p", to: .int, code)
		}
		let found = runtime.privateMethod(named: "p", in: .int)
		let inOther = runtime.privateMethod(named: "p", in: .str)
		#expect(notCode?.code == .invalidOperand)
		#expect(builtin == nil)
		#expect(found != nil)
		#expect(inOther == nil)
	}

	// MARK: From a role

	@Test(arguments: HeapMode.allCases)
	func theMethodTheClassDeclaresStaysWhenARoleBringsTheName(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try bareRole(&runtime, "R")
		let type = try composedClass(&runtime, "A")
		let own = try tagMethod(&runtime, type, 1)
		let brought = try tagMethod(&runtime, type, 2)
		try runtime.addPrivateMethod("p", to: type, own)
		try asRole(&runtime, role, in: type) { runtime in
			try runtime.addPrivateMethod("p", to: type, brought)
		}
		let found = runtime.privateMethod(named: "p", in: type)
		let names = runtime.privateMethodNames(of: type)
		#expect(found == own)
		#expect(names == ["p"])
	}

	@Test(arguments: HeapMode.allCases)
	func theMethodTheClassDeclaresTakesThePlaceOfTheOneOfARole(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try bareRole(&runtime, "R")
		let type = try composedClass(&runtime, "A")
		let own = try tagMethod(&runtime, type, 1)
		let brought = try tagMethod(&runtime, type, 2)
		try asRole(&runtime, role, in: type) { runtime in
			try runtime.addPrivateMethod("p", to: type, brought)
		}
		let before = runtime.privateMethod(named: "p", in: type)
		try runtime.addPrivateMethod("p", to: type, own)
		let after = runtime.privateMethod(named: "p", in: type)
		let names = runtime.privateMethodNames(of: type)
		#expect(before == brought)
		#expect(after == own)
		#expect(names == ["p"])
	}

	// MARK: A body that runs again, and augmenting

	@Test(arguments: HeapMode.allCases)
	func aBodyThatRunsAgainLosesItsOwnMethodsAndKeepsTheLateOnes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		runtime.beginClassBody(type)
		try runtime.addPrivateMethod("own", to: type, try tagMethod(&runtime, type, 1))
		runtime.composeClass(type)
		try runtime.augmentPrivateMethod("late", to: type, try tagMethod(&runtime, type, 2))
		let before = runtime.privateMethodNames(of: type)
		runtime.beginClassBody(type)
		let during = runtime.privateMethodNames(of: type)
		runtime.composeClass(type)
		#expect(before == ["own", "late"])
		#expect(during == ["late"])
	}

	@Test(arguments: HeapMode.allCases)
	func augmentingTwiceWithTheSameCodePassesAndWithOtherCodeFails(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let first = try tagMethod(&runtime, type, 1)
		let other = try tagMethod(&runtime, type, 2)
		try runtime.augmentPrivateMethod("p", to: type, first)
		let again = caughtFault(&runtime) { (runtime: inout Runtime) throws(Raise) -> Void in
			try runtime.augmentPrivateMethod("p", to: type, first)
		}
		let refused = caughtFault(&runtime) { (runtime: inout Runtime) throws(Raise) -> Void in
			try runtime.augmentPrivateMethod("p", to: type, other)
		}
		let found = runtime.privateMethod(named: "p", in: type)
		#expect(again == nil)
		#expect(refused?.typeName == "X::AdHoc")
		#expect(refused?.message == "Private method 'p' already declared in package A")
		#expect(found == first)
	}

	// MARK: The native functions of a call

	@Test(arguments: HeapMode.allCases)
	func theFunctionsAddAndFindAMethod(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let code = try tagMethod(&runtime, type, 7)
		let typeObject = typeValue(&runtime, type)
		let text = rootedString(&runtime, "p")
		let added = try routineOutcome(&runtime, Runtime.addPrivateMethodRoutineName, [typeObject, text, code])
		let object = try madeInstance(&runtime, type)
		let number = symbolArgument(&runtime, "p")
		let byNumber = try routineOutcome(&runtime, Runtime.privateMethodRoutineName, [typeObject, object, number])
		let byText = try routineOutcome(&runtime, Runtime.privateMethodRoutineName, [typeObject, object, text])
		let found = try #require(byNumber.returned, "\(byNumber)")
		let result = runCode(&runtime, found, [object])
		#expect(added.returned == code)
		#expect(found == code)
		#expect(byText.returned == code)
		#expect(result.returned == .int(7))
	}

	@Test(arguments: HeapMode.allCases)
	func theInvocantMayBeASubclassButNoOtherType(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let child = try composedClass(&runtime, "B", [type])
		let other = try composedClass(&runtime, "D")
		let code = try tagMethod(&runtime, type, 1)
		try runtime.addPrivateMethod("p", to: type, code)
		let typeObject = typeValue(&runtime, type)
		let number = symbolArgument(&runtime, "p")
		let ofChild = try madeInstance(&runtime, child)
		let ofOther = try madeInstance(&runtime, other)
		let accepted = try routineOutcome(&runtime, Runtime.privateMethodRoutineName, [typeObject, ofChild, number])
		let onTypeObject = try routineOutcome(&runtime, Runtime.privateMethodRoutineName, [typeObject, typeObject, number])
		let refused = try routineOutcome(&runtime, Runtime.privateMethodRoutineName, [typeObject, ofOther, number])
		#expect(accepted.returned == code)
		#expect(onTypeObject.returned == code)
		#expect(refused.failure?.typeName == "X::TypeCheck::Binding::Parameter")
		#expect(refused.failure?.message.hasPrefix("Type check failed in binding to parameter '<anon>'; expected A but got D") == true)
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodTheClassDoesNotHaveIsNotFound(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let typeObject = typeValue(&runtime, type)
		let object = try madeInstance(&runtime, type)
		let number = symbolArgument(&runtime, "nonesuch")
		let outcome = try routineOutcome(&runtime, Runtime.privateMethodRoutineName, [typeObject, object, number])
		#expect(outcome.failure?.typeName == "X::Method::NotFound")
		#expect(outcome.failure?.message == "No such private method '!nonesuch' for invocant of type 'A'")
		#expect(outcome.failure?.fields == [
			FaultField("method", .string("nonesuch")),
			FaultField("typename", .string("A")),
			FaultField("private", .boolean(true)),
		])
	}

	// MARK: The metaobject

	@Test(arguments: HeapMode.allCases)
	func theMetaObjectFindsAndListsThePrivateMethods(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let code = try tagMethod(&runtime, type, 1)
		try runtime.addPrivateMethod("p", to: type, code)
		let how = keepValue(&runtime, runtime.metaObject(of: type))
		let typeObject = typeValue(&runtime, type)
		let name = rootedString(&runtime, "p")
		let missingName = rootedString(&runtime, "q")
		let found = methodOutcome(&runtime, "find_private_method", on: how, [typeObject, name])
		let missing = methodOutcome(&runtime, "find_private_method", on: how, [typeObject, missingName])
		let listed = methodOutcome(&runtime, "private_methods", on: how, [typeObject])
		let list = try #require(listed.returned, "\(listed)")
		let elements = listElements(&runtime, list)
		let mu = typeValue(&runtime, .mu)
		#expect(found.returned == code)
		#expect(missing.returned == mu)
		#expect(elements == [code])
	}

	// MARK: Trust

	@Test(arguments: HeapMode.allCases)
	func theClassItselfAndTheTypesItTrustsAreTrusted(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let owner = try composedClass(&runtime, "A")
		let friend = try composedClass(&runtime, "B")
		let derived = try composedClass(&runtime, "C", [friend])
		let beforeTrust = runtime.isTrusted(friend, by: owner)
		let declared = runtime.declareTrust(of: friend, by: owner)
		let itself = runtime.isTrusted(owner, by: owner)
		let afterTrust = runtime.isTrusted(friend, by: owner)
		let ofDerived = runtime.isTrusted(derived, by: owner)
		let backwards = runtime.isTrusted(owner, by: friend)
		let global = runtime.isTrusted(nil, by: owner)
		#expect(!beforeTrust)
		#expect(declared)
		#expect(itself)
		#expect(afterTrust)
		#expect(!ofDerived)
		#expect(!backwards)
		#expect(!global)
	}

	@Test(arguments: HeapMode.allCases)
	func codeOutsideEveryPackageIsTrustedWhenTheClassSaysSo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let owner = try composedClass(&runtime, "A")
		let other = try composedClass(&runtime, "B")
		let declared = runtime.declareTrust(of: nil, by: owner)
		let global = runtime.isTrusted(nil, by: owner)
		let ofClass = runtime.isTrusted(other, by: owner)
		let byBuiltin = runtime.declareTrust(of: other, by: .int)
		#expect(declared)
		#expect(global)
		#expect(!ofClass)
		#expect(!byBuiltin)
	}

	// MARK: Snapshot

	@Test(arguments: HeapMode.allCases)
	func thePrivateMethodsAndTheTrustAreInTheDigest(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let friend = try composedClass(&runtime, "B")
		let code = try tagMethod(&runtime, type, 1)
		let empty = runtime.stateDigest()
		try runtime.addPrivateMethod("p", to: type, code)
		let withMethod = runtime.stateDigest()
		runtime.declareTrust(of: friend, by: type)
		let withTrust = runtime.stateDigest()
		runtime.declareTrust(of: nil, by: type)
		let withGlobal = runtime.stateDigest()
		let byMethod = withMethod.differingSections(from: empty)
		let byTrust = withTrust.differingSections(from: withMethod)
		let byGlobal = withGlobal.differingSections(from: withTrust)
		#expect(!byMethod.isEmpty)
		#expect(!byTrust.isEmpty)
		#expect(!byGlobal.isEmpty)
	}

	@Test("a class with a private method and trust is the same after a snapshot was written and read", arguments: HeapMode.allCases)
	func aSnapshotKeepsPrivateMethodsAndTrust(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		let type = try composedClass(&source, "A")
		let friend = try composedClass(&source, "B")
		let code = try tagMethod(&source, type, 7)
		try source.addPrivateMethod("p", to: type, code)
		source.declareTrust(of: friend, by: type)
		source.declareTrust(of: nil, by: type)
		let object = try madeInstance(&source, type)
		let snapshot = try source.captureSnapshot(baseline: baseline)
		let encoded = source.encodeSnapshot(snapshot)
		let bytes = try #require(encoded, "the snapshot has a written form")
		let digest = source.stateDigest()

		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		let decoded = decodeBytes(bytes, by: copy, baseline: copyBaseline)
		let image = try #require(decoded, "the bytes are a snapshot")
		try copy.adopt(image, baseline: copyBaseline)
		let differing = copy.stateDigest().differingSections(from: digest)
		copy.heap.collect()
		let names = copy.privateMethodNames(of: type)
		let found = copy.privateMethod(named: "p", in: type)
		let trusted = copy.isTrusted(friend, by: type)
		let global = copy.isTrusted(nil, by: type)
		let callable = try #require(found)
		let result = runCode(&copy, callable, [object])
		#expect(differing.isEmpty, "differing sections: \(differing)")
		#expect(names == ["p"])
		#expect(found == code)
		#expect(trusted)
		#expect(global)
		#expect(result.returned == .int(7))
	}
}
