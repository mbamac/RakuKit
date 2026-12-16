// The object heap: one reserved address range cut into 16-byte granules.
//
// Layout of the range, in granules:
//
//   0                     never allocated, so that ObjRef 0 can mean "no object"
//   1 ..< smallTop        small space: cells of the size classes, back to back
//   smallTop ..< largeBottom   the gap both spaces grow into
//   largeBottom ..< reservedGranules   large space: whole pages per object
//
// Every granule of the small space belongs to exactly one cell, live or free,
// and every cell starts with a header that holds its length. The sweep relies
// on that to walk the space from the first cell to the last.

import Darwin

// One run of pages in the large space. The records tile the large space
// without holes and are kept in descending address order: a new run is always
// carved below all existing ones, so appending keeps the order.
struct LargeRecord: BitwiseCopyable {
	var start: UInt32
	var granules: UInt32
	var state: UInt8
	var age: UInt16

	static var free: UInt8 { 0 }
	static var live: UInt8 { 1 }
	static var quarantined: UInt8 { 2 }
}

// What the heap knows about one kind of Swift payload.
struct PayloadEntry {
	let finalize: (UnsafeMutableRawPointer) -> Void
	let stride: Int
	// Makes a second payload out of one, for the image of a heap; nil for
	// a kind whose payloads cannot live in two heaps.
	let copy: PayloadCopier?
}

// Grows a buffer of trivially copyable elements.
func grownBuffer<T: BitwiseCopyable>(_ buffer: UnsafeMutablePointer<T>, count: Int, newCapacity: Int) -> UnsafeMutablePointer<T> {
	let grown = UnsafeMutablePointer<T>.allocate(capacity: newCapacity)
	grown.initialize(from: buffer, count: count)
	buffer.deallocate()
	return grown
}

/// The heap of one interpreter.
///
/// The heap owns a reserved address range and hands out cells addressed by
/// ``ObjRef``. It is a non-copyable owner: the range is released when the
/// heap is destroyed, after the Swift payloads still stored in it have been
/// deinitialized. It keeps no process-wide state, so several heaps live side
/// by side, and it is used from one thread only.
///
/// Rules every user of the heap follows:
///
/// - A collection can start only inside ``allocate(type:fieldCount:payloadBytes:flags:payloadKind:aux:)``
///   (and the functions built on it) or in ``collect()``. Nothing else frees
///   memory.
/// - A reference held in Swift code across an allocating call has to be a
///   root: a slot of the permanent root table, a scoped root, or memory
///   reported by a root source (the registers of the virtual machine).
/// - Fields are written only with ``setField(_:_:_:)``.
public struct Heap: ~Copyable {
	// MARK: Constants

	/// Size of a granule in bytes.
	@inlinable @inline(__always)
	public static var granuleBytes: Int { 16 }

	/// The largest cell, in granules, served from the size classes. Bigger
	/// objects go to the large space.
	@inlinable @inline(__always)
	public static var maxSmallGranules: Int { 1024 }

	/// Number of size classes.
	@inlinable @inline(__always)
	public static var sizeClassCount: Int { 40 }

	/// The byte written over freed memory when poisoning is on.
	@inlinable @inline(__always)
	public static var poisonByte: UInt8 { 0xA5 }

	// What a poisoned header reads as in its type field.
	@inlinable @inline(__always)
	static var poisonedTypeID: UInt32 { 0xA5A5_A5A5 }

	@inlinable @inline(__always)
	static var firstGranule: Int { 1 }

	// MARK: State

	/// The parameters the heap was created with.
	public let configuration: HeapConfiguration

	@usableFromInline let base: UnsafeMutableRawPointer
	let reservedByteCount: Int
	@usableFromInline let reservedGranules: Int
	let pageGranules: Int

	// Size class tables. `ceilClass[n]` is the smallest class that fits `n`
	// granules, `floorClass[n]` the largest class not longer than `n`.
	let classSizes: UnsafeMutablePointer<UInt32>
	let ceilClass: UnsafeMutablePointer<UInt8>
	let floorClass: UnsafeMutablePointer<UInt8>
	// Heads and tails of the free lists, as granule indices; 0 means empty.
	let freeHeads: UnsafeMutablePointer<UInt32>
	let freeTails: UnsafeMutablePointer<UInt32>
	// Bit `c` is set when the free list of class `c` is not empty.
	var nonEmptyClasses: UInt64 = 0

	@usableFromInline var smallTop: Int
	@usableFromInline var largeBottom: Int
	// Memory in `smallHighWater ..< largeLowWater` has never been written and
	// is still zero as the system delivered it; everything else may be dirty.
	var smallHighWater: Int
	var largeLowWater: Int

	var largeRecords: UnsafeMutablePointer<LargeRecord>
	var largeCount = 0
	var largeCapacity: Int
	var freeLargeRecords = 0

	var allocatedSinceCollection = 0
	var threshold: Int
	var isCollecting = false

	/// Counters for tests and diagnostics.
	public internal(set) var statistics = HeapStatistics()

	var markStack: UnsafeMutablePointer<UInt32>
	var markCount = 0
	var markCapacity: Int

	var permanentRoots: UnsafeMutablePointer<Value>
	var permanentHighWater = 0
	var permanentCapacity: Int
	var permanentFreeHead = -1
	var permanentLive = 0

	@usableFromInline let shadowBase: UnsafeMutablePointer<Value>
	let shadowByteCount: Int
	@usableFromInline let shadowCapacity: Int
	@usableFromInline var shadowTop = 0

	var rootSources: UnsafeMutablePointer<RootSource>
	var rootSourceCount = 0
	var rootSourceCapacity: Int

	// Slot 0 is never initialized: kind 0 means "no payload".
	let payloadEntries: UnsafeMutablePointer<PayloadEntry>
	var payloadKindCount = 1

	// MARK: Creation

	/// Creates a heap.
	///
	/// - Parameter configuration: The parameters of the heap. The default
	///   reads the stress mode from the environment variable
	///   `RAKUKIT_GC_STRESS`; tests pass ``HeapConfiguration/stress`` instead.
	/// - Throws: ``HeapError/reservationFailed(bytes:errorNumber:)`` when the
	///   system refuses the address range.
	public init(configuration: HeapConfiguration = .fromEnvironment()) throws {
		precondition(
			MemoryLayout<Value>.size == 16 && MemoryLayout<Value>.stride == 16 && MemoryLayout<Value>.alignment == 8,
			"a value has to be exactly one granule"
		)
		precondition(MemoryLayout<ObjectHeader>.size == 16, "an object header has to be exactly one granule")

		let pageBytes = Int(getpagesize())
		precondition(pageBytes % Heap.granuleBytes == 0, "a page has to be a whole number of granules")
		let clampedBytes = min(max(configuration.reservedBytes, 1 << 20), 1 << 36)
		let heapBytes = (clampedBytes + pageBytes - 1) / pageBytes * pageBytes
		let shadowSlots = max(configuration.scopedRootCapacity, 64)
		let shadowBytes = (shadowSlots * 16 + pageBytes - 1) / pageBytes * pageBytes

		// Both reservations happen before any stored property is set, so a
		// failure leaves nothing half-built behind.
		guard let heapRange = Heap.reserve(heapBytes) else {
			throw HeapError.reservationFailed(bytes: heapBytes, errorNumber: errno)
		}
		guard let shadowRange = Heap.reserve(shadowBytes) else {
			let errorNumber = errno
			munmap(heapRange, heapBytes)
			throw HeapError.reservationFailed(bytes: shadowBytes, errorNumber: errorNumber)
		}

		self.configuration = configuration
		base = heapRange
		reservedByteCount = heapBytes
		reservedGranules = heapBytes / Heap.granuleBytes
		pageGranules = pageBytes / Heap.granuleBytes

		// Classes 1...16 granules one by one, then four classes per doubling:
		// at most a quarter of a cell is lost to rounding.
		let classCount = Heap.sizeClassCount
		let sizes = UnsafeMutablePointer<UInt32>.allocate(capacity: classCount)
		var filled = 0
		for granules in 1...16 {
			sizes[filled] = UInt32(granules)
			filled += 1
		}
		var doubling = 16
		while doubling < Heap.maxSmallGranules {
			for quarter in 1...4 {
				sizes[filled] = UInt32(doubling + quarter * (doubling / 4))
				filled += 1
			}
			doubling *= 2
		}
		precondition(filled == classCount, "the size class table does not match its declared length")
		let ceilTable = UnsafeMutablePointer<UInt8>.allocate(capacity: Heap.maxSmallGranules + 1)
		let floorTable = UnsafeMutablePointer<UInt8>.allocate(capacity: Heap.maxSmallGranules + 1)
		ceilTable[0] = 0
		floorTable[0] = 0
		var ceilIndex = 0
		var floorIndex = 0
		for granules in 1...Heap.maxSmallGranules {
			while Int(sizes[ceilIndex]) < granules {
				ceilIndex += 1
			}
			while floorIndex + 1 < classCount && Int(sizes[floorIndex + 1]) <= granules {
				floorIndex += 1
			}
			ceilTable[granules] = UInt8(ceilIndex)
			floorTable[granules] = UInt8(floorIndex)
		}
		classSizes = sizes
		ceilClass = ceilTable
		floorClass = floorTable
		freeHeads = UnsafeMutablePointer<UInt32>.allocate(capacity: classCount)
		freeHeads.initialize(repeating: 0, count: classCount)
		freeTails = UnsafeMutablePointer<UInt32>.allocate(capacity: classCount)
		freeTails.initialize(repeating: 0, count: classCount)

		smallTop = Heap.firstGranule
		smallHighWater = Heap.firstGranule
		largeBottom = heapBytes / Heap.granuleBytes
		largeLowWater = heapBytes / Heap.granuleBytes

		largeCapacity = 16
		largeRecords = UnsafeMutablePointer<LargeRecord>.allocate(capacity: 16)

		threshold = max(configuration.minimumThresholdBytes, 0)

		markCapacity = 1024
		markStack = UnsafeMutablePointer<UInt32>.allocate(capacity: 1024)

		permanentCapacity = 64
		permanentRoots = UnsafeMutablePointer<Value>.allocate(capacity: 64)

		shadowBase = shadowRange.bindMemory(to: Value.self, capacity: shadowBytes / 16)
		shadowByteCount = shadowBytes
		shadowCapacity = shadowBytes / 16

		rootSourceCapacity = 8
		rootSources = UnsafeMutablePointer<RootSource>.allocate(capacity: 8)

		payloadEntries = UnsafeMutablePointer<PayloadEntry>.allocate(capacity: 256)

		// Strings are needed by everything, so their payload kind has a fixed
		// number.
		let strKind = registerPayloadKind(StrPayload.self, copy: Heap.sharingCopier(of: StrPayload.self))
		precondition(strKind == PayloadKind.str, "the string payload has to be the first registered kind")
	}

	deinit {
		Heap.finalizeAllPayloads(
			base: base,
			smallTop: smallTop,
			largeRecords: largeRecords,
			largeCount: largeCount,
			payloadEntries: payloadEntries
		)
		munmap(base, reservedByteCount)
		munmap(UnsafeMutableRawPointer(shadowBase), shadowByteCount)
		classSizes.deallocate()
		ceilClass.deallocate()
		floorClass.deallocate()
		freeHeads.deallocate()
		freeTails.deallocate()
		largeRecords.deallocate()
		markStack.deallocate()
		permanentRoots.deallocate()
		rootSources.deinitialize(count: rootSourceCount)
		rootSources.deallocate()
		if payloadKindCount > 1 {
			(payloadEntries + 1).deinitialize(count: payloadKindCount - 1)
		}
		payloadEntries.deallocate()
	}

	static func reserve(_ bytes: Int) -> UnsafeMutableRawPointer? {
		// Anonymous private memory is committed page by page on first touch,
		// and arrives zero-filled.
		guard let range = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0), range != MAP_FAILED else {
			return nil
		}
		return range
	}

	// The teardown works on plain copies of the fields: it runs from `deinit`,
	// where the heap itself can no longer be mutated.
	static func finalizeAllPayloads(
		base: UnsafeMutableRawPointer,
		smallTop: Int,
		largeRecords: UnsafeMutablePointer<LargeRecord>,
		largeCount: Int,
		payloadEntries: UnsafeMutablePointer<PayloadEntry>
	) {
		var granule = firstGranule
		while granule < smallTop {
			let header = (base + (granule << 4)).assumingMemoryBound(to: ObjectHeader.self).pointee
			if header.isObject && header.isFinalizable {
				payloadEntries[Int(header.payloadKind.raw)].finalize(base + ((granule + 1 + Int(header.fieldCount)) << 4))
			}
			if header.sizeGranules == 0 {
				// A corrupted heap must not turn teardown into an endless loop.
				break
			}
			granule += Int(header.sizeGranules)
		}
		var index = 0
		while index < largeCount {
			if largeRecords[index].state == LargeRecord.live {
				let start = Int(largeRecords[index].start)
				let header = (base + (start << 4)).assumingMemoryBound(to: ObjectHeader.self).pointee
				if header.isFinalizable {
					payloadEntries[Int(header.payloadKind.raw)].finalize(base + ((start + 1 + Int(header.fieldCount)) << 4))
				}
			}
			index += 1
		}
	}

	// MARK: Allocation

	/// Allocates an object and returns its reference.
	///
	/// This is the one place where a collection can start on its own: when
	/// the allocation threshold is reached, or before every allocation in the
	/// stress mode. Every reference the caller still needs afterwards has to
	/// be a root.
	///
	/// The new object has all fields ``Value/absent`` and its untraced bytes
	/// zero. It is not reachable from anywhere yet; the caller keeps it alive
	/// by storing it into a root or a rooted object before the next
	/// allocation.
	///
	/// - Parameters:
	///   - type: The internal type of the object; must not be `.null`.
	///   - fieldCount: Number of traced fields.
	///   - payloadBytes: Number of untraced bytes after the fields.
	///   - flags: Only `typeObject` is taken from here. The other bits are
	///     owned by the heap; in particular a cell is marked as carrying a
	///     Swift payload only by
	///     ``allocateWithPayload(type:payload:kind:fieldCount:flags:aux:)``,
	///     which puts the payload in place first.
	///   - payloadKind: Recorded in the header; it tells nothing to the
	///     collector unless the cell was allocated with a payload.
	///   - aux: Initial content of the header's free 16 bits.
	/// - Returns: The reference to the new object. Exhausting the reserved
	///   range stops the process: there is no way to continue without memory.
	public mutating func allocate(
		type: TypeID,
		fieldCount: Int = 0,
		payloadBytes: Int = 0,
		flags: ObjectHeader.Flags = [],
		payloadKind: PayloadKind = .null,
		aux: UInt16 = 0
	) -> ObjRef {
		precondition(type.raw != 0, "an object needs a type")
		precondition(fieldCount >= 0 && payloadBytes >= 0, "negative object size")
		precondition(!isCollecting, "allocation from inside a collection")

		if configuration.collectOnEveryAllocation || allocatedSinceCollection >= threshold {
			collect()
		}

		let granules = 1 + fieldCount + ((payloadBytes + 15) >> 4)
		// A caller cannot claim a payload here: the sweep would then run a
		// deinitializer over memory that holds no value of that type.
		var cellFlags = ObjectHeader.Flags(rawValue: flags.rawValue & ObjectHeader.Flags.typeObject.rawValue)
		var start: Int
		let cellGranules: Int
		if granules <= Heap.maxSmallGranules {
			let classIndex = Int(ceilClass[granules])
			cellGranules = Int(classSizes[classIndex])
			start = takeSmallCell(classIndex)
			if start == 0 {
				// The gap is used up; a collection may free enough.
				collect()
				start = takeSmallCell(classIndex)
			}
		} else {
			cellGranules = (granules + pageGranules - 1) / pageGranules * pageGranules
			cellFlags.insert(.large)
			start = takeLargeRun(cellGranules)
			if start == 0 {
				collect()
				start = takeLargeRun(cellGranules)
			}
		}
		if start == 0 {
			Heap.exhausted(requestedBytes: granules << 4, reservedBytes: reservedByteCount)
		}

		let header = ObjectHeader(
			typeID: type,
			sizeGranules: UInt32(cellGranules),
			fieldCount: UInt32(fieldCount),
			flags: cellFlags,
			payloadKind: payloadKind,
			aux: aux
		)
		base.storeBytes(of: header, toByteOffset: start << 4, as: ObjectHeader.self)

		allocatedSinceCollection += cellGranules << 4
		statistics.allocatedObjects += 1
		statistics.allocatedBytes += cellGranules << 4
		return ObjRef(index: UInt32(start))
	}

	@inline(never)
	static func exhausted(requestedBytes: Int, reservedBytes: Int) -> Never {
		fatalError("RakuKit heap exhausted: no room for \(requestedBytes) bytes in a range of \(reservedBytes) bytes")
	}

	// Zeroes a cell that is about to be handed out, unless it lies wholly in
	// memory that has never been written.
	mutating func clearForReuse(start: Int, granules: Int) {
		if start >= smallHighWater && start + granules <= largeLowWater {
			return
		}
		memset(base + (start << 4), 0, granules << 4)
	}

	// Returns the first granule of a cell of the given class, or 0 when the
	// small space cannot grow any more.
	mutating func takeSmallCell(_ classIndex: Int) -> Int {
		let size = Int(classSizes[classIndex])
		var start = Int(freeHeads[classIndex])
		if start != 0 {
			popFreeHead(classIndex)
		} else {
			// Freed memory is used before fresh memory: a longer free cell is
			// split, and the rest goes back to the lists.
			let longer = nonEmptyClasses >> UInt64(classIndex + 1)
			if longer != 0 {
				let donor = classIndex + 1 + longer.trailingZeroBitCount
				start = Int(freeHeads[donor])
				popFreeHead(donor)
				addFreeRun(start: start + size, length: Int(classSizes[donor]) - size, atTail: false)
			} else {
				start = smallTop
				if start + size > largeBottom {
					return 0
				}
				smallTop = start + size
			}
		}
		clearForReuse(start: start, granules: size)
		if smallTop > smallHighWater {
			smallHighWater = smallTop
		}
		return start
	}

	mutating func popFreeHead(_ classIndex: Int) {
		let head = Int(freeHeads[classIndex])
		let next = headerPointer(head).pointee.fieldCount
		freeHeads[classIndex] = next
		if next == 0 {
			freeTails[classIndex] = 0
			nonEmptyClasses &= ~((1 as UInt64) << UInt64(classIndex))
		}
	}

	// Cuts a run of free granules into free cells, longest class first, and
	// links them into the free lists. The sweep appends at the tail, so that
	// lists stay in address order and low memory is reused first; a split
	// pushes at the head, because its rest is the hottest memory there is.
	mutating func addFreeRun(start: Int, length: Int, atTail: Bool) {
		var cell = start
		var remaining = length
		while remaining > 0 {
			let classIndex = remaining >= Heap.maxSmallGranules ? Heap.sizeClassCount - 1 : Int(floorClass[remaining])
			let size = Int(classSizes[classIndex])
			var header = ObjectHeader(typeID: .null, sizeGranules: UInt32(size), fieldCount: 0, flags: [], payloadKind: .null, aux: 0)
			if atTail {
				base.storeBytes(of: header, toByteOffset: cell << 4, as: ObjectHeader.self)
				let tail = Int(freeTails[classIndex])
				if tail == 0 {
					freeHeads[classIndex] = UInt32(cell)
				} else {
					headerPointer(tail).pointee.fieldCount = UInt32(cell)
				}
				freeTails[classIndex] = UInt32(cell)
			} else {
				header.fieldCount = freeHeads[classIndex]
				base.storeBytes(of: header, toByteOffset: cell << 4, as: ObjectHeader.self)
				if freeHeads[classIndex] == 0 {
					freeTails[classIndex] = UInt32(cell)
				}
				freeHeads[classIndex] = UInt32(cell)
			}
			nonEmptyClasses |= (1 as UInt64) << UInt64(classIndex)
			cell += size
			remaining -= size
		}
	}

	// Returns the first granule of a run of whole pages, or 0 when the large
	// space cannot grow any more.
	mutating func takeLargeRun(_ granules: Int) -> Int {
		if freeLargeRecords > 0 {
			var index = 0
			while index < largeCount {
				if largeRecords[index].state == LargeRecord.free && Int(largeRecords[index].granules) >= granules {
					let recordStart = Int(largeRecords[index].start)
					let recordLength = Int(largeRecords[index].granules)
					// The object takes the upper part; the rest stays free and,
					// lying below, follows it in the descending order.
					let start = recordStart + recordLength - granules
					if recordLength > granules {
						insertLargeRecord(
							LargeRecord(start: UInt32(recordStart), granules: UInt32(recordLength - granules), state: LargeRecord.free, age: 0),
							at: index + 1
						)
						largeRecords[index].start = UInt32(start)
						largeRecords[index].granules = UInt32(granules)
					} else {
						freeLargeRecords -= 1
					}
					largeRecords[index].state = LargeRecord.live
					largeRecords[index].age = 0
					memset(base + (start << 4), 0, granules << 4)
					return start
				}
				index += 1
			}
		}
		let start = largeBottom - granules
		if start < smallTop {
			return 0
		}
		insertLargeRecord(LargeRecord(start: UInt32(start), granules: UInt32(granules), state: LargeRecord.live, age: 0), at: largeCount)
		clearForReuse(start: start, granules: granules)
		largeBottom = start
		if start < largeLowWater {
			largeLowWater = start
		}
		return start
	}

	mutating func insertLargeRecord(_ record: LargeRecord, at index: Int) {
		if largeCount == largeCapacity {
			largeCapacity *= 2
			largeRecords = grownBuffer(largeRecords, count: largeCount, newCapacity: largeCapacity)
		}
		if index < largeCount {
			memmove(largeRecords + index + 1, largeRecords + index, (largeCount - index) * MemoryLayout<LargeRecord>.stride)
		}
		largeRecords[index] = record
		largeCount += 1
	}

	// MARK: Object access

	@inlinable @inline(__always)
	func headerPointer(_ granule: Int) -> UnsafeMutablePointer<ObjectHeader> {
		(base + (granule &<< 4)).assumingMemoryBound(to: ObjectHeader.self)
	}

	// Stops the process when `ref` cannot be a live object. Called from the
	// accessors in debug builds only; together with poisoning it turns a use
	// of a freed object into an immediate, explained failure.
	@usableFromInline
	func checkObject(_ ref: ObjRef) {
		let granule = Int(ref.index)
		let inSmallSpace = granule >= Heap.firstGranule && granule < smallTop
		let inLargeSpace = granule >= largeBottom && granule < reservedGranules
		if !inSmallSpace && !inLargeSpace {
			fatalError("RakuKit heap: reference \(granule) points outside the allocated spaces")
		}
		let typeID = headerPointer(granule).pointee.typeID.raw
		if typeID == 0 || typeID == Heap.poisonedTypeID {
			// The usual cause, named so that the reader of the message
			// knows where to look: not here, but where the value was made.
			fatalError("RakuKit heap: reference \(granule) points at a freed cell (a value was used after a later allocation without having been rooted)")
		}
	}

	@usableFromInline
	func checkField(_ ref: ObjRef, _ index: Int) {
		checkObject(ref)
		let fieldCount = Int(headerPointer(Int(ref.index)).pointee.fieldCount)
		if index < 0 || index >= fieldCount {
			fatalError("RakuKit heap: field \(index) of object \(ref.index) is out of range (the object has \(fieldCount) fields)")
		}
	}

	/// The header of an object.
	@inlinable @inline(__always)
	public func header(of ref: ObjRef) -> ObjectHeader {
		#if DEBUG
		checkObject(ref)
		#endif
		return headerPointer(Int(ref.index)).pointee
	}

	/// Reads a field of an object. The reference and the index are checked
	/// only in debug builds.
	@inlinable @inline(__always)
	public func field(_ ref: ObjRef, _ index: Int) -> Value {
		#if DEBUG
		checkField(ref, index)
		#endif
		return base.load(fromByteOffset: (Int(ref.index) &+ 1 &+ index) &<< 4, as: Value.self)
	}

	/// Writes a field of an object.
	///
	/// Every store of a value into an object goes through this function. It
	/// is the place where a write barrier would go if the collector ever
	/// became generational.
	@inlinable @inline(__always)
	public mutating func setField(_ ref: ObjRef, _ index: Int, _ value: Value) {
		#if DEBUG
		checkField(ref, index)
		#endif
		base.storeBytes(of: value, toByteOffset: (Int(ref.index) &+ 1 &+ index) &<< 4, as: Value.self)
	}

	/// The fields of an object as read-only memory, for bulk reads. The
	/// pointer stays valid as long as the object is alive.
	@inlinable @inline(__always)
	public func fields(of ref: ObjRef) -> UnsafePointer<Value> {
		#if DEBUG
		checkObject(ref)
		#endif
		return UnsafePointer((base + ((Int(ref.index) &+ 1) &<< 4)).assumingMemoryBound(to: Value.self))
	}

	/// The free 16 bits of an object's header.
	@inlinable @inline(__always)
	public func aux(of ref: ObjRef) -> UInt16 {
		#if DEBUG
		checkObject(ref)
		#endif
		return headerPointer(Int(ref.index)).pointee.aux
	}

	/// Sets the free 16 bits of an object's header.
	@inlinable @inline(__always)
	public mutating func setAux(of ref: ObjRef, to aux: UInt16) {
		#if DEBUG
		checkObject(ref)
		#endif
		headerPointer(Int(ref.index)).pointee.aux = aux
	}

	// The first byte after the traced fields.
	@inlinable @inline(__always)
	func payloadPointer(_ ref: ObjRef) -> UnsafeMutableRawPointer {
		let granule = Int(ref.index)
		let fieldCount = Int(headerPointer(granule).pointee.fieldCount)
		return base + ((granule &+ 1 &+ fieldCount) &<< 4)
	}

	// MARK: Values

	/// The internal type of a value.
	///
	/// For a container reference this is the type of the container itself;
	/// use ``decont(_:)`` first to ask about the content. ``Value/absent``
	/// has the type `.null`.
	// Always inlined: called as an ordinary function on the heap of a
	// runtime, it is handed a copy of the whole heap structure.
	@inlinable @inline(__always)
	public func typeID(of value: Value) -> TypeID {
		if value.isInt {
			return .int
		}
		if value.isObject || value.isContainer || value.isNativeStr {
			return header(of: value.ref).typeID
		}
		if value.isNum || value.isNativeNum {
			return .num
		}
		if value.isBool {
			return .bool
		}
		if value.isNativeInt || value.isNativeUInt {
			return .int
		}
		return .null
	}

	/// The content of a container, or the value itself when it is not a
	/// container reference.
	///
	/// Every container object keeps its current content in field 0, so the
	/// read is one tag test and one load.
	@inlinable @inline(__always)
	public func decont(_ value: Value) -> Value {
		if value.isContainer {
			return field(value.ref, 0)
		}
		return value
	}

	/// Tells whether a value is defined: anything but a type object and
	/// ``Value/absent``. A container is asked about its content.
	@inlinable @inline(__always)
	public func isDefined(_ value: Value) -> Bool {
		let content = decont(value)
		if content.isObject {
			return !header(of: content.ref).isTypeObject
		}
		return !content.isAbsent
	}
}
