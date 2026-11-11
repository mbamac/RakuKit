// An integer of any size as a Swift value, outside any interpreter.

/// An integer of any size as a plain Swift value.
///
/// The interpreter does not compute with this type: its integers are
/// values and heap objects, and its arithmetic runs in the runtime's limb
/// arena. This type puts the same arithmetic (``IntArithmetic`` over the
/// kernels of ``BigIntKernel``) behind value semantics, for code that has
/// no runtime at hand: tests of the arithmetic, measurements, and a host
/// that wants the digits of a number. Every operation sets up working
/// memory of its own, so it is not meant for inner loops.
///
/// The value is always normalized: no zero limbs on top, and zero is not
/// negative. Two values are therefore equal exactly when their fields are.
public struct BigInteger: Equatable, Hashable, Sendable, Comparable, CustomStringConvertible {
	/// The limbs of the magnitude, least significant first; empty for zero.
	public private(set) var limbs: [UInt64]
	/// True for a number below zero.
	public private(set) var isNegative: Bool

	// MARK: Creation

	/// Creates a number from the limbs of its magnitude, least significant
	/// first. Zero limbs on top are dropped.
	public init(limbs: [UInt64], isNegative: Bool = false) {
		var count = limbs.count
		while count > 0 && limbs[count - 1] == 0 {
			count -= 1
		}
		self.limbs = Array(limbs[0..<count])
		self.isNegative = isNegative && count > 0
	}

	/// Creates a number from a 64-bit integer.
	public init(_ value: Int64) {
		self.init(limbs: [value.magnitude], isNegative: value < 0)
	}

	/// Creates a number from decimal text: an optional `+` or `-` and
	/// ASCII digits, nothing else.
	///
	/// - Returns: `nil` when the text is not of that form.
	public init?(decimal text: String) {
		var digits: [UInt8] = []
		digits.reserveCapacity(text.utf8.count)
		var negative = false
		var first = true
		for byte in text.utf8 {
			if first && (byte == 43 || byte == 45) {
				negative = byte == 45
				first = false
				continue
			}
			first = false
			guard byte >= 48 && byte <= 57 else {
				return nil
			}
			digits.append(byte - 48)
		}
		if digits.isEmpty {
			return nil
		}
		self.init(digits: digits, radix: 10, isNegative: negative)
	}

	/// Creates a number from digits.
	///
	/// - Parameters:
	///   - digits: Digit values, each below the radix, most significant
	///     first.
	///   - radix: From 2 to 36.
	///   - isNegative: The sign.
	public init(digits: [UInt8], radix: Int, isNegative: Bool = false) {
		precondition(radix >= 2 && radix <= 36, "radix out of range")
		let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: digits.count < 1 ? 1 : digits.count)
		var index = 0
		while index < digits.count {
			precondition(Int(digits[index]) < radix, "digit out of range for the radix")
			buffer[index] = digits[index]
			index += 1
		}
		var arena = LimbArena()
		let view = IntArithmetic.parse(digits: UnsafePointer(buffer), count: digits.count, radix: radix, negative: isNegative, &arena)
		self.init(copying: view)
		buffer.deallocate()
	}

	/// Creates the integer part of a floating-point number, rounded toward
	/// zero.
	///
	/// - Returns: `nil` for a NaN or an infinity.
	public init?(truncating number: Double) {
		var arena = LimbArena()
		guard let view = IntArithmetic.fromDouble(number, &arena) else {
			return nil
		}
		self.init(copying: view)
	}

	/// Copies a number out of the memory an ``IntView`` points at.
	public init(copying view: IntView) {
		var copied: [UInt64] = []
		copied.reserveCapacity(view.count)
		var index = 0
		while index < view.count {
			copied.append(view.limbs[index])
			index += 1
		}
		self.init(limbs: copied, isNegative: view.isNegative)
	}

	// The number as the arithmetic sees it, copied into an arena.
	func view(_ arena: inout LimbArena) -> IntView {
		IntArithmetic.view(copying: limbs, negative: isNegative, &arena)
	}

	// MARK: Reading

	/// The number as a 64-bit integer, when it is one.
	public var int64Value: Int64? {
		if limbs.isEmpty {
			return 0
		}
		if limbs.count > 1 {
			return nil
		}
		if isNegative {
			return limbs[0] <= 0x8000_0000_0000_0000 ? Int64(bitPattern: 0 &- limbs[0]) : nil
		}
		return limbs[0] <= 0x7FFF_FFFF_FFFF_FFFF ? Int64(bitPattern: limbs[0]) : nil
	}

	/// The decimal text of the number.
	public var description: String {
		var arena = LimbArena()
		let operand = view(&arena)
		return IntArithmetic.decimalString(operand, &arena)
	}

	/// The nearest `Double`, ties to even; an infinity beyond its range.
	public var doubleValue: Double {
		var arena = LimbArena()
		return IntArithmetic.toDouble(view(&arena))
	}

	/// The `Double` nearest to the quotient of two integers, rounded once.
	/// The divisor is not zero.
	public static func ratio(_ numerator: BigInteger, _ denominator: BigInteger) -> Double {
		var arena = LimbArena()
		let x = numerator.view(&arena)
		let y = denominator.view(&arena)
		return IntArithmetic.ratioToDouble(x, y, &arena)
	}

	// MARK: Order

	/// The order of the integers.
	public static func < (a: BigInteger, b: BigInteger) -> Bool {
		var arena = LimbArena()
		let x = a.view(&arena)
		let y = b.view(&arena)
		return IntArithmetic.compare(x, y) < 0
	}

	// MARK: Arithmetic

	/// The sum.
	public static func + (a: BigInteger, b: BigInteger) -> BigInteger {
		var arena = LimbArena()
		let x = a.view(&arena)
		let y = b.view(&arena)
		return BigInteger(copying: IntArithmetic.add(x, y, &arena))
	}

	/// The difference.
	public static func - (a: BigInteger, b: BigInteger) -> BigInteger {
		var arena = LimbArena()
		let x = a.view(&arena)
		let y = b.view(&arena)
		return BigInteger(copying: IntArithmetic.subtract(x, y, &arena))
	}

	/// The negation.
	public static prefix func - (a: BigInteger) -> BigInteger {
		BigInteger(limbs: a.limbs, isNegative: !a.isNegative)
	}

	/// The product, by the method the operand lengths call for.
	public static func * (a: BigInteger, b: BigInteger) -> BigInteger {
		a.multiplied(by: b, karatsubaThreshold: BigIntKernel.karatsubaThreshold)
	}

	/// The product, with the operand length from which the splitting
	/// multiplication takes over given explicitly: a small value forces
	/// it, `Int.max` forces the quadratic loop.
	public func multiplied(by other: BigInteger, karatsubaThreshold: Int) -> BigInteger {
		var arena = LimbArena()
		let x = view(&arena)
		let y = other.view(&arena)
		return BigInteger(copying: IntArithmetic.multiply(x, y, &arena, karatsubaThreshold: karatsubaThreshold))
	}

	/// Division rounded toward negative infinity and its remainder, which
	/// has the sign of the divisor. The divisor is not zero.
	public func floorDivided(by divisor: BigInteger) -> (quotient: BigInteger, remainder: BigInteger) {
		var arena = LimbArena()
		let x = view(&arena)
		let y = divisor.view(&arena)
		let division = IntArithmetic.floorDivide(x, y, &arena)
		return (BigInteger(copying: division.quotient), BigInteger(copying: division.remainder))
	}

	/// The greatest common divisor, never negative.
	public func gcd(_ other: BigInteger) -> BigInteger {
		var arena = LimbArena()
		let x = view(&arena)
		let y = other.view(&arena)
		return BigInteger(copying: IntArithmetic.gcd(x, y, &arena))
	}

	/// The number raised to a power.
	///
	/// - Parameters:
	///   - exponent: The exponent.
	///   - limit: The longest result accepted, in limbs.
	/// - Returns: The power, or `nil` when it would be longer than `limit`.
	public func power(_ exponent: UInt64, limit: Int = 1 << 20) -> BigInteger? {
		var arena = LimbArena()
		let x = view(&arena)
		guard let result = IntArithmetic.power(x, exponent, limit: limit, &arena) else {
			return nil
		}
		return BigInteger(copying: result)
	}

	// MARK: Bits

	/// A bitwise operation with two's complement meaning.
	public func bitwise(_ operation: BigIntKernel.BitOperation, _ other: BigInteger) -> BigInteger {
		var arena = LimbArena()
		let x = view(&arena)
		let y = other.view(&arena)
		return BigInteger(copying: IntArithmetic.bitwise(operation, x, y, &arena))
	}

	/// Every bit flipped: `-self - 1`.
	public var bitwiseNot: BigInteger {
		var arena = LimbArena()
		let x = view(&arena)
		return BigInteger(copying: IntArithmetic.bitwiseNot(x, &arena))
	}

	/// The number times `2^bits`, for a bit count that is not negative.
	public func shiftedLeft(by bits: Int) -> BigInteger {
		var arena = LimbArena()
		let x = view(&arena)
		return BigInteger(copying: IntArithmetic.shiftLeft(x, by: bits, &arena))
	}

	/// The number divided by `2^bits` and rounded toward negative
	/// infinity, for a bit count that is not negative.
	public func shiftedRight(by bits: Int) -> BigInteger {
		var arena = LimbArena()
		let x = view(&arena)
		return BigInteger(copying: IntArithmetic.shiftRight(x, by: bits, &arena))
	}
}
