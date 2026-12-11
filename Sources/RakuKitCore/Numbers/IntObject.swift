// The two forms of an `Int` and the one place that chooses between them.
//
// An `Int` that fits in 64 bits is an immediate value. Any other `Int` is a
// heap object: an object of the type `Int` whose untraced bytes hold a
// signed limb count followed by the limbs of the magnitude, least
// significant first, without zero limbs on top.
//
//   payload + 0   Int      number of limbs, negated for a negative number
//   payload + 8   UInt64…  the limbs
//
// The limbs lie inside the cell. The collector therefore accounts for them
// like for any other object memory, a long number lands in the large object
// space by the ordinary path, and freeing a number needs no deinitializer.

extension PayloadKind {
	/// Marks the object of a big `Int`. No Swift value is stored under this
	/// kind; it only tells the representation, as the string payload does
	/// for strings, so an object of a type derived from `Int` is still an
	/// integer to the runtime.
	@inlinable @inline(__always)
	public static var bigInt: PayloadKind { PayloadKind(raw: 3) }
}

extension Heap {
	/// Tells whether a value is an `Int` in its big form. A container
	/// reference is not; read its content first.
	@inlinable @inline(__always)
	public func isBigInt(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.bigInt.raw
	}

	/// Tells whether a value is a defined `Int` of either form. `Bool` is
	/// not counted: it has its own value kind.
	@inlinable @inline(__always)
	public func isInteger(_ value: Value) -> Bool {
		value.isInt || isBigInt(value)
	}

	/// An `Int` as a value that says by its form whether it fits 64 bits.
	///
	/// An `Int` object nearly always holds a number too large for the
	/// small form, but not always: an `Int` that a role was mixed into is
	/// an object whatever its size. Code that needs a machine integer (an
	/// index, a count) passes its operand through here first, and then
	/// knows that an object is a number out of range.
	///
	/// - Parameter value: Any value, without a container.
	/// - Returns: The small `Int` of the same number for an `Int` object
	///   whose number fits; `value` itself otherwise.
	public func plainInt(_ value: Value) -> Value {
		guard isBigInt(value) else {
			return value
		}
		let payload = payloadPointer(value.ref)
		let size = payload.load(as: Int.self)
		if size == 0 {
			return .int(0)
		}
		if size == 1 || size == -1,
			let small = Heap.smallInt(magnitude: (payload + 8).load(as: UInt64.self), negative: size < 0)
		{
			return .int(small)
		}
		return value
	}

	/// The sign and magnitude of a big `Int`, read in place.
	///
	/// The view points into the object's cell: it is valid as long as the
	/// object is alive, which without a root means until the next
	/// allocation.
	///
	/// - Parameter value: A value for which ``isBigInt(_:)`` is true.
	public func bigIntView(_ value: Value) -> IntView {
		assert(isBigInt(value), "bigIntView called on a value that is not a big Int")
		let payload = payloadPointer(value.ref)
		let size = payload.load(as: Int.self)
		let limbs = UnsafePointer((payload + 8).assumingMemoryBound(to: UInt64.self))
		return IntView(limbs: limbs, count: size < 0 ? -size : size, isNegative: size < 0)
	}

	// The 64-bit integer with the given sign and magnitude, when there is
	// one.
	@inline(__always)
	static func smallInt(magnitude: UInt64, negative: Bool) -> Int64? {
		if negative {
			// The magnitude of the smallest Int64 is 2^63, one more than
			// the largest; negating it in 64 bits gives the right pattern.
			return magnitude <= 0x8000_0000_0000_0000 ? Int64(bitPattern: 0 &- magnitude) : nil
		}
		return magnitude <= 0x7FFF_FFFF_FFFF_FFFF ? Int64(bitPattern: magnitude) : nil
	}

	/// Creates the `Int` with the given sign and magnitude.
	///
	/// **This is the one place where the form of an `Int` is chosen.**
	/// Whatever fits in 64 bits becomes an immediate value; everything else
	/// becomes a heap object with exactly as many limbs as the magnitude
	/// has. Every integer result goes through here, so two equal integers
	/// always have the same form, and equality, identity and hashing never
	/// have to compare an immediate value with an object.
	///
	/// - Parameter view: The number. Zero limbs on top are tolerated. The
	///   limbs have to stay readable across the allocation this function
	///   may make: memory of a limb arena, or a rooted object.
	/// - Returns: The value. Like every allocation this can start a
	///   collection first.
	public mutating func makeInt(_ view: IntView) -> Value {
		let count = BigIntKernel.significantCount(view.limbs, view.count)
		if count == 0 {
			return .int(0)
		}
		if count == 1, let small = Heap.smallInt(magnitude: view.limbs[0], negative: view.isNegative) {
			return .int(small)
		}
		let ref = allocate(type: .int, payloadBytes: 8 + count * 8, payloadKind: .bigInt)
		let payload = payloadPointer(ref)
		payload.storeBytes(of: view.isNegative ? -count : count, as: Int.self)
		(payload + 8).copyMemory(from: UnsafeRawPointer(view.limbs), byteCount: count * 8)
		return .object(ref)
	}

	/// Creates an object of a type derived from `Int` that holds a number:
	/// a value of an enumeration whose values are integers. Like an `Int`
	/// that a role was mixed into, it has the big form whatever its size,
	/// so arithmetic reads it as any big `Int` and gives a plain `Int`, and
	/// ``plainInt(_:)`` gives its number.
	///
	/// - Parameters:
	///   - number: The number.
	///   - type: A type derived from `Int` whose instances have no fields.
	/// - Returns: The object; not rooted.
	public mutating func makeIntObject(_ number: Int64, type: TypeID) -> Value {
		let count = number == 0 ? 0 : 1
		let ref = allocate(type: type, payloadBytes: 8 + count * 8, payloadKind: .bigInt)
		let payload = payloadPointer(ref)
		payload.storeBytes(of: number < 0 ? -count : count, as: Int.self)
		if count == 1 {
			(payload + 8).storeBytes(of: number.magnitude, as: UInt64.self)
		}
		return .object(ref)
	}

	/// The decimal text of an `Int` of either form.
	///
	/// This variant needs no runtime, and pays for it with working memory
	/// of its own for a big number; code that has the runtime at hand uses
	/// ``Runtime/intDecimalString(_:)``.
	public func intDecimalString(_ value: Value) -> String {
		if value.isInt {
			return String(value.intValue)
		}
		let view = bigIntView(value)
		// Room for a copy of the limbs and for the decimal pieces.
		var arena = LimbArena(initialLimbs: view.count + BigIntKernel.decimalChunkCapacity(view.count))
		return IntArithmetic.decimalString(view, &arena)
	}
}
