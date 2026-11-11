// `Rat` and `FatRat`: the layout of the objects, the one place that creates
// the result of rational arithmetic, and the arithmetic of the operators
// that have instructions.
//
// The types live in the core because `+`, `-`, `*`, `%`, negation and the
// numeric comparisons are core functions shared with their instructions:
// what they do with a rational operand has to be decided where they are.
// Everything else about the types (methods, text forms, `/`, `**`, the
// constructors) is ordinary built-in code on top of the functions here.

extension TypeID {
	/// `Rat`.
	@inlinable @inline(__always)
	public static var rat: TypeID { TypeID(raw: 12) }

	/// `FatRat`.
	@inlinable @inline(__always)
	public static var fatRat: TypeID { TypeID(raw: 13) }
}

extension PayloadKind {
	/// Marks the object of a rational number, `Rat` or `FatRat`. No Swift
	/// value is stored under this kind; it tells the representation, so an
	/// object of a type derived from `Rat` is still a rational to the
	/// runtime.
	@inlinable @inline(__always)
	public static var rational: PayloadKind { PayloadKind(raw: 4) }
}

/// Field indices of a rational object, and the bit of its header that
/// tells the two kinds apart.
///
/// The invariants of every rational object: numerator and denominator are
/// `Int`s without a common divisor; the denominator is not negative; a zero
/// denominator goes with a numerator of -1, 0 or 1.
public enum RationalLayout {
	/// The numerator, an `Int` of either form; it carries the sign.
	@inlinable @inline(__always)
	public static var numerator: Int { 0 }

	/// The denominator, an `Int` of either form, never negative.
	@inlinable @inline(__always)
	public static var denominator: Int { 1 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 2 }

	/// The bit of the header's free bits set for a `FatRat`: a rational
	/// whose arithmetic never falls back to `Num`.
	@inlinable @inline(__always)
	public static var fatFlag: UInt16 { 1 }
}

extension Heap {
	/// Tells whether a value is a defined rational number, `Rat` or
	/// `FatRat`. A container reference is not; read its content first.
	@inlinable @inline(__always)
	public func isRational(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.rational.raw
	}

	/// Tells whether a rational is a `FatRat`.
	///
	/// - Parameter value: A value for which ``isRational(_:)`` is true.
	public func isFatRational(_ value: Value) -> Bool {
		aux(of: value.ref) & RationalLayout.fatFlag != 0
	}

	/// The numerator of a rational.
	public func numerator(of value: Value) -> Value {
		field(value.ref, RationalLayout.numerator)
	}

	/// The denominator of a rational.
	public func denominator(of value: Value) -> Value {
		field(value.ref, RationalLayout.denominator)
	}
}

extension Runtime {
	// MARK: Creation

	/// Creates the rational `numerator / denominator` **as the result of
	/// arithmetic**: the one place every rational result comes from.
	///
	/// The fraction is reduced by the greatest common divisor and the sign
	/// moves to the numerator; a zero denominator reduces the numerator to
	/// its sign. Then the kind is chosen: a `FatRat` when `fat` is set
	/// (some operand was one); otherwise a `Rat` while the reduced
	/// denominator is below 2^64; otherwise the fraction is given up for
	/// the nearest `Num`.
	///
	/// - Parameters:
	///   - numerator: An `Int` of either form.
	///   - denominator: An `Int` of either form, of any sign.
	///   - fat: Whether the result has to be a `FatRat`.
	/// - Returns: A `Rat`, a `FatRat` or a `Num`. The parameters need not
	///   be rooted; the result is not.
	public mutating func makeRationalResult(numerator: Value, denominator: Value, fat: Bool) -> Value {
		reducedRational(numerator, denominator, fat: fat, degrade: true)
	}

	/// Creates the rational `numerator / denominator` **as written**: by a
	/// constructor or a literal. The fraction is reduced exactly as for an
	/// arithmetic result, but it stays a `Rat` however large the
	/// denominator.
	///
	/// - Parameters:
	///   - numerator: An `Int` of either form.
	///   - denominator: An `Int` of either form, of any sign.
	///   - fat: Whether to create a `FatRat`.
	/// - Returns: A `Rat` or a `FatRat`. The parameters need not be rooted;
	///   the result is not.
	public mutating func makeRational(numerator: Value, denominator: Value, fat: Bool) -> Value {
		reducedRational(numerator, denominator, fat: fat, degrade: false)
	}

	/// The arithmetic result `numerator / denominator` for a fraction whose
	/// parts were computed in 128 bits: products and sums of the parts of
	/// two rationals with small parts never need more. The rule is that of
	/// ``makeRationalResult(numerator:denominator:fat:)``; the reduction
	/// runs on machine integers.
	public mutating func makeRationalResult(wideNumerator: Int128, wideDenominator: Int128, fat: Bool) -> Value {
		var top = wideNumerator.magnitude
		var bottom = wideDenominator.magnitude
		var negative = (wideNumerator < 0) != (wideDenominator < 0)
		if bottom == 0 {
			top = top == 0 ? 0 : 1
			negative = wideNumerator < 0
		} else {
			var x = top
			var y = bottom
			while y != 0 {
				let rest = x % y
				x = y
				y = rest
			}
			top /= x
			bottom /= x
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let numerator = makeInt(magnitude: top, negative: negative)
		heap.protect(numerator)
		let denominator = makeInt(magnitude: bottom, negative: false)
		return finishRational(numerator, denominator, fat: fat, degrade: true)
	}

	mutating func reducedRational(_ numerator: Value, _ denominator: Value, fat: Bool, degrade: Bool) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// Each step below can allocate, and each needs the results of the
		// steps before it.
		heap.protect(numerator)
		heap.protect(denominator)
		var top = Runtime.plainInteger(numerator)
		var bottom = Runtime.plainInteger(denominator)
		if intIsZero(bottom) {
			top = .int(Int64(intSign(top)))
		} else if top.isInt && bottom.isInt {
			// Magnitudes, so that the smallest 64-bit number needs no
			// special case; only its positive counterpart needs an object.
			let topMagnitude = top.intValue.magnitude
			let bottomMagnitude = bottom.intValue.magnitude
			var x = topMagnitude
			var y = bottomMagnitude
			while y != 0 {
				let rest = x % y
				x = y
				y = rest
			}
			let negative = (top.intValue < 0) != (bottom.intValue < 0)
			top = makeInt(magnitude: UInt128(topMagnitude / x), negative: negative)
			heap.protect(top)
			bottom = makeInt(magnitude: UInt128(bottomMagnitude / x), negative: false)
		} else {
			let divisor = intGCD(top, bottom)
			heap.protect(divisor)
			if !(divisor.isInt && divisor.intValue == 1) {
				top = intFloorDivide(top, divisor)
				heap.protect(top)
				bottom = intFloorDivide(bottom, divisor)
				heap.protect(bottom)
			}
			if intSign(bottom) < 0 {
				top = intNegate(top)
				heap.protect(top)
				bottom = intNegate(bottom)
			}
		}
		return finishRational(top, bottom, fat: fat, degrade: degrade)
	}

	// Makes the object of a fraction that is already in lowest terms with
	// a denominator that is not negative, or gives the fraction up for a
	// `Num` when its kind cannot hold it.
	mutating func finishRational(_ numerator: Value, _ denominator: Value, fat: Bool, degrade: Bool) -> Value {
		if degrade && !fat && !intFitsUInt64(denominator) {
			return .num(intRatioToNum(numerator, denominator))
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(numerator)
		heap.protect(denominator)
		let object = heap.allocate(
			type: fat ? TypeID.fatRat : TypeID.rat,
			fieldCount: RationalLayout.fieldCount,
			payloadKind: .rational,
			aux: fat ? RationalLayout.fatFlag : 0
		)
		heap.setField(object, RationalLayout.numerator, numerator)
		heap.setField(object, RationalLayout.denominator, denominator)
		return .object(object)
	}

	// MARK: Reading

	/// Numerator and denominator of a number that is a rational or an
	/// `Int`; an `Int` is itself over 1.
	public func rationalParts(of value: Value) -> (numerator: Value, denominator: Value) {
		if heap.isRational(value) {
			return (heap.numerator(of: value), heap.denominator(of: value))
		}
		return (Runtime.plainInteger(value), .int(1))
	}

	/// The `Num` nearest to a rational, computed on its integers: `Inf`,
	/// `-Inf` or `NaN` for a zero denominator.
	public mutating func rationalToNum(_ value: Value) -> Double {
		let numerator = heap.numerator(of: value)
		let denominator = heap.denominator(of: value)
		return intRatioToNum(numerator, denominator)
	}

	/// A number as a `Num`: a `Num` as it is, an `Int` of either form or a
	/// rational converted.
	///
	/// - Parameter value: A value that numeric coercion returned.
	public mutating func double(ofNumber value: Value) -> Double {
		if value.isNum {
			return value.numValue
		}
		if heap.isRational(value) {
			return rationalToNum(value)
		}
		return intToNum(value)
	}
}

/// What the operators with instructions do when an operand is rational.
///
/// The operands arrive after numeric coercion: at least one is a rational,
/// the other a rational or an `Int`. They may be fresh objects nobody
/// roots, so every function protects them first.
enum RationalArithmetic {
	// True when all four parts of two fractions are small Ints, so that
	// their cross products fit in 128 bits.
	@inline(__always)
	static func allSmall(_ a: (numerator: Value, denominator: Value), _ b: (numerator: Value, denominator: Value)) -> Bool {
		a.numerator.isInt && a.denominator.isInt && b.numerator.isInt && b.denominator.isInt
	}

	/// `+`, `-`, `*` and `%`.
	static func arithmetic(
		_ operation: CoreOperators.Arithmetic,
		_ runtime: inout Runtime,
		_ lhs: Value,
		_ rhs: Value
	) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(lhs)
		runtime.heap.protect(rhs)
		let a = runtime.rationalParts(of: lhs)
		let b = runtime.rationalParts(of: rhs)
		let fat = (runtime.heap.isRational(lhs) && runtime.heap.isFatRational(lhs))
			|| (runtime.heap.isRational(rhs) && runtime.heap.isFatRational(rhs))

		if allSmall(a, b) {
			let an = Int128(a.numerator.intValue)
			let ad = Int128(a.denominator.intValue)
			let bn = Int128(b.numerator.intValue)
			let bd = Int128(b.denominator.intValue)
			// A numerator is at most 2^63 in magnitude and a denominator
			// below 2^63, so a cross product stays below 2^126 and the sum
			// of two below 2^127.
			switch operation {
			case .add:
				return runtime.makeRationalResult(wideNumerator: an * bd + bn * ad, wideDenominator: ad * bd, fat: fat)
			case .sub:
				return runtime.makeRationalResult(wideNumerator: an * bd - bn * ad, wideDenominator: ad * bd, fat: fat)
			case .mul:
				return runtime.makeRationalResult(wideNumerator: an * bn, wideDenominator: ad * bd, fat: fat)
			case .mod:
				let divisor = bn * ad
				if divisor == 0 {
					throw runtime.fail(.divisionByZero, "Attempt to divide by zero when calling .floor on Rational")
				}
				var remainder = (an * bd) % divisor
				if remainder != 0 && (remainder < 0) != (divisor < 0) {
					remainder += divisor
				}
				return runtime.makeRationalResult(wideNumerator: remainder, wideDenominator: ad * bd, fat: fat)
			}
		}

		switch operation {
		case .add, .sub:
			let left = try runtime.intMultiply(a.numerator, b.denominator)
			runtime.heap.protect(left)
			let right = try runtime.intMultiply(b.numerator, a.denominator)
			runtime.heap.protect(right)
			let numerator = operation == .add ? runtime.intAdd(left, right) : runtime.intSubtract(left, right)
			runtime.heap.protect(numerator)
			let denominator = try runtime.intMultiply(a.denominator, b.denominator)
			return runtime.makeRationalResult(numerator: numerator, denominator: denominator, fat: fat)
		case .mul:
			let numerator = try runtime.intMultiply(a.numerator, b.numerator)
			runtime.heap.protect(numerator)
			let denominator = try runtime.intMultiply(a.denominator, b.denominator)
			return runtime.makeRationalResult(numerator: numerator, denominator: denominator, fat: fat)
		case .mod:
			// a - ⌊a / b⌋ · b over the common denominator: the floored
			// remainder of the cross products.
			let divisor = try runtime.intMultiply(b.numerator, a.denominator)
			if runtime.intIsZero(divisor) {
				throw runtime.fail(.divisionByZero, "Attempt to divide by zero when calling .floor on Rational")
			}
			runtime.heap.protect(divisor)
			let dividend = try runtime.intMultiply(a.numerator, b.denominator)
			runtime.heap.protect(dividend)
			let numerator = runtime.intFloorRemainder(dividend, divisor)
			runtime.heap.protect(numerator)
			let denominator = try runtime.intMultiply(a.denominator, b.denominator)
			return runtime.makeRationalResult(numerator: numerator, denominator: denominator, fat: fat)
		}
	}

	/// Unary minus: the same fraction with the numerator negated, of the
	/// same kind.
	static func negate(_ runtime: inout Runtime, _ operand: Value) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(operand)
		let fat = runtime.heap.isFatRational(operand)
		let oldNumerator = runtime.heap.numerator(of: operand)
		let numerator = runtime.intNegate(oldNumerator)
		// The operand is rooted above, and so its denominator still is.
		let denominator = runtime.heap.denominator(of: operand)
		return runtime.finishRational(numerator, denominator, fat: fat, degrade: false)
	}

	/// The numeric comparisons.
	///
	/// Fractions in lowest terms are equal exactly when their parts are,
	/// except that 0/0 equals nothing, itself included. The order compares
	/// the cross products, or just the numerators under a common
	/// denominator.
	static func compare(
		_ relation: CoreOperators.Relation,
		_ runtime: inout Runtime,
		_ lhs: Value,
		_ rhs: Value
	) throws(Raise) -> Bool {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(lhs)
		runtime.heap.protect(rhs)
		let a = runtime.rationalParts(of: lhs)
		let b = runtime.rationalParts(of: rhs)
		let sameDenominator = runtime.intCompare(a.denominator, b.denominator) == 0
		if relation == .equal {
			if !sameDenominator || runtime.intCompare(a.numerator, b.numerator) != 0 {
				return false
			}
			return !(runtime.intIsZero(a.numerator) && runtime.intIsZero(a.denominator))
		}
		let order: Int
		if sameDenominator {
			order = runtime.intCompare(a.numerator, b.numerator)
		} else if allSmall(a, b) {
			let left = Int128(a.numerator.intValue) * Int128(b.denominator.intValue)
			let right = Int128(b.numerator.intValue) * Int128(a.denominator.intValue)
			order = left < right ? -1 : (left == right ? 0 : 1)
		} else {
			let left = try runtime.intMultiply(a.numerator, b.denominator)
			runtime.heap.protect(left)
			let right = try runtime.intMultiply(b.numerator, a.denominator)
			order = runtime.intCompare(left, right)
		}
		switch relation {
		case .equal: return order == 0
		case .less: return order < 0
		case .lessOrEqual: return order <= 0
		case .greater: return order > 0
		case .greaterOrEqual: return order >= 0
		}
	}
}
