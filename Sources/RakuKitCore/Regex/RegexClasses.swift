// Membership of characters in the classes regexes know by number.
//
// A class is asked about the first scalar of a grapheme. ASCII is decided by
// comparisons, because almost all text is ASCII; everything else asks the
// property tables of the standard library, on a path of its own.

enum RegexClasses {
	/// Whether the Mongolian vowel separator (U+180E), which is no
	/// whitespace any more, still counts as horizontal space.
	static let horizontalSpaceHoldsVowelSeparator = false

	/// Whether a literal matched with case ignored moves the position by
	/// its own length instead of by the text it matched. The two differ
	/// when a ligature stands for several letters: by its own length a
	/// ligature matched against `st` covers `s` only.
	static let foldedLiteralAdvancesByOwnLength = false

	/// Tells whether a scalar belongs to a class.
	@inline(__always)
	static func contains(_ code: RegexClassCode, _ scalar: UInt32) -> Bool {
		if scalar < 0x80 {
			return containsASCII(code, scalar)
		}
		return containsOther(code, scalar)
	}

	@inline(__always)
	static func isASCIILetter(_ scalar: UInt32) -> Bool {
		// Folding bit 5 maps the lowercase letters onto the uppercase ones.
		let folded = scalar & ~0x20
		return folded >= 0x41 && folded <= 0x5A
	}

	@inline(__always)
	static func isASCIIDigit(_ scalar: UInt32) -> Bool {
		scalar >= 0x30 && scalar <= 0x39
	}

	@inline(__always)
	static func containsASCII(_ code: RegexClassCode, _ scalar: UInt32) -> Bool {
		switch code {
		case .any:
			return true
		case .digit:
			return isASCIIDigit(scalar)
		case .word:
			return isASCIILetter(scalar) || isASCIIDigit(scalar) || scalar == 0x5F
		case .space:
			return scalar == 0x20 || (scalar >= 0x09 && scalar <= 0x0D)
		case .horizontalSpace:
			return scalar == 0x20 || scalar == 0x09
		case .verticalSpace, .newline:
			return scalar >= 0x0A && scalar <= 0x0D
		case .alpha:
			return isASCIILetter(scalar) || scalar == 0x5F
		case .upper:
			return scalar >= 0x41 && scalar <= 0x5A
		case .lower:
			return scalar >= 0x61 && scalar <= 0x7A
		case .punctuation:
			return isASCIIPunctuation(scalar)
		case .control:
			return scalar < 0x20 || scalar == 0x7F
		case .hexDigit:
			let folded = scalar & ~0x20
			return isASCIIDigit(scalar) || (folded >= 0x41 && folded <= 0x46)
		case .graph:
			return isASCIILetter(scalar) || isASCIIDigit(scalar) || isASCIIPunctuation(scalar)
		case .print:
			return scalar >= 0x20 && scalar < 0x7F
		}
	}

	// The ASCII characters of the general category "punctuation". The
	// symbols (`$ + < = > ^ ` | ~`) are not among them.
	@inline(__always)
	static func isASCIIPunctuation(_ scalar: UInt32) -> Bool {
		switch scalar {
		case 0x21...0x23, 0x25...0x2A, 0x2C...0x2F, 0x3A, 0x3B, 0x3F, 0x40, 0x5B...0x5D, 0x5F, 0x7B, 0x7D:
			return true
		default:
			return false
		}
	}

	@inline(never)
	static func containsOther(_ code: RegexClassCode, _ value: UInt32) -> Bool {
		guard let scalar = Unicode.Scalar(value) else {
			return code == .any
		}
		let properties = scalar.properties
		switch code {
		case .any:
			return true
		case .digit:
			return properties.generalCategory == .decimalNumber
		case .word:
			return isLetter(properties.generalCategory) || properties.generalCategory == .decimalNumber
		case .space:
			return properties.isWhitespace
		case .horizontalSpace:
			return (properties.isWhitespace && !isLineEnd(value))
				|| (horizontalSpaceHoldsVowelSeparator && value == 0x180E)
		case .verticalSpace, .newline:
			return isLineEnd(value)
		case .alpha:
			return isLetter(properties.generalCategory)
		case .upper:
			return properties.generalCategory == .uppercaseLetter
		case .lower:
			return properties.generalCategory == .lowercaseLetter
		case .punctuation:
			return isPunctuation(properties.generalCategory)
		case .control:
			return properties.generalCategory == .control
		case .hexDigit:
			// Only the ASCII digits and letters count; the fullwidth forms do not.
			return false
		case .graph:
			let category = properties.generalCategory
			return isLetter(category) || category == .decimalNumber || isPunctuation(category)
		case .print:
			return properties.generalCategory != .control
		}
	}

	static func isPunctuation(_ category: Unicode.GeneralCategory) -> Bool {
		switch category {
		case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
			.finalPunctuation, .otherPunctuation:
			return true
		default:
			return false
		}
	}

	static func isLetter(_ category: Unicode.GeneralCategory) -> Bool {
		switch category {
		case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
			return true
		default:
			return false
		}
	}

	// The line ends outside ASCII: next line, line separator, paragraph separator.
	@inline(__always)
	static func isLineEnd(_ scalar: UInt32) -> Bool {
		scalar == 0x85 || scalar == 0x2028 || scalar == 0x2029
	}
}
