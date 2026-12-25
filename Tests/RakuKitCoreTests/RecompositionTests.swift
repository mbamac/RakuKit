// Tests of a class whose body runs again: entering the scope that declares it a
// second time. What the body gave the class is given anew; what the class was
// given while no body of its own was running (methods, submethods, `multi`
// candidates, roles, default values) stays.
//
// The expected values are the rules of the language written out by hand.
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

// Runs the body of a class: what it declares is given between the two calls.
private func runBody(_ runtime: inout Runtime, _ type: TypeID, _ body: (inout Runtime) throws -> Void) throws {
	runtime.beginClassBody(type)
	try body(&runtime)
	runtime.composeClass(type)
}

// An `.int` candidate that returns the value its closure captured, so that two
// closures of one code tell which of them is called.
private func capturingCandidateCode(_ runtime: inout Runtime, _ owner: TypeID) throws -> Value {
	var builder = CodeBuilder(name: "capturing candidate", parameterCount: 2)
	builder.closureType = .method
	builder.declareParameter(0, name: "self", type: owner)
	builder.declareParameter(1, name: "$x", type: .int)
	_ = builder.capture(register: Register(0))
	let cell = builder.newRegister()
	let value = builder.newRegister()
	builder.emitLoadCapture(cell, 0)
	builder.emit(.decont, value, cell)
	builder.emit(.ret, value)
	return try assembleCode(&runtime, builder)
}

// A role with a body that does nothing: what it brings is added by the test.
private func emptyRole(_ runtime: inout Runtime, _ name: String) throws -> TypeID {
	let role = runtime.declareRole(name: name)
	var body = CodeBuilder(name: "role body", parameterCount: 1)
	body.declareParameter(0, name: "$class", type: .any)
	let unused = body.newRegister()
	body.emitLoadInt(unused, 0)
	body.emit(.ret, unused)
	let code = try assembleCode(&runtime, body)
	try runtime.addRoleCandidate(makeRootedClosure(&runtime, of: code.ref), to: role)
	return role
}

private func publicAttribute(_ runtime: inout Runtime, _ name: String, in type: TypeID) -> Int? {
	runtime.declareAttribute(AttributeDeclaration(name: name, isPublic: true), in: type)
}

// The value of an attribute in a fresh instance.
private func freshValue(_ runtime: inout Runtime, _ type: TypeID, _ index: Int) throws -> Value {
	let object = try madeInstance(&runtime, type)
	let value = try runtime.attributeValue(of: object, declaredBy: type, index: index)
	return keepValue(&runtime, value)
}

private func returned(_ runtime: inout Runtime, _ name: String, _ type: TypeID, _ arguments: [Value] = []) -> Value? {
	let invocant = typeValue(&runtime, type)
	return methodOutcome(&runtime, name, on: invocant, arguments).returned
}

@Suite("Classes whose body runs again")
struct RecompositionTests {
	// MARK: Members added from outside of the body

	// A method added before the class is first composed.
	@Test(arguments: HeapMode.allCases)
	func aMethodAddedBeforeTheFirstCompositionStays(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let added = try tagMethod(&runtime, type, 20)
		try runtime.augmentMethod("n", to: type, added)
		for tag: Int64 in [1, 5, 9] {
			try runBody(&runtime, type) { runtime in
				let own = try tagMethod(&runtime, type, tag)
				try runtime.addCodeMethod("m", to: type, own)
			}
			let n = returned(&runtime, "n", type)
			let m = returned(&runtime, "m", type)
			#expect(n == .int(20))
			#expect(m == .int(tag))
		}
	}

	@Test(arguments: HeapMode.allCases)
	func candidatesOfABaseAndOfAChildAreGivenAnew(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try runtime.declareClass(name: "P")
		let child = try runtime.declareClass(name: "C", parents: [base])
		let text = rootedString(&runtime, "a")
		for round: Int64 in [1, 5] {
			try runBody(&runtime, base) { runtime in
				try runtime.addMultiMethod("m", to: base, try tagCandidate(&runtime, base, .int, round))
			}
			try runBody(&runtime, child) { runtime in
				try runtime.addMultiMethod("m", to: child, try tagCandidate(&runtime, child, .str, round + 100))
			}
			let onInt = returned(&runtime, "m", child, [.int(1)])
			let onText = returned(&runtime, "m", child, [text])
			#expect(onInt == .int(round))
			#expect(onText == .int(round + 100))
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodAndACandidateAddedToAComposedClassStay(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		try runBody(&runtime, type) { runtime in
			try runtime.addCodeMethod("m", to: type, try tagMethod(&runtime, type, 1))
		}
		try runtime.augmentMethod("n", to: type, try tagMethod(&runtime, type, 2))
		let candidate = try tagCandidate(&runtime, type, .int, 3)
		try runtime.augmentMultiMethod("k", to: type, candidate)
		for _ in 0..<2 {
			try runBody(&runtime, type) { runtime in
				try runtime.addCodeMethod("m", to: type, try tagMethod(&runtime, type, 1))
			}
			let n = returned(&runtime, "n", type)
			let k = returned(&runtime, "k", type, [.int(1)])
			let dispatcher = try runtime.methodDispatcher(named: "k", in: type)
			let count = runtime.candidates(of: dispatcher).count
			#expect(n == .int(2))
			#expect(k == .int(3))
			#expect(count == 1)
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aCandidateAndASubmethodAddedLateJoinThoseOfTheBody(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let text = rootedString(&runtime, "a")
		let body = try tagCandidate(&runtime, type, .str, 1)
		try runBody(&runtime, type) { runtime in
			try runtime.addMultiMethod("k", to: type, body)
		}
		try runtime.augmentMultiMethod("k", to: type, try tagCandidate(&runtime, type, .int, 2))
		try runtime.augmentSubmethod("s", to: type, try tagMethod(&runtime, type, 4))
		for _ in 0..<2 {
			try runBody(&runtime, type) { runtime in
				try runtime.addMultiMethod("k", to: type, body)
			}
			let onInt = returned(&runtime, "k", type, [.int(1)])
			let onText = returned(&runtime, "k", type, [text])
			let submethod = returned(&runtime, "s", type)
			#expect(onInt == .int(2))
			#expect(onText == .int(1))
			#expect(submethod == .int(4))
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aRoleAndAnAttributeAddedLateStay(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let role = try emptyRole(&runtime, "R")
		var first: Int?
		try runBody(&runtime, type) { runtime in
			first = publicAttribute(&runtime, "a", in: type)
			try runtime.setAttributeDefault(try intThunk(&runtime, 1), forAttribute: try #require(first), of: type)
		}
		let a = try #require(first)

		// What `augment class A does R { has $.b = 2 }` gives.
		_ = try runtime.beginComposition(of: role, into: type)
		try runtime.addCodeMethod("rm", to: type, try tagMethod(&runtime, type, 6))
		_ = try runtime.declareRoleAttribute(AttributeDeclaration(name: "r", isPublic: true), from: role, in: type)
		let declaredByRole = runtime.types.attributeIndex(named: "r", sigil: .scalar, in: type)
		let r = try #require(declaredByRole)
		try runtime.setAttributeDefault(try intThunk(&runtime, 5), forAttribute: r, of: type)
		let declaredLate = publicAttribute(&runtime, "b", in: type)
		let b = try #require(declaredLate)
		try runtime.setAttributeDefault(try intThunk(&runtime, 2), forAttribute: b, of: type)

		for _ in 0..<2 {
			try runBody(&runtime, type) { runtime in
				_ = publicAttribute(&runtime, "a", in: type)
				try runtime.setAttributeDefault(try intThunk(&runtime, 1), forAttribute: a, of: type)
			}
			let values = [try freshValue(&runtime, type, a), try freshValue(&runtime, type, b), try freshValue(&runtime, type, r)]
			let method = returned(&runtime, "rm", type)
			let roles = runtime.introspectRoles(of: type, local: true)
			#expect(values == [.int(1), .int(2), .int(5)])
			#expect(method == .int(6))
			#expect(roles == [role])
		}
	}

	// MARK: Candidates of a base that come after the child

	@Test(arguments: HeapMode.allCases)
	func aChildComposedBeforeItsBaseHasCandidatesGetsThem(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try runtime.declareClass(name: "P")
		let child = try runtime.declareClass(name: "C", parents: [base])
		let text = rootedString(&runtime, "a")
		try runBody(&runtime, child) { runtime in
			try runtime.addMultiMethod("m", to: child, try tagCandidate(&runtime, child, .str, 2))
		}
		try runBody(&runtime, base) { runtime in
			try runtime.addMultiMethod("m", to: base, try tagCandidate(&runtime, base, .int, 1))
		}
		let onInt = returned(&runtime, "m", child, [.int(1)])
		let onText = returned(&runtime, "m", child, [text])
		#expect(onInt == .int(1))
		#expect(onText == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func aChildGetsTheCandidatesOfABaseWithAProto(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try runtime.declareClass(name: "P")
		let child = try runtime.declareClass(name: "C", parents: [base])
		try runBody(&runtime, child) { runtime in
			try runtime.addMultiMethod("m", to: child, try tagCandidate(&runtime, child, .str, 2))
		}
		let native = runtime.intrinsics.setProto
		let setProto = try assembleNativeForwarder(&runtime, native, argumentCount: 2)
		try runBody(&runtime, base) { runtime in
			let own = keepValue(&runtime, try runtime.methodDispatcher(named: "m", in: base, inheriting: false))
			let proto = try tagMethod(&runtime, base, 0)
			let set = runCode(&runtime, setProto, [own, proto])
			#expect(set.failure == nil)
			try runtime.addMultiMethod("m", to: base, try tagCandidate(&runtime, base, .int, 1))
		}
		let dispatcher = try runtime.methodDispatcher(named: "m", in: child)
		let count = runtime.candidates(of: dispatcher).count
		#expect(count == 2)
	}

	// The candidate of the base is made of the same code on both runs, as by a
	// routine that declares the class and is called twice.
	@Test(arguments: HeapMode.allCases)
	func aChildCallsTheLatestClosureOfACandidateOfItsBase(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try runtime.declareClass(name: "P")
		let child = try runtime.declareClass(name: "C", parents: [base])
		let code = try capturingCandidateCode(&runtime, base)
		try runBody(&runtime, base) { runtime in
			try runtime.addMultiMethod("m", to: base, makeRootedClosure(&runtime, of: code.ref, capturing: [.int(1)]))
		}
		try runBody(&runtime, child) { runtime in
			try runtime.addMultiMethod("m", to: child, try tagCandidate(&runtime, child, .str, 0))
		}
		let before = returned(&runtime, "m", child, [.int(1)])
		try runBody(&runtime, base) { runtime in
			try runtime.addMultiMethod("m", to: base, makeRootedClosure(&runtime, of: code.ref, capturing: [.int(5)]))
		}
		let after = returned(&runtime, "m", child, [.int(1)])
		#expect(before == .int(1))
		#expect(after == .int(5))
	}

	// MARK: What the declaration says, and a snapshot

	@Test(arguments: HeapMode.allCases)
	func hidingTheVersionAndDestroyOutlastTheBody(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try composedClass(&runtime, "Q")
		let type = try runtime.declareClass(name: "A", parents: [parent])
		let version = rootedString(&runtime, "1.2")
		runtime.setClassHidden(type)
		runtime.hide(parent, in: type)
		runtime.setTypeVersion(type, ver: version, auth: "me", api: "3")
		try runBody(&runtime, type) { _ in }
		try runtime.augmentSubmethod("DESTROY", to: type, try tagMethod(&runtime, type, 7))
		try runBody(&runtime, type) { _ in }
		let hidden = runtime.isClassHidden(type)
		let unhidden = runtime.types.unhiddenLinearization(of: type)
		let found = runtime.typeVersion(of: type)
		let destroy = returned(&runtime, "DESTROY", type)
		#expect(hidden)
		#expect(!unhidden.contains(parent))
		#expect(found?.auth == "me")
		#expect(found?.api == "3")
		#expect(destroy == .int(7))
	}

	@Test(arguments: HeapMode.allCases)
	func aSnapshotKeepsWhatWasAddedFromOutside(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		let type = try source.declareClass(name: "A")
		try runBody(&source, type) { runtime in
			try runtime.addCodeMethod("m", to: type, try tagMethod(&runtime, type, 1))
		}
		try source.augmentMethod("n", to: type, try tagMethod(&source, type, 2))
		try source.augmentMultiMethod("k", to: type, try tagCandidate(&source, type, .int, 3))
		let snapshot = try source.captureSnapshot(baseline: baseline)
		let encoded = source.encodeSnapshot(snapshot)
		let bytes = try #require(encoded)

		for isDecoded in [false, true] {
			var copy = try makeVMRuntime(mode)
			let copyBaseline = copy.captureBaseline()
			if isDecoded {
				let decoded = decodeBytes(bytes, by: copy, baseline: copyBaseline)
				try copy.adopt(try #require(decoded), baseline: copyBaseline)
			} else {
				try copy.adopt(snapshot, baseline: copyBaseline)
			}
			try runBody(&copy, type) { _ in }
			let m = returned(&copy, "m", type)
			let n = returned(&copy, "n", type)
			let k = returned(&copy, "k", type, [.int(1)])
			#expect(m == nil, "decoded: \(isDecoded)")
			#expect(n == .int(2), "decoded: \(isDecoded)")
			#expect(k == .int(3), "decoded: \(isDecoded)")
		}
	}

	// MARK: What the body gave is gone

	@Test(arguments: HeapMode.allCases)
	func onlyWhatWasAddedFromOutsideIsLeft(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let inBody = try emptyRole(&runtime, "Inside")
		let outside = try emptyRole(&runtime, "Outside")
		let text = rootedString(&runtime, "a")
		var indices: [Int] = []
		try runBody(&runtime, type) { runtime in
			try runtime.addCodeMethod("m", to: type, try tagMethod(&runtime, type, 1))
			try runtime.addSubmethod("s", to: type, try tagMethod(&runtime, type, 1))
			try runtime.addMultiMethod("k", to: type, try tagCandidate(&runtime, type, .int, 1))
			_ = try runtime.beginComposition(of: inBody, into: type)
			let x = publicAttribute(&runtime, "x", in: type)
			indices.append(try #require(x))
			let y = publicAttribute(&runtime, "y", in: type)
			indices.append(try #require(y))
			try runtime.setAttributeDefault(try intThunk(&runtime, 1), forAttribute: indices[0], of: type)
		}
		try runtime.augmentMethod("am", to: type, try tagMethod(&runtime, type, 2))
		try runtime.augmentSubmethod("as", to: type, try tagMethod(&runtime, type, 2))
		try runtime.augmentMultiMethod("k", to: type, try tagCandidate(&runtime, type, .str, 2))
		try runtime.setAttributeDefault(try intThunk(&runtime, 2), forAttribute: indices[1], of: type)
		_ = try runtime.beginComposition(of: outside, into: type)

		try runBody(&runtime, type) { _ in }

		let m = returned(&runtime, "m", type)
		let s = returned(&runtime, "s", type)
		let onInt = returned(&runtime, "k", type, [.int(1)])
		let onText = returned(&runtime, "k", type, [text])
		let am = returned(&runtime, "am", type)
		let added = returned(&runtime, "as", type)
		let fromBody = try freshValue(&runtime, type, indices[0])
		let fromOutside = try freshValue(&runtime, type, indices[1])
		let roles = runtime.introspectRoles(of: type, local: true)
		#expect(m == nil)
		#expect(s == nil)
		#expect(onInt == nil)
		#expect(onText == .int(2))
		#expect(am == .int(2))
		#expect(added == .int(2))
		#expect(fromBody != .int(1))
		#expect(fromOutside == .int(2))
		#expect(roles == [outside])
	}
}
