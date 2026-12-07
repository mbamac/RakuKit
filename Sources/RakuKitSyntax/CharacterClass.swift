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
		return decimalDigitValue(scalar)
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
