// The text forms of `Rat` and `FatRat`: `.Str` (which `.gist` and `say`
// share) and `.raku`.

import RakuKitCore

enum RationalText {
	// MARK: Str

	/// The `.Str` of a defined rational.
	///
	/// The whole part is exact; the fraction is rounded half up to a number
	/// of decimals that depends on the denominator, and its trailing zeros
	/// are dropped. A `Rat` gets 6 decimals while its denominator is below
	/// 100 000 and one more than the denominator has digits otherwise; a
	/// `FatRat` with a larger denominator gets the digits of the
	/// denominator and of the whole part plus 5.
	///
	/// The fraction is computed with the arithmetic of the type itself. For
	/// a `Rat` with a denominator of 2^64 or more that arithmetic gives the
	/// fraction up for a `Num`, so its digits are those of the `Num`, not
	/// the exact ones; and a fraction whose `Num` is 1 shows as the next
	/// whole number.
	///
	/// - Throws: ``Raise`` for a zero denominator.
	static func string(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> String {
		let numerator = runtime.heap.numerator(of: value)
		let denominator = runtime.heap.denominator(of: value)
		if runtime.intIsZero(denominator) {
			// The numerator is -1, 0 or 1 here.
			let sign = runtime.intSign(numerator)
			throw Support.divisionByZero(&runtime, dividend: sign == 0 ? nil : String(sign), numerator: .int(Int64(sign)), "when coercing Rational to Str")
		}
		let negative = runtime.intSign(numerator) < 0
		// The rules of a `Rat` hold for that type itself; a type derived
		// from it is formatted like a `FatRat`.
		let ratRules = runtime.heap.typeID(of: value) == .rat
		if numerator.isInt && denominator.isInt,
			let text = smallString(&runtime, numerator.intValue, denominator.intValue, negative: negative, ratRules: ratRules)
		{
			return text
		}
		let degrades = !runtime.heap.isFatRational(value) && !runtime.intFitsUInt64(denominator)
		let top = BigNumbers.magnitude(BigNumbers.integer(runtime, numerator))
		let bottom = BigNumbers.integer(runtime, denominator)
		return bigString(top, bottom, negative: negative, ratRules: ratRules, degrades: degrades)
	}

	// Numerator and denominator are small Ints; the denominator is
	// positive and below 2^63, so the fraction stays exact. `nil` when the
	// rounding does not fit in 128 bits.
	static func smallString(_ runtime: inout Runtime, _ numerator: Int64, _ denominator: Int64, negative: Bool, ratRules: Bool) -> String? {
		let magnitude = numerator.magnitude
		let bottom = UInt64(denominator)
		let whole = magnitude / bottom
		let fraction = magnitude % bottom
		if fraction == 0 {
			return units(String(whole), negative: negative)
		}
		if ratRules {
			let approximate = runtime.intRatioToNum(.int(Int64(fraction)), .int(denominator))
			if approximate == 1 {
				return units(String(whole + 1), negative: negative)
			}
		}
		let digits = decimals(denominatorDigits: String(bottom).count, below100000: bottom < 100_000, wholeDigits: String(whole).count, ratRules: ratRules)
		// round(f · 10^k) = ⌊(2 · f_n · 10^k + d) / 2d⌋ for f = f_n / d.
		guard digits <= 38 else {
			return nil
		}
		var scale: UInt128 = 1
		for _ in 0..<digits {
			scale *= 10
		}
		let doubled = UInt128(fraction) * 2
		let product = doubled.multipliedReportingOverflow(by: scale)
		guard !product.overflow else {
			return nil
		}
		let sum = product.partialValue.addingReportingOverflow(UInt128(bottom))
		guard !sum.overflow else {
			return nil
		}
		let rounded = sum.partialValue / (UInt128(bottom) * 2)
		return compose(units(String(whole), negative: negative), String(rounded), digits)
	}

	// The general case on integers of any size. `top` is the magnitude of
	// the numerator.
	static func bigString(_ top: BigInteger, _ bottom: BigInteger, negative: Bool, ratRules: Bool, degrades: Bool) -> String {
		let division = top.floorDivided(by: bottom)
		let whole = division.quotient
		let fraction = division.remainder
		if fraction.limbs.isEmpty {
			return units(whole.description, negative: negative)
		}
		let next = whole + BigInteger(1)
		let digits = decimals(
			denominatorDigits: bottom.description.count,
			below100000: bottom < BigInteger(100_000),
			wholeDigits: whole.description.count,
			ratRules: ratRules
		)
		if degrades {
			let approximate = BigInteger.ratio(fraction, bottom)
			if approximate == 0 {
				// The fraction became a Num zero, which counts as no fraction.
				return units(whole.description, negative: negative)
			}
			if ratRules && approximate == 1 {
				return units(next.description, negative: negative)
			}
			let scale = BigInteger(10).power(UInt64(digits), limit: Int.max)?.doubleValue ?? Double.infinity
			let scaled = (approximate * scale + 0.5).rounded(.down)
			guard let rounded = BigInteger(truncating: scaled) else {
				// Only a denominator of more than 300 digits gets here, with
				// a fraction that is not tiny.
				return units(whole.description, negative: negative)
			}
			return compose(units(whole.description, negative: negative), rounded.description, digits)
		}
		if ratRules && BigInteger.ratio(fraction, bottom) == 1 {
			return units(next.description, negative: negative)
		}
		guard let scale = BigInteger(10).power(UInt64(digits), limit: Int.max) else {
			return units(whole.description, negative: negative)
		}
		let two = BigInteger(2)
		let rounded = (two * fraction * scale + bottom).floorDivided(by: two * bottom).quotient
		return compose(units(whole.description, negative: negative), rounded.description, digits)
	}

	// The number of decimals the fraction is rounded to.
	static func decimals(denominatorDigits: Int, below100000: Bool, wholeDigits: Int, ratRules: Bool) -> Int {
		if below100000 {
			return 6
		}
		return ratRules ? denominatorDigits + 1 : denominatorDigits + wholeDigits + 5
	}

	// The whole part with the sign of the number: a negative number keeps
	// its minus even when the whole part is 0.
	static func units(_ whole: String, negative: Bool) -> String {
		negative ? "-" + whole : whole
	}

	// The rounded fraction as decimals: padded with zeros in front to the
	// number of decimals, trailing zeros dropped, nothing at all when only
	// zeros are left. A rounding that reached the next whole number is not
	// carried into the whole part.
	static func compose(_ units: String, _ rounded: String, _ digits: Int) -> String {
		var decimals = Array(rounded)
		if decimals.count < digits {
			decimals = Array(repeating: "0", count: digits - decimals.count) + decimals
		}
		while let last = decimals.last, last == "0" {
			decimals.removeLast()
		}
		if decimals.isEmpty {
			return units
		}
		return units + "." + String(decimals)
	}

	// MARK: raku

	/// The `.raku` of a defined rational.
	///
	/// A `FatRat` shows as its constructor call. A `Rat` with denominator 1
	/// shows as `N.0`; one whose denominator has no prime factors but 2 and
	/// 5 shows as its decimal expansion when that expansion reads back as
	/// the same number; any other as `<N/D>`. The expansion is computed with
	/// the arithmetic of the type, so for a denominator of 2^64 or more it
	/// comes from the fraction as a `Num` and reads back as the same number
	/// only when that `Num` was exact.
	static func raku(_ runtime: inout Runtime, _ value: Value) -> String {
		let numerator = runtime.heap.numerator(of: value)
		let denominator = runtime.heap.denominator(of: value)
		let numeratorText = runtime.intDecimalString(numerator)
		let denominatorText = runtime.intDecimalString(denominator)
		if runtime.heap.isFatRational(value) {
			return "\(runtime.typeName(of: value)).new(\(numeratorText), \(denominatorText))"
		}
		let angled = "<\(numeratorText)/\(denominatorText)>"
		if runtime.intIsZero(denominator) {
			return angled
		}
		if denominator.isInt && denominator.intValue == 1 {
			return numeratorText + ".0"
		}
		let degrades = !runtime.intFitsUInt64(denominator)
		let numberTop = BigNumbers.integer(runtime, numerator)
		let top = BigNumbers.magnitude(numberTop)
		let bottom = BigNumbers.integer(runtime, denominator)
		guard let expansion = decimalExpansion(top, bottom, degrades: degrades) else {
			return angled
		}
		return numberTop.isNegative ? "-" + expansion : expansion
	}

	// The decimal expansion of top / bottom (top not negative) when bottom
	// has no prime factors but 2 and 5 and the expansion reads back as the
	// same fraction; `nil` otherwise.
	static func decimalExpansion(_ top: BigInteger, _ bottom: BigInteger, degrades: Bool) -> String? {
		var rest = bottom
		var twos = 0
		var fives = 0
		let two = BigInteger(2)
		let five = BigInteger(5)
		while true {
			let division = rest.floorDivided(by: five)
			guard division.remainder.limbs.isEmpty else {
				break
			}
			rest = division.quotient
			fives += 1
		}
		while true {
			let division = rest.floorDivided(by: two)
			guard division.remainder.limbs.isEmpty else {
				break
			}
			rest = division.quotient
			twos += 1
		}
		guard rest == BigInteger(1) else {
			return nil
		}
		let division = top.floorDivided(by: bottom)
		let whole = division.quotient
		let fraction = division.remainder
		if fraction.limbs.isEmpty {
			// Not reached for a reduced fraction with a denominator above 1.
			return nil
		}
		// A fraction whose `Num` is 1 is taken for the next whole number,
		// which does not read back as the fraction.
		let approximate = BigInteger.ratio(fraction, bottom)
		if approximate == 1 {
			return nil
		}
		if !degrades {
			// Exact: the fraction times 10^k is an integer of at most k
			// digits, k being the larger of the two exponents.
			let count = max(twos, fives)
			guard let scale = BigInteger(10).power(UInt64(count), limit: Int.max) else {
				return nil
			}
			let digits = (fraction * scale).floorDivided(by: bottom).quotient
			var text = Array(digits.description)
			if text.count < count {
				text = Array(repeating: "0", count: count - text.count) + text
			}
			while let last = text.last, last == "0" {
				text.removeLast()
			}
			return whole.description + "." + String(text)
		}
		// The fraction as a `Num`, one decimal at a time: multiplied by 10,
		// the integer part taken off. Every step moves the lowest set bit
		// of the number up, so the loop ends; the bound is a safeguard.
		if approximate == 0 {
			return nil
		}
		var current = approximate
		var digits: [UInt8] = []
		while current != 0 {
			if digits.count > 1200 {
				return nil
			}
			current *= 10
			let digit = current.rounded(.down)
			guard digit >= 0 && digit < 10 else {
				return nil
			}
			digits.append(UInt8(digit))
			current -= digit
		}
		// Read back: whole + D / 10^k equals top / bottom exactly when
		// top · 10^k = (whole · 10^k + D) · bottom.
		guard let scale = BigInteger(10).power(UInt64(digits.count), limit: Int.max) else {
			return nil
		}
		let decimal = BigInteger(digits: digits, radix: 10)
		guard top * scale == (whole * scale + decimal) * bottom else {
			return nil
		}
		let text = String(digits.map { Character(Unicode.Scalar($0 + 48)) })
		return whole.description + "." + text
	}
}
