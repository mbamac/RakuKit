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
	mutating func parseClassDeclaration(start: Int, scope: DeclarationScope?, isGrammar: Bool = false) throws -> TermResult {
		// On the stack while the body is parsed, so it keeps one
		// reference to what stands in front of the body; the head is read
		// and the node is built by functions of their own.
		let head = try parseClassHead(scope: scope, isGrammar: isGrammar)
		let body = try parseBraces(scope: head.value.bodyScope)
		return try finishClassDeclaration(head, body: body, start: start, isGrammar: isGrammar)
	}

	/// What stands in front of the body of a class.
	struct ClassHead {
		/// The declarator, or nil for a class without a name.
		var scope: DeclarationScope?
		var name: Name
		var nameRange: SourceRange
		var isAnonymous: Bool
		var parents: [TypeConstraint]
		var roles: [TypeConstraint]
		var export: ExportTrait?
		var deprecation: DeprecationTrait?
		/// The scope of the body, which is open.
		var bodyScope: ScopeID
		/// The traits the language does not define.
		var customTraits: [CustomTrait] = []
	}

	/// Closes the scope of a class whose body has been read, checks the
	/// attributes its methods use, and builds the node of the
	/// declaration; the cursor is just past the body.
	@inline(never)
	mutating func finishClassDeclaration(
		_ head: Boxed<ClassHead>,
		body: Block,
		start: Int,
		isGrammar: Bool
	) throws -> TermResult {
		regexMethodHomes.removeLast()
		let context = classContexts.removeLast()
		closeScope()
		try checkAttributeUses(of: context)

		var declaration = ClassDeclaration(
			scope: head.value.scope, name: head.value.name, nameRange: head.value.nameRange,
			parents: head.value.parents, roles: head.value.roles, body: body, isGrammar: isGrammar,
			export: head.value.export)
		if let deprecation = head.value.deprecation {
			declaration.deprecation = deprecation
		}
		if !head.value.customTraits.isEmpty {
			declaration.customTraits = head.value.customTraits
		}
		if !head.value.isAnonymous {
			try environment.typeCompleted(.classDeclaration(declaration))
		}
		let kind: ExprKind = head.value.isAnonymous ? .anonymousClass(declaration) : .classDeclaration(declaration)
		return TermResult(expression: Expr(kind: kind, range: SourceRange(start, lexer.position)))
	}

	/// Parses a class from its name to the brace that opens its body:
	/// the name, which is declared, the parents, the roles and the
	/// traits. The cursor is just past the keyword and ends up on the
	/// brace; the scope of the body is open then.
	@inline(never)
	mutating func parseClassHead(scope: DeclarationScope?, isGrammar: Bool) throws -> Boxed<ClassHead> {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		let nameStart = lexer.position
		// Without a name the class is a value and nothing else: it is
		// declared nowhere, and its body follows the keyword at once.
		// Two colons with no word after them stand where the name would:
		// they say outright that there is none, and traits may follow.
		let hasEmptyName =
			lexer.peek() == ":" && lexer.peek(1) == ":" && !CharacterClass.isIdentifierStart(lexer.peek(2))
		let isAnonymous = lexer.peek() == "{" || hasEmptyName
		if hasEmptyName {
			lexer.advance()
			lexer.advance()
		}
		if isAnonymous && isGrammar {
			throw notYetImplemented("Grammars without a name", at: nameStart)
		}
		// A declarator in front of a class without a name has nothing to
		// declare; the class is the same value with it and without it.
		let scope = isAnonymous ? nil : scope
		let name: Name
		let nameEnd: Int
		if isAnonymous {
			name = ClassDeclaration.anonymousName
			nameEnd = nameStart
		} else {
			guard let (written, writtenEnd) = peekQualifiedName() else {
				throw makeError(.malformed(what: "class"), at: keywordEnd)
			}
			name = written
			nameEnd = writtenEnd
			if lexer.scalar(at: nameEnd) == ":" {
				throw notYetImplemented("Adverbs on the name of a class", at: nameEnd)
			}
		}
		let nameRange = SourceRange(nameStart, nameEnd)
		if !isAnonymous {
			try checkPackageScope(scope, declaring: "class", at: nameStart)
			lexer.position = nameEnd
			try declare(.type(TypeSymbol(name: name, nameRange: nameRange, scope: scope ?? .our)))
			hasDeclaredPackage = true
		}

		var parents: [TypeConstraint] = []
		var roles: [TypeConstraint] = []
		var export: ExportTrait? = nil
		var deprecation: DeprecationTrait? = nil
		var customTraits: [CustomTrait] = []
		while true {
			try lexer.skipWhitespace()
			guard let trait = lexer.peekIdentifier(), Parser.traitKeywords.contains(trait.text),
				isKeywordEnd(at: trait.end)
			else {
				break
			}
			if trait.text == "does" {
				lexer.position = trait.end
				try lexer.skipWhitespace()
				roles.append(try parseComposedRole(refusing: nil))
				continue
			}
			if trait.text == "is", declaresTraitModifiers, let custom = try parseTypeCustomTrait() {
				customTraits.append(custom)
				continue
			}
			guard trait.text == "is" else {
				throw notYetImplemented("Traits on classes", at: lexer.position)
			}
			let traitStart = lexer.position
			lexer.position = trait.end
			try lexer.skipWhitespace()
			let parentStart = lexer.position
			guard let (parentName, parentEnd) = peekQualifiedName() else {
				throw makeError(.malformed(what: "trait"), at: parentStart)
			}
			if parentName.text == "export" && lexer.scalar(at: parentEnd) != ":"
				&& environment.classify(parentName) != .type
			{
				lexer.position = parentEnd
				export = try parseExportTrait(traitStart: traitStart, adding: export)
				continue
			}
			if parentName.text == Parser.deprecationTraitWord && lexer.scalar(at: parentEnd) != ":"
				&& environment.classify(parentName) != .type
			{
				lexer.position = parentEnd
				deprecation = try parseDeprecationTrait(traitStart: traitStart)
				continue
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
			lexer.position = parentEnd
			// Square brackets directly after the name select one type among
			// those the name stands for, as in `is Array[Str]`: the parent
			// is that type.
			var parentArguments: TypeArguments? = nil
			if lexer.peek() == "[" {
				parentArguments = try parseTypeArguments()
			}
			parents.append(
				TypeConstraint(
					name: parentName, arguments: parentArguments, definedness: nil, coercionSource: nil,
					range: SourceRange(parentStart, lexer.position)))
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
		classContexts.append(ClassContext(name: name, composedRoles: roles.map { $0.name.text }))
		regexMethodHomes.append(scopeFacts.count)
		return Boxed(
			ClassHead(
				scope: scope, name: name, nameRange: nameRange, isAnonymous: isAnonymous, parents: parents, roles: roles,
				export: export, deprecation: deprecation, bodyScope: bodyScope, customTraits: customTraits))
	}

	/// Parses a trait of the program's own in the head of a type, as in
	/// `class C is described('short')`; the cursor is on the `is` of the
	/// trait and ends up just past the trait.
	///
	/// A word that starts with a small letter and is neither a type nor a
	/// trait the language has for types is taken for one; the routine the
	/// program declared for such traits judges it.
	/// - Returns: The trait, or nil (with the cursor unmoved) for a parent or a trait of the language.
	@inline(never)
	mutating func parseTypeCustomTrait() throws -> CustomTrait? {
		let traitStart = lexer.position
		guard let keyword = lexer.peekIdentifier() else {
			return nil
		}
		var probe = lexer
		probe.position = keyword.end
		try probe.skipWhitespace()
		guard let written = probe.peekIdentifier(), let first = written.text.unicodeScalars.first,
			first.value >= 0x61, first.value <= 0x7A, !Parser.languageTypeTraits.contains(written.text),
			environment.classify(Name(written.text)) != .type
		else {
			return nil
		}
		return try parseCustomTrait(traitStart: traitStart)
	}

	/// The words the language knows after `is` in the head of a type.
	static let languageTypeTraits: Set<String> = ["export", "repr", "rw", "required", "hidden", "nodal", "pure"]

	/// The attributes the roles of the given names bring along, or nil
	/// when one of the roles was not read by this parser, so that what it
	/// brings is not known.
	func attributes(ofRoles names: [String]) -> Set<String>? {
		var result: Set<String> = []
		for name in names {
			guard let known = roleAttributes[name], let attributes = known else {
				return nil
			}
			result.formUnion(attributes)
		}
		return result
	}

	/// Checks, when the body of a class or a role has closed, that every
	/// attribute its methods use directly is declared.
	///
	/// A role has to declare the attribute itself. A class may also use
	/// the attributes of the roles in its head; when one of those roles is
	/// not known here, nothing is checked, and a wrong name is found when
	/// the method runs.
	func checkAttributeUses(of context: ClassContext) throws {
		let kind = context.kind.rawValue
		let name = context.name.text
		var declared = context.attributes
		if context.kind == .class {
			guard let brought = attributes(ofRoles: context.composedRoles) else {
				return
			}
			declared.formUnion(brought)
		}
		for use in context.attributeUses where !declared.contains(use.sigil.rawValue + use.name) {
			throw makeError(
				.custom(
					typeName: "X::Attribute::Undeclared",
					fields: [
						SyntaxError.Field("symbol", .string(use.text)),
						SyntaxError.Field("package-kind", .string(kind)),
						SyntaxError.Field("package-name", .string(name)),
						SyntaxError.Field("what", .string("attribute")),
					],
					message: "Attribute \(use.text) not declared in \(kind) \(name)"),
				at: use.range.lowerBound)
		}
	}

	/// Refuses a class or a role that would belong to a package although it
	/// stands in the body of a role. That body is not one place: it exists
	/// once for every class the role is added to, so there is no package
	/// for the name. Only `my` declares a type there.
	/// - Parameters:
	///   - scope: The declarator in front of the declaration, if any.
	///   - what: The keyword of the declaration.
	///   - position: Where the name of the type starts.
	func checkPackageScope(_ scope: DeclarationScope?, declaring what: String, at position: Int) throws {
		guard scope != .my, classContexts.last?.kind == .role else {
			return
		}
		throw makeError(
			.custom(
				typeName: "X::Declaration::OurScopeInRole",
				fields: [SyntaxError.Field("declaration", .string(what))],
				message: "Cannot declare our-scoped \(what) inside of a role\n"
					+ "(the scope inside of a role is generic, so there is no unambiguous\n"
					+ "package to install the symbol in)"),
			at: position)
	}

	// MARK: Roles

	/// The error for a name that should be a type and is none.
	func invalidTypeName(_ name: Name, at position: Int) -> SyntaxError {
		return makeError(
			.custom(
				typeName: "X::InvalidType",
				fields: [SyntaxError.Field("typename", .string(name.text))],
				message: "Invalid typename '\(name.text)'"),
			at: position)
	}

	/// Parses the type after `does` in the head of a class or a role, with
	/// the arguments in square brackets that may follow it and the space
	/// after it; the cursor is on the name.
	/// - Parameter owner: The role being declared, which cannot be added to itself; nil for a class.
	mutating func parseComposedRole(refusing owner: Name?) throws -> TypeConstraint {
		let start = lexer.position
		guard let (name, nameEnd) = peekQualifiedName() else {
			throw makeError(.malformed(what: "trait"), at: start)
		}
		guard name != owner, isTypeName(name) else {
			throw invalidTypeName(name, at: nameEnd)
		}
		guard let role = try parseTypeConstraint() else {
			throw makeError(.malformed(what: "trait"), at: start)
		}
		if role.definedness != nil {
			throw notYetImplemented("Roles named with what they say about definedness", at: start)
		}
		return role
	}

	/// Parses a role declared with its block; the cursor is just past the keyword.
	///
	/// The name is declared first. The scope of the role opens in front of
	/// the parameters in square brackets, so the roles after `does` and the
	/// body see the parameters and the types they name.
	mutating func parseRoleDeclaration(start: Int, scope: DeclarationScope?) throws -> TermResult {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		let nameStart = lexer.position
		// Without a name the role is a value and nothing else: it is
		// declared nowhere, and a declarator in front of it has nothing to
		// declare. Two colons with no word after them stand where the name
		// would and say outright that there is none.
		let hasEmptyName =
			lexer.peek() == ":" && lexer.peek(1) == ":" && !CharacterClass.isIdentifierStart(lexer.peek(2))
		let isAnonymous = lexer.peek() == "{" || hasEmptyName
		let scope = isAnonymous ? nil : scope
		let name: Name
		let nameEnd: Int
		if isAnonymous {
			if hasEmptyName {
				lexer.advance()
				lexer.advance()
			}
			name = RoleDeclaration.anonymousName(at: nameStart)
			nameEnd = nameStart
		} else {
			guard let (written, writtenEnd) = peekQualifiedName() else {
				throw makeError(.malformed(what: "role"), at: keywordEnd)
			}
			if lexer.scalar(at: writtenEnd) == ":" {
				throw notYetImplemented("Adverbs on the name of a role", at: writtenEnd)
			}
			name = written
			nameEnd = writtenEnd
		}
		let nameRange = SourceRange(nameStart, nameEnd)
		if !isAnonymous {
			try checkPackageScope(scope, declaring: "role", at: nameStart)
			lexer.position = nameEnd
			try declare(.role(TypeSymbol(name: name, nameRange: nameRange, scope: scope ?? .our)))
			hasDeclaredPackage = true
		}

		let bodyScope = openScope(.roleBody(name))
		classContexts.append(ClassContext(name: name, kind: .role))
		try lexer.skipWhitespace()
		var signature: Signature? = nil
		if lexer.peek() == "[" {
			signature = try parseSignature(ofRole: true)
		}

		var roles: [TypeConstraint] = []
		var export: ExportTrait? = nil
		while true {
			try lexer.skipWhitespace()
			guard let trait = lexer.peekIdentifier(), Parser.traitKeywords.contains(trait.text),
				isKeywordEnd(at: trait.end)
			else {
				break
			}
			if trait.text == "is", let exportEnd = exportTraitWordEnd(after: trait.end) {
				let traitStart = lexer.position
				lexer.position = exportEnd
				export = try parseExportTrait(traitStart: traitStart, adding: export)
				continue
			}
			guard trait.text == "does" else {
				throw notYetImplemented(trait.text == "is" ? "Parents and traits on roles" : "Traits on roles", at: lexer.position)
			}
			lexer.position = trait.end
			try lexer.skipWhitespace()
			roles.append(try parseComposedRole(refusing: name))
		}

		guard lexer.peek() == "{" else {
			if lexer.peek() == ";" {
				throw makeError(
					.custom(
						typeName: "X::UnitScope::MustHaveUnit",
						fields: [SyntaxError.Field("what", .string("role"))],
						message: "Semicolon form of 'role' without 'unit' is illegal. "
							+ "You probably want to use 'unit role'"),
					at: lexer.position + 1)
			}
			throw makeError(.missing(what: "block"), at: signature?.range.upperBound ?? nameEnd)
		}
		regexMethodHomes.append(scopeFacts.count)
		let body = try parseBraces(scope: bodyScope)
		regexMethodHomes.removeLast()
		let context = classContexts.removeLast()
		closeScope()
		try checkAttributeUses(of: context)

		// What a class gets from this role: its attributes and those of
		// the roles it takes in. Roles of the same name add up, because a
		// class may take in any of them.
		let brought = attributes(ofRoles: roles.map { $0.name.text })
		if case .some(.some(let earlier)) = roleAttributes[name.text], let brought {
			roleAttributes[name.text] = earlier.union(context.attributes).union(brought)
		} else if roleAttributes[name.text] == nil, let brought {
			roleAttributes[name.text] = context.attributes.union(brought)
		} else {
			roleAttributes[name.text] = .some(nil)
		}

		let declaration = RoleDeclaration(
			scope: scope, name: name, nameRange: nameRange, signature: signature, roles: roles, body: body,
			export: export)
		if !isAnonymous {
			try environment.typeCompleted(.roleDeclaration(declaration))
		}
		return TermResult(
			expression: Expr(kind: .roleDeclaration(declaration), range: SourceRange(start, lexer.position)))
	}

	/// The offset just past the word `export` of the trait `is export`,
	/// when that is what follows the `is` that ends at `isEnd`; nil when
	/// something else follows. A type the program named `export` is not
	/// the trait, and neither is the word with an adverb.
	func exportTraitWordEnd(after isEnd: Int) -> Int? {
		var probe = lexer
		probe.position = isEnd
		guard (try? probe.skipWhitespace()) != nil, let word = probe.peekIdentifier(), word.text == "export",
			!CharacterClass.isOne(lexer.scalar(at: word.end), of: ":<["),
			environment.classify(Name(word.text)) != .type
		else {
			return nil
		}
		return word.end
	}

	// MARK: Subsets

	/// Parses a `subset` declaration; the cursor is just past the keyword.
	///
	/// The parts after the name: `of` and the type that is narrowed, then
	/// `where` and the condition; either may be left out. `is export`
	/// stands anywhere in front of `where`. The condition
	/// runs to the next loose operator, commas included.
	mutating func parseSubsetDeclaration(start: Int, scope: DeclarationScope?) throws -> TermResult {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		let nameStart = lexer.position
		guard let (name, nameEnd) = peekQualifiedName() else {
			if lexer.matches("::") {
				throw notYetImplemented("Subsets without a name", at: nameStart)
			}
			throw makeError(.malformed(what: "subset"), at: keywordEnd)
		}
		if lexer.scalar(at: nameEnd) == ":" {
			throw notYetImplemented("Adverbs on the name of a subset", at: nameEnd)
		}
		let nameRange = SourceRange(nameStart, nameEnd)
		lexer.position = nameEnd

		var baseType: TypeConstraint? = nil
		var constraint: WhereClause? = nil
		// The cursor stays just past the last part read: the space after it
		// belongs to the declaration only when another part follows.
		var export: ExportTrait? = nil
		var probe = lexer
		try probe.skipWhitespace()
		// `of` and `is export` come in either order, both in front of `where`.
		while let word = probe.peekIdentifier(), isKeywordEnd(at: word.end) {
			if word.text == "of" && baseType == nil {
				lexer.position = word.end
				try lexer.skipWhitespace()
				let typeStart = lexer.position
				guard let (typeName, typeEnd) = peekQualifiedName() else {
					throw makeError(.malformed(what: "trait"), at: typeStart)
				}
				guard isTypeName(typeName), let type = try parseTypeConstraint() else {
					throw invalidTypeName(typeName, at: typeEnd)
				}
				baseType = type
				lexer.position = type.range.upperBound
			} else if word.text == "is", let exportEnd = exportTraitWordEnd(after: word.end) {
				lexer.position = exportEnd
				export = try parseExportTrait(traitStart: probe.position, adding: export)
			} else {
				break
			}
			probe = lexer
			try probe.skipWhitespace()
		}
		if let word = probe.peekIdentifier(), Parser.traitKeywords.contains(word.text), isKeywordEnd(at: word.end) {
			guard word.text == "where" else {
				throw notYetImplemented("Traits on subsets", at: probe.position)
			}
			lexer.position = word.end
			try lexer.skipWhitespace()
			if isAtListEnd() {
				throw makeError(.malformed(what: "subset"), at: probe.position)
			}
			constraint = try parseWhereClause(tighterThan: .listPrefix)
		}

		try declare(.type(TypeSymbol(name: name, nameRange: nameRange, scope: scope ?? .our)))
		if let export {
			environment.typeExported(name, enumKeys: [], export: export)
		}
		let declaration = SubsetDeclaration(
			scope: scope, name: name, nameRange: nameRange, baseType: baseType, constraint: constraint,
			export: export)
		return TermResult(
			expression: Expr(kind: .subsetDeclaration(declaration), range: SourceRange(start, lexer.position)),
			acceptsPostfix: false)
	}

	/// Parses the expression after `where`; the cursor is on its first character.
	///
	/// The expression is read in a scope of its own, whose topic is the
	/// value being checked.
	/// - Parameter limit: Only operators that bind tighter than it belong to the condition.
	mutating func parseWhereClause(tighterThan limit: Precedence) throws -> WhereClause {
		let scope = openScope(.constraint)
		let expression = try parseExpression(tighterThan: limit, afterInfix: true)
		closeScope()
		return WhereClause(expression: expression, scope: scope)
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
		if let method = try parseHasScopedMethod(start: start, returnType: nil) {
			return method
		}
		if CharacterClass.isIdentifierStart(lexer.peek()) {
			// The name of the type ends at space or goes on with its
			// arguments in square brackets, as in `has Array[Int] $.a`.
			guard let word = lexer.peekIdentifier(), isTypeName(Name(word.text)),
				CharacterClass.isWhitespace(lexer.scalar(at: word.end)) || lexer.scalar(at: word.end) == "["
			else {
				throw notYetImplemented("Attribute declarations of this form", at: lexer.position)
			}
			type = try parseTypeConstraint()
			try lexer.skipWhitespace()
			if let method = try parseHasScopedMethod(start: start, returnType: type) {
				return method
			}
		}
		guard Sigil(scalar: lexer.peek()) != nil else {
			throw makeError(.malformed(what: "has"), at: keywordEnd)
		}
		let variableStart = lexer.position
		guard var variable = lexer.scanVariable() else {
			if let error = numericVariableError(what: "variable") {
				throw error
			}
			throw notYetImplemented("Anonymous attributes", at: variableStart)
		}
		// Without a twigil the attribute is the one `!` would declare, and
		// the short name stands for it in the methods of the class.
		let hasLexicalAlias = variable.twigil == nil
		let hasTwigil = variable.twigil == .attribute || variable.twigil == .accessor
		guard hasTwigil || hasLexicalAlias, !variable.isQualified, variable.sigil != .code else {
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
		// The dimensions of a shape belong to the body of the class: they
		// are read in its scope, where no object exists yet.
		let shape = try parseDeclaredShape(sigil: variable.sigil)
		if shape == nil, CharacterClass.isOne(lexer.peek(), of: "[{(<") {
			throw notYetImplemented("Shapes in attribute declarations", at: lexer.position)
		}
		var traitDefault: AttributeDefault? = nil
		var isRW = false
		var deprecation: DeprecationTrait? = nil
		var traits = try parseAttributeTraits(
			sigil: variable.sigil, variableStart: variableStart, traitDefault: &traitDefault, isRW: &isRW,
			deprecation: &deprecation)
		if let shape {
			traits.shape = shape
		}
		if isRW && variable.twigil != .accessor {
			// Without an accessor there is nothing the trait could make writable.
			let shown = "\(variable.sigil.rawValue)!\(variable.name)"
			worries.append(makeError(.adHoc(payload: "useless use of 'is rw' on \(shown)"), at: variableStart))
		}

		if hasLexicalAlias {
			if scopeFacts[scopeFacts.count - 1].attributeAliases.insert(variable.text).inserted {
				openAttributeAliases += 1
			}
			variable.twigil = .attribute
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
				if traits.shape != nil {
					// The array of every new object is made from its shape,
					// and values written here would be lost without a word.
					throw notYetImplemented("Defaults on compound attribute types", at: lexer.position)
				}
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
			case ".=" where variable.sigil == .scalar:
				// `has Foo $.x .= new` starts the attribute of every new
				// object with what the method gives when it is called on
				// the type: a default value like one after `=`.
				let operatorStart = lexer.position
				lexer.advance(match.length)
				let scope = openScope(.attributeDefault)
				selfDepth += 1
				let value = try parseTypeMethodInitializer(type: type, defaultType: "Any", operatorStart: operatorStart)
				selfDepth -= 1
				closeScope()
				defaultValue = AttributeDefault(expression: value, scope: scope)
			case "::=", ".=":
				throw notYetImplemented("The initializer \(match.entry.symbol)", at: lexer.position)
			default:
				lexer.position = afterName
			}
		} else {
			lexer.position = afterName
		}

		var declaration = AttributeDeclaration(
			type: type, variable: variable, defaultValue: defaultValue, hasLexicalAlias: hasLexicalAlias,
			traits: traits, traitDefault: traitDefault, isRW: isRW)
		if let deprecation {
			declaration.deprecation = deprecation
		}
		return TermResult(
			expression: Expr(kind: .attributeDeclaration(declaration), range: SourceRange(start, lexer.position)),
			acceptsPostfix: false)
	}

	/// Parses a method written after `has`, which is the declarator a
	/// method has anyway, as in `has method m() { … }`; a type between the
	/// two is the type of what the method returns, as in
	/// `has Str method m() { … }`. The cursor is where the keyword of the
	/// method would stand.
	/// - Returns: The method, or nil (with the cursor unmoved) when no
	///   such keyword stands there.
	@inline(never)
	mutating func parseHasScopedMethod(start: Int, returnType: TypeConstraint?) throws -> TermResult? {
		guard let word = lexer.peekIdentifier(), let keyword = MethodKeyword(rawValue: word.text),
			isKeywordEnd(at: word.end)
		else {
			return nil
		}
		lexer.position = word.end
		return try parseMethodDeclaration(
			start: start, keyword: keyword, scope: nil, multiplicity: .single, returnType: returnType)
	}

	/// Puts the return type written in front of the keyword of a method
	/// where `-->` in its signature would put it. The type is said once:
	/// a signature that names one as well declares it again. A method
	/// without a signature of its own is not handled.
	/// - Parameter name: The method as the error names it.
	@inline(never)
	func setReturnType(inFront type: TypeConstraint, ofMethod signature: inout Signature?, named name: String) throws {
		guard let written = signature else {
			throw notYetImplemented(
				"A return type in front of a method without a signature of its own", at: type.range.lowerBound)
		}
		if written.returnType != nil || written.returnValue != nil {
			throw returnTypeRedeclared(of: name, previous: type.text, at: type.range.lowerBound)
		}
		signature?.returnType = type
	}

	/// Puts the return type a trait of a method gives where `-->` in its
	/// signature would put it. A method without a signature of its own,
	/// and one whose signature names a return type already, are not
	/// handled.
	@inline(never)
	func setReturnType(_ type: TypeConstraint?, ofMethod signature: inout Signature?) throws {
		guard let type else {
			return
		}
		guard signature != nil, signature?.returnType == nil, signature?.returnValue == nil else {
			throw notYetImplemented(
				"A return type given by a trait of a method without a signature of its own",
				at: type.range.lowerBound)
		}
		signature?.returnType = type
	}

	/// Parses the traits after the name of an attribute; the cursor is
	/// just past the name and ends up past the last trait.
	///
	/// Five are handled: `is default(…)`, `is rw`, `is DEPRECATED`,
	/// `is Type` on an array or a hash, and a condition after `where`,
	/// which comes last. The ones after `is` come in any order.
	/// - Parameters:
	///   - sigil: The sigil of the attribute.
	///   - variableStart: Where the variable starts; worries point there.
	///   - traitDefault: Set to the expression of `is default(…)` and the
	///     scope it was read in, when the trait is written.
	///   - isRW: Set to true when `is rw` is written.
	///   - deprecation: Set to `is DEPRECATED` when the trait is written.
	@inline(never)
	mutating func parseAttributeTraits(
		sigil: Sigil,
		variableStart: Int,
		traitDefault: inout AttributeDefault?,
		isRW: inout Bool,
		deprecation: inout DeprecationTrait?
	) throws -> VariableTraits {
		var traits = VariableTraits()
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
			if word.text == "where" {
				lexer.position = probe.position
				if isAtListEnd() {
					throw makeError(.malformed(what: "has"), at: traitStart)
				}
				traits.constraint = try parseWhereClause(tighterThan: .itemAssignment)
				break
			}
			guard word.text == "is", let written = probe.peekIdentifier() else {
				throw notYetImplemented("Traits on attributes", at: traitStart)
			}
			if written.text == Parser.deprecationTraitWord {
				lexer.position = written.end
				deprecation = try parseDeprecationTrait(traitStart: traitStart)
			} else if written.text == "default" && lexer.scalar(at: written.end) == "(" {
				// The value is an expression read where the class is
				// declared; it sees what is declared around the class. It
				// has a scope of its own, so that it can be compiled apart
				// from the body of the class, like the value after `=`.
				if traits.defaultValue != nil {
					// The later default is the one that counts.
					worries.append(makeError(.adHoc(payload: "Duplicate 'is default' trait"), at: traitStart))
				}
				lexer.position = written.end
				let scope = openScope(.attributeDefault)
				let value = try parseParenthesizedTerm().expression
				closeScope()
				traits.defaultValue = value
				traitDefault = AttributeDefault(expression: value, scope: scope)
			} else if written.text == "rw" && isKeywordEnd(at: written.end)
				&& !CharacterClass.isOne(lexer.scalar(at: written.end), of: "(:<[")
			{
				// An argument after the trait is not handled.
				if isRW {
					worries.append(makeError(.adHoc(payload: "Duplicate 'is rw' trait"), at: variableStart))
				}
				isRW = true
				lexer.position = written.end
			} else if sigil == .array || sigil == .hash, let type = try parseContainerType(at: probe.position) {
				try setContainerType(type, in: &traits, at: traitStart)
			} else if declaresTraitModifiers {
				// A trait of the program's own: the routine the program
				// declared for such traits is asked about it.
				lexer.position = traitStart
				guard let custom = try parseCustomTrait(traitStart: traitStart) else {
					throw notYetImplemented("Traits on attributes", at: traitStart)
				}
				traits.customTraits.append(custom)
			} else if !LanguageTraits.of(.attribute).knows(written.text), !isTypeName(Name(written.text)) {
				throw unknownTrait(
					written.text, declaring: "an attribute", expecting: LanguageTraits.of(.attribute),
					at: written.end)
			} else {
				throw notYetImplemented("Traits on attributes", at: traitStart)
			}
		}
		return traits
	}

	// MARK: Methods

	/// Parses a method after its `method` or `submethod` keyword: an
	/// optional name, an optional signature and the body.
	/// - Parameters:
	///   - start: Where the declaration starts, declarators included.
	///   - keyword: The keyword that was read.
	///   - scope: The declarator in front of the method, if any.
	///   - multiplicity: Whether `multi` or `proto` introduced the method.
	///   - typeInFront: The type written between the declarator and the
	///     keyword, as in `has Str method m() { … }`: the type of what the
	///     method returns.
	///   - isDetached: `anon` stands in front: the name is the method's
	///     own and is not declared.
	mutating func parseMethodDeclaration(
		start: Int,
		keyword: MethodKeyword,
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity,
		returnType typeInFront: TypeConstraint? = nil,
		isDetached: Bool = false
	) throws -> TermResult {
		// On the stack while the body is parsed, so it keeps one
		// reference to what stands in front of the body; the head is read
		// and the node is built by functions of their own.
		let head = try parseMethodHead(
			start: start, keyword: keyword, scope: scope, multiplicity: multiplicity, returnType: typeInFront,
			isDetached: isDetached)
		let body: Block
		if multiplicity == .proto, let dispatch = try parseDispatchBody(scope: head.value.scope) {
			body = dispatch
		} else {
			body = try parseBraces(scope: head.value.scope)
		}
		return finishMethodDeclaration(
			head, body: body, start: start, keyword: keyword, scope: scope, multiplicity: multiplicity)
	}

	/// What stands in front of the body of a method.
	struct MethodHead {
		var name: String?
		var nameRange: SourceRange?
		/// The name written after `anon`.
		var detachedName: String?
		/// The scope of the invocant, the parameters and the body, which is open.
		var scope: ScopeID
		var signature: Signature?
		var traits: RoutineTraits
		var deprecation: DeprecationTrait?
		var customTraits: [CustomTrait] = []
		var builtinTraits: [CustomTrait] = []
	}

	/// Closes the scope of a method whose body has been read and builds
	/// the node of the declaration; the cursor is just past the body.
	@inline(never)
	mutating func finishMethodDeclaration(
		_ head: Boxed<MethodHead>,
		body: Block,
		start: Int,
		keyword: MethodKeyword,
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity
	) -> TermResult {
		let usesCallerContext = callerContextUses.removeLast()
		selfDepth -= 1
		closeScope()

		var declaration = MethodDeclaration(
			keyword: keyword, scope: scope, multiplicity: multiplicity, name: head.value.name,
			nameRange: head.value.nameRange, signature: head.value.signature, body: body, traits: head.value.traits,
			usesCallerContext: usesCallerContext)
		if let deprecation = head.value.deprecation {
			declaration.deprecation = deprecation
		}
		declaration.detachedName = head.value.detachedName
		if !head.value.customTraits.isEmpty {
			declaration.customTraits = head.value.customTraits
		}
		if !head.value.builtinTraits.isEmpty {
			declaration.builtinTraits = head.value.builtinTraits
		}
		return TermResult(expression: Expr(kind: .method(declaration), range: SourceRange(start, lexer.position)))
	}

	/// Parses a method from its name to the brace that opens its body:
	/// the name, the signature and the traits. The cursor is just past
	/// the keyword and ends up on the brace; the scope of the method is
	/// open then.
	@inline(never)
	mutating func parseMethodHead(
		start: Int,
		keyword: MethodKeyword,
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity,
		returnType typeInFront: TypeConstraint?,
		isDetached: Bool
	) throws -> Boxed<MethodHead> {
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
		var detachedName: String? = nil
		if let word = lexer.peekIdentifier() {
			// Any word names a method, also one that is a keyword elsewhere.
			var nameEnd = word.end
			var operatorName: String? = nil
			if lexer.scalar(at: word.end) == ":" {
				if let extended = nameExtensionEnd(from: word.end) {
					// `a:b<c>` is a plain name that happens to be long.
					nameEnd = extended
				} else if let category = OperatorCategory(rawValue: word.text),
					let named = operatorRoutineName(category: category, colonAt: word.end)
				{
					// `postcircumfix:<{ }>`: a method under the name the
					// routine of an operator goes by. It is a method like
					// any other, found by that name alone; no operator
					// applied to the object calls it.
					operatorName = named.name
					nameEnd = named.end
				} else {
					throw notYetImplemented("Method names of this form", at: lexer.position)
				}
			}
			let range = SourceRange(lexer.position, nameEnd)
			let methodName = operatorName ?? lexer.source.text(in: lexer.position..<nameEnd)
			name = methodName
			nameRange = range
			lexer.position = nameEnd
			headEnd = nameEnd
			try lexer.skipWhitespace()
			if isDetached {
				// After `anon` the method knows its name; no class and no
				// scope gets it.
				detachedName = methodName
				name = nil
				nameRange = nil
			} else if let scope {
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
		callerContextUses.append(false)
		var signature: Signature? = nil
		if lexer.peek() == "(" {
			readsConstructorSignature = keyword == .submethod && name == "BUILD"
			signature = try parseSignature(ofMethod: true)
			readsConstructorSignature = false
			headEnd = lexer.position
			try lexer.skipWhitespace()
		}
		let traitsStart = lexer.position
		var returnType: TypeConstraint? = typeInFront
		var associativity: Associativity? = nil
		let (traits, export, deprecation) = try parseRoutineTraits(
			unsupported: "Traits on methods", returnType: &returnType, associativity: &associativity,
			routineName: name ?? "", declaring: keyword == .submethod ? "submethod" : "method")
		let customTraits = collectedCustomTraits
		let builtinTraits = collectedBuiltinTraits
		collectedCustomTraits = []
		collectedBuiltinTraits = []
		if associativity != nil {
			// A method is never applied to a list of operands.
			throw notYetImplemented("Traits on methods", at: traitsStart)
		}
		if typeInFront != nil {
			applyParametersPragma(to: &returnType)
			if let returnType {
				try setReturnType(inFront: returnType, ofMethod: &signature, named: name ?? "")
			}
		} else if returnType != nil {
			try setReturnType(returnType, ofMethod: &signature)
		}
		if let export, export.tags != [ExportTrait.defaultTag] {
			throw notYetImplemented("Export tags on methods", at: traitsStart)
		}
		guard lexer.peek() == "{" else {
			throw makeError(.missing(what: "block"), at: headEnd)
		}
		return Boxed(
			MethodHead(
				name: name, nameRange: nameRange, detachedName: detachedName, scope: methodScope, signature: signature,
				traits: traits, deprecation: deprecation, customTraits: customTraits, builtinTraits: builtinTraits))
	}
}
