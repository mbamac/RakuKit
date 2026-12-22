// Tests of the snapshot of a runtime: a runtime that is brought to the state
// of another has the same state, section by section of the digest, and what
// ran in the first runs in the second; the two do not share anything, also
// not when they run at the same time on two threads.
//
// Every test runs with the plain heap and with the stress heap, which
// collects before every allocation. A snapshot is placed without a
// collection; the tests collect once after comparing the digests, as a
// caller that places a snapshot into a stress heap has to, and then go on
// using the state.
//
// The expected lines of what the state does are written out from the rules
// of the language (the method of the subclass wins, a default value is
// used, a closure sees the container it captured), not computed from the
// source runtime; the comparison with the source covers the rest.

import RakuKitCore
import Testing

// MARK: Fidelity

@Suite("Snapshot: fidelity")
struct SnapshotFidelityTests {
	@Test(arguments: HeapMode.allCases)
	func aCopyHasTheStateOfItsSource(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let sourceBaseline = source.captureBaseline()
		let fixture = try populateSnapshotSource(&source)
		let snapshot = try source.captureSnapshot(baseline: sourceBaseline)
		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		let sameBaseline = copyBaseline == sourceBaseline
		#expect(sameBaseline)
		try copy.adopt(snapshot, baseline: copyBaseline)
		let report = snapshotDifferenceReport(source, copy)
		#expect(report.isEmpty, "\(report)")
		// The names and the numbers of what the snapshot knows.
		let sourceSymbols = source.symbols.count
		let snapshotSymbols = snapshot.symbolCount
		let copySymbols = copy.symbols.count
		let bytes = snapshot.heapByteCount
		#expect(snapshotSymbols == sourceSymbols)
		#expect(copySymbols == sourceSymbols)
		#expect(bytes > 0)
		// The handles of the source are the handles of the copy.
		let name = copy.types.name(of: fixture.dog)
		let found = copy.findType(named: "Circle")
		#expect(name == "Dog")
		#expect(found == fixture.circle)
	}

	@Test(arguments: HeapMode.allCases)
	func theCodeOfTheSourceRunsInTheCopy(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let sourceBaseline = source.captureBaseline()
		let fixture = try populateSnapshotSource(&source)
		let snapshot = try source.captureSnapshot(baseline: sourceBaseline)
		let sourceLines = observeSnapshotState(&source, fixture)
		let copyReport = try copyAndObserve(snapshot, fixture, mode: mode)
		#expect(!sourceLines.isEmpty)
		#expect(copyReport.observations == sourceLines)
		let expected = [
			"dog speaks int 2",
			"new dog speaks int 2",
			"new dog has legs int 4",
			"new animal speaks int 1",
			"circle is a shape true",
			"parameterization is called Shape[Int]",
			"parameterization is the same type true",
			"subset condition int 1",
			"counter read int 41",
			"counter write int 99",
			"counter read after the write int 99",
			"multi with an Int int 10",
			"multi with a Str int 20",
			"short str short",
			"long str of \(snapshotLongTextLength) characters ending yzab",
			"big big 123456789012345678901234567890123456789",
			"fraction rational 3/7",
			"hash has 3",
			"hash a int 1",
			"hash b str two",
			"hash c big 123456789012345678901234567890123456789",
			"hash d absent",
			"long list has \(snapshotLongListCount) and ends in int \(snapshotLongListCount - 1)",
			"seq of the list at 5: int 5",
			"seq of the list at the end: end",
			"pending gather at 2: int 3",
			"pending gather at 3: end",
			"drained gather at 1: end",
			"$answer int 42",
			"@items has 2",
		]
		for line in expected {
			#expect(copyReport.observations.contains(line), "missing: \(line)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func theSameWorkLeavesTheSourceAndTheCopyInTheSameState(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let sourceBaseline = source.captureBaseline()
		let fixture = try populateSnapshotSource(&source)
		let snapshot = try source.captureSnapshot(baseline: sourceBaseline)
		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		try copy.adopt(snapshot, baseline: copyBaseline)
		let sourceLines = observeSnapshotState(&source, fixture)
		let copyLines = observeSnapshotState(&copy, fixture)
		#expect(copyLines == sourceLines)
		let report = snapshotDifferenceReport(source, copy)
		#expect(report.isEmpty, "\(report)")
	}

	@Test(arguments: HeapMode.allCases)
	func theCopyKeepsEverythingAliveThroughCollections(mode: HeapMode) throws {
		let source = try makeSnapshotSource(mode: mode)
		var copy = try makeVMRuntime(mode)
		let baseline = copy.captureBaseline()
		try copy.adopt(source.snapshot, baseline: baseline)
		// Under the stress mode a reference the placing left dangling is
		// found by the very first collection, and by every allocation after.
		copy.heap.collect()
		copy.heap.collect()
		let lines = observeSnapshotState(&copy, source.fixture)
		copy.heap.collect()
		let lastLines = observeSnapshotState(&copy, source.fixture)
		#expect(lines == source.observations)
		// The second round starts from what the first left: the container
		// the closures share holds 99 now.
		#expect(lastLines.contains("counter read int 99"))
	}

	@Test(arguments: HeapMode.allCases)
	func aSnapshotOutlivesItsSource(mode: HeapMode) throws {
		// The runtime the snapshot came from is gone when this runs.
		let source = try makeSnapshotSource(mode: mode)
		let report = try copyAndObserve(source.snapshot, source.fixture, mode: mode)
		let digestReport = report.digest.differingSections(from: source.digest)
		#expect(digestReport.isEmpty, "differing sections: \(digestReport)")
		#expect(report.observations == source.observations)
	}

	@Test(arguments: HeapMode.allCases)
	func aSnapshotOfAFreshRuntimeFitsAnotherFreshRuntime(mode: HeapMode) throws {
		var first = try makeVMRuntime(mode)
		let firstBaseline = first.captureBaseline()
		let snapshot = try first.captureSnapshot(baseline: firstBaseline)
		var second = try makeVMRuntime(mode)
		let secondBaseline = second.captureBaseline()
		try second.adopt(snapshot, baseline: secondBaseline)
		let report = snapshotDifferenceReport(first, second)
		#expect(report.isEmpty, "\(report)")
	}

	@Test(arguments: HeapMode.allCases)
	func theSourceGoesOnWorkingAfterItsSnapshotWasTaken(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		let fixture = try populateSnapshotSource(&source)
		_ = try source.captureSnapshot(baseline: baseline)
		let lines = observeSnapshotState(&source, fixture)
		let again = try makeSnapshotSource(mode: mode)
		#expect(lines == again.observations)
	}
}

// MARK: Independence

@Suite("Snapshot: independence")
struct SnapshotIndependenceTests {
	@Test(arguments: HeapMode.allCases)
	func aChangeInOneCopyIsNotSeenInAnotherOrInTheSnapshot(mode: HeapMode) throws {
		let source = try makeSnapshotSource(mode: mode)
		var first = try makeVMRuntime(mode)
		let firstBaseline = first.captureBaseline()
		try first.adopt(source.snapshot, baseline: firstBaseline)
		var second = try makeVMRuntime(mode)
		let secondBaseline = second.captureBaseline()
		try second.adopt(source.snapshot, baseline: secondBaseline)
		let secondBefore = second.stateDigest()

		// Change the first copy in every way a program can: a new type, a
		// package variable, a shared container, new objects, collections.
		_ = try first.declareClass(name: "Extra")
		let answer = first.globalVariable("$answer")
		try first.assign(.int(7), to: answer)
		let firstLines = observeSnapshotState(&first, source.fixture)
		first.heap.collect()
		let firstAfter = first.stateDigest()

		let secondAfter = second.stateDigest()
		let secondSections = secondAfter.differingSections(from: secondBefore)
		#expect(secondSections.isEmpty, "the second copy changed in: \(secondSections)")
		let firstSections = firstAfter.differingSections(from: source.digest)
		let extraInFirst = first.findType(named: "Extra")
		let extraInSecond = second.findType(named: "Extra")
		#expect(!firstSections.isEmpty)
		#expect(extraInFirst != nil)
		#expect(extraInSecond == nil)

		// The second copy still sees the container as the source left it,
		// and the variable as it was.
		let secondLines = observeSnapshotState(&second, source.fixture)
		#expect(secondLines == source.observations)
		#expect(firstLines.contains("$answer int 7"))
		#expect(secondLines.contains("$answer int 42"))

		// The snapshot did not change either: a third copy has the state
		// the source had.
		let third = try copyAndObserve(source.snapshot, source.fixture, mode: mode)
		let thirdSections = third.digest.differingSections(from: source.digest)
		#expect(thirdSections.isEmpty, "differing sections: \(thirdSections)")
		#expect(third.observations == source.observations)
	}

	@Test(arguments: HeapMode.allCases)
	func theSourceIsNotTiedToItsCopies(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		let fixture = try populateSnapshotSource(&source)
		let snapshot = try source.captureSnapshot(baseline: baseline)
		let digestOfSource = source.stateDigest()
		do {
			var copy = try makeVMRuntime(mode)
			let copyBaseline = copy.captureBaseline()
			try copy.adopt(snapshot, baseline: copyBaseline)
			_ = observeSnapshotState(&copy, fixture)
			copy.heap.collect()
		}
		// The copy is gone; the source is as it was, and still works.
		let digestAfter = source.stateDigest()
		let sections = digestAfter.differingSections(from: digestOfSource)
		#expect(sections.isEmpty, "differing sections: \(sections)")
		let lines = observeSnapshotState(&source, fixture)
		#expect(lines.contains("counter read int 41"))
	}

	@Test(arguments: HeapMode.allCases)
	func severalCopiesInTurnStartFromTheSameState(mode: HeapMode) throws {
		let source = try makeSnapshotSource(mode: mode)
		var round = 0
		while round < 3 {
			let report = try copyAndObserve(source.snapshot, source.fixture, mode: mode)
			let sections = report.digest.differingSections(from: source.digest)
			#expect(sections.isEmpty, "round \(round): \(sections)")
			#expect(report.observations == source.observations)
			round += 1
		}
	}
}

// MARK: Threads

@Suite("Snapshot: threads")
struct SnapshotThreadTests {
	@Test(arguments: HeapMode.allCases)
	func twoCopiesOnTwoThreadsRunAtTheSameTime(mode: HeapMode) throws {
		let source = try makeSnapshotSource(mode: mode)
		let reports = try runOnThreads(count: 2) { _ in
			try copyAndObserve(source.snapshot, source.fixture, mode: mode)
		}
		#expect(reports.count == 2)
		for report in reports {
			let sections = report.digest.differingSections(from: source.digest)
			#expect(sections.isEmpty, "differing sections: \(sections)")
			#expect(report.observations == source.observations)
		}
	}

	@Test(arguments: HeapMode.allCases)
	func copiesMadeOnThreadsAfterEachOtherAreAlsoEqual(mode: HeapMode) throws {
		let source = try makeSnapshotSource(mode: mode)
		var round = 0
		while round < 2 {
			let reports = try runOnThreads(count: 2) { _ in
				try copyAndObserve(source.snapshot, source.fixture, mode: mode)
			}
			for report in reports {
				#expect(report.digest == source.digest)
				#expect(report.observations == source.observations)
			}
			round += 1
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aRuntimeThatFillsItselfWorksBesideACopyMadeOnAnotherThread(mode: HeapMode) throws {
		let source = try makeSnapshotSource(mode: mode)
		// One thread builds the same state from scratch while the other
		// takes it over from the snapshot; the work of neither shows in
		// the other.
		let lines = try runOnThreads(count: 2) { (index: Int) throws -> [String] in
			if index == 0 {
				return try makeSnapshotSource(mode: mode).observations
			}
			return try copyAndObserve(source.snapshot, source.fixture, mode: mode).observations
		}
		#expect(lines.count == 2)
		for observed in lines {
			#expect(observed == source.observations)
		}
	}
}

// MARK: Configuration

@Suite("Snapshot: configuration")
struct SnapshotConfigurationTests {
	@Test(arguments: HeapMode.allCases)
	func twoRuntimesOfTheSameShapeStartOut(mode: HeapMode) throws {
		let first = try makeVMRuntime(mode)
		let second = try makeVMRuntime(mode)
		let firstBaseline = first.captureBaseline()
		let secondBaseline = second.captureBaseline()
		let equal = firstBaseline == secondBaseline
		let report = snapshotDifferenceReport(first, second)
		#expect(equal)
		#expect(report.isEmpty, "\(report)")
	}

	@Test func twoRuntimesWithTheDefaultConfigurationStartOut() throws {
		let first = try Runtime()
		let second = try Runtime()
		let firstBaseline = first.captureBaseline()
		let secondBaseline = second.captureBaseline()
		let equal = firstBaseline == secondBaseline
		let report = snapshotDifferenceReport(first, second)
		#expect(equal)
		#expect(report.isEmpty, "\(report)")
	}

	@Test func runtimesMadeOnTwoThreadsStartOut() throws {
		let digests = try runOnThreads(count: 2) { _ in
			let runtime = try Runtime()
			return runtime.captureBaseline().digest
		}
		let sections = digests[0].differingSections(from: digests[1])
		#expect(sections.isEmpty, "differing sections: \(sections)\n\(digests[0].description)\n\(digests[1].description)")
	}

	@Test func aSnapshotTakenUnderStressFitsOnlyAStressRuntime() throws {
		var stressed = try makeVMRuntime(.stress)
		let stressedBaseline = stressed.captureBaseline()
		let snapshot = try stressed.captureSnapshot(baseline: stressedBaseline)
		// Never in the stress mode, whatever the environment asks for.
		var plain = try makeVMRuntime(.exact)
		let plainBaseline = plain.captureBaseline()
		let before = plain.stateDigest()
		let refusal = adoptRefusal(&plain, snapshot, plainBaseline)
		let after = plain.stateDigest()
		let sections = mismatchedSections(refusal)
		#expect(sections?.contains("configuration") == true, "refusal: \(String(describing: refusal))")
		#expect(after == before)

		var another = try makeVMRuntime(.stress)
		let anotherBaseline = another.captureBaseline()
		let accepted = adoptRefusal(&another, snapshot, anotherBaseline)
		#expect(accepted == nil)
	}

	@Test func aRuntimeThatChecksForSafepointsAtAnotherIntervalIsRefused() throws {
		var source = try makeVMRuntime(.plain)
		let sourceBaseline = source.captureBaseline()
		let snapshot = try source.captureSnapshot(baseline: sourceBaseline)
		var other = try makeVMRuntime(.plain, safepointInterval: 100)
		let otherBaseline = other.captureBaseline()
		let before = other.stateDigest()
		let refusal = adoptRefusal(&other, snapshot, otherBaseline)
		let after = other.stateDigest()
		let sections = mismatchedSections(refusal)
		#expect(sections?.contains("configuration") == true, "refusal: \(String(describing: refusal))")
		#expect(after == before)
	}

	@Test func aRuntimeWithAnotherSetUpIsRefusedWithTheNamesOfTheDifferingParts() throws {
		var source = try makeVMRuntime(.plain)
		let sourceBaseline = source.captureBaseline()
		let snapshot = try source.captureSnapshot(baseline: sourceBaseline)
		var other = try makeVMRuntime(.plain)
		other.registerRoutine("another-routine") { _, _ in Value.int(1) }
		let otherBaseline = other.captureBaseline()
		let refusal = adoptRefusal(&other, snapshot, otherBaseline)
		let sections = mismatchedSections(refusal)
		#expect(sections?.contains("natives") == true, "refusal: \(String(describing: refusal))")
		#expect(sections?.contains("symbols") == true, "refusal: \(String(describing: refusal))")
	}
}
