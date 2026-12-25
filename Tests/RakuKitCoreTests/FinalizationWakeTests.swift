// Tests that `DESTROY` is not lost however an object comes to be, although a
// class that nothing has asked for the layout of costs a collection nothing:
// classes without objects, subclasses, destroyers added late, mixins, every
// built-in parent, the ways of allocating, snapshots and stub classes. The
// last tests cover the layout of late attributes and a `Failure` given by
// `BUILD` or `TWEAK`.
//
// Unless said otherwise a test runs with the plain heap and with the stress
// heap.

import RakuKitCore
import Testing

// MARK: Support

/// A built-in parent of a class with a destroyer.
struct DestroyedParentCase: Sendable, CustomTestStringConvertible {
	var name: String
	var parent: TypeID

	var testDescription: String { name }
}

private let destroyedParents = [
	DestroyedParentCase(name: "List", parent: .list),
	DestroyedParentCase(name: "Array", parent: .array),
	DestroyedParentCase(name: "Slip", parent: .slip),
	DestroyedParentCase(name: "Map", parent: .map),
	DestroyedParentCase(name: "Hash", parent: .hash),
	DestroyedParentCase(name: "Rat", parent: .rat),
	DestroyedParentCase(name: "FatRat", parent: .fatRat),
	DestroyedParentCase(name: "Complex", parent: .complex),
	DestroyedParentCase(name: "Str", parent: .str),
	DestroyedParentCase(name: "Int", parent: .int),
	DestroyedParentCase(name: "Num", parent: .num),
	DestroyedParentCase(name: "Exception", parent: .exception),
	DestroyedParentCase(name: "Match", parent: .match),
]

/// The ways of allocating an object of a class derived from a positional or
/// associative type without asking for its layout.
enum DirectAllocation: CaseIterable, Sendable {
	case list
	case hash
	case objectHash
}

/// What a `BUILD` or `TWEAK` of a parent gives.
enum BuildResult: String, CaseIterable, Sendable {
	case number
	case nilType
	case failureType
	case failure
	case containedFailure

	var endsTheConstruction: Bool {
		self == .failure || self == .containedFailure
	}
}

private func emptyRole(_ runtime: inout Runtime, _ name: String) throws -> TypeID {
	let role = runtime.declareRole(name: name)
	var builder = CodeBuilder(name: "role body", parameterCount: 1)
	builder.declareParameter(0, name: "$class", type: .any)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 0)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	try runtime.addRoleCandidate(makeRootedClosure(&runtime, of: code.ref), to: role)
	return role
}

// The class of a mixin into `base` of a role that brings `DESTROY`.
private func destroyingMixin(_ runtime: inout Runtime, _ destroyers: Destroyers, _ base: TypeID, tag: Int64) throws -> TypeID {
	let role = try emptyRole(&runtime, "Ro")
	let mixin = try runtime.mixinType(base: base, roles: [role])
	_ = try runtime.beginComposition(of: role, into: mixin)
	try runtime.addSubmethod("DESTROY", to: mixin, try makeDestroyer(&runtime, destroyers, tag: tag))
	runtime.composeClass(mixin)
	return mixin
}

// A `BUILD` or `TWEAK` that returns `value`.
private func returningMethod(_ runtime: inout Runtime, _ owner: TypeID, _ value: Value) throws -> Value {
	var builder = CodeBuilder(name: "returning", parameterCount: 1)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.ignoresUnexpectedNamed = true
	builder.declareParameter(0, name: "self", type: owner)
	let constant = builder.constant(rooted: value)
	let result = builder.newRegister()
	builder.emit(.loadConst, result, constant)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

private func queued(_ runtime: inout Runtime) -> Int {
	runtime.queuedForDestroyTotal
}

@Suite("Finalization: no destroyer is lost")
struct FinalizationWakeTests {
	// MARK: Classes without objects

	@Test(arguments: HeapMode.allCases)
	func aClassWithoutObjectsQueuesNothingUntilItsFirstOne(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		let plain = try declareDestroyable(&runtime, destroyers, "Plain", attributes: ["x"])
		for _ in 0..<5 {
			_ = try runtime.makeInstance(of: plain)
		}
		try finalizeAll(&runtime)
		let before = queued(&runtime)
		#expect(before == 0)
		_ = try runtime.makeInstance(of: type)
		try finalizeAll(&runtime)
		let after = queued(&runtime)
		#expect(after == 1)
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases, destroyedParents)
	func anObjectOfAClassWithoutDestroyerWakesNothing(mode: HeapMode, form: DestroyedParentCase) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		_ = try declareDestroyable(&runtime, destroyers, "Unused", tag: 1)
		let plain = try composedClass(&runtime, "Plain", [form.parent])
		_ = try runtime.makeInstance(of: plain)
		try finalizeAll(&runtime)
		let total = queued(&runtime)
		#expect(total == 0)
		#expect(destroyers.log.tags == [])
	}

	// MARK: Subclasses

	@Test(arguments: HeapMode.allCases, [true, false])
	func onlyOneOfTheClassAndItsSubclassHasObjects(mode: HeapMode, ofSubclass: Bool) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let base = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		let sub = try declareDestroyable(&runtime, destroyers, "B", parents: [base])
		_ = try runtime.makeInstance(of: ofSubclass ? sub : base)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	// MARK: Destroyers added late

	@Test(arguments: HeapMode.allCases)
	func aDestroyerAugmentedBeforeTheFirstObjectRunsForIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try composedClass(&runtime, "A")
		try runtime.augmentSubmethod("DESTROY", to: type, try makeDestroyer(&runtime, destroyers, tag: 1))
		_ = try runtime.makeInstance(of: type)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func aDestroyerAugmentedAfterObjectsRunsForTheLiveOnesOnceDropped(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try composedClass(&runtime, "A")
		let made = try runtime.makeInstance(of: type)
		let root = runtime.heap.addPermanentRoot(made)
		try runtime.augmentSubmethod("DESTROY", to: type, try makeDestroyer(&runtime, destroyers, tag: 1))
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [])
		runtime.heap.removePermanentRoot(root)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	// An object that is dead but not yet collected when the destroyer comes.
	// The stress heap would collect it first, so the mode is exact.
	@Test
	func aDestroyerAugmentedAfterAnObjectWasDroppedRunsForIt() throws {
		var runtime = try makeVMRuntime(.exact)
		let destroyers = installDestroyers(&runtime)
		let type = try composedClass(&runtime, "A")
		let code = try makeDestroyer(&runtime, destroyers, tag: 1)
		_ = try runtime.makeInstance(of: type)
		try runtime.augmentSubmethod("DESTROY", to: type, code)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	// MARK: Mixins

	@Test(arguments: HeapMode.allCases, [true, false])
	func aMixinThatChangesAPlainObjectWakesItsType(mode: HeapMode, inPlace: Bool) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let plain = try composedClass(&runtime, "Plain")
		let mixin = try destroyingMixin(&runtime, destroyers, plain, tag: 5)
		let made = try runtime.makeInstance(of: plain)
		let root = runtime.heap.addPermanentRoot(made)
		_ = try runtime.applyMixin(made, type: mixin, inPlace: inPlace)
		runtime.heap.removePermanentRoot(root)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [5])
	}

	@Test(arguments: HeapMode.allCases, ["Int", "Str", "Num"])
	func aRoleWithADestroyerMixedIntoAValueRunsForTheNewObject(mode: HeapMode, kind: String) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let subject: Value
		let base: TypeID
		switch kind {
		case "Int":
			subject = .int(5)
			base = .int
		case "Str":
			subject = keepValue(&runtime, runtime.heap.makeStr("text"))
			base = .str
		default:
			subject = .num(1.5)
			base = .num
		}
		let mixin = try destroyingMixin(&runtime, destroyers, base, tag: 5)
		_ = try runtime.applyMixin(subject, type: mixin, inPlace: false)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [5])
	}

	@Test(arguments: HeapMode.allCases)
	func aRoleWithADestroyerDoneByAnArrayRunsForIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let mixin = try destroyingMixin(&runtime, destroyers, .array, tag: 5)
		let array = runtime.makeArray()
		let root = runtime.heap.addPermanentRoot(array)
		_ = try runtime.applyMixin(array, type: mixin, inPlace: true)
		runtime.heap.removePermanentRoot(root)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [5])
	}

	@Test(arguments: HeapMode.allCases)
	func aRoleWithADestroyerMixedIntoCodeRunsForTheCopy(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let closure = try intThunk(&runtime, 1)
		let base = runtime.heap.typeID(of: closure)
		let mixin = try destroyingMixin(&runtime, destroyers, base, tag: 5)
		_ = try runtime.applyMixin(closure, type: mixin, inPlace: false)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [5])
	}

	// MARK: Built-in parents

	@Test(arguments: HeapMode.allCases, destroyedParents)
	func anObjectOfAClassDerivedFromABuiltInTypeIsFinalized(mode: HeapMode, form: DestroyedParentCase) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "C", parents: [form.parent], tag: 1)
		_ = try runtime.makeInstance(of: type)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases, destroyedParents)
	func anObjectWithAnAttributeIsFinalizedToo(mode: HeapMode, form: DestroyedParentCase) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "C", parents: [form.parent], tag: 1, attributes: ["x"])
		_ = try runtime.makeInstance(of: type)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases, DirectAllocation.allCases)
	func anObjectAllocatedByItsTypeAloneIsFinalized(mode: HeapMode, way: DirectAllocation) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "C", parents: [way == .list ? .array : .hash], tag: 1)
		switch way {
		case .list:
			_ = runtime.makeEmptyList(type: type)
		case .hash:
			_ = runtime.makeHash(type: type)
		case .objectHash:
			_ = runtime.makeObjectHash(type: type)
		}
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases, ["CREATE", "bless"])
	func theFirstObjectMadeByCreateOrBlessIsFinalized(mode: HeapMode, method: String) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		let invocant = typeValue(&runtime, type)
		let symbol = runtime.symbols.intern(method)
		_ = try runtime.callMethod(symbol, on: invocant, [])
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	// MARK: Snapshots

	@Test(arguments: HeapMode.allCases)
	func aClassThatHadAnObjectBeforeTheSnapshotStillFinalizes(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let sourceDestroyers = installDestroyers(&source)
		let baseline = source.captureBaseline()
		let type = try declareDestroyable(&source, sourceDestroyers, "A", tag: 1)
		_ = try source.makeInstance(of: type)
		try finalizeAll(&source)
		source.heap.collect()
		let snapshot = try source.captureSnapshot(baseline: baseline)

		var copy = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&copy)
		let copyBaseline = copy.captureBaseline()
		try copy.adopt(snapshot, baseline: copyBaseline)
		_ = try copy.makeInstance(of: type)
		try finalizeAll(&copy)
		#expect(destroyers.log.tags == [1])
	}

	// MARK: Stub classes

	@Test(arguments: HeapMode.allCases)
	func aStubWithADestroyerCompletedWithABuiltInParentFinalizes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let stub = try runtime.declareClassStub(name: "A")
		try runtime.addSubmethod("DESTROY", to: stub, try makeDestroyer(&runtime, destroyers, tag: 1))
		try runtime.completeClass(stub, parents: [.array])
		runtime.composeClass(stub)
		_ = runtime.makeEmptyList(type: stub)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	// MARK: Late attributes

	@Test(arguments: HeapMode.allCases)
	func anAttributeIsLateOnlyOnceAnObjectOfTheClassOrAnHeirMayExist(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try composedClass(&runtime, "Parent")
		let child = try composedClass(&runtime, "Child", [parent])
		let first = try publicScalar(&runtime, "a", in: parent)
		let lateBefore = runtime.types.hasLateAttributes
		#expect(!lateBefore)
		let made = try runtime.makeInstance(of: child)
		let object = keepValue(&runtime, made)
		let second = try publicScalar(&runtime, "b", in: parent)
		let lateAfter = runtime.types.hasLateAttributes
		#expect(lateAfter)
		try attributeWrite(&runtime, object, parent, first, .int(1))
		try attributeWrite(&runtime, object, parent, second, .int(2))
		let ofFirst = try attributeRead(&runtime, object, parent, first)
		let ofSecond = try attributeRead(&runtime, object, parent, second)
		#expect(ofFirst == .int(1))
		#expect(ofSecond == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func anObjectOfAMixinMakesAttributesOfItsBaseLate(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let base = try composedClass(&runtime, "Base")
		let mixin = try destroyingMixin(&runtime, destroyers, base, tag: 1)
		let made = try runtime.makeInstance(of: mixin)
		let object = keepValue(&runtime, made)
		let x = try publicScalar(&runtime, "x", in: base)
		let late = runtime.types.hasLateAttributes
		#expect(late)
		try attributeWrite(&runtime, object, base, x, .int(3))
		let read = try attributeRead(&runtime, object, base, x)
		#expect(read == .int(3))
	}

	@Test(arguments: HeapMode.allCases)
	func anAttributeAddedAfterASnapshotReachesTheChildThatHadAnObject(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		let parent = try composedClass(&source, "Parent")
		let child = try composedClass(&source, "Child", [parent])
		let object = try madeInstance(&source, child)
		let snapshot = try source.captureSnapshot(baseline: baseline)

		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		try copy.adopt(snapshot, baseline: copyBaseline)
		let x = try publicScalar(&copy, "x", in: parent)
		let late = copy.types.hasLateAttributes
		#expect(late)
		try attributeWrite(&copy, object, parent, x, .int(4))
		let read = try attributeRead(&copy, object, parent, x)
		#expect(read == .int(4))
	}

	// Thousands of classes with attributes and objects: the answer to whether
	// a class may have instances must not scan the classes. The mode is exact
	// because collecting at every allocation would take too long.
	@Test
	func thousandsOfClassesTakeAttributes() throws {
		var runtime = try makeVMRuntime(.exact)
		let root = try composedClass(&runtime, "Root")
		for number in 0..<6000 {
			let type = try runtime.declareClass(name: "C\(number)", parents: [root])
			let index = runtime.declareAttribute(AttributeDeclaration(name: "x", isPublic: true), in: type)
			#expect(index == 0)
			runtime.composeClass(type)
			if number % 1000 == 0 {
				_ = try runtime.makeInstance(of: type)
			}
		}
		let late = runtime.types.hasLateAttributes
		#expect(!late)
	}

	// MARK: A `Failure` of `BUILD` or `TWEAK`

	@Test(arguments: HeapMode.allCases, BuildResult.allCases)
	func onlyAFailureInstanceOfBuildOrTweakEndsTheConstruction(mode: HeapMode, given: BuildResult) throws {
		for name in ["BUILD", "TWEAK"] {
			var runtime = try makeVMRuntime(mode)
			let recorder = TagRecorder()
			let logger = installTagRecorder(&runtime, recorder)
			let exception = keepValue(&runtime, runtime.makeException(.divideByZero, message: "broken"))
			let failure = keepValue(&runtime, runtime.makeFailure(exception))
			let value: Value
			switch given {
			case .number:
				value = .int(42)
			case .nilType:
				value = typeValue(&runtime, .nilType)
			case .failureType:
				value = typeValue(&runtime, .failure)
			case .failure:
				value = failure
			case .containedFailure:
				value = keepValue(&runtime, try makeContainer(&runtime, holding: failure))
			}
			let parent = try runtime.declareClass(name: "Parent")
			try runtime.addSubmethod(name, to: parent, try returningMethod(&runtime, parent, value))
			runtime.composeClass(parent)
			let child = try runtime.declareClass(name: "Child", parents: [parent])
			try runtime.addSubmethod(name, to: child, try tagMethod(&runtime, child, 1, logger: logger))
			runtime.composeClass(child)
			let object = try madeInstance(&runtime, child)
			let isFailure = runtime.isFailure(object)
			let type = runtime.heap.typeID(of: object)
			if given.endsTheConstruction {
				#expect(isFailure, "\(name)")
				#expect(recorder.tags.isEmpty, "\(name)")
			} else {
				#expect(!isFailure, "\(name)")
				#expect(type == child, "\(name)")
				#expect(recorder.tags == [1], "\(name)")
			}
		}
	}
}
