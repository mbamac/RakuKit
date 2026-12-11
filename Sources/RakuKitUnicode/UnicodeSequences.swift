// Names of character sequences: the named sequences of the character
// database and the names of emoji sequences, as `\c[…]` takes them.

/// Finds a sequence of characters by its name.
///
/// The system library names single characters only. The table here holds
/// the sequences that have been needed so far; it is not the full list of
/// named and emoji sequences, which needs the data files of the character
/// database.
public enum UnicodeSequences {
	/// Finds the characters a sequence name stands for.
	///
	/// - Parameter name: The name; letter case and the amount of space
	///   around and between its words do not matter.
	/// - Returns: The characters in order, or nil when no known sequence
	///   has that name.
	public static func characters(named name: String) -> String? {
		guard let values = table[normalized(name)] else {
			return nil
		}
		var result = ""
		for value in values {
			guard let scalar = Unicode.Scalar(value) else {
				return nil
			}
			result.unicodeScalars.append(scalar)
		}
		return result
	}

	/// The name in capital letters, its words separated by single spaces.
	static func normalized(_ name: String) -> String {
		var result = ""
		var pendingSpace = false
		for scalar in name.unicodeScalars {
			if scalar.properties.isWhitespace {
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

	/// The code points of each sequence, by normalized name.
	static let table: [String: [UInt32]] = [
		// Named sequences.
		"LATIN CAPITAL LETTER A WITH MACRON AND GRAVE": [0x0100, 0x0300],
		"LATIN SMALL LETTER A WITH MACRON AND GRAVE": [0x0101, 0x0300],
		"KEYCAP NUMBER SIGN": [0x0023, 0xFE0F, 0x20E3],
		// Emoji ZWJ sequences.
		"MAN GESTURING OK": [0x1F646, 0x200D, 0x2642, 0xFE0F],
		"WOMAN GESTURING OK": [0x1F646, 0x200D, 0x2640, 0xFE0F],
		// Emoji flag sequences: two regional indicator symbols.
		"UNITED STATES": [0x1F1FA, 0x1F1F8],
		"CANADA": [0x1F1E8, 0x1F1E6],
	]
}
