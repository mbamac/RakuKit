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

	/// Stretches of the source that are text announced on an earlier line
	/// (`q:to/END/`) and have been read already. The table is shared by a
	/// lexer and all its copies: a copy made before such text was found
	/// must not read it as program text either.
	final class TextRegions {
		/// For the offset of the line break that ends the announcing line,
		/// the offset of the line break that ends the closing line of the
		/// last text announced there (the end of the source without one).
		var ends: [Int: Int] = [:]
	}

	let textRegions = TextRegions()

	/// Where the text announced on the line that ends at `lineEnd` ends:
	/// the line break after its closing line, or `lineEnd` itself when
	/// the line has announced none so far.
	func textEnd(announcedAt lineEnd: Int) -> Int {
		return textRegions.ends[lineEnd] ?? lineEnd
	}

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
	///
	/// A backslash in front of whitespace or a comment is skipped with
	/// them: wherever whitespace may stand, hidden whitespace may stand
	/// too. Where whitespace may not stand, the caller asks
	/// ``skipHiddenWhitespace()`` instead.
	/// - Returns: True when the cursor moved.
	/// - Throws: ``SyntaxError`` for an embedded comment that is not closed
	///   or lacks its bracket, and for documentation blocks.
	@discardableResult
	public mutating func skipWhitespace() throws -> Bool {
		let start = position
		while position < scalars.count {
			let scalar = scalars[position]
			if let end = textRegions.ends[position], end > position {
				// The lines after this one are text that was read from the line itself.
				position = end
			} else if CharacterClass.isWhitespace(scalar) {
				position += 1
			} else if scalar == "#" {
				if peek(1) == "`" {
					// Only a bracket may follow: a line comment that starts
					// with this mark would hide a mistyped embedded one.
					guard let closer = Brackets.closer(for: peek(2)) else {
						throw SyntaxError(
							.custom(
								typeName: "X::Syntax::Comment::Embedded", fields: [],
								message: "Opening bracket required for #` comment"),
							at: position + 2, in: source)
					}
					try skipEmbeddedComment(opener: peek(2), closer: closer)
				} else {
					while position < scalars.count && !CharacterClass.isVerticalWhitespace(scalars[position]) {
						position += 1
					}
				}
			} else if scalar == "=" && CharacterClass.isIdentifierStart(peek(1)) && isFirstOnLine(position) {
				try skipDocumentation()
			} else if scalar == "\\" && hidesWhitespace(at: position) {
				// What the backslash hides is skipped by the next rounds.
				position += 1
			} else {
				break
			}
		}
		return position > start
	}

	/// True when the backslash at `index` hides whitespace: whitespace or
	/// a comment follows it directly.
	public func hidesWhitespace(at index: Int) -> Bool {
		guard scalar(at: index) == "\\", index + 1 < scalars.count else {
			return false
		}
		let next = scalars[index + 1]
		return CharacterClass.isWhitespace(next) || next == "#"
	}

	/// Skips whitespace hidden with a backslash, if the cursor is on such
	/// a backslash: the backslash and all whitespace and comments after it.
	///
	/// This is for the places where whitespace would change the meaning,
	/// such as between a term and what is applied to it: hidden whitespace
	/// changes nothing there.
	/// - Returns: True when the cursor moved.
	/// - Throws: As ``skipWhitespace()``.
	@discardableResult
	public mutating func skipHiddenWhitespace() throws -> Bool {
		guard hidesWhitespace(at: position) else {
			return false
		}
		return try skipWhitespace()
	}

	/// True when only space stands between the start of the line and `index`.
	private func isFirstOnLine(_ index: Int) -> Bool {
		var before = index - 1
		while before >= 0 && CharacterClass.isHorizontalWhitespace(scalars[before]) {
			before -= 1
		}
		return before < 0 || CharacterClass.isVerticalWhitespace(scalars[before])
	}

	// MARK: Documentation

	/// Skips documentation that starts with the `=` at the cursor, which is
	/// the first character on its line.
	///
	/// Three forms exist. `=begin NAME` runs to the line `=end NAME` with the
	/// same indentation. `=for NAME` and the short form `=NAME` run to the
	/// next empty line or the next line that starts a documentation block.
	/// `=finish` takes the rest of the source. What a block holds is not
	/// looked at: the program does not see it.
	private mutating func skipDocumentation() throws {
		let start = position
		let indentation = start - source.lineStart(at: start)
		position += 1
		let directive = scanIdentifier() ?? ""
		switch directive {
		case "begin":
			skipHorizontalWhitespace()
			let name = scanIdentifier() ?? ""
			skipHorizontalWhitespace()
			let restStart = position
			skipToLineEnd()
			// After the name only configuration may follow, which starts with a colon.
			if name.isEmpty || (position > restStart && scalars[restStart] != ":") {
				var marker = name
				let rest = Lexer.trimmed(source.text(in: restStart..<position))
				if !rest.isEmpty {
					marker += (marker.isEmpty ? "" : " ") + rest
				}
				throw documentationError(missing: "an '=end \(marker)'", isEnd: true, at: start)
			}
			while position < scalars.count {
				skipLineBreak()
				var index = position
				while CharacterClass.isHorizontalWhitespace(scalar(at: index)) {
					index += 1
				}
				if index - position == indentation && isEndMarker(at: index, name: name) {
					position = index
					skipToLineEnd()
					return
				}
				position = index
				skipToLineEnd()
			}
			throw documentationError(missing: "an '=end \(name)'", isEnd: true, at: start)
		case "end":
			skipHorizontalWhitespace()
			let name = scanIdentifier() ?? ""
			throw documentationError(missing: "a '=begin \(name)'", isEnd: false, at: start)
		case "finish":
			position = scalars.count
		default:
			skipToLineEnd()
			while position < scalars.count {
				var index = position
				// One line break, then the indentation of the next line.
				let lineBreak = scalars[index]
				index += 1
				if lineBreak == "\r" && scalar(at: index) == "\n" {
					index += 1
				}
				while CharacterClass.isHorizontalWhitespace(scalar(at: index)) {
					index += 1
				}
				let first = scalar(at: index)
				let isEmptyLine = index >= scalars.count || CharacterClass.isVerticalWhitespace(first)
				let startsBlock = first == "=" && CharacterClass.isIdentifierStart(scalar(at: index + 1))
				if isEmptyLine || startsBlock {
					return
				}
				position = index
				skipToLineEnd()
			}
		}
	}

	/// True when `=end NAME` and nothing else of weight stands at `index`.
	private func isEndMarker(at index: Int, name: String) -> Bool {
		var probe = self
		probe.position = index
		guard probe.matches("=end") else {
			return false
		}
		probe.position += 4
		guard CharacterClass.isHorizontalWhitespace(probe.peek()) else {
			return false
		}
		probe.skipHorizontalWhitespace()
		guard probe.scanIdentifier() == name else {
			return false
		}
		return probe.isAtEnd || CharacterClass.isWhitespace(probe.peek())
	}

	/// The error for a documentation block whose other end is missing.
	/// - Parameters:
	///   - missing: The marker that was expected, with its article.
	///   - isEnd: True when the missing marker is the one that ends a block.
	private func documentationError(missing: String, isEnd: Bool, at start: Int) -> SyntaxError {
		var text = "An error in RakuDoc syntax is suspected. Perhaps \(missing) marker was forgotten or was improperly nested? "
		if isEnd {
			text += "Or such a marker was absorbed by an unclosed '=begin ignore' marker? "
		}
		text += "Alternately, an infix '=' was seen where a term was expected."
		return SyntaxError(
			.custom(
				typeName: "X::Syntax::InfixInTermPosition",
				fields: [SyntaxError.Field("infix", .string("="))],
				message: SyntaxError.Kind.wrapped(text)),
			at: start + 1, in: source)
	}

	private mutating func skipHorizontalWhitespace() {
		while CharacterClass.isHorizontalWhitespace(peek()) {
			position += 1
		}
	}

	/// Moves the cursor to the character that ends the line, or to the end of the text.
	private mutating func skipToLineEnd() {
		while position < scalars.count && !CharacterClass.isVerticalWhitespace(scalars[position]) {
			position += 1
		}
	}

	/// Moves the cursor past one line break; a carriage return and a line feed together are one.
	private mutating func skipLineBreak() {
		guard position < scalars.count else {
			return
		}
		let lineBreak = scalars[position]
		position += 1
		if lineBreak == "\r" && peek() == "\n" {
			position += 1
		}
	}

	private static func trimmed(_ text: String) -> String {
		var scalars = Array(text.unicodeScalars)
		while let last = scalars.last, CharacterClass.isWhitespace(last) {
			scalars.removeLast()
		}
		var view = String.UnicodeScalarView()
		view.append(contentsOf: scalars)
		return String(view)
	}

	/// Skips a comment of the form `` #`( … ) ``. The opening bracket may be
	/// repeated; the comment then ends at the closing bracket repeated as
	/// often, and nested groups of the same length are balanced.
	/// Skips space within the line and embedded comments, and nothing
	/// else: a line break and a comment that runs to the end of the line
	/// are left. An embedded comment that is not closed is left as well;
	/// whoever reads on reports it.
	mutating func skipSpaceAndEmbeddedComments() {
		while position < scalars.count {
			if CharacterClass.isHorizontalWhitespace(scalars[position]) {
				position += 1
			} else if scalars[position] == "#", peek(1) == "`", let closer = Brackets.closer(for: peek(2)) {
				let start = position
				do {
					try skipEmbeddedComment(opener: peek(2), closer: closer)
				} catch {
					position = start
					return
				}
			} else {
				return
			}
		}
	}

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

	/// True when `scalar` stands at the cursor `length` times in a row.
	func run(of scalar: Unicode.Scalar, hasLength length: Int) -> Bool {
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
			if sigil == .scalar && twigil == nil && mark == "¢" {
				// The match in progress, which code inside a regex finds
				// in `$/`: the two are one variable here.
				position = nameStart + 1
				return Variable(sigil: sigil, name: "/", range: SourceRange(start, position))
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

		if first == "0" && peek(1) == "x", let literal = scanHexadecimalFloat() {
			return ScannedNumber(literal: .floating(literal), range: SourceRange(start, position), hasLeadingZero: false)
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
			// The minus sign U+2212 is a minus here as everywhere else.
			if signScalar == "+" || signScalar == "-" || signScalar == "\u{2212}" {
				if signScalar != "+" {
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

	/// Reads a floating-point number written in hexadecimal digits with a
	/// binary exponent, as in `0x1.8p+1`; the cursor is on the zero.
	///
	/// The exponent is what tells the form from a hexadecimal integer with
	/// a method call after it, so without one nothing is read.
	/// - Returns: The literal, or nil (with the cursor unmoved) when the
	///   text is not of that form.
	private mutating func scanHexadecimalFloat() -> FloatingLiteral? {
		let start = position
		position = start + 2
		let integerDigits = scanDigits(hexadecimal: true)
		var fractionDigits = ""
		if peek() == "." && CharacterClass.hexDigitValue(peek(1)) != nil {
			position += 1
			fractionDigits = scanDigits(hexadecimal: true)
		}
		var index = position
		let marker = scalar(at: index)
		var sign = "+"
		if marker == "p" || marker == "P" {
			index += 1
			let signScalar = scalar(at: index)
			if signScalar == "+" || signScalar == "-" {
				if signScalar == "-" {
					sign = "-"
				}
				index += 1
			}
		}
		guard marker == "p" || marker == "P", !(integerDigits.isEmpty && fractionDigits.isEmpty),
			CharacterClass.isDigit(scalar(at: index))
		else {
			position = start
			return nil
		}
		position = index
		let exponent = scanDigits(hexadecimal: false)
		let text = "0x" + (integerDigits.isEmpty ? "0" : integerDigits) + "." + (fractionDigits.isEmpty ? "0" : fractionDigits)
			+ "p" + sign + exponent
		return FloatingLiteral(text: text, value: Double(text) ?? .nan)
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
	/// - Parameters:
	///   - characterNamed: Finds the character a name in `\c[…]` stands for.
	///   - sequenceNamed: Finds the characters a name stands for that no
	///     single character carries, such as the name of a sequence; asked
	///     only when `characterNamed` does not know the name.
	/// - Returns: The text the sequence stands for.
	/// - Throws: ``SyntaxError`` for an unknown or malformed sequence.
	public mutating func scanBackslashSequence(
		characterNamed: (String) -> Unicode.Scalar? = UnicodeNames.scalar(named:),
		sequenceNamed: (String) -> String? = { _ in nil }
	) throws -> String {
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
		case "c": return try scanCharacterSpecification(characterNamed: characterNamed, sequenceNamed: sequenceNamed)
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

	/// Reads `\X…`, `\O…` or `\C…` of a regex: the forms of `\x`, `\o` and
	/// `\c` under an uppercase letter; the cursor is on the backslash.
	/// - Returns: The text the lowercase form stands for; the regex means
	///   every character but that one.
	mutating func scanNegatedCharacterEscape(
		characterNamed: (String) -> Unicode.Scalar? = UnicodeNames.scalar(named:)
	) throws -> String {
		let start = position
		let letter = scalar(at: position + 1)
		position += 2
		switch letter {
		case "X": return try scanCodePoints(hexadecimal: true, letter: "X", start: start)
		case "O": return try scanCodePoints(hexadecimal: false, letter: "O", start: start)
		default: return try scanCharacterSpecification(characterNamed: characterNamed, sequenceNamed: { _ in nil })
		}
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

	/// Reads what follows `\c`: a decimal number, a control character
	/// written as the character 64 places above it (`\cJ` is a line feed),
	/// or a bracketed list in which each item is a number or the name of a
	/// character.
	private mutating func scanCharacterSpecification(
		characterNamed: (String) -> Unicode.Scalar?,
		sequenceNamed: (String) -> String?
	) throws -> String {
		let afterLetter = position
		let first = peek()
		if CharacterClass.isDigit(first) {
			let digits = scanDigits(hexadecimal: false)
			return String(try character(numbered: digits, radix: 10))
		}
		if first.value >= 0x3F && first.value <= 0x5A, let control = Unicode.Scalar(first.value ^ 0x40) {
			position += 1
			return String(control)
		}
		guard first == "[" else {
			throw SyntaxError(.adHoc(payload: "Unrecognized \\c character"), at: afterLetter, in: source)
		}
		position += 1
		var result = String.UnicodeScalarView()
		while true {
			skipPlainWhitespace()
			let itemStart = position
			while position < scalars.count && peek() != "," && peek() != "]" {
				position += 1
			}
			var itemEnd = position
			while itemEnd > itemStart && CharacterClass.isWhitespace(scalars[itemEnd - 1]) {
				itemEnd -= 1
			}
			// An empty item, also after a comma at the end, and a list that never closes.
			if itemEnd == itemStart || position >= scalars.count {
				throw SyntaxError(.adHoc(payload: "Unrecognized \\c character"), at: afterLetter, in: source)
			}
			let item = source.text(in: itemStart..<itemEnd)
			if let number = Lexer.radixNumber(item) {
				result.append(try character(numbered: number.digits, radix: number.radix))
			} else if let scalar = characterNamed(item) {
				result.append(scalar)
			} else if let sequence = sequenceNamed(item) {
				result.append(contentsOf: sequence.unicodeScalars)
			} else {
				throw SyntaxError(.adHoc(payload: "Unrecognized character name [\(item)]"), at: itemEnd, in: source)
			}
			let separator = peek()
			position += 1
			if separator == "]" {
				return String(result)
			}
		}
	}

	/// Splits a number written in decimal digits or with a radix prefix
	/// (`0x`, `0o`, `0b`, `0d`) into its digits and its radix; nil for
	/// anything else.
	private static func radixNumber(_ text: String) -> (digits: String, radix: Int)? {
		var digits = Substring(text)
		var radix = 10
		let scalars = Array(text.unicodeScalars)
		if scalars.count > 2, scalars[0] == "0", let prefixed = Lexer.radix(forPrefix: scalars[1]) {
			radix = prefixed
			digits = digits.dropFirst(2)
		}
		if digits.isEmpty || UInt64(digits, radix: radix) == nil {
			return nil
		}
		return (String(digits), radix)
	}

	/// The character with a number, which must be a Unicode scalar value.
	private func character(numbered digits: String, radix: Int) throws -> Unicode.Scalar {
		let value = UInt64(digits, radix: radix) ?? UInt64.max
		if value <= 0x10FFFF, let scalar = Unicode.Scalar(UInt32(value)) {
			return scalar
		}
		// The error has the class of the one the character-from-number routine
		// raises when a program calls it, although it stops the compilation.
		let hexadecimal = String(value, radix: 16, uppercase: true)
		let message = "chr codepoint \(value) (0x\(hexadecimal)) is out of bounds"
		throw SyntaxError(
			.custom(typeName: "X::AdHoc", fields: [SyntaxError.Field("payload", .string(message))], message: message),
			at: position, in: source)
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
		return try character(numbered: digits, radix: hexadecimal ? 16 : 8)
	}
}
