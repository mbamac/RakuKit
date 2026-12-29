// What the collector has to keep for roles mixed into objects without room
// for slots, for the objects of attributes and of metaobjects, for types made
// while the program runs, for the types of the bodies of a role, and what a
// snapshot keeps of them.
//
// The expected values are those the objects were given.

import RakuKitCore
import Testing

// MARK: Support

/// The objects a role with an attribute can be mixed into in place, whose
/// slots then lie beside them.
enum ExtendedBase: CaseIterable, Sendable, CustomTestStringConvertible {
	case hash, array, range, closure

	var testDescription: String {
		"\(self)"
	}

	/// Makes such an object, rooted for the rest of the test.
	func make(_ runtime: inout Runtime) throws -> Value {
		switch self {
		case .hash:
			let hash = keepValue(&runtime, runtime.makeHash())
			try runtime.hashStore(hash.ref, key: "k", .int(1))
			return hash
		case .array:
			return keepValue(&runtime, runtime.makeList([.int(1), .int(2)], type: .array))
		case .range:
			return keepValue(&runtime, runtime.makeRange(min: 1, max: 3))
		case .closure:
			var builder = CodeBuilder(name: "closure", parameterCount: 0)
			let result = builder.newRegister()
			builder.emitLoadInt(result, 42)
			builder.emit(.ret, result)
			let code = try assembleCode(&runtime, builder)
			return makeRootedClosure(&runtime, of: code.ref)
		}
	}
}

// A class made by mixing a role with a public attribute into `base`.
private func extendedMixin(_ runtime: inout Runtime, _ base: TypeID, _ roleName: String, attribute: String) throws -> TypeID {
	let role = runtime.declareRole(name: roleName)
	var builder = CodeBuilder(name: "role body", parameterCount: 1)
	builder.declareParameter(0, name: "$class", type: .any)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 0)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	try runtime.addRoleCandidate(makeRootedClosure(&runtime, of: code.ref), to: role)
	let mixin = try runtime.mixinType(base: base, roles: [role])
	_ = try runtime.beginComposition(of: role, into: mixin)
	_ = try runtime.declareRoleAttribute(AttributeDeclaration(name: attribute, isPublic: true), from: role, in: mixin)
	runtime.composeClass(mixin)
	return mixin
}

private func extendedIndex(_ runtime: inout Runtime, _ name: String, _ type: TypeID) throws -> Int {
	let found = runtime.types.attributeIndex(named: name, sigil: .scalar, in: type)
	return try #require(found, "attribute \(name)")
}

private func storeText(_ runtime: inout Runtime, _ object: Value, _ type: TypeID, _ index: Int, _ text: String) throws {
	let value = rootedString(&runtime, text)
	try attributeWrite(&runtime, object, type, index, value)
}

private func readText(_ runtime: inout Runtime, _ object: Value, _ type: TypeID, _ index: Int) throws -> String {
	let value = try attributeRead(&runtime, object, type, index)
	return runtime.heap.string(of: runtime.heap.decont(value))
}

@Suite("Metaobjects and mixins: lifetime")
struct MetaobjectLifetimeTests {
	// MARK: Slots beside an object

	@Test(arguments: HeapMode.allCases, ExtendedBase.allCases)
	func theSlotsOfAMixedObjectSurviveCollections(mode: HeapMode, base: ExtendedBase) throws {
		var runtime = try makeVMRuntime(mode)
		let subject = try base.make(&runtime)
		let baseType = runtime.heap.typeID(of: subject)
		let mixin = try extendedMixin(&runtime, baseType, "R", attribute: "y")
		let y = try extendedIndex(&runtime, "y", mixin)
		let made = try runtime.applyMixin(subject, type: mixin, inPlace: true)
		let object = keepValue(&runtime, made)
		try storeText(&runtime, object, mixin, y, "kept beside")
		runtime.heap.collect()
		runtime.heap.collect()
		let text = try readText(&runtime, object, mixin, y)
		let type = runtime.heap.typeID(of: object)
		#expect(object == subject)
		#expect(type == mixin)
		#expect(text == "kept beside")
	}

	@Test(arguments: HeapMode.allCases, ExtendedBase.allCases)
	func aSecondMixKeepsTheSlotsOfTheFirst(mode: HeapMode, base: ExtendedBase) throws {
		var runtime = try makeVMRuntime(mode)
		let subject = try base.make(&runtime)
		let baseType = runtime.heap.typeID(of: subject)
		let first = try extendedMixin(&runtime, baseType, "A", attribute: "a")
		let second = try extendedMixin(&runtime, first, "B", attribute: "b")
		let a = try extendedIndex(&runtime, "a", first)
		let once = try runtime.applyMixin(subject, type: first, inPlace: true)
		_ = keepValue(&runtime, once)
		try storeText(&runtime, subject, first, a, "first")
		let twice = try runtime.applyMixin(subject, type: second, inPlace: true)
		_ = keepValue(&runtime, twice)
		let b = try extendedIndex(&runtime, "b", second)
		try storeText(&runtime, subject, second, b, "second")
		runtime.heap.collect()
		let kept = try readText(&runtime, subject, first, a)
		let added = try readText(&runtime, subject, second, b)
		#expect(kept == "first")
		#expect(added == "second")
	}

	// The stack is scanned exactly here: a local of the test must not keep
	// the dropped objects.
	@Test
	func theSlotsGoWithTheirOwner() throws {
		var runtime = try makeVMRuntime(.exact)
		let mixin = try extendedMixin(&runtime, .array, "Q", attribute: "z")
		let z = try extendedIndex(&runtime, "z", mixin)
		let scope = runtime.heap.openScope()
		let owner = runtime.makeList([.int(1)], type: .array)
		_ = runtime.heap.protect(owner)
		let made = try runtime.applyMixin(owner, type: mixin, inPlace: true)
		_ = runtime.heap.protect(made)
		let held = runtime.heap.makeStr("held only by the slot")
		_ = runtime.heap.protect(held)
		let container = try runtime.attribute(of: made, declaredBy: mixin, index: z)
		try runtime.assign(held, to: container)
		let ownerRef = owner.ref
		let heldRef = held.ref
		runtime.heap.collect()
		let aliveBefore = runtime.heap.isLiveObject(heldRef)
		runtime.heap.closeScope(scope)
		runtime.heap.collect()
		runtime.heap.collect()
		let ownerAlive = runtime.heap.isLiveObject(ownerRef)
		let heldAlive = runtime.heap.isLiveObject(heldRef)
		#expect(aliveBefore)
		#expect(!ownerAlive)
		#expect(!heldAlive)
	}

	@Test
	func anObjectHeldOnlyByASlotBesideIsDestroyedWithTheOwner() throws {
		var runtime = try makeVMRuntime(.exact)
		let destroyers = installDestroyers(&runtime)
		let watched = try declareDestroyable(&runtime, destroyers, "W", tag: 1)
		let mixin = try extendedMixin(&runtime, .array, "R", attribute: "y")
		let y = try extendedIndex(&runtime, "y", mixin)
		let array = runtime.makeList([], type: .array)
		let root = runtime.heap.addPermanentRoot(array)
		let made = try runtime.applyMixin(array, type: mixin, inPlace: true)
		let object = try runtime.makeInstance(of: watched)
		try setAttribute(&runtime, made, mixin, y, to: object)
		try finalizeAll(&runtime)
		let whileOwned = destroyers.log.tags
		runtime.heap.removePermanentRoot(root)
		try finalizeAll(&runtime)
		try finalizeAll(&runtime)
		#expect(whileOwned == [])
		#expect(destroyers.log.tags == [1])
	}

	// MARK: Objects of attributes and metaobjects

	@Test(arguments: HeapMode.allCases)
	func theObjectOfAnAttributeAndTheMetaobjectStayTheSame(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		_ = runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: type)
		runtime.composeClass(type)
		let how = runtime.metaObject(of: type)
		let howIndex = how.ref.index
		let attributes = runtime.symbols.intern("attributes")
		let first = try runtime.callMethod(attributes, on: how, [typeValue(&runtime, type)])
		let firstElements = listElements(&runtime, keepValue(&runtime, first))
		let firstIndex = try #require(firstElements.first).ref.index
		for _ in 0..<3 {
			runtime.heap.collect()
		}
		let again = runtime.metaObject(of: type)
		let second = try runtime.callMethod(attributes, on: again, [typeValue(&runtime, type)])
		let secondElements = listElements(&runtime, keepValue(&runtime, second))
		let secondIndex = try #require(secondElements.first).ref.index
		#expect(again.ref.index == howIndex)
		#expect(secondIndex == firstIndex)
	}

	@Test(arguments: HeapMode.allCases)
	func aTypeFromNewTypeLivesThroughItsMetaobject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.findType(named: "Perl6::Metamodel::ClassHOW")
		let classHow = try #require(found)
		let howType = typeValue(&runtime, classHow)
		let name = rootedString(&runtime, "Built")
		let made = try runtime.callMethod(runtime.symbols.intern("new_type"), on: howType, [], named: [(name: "name", value: name)])
		let type = runtime.heap.typeID(of: made)
		let how = keepValue(&runtime, runtime.metaObject(of: type))
		for _ in 0..<3 {
			runtime.heap.collect()
		}
		var builder = CodeBuilder(name: "m", parameterCount: 1)
		builder.closureType = .method
		builder.declareParameter(0, name: "self", type: .any)
		let result = builder.newRegister()
		builder.emitLoadInt(result, 7)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let method = makeRootedClosure(&runtime, of: code.ref)
		let methodName = rootedString(&runtime, "m")
		let added = methodOutcome(&runtime, "add_method", on: how, [typeValue(&runtime, type), methodName, method])
		let composed = methodOutcome(&runtime, "compose", on: how, [typeValue(&runtime, type)])
		let object = try madeInstance(&runtime, type)
		let called = methodOutcome(&runtime, "m", on: object)
		#expect(added.failure == nil, "\(added)")
		#expect(composed.failure == nil, "\(composed)")
		#expect(called.returned == .int(7), "\(called)")
	}

	// MARK: The bodies of a role

	@Test(arguments: HeapMode.allCases)
	func theTypeOfABodyIsMadeOnceAndKept(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = try declareBodiedRole(&runtime, "R")
		let first = try runtime.roleVariant(of: role, place: 1)
		runtime.heap.collect()
		let second = try runtime.roleVariant(of: role, place: 1)
		let listed = try runtime.roleVariants(of: role)
		let variant = runtime.isRoleVariant(first)
		let group = runtime.isRoleVariant(role)
		#expect(first == second)
		#expect(listed == [first])
		#expect(first != role)
		#expect(variant)
		#expect(!group)
	}

	@Test(arguments: HeapMode.allCases)
	func theRolesOfAMixedTypeAreListed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try declareBodiedRole(&runtime, "R")
		let second = try declareBodiedRole(&runtime, "Q")
		let mixin = try runtime.mixinType(base: .any, roles: [first, second])
		_ = try runtime.beginComposition(of: first, into: mixin)
		_ = try runtime.beginComposition(of: second, into: mixin)
		runtime.composeClass(mixin)
		runtime.heap.collect()
		let own = try runtime.rolesListed(of: mixin, local: true)
		let all = try runtime.rolesListed(of: mixin)
		#expect(Set(own) == Set([first, second]))
		#expect(all.contains(first))
		#expect(all.contains(second))
	}

	// MARK: Snapshots

	@Test("a snapshot keeps the types of bodies, late methods, named arguments and built types", arguments: HeapMode.allCases)
	func roleStateSurvivesASnapshot(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		let role = try declareBodiedRole(&source, "R")
		let variant = try source.roleVariant(of: role, place: 1)
		var builder = CodeBuilder(name: "late", parameterCount: 1)
		builder.closureType = .method
		builder.declareParameter(0, name: "self", type: .any)
		let result = builder.newRegister()
		builder.emitLoadInt(result, 3)
		builder.emit(.ret, result)
		let code = try assembleCode(&source, builder)
		let method = makeRootedClosure(&source, of: code.ref)
		let added = try source.addLateRoleMethod("late", to: variant, method, isMulti: false)
		let parameterized = try source.parameterizeRole(role, [.int(1)], named: [(name: "a", value: .int(2))])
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
		let again = try copy.roleVariant(of: role, place: 1)
		let sameNamed = try copy.parameterizeRole(role, [.int(1)], named: [(name: "a", value: .int(2))])
		let listed = try copy.roleVariants(of: role)
		#expect(added)
		#expect(differing.isEmpty, "differing sections: \(differing)")
		#expect(again == variant)
		#expect(sameNamed == parameterized)
		#expect(listed == [variant])
	}
}

// A role with one body that does nothing.
private func declareBodiedRole(_ runtime: inout Runtime, _ name: String) throws -> TypeID {
	let role = runtime.declareRole(name: name)
	var builder = CodeBuilder(name: "role body \(name)", parameterCount: 1)
	builder.declareParameter(0, name: "$class", type: .any)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 0)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	try runtime.addRoleCandidate(makeRootedClosure(&runtime, of: code.ref), to: role)
	return role
}
