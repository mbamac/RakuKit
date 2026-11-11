// Routine declarations, signatures and statement prefixes.

extension Parser {
	// MARK: Routines

	/// Parses what follows `multi`; the cursor is just past the keyword.
	///
	/// `multi` stands in front of `sub`, or directly in front of the name of
	/// a routine, which is then a `sub` as well.
	mutating func parseMultiDeclaration(start: Int, scope: DeclarationScope?) throws -> TermResult {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		guard let word = lexer.peekIdentifier() else {
			throw makeError(.malformed(what: "multi"), at: keywordEnd)
		}
		if isKeywordEnd(at: word.end) {
			if word.text == "sub" {
				lexer.position = word.end
			} else if Parser.unsupportedRoutineKeywords.contains(word.text) {
				throw notYetImplemented("The keyword '\(word.text)'", at: lexer.position)
			}
		}
		return try parseRoutineDeclaration(start: start, scope: scope, multiplicity: .multi)
	}

	/// Parses a routine after its `sub` keyword: an optional name, an
	/// optional signature and the body.
	/// - Parameters:
	///   - start: Where the declaration starts, declarators included.
	///   - scope: The declarator in front of the routine, if any.
	///   - multiplicity: Whether `multi` introduced the routine.
	mutating func parseRoutineDeclaration(
		start: Int,
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity
	) throws -> TermResult {
		var headEnd = lexer.position
		try lexer.skipWhitespace()

		var name: Name? = nil
		var nameRange: SourceRange? = nil
		if let word = lexer.peekIdentifier() {
			if lexer.scalar(at: word.end) == ":" {
				// `a::b` is a name in a package; `infix:<+>` declares an operator.
				let feature = lexer.scalar(at: word.end + 1) == ":" ? "Package-qualified routine names" : "Operator declarations"
				throw notYetImplemented(feature, at: lexer.position)
			}
			let range = SourceRange(lexer.position, word.end)
			name = Name(word.text)
			nameRange = range
			lexer.position = word.end
			headEnd = word.end
			try lexer.skipWhitespace()
			// Declared before the signature and the body are read: the
			// routine may call itself.
			let symbol = RoutineSymbol(
				name: Name(word.text), nameRange: range, scope: scope ?? .my, multiplicity: multiplicity)
			try environment.declare(.routine(symbol))
		} else if multiplicity == .multi {
			throw makeError(
				.custom(
					typeName: "X::Anon::Multi",
					fields: [
						SyntaxError.Field("multiness", .string("multi")),
						SyntaxError.Field("routine-type", .string("routine")),
					],
					message: "An anonymous routine may not take a multi declarator"),
				at: lexer.position)
		}

		// One scope for the parameters and the body.
		let routineScope = environment.enterScope(.routine)
		var signature: Signature? = nil
		if lexer.peek() == "(" {
			signature = try parseSignature()
			headEnd = lexer.position
			try lexer.skipWhitespace()
		}
		if let word = lexer.peekIdentifier(), Parser.traitKeywords.contains(word.text), isKeywordEnd(at: word.end) {
			throw notYetImplemented("Traits on routines", at: lexer.position)
		}
		guard lexer.peek() == "{" else {
			throw makeError(.missing(what: "block"), at: headEnd)
		}
		let body = try parseBraces(scope: routineScope)
		environment.leaveScope()

		let declaration = RoutineDeclaration(
			scope: scope, multiplicity: multiplicity, name: name, nameRange: nameRange, signature: signature, body: body)
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .routine(declaration), range: range))
	}

	// MARK: Signatures

	/// Parses a signature; the cursor is on the opening parenthesis.
	///
	/// Every parameter is declared in the current scope, which is the scope
	/// of the routine the signature belongs to.
	mutating func parseSignature() throws -> Signature {
		let start = lexer.position
		lexer.advance()
		var parameters: [Parameter] = []
		while true {
			try lexer.skipWhitespace()
			if lexer.peek() == ")" {
				break
			}
			if lexer.matches("-->") {
				throw notYetImplemented("Return types in signatures", at: lexer.position)
			}
			let parameter = try parseParameter()
			parameters.append(parameter)
			let parameterEnd = lexer.position
			try lexer.skipWhitespace()
			let next = lexer.peek()
			if next == "," {
				lexer.advance()
				continue
			}
			if next == ")" {
				break
			}
			if lexer.matches("-->") {
				throw notYetImplemented("Return types in signatures", at: lexer.position)
			}
			if next == ";" || next == ":" {
				throw notYetImplemented("Signatures with an invocant or with several parts", at: lexer.position)
			}
			// Without a parenthesis to close it, the signature ends where a block was expected.
			throw makeError(.missing(what: "block"), at: parameterEnd)
		}
		lexer.advance()
		return Signature(parameters: parameters, range: SourceRange(start, lexer.position))
	}

	/// Parses one parameter and declares its variable.
	mutating func parseParameter() throws -> Parameter {
		let start = lexer.position
		var type: TypeConstraint? = nil
		if let word = lexer.peekIdentifier() {
			let after = lexer.scalar(at: word.end)
			if after == ":" {
				let feature = lexer.scalar(at: word.end + 1) == ":" ? "Package-qualified type names" : "Type constraints on definedness"
				throw notYetImplemented(feature, at: start)
			}
			if after == "(" {
				throw notYetImplemented("Coercion types", at: start)
			}
			let name = Name(word.text)
			guard environment.classify(name) == .type else {
				throw makeError(.invalidParameterType(typename: word.text), at: start)
			}
			type = TypeConstraint(name: name, range: SourceRange(start, word.end))
			lexer.position = word.end
			try lexer.skipWhitespace()
		}

		let next = lexer.peek()
		switch next {
		case "*", "+", "|":
			throw notYetImplemented("Slurpy and capture parameters", at: lexer.position)
		case ":":
			throw notYetImplemented("Named parameters", at: lexer.position)
		case "\\":
			throw notYetImplemented("Parameters without a sigil", at: lexer.position)
		case "(", "[":
			throw notYetImplemented("Signatures nested in a parameter", at: lexer.position)
		default:
			break
		}

		var variable: Variable? = nil
		if Sigil(scalar: next) != nil {
			if let scanned = lexer.scanVariable() {
				try requireSupported(scanned)
				variable = scanned
			} else {
				// A sigil alone is a parameter without a name.
				let after = lexer.peek(1)
				let endsThere = CharacterClass.isWhitespace(after) || CharacterClass.isOne(after, of: ",)")
				if !endsThere || !(next == "$" || next == "@") {
					throw notYetImplemented("Parameters of this form", at: lexer.position)
				}
				lexer.advance()
			}
		} else if type == nil {
			if CharacterClass.isDigit(next) || CharacterClass.isOne(next, of: "'\"-") {
				throw notYetImplemented("Literal values as parameters", at: lexer.position)
			}
			throw makeError(.malformed(what: "parameter"), at: lexer.position)
		}

		switch lexer.peek() {
		case "?", "!":
			throw notYetImplemented("Optional and required marks on parameters", at: lexer.position)
		case "(", "[":
			throw notYetImplemented("Signatures nested in a parameter", at: lexer.position)
		default:
			break
		}
		var probe = lexer
		try probe.skipWhitespace()
		if let word = probe.peekIdentifier(), Parser.traitKeywords.contains(word.text) {
			throw notYetImplemented("Traits and constraints on parameters", at: probe.position)
		}
		if probe.peek() == "=" {
			throw notYetImplemented("Default values of parameters", at: probe.position)
		}

		if let variable {
			try environment.declare(.parameter(variable))
		}
		return Parameter(kind: .positional, type: type, variable: variable, range: SourceRange(start, lexer.position))
	}

	// MARK: Statement prefixes

	/// Parses what a statement prefix governs; the cursor is just past the keyword.
	///
	/// A block after the keyword is the body, and the expression may go on
	/// after it. Anything else is a statement, which takes the rest of the
	/// enclosing statement.
	mutating func parseStatementPrefix(_ keyword: StatementPrefixKeyword, start: Int) throws -> TermResult {
		let keywordRange = SourceRange(start, lexer.position)
		if !CharacterClass.isWhitespace(lexer.peek()) {
			throw makeError(
				.adHoc(payload: "Whitespace required after keyword '\(keyword.rawValue)'"), at: lexer.position)
		}
		try lexer.skipWhitespace()

		if lexer.peek() == "{" {
			let block = try parseBlock()
			let prefix = StatementPrefix(keyword: keyword, body: .block(block), keywordRange: keywordRange)
			let range = SourceRange(start, lexer.position)
			return TermResult(expression: Expr(kind: .statementPrefix(prefix), range: range))
		}
		if isAtListEnd() {
			throw makeError(.missing(what: "block or statement"), at: lexer.position)
		}
		let statement = try parseStatement()
		let prefix = StatementPrefix(keyword: keyword, body: .statement(statement), keywordRange: keywordRange)
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .statementPrefix(prefix), range: range), acceptsPostfix: false)
	}
}
