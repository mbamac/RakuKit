// `DESTROY`: emptying the queue of objects the collector kept for it.
//
// The collector queues an object of a type with a destroyer when nothing
// reaches it (`Heap/HeapFinalization.swift`); which types those are is
// kept by the type table (`Types/TypeFinalization.swift`). Here the
// methods are called, at a place where code of the program can run: the
// safepoint a backward jump of the interpreter loop reaches, and the
// native function behind a request for a collection.
//
// For one object the destroyers of its type are called along the
// linearization, the most derived class first. Each class contributes what
// it answers with when asked for the name: a submethod of its own or a
// method, whether written in its body or composed into it from a role. A
// submethod is not inherited, so it is called once; a method is, so it is
// called once for the class that declares it and once more for every class
// of the linearization that inherits it. The type is the one the object
// has when it is taken from the queue, so a role mixed into an object
// brings its destroyer along.
//
// A destroyer that ends normally leaves the code that was running as it
// was. One that fails with an exception, or calls `exit`, ends the
// destroyers of its object, and the failure goes to the code that was
// running, as if the instruction it was about to run had failed: a
// handler around that code takes it, and without one the program ends.
// The objects still queued stay queued and get their destroyers at the
// next place. A control exception nobody took inside the destroyer (a
// `take` without a producer of its own, a `next` outside a loop) has no
// meaning for the code around and is dropped.
//
// Emptying is put off, with the objects still queued:
// - while a destroyer runs (a collection inside one queues more);
// - while a failure is on its way to a handler: there is one place for a
//   pending failure, and what a destroyer threw would take it;
// - where the native stack or the stacks of the task are too short for
//   a call.

extension Runtime {
	/// Makes finalization known to the type table and the heap. Called
	/// once, when the runtime is created, after the producers have
	/// registered their root source: the scanner of finalization has to
	/// run behind theirs, when every object a suspended producer keeps
	/// alive is marked.
	mutating func installCoreFinalization() {
		let state = types.storage.pointee.finalization
		types.setDestroyerName(symbols.intern("DESTROY"))
		state.pointee.producers = Unmanaged.passUnretained(producers).toOpaque()
		_ = heap.addLateRootSource(context: UnsafeMutableRawPointer(state), scan: Heap.scanFinalization)
	}

	// MARK: Diagnostics

	/// Number of objects that wait for their destroyers.
	public var pendingDestroyCount: Int {
		let state = types.storage.pointee.finalization
		return state.pointee.count - state.pointee.head
	}

	/// Number of objects the collector has queued for their destroyers so
	/// far.
	public var queuedForDestroyTotal: Int {
		types.storage.pointee.finalization.pointee.queuedTotal
	}

	/// Number of objects whose destroyers have been called so far.
	public var destroyedObjectTotal: Int {
		types.storage.pointee.finalization.pointee.destroyedTotal
	}

	/// Whether the destroyers of an object have been called, or are being
	/// called. False for a value that is no object.
	public func isDestroyed(_ value: Value) -> Bool {
		let object = heap.decont(value)
		guard object.isObject else {
			return false
		}
		return heap.header(of: object.ref).isDestroyed
	}

	// MARK: Emptying the queue

	// Whether a destroyer can be called from here: no failure is on its
	// way, and the call would not end as a failure of the call itself, in
	// which case the object would have been taken from the queue for
	// nothing.
	mutating func hasRoomForDestroyers() -> Bool {
		if pendingFault != nil || taking != .nothing {
			return false
		}
		if nativeStackIsExhausted() {
			return false
		}
		let task = self.task
		return task.pointee.top + 128 <= task.pointee.registerCapacity
			&& task.pointee.frameCount + 8 <= task.pointee.frameCapacity
	}

	/// Calls the destroyers of the objects that wait for them.
	///
	/// At most as many objects are taken as wait when the call starts:
	/// destroyers that leave garbage with destroyers of its own cannot
	/// keep the caller here. Nothing is done when the call comes from
	/// inside a destroyer, while a failure is pending, or where there is
	/// no room for a call; the objects stay queued for the next time.
	///
	/// - Throws: ``Raise`` when a destroyer failed with an exception or
	///   called `exit`; the failure is pending, as after any call of code
	///   that failed, and the objects not reached yet are still queued.
	///   The caller passes it on to the code it runs for.
	@inline(never)
	public mutating func runPendingDestroyers() throws(Raise) {
		let state = types.storage.pointee.finalization
		if state.pointee.isRunning || state.pointee.count == state.pointee.head {
			return
		}
		if !hasRoomForDestroyers() {
			return
		}
		state.pointee.isRunning = true
		state.pointee.runningDepth = task.pointee.frameCount
		let scope = heap.openScope()
		// What belongs to the code that runs and a call may leave
		// changed. No failure is pending, so nothing of one is kept.
		let savedAbandoned = abandonedPC
		let savedReturnEnded = returnEndedLoop
		let savedSearchIsOver = searchIsOver
		let savedSourceIsBusy = sourceIsBusy
		let savedTakenDepth = warningSupport.takenDepth
		let savedTakenIndex = warningSupport.takenIndex
		let savedNamed = nativeNamed
		nativeNamed = NativeNamedArguments()
		// A destroyer is no part of the producer it happens to interrupt:
		// a `take` of its own that finds no producer inside it is a `take`
		// without one, a control exception that ends in the destroyer. Left
		// as it is, the task would call it a `take` held up by native code,
		// which is a failure of the code around.
		let interrupted = task
		let wasProducer = interrupted.pointee.isProducer
		interrupted.pointee.isProducer = false
		// The object whose destroyers run: out of the queue, and reached
		// by nothing else.
		let object = heap.protect(.absent)
		var remaining = state.pointee.count - state.pointee.head
		var failed = false
		while remaining > 0 && !failed && hasRoomForDestroyers() {
			let granule = state.pointee.queue[state.pointee.head]
			state.pointee.head += 1
			if state.pointee.head == state.pointee.count {
				state.pointee.head = 0
				state.pointee.count = 0
			}
			remaining -= 1
			let ref = ObjRef(index: granule)
			heap.setScopedRoot(object, to: .object(ref))
			// Flagged first: a collection inside a destroyer finds the
			// object rooted, and one after it finds it done.
			heap.setDestroyed(ref)
			state.pointee.destroyedTotal += 1
			failed = !callDestroyers(of: object)
		}
		// Everything is put back before the failure goes on: the loop
		// that takes it reads these.
		interrupted.pointee.isProducer = wasProducer
		nativeNamed = savedNamed
		abandonedPC = savedAbandoned
		returnEndedLoop = savedReturnEnded
		searchIsOver = savedSearchIsOver
		sourceIsBusy = savedSourceIsBusy
		warningSupport.takenDepth = savedTakenDepth
		warningSupport.takenIndex = savedTakenIndex
		heap.closeScope(scope)
		state.pointee.isRunning = false
		state.pointee.runningDepth = -1
		if failed {
			// The failure is that of the code around, not of a native
			// call whose instruction could be given a result instead.
			failureIsPending = false
			junctionIsPending = false
			throw Raise()
		}
	}

	// Calls the destroyers of one object, which lies in a scoped root.
	// The linearization is asked for again at every step: a destroyer
	// may define types, which moves the tables.
	//
	// Returns false when a destroyer failed with something the code
	// around is to get: an exception or an `exit`, which is left pending.
	mutating func callDestroyers(of object: ScopedRoot) -> Bool {
		let name = types.storage.pointee.finalization.pointee.destroyName
		let type = heap.header(of: heap.scopedRoot(object).ref).typeID
		var position = 0
		while true {
			let line = types.linearization(of: type)
			if position >= line.count {
				return true
			}
			let member = line.members[position]
			position += 1
			let entry = types.findMethod(name, in: member)
			// A fallback answers for any name, and is no destroyer.
			guard entry.kind == .code,
				types.classInfo(member)?.pointee.submethods[name] != nil
					|| types.ownMethod(name, of: entry.owner).isPresent
			else {
				continue
			}
			do {
				_ = try callCode(entry.code, UnsafePointer(heap.scopedRootPointer(object)), 1)
			} catch {
				if taking != .nothing || pendingFault == nil || (pendingCategory != ExceptionCategories.catch.rawValue && !exiting) {
					// A control exception that found no taker in the
					// destroyer: it ends there.
					clearPendingFailure()
					return true
				}
				return false
			}
		}
	}

	/// Collects now and calls the destroyers of the objects the collection
	/// found dead: what a program asks for with
	/// `$*VM.request-garbage-collection`.
	///
	/// Every reference the caller holds across the call has to be a root,
	/// as for any call that allocates.
	///
	/// - Throws: ``Raise``, as ``runPendingDestroyers()`` does.
	public mutating func collectAndDestroy() throws(Raise) {
		heap.collect()
		try runPendingDestroyers()
	}
}

/// The native functions of finalization a library attaches to its types.
public enum CoreFinalization {
	/// The method `request-garbage-collection` of the object that
	/// describes the virtual machine: collects, calls the destroyers of
	/// what was found dead, and returns `Nil`. The invocant is not looked
	/// at. What a destroyer fails with is the failure of the call.
	///
	/// A library registers it with ``Runtime/addMethod(_:to:_:)`` on the
	/// type of that object.
	public static func requestCollection(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.collectAndDestroy()
		return runtime.nilValue
	}
}
