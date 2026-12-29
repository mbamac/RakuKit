// Tests of roles, mixins, subsets and what the metaobject tells about a type:
// declaring a role and its parameterizations, the types that pass for a
// role, composing a role into a class and the failures of that, the
// attributes a role brings, the class that stands in for a role, the class a
// mixin makes and the object it gives a new type to, the lists `.^parents`,
// `.^roles`, `.^attributes`, `.^methods` and `.^can` are made of, and the
// subset types.
//
// Expected values are written out by hand from the rules of the language
// (`R[Int]` is the same type every time, a role has no methods of its own,
// the roles of a class are listed from the one composed last), not computed
// by the code under test. Every test runs with the plain heap and with the
// stress heap; what an allocating call returns is rooted before the next
// call.

import RakuKitCore
import Testing

// MARK: Helpers

// What a step that may fail ends in: the value, or the failure.
private func attempt<T>(_ runtime: inout Runtime, _ body: (inout Runtime) throws(Raise) -> T) -> (value: T?, fault: InternalFault?) {
	do throws(Raise) {
		let value = try body(&runtime)
		return (value, nil)
	} catch {
		return (nil, runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded"))
	}
}

private func declare(_ runtime: inout Runtime, _ name: String, _ parents: [TypeID] = []) throws -> TypeID {
	try runtime.declareClass(name: name, parents: parents)
}

private func typeObjectValue(_ runtime: inout Runtime, _ type: TypeID) -> Value {
	.object(runtime.types.typeObject(of: type))
}

// The body of a role: code that takes the class and then the parameters of
// the role, and returns its tag.
private func makeRoleBody(_ runtime: inout Runtime, parameters: [TypeID] = [], tag: Int64) throws -> Value {
	let names = ["$class", "$a", "$b", "$c"]
	var builder = CodeBuilder(name: "role body \(tag)", parameterCount: parameters.count + 1)
	builder.declareParameter(0, name: names[0], type: .any)
	for (index, type) in parameters.enumerated() {
		builder.declareParameter(index + 1, name: names[index + 1], type: type)
	}
	let result = builder.newRegister()
	builder.emitLoadInt(result, tag)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A role with one body that takes the parameters given.
private func declareRole(_ runtime: inout Runtime, _ name: String, parameters: [TypeID] = [], tag: Int64 = 1) throws -> TypeID {
	let role = runtime.declareRole(name: name)
	let body = try makeRoleBody(&runtime, parameters: parameters, tag: tag)
	try runtime.addRoleCandidate(body, to: role)
	return role
}

// A method of a class that returns its tag.
private func makeMethod(_ runtime: inout Runtime, owner: TypeID, tag: Int64) throws -> Value {
	var builder = CodeBuilder(name: "method \(tag)", parameterCount: 1)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.ignoresUnexpectedNamed = true
	builder.declareParameter(0, name: "self", type: owner)
	let result = builder.newRegister()
	builder.emitLoadInt(result, tag)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A condition of a subset: takes the value and returns a number.
private func makeCondition(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "condition", parameterCount: 1)
	builder.declareParameter(0, name: "$_", type: .any)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 1)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A condition of a subset that gives the same number for every value, so that
// a test can make it refuse (0) or accept (1) without comparing anything.
private func makeConstantCondition(_ runtime: inout Runtime, answer: Int64) throws -> Value {
	var builder = CodeBuilder(name: "condition \(answer)", parameterCount: 1)
	builder.declareParameter(0, name: "$_", type: .any)
	let result = builder.newRegister()
	builder.emitLoadInt(result, answer)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A class made by a mixin, its roles composed, with the attributes they
// bring, ready for objects to take its type.
private func makeMixin(
	_ runtime: inout Runtime,
	base: TypeID,
	roles: [TypeID],
	attributes: [AttributeDeclaration] = []
) throws -> TypeID {
	let type = try runtime.mixinType(base: base, roles: roles)
	for role in roles {
		_ = try runtime.beginComposition(of: role, into: type)
		for attribute in attributes {
			_ = try runtime.declareRoleAttribute(attribute, from: role, in: type)
		}
	}
	runtime.composeClass(type)
	return type
}

private func names(_ runtime: borrowing Runtime, _ types: [TypeID]) -> [String] {
	types.map { runtime.types.name(of: $0) }
}

@Suite("Roles")
struct RoleTests {
	// MARK: Declaring a role

	@Test(arguments: HeapMode.allCases)
	func aRoleIsATypeWithoutMethodsAboveAnyAndMu(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = runtime.declareRole(name: "R")
		let mro = runtime.types.mro(of: role)
		let isRole = runtime.types.isRole(role)
		let group = runtime.types.roleGroup(of: role)
		let found = runtime.findType(named: "R")
		#expect(mro == [role, .any, .mu])
		#expect(isRole)
		#expect(group == role)
		#expect(found == role)
	}

	@Test(arguments: HeapMode.allCases)
	func aClassAndABuiltInTypeAreNoRoles(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		let classIsRole = runtime.types.isRole(point)
		let intIsRole = runtime.types.isRole(.int)
		let classGroup = runtime.types.roleGroup(of: point)
		#expect(!classIsRole)
		#expect(!intIsRole)
		#expect(classGroup == .null)
	}

	@Test(arguments: HeapMode.allCases)
	func theBodiesOfARoleAreKeptInADispatcherOfItsOwn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R", tag: 1)
		let second = try makeRoleBody(&runtime, parameters: [.int], tag: 2)
		try runtime.addRoleCandidate(second, to: role)
		let dispatcher = runtime.roleDispatcher(of: role)
		let again = runtime.roleDispatcher(of: role)
		let count = runtime.candidates(of: dispatcher).count
		let isDispatcher = runtime.heap.isDispatcher(dispatcher)
		let ofClass = runtime.roleDispatcher(of: .int)
		#expect(isDispatcher)
		#expect(dispatcher == again)
		#expect(count == 2)
		#expect(ofClass == .absent)
	}

	@Test func aBodyCanOnlyBeAddedToARole() throws {
		var runtime = try makeVMRuntime(.plain)
		let body = try makeRoleBody(&runtime, tag: 1)
		let result = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Int in
			try runtime.addRoleCandidate(body, to: .int)
			return 0
		}
		#expect(result.fault?.code == .invalidOperand)
	}

	// MARK: Parameterizing

	@Test(arguments: HeapMode.allCases)
	func theSameArgumentsGiveTheSameType(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let first = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int)])
		let second = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int)])
		let other = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .str)])
		#expect(first == second)
		#expect(first != other)
		#expect(first != role)
	}

	@Test(arguments: HeapMode.allCases)
	func aParameterizationIsNamedByTheTypesOfItsArguments(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let text = rootedString(&runtime, "text")
		let ofType = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int)])
		let ofTwo = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int), typeObjectValue(&runtime, .str)])
		let ofValue = try runtime.parameterizeRole(role, [.int(42)])
		let ofText = try runtime.parameterizeRole(role, [text])
		let bare = try runtime.parameterizeRole(role, [])
		let spelled = names(runtime, [ofType, ofTwo, ofValue, ofText, bare])
		// Without arguments it is the role itself.
		#expect(spelled == ["R[Int]", "R[Int,Str]", "R[Int]", "R[Str]", "R"])
	}

	@Test(arguments: HeapMode.allCases)
	func argumentsThatAreValuesAreToldApartByTheirValue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let one = try runtime.parameterizeRole(role, [.int(1)])
		let oneAgain = try runtime.parameterizeRole(role, [.int(1)])
		let two = try runtime.parameterizeRole(role, [.int(2)])
		let yes = try runtime.parameterizeRole(role, [.bool(true)])
		let no = try runtime.parameterizeRole(role, [.bool(false)])
		let first = rootedString(&runtime, "text")
		let copy = rootedString(&runtime, "text")
		let other = rootedString(&runtime, "other")
		let ofFirst = try runtime.parameterizeRole(role, [first])
		let ofCopy = try runtime.parameterizeRole(role, [copy])
		let ofOther = try runtime.parameterizeRole(role, [other])
		let intType = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int)])
		#expect(one == oneAgain)
		#expect(one != two)
		#expect(yes != no)
		#expect(ofFirst == ofCopy)
		#expect(ofFirst != ofOther)
		// A value is not the type it has.
		#expect(one != intType)
	}

	@Test(arguments: HeapMode.allCases)
	func aParameterizationPassesForItsRoleAndNotTheOtherWayRound(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let ofInt = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int)])
		let ofStr = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .str)])
		let toRole = runtime.types.isSubtype(ofInt, of: role)
		let fromRole = runtime.types.isSubtype(role, of: ofInt)
		let toOther = runtime.types.isSubtype(ofInt, of: ofStr)
		let toAny = runtime.types.isSubtype(ofInt, of: .any)
		let group = runtime.types.roleGroup(of: ofInt)
		let isRole = runtime.types.isRole(ofInt)
		#expect(toRole)
		#expect(!fromRole)
		#expect(!toOther)
		#expect(toAny)
		#expect(group == role)
		#expect(isRole)
	}

	@Test(arguments: HeapMode.allCases)
	func aParameterizationKeepsItsArguments(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let text = rootedString(&runtime, "text")
		let made = try runtime.parameterizeRole(role, [.int(5), text])
		runtime.heap.collect()
		let arguments = runtime.roleArguments(of: made)
		let ofRole = runtime.roleArguments(of: role)
		#expect(arguments.count == 2)
		#expect(arguments[0] == .int(5))
		#expect(arguments[1] == text)
		#expect(ofRole.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func onlyARoleCanBeParameterized(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		let ofClass = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> TypeID in
			try runtime.parameterizeRole(point, [])
		}
		let ofInt = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> TypeID in
			try runtime.parameterizeRole(.int, [])
		}
		#expect(ofClass.fault?.typeName == "X::NotParametric")
		#expect(ofInt.fault?.typeName == "X::NotParametric")
	}

	@Test(arguments: HeapMode.allCases)
	func aParameterizationOfAParameterizationIsRefused(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let ofInt = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int)])
		let argument = typeObjectValue(&runtime, .str)
		let again = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> TypeID in
			try runtime.parameterizeRole(ofInt, [argument])
		}
		#expect(again.fault?.typeName == "X::NotParametric")
	}

	// MARK: Types that pass for a role

	@Test(arguments: HeapMode.allCases)
	func aTypeAndItsDescendantsPassForTheRolesItDoes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = runtime.declareRole(name: "R")
		let parent = try declare(&runtime, "Parent")
		let child = try declare(&runtime, "Child", [parent])
		let stranger = try declare(&runtime, "Stranger")
		let before = runtime.types.isSubtype(child, of: role)
		runtime.types.addConformance([role], to: parent)
		let ofParent = runtime.types.isSubtype(parent, of: role)
		let ofChild = runtime.types.isSubtype(child, of: role)
		let ofStranger = runtime.types.isSubtype(stranger, of: role)
		let reverse = runtime.types.isSubtype(role, of: parent)
		let conformances = runtime.types.conformances(of: parent)
		let mro = runtime.types.mro(of: child)
		#expect(!before)
		#expect(ofParent)
		#expect(ofChild)
		#expect(!ofStranger)
		#expect(!reverse)
		#expect(conformances == [role])
		// The role is not part of the linearization.
		#expect(mro == [child, parent, .any, .mu])
	}

	@Test(arguments: HeapMode.allCases)
	func theRolesARoleDoesPassWithIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let inner = runtime.declareRole(name: "Inner")
		let outer = runtime.declareRole(name: "Outer")
		let point = try declare(&runtime, "Point")
		runtime.types.addConformance([inner], to: outer)
		runtime.types.addConformance([outer], to: point)
		let toOuter = runtime.types.isSubtype(point, of: outer)
		let toInner = runtime.types.isSubtype(point, of: inner)
		let outerToInner = runtime.types.isSubtype(outer, of: inner)
		let innerToOuter = runtime.types.isSubtype(inner, of: outer)
		#expect(toOuter)
		#expect(toInner)
		#expect(outerToInner)
		#expect(!innerToOuter)
	}

	@Test(arguments: HeapMode.allCases)
	func conformingTwiceListsTheRoleOnce(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = runtime.declareRole(name: "R")
		let point = try declare(&runtime, "Point")
		runtime.types.addConformance([role], to: point)
		runtime.types.addConformance([role], to: point)
		let conformances = runtime.types.conformances(of: point)
		#expect(conformances == [role])
	}

	// MARK: Composing

	@Test(arguments: HeapMode.allCases)
	func composingARoleReturnsTheDispatcherOfItsBodies(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R", tag: 7)
		let point = try declare(&runtime, "Point")
		let dispatcher = try runtime.beginComposition(of: role, into: point)
		let isDispatcher = runtime.heap.isDispatcher(dispatcher)
		let outcome = runCode(&runtime, dispatcher, [typeObjectValue(&runtime, point)])
		let roles = runtime.types.roles(of: point)
		let passes = runtime.types.isSubtype(point, of: role)
		#expect(isDispatcher)
		#expect(outcome == .value(.int(7)))
		#expect(roles == [role])
		#expect(passes)
	}

	@Test(arguments: HeapMode.allCases)
	func theSameRoleComposedAgainIsLeftOut(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		let first = try runtime.beginComposition(of: role, into: point)
		let second = try runtime.beginComposition(of: role, into: point)
		let roles = runtime.types.roles(of: point)
		#expect(first != .absent)
		#expect(second == .absent)
		#expect(roles == [role])
	}

	@Test(arguments: HeapMode.allCases)
	func rolesAreListedInTheOrderTheyWereComposed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try declareRole(&runtime, "R1")
		let second = try declareRole(&runtime, "R2")
		let point = try declare(&runtime, "Point")
		_ = try runtime.beginComposition(of: second, into: point)
		_ = try runtime.beginComposition(of: first, into: point)
		let roles = runtime.types.roles(of: point)
		#expect(roles == [second, first])
	}

	@Test(arguments: HeapMode.allCases)
	func aRoleComposedByAnotherRoleIsNotListedAmongTheDirectOnes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let inner = try declareRole(&runtime, "Inner")
		let outer = try declareRole(&runtime, "Outer")
		let point = try declare(&runtime, "Point")
		_ = try runtime.beginComposition(of: outer, into: point)
		let dispatcher = try runtime.beginComposition(of: inner, into: point, isDirect: false)
		let roles = runtime.types.roles(of: point)
		let passes = runtime.types.isSubtype(point, of: inner)
		#expect(dispatcher != .absent)
		#expect(roles == [outer])
		#expect(passes)
	}

	@Test(arguments: HeapMode.allCases)
	func somethingThatIsNoRoleCannotBeComposed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let other = try declare(&runtime, "Other")
		let point = try declare(&runtime, "Point")
		let ofClass = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Value in
			try runtime.beginComposition(of: other, into: point)
		}
		let ofInt = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Value in
			try runtime.beginComposition(of: .int, into: point)
		}
		let roles = runtime.types.roles(of: point)
		#expect(ofClass.fault?.typeName == "X::Composition::NotComposable")
		#expect(ofClass.fault?.message == "Other is not composable, so Point cannot compose it")
		#expect(ofInt.fault?.typeName == "X::Composition::NotComposable")
		#expect(roles.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func aRoleCannotBeComposedIntoARole(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let other = try declareRole(&runtime, "Other")
		let result = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Value in
			try runtime.beginComposition(of: role, into: other)
		}
		#expect(result.fault?.code == .invalidOperand)
	}

	@Test(arguments: HeapMode.allCases)
	func aRoleWithoutABodyHasNoCandidate(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = runtime.declareRole(name: "R")
		let point = try declare(&runtime, "Point")
		let result = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Value in
			try runtime.beginComposition(of: role, into: point)
		}
		let roles = runtime.types.roles(of: point)
		#expect(result.fault?.typeName == "X::Role::Parametric::NoSuchCandidate")
		#expect(roles.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func theBodyIsChosenByTheArgumentsOfTheRole(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = runtime.declareRole(name: "R")
		for (parameters, tag) in [([TypeID](), Int64(1)), ([TypeID.int], Int64(2)), ([TypeID.str], Int64(3)), ([TypeID.int, TypeID.int], Int64(4))] {
			try runtime.addRoleCandidate(try makeRoleBody(&runtime, parameters: parameters, tag: tag), to: role)
		}
		let text = rootedString(&runtime, "text")
		let bare = try runtime.parameterizeRole(role, [])
		let ofInt = try runtime.parameterizeRole(role, [.int(5)])
		let ofText = try runtime.parameterizeRole(role, [text])
		let ofTwo = try runtime.parameterizeRole(role, [.int(5), .int(6)])
		var results: [RunOutcome] = []
		for (index, type) in [role, bare, ofInt, ofText, ofTwo].enumerated() {
			let point = try declare(&runtime, "Point\(index)")
			let dispatcher = try runtime.beginComposition(of: type, into: point)
			var arguments = [typeObjectValue(&runtime, point)]
			arguments.append(contentsOf: runtime.roleArguments(of: type))
			results.append(runCode(&runtime, dispatcher, arguments))
		}
		#expect(results == [.value(.int(1)), .value(.int(1)), .value(.int(2)), .value(.int(3)), .value(.int(4))])
	}

	@Test(arguments: HeapMode.allCases)
	func noBodyForTheArgumentsIsNoSuchCandidate(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R", parameters: [.int])
		let ofNumber = try runtime.parameterizeRole(role, [.num(1.5)])
		let point = try declare(&runtime, "Point")
		let result = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Value in
			try runtime.beginComposition(of: ofNumber, into: point)
		}
		let roles = runtime.types.roles(of: point)
		#expect(result.fault?.typeName == "X::Role::Parametric::NoSuchCandidate")
		// The first line is the one of the language; the lines after it list
		// the candidates that were tried. Their wording differs in how the
		// call and the class parameter are shown.
		let lines = result.fault?.message.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) ?? []
		#expect(lines.first == "No appropriate parametric role variant available for 'R':")
		#expect(lines.count >= 3)
		#expect(lines.dropFirst().first?.contains("Cannot resolve caller") == true)
		#expect(lines.dropFirst().first?.hasSuffix("none of these signatures matches:") == true)
		#expect(lines.last?.contains("Int") == true)
		#expect(roles.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func aParameterizationIsComposedThroughTheBodiesOfItsGroup(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R", parameters: [.any], tag: 9)
		let ofInt = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int)])
		let point = try declare(&runtime, "Point")
		let dispatcher = try runtime.beginComposition(of: ofInt, into: point)
		let group = runtime.roleDispatcher(of: role)
		let viaParameterization = runtime.roleDispatcher(of: ofInt)
		let passesForRole = runtime.types.isSubtype(point, of: role)
		let passesForParameterization = runtime.types.isSubtype(point, of: ofInt)
		#expect(dispatcher == group)
		#expect(viaParameterization == group)
		#expect(passesForRole)
		#expect(passesForParameterization)
	}

	@Test(arguments: HeapMode.allCases)
	func aClassThatDoesRIntDoesNotDoRStr(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R", parameters: [.any])
		let ofInt = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int)])
		let ofStr = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .str)])
		let point = try declare(&runtime, "Point")
		_ = try runtime.beginComposition(of: ofInt, into: point)
		let passesForInt = runtime.types.isSubtype(point, of: ofInt)
		let passesForStr = runtime.types.isSubtype(point, of: ofStr)
		let passesForGroup = runtime.types.isSubtype(point, of: role)
		#expect(passesForInt)
		#expect(!passesForStr)
		#expect(passesForGroup)
	}

	// MARK: Attributes of a role

	@Test(arguments: HeapMode.allCases)
	func aRoleAttributeIsDeclaredInTheClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		_ = try runtime.beginComposition(of: role, into: point)
		let key = try runtime.declareRoleAttribute(AttributeDeclaration(name: "x", isPublic: true), from: role, in: point)
		let declared = runtime.types.attributes(of: point)
		#expect(key == Runtime.attributeKey(declaredBy: point, index: 0))
		#expect(declared.map { $0.name } == ["x"])
	}

	@Test(arguments: HeapMode.allCases)
	func theSameRoleDeclaringTheAttributeAgainKeepsItsKey(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		let first = try runtime.declareRoleAttribute(AttributeDeclaration(name: "x"), from: role, in: point)
		let second = try runtime.declareRoleAttribute(AttributeDeclaration(name: "x"), from: role, in: point)
		let count = runtime.types.attributes(of: point).count
		#expect(first == second)
		#expect(count == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func aRoleAttributeFollowsTheOnesTheClassHas(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		_ = runtime.declareAttribute(AttributeDeclaration(name: "own"), in: point)
		let key = try runtime.declareRoleAttribute(AttributeDeclaration(name: "x"), from: role, in: point)
		let declared = runtime.types.attributes(of: point)
		#expect(key == Runtime.attributeKey(declaredBy: point, index: 1))
		#expect(declared.map { $0.name } == ["own", "x"])
	}

	@Test(arguments: HeapMode.allCases)
	func anAttributeOfTheClassBlocksTheOneOfARole(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		_ = runtime.declareAttribute(AttributeDeclaration(name: "x"), in: point)
		let result = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Int64 in
			try runtime.declareRoleAttribute(AttributeDeclaration(name: "x"), from: role, in: point)
		}
		#expect(result.fault?.typeName == "X::Role::Attribute::Exists")
		#expect(result.fault?.message == "Attribute '$!x' already exists in the class 'Point', but a role also wishes to compose it")
	}

	@Test(arguments: HeapMode.allCases)
	func theSameAttributeFromTwoRolesIsAConflict(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try declareRole(&runtime, "R1")
		let second = try declareRole(&runtime, "R2")
		let point = try declare(&runtime, "Point")
		_ = try runtime.declareRoleAttribute(AttributeDeclaration(name: "x"), from: first, in: point)
		let result = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Int64 in
			try runtime.declareRoleAttribute(AttributeDeclaration(name: "x"), from: second, in: point)
		}
		let count = runtime.types.attributes(of: point).count
		#expect(result.fault?.typeName == "X::Role::Attribute::Conflicts")
		#expect(result.fault?.message.contains("'R2'") == true)
		#expect(result.fault?.message.contains("'R1'") == true)
		#expect(count == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func attributesOfTheSameNameButOtherSigilsDoNotConflict(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try declareRole(&runtime, "R1")
		let second = try declareRole(&runtime, "R2")
		let point = try declare(&runtime, "Point")
		let scalar = try runtime.declareRoleAttribute(AttributeDeclaration(name: "x"), from: first, in: point)
		let list = try runtime.declareRoleAttribute(AttributeDeclaration(name: "x", sigil: .array), from: second, in: point)
		#expect(scalar != list)
	}

	@Test(arguments: HeapMode.allCases)
	func aRoleAttributeCanOnlyBeDeclaredInAClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let result = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Int64 in
			try runtime.declareRoleAttribute(AttributeDeclaration(name: "x"), from: role, in: .int)
		}
		#expect(result.fault?.code == .invalidOperand)
	}

	// MARK: Punning

	@Test(arguments: HeapMode.allCases)
	func aRoleHasOneClassThatStandsInForIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let pun = try runtime.punType(of: role)
		let again = try runtime.punType(of: role)
		let other = try declareRole(&runtime, "Other")
		let otherPun = try runtime.punType(of: other)
		let isPun = runtime.types.isPun(pun)
		let isClass = runtime.types.isClass(pun)
		let mro = runtime.types.mro(of: pun)
		let punName = runtime.types.name(of: pun)
		#expect(pun == again)
		#expect(pun != otherPun)
		#expect(pun != role)
		#expect(punName == "R")
		#expect(isPun)
		#expect(isClass)
		#expect(mro == [pun, .any, .mu])
	}

	@Test(arguments: HeapMode.allCases)
	func theClassOfARoleIsNotTheRoleAndNoOtherTypeIsAPun(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		let pun = try runtime.punType(of: role)
		let roleIsPun = runtime.types.isPun(role)
		let classIsPun = runtime.types.isPun(point)
		let intIsPun = runtime.types.isPun(.int)
		let found = runtime.findType(named: "R")
		#expect(!roleIsPun)
		#expect(!classIsPun)
		#expect(!intIsPun)
		// The name still finds the role.
		#expect(found == role)
		#expect(found != pun)
	}

	@Test(arguments: HeapMode.allCases)
	func theRoleOfAPunCanBeComposedIntoIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let pun = try runtime.punType(of: role)
		_ = try runtime.beginComposition(of: role, into: pun)
		let passes = runtime.types.isSubtype(pun, of: role)
		let roles = runtime.types.roles(of: pun)
		#expect(passes)
		#expect(roles == [role])
	}

	@Test(arguments: HeapMode.allCases)
	func onlyARoleHasAClassThatStandsInForIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		let ofClass = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> TypeID in
			try runtime.punType(of: point)
		}
		let ofInt = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> TypeID in
			try runtime.punType(of: .int)
		}
		#expect(ofClass.fault?.code == .invalidOperand)
		#expect(ofInt.fault?.code == .invalidOperand)
	}

	// MARK: Mixin types

	@Test(arguments: HeapMode.allCases)
	func aMixinIsAClassOfItsOwnThatInheritsFromTheBase(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		let mixin = try runtime.mixinType(base: point, roles: [role])
		let mro = runtime.types.mro(of: mixin)
		let isClass = runtime.types.isClass(mixin)
		let toBase = runtime.types.isSubtype(mixin, of: point)
		let found = runtime.findType(named: "Point+{R}")
		let mixinName = runtime.types.name(of: mixin)
		#expect(mixinName == "Point+{R}")
		#expect(mro == [mixin, point, .any, .mu])
		#expect(isClass)
		#expect(toBase)
		#expect(found == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func theSameTypeAndRolesGiveTheSameMixin(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try declareRole(&runtime, "R1")
		let second = try declareRole(&runtime, "R2")
		let point = try declare(&runtime, "Point")
		let other = try declare(&runtime, "Other")
		let one = try runtime.mixinType(base: point, roles: [first])
		let oneAgain = try runtime.mixinType(base: point, roles: [first])
		let ofOtherRole = try runtime.mixinType(base: point, roles: [second])
		let ofOtherBase = try runtime.mixinType(base: other, roles: [first])
		#expect(one == oneAgain)
		#expect(one != ofOtherRole)
		#expect(one != ofOtherBase)
	}

	@Test(arguments: HeapMode.allCases)
	func severalRolesAtOnceAreNamedInOneBracket(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try declareRole(&runtime, "R1")
		let second = try declareRole(&runtime, "R2")
		let point = try declare(&runtime, "Point")
		let both = try runtime.mixinType(base: point, roles: [first, second])
		let bothAgain = try runtime.mixinType(base: point, roles: [first, second])
		let bothName = runtime.types.name(of: both)
		#expect(bothName == "Point+{R1,R2}")
		#expect(both == bothAgain)
	}

	@Test(arguments: HeapMode.allCases)
	func rolesOneAfterTheOtherGiveABracketForEach(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try declareRole(&runtime, "R1")
		let second = try declareRole(&runtime, "R2")
		let point = try declare(&runtime, "Point")
		let one = try runtime.mixinType(base: point, roles: [first])
		let two = try runtime.mixinType(base: one, roles: [second])
		let mro = runtime.types.mro(of: two)
		let toFirst = runtime.types.isSubtype(two, of: one)
		let twoName = runtime.types.name(of: two)
		#expect(twoName == "Point+{R1}+{R2}")
		#expect(mro == [two, one, point, .any, .mu])
		#expect(toFirst)
	}

	@Test(arguments: HeapMode.allCases)
	func theSameRoleMixedTwiceMakesAnotherClassEachTime(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		let one = try runtime.mixinType(base: point, roles: [role])
		let two = try runtime.mixinType(base: one, roles: [role])
		let twoName = runtime.types.name(of: two)
		#expect(one != two)
		#expect(twoName == "Point+{R}+{R}")
	}

	@Test(arguments: HeapMode.allCases)
	func onlyARoleCanBeMixedIn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let other = try declare(&runtime, "Other")
		let point = try declare(&runtime, "Point")
		let result = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> TypeID in
			try runtime.mixinType(base: point, roles: [other])
		}
		#expect(result.fault?.typeName == "X::Mixin::NotComposable")
		#expect(result.fault?.message == "Cannot mix in non-composable type Other into object of type Point")
	}

	@Test func aMixinNeedsARole() throws {
		var runtime = try makeVMRuntime(.plain)
		let point = try declare(&runtime, "Point")
		let result = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> TypeID in
			try runtime.mixinType(base: point, roles: [])
		}
		#expect(result.fault?.code == .invalidOperand)
	}

	// MARK: Giving an object the type of a mixin

	@Test(arguments: HeapMode.allCases)
	func doesChangesTheTypeOfTheObjectItself(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		runtime.composeClass(point)
		let object = keepValue(&runtime, try runtime.instantiate(point))
		let alias = object
		let mixin = try makeMixin(&runtime, base: point, roles: [role])
		let result = try runtime.applyMixin(object, type: mixin, inPlace: true)
		let name = runtime.typeName(of: alias)
		let stillPoint = runtime.types.isSubtype(mixin, of: point)
		let isRole = runtime.types.isSubtype(mixin, of: role)
		let typeOfAlias = runtime.heap.typeID(of: alias)
		#expect(result == object)
		#expect(typeOfAlias == mixin)
		#expect(name == "Point+{R}")
		#expect(stillPoint)
		#expect(isRole)
	}

	@Test(arguments: HeapMode.allCases)
	func butMakesACopyAndLeavesTheOriginal(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		runtime.composeClass(point)
		let object = keepValue(&runtime, try runtime.instantiate(point))
		let mixin = try makeMixin(&runtime, base: point, roles: [role])
		let copy = keepValue(&runtime, try runtime.applyMixin(object, type: mixin, inPlace: false))
		let originalName = runtime.typeName(of: object)
		let copyName = runtime.typeName(of: copy)
		#expect(copy != object)
		#expect(originalName == "Point")
		#expect(copyName == "Point+{R}")
	}

	@Test(arguments: HeapMode.allCases)
	func anObjectKeepsItsAttributesWhenARoleBringsMore(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		_ = runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: point)
		runtime.composeClass(point)
		let object = keepValue(&runtime, try runtime.instantiate(point, [(name: "x", value: .int(7))]))
		let mixin = try makeMixin(&runtime, base: point, roles: [role], attributes: [AttributeDeclaration(name: "extra", isPublic: true)])
		let slots = runtime.types.slotCount(of: mixin)
		let result = try runtime.applyMixin(object, type: mixin, inPlace: true)
		let kept = try runtime.attributeValue(of: object, declaredBy: point, index: 0)
		let name = runtime.typeName(of: object)
		#expect(slots == 2)
		#expect(result == object)
		#expect(kept == .int(7))
		#expect(name == "Point+{R}")
	}

	@Test(arguments: HeapMode.allCases)
	func aCopyKeepsTheAttributesToo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		_ = runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: point)
		runtime.composeClass(point)
		let object = keepValue(&runtime, try runtime.instantiate(point, [(name: "x", value: .int(7))]))
		let mixin = try makeMixin(&runtime, base: point, roles: [role], attributes: [AttributeDeclaration(name: "extra", isPublic: true)])
		let copy = keepValue(&runtime, try runtime.applyMixin(object, type: mixin, inPlace: false))
		let ofCopy = try runtime.attributeValue(of: copy, declaredBy: point, index: 0)
		let ofOriginal = try runtime.attributeValue(of: object, declaredBy: point, index: 0)
		let name = runtime.typeName(of: object)
		#expect(ofCopy == .int(7))
		#expect(ofOriginal == .int(7))
		#expect(name == "Point")
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodOfTheRoleIsFoundOnTheMixedObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		let base = try makeMethod(&runtime, owner: point, tag: 1)
		try runtime.addCodeMethod("m", to: point, base)
		runtime.composeClass(point)
		let object = keepValue(&runtime, try runtime.instantiate(point))
		let mixin = try runtime.mixinType(base: point, roles: [role])
		_ = try runtime.beginComposition(of: role, into: mixin)
		// What the body of the role does: the method goes to the class.
		let replacement = try makeMethod(&runtime, owner: mixin, tag: 2)
		try runtime.addCodeMethod("m", to: mixin, replacement)
		runtime.composeClass(mixin)
		let symbol = runtime.symbols.intern("m")
		let before = try runtime.callMethod(symbol, on: object)
		_ = try runtime.applyMixin(object, type: mixin, inPlace: true)
		let after = try runtime.callMethod(symbol, on: object)
		let other = keepValue(&runtime, try runtime.instantiate(point))
		let ofOther = try runtime.callMethod(symbol, on: other)
		#expect(before == .int(1))
		#expect(after == .int(2))
		#expect(ofOther == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func aTypeObjectIsMixedIntoByButAndRefusedByDoes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		runtime.composeClass(point)
		let mixin = try makeMixin(&runtime, base: point, roles: [role])
		let target = typeObjectValue(&runtime, point)
		let copy = try runtime.applyMixin(target, type: mixin, inPlace: false)
		let refused = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Value in
			try runtime.applyMixin(target, type: mixin, inPlace: true)
		}
		let expected = typeObjectValue(&runtime, mixin)
		let copyName = runtime.typeName(of: copy)
		#expect(copy == expected)
		#expect(copyName == "Point+{R}")
		#expect(refused.fault?.typeName == "X::Does::TypeObject")
		#expect(refused.fault?.message == "Cannot use 'does' operator on a type object Point.")
	}

	@Test(arguments: HeapMode.allCases)
	func anIntAndAStrAreMixedIntoWithTheirContentKept(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let intMixin = try makeMixin(&runtime, base: .int, roles: [role])
		let strMixin = try makeMixin(&runtime, base: .str, roles: [role])
		let text = rootedString(&runtime, "text")
		let number = keepValue(&runtime, try runtime.applyMixin(.int(5), type: intMixin, inPlace: false))
		let string = keepValue(&runtime, try runtime.applyMixin(text, type: strMixin, inPlace: true))
		runtime.heap.collect()
		let numberName = runtime.typeName(of: number)
		let stringName = runtime.typeName(of: string)
		let numberType = runtime.heap.typeID(of: number)
		let isInteger = runtime.heap.isBigInt(number)
		let digits = runtime.heap.intDecimalString(number)
		let isString = runtime.heap.isStr(string)
		let content = runtime.heap.string(of: string)
		let passes = runtime.types.isSubtype(numberType, of: .int)
		#expect(numberName == "Int+{R}")
		#expect(stringName == "Str+{R}")
		#expect(isInteger)
		#expect(digits == "5")
		#expect(isString)
		#expect(content == "text")
		#expect(passes)
	}

	@Test(arguments: HeapMode.allCases)
	func aNumAndAListTakeARoleWithAnAttribute(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let ofNum = try makeMixin(&runtime, base: .num, roles: [role], attributes: [AttributeDeclaration(name: "y", isPublic: true)])
		let boxed = keepValue(&runtime, try runtime.applyMixin(.num(1.5), type: ofNum, inPlace: false))
		let boxedType = runtime.heap.typeID(of: boxed)
		let number = runtime.plainNum(boxed)
		let container = try runtime.attribute(of: boxed, declaredBy: ofNum, index: 0)
		try runtime.assign(.int(2), to: container)
		let y = try runtime.attributeValue(of: boxed, declaredBy: ofNum, index: 0)
		#expect(boxedType == ofNum)
		#expect(number == .num(1.5))
		#expect(y == .int(2))

		let list = keepValue(&runtime, runtime.makeList([.int(1), .int(2)]))
		let ofList = try makeMixin(&runtime, base: .list, roles: [role])
		let mixed = keepValue(&runtime, try runtime.applyMixin(list, type: ofList, inPlace: true))
		let listType = runtime.heap.typeID(of: mixed)
		let count = runtime.heap.listCount(mixed.ref)
		#expect(mixed == list)
		#expect(listType == ofList)
		#expect(count == 2)
	}

	@Test(arguments: HeapMode.allCases)
	func theMixedObjectSurvivesCollections(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		_ = runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: point)
		runtime.composeClass(point)
		let object = keepValue(&runtime, try runtime.instantiate(point, [(name: "x", value: .int(3))]))
		let mixin = try makeMixin(&runtime, base: point, roles: [role], attributes: [AttributeDeclaration(name: "y", isPublic: true)])
		_ = try runtime.applyMixin(object, type: mixin, inPlace: true)
		runtime.heap.collect()
		runtime.heap.collect()
		let kept = try runtime.attributeValue(of: object, declaredBy: point, index: 0)
		let name = runtime.typeName(of: object)
		#expect(kept == .int(3))
		#expect(name == "Point+{R}")
	}

	// MARK: Introspection

	@Test(arguments: HeapMode.allCases)
	func parentsAreTheLinearizationWithoutTheTypeAnyAndMu(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B", [a])
		let c = try declare(&runtime, "C", [b])
		let plain = runtime.introspectParents(of: c)
		let local = runtime.introspectParents(of: c, local: true)
		let everything = runtime.introspectParents(of: c, all: true)
		let ofRoot = runtime.introspectParents(of: a)
		#expect(plain == [b, a])
		#expect(local == [b])
		#expect(everything == [b, a, .any, .mu])
		#expect(ofRoot.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func theLinearizationHasNoRolesNoMatterWhoDoesThem(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let r1 = try declareRole(&runtime, "R1")
		let r2 = try declareRole(&runtime, "R2")
		let parent = try declare(&runtime, "P")
		_ = try runtime.beginComposition(of: r1, into: parent)
		let child = try declare(&runtime, "C", [parent])
		_ = try runtime.beginComposition(of: r2, into: child)
		let ofParent = runtime.types.mro(of: parent)
		let ofChild = runtime.types.mro(of: child)
		let childRoles = runtime.types.conformances(of: child)
		let toFirst = runtime.types.isSubtype(child, of: r1)
		let toSecond = runtime.types.isSubtype(child, of: r2)
		#expect(ofParent == [parent, .any, .mu])
		#expect(ofChild == [child, parent, .any, .mu])
		#expect(childRoles.contains(r1))
		#expect(childRoles.contains(r2))
		#expect(toFirst)
		#expect(toSecond)
	}

	@Test(arguments: HeapMode.allCases)
	func theLinearizationOfAMixinStartsWithTheMixin(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let parent = try declare(&runtime, "A")
		let point = try declare(&runtime, "B", [parent])
		_ = try runtime.beginComposition(of: role, into: point)
		let mixin = try runtime.mixinType(base: point, roles: [role])
		let mro = runtime.types.mro(of: mixin)
		let spelled = names(runtime, mro)
		#expect(spelled == ["B+{R}", "B", "A", "Any", "Mu"])
	}

	@Test(arguments: HeapMode.allCases)
	func localParentsAreTheDirectOnesInTheOrderOfDeclaration(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B")
		let c = try declare(&runtime, "C", [b, a])
		let local = runtime.introspectParents(of: c, local: true)
		let plain = runtime.introspectParents(of: c)
		#expect(local == [b, a])
		#expect(plain == [b, a])
	}

	@Test(arguments: HeapMode.allCases)
	func rolesAreListedFromTheOneComposedLastEachWithTheRolesItDoes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let r1 = try declareRole(&runtime, "R1")
		let r2 = try declareRole(&runtime, "R2")
		let r3 = try declareRole(&runtime, "R3")
		runtime.types.addConformance([r1], to: r2)
		let c1 = try declare(&runtime, "C1")
		_ = try runtime.beginComposition(of: r2, into: c1)
		_ = try runtime.beginComposition(of: r3, into: c1)
		let all = runtime.introspectRoles(of: c1)
		let direct = runtime.introspectRoles(of: c1, transitive: false)
		#expect(all == [r3, r2, r1])
		#expect(direct == [r3, r2])
	}

	@Test(arguments: HeapMode.allCases)
	func theRolesOfParentsFollowTheOwnOnesUnlessLocal(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let r1 = try declareRole(&runtime, "R1")
		let r2 = try declareRole(&runtime, "R2")
		let r3 = try declareRole(&runtime, "R3")
		let c1 = try declare(&runtime, "C1")
		_ = try runtime.beginComposition(of: r1, into: c1)
		_ = try runtime.beginComposition(of: r2, into: c1)
		let c2 = try declare(&runtime, "C2", [c1])
		_ = try runtime.beginComposition(of: r3, into: c2)
		let all = runtime.introspectRoles(of: c2)
		let local = runtime.introspectRoles(of: c2, local: true)
		let ofParent = runtime.introspectRoles(of: c1, local: true)
		#expect(all == [r3, r2, r1])
		#expect(local == [r3])
		#expect(ofParent == [r2, r1])
	}

	@Test(arguments: HeapMode.allCases)
	func theRolesOfARoleAreTheOnesItDoes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let foo = runtime.declareRole(name: "Foo")
		let bar = runtime.declareRole(name: "Bar")
		let baz = runtime.declareRole(name: "Baz")
		runtime.types.addConformance([foo], to: bar)
		runtime.types.addConformance([bar], to: baz)
		let ofBaz = runtime.introspectRoles(of: baz)
		let ofBar = runtime.introspectRoles(of: bar)
		let ofFoo = runtime.introspectRoles(of: foo)
		#expect(ofBaz == [bar, foo])
		#expect(ofBar == [foo])
		#expect(ofFoo.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func aParameterizationIsNotListedAmongTheRolesOfItsOwnGroup(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let ofInt = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int)])
		let listed = runtime.introspectRoles(of: ofInt)
		#expect(listed.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func attributesAreOwnedByTheClassThatDeclaresThem(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let foo = try declare(&runtime, "Foo")
		let bar = try declare(&runtime, "Bar", [foo])
		_ = runtime.declareAttribute(AttributeDeclaration(name: "foo_attr"), in: foo)
		_ = runtime.declareAttribute(AttributeDeclaration(name: "bar_attr"), in: bar)
		let all = runtime.introspectAttributes(of: bar)
		let local = runtime.introspectAttributes(of: bar, local: true)
		#expect(all.map { $0.owner } == [bar, foo])
		#expect(all.map { $0.index } == [0, 0])
		#expect(local.map { $0.owner } == [bar])
	}

	@Test(arguments: HeapMode.allCases)
	func theAttributesARoleBroughtAreAmongTheClassOnes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		_ = runtime.declareAttribute(AttributeDeclaration(name: "own"), in: point)
		_ = try runtime.declareRoleAttribute(AttributeDeclaration(name: "x"), from: role, in: point)
		let local = runtime.introspectAttributes(of: point, local: true)
		let declared = runtime.types.attributes(of: point)
		#expect(local.map { $0.owner } == [point, point])
		#expect(local.map { $0.index } == [0, 1])
		#expect(declared.map { $0.name } == ["own", "x"])
	}

	@Test(arguments: HeapMode.allCases)
	func methodNamesAreTheOnesWrittenInTheLanguageWithoutPrivateOnes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "Parent")
		let child = try declare(&runtime, "Child", [parent])
		try runtime.addCodeMethod("a", to: parent, try makeMethod(&runtime, owner: parent, tag: 1))
		try runtime.addCodeMethod("b", to: child, try makeMethod(&runtime, owner: child, tag: 2))
		try runtime.addCodeMethod("!hidden", to: child, try makeMethod(&runtime, owner: child, tag: 3))
		try runtime.addSubmethod("BUILD", to: child, try makeMethod(&runtime, owner: child, tag: 4))
		runtime.composeClass(parent)
		runtime.composeClass(child)
		let all = runtime.introspectMethodNames(of: child)
		let local = runtime.introspectMethodNames(of: child, local: true)
		let ofParent = runtime.introspectMethodNames(of: parent, local: true)
		let allNames = all.map { runtime.symbols.name(of: $0.name) }
		let localNames = local.map { runtime.symbols.name(of: $0.name) }
		let parentNames = ofParent.map { runtime.symbols.name(of: $0.name) }
		#expect(allNames == ["b", "BUILD", "a"])
		#expect(all.map { $0.owner } == [child, child, parent])
		#expect(localNames == ["b", "BUILD"])
		#expect(parentNames == ["a"])
	}

	@Test(arguments: HeapMode.allCases)
	func theMethodsOfAnyAndMuAreAskedForByAll(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try declare(&runtime, "Point")
		try runtime.addCodeMethod("m", to: point, try makeMethod(&runtime, owner: point, tag: 1))
		runtime.composeClass(point)
		let plain = runtime.introspectMethodNames(of: point)
		let everything = runtime.introspectMethodNames(of: point, all: true)
		let plainNames = plain.map { runtime.symbols.name(of: $0.name) }
		let firstName = everything.first.map { runtime.symbols.name(of: $0.name) }
		#expect(plainNames == ["m"])
		#expect(everything.count >= plain.count)
		#expect(firstName == "m")
	}

	@Test(arguments: HeapMode.allCases)
	func theMethodsOfARoleAreTheOnesItsBodyAdds(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let names = runtime.introspectMethodNames(of: role)
		#expect(names.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func canListsTheMethodsACallCouldReachInTheOrderOfTheLinearization(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B", [a])
		let c = try declare(&runtime, "C", [b])
		try runtime.addCodeMethod("m", to: a, try makeMethod(&runtime, owner: a, tag: 1))
		try runtime.addCodeMethod("m", to: c, try makeMethod(&runtime, owner: c, tag: 3))
		try runtime.addCodeMethod("only_a", to: a, try makeMethod(&runtime, owner: a, tag: 4))
		runtime.composeClass(a)
		runtime.composeClass(b)
		runtime.composeClass(c)
		let m = runtime.symbols.intern("m")
		let onlyA = runtime.symbols.intern("only_a")
		let nonesuch = runtime.symbols.intern("nonesuch")
		let ofM = runtime.methodsAnswering(m, in: c)
		let ofOnlyA = runtime.methodsAnswering(onlyA, in: c)
		let ofNothing = runtime.methodsAnswering(nonesuch, in: c)
		let ofParent = runtime.methodsAnswering(m, in: b)
		#expect(ofM.count == 2)
		#expect(ofOnlyA.count == 1)
		#expect(ofNothing.isEmpty)
		#expect(ofParent.count == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func aSubmethodOfTheClassComesFirstInCan(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let a = try declare(&runtime, "A")
		let b = try declare(&runtime, "B", [a])
		try runtime.addCodeMethod("s", to: a, try makeMethod(&runtime, owner: a, tag: 1))
		try runtime.addSubmethod("s", to: b, try makeMethod(&runtime, owner: b, tag: 2))
		runtime.composeClass(a)
		runtime.composeClass(b)
		let symbol = runtime.symbols.intern("s")
		let ofB = runtime.methodsAnswering(symbol, in: b)
		let ofA = runtime.methodsAnswering(symbol, in: a)
		#expect(ofB.count == 2)
		#expect(ofA.count == 1)
	}

	// MARK: Qualified calls

	@Test(arguments: HeapMode.allCases)
	func aQualifiedCallReachesTheMethodOfTheNamedParent(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try declare(&runtime, "P")
		let child = try declare(&runtime, "C", [parent])
		try runtime.addCodeMethod("m", to: parent, try makeMethod(&runtime, owner: parent, tag: 1))
		try runtime.addCodeMethod("m", to: child, try makeMethod(&runtime, owner: child, tag: 2))
		runtime.composeClass(parent)
		runtime.composeClass(child)
		let object = keepValue(&runtime, try runtime.instantiate(child))
		let ofParent = keepValue(&runtime, try runtime.qualifiedMethod(named: "m", of: parent, on: object))
		let ofChild = keepValue(&runtime, try runtime.qualifiedMethod(named: "m", of: child, on: object))
		let first = runCode(&runtime, ofParent, [object])
		let second = runCode(&runtime, ofChild, [object])
		#expect(first == .value(.int(1)))
		#expect(second == .value(.int(2)))
	}

	@Test(arguments: HeapMode.allCases)
	func aQualifierThatTheInvocantDoesNotPassForIsRefused(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let other = try declare(&runtime, "D")
		let point = try declare(&runtime, "C")
		let role = try declareRole(&runtime, "R")
		try runtime.addCodeMethod("m", to: other, try makeMethod(&runtime, owner: other, tag: 1))
		runtime.composeClass(other)
		runtime.composeClass(point)
		let object = keepValue(&runtime, try runtime.instantiate(point))
		let byClass = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Value in
			try runtime.qualifiedMethod(named: "m", of: other, on: object)
		}
		let byRole = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Value in
			try runtime.qualifiedMethod(named: "m", of: role, on: object)
		}
		#expect(byClass.fault?.typeName == "X::Method::InvalidQualifier")
		#expect(byClass.fault?.message == "Cannot dispatch to method m on D because it is not inherited or done by C")
		#expect(byRole.fault?.typeName == "X::Method::InvalidQualifier")
		#expect(byRole.fault?.message == "Cannot dispatch to method m on R because it is not inherited or done by C")
	}

	// MARK: Subsets

	@Test(arguments: HeapMode.allCases)
	func aSubsetStandsForItsBase(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let positive = runtime.declareSubset(name: "Pos", base: .int)
		let isSubset = runtime.types.isSubset(positive)
		let base = runtime.types.subsetBase(of: positive)
		let direct = runtime.types.directSubsetBase(of: positive)
		let found = runtime.findType(named: "Pos")
		let intIsSubset = runtime.types.isSubset(.int)
		let intBase = runtime.types.subsetBase(of: .int)
		let positiveName = runtime.types.name(of: positive)
		#expect(isSubset)
		#expect(base == .int)
		#expect(direct == .int)
		#expect(found == positive)
		#expect(!intIsSubset)
		#expect(intBase == .int)
		#expect(positiveName == "Pos")
	}

	@Test(arguments: HeapMode.allCases)
	func theBaseOfASubsetOfASubsetIsFollowedToTheNominalType(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let positive = runtime.declareSubset(name: "Pos", base: .int)
		let big = runtime.declareSubset(name: "Big", base: positive)
		let base = runtime.types.subsetBase(of: big)
		let direct = runtime.types.directSubsetBase(of: big)
		let ofClass = runtime.types.directSubsetBase(of: .int)
		#expect(base == .int)
		#expect(direct == positive)
		#expect(ofClass == .null)
	}

	@Test(arguments: HeapMode.allCases)
	func aSubsetIsNoRoleAndNoClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let positive = runtime.declareSubset(name: "Pos", base: .int)
		let isRole = runtime.types.isRole(positive)
		let isClass = runtime.types.isClass(positive)
		#expect(!isRole)
		#expect(!isClass)
	}

	@Test(arguments: HeapMode.allCases)
	func aSubsetHasNoConditionUntilItIsGivenOne(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let positive = runtime.declareSubset(name: "Pos", base: .int)
		let before = runtime.subsetRefinement(of: positive)
		let condition = try makeCondition(&runtime)
		try runtime.setSubsetRefinement(condition, of: positive)
		runtime.heap.collect()
		let after = runtime.subsetRefinement(of: positive)
		let ofInt = runtime.subsetRefinement(of: .int)
		#expect(before == .absent)
		#expect(after == condition)
		#expect(ofInt == .absent)
	}

	// MARK: Whether a value belongs to a subset

	@Test(arguments: HeapMode.allCases)
	func aValueOfTheBaseTypeBelongsToASubsetThatAcceptsIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let positive = runtime.declareSubset(name: "Pos", base: .int)
		let accepting = try makeConstantCondition(&runtime, answer: 1)
		try runtime.setSubsetRefinement(accepting, of: positive)
		let text = rootedString(&runtime, "text")
		let integer = try runtime.belongs(.int(5), to: positive)
		let string = try runtime.belongs(text, to: positive)
		let stringType = Value.object(runtime.types.typeObject(of: .str))
		let typeObject = try runtime.belongs(stringType, to: positive)
		#expect(integer)
		#expect(!string)
		#expect(!typeObject)
	}

	@Test(arguments: HeapMode.allCases)
	func aValueTheConditionRefusesDoesNotBelong(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let positive = runtime.declareSubset(name: "Pos", base: .int)
		let refusing = try makeConstantCondition(&runtime, answer: 0)
		try runtime.setSubsetRefinement(refusing, of: positive)
		let integer = try runtime.belongs(.int(5), to: positive)
		#expect(!integer)
	}

	@Test(arguments: HeapMode.allCases)
	func aSubsetWithoutAConditionTakesEveryValueOfItsBase(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let positive = runtime.declareSubset(name: "Pos", base: .int)
		let integer = try runtime.belongs(.int(-5), to: positive)
		let number = try runtime.belongs(.num(1.5), to: positive)
		#expect(integer)
		#expect(!number)
	}

	@Test(arguments: HeapMode.allCases)
	func aSubsetOfASubsetNeedsTheConditionOfEachOfThem(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let outer = runtime.declareSubset(name: "Outer", base: .int)
		let inner = runtime.declareSubset(name: "Inner", base: outer)
		let accepting = try makeConstantCondition(&runtime, answer: 1)
		let refusing = try makeConstantCondition(&runtime, answer: 0)
		// The outer condition refuses: the inner one is not even asked.
		try runtime.setSubsetRefinement(refusing, of: outer)
		try runtime.setSubsetRefinement(accepting, of: inner)
		let refusedByOuter = try runtime.belongs(.int(5), to: inner)
		// The outer accepts and the inner refuses.
		let other = runtime.declareSubset(name: "Other", base: .int)
		let another = runtime.declareSubset(name: "Another", base: other)
		try runtime.setSubsetRefinement(accepting, of: other)
		try runtime.setSubsetRefinement(refusing, of: another)
		let refusedByInner = try runtime.belongs(.int(5), to: another)
		// Both accept.
		let first = runtime.declareSubset(name: "First", base: .int)
		let second = runtime.declareSubset(name: "Second", base: first)
		try runtime.setSubsetRefinement(accepting, of: first)
		try runtime.setSubsetRefinement(accepting, of: second)
		let accepted = try runtime.belongs(.int(5), to: second)
		let rejectedBase = try runtime.belongs(.num(1.5), to: second)
		#expect(!refusedByOuter)
		#expect(!refusedByInner)
		#expect(accepted)
		#expect(!rejectedBase)
	}

	@Test(arguments: HeapMode.allCases)
	func aTypeThatIsNoSubsetIsAskedByTheTypeTable(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let text = rootedString(&runtime, "text")
		let intIsInt = try runtime.belongs(.int(5), to: .int)
		let strIsInt = try runtime.belongs(text, to: .int)
		let anythingIsMu = try runtime.belongs(text, to: .mu)
		let intIsAny = try runtime.belongs(.int(5), to: .any)
		#expect(intIsInt)
		#expect(!strIsInt)
		#expect(anythingIsMu)
		#expect(intIsAny)
	}

	@Test(arguments: HeapMode.allCases)
	func aValueInAContainerIsReadThroughIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let positive = runtime.declareSubset(name: "Pos", base: .int)
		let accepting = try makeConstantCondition(&runtime, answer: 1)
		try runtime.setSubsetRefinement(accepting, of: positive)
		let variable = try makeContainer(&runtime, holding: .int(5))
		let belongs = try runtime.belongs(variable, to: positive)
		#expect(belongs)
	}

	@Test(arguments: HeapMode.allCases)
	func aConditionIsCodeGivenToASubset(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let positive = runtime.declareSubset(name: "Pos", base: .int)
		let condition = try makeCondition(&runtime)
		let notCode = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Int in
			try runtime.setSubsetRefinement(.int(1), of: positive)
			return 0
		}
		let notSubset = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Int in
			try runtime.setSubsetRefinement(condition, of: .int)
			return 0
		}
		#expect(notCode.fault?.code == .invalidOperand)
		#expect(notSubset.fault?.code == .invalidOperand)
	}
}

// MARK: Asking a parameterized role what it is

// How the body of a role ends, when it does not return.
enum BodyEnd: CaseIterable, Sendable {
	case nestedTooDeep, ordinaryError
}

// A role whose one body takes an argument and fails in the way asked for.
private func makeFailingRole(_ runtime: inout Runtime, _ end: BodyEnd) throws -> TypeID {
	let native = runtime.registerRoutine("test:failing body") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
		switch end {
		case .nestedTooDeep:
			throw inner.fail(.stackExhausted, "nested too deep")
		case .ordinaryError:
			throw inner.raise(.adHoc, "boom")
		}
	}
	var builder = CodeBuilder(name: "failing role body", parameterCount: 2)
	builder.declareParameter(0, name: "$class", type: .any)
	builder.declareParameter(1, name: "$a", type: .any)
	let window = builder.newRegister()
	builder.emitCallNative(native, window, argumentCount: 0)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	let body = makeRootedClosure(&runtime, of: code.ref)
	let role = runtime.declareRole(name: "Failing")
	try runtime.addRoleCandidate(body, to: role)
	return role
}

@Suite("Roles: questions that run the body of a role")
struct RoleConformanceQuestionTests {
	@Test(arguments: HeapMode.allCases)
	func aRoleWithArgumentsStandsForTheRoleItWasMadeOf(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R", parameters: [.any])
		let other = try declare(&runtime, "Other")
		let ofInt = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int)])
		let toRole = try runtime.roleConforms(ofInt, to: role)
		let toOther = try runtime.roleConforms(ofInt, to: other)
		let toItself = try runtime.roleConforms(ofInt, to: ofInt)
		#expect(toRole)
		#expect(!toOther)
		#expect(!toItself)
	}

	@Test(arguments: HeapMode.allCases)
	func aRoleWithoutArgumentsAndAClassAreNotAsked(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R")
		let point = try declare(&runtime, "Point")
		let ofRole = try runtime.roleConforms(role, to: point)
		let ofClass = try runtime.roleConforms(point, to: role)
		#expect(!ofRole)
		#expect(!ofClass)
	}

	@Test(arguments: HeapMode.allCases)
	func aBodyThatFailsWithAnOrdinaryErrorMeansNo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try makeFailingRole(&runtime, .ordinaryError)
		let other = try declare(&runtime, "Other")
		let ofInt = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int)])
		let answer = try runtime.roleConforms(ofInt, to: other)
		let left = runtime.takeFault()
		#expect(!answer)
		#expect(left == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func exhaustionOfTheStackIsPassedOn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try makeFailingRole(&runtime, .nestedTooDeep)
		let other = try declare(&runtime, "Other")
		let ofInt = try runtime.parameterizeRole(role, [typeObjectValue(&runtime, .int)])
		let result = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Bool in
			try runtime.roleConforms(ofInt, to: other)
		}
		#expect(result.value == nil)
		#expect(result.fault?.code == .stackExhausted)
	}

	@Test(arguments: HeapMode.allCases)
	func argumentsNoBodyTakesArePassedOn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R", parameters: [.int])
		let other = try declare(&runtime, "Other")
		let ofNumber = try runtime.parameterizeRole(role, [.num(1.5)])
		let result = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Bool in
			try runtime.roleConforms(ofNumber, to: other)
		}
		#expect(result.fault?.typeName == "X::Role::Parametric::NoSuchCandidate")
	}
}

// MARK: Built-in roles with an argument

@Suite("Roles: the built-in role Associative")
struct AssociativeRoleTests {
	@Test(arguments: HeapMode.allCases)
	func associativeTakesTheTypeOfValues(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.findType(named: "Associative")
		let associative = try #require(found)
		let takesValue = runtime.takesValueType(associative)
		let takesElement = runtime.takesElementType(associative)
		let ofInt = try runtime.parameterizeRole(associative, [typeObjectValue(&runtime, .int)])
		let again = try runtime.parameterizeRole(associative, [typeObjectValue(&runtime, .int)])
		let ofStr = try runtime.parameterizeRole(associative, [typeObjectValue(&runtime, .str)])
		let name = runtime.types.name(of: ofInt)
		#expect(takesValue)
		#expect(!takesElement)
		#expect(ofInt == again)
		#expect(ofInt != ofStr)
		#expect(name == "Associative[Int]")
	}

	@Test(arguments: HeapMode.allCases)
	func aHashOfATypePassesForAssociativeOfThatType(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.findType(named: "Associative")
		let associative = try #require(found)
		let ofInt = try runtime.parameterizeRole(associative, [typeObjectValue(&runtime, .int)])
		let ofStr = try runtime.parameterizeRole(associative, [typeObjectValue(&runtime, .str)])
		let intHash = try runtime.parameterizedContainerType(.hash, element: .int)
		let toInt = runtime.typeConforms(intHash, to: ofInt)
		let toStr = runtime.typeConforms(intHash, to: ofStr)
		let plainHash = runtime.typeConforms(.hash, to: ofInt)
		#expect(toInt)
		#expect(!toStr)
		#expect(!plainHash)
	}

	@Test(arguments: HeapMode.allCases)
	func aClassThatDoesAssociativeOfATypePassesForIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.findType(named: "Associative")
		let associative = try #require(found)
		let ofInt = try runtime.parameterizeRole(associative, [typeObjectValue(&runtime, .int)])
		let ofStr = try runtime.parameterizeRole(associative, [typeObjectValue(&runtime, .str)])
		let store = try declare(&runtime, "Store")
		let composed = try runtime.beginComposition(of: ofInt, into: store)
		runtime.composeClass(store)
		let toInt = runtime.typeConforms(store, to: ofInt)
		let toStr = runtime.typeConforms(store, to: ofStr)
		// What does a built-in role without arguments is written down apart
		// from the tables of the types, so the runtime is asked.
		let toBare = runtime.typeConforms(store, to: associative)
		#expect(composed == .absent)
		#expect(toInt)
		#expect(!toStr)
		#expect(toBare)
	}
}

// MARK: Arguments that are numbers

@Suite("Roles: numbers as arguments")
struct NumberArgumentRoleTests {
	@Test(arguments: HeapMode.allCases)
	func aNumberInTheArgumentsMatchesTheSameNumberOfAnotherKind(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareRole(&runtime, "R", parameters: [.any])
		let ofInt = try runtime.parameterizeRole(role, [.int(5)])
		let ofNum = try runtime.parameterizeRole(role, [.num(5.0)])
		let ofSix = try runtime.parameterizeRole(role, [.int(6)])
		let same = runtime.typeConforms(ofInt, to: ofNum)
		let different = runtime.typeConforms(ofInt, to: ofSix)
		#expect(ofInt != ofNum)
		#expect(same)
		#expect(!different)
	}
}

// MARK: A call site and a method that changes

@Suite("Method lookup: a call site after the methods changed")
struct CallSiteFreshnessTests {
	// (receiver) -> receiver.greet()
	private func callSite(_ runtime: inout Runtime, _ name: Symbol) throws -> Value {
		var builder = CodeBuilder(name: "call site", parameterCount: 1)
		let constant = builder.constant(symbol: name)
		let window = builder.newRegister()
		builder.emit(.move, window, builder.parameter(0))
		builder.emitCallMethod(constant, window, argumentCount: 1)
		builder.emit(.ret, window)
		return try assembleCode(&runtime, builder)
	}

	private func instance(_ runtime: inout Runtime, _ type: TypeID) throws -> Value {
		let made = try runtime.instantiate(type, [])
		_ = runtime.heap.addPermanentRoot(made)
		return made
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodAddedAfterTheCallFailedIsFound(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = runtime.symbols.intern("greet")
		let point = try declare(&runtime, "Point")
		runtime.composeClass(point)
		let site = try callSite(&runtime, name)
		let object = try instance(&runtime, point)
		let before = runCode(&runtime, site, [object])
		let method = try makeMethod(&runtime, owner: point, tag: 1)
		runtime.types.addMethod(.codeObject(method.ref), named: name, to: point)
		let after = runCode(&runtime, site, [object])
		#expect(before.failure?.typeName == "X::Method::NotFound")
		#expect(after == .value(.int(1)))
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodAddedToAChildAfterTheParentAnsweredWins(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = runtime.symbols.intern("greet")
		let parent = try declare(&runtime, "Parent")
		let child = try declare(&runtime, "Child", [parent])
		let inherited = try makeMethod(&runtime, owner: parent, tag: 1)
		runtime.types.addMethod(.codeObject(inherited.ref), named: name, to: parent)
		runtime.composeClass(parent)
		runtime.composeClass(child)
		let site = try callSite(&runtime, name)
		let object = try instance(&runtime, child)
		let before = runCode(&runtime, site, [object])
		let own = try makeMethod(&runtime, owner: child, tag: 2)
		runtime.types.addMethod(.codeObject(own.ref), named: name, to: child)
		let after = runCode(&runtime, site, [object])
		#expect(before == .value(.int(1)))
		#expect(after == .value(.int(2)))
	}

	@Test(arguments: HeapMode.allCases)
	func aReplacedMethodIsTheOneCalled(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let name = runtime.symbols.intern("greet")
		let point = try declare(&runtime, "Point")
		let first = try makeMethod(&runtime, owner: point, tag: 1)
		runtime.types.addMethod(.codeObject(first.ref), named: name, to: point)
		runtime.composeClass(point)
		let site = try callSite(&runtime, name)
		let object = try instance(&runtime, point)
		let before = runCode(&runtime, site, [object])
		let second = try makeMethod(&runtime, owner: point, tag: 2)
		runtime.types.addMethod(.codeObject(second.ref), named: name, to: point)
		let after = runCode(&runtime, site, [object])
		#expect(before == .value(.int(1)))
		#expect(after == .value(.int(2)))
	}
}
