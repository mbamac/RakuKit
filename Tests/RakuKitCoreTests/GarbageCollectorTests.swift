// Tests of the collector: every kind of root, reachability, cycles, deep
// structures, the threshold, collection on demand and the stress mode.
//
// Tests whose outcome does not depend on the mode run in both configurations.
// Tests of the threshold and of cell reuse use an explicit plain
// configuration, because the stress mode collects before every allocation.

import Darwin
import RakuKitCore
import Testing

// State shared with a root scanner through its context pointer.
private struct ScanState {
	var buffer: UnsafeMutablePointer<Value>
	var count: Int
	var scans: Int
}

private let scanBufferCount = 8

private func countingScanner(_ context: UnsafeMutableRawPointer?, _ heap: inout Heap) {
	guard let context else {
		return
	}
	let state = context.assumingMemoryBound(to: ScanState.self)
	state.pointee.scans += 1
	heap.markRoots(UnsafePointer(state.pointee.buffer), count: state.pointee.count)
}

// A buffer of values owned by the test, reported to the heap by a scanner.
private final class ScannedBuffer {
	let state: UnsafeMutablePointer<ScanState>
	let buffer: UnsafeMutablePointer<Value>
	var sourceID: RootSourceID?

	init() {
		buffer = UnsafeMutablePointer<Value>.allocate(capacity: scanBufferCount)
		buffer.initialize(repeating: .absent, count: scanBufferCount)
		state = UnsafeMutablePointer<ScanState>.allocate(capacity: 1)
		state.initialize(to: ScanState(buffer: buffer, count: scanBufferCount, scans: 0))
	}

	deinit {
		state.deallocate()
		buffer.deallocate()
	}

	var scans: Int { state.pointee.scans }

	func register(in heap: inout Heap) {
		sourceID = heap.addRootSource(context: UnsafeMutableRawPointer(state), scan: countingScanner)
	}

	func unregister(from heap: inout Heap) {
		if let sourceID {
			heap.removeRootSource(sourceID)
		}
		sourceID = nil
	}
}

// A model of a graph of heap objects, kept next to the heap, for the random
// test. The model holds only reachable objects: an object that stops being
// reachable is dropped from the model at once and never touched again.
private struct GraphModel {
	struct Node {
		var ref: ObjRef
		var fieldCount: Int
		var edges: [Int: Int]
		var root: RootIndex?
	}

	let seed: UInt64
	var nodes: [Int: Node] = [:]
	var nextID = 0
	// References that became unreachable since the last allocation; right
	// after an explicit collection none of them may be live.
	var pendingDead: [ObjRef] = []
	var step = 0

	init(seed: UInt64) {
		self.seed = seed
	}

	var context: String { "seed \(seed), step \(step)" }

	func reachableIDs() -> Set<Int> {
		var seen = Set<Int>()
		var work: [Int] = []
		for (id, node) in nodes where node.root != nil {
			seen.insert(id)
			work.append(id)
		}
		while let id = work.popLast() {
			guard let node = nodes[id] else {
				continue
			}
			for target in node.edges.values where !seen.contains(target) {
				seen.insert(target)
				work.append(target)
			}
		}
		return seen
	}

	mutating func pruneUnreachable() {
		let alive = reachableIDs()
		for (id, node) in nodes where !alive.contains(id) {
			pendingDead.append(node.ref)
			nodes[id] = nil
		}
	}

	mutating func allocate(_ heap: inout Heap, rng: inout SplitMix64) {
		let shape = Int.random(in: 0..<40, using: &rng)
		var fieldCount = Int.random(in: 0...6, using: &rng)
		var payloadBytes = shape < 10 ? Int.random(in: 0...90, using: &rng) : 0
		if shape == 39 {
			// Now and then an object for the large space.
			fieldCount = 1030
			payloadBytes = 0
		}
		let ref = heap.allocate(type: testNodeType, fieldCount: fieldCount, payloadBytes: payloadBytes)
		let root = heap.addPermanentRoot(.object(ref))
		nodes[nextID] = Node(ref: ref, fieldCount: fieldCount, edges: [:], root: root)
		nextID += 1
		// The allocation may have collected and cells may be reused now.
		pendingDead.removeAll()
	}

	mutating func link(_ heap: inout Heap, rng: inout SplitMix64) {
		let ids = Array(nodes.keys).sorted()
		guard let sourceID = ids.randomElement(using: &rng), let source = nodes[sourceID], source.fieldCount > 0 else {
			return
		}
		let field = Int.random(in: 0..<min(source.fieldCount, 8), using: &rng)
		if Int.random(in: 0..<5, using: &rng) == 0 {
			heap.setField(source.ref, field, .absent)
			nodes[sourceID]?.edges[field] = nil
		} else if let targetID = ids.randomElement(using: &rng), let target = nodes[targetID] {
			heap.setField(source.ref, field, .object(target.ref))
			nodes[sourceID]?.edges[field] = targetID
		}
		pruneUnreachable()
	}

	mutating func unroot(_ heap: inout Heap, rng: inout SplitMix64) {
		let rooted = nodes.filter { $0.value.root != nil }.keys.sorted()
		guard let id = rooted.randomElement(using: &rng), let root = nodes[id]?.root else {
			return
		}
		heap.removePermanentRoot(root)
		nodes[id]?.root = nil
		pruneUnreachable()
	}

	mutating func reroot(_ heap: inout Heap, rng: inout SplitMix64) {
		let unrooted = nodes.filter { $0.value.root == nil }.keys.sorted()
		guard let id = unrooted.randomElement(using: &rng), let ref = nodes[id]?.ref else {
			return
		}
		nodes[id]?.root = heap.addPermanentRoot(.object(ref))
	}

	mutating func collectAndVerify(_ heap: inout Heap) {
		heap.collect()
		let tag = context
		let expectedLive = nodes.count
		let liveAfter = heap.statistics.liveObjectsAfterLastCollection
		#expect(liveAfter == expectedLive, "\(tag)")
		for node in nodes.values {
			let alive = heap.isLiveObject(node.ref)
			#expect(alive, "\(tag): a reachable object was freed")
			for field in 0..<min(node.fieldCount, 8) {
				let value = heap.field(node.ref, field)
				var expected = Value.absent
				if let target = node.edges[field], let targetNode = nodes[target] {
					expected = .object(targetNode.ref)
				}
				#expect(value == expected, "\(tag): field \(field) changed")
			}
		}
		for ref in pendingDead {
			let alive = heap.isLiveObject(ref)
			#expect(!alive, "\(tag): an unreachable object survived")
		}
		pendingDead.removeAll()
	}

	mutating func run(_ heap: inout Heap, steps: Int) {
		var rng = SplitMix64(seed: seed)
		for index in 0..<steps {
			step = index
			let choice = Int.random(in: 0..<100, using: &rng)
			if choice < 30 || nodes.isEmpty {
				allocate(&heap, rng: &rng)
			} else if choice < 58 {
				link(&heap, rng: &rng)
			} else if choice < 70 {
				unroot(&heap, rng: &rng)
			} else if choice < 80 {
				reroot(&heap, rng: &rng)
			} else {
				collectAndVerify(&heap)
			}
		}
		collectAndVerify(&heap)
	}
}

enum RandomMode: CaseIterable, Sendable, CustomTestStringConvertible {
	case plain
	case smallThreshold
	case stress

	var testDescription: String {
		switch self {
		case .plain: return "plain"
		case .smallThreshold: return "small threshold"
		case .stress: return "stress"
		}
	}

	var configuration: HeapConfiguration {
		switch self {
		case .plain:
			return plainConfiguration()
		case .smallThreshold:
			var configuration = plainConfiguration()
			configuration.minimumThresholdBytes = 2048
			return configuration
		case .stress:
			return stressConfiguration()
		}
	}
}

@Suite("Garbage collector")
struct GarbageCollectorTests {
	// MARK: Permanent roots

	@Test(arguments: HeapMode.allCases)
	func permanentRootKeepsAnObjectAliveUntilItIsRemoved(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let ref = heap.allocate(type: testNodeType, fieldCount: 1)
		let root = keepAlive(&heap, ref)
		heap.setField(ref, 0, .int(5))
		heap.collect()
		let aliveWhileRooted = heap.isLiveObject(ref)
		let content = heap.field(ref, 0)
		let rootCount = heap.permanentRootCount
		heap.removePermanentRoot(root)
		heap.collect()
		let aliveAfterRemoval = heap.isLiveObject(ref)
		let rootCountAfter = heap.permanentRootCount
		#expect(aliveWhileRooted)
		#expect(content == .int(5))
		#expect(rootCount == 1)
		#expect(!aliveAfterRemoval)
		#expect(rootCountAfter == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func everyReferenceTagKeepsItsObjectAlive(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let asObject = heap.allocate(type: testNodeType)
		_ = heap.addPermanentRoot(.object(asObject))
		let asContainer = heap.allocate(type: testNodeType, fieldCount: 1)
		_ = heap.addPermanentRoot(.container(asContainer))
		let asString = heap.allocate(type: testNodeType)
		_ = heap.addPermanentRoot(.nativeStr(asString))
		heap.collect()
		let objectAlive = heap.isLiveObject(asObject)
		let containerAlive = heap.isLiveObject(asContainer)
		let stringAlive = heap.isLiveObject(asString)
		#expect(objectAlive)
		#expect(containerAlive)
		#expect(stringAlive)
	}

	@Test(arguments: HeapMode.allCases)
	func valuesThatAreNotReferencesKeepNothingAlive(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let ref = heap.allocate(type: testNodeType)
		let index = Int64(ref.index)
		_ = heap.addPermanentRoot(.int(index))
		_ = heap.addPermanentRoot(.nativeInt(index))
		_ = heap.addPermanentRoot(.nativeUInt(UInt64(index)))
		_ = heap.addPermanentRoot(.num(Double(bitPattern: UInt64(index))))
		_ = heap.addPermanentRoot(.bool(true))
		_ = heap.addPermanentRoot(.absent)
		heap.collect()
		let alive = heap.isLiveObject(ref)
		#expect(!alive)
	}

	@Test(arguments: HeapMode.allCases)
	func permanentRootSlotsAreReusedAndReplaced(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let first = heap.allocate(type: testNodeType)
		let slot = keepAlive(&heap, first)
		let second = heap.allocate(type: testNodeType)
		let readBack = heap.permanentRoot(slot)
		heap.setPermanentRoot(slot, to: .object(second))
		heap.collect()
		let firstAlive = heap.isLiveObject(first)
		let secondAlive = heap.isLiveObject(second)
		heap.removePermanentRoot(slot)
		let again = keepAlive(&heap, second)
		#expect(readBack == .object(first))
		#expect(!firstAlive)
		#expect(secondAlive)
		#expect(again == slot)
	}

	@Test(arguments: HeapMode.allCases)
	func permanentRootTableGrows(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		var refs: [ObjRef] = []
		for _ in 0..<300 {
			let ref = heap.allocate(type: testNodeType)
			keepAlive(&heap, ref)
			refs.append(ref)
		}
		heap.collect()
		let count = heap.permanentRootCount
		var survivors = 0
		for ref in refs where heap.isLiveObject(ref) {
			survivors += 1
		}
		#expect(count == 300)
		#expect(survivors == 300)
	}

	// MARK: Scoped roots

	@Test(arguments: HeapMode.allCases)
	func scopedRootKeepsAnObjectAliveUntilTheScopeCloses(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let scope = heap.openScope()
		let ref = heap.allocate(type: testNodeType, fieldCount: 1)
		heap.protect(.object(ref))
		let during = heap.scopedRootCount
		heap.collect()
		let aliveInside = heap.isLiveObject(ref)
		heap.closeScope(scope)
		let after = heap.scopedRootCount
		heap.collect()
		let aliveOutside = heap.isLiveObject(ref)
		#expect(during == 1)
		#expect(aliveInside)
		#expect(after == 0)
		#expect(!aliveOutside)
	}

	@Test(arguments: HeapMode.allCases)
	func nestedScopesReleaseOnlyTheirOwnRoots(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let outer = heap.openScope()
		let outerRef = heap.allocate(type: testNodeType)
		heap.protect(.object(outerRef))
		let inner = heap.openScope()
		let innerRef = heap.allocate(type: testNodeType)
		heap.protect(.object(innerRef))
		let depth = heap.scopedRootCount
		heap.closeScope(inner)
		heap.collect()
		let outerAlive = heap.isLiveObject(outerRef)
		let innerAlive = heap.isLiveObject(innerRef)
		let remaining = heap.scopedRootCount
		heap.closeScope(outer)
		heap.collect()
		let outerAliveLater = heap.isLiveObject(outerRef)
		#expect(depth == 2)
		#expect(outerAlive)
		#expect(!innerAlive)
		#expect(remaining == 1)
		#expect(!outerAliveLater)
	}

	@Test(arguments: HeapMode.allCases)
	func closingAScopeFreesItsSlotsForReuse(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let first = heap.openScope()
		let firstRoot = heap.protect(.int(1))
		let firstPointer = heap.scopedRootPointer(firstRoot)
		heap.closeScope(first)
		let second = heap.openScope()
		let secondRoot = heap.protect(.int(2))
		let secondPointer = heap.scopedRootPointer(secondRoot)
		let value = heap.scopedRoot(secondRoot)
		heap.closeScope(second)
		let count = heap.scopedRootCount
		#expect(firstPointer == secondPointer)
		#expect(value == .int(2))
		#expect(count == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func scopedRootsAreAdjacentAndCanBeReplaced(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let scope = heap.openScope()
		let a = heap.allocate(type: testNodeType)
		let first = heap.protect(.object(a))
		let b = heap.allocate(type: testNodeType)
		heap.protect(.object(b))
		let c = heap.allocate(type: testNodeType)
		heap.protect(.object(c))
		let block = heap.scopedRootPointer(first)
		#expect(block[0] == .object(a))
		#expect(block[1] == .object(b))
		#expect(block[2] == .object(c))
		// Replacing the first root lets its object go.
		heap.setScopedRoot(first, to: .absent)
		heap.collect()
		let aAlive = heap.isLiveObject(a)
		let bAlive = heap.isLiveObject(b)
		let cAlive = heap.isLiveObject(c)
		heap.closeScope(scope)
		#expect(!aAlive)
		#expect(bAlive)
		#expect(cAlive)
	}

	// MARK: Root sources

	@Test(arguments: HeapMode.allCases)
	func rootSourceKeepsWhatItReports(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let scanned = ScannedBuffer()
		scanned.register(in: &heap)
		let registered = heap.registeredRootSourceCount
		let kept = heap.allocate(type: testNodeType, fieldCount: 1)
		scanned.buffer[3] = .object(kept)
		let dropped = heap.allocate(type: testNodeType)
		heap.collect()
		let keptAlive = heap.isLiveObject(kept)
		let droppedAlive = heap.isLiveObject(dropped)
		scanned.buffer[3] = .absent
		heap.collect()
		let keptAfterClearing = heap.isLiveObject(kept)
		scanned.unregister(from: &heap)
		let after = heap.registeredRootSourceCount
		#expect(registered == 1)
		#expect(keptAlive)
		#expect(!droppedAlive)
		#expect(!keptAfterClearing)
		#expect(after == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func removedRootSourceIsNotScannedAnyMore(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let scanned = ScannedBuffer()
		scanned.register(in: &heap)
		heap.collect()
		let scansWhileRegistered = scanned.scans
		scanned.unregister(from: &heap)
		let ref = heap.allocate(type: testNodeType)
		scanned.buffer[0] = .object(ref)
		heap.collect()
		let alive = heap.isLiveObject(ref)
		let scansAfter = scanned.scans
		#expect(scansWhileRegistered >= 1)
		#expect(scansAfter == scansWhileRegistered)
		#expect(!alive)
	}

	@Test func rootSourceIsScannedOncePerCollection() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let scanned = ScannedBuffer()
		scanned.register(in: &heap)
		heap.collect()
		heap.collect()
		heap.collect()
		let scans = scanned.scans
		scanned.unregister(from: &heap)
		#expect(scans == 3)
	}

	@Test(arguments: HeapMode.allCases)
	func severalRootSourcesAreAllScanned(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let one = ScannedBuffer()
		let two = ScannedBuffer()
		one.register(in: &heap)
		two.register(in: &heap)
		let count = heap.registeredRootSourceCount
		let a = heap.allocate(type: testNodeType)
		one.buffer[0] = .object(a)
		let b = heap.allocate(type: testNodeType)
		two.buffer[7] = .container(b)
		heap.collect()
		let aAlive = heap.isLiveObject(a)
		let bAlive = heap.isLiveObject(b)
		one.unregister(from: &heap)
		two.unregister(from: &heap)
		#expect(count == 2)
		#expect(aAlive)
		#expect(bAlive)
	}

	// MARK: Reachability

	@Test(arguments: HeapMode.allCases)
	func objectsReachableThroughFieldsSurvive(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let nodes = makeList(&heap, length: 200)
		keepAlive(&heap, nodes[0])
		heap.collect()
		let liveCount = heap.statistics.liveObjectsAfterLastCollection
		var allLive = true
		for node in nodes where !heap.isLiveObject(node) {
			allLive = false
		}
		#expect(liveCount == 200)
		#expect(allLive)
	}

	@Test(arguments: HeapMode.allCases)
	func cuttingAChainFreesItsTail(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let nodes = makeList(&heap, length: 100)
		keepAlive(&heap, nodes[0])
		heap.setField(nodes[39], 0, .absent)
		heap.collect()
		var liveHead = 0
		var liveTail = 0
		for (index, node) in nodes.enumerated() {
			if heap.isLiveObject(node) {
				if index < 40 {
					liveHead += 1
				} else {
					liveTail += 1
				}
			}
		}
		let liveCount = heap.statistics.liveObjectsAfterLastCollection
		let freed = heap.statistics.freedObjects
		#expect(liveHead == 40)
		#expect(liveTail == 0)
		#expect(liveCount == 40)
		#expect(freed == 60)
	}

	@Test(arguments: HeapMode.allCases)
	func unreachableObjectsDisappear(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		var refs: [ObjRef] = []
		for _ in 0..<50 {
			refs.append(heap.allocate(type: testNodeType, fieldCount: 2))
		}
		heap.collect()
		var survivors = 0
		for ref in refs where heap.isLiveObject(ref) {
			survivors += 1
		}
		let freed = heap.statistics.freedObjects
		#expect(survivors == 0)
		#expect(freed == 50)
	}

	@Test(arguments: HeapMode.allCases)
	func deadCyclesAreCollected(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let scope = heap.openScope()
		let a = heap.allocate(type: testNodeType, fieldCount: 1)
		heap.protect(.object(a))
		let b = heap.allocate(type: testNodeType, fieldCount: 1)
		heap.protect(.object(b))
		let selfLoop = heap.allocate(type: testNodeType, fieldCount: 1)
		heap.setField(a, 0, .object(b))
		heap.setField(b, 0, .object(a))
		heap.setField(selfLoop, 0, .object(selfLoop))
		heap.collect()
		let cycleAliveWhileProtected = heap.isLiveObject(a) && heap.isLiveObject(b)
		heap.closeScope(scope)
		heap.collect()
		let aAlive = heap.isLiveObject(a)
		let bAlive = heap.isLiveObject(b)
		let loopAlive = heap.isLiveObject(selfLoop)
		#expect(cycleAliveWhileProtected)
		#expect(!aAlive)
		#expect(!bAlive)
		#expect(!loopAlive)
	}

	@Test(arguments: HeapMode.allCases)
	func reachableCycleSurvivesAndIsMarkedOnce(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let scope = heap.openScope()
		let a = heap.allocate(type: testNodeType, fieldCount: 2)
		heap.protect(.object(a))
		let b = heap.allocate(type: testNodeType, fieldCount: 2)
		heap.setField(a, 0, .object(b))
		heap.setField(b, 0, .object(a))
		heap.setField(a, 1, .object(a))
		heap.setField(b, 1, .object(b))
		heap.collect()
		let aAlive = heap.isLiveObject(a)
		let bAlive = heap.isLiveObject(b)
		let liveCount = heap.statistics.liveObjectsAfterLastCollection
		heap.closeScope(scope)
		#expect(aAlive)
		#expect(bAlive)
		#expect(liveCount == 2)
	}

	@Test(arguments: HeapMode.allCases)
	func sharedObjectIsCountedOnce(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let scope = heap.openScope()
		let top = heap.allocate(type: testNodeType, fieldCount: 2)
		heap.protect(.object(top))
		let left = heap.allocate(type: testNodeType, fieldCount: 1)
		heap.setField(top, 0, .object(left))
		let right = heap.allocate(type: testNodeType, fieldCount: 1)
		heap.setField(top, 1, .object(right))
		let shared = heap.allocate(type: testNodeType)
		heap.setField(left, 0, .object(shared))
		heap.setField(right, 0, .object(shared))
		heap.collect()
		let liveCount = heap.statistics.liveObjectsAfterLastCollection
		let sharedAlive = heap.isLiveObject(shared)
		heap.closeScope(scope)
		#expect(liveCount == 4)
		#expect(sharedAlive)
	}

	@Test(arguments: HeapMode.allCases)
	func objectWithManyFieldsKeepsAllItsChildren(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let width = 1500
		let parent = heap.allocate(type: testNodeType, fieldCount: width)
		keepAlive(&heap, parent)
		for index in 0..<width {
			let child = heap.allocate(type: testNodeType)
			heap.setField(parent, index, .object(child))
		}
		heap.collect()
		let liveCount = heap.statistics.liveObjectsAfterLastCollection
		#expect(liveCount == width + 1)
	}

	@Test(arguments: HeapMode.allCases)
	func largeObjectsAreCollectedLikeSmallOnes(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let kept = heap.allocate(type: testNodeType, fieldCount: 2000)
		let root = keepAlive(&heap, kept)
		let lost = heap.allocate(type: testNodeType, fieldCount: 2000)
		heap.collect()
		let keptAlive = heap.isLiveObject(kept)
		let lostAlive = heap.isLiveObject(lost)
		let largeObjects = heap.largeObjectCount
		heap.removePermanentRoot(root)
		heap.collect()
		let keptAliveLater = heap.isLiveObject(kept)
		let largeObjectsLater = heap.largeObjectCount
		#expect(keptAlive)
		#expect(!lostAlive)
		#expect(largeObjects == 1)
		#expect(!keptAliveLater)
		#expect(largeObjectsLater == 0)
	}

	// MARK: Deep structures

	@Test func veryLongListDoesNotOverflowTheNativeStack() throws {
		var heap = try Heap(configuration: plainConfiguration(reservedBytes: 256 << 20))
		let length = 1_000_000
		let nodes = makeList(&heap, length: length)
		let root = keepAlive(&heap, nodes[0])
		heap.collect()
		let liveCount = heap.statistics.liveObjectsAfterLastCollection
		let markDepth = heap.statistics.markStackHighWater
		let lastAlive = heap.isLiveObject(nodes[length - 1])
		#expect(liveCount == length)
		#expect(lastAlive)
		// The traversal uses an explicit stack, and a list never needs more
		// than a few entries of it.
		#expect(markDepth < 16)
		heap.removePermanentRoot(root)
		heap.collect()
		let remaining = heap.statistics.liveObjectsAfterLastCollection
		#expect(remaining == 0)
	}

	@Test func wideObjectFillsTheMarkStack() throws {
		var heap = try Heap(configuration: plainConfiguration())
		// A root with many children, each of them a leaf, forces the mark stack
		// to hold all the children at once.
		let width = 4000
		let parent = heap.allocate(type: testNodeType, fieldCount: width)
		keepAlive(&heap, parent)
		for index in 0..<width {
			let child = heap.allocate(type: testNodeType, fieldCount: 1)
			heap.setField(parent, index, .object(child))
		}
		heap.collect()
		let depth = heap.statistics.markStackHighWater
		let liveCount = heap.statistics.liveObjectsAfterLastCollection
		#expect(depth > 1)
		#expect(liveCount == width + 1)
	}

	@Test func growthDuringListConstructionCollectsWithoutLosingTheList() throws {
		var configuration = plainConfiguration()
		configuration.minimumThresholdBytes = 4096
		var heap = try Heap(configuration: configuration)
		let nodes = makeList(&heap, length: 5000)
		keepAlive(&heap, nodes[0])
		let collections = heap.statistics.collections
		heap.collect()
		let liveCount = heap.statistics.liveObjectsAfterLastCollection
		#expect(collections > 1)
		#expect(liveCount == 5000)
	}

	// MARK: Threshold and collection on demand

	@Test func collectionStartsWhenTheThresholdIsReached() throws {
		var configuration = plainConfiguration()
		configuration.minimumThresholdBytes = 4096
		var heap = try Heap(configuration: configuration)
		let threshold = heap.collectionThresholdBytes
		#expect(threshold == 4096)
		// Cells of four granules: 64 bytes each, so 64 of them reach the limit.
		for _ in 0..<64 {
			_ = heap.allocate(type: testNodeType, fieldCount: 3)
		}
		let collectionsAtLimit = heap.statistics.collections
		let pendingAtLimit = heap.bytesAllocatedSinceCollection
		#expect(collectionsAtLimit == 0)
		#expect(pendingAtLimit == 4096)

		_ = heap.allocate(type: testNodeType, fieldCount: 3)
		let collectionsAfter = heap.statistics.collections
		let pendingAfter = heap.bytesAllocatedSinceCollection
		let freed = heap.statistics.freedObjects
		#expect(collectionsAfter == 1)
		#expect(pendingAfter == 64)
		#expect(freed == 64)
	}

	@Test func nextThresholdFollowsTheLiveHeap() throws {
		var configuration = plainConfiguration()
		configuration.minimumThresholdBytes = 1024
		configuration.liveHeapMultiplier = 2.0
		var heap = try Heap(configuration: configuration)
		for _ in 0..<100 {
			let ref = heap.allocate(type: testNodeType, fieldCount: 3)
			keepAlive(&heap, ref)
		}
		heap.collect()
		let live = heap.statistics.liveBytesAfterLastCollection
		let threshold = heap.collectionThresholdBytes
		#expect(live == 100 * 64)
		#expect(threshold == 2 * 100 * 64)
	}

	@Test func thresholdNeverDropsBelowTheMinimum() throws {
		var configuration = plainConfiguration()
		configuration.minimumThresholdBytes = 8192
		var heap = try Heap(configuration: configuration)
		let ref = heap.allocate(type: testNodeType, fieldCount: 3)
		keepAlive(&heap, ref)
		heap.collect()
		let threshold = heap.collectionThresholdBytes
		#expect(threshold == 8192)
	}

	@Test(arguments: HeapMode.allCases)
	func collectionOnDemandRunsExactlyOnce(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let before = heap.statistics.collections
		heap.collect()
		let after = heap.statistics.collections
		heap.collect()
		let afterTwo = heap.statistics.collections
		#expect(before == 0)
		#expect(after == 1)
		#expect(afterTwo == 2)
	}

	@Test(arguments: HeapMode.allCases)
	func onlyAllocationAndExplicitRequestsCollect(mode: HeapMode) throws {
		var heap = try Heap(configuration: mode.configuration)
		let ref = heap.allocate(type: testNodeType, fieldCount: 2)
		let baseline = heap.statistics.collections
		// Nothing below allocates, so nothing below may collect.
		let root = keepAlive(&heap, ref)
		let scope = heap.openScope()
		heap.protect(.object(ref))
		heap.setField(ref, 0, .int(1))
		_ = heap.field(ref, 0)
		_ = heap.header(of: ref)
		heap.setAux(of: ref, to: 3)
		_ = heap.decont(.container(ref))
		_ = heap.isDefined(.object(ref))
		_ = heap.typeID(of: .object(ref))
		_ = heap.permanentRoot(root)
		heap.closeScope(scope)
		heap.removePermanentRoot(root)
		let afterQuiet = heap.statistics.collections
		#expect(afterQuiet == baseline)
	}

	@Test func plainModeCollectsOnlyAtTheThreshold() throws {
		var heap = try Heap(configuration: plainConfiguration())
		for _ in 0..<500 {
			_ = heap.allocate(type: testNodeType, fieldCount: 2)
		}
		let collections = heap.statistics.collections
		let stale = heap.statistics.freedObjects
		#expect(collections == 0)
		#expect(stale == 0)
	}

	// MARK: Stress mode

	@Test func stressConfigurationTurnsTheStressSettingsOn() {
		let stress = HeapConfiguration.stress
		let plain = HeapConfiguration()
		var enabled = HeapConfiguration()
		enabled.enableStress()
		#expect(stress.collectOnEveryAllocation)
		#expect(stress.poisonFreedCells)
		#expect(stress.quarantineCollections == 32)
		#expect(!plain.collectOnEveryAllocation)
		#expect(!plain.poisonFreedCells)
		#expect(plain.quarantineCollections == 0)
		#expect(enabled == stress)
	}

	@Test(arguments: [
		StressValueCase(value: nil, requested: false),
		StressValueCase(value: "", requested: false),
		StressValueCase(value: "0", requested: false),
		StressValueCase(value: "1", requested: true),
		StressValueCase(value: "2", requested: true),
		StressValueCase(value: "yes", requested: true),
		StressValueCase(value: "true", requested: true),
		StressValueCase(value: "false", requested: true),
		StressValueCase(value: "00", requested: true),
		StressValueCase(value: " ", requested: true),
	])
	func stressRuleAcceptsEveryValueButEmptyAndZero(testCase: StressValueCase) {
		let requested = HeapConfiguration.stressRequested(byEnvironmentValue: testCase.value)
		#expect(requested == testCase.requested, "value \(String(describing: testCase.value))")
	}

	@Test func environmentConfigurationFollowsTheVariable() {
		var value: String? = nil
		if let raw = getenv(HeapConfiguration.stressEnvironmentVariable) {
			value = String(cString: raw)
		}
		let expected = HeapConfiguration.stressRequested(byEnvironmentValue: value)
		let configuration = HeapConfiguration.fromEnvironment()
		#expect(HeapConfiguration.stressEnvironmentVariable == "RAKUKIT_GC_STRESS")
		#expect(configuration.collectOnEveryAllocation == expected)
		#expect(configuration.poisonFreedCells == expected)
		#expect(configuration.reservedBytes == HeapConfiguration().reservedBytes)
		#expect(configuration.minimumThresholdBytes == HeapConfiguration().minimumThresholdBytes)
	}

	@Test func runtimeCreatedWithoutAConfigurationCollectsAsTheVariableSays() throws {
		// The expectation is worked out here, not by the code under test: a
		// run of the whole suite under the variable is only worth something
		// if a runtime created with defaults really collects on every
		// allocation.
		var requested = false
		if let raw = getenv("RAKUKIT_GC_STRESS") {
			let value = String(cString: raw)
			requested = !value.isEmpty && value != "0"
		}
		var runtime = try Runtime()
		let before = runtime.heap.statistics.collections
		for index in 0..<8 {
			let text = runtime.heap.makeStr("text \(index)")
			_ = runtime.heap.addPermanentRoot(text)
		}
		let collections = runtime.heap.statistics.collections - before
		if requested {
			#expect(collections >= 8)
		} else {
			#expect(collections == 0)
		}
	}

	@Test func stressModeCollectsBeforeEveryAllocation() throws {
		var heap = try Heap(configuration: stressConfiguration())
		for round in 1...20 {
			_ = heap.allocate(type: testNodeType, fieldCount: 1)
			let collections = heap.statistics.collections
			#expect(collections == round)
		}
		heap.collect()
		let collections = heap.statistics.collections
		#expect(collections == 21)
	}

	@Test func stressModeFreesGarbageAtTheNextAllocation() throws {
		var heap = try Heap(configuration: stressConfiguration())
		let garbage = heap.allocate(type: testNodeType, fieldCount: 1)
		let aliveRightAfter = heap.isLiveObject(garbage)
		let next = heap.allocate(type: testNodeType, fieldCount: 1)
		let aliveAfterNext = heap.isLiveObject(garbage)
		keepAlive(&heap, next)
		#expect(aliveRightAfter)
		#expect(!aliveAfterNext)
	}

	@Test func plainModeKeepsGarbageUntilACollection() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let garbage = heap.allocate(type: testNodeType, fieldCount: 1)
		_ = heap.allocate(type: testNodeType, fieldCount: 1)
		let stateBefore = heap.cellState(at: garbage)
		heap.collect()
		let stateAfter = heap.cellState(at: garbage)
		#expect(stateBefore == .object)
		#expect(stateAfter != .object)
	}

	@Test func stressModePoisonsAndQuarantinesFreedCells() throws {
		var heap = try Heap(configuration: stressConfiguration())
		let scope = heap.openScope()
		let victim = heap.allocate(type: testNodeType, fieldCount: 3)
		heap.protect(.object(victim))
		heap.setField(victim, 0, .int(0x1234_5678))
		let neighbour = heap.allocate(type: testNodeType, fieldCount: 1)
		keepAlive(&heap, neighbour)
		let cell = heap.cellGranules(fieldCount: 3)
		heap.closeScope(scope)
		heap.collect()
		let state = heap.cellState(at: victim)
		let poisoned = heap.isPoisoned(victim, granules: cell)
		#expect(state == .quarantined)
		#expect(poisoned)

		// A new object does not take the quarantined cell.
		let fresh = heap.allocate(type: testNodeType, fieldCount: 3)
		keepAlive(&heap, fresh)
		#expect(fresh != victim)
		let stateAfterAllocation = heap.cellState(at: victim)
		let stillPoisoned = heap.isPoisoned(victim, granules: cell)
		#expect(stateAfterAllocation == .quarantined)
		#expect(stillPoisoned)
	}

	@Test func quarantinedCellIsReleasedAfterEnoughCollections() throws {
		var heap = try Heap(configuration: stressConfiguration())
		let scope = heap.openScope()
		let victim = heap.allocate(type: testNodeType, fieldCount: 3)
		heap.protect(.object(victim))
		let neighbour = heap.allocate(type: testNodeType, fieldCount: 1)
		keepAlive(&heap, neighbour)
		let cell = heap.cellGranules(fieldCount: 3)
		heap.closeScope(scope)
		heap.collect()
		for _ in 0..<10 {
			heap.collect()
		}
		let stateEarly = heap.cellState(at: victim)
		for _ in 0..<40 {
			heap.collect()
		}
		let stateLate = heap.cellState(at: victim)
		let poisoned = heap.isPoisoned(victim, granules: cell)
		#expect(stateEarly == .quarantined)
		#expect(stateLate == .free)
		#expect(poisoned)
	}

	@Test func stressModePoisonsLargeObjectsToo() throws {
		var heap = try Heap(configuration: stressConfiguration())
		let scope = heap.openScope()
		let victim = heap.allocate(type: testNodeType, fieldCount: 3000)
		heap.protect(.object(victim))
		let cell = heap.cellGranules(fieldCount: 3000)
		heap.closeScope(scope)
		heap.collect()
		let state = heap.cellState(at: victim)
		let poisoned = heap.isPoisoned(victim, granules: cell)
		let largeObjects = heap.largeObjectCount
		#expect(state == .quarantined)
		#expect(poisoned)
		#expect(largeObjects == 0)
	}

	@Test func plainModeDoesNotPoison() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let victim = heap.allocate(type: testNodeType, fieldCount: 3)
		let neighbour = heap.allocate(type: testNodeType, fieldCount: 1)
		keepAlive(&heap, neighbour)
		let cell = heap.cellGranules(fieldCount: 3)
		heap.collect()
		let state = heap.cellState(at: victim)
		let poisoned = heap.isPoisoned(victim, granules: cell)
		#expect(state == .free)
		#expect(!poisoned)
		#expect(Heap.poisonByte == 0xA5)
	}

	// MARK: Cell states

	@Test func cellStateDistinguishesObjectsInteriorsAndUnusedMemory() throws {
		var heap = try Heap(configuration: plainConfiguration())
		let ref = heap.allocate(type: testNodeType, fieldCount: 3)
		keepAlive(&heap, ref)
		let start = heap.cellState(at: ref)
		let inside = heap.cellState(at: ObjRef(index: ref.index + 1))
		let past = heap.cellState(at: ObjRef(index: ref.index + 4))
		let zero = heap.cellState(at: .null)
		let outside = heap.cellState(at: ObjRef(index: UInt32.max))
		#expect(start == .object)
		#expect(inside == .interior)
		#expect(past == .unused)
		#expect(zero == .unused)
		#expect(outside == .unused)
	}

	// MARK: Random graphs

	@Test(arguments: RandomMode.allCases, [UInt64(1), 2, 3, 0xDEAD_BEEF])
	func randomGraphKeepsExactlyTheReachableObjects(mode: RandomMode, seed: UInt64) throws {
		var heap = try Heap(configuration: mode.configuration)
		var model = GraphModel(seed: seed)
		model.run(&heap, steps: 1200)
	}
}

struct StressValueCase: Sendable {
	let value: String?
	let requested: Bool
}
