// The lexer: a cursor over the source with the lexical rules of the language.

/// An identifier found at the cursor, without consuming it.
public struct IdentifierToken: Equatable, Sendable {
	/// The identifier.
	public let text: String
	/// The scalar offset just past it.
	public let end: Int
}

/// A number literal as the lexer read it.
public struct ScannedNumber: Equatable, Sendable {
	/// The literal.
	public let literal: NumericLiteral
	/// The source covered by the literal.
	public let range: SourceRange
	/// True for a decimal integer written with a leading zero, which looks like an octal number of other languages.
	public let hasLeadingZero: Bool
}

/// The forms of a number literal.
public enum NumericLiteral: Equatable, Sendable {
	/// An integer in radix 2, 8, 10 or 16.
	case integer(IntegerLiteral)
	/// A number with a decimal point and no exponent.
	case decimal(DecimalLiteral)
	/// A number with an exponent.
	case floating(FloatingLiteral)
}

/// A cursor over a ``Source`` that reads the lexical elements of the language.
///
/// The meaning of a character depends on where the parser stands: `<` is a
/// comparison after a term and opens a quoted list before one, and a program
/// can add operators of its own. The lexer therefore offers one method per
/// kind of element, which the parser calls when that element may occur,
/// instead of cutting the whole text into tokens up front. Operator symbols
/// are matched against the operator table by the parser.
public struct Lexer {
	/// The source being read.
	public let source: Source

	/// The scalar offset of the cursor.
	public var position: Int

	let scalars: [Unicode.Scalar]

	/// Creates a lexer.
	/// - Parameters:
	///   - source: The source to read.
	///   - position: The scalar offset to start at.
	public init(source: Source, position: Int = 0) {
		self.source = source
		self.scalars = source.scalars
		self.position = position
	}

	// MARK: Cursor

	/// True when the cursor is past the last scalar.
	public var isAtEnd: Bool {
		return position >= scalars.count
	}

	/// The scalar `offset` places after the cursor, or U+0000 outside the text.
	public func peek(_ offset: Int = 0) -> Unicode.Scalar {
		return scalar(at: position + offset)
	}

	/// The scalar at an absolute offset, or U+0000 outside the text.
	public func scalar(at index: Int) -> Unicode.Scalar {
		if index >= 0 && index < scalars.count {
			return scalars[index]
		}
		return "\u{0}"
	}

	/// Moves the cursor forward, stopping at the end of the text.
	public mutating func advance(_ count: Int = 1) {
		position = min(position + count, scalars.count)
	}

	/// True when the text at the cursor starts with `text`.
	public func matches(_ text: String) -> Bool {
		var index = position
		for scalar in text.unicodeScalars {
			if index >= scalars.count || scalars[index] != scalar {
				return false
			}
			index += 1
		}
		return true
	}

	// MARK: Whitespace and comments

	/// Skips whitespace and comments.
	/// - Returns: True when the cursor moved.
	/// - Throws: ``SyntaxError`` for an embedded comment that is not closed and for documentation blocks.
	@discardableResult
	public mutating func skipWhitespace() throws -> Bool {
		let start = position
		while position < scalars.count {
			let scalar = scalars[position]
			if CharacterClass.isWhitespace(scalar) {
				position += 1
			} else if scalar == "#" {
				if peek(1) == "`", let closer = Lexer.closingBracket(for: peek(2)) {
					try skipEmbeddedComment(opener: peek(2), closer: closer)
				} else {
					while position < scalars.count && !CharacterClass.isVerticalWhitespace(scalars[position]) {
						position += 1
					}
				}
			} else if scalar == "=" && isAtLineStart && CharacterClass.isIdentifierStart(peek(1)) {
				throw SyntaxError(.notYetImplemented(feature: "Documentation blocks"), at: position, in: source)
			} else {
				break
			}
		}
		return position > start
	}

	private var isAtLineStart: Bool {
		return position == 0 || CharacterClass.isVerticalWhitespace(scalars[position - 1])
	}

	private static func closingBracket(for opener: Unicode.Scalar) -> Unicode.Scalar? {
		switch opener {
		case "(": return ")"
		case "[": return "]"
		case "{": return "}"
		case "<": return ">"
		case "«": return "»"
		default: return nil
		}
	}

	/// Skips a comment of the form `` #`( … ) ``. The opening bracket may be
	/// repeated; the comment then ends at the closing bracket repeated as
	/// often, and nested groups of the same length are balanced.
	private mutating func skipEmbeddedComment(opener: Unicode.Scalar, closer: Unicode.Scalar) throws {
		let start = position
		let line = source.line(at: start)
		position += 2
		var width = 0
		while peek() == opener {
			width += 1
			position += 1
		}
		var depth = 1
		while position < scalars.count {
			if run(of: closer, hasLength: width) {
				position += width
				depth -= 1
				if depth == 0 {
					return
				}
			} else if run(of: opener, hasLength: width) {
				position += width
				depth += 1
			} else {
				position += 1
			}
		}
		let goal = String(repeating: String(closer), count: width)
		throw SyntaxError(
			.failGoal(dba: "embedded comment", goal: "'\(goal)'", lineReal: line), at: position, in: source)
	}

	private func run(of scalar: Unicode.Scalar, hasLength length: Int) -> Bool {
		for offset in 0..<length where peek(offset) != scalar {
			return false
		}
		return true
	}

	// MARK: Identifiers

	/// The offset just past an identifier that starts at `start`, or nil when none starts there.
	///
	/// An identifier is a letter or underscore followed by word characters.
	/// A hyphen or an apostrophe continues it only when a letter or an
	/// underscore follows, so `a-b` is one identifier and `a-1` is a subtraction.
	func identifierEnd(from start: Int) -> Int? {
		guard CharacterClass.isIdentifierStart(scalar(at: start)) else {
			return nil
		}
		var index = start + 1
		while true {
			while CharacterClass.isWord(scalar(at: index)) {
				index += 1
			}
			let joiner = scalar(at: index)
			if (joiner == "-" || joiner == "'") && CharacterClass.isIdentifierStart(scalar(at: index + 1)) {
				index += 2
			} else {
				return index
			}
		}
	}

	/// The identifier at the cursor, without consuming it.
	public func peekIdentifier() -> IdentifierToken? {
		guard let end = identifierEnd(from: position) else {
			return nil
		}
		return IdentifierToken(text: source.text(in: position..<end), end: end)
	}

	/// Reads the identifier at the cursor.
	/// - Returns: The identifier, or nil when none starts at the cursor.
	public mutating func scanIdentifier() -> String? {
		guard let token = peekIdentifier() else {
			return nil
		}
		position = token.end
		return token.text
	}

	// MARK: Variables

	/// Reads a variable: a sigil, an optional twigil and a name, which may be package-qualified.
	///
	/// `$/` and `$!` are variables as well; their name is the punctuation
	/// character. An exclamation mark in front of a name is a twigil instead.
	/// - Returns: The variable, or nil (with the cursor unmoved) when the text at the cursor is not of that form.
	public mutating func scanVariable() -> Variable? {
		let start = position
		guard let sigil = Sigil(scalar: peek()) else {
			return nil
		}
		var nameStart = start + 1
		var twigil: Twigil? = nil
		// A twigil counts only in front of a name: `$!` alone is a variable of its own.
		if let candidate = Twigil(scalar: scalar(at: nameStart)), CharacterClass.isIdentifierStart(scalar(at: nameStart + 1)) {
			twigil = candidate
			nameStart += 1
		}
		guard var end = identifierEnd(from: nameStart) else {
			let mark = scalar(at: nameStart)
			if sigil == .scalar && twigil == nil && (mark == "/" || mark == "!") {
				position = nameStart + 1
				return Variable(sigil: sigil, name: String(mark), range: SourceRange(start, position))
			}
			return nil
		}
		while scalar(at: end) == ":" && scalar(at: end + 1) == ":", let next = identifierEnd(from: end + 2) {
			end = next
		}
		position = end
		return Variable(
			sigil: sigil, twigil: twigil, name: source.text(in: nameStart..<end), range: SourceRange(start, end))
	}

	// MARK: Numbers

	/// Reads a number literal.
	///
	/// Forms: decimal digits; `0x`, `0o`, `0b`, `0d` followed by digits of
	/// that radix; digits with a fraction after a point; any of the decimal
	/// forms with an exponent. Single underscores may separate digits.
	/// - Returns: The literal, or nil when no number starts at the cursor.
	/// - Throws: ``SyntaxError`` for a digit that does not belong to the radix.
	public mutating func scanNumber() throws -> ScannedNumber? {
		let start = position
		let first = peek()
		let startsWithDigit = CharacterClass.isDigit(first)
		guard startsWithDigit || (first == "." && CharacterClass.isDigit(peek(1))) else {
			return nil
		}

		if first == "0", let radix = Lexer.radix(forPrefix: peek(1)) {
			var digitsStart = start + 2
			if scalar(at: digitsStart) == "_" {
				digitsStart += 1
			}
			let hasDigit = radix == 16
				? CharacterClass.hexDigitValue(scalar(at: digitsStart)) != nil
				: CharacterClass.isDigit(scalar(at: digitsStart))
			if hasDigit {
				position = digitsStart
				let digits = scanDigits(hexadecimal: radix == 16)
				try validate(digits, radix: radix)
				let literal = IntegerLiteral(digits: Lexer.withoutLeadingZeros(digits), radix: radix)
				return ScannedNumber(literal: .integer(literal), range: SourceRange(start, position), hasLeadingZero: false)
			}
			// Otherwise the zero is a number of its own and the letter starts something else.
		}

		var integerDigits = "0"
		if startsWithDigit {
			integerDigits = scanDigits(hexadecimal: false)
		}
		var fractionDigits: String? = nil
		if peek() == "." && CharacterClass.isDigit(peek(1)) {
			position += 1
			fractionDigits = scanDigits(hexadecimal: false)
		}

		let marker = peek()
		if marker == "e" || marker == "E" {
			var index = position + 1
			var sign = ""
			let signScalar = scalar(at: index)
			if signScalar == "+" || signScalar == "-" {
				if signScalar == "-" {
					sign = "-"
				}
				index += 1
			}
			// Without a digit the letter is not an exponent: `1.e1` and `1e` leave it to the parser.
			if CharacterClass.isDigit(scalar(at: index)) {
				position = index
				let exponent = scanDigits(hexadecimal: false)
				var text = integerDigits
				if let fractionDigits {
					text += "." + fractionDigits
				}
				text += "e" + sign + exponent
				let literal = FloatingLiteral(text: text, value: Double(text) ?? .nan)
				return ScannedNumber(literal: .floating(literal), range: SourceRange(start, position), hasLeadingZero: false)
			}
		}

		if let fractionDigits {
			let literal = DecimalLiteral(
				integerDigits: Lexer.withoutLeadingZeros(integerDigits), fractionDigits: fractionDigits)
			return ScannedNumber(literal: .decimal(literal), range: SourceRange(start, position), hasLeadingZero: false)
		}

		// A zero followed by an underscore is taken as a separator, not as a leading zero.
		let hasLeadingZero = first == "0" && CharacterClass.isDigit(scalar(at: start + 1))
		let literal = IntegerLiteral(digits: Lexer.withoutLeadingZeros(integerDigits), radix: 10)
		return ScannedNumber(literal: .integer(literal), range: SourceRange(start, position), hasLeadingZero: hasLeadingZero)
	}

	private static func radix(forPrefix letter: Unicode.Scalar) -> Int? {
		switch letter {
		case "x": return 16
		case "o": return 8
		case "b": return 2
		case "d": return 10
		default: return nil
		}
	}

	private static let digitCharacters: [Character] = Array("0123456789abcdef")

	/// Reads a run of digits in which single underscores may separate digits.
	/// Without `hexadecimal`, every decimal digit is read, also one that is
	/// too large for the radix in use; the caller validates.
	/// - Returns: The digits as ASCII, lowercase, without the underscores.
	private mutating func scanDigits(hexadecimal: Bool) -> String {
		var digits = ""
		while true {
			if let value = digitValue(at: position, hexadecimal: hexadecimal) {
				digits.append(Lexer.digitCharacters[value])
				position += 1
			} else if peek() == "_" && digitValue(at: position + 1, hexadecimal: hexadecimal) != nil {
				position += 1
			} else {
				return digits
			}
		}
	}

	private func digitValue(at index: Int, hexadecimal: Bool) -> Int? {
		let candidate = scalar(at: index)
		return hexadecimal ? CharacterClass.hexDigitValue(candidate) : CharacterClass.decimalDigitValue(candidate)
	}

	private func validate(_ digits: String, radix: Int) throws {
		if radix >= 10 {
			return
		}
		for digit in digits.unicodeScalars where Int(digit.value) - 0x30 >= radix {
			throw SyntaxError(.adHoc(payload: "'\(digits)' is not a valid number"), at: position, in: source)
		}
	}

	private static func withoutLeadingZeros(_ digits: String) -> String {
		let trimmed = digits.drop { $0 == "0" }
		return trimmed.isEmpty ? "0" : String(trimmed)
	}

	// MARK: Escape sequences

	/// Reads one backslash sequence of an interpolating string; the cursor is on the backslash.
	/// - Returns: The text the sequence stands for.
	/// - Throws: ``SyntaxError`` for an unknown or malformed sequence.
	public mutating func scanBackslashSequence() throws -> String {
		let start = position
		position += 1
		if isAtEnd {
			// The caller reports the string that never ends.
			return "\\"
		}
		let letter = peek()
		position += 1
		switch letter {
		case "n": return "\n"
		case "t": return "\t"
		case "r": return "\r"
		case "a": return "\u{07}"
		case "b": return "\u{08}"
		case "e": return "\u{1B}"
		case "f": return "\u{0C}"
		case "x": return try scanCodePoints(hexadecimal: true, letter: "x", start: start)
		case "o": return try scanCodePoints(hexadecimal: false, letter: "o", start: start)
		case "c":
			throw SyntaxError(.notYetImplemented(feature: "The \\c escape sequence"), at: start, in: source)
		case "0":
			return "\u{00}"
		default:
			break
		}
		if CharacterClass.isDigit(letter) {
			// A backslash and a number is how other languages refer to a capture.
			position -= 1
			let digits = scanDigits(hexadecimal: false)
			let suggestion = Int(digits).map { "$\($0 - 1)" }
			throw SyntaxError(.unrecognizedBackslash(sequence: digits, suggestion: suggestion), at: start + 1, in: source)
		}
		if CharacterClass.isWord(letter) {
			throw SyntaxError(.unrecognizedBackslash(sequence: String(letter), suggestion: nil), at: start + 1, in: source)
		}
		// Any other character stands for itself.
		return String(letter)
	}

	/// Reads the code points after `\x` or `\o`: either digits, as many as
	/// follow, or a bracketed list of numbers separated by commas.
	private mutating func scanCodePoints(hexadecimal: Bool, letter: String, start: Int) throws -> String {
		var result = String.UnicodeScalarView()
		if peek() == "[" {
			let line = source.line(at: position)
			let dba = hexadecimal ? "hex character" : "octal character"
			position += 1
			while true {
				skipPlainWhitespace()
				let digits = scanDigits(hexadecimal: hexadecimal)
				if digits.isEmpty {
					if result.isEmpty && peek() == "]" {
						throw SyntaxError(.unrecognizedBackslash(sequence: letter, suggestion: nil), at: start + 1, in: source)
					}
					throw SyntaxError(.failGoal(dba: dba, goal: "']'", lineReal: line), at: position, in: source)
				}
				let character = try codePoint(digits, hexadecimal: hexadecimal)
				result.append(character)
				skipPlainWhitespace()
				if peek() == "," {
					position += 1
				} else if peek() == "]" {
					position += 1
					break
				} else {
					throw SyntaxError(.failGoal(dba: dba, goal: "']'", lineReal: line), at: position, in: source)
				}
			}
		} else {
			let digits = scanDigits(hexadecimal: hexadecimal)
			if digits.isEmpty {
				throw SyntaxError(.unrecognizedBackslash(sequence: letter, suggestion: nil), at: start + 1, in: source)
			}
			let character = try codePoint(digits, hexadecimal: hexadecimal)
			result.append(character)
		}
		return String(result)
	}

	private mutating func skipPlainWhitespace() {
		while CharacterClass.isWhitespace(peek()) {
			position += 1
		}
	}

	private func codePoint(_ digits: String, hexadecimal: Bool) throws -> Unicode.Scalar {
		if !hexadecimal {
			try validate(digits, radix: 8)
		}
		guard let value = UInt32(digits, radix: hexadecimal ? 16 : 8), let scalar = Unicode.Scalar(value) else {
			throw SyntaxError(
				.adHoc(payload: "'\(digits)' is not the number of a Unicode character"), at: position, in: source)
		}
		return scalar
	}
}
