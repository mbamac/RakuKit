// Regex literals.
//
// A regex has a grammar of its own: word characters stand for themselves,
// whitespace means nothing unless `:s` says otherwise, and every other
// character is syntax or an error. The parser reads it with the same cursor
// as the rest of the program, so a regex can hold quoted strings, variables
// and blocks of code.
//
// The pattern is read by precedence: `||` binds loosest, then `&&`, `|`, `&`,
// and a sequence of quantified atoms binds tightest. What the modifiers
// switch on travels in a `RegexContext`: a bracket starts with a copy of the
// context around it and what it changes ends with it.

/// What the parser knows about the place in a regex it is reading.
struct RegexContext {
	/// How literals and classes are compared: `:i`, `:m`.
	var modifiers = RegexMatchModifiers()
	/// `:r`: quantifiers and groups do not give back what they took.
	var isRatchet = false
	/// `:s`: whitespace after an atom matches whitespace of the text.
	var isSigspace = false
	/// The character that ends the pattern being read.
	var terminator: Unicode.Scalar
	/// The terminators of the patterns around this one, outermost first.
	var outerTerminators: [Unicode.Scalar] = []
	/// The name of the bracket construct being read, for the error about
	/// its missing end; nil for the regex itself.
	var construct: String? = nil
	/// The line the bracket construct was opened on.
	var openLine = 0
	/// True for a regex that is the whole source: it ends where the text ends.
	var endsWithSource = false
}

extension Parser {
	/// The character classes written as a backslash and a lowercase letter;
	/// the uppercase letter is the complement of the class.
	static let regexBackslashClasses: [Unicode.Scalar: RegexBuiltinClass] = [
		"d": .digit, "w": .word, "s": .space, "h": .horizontalSpace, "v": .verticalSpace, "n": .newline,
	]

	/// The single characters written as a backslash and a letter or digit.
	static let regexBackslashCharacters: [Unicode.Scalar: String] = [
		"t": "\t", "r": "\r", "f": "\u{0C}", "e": "\u{1B}", "0": "\u{00}",
	]

	/// Backslash sequences of other regex dialects, with what to write instead.
	static let regexObsoleteBackslashes: [Unicode.Scalar: ObsoleteSequence] = [
		"b": ObsoleteSequence(
			old: "\\b",
			replacement: "<|w> for word boundary (or « and » for left/right boundaries). If you meant the backspace character, quote it (\"\\b\") or use it as inside a character class (<[\\b]>)"),
		"B": ObsoleteSequence(
			old: "\\B",
			replacement: "<!|w> for negated word boundary. If you meant a negated backspace character, use it in a negated character class (<-[\\b]>)"),
		"K": ObsoleteSequence(
			old: "\\K",
			replacement: "<( for discarding text before the capture marker or )> for discarding text after"),
		"A": ObsoleteSequence(old: "\\A as beginning-of-string matcher", replacement: "^"),
		"z": ObsoleteSequence(old: "\\z as end-of-string matcher", replacement: "$"),
		"Z": ObsoleteSequence(old: "\\Z as end-of-string matcher", replacement: "\\n?$"),
		"Q": ObsoleteSequence(old: "\\Q as quotemeta", replacement: "quotes or literal variable match"),
	]

	/// A construct of another regex dialect and what to write instead.
	struct ObsoleteSequence: Sendable {
		var old: String
		var replacement: String
	}

	/// The names of the modifiers a regex can switch inside itself.
	enum RegexModifierName {
		case ignoreCase, ignoreMark, ratchet, sigspace

		init?(_ word: String) {
			switch word {
			case "i", "ignorecase": self = .ignoreCase
			case "m", "ignoremark": self = .ignoreMark
			case "r", "ratchet": self = .ratchet
			case "s", "sigspace": self = .sigspace
			default: return nil
			}
		}
	}

	/// Parses a regex between slashes; the cursor is on the opening slash.
	mutating func parseRegexLiteral() throws -> TermResult {
		let start = lexer.position
		lexer.advance()
		return try parseRegexBody(RegexContext(terminator: "/"), start: start)
	}

	/// The adverbs that say how a match is made, not how the pattern
	/// reads; only `m` takes them. The ordinal ones (`:2nd`) are listed by
	/// their suffix.
	static let matchAdverbs: Set<String> = [
		"g", "global", "ov", "overlap", "ex", "exhaustive", "x", "nth", "st", "nd", "rd", "th",
		"p", "pos", "c", "continue",
	]

	/// The word of the adverb the cursor is on the colon of, without the
	/// `!` or the number in front of it; nil when no word is there.
	func regexAdverbWord() -> String? {
		var index = lexer.position + 1
		if lexer.scalar(at: index) == "!" {
			index += 1
		}
		while CharacterClass.decimalDigitValue(lexer.scalar(at: index)) != nil {
			index += 1
		}
		guard let end = lexer.identifierEnd(from: index) else {
			return nil
		}
		return lexer.source.text(in: index..<end)
	}

	/// Parses `rx` or `m` with its adverbs and its delimited pattern; the
	/// cursor is just past the keyword.
	/// - Parameter isMatch: True for `m`, which also takes the adverbs of a match.
	mutating func parseRegexQuote(start: Int, isMatch: Bool = false) throws -> TermResult {
		var context = RegexContext(terminator: "/")
		while lexer.peek() == ":" {
			let adverb = lexer.position
			if isMatch, let word = regexAdverbWord(), Parser.matchAdverbs.contains(word) {
				throw notYetImplemented("The match adverb ':\(word)'", at: adverb)
			}
			guard try parseRegexModifier(&context) else {
				throw makeError(.adHoc(payload: "Unrecognized regex modifier"), at: adverb)
			}
		}
		skipRegexWhitespace()
		let opener = lexer.peek()
		if lexer.isAtEnd || CharacterClass.isWord(opener) || Brackets.isCloser(opener) {
			throw makeError(.adHoc(payload: "Use of a closing delimiter for an opener is reserved"), at: lexer.position)
		}
		context.terminator = Parser.closingDelimiter(for: opener) ?? opener
		lexer.advance()
		return try parseRegexBody(context, start: start)
	}

	/// The words that open a substitution when a delimiter follows them.
	static let substitutionKeywords: Set<String> = ["s", "ss", "S", "Ss"]

	/// Reads a substitution, as in `s/a/b/` and `s:g/$old/$new/`; the
	/// cursor is just past the keyword.
	///
	/// Substitutions are not carried out yet, and a file that holds one it
	/// never reaches has to load all the same. So the text is only measured
	/// here, by its delimiters, and the term is code that reports the
	/// missing feature when it runs. Nothing between the delimiters is
	/// parsed: whatever it declared or opened would belong to no node of
	/// the tree.
	/// - Parameters:
	///   - start: Where the keyword starts.
	///   - keyword: The keyword as written.
	@inline(never)
	mutating func parseSubstitution(start: Int, keyword: String) throws -> TermResult {
		while lexer.peek() == ":" {
			let adverb = lexer.position
			guard regexAdverbWord() != nil else {
				throw makeError(.adHoc(payload: "Unrecognized regex modifier"), at: adverb)
			}
			lexer.advance()
			while lexer.peek() == "!" || CharacterClass.decimalDigitValue(lexer.peek()) != nil {
				lexer.advance()
			}
			_ = lexer.scanIdentifier()
			if lexer.peek() == "(" {
				do {
					try skipDelimitedText(closer: ")", opener: "(", nestingBraces: false)
				} catch {
					throw makeError(.adHoc(payload: "Unrecognized regex modifier"), at: adverb)
				}
			}
		}
		skipRegexWhitespace()
		let opener = lexer.peek()
		if lexer.isAtEnd || CharacterClass.isWord(opener) || Brackets.isCloser(opener) {
			throw makeError(.adHoc(payload: "Use of a closing delimiter for an opener is reserved"), at: lexer.position)
		}
		let bracketCloser = Parser.closingDelimiter(for: opener)
		do {
			try skipDelimitedText(closer: bracketCloser ?? opener, opener: bracketCloser == nil ? nil : opener, nestingBraces: false)
		} catch {
			throw makeError(.regexUnterminated, at: lexer.position)
		}
		if bracketCloser != nil {
			// Brackets around the pattern leave no delimiter for the
			// replacement, which is then assigned: `s[a] = 'b'`.
			throw notYetImplemented("The quoting construct '\(keyword)' with an assigned replacement", at: start)
		}
		// The pattern ended on the delimiter that opens the replacement.
		// The replacement is a string that may hold code in braces, where
		// the delimiter means what it means in code.
		lexer.position -= 1
		do {
			try skipDelimitedText(closer: opener, opener: nil, nestingBraces: true)
		} catch {
			throw makeError(.malformed(what: "replacement part; couldn't find final \(opener)"), at: lexer.position)
		}
		let range = SourceRange(start, lexer.position)
		let feature = NamedArgument(
			name: "feature", nameRange: range,
			value: Expr(kind: .string("The quoting construct '\(keyword)'"), range: range))
		let exception = MethodCall(
			invocant: Expr(kind: .typeName(Name(parts: ["X", "NYI"])), range: range), name: "new", nameRange: range,
			arguments: ArgumentList(arguments: [.named(feature)], range: range))
		let raised = MethodCall(
			invocant: Expr(kind: .methodCall(exception), range: range), name: "throw", nameRange: range,
			arguments: ArgumentList(arguments: [], range: range))
		return TermResult(expression: Expr(kind: .methodCall(raised), range: range))
	}

	/// Skips a delimited text without reading what it means; the cursor is
	/// on the opening delimiter and ends up just past the closing one.
	///
	/// A backslash takes the character after it along, so an escaped
	/// delimiter closes nothing.
	/// - Parameters:
	///   - closer: The delimiter that ends the text.
	///   - opener: The delimiter that starts it when the two differ; such
	///     delimiters nest. Nil when the same character opens and closes.
	///   - nestingBraces: Braces hold code, in which the closing delimiter ends nothing.
	/// - Throws: ``SkippedTextError`` when the text runs to the end of the
	///   source; the cursor is then at the end.
	mutating func skipDelimitedText(closer: Unicode.Scalar, opener: Unicode.Scalar?, nestingBraces: Bool) throws {
		lexer.advance()
		var depth = 0
		var braces = 0
		while !lexer.isAtEnd {
			let scalar = lexer.peek()
			lexer.advance()
			if scalar == "\\" {
				if !lexer.isAtEnd {
					lexer.advance()
				}
			} else if nestingBraces && scalar == "{" {
				braces += 1
			} else if nestingBraces && scalar == "}" && braces > 0 {
				braces -= 1
			} else if braces > 0 {
				continue
			} else if scalar == closer {
				if depth == 0 {
					return
				}
				depth -= 1
			} else if scalar == opener {
				depth += 1
			}
		}
		throw SkippedTextError()
	}

	/// A text skipped by its delimiters ran to the end of the source. The
	/// caller reports it in the words of the construct it was reading.
	struct SkippedTextError: Error {}

	/// Parses `$0` or `$<name>` outside a pattern: a capture of the last
	/// match, which is `$/[0]` or `$/<name>`.
	/// - Returns: The subscript of `$/`, or nil, with the cursor unmoved,
	///   when the text at the cursor is not of that form.
	mutating func parseCaptureVariable() throws -> Expr? {
		let start = lexer.position
		guard lexer.peek() == "$" else {
			return nil
		}
		var end = start + 1
		let index: Expr
		let kind: SubscriptKind
		if CharacterClass.decimalDigitValue(lexer.scalar(at: end)) != nil {
			while CharacterClass.decimalDigitValue(lexer.scalar(at: end)) != nil {
				end += 1
			}
			let digits = lexer.source.text(in: (start + 1)..<end)
			index = Expr(kind: .integer(IntegerLiteral(digits: digits, radix: 10)), range: SourceRange(start + 1, end))
			kind = .positional
		} else if lexer.scalar(at: end) == "<", let nameEnd = lexer.identifierEnd(from: end + 1),
			lexer.scalar(at: nameEnd) == ">"
		{
			let name = lexer.source.text(in: (end + 1)..<nameEnd)
			end = nameEnd + 1
			index = Expr(kind: .wordList(WordList(words: [name])), range: SourceRange(start + 1, end))
			kind = .associative
		} else {
			return nil
		}
		let match = Variable(sigil: .scalar, name: "/", range: SourceRange(start, start + 1))
		let base = try variableReference(match)
		lexer.position = end
		let subscripted = Subscript(base: base, kind: kind, index: index, bracketRange: SourceRange(start + 1, end))
		return Expr(kind: .subscripted(subscripted), range: SourceRange(start, end))
	}

	/// Notes that a regex holds code: the code finds the match so far in
	/// `$/`, so the routine the regex stands in has to have that variable
	/// even when the program never writes it.
	func noteRegexCode() {
		let position = lexer.position
		_ = environment.isDeclared(Variable(sigil: .scalar, name: "/", range: SourceRange(position, position)))
	}

	/// Parses a block of code inside a regex; the cursor is on its opening brace.
	mutating func parseRegexBlock() throws -> Block {
		noteRegexCode()
		return try parseBlock()
	}

	/// The variable that holds a regex declared under a name. The name of
	/// the variable cannot be written in a program, so it is reached only
	/// through `<name>` and `<&name>` inside a regex.
	static func regexVariable(named name: String, range: SourceRange) -> Variable {
		return Variable(sigil: .scalar, name: "&" + name, range: range)
	}

	/// The use of the regex declared under a name, or nil when no regex of
	/// that name is in scope.
	func regexCallee(named name: String, range: SourceRange) -> Expr? {
		let variable = Parser.regexVariable(named: name, range: range)
		guard environment.isDeclared(variable) else {
			return nil
		}
		return Expr(kind: .variable(variable), range: range)
	}

	/// The expression that gives the rule a name with packages in front
	/// of it stands for, as in `<Outer::Inner::rule>`: the method of that
	/// name the grammar has, looked up where the regex is written. It is
	/// called with the match in progress (``RegexSubrule/calleeIsMethod``).
	/// - Parameters:
	///   - parts: The parts of the name; the last is the rule, the ones
	///     in front of it name the grammar.
	///   - range: The source covered by the assertion.
	@inline(never)
	func qualifiedRegexCallee(_ parts: [String], range: SourceRange) -> Expr {
		let grammar = Name(parts: Array(parts.dropLast()))
		let rule = parts[parts.count - 1]
		// A grammar declared further down is a name the package gets
		// later; what it stands for shows when the program runs.
		var holder = Expr(kind: .typeName(grammar), range: range)
		if environment.classify(grammar) != .type {
			let none = ArgumentList(arguments: [], range: SourceRange(range.upperBound, range.upperBound))
			holder = Expr(kind: .call(Call(name: grammar, nameRange: range, arguments: none)), range: range)
		}
		let wanted = ArgumentList(arguments: [.positional(Expr(kind: .string(rule), range: range))], range: range)
		let lookup = MethodCall(invocant: holder, name: "find_method", nameRange: range, arguments: wanted)
		return Expr(kind: .metaMethodCall(lookup), range: range)
	}

	/// Parses `regex`, `token` or `rule` with a name and a pattern in
	/// braces; the cursor is just past the keyword. The regex is the value
	/// of a variable of its own, declared before the pattern is read so
	/// that the regex can call itself.
	mutating func parseRegexDeclaration(keyword: String, start: Int, scope: DeclarationScope) throws -> TermResult {
		// The regex shows its text from its own keyword on, without the
		// scope declarator that may stand before it.
		let keywordStart = lexer.position - keyword.unicodeScalars.count
		try lexer.skipWhitespace()
		guard let nameEnd = lexer.identifierEnd(from: lexer.position) else {
			if lexer.peek() == "{" {
				return try parseAnonymousRegex(keyword: keyword, start: start, keywordStart: keywordStart)
			}
			throw notYetImplemented("Regexes declared with '\(keyword)' without a name", at: lexer.position)
		}
		let nameRange = SourceRange(lexer.position, nameEnd)
		let name = lexer.source.text(in: lexer.position..<nameEnd)
		lexer.position = nameEnd
		try lexer.skipWhitespace()
		guard lexer.peek() == "{" else {
			throw notYetImplemented("Signatures and traits of regexes", at: lexer.position)
		}
		let variable = Parser.regexVariable(named: name, range: nameRange)
		if scope == .our {
			// The body of a role has no package for the regex.
			try checkPackageScope(scope, declaring: keyword, at: nameRange.lowerBound)
		}
		try declare(.variable(scope: scope, variable: variable))

		lexer.advance()
		var context = RegexContext(terminator: "}")
		// A token does not backtrack; a rule also takes its whitespace as significant.
		context.isRatchet = keyword != "regex"
		context.isSigspace = keyword == "rule"
		let body = try parseRegexBody(context, start: keywordStart)
		markStatementEnd()
		let declaration = VariableDeclaration(scope: scope, variable: variable, initializer: .assign(body.expression))
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .declaration(declaration), range: range), acceptsPostfix: false)
	}

	/// Parses `regex`, `token` or `rule` with a pattern in braces and no
	/// name; the cursor is on the opening brace. Nothing is declared: the
	/// term is the regex itself, like one written between slashes.
	/// - Parameters:
	///   - start: Where the term starts, a scope declarator included.
	///   - keywordStart: Where the keyword starts when something stands
	///     before it; the text the regex shows of itself starts there.
	mutating func parseAnonymousRegex(keyword: String, start: Int, keywordStart: Int? = nil) throws -> TermResult {
		lexer.advance()
		var context = RegexContext(terminator: "}")
		context.isRatchet = keyword != "regex"
		context.isSigspace = keyword == "rule"
		var term = try parseRegexBody(context, start: keywordStart ?? start)
		markStatementEnd()
		term.expression.range = SourceRange(start, lexer.position)
		return term
	}

	/// True when the statement being read stands directly in the body of a
	/// class or a role, where a regex declared without `my` is a method.
	var isRegexMethodHome: Bool {
		regexMethodHomes.last == scopeFacts.count
	}

	/// Reads `:sym<text>` or `:sym«text»` after the name of a regex.
	/// - Returns: The text between the brackets and the offset just past
	///   the closing one, or nil when no such extension starts at `index`.
	func regexSymbolExtension(from index: Int) -> (symbol: String, end: Int)? {
		guard lexer.scalar(at: index) == ":", lexer.scalar(at: index + 1) == "s", lexer.scalar(at: index + 2) == "y",
			lexer.scalar(at: index + 3) == "m"
		else {
			return nil
		}
		let opener = lexer.scalar(at: index + 4)
		guard opener == "<" || opener == "«" else {
			return nil
		}
		let closer: Unicode.Scalar = opener == "<" ? ">" : "»"
		// The text may hold the closing bracket itself (`:sym<=>>`): the
		// bracket that ends it is the last one in front of the space or
		// the brace that follows the name.
		var end = index + 5
		var close = -1
		while end < lexer.source.count {
			let scalar = lexer.scalar(at: end)
			if CharacterClass.isVerticalWhitespace(scalar) || scalar == "{" || scalar == "(" {
				break
			}
			if scalar == closer {
				close = end
			} else if CharacterClass.isWhitespace(scalar) && close >= 0 {
				break
			}
			end += 1
		}
		guard close > index + 5 else {
			return nil
		}
		return (lexer.source.text(in: (index + 5)..<close), close + 1)
	}

	/// Parses a regex declared as a method: its name and its pattern in
	/// braces, or, for a `proto`, braces that hold `*` or `<...>`; the
	/// cursor is just past the declarator.
	mutating func parseRegexMethod(_ declarator: RegexDeclarator, start: Int, isProto: Bool) throws -> TermResult {
		try lexer.skipWhitespace()
		let nameStart = lexer.position
		guard var nameEnd = lexer.identifierEnd(from: nameStart) else {
			throw notYetImplemented("Regexes declared with '\(declarator.rawValue)' without a name", at: lexer.position)
		}
		var symbol: String? = nil
		if lexer.scalar(at: nameEnd) == ":" {
			guard let found = regexSymbolExtension(from: nameEnd) else {
				throw notYetImplemented("Regex names with adverbs other than :sym<…>", at: nameEnd)
			}
			symbol = found.symbol
			nameEnd = found.end
		}
		let nameRange = SourceRange(nameStart, nameEnd)
		let name = lexer.source.text(in: nameStart..<nameEnd)
		lexer.position = nameEnd
		// A regex shares the names of the body with its methods.
		try noteMember(name, kind: "regex", multiplicity: isProto ? .proto : .single, at: nameStart)
		try lexer.skipWhitespace()
		var customTraits: [CustomTrait] = []
		if !isProto, lexer.peek() != "{", lexer.peek() != "(" {
			customTraits = try parseRegexTraits()
		}
		guard lexer.peek() == "{" || (lexer.peek() == "(" && !isProto) else {
			throw notYetImplemented(isProto ? "Signatures and traits of proto regexes" : "Traits of regexes", at: lexer.position)
		}

		if isProto {
			if symbol != nil {
				throw notYetImplemented("A proto regex with :sym<…> in its name", at: nameStart)
			}
			// The body says nothing but "choose among the candidates".
			var probe = lexer
			probe.advance()
			try probe.skipWhitespace()
			if probe.peek() == "*" {
				probe.advance()
			} else if probe.matches("<...>") {
				probe.advance(5)
			} else {
				throw notYetImplemented("A proto regex with a pattern of its own", at: probe.position)
			}
			try probe.skipWhitespace()
			guard probe.peek() == "}" else {
				throw notYetImplemented("A proto regex with a pattern of its own", at: probe.position)
			}
			lexer.position = probe.position + 1
			markStatementEnd()
			let declaration = RegexMethodDeclaration(
				declarator: declarator, name: name, nameRange: nameRange, isProto: true, regex: nil)
			return TermResult(
				expression: Expr(kind: .regexMethod(declaration), range: SourceRange(start, lexer.position)),
				acceptsPostfix: false)
		}

		// One scope for the parameters and the pattern, as a method has
		// it: the code inside the pattern sees the parameters, `self` and
		// a `$/` that belongs to this regex.
		let methodScope = openScope(.method)
		selfDepth += 1
		var signature: Signature? = nil
		if lexer.peek() == "(" {
			signature = try parseSignature(ofMethod: true)
			try lexer.skipWhitespace()
			if lexer.peek() != "{" {
				customTraits += try parseRegexTraits()
			}
			guard lexer.peek() == "{" else {
				throw notYetImplemented("Traits of regexes", at: lexer.position)
			}
		}
		let bodyStart = lexer.position
		lexer.advance()
		var context = RegexContext(terminator: "}")
		// A token does not backtrack; a rule also takes its whitespace as significant.
		context.isRatchet = declarator != .regex
		context.isSigspace = declarator == .rule
		let outerSymbol = regexSymbol
		regexSymbol = symbol
		defer { regexSymbol = outerSymbol }
		let body = try parseRegexBody(context, start: bodyStart)
		selfDepth -= 1
		closeScope()
		markStatementEnd()
		guard case .regex(let literal) = body.expression.kind else {
			throw notYetImplemented("Regexes of this form", at: bodyStart)
		}
		let range = SourceRange(start, lexer.position)
		var declaration = RegexMethodDeclaration(
			declarator: declarator, name: name, nameRange: nameRange, symbol: symbol, regex: literal)
		if !customTraits.isEmpty {
			declaration.customTraits = customTraits
		}
		if signature != nil || Parser.regexNeedsProgram(literal.pattern) {
			// The class gets a method that makes the regex anew for every
			// call, over the variables of that call.
			var inner = declaration
			inner.isBody = true
			inner.customTraits = []
			let statement = Statement(kind: .expression(Expr(kind: .regexMethod(inner), range: literal.range)), range: literal.range)
			declaration.method = MethodDeclaration(
				keyword: .method, scope: nil, multiplicity: .single, name: name, nameRange: nameRange, signature: signature,
				body: Block(statements: [statement], scope: methodScope, range: literal.range))
		}
		return TermResult(expression: Expr(kind: .regexMethod(declaration), range: range), acceptsPostfix: false)
	}

	/// Parses the traits between the head of a regex declared as a method
	/// and its pattern, and the space after them; the cursor is where the
	/// first would start.
	///
	/// The language has none that is handled here. A trait the program
	/// declared a routine for is kept as written; any other word that is
	/// no type is an unknown trait.
	@inline(never)
	mutating func parseRegexTraits() throws -> [CustomTrait] {
		var traits: [CustomTrait] = []
		while let word = lexer.peekIdentifier(), word.text == "is", isKeywordEnd(at: word.end) {
			let traitStart = lexer.position
			var probe = lexer
			probe.position = word.end
			try probe.skipWhitespace()
			guard let written = probe.peekIdentifier(), !LanguageTraits.of(.method).knows(written.text),
				!isTypeName(Name(written.text))
			else {
				break
			}
			guard let custom = try parseCustomTrait(traitStart: traitStart) else {
				throw unknownTrait(
					written.text, declaring: "regex", expecting: LanguageTraits.of(.method), at: written.end)
			}
			traits.append(custom)
			try lexer.skipWhitespace()
		}
		return traits
	}

	/// True when a pattern needs values of the program when it runs: code,
	/// variables, regexes in lexical scope, calls with arguments.
	static func regexNeedsProgram(_ node: RegexNode) -> Bool {
		switch node.kind {
		case .sequence(let nodes), .alternation(_, let nodes), .conjunction(_, let nodes):
			return nodes.contains { regexNeedsProgram($0) }
		case .group(let inner), .cut(let inner), .modified(_, let inner):
			return regexNeedsProgram(inner)
		case .capture(let capture):
			return regexNeedsProgram(capture.pattern)
		case .lookaround(let lookaround):
			return regexNeedsProgram(lookaround.pattern)
		case .goal(let goal):
			return regexNeedsProgram(goal.goal) || regexNeedsProgram(goal.pattern)
		case .quantified(let quantifier):
			if quantifier.bounds != nil || regexNeedsProgram(quantifier.atom) {
				return true
			}
			return quantifier.separator.map { regexNeedsProgram($0.pattern) } ?? false
		case .codeBlock, .codeAssertion, .interpolation:
			return true
		case .subrule(let subrule):
			return subrule.callee != nil || subrule.call != nil
		case .literal, .builtinClass, .characterClass, .anchor, .captureMarker, .backreference, .fail:
			return false
		}
	}

	/// Parses a pattern and its closing delimiter in a scope of its own; the
	/// cursor is just past the opening delimiter.
	mutating func parseRegexBody(_ context: RegexContext, start: Int) throws -> TermResult {
		var context = context
		let scope = openScope(.regex)
		let pattern = try parseRegexAlternatives(&context)
		lexer.advance()
		closeScope()
		let range = SourceRange(start, lexer.position)
		let literal = RegexLiteral(pattern: pattern, scope: scope, range: range)
		// Where the regex is asked for its truth it is matched against
		// the topic and leaves its result in the match variable
		// (``matchedForTruth(_:)``); whether it stands in such a place
		// shows only later, so the code around it is told of both now.
		noteRegexCode()
		_ = environment.isDeclared(Variable(sigil: .scalar, name: "_", range: SourceRange(start, start)))
		return TermResult(expression: Expr(kind: .regex(literal), range: range))
	}

	/// What an expression is when its truth is asked for: a regex written
	/// out where it stands, in parentheses or not, is matched against the
	/// topic there, like one written with `m`. A regex held by a variable
	/// is not known here and is left to the code that runs.
	static func matchedForTruth(_ expression: Expr) -> Expr {
		switch expression.kind {
		case .regex(let literal):
			return Expr(kind: .match(literal), range: expression.range)
		case .parentheses(let statements):
			guard statements.count == 1, statements[0].labels.isEmpty, case .expression(let inner) = statements[0].kind,
				case .regex(let literal) = inner.kind
			else {
				return expression
			}
			return Expr(kind: .match(literal), range: inner.range)
		default:
			return expression
		}
	}

	/// The prefix operators that ask their operand for its truth.
	static let truthPrefixes: Set<String> = ["so", "not", "?", "!"]

	/// Parses the whole source as one pattern: a regex written without
	/// delimiters, as a string interpolated into another regex is.
	/// - Returns: A program of one statement, the regex.
	/// - Throws: ``ParseFailure`` for a syntax error; errors thrown by the environment pass through.
	public mutating func parseRegexProgram() throws -> Program {
		let start = lexer.position
		do {
			var context = RegexContext(terminator: "\u{0}")
			context.endsWithSource = true
			let scope = openScope(.regex)
			let pattern = try parseRegexAlternatives(&context)
			if !lexer.isAtEnd {
				throw makeError(.regexUnrecognizedMetachar(metachar: String(lexer.peek())), at: lexer.position)
			}
			closeScope()
			let range = SourceRange(start, lexer.position)
			let literal = RegexLiteral(pattern: pattern, scope: scope, range: range)
			let statement = Statement(kind: .expression(Expr(kind: .regex(literal), range: range)), range: range)
			if let failure = ParseFailure(sorrows: sorrows, worries: worries) {
				throw failure
			}
			return Program(statements: [statement], range: range)
		} catch let panic as SyntaxError {
			throw ParseFailure(panic: panic, sorrows: sorrows, worries: worries)
		}
	}

	/// Parses a pattern up to its terminator, which is left for the caller.
	mutating func parseRegexPattern(terminator: Unicode.Scalar) throws -> RegexNode {
		var context = RegexContext(terminator: terminator)
		return try parseRegexAlternatives(&context)
	}

	// MARK: Branches

	/// Parses the branches of a pattern up to its terminator.
	mutating func parseRegexAlternatives(_ context: inout RegexContext) throws -> RegexNode {
		skipRegexWhitespace()
		// A separator in front of the first branch means nothing, but for
		// `||` in front of a list that is interpolated: its elements are
		// then tried in their order.
		var leading: Int? = nil
		if let level = regexBranchOperator() {
			leading = level
			lexer.advance(level < 2 ? 2 : 1)
		}
		let node = try parseRegexBranches(level: 0, &context)
		if leading == 0 {
			return Parser.regexSequentialInterpolation(node)
		}
		return node
	}

	/// The node with its interpolated list marked as tried in order, when
	/// the node is such an interpolation; else the node as it is.
	static func regexSequentialInterpolation(_ node: RegexNode) -> RegexNode {
		switch node.kind {
		case .interpolation(var interpolation):
			interpolation.isSequential = true
			return RegexNode(kind: .interpolation(interpolation), range: node.range)
		case .modified(let modifiers, let inner):
			return RegexNode(kind: .modified(modifiers, regexSequentialInterpolation(inner)), range: node.range)
		default:
			return node
		}
	}

	/// The branch separator at the cursor by how loosely it binds: 0 for
	/// `||`, 1 for `&&`, 2 for `|`, 3 for `&`; nil when none stands there.
	///
	/// - Parameter afterAtom: True where an atom could stand as well: there
	///   an ampersand directly in front of a name is the routine of that
	///   name, not a separator.
	func regexBranchOperator(afterAtom: Bool = false) -> Int? {
		let next = lexer.peek()
		if next == "|" {
			return lexer.peek(1) == "|" ? 0 : 2
		}
		if next == "&" {
			if lexer.peek(1) == "&" {
				return 1
			}
			if afterAtom && CharacterClass.isIdentifierStart(lexer.peek(1)) {
				return nil
			}
			return 3
		}
		return nil
	}

	/// Parses the branches joined by the separator of one level, and by
	/// everything that binds tighter.
	mutating func parseRegexBranches(level: Int, _ context: inout RegexContext) throws -> RegexNode {
		if level == 4 {
			return try parseRegexSequence(&context)
		}
		let start = lexer.position
		var branches = [try parseRegexBranches(level: level + 1, &context)]
		while regexBranchOperator(afterAtom: true) == level {
			lexer.advance(level < 2 ? 2 : 1)
			skipRegexWhitespace()
			if let following = regexBranchOperator() {
				if following <= level {
					// Nothing stands between two separators. Between `&`
					// and `|` that is a branch that never matches; anywhere
					// else it is a pattern without content.
					guard level == 3 && following == 2 else {
						throw makeError(.regexNull, at: lexer.position)
					}
					branches.append(RegexNode(kind: .fail, range: SourceRange(lexer.position, lexer.position)))
					continue
				}
				// A tighter separator in front of a branch means nothing.
				lexer.advance(following < 2 ? 2 : 1)
			}
			branches.append(try parseRegexBranches(level: level + 1, &context))
		}
		if branches.count == 1 {
			return branches[0]
		}
		let kind: RegexNodeKind
		switch level {
		case 0: kind = .alternation(.sequential, branches)
		case 1: kind = .conjunction(.sequential, branches)
		case 2: kind = .alternation(.longestToken, branches)
		default: kind = .conjunction(.longestToken, branches)
		}
		return RegexNode(kind: kind, range: SourceRange(start, lexer.position))
	}

	/// The error for a pattern that ends before its terminator.
	func regexUnterminated(_ context: RegexContext) -> SyntaxError {
		if let construct = context.construct {
			return makeError(
				.failGoal(dba: construct, goal: "'\(context.terminator)'", lineReal: context.openLine), at: lexer.position)
		}
		return makeError(.regexUnterminated, at: lexer.position)
	}

	/// The node whitespace of the pattern stands for under `:s`.
	func regexSpaceNode(at position: Int) -> RegexNode {
		let subrule = RegexSubrule(name: "ws", binding: .nonCapturing)
		return RegexNode(kind: .subrule(subrule), range: SourceRange(position, position))
	}

	/// Parses quantified atoms up to the terminator or a branch separator.
	mutating func parseRegexSequence(_ context: inout RegexContext) throws -> RegexNode {
		let start = lexer.position
		var atoms: [RegexNode] = []
		// True while an atom ends where the whitespace in front of the
		// cursor starts: only such whitespace is significant.
		var followsAtom = false
		while true {
			let hadSpace = skipRegexWhitespace()
			if hadSpace {
				if followsAtom && context.isSigspace {
					atoms.append(regexSpaceNode(at: lexer.position))
				}
				followsAtom = false
			}
			if lexer.isAtEnd {
				if context.endsWithSource && context.construct == nil {
					break
				}
				throw regexUnterminated(context)
			}
			let next = lexer.peek()
			if next == ")" && lexer.peek(1) == ">" {
				// The end marker of the match text wins over a closing
				// parenthesis in front of an angle bracket.
				let marker = lexer.position
				lexer.advance(2)
				atoms.append(regexNode(.captureMarker(isStart: false), from: marker))
				followsAtom = true
				continue
			}
			if next == context.terminator || regexBranchOperator(afterAtom: true) != nil {
				break
			}
			if next == "&" {
				throw notYetImplemented("Calls of routines in regexes", at: lexer.position)
			}
			if next == ":" {
				let position = lexer.position
				if try parseRegexModifier(&context) {
					followsAtom = false
					continue
				}
				throw makeError(
					.custom(
						typeName: "X::Syntax::Regex::SolitaryBacktrackControl", fields: [],
						message: "Backtrack control ':' does not seem to have a preceding atom to control"),
					at: position + 1)
			}
			if next == "~" && lexer.peek(1) != "~" {
				// What stands in front is the opening; the closing follows,
				// and then what stands between the two.
				lexer.advance()
				skipRegexWhitespace()
				let goal = try parseRegexQuantifiedAtom(context)
				skipRegexWhitespace()
				let inner = try parseRegexQuantifiedAtom(context)
				let tilde = goal.range.lowerBound
				let node = RegexNode(
					kind: .goal(RegexGoal(goal: goal, pattern: inner)), range: SourceRange(tilde, lexer.position))
				atoms.append(context.isRatchet ? RegexNode(kind: .cut(node), range: node.range) : node)
				followsAtom = true
				continue
			}
			let countBefore = atoms.count
			try parseRegexAtom(into: &atoms, context)
			if atoms.count > countBefore, let last = atoms.popLast() {
				let quantified = try parseRegexQuantifier(on: last, context)
				atoms.append(quantified.node)
				if quantified.spaceFollows {
					atoms.append(regexSpaceNode(at: lexer.position))
					followsAtom = false
				} else {
					followsAtom = true
				}
			}
		}
		if atoms.isEmpty {
			throw makeError(.regexNull, at: lexer.position)
		}
		let merged = Parser.mergingRegexLiterals(atoms)
		if merged.count == 1 {
			return merged[0]
		}
		return RegexNode(kind: .sequence(merged), range: SourceRange(start, lexer.position))
	}

	/// Skips what means nothing in a regex: whitespace and comments to the end of the line.
	/// - Returns: True when something was skipped.
	@discardableResult
	mutating func skipRegexWhitespace() -> Bool {
		let start = lexer.position
		while !lexer.isAtEnd {
			let scalar = lexer.peek()
			if CharacterClass.isWhitespace(scalar) {
				lexer.advance()
			} else if scalar == "#" {
				while !lexer.isAtEnd && !CharacterClass.isVerticalWhitespace(lexer.peek()) {
					lexer.advance()
				}
			} else {
				break
			}
		}
		return lexer.position != start
	}

	/// The text of a literal node and how it is compared, or nil for any other node.
	static func regexLiteralText(_ node: RegexNode) -> (text: String, modifiers: RegexMatchModifiers)? {
		switch node.kind {
		case .literal(let text):
			return (text, RegexMatchModifiers())
		case .modified(let modifiers, let inner):
			if case .literal(let text) = inner.kind {
				return (text, modifiers)
			}
			return nil
		default:
			return nil
		}
	}

	/// A literal node compared the given way.
	static func regexLiteral(_ text: String, _ modifiers: RegexMatchModifiers, range: SourceRange) -> RegexNode {
		let literal = RegexNode(kind: .literal(text), range: range)
		if modifiers.isPlain {
			return literal
		}
		return RegexNode(kind: .modified(modifiers, literal), range: range)
	}

	/// Joins literals that stand next to each other and are compared the
	/// same way into one. A literal with a quantifier is a node of another
	/// kind and stays apart.
	static func mergingRegexLiterals(_ atoms: [RegexNode]) -> [RegexNode] {
		var result: [RegexNode] = []
		for atom in atoms {
			if let current = regexLiteralText(atom), let last = result.last, let earlier = regexLiteralText(last),
				current.modifiers == earlier.modifiers
			{
				result[result.count - 1] = regexLiteral(
					earlier.text + current.text, current.modifiers, range: last.range.union(atom.range))
			} else {
				result.append(atom)
			}
		}
		return result
	}

	/// A sequence of nodes, or the node itself when there is only one.
	static func regexSequence(_ nodes: [RegexNode]) -> RegexNode {
		let merged = mergingRegexLiterals(nodes)
		if merged.count == 1 {
			return merged[0]
		}
		let range = merged[0].range.union(merged[merged.count - 1].range)
		return RegexNode(kind: .sequence(merged), range: range)
	}

	// MARK: Modifiers

	/// Reads a modifier such as `:i`, `:!s` or `:r(0)`; the cursor is on the colon.
	/// - Returns: False, with the cursor unmoved, when no modifier starts at the cursor.
	mutating func parseRegexModifier(_ context: inout RegexContext) throws -> Bool {
		let start = lexer.position
		if lexer.peek(1) == ":" {
			let length = lexer.peek(2) == ":" ? 3 : 2
			lexer.advance(length)
			throw makeError(
				.adHoc(payload: "\(String(repeating: ":", count: length)) not yet implemented"), at: lexer.position)
		}
		var index = start + 1
		var isOn = true
		if lexer.scalar(at: index) == "!" {
			isOn = false
			index += 1
		}
		// A number in front of the name switches the modifier off when it
		// is zero and on otherwise.
		var hasNumber = false
		var number = 0
		while let digit = CharacterClass.decimalDigitValue(lexer.scalar(at: index)) {
			number = min(number * 10 + digit, 1)
			hasNumber = true
			index += 1
		}
		guard let end = lexer.identifierEnd(from: index) else {
			return false
		}
		if hasNumber {
			isOn = number != 0
		}
		let word = lexer.source.text(in: index..<end)
		lexer.position = end
		if word == "dba" {
			// A name for the pattern in diagnostics; it changes nothing.
			if lexer.peek() == "(" {
				var close = lexer.position + 1
				while close < lexer.source.count && lexer.scalar(at: close) != ")" {
					close += 1
				}
				lexer.position = min(close + 1, lexer.source.count)
			}
			return true
		}
		guard let name = RegexModifierName(word) else {
			throw makeError(
				.custom(
					typeName: "X::Syntax::Regex::UnrecognizedModifier",
					fields: [SyntaxError.Field("modifier", .string(word))],
					message: "Unrecognized regex modifier :\(word)"),
				at: end)
		}
		if lexer.peek() == "(" {
			// A number in parentheses switches the modifier on or off.
			var digits = lexer.position + 1
			var value = 0
			var hasDigits = false
			while let digit = CharacterClass.decimalDigitValue(lexer.scalar(at: digits)) {
				value = min(value * 10 + digit, 1)
				hasDigits = true
				digits += 1
			}
			// Parentheses that hold anything else are a capture after the modifier.
			if hasDigits && lexer.scalar(at: digits) == ")" {
				lexer.position = digits + 1
				isOn = value != 0
			}
		}
		switch name {
		case .ignoreCase: context.modifiers.ignoresCase = isOn
		case .ignoreMark: context.modifiers.ignoresMarks = isOn
		case .ratchet: context.isRatchet = isOn
		case .sigspace: context.isSigspace = isOn
		}
		return true
	}

	// MARK: Atoms

	/// Parses one atom with its quantifier, as an operand of `~` or `%`.
	mutating func parseRegexQuantifiedAtom(_ context: RegexContext) throws -> RegexNode {
		let atom = try parseRegexSingleAtom(context)
		let quantified = try parseRegexQuantifier(on: atom, context)
		if quantified.spaceFollows {
			return Parser.regexSequence([quantified.node, regexSpaceNode(at: lexer.position)])
		}
		return quantified.node
	}

	/// Parses one atom. Of a run of word characters all but the last form
	/// the atom, so that a quantifier can follow the last one.
	mutating func parseRegexSingleAtom(_ context: RegexContext) throws -> RegexNode {
		if lexer.isAtEnd {
			throw regexUnterminated(context)
		}
		let next = lexer.peek()
		if next == context.terminator || next == "|" || next == "&" {
			throw makeError(.adHoc(payload: "Quantifier quantifies nothing"), at: lexer.position)
		}
		var atoms: [RegexNode] = []
		try parseRegexAtom(into: &atoms, context)
		if atoms.count > 1 {
			let last = atoms.removeLast()
			lexer.position = last.range.lowerBound
		}
		guard !atoms.isEmpty else {
			throw makeError(.adHoc(payload: "Quantifier quantifies nothing"), at: lexer.position)
		}
		return Parser.regexSequence(atoms)
	}

	/// The node with the comparison the context asks for.
	func regexCompared(_ node: RegexNode, _ context: RegexContext) -> RegexNode {
		if context.modifiers.isPlain {
			return node
		}
		return RegexNode(kind: .modified(context.modifiers, node), range: node.range)
	}

	/// Parses what stands at the cursor and appends it to `atoms`: one node,
	/// or one literal per character of a run of word characters, so that a
	/// quantifier after the run applies to its last character only.
	mutating func parseRegexAtom(into atoms: inout [RegexNode], _ context: RegexContext) throws {
		let start = lexer.position
		let next = lexer.peek()
		if CharacterClass.isWord(next) {
			parseRegexWordRun(into: &atoms, context)
			return
		}
		// Everything else may hold a pattern of its own: a group, an
		// assertion, an alias, a separator.
		try refuseDeepNesting()

		switch next {
		case "^":
			let isLine = lexer.peek(1) == "^"
			lexer.advance(isLine ? 2 : 1)
			atoms.append(regexNode(.anchor(isLine ? .startOfLine : .startOfString), from: start))
		case "$":
			atoms.append(try parseRegexDollar(context))
		case "@":
			guard CharacterClass.isIdentifierStart(lexer.peek(1)) || lexer.peek(1) == "*" else {
				if lexer.peek(1) == "<" {
					throw notYetImplemented("Named captures with the sigil @ in regexes", at: start)
				}
				throw makeError(.regexUnrecognizedMetachar(metachar: String(next)), at: start)
			}
			atoms.append(try parseRegexVariable(isPattern: false, context))
		case ".":
			lexer.advance()
			atoms.append(regexNode(.builtinClass(.any, negated: false), from: start))
		case "\\":
			atoms.append(try parseRegexBackslash(context))
		case "'":
			let term = try parseSingleQuoted()
			guard case .string(let text) = term.expression.kind else {
				throw notYetImplemented("Strings of this form in regexes", at: start)
			}
			atoms.append(regexCompared(regexNode(.literal(text), from: start), context))
		case "\"":
			// What the string interpolates is known when the match gets
			// here, so such a string is a block that gives the text.
			noteRegexCode()
			let scope = openScope(.block)
			let term = try parseDoubleQuoted()
			let stringFacts = closeScope()
			if case .string(let text) = term.expression.kind {
				atoms.append(regexCompared(regexNode(.literal(text), from: start), context))
			} else {
				let range = SourceRange(start, lexer.position)
				let statement = Statement(kind: .expression(term.expression), range: range)
				let block = Block(statements: [statement], scope: scope, range: range, phases: stringFacts.phases)
				let interpolation = RegexInterpolation(source: .block(block), isPattern: false)
				atoms.append(regexCompared(regexNode(.interpolation(interpolation), from: start), context))
			}
		case "<":
			if lexer.peek(1) == "<" {
				lexer.advance(2)
				atoms.append(regexNode(.anchor(.leftWordBoundary), from: start))
			} else if lexer.peek(1) == "(" {
				lexer.advance(2)
				atoms.append(regexNode(.captureMarker(isStart: true), from: start))
			} else {
				atoms.append(try parseRegexAssertion(context))
			}
		case "«":
			lexer.advance()
			atoms.append(regexNode(.anchor(.leftWordBoundary), from: start))
		case "»":
			lexer.advance()
			atoms.append(regexNode(.anchor(.rightWordBoundary), from: start))
		case "*", "+", "?":
			lexer.advance(lexer.peek(1) == "*" && next == "*" ? 2 : 1)
			throw makeError(.regexSolitaryQuantifier, at: lexer.position)
		case "%":
			lexer.advance(lexer.peek(1) == "%" ? 2 : 1)
			throw makeError(.adHoc(payload: "Missing quantifier on the left argument of %"), at: lexer.position)
		case "(":
			lexer.advance()
			let pattern = try parseRegexBracketed(closer: ")", construct: "metachar:sym<( )>", context)
			atoms.append(regexNode(.capture(RegexCapture(name: nil, pattern: pattern)), from: start))
		case "[":
			lexer.advance()
			let pattern = try parseRegexBracketed(closer: "]", construct: "metachar:sym<[ ]>", context)
			atoms.append(regexNode(.group(pattern), from: start))
		case "{":
			let block = try parseRegexBlock()
			atoms.append(regexNode(.codeBlock(block), from: start))
		case "‘", "‚", "“", "„", "｢":
			throw notYetImplemented("Strings in typographic quotes", at: start)
		case ")", "]", "}", ">":
			if next == ">" && lexer.peek(1) == ">" {
				lexer.advance(2)
				atoms.append(regexNode(.anchor(.rightWordBoundary), from: start))
				return
			}
			if next == ")" && lexer.peek(1) == ">" {
				lexer.advance(2)
				atoms.append(regexNode(.captureMarker(isStart: false), from: start))
				return
			}
			// A closing bracket that nothing opened ends the pattern early.
			throw regexMissingTerminator(context, at: start)
		default:
			if context.outerTerminators.contains(next) {
				throw regexMissingTerminator(context, at: start)
			}
			// The character is wrong, but the pattern may go on: what
			// follows decides whether this stays the only complaint.
			let sorrow = makeError(.regexUnrecognizedMetachar(metachar: String(next)), at: start)
			sorrows.append(sorrow)
			lexer.advance()
		}
	}

	/// The error for a character that ends a pattern around the one being
	/// read: the end of the inner one is missing.
	func regexMissingTerminator(_ context: RegexContext, at position: Int) -> SyntaxError {
		if let construct = context.construct {
			return makeError(
				.failGoal(dba: construct, goal: "'\(context.terminator)'", lineReal: context.openLine), at: position)
		}
		return makeError(.adHoc(payload: "Unable to parse regex; couldn't find final '\(context.terminator)'"), at: position)
	}

	/// Parses the pattern between brackets and the closing bracket; the
	/// cursor is just past the opening one. What the pattern switches ends
	/// with it.
	mutating func parseRegexBracketed(closer: Unicode.Scalar, construct: String, _ context: RegexContext) throws -> RegexNode {
		var inner = context
		inner.outerTerminators.append(context.terminator)
		inner.terminator = closer
		inner.construct = construct
		inner.openLine = lexer.source.line(at: lexer.position)
		let pattern = try parseRegexAlternatives(&inner)
		lexer.advance()
		return pattern
	}

	/// A node that ends at the cursor.
	func regexNode(_ kind: RegexNodeKind, from start: Int) -> RegexNode {
		return RegexNode(kind: kind, range: SourceRange(start, lexer.position))
	}

	/// Reads a run of word characters as literals, one per character as a
	/// reader sees it: a letter and the marks combined with it are one.
	mutating func parseRegexWordRun(into atoms: inout [RegexNode], _ context: RegexContext) {
		let start = lexer.position
		var end = start
		while CharacterClass.isWord(lexer.scalar(at: end)) {
			end += 1
		}
		var offset = start
		for character in lexer.source.text(in: start..<end) {
			let length = character.unicodeScalars.count
			atoms.append(
				Parser.regexLiteral(String(character), context.modifiers, range: SourceRange(offset, offset + length)))
			offset += length
		}
		lexer.position = end

		// A single space between two word characters looks like part of the
		// text to match, and without `:s` it is not.
		let isSpaced = lexer.scalar(at: end) == " " && CharacterClass.isWord(lexer.scalar(at: end + 1))
		if isSpaced && !context.isSigspace && !CharacterClass.isOne(lexer.scalar(at: end + 2), of: "*+?%") {
			let worry = makeError(.regexInsignificantWhitespace, at: end)
			worries.append(worry)
		}
	}

	/// Parses what a dollar sign starts: the end of the text or of a line, a
	/// variable, or the name of a capture, which is either given to the atom
	/// that follows an equals sign or stands for the text captured before.
	mutating func parseRegexDollar(_ context: RegexContext) throws -> RegexNode {
		let start = lexer.position
		let after = lexer.peek(1)
		if after == "$" {
			lexer.advance(2)
			return regexNode(.anchor(.endOfLine), from: start)
		}
		var name: RegexCaptureName? = nil
		if after == "<" {
			var end = start + 2
			while !CharacterClass.isOne(lexer.scalar(at: end), of: ">") {
				if end >= lexer.source.count || CharacterClass.isWhitespace(lexer.scalar(at: end)) {
					throw makeError(.failGoal(dba: "metachar:sym<var>", goal: "'>'", lineReal: lexer.source.line(at: start)), at: end)
				}
				end += 1
			}
			name = .named(lexer.source.text(in: (start + 2)..<end))
			lexer.position = end + 1
		} else if let first = CharacterClass.decimalDigitValue(after) {
			var index = first
			var end = start + 2
			while let digit = CharacterClass.decimalDigitValue(lexer.scalar(at: end)) {
				index = index * 10 + digit
				end += 1
			}
			name = .positional(index)
			lexer.position = end
		}
		if let name {
			let afterName = lexer.position
			skipRegexWhitespace()
			if lexer.peek() == "=" {
				lexer.advance()
				skipRegexWhitespace()
				let atom = try parseRegexSingleAtom(context)
				let quantified = try parseRegexQuantifier(on: atom, context)
				var node = Parser.regexNaming(quantified.node, name)
				node.range = SourceRange(start, lexer.position)
				if quantified.spaceFollows {
					node = Parser.regexSequence([node, regexSpaceNode(at: lexer.position)])
				}
				return node
			}
			lexer.position = afterName
			return regexCompared(regexNode(.backreference(name), from: start), context)
		}
		let isTwigil = CharacterClass.isOne(after, of: "*!?^") && CharacterClass.isIdentifierStart(lexer.peek(2))
		if CharacterClass.isIdentifierStart(after) || isTwigil {
			return try parseRegexVariable(isPattern: false, context)
		}
		lexer.advance()
		return regexNode(.anchor(.endOfString), from: start)
	}

	/// Gives a name to what a node captures. A capture or a subrule right
	/// under the name, quantified or not, takes the name itself; any other
	/// node is captured as a whole under it.
	static func regexNaming(_ node: RegexNode, _ name: RegexCaptureName) -> RegexNode {
		var word: String? = nil
		var index: Int? = nil
		switch name {
		case .named(let text): word = text
		case .positional(let number): index = number
		}
		if regexTakesName(node, name) {
			switch node.kind {
			case .cut(let inner):
				return RegexNode(kind: .cut(regexNaming(inner, name)), range: node.range)
			case .quantified(var quantifier):
				quantifier.atom = regexNaming(quantifier.atom, name)
				return RegexNode(kind: .quantified(quantifier), range: node.range)
			case .capture(var capture):
				capture.name = word
				capture.index = index
				return RegexNode(kind: .capture(capture), range: node.range)
			case .subrule(var subrule):
				if let word {
					if case .nonCapturing = subrule.binding {
						subrule.binding = .capture(as: word)
					} else {
						subrule.aliases.insert(word, at: 0)
					}
					return RegexNode(kind: .subrule(subrule), range: node.range)
				}
			default:
				break
			}
		}
		let capture = RegexCapture(name: word, index: index, pattern: node, holdsCaptures: false)
		return RegexNode(kind: .capture(capture), range: node.range)
	}

	/// True when a node, or the capture or subrule right under its
	/// quantifier or cut, can take a name itself.
	static func regexTakesName(_ node: RegexNode, _ name: RegexCaptureName) -> Bool {
		switch node.kind {
		case .cut(let inner):
			return regexTakesName(inner, name)
		case .quantified(let quantifier):
			return regexTakesName(quantifier.atom, name)
		case .capture(let capture):
			return capture.holdsCaptures && capture.name == nil && capture.index == nil
		case .subrule(let subrule):
			guard case .named = name else {
				return false
			}
			if case .lookahead = subrule.binding {
				return false
			}
			return true
		default:
			return false
		}
	}

	/// Parses a variable whose value is matched; the cursor is on the sigil.
	mutating func parseRegexVariable(isPattern: Bool, _ context: RegexContext) throws -> RegexNode {
		let start = lexer.position
		guard let variable = lexer.scanVariable() else {
			throw makeError(.regexUnrecognizedMetachar(metachar: String(lexer.peek())), at: start)
		}
		let expression = try variableReference(variable)
		let interpolation = RegexInterpolation(source: .variable(expression), isPattern: isPattern)
		return regexCompared(regexNode(.interpolation(interpolation), from: start), context)
	}

	/// A class of every character but one.
	func regexEverythingBut(_ text: String, from start: Int) -> RegexNode {
		let term = RegexClassTerm(isSubtracted: true, set: .items([.character(text)]))
		return regexNode(.characterClass(RegexCharacterClass(terms: [term])), from: start)
	}

	/// Parses a backslash sequence; the cursor is on the backslash.
	mutating func parseRegexBackslash(_ context: RegexContext) throws -> RegexNode {
		let start = lexer.position
		if start + 1 >= lexer.source.count {
			throw makeError(.regexUnterminated, at: start + 1)
		}
		let letter = lexer.peek(1)
		// Only the ASCII letters have a meaning here, so the case is folded by hand.
		let isUppercase = letter.value >= 0x41 && letter.value <= 0x5A
		let lowercase = isUppercase ? Unicode.Scalar(UInt8(letter.value + 0x20)) : letter

		if let builtin = Parser.regexBackslashClasses[lowercase] {
			lexer.advance(2)
			return regexNode(.builtinClass(builtin, negated: letter != lowercase), from: start)
		}
		if let text = Parser.regexBackslashCharacters[letter] {
			lexer.advance(2)
			return regexCompared(regexNode(.literal(text), from: start), context)
		}
		if let obsolete = Parser.regexObsoleteBackslashes[letter] {
			throw makeError(
				.obsolete(old: obsolete.old, replacement: obsolete.replacement, when: "in Raku"), at: start + 2)
		}
		if letter == "x" || letter == "o" || letter == "c" {
			// The same forms as in a string.
			let text = try lexer.scanBackslashSequence()
			return regexCompared(regexNode(.literal(text), from: start), context)
		}
		if isUppercase, let text = Parser.regexBackslashCharacters[lowercase] {
			// The uppercase letter is every character but the one the lowercase letter stands for.
			lexer.advance(2)
			return regexEverythingBut(text, from: start)
		}
		if CharacterClass.isOne(letter, of: "XOC") {
			let text = try lexer.scanNegatedCharacterEscape()
			return regexEverythingBut(text, from: start)
		}
		if CharacterClass.isWhitespace(letter) {
			throw makeError(.regexUnspace(char: String(letter)), at: start + 2)
		}
		if CharacterClass.isWord(letter) {
			throw makeError(.unrecognizedBackslash(sequence: String(letter), suggestion: nil), at: start + 1)
		}
		// Any other character stands for itself.
		lexer.advance(2)
		return regexCompared(regexNode(.literal(String(letter)), from: start), context)
	}

	// MARK: Quantifiers

	/// Reads the mark after a quantifier that says how it gives back what
	/// it took: `?`, `!` or `:`. A colon in front of a letter starts a
	/// modifier instead.
	mutating func parseRegexBacktrackMark() -> RegexQuantifierMode? {
		switch lexer.peek() {
		case "?":
			lexer.advance()
			return .frugal
		case "!":
			lexer.advance()
			return .greedy
		case ":":
			// After a quantifier a colon always belongs to it, whatever
			// follows; only a second colon does not.
			switch lexer.peek(1) {
			case "?":
				lexer.advance(2)
				return .frugal
			case "!":
				lexer.advance(2)
				return .greedy
			case ":":
				return nil
			default:
				lexer.advance()
				return .ratchet
			}
		default:
			return nil
		}
	}

	/// Reads decimal digits at the cursor as a number.
	/// - Throws: ``SyntaxError`` when letters follow the digits: a count is
	///   written in decimal only.
	mutating func scanRegexCount() throws -> Int? {
		let start = lexer.position
		var value: Int? = nil
		while let digit = CharacterClass.decimalDigitValue(lexer.peek()) {
			value = min((value ?? 0) * 10 + digit, Int(Int32.max))
			lexer.advance()
		}
		if value != nil && CharacterClass.isWord(lexer.peek()) {
			var end = lexer.position
			while CharacterClass.isWord(lexer.scalar(at: end)) {
				end += 1
			}
			throw makeError(.adHoc(payload: "'\(lexer.source.text(in: start..<end))' is not a valid number"), at: start)
		}
		return value
	}

	/// Reads what follows `**`: a number, a range or a block.
	mutating func parseRegexRepeatCount() throws -> (minimum: Int, maximum: Int?, bounds: Block?) {
		skipRegexWhitespace()
		if lexer.peek() == "{" {
			return (0, nil, try parseRegexBlock())
		}
		let start = lexer.position
		let emptyRange = SyntaxError.Kind.custom(
			typeName: "X::Syntax::Regex::QuantifierValue",
			fields: [SyntaxError.Field("empty-range", .boolean(true))],
			message: "Cannot use empty Range as quantifier")
		let spaces = SyntaxError.Kind.custom(
			typeName: "X::Syntax::Regex::SpacesInBareRange", fields: [], message: "Spaces not allowed in bare range.")
		if lexer.peek() == "^" {
			// `^N`: from none up to one less than N.
			lexer.advance()
			guard let limit = try scanRegexCount() else {
				throw makeError(.regexSolitaryQuantifier, at: lexer.position)
			}
			if limit == 0 {
				throw makeError(emptyRange, at: start)
			}
			return (0, limit - 1, nil)
		}
		guard var minimum = try scanRegexCount() else {
			throw makeError(.regexSolitaryQuantifier, at: lexer.position)
		}
		let afterNumber = lexer.position
		if lexer.matches("^..") {
			minimum += 1
			lexer.advance(3)
		} else if lexer.matches("..") {
			lexer.advance(2)
		} else {
			if skipRegexWhitespace() && (lexer.matches("..") || lexer.matches("^..")) {
				throw makeError(spaces, at: lexer.position + 2)
			}
			lexer.position = afterNumber
			return (minimum, minimum, nil)
		}
		var excludesUpper = false
		if lexer.peek() == "^" {
			excludesUpper = true
			lexer.advance()
		}
		if CharacterClass.isWhitespace(lexer.peek()) {
			throw makeError(spaces, at: lexer.position)
		}
		if lexer.peek() == "*" {
			lexer.advance()
			return (minimum, nil, nil)
		}
		guard var maximum = try scanRegexCount() else {
			throw makeError(
				.custom(
					typeName: "X::Syntax::Regex::MalformedRange", fields: [],
					message: "Malformed Range. If attempting to use variables for end points, "
						+ "wrap the entire range in curly braces."),
				at: lexer.position)
		}
		if excludesUpper {
			maximum -= 1
		}
		if maximum < minimum {
			throw makeError(emptyRange, at: start)
		}
		return (minimum, maximum, nil)
	}

	/// The node as an atom that stands without a quantifier where
	/// backtracking is switched off: what can leave a way back is cut.
	static func regexRatcheted(_ node: RegexNode, _ context: RegexContext) -> RegexNode {
		guard context.isRatchet else {
			return node
		}
		switch node.kind {
		case .group, .capture, .interpolation, .conjunction, .alternation:
			return RegexNode(kind: .cut(node), range: node.range)
		case .subrule(let subrule):
			if case .lookahead = subrule.binding {
				return node
			}
			return RegexNode(kind: .cut(node), range: node.range)
		default:
			return node
		}
	}

	/// Reads the quantifier after an atom, if one follows, with its
	/// separator.
	/// - Returns: The atom with its quantifier, or the atom as it is;
	///   `spaceFollows` is true when significant whitespace that belongs
	///   after the node has been read already.
	mutating func parseRegexQuantifier(
		on atom: RegexNode, _ context: RegexContext
	) throws -> (node: RegexNode, spaceFollows: Bool) {
		let afterAtom = lexer.position
		let hadSpace = skipRegexWhitespace()
		var minimum = 0
		var maximum: Int? = nil
		var bounds: Block? = nil
		var mark: RegexQuantifierMode? = nil
		switch lexer.peek() {
		case "*":
			if lexer.peek(1) == "*" {
				lexer.advance(2)
				mark = parseRegexBacktrackMark()
				(minimum, maximum, bounds) = try parseRegexRepeatCount()
			} else {
				lexer.advance()
				mark = parseRegexBacktrackMark()
			}
		case "+":
			minimum = 1
			lexer.advance()
			mark = parseRegexBacktrackMark()
		case "?":
			maximum = 1
			lexer.advance()
			mark = parseRegexBacktrackMark()
		case ":":
			// A colon alone cuts the atom; `:?` and `:!` ask for what an
			// atom without a quantifier does anyway. In front of a letter
			// the colon starts a modifier instead.
			let after = lexer.peek(1)
			let length = after == "?" || after == "!" ? 2 : 1
			if after == ":" || CharacterClass.isIdentifierStart(lexer.peek(length)) {
				lexer.position = afterAtom
				return (Parser.regexRatcheted(atom, context), false)
			}
			lexer.advance(length)
			if length == 2 {
				return (atom, false)
			}
			return (RegexNode(kind: .cut(atom), range: SourceRange(atom.range.lowerBound, lexer.position)), false)
		case "%":
			lexer.advance(lexer.peek(1) == "%" ? 2 : 1)
			throw makeError(.adHoc(payload: "Missing quantifier on the left argument of %"), at: lexer.position)
		default:
			lexer.position = afterAtom
			return (Parser.regexRatcheted(atom, context), false)
		}

		// Significant whitespace between the atom and its quantifier is
		// matched in every turn.
		var repeated = atom
		if hadSpace && context.isSigspace {
			repeated = Parser.regexSequence([atom, regexSpaceNode(at: afterAtom)])
		}
		var end = lexer.position
		var separator: RegexSeparator? = nil
		var spaceFollows = false
		let spaceAfter = skipRegexWhitespace()
		if lexer.peek() == "%" {
			let allowsTrailing = lexer.peek(1) == "%"
			lexer.advance(allowsTrailing ? 2 : 1)
			skipRegexWhitespace()
			var pattern = try parseRegexQuantifiedAtom(context)
			if context.isSigspace && skipRegexWhitespace() {
				pattern = Parser.regexSequence([pattern, regexSpaceNode(at: lexer.position)])
			}
			separator = RegexSeparator(pattern: pattern, allowsTrailing: allowsTrailing)
			spaceFollows = spaceAfter && context.isSigspace
			end = lexer.position
		} else {
			lexer.position = end
		}

		let mode = mark ?? (context.isRatchet ? .ratchet : .greedy)
		let quantifier = RegexQuantifier(
			atom: repeated, minimum: minimum, maximum: maximum, mode: mode, separator: separator, bounds: bounds)
		let node = RegexNode(kind: .quantified(quantifier), range: SourceRange(atom.range.lowerBound, end))
		return (node, spaceFollows)
	}

	// MARK: Assertions

	/// The error for an assertion whose closing bracket is missing.
	func regexAssertionUnclosed(from start: Int, at position: Int) -> SyntaxError {
		let line = lexer.source.line(at: start)
		return makeError(.failGoal(dba: "metachar:sym<assert>", goal: "'>'", lineReal: line), at: position)
	}

	/// Requires the closing bracket of an assertion at the cursor and steps over it.
	mutating func expectRegexAssertionEnd(from start: Int) throws {
		guard lexer.peek() == ">" else {
			throw regexAssertionUnclosed(from: start, at: lexer.position)
		}
		lexer.advance()
	}

	/// Parses what stands in angle brackets; the cursor is on the opening bracket.
	///
	/// A name calls the regex of that name and captures what it matches; a
	/// dot in front of the name drops the capture, a question or exclamation
	/// mark only asks whether it would match. The other forms are character
	/// classes, code, variables and boundaries.
	mutating func parseRegexAssertion(_ context: RegexContext) throws -> RegexNode {
		let start = lexer.position
		var index = start + 1
		var lead = lexer.scalar(at: index)

		if CharacterClass.isWhitespace(lead) {
			return try parseRegexWordAlternation(context)
		}
		switch lead {
		case "[", "+", "-", ":":
			lexer.position = index
			let characterClass = try parseRegexCharacterClass(from: start)
			return regexCompared(regexNode(.characterClass(characterClass), from: start), context)
		case "{":
			lexer.position = index
			let block = try parseRegexBlock()
			try expectRegexAssertionEnd(from: start)
			return regexCompared(
				regexNode(.interpolation(RegexInterpolation(source: .block(block), isPattern: true)), from: start), context)
		case "$", "@":
			lexer.position = index
			var node = try parseRegexVariable(isPattern: true, context)
			try expectRegexAssertionEnd(from: start)
			node.range = SourceRange(start, lexer.position)
			return node
		case "|":
			guard lexer.scalar(at: index + 1) == "w", lexer.scalar(at: index + 2) == ">" else {
				throw notYetImplemented("Boundaries other than <|w> in regexes", at: start)
			}
			lexer.position = index + 3
			return regexNode(.anchor(.wordBoundary), from: start)
		case "~":
			throw notYetImplemented("Recursion into the enclosing regex", at: start)
		case "&":
			// `<&name>`: the regex in lexical scope, called without a
			// capture. The ampersand stays in the name: it says where the
			// name is looked up.
			guard let end = lexer.identifierEnd(from: index + 1), lexer.scalar(at: end) == ">" else {
				throw notYetImplemented("Calls of routines with arguments in regexes", at: start)
			}
			let name = lexer.source.text(in: index..<end)
			lexer.position = end + 1
			let callee = regexCallee(
				named: lexer.source.text(in: (index + 1)..<end), range: SourceRange(start, lexer.position))
			return regexNode(.subrule(RegexSubrule(name: name, binding: .nonCapturing, callee: callee)), from: start)
		case "%":
			throw notYetImplemented("Hashes in regexes", at: start)
		default:
			break
		}

		var prefixBinding: RegexSubruleBinding? = nil
		if lead == "." {
			prefixBinding = .nonCapturing
		} else if lead == "?" || lead == "!" {
			let isNegated = lead == "!"
			prefixBinding = .lookahead(negated: isNegated)
			let after = lexer.scalar(at: index + 1)
			switch after {
			case ">":
				// `<?>` matches nothing, always; `<!>` never matches.
				lexer.position = index + 2
				return regexNode(isNegated ? .fail : .literal(""), from: start)
			case "{":
				lexer.position = index + 1
				let block = try parseRegexBlock()
				try expectRegexAssertionEnd(from: start)
				return regexNode(.codeAssertion(block, negated: isNegated), from: start)
			case "[", "+", "-", ":":
				lexer.position = index + 1
				let characterClass = try parseRegexCharacterClass(from: start)
				let inner = regexCompared(regexNode(.characterClass(characterClass), from: start), context)
				let lookaround = RegexLookaround(isBehind: false, isNegated: isNegated, pattern: inner)
				return regexNode(.lookaround(lookaround), from: start)
			case "|":
				guard isNegated, lexer.scalar(at: index + 2) == "w", lexer.scalar(at: index + 3) == ">" else {
					throw notYetImplemented("Boundaries other than <|w> in regexes", at: start)
				}
				lexer.position = index + 4
				return regexNode(.anchor(.notWordBoundary), from: start)
			default:
				break
			}
		}
		if prefixBinding != nil {
			index += 1
			lead = lexer.scalar(at: index)
		}

		// Names in front of an equals sign are further names of the capture.
		var aliases: [String] = []
		var nameStart = index
		var nameEnd = index
		while true {
			guard let end = lexer.identifierEnd(from: nameStart) else {
				if lead == ">" {
					throw notYetImplemented("Assertions without a name in regexes", at: start)
				}
				throw makeError(.regexUnrecognizedMetachar(metachar: "<"), at: start)
			}
			nameEnd = end
			if lexer.scalar(at: end) == "=" && prefixBinding == nil {
				aliases.append(lexer.source.text(in: nameStart..<end))
				nameStart = end + 1
				if lexer.scalar(at: nameStart) == "." {
					prefixBinding = .nonCapturing
					nameStart += 1
				}
				if CharacterClass.isOne(lexer.scalar(at: nameStart), of: "[+-:") {
					// `<name=[…]>`, `<name=:Prop>`: the character a class
					// matches, captured under the names.
					lexer.position = nameStart
					let characterClass = try parseRegexCharacterClass(from: start)
					var node = regexCompared(regexNode(.characterClass(characterClass), from: start), context)
					for alias in aliases.reversed() {
						node = regexNode(.capture(RegexCapture(name: alias, pattern: node, holdsCaptures: false)), from: start)
					}
					return node
				}
				continue
			}
			break
		}
		// Packages in front of the name say which grammar the rule is
		// taken from, as in `<Outer::Inner::rule>`; the capture is named
		// by all of it.
		var qualifiedParts: [String] = []
		if lexer.scalar(at: nameEnd) == ":" && lexer.scalar(at: nameEnd + 1) == ":" {
			qualifiedParts.append(lexer.source.text(in: nameStart..<nameEnd))
			while lexer.scalar(at: nameEnd) == ":" && lexer.scalar(at: nameEnd + 1) == ":",
				let partEnd = lexer.identifierEnd(from: nameEnd + 2)
			{
				qualifiedParts.append(lexer.source.text(in: (nameEnd + 2)..<partEnd))
				nameEnd = partEnd
			}
		}
		let name = lexer.source.text(in: nameStart..<nameEnd)
		var binding = prefixBinding ?? .capture(as: name)
		if case .nonCapturing = binding, let last = aliases.popLast() {
			// `<x=.name>`: captured under the alias only.
			binding = .capture(as: last)
		}
		lexer.position = nameEnd
		let after = lexer.peek()

		if CharacterClass.isWhitespace(after) {
			// A pattern after the name is what the rule works with.
			guard name == "before" || name == "after" else {
				throw notYetImplemented("Subrules that take a regex in regexes", at: start)
			}
			let pattern = try parseRegexBracketed(closer: ">", construct: "metachar:sym<assert>", context)
			var isNegated = false
			var captureName: String? = nil
			switch binding {
			case .lookahead(let negated):
				isNegated = negated
			case .capture(let captured):
				captureName = captured
			case .nonCapturing:
				break
			}
			let lookaround = RegexLookaround(
				isBehind: name == "after", isNegated: isNegated, pattern: pattern, captureName: captureName)
			return regexNode(.lookaround(lookaround), from: start)
		}

		var arguments: ArgumentList? = nil
		var call: Block? = nil
		if qualifiedParts.count > 1 && (after == "(" || after == ":") {
			throw notYetImplemented("Arguments of a rule named with its grammar in regexes", at: start)
		}
		if after == "(" && name == "at" {
			arguments = try parseParenthesizedArguments()
		} else if after == "(" || after == ":" {
			// The call is made by a block of its own: the arguments are
			// computed when the match gets here, and the method is called
			// on the match in progress, which is the topic.
			let argumentsStart = lexer.position
			noteRegexCode()
			let scope = openScope(.block)
			let topic = try variableReference(
				Variable(sigil: .scalar, name: "_", range: SourceRange(argumentsStart, argumentsStart)))
			let list: ArgumentList
			if after == "(" {
				list = try parseParenthesizedArguments()
			} else {
				// `<name: a, b>`: a list that the closing bracket ends.
				lexer.advance()
				try lexer.skipWhitespace()
				let outerStopper = expressionStopper
				expressionStopper = .scalar(">")
				let expression = try parseExpression(tighterThan: .listPrefix)
				expressionStopper = outerStopper
				try lexer.skipWhitespace()
				list = ArgumentList(
					arguments: try self.arguments(from: expression), range: SourceRange(argumentsStart, lexer.position))
			}
			let argumentFacts = closeScope()
			arguments = list
			let range = SourceRange(argumentsStart, lexer.position)
			let method = MethodCall(invocant: topic, name: name, nameRange: SourceRange(nameStart, nameEnd), arguments: list)
			let statement = Statement(kind: .expression(Expr(kind: .methodCall(method), range: range)), range: range)
			call = Block(statements: [statement], scope: scope, range: range, phases: argumentFacts.phases)
		}
		guard lexer.peek() == ">" else {
			throw regexAssertionUnclosed(from: start, at: lexer.position)
		}
		lexer.advance()
		if name == "sym", let symbol = regexSymbol, arguments == nil {
			// In a regex named `x:sym<text>` the name stands for the text.
			var node = regexCompared(regexNode(.literal(symbol), from: start), context)
			switch binding {
			case .capture(let captured):
				node = regexNode(.capture(RegexCapture(name: captured, pattern: node, holdsCaptures: false)), from: start)
			case .nonCapturing:
				break
			case .lookahead(let negated):
				let lookaround = RegexLookaround(isBehind: false, isNegated: negated, pattern: node)
				return regexNode(.lookaround(lookaround), from: start)
			}
			for alias in aliases.reversed() {
				node = regexNode(.capture(RegexCapture(name: alias, pattern: node, holdsCaptures: false)), from: start)
			}
			return node
		}
		// A regex declared in scope under the name is what the name calls;
		// with a dot in front only the rules every regex has are meant.
		var callee: Expr? = nil
		if qualifiedParts.count > 1 {
			callee = qualifiedRegexCallee(qualifiedParts, range: SourceRange(start, lexer.position))
		} else if lexer.scalar(at: nameStart - 1) != "." {
			callee = regexCallee(named: name, range: SourceRange(start, lexer.position))
		}
		var subrule = RegexSubrule(
			name: name, binding: binding, arguments: arguments, aliases: aliases, callee: callee, call: call)
		subrule.calleeIsMethod = qualifiedParts.count > 1
		return regexNode(.subrule(subrule), from: start)
	}

	/// Parses `< a b c >`: the words as an alternation of literals; the
	/// cursor is on the opening bracket.
	mutating func parseRegexWordAlternation(_ context: RegexContext) throws -> RegexNode {
		let start = lexer.position
		lexer.advance()
		var words: [RegexNode] = []
		while true {
			while CharacterClass.isWhitespace(lexer.peek()) {
				lexer.advance()
			}
			if lexer.isAtEnd {
				throw regexAssertionUnclosed(from: start, at: lexer.position)
			}
			if lexer.peek() == ">" {
				lexer.advance()
				break
			}
			let wordStart = lexer.position
			while !lexer.isAtEnd && !CharacterClass.isWhitespace(lexer.peek()) && lexer.peek() != ">" {
				lexer.advance()
			}
			let text = lexer.source.text(in: wordStart..<lexer.position)
			words.append(Parser.regexLiteral(text, context.modifiers, range: SourceRange(wordStart, lexer.position)))
		}
		if words.isEmpty {
			throw makeError(.regexNull, at: lexer.position)
		}
		if words.count == 1 {
			return words[0]
		}
		return regexNode(.alternation(.longestToken, words), from: start)
	}

	// MARK: Character classes

	/// Parses the sets of a character class and the closing bracket of the
	/// assertion; the cursor is on the first sign, bracket or colon.
	mutating func parseRegexCharacterClass(from start: Int) throws -> RegexCharacterClass {
		var terms: [RegexClassTerm] = []
		while true {
			skipRegexWhitespace()
			var isSubtracted = false
			let sign = lexer.peek()
			if sign == "+" || sign == "-" {
				isSubtracted = sign == "-"
				lexer.advance()
				skipRegexWhitespace()
			} else if !terms.isEmpty {
				throw regexAssertionUnclosed(from: start, at: lexer.position)
			}
			let next = lexer.peek()
			if next == "[" {
				lexer.advance()
				terms.append(RegexClassTerm(isSubtracted: isSubtracted, set: .items(try parseRegexClassItems(from: start))))
			} else if next == ":" {
				lexer.advance()
				terms.append(RegexClassTerm(isSubtracted: isSubtracted, set: .property(try parseRegexProperty(from: start))))
			} else if let end = lexer.identifierEnd(from: lexer.position) {
				let name = lexer.source.text(in: lexer.position..<end)
				lexer.position = end
				terms.append(RegexClassTerm(isSubtracted: isSubtracted, set: .named(name)))
			} else if lexer.isAtEnd {
				throw makeError(.regexUnterminated, at: lexer.position)
			} else {
				throw regexAssertionUnclosed(from: start, at: lexer.position)
			}
			skipRegexWhitespace()
			if lexer.peek() == ">" {
				lexer.advance()
				return RegexCharacterClass(terms: terms)
			}
		}
	}

	/// Parses a Unicode property after the colon: a name, with `!` in front
	/// for its complement and a value in brackets or parentheses.
	mutating func parseRegexProperty(from start: Int) throws -> RegexUnicodeProperty {
		var isNegated = false
		if lexer.peek() == "!" {
			isNegated = true
			lexer.advance()
		}
		var end = lexer.position
		while CharacterClass.isWord(lexer.scalar(at: end)) {
			end += 1
		}
		guard end > lexer.position else {
			throw regexAssertionUnclosed(from: start, at: lexer.position)
		}
		let name = lexer.source.text(in: lexer.position..<end)
		lexer.position = end
		var value: String? = nil
		let opener = lexer.peek()
		if opener == "<" || opener == "(" {
			let closer: Unicode.Scalar = opener == "<" ? ">" : ")"
			var valueEnd = lexer.position + 1
			while lexer.scalar(at: valueEnd) != closer {
				if valueEnd >= lexer.source.count {
					throw makeError(.regexUnterminated, at: valueEnd)
				}
				valueEnd += 1
			}
			var text = lexer.source.text(in: (lexer.position + 1)..<valueEnd)
			// A value in parentheses is a quoted string.
			if text.count >= 2, let first = text.first, first == "'" || first == "\"", text.last == first {
				text = String(text.dropFirst().dropLast())
			}
			value = text
			lexer.position = valueEnd + 1
		}
		return RegexUnicodeProperty(name: name, value: value, isNegated: isNegated)
	}

	/// One entry of a bracketed list as it is read: a character that can
	/// start a range, or a class that cannot.
	enum RegexClassEntry {
		case character(String)
		case builtin(RegexBuiltinClass, negated: Bool)
	}

	/// Reads one character or backslash sequence of a bracketed list.
	mutating func parseRegexClassEntry() throws -> RegexClassEntry {
		let next = lexer.peek()
		guard next == "\\" else {
			lexer.advance()
			return .character(String(next))
		}
		let start = lexer.position
		if start + 1 >= lexer.source.count {
			throw makeError(.regexUnterminated, at: start + 1)
		}
		let letter = lexer.peek(1)
		let isUppercase = letter.value >= 0x41 && letter.value <= 0x5A
		let lowercase = isUppercase ? Unicode.Scalar(UInt8(letter.value + 0x20)) : letter
		if let builtin = Parser.regexBackslashClasses[lowercase] {
			lexer.advance(2)
			return .builtin(builtin, negated: isUppercase)
		}
		if let text = Parser.regexBackslashCharacters[letter] {
			lexer.advance(2)
			return .character(text)
		}
		if letter == "b" {
			lexer.advance(2)
			return .character("\u{08}")
		}
		if letter == "x" || letter == "o" || letter == "c" {
			return .character(try lexer.scanBackslashSequence())
		}
		if CharacterClass.isWord(letter) {
			throw makeError(.unrecognizedBackslash(sequence: String(letter), suggestion: nil), at: start + 1)
		}
		lexer.advance(2)
		return .character(String(letter))
	}

	/// Parses the characters and ranges of a bracketed list and its closing
	/// bracket; the cursor is just past the opening one. Whitespace means
	/// nothing here either.
	mutating func parseRegexClassItems(from start: Int) throws -> [RegexClassItem] {
		var items: [RegexClassItem] = []
		while true {
			skipRegexWhitespace()
			if lexer.isAtEnd {
				throw makeError(.regexUnterminated, at: lexer.position)
			}
			if lexer.peek() == "]" {
				lexer.advance()
				return items
			}
			let entryStart = lexer.position
			if lexer.peek() == "-" && !items.isEmpty {
				// A hyphen between two characters is how other dialects write a range.
				var after = entryStart + 1
				while CharacterClass.isWhitespace(lexer.scalar(at: after)) {
					after += 1
				}
				if lexer.scalar(at: after) != "]" {
					throw makeError(
						.obsolete(
							old: "- as character range",
							replacement: ".. for range, for explicit - in character class, escape it or place it as the first or last thing",
							when: "in Raku"),
						at: entryStart + 1)
				}
			}
			let entry = try parseRegexClassEntry()
			guard case .character(let lower) = entry else {
				if case .builtin(let builtin, let negated) = entry {
					items.append(.builtin(builtin, negated: negated))
				}
				continue
			}
			let afterEntry = lexer.position
			skipRegexWhitespace()
			guard lexer.matches("..") else {
				lexer.position = afterEntry
				items.append(.character(lower))
				continue
			}
			lexer.advance(2)
			skipRegexWhitespace()
			if lexer.isAtEnd {
				throw makeError(.regexUnterminated, at: lexer.position)
			}
			guard case .character(let upper) = try parseRegexClassEntry() else {
				throw makeError(.adHoc(payload: "Illegal range endpoint in character class"), at: lexer.position)
			}
			// A range runs between two single code points.
			guard let low = lower.unicodeScalars.first, let high = upper.unicodeScalars.first,
				lower.unicodeScalars.count == 1, upper.unicodeScalars.count == 1
			else {
				throw makeError(.adHoc(payload: "Illegal range endpoint in character class"), at: entryStart)
			}
			if high.value < low.value {
				throw makeError(.adHoc(payload: "Illegal reversed character range"), at: entryStart)
			}
			items.append(.range(lower, upper))
		}
	}
}
