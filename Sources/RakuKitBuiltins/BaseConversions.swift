// Numbers as text in a radix from 2 to 36 and back: `.base`,
// `.base-repeating` and `parse-base`.

import Darwin
import RakuKitCore

extension ExceptionName {
	static let radixOutOfRange = ExceptionName("X::Syntax::Number::RadixOutOfRange")
}

enum BaseConversions {
	static func install(into runtime: inout Runtime) {
		runtime.defineExceptionType(.radixOutOfRange)
		runtime.addMethod("base", to: .int, intBase)
		for type in [TypeID.rat, .fatRat] {
			runtime.addMethod("base", to: type, rationalBase)
			runtime.addMethod("base-repeating", to: type, baseRepeating)
		}
		runtime.addMethod("base", to: .num, numBase)
		runtime.addMethod("parse-base", to: .str, parseBase)
		runtime.registerRoutine("parse-base", parseBase)
	}

	// More digits than this after the point are refused rather than
	// computed.
	static let maximumDigits = 1 << 24
	// The longest period `base-repeating` follows.
	static let maximumPeriod = 1 << 20

	static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ")

	// MARK: Arguments

	static func outOfRange(_ runtime: inout Runtime, _ what: String, got: String, range: String) -> Raise {
		let fields = [FaultField("what", .string(what)), FaultField("got", .number(got)), FaultField("range", .string(range))]
		return runtime.asFailure(runtime.raise(.outOfRange, "\(what) out of range. Is: \(got), should be in \(range)", fields: fields))
	}

	static func noMatch(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String) -> Raise {
		Support.noMatch(&runtime, name, arguments, signatures: ["(Real:D: Int:D $base, $digits?, *%_)"])
	}

	// The invocant as a number of the core; an allomorph gives its number.
	static func invocant(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String, _ expected: String) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, value) {
			throw Support.typeObjectInvocant(&runtime, name, expected, value)
		}
		return try runtime.numify(value)
	}

	// The radix, which is checked before anything else is. `Int.base`
	// takes text for it too.
	static func radix(_ runtime: inout Runtime, _ arguments: Arguments, textAllowed: Bool) throws(Raise) -> Int {
		var value = runtime.heap.decont(arguments[1])
		if textAllowed && runtime.heap.isDefined(value) && !runtime.heap.isInteger(value) && !value.isBool {
			value = try NumericOperators.integer(&runtime, value)
		}
		if value.isBool {
			value = .int(value.boolValue ? 1 : 0)
		}
		guard runtime.heap.isInteger(value) else {
			throw noMatch(&runtime, arguments, "base")
		}
		let plain = runtime.heap.plainInt(value)
		guard plain.isInt, plain.intValue >= 2, plain.intValue <= 36 else {
			let shown = runtime.intDecimalString(plain)
			throw outOfRange(&runtime, "base argument to base", got: shown, range: "2..36")
		}
		return Int(plain.intValue)
	}

	// The number of digits asked for: `nil` when none is given or `*` is.
	static func digitCount(_ runtime: inout Runtime, _ arguments: Arguments, integerOnly: Bool, range: String) throws(Raise) -> Int? {
		guard arguments.count > 2 else {
			return nil
		}
		var value = runtime.heap.decont(arguments[2])
		if runtime.heap.typeID(of: value) == .whatever {
			return nil
		}
		if value.isBool {
			value = .int(value.boolValue ? 1 : 0)
		}
		if !runtime.heap.isInteger(value) {
			if integerOnly {
				throw noMatch(&runtime, arguments, "base")
			}
			value = try NumericOperators.integer(&runtime, value)
		}
		let plain = runtime.heap.plainInt(value)
		if plain.isInt && plain.intValue >= 0 && plain.intValue <= Int64(maximumDigits) {
			return Int(plain.intValue)
		}
		let shown = runtime.intDecimalString(plain)
		throw outOfRange(&runtime, "digits argument to base", got: shown, range: range)
	}

	// MARK: Int

	// `Int.base(RADIX, DIGITS)`: the digits of the number in the radix,
	// letters in upper case, a minus sign in front of a negative number,
	// and after a point as many zeros as digits are asked for.
	static func intBase(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 || arguments.count > 3 {
			throw noMatch(&runtime, arguments, "base")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = runtime.heap.keep(try invocant(&runtime, arguments, "base", "Int"))
		let base = try radix(&runtime, arguments, textAllowed: true)
		let digits = try digitCount(&runtime, arguments, integerOnly: true, range: "2..36") ?? 0
		var text = integerText(&runtime, number, base: base)
		if digits > 0 {
			text += "." + String(repeating: "0", count: digits)
		}
		return runtime.heap.makeStr(text)
	}

	static func integerText(_ runtime: inout Runtime, _ number: Value, base: Int) -> String {
		let negative = runtime.intSign(number) < 0
		let digits = runtime.intDigits(number, radix: base)
		return negative ? "-" + digits : digits
	}

	// MARK: Rat and FatRat

	static func rationalBase(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 || arguments.count > 3 {
			throw noMatch(&runtime, arguments, "base")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = runtime.heap.keep(try invocant(&runtime, arguments, "base", "Rational"))
		let base = try radix(&runtime, arguments, textAllowed: false)
		let asked = try digitCount(&runtime, arguments, integerOnly: false, range: "2..36")
		let whatever = arguments.count > 2 && runtime.heap.typeID(of: runtime.heap.decont(arguments[2])) == .whatever
		let parts = runtime.rationalParts(of: number)
		if runtime.intIsZero(parts.denominator) {
			throw Support.divisionByZero(&runtime, dividend: nil, numerator: nil, "when calling .floor on Rational")
		}
		let negative = runtime.intSign(parts.numerator) < 0
		let numerator = BigNumbers.integer(runtime, parts.numerator)
		let denominator = BigNumbers.integer(runtime, parts.denominator)
		let factor = BigInteger(Int64(base))

		if asked == 0 {
			// The number rounded to an integer, half up.
			let two = BigInteger(2)
			let rounded = (two * numerator + denominator).floorDivided(by: two * denominator).quotient
			return runtime.heap.makeStr(signedText(rounded, base))
		}

		let division = BigNumbers.magnitude(numerator).floorDivided(by: denominator)
		var whole = division.quotient
		var fraction = division.remainder
		if !fraction.limbs.isEmpty && BigInteger.ratio(fraction, denominator) == 1 {
			whole = whole + BigInteger(1)
			fraction = BigInteger(0)
		}
		let sign = negative ? "-" : ""

		if fraction.limbs.isEmpty {
			var text = sign + magnitudeText(whole, base)
			let keeps = try !runtime.namedFlag("no-trailing-zeroes", of: arguments)
			if let asked, keeps {
				text += "." + String(repeating: "0", count: asked)
			}
			return runtime.heap.makeStr(text)
		}

		// `*`: every digit. A fraction without a last one, or with more
		// digits than are computed, is refused before any is computed.
		if whatever {
			guard expansionLength(denominator, base) != nil else {
				throw endlessDigits(&runtime, base)
			}
			var digits: [Character] = []
			while !fraction.limbs.isEmpty {
				let step = (fraction * factor).floorDivided(by: denominator)
				digits.append(alphabet[Int(step.quotient.int64Value ?? 0)])
				fraction = step.remainder
			}
			return runtime.heap.makeStr(sign + magnitudeText(whole, base) + "." + String(digits))
		}

		let count: Int
		if let asked {
			count = asked
		} else {
			count = defaultDigits(&runtime, parts.denominator, denominator, base)
		}
		guard let scale = factor.power(UInt64(count), limit: Int.max) else {
			throw outOfRange(&runtime, "digits argument to base", got: String(count), range: "2..36")
		}
		let two = BigInteger(2)
		let rounded = (two * fraction * scale + denominator).floorDivided(by: two * denominator).quotient
		var digits = Array(magnitudeText(rounded, base))
		var carried = false
		if digits.count > count {
			whole = whole + BigInteger(1)
			digits.removeFirst()
			carried = true
		} else if digits.count < count {
			digits = Array(repeating: "0", count: count - digits.count) + digits
		}
		var keeps = false
		if asked != nil {
			keeps = try !runtime.namedFlag("no-trailing-zeroes", of: arguments)
		}
		if !keeps {
			while digits.last == "0" {
				digits.removeLast()
			}
		}
		var text = sign + magnitudeText(whole, base)
		if !digits.isEmpty {
			text += "." + String(digits)
		} else if carried {
			text += "."
		}
		return runtime.heap.makeStr(text)
	}

	// The digits of the magnitude of an integer.
	static func magnitudeText(_ number: BigInteger, _ base: Int) -> String {
		if base == 10 {
			return BigNumbers.magnitude(number).description
		}
		var rest = BigNumbers.magnitude(number)
		let radix = BigInteger(Int64(base))
		var digits: [Character] = []
		repeat {
			let step = rest.floorDivided(by: radix)
			digits.append(alphabet[Int(step.remainder.int64Value ?? 0)])
			rest = step.quotient
		} while !rest.limbs.isEmpty
		return String(digits.reversed())
	}

	static func signedText(_ number: BigInteger, _ base: Int) -> String {
		let text = magnitudeText(number, base)
		return number.isNegative ? "-" + text : text
	}

	// The number of digits after the point of a reduced fraction with this
	// denominator; `nil` when there is no last one, or more of them than
	// are computed. Each digit takes out of the denominator what it has in
	// common with the radix, and nothing else ever leaves it.
	static func expansionLength(_ denominator: BigInteger, _ base: Int) -> Int? {
		var rest = denominator
		var length = 0
		while rest != BigInteger(1) {
			let remainder = rest.floorDivided(by: BigInteger(Int64(base))).remainder
			var common = Int64(base)
			var other = remainder.int64Value ?? 0
			while other != 0 {
				(common, other) = (other, common % other)
			}
			if common == 1 || length == maximumDigits {
				return nil
			}
			rest = rest.floorDivided(by: BigInteger(common)).quotient
			length += 1
		}
		return length
	}

	// The failure of `*` for a fraction whose digits cannot all be given:
	// that of too many digits asked for.
	static func endlessDigits(_ runtime: inout Runtime, _ base: Int) -> Raise {
		let range = "0..\(maximumDigits)"
		let fields = [FaultField("what", .string("digits argument to base")), FaultField("got", .string("*")), FaultField("range", .string(range))]
		let message = "digits argument to base out of range: the fraction has more than \(maximumDigits) digits in base \(base), or no last one; ask for a number of digits"
		return runtime.asFailure(runtime.raise(.outOfRange, message, fields: fields))
	}

	// Six digits for a denominator below the sixth power of the radix,
	// else one more than the logarithm of the denominator, rounded up.
	static func defaultDigits(_ runtime: inout Runtime, _ value: Value, _ denominator: BigInteger, _ base: Int) -> Int {
		var sixth: Int64 = 1
		for _ in 0..<6 {
			sixth *= Int64(base)
		}
		if denominator < BigInteger(sixth) {
			return 6
		}
		let logarithm = Logarithms.natural(&runtime, value) / Darwin.log(Double(base))
		return Int(logarithm.rounded(.up)) + 1
	}

	// `.base-repeating(RADIX)`: the digits up to the period and the period
	// itself, as two strings.
	static func baseRepeating(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count > 2 {
			throw noMatch(&runtime, arguments, "base-repeating")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = runtime.heap.keep(try invocant(&runtime, arguments, "base-repeating", "Rational"))
		let base = arguments.count > 1 ? try radix(&runtime, arguments, textAllowed: true) : 10
		let parts = runtime.rationalParts(of: number)
		if runtime.intIsZero(parts.denominator) {
			throw Support.divisionByZero(&runtime, dividend: nil, numerator: nil, "when calling .floor on Rational")
		}
		let negative = runtime.intSign(parts.numerator) < 0
		let numerator = BigNumbers.magnitude(BigNumbers.integer(runtime, parts.numerator))
		let denominator = BigNumbers.integer(runtime, parts.denominator)
		let factor = BigInteger(Int64(base))

		let division = numerator.floorDivided(by: denominator)
		var rest = division.remainder
		var digits: [Character] = []
		// The position of the digit each remainder gives.
		var seen: [BigInteger: Int] = [:]
		var periodStart: Int?
		while !rest.limbs.isEmpty {
			if let start = seen[rest] {
				periodStart = start
				break
			}
			if digits.count >= maximumPeriod {
				throw runtime.raise(.notYetImplemented, "base-repeating with a period this long not yet implemented. Sorry.")
			}
			seen[rest] = digits.count
			let step = (rest * factor).floorDivided(by: denominator)
			digits.append(alphabet[Int(step.quotient.int64Value ?? 0)])
			rest = step.remainder
		}
		var prefix = (negative ? "-" : "") + magnitudeText(division.quotient, base)
		let start = periodStart ?? digits.count
		if denominator != BigInteger(1) {
			prefix += "." + String(digits[..<start])
		} else {
			// A whole number is given as its own text, in decimal.
			prefix = (negative ? "-" : "") + division.quotient.description
		}
		let period = String(digits[start...])
		let first = runtime.heap.keep(runtime.heap.makeStr(prefix))
		let second = runtime.heap.keep(runtime.heap.makeStr(period))
		return runtime.makeList([first, second])
	}

	// MARK: Num

	// `Num.base(RADIX, DIGITS)`: without digits as many as the radix needs
	// for eight decimal ones, fewer when the number ends before.
	static func numBase(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 || arguments.count > 3 {
			throw noMatch(&runtime, arguments, "base")
		}
		let number = try invocant(&runtime, arguments, "base", "Num")
		let x = Ordering.double(&runtime, number)
		let base = try radix(&runtime, arguments, textAllowed: false)
		let asked = try digitCount(&runtime, arguments, integerOnly: false, range: "0..1073741824")
		if !x.isFinite {
			let shown = NumText.format(x)
			let fields = [FaultField("target", .type("Int")), FaultField("source", .number(shown))]
			throw runtime.raise(.numericCannotConvert, "Cannot convert \(shown) to Int", fields: fields)
		}
		let precision = asked ?? Int(Darwin.log(1e8) / Darwin.log(Double(base)))
		var whole = x.magnitude.rounded(.down)
		var fraction = x.magnitude - whole
		var digits: [Int] = []
		while digits.count < precision {
			if asked == nil && fraction == 0 {
				break
			}
			fraction *= Double(base)
			let digit = fraction.rounded(.down)
			digits.append(Int(digit))
			fraction -= digit
		}
		if 2 * fraction >= 1 {
			var index = digits.count - 1
			while index >= 0 {
				digits[index] += 1
				if digits[index] < base {
					break
				}
				digits[index] = 0
				index -= 1
			}
			// A carry out of the first digit, or no digit at all.
			if index < 0 {
				whole += 1
			}
		}
		var text = x < 0 ? "-" : ""
		if let integer = BigInteger(truncating: whole) {
			text += magnitudeText(integer, base)
		}
		if !digits.isEmpty {
			text += "." + String(digits.map { alphabet[$0] })
		}
		return runtime.heap.makeStr(text)
	}

	// MARK: parse-base

	// The value of a digit: a decimal digit of any script, or a Latin
	// letter, narrow or wide.
	static func digitValue(_ scalar: Unicode.Scalar) -> Int? {
		switch scalar.value {
		case 0x30...0x39:
			return Int(scalar.value - 0x30)
		case 0x41...0x5A:
			return Int(scalar.value - 0x41) + 10
		case 0x61...0x7A:
			return Int(scalar.value - 0x61) + 10
		case 0xFF21...0xFF3A:
			return Int(scalar.value - 0xFF21) + 10
		case 0xFF41...0xFF5A:
			return Int(scalar.value - 0xFF41) + 10
		default:
			guard scalar.properties.generalCategory == .decimalNumber, let value = scalar.properties.numericValue else {
				return nil
			}
			return Int(value)
		}
	}

	// Digits from a position on, single underscores between them.
	static func digits(_ scalars: [Unicode.Scalar], _ position: inout Int, radix: Int) -> [UInt8] {
		var result: [UInt8] = []
		while position < scalars.count {
			var next = position
			if !result.isEmpty && scalars[next] == "_" {
				next += 1
			}
			guard next < scalars.count, let value = digitValue(scalars[next]), value < radix else {
				break
			}
			result.append(UInt8(value))
			position = next + 1
		}
		return result
	}

	// `.parse-base(RADIX)` and `parse-base(TEXT, RADIX)`: an `Int`, or with
	// a radix point a `Rat`; a failure for text that is no number.
	static func parseBase(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "parse-base", &runtime)
		let source = runtime.heap.decont(arguments[0])
		let radixValue = runtime.heap.decont(arguments[1])
		guard runtime.heap.isStr(source), runtime.heap.isInteger(radixValue) else {
			throw Support.noMatch(&runtime, "parse-base", arguments, signatures: ["(Str:D: Int:D $radix, *%_)"])
		}
		let plain = runtime.heap.plainInt(radixValue)
		guard plain.isInt, plain.intValue >= 2, plain.intValue <= 36 else {
			let shown = runtime.intDecimalString(plain)
			let message = "Radix \(shown) out of range (allowed: 2..36)"
			throw runtime.asFailure(runtime.raise(.radixOutOfRange, message, fields: [FaultField("radix", .number(shown))]))
		}
		let radix = Int(plain.intValue)
		let text = runtime.heap.string(of: source)
		let scalars = Array(text.unicodeScalars)
		let reason = "malformed base-\(radix) number"
		var position = 0
		var negative = false
		if position < scalars.count && (scalars[position] == "+" || scalars[position] == "-" || scalars[position] == "\u{2212}") {
			negative = scalars[position] != "+"
			position += 1
		}
		let whole = digits(scalars, &position, radix: radix)
		var fraction: [UInt8] = []
		var hasPoint = false
		if position < scalars.count && scalars[position] == "." {
			var after = position + 1
			fraction = digits(scalars, &after, radix: radix)
			if !fraction.isEmpty {
				hasPoint = true
				position = after
			} else if !whole.isEmpty {
				throw Numification.strNumericFailure(&runtime, text: text, position: position + 1, reason: reason)
			}
		}
		if whole.isEmpty && !hasPoint {
			throw Numification.strNumericFailure(&runtime, text: text, position: 0, reason: reason)
		}
		if position != scalars.count {
			throw Numification.strNumericFailure(&runtime, text: text, position: position, reason: reason)
		}
		var numerator = BigInteger(digits: whole + fraction, radix: radix)
		if negative {
			numerator = -numerator
		}
		if !hasPoint {
			return BigNumbers.value(&runtime, numerator)
		}
		let denominator = BigInteger(digits: [1] + [UInt8](repeating: 0, count: fraction.count), radix: radix)
		return BigNumbers.rational(&runtime, numerator, denominator, fat: false, degrade: true)
	}
}
