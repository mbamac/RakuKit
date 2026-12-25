// The header every heap cell starts with, and the small identifiers kept in it.

/// The identifier of an internal type: an index into the type table.
public struct TypeID: BitwiseCopyable, Sendable, Hashable {
	/// Index of the type record; 0 is not a type.
	public var raw: UInt32

	/// Creates an identifier from a type table index.
	@inlinable @inline(__always)
	public init(raw: UInt32) {
		self.raw = raw
	}

	/// Not a type. In an object header it marks a cell that holds no object.
	@inlinable @inline(__always)
	public static var null: TypeID { TypeID(raw: 0) }
}

/// The identifier of a Swift type stored as a payload inside heap cells.
///
/// The heap keeps one deinitializer per kind and runs it when the collector
/// frees a cell that carries such a payload.
public struct PayloadKind: BitwiseCopyable, Sendable, Hashable {
	/// Index of the kind; 0 means the cell has no Swift payload.
	public var raw: UInt8

	/// Creates an identifier from an index.
	@inlinable @inline(__always)
	public init(raw: UInt8) {
		self.raw = raw
	}

	/// No Swift payload.
	@inlinable @inline(__always)
	public static var null: PayloadKind { PayloadKind(raw: 0) }

	/// The payload of a string object (``StrPayload``); registered by every
	/// heap at creation.
	@inlinable @inline(__always)
	public static var str: PayloadKind { PayloadKind(raw: 1) }
}

/// The first granule of every heap cell.
///
/// The header alone tells the collector everything it needs: how long the
/// cell is, how many traced fields follow the header and whether the rest of
/// the cell is a Swift payload to deinitialize. The collector therefore never
/// reads the type table.
///
/// Layout of a cell: header (1 granule), `fieldCount` values (1 granule
/// each), then untraced bytes: a Swift payload or raw data.
///
/// A cell that holds no object has `typeID == .null`; `fieldCount` is then
/// the granule index of the next cell on the same free list.
public struct ObjectHeader: BitwiseCopyable, Sendable {
	/// Bits of ``flags``.
	public struct Flags: OptionSet, BitwiseCopyable, Sendable {
		/// The raw bits.
		public var rawValue: UInt8

		/// Creates a set from raw bits.
		@inlinable @inline(__always)
		public init(rawValue: UInt8) {
			self.rawValue = rawValue
		}

		/// Set by the mark phase, cleared by the sweep.
		public static let marked = Flags(rawValue: 1 << 0)
		/// The object is a type object: the undefined instance of its type.
		public static let typeObject = Flags(rawValue: 1 << 1)
		/// The cell carries a Swift payload that has to be deinitialized.
		public static let finalizable = Flags(rawValue: 1 << 2)
		/// The cell lives in the large object space.
		public static let large = Flags(rawValue: 1 << 3)
		/// The cell is freed but kept out of reuse; `aux` counts the
		/// collections it has waited.
		public static let quarantined = Flags(rawValue: 1 << 4)
		/// The `DESTROY` methods of the object have been called, or are
		/// being called: the object is never queued for them again, and is
		/// freed like any other once nothing reaches it.
		public static let destroyed = Flags(rawValue: 1 << 5)
	}

	/// The internal type of the object; `.null` for a cell without an object.
	public var typeID: TypeID
	/// Length of the whole cell in granules, header included.
	public var sizeGranules: UInt32
	/// Number of traced fields after the header.
	public var fieldCount: UInt32
	/// Collector and representation bits.
	public var flags: Flags
	/// The kind of the Swift payload; meaningful with `Flags.finalizable`,
	/// and also used to recognize a representation (a string) by its payload.
	public var payloadKind: PayloadKind
	/// Sixteen bits for the object's own use (for example descriptor flags).
	public var aux: UInt16

	/// Creates a header.
	@inlinable @inline(__always)
	public init(typeID: TypeID, sizeGranules: UInt32, fieldCount: UInt32, flags: Flags, payloadKind: PayloadKind, aux: UInt16) {
		self.typeID = typeID
		self.sizeGranules = sizeGranules
		self.fieldCount = fieldCount
		self.flags = flags
		self.payloadKind = payloadKind
		self.aux = aux
	}

	/// True when the cell holds an object.
	@inlinable @inline(__always)
	public var isObject: Bool { typeID.raw != 0 }

	/// True when the mark bit is set.
	@inlinable @inline(__always)
	public var isMarked: Bool { flags.rawValue & 0x01 != 0 }

	/// True for a type object.
	@inlinable @inline(__always)
	public var isTypeObject: Bool { flags.rawValue & 0x02 != 0 }

	/// True when the cell carries a Swift payload to deinitialize.
	@inlinable @inline(__always)
	public var isFinalizable: Bool { flags.rawValue & 0x04 != 0 }

	/// True for a cell in the large object space.
	@inlinable @inline(__always)
	public var isLarge: Bool { flags.rawValue & 0x08 != 0 }

	/// True for a freed cell kept out of reuse.
	@inlinable @inline(__always)
	public var isQuarantined: Bool { flags.rawValue & 0x10 != 0 }

	/// True for an object whose `DESTROY` methods have been called.
	@inlinable @inline(__always)
	public var isDestroyed: Bool { flags.rawValue & 0x20 != 0 }
}
