// The image of a heap: everything a heap holds, kept apart from it, and the
// way to give another heap the same content.
//
// A reference is the number of a granule, so the bytes of the cells mean
// the same in any heap of the same shape: an image is a copy of the two
// spaces with the tables that describe them. Two things in a cell are tied
// to one heap and are set right for every heap an image is placed in:
//
// - a Swift payload owns what it refers to, so every heap, and the image
//   itself, gets a payload of its own (`PayloadCopier`);
// - the entry of code, in a code object and in every closure of it, holds
//   the address of the constant pool, which lies in the heap.
//
// An image never changes once it is made, and placing it reads it only:
// heaps of several threads can be filled from one image at the same time.

import Darwin

final class HeapImage: @unchecked Sendable {
	let configuration: HeapConfiguration
	let reservedGranules: Int
	let smallTop: Int
	let largeBottom: Int
	let smallHighWater: Int
	let largeLowWater: Int
	// The granules `0 ..< smallTop`.
	let small: UnsafeMutableRawPointer
	// The granules `largeBottom ..< reservedGranules`. Of a free run that
	// holds no poison only the first granule is kept: the rest is memory
	// the heap may have given back to the system.
	let large: UnsafeMutableRawPointer
	let largeRecords: [LargeRecord]
	let freeLargeRecords: Int
	let freeHeads: [UInt32]
	let freeTails: [UInt32]
	let nonEmptyClasses: UInt64
	let allocatedSinceCollection: Int
	let threshold: Int
	let statistics: HeapStatistics
	let permanentRoots: [Value]
	let permanentFreeHead: Int
	let permanentLive: Int
	// The payload kinds of the heap the image was made of, the first
	// registered kind first.
	let entries: [PayloadEntry]
	// The cells whose Swift payload the image owns, and the code objects
	// and closures. Filled while the image is made, and only read
	// afterwards.
	var payloadCells: [UInt32] = []
	var codeCells: [UInt32] = []

	// Copies the bytes and the tables. The Swift payloads in the copy are
	// plain memory until `Heap.makeImage` has given the image its own.
	init(of heap: borrowing Heap) {
		configuration = heap.configuration
		reservedGranules = heap.reservedGranules
		smallTop = heap.smallTop
		largeBottom = heap.largeBottom
		smallHighWater = heap.smallHighWater
		largeLowWater = heap.largeLowWater
		let smallMemory = UnsafeMutableRawPointer.allocate(byteCount: max(heap.smallTop, 1) << 4, alignment: Heap.granuleBytes)
		smallMemory.copyMemory(from: heap.base, byteCount: heap.smallTop << 4)
		small = smallMemory
		// The allocation spans the whole space; the parts that are not
		// kept are never touched, so they cost address space only.
		let largeMemory = UnsafeMutableRawPointer.allocate(
			byteCount: max(heap.reservedGranules - heap.largeBottom, 1) << 4, alignment: Heap.granuleBytes)
		var records: [LargeRecord] = []
		records.reserveCapacity(heap.largeCount)
		var index = 0
		while index < heap.largeCount {
			let record = heap.largeRecords[index]
			records.append(record)
			let bytes = HeapImage.keptBytes(of: record, poisoned: heap.configuration.poisonFreedCells)
			(largeMemory + ((Int(record.start) - heap.largeBottom) << 4)).copyMemory(
				from: heap.base + (Int(record.start) << 4), byteCount: bytes)
			index += 1
		}
		large = largeMemory
		largeRecords = records
		freeLargeRecords = heap.freeLargeRecords
		freeHeads = Array(UnsafeBufferPointer(start: heap.freeHeads, count: Heap.sizeClassCount))
		freeTails = Array(UnsafeBufferPointer(start: heap.freeTails, count: Heap.sizeClassCount))
		nonEmptyClasses = heap.nonEmptyClasses
		allocatedSinceCollection = heap.allocatedSinceCollection
		threshold = heap.threshold
		statistics = heap.statistics
		permanentRoots = Array(UnsafeBufferPointer(start: heap.permanentRoots, count: heap.permanentHighWater))
		permanentFreeHead = heap.permanentFreeHead
		permanentLive = heap.permanentLive
		var kinds: [PayloadEntry] = []
		index = 1
		while index < heap.payloadKindCount {
			kinds.append(heap.payloadEntries[index])
			index += 1
		}
		entries = kinds
	}

	// Makes an image of parts that were read from somewhere else
	// (`Heap.decodeImage`). The image takes the two pieces of memory
	// over. No cell owns a Swift payload yet: whoever fills the payloads
	// in adds their cells to `payloadCells` one by one.
	init(
		configuration: HeapConfiguration,
		reservedGranules: Int,
		smallTop: Int,
		largeBottom: Int,
		smallHighWater: Int,
		largeLowWater: Int,
		small: UnsafeMutableRawPointer,
		large: UnsafeMutableRawPointer,
		largeRecords: [LargeRecord],
		freeLargeRecords: Int,
		freeHeads: [UInt32],
		freeTails: [UInt32],
		nonEmptyClasses: UInt64,
		allocatedSinceCollection: Int,
		threshold: Int,
		statistics: HeapStatistics,
		permanentRoots: [Value],
		permanentFreeHead: Int,
		permanentLive: Int,
		entries: [PayloadEntry]
	) {
		self.configuration = configuration
		self.reservedGranules = reservedGranules
		self.smallTop = smallTop
		self.largeBottom = largeBottom
		self.smallHighWater = smallHighWater
		self.largeLowWater = largeLowWater
		self.small = small
		self.large = large
		self.largeRecords = largeRecords
		self.freeLargeRecords = freeLargeRecords
		self.freeHeads = freeHeads
		self.freeTails = freeTails
		self.nonEmptyClasses = nonEmptyClasses
		self.allocatedSinceCollection = allocatedSinceCollection
		self.threshold = threshold
		self.statistics = statistics
		self.permanentRoots = permanentRoots
		self.permanentFreeHead = permanentFreeHead
		self.permanentLive = permanentLive
		self.entries = entries
	}

	deinit {
		for granule in payloadCells {
			let header = pointer(toGranule: Int(granule)).load(as: ObjectHeader.self)
			entries[Int(header.payloadKind.raw) - 1].finalize(pointer(toGranule: Int(granule) + 1 + Int(header.fieldCount)))
		}
		small.deallocate()
		large.deallocate()
	}

	// How much of a run of the large space an image keeps, in bytes.
	static func keptBytes(of record: LargeRecord, poisoned: Bool) -> Int {
		if record.state == LargeRecord.free && !poisoned {
			return Heap.granuleBytes
		}
		return Int(record.granules) << 4
	}

	// Where the image keeps a granule of one of the two spaces.
	func pointer(toGranule granule: Int) -> UnsafeMutableRawPointer {
		if granule < smallTop {
			return small + (granule << 4)
		}
		return large + ((granule - largeBottom) << 4)
	}

	// The memory the image holds, in bytes; for measurements.
	var byteCount: Int {
		var bytes = smallTop << 4
		for record in largeRecords {
			bytes += HeapImage.keptBytes(of: record, poisoned: configuration.poisonFreedCells)
		}
		return bytes
	}
}

// MARK: - Making and placing an image

extension Heap {
	// The first granule of every object that owns a Swift payload or
	// holds the entry of code: what an image has to set right.
	func cellsTiedToHeap() -> [UInt32] {
		var cells: [UInt32] = []
		var granule = Heap.firstGranule
		while granule < smallTop {
			let header = headerPointer(granule).pointee
			if header.isObject && Heap.isTiedToHeap(header) {
				cells.append(UInt32(granule))
			}
			granule += Int(header.sizeGranules)
		}
		var index = 0
		while index < largeCount {
			if largeRecords[index].state == LargeRecord.live {
				let start = Int(largeRecords[index].start)
				if Heap.isTiedToHeap(headerPointer(start).pointee) {
					cells.append(UInt32(start))
				}
			}
			index += 1
		}
		return cells
	}

	static func isTiedToHeap(_ header: ObjectHeader) -> Bool {
		header.isFinalizable || Heap.holdsCodeEntry(header)
	}

	// True for a closure: its plain bytes are a copy of the entry of its
	// code. A code object keeps the entry in its Swift payload.
	static func holdsCodeEntry(_ header: ObjectHeader) -> Bool {
		header.payloadKind.raw == PayloadKind.closure.raw && !header.isTypeObject
			&& Int(header.sizeGranules) > Int(header.fieldCount) + 1
	}

	// The address the entry of code in a cell has to give for its constant
	// pool in this heap: the fields of the code object. Nil for a closure
	// whose first field is not a code object.
	func constantPool(ofCellAt granule: Int) -> UnsafeRawPointer? {
		let header = headerPointer(granule).pointee
		if header.payloadKind.raw == PayloadKind.code.raw {
			return UnsafeRawPointer(base + ((granule + 1) << 4))
		}
		guard Int(header.fieldCount) > ClosureLayout.code else {
			return nil
		}
		let code = base.load(fromByteOffset: (granule + 1 + ClosureLayout.code) << 4, as: Value.self)
		guard code.isObject else {
			return nil
		}
		let codeGranule = Int(code.ref.index)
		let inSpaces = (codeGranule >= Heap.firstGranule && codeGranule < smallTop) || (codeGranule >= largeBottom && codeGranule < reservedGranules)
		guard inSpaces, headerPointer(codeGranule).pointee.payloadKind.raw == PayloadKind.code.raw else {
			return nil
		}
		return UnsafeRawPointer(base + ((codeGranule + 1) << 4))
	}

	// Makes the image of the heap as it is. The heap should have been
	// collected just before: what is dead goes into the image too.
	//
	// Fails when a live cell holds a Swift payload that cannot be copied,
	// or an entry of code that does not lead to the code of its own cell.
	func makeImage() throws(SnapshotRefusal) -> HeapImage {
		precondition(!isCollecting, "an image made from inside a collection")
		let image = HeapImage(of: self)
		for cell in cellsTiedToHeap() {
			let granule = Int(cell)
			let header = headerPointer(granule).pointee
			let payload = granule + 1 + Int(header.fieldCount)
			let kind = header.payloadKind.raw
			if header.isFinalizable {
				guard let copy = payloadEntries[Int(kind)].copy else {
					throw SnapshotRefusal.uncopyablePayload(kind: kind)
				}
				// From here on the image owns the payload: when a later
				// cell is refused, the image goes and takes it along.
				guard copy(UnsafeRawPointer(base + (payload << 4)), image.pointer(toGranule: payload)) else {
					throw SnapshotRefusal.payloadInUse(kind: kind)
				}
				image.payloadCells.append(cell)
			}
			if kind == PayloadKind.code.raw || Heap.holdsCodeEntry(header) {
				let entry = base + (payload << 4)
				guard let pool = constantPool(ofCellAt: granule), UnsafeRawPointer(CodeEntry.constants(entry)) == pool else {
					throw SnapshotRefusal.foreignCodeEntry
				}
				image.codeCells.append(cell)
			}
		}
		return image
	}

	// Why the image cannot be placed in this heap; nil when it can.
	func refusal(toPlace image: HeapImage) -> SnapshotRefusal? {
		if shadowTop != 0 {
			return .scopedRootsInUse(count: shadowTop)
		}
		guard configuration == image.configuration, reservedGranules == image.reservedGranules,
			payloadKindCount - 1 == image.entries.count
		else {
			return .heapMismatch
		}
		var index = 0
		while index < image.entries.count {
			if payloadEntries[index + 1].stride != image.entries[index].stride {
				return .heapMismatch
			}
			index += 1
		}
		return nil
	}

	// Replaces everything the heap holds by the content of an image for
	// which `refusal(toPlace:)` is nil. The roots outside the heap (root
	// sources) stay registered as they are: whoever owns them makes them
	// agree with the new content before the next collection.
	mutating func place(_ image: HeapImage) {
		precondition(!isCollecting && shadowTop == 0, "an image placed in a heap that is in use")
		// What the heap held goes first: the bytes of its payloads are
		// about to be written over.
		Heap.finalizeAllPayloads(
			base: base,
			smallTop: smallTop,
			largeRecords: largeRecords,
			largeCount: largeCount,
			payloadEntries: payloadEntries
		)

		base.copyMemory(from: image.small, byteCount: image.smallTop << 4)
		for record in image.largeRecords {
			let start = Int(record.start)
			let bytes = HeapImage.keptBytes(of: record, poisoned: configuration.poisonFreedCells)
			(base + (start << 4)).copyMemory(from: image.pointer(toGranule: start), byteCount: bytes)
		}
		smallTop = image.smallTop
		largeBottom = image.largeBottom
		// Whatever either state has written is no longer known to be zero.
		smallHighWater = max(smallHighWater, image.smallHighWater)
		largeLowWater = min(largeLowWater, image.largeLowWater)

		var index = 0
		while index < Heap.sizeClassCount {
			freeHeads[index] = image.freeHeads[index]
			freeTails[index] = image.freeTails[index]
			index += 1
		}
		nonEmptyClasses = image.nonEmptyClasses

		if image.largeRecords.count > largeCapacity {
			largeRecords.deallocate()
			largeCapacity = image.largeRecords.count
			largeRecords = UnsafeMutablePointer<LargeRecord>.allocate(capacity: largeCapacity)
		}
		index = 0
		while index < image.largeRecords.count {
			largeRecords[index] = image.largeRecords[index]
			index += 1
		}
		largeCount = image.largeRecords.count
		freeLargeRecords = image.freeLargeRecords

		allocatedSinceCollection = image.allocatedSinceCollection
		threshold = image.threshold
		statistics = image.statistics
		markCount = 0

		if image.permanentRoots.count > permanentCapacity {
			permanentRoots.deallocate()
			permanentCapacity = image.permanentRoots.count
			permanentRoots = UnsafeMutablePointer<Value>.allocate(capacity: permanentCapacity)
		}
		index = 0
		while index < image.permanentRoots.count {
			permanentRoots[index] = image.permanentRoots[index]
			index += 1
		}
		permanentHighWater = image.permanentRoots.count
		permanentFreeHead = image.permanentFreeHead
		permanentLive = image.permanentLive

		for cell in image.payloadCells {
			let granule = Int(cell)
			let header = headerPointer(granule).pointee
			let payload = granule + 1 + Int(header.fieldCount)
			let copy = image.entries[Int(header.payloadKind.raw) - 1].copy
			let copied = copy?(UnsafeRawPointer(image.pointer(toGranule: payload)), base + (payload << 4)) ?? false
			precondition(copied, "a payload of a heap image cannot be copied")
		}
		for cell in image.codeCells {
			let granule = Int(cell)
			let payload = granule + 1 + Int(headerPointer(granule).pointee.fieldCount)
			guard let pool = constantPool(ofCellAt: granule) else {
				fatalError("RakuKit heap: a heap image holds code without a constant pool")
			}
			// The second word of the entry, see `CodeEntry`.
			base.storeBytes(of: pool, toByteOffset: (payload << 4) + 8, as: UnsafeRawPointer.self)
		}
	}
}

// MARK: - Digest

extension Heap {
	// The content of one object: header, fields, and what lies behind
	// them by its meaning. Addresses are passed by.
	func digestObject(at granule: Int, into hasher: inout StateHasher) {
		let header = headerPointer(granule).pointee
		let fieldCount = Int(header.fieldCount)
		hasher.combineWords(base + (granule << 4), count: 2 + 2 * fieldCount)
		let payload = base + ((granule + 1 + fieldCount) << 4)
		let payloadWords = 2 * (Int(header.sizeGranules) - 1 - fieldCount)
		let kind = header.payloadKind.raw
		if header.isFinalizable {
			if kind == PayloadKind.str.raw {
				let text = payload.assumingMemoryBound(to: StrPayload.self)
				hasher.combine(text.pointee.string)
				hasher.combine(text.pointee.graphemeCount)
			} else if kind == PayloadKind.code.raw {
				Heap.digestCode(payload.assumingMemoryBound(to: CodePayload.self), into: &hasher)
			}
			// Any other payload is told by its kind, which the header
			// holds.
		} else if kind == PayloadKind.dispatcher.raw || Heap.holdsCodeEntry(header) {
			// The entry of code starts with two addresses.
			if payloadWords > 2 {
				hasher.combineWords(payload + 16, count: payloadWords - 2)
			}
		} else if payloadWords > 0 {
			hasher.combineWords(payload, count: payloadWords)
		}
	}

	static func digestCode(_ code: UnsafeMutablePointer<CodePayload>, into hasher: inout StateHasher) {
		let payload = code.pointee
		hasher.combine(Int(payload.entry.registerCount))
		hasher.combine(Int(payload.entry.parameterCount))
		hasher.combine(Int(payload.instructionCount))
		hasher.combine(Int(payload.requiredParameterCount))
		hasher.combine(Int(payload.positionalCount))
		hasher.combine(Int(payload.slotCount))
		hasher.combine(payload.signatureFlags)
		hasher.combine(Int(payload.returnRegister))
		hasher.combine(Int(payload.dynamicCount))
		hasher.combine(Int(payload.captureCount))
		hasher.combine(Int(payload.handlerCount))
		hasher.combine(Int(payload.leaveCount))
		hasher.combine(payload.closureType.raw)
		hasher.combine(Int(payload.matchRegister))
		hasher.combine(payload.owner.name)
		hasher.combine(payload.owner.sourceName)
		hasher.combine(payload.owner.returnType.raw)
		let notes = payload.owner.signatureNotes
		hasher.combine(Int(notes.multiInvocantCount))
		hasher.combine(Int(notes.returnConstraint))
		hasher.combine(notes.returnsValue)
		hasher.combine(notes.returnShown)
		hasher.combine(payload.owner.parameters.count)
		for parameter in payload.owner.parameters {
			hasher.combine(parameter)
		}
		hasher.combineWords(UnsafeRawPointer(payload.entry.instructions), count: Int(payload.instructionCount))
		for line in payload.owner.lines {
			hasher.combine(line)
		}
		var index = 0
		while index < Int(payload.captureCount) {
			hasher.combine(payload.captureSources[index])
			index += 1
		}
		index = 0
		while index < Int(payload.dynamicCount) {
			let dynamic = payload.dynamics[index]
			hasher.combine(dynamic.start)
			hasher.combine(dynamic.end)
			hasher.combine(dynamic.name)
			hasher.combine(Int(dynamic.register))
			hasher.combine(Int(dynamic.isBoxed))
			hasher.combine(Int(dynamic.isAlways))
			index += 1
		}
	}

	// One cell of the small space: an object by its content, any other
	// cell by its header. What a freed cell still holds is not state.
	func digestSmallCell(at granule: Int, into hasher: inout StateHasher) {
		if headerPointer(granule).pointee.isObject {
			digestObject(at: granule, into: &hasher)
		} else {
			hasher.combineWords(base + (granule << 4), count: 2)
		}
	}

	func digestLargeRecord(_ index: Int, into hasher: inout StateHasher) {
		let record = largeRecords[index]
		hasher.combine(record.start)
		hasher.combine(record.granules)
		hasher.combine(Int(record.state))
		hasher.combine(Int(record.age))
		if record.state == LargeRecord.live {
			digestObject(at: Int(record.start), into: &hasher)
		}
	}

	// Every cell of the two spaces, the free lists and the counters.
	func digestCells(into hasher: inout StateHasher) {
		hasher.combine(smallTop)
		hasher.combine(largeBottom)
		hasher.combine(smallHighWater)
		hasher.combine(largeLowWater)
		var granule = Heap.firstGranule
		while granule < smallTop {
			digestSmallCell(at: granule, into: &hasher)
			granule += Int(headerPointer(granule).pointee.sizeGranules)
		}
		hasher.combine(largeCount)
		hasher.combine(freeLargeRecords)
		var index = 0
		while index < largeCount {
			digestLargeRecord(index, into: &hasher)
			index += 1
		}
		index = 0
		while index < Heap.sizeClassCount {
			hasher.combine(freeHeads[index])
			hasher.combine(freeTails[index])
			index += 1
		}
		hasher.combine(nonEmptyClasses)
		hasher.combine(allocatedSinceCollection)
		hasher.combine(threshold)
		hasher.combine(statistics.collections)
		hasher.combine(statistics.allocatedObjects)
		hasher.combine(statistics.allocatedBytes)
		hasher.combine(statistics.freedObjects)
		hasher.combine(statistics.finalizedPayloads)
		hasher.combine(statistics.liveObjectsAfterLastCollection)
		hasher.combine(statistics.liveBytesAfterLastCollection)
		hasher.combine(statistics.markStackHighWater)
	}

	// The permanent root table, free slots and their links included: the
	// numbers of the slots are part of the state.
	func digestPermanentRoots(into hasher: inout StateHasher) {
		hasher.combine(permanentHighWater)
		hasher.combine(permanentFreeHead)
		hasher.combine(permanentLive)
		hasher.combineWords(UnsafeRawPointer(permanentRoots), count: 2 * permanentHighWater)
	}

	// The first granule at which the cells of two heaps differ, in the
	// small space first; nil when all of them agree.
	func firstDifferingCell(from other: borrowing Heap) -> Int? {
		var granule = Heap.firstGranule
		while granule < smallTop && granule < other.smallTop {
			var mine = StateHasher()
			var theirs = StateHasher()
			digestSmallCell(at: granule, into: &mine)
			other.digestSmallCell(at: granule, into: &theirs)
			if mine.low != theirs.low || mine.high != theirs.high {
				return granule
			}
			granule += Int(headerPointer(granule).pointee.sizeGranules)
		}
		if smallTop != other.smallTop {
			return granule
		}
		var index = 0
		while index < largeCount && index < other.largeCount {
			var mine = StateHasher()
			var theirs = StateHasher()
			digestLargeRecord(index, into: &mine)
			other.digestLargeRecord(index, into: &theirs)
			if mine.low != theirs.low || mine.high != theirs.high {
				return Int(largeRecords[index].start)
			}
			index += 1
		}
		if largeCount != other.largeCount {
			return largeBottom
		}
		return nil
	}
}
