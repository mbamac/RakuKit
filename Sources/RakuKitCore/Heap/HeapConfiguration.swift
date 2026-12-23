// Heap parameters, the test mode switch, statistics and errors.

import Darwin

/// Parameters of one heap. Every interpreter has its own heap and its own
/// configuration; nothing here is process-wide.
public struct HeapConfiguration: Sendable, Equatable {
	/// The name of the environment variable that turns the stress mode on.
	public static let stressEnvironmentVariable = "RAKUKIT_GC_STRESS"

	/// Size of the address range reserved for objects, in bytes. Pages are
	/// committed lazily, so the reservation costs address space only. Clamped
	/// to 1 MiB ... 64 GiB (the reach of a 32-bit granule index) and rounded
	/// up to whole pages.
	public var reservedBytes: Int

	/// The smallest amount of allocation, in bytes, between two collections.
	public var minimumThresholdBytes: Int

	/// The next collection starts after allocating `liveHeapMultiplier` times
	/// the bytes that survived the previous one, but never earlier than after
	/// ``minimumThresholdBytes``.
	public var liveHeapMultiplier: Double

	/// Collect before every allocation. Makes a missing root fail at the
	/// first allocation after the reference was taken instead of at random.
	public var collectOnEveryAllocation: Bool

	/// Overwrite freed memory with ``Heap/poisonByte`` so that a read through
	/// a stale reference yields an invalid value instead of the old content.
	public var poisonFreedCells: Bool

	/// End the process when ``Heap/listCount(_:)`` is asked about a
	/// positional object with a part that is not computed yet: the reader
	/// would take the elements computed so far for all of them. Only a
	/// debug build looks at this; a reader that means the computed
	/// elements asks ``Heap/reifiedCount(_:)``.
	///
	/// Declared next to the other flags on purpose: here it lies in the
	/// padding behind them. One more word in this structure moves every
	/// field of the heap, and of whatever holds a heap, that follows it.
	public var trapsPrefixReads: Bool

	/// End the process when ``Heap/listSlot(_:_:)`` is asked for an
	/// element of an array whose elements have no containers: a reader
	/// that means to store into what it is given would not reach the
	/// array. Only a debug build looks at this; a reader that only reads
	/// asks ``Heap/elementValue(_:_:)``, one that hands the element out to
	/// be stored into asks `Runtime.elementSlot`.
	///
	/// In the padding behind the other flags, like ``trapsPrefixReads``.
	public var trapsPackedReads: Bool

	/// Number of collections a freed cell stays out of reuse. While it is
	/// quarantined, a stale reference to it is detected by the next
	/// collection and its poison is not overwritten by a new object. Works
	/// only together with ``poisonFreedCells``.
	public var quarantineCollections: Int

	/// Capacity of the stack of scoped roots, in slots of 16 bytes. The
	/// range is reserved up front and committed lazily, so pointers into it
	/// stay valid.
	public var scopedRootCapacity: Int

	/// The name of the environment variable that turns
	/// ``trapsPrefixReads`` on.
	public static let prefixTrapEnvironmentVariable = "RAKUKIT_LAZY_TRAP"

	/// The name of the environment variable that turns
	/// ``trapsPackedReads`` on.
	public static let packedTrapEnvironmentVariable = "RAKUKIT_PACKED_TRAP"

	/// The production configuration: 64 GiB reserved, a 16 MiB threshold,
	/// no test mode.
	public init() {
		trapsPrefixReads = false
		trapsPackedReads = false
		reservedBytes = 1 << 36
		minimumThresholdBytes = 16 << 20
		liveHeapMultiplier = 1.0
		collectOnEveryAllocation = false
		poisonFreedCells = false
		quarantineCollections = 0
		scopedRootCapacity = 1 << 20
	}

	/// The production configuration with the stress mode turned on.
	public static var stress: HeapConfiguration {
		var configuration = HeapConfiguration()
		configuration.enableStress()
		return configuration
	}

	/// Turns the stress mode on: a collection before every allocation,
	/// poisoned freed memory, a quarantine of 32 collections, and the
	/// trap for readers of a list that is not whole.
	public mutating func enableStress() {
		collectOnEveryAllocation = true
		poisonFreedCells = true
		quarantineCollections = 32
		trapsPrefixReads = true
	}

	/// The production configuration, with the stress mode turned on when the
	/// environment variable `RAKUKIT_GC_STRESS` asks for it.
	public static func fromEnvironment() -> HeapConfiguration {
		var configuration = HeapConfiguration()
		var value: String? = nil
		if let raw = getenv(stressEnvironmentVariable) {
			value = String(cString: raw)
		}
		if stressRequested(byEnvironmentValue: value) {
			configuration.enableStress()
		}
		var trap: String? = nil
		if let raw = getenv(prefixTrapEnvironmentVariable) {
			trap = String(cString: raw)
		}
		if stressRequested(byEnvironmentValue: trap) {
			configuration.trapsPrefixReads = true
		}
		var packedTrap: String? = nil
		if let raw = getenv(packedTrapEnvironmentVariable) {
			packedTrap = String(cString: raw)
		}
		if stressRequested(byEnvironmentValue: packedTrap) {
			configuration.trapsPackedReads = true
		}
		return configuration
	}

	/// Tells whether a value of `RAKUKIT_GC_STRESS` turns the stress mode on.
	///
	/// - Parameter value: The value of the variable, `nil` when it is not set.
	/// - Returns: `true` for any value other than the empty string and `0`.
	public static func stressRequested(byEnvironmentValue value: String?) -> Bool {
		guard let value else {
			return false
		}
		return !value.isEmpty && value != "0"
	}
}

/// A failure to create a heap.
public enum HeapError: Error, Sendable, Equatable {
	/// The system refused to reserve the address range.
	case reservationFailed(bytes: Int, errorNumber: Int32)
}

/// Counters of a heap, for tests and diagnostics. Reading them never
/// allocates and never collects.
public struct HeapStatistics: Sendable, Equatable {
	/// Number of collections run so far.
	public var collections = 0
	/// Number of objects allocated so far.
	public var allocatedObjects = 0
	/// Bytes handed out so far, counted in whole cells.
	public var allocatedBytes = 0
	/// Number of objects reclaimed so far.
	public var freedObjects = 0
	/// Number of Swift payloads deinitialized so far.
	public var finalizedPayloads = 0
	/// Number of objects that survived the last collection.
	public var liveObjectsAfterLastCollection = 0
	/// Bytes, in whole cells, that survived the last collection.
	public var liveBytesAfterLastCollection = 0
	/// The largest number of entries the mark stack has held.
	public var markStackHighWater = 0

	/// Creates zeroed counters.
	public init() {}
}
