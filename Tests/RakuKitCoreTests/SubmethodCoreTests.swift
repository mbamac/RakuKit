// Tests of submethods with candidates in the core: a dispatcher of its own
// that starts without what a parent has under the name, the `BUILD` and
// `TWEAK` two roles bring with one signature, the type `Submethod`, and the
// dispatcher of a `multi method` that passes over a plain method on its way
// to the candidates of an ancestor.
//
// The expected values are the rules of the language written out by hand.
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

// Composes a role into a class and adds to it, as the body of the role, a
// candidate of the submethod `name`.
private func bringCandidate(
	_ runtime: inout Runtime, _ role: TypeID, into type: TypeID, _ name: String, _ candidate: Value
) throws {
	_ = try runtime.beginComposition(of: role, into: type)
	try asRole(&runtime, role, in: type) { runtime in
		_ = try runtime.addMultiSubmethod(name, to: type, candidate)
	}
}

// The kinds of the steps of the plan of a class.
private func stepKinds(_ runtime: inout Runtime, _ type: TypeID) -> [ConstructionStep.Kind] {
	runtime.constructionPlan(of: type).map { $0.kind }
}

@Suite("Submethods with candidates")
struct SubmethodCoreTests {
	// MARK: The dispatcher of a submethod

	@Test(arguments: HeapMode.allCases)
	func aMultiSubmethodTakesNoCandidateOfTheParent(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let top = try runtime.declareClass(name: "G")
		try runtime.addMultiMethod("f", to: top, try tagCandidate(&runtime, top, .int, 1))
		runtime.composeClass(top)
		let parent = try runtime.declareClass(name: "P", parents: [top])
		try runtime.addMultiSubmethod("f", to: parent, try tagCandidate(&runtime, parent, .num, 3))
		runtime.composeClass(parent)
		let child = try runtime.declareClass(name: "C", parents: [parent])
		try runtime.addMultiSubmethod("f", to: child, try tagCandidate(&runtime, child, .str, 2))
		runtime.composeClass(child)
		let object = try madeInstance(&runtime, child)
		let text = rootedString(&runtime, "a")
		let own = methodOutcome(&runtime, "f", on: object, [text])
		let ofParent = methodOutcome(&runtime, "f", on: object, [.int(1)])
		let ofParentSubmethod = methodOutcome(&runtime, "f", on: object, [.num(1.5)])
		#expect(own.returned == .int(2))
		#expect(ofParent.failure?.typeName == "X::Multi::NoMatch")
		#expect(ofParentSubmethod.failure?.typeName == "X::Multi::NoMatch")
	}

	@Test(arguments: HeapMode.allCases)
	func aDerivedClassDoesNotSeeTheMultiSubmethod(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try runtime.declareClass(name: "P")
		try runtime.addMultiMethod("f", to: parent, try tagCandidate(&runtime, parent, .int, 1))
		runtime.composeClass(parent)
		let child = try runtime.declareClass(name: "C", parents: [parent])
		try runtime.addMultiSubmethod("f", to: child, try tagCandidate(&runtime, child, .str, 2))
		try runtime.addMultiSubmethod("g", to: child, try tagCandidate(&runtime, child, .str, 3))
		runtime.composeClass(child)
		let grandchild = try composedClass(&runtime, "D", [child])
		let object = try madeInstance(&runtime, grandchild)
		let text = rootedString(&runtime, "a")
		let inherited = methodOutcome(&runtime, "f", on: object, [.int(1)])
		let notInherited = methodOutcome(&runtime, "f", on: object, [text])
		let unknown = methodOutcome(&runtime, "g", on: object, [text])
		#expect(inherited.returned == .int(1))
		#expect(notInherited.failure?.typeName == "X::Multi::NoMatch")
		#expect(unknown.failure?.typeName == "X::Method::NotFound")
	}

	@Test(arguments: HeapMode.allCases)
	func theDispatcherOfASubmethodIsOneAndHasTheTypeSubmethod(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let first = try runtime.submethodDispatcher(named: "f", in: type)
		let again = try runtime.submethodDispatcher(named: "f", in: type)
		let added = try runtime.addMultiSubmethod("f", to: type, try tagCandidate(&runtime, type, .int, 1))
		let dispatcherType = runtime.heap.typeID(of: first)
		#expect(again == first)
		#expect(added == first)
		#expect(dispatcherType == .submethod)
	}

	@Test(arguments: HeapMode.allCases)
	func aMultiSubmethodBesideAPlainSubmethodOrAMethodIsADuplicate(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		try runtime.addSubmethod("s", to: type, try tagMethod(&runtime, type, 1))
		try runtime.addCodeMethod("m", to: type, try tagMethod(&runtime, type, 2))
		let candidate = try tagCandidate(&runtime, type, .int, 3)
		let besideSubmethod = caughtFault(&runtime) { (runtime: inout Runtime) throws(Raise) -> Void in
			_ = try runtime.addMultiSubmethod("s", to: type, candidate)
		}
		let besideMethod = caughtFault(&runtime) { (runtime: inout Runtime) throws(Raise) -> Void in
			_ = try runtime.addMultiSubmethod("m", to: type, candidate)
		}
		#expect(besideSubmethod?.typeName == "X::Method::Duplicate")
		#expect(besideSubmethod?.message == "Package 'A' already has a submethod 's' (did you mean to declare a multi method?)")
		#expect(besideMethod?.typeName == "X::Method::Duplicate")
		// The error names the kind of the second declaration.
		#expect(besideMethod?.message == "Package 'A' already has a submethod 'm' (did you mean to declare a multi method?)")
	}

	// MARK: The type

	@Test(arguments: HeapMode.allCases)
	func aSubmethodIsARoutineBesideMethodNotBelowIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.findType(named: "Submethod")
		let mro = runtime.types.mro(of: .submethod)
		let belowMethod = runtime.types.isSubtype(.submethod, of: .method)
		let aboveMethod = runtime.types.isSubtype(.method, of: .submethod)
		var builder = CodeBuilder(name: "s", parameterCount: 0)
		builder.closureType = .submethod
		let result = builder.newRegister()
		builder.emitLoadInt(result, 1)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let closure = makeRootedClosure(&runtime, of: code.ref)
		let closureType = runtime.heap.typeID(of: closure)
		#expect(found == .submethod)
		#expect(mro == [.submethod, .routine, .block, .code, .any, .mu])
		#expect(!belowMethod)
		#expect(!aboveMethod)
		#expect(closureType == .submethod)
	}

	// MARK: BUILD and TWEAK from two roles

	@Test(arguments: HeapMode.allCases, ["BUILD", "TWEAK"])
	func twoRolesWithOneSignatureBothRunInTheOrderOfTheRoles(mode: HeapMode, name: String) throws {
		var runtime = try makeVMRuntime(mode)
		let recorder = TagRecorder()
		let logger = installTagRecorder(&runtime, recorder)
		let first = try bareRole(&runtime, "R1")
		let second = try bareRole(&runtime, "R2")
		let type = try runtime.declareClass(name: "C")
		try bringCandidate(&runtime, first, into: type, name, try tagMethod(&runtime, type, 1, logger: logger))
		try bringCandidate(&runtime, second, into: type, name, try tagMethod(&runtime, type, 2, logger: logger))
		runtime.composeClass(type)
		let kinds = stepKinds(&runtime, type)
		_ = try madeInstance(&runtime, type)
		let tags = recorder.tags
		let expected: [ConstructionStep.Kind] = name == "BUILD" ? [.build, .buildTied] : [.tweak, .tweakTied]
		#expect(kinds == expected)
		#expect(tags == [1, 2])
	}

	@Test(arguments: HeapMode.allCases, ["BUILD", "TWEAK"])
	func theOwnSubmethodOfTheClassHidesBothRoles(mode: HeapMode, name: String) throws {
		for ownFirst in [false, true] {
			var runtime = try makeVMRuntime(mode)
			let recorder = TagRecorder()
			let logger = installTagRecorder(&runtime, recorder)
			let first = try bareRole(&runtime, "R1")
			let second = try bareRole(&runtime, "R2")
			let type = try runtime.declareClass(name: "C")
			let own = try tagMethod(&runtime, type, 3, logger: logger)
			if ownFirst {
				try runtime.addMultiSubmethod(name, to: type, own)
			}
			try bringCandidate(&runtime, first, into: type, name, try tagMethod(&runtime, type, 1, logger: logger))
			try bringCandidate(&runtime, second, into: type, name, try tagMethod(&runtime, type, 2, logger: logger))
			if !ownFirst {
				try runtime.addMultiSubmethod(name, to: type, own)
			}
			runtime.composeClass(type)
			let kinds = stepKinds(&runtime, type)
			_ = try madeInstance(&runtime, type)
			let tags = recorder.tags
			let expected: [ConstructionStep.Kind] = name == "BUILD" ? [.build] : [.tweak]
			#expect(kinds == expected, "own first: \(ownFirst)")
			#expect(tags == [3], "own first: \(ownFirst)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func twoRolesWithOneSignatureUnderAnotherNameAreAmbiguous(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try bareRole(&runtime, "R1")
		let second = try bareRole(&runtime, "R2")
		let type = try runtime.declareClass(name: "C")
		try bringCandidate(&runtime, first, into: type, "s", try tagMethod(&runtime, type, 1))
		try bringCandidate(&runtime, second, into: type, "s", try tagMethod(&runtime, type, 2))
		runtime.composeClass(type)
		let object = try madeInstance(&runtime, type)
		let outcome = methodOutcome(&runtime, "s", on: object)
		#expect(outcome.failure?.typeName == "X::Multi::Ambiguous")
	}

	// MARK: A plain method on the way to the dispatcher

	@Test(arguments: HeapMode.allCases)
	func aMultiMethodPassesOverAPlainMethodToTheCandidatesOfAnAncestor(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let top = try runtime.declareClass(name: "G")
		try runtime.addMultiMethod("f", to: top, try tagCandidate(&runtime, top, .int, 1))
		runtime.composeClass(top)
		let middle = try runtime.declareClass(name: "P", parents: [top])
		try runtime.addCodeMethod("f", to: middle, try tagCandidate(&runtime, middle, .int, 2))
		runtime.composeClass(middle)
		let bottom = try runtime.declareClass(name: "C", parents: [middle])
		try runtime.addMultiMethod("f", to: bottom, try tagCandidate(&runtime, bottom, .str, 3))
		runtime.composeClass(bottom)
		let ofBottom = try madeInstance(&runtime, bottom)
		let ofMiddle = try madeInstance(&runtime, middle)
		let text = rootedString(&runtime, "a")
		let passedOver = methodOutcome(&runtime, "f", on: ofBottom, [.int(1)])
		let own = methodOutcome(&runtime, "f", on: ofBottom, [text])
		let plain = methodOutcome(&runtime, "f", on: ofMiddle, [.int(1)])
		#expect(passedOver.returned == .int(1))
		#expect(own.returned == .int(3))
		#expect(plain.returned == .int(2))
	}
}
