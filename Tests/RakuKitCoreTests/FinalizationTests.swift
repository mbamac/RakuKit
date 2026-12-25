// Tests of `DESTROY` and the queue of finalization: which objects a collection
// queues, that each is finalized once and freed afterwards, the order of the
// destroyers along the linearization, classes that get their destroyer late,
// through a role or a mixin, clones, and collections inside a destroyer.
//
// Every test runs with the plain heap and with the stress heap, which
// collects before every allocation. Objects are made with `makeInstance`,
// which runs no code, so nothing empties the queue behind the back of a test.

import RakuKitCore
import Testing

// MARK: Support

/// What the destroyers of a test have done, and what they do besides.
final class DestroyLog: @unchecked Sendable {
	/// The tag of every destroyer called, in order.
	var tags: [Int64] = []
	var numbers: [Int64] = []
	var events: [String] = []
	/// Run by every destroyer, with the object and the tag.
	var action: ((inout Runtime, Value, Int64) throws(Raise) -> Void)?
}

/// The native function the destroyers of a test call, and its log.
struct Destroyers {
	var native: NativeID
	var log: DestroyLog
}

/// What a destroyer does after it has reported itself.
enum DestroyerEnd: CaseIterable, Sendable {
	case returns
	case exits
	case takes
	case nexts
	case lasts
	case warns
}

/// Registers the native function behind every destroyer of a test.
func installDestroyers(_ runtime: inout Runtime) -> Destroyers {
	let log = DestroyLog()
	let native = runtime.registerRoutine("test:destroyed") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
		let object = arguments[0]
		let tag = arguments[1].intValue
		log.tags.append(tag)
		if let action = log.action {
			try action(&inner, object, tag)
		}
		return .int(0)
	}
	return Destroyers(native: native, log: log)
}

/// The code of a `DESTROY` method that reports `tag` and then ends as said.
func makeDestroyer(
	_ runtime: inout Runtime,
	_ destroyers: Destroyers,
	tag: Int64,
	end: DestroyerEnd = .returns
) throws -> Value {
	var builder = CodeBuilder(name: "destroyer \(tag)", parameterCount: 1)
	builder.closureType = .method
	builder.declareParameter(0, name: "self", type: .any)
	let window = builder.newRegisters(2)
	builder.emit(.move, window, builder.parameter(0))
	builder.emitLoadInt(window.advanced(by: 1), tag)
	builder.emitCallNative(destroyers.native, window, argumentCount: 2)
	switch end {
	case .returns:
		break
	case .exits:
		let found = runtime.findRoutine("exit")
		let exit = try #require(found, "routine exit")
		builder.emitLoadInt(window, 3)
		builder.emitCallNative(exit, window, argumentCount: 1)
	case .takes:
		let found = runtime.findRoutine("take")
		let take = try #require(found, "routine take")
		builder.emitLoadInt(window, 99)
		builder.emitCallNative(take, window, argumentCount: 1)
	case .nexts, .lasts:
		let name = end == .nexts ? "next" : "last"
		let found = runtime.findRoutine(name)
		let jump = try #require(found, "routine \(name)")
		builder.emitCallNative(jump, window, argumentCount: 0)
	case .warns:
		let found = runtime.findRoutine("warn")
		let warn = try #require(found, "routine warn")
		let text = builder.constant(string: "a warning of a destroyer")
		builder.emit(.loadConst, window, text)
		builder.emitCallNative(warn, window, argumentCount: 1)
	}
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

/// A composed class with public attributes; with `tag` it declares a
/// `DESTROY`, a submethod or a method.
func declareDestroyable(
	_ runtime: inout Runtime,
	_ destroyers: Destroyers,
	_ name: String,
	parents: [TypeID] = [],
	tag: Int64? = nil,
	asSubmethod: Bool = true,
	end: DestroyerEnd = .returns,
	attributes: [String] = []
) throws -> TypeID {
	let type = try runtime.declareClass(name: name, parents: parents)
	for attribute in attributes {
		runtime.declareAttribute(AttributeDeclaration(name: attribute, isPublic: true), in: type)
	}
	if let tag {
		let code = try makeDestroyer(&runtime, destroyers, tag: tag, end: end)
		if asSubmethod {
			try runtime.addSubmethod("DESTROY", to: type, code)
		} else {
			try runtime.addCodeMethod("DESTROY", to: type, code)
		}
	}
	runtime.composeClass(type)
	return type
}

/// Stores a value in an attribute of an object that may be reached by
/// nothing else.
func setAttribute(_ runtime: inout Runtime, _ object: Value, _ owner: TypeID, _ index: Int, to value: Value) throws {
	let root = runtime.heap.addPermanentRoot(object)
	let valueRoot = runtime.heap.addPermanentRoot(value)
	let target = try runtime.attribute(of: object, declaredBy: owner, index: index)
	try runtime.assign(value, to: target)
	runtime.heap.removePermanentRoot(valueRoot)
	runtime.heap.removePermanentRoot(root)
}

/// Collects and empties the queue.
func finalizeAll(_ runtime: inout Runtime) throws {
	runtime.heap.collect()
	try runtime.runPendingDestroyers()
}

// A role with one body that does nothing.
private func declareEmptyRole(_ runtime: inout Runtime, _ name: String) throws -> TypeID {
	let role = runtime.declareRole(name: name)
	var builder = CodeBuilder(name: "role body", parameterCount: 1)
	builder.declareParameter(0, name: "$class", type: .any)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 0)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	let body = makeRootedClosure(&runtime, of: code.ref)
	try runtime.addRoleCandidate(body, to: role)
	return role
}

// A `BUILD` submethod that takes the invocant and named arguments, and dies.
private func makeFailingBuild(_ runtime: inout Runtime) throws -> Value {
	let die = try dieRoutine(&runtime)
	var builder = CodeBuilder(name: "BUILD", parameterCount: 1)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.ignoresUnexpectedNamed = true
	builder.declareParameter(0, name: "self", type: .any)
	let text = builder.constant(string: "no")
	let window = builder.newRegister()
	builder.emit(.loadConst, window, text)
	builder.emitCallNative(die, window, argumentCount: 1)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A class made by mixing a role into `base`; with `tag` the role brings a
// `DESTROY` submethod.
private func makeMixin(
	_ runtime: inout Runtime,
	_ destroyers: Destroyers,
	base: TypeID,
	role: String,
	tag: Int64? = nil
) throws -> TypeID {
	let roleType = try declareEmptyRole(&runtime, role)
	let mixin = try runtime.mixinType(base: base, roles: [roleType])
	_ = try runtime.beginComposition(of: roleType, into: mixin)
	if let tag {
		let code = try makeDestroyer(&runtime, destroyers, tag: tag)
		try runtime.addSubmethod("DESTROY", to: mixin, code)
	}
	runtime.composeClass(mixin)
	return mixin
}

@Suite("Finalization")
struct FinalizationTests {
	// MARK: Queueing

	@Test(arguments: HeapMode.allCases)
	func aDroppedObjectIsKeptFinalizedOnceAndThenFreed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1, attributes: ["text"])
		let object = try runtime.makeInstance(of: type)
		let text = runtime.heap.makeStr("still here")
		try setAttribute(&runtime, object, type, 0, to: text)
		let ref = object.ref
		let log = destroyers.log
		log.action = { (inner: inout Runtime, me: Value, _: Int64) throws(Raise) -> Void in
			let content = try inner.attributeValue(of: me, declaredBy: type, index: 0)
			log.events.append(inner.heap.string(of: inner.heap.decont(content)))
			log.events.append(inner.isDestroyed(me) ? "destroyed" : "not destroyed")
		}
		runtime.heap.collect()
		let pending = runtime.pendingDestroyCount
		let queued = runtime.queuedForDestroyTotal
		let alive = runtime.heap.isLiveObject(ref)
		let before = runtime.isDestroyed(object)
		#expect(pending == 1)
		#expect(queued == 1)
		#expect(alive)
		#expect(!before)
		#expect(log.tags == [])
		// Another collection does not queue it again.
		runtime.heap.collect()
		let stillPending = runtime.pendingDestroyCount
		let stillQueued = runtime.queuedForDestroyTotal
		#expect(stillPending == 1)
		#expect(stillQueued == 1)
		try runtime.runPendingDestroyers()
		let after = runtime.pendingDestroyCount
		let destroyed = runtime.destroyedObjectTotal
		let flagged = runtime.isDestroyed(object)
		#expect(log.tags == [1])
		#expect(log.events == ["still here", "destroyed"])
		#expect(after == 0)
		#expect(destroyed == 1)
		#expect(flagged)
		runtime.heap.collect()
		let freed = !runtime.heap.isLiveObject(ref)
		#expect(freed)
		try finalizeAll(&runtime)
		#expect(log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func liveObjectsAndObjectsWithoutDestroyerAreNotQueued(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		let plain = try declareDestroyable(&runtime, destroyers, "Plain")
		let flags = [runtime.types.hasDestroyer(type), runtime.types.hasDestroyer(plain)]
		#expect(flags == [true, false])
		let made = try runtime.makeInstance(of: type)
		let kept = keepValue(&runtime, made)
		_ = try runtime.makeInstance(of: plain)
		try finalizeAll(&runtime)
		let queued = runtime.queuedForDestroyTotal
		let alive = runtime.heap.isLiveObject(kept.ref)
		let destroyed = runtime.isDestroyed(kept)
		let typeObjectDestroyed = runtime.isDestroyed(.int(1))
		#expect(queued == 0)
		#expect(alive)
		#expect(!destroyed)
		#expect(!typeObjectDestroyed)
		#expect(destroyers.log.tags == [])
	}

	@Test(arguments: HeapMode.allCases)
	func anObjectItsDestroyerKeepsLivesAndIsNotFinalizedAgain(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		var roots: [RootIndex] = []
		destroyers.log.action = { (inner: inout Runtime, me: Value, _: Int64) throws(Raise) -> Void in
			roots.append(inner.heap.addPermanentRoot(me))
		}
		let object = try runtime.makeInstance(of: type)
		let ref = object.ref
		try finalizeAll(&runtime)
		try finalizeAll(&runtime)
		let alive = runtime.heap.isLiveObject(ref)
		#expect(alive)
		#expect(roots.count == 1)
		runtime.heap.removePermanentRoot(try #require(roots.first))
		try finalizeAll(&runtime)
		let freed = !runtime.heap.isLiveObject(ref)
		let queued = runtime.queuedForDestroyTotal
		#expect(freed)
		#expect(queued == 1)
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func aCycleAndAChainOfDeadObjectsAreQueuedByOneCollection(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "Node", tag: 1, attributes: ["next", "id"])
		// A cycle 0 -> 1 -> 2 -> 0 and a chain 3 -> 4 -> 5.
		var roots: [RootIndex] = []
		var objects: [Value] = []
		for index in 0..<6 {
			let object = try runtime.makeInstance(of: type)
			roots.append(runtime.heap.addPermanentRoot(object))
			objects.append(object)
			try setAttribute(&runtime, object, type, 1, to: .int(Int64(index)))
		}
		for (from, to) in [(0, 1), (1, 2), (2, 0), (3, 4), (4, 5)] {
			try setAttribute(&runtime, objects[from], type, 0, to: objects[to])
		}
		let log = destroyers.log
		log.action = { (inner: inout Runtime, me: Value, _: Int64) throws(Raise) -> Void in
			let id = try inner.attributeValue(of: me, declaredBy: type, index: 1)
			log.numbers.append(inner.heap.decont(id).intValue)
		}
		for root in roots {
			runtime.heap.removePermanentRoot(root)
		}
		runtime.heap.collect()
		let pending = runtime.pendingDestroyCount
		#expect(pending == 6)
		try runtime.runPendingDestroyers()
		#expect(log.numbers.sorted() == [0, 1, 2, 3, 4, 5])
		runtime.heap.collect()
		let freed = objects.filter { !runtime.heap.isLiveObject($0.ref) }.count
		#expect(freed == 6)
	}

	@Test(arguments: HeapMode.allCases)
	func aLargeObjectIsFinalizedAndFreed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let attributes = (0..<1100).map { "a\($0)" }
		let type = try declareDestroyable(&runtime, destroyers, "Big", tag: 1, attributes: attributes)
		let object = try runtime.makeInstance(of: type)
		try setAttribute(&runtime, object, type, 1099, to: .int(7))
		let log = destroyers.log
		log.action = { (inner: inout Runtime, me: Value, _: Int64) throws(Raise) -> Void in
			let last = try inner.attributeValue(of: me, declaredBy: type, index: 1099)
			log.numbers.append(inner.heap.decont(last).intValue)
		}
		let ref = object.ref
		runtime.heap.collect()
		let pending = runtime.pendingDestroyCount
		#expect(pending == 1)
		try runtime.runPendingDestroyers()
		#expect(log.numbers == [7])
		runtime.heap.collect()
		let freed = !runtime.heap.isLiveObject(ref)
		#expect(freed)
	}

	// MARK: Order

	@Test(arguments: HeapMode.allCases)
	func submethodsRunFromTheMostDerivedClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let parent = try declareDestroyable(&runtime, destroyers, "Parent", tag: 1)
		let child = try declareDestroyable(&runtime, destroyers, "Child", parents: [parent], tag: 2)
		_ = try runtime.makeInstance(of: child)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [2, 1])
		let destroyed = runtime.destroyedObjectTotal
		#expect(destroyed == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func anInheritedMethodIsCalledForEveryClassThatHasIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let parent = try declareDestroyable(&runtime, destroyers, "Parent", tag: 1, asSubmethod: false)
		let child = try declareDestroyable(&runtime, destroyers, "Child", parents: [parent])
		_ = try runtime.makeInstance(of: child)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1, 1])
	}

	@Test(arguments: HeapMode.allCases)
	func aSubmethodOfAParentRunsForAnObjectOfTheChild(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let parent = try declareDestroyable(&runtime, destroyers, "Parent", tag: 1)
		let child = try declareDestroyable(&runtime, destroyers, "Child", parents: [parent])
		_ = try runtime.makeInstance(of: child)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func aSubmethodOfARoleComposedIntoAClassRuns(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let role = try declareEmptyRole(&runtime, "R")
		let type = try runtime.declareClass(name: "A")
		_ = try runtime.beginComposition(of: role, into: type)
		let code = try makeDestroyer(&runtime, destroyers, tag: 4)
		try runtime.addSubmethod("DESTROY", to: type, code)
		runtime.composeClass(type)
		_ = try runtime.makeInstance(of: type)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [4])
	}

	// MARK: Destroyers added late

	@Test(arguments: HeapMode.allCases, [true, false])
	func aDestroyerAddedToABaseAfterItsSubclassWasMadeApplies(mode: HeapMode, asSubmethod: Bool) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let base = try declareDestroyable(&runtime, destroyers, "Base")
		let sub = try declareDestroyable(&runtime, destroyers, "Sub", parents: [base])
		let other = try declareDestroyable(&runtime, destroyers, "Other")
		let first = try runtime.makeInstance(of: base)
		let firstRoot = runtime.heap.addPermanentRoot(first)
		let second = try runtime.makeInstance(of: sub)
		let secondRoot = runtime.heap.addPermanentRoot(second)
		let before = [runtime.types.hasDestroyer(base), runtime.types.hasDestroyer(sub)]
		#expect(before == [false, false])
		let code = try makeDestroyer(&runtime, destroyers, tag: 1)
		if asSubmethod {
			try runtime.addSubmethod("DESTROY", to: base, code)
		} else {
			try runtime.addCodeMethod("DESTROY", to: base, code)
		}
		let after = [runtime.types.hasDestroyer(base), runtime.types.hasDestroyer(sub), runtime.types.hasDestroyer(other)]
		#expect(after == [true, true, false])
		// A subclass made afterwards takes it too.
		let later = try declareDestroyable(&runtime, destroyers, "Later", parents: [sub])
		let laterHas = runtime.types.hasDestroyer(later)
		#expect(laterHas)
		runtime.heap.removePermanentRoot(firstRoot)
		runtime.heap.removePermanentRoot(secondRoot)
		try finalizeAll(&runtime)
		let destroyed = runtime.destroyedObjectTotal
		#expect(destroyed == 2)
		// A method is inherited, so the object of the subclass gets it for
		// both classes.
		#expect(destroyers.log.tags == (asSubmethod ? [1, 1] : [1, 1, 1]))
	}

	// MARK: Mixins and clones

	@Test(arguments: HeapMode.allCases, [true, false])
	func aMixinThatBringsADestroyerGivesItToTheObject(mode: HeapMode, inPlace: Bool) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let plain = try declareDestroyable(&runtime, destroyers, "Plain", attributes: ["x"])
		let mixin = try makeMixin(&runtime, destroyers, base: plain, role: "Ro", tag: 5)
		let object = try runtime.makeInstance(of: plain)
		let root = runtime.heap.addPermanentRoot(object)
		let mixed = try runtime.applyMixin(object, type: mixin, inPlace: inPlace)
		let same = mixed == object
		#expect(same == inPlace)
		runtime.heap.removePermanentRoot(root)
		try finalizeAll(&runtime)
		let destroyed = runtime.destroyedObjectTotal
		#expect(destroyed == 1)
		#expect(destroyers.log.tags == [5])
	}

	@Test(arguments: HeapMode.allCases)
	func aMixinOfAClassWithADestroyerKeepsItForOriginalAndCopy(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1, attributes: ["x"])
		let mixin = try makeMixin(&runtime, destroyers, base: type, role: "Ro")
		let object = try runtime.makeInstance(of: type)
		let root = runtime.heap.addPermanentRoot(object)
		_ = try runtime.applyMixin(object, type: mixin, inPlace: false)
		runtime.heap.removePermanentRoot(root)
		try finalizeAll(&runtime)
		let destroyed = runtime.destroyedObjectTotal
		#expect(destroyed == 2)
		#expect(destroyers.log.tags == [1, 1])
	}

	@Test(arguments: HeapMode.allCases)
	func aMixinWithItsOwnDestroyerRunsBeforeThatOfTheClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1, attributes: ["x"])
		let mixin = try makeMixin(&runtime, destroyers, base: type, role: "Ro", tag: 5)
		let object = try runtime.makeInstance(of: type)
		let root = runtime.heap.addPermanentRoot(object)
		_ = try runtime.applyMixin(object, type: mixin, inPlace: false)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [5, 1])
		destroyers.log.tags = []
		runtime.heap.removePermanentRoot(root)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func aCloneIsFinalizedOnItsOwn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1, attributes: ["x"])
		let object = try runtime.makeInstance(of: type)
		let root = runtime.heap.addPermanentRoot(object)
		let copy = try runtime.clone(object)
		let copyRoot = runtime.heap.addPermanentRoot(copy)
		runtime.heap.removePermanentRoot(root)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
		// The clone of an object already finalized is a new object.
		let again = try runtime.clone(copy)
		let destroyed = runtime.isDestroyed(again)
		#expect(!destroyed)
		runtime.heap.removePermanentRoot(copyRoot)
		try finalizeAll(&runtime)
		let total = runtime.destroyedObjectTotal
		#expect(total == 3)
	}

	@Test(arguments: HeapMode.allCases)
	func anObjectWhoseConstructionFailedIsFinalized(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try runtime.declareClass(name: "A")
		let destroyer = try makeDestroyer(&runtime, destroyers, tag: 1)
		try runtime.addSubmethod("DESTROY", to: type, destroyer)
		let build = try makeFailingBuild(&runtime)
		try runtime.addSubmethod("BUILD", to: type, build)
		runtime.composeClass(type)
		var message: String?
		do throws(Raise) {
			_ = try runtime.instantiate(type)
		} catch {
			message = runtime.takeFault()?.message
		}
		#expect(message == "no")
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	// MARK: Collections inside a destroyer

	@Test(arguments: HeapMode.allCases)
	func aDestroyerThatCollectsAndAllocatesIsNotEnteredAgain(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1, attributes: ["text"])
		let log = destroyers.log
		var made = 0
		log.action = { (inner: inout Runtime, _: Value, _: Int64) throws(Raise) -> Void in
			log.events.append("in")
			if made < 2 {
				made += 1
				_ = try inner.makeInstance(of: type)
			}
			try inner.collectAndDestroy()
			log.events.append("out")
		}
		_ = try runtime.makeInstance(of: type)
		_ = try runtime.makeInstance(of: type)
		try finalizeAll(&runtime)
		#expect(log.events == ["in", "out", "in", "out"])
		// What the destroyers left behind waits for the next time.
		runtime.heap.collect()
		let pending = runtime.pendingDestroyCount
		#expect(pending == 2)
		try runtime.runPendingDestroyers()
		let destroyed = runtime.destroyedObjectTotal
		#expect(destroyed == 4)
		#expect(log.events.count == 8)
	}

	// MARK: End of a runtime

	@Test(arguments: HeapMode.allCases)
	func aRuntimeThatEndsWithAWaitingObjectCallsNothingAndFreesPayloads(mode: HeapMode) throws {
		let tally = SnapshotTally()
		var log: DestroyLog?
		do {
			var runtime = try makeVMRuntime(mode)
			let destroyers = installDestroyers(&runtime)
			log = destroyers.log
			let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
			let kind = runtime.heap.registerPayloadKind(SnapshotTalliedPayload.self)
			// Every object of a class is made after the class was asked for its
			// slots, which is also when its destroyer starts to matter.
			_ = runtime.types.slotCount(of: type)
			_ = runtime.heap.allocateWithPayload(type: type, payload: SnapshotTalliedPayload(tally: tally, tag: 0), kind: kind)
			runtime.heap.collect()
			let pending = runtime.pendingDestroyCount
			#expect(pending == 1)
			#expect(tally.destroyed == 0)
		}
		#expect(log?.tags == [])
		#expect(tally.made == 1)
		#expect(tally.destroyed == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func thePayloadOfAFinalizedObjectIsDestroyedByTheNextCollection(mode: HeapMode) throws {
		let tally = SnapshotTally()
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		let kind = runtime.heap.registerPayloadKind(SnapshotTalliedPayload.self)
		// Every object of a class is made after the class was asked for its
		// slots, which is also when its destroyer starts to matter.
		_ = runtime.types.slotCount(of: type)
		_ = runtime.heap.allocateWithPayload(type: type, payload: SnapshotTalliedPayload(tally: tally, tag: 0), kind: kind)
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
		#expect(tally.destroyed == 0)
		runtime.heap.collect()
		#expect(tally.destroyed == 1)
	}
}
