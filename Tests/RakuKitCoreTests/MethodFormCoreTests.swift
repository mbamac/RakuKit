// Tests of what the forms of method calls ask of the core: whether a call by
// name would find a method (`.?name`), calling what every class of the
// invocant declares under a name (`.*name`, `.+name`), and which method a
// call qualified by the name of a role finds.
//
// The expected values are the rules of the language written out by hand.
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

// A method `(self, $x)` that returns `$x` as it was passed.
private func passingMethod(_ runtime: inout Runtime, _ owner: TypeID) throws -> Value {
	var builder = CodeBuilder(name: "passing method", parameterCount: 2)
	builder.closureType = .method
	builder.declareParameter(0, name: "self", type: owner)
	builder.declareParameter(1, name: "$x", type: .any)
	builder.emit(.ret, builder.parameter(1))
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// What `.*` or `.+` gives: the numbers in the list, in order.
private func everyNumber(
	_ runtime: inout Runtime, _ name: String, on object: Value, mustFind: Bool = false, _ arguments: [Value] = []
) throws -> [Value] {
	let text = rootedString(&runtime, name)
	let outcome = try routineOutcome(
		&runtime, Runtime.callEveryMethodRoutineName, [.int(mustFind ? 1 : 0), text, object] + arguments)
	let list = try #require(outcome.returned, "\(outcome)")
	return listElements(&runtime, list)
}

// Composes a role into a class and adds to it a method `m` the role brings.
private func bringMethod(_ runtime: inout Runtime, _ role: TypeID, into type: TypeID, tag: Int64) throws -> Value {
	_ = try runtime.beginComposition(of: role, into: type)
	let method = try tagMethod(&runtime, type, tag)
	try asRole(&runtime, role, in: type) { runtime in
		try runtime.addCodeMethod("m", to: type, method)
	}
	return method
}

// What `$object.Qualifier::m` finds when called, or the failure of finding it.
private func qualifiedResult(
	_ runtime: inout Runtime, _ qualifier: TypeID, on object: Value, from caller: TypeID? = nil
) -> RunOutcome {
	do throws(Raise) {
		let method = keepValue(&runtime, try runtime.qualifiedMethod(named: "m", of: qualifier, on: object, from: caller))
		return runCode(&runtime, method, [object])
	} catch {
		return .fault(runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded"))
	}
}

@Suite("Forms of method calls")
struct MethodFormCoreTests {
	// MARK: Whether a method answers

	@Test(arguments: HeapMode.allCases)
	func anOwnOrInheritedMethodAnswers(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try composedClass(&runtime, "P")
		let child = try composedClass(&runtime, "C", [parent])
		try runtime.addCodeMethod("m", to: parent, try tagMethod(&runtime, parent, 1))
		let object = try madeInstance(&runtime, child)
		let number = symbolArgument(&runtime, "m")
		let text = rootedString(&runtime, "m")
		let unused = rootedString(&runtime, "nothing has this name")
		let byNumber = try routineOutcome(&runtime, Runtime.methodAnswersRoutineName, [object, number])
		let byText = try routineOutcome(&runtime, Runtime.methodAnswersRoutineName, [object, text])
		let missing = try routineOutcome(&runtime, Runtime.methodAnswersRoutineName, [object, unused])
		let symbol = runtime.symbols.intern("m")
		let other = runtime.symbols.intern("n")
		let answers = runtime.methodAnswers(symbol, on: object)
		let doesNot = runtime.methodAnswers(other, on: object)
		#expect(byNumber.returned == .bool(true))
		#expect(byText.returned == .bool(true))
		#expect(missing.returned == .bool(false))
		#expect(answers)
		#expect(!doesNot)
	}

	// MARK: Every method

	@Test(arguments: HeapMode.allCases)
	func everyClassThatDeclaresTheNameIsCalledNearestFirst(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let top = try composedClass(&runtime, "T")
		let middle = try composedClass(&runtime, "M", [top])
		let bottom = try composedClass(&runtime, "B", [middle])
		try runtime.addCodeMethod("m", to: top, try tagMethod(&runtime, top, 1))
		try runtime.addCodeMethod("m", to: bottom, try tagMethod(&runtime, bottom, 3))
		let object = try madeInstance(&runtime, bottom)
		// `M` inherits the method and adds nothing.
		let results = try everyNumber(&runtime, "m", on: object)
		#expect(results == [.int(3), .int(1)])
	}

	@Test(arguments: HeapMode.allCases)
	func aSubmethodOfAnAncestorAnswersToo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try composedClass(&runtime, "P")
		let child = try composedClass(&runtime, "C", [parent])
		try runtime.addSubmethod("m", to: parent, try tagMethod(&runtime, parent, 1))
		try runtime.addCodeMethod("m", to: child, try tagMethod(&runtime, child, 2))
		let object = try madeInstance(&runtime, child)
		let results = try everyNumber(&runtime, "m", on: object)
		#expect(results == [.int(2), .int(1)])
	}

	@Test(arguments: HeapMode.allCases)
	func theCandidatesOfAClassAreOneCall(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try composedClass(&runtime, "P")
		let child = try composedClass(&runtime, "C", [parent])
		try runtime.addMultiMethod("m", to: parent, try tagCandidate(&runtime, parent, .int, 1))
		try runtime.addMultiMethod("m", to: parent, try tagCandidate(&runtime, parent, .str, 2))
		runtime.composeClass(parent)
		try runtime.addCodeMethod("m", to: child, try tagCandidate(&runtime, child, .int, 3))
		let object = try madeInstance(&runtime, child)
		let results = try everyNumber(&runtime, "m", on: object, [.int(5)])
		#expect(results == [.int(3), .int(1)])
	}

	@Test(arguments: HeapMode.allCases)
	func withoutAnyMethodTheListIsEmptyUnlessOneMustBeFound(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "C")
		let object = try madeInstance(&runtime, type)
		let none = try everyNumber(&runtime, "m", on: object)
		let text = rootedString(&runtime, "m")
		let failed = try routineOutcome(&runtime, Runtime.callEveryMethodRoutineName, [.int(1), text, object])
		#expect(none.isEmpty)
		#expect(failed.failure?.typeName == "X::Method::NotFound")
		#expect(failed.failure?.message == "No such method 'm' for invocant of type 'C'")
		#expect(failed.failure?.fields == [
			FaultField("method", .string("m")),
			FaultField("typename", .string("C")),
			FaultField("private", .boolean(false)),
		])
	}

	@Test(arguments: HeapMode.allCases)
	func aContainerReturnedStaysAContainerInTheList(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "C")
		try runtime.addCodeMethod("m", to: type, try passingMethod(&runtime, type))
		let object = try madeInstance(&runtime, type)
		let cell = try makeContainer(&runtime, holding: .int(4))
		let text = rootedString(&runtime, "m")
		let outcome = try routineOutcome(&runtime, Runtime.callEveryMethodRoutineName, [.int(0), text, object, cell])
		let list = try #require(outcome.returned, "\(outcome)")
		let count = runtime.heap.listCount(list.ref)
		try #require(count == 1)
		let element = runtime.heap.listSlot(list.ref, 0)
		#expect(element == cell)
	}

	@Test(arguments: HeapMode.allCases)
	func oneResultMakesAListOfOne(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let outcome = try routineOutcome(&runtime, Runtime.listOfOneRoutineName, [.int(9)])
		let list = try #require(outcome.returned, "\(outcome)")
		let elements = listElements(&runtime, list)
		#expect(elements == [.int(9)])
	}

	// MARK: A call qualified by a role

	@Test(arguments: HeapMode.allCases)
	func theMethodOfARoleIsFoundAlsoWhereTheClassReplacedIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try bareRole(&runtime, "R")
		let type = try runtime.declareClass(name: "C")
		_ = try bringMethod(&runtime, role, into: type, tag: 1)
		try runtime.addCodeMethod("m", to: type, try tagMethod(&runtime, type, 2))
		runtime.composeClass(type)
		let object = try madeInstance(&runtime, type)
		let qualified = qualifiedResult(&runtime, role, on: object)
		let plain = methodOutcome(&runtime, "m", on: object)
		#expect(qualified.returned == .int(1))
		#expect(plain.returned == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func theRoleNamedBareStandsForItsOnlyParameterization(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try bareRole(&runtime, "R", parameters: 1)
		let ofInt = try runtime.parameterizeRole(role, [typeValue(&runtime, .int)])
		let type = try runtime.declareClass(name: "C")
		_ = try bringMethod(&runtime, ofInt, into: type, tag: 1)
		runtime.composeClass(type)
		let object = try madeInstance(&runtime, type)
		let bare = qualifiedResult(&runtime, role, on: object)
		let exact = qualifiedResult(&runtime, ofInt, on: object)
		#expect(bare.returned == .int(1))
		#expect(exact.returned == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func twoParameterizationsMakeTheBareNameAmbiguous(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try bareRole(&runtime, "R", parameters: 1)
		let ofInt = try runtime.parameterizeRole(role, [typeValue(&runtime, .int)])
		let ofStr = try runtime.parameterizeRole(role, [typeValue(&runtime, .str)])
		let type = try runtime.declareClass(name: "C")
		_ = try bringMethod(&runtime, ofInt, into: type, tag: 1)
		_ = try bringMethod(&runtime, ofStr, into: type, tag: 2)
		runtime.composeClass(type)
		let object = try madeInstance(&runtime, type)
		let bare = qualifiedResult(&runtime, role, on: object)
		let first = qualifiedResult(&runtime, ofInt, on: object)
		let second = qualifiedResult(&runtime, ofStr, on: object)
		#expect(bare.failure?.typeName == "X::AdHoc")
		#expect(bare.failure?.message == "Ambiguous concretization lookup for R")
		#expect(first.returned == .int(1))
		#expect(second.returned == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func aRoleThatARoleDoesIsFound(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let inner = try bareRole(&runtime, "Inner")
		let outer = try bareRole(&runtime, "Outer")
		let type = try runtime.declareClass(name: "C")
		_ = try runtime.beginComposition(of: outer, into: type)
		_ = try runtime.beginComposition(of: inner, into: type, isDirect: false)
		let method = try tagMethod(&runtime, type, 1)
		try asRole(&runtime, inner, in: type) { runtime in
			try runtime.addCodeMethod("m", to: type, method)
		}
		try runtime.addCodeMethod("m", to: type, try tagMethod(&runtime, type, 2))
		runtime.composeClass(type)
		let object = try madeInstance(&runtime, type)
		let found = qualifiedResult(&runtime, inner, on: object)
		#expect(found.returned == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func theParentsAreSearchedInTheirOrder(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try bareRole(&runtime, "R")
		let first = try runtime.declareClass(name: "P1")
		_ = try bringMethod(&runtime, role, into: first, tag: 1)
		runtime.composeClass(first)
		let second = try runtime.declareClass(name: "P2")
		_ = try bringMethod(&runtime, role, into: second, tag: 2)
		runtime.composeClass(second)
		let child = try composedClass(&runtime, "C", [first, second])
		let object = try madeInstance(&runtime, child)
		let found = qualifiedResult(&runtime, role, on: object)
		#expect(found.returned == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func theSearchStartsAtTheClassTheCallIsWrittenIn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try bareRole(&runtime, "R")
		let parent = try runtime.declareClass(name: "P")
		_ = try bringMethod(&runtime, role, into: parent, tag: 1)
		runtime.composeClass(parent)
		let child = try runtime.declareClass(name: "C", parents: [parent])
		_ = try bringMethod(&runtime, role, into: child, tag: 2)
		runtime.composeClass(child)
		let unrelated = try composedClass(&runtime, "Q")
		let object = try madeInstance(&runtime, child)
		let anywhere = qualifiedResult(&runtime, role, on: object)
		let inParent = qualifiedResult(&runtime, role, on: object, from: parent)
		let inChild = qualifiedResult(&runtime, role, on: object, from: child)
		let elsewhere = qualifiedResult(&runtime, role, on: object, from: unrelated)
		#expect(anywhere.returned == .int(2))
		#expect(inParent.returned == .int(1))
		#expect(inChild.returned == .int(2))
		#expect(elsewhere.returned == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func theCandidatesOfARoleAreChosenAmongAlone(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try bareRole(&runtime, "R")
		let type = try runtime.declareClass(name: "C")
		_ = try runtime.beginComposition(of: role, into: type)
		let ofInt = try tagCandidate(&runtime, type, .int, 1)
		let ofStr = try tagCandidate(&runtime, type, .str, 2)
		try asRole(&runtime, role, in: type) { runtime in
			try runtime.addMultiMethod("m", to: type, ofInt)
			try runtime.addMultiMethod("m", to: type, ofStr)
		}
		try runtime.addMultiMethod("m", to: type, try tagCandidate(&runtime, type, .num, 3))
		runtime.composeClass(type)
		let object = try madeInstance(&runtime, type)
		let text = rootedString(&runtime, "text")
		let found = keepValue(&runtime, try runtime.qualifiedMethod(named: "m", of: role, on: object))
		let byInt = runCode(&runtime, found, [object, .int(5)])
		let byStr = runCode(&runtime, found, [object, text])
		let byNum = runCode(&runtime, found, [object, .num(1.5)])
		#expect(byInt.returned == .int(1))
		#expect(byStr.returned == .int(2))
		#expect(byNum.failure != nil)
	}
}
