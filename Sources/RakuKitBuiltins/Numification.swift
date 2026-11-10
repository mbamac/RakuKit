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
	}

	// MARK: Methods

	// `Mu.Numeric`: a type object counts as 0 with a warning; a defined
	// object without its own `Numeric` has no numeric value.
	static func muNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if !runtime.heap.isDefined(invocant) {
			Support.warnUndefinedNumeric(runtime, invocant)
			return .int(0)
		}
		let name = runtime.typeName(of: invocant)
		throw runtime.fail(
			.methodNotFound,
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
		Support.warnUndefinedNumeric(runtime, invocant)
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
		// An undefined Num is 0 as a Num, not as an Int.
		Support.warnUndefinedNumeric(runtime, invocant)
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
		throw runtime.fail(
			.methodNotFound,
			"Cannot resolve caller Numeric(\(name):U: ); none of these signatures matches:\n    (Bool:D $:: *%_)"
		)
	}

	static func strNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isStr(invocant) else {
			Support.warnUndefinedNumeric(runtime, invocant)
			return .int(0)
		}
		let text = runtime.heap.string(of: invocant)
		switch NumberReader.read(text) {
		case .int(let value):
			return .int(value)
		case .num(let value):
			return .num(value)
		case .malformed(let reason, let position):
			let characters = Array(text)
			let before = String(characters[..<position])
			let after = String(characters[position...])
			throw runtime.fail(
				.invalidOperand,
				"Cannot convert string to number: \(reason) in '\(before)<HERE>\(after)' (indicated by <HERE>)"
			)
		case .overflow:
			throw runtime.fail(.integerOverflow, "Int overflow in numification of '\(text)'; big integers are not implemented yet")
		case .unsupported(let what):
			throw runtime.fail(.unsupported, "Cannot convert string '\(text)' to a number: \(what) is not implemented yet")
		}
	}

	static func nilNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		Support.warn(runtime, "Use of Nil in numeric context")
		return .int(0)
	}
}

/// Reads a number written in a string, the way `Str.Numeric` does.
///
/// Accepted: white space around the number; a sign (`+`, `-` or U+2212);
/// `Inf` with an optional sign and `NaN` without one; an integer in base 10
/// or, after `0x`, `0b`, `0o` or `0d` (lower case only, optionally followed
/// by one `_`), in that base; an integer in the radix form `:16<FF>` with a
/// base from 1 to 36; a decimal number with an exponent, which is a `Num`. Digits may be separated by single underscores; decimal digits of
/// any script count. An empty or all-blank string is 0.
///
/// Positions are counted in characters of the whole string, white space
/// included, because the error message shows the string as given.
enum NumberReader {
	enum Outcome: Equatable {
		case int(Int64)
		case num(Double)
		/// Not a number; the reason and the position where reading stopped.
		case malformed(reason: String, position: Int)
		/// An integer outside 64 bits.
		case overflow
		/// A number of a kind the interpreter cannot represent yet.
		case unsupported(String)
	}

	static func read(_ text: String) -> Outcome {
		let characters = Array(text)
		var start = 0
		var end = characters.count
		while start < end && isBlank(characters[start]) {
			start += 1
		}
		while end > start && isBlank(characters[end - 1]) {
			end -= 1
		}
		if start == end {
			return .int(0)
		}
		var reader = Cursor(characters: characters, index: start, end: end)
		var negative = false
		var signed = false
		if reader.peek == "+" {
			signed = true
			reader.index += 1
		} else if reader.peek == "-" || reader.peek == "\u{2212}" {
			signed = true
			negative = true
			reader.index += 1
		}
		if reader.skip("Inf") {
			return reader.finish(.num(negative ? -Double.infinity : Double.infinity))
		}
		if !signed && reader.skip("NaN") {
			return reader.finish(.num(Double.nan))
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
			let digits = reader.digits(radix: radix)
			if digits.isEmpty {
				if reader.peek == "." {
					return .unsupported("a fractional number (Rat)")
				}
				return .malformed(reason: "base-\(radix) number must begin with valid digits or '.'", position: reader.index)
			}
			if reader.peek == "." {
				return .unsupported("a fractional number (Rat)")
			}
			return reader.finish(integer(digits, radix: radix, negative: negative))
		}
		let wholeStart = reader.index
		let whole = reader.digits(radix: 10)
		var fraction: [Int] = []
		var hasPoint = false
		if reader.peek == "." {
			reader.index += 1
			fraction = reader.digits(radix: 10)
			if fraction.isEmpty {
				return .malformed(reason: "radix point must be followed by one or more valid digits", position: reader.index)
			}
			hasPoint = true
		}
		if whole.isEmpty && !hasPoint {
			return .malformed(reason: "base-10 number must begin with valid digits or '.'", position: wholeStart)
		}
		if reader.peek == "e" || reader.peek == "E" {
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
			if reader.index != end {
				return .malformed(reason: "trailing characters after number", position: reader.index)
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
		if hasPoint {
			if reader.index != end {
				return .malformed(reason: "trailing characters after number", position: reader.index)
			}
			return .unsupported("a fractional number (Rat)")
		}
		if reader.peek == "/" {
			return .unsupported("a fraction (Rat)")
		}
		return reader.finish(integer(whole, radix: 10, negative: negative))
	}

	// The radix form `:16<FF>`, read from just after the colon. The base is
	// written in decimal digits of any script; the body takes the digits of
	// the base with single underscores between them. Only an integer body
	// is read so far: a radix point, an exponent, a `*` multiplier and the
	// `:16[15,15]` digit list are not implemented yet.
	static func radixNumber(_ reader: inout Cursor, negative: Bool) -> Outcome {
		let baseDigits = reader.digits(radix: 10)
		if baseDigits.isEmpty {
			return .malformed(reason: "radix (in decimal) expected after ':'", position: reader.index)
		}
		guard case .int(let base) = integer(baseDigits, radix: 10, negative: false) else {
			return .overflow
		}
		if reader.peek == "[" {
			return .unsupported("a radix number with a digit list")
		}
		guard reader.peek == "<" else {
			return .malformed(
				reason: "malformed ':\(base)' style radix number, expecting '<' or '[' after the base",
				position: reader.index
			)
		}
		reader.index += 1
		if base > 36 {
			return .malformed(reason: "Cannot convert radix of \(base) (max 36)", position: reader.index)
		}
		let radix = Int(base)
		let bodyStart = reader.index
		let digits = reader.digits(radix: radix)
		if digits.isEmpty {
			return .malformed(reason: "base-\(radix) number must begin with valid digits or '.'", position: bodyStart)
		}
		var unsupported: String?
		if reader.peek == "." {
			reader.index += 1
			if reader.digits(radix: radix).isEmpty {
				return .malformed(reason: "radix point must be followed by one or more valid digits", position: reader.index)
			}
			unsupported = "a fractional number (Rat)"
		}
		// A letter `e` here is not a digit of the base, so it starts an
		// exponent.
		if reader.peek == "e" || reader.peek == "E" {
			reader.index += 1
			if reader.peek == "+" || reader.peek == "-" || reader.peek == "\u{2212}" {
				reader.index += 1
			}
			if reader.digits(radix: 10).isEmpty {
				return .malformed(reason: "'E' or 'e' must be followed by decimal (base-10) integer", position: reader.index)
			}
			unsupported = unsupported ?? "a radix number with an exponent"
		}
		if reader.peek == "*" {
			return .unsupported("a radix number with a multiplier")
		}
		guard reader.peek == ">" else {
			return .malformed(
				reason: "malformed ':\(base)' style radix number, expecting '>' after the body",
				position: reader.index
			)
		}
		reader.index += 1
		// The whole string is checked before a form that cannot be computed
		// yet is reported, so a malformed string still gets its own error.
		if let unsupported {
			return reader.finish(.unsupported(unsupported))
		}
		return reader.finish(integer(digits, radix: radix, negative: negative))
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

	// The integer of a digit sequence; `overflow` beyond 64 bits.
	static func integer(_ digits: [Int], radix: Int, negative: Bool) -> Outcome {
		var magnitude: UInt64 = 0
		for digit in digits {
			let scaled = magnitude.multipliedReportingOverflow(by: UInt64(radix))
			let added = scaled.partialValue.addingReportingOverflow(UInt64(digit))
			if scaled.overflow || added.overflow {
				return .overflow
			}
			magnitude = added.partialValue
		}
		let limit = UInt64(Int64.max)
		if negative {
			if magnitude > limit + 1 {
				return .overflow
			}
			return .int(magnitude == limit + 1 ? Int64.min : -Int64(magnitude))
		}
		if magnitude > limit {
			return .overflow
		}
		return .int(Int64(magnitude))
	}
}
