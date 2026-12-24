// The interpreter value: one tag word and eight bytes of payload.

/// A reference to an object on the interpreter heap.
///
/// The reference is the index of the 16-byte granule where the object header
/// starts. Index 0 is never allocated and stands for "no object". The index
/// stays the same for the whole life of the object, because the collector
/// does not move objects, so it also serves as the object identity.
public struct ObjRef: BitwiseCopyable, Sendable, Hashable {
	/// Index of the first granule of the object; 0 means "no object".
	public var index: UInt32

	/// Creates a reference from a granule index.
	@inlinable @inline(__always)
	public init(index: UInt32) {
		self.index = index
	}

	/// The reference that points at no object.
	///
	/// Named `null`, not `none`, so that it never gets confused with
	/// `Optional.none` where an optional reference is expected.
	@inlinable @inline(__always)
	public static var null: ObjRef { ObjRef(index: 0) }

	/// True when the reference points at no object.
	@inlinable @inline(__always)
	public var isNull: Bool { index == 0 }
}

/// The value the interpreter computes with.
///
/// A value is 16 bytes: a tag word and 8 bytes of payload. It is bitwise
/// copyable and never holds a Swift reference, so registers and object fields
/// can be copied, zero-filled and scanned by the collector as plain memory.
/// The all-zero bit pattern is ``absent``.
///
/// The tag tells a value from a reference to a container: `object` is the
/// object itself, `container` is a variable whose content has to be read with
/// an explicit ``Heap/decont(_:)``.
///
/// The representation is private to this file. Everything else goes through
/// the constructors and accessors below, so the layout can change (for
/// example to an 8-byte word with tag bits) without touching the callers.
public struct Value: BitwiseCopyable, Sendable, Equatable {
	// The tag sits in the low byte; the other bytes stay zero so that two
	// values are equal exactly when both words are equal.
	@usableFromInline var tagWord: UInt64
	@usableFromInline var payload: UInt64

	@inlinable @inline(__always)
	init(tagWord: UInt64, payload: UInt64) {
		self.tagWord = tagWord
		self.payload = payload
	}
}

extension Value {
	/// The kind of a value.
	///
	/// Tags of values that carry an ``ObjRef`` have bit 3 set, which lets the
	/// collector test for a reference with one mask.
	public enum Tag: UInt8, Sendable, BitwiseCopyable {
		/// No value: an unset register, a missing argument, an empty slot.
		case absent = 0
		/// A small `Int`, kept as `Int64` in the payload.
		case int = 1
		/// A `Num`, kept as `Double` in the payload.
		case num = 2
		/// A `Bool`; the payload is 0 or 1.
		case bool = 3
		/// A native signed integer.
		case nativeInt = 4
		/// A native unsigned integer.
		case nativeUInt = 5
		/// A native floating-point number.
		case nativeNum = 6
		/// A reference to a `Proxy` used as the container it is; reading
		/// the content anew means asking the code of the `Proxy`.
		case proxy = 13
		/// A reference to a heap object used as a value.
		case object = 8
		/// A reference to a container; reading the content needs `decont`.
		case container = 12
		/// A native string: a reference to a string object.
		case nativeStr = 10
		/// Not a value. No constructor produces it; it shows up when memory
		/// of a freed object is read.
		case invalid = 0xFF
	}

	@inlinable @inline(__always) static var absentTag: UInt64 { 0 }
	@inlinable @inline(__always) static var intTag: UInt64 { 1 }
	@inlinable @inline(__always) static var numTag: UInt64 { 2 }
	@inlinable @inline(__always) static var boolTag: UInt64 { 3 }
	@inlinable @inline(__always) static var nativeIntTag: UInt64 { 4 }
	@inlinable @inline(__always) static var nativeUIntTag: UInt64 { 5 }
	@inlinable @inline(__always) static var nativeNumTag: UInt64 { 6 }
	@inlinable @inline(__always) static var objectTag: UInt64 { 8 }
	// The two tags of containers are the two largest of all, so that one
	// comparison tells a container from everything else.
	@inlinable @inline(__always) static var containerTag: UInt64 { 12 }
	@inlinable @inline(__always) static var nativeStrTag: UInt64 { 10 }
	// A container too: a `Proxy` held as one.
	@inlinable @inline(__always) static var proxyTag: UInt64 { 13 }
	@inlinable @inline(__always) static var referenceBit: UInt64 { 8 }

	/// The kind of the value; ``Tag/invalid`` for a bit pattern that no
	/// constructor produces.
	@inlinable
	public var tag: Tag {
		guard tagWord <= 0xFF, let tag = Tag(rawValue: UInt8(truncatingIfNeeded: tagWord)) else {
			return .invalid
		}
		return tag
	}

	/// The payload bits, for diagnostics and tests.
	@inlinable @inline(__always)
	public var rawPayload: UInt64 { payload }
}

// MARK: - Constructors

extension Value {
	/// The value that stands for "nothing here".
	///
	/// Named `absent`, not `none`, so that it never gets confused with
	/// `Optional.none` where an optional value is expected.
	@inlinable @inline(__always)
	public static var absent: Value { Value(tagWord: absentTag, payload: 0) }

	/// A small `Int`.
	@inlinable @inline(__always)
	public static func int(_ value: Int64) -> Value {
		Value(tagWord: intTag, payload: UInt64(bitPattern: value))
	}

	/// A `Num`. The bit pattern is kept as is, including the sign of zero and
	/// the payload of a NaN.
	@inlinable @inline(__always)
	public static func num(_ value: Double) -> Value {
		Value(tagWord: numTag, payload: value.bitPattern)
	}

	/// A `Bool`.
	@inlinable @inline(__always)
	public static func bool(_ value: Bool) -> Value {
		Value(tagWord: boolTag, payload: value ? 1 : 0)
	}

	/// A heap object used as a value.
	@inlinable @inline(__always)
	public static func object(_ ref: ObjRef) -> Value {
		Value(tagWord: objectTag, payload: UInt64(ref.index))
	}

	/// A reference to a container object.
	@inlinable @inline(__always)
	public static func container(_ ref: ObjRef) -> Value {
		Value(tagWord: containerTag, payload: UInt64(ref.index))
	}

	/// A reference to a `Proxy` as the container it is.
	@inlinable @inline(__always)
	public static func proxy(_ ref: ObjRef) -> Value {
		Value(tagWord: proxyTag, payload: UInt64(ref.index))
	}

	/// A native signed integer.
	@inlinable @inline(__always)
	public static func nativeInt(_ value: Int64) -> Value {
		Value(tagWord: nativeIntTag, payload: UInt64(bitPattern: value))
	}

	/// A native unsigned integer.
	@inlinable @inline(__always)
	public static func nativeUInt(_ value: UInt64) -> Value {
		Value(tagWord: nativeUIntTag, payload: value)
	}

	/// A native floating-point number.
	@inlinable @inline(__always)
	public static func nativeNum(_ value: Double) -> Value {
		Value(tagWord: nativeNumTag, payload: value.bitPattern)
	}

	/// A native string; `ref` points at a string object.
	@inlinable @inline(__always)
	public static func nativeStr(_ ref: ObjRef) -> Value {
		Value(tagWord: nativeStrTag, payload: UInt64(ref.index))
	}
}

// MARK: - Tests

extension Value {
	/// True for ``absent``.
	@inlinable @inline(__always)
	public var isAbsent: Bool { tagWord == Value.absentTag }

	/// True for a small `Int`.
	@inlinable @inline(__always)
	public var isInt: Bool { tagWord == Value.intTag }

	/// True for a `Num`.
	@inlinable @inline(__always)
	public var isNum: Bool { tagWord == Value.numTag }

	/// True for a `Bool`.
	@inlinable @inline(__always)
	public var isBool: Bool { tagWord == Value.boolTag }

	/// True for a heap object used as a value.
	@inlinable @inline(__always)
	public var isObject: Bool { tagWord == Value.objectTag }

	/// True for a reference to a container.
	@inlinable @inline(__always)
	public var isContainer: Bool { tagWord >= Value.containerTag }

	/// True for a reference to a container whose content is in the
	/// container itself: any container but a `Proxy`.
	@inlinable @inline(__always)
	public var isPlainContainer: Bool { tagWord == Value.containerTag }

	/// True for a reference to a `Proxy` as a container: its content is
	/// what its code gave the last time it was asked, and reading it
	/// anew means asking that code.
	@inlinable @inline(__always)
	public var isProxy: Bool { tagWord == Value.proxyTag }

	/// True for every value but ``absent`` and a reference to a `Proxy`:
	/// what an instruction that reads an element hands on without a
	/// second look. One comparison: absent wraps around to the largest
	/// number, and the tag of a proxy is the largest tag.
	@inlinable @inline(__always)
	public var isPlainlyPresent: Bool { tagWord &- 1 < Value.proxyTag &- 1 }
	// 12, the tag of a plain container, passes: 11 is below 12.

	/// True for a native signed integer.
	@inlinable @inline(__always)
	public var isNativeInt: Bool { tagWord == Value.nativeIntTag }

	/// True for a native unsigned integer.
	@inlinable @inline(__always)
	public var isNativeUInt: Bool { tagWord == Value.nativeUIntTag }

	/// True for a native floating-point number.
	@inlinable @inline(__always)
	public var isNativeNum: Bool { tagWord == Value.nativeNumTag }

	/// True for a native string.
	@inlinable @inline(__always)
	public var isNativeStr: Bool { tagWord == Value.nativeStrTag }

	/// True when the payload is an ``ObjRef`` the collector has to follow.
	@inlinable @inline(__always)
	public var holdsReference: Bool {
		// The reference tags (8, 10, 12 and 13) pass both tests, and so do 9
		// and 11, which no constructor makes. The upper bound keeps garbage
		// read from a freed object from being followed.
		(tagWord & Value.referenceBit) != 0 && tagWord <= Value.proxyTag
	}

	/// True when both values are small `Int`s; the test of the arithmetic
	/// fast path.
	@inlinable @inline(__always)
	public static func bothInt(_ a: Value, _ b: Value) -> Bool {
		((a.tagWord ^ intTag) | (b.tagWord ^ intTag)) == 0
	}

	/// True when both values are `Num`s.
	@inlinable @inline(__always)
	public static func bothNum(_ a: Value, _ b: Value) -> Bool {
		((a.tagWord ^ numTag) | (b.tagWord ^ numTag)) == 0
	}
}

// MARK: - Payload access

extension Value {
	/// The integer of an `int` or `nativeInt` value. The tag is checked only
	/// in debug builds.
	@inlinable @inline(__always)
	public var intValue: Int64 {
		assert(isInt || isNativeInt, "intValue read from a value that is not an integer")
		return Int64(bitPattern: payload)
	}

	/// The integer of a `nativeUInt` value. The tag is checked only in debug
	/// builds.
	@inlinable @inline(__always)
	public var uintValue: UInt64 {
		assert(isNativeUInt, "uintValue read from a value that is not an unsigned integer")
		return payload
	}

	/// The number of a `num` or `nativeNum` value. The tag is checked only in
	/// debug builds.
	@inlinable @inline(__always)
	public var numValue: Double {
		assert(isNum || isNativeNum, "numValue read from a value that is not a number")
		return Double(bitPattern: payload)
	}

	/// The truth value of a `bool` value. The tag is checked only in debug
	/// builds.
	@inlinable @inline(__always)
	public var boolValue: Bool {
		assert(isBool, "boolValue read from a value that is not a Bool")
		return payload != 0
	}

	/// The reference of an `object`, `container` or `nativeStr` value. The
	/// tag is checked only in debug builds.
	@inlinable @inline(__always)
	public var ref: ObjRef {
		assert(holdsReference, "ref read from a value that holds no reference")
		return ObjRef(index: UInt32(truncatingIfNeeded: payload))
	}

	// The reference index without the tag check, for the collector, which
	// has just tested `holdsReference` itself.
	@inlinable @inline(__always)
	var referenceIndex: UInt32 { UInt32(truncatingIfNeeded: payload) }
}
