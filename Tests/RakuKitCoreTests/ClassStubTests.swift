// Tests of a class declared before its body is known: the stub and the class
// that completes it are one type, the states of the declaration say what can
// be inherited, and a completion that fails leaves the class as it was.
//
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

/// Parents a completion refuses.
private enum BadParents: CaseIterable, Sendable {
	/// The class itself.
	case itself
	/// A class derived from the class.
	case derived
	/// Two parents in an order their own hierarchy contradicts.
	case contradicting
}

// Completes a stub and tells the error, `nil` when there was none.
private func completionError(_ runtime: inout Runtime, _ type: TypeID, _ parents: [TypeID]) -> TypeDefinitionError? {
	do {
		try runtime.completeClass(type, parents: parents)
		return nil
	} catch {
		return error as? TypeDefinitionError
	}
}

@Suite("Types changed after their declaration: stubs")
struct ClassStubTests {
	@Test(arguments: HeapMode.allCases)
	func theCompletedClassIsTheTypeOfTheStub(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let p = try composedClass(&runtime, "P")
		let q = try composedClass(&runtime, "Q")
		let stub = try runtime.declareClassStub(name: "A")
		let typeObject = runtime.types.typeObject(of: stub)
		let state = runtime.declarationState(of: stub)
		let found = runtime.findType(named: "A")
		try runtime.completeClass(stub, parents: [p, q])
		let objectAfter = runtime.types.typeObject(of: stub)
		let foundAfter = runtime.findType(named: "A")
		let mro = runtime.types.mro(of: stub)
		let stateAfter = runtime.declarationState(of: stub)
		let passes = runtime.types.isSubtype(stub, of: q)
		#expect(state == .stub)
		#expect(found == stub)
		#expect(foundAfter == stub)
		#expect(objectAfter == typeObject)
		#expect(mro == [stub, p, q, .any, .mu])
		#expect(passes)
		// The state is the caller's to set.
		#expect(stateAfter == .stub)
	}

	@Test(arguments: HeapMode.allCases)
	func theMethodsOfTheParentsOfACompletedClassAreFound(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try runtime.declareClass(name: "P")
		try runtime.addCodeMethod("m", to: parent, try tagMethod(&runtime, parent, 3))
		runtime.composeClass(parent)
		let stub = try runtime.declareClassStub(name: "A")
		let object = typeValue(&runtime, stub)
		let before = methodOutcome(&runtime, "m", on: object)
		try runtime.completeClass(stub, parents: [parent])
		let after = methodOutcome(&runtime, "m", on: object)
		#expect(before.failure?.code == .methodNotFound)
		#expect(after.returned == .int(3))
	}

	@Test(arguments: HeapMode.allCases)
	func aStubCompletedWithoutParentsInheritsFromAny(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let stub = try runtime.declareClassStub(name: "A")
		try runtime.completeClass(stub, parents: [])
		let mro = runtime.types.mro(of: stub)
		#expect(mro == [stub, .any, .mu])
	}

	@Test(arguments: HeapMode.allCases)
	func onlyACompleteClassCanBeInherited(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let stub = try runtime.declareClassStub(name: "A")
		let ofStub = runtime.canBeInherited(stub)
		runtime.setDeclarationState(.open, of: stub)
		let ofOpen = runtime.canBeInherited(stub)
		let openState = runtime.declarationState(of: stub)
		runtime.setDeclarationState(.closed, of: stub)
		let ofClosed = runtime.canBeInherited(stub)
		let plain = try runtime.declareClass(name: "B")
		let plainState = runtime.declarationState(of: plain)
		let ofPlain = runtime.canBeInherited(plain)
		let ofBuiltIn = runtime.canBeInherited(.int)
		let intState = runtime.declarationState(of: .int)
		#expect(!ofStub)
		#expect(!ofOpen)
		#expect(openState == .open)
		#expect(ofClosed)
		#expect(plainState == .closed)
		#expect(ofPlain)
		#expect(ofBuiltIn)
		#expect(intState == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aRefusedCompletionLeavesTheClassAsItWas(mode: HeapMode) throws {
		for bad in BadParents.allCases {
			var runtime = try makeVMRuntime(mode)
			let stub = try runtime.declareClassStub(name: "A")
			let derived = try runtime.declareClass(name: "D", parents: [stub])
			let p = try composedClass(&runtime, "P")
			let q = try composedClass(&runtime, "Q", [p])
			let parents: [TypeID]
			switch bad {
			case .itself: parents = [stub]
			case .derived: parents = [derived]
			case .contradicting: parents = [p, q]
			}
			let error = completionError(&runtime, stub, parents)
			let mro = runtime.types.mro(of: stub)
			let state = runtime.declarationState(of: stub)
			var inconsistent = false
			if case .inconsistentHierarchy? = error {
				inconsistent = true
			}
			#expect(inconsistent, "\(bad)")
			#expect(mro == [stub, .any, .mu], "\(bad)")
			#expect(state == .stub, "\(bad)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func completingWithAnExceptionMovesTheAttributesBehindItsFields(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let stub = try runtime.declareClassStub(name: "E")
		runtime.setDeclarationState(.open, of: stub)
		let x = try publicScalar(&runtime, "x", in: stub)
		let before = runtime.types.slot(ofAttribute: x, declaredBy: stub, in: stub)
		try runtime.completeClass(stub, parents: [.exception])
		runtime.composeClass(stub)
		runtime.setDeclarationState(.closed, of: stub)
		let after = runtime.types.slot(ofAttribute: x, declaredBy: stub, in: stub)
		let object = try madeInstance(&runtime, stub, [("x", .int(5))])
		let value = try attributeRead(&runtime, object, stub, x)
		let isException = runtime.isException(object)
		#expect(before == 0)
		#expect(after == ExceptionLayout.fieldCount)
		#expect(value == .int(5))
		#expect(isException)
	}
}
