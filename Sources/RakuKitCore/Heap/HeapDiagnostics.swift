// Read-only views of the heap for tests and diagnostics. Nothing here
// allocates, collects or changes the heap, and nothing here is fast.

/// What a granule of the heap currently is.
public enum CellState: Sendable, Equatable {
	/// The first granule of a live object.
	case object
	/// Inside a live object, past its header.
	case interior
	/// Part of a freed cell that is kept out of reuse.
	case quarantined
	/// Part of a free cell, or of memory given back to the gap after use.
	case free
	/// Never allocated, or outside the heap.
	case unused
}

extension Heap {
	/// Bytes allocated since the last collection, counted in whole cells.
	public var bytesAllocatedSinceCollection: Int { allocatedSinceCollection }

	/// The amount of allocation after which the next collection starts.
	public var collectionThresholdBytes: Int { threshold }

	/// Size of the reserved address range in bytes.
	public var reservedBytes: Int { reservedByteCount }

	/// Number of granules of the small space, live and free cells together.
	public var smallSpaceGranules: Int { smallTop - Heap.firstGranule }

	/// Number of granules of the large space, live and free runs together.
	public var largeSpaceGranules: Int { reservedGranules - largeBottom }

	/// Number of live objects in the large space.
	public var largeObjectCount: Int {
		var count = 0
		var index = 0
		while index < largeCount {
			if largeRecords[index].state == LargeRecord.live {
				count += 1
			}
			index += 1
		}
		return count
	}

	/// Number of cells on the free lists of the small space.
	public var freeCellCount: Int {
		var count = 0
		var classIndex = 0
		while classIndex < Heap.sizeClassCount {
			var cell = Int(freeHeads[classIndex])
			while cell != 0 {
				count += 1
				cell = Int(headerPointer(cell).pointee.fieldCount)
			}
			classIndex += 1
		}
		return count
	}

	/// The length of the cell, in granules, that an object of the given
	/// shape occupies: the size class it falls into, or whole pages for a
	/// large object.
	public func cellGranules(fieldCount: Int, payloadBytes: Int = 0) -> Int {
		let granules = 1 + fieldCount + ((payloadBytes + 15) >> 4)
		if granules <= Heap.maxSmallGranules {
			return Int(classSizes[Int(ceilClass[granules])])
		}
		return (granules + pageGranules - 1) / pageGranules * pageGranules
	}

	/// The cell lengths of all size classes, in granules, ascending.
	public var sizeClassGranules: [Int] {
		var sizes: [Int] = []
		var classIndex = 0
		while classIndex < Heap.sizeClassCount {
			sizes.append(Int(classSizes[classIndex]))
			classIndex += 1
		}
		return sizes
	}

	/// Tells what the granule a reference points at currently is.
	///
	/// Unlike the accessors this never trusts the reference: it finds the
	/// cell by walking the heap, so it is safe to ask about a reference to an
	/// object that may have been freed.
	public func cellState(at ref: ObjRef) -> CellState {
		let target = Int(ref.index)
		if target < Heap.firstGranule || target >= reservedGranules {
			return .unused
		}
		if target >= largeBottom {
			var index = 0
			while index < largeCount {
				let record = largeRecords[index]
				let start = Int(record.start)
				if target >= start && target < start + Int(record.granules) {
					if record.state == LargeRecord.live {
						return target == start ? .object : .interior
					}
					return record.state == LargeRecord.quarantined ? .quarantined : .free
				}
				index += 1
			}
			return .unused
		}
		if target >= smallTop {
			return target < smallHighWater ? .free : .unused
		}
		var granule = Heap.firstGranule
		while granule < smallTop {
			let header = headerPointer(granule).pointee
			let size = Int(header.sizeGranules)
			if target < granule + size {
				if header.isObject {
					return target == granule ? .object : .interior
				}
				return header.isQuarantined ? .quarantined : .free
			}
			granule += size
		}
		return .unused
	}

	/// Tells whether a reference points at the first granule of a live
	/// object. Safe for references to objects that may have been freed.
	public func isLiveObject(_ ref: ObjRef) -> Bool {
		cellState(at: ref) == .object
	}

	/// Tells whether the memory a freed object occupied is poisoned.
	///
	/// - Parameters:
	///   - ref: Where the object started.
	///   - granules: The length of its cell (``cellGranules(fieldCount:payloadBytes:)``).
	/// - Returns: `true` when no live object overlaps the range and every
	///   byte of it holds ``poisonByte``, except for the header granules of
	///   the free or quarantined cells the range is now divided into.
	///   Memory that was never handed out holds no poison, so the answer is
	///   `false` for a range that reaches past everything ever allocated,
	///   and for a large run that has been given back to the gap.
	public func isPoisoned(_ ref: ObjRef, granules: Int) -> Bool {
		let first = Int(ref.index)
		let end = first + granules
		if first < Heap.firstGranule || granules <= 0 || end > reservedGranules {
			return false
		}
		if first >= largeBottom {
			var index = 0
			while index < largeCount {
				let record = largeRecords[index]
				let start = Int(record.start)
				if first >= start && first < start + Int(record.granules) {
					if record.state == LargeRecord.live || end > start + Int(record.granules) {
						return false
					}
					// A freed large run keeps a header in its first granule.
					return holdsPoison(from: max(first, start + 1), to: end)
				}
				index += 1
			}
			return false
		}
		if end > smallHighWater {
			return false
		}
		var granule = Heap.firstGranule
		while granule < smallTop && granule < end {
			let header = headerPointer(granule).pointee
			let size = Int(header.sizeGranules)
			if granule + size > first {
				if header.isObject {
					return false
				}
				if !holdsPoison(from: max(granule + 1, first), to: min(granule + size, end)) {
					return false
				}
			}
			granule += size
		}
		// What lies past the top was given back to the gap in one piece.
		return holdsPoison(from: max(smallTop, first), to: end)
	}

	func holdsPoison(from first: Int, to end: Int) -> Bool {
		if first >= end {
			return true
		}
		let bytes = (base + (first << 4)).assumingMemoryBound(to: UInt8.self)
		let count = (end - first) << 4
		var offset = 0
		while offset < count {
			if bytes[offset] != Heap.poisonByte {
				return false
			}
			offset += 1
		}
		return true
	}
}
