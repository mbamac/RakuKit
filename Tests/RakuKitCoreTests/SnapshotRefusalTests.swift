// Tests of when a snapshot is refused: a runtime that is not between two
// calls, a runtime that does not look like the one a snapshot came from, a
// payload that cannot be copied. Every refusal is reached through the
// public interface of the core, one by one, and a refusal changes nothing:
// the runtime that was asked to place a snapshot has the digest it had.
//
// The payload copiers are tested with a payload that counts how many of it
// were made and how many were destroyed: a copy of a payload is made for
// the image of the heap and for every heap that places the image, and each
// of them is destroyed exactly once, also when the image is never placed.
//
// Two reasons to refuse are not tested here: a closure whose code entry
// does not lead to its code object cannot be made through the public
// interface, and the state of a runtime that has been given the
// environment or the arguments of the process needs the host side of the
// library.

import RakuKitCore
import Testing

// MARK: Payloads

/// Counts the payloads of a test: how many were made, how many destroyed.
final class SnapshotTally: @unchecked Sendable {
	var made = 0
	var destroyed = 0
}

/// A payload that tells a tally when it is made and when it is destroyed.
final class SnapshotTalliedPayload {
	let tally: SnapshotTally
	let tag: Int

	init(tally: SnapshotTally, tag: Int) {
		self.tally = tally
		self.tag = tag
		tally.made += 1
	}

	deinit {
		tally.destroyed += 1
	}
}

// A copy of a payload is a payload of its own, counted like the first.
private func copyTalliedPayload(_ source: UnsafeRawPointer, _ destination: UnsafeMutableRawPointer) -> Bool {
	let original = source.assumingMemoryBound(to: SnapshotTalliedPayload.self).pointee
	let copy = SnapshotTalliedPayload(tally: original.tally, tag: original.tag)
	destination.initializeMemory(as: SnapshotTalliedPayload.self, repeating: copy, count: 1)
	return true
}

/// A payload of plain numbers, which the sharing copier copies.
struct SnapshotNumberPayload {
	var number: Int
	var other: Int
}

/// A payload of a kind that has no copier.
struct SnapshotUncopiedPayload {
	var number: Int
}

/// What a runtime of these tests has to be given before its baseline is
/// taken, so that every runtime of a test starts out the same.
struct SnapshotPayloadSetup {
	var tallied: PayloadKind
	var refusing: PayloadKind
	var numbers: PayloadKind
	var uncopied: PayloadKind
	var type: TypeID
}

/// Registers the payload kinds of the tests, in a fixed order, and declares
/// the class their objects have.
func preparePayloadRuntime(_ runtime: inout Runtime, _ tally: SnapshotTally) throws -> SnapshotPayloadSetup {
	let tallied = runtime.heap.registerPayloadKind(SnapshotTalliedPayload.self, copy: copyTalliedPayload)
	let refusing = runtime.heap.registerPayloadKind(SnapshotTalliedPayload.self, copy: { _, _ in false })
	let numbers = runtime.heap.registerPayloadKind(SnapshotNumberPayload.self, copy: Heap.sharingCopier(of: SnapshotNumberPayload.self))
	let uncopied = runtime.heap.registerPayloadKind(SnapshotUncopiedPayload.self)
	let type = try runtime.declareClass(name: "Probe")
	return SnapshotPayloadSetup(tallied: tallied, refusing: refusing, numbers: numbers, uncopied: uncopied, type: type)
}

// An object with a counted payload, rooted.
private func allocateTallied(_ runtime: inout Runtime, _ setup: SnapshotPayloadSetup, _ tally: SnapshotTally, tag: Int) -> ObjRef {
	let ref = runtime.heap.allocateWithPayload(type: setup.type, payload: SnapshotTalliedPayload(tally: tally, tag: tag), kind: setup.tallied)
	keepAlive(&runtime.heap, ref)
	return ref
}

// MARK: Refusals of taking

@Suite("Snapshot: refusals of taking")
struct SnapshotTakingRefusalTests {
	@Test(arguments: HeapMode.allCases)
	func nativeFunctionsAddedAfterTheBaselineRefuse(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let baseline = runtime.captureBaseline()
		runtime.registerRoutine("added-later") { _, _ in Value.int(1) }
		let refusal = captureRefusal(&runtime, baseline)
		#expect(refusal == .nativesChanged(baseline: baseline.nativeCount, now: baseline.nativeCount + 1))
	}

	@Test(arguments: HeapMode.allCases)
	func payloadKindsAddedAfterTheBaselineRefuse(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let baseline = runtime.captureBaseline()
		_ = runtime.heap.registerPayloadKind(SnapshotNumberPayload.self)
		let refusal = captureRefusal(&runtime, baseline)
		#expect(refusal == .payloadKindsChanged)
	}

	@Test(arguments: HeapMode.allCases)
	func rootSourcesAddedAfterTheBaselineRefuse(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let baseline = runtime.captureBaseline()
		let source = runtime.heap.addRootSource(context: nil, scan: { _, _ in })
		let refusal = captureRefusal(&runtime, baseline)
		#expect(refusal == .rootSourcesChanged)
		runtime.heap.removeRootSource(source)
		let afterRemoval = captureRefusal(&runtime, baseline)
		// With the source removed the runtime fits its baseline again.
		#expect(afterRemoval == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func scopedRootsOfNativeCodeRefuse(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let baseline = runtime.captureBaseline()
		let scope = runtime.heap.openScope()
		let value = runtime.nilValue
		_ = runtime.heap.protect(value)
		let refusal = captureRefusal(&runtime, baseline)
		var isScoped = false
		if case .scopedRootsInUse(let count)? = refusal {
			isScoped = count > 0
		}
		#expect(isScoped, "refusal: \(String(describing: refusal))")
		runtime.heap.closeScope(scope)
		let afterClosing = captureRefusal(&runtime, baseline)
		#expect(afterClosing == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureOnItsWayRefuses(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let baseline = runtime.captureBaseline()
		_ = runtime.fail(.unsupported, "on its way")
		let refusal = captureRefusal(&runtime, baseline)
		#expect(refusal == .pendingFault)
		_ = runtime.takeFault()
		let afterTaking = captureRefusal(&runtime, baseline)
		#expect(afterTaking == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aCallInProgressRefuses(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let attempt = SnapshotAttempt()
		let native = runtime.registerRoutine("try-snapshot") { runtime, _ in
			attempt.tried = true
			if let baseline = attempt.baseline {
				attempt.refusal = captureRefusal(&runtime, baseline)
			}
			return Value.int(0)
		}
		let baseline = runtime.captureBaseline()
		attempt.baseline = baseline
		var builder = CodeBuilder(name: "caller", parameterCount: 0)
		let window = builder.newRegister()
		builder.emitCallNative(native, window, argumentCount: 0)
		builder.emit(.ret, window)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		// Both reasons mean "a call is in progress"; the scoped roots are checked first.
		var isCallInProgress = false
		switch attempt.refusal {
		case .framesInUse?, .scopedRootsInUse?:
			isCallInProgress = true
		default:
			break
		}
		#expect(attempt.tried)
		#expect(isCallInProgress, "refusal: \(String(describing: attempt.refusal))")
		#expect(outcome == .value(.int(0)))
		// Between calls the same runtime can be asked.
		let between = captureRefusal(&runtime, baseline)
		#expect(between == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aProducerInTheMiddleOfItsCodeRefuses(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let baseline = runtime.captureBaseline()
		let gather = try makeSnapshotGather(&runtime, [1, 2, 3])
		// Nothing has run: a gather that has not started is a plain object.
		let beforeStart = captureRefusal(&runtime, baseline)
		#expect(beforeStart == nil)
		let first = try runtime.seqValue(gather, at: 0)
		#expect(first == .int(1))
		let refusal = captureRefusal(&runtime, baseline)
		#expect(refusal == .liveProducers(count: 1))
		// Once the producer has run to its end nothing is left of it.
		try runtime.drain(gather)
		let afterEnd = captureRefusal(&runtime, baseline)
		#expect(afterEnd == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aLivePayloadWithoutACopierRefuses(mode: HeapMode) throws {
		let tally = SnapshotTally()
		var runtime = try makeVMRuntime(mode)
		let setup = try preparePayloadRuntime(&runtime, tally)
		let baseline = runtime.captureBaseline()
		let before = captureRefusal(&runtime, baseline)
		#expect(before == nil)
		// An object nobody refers to goes with the collection that comes
		// first, and its payload with it.
		_ = runtime.heap.allocateWithPayload(type: setup.type, payload: SnapshotUncopiedPayload(number: 1), kind: setup.uncopied)
		let unreferenced = captureRefusal(&runtime, baseline)
		#expect(unreferenced == nil)
		let ref = runtime.heap.allocateWithPayload(type: setup.type, payload: SnapshotUncopiedPayload(number: 2), kind: setup.uncopied)
		keepAlive(&runtime.heap, ref)
		let refusal = captureRefusal(&runtime, baseline)
		#expect(refusal == .uncopyablePayload(kind: setup.uncopied.raw))
	}

	@Test(arguments: HeapMode.allCases)
	func aPayloadThatCannotBeCopiedNowRefuses(mode: HeapMode) throws {
		let tally = SnapshotTally()
		var runtime = try makeVMRuntime(mode)
		let setup = try preparePayloadRuntime(&runtime, tally)
		let baseline = runtime.captureBaseline()
		let ref = runtime.heap.allocateWithPayload(type: setup.type, payload: SnapshotTalliedPayload(tally: tally, tag: 1), kind: setup.refusing)
		keepAlive(&runtime.heap, ref)
		let refusal = captureRefusal(&runtime, baseline)
		#expect(refusal == .payloadInUse(kind: setup.refusing.raw))
	}

	@Test(arguments: HeapMode.allCases)
	func aRefusalToTakeLeavesTheRuntimeAsItWas(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let baseline = runtime.captureBaseline()
		let fixture = try populateSnapshotSource(&runtime)
		let scope = runtime.heap.openScope()
		let value = runtime.nilValue
		_ = runtime.heap.protect(value)
		let before = runtime.stateDigest()
		let refusal = captureRefusal(&runtime, baseline)
		let after = runtime.stateDigest()
		runtime.heap.closeScope(scope)
		#expect(refusal != nil)
		#expect(after == before)
		let lines = observeSnapshotState(&runtime, fixture)
		let reference = try makeSnapshotSource(mode: mode)
		#expect(lines == reference.observations)
	}
}

/// What a native function of a test learned when it asked for a snapshot.
final class SnapshotAttempt {
	var baseline: RuntimeBaseline?
	var refusal: SnapshotRefusal?
	var tried = false
}

// MARK: Refusals of placing

@Suite("Snapshot: refusals of placing")
struct SnapshotPlacingRefusalTests {
	// A snapshot of a fresh runtime, and what a second fresh runtime needs
	// to take it.
	private func makePair(_ mode: HeapMode) throws -> (snapshot: RuntimeSnapshot, baseline: RuntimeBaseline) {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		let snapshot = try source.captureSnapshot(baseline: baseline)
		return (snapshot, baseline)
	}

	@Test(arguments: HeapMode.allCases)
	func aRuntimeWithAnotherSetUpIsRefusedAndKeptAsItWas(mode: HeapMode) throws {
		let pair = try makePair(mode)
		var other = try makeVMRuntime(mode)
		other.registerRoutine("only-here") { _, _ in Value.int(1) }
		let otherBaseline = other.captureBaseline()
		let before = other.stateDigest()
		let refusal = adoptRefusal(&other, pair.snapshot, otherBaseline)
		let after = other.stateDigest()
		let sections = mismatchedSections(refusal)
		#expect(sections?.contains("natives") == true, "refusal: \(String(describing: refusal))")
		#expect(after == before)
	}

	@Test(arguments: HeapMode.allCases)
	func aRuntimeThatMovedOnSinceItsBaselineIsRefused(mode: HeapMode) throws {
		let pair = try makePair(mode)
		var other = try makeVMRuntime(mode)
		let otherBaseline = other.captureBaseline()
		// An allocation after the baseline: the state is no longer the one
		// the baseline describes.
		_ = other.heap.makeStr("a later string")
		let refusal = adoptRefusal(&other, pair.snapshot, otherBaseline)
		#expect(refusal == .baselineStale)
		var another = try makeVMRuntime(mode)
		let anotherBaseline = another.captureBaseline()
		_ = another.symbols.intern("a later name")
		let byName = adoptRefusal(&another, pair.snapshot, anotherBaseline)
		#expect(byName == .baselineStale)
	}

	@Test(arguments: HeapMode.allCases)
	func aRuntimeWithAFailureOnItsWayRefusesToTakeOver(mode: HeapMode) throws {
		let pair = try makePair(mode)
		var other = try makeVMRuntime(mode)
		let otherBaseline = other.captureBaseline()
		_ = other.fail(.unsupported, "on its way")
		let before = other.stateDigest()
		let refusal = adoptRefusal(&other, pair.snapshot, otherBaseline)
		let after = other.stateDigest()
		#expect(refusal == .pendingFault)
		#expect(after == before)
		_ = other.takeFault()
		let accepted = adoptRefusal(&other, pair.snapshot, otherBaseline)
		#expect(accepted == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aRuntimeWithScopedRootsRefusesToTakeOver(mode: HeapMode) throws {
		let pair = try makePair(mode)
		var other = try makeVMRuntime(mode)
		let otherBaseline = other.captureBaseline()
		let scope = other.heap.openScope()
		let value = other.nilValue
		_ = other.heap.protect(value)
		let refusal = adoptRefusal(&other, pair.snapshot, otherBaseline)
		var isScoped = false
		if case .scopedRootsInUse? = refusal {
			isScoped = true
		}
		#expect(isScoped, "refusal: \(String(describing: refusal))")
		other.heap.closeScope(scope)
		let accepted = adoptRefusal(&other, pair.snapshot, otherBaseline)
		#expect(accepted == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aRuntimeWithoutThePayloadKindsOfTheSourceIsRefused(mode: HeapMode) throws {
		let tally = SnapshotTally()
		var source = try makeVMRuntime(mode)
		_ = try preparePayloadRuntime(&source, tally)
		let baseline = source.captureBaseline()
		let snapshot = try source.captureSnapshot(baseline: baseline)
		var bare = try makeVMRuntime(mode)
		let bareBaseline = bare.captureBaseline()
		let refusal = adoptRefusal(&bare, snapshot, bareBaseline)
		let sections = mismatchedSections(refusal)
		#expect(sections?.contains("configuration") == true, "refusal: \(String(describing: refusal))")
	}
}

// MARK: Copiers

@Suite("Snapshot: payload copiers")
struct SnapshotPayloadCopierTests {
	// What happens to payloads when `copies` runtimes take a snapshot over;
	// everything is gone when this returns.
	private func scenario(mode: HeapMode, copies: Int, tally: SnapshotTally) throws {
		var source = try makeVMRuntime(mode)
		let setup = try preparePayloadRuntime(&source, tally)
		let baseline = source.captureBaseline()
		let ref = allocateTallied(&source, setup, tally, tag: 17)
		let snapshot = try source.captureSnapshot(baseline: baseline)
		// The source has its payload and the image has a copy.
		#expect(tally.made == 2)
		#expect(tally.destroyed == 0)
		var index = 0
		while index < copies {
			var copy = try makeVMRuntime(mode)
			let copySetup = try preparePayloadRuntime(&copy, tally)
			let copyBaseline = copy.captureBaseline()
			try copy.adopt(snapshot, baseline: copyBaseline)
			copy.heap.collect()
			let tag = copy.heap.payload(of: ref, as: SnapshotTalliedPayload.self).pointee.tag
			let sourceTag = source.heap.payload(of: ref, as: SnapshotTalliedPayload.self).pointee.tag
			#expect(tag == 17)
			#expect(sourceTag == 17)
			#expect(copySetup.tallied.raw == setup.tallied.raw)
			let same = copy.heap.payload(of: ref, as: SnapshotTalliedPayload.self).pointee === source.heap.payload(of: ref, as: SnapshotTalliedPayload.self).pointee
			#expect(!same)
			// The source, the image, the copies before this one and this one.
			#expect(tally.made == 3 + index)
			index += 1
		}
		// The payload of each copy went with its runtime.
		#expect(tally.destroyed == copies)
	}

	@Test(arguments: HeapMode.allCases)
	func everyHeapAndTheImageHaveAPayloadOfTheirOwn(mode: HeapMode) throws {
		let tally = SnapshotTally()
		try scenario(mode: mode, copies: 2, tally: tally)
		// The source, the image and both copies were made, and each of the
		// four has been destroyed once.
		#expect(tally.made == 4)
		#expect(tally.destroyed == tally.made)
	}

	@Test(arguments: HeapMode.allCases)
	func aSnapshotThatIsNeverPlacedStillGivesBackItsPayloads(mode: HeapMode) throws {
		let tally = SnapshotTally()
		try scenario(mode: mode, copies: 0, tally: tally)
		#expect(tally.made == 2)
		#expect(tally.destroyed == 2)
	}

	@Test(arguments: HeapMode.allCases)
	func aRefusedSnapshotLeavesNoCopyOfAPayloadBehind(mode: HeapMode) throws {
		let tally = SnapshotTally()
		do {
			var runtime = try makeVMRuntime(mode)
			let setup = try preparePayloadRuntime(&runtime, tally)
			let baseline = runtime.captureBaseline()
			// Objects that can be copied before and after one that cannot,
			// so that the image has some copies by the time it is refused.
			for tag in 0..<3 {
				_ = allocateTallied(&runtime, setup, tally, tag: tag)
			}
			let refusing = runtime.heap.allocateWithPayload(type: setup.type, payload: SnapshotTalliedPayload(tally: tally, tag: 99), kind: setup.refusing)
			keepAlive(&runtime.heap, refusing)
			for tag in 3..<6 {
				_ = allocateTallied(&runtime, setup, tally, tag: tag)
			}
			let originals = tally.made
			let refusal = captureRefusal(&runtime, baseline)
			#expect(refusal == .payloadInUse(kind: setup.refusing.raw))
			#expect(originals == 7)
			// Whatever the refused image copied is destroyed already.
			#expect(tally.made - tally.destroyed == originals)
		}
		#expect(tally.destroyed == tally.made)
	}

	@Test(arguments: HeapMode.allCases)
	func theSharingCopierGivesEveryHeapItsOwnNumbers(mode: HeapMode) throws {
		let tally = SnapshotTally()
		var source = try makeVMRuntime(mode)
		let setup = try preparePayloadRuntime(&source, tally)
		let baseline = source.captureBaseline()
		let ref = source.heap.allocateWithPayload(type: setup.type, payload: SnapshotNumberPayload(number: 123, other: 4), kind: setup.numbers)
		keepAlive(&source.heap, ref)
		let snapshot = try source.captureSnapshot(baseline: baseline)
		var first = try makeVMRuntime(mode)
		_ = try preparePayloadRuntime(&first, tally)
		let firstBaseline = first.captureBaseline()
		try first.adopt(snapshot, baseline: firstBaseline)
		first.heap.collect()
		let seenFirst = first.heap.payload(of: ref, as: SnapshotNumberPayload.self).pointee.number
		#expect(seenFirst == 123)
		// A change in one heap is not seen in the source, in the snapshot
		// or in a heap that takes the snapshot over later.
		first.heap.payload(of: ref, as: SnapshotNumberPayload.self).pointee.number = 5
		var second = try makeVMRuntime(mode)
		_ = try preparePayloadRuntime(&second, tally)
		let secondBaseline = second.captureBaseline()
		try second.adopt(snapshot, baseline: secondBaseline)
		second.heap.collect()
		let seenSecond = second.heap.payload(of: ref, as: SnapshotNumberPayload.self).pointee.number
		let seenSource = source.heap.payload(of: ref, as: SnapshotNumberPayload.self).pointee.number
		let seenFirstAgain = first.heap.payload(of: ref, as: SnapshotNumberPayload.self).pointee.number
		#expect(seenSecond == 123)
		#expect(seenSource == 123)
		#expect(seenFirstAgain == 5)
	}
}
