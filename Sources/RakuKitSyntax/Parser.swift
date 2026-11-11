// The parser: entry points, statements and blocks.

/// A hand-written parser for Raku source.
///
/// Statements and terms are parsed by recursive descent; expressions by an
/// operator-precedence parser driven by ``operators``, which is plain data
/// and can change while the program is being read.
///
/// A parser reads one source once. Errors are reported as ``ParseFailure``.
public struct Parser {
	/// The operators in effect at the cursor. A block restores the table it
	/// started with when it closes.
	public var operators: OperatorTable

	/// Warnings collected so far; they do not make the program invalid.
	public internal(set) var worries: [SyntaxError] = []

	/// Errors that did not stop the parse; they make the program invalid and
	/// are reported when the parse ends.
	var sorrows: [SyntaxError] = []

	var lexer: Lexer

	let environment: any CompilationEnvironment

	/// The offset just past a closing brace that ends its line. A statement
	/// that ends there needs no semicolon, and no infix operator is looked
	/// for after it.
	var statementEndMark = -1

	/// Variables whose initializer is being parsed, written with their sigil.
	var initializingVariables: [String] = []

	/// Creates a parser.
	/// - Parameters:
	///   - source: The text to parse.
	///   - environment: The compiler's view of scopes, declarations and names.
	///   - operators: The operator table to start with.
	public init(source: Source, environment: any CompilationEnvironment, operators: OperatorTable = .standard) {
		self.lexer = Lexer(source: source)
		self.environment = environment
		self.operators = operators
	}

	/// The source being parsed.
	public var source: Source {
		return lexer.source
	}

	/// Parses program text in one call.
	/// - Parameters:
	///   - text: The program text.
	///   - name: The name shown in diagnostics.
	///   - environment: The compiler's view of scopes, declarations and names.
	///   - operators: The operator table to start with.
	/// - Returns: The syntax tree.
	/// - Throws: ``ParseFailure`` for a syntax error; errors thrown by the environment pass through.
	public static func parse(
		_ text: String,
		name: String = "-e",
		environment: any CompilationEnvironment,
		operators: OperatorTable = .standard
	) throws -> Program {
		var parser = Parser(source: Source(text, name: name), environment: environment, operators: operators)
		return try parser.parseProgram()
	}

	/// Parses the rest of the source as a list of statements.
	/// - Returns: The syntax tree.
	/// - Throws: ``ParseFailure`` for a syntax error; errors thrown by the environment pass through.
	public mutating func parseProgram() throws -> Program {
		let start = lexer.position
		var statements: [Statement] = []
		while let statement = try parseNextStatement() {
			statements.append(statement)
		}
		return Program(statements: statements, range: SourceRange(start, lexer.position))
	}

	/// Parses the next statement of the source and its terminator.
	///
	/// Calling this in a loop gives the same statements as ``parseProgram()``
	/// and lets the caller act between statements, for example to change
	/// ``operators``.
	/// - Returns: The statement, or nil at the end of the source.
	/// - Throws: ``ParseFailure`` for a syntax error; errors thrown by the environment pass through.
	public mutating func parseNextStatement() throws -> Statement? {
		do {
			if let statement = try parseListedStatement() {
				return statement
			}
			if !lexer.isAtEnd {
				// A statement list stops at a closing bracket; at the top level nothing opened one.
				throw makeError(.confused(reason: "Unexpected closing bracket"), at: lexer.position)
			}
			if let failure = ParseFailure(sorrows: sorrows, worries: worries) {
				throw failure
			}
			return nil
		} catch let panic as SyntaxError {
			throw ParseFailure(panic: panic, sorrows: sorrows, worries: worries)
		}
	}

	// MARK: Diagnostics

	func makeError(_ kind: SyntaxError.Kind, at position: Int) -> SyntaxError {
		return SyntaxError(kind, at: position, in: lexer.source)
	}

	/// The error for a construct of the language that is not handled yet.
	func notYetImplemented(_ feature: String, at position: Int) -> SyntaxError {
		return makeError(.notYetImplemented(feature: feature), at: position)
	}

	// MARK: Statement lists

	/// Parses statements up to the end of the source or a closing bracket, which is left for the caller.
	mutating func parseStatementList() throws -> [Statement] {
		var statements: [Statement] = []
		while let statement = try parseListedStatement() {
			statements.append(statement)
		}
		return statements
	}

	/// Parses one statement of a list and its terminator.
	/// - Returns: The statement, or nil at the end of the source or in front of a closing bracket.
	mutating func parseListedStatement() throws -> Statement? {
		while true {
			try lexer.skipWhitespace()
			if lexer.isAtEnd || Parser.isClosingBracket(lexer.peek()) {
				return nil
			}
			if lexer.peek() == ";" {
				lexer.advance()
			} else {
				break
			}
		}
		let statement = try parseStatement()
		try finishStatement()
		return statement
	}

	static func isClosingBracket(_ scalar: Unicode.Scalar) -> Bool {
		return scalar == ")" || scalar == "]" || scalar == "}"
	}

	/// Consumes what ends a statement: a semicolon, or nothing in front of a
	/// closing bracket, at the end of the source, and after a block whose
	/// closing brace ends its line.
	mutating func finishStatement() throws {
		if lexer.position == statementEndMark {
			return
		}
		let end = lexer.position
		try lexer.skipWhitespace()
		if lexer.isAtEnd || Parser.isClosingBracket(lexer.peek()) {
			return
		}
		if lexer.peek() == ";" {
			lexer.advance()
			return
		}
		lexer.position = end
		throw try unterminatedStatementError()
	}

	/// Words that would continue a statement as its modifier.
	static let statementModifiers: Set<String> = [
		"if", "unless", "while", "until", "for", "given", "when", "with", "without",
	]

	/// Statement keywords that are not modifiers; meeting one after an
	/// expression means the previous statement lacks its semicolon.
	static let statementOpeners: Set<String> = ["loop", "repeat"]

	/// Chooses the error for text that follows a complete statement without a terminator.
	func unterminatedStatementError() throws -> SyntaxError {
		let end = lexer.position
		var probe = lexer
		let skipped = try probe.skipWhitespace()
		let next = probe.peek()

		if let word = probe.peekIdentifier(), isKeywordEnd(at: word.end) {
			if Parser.statementModifiers.contains(word.text) {
				return notYetImplemented("The statement modifier '\(word.text)'", at: probe.position)
			}
			if Parser.statementOpeners.contains(word.text) {
				return makeError(.confused(reason: "Missing semicolon"), at: end)
			}
		}
		if end > 0 && lexer.scalar(at: end - 1) == "}" {
			return makeError(.confused(reason: "Strange text after block (missing semicolon or comma?)"), at: end)
		}
		let startsTerm = CharacterClass.isOne(next, of: "$@'\"") || CharacterClass.isWord(next)
		let startsBracketedTerm = skipped && CharacterClass.isOne(next, of: "([{«.")
		if startsTerm || startsBracketedTerm {
			return makeError(.confused(reason: "Two terms in a row"), at: end)
		}
		if !skipped {
			return makeError(.confused(reason: "Bogus postfix"), at: end)
		}
		return makeError(.confused(reason: "Confused"), at: end)
	}

	/// True when a word that ends at `end` can be a keyword there.
	///
	/// A word directly followed by `(` is a routine call, a word followed by
	/// `=>` is the key of a pair, and a backslash, an apostrophe or a hyphen
	/// continues it into something that is not the keyword.
	func isKeywordEnd(at end: Int) -> Bool {
		let next = lexer.scalar(at: end)
		if CharacterClass.isOne(next, of: "(\\'-") {
			return false
		}
		return !isFollowedByFatArrow(at: end)
	}

	/// True when only space on the same line separates `index` from a `=>`.
	func isFollowedByFatArrow(at index: Int) -> Bool {
		var position = index
		while CharacterClass.isHorizontalWhitespace(lexer.scalar(at: position)) {
			position += 1
		}
		return lexer.scalar(at: position) == "=" && lexer.scalar(at: position + 1) == ">"
	}

	// MARK: Statements

	mutating func parseStatement() throws -> Statement {
		let start = lexer.position
		if lexer.peek() == "{" {
			// Braces at the start of a statement are a block that runs where
			// it stands, unless the statement goes on: then the block is the
			// first term of an expression.
			let block = try parseBlock()
			if try !blockContinuesAsExpression() {
				return Statement(kind: .block(block), range: block.range)
			}
			let value = try blockValue(block)
			let expression = try parseExpression(leading: TermResult(expression: value))
			return Statement(kind: .expression(expression), range: expression.range)
		}
		if let word = lexer.peekIdentifier(), word.text == "if" || word.text == "unless" {
			if lexer.scalar(at: word.end) == "(" {
				// Read as a routine call, which is never what was meant.
				let sorrow = makeError(.keywordAsFunction(word: word.text, needParens: false), at: word.end)
				sorrows.append(sorrow)
				let expression = try parseExpression()
				var probe = lexer
				try probe.skipWhitespace()
				if probe.peek() == "{" {
					throw makeError(
						.adHoc(payload: "Unexpected block in infix position (two terms in a row)"), at: lexer.position)
				}
				return Statement(kind: .expression(expression), range: expression.range)
			}
			if isKeywordEnd(at: word.end) {
				lexer.position = word.end
				return try parseConditional(keyword: word.text, start: start)
			}
		}
		let expression = try parseExpression()
		return Statement(kind: .expression(expression), range: expression.range)
	}

	/// Parses an `if` or `unless` statement; the cursor is just past the keyword.
	mutating func parseConditional(keyword: String, start: Int) throws -> Statement {
		let isUnless = keyword == "unless"
		var branches: [ConditionalBranch] = []
		var elseBlock: Block? = nil
		var branchKeyword: ConditionalKeyword = isUnless ? .unless : .`if`
		var branchStart = start

		while true {
			let condition = try parseExpression()
			let body = try parseRequiredBlock()
			branches.append(
				ConditionalBranch(
					keyword: branchKeyword, condition: condition, body: body,
					range: SourceRange(branchStart, lexer.position)))

			// `elsif` and `else` may follow on a later line; when neither
			// does, the statement ends right after the block.
			let afterBlock = lexer.position
			try lexer.skipWhitespace()
			guard let word = lexer.peekIdentifier(), word.text == "elsif" || word.text == "else" else {
				lexer.position = afterBlock
				break
			}
			if isUnless {
				throw makeError(.unlessElse(keyword: word.text), at: word.end)
			}
			if word.text == "elsif" {
				branchStart = lexer.position
				branchKeyword = .elsif
				lexer.position = word.end
				continue
			}
			lexer.position = word.end
			var probe = lexer
			try probe.skipWhitespace()
			if let following = probe.peekIdentifier(), following.text == "if" {
				throw makeError(.malformedElsif(what: "else if"), at: following.end)
			}
			elseBlock = try parseRequiredBlock()
			break
		}
		let conditional = Conditional(branches: branches, elseBlock: elseBlock)
		return Statement(kind: .conditional(conditional), range: SourceRange(start, lexer.position))
	}

	/// Parses the block a statement keyword requires.
	mutating func parseRequiredBlock() throws -> Block {
		let end = lexer.position
		try lexer.skipWhitespace()
		guard lexer.peek() == "{" else {
			throw makeError(.missing(what: "block"), at: end)
		}
		return try parseBlock()
	}

	/// Parses a block in a scope of its own; the cursor is on its opening brace.
	mutating func parseBlock() throws -> Block {
		let scope = environment.enterScope(.block)
		let block = try parseBraces(scope: scope)
		environment.leaveScope()
		return block
	}

	/// Parses the braces of a block and the statements between them; the
	/// cursor is on the opening brace. The scope the statements belong to is
	/// already open and stays open.
	mutating func parseBraces(scope: ScopeID) throws -> Block {
		let start = lexer.position
		lexer.advance()
		let outerOperators = operators
		let statements = try parseStatementList()
		guard lexer.peek() == "}" else {
			throw makeError(.missing(what: "block"), at: lexer.position)
		}
		lexer.advance()
		operators = outerOperators
		markStatementEnd()
		return Block(statements: statements, scope: scope, range: SourceRange(start, lexer.position))
	}

	/// Records the cursor as a statement end when nothing but space or a
	/// comment follows the closing brace on its line.
	mutating func markStatementEnd() {
		var index = lexer.position
		while CharacterClass.isHorizontalWhitespace(lexer.scalar(at: index)) {
			index += 1
		}
		let next = lexer.scalar(at: index)
		let endsLine = index >= lexer.source.count || CharacterClass.isVerticalWhitespace(next)
		let startsLineComment = next == "#" && lexer.scalar(at: index + 1) != "`"
		if endsLine || startsLineComment {
			statementEndMark = lexer.position
		}
	}

	/// True when the text after a block at the start of a statement continues
	/// the block into an expression: a postfix directly after the closing
	/// brace, or an infix operator. The cursor is just past the brace.
	func blockContinuesAsExpression() throws -> Bool {
		if lexer.position == statementEndMark {
			return false
		}
		if CharacterClass.isOne(lexer.peek(), of: ".([{<") {
			return true
		}
		var probe = lexer
		try probe.skipWhitespace()
		return infixOperator(at: probe.position) != nil
	}
}
