// Tests of attributes added to a class that may already have instances: new
// objects take them like any other, an object made before grows when the
// attribute is first asked for, and nothing it held moves. Subclasses,
// several parents, mixins, clones, exceptions and snapshots.
//
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

// A role with one body that does nothing.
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

// The class of a mixin of one role that brings one public attribute, `extra`.
private func mixinWithAttribute(_ runtime: inout Runtime, _ base: TypeID) throws -> TypeID {
	let role = try emptyRole(&runtime, "R")
	let mixin = try runtime.mixinType(base: base, roles: [role])
	_ = try runtime.beginComposition(of: role, into: mixin)
	_ = try runtime.declareRoleAttribute(AttributeDeclaration(name: "extra", isPublic: true), from: role, in: mixin)
	runtime.composeClass(mixin)
	return mixin
}

@Suite("Types changed after their declaration: attributes")
struct LateAttributeTests {
	@Test(arguments: HeapMode.allCases)
	func anObjectMadeAfterwardsTakesTheAttributeAndItsDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try runtime.declareClass(name: "Point")
		let x = try publicScalar(&runtime, "x", in: point)
		runtime.composeClass(point)
		_ = try madeInstance(&runtime, point)
		let before = runtime.types.hasLateAttributes
		let y = try publicScalar(&runtime, "y", in: point)
		try runtime.setAttributeDefault(try intThunk(&runtime, 7), forAttribute: y, of: point)
		let late = runtime.types.hasLateAttributes
		let plain = try madeInstance(&runtime, point)
		let given = try madeInstance(&runtime, point, [("x", .int(1)), ("y", .int(2))])
		let plainValue = try attributeRead(&runtime, plain, point, y)
		let givenX = try attributeRead(&runtime, given, point, x)
		let givenY = try attributeRead(&runtime, given, point, y)
		#expect(!before)
		#expect(late)
		#expect(plainValue == .int(7))
		#expect(givenX == .int(1))
		#expect(givenY == .int(2))
	}

	@Test func anAttributeAddedBeforeTheLayoutIsNeededIsNoLateOne() throws {
		var runtime = try makeVMRuntime(.plain)
		let point = try composedClass(&runtime, "Point")
		_ = try publicScalar(&runtime, "x", in: point)
		let late = runtime.types.hasLateAttributes
		#expect(!late)
	}

	@Test(arguments: HeapMode.allCases)
	func anObjectMadeBeforeGrowsWhenTheAttributeIsAskedFor(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try runtime.declareClass(name: "Point")
		let x = try publicScalar(&runtime, "x", in: point)
		runtime.composeClass(point)
		let object = try madeInstance(&runtime, point, [("x", .int(5))])
		let y = try publicScalar(&runtime, "y", in: point)
		try runtime.setAttributeDefault(try intThunk(&runtime, 7), forAttribute: y, of: point)
		let slotOfX = runtime.types.slot(ofAttribute: x, declaredBy: point, in: point)
		let slotOfY = runtime.types.slot(ofAttribute: y, declaredBy: point, in: point)
		let isSet = try runtime.isAttributeSet(of: object, declaredBy: point, index: y)
		let empty = try attributeRead(&runtime, object, point, y)
		let any = typeValue(&runtime, .any)
		try attributeWrite(&runtime, object, point, y, .int(9))
		runtime.heap.collect()
		let written = try attributeRead(&runtime, object, point, y)
		let kept = try attributeRead(&runtime, object, point, x)
		let typeName = runtime.typeName(of: object)
		#expect(slotOfX == 0)
		#expect(slotOfY == 1)
		#expect(!isSet)
		// The default value is not computed backwards.
		#expect(empty == any)
		#expect(written == .int(9))
		#expect(kept == .int(5))
		#expect(typeName == "Point")
	}

	@Test(arguments: HeapMode.allCases)
	func thePublicAttributesOfAnObjectMadeBeforeListTheNewOneEmpty(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try runtime.declareClass(name: "Point")
		_ = try publicScalar(&runtime, "x", in: point)
		runtime.composeClass(point)
		let object = try madeInstance(&runtime, point, [("x", .int(5))])
		_ = try publicScalar(&runtime, "y", in: point)
		let listed = runtime.publicAttributes(of: object)
		let any = typeValue(&runtime, .any)
		#expect(listed.map { $0.name } == ["x", "y"])
		#expect(listed.map { $0.value } == [.int(5), any])
	}

	@Test(arguments: HeapMode.allCases)
	func theOldSlotsOfASubclassObjectStayWhereTheyWere(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try runtime.declareClass(name: "A")
		let a = try publicScalar(&runtime, "a", in: parent)
		runtime.composeClass(parent)
		let child = try runtime.declareClass(name: "B", parents: [parent])
		let b = try publicScalar(&runtime, "b", in: child)
		runtime.composeClass(child)
		let object = try madeInstance(&runtime, child, [("a", .int(1)), ("b", .int(2))])
		let c = try publicScalar(&runtime, "c", in: parent)
		let slotOfB = runtime.types.slot(ofAttribute: b, declaredBy: child, in: child)
		let slotOfC = runtime.types.slot(ofAttribute: c, declaredBy: parent, in: child)
		try attributeWrite(&runtime, object, parent, c, .int(3))
		let ofA = try attributeRead(&runtime, object, parent, a)
		let ofB = try attributeRead(&runtime, object, child, b)
		let ofC = try attributeRead(&runtime, object, parent, c)
		let fresh = try madeInstance(&runtime, child, [("a", .int(4)), ("b", .int(5)), ("c", .int(6))])
		let freshB = try attributeRead(&runtime, fresh, child, b)
		let freshC = try attributeRead(&runtime, fresh, parent, c)
		#expect(slotOfB == 1)
		#expect(slotOfC == 2)
		#expect(ofA == .int(1))
		#expect(ofB == .int(2))
		#expect(ofC == .int(3))
		#expect(freshB == .int(5))
		#expect(freshC == .int(6))
	}

	@Test(arguments: HeapMode.allCases)
	func attributesAddedToTwoParentsKeepEveryOtherSlot(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try runtime.declareClass(name: "A")
		let a = try publicScalar(&runtime, "a", in: first)
		runtime.composeClass(first)
		let second = try runtime.declareClass(name: "B")
		let b = try publicScalar(&runtime, "b", in: second)
		runtime.composeClass(second)
		let both = try runtime.declareClass(name: "C", parents: [first, second])
		let c = try publicScalar(&runtime, "c", in: both)
		runtime.composeClass(both)
		let object = try madeInstance(&runtime, both, [("a", .int(1)), ("b", .int(2)), ("c", .int(3))])
		let laterInSecond = try publicScalar(&runtime, "d", in: second)
		let laterInFirst = try publicScalar(&runtime, "e", in: first)
		let slotOfD = runtime.types.slot(ofAttribute: laterInSecond, declaredBy: second, in: both)
		let slotOfE = runtime.types.slot(ofAttribute: laterInFirst, declaredBy: first, in: both)
		try attributeWrite(&runtime, object, first, laterInFirst, .int(5))
		try attributeWrite(&runtime, object, second, laterInSecond, .int(4))
		let ofA = try attributeRead(&runtime, object, first, a)
		let ofB = try attributeRead(&runtime, object, second, b)
		let ofC = try attributeRead(&runtime, object, both, c)
		let ofD = try attributeRead(&runtime, object, second, laterInSecond)
		let ofE = try attributeRead(&runtime, object, first, laterInFirst)
		#expect(slotOfD == 3)
		#expect(slotOfE == 4)
		#expect([ofA, ofB, ofC, ofD, ofE] == [.int(1), .int(2), .int(3), .int(4), .int(5)])
	}

	@Test(arguments: HeapMode.allCases)
	func aCloneOfAnObjectMadeBeforeHasItsValuesAndCanGrow(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try runtime.declareClass(name: "Point")
		let x = try publicScalar(&runtime, "x", in: point)
		runtime.composeClass(point)
		let object = try madeInstance(&runtime, point, [("x", .int(5))])
		let y = try publicScalar(&runtime, "y", in: point)
		let untouched = keepValue(&runtime, try runtime.clone(object))
		try attributeWrite(&runtime, object, point, y, .int(6))
		let grown = keepValue(&runtime, try runtime.clone(object))
		try attributeWrite(&runtime, untouched, point, y, .int(7))
		let ofUntouchedX = try attributeRead(&runtime, untouched, point, x)
		let ofUntouchedY = try attributeRead(&runtime, untouched, point, y)
		let ofGrownX = try attributeRead(&runtime, grown, point, x)
		let ofGrownY = try attributeRead(&runtime, grown, point, y)
		let ofOriginalY = try attributeRead(&runtime, object, point, y)
		#expect(ofUntouchedX == .int(5))
		#expect(ofUntouchedY == .int(7))
		#expect(ofGrownX == .int(5))
		#expect(ofGrownY == .int(6))
		#expect(ofOriginalY == .int(6))
	}

	@Test(arguments: [false, true])
	func aMixinAfterALateAttributeCarriesEveryValueOver(inPlace: Bool) throws {
		for mode in HeapMode.allCases {
			var runtime = try makeVMRuntime(mode)
			let point = try runtime.declareClass(name: "Point")
			let x = try publicScalar(&runtime, "x", in: point)
			runtime.composeClass(point)
			// One made before the attribute, one after.
			let old = try madeInstance(&runtime, point, [("x", .int(1))])
			let y = try publicScalar(&runtime, "y", in: point)
			let young = try madeInstance(&runtime, point, [("x", .int(2)), ("y", .int(3))])
			let mixin = try mixinWithAttribute(&runtime, point)
			let stays = runtime.types.slotsStayInPlace(from: point, to: mixin)
			let found = runtime.types.attributeIndex(named: "extra", sigil: .scalar, in: mixin)
			let extra = try #require(found)
			let oldMixed = keepValue(&runtime, try runtime.applyMixin(old, type: mixin, inPlace: inPlace))
			let youngMixed = keepValue(&runtime, try runtime.applyMixin(young, type: mixin, inPlace: inPlace))
			try attributeWrite(&runtime, oldMixed, mixin, extra, .int(10))
			try attributeWrite(&runtime, youngMixed, mixin, extra, .int(20))
			try attributeWrite(&runtime, oldMixed, point, y, .int(4))
			runtime.heap.collect()
			let ofOld = [
				try attributeRead(&runtime, oldMixed, point, x), try attributeRead(&runtime, oldMixed, point, y),
				try attributeRead(&runtime, oldMixed, mixin, extra),
			]
			let ofYoung = [
				try attributeRead(&runtime, youngMixed, point, x), try attributeRead(&runtime, youngMixed, point, y),
				try attributeRead(&runtime, youngMixed, mixin, extra),
			]
			let sameObject = oldMixed == old
			#expect(!stays, "\(mode)")
			#expect(sameObject == inPlace, "\(mode)")
			#expect(ofOld == [.int(1), .int(4), .int(10)], "\(mode)")
			#expect(ofYoung == [.int(2), .int(3), .int(20)], "\(mode)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func anExceptionMadeBeforeHasNoRoomForTheAttribute(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "E", [.exception])
		let made = try runtime.makeInstance(of: type)
		let object = keepValue(&runtime, made)
		let y = try publicScalar(&runtime, "y", in: type)
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			_ = try inner.attributeValue(of: object, declaredBy: type, index: y)
		}
		#expect(fault?.typeName == "X::AdHoc")
		#expect(fault?.message.contains("was made before an attribute was added to its class") == true)
		let fresh = try runtime.makeInstance(of: type)
		let other = keepValue(&runtime, fresh)
		try attributeWrite(&runtime, other, type, y, .int(1))
		let value = try attributeRead(&runtime, other, type, y)
		#expect(value == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func aSnapshotKeepsTheLateSlots(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		let point = try source.declareClass(name: "Point")
		let x = try publicScalar(&source, "x", in: point)
		source.composeClass(point)
		let old = try madeInstance(&source, point, [("x", .int(5))])
		let y = try publicScalar(&source, "y", in: point)
		let young = try madeInstance(&source, point, [("x", .int(6)), ("y", .int(7))])
		let snapshot = try source.captureSnapshot(baseline: baseline)
		let encoded = source.encodeSnapshot(snapshot)
		let bytes = try #require(encoded, "the snapshot has a written form")

		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		let decoded = decodeBytes(bytes, by: copy, baseline: copyBaseline)
		let image = try #require(decoded, "the bytes are a snapshot")
		try copy.adopt(image, baseline: copyBaseline)
		copy.heap.collect()
		let late = copy.types.hasLateAttributes
		let slotOfY = copy.types.slot(ofAttribute: y, declaredBy: point, in: point)
		let ofYoungY = try attributeRead(&copy, young, point, y)
		let ofOldX = try attributeRead(&copy, old, point, x)
		try attributeWrite(&copy, old, point, y, .int(8))
		let ofOldY = try attributeRead(&copy, old, point, y)
		// The numbering of late attributes goes on behind those read.
		let z = try publicScalar(&copy, "z", in: point)
		let slotOfZ = copy.types.slot(ofAttribute: z, declaredBy: point, in: point)
		#expect(late)
		#expect(slotOfY == 1)
		#expect(ofYoungY == .int(7))
		#expect(ofOldX == .int(5))
		#expect(ofOldY == .int(8))
		#expect(slotOfZ == 2)
	}

	// MARK: The code of construction added late

	@Test(arguments: HeapMode.allCases)
	func buildAndTweakAddedAfterTheFirstObjectRunFromThenOn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let recorder = TagRecorder()
		let logger = installTagRecorder(&runtime, recorder)
		let point = try composedClass(&runtime, "Point")
		_ = try madeInstance(&runtime, point)
		let before = recorder.tags
		try runtime.augmentSubmethod("BUILD", to: point, try tagMethod(&runtime, point, 1, logger: logger))
		try runtime.augmentSubmethod("TWEAK", to: point, try tagMethod(&runtime, point, 2, logger: logger))
		_ = try madeInstance(&runtime, point)
		let kinds = runtime.constructionPlan(of: point).map { $0.kind }
		#expect(before.isEmpty)
		#expect(recorder.tags == [1, 2])
		#expect(kinds == [.build, .tweak])
	}

	@Test(arguments: HeapMode.allCases)
	func destroyAddedLateEndsTheObjectsMadeBefore(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let point = try composedClass(&runtime, "Point")
		let made = try runtime.makeInstance(of: point)
		let root = runtime.heap.addPermanentRoot(made)
		let destroyer = try makeDestroyer(&runtime, destroyers, tag: 1)
		try runtime.augmentSubmethod("DESTROY", to: point, destroyer)
		runtime.heap.removePermanentRoot(root)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}
}
