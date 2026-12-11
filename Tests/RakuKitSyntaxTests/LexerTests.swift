// Tests of the lexer: number literals, identifiers, variables, whitespace and
// comments, and backslash sequences. Strings and interpolation are read by
// the parser and are tested with it.

import RakuKitSyntax
import Testing

// MARK: - Helpers

private func scanNumber(_ text: String) throws -> (number: ScannedNumber?, position: Int) {
	var lexer = Lexer(source: Source(text))
	let number = try lexer.scanNumber()
	return (number, lexer.position)
}

/// The error a throwing lexer step raises, or nil when it does not throw.
private func syntaxError(_ body: () throws -> Void) -> SyntaxError? {
	do {
		try body()
		return nil
	} catch let error as SyntaxError {
		return error
	} catch {
		Issue.record("expected a SyntaxError, got \(error)")
		return nil
	}
}

/// Reads one backslash sequence from the start of `text`.
private func scanEscape(_ text: String) throws -> (text: String, position: Int) {
	var lexer = Lexer(source: Source(text))
	let result = try lexer.scanBackslashSequence()
	return (result, lexer.position)
}

// MARK: - Numbers

struct IntegerCase: Sendable, CustomTestStringConvertible {
	let text: String
	let digits: String
	let radix: Int
	let value: Int?
	var testDescription: String {
		return text
	}
}

@Suite("Lexer: integer literals")
struct IntegerLiteralTests {
	static let cases: [IntegerCase] = [
		IntegerCase(text: "0", digits: "0", radix: 10, value: 0),
		IntegerCase(text: "7", digits: "7", radix: 10, value: 7),
		IntegerCase(text: "1234567", digits: "1234567", radix: 10, value: 1_234_567),
		IntegerCase(text: "0x1F", digits: "1f", radix: 16, value: 31),
		IntegerCase(text: "0xff", digits: "ff", radix: 16, value: 255),
		IntegerCase(text: "0x6", digits: "6", radix: 16, value: 6),
		IntegerCase(text: "0b111", digits: "111", radix: 2, value: 7),
		IntegerCase(text: "0b0001_0001", digits: "10001", radix: 2, value: 17),
		IntegerCase(text: "0o10", digits: "10", radix: 8, value: 8),
		IntegerCase(text: "0o17", digits: "17", radix: 8, value: 15),
		IntegerCase(text: "0d9", digits: "9", radix: 10, value: 9),
		IntegerCase(text: "0d16", digits: "16", radix: 10, value: 16),
		// One underscore may follow the radix prefix and separate digits.
		IntegerCase(text: "0x_f", digits: "f", radix: 16, value: 15),
		IntegerCase(text: "0x_ff", digits: "ff", radix: 16, value: 255),
		IntegerCase(text: "0x0000_000f", digits: "f", radix: 16, value: 15),
		IntegerCase(text: "0x1_f", digits: "1f", radix: 16, value: 31),
		IntegerCase(text: "1_000", digits: "1000", radix: 10, value: 1000),
		IntegerCase(text: "1_0_0", digits: "100", radix: 10, value: 100),
		// A zero followed by an underscore is a separator, not a leading zero.
		IntegerCase(text: "0_0_1_4", digits: "14", radix: 10, value: 14),
		// Limits of a machine integer.
		IntegerCase(text: "9223372036854775807", digits: "9223372036854775807", radix: 10, value: Int.max),
		IntegerCase(text: "9223372036854775808", digits: "9223372036854775808", radix: 10, value: nil),
		IntegerCase(text: "99999999999999999999999999", digits: "99999999999999999999999999", radix: 10, value: nil),
		IntegerCase(text: "0x7fffffffffffffff", digits: "7fffffffffffffff", radix: 16, value: Int.max),
		IntegerCase(text: "0xffffffffffffffff", digits: "ffffffffffffffff", radix: 16, value: nil),
		IntegerCase(text: "0b" + String(repeating: "1", count: 64), digits: String(repeating: "1", count: 64), radix: 2, value: nil),
		IntegerCase(text: "0b" + String(repeating: "1", count: 63), digits: String(repeating: "1", count: 63), radix: 2, value: Int.max),
	]

	@Test("integer literals give their digits, radix and value", arguments: IntegerLiteralTests.cases)
	func integers(_ testCase: IntegerCase) throws {
		let (scanned, position) = try scanNumber(testCase.text)
		let number = try #require(scanned)
		guard case .integer(let literal) = number.literal else {
			Issue.record("expected an integer literal for \(testCase.text)")
			return
		}
		#expect(literal.digits == testCase.digits)
		#expect(literal.radix == testCase.radix)
		#expect(literal.value == testCase.value)
		#expect(position == testCase.text.unicodeScalars.count)
		#expect(number.range == SourceRange(0, testCase.text.unicodeScalars.count))
		#expect(!number.hasLeadingZero)
	}

	@Test("an integer that does not fit a machine integer keeps all its digits")
	func overflowKeepsDigits() throws {
		let (scanned, _) = try scanNumber("123456789012345678901234567890")
		let number = try #require(scanned)
		guard case .integer(let literal) = number.literal else {
			Issue.record("expected an integer literal")
			return
		}
		#expect(literal.value == nil)
		#expect(literal.digits == "123456789012345678901234567890")
	}

	@Test("a leading zero is noted and does not change the value")
	func leadingZero() throws {
		let (scanned, _) = try scanNumber("010")
		let number = try #require(scanned)
		#expect(number.hasLeadingZero)
		guard case .integer(let literal) = number.literal else {
			Issue.record("expected an integer literal")
			return
		}
		#expect(literal.digits == "10")
		#expect(literal.radix == 10)
		#expect(literal.value == 10)
	}

	@Test("a lone zero and a zero with an underscore have no leading zero", arguments: ["0", "0_1", "0_0_1_4"])
	func noLeadingZero(text: String) throws {
		let (scanned, _) = try scanNumber(text)
		let number = try #require(scanned)
		#expect(number.hasLeadingZero == false)
	}

	@Test("a number stops before a doubled underscore and before a trailing one", arguments: [
		("1__0", 1), ("1_", 1), ("0b1_", 3), ("0x1__f", 3), ("1_000_", 5), ("0x1_", 3),
	])
	func underscoreEndsNumber(text: String, end: Int) throws {
		let (scanned, position) = try scanNumber(text)
		#expect(scanned != nil)
		#expect(position == end)
	}

	@Test("a capital radix letter is no radix prefix: the number is the zero")
	func capitalRadixLetter() throws {
		let (scanned, position) = try scanNumber("0X11")
		let number = try #require(scanned)
		#expect(number.range == SourceRange(0, 1))
		#expect(position == 1)
	}

	@Test("a radix prefix without a digit leaves the letter alone", arguments: ["0x", "0xg", "0o", "0b_"])
	func radixPrefixWithoutDigits(text: String) throws {
		let (scanned, position) = try scanNumber(text)
		let number = try #require(scanned)
		guard case .integer(let literal) = number.literal else {
			Issue.record("expected an integer literal")
			return
		}
		#expect(literal.digits == "0")
		#expect(position == 1)
	}

	@Test("a decimal digit after a binary prefix is read and found invalid")
	func decimalDigitAfterBinaryPrefix() {
		let error = syntaxError { _ = try scanNumber("0b2") }
		#expect(error?.kind == .adHoc(payload: "'2' is not a valid number"))
	}

	@Test("a digit outside the radix is an error naming the digits", arguments: [
		("0b12", "'12' is not a valid number"),
		("0b102", "'102' is not a valid number"),
		("0o18", "'18' is not a valid number"),
		("0o8", "'8' is not a valid number"),
		("0o19", "'19' is not a valid number"),
	])
	func invalidDigit(text: String, payload: String) {
		let error = syntaxError { _ = try scanNumber(text) }
		#expect(error?.kind == .adHoc(payload: payload))
		#expect(error?.typeName == "X::Comp::AdHoc")
	}

	@Test("a letter after a number with the decimal prefix ends the number there", arguments: [
		("0d1f", 3), ("0d12x", 4),
	])
	func hexLettersAfterDecimalPrefix(text: String, end: Int) throws {
		let (scanned, position) = try scanNumber(text)
		#expect(scanned != nil)
		#expect(position == end)
	}

	@Test("text that is not a number gives nil and leaves the cursor", arguments: ["abc", "", ".", ".x", "-1", " 1", "_1"])
	func notANumber(text: String) throws {
		let (scanned, position) = try scanNumber(text)
		#expect(scanned == nil)
		#expect(position == 0)
	}

	@Test("a dot without a digit after an integer is not part of the number", arguments: ["1.e1", "1.x", "1..2", "5."])
	func dotAfterInteger(text: String) throws {
		let (scanned, position) = try scanNumber(text)
		let number = try #require(scanned)
		#expect(position == 1)
		guard case .integer(let literal) = number.literal else {
			Issue.record("expected an integer literal for \(text)")
			return
		}
		#expect(literal.digits == String(text.prefix(1)))
	}
}

struct DecimalCase: Sendable, CustomTestStringConvertible {
	let text: String
	let integerDigits: String
	let fractionDigits: String
	var testDescription: String {
		return text
	}
}

struct FloatingCase: Sendable, CustomTestStringConvertible {
	let text: String
	let normalized: String
	let value: Double
	var testDescription: String {
		return text
	}
}

@Suite("Lexer: decimal and floating-point literals")
struct DecimalLiteralTests {
	static let decimalCases: [DecimalCase] = [
		DecimalCase(text: "1.5", integerDigits: "1", fractionDigits: "5"),
		DecimalCase(text: "1.0", integerDigits: "1", fractionDigits: "0"),
		DecimalCase(text: "0.25", integerDigits: "0", fractionDigits: "25"),
		DecimalCase(text: ".5", integerDigits: "0", fractionDigits: "5"),
		DecimalCase(text: "1_0.5", integerDigits: "10", fractionDigits: "5"),
		DecimalCase(text: "1_000.000_1", integerDigits: "1000", fractionDigits: "0001"),
		DecimalCase(text: "3.1_4", integerDigits: "3", fractionDigits: "14"),
		DecimalCase(text: "12.3450", integerDigits: "12", fractionDigits: "3450"),
	]

	static let floatCases: [FloatingCase] = [
		FloatingCase(text: "1e3", normalized: "1e3", value: 1000),
		FloatingCase(text: "1e0", normalized: "1e0", value: 1),
		FloatingCase(text: "1e1_0", normalized: "1e10", value: 1e10),
		FloatingCase(text: "1.5e-2", normalized: "1.5e-2", value: 0.015),
		FloatingCase(text: "2e+3", normalized: "2e3", value: 2000),
		FloatingCase(text: "1e-4", normalized: "1e-4", value: 0.0001),
		FloatingCase(text: ".5e1", normalized: "0.5e1", value: 5),
		FloatingCase(text: "1e400", normalized: "1e400", value: .infinity),
		// The typographic minus sign is a minus in the exponent too.
		FloatingCase(text: "1e\u{2212}2", normalized: "1e-2", value: 0.01),
		FloatingCase(text: "5E\u{2212}1", normalized: "5e-1", value: 0.5),
		FloatingCase(text: "1.5e\u{2212}2", normalized: "1.5e-2", value: 0.015),
	]

	@Test("a number with a point and no exponent is a decimal", arguments: DecimalLiteralTests.decimalCases)
	func decimals(_ testCase: DecimalCase) throws {
		let (scanned, position) = try scanNumber(testCase.text)
		let number = try #require(scanned)
		guard case .decimal(let literal) = number.literal else {
			Issue.record("expected a decimal literal for \(testCase.text)")
			return
		}
		#expect(literal.integerDigits == testCase.integerDigits)
		#expect(literal.fractionDigits == testCase.fractionDigits)
		#expect(position == testCase.text.unicodeScalars.count)
	}

	@Test("a number with an exponent is a floating-point literal", arguments: DecimalLiteralTests.floatCases)
	func floats(_ testCase: FloatingCase) throws {
		let (scanned, position) = try scanNumber(testCase.text)
		let number = try #require(scanned)
		guard case .floating(let literal) = number.literal else {
			Issue.record("expected a floating-point literal for \(testCase.text)")
			return
		}
		#expect(literal.text == testCase.normalized)
		#expect(literal.value == testCase.value)
		#expect(position == testCase.text.unicodeScalars.count)
	}

	@Test("an exponent letter without digits is left alone", arguments: [
		("1e", 1), ("1e+", 1), ("1.5e", 3), ("1ex", 1),
	])
	func exponentWithoutDigits(text: String, end: Int) throws {
		let (scanned, position) = try scanNumber(text)
		let number = try #require(scanned)
		if case .floating = number.literal {
			Issue.record("\(text) must not be read as a floating-point literal")
		}
		#expect(position == end)
	}
}

// MARK: - Identifiers

@Suite("Lexer: identifiers")
struct IdentifierTests {
	private static let cases: [(text: String, identifier: String?)] = [
		("foo", "foo"),
		("foo bar", "foo"),
		("foo_bar9", "foo_bar9"),
		("_x9", "_x9"),
		("foo-bar baz", "foo-bar"),
		("foo-bar-baz", "foo-bar-baz"),
		("foo-1", "foo"),
		("foo-", "foo"),
		("foo--bar", "foo"),
		("foo-_bar", "foo-_bar"),
		("don't", "don't"),
		("don'1", "don"),
		("foo'", "foo"),
		("naïve x", "naïve"),
		("Ünïcödé", "Ünïcödé"),
		("9a", nil),
		("-a", nil),
		("", nil),
		(" a", nil),
		("$a", nil),
	]

	@Test("an identifier is a word that may contain a hyphen or apostrophe before a letter")
	func scanning() {
		for (text, expected) in Self.cases {
			var lexer = Lexer(source: Source(text))
			let identifier = lexer.scanIdentifier()
			#expect(identifier == expected, "scanning \(text.debugDescription)")
			if let expected {
				#expect(lexer.position == expected.unicodeScalars.count, "position after \(text.debugDescription)")
			} else {
				#expect(lexer.position == 0, "position after \(text.debugDescription)")
			}
		}
	}

	@Test("peeking reports the identifier and its end without moving")
	func peeking() throws {
		let lexer = Lexer(source: Source("foo-bar baz"))
		let token = try #require(lexer.peekIdentifier())
		#expect(token.text == "foo-bar")
		#expect(token.end == 7)
		#expect(lexer.position == 0)
		#expect(Lexer(source: Source("9")).peekIdentifier() == nil)
	}

	@Test("an identifier is read from the cursor, not from the start of the text")
	func scanningFromOffset() {
		var lexer = Lexer(source: Source("a-b c-d"), position: 4)
		let identifier = lexer.scanIdentifier()
		#expect(identifier == "c-d")
		#expect(lexer.position == 7)
		#expect(lexer.isAtEnd)
	}
}

// MARK: - Variables

struct VariableCase: Sendable, CustomTestStringConvertible {
	let text: String
	let sigil: Sigil
	let twigil: Twigil?
	let name: String
	let end: Int
	var testDescription: String {
		return text
	}
}

@Suite("Lexer: variables")
struct VariableTests {
	static let cases: [VariableCase] = [
		VariableCase(text: "$x", sigil: .scalar, twigil: nil, name: "x", end: 2),
		VariableCase(text: "$x + 1", sigil: .scalar, twigil: nil, name: "x", end: 2),
		VariableCase(text: "$foo-bar", sigil: .scalar, twigil: nil, name: "foo-bar", end: 8),
		VariableCase(text: "$foo-1", sigil: .scalar, twigil: nil, name: "foo", end: 4),
		VariableCase(text: "$_", sigil: .scalar, twigil: nil, name: "_", end: 2),
		VariableCase(text: "$x.y", sigil: .scalar, twigil: nil, name: "x", end: 2),
		VariableCase(text: "@a", sigil: .array, twigil: nil, name: "a", end: 2),
		VariableCase(text: "%h", sigil: .hash, twigil: nil, name: "h", end: 2),
		VariableCase(text: "&f", sigil: .code, twigil: nil, name: "f", end: 2),
		VariableCase(text: "$*OUT", sigil: .scalar, twigil: .dynamic, name: "OUT", end: 5),
		VariableCase(text: "$!attr", sigil: .scalar, twigil: .attribute, name: "attr", end: 6),
		VariableCase(text: "$.acc", sigil: .scalar, twigil: .accessor, name: "acc", end: 5),
		VariableCase(text: "$a::b", sigil: .scalar, twigil: nil, name: "a::b", end: 5),
		VariableCase(text: "$a::b::c d", sigil: .scalar, twigil: nil, name: "a::b::c", end: 8),
		VariableCase(text: "$a:b", sigil: .scalar, twigil: nil, name: "a", end: 2),
		// A hyphen or an apostrophe continues the name only in front of a letter or an underscore.
		VariableCase(text: "$x'y'z", sigil: .scalar, twigil: nil, name: "x'y'z", end: 6),
		VariableCase(text: "$don't", sigil: .scalar, twigil: nil, name: "don't", end: 6),
		VariableCase(text: "$x-_y", sigil: .scalar, twigil: nil, name: "x-_y", end: 5),
		VariableCase(text: "$a1-b2", sigil: .scalar, twigil: nil, name: "a1-b2", end: 6),
		VariableCase(text: "$é-ü", sigil: .scalar, twigil: nil, name: "é-ü", end: 4),
		VariableCase(text: "$a-1", sigil: .scalar, twigil: nil, name: "a", end: 2),
		VariableCase(text: "$a-1-1", sigil: .scalar, twigil: nil, name: "a", end: 2),
		VariableCase(text: "$x'", sigil: .scalar, twigil: nil, name: "x", end: 2),
		VariableCase(text: "$x-", sigil: .scalar, twigil: nil, name: "x", end: 2),
		VariableCase(text: "$x'1", sigil: .scalar, twigil: nil, name: "x", end: 2),
	]

	@Test("a variable has a sigil, an optional twigil and a name", arguments: VariableTests.cases)
	func scanning(_ testCase: VariableCase) throws {
		var lexer = Lexer(source: Source(testCase.text))
		// Scanning mutates the lexer, which the macro's closure cannot do.
		let scanned = lexer.scanVariable()
		let variable = try #require(scanned)
		#expect(variable.sigil == testCase.sigil)
		#expect(variable.twigil == testCase.twigil)
		#expect(variable.name == testCase.name)
		#expect(variable.range == SourceRange(0, testCase.end))
		#expect(lexer.position == testCase.end)
	}

	@Test("the text of a variable is its sigil, twigil and name")
	func variableText() throws {
		var lexer = Lexer(source: Source("$*OUT @a"))
		let scannedDynamic = lexer.scanVariable()
		let dynamic = try #require(scannedDynamic)
		#expect(dynamic.text == "$*OUT")
		lexer.advance()
		let scannedArray = lexer.scanVariable()
		let array = try #require(scannedArray)
		#expect(array.text == "@a")
	}

	@Test("text that is no variable gives nil and leaves the cursor", arguments: ["$", "$ x", "$1", "$*", "x", "", "@", "$-x"])
	func notAVariable(text: String) {
		var lexer = Lexer(source: Source(text))
		let variable = lexer.scanVariable()
		#expect(variable == nil)
		#expect(lexer.position == 0)
	}

	@Test("the exception variable and the match variable are scanned like any other variable", arguments: [
		("$!", "$!", 2), ("$/", "$/", 2), ("$! eq 1", "$!", 2), ("$/;", "$/", 2),
	])
	func punctuationVariables(text: String, variable: String, end: Int) throws {
		var lexer = Lexer(source: Source(text))
		let scanned = lexer.scanVariable()
		let found = try #require(scanned)
		#expect(found.text == variable)
		#expect(found.sigil == .scalar)
		#expect(lexer.position == end)
	}
}

// MARK: - Whitespace and comments

@Suite("Lexer: whitespace and comments")
struct WhitespaceTests {
	@Test("spaces, tabs and line ends are skipped and reported")
	func skipsWhitespace() throws {
		var lexer = Lexer(source: Source(" \t\r\n \n x"))
		let moved1 = try lexer.skipWhitespace()
		#expect(moved1)
		#expect(lexer.peek() == "x")
		#expect(lexer.position == 7)
	}

	@Test("skipping nothing reports that the cursor did not move")
	func nothingToSkip() throws {
		var lexer = Lexer(source: Source("x y"))
		let moved2 = try lexer.skipWhitespace()
		#expect(moved2 == false)
		#expect(lexer.position == 0)
		var atEnd = Lexer(source: Source(""))
		let moved3 = try atEnd.skipWhitespace()
		#expect(moved3 == false)
	}

	@Test("a comment runs to the end of its line")
	func lineComment() throws {
		var lexer = Lexer(source: Source("# a comment\nx"))
		let moved4 = try lexer.skipWhitespace()
		#expect(moved4)
		#expect(lexer.peek() == "x")
		#expect(lexer.position == 12)
	}

	@Test("a comment on the last line ends at the end of the text")
	func lineCommentAtEnd() throws {
		var lexer = Lexer(source: Source("  # to the end"))
		let moved5 = try lexer.skipWhitespace()
		#expect(moved5)
		#expect(lexer.isAtEnd)
	}

	@Test("several comments and blank lines are skipped in one go")
	func severalComments() throws {
		var lexer = Lexer(source: Source("# one\n\n  # two\r\n#three\nx"))
		let moved6 = try lexer.skipWhitespace()
		#expect(moved6)
		#expect(lexer.peek() == "x")
	}

	@Test("a comment after a word starts at the hash")
	func commentStartsAtTheHash() throws {
		var lexer = Lexer(source: Source("x # y"))
		let moved7 = try lexer.skipWhitespace()
		#expect(moved7 == false)
		lexer.advance()
		let moved8 = try lexer.skipWhitespace()
		#expect(moved8)
		#expect(lexer.isAtEnd)
	}

	@Test("an embedded comment ends at its closing bracket", arguments: [
		"#`(inline) x", "#`[inline] x", "#`{inline} x", "#`<inline> x", "#`«inline» x",
	])
	func embeddedComment(text: String) throws {
		var lexer = Lexer(source: Source(text))
		let moved9 = try lexer.skipWhitespace()
		#expect(moved9)
		#expect(lexer.peek() == "x")
	}

	@Test("an embedded comment may span lines and contain the other brackets")
	func embeddedCommentSpansLines() throws {
		var lexer = Lexer(source: Source("#`(a\n[b]\n{c} # d\n)x"))
		let moved10 = try lexer.skipWhitespace()
		#expect(moved10)
		#expect(lexer.peek() == "x")
	}

	@Test("an embedded comment balances nested brackets of its kind")
	func embeddedCommentNesting() throws {
		var lexer = Lexer(source: Source("#`( a (b (c)) d ) x"))
		let moved11 = try lexer.skipWhitespace()
		#expect(moved11)
		#expect(lexer.peek() == "x")
	}

	@Test("a repeated opening bracket needs the closing bracket repeated as often")
	func embeddedCommentWithRepeatedBrackets() throws {
		var lexer = Lexer(source: Source("#`(( a ) b ) c )) x"))
		let moved12 = try lexer.skipWhitespace()
		#expect(moved12)
		#expect(lexer.peek() == "x")
	}

	@Test("a backtick that is not followed by a bracket is a typed error just past the backtick", arguments: [
		"#`x y\nz", "#` (x) 1", "#`\n<x> 1", "#`\\ (x) 1", "#`!x! 1", "#`",
	])
	func backtickWithoutBracket(text: String) {
		var lexer = Lexer(source: Source(text))
		let error = syntaxError { _ = try lexer.skipWhitespace() }
		#expect(error?.typeName == "X::Syntax::Comment::Embedded", "reading \(text.debugDescription)")
		#expect(error?.position == 2, "reading \(text.debugDescription)")
		#expect(error?.message == "Opening bracket required for #` comment", "reading \(text.debugDescription)")
	}

	@Test("an embedded comment may be opened by any of the paired brackets", arguments: [
		"#`「 x 」 y", "#`（ x ） y", "#`《 x 》 y", "#`⦅ x ⦆ y", "#`〝 c 〞 y", "#`（（ x ）） y", "#`［ x ］ y",
	])
	func embeddedCommentWithUnicodeBrackets(text: String) throws {
		var lexer = Lexer(source: Source(text))
		let moved = try lexer.skipWhitespace()
		#expect(moved)
		#expect(lexer.peek() == "y", "reading \(text.debugDescription)")
	}

	@Test("an embedded comment whose bracket is closed by another character is never closed")
	func embeddedCommentClosedByTheWrongBracket() {
		var lexer = Lexer(source: Source("#`〝 c 〟 1"))
		let error = syntaxError { _ = try lexer.skipWhitespace() }
		#expect(error?.typeName == "X::Comp::FailGoal")
	}

	@Test("a doubled bracket of an embedded comment is balanced as it is")
	func embeddedCommentWithRepeatedBraceKeepsInnerBrace() throws {
		var lexer = Lexer(source: Source("#`{{ } }} x"))
		let moved = try lexer.skipWhitespace()
		#expect(moved)
		#expect(lexer.peek() == "x")
	}

	@Test("an embedded comment that is never closed is a typed error")
	func unclosedEmbeddedComment() {
		var lexer = Lexer(source: Source("\n#`( never closed"))
		let error = syntaxError { _ = try lexer.skipWhitespace() }
		#expect(error?.typeName == "X::Comp::FailGoal")
		#expect(error?.kind == .failGoal(dba: "embedded comment", goal: "')'", lineReal: 2))
	}

	@Test("a block between begin and end is skipped as a whole", arguments: [
		"=begin comment\nhidden\n=end comment\nx",
		"=begin comment\n=end comment\nx",
		"=begin pod\ntext\n=end pod\nx",
		"=begin pod :config\ntext\n=end pod\nx",
		"=begin comment\nline # not a comment\n=head1 not a block\n=end comment\nx",
		"  =begin comment\n  hidden\n  =end comment\nx",
		"\t=begin comment\n\t=end comment\nx",
		"# first\n=begin comment\nhidden\n=end comment\n# last\nx",
		"=begin comment\r\nhidden\r\n=end comment\r\nx",
	])
	func blockCommentBetweenBeginAndEndIsSkipped(text: String) throws {
		var lexer = Lexer(source: Source(text))
		let moved = try lexer.skipWhitespace()
		#expect(moved)
		#expect(lexer.peek() == "x", "after \(text.debugDescription)")
	}

	@Test("a paragraph of documentation ends at a blank line or at the next block", arguments: [
		"=for comment\nhidden\nmore\n\nx",
		"=for comment\nhidden\n\n\n\nx",
		"=comment hidden\n\nx",
		"=comment\nhidden\n\nx",
		"=head1 Title\n\nx",
		"=comment hidden\n=head1 Title\n\nx",
		"=for comment\n\nx",
		"  =comment hidden\n  more\n\nx",
	])
	func commentParagraphEndsAtBlankLine(text: String) throws {
		var lexer = Lexer(source: Source(text))
		try lexer.skipWhitespace()
		#expect(lexer.peek() == "x", "after \(text.debugDescription)")
	}

	@Test("a paragraph of documentation takes the lines up to the blank one")
	func paragraphIncludesFollowingLines() throws {
		var lexer = Lexer(source: Source("=comment a\nb\nc\n\nx"))
		try lexer.skipWhitespace()
		#expect(lexer.position == 16)
	}

	@Test("the finish marker ends the source")
	func finishMarker() throws {
		var lexer = Lexer(source: Source("=finish\nanything ( at all\n=end comment\n"))
		try lexer.skipWhitespace()
		#expect(lexer.isAtEnd)
	}

	@Test("an end marker needs the same indentation and the same name as its begin marker", arguments: [
		"=begin comment\n  =end comment\n",
		"  =begin comment\n=end comment\n",
		"=begin comment\n=end other\n",
		"=begin comment\nhidden\n",
		"=begin comment some text\nhidden\n=end comment\n",
		"=begin\nhidden\n=end\n",
	])
	func unbalancedBlock(text: String) {
		var lexer = Lexer(source: Source(text))
		let error = syntaxError { _ = try lexer.skipWhitespace() }
		#expect(error?.typeName == "X::Syntax::InfixInTermPosition", "after \(text.debugDescription)")
		#expect(error?.fields == [SyntaxError.Field("infix", .string("="))])
	}

	@Test("an end marker without a begin marker is an error", arguments: ["=end comment\nx", "  =end comment\nx", "=end\nx"])
	func strayEndMarker(text: String) {
		var lexer = Lexer(source: Source(text))
		let error = syntaxError { _ = try lexer.skipWhitespace() }
		#expect(error?.typeName == "X::Syntax::InfixInTermPosition", "after \(text.debugDescription)")
	}

	@Test("a begin marker inside a block does not nest, so the second end marker has nothing to close")
	func nestedBlocks() {
		var lexer = Lexer(source: Source("=begin comment\n=begin comment\n=end comment\n=end comment\nx"))
		let error = syntaxError { _ = try lexer.skipWhitespace() }
		#expect(error?.typeName == "X::Syntax::InfixInTermPosition")
	}

	@Test("an equals sign that does not start a line, or that is not followed by a word, is no documentation", arguments: [
		"x =begin comment", "= x", "=1", "=\nx",
	])
	func notDocumentation(text: String) throws {
		var lexer = Lexer(source: Source(text))
		let moved = try lexer.skipWhitespace()
		#expect(moved == false, "after \(text.debugDescription)")
		#expect(lexer.position == 0)
	}

	@Test("an equals sign inside a line is no documentation block")
	func equalsSignIsNotPod() throws {
		var lexer = Lexer(source: Source("x =begin"))
		lexer.advance()
		let moved14 = try lexer.skipWhitespace()
		#expect(moved14)
		#expect(lexer.peek() == "=")
	}
}

// MARK: - Whitespace hidden with a backslash

@Suite("Lexer: whitespace hidden with a backslash")
struct HiddenWhitespaceTests {
	@Test("a backslash in front of whitespace or of a comment hides it", arguments: [
		("\\ x", 0, true), ("\\\nx", 0, true), ("\\\tx", 0, true), ("\\#c\nx", 0, true), ("\\#`(c) x", 0, true),
		("a\\ x", 1, true), ("\\x", 0, false), ("\\", 0, false), ("x\\", 1, false), ("a b", 1, false),
	] as [(String, Int, Bool)])
	func whichBackslashesHide(text: String, index: Int, hides: Bool) {
		let lexer = Lexer(source: Source(text))
		#expect(lexer.hidesWhitespace(at: index) == hides, "reading \(text.debugDescription)")
	}

	@Test("skipping whitespace skips a backslash that hides whitespace together with what it hides", arguments: [
		"\\ x", "\\\nx", "\\ \\ x", "\\#c\nx", "\\ # c\n x", "\\#`(c) x", " \\ x", "\\\n=begin comment\nhidden\n=end comment\nx",
	])
	func whitespaceAndWhatItHidesAreSkipped(text: String) throws {
		var lexer = Lexer(source: Source(text))
		let moved = try lexer.skipWhitespace()
		#expect(moved, "reading \(text.debugDescription)")
		#expect(lexer.peek() == "x", "reading \(text.debugDescription)")
	}

	@Test("a backslash that hides nothing is left where it stands", arguments: ["\\x", "\\", "\\\\ x", "\\(x)"])
	func aBareBackslashStays(text: String) throws {
		var lexer = Lexer(source: Source(text))
		let moved = try lexer.skipWhitespace()
		#expect(!moved, "reading \(text.debugDescription)")
		#expect(lexer.position == 0, "reading \(text.debugDescription)")
	}

	@Test("skipping hidden whitespace moves only on a backslash that hides whitespace")
	func skipHiddenWhitespaceOnly() throws {
		var hidden = Lexer(source: Source("\\ x"))
		let movedHidden = try hidden.skipHiddenWhitespace()
		var bare = Lexer(source: Source("\\x"))
		let movedBare = try bare.skipHiddenWhitespace()
		var plain = Lexer(source: Source(" x"))
		let movedPlain = try plain.skipHiddenWhitespace()
		#expect(movedHidden)
		#expect(hidden.peek() == "x")
		#expect(!movedBare)
		#expect(bare.position == 0)
		// Whitespace without a backslash is none of its business.
		#expect(!movedPlain)
		#expect(plain.position == 0)
	}
}

// MARK: - Backslash sequences

struct EscapeCase: Sendable, CustomTestStringConvertible {
	let text: String
	let result: String
	/// The number of scalars the sequence takes.
	let length: Int
	var testDescription: String {
		return text
	}
}

@Suite("Lexer: backslash sequences")
struct BackslashSequenceTests {
	static let cases: [EscapeCase] = [
		// Single letters.
		EscapeCase(text: #"\n"#, result: "\n", length: 2),
		EscapeCase(text: #"\t"#, result: "\t", length: 2),
		EscapeCase(text: #"\r"#, result: "\r", length: 2),
		EscapeCase(text: #"\a"#, result: "\u{07}", length: 2),
		EscapeCase(text: #"\b"#, result: "\u{08}", length: 2),
		EscapeCase(text: #"\e"#, result: "\u{1B}", length: 2),
		EscapeCase(text: #"\f"#, result: "\u{0C}", length: 2),
		EscapeCase(text: #"\0"#, result: "\u{00}", length: 2),
		// Punctuation stands for itself.
		EscapeCase(text: #"\\"#, result: "\\", length: 2),
		EscapeCase(text: #"\""#, result: "\"", length: 2),
		EscapeCase(text: #"\$"#, result: "$", length: 2),
		EscapeCase(text: #"\@"#, result: "@", length: 2),
		EscapeCase(text: #"\{"#, result: "{", length: 2),
		// Hexadecimal without brackets takes every hexadecimal digit that follows.
		EscapeCase(text: #"\x31"#, result: "1", length: 4),
		EscapeCase(text: #"\x31\x38"#, result: "1", length: 4),
		EscapeCase(text: #"\x023"#, result: "#", length: 5),
		EscapeCase(text: #"\x0233"#, result: "\u{233}", length: 6),
		EscapeCase(text: #"\x4142"#, result: "\u{4142}", length: 6),
		EscapeCase(text: #"\x41_42"#, result: "\u{4142}", length: 7),
		EscapeCase(text: #"\x41g"#, result: "A", length: 4),
		EscapeCase(text: #"\xFF"#, result: "\u{FF}", length: 4),
		EscapeCase(text: #"\x1F600"#, result: "\u{1F600}", length: 7),
		// Octal without brackets takes every decimal digit and then checks them.
		EscapeCase(text: #"\o60"#, result: "0", length: 4),
		EscapeCase(text: #"\o60\o61"#, result: "0", length: 4),
		EscapeCase(text: #"\o7a"#, result: "\u{07}", length: 3),
		EscapeCase(text: #"\o101"#, result: "A", length: 5),
		// Brackets: numbers separated by commas, spaces allowed around them.
		EscapeCase(text: #"\x[32]"#, result: "2", length: 6),
		EscapeCase(text: #"\x[32]2"#, result: "2", length: 6),
		EscapeCase(text: #"\x[41, 42]"#, result: "AB", length: 10),
		EscapeCase(text: #"\x[ 41 ,42 ]"#, result: "AB", length: 12),
		EscapeCase(text: #"\x[41,42,43]"#, result: "ABC", length: 12),
		EscapeCase(text: #"\o[62,064]"#, result: "24", length: 10),
		EscapeCase(text: #"\o[101]"#, result: "A", length: 7),
	]

	@Test("a sequence stands for its text and takes the expected number of scalars", arguments: BackslashSequenceTests.cases)
	func sequences(_ testCase: EscapeCase) throws {
		let (result, position) = try scanEscape(testCase.text)
		#expect(result == testCase.result)
		#expect(position == testCase.length)
	}

	@Test("a sequence is read where the cursor stands")
	func cursorInTheMiddle() throws {
		// The text after the sequence must not be hexadecimal digits: an
		// unbracketed sequence takes every digit that follows.
		var lexer = Lexer(source: Source(#"ab\x31zz"#), position: 2)
		let result = try lexer.scanBackslashSequence()
		#expect(result == "1")
		#expect(lexer.position == 6)
		#expect(lexer.peek() == "z")
	}

	@Test("a backslash at the end of the text is left for the caller to report")
	func backslashAtEnd() throws {
		let (result, position) = try scanEscape("\\")
		#expect(result == "\\")
		#expect(position == 1)
	}

	@Test("an octal number with a digit outside base eight is an error", arguments: [
		(#"\o18"#, "'18' is not a valid number"),
		(#"\o8"#, "'8' is not a valid number"),
		(#"\o1018"#, "'1018' is not a valid number"),
		(#"\o[18]"#, "'18' is not a valid number"),
	])
	func invalidOctal(text: String, payload: String) {
		let error = syntaxError { _ = try scanEscape(text) }
		#expect(error?.kind == .adHoc(payload: payload))
		#expect(error?.typeName == "X::Comp::AdHoc")
	}

	@Test("a sequence with no digits is unrecognized", arguments: [
		(#"\x"#, "x"), (#"\xg"#, "x"), (#"\o"#, "o"), (#"\o-"#, "o"), (#"\o[]"#, "o"), (#"\x[]"#, "x"),
	])
	func missingDigits(text: String, sequence: String) {
		let error = syntaxError { _ = try scanEscape(text) }
		#expect(error?.kind == .unrecognizedBackslash(sequence: sequence, suggestion: nil))
		#expect(error?.typeName == "X::Backslash::UnrecognizedSequence")
	}

	@Test("an unknown letter after a backslash is unrecognized", arguments: ["w", "d", "z", "Q"])
	func unknownLetter(letter: String) {
		let error = syntaxError { _ = try scanEscape("\\" + letter) }
		#expect(error?.kind == .unrecognizedBackslash(sequence: letter, suggestion: nil))
	}

	@Test("an unclosed bracket after the number is a missing-goal error", arguments: [#"\x[41"#, #"\x[41 42]"#, #"\o[60"#])
	func unclosedBracket(text: String) {
		let error = syntaxError { _ = try scanEscape(text) }
		#expect(error?.typeName == "X::Comp::FailGoal")
	}

	@Test("a code point beyond Unicode is an error")
	func codePointOutOfRange() {
		let error = syntaxError { _ = try scanEscape(#"\x110000"#) }
		#expect(error?.typeName == "X::AdHoc")
		#expect(error?.message == "chr codepoint 1114112 (0x110000) is out of bounds")
	}

	@Test("a character written by name stands for that character")
	func unicodeNameEscape() throws {
		let (result, position) = try scanEscape(#"\c[LATIN SMALL LETTER A]"#)
		#expect(result == "a")
		#expect(position == #"\c[LATIN SMALL LETTER A]"#.unicodeScalars.count)
	}
}

// MARK: - Characters by number and name

struct CharacterSpecificationCase: Sendable, CustomTestStringConvertible {
	let text: String
	let result: String
	var testDescription: String {
		return text
	}
}

@Suite("Lexer: characters written with a backslash and c")
struct CharacterSpecificationTests {
	static let cases: [CharacterSpecificationCase] = [
		// A decimal number.
		CharacterSpecificationCase(text: #"\c111"#, result: "o"),
		CharacterSpecificationCase(text: #"\c65"#, result: "A"),
		CharacterSpecificationCase(text: #"\c0"#, result: "\u{00}"),
		CharacterSpecificationCase(text: #"\c128512"#, result: "\u{1F600}"),
		// A control character written as the character 64 places above it.
		CharacterSpecificationCase(text: #"\c@"#, result: "\u{00}"),
		CharacterSpecificationCase(text: #"\cA"#, result: "\u{01}"),
		CharacterSpecificationCase(text: #"\cJ"#, result: "\n"),
		CharacterSpecificationCase(text: #"\cM"#, result: "\r"),
		CharacterSpecificationCase(text: #"\c?"#, result: "\u{7F}"),
		CharacterSpecificationCase(text: #"\cZ"#, result: "\u{1A}"),
		// A bracketed list of numbers.
		CharacterSpecificationCase(text: #"\c[111,107]"#, result: "ok"),
		CharacterSpecificationCase(text: #"\c[111, 107]"#, result: "ok"),
		CharacterSpecificationCase(text: #"\c[ 111 , 107 ]"#, result: "ok"),
		CharacterSpecificationCase(text: #"\c[0x41,0o102,0b1000011,0d68]"#, result: "ABCD"),
		CharacterSpecificationCase(text: #"\c[0o101]"#, result: "A"),
		CharacterSpecificationCase(text: #"\c[0x1F600]"#, result: "\u{1F600}"),
		// A bracketed list of names.
		CharacterSpecificationCase(text: #"\c[LATIN SMALL LETTER A]"#, result: "a"),
		CharacterSpecificationCase(
			text: #"\c[LATIN SMALL LETTER O, LATIN SMALL LETTER K]"#, result: "ok"),
		CharacterSpecificationCase(text: #"\c[latin small letter a]"#, result: "a"),
		CharacterSpecificationCase(text: #"\c[  latin small letter a ,SPACE]"#, result: "a "),
		CharacterSpecificationCase(text: #"\c[DIGIT ONE]"#, result: "1"),
		CharacterSpecificationCase(text: #"\c[GREEK SMALL LETTER ALPHA]"#, result: "\u{3B1}"),
		CharacterSpecificationCase(text: #"\c[WHITE SMILING FACE]"#, result: "\u{263A}"),
		CharacterSpecificationCase(text: #"\c[GRINNING FACE]"#, result: "\u{1F600}"),
		// The usual short names of control characters.
		CharacterSpecificationCase(text: #"\c[LF]"#, result: "\n"),
		CharacterSpecificationCase(text: #"\c[NULL]"#, result: "\u{00}"),
		CharacterSpecificationCase(text: #"\c[SPACE]"#, result: " "),
		// Numbers and names in one list.
		CharacterSpecificationCase(text: #"\c[DIGIT ONE, 0x41]"#, result: "1A"),
		CharacterSpecificationCase(text: #"\c[65, DIGIT ONE]"#, result: "A1"),
		CharacterSpecificationCase(text: #"\c[LF, 0x41, 66]"#, result: "\nAB"),
	]

	@Test("a sequence stands for its characters and takes the whole text", arguments: CharacterSpecificationTests.cases)
	func sequences(_ testCase: CharacterSpecificationCase) throws {
		let (result, position) = try scanEscape(testCase.text)
		#expect(result == testCase.result)
		#expect(position == testCase.text.unicodeScalars.count)
	}

	@Test("the letter after c that is no digit and no bracket ends the sequence after one character")
	func controlLetterTakesOneCharacter() throws {
		let (result, position) = try scanEscape(#"\cAB"#)
		#expect(result == "\u{01}")
		#expect(position == 3)
	}

	@Test("digits take every decimal digit that follows")
	func digitsTakeAll() throws {
		let (result, position) = try scanEscape(#"\c111z"#)
		#expect(result == "o")
		#expect(position == 5)
	}

	@Test("the letter e is the escape character")
	func escapeLetter() throws {
		let (result, position) = try scanEscape(#"\e"#)
		#expect(result.unicodeScalars.map { $0.value } == [27])
		#expect(position == 2)
	}

	@Test("a number or name that nothing stands behind is an error with the words of the language", arguments: [
		(#"\c[]"#, "Unrecognized \\c character"),
		(#"\c[65,]"#, "Unrecognized \\c character"),
		(#"\c[,65]"#, "Unrecognized \\c character"),
		(#"\c[65"#, "Unrecognized \\c character"),
		(#"\cx"#, "Unrecognized \\c character"),
		(#"\c "#, "Unrecognized \\c character"),
		(#"\c[NO SUCH]"#, "Unrecognized character name [NO SUCH]"),
		(#"\c[65, NO SUCH NAME ]"#, "Unrecognized character name [NO SUCH NAME]"),
		(#"\c[LATIN SMALL LETTER NOT A LETTER]"#, "Unrecognized character name [LATIN SMALL LETTER NOT A LETTER]"),
		(#"\c[1114112]"#, "chr codepoint 1114112 (0x110000) is out of bounds"),
		(#"\c[0x110000]"#, "chr codepoint 1114112 (0x110000) is out of bounds"),
		(#"\c1114112"#, "chr codepoint 1114112 (0x110000) is out of bounds"),
	])
	func malformed(text: String, payload: String) {
		let error = syntaxError { _ = try scanEscape(text) }
		if payload.hasPrefix("chr codepoint") {
			// A number beyond Unicode is reported as the language does: the
			// class X::AdHoc with the message of chr.
			#expect(error?.typeName == "X::AdHoc", "scanning \(text.debugDescription)")
			#expect(error?.message == payload, "scanning \(text.debugDescription)")
			return
		}
		#expect(error?.kind == .adHoc(payload: payload), "scanning \(text.debugDescription)")
		#expect(error?.typeName == "X::Comp::AdHoc", "scanning \(text.debugDescription)")
	}

	@Test("names are looked up by the function the caller gives, which sees them as written")
	func customNames() throws {
		var lexer = Lexer(source: Source(#"\c[MY NAME, 66, other]"#))
		var asked: [String] = []
		let known: [String: Unicode.Scalar] = ["MY NAME": "Z", "other": "Y"]
		let result = try lexer.scanBackslashSequence(characterNamed: { name in
			asked.append(name)
			return known[name]
		})
		#expect(result == "ZBY")
		#expect(asked == ["MY NAME", "other"])
	}

	@Test("a name the caller's function does not know is an error even when the standard table knows it")
	func customNamesReplaceTheTable() {
		var lexer = Lexer(source: Source(#"\c[LATIN SMALL LETTER A]"#))
		let error = syntaxError { _ = try lexer.scanBackslashSequence(characterNamed: { _ in nil }) }
		#expect(error?.kind == .adHoc(payload: "Unrecognized character name [LATIN SMALL LETTER A]"))
	}
}

// MARK: - Cursor

@Suite("Lexer: cursor")
struct CursorTests {
	@Test("peeking reads relative to the cursor and gives U+0000 outside the text")
	func peeking() {
		let lexer = Lexer(source: Source("ab"))
		#expect(lexer.peek() == "a")
		#expect(lexer.peek(1) == "b")
		#expect(lexer.peek(2) == "\u{0}")
		#expect(lexer.peek(-1) == "\u{0}")
		#expect(lexer.scalar(at: 1) == "b")
		#expect(lexer.scalar(at: 99) == "\u{0}")
	}

	@Test("advancing stops at the end of the text")
	func advancing() {
		var lexer = Lexer(source: Source("abc"))
		#expect(!lexer.isAtEnd)
		lexer.advance()
		#expect(lexer.position == 1)
		lexer.advance(10)
		#expect(lexer.position == 3)
		#expect(lexer.isAtEnd)
	}

	@Test("matching compares the text at the cursor")
	func matching() {
		var lexer = Lexer(source: Source("say 1"))
		#expect(lexer.matches("say"))
		#expect(lexer.matches("say 1"))
		#expect(!lexer.matches("say 12"))
		#expect(!lexer.matches("sax"))
		lexer.advance(4)
		#expect(lexer.matches("1"))
		#expect(!lexer.matches("2"))
	}

	@Test("a character outside the basic plane counts as one scalar")
	func scalarsNotUnits() {
		var lexer = Lexer(source: Source("😀x"))
		lexer.advance()
		#expect(lexer.peek() == "x")
		#expect(lexer.position == 1)
	}
}
