// Characters by name, from the character properties of the standard library.

/// Finds characters by their Unicode names.
///
/// The standard library gives the name of a character but has no way from a
/// name to its character, so the reverse table is built here, once, when the
/// first name is asked for. A compilation environment with a faster or more
/// complete source of names answers the question itself; this is what is
/// used when it does not.
public enum UnicodeNames {
	/// Finds a character by its name or by one of the usual short names of
	/// the control and formatting characters.
	/// - Parameter name: The name; letter case and the amount of space
	///   around and between its words do not matter.
	/// - Returns: The character, or nil when no character has that name.
	public static func scalar(named name: String) -> Unicode.Scalar? {
		let key = normalized(name)
		if key.isEmpty {
			return nil
		}
		if let value = shortNames[key] {
			return Unicode.Scalar(value)
		}
		if let scalar = scalarNamedByCodePoint(key) {
			return scalar
		}
		return table[key]
	}

	/// The name in capital letters, its words separated by single spaces.
	static func normalized(_ name: String) -> String {
		var result = ""
		var pendingSpace = false
		for scalar in name.unicodeScalars {
			if CharacterClass.isWhitespace(scalar) {
				pendingSpace = !result.isEmpty
				continue
			}
			if pendingSpace {
				result.unicodeScalars.append(" ")
				pendingSpace = false
			}
			if scalar.value >= 0x61 && scalar.value <= 0x7A {
				result.unicodeScalars.append(Unicode.Scalar(UInt8(scalar.value - 0x20)))
			} else {
				result.unicodeScalars.append(scalar)
			}
		}
		return result
	}

	/// Names that end in the number of their character, such as
	/// `CJK UNIFIED IDEOGRAPH-4E00`. There are too many of them to put into
	/// the table, and the number says where to look.
	private static func scalarNamedByCodePoint(_ key: String) -> Unicode.Scalar? {
		guard let hyphen = key.lastIndex(of: "-") else {
			return nil
		}
		let digits = key[key.index(after: hyphen)...]
		guard digits.count >= 4, digits.count <= 6, let value = UInt32(digits, radix: 16),
			let scalar = Unicode.Scalar(value), scalar.properties.name == key
		else {
			return nil
		}
		return scalar
	}

	/// Short names in common use for characters that have no name of their
	/// own or are better known by an abbreviation.
	private static let shortNames: [String: UInt32] = [
		"NULL": 0x00, "NUL": 0x00,
		"ALERT": 0x07, "BEL": 0x07,
		"BACKSPACE": 0x08, "BS": 0x08,
		"CHARACTER TABULATION": 0x09, "HORIZONTAL TABULATION": 0x09, "TAB": 0x09, "HT": 0x09,
		"LINE FEED": 0x0A, "NEW LINE": 0x0A, "END OF LINE": 0x0A, "LF": 0x0A, "NL": 0x0A, "EOL": 0x0A,
		"LINE TABULATION": 0x0B, "VERTICAL TABULATION": 0x0B, "VT": 0x0B,
		"FORM FEED": 0x0C, "FF": 0x0C,
		"CARRIAGE RETURN": 0x0D, "CR": 0x0D,
		"ESCAPE": 0x1B, "ESC": 0x1B,
		"SP": 0x20,
		"DELETE": 0x7F, "DEL": 0x7F,
		"NEXT LINE": 0x85, "NEL": 0x85,
		"NBSP": 0xA0, "SHY": 0xAD,
		"ZWSP": 0x200B, "ZWNJ": 0x200C, "ZWJ": 0x200D, "LRM": 0x200E, "RLM": 0x200F, "WJ": 0x2060,
		"BYTE ORDER MARK": 0xFEFF, "BOM": 0xFEFF, "ZWNBSP": 0xFEFF,
	]

	/// The ranges that hold characters with names of their own. Left out are
	/// the ranges whose names end in the number of the character, private
	/// use, the surrogates and the planes without characters.
	private static let namedRanges: [ClosedRange<UInt32>] = [
		0x0020...0x33FF, 0x4DC0...0x4DFF, 0xA000...0xD7FF, 0xF900...0xFFFD, 0x1_0000...0x1_6FFF,
		0x1_8800...0x1_8AFF, 0x1_8D00...0x1_FFFD, 0xE_0000...0xE_01EF,
	]

	private static let table: [String: Unicode.Scalar] = {
		var result: [String: Unicode.Scalar] = [:]
		for range in namedRanges {
			for value in range {
				guard let scalar = Unicode.Scalar(value) else {
					continue
				}
				let properties = scalar.properties
				if let name = properties.name {
					result[name] = scalar
				}
				// A corrected or alternative name never replaces a real one.
				if let alias = properties.nameAlias, result[alias] == nil {
					result[alias] = scalar
				}
			}
		}
		return result
	}()
}
