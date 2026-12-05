// The three kinds of roots: the permanent table, scoped roots and root sources.

/// A slot of the permanent root table.
public struct RootIndex: BitwiseCopyable, Sendable, Hashable {
	/// Index of the slot.
	public var raw: UInt32

	/// Creates an index.
	@inlinable @inline(__always)
	public init(raw: UInt32) {
		self.raw = raw
	}
}

/// The state of the scoped root stack at the moment a scope was opened.
public struct RootScope: BitwiseCopyable, Sendable {
	@usableFromInline let top: Int

	@inlinable @inline(__always)
	init(top: Int) {
		self.top = top
	}
}

/// A slot of the scoped root stack; valid until its scope is closed.
public struct ScopedRoot: BitwiseCopyable, Sendable {
	@usableFromInline let slot: Int

	@inlinable @inline(__always)
	init(slot: Int) {
		self.slot = slot
	}
}

/// The identifier of a registered root source.
public struct RootSourceID: BitwiseCopyable, Sendable, Hashable {
	/// Index of the source.
	public var raw: Int

	/// Creates an identifier.
	@inlinable @inline(__always)
	public init(raw: Int) {
		self.raw = raw
	}
}

/// Reports the roots of one owner of values that live outside the heap: the
/// registers and frames of a task, the type table.
///
/// The collector calls the function once per collection. It reports every
/// value it owns with ``Heap/markRoot(_:)`` or ``Heap/markRoots(_:count:)``
/// and does nothing else with the heap: no allocation, no field access.
///
/// - Parameters:
///   - context: The pointer given at registration. It has to stay valid
///     until the source is removed, so it points at memory with a stable
///     address, not at a Swift value that can move.
///   - heap: The heap that is collecting.
public typealias RootScanner = (_ context: UnsafeMutableRawPointer?, _ heap: inout Heap) -> Void

struct RootSource {
	var context: UnsafeMutableRawPointer?
	var scan: RootScanner?
	// True for a source that is asked after everything the other roots
	// reach has been marked; see `addLateRootSource`.
	var isLate = false
}

// MARK: - Permanent roots

extension Heap {
	/// Adds a value to the permanent root table.
	///
	/// The table holds what lives independently of any frame: types,
	/// constants, symbols, global variables and the handles of the host.
	///
	/// - Returns: The slot; pass it to ``removePermanentRoot(_:)`` when the
	///   value no longer needs to be kept alive.
	public mutating func addPermanentRoot(_ value: Value) -> RootIndex {
		let slot: Int
		if permanentFreeHead >= 0 {
			slot = permanentFreeHead
			// A free slot is `absent` with the next free slot, plus one, in
			// its payload; the collector skips it like any absent value.
			permanentFreeHead = Int(permanentRoots[slot].rawPayload) - 1
		} else {
			if permanentHighWater == permanentCapacity {
				permanentCapacity *= 2
				permanentRoots = grownBuffer(permanentRoots, count: permanentHighWater, newCapacity: permanentCapacity)
			}
			slot = permanentHighWater
			permanentHighWater += 1
		}
		permanentRoots[slot] = value
		permanentLive += 1
		return RootIndex(raw: UInt32(slot))
	}

	/// Frees a slot of the permanent root table. The slot must not be used
	/// afterwards.
	public mutating func removePermanentRoot(_ index: RootIndex) {
		let slot = Int(index.raw)
		precondition(slot < permanentHighWater, "permanent root index out of range")
		permanentRoots[slot] = Value(tagWord: Value.absentTag, payload: UInt64(permanentFreeHead + 1))
		permanentFreeHead = slot
		permanentLive -= 1
	}

	/// Reads a slot of the permanent root table.
	public func permanentRoot(_ index: RootIndex) -> Value {
		precondition(Int(index.raw) < permanentHighWater, "permanent root index out of range")
		return permanentRoots[Int(index.raw)]
	}

	/// Replaces the value in a slot of the permanent root table.
	public mutating func setPermanentRoot(_ index: RootIndex, to value: Value) {
		precondition(Int(index.raw) < permanentHighWater, "permanent root index out of range")
		permanentRoots[Int(index.raw)] = value
	}

	/// Number of slots of the permanent root table in use.
	public var permanentRootCount: Int { permanentLive }
}

// MARK: - Scoped roots

extension Heap {
	/// Opens a scope of scoped roots.
	///
	/// Swift code that keeps a reference across an allocating call protects
	/// it for the duration of a scope:
	///
	/// ```swift
	/// let scope = heap.openScope()
	/// defer { heap.closeScope(scope) }
	/// heap.protect(first)
	/// let second = heap.makeStr("…")   // may collect; `first` survives
	/// ```
	///
	/// Objects do not move, so the caller keeps using its own copy of the
	/// value; the slot only keeps the object alive.
	@inlinable @inline(__always)
	public func openScope() -> RootScope {
		RootScope(top: shadowTop)
	}

	/// Closes a scope: every root protected since the matching
	/// ``openScope()`` is released. Scopes close in the reverse order of
	/// opening.
	@inlinable @inline(__always)
	public mutating func closeScope(_ scope: RootScope) {
		assert(scope.top <= shadowTop, "scopes closed out of order")
		shadowTop = scope.top
	}

	/// Keeps a value alive until the current scope is closed.
	///
	/// - Returns: The slot, for code that wants to replace the protected
	///   value later (``setScopedRoot(_:to:)``); most callers ignore it.
	@inlinable @inline(__always)
	@discardableResult
	public mutating func protect(_ value: Value) -> ScopedRoot {
		if shadowTop == shadowCapacity {
			Heap.scopedRootOverflow(capacity: shadowCapacity)
		}
		let slot = shadowTop
		shadowBase[slot] = value
		shadowTop = slot &+ 1
		return ScopedRoot(slot: slot)
	}

	/// Keeps a value alive until the current scope is closed, and hands the
	/// same value back.
	///
	/// This is ``protect(_:)`` in the shape that fits around the call that
	/// produced the value, so that a fresh result is rooted in the
	/// statement that makes it:
	///
	/// ```swift
	/// let quotient = runtime.heap.keep(runtime.intFloorDivide(a, b))
	/// let other = runtime.heap.keep(runtime.intFloorDivide(c, d))   // `quotient` survives
	/// ```
	///
	/// Every function that allocates returns a value nobody roots. A value
	/// that is looked at again after *any later* allocation has to be kept,
	/// however soon afterwards: in the mode that collects before every
	/// allocation, the very next one frees it.
	@inlinable @inline(__always)
	public mutating func keep(_ value: Value) -> Value {
		protect(value)
		return value
	}

	@usableFromInline @inline(never)
	static func scopedRootOverflow(capacity: Int) -> Never {
		fatalError("RakuKit heap: more than \(capacity) scoped roots; native code recursed too deep")
	}

	/// Reads a scoped root.
	@inlinable @inline(__always)
	public func scopedRoot(_ root: ScopedRoot) -> Value {
		assert(root.slot < shadowTop, "scoped root used after its scope was closed")
		return shadowBase[root.slot]
	}

	/// Replaces the value kept alive by a scoped root.
	@inlinable @inline(__always)
	public mutating func setScopedRoot(_ root: ScopedRoot, to value: Value) {
		assert(root.slot < shadowTop, "scoped root used after its scope was closed")
		shadowBase[root.slot] = value
	}

	/// The memory of a scoped root and of the roots protected after it.
	///
	/// Roots protected one after another are adjacent, and the stack never
	/// moves, so the pointer can serve as an argument list for native code.
	@inlinable @inline(__always)
	public func scopedRootPointer(_ root: ScopedRoot) -> UnsafeMutablePointer<Value> {
		assert(root.slot < shadowTop, "scoped root used after its scope was closed")
		return shadowBase + root.slot
	}

	/// Number of scoped roots currently protected.
	@inlinable @inline(__always)
	public var scopedRootCount: Int { shadowTop }
}

// MARK: - Root sources

extension Heap {
	/// Registers an owner of values that live outside the heap.
	///
	/// This is how the registers and frames of the virtual machine become
	/// roots: each task registers a source whose scanner reports the used
	/// part of its register segments and the references in its frame records.
	///
	/// - Parameters:
	///   - context: Passed back to `scan`; has to point at memory with a
	///     stable address.
	///   - scan: Called once per collection, see ``RootScanner``.
	/// - Returns: The identifier for ``removeRootSource(_:)``.
	public mutating func addRootSource(context: UnsafeMutableRawPointer?, scan: @escaping RootScanner) -> RootSourceID {
		var index = 0
		while index < rootSourceCount {
			if rootSources[index].scan == nil {
				rootSources[index] = RootSource(context: context, scan: scan)
				return RootSourceID(raw: index)
			}
			index += 1
		}
		if rootSourceCount == rootSourceCapacity {
			let grown = UnsafeMutablePointer<RootSource>.allocate(capacity: rootSourceCapacity * 2)
			grown.moveInitialize(from: rootSources, count: rootSourceCount)
			rootSources.deallocate()
			rootSources = grown
			rootSourceCapacity *= 2
		}
		(rootSources + rootSourceCount).initialize(to: RootSource(context: context, scan: scan))
		rootSourceCount += 1
		return RootSourceID(raw: rootSourceCount - 1)
	}

	/// Registers an owner of values that are alive only while some object
	/// of the heap is: memory outside the heap that belongs to an object,
	/// like the registers of a suspended task that its iterator owns.
	///
	/// The scanner of such a source is called once per collection, after
	/// everything reachable from the other roots has been marked. It asks
	/// which of its owners are marked (``isMarked(_:)``), reports what
	/// belongs to those, and has what it reported traced
	/// (``traceReported()``) before it asks again, until nothing new turns
	/// up: what one owner keeps alive may be the owner of something else.
	/// What belongs to an owner that stays unmarked is not reported, and
	/// the owner is freed like any object nothing reaches.
	///
	/// - Parameters:
	///   - context: Passed back to `scan`; points at memory with a stable
	///     address.
	///   - scan: The scanner.
	/// - Returns: The identifier for ``removeRootSource(_:)``.
	public mutating func addLateRootSource(context: UnsafeMutableRawPointer?, scan: @escaping RootScanner) -> RootSourceID {
		let id = addRootSource(context: context, scan: scan)
		rootSources[id.raw].isLate = true
		return id
	}

	/// Tells whether a collection that is running has reached an object.
	/// Valid only inside a ``RootScanner``.
	public func isMarked(_ ref: ObjRef) -> Bool {
		assert(isCollecting, "marks exist only during a collection")
		return headerPointer(Int(ref.index)).pointee.flags.rawValue & ObjectHeader.Flags.marked.rawValue != 0
	}

	/// Traces everything reported so far: when it returns, every object
	/// reachable from what any scanner has reported is marked. Valid only
	/// inside a ``RootScanner``.
	public mutating func traceReported() {
		assert(isCollecting, "objects are traced only during a collection")
		drainMarkStack()
	}

	/// Removes a root source; its scanner is not called any more.
	///
	/// The identifier is dead afterwards: its number is handed out again to
	/// a source registered later, so removing twice would remove a stranger.
	public mutating func removeRootSource(_ id: RootSourceID) {
		precondition(id.raw >= 0 && id.raw < rootSourceCount, "root source identifier out of range")
		rootSources[id.raw] = RootSource(context: nil, scan: nil)
	}

	/// Number of registered root sources.
	public var registeredRootSourceCount: Int {
		var count = 0
		var index = 0
		while index < rootSourceCount {
			if rootSources[index].scan != nil {
				count += 1
			}
			index += 1
		}
		return count
	}
}
