// Terms, postfix operators, calls and declarations.

extension Parser {
	/// A term as the expression parser needs it.
	struct TermResult {
		var expression: Expr
		/// The term is a scalar variable or a declaration of one.
		var isItemTarget = false
		/// False for a call that took the rest of the expression as its arguments.
		var acceptsPostfix = true
		/// The term is a number literal, after which a dot has rules of its own.
		var isNumber = false
	}

	/// Words that introduce constructs the parser does not handle yet. Meeting
	/// one is reported as such instead of reading the word as a routine call.
	static let unsupportedKeywords: Set<String> = [
		"macro", "regex", "token", "rule",
		"unit", "also",
		"require",
		"while", "until", "for", "given", "with", "without",
		"whenever", "react", "supply", "start", "hyper",
		"race", "anon", "augment", "supersede",
		"QUIT", "CLOSE", "DOC",
	]

	/// Names that stand for a package of the language itself wherever they
	/// are written. A label may carry such a name, but the name never
	/// stands for the label.
	public static let pseudoPackages: Set<String> = [
		"MY", "OUR", "CORE", "GLOBAL", "PROCESS", "COMPILING", "CALLER", "CALLERS", "DYNAMIC", "OUTER", "OUTERS",
		"LEXICAL", "UNIT", "SETTING", "CLIENT",
	]

	/// Kinds of routines that `multi` can stand in front of and that are not handled yet.
	static let unsupportedRoutineKeywords: Set<String> = ["macro", "regex", "token", "rule"]

	/// Words that open a quoting construct when a delimiter follows them.
	static let quoteKeywords: Set<String> = [
		"q", "qq", "Q", "qw", "qww", "qqw", "qqww", "qx", "qqx", "m", "mm", "rx", "s", "ss", "S", "Ss", "tr", "TR",
	]

	/// Words that continue a variable declaration with a trait.
	static let traitKeywords: Set<String> = ["is", "of", "does", "will", "where", "handles", "returns"]

	/// Why a routine may not be called without arguments.
	enum ArgumentRequirement {
		/// Other languages let the routine default to the topic.
		case topicDefault
		/// The routine has nothing sensible to do without arguments.
		case always
	}

	/// Routines that may not be called without arguments.
	static let argumentRequirements: [String: ArgumentRequirement] = [
		"say": .topicDefault, "print": .topicDefault, "abs": .topicDefault, "chomp": .topicDefault,
		"chop": .topicDefault, "chr": .topicDefault, "cos": .topicDefault, "defined": .topicDefault,
		"exp": .topicDefault, "lc": .topicDefault, "log": .topicDefault, "mkdir": .topicDefault,
		"ord": .topicDefault, "reverse": .topicDefault, "rmdir": .topicDefault, "sin": .topicDefault,
		"split": .topicDefault, "sqrt": .topicDefault, "uc": .topicDefault, "unlink": .topicDefault,
		"fc": .topicDefault,
		"WHAT": .always, "WHICH": .always, "WHERE": .always, "HOW": .always, "WHENCE": .always, "WHO": .always,
		"VAR": .always, "any": .always, "all": .always, "none": .always, "one": .always, "set": .always,
		"bag": .always, "tclc": .always, "wordcase": .always, "put": .always,
	]

	// MARK: Terms

	/// Parses a term at the cursor.
	/// - Returns: The term, or nil when nothing that can be a term starts here.
	mutating func parseTerm() throws -> TermResult? {
		if lexer.isAtEnd {
			return nil
		}
		try refuseDeepNesting()
		let start = lexer.position
		let next = lexer.peek()

		if declaresCircumfixes, let circumfix = try parseEarlyCircumfix() {
			return circumfix
		}
		if CharacterClass.isDigit(next) || (next == "." && CharacterClass.isDigit(lexer.peek(1))) {
			return try parseNumberTerm()
		}
		if next == "'" {
			return try parseSingleQuoted()
		}
		if next == "\"" {
			return try parseDoubleQuoted()
		}
		if Sigil(scalar: next) != nil {
			return try parseVariableTerm()
		}
		if next == "(" {
			return try parseParenthesizedTerm()
		}
		if CharacterClass.isIdentifierStart(next) {
			if declaresSymbolTerms, let declared = parseDeclaredSymbolTerm() {
				return declared
			}
			if next == "m" || next == "o", let declaration = try parseDeclaratorTerm() {
				return declaration
			}
			return try parseIdentifierTerm()
		}
		return try parseSymbolTerm(start: start, next: next)
	}

	/// Parses a term that starts with neither a digit, a quote, a sigil,
	/// a parenthesis nor a word; the cursor is at `start`, on `next`.
	///
	/// `parseTerm` and this function are on the stack through every
	/// nested term, so the forms that are seldom written are read by
	/// functions of their own that are never inlined.
	@inline(never)
	mutating func parseSymbolTerm(start: Int, next: Unicode.Scalar) throws -> TermResult? {
		if (next == "-" || next == "<") && (lexer.matches("->") || lexer.matches("<->")) {
			return try parseArrowBlock()
		}
		if let special = try parseSpelledSymbolTerm(start: start, next: next) {
			return special
		}
		// Where a term is expected, these characters open a term; after a
		// term the same characters are a subscript, a comparison or a division.
		switch next {
		case "[":
			return try parseArrayComposer()
		case "{":
			return try parseBlockTerm()
		case "<":
			return try parseWordList()
		case "/":
			return try parseRegexLiteral()
		case "«":
			return try parseInterpolatingWords()
		default:
			return try parseMarkTerm(start: start, next: next)
		}
	}

	/// Parses a term spelled with fixed symbols: the dispatch of a
	/// `proto`, a type of the surroundings after `::?`, a term of the
	/// operator table. The cursor is at `start`, on `next`.
	/// - Returns: The term, or nil (with the cursor unmoved) for anything else.
	@inline(never)
	mutating func parseSpelledSymbolTerm(start: Int, next: Unicode.Scalar) throws -> TermResult? {
		if next == "{" && lexer.matches("{*}") {
			return try parseDispatchTerm()
		}
		if next == ":" && lexer.matches("::?") {
			for name in Parser.compileTimeTypeNames {
				let written = "::?" + name
				let length = written.unicodeScalars.count
				if lexer.matches(written) && !CharacterClass.isWord(lexer.peek(length)) {
					lexer.advance(length)
					let range = SourceRange(start, lexer.position)
					return TermResult(expression: try compileTimeTypeReference(name, written: written, range: range))
				}
			}
		}
		return try parseTableTerm(start: start)
	}

	/// Parses a term that starts with a mark: a dot (a postfix applied
	/// to the topic), a colon (a pair, a number with a radix, a type, a
	/// signature), a backslash (an argument list kept as a value), or
	/// delimiters the program has declared. The cursor is at `start`, on
	/// `next`.
	@inline(never)
	mutating func parseMarkTerm(start: Int, next: Unicode.Scalar) throws -> TermResult? {
		switch next {
		case ".":
			// A postfix that starts with a dot and has nothing in front of
			// it applies to the topic. The term is the topic itself, with
			// no width; the dot is left for the postfix that follows.
			let after = lexer.peek(1)
			guard CharacterClass.isIdentifierStart(after) || CharacterClass.isOne(after, of: "([{<^?+*&!=")
				|| (after == ":" && lexer.peek(2) == ":")
			else {
				throw notYetImplemented("Method calls on the topic", at: start)
			}
			let topic = Variable(sigil: .scalar, name: "_", range: SourceRange(start, start))
			return TermResult(expression: try variableReference(topic))
		case ":":
			if lexer.peek(1) == ":", let type = try parseMarkedTypeName(start: start) {
				return type
			}
			if lexer.peek(1) == ":", let name = try parseRootName(start: start) {
				return name
			}
			if let number = try parseRadixNumber() {
				return number
			}
			if lexer.peek(1) == "{" {
				return try parseObjectHash()
			}
			if lexer.peek(1) == "(" {
				return try parseSignatureTerm()
			}
			let pair = try parseColonPair()
			let range = SourceRange(start, lexer.position)
			return TermResult(expression: Expr(kind: .pair(pair), range: range))
		case "\\":
			guard lexer.peek(1) == "(" else {
				return try parseTermCapture()
			}
			// An argument list kept as a value.
			lexer.advance()
			let arguments = try parseParenthesizedArguments()
			return TermResult(expression: Expr(kind: .capture(arguments), range: SourceRange(start, lexer.position)))
		default:
			if let circumfix = try parseDeclaredCircumfix() {
				return circumfix
			}
			if let quote = Parser.typographicQuotes[next] {
				return try parseTypographicQuote(quote)
			}
			return try parseNumeralTerm()
		}
	}

	/// Parses a declaration that starts with `my` or `our`, when one of
	/// the two words stands at the cursor as a declarator.
	///
	/// A way around the parser of terms that start with a word: a
	/// declaration is the most common place for an initializer, a block
	/// and further declarations to nest in, and the large frame of that
	/// parser would stay on the stack for every one of them. The word is
	/// a declarator under the conditions that parser has for it: no colon
	/// directly after it, and no `=>`, which would make it the key of a
	/// pair.
	/// - Returns: The declaration, or nil (with the cursor unmoved) when
	///   neither word stands at the cursor as a declarator.
	@inline(never)
	mutating func parseDeclaratorTerm() throws -> TermResult? {
		let start = lexer.position
		guard let end = lexer.identifierEnd(from: start) else {
			return nil
		}
		let isMy = end - start == 2 && lexer.matches("my")
		let isOur = end - start == 3 && lexer.matches("our")
		guard isMy || isOur, lexer.scalar(at: end) != ":", !isFollowedByFatArrow(at: end) else {
			return nil
		}
		if lexer.scalar(at: end) == "(" && environment.classify(Name(isMy ? "my" : "our")) == .routine {
			// A routine of that name called with parentheses directly
			// after the word: no declarator.
			return nil
		}
		lexer.position = end
		return try parseDeclaration(scope: isMy ? .my : .our, start: start)
	}

	/// Parses the name of a type with two colons in front of it, which
	/// say that it is the name of a type and change nothing else about it.
	///
	/// A function of its own: `parseTerm` stays on the stack through every
	/// nested term, and the locals of a form this rare would be part of
	/// its frame.
	/// - Parameter start: Where the first colon is; the cursor is there too.
	/// - Returns: The type, or nil (with the cursor unmoved) when what
	///   follows the colons is no name of a type the program can see.
	@inline(never)
	mutating func parseMarkedTypeName(start: Int) throws -> TermResult? {
		guard var nameEnd = lexer.identifierEnd(from: start + 2) else {
			return nil
		}
		var parts = [lexer.source.text(in: (start + 2)..<nameEnd)]
		while lexer.scalar(at: nameEnd) == ":" && lexer.scalar(at: nameEnd + 1) == ":",
			let partEnd = lexer.identifierEnd(from: nameEnd + 2)
		{
			parts.append(lexer.source.text(in: (nameEnd + 2)..<partEnd))
			nameEnd = partEnd
		}
		let name = Name(parts: parts)
		// A name that goes on with colons, and one no type carries, is
		// looked up package by package from where it stands.
		guard !(lexer.scalar(at: nameEnd) == ":" && lexer.scalar(at: nameEnd + 1) == ":"),
			!Parser.pseudoPackages.contains(parts[0]), environment.classify(name) == .type
		else {
			return nil
		}
		lexer.position = nameEnd
		return try typeTerm(name, start: start)
	}

	/// Parses braces with a colon in front of them: a hash that keeps its
	/// keys as the objects they are. The cursor is on the colon.
	///
	/// The braces are read like any others and have to come out as a hash;
	/// a block takes no colon.
	@inline(never)
	mutating func parseObjectHash() throws -> TermResult {
		let start = lexer.position
		lexer.advance()
		let (block, facts) = try parseBlockWithFacts()
		guard case .hashComposer(let composer) = blockValue(block, facts: facts).kind else {
			throw makeError(.adHoc(payload: "Not allowed to create a block with a colon prefix"), at: lexer.position)
		}
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .objectHashComposer(composer), range: range))
	}

	/// The value of a variable that names the place it is written at:
	/// `$?LINE` is the number of the line and `$?FILE` the name of the
	/// source. Nil for any other variable.
	@inline(never)
	func sourcePositionValue(_ variable: Variable) -> Expr? {
		guard variable.sigil == .scalar, variable.twigil == .compileTime, !variable.isQualified else {
			return nil
		}
		switch variable.name {
		case "LINE":
			let line = lexer.source.line(at: variable.range.lowerBound)
			return Expr(kind: .integer(IntegerLiteral(digits: String(line), radix: 10)), range: variable.range)
		case "FILE":
			return Expr(kind: .string(lexer.source.name), range: variable.range)
		default:
			return nil
		}
	}

	/// The symbol of the term that stands for the routine or method it is
	/// written in, as ``ExprKind/term(_:)`` carries it.
	public static let enclosingRoutineTerm = "&?ROUTINE"
	/// The symbol of the term that stands for the innermost block it is
	/// written in, as ``ExprKind/term(_:)`` carries it.
	public static let enclosingBlockTerm = "&?BLOCK"

	/// The value of a variable that names the code it is written in:
	/// `&?ROUTINE` is the routine or method around the place, whatever
	/// blocks lie between, and `&?BLOCK` the innermost block, which the
	/// body of a routine is as well. Nil for any other variable.
	///
	/// Each is a term of that spelling, with no node of its own: which
	/// code object it stands for is known where the code is generated,
	/// and so is whether a routine is around at all. A text compiled
	/// while the program runs may stand in a routine it does not show.
	@inline(never)
	func enclosingCodeReference(_ variable: Variable) -> Expr? {
		guard variable.sigil == .code, variable.twigil == .compileTime, !variable.isQualified else {
			return nil
		}
		switch variable.name {
		case "ROUTINE":
			return Expr(kind: .term(Parser.enclosingRoutineTerm), range: variable.range)
		case "BLOCK":
			return Expr(kind: .term(Parser.enclosingBlockTerm), range: variable.range)
		default:
			return nil
		}
	}

	mutating func parseNumberTerm() throws -> TermResult? {
		let start = lexer.position
		guard let scanned = try lexer.scanNumber() else {
			return nil
		}
		let end = lexer.position
		if scanned.hasLeadingZero, case .integer(let literal) = scanned.literal {
			let worry = makeError(.leadingZero(value: literal.digits), at: end)
			worries.append(worry)
		}

		let next = lexer.peek()
		// Doubled underscores after a decimal, binary or octal integer get their own
		// complaint; after a hexadecimal integer, a fraction or an exponent they read
		// as a word running into the number, which is the confusion below.
		if next == "_" && lexer.peek(1) == "_", case .integer(let literal) = scanned.literal, literal.radix != 16 {
			let sorrow = makeError(
				.adHoc(payload: "Only isolated underscores are allowed inside numbers"), at: end)
			sorrows.append(sorrow)
		}
		// An `i` directly after the digits, with no word running on, makes
		// the number imaginary; a program that declares a postfix `i` of
		// its own gets that operator instead.
		if next == "i" && !CharacterClass.isWord(lexer.peek(1)) && !declaredPostfixFollows(at: end) {
			lexer.advance()
			return TermResult(expression: Expr(kind: .imaginary(scanned.literal), range: SourceRange(start, end + 1)))
		}
		// A number cannot run into a word: `3x2` is no repetition and `1e` no exponent.
		// A postfix operator the program has declared with a word for its
		// symbol is the one word that may follow directly.
		if CharacterClass.isIdentifierStart(next) && !declaredPostfixFollows(at: end) {
			throw makeError(.confused(reason: "Confused"), at: end)
		}
		if next == ".", case .integer = scanned.literal, !prefixCallFollows(at: end) {
			// A point after an integer starts a method call or a fraction, never nothing.
			let after = lexer.peek(1)
			let atEnd = lexer.position + 1 >= lexer.source.count
			if !atEnd && adverbFollows(at: end + 1) {
				// An adverb cannot be applied with a dot: the point is all
				// that is wrong.
				throw makeError(.illegalDecimal, at: end + 1)
			}
			if after == ":" && lexer.peek(2) == ":" {
				// `5.::Int::abs`: a number cannot be the invocant of a
				// call written this way, and nothing else is wrong.
				throw makeError(.illegalDecimal, at: end + 1)
			}
			if !atEnd && CharacterClass.isWhitespace(after) {
				// The point is wrong, but a method call written with
				// space after its dot may follow; the parse goes on.
				let sorrow = makeError(.illegalDecimal, at: end + 1)
				sorrows.append(sorrow)
			} else if atEnd || CharacterClass.isOne(after, of: ",=:;)]}") {
				let sorrow = makeError(.illegalDecimal, at: end + 1)
				sorrows.append(sorrow)
				throw makeError(.malformed(what: "postfix call"), at: end + 1)
			}
		}

		let kind: ExprKind
		switch scanned.literal {
		case .integer(let literal): kind = .integer(literal)
		case .decimal(let literal): kind = .decimal(literal)
		case .floating(let literal): kind = .floating(literal)
		}
		return TermResult(expression: Expr(kind: kind, range: SourceRange(start, end)), isNumber: true)
	}

	mutating func parseVariableTerm() throws -> TermResult {
		// On the stack while what a sigil stands in front of is parsed,
		// so each group of forms is read by a function of its own.
		let start = lexer.position
		if let capture = try parseCaptureVariable() {
			// `$0`, `$<name>`: a capture of the last match.
			return TermResult(expression: capture)
		}
		if CharacterClass.isOne(lexer.peek(1), of: "([{"), let contextualized = try parseSigilContextualizer(start: start) {
			return contextualized
		}
		if let special = try parseSigilSpecialForm(start: start) {
			return special
		}
		return try parseNamedVariableTerm(start: start)
	}

	/// Parses a sigil directly in front of parentheses, an array
	/// composer, a hash composer or a block: it says how to take what
	/// they give. The cursor is on the sigil at `start`.
	/// - Returns: The term, or nil (with the cursor unmoved) for the sigil `&`.
	@inline(never)
	mutating func parseSigilContextualizer(start: Int) throws -> TermResult? {
		if lexer.peek(1) == "(", let sigil = Sigil(scalar: lexer.peek()), sigil != .code {
			// A sigil directly in front of parentheses says how to take what they give.
			lexer.advance()
			let content = try parseParenthesizedTerm(runsStatements: true).expression
			let node = Contextualizer(sigil: sigil, content: content)
			// `$( … ) = …` assigns one item, as to a scalar variable.
			return TermResult(
				expression: Expr(kind: .contextualizer(node), range: SourceRange(start, lexer.position)),
				isItemTarget: sigil == .scalar)
		}
		if CharacterClass.isOne(lexer.peek(1), of: "[{"), let sigil = Sigil(scalar: lexer.peek()), sigil != .code {
			// A sigil directly in front of an array composer, a hash composer
			// or a block does the same to the value of that term: `$[1, 2]`
			// is one item, not a list of two.
			if lexer.peek(1) == "{", let obsolete = obsoleteBracedSigil(at: start, inString: false) {
				throw obsolete
			}
			lexer.advance()
			guard let content = try parseTerm()?.expression else {
				throw makeError(.confused(reason: "Confused"), at: start + 1)
			}
			let node = Contextualizer(sigil: sigil, content: content)
			return TermResult(expression: Expr(kind: .contextualizer(node), range: SourceRange(start, lexer.position)))
		}
		return nil
	}

	/// Parses the forms after a sigil that are no plain variable: an
	/// infix operator or a metaoperator named in brackets after `&`, and
	/// a variable with a second sigil in front of it. The cursor is on the
	/// sigil at `start`.
	/// - Returns: The term, or nil (with the cursor unmoved) for anything else.
	@inline(never)
	mutating func parseSigilSpecialForm(start: Int) throws -> TermResult? {
		if lexer.peek() == "&" && lexer.peek(1) == "[",
			let match = operators.longestMatch(.infix, in: lexer.scalars, at: start + 2),
			lexer.scalar(at: start + 2 + match.length) == "]"
		{
			// `&[+]`: the short way to name the routine behind an infix operator.
			let end = start + 2 + match.length + 1
			lexer.position = end
			let variable = Variable(sigil: .code, name: match.entry.routineName, range: SourceRange(start, end))
			return TermResult(expression: try variableReference(variable))
		}
		if lexer.peek() == "&" && lexer.peek(1) == "[", let routine = try parseBracketedMetaoperatorValue() {
			// `&[R-]`: the routine of a metaoperator.
			return routine
		}
		if Sigil(scalar: lexer.peek(1)) != nil, let contextualized = try parseContextualizedVariable() {
			return contextualized
		}
		if lexer.peek() == "$" && lexer.peek(1) == "." && lexer.peek(2) == "^" && CharacterClass.isIdentifierStart(lexer.peek(3)) {
			return TermResult(expression: try parseSelfMetaMethodCall(start: start))
		}
		return nil
	}

	/// Refuses `HOW` and `WHAT` as the name behind `.^`: these two are no
	/// methods, they ask the value itself, so the metaobject has nothing
	/// to call.
	/// - Parameters:
	///   - name: The name written behind the mark.
	///   - position: Where the name starts.
	@inline(never)
	func refuseMacroOfMetaobject(_ name: String, at position: Int) throws {
		if name == "HOW" || name == "WHAT" {
			throw makeError(.adHoc(payload: "Cannot use .^ on a non-identifier method call"), at: position)
		}
	}

	/// Parses `$.^name`: the method `name` of the metaobject, called for
	/// the invocant as `self.^name` calls it, with arguments that may
	/// follow. The cursor is on the sigil at `start`.
	@inline(never)
	mutating func parseSelfMetaMethodCall(start: Int) throws -> Expr {
		guard selfDepth > 0 else {
			let end = lexer.identifierEnd(from: start + 3) ?? start + 3
			let name = lexer.source.text(in: (start + 2)..<end)
			throw noSelfError(Variable(sigil: .scalar, twigil: .accessor, name: name, range: SourceRange(start, end)))
		}
		lexer.advance(3)
		let suffix = try parseMethodCallSuffix(dotStart: start + 1)
		if suffix.qualifier != nil {
			throw notYetImplemented("Package-qualified names of metaobject methods", at: start)
		}
		try refuseMacroOfMetaobject(suffix.name, at: start + 3)
		// The invocant is not written: it has no width.
		let invocant = Expr(kind: .selfReference, range: SourceRange(start, start))
		return Parser.apply(.metaMethodCall(suffix), to: invocant)
	}

	/// Parses a variable with a name, or a sigil alone; the cursor is on
	/// the sigil at `start`.
	@inline(never)
	mutating func parseNamedVariableTerm(start: Int) throws -> TermResult {
		guard var variable = lexer.scanVariable() else {
			if lexer.peek(1) == ":" && lexer.peek(2) == ":",
				CharacterClass.isOne(lexer.peek(3), of: "(<{") || CharacterClass.isIdentifierStart(lexer.peek(3)),
				let sigil = Sigil(scalar: lexer.peek())
			{
				// `$::($name)`, `$::<x>`, `$::{…}`: a name looked up from
				// the place it is written in.
				lexer.advance()
				return try parseWalkedName(sigil: sigil, twigil: nil, start: start)
			}
			if lexer.peek(1) == "\\" && start + 2 >= lexer.source.count {
				// A sigil alone, and a backslash with nothing left to hide:
				// neither a variable nor anything that could follow one.
				throw makeError(.confused(reason: "Confused"), at: start + 1)
			}
			// `$++` counts the times the place is reached.
			let following = lexer.scalar(at: start + 1)
			let isStepped = (following == "+" || following == "-") && lexer.scalar(at: start + 2) == following
			if let sigil = Sigil(scalar: lexer.peek()), sigil != .code,
				endsAnonymousVariable(at: start + 1) || isStepped
			{
				// A sigil alone is a variable without a name that keeps its
				// value the way one declared with `state` does: every
				// place it is written at has a container of its own.
				lexer.advance()
				let declaration = AnonymousVariableDeclaration(scope: .state, type: nil, sigil: sigil, initializer: nil)
				return TermResult(
					expression: Expr(kind: .anonymousVariable(declaration), range: SourceRange(start, start + 1)),
					isItemTarget: sigil == .scalar)
			}
			throw notYetImplemented("Special variables and contextualizers", at: start)
		}
		try takeNamePairs(of: &variable)
		if variable.name == "/", variable.twigil == nil, variable.sigil == .scalar, let obsolete = obsoleteRecordSeparator() {
			throw obsolete
		}
		if startsWalkedName(variable) {
			// `$MY::x`, `$Foo::($part)::x`: read again as a name walked
			// package by package, from just past the sigil and the twigil.
			lexer.position = start + (variable.twigil == nil ? 1 : 2)
			return try parseWalkedName(sigil: variable.sigil, twigil: variable.twigil, start: start)
		}
		if let named = operatorRoutineName(after: variable) {
			if let routine = try metaoperatorValue(
				category: variable.name, colonAt: variable.range.upperBound, range: SourceRange(start, named.end))
			{
				// `&infix:<R->`: a metaoperator has no routine of that
				// name; the library makes one.
				lexer.position = named.end
				return TermResult(expression: routine)
			}
			// `&infix:<+>`: the routine behind an operator, under the name
			// a call of the operator looks for.
			lexer.position = named.end
			variable = Variable(sigil: .code, name: named.name, range: SourceRange(start, named.end))
		} else if variable.sigil == .code, lexer.peek() == ":", let named = try computedOperatorRoutineName(after: variable) {
			// `&infix:[$sym]`, `&infix:«$sym»`: the symbol is known by
			// the time the text is read.
			lexer.position = named.end
			variable = Variable(sigil: .code, name: named.name, range: SourceRange(start, named.end))
		}
		if variable.twigil == .accessor && !variable.isQualified {
			// `$.x` calls the method `x` on the invocant; arguments may follow.
			var arguments: ArgumentList? = nil
			if lexer.peek() == "(" {
				arguments = try parseParenthesizedArguments()
			} else if lexer.peek() == ":" && CharacterClass.isWhitespace(lexer.peek(1)) {
				lexer.advance()
				try lexer.skipWhitespace()
				let expression = try parseExpression(tighterThan: .listPrefix, afterInfix: true)
				arguments = ArgumentList(arguments: try self.arguments(from: expression), range: expression.range)
			}
			let call = try accessorCall(variable, arguments: arguments)
			return TermResult(expression: call, isItemTarget: variable.sigil == .scalar && arguments == nil)
		}
		let expression = try variableReference(variable)
		return TermResult(expression: expression, isItemTarget: variable.sigil == .scalar)
	}

	/// The error for a quoted text assigned to `$/`, as in `$/ = "\n"`:
	/// how another language sets what ends a line of input. The cursor
	/// is just past the variable. Nil for anything else after it: the
	/// variable holds the last match and may be given another.
	@inline(never)
	func obsoleteRecordSeparator() -> SyntaxError? {
		var index = lexer.position
		while CharacterClass.isWhitespace(lexer.scalar(at: index)), index < lexer.source.count {
			index += 1
		}
		guard lexer.scalar(at: index) == "=" else {
			return nil
		}
		index += 1
		while CharacterClass.isWhitespace(lexer.scalar(at: index)), index < lexer.source.count {
			index += 1
		}
		guard lexer.scalar(at: index) == "\"" || lexer.scalar(at: index) == "'" else {
			return nil
		}
		return makeError(
			.obsolete(old: "$/ variable", replacement: "the filehandle's .nl-in attribute", when: "in Raku"),
			at: lexer.position)
	}

	/// Parses a variable with a sigil in front of it, as in `@$x` and
	/// `%$h`: the sigil says how to take what the variable holds. The
	/// cursor is on the first sigil.
	///
	/// The sigil applies to the variable alone: in `%$h.keys` the method is
	/// called on the hash. Several sigils nest, the last one applied first.
	/// - Returns: The term, or nil (with the cursor unmoved) when no
	///   variable follows the sigils.
	@inline(never)
	mutating func parseContextualizedVariable() throws -> TermResult? {
		let start = lexer.position
		guard let sigil = Sigil(scalar: lexer.peek()) else {
			return nil
		}
		if sigil == .code {
			// `&$x` takes what the scalar holds as code, which it is
			// already or no call of it will work: the term is the
			// variable. Parentheses after it call the code.
			var probe = lexer
			probe.advance()
			guard probe.peek() == "$", probe.scanVariable() != nil else {
				return nil
			}
			lexer.advance()
			var content = try parseVariableTerm().expression
			content.range = SourceRange(start, lexer.position)
			return TermResult(expression: content)
		}
		var probe = lexer
		probe.advance()
		while let next = Sigil(scalar: probe.peek()), next != .code, Sigil(scalar: probe.peek(1)) != nil {
			probe.advance()
		}
		guard let inner = Sigil(scalar: probe.peek()), inner != .code, probe.scanVariable() != nil else {
			return nil
		}
		lexer.advance()
		let content = try parseVariableTerm().expression
		let node = Contextualizer(sigil: sigil, content: content)
		return TermResult(
			expression: Expr(kind: .contextualizer(node), range: SourceRange(start, lexer.position)),
			isItemTarget: sigil == .scalar)
	}

	/// The error for a sigil directly in front of braces that hold what
	/// another language writes there to reach a variable through a
	/// reference, as in `${$x}` and `@{$x}`; nil when the braces are
	/// anything else, such as a hash to take as one item.
	/// - Parameters:
	///   - index: Where the sigil stands; a brace follows it.
	///   - inString: The form stands in a string that interpolates.
	@inline(never)
	func obsoleteBracedSigil(at index: Int, inString: Bool) -> SyntaxError? {
		let sigil = lexer.scalar(at: index)
		guard sigil == "$" || sigil == "@" else {
			return nil
		}
		var close = index + 2
		while close < lexer.source.count && lexer.scalar(at: close) != "}" {
			close += 1
		}
		guard close < lexer.source.count else {
			return nil
		}
		var text = lexer.source.text(in: (index + 2)..<close)
		let scalars = Array(text.unicodeScalars)
		if !scalars.contains(where: { !CharacterClass.isWhitespace($0) }) {
			return nil
		}
		// A pair or a flattened hash between the braces composes a hash.
		for (offset, scalar) in scalars.enumerated() where offset + 1 < scalars.count {
			let next = scalars[offset + 1]
			if (scalar == "=" && next == ">") || (scalar == ":" && CharacterClass.isIdentifierStart(next) && next != "_")
				|| (scalar == "|" && next == "%")
			{
				return nil
			}
		}
		let written = lexer.source.text(in: index..<(close + 1))
		let isName = scalars.allSatisfy { CharacterClass.isWord($0) || $0 == ":" }
		let replacement: String
		if !isName {
			replacement = "\(sigil)(\(text)) for hard ref or \(sigil)::(\(text)) for symbolic ref"
		} else {
			if scalars.allSatisfy({ CharacterClass.isDigit($0) }), let number = Int(text), number > 0 {
				// Captures are counted from zero here.
				text = String(number - 1)
			}
			replacement = inString ? "{\(sigil)\(text)}" : "\(sigil)\(text)"
		}
		return makeError(.obsolete(old: written, replacement: replacement, when: "in Raku"), at: close + 1)
	}

	/// Reads the symbol that turns a variable such as `&infix` into the
	/// name of the routine behind an operator; the cursor is just past the
	/// variable and is not moved.
	///
	/// The symbol stands in `<…>`, `«…»` or `<<…>>`, taken as written:
	/// space around it does not count, and two words are the opening and
	/// the closing part of an operator that has both. A symbol that would
	/// interpolate, and one given as an expression in `[…]`, are not read.
	/// - Returns: The name of the routine and the offset just past the
	///   closing bracket, or nil when no such symbol follows.
	func operatorRoutineName(after variable: Variable) -> (name: String, end: Int)? {
		guard variable.sigil == .code, variable.twigil == nil, let category = OperatorCategory(rawValue: variable.name)
		else {
			return nil
		}
		return operatorRoutineName(category: category, colonAt: variable.range.upperBound)
	}

	/// Reads the colon and the bracketed symbol that follow the word of a
	/// category, as in `infix:<+>`; nothing is consumed.
	///
	/// A symbol that is another spelling of a standard operator names the
	/// routine of that operator: there is one routine behind both.
	/// - Parameter colonAt: The offset just past the word.
	/// - Returns: The name of the routine and the offset just past the
	///   closing bracket, or nil when no such symbol stands there.
	func operatorRoutineName(category: OperatorCategory, colonAt: Int) -> (name: String, end: Int)? {
		guard let written = operatorSymbol(category: category, colonAt: colonAt) else {
			return nil
		}
		let name = OperatorEntry.routineName(category: category, symbol: written.symbol, closing: written.closing)
		return (name, written.end)
	}

	/// Reads the colon and the bracketed symbol that follow the word of a
	/// category, as in `infix:<+>`; nothing is consumed.
	/// - Parameter colonAt: The offset just past the word.
	/// - Returns: The symbol, with another spelling of a standard operator
	///   replaced by the standard one; the closing part of an operator
	///   written as two words; and the offset just past the closing bracket.
	///   Nil when no such symbol stands there.
	func operatorSymbol(category: OperatorCategory, colonAt: Int) -> (symbol: String, closing: String?, end: Int)? {
		guard let written = writtenOperatorWords(colonAt: colonAt) else {
			return nil
		}
		return operatorSymbol(category: category, from: written)
	}

	/// The words written as the symbol of an operator, and where they end.
	struct OperatorWords {
		/// The words in source order: one for most operators, two for
		/// those with an opening and a closing part.
		var words: [String]
		/// The offset just past the closing bracket.
		var end: Int
	}

	/// The symbol an operator of a category is known by, from the words
	/// of its name: nil unless there are one or two of them.
	func operatorSymbol(
		category: OperatorCategory, from written: OperatorWords
	) -> (symbol: String, closing: String?, end: Int)? {
		let words = written.words
		guard words.count == 1 || words.count == 2 else {
			return nil
		}
		var symbol = words[0]
		if words.count == 1, let canonical = operators.entry(category, symbol)?.aliasOf {
			symbol = canonical
		}
		return (symbol, words.count == 2 ? words[1] : nil, written.end)
	}

	/// Reads the colon and the bracketed symbol that follow the word of a
	/// category when the symbol is written out: in `<…>`, in `«…»` or
	/// `<<…>>` without anything that interpolates, or in `[…]` as quoted
	/// texts without a backslash. Nothing is consumed.
	/// - Parameter colonAt: The offset just past the word.
	/// - Returns: The words of the symbol, any number of them, or nil
	///   when no symbol written out stands there.
	func writtenOperatorWords(colonAt: Int) -> OperatorWords? {
		guard lexer.scalar(at: colonAt) == ":" else {
			return nil
		}
		return bracketedOperatorWords(open: colonAt + 1)
	}

	/// Reads a symbol written out in brackets, as
	/// ``writtenOperatorWords(colonAt:)`` does, from the opening bracket on.
	/// - Parameter open: The offset where the opening bracket would stand.
	func bracketedOperatorWords(open: Int) -> OperatorWords? {
		var index = open
		if lexer.scalar(at: index) == "[" {
			return quotedOperatorWords(open: index)
		}
		let closer: [Unicode.Scalar]
		let interpolates: Bool
		if lexer.scalar(at: index) == "<" && lexer.scalar(at: index + 1) == "<" {
			closer = [">", ">"]
			interpolates = true
			index += 2
		} else if lexer.scalar(at: index) == "<" {
			closer = [">"]
			interpolates = false
			index += 1
		} else if lexer.scalar(at: index) == "«" {
			closer = ["»"]
			interpolates = true
			index += 1
		} else {
			return nil
		}
		let symbolStart = index
		var escapes = false
		while index < lexer.source.count {
			let next = lexer.scalar(at: index)
			if next == closer[0] && (closer.count == 1 || lexer.scalar(at: index + 1) == closer[1]) {
				break
			}
			if !interpolates && next == "\\" && CharacterClass.isOne(lexer.scalar(at: index + 1), of: "<>\\") {
				// A backslash keeps an angle bracket, and itself, part of the symbol.
				escapes = true
				index += 2
				continue
			}
			if CharacterClass.isVerticalWhitespace(next) || (interpolates && CharacterClass.isOne(next, of: "$@%{\\")) {
				return nil
			}
			if interpolates && next == "&" && CharacterClass.isIdentifierStart(lexer.scalar(at: index + 1)) {
				// Only a name after it makes the ampersand a call to
				// interpolate; alone it is part of the symbol, as in `(&)`.
				return nil
			}
			index += 1
		}
		guard index < lexer.source.count else {
			return nil
		}
		var written = lexer.source.text(in: symbolStart..<index)
		if escapes {
			var plain = String.UnicodeScalarView()
			var position = symbolStart
			while position < index {
				if lexer.scalar(at: position) == "\\" && CharacterClass.isOne(lexer.scalar(at: position + 1), of: "<>\\") {
					position += 1
				}
				plain.append(lexer.scalar(at: position))
				position += 1
			}
			written = String(plain)
		}
		let words = written.split(whereSeparator: { $0.isWhitespace })
		return OperatorWords(words: words.map { String($0) }, end: index + closer.count)
	}

	/// Reads the symbol of an operator written as quoted texts in square
	/// brackets, as in `['+']` and `["@", "@"]`; nothing is consumed.
	///
	/// Only texts that stand for themselves are read here: a backslash,
	/// and in double quotes anything that could interpolate, need the
	/// parser of quoted texts.
	/// - Parameter open: The offset of the opening bracket.
	func quotedOperatorWords(open: Int) -> OperatorWords? {
		var index = open + 1
		var words: [String] = []
		let count = lexer.source.count
		while true {
			while index < count && CharacterClass.isWhitespace(lexer.scalar(at: index)) {
				index += 1
			}
			let quote = lexer.scalar(at: index)
			guard index < count, quote == "'" || quote == "\"" else {
				return nil
			}
			index += 1
			let textStart = index
			while index < count && lexer.scalar(at: index) != quote {
				let next = lexer.scalar(at: index)
				if next == "\\" || CharacterClass.isVerticalWhitespace(next) {
					return nil
				}
				if quote == "\"" && CharacterClass.isOne(next, of: "$@%{&") {
					return nil
				}
				index += 1
			}
			guard index < count else {
				return nil
			}
			words += Parser.words(of: lexer.source.text(in: textStart..<index))
			index += 1
			while index < count && CharacterClass.isWhitespace(lexer.scalar(at: index)) {
				index += 1
			}
			if lexer.scalar(at: index) == "," {
				index += 1
				continue
			}
			guard lexer.scalar(at: index) == "]" else {
				return nil
			}
			return OperatorWords(words: words, end: index + 1)
		}
	}

	/// The error for a variable that needs an invocant where there is none.
	func noSelfError(_ variable: Variable) -> SyntaxError {
		// An attribute declared without a twigil is named the way the
		// program wrote it, which is without one.
		var shown = variable.text
		if variable.twigil == .attribute, lexer.scalar(at: variable.range.lowerBound + 1) != "!" {
			shown = variable.sigil.rawValue + variable.name
		}
		return makeError(
			.custom(
				typeName: "X::Syntax::NoSelf",
				fields: [SyntaxError.Field("variable", .string(shown))],
				message: "Variable \(shown) used where no 'self' is available"),
			at: variable.range.lowerBound)
	}

	/// Builds the node for an attribute read or written directly, as in `$!x`.
	///
	/// The attribute may be declared further down in the class, so the use
	/// is only recorded here; the class checks it when its body closes.
	mutating func attributeReference(_ variable: Variable) throws -> Expr {
		guard selfDepth > 0 else {
			throw noSelfError(variable)
		}
		if !classContexts.isEmpty {
			classContexts[classContexts.count - 1].attributeUses.append(variable)
		} else if let enclosingObject, let known = enclosingObject.attributes,
			!known.contains(variable.sigil.rawValue + variable.name)
		{
			// The class around the text is complete: no declaration can follow.
			let context = ClassContext(
				name: enclosingObject.name, kind: enclosingObject.isRole ? .role : .class, attributeUses: [variable])
			try checkAttributeUses(of: context)
		}
		return Expr(kind: .attributeVariable(variable), range: variable.range)
	}

	/// Builds the node for a variable with the twigil `.`: a call of the
	/// method of that name on the invocant, taken the way the sigil says.
	/// - Parameter arguments: The arguments written after the variable, or nil without any.
	func accessorCall(_ variable: Variable, arguments: ArgumentList?) throws -> Expr {
		guard selfDepth > 0 else {
			throw noSelfError(variable)
		}
		let start = variable.range.lowerBound
		let end = variable.range.upperBound
		if partialObjectDepth > 0 {
			// The value an attribute starts out with is computed while
			// the object is being built: no method of its class can be
			// called on it yet.
			throw makeError(
				.custom(
					typeName: "X::Syntax::VirtualCall",
					fields: [SyntaxError.Field("call", .string(variable.text))],
					message: "Virtual method call \(variable.text) may not be used on partially constructed object "
						+ "(maybe you mean \(variable.sigil.rawValue)!\(variable.name) for direct attribute access here?)"),
				at: start)
		}
		// The invocant is not written: it has no width.
		let invocant = Expr(kind: .selfReference, range: SourceRange(start, start))
		let call = MethodCall(
			invocant: invocant, name: variable.name, nameRange: SourceRange(start + 2, end),
			arguments: arguments ?? ArgumentList(arguments: [], range: SourceRange(end, end)))
		let range = SourceRange(start, max(end, arguments?.range.upperBound ?? end))
		let expression = Expr(kind: .methodCall(call), range: range)
		// With `&` the value is what the method gives, like with `$`.
		if variable.sigil == .scalar || variable.sigil == .code {
			return expression
		}
		return Expr(kind: .contextualizer(Contextualizer(sigil: variable.sigil, content: expression)), range: range)
	}

	/// The names that stand for a type of the surroundings after `$?` and `::?`.
	static let compileTimeTypeNames = ["CLASS", "ROLE", "PACKAGE", "MODULE"]

	/// True when a module is open around the cursor: the block of one,
	/// the rest of a file after `unit module`, or a module the text
	/// stands in without showing it.
	@inline(never)
	func standsInModule() -> Bool {
		if unitPackageKeyword == .module {
			return true
		}
		for facts in scopeFacts {
			if case .package(let owner)? = facts.kind, declaredPackageKeywords[owner.text] == .module {
				return true
			}
		}
		return environment.standsInModule()
	}

	/// Builds the node for `$?CLASS`, `$?ROLE` or `$?PACKAGE`, or for the
	/// same name after `::?`.
	///
	/// The package is whatever encloses the term. The role is the innermost
	/// role around it. The class is what the innermost class or role
	/// around the term says: that class itself, or, in a role, the class
	/// the role is being added to.
	/// - Parameters:
	///   - name: One of ``compileTimeTypeNames``.
	///   - written: The term as written, for the diagnostic.
	func compileTimeTypeReference(_ name: String, written: String, range: SourceRange) throws -> Expr {
		if name == "PACKAGE" {
			return Expr(kind: .currentPackage, range: range)
		}
		if name == "MODULE" && standsInModule() {
			return Expr(kind: .currentModule, range: range)
		}
		if name == "ROLE", let role = classContexts.last(where: { $0.kind == .role }) {
			return Expr(kind: .currentRole(role.name), range: range)
		}
		if name == "CLASS", let context = classContexts.last {
			let kind: ExprKind = context.kind == .role ? .composingClass(context.name) : .currentClass(context.name)
			return Expr(kind: kind, range: range)
		}
		// Outside of every class the text shows, the class or role of the
		// method the text stands in answers.
		if let enclosingObject, classContexts.isEmpty {
			if name == "ROLE" && enclosingObject.isRole {
				return Expr(kind: .currentRole(enclosingObject.name), range: range)
			}
			if name == "CLASS" {
				let kind: ExprKind =
					enclosingObject.isRole ? .composingClass(enclosingObject.name) : .currentClass(enclosingObject.name)
				return Expr(kind: kind, range: range)
			}
		}
		if written.hasPrefix("::") {
			// Written as the name of a type, it is a name nothing has.
			throw makeError(
				.custom(
					typeName: "X::NoSuchSymbol",
					fields: [SyntaxError.Field("symbol", .string(written))],
					message: "No such symbol '\(written)'"),
				at: range.lowerBound)
		}
		throw makeError(.undeclared(what: "Variable", symbol: written), at: range.lowerBound)
	}

	/// Builds the node for a use of a variable, after checking that it may be used here.
	mutating func variableReference(_ variable: Variable) throws -> Expr {
		if variable.twigil == .dynamic, variable.isQualified,
			!Parser.pseudoPackages.contains(Name.split(variable.name).first ?? "")
		{
			try refuseDynamicPackage(variable)
		}
		if variable.isQualified, let walked = walkedVariable(variable) {
			return walked
		}
		if !variable.isQualified, let twigil = variable.twigil {
			// These are not looked up as variables: they name a part of the
			// object the method was called on, or the class around the use.
			switch twigil {
			case .attribute:
				return try attributeReference(variable)
			case .accessor:
				return try accessorCall(variable, arguments: nil)
			case .compileTime where variable.sigil == .scalar && Parser.compileTimeTypeNames.contains(variable.name):
				return try compileTimeTypeReference(variable.name, written: variable.text, range: variable.range)
			case .positionalPlaceholder, .namedPlaceholder:
				return try placeholderReference(variable)
			// Whatever the sigil, the value is the one object that
			// stands for the sublanguage.
			case .sublanguage where variable.sigil != .code:
				return try sublanguageReference(variable)
			case .compileTime:
				if let value = sourcePositionValue(variable) {
					return value
				}
				if let code = enclosingCodeReference(variable) {
					return code
				}
				if environment.isDeclared(variable) {
					// A constant the program declared under such a name.
					return Expr(kind: .variable(variable), range: variable.range)
				}
			default:
				break
			}
		}
		if Parser.collectsArguments(variable) && !environment.isDeclared(variable) {
			// `@_` and `%_` that nothing around declares are parameters of
			// the scope they are used in: they take what is left of the
			// arguments. Once a scope has them, the scopes inside it see
			// its variables under these names.
			return try placeholderReference(variable)
		}
		if openAttributeAliases > 0, variable.twigil == nil, !variable.isQualified, isAttributeAlias(variable.text) {
			// The short name of an attribute declared without a twigil.
			var attribute = variable
			attribute.twigil = .attribute
			return try attributeReference(attribute)
		}
		try requireSupported(variable, as: .reference)
		// A dynamic variable may stand in its own initializer: the name is
		// looked up when the program runs, so nothing is circular in the text.
		if variable.twigil != .dynamic && initializingVariables.contains(variable.text) {
			throw makeError(.variableInitializer(name: variable.text), at: variable.range.lowerBound)
		}
		if variable.isQualified {
			// The variable of a package: it exists from its first use on.
			return Expr(kind: .variable(variable), range: variable.range)
		}
		if hiddenVariables.contains(variable.text) {
			throw makeError(
				.undeclared(what: "Variable", symbol: variable.text), at: variable.range.lowerBound,
				detectedAt: variable.range.upperBound)
		}
		let isDeclared = environment.isDeclared(variable)
		// A dynamic variable is looked for in the callers when the program
		// runs, and a routine may be declared further down; neither can be
		// refused here.
		let isFoundLater = variable.twigil == .dynamic || variable.sigil == .code
		if !isDeclared, variable.sigil == .code, variable.twigil == nil,
			let regex = regexCallee(named: variable.name, range: variable.range)
		{
			// `&name` of a regex declared under that name with `my`: the
			// regex is the value of a variable of its own.
			return regex
		}
		if !isDeclared && !isFoundLater {
			return try undeclaredVariableReference(variable)
		}
		if variable.text == "$_" {
			scopeFacts[scopeFacts.count - 1].usesTopic = true
		}
		if variable.twigil == nil, !scopeFacts[scopeFacts.count - 1].hasSignature {
			// Remembered for a placeholder parameter of this name that
			// the scope may get further down.
			scopeFacts[scopeFacts.count - 1].usedVariables.insert(variable.text)
		}
		if variable.twigil == .dynamic, !scopeFacts[scopeFacts.count - 1].variables.contains(variable.text) {
			// Remembered for a declaration of this name that the scope
			// may get further down: the use would have meant another
			// variable than every use after it.
			scopeFacts[scopeFacts.count - 1].usedVariables.insert(variable.text)
		}
		return Expr(kind: .variable(variable), range: variable.range)
	}

	/// Refuses a dynamic variable whose name has packages in it, as in
	/// `$*FOO::BAR`: such a variable is found by its name alone, in the
	/// blocks that are running.
	@inline(never)
	func refuseDynamicPackage(_ variable: Variable) throws {
		throw makeError(
			.custom(
				typeName: "X::Dynamic::Package",
				fields: [SyntaxError.Field("symbol", .string(variable.text))],
				message: SyntaxError.Kind.wrapped(
					"Dynamic variables cannot have package-like names (with '::'), so '\(variable.text)' is not allowed.")),
			at: variable.range.upperBound)
	}

	/// Refuses the declaration of a dynamic variable in a scope that has
	/// used the name already: the earlier use found a variable of some
	/// caller, and the same name would mean two variables in one scope.
	@inline(never)
	func refuseDynamicPostdeclaration(_ variable: Variable) throws {
		guard variable.twigil == .dynamic, scopeFacts[scopeFacts.count - 1].usedVariables.contains(variable.text) else {
			return
		}
		throw makeError(
			.custom(
				typeName: "X::Dynamic::Postdeclaration",
				fields: [SyntaxError.Field("symbol", .string(variable.text))],
				message: SyntaxError.Kind.wrapped(
					"Illegal post-declaration of dynamic variable '\(variable.text)'. Earlier access must be written as "
						+ "'CALLERS::<\(variable.text)>' if that's what you meant.")),
			at: variable.range.upperBound)
	}

	/// Handles a use of a variable that nothing declares.
	///
	/// Where `no strict` is in effect, the first use of a variable with
	/// the sigil `$`, `@` or `%` declares it as a variable of the package
	/// around it: the term is that declaration, the same one `our` and
	/// the variable would give, so the uses after it find the name
	/// declared. Anywhere else the use is an error, which names what the
	/// program may have meant when something of nearly that name is in
	/// sight.
	@inline(never)
	mutating func undeclaredVariableReference(_ variable: Variable) throws -> Expr {
		if allowsUndeclaredVariables, variable.twigil == nil, variable.sigil != .code,
			CharacterClass.isIdentifierStart(variable.name.unicodeScalars.first ?? " "),
			classContexts.last?.kind != .role
		{
			try declare(.variable(scope: .our, variable: variable))
			let declaration = VariableDeclaration(scope: .our, variable: variable, initializer: nil)
			return Expr(kind: .declaration(declaration), range: variable.range)
		}
		// The error points at the start of the name, although the whole
		// name had to be read to know that nothing declares it.
		let suggestions = nameSuggestions(for: variable)
		guard let suggestion = suggestions.first else {
			throw makeError(
				.undeclared(what: "Variable", symbol: variable.text), at: variable.range.lowerBound,
				detectedAt: variable.range.upperBound)
		}
		var fields = [
			SyntaxError.Field("what", .string("Variable")), SyntaxError.Field("symbol", .string(variable.text)),
		]
		var hint = "Did you mean '\(suggestion)'?"
		if suggestions.count == 1 {
			// A field holds one text: several names are in the message only.
			fields.append(SyntaxError.Field("suggestions", .string(suggestion)))
		} else {
			hint = "Did you mean any of these: " + suggestions.map { "'\($0)'" }.joined(separator: ", ") + "?"
		}
		throw makeError(
			.custom(
				typeName: "X::Undeclared", fields: fields,
				message: SyntaxError.Kind.wrapped("Variable '\(variable.text)' is not declared. \(hint)")),
			at: variable.range.lowerBound, detectedAt: variable.range.upperBound)
	}

	/// What a variable that nothing declares may have been meant to be:
	/// a variable of the same name with another sigil, or a type whose
	/// name differs from it by letter case alone.
	@inline(never)
	func nameSuggestions(for variable: Variable) -> [String] {
		guard variable.twigil == nil, !variable.isQualified else {
			return []
		}
		var found: [String] = []
		for sigil in [Sigil.scalar, .array, .hash] where sigil != variable.sigil {
			let other = Variable(sigil: sigil, name: variable.name, range: variable.range)
			if environment.isDeclared(other) {
				found.append(other.text)
			}
		}
		let name = variable.name
		let capitalized = name.prefix(1).uppercased() + String(name.dropFirst())
		for candidate in [capitalized, name.uppercased(), name.lowercased()]
		where candidate != name && !found.contains(candidate) && environment.classify(Name(candidate)) == .type {
			found.append(candidate)
		}
		return found
	}

	/// The sublanguages a program is written in, by the names `$~…` knows.
	static let sublanguageNames: Set<String> = ["MAIN", "Quote", "Regex"]

	/// The name of the class whose objects stand for a sublanguage.
	static let sublanguageClassName = "Slang"

	/// Builds the node for `$~MAIN` and the like: an object that stands
	/// for one of the sublanguages the program is written in.
	///
	/// The value is a fresh object of the class the library has for it,
	/// so the term is a call of its constructor and needs no node of its
	/// own; no container is behind it, which makes an assignment fail the
	/// way it does for any other value.
	/// - Throws: An error for a name that is no sublanguage.
	@inline(never)
	func sublanguageReference(_ variable: Variable) throws -> Expr {
		guard Parser.sublanguageNames.contains(variable.name) else {
			throw makeError(
				.adHoc(payload: "No grammar is known for slang '\(variable.name)'"), at: variable.range.lowerBound)
		}
		let empty = SourceRange(variable.range.upperBound, variable.range.upperBound)
		let type = Expr(kind: .typeName(Name(Parser.sublanguageClassName)), range: variable.range)
		let call = MethodCall(
			invocant: type, name: "new", nameRange: empty, arguments: ArgumentList(arguments: [], range: empty))
		return Expr(kind: .methodCall(call), range: variable.range)
	}

	/// True for `@_` and `%_`, written without a twigil and without a package.
	static func collectsArguments(_ variable: Variable) -> Bool {
		return variable.twigil == nil && variable.name == "_" && (variable.sigil == .array || variable.sigil == .hash)
	}

	/// Builds the node for a variable that makes the scope around it take
	/// an argument: `$^a`, `$:a`, and `@_` or `%_` that nothing declares.
	///
	/// The first use in a block, a routine or a method declares the
	/// variable as a parameter of that scope, which must not have a
	/// signature of its own. Any other scope takes no parameters.
	mutating func placeholderReference(_ variable: Variable) throws -> Expr {
		if variable.sigil == .hash, variable.twigil == nil, let method = methodAroundBlocks() {
			return try methodHashReference(variable, ofScopeAt: method)
		}
		let start = variable.range.lowerBound
		let facts = scopeFacts[scopeFacts.count - 1]
		let fields = [SyntaxError.Field("placeholder", .string(variable.text))]
		guard scopeFacts.count > 1, let kind = facts.kind else {
			throw makeError(
				.custom(
					typeName: "X::Placeholder::Mainline", fields: fields,
					message: "Cannot use placeholder parameter \(variable.text) outside of a sub or block"),
				at: start)
		}
		if variable.twigil == .positionalPlaceholder, let error = obsoleteCaretVariable(variable) {
			throw error
		}
		switch kind {
		case .block where facts.refusesPlaceholders:
			throw makeError(
				.custom(
					typeName: "X::Placeholder::Block", fields: fields,
					message: SyntaxError.Kind.wrapped(
						"Placeholder variable '\(variable.text)' may not be used here because the surrounding "
							+ "block does not take a signature.")),
				at: start)
		case .block, .routine, .method:
			break
		case .attributeDefault:
			throw makeError(
				.custom(
					typeName: "X::Placeholder::Attribute", fields: fields,
					message: "Cannot use placeholder parameter \(variable.text) in an attribute initializer"),
				at: start)
		case .regex, .package, .handler, .classBody, .roleBody, .constraint:
			throw makeError(
				.custom(
					typeName: "X::Placeholder::Block", fields: fields,
					message: SyntaxError.Kind.wrapped(
						"Placeholder variable '\(variable.text)' may not be used here because the surrounding "
							+ "block does not take a signature.")),
				at: start)
		}
		// A method takes the named arguments nobody asked for whatever its
		// signature says, so `%_` stands for them there.
		// Where the method refuses them, there is no `%_`, with or without
		// a signature.
		let isMethodHash = kind == .method && variable.sigil == .hash && variable.twigil == nil
		let isTaken = isMethodHash ? facts.takesNamedRest : facts.hasSignature
		if isTaken {
			throw makeError(
				.custom(
					typeName: "X::Signature::Placeholder", fields: fields,
					message: "Placeholder variable '\(variable.text)' cannot override existing signature"),
				at: start)
		}
		if !facts.placeholders.contains(where: { $0.text == variable.text }) {
			let plain = variable.sigil.rawValue + variable.name
			if facts.variables.contains(plain) {
				// The scope has a variable of the name the parameter would get.
				throw makeError(
					.custom(
						typeName: "X::Redeclaration",
						fields: [
							SyntaxError.Field("symbol", .string(variable.text)),
							SyntaxError.Field("postfix", .string("as a placeholder parameter")),
							SyntaxError.Field("what", .string("symbol")),
						],
						message: "Redeclaration of symbol '\(variable.text)' as a placeholder parameter."),
					at: start)
			}
			if variable.twigil != nil, facts.usedVariables.contains(plain) {
				throw usedAsNonPlaceholder(variable, plain: plain, scope: kind)
			}
			try declare(.placeholder(variable))
			scopeFacts[scopeFacts.count - 1].placeholders.append(variable)
		}
		return Expr(kind: .variable(variable), range: variable.range)
	}

	/// The method around the current scope with nothing but blocks between
	/// them, as an index into ``scopeFacts``; nil when the current scope is
	/// the method itself, or when a routine or a package stands between.
	@inline(never)
	mutating func methodAroundBlocks() -> Int? {
		var index = scopeFacts.count - 1
		while index > 0 {
			switch scopeFacts[index].kind {
			case .method?:
				return index == scopeFacts.count - 1 ? nil : index
			case .block?, .handler?, .constraint?:
				index -= 1
			default:
				return nil
			}
		}
		return nil
	}

	/// Builds the node for `%_` in a block of a method: the named arguments
	/// of the method nobody asked for, not those of the block. The first
	/// use makes it a parameter of the method, like a use outside of the
	/// blocks.
	/// - Parameter index: The method, as an index into ``scopeFacts``.
	@inline(never)
	mutating func methodHashReference(_ variable: Variable, ofScopeAt index: Int) throws -> Expr {
		if scopeFacts[index].takesNamedRest {
			throw makeError(
				.custom(
					typeName: "X::Signature::Placeholder",
					fields: [SyntaxError.Field("placeholder", .string(variable.text))],
					message: "Placeholder variable '\(variable.text)' cannot override existing signature"),
				at: variable.range.lowerBound)
		}
		if !scopeFacts[index].placeholders.contains(where: { $0.text == variable.text }) {
			environment.methodPlaceholderUsed(variable)
			scopeFacts[index].declares = true
			scopeFacts[index].placeholders.append(variable)
			// The use that gives the method its parameter counts as a
			// declaration where it stands as well, so the braces around
			// it are a block and compose no hash, as they are around the
			// first `%_` of any other scope. A later use finds the
			// variable declared and leaves the braces a hash.
			scopeFacts[scopeFacts.count - 1].declares = true
		}
		return Expr(kind: .variable(variable), range: variable.range)
	}

	/// The error for a caret and one capital letter after a sigil, as in
	/// `$^A`: a special variable of another language, not a placeholder.
	/// - Returns: Nil for any other name.
	@inline(never)
	func obsoleteCaretVariable(_ variable: Variable) -> SyntaxError? {
		let scalars = variable.name.unicodeScalars
		guard scalars.count == 1, let letter = scalars.first, letter.value >= 0x41, letter.value <= 0x5A else {
			return nil
		}
		return makeError(
			.custom(
				typeName: "X::Syntax::Perl5Var",
				fields: [SyntaxError.Field("name", .string(variable.text))],
				message: "Unsupported use of \(variable.text) variable"),
			at: variable.range.upperBound)
	}

	/// The error for a placeholder parameter whose name without the twigil
	/// the scope has used already for a variable around it.
	/// - Parameters:
	///   - plain: The placeholder written without its twigil.
	///   - scope: What the scope of the placeholder is.
	@inline(never)
	func usedAsNonPlaceholder(_ variable: Variable, plain: String, scope: ScopeKind) -> SyntaxError {
		var declarator = ""
		if case .routine = scope {
			declarator = "sub"
		} else if case .method = scope {
			declarator = "method"
		}
		let surrounding = declarator.isEmpty ? "block" : declarator
		return makeError(
			.custom(
				typeName: "X::Placeholder::NonPlaceholder",
				fields: [
					SyntaxError.Field("variable_name", .string(plain)),
					SyntaxError.Field("placeholder", .string(variable.text)),
					SyntaxError.Field("decl", .string(declarator)),
				],
				message: SyntaxError.Kind.wrapped(
					"'\(plain)' has already been used as a non-placeholder in the surrounding \(surrounding), "
						+ "so you will confuse the reader if you suddenly declare \(variable.text) here.")),
			at: variable.range.lowerBound)
	}

	/// Where a variable stands.
	enum VariableUse {
		/// The variable is used.
		case reference
		/// The variable is declared with a declarator.
		case declaration
		/// The variable is a parameter.
		case parameter
	}

	/// Rejects the kinds of variables that are not handled yet.
	func requireSupported(_ variable: Variable, as use: VariableUse) throws {
		let start = variable.range.lowerBound
		if let twigil = variable.twigil, twigil != .dynamic {
			throw notYetImplemented("Variables with the twigil \(twigil.rawValue)", at: start)
		}
		if variable.sigil == .code && lexer.scalar(at: variable.range.upperBound) == ":"
			&& CharacterClass.isOne(lexer.scalar(at: variable.range.upperBound + 1), of: "<«[")
		{
			// `&infix:<+>` names an operator; the forms that are read as
			// one never get here.
			throw notYetImplemented("Operators named as routines in this form", at: start)
		}
		if variable.isQualified && use == .parameter {
			throw notYetImplemented("Package-qualified variable names in parameters", at: start)
		}
	}

	/// Parses parentheses and what they hold; the cursor is on the opening
	/// parenthesis.
	/// - Parameter runsStatements: The parentheses belong to a form that
	///   runs the statements one after the other for the value of the last
	///   one: a sigil in front of them, also in a string, and the code
	///   after `.&`. Everywhere else statements cut by semicolons are the
	///   elements of a list (``semicolonList(_:)``).
	mutating func parseParenthesizedTerm(runsStatements: Bool = false) throws -> TermResult {
		let start = lexer.position
		let line = lexer.source.line(at: start)
		lexer.advance()
		let outerStopper = expressionStopper
		expressionStopper = nil
		let outerBraces = bracesAreValues
		bracesAreValues = true
		var statements = try parseStatementList()
		if !runsStatements {
			statements = semicolonList(statements)
		}
		bracesAreValues = outerBraces
		expressionStopper = outerStopper
		guard lexer.peek() == ")" else {
			throw makeError(
				.failGoal(dba: "parenthesized expression", goal: "')'", lineReal: line), at: lexer.position)
		}
		lexer.advance()
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .parentheses(statements), range: range))
	}

	/// Parses an operator called by the name of the routine behind it,
	/// like any other routine, as in `infix:<+>(1, 2)`.
	///
	/// A function of its own: `parseIdentifierTerm` stays on the stack
	/// through every nested block and argument list, and the locals of
	/// a form this rare would be part of its frame.
	/// - Parameters:
	///   - category: The word at the cursor.
	///   - start: Where the word starts.
	///   - colonAt: The offset just past the word, where a colon stands.
	/// - Returns: The call, or nil (with the cursor unmoved) when the word
	///   is no category of operators or no symbol in brackets follows it.
	@inline(never)
	mutating func parseOperatorCallByName(category word: String, start: Int, colonAt end: Int) throws -> TermResult? {
		guard let category = OperatorCategory(rawValue: word) else {
			return nil
		}
		var written = operatorRoutineName(category: category, colonAt: end)
		if written == nil, let words = try computedOperatorWords(colonAt: end),
			let symbol = operatorSymbol(category: category, from: words)
		{
			// `infix:[$sym](…)`: the symbol is known by the time the text is read.
			written = (OperatorEntry.routineName(category: category, symbol: symbol.symbol, closing: symbol.closing), symbol.end)
		}
		guard let named = written else {
			return nil
		}
		let name = Name(named.name)
		let nameRange = SourceRange(start, named.end)
		if let routine = try metaoperatorValue(category: word, colonAt: end, range: nameRange) {
			// A metaoperator has no routine of that name: what the library
			// makes for it is called, or stands as a value.
			lexer.position = named.end
			guard let open = try argumentListStart(after: named.end) else {
				return TermResult(expression: routine)
			}
			lexer.position = open
			let arguments = try parseParenthesizedArguments()
			let node = Invocation(callee: routine, arguments: arguments)
			return TermResult(expression: Expr(kind: .invocation(node), range: SourceRange(start, lexer.position)))
		}
		if let open = try argumentListStart(after: named.end) {
			lexer.position = open
			let arguments = try parseParenthesizedArguments()
			let call = Call(name: name, nameRange: nameRange, arguments: arguments)
			return TermResult(expression: Expr(kind: .call(call), range: SourceRange(start, lexer.position)))
		}
		lexer.position = named.end
		return try parseListOperatorCall(name: name, nameRange: nameRange)
	}

	/// Parses a term that starts with a word: a declaration, a call, a type or a named value.
	///
	/// The function is on the stack once for every level of nested terms,
	/// and all the locals of all its branches would share its one frame.
	/// So it only hands the word on: each group of forms is read by a
	/// function of its own that is never inlined and gives nil when the
	/// word is none of its forms. The order of the groups is the order in
	/// which the forms are tried. The helpers are `mutating` also where
	/// they change nothing, so that no copy of the parser is made for them.
	mutating func parseIdentifierTerm() throws -> TermResult? {
		let start = lexer.position
		guard let word = lexer.peekIdentifier() else {
			return nil
		}
		let next = lexer.scalar(at: word.end)
		if next == ":", let named = try parseColonWordTerm(word, start: start) {
			return named
		}
		if let value = try parseValueWordTerm(word, start: start) {
			return value
		}
		if let declared = try parseDeclaratorWordTerm(word, start: start) {
			return declared
		}
		if let called = try parseParenthesizedWordCall(word, start: start, next: next) {
			return called
		}
		if let keyword = try parseKeywordTerm(word, start: start, next: next) {
			return keyword
		}
		return try parseNameTerm(word, start: start, next: next)
	}

	/// Parses a word with a colon directly after it where that makes a
	/// term of its own: a name with packages in front of it, an operator
	/// called by the name of its routine, a routine with a long name
	/// called by all of it. The cursor is on the word.
	/// - Returns: The term, or nil (with the cursor unmoved) for any other word.
	@inline(never)
	mutating func parseColonWordTerm(_ word: IdentifierToken, start: Int) throws -> TermResult? {
		let end = word.end
		if lexer.scalar(at: end + 1) == ":" {
			return try parseQualifiedNameTerm(word, start: start)
		}
		if let called = try parseOperatorCallByName(category: word.text, start: start, colonAt: end) {
			return called
		}
		if let extended = nameExtensionEnd(from: end), lexer.scalar(at: extended) == "(" {
			// A routine with a long name, called by all of it.
			let name = Name(lexer.source.text(in: start..<extended))
			lexer.position = extended
			let arguments = try parseParenthesizedArguments()
			let call = Call(name: name, nameRange: SourceRange(start, extended), arguments: arguments)
			return TermResult(expression: Expr(kind: .call(call), range: SourceRange(start, lexer.position)))
		}
		return nil
	}

	/// Parses a name with packages in front of it: a type, a value, or a
	/// routine of a package. The package may be declared further down, so
	/// a call is not checked here. Variables of a package are not reached
	/// this way. The cursor is on the first word, and two colons follow it.
	@inline(never)
	mutating func parseQualifiedNameTerm(_ word: IdentifierToken, start: Int) throws -> TermResult {
		let end = word.end
		var parts = [word.text]
		var nameEnd = end
		while lexer.scalar(at: nameEnd) == ":" && lexer.scalar(at: nameEnd + 1) == ":",
			let partEnd = lexer.identifierEnd(from: nameEnd + 2)
		{
			parts.append(lexer.source.text(in: (nameEnd + 2)..<partEnd))
			nameEnd = partEnd
		}
		if lexer.scalar(at: nameEnd) == ":", let last = parts.last, let category = OperatorCategory(rawValue: last),
			let named = operatorRoutineName(category: category, colonAt: nameEnd)
		{
			// `Pkg::term:<x>`: what a package holds under the name of
			// the routine of an operator.
			parts[parts.count - 1] = named.name
			nameEnd = named.end
		}
		let qualified = Name(parts: parts)
		let endsName = !(lexer.scalar(at: nameEnd) == ":" && lexer.scalar(at: nameEnd + 1) == ":")
		if try isWalkedWordName(qualified, nameEnd: nameEnd, endsName: endsName) {
			// A name that starts with a package of the language itself,
			// or has a part given by an expression: read again, package
			// by package.
			return try parseWalkedName(sigil: nil, twigil: nil, start: start)
		}
		guard endsName else {
			// Two colons with no name after them stand for the package itself.
			return try parsePackageTerm(qualified, start: start, nameEnd: nameEnd)
		}
		lexer.position = nameEnd
		let qualifiedRange = SourceRange(start, nameEnd)
		switch environment.classify(qualified) {
		case .type:
			return try typeTerm(qualified, start: start)
		case .term:
			return TermResult(expression: Expr(kind: .termName(qualified), range: qualifiedRange))
		case .unknown, .routine, .label:
			if let open = try argumentListStart(after: nameEnd) {
				lexer.position = open
				let arguments = try parseParenthesizedArguments()
				let call = Call(name: qualified, nameRange: qualifiedRange, arguments: arguments)
				return TermResult(expression: Expr(kind: .call(call), range: SourceRange(start, lexer.position)))
			}
			if enumValueNames.contains(qualified.text) {
				// `Day::Mon - 1`: the value of an enumeration stands
				// alone, whatever follows it.
				let arguments = ArgumentList(arguments: [], range: SourceRange(nameEnd, nameEnd))
				let call = Call(name: qualified, nameRange: qualifiedRange, arguments: arguments)
				return TermResult(expression: Expr(kind: .call(call), range: qualifiedRange))
			}
			if try onlyInfixFollows(after: nameEnd) {
				// `P::k == 3`: what follows can only go on with the
				// expression, so the name stands alone. Whether it is
				// a routine or a value of the package shows when the
				// program runs.
				let arguments = ArgumentList(arguments: [], range: SourceRange(nameEnd, nameEnd))
				let call = Call(name: qualified, nameRange: qualifiedRange, arguments: arguments)
				return TermResult(expression: Expr(kind: .call(call), range: qualifiedRange))
			}
			// Anything else with packages in its name is a routine,
			// called like one without: the arguments follow after space.
			return try parseListOperatorCall(name: qualified, nameRange: qualifiedRange)
		}
	}

	/// Parses a word that is a value by itself or by what follows it: the
	/// key of a pair in front of `=>`, a quoting keyword, a version, one
	/// of the words for a number. The cursor is on the word.
	/// - Returns: The term, or nil (with the cursor unmoved) for any other word.
	@inline(never)
	mutating func parseValueWordTerm(_ word: IdentifierToken, start: Int) throws -> TermResult? {
		let end = word.end
		let range = SourceRange(start, end)
		if isFollowedByFatArrow(at: end) {
			// A word in front of `=>` is the key of a pair, whatever the word
			// means elsewhere.
			return try parseFatArrowPair(key: word.text, keyRange: range)
		}
		if let language = Parser.quoteKeywordLanguage(word.text),
			let quote = try parseKeywordQuote(language, keywordEnd: end)
		{
			return quote
		}
		if let version = try parseVersionLiteral(word) {
			return version
		}
		if Parser.constantWords.contains(word.text), let constant = try parseConstantWord(word.text, range: range) {
			return constant
		}
		if word.text == "new" {
			try refuseConstructorSyntax(after: range.upperBound)
		}
		// A backslash after the word hides space in front of what follows
		// the number (`Inf\i`), unless that is a parenthesis.
		if let number = Parser.namedNumbers[word.text], try argumentListStart(after: end) == nil,
			environment.classify(Name(word.text)) == .unknown
		{
			// A number that has a name instead of digits.
			lexer.position = end
			let literal = FloatingLiteral(text: word.text, value: number)
			return TermResult(expression: Expr(kind: .floating(literal), range: range))
		}
		return nil
	}

	/// Parses what the words `my`, `our`, `state` and `self` start; the
	/// cursor is on the word.
	/// - Returns: The term, or nil (with the cursor unmoved) for any other word.
	@inline(never)
	mutating func parseDeclaratorWordTerm(_ word: IdentifierToken, start: Int) throws -> TermResult? {
		let end = word.end
		if word.text == "my" || word.text == "our" {
			if lexer.scalar(at: end) == "(" && environment.classify(Name(word.text)) == .routine {
				// A routine of that name called with parentheses directly
				// after the word: no declarator.
				return nil
			}
			lexer.position = end
			return try parseDeclaration(scope: word.text == "my" ? .my : .our, start: start)
		}
		if word.text == "state" && isKeywordEnd(at: end) && environment.classify(Name(word.text)) == .unknown {
			lexer.position = end
			return try parseDeclaration(scope: .state, start: start)
		}
		if word.text == "self" && (isKeywordEnd(at: end) || lexer.scalar(at: end) == "\\") {
			// A backslash hides the space in front of what is applied, as
			// in `self\ !name`.
			guard selfDepth > 0 else {
				throw selfWithoutObjectError(at: start)
			}
			lexer.position = end
			return TermResult(expression: Expr(kind: .selfReference, range: SourceRange(start, end)))
		}
		return nil
	}

	/// The error for `self` where no object is in sight.
	@inline(never)
	mutating func selfWithoutObjectError(at start: Int) -> SyntaxError {
		return makeError(
			.custom(
				typeName: "X::Syntax::Self::WithoutObject", fields: [],
				message: "'self' used where no object is available"),
			at: start)
	}

	/// Parses a call written as a word and parentheses directly after it,
	/// or after hidden space; the cursor is on the word.
	///
	/// A word that names a type or a value is that, whatever follows it;
	/// only a parenthesis directly after it still makes a call.
	/// - Returns: The call, or nil (with the cursor unmoved) when no
	///   argument list opens there.
	@inline(never)
	mutating func parseParenthesizedWordCall(
		_ word: IdentifierToken,
		start: Int,
		next: Unicode.Scalar
	) throws -> TermResult? {
		if word.text == "make" {
			// The built-in routine stores its argument in the match that
			// `$/` holds, so the code around the call has to have that
			// variable even when the program never writes it.
			noteRegexCode()
		}
		let callName = Name(word.text)
		if next == "(", environment.classify(callName) == .type {
			// Parentheses that hold a type or nothing make the name a
			// coercion type; with anything else in them they call it.
			lexer.position = word.end
			if let coercion = coercionTypeTerm(callName, arguments: nil, definedness: nil, start: start) {
				return coercion
			}
			lexer.position = start
		}
		var isCallable = next == "("
		if next == "\\" {
			let kind = environment.classify(callName)
			isCallable = kind == .unknown || kind == .routine
		}
		if isCallable, let open = try argumentListStart(after: word.end) {
			lexer.position = open
			var called = try parseNamedCall(callName, nameRange: SourceRange(start, word.end))
			if word.text == "so" || word.text == "not", case .call(var call) = called.expression.kind, call.arguments.arguments.count == 1,
				case .positional(let operand) = call.arguments.arguments[0], case .regex = operand.kind
			{
				// `so(/a/)` asks the regex for its truth like `so /a/`
				// does: it is matched against the topic where it stands.
				call.arguments.arguments[0] = .positional(Parser.matchedForTruth(operand))
				called.expression.kind = .call(call)
			}
			return called
		}
		return nil
	}

	/// Parses what a keyword starts where a term is expected; the cursor
	/// is on the word. The groups of keywords are tried in the order they
	/// are called here, each by a function of its own.
	/// - Returns: The term, or nil (with the cursor unmoved) when the word
	///   is no keyword here.
	@inline(never)
	mutating func parseKeywordTerm(_ word: IdentifierToken, start: Int, next: Unicode.Scalar) throws -> TermResult? {
		guard isKeywordEnd(at: word.end) else {
			return nil
		}
		if let phaser = try parsePhaserWord(word, start: start) {
			return phaser
		}
		if let prefixed = try parsePrefixKeywordTerm(word, start: start) {
			return prefixed
		}
		if let declared = try parseDeclarationKeywordTerm(word, start: start, next: next) {
			return declared
		}
		return try parseQuotingKeywordTerm(word, start: start, next: next)
	}

	/// Parses a statement prefix that stands where a term is expected:
	/// `try`, `gather`, `do`, `once`, `quietly`, `lazy`, `eager`, `sink`.
	/// The cursor is on the word.
	/// - Returns: The term, or nil (with the cursor unmoved) for any other
	///   word and for one of the last five that the program has declared.
	@inline(never)
	mutating func parsePrefixKeywordTerm(_ word: IdentifierToken, start: Int) throws -> TermResult? {
		let end = word.end
		switch word.text {
		case "try":
			lexer.position = end
			return try parseStatementPrefix(.`try`, start: start)
		case "gather":
			lexer.position = end
			return try parseStatementPrefix(.gather, start: start)
		case "do":
			lexer.position = end
			return try parseStatementPrefix(.do, start: start)
		case "once", "quietly", "lazy", "eager", "sink":
			// A program that declares the word means its own symbol by it.
			if environment.classify(Name(word.text)) == .unknown {
				lexer.position = end
				if word.text == "once" || word.text == "quietly" {
					return try parseStatementPrefix(word.text == "once" ? .once : .quietly, start: start)
				}
				return try parseContextPrefix(word.text, start: start)
			}
		default:
			break
		}
		return nil
	}

	/// Parses a declaration that starts with its keyword and no
	/// declarator: a routine, a package, a class, a role, a method and
	/// the like. The cursor is on the word.
	/// - Returns: The term, or nil (with the cursor unmoved) for any other
	///   word and for a word that is not the keyword here.
	@inline(never)
	mutating func parseDeclarationKeywordTerm(
		_ word: IdentifierToken,
		start: Int,
		next: Unicode.Scalar
	) throws -> TermResult? {
		let end = word.end
		switch word.text {
		case "sub":
			lexer.position = end
			return try parseRoutineDeclaration(start: start, scope: nil, multiplicity: .single)
		case "anon":
			if let detached = try parseDetachedDeclaration(start: start, keywordEnd: end) {
				return detached
			}
		// Only with space after them are these two the keywords.
		case "also" where CharacterClass.isWhitespace(next):
			lexer.position = end
			return try parseAlsoTrait(start: start)
		case "augment" where CharacterClass.isWhitespace(next):
			lexer.position = end
			return try parseAugmentation(start: start)
		// Without space after it this one is an error, unless the program
		// has declared the word; `trusts(…)` never gets here.
		case "trusts":
			if let trust = try parseTrustDeclaration(start: start, keywordEnd: end) {
				return trust
			}
		// Space has to follow these two for them to be the keywords: a
		// method call on a name the program declared, as in
		// `proto.candidates`, is no declaration.
		case "multi" where CharacterClass.isWhitespace(next) || environment.classify(Name(word.text)) == .unknown:
			lexer.position = end
			return try parseMultiDeclaration(start: start, scope: nil)
		case "proto" where CharacterClass.isWhitespace(next) || environment.classify(Name(word.text)) == .unknown:
			lexer.position = end
			return try parseMultiDeclaration(start: start, scope: nil, multiplicity: .proto)
		case "only":
			// The word says what a routine without `multi` is anyway:
			// the one routine of its name. A program that declares the
			// word means its own symbol by it.
			if environment.classify(Name(word.text)) == .unknown {
				lexer.position = end
				return try parseMultiDeclaration(start: start, scope: nil, multiplicity: .single)
			}
		case "module", "package":
			lexer.position = end
			return try parsePackageDeclaration(
				keyword: word.text == "module" ? .module : .package, start: start, scope: nil)
		// A program may give a class the name of the keyword; the word is
		// then the keyword only where a declaration can follow it.
		case "class"
		where CharacterClass.isWhitespace(next) || next == "{" || environment.classify(Name(word.text)) != .type:
			lexer.position = end
			return try parseClassDeclaration(start: start, scope: nil)
		case "class":
			break
		case "grammar":
			lexer.position = end
			return try parseClassDeclaration(start: start, scope: nil, isGrammar: true)
		case "role":
			lexer.position = end
			return try parseRoleDeclaration(start: start, scope: nil)
		case "subset":
			lexer.position = end
			return try parseSubsetDeclaration(start: start, scope: nil)
		case "method", "submethod":
			lexer.position = end
			return try parseMethodDeclaration(
				start: start, keyword: word.text == "method" ? .method : .submethod, scope: nil, multiplicity: .single)
		case "has":
			lexer.position = end
			if classContexts.isEmpty, let owner = implicitClassBody {
				return try parseImplicitAttribute(of: owner, start: start)
			}
			return try parseAttributeDeclaration(start: start)
		case "constant":
			lexer.position = end
			return try parseConstantDeclaration(scope: nil, type: nil, start: start)
		case "enum":
			lexer.position = end
			return try parseEnumDeclaration(start: start, scope: nil)
		default:
			// A word a module added declares the way `class` does.
			if let declarator = addedDeclarator(word) {
				lexer.position = end
				return try parseClassDeclaration(start: start, scope: nil, declarator: declarator)
			}
			if next == ";", !packageDeclarators.isEmpty, packageDeclarators[word.text] != nil,
				!PackageDeclarator.languageWords.contains(word.text)
			{
				throw makeError(.adHoc(payload: "Whitespace required after keyword '\(word.text)'"), at: end)
			}
		}
		return nil
	}

	/// Parses what the keywords of regexes and of quoting start where a
	/// term is expected, and refuses the keywords that are not handled.
	/// The cursor is on the word.
	/// - Returns: The term, or nil (with the cursor unmoved) for any other word.
	@inline(never)
	mutating func parseQuotingKeywordTerm(
		_ word: IdentifierToken,
		start: Int,
		next: Unicode.Scalar
	) throws -> TermResult? {
		let end = word.end
		if let declarator = RegexDeclarator(rawValue: word.text), CharacterClass.isWhitespace(next) {
			lexer.position = end
			var probe = lexer
			try probe.skipWhitespace()
			if probe.peek() == "{" {
				// Without a name the regex is a value wherever it stands.
				lexer.position = probe.position
				return try parseAnonymousRegex(keyword: word.text, start: start)
			}
			if isRegexMethodHome {
				// In the body of a class or a role the regex is a method.
				return try parseRegexMethod(declarator, start: start, isProto: false)
			}
			// Without a declarator the regex belongs to the block it stands in.
			return try parseRegexDeclaration(keyword: word.text, start: start, scope: .my)
		}
		// The keyword of a condition or a loop that got here is none:
		// the program has declared something of that name.
		let isDeclaredName = Parser.spacedKeywords.contains(word.text) && !isConditionKeyword(word)
		if word.text == "require", !isDeclaredName, environment.classify(Name(word.text)) == .unknown,
			let required = try parseRequire(start: start, keywordEnd: end)
		{
			// Where a value is expected the statement stands alone in
			// parentheses: its value, the module, is theirs.
			return TermResult(expression: Expr(kind: .parentheses([required]), range: required.range), acceptsPostfix: false)
		}
		// A routine the program named `require` is that routine.
		let isOwnRequire = word.text == "require" && environment.classify(Name(word.text)) != .unknown
		if Parser.unsupportedKeywords.contains(word.text) && !isDeclaredName && !isOwnRequire {
			throw notYetImplemented("The keyword '\(word.text)'", at: start)
		}
		if word.text == "rx" && startsQuoteDelimiter(next) {
			lexer.position = end
			return try parseRegexQuote(start: start)
		}
		// A program that declares the word means its own symbol by it.
		if word.text == "m" && startsQuoteDelimiter(next) && environment.classify(Name(word.text)) == .unknown {
			lexer.position = end
			var term = try parseRegexQuote(start: start, isMatch: true)
			if case .regex(let literal) = term.expression.kind {
				// The match is made where the term stands and leaves its
				// result in the match variable of the code around it.
				noteRegexCode()
				// What it is matched against is the topic.
				scopeFacts[scopeFacts.count - 1].usesTopic = true
				_ = environment.isDeclared(Variable(sigil: .scalar, name: "_", range: SourceRange(start, end)))
				term.expression.kind = .match(literal)
			}
			return term
		}
		// A program that declares the word means its own symbol by it.
		// A comma delimits as well: a word the program has not declared
		// is no member of a list, so `s,a,b,` can only be a substitution.
		if Parser.substitutionKeywords.contains(word.text) && (startsQuoteDelimiter(next) || next == ",")
			&& environment.classify(Name(word.text)) == .unknown
		{
			lexer.position = end
			return try parseSubstitution(start: start, keyword: word.text)
		}
		// A program that declares the word means its own symbol by it.
		if Parser.quoteKeywords.contains(word.text) && startsQuoteDelimiter(next)
			&& environment.classify(Name(word.text)) == .unknown
		{
			throw notYetImplemented("The quoting construct '\(word.text)'", at: start)
		}
		return nil
	}

	/// Parses a word that is none of the forms tried before it: a label,
	/// a type, a name that stands for a value, a term of the table, or a
	/// routine called with what follows after space. The cursor is on the
	/// word.
	@inline(never)
	mutating func parseNameTerm(_ word: IdentifierToken, start: Int, next: Unicode.Scalar) throws -> TermResult {
		let end = word.end
		let range = SourceRange(start, end)
		let name = Name(word.text)
		var kind = environment.classify(name)
		if next == ":" && (kind == .unknown || kind == .routine), let error = undeclaredLongNameError(start: start, end: end) {
			throw error
		}
		if kind == .label || kind == .unknown, Parser.pseudoPackages.contains(word.text) {
			// The package wins over a label of its name, and stands for
			// itself where nothing declares the word.
			kind = .type
		}
		lexer.position = end
		switch kind {
		case .label:
			return TermResult(expression: Expr(kind: .label(name), range: range))
		case .type:
			return try typeTerm(name, start: start)
		case .term:
			return TermResult(expression: Expr(kind: .termName(name), range: range))
		case .unknown, .routine:
			if let term = tableWordTerm(name, isRoutine: kind == .routine, range: range) {
				return term
			}
			if declaredPackageKeywords[word.text] != nil {
				// A module or a package the text declared stands alone:
				// nothing after it is an argument.
				let call = Call(name: name, nameRange: range, arguments: ArgumentList(arguments: [], range: SourceRange(end, end)))
				return TermResult(expression: Expr(kind: .call(call), range: range))
			}
			if kind == .unknown {
				noteUnknownWord(word.text, at: start)
			}
			return try parseListOperatorCall(name: name, nameRange: range)
		}
	}

	/// Remembers a word that nothing declares where it is used: it is
	/// read as a routine declared further down, which a package of that
	/// name declared later is not.
	@inline(never)
	mutating func noteUnknownWord(_ text: String, at start: Int) {
		if unknownWordLines[text] == nil {
			unknownWordLines[text] = lexer.source.line(at: start)
			unknownWordOrder.append(text)
		}
	}

	/// Refuses the declaration of a module or a package whose name the
	/// text has used already as a bare word: the use was read as a call
	/// of a routine, and a type has to be declared in front of its uses.
	@inline(never)
	func refusePostDeclaredPackage(_ name: Name, at position: Int) throws {
		guard let line = unknownWordLines[name.text] else {
			return
		}
		throw makeError(
			.custom(
				typeName: "X::Undeclared::Symbols", fields: [],
				message: "Illegally post-declared type:\n    \(name.text) used at line \(line)"),
			at: position)
	}

	/// The error for a colon and a word directly after the name of a
	/// routine: they belong to the name, and no routine carries such a
	/// name. Nil when no such pair follows the name that ends at `end`, or
	/// when what follows makes one long name.
	@inline(never)
	mutating func undeclaredLongNameError(start: Int, end: Int) -> SyntaxError? {
		guard adverbFollows(at: end), nameExtensionEnd(from: end) == nil else {
			return nil
		}
		var longEnd = end
		while adverbFollows(at: longEnd),
			let partEnd = lexer.identifierEnd(from: longEnd + (lexer.scalar(at: longEnd + 1) == "!" ? 2 : 1))
		{
			longEnd = partEnd
		}
		let longName = lexer.source.text(in: start..<longEnd)
		return makeError(
			.custom(
				typeName: "X::Undeclared::Symbols",
				fields: [SyntaxError.Field("routine", .string(longName))],
				message: "Undeclared routine:\n    \(longName) used at line \(lexer.source.line(at: start))"),
			at: start)
	}

	/// The term a word of the operator table stands for, where the word
	/// is no label, type or declared value; nil for a word the table does
	/// not have. The cursor is just past the word.
	///
	/// A program may name a routine like a term of the table. Without
	/// such a routine the word is the term. With one, as for `time` and
	/// `rand`, the word is still read as a term: what follows it is never
	/// its argument (`rand < 1` is a comparison), and the routine is what
	/// the term calls.
	@inline(never)
	mutating func tableWordTerm(_ name: Name, isRoutine: Bool, range: SourceRange) -> TermResult? {
		guard let entry = operators.entry(.term, name.text) else {
			return nil
		}
		guard isRoutine else {
			return TermResult(expression: termExpression(entry, range: range))
		}
		let arguments = ArgumentList(arguments: [], range: SourceRange(range.upperBound, range.upperBound))
		let call = Call(name: name, nameRange: range, arguments: arguments)
		return TermResult(expression: Expr(kind: .call(call), range: range))
	}

	/// The words that stand for a number wherever a term is expected, and
	/// `rand`, which has a check of its own.
	static let constantWords: Set<String> = ["pi", "π", "tau", "τ", "e", "𝑒", "i", "rand"]

	/// The real numbers among `constantWords`.
	static let namedConstants: [String: Double] = [
		"pi": .pi, "π": .pi, "tau": 2 * .pi, "τ": 2 * .pi,
		"e": 2.718281828459045, "𝑒": 2.718281828459045,
	]

	/// Reads one of the words of `constantWords` as the number it stands
	/// for; the cursor is on the word and `range` covers it.
	///
	/// The word is a value, not a routine: nothing after it is its
	/// argument, so `pi + 3` is a sum and `pi 3` two terms in a row. A
	/// name the program declares without a sigil, a type, a label or a
	/// term of that name takes the word over. A routine of that name does
	/// not: it is reached only by a call with parentheses.
	///
	/// Kept out of `parseIdentifierTerm`, whose stack frame is there once
	/// for every level of nested terms: what is done here would make that
	/// frame larger and the deepest nesting that fits smaller.
	///
	/// - Returns: The number, or nil (with the cursor unmoved) when the
	///   word means something else here.
	/// - Throws: ``SyntaxError`` of class `X::Obsolete` for `rand` written
	///   with arguments, and of class `X::Undeclared` for `pi`, `tau` or
	///   `e` called with parentheses when the program has no such routine.
	@inline(never)
	mutating func parseConstantWord(_ text: String, range: SourceRange) throws -> TermResult? {
		let end = range.upperBound
		if text == "rand" {
			try refuseRandArguments(after: end)
			return nil
		}
		if let entry = operators.entry(.term, text), entry.isDeclaredInProgram {
			// A term of that name the program declares is asked first.
			lexer.position = end
			return TermResult(expression: termExpression(entry, range: range))
		}
		let kind = environment.classify(Name(text))
		guard kind == .unknown || kind == .routine else {
			return nil
		}
		if try argumentListStart(after: end) != nil {
			if kind == .unknown && (text == "pi" || text == "tau" || text == "e") {
				// These three are known words, so the complaint is about
				// the word and not about a routine nobody declared.
				throw makeError(.undeclared(what: "Variable", symbol: text), at: range.lowerBound)
			}
			// A call: of the routine the program declares, or of none.
			return nil
		}
		lexer.position = end
		guard let number = Parser.namedConstants[text] else {
			// `i`: the imaginary unit, the same node as `1i`.
			let unit = NumericLiteral.integer(IntegerLiteral(digits: "1", radix: 10))
			return TermResult(expression: Expr(kind: .imaginary(unit), range: range))
		}
		let literal = FloatingLiteral(text: text, value: number)
		return TermResult(expression: Expr(kind: .floating(literal), range: range))
	}

	/// Refuses `new` in front of the name of a type, the way other
	/// languages make an object; `end` is where the word ends.
	///
	/// With a colon after the type the type is the invocant of a method
	/// call (`new A: x => 3`), which is left alone. Whatever the program
	/// declares under the name `new`, the other forms are refused.
	/// - Throws: ``SyntaxError`` of class `X::Obsolete`.
	@inline(never)
	func refuseConstructorSyntax(after end: Int) throws {
		var index = end
		guard CharacterClass.isHorizontalWhitespace(lexer.scalar(at: index)) else {
			return
		}
		while index < lexer.source.count, CharacterClass.isHorizontalWhitespace(lexer.scalar(at: index)) {
			index += 1
		}
		var probe = lexer
		probe.position = index
		guard let word = probe.peekIdentifier() else {
			return
		}
		var parts = [word.text]
		var nameEnd = word.end
		while lexer.scalar(at: nameEnd) == ":" && lexer.scalar(at: nameEnd + 1) == ":",
			let next = lexer.identifierEnd(from: nameEnd + 2)
		{
			parts.append(lexer.source.text(in: (nameEnd + 2)..<next))
			nameEnd = next
		}
		guard environment.classify(Name(parts: parts)) == .type else {
			return
		}
		index = nameEnd
		while index < lexer.source.count, CharacterClass.isHorizontalWhitespace(lexer.scalar(at: index)) {
			index += 1
		}
		if index < lexer.source.count, lexer.scalar(at: index) == ":" {
			let following = lexer.scalar(at: index + 1)
			if !CharacterClass.isIdentifierStart(following) && !CharacterClass.isOne(following, of: "!(:$@%&") {
				return
			}
		}
		throw makeError(
			.obsolete(old: "C++ constructor syntax", replacement: "method call syntax", when: "in Raku"), at: end)
	}

	/// Refuses `rand` written the way other languages call it; `end` is
	/// where the word ends.
	///
	/// A digit or a `$` after the word, in parentheses or not, is the
	/// upper bound other languages pass; empty parentheses are a call
	/// without one. Whatever the program declares under the name, these
	/// forms are refused. Anything else leaves the word a term.
	/// - Throws: ``SyntaxError`` of class `X::Obsolete`.
	func refuseRandArguments(after end: Int) throws {
		var index = end
		if lexer.scalar(at: index) == "(" {
			index += 1
		}
		while index < lexer.source.count, CharacterClass.isHorizontalWhitespace(lexer.scalar(at: index)) {
			index += 1
		}
		if index < lexer.source.count {
			let next = lexer.scalar(at: index)
			if next == "$" || CharacterClass.isDigit(next) {
				throw makeError(
					.obsolete(
						old: "rand(N)", replacement: "N.rand for Num or (^N).pick for Int result", when: "in Raku"),
					at: end)
			}
		}
		if lexer.scalar(at: end) == "(" && lexer.scalar(at: end + 1) == ")" {
			throw makeError(.obsolete(old: "rand()", replacement: "rand", when: "in Raku"), at: end)
		}
	}

	/// Parses a pair written as a word and `=>`, as in `a => 1`; the cursor
	/// is on the word, and only space on the same line separates the word
	/// from the arrow.
	///
	/// The pair is a term: the word, the arrow and one value, which reaches
	/// as far as the right side of an item assignment does. Operators
	/// around it apply to the pair, so `%h ~~ a => 1` matches against the
	/// pair and `a => 1, 2` is a list of two.
	@inline(never)
	mutating func parseFatArrowPair(key: String, keyRange: SourceRange) throws -> TermResult {
		var arrow = keyRange.upperBound
		while CharacterClass.isHorizontalWhitespace(lexer.scalar(at: arrow)) {
			arrow += 1
		}
		lexer.position = arrow + 2
		let value = try parseExpression(tighterThan: Precedence.itemAssignment.looser, afterInfix: true)
		let pair = PairLiteral(key: key, keyRange: keyRange, value: value)
		let range = SourceRange(keyRange.lowerBound, lexer.position)
		return TermResult(expression: Expr(kind: .pair(pair), range: range), acceptsPostfix: false)
	}

	/// Where the parenthesis stands that opens the arguments of a call
	/// whose name ends at `end`: directly after the name, or after a
	/// backslash, alone or with whitespace it hides. Nil when the name is
	/// not followed by arguments in parentheses.
	func argumentListStart(after end: Int) throws -> Int? {
		let next = lexer.scalar(at: end)
		if next == "(" {
			return end
		}
		guard next == "\\" else {
			return nil
		}
		var probe = lexer
		probe.position = end
		if try !probe.skipHiddenWhitespace() {
			probe.advance()
		}
		return probe.peek() == "(" ? probe.position : nil
	}

	/// Parses the name of a package written with two colons and nothing
	/// after them, as in `Foo::`: the table of what the package holds.
	/// The cursor is on the name, and `nameEnd` is where the colons start.
	///
	/// The table is what the package answers when asked who it is, so
	/// the term is that question put to the type: no node of its own is
	/// needed, and a subscript after the colons (`Foo::<&bar>`) is an
	/// ordinary subscript of the table.
	mutating func parsePackageTerm(_ name: Name, start: Int, nameEnd: Int) throws -> TermResult {
		// A package or a module the text declared is asked the same
		// question; it is named the way it is where it stands alone, as
		// a call without arguments.
		let isType = environment.classify(name) == .type
		guard isType || declaredPackageKeywords[name.text] != nil else {
			if let variable = try parseUndeclaredPackageVariable(of: name, start: start, nameEnd: nameEnd) {
				return variable
			}
			// A package nothing declares may still exist, made by a
			// variable written with its name: its table, and whatever is
			// asked of it by a key, is looked up when the program runs.
			return try parseWalkedName(sigil: nil, twigil: nil, start: start)
		}
		let end = nameEnd + 2
		let after = lexer.scalar(at: end)
		if Sigil(scalar: after) != nil {
			throw notYetImplemented("Lookups in a package by a computed name", at: start)
		}
		lexer.position = end
		let nameRange = SourceRange(start, nameEnd)
		let package: Expr
		if isType {
			package = Expr(kind: .typeName(name), range: nameRange)
		} else {
			let named = Call(
				name: name, nameRange: nameRange, arguments: ArgumentList(arguments: [], range: SourceRange(nameEnd, nameEnd)))
			package = Expr(kind: .call(named), range: nameRange)
		}
		let call = MethodCall(
			invocant: package, name: "WHO", nameRange: SourceRange(nameEnd, end),
			arguments: ArgumentList(arguments: [], range: SourceRange(end, end)))
		return TermResult(expression: Expr(kind: .methodCall(call), range: SourceRange(start, end)))
	}

	/// Parses one name with a sigil in angle brackets after the two
	/// colons of a package nothing declares, as in `Terrain::<$mountain>`:
	/// the variable of that package, which exists from its first use on
	/// like one written `$Terrain::mountain`. The cursor is on the name,
	/// and `nameEnd` is where the colons start.
	/// - Returns: The variable, or nil (with the cursor unmoved) for any
	///   other form.
	@inline(never)
	mutating func parseUndeclaredPackageVariable(of name: Name, start: Int, nameEnd: Int) throws -> TermResult? {
		let open = nameEnd + 2
		guard lexer.scalar(at: open) == "<", let sigil = Sigil(scalar: lexer.scalar(at: open + 1)),
			let wordEnd = lexer.identifierEnd(from: open + 2), lexer.scalar(at: wordEnd) == ">"
		else {
			return nil
		}
		lexer.position = wordEnd + 1
		let written = lexer.source.text(in: (open + 2)..<wordEnd)
		let variable = Variable(sigil: sigil, name: name.text + "::" + written, range: SourceRange(start, lexer.position))
		return TermResult(expression: try variableReference(variable))
	}

	/// Builds the term for the name of a type; the cursor is just past the name.
	///
	/// Square brackets directly after the name are no subscript: they hold
	/// the arguments that select one type among those the name stands for.
	/// A colon and `D`, `U` or `_` directly after the name or the brackets
	/// narrow the type to its instances or its type objects.
	mutating func typeTerm(_ name: Name, start: Int) throws -> TermResult {
		var arguments: TypeArguments? = nil
		if lexer.peek() == "[" {
			arguments = try parseTypeArguments()
		}
		if lexer.peek() == ":", let definedness = TypeDefinedness(rawValue: String(lexer.peek(1))),
			!CharacterClass.isWord(lexer.peek(2)), !CharacterClass.isOne(lexer.peek(2), of: "<([{")
		{
			lexer.advance(2)
			let range = SourceRange(start, lexer.position)
			let type = TypeConstraint(name: name, arguments: arguments, definedness: definedness, range: range)
			return TermResult(expression: Expr(kind: .definiteType(type), range: range))
		}
		if lexer.peek() == ":", let definedness = TypeDefinedness(rawValue: String(lexer.peek(1))), lexer.peek(2) == "(" {
			// `Int:D(Str)`: the letter narrows what the coercion gives.
			// Parentheses that hold no type leave the colon to be read
			// as it was before.
			let colon = lexer.position
			lexer.advance(2)
			if let coercion = coercionTypeTerm(name, arguments: arguments, definedness: definedness, start: start) {
				return coercion
			}
			if arguments == nil, definedness != .undefined {
				// `Int:D("8")`: a value in the parentheses is coerced the
				// way `Int("8")` coerces it. What a coercion gives is an
				// instance, so the letter asks for nothing more.
				let call = Call(
					name: name, nameRange: SourceRange(start, colon), arguments: try parseParenthesizedArguments())
				return TermResult(expression: Expr(kind: .call(call), range: SourceRange(start, lexer.position)))
			}
			lexer.position = colon
		}
		if let coercion = coercionTypeTerm(name, arguments: arguments, definedness: nil, start: start) {
			return coercion
		}
		if lexer.peek() == ":", CharacterClass.isIdentifierStart(lexer.peek(1)),
			let wordEnd = lexer.identifierEnd(from: lexer.position + 1), wordEnd - lexer.position > 2,
			CharacterClass.isOne(lexer.scalar(at: wordEnd), of: "<(")
		{
			// A word with a value after the colon is no way to narrow a
			// type: where a type is used, only where it is declared, may
			// the name carry `:ver<…>` and its like.
			let word = lexer.source.text(in: (lexer.position + 1)..<wordEnd)
			throw makeError(
				.custom(
					typeName: "X::InvalidTypeSmiley",
					fields: [SyntaxError.Field("name", .string(word))],
					message: "Invalid type smiley ':\(word)' used, only ':D', ':U' and ':_' are allowed"),
				at: wordEnd)
		}
		let range = SourceRange(start, lexer.position)
		guard let arguments else {
			return TermResult(expression: Expr(kind: .typeName(name), range: range))
		}
		let type = TypeConstraint(name: name, arguments: arguments, range: range)
		return TermResult(expression: Expr(kind: .parameterizedType(type), range: range))
	}

	/// Builds the term for a type with parentheses directly after it that
	/// make it a coercion type, as in `Int(Str)` and `Int()`; the cursor
	/// is where the parenthesis would stand, past the name and what
	/// belongs to it.
	/// - Returns: The term, with the cursor past the closing parenthesis;
	///   nil (with the cursor unmoved) when no parenthesis stands there
	///   or it holds something other than a type, which makes a call.
	@inline(never)
	mutating func coercionTypeTerm(
		_ name: Name,
		arguments: TypeArguments?,
		definedness: TypeDefinedness?,
		start: Int
	) -> TermResult? {
		guard let source = parseCoercionSuffix() else {
			return nil
		}
		let range = SourceRange(start, lexer.position)
		let type = TypeConstraint(
			name: name, arguments: arguments, definedness: definedness, coercionSource: source, range: range)
		return TermResult(expression: Expr(kind: .coercionType(type), range: range))
	}

	/// Reads the parentheses of a coercion type where a term is read;
	/// the cursor is where the opening parenthesis would stand.
	///
	/// Whether parentheses after the name of a type hold the type that is
	/// coerced from or the arguments of a call shows in the text: nothing
	/// or one type, with space around it at most, is the former. A name
	/// that stands for a value, such as that of an enumeration, is no
	/// type, so `Day(Mon)` stays a call.
	/// - Returns: The type in the parentheses, `Any` for empty ones, with
	///   the cursor past the closing parenthesis; nil with the cursor
	///   unmoved otherwise.
	@inline(never)
	mutating func parseCoercionSuffix() -> TypeConstraint? {
		guard lexer.peek() == "(" else {
			return nil
		}
		let open = lexer.position
		var probe = lexer
		probe.advance()
		guard (try? probe.skipWhitespace()) != nil else {
			return nil
		}
		if probe.peek() != ")" {
			lexer.position = probe.position
			let named = peekQualifiedName()
			lexer.position = open
			guard let (sourceName, _) = named, isTypeName(sourceName) else {
				return nil
			}
		}
		// A type followed by more than the closing parenthesis is an
		// argument like any other: the attempt fails without a word and
		// the parentheses are read again as those of a call.
		guard let source = try? parseCoercionSource() else {
			lexer.position = open
			return nil
		}
		return source
	}

	/// True for a character that can delimit a quoting construct after its keyword.
	func startsQuoteDelimiter(_ scalar: Unicode.Scalar) -> Bool {
		// U+0000 is what the lexer reports past the end of the text.
		if scalar == "\u{0}" || CharacterClass.isWhitespace(scalar) || CharacterClass.isWord(scalar) {
			return false
		}
		// A bracket that closes what stands around the word opens nothing:
		// in `Positional[Q]` the word is the name of a type.
		return !CharacterClass.isOne(scalar, of: "(),;=.]}>»")
	}

	// MARK: Calls

	/// True when space and then an infix operator follow a name, and that
	/// operator could not be the start of an argument: no prefix operator,
	/// no term and no variable begins the same way.
	/// - Parameter end: The offset just past the name.
	func onlyInfixFollows(after end: Int) throws -> Bool {
		guard CharacterClass.isWhitespace(lexer.scalar(at: end)) else {
			return false
		}
		var probe = lexer
		probe.position = end
		try probe.skipWhitespace()
		let position = probe.position
		guard let match = infixOperator(at: position) else {
			return false
		}
		let first = lexer.scalar(at: position)
		if CharacterClass.isIdentifierStart(first) {
			// An operator spelled as a word, unless the program gave the word a meaning.
			return isKeywordEnd(at: position + match.length) && environment.classify(Name(match.entry.symbol)) == .unknown
		}
		if let prefix = operators.longestMatch(.prefix, in: lexer.scalars, at: position), prefix.length >= match.length {
			return false
		}
		if let term = operators.longestMatch(.term, in: lexer.scalars, at: position), term.length >= match.length {
			return false
		}
		if CharacterClass.isOne(first, of: "<.:") {
			// Alone these open a word list, a method call on the topic or
			// a pair; only a longer operator is unmistakable.
			return match.length > 1 && match.entry.symbol != "<<"
		}
		if Sigil(scalar: first) != nil {
			// A sigil with a name, a twigil or a bracket after it is a term.
			let second = lexer.scalar(at: position + 1)
			if CharacterClass.isIdentifierStart(second) || Twigil(scalar: second) != nil
				|| CharacterClass.isOne(second, of: "([{<")
			{
				return false
			}
		}
		return true
	}

	/// Parses a call written without parentheses; the cursor is just past the name.
	///
	/// Whitespace after the name makes the expression that follows, down to
	/// the next loose operator, the argument list. Without whitespace, or
	/// when the statement ends there, the call has no arguments.
	mutating func parseListOperatorCall(name: Name, nameRange: SourceRange) throws -> TermResult {
		let end = lexer.position
		var arguments = ArgumentList(arguments: [], range: SourceRange(end, end))
		var hasArguments = false

		if CharacterClass.isWhitespace(lexer.peek()) {
			try lexer.skipWhitespace()
			if isAtListEnd() {
				lexer.position = end
			} else {
				// A name of one part may be that of a method, called on
				// the value in front of a colon.
				let expression = try parseExpression(tighterThan: .listPrefix, mayBeInvocant: name.parts.count == 1)
				if let invoked = try parseListInvocantCall(name, nameRange: nameRange, invocant: expression) {
					return invoked
				}
				let pairsAreValues = Parser.pairValueRoutines.contains(name.text)
				arguments = ArgumentList(
					arguments: try self.arguments(from: expression, pairsAreValues: pairsAreValues),
					range: expression.range)
				hasArguments = true
			}
		}
		if !hasArguments {
			try checkCallWithoutArguments(name.text)
		} else if openReturnValues > 0, name.text == "return" {
			try refuseReturnArguments(at: nameRange.lowerBound)
		}
		let call = Call(name: name, nameRange: nameRange, arguments: arguments)
		let range = SourceRange(nameRange.lowerBound, max(end, arguments.range.upperBound))
		return TermResult(expression: Expr(kind: .call(call), range: range), acceptsPostfix: !hasArguments)
	}

	/// Parses the rest of a call written without parentheses whose first
	/// value has a colon after it, as in `name $object: 1, 2`: the value
	/// is the invocant, and the call is that of a method, the same as
	/// `$object.name(1, 2)`. The cursor is just past the value.
	///
	/// The colon may stand directly after the value or after space; space
	/// or the end of the list has to follow it. A list written with
	/// commas is no invocant.
	/// - Parameters:
	///   - name: The name, of one part.
	///   - nameRange: Where the name is written; the term starts there.
	///   - invocant: The value in front of the colon.
	/// - Returns: The call, or nil (with the cursor unmoved) when no such
	///   colon follows.
	@inline(never)
	mutating func parseListInvocantCall(_ name: Name, nameRange: SourceRange, invocant: Expr) throws -> TermResult? {
		guard name.parts.count == 1 else {
			return nil
		}
		if case .listInfix(let reference, _) = invocant.kind, reference.symbol == "," {
			return nil
		}
		var probe = lexer
		try probe.skipWhitespace()
		guard probe.peek() == ":", probe.peek(1) != ":", probe.peek(1) != "=" else {
			return nil
		}
		let following = probe.peek(1)
		guard CharacterClass.isWhitespace(following) || probe.position + 1 >= lexer.source.count
			|| Parser.isClosingBracket(following) || following == ";"
		else {
			return nil
		}
		lexer.position = probe.position + 1
		try lexer.skipWhitespace()
		var arguments = ArgumentList(arguments: [], range: SourceRange(lexer.position, lexer.position))
		if !isAtListEnd() {
			let expression = try parseExpression(tighterThan: .listPrefix)
			arguments = ArgumentList(arguments: try self.arguments(from: expression), range: expression.range)
		}
		let call = MethodCall(invocant: invocant, name: name.text, nameRange: nameRange, arguments: arguments)
		let range = SourceRange(nameRange.lowerBound, max(lexer.position, arguments.range.upperBound))
		return TermResult(expression: Expr(kind: .methodCall(call), range: range), acceptsPostfix: false)
	}

	/// Splits the expression of an argument list at its top-level commas.
	///
	/// A pair with a bare word as its key that stands directly in the list
	/// is an argument passed by name; in parentheses of its own it is a
	/// pair passed by position.
	/// - Parameter pairsAreValues: The call is one of ``pairValueRoutines``:
	///   a pair in its list is a value like any other.
	func arguments(from expression: Expr, pairsAreValues: Bool = false) throws -> [Argument] {
		var members = [expression]
		if case .listInfix(let reference, let listed) = expression.kind, reference.symbol == "," {
			members = listed
		}
		var arguments: [Argument] = []
		for member in members {
			switch member.kind {
			case .pair(let pair) where !pairsAreValues:
				arguments.append(.named(NamedArgument(name: pair.key, nameRange: pair.keyRange, value: pair.value)))
			case .prefix(let reference, let operand) where reference.canonicalSymbol == "|":
				// What the operand holds is passed in its place.
				arguments.append(.flattened(operand))
			case .call where Parser.isHyperSlip(member):
				// `|« list` makes every element stand for what it holds,
				// and the list of those is passed in its place as well.
				arguments.append(.flattened(member))
			default:
				arguments.append(.positional(member))
			}
		}
		return arguments
	}

	/// True for the node of the prefix `|` applied to every element of a
	/// list, as in `|« @a`.
	@inline(never)
	static func isHyperSlip(_ expression: Expr) -> Bool {
		guard case .call(let call) = expression.kind, call.name.text == hyperPrefixRoutineName,
			case .positional(let routine)? = call.arguments.arguments.first,
			case .variable(let variable) = routine.kind
		else {
			return false
		}
		return variable.sigil == .code && variable.name == "prefix:<|>"
	}

	// MARK: Pairs written with a colon

	/// Parses a pair that starts with a colon; the cursor is on the colon.
	///
	/// The forms: `:key` and `:!key`, whose values are true and false;
	/// `:key(…)`, `:key<…>`, `:key[…]` and `:key{…}`, whose value is what the
	/// brackets give; `:$key` and the like, whose value is the variable.
	mutating func parseColonPair() throws -> PairLiteral {
		let start = lexer.position
		lexer.advance()
		let next = lexer.peek()

		if next == "!" {
			lexer.advance()
			let keyStart = lexer.position
			guard let key = lexer.scanIdentifier() else {
				throw makeError(.malformed(what: "False pair; expected identifier"), at: keyStart)
			}
			if CharacterClass.isOne(lexer.peek(), of: "([<{") {
				throw makeError(
					.custom(
						typeName: "X::Syntax::NegatedPair",
						fields: [SyntaxError.Field("key", .string(key))],
						message: "Argument not allowed on negated pair with key '\(key)'"),
					at: lexer.position)
			}
			let range = SourceRange(keyStart, lexer.position)
			return PairLiteral(key: key, keyRange: range, value: Expr(kind: .termName(Name("False")), range: range))
		}

		if let sigil = Sigil(scalar: next) {
			if sigil != .code, lexer.peek(1) == "<", let nameEnd = lexer.identifierEnd(from: lexer.position + 2),
				lexer.scalar(at: nameEnd) == ">"
			{
				// `:$<name>`: a named capture of the last match under its
				// own name; another sigil says how to take it.
				let sigilStart = lexer.position
				let name = lexer.source.text(in: (sigilStart + 2)..<nameEnd)
				let keyRange = SourceRange(sigilStart + 2, nameEnd)
				let match = Variable(sigil: .scalar, name: "/", range: SourceRange(sigilStart, sigilStart + 1))
				let base = try variableReference(match)
				lexer.position = nameEnd + 1
				let bracketRange = SourceRange(sigilStart + 1, nameEnd + 1)
				let index = Expr(kind: .wordList(WordList(words: [name])), range: bracketRange)
				let subscripted = Subscript(base: base, kind: .associative, index: index, bracketRange: bracketRange)
				var value = Expr(kind: .subscripted(subscripted), range: SourceRange(sigilStart, nameEnd + 1))
				if sigil != .scalar {
					let statement = Statement(kind: .expression(value), range: value.range)
					let content = Expr(kind: .parentheses([statement]), range: value.range)
					value = Expr(kind: .contextualizer(Contextualizer(sigil: sigil, content: content)), range: value.range)
				}
				return PairLiteral(key: name, keyRange: keyRange, value: value)
			}
			guard let variable = lexer.scanVariable() else {
				throw notYetImplemented("Pairs of this form", at: start)
			}
			if variable.isQualified {
				throw notYetImplemented("Pairs made from package-qualified variables", at: start)
			}
			let value = try variableReference(variable)
			return PairLiteral(key: variable.name, keyRange: variable.range, value: value)
		}

		let keyStart = lexer.position
		guard let key = lexer.scanIdentifier() else {
			if CharacterClass.isDigit(next) {
				// `:42name`: decimal digits in front of the key are the value.
				let digits = decimalDigits(from: keyStart)
				if let wordEnd = lexer.identifierEnd(from: digits.end) {
					let literal = IntegerLiteral(digits: digits.text, radix: 10)
					lexer.position = wordEnd
					if CharacterClass.isOne(lexer.peek(), of: "(<[{«") {
						throw makeError(
							.adHoc(payload: "Extra argument not allowed; pair already has argument of \(digits.text)"),
							at: wordEnd)
					}
					return PairLiteral(
						key: lexer.source.text(in: digits.end..<wordEnd), keyRange: SourceRange(digits.end, wordEnd),
						value: Expr(kind: .integer(literal), range: SourceRange(keyStart, digits.end)))
				}
				throw makeError(.malformed(what: "radix number"), at: digits.end)
			}
			throw notYetImplemented("Pairs of this form", at: start)
		}
		let keyRange = SourceRange(keyStart, lexer.position)
		if lexer.hidesWhitespace(at: lexer.position) {
			// Hidden whitespace may stand between the key and the brackets
			// of its value.
			var probe = lexer
			try probe.skipWhitespace()
			if CharacterClass.isOne(probe.peek(), of: "(<[{") {
				lexer.position = probe.position
			}
		}
		let value: Expr
		switch lexer.peek() {
		case "(":
			value = try parseParenthesizedTerm().expression
		case "<":
			value = try parseWordList().expression
		case "[":
			value = try parseArrayComposer().expression
		case "{":
			value = try parseBlockTerm().expression
		case "«":
			value = try parseInterpolatingWords().expression
		default:
			value = Expr(kind: .termName(Name("True")), range: keyRange)
		}
		return PairLiteral(key: key, keyRange: keyRange, value: value)
	}

	/// True when an adverb starts at `index`: a colon directly followed by
	/// a word, by the `!` of a negated pair, or by the digits and the word
	/// of a pair whose value is a number (`:42nd`).
	func adverbFollows(at index: Int) -> Bool {
		guard lexer.scalar(at: index) == ":" else {
			return false
		}
		let after = lexer.scalar(at: index + 1)
		if after == "!" {
			return CharacterClass.isIdentifierStart(lexer.scalar(at: index + 2))
		}
		if CharacterClass.isDigit(after) {
			return CharacterClass.isIdentifierStart(lexer.scalar(at: decimalDigits(from: index + 1).end))
		}
		return CharacterClass.isIdentifierStart(after)
	}

	/// True when a pair written with a colon starts at `index`, one made
	/// from a variable (`:$x`, `:@list`, `:$*out`) included. Such a pair is
	/// no adverb of what stands in front of it; it only counts as the next
	/// member of a list of pairs written without commas.
	func pairFollows(at index: Int) -> Bool {
		if adverbFollows(at: index) {
			return true
		}
		guard lexer.scalar(at: index) == ":", Sigil(scalar: lexer.scalar(at: index + 1)) != nil else {
			return false
		}
		var nameStart = index + 2
		if CharacterClass.isOne(lexer.scalar(at: nameStart), of: "*?!.^") {
			nameStart += 1
		}
		return CharacterClass.isIdentifierStart(lexer.scalar(at: nameStart))
	}

	/// True when a prefix operator applied like a method starts at
	/// `index`: a dot, a colon and a bracket that holds the operator.
	func prefixCallFollows(at index: Int) -> Bool {
		return lexer.scalar(at: index) == "." && lexer.scalar(at: index + 1) == ":"
			&& CharacterClass.isOne(lexer.scalar(at: index + 2), of: "<«[")
	}

	/// Parses a prefix operator applied like a method, as in `$x.:<->`;
	/// the cursor is on the dot.
	///
	/// The operator stands in `<…>`, `<<…>>` or `«…»`, alone or in quotes,
	/// or in `[…]` as an expression whose value is known while the program
	/// is read. An operator computed when the program runs is not read.
	mutating func parsePrefixCall() throws -> PostfixOperation {
		let start = lexer.position
		let open = start + 2
		let opener = lexer.scalar(at: open)
		var width = 1
		var closer: Unicode.Scalar = ">"
		if opener == "«" {
			closer = "»"
		} else if opener == "[" {
			closer = "]"
		} else if lexer.scalar(at: open + 1) == "<" {
			width = 2
		}
		var close = open + width
		while close < lexer.source.count
			&& !(lexer.scalar(at: close) == closer && (width == 1 || lexer.scalar(at: close + 1) == closer))
		{
			if CharacterClass.isVerticalWhitespace(lexer.scalar(at: close)) {
				break
			}
			close += 1
		}
		guard close < lexer.source.count, lexer.scalar(at: close) == closer else {
			throw makeError(.malformed(what: "postfix call"), at: open)
		}
		var symbol = Parser.trimmingHorizontalSpace(lexer.source.text(in: (open + width)..<close))
		let scalars = Array(symbol.unicodeScalars)
		// One quoted text and nothing else; `'a' ~ 'b'` is an expression.
		let isQuoted = scalars.count >= 2 && (scalars[0] == "'" || scalars[0] == "\"") && scalars[scalars.count - 1] == scalars[0]
			&& !scalars[1..<(scalars.count - 1)].contains(scalars[0])
		var end = close + width
		if isQuoted {
			var inner = String.UnicodeScalarView()
			inner.append(contentsOf: scalars[1..<(scalars.count - 1)])
			symbol = String(inner)
		} else if opener == "[" {
			(symbol, end) = try computedPrefixCallSymbol(start: start)
		}
		lexer.position = end
		guard let entry = operators.entry(.prefix, symbol) else {
			throw makeError(
				.custom(
					typeName: "X::Undeclared::Symbols",
					fields: [SyntaxError.Field("routine", .string("prefix:<\(symbol)>"))],
					message: "Undeclared routine:\n    prefix:<\(symbol)> used at line \(lexer.source.line(at: start))"),
				at: start)
		}
		return .prefixCall(entry, SourceRange(start, lexer.position))
	}

	/// The prefix operator of `.:[expression]`: the value of the
	/// expression, which has to be known while the program is read, as
	/// the name of an operator after a colon is. Nothing is consumed.
	/// - Parameter start: Where the dot stands.
	/// - Returns: The symbol and the offset just past the closing bracket.
	@inline(never)
	mutating func computedPrefixCallSymbol(start: Int) throws -> (symbol: String, end: Int) {
		guard let computed = try computedOperatorWords(colonAt: start + 1), computed.words.count == 1 else {
			throw makeError(.malformed(what: "postfix call"), at: start + 2)
		}
		return (computed.words[0], computed.end)
	}

	// MARK: Arrow blocks and the dispatch term

	/// Parses a block with parameters after an arrow where a term is
	/// expected; the cursor is on the arrow.
	mutating func parseArrowBlock() throws -> TermResult {
		let start = lexer.position
		let block = try parsePointyBlock(afterExpression: false)
		let signature = block.signature ?? Signature(parameters: [], range: SourceRange(start, start))
		let node = ArrowBlock(signature: signature, body: block.body)
		return TermResult(expression: Expr(kind: .arrowBlock(node), range: SourceRange(start, lexer.position)))
	}

	/// Parses `{*}`; the cursor is on the opening brace.
	///
	/// The term stands for the call of the candidate the arguments choose.
	/// It is accepted anywhere: whether a dispatch is under way is only
	/// known when the program runs.
	mutating func parseDispatchTerm() throws -> TermResult {
		let start = lexer.position
		lexer.advance(3)
		markStatementEnd()
		return TermResult(expression: Expr(kind: .protoDispatch, range: SourceRange(start, lexer.position)))
	}

	/// Routines whose argument list is the value they hand on: a pair
	/// written in it is part of that value, not an argument passed by name.
	static let pairValueRoutines: Set<String> = ["return"]

	/// Parses arguments in parentheses; the cursor is on the opening parenthesis.
	/// - Parameters:
	///   - pairsAreValues: See ``arguments(from:pairsAreValues:)``.
	///   - takesInvocant: The list may start with an invocant, a value
	///     with a colon after it, which is then left in
	///     ``indirectInvocant`` and is not among the arguments.
	mutating func parseParenthesizedArguments(
		pairsAreValues: Bool = false,
		takesInvocant: Bool = false
	) throws -> ArgumentList {
		let start = lexer.position
		let line = lexer.source.line(at: start)
		lexer.advance()
		try lexer.skipWhitespace()
		var arguments: [Argument] = []
		if lexer.peek() == ";" {
			arguments = try parseArgumentDimensions(first: nil)
		} else if lexer.peek() != ")" {
			let outerStopper = expressionStopper
			expressionStopper = nil
			let expression = try parseExpression(tighterThan: .listPrefix, mayBeInvocant: takesInvocant)
			expressionStopper = outerStopper
			try lexer.skipWhitespace()
			if lexer.peek() == ";" {
				arguments = try parseArgumentDimensions(first: expression)
			} else if takesInvocant && lexer.peek() == ":" && invocantColonStands(after: expression) {
				arguments = try parseArgumentsAfterInvocant(expression)
			} else {
				arguments = try self.arguments(from: expression, pairsAreValues: pairsAreValues)
			}
		}
		guard lexer.peek() == ")" else {
			throw makeError(.failGoal(dba: "argument list", goal: "')'", lineReal: line), at: lexer.position)
		}
		lexer.advance()
		return ArgumentList(arguments: arguments, range: SourceRange(start, lexer.position))
	}

	/// True when the colon at the cursor marks the expression in front of
	/// it as the invocant of an argument list: space or the closing
	/// parenthesis follows the colon, and the expression is one value, not
	/// a list written with commas.
	@inline(never)
	func invocantColonStands(after expression: Expr) -> Bool {
		let following = lexer.peek(1)
		guard following == ")" || CharacterClass.isWhitespace(following) else {
			return false
		}
		if case .listInfix(let reference, _) = expression.kind, reference.symbol == "," {
			return false
		}
		return true
	}

	/// Parses what follows the invocant of an argument list in
	/// parentheses, as in `name($object: 1, 2)`; the cursor is on the
	/// colon and ends up on what follows the last argument, which should
	/// be the closing parenthesis.
	///
	/// The invocant is left in ``indirectInvocant`` once the arguments
	/// have been read: a list nested in them may leave one of its own.
	/// - Returns: The arguments after the colon.
	@inline(never)
	mutating func parseArgumentsAfterInvocant(_ invocant: Expr) throws -> [Argument] {
		lexer.advance()
		try lexer.skipWhitespace()
		var arguments: [Argument] = []
		if lexer.peek() != ")" {
			let outerStopper = expressionStopper
			expressionStopper = nil
			let expression = try parseExpression(tighterThan: .listPrefix)
			expressionStopper = outerStopper
			try lexer.skipWhitespace()
			arguments = try self.arguments(from: expression)
		}
		indirectInvocant = invocant
		return arguments
	}

	/// Parses the parentheses after the name of a routine and gives the
	/// call; the cursor is on the opening parenthesis.
	///
	/// With an invocant in the list, as in `name($object: 1, 2)`, the
	/// call is that of a method: the same as `$object.name(1, 2)`.
	///
	/// A function of its own: the term parser that calls it stays on the
	/// stack through every nested term, and the nodes built here would be
	/// part of its frame.
	/// - Parameters:
	///   - name: The name, of one part.
	///   - nameRange: Where the name is written; the term starts there.
	@inline(never)
	mutating func parseNamedCall(_ name: Name, nameRange: SourceRange) throws -> TermResult {
		let arguments = try parseParenthesizedArguments(
			pairsAreValues: Parser.pairValueRoutines.contains(name.text), takesInvocant: true)
		if openReturnValues > 0, name.text == "return", !arguments.arguments.isEmpty {
			try refuseReturnArguments(at: nameRange.lowerBound)
		}
		let range = SourceRange(nameRange.lowerBound, lexer.position)
		if let invocant = indirectInvocant {
			indirectInvocant = nil
			let call = MethodCall(invocant: invocant, name: name.text, nameRange: nameRange, arguments: arguments)
			return TermResult(expression: Expr(kind: .methodCall(call), range: range))
		}
		if Parser.objectQuestionWords.contains(name.text), arguments.arguments.count == 1,
			case .positional(let object) = arguments.arguments[0], environment.classify(name) == .unknown
		{
			// `WHAT($x)` asks what `$x.WHAT` asks: no routine of that
			// name exists, the question is answered about the argument.
			let asked = MethodCall(
				invocant: object, name: name.text, nameRange: nameRange,
				arguments: ArgumentList(arguments: [], range: SourceRange(range.upperBound, range.upperBound)))
			return TermResult(expression: Expr(kind: .methodCall(asked), range: range))
		}
		let call = Call(name: name, nameRange: nameRange, arguments: arguments)
		return TermResult(expression: Expr(kind: .call(call), range: range))
	}

	/// The questions about an object that may be written like a call of a
	/// routine with the object as its only argument, as in `WHAT($x)`.
	static let objectQuestionWords: Set<String> = ["WHAT", "HOW", "WHO", "VAR"]

	/// Parses the rest of an argument list in parentheses that semicolons
	/// cut into parts, as in `f(1, 2; 3)`; the cursor is on the first
	/// semicolon.
	///
	/// Every part is one positional argument: the list of what the part
	/// holds, as if it stood in parentheses of its own with a comma after
	/// a single value, so the call above reads `f((1, 2), (3,))`. A part
	/// that holds nothing is an empty list, also the one after a trailing
	/// semicolon. A pair in a part is a value of that list.
	/// - Parameter first: The expression in front of the first semicolon;
	///   nil when the list starts with the semicolon.
	/// - Returns: The arguments; the cursor is on what follows the last
	///   part, which should be the closing parenthesis.
	@inline(never)
	mutating func parseArgumentDimensions(first: Expr?) throws -> [Argument] {
		var arguments = [Argument.positional(argumentDimension(first, at: lexer.position))]
		while lexer.peek() == ";" {
			lexer.advance()
			try lexer.skipWhitespace()
			var part: Expr? = nil
			if lexer.peek() != ";" && lexer.peek() != ")" {
				let outerStopper = expressionStopper
				expressionStopper = nil
				part = try parseExpression(tighterThan: .listPrefix)
				expressionStopper = outerStopper
				try lexer.skipWhitespace()
			}
			arguments.append(.positional(argumentDimension(part, at: lexer.position)))
		}
		return arguments
	}

	/// One part of an argument list cut by semicolons, as the list it is.
	/// - Parameters:
	///   - part: What the part holds; nil when it holds nothing.
	///   - position: Where an empty part stands.
	func argumentDimension(_ part: Expr?, at position: Int) -> Expr {
		guard let part else {
			return Expr(kind: .parentheses([]), range: SourceRange(position, position))
		}
		var list = part
		var isList = false
		if case .listInfix(let reference, _) = part.kind, reference.symbol == "," {
			isList = true
		}
		if !isList, let comma = operators.entry(.infix, ",") {
			// A single value is still a list of one.
			let end = part.range.upperBound
			let reference = OperatorReference(entry: comma, range: SourceRange(end, end))
			list = Expr(kind: .listInfix(reference, [part]), range: part.range)
		}
		let statement = Statement(kind: .expression(list), range: part.range)
		return Expr(kind: .parentheses([statement]), range: part.range)
	}

	/// Reports a call without arguments of a routine that needs them; the cursor is just past the name.
	mutating func checkCallWithoutArguments(_ name: String) throws {
		guard let requirement = Parser.argumentRequirements[name] else {
			return
		}
		let end = lexer.position
		let next = lexer.peek()
		if next == "<" || next == "[" || next == "{" {
			throw makeError(
				.confused(
					reason: "Use of non-subscript brackets after \"\(name)\" where postfix is expected; "
						+ "please use whitespace before any arguments"),
				at: end)
		}
		if CharacterClass.isOne(next, of: "$@%&+-/*") {
			throw makeError(
				.confused(
					reason: "A list operator such as \"\(name)\" must have whitespace before its arguments (or use parens)"),
				at: end)
		}

		let diagnostic: SyntaxError
		switch requirement {
		case .topicDefault:
			diagnostic = makeError(
				.obsolete(
					old: "bare \"\(name)\"",
					replacement: ".\(name) if you meant to call it as a method on $_, or use an explicit invocant "
						+ "or argument, or use &\(name) to refer to the function as a noun",
					when: "in Raku"),
				at: end)
		case .always:
			diagnostic = makeError(
				.adHoc(
					payload: "Function \"\(name)\" may not be called without arguments (please use () or "
						+ "whitespace to denote arguments, or &\(name) to refer to the function as a noun, "
						+ "or use .\(name) if you meant to call it as a method on $_)"),
				at: end)
		}

		// When the statement plainly ends or goes on with an operator, the
		// call was meant to be bare; otherwise something that follows was
		// meant as its argument and could not be read as one.
		var probe = lexer
		try probe.skipWhitespace()
		let after = probe.peek()
		var endsThere = !probe.isAtEnd && (after == ";" || Parser.isClosingBracket(after))
		if !endsThere {
			endsThere = operators.longestMatch(.infix, in: probe.scalars, at: probe.position) != nil
		}
		if endsThere {
			sorrows.append(diagnostic)
		} else {
			worries.append(diagnostic)
			let sorrow = makeError(.adHoc(payload: "Argument to \"\(name)\" seems to be malformed"), at: end)
			sorrows.append(sorrow)
		}
	}

	// MARK: Postfix operators

	/// Parses one postfix operation directly after a term.
	/// - Parameter afterNumber: The term is a number literal and no postfix has been read yet.
	/// - Returns: The operation, or nil when none follows.
	mutating func parsePostfix(afterNumber: Bool) throws -> PostfixOperation? {
		guard lexer.peek() == "\\" else {
			return try parseAttachedPostfix(afterNumber: afterNumber)
		}
		// A backslash between a term and what is applied to it, alone or
		// with whitespace it hides, changes nothing. When nothing that can
		// be applied follows, the backslash is left where it stands.
		let start = lexer.position
		if try !lexer.skipHiddenWhitespace() {
			lexer.advance()
		}
		if let operation = try parseAttachedPostfix(afterNumber: afterNumber) {
			return operation
		}
		lexer.position = start
		return nil
	}

	/// Parses what follows a dot and whitespace hidden with a backslash:
	/// brackets or a postfix operator, applied as if they stood directly
	/// after the term. The cursor is on what follows.
	/// - Parameter dotStart: Where the dot stands.
	/// - Returns: The operation, or nil when none of these follows.
	mutating func parseDetachedPostfix(dotStart: Int) throws -> PostfixOperation? {
		switch lexer.peek() {
		case "(":
			let arguments = try parseParenthesizedArguments()
			return .invocation(arguments, range: SourceRange(dotStart, lexer.position))
		case "[":
			return try parseSubscript(start: dotStart)
		case "{":
			return try parseBraceSubscript(start: dotStart)
		case "<":
			return try parseAngleSubscript(start: dotStart)
		default:
			break
		}
		let start = lexer.position
		if !CharacterClass.isWord(lexer.peek()),
			let match = operators.longestMatch(.postfix, in: lexer.scalars, at: start)
		{
			lexer.advance(match.length)
			return .symbol(match.entry, SourceRange(start, lexer.position))
		}
		return nil
	}

	/// Parses one postfix operation that starts at the cursor.
	/// - Parameter afterNumber: The term is a number literal and no postfix has been read yet.
	/// - Returns: The operation, or nil when none starts there.
	///
	/// The function is on the stack while the arguments of a call and the
	/// index of a subscript are parsed, so it only tells the forms apart;
	/// each group of them is read by a function of its own that is never
	/// inlined. The helpers are `mutating` also where they change nothing,
	/// so that no copy of the parser is made for them.
	mutating func parseAttachedPostfix(afterNumber: Bool) throws -> PostfixOperation? {
		let start = lexer.position
		guard lexer.peek() == "." else {
			return try parseBarePostfix(start: start)
		}
		let after = lexer.peek(1)
		if after == "." {
			// A range operator, not a method call.
			return nil
		}
		if afterNumber && CharacterClass.isDigit(after) {
			try refuseMalformedPostfixCall(at: start)
		}
		if after == "=" {
			// `.=` is an infix operator, with or without space around it.
			return nil
		}
		if after == "»" || (after == ">" && lexer.peek(2) == ">") {
			// A dot in front of the marks that apply what follows to
			// every element changes nothing.
			lexer.advance()
			return try parseHyperPostfix()
		}
		if let call = try parseDotCallPostfix(start: start, after: after) {
			return call
		}
		if let bracketed = try parseDotBracketPostfix(start: start, after: after) {
			return bracketed
		}
		return try parseDotMethodCall(start: start)
	}

	/// The error for a dot after a term with nothing after it that the
	/// dot could apply.
	///
	/// Thrown from here, so that the error is no value in the frame of
	/// the caller, which is on the stack through every nested call.
	@inline(never)
	mutating func refuseMalformedPostfixCall(at position: Int) throws -> Never {
		throw makeError(.malformed(what: "postfix call"), at: position)
	}

	/// The error for an arrow directly after a term, which calls a method
	/// or reaches an element in another language.
	@inline(never)
	mutating func refusePostfixArrow(at position: Int) throws -> Never {
		if lexer.scalar(at: position + 2) == "[" {
			throw makeError(
				.obsolete(old: "->[] as postfix dereferencer", replacement: ".[] to deref", when: "in Raku"), at: position + 2)
		}
		throw makeError(
			.obsolete(
				old: "-> as postfix", replacement: "either . to call a method, or whitespace to delimit a pointy block",
				when: "in Raku"),
			at: position + 2)
	}

	/// Parses what a dot and a mark after it call on the term: a prefix
	/// operator applied like a method, a method of the metaobject after
	/// `^`, a routine or code after `&`, code held by a variable. The
	/// cursor is on the dot at `start`, and `after` is what follows it.
	/// - Returns: The operation, or nil (with the cursor unmoved) for any other form.
	@inline(never)
	mutating func parseDotCallPostfix(start: Int, after: Unicode.Scalar) throws -> PostfixOperation? {
		if prefixCallFollows(at: start) {
			return try parsePrefixCall()
		}
		if after == "^" {
			// A method of the metaobject; the name follows the caret directly.
			guard CharacterClass.isIdentifierStart(lexer.peek(2)) else {
				if CharacterClass.isOne(lexer.peek(2), of: "$&\"'") {
					// The name of the method held by a variable or a text.
					throw notYetImplemented("Methods of the metaobject called by a computed name", at: start)
				}
				throw makeError(.malformed(what: "postfix call"), at: start + 1)
			}
			lexer.advance(2)
			let suffix = try parseMethodCallSuffix(dotStart: start)
			if suffix.qualifier != nil {
				throw notYetImplemented("Package-qualified names of metaobject methods", at: start)
			}
			try refuseMacroOfMetaobject(suffix.name, at: start + 2)
			return .metaMethodCall(suffix)
		}
		if after == "&" && CharacterClass.isIdentifierStart(lexer.peek(2)) {
			// A routine called with the term as its first argument.
			lexer.advance(2)
			return .routineCall(try parseMethodCallSuffix(dotStart: start))
		}
		if after == "&" && (lexer.peek(2) == "{" || lexer.peek(2) == "(") {
			return try parseCodeCall(dotStart: start)
		}
		if after == "$" && lexer.peek(2) == "(" {
			// `$x.$( … )`: what the parentheses give is code, taken as one
			// item, which changes nothing about it.
			return try parseCodeCall(dotStart: start)
		}
		if after == "$", let call = try parseVariableCodeCall(dotStart: start) {
			return call
		}
		return nil
	}

	/// Parses what a dot and a bracket or a symbol after it apply to the
	/// term: a postfix operator, an argument list, a subscript, a method
	/// named by a string. The cursor is on the dot at `start`, and `after`
	/// is what follows it.
	/// - Returns: The operation, or nil (with the cursor unmoved) for any other form.
	@inline(never)
	mutating func parseDotBracketPostfix(start: Int, after: Unicode.Scalar) throws -> PostfixOperation? {
		if !CharacterClass.isWord(after),
			let match = operators.longestMatch(.postfix, in: lexer.scalars, at: start + 1)
		{
			// A postfix operator that is not spelled as a word may have
			// a dot in front of it.
			lexer.advance(1 + match.length)
			return .symbol(match.entry, SourceRange(start + 1, lexer.position))
		}
		if CharacterClass.isOne(after, of: "?+*@") {
			// A mark that says how many methods of the name run, or a
			// list of candidates to choose from.
			return try parseDispatchCall(start: start, mark: after == "@" ? nil : after)
		}
		if after == "&" && lexer.peek(2) == "$" {
			// `.&$f`: the code a variable holds, called like `.$f`.
			lexer.advance()
			if let call = try parseVariableCodeCall(dotStart: start) {
				return call
			}
			lexer.position = start
		}
		if after == "&", CharacterClass.isOne(lexer.peek(2), of: "!."), CharacterClass.isIdentifierStart(lexer.peek(3)) {
			// `.&!m`, `.&.m`: the code an attribute of the object around
			// holds, called with the term in front as its first argument.
			if let call = try parseVariableCodeCall(dotStart: start, sigil: .code) {
				return call
			}
		}
		if after == "&" {
			throw notYetImplemented("The method call form .\(after)", at: start)
		}
		if after == "!" {
			// A private method is called without the dot.
			try refuseDottedPrivateCall(start: start)
		}
		if after == ":" && lexer.peek(2) == ":" {
			return try parseClassQualifiedCall(start: start)
		}
		switch after {
		case "(":
			// `.( )` calls the value like `( )` without the dot.
			lexer.advance()
			let arguments = try parseParenthesizedArguments()
			return .invocation(arguments, range: SourceRange(start, lexer.position))
		case "[":
			lexer.advance()
			return try parseSubscript(start: start)
		case "{":
			// A dot in front of an associative subscript changes nothing but where it starts.
			lexer.advance()
			return try parseBraceSubscript(start: start)
		case "<":
			lexer.advance()
			return try parseAngleSubscript(start: start)
		case "«":
			lexer.advance()
			return try parseGuillemetSubscript(start: start)
		case "\"", "'":
			return try parseQuotedMethodCall(start: start, quote: after)
		default:
			return nil
		}
	}

	/// Parses a method whose name is what a string gives when the program
	/// runs, with its arguments; the cursor is on the dot at `start`, and
	/// the quote follows it.
	@inline(never)
	mutating func parseQuotedMethodCall(start: Int, quote: Unicode.Scalar) throws -> PostfixOperation {
		lexer.advance()
		let quoted = quote == "'" ? try parseSingleQuoted() : try parseDoubleQuoted()
		guard lexer.peek() == "(" else {
			throw makeError(.adHoc(payload: Parser.quotedMethodNameWithoutArguments), at: lexer.position)
		}
		let arguments = try parseParenthesizedArguments()
		return .indirectMethodCall(
			name: quoted.expression, arguments: arguments, range: SourceRange(start, lexer.position))
	}

	/// The error for a private method written with a dot in front of the
	/// `!`. A dot with nothing in front of it stands for a call on the
	/// topic, and the message then says what such a call may be.
	@inline(never)
	mutating func refuseDottedPrivateCall(start: Int) throws -> Never {
		var what = "postfix call"
		let before: Unicode.Scalar = start == 0 ? " " : lexer.scalar(at: start - 1)
		if CharacterClass.isWhitespace(before) || CharacterClass.isOne(before, of: "([{;,") {
			what = "postfix call (only basic method calls that exclusively use a dot can be detached)"
		}
		throw makeError(.malformed(what: what), at: start + 1)
	}

	/// Parses the string in parentheses that names the type of a method
	/// call, as in `$x.::("Int")::abs`, and the `::` behind it. The cursor
	/// is on the opening parenthesis and ends up on the name of the method.
	/// - Parameter start: Where the dot of the call stands.
	@inline(never)
	mutating func parseTextQualifier(start: Int) throws -> TypeConstraint {
		let nameStart = lexer.position
		var expression = try parseParenthesizedTerm().expression
		let range = SourceRange(nameStart, lexer.position)
		while case .parentheses(let statements) = expression.kind, statements.count == 1,
			case .expression(let inner) = statements[0].kind
		{
			expression = inner
		}
		guard lexer.peek() == ":" && lexer.peek(1) == ":" else {
			throw makeError(.malformed(what: "class-qualified postfix call"), at: start + 1)
		}
		guard case .string(let text) = expression.kind else {
			throw notYetImplemented("A method call with a type named by a computed string", at: nameStart)
		}
		lexer.advance(2)
		return TypeConstraint(name: Name(parts: Name.split(text)), range: range)
	}

	/// Parses a method call with `::` after the dot: `$x.::Int::abs`,
	/// which says what `$x.Int::abs` says, `$x.::abs`, which says what
	/// `$x.abs` says, and `$x.::("Int")::abs`, whose type is named by a
	/// string. The cursor is on the dot at `start`, and `::` follows it.
	@inline(never)
	mutating func parseClassQualifiedCall(start: Int) throws -> PostfixOperation {
		var named: TypeConstraint? = nil
		if lexer.peek(3) == "(" {
			lexer.advance(3)
			named = try parseTextQualifier(start: start)
		} else {
			lexer.advance(3)
		}
		guard CharacterClass.isIdentifierStart(lexer.peek()) else {
			throw makeError(.malformed(what: "class-qualified postfix call"), at: start + 1)
		}
		var suffix = try parseMethodCallSuffix(dotStart: start)
		if var type = named {
			if let further = suffix.qualifier {
				// `.::("A")::B::m`: the words behind the parentheses go on
				// with the name of the type.
				type.name = Name(parts: type.name.parts + further.name.parts)
			}
			suffix.qualifier = type
		}
		if adverbFollows(at: lexer.position) {
			try parseAttachedPairArguments(into: &suffix)
		}
		return .methodCall(suffix)
	}

	/// The methods that are answered while the program is read and never
	/// looked up in a type: no mark after the dot applies to them.
	static let macroMethodNames: Set<String> = ["WHAT", "HOW", "WHO", "WHERE", "VAR", "REPR", "DEFINITE"]

	/// Parses a method call with a mark after the dot that says how many
	/// methods of the name run (`.?m`, `.*m`, `.+m`), or a call through a
	/// list of candidates (`.@c`), which may follow a mark as well. The
	/// cursor is on the dot at `start`.
	///
	/// The method is named by a name, with or without a type in front of
	/// it, or by a quoted string, which needs parentheses after it; or
	/// what is called is given as code (``parseMarkedCallee()``).
	/// - Parameter mark: The mark after the dot; nil when a variable
	///   with the sigil `@` follows the dot at once.
	@inline(never)
	mutating func parseDispatchCall(start: Int, mark: Unicode.Scalar?) throws -> PostfixOperation {
		var mode = DispatchMode.first
		if let mark {
			guard let written = DispatchMode(rawValue: String(mark)) else {
				throw makeError(.malformed(what: "postfix call"), at: start + 1)
			}
			mode = written
		}
		lexer.advance(mark == nil ? 1 : 2)
		let next = lexer.peek()
		if next == "\"" || next == "'" {
			return .markedMethodCall(try parseQuotedMarkedCall(start: start, mode: mode, site: nil))
		}
		if CharacterClass.isOne(next, of: "$@&") {
			let nameStart = lexer.position
			let callee = try parseMarkedCallee()
			var suffix = MethodCallSuffix(
				name: "", nameRange: SourceRange(nameStart, lexer.position),
				arguments: ArgumentList(arguments: [], range: SourceRange(lexer.position, lexer.position)),
				range: SourceRange(start, lexer.position))
			try parseCallArguments(into: &suffix)
			return .markedMethodCall(MarkedCallSuffix(mode: mode, method: .code(callee), suffix: suffix))
		}
		guard lexer.peekIdentifier() != nil else {
			throw makeError(.malformed(what: "postfix call"), at: start + 1)
		}
		var suffix = try parseMethodCallSuffix(dotStart: start)
		if suffix.qualifier == nil, Parser.macroMethodNames.contains(suffix.name), let mark {
			throw makeError(
				.adHoc(payload: "Cannot use .\(mark) on a non-identifier method call"), at: suffix.nameRange.lowerBound)
		}
		if adverbFollows(at: lexer.position) {
			try parseAttachedPairArguments(into: &suffix)
		}
		return .markedMethodCall(MarkedCallSuffix(mode: mode, method: .name(suffix.name), suffix: suffix))
	}

	/// Parses the code a call with a mark is given in the place of a
	/// name: a variable (`.?$m`, `.?&f`, `.?&$m`, `.*@c`), a block
	/// (`.?&{ … }`), or an expression in parentheses that gives the code
	/// (`.?$( … )`, `.?&( … )`). The cursor is on the sigil and ends up
	/// where the arguments would start.
	@inline(never)
	mutating func parseMarkedCallee() throws -> Expr {
		let start = lexer.position
		let sigil = lexer.peek()
		let following = lexer.peek(1)
		if sigil == "&" && following == "{" {
			lexer.advance()
			let block = try parseBlock()
			return Expr(kind: .block(block), range: block.range)
		}
		if sigil != "@" && following == "(" {
			lexer.advance()
			return try parseParenthesizedTerm(runsStatements: true).expression
		}
		if sigil == "&" && following == "$" {
			// The variable holds the code already.
			lexer.advance()
		}
		guard var variable = lexer.scanVariable() else {
			throw makeError(.malformed(what: "postfix call"), at: start)
		}
		if let named = try operatorVariable(variable, addsOperator: false) {
			// `.?&infix:<+>`: the routine behind an operator.
			variable = named
		}
		return try variableReference(variable)
	}

	/// Refuses arguments after a method that asks about the object itself
	/// (``macroMethodNames``), as in `$x.WHAT(1)`: the question takes none.
	@inline(never)
	mutating func refuseQuestionArguments(_ suffix: MethodCallSuffix) throws {
		guard suffix.qualifier == nil, !suffix.arguments.arguments.isEmpty,
			Parser.macroMethodNames.contains(suffix.name)
		else {
			return
		}
		throw makeError(
			.custom(
				typeName: "X::Syntax::Argument::MOPMacro",
				fields: [SyntaxError.Field("macro", .string(suffix.name))],
				message: "Cannot give arguments to \(suffix.name)"),
			at: suffix.nameRange.lowerBound)
	}

	/// Parses the quoted string that names the method of a call with a
	/// mark, and the parentheses that must follow it; the cursor is on
	/// the opening quote.
	/// - Parameters:
	///   - start: Where the call starts: at the dot, or at the `!` of a private call.
	///   - mode: The mark after the dot; nil for a private call.
	///   - site: For a private call: the class or role it stands in.
	@inline(never)
	mutating func parseQuotedMarkedCall(
		start: Int,
		mode: DispatchMode?,
		site: PrivateCallSite?
	) throws -> MarkedCallSuffix {
		let nameStart = lexer.position
		let quoted = lexer.peek() == "'" ? try parseSingleQuoted() : try parseDoubleQuoted()
		let nameEnd = lexer.position
		guard lexer.peek() == "(" else {
			throw makeError(.adHoc(payload: Parser.quotedMethodNameWithoutArguments), at: lexer.position)
		}
		let arguments = try parseParenthesizedArguments()
		let suffix = MethodCallSuffix(
			name: "", nameRange: SourceRange(nameStart, nameEnd), arguments: arguments,
			range: SourceRange(start, lexer.position))
		return MarkedCallSuffix(mode: mode, method: .text(quoted.expression), suffix: suffix, site: site)
	}

	/// Reads the arguments of a call whose method is not named by a name:
	/// in parentheses directly after what names it, also past hidden
	/// whitespace, or after a colon and space. The cursor is just past
	/// what names the method and stays there without arguments.
	@inline(never)
	mutating func parseCallArguments(into suffix: inout MethodCallSuffix) throws {
		if lexer.hidesWhitespace(at: lexer.position) {
			var probe = lexer
			try probe.skipWhitespace()
			if probe.peek() == "(" {
				lexer.position = probe.position
			}
		}
		if lexer.peek() == "(" {
			suffix.arguments = try parseParenthesizedArguments()
		} else if try colonArgumentsFollow() {
			let expression = try parseExpression(tighterThan: .listPrefix, afterInfix: true)
			suffix.arguments = try argumentList(from: expression)
		}
		suffix.range = SourceRange(suffix.range.lowerBound, lexer.position)
	}

	/// The innermost class or role around the cursor, for a call of a
	/// private method; nil outside of all of them. Text that is compiled
	/// while a method runs stands in the type of that method.
	///
	/// `mutating` although it changes nothing, so that no copy of the
	/// parser is made for the call.
	@inline(never)
	mutating func privateCallSite() -> PrivateCallSite? {
		if let context = classContexts.last {
			return PrivateCallSite(name: context.name, isRole: context.kind == .role)
		}
		if let enclosingObject {
			return PrivateCallSite(name: enclosingObject.name, isRole: enclosingObject.isRole)
		}
		return nil
	}

	/// Parses a call of a private method: `!` and a name, with or without
	/// a type in front of it, or `!` and a quoted string with parentheses
	/// after it. The cursor is on the `!` at `start`.
	///
	/// A private method belongs to the type whose body the call stands
	/// in, unless the call names another type. Outside of every class and
	/// role there is no such type, and the call has to name one.
	@inline(never)
	mutating func parsePrivateCall(start: Int) throws -> PostfixOperation {
		let site = privateCallSite()
		lexer.advance()
		if lexer.peek() == "\"" || lexer.peek() == "'" {
			let call = try parseQuotedMarkedCall(start: start, mode: nil, site: site)
			if site == nil {
				// The name as written, without its quotes.
				let written = call.suffix.nameRange
				throw unqualifiedPrivateCall(
					of: lexer.source.text(in: (written.lowerBound + 1)..<(written.upperBound - 1)), at: written.upperBound)
			}
			return .markedMethodCall(call)
		}
		var suffix = try parseMethodCallSuffix(dotStart: start)
		if suffix.qualifier == nil && site == nil {
			throw unqualifiedPrivateCall(of: suffix.name, at: suffix.nameRange.upperBound)
		}
		if adverbFollows(at: lexer.position) {
			try parseAttachedPairArguments(into: &suffix)
		}
		return .markedMethodCall(MarkedCallSuffix(mode: nil, method: .name(suffix.name), suffix: suffix, site: site))
	}

	/// The error for a call of a private method that names no type,
	/// outside of every class and role.
	@inline(never)
	func unqualifiedPrivateCall(of name: String, at position: Int) -> SyntaxError {
		return makeError(
			.custom(
				typeName: "X::Method::Private::Unqualified",
				fields: [SyntaxError.Field("method", .string(name))],
				message: "Calling private method '\(name)' must be fully qualified with the package containing "
					+ "that private method."),
			at: position)
	}

	/// Parses a method call by name after a dot, or what a dot and hidden
	/// space stand in front of; the cursor is on the dot at `start`.
	@inline(never)
	mutating func parseDotMethodCall(start: Int) throws -> PostfixOperation {
		lexer.advance()
		let isHidden = lexer.hidesWhitespace(at: lexer.position)
		let skipped = try lexer.skipWhitespace()
		if lexer.peekIdentifier() == nil {
			return try parseNamelessDotPostfix(start: start, isHidden: isHidden, skipped: skipped)
		}
		var suffix = try parseMethodCallSuffix(dotStart: start)
		if adverbFollows(at: lexer.position) {
			try parseAttachedPairArguments(into: &suffix)
		}
		try refuseQuestionArguments(suffix)
		return .methodCall(suffix)
	}

	/// Parses what follows a dot when no name does: brackets or a postfix
	/// operator after hidden space; anything else is an error. The cursor
	/// is past the dot and the space after it.
	/// - Parameters:
	///   - isHidden: Hidden space follows the dot.
	///   - skipped: Space of any kind follows the dot.
	@inline(never)
	mutating func parseNamelessDotPostfix(start: Int, isHidden: Bool, skipped: Bool) throws -> PostfixOperation {
		if isHidden, let operation = try parseDetachedPostfix(dotStart: start) {
			return operation
		}
		if skipped {
			// A dot with space after it and no name is how other
			// languages join two strings.
			throw makeError(
				.obsolete(old: ". to concatenate strings", replacement: "~", when: "in Raku"), at: start + 1)
		}
		throw makeError(.malformed(what: "postfix call"), at: start + 1)
	}

	/// Parses a postfix operation that starts with no dot: an argument
	/// list, a subscript, a postfix operator, or the marks that apply one
	/// of these to every element. The cursor is at `start`.
	/// - Returns: The operation, or nil when none starts there.
	@inline(never)
	mutating func parseBarePostfix(start: Int) throws -> PostfixOperation? {
		let next = lexer.peek()
		if next == ">" || next == "»", let hyper = try parseHyperPostfix() {
			return hyper
		}
		switch next {
		case "(":
			let arguments = try parseParenthesizedArguments()
			return .invocation(arguments, range: arguments.range)
		case "[":
			return try parseSubscript(start: start)
		case "{":
			return try parseBraceSubscript(start: start)
		case "«":
			return try parseGuillemetSubscript(start: start)
		case "<":
			return try parseAngleSubscript(start: start)
		case ":":
			// A pair directly after the term is no postfix: the expression
			// around the term decides what it is passed to.
			return nil
		case "!":
			// A name or a quoted string directly after the mark calls a
			// private method.
			if CharacterClass.isIdentifierStart(lexer.peek(1)) || lexer.peek(1) == "\"" || lexer.peek(1) == "'" {
				return try parsePrivateCall(start: start)
			}
		case "-" where lexer.peek(1) == ">":
			try refusePostfixArrow(at: start)
		default:
			break
		}

		if expressionStopper == .returnArrow, expressionStops(at: start) {
			// `-->` after a value in a signature: no decrement.
			return nil
		}
		if declaresPostcircumfixes, let call = try parseDeclaredPostcircumfix(start: start) {
			return call
		}
		if let match = operators.longestMatch(.postfix, in: lexer.scalars, at: start) {
			lexer.advance(match.length)
			return .symbol(match.entry, SourceRange(start, lexer.position))
		}
		return nil
	}

	/// Parses the name and the arguments of a method call; the cursor is on the name.
	///
	/// Arguments follow in parentheses directly after the name, or after a
	/// colon and then whitespace or the brace of a block, in which case
	/// they run to the next loose operator. A colon behind the parentheses
	/// adds to them, except where ``callEndsAtParentheses`` says that it
	/// belongs to something else.
	mutating func parseMethodCallSuffix(dotStart: Int) throws -> MethodCallSuffix {
		// On the stack while the arguments are parsed: the name is read
		// by a function of its own, and so is everything else that needs
		// locals.
		var suffix = try parseMethodName(dotStart: dotStart)
		if lexer.peek() == "(" {
			suffix.arguments = try parseParenthesizedArguments()
			if !callEndsAtParentheses, try colonArgumentsFollow() {
				try parseFurtherArguments(into: &suffix)
			}
		} else if try colonArgumentsFollow() {
			let expression = try parseExpression(tighterThan: .listPrefix, afterInfix: true)
			suffix.arguments = try argumentList(from: expression)
		}
		suffix.range = SourceRange(dotStart, lexer.position)
		return suffix
	}

	/// Reads the arguments written after a colon behind the parentheses
	/// of a method call, as in `.m(1): 2, 3`: they follow those in the
	/// parentheses. The cursor is where they start.
	@inline(never)
	mutating func parseFurtherArguments(into suffix: inout MethodCallSuffix) throws {
		let expression = try parseExpression(tighterThan: .listPrefix, afterInfix: true)
		suffix.arguments.arguments += try self.arguments(from: expression)
		suffix.arguments.range = suffix.arguments.range.union(expression.range)
	}

	/// True when a colon stands at the cursor that opens the arguments
	/// of a method call: one followed by whitespace or by the brace of a
	/// block. The cursor then moves to where the arguments start.
	///
	/// A brace may follow the colon at once: the list of arguments then
	/// starts with a block. No pair is written `:{`, and a hash that
	/// keeps its keys as objects only stands where a term does, which the
	/// place after the name of a method is not.
	@inline(never)
	mutating func colonArgumentsFollow() throws -> Bool {
		guard lexer.peek() == ":" && (CharacterClass.isWhitespace(lexer.peek(1)) || lexer.peek(1) == "{") else {
			return false
		}
		lexer.advance()
		try lexer.skipWhitespace()
		return true
	}

	/// The argument list an expression written after a colon makes.
	@inline(never)
	mutating func argumentList(from expression: Expr) throws -> ArgumentList {
		return ArgumentList(arguments: try self.arguments(from: expression), range: expression.range)
	}

	/// Parses the name of a method after a dot, with the type in front
	/// of it when one is written; the cursor is on the name and ends up
	/// where the arguments would start, past hidden whitespace when a
	/// parenthesis follows it.
	/// - Returns: The call without arguments; its range is not set yet.
	@inline(never)
	mutating func parseMethodName(dotStart: Int) throws -> MethodCallSuffix {
		let nameStart = lexer.position
		guard let word = lexer.peekIdentifier() else {
			throw makeError(.malformed(what: "postfix call"), at: nameStart)
		}
		var nameEnd = word.end
		// Words joined by `::` name a type and then the method: the method
		// is looked for in that type alone. Whether the type exists and
		// whether the invocant has anything to do with it is found out when
		// the call runs.
		var methodStart = nameStart
		var qualifierParts: [String] = []
		var qualifierEnd = nameStart
		while lexer.scalar(at: nameEnd) == ":" && lexer.scalar(at: nameEnd + 1) == ":" {
			guard let partEnd = lexer.identifierEnd(from: nameEnd + 2) else {
				throw makeError(.malformed(what: "postfix call"), at: nameEnd + 2)
			}
			qualifierParts.append(lexer.source.text(in: methodStart..<nameEnd))
			qualifierEnd = nameEnd
			methodStart = nameEnd + 2
			nameEnd = partEnd
		}
		var qualifier: TypeConstraint? = nil
		if !qualifierParts.isEmpty {
			qualifier = TypeConstraint(name: Name(parts: qualifierParts), range: SourceRange(nameStart, qualifierEnd))
		}
		lexer.position = nameEnd
		// `a:b<c>` is one long name, the same text a declaration of the
		// method gives it; the call looks for the method of exactly that name.
		if let extended = nameExtensionEnd(from: nameEnd) {
			nameEnd = extended
			lexer.position = nameEnd
		}
		let nameRange = SourceRange(methodStart, nameEnd)
		let name = lexer.source.text(in: methodStart..<nameEnd)

		let arguments = ArgumentList(arguments: [], range: SourceRange(nameEnd, nameEnd))
		if lexer.hidesWhitespace(at: lexer.position) {
			// Hidden whitespace may stand between the name and its arguments.
			var probe = lexer
			try probe.skipWhitespace()
			if probe.peek() == "(" {
				lexer.position = probe.position
			}
		}
		return MethodCallSuffix(
			name: name, nameRange: nameRange, arguments: arguments,
			range: SourceRange(dotStart, lexer.position), qualifier: qualifier)
	}

	/// Reads the pairs written with a colon after the method call of a
	/// `.=`, with space in front of them, as in `.= new :key<a> :value<b>`:
	/// each is one more argument passed by name. The cursor is just past
	/// the call and stays there when no such pair follows.
	mutating func parseAdverbArguments(into suffix: inout MethodCallSuffix) throws {
		while true {
			var probe = lexer
			guard try probe.skipWhitespace(), adverbFollows(at: probe.position) else {
				return
			}
			lexer.position = probe.position
			let pair = try parseColonPair()
			suffix.arguments.arguments.append(
				.named(NamedArgument(name: pair.key, nameRange: pair.keyRange, value: pair.value)))
			suffix.arguments.range = SourceRange(suffix.arguments.range.lowerBound, lexer.position)
			suffix.range = SourceRange(suffix.range.lowerBound, lexer.position)
		}
	}

	/// Parses what follows the `.=` of a declaration: the name of a method
	/// and its arguments. The method is called on the type the declaration
	/// names, and the result is what the declared thing starts with.
	/// - Parameters:
	///   - type: The type written in the declaration, if any.
	///   - defaultType: The name of the type a declaration without one has.
	///   - operatorStart: Where the `.=` starts; the cursor is just past it.
	/// - Returns: The call of the method on the type.
	mutating func parseTypeMethodInitializer(
		type: TypeConstraint?,
		defaultType: String,
		operatorStart: Int
	) throws -> Expr {
		try lexer.skipWhitespace()
		if lexer.peekIdentifier() == nil {
			throw notYetImplemented("The .= operator in front of anything but a method name", at: operatorStart)
		}
		var suffix = try parseMethodCallSuffix(dotStart: operatorStart)
		try parseAdverbArguments(into: &suffix)
		let invocant: Expr
		if let type {
			let kind: ExprKind
			if type.arguments != nil {
				kind = .parameterizedType(type)
			} else if type.definedness != nil {
				kind = .definiteType(type)
			} else {
				kind = .typeName(type.name)
			}
			invocant = Expr(kind: kind, range: type.range)
		} else {
			invocant = Expr(kind: .typeName(Name(defaultType)), range: SourceRange(operatorStart, operatorStart))
		}
		return initializingCall(suffix, on: invocant)
	}

	/// The call behind the `.=` of a declaration, by a plain name or by one
	/// with a type in front of it; the cursor is just past it.
	@inline(never)
	mutating func initializingCall(_ suffix: MethodCallSuffix, on invocant: Expr) -> Expr {
		var call = Parser.apply(.methodCall(suffix), to: invocant)
		call.range = SourceRange(invocant.range.lowerBound, lexer.position)
		return call
	}

	/// Parses a positional subscript; the cursor is on the opening bracket.
	/// - Parameter start: Where the subscript starts: at the bracket, or at the dot in front of it.
	mutating func parseSubscript(start: Int) throws -> PostfixOperation {
		let line = lexer.source.line(at: lexer.position)
		lexer.advance()
		try lexer.skipWhitespace()
		var index: Expr? = nil
		if lexer.peek() != "]" {
			let first = try parseExpression()
			index = first
			try lexer.skipWhitespace()
			if lexer.peek() == ";" {
				return try parseSubscriptDimensions(first: first, start: start, line: line)
			}
		}
		guard lexer.peek() == "]" else {
			throw makeError(.failGoal(dba: "subscript", goal: "']'", lineReal: line), at: lexer.position)
		}
		if let index, let obsolete = obsoleteNegativeSubscript(index) {
			throw obsolete
		}
		lexer.advance()
		return .subscripted(kind: .positional, index: index, range: SourceRange(start, lexer.position))
	}

	/// The error for a subscript that counts from the end with a negative
	/// literal, or nil when the index is not of that form.
	///
	/// A negative literal never names an element; counting from the end is
	/// written with a star. Two forms of the whole index are refused: the
	/// minus sign in front of an integer literal, and a range closed at its
	/// end (`..` only) whose right operand is such a literal. An index
	/// that only computes a negative number, one of several in a list, one
	/// in parentheses and one written with the typographic minus are left
	/// to fail when the program runs.
	/// - Parameter index: The whole index of the subscript; the cursor is on the closing bracket.
	@inline(never)
	func obsoleteNegativeSubscript(_ index: Expr) -> SyntaxError? {
		var end = index
		// A star on the left end makes the whole range a routine; the right end is still written out.
		if case .whateverCode(let code) = end.kind, code.parameterCount > 0 {
			end = code.body
		}
		if case .infix(let range, _, let right) = end.kind, range.symbol == ".." {
			end = right
		}
		guard case .prefix(let sign, let operand) = end.kind, sign.symbol == "-",
			case .integer(let literal) = operand.kind
		else {
			return nil
		}
		// The message shows the number, not the spelling: `-0x1F` reads as -31.
		let number = literal.value.map { String($0) } ?? literal.digits
		return makeError(
			.obsolete(
				old: "a negative -\(number) subscript to index from the end",
				replacement: "a function such as *-\(number)",
				when: "in Raku"),
			at: lexer.position)
	}

	/// Parses the rest of a positional subscript whose indices are cut by
	/// semicolons, one dimension for every level of nesting; the cursor is
	/// on the first semicolon.
	///
	/// The subscript is a node of its own
	/// (``PostfixOperation/dimensionSubscript(kind:dimensions:range:adverbs:)``)
	/// with every dimension as it was written: whether a dimension is one
	/// index or picks several elements is known only when the program
	/// runs. A semicolon with nothing after it adds no dimension, so one
	/// index followed by it is a plain subscript.
	/// - Parameters:
	///   - first: The index in front of the first semicolon.
	///   - start: Where the subscript starts.
	///   - line: The line of the opening bracket.
	@inline(never)
	mutating func parseSubscriptDimensions(first: Expr, start: Int, line: Int) throws -> PostfixOperation {
		var indices = [first]
		while lexer.peek() == ";" {
			lexer.advance()
			try lexer.skipWhitespace()
			if lexer.peek() == "]" {
				break
			}
			indices.append(try parseExpression())
			try lexer.skipWhitespace()
		}
		guard lexer.peek() == "]" else {
			throw makeError(.failGoal(dba: "subscript", goal: "']'", lineReal: line), at: lexer.position)
		}
		if indices.count == 1, let obsolete = obsoleteNegativeSubscript(first) {
			throw obsolete
		}
		lexer.advance()
		let range = SourceRange(start, lexer.position)
		if indices.count == 1 {
			return .subscripted(kind: .positional, index: first, range: range)
		}
		return .dimensionSubscript(kind: .positional, dimensions: indices, range: range)
	}

	/// Parses an associative subscript in braces; the cursor is on the opening brace.
	/// - Parameter start: Where the subscript starts.
	mutating func parseBraceSubscript(start: Int) throws -> PostfixOperation {
		let line = lexer.source.line(at: lexer.position)
		lexer.advance()
		try lexer.skipWhitespace()
		var index: Expr? = nil
		if let word = lexer.peekIdentifier(), word.text == "CATCH" || word.text == "CONTROL",
			CharacterClass.isWhitespace(lexer.scalar(at: word.end))
		{
			// The braces of a subscript open no scope, so a handler written
			// in them is one of the block around the subscript. It stands
			// in the tree as the only statement in parentheses, where a
			// handler has no value: the key is none.
			let handlerStart = lexer.position
			lexer.position = word.end
			let handler = try parseHandler(kind: word.text == "CATCH" ? .catch : .control, start: handlerStart)
			index = Expr(kind: .parentheses([handler]), range: handler.range)
			try lexer.skipWhitespace()
		} else if lexer.peek() != "}" {
			index = try parseExpression()
			try lexer.skipWhitespace()
			if lexer.peek() == ";", let first = index {
				return try parseBraceSubscriptDimensions(first: first, start: start, line: line)
			}
		}
		guard lexer.peek() == "}" else {
			throw makeError(.failGoal(dba: "subscript", goal: "'}'", lineReal: line), at: lexer.position)
		}
		lexer.advance()
		return .subscripted(kind: .associative, index: index, range: SourceRange(start, lexer.position))
	}

	/// Parses the rest of a subscript in braces whose keys are cut by
	/// semicolons, one key or list of keys for every level of nesting; the
	/// cursor is on the first semicolon.
	///
	/// The subscript is a node of its own, like the positional one, with
	/// every dimension as it was written. A semicolon with nothing after
	/// it adds no dimension, so one key followed by it is a plain
	/// subscript.
	/// - Parameters:
	///   - first: The key in front of the first semicolon.
	///   - start: Where the subscript starts.
	///   - line: The line of the opening brace.
	@inline(never)
	mutating func parseBraceSubscriptDimensions(first: Expr, start: Int, line: Int) throws -> PostfixOperation {
		var keys = [first]
		while lexer.peek() == ";" {
			lexer.advance()
			try lexer.skipWhitespace()
			if lexer.peek() == "}" {
				break
			}
			keys.append(try parseExpression())
			try lexer.skipWhitespace()
		}
		guard lexer.peek() == "}" else {
			throw makeError(.failGoal(dba: "subscript", goal: "'}'", lineReal: line), at: lexer.position)
		}
		lexer.advance()
		let range = SourceRange(start, lexer.position)
		if keys.count == 1 {
			return .subscripted(kind: .associative, index: first, range: range)
		}
		return .dimensionSubscript(kind: .associative, dimensions: keys, range: range)
	}

	/// Parses an associative subscript in angle brackets, whose keys are
	/// words taken as written; the cursor is on the opening bracket.
	///
	/// An angle bracket directly after a term always opens a subscript; what
	/// follows the bracket never makes it a comparison. Only when nothing
	/// closes it does the text behind it choose the complaint: a number, a
	/// variable or a colon there means a comparison that lacks its space,
	/// anything else an unfinished subscript.
	/// - Parameter start: Where the subscript starts.
	mutating func parseAngleSubscript(start: Int) throws -> PostfixOperation {
		let open = lexer.position
		if lexer.peek(1) == "<" {
			if !doubleAngleCloses(after: open + 2) {
				throw makeError(
					.quoteWordsMissingCloser(opener: "<<", closer: ">>", openerLine: lexer.source.line(at: open)),
					at: open + 2)
			}
			// The keys are words that interpolate.
			let keys = try parseInterpolatingWords().expression
			return .subscripted(kind: .associative, index: keys, range: SourceRange(start, lexer.position))
		}
		if !angleWordsClose(after: open + 1) {
			// The operator that was meant may carry equals signs: `<=`, `<==`.
			var operatorEnd = open + 1
			while lexer.scalar(at: operatorEnd) == "=" {
				operatorEnd += 1
			}
			var operand = operatorEnd
			while CharacterClass.isHorizontalWhitespace(lexer.scalar(at: operand)) {
				operand += 1
			}
			let next = lexer.scalar(at: operand)
			if CharacterClass.isDigit(next) || CharacterClass.isOne(next, of: "$@%&:") {
				let symbol = lexer.source.text(in: open..<operatorEnd)
				throw makeError(.adHoc(payload: "Whitespace required before \(symbol) operator"), at: operatorEnd)
			}
			throw makeError(
				.quoteWordsMissingCloser(opener: "<", closer: ">", openerLine: lexer.source.line(at: open)),
				at: open + 1)
		}
		let words = try scanAngleWords()
		let keys = Expr(kind: .wordList(WordList(words: words)), range: SourceRange(open, lexer.position))
		return .subscripted(kind: .associative, index: keys, range: SourceRange(start, lexer.position))
	}

	/// Parses an associative subscript in guillemets, whose keys are words
	/// that interpolate; the cursor is on the opening guillemet. One that
	/// nothing closes is an unfinished subscript, like the other bracket forms.
	/// - Parameter start: Where the subscript starts: at the guillemet, or at the dot in front of it.
	mutating func parseGuillemetSubscript(start: Int) throws -> PostfixOperation {
		let open = lexer.position
		var index = open + 1
		while index < lexer.source.count && lexer.scalar(at: index) != "»" {
			index += 1
		}
		if index >= lexer.source.count {
			throw makeError(
				.quoteWordsMissingCloser(opener: "«", closer: "»", openerLine: lexer.source.line(at: open)),
				at: open + 1)
		}
		let keys = try parseInterpolatingWords().expression
		return .subscripted(kind: .associative, index: keys, range: SourceRange(start, lexer.position))
	}

	/// True when the words in angle brackets whose text starts at `index`
	/// are closed somewhere in the source. Counts nested brackets and skips
	/// backslashed ones the way `scanAngleWords` does.
	func angleWordsClose(after index: Int) -> Bool {
		var index = index
		var depth = 1
		while index < lexer.source.count {
			let scalar = lexer.scalar(at: index)
			if scalar == "\\" && CharacterClass.isOne(lexer.scalar(at: index + 1), of: "\\<>") {
				index += 2
				continue
			}
			if scalar == ">" {
				depth -= 1
				if depth == 0 {
					return true
				}
			} else if scalar == "<" {
				depth += 1
			}
			index += 1
		}
		return false
	}

	/// True when a doubled closing angle bracket stands somewhere at or after `index`.
	func doubleAngleCloses(after index: Int) -> Bool {
		var index = index
		while index + 1 < lexer.source.count {
			if lexer.scalar(at: index) == ">" && lexer.scalar(at: index + 1) == ">" {
				return true
			}
			index += 1
		}
		return false
	}

	// MARK: Brackets and braces as terms

	/// Parses square brackets where a term is expected: an array composer;
	/// the cursor is on the opening bracket.
	mutating func parseArrayComposer() throws -> TermResult {
		let start = lexer.position
		if let reduction = try parseReduction() {
			return reduction
		}
		let line = lexer.source.line(at: start)
		lexer.advance()
		let outerBraces = bracesAreValues
		bracesAreValues = true
		let statements = semicolonList(try parseStatementList())
		bracesAreValues = outerBraces
		guard lexer.peek() == "]" else {
			throw makeError(.failGoal(dba: "array composer", goal: "']'", lineReal: line), at: lexer.position)
		}
		lexer.advance()
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .arrayComposer(statements), range: range))
	}

	/// What brackets or parentheses that are used as a term hold, when
	/// semicolons cut it into several statements: one statement that lists
	/// the statements, each in parentheses of its own.
	///
	/// Statements in such brackets are not run one after the other for the
	/// value of the last: every one of them is an element, so `[1, 2; 3, 4]`
	/// holds two lists and `(1; { … })` a number and a block. Written as a
	/// list of parenthesized statements that needs no node of its own. A
	/// statement that is not an expression (a condition, a loop) stays the
	/// statement it is inside its parentheses. An empty statement has no
	/// node and adds no element.
	/// - Parameter statements: The statements read between the brackets.
	/// - Returns: The statements unchanged when there are fewer than two.
	@inline(never)
	func semicolonList(_ statements: [Statement]) -> [Statement] {
		guard statements.count > 1, let first = statements.first, let last = statements.last,
			let comma = operators.entry(.infix, ",")
		else {
			return statements
		}
		let members = statements.map { Expr(kind: .parentheses([$0]), range: $0.range) }
		let range = SourceRange(first.range.lowerBound, last.range.upperBound)
		let reference = OperatorReference(entry: comma, range: SourceRange(first.range.upperBound, first.range.upperBound))
		let list = Expr(kind: .listInfix(reference, members), range: range)
		return [Statement(kind: .expression(list), range: range)]
	}

	/// Parses braces where a term is expected; the cursor is on the opening brace.
	mutating func parseBlockTerm() throws -> TermResult {
		let (block, facts) = try parseBlockWithFacts()
		return TermResult(expression: blockValue(block, facts: facts))
	}

	/// Builds the node for braces used as a value.
	///
	/// Braces are read as a block first; what they hold then decides whether
	/// they are a block or compose a hash.
	func blockValue(_ block: Block, facts: ScopeFacts) -> Expr {
		guard composesHash(block, facts: facts) else {
			return Expr(kind: .block(block), range: block.range)
		}
		var content: Expr? = nil
		if let statement = block.statements.first, case .expression(let expression) = statement.kind {
			content = expression
		}
		return Expr(kind: .hashComposer(HashComposer(content: content, scope: block.scope)), range: block.range)
	}

	/// True when braces compose a hash instead of being a block: they hold
	/// nothing at all, or one expression that is a pair or a hash variable,
	/// or a list that starts with one. Braces that declare something or use
	/// the topic are a block whatever else they hold, because only a block
	/// can own a declaration or be given a topic.
	func composesHash(_ block: Block, facts: ScopeFacts) -> Bool {
		guard let first = block.statements.first else {
			// A lone semicolon is an empty statement: it makes the braces a block.
			for index in block.range.lowerBound..<block.range.upperBound where lexer.scalar(at: index) == ";" {
				return false
			}
			return true
		}
		if facts.declares || facts.usesTopic {
			return false
		}
		if startsWithEmptyStatement(block) {
			// `{; :a }`: the braces are a block.
			return false
		}
		guard block.statements.count == 1, case .expression(let expression) = first.kind else {
			return false
		}
		var head = expression
		if case .listInfix(let reference, let members) = expression.kind, reference.canonicalSymbol == ",",
			let member = members.first
		{
			head = member
		}
		switch head.kind {
		case .pair:
			return true
		case .infix(let reference, _, _):
			return reference.canonicalSymbol == "=>"
		case .variable(let variable):
			return variable.sigil == .hash
		default:
			return false
		}
	}

	/// True when an empty statement stands in front of the first statement
	/// of a block: a semicolon directly after the opening brace, whitespace
	/// aside. The tree keeps no node for an empty statement.
	func startsWithEmptyStatement(_ block: Block) -> Bool {
		guard let first = block.statements.first else {
			return false
		}
		var index = block.range.lowerBound + 1
		while index < first.range.lowerBound, CharacterClass.isWhitespace(lexer.scalar(at: index)) {
			index += 1
		}
		return index < first.range.lowerBound && lexer.scalar(at: index) == ";"
	}

	/// Reports a block that is called where it stands although all it
	/// holds is one expression with a star among its operands, as in
	/// `{ * + 1 }()`: such an expression is a routine already, so the call
	/// would only hand that routine out.
	/// - Parameters:
	///   - term: The term in front of the postfixes.
	///   - postfixes: What is applied to the term, in source order.
	@inline(never)
	func refuseDoubleClosure(_ term: Expr, calledBy postfixes: [PostfixOperation]) throws {
		guard case .invocation? = postfixes.first, case .block(let block) = term.kind, block.statements.count == 1,
			block.statements[0].labels.isEmpty, case .expression(let expression) = block.statements[0].kind,
			case .whateverCode(let code) = expression.kind, code.parameterCount > 0, !startsWithEmptyStatement(block)
		else {
			return
		}
		let what = "double closure; WhateverCode is already a closure without curlies, "
			+ "so either remove the curlies or use valid parameter syntax instead of *"
		throw makeError(.malformed(what: what), at: term.range.upperBound)
	}

	// MARK: Declarations

	/// Parses a variable declaration; the cursor is just past the declarator.
	///
	/// The function is on the stack while the initializer of a variable
	/// and the body of a declared routine are parsed, so it only tells
	/// the forms apart; each is read by a function of its own that is
	/// never inlined. The helpers are `mutating` also where they change
	/// nothing, so that no copy of the parser is made for them.
	mutating func parseDeclaration(scope: DeclarationScope, start: Int) throws -> TermResult {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		let next = lexer.peek()
		if next == "(" {
			return try parseDeclarationList(scope: scope, type: nil, start: start)
		}
		if next == "\\" {
			return try parseTermDeclaration(scope: scope, type: nil, start: start)
		}
		var type: TypeConstraint? = nil
		if CharacterClass.isIdentifierStart(next) {
			if let declared = try parseDeclaratorKeyword(scope: scope, start: start) {
				return declared
			}
			if let typed = try parseTypedDeclaration(scope: scope, start: start, keywordEnd: keywordEnd, type: &type) {
				return typed
			}
		} else if next == ":" && lexer.matches("::?") {
			type = try parseDeclaredCompileTimeType()
		}
		return try parseVariableDeclaration(scope: scope, type: type, start: start, keywordEnd: keywordEnd)
	}

	/// Parses `::?CLASS` in the place of the type of a declared variable
	/// (`my ::?CLASS $x`). In a class with a name the type is that class,
	/// known here by its name; in a role it is the class the role is
	/// added to, known only then, and keeps the name as written.
	@inline(never)
	mutating func parseDeclaredCompileTimeType() throws -> TypeConstraint {
		var type = try parseCompileTimeType()
		if type.name.text == "::?CLASS", let context = classContexts.last, context.kind == .class, !context.name.text.hasPrefix("<") {
			type.name = context.name
		}
		return type
	}

	/// Parses what the keyword after a declarator declares: a routine, a
	/// package, a class, a constant and the like. The cursor is on the
	/// word after the declarator.
	/// - Returns: The declaration, or nil (with the cursor unmoved) when
	///   the word is none of these keywords.
	@inline(never)
	mutating func parseDeclaratorKeyword(scope: DeclarationScope, start: Int) throws -> TermResult? {
		guard let word = lexer.peekIdentifier(), isKeywordEnd(at: word.end) else {
			return nil
		}
		if scope == .state && Parser.stateRefusedDeclarators.contains(word.text) {
			// Only a variable keeps a value from one run to the next.
			throw makeError(stateScopeError(declaring: word.text), at: lexer.position)
		}
		switch word.text {
		case "enum":
			lexer.position = word.end
			return try parseEnumDeclaration(start: start, scope: scope)
		case "constant":
			lexer.position = word.end
			return try parseConstantDeclaration(scope: scope, type: nil, start: start)
		case "sub":
			lexer.position = word.end
			return try parseRoutineDeclaration(start: start, scope: scope, multiplicity: .single)
		case "multi":
			lexer.position = word.end
			return try parseMultiDeclaration(start: start, scope: scope)
		case "proto":
			lexer.position = word.end
			return try parseMultiDeclaration(start: start, scope: scope, multiplicity: .proto)
		case "only":
			lexer.position = word.end
			return try parseMultiDeclaration(start: start, scope: scope, multiplicity: .single)
		case "module", "package":
			lexer.position = word.end
			return try parsePackageDeclaration(
				keyword: word.text == "module" ? .module : .package, start: start, scope: scope)
		case "class":
			lexer.position = word.end
			return try parseClassDeclaration(start: start, scope: scope)
		case "grammar":
			lexer.position = word.end
			return try parseClassDeclaration(start: start, scope: scope, isGrammar: true)
		case "role":
			lexer.position = word.end
			return try parseRoleDeclaration(start: start, scope: scope)
		case "subset":
			lexer.position = word.end
			return try parseSubsetDeclaration(start: start, scope: scope)
		case "regex", "token", "rule":
			lexer.position = word.end
			return try parseRegexDeclaration(keyword: word.text, start: start, scope: scope)
		case "method", "submethod":
			lexer.position = word.end
			return try parseMethodDeclaration(
				start: start, keyword: word.text == "method" ? .method : .submethod, scope: scope,
				multiplicity: .single)
		default:
			// A word a module added declares the way `class` does.
			if let declarator = addedDeclarator(word) {
				lexer.position = word.end
				return try parseClassDeclaration(start: start, scope: scope, declarator: declarator)
			}
			return nil
		}
	}

	/// Reads the type after a declarator and, where the type is followed
	/// by a list of variables, a name without a sigil, `constant` or
	/// `sub`, the declaration that takes it. The cursor is on the word
	/// after the declarator, which is no keyword.
	///
	/// A name that stands for a type is the type of what is declared; any
	/// other word starts a declaration of another kind.
	/// - Parameters:
	///   - keywordEnd: The offset just past the declarator.
	///   - type: Set to the type that was read.
	/// - Returns: The declaration, or nil, with the cursor just past the
	///   type, when a variable has to follow.
	@inline(never)
	mutating func parseTypedDeclaration(
		scope: DeclarationScope,
		start: Int,
		keywordEnd: Int,
		type: inout TypeConstraint?
	) throws -> TermResult? {
		try requireDeclarableType(scope: scope, keywordEnd: keywordEnd)
		type = try parseTypeConstraint()
		let next = lexer.peek()
		if CharacterClass.isIdentifierStart(next), let refusal = secondTypeConstraintError(asParameter: false) {
			throw refusal
		}
		if next == "(" {
			return try parseDeclarationList(scope: scope, type: type, start: start)
		}
		if next == "\\" {
			return try parseTermDeclaration(scope: scope, type: type, start: start)
		}
		guard let word = lexer.peekIdentifier(), Parser.typedDeclarators.contains(word.text), isKeywordEnd(at: word.end)
		else {
			return nil
		}
		if scope == .state {
			throw makeError(stateScopeError(declaring: word.text), at: lexer.position)
		}
		lexer.position = word.end
		if word.text == "constant" {
			return try parseConstantDeclaration(scope: scope, type: type, start: start)
		}
		if word.text == "subset" {
			// `my Str subset S`: the type is the one the subset narrows.
			return try parseSubsetDeclaration(start: start, scope: scope, typeInFront: type)
		}
		if word.text == "enum" {
			// `my Str enum E …`: the type is that of the values.
			return try parseEnumDeclaration(start: start, scope: scope, typeInFront: type)
		}
		// `our Int sub f { … }`: the type is that of what the routine returns.
		return try parseRoutineDeclaration(start: start, scope: scope, multiplicity: .single, returnType: type)
	}

	/// The keywords that may follow the type written after a declarator
	/// and take that type for what they declare.
	static let typedDeclarators: Set<String> = ["constant", "sub", "subset", "enum"]

	/// Refuses a word after a declarator that is no type; the cursor is
	/// on the word and is not moved.
	/// - Parameter keywordEnd: The offset just past the declarator.
	@inline(never)
	mutating func requireDeclarableType(scope: DeclarationScope, keywordEnd: Int) throws {
		guard let (typeName, typeNameEnd) = peekQualifiedName() else {
			throw makeError(.malformed(what: scope.rawValue), at: keywordEnd)
		}
		guard isTypeName(typeName) else {
			if let keyword = declaredPackageKeywords[typeName.text], declaresAfterType(from: typeNameEnd) {
				// A module or a package in the place of the type of a variable.
				let kind = keyword == .module ? "Module" : "Package"
				throw makeError(
					.custom(
						typeName: "X::Syntax::Variable::BadType",
						fields: [SyntaxError.Field("type", .type(typeName.text))],
						message: SyntaxError.Kind.wrapped(
							"\(kind) '\(typeName.text)' is insufficiently type-like to qualify a variable. "
								+ "Did you mean 'class'?")),
					at: typeNameEnd)
			}
			// `unit` and `augment` stand in front of a declaration, never
			// behind its declarator; there they are read as a type.
			let isMisplacedKeyword = (typeName.text == "unit" || typeName.text == "augment")
				&& CharacterClass.isWhitespace(lexer.scalar(at: typeNameEnd))
			if isMisplacedKeyword || declaresAfterType(from: typeNameEnd) {
				// A declaration with a type that nothing declares.
				sorrows.append(
					makeError(.undeclared(what: "Type", symbol: typeName.text), at: typeNameEnd))
				throw makeError(.malformed(what: scope.rawValue), at: keywordEnd)
			}
			if let refusal = sigillessDeclarationError(scope: scope) {
				throw refusal
			}
			throw notYetImplemented("Declarations of this form", at: lexer.position)
		}
	}

	/// The error for a plain word where a declarator, with or without a
	/// type, expects what it declares, as in `my a = 10` and `my Int a`:
	/// a name without a sigil needs a backslash in front of it. The
	/// cursor is on the word and is not moved.
	/// - Returns: Nil when what follows the word could still make another
	///   declaration of it.
	@inline(never)
	func sigillessDeclarationError(scope: DeclarationScope) -> SyntaxError? {
		guard let word = lexer.peekIdentifier() else {
			return nil
		}
		var probe = lexer
		probe.position = word.end
		guard (try? probe.skipWhitespace()) != nil,
			probe.isAtEnd || CharacterClass.isOne(probe.peek(), of: ";=)}") || probe.matches(":=")
		else {
			return nil
		}
		let what = "\(scope.rawValue) (did you mean to declare a sigilless \\\(word.text) or $\(word.text)?)"
		return makeError(.malformed(what: what), at: word.end)
	}

	/// What stands in front of the initializer of a declared variable.
	struct DeclaredVariableHead {
		var variable: Variable
		var type: TypeConstraint?
		var traits: VariableTraits
		var export: ExportTrait?
		/// The type comes from a pragma, not from the declaration.
		var isImplicit: Bool
	}

	/// What the place of the variable in a declaration turned out to hold.
	indirect enum VariableHeadResult {
		/// A variable with a name, read up to its initializer.
		case named(DeclaredVariableHead)
		/// A declaration that is complete: a variable without a name, or
		/// the variable of a package, which is only named.
		case complete(TermResult)
	}

	/// Parses the variable of a declaration, its initializer included;
	/// the cursor is where the variable starts, past the type if one is
	/// written.
	///
	/// Only the initializer is parsed with this function on the stack.
	/// - Parameter keywordEnd: The offset just past the declarator.
	@inline(never)
	mutating func parseVariableDeclaration(
		scope: DeclarationScope,
		type: TypeConstraint?,
		start: Int,
		keywordEnd: Int
	) throws -> TermResult {
		var scope = scope
		if scope == .state, !classContexts.isEmpty, Sigil(scalar: lexer.peek()) != nil, lexer.peek(1) == ".",
			CharacterClass.isIdentifierStart(lexer.peek(2))
		{
			// `state $.x` in a class: the variable behind a method of the
			// class. The body of a class runs once, so what it keeps
			// from one run to the next is what `my` declares.
			scope = .my
		}
		let head: DeclaredVariableHead
		switch try parseDeclaredVariableHead(scope: scope, type: type, start: start, keywordEnd: keywordEnd) {
		case .complete(let term):
			return term
		case .named(let named):
			head = named
		}
		try refuseDynamicPostdeclaration(head.variable)
		// Declared before the initializer is read: the rest of the statement
		// already refers to the new variable. The variable of a package,
		// as in `my Int $C::x`, is no name of the scope: every use of it
		// names the package, so nothing is declared here.
		if !head.variable.isQualified {
			try declare(.variable(scope: scope, variable: head.variable))
		}
		let initializer = try parseInitializer(
			sigil: head.variable.sigil, of: [head.variable.text], type: head.type, variable: head.variable)
		return try finishVariableDeclaration(head, initializer: initializer, scope: scope, start: start)
	}

	/// Builds the node of a variable declaration once its initializer has
	/// been read; the cursor is just past the declaration.
	@inline(never)
	mutating func finishVariableDeclaration(
		_ head: DeclaredVariableHead,
		initializer: Initializer?,
		scope: DeclarationScope,
		start: Int
	) throws -> TermResult {
		let variable = head.variable
		// A condition written with `where` stands in for the value the
		// declaration would have to give: the variable is taken as it is,
		// and the first assignment is held to the type and the condition.
		if initializer == nil && head.traits.defaultValue == nil && head.traits.constraint == nil {
			try requireInitializer(
				for: head.type, sigil: variable.sigil, isImplicit: head.isImplicit, at: variable.range.lowerBound)
		}
		let declaration = VariableDeclaration(
			scope: scope, type: head.type, variable: variable, initializer: initializer, export: head.export,
			traits: head.traits)
		let range = SourceRange(start, lexer.position)
		return TermResult(
			expression: Expr(kind: .declaration(declaration), range: range),
			isItemTarget: variable.sigil == .scalar,
			acceptsPostfix: initializer == nil)
	}

	/// Parses the variable of a declaration and what stands between it
	/// and its initializer: a shape, the type of the keys, the traits.
	/// The cursor is where the variable starts.
	/// - Parameter keywordEnd: The offset just past the declarator.
	@inline(never)
	mutating func parseDeclaredVariableHead(
		scope: DeclarationScope,
		type declaredType: TypeConstraint?,
		start: Int,
		keywordEnd: Int
	) throws -> VariableHeadResult {
		var type = declaredType
		let next = lexer.peek()
		guard Sigil(scalar: next) != nil else {
			if let refusal = sigillessDeclarationError(scope: scope) {
				throw refusal
			}
			throw makeError(.malformed(what: scope.rawValue), at: keywordEnd)
		}
		var scanned = lexer.scanVariable()
		if scanned == nil, let sigil = Sigil(scalar: next) {
			// `my $::<name>`: a variable whose name is written as a key.
			scanned = try parseRootDeclaredVariable(sigil: sigil)
		}
		guard var variable = scanned else {
			// A brace directly after the sigil of a hash gives the type of
			// the keys of a hash without a name.
			if let sigil = Sigil(scalar: next), sigil != .code,
				endsAnonymousVariable(at: lexer.position + 1) || (sigil == .hash && lexer.peek(1) == "{")
					|| (sigil == .array && lexer.peek(1) == "[")
			{
				return .complete(try parseAnonymousDeclaration(scope: scope, type: type, sigil: sigil, start: start))
			}
			if let error = numericVariableError(what: "variable") {
				throw error
			}
			let mark = lexer.peek(1)
			if CharacterClass.isWord(mark) && !CharacterClass.isIdentifierStart(mark) {
				// A combining mark with no letter in front of it starts no name.
				throw makeError(.malformed(what: scope.rawValue), at: keywordEnd)
			}
			throw notYetImplemented("Special variables in declarations", at: lexer.position)
		}
		try takeNamePairs(of: &variable)
		if computedNamePartFollows(at: lexer.position) {
			throw indirectDeclarationError(at: variable.range.lowerBound)
		}
		if variable.twigil == nil, variable.name.hasPrefix("MY::"), Name.split(variable.name).count == 2 {
			// `my $MY::x` names the scope the declaration stands in: it
			// declares `$x`.
			variable.name = String(variable.name.dropFirst(4))
		}
		if lexer.peek() == ":" && lexer.peek(1) == ":"
			&& !(CharacterClass.isIdentifierStart(lexer.peek(2)) || CharacterClass.isOne(lexer.peek(2), of: "(<{«"))
		{
			return .complete(try parseColonEndedDeclaration(scope: scope, type: type, sigil: variable.sigil, start: start))
		}
		if variable.twigil == .dynamic, variable.isQualified {
			try refuseDynamicPackage(variable)
		}
		if scope == .our {
			// The body of a role has no package for the variable.
			try checkPackageScope(scope, declaring: "variable", at: variable.range.lowerBound)
		}
		if variable.isQualified && type == nil && scope != .state {
			// The variable of a package has one container whoever names
			// it and exists from its first use on: a declarator adds
			// nothing to it. The term is the variable itself, and what
			// follows assigns to it like to any other variable.
			var reference = try variableReference(variable)
			reference.range = SourceRange(start, lexer.position)
			return .complete(TermResult(expression: reference, isItemTarget: variable.sigil == .scalar))
		}
		if scope == .my, let named = try operatorVariable(variable, addsOperator: true) {
			variable = named
		}
		var hasClassAccessor = false
		if variable.twigil == .accessor, scope != .state, !variable.isQualified {
			hasClassAccessor = try takeClassAccessor(of: &variable, scope: scope)
		} else if variable.twigil == .attribute {
			// An attribute belongs to an object and is declared with `has`.
			let written = "\(scope.rawValue) \(variable.text)"
			throw makeError(
				.custom(
					typeName: "X::Syntax::Variable::Twigil",
					fields: [
						SyntaxError.Field("twigil", .string("!")),
						SyntaxError.Field("name", .string(variable.text)),
						SyntaxError.Field("what", .string("variable")),
						SyntaxError.Field("scope", .string(scope.rawValue)),
						SyntaxError.Field("additional", .string("")),
					],
					message: "Cannot use a '!' twigil on a '\(written)' variable."),
				at: variable.range.lowerBound)
		}
		try requireSupported(variable, as: .declaration)
		var keyType: TypeConstraint? = nil
		let shape = try parseDeclaredShape(sigil: variable.sigil)
		if shape == nil, CharacterClass.isOne(lexer.peek(), of: "[{(<") {
			// Brackets directly after the name give the variable a shape or a
			// signature; they are no subscript.
			keyType = try parseKeyType(of: variable)
		}

		// The traits stand between the name and the initializer. One of
		// them may give the type, so the pragma is asked after them.
		let (export, writtenTraits) = try parseVariableTraits(
			sigil: variable.sigil, variableStart: variable.range.lowerBound, type: &type)
		let isImplicit = applyVariablesPragma(to: &type, sigil: variable.sigil, at: variable.range.lowerBound)
		var traits = writtenTraits
		traits.keyType = keyType
		if let shape {
			traits.shape = shape
		}
		if hasClassAccessor {
			traits.hasClassAccessor = true
		}
		if dynamicScope != .none, !refusedDynamicTrait, dynamicScope.covers(variable.text) {
			// The pragma says for the variable what `is dynamic` would.
			traits.isDynamic = true
		}
		if let export, scope != .our {
			let message = "Can't apply trait 'is export' on a \(scope.rawValue) scoped variable. "
				+ "Only our scoped variables are supported."
			throw makeError(
				.custom(
					typeName: "X::Comp::Trait::Scope",
					fields: [
						SyntaxError.Field("type", .string("is")),
						SyntaxError.Field("subtype", .string("export")),
						SyntaxError.Field("declaring", .string("variable")),
						SyntaxError.Field("scope", .string(scope.rawValue)),
						SyntaxError.Field("supported", .string("our")),
					],
					message: message),
				at: export.range.upperBound)
		}
		return .named(
			DeclaredVariableHead(variable: variable, type: type, traits: traits, export: export, isImplicit: isImplicit))
	}

	/// Takes the dot off a variable declared with `my` or `our` and a
	/// dot after its sigil, as in `my $.count`: what is declared is a
	/// variable no plain name reaches (``Variable/classVariable``), and
	/// the class around the declaration gets a method of the name written.
	/// - Returns: True when a class or a role stands around the
	///   declaration. Anywhere else nothing could have the method, which
	///   is worth a warning, and the variable is declared all the same.
	/// - Throws: An error when the class has a method of that name
	///   already, and for `our` in a role, whose body has no package.
	@inline(never)
	mutating func takeClassAccessor(of variable: inout Variable, scope: DeclarationScope) throws -> Bool {
		let start = variable.range.lowerBound
		let written = variable.name
		// The variable has a name of its own: the plain name after the
		// sigil stays free for another variable and does not reach this one.
		variable = variable.classVariable
		guard classContexts.isEmpty else {
			try checkPackageScope(scope, declaring: "variable", at: start)
			// The method is one of the class like any written out: a
			// second one of its name is refused where it is declared.
			try noteMember(written, kind: "method", multiplicity: .single, at: start)
			classContexts[classContexts.count - 1].classVariables.insert(variable.sigil.rawValue + written)
			return true
		}
		var place = "mainline"
		for facts in scopeFacts.reversed() {
			if case .package(let owner)? = facts.kind {
				place = declaredPackageKeywords[owner.text]?.rawValue ?? "package"
				break
			}
		}
		worries.append(
			makeError(.adHoc(payload: "Useless generation of accessor method in \(place)"), at: variable.range.lowerBound))
		return false
	}

	/// Parses the square brackets directly after the name of a declared
	/// array, as in `my @a[2; 3]`: its shape. The cursor is just past the
	/// name.
	///
	/// The brackets touch the name, or whitespace hidden with a backslash
	/// stands between the two (`my @a\ [7]`). A dot in front of the bracket
	/// (`my @a.[2]`, also after hidden whitespace) makes it a subscript on
	/// the new variable, which is not read here. The dimensions are
	/// expressions cut by semicolons; a semicolon with nothing after it
	/// adds none. They are read before the variable is declared, so its
	/// name in them is that of a variable around.
	/// - Parameter sigil: The sigil of the variable being declared; only an array takes a shape.
	/// - Returns: The shape, with the cursor just past the closing bracket;
	///   nil (with the cursor unmoved) when no shape is written.
	@inline(never)
	mutating func parseDeclaredShape(sigil: Sigil) throws -> ShapeDeclaration? {
		guard sigil == .array else {
			return nil
		}
		var probe = lexer
		try probe.skipHiddenWhitespace()
		guard probe.peek() == "[" else {
			return nil
		}
		let open = probe.position
		lexer.position = open
		let line = lexer.source.line(at: open)
		lexer.advance()
		try lexer.skipWhitespace()
		var dimensions: [Expr] = []
		while lexer.peek() != "]" && !lexer.isAtEnd {
			dimensions.append(try parseExpression())
			try lexer.skipWhitespace()
			guard lexer.peek() == ";" else {
				break
			}
			lexer.advance()
			try lexer.skipWhitespace()
		}
		guard lexer.peek() == "]" else {
			throw makeError(.failGoal(dba: "shape definition", goal: "']'", lineReal: line), at: lexer.position)
		}
		lexer.advance()
		if lexer.peek() == "[" {
			throw notYetImplemented("More than one shape on a variable", at: lexer.position)
		}
		return ShapeDeclaration(dimensions: dimensions, range: SourceRange(open, lexer.position))
	}

	/// Parses the type in braces directly after the name of a declared
	/// hash, as in `my %h{Any}`: the type of its keys. The cursor is on the
	/// bracket after the name. Every other shape is not handled.
	@inline(never)
	mutating func parseKeyType(of variable: Variable) throws -> TypeConstraint {
		guard variable.sigil == .hash, lexer.peek() == "{" else {
			throw notYetImplemented("Shapes and signatures in variable declarations", at: lexer.position)
		}
		return try parseHashKeyShape()
	}

	/// Parses the braces that give a declared hash the type of its keys,
	/// as in `my %h{Any}` and `my %{Any}`; the cursor is on the opening
	/// brace, which stands directly after the name or the sigil.
	///
	/// The braces hold one type, whole: with its arguments, with `:D` or
	/// `:U`, and with the type it coerces from. Space, comments and line
	/// ends may stand around it. Anything else in the braces is an error:
	/// they are no block and no subscript here.
	@inline(never)
	mutating func parseHashKeyShape() throws -> TypeConstraint {
		let open = lexer.position
		let line = lexer.source.line(at: open)
		lexer.advance()
		try lexer.skipWhitespace()
		if lexer.isAtEnd {
			throw makeError(.failGoal(dba: "shape definition", goal: "'}'", lineReal: line), at: lexer.position)
		}
		if lexer.peek() == "}" {
			throw makeError(.adHoc(payload: "Invalid hash shape; type expected"), at: lexer.position + 1)
		}
		let contentStart = lexer.position
		guard let (name, nameEnd) = peekQualifiedName() else {
			// A literal, a variable, any other expression: no type.
			throw makeError(.adHoc(payload: "Invalid hash shape; type expected"), at: contentStart)
		}
		guard isTypeName(name) else {
			throw makeError(.undeclared(what: "Type", symbol: name.text), at: nameEnd)
		}
		guard let type = try parseTypeConstraint() else {
			throw makeError(.adHoc(payload: "Invalid hash shape; type expected"), at: contentStart)
		}
		try lexer.skipWhitespace()
		if lexer.isAtEnd {
			throw makeError(.failGoal(dba: "shape definition", goal: "'}'", lineReal: line), at: lexer.position)
		}
		guard lexer.peek() == "}" else {
			// More than one type: a list, a junction of types, a condition.
			throw notYetImplemented("Shapes and signatures in variable declarations", at: open)
		}
		lexer.advance()
		return type
	}

	/// The error for `state` in front of something that is no variable.
	func stateScopeError(declaring word: String) -> SyntaxError.Kind {
		return .custom(
			typeName: "X::Declaration::Scope",
			fields: [
				SyntaxError.Field("scope", .string("state")),
				SyntaxError.Field("declaration", .string(word)),
			],
			message: "Cannot use 'state' with \(word) declaration")
	}

	/// True when what follows a word after a declarator shows that the
	/// word was meant as a type: space, then a variable, a list of
	/// variables, a name after a backslash or the word `constant`.
	/// - Parameter end: The offset just past the word.
	func declaresAfterType(from end: Int) -> Bool {
		var index = end
		if lexer.scalar(at: index) == ":", let smileyEnd = lexer.identifierEnd(from: index + 1) {
			index = smileyEnd
		}
		guard CharacterClass.isWhitespace(lexer.scalar(at: index)) else {
			return false
		}
		var probe = lexer
		probe.position = index
		guard (try? probe.skipWhitespace()) != nil else {
			return false
		}
		let next = probe.peek()
		if Sigil(scalar: next) != nil || next == "(" || next == "\\" {
			return true
		}
		return probe.peekIdentifier()?.text == "constant"
	}

	/// Whether `use variables` also reaches a scalar declared without a
	/// type, which then counts as declared with `Any`. This is the one
	/// place that decides it.
	static let pragmaCoversUntypedVariables = true

	/// Gives the type of a declared variable what `use variables` says,
	/// when the type is written without `:D`, `:U` or `:_`.
	/// - Parameters:
	///   - type: The type as written; changed in place.
	///   - sigil: The sigil of the variable.
	///   - position: Where the variable starts; a type that is made up stands there.
	/// - Returns: True when the pragma changed the type.
	func applyVariablesPragma(to type: inout TypeConstraint?, sigil: Sigil, at position: Int) -> Bool {
		guard let wanted = environment.defaultDefinedness(of: .variables), wanted != .any else {
			return false
		}
		if var written = type {
			guard written.definedness == nil, written.native == nil else {
				return false
			}
			written.definedness = wanted
			type = written
			return true
		}
		guard Parser.pragmaCoversUntypedVariables, sigil == .scalar else {
			return false
		}
		type = TypeConstraint(name: Name("Any"), definedness: wanted, range: SourceRange(position, position))
		return true
	}

	/// Reports a scalar variable that has to hold a defined value and is
	/// declared without one.
	/// - Parameters:
	///   - type: The type of the variable, with what a pragma added.
	///   - sigil: The sigil of the variable; an array or a hash starts out empty and needs nothing.
	///   - isImplicit: The `:D` comes from a pragma.
	///   - position: Where the variable starts.
	func requireInitializer(for type: TypeConstraint?, sigil: Sigil, isImplicit: Bool, at position: Int) throws {
		guard sigil == .scalar, let type, type.definedness == .defined else {
			return
		}
		if let source = type.coercionSource, source.definedness != .defined,
			source.name.text == "Any" || source.name.text == "Mu" || source.name == type.name
		{
			// The variable starts out with the type object of the
			// target, which a source that takes it lets in as it is:
			// only what is coerced has to be defined. A source of another
			// kind (`Int:D(Str)`) leaves the variable nothing to hold.
			return
		}
		let implicit = isImplicit ? ":D by pragma" : ""
		let note = isImplicit ? " (implicit \(implicit))" : ""
		throw makeError(
			.custom(
				typeName: "X::Syntax::Variable::MissingInitializer",
				fields: [
					SyntaxError.Field("type", .string(type.text)),
					SyntaxError.Field("what", .string("variable")),
					SyntaxError.Field("implicit", .string(implicit)),
					SyntaxError.Field("maybe", .undefined),
				],
				message: "Variable definition of type \(type.text)\(note) needs to be given an initializer"),
			at: position)
	}

	/// The names after `is` that say something about a variable; any other
	/// name written in small letters is no trait at all.
	static let variableTraitNames = Set(LanguageTraits.of(.variable).listedWords.filter(LanguageTraits.of(.variable).knows))

	/// The moments after `will` that are not handled.
	static let unsupportedVariablePhases: Set<VariablePhase> = [.`init`, .post, .end]

	/// The error for a trait of a variable that does not exist.
	func unknownVariableTrait(_ type: String, _ subtype: String) -> SyntaxError.Kind {
		return .custom(
			typeName: "X::Comp::Trait::Unknown",
			fields: [
				SyntaxError.Field("type", .string(type)),
				SyntaxError.Field("subtype", .string(subtype)),
				SyntaxError.Field("declaring", .string(" variable")),
			],
			message: "Can't use unknown trait '\(type)' -> '\(subtype)' in  variable declaration.")
	}

	/// Parses the traits after the name of a declared variable; the cursor
	/// is just past the name and ends up past the last trait.
	///
	/// `is export`, `is default(…)` and `will` with a block are handled.
	/// - Parameters:
	///   - sigil: The sigil of the variable.
	///   - variableStart: Where the variable starts; errors about a trait point there.
	mutating func parseVariableTraits(
		sigil: Sigil,
		variableStart: Int,
		type: inout TypeConstraint?
	) throws -> (export: ExportTrait?, traits: VariableTraits) {
		var export: ExportTrait? = nil
		var traits = VariableTraits()
		refusedDynamicTrait = false
		while true {
			var probe = lexer
			try probe.skipWhitespace()
			guard let word = probe.peekIdentifier(), Parser.traitKeywords.contains(word.text),
				isKeywordEnd(at: word.end)
			else {
				break
			}
			let traitStart = probe.position
			probe.position = word.end
			try probe.skipWhitespace()
			if word.text == "of" {
				lexer.position = probe.position
				try parseVariableOfType(into: &type, variableStart: variableStart)
				continue
			}
			if word.text == "where" {
				// The condition comes after every other trait; only the
				// initializer may follow it.
				lexer.position = probe.position
				if isAtListEnd() {
					throw makeError(.malformed(what: "trait"), at: traitStart)
				}
				traits.constraint = try parseWhereClause(tighterThan: .itemAssignment)
				break
			}
			if word.text == "will" {
				guard let phaseWord = probe.peekIdentifier() else {
					throw makeError(.missing(what: "block"), at: word.end)
				}
				lexer.position = phaseWord.end
				let keywordRange = SourceRange(traitStart, phaseWord.end)
				guard let phase = VariablePhase(rawValue: phaseWord.text) else {
					if phaseWord.text == "compose" || phaseWord.text == "final" {
						throw notYetImplemented("Variable trait 'will \(phaseWord.text) {...}'", at: variableStart)
					}
					throw makeError(unknownVariableTrait("will", phaseWord.text), at: variableStart)
				}
				if Parser.unsupportedVariablePhases.contains(phase) {
					throw notYetImplemented("Variable trait 'will \(phase.rawValue) {...}'", at: variableStart)
				}
				let block = try parseVariablePhaserBlock(after: phaseWord.end)
				if phase == .begin || phase == .check {
					try runVariablePhaser(
						block, sigil: sigil, keyword: phase == .begin ? .begin : .check, keywordRange: keywordRange)
				} else {
					// The block is a phaser of the scope the declaration
					// stands in, which is the innermost open one again.
					if let blockPhase = phase.blockPhase {
						scopeFacts[scopeFacts.count - 1].phases.formUnion(BlockPhaseSet(blockPhase))
					}
					traits.phasers.append(VariablePhaser(phase: phase, block: block, keywordRange: keywordRange))
				}
				continue
			}
			guard word.text == "is", let written = probe.peekIdentifier() else {
				throw notYetImplemented("Traits on variables", at: traitStart)
			}
			let after = lexer.scalar(at: written.end)
			if written.text == "default" && traits.defaultValue != nil && !CharacterClass.isOne(after, of: ":<[") {
				// The later default is the one that counts.
				worries.append(makeError(.adHoc(payload: "Duplicate 'is default' trait"), at: traitStart))
			}
			if written.text == "export" && !CharacterClass.isOne(after, of: ":<[") {
				lexer.position = written.end
				export = try parseExportTrait(traitStart: traitStart, adding: export)
			} else if written.text == "default" && after == "(" {
				// The value is an expression like any other; it sees what
				// is declared around the variable, not the variable itself.
				lexer.position = written.end
				traits.defaultValue = try parseParenthesizedTerm().expression
			} else if written.text == "default" && !CharacterClass.isOne(after, of: ":<[") {
				// Without a value in parentheses the trait is given like
				// a flag: the default is the true value.
				lexer.position = written.end
				traits.defaultValue = Expr(
					kind: .termName(Name("True")), range: SourceRange(probe.position, written.end))
			} else if written.text == "dynamic" && !CharacterClass.isOne(after, of: ":<[(") {
				lexer.position = written.end
				traits.isDynamic = true
			} else if written.text == "dynamic" && after == "(" {
				lexer.position = written.end
				traits.isDynamic = try parseDynamicTraitValue()
				refusedDynamicTrait = !traits.isDynamic
			} else if sigil == .array || sigil == .hash, let type = try parseContainerType(at: probe.position) {
				try setContainerType(type, in: &traits, at: variableStart)
			} else if declaresTraitModifiers, !Parser.variableTraitNames.contains(written.text),
				environment.classify(Name(written.text)) != .type || typeTraitTakesValue(at: probe.position)
			{
				// A trait of the program's own: the routine the program
				// declared for such traits is asked about it. A type as
				// the word is one only with a value in parentheses; alone
				// it is the type the variable is an object of.
				lexer.position = traitStart
				guard let custom = try parseCustomTrait(traitStart: traitStart) else {
					throw notYetImplemented("Traits on variables", at: traitStart)
				}
				traits.customTraits.append(custom)
			} else if let first = written.text.unicodeScalars.first, first.properties.isLowercase,
				!Parser.variableTraitNames.contains(written.text), environment.classify(Name(written.text)) != .type
			{
				throw makeError(unknownVariableTrait("is", written.text), at: variableStart)
			} else {
				throw notYetImplemented("Traits on variables", at: traitStart)
			}
		}
		return (export, traits)
	}

	/// Parses the value in parentheses after `is dynamic`, as in
	/// `is dynamic(0)`; the cursor is on the opening parenthesis.
	///
	/// The value says whether the variable is dynamic and has to be
	/// known here: a number, a quoted text, `True` or `False` written
	/// out.
	/// - Returns: The truth of the value.
	@inline(never)
	mutating func parseDynamicTraitValue() throws -> Bool {
		let start = lexer.position
		var value = try parseParenthesizedTerm().expression
		if case .parentheses(let statements) = value.kind, statements.count == 1,
			case .expression(let inner) = statements[0].kind
		{
			value = inner
		}
		switch value.kind {
		case .integer(let literal):
			return literal.digits.unicodeScalars.contains { $0 != "0" && $0 != "_" }
		case .string(let text):
			return !text.isEmpty
		case .termName(let name) where name.text == "True" || name.text == "False":
			return name.text == "True"
		default:
			throw notYetImplemented("Values of 'is dynamic' that are no literal", at: start)
		}
	}

	/// Parses the type after the `of` of a declared variable, as in
	/// `my $x of Int`: it says what a type in front of the variable says.
	/// The cursor is on the type and ends up just past it.
	/// - Parameters:
	///   - type: The type of the declaration so far; set to the one read.
	///     A declaration that has a type already takes no other.
	///   - variableStart: Where the variable starts.
	@inline(never)
	mutating func parseVariableOfType(into type: inout TypeConstraint?, variableStart: Int) throws {
		let typeStart = lexer.position
		guard let (name, nameEnd) = peekQualifiedName() else {
			throw makeError(.malformed(what: "trait"), at: typeStart)
		}
		guard isTypeName(name), let written = try parseTypeConstraint() else {
			throw invalidTypeName(name, at: nameEnd)
		}
		// The space after the type belongs to whatever follows.
		lexer.position = written.range.upperBound
		if let outer = type {
			throw makeError(Parser.conflictingTypes(outer: outer, inner: written), at: variableStart)
		}
		type = written
	}

	/// The error for a type given to a variable that has one already.
	/// - Parameters:
	///   - outer: The type the variable has.
	///   - inner: The type written after it.
	static func conflictingTypes(outer: TypeConstraint, inner: TypeConstraint) -> SyntaxError.Kind {
		return .custom(
			typeName: "X::Syntax::Variable::ConflictingTypes",
			fields: [
				SyntaxError.Field("outer", .type(outer.name.text)),
				SyntaxError.Field("inner", .type(inner.name.text)),
			],
			message: "\(inner.name.text) not allowed here; variable list already declared with type \(outer.name.text)")
	}

	/// Takes the type after the `is` of a declared array or hash as the
	/// type the variable is an object of. A variable is an object of one
	/// type: a second one is refused.
	/// - Parameters:
	///   - type: The type that was read.
	///   - traits: The traits read so far; the type is put there.
	///   - position: Where the error about a second type points.
	@inline(never)
	func setContainerType(_ type: TypeConstraint, in traits: inout VariableTraits, at position: Int) throws {
		if let outer = traits.containerType {
			throw makeError(Parser.conflictingTypes(outer: outer, inner: type), at: position)
		}
		traits.containerType = type
	}

	/// Whether the word after the `is` of a declared variable names a type
	/// and takes a value in parentheses, as in `is doc('text')` with a
	/// role `doc`: a trait for the routine the program declares for traits,
	/// which gets the type and the value. Parentheses that hold a type
	/// make a coercion type instead. The cursor is left where it was.
	/// - Parameter position: Where the word after `is` starts.
	@inline(never)
	mutating func typeTraitTakesValue(at position: Int) -> Bool {
		let saved = lexer.position
		defer { lexer.position = saved }
		lexer.position = position
		guard let (name, nameEnd) = peekQualifiedName(), environment.classify(name) == .type,
			lexer.scalar(at: nameEnd) == "("
		else {
			return false
		}
		lexer.position = nameEnd
		return parseCoercionSuffix() == nil
	}

	/// Parses the name of a type after the `is` of a declared array or
	/// hash, as in `my %h is Map`: the type the variable is an object of.
	/// - Parameter position: Where the word after `is` starts.
	/// - Returns: The type, with the cursor just past it, or nil (with the
	///   cursor unmoved) when the word names no type.
	@inline(never)
	mutating func parseContainerType(at position: Int) throws -> TypeConstraint? {
		let saved = lexer.position
		lexer.position = position
		guard let (name, nameEnd) = peekQualifiedName(), isTypeName(name) else {
			lexer.position = saved
			return nil
		}
		if lexer.scalar(at: nameEnd) == "(" {
			// Parentheses that hold a value make the word a trait with
			// an argument (`is doc("text")` with a role `doc`), which the
			// routine the program declares for traits is asked about: no
			// type of the variable, and no failed coercion type either.
			lexer.position = nameEnd
			let holdsType = parseCoercionSuffix() != nil
			lexer.position = holdsType ? position : saved
			if !holdsType {
				return nil
			}
		}
		guard let type = try parseTypeConstraint() else {
			lexer.position = saved
			return nil
		}
		// The space after the type belongs to whatever follows.
		lexer.position = type.range.upperBound
		return type
	}

	/// Parses the block after `will` and the name of a phase; the cursor
	/// is just past that name.
	///
	/// Braces alone get one parameter, `$_`, bound without a copy: the
	/// block is handed the variable itself. A block after an arrow keeps
	/// its own parameters.
	/// - Parameter keywordEnd: The offset just past the name of the phase.
	mutating func parseVariablePhaserBlock(after keywordEnd: Int) throws -> ArrowBlock {
		try lexer.skipWhitespace()
		if lexer.matches("->") || lexer.matches("<->") {
			let start = lexer.position
			let pointy = try parsePointyBlock(afterExpression: false)
			let signature = pointy.signature ?? Signature(parameters: [], range: SourceRange(start, start))
			return ArrowBlock(signature: signature, body: pointy.body)
		}
		guard lexer.peek() == "{" else {
			throw makeError(.missing(what: "block"), at: keywordEnd)
		}
		return try parseTopicBraces()
	}

	/// Hands the block of `will begin` or `will check` to the environment:
	/// the first runs now, while the program is read, the second when the
	/// unit has been read, in one queue with the `CHECK` constructs.
	///
	/// The variable does not exist at these moments, so the block is
	/// handed a fresh variable of the same sigil: it sees the right kind of
	/// thing, and what it stores there is lost. The call is given to the
	/// environment as a `BEGIN` or `CHECK` construct.
	func runVariablePhaser(
		_ block: ArrowBlock,
		sigil: Sigil,
		keyword: StatementPrefixKeyword,
		keywordRange: SourceRange
	) throws {
		let whole = SourceRange(keywordRange.lowerBound, block.body.range.upperBound)
		let fresh = AnonymousVariableDeclaration(
			scope: .my, type: nil, sigil: sigil == .code ? .scalar : sigil, initializer: nil)
		let argument = Expr(kind: .anonymousVariable(fresh), range: keywordRange)
		let callee = Expr(kind: .arrowBlock(block), range: block.body.range)
		let invocation = Invocation(
			callee: callee, arguments: ArgumentList(arguments: [.positional(argument)], range: keywordRange))
		let call = Expr(kind: .invocation(invocation), range: whole)
		let prefix = StatementPrefix(
			keyword: keyword, body: .statement(Statement(kind: .expression(call), range: whole)),
			keywordRange: keywordRange)
		_ = try environment.evaluateAtCompileTime(prefix, range: whole)
	}

	/// Parses the initializer after a declared variable, if one follows;
	/// the cursor is just past the variable and its traits, and stays there
	/// when nothing follows.
	/// - Parameters:
	///   - sigil: The sigil of the variable: a scalar takes one value,
	///     everything else the whole list that follows.
	///   - names: The variables being declared, written with their sigils;
	///     the initializer may not use them.
	///   - type: The type written in the declaration, if any: what `.=`
	///     calls its method on when the variable is a scalar.
	///   - variable: The variable being declared, when it has a name: what
	///     `.=` calls its method on when the variable is an array or a hash.
	mutating func parseInitializer(
		sigil: Sigil,
		of names: [String],
		type: TypeConstraint? = nil,
		variable: Variable? = nil
	) throws -> Initializer? {
		// On the stack while the value is parsed: which operator stands
		// there is found by a function of its own.
		switch try initializerForm(sigil: sigil, hasVariable: variable != nil) {
		case .none:
			return nil
		case .assignment:
			initializingVariables += names
			let value = try parseExpression(
				tighterThan: sigil == .scalar ? Precedence.itemAssignment.looser : .listPrefix, afterInfix: true)
			initializingVariables.removeLast(names.count)
			return .assign(value)
		case .binding:
			initializingVariables += names
			let value = try parseExpression(tighterThan: .listPrefix, afterInfix: true)
			initializingVariables.removeLast(names.count)
			return .bind(value)
		case .typeMethod(let operatorStart):
			// `my Foo $x .= new` starts the variable with what the
			// method gives when it is called on the type.
			return .assign(try parseTypeMethodInitializer(type: type, defaultType: "Any", operatorStart: operatorStart))
		case .containerMethod(let operatorStart):
			guard let variable else {
				return nil
			}
			return .assign(try parseContainerMethodInitializer(of: variable, operatorStart: operatorStart))
		}
	}

	/// The operator after the name of a declared variable that gives the
	/// variable what it starts with.
	enum InitializerForm {
		/// No such operator; the cursor is where it was.
		case none
		/// `=`; the cursor is where the value starts.
		case assignment
		/// `:=`; the cursor is where the value starts.
		case binding
		/// `.=` after a scalar; the payload is where the operator starts,
		/// and the cursor is just past it.
		case typeMethod(operatorStart: Int)
		/// `.=` after an array or a hash with a name; as above.
		case containerMethod(operatorStart: Int)
	}

	/// Reads the operator that starts the initializer of a declared
	/// variable; the cursor is just past what was read of the declaration.
	///
	/// The binding of a declaration takes the whole list after it,
	/// whatever the sigil: `my $x := 1, 2` binds a list of two.
	/// - Parameter hasVariable: The declaration names its variable.
	@inline(never)
	mutating func initializerForm(sigil: Sigil, hasVariable: Bool) throws -> InitializerForm {
		let afterName = lexer.position
		try lexer.skipWhitespace()
		guard let match = operators.longestMatch(.infix, in: lexer.scalars, at: lexer.position) else {
			lexer.position = afterName
			return .none
		}
		switch match.entry.symbol {
		case "=":
			lexer.advance(match.length)
			try requireInitializerValue("initializer")
			return .assignment
		case ":=":
			lexer.advance(match.length)
			try requireInitializerValue("binding")
			return .binding
		case ".=" where sigil == .scalar:
			let operatorStart = lexer.position
			lexer.advance(match.length)
			return .typeMethod(operatorStart: operatorStart)
		case ".=" where hasVariable && (sigil == .array || sigil == .hash):
			let operatorStart = lexer.position
			lexer.advance(match.length)
			return .containerMethod(operatorStart: operatorStart)
		case "::=", ".=":
			throw notYetImplemented("The initializer \(match.entry.symbol)", at: lexer.position)
		default:
			lexer.position = afterName
			return .none
		}
	}

	/// Parses what follows the `.=` of a declared array or hash: the name
	/// of a method and its arguments, as in `my Int @a .= new(1, 2)`.
	///
	/// Unlike a scalar, which starts out as the type object the method is
	/// then called on, an array or a hash exists as soon as it is declared:
	/// the method is called on the new variable itself, with its element
	/// type, key type and shape, and what it gives is assigned to the
	/// variable. The node is that assignment written out.
	/// - Parameters:
	///   - variable: The variable being declared; it is declared already.
	///   - operatorStart: Where the `.=` starts; the cursor is just past it.
	/// - Returns: The call of the method on the variable.
	@inline(never)
	mutating func parseContainerMethodInitializer(of variable: Variable, operatorStart: Int) throws -> Expr {
		try lexer.skipWhitespace()
		if lexer.peekIdentifier() == nil {
			throw notYetImplemented("The .= operator in front of anything but a method name", at: operatorStart)
		}
		var suffix = try parseMethodCallSuffix(dotStart: operatorStart)
		try parseAdverbArguments(into: &suffix)
		return initializingCall(suffix, on: try variableReference(variable))
	}

	/// Reports a declaration whose `=` or `:=` has no value after it; the
	/// cursor is just past the operator and is not moved.
	func requireInitializerValue(_ what: String) throws {
		var probe = lexer
		try probe.skipWhitespace()
		if probe.isAtEnd || probe.peek() == ";" || Parser.isClosingBracket(probe.peek()) {
			throw makeError(.malformed(what: what), at: probe.position)
		}
	}

	/// Declarators and keywords that `state` cannot stand in front of.
	static let stateRefusedDeclarators: Set<String> = [
		"constant", "sub", "multi", "proto", "module", "package", "class", "grammar", "role", "subset", "regex",
		"token", "rule", "method", "submethod", "enum",
	]

	/// True when the sigil in front of `index` stands alone: what follows
	/// ends the variable instead of naming it.
	func endsAnonymousVariable(at index: Int) -> Bool {
		if index >= lexer.source.count {
			return true
		}
		let next = lexer.scalar(at: index)
		return CharacterClass.isWhitespace(next) || CharacterClass.isOne(next, of: ";,=)]}")
	}

	/// Parses the rest of a declaration of a variable without a name, as
	/// in `my $ = 5`; the cursor is on the sigil.
	///
	/// Nothing is declared: no name could reach the variable.
	mutating func parseAnonymousDeclaration(
		scope: DeclarationScope,
		type: TypeConstraint?,
		sigil: Sigil,
		start: Int
	) throws -> TermResult {
		let sigilStart = lexer.position
		lexer.advance()
		var keyType: TypeConstraint? = nil
		if sigil == .hash && lexer.peek() == "{" {
			// Only a brace that touches the sigil is the type of the keys;
			// after space it is a block that nothing asked for.
			keyType = try parseHashKeyShape()
		}
		// Likewise only a bracket that touches the sigil is a shape.
		var shape: ShapeDeclaration? = nil
		if lexer.peek() == "[" {
			shape = try parseDeclaredShape(sigil: sigil)
		}
		var probe = lexer
		try probe.skipWhitespace()
		if let word = probe.peekIdentifier(), Parser.traitKeywords.contains(word.text), isKeywordEnd(at: word.end) {
			return try parseAnonymousDeclarationWithTraits(
				scope: scope, type: type, sigil: sigil, keyType: keyType, shape: shape, start: start, sigilStart: sigilStart)
		}
		var type = type
		let isImplicit = applyVariablesPragma(to: &type, sigil: sigil, at: sigilStart)
		let initializer = try parseInitializer(sigil: sigil, of: [], type: type)
		if initializer == nil {
			try requireInitializer(for: type, sigil: sigil, isImplicit: isImplicit, at: sigilStart)
		}
		let declaration = AnonymousVariableDeclaration(
			scope: scope, type: type, sigil: sigil, initializer: initializer, keyType: keyType, shape: shape)
		return TermResult(
			expression: Expr(kind: .anonymousVariable(declaration), range: SourceRange(start, lexer.position)),
			isItemTarget: sigil == .scalar,
			acceptsPostfix: initializer == nil)
	}

	/// Parses the traits and the initializer of a variable declared
	/// without a name, as in `my % is default(42)`; the cursor is just
	/// past the sigil and what touches it.
	///
	/// With traits the variable is declared like one with a name, so that
	/// everything a trait can say about a variable holds for it: the name
	/// is one that no text can write, made from where the sigil stands,
	/// so each such declaration has a variable of its own.
	@inline(never)
	mutating func parseAnonymousDeclarationWithTraits(
		scope: DeclarationScope,
		type declaredType: TypeConstraint?,
		sigil: Sigil,
		keyType: TypeConstraint?,
		shape: ShapeDeclaration?,
		start: Int,
		sigilStart: Int
	) throws -> TermResult {
		var type = declaredType
		let variable = Variable(sigil: sigil, name: "anon|\(sigilStart)", range: SourceRange(sigilStart, lexer.position))
		let (export, writtenTraits) = try parseVariableTraits(sigil: sigil, variableStart: sigilStart, type: &type)
		if export != nil {
			throw notYetImplemented("Exported variables without a name", at: sigilStart)
		}
		let isImplicit = applyVariablesPragma(to: &type, sigil: sigil, at: sigilStart)
		var traits = writtenTraits
		traits.keyType = keyType
		if let shape {
			traits.shape = shape
		}
		try declare(.variable(scope: scope, variable: variable))
		let initializer = try parseInitializer(sigil: sigil, of: [], type: type, variable: variable)
		let head = DeclaredVariableHead(variable: variable, type: type, traits: traits, export: nil, isImplicit: isImplicit)
		return try finishVariableDeclaration(head, initializer: initializer, scope: scope, start: start)
	}

	/// Parses the rest of a declaration whose variable ends in two colons
	/// with no name after them, as in `my $foo::`; the cursor is on the
	/// colons.
	///
	/// No name is declared, least of all the one in front of the colons:
	/// the term is a fresh variable that nothing else reaches.
	@inline(never)
	mutating func parseColonEndedDeclaration(
		scope: DeclarationScope,
		type: TypeConstraint?,
		sigil: Sigil,
		start: Int
	) throws -> TermResult {
		lexer.advance(2)
		let initializer = try parseInitializer(sigil: sigil, of: [], type: type)
		let declaration = AnonymousVariableDeclaration(scope: scope, type: type, sigil: sigil, initializer: initializer)
		return TermResult(
			expression: Expr(kind: .anonymousVariable(declaration), range: SourceRange(start, lexer.position)),
			isItemTarget: sigil == .scalar,
			acceptsPostfix: initializer == nil)
	}

	/// Parses several variables declared at once, as in
	/// `my ($a, $b) = 1, 2`; the cursor is on the opening parenthesis.
	///
	/// Each element is a variable, with or without a type in front of it,
	/// or a sigil alone. The variables are declared in source order before
	/// the initializer is read, which always takes the whole list that
	/// follows.
	/// - Parameter outerType: The type written in front of the parenthesis,
	///   as in `my Int ($a, $b)`: every variable of the list has it, and
	///   none may be given one of its own.
	///
	/// The function is on the stack while the initializer of the list is
	/// parsed, so it keeps only the elements; the list and what follows
	/// it are read by functions of their own that are never inlined.
	mutating func parseDeclarationList(
		scope: DeclarationScope,
		type outerType: TypeConstraint?,
		start: Int
	) throws -> TermResult {
		let open = lexer.position
		var elements: [DeclaredVariable] = []
		var names: [String] = []
		// For every element, whether a star stands in front of its sigil.
		var starred: [Bool] = []
		if let signature = try parseDeclaredElements(
			scope: scope, type: outerType, start: start, into: &elements, names: &names, starred: &starred)
		{
			return signature
		}
		return try parseListInitializer(
			scope: scope, type: outerType, start: start, open: open, elements: elements, names: names, starred: starred)
	}

	/// Parses the parentheses of a list of declared variables and
	/// declares the variables; the cursor is on the opening parenthesis
	/// and ends up past the closing one.
	/// - Parameters:
	///   - elements: Gets the elements in source order.
	///   - names: Gets the variables that have a name, each as written.
	///   - starred: Gets, for every element, whether a star stands in front of its sigil.
	/// - Returns: Nil for a list of plain variables. When an element is
	///   what only a parameter can be, the list is a signature: the
	///   whole declaration, read as one.
	@inline(never)
	mutating func parseDeclaredElements(
		scope: DeclarationScope,
		type outerType: TypeConstraint?,
		start: Int,
		into elements: inout [DeclaredVariable],
		names: inout [String],
		starred: inout [Bool]
	) throws -> TermResult? {
		let open = lexer.position
		let line = lexer.source.line(at: open)
		lexer.advance()
		while true {
			try lexer.skipWhitespace()
			if lexer.peek() == ")" {
				break
			}
			if lexer.isAtEnd {
				throw makeError(.failGoal(dba: "signature", goal: "')'", lineReal: line), at: lexer.position)
			}
			let elementStart = lexer.position
			if !startsPlainListElement() {
				// What only a parameter can be: the list is a signature.
				return try parseSignatureDeclaration(
					scope: scope, outerType: outerType, start: start, open: open,
					converted: Parser.parameters(from: elements, starred: starred))
			}
			var type: TypeConstraint? = nil
			if CharacterClass.isIdentifierStart(lexer.peek()) {
				type = try parseTypeConstraint()
				if let outerType, let inner = type {
					throw makeError(Parser.conflictingTypes(outer: outerType, inner: inner), at: lexer.position)
				}
			}
			var isStarred = false
			if lexer.peek() == "*" && CharacterClass.isOne(lexer.peek(1), of: "@%") {
				// The mark of a parameter that takes all that is left says
				// what an array or a hash of the list does anyway; only a
				// binding tells the two apart.
				lexer.advance()
				isStarred = true
			}
			guard let sigil = Sigil(scalar: lexer.peek()) else {
				lexer.position = elementStart
				return try parseSignatureDeclaration(
					scope: scope, outerType: outerType, start: start, open: open,
					converted: Parser.parameters(from: elements, starred: starred))
			}
			if type == nil {
				type = outerType
			}
			if type != nil {
				// A pragma reaches the types that are written; a variable
				// of a list never has to be given a value.
				_ = applyVariablesPragma(to: &type, sigil: sigil, at: lexer.position)
			}
			var variable: Variable? = nil
			if var scanned = lexer.scanVariable() {
				if scanned.twigil == .accessor, scope != .state, !scanned.isQualified, !classContexts.isEmpty {
					// `my ($.x, $.y)` in a class: each is a variable
					// behind a method of the class, as when declared alone.
					_ = try takeClassAccessor(of: &scanned, scope: scope)
				}
				if scanned.isQualified {
					throw notYetImplemented(
						"Package-qualified variable names in a list of declared variables", at: scanned.range.lowerBound)
				}
				try requireSupported(scanned, as: .declaration)
				variable = scanned
			} else if sigil != .code && endsAnonymousVariable(at: lexer.position + 1) {
				lexer.advance()
			} else if sigil == .hash && lexer.peek(1) == "{" {
				// The type of the keys of a hash: an element of a list
				// takes none.
				throw makeError(Parser.unsupportedShape, at: lexer.position + 1)
			} else if let error = numericVariableError(what: "variable") {
				throw error
			} else {
				throw notYetImplemented("Special variables in declarations", at: lexer.position)
			}
			// A value after `=` inside the list is what the variable
			// starts with when nothing is assigned to the list. It is one
			// value and sees the variables in front of this one.
			var defaultValue: Expr? = nil
			let customTraits = try declaresTraitModifiers ? parseElementTraits() : []
			var probe = lexer
			try probe.skipWhitespace()
			if probe.peek() == "=" && !CharacterClass.isOne(probe.peek(1), of: "=>") {
				lexer.position = probe.position + 1
				try requireInitializerValue("initializer")
				defaultValue = try parseExpression(tighterThan: Precedence.itemAssignment.looser, afterInfix: true)
			} else if probe.peek() != "," && probe.peek() != ")" && !probe.isAtEnd {
				// A mark, a trait, a condition or a nested signature: the
				// parts of a parameter. Nothing of the element is declared
				// yet, so it is read again as one.
				lexer.position = elementStart
				return try parseSignatureDeclaration(
					scope: scope, outerType: outerType, start: start, open: open,
					converted: Parser.parameters(from: elements, starred: starred))
			}
			let elementEnd = lexer.position
			starred.append(isStarred)
			var element = DeclaredVariable(
				type: type, sigil: sigil, variable: variable, defaultValue: defaultValue,
				range: SourceRange(elementStart, elementEnd))
			if !customTraits.isEmpty {
				element.customTraits = customTraits
			}
			if let variable, dynamicScope != .none, dynamicScope.covers(variable.text) {
				element.isDynamic = true
			}
			elements.append(element)
			if let variable {
				try declare(.variable(scope: scope, variable: variable))
				names.append(variable.text)
			}
			try lexer.skipWhitespace()
			if lexer.peek() == "," {
				lexer.advance()
			} else if lexer.peek() != ")" {
				// A mark, a default value, a trait or a nested list: the
				// parts of a parameter that a plain variable does not have.
				throw notYetImplemented("Declarations of several variables with anything but a type and a name", at: lexer.position)
			}
		}
		guard !elements.isEmpty else {
			throw notYetImplemented("Declarations of an empty list of variables", at: open)
		}
		lexer.advance()
		return nil
	}

	/// Parses the traits of the program's own after one variable of a
	/// list of declared variables, as in `my ($x is noted, $y)`; the
	/// cursor is just past the variable and ends up past the last such
	/// trait. A trait of the language is left where it stands: it makes
	/// the element a parameter.
	@inline(never)
	mutating func parseElementTraits() throws -> [CustomTrait] {
		var traits: [CustomTrait] = []
		while true {
			var probe = lexer
			try probe.skipWhitespace()
			guard let word = probe.peekIdentifier(), word.text == "is", isKeywordEnd(at: word.end) else {
				break
			}
			let traitStart = probe.position
			probe.position = word.end
			try probe.skipWhitespace()
			guard let written = probe.peekIdentifier(), ParameterTrait(rawValue: written.text) == nil,
				written.text != "required", !Parser.unsupportedParameterTraits.contains(written.text),
				!Parser.variableTraitNames.contains(written.text), environment.classify(Name(written.text)) != .type
			else {
				break
			}
			let resume = lexer.position
			lexer.position = traitStart
			guard let custom = try parseCustomTrait(traitStart: traitStart) else {
				lexer.position = resume
				break
			}
			traits.append(custom)
		}
		return traits
	}

	/// What follows a list of declared variables and its traits.
	enum ListInitializerKind {
		/// Nothing that gives the variables a value.
		case none
		/// `=`: the cursor is past it, where the values start.
		case assignment
		/// `:=`: the cursor is still in front of it.
		case binding
	}

	/// Parses what follows the parentheses of a list of declared
	/// variables: the traits and the initializer. The cursor is just past
	/// the closing parenthesis.
	///
	/// Only the values after `=` are parsed with this function on the stack.
	/// - Parameter open: Where the opening parenthesis stands.
	@inline(never)
	mutating func parseListInitializer(
		scope: DeclarationScope,
		type outerType: TypeConstraint?,
		start: Int,
		open: Int,
		elements: [DeclaredVariable],
		names: [String],
		starred: [Bool]
	) throws -> TermResult {
		let closeEnd = lexer.position
		let traits = try parseListTraits(open: open)
		var initializer: Expr? = nil
		switch try listInitializerKind() {
		case .assignment:
			initializingVariables += names
			initializer = try parseExpression(tighterThan: .listPrefix, afterInfix: true)
			initializingVariables.removeLast(names.count)
		case .binding:
			return try parseListBinding(
				scope: scope, type: outerType, start: start, open: open, close: closeEnd, elements: elements,
				starred: starred, hasTraits: !traits.isEmpty)
		case .none:
			break
		}
		return listDeclarationTerm(scope: scope, elements: elements, initializer: initializer, traits: traits, start: start)
	}

	/// Parses the traits after the parentheses of a list of declared
	/// variables, which hold for every variable of the list. A block that
	/// runs while the program is read is handed a scalar.
	/// - Parameter open: Where the opening parenthesis stands.
	@inline(never)
	mutating func parseListTraits(open: Int) throws -> VariableTraits {
		var typeAfterList: TypeConstraint? = nil
		let (export, traits) = try parseVariableTraits(sigil: .scalar, variableStart: open, type: &typeAfterList)
		if let typeAfterList {
			throw notYetImplemented("The trait 'of' on a list of variables", at: typeAfterList.range.lowerBound)
		}
		if let export {
			throw notYetImplemented("The trait 'is export' on a list of variables", at: export.range.lowerBound)
		}
		return traits
	}

	/// Looks at what follows a list of declared variables and its traits;
	/// the cursor moves only past an `=`, to where the values start.
	@inline(never)
	mutating func listInitializerKind() throws -> ListInitializerKind {
		var probe = lexer
		try probe.skipWhitespace()
		guard let match = operators.longestMatch(.infix, in: probe.scalars, at: probe.position) else {
			return .none
		}
		switch match.entry.symbol {
		case "=":
			lexer.position = probe.position + match.length
			try requireInitializerValue("initializer")
			return .assignment
		case ":=":
			return .binding
		case "::=", ".=":
			throw notYetImplemented("The initializer \(match.entry.symbol) after several variables", at: probe.position)
		default:
			return .none
		}
	}

	/// Parses the binding of a list of declared variables: the list is a
	/// signature after all, of plain parameters. The cursor is just past
	/// the list and its traits, in front of the `:=`.
	/// - Parameters:
	///   - open: Where the opening parenthesis stands.
	///   - close: The offset just past the closing parenthesis.
	///   - hasTraits: Traits stand after the list, which a signature takes none of.
	@inline(never)
	mutating func parseListBinding(
		scope: DeclarationScope,
		type outerType: TypeConstraint?,
		start: Int,
		open: Int,
		close: Int,
		elements: [DeclaredVariable],
		starred: [Bool],
		hasTraits: Bool
	) throws -> TermResult {
		if hasTraits {
			throw notYetImplemented("Traits on variables bound to a signature", at: open)
		}
		let parameters = Parser.typed(Parser.parameters(from: elements, starred: starred), by: outerType)
		var zone = ParameterZone.required
		for parameter in parameters {
			try checkOrder(of: parameter, zone: &zone)
			if let variable = parameter.variable {
				scopeFacts[scopeFacts.count - 1].signatureBound.insert(variable.text)
			}
		}
		return try parseSignatureBinding(scope: scope, parameters: parameters, start: start, open: open, close: close)
	}

	/// The node of a list of declared variables; the cursor is just past
	/// the declaration.
	@inline(never)
	mutating func listDeclarationTerm(
		scope: DeclarationScope,
		elements: [DeclaredVariable],
		initializer: Expr?,
		traits: VariableTraits,
		start: Int
	) -> TermResult {
		let declaration = VariableListDeclaration(
			scope: scope, elements: elements, initializer: initializer, traits: traits)
		return TermResult(
			expression: Expr(kind: .declarationList(declaration), range: SourceRange(start, lexer.position)),
			acceptsPostfix: initializer == nil)
	}

	/// True when what stands at the cursor can start a plain element of a
	/// list of declared variables: a word (a type), a sigil, or the star
	/// in front of the sigil of an array or a hash.
	func startsPlainListElement() -> Bool {
		let next = lexer.peek()
		if CharacterClass.isIdentifierStart(next) || Sigil(scalar: next) != nil {
			return true
		}
		return next == "*" && CharacterClass.isOne(lexer.peek(1), of: "@%")
	}

	/// The plain elements of a list of declared variables as the
	/// parameters they are when the list turns out to be a signature.
	/// - Parameter starred: For every element, whether a star stands in front of its sigil.
	static func parameters(from elements: [DeclaredVariable], starred: [Bool]) -> [Parameter] {
		var parameters: [Parameter] = []
		for (index, element) in elements.enumerated() {
			let isSlurpy = index < starred.count && starred[index]
			var parameter = Parameter(
				kind: isSlurpy ? .slurpy(.flattening) : .positional, type: element.type, variable: element.variable,
				isOptional: !isSlurpy && element.defaultValue != nil, defaultValue: element.defaultValue,
				anonymousSigil: element.variable == nil ? element.sigil : nil, range: element.range)
			if !element.customTraits.isEmpty {
				parameter.customTraits = element.customTraits
			}
			parameters.append(parameter)
		}
		return parameters
	}

	/// Parses the rest of a list of declared variables as a signature, from
	/// the first element that only a parameter can be; the cursor is where
	/// that element starts. A `:=` has to follow the list.
	/// - Parameters:
	///   - outerType: The type written in front of the parenthesis, if any.
	///   - start: Where the declaration starts, declarator included.
	///   - open: Where the opening parenthesis stands.
	///   - converted: The elements in front of the cursor, which are declared already.
	@inline(never)
	mutating func parseSignatureDeclaration(
		scope: DeclarationScope,
		outerType: TypeConstraint?,
		start: Int,
		open: Int,
		converted: [Parameter]
	) throws -> TermResult {
		let line = lexer.source.line(at: open)
		var parameters = Parser.typed(converted, by: outerType)
		var zone = ParameterZone.required
		for parameter in converted {
			try checkOrder(of: parameter, zone: &zone)
			if let variable = parameter.variable {
				scopeFacts[scopeFacts.count - 1].signatureBound.insert(variable.text)
			}
		}
		let outerDeclarationScope = signatureDeclarationScope
		signatureDeclarationScope = scope
		while true {
			try lexer.skipWhitespace()
			if lexer.peek() == ")" {
				break
			}
			if lexer.isAtEnd {
				throw makeError(.failGoal(dba: "signature", goal: "')'", lineReal: line), at: lexer.position)
			}
			let (parameter, hasInvocantMarker) = try parseParameter()
			if hasInvocantMarker {
				throw makeError(invocantNotAllowed, at: lexer.position)
			}
			try checkOrder(of: parameter, zone: &zone, after: parameters)
			parameters.append(parameter)
			try lexer.skipWhitespace()
			if lexer.peek() == "," {
				lexer.advance()
			} else if lexer.isAtEnd {
				throw makeError(.failGoal(dba: "signature", goal: "')'", lineReal: line), at: lexer.position)
			} else if lexer.peek() != ")" {
				throw notYetImplemented(
					"Declarations of several variables with anything but a type and a name", at: lexer.position)
			}
		}
		signatureDeclarationScope = outerDeclarationScope
		lexer.advance()
		return try parseSignatureBinding(
			scope: scope, parameters: Parser.typed(parameters, by: outerType), start: start, open: open,
			close: lexer.position)
	}

	/// Gives the type written in front of a list of declared variables
	/// (`my Int ($x, $y) := …`) to every parameter of the list that names
	/// a variable and has no type of its own.
	static func typed(_ parameters: [Parameter], by outerType: TypeConstraint?) -> [Parameter] {
		guard let outerType else {
			return parameters
		}
		var typed = parameters
		for index in typed.indices where typed[index].type == nil && typed[index].variable != nil {
			typed[index].type = outerType
		}
		return typed
	}

	/// Parses the `:=` and the value after a list of declared variables
	/// that is a signature; the cursor is just past the list.
	/// - Parameters:
	///   - parameters: The parameters of the list, declared already.
	///   - start: Where the declaration starts, declarator included.
	///   - open: Where the opening parenthesis stands.
	///   - close: The offset just past the closing parenthesis.
	@inline(never)
	mutating func parseSignatureBinding(
		scope: DeclarationScope,
		parameters: [Parameter],
		start: Int,
		open: Int,
		close: Int
	) throws -> TermResult {
		var probe = lexer
		try probe.skipWhitespace()
		guard let match = operators.longestMatch(.infix, in: probe.scalars, at: probe.position),
			match.entry.symbol == ":=" || match.entry.symbol == "="
		else {
			// The parts of a parameter apart from a type and a name mean
			// something only where the list is given its values.
			throw notYetImplemented("Declarations of several variables with anything but a type and a name", at: open)
		}
		// With `=` the values go to the parameters as with `:=`; the node
		// says which of the two was written.
		let isAssignment = match.entry.symbol == "="
		let operatorRange = SourceRange(probe.position, probe.position + match.length)
		lexer.position = operatorRange.upperBound
		try requireInitializerValue(isAssignment ? "initializer" : "binding")
		var names: [String] = []
		for parameter in parameters {
			if let variable = parameter.variable {
				names.append(variable.text)
			}
		}
		initializingVariables += names
		let value = try parseExpression(tighterThan: .listPrefix, afterInfix: true)
		initializingVariables.removeLast(names.count)
		let signature = Signature(parameters: parameters, range: SourceRange(open, close))
		let binding = SignatureBinding(
			scope: scope, signature: signature, value: value, operatorRange: operatorRange, isAssignment: isAssignment)
		return TermResult(
			expression: Expr(kind: .signatureBinding(binding), range: SourceRange(start, lexer.position)),
			acceptsPostfix: false)
	}

	/// What a constant declared in this text was declared with, when the
	/// expression is the name of such a constant alone, in parentheses:
	/// the expression that stands in for the name where a value is needed
	/// while the text is read. Nil for anything else. The last declaration
	/// of a name counts, whatever scope it stands in.
	func constantValue(namedBy expression: Expr) -> Expr? {
		guard case .parentheses(let statements) = expression.kind, statements.count == 1,
			case .expression(let only) = statements[0].kind
		else {
			return nil
		}
		let standing: Expr?
		switch only.kind {
		case .variable(let variable):
			standing = constantInitializers[variable.text]
		case .termName(let name):
			standing = constantInitializers[name.text]
		default:
			standing = nil
		}
		guard let standing else {
			return nil
		}
		switch standing.kind {
		case .wordList, .parentheses:
			return standing
		default:
			// A list written without parentheses is one all the same.
			let statement = Statement(kind: .expression(standing), range: standing.range)
			return Expr(kind: .parentheses([statement]), range: standing.range)
		}
	}

	/// The list in parentheses with every member that names a constant of
	/// this text, alone or with `|` in front, replaced by what the
	/// constant was declared with; nil when no member is such a name. The
	/// values of an enumeration are computed while the text is read, when
	/// a constant has no value yet.
	@inline(never)
	func constantValues(amongMembersOf expression: Expr) -> Expr? {
		guard case .parentheses(let statements) = expression.kind, statements.count == 1,
			case .expression(let only) = statements[0].kind,
			case .listInfix(let reference, let members) = only.kind, reference.canonicalSymbol == ","
		else {
			return nil
		}
		var replaced: [Expr] = []
		var changed = false
		for member in members {
			var named = member
			var slip: OperatorReference? = nil
			if case .prefix(let prefix, let operand) = member.kind, prefix.canonicalSymbol == "|" {
				named = operand
				slip = prefix
			}
			let statement = Statement(kind: .expression(named), range: named.range)
			let alone = Expr(kind: .parentheses([statement]), range: named.range)
			guard let standing = constantValue(namedBy: alone) else {
				replaced.append(member)
				continue
			}
			changed = true
			if let slip {
				replaced.append(Expr(kind: .prefix(slip, standing), range: member.range))
			} else {
				replaced.append(standing)
			}
		}
		guard changed else {
			return nil
		}
		let list = Expr(kind: .listInfix(reference, replaced), range: only.range)
		return Expr(kind: .parentheses([Statement(kind: .expression(list), range: statements[0].range)]), range: expression.range)
	}

	/// Parses an enumeration; the cursor is just past the keyword `enum`.
	///
	/// The keys are read from the text where it spells them out: words in
	/// angle brackets, or strings and pairs with a word or a string as
	/// their key in parentheses. For anything else the environment is
	/// asked, which runs the expression then and there. The name and the
	/// keys are declared once the whole declaration has been read.
	///
	/// Without a name (`enum <a b>`, `enum :: <a b>`) only the keys are
	/// declared.
	/// - Parameters:
	///   - typeInFront: The type written between the declarator and the
	///     keyword, as in `my Str enum E …`: the type of the values.
	///   - isDetached: `anon` stands in front, which takes no name.
	mutating func parseEnumDeclaration(
		start: Int,
		scope: DeclarationScope?,
		typeInFront: TypeConstraint? = nil,
		isDetached: Bool = false
	) throws -> TermResult {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		let nameStart = lexer.position
		var name = EnumDeclaration.anonymousName(at: nameStart)
		var nameRange = SourceRange(nameStart, nameStart)
		var isAnonymous = true
		if let (written, nameEnd) = peekQualifiedName() {
			if lexer.scalar(at: nameEnd) == ":" {
				throw notYetImplemented("Adverbs on the name of an enumeration", at: nameEnd)
			}
			name = written
			nameRange = SourceRange(nameStart, nameEnd)
			isAnonymous = false
			lexer.position = nameEnd
		} else if lexer.matches("::") && !CharacterClass.isIdentifierStart(lexer.peek(2)) {
			// Two colons alone say outright that no name is given.
			lexer.advance(2)
		} else if !CharacterClass.isOne(lexer.peek(), of: "<(«") {
			throw makeError(.adHoc(payload: Parser.enumListMissing), at: keywordEnd)
		}
		if scope != .my && !isDetached {
			// The body of a role has no package for the name and the keys.
			try checkPackageScope(scope, declaring: "enum", at: nameStart)
		}
		let headEnd = lexer.position
		try lexer.skipWhitespace()
		var export: ExportTrait? = nil
		var baseType = typeInFront
		var customTraits: [CustomTrait] = []
		var roles: [TypeConstraint] = []
		try parseEnumTraits(of: name, export: &export, baseType: &baseType, customTraits: &customTraits, roles: &roles)

		var values: Expr
		var keys: [String] = []
		var compileTimeValue: CompileTimeValueID? = nil
		switch lexer.peek() {
		case "<", "(", "«":
			if lexer.peek() == "<" {
				// Doubled brackets are read there as the words that interpolate.
				values = try parseWordList().expression
			} else if lexer.peek() == "(" {
				values = try parseParenthesizedTerm().expression
				if let standing = constantValue(namedBy: values) {
					// `enum E (@names)` with a constant of this text: the
					// constant gets its value only when the program runs,
					// and the keys are needed now, so what the constant was
					// declared with stands in for its name.
					values = standing
				} else if let standing = constantValues(amongMembersOf: values) {
					values = standing
				}
			} else {
				values = try parseInterpolatingWords().expression
			}
			if let written = enumKeys(in: values) {
				keys = written
			} else if let evaluated = try environment.enumKeys(of: values, range: values.range) {
				keys = evaluated.keys
				compileTimeValue = evaluated.value
			} else {
				// The keys would only be known when the program runs.
				throw notYetImplemented("Enumeration keys that are not written out", at: values.range.lowerBound)
			}
		default:
			throw makeError(.adHoc(payload: Parser.enumListMissing), at: headEnd)
		}
		try refuseTraitAfterEnumValues()

		let symbolScope: DeclarationScope = scope ?? .our
		if !isAnonymous {
			if !isDetached {
				// After `anon` the name is that of the values only: it
				// stands for no type in the text that follows.
				try declare(.type(TypeSymbol(name: name, nameRange: nameRange, scope: symbolScope)))
			}
			let prefix = openPackagePrefix()
			for key in keys {
				enumValueNames.insert(name.text + "::" + key)
				if !prefix.isEmpty {
					enumValueNames.insert(prefix + name.text + "::" + key)
					if symbolScope == .our {
						// The package around holds the values as well.
						enumValueNames.insert(prefix + key)
					}
				}
			}
		}
		for key in keys {
			try declare(.term(TermSymbol(name: key, nameRange: values.range, scope: symbolScope, role: .enumValue)))
		}
		if let export, !isAnonymous, !isDetached {
			environment.typeExported(name, enumKeys: keys, export: export)
		}
		var declaration = EnumDeclaration(
			scope: scope, name: name, nameRange: nameRange, keys: keys, values: values, export: export)
		if isDetached && !isAnonymous {
			declaration.isDetached = true
		}
		if let baseType {
			declaration.baseType = baseType
		}
		if !customTraits.isEmpty {
			declaration.customTraits = customTraits
		}
		if !roles.isEmpty {
			declaration.roles = roles
		}
		if let compileTimeValue {
			declaration.compileTimeValue = compileTimeValue
		}
		return TermResult(
			expression: Expr(kind: .enumDeclaration(declaration), range: SourceRange(start, lexer.position)),
			acceptsPostfix: false)
	}

	/// What the error says when the values of an enumeration are missing
	/// or stand in brackets that cannot hold them.
	static let enumListMissing = "An enum must supply an expression using <>, «», or ()"

	/// Parses the traits between the name of an enumeration and its
	/// values; the cursor is on the first of them, or on the values, and
	/// ends up on the values.
	///
	/// These are handled, in any order and as often as written:
	/// `is export` and a trait the language does not define once the
	/// program has declared a routine that judges such. `of` is refused:
	/// an enumeration has no such trait.
	/// `does` names a role the type of the values composes, and `is` with
	/// the name of a type is refused, as is `is` with a word nothing
	/// declares while the program has no routine for traits.
	/// - Parameters:
	///   - name: The name of the enumeration, for a report.
	///   - roles: Gets the roles after `does`.
	///   - export: Gets `is export` with its tags.
	///   - baseType: The type written in front of the keyword; left as it is.
	///   - customTraits: Gets the traits of the program.
	@inline(never)
	mutating func parseEnumTraits(
		of name: Name,
		export: inout ExportTrait?,
		baseType: inout TypeConstraint?,
		customTraits: inout [CustomTrait],
		roles: inout [TypeConstraint]
	) throws {
		while let word = lexer.peekIdentifier(), Parser.traitKeywords.contains(word.text), isKeywordEnd(at: word.end) {
			let traitStart = lexer.position
			if word.text == "is", let exportEnd = exportTraitWordEnd(after: word.end) {
				lexer.position = exportEnd
				export = try parseExportTrait(traitStart: traitStart, adding: export)
			} else if word.text == "of" {
				// The type of the values stands in front of the keyword
				// or follows from the values; nothing names it here.
				throw makeError(.adHoc(payload: Parser.enumListMissing), at: traitStart)
			} else if word.text == "does" {
				lexer.position = word.end
				try lexer.skipWhitespace()
				roles.append(try parseComposedRole(refusing: nil))
			} else if word.text == "is", let refusal = try enumParentRefusal(of: name, after: word.end) {
				throw refusal
			} else if word.text == "is", declaresTraitModifiers, let custom = try parseCustomTrait(traitStart: traitStart) {
				customTraits.append(custom)
			} else {
				throw notYetImplemented("Traits on enumerations", at: traitStart)
			}
			try lexer.skipWhitespace()
		}
	}

	/// Refuses `of` behind the values of an enumeration: the type of the
	/// values is not named there, and nothing else could take the word.
	/// The cursor is just past the values and stays there.
	@inline(never)
	mutating func refuseTraitAfterEnumValues() throws {
		var probe = lexer
		try probe.skipWhitespace()
		if let word = probe.peekIdentifier(), word.text == "of", isKeywordEnd(at: word.end) {
			throw makeError(.adHoc(payload: "The type of the values of an enumeration cannot follow them"), at: probe.position)
		}
	}

	/// The error for a word after `is` in the head of an enumeration that
	/// could only be a parent; nil when the word may be a trait of the
	/// program. An enumeration inherits from the type of its values and
	/// from nothing else: a type is refused because that parent is set,
	/// and a word nothing declares because it names no type. The cursor
	/// is left where it was.
	/// - Parameters:
	///   - name: The name of the enumeration.
	///   - keywordEnd: Just past `is`.
	@inline(never)
	mutating func enumParentRefusal(of name: Name, after keywordEnd: Int) throws -> SyntaxError? {
		let saved = lexer.position
		defer { lexer.position = saved }
		lexer.position = keywordEnd
		try lexer.skipWhitespace()
		let parentStart = lexer.position
		guard let (parent, _) = peekQualifiedName() else {
			return nil
		}
		let shown = name.text.hasPrefix("<") ? "" : name.text
		if isTypeName(parent) {
			return makeError(
				.custom(typeName: "X::AdHoc", fields: [], message: "Base type has already been set for \(shown)"),
				at: parentStart)
		}
		if declaresTraitModifiers {
			return nil
		}
		return makeError(
			.custom(
				typeName: "X::Inheritance::UnknownParent",
				fields: [
					SyntaxError.Field("child", .string(shown)),
					SyntaxError.Field("parent", .string(parent.text)),
				],
				message: "'\(shown)' cannot inherit from '\(parent.text)' because it is unknown."),
			at: parentStart)
	}

	/// The keys of an enumeration as its values spell them out, or nil
	/// when the text does not show them all: a list in parentheses with
	/// an element that is neither a text nor a pair with a written key,
	/// and words that interpolate.
	func enumKeys(in values: Expr) -> [String]? {
		if case .wordList(let list) = values.kind {
			return list.words
		}
		guard case .parentheses(let statements) = values.kind else {
			return nil
		}
		guard let statement = statements.first else {
			return []
		}
		guard statements.count == 1, case .expression(let expression) = statement.kind else {
			return nil
		}
		var members = [expression]
		if case .listInfix(let reference, let listed) = expression.kind, reference.canonicalSymbol == "," {
			members = listed
		}
		var keys: [String] = []
		for member in members {
			var key: String? = nil
			switch member.kind {
			case .string(let text):
				key = text
			case .pair(let pair):
				key = pair.key
			case .infix(let reference, let left, _) where reference.canonicalSymbol == "=>":
				if case .string(let text) = left.kind {
					key = text
				}
			default:
				break
			}
			guard let key else {
				return nil
			}
			keys.append(key)
		}
		return keys
	}

	/// Parses the declaration of a name without a sigil, as in `my \x = 3`;
	/// the cursor is on the backslash.
	///
	/// The name is declared before the initializer is read, which may
	/// already say it. Whatever the operator, the initializer takes the
	/// whole list that follows.
	mutating func parseTermDeclaration(scope: DeclarationScope, type: TypeConstraint?, start: Int) throws -> TermResult {
		let nameStart = lexer.position + 1
		guard var nameEnd = lexer.identifierEnd(from: nameStart) else {
			throw makeError(.malformed(what: scope.rawValue), at: lexer.position)
		}
		if scope == .our {
			throw notYetImplemented("Names without a sigil declared with 'our'", at: start)
		}
		var name = lexer.source.text(in: nameStart..<nameEnd)
		if lexer.scalar(at: nameEnd) == ":", let declared = try declareSymbolTerm(word: name, colonAt: nameEnd, start: start) {
			// `my \term:<x²> = …`: the symbol is a term from here on and
			// stands for the value declared under the name of the term.
			name = declared.name
			nameEnd = declared.end
		}
		let nameRange = SourceRange(nameStart, nameEnd)
		lexer.position = nameEnd
		try declare(.term(TermSymbol(name: name, nameRange: nameRange, scope: .my, role: .lexical)))

		try lexer.skipWhitespace()
		guard let match = operators.longestMatch(.infix, in: lexer.scalars, at: lexer.position),
			match.entry.symbol == "=" || match.entry.symbol == ":=" || match.entry.symbol == ".="
		else {
			throw makeError(
				.custom(
					typeName: "X::Syntax::Term::MissingInitializer", fields: [],
					message: "Term definition requires an initializer"),
				at: nameEnd)
		}
		let operatorStart = lexer.position
		lexer.advance(match.length)
		let initializer: Initializer
		if match.entry.symbol == ".=" {
			// The method is called on the type of the declaration; a name
			// declared without one may stand for anything.
			initializer = .assign(
				try parseTypeMethodInitializer(type: type, defaultType: "Mu", operatorStart: operatorStart))
		} else {
			let value = try parseExpression(tighterThan: .listPrefix, afterInfix: true)
			initializer = match.entry.symbol == "=" ? .assign(value) : .bind(value)
		}
		let declaration = TermDeclaration(
			scope: scope, type: type, name: name, nameRange: nameRange, initializer: initializer)
		return TermResult(
			expression: Expr(kind: .termDeclaration(declaration), range: SourceRange(start, lexer.position)),
			acceptsPostfix: false)
	}

	/// Parses a constant; the cursor is just past the keyword `constant`.
	///
	/// What is declared is a name without a sigil (with or without a
	/// backslash in front of it), a variable without a twigil, or a sigil
	/// alone. A name is declared once the initializer has been read: the
	/// initializer cannot use the constant it defines.
	/// - Parameters:
	///   - scope: The declarator in front of the keyword, if any.
	///   - type: The type between the declarator and the keyword, if any.
	mutating func parseConstantDeclaration(
		scope: DeclarationScope?,
		type: TypeConstraint?,
		start: Int
	) throws -> TermResult {
		let keywordEnd = lexer.position
		let keywordStart = keywordEnd - "constant".unicodeScalars.count
		if scope == nil || scope == .our {
			// Without `my` a constant belongs to the package, and the
			// body of a role has none.
			try checkPackageScope(scope, declaring: "constant", at: keywordEnd)
		}
		let missingInitializer = SyntaxError.Kind.missing(what: "initializer on constant declaration")
		try lexer.skipWhitespace()
		let target: ConstantTarget
		if let sigil = Sigil(scalar: lexer.peek()) {
			if let variable = lexer.scanVariable() {
				if variable.twigil == .accessor {
					// A constant with a method of the class is a form of
					// its own, which does not exist.
					let feature = "Constants with a '.' twigil"
					throw makeError(
						.custom(
							typeName: "X::Comp::NYI",
							fields: [SyntaxError.Field("feature", .string(feature))],
							message: "\(feature) not yet implemented. Sorry."),
						at: lexer.position)
				}
				if variable.twigil == .compileTime {
					// A name of the program's own is a constant like any
					// other; the names in capitals belong to the language,
					// which gives them their values itself.
					if !variable.name.unicodeScalars.contains(where: { $0.properties.isLowercase }) {
						let feature = "Constants with a '?' twigil"
						throw makeError(
							.custom(
								typeName: "X::Comp::NYI",
								fields: [SyntaxError.Field("feature", .string(feature))],
								message: "\(feature) not yet implemented. Sorry."),
							at: lexer.position)
					}
				} else if let twigil = variable.twigil {
					// A value that never changes has no use for what a twigil promises.
					let additional = twigil == .dynamic
						? " because values cannot be constant and dynamic at the same time" : ""
					throw makeError(
						.custom(
							typeName: "X::Syntax::Variable::Twigil",
							fields: [
								SyntaxError.Field("twigil", .string(twigil.rawValue)),
								SyntaxError.Field("name", .string(variable.text)),
								SyntaxError.Field("what", .string("constant")),
								SyntaxError.Field("scope", .string("")),
								SyntaxError.Field("additional", .string(additional)),
							],
							message: "Cannot use a '\(twigil.rawValue)' twigil on a '\(variable.text)' constant\(additional)."),
						at: lexer.position)
				}
				if variable.isQualified {
					throw notYetImplemented("Constants with a package in their name", at: variable.range.lowerBound)
				}
				if sigil == .code && lexer.peek() == ":" && CharacterClass.isOne(lexer.peek(1), of: "<«["),
					let named = try operatorVariable(variable, addsOperator: true)
				{
					// `constant &infix:<x> = …`: the operator is known from
					// here on, and the constant holds the code behind it.
					target = .variable(named)
				} else {
					target = .variable(variable)
				}
			} else if sigil != .code && endsAnonymousVariable(at: lexer.position + 1) {
				lexer.advance()
				target = .anonymous(sigil)
			} else {
				throw makeError(.malformed(what: "constant"), at: keywordEnd)
			}
			if type != nil && (sigil == .array || sigil == .hash) {
				// The sigil already says what the value is; a type on top
				// of it would be the type of its elements.
				throw makeError(
					.custom(
						typeName: "X::ParametricConstant", fields: [],
						message: "Parameterization of constants is forbidden"),
					at: keywordStart)
			}
		} else {
			if lexer.peek() == "\\" {
				lexer.advance()
			}
			let nameStart = lexer.position
			guard let word = lexer.peekIdentifier() else {
				throw makeError(missingInitializer, at: keywordEnd)
			}
			if lexer.scalar(at: word.end) == ":" && lexer.scalar(at: word.end + 1) == ":" {
				// A constant is declared where it stands, under one word.
				throw makeError(missingInitializer, at: word.end)
			}
			if lexer.scalar(at: word.end) == ":" {
				// `constant \term:<x> = …`: a term spelled with a symbol.
				guard let declared = try declareSymbolTerm(word: word.text, colonAt: word.end, start: nameStart) else {
					throw notYetImplemented("Constants with an adverb in their name", at: nameStart)
				}
				target = .term(name: declared.name, nameRange: SourceRange(nameStart, declared.end))
				lexer.position = declared.end
			} else {
				target = .term(name: word.text, nameRange: SourceRange(nameStart, word.end))
				lexer.position = word.end
			}
		}

		var export: ExportTrait? = nil
		while true {
			var probe = lexer
			try probe.skipWhitespace()
			guard let trait = probe.peekIdentifier(), Parser.traitKeywords.contains(trait.text) else {
				break
			}
			let traitStart = probe.position
			probe.position = trait.end
			try probe.skipWhitespace()
			guard trait.text == "is", isKeywordEnd(at: trait.end), let written = probe.peekIdentifier(),
				written.text == "export", !CharacterClass.isOne(lexer.scalar(at: written.end), of: ":<[")
			else {
				throw notYetImplemented("Traits on constants", at: traitStart)
			}
			lexer.position = written.end
			export = try parseExportTrait(traitStart: traitStart, adding: export)
		}

		let nameEnd = lexer.position
		try lexer.skipWhitespace()
		guard let match = operators.longestMatch(.infix, in: lexer.scalars, at: lexer.position),
			match.entry.symbol == "=" || match.entry.symbol == ":=" || match.entry.symbol == ".="
		else {
			throw makeError(missingInitializer, at: nameEnd)
		}
		let operatorStart = lexer.position
		lexer.advance(match.length)
		let initializer: Initializer
		switch match.entry.symbol {
		case ".=":
			// The method is called on the type in front of the keyword;
			// a constant without one may hold anything.
			initializer = .assign(
				try parseTypeMethodInitializer(type: type, defaultType: "Mu", operatorStart: operatorStart))
		case ":=":
			initializer = .bind(try parseExpression(tighterThan: .listPrefix, afterInfix: true))
		default:
			initializer = .assign(try parseExpression(tighterThan: .listPrefix, afterInfix: true))
		}
		switch target {
		case .term(let name, let nameRange):
			try declare(.term(TermSymbol(name: name, nameRange: nameRange, scope: scope ?? .our, role: .constant)))
			if case .assign(let value) = initializer {
				constantInitializers[name] = value
			}
		case .variable(let variable):
			if variable.sigil == .code {
				aliasOperator(named: variable.name, to: initializer)
			}
			try declare(.constantVariable(scope: scope, variable: variable))
			if case .assign(let value) = initializer {
				constantInitializers[variable.text] = value
			}
		case .anonymous:
			// Nothing could name it.
			break
		}
		let declaration = ConstantDeclaration(
			scope: scope, type: type, target: target, initializer: initializer, export: export)
		if case .term(let name, _) = target, case .assign(let value) = initializer, case .typeName(let typeName) = value.kind {
			// Another name of a type: a class can name it as a parent.
			environment.constantDeclared(name, asType: typeName)
		}
		if let literal = declaration.literal {
			// Whoever meets the name later can tell what the constant is.
			switch target {
			case .term(let name, _):
				environment.constantDeclared(name, as: literal)
			case .variable(let variable):
				environment.constantDeclared(variable.text, as: literal)
			case .anonymous:
				break
			}
		}
		return TermResult(
			expression: Expr(kind: .constantDeclaration(declaration), range: SourceRange(start, lexer.position)),
			acceptsPostfix: false)
	}
}
