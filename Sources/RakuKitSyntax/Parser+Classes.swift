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
	/// - Parameters:
	///   - isDetached: `anon` stands in front: the class has its name and
	///     nothing is declared for it.
	///   - isUnit: `unit` stands in front: a semicolon in place of the
	///     body gives the class the rest of the file.
	///   - declarator: The word a module added that stands in place of
	///     `class`; nil for the words of the language.
	mutating func parseClassDeclaration(
		start: Int,
		scope: DeclarationScope?,
		isGrammar: Bool = false,
		isDetached: Bool = false,
		isUnit: Bool = false,
		declarator: PackageDeclarator? = nil
	) throws -> TermResult {
		// On the stack while the body is parsed, so it keeps one
		// reference to what stands in front of the body; the head is read
		// and the node is built by functions of their own.
		let head = try parseClassHead(
			scope: scope, isGrammar: isGrammar, isDetached: isDetached, isUnit: isUnit, declarator: declarator)
		let body: Block
		if lexer.peek() == "{" {
			body = try parseBraces(scope: head.value.bodyScope)
		} else {
			body = try parseUnitBody(scope: head.value.bodyScope)
		}
		return try finishClassDeclaration(head, body: body, start: start, isGrammar: isGrammar)
	}

	/// What stands in front of the body of a class. The traits are with
	/// the body (``ClassContext/traits``), where `also` adds to them.
	struct ClassHead {
		/// The declarator, or nil for a class without a name.
		var scope: DeclarationScope?
		var name: Name
		var nameRange: SourceRange
		/// Nothing is declared for the class: it has no name, or `anon`
		/// stands in front of it.
		var isAnonymous: Bool
		/// The scope of the body, which is open.
		var bodyScope: ScopeID
		/// The adverbs written directly after the name.
		var adverbs: [PairLiteral] = []
		/// The way a module asked for the class to be made, as it holds
		/// where the head stands.
		var declarator: PackageDeclarator? = nil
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
		try checkMemberClashes(of: context, at: lexer.position)

		let traits = context.traits
		var declaration = ClassDeclaration(
			scope: head.value.scope, name: head.value.name, nameRange: head.value.nameRange,
			parents: traits.parents, roles: traits.roles, body: body, isGrammar: isGrammar,
			export: traits.export)
		declaration.attributeCount = context.attributeCount
		if !context.classVariables.isEmpty {
			declaration.classVariables = context.classVariables.sorted()
		}
		if let representation = traits.representation {
			declaration.representation = representation
		}
		if let deprecation = traits.deprecation {
			declaration.deprecation = deprecation
		}
		if !traits.customTraits.isEmpty {
			declaration.customTraits = traits.customTraits
		}
		if traits.isRW {
			declaration.isRW = true
		}
		if traits.isHidden {
			declaration.isHidden = true
		}
		if !traits.hiddenParents.isEmpty {
			declaration.hiddenParents = traits.hiddenParents
		}
		if !head.value.adverbs.isEmpty {
			declaration.adverbs = head.value.adverbs
		}
		if let declarator = head.value.declarator {
			declaration.declarator = declarator
		}
		if !head.value.isAnonymous {
			let completed = CompletedType.classDeclaration(declaration)
			// A class that is only announced has no parents and no
			// methods yet, so nothing can inherit from it until a later
			// declaration of the name defines it.
			// The attributes are what a later body that adds to the class
			// may use directly.
			var singleMembers: Set<String> = []
			for (member, use) in context.members where use.hasSingle {
				singleMembers.insert(member)
			}
			var knownAttributes: Set<String>? = context.attributes
			if !context.composedRoles.isEmpty {
				knownAttributes = attributes(ofRoles: context.composedRoles).map { context.attributes.union($0) }
			}
			recordClass(
				named: head.value.name.text, isLexical: head.value.scope == .my, isStub: completed.isStub,
				attributes: knownAttributes, singleMembers: singleMembers)
			try environment.typeCompleted(completed)
		} else if Parser.isStubBody(body) {
			// A class that declares no name and is only announced can
			// never be defined.
			environment.packageRead(head.value.name, nameRange: head.value.nameRange, isStub: true)
		}
		let kind: ExprKind = head.value.isAnonymous ? .anonymousClass(declaration) : .classDeclaration(declaration)
		return TermResult(expression: Expr(kind: kind, range: SourceRange(start, lexer.position)))
	}

	/// Parses a class from its name to the brace that opens its body:
	/// the name, which is declared, the parents, the roles and the
	/// traits. The cursor is just past the keyword and ends up on the
	/// brace; the scope of the body is open then.
	@inline(never)
	mutating func parseClassHead(
		scope: DeclarationScope?,
		isGrammar: Bool,
		isDetached: Bool = false,
		isUnit: Bool = false,
		declarator: PackageDeclarator? = nil
	) throws -> Boxed<ClassHead> {
		let keywordEnd = lexer.position
		let keyword = isGrammar ? "grammar" : "class"
		// What holds where the head stands counts: a module loaded in
		// the body changes the declarations after it.
		let declarator = declarator ?? (packageDeclarators.isEmpty ? nil : packageDeclarators[keyword])
		try lexer.skipWhitespace()
		var nameStart = lexer.position
		// Without a name the class is a value and nothing else: it is
		// declared nowhere, and its body follows the keyword at once.
		// Two colons with no word after them stand where the name would:
		// they say outright that there is none, and traits may follow.
		// In front of a name the two colons change nothing.
		// Parentheses after the two colons hold an expression whose text,
		// known while the program is read, is the name.
		let startsWithColons = lexer.peek() == ":" && lexer.peek(1) == ":"
		let hasComputedName = startsWithColons && lexer.peek(2) == "("
		let hasEmptyName = startsWithColons && !hasComputedName && !CharacterClass.isIdentifierStart(lexer.peek(2))
		let hasNoName = lexer.peek() == "{" || hasEmptyName
		if startsWithColons {
			lexer.advance()
			lexer.advance()
			if !hasEmptyName {
				nameStart = lexer.position
			}
		}
		if hasNoName && isGrammar {
			throw notYetImplemented("Grammars without a name", at: nameStart)
		}
		// A declarator in front of a class without a name has nothing to
		// declare; the class is the same value with it and without it.
		// After `anon` the name is that of the class and of nothing else.
		let isAnonymous = hasNoName || isDetached
		let scope = isAnonymous ? nil : scope
		let name: Name
		let nameEnd: Int
		var adverbs: [PairLiteral] = []
		if hasNoName {
			name = ClassDeclaration.anonymousName
			nameEnd = nameStart
		} else {
			if hasComputedName {
				name = try parseComputedTypeName(keyword: keyword)
				nameEnd = lexer.position
			} else {
				guard let (written, writtenEnd) = peekQualifiedName() else {
					throw makeError(.adHoc(payload: "Unable to parse \(keyword) definition"), at: keywordEnd)
				}
				if lexer.scalar(at: writtenEnd) == ":" && lexer.scalar(at: writtenEnd + 1) == ":"
					&& lexer.scalar(at: writtenEnd + 2) == "("
				{
					// `class A::("B")`: the rest of the name is the text of
					// an expression.
					lexer.position = writtenEnd + 2
					let rest = try parseComputedTypeName(keyword: keyword)
					name = Name(parts: written.parts + rest.parts)
					nameEnd = lexer.position
				} else {
					name = written
					nameEnd = writtenEnd
				}
			}
			try refusePseudoPackage(in: name, as: .package, at: nameEnd)
			lexer.position = nameEnd
			adverbs = try parseTypeNameAdverbs()
		}
		let nameRange = SourceRange(nameStart, nameEnd)
		let hadPackage = hasDeclaredPackage
		if !isAnonymous {
			try checkPackageScope(scope, declaring: keyword, at: nameStart)
			try refuseTakenPackageName(name, at: nameEnd, isClass: true)
			try declare(.type(TypeSymbol(name: name, nameRange: nameRange, scope: scope ?? .our)))
			hasDeclaredPackage = true
			// A package of that name is the class from here on.
			declaredPackageKeywords[name.text] = nil
		}

		var traits = ClassTraits()
		while try parseClassTrait(&traits, of: name, nameStart: nameStart) {
		}

		if isUnit && lexer.peek() == ";" {
			try checkUnitDeclaration(
				of: keyword, inSubscope: scopeFacts.count > 1, hadPackage: hadPackage, at: lexer.position)
		} else if lexer.peek() != "{" {
			if lexer.peek() == ";" {
				throw makeError(
					.custom(
						typeName: "X::UnitScope::MustHaveUnit",
						fields: [SyntaxError.Field("what", .string("class"))],
						message: "Semicolon form of 'class' without 'unit' is illegal. "
							+ "You probably want to use 'unit class'"),
					at: lexer.position + 1)
			}
			// Whatever stands between the head and the body is no part of a class.
			throw makeError(.adHoc(payload: "Unable to parse \(keyword) definition"), at: lexer.position)
		}
		let bodyScope = openScope(.classBody(name))
		var context = ClassContext(name: name, composedRoles: traits.roles.map { $0.name.text })
		context.traits = traits
		classContexts.append(context)
		regexMethodHomes.append(scopeFacts.count)
		return Boxed(
			ClassHead(
				scope: scope, name: name, nameRange: nameRange, isAnonymous: isAnonymous, bodyScope: bodyScope,
				adverbs: adverbs, declarator: declarator))
	}

	/// Reads the name of something that is being declared, written as an
	/// expression in parentheses after two colons, as in
	/// `sub ::(name) { }`; the cursor is on the opening parenthesis and
	/// ends up just past the closing one.
	///
	/// The text of the expression has to be known while the program is
	/// read: quoted text written out, a constant, or what the environment
	/// can compute here and now.
	/// - Returns: The text, whatever characters it holds.
	@inline(never)
	mutating func parseComputedNameText() throws -> String {
		let open = lexer.position
		let term = try parseParenthesizedTerm().expression
		let shown = lexer.source.text(in: (open + 1)..<(lexer.position - 1))
		var text: String? = nil
		if case .parentheses(let statements) = term.kind, statements.count == 1,
			case .expression(let value) = statements[0].kind
		{
			if let written = Parser.writtenText(of: value) {
				text = written
			} else if Parser.mayBeKnownEarly(value) {
				text = try environment.compileTimeText(of: value, range: value.range)
			}
		}
		guard let text else {
			throw makeError(.adHoc(payload: "Name \(shown) is not compile-time known"), at: lexer.position)
		}
		return text
	}

	/// Reads the name of a type written as an expression in parentheses
	/// after two colons, as in `class ::("Foo") { }`; the cursor is on the
	/// opening parenthesis and ends up just past the closing one.
	///
	/// The text of the expression has to be known while the program is
	/// read: quoted text written out, a constant, or what the environment
	/// can compute here and now.
	/// - Parameter keyword: The keyword of the declaration, for the error.
	@inline(never)
	mutating func parseComputedTypeName(keyword: String) throws -> Name {
		let text = try parseComputedNameText()
		let parts = Name.split(text)
		// Every part has to be a word a name could be written with.
		let isName = !parts.isEmpty && parts.allSatisfy { part in
			guard let first = part.unicodeScalars.first, CharacterClass.isIdentifierStart(first) else {
				return false
			}
			return !part.unicodeScalars.contains { CharacterClass.isWhitespace($0) }
		}
		guard isName else {
			throw makeError(.adHoc(payload: "Unable to parse \(keyword) definition"), at: lexer.position)
		}
		return Name(parts: parts)
	}

	/// The words that start a trait in the head of a class.
	static let typeTraitKeywords: Set<String> = traitKeywords.union(["hides"])

	/// Parses one trait of a class, in its head or after `also` in its
	/// body: a parent after `is` or `hides`, a role after `does`, or one
	/// of the traits written with a word after `is`. The cursor is in
	/// front of the trait or the space before it and ends up just past
	/// the trait.
	/// - Parameters:
	///   - traits: What the class has so far; the trait is added.
	///   - name: The class.
	///   - nameStart: Where the name of the class starts.
	///   - isAugmentation: The class exists already and is only added to.
	/// - Returns: False, with the cursor on what follows the space, when
	///   no trait stands there.
	@inline(never)
	mutating func parseClassTrait(
		_ traits: inout ClassTraits,
		of name: Name,
		nameStart: Int,
		isAugmentation: Bool = false
	) throws -> Bool {
		try lexer.skipWhitespace()
		guard let trait = lexer.peekIdentifier(), Parser.typeTraitKeywords.contains(trait.text),
			isKeywordEnd(at: trait.end)
		else {
			return false
		}
		if trait.text == "does" {
			lexer.position = trait.end
			try lexer.skipWhitespace()
			traits.roles.append(try parseComposedRole(refusing: nil))
			return true
		}
		if trait.text == "is", declaresTraitModifiers, let custom = try parseTypeCustomTrait() {
			traits.customTraits.append(custom)
			return true
		}
		let isHiding = trait.text == "hides"
		guard trait.text == "is" || isHiding else {
			throw notYetImplemented("Traits on classes", at: lexer.position)
		}
		let traitStart = lexer.position
		lexer.position = trait.end
		try lexer.skipWhitespace()
		if lexer.peek() == ":" && lexer.peek(1) == ":" && lexer.peek(2) == "(" {
			return try parseComputedParent(&traits, of: name, isHiding: isHiding, isAugmentation: isAugmentation)
		}
		if lexer.peek() == ":" && lexer.peek(1) == ":" && CharacterClass.isIdentifierStart(lexer.peek(2)) {
			// Two colons in front of the name change nothing.
			lexer.advance()
			lexer.advance()
		}
		let parentStart = lexer.position
		guard let (parentName, parentEnd) = peekQualifiedName() else {
			throw makeError(.adHoc(payload: "Invalid name"), at: parentStart)
		}
		let following = lexer.scalar(at: parentEnd)
		// A constant declared with a type alone as its value names that
		// type here too.
		// A module or a package is no type to inherit from, whatever the
		// environment keeps it as.
		let isType = declaredPackageKeywords[parentName.text] == nil
			&& (isTypeName(parentName) || environment.typeNamed(byConstant: parentName.text) != nil)
		if isType && !isAugmentation && following == ":"
			&& CharacterClass.isOne(lexer.scalar(at: parentEnd + 1), of: "DU_")
			&& !CharacterClass.isWord(lexer.scalar(at: parentEnd + 2))
		{
			// A type narrowed to its defined or undefined values is no class.
			let narrowed = lexer.source.text(in: parentStart..<(parentEnd + 2))
			throw makeError(
				.custom(
					typeName: "X::Inheritance::Unsupported",
					fields: [
						SyntaxError.Field("child-typename", .string(name.text)),
						SyntaxError.Field("parent", .type(parentName.text)),
					],
					message: "\(narrowed) does not support inheritance, so \(name.text) cannot inherit from it"),
				at: parentEnd)
		}
		if !isHiding && !isType && following != ":" {
			if parentName.text == "export" {
				lexer.position = parentEnd
				traits.export = try parseExportTrait(traitStart: traitStart, adding: traits.export)
				return true
			}
			if parentName.text == Parser.deprecationTraitWord {
				lexer.position = parentEnd
				traits.deprecation = try parseDeprecationTrait(traitStart: traitStart)
				return true
			}
			if following != "(" && (parentName.text == "rw" || parentName.text == "hidden") {
				// On a class that exists the accessors are made already,
				// and the two words change nothing.
				if parentName.text == "rw" {
					traits.isRW = !isAugmentation
				} else {
					traits.isHidden = !isAugmentation
				}
				lexer.position = parentEnd
				return true
			}
		}
		if parentName.text == "repr", following == "(", !isType, !isAugmentation {
			// How the objects are laid out in memory; kept as written.
			lexer.position = parentEnd
			traits.representation = try parseParenthesizedTerm().expression
			return true
		}
		if CharacterClass.isOne(following, of: ":(") {
			if following == "(", isType, !isHiding, declaresTraitModifiers {
				// A type with a value in parentheses is no parent: the
				// routine the program declares for traits gets the
				// class, the type and the value.
				lexer.position = traitStart
				if let custom = try parseCustomTrait(traitStart: traitStart) {
					traits.customTraits.append(custom)
					return true
				}
			}
			// A parent with an adverb or an argument.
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
		guard isType else {
			if isHiding {
				throw invalidTypeName(parentName, at: parentEnd)
			}
			if Parser.languageTypeTraits.contains(parentName.text) {
				throw notYetImplemented("Traits on classes", at: traitStart)
			}
			if declaredPackageKeywords[parentName.text] != nil {
				// A module or a package has no objects a class could add to.
				throw makeError(
					.custom(
						typeName: "X::Inheritance::Unsupported",
						fields: [
							SyntaxError.Field("child-typename", .string(name.text)),
							SyntaxError.Field("parent", .type(parentName.text)),
						],
						message: "\(parentName.text) does not support inheritance, so \(name.text) cannot inherit from it"),
					at: parentEnd)
			}
			// Any other word after `is` should be a parent.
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
		if isAugmentation {
			throw parentAfterComposition(of: name, at: parentStart)
		}
		// A class that is only announced, and one whose body is still
		// being read, is not ready to be a parent.
		let isOpen = classContexts.contains { $0.kind == .class && !$0.isAugmentation && $0.name == parentName }
		let isStubbed = classRecord(named: parentName.text)?.isStub ?? false
		if isOpen || isStubbed {
			// The child is named with the classes it stands in.
			var enclosing = classContexts.filter { $0.kind == .class }.map { $0.name.text }
			if enclosing.last == name.text {
				enclosing.removeLast()
			}
			let childName = (enclosing + [name.text]).joined(separator: "::")
			throw makeError(
				.custom(
					typeName: "X::Inheritance::NotComposed",
					fields: [
						SyntaxError.Field("child-name", .string(childName)),
						SyntaxError.Field("parent-name", .string(parentName.text)),
					],
					message:
						"'\(childName)' cannot inherit from '\(parentName.text)' because '\(parentName.text)' isn't composed yet (maybe it is stubbed)"
				),
				at: parentStart)
		}
		// With arguments the same name stands for another type each time
		// (`is R[3] is R[4]`); whether two of those are one is known only
		// when the arguments have values.
		if traits.parents.contains(where: { $0.name == parentName && $0.arguments == nil }), lexer.scalar(at: parentEnd) != "[" {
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
		let parent = TypeConstraint(
			name: parentName, arguments: parentArguments, definedness: nil, coercionSource: nil,
			range: SourceRange(parentStart, lexer.position))
		traits.parents.append(parent)
		if isHiding {
			traits.hiddenParents.append(parent)
		}
		return true
	}

	/// Parses a parent whose name is an expression in parentheses after
	/// two colons, as in `is ::("Int")`; the cursor is on the colons and
	/// ends up just past the closing parenthesis. The text of the
	/// expression has to be known while the program is read, and has to
	/// name a type.
	@inline(never)
	mutating func parseComputedParent(
		_ traits: inout ClassTraits,
		of name: Name,
		isHiding: Bool,
		isAugmentation: Bool
	) throws -> Bool {
		let parentStart = lexer.position
		lexer.advance()
		lexer.advance()
		let parentName = try parseComputedTypeName(keyword: "class")
		guard environment.classify(parentName) == .type else {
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
		if isAugmentation {
			throw parentAfterComposition(of: name, at: parentStart)
		}
		if parentName == name {
			throw makeError(
				.custom(
					typeName: "X::Inheritance::SelfInherit",
					fields: [SyntaxError.Field("name", .string(name.text))],
					message: "'\(name.text)' cannot inherit from itself."),
				at: parentStart)
		}
		let parent = TypeConstraint(
			name: parentName, arguments: nil, definedness: nil, coercionSource: nil,
			range: SourceRange(parentStart, lexer.position))
		traits.parents.append(parent)
		if isHiding {
			traits.hiddenParents.append(parent)
		}
		return true
	}

	/// Parses the adverbs written directly after the name of a class or
	/// a role, as in `C:ver<1.2>:auth<me>`; the cursor is just past the
	/// name and ends up past the last adverb. Only `ver`, `auth` and
	/// `api` say something about a type.
	/// - Parameter augmenting: The name is that of a type being added to,
	///   which takes no adverb; `ver` and `api` are read and dropped.
	@inline(never)
	mutating func parseTypeNameAdverbs(augmenting: Bool = false) throws -> [PairLiteral] {
		var adverbs: [PairLiteral] = []
		while lexer.peek() == ":", lexer.peek(1) != ":", let wordEnd = lexer.identifierEnd(from: lexer.position + 1) {
			let word = lexer.source.text(in: (lexer.position + 1)..<wordEnd)
			if augmenting && word != "ver" && word != "api" {
				throw makeError(
					.custom(
						typeName: "X::Syntax::Augment::Adverb", fields: [],
						message: "Cannot put adverbs on a typename when augmenting"),
					at: wordEnd)
			}
			guard word == "ver" || word == "auth" || word == "api" else {
				throw makeError(
					.custom(
						typeName: "X::Syntax::Type::Adverb",
						fields: [SyntaxError.Field("adverb", .string(word))],
						message: "Cannot use adverb \(word) on a type name "
							+ "(only 'ver', 'auth' and 'api' are understood)"),
					at: wordEnd)
			}
			var pair = try parseColonPair()
			if !augmenting {
				if let text = try computedTypeAdverbText(pair.value) {
					pair.value = Expr(kind: .string(text), range: pair.value.range)
				}
				adverbs.append(pair)
			}
		}
		return adverbs
	}

	/// The text of the value of an adverb on the name of a type that is
	/// not written out (`:ver("1." ~ 5)`): what the type says about itself
	/// is settled while the program is read, so the value is computed here
	/// and now, in the scope the declaration stands in.
	/// - Returns: The text; nil for a value that is written out, which is
	///   left as it is, and for one that gives no text.
	@inline(never)
	mutating func computedTypeAdverbText(_ value: Expr) throws -> String? {
		var inner = value
		if case .parentheses(let statements) = value.kind, statements.count == 1,
			case .expression(let only) = statements[0].kind
		{
			inner = only
		}
		switch inner.kind {
		case .string, .wordList, .integer, .decimal:
			return nil
		case .methodCall(let call):
			// A version written as a literal (`:ver(v1.2.3)`): its text is
			// what stands after the `v`.
			if case .typeName(let type) = call.invocant.kind, type.text == Parser.versionType, call.name == "new",
				call.arguments.arguments.count == 1, case .positional(let only) = call.arguments.arguments[0],
				case .string(let text) = only.kind
			{
				return text
			}
			return try environment.compileTimeText(of: value, range: value.range)
		default:
			return try environment.compileTimeText(of: value, range: value.range)
		}
	}

	/// Checks that a package, a class or a role whose head ends in a
	/// semicolon may take the rest of the file; the cursor is on the
	/// semicolon or just past the head.
	/// - Parameters:
	///   - what: The keyword of the declaration.
	///   - inSubscope: The declaration stands in a block, not at the top of the file.
	///   - hadPackage: A package, a class or a role was declared in front of this one.
	///   - position: Where the head ends.
	@inline(never)
	func checkUnitDeclaration(of what: String, inSubscope: Bool, hadPackage: Bool, at position: Int) throws {
		// A package that holds the rest of the file is a scope as well, so
		// an earlier package is looked for first.
		if hadPackage {
			throw makeError(
				.custom(
					typeName: "X::UnitScope::TooLate",
					fields: [SyntaxError.Field("what", .string(what))],
					message: "Too late for unit-scoped \(what) definition;\nPlease use the block form."),
				at: position)
		}
		if inSubscope {
			throw makeError(
				.custom(
					typeName: "X::UnitScope::Invalid",
					fields: [
						SyntaxError.Field("what", .string(what)),
						SyntaxError.Field("where", .string("in a subscope")),
						SyntaxError.Field("suggestion", .string("Please use the block form.")),
					],
					message: "A unit-scoped \(what) definition is not allowed in a subscope;\n"
						+ "Please use the block form."),
				at: position)
		}
	}

	/// Parses a trait after `also` in the body of a class or a role, as
	/// in `also is Parent`; the cursor is just past `also`. The trait
	/// joins those of the head, behind them.
	@inline(never)
	mutating func parseAlsoTrait(start: Int) throws -> TermResult {
		// The traits belong to the type whose body the statement stands
		// in directly; a method or a block in the body has none.
		var standsInBody = false
		if let kind = scopeFacts[scopeFacts.count - 1].kind {
			switch kind {
			case .classBody, .roleBody:
				standsInBody = true
			default:
				break
			}
		}
		guard standsInBody, let context = classContexts.last else {
			throw makeError(.adHoc(payload: "Could not find target for 'also'"), at: start)
		}
		try lexer.skipWhitespace()
		let traitStart = lexer.position
		var traits = context.traits
		let found: Bool
		if context.kind == .role {
			found = try parseRoleTrait(&traits, of: context.name)
		} else {
			found = try parseClassTrait(&traits, of: context.name, nameStart: start, isAugmentation: context.isAugmentation)
		}
		guard found else {
			throw makeError(.adHoc(payload: "No valid trait found after 'also'"), at: traitStart)
		}
		classContexts[classContexts.count - 1].traits = traits
		if context.kind == .class {
			// The attributes of a role taken in here may be used directly as well.
			classContexts[classContexts.count - 1].composedRoles = traits.roles.map { $0.name.text }
		}
		// The trait ends where its last character stands: the space a
		// trait leaves read behind it is no part of it.
		var traitEnd = lexer.position
		while traitEnd > traitStart, CharacterClass.isWhitespace(lexer.scalar(at: traitEnd - 1)) {
			traitEnd -= 1
		}
		let written = lexer.source.text(in: traitStart..<traitEnd)
		return TermResult(
			expression: Expr(kind: .alsoTrait(written), range: SourceRange(start, traitEnd)),
			acceptsPostfix: false)
	}

	/// Refuses a parameter of a method named `%_` that does not collect the
	/// named arguments, as in `method m(:%_)`: the method takes those under
	/// this very name without saying so. A method that collects them under
	/// another name, or that refuses them, may use the name. The scope of
	/// the method is the current one.
	/// - Parameter position: Where the name of the method starts.
	@inline(never)
	func refuseOwnNamedRest(of signature: Signature, methodAt position: Int) throws {
		guard !scopeFacts[scopeFacts.count - 1].takesNamedRest,
			signature.parameters.contains(where: { $0.variable?.text == "%_" })
		else {
			return
		}
		throw makeError(
			.custom(
				typeName: "X::Redeclaration",
				fields: [
					SyntaxError.Field("symbol", .string("%_")),
					SyntaxError.Field("postfix", .string("")),
					SyntaxError.Field("what", .string("symbol")),
				],
				message: "Redeclaration of symbol '%_'."),
			at: position)
	}

	// MARK: Trust

	/// Parses `trusts Name` in a class: the type named may call the
	/// private methods of the class. The cursor is on the keyword, which
	/// ends at `keywordEnd`.
	///
	/// The word is the keyword while the program declares nothing under
	/// it. The statement belongs to the innermost class or role around
	/// it, wherever in the body it stands; only a class can trust. One
	/// name follows, which has to be known: a type, also one that is only
	/// announced, or the package every program starts in.
	/// - Returns: The term, or nil (with the cursor unmoved) where the
	///   word is no keyword.
	@inline(never)
	mutating func parseTrustDeclaration(start: Int, keywordEnd: Int) throws -> TermResult? {
		guard environment.classify(Name("trusts")) == .unknown else {
			return nil
		}
		let following = lexer.scalar(at: keywordEnd)
		guard CharacterClass.isWhitespace(following) || following == "#" else {
			throw makeError(.adHoc(payload: "Whitespace required after keyword 'trusts'"), at: keywordEnd)
		}
		guard let context = classContexts.last, context.kind == .class else {
			throw makeError(.adHoc(payload: "Could not find target for 'trusts'"), at: keywordEnd)
		}
		lexer.position = keywordEnd
		try lexer.skipWhitespace()
		guard let (name, nameEnd) = peekQualifiedName() else {
			throw makeError(.malformed(what: "trusts"), at: lexer.position)
		}
		guard isTypeName(name) || name.text == Parser.globalPackageName || standsInPackage(name) else {
			throw makeError(.undeclared(what: "Type", symbol: name.text), at: nameEnd)
		}
		let type = TypeConstraint(name: name, range: SourceRange(lexer.position, nameEnd))
		lexer.position = nameEnd
		var probe = lexer
		try probe.skipWhitespace()
		if probe.peek() == "," {
			// One statement trusts one type.
			throw makeError(.confused(reason: "Confused"), at: nameEnd)
		}
		let declaration = TrustDeclaration(trusted: type, truster: context.name)
		return TermResult(
			expression: Expr(kind: .trustDeclaration(declaration), range: SourceRange(start, nameEnd)),
			acceptsPostfix: false)
	}

	/// True inside the block of a package declared under the name, as in
	/// `module M { class A { trusts M } }`: the code of the package may be
	/// trusted although the name stands for no type.
	func standsInPackage(_ name: Name) -> Bool {
		return scopeFacts.contains { facts in
			if case .package(let declared)? = facts.kind {
				return declared == name
			}
			return false
		}
	}

	/// The package every program starts in, as a type that may be trusted.
	static let globalPackageName = "GLOBAL"

	// MARK: Augmentation

	/// Parses `augment class Name { … }`; the cursor is just past
	/// `augment`.
	///
	/// The body is read like the body of a class, in a scope of that
	/// kind; nothing is declared for the name. What the class has
	/// already is not known here, so the attributes the body uses
	/// directly are not checked.
	@inline(never)
	mutating func parseAugmentation(start: Int) throws -> TermResult {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		guard let word = lexer.peekIdentifier(), isKeywordEnd(at: word.end) else {
			throw makeError(.malformed(what: "augment"), at: keywordEnd)
		}
		let closedKinds: Set<String> = ["role", "module", "package", "subset", "enum"]
		guard word.text == "class" || word.text == "grammar" || closedKinds.contains(word.text) else {
			if Parser.stateRefusedDeclarators.contains(word.text) {
				throw makeError(
					.custom(
						typeName: "X::Declaration::Scope",
						fields: [
							SyntaxError.Field("scope", .string("augment")),
							SyntaxError.Field("declaration", .string(word.text)),
						],
						message: "Cannot use 'augment' with \(word.text) declaration"),
					at: word.end)
			}
			throw makeError(.malformed(what: "augment"), at: keywordEnd)
		}
		// The permission is asked for before anything is said about the type.
		if !allowsMonkeyTyping {
			throw makeError(
				.custom(
					typeName: "X::Syntax::Augment::WithoutMonkeyTyping", fields: [],
					message: "augment not allowed without 'use MONKEY-TYPING'"),
				at: word.end)
		}
		lexer.position = word.end
		try lexer.skipWhitespace()
		if lexer.peek() == ":" && lexer.peek(1) == ":" && CharacterClass.isIdentifierStart(lexer.peek(2)) {
			lexer.advance()
			lexer.advance()
		}
		let nameStart = lexer.position
		let written: Name
		let nameEnd: Int
		if lexer.peek() == ":" && lexer.peek(1) == ":" && lexer.peek(2) == "(" {
			// `augment class ::("Int")`: the name is the text of an expression.
			lexer.advance()
			lexer.advance()
			written = try parseComputedTypeName(keyword: word.text)
			nameEnd = lexer.position
		} else if let (found, foundEnd) = peekQualifiedName() {
			written = found
			nameEnd = foundEnd
		} else {
			if lexer.peek() == "{" || lexer.peek() == ":" {
				throw makeError(
					.custom(
						typeName: "X::Anon::Augment",
						fields: [SyntaxError.Field("package-kind", .string(word.text))],
						message: "Cannot augment anonymous \(word.text)"),
					at: nameStart)
			}
			throw makeError(.malformed(what: "augment"), at: word.end)
		}
		lexer.position = nameEnd
		_ = try parseTypeNameAdverbs(augmenting: true)
		var name = written
		if environment.classify(name) != .type, let owner = classContexts.last(where: { $0.kind == .class }) {
			// In the body of a class the short name of a class declared
			// in that class stands for it, also when the body is one that
			// only adds to the class.
			let inner = Name(parts: owner.name.parts + written.parts)
			if environment.classify(inner) == .type {
				name = inner
			}
		}
		if (word.text == "module" || word.text == "package") && declaredPackageKeywords[written.text] != nil {
			// A module or a package is no type, and is closed all the same.
			throw makeError(
				.custom(
					typeName: "X::Syntax::Augment::Illegal",
					fields: [SyntaxError.Field("package", .string(written.text))],
					message: "Cannot augment \(written.text) because it is closed"),
				at: nameEnd)
		}
		// A constant declared with a type alone as its value names that type.
		guard environment.classify(name) == .type || environment.typeNamed(byConstant: name.text) != nil else {
			throw makeError(
				.custom(
					typeName: "X::Augment::NoSuchType",
					fields: [
						SyntaxError.Field("package-kind", .string(word.text)),
						SyntaxError.Field("package", .string(name.text)),
					],
					message: "You tried to augment \(word.text) \(name.text), but it does not exist"),
				at: nameEnd)
		}
		if word.text == "role" && roleAttributes[name.text] == nil {
			// The name is that of a type of another kind.
			throw makeError(
				.custom(
					typeName: "X::Redeclaration",
					fields: [
						SyntaxError.Field("symbol", .string(name.text)),
						SyntaxError.Field("what", .string("symbol")),
						SyntaxError.Field("postfix", .string("")),
					],
					message: "Redeclaration of symbol '\(name.text)'."),
				at: nameEnd)
		}
		if closedKinds.contains(word.text) || roleAttributes[name.text] != nil {
			throw makeError(
				.custom(
					typeName: "X::Syntax::Augment::Illegal",
					fields: [SyntaxError.Field("package", .string(name.text))],
					message: "Cannot augment \(name.text) because it is closed"),
				at: nameEnd)
		}
		let nameRange = SourceRange(nameStart, nameEnd)

		var traits = ClassTraits()
		while try parseClassTrait(&traits, of: name, nameStart: nameStart, isAugmentation: true) {
		}
		guard lexer.peek() == "{" else {
			if lexer.peek() == ";" {
				throw makeError(
					.custom(
						typeName: "X::UnitScope::TooLate",
						fields: [SyntaxError.Field("what", .string(word.text))],
						message: "Too late for unit-scoped \(word.text) definition;\nPlease use the block form."),
					at: lexer.position)
			}
			throw makeError(.missing(what: "block"), at: nameEnd)
		}
		let bodyScope = openScope(.classBody(name))
		var context = ClassContext(name: name)
		context.traits = traits
		context.isAugmentation = true
		// A class read by this parser has attributes that are known.
		let earlier = classRecord(named: name.text)
		let knownAttributes = earlier?.attributes
		if let knownAttributes {
			context.attributes = knownAttributes
		}
		if let earlier {
			context.earlierSingles = earlier.singleMembers
		}
		classContexts.append(context)
		regexMethodHomes.append(scopeFacts.count)
		let body = try parseBraces(scope: bodyScope)
		regexMethodHomes.removeLast()
		var closed = classContexts.removeLast()
		closeScope()
		try checkMemberClashes(of: closed, at: lexer.position)
		closed.composedRoles = closed.traits.roles.map { $0.name.text }
		// The record is looked for again: the body may have declared
		// classes of its own, and those it declared with `my` are gone.
		let recordName = name.text
		updateClassRecord(named: recordName) { record in
			// A class that was only announced is defined by what is added
			// to it.
			record.isStub = false
			for (member, use) in closed.members where use.hasSingle {
				record.singleMembers.insert(member)
			}
		}
		if knownAttributes != nil, let brought = attributes(ofRoles: closed.composedRoles) {
			try checkAttributeUses(of: closed)
			let merged = closed.attributes.union(brought)
			updateClassRecord(named: recordName) { $0.attributes = merged }
		} else {
			updateClassRecord(named: recordName) { $0.attributes = nil }
		}

		var augmentation = TypeAugmentation(
			name: name, nameRange: nameRange, isGrammar: word.text == "grammar", roles: closed.traits.roles, body: body)
		augmentation.attributeCount = closed.attributeCount
		try environment.typeAugmented(augmentation)
		return TermResult(
			expression: Expr(kind: .typeAugmentation(augmentation), range: SourceRange(start, lexer.position)))
	}

	/// Parses an attribute declared by a text that stands in the body of a
	/// class without showing it (``implicitClassBody``); the cursor is just
	/// past the keyword `has`.
	///
	/// The declaration is read as the only statement of a body that adds to
	/// that class, as if `augment class Name { has … }` were written, and
	/// the node says that nobody wrote it so.
	/// - Parameters:
	///   - owner: The class the text stands in.
	///   - start: Where the keyword starts.
	@inline(never)
	mutating func parseImplicitAttribute(of owner: Name, start: Int) throws -> TermResult {
		let bodyScope = openScope(.classBody(owner))
		var context = ClassContext(name: owner)
		context.isAugmentation = true
		classContexts.append(context)
		regexMethodHomes.append(scopeFacts.count)
		let declared: TermResult
		do {
			declared = try parseAttributeDeclaration(start: start)
		} catch {
			regexMethodHomes.removeLast()
			classContexts.removeLast()
			_ = closeScope()
			throw error
		}
		regexMethodHomes.removeLast()
		let closed = classContexts.removeLast()
		_ = closeScope()
		let range = SourceRange(start, lexer.position)
		let statement = Statement(kind: .expression(declared.expression), range: range)
		let body = Block(statements: [statement], scope: bodyScope, range: range)
		var augmentation = TypeAugmentation(name: owner, nameRange: SourceRange(start, start), body: body)
		augmentation.attributeCount = closed.attributeCount
		augmentation.isImplicit = true
		return TermResult(expression: Expr(kind: .typeAugmentation(augmentation), range: range))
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
		guard !context.attributeUses.isEmpty else {
			return
		}
		// A variable of the class written with a dot answers to the
		// name of an attribute as well.
		var declared = context.attributes.union(context.classVariables)
		if context.kind == .class {
			guard let brought = attributes(ofRoles: context.composedRoles) else {
				return
			}
			declared.formUnion(brought)
		}
		for use in context.attributeUses where !declared.contains(use.sigil.rawValue + use.name) {
			// The names of the type are put together for the error alone.
			let kind = context.kind.rawValue
			let name = context.name.text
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

	/// The error for a parent named by a body that adds to a class: the
	/// parents of a class are settled once its declaration has closed.
	/// - Parameter position: Where the name of the parent starts.
	func parentAfterComposition(of name: Name, at position: Int) -> SyntaxError {
		makeError(.adHoc(payload: "Parents cannot be added to class '\(name.text)' after it has been composed"), at: position)
	}

	/// The name a class or a role being read has with the classes and
	/// roles its declaration stands in, as an error names it.
	func enclosedTypeName(of context: ClassContext) -> String {
		var names = classContexts.map { $0.name.text }
		if names.last != context.name.text {
			names.append(context.name.text)
		}
		return names.joined(separator: "::")
	}

	/// Takes note of a method, a submethod or a regex declared without a
	/// declarator directly in the body of a class or a role; the body is
	/// the innermost one being read.
	///
	/// The methods of a body share one set of names whatever keyword
	/// declares them. A name declared alone is taken: a second declaration
	/// alone and a `proto` clash with it at once. A `multi` next to it is
	/// reported when the body of a class closes; a role may have both.
	/// - Parameters:
	///   - name: The name of the method.
	///   - kind: The keyword as the error names it: `method`, `submethod` or `regex`.
	///   - multiplicity: Whether `multi` or `proto` introduced the declaration.
	///   - position: Where the name stands.
	@inline(never)
	mutating func noteMember(_ name: String, kind: String, multiplicity: RoutineMultiplicity, at position: Int) throws {
		guard !classContexts.isEmpty else {
			return
		}
		// The context is read and written where it is kept: a copy held
		// across the write would have the whole table of members copied
		// for every method.
		let last = classContexts.count - 1
		var use = classContexts[last].members[name] ?? MemberUse()
		var isDuplicate = false
		switch multiplicity {
		case .single:
			isDuplicate = use.hasSingle || use.hasProto
			use.hasSingle = true
		case .proto:
			isDuplicate = use.hasSingle || use.hasProto
			use.hasProto = true
		case .multi:
			use.hasMulti = true
		}
		if isDuplicate {
			let typeName = enclosedTypeName(of: classContexts[last])
			throw makeError(
				.custom(
					typeName: "X::Method::Duplicate",
					fields: [
						SyntaxError.Field("method-type", .string(kind)),
						SyntaxError.Field("method", .string(name)),
						SyntaxError.Field("typename", .string(typeName)),
					],
					message: "Package '\(typeName)' already has a \(kind) '\(name)' (did you mean to declare a multi method?)"),
				at: position)
		}
		classContexts[last].members[name] = use
		if use.hasMulti, classContexts[last].multiClash == nil,
			use.hasSingle || classContexts[last].earlierSingles.contains(name)
		{
			classContexts[last].multiClash = name
		}
	}

	/// Notes a private method declared directly in the body of a class or
	/// a role, and refuses a second one of its name: a type has one
	/// private method of a name, with or without `multi` in front of it.
	///
	/// Private methods have names of their own: one may share its name
	/// with a method called with a dot. They are kept among the members
	/// with their mark in front.
	/// - Parameters:
	///   - name: The name of the method, without the mark.
	///   - position: Where the name stands.
	@inline(never)
	mutating func notePrivateMember(_ name: String, at position: Int) throws {
		guard !classContexts.isEmpty else {
			return
		}
		let last = classContexts.count - 1
		let key = "!" + name
		if classContexts[last].members[key] != nil || classContexts[last].earlierSingles.contains(key) {
			let typeName = enclosedTypeName(of: classContexts[last])
			throw makeError(
				.adHoc(payload: "Private method '\(name)' already declared in package \(typeName)"), at: position)
		}
		var use = MemberUse()
		use.hasSingle = true
		classContexts[last].members[key] = use
	}

	/// Reports, when the body of a class has closed, what its members
	/// cannot share: a name that a `multi` and a method declared alone both
	/// have, and an accessor two attributes ask for.
	/// - Parameter position: Where the error is reported.
	@inline(never)
	func checkMemberClashes(of context: ClassContext, at position: Int) throws {
		guard context.kind == .class else {
			return
		}
		if let name = context.multiClash {
			throw makeError(
				.adHoc(
					payload: "Cannot have a multi candidate for '\(name)' when an only method "
						+ "is also in the package '\(enclosedTypeName(of: context))'"),
				at: position)
		}
		if let name = context.accessorClash {
			throw makeError(
				.adHoc(payload: "Two or more attributes declared that both want an accessor method '\(name)'"),
				at: position)
		}
	}

	/// Refuses a declaration that would belong to a package although it
	/// stands in the body of a role, or in a routine or a block of that
	/// body. That body is not one place: it exists once for every class
	/// the role is added to, so there is no package for the name. Only
	/// `my` declares there; a class declared so has a package of its own
	/// again.
	/// - Parameters:
	///   - scope: The declarator in front of the declaration, if any. A
	///     caller whose declaration belongs to the block when nothing is
	///     written (a routine, a variable) asks only for `our`.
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
			if name != owner, environment.classify(name) == .term || declaredPackageKeywords[name.text] != nil {
				// A value with a name, like a key of an enumeration: it
				// is known, and it is nothing a type could be made of.
				let target = owner?.text ?? ""
				throw makeError(
					.custom(
						typeName: "X::Composition::NotComposable",
						fields: [
							SyntaxError.Field("target-name", .string(target)),
							SyntaxError.Field("composer", .string(name.text)),
						],
						message: "\(name.text) is not composable, so \(target) cannot compose it"),
					at: nameEnd)
			}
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
	/// - Parameter isUnit: `unit` stands in front: a semicolon in place
	///   of the body gives the role the rest of the file.
	mutating func parseRoleDeclaration(start: Int, scope: DeclarationScope?, isUnit: Bool = false) throws -> TermResult {
		let keywordEnd = lexer.position
		// What holds where the head stands counts: a module loaded in
		// the body changes the declarations after it.
		let declarator = packageDeclarators.isEmpty ? nil : packageDeclarators["role"]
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
		var adverbs: [PairLiteral] = []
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
			name = written
			nameEnd = writtenEnd
			lexer.position = nameEnd
			adverbs = try parseTypeNameAdverbs()
		}
		let nameRange = SourceRange(nameStart, nameEnd)
		let hadPackage = hasDeclaredPackage
		// The scope the role stands in is the innermost one until the
		// scope of the role opens.
		let standsInSubscope = scopeFacts.count > 1
		if !isAnonymous {
			try checkPackageScope(scope, declaring: "role", at: nameStart)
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

		var headTraits = ClassTraits()
		while try parseRoleTrait(&headTraits, of: name) {
		}
		classContexts[classContexts.count - 1].traits = headTraits

		if isUnit && lexer.peek() == ";" {
			try checkUnitDeclaration(
				of: "role", inSubscope: standsInSubscope, hadPackage: hadPackage, at: lexer.position)
		} else if lexer.peek() != "{" {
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
		let body: Block
		if lexer.peek() == "{" {
			body = try parseBraces(scope: bodyScope)
		} else {
			body = try parseUnitBody(scope: bodyScope)
		}
		regexMethodHomes.removeLast()
		let context = classContexts.removeLast()
		closeScope()
		try checkAttributeUses(of: context)
		let roles = context.traits.roles
		let export = context.traits.export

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

		var declaration = RoleDeclaration(
			scope: scope, name: name, nameRange: nameRange, signature: signature, roles: roles, body: body,
			export: export)
		declaration.isRW = context.traits.isRW
		declaration.isHidden = context.traits.isHidden
		declaration.attributeCount = context.attributeCount
		if !context.classVariables.isEmpty {
			declaration.classVariables = context.classVariables.sorted()
		}
		declaration.adverbs = adverbs
		declaration.parents = context.traits.parents
		declaration.customTraits = context.traits.customTraits
		declaration.declarator = declarator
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
		return traitWordEnd("export", after: isEnd)
	}

	/// The offset just past the given word of a trait such as `is rw`,
	/// when that is what follows the `is` that ends at `isEnd`; nil when
	/// something else follows. A type the program gave that name is not
	/// the trait, and neither is the word with an adverb.
	func traitWordEnd(_ expected: String, after isEnd: Int) -> Int? {
		var probe = lexer
		probe.position = isEnd
		guard (try? probe.skipWhitespace()) != nil, let word = probe.peekIdentifier(), word.text == expected,
			!CharacterClass.isOne(lexer.scalar(at: word.end), of: ":<["),
			environment.classify(Name(word.text)) != .type
		else {
			return nil
		}
		return word.end
	}

	/// Parses one trait of a role, in its head or after `also` in its
	/// body: a role after `does`, `is export` or `is rw`. The cursor is
	/// in front of the trait or the space before it and ends up just
	/// past the trait.
	/// - Parameters:
	///   - traits: What the role has so far; the trait is added.
	///   - name: The role, which cannot be added to itself.
	/// - Returns: False, with the cursor on what follows the space, when
	///   no trait stands there.
	@inline(never)
	mutating func parseRoleTrait(_ traits: inout ClassTraits, of name: Name) throws -> Bool {
		try lexer.skipWhitespace()
		guard let trait = lexer.peekIdentifier(), Parser.traitKeywords.contains(trait.text),
			isKeywordEnd(at: trait.end)
		else {
			return false
		}
		if trait.text == "is", let exportEnd = exportTraitWordEnd(after: trait.end) {
			let traitStart = lexer.position
			lexer.position = exportEnd
			traits.export = try parseExportTrait(traitStart: traitStart, adding: traits.export)
			return true
		}
		if trait.text == "is", let wordEnd = traitWordEnd("rw", after: trait.end), lexer.scalar(at: wordEnd) != "(" {
			traits.isRW = true
			lexer.position = wordEnd
			return true
		}
		if trait.text == "is", let wordEnd = traitWordEnd("hidden", after: trait.end), lexer.scalar(at: wordEnd) != "(" {
			traits.isHidden = true
			lexer.position = wordEnd
			return true
		}
		if trait.text == "is", declaresTraitModifiers, let custom = try parseTypeCustomTrait() {
			traits.customTraits.append(custom)
			return true
		}
		if trait.text == "is" {
			// A type after `is` is a parent for every class the role is added to.
			let traitStart = lexer.position
			lexer.position = trait.end
			try lexer.skipWhitespace()
			let parentStart = lexer.position
			if let (parentName, parentEnd) = peekQualifiedName(), environment.classify(parentName) == .type,
				!CharacterClass.isOne(lexer.scalar(at: parentEnd), of: ":(")
			{
				lexer.position = parentEnd
				var parentArguments: TypeArguments? = nil
				if lexer.peek() == "[" {
					parentArguments = try parseTypeArguments()
				}
				traits.parents.append(
					TypeConstraint(
						name: parentName, arguments: parentArguments, definedness: nil, coercionSource: nil,
						range: SourceRange(parentStart, lexer.position)))
				return true
			}
			if declaresTraitModifiers, let (typeName, typeEnd) = peekQualifiedName(),
				environment.classify(typeName) == .type, lexer.scalar(at: typeEnd) == "("
			{
				// A type with a value in parentheses is no parent: the
				// routine the program declares for traits gets the role,
				// the type and the value.
				lexer.position = traitStart
				if let custom = try parseCustomTrait(traitStart: traitStart) {
					traits.customTraits.append(custom)
					return true
				}
			}
			lexer.position = traitStart
		}
		guard trait.text == "does" else {
			throw notYetImplemented(trait.text == "is" ? "Parents and traits on roles" : "Traits on roles", at: lexer.position)
		}
		lexer.position = trait.end
		try lexer.skipWhitespace()
		traits.roles.append(try parseComposedRole(refusing: name))
		return true
	}

	// MARK: Subsets

	/// Parses a `subset` declaration; the cursor is just past the keyword.
	///
	/// The parts after the name: `of` and the type that is narrowed, then
	/// `where` and the condition; either may be left out. `is export`
	/// stands anywhere in front of `where`. The condition
	/// runs to the next loose operator, commas included.
	/// - Parameter typeInFront: The type written between the declarator
	///   and the keyword, as in `my Str subset S`: the type that is narrowed.
	mutating func parseSubsetDeclaration(
		start: Int,
		scope: DeclarationScope?,
		typeInFront: TypeConstraint? = nil
	) throws -> TermResult {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		let nameStart = lexer.position
		var name = SubsetDeclaration.anonymousName(at: nameStart)
		var nameRange = SourceRange(nameStart, nameStart)
		var isAnonymous = true
		if lexer.matches("::") && !CharacterClass.isIdentifierStart(lexer.peek(2)) {
			// Two colons in the place of the name: the type is a value only.
			lexer.advance(2)
		} else {
			guard let (written, nameEnd) = peekQualifiedName() else {
				throw makeError(.malformed(what: "subset"), at: keywordEnd)
			}
			if lexer.scalar(at: nameEnd) == ":" {
				throw notYetImplemented("Adverbs on the name of a subset", at: nameEnd)
			}
			name = written
			nameRange = SourceRange(nameStart, nameEnd)
			isAnonymous = false
			lexer.position = nameEnd
			// The body of a role has no package for the name.
			try checkPackageScope(scope, declaring: "subset", at: nameStart)
		}

		var baseType = typeInFront
		var constraint: WhereClause? = nil
		var customTraits: [CustomTrait] = []
		// The cursor stays just past the last part read: the space after it
		// belongs to the declaration only when another part follows.
		var export: ExportTrait? = nil
		var probe = lexer
		try probe.skipWhitespace()
		// `of` and `is export` come in either order, both in front of `where`.
		while let word = probe.peekIdentifier(), isKeywordEnd(at: word.end) {
			if word.text == "is", declaresTraitModifiers, exportTraitWordEnd(after: word.end) == nil {
				// A trait of the program's own, for its routine to judge.
				lexer.position = probe.position
				guard let custom = try parseCustomTrait(traitStart: probe.position) else {
					throw notYetImplemented("Traits on subsets", at: probe.position)
				}
				customTraits.append(custom)
			} else if word.text == "of", let typeInFront {
				// The type that is narrowed is said once.
				throw makeError(
					.adHoc(
						payload: "Subset '\(name.text)' already has the type \(typeInFront.text); "
							+ "'of' cannot give it another"),
					at: probe.position)
			} else if word.text == "of" && baseType == nil {
				lexer.position = word.end
				try lexer.skipWhitespace()
				let typeStart = lexer.position
				guard let (typeName, typeEnd) = peekQualifiedName() else {
					throw makeError(.malformed(what: "trait"), at: typeStart)
				}
				guard isTypeName(typeName), let type = try parseTypeConstraint() else {
					throw invalidTypeName(typeName, at: typeEnd)
				}
				if type.native != nil {
					throw notYetImplemented("Subsets of native types", at: typeStart)
				}
				if type.name.parts.count == 1, scopeFacts.contains(where: { $0.typeCaptures.contains(type.name.text) }) {
					// The type is known only once the signature around is bound.
					throw notYetImplemented("Subsets of a type that a signature captures", at: typeStart)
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
				throw try subsetTraitRefusal(word, of: name, at: probe.position)
			}
			lexer.position = word.end
			try lexer.skipWhitespace()
			if isAtListEnd() {
				throw makeError(.malformed(what: "subset"), at: probe.position)
			}
			constraint = try parseWhereClause(tighterThan: .listPrefix)
		}

		if !isAnonymous {
			try declare(.type(TypeSymbol(name: name, nameRange: nameRange, scope: scope ?? .our)))
			if let export {
				environment.typeExported(name, enumKeys: [], export: export)
			}
		}
		var declaration = SubsetDeclaration(
			scope: scope, name: name, nameRange: nameRange, baseType: baseType, constraint: constraint,
			export: export)
		if !customTraits.isEmpty {
			declaration.customTraits = customTraits
		}
		return TermResult(
			expression: Expr(kind: .subsetDeclaration(declaration), range: SourceRange(start, lexer.position)),
			acceptsPostfix: false)
	}

	/// The error for a trait a subset cannot take: it has no parents and
	/// does no roles, so `is` with a type, `is` with a word nobody knows
	/// and `does` are each refused by what they would have meant for a
	/// class.
	/// - Parameters:
	///   - word: The keyword of the trait.
	///   - name: The name of the subset.
	///   - position: Where the keyword starts.
	@inline(never)
	mutating func subsetTraitRefusal(_ word: IdentifierToken, of name: Name, at position: Int) throws -> SyntaxError {
		guard word.text == "is" || word.text == "does" else {
			return notYetImplemented("Traits on subsets", at: position)
		}
		let saved = lexer.position
		defer {
			lexer.position = saved
		}
		lexer.position = word.end
		try lexer.skipWhitespace()
		guard let (written, writtenEnd) = peekQualifiedName() else {
			return makeError(.malformed(what: "trait"), at: lexer.position)
		}
		let shown = name.text.hasPrefix("<") ? "" : name.text
		if word.text == "does" {
			return makeError(
				.custom(
					typeName: "X::Composition::NotComposable",
					fields: [
						SyntaxError.Field("target-name", .string(shown)),
						SyntaxError.Field("composer", .string(written.text)),
					],
					message: "\(written.text) is not composable, so \(shown) cannot compose it"),
				at: writtenEnd)
		}
		if isTypeName(written) {
			return makeError(
				.custom(
					typeName: "X::Inheritance::Unsupported",
					fields: [
						SyntaxError.Field("child-typename", .string(shown)),
						SyntaxError.Field("parent", .type(written.text)),
					],
					message: "\(written.text) does not support inheritance, so \(shown) cannot inherit from it"),
				at: writtenEnd)
		}
		return makeError(
			.custom(
				typeName: "X::Inheritance::UnknownParent",
				fields: [
					SyntaxError.Field("child", .string(shown)),
					SyntaxError.Field("parent", .string(written.text)),
				],
				message: "'\(shown)' cannot inherit from '\(written.text)' because it is unknown."),
			at: writtenEnd)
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
			return try parseAttributeGroup(start: start, type: nil)
		}
		if let word = lexer.peekIdentifier(), isKeywordEnd(at: word.end),
			["class", "grammar", "role", "module", "package", "subset", "enum"].contains(word.text),
			environment.classify(Name(word.text)) != .type
		{
			// Only a variable or a method belongs to an object.
			throw makeError(
				.custom(
					typeName: "X::Declaration::Scope",
					fields: [
						SyntaxError.Field("scope", .string("has")),
						SyntaxError.Field("declaration", .string(word.text)),
					],
					message: "Cannot use 'has' with \(word.text) declaration"),
				at: word.end)
		}
		var type: TypeConstraint? = nil
		if let method = try parseHasScopedMethod(start: start, returnType: nil) {
			return method
		}
		if lexer.matches("::?") {
			// `has ::?CLASS $.next`: the class the attribute belongs to.
			type = try parseCompileTimeType()
		}
		if CharacterClass.isIdentifierStart(lexer.peek()) {
			// The name of the type ends at space or goes on with its
			// arguments in square brackets, as in `has Array[Int] $.a`,
			// with what it says about definedness, as in `has Int:D $.a`,
			// or with the type it coerces from, as in `has Int() $.a`.
			guard let (typeName, typeEnd) = peekQualifiedName(), isTypeName(typeName),
				CharacterClass.isWhitespace(lexer.scalar(at: typeEnd))
					|| CharacterClass.isOne(lexer.scalar(at: typeEnd), of: "[:(")
			else {
				throw notYetImplemented("Attribute declarations of this form", at: lexer.position)
			}
			type = try parseTypeConstraint()
			try lexer.skipWhitespace()
			if let method = try parseHasScopedMethod(start: start, returnType: type) {
				return method
			}
			if lexer.peek() == "(" {
				return try parseAttributeGroup(start: start, type: type)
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
			throw makeError(.adHoc(payload: "Cannot declare an anonymous 'has' scoped variable"), at: variableStart)
		}
		// Without a twigil the attribute is the one `!` would declare, and
		// the short name stands for it in the methods of the class.
		let hasLexicalAlias = variable.twigil == nil
		try checkAttributeVariable(variable, at: variableStart)
		// The dimensions of a shape belong to the body of the class: they
		// are read in its scope, where no object exists yet.
		let shape = try parseDeclaredShape(sigil: variable.sigil)
		// Braces directly after the name of a hash hold the type of its keys.
		var keyType: TypeConstraint? = nil
		if variable.sigil == .hash, lexer.peek() == "{" {
			keyType = try parseHashKeyShape()
		}
		if shape == nil, keyType == nil, CharacterClass.isOne(lexer.peek(), of: "[{(<") {
			throw notYetImplemented("Shapes in attribute declarations", at: lexer.position)
		}
		var traitDefault: AttributeDefault? = nil
		var isRW = false
		var deprecation: DeprecationTrait? = nil
		var rareTraits = RareAttributeTraits()
		var traits = try parseAttributeTraits(
			sigil: variable.sigil, variableStart: variableStart, traitDefault: &traitDefault, isRW: &isRW,
			deprecation: &deprecation, rare: &rareTraits)
		if let shape {
			traits.shape = shape
		}
		if let keyType {
			traits.keyType = keyType
		}
		if let elementType = rareTraits.elementType {
			// `of` says what the type in front of the variable says.
			if let type {
				throw conflictingTypes(outer: type, inner: elementType)
			}
			type = elementType
		}
		if isRW && variable.twigil != .accessor {
			// Without an accessor there is nothing the trait could make writable.
			let shown = "\(variable.sigil.rawValue)!\(variable.name)"
			worries.append(makeError(.adHoc(payload: "useless use of 'is rw' on \(shown)"), at: variableStart))
		}
		if rareTraits.isReadonly && variable.twigil != .accessor {
			// Nor one the trait could keep from being written to.
			let shown = "\(variable.sigil.rawValue)!\(variable.name)"
			worries.append(makeError(.adHoc(payload: "useless use of 'is readonly' on \(shown)"), at: variableStart))
		}

		// Declared before the default value is read, like a variable.
		try declareAttribute(&variable)

		var defaultValue: AttributeDefault? = nil
		let afterName = lexer.position
		try lexer.skipWhitespace()
		if let match = operators.longestMatch(.infix, in: lexer.scalars, at: lexer.position) {
			switch match.entry.symbol {
			case "=":
				if traits.shape != nil || traits.containerType != nil {
					// The array of every new object is made from its shape,
					// and the object of a type written after `is` from that
					// type: values written here would be lost without a word.
					throw shapedDefaultError(of: variable, at: lexer.position)
				}
				lexer.advance(match.length)
				// A scalar and a routine take one value, everything else
				// takes the whole list that follows.
				let takesItem = variable.sigil == .scalar || variable.sigil == .code
				let limit: Precedence = takesItem ? Precedence.itemAssignment.looser : .listPrefix
				let scope = openScope(.attributeDefault)
				selfDepth += 1
				partialObjectDepth += 1
				let value = try parseExpression(tighterThan: limit, afterInfix: true)
				partialObjectDepth -= 1
				selfDepth -= 1
				let closed = closeScope()
				var written = AttributeDefault(expression: value, scope: scope)
				if !closed.variables.isEmpty {
					written.hoistedVariables = try hoistDefaultVariables(closed.variables, range: value.range)
				}
				defaultValue = written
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

		// Asked once the value is read: a method called on the type with
		// `.=` is called on the type as written.
		let isImplicit = applyAttributesPragma(to: &type, sigil: variable.sigil, at: variableStart)
		var declaration = AttributeDeclaration(
			type: type, variable: variable, defaultValue: defaultValue, hasLexicalAlias: hasLexicalAlias,
			traits: traits, traitDefault: traitDefault, isRW: isRW)
		if let deprecation {
			declaration.deprecation = deprecation
		}
		if !rareTraits.roles.isEmpty {
			declaration.roles = rareTraits.roles
		}
		if let requirement = rareTraits.requirement {
			declaration.requirement = requirement
		}
		if rareTraits.isReadonly {
			declaration.isReadonly = true
		}
		if let buildMode = rareTraits.buildMode {
			declaration.buildMode = buildMode
		}
		if !rareTraits.handles.isEmpty {
			declaration.handles = rareTraits.handles
		}
		// A coercion makes the value it is given into a defined one, so
		// such a type asks for nothing up front.
		if variable.sigil == .scalar, let type, type.definedness == .defined, type.coercionSource == nil,
			defaultValue == nil, traitDefault == nil, rareTraits.requirement == nil
		{
			// Nothing an object could start out with would fit the type.
			let implicit = isImplicit ? ":D by pragma" : ""
			let note = isImplicit ? " (implicit \(implicit))" : ""
			throw makeError(
				.custom(
					typeName: "X::Syntax::Variable::MissingInitializer",
					fields: [
						SyntaxError.Field("type", .string(type.text)),
						SyntaxError.Field("what", .string("attribute")),
						SyntaxError.Field("implicit", .string(implicit)),
						SyntaxError.Field("maybe", .string("marked as required or ")),
					],
					message: "Attribute definition of type \(type.text)\(note) needs to be marked as required "
						+ "or given an initializer"),
				at: variableStart)
		}
		// The value of `is default(…)` is checked where the class is
		// built, which knows the value itself and not only its type.
		if variable.sigil == .scalar, let type, let written = defaultValue?.expression {
			try checkLiteralDefault(written, of: variable, type: type)
		}
		return TermResult(
			expression: Expr(kind: .attributeDeclaration(declaration), range: SourceRange(start, lexer.position)),
			acceptsPostfix: false)
	}

	/// The types whose values a number or a text written out can be told
	/// apart from while the program is read.
	static let literalCheckedTypes: Set<String> = ["Int", "Str"]

	/// Refuses a default value written out as a number or a text that
	/// the type of a scalar attribute can never hold, as in
	/// `has Int $.x = "a"`: no object of the class could ever be built
	/// without a value for the attribute.
	/// - Parameters:
	///   - value: The expression after `=` or in `is default(…)`.
	///   - variable: The attribute.
	///   - type: The type written for the attribute.
	@inline(never)
	func checkLiteralDefault(_ value: Expr, of variable: Variable, type: TypeConstraint) throws {
		// A type written with `:D` or `:U` is shown with it, which the
		// check made when the class is built knows how to word. `:_`
		// says nothing, and is not shown.
		guard type.name.parts.count == 1, Parser.literalCheckedTypes.contains(type.name.text), type.arguments == nil,
			type.coercionSource == nil, type.definedness == nil || type.definedness == .any
		else {
			return
		}
		var inner = value
		if case .parentheses(let statements) = value.kind, statements.count == 1,
			case .expression(let only) = statements[0].kind
		{
			inner = only
		}
		let got: String
		let shown: String
		switch inner.kind {
		case .string(let text):
			got = "Str"
			guard !text.unicodeScalars.contains(where: { $0 == "\"" || $0 == "\\" || $0.value < 0x20 }) else {
				// How such a text is shown is not worked out here; the
				// value is refused when an object is built.
				return
			}
			shown = "\"" + text + "\""
		case .integer:
			got = "Int"
			shown = lexer.source.text(in: inner.range.lowerBound..<inner.range.upperBound)
		default:
			return
		}
		guard got != type.name.text else {
			return
		}
		let attribute = "\(variable.sigil.rawValue)!\(variable.name)"
		throw makeError(
			.custom(
				typeName: "X::TypeCheck::Attribute::Default",
				fields: [
					SyntaxError.Field("name", .string(attribute)),
					SyntaxError.Field("operation", .string("assign")),
					SyntaxError.Field("got", .type(got)),
					SyntaxError.Field("expected", .type(type.name.text)),
				],
				message: "Can never assign default value \(got) (\(shown)) to attribute '\(attribute)', "
					+ "it expects: \(type.name.text)"),
			at: inner.range.lowerBound)
	}

	/// What the traits of few attributes say.
	struct RareAttributeTraits {
		/// `is required`, with its argument.
		var requirement: AttributeRequirement? = nil
		/// `is readonly` is written.
		var isReadonly = false
		/// The type after `of`.
		var elementType: TypeConstraint? = nil
		/// What `is built` says.
		var buildMode: AttributeBuildMode? = nil
		/// What stands after `handles`: empty or one term.
		var handles: [Expr] = []
		/// The roles after `does`.
		var roles: [TypeConstraint] = []
	}

	/// Gives the type of an attribute what `use attributes` says, when
	/// the type is written without `:D`, `:U` or `:_`. An attribute
	/// without a type counts as declared with `Any`; for an array and a
	/// hash the type is that of the elements. A native type and an
	/// attribute that holds a routine are left alone.
	/// - Parameters:
	///   - sigil: The sigil of the attribute.
	///   - position: Where the attribute starts; a type that is made up stands there.
	/// - Returns: True when the pragma changed the type.
	@inline(never)
	func applyAttributesPragma(to type: inout TypeConstraint?, sigil: Sigil, at position: Int) -> Bool {
		guard sigil != .code, let wanted = environment.defaultDefinedness(of: .attributes), wanted != .any else {
			return false
		}
		guard let written = type else {
			type = TypeConstraint(name: Name("Any"), definedness: wanted, range: SourceRange(position, position))
			return true
		}
		guard written.definedness == nil, written.native == nil else {
			return false
		}
		// A type the role is given (`role R[::T] { has T $.a }`) is
		// whatever the class that takes the role says: the pragma adds
		// nothing to a name that stands for no type yet.
		let name = written.name.text
		if scopeFacts.contains(where: { $0.typeCaptures.contains(name) }) {
			return false
		}
		type?.definedness = wanted
		return true
	}

	/// Declares, in the scope an attribute stands in, the variables that
	/// its default value declared directly, as in
	/// `has $.a = my $x = 5`: the value runs when an object is built, but
	/// the variable is one of the body, which the methods further down
	/// can name. A block and `do { … }` in the value keep what they declare.
	/// - Parameters:
	///   - names: The variables the scope of the value declared, each as written.
	///   - range: The source covered by the value.
	/// - Returns: The names that were declared, sorted.
	@inline(never)
	mutating func hoistDefaultVariables(_ names: Set<String>, range: SourceRange) throws -> [String] {
		var hoisted: [String] = []
		for text in names.sorted() {
			let scalars = Array(text.unicodeScalars)
			// A variable with a twigil or a package in its name is no
			// plain variable of a block and stays where it is.
			guard scalars.count > 1, let sigil = Sigil(scalar: scalars[0]), CharacterClass.isIdentifierStart(scalars[1]),
				!text.contains("::")
			else {
				continue
			}
			var name = String.UnicodeScalarView()
			name.append(contentsOf: scalars[1...])
			try declare(.variable(scope: .my, variable: Variable(sigil: sigil, name: String(name), range: range)))
			hoisted.append(text)
		}
		return hoisted
	}

	/// The error for a word after `will` among the traits of an
	/// attribute. The one moment an attribute knows, `build`, is not
	/// handled; any other word is no trait at all.
	/// - Parameters:
	///   - word: The word after `will`.
	///   - position: The offset just past the word.
	@inline(never)
	func unknownAttributePhase(_ word: String, at position: Int) -> SyntaxError {
		if word == "build" {
			return notYetImplemented("The trait 'will build' on attributes", at: position)
		}
		return makeError(
			.custom(
				typeName: "X::Comp::Trait::Unknown",
				fields: [
					SyntaxError.Field("type", .string("will")),
					SyntaxError.Field("subtype", .string(word)),
					SyntaxError.Field("declaring", .string("an attribute")),
					SyntaxError.Field("highexpect", .string("build")),
				],
				message: "Can't use unknown trait 'will' -> '\(word)' in an attribute declaration."),
			at: position)
	}

	/// The error for a value given to an attribute that is an array with
	/// a shape: nothing would put the value into the array of a new object.
	@inline(never)
	func shapedDefaultError(of variable: Variable, at position: Int) -> SyntaxError {
		let owner = classContexts.last
		let kind = owner?.kind.rawValue ?? "class"
		let name = owner?.name.text ?? ""
		let attribute = "\(variable.sigil.rawValue)!\(variable.name)"
		return makeError(
			.custom(
				typeName: "X::Comp::NYI",
				fields: [SyntaxError.Field("feature", .string("Defaults on compound attribute types"))],
				message: "Defaults on compound attribute types not yet implemented. Sorry.\n"
					+ "Workaround: Create/Adapt TWEAK method in \(kind) \(name), e.g:\n\n"
					+ "    method TWEAK() {\n"
					+ "        \(attribute) := (initial values) unless \(attribute);\n"
					+ "    }"),
			at: position)
	}

	/// Parses what follows the word of the trait `is built`; the cursor is
	/// just past the word and ends up past the parentheses, if any.
	///
	/// The parentheses hold `True`, `False`, `:bind`, `:!bind` or `:bind`
	/// with `True` or `False` in parentheses; the trait does not know what
	/// to do with any other argument.
	@inline(never)
	mutating func parseBuildTraitArgument(traitStart: Int) throws -> AttributeBuildMode {
		guard lexer.peek() == "(" else {
			return .built
		}
		let open = lexer.position
		lexer.advance()
		try lexer.skipWhitespace()
		var mode: AttributeBuildMode? = nil
		if lexer.peek() == ":" {
			let isNegated = lexer.peek(1) == "!"
			let wordStart = lexer.position + (isNegated ? 2 : 1)
			if let wordEnd = lexer.identifierEnd(from: wordStart), lexer.source.text(in: wordStart..<wordEnd) == "bind" {
				lexer.position = wordEnd
				mode = isNegated ? .built : .bound
				if !isNegated, lexer.peek() == "(" {
					// `:bind(False)` asks for a plain assignment.
					var inner = lexer
					inner.advance()
					try inner.skipWhitespace()
					if let word = inner.peekIdentifier(), word.text == "True" || word.text == "False" {
						inner.position = word.end
						try inner.skipWhitespace()
						if inner.peek() == ")" {
							inner.advance()
							lexer.position = inner.position
							mode = word.text == "True" ? .bound : .built
						}
					}
				}
			}
		} else if let word = lexer.peekIdentifier(), word.text == "True" || word.text == "False" {
			lexer.position = word.end
			mode = word.text == "True" ? .built : .notBuilt
		}
		try lexer.skipWhitespace()
		guard let mode, lexer.peek() == ")" else {
			throw unhandledBuildTrait(open: open, at: traitStart)
		}
		lexer.advance()
		return mode
	}

	/// The error for an argument of `is built` the trait has no meaning
	/// for. The message shows the argument the way the language writes the
	/// value: a text in double quotes, `True` with its type, several
	/// arguments as one itemized list.
	/// - Parameters:
	///   - open: Where the parenthesis of the argument is.
	///   - position: Where the trait starts.
	@inline(never)
	func unhandledBuildTrait(open: Int, at position: Int) -> SyntaxError {
		var items: [String] = []
		var item = ""
		var depth = 0
		var quote: Unicode.Scalar? = nil
		var index = open + 1
		while index < lexer.source.count {
			let scalar = lexer.scalar(at: index)
			index += 1
			if let closing = quote {
				if scalar == closing {
					quote = nil
					item.unicodeScalars.append("\"")
				} else {
					item.unicodeScalars.append(scalar)
				}
				continue
			}
			if scalar == "'" || scalar == "\"" {
				quote = scalar
				item.unicodeScalars.append("\"")
				continue
			}
			if scalar == ")" && depth == 0 {
				break
			}
			if scalar == "," && depth == 0 {
				items.append(item)
				item = ""
				continue
			}
			if CharacterClass.isOne(scalar, of: "([{") {
				depth += 1
			} else if CharacterClass.isOne(scalar, of: ")]}") {
				depth -= 1
			}
			item.unicodeScalars.append(scalar)
		}
		items.append(item)
		var shown: [String] = []
		for written in items {
			let trimmed = Parser.trimmingHorizontalSpace(written)
			if trimmed.isEmpty {
				continue
			}
			shown.append(trimmed == "True" ? "Bool::True" : trimmed == "False" ? "Bool::False" : trimmed)
		}
		let argument = shown.count == 1 ? shown[0] : "$(" + shown.joined(separator: ", ") + ")"
		let message = "Don't know how to handle 'is built(\(argument))' trait"
		return makeError(
			.custom(typeName: "X::AdHoc", fields: [SyntaxError.Field("payload", .string(message))], message: message),
			at: position)
	}

	/// The error for a type written for an attribute that has one already.
	/// - Parameters:
	///   - outer: The type written first.
	///   - inner: The type that came on top of it.
	func conflictingTypes(outer: TypeConstraint, inner: TypeConstraint) -> SyntaxError {
		return makeError(
			.custom(
				typeName: "X::Syntax::Variable::ConflictingTypes",
				fields: [
					SyntaxError.Field("outer", .type(outer.name.text)),
					SyntaxError.Field("inner", .type(inner.name.text)),
				],
				message: "\(inner.text) not allowed here; variable list already declared with type \(outer.text)"),
			at: inner.range.upperBound)
	}

	/// Checks that a variable written after `has` can be an attribute:
	/// it has the twigil `!` or `.` or none and no package in its name,
	/// and it stands in the body of a class or a role. With the sigil `&`
	/// the short name would have to stand for the attribute where a
	/// routine is called, which is not handled, so a twigil is needed.
	/// - Parameter variableStart: Where the variable starts.
	@inline(never)
	func checkAttributeVariable(_ variable: Variable, at variableStart: Int) throws {
		let hasTwigil = variable.twigil == .attribute || variable.twigil == .accessor
		if let twigil = variable.twigil, !hasTwigil {
			// Every other twigil promises something an attribute cannot keep.
			let additional = twigil == .compileTime ? " because it is reserved" : ""
			throw makeError(
				.custom(
					typeName: "X::Syntax::Variable::Twigil",
					fields: [
						SyntaxError.Field("twigil", .string(twigil.rawValue)),
						SyntaxError.Field("name", .string(variable.text)),
						SyntaxError.Field("what", .string("variable")),
						SyntaxError.Field("scope", .string("has")),
						SyntaxError.Field("additional", .string(additional)),
					],
					message: "Cannot use a '\(twigil.rawValue)' twigil on a 'has \(variable.text)' variable\(additional)."),
				at: variableStart)
		}
		guard !variable.isQualified, variable.sigil != .code || hasTwigil else {
			throw notYetImplemented("Attribute declarations of this form", at: variableStart)
		}
		for facts in scopeFacts.reversed() {
			// A module or a package between the declaration and the
			// class has no objects the attribute could belong to.
			if case .package(let owner)? = facts.kind {
				let kind = declaredPackageKeywords[owner.text]?.rawValue ?? "package"
				throw makeError(
					.custom(
						typeName: "X::Attribute::Package",
						fields: [
							SyntaxError.Field("package-kind", .string(kind)),
							SyntaxError.Field("name", .string(variable.text)),
						],
						message: "A \(kind) cannot have attributes, but you tried to declare '\(variable.text)'"),
					at: variableStart)
			}
			if case .classBody? = facts.kind {
				break
			}
			if case .roleBody? = facts.kind {
				break
			}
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
	}

	/// Declares an attribute in the body it stands in. One written
	/// without a twigil gets the twigil `!`, and its short name stands
	/// for it in the methods of the class from here on.
	@inline(never)
	mutating func declareAttribute(_ variable: inout Variable) throws {
		if variable.twigil == nil {
			if scopeFacts[scopeFacts.count - 1].attributeAliases.insert(variable.text).inserted {
				openAttributeAliases += 1
			}
			variable.twigil = .attribute
		}
		try declare(.attribute(variable))
		let key = variable.sigil.rawValue + variable.name
		let last = classContexts.count - 1
		if variable.twigil == .accessor, !classContexts[last].attributes.contains(key),
			!classContexts[last].accessorNames.insert(variable.name).inserted, classContexts[last].accessorClash == nil
		{
			// An attribute of another sigil asked for the accessor first.
			// The same attribute declared twice is refused as such.
			classContexts[last].accessorClash = variable.name
		}
		classContexts[last].attributes.insert(key)
		classContexts[last].attributeCount += 1
	}

	/// Parses several attributes declared at once, as in
	/// `has ($a, $.b)`; the cursor is on the opening parenthesis.
	///
	/// Each variable may have a type of its own in front of it, unless
	/// one stands in front of the parentheses, and traits and a value of
	/// its own behind it. The traits behind the parentheses hold for
	/// every attribute; a value cannot be given to the list.
	/// - Parameter type: The type written in front of the parentheses, if any.
	@inline(never)
	mutating func parseAttributeGroup(start: Int, type: TypeConstraint?) throws -> TermResult {
		let groupStart = lexer.position
		lexer.advance()
		var declarations: [AttributeDeclaration] = []
		while true {
			try lexer.skipWhitespace()
			if lexer.peek() == ")" {
				break
			}
			var memberType = type
			if CharacterClass.isIdentifierStart(lexer.peek()) {
				guard let (typeName, _) = peekQualifiedName(), isTypeName(typeName), let written = try parseTypeConstraint()
				else {
					throw notYetImplemented("Attribute declarations of this form", at: lexer.position)
				}
				if let type {
					throw conflictingTypes(outer: type, inner: written)
				}
				memberType = written
				try lexer.skipWhitespace()
			}
			let variableStart = lexer.position
			guard Sigil(scalar: lexer.peek()) != nil, var variable = lexer.scanVariable() else {
				throw makeError(.malformed(what: "has"), at: variableStart)
			}
			try checkAttributeVariable(variable, at: variableStart)
			declarations.append(try parseAttributeGroupMember(type: memberType, variable: &variable, variableStart: variableStart))
			try lexer.skipWhitespace()
			if lexer.peek() == "," {
				lexer.advance()
				continue
			}
			guard lexer.peek() == ")" else {
				throw makeError(.malformed(what: "has"), at: lexer.position)
			}
		}
		lexer.advance()

		var traitDefault: AttributeDefault? = nil
		var isRW = false
		var deprecation: DeprecationTrait? = nil
		var rareTraits = RareAttributeTraits()
		let traits = try parseAttributeTraits(
			sigil: .scalar, variableStart: groupStart, traitDefault: &traitDefault, isRW: &isRW,
			deprecation: &deprecation, rare: &rareTraits)
		if traits.containerType != nil || traits.constraint != nil {
			throw notYetImplemented("The trait 'where' and a container type on several attributes at once", at: groupStart)
		}
		if let elementType = rareTraits.elementType, let type {
			throw conflictingTypes(outer: type, inner: elementType)
		}
		for index in declarations.indices {
			if isRW {
				declarations[index].isRW = true
			}
			// The value of `is default(…)` is one expression, read once
			// in one scope; every attribute of the list carries it. A
			// trait written on one attribute of the list comes first.
			if traits.defaultValue != nil || !traits.customTraits.isEmpty {
				var own = declarations[index].traits
				if let value = traits.defaultValue {
					own.defaultValue = value
					declarations[index].traitDefault = traitDefault
				}
				own.customTraits += traits.customTraits
				declarations[index].traits = own
			}
			// Every attribute hands on the same methods and its container
			// does the same roles, as if each had the trait itself.
			if !rareTraits.handles.isEmpty {
				declarations[index].handles += rareTraits.handles
			}
			if !rareTraits.roles.isEmpty {
				declarations[index].roles += rareTraits.roles
			}
			if let elementType = rareTraits.elementType, declarations[index].type == nil {
				declarations[index].type = elementType
			}
			if let buildMode = rareTraits.buildMode {
				declarations[index].buildMode = buildMode
			}
			if let deprecation {
				declarations[index].deprecation = deprecation
			}
			if let requirement = rareTraits.requirement {
				declarations[index].requirement = requirement
			}
			if rareTraits.isReadonly {
				declarations[index].isReadonly = true
			}
		}
		var probe = lexer
		try probe.skipWhitespace()
		if let match = operators.longestMatch(.infix, in: probe.scalars, at: probe.position),
			["=", ":=", "::=", ".="].contains(match.entry.symbol)
		{
			throw makeError(.adHoc(payload: "Cannot assign to a list of 'has' scoped declarations"), at: probe.position)
		}
		return TermResult(
			expression: Expr(kind: .attributeGroup(declarations), range: SourceRange(start, lexer.position)),
			acceptsPostfix: false)
	}

	/// Parses what follows the variable of one attribute in a list of
	/// several, as in `has ($.a is rw, $.b = 5)`: its own traits and its
	/// own value, which ends at the comma. The cursor is just past the
	/// variable and ends up past the last of these. The attribute is
	/// declared after its traits and before its value, like one declared
	/// alone.
	/// - Parameters:
	///   - type: The type in front of the variable or of the list, if any.
	///   - variable: The variable as written; gets the twigil it is kept with.
	///   - variableStart: Where the variable starts.
	@inline(never)
	mutating func parseAttributeGroupMember(
		type: TypeConstraint?, variable: inout Variable, variableStart: Int
	) throws -> AttributeDeclaration {
		let hasLexicalAlias = variable.twigil == nil
		var traitDefault: AttributeDefault? = nil
		var isRW = false
		var deprecation: DeprecationTrait? = nil
		var rareTraits = RareAttributeTraits()
		let traits = try parseAttributeTraits(
			sigil: variable.sigil, variableStart: variableStart, traitDefault: &traitDefault, isRW: &isRW,
			deprecation: &deprecation, rare: &rareTraits)
		var memberType = type
		if let elementType = rareTraits.elementType {
			if let type {
				throw conflictingTypes(outer: type, inner: elementType)
			}
			memberType = elementType
		}
		try declareAttribute(&variable)

		var defaultValue: AttributeDefault? = nil
		var probe = lexer
		try probe.skipWhitespace()
		if let match = operators.longestMatch(.infix, in: probe.scalars, at: probe.position), match.entry.symbol == "=" {
			if traits.shape != nil || traits.containerType != nil {
				throw shapedDefaultError(of: variable, at: probe.position)
			}
			lexer.position = probe.position + match.length
			// Whatever the sigil, the value is one item: the comma
			// goes on to the next attribute of the list.
			let scope = openScope(.attributeDefault)
			selfDepth += 1
			partialObjectDepth += 1
			let value = try parseExpression(tighterThan: Precedence.itemAssignment.looser, afterInfix: true)
			partialObjectDepth -= 1
			selfDepth -= 1
			let closed = closeScope()
			var written = AttributeDefault(expression: value, scope: scope)
			if !closed.variables.isEmpty {
				written.hoistedVariables = try hoistDefaultVariables(closed.variables, range: value.range)
			}
			defaultValue = written
		}

		var declaration = AttributeDeclaration(
			type: memberType, variable: variable, defaultValue: defaultValue, hasLexicalAlias: hasLexicalAlias,
			traits: traits, traitDefault: traitDefault, isRW: isRW)
		if let deprecation {
			declaration.deprecation = deprecation
		}
		if !rareTraits.roles.isEmpty {
			declaration.roles = rareTraits.roles
		}
		if let requirement = rareTraits.requirement {
			declaration.requirement = requirement
		}
		if rareTraits.isReadonly {
			declaration.isReadonly = true
		}
		if let buildMode = rareTraits.buildMode {
			declaration.buildMode = buildMode
		}
		if !rareTraits.handles.isEmpty {
			declaration.handles = rareTraits.handles
		}
		// The value of `is default(…)` is checked where the class is
		// built, which knows the value itself and not only its type.
		if variable.sigil == .scalar, let memberType, let written = defaultValue?.expression {
			try checkLiteralDefault(written, of: variable, type: memberType)
		}
		return declaration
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
			// Without a signature the method takes its invocant alone.
			signature = Signature(parameters: [], returnType: type, range: type.range)
			return
		}
		if written.returnType != nil || written.returnValue != nil {
			throw returnTypeRedeclared(of: name, previous: type.text, at: type.range.lowerBound)
		}
		signature?.returnType = type
	}

	/// Puts the return type a trait of a method gives where `-->` in its
	/// signature would put it. A method without a signature of its own gets
	/// one that takes the invocant alone. One whose signature names a
	/// return type already is not handled.
	@inline(never)
	func setReturnType(_ type: TypeConstraint?, ofMethod signature: inout Signature?) throws {
		guard let type else {
			return
		}
		if signature == nil {
			signature = Signature(parameters: [], range: type.range)
		}
		guard signature?.returnType == nil, signature?.returnValue == nil else {
			throw notYetImplemented(
				"A return type given by a trait of a method whose signature names one", at: type.range.lowerBound)
		}
		signature?.returnType = type
	}

	/// Parses the traits after the name of an attribute; the cursor is
	/// just past the name and ends up past the last trait.
	///
	/// These are handled: `is default(…)`, `is rw`, `is readonly`,
	/// `is required`, `is built`, `is DEPRECATED`, `is Type` on an array or a hash,
	/// a type after `of`, and a condition after `where`, which comes
	/// last. The others come in any order.
	/// - Parameters:
	///   - sigil: The sigil of the attribute.
	///   - variableStart: Where the variable starts; worries point there.
	///   - traitDefault: Set to the expression of `is default(…)` and the
	///     scope it was read in, when the trait is written.
	///   - isRW: Set to true when `is rw` is written.
	///   - deprecation: Set to `is DEPRECATED` when the trait is written.
	///   - rare: Gets `is required`, `is readonly` and the type after `of`.
	@inline(never)
	mutating func parseAttributeTraits(
		sigil: Sigil,
		variableStart: Int,
		traitDefault: inout AttributeDefault?,
		isRW: inout Bool,
		deprecation: inout DeprecationTrait?,
		rare: inout RareAttributeTraits
	) throws -> VariableTraits {
		var traits = VariableTraits()
		while true {
			var probe = lexer
			try probe.skipWhitespace()
			guard let word = probe.peekIdentifier(), Parser.traitKeywords.contains(word.text),
				isTraitKeywordEnd(word)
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
			if word.text == "of" {
				// The type of the value, or of the elements of an array or a hash.
				lexer.position = probe.position
				guard let (typeName, typeEnd) = peekQualifiedName() else {
					throw makeError(.malformed(what: "trait"), at: probe.position)
				}
				guard isTypeName(typeName), let type = try parseTypeConstraint() else {
					throw invalidTypeName(typeName, at: typeEnd)
				}
				if let earlier = rare.elementType {
					throw conflictingTypes(outer: earlier, inner: type)
				}
				rare.elementType = type
				lexer.position = type.range.upperBound
				continue
			}
			if word.text == "handles" {
				// The methods handed on to the value of the attribute.
				lexer.position = probe.position
				rare.handles.append(try parseHandlesTerm(traitStart: traitStart, takesBraces: true))
				continue
			}
			if word.text == "does" {
				// A role for the container of the attribute.
				lexer.position = probe.position
				let role = try parseComposedRole(refusing: nil)
				rare.roles.append(role)
				lexer.position = role.range.upperBound
				continue
			}
			if word.text == "will", let phase = probe.peekIdentifier() {
				// No moment after `will` means anything for an attribute.
				throw unknownAttributePhase(phase.text, at: phase.end)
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
			} else if written.text == "readonly" && isKeywordEnd(at: written.end)
				&& !CharacterClass.isOne(lexer.scalar(at: written.end), of: "(:<[")
			{
				rare.isReadonly = true
				lexer.position = written.end
			} else if written.text == "built" && (lexer.scalar(at: written.end) == "(" || isKeywordEnd(at: written.end))
				&& !CharacterClass.isOne(lexer.scalar(at: written.end), of: ":<[")
			{
				lexer.position = written.end
				rare.buildMode = try parseBuildTraitArgument(traitStart: traitStart)
			} else if written.text == "required" && (lexer.scalar(at: written.end) == "(" || isKeywordEnd(at: written.end))
				&& !CharacterClass.isOne(lexer.scalar(at: written.end), of: ":<[")
			{
				// The argument is read where the class is declared, like
				// the value of `is default(…)`, and sees no object.
				lexer.position = written.end
				var reason: Expr? = nil
				if lexer.peek() == "(" {
					reason = try parseParenthesizedTerm().expression
				}
				rare.requirement = AttributeRequirement(reason: reason, range: SourceRange(traitStart, lexer.position))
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
		/// `!` stands in front of the name.
		var isPrivate = false
		/// What stands after `handles`: empty or one term.
		var handles: [Expr] = []
		/// `^` stands in front of the name.
		var isMeta = false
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
		if head.value.isPrivate {
			declaration.isPrivate = true
		}
		if !head.value.handles.isEmpty {
			declaration.handles = head.value.handles
		}
		if head.value.isMeta {
			declaration.isMeta = true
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
		var isPrivate = false
		if lexer.peek() == "!" && CharacterClass.isIdentifierStart(lexer.peek(1)) {
			// A private method: the mark is no part of its name. With a
			// declarator or after `anon` no class gets the method, so
			// there is nothing private about it: the mark says nothing.
			isPrivate = scope == nil && !isDetached
			lexer.advance()
		}
		var isMeta = false
		if lexer.peek() == "^" && CharacterClass.isIdentifierStart(lexer.peek(1)) {
			// A method of what describes the type: the mark is no part
			// of its name. Only a class whose body it stands in gets
			// it, and only as the one method of its name.
			guard !isPrivate, scope == nil, !isDetached, isRegexMethodHome, classContexts.last?.kind == .class,
				keyword == .method, multiplicity == .single
			else {
				throw notYetImplemented(
					"Methods of the metaobject outside of the body of a class, and with 'multi' or 'submethod'",
					at: lexer.position)
			}
			isMeta = true
			lexer.advance()
		}

		var name: String? = nil
		var nameRange: SourceRange? = nil
		var detachedName: String? = nil
		// A method no class gets: worth a warning once its signature is
		// read, whose errors are reported without it.
		var isUseless = false
		// `method ::('name') { }`: the name is the text of an expression
		// that is known by now, whatever characters it holds.
		let writtenStart = lexer.position
		var computedName: String? = nil
		if lexer.peek() == ":" && lexer.peek(1) == ":" && lexer.peek(2) == "(" {
			lexer.advance(2)
			computedName = try parseComputedNameText()
		}
		if computedName != nil || lexer.peekIdentifier() != nil {
			// Any word names a method, also one that is a keyword elsewhere.
			var nameEnd = lexer.position
			var operatorName: String? = computedName
			if computedName == nil, let word = lexer.peekIdentifier() {
				nameEnd = word.end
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
			}
			let range = SourceRange(writtenStart, nameEnd)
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
				if scope == .our {
					try checkPackageScope(scope, declaring: keyword.rawValue, at: range.lowerBound)
				}
				// With a declarator the method is a routine of the block:
				// it is called by its name, with the invocant as an argument.
				let symbol = RoutineSymbol(
					name: Name(methodName), nameRange: range, scope: scope,
					multiplicity: multiplicity == .single ? .single : .multi)
				do {
					try declare(.routine(symbol))
				} catch let error as SyntaxError where error.typeName == "X::Redeclaration" {
					// The name is taken by a method, and is named as one.
					throw makeError(
						.custom(
							typeName: "X::Redeclaration",
							fields: [
								SyntaxError.Field("symbol", .string(methodName)),
								SyntaxError.Field("what", .string("method")),
								SyntaxError.Field("postfix", .string("")),
							],
							message: "Redeclaration of method '\(methodName)'."),
						at: range.upperBound)
				}
			} else if isRegexMethodHome {
				if isPrivate {
					try notePrivateMember(methodName, at: range.lowerBound)
				} else if isMeta {
					// Counted apart from the methods of the objects.
					// A body that adds to a class counts those the class
					// has from the bodies read before.
					if let context = classContexts.last,
						context.members["^" + methodName] != nil || context.earlierSingles.contains("^" + methodName)
					{
						throw makeError(
							.adHoc(payload: "Package '\(context.name.text)' already has a meta-method '\(methodName)'"),
							at: range.upperBound)
					}
					try noteMember("^" + methodName, kind: keyword.rawValue, multiplicity: multiplicity, at: range.lowerBound)
				} else {
					try noteMember(methodName, kind: keyword.rawValue, multiplicity: multiplicity, at: range.lowerBound)
				}
			} else if classContexts.isEmpty {
				isUseless = true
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
		if let context = classContexts.last, context.traits.isHidden {
			scopeFacts[scopeFacts.count - 1].takesNamedRest = true
		}
		var signature: Signature? = nil
		if lexer.peek() == "(" {
			readsConstructorSignature = keyword == .submethod
			signature = try parseSignature(ofMethod: true)
			readsConstructorSignature = false
			if let signature, signature.parameters.contains(where: { $0.kind == .capture || $0.collectsNamed }) {
				scopeFacts[scopeFacts.count - 1].takesNamedRest = true
			}
			if let signature, let nameRange {
				try refuseOwnNamedRest(of: signature, methodAt: nameRange.lowerBound)
			}
			headEnd = lexer.position
			try lexer.skipWhitespace()
		}
		if isUseless, let name, let nameRange {
			let worry = makeError(
				.adHoc(
					payload: "Useless declaration of a has-scoped method in the mainline. "
						+ "Did you mean 'my method \(name)'?"),
				at: nameRange.lowerBound)
			worries.append(worry)
		}
		let traitsStart = lexer.position
		var returnType: TypeConstraint? = typeInFront
		var associativity: Associativity? = nil
		let (traits, export, deprecation) = try parseRoutineTraits(
			unsupported: "Traits on methods", returnType: &returnType, associativity: &associativity,
			routineName: name ?? "", declaring: keyword == .submethod ? "submethod" : "method")
		let customTraits = collectedCustomTraits
		let builtinTraits = collectedBuiltinTraits
		let handles = collectedHandles
		collectedCustomTraits = []
		collectedBuiltinTraits = []
		collectedHandles = []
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
				traits: traits, deprecation: deprecation, customTraits: customTraits, builtinTraits: builtinTraits,
				isPrivate: isPrivate, handles: handles, isMeta: isMeta))
	}
}
