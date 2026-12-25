// Finalization: what a collection does for the objects of types that
// declare a `DESTROY` method.
//
// The collector never runs code of the program. An object of such a type
// that nothing reaches is not freed: it is kept, with everything it
// reaches, and put in a queue. Whoever runs the program empties the queue
// at a place where code can be called, and calls the methods there. The
// object is flagged as destroyed before the first of them runs, so it is
// queued once in its life; when nothing reaches it at a later collection
// it is freed like any other object.
//
// All of the state lies in one block at a fixed address, owned by the type
// table, which knows the types. The heap sees it as the context of a root
// source and has no field for it: an object of a type without the method
// costs nothing when it is allocated, and a collection looks for dead
// objects to keep only once an instance of some type with the method can
// have been made.

// What the collector and the type table share about finalization.
struct FinalizationState {
	// One byte per type number, not 0 for a type whose instances are
	// queued: `dormant` while no instance of the type can have been
	// made, `live` from then on.
	var destroyTypes: UnsafeMutablePointer<UInt8>
	var typeCapacity: Int
	// How many bytes of `destroyTypes` are set.
	var flaggedTypes = 0
	// How many of them are `live`; no collection looks for objects to
	// queue while it is 0, so a class with a destroyer that a program
	// declares and never makes an object of costs a collection nothing.
	var liveTypes = 0
	// The queue, as granule numbers: `queue[head ..< count]` wait.
	var queue: UnsafeMutablePointer<UInt32>
	var head = 0
	var count = 0
	var capacity: Int
	// Set while the queue is being emptied: the methods allocate, a
	// collection may queue more, and whoever empties must not be entered
	// again from inside a method it called.
	var isRunning = false
	// While the queue is being emptied: the number of frames of the
	// task below the methods. A control exception that finds no taker in
	// a loop entered at or above it ends in the method that threw it,
	// instead of becoming an error of the code around. -1 otherwise.
	var runningDepth = -1
	// The name of the method; null until whoever owns the table says it.
	var destroyName = Symbol.null
	// The context of the root source that reports the registers of
	// suspended producers; see `Heap.scanFinalization`.
	var producers: UnsafeMutableRawPointer? = nil
	// Counters for tests and diagnostics.
	var queuedTotal = 0
	var destroyedTotal = 0

	static func create() -> UnsafeMutablePointer<FinalizationState> {
		let types = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
		types.initialize(repeating: 0, count: 64)
		let queue = UnsafeMutablePointer<UInt32>.allocate(capacity: 16)
		let state = UnsafeMutablePointer<FinalizationState>.allocate(capacity: 1)
		state.initialize(to: FinalizationState(destroyTypes: types, typeCapacity: 64, queue: queue, capacity: 16))
		return state
	}

	// Frees the block. The objects still in the queue are left to the
	// heap, which ends them with everything else; nothing is called.
	static func release(_ state: UnsafeMutablePointer<FinalizationState>) {
		state.pointee.destroyTypes.deallocate()
		state.pointee.queue.deallocate()
		state.deallocate()
	}

	// Makes room for the flags of `count` types.
	static func reserveTypes(_ state: UnsafeMutablePointer<FinalizationState>, _ count: Int) {
		let capacity = state.pointee.typeCapacity
		if count <= capacity {
			return
		}
		var grownCapacity = capacity * 2
		while grownCapacity < count {
			grownCapacity *= 2
		}
		let grown = UnsafeMutablePointer<UInt8>.allocate(capacity: grownCapacity)
		grown.initialize(repeating: 0, count: grownCapacity)
		grown.update(from: state.pointee.destroyTypes, count: capacity)
		state.pointee.destroyTypes.deallocate()
		state.pointee.destroyTypes = grown
		state.pointee.typeCapacity = grownCapacity
	}

	// Clears every flag and forgets the queue: the table is about to be
	// given other records.
	static func reset(_ state: UnsafeMutablePointer<FinalizationState>) {
		state.pointee.destroyTypes.update(repeating: 0, count: state.pointee.typeCapacity)
		state.pointee.flaggedTypes = 0
		state.pointee.liveTypes = 0
		state.pointee.head = 0
		state.pointee.count = 0
	}

	// The two values of a flag.
	static var dormant: UInt8 { 1 }
	static var live: UInt8 { 2 }

	// Flags a type. A flag is never cleared, and one that is `live`
	// stays so: `isLive` false leaves it as it is.
	static func flag(_ state: UnsafeMutablePointer<FinalizationState>, _ type: Int, isLive: Bool) {
		let old = state.pointee.destroyTypes[type]
		if old == 0 {
			state.pointee.flaggedTypes += 1
			state.pointee.destroyTypes[type] = dormant
		}
		if isLive && old != live {
			state.pointee.destroyTypes[type] = live
			state.pointee.liveTypes += 1
		}
	}

	// Adds an object at the end of the queue. The entries in front are
	// never moved here: a collection that is adding remembers where its
	// own entries start.
	static func enqueue(_ state: UnsafeMutablePointer<FinalizationState>, _ granule: UInt32) {
		if state.pointee.count == state.pointee.capacity {
			let capacity = state.pointee.capacity * 2
			state.pointee.queue = grownBuffer(state.pointee.queue, count: state.pointee.count, newCapacity: capacity)
			state.pointee.capacity = capacity
		}
		state.pointee.queue[state.pointee.count] = granule
		state.pointee.count += 1
		state.pointee.queuedTotal += 1
	}

	// Moves the waiting entries to the front of the buffer.
	static func compact(_ state: UnsafeMutablePointer<FinalizationState>) {
		let head = state.pointee.head
		if head == 0 {
			return
		}
		let waiting = state.pointee.count - head
		var index = 0
		while index < waiting {
			state.pointee.queue[index] = state.pointee.queue[head + index]
			index += 1
		}
		state.pointee.head = 0
		state.pointee.count = waiting
	}
}

extension Heap {
	// The root scanner of finalization, a late one: it runs when
	// everything the program reaches is marked, the registers of
	// suspended producers that are reached included, so an object without
	// a mark is one nothing reaches.
	//
	// The objects already waiting are roots. The objects found dead now
	// are all queued before any of them is marked: one that is reached
	// only from another one found dead is dead as well, and waiting for
	// the other to be freed first would cost a collection per link of a
	// chain. Then everything the queue reaches is marked, and with it
	// the registers of the producers whose owners were just kept.
	static func scanFinalization(_ context: UnsafeMutableRawPointer?, _ heap: inout Heap) {
		guard let context else {
			return
		}
		let state = context.assumingMemoryBound(to: FinalizationState.self)
		FinalizationState.compact(state)
		let firstNew = state.pointee.count
		var index = 0
		while index < firstNew {
			heap.markReference(state.pointee.queue[index])
			index += 1
		}
		if state.pointee.liveTypes != 0 {
			heap.queueUnreached(state)
		}
		index = firstNew
		while index < state.pointee.count {
			heap.markReference(state.pointee.queue[index])
			index += 1
		}
		if state.pointee.count == 0 {
			return
		}
		heap.drainMarkStack()
		if let producers = state.pointee.producers {
			Runtime.scanProducers(producers, &heap)
		}
	}

	// Walks every cell, as the sweep does right after, and queues the
	// objects without a mark whose type is flagged. Type objects are
	// rooted by the type table and never get here unmarked; the test for
	// them costs nothing beside the two others.
	mutating func queueUnreached(_ state: UnsafeMutablePointer<FinalizationState>) {
		let destroyTypes = state.pointee.destroyTypes
		let typeCapacity = state.pointee.typeCapacity
		let passedBy = ObjectHeader.Flags.marked.rawValue
			| ObjectHeader.Flags.typeObject.rawValue
			| ObjectHeader.Flags.destroyed.rawValue
		let end = smallTop
		var granule = Heap.firstGranule
		while granule < end {
			let header = headerPointer(granule)
			let size = Int(header.pointee.sizeGranules)
			precondition(size > 0, "RakuKit heap: a cell of length zero; the heap is corrupted")
			let type = Int(header.pointee.typeID.raw)
			if type != 0 && header.pointee.flags.rawValue & passedBy == 0 && type < typeCapacity && destroyTypes[type] != 0 {
				FinalizationState.enqueue(state, UInt32(granule))
			}
			granule += size
		}
		var index = 0
		while index < largeCount {
			if largeRecords[index].state == LargeRecord.live {
				let start = Int(largeRecords[index].start)
				let header = headerPointer(start)
				let type = Int(header.pointee.typeID.raw)
				if type != 0 && header.pointee.flags.rawValue & passedBy == 0 && type < typeCapacity && destroyTypes[type] != 0 {
					FinalizationState.enqueue(state, UInt32(start))
				}
			}
			index += 1
		}
	}

	// Flags an object as destroyed: no collection queues it from now on.
	mutating func setDestroyed(_ ref: ObjRef) {
		checkObject(ref)
		let header = headerPointer(Int(ref.index))
		header.pointee.flags = ObjectHeader.Flags(rawValue: header.pointee.flags.rawValue | ObjectHeader.Flags.destroyed.rawValue)
	}
}
