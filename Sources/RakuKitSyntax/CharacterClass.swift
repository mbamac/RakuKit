// Character classification shared by the lexer and the operator table.

/// Classification of Unicode scalars as the grammar sees them.
///
/// ASCII is decided by range checks because almost all source text is ASCII;
/// everything else asks the Unicode property tables of the standard library.
enum CharacterClass {
	/// A letter or an underscore: the first scalar of an identifier.
	static func isIdentifierStart(_ scalar: Unicode.Scalar) -> Bool {
		let value = scalar.value
		if value < 0x80 {
			switch value {
			case 0x41...0x5A, 0x61...0x7A, 0x5F:
				return true
			default:
				return false
			}
		}
		return isLetter(scalar)
	}

	/// A letter, a decimal digit or an underscore: any later scalar of an
	/// identifier. Combining marks count as well, because a mark belongs to
	/// the letter it follows.
	static func isWord(_ scalar: Unicode.Scalar) -> Bool {
		let value = scalar.value
		if value < 0x80 {
			switch value {
			case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x5F:
				return true
			default:
				return false
			}
		}
		switch scalar.properties.generalCategory {
		case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
			.decimalNumber, .nonspacingMark, .spacingMark, .enclosingMark:
			return true
		default:
			return false
		}
	}

	/// A decimal digit of any script.
	static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
		let value = scalar.value
		if value < 0x80 {
			return value >= 0x30 && value <= 0x39
		}
		return scalar.properties.generalCategory == .decimalNumber
	}

	/// The value of a decimal digit of any script, or nil for other scalars.
	static func decimalDigitValue(_ scalar: Unicode.Scalar) -> Int? {
		let value = scalar.value
		if value < 0x80 {
			if value >= 0x30 && value <= 0x39 {
				return Int(value) - 0x30
			}
			return nil
		}
		guard scalar.properties.generalCategory == .decimalNumber, let number = scalar.properties.numericValue else {
			return nil
		}
		return Int(number)
	}

	/// The value of a hexadecimal digit, or nil for other scalars.
	static func hexDigitValue(_ scalar: Unicode.Scalar) -> Int? {
		let value = scalar.value
		if value >= 0x61 && value <= 0x66 {
			return Int(value) - 0x61 + 10
		}
		if value >= 0x41 && value <= 0x46 {
			return Int(value) - 0x41 + 10
		}
		// The fullwidth forms of the six letters are hexadecimal digits too.
		if value >= 0xFF41 && value <= 0xFF46 {
			return Int(value) - 0xFF41 + 10
		}
		if value >= 0xFF21 && value <= 0xFF26 {
			return Int(value) - 0xFF21 + 10
		}
		return decimalDigitValue(scalar)
	}

	/// The value of a digit in a radix up to 36: a decimal digit of any
	/// script, or a letter of the basic alphabet in its plain or its
	/// fullwidth form, where `a` is ten. Nil for other scalars.
	static func alphanumericDigitValue(_ scalar: Unicode.Scalar) -> Int? {
		let value = scalar.value
		switch value {
		case 0x61...0x7A: return Int(value) - 0x61 + 10
		case 0x41...0x5A: return Int(value) - 0x41 + 10
		case 0xFF41...0xFF5A: return Int(value) - 0xFF41 + 10
		case 0xFF21...0xFF3A: return Int(value) - 0xFF21 + 10
		default: return decimalDigitValue(scalar)
		}
	}

	/// What a character that is a number without being a decimal digit
	/// stands for, such as a Roman numeral or a vulgar fraction: a fraction
	/// in lowest terms. Nil for other scalars.
	///
	/// The property tables give the value as a floating-point number. The
	/// fractions among these characters have small denominators, so the
	/// fraction is found again by trying them in turn.
	static func numeralValue(_ scalar: Unicode.Scalar) -> (numerator: Int, denominator: Int)? {
		guard scalar.value >= 0x80 else {
			return nil
		}
		switch scalar.properties.generalCategory {
		case .letterNumber, .otherNumber:
			break
		default:
			return nil
		}
		guard let number = scalar.properties.numericValue, number.isFinite, abs(number) < 1e18 else {
			return nil
		}
		for denominator in 1...1000 {
			let scaled = number * Double(denominator)
			let rounded = scaled.rounded()
			if abs(scaled - rounded) < 1e-9 * Swift.max(1, abs(scaled)) {
				return (Int(rounded), denominator)
			}
		}
		return nil
	}

	/// Any Unicode whitespace.
	static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
		let value = scalar.value
		if value < 0x80 {
			switch value {
			case 0x20, 0x09...0x0D:
				return true
			default:
				return false
			}
		}
		return scalar.properties.isWhitespace
	}

	/// Whitespace that ends a line.
	static func isVerticalWhitespace(_ scalar: Unicode.Scalar) -> Bool {
		switch scalar.value {
		case 0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029:
			return true
		default:
			return false
		}
	}

	/// Whitespace that stays on the line.
	static func isHorizontalWhitespace(_ scalar: Unicode.Scalar) -> Bool {
		return isWhitespace(scalar) && !isVerticalWhitespace(scalar)
	}

	/// Whitespace that separates the words of a quoted list. The spaces
	/// that forbid a line break are part of a word: they are there to keep
	/// its halves together.
	static func isWordSeparator(_ scalar: Unicode.Scalar) -> Bool {
		switch scalar.value {
		case 0xA0, 0x2007, 0x202F:
			return false
		default:
			return isWhitespace(scalar)
		}
	}

	/// True when the scalar is one of the scalars of `set`.
	static func isOne(_ scalar: Unicode.Scalar, of set: String) -> Bool {
		return set.unicodeScalars.contains(scalar)
	}

	private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
		switch scalar.properties.generalCategory {
		case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
			return true
		default:
			return false
		}
	}
}
