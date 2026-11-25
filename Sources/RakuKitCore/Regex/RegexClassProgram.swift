// Character classes put together in a regex, and comparison of text with
// case or marks ignored.
//
// A class such as `<+alpha-[aeiou]>` is compiled to a table of 32-bit words
// held in a constant of bytes:
//
//   word 0     number of terms
//   per term   header: bit 0 set when the term is taken away, bit 1 set
//              when the term means the characters without the property,
//              bits 8 ... 15 the kind of the term
//              number of payload words
//              the payload
//
//   kind 0     pairs of words: the first and the last code point of a range.
//              A first word with bit 31 set names a built-in class in its
//              low byte; the second word is 1 for the complement.
//   kind 1     one word: a set of general categories, one bit each
//   kind 2     one word: the number of a binary property
//   kind 3     characters of several code points each: for every one its
//              length in words and its code points
//
// The terms are applied in order to a grapheme of the text: a term that is
// added puts the characters it holds into the class, a term that is taken
// away removes them. A class whose first term is taken away starts as all
// characters. A listed character or range holds a grapheme only as a whole,
// so `b` does not hold a `b` with a mark the two do not compose with; the
// built-in classes and the properties look at the first code point.

import Foundation

/// The binary Unicode properties a character class can name.
public enum RegexBinaryProperty: UInt32, CaseIterable, Sendable {
	case alphabetic, uppercase, lowercase, whitespace, math, hexDigit, asciiHexDigit, dash, ideographic, diacritic,
		extender, idStart, idContinue, xidStart, xidContinue, cased, caseIgnorable, quotationMark,
		terminalPunctuation, any

	/// The property a name stands for, or nil when the name is not known.
	/// Case, underscores and hyphens of the name do not count.
	public init?(name: String) {
		let folded = name.lowercased().filter { $0 != "_" && $0 != "-" }
		switch folded {
		case "alphabetic", "alpha": self = .alphabetic
		case "uppercase", "upper": self = .uppercase
		case "lowercase", "lower": self = .lowercase
		case "whitespace", "space", "wspace": self = .whitespace
		case "math": self = .math
		case "hexdigit", "hex": self = .hexDigit
		case "asciihexdigit", "ahex": self = .asciiHexDigit
		case "dash": self = .dash
		case "ideographic", "ideo": self = .ideographic
		case "diacritic", "dia": self = .diacritic
		case "extender", "ext": self = .extender
		case "idstart", "ids": self = .idStart
		case "idcontinue", "idc": self = .idContinue
		case "xidstart", "xids": self = .xidStart
		case "xidcontinue", "xidc": self = .xidContinue
		case "cased": self = .cased
		case "caseignorable", "ci": self = .caseIgnorable
		case "quotationmark", "qmark": self = .quotationMark
		case "terminalpunctuation", "term": self = .terminalPunctuation
		case "any": self = .any
		default: return nil
		}
	}

	func holds(_ scalar: Unicode.Scalar) -> Bool {
		let properties = scalar.properties
		switch self {
		case .alphabetic: return properties.isAlphabetic
		case .uppercase: return properties.isUppercase
		case .lowercase: return properties.isLowercase
		case .whitespace: return properties.isWhitespace
		case .math: return properties.isMath
		case .hexDigit: return properties.isHexDigit
		case .asciiHexDigit: return properties.isASCIIHexDigit
		case .dash: return properties.isDash
		case .ideographic: return properties.isIdeographic
		case .diacritic: return properties.isDiacritic
		case .extender: return properties.isExtender
		case .idStart: return properties.isIDStart
		case .idContinue: return properties.isIDContinue
		case .xidStart: return properties.isXIDStart
		case .xidContinue: return properties.isXIDContinue
		case .cased: return properties.isCased
		case .caseIgnorable: return properties.isCaseIgnorable
		case .quotationMark: return properties.isQuotationMark
		case .terminalPunctuation: return properties.isTerminalPunctuation
		case .any: return true
		}
	}
}

/// Builds the table of a character class.
public struct RegexClassProgram: Sendable {
	var words: [UInt32] = [0]

	/// Creates a class without terms; it holds no character.
	public init() {}

	mutating func addTerm(kind: UInt32, subtracted: Bool, negated: Bool, payload: [UInt32]) {
		words[0] += 1
		words.append((subtracted ? 1 : 0) | (negated ? 2 : 0) | (kind << 8))
		words.append(UInt32(payload.count))
		words.append(contentsOf: payload)
	}

	/// Adds a term of listed characters.
	///
	/// - Parameters:
	///   - subtracted: True when the characters are taken away from the class.
	///   - ranges: Ranges of code points, both ends included; a single
	///     character is a range of one.
	///   - builtins: Built-in classes that belong to the term, each with
	///     true for its complement.
	public mutating func addItems(
		subtracted: Bool, ranges: [(first: UInt32, last: UInt32)], builtins: [(code: RegexClassCode, negated: Bool)]
	) {
		var payload: [UInt32] = []
		for range in ranges {
			payload.append(range.first)
			payload.append(range.last)
		}
		for builtin in builtins {
			payload.append(0x8000_0000 | UInt32(builtin.code.rawValue))
			payload.append(builtin.negated ? 1 : 0)
		}
		addTerm(kind: 0, subtracted: subtracted, negated: false, payload: payload)
	}

	/// Adds a term of the characters in a set of general categories
	/// (``categoryMask(named:)``), or of the characters outside it.
	public mutating func addCategories(subtracted: Bool, negated: Bool, mask: UInt32) {
		addTerm(kind: 1, subtracted: subtracted, negated: negated, payload: [mask])
	}

	/// Adds a term of the characters that have a binary property, or of
	/// those that do not.
	public mutating func addProperty(subtracted: Bool, negated: Bool, _ property: RegexBinaryProperty) {
		addTerm(kind: 2, subtracted: subtracted, negated: negated, payload: [property.rawValue])
	}

	/// Adds a term of listed characters that are made of several code
	/// points each: a letter with marks no single code point stands for, a
	/// carriage return with a line feed. Such an entry holds a character
	/// of the text only as a whole.
	///
	/// - Parameters:
	///   - subtracted: True when the characters are taken away from the class.
	///   - sequences: The code points of every character, none of them 0.
	public mutating func addSequences(subtracted: Bool, _ sequences: [[UInt32]]) {
		var payload: [UInt32] = []
		for sequence in sequences {
			payload.append(UInt32(sequence.count))
			payload.append(contentsOf: sequence)
		}
		addTerm(kind: 3, subtracted: subtracted, negated: false, payload: payload)
	}

	/// The table as the bytes of a constant, for `rxCharClass`.
	public var bytes: [UInt8] {
		var result: [UInt8] = []
		result.reserveCapacity(words.count * 4)
		for word in words {
			withUnsafeBytes(of: word) { result.append(contentsOf: $0) }
		}
		return result
	}

	/// The set of general categories a name stands for: a short name such
	/// as `L` or `Lu`, or a long one such as `Letter` or `Uppercase_Letter`.
	/// Nil when the name is none of them.
	public static func categoryMask(named name: String) -> UInt32? {
		let folded = name.lowercased().filter { $0 != "_" && $0 != "-" }
		if let groups = categoryNames[folded] {
			var mask: UInt32 = 0
			for category in groups {
				mask |= 1 << categoryIndex(category)
			}
			return mask
		}
		return nil
	}

	static let letters: [Unicode.GeneralCategory] = [
		.uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
	]
	static let marks: [Unicode.GeneralCategory] = [.nonspacingMark, .spacingMark, .enclosingMark]
	static let numbers: [Unicode.GeneralCategory] = [.decimalNumber, .letterNumber, .otherNumber]
	static let punctuation: [Unicode.GeneralCategory] = [
		.connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
		.finalPunctuation, .otherPunctuation,
	]
	static let symbols: [Unicode.GeneralCategory] = [.mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol]
	static let separators: [Unicode.GeneralCategory] = [.spaceSeparator, .lineSeparator, .paragraphSeparator]
	static let others: [Unicode.GeneralCategory] = [.control, .format, .surrogate, .privateUse, .unassigned]

	static let categoryNames: [String: [Unicode.GeneralCategory]] = [
		"l": letters, "letter": letters,
		"lc": [.uppercaseLetter, .lowercaseLetter, .titlecaseLetter],
		"casedletter": [.uppercaseLetter, .lowercaseLetter, .titlecaseLetter],
		"lu": [.uppercaseLetter], "uppercaseletter": [.uppercaseLetter],
		"ll": [.lowercaseLetter], "lowercaseletter": [.lowercaseLetter],
		"lt": [.titlecaseLetter], "titlecaseletter": [.titlecaseLetter],
		"lm": [.modifierLetter], "modifierletter": [.modifierLetter],
		"lo": [.otherLetter], "otherletter": [.otherLetter],
		"m": marks, "mark": marks,
		"mn": [.nonspacingMark], "nonspacingmark": [.nonspacingMark],
		"mc": [.spacingMark], "spacingmark": [.spacingMark],
		"me": [.enclosingMark], "enclosingmark": [.enclosingMark],
		"n": numbers, "number": numbers,
		"nd": [.decimalNumber], "decimalnumber": [.decimalNumber],
		"nl": [.letterNumber], "letternumber": [.letterNumber],
		"no": [.otherNumber], "othernumber": [.otherNumber],
		"p": punctuation, "punctuation": punctuation,
		"pc": [.connectorPunctuation], "connectorpunctuation": [.connectorPunctuation],
		"pd": [.dashPunctuation], "dashpunctuation": [.dashPunctuation],
		"ps": [.openPunctuation], "openpunctuation": [.openPunctuation],
		"pe": [.closePunctuation], "closepunctuation": [.closePunctuation],
		"pi": [.initialPunctuation], "initialpunctuation": [.initialPunctuation],
		"pf": [.finalPunctuation], "finalpunctuation": [.finalPunctuation],
		"po": [.otherPunctuation], "otherpunctuation": [.otherPunctuation],
		"s": symbols, "symbol": symbols,
		"sm": [.mathSymbol], "mathsymbol": [.mathSymbol],
		"sc": [.currencySymbol], "currencysymbol": [.currencySymbol],
		"sk": [.modifierSymbol], "modifiersymbol": [.modifierSymbol],
		"so": [.otherSymbol], "othersymbol": [.otherSymbol],
		"z": separators, "separator": separators,
		"zs": [.spaceSeparator], "spaceseparator": [.spaceSeparator],
		"zl": [.lineSeparator], "lineseparator": [.lineSeparator],
		"zp": [.paragraphSeparator], "paragraphseparator": [.paragraphSeparator],
		"c": others, "other": others,
		"cc": [.control], "control": [.control],
		"cf": [.format], "format": [.format],
		"cs": [.surrogate], "surrogate": [.surrogate],
		"co": [.privateUse], "privateuse": [.privateUse],
		"cn": [.unassigned], "unassigned": [.unassigned],
	]

	// The bit a general category has in a set of categories.
	static func categoryIndex(_ category: Unicode.GeneralCategory) -> UInt32 {
		switch category {
		case .uppercaseLetter: return 0
		case .lowercaseLetter: return 1
		case .titlecaseLetter: return 2
		case .modifierLetter: return 3
		case .otherLetter: return 4
		case .nonspacingMark: return 5
		case .spacingMark: return 6
		case .enclosingMark: return 7
		case .decimalNumber: return 8
		case .letterNumber: return 9
		case .otherNumber: return 10
		case .connectorPunctuation: return 11
		case .dashPunctuation: return 12
		case .openPunctuation: return 13
		case .closePunctuation: return 14
		case .initialPunctuation: return 15
		case .finalPunctuation: return 16
		case .otherPunctuation: return 17
		case .mathSymbol: return 18
		case .currencySymbol: return 19
		case .modifierSymbol: return 20
		case .otherSymbol: return 21
		case .spaceSeparator: return 22
		case .lineSeparator: return 23
		case .paragraphSeparator: return 24
		case .control: return 25
		case .format: return 26
		case .surrogate: return 27
		case .privateUse: return 28
		case .unassigned: return 29
		@unknown default: return 29
		}
	}
}

extension RegexClasses {
	// The lowercase form of a scalar when that is one scalar, else the scalar.
	@inline(__always)
	static func lowercased(_ value: UInt32) -> UInt32 {
		if value < 0x80 {
			return value >= 0x41 && value <= 0x5A ? value + 0x20 : value
		}
		return mapped(value, upper: false)
	}

	// The uppercase form of a scalar when that is one scalar, else the scalar.
	@inline(__always)
	static func uppercased(_ value: UInt32) -> UInt32 {
		if value < 0x80 {
			return value >= 0x61 && value <= 0x7A ? value - 0x20 : value
		}
		return mapped(value, upper: true)
	}

	@inline(never)
	static func mapped(_ value: UInt32, upper: Bool) -> UInt32 {
		guard let scalar = Unicode.Scalar(value) else {
			return value
		}
		let mapping = upper ? scalar.properties.uppercaseMapping : scalar.properties.lowercaseMapping
		let scalars = mapping.unicodeScalars
		if scalars.count == 1, let first = scalars.first {
			return first.value
		}
		return value
	}

	// The letter a scalar is without its marks: the first scalar of its
	// canonical decomposition.
	@inline(__always)
	static func base(_ value: UInt32) -> UInt32 {
		if value < 0xC0 {
			return value
		}
		return decomposedBase(value)
	}

	@inline(never)
	static func decomposedBase(_ value: UInt32) -> UInt32 {
		guard let scalar = Unicode.Scalar(value) else {
			return value
		}
		return String(Character(scalar)).decomposedStringWithCanonicalMapping.unicodeScalars.first?.value ?? value
	}

	// True for a scalar that is a mark combined with the letter in front of it.
	@inline(__always)
	static func isMark(_ value: UInt32) -> Bool {
		if value < 0x300 {
			return false
		}
		guard let scalar = Unicode.Scalar(value) else {
			return false
		}
		switch scalar.properties.generalCategory {
		case .nonspacingMark, .spacingMark, .enclosingMark:
			return true
		default:
			return false
		}
	}

	// Reads the scalar that starts at a byte of valid UTF-8 and moves the
	// offset past it.
	@inline(__always)
	static func decode(_ bytes: UnsafePointer<UInt8>, _ offset: inout Int) -> UInt32 {
		let lead = UInt32(bytes[offset])
		if lead < 0x80 {
			offset += 1
			return lead
		}
		if lead < 0xE0 {
			let value = ((lead & 0x1F) << 6) | (UInt32(bytes[offset + 1]) & 0x3F)
			offset += 2
			return value
		}
		if lead < 0xF0 {
			let value = ((lead & 0x0F) << 12) | ((UInt32(bytes[offset + 1]) & 0x3F) << 6) | (UInt32(bytes[offset + 2]) & 0x3F)
			offset += 3
			return value
		}
		let value =
			((lead & 0x07) << 18) | ((UInt32(bytes[offset + 1]) & 0x3F) << 12) | ((UInt32(bytes[offset + 2]) & 0x3F) << 6)
			| (UInt32(bytes[offset + 3]) & 0x3F)
		offset += 4
		return value
	}

	// Compares the text from a position on with a literal, ignoring case,
	// marks or both. With case ignored both sides are compared as what
	// they fold to, so a ligature matches the letters it is made of; the
	// match still has to end where a character of the text ends.
	//
	// - Parameters:
	//   - literal: The bytes of the constant `rxLiteral` names.
	// - Returns: The position after the matched text, or -1.
	@inline(never)
	static func foldedEnd(
		_ text: MatchTargetView, at pos: Int, literal: UnsafeRawBufferPointer, ignoresCase: Bool, ignoresMarks: Bool
	) -> Int {
		guard let literalBase = literal.baseAddress else {
			return -1
		}
		let wanted = (literalBase + 4).assumingMemoryBound(to: UInt8.self)
		let wantedCount = literal.count - 4
		var wantedOffset = 0
		var offset = text.byteOffset(pos)
		// The grapheme the cursor is in, and where it ends.
		var grapheme = pos
		var boundary = grapheme < text.count ? text.byteOffset(grapheme + 1) : text.byteCount
		var mine = FoldBuffer()
		var theirs = FoldBuffer()
		while true {
			if theirs.isEmpty {
				var loaded = false
				while wantedOffset < wantedCount {
					let scalar = decode(wanted, &wantedOffset)
					if ignoresMarks && isMark(scalar) {
						continue
					}
					theirs.load(ignoresMarks ? base(scalar) : scalar, ignoresCase: ignoresCase)
					loaded = true
					break
				}
				if !loaded {
					break
				}
			}
			if mine.isEmpty {
				var loaded = false
				while offset < text.byteCount {
					let scalar = decode(text.bytes, &offset)
					if offset >= boundary {
						grapheme += 1
						boundary = grapheme < text.count ? text.byteOffset(grapheme + 1) : text.byteCount
					}
					if ignoresMarks && isMark(scalar) {
						continue
					}
					mine.load(ignoresMarks ? base(scalar) : scalar, ignoresCase: ignoresCase)
					loaded = true
					break
				}
				if !loaded {
					return -1
				}
			}
			if mine.next() != theirs.next() {
				return -1
			}
		}
		// The literal is used up. A letter of the text that folds to more
		// than the literal had left does not match in part.
		if !mine.isEmpty {
			return -1
		}
		if ignoresMarks {
			// The marks of the last letter belong to the match.
			while offset < text.byteCount && offset != text.byteOffset(grapheme) {
				var probe = offset
				if !isMark(decode(text.bytes, &probe)) {
					break
				}
				offset = probe
				if offset >= boundary {
					grapheme += 1
					boundary = grapheme < text.count ? text.byteOffset(grapheme + 1) : text.byteCount
				}
			}
		}
		// The match has to end where a character of the text ends.
		guard offset == text.byteOffset(grapheme) else {
			return -1
		}
		if foldedLiteralAdvancesByOwnLength {
			return min(pos + Int(literal.loadUnaligned(as: UInt32.self)), text.count)
		}
		return grapheme
	}

	// The code points a code point compares as when case is ignored: what
	// it becomes in uppercase and then in lowercase, which is one, two or
	// three code points.
	struct FoldBuffer {
		var first: UInt32 = 0
		var second: UInt32 = 0
		var third: UInt32 = 0
		var count = 0
		var index = 0

		@inline(__always)
		var isEmpty: Bool {
			index >= count
		}

		@inline(__always)
		mutating func next() -> UInt32 {
			let value = index == 0 ? first : (index == 1 ? second : third)
			index += 1
			return value
		}

		@inline(__always)
		mutating func load(_ value: UInt32, ignoresCase: Bool) {
			index = 0
			count = 1
			first = value
			if !ignoresCase {
				return
			}
			if value < 0x80 {
				if value >= 0x41 && value <= 0x5A {
					first = value + 0x20
				}
				return
			}
			loadFolded(value)
		}

		@inline(never)
		mutating func loadFolded(_ value: UInt32) {
			guard let scalar = Unicode.Scalar(value) else {
				return
			}
			var found = 0
			for folded in String(Character(scalar)).uppercased().lowercased().unicodeScalars {
				switch found {
				case 0: first = folded.value
				case 1: second = folded.value
				case 2: third = folded.value
				default: break
				}
				found += 1
			}
			count = max(1, min(found, 3))
		}
	}

	// Tells whether one term of a class table holds a scalar.
	//
	// - Parameter isWhole: True when the scalar is all of the grapheme, so
	//   that a listed character can hold it.
	@inline(__always)
	static func termHolds(
		_ words: UnsafePointer<UInt32>, kind: UInt32, count: Int, negated: Bool, _ value: UInt32, isWhole: Bool
	) -> Bool {
		switch kind {
		case 0:
			var index = 0
			while index + 1 < count {
				let first = words[index]
				let last = words[index + 1]
				index += 2
				if first & 0x8000_0000 != 0 {
					let code = RegexClassCode(rawValue: UInt8(truncatingIfNeeded: first)) ?? .any
					if contains(code, value) != (last != 0) {
						return true
					}
				} else if isWhole && value >= first && value <= last {
					return true
				}
			}
			return false
		case 3:
			return false
		case 1:
			guard let scalar = Unicode.Scalar(value) else {
				return negated
			}
			let bit: UInt32 = 1 << RegexClassProgram.categoryIndex(scalar.properties.generalCategory)
			return (words[0] & bit != 0) != negated
		default:
			guard let scalar = Unicode.Scalar(value), let property = RegexBinaryProperty(rawValue: words[0]) else {
				return negated
			}
			return property.holds(scalar) != negated
		}
	}

	// Tells whether a term of characters of several code points holds the
	// grapheme in the given bytes.
	static func sequencesHold(
		_ words: UnsafePointer<UInt32>, count: Int, _ bytes: UnsafePointer<UInt8>, _ byteCount: Int, ignoresCase: Bool
	) -> Bool {
		var index = 0
		while index < count {
			let length = Int(words[index])
			var offset = 0
			var member = 0
			var isEqual = true
			while member < length {
				if offset >= byteCount {
					isEqual = false
					break
				}
				var mine = decode(bytes, &offset)
				var theirs = words[index + 1 + member]
				if ignoresCase {
					mine = lowercased(mine)
					theirs = lowercased(theirs)
				}
				if mine != theirs {
					isEqual = false
					break
				}
				member += 1
			}
			if isEqual && offset == byteCount {
				return true
			}
			index += 1 + length
		}
		return false
	}

	// The number of bytes a scalar takes in UTF-8.
	@inline(__always)
	static func encodedLength(_ value: UInt32) -> Int {
		value < 0x80 ? 1 : (value < 0x800 ? 2 : (value < 0x1_0000 ? 3 : 4))
	}

	// Tells whether the class a table describes holds a grapheme.
	//
	// - Parameters:
	//   - program: The bytes of a constant made by `RegexClassProgram`.
	//   - bytes: The grapheme as UTF-8.
	//   - ignoresCase: True when a listed letter also stands for its other case.
	//   - ignoresMarks: True when the grapheme counts as its first letter
	//     without marks; the table was made from letters without marks then.
	@inline(never)
	static func programHolds(
		_ program: UnsafeRawBufferPointer, _ bytes: UnsafePointer<UInt8>, _ byteCount: Int, ignoresCase: Bool,
		ignoresMarks: Bool
	) -> Bool {
		guard let start = program.baseAddress, program.count >= 4, byteCount > 0 else {
			return false
		}
		var firstLength = 0
		let first = decode(bytes, &firstLength)
		let value = ignoresMarks ? base(first) : first
		let isWhole = ignoresMarks || firstLength == byteCount
		// The payload of a constant of bytes starts at a multiple of eight.
		let words = start.assumingMemoryBound(to: UInt32.self)
		let terms = Int(words[0])
		var index = 1
		var result = false
		var term = 0
		while term < terms {
			let header = words[index]
			let count = Int(words[index + 1])
			let payload = words + index + 2
			let kind = (header >> 8) & 0xFF
			let subtracted = header & 1 != 0
			let negated = header & 2 != 0
			if term == 0 && subtracted {
				result = true
			}
			var holds = termHolds(payload, kind: kind, count: count, negated: negated, value, isWhole: isWhole)
			if !holds && ignoresCase && kind == 0 {
				holds =
					termHolds(payload, kind: kind, count: count, negated: negated, lowercased(value), isWhole: isWhole)
					|| termHolds(payload, kind: kind, count: count, negated: negated, uppercased(value), isWhole: isWhole)
			}
			if !holds && kind == 3 && !isWhole {
				holds = sequencesHold(payload, count: count, bytes, byteCount, ignoresCase: ignoresCase)
			}
			if holds {
				result = !subtracted
			}
			index += 2 + count
			term += 1
		}
		return result
	}
}

extension RegexText {
	/// The characters of a text as a regex sees them: the text in
	/// normalization form C, split into graphemes, each as its code points.
	/// A letter and a mark written one after the other come out as one
	/// character.
	public static func graphemes(of text: String) -> [[UInt32]] {
		normalize(text).map { character in character.unicodeScalars.map { $0.value } }
	}

	/// The letter a code point is without its marks.
	public static func baseCodePoint(_ value: UInt32) -> UInt32 {
		RegexClasses.base(value)
	}

	/// True for a code point that is a mark combined with the letter in front of it.
	public static func isMark(_ value: UInt32) -> Bool {
		RegexClasses.isMark(value)
	}
}
