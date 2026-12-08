// Literals beyond plain numbers and strings: numbers written with a radix,
// versions, characters that are numbers, and a single term kept as an
// argument list.
//
// None of these has a node of its own. Each is rewritten here into nodes
// that exist already: a constant where the value is known from the text,
// a call of a built-in routine or of a constructor where the library has
// to compute it.

extension Parser {
	/// Numbers that are written as a word.
	static let namedNumbers: [String: Double] = ["Inf": .infinity, "NaN": .nan]

	/// The routine that reads a number from text in a radix; its arguments
	/// are the radix and the text.
	static let radixTextRoutine = "UNBASE"
	/// The routine that makes a number from a list of digits in a radix;
	/// its arguments are the radix and the list.
	static let radixListRoutine = "UNBASE_BRACKET"
	/// The type whose constructor makes a version from its text.
	static let versionType = "Version"

	/// Reads decimal digits of any script that start at `start`.
	/// - Returns: The digits in ASCII without leading zeros (a lone zero
	///   stays), and the offset just past them.
	func decimalDigits(from start: Int) -> (text: String, end: Int) {
		var end = start
		var digits = ""
		while let value = CharacterClass.decimalDigitValue(lexer.scalar(at: end)) {
			digits.unicodeScalars.append(Unicode.Scalar(UInt8(0x30 + value)))
			end += 1
		}
		let significant = digits.drop { $0 == "0" }
		return (significant.isEmpty && !digits.isEmpty ? "0" : String(significant), end)
	}

	/// The error for a declaration whose variable has a number for a name,
	/// as in `my $1x`; the cursor is on the sigil. Nil when no digit
	/// follows the sigil.
	/// - Parameter what: What is being declared: `variable` or `parameter`.
	func numericVariableError(what: String) -> SyntaxError? {
		guard CharacterClass.isDigit(lexer.peek(1)) else {
			return nil
		}
		return makeError(
			.custom(
				typeName: "X::Syntax::Variable::Numeric",
				fields: [SyntaxError.Field("what", .string(what))],
				message: "Cannot declare a numeric \(what)"),
			at: decimalDigits(from: lexer.position + 1).end)
	}

	// MARK: Numbers with a radix

	/// Parses a number written with a radix; the cursor is on the colon.
	///
	/// Four forms follow the radix. `:16<ff>` holds digits, with an
	/// optional fraction and an optional factor `*base**exponent`.
	/// `:16('ff')` converts the text an expression gives when the program
	/// runs, as do `:16«…»` and `:16<<…>>`, whose text interpolates.
	/// `:60[12, 34, 56]` holds one number per digit.
	///
	/// Digits alone in radix 2, 8, 10 or 16 are an integer literal. Every
	/// other form is a call: of the routine named by ``radixTextRoutine``
	/// with the radix and the text, or of the one named by
	/// ``radixListRoutine`` with the radix and the list.
	/// - Returns: The number, or nil (with the cursor unmoved) when no
	///   radix with a bracket after it follows the colon.
	mutating func parseRadixNumber() throws -> TermResult? {
		let start = lexer.position
		guard CharacterClass.isDigit(lexer.peek(1)) else {
			return nil
		}
		let radix = decimalDigits(from: start + 1)
		let bracket = lexer.scalar(at: radix.end)
		guard CharacterClass.isOne(bracket, of: "<([«") else {
			return nil
		}
		let radixRange = SourceRange(start + 1, radix.end)
		let radixNode = Expr(kind: .integer(IntegerLiteral(digits: radix.text, radix: 10)), range: radixRange)
		lexer.position = radix.end

		switch bracket {
		case "(":
			let arguments = try parseParenthesizedArguments()
			let range = SourceRange(start, lexer.position)
			let list = ArgumentList(arguments: [.positional(radixNode)] + arguments.arguments, range: range)
			let call = Call(name: Name(Parser.radixTextRoutine), nameRange: radixRange, arguments: list)
			return TermResult(expression: Expr(kind: .call(call), range: range))
		case "[":
			let digits = try parseArrayComposer().expression
			let range = SourceRange(start, lexer.position)
			return TermResult(expression: Parser.routineCall(Parser.radixListRoutine, [radixNode, digits], range: range))
		case "<" where lexer.peek(1) != "<":
			return try parseRadixDigits(radix: radix.text, radixNode: radixNode, start: start)
		default:
			let text = try parseInterpolatingWords().expression
			let range = SourceRange(start, lexer.position)
			return TermResult(expression: Parser.routineCall(Parser.radixTextRoutine, [radixNode, text], range: range))
		}
	}

	/// Parses the digits of a number with a radix in angle brackets; the
	/// cursor is on the opening bracket.
	///
	/// Digits are decimal digits of any script and the letters of the
	/// basic alphabet, plain or fullwidth; they are handed on in ASCII.
	/// Whether each digit fits the radix is not looked at here: the routine
	/// that converts the text says where it stops making sense.
	/// - Parameters:
	///   - radix: The radix in decimal digits.
	///   - radixNode: The radix as a node.
	///   - start: Where the colon stands.
	private mutating func parseRadixDigits(radix: String, radixNode: Expr, start: Int) throws -> TermResult {
		let open = lexer.position
		let line = lexer.source.line(at: open)
		guard let radixValue = Int(radix), radixValue >= 2, radixValue <= 36 else {
			var field = SyntaxError.FieldValue.string(radix)
			if let value = Int(radix) {
				field = .integer(value)
			}
			throw makeError(
				.custom(
					typeName: "X::Syntax::Number::RadixOutOfRange",
					fields: [SyntaxError.Field("radix", field)],
					message: "Radix \(radix) out of range (allowed: 2..36)"),
				at: open)
		}
		lexer.advance()
		var text = ""
		while true {
			if lexer.isAtEnd {
				throw makeError(.failGoal(dba: "number in radix notation", goal: "'>'", lineReal: line), at: lexer.position)
			}
			let scalar = lexer.peek()
			if scalar == ">" {
				break
			}
			if let value = CharacterClass.alphanumericDigitValue(scalar) {
				text.unicodeScalars.append(Parser.radixDigits[value])
			} else if CharacterClass.isOne(scalar, of: "_.*+-") {
				text.unicodeScalars.append(scalar)
			} else {
				throw makeError(.malformed(what: "radix number"), at: lexer.position)
			}
			lexer.advance()
		}
		try checkRadixDigits(Array(text.unicodeScalars), radix: radixValue, textStart: open + 1)
		lexer.advance()
		let range = SourceRange(start, lexer.position)

		if [2, 8, 10, 16].contains(radixValue), let digits = Parser.integerDigits(text, radix: radixValue) {
			let literal = IntegerLiteral(digits: digits, radix: radixValue)
			return TermResult(expression: Expr(kind: .integer(literal), range: range))
		}
		let digits = Expr(kind: .string(text), range: SourceRange(open + 1, lexer.position - 1))
		return TermResult(expression: Parser.routineCall(Parser.radixTextRoutine, [radixNode, digits], range: range))
	}

	/// Checks the text of a number with a radix: digits, an optional
	/// fraction after a point, and an optional factor `*base**exponent`
	/// whose two numbers are unsigned integers. Single underscores may
	/// separate digits.
	///
	/// A text of another shape is malformed. A text of the right shape
	/// with a digit too large for the radix is a number that cannot be
	/// read, and the error says where in the text. In radix ten a prefix
	/// such as `0x` chooses another radix; such a text is left to the
	/// routine that converts it.
	/// - Parameters:
	///   - text: The text between the brackets, in ASCII.
	///   - radix: The radix, 2 to 36.
	///   - textStart: The offset of the text in the source.
	private func checkRadixDigits(_ text: [Unicode.Scalar], radix: Int, textStart: Int) throws {
		/// The offset just past a run of digits and single underscores
		/// that starts at `start`, or nil when no such run starts there.
		func runEnd(from start: Int) -> Int? {
			var index = start
			var lastWasDigit = false
			while index < text.count {
				if CharacterClass.alphanumericDigitValue(text[index]) != nil {
					lastWasDigit = true
				} else if text[index] == "_" && lastWasDigit {
					lastWasDigit = false
				} else {
					break
				}
				index += 1
			}
			return lastWasDigit ? index : nil
		}
		func malformed(at index: Int) -> SyntaxError {
			return makeError(.malformed(what: "radix number"), at: textStart + index)
		}

		guard let integerEnd = runEnd(from: 0) else {
			throw malformed(at: 0)
		}
		var mantissaEnd = integerEnd
		if mantissaEnd < text.count && text[mantissaEnd] == "." {
			guard let fractionEnd = runEnd(from: mantissaEnd + 1) else {
				throw malformed(at: mantissaEnd + 1)
			}
			mantissaEnd = fractionEnd
		}
		if mantissaEnd < text.count {
			guard text[mantissaEnd] == "*", let baseEnd = runEnd(from: mantissaEnd + 1),
				baseEnd + 1 < text.count, text[baseEnd] == "*", text[baseEnd + 1] == "*",
				let exponentEnd = runEnd(from: baseEnd + 2), exponentEnd == text.count
			else {
				throw malformed(at: mantissaEnd)
			}
		}
		if radix == 10 && text.count > 1 && text[0] == "0" && CharacterClass.isOne(text[1], of: "xobd") {
			return
		}
		for index in 0..<mantissaEnd {
			guard let value = CharacterClass.alphanumericDigitValue(text[index]), value >= radix else {
				continue
			}
			var before = String.UnicodeScalarView()
			before.append(contentsOf: text[..<index])
			var after = String.UnicodeScalarView()
			after.append(contentsOf: text[index...])
			let reason = "malformed base-\(radix) number"
			throw makeError(
				.custom(
					typeName: "X::Str::Numeric",
					fields: [
						SyntaxError.Field("source", .string(String(before) + String(after))),
						SyntaxError.Field("pos", .integer(index)),
						SyntaxError.Field("reason", .string(reason)),
					],
					message: "Cannot convert string to number: \(reason) in '\(String(before))<HERE>\(String(after))' (indicated by <HERE>)"),
				at: textStart + index)
		}
	}

	/// The digits up to radix 36 in ASCII, by value.
	static let radixDigits: [Unicode.Scalar] = Array("0123456789abcdefghijklmnopqrstuvwxyz".unicodeScalars)

	/// The digits of an integer written in a radix, without the single
	/// underscores between them and without leading zeros. Nil when the
	/// text is anything but digits of that radix.
	static func integerDigits(_ text: String, radix: Int) -> String? {
		var digits = ""
		var lastWasDigit = false
		for scalar in text.unicodeScalars {
			if scalar == "_" {
				guard lastWasDigit else {
					return nil
				}
				lastWasDigit = false
				continue
			}
			guard let value = CharacterClass.alphanumericDigitValue(scalar), value < radix else {
				return nil
			}
			digits.unicodeScalars.append(scalar)
			lastWasDigit = true
		}
		guard lastWasDigit else {
			return nil
		}
		let significant = digits.drop { $0 == "0" }
		return significant.isEmpty ? "0" : String(significant)
	}

	// MARK: Versions

	/// Parses a version literal such as `v1.2.3`, `v6.d`, `v1.*` or
	/// `v1.2+`; the cursor is on the word that starts it.
	///
	/// The literal is the letter `v` and parts separated by dots. Each
	/// part is word characters or a star, the first one starts with a
	/// digit, and a plus or a minus may end the literal. The value is
	/// what the constructor of the type named by ``versionType`` makes of
	/// the text after the letter.
	/// - Parameter word: The identifier at the cursor.
	/// - Returns: The version, or nil (with the cursor unmoved) when the
	///   word does not start one.
	mutating func parseVersionLiteral(_ word: IdentifierToken) throws -> TermResult? {
		let start = lexer.position
		guard lexer.peek() == "v", CharacterClass.isDigit(lexer.peek(1)) else {
			return nil
		}
		// A hyphen or an apostrophe inside the word makes it a name.
		for offset in (start + 1)..<word.end where !CharacterClass.isWord(lexer.scalar(at: offset)) {
			return nil
		}
		if lexer.scalar(at: word.end) == "(" || environment.classify(Name(word.text)) != .unknown {
			return nil
		}
		var end = word.end
		while lexer.scalar(at: end) == "." {
			let next = lexer.scalar(at: end + 1)
			if next == "*" {
				end += 2
			} else if CharacterClass.isWord(next) {
				end += 2
				while CharacterClass.isWord(lexer.scalar(at: end)) {
					end += 1
				}
			} else {
				break
			}
		}
		if CharacterClass.isOne(lexer.scalar(at: end), of: "+-") {
			end += 1
		}
		if CharacterClass.isOne(lexer.scalar(at: end), of: "-'") {
			return nil
		}
		lexer.position = end
		let range = SourceRange(start, end)
		let text = Expr(kind: .string(lexer.source.text(in: (start + 1)..<end)), range: SourceRange(start + 1, end))
		let call = MethodCall(
			invocant: Expr(kind: .typeName(Name(Parser.versionType)), range: SourceRange(start, start + 1)),
			name: "new", nameRange: SourceRange(start, start + 1),
			arguments: ArgumentList(arguments: [.positional(text)], range: text.range))
		return TermResult(expression: Expr(kind: .methodCall(call), range: range))
	}

	// MARK: Characters that are numbers

	/// Parses a single character that stands for a number without being a
	/// decimal digit: a Roman numeral, a vulgar fraction, a circled number,
	/// the sign for infinity. The cursor is on the character.
	///
	/// Such a character is a number of its own and never a digit of a
	/// longer one. A whole number is an integer literal; a fraction is
	/// the rational that the word `numerator/denominator` in angle
	/// brackets stands for.
	/// - Returns: The number, or nil (with the cursor unmoved) for any other character.
	mutating func parseNumeralTerm() throws -> TermResult? {
		let start = lexer.position
		let scalar = lexer.peek()
		let range = SourceRange(start, start + 1)
		if scalar == "∞" {
			lexer.advance()
			let literal = FloatingLiteral(text: "Inf", value: .infinity)
			return TermResult(expression: Expr(kind: .floating(literal), range: range))
		}
		guard let value = CharacterClass.numeralValue(scalar) else {
			return nil
		}
		lexer.advance()
		if value.denominator == 1 && value.numerator >= 0 {
			let literal = IntegerLiteral(digits: String(value.numerator), radix: 10)
			return TermResult(expression: Expr(kind: .integer(literal), range: range))
		}
		let word = "\(value.numerator)/\(value.denominator)"
		return TermResult(expression: Expr(kind: .wordList(WordList(words: [word])), range: range))
	}

	// MARK: A term as an argument list

	/// Parses a backslash in front of a term, as in `\$x`: the term kept
	/// as an argument list of one argument. The cursor is on the backslash.
	mutating func parseTermCapture() throws -> TermResult {
		let start = lexer.position
		lexer.advance()
		let refused = SyntaxError.Kind.adHoc(payload: "You can't backslash that")
		if lexer.isAtEnd || CharacterClass.isWhitespace(lexer.peek()) {
			throw makeError(refused, at: lexer.position)
		}
		guard let term = try parseTerm() else {
			throw makeError(refused, at: lexer.position)
		}
		var expression = term.expression
		if term.acceptsPostfix {
			var isFirst = true
			while let postfix = try parsePostfix(afterNumber: term.isNumber && isFirst) {
				expression = Parser.apply(postfix, to: expression)
				isFirst = false
			}
		}
		let arguments = ArgumentList(arguments: [.positional(expression)], range: expression.range)
		return TermResult(expression: Expr(kind: .capture(arguments), range: SourceRange(start, lexer.position)))
	}
}
