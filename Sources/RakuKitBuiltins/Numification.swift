// `.Numeric` of the core types, and the reading of a number from a string.

import RakuKitCore

enum Numification {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("Numeric", to: .mu, muNumeric)
		runtime.addMethod("Numeric", to: .int, intNumeric)
		runtime.addMethod("Numeric", to: .num, numNumeric)
		runtime.addMethod("Numeric", to: .bool, boolNumeric)
		runtime.addMethod("Numeric", to: .str, strNumeric)
		runtime.addMethod("Numeric", to: .nilType, nilNumeric)
		runtime.addMethod("Numeric", to: .match, matchNumeric)
	}

	// MARK: Methods

	// `Mu.Numeric`: a type object counts as 0 with a warning; a defined
	// object without its own `Numeric` has no numeric value.
	static func muNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if !runtime.heap.isDefined(invocant) {
			try Support.warnUndefinedNumeric(&runtime, invocant)
			// A class of the program that does `Numeric` says itself what
			// its type object stands for: the object it makes.
			let type = runtime.heap.typeID(of: invocant)
			if runtime.types.isClass(type), let numeric = runtime.findType(named: "Numeric"),
				runtime.typeConforms(type, to: numeric)
			{
				return try runtime.callMethod(runtime.symbols.intern("new"), on: invocant)
			}
			return .int(0)
		}
		let name = runtime.typeName(of: invocant)
		throw runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller Numeric(\(name):D: ); none of these signatures matches:\n    (Mu:U \\v:: *%_)"
		)
	}

	static func intNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if invocant.isInt {
			return invocant
		}
		if invocant.isNativeInt {
			return .int(invocant.intValue)
		}
		if runtime.heap.isBigInt(invocant) {
			return invocant
		}
		try Support.warnUndefinedNumeric(&runtime, invocant)
		return .int(0)
	}

	static func numNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if invocant.isNum {
			return invocant
		}
		if invocant.isNativeNum {
			return .num(invocant.numValue)
		}
		if runtime.isNumBox(invocant) {
			// An instance of a class derived from `Num` is its own number.
			return invocant
		}
		// An undefined Num is 0 as a Num, not as an Int.
		try Support.warnUndefinedNumeric(&runtime, invocant)
		return .num(0)
	}

	// `Bool.Numeric` accepts only a defined Bool: the type object does not
	// fall back to zero, unlike the other numeric types.
	static func boolNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if invocant.isBool {
			return .int(invocant.boolValue ? 1 : 0)
		}
		let name = runtime.typeName(of: invocant)
		throw runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller Numeric(\(name):U: ); none of these signatures matches:\n    (Bool:D $:: *%_)"
		)
	}

	static func strNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isStr(invocant) else {
			try Support.warnUndefinedNumeric(&runtime, invocant)
			return .int(0)
		}
		let text = runtime.heap.string(of: invocant)
		let number = try numeric(ofText: text, &runtime)
		// A vulgar fraction alone keeps its text: `'½'.Numeric` is the
		// `RatStr` of 1/2.
		if text.count == 1, let character = text.first, NumberReader.vulgarFraction(character) != nil {
			return Allomorphs.make(&runtime, text: text, number: number) ?? number
		}
		return number
	}

	// `Match.Numeric`: the text of the match read as a number, exactly as
	// the string of the same text would be.
	static func matchNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isDefined(invocant) else {
			try Support.warnUndefinedNumeric(&runtime, invocant)
			return .int(0)
		}
		return try numeric(ofText: runtime.matchedText(of: runtime.heap.decont(invocant)), &runtime)
	}

	static func numeric(ofText text: String, _ runtime: inout Runtime) throws(Raise) -> Value {
		switch NumberReader.read(text) {
		case .integer(let digits):
			return integer(&runtime, digits)
		case .decimal(let digits, let fractionCount):
			return decimal(&runtime, digits, fractionCount)
		case .quotient(let numerator, let denominator):
			return try quotient(&runtime, numerator, denominator)
		case .num(let value):
			return .num(value)
		case .complex(let real, let imaginary):
			let parts = ComplexNumber(re: try double(&runtime, real), im: try double(&runtime, imaginary))
			return runtime.makeComplex(parts)
		case .malformed(let reason, let position):
			throw strNumericFailure(&runtime, text: text, position: position, reason: reason)
		case .unsupported(let what):
			throw runtime.raise(.notYetImplemented, "Cannot convert string '\(text)' to a number: \(what) is not implemented yet")
		}
	}

	/// The failure of a text that is no number: an `X::Str::Numeric` as a
	/// `Failure`, so that whoever uses it as a number throws it and whoever
	/// tests it gets a false value.
	///
	/// - Parameters:
	///   - text: The text, as the message shows it.
	///   - position: Where reading stopped, in characters of the text.
	///   - reason: Why.
	static func strNumericFailure(_ runtime: inout Runtime, text: String, position: Int, reason: String) -> Raise {
		let characters = Array(text)
		let cut = min(max(position, 0), characters.count)
		let before = String(characters[..<cut])
		let after = String(characters[cut...])
		return runtime.asFailure(runtime.raise(
			.strNumeric,
			"Cannot convert string to number: \(reason) in '\(before)<HERE>\(after)' (indicated by <HERE>)",
			fields: [
				FaultField("source", .string(text)),
				FaultField("pos", .integer(position)),
				FaultField("reason", .string(reason)),
			]
		))
	}

	// MARK: Values of what was read

	// The Int of a digit sequence, of any length. In base 1 the only digit
	// is 0.
	static func integer(_ runtime: inout Runtime, _ digits: NumberReader.Digits) -> Value {
		if digits.radix < 2 {
			return .int(0)
		}
		return runtime.makeInt(digits: digits.values, radix: digits.radix, negative: digits.negative)
	}

	// A number with a radix point: all its digits over the radix to the
	// number of digits after the point. It stays a Rat however long the
	// denominator, as a number written in a program does.
	static func decimal(_ runtime: inout Runtime, _ digits: NumberReader.Digits, _ fractionCount: Int) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let numerator = integer(&runtime, digits)
		runtime.heap.protect(numerator)
		var denominator = Value.int(1)
		if digits.radix >= 2 {
			let place: [UInt8] = [1] + [UInt8](repeating: 0, count: fractionCount)
			denominator = runtime.makeInt(digits: place, radix: digits.radix, negative: false)
		}
		return runtime.makeRational(numerator: numerator, denominator: denominator, fat: false)
	}

	// `A/B`: two Ints make a Rat that is reduced and nothing else (`1/0`
	// included); with a Num on either side the result is their Num
	// quotient.
	static func quotient(_ runtime: inout Runtime, _ top: NumberReader.Part, _ bottom: NumberReader.Part) throws(Raise) -> Value {
		if case .integer(let numeratorDigits) = top, case .integer(let denominatorDigits) = bottom {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let numerator = integer(&runtime, numeratorDigits)
			runtime.heap.protect(numerator)
			let denominator = integer(&runtime, denominatorDigits)
			return runtime.makeRational(numerator: numerator, denominator: denominator, fat: false)
		}
		let dividend = double(&runtime, top)
		let divisor = double(&runtime, bottom)
		if divisor == 0 {
			throw Support.divisionByZero(&runtime, dividend: dividend == 0 ? nil : NumText.format(dividend), numerator: .num(dividend), "using /")
		}
		return .num(dividend / divisor)
	}

	static func double(_ runtime: inout Runtime, _ part: NumberReader.Part) -> Double {
		switch part {
		case .integer(let digits):
			// Converted at once, so the Int needs no rooting.
			let value = integer(&runtime, digits)
			return runtime.intToNum(value)
		case .num(let value):
			return value
		}
	}

	// One part of a complex number as a `Num`. The sign is applied last, so
	// that a zero written with a minus sign is a negative zero.
	static func double(_ runtime: inout Runtime, _ part: NumberReader.Outcome) throws(Raise) -> Double {
		switch part {
		case .integer(var digits):
			let isNegative = digits.negative
			digits.negative = false
			let magnitude = double(&runtime, NumberReader.Part.integer(digits))
			return isNegative ? -magnitude : magnitude
		case .decimal(var digits, let fractionCount):
			let isNegative = digits.negative
			digits.negative = false
			let number = decimal(&runtime, digits, fractionCount)
			let magnitude = runtime.rationalToNum(number)
			return isNegative ? -magnitude : magnitude
		case .quotient(let top, let bottom):
			let number = try quotient(&runtime, top, bottom)
			return Ordering.double(&runtime, number)
		case .num(let value):
			return value
		case .complex, .malformed, .unsupported:
			// The reader makes a complex number of real ones only.
			return .nan
		}
	}

	static func nilNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.warn(&runtime, "Use of Nil in numeric context")
		return .int(0)
	}
}

/// Reads a number written in a string, the way `Str.Numeric` does.
///
/// Accepted: white space around the number; a sign (`+`, `-` or U+2212);
/// `Inf` with an optional sign and `NaN` without one; a number in base 10
/// or, after `0x`, `0b`, `0o` or `0d` (lower case only, optionally followed
/// by one `_`), in that base, or in the radix form `:16<FF>` with a base
/// from 1 to 36. A number has whole digits, then optionally a radix point
/// with at least one digit after it (a `Rat`), then, in base 10 only, an
/// exponent (a `Num`); only a plain decimal number may start with the
/// point (`.5`). Two numbers joined by `/` form a fraction: two integers
/// make a `Rat`, a `Num` on either side makes a `Num`; a side with a radix
/// point and a denominator with a sign are refused. Any of these followed
/// by `i` is an imaginary number, and two of them joined by the sign of
/// the second one, the second followed by `i`, are a complex number
/// (`1.5-2e3i`); after `Inf` and `NaN` the letter needs a backslash
/// (`Inf\i`), and `NaN` takes a sign there. Digits may be separated by
/// single underscores; decimal digits of any script count. An empty or
/// all-blank string is 0.
///
/// Positions are counted in characters of the whole string, white space
/// included, because the error message shows the string as given.
enum NumberReader {
	/// The digits of an integer: their values, most significant first.
	struct Digits: Equatable, Sendable {
		var values: [UInt8]
		var radix: Int
		var negative: Bool
	}

	/// One side of a fraction.
	enum Part: Equatable, Sendable {
		case integer(Digits)
		case num(Double)
	}

	enum Outcome: Equatable, Sendable {
		/// An `Int` of any size.
		case integer(Digits)
		/// A `Rat`: all the digits, before and after the radix point, over
		/// the radix to the power of the number of digits after it.
		case decimal(Digits, fractionCount: Int)
		/// `A/B`.
		case quotient(Part, Part)
		case num(Double)
		/// A `Complex`: the real and the imaginary part, each one of the
		/// kinds above.
		indirect case complex(Outcome, Outcome)
		/// Not a number; the reason and the position where reading stopped.
		case malformed(reason: String, position: Int)
		/// A number of a kind the interpreter cannot represent yet.
		case unsupported(String)
	}

	static func read(_ text: String) -> Outcome {
		let characters = Array(text)
		if characters.count == 1, let fraction = vulgarFraction(characters[0]) {
			return fraction
		}
		var start = 0
		var end = characters.count
		while start < end && isBlank(characters[start]) {
			start += 1
		}
		while end > start && isBlank(characters[end - 1]) {
			end -= 1
		}
		if start == end {
			return .integer(Digits(values: [], radix: 10, negative: false))
		}
		var reader = Cursor(characters: characters, index: start, end: end)
		let first = realNumber(&reader)
		if isFailure(first) {
			return first
		}
		// The number may be the real part of a complex one, or, with the
		// letter behind it, the imaginary part alone.
		switch reader.peek {
		case "i"?:
			return imaginaryEnd(&reader, real: zero, imaginary: first)
		case "\\"? where reader.character(at: 1) == "i":
			return imaginaryEnd(&reader, real: zero, imaginary: first)
		case "+"?, "-"?, "\u{2212}"?:
			let isNegative = reader.peek != "+"
			reader.index += 1
			// The sign belongs to the number that follows; it is given to
			// that number once it has been read, and another one is an
			// error.
			if reader.peek == "+" || reader.peek == "-" || reader.peek == "\u{2212}" {
				return .malformed(reason: "base-10 number must begin with valid digits or '.'", position: reader.index)
			}
			let second = realNumber(&reader)
			if isFailure(second) {
				return second
			}
			return imaginaryEnd(&reader, real: first, imaginary: isNegative ? negated(second) : second)
		default:
			return reader.finish(first)
		}
	}

	// The real part of a number that is written without one.
	static let zero = Outcome.integer(Digits(values: [0], radix: 10, negative: false))

	// The end of a complex number: the `i` behind the imaginary part, and
	// nothing after it.
	static func imaginaryEnd(_ reader: inout Cursor, real: Outcome, imaginary: Outcome) -> Outcome {
		if reader.peek == "i" {
			if !isFinite(imaginary) {
				return .malformed(
					reason: "Imaginary component of 'NaN' or 'Inf' must be followed by \\i",
					position: reader.index
				)
			}
			reader.index += 1
		} else if reader.peek == "\\" && reader.character(at: 1) == "i" {
			reader.index += 2
		} else {
			return .malformed(
				reason: "imaginary part of complex number must be followed by 'i' or '\\i'",
				position: reader.index
			)
		}
		return reader.finish(.complex(real, imaginary))
	}

	// Whether a part of a complex number has a finite value, as far as its
	// form tells: no infinity, no NaN and no fraction over zero.
	static func isFinite(_ outcome: Outcome) -> Bool {
		switch outcome {
		case .num(let value):
			return value.isFinite
		case .quotient(_, .integer(let denominator)):
			return denominator.values.contains { $0 != 0 }
		default:
			return true
		}
	}

	// A number read without a sign, with a minus sign.
	static func negated(_ outcome: Outcome) -> Outcome {
		switch outcome {
		case .integer(var digits):
			digits.negative.toggle()
			return .integer(digits)
		case .decimal(var digits, let fractionCount):
			digits.negative.toggle()
			return .decimal(digits, fractionCount: fractionCount)
		case .quotient(.integer(var digits), let denominator):
			digits.negative.toggle()
			return .quotient(.integer(digits), denominator)
		case .quotient(.num(let value), let denominator):
			return .quotient(.num(-value), denominator)
		case .num(let value):
			return .num(-value)
		case .complex, .malformed, .unsupported:
			return outcome
		}
	}

	// One real number: a simple one or a fraction of two. What follows it
	// is left unread.
	static func realNumber(_ reader: inout Cursor) -> Outcome {
		let first = simpleNumber(&reader)
		if isFailure(first) || reader.peek != "/" {
			return first
		}
		let slash = reader.index
		reader.index += 1
		if reader.peek == nil {
			return .malformed(reason: "denominator expected after '/'", position: reader.index)
		}
		// A fraction is written with integers: a side with a radix point
		// and a denominator with its own sign are not numbers of this form.
		guard let numerator = part(of: first) else {
			return .malformed(reason: "numerator of a fraction must be an integer", position: slash)
		}
		if reader.peek == "+" || reader.peek == "-" || reader.peek == "\u{2212}" {
			return .malformed(reason: "denominator of a fraction cannot have a sign", position: reader.index)
		}
		let denominatorStart = reader.index
		let second = simpleNumber(&reader)
		if isFailure(second) {
			return second
		}
		guard let denominator = part(of: second) else {
			return .malformed(reason: "denominator of a fraction must be an integer", position: denominatorStart)
		}
		return .quotient(numerator, denominator)
	}

	static func isFailure(_ outcome: Outcome) -> Bool {
		switch outcome {
		case .malformed, .unsupported:
			return true
		default:
			return false
		}
	}

	// What a side of a fraction may be: an integer or a `Num`.
	static func part(of outcome: Outcome) -> Part? {
		switch outcome {
		case .integer(let digits):
			return .integer(digits)
		case .num(let value):
			return .num(value)
		default:
			return nil
		}
	}

	// One number with its sign: `NaN` (without a sign), `Inf`, a number
	// after a base prefix, a radix form, or a plain decimal number.
	static func simpleNumber(_ reader: inout Cursor) -> Outcome {
		if reader.skip("NaN") {
			return .num(Double.nan)
		}
		var negative = false
		if reader.peek == "+" {
			reader.index += 1
		} else if reader.peek == "-" || reader.peek == "\u{2212}" {
			negative = true
			reader.index += 1
		}
		if reader.peek == ":" {
			reader.index += 1
			return radixNumber(&reader, negative: negative)
		}
		if reader.peek == "0", let radix = radixOfPrefix(reader.character(at: 1)) {
			reader.index += 2
			if reader.peek == "_" {
				reader.index += 1
			}
			return body(&reader, radix: radix, negative: negative, leadingPoint: false)
		}
		if reader.skip("Inf") {
			return .num(negative ? -Double.infinity : Double.infinity)
		}
		return body(&reader, radix: 10, negative: negative, leadingPoint: true)
	}

	// The digits of a number in a base: whole digits, then a radix point
	// and more digits, then in base 10 an exponent. Only a plain decimal
	// number may leave out the whole digits (`.5`).
	static func body(_ reader: inout Cursor, radix: Int, negative: Bool, leadingPoint: Bool) -> Outcome {
		if radix > 36 {
			return .malformed(reason: "Cannot convert radix of \(radix) (max 36)", position: reader.index)
		}
		var whole: [Int] = []
		if !(leadingPoint && reader.peek == ".") {
			whole = reader.digits(radix: radix)
			if whole.isEmpty {
				return .malformed(reason: "base-\(radix) number must begin with valid digits or '.'", position: reader.index)
			}
		}
		var fraction: [Int] = []
		var hasPoint = false
		if reader.peek == "." {
			reader.index += 1
			fraction = reader.digits(radix: radix)
			if fraction.isEmpty {
				return .malformed(reason: "radix point must be followed by one or more valid digits", position: reader.index)
			}
			hasPoint = true
		}
		// In a base above 14 the letter `e` is a digit and never gets here.
		if reader.peek == "e" || reader.peek == "E" {
			if radix != 10 {
				return .malformed(
					reason: "'E' or 'e' style exponent only allowed on decimal (base-10) numbers, not base-\(radix)",
					position: reader.index
				)
			}
			reader.index += 1
			var exponentSign = ""
			if reader.peek == "+" {
				reader.index += 1
			} else if reader.peek == "-" || reader.peek == "\u{2212}" {
				exponentSign = "-"
				reader.index += 1
			}
			let exponent = reader.digits(radix: 10)
			if exponent.isEmpty {
				return .malformed(reason: "'E' or 'e' must be followed by decimal (base-10) integer", position: reader.index)
			}
			// The digits are rewritten in ASCII, so the standard library's
			// correctly rounded conversion does the arithmetic.
			let wholeText = whole.isEmpty ? "0" : asciiDigits(whole)
			let fractionText = fraction.isEmpty ? "0" : asciiDigits(fraction)
			let literal = "\(wholeText).\(fractionText)e\(exponentSign)\(asciiDigits(exponent))"
			guard let value = Double(literal) else {
				return .malformed(reason: "'E' or 'e' must be followed by decimal (base-10) integer", position: reader.index)
			}
			return .num(negative ? -value : value)
		}
		// A single `*` starts a multiplier (`:16<FF*16**2>`); `**` does not.
		if reader.peek == "*" && reader.character(at: 1) != "*" {
			return .unsupported("a number with a multiplier")
		}
		let digits = Digits(values: (whole + fraction).map { UInt8($0) }, radix: radix, negative: negative)
		return hasPoint ? .decimal(digits, fractionCount: fraction.count) : .integer(digits)
	}

	// The radix form `:16<FF>` (or `:16«FF»`), read from just after the
	// colon. The base is written in decimal digits of any script; the body
	// is read like any number in that base. The `:16[15,15]` digit list is
	// not implemented yet.
	static func radixNumber(_ reader: inout Cursor, negative: Bool) -> Outcome {
		let baseDigits = reader.digits(radix: 10)
		if baseDigits.isEmpty {
			return .malformed(reason: "radix (in decimal) expected after ':'", position: reader.index)
		}
		// Any base above 36 is refused, so a long one is only capped.
		var base = 0
		for digit in baseDigits {
			base = min(base * 10 + digit, 1_000_000)
		}
		if reader.peek == "[" {
			return .unsupported("a radix number with a digit list")
		}
		let opening: Character
		let closing: Character
		switch reader.peek {
		case "<"?:
			opening = "<"
			closing = ">"
		case "«"?:
			opening = "«"
			closing = "»"
		default:
			return .malformed(
				reason: "malformed ':\(base)' style radix number, expecting '<' or '[' after the base",
				position: reader.index
			)
		}
		reader.index += 1
		let number = body(&reader, radix: base, negative: negative, leadingPoint: false)
		if isFailure(number) {
			return number
		}
		guard reader.peek == closing else {
			return .malformed(
				reason: "malformed ':\(base)\(opening)\(closing)' style radix number, expecting '\(closing)' after the body",
				position: reader.index
			)
		}
		reader.index += 1
		return number
	}

	// MARK: Pieces

	struct Cursor {
		let characters: [Character]
		var index: Int
		let end: Int

		var peek: Character? {
			index < end ? characters[index] : nil
		}

		func character(at offset: Int) -> Character? {
			index + offset < end ? characters[index + offset] : nil
		}

		// Consumes a word when it comes next.
		mutating func skip(_ word: String) -> Bool {
			var position = index
			for expected in word {
				guard position < end, characters[position] == expected else {
					return false
				}
				position += 1
			}
			index = position
			return true
		}

		// Digits of a base with single underscores between them. An
		// underscore not followed by a digit is left unread.
		mutating func digits(radix: Int) -> [Int] {
			var values: [Int] = []
			while index < end {
				if let digit = NumberReader.digitValue(characters[index], radix: radix) {
					values.append(digit)
					index += 1
				} else if !values.isEmpty && characters[index] == "_" && index + 1 < end
					&& NumberReader.digitValue(characters[index + 1], radix: radix) != nil
				{
					index += 1
				} else {
					break
				}
			}
			return values
		}

		// The outcome when nothing is left to read, otherwise the complaint
		// about what is left.
		func finish(_ outcome: Outcome) -> Outcome {
			if index != end {
				return .malformed(reason: "trailing characters after number", position: index)
			}
			return outcome
		}
	}

	// A vulgar fraction written as one character (`½`, `⅔`, `↉`) is the
	// fraction it shows, when it is the whole string: no blanks, no sign.
	// These are the characters of Latin-1 and of the number forms whose
	// value is a fraction with a denominator up to ten.
	static func vulgarFraction(_ character: Character) -> Outcome? {
		let scalars = character.unicodeScalars
		guard scalars.count == 1, let scalar = scalars.first else {
			return nil
		}
		switch scalar.value {
		case 0xBC...0xBE, 0x2150...0x215F, 0x2189:
			break
		default:
			return nil
		}
		guard scalar.properties.numericType == .numeric, let value = scalar.properties.numericValue,
			value >= 0, value < 1
		else {
			return nil
		}
		var denominator = 2
		while denominator <= 10 {
			let numerator = (value * Double(denominator)).rounded()
			if abs(numerator / Double(denominator) - value) < 1e-9 {
				let top = Digits(values: asciiDigitValues(Int(numerator)), radix: 10, negative: false)
				let bottom = Digits(values: asciiDigitValues(denominator), radix: 10, negative: false)
				return .quotient(.integer(top), .integer(bottom))
			}
			denominator += 1
		}
		return nil
	}

	// The decimal digit values of a number that is not negative.
	static func asciiDigitValues(_ number: Int) -> [UInt8] {
		String(number).unicodeScalars.map { UInt8($0.value - 0x30) }
	}

	static func isBlank(_ character: Character) -> Bool {
		character.unicodeScalars.allSatisfy { $0.properties.isWhitespace }
	}

	static func radixOfPrefix(_ character: Character?) -> Int? {
		switch character {
		case "x"?: return 16
		case "b"?: return 2
		case "o"?: return 8
		case "d"?: return 10
		default: return nil
		}
	}

	// The value of a digit in a base: ASCII letters for bases above ten,
	// decimal digits of every script for the values below ten.
	static func digitValue(_ character: Character, radix: Int) -> Int? {
		let scalars = character.unicodeScalars
		guard scalars.count == 1, let scalar = scalars.first else {
			return nil
		}
		let value: Int
		switch scalar.value {
		case 0x30...0x39:
			value = Int(scalar.value - 0x30)
		case 0x41...0x5A:
			value = Int(scalar.value - 0x41) + 10
		case 0x61...0x7A:
			value = Int(scalar.value - 0x61) + 10
		default:
			guard scalar.properties.numericType == .decimal, let number = scalar.properties.numericValue else {
				return nil
			}
			value = Int(number)
		}
		return value < radix ? value : nil
	}

	static func asciiDigits(_ digits: [Int]) -> String {
		String(digits.map { Character(Unicode.Scalar(UInt8(48 + $0))) })
	}
}
