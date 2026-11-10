// Tests of the heap: allocation, headers, fields, size classes, large
// objects, reuse of freed cells, reference identity and Swift payloads.
//
// `Heap` is non-copyable, so values are computed into locals before they are
// compared; the expectation macro would otherwise try to capture the heap.

import Darwin
import RakuKitCore
import Testing

// The cell lengths of the 40 size classes, in granules.
private let expectedSizeClasses: [Int] = [
	1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
	20, 24, 28, 32,
	40, 48, 56, 64,
	80, 96, 112, 128,
	160, 192, 224, 256,
	320, 384, 448, 512,
	640, 768, 896, 1024,
]

struct CellCase: Sendable {
	let fieldCount: Int
	let payloadBytes: Int
	let cellGranules: Int
}

// A payload type whose deinitializations are counted.
final class DeinitLog: @unchecked Sendable {
	var count = 0
}

final class DeinitProbe {
	let log: DeinitLog
	let tag: Int

	init(log: DeinitLog, tag: Int) {
		self.log = log
		self.tag = tag
	}

	deinit {
		log.count += 1
	}
}

// Creates a heap, fills it with payloads and lets it go out of scope.
private func destroyHeapHoldingProbes(mode: HeapMode, log: DeinitLog) throws {
	var heap = try Heap(configuration: mode.configuration)
	let kind = heap.registerPayloadKind(DeinitProbe.self)
	for tag in 0..<3 {
		_ = heap.allocateWithPayload(type: testNodeType, payload: DeinitProbe(log: log, tag: tag), kind: kind)
	}
	// One of the probes lives in the large space.
	let big = heap.allocateWithPayload(type: testNodeType, payload: DeinitProbe(log: log, tag: 3), kind: kind, fieldCount: 1100)
	keepAlive(&heap, big)
}

@Suite("Heap")
struct HeapTests {
	// MARK: Allocation and header

	@Test func allocatedHeaderDescribesTheObject() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let ref = heap.allocate(type: testNodeType, fieldCount: 3, payloadBytes: 20, aux: 0x1234)
		let header = heap.header(of: ref)
		#expect(header.typeID == testNodeType)
		#expect(header.isObject)
		#expect(header.fieldCount == 3)
		// One header granule, three fields, two granules for 20 bytes.
		#expect(header.sizeGranules == 6)
		#expect(header.aux == 0x1234)
		#expect(header.flags.isEmpty)
		#expect(!header.isTypeObject)
		#expect(!header.isLarge)
		#expect(!header.isMarked)
		#expect(!header.isFinalizable)
		#expect(!header.isQuarantined)
		#expect(header.payloadKind == .null)
	}

	@Test func typeObjectFlagIsKept() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let ref = heap.allocate(type: testNodeType, flags: .typeObject)
		let header = heap.header(of: ref)
		#expect(header.isTypeObject)
	}

	@Test func flagsOwnedByTheHeapAreIgnored() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let ref = heap.allocate(type: testNodeType, flags: [.marked, .large, .quarantined])
		let header = heap.header(of: ref)
		#expect(!header.isMarked)
		#expect(!header.isLarge)
		#expect(!header.isQuarantined)
	}

	@Test func auxCanBeChanged() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let ref = heap.allocate(type: testNodeType, fieldCount: 1)
		let initial = heap.aux(of: ref)
		heap.setAux(of: ref, to: 0xBEEF)
		let changed = heap.aux(of: ref)
		let header = heap.header(of: ref)
		#expect(initial == 0)
		#expect(changed == 0xBEEF)
		#expect(header.aux == 0xBEEF)
		#expect(header.fieldCount == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func freshObjectHasAbsentFieldsAndZeroedPayload(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let ref = heap.allocate(type: testNodeType, fieldCount: 4, payloadBytes: 40)
		let fields = heap.fields(of: ref)
		var allAbsent = true
		for index in 0..<4 where fields[index] != .absent {
			allAbsent = false
		}
		let raw = UnsafeRawPointer(fields + 4)
		var payloadZero = true
		for offset in 0..<40 where raw.load(fromByteOffset: offset, as: UInt8.self) != 0 {
			payloadZero = false
		}
		#expect(allAbsent)
		#expect(payloadZero)
	}

	@Test(arguments: HeapMode.allCases)
	func fieldsAreWrittenOnlyThroughSetField(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let ref = heap.allocate(type: testNodeType, fieldCount: 3)
		heap.setField(ref, 0, .int(10))
		heap.setField(ref, 2, .num(2.5))
		let first = heap.field(ref, 0)
		let second = heap.field(ref, 1)
		let third = heap.field(ref, 2)
		let bulk = heap.fields(of: ref)
		let bulkFirst = bulk[0]
		let bulkThird = bulk[2]
		#expect(first == .int(10))
		#expect(second == .absent)
		#expect(third == .num(2.5))
		#expect(bulkFirst == first)
		#expect(bulkThird == third)
		heap.setField(ref, 0, .absent)
		let cleared = heap.field(ref, 0)
		#expect(cleared == .absent)
	}

	@Test func statisticsCountAllocations() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let before = heap.statistics
		#expect(before.allocatedObjects == 0)
		#expect(before.collections == 0)
		_ = heap.allocate(type: testNodeType, fieldCount: 1)
		_ = heap.allocate(type: testNodeType, fieldCount: 7)
		let after = heap.statistics
		#expect(after.allocatedObjects == 2)
		// A cell of 2 granules and a cell of 8: 160 bytes.
		#expect(after.allocatedBytes == 160)
		let pending = heap.bytesAllocatedSinceCollection
		#expect(pending == 160)
	}

	// MARK: Reservation

	@Test func reservationIsClampedAndRoundedToPages() throws {
		var configuration = plainConfiguration()
		configuration.reservedBytes = 1
		let small = try Heap(configuration: configuration)
		let smallBytes = small.reservedBytes
		#expect(smallBytes == 1 << 20)

		configuration.reservedBytes = (1 << 20) + 1
		let odd = try Heap(configuration: configuration)
		let oddBytes = odd.reservedBytes
		let page = Int(getpagesize())
		#expect(oddBytes > 1 << 20)
		#expect(oddBytes % page == 0)
		#expect(oddBytes - ((1 << 20) + 1) < page)
	}

	@Test func emptyHeapHasNoSpaceInUse() throws {
		let heap = try Heap(configuration: plainConfiguration())
		let small = heap.smallSpaceGranules
		let large = heap.largeSpaceGranules
		let largeObjects = heap.largeObjectCount
		let freeCells = heap.freeCellCount
		let roots = heap.permanentRootCount
		let scoped = heap.scopedRootCount
		let sources = heap.registeredRootSourceCount
		#expect(small == 0)
		#expect(large == 0)
		#expect(largeObjects == 0)
		#expect(freeCells == 0)
		#expect(roots == 0)
		#expect(scoped == 0)
		#expect(sources == 0)
	}

	@Test func defaultThresholdIsSixteenMebibytes() throws {
		let heap = try Heap(configuration: plainConfiguration())
		let threshold = heap.collectionThresholdBytes
		#expect(threshold == 16 << 20)
		#expect(HeapConfiguration().minimumThresholdBytes == 16 << 20)
		#expect(HeapConfiguration().reservedBytes == 1 << 36)
	}

	// MARK: Size classes

	@Test func sizeClassTableMatchesTheDesign() throws {
		let heap = try Heap(configuration: plainConfiguration())
		let sizes = heap.sizeClassGranules
		#expect(sizes == expectedSizeClasses)
		#expect(sizes.count == Heap.sizeClassCount)
		#expect(Heap.sizeClassCount == 40)
		#expect(Heap.granuleBytes == 16)
		#expect(Heap.maxSmallGranules == 1024)
		#expect(sizes.last == Heap.maxSmallGranules)
	}

	@Test func everyRequestFallsIntoTheSmallestClassThatFitsIt() throws {
		let heap = try Heap(configuration: plainConfiguration())
		var wrong: [Int] = []
		for granules in 1...Heap.maxSmallGranules {
			let expected = expectedSizeClasses.first(where: { $0 >= granules })
			let actual = heap.cellGranules(fieldCount: granules - 1)
			if actual != expected {
				wrong.append(granules)
			}
		}
		#expect(wrong.isEmpty, "requests of \(wrong.prefix(5)) granules fell into a wrong class")
	}

	@Test(arguments: [
		CellCase(fieldCount: 0, payloadBytes: 0, cellGranules: 1),
		CellCase(fieldCount: 0, payloadBytes: 1, cellGranules: 2),
		CellCase(fieldCount: 0, payloadBytes: 16, cellGranules: 2),
		CellCase(fieldCount: 0, payloadBytes: 17, cellGranules: 3),
		CellCase(fieldCount: 3, payloadBytes: 20, cellGranules: 6),
		CellCase(fieldCount: 14, payloadBytes: 0, cellGranules: 15),
		CellCase(fieldCount: 15, payloadBytes: 0, cellGranules: 16),
		CellCase(fieldCount: 16, payloadBytes: 0, cellGranules: 20),
		CellCase(fieldCount: 19, payloadBytes: 0, cellGranules: 20),
		CellCase(fieldCount: 20, payloadBytes: 0, cellGranules: 24),
		CellCase(fieldCount: 30, payloadBytes: 0, cellGranules: 32),
		CellCase(fieldCount: 31, payloadBytes: 0, cellGranules: 32),
		CellCase(fieldCount: 32, payloadBytes: 0, cellGranules: 40),
		CellCase(fieldCount: 255, payloadBytes: 0, cellGranules: 256),
		CellCase(fieldCount: 256, payloadBytes: 0, cellGranules: 320),
		CellCase(fieldCount: 1021, payloadBytes: 0, cellGranules: 1024),
		CellCase(fieldCount: 1022, payloadBytes: 16, cellGranules: 1024),
	])
	func cellIsRoundedUpToASizeClass(testCase: CellCase) throws {
		var heap = try Heap(configuration: plainConfiguration())
		let predicted = heap.cellGranules(fieldCount: testCase.fieldCount, payloadBytes: testCase.payloadBytes)
		let ref = heap.allocate(type: testNodeType, fieldCount: testCase.fieldCount, payloadBytes: testCase.payloadBytes)
		let header = heap.header(of: ref)
		#expect(predicted == testCase.cellGranules)
		#expect(Int(header.sizeGranules) == testCase.cellGranules)
		#expect(!header.isLarge)
		let largeObjects = heap.largeObjectCount
		#expect(largeObjects == 0)
	}

	// MARK: Large objects

	@Test func objectOverTheSmallLimitGoesToWholePages() throws {
		var heap = try Heap(configuration: plainConfiguration())
		// 1 header granule and 1023 fields fill the largest small cell; one more
		// field makes the object large.
		let largestSmall = heap.allocate(type: testNodeType, fieldCount: Heap.maxSmallGranules - 1)
		let smallHeader = heap.header(of: largestSmall)
		#expect(!smallHeader.isLarge)
		#expect(Int(smallHeader.sizeGranules) == Heap.maxSmallGranules)

		let large = heap.allocate(type: testNodeType, fieldCount: Heap.maxSmallGranules)
		let header = heap.header(of: large)
		let page = pageGranules
		let needed = Heap.maxSmallGranules + 1
		let expectedCell = (needed + page - 1) / page * page
		let predicted = heap.cellGranules(fieldCount: Heap.maxSmallGranules)
		#expect(header.isLarge)
		#expect(Int(header.sizeGranules) == expectedCell)
		#expect(Int(header.sizeGranules) % page == 0)
		#expect(predicted == expectedCell)
		let largeObjects = heap.largeObjectCount
		let largeSpace = heap.largeSpaceGranules
		#expect(largeObjects == 1)
		#expect(largeSpace == expectedCell)
	}

	@Test(arguments: HeapMode.allCases)
	func largeObjectFieldsAreUsable(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let count = 5000
		let ref = heap.allocate(type: testNodeType, fieldCount: count)
		keepAlive(&heap, ref)
		heap.setField(ref, 0, .int(1))
		heap.setField(ref, count - 1, .int(2))
		heap.setField(ref, 2500, .num(3))
		heap.collect()
		let first = heap.field(ref, 0)
		let middle = heap.field(ref, 2500)
		let last = heap.field(ref, count - 1)
		let untouched = heap.field(ref, 1)
		let alive = heap.isLiveObject(ref)
		#expect(first == .int(1))
		#expect(middle == .num(3))
		#expect(last == .int(2))
		#expect(untouched == .absent)
		#expect(alive)
	}

	@Test(arguments: HeapMode.allCases)
	func largeObjectsDoNotOverlapSmallOnes(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let small = heap.allocate(type: testNodeType, fieldCount: 2)
		keepAlive(&heap, small)
		let large = heap.allocate(type: testNodeType, fieldCount: 3000)
		keepAlive(&heap, large)
		let smallHeader = heap.header(of: small)
		let largeHeader = heap.header(of: large)
		let smallEnd = Int(small.index) + Int(smallHeader.sizeGranules)
		#expect(smallEnd <= Int(large.index))
		let reservedGranules = heap.reservedBytes / Heap.granuleBytes
		#expect(Int(large.index) + Int(largeHeader.sizeGranules) <= reservedGranules)
	}

	@Test func collectedLargeObjectIsReleasedAndItsPagesReused() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let first = heap.allocate(type: testNodeType, fieldCount: 2000)
		heap.collect()
		let alive = heap.isLiveObject(first)
		let largeObjects = heap.largeObjectCount
		let largeSpace = heap.largeSpaceGranules
		let freed = heap.statistics.freedObjects
		#expect(!alive)
		#expect(largeObjects == 0)
		#expect(largeSpace == 0)
		#expect(freed == 1)

		let second = heap.allocate(type: testNodeType, fieldCount: 2000)
		#expect(second == first)
	}

	@Test func largeObjectBetweenLiveOnesIsReusedByTheNextRequestOfItsSize() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let low = heap.allocate(type: testNodeType, fieldCount: 2000)
		let middle = heap.allocate(type: testNodeType, fieldCount: 2000)
		let high = heap.allocate(type: testNodeType, fieldCount: 2000)
		keepAlive(&heap, low)
		keepAlive(&heap, high)
		// `middle` lies between two live runs, so its pages cannot go back to
		// the gap and wait for the next request.
		heap.collect()
		let middleAlive = heap.isLiveObject(middle)
		let lowAlive = heap.isLiveObject(low)
		let highAlive = heap.isLiveObject(high)
		#expect(!middleAlive)
		#expect(lowAlive)
		#expect(highAlive)
		let replacement = heap.allocate(type: testNodeType, fieldCount: 2000)
		#expect(replacement == middle)
		let replacementAlive = heap.isLiveObject(replacement)
		#expect(replacementAlive)
	}

	// MARK: Reference identity

	@Test(arguments: HeapMode.allCases)
	func referenceZeroIsNeverAnAllocationResult(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		var seen = Set<UInt32>()
		for round in 0..<150 {
			let ref = heap.allocate(type: testNodeType, fieldCount: round % 7, payloadBytes: (round % 5) * 9)
			keepAlive(&heap, ref)
			#expect(!ref.isNull)
			#expect(ref.index >= 1)
			seen.insert(ref.index)
		}
		let large = heap.allocate(type: testNodeType, fieldCount: 1500)
		keepAlive(&heap, large)
		seen.insert(large.index)
		heap.collect()
		#expect(!large.isNull)
		#expect(seen.count == 151)
		#expect(!seen.contains(0))
	}

	@Test(arguments: HeapMode.allCases)
	func liveObjectsDoNotOverlap(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		var spans: [(start: Int, end: Int)] = []
		for round in 0..<120 {
			let ref = heap.allocate(type: testNodeType, fieldCount: (round * 7) % 40, payloadBytes: (round * 13) % 70)
			keepAlive(&heap, ref)
			let header = heap.header(of: ref)
			spans.append((Int(ref.index), Int(ref.index) + Int(header.sizeGranules)))
		}
		spans.sort { $0.start < $1.start }
		var overlapping = 0
		for index in 1..<spans.count where spans[index].start < spans[index - 1].end {
			overlapping += 1
		}
		#expect(overlapping == 0)
		#expect(spans.first!.start >= 1)
	}

	@Test(arguments: HeapMode.allCases)
	func referenceStaysTheSameAcrossCollections(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		var kept: [ObjRef] = []
		var before: [Int] = []
		for round in 0..<60 {
			let ref = heap.allocate(type: testNodeType, fieldCount: 2)
			if round % 3 == 0 {
				keepAlive(&heap, ref)
				heap.setField(ref, 0, .int(Int64(round)))
				kept.append(ref)
				before.append(Int(ref.index))
			}
		}
		heap.collect()
		heap.collect()
		var after: [Int] = []
		var intact = true
		for (position, ref) in kept.enumerated() {
			after.append(Int(ref.index))
			let value = heap.field(ref, 0)
			if value != .int(Int64(position * 3)) {
				intact = false
			}
		}
		var allLive = true
		for ref in kept where !heap.isLiveObject(ref) {
			allLive = false
		}
		#expect(before == after)
		#expect(intact)
		#expect(allLive)
	}

	// MARK: Reuse of freed cells

	@Test func freedCellsAreHandedOutAgainFromTheFreeList() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let first = heap.allocate(type: testNodeType, fieldCount: 1)
		let second = heap.allocate(type: testNodeType, fieldCount: 1)
		let survivor = heap.allocate(type: testNodeType, fieldCount: 1)
		keepAlive(&heap, survivor)
		heap.setField(first, 0, .int(7))
		heap.collect()
		let firstAlive = heap.isLiveObject(first)
		let secondAlive = heap.isLiveObject(second)
		let freeCells = heap.freeCellCount
		#expect(!firstAlive)
		#expect(!secondAlive)
		// Two dead neighbours merged into one free cell of four granules.
		#expect(freeCells == 1)

		let reusedFirst = heap.allocate(type: testNodeType, fieldCount: 1)
		let reusedSecond = heap.allocate(type: testNodeType, fieldCount: 1)
		let freeAfter = heap.freeCellCount
		let content = heap.field(reusedFirst, 0)
		#expect(reusedFirst == first)
		#expect(reusedSecond == second)
		#expect(freeAfter == 0)
		// The old content of the cell is gone.
		#expect(content == .absent)
	}

	@Test func mergedNeighboursServeALongerRequest() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let first = heap.allocate(type: testNodeType)
		_ = heap.allocate(type: testNodeType)
		_ = heap.allocate(type: testNodeType)
		_ = heap.allocate(type: testNodeType)
		let survivor = heap.allocate(type: testNodeType)
		keepAlive(&heap, survivor)
		heap.collect()
		// Four one-granule cells were freed; a request for four granules fits.
		let longer = heap.allocate(type: testNodeType, fieldCount: 3)
		#expect(longer == first)
	}

	@Test func garbageAtTheEndOfTheSmallSpaceReturnsToTheGap() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let kept = heap.allocate(type: testNodeType, fieldCount: 1)
		keepAlive(&heap, kept)
		let tail = heap.allocate(type: testNodeType, fieldCount: 5)
		let tailSpan = Int(heap.header(of: tail).sizeGranules)
		let before = heap.smallSpaceGranules
		heap.collect()
		let after = heap.smallSpaceGranules
		let freeCells = heap.freeCellCount
		#expect(before - after == tailSpan)
		#expect(freeCells == 0)
		let next = heap.allocate(type: testNodeType, fieldCount: 5)
		#expect(next == tail)
	}

	@Test func sweepCountsFreedAndLiveObjects() throws {
		var heap = try Heap(configuration: plainConfiguration())
		for round in 0..<10 {
			let ref = heap.allocate(type: testNodeType, fieldCount: 1)
			if round % 2 == 0 {
				keepAlive(&heap, ref)
			}
		}
		heap.collect()
		let statistics = heap.statistics
		#expect(statistics.freedObjects == 5)
		#expect(statistics.liveObjectsAfterLastCollection == 5)
		// Five live cells of two granules.
		#expect(statistics.liveBytesAfterLastCollection == 5 * 2 * 16)
	}

	// MARK: Values, containers and types

	@Test func typeOfAValueComesFromItsTag() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let type = TypeID(raw: 123)
		let ref = heap.allocate(type: type, fieldCount: 1)
		let object = heap.typeID(of: .object(ref))
		let container = heap.typeID(of: .container(ref))
		let native = heap.typeID(of: .nativeStr(ref))
		let absent = heap.typeID(of: .absent)
		#expect(object == type)
		#expect(container == type)
		#expect(native == type)
		#expect(absent == .null)
	}

	@Test func noncontainerValuesAreNotChangedByDecont() throws {
		let heap = try Heap(configuration: plainConfiguration())
		let samples: [Value] = [.absent, .int(5), .num(1.5), .bool(true), .nativeInt(3), .object(ObjRef(index: 1))]
		for sample in samples {
			let result = heap.decont(sample)
			#expect(result == sample)
		}
	}

	@Test(arguments: HeapMode.allCases)
	func decontReadsFieldZeroOfAContainer(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let container = heap.allocate(type: TypeID(raw: 50), fieldCount: 2)
		keepAlive(&heap, container)
		heap.setField(container, 0, .int(99))
		heap.setField(container, 1, .int(1))
		let content = heap.decont(.container(container))
		#expect(content == .int(99))
		// One level only: the content itself is returned as it is.
		heap.setField(container, 0, .container(container))
		let nested = heap.decont(.container(container))
		#expect(nested == .container(container))
	}

	@Test func definedMeansNeitherATypeObjectNorAbsent() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let instance = heap.allocate(type: testNodeType, fieldCount: 1)
		let typeObject = heap.allocate(type: testNodeType, flags: .typeObject)
		let box = heap.allocate(type: TypeID(raw: 50), fieldCount: 1)
		let emptyBox = heap.allocate(type: TypeID(raw: 50), fieldCount: 1)
		heap.setField(box, 0, .int(3))
		heap.setField(emptyBox, 0, .object(typeObject))
		let instanceDefined = heap.isDefined(.object(instance))
		let typeObjectDefined = heap.isDefined(.object(typeObject))
		let absentDefined = heap.isDefined(.absent)
		let intDefined = heap.isDefined(.int(0))
		let numDefined = heap.isDefined(.num(.nan))
		let boolDefined = heap.isDefined(.bool(false))
		let boxDefined = heap.isDefined(.container(box))
		let emptyBoxDefined = heap.isDefined(.container(emptyBox))
		#expect(instanceDefined)
		#expect(!typeObjectDefined)
		#expect(!absentDefined)
		#expect(intDefined)
		#expect(numDefined)
		#expect(boolDefined)
		#expect(boxDefined)
		#expect(!emptyBoxDefined)
	}

	@Test func scalarTypesOfImmediateValues() throws {
		let heap = try Heap(configuration: plainConfiguration())
		let int = heap.typeID(of: .int(1))
		let num = heap.typeID(of: .num(1))
		let bool = heap.typeID(of: .bool(true))
		let nativeInt = heap.typeID(of: .nativeInt(1))
		let nativeUInt = heap.typeID(of: .nativeUInt(1))
		let nativeNum = heap.typeID(of: .nativeNum(1))
		#expect(int == .int)
		#expect(num == .num)
		#expect(bool == .bool)
		#expect(nativeInt == .int)
		#expect(nativeUInt == .int)
		#expect(nativeNum == .num)
	}

	// MARK: Swift payloads

	@Test(arguments: HeapMode.allCases)
	func stringSurvivesCollections(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let texts = ["", "plain", "h\u{E9}llo \u{1F1F5}\u{1F1F1} e\u{301}", String(repeating: "x", count: 100_000)]
		var values: [Value] = []
		for text in texts {
			let value = heap.makeStr(text)
			keepAlive(&heap, value.ref)
			values.append(value)
		}
		heap.collect()
		heap.collect()
		for (index, value) in values.enumerated() {
			let isString = heap.isStr(value)
			let text = heap.string(of: value)
			let header = heap.header(of: value.ref)
			#expect(isString)
			#expect(text == texts[index])
			#expect(header.typeID == .str)
			#expect(header.payloadKind == .str)
			#expect(header.isFinalizable)
		}
	}

	@Test func stringOfNativeStringTagIsReadable() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let value = heap.makeStr("native")
		let native = Value.nativeStr(value.ref)
		let isString = heap.isStr(native)
		let text = heap.string(of: native)
		#expect(isString)
		#expect(text == "native")
	}

	@Test func onlyStringsAreStrings() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let plain = heap.allocate(type: .str, fieldCount: 1)
		let text = heap.makeStr("abc")
		let intIsStr = heap.isStr(.int(1))
		let absentIsStr = heap.isStr(.absent)
		let plainIsStr = heap.isStr(.object(plain))
		let containerIsStr = heap.isStr(.container(text.ref))
		let textIsStr = heap.isStr(text)
		#expect(!intIsStr)
		#expect(!absentIsStr)
		#expect(!plainIsStr)
		#expect(!containerIsStr)
		#expect(textIsStr)
	}

	@Test func stringPayloadCanBeChangedInPlace() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let value = heap.makeStr("abc")
		keepAlive(&heap, value.ref)
		let initialCount = heap.payload(of: value.ref, as: StrPayload.self).pointee.graphemeCount
		heap.payload(of: value.ref, as: StrPayload.self).pointee.graphemeCount = 3
		heap.collect()
		let count = heap.payload(of: value.ref, as: StrPayload.self).pointee.graphemeCount
		#expect(initialCount == -1)
		#expect(count == 3)
	}

	@Test(arguments: HeapMode.allCases)
	func deadStringIsFinalizedOnce(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		_ = heap.makeStr("gone")
		let kept = heap.makeStr("kept")
		keepAlive(&heap, kept.ref)
		heap.collect()
		heap.collect()
		let statistics = heap.statistics
		let text = heap.string(of: kept)
		#expect(statistics.finalizedPayloads == 1)
		#expect(text == "kept")
	}

	@Test func payloadKindsAreNumberedInOrder() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let first = heap.registerPayloadKind(DeinitProbe.self)
		let second = heap.registerPayloadKind(Int.self)
		#expect(PayloadKind.str.raw == 1)
		#expect(PayloadKind.null.raw == 0)
		#expect(first.raw == 2)
		#expect(second.raw == 3)
		#expect(first != second)
	}

	@Test(arguments: HeapMode.allCases)
	func deadPayloadIsDeinitializedExactlyOnce(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let log = DeinitLog()
		let kind = heap.registerPayloadKind(DeinitProbe.self)
		let ref = heap.allocateWithPayload(type: testNodeType, payload: DeinitProbe(log: log, tag: 1), kind: kind)
		let rootIndex = keepAlive(&heap, ref)
		heap.collect()
		let whileRooted = log.count
		let tag = heap.payload(of: ref, as: DeinitProbe.self).pointee.tag
		heap.removePermanentRoot(rootIndex)
		heap.collect()
		let afterDeath = log.count
		heap.collect()
		heap.collect()
		let afterMore = log.count
		let finalized = heap.statistics.finalizedPayloads
		#expect(whileRooted == 0)
		#expect(tag == 1)
		#expect(afterDeath == 1)
		#expect(afterMore == 1)
		#expect(finalized == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func manyDeadPayloadsAreEachDeinitializedOnce(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let log = DeinitLog()
		let kind = heap.registerPayloadKind(DeinitProbe.self)
		var survivors: [ObjRef] = []
		for tag in 0..<60 {
			let ref = heap.allocateWithPayload(type: testNodeType, payload: DeinitProbe(log: log, tag: tag), kind: kind, fieldCount: tag % 3)
			if tag % 5 == 0 {
				keepAlive(&heap, ref)
				survivors.append(ref)
			}
		}
		heap.collect()
		heap.collect()
		let deinitialized = log.count
		var tagsIntact = true
		for (position, ref) in survivors.enumerated() {
			if heap.payload(of: ref, as: DeinitProbe.self).pointee.tag != position * 5 {
				tagsIntact = false
			}
		}
		#expect(deinitialized == 48)
		#expect(tagsIntact)
	}

	@Test(arguments: HeapMode.allCases)
	func largeObjectPayloadIsDeinitialized(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let log = DeinitLog()
		let kind = heap.registerPayloadKind(DeinitProbe.self)
		_ = heap.allocateWithPayload(type: testNodeType, payload: DeinitProbe(log: log, tag: 1), kind: kind, fieldCount: 1100)
		heap.collect()
		let count = log.count
		#expect(count == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func payloadObjectKeepsItsFieldsAlive(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let log = DeinitLog()
		let kind = heap.registerPayloadKind(DeinitProbe.self)
		let holder = heap.allocateWithPayload(type: testNodeType, payload: DeinitProbe(log: log, tag: 1), kind: kind, fieldCount: 2)
		keepAlive(&heap, holder)
		let child = heap.allocate(type: testNodeType, fieldCount: 1)
		heap.setField(holder, 1, .object(child))
		heap.collect()
		let childAlive = heap.isLiveObject(child)
		let fieldValue = heap.field(holder, 1)
		let tag = heap.payload(of: holder, as: DeinitProbe.self).pointee.tag
		#expect(childAlive)
		#expect(fieldValue == .object(child))
		#expect(tag == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func payloadsAreDeinitializedWhenTheHeapIsDestroyed(mode: HeapMode) throws {
		let log = DeinitLog()
		try destroyHeapHoldingProbes(mode: mode, log: log)
		// Whether a probe died in a sweep or at teardown, each one was
		// deinitialized once.
		#expect(log.count == 4)
	}

	@Test func stringsAreDeinitializedWhenTheHeapIsDestroyed() throws {
		// The observable part is that destruction neither crashes nor leaves a
		// cell half-handled; a run under a leak checker is what shows a leak.
		var heap = try Heap(configuration: plainConfiguration())
		for index in 0..<100 {
			let value = heap.makeStr(String(repeating: "s", count: 50 + index))
			if index % 2 == 0 {
				keepAlive(&heap, value.ref)
			}
		}
		let allocated = heap.statistics.allocatedObjects
		#expect(allocated == 100)
	}
}
