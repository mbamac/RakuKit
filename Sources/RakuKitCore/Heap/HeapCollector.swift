// The collector: non-moving, stop-the-world mark and sweep with an explicit
// mark stack.

import Darwin

extension Heap {
	/// Runs a full collection now.
	///
	/// Everything not reachable from the permanent roots, the scoped roots
	/// and the root sources is freed; Swift payloads of freed cells are
	/// deinitialized. Live objects keep their references.
	///
	/// The collector never runs Raku code, so it can be called from any place
	/// where every needed reference is a root.
	public mutating func collect() {
		precondition(!isCollecting, "collection started from inside a collection")
		isCollecting = true
		statistics.collections += 1
		markCount = 0

		markRoots(UnsafePointer(permanentRoots), count: permanentHighWater)
		markRoots(UnsafePointer(shadowBase), count: shadowTop)
		var index = 0
		while index < rootSourceCount {
			// Copied out first: the scanner gets exclusive access to the heap.
			let source = rootSources[index]
			if let scan = source.scan, !source.isLate {
				scan(source.context, &self)
			}
			index += 1
		}
		drainMarkStack()
		// The sources whose values live only as long as an object does
		// are asked now, when it is known which objects are reached.
		index = 0
		while index < rootSourceCount {
			let source = rootSources[index]
			if let scan = source.scan, source.isLate {
				scan(source.context, &self)
				drainMarkStack()
			}
			index += 1
		}

		var liveGranules = 0
		var liveObjects = 0
		sweepSmall(liveGranules: &liveGranules, liveObjects: &liveObjects)
		sweepLarge(liveGranules: &liveGranules, liveObjects: &liveObjects)

		statistics.liveObjectsAfterLastCollection = liveObjects
		statistics.liveBytesAfterLastCollection = liveGranules << 4
		let scaled = Double(liveGranules << 4) * configuration.liveHeapMultiplier
		threshold = max(configuration.minimumThresholdBytes, Int(scaled))
		allocatedSinceCollection = 0
		isCollecting = false
	}

	// MARK: Mark

	/// Reports one root. Valid only inside a ``RootScanner``.
	@inline(__always)
	public mutating func markRoot(_ value: Value) {
		assert(isCollecting, "roots can be reported only during a collection")
		if value.holdsReference {
			markReference(value.referenceIndex)
		}
	}

	/// Reports a block of roots, for example the used part of a register
	/// segment. Valid only inside a ``RootScanner``.
	///
	/// - Parameters:
	///   - values: The first value of the block. Every one of the `count`
	///     values has to be initialized; ``Value/absent`` is fine.
	///   - count: Number of values.
	public mutating func markRoots(_ values: UnsafePointer<Value>, count: Int) {
		assert(isCollecting, "roots can be reported only during a collection")
		var cursor = values
		var remaining = count
		while remaining > 0 {
			let value = cursor.pointee
			if value.holdsReference {
				markReference(value.referenceIndex)
			}
			cursor += 1
			remaining -= 1
		}
	}

	mutating func markReference(_ index: UInt32) {
		if index == 0 {
			return
		}
		let granule = Int(index)
		let inSmallSpace = granule < smallTop
		let inLargeSpace = granule >= largeBottom && granule < reservedGranules
		if !inSmallSpace && !inLargeSpace {
			Heap.staleReference(granule, "points outside the allocated spaces")
		}
		let header = headerPointer(granule)
		let typeID = header.pointee.typeID.raw
		if typeID == 0 || typeID == Heap.poisonedTypeID {
			// A freed cell reached from a root: the reference was held across
			// an allocation without being a root, and was stored afterwards.
			Heap.staleReference(granule, "points at a freed cell")
		}
		let flags = header.pointee.flags.rawValue
		if flags & ObjectHeader.Flags.marked.rawValue != 0 {
			return
		}
		header.pointee.flags = ObjectHeader.Flags(rawValue: flags | ObjectHeader.Flags.marked.rawValue)
		// An object without fields has nothing to trace, so it never takes a
		// slot on the stack.
		if header.pointee.fieldCount != 0 {
			if markCount == markCapacity {
				markCapacity *= 2
				markStack = grownBuffer(markStack, count: markCount, newCapacity: markCapacity)
			}
			markStack[markCount] = index
			markCount += 1
			if markCount > statistics.markStackHighWater {
				statistics.markStackHighWater = markCount
			}
		}
	}

	@inline(never)
	static func staleReference(_ granule: Int, _ problem: String) -> Never {
		fatalError("RakuKit heap: a reference to granule \(granule) found while marking \(problem)")
	}

	// The stack holds objects that are marked but whose fields have not been
	// looked at yet. Depth of the object graph costs stack entries, never
	// native recursion.
	mutating func drainMarkStack() {
		while markCount > 0 {
			markCount -= 1
			let granule = Int(markStack[markCount])
			var remaining = Int(headerPointer(granule).pointee.fieldCount)
			var cursor = (base + ((granule + 1) << 4)).assumingMemoryBound(to: Value.self)
			while remaining > 0 {
				let value = cursor.pointee
				if value.holdsReference {
					markReference(value.referenceIndex)
				}
				cursor += 1
				remaining -= 1
			}
		}
	}

	// MARK: Sweep

	// Runs the deinitializer of the Swift payload of a dying cell.
	mutating func finalizePayload(_ granule: Int) {
		let header = headerPointer(granule).pointee
		if header.isFinalizable {
			let finalize = payloadEntries[Int(header.payloadKind.raw)].finalize
			finalize(base + ((granule + 1 + Int(header.fieldCount)) << 4))
			statistics.finalizedPayloads += 1
		}
	}

	// Walks the small space cell by cell. Dead cells and cells that were free
	// already merge into runs; each run is cut into free cells again, which
	// lets freed memory serve other size classes than before. A run that
	// reaches the end of the space is given back to the gap instead.
	mutating func sweepSmall(liveGranules: inout Int, liveObjects: inout Int) {
		var classIndex = 0
		while classIndex < Heap.sizeClassCount {
			freeHeads[classIndex] = 0
			freeTails[classIndex] = 0
			classIndex += 1
		}
		nonEmptyClasses = 0

		let poison = configuration.poisonFreedCells
		let quarantineLimit = poison ? configuration.quarantineCollections : 0
		let end = smallTop
		var granule = Heap.firstGranule
		var runStart = 0
		var runLength = 0
		while granule < end {
			let header = headerPointer(granule)
			let size = Int(header.pointee.sizeGranules)
			precondition(size > 0, "RakuKit heap: a cell of length zero; the heap is corrupted")
			var joinsRun = false
			if header.pointee.isObject {
				if header.pointee.isMarked {
					header.pointee.flags = ObjectHeader.Flags(rawValue: header.pointee.flags.rawValue & ~ObjectHeader.Flags.marked.rawValue)
					liveGranules += size
					liveObjects += 1
				} else {
					finalizePayload(granule)
					statistics.freedObjects += 1
					if quarantineLimit > 0 {
						// Kept as a cell of its own, so that the next collections
						// recognize a reference to it as stale.
						memset(base + (granule << 4), Int32(Heap.poisonByte), size << 4)
						let quarantined = ObjectHeader(
							typeID: .null,
							sizeGranules: UInt32(size),
							fieldCount: 0,
							flags: .quarantined,
							payloadKind: .null,
							aux: 0
						)
						base.storeBytes(of: quarantined, toByteOffset: granule << 4, as: ObjectHeader.self)
					} else {
						joinsRun = true
					}
				}
			} else if header.pointee.isQuarantined {
				let age = Int(header.pointee.aux) + 1
				if age >= quarantineLimit {
					joinsRun = true
				} else {
					header.pointee.aux = UInt16(age)
				}
			} else {
				joinsRun = true
			}

			if joinsRun {
				if runLength == 0 {
					runStart = granule
				}
				runLength += size
			} else if runLength > 0 {
				releaseRun(start: runStart, length: runLength, poison: poison)
				runLength = 0
			}
			granule += size
		}
		precondition(granule == end, "RakuKit heap: the last cell runs past the end of the small space; the heap is corrupted")

		if runLength > 0 {
			if poison {
				memset(base + (runStart << 4), Int32(Heap.poisonByte), runLength << 4)
			}
			smallTop = runStart
		}
	}

	mutating func releaseRun(start: Int, length: Int, poison: Bool) {
		if poison {
			memset(base + (start << 4), Int32(Heap.poisonByte), length << 4)
		}
		addFreeRun(start: start, length: length, atTail: true)
	}

	// Frees dead large objects, merges neighbouring free runs and gives the
	// lowest free run back to the gap.
	mutating func sweepLarge(liveGranules: inout Int, liveObjects: inout Int) {
		let poison = configuration.poisonFreedCells
		let quarantineLimit = poison ? configuration.quarantineCollections : 0
		var index = 0
		while index < largeCount {
			let record = largeRecords + index
			let start = Int(record.pointee.start)
			let length = Int(record.pointee.granules)
			if record.pointee.state == LargeRecord.live {
				let header = headerPointer(start)
				if header.pointee.isMarked {
					header.pointee.flags = ObjectHeader.Flags(rawValue: header.pointee.flags.rawValue & ~ObjectHeader.Flags.marked.rawValue)
					liveGranules += length
					liveObjects += 1
				} else {
					finalizePayload(start)
					statistics.freedObjects += 1
					if poison {
						memset(base + (start << 4), Int32(Heap.poisonByte), length << 4)
						// The record remembers the state, but the header has to
						// say "no object" too: marking reads the header.
						let freedFlags: ObjectHeader.Flags = quarantineLimit > 0 ? .quarantined : []
						let freed = ObjectHeader(
							typeID: .null,
							sizeGranules: UInt32(length),
							fieldCount: 0,
							flags: freedFlags,
							payloadKind: .null,
							aux: 0
						)
						base.storeBytes(of: freed, toByteOffset: start << 4, as: ObjectHeader.self)
					} else {
						headerPointer(start).pointee.typeID = .null
						// The pages go back to the system; the address range stays.
						madvise(base + (start << 4), length << 4, MADV_FREE)
					}
					if quarantineLimit > 0 {
						record.pointee.state = LargeRecord.quarantined
						record.pointee.age = 0
					} else {
						record.pointee.state = LargeRecord.free
						freeLargeRecords += 1
					}
				}
			} else if record.pointee.state == LargeRecord.quarantined {
				let age = Int(record.pointee.age) + 1
				if age >= quarantineLimit {
					record.pointee.state = LargeRecord.free
					freeLargeRecords += 1
				} else {
					record.pointee.age = UInt16(age)
				}
			}
			index += 1
		}

		// Records are in descending address order and tile the space, so two
		// free neighbours in the table are neighbours in memory.
		var kept = 0
		index = 0
		while index < largeCount {
			let record = largeRecords[index]
			if record.state == LargeRecord.free && kept > 0 && largeRecords[kept - 1].state == LargeRecord.free {
				if poison {
					// The header of the upper run ends up inside the merged run.
					memset(base + (Int(largeRecords[kept - 1].start) << 4), Int32(Heap.poisonByte), Heap.granuleBytes)
				}
				largeRecords[kept - 1].start = record.start
				largeRecords[kept - 1].granules += record.granules
				freeLargeRecords -= 1
			} else {
				largeRecords[kept] = record
				kept += 1
			}
			index += 1
		}
		largeCount = kept

		if largeCount > 0 && largeRecords[largeCount - 1].state == LargeRecord.free {
			let lowest = largeRecords[largeCount - 1]
			largeBottom = Int(lowest.start) + Int(lowest.granules)
			largeCount -= 1
			freeLargeRecords -= 1
		}
	}
}
