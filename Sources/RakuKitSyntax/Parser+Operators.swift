// Operators a program declares, reductions, routines used as infix
// operators, and pairs passed to an operator or a call.
//
// Everything here is seldom written. Each form is parsed by a function of
// its own that is never inlined, so that its locals are no part of the
// frames of the expression parser, which stay on the stack through every
// nested term.

extension Parser {
	// MARK: Declared operators

	/// The operator a routine declaration names.
	struct DeclaredOperator {
		/// The name of the routine, spelled the way a use of the operator looks for it.
		var name: String
		/// The offset just past the name.
		var end: Int
		var category: OperatorCategory
		/// The symbol the table knows the operator by.
		var symbol: String
		/// The declaration added the operator to the table.
		var isNew: Bool
	}

	/// The traits that say how a declared operator binds.
	static let operatorTraitWords: Set<String> = ["tighter", "looser", "equiv", "assoc"]

	/// Reads the name of a routine that is an operator, as in
	/// `infix:<+>` and `circumfix:<[ ]>`, and makes the operator known from
	/// here to the end of the block; the cursor is on the word of the
	/// category and is not moved.
	///
	/// A new infix operator binds like `+`, a new prefix operator like the
	/// prefix `-`, a new postfix operator like `++`. A routine for an
	/// operator the table has leaves the operator as it is.
	/// - Returns: The operator, or nil when the word is no category or no
	///   symbol in brackets follows it.
	@inline(never)
	mutating func declareOperator(named word: IdentifierToken) throws -> DeclaredOperator? {
		guard let category = OperatorCategory(rawValue: word.text),
			let written = operatorSymbol(category: category, colonAt: word.end)
		else {
			return nil
		}
		let entry: OperatorEntry
		switch category {
		case .infix:
			entry = .infix(written.symbol, .additive)
		case .prefix:
			entry = .prefix(written.symbol, .symbolicUnary)
		case .postfix:
			entry = .postfix(written.symbol, .autoincrement)
		case .term:
			entry = .term(written.symbol)
		case .circumfix:
			guard let closing = written.closing else {
				throw makeError(.malformed(what: "sub"), at: written.end)
			}
			entry = .circumfix(written.symbol, closing)
		case .postcircumfix:
			throw notYetImplemented("Declarations of postcircumfix operators", at: lexer.position)
		}
		if category != .circumfix && written.closing != nil {
			throw makeError(.malformed(what: "sub"), at: written.end)
		}
		let isNew = operators.entry(category, written.symbol) == nil
		if isNew {
			operators.add(entry)
		}
		operators.markDeclaredInProgram(category, canonicalSymbol: written.symbol)
		if category == .term {
			declaresSymbolTerms = true
		}
		let name = OperatorEntry.routineName(category: category, symbol: written.symbol, closing: written.closing)
		return DeclaredOperator(name: name, end: written.end, category: category, symbol: written.symbol, isNew: isNew)
	}

	/// Reads the symbol after a variable that is declared under the name
	/// of an operator, as in `my &infix:<@@> = …` and the parameter
	/// `&infix:<@@>`; the cursor is just past the word of the category and
	/// ends up past the closing bracket.
	///
	/// The variable holds the code of the operator: a use of the operator
	/// in the scope of the variable calls what the variable holds, since
	/// the call looks for the routine under this very name.
	/// - Parameters:
	///   - variable: The variable as scanned: the sigil and the word.
	///   - addsOperator: The declaration makes the operator known from
	///     here to the end of the block, the way a routine of that name
	///     does. A parameter does not: it only gives other code to an
	///     operator the text around it already has.
	/// - Returns: The variable under the name of the routine, or nil (with
	///   the cursor unmoved) when the word is no category of operators or
	///   no symbol in brackets follows it.
	@inline(never)
	mutating func operatorVariable(_ variable: Variable, addsOperator: Bool) throws -> Variable? {
		guard let named = operatorRoutineName(after: variable) else {
			return nil
		}
		let start = variable.range.lowerBound
		var name = named.name
		var end = named.end
		if addsOperator {
			let word = IdentifierToken(text: variable.name, end: variable.range.upperBound)
			guard let declared = try declareOperator(named: word) else {
				return nil
			}
			name = declared.name
			end = declared.end
		}
		lexer.position = end
		return Variable(sigil: .code, name: name, range: SourceRange(start, end))
	}

	/// Parses the traits that say how a declared operator binds, and the
	/// space after them: `is tighter(…)`, `is looser(…)` and `is equiv(…)`
	/// with an operator named as a routine in the parentheses, and
	/// `is assoc<…>`. The cursor is where a trait would start and stays
	/// there when none of these follows.
	///
	/// Only an operator the declaration added changes; a routine for an
	/// operator that existed leaves it as it was.
	/// - Returns: The associativity the traits give the routine itself, as
	///   `is assoc` and `is equiv` of an infix operator do; nil when none does.
	@inline(never)
	mutating func parseOperatorTraits(of declared: DeclaredOperator) throws -> Associativity? {
		var written: Associativity? = nil
		while let word = lexer.peekIdentifier(), word.text == "is", isKeywordEnd(at: word.end) {
			let traitStart = lexer.position
			var probe = lexer
			probe.position = word.end
			try probe.skipWhitespace()
			guard let trait = probe.peekIdentifier(), Parser.operatorTraitWords.contains(trait.text) else {
				return written
			}
			guard var entry = operators.entry(declared.category, declared.symbol) else {
				return written
			}
			probe.position = trait.end
			if trait.text == "assoc" {
				guard let associativity = Parser.scanAssociativity(&probe) else {
					throw notYetImplemented("Traits on routines", at: traitStart)
				}
				if entry.category == .infix {
					entry.associativity = associativity
					written = associativity
				}
			} else {
				guard let other = try scanOperatorArgument(&probe) else {
					throw notYetImplemented("Traits on routines", at: traitStart)
				}
				switch trait.text {
				case "tighter":
					entry.precedence = other.precedence.tighter
				case "looser":
					entry.precedence = other.precedence.looser
				default:
					entry.precedence = other.precedence
					if entry.category == .infix && other.category == .infix {
						entry.associativity = other.associativity
						written = other.associativity
					}
				}
			}
			if declared.isNew {
				operators.add(entry)
			}
			lexer.position = probe.position
			try lexer.skipWhitespace()
		}
		return written
	}

	/// Reads the argument of `is assoc`: one of the words for an
	/// associativity in angle brackets, or as a string in parentheses.
	/// - Parameter probe: A cursor just past the word `assoc`; it ends up past the argument.
	/// - Returns: The associativity, or nil for anything else.
	static func scanAssociativity(_ probe: inout Lexer) -> Associativity? {
		let opener = probe.peek()
		guard opener == "<" || opener == "(" else {
			return nil
		}
		probe.advance()
		var quote: Unicode.Scalar? = nil
		if opener == "(" {
			guard probe.peek() == "'" || probe.peek() == "\"" else {
				return nil
			}
			quote = probe.peek()
			probe.advance()
		}
		guard let word = probe.scanIdentifier(), let associativity = Associativity(rawValue: word),
			associativity != .unary
		else {
			return nil
		}
		if let quote {
			guard probe.peek() == quote else {
				return nil
			}
			probe.advance()
		}
		guard probe.peek() == (opener == "<" ? ">" : ")") else {
			return nil
		}
		probe.advance()
		return associativity
	}

	/// Reads an operator named as a routine in parentheses, as in
	/// `(&infix:<+>)` and `(&[+])`.
	/// - Parameter probe: A cursor on the opening parenthesis; it ends up past the closing one.
	/// - Returns: The operator, or nil when the parentheses hold anything else or the table has no such operator.
	func scanOperatorArgument(_ probe: inout Lexer) throws -> OperatorEntry? {
		guard probe.peek() == "(" else {
			return nil
		}
		probe.advance()
		try probe.skipWhitespace()
		guard probe.peek() == "&" else {
			return nil
		}
		probe.advance()
		var found: OperatorEntry? = nil
		if probe.peek() == "[" {
			if let match = operators.longestMatch(.infix, in: lexer.scalars, at: probe.position + 1),
				probe.peek(1 + match.length) == "]"
			{
				found = match.entry
				probe.advance(2 + match.length)
			}
		} else if let word = probe.peekIdentifier(), let category = OperatorCategory(rawValue: word.text),
			let written = operatorSymbol(category: category, colonAt: word.end)
		{
			found = operators.entry(category, written.symbol)
			probe.position = written.end
		}
		try probe.skipWhitespace()
		guard let found, probe.peek() == ")" else {
			return nil
		}
		probe.advance()
		return found
	}

	/// True when a postfix operator that the program has declared starts at `index`.
	func declaredPostfixFollows(at index: Int) -> Bool {
		guard let match = operators.longestMatch(.postfix, in: lexer.scalars, at: index) else {
			return false
		}
		return match.entry.isDeclaredInProgram
	}

	/// Reads the symbol of a term declared as a name without a sigil, as
	/// in `my \term:<x²> = …`, and makes the term known from here to the
	/// end of the block.
	/// - Parameters:
	///   - word: The word after the backslash.
	///   - colonAt: The offset just past the word.
	///   - start: Where the declaration starts.
	/// - Returns: The name the value is declared under and the offset just
	///   past the closing bracket, or nil when the word is no category of
	///   operators or no symbol in brackets follows it.
	@inline(never)
	mutating func declareSymbolTerm(word: String, colonAt: Int, start: Int) throws -> (name: String, end: Int)? {
		guard let category = OperatorCategory(rawValue: word),
			let written = operatorSymbol(category: category, colonAt: colonAt)
		else {
			return nil
		}
		guard category == .term, written.closing == nil else {
			// An operator needs code behind it; a value under its name is
			// one only when it is called.
			throw notYetImplemented("Operators declared as names without a sigil", at: start)
		}
		if operators.entry(.term, written.symbol) == nil {
			operators.add(.term(written.symbol))
		}
		operators.markDeclaredInProgram(.term, canonicalSymbol: written.symbol)
		declaresSymbolTerms = true
		let name = OperatorEntry.routineName(category: .term, symbol: written.symbol, closing: nil)
		return (name, written.end)
	}

	/// Parses a term the program declared by its symbol where the symbol
	/// is more than the word it starts with, as in `x²`; the cursor is on
	/// the first character of a word.
	/// - Returns: The term, or nil (with the cursor unmoved) when no such symbol stands there.
	@inline(never)
	mutating func parseDeclaredSymbolTerm() -> TermResult? {
		let start = lexer.position
		guard let match = operators.longestMatch(.term, in: lexer.scalars, at: start), match.entry.isDeclaredInProgram,
			let wordEnd = lexer.identifierEnd(from: start), start + match.length > wordEnd
		else {
			return nil
		}
		lexer.advance(match.length)
		return TermResult(expression: termExpression(match.entry, range: SourceRange(start, lexer.position)))
	}

	/// The node for a term of the table: the term itself; for a term the
	/// program declares, the name it was declared under without a sigil, or
	/// else a call of the routine behind it.
	func termExpression(_ entry: OperatorEntry, range: SourceRange) -> Expr {
		guard entry.isDeclaredInProgram else {
			if let stub = StubKind(rawValue: entry.symbol) {
				return Expr(kind: .stub(stub), range: range)
			}
			return Expr(kind: .term(entry.symbol), range: range)
		}
		let name = Name(entry.routineName)
		if environment.classify(name) == .term {
			return Expr(kind: .termName(name), range: range)
		}
		let arguments = ArgumentList(arguments: [], range: SourceRange(range.upperBound, range.upperBound))
		return Expr(kind: .call(Call(name: Name(entry.routineName), nameRange: range, arguments: arguments)), range: range)
	}

	/// The one-character spelling of the term `...`.
	static let ellipsis: Unicode.Scalar = "\u{2026}"

	/// Parses a term of the operator table that is spelled with symbols,
	/// such as `*` and `!!!`; the cursor is at `start`.
	///
	/// The ellipsis in one character is the term `...` in every respect.
	/// It is not in the table, where the same character is an infix
	/// operator already and a term would only be a second spelling.
	/// - Returns: The term, or nil (with the cursor unmoved) when no such
	///   symbol stands there.
	@inline(never)
	mutating func parseTableTerm(start: Int) throws -> TermResult? {
		guard let match = operators.longestMatch(.term, in: lexer.scalars, at: start) else {
			guard lexer.peek() == Parser.ellipsis else {
				return nil
			}
			lexer.advance()
			if let withMessage = try parseStubMessage(.fail, start: start) {
				return withMessage
			}
			return TermResult(expression: Expr(kind: .stub(.fail), range: SourceRange(start, lexer.position)))
		}
		lexer.advance(match.length)
		if match.entry.symbol == "**" {
			// The expression around the two stars is looked over once more when it is complete.
			sawHyperWhatever = true
		}
		if !match.entry.isDeclaredInProgram, let stub = StubKind(rawValue: match.entry.symbol),
			let withMessage = try parseStubMessage(stub, start: start)
		{
			return withMessage
		}
		return TermResult(expression: termExpression(match.entry, range: SourceRange(start, lexer.position)))
	}

	/// True when the word at `index` is an infix operator and nothing
	/// more: an operator spelled as a word, such as `X` and `xx`, with no
	/// longer word around it and no `::` after it. In `X::AdHoc.new` the
	/// letter starts the name of a type.
	@inline(never)
	mutating func wordIsInfix(at index: Int) -> Bool {
		guard let match = infixOperator(at: index), let wordEnd = lexer.identifierEnd(from: index) else {
			return false
		}
		if index + match.length < wordEnd {
			return false
		}
		return !(lexer.scalar(at: wordEnd) == ":" && lexer.scalar(at: wordEnd + 1) == ":")
	}

	/// Parses what one of the terms `...`, `!!!` and `???` is told to say,
	/// as in `!!! "not yet"`; the cursor is just past the term.
	///
	/// The term takes arguments like a routine called without parentheses,
	/// or in parentheses directly behind it, and the first of them is the
	/// text; the others are read and dropped.
	///
	/// Only what plainly starts a value is taken for an argument: a
	/// string, a number, a variable, a pair with a colon, parentheses, and
	/// a word that is neither an operator nor the keyword of a statement
	/// modifier.
	/// - Returns: The term with its text, or nil (with the cursor unmoved)
	///   when the term stands alone.
	@inline(never)
	mutating func parseStubMessage(_ kind: StubKind, start: Int) throws -> TermResult? {
		let end = lexer.position
		var probe = lexer
		let hasSpace = CharacterClass.isWhitespace(probe.peek())
		if hasSpace {
			try probe.skipWhitespace()
		}
		let next = probe.peek()
		let after = probe.peek(1)
		var takesArguments = next == "("
		if hasSpace && !takesArguments {
			if next == "'" || next == "\"" || CharacterClass.isDigit(next) {
				takesArguments = true
			} else if Sigil(scalar: next) != nil {
				takesArguments = CharacterClass.isIdentifierStart(after) || after == "*"
			} else if next == ":" {
				takesArguments = CharacterClass.isIdentifierStart(after) || after == "!"
			} else if CharacterClass.isIdentifierStart(next) {
				lexer.position = probe.position
				takesArguments = !isAtListEnd() && !wordIsInfix(at: probe.position)
				lexer.position = end
			}
		}
		guard takesArguments else {
			return nil
		}
		let arguments: [Argument]
		var acceptsPostfix = false
		if !hasSpace {
			arguments = try parseParenthesizedArguments(pairsAreValues: true).arguments
			acceptsPostfix = true
		} else {
			lexer.position = probe.position
			let expression = try parseExpression(tighterThan: .listPrefix)
			arguments = try self.arguments(from: expression, pairsAreValues: true)
		}
		var message: Expr? = nil
		for argument in arguments {
			if case .positional(let value) = argument {
				message = value
				break
			}
		}
		let range = SourceRange(start, lexer.position)
		let symbolRange = SourceRange(start, end)
		guard let message else {
			// Empty parentheses say nothing: the term as it is alone.
			return TermResult(expression: Expr(kind: .stub(kind), range: symbolRange), acceptsPostfix: acceptsPostfix)
		}
		return TermResult(
			expression: Expr(kind: .stubWithMessage(kind, message), range: range), acceptsPostfix: acceptsPostfix)
	}

	/// Parses delimiters a program has declared around an expression; the
	/// cursor is where the opening one would stand.
	///
	/// The routine behind the delimiters is called with one argument: the
	/// list of what stands between them.
	/// - Returns: The call, or nil (with the cursor unmoved) when no declared opening delimiter stands there.
	@inline(never)
	mutating func parseDeclaredCircumfix() throws -> TermResult? {
		let start = lexer.position
		guard let match = operators.longestMatch(.circumfix, in: lexer.scalars, at: start),
			match.entry.isDeclaredInProgram, let closing = match.entry.closing,
			let stopper = closing.unicodeScalars.first
		else {
			return nil
		}
		let line = lexer.source.line(at: start)
		lexer.advance(match.length)
		let outerStopper = expressionStopper
		expressionStopper = .scalar(stopper)
		try lexer.skipWhitespace()
		var statements: [Statement] = []
		if !lexer.matches(closing) {
			let expression = try parseExpression()
			statements = [Statement(kind: .expression(expression), range: expression.range)]
			try lexer.skipWhitespace()
		}
		expressionStopper = outerStopper
		guard lexer.matches(closing) else {
			throw makeError(.failGoal(dba: "circumfix", goal: "'\(closing)'", lineReal: line), at: lexer.position)
		}
		let contentRange = SourceRange(start + match.length, lexer.position)
		lexer.advance(closing.unicodeScalars.count)
		let range = SourceRange(start, lexer.position)
		let content = Expr(kind: .parentheses(statements), range: contentRange)
		let call = Call(
			name: Name(match.entry.routineName), nameRange: range,
			arguments: ArgumentList(arguments: [.positional(content)], range: contentRange))
		return TermResult(expression: Expr(kind: .call(call), range: range))
	}

	// MARK: Routines as infix operators

	/// The routine named in square brackets at `position`, as in
	/// `[&atan2]`, as an infix operator that binds like `+`.
	///
	/// A plain name, with or without packages, is read, and the routine of
	/// an operator named by its category and symbol, as in `[&infix:<+>]`.
	/// - Parameter position: Where the opening bracket stands; `&` follows it.
	/// - Returns: The operator, or nil when the brackets hold anything else.
	func infixedFunction(at position: Int) -> InfixMatch? {
		guard var end = lexer.identifierEnd(from: position + 2) else {
			return nil
		}
		if let category = OperatorCategory(rawValue: lexer.source.text(in: (position + 2)..<end)),
			let named = operatorRoutineName(category: category, colonAt: end)
		{
			// The symbol is the name the routine of the operator is known
			// by, whatever brackets the source wrote around it.
			guard lexer.scalar(at: named.end) == "]" else {
				return nil
			}
			let entry = OperatorEntry(
				category: .infix, symbol: "&" + named.name, precedence: .additive, associativity: .left,
				role: .infixedFunction)
			return InfixMatch(entry: entry, length: named.end + 1 - position, assignmentBase: nil)
		}
		while lexer.scalar(at: end) == ":" && lexer.scalar(at: end + 1) == ":",
			let next = lexer.identifierEnd(from: end + 2)
		{
			end = next
		}
		guard lexer.scalar(at: end) == "]" else {
			return nil
		}
		let entry = OperatorEntry(
			category: .infix, symbol: lexer.source.text(in: (position + 1)..<end), precedence: .additive,
			associativity: .left, role: .infixedFunction)
		return InfixMatch(entry: entry, length: end + 1 - position, assignmentBase: nil)
	}

	/// The name of the routine an operator made by ``infixedFunction(at:)`` stands for.
	static func infixedFunctionName(_ symbol: String) -> String {
		var name = String.UnicodeScalarView()
		name.append(contentsOf: symbol.unicodeScalars.dropFirst())
		return String(name)
	}

	/// The node for a routine used as an infix operator: a call of the
	/// routine with the two operands.
	/// - Parameter reference: The operator as ``infixedFunction(at:)`` made it; its range covers the brackets.
	@inline(never)
	static func infixedFunctionCall(_ reference: OperatorReference, _ left: Expr, _ right: Expr) -> Expr {
		let range = left.range.union(right.range)
		let name = Name(parts: Name.split(infixedFunctionName(reference.symbol)))
		let nameRange = SourceRange(reference.range.lowerBound + 2, reference.range.upperBound - 1)
		let arguments = ArgumentList(arguments: [.positional(left), .positional(right)], range: range)
		return Expr(kind: .call(Call(name: name, nameRange: nameRange, arguments: arguments)), range: range)
	}

	// MARK: Methods called on every element

	/// The name of the routine that calls a method on every element of a value.
	static let hyperMethodRoutine = "METAOP_HYPER_METHOD"

	/// Where the dot of a method called on every element stands, when
	/// doubled closing angle brackets or a closing guillemet at `index`
	/// are followed by a dot and a name, as in `>>.abs`; nil otherwise.
	func hyperMethodDot(at index: Int) -> Int? {
		var dot = index + 1
		let first = lexer.scalar(at: index)
		if first == ">" {
			guard lexer.scalar(at: index + 1) == ">" else {
				return nil
			}
			dot = index + 2
		} else if first != "»" {
			return nil
		}
		guard lexer.scalar(at: dot) == ".", CharacterClass.isIdentifierStart(lexer.scalar(at: dot + 1)) else {
			return nil
		}
		return dot
	}

	/// Parses a method called on every element of the term in front of
	/// it, as in `@a>>.abs` and `@a».abs`; the cursor is on the angle
	/// brackets or the guillemet.
	///
	/// Every other postfix operation may stand after the marks as well: a
	/// postfix operator, a subscript, a call, and whatever may follow a
	/// dot, as in `@a»++`, `@a>>[0]` and `@a».&f`.
	/// - Returns: The operation, or nil (with the cursor unmoved) when
	///   no such marks stand at the cursor.
	@inline(never)
	mutating func parseHyperPostfix() throws -> PostfixOperation? {
		let start = lexer.position
		let marks = hyperMarks(at: start)
		guard marks.length > 0, !marks.pointsLeft else {
			return nil
		}
		if let dot = hyperMethodDot(at: start) {
			lexer.position = dot + 1
			let suffix = try parseMethodCallSuffix(dotStart: start)
			if suffix.qualifier == nil {
				return PostfixOperation.hyperMethodCall(suffix)
			}
			return PostfixOperation.hyper(.methodCall(suffix))
		}
		lexer.position = start + marks.length
		// Whitespace hidden with a backslash between the marks and what
		// they apply changes nothing, as in `@a»\ .++`.
		try lexer.skipHiddenWhitespace()
		if let power = parseHyperPower() {
			return .hyper(power)
		}
		if let subscripted = try parseHyperSubscript() {
			return .hyper(subscripted)
		}
		if let operation = try parseAttachedPostfix(afterNumber: false) {
			return .hyper(operation)
		}
		let next = lexer.peek()
		if CharacterClass.isWhitespace(next) {
			throw makeError(.missing(what: "postfix"), at: lexer.position)
		}
		if CharacterClass.isIdentifierStart(next) {
			throw makeError(.missing(what: "dot on method call"), at: lexer.position)
		}
		throw makeError(.malformed(what: "postfix"), at: lexer.position)
	}

	/// Parses a positional subscript after the marks that apply what
	/// follows to every element, with or without a dot in front of it, as
	/// in `@a»[0]` and `@a».[1;1]`.
	/// - Returns: The operation, or nil (with the cursor unmoved) when no
	///   bracket stands there.
	@inline(never)
	mutating func parseHyperSubscript() throws -> PostfixOperation? {
		let start = lexer.position
		let hasDot = lexer.peek() == "."
		guard lexer.peek(hasDot ? 1 : 0) == "[" else {
			return nil
		}
		if hasDot {
			lexer.advance()
		}
		return try parseSubscript(start: start)
	}

	/// Reads raised digits after the marks that apply what follows to
	/// every element, with or without a dot in front of them, as in
	/// `@a»²` and `@a».²`: every element is raised to that power.
	/// - Returns: The operation, or nil (with the cursor unmoved) when no
	///   raised digit stands there.
	@inline(never)
	mutating func parseHyperPower() -> PostfixOperation? {
		let start = lexer.position
		if lexer.peek() == "." {
			lexer.advance()
		}
		let digitsStart = lexer.position
		guard let entry = operators.entry(.infix, "**"), let exponent = scanSuperscriptExponent() else {
			lexer.position = start
			return nil
		}
		return .power(entry, exponent: exponent, range: SourceRange(digitsStart, lexer.position))
	}

	/// Parses code called with the term in front of it as its first
	/// argument: `.&` and a block, or an expression in parentheses that
	/// gives the code, and after either the further arguments in
	/// parentheses, as in `$x.&{ $_ + 1 }` and `$x.&(&f)(2)`. The cursor
	/// is on the dot.
	@inline(never)
	mutating func parseCodeCall(dotStart: Int) throws -> PostfixOperation {
		lexer.advance(2)
		let callee: Expr
		if lexer.peek() == "{" {
			let block = try parseBlock()
			callee = Expr(kind: .block(block), range: block.range)
		} else {
			callee = try parseParenthesizedTerm(runsStatements: true).expression
		}
		var arguments = ArgumentList(arguments: [], range: SourceRange(lexer.position, lexer.position))
		if lexer.peek() == "(" {
			arguments = try parseParenthesizedArguments()
		}
		return .codeCall(callee: callee, arguments: arguments, range: SourceRange(dotStart, lexer.position))
	}

	/// Parses code held by a variable and called like a method, with the
	/// term in front of the dot as its first argument, as in `21.$m()`,
	/// `$x.$m` and `$x.$m: 1, 2`. The cursor is on the dot.
	///
	/// The arguments follow the way they follow the name of a method: in
	/// parentheses directly after the variable, or after a colon and space.
	/// - Returns: The call, or nil (with the cursor unmoved) when no
	///   variable follows the dot.
	@inline(never)
	mutating func parseVariableCodeCall(dotStart: Int) throws -> PostfixOperation? {
		lexer.advance()
		guard let variable = lexer.scanVariable(), variable.sigil == .scalar else {
			lexer.position = dotStart
			return nil
		}
		let callee = try variableReference(variable)
		var arguments = ArgumentList(arguments: [], range: SourceRange(lexer.position, lexer.position))
		if lexer.hidesWhitespace(at: lexer.position) {
			// Hidden whitespace may stand between the variable and its arguments.
			var probe = lexer
			try probe.skipWhitespace()
			if probe.peek() == "(" {
				lexer.position = probe.position
			}
		}
		if lexer.peek() == "(" {
			arguments = try parseParenthesizedArguments()
		} else if lexer.peek() == ":" && (CharacterClass.isWhitespace(lexer.peek(1)) || lexer.peek(1) == "{") {
			lexer.advance()
			try lexer.skipWhitespace()
			let expression = try parseExpression(tighterThan: .listPrefix, afterInfix: true)
			arguments = ArgumentList(arguments: try self.arguments(from: expression), range: expression.range)
		}
		return .codeCall(callee: callee, arguments: arguments, range: SourceRange(dotStart, lexer.position))
	}

	/// The node for a method called on every element of an expression: a
	/// call of the library routine with the expression, the name of the
	/// method as a string, and the arguments of the method as written.
	@inline(never)
	static func hyperMethodCall(_ suffix: MethodCallSuffix, on expression: Expr) -> Expr {
		let range = expression.range.union(suffix.range)
		let name = Expr(kind: .string(suffix.name), range: suffix.nameRange)
		let arguments = ArgumentList(
			arguments: [.positional(expression), .positional(name)] + suffix.arguments.arguments, range: range)
		let call = Call(name: Name(hyperMethodRoutine), nameRange: suffix.nameRange, arguments: arguments)
		return Expr(kind: .call(call), range: range)
	}

	// MARK: Reductions

	/// An infix operator in square brackets where a term is expected.
	struct ReductionHead {
		/// A backslash stands in front of the operator: every intermediate result is wanted.
		var isTriangle: Bool
		var match: InfixMatch
		/// Where the operator starts.
		var operatorStart: Int
		/// The offset just past the closing bracket.
		var end: Int
	}

	/// The reduction that the bracket at `index` opens: an infix operator
	/// or a metaoperator, alone or after a backslash, and the closing
	/// bracket. Nil when the brackets hold anything else and compose an
	/// array.
	func reductionHead(at index: Int) -> ReductionHead? {
		var position = index + 1
		let isTriangle = lexer.scalar(at: position) == "\\"
		if isTriangle {
			position += 1
		}
		guard let match = infixOperator(at: position, reportingRefusals: true), match.assignmentBase == nil,
			lexer.scalar(at: position + match.length) == "]"
		else {
			return nil
		}
		if match.meta != nil, CharacterClass.isIdentifierStart(lexer.scalar(at: position)),
			environment.classify(Name(match.entry.symbol)) != .unknown
		{
			// A name the program knows that only reads like a metaoperator,
			// as the type in `[Seq]`.
			return nil
		}
		return ReductionHead(
			isTriangle: isTriangle, match: match, operatorStart: position, end: position + match.length + 1)
	}

	/// The name of the routine that makes the reducing routine for an
	/// operator: which one depends on how the operator associates.
	static func reducerName(for entry: OperatorEntry) -> String {
		if entry.precedence == .listInfix {
			return "METAOP_REDUCE_LISTINFIX"
		}
		switch entry.associativity {
		case .right:
			return "METAOP_REDUCE_RIGHT"
		case .chain:
			return "METAOP_REDUCE_CHAIN"
		case .list:
			return "METAOP_REDUCE_LIST"
		case .non:
			// Two operands at most: with more the routine reports that the
			// operator does not associate.
			return "METAOP_REDUCE_NONASSOC"
		case .left, .unary:
			return "METAOP_REDUCE_LEFT"
		}
	}

	/// The name of the routine that turns the routine of an operator into
	/// one that gives the opposite truth value.
	static let negatingRoutineName = "METAOP_NEGATE"

	/// Reports an operator that no list can be reduced with: one with
	/// syntax of its own, or one whose result is of another kind than its
	/// operands unless it is a comparison.
	@inline(never)
	func refuseReduction(_ head: ReductionHead, at start: Int) throws {
		let entry = head.match.entry
		if entry.role == .assignment || entry.role == .binding {
			throw notYetImplemented("Reduction with the operator \(entry.symbol)", at: start)
		}
		if let refusal = head.match.meta?.refusal {
			throw makeError(refusal, at: start)
		}
		let reason: String
		if entry.traits.contains(.fiddly) {
			reason = "too fiddly"
		} else if entry.traits.contains(.diffy) && entry.associativity != .chain {
			reason = "diffy and not chaining"
		} else {
			return
		}
		let level = operators.levels.first { $0.precedence == entry.precedence }?.name ?? ""
		throw makeError(.cannotMeta(meta: "reduce with", symbol: entry.symbol, dba: level, reason: reason), at: start)
	}

	/// Parses a reduction; the cursor is on the opening bracket.
	///
	/// The tree holds no node for it. `[+] 1, 2, 3` is read as
	/// `METAOP_REDUCE_LEFT(&infix:<+>)(1, 2, 3)`: a routine of the library,
	/// chosen by how the operator associates, makes the reducing routine
	/// from the routine of the operator, and that is called with the list.
	/// A backslash in the brackets passes `True` as a second argument to
	/// the maker; a negated operator is wrapped by `METAOP_NEGATE` first. A
	/// pair in the list is a value like any other.
	/// - Returns: The term, or nil (with the cursor unmoved) when the
	///   brackets hold no operator and compose an array.
	@inline(never)
	mutating func parseReduction() throws -> TermResult? {
		let start = lexer.position
		guard let head = reductionHead(at: start) else {
			return nil
		}
		if head.match.entry.role == .assignment, head.match.meta == nil, !head.isTriangle {
			return try parseAssignmentReduction(head, start: start)
		}
		try refuseReduction(head, at: start)
		let entry = head.match.entry
		let operatorRange = SourceRange(head.operatorStart, head.end - 1)
		let headRange = SourceRange(start, head.end)
		lexer.position = head.end

		var routine: Expr
		if let meta = head.match.meta {
			try noteRoutines(of: meta.shape, range: operatorRange)
			routine = Parser.metaRoutine(meta.shape, range: operatorRange)
		} else {
			let routineName = entry.role == .infixedFunction ? Parser.infixedFunctionName(entry.symbol) : entry.routineName
			routine = try variableReference(Variable(sigil: .code, name: routineName, range: operatorRange))
		}

		var arguments = ArgumentList(arguments: [], range: SourceRange(head.end, head.end))
		var tookList = false
		if lexer.peek() == "(" {
			arguments = try parseParenthesizedArguments(pairsAreValues: true)
		} else if CharacterClass.isWhitespace(lexer.peek()) {
			// Like a routine called by its name, the reduction takes a
			// list only after whitespace: `[+]@x` is two terms in a row,
			// and in `[+], 1` the reduction has nothing to reduce.
			try lexer.skipWhitespace()
			if isAtListEnd() {
				lexer.position = head.end
			} else {
				let expression = try parseExpression(tighterThan: .listPrefix)
				arguments = ArgumentList(
					arguments: try self.arguments(from: expression, pairsAreValues: true), range: expression.range)
				tookList = true
			}
		}
		if let meta = head.match.meta,
			let delayed = Parser.delayingArguments(arguments.arguments, under: meta.shape, operatorRange: operatorRange)
		{
			// A cross or a zip of an operator that does not compute all
			// its operands: the lists are those of the operator written
			// between them.
			arguments.arguments = delayed
			routine = Parser.metaRoutine(meta.shape, range: operatorRange, delayed: true)
		} else {
			try delayReductionArguments(&arguments, routine: &routine, head: head, operatorRange: operatorRange)
		}
		var makerArguments = [Argument.positional(routine)]
		if head.isTriangle {
			makerArguments.append(.positional(Expr(kind: .termName(Name("True")), range: operatorRange)))
		}
		let maker = Call(
			name: Name(Parser.reducerName(for: entry)), nameRange: headRange,
			arguments: ArgumentList(arguments: makerArguments, range: operatorRange))
		let callee = Expr(kind: .call(maker), range: headRange)
		let range = SourceRange(start, max(head.end, arguments.range.upperBound))
		let node = Invocation(callee: callee, arguments: arguments)
		return TermResult(expression: Expr(kind: .invocation(node), range: range), acceptsPostfix: !tookList)
	}

	/// Writes out as code the values of a reduction that its operator
	/// computes only when it needs them
	/// (``delayingReductionArguments(_:under:operatorRange:)``), and puts the
	/// routine that knows about such code in the place of the routine of
	/// the operator; the operators that hand a topic to their right side
	/// keep their own routine, which calls code as it is. A single list
	/// written in parentheses, as in `[&&] (0, f())`, counts as its values
	/// written out. Anything else is left as it is.
	@inline(never)
	func delayReductionArguments(
		_ arguments: inout ArgumentList,
		routine: inout Expr,
		head: ReductionHead,
		operatorRange: SourceRange
	) throws {
		let shape = head.match.meta?.shape ?? .plain(head.match.entry)
		var written = arguments.arguments
		if written.count == 1, case .positional(let only) = written[0], case .parentheses(let statements) = only.kind,
			statements.count == 1, statements[0].labels.isEmpty, case .expression(let list) = statements[0].kind,
			case .listInfix(let reference, _) = list.kind, reference.symbol == ","
		{
			written = try self.arguments(from: list, pairsAreValues: true)
		}
		guard let delayed = Parser.delayingReductionArguments(written, under: shape, operatorRange: operatorRange) else {
			return
		}
		arguments.arguments = delayed
		if head.match.meta != nil || Parser.delayedOperand(of: head.match.entry, at: nil) == .value {
			routine = Parser.metaRoutine(shape, range: operatorRange, delayed: true)
		}
	}

	/// The routine that reduces its arguments with the operator written in
	/// the brackets at `start`, as named by `&prefix:<[+]>`: the routine a
	/// reduction calls with its list, not called.
	/// - Parameters:
	///   - start: Where the opening bracket stands.
	///   - symbolEnd: The offset just past the closing bracket.
	/// - Returns: The routine, or nil when the brackets hold no operator
	///   a routine can stand for.
	@inline(never)
	mutating func reducingRoutine(at start: Int, symbolEnd: Int) throws -> Expr? {
		guard lexer.scalar(at: start) == "[" else {
			return nil
		}
		// The operator ends at the closing bracket of the reduction, not
		// at the bracket that closes the name.
		let outerLimit = infixScanLimit
		infixScanLimit = symbolEnd - 1
		let found = reductionHead(at: start)
		infixScanLimit = outerLimit
		guard let head = found, head.end == symbolEnd else {
			return nil
		}
		let entry = head.match.entry
		if entry.role == .assignment, head.match.meta == nil {
			// Assignment needs the containers of its targets, which a
			// routine called with values does not get.
			return nil
		}
		try refuseReduction(head, at: start)
		let operatorRange = SourceRange(head.operatorStart, head.end - 1)
		let headRange = SourceRange(start, head.end)
		let routine: Expr
		if let meta = head.match.meta {
			try noteRoutines(of: meta.shape, range: operatorRange)
			routine = Parser.metaRoutine(meta.shape, range: operatorRange)
		} else {
			let routineName = entry.role == .infixedFunction ? Parser.infixedFunctionName(entry.symbol) : entry.routineName
			routine = try variableReference(Variable(sigil: .code, name: routineName, range: operatorRange))
		}
		var makerArguments = [Argument.positional(routine)]
		if head.isTriangle {
			makerArguments.append(.positional(Expr(kind: .termName(Name("True")), range: operatorRange)))
		}
		let maker = Call(
			name: Name(Parser.reducerName(for: entry)), nameRange: headRange,
			arguments: ArgumentList(arguments: makerArguments, range: operatorRange))
		return Expr(kind: .call(maker), range: headRange)
	}

	/// Parses a reduction with the assignment operator; the cursor is on
	/// the opening bracket.
	///
	/// Assignment associates to the right and needs the containers of its
	/// targets, which no routine called with the list would get. So the
	/// reduction is read as the assignments it stands for:
	/// `[=] $a, $b, 42` is `$a = ($b = 42)`. That takes a list written out
	/// with commas whose values but the last are scalar variables or
	/// elements; any other list is not supported.
	@inline(never)
	mutating func parseAssignmentReduction(_ head: ReductionHead, start: Int) throws -> TermResult {
		let operatorRange = SourceRange(head.operatorStart, head.end - 1)
		lexer.position = head.end
		var arguments: [Argument] = []
		var tookList = false
		if lexer.peek() == "(" {
			arguments = try parseParenthesizedArguments(pairsAreValues: true).arguments
		} else if CharacterClass.isWhitespace(lexer.peek()) {
			try lexer.skipWhitespace()
			if !isAtListEnd() {
				let expression = try parseExpression(tighterThan: .listPrefix)
				arguments = try self.arguments(from: expression, pairsAreValues: true)
				tookList = true
			}
		}
		let unsupported = "Reduction with the operator = over a list not written out"
		var values: [Expr] = []
		for argument in arguments {
			guard case .positional(let value) = argument else {
				throw notYetImplemented(unsupported, at: start)
			}
			values.append(value)
		}
		guard var result = values.popLast(), !values.isEmpty else {
			throw notYetImplemented(unsupported, at: start)
		}
		let end = result.range.upperBound
		for target in values.reversed() {
			let kind: AssignmentKind
			switch target.kind {
			case .variable(let variable) where variable.sigil == .scalar:
				kind = .item
			case .subscripted, .dimensionSubscript:
				kind = .list
			default:
				throw notYetImplemented(unsupported, at: start)
			}
			let assignment = Assignment(kind: kind, target: target, value: result, operatorRange: operatorRange)
			result = Expr(kind: .assignment(assignment), range: SourceRange(target.range.lowerBound, end))
		}
		// The whole reduction is one term: what follows it applies to the
		// value of the first assignment.
		let statement = Statement(kind: .expression(result), range: result.range)
		let grouped = Expr(kind: .parentheses([statement]), range: SourceRange(start, lexer.position))
		return TermResult(expression: grouped, acceptsPostfix: !tookList)
	}

	// MARK: Pairs passed to an operator or a call

	/// Reads the pairs written with a colon directly after a method call,
	/// without space, as in `$x.foo:bar('baz')`: each is one more argument
	/// passed by name to that call. The cursor is on the first colon.
	///
	/// When the pairs stand between the name and its parentheses, as in
	/// `$x.foo:bar(1)(2)`, the parentheses after the pairs still hold the
	/// arguments of the method; they do not call its result.
	@inline(never)
	mutating func parseAttachedPairArguments(into suffix: inout MethodCallSuffix) throws {
		let followsName = lexer.position == suffix.nameRange.upperBound
		while adverbFollows(at: lexer.position) {
			let pair = try parseColonPair()
			suffix.arguments.arguments.append(
				.named(NamedArgument(name: pair.key, nameRange: pair.keyRange, value: pair.value)))
		}
		if followsName && lexer.peek() == "(" {
			let written = try parseParenthesizedArguments()
			suffix.arguments.arguments = written.arguments + suffix.arguments.arguments
		}
		suffix.arguments.range = SourceRange(suffix.arguments.range.lowerBound, lexer.position)
		suffix.range = SourceRange(suffix.range.lowerBound, lexer.position)
	}

	/// Takes a pair written with a colon after an operand as an argument
	/// passed by name to what the expression in front of it calls; the
	/// cursor is on the colon.
	///
	/// The pair binds like an item assignment: every waiting operator that
	/// binds tighter is folded first, and the pair goes to the outermost
	/// operation of what that leaves. A call, a method call and a call of
	/// a value get one more argument, a subscript one more adverb. An
	/// operator becomes a call of its routine by name, since only a call
	/// carries arguments passed by name. Anything else takes no pair.
	/// - Parameter limit: The limit of the expression being parsed.
	/// - Returns: False, with nothing changed, when the pair binds too loosely to belong to the expression.
	@inline(never)
	mutating func applyAdverb(
		to operands: inout [Operand],
		pending: inout [PendingOperator],
		tighterThan limit: Precedence?
	) throws -> Bool {
		if let limit, !(Precedence.itemAssignment > limit) {
			return false
		}
		if pending.isEmpty {
			try refuseAdverbOnLiteral(operands)
		}
		while let top = pending.last, top.comparisonPrecedence > .itemAssignment {
			Parser.reduce(&operands, &pending)
		}
		guard let target = operands.popLast() else {
			return false
		}
		let pair = try parseColonPair()
		let named = Argument.named(NamedArgument(name: pair.key, nameRange: pair.keyRange, value: pair.value))
		let range = SourceRange(target.expression.range.lowerBound, lexer.position)
		let kind: ExprKind
		switch target.expression.kind {
		case .call(var call):
			call.arguments.arguments.append(named)
			kind = .call(call)
		case .methodCall(var call):
			call.arguments.arguments.append(named)
			kind = .methodCall(call)
		case .invocation(var invocation):
			invocation.arguments.arguments.append(named)
			kind = .invocation(invocation)
		case .subscripted(var node):
			node.adverbs.append(pair)
			kind = .subscripted(node)
		case .dimensionSubscript(var node):
			node.adverbs.append(pair)
			kind = .dimensionSubscript(node)
		case .prefix(let reference, let operand), .postfix(let reference, let operand):
			kind = Parser.operatorCall(reference, [operand], named, range: range)
		case .infix(let reference, let left, let right):
			kind = Parser.operatorCall(reference, [left, right], named, range: range)
		case .listInfix(let reference, let members):
			kind = Parser.operatorCall(reference, members, named, range: range)
		case .chain(let chain) where chain.operators.count == 1:
			kind = Parser.operatorCall(chain.operators[0], chain.operands, named, range: range)
		default:
			let what = lexer.source.text(in: target.expression.range)
			throw makeError(
				.custom(
					typeName: "X::Syntax::Adverb", fields: [SyntaxError.Field("what", .string(what))],
					message: "You can't adverb \(what)"),
				at: lexer.position)
		}
		operands.append(Operand(expression: Expr(kind: kind, range: range), isItemTarget: false, openChain: nil))
		return true
	}

	/// A call of the routine behind an operator by its name, with the
	/// operands and one argument passed by name.
	static func operatorCall(
		_ reference: OperatorReference,
		_ operands: [Expr],
		_ named: Argument,
		range: SourceRange
	) -> ExprKind {
		let arguments = ArgumentList(arguments: operands.map { Argument.positional($0) } + [named], range: range)
		return .call(Call(name: Name(reference.routineName), nameRange: reference.range, arguments: arguments))
	}

	// MARK: Feeds

	/// The feed operators.
	static let feedSymbols: Set<String> = ["==>", "<==", "==>>", "<<=="]

	/// The routine of the library that appends what a feed carries to a
	/// variable: `FEED-APPEND(target, source)` appends the list of the
	/// source to the target and gives that list.
	static let feedAppendName = "FEED-APPEND"

	/// True for the list node of a feed operator. A function of its own,
	/// so that the expression parser keeps nothing of the node in its frame.
	@inline(never)
	static func isFeed(_ expression: Expr) -> Bool {
		guard case .listInfix(let reference, _) = expression.kind else {
			return false
		}
		return reference.category == .infix && feedSymbols.contains(reference.canonicalSymbol)
	}

	/// Rewrites a list of feed operands into the calls it stands for.
	///
	/// In the direction of the flow (left to right for `==>`, right to left
	/// for `<==`) the first operand is the source and every further one a
	/// stage. A stage that is a call gets what the stage before it gave as
	/// one more positional argument, after its own and not flattened; a
	/// stage that is a variable becomes a call of ``feedAppendName`` with
	/// the variable and that value. So `@a ==> grep {…} ==> @b` reads
	/// `FEED-APPEND(@b, grep({…}, @a))`: no node of its own is needed, and
	/// the arguments of each stage are computed before what is fed to it.
	/// - Parameter feed: A list node of one of the feed operators.
	@inline(never)
	func feedCalls(_ feed: Expr) throws -> Expr {
		guard case .listInfix(let reference, let operands) = feed.kind, var value = operands.first else {
			return feed
		}
		let position = reference.range.lowerBound
		let symbol = reference.canonicalSymbol
		guard symbol == "==>" || symbol == "<==" else {
			throw makeError(
				.custom(
					typeName: "X::Comp::NYI", fields: [SyntaxError.Field("feature", .string("\(symbol) feed operator"))],
					message: "\(symbol) feed operator not yet implemented. Sorry."),
				at: position)
		}
		var stages = Array(operands.dropFirst())
		if symbol == "<==" {
			stages = Array(operands.dropLast().reversed())
			value = operands[operands.count - 1]
		}
		for stage in stages {
			// A list written with commas is one value here, not several arguments.
			var source = value
			if case .listInfix = value.kind {
				let statement = Statement(kind: .expression(value), range: value.range)
				source = Expr(kind: .parentheses([statement]), range: value.range)
			}
			let range = stage.range.union(value.range)
			switch stage.kind {
			case .call(var call) where !call.name.text.hasPrefix("METAOP_"):
				call.arguments.arguments = Parser.appendingPositional(source, to: call.arguments.arguments)
				value = Expr(kind: .call(call), range: range)
			case .invocation(var invocation) where !Parser.isMetaoperatorCall(invocation.callee):
				invocation.arguments.arguments = Parser.appendingPositional(source, to: invocation.arguments.arguments)
				value = Expr(kind: .invocation(invocation), range: range)
			case .variable(let variable) where variable.sigil == .code:
				let name = variable.name
				throw makeError(
					.adHoc(
						payload: "A feed may not sink values into a code object.\n"
							+ "Did you mean a call like '\(name)()' instead?"),
					at: position)
			case .declaration(let declaration) where declaration.initializer != nil:
				throw makeError(
					.adHoc(payload: "Cannot feed into shaped arrays, as one cannot '.append' to them."), at: position)
			case .variable, .attributeVariable, .declaration:
				let arguments = ArgumentList(arguments: [.positional(stage), .positional(source)], range: range)
				let call = Call(name: Name(Parser.feedAppendName), nameRange: reference.range, arguments: arguments)
				value = Expr(kind: .call(call), range: range)
			default:
				throw makeError(
					.adHoc(
						payload: "Only routine calls or variables that can '.append' may appear on either side\n"
							+ "of feed operators."),
					at: position)
			}
		}
		return value
	}

	/// The arguments with one more positional argument, placed after the
	/// last argument that is not passed by name.
	static func appendingPositional(_ value: Expr, to arguments: [Argument]) -> [Argument] {
		var result = arguments
		var index = result.count
		while index > 0, case .named = result[index - 1] {
			index -= 1
		}
		result.insert(.positional(value), at: index)
		return result
	}

	/// True for the call a metaoperator was rewritten into, as in `[+]()`:
	/// a call of what a routine of the library gives.
	static func isMetaoperatorCall(_ callee: Expr) -> Bool {
		if case .call(let call) = callee.kind {
			return call.name.text.hasPrefix("METAOP_")
		}
		return false
	}
}
