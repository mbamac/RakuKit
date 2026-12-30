// String literals and the quoting forms.
//
// Quoting belongs to the parser, not the lexer: an interpolated part is an
// expression, and where it ends is only known by parsing it.
//
// Every form is the same loop over the text between two delimiters. What
// differs is the language of the text: which backslash sequences count,
// what interpolates, and what is made of the text afterwards. The language
// is a set of switches; a keyword chooses a starting set and adverbs turn
// single switches on and off.

extension Parser {
	/// The language a quoted text is written in and what becomes of the text.
	struct QuoteLanguage: Equatable {
		/// How the text is cut into words.
		enum Words: Equatable {
			/// The text is one string.
			case none
			/// Whitespace separates the words, whatever stands around it.
			case plain
			/// Whitespace separates the words, except inside quotes within the text.
			case protected
		}

		/// A backslash protects another backslash and the delimiters, and
		/// `\q…` embeds another quoting form (`:q`).
		var quoteEscapes = false
		/// Backslash sequences are replaced (`:b`).
		var backslash = false
		/// Variables with the sigil `$` interpolate (`:s`).
		var scalar = false
		/// Variables with the sigil `@` interpolate when a bracket ends them (`:a`).
		var array = false
		/// Variables with the sigil `%` interpolate when a bracket ends them (`:h`).
		var hash = false
		/// Calls written with `&` interpolate (`:f`).
		var function = false
		/// Blocks interpolate (`:c`).
		var closure = false
		/// How the text is cut into words (`:w`, `:ww`).
		var words = Words.none
		/// A word that reads as a number is the number and its text at
		/// once, and a single word stands for itself instead of a list (`:v`).
		var values = false
		/// The text is a command to run (`:x`).
		var command = false
		/// The text stands on the lines after this one (`:to`).
		var heredoc = false
		/// The language of single or of double quotes has been chosen, by
		/// the keyword or by an adverb; it can be chosen only once.
		var hasBase = false

		/// Every character stands for itself (`Q`).
		static let verbatim = QuoteLanguage()
		/// A backslash only protects another backslash and the delimiters (`q` and single quotes).
		static let single = QuoteLanguage(quoteEscapes: true, hasBase: true)
		/// Backslash sequences are replaced, variables and blocks interpolate (`qq` and double quotes).
		static let double = QuoteLanguage(
			backslash: true, scalar: true, array: true, hash: true, function: true, closure: true, hasBase: true)

		/// Why an adverb may not be applied, or nil when it may: the
		/// adverbs that choose the language of single or of double quotes
		/// cannot be negated and come too late once either is chosen.
		func refusal(ofAdverb adverb: String, on: Bool) -> String? {
			let short: String
			switch adverb {
			case "q", "single": short = ":q"
			case "qq", "double": short = ":qq"
			default: return nil
			}
			if hasBase {
				return "Too late for \(short)"
			}
			return on ? nil : "Cannot negate \(short) adverb"
		}

		/// Turns the switch an adverb names on or off.
		/// - Returns: False for a name that is no adverb of quoting.
		mutating func apply(adverb: String, on: Bool) -> Bool {
			switch adverb {
			case "q", "single":
				quoteEscapes = on
				hasBase = true
			case "qq", "double":
				hasBase = true
				backslash = on
				scalar = on
				array = on
				hash = on
				function = on
				closure = on
			case "b", "backslash":
				backslash = on
			case "s", "scalar":
				scalar = on
			case "a", "array":
				array = on
			case "h", "hash":
				hash = on
			case "f", "function":
				function = on
			case "c", "closure":
				closure = on
			case "w", "words":
				words = on ? .plain : .none
			case "ww", "quotewords":
				words = on ? .protected : .none
			case "v", "val":
				values = on
			case "x", "exec":
				command = on
			case "to", "heredoc":
				heredoc = on
			default:
				return false
			}
			return true
		}
	}

	/// The adverbs that may be written directly after a quoting keyword,
	/// without a colon: `qw`, `Qb`, `qqx`.
	static let quoteKeywordSuffixes: Set<String> = ["w", "ww", "x", "to", "s", "a", "h", "f", "c", "b"]

	/// The language a quoting keyword starts with: `Q`, `q` or `qq`, alone
	/// or with one short adverb directly after it. Nil for any other word.
	static func quoteKeywordLanguage(_ word: String) -> QuoteLanguage? {
		var language: QuoteLanguage
		var suffix: Substring
		if word.hasPrefix("qq") {
			language = .double
			suffix = word.dropFirst(2)
		} else if word.hasPrefix("q") {
			language = .single
			suffix = word.dropFirst(1)
		} else if word.hasPrefix("Q") {
			language = .verbatim
			suffix = word.dropFirst(1)
		} else {
			return nil
		}
		if suffix.isEmpty {
			return language
		}
		guard quoteKeywordSuffixes.contains(String(suffix)), language.apply(adverb: String(suffix), on: true) else {
			return nil
		}
		return language
	}

	/// The routine that makes the value of a list of quoted words. Its first
	/// argument says whether words become values; the others are the words
	/// and what ``quoteSplitRoutine`` gives.
	static let quoteWordsRoutine = "QUOTEWORDS"
	/// The routine that cuts the text of its argument into words.
	static let quoteSplitRoutine = "QUOTESPLIT"
	/// The routine that runs its argument as a command and gives what the command writes.
	static let quoteCommandRoutine = "QX"

	/// How wide a tab is when the indentation of text announced with `:to` is taken away.
	static let tabStop = 8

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

	/// A part of a quoted text as it was read.
	enum QuotePart {
		/// Text taken as written, with escape sequences already replaced.
		case text(String)
		/// Something that interpolates: an expression or a block.
		case segment(StringSegment)
		/// A quoted string inside a list of words: one word, whatever it holds.
		case quoted(Expr)
		/// A pair written with a colon inside a list of words: the pair itself.
		case pair(Expr)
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
		return Brackets.closer(for: opener)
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

	/// Parses a quoting form that starts with a keyword, such as `q{…}`,
	/// `qq:w /…/` or `Q :to 'END'`; the cursor is on the keyword.
	///
	/// Adverbs may follow the keyword, each after optional space. Any
	/// character that is neither a word character nor space can delimit
	/// the text, after optional space. A bracket is closed by its
	/// counterpart, and repeating it (`q{{…}}`) lets the text hold single
	/// brackets that do not balance. A parenthesis directly after the keyword
	/// makes it a routine call instead.
	/// - Parameters:
	///   - language: What the keyword starts with.
	///   - keywordEnd: The offset just past the keyword.
	///   - isEmbedded: The form stands after a backslash inside another
	///     quoted text; what the program has declared under the keyword
	///     does not matter there.
	/// - Returns: The value, or nil (with the cursor unmoved) when the word is not a quoting keyword here.
	mutating func parseKeywordQuote(
		_ language: QuoteLanguage, keywordEnd: Int, isEmbedded: Bool = false
	) throws -> TermResult? {
		let start = lexer.position
		let keyword = lexer.source.text(in: start..<keywordEnd)
		var language = language
		if !isEmbedded {
			// An apostrophe the word did not take in (no letter follows
			// it) is a delimiter like any other.
			guard isKeywordEnd(at: keywordEnd) || lexer.scalar(at: keywordEnd) == "'" else {
				return nil
			}
			// A program that declares the word means its own symbol by it,
			// unless an adverb shows that the quoting form is meant.
			if lexer.scalar(at: keywordEnd) != ":" && environment.classify(Name(keyword)) != .unknown {
				return nil
			}
		}

		var index = keywordEnd
		var sawAdverb = false
		while true {
			var probe = index
			while CharacterClass.isWhitespace(lexer.scalar(at: probe)) {
				probe += 1
			}
			if lexer.scalar(at: probe) == ":" {
				let isNegated = lexer.scalar(at: probe + 1) == "!"
				let nameStart = probe + (isNegated ? 2 : 1)
				if let nameEnd = lexer.identifierEnd(from: nameStart) {
					let adverb = lexer.source.text(in: nameStart..<nameEnd)
					if let refusal = language.refusal(ofAdverb: adverb, on: !isNegated) {
						throw makeError(.adHoc(payload: refusal), at: nameEnd)
					}
					guard language.apply(adverb: adverb, on: !isNegated) else {
						throw makeError(
							.adHoc(payload: "Unsupported adverb '\(adverb)' on the quoting construct '\(keyword)'"),
							at: nameEnd)
					}
					index = nameEnd
					sawAdverb = true
					continue
				}
			}
			index = probe
			break
		}

		let opener = lexer.scalar(at: index)
		if index >= lexer.source.count || CharacterClass.isWord(opener) {
			if sawAdverb {
				throw makeError(.malformed(what: "quoting construct"), at: index)
			}
			return nil
		}
		if opener == "#" {
			throw makeError(.adHoc(payload: "# not allowed as delimiter"), at: index)
		}
		if Brackets.isCloser(opener) {
			throw makeError(.adHoc(payload: "Use of a closing delimiter for an opener is reserved"), at: index)
		}
		if language.heredoc {
			return try parseHeredoc(language, start: start, delimiterAt: index)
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
		/// How many columns of indentation the closing line has; as
		/// many are taken away from the start of every line of the text.
		var indentation: Int
	}

	/// Parses the word that ends text announced with `:to` and the text
	/// itself, as in `qq:to/END/`: the lines after the line the form
	/// stands in, up to a line that holds nothing but the word between
	/// the delimiters. The cursor ends up just past the closing delimiter;
	/// the lines of the text are skipped when the line has been read.
	///
	/// A line indented less than the closing line gives up what
	/// indentation it has.
	/// - Parameters:
	///   - start: Where the keyword starts.
	///   - index: Where the delimiter in front of the word stands.
	mutating func parseHeredoc(_ language: QuoteLanguage, start: Int, delimiterAt index: Int) throws -> TermResult {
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
				var offset = lineStart
				while CharacterClass.isHorizontalWhitespace(lexer.scalar(at: offset)) {
					indentation += Parser.indentationWidth(of: lexer.scalar(at: offset), atColumn: indentation)
					offset += 1
				}
				found = (HeredocText(start: textStart, end: lineStart, indentation: indentation), end)
				break
			}
			lineStart = offsetAfterLineBreak(at: end)
		}
		guard let found else {
			throw makeError(missing, at: min(textStart, lexer.source.count))
		}

		// The text belongs to the place where the line ends. A scope that
		// closes between the form and the end of the line is gone by then,
		// and so are the variables declared in it.
		var depth = 0
		var closedScopes = 0
		for offset in afterForm..<lineEnd {
			let scalar = lexer.scalar(at: offset)
			if scalar == "{" {
				depth += 1
			} else if scalar == "}" {
				if depth > 0 {
					depth -= 1
				} else {
					closedScopes += 1
				}
			}
		}
		let outerHidden = hiddenVariables
		for facts in scopeFacts.suffix(min(closedScopes, scopeFacts.count - 1)) {
			hiddenVariables.formUnion(facts.variables)
		}

		lexer.position = textStart
		let outerMark = statementEndMark
		let parts = try scanQuotedText(
			language, QuoteDelimiters(opener: opener, closer: closer, width: 1), unterminated: missing,
			heredoc: found.text)
		statementEndMark = outerMark
		hiddenVariables = outerHidden
		lexer.position = afterForm
		lexer.textRegions.ends[lineEnd] = found.closingLineEnd
		return TermResult(expression: quoteExpression(language, parts, range: SourceRange(start, afterForm)))
	}

	/// How many columns a character of indentation takes when it stands at
	/// `column`: a tab reaches to the next tab stop, anything else is one.
	static func indentationWidth(of scalar: Unicode.Scalar, atColumn column: Int) -> Int {
		return scalar == "\t" ? tabStop - column % tabStop : 1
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

	/// Parses quoted text up to its closing delimiter and builds its value;
	/// the cursor is just past the opening delimiter.
	/// - Parameters:
	///   - start: Where the whole literal starts.
	///   - unterminated: The error for a text that never ends.
	mutating func parseQuotedText(
		_ language: QuoteLanguage,
		_ delimiters: QuoteDelimiters,
		start: Int,
		unterminated: SyntaxError.Kind
	) throws -> TermResult {
		let parts = try scanQuotedText(language, delimiters, unterminated: unterminated)
		return TermResult(expression: quoteExpression(language, parts, range: SourceRange(start, lexer.position)))
	}

	/// Reads quoted text up to its closing delimiter; the cursor is just past the opening one.
	/// - Parameters:
	///   - unterminated: The error for a text that never ends.
	///   - heredoc: For text announced with `:to`: where it stands. The
	///     delimiters then mean nothing in the text, and the cursor, which
	///     is on the start of the text, ends up on the start of its closing line.
	/// - Returns: The parts of the text in order; two texts never follow each other.
	mutating func scanQuotedText(
		_ language: QuoteLanguage,
		_ delimiters: QuoteDelimiters,
		unterminated: SyntaxError.Kind,
		heredoc: HeredocText? = nil
	) throws -> [QuotePart] {
		var parts: [QuotePart] = []
		var text = String.UnicodeScalarView()
		var depth = 1
		let outerAnglesClose = anglesCloseQuote
		anglesCloseQuote = heredoc == nil && (delimiters.closes(">") || delimiters.closes("»"))
		defer {
			anglesCloseQuote = outerAnglesClose
		}
		// A local copy, so that the closures below do not hold on to the parser.
		let environment = self.environment

		/// Puts a part that is no text after the text read so far.
		func append(_ part: QuotePart) {
			if !text.isEmpty {
				parts.append(.text(String(text)))
				text = String.UnicodeScalarView()
			}
			parts.append(part)
		}

		while true {
			if let heredoc {
				if lexer.position >= heredoc.end {
					break
				}
				// At the start of a line the indentation of the closing line goes.
				let lineStart = lexer.position
				if lineStart == heredoc.start || CharacterClass.isVerticalWhitespace(lexer.scalar(at: lineStart - 1)) {
					var column = 0
					while column < heredoc.indentation && CharacterClass.isHorizontalWhitespace(lexer.peek()) {
						column += Parser.indentationWidth(of: lexer.peek(), atColumn: column)
						lexer.advance()
					}
					// A tab that reaches past the indentation leaves the
					// columns it has too many.
					while column > heredoc.indentation {
						text.append(" ")
						column -= 1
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

			if language.words == .protected {
				// Quotes keep what they hold together as one word, a
				// comment is space, and a pair is a pair.
				let typographic = Parser.typographicQuotes[scalar]
				if scalar == "'" || scalar == "\"" || typographic != nil {
					let outerMark = statementEndMark
					let quoted: TermResult
					if let typographic {
						quoted = try parseTypographicQuote(typographic)
					} else {
						quoted = scalar == "'" ? try parseSingleQuoted() : try parseDoubleQuoted()
					}
					statementEndMark = outerMark
					append(.quoted(quoted.expression))
					continue
				}
				if scalar == "#" {
					try lexer.skipWhitespace()
					text.append(" ")
					continue
				}
				if scalar == ":" && adverbFollows(at: position) {
					let outerMark = statementEndMark
					let pair = try parseColonPair()
					statementEndMark = outerMark
					append(.pair(Expr(kind: .pair(pair), range: SourceRange(position, lexer.position))))
					continue
				}
			}

			if scalar == "\\" {
				if language.backslash {
					let replacement = try lexer.scanBackslashSequence(
						characterNamed: { environment.unicodeScalar(named: $0) },
						sequenceNamed: { environment.unicodeSequence(named: $0) })
					text.append(contentsOf: replacement.unicodeScalars)
					continue
				}
				if language.quoteEscapes {
					let next = lexer.peek(1)
					if next == "\\" || delimiters.closes(next) || next == delimiters.opener {
						text.append(next)
						lexer.advance(2)
						continue
					}
					if let embedded = try parseEmbeddedQuote(at: position + 1, inside: delimiters) {
						append(.segment(.expression(embedded)))
						continue
					}
				}
				text.append(scalar)
				lexer.advance()
				continue
			}

			var interpolated: StringSegment? = nil
			// The parts of a text stand side by side: the text is as tall
			// as its tallest part, so each part is counted from zero.
			let outerHeight = nestedHeight
			nestedHeight = 0
			defer {
				nestedHeight = max(outerHeight, nestedHeight)
			}
			switch scalar {
			case "{" where language.closure:
				// The closing brace of the block ends no statement, even at the end of a line.
				let outerMark = statementEndMark
				nextBlockTakesNoPlaceholders = true
				let block = try parseBlock()
				statementEndMark = outerMark
				interpolated = .block(block)
			case "$" where language.scalar:
				if lexer.peek(1) == "{", let nameEnd = lexer.identifierEnd(from: position + 2),
					lexer.scalar(at: nameEnd) == "}"
				{
					// How another language writes a variable next to a word character.
					let name = lexer.source.text(in: (position + 2)..<nameEnd)
					throw makeError(
						.obsolete(old: "${\(name)}", replacement: "{$\(name)}", when: "in Raku"), at: nameEnd + 1)
				}
				if lexer.peek(1) == "{", let obsolete = obsoleteBracedSigil(at: position, inString: true) {
					throw obsolete
				}
				if lexer.peek(1) == "(" {
					interpolated = .expression(try parseInterpolatedContextualizer())
					break
				}
				if let capture = try parseCaptureVariable() {
					// `$0`, `$<name>`: a capture of the last match.
					interpolated = .expression(try parseInterpolationPostfixes(on: capture))
					break
				}
				if lexer.peek(1) == ":" && lexer.peek(2) == ":" && lexer.peek(3) == "(" {
					// `$::($name)`: a variable found by a name that is computed.
					lexer.advance()
					let walked = try parseWalkedName(sigil: .scalar, twigil: nil, start: position).expression
					interpolated = .expression(try parseInterpolationPostfixes(on: walked))
					break
				}
				guard var variable = lexer.scanVariable() else {
					if sigilChainEnd(at: position) != nil {
						// `$@a`, `$$x`: a sigil that says how to take a variable.
						interpolated = .expression(try parseInterpolationPostfixes(on: try parseSigilChain()))
						break
					}
					throw dollarError(at: position)
				}
				try takeNamePairs(of: &variable)
				let reference = try interpolatedReference(variable)
				interpolated = .expression(try parseInterpolationPostfixes(on: reference))
			case "@" where language.array, "%" where language.hash, "&" where language.function:
				// These sigils interpolate only together with a subscript or a
				// call. That holds for parentheses after the sigil as well:
				// `@(1, 2)` is text, `@(1, 2)[0]` is not.
				if scalar == "@" && lexer.peek(1) == "{", let obsolete = obsoleteBracedSigil(at: position, inString: true) {
					throw obsolete
				}
				if scalar != "&" && lexer.peek(1) == "(" {
					if let close = closingParenthesis(from: position + 1), interpolationPostfixFollows(at: close + 1) {
						interpolated = .expression(try parseInterpolatedContextualizer())
					} else {
						text.append(scalar)
						lexer.advance()
					}
					break
				}
				var probe = lexer
				if let variable = probe.scanVariable(), interpolationPostfixFollows(at: probe.position) {
					lexer.position = probe.position
					let reference = try interpolatedReference(variable)
					interpolated = .expression(try parseInterpolationPostfixes(on: reference))
				} else if scalar != "&", probe.position == position, let chainEnd = sigilChainEnd(at: position),
					interpolationPostfixFollows(at: chainEnd)
				{
					// `@$x[]`: a sigil that says how to take a variable.
					interpolated = .expression(try parseInterpolationPostfixes(on: try parseSigilChain()))
				} else {
					text.append(scalar)
					lexer.advance()
				}
			default:
				text.append(scalar)
				lexer.advance()
			}

			if let interpolated {
				append(.segment(interpolated))
			}
		}

		if !text.isEmpty {
			parts.append(.text(String(text)))
		}
		return parts
	}

	/// Where a variable with sigils in front of it ends, as in `$@a` or
	/// `@$x`: one or more sigils, then a variable. Nil when the text at
	/// `index` is not of that form.
	func sigilChainEnd(at index: Int) -> Int? {
		var probe = lexer
		probe.position = index
		while let sigil = Sigil(scalar: probe.peek()), sigil != .code, Sigil(scalar: probe.peek(1)) != nil {
			probe.advance()
			var inner = probe
			if inner.scanVariable() != nil {
				return inner.position
			}
		}
		return nil
	}

	/// Parses a variable with sigils in front of it inside a string; the
	/// cursor is on the first sigil, and ``sigilChainEnd(at:)`` has found
	/// the form. Each sigil says how to take what stands after it.
	mutating func parseSigilChain() throws -> Expr {
		let start = lexer.position
		var sigils: [Sigil] = []
		var variable: Variable? = nil
		while variable == nil, let sigil = Sigil(scalar: lexer.peek()) {
			sigils.append(sigil)
			lexer.advance()
			var probe = lexer
			if let scanned = probe.scanVariable() {
				lexer.position = probe.position
				variable = scanned
			}
		}
		guard let variable else {
			throw makeError(.nonVariableDollar, at: start)
		}
		// The tree grows here without the parser descending: a node for
		// the sigil and one for what it takes.
		nestedHeight += 2 * sigils.count
		try refuseTallTree(nestedHeight)
		var expression = try interpolatedReference(variable)
		for (offset, sigil) in sigils.enumerated().reversed() {
			let range = SourceRange(start + offset, lexer.position)
			let statement = Statement(kind: .expression(expression), range: expression.range)
			let content = Expr(kind: .parentheses([statement]), range: expression.range)
			expression = Expr(kind: .contextualizer(Contextualizer(sigil: sigil, content: content)), range: range)
		}
		return expression
	}

	/// The offset of the parenthesis that closes the one at `open`, found
	/// by counting parentheses and stepping over quoted strings; nil when
	/// none does. This only looks ahead: what the parentheses hold is
	/// parsed afterwards, if at all.
	func closingParenthesis(from open: Int) -> Int? {
		var depth = 0
		var index = open
		while index < lexer.source.count {
			let scalar = lexer.scalar(at: index)
			if scalar == "(" {
				depth += 1
			} else if scalar == ")" {
				depth -= 1
				if depth == 0 {
					return index
				}
			} else if scalar == "'" || scalar == "\"" {
				index += 1
				while index < lexer.source.count && lexer.scalar(at: index) != scalar {
					index += lexer.scalar(at: index) == "\\" ? 2 : 1
				}
			}
			index += 1
		}
		return nil
	}

	/// Parses a sigil and the parentheses directly after it inside a
	/// string, as in `"$(1 + 2)"`, with what is applied to them; the cursor
	/// is on the sigil. With `$` the parentheses alone interpolate; the
	/// caller sees to it that the other sigils have something applied.
	mutating func parseInterpolatedContextualizer() throws -> Expr {
		let start = lexer.position
		guard let sigil = Sigil(scalar: lexer.peek()) else {
			throw makeError(.nonVariableDollar, at: start)
		}
		lexer.advance()
		// The closing parenthesis ends no statement, even at the end of a line.
		let outerMark = statementEndMark
		let content = try parseParenthesizedTerm(runsStatements: true).expression
		statementEndMark = outerMark
		let node = Contextualizer(sigil: sigil, content: content)
		let expression = Expr(kind: .contextualizer(node), range: SourceRange(start, lexer.position))
		return try parseInterpolationPostfixes(on: expression)
	}

	/// Parses a quoting form embedded with a backslash in a text that does
	/// not interpolate otherwise, as in `'cost: \qq[$price]'`. The cursor is
	/// on the backslash and ends up just past the form.
	///
	/// A bracket after the keyword and its adverbs always opens the form.
	/// Any other delimiter does so only when it stands a second time on the
	/// line: a backslash in front of the letter is far more often just that.
	/// - Parameters:
	///   - index: Where the keyword would start: just past the backslash.
	///   - delimiters: What encloses the text the form stands in.
	/// - Returns: The value of the form, or nil (with the cursor unmoved) when none starts there.
	mutating func parseEmbeddedQuote(at index: Int, inside delimiters: QuoteDelimiters) throws -> Expr? {
		guard let wordEnd = lexer.identifierEnd(from: index),
			let language = Parser.quoteKeywordLanguage(lexer.source.text(in: index..<wordEnd))
		else {
			return nil
		}
		var probe = wordEnd
		while lexer.scalar(at: probe) == ":",
			let adverbEnd = lexer.identifierEnd(from: probe + (lexer.scalar(at: probe + 1) == "!" ? 2 : 1))
		{
			probe = adverbEnd
		}
		let opener = lexer.scalar(at: probe)
		if probe >= lexer.source.count || CharacterClass.isWord(opener) || CharacterClass.isWhitespace(opener)
			|| delimiters.closes(opener) || Brackets.isCloser(opener) || opener == "#"
		{
			return nil
		}
		if Parser.closingDelimiter(for: opener) == nil {
			var again = probe + 1
			while again < lexer.source.count && lexer.scalar(at: again) != opener
				&& !CharacterClass.isVerticalWhitespace(lexer.scalar(at: again))
			{
				again += 1
			}
			guard lexer.scalar(at: again) == opener, again < lexer.source.count else {
				return nil
			}
		}
		let backslash = lexer.position
		lexer.position = index
		let outerMark = statementEndMark
		guard let term = try parseKeywordQuote(language, keywordEnd: wordEnd, isEmbedded: true) else {
			lexer.position = backslash
			return nil
		}
		statementEndMark = outerMark
		return term.expression
	}

	// MARK: Values of quoted text

	/// Builds the value of a quoted text from its parts: a string, a list
	/// of words, or the output of a command.
	func quoteExpression(_ language: QuoteLanguage, _ parts: [QuotePart], range: SourceRange) -> Expr {
		if language.command {
			return Parser.routineCall(Parser.quoteCommandRoutine, [Parser.stringExpression(parts, range: range)], range: range)
		}
		if language.words == .none {
			return Parser.stringExpression(parts, range: range)
		}
		return Parser.wordsExpression(language, parts, range: range)
	}

	/// The parts of a quoted text as one string.
	static func stringExpression(_ parts: [QuotePart], range: SourceRange) -> Expr {
		var segments: [StringSegment] = []
		for part in parts {
			switch part {
			case .text(let text):
				segments.append(.literal(text))
			case .segment(let segment):
				segments.append(segment)
			case .quoted(let expression), .pair(let expression):
				segments.append(.expression(expression))
			}
		}
		if segments.isEmpty {
			return Expr(kind: .string(""), range: range)
		}
		if segments.count == 1, case .literal(let text) = segments[0] {
			return Expr(kind: .string(text), range: range)
		}
		return Expr(kind: .interpolated(segments), range: range)
	}

	/// The parts of a quoted text as a list of words.
	///
	/// Words that are all written out and become values are the same node
	/// angle brackets give. Everything else is put together when the
	/// program runs: the routine named by ``quoteWordsRoutine`` gets the
	/// words in order, and what interpolates goes through the routine named
	/// by ``quoteSplitRoutine`` first, which cuts its text into words.
	/// Without quote protection the whole text is put together and then
	/// cut; with it, every part is cut on its own, so that text next to an
	/// interpolated value stays a word of its own.
	static func wordsExpression(_ language: QuoteLanguage, _ parts: [QuotePart], range: SourceRange) -> Expr {
		var items: [Expr] = []
		var writtenWords: [String]? = []
		let isWritten = !parts.contains {
			if case .text = $0 {
				return false
			}
			return true
		}
		if language.words == .plain && !isWritten {
			items.append(routineCall(quoteSplitRoutine, [stringExpression(parts, range: range)], range: range))
			writtenWords = nil
		} else {
			for part in parts {
				switch part {
				case .text(let text):
					for word in words(of: text) {
						items.append(Expr(kind: .string(word), range: range))
						writtenWords?.append(word)
					}
				case .segment(let segment):
					let text = Expr(kind: .interpolated([segment]), range: range)
					items.append(routineCall(quoteSplitRoutine, [text], range: range))
					writtenWords = nil
				case .quoted(let expression):
					items.append(expression)
					writtenWords = nil
				case .pair(let expression):
					// In parentheses the pair is a value, not a named argument.
					let statement = Statement(kind: .expression(expression), range: expression.range)
					items.append(Expr(kind: .parentheses([statement]), range: expression.range))
					writtenWords = nil
				}
			}
		}
		if let writtenWords, language.values {
			return Expr(kind: .wordList(WordList(words: writtenWords)), range: range)
		}
		let flag = Expr(kind: .termName(Name(language.values ? "True" : "False")), range: SourceRange(range.lowerBound, range.lowerBound))
		return routineCall(quoteWordsRoutine, [flag] + items, range: range)
	}

	/// The words of a text: what whitespace separates.
	static func words(of text: String) -> [String] {
		var words: [String] = []
		var word = String.UnicodeScalarView()
		for scalar in text.unicodeScalars {
			if CharacterClass.isWordSeparator(scalar) {
				if !word.isEmpty {
					words.append(String(word))
					word = String.UnicodeScalarView()
				}
			} else {
				word.append(scalar)
			}
		}
		if !word.isEmpty {
			words.append(String(word))
		}
		return words
	}

	/// A call of a built-in routine with arguments passed by position.
	static func routineCall(_ name: String, _ arguments: [Expr], range: SourceRange) -> Expr {
		let list = ArgumentList(arguments: arguments.map { Argument.positional($0) }, range: range)
		let nameRange = SourceRange(range.lowerBound, range.lowerBound)
		return Expr(kind: .call(Call(name: Name(name), nameRange: nameRange, arguments: list)), range: range)
	}

	// MARK: Interpolation

	/// Parses what is applied to a variable in a string: subscripts, calls
	/// and method calls, as long as each of them ends in a bracket. The
	/// cursor is just past the variable.
	mutating func parseInterpolationPostfixes(on base: Expr) throws -> Expr {
		var expression = base
		// Every postfix puts one more node over the expression, without
		// the parser descending for it. What was counted so far is the
		// height of the expression alone: whoever reads the parts of a
		// text counts each part from zero.
		var height = nestedHeight
		// A colon behind the parentheses of a call is text, as in
		// `"$x.name(): $y"`.
		let outerCallEnds = callEndsAtParentheses
		callEndsAtParentheses = true
		defer {
			nestedHeight = max(nestedHeight, height)
			callEndsAtParentheses = outerCallEnds
		}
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
			case "«":
				operation = try parseGuillemetSubscript(start: start)
			case "(":
				let arguments = try parseParenthesizedArguments()
				operation = .invocation(arguments, range: arguments.range)
			case ">", "»":
				// A method called on every element; like any method in a
				// string, it needs its parentheses.
				guard !anglesCloseQuote, let dot = hyperMethodDot(at: start), methodCallFollows(at: dot) else {
					return expression
				}
				lexer.position = dot + 1
				operation = .hyperMethodCall(try parseMethodCallSuffix(dotStart: start))
			case ".":
				if CharacterClass.isOne(lexer.peek(1), of: "[{<«") {
					// A subscript written with a dot in front of its bracket.
					lexer.advance()
					continue
				}
				if quotedMethodCallFollows(at: start) {
					// The name of the method is what the string gives when the program runs.
					lexer.advance()
					let outerMark = statementEndMark
					let quoted = lexer.peek() == "'" ? try parseSingleQuoted() : try parseDoubleQuoted()
					statementEndMark = outerMark
					guard lexer.peek() == "(" else {
						throw makeError(.confused(reason: "Confused"), at: lexer.position)
					}
					let arguments = try parseParenthesizedArguments()
					operation = .indirectMethodCall(
						name: quoted.expression, arguments: arguments, range: SourceRange(start, lexer.position))
					break
				}
				guard methodCallFollows(at: start) else {
					return expression
				}
				if CharacterClass.isOne(lexer.peek(1), of: "?*+") {
					operation = try parseDispatchCall(start: start, mark: lexer.peek(1))
					break
				}
				lexer.advance()
				if lexer.peek() == "^" {
					// A method of the metaobject.
					lexer.advance()
					let suffix = try parseMethodCallSuffix(dotStart: start)
					if suffix.qualifier != nil {
						throw notYetImplemented("Package-qualified names of metaobject methods", at: start)
					}
					try refuseMacroOfMetaobject(suffix.name, at: suffix.nameRange.lowerBound)
					operation = .metaMethodCall(suffix)
				} else {
					let suffix = try parseMethodCallSuffix(dotStart: start)
					try refuseQuestionArguments(suffix)
					operation = .methodCall(suffix)
				}
			default:
				return expression
			}
			expression = Parser.apply(operation, to: expression)
			height += 1
			try refuseTallTree(height)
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
		if CharacterClass.isOne(lexer.scalar(at: index), of: "[{<(«") {
			return true
		}
		if lexer.scalar(at: index) == "." && CharacterClass.isOne(lexer.scalar(at: index + 1), of: "[{<«") {
			return true
		}
		if !anglesCloseQuote, let dot = hyperMethodDot(at: index), methodCallFollows(at: dot) {
			// A method called on every element, as in `@a>>.gist()`.
			return true
		}
		return methodCallFollows(at: index) || quotedMethodCallFollows(at: index)
	}

	/// True when a dot, a method name in quotes and an opening parenthesis
	/// stand at `index`, as in `$x."name"()`. The name may hold neither
	/// space nor a backslash, and the quote that ends it has to stand
	/// directly in front of the parenthesis; otherwise the dot is text.
	func quotedMethodCallFollows(at index: Int) -> Bool {
		guard lexer.scalar(at: index) == "." else {
			return false
		}
		let quote = lexer.scalar(at: index + 1)
		guard quote == "'" || quote == "\"" else {
			return false
		}
		var position = index + 2
		while position < lexer.source.count && lexer.scalar(at: position) != quote {
			let scalar = lexer.scalar(at: position)
			if CharacterClass.isWhitespace(scalar) || scalar == "\\" {
				return false
			}
			position += 1
		}
		return position < lexer.source.count && position > index + 2 && lexer.scalar(at: position + 1) == "("
	}

	/// True when a chain of method names that ends in an argument list
	/// starts at `index`. A method name without parentheses at the end of the
	/// chain is text: `"$file.txt"` names no method.
	func methodCallFollows(at index: Int) -> Bool {
		var position = index
		var sawMethod = false
		// A caret after the dot calls a method of the metaobject: `.^name()`;
		// `?`, `*` and `+` there say how many methods of the name run.
		while lexer.scalar(at: position) == ".",
			let end = lexer.identifierEnd(
				from: position + (CharacterClass.isOne(lexer.scalar(at: position + 1), of: "^?*+") ? 2 : 1))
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
	/// keeps a bracket or another backslash from counting. Doubled
	/// brackets are the form that interpolates.
	mutating func parseWordList() throws -> TermResult {
		let start = lexer.position
		if lexer.peek(1) == "<" {
			return try parseInterpolatingWords()
		}
		if lexer.peek(1) == ">" {
			throw makeError(
				.obsolete(
					old: "<>",
					replacement: "lines() to read input, ('') to represent a null string or () to represent an empty list",
					when: "in Raku"),
				at: start + 2)
		}
		if lexer.matches("<STDIN>") {
			// How another language reads a line of input.
			throw makeError(
				.obsolete(
					old: "<STDIN>", replacement: "$*IN.lines (or add whitespace to suppress warning)", when: "in Raku"),
				at: start + 7)
		}
		let words = try scanAngleWords()
		let range = SourceRange(start, lexer.position)
		var number: WordNumber? = nil
		if words.count == 1, !CharacterClass.isWordSeparator(lexer.scalar(at: start + 1)),
			!CharacterClass.isWordSeparator(lexer.scalar(at: lexer.position - 2))
		{
			// One word from bracket to bracket may be a number alone.
			number = Parser.wordNumber(words[0])
		}
		return TermResult(expression: Expr(kind: .wordList(WordList(words: words, number: number)), range: range))
	}

	/// Parses a list of words in doubled angle brackets or guillemets; the
	/// cursor is on the opening bracket.
	///
	/// The text is that of a string in double quotes. Whitespace separates
	/// the words, quotes inside the list keep their text together, and
	/// what interpolates is cut into words of its own.
	mutating func parseInterpolatingWords() throws -> TermResult {
		let start = lexer.position
		let line = lexer.source.line(at: start)
		let delimiters: QuoteDelimiters
		if lexer.peek() == "«" {
			delimiters = QuoteDelimiters(opener: "«", closer: "»", width: 1)
		} else {
			delimiters = QuoteDelimiters(opener: "<", closer: ">", width: 2)
		}
		var language = QuoteLanguage.double
		language.words = .protected
		language.values = true
		let goal = String(repeating: String(delimiters.closer), count: delimiters.width)
		lexer.advance(delimiters.width)
		// A closing bracket at the end of a line ends no statement.
		let outerMark = statementEndMark
		let term = try parseQuotedText(
			language, delimiters, start: start,
			unterminated: .failGoal(dba: "shell-quote words", goal: "'\(goal)'", lineReal: line))
		statementEndMark = outerMark
		return term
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
			if CharacterClass.isWordSeparator(scalar) {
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
