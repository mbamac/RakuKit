// String literals and the quoting forms.
//
// Quoting belongs to the parser, not the lexer: an interpolated part is an
// expression, and where it ends is only known by parsing it.
//
// Every form is the same loop over the text between two delimiters. What
// differs is the language of the text: which backslash sequences count and
// whether variables and blocks interpolate.

extension Parser {
	/// The languages a quoted text can be written in.
	enum QuoteLanguage {
		/// Every character stands for itself (`Q`).
		case verbatim
		/// A backslash only protects another backslash and the delimiters (`q` and single quotes).
		case single
		/// Backslash sequences are replaced, variables and blocks interpolate (`qq` and double quotes).
		case double
	}

	/// The quoting keywords that are handled, with their languages.
	static let quoteLanguages: [String: QuoteLanguage] = ["Q": .verbatim, "q": .single, "qq": .double]

	/// The quoting keywords whose text is a command to run, with the
	/// languages of their texts.
	static let commandQuoteLanguages: [String: QuoteLanguage] = ["qx": .single, "qqx": .double]

	/// What encloses a quoted text.
	struct QuoteDelimiters {
		var opener: Unicode.Scalar
		var closer: Unicode.Scalar
		/// How often the opener is repeated; the closer is repeated as often.
		var width: Int
		/// A second character that closes the text as well, for the quotes
		/// that have two closing forms.
		var alternateCloser: Unicode.Scalar? = nil

		/// Brackets nest: an opener inside the text needs a closer of its
		/// own. Quotes with two closing forms do not.
		var nests: Bool {
			return opener != closer && alternateCloser == nil
		}

		/// True for a character that closes the text.
		func closes(_ scalar: Unicode.Scalar) -> Bool {
			return scalar == closer || scalar == alternateCloser
		}
	}

	/// A quoting form whose delimiters are typographic quotes.
	struct TypographicQuote {
		var language: QuoteLanguage
		var closer: Unicode.Scalar
		var alternateCloser: Unicode.Scalar? = nil
		/// How the form is named in the error for a text that never ends.
		var name: String
	}

	/// The typographic quotes by their opening character. Curly quotes are
	/// single and double quotes under another spelling; the low and the
	/// high forms close with either curly quote. Corner brackets take their
	/// text as it is.
	static let typographicQuotes: [Unicode.Scalar: TypographicQuote] = [
		"‘": TypographicQuote(language: .single, closer: "’", name: "curly single quotes"),
		"‚": TypographicQuote(language: .single, closer: "’", alternateCloser: "‘", name: "low curly single quotes"),
		"’": TypographicQuote(language: .single, closer: "’", alternateCloser: "‘", name: "high curly single quotes"),
		"“": TypographicQuote(language: .double, closer: "”", name: "curly double quotes"),
		"„": TypographicQuote(language: .double, closer: "”", alternateCloser: "“", name: "low curly double quotes"),
		"”": TypographicQuote(language: .double, closer: "”", alternateCloser: "“", name: "high curly double quotes"),
		"｢": TypographicQuote(language: .verbatim, closer: "｣", name: "corner quotes"),
	]

	/// Parses a string in typographic quotes; the cursor is on the opening quote.
	mutating func parseTypographicQuote(_ quote: TypographicQuote) throws -> TermResult {
		let start = lexer.position
		let line = lexer.source.line(at: start)
		let delimiters = QuoteDelimiters(
			opener: lexer.peek(), closer: quote.closer, width: 1, alternateCloser: quote.alternateCloser)
		lexer.advance()
		return try parseQuotedText(
			quote.language, delimiters, start: start,
			unterminated: .failGoal(dba: quote.name, goal: "'\(quote.closer)'", lineReal: line))
	}

	/// The closing bracket for an opening one, or nil for any other character.
	static func closingDelimiter(for opener: Unicode.Scalar) -> Unicode.Scalar? {
		switch opener {
		case "(": return ")"
		case "[": return "]"
		case "{": return "}"
		case "<": return ">"
		case "«": return "»"
		default: return nil
		}
	}

	/// Parses a string in single quotes; the cursor is on the opening quote.
	///
	/// Only `\\` and `\'` are escape sequences; any other backslash stands for itself.
	mutating func parseSingleQuoted() throws -> TermResult {
		let start = lexer.position
		let line = lexer.source.line(at: start)
		lexer.advance()
		return try parseQuotedText(
			.single, QuoteDelimiters(opener: "'", closer: "'", width: 1), start: start,
			unterminated: .failGoal(dba: "single quotes", goal: "\"'\"", lineReal: line))
	}

	/// Parses a string in double quotes; the cursor is on the opening quote.
	mutating func parseDoubleQuoted() throws -> TermResult {
		let start = lexer.position
		let line = lexer.source.line(at: start)
		lexer.advance()
		return try parseQuotedText(
			.double, QuoteDelimiters(opener: "\"", closer: "\"", width: 1), start: start,
			unterminated: .failGoal(dba: "double quotes", goal: "'\"'", lineReal: line))
	}

	/// Parses a quoting form that starts with a keyword, such as `q{…}` or
	/// `qq /…/`; the cursor is on the keyword.
	///
	/// Any character that is neither a word character nor space can delimit
	/// the text, after optional space. A bracket is closed by its
	/// counterpart, and repeating it (`q{{…}}`) lets the text hold single
	/// brackets that do not balance. A parenthesis directly after the keyword
	/// makes it a routine call instead.
	/// - Parameter keywordEnd: The offset just past the keyword.
	/// - Returns: The string, or nil (with the cursor unmoved) when the word is not a quoting keyword here.
	mutating func parseKeywordQuote(_ language: QuoteLanguage, keywordEnd: Int) throws -> TermResult? {
		let start = lexer.position
		let keyword = lexer.source.text(in: start..<keywordEnd)
		// A program that declares the word means its own symbol by it.
		guard isKeywordEnd(at: keywordEnd), environment.classify(Name(keyword)) == .unknown else {
			return nil
		}
		if lexer.scalar(at: keywordEnd) == ":" {
			for adverb in ["to", "heredoc"] {
				let adverbEnd = keywordEnd + 1 + adverb.unicodeScalars.count
				if lexer.identifierEnd(from: keywordEnd + 1) == adverbEnd
					&& lexer.source.text(in: (keywordEnd + 1)..<adverbEnd) == adverb
				{
					return try parseHeredoc(language, start: start, adverbEnd: adverbEnd)
				}
			}
			let after = lexer.scalar(at: keywordEnd + 1)
			if CharacterClass.isIdentifierStart(after) || after == "!" {
				throw notYetImplemented("Adverbs on the quoting construct '\(keyword)'", at: start)
			}
		}
		var index = keywordEnd
		while CharacterClass.isWhitespace(lexer.scalar(at: index)) {
			index += 1
		}
		let opener = lexer.scalar(at: index)
		if index >= lexer.source.count || CharacterClass.isWord(opener) {
			return nil
		}
		if opener == "#" {
			throw makeError(.adHoc(payload: "# not allowed as delimiter"), at: index)
		}
		if CharacterClass.isOne(opener, of: ")]}>»") {
			throw makeError(.adHoc(payload: "Use of a closing delimiter for an opener is reserved"), at: index)
		}
		var delimiters = QuoteDelimiters(opener: opener, closer: opener, width: 1)
		if let closer = Parser.closingDelimiter(for: opener) {
			delimiters.closer = closer
			while lexer.scalar(at: index + delimiters.width) == opener {
				delimiters.width += 1
			}
		}
		let line = lexer.source.line(at: index)
		let opening = String(repeating: String(opener), count: delimiters.width)
		let closing = String(repeating: String(delimiters.closer), count: delimiters.width)
		lexer.position = index + delimiters.width
		return try parseQuotedText(
			language, delimiters, start: start,
			unterminated: .adHoc(
				payload: "Couldn't find terminator \(closing) (corresponding \(opening) was at line \(line))"))
	}

	/// Where text announced with `:to` stands and how it is indented.
	struct HeredocText {
		/// The offset the text starts at: the start of a line.
		var start: Int
		/// The offset the text ends at: the start of its closing line.
		var end: Int
		/// How many characters of indentation the closing line has; as
		/// many are taken away from the start of every line of the text.
		var indentation: Int
	}

	/// Parses what follows `:to` in a quoting form and the text it
	/// announces, as in `qq:to/END/`: the lines after the line the form
	/// stands in, up to a line that holds nothing but the word between
	/// the delimiters. The cursor is on the keyword and ends up just past
	/// the closing delimiter; the lines of the text are skipped when the
	/// line has been read.
	///
	/// A line indented less than the closing line gives up what
	/// indentation it has.
	/// - Parameters:
	///   - start: Where the keyword starts.
	///   - adverbEnd: The offset just past `:to`.
	mutating func parseHeredoc(_ language: QuoteLanguage, start: Int, adverbEnd: Int) throws -> TermResult {
		var index = adverbEnd
		while CharacterClass.isHorizontalWhitespace(lexer.scalar(at: index)) {
			index += 1
		}
		let opener = lexer.scalar(at: index)
		if index >= lexer.source.count || CharacterClass.isWord(opener) || CharacterClass.isWhitespace(opener) {
			throw makeError(.malformed(what: "quoting construct"), at: index)
		}
		let closer = Parser.closingDelimiter(for: opener) ?? opener
		var wordEnd = index + 1
		while wordEnd < lexer.source.count && lexer.scalar(at: wordEnd) != closer
			&& !CharacterClass.isVerticalWhitespace(lexer.scalar(at: wordEnd))
		{
			wordEnd += 1
		}
		guard lexer.scalar(at: wordEnd) == closer else {
			let line = lexer.source.line(at: index)
			throw makeError(
				.adHoc(payload: "Couldn't find terminator \(closer) (corresponding \(opener) was at line \(line))"),
				at: wordEnd)
		}
		let terminator = Parser.trimmingHorizontalSpace(lexer.source.text(in: (index + 1)..<wordEnd))
		let afterForm = wordEnd + 1

		// The text starts on the line after this one, or after the text
		// another form on this line has announced.
		var lineEnd = afterForm
		while lineEnd < lexer.source.count && !CharacterClass.isVerticalWhitespace(lexer.scalar(at: lineEnd)) {
			lineEnd += 1
		}
		let textStart = offsetAfterLineBreak(at: lexer.textEnd(announcedAt: lineEnd))
		let missing = SyntaxError.Kind.adHoc(payload: "Ending delimiter \(terminator) not found")

		var lineStart = textStart
		var found: (text: HeredocText, closingLineEnd: Int)? = nil
		while lineStart < lexer.source.count {
			var end = lineStart
			while end < lexer.source.count && !CharacterClass.isVerticalWhitespace(lexer.scalar(at: end)) {
				end += 1
			}
			if Parser.trimmingHorizontalSpace(lexer.source.text(in: lineStart..<end)) == terminator {
				var indentation = 0
				while CharacterClass.isHorizontalWhitespace(lexer.scalar(at: lineStart + indentation)) {
					indentation += 1
				}
				found = (HeredocText(start: textStart, end: lineStart, indentation: indentation), end)
				break
			}
			lineStart = offsetAfterLineBreak(at: end)
		}
		guard let found else {
			throw makeError(missing, at: min(textStart, lexer.source.count))
		}

		lexer.position = textStart
		let outerMark = statementEndMark
		var term = try parseQuotedText(
			language, QuoteDelimiters(opener: opener, closer: closer, width: 1), start: start, unterminated: missing,
			heredoc: found.text)
		statementEndMark = outerMark
		lexer.position = afterForm
		term.expression.range = SourceRange(start, afterForm)
		lexer.textRegions.ends[lineEnd] = found.closingLineEnd
		return term
	}

	/// The offset just past the line break at `index`; a carriage return
	/// and a line feed together are one. Past the end of the source there
	/// is nothing to step over.
	func offsetAfterLineBreak(at index: Int) -> Int {
		if index >= lexer.source.count {
			return lexer.source.count
		}
		if lexer.scalar(at: index) == "\r" && lexer.scalar(at: index + 1) == "\n" {
			return index + 2
		}
		return index + 1
	}

	/// The text without the spaces and tabs at its ends.
	static func trimmingHorizontalSpace(_ text: String) -> String {
		var scalars = Array(text.unicodeScalars)
		while let last = scalars.last, CharacterClass.isHorizontalWhitespace(last) {
			scalars.removeLast()
		}
		var first = 0
		while first < scalars.count && CharacterClass.isHorizontalWhitespace(scalars[first]) {
			first += 1
		}
		var view = String.UnicodeScalarView()
		view.append(contentsOf: scalars[first...])
		return String(view)
	}

	/// Parses quoted text up to its closing delimiter; the cursor is just past the opening one.
	/// - Parameters:
	///   - start: Where the whole literal starts.
	///   - unterminated: The error for a text that never ends.
	///   - heredoc: For text announced with `:to`: where it stands. The
	///     delimiters then mean nothing in the text, and the cursor, which
	///     is on the start of the text, ends up on the start of its closing line.
	mutating func parseQuotedText(
		_ language: QuoteLanguage,
		_ delimiters: QuoteDelimiters,
		start: Int,
		unterminated: SyntaxError.Kind,
		heredoc: HeredocText? = nil
	) throws -> TermResult {
		var segments: [StringSegment] = []
		var text = String.UnicodeScalarView()
		var depth = 1
		// A local copy, so that the closure below does not hold on to the parser.
		let environment = self.environment

		while true {
			if let heredoc {
				if lexer.position >= heredoc.end {
					break
				}
				// At the start of a line the indentation of the closing line goes.
				let lineStart = lexer.position
				if lineStart == heredoc.start || CharacterClass.isVerticalWhitespace(lexer.scalar(at: lineStart - 1)) {
					while lexer.position - lineStart < heredoc.indentation
						&& CharacterClass.isHorizontalWhitespace(lexer.peek())
					{
						lexer.advance()
					}
				}
			}
			if lexer.isAtEnd {
				throw makeError(unterminated, at: lexer.position)
			}
			let position = lexer.position
			let scalar = lexer.peek()

			// The delimiters come first: braces that delimit the text are not
			// blocks, and a quote that delimits it ends it.
			if heredoc == nil && delimiters.closes(scalar) && lexer.run(of: scalar, hasLength: delimiters.width) {
				depth -= 1
				lexer.advance(delimiters.width)
				if depth == 0 {
					break
				}
				for _ in 0..<delimiters.width {
					text.append(delimiters.closer)
				}
				continue
			}
			if heredoc == nil && delimiters.nests && scalar == delimiters.opener
				&& lexer.run(of: delimiters.opener, hasLength: delimiters.width)
			{
				depth += 1
				lexer.advance(delimiters.width)
				for _ in 0..<delimiters.width {
					text.append(delimiters.opener)
				}
				continue
			}

			var interpolated: StringSegment? = nil
			switch language {
			case .verbatim:
				text.append(scalar)
				lexer.advance()
			case .single:
				let next = lexer.peek(1)
				if scalar == "\\" && (next == "\\" || delimiters.closes(next) || next == delimiters.opener) {
					text.append(next)
					lexer.advance(2)
				} else if scalar == "\\" && startsEmbeddedQuote(at: position + 1) {
					throw notYetImplemented("Quoting forms embedded in a string with \\q", at: position)
				} else {
					text.append(scalar)
					lexer.advance()
				}
			case .double:
				switch scalar {
				case "\\":
					let replacement = try lexer.scanBackslashSequence(
						characterNamed: { environment.unicodeScalar(named: $0) })
					text.append(contentsOf: replacement.unicodeScalars)
				case "{":
					// The closing brace of the block ends no statement, even at the end of a line.
					let outerMark = statementEndMark
					let block = try parseBlock()
					statementEndMark = outerMark
					interpolated = .block(block)
				case "$":
					if lexer.peek(1) == "{", let nameEnd = lexer.identifierEnd(from: position + 2),
						lexer.scalar(at: nameEnd) == "}"
					{
						// How another language writes a variable next to a word character.
						let name = lexer.source.text(in: (position + 2)..<nameEnd)
						throw makeError(
							.obsolete(old: "${\(name)}", replacement: "{$\(name)}", when: "in Raku"), at: nameEnd + 1)
					}
					if let capture = try parseCaptureVariable() {
						// `$0`, `$<name>`: a capture of the last match.
						interpolated = .expression(try parseInterpolationPostfixes(on: capture))
						break
					}
					guard let variable = lexer.scanVariable() else {
						throw dollarError(at: position)
					}
					let reference = try interpolatedReference(variable)
					interpolated = .expression(try parseInterpolationPostfixes(on: reference))
				case "@", "%":
					// These sigils interpolate only together with a subscript or a call.
					var probe = lexer
					if let variable = probe.scanVariable(), interpolationPostfixFollows(at: probe.position) {
						lexer.position = probe.position
						let reference = try interpolatedReference(variable)
						interpolated = .expression(try parseInterpolationPostfixes(on: reference))
					} else {
						text.append(scalar)
						lexer.advance()
					}
				case "&":
					var probe = lexer
					if probe.scanVariable() != nil && interpolationPostfixFollows(at: probe.position) {
						throw notYetImplemented("Calls of routine variables in strings", at: position)
					}
					text.append(scalar)
					lexer.advance()
				default:
					text.append(scalar)
					lexer.advance()
				}
			}

			if let interpolated {
				if !text.isEmpty {
					segments.append(.literal(String(text)))
					text = String.UnicodeScalarView()
				}
				segments.append(interpolated)
			}
		}

		let range = SourceRange(start, lexer.position)
		if segments.isEmpty {
			return TermResult(expression: Expr(kind: .string(String(text)), range: range))
		}
		if !text.isEmpty {
			segments.append(.literal(String(text)))
		}
		return TermResult(expression: Expr(kind: .interpolated(segments), range: range))
	}

	/// True when `q` or `qq` and an opening bracket stand at `index`: after a
	/// backslash in a string without interpolation, that embeds a quoting form.
	func startsEmbeddedQuote(at index: Int) -> Bool {
		guard lexer.scalar(at: index) == "q" else {
			return false
		}
		let bracket = lexer.scalar(at: index + 1) == "q" ? lexer.scalar(at: index + 2) : lexer.scalar(at: index + 1)
		return Parser.closingDelimiter(for: bracket) != nil
	}

	// MARK: Interpolation

	/// Parses what is applied to a variable in a string: subscripts, calls
	/// and method calls, as long as each of them ends in a bracket. The
	/// cursor is just past the variable.
	mutating func parseInterpolationPostfixes(on base: Expr) throws -> Expr {
		var expression = base
		while true {
			let start = lexer.position
			let operation: PostfixOperation
			switch lexer.peek() {
			case "[":
				operation = try parseSubscript(start: start)
			case "{":
				operation = try parseBraceSubscript(start: start)
			case "<":
				operation = try parseAngleSubscript(start: start)
			case "(":
				let arguments = try parseParenthesizedArguments()
				operation = .invocation(arguments, range: arguments.range)
			case ".":
				if CharacterClass.isOne(lexer.peek(1), of: "[{<") {
					// A subscript written with a dot in front of its bracket.
					lexer.advance()
					continue
				}
				guard methodCallFollows(at: start) else {
					return expression
				}
				lexer.advance()
				if lexer.peek() == "^" {
					// A method of the metaobject.
					lexer.advance()
					let suffix = try parseMethodCallSuffix(dotStart: start)
					if suffix.qualifier != nil {
						throw notYetImplemented("Package-qualified names of metaobject methods", at: start)
					}
					operation = .metaMethodCall(suffix)
				} else {
					operation = .methodCall(try parseMethodCallSuffix(dotStart: start))
				}
			default:
				return expression
			}
			expression = Parser.apply(operation, to: expression)
		}
	}

	/// Builds the node for a variable in a string; the cursor is just past it.
	///
	/// Parentheses directly after a variable with the twigil `.` hold the
	/// arguments of the method it calls; they do not call what it gives.
	mutating func interpolatedReference(_ variable: Variable) throws -> Expr {
		if variable.twigil == .accessor && !variable.isQualified && lexer.peek() == "(" {
			let arguments = try parseParenthesizedArguments()
			return try accessorCall(variable, arguments: arguments)
		}
		return try variableReference(variable)
	}

	/// True when the text at `index`, directly after a variable in a string,
	/// is applied to the variable.
	func interpolationPostfixFollows(at index: Int) -> Bool {
		if CharacterClass.isOne(lexer.scalar(at: index), of: "[{<(") {
			return true
		}
		if lexer.scalar(at: index) == "." && CharacterClass.isOne(lexer.scalar(at: index + 1), of: "[{<") {
			return true
		}
		return methodCallFollows(at: index)
	}

	/// True when a chain of method names that ends in an argument list
	/// starts at `index`. A method name without parentheses at the end of the
	/// chain is text: `"$file.txt"` names no method.
	func methodCallFollows(at index: Int) -> Bool {
		var position = index
		var sawMethod = false
		// A caret after the dot calls a method of the metaobject: `.^name()`.
		while lexer.scalar(at: position) == ".",
			let end = lexer.identifierEnd(from: position + (lexer.scalar(at: position + 1) == "^" ? 2 : 1))
		{
			position = end
			// A type in front of the name, as in `.Foo::bar`, is part of the call.
			while lexer.scalar(at: position) == ":" && lexer.scalar(at: position + 1) == ":",
				let partEnd = lexer.identifierEnd(from: position + 2)
			{
				position = partEnd
			}
			sawMethod = true
		}
		return sawMethod && lexer.scalar(at: position) == "("
	}

	/// The error for a `$` in a string that is not followed by a variable name.
	func dollarError(at position: Int) -> SyntaxError {
		let next = lexer.scalar(at: position + 1)
		// Forms of variables and contextualizers that are not names.
		if CharacterClass.isDigit(next) || CharacterClass.isOne(next, of: "({/!<*?.^:=~$@%&") {
			return notYetImplemented("Special variables and contextualizers in strings", at: position)
		}
		return makeError(.nonVariableDollar, at: position)
	}

	// MARK: Word lists

	/// Parses a list of words in angle brackets; the cursor is on the opening bracket.
	///
	/// Whitespace separates the words and nothing interpolates. Angle
	/// brackets inside the list nest and stay part of their word; a backslash
	/// keeps a bracket or another backslash from counting.
	mutating func parseWordList() throws -> TermResult {
		let start = lexer.position
		if lexer.peek(1) == "<" {
			throw notYetImplemented("Quoted word lists that interpolate", at: start)
		}
		if lexer.peek(1) == ">" {
			throw makeError(
				.obsolete(
					old: "<>",
					replacement: "lines() to read input, ('') to represent a null string or () to represent an empty list",
					when: "in Raku"),
				at: start + 2)
		}
		let words = try scanAngleWords()
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .wordList(WordList(words: words)), range: range))
	}

	/// Reads the words between angle brackets; the cursor is on the opening bracket.
	mutating func scanAngleWords() throws -> [String] {
		let line = lexer.source.line(at: lexer.position)
		lexer.advance()

		var words: [String] = []
		var word = String.UnicodeScalarView()
		var depth = 1
		while true {
			if lexer.isAtEnd {
				throw makeError(.failGoal(dba: "quote words", goal: "'>'", lineReal: line), at: lexer.position)
			}
			let scalar = lexer.peek()
			if scalar == "\\" && CharacterClass.isOne(lexer.peek(1), of: "\\<>") {
				word.append(lexer.peek(1))
				lexer.advance(2)
				continue
			}
			if scalar == ">" {
				depth -= 1
				if depth == 0 {
					lexer.advance()
					break
				}
			} else if scalar == "<" {
				depth += 1
			}
			if CharacterClass.isWhitespace(scalar) {
				if !word.isEmpty {
					words.append(String(word))
					word = String.UnicodeScalarView()
				}
			} else {
				word.append(scalar)
			}
			lexer.advance()
		}
		if !word.isEmpty {
			words.append(String(word))
		}
		return words
	}
}
