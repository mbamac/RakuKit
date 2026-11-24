// Class declarations, attributes and methods.

extension Parser {
	// MARK: Classes

	/// Reads a name that may have packages in front of it; the cursor is on its first word.
	/// - Returns: The name and the offset just past it, or nil (with the
	///   cursor unmoved) when no word stands at the cursor. Nothing is consumed.
	func peekQualifiedName() -> (name: Name, end: Int)? {
		guard let word = lexer.peekIdentifier() else {
			return nil
		}
		var parts = [word.text]
		var end = word.end
		while lexer.scalar(at: end) == ":" && lexer.scalar(at: end + 1) == ":",
			let next = lexer.identifierEnd(from: end + 2)
		{
			parts.append(lexer.source.text(in: (end + 2)..<next))
			end = next
		}
		return (Name(parts: parts), end)
	}

	/// Parses a class declared with its block; the cursor is just past the keyword.
	///
	/// The name is declared before anything else is read, so the parents
	/// and the body can name the class. The attributes the methods use
	/// directly may be declared anywhere in the body; they are checked when
	/// the body closes.
	mutating func parseClassDeclaration(start: Int, scope: DeclarationScope?) throws -> TermResult {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		let nameStart = lexer.position
		guard let (name, nameEnd) = peekQualifiedName() else {
			if lexer.peek() == "{" {
				throw notYetImplemented("Classes without a name", at: nameStart)
			}
			throw makeError(.malformed(what: "class"), at: keywordEnd)
		}
		if lexer.scalar(at: nameEnd) == ":" {
			throw notYetImplemented("Adverbs on the name of a class", at: nameEnd)
		}
		let nameRange = SourceRange(nameStart, nameEnd)
		lexer.position = nameEnd
		try declare(.type(TypeSymbol(name: name, nameRange: nameRange, scope: scope ?? .our)))

		var parents: [TypeConstraint] = []
		while true {
			try lexer.skipWhitespace()
			guard let trait = lexer.peekIdentifier(), Parser.traitKeywords.contains(trait.text),
				isKeywordEnd(at: trait.end)
			else {
				break
			}
			guard trait.text == "is" else {
				throw notYetImplemented(trait.text == "does" ? "Roles" : "Traits on classes", at: lexer.position)
			}
			let traitStart = lexer.position
			lexer.position = trait.end
			try lexer.skipWhitespace()
			let parentStart = lexer.position
			guard let (parentName, parentEnd) = peekQualifiedName() else {
				throw makeError(.malformed(what: "trait"), at: parentStart)
			}
			if CharacterClass.isOne(lexer.scalar(at: parentEnd), of: ":(") {
				// `is repr('…')` and a parent with an adverb.
				throw notYetImplemented("Traits on classes", at: traitStart)
			}
			if parentName == name {
				throw makeError(
					.custom(
						typeName: "X::Inheritance::SelfInherit",
						fields: [SyntaxError.Field("name", .string(name.text))],
						message: "'\(name.text)' cannot inherit from itself."),
					at: parentStart)
			}
			guard environment.classify(parentName) == .type else {
				// A word that is no type and starts with a small letter
				// is a trait such as `is export`, not a parent.
				if let first = parentName.text.unicodeScalars.first, first.value >= 0x61, first.value <= 0x7A {
					throw notYetImplemented("Traits on classes", at: traitStart)
				}
				throw makeError(
					.custom(
						typeName: "X::Inheritance::UnknownParent",
						fields: [
							SyntaxError.Field("child", .string(name.text)),
							SyntaxError.Field("parent", .string(parentName.text)),
						],
						message: "'\(name.text)' cannot inherit from '\(parentName.text)' because it is unknown."),
					at: parentStart)
			}
			if parents.contains(where: { $0.name == parentName }) {
				throw makeError(
					.adHoc(payload: "Package '\(name.text)' already has parent '\(parentName.text)'"), at: nameStart)
			}
			parents.append(TypeConstraint(name: parentName, range: SourceRange(parentStart, parentEnd)))
			lexer.position = parentEnd
		}

		guard lexer.peek() == "{" else {
			if lexer.peek() == ";" {
				throw makeError(
					.custom(
						typeName: "X::UnitScope::MustHaveUnit",
						fields: [SyntaxError.Field("what", .string("class"))],
						message: "Semicolon form of 'class' without 'unit' is illegal. "
							+ "You probably want to use 'unit class'"),
					at: lexer.position + 1)
			}
			throw makeError(.missing(what: "block"), at: nameEnd)
		}
		let bodyScope = openScope(.classBody(name))
		classContexts.append(ClassContext(name: name))
		let body = try parseBraces(scope: bodyScope)
		let context = classContexts.removeLast()
		closeScope()

		for use in context.attributeUses where !context.attributes.contains(use.sigil.rawValue + use.name) {
			throw makeError(
				.custom(
					typeName: "X::Attribute::Undeclared",
					fields: [
						SyntaxError.Field("symbol", .string(use.text)),
						SyntaxError.Field("package-kind", .string("class")),
						SyntaxError.Field("package-name", .string(name.text)),
						SyntaxError.Field("what", .string("attribute")),
					],
					message: "Attribute \(use.text) not declared in class \(name.text)"),
				at: use.range.lowerBound)
		}

		let declaration = ClassDeclaration(scope: scope, name: name, nameRange: nameRange, parents: parents, body: body)
		return TermResult(
			expression: Expr(kind: .classDeclaration(declaration), range: SourceRange(start, lexer.position)))
	}

	// MARK: Attributes

	/// Parses an attribute declaration; the cursor is just past `has`.
	///
	/// The parts: an optional type, the variable with the twigil `!` or
	/// `.`, and an optional default value after `=`. The default value is
	/// read in a scope of its own, in which `self` is available.
	mutating func parseAttributeDeclaration(start: Int) throws -> TermResult {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		if lexer.peek() == "(" {
			throw notYetImplemented("Declaring several attributes at once", at: lexer.position)
		}
		var type: TypeConstraint? = nil
		if CharacterClass.isIdentifierStart(lexer.peek()) {
			guard let word = lexer.peekIdentifier(), isTypeName(Name(word.text)),
				CharacterClass.isWhitespace(lexer.scalar(at: word.end))
			else {
				throw notYetImplemented("Attribute declarations of this form", at: lexer.position)
			}
			type = try parseTypeConstraint()
		}
		guard Sigil(scalar: lexer.peek()) != nil else {
			throw makeError(.malformed(what: "has"), at: keywordEnd)
		}
		let variableStart = lexer.position
		guard let variable = lexer.scanVariable() else {
			throw notYetImplemented("Anonymous attributes", at: variableStart)
		}
		let hasTwigil = variable.twigil == .attribute || variable.twigil == .accessor
		guard hasTwigil, !variable.isQualified, variable.sigil != .code else {
			throw notYetImplemented("Attribute declarations of this form", at: variableStart)
		}
		guard !classContexts.isEmpty else {
			throw makeError(
				.custom(
					typeName: "X::Attribute::NoPackage",
					fields: [SyntaxError.Field("name", .string(variable.text))],
					message: "You cannot declare attribute '\(variable.text)' here; "
						+ "maybe you'd like a class or a role?"),
				at: variableStart)
		}
		if CharacterClass.isOne(lexer.peek(), of: "[{(<") {
			throw notYetImplemented("Shapes in attribute declarations", at: lexer.position)
		}
		var probe = lexer
		try probe.skipWhitespace()
		if let word = probe.peekIdentifier(), Parser.traitKeywords.contains(word.text), isKeywordEnd(at: word.end) {
			throw notYetImplemented("Traits on attributes", at: probe.position)
		}

		// Declared before the default value is read, like a variable.
		try declare(.attribute(variable))
		classContexts[classContexts.count - 1].attributes.insert(variable.sigil.rawValue + variable.name)

		var defaultValue: AttributeDefault? = nil
		let afterName = lexer.position
		try lexer.skipWhitespace()
		if let match = operators.longestMatch(.infix, in: lexer.scalars, at: lexer.position) {
			switch match.entry.symbol {
			case "=":
				lexer.advance(match.length)
				// A scalar takes one value, everything else takes the whole list that follows.
				let limit: Precedence = variable.sigil == .scalar ? Precedence.itemAssignment.looser : .listPrefix
				let scope = openScope(.attributeDefault)
				selfDepth += 1
				let value = try parseExpression(tighterThan: limit, afterInfix: true)
				selfDepth -= 1
				closeScope()
				defaultValue = AttributeDefault(expression: value, scope: scope)
			case ":=":
				throw makeError(.adHoc(payload: "Cannot use := to initialize an attribute"), at: lexer.position)
			case "::=", ".=":
				throw notYetImplemented("The initializer \(match.entry.symbol)", at: lexer.position)
			default:
				lexer.position = afterName
			}
		} else {
			lexer.position = afterName
		}

		let declaration = AttributeDeclaration(type: type, variable: variable, defaultValue: defaultValue)
		return TermResult(
			expression: Expr(kind: .attributeDeclaration(declaration), range: SourceRange(start, lexer.position)),
			acceptsPostfix: false)
	}

	// MARK: Methods

	/// Parses a method after its `method` or `submethod` keyword: an
	/// optional name, an optional signature and the body.
	/// - Parameters:
	///   - start: Where the declaration starts, declarators included.
	///   - keyword: The keyword that was read.
	///   - scope: The declarator in front of the method, if any.
	///   - multiplicity: Whether `multi` or `proto` introduced the method.
	mutating func parseMethodDeclaration(
		start: Int,
		keyword: MethodKeyword,
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity
	) throws -> TermResult {
		var headEnd = lexer.position
		try lexer.skipWhitespace()
		if lexer.peek() == "!" && CharacterClass.isIdentifierStart(lexer.peek(1)) {
			throw notYetImplemented("Private methods", at: lexer.position)
		}
		if lexer.peek() == "^" && CharacterClass.isIdentifierStart(lexer.peek(1)) {
			throw notYetImplemented("Methods of the metaobject", at: lexer.position)
		}

		var name: String? = nil
		var nameRange: SourceRange? = nil
		if let word = lexer.peekIdentifier() {
			// Any word names a method, also one that is a keyword elsewhere.
			var nameEnd = word.end
			if lexer.scalar(at: word.end) == ":" {
				// `a:b<c>` is a plain name that happens to be long.
				guard let extended = nameExtensionEnd(from: word.end) else {
					throw notYetImplemented("Method names of this form", at: lexer.position)
				}
				nameEnd = extended
			}
			let range = SourceRange(lexer.position, nameEnd)
			let methodName = lexer.source.text(in: lexer.position..<nameEnd)
			name = methodName
			nameRange = range
			lexer.position = nameEnd
			headEnd = nameEnd
			try lexer.skipWhitespace()
			if let scope {
				// With a declarator the method is a routine of the block:
				// it is called by its name, with the invocant as an argument.
				let symbol = RoutineSymbol(
					name: Name(methodName), nameRange: range, scope: scope,
					multiplicity: multiplicity == .single ? .single : .multi)
				try declare(.routine(symbol))
			} else if classContexts.isEmpty {
				let worry = makeError(
					.adHoc(
						payload: "Useless declaration of a has-scoped method in the mainline. "
							+ "Did you mean 'my method \(methodName)'?"),
					at: range.lowerBound)
				worries.append(worry)
			}
		} else if multiplicity != .single {
			throw makeError(
				.custom(
					typeName: "X::Anon::Multi",
					fields: [
						SyntaxError.Field("multiness", .string(multiplicity.rawValue)),
						SyntaxError.Field("routine-type", .string("method")),
					],
					message: "An anonymous method may not take a \(multiplicity.rawValue) declarator"),
				at: lexer.position)
		}

		// One scope for the invocant, the parameters and the body.
		let methodScope = openScope(.method)
		selfDepth += 1
		var signature: Signature? = nil
		if lexer.peek() == "(" {
			signature = try parseSignature(ofMethod: true)
			headEnd = lexer.position
			try lexer.skipWhitespace()
		}
		if let word = lexer.peekIdentifier(), Parser.traitKeywords.contains(word.text), isKeywordEnd(at: word.end) {
			throw notYetImplemented("Traits on methods", at: lexer.position)
		}
		guard lexer.peek() == "{" else {
			throw makeError(.missing(what: "block"), at: headEnd)
		}
		let body: Block
		if multiplicity == .proto, let dispatch = try parseDispatchBody(scope: methodScope) {
			body = dispatch
		} else {
			body = try parseBraces(scope: methodScope)
		}
		selfDepth -= 1
		closeScope()

		let declaration = MethodDeclaration(
			keyword: keyword, scope: scope, multiplicity: multiplicity, name: name, nameRange: nameRange,
			signature: signature, body: body)
		return TermResult(expression: Expr(kind: .method(declaration), range: SourceRange(start, lexer.position)))
	}
}
