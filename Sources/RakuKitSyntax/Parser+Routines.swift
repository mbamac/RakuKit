// Routine declarations, signatures, packages and statement prefixes.

extension Parser {
	// MARK: Routines

	/// Parses what follows `multi` or `proto`; the cursor is just past the keyword.
	///
	/// The keyword stands in front of `sub`, or directly in front of the name
	/// of a routine, which is then a `sub` as well.
	mutating func parseMultiDeclaration(
		start: Int,
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity = .multi
	) throws -> TermResult {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		guard let word = lexer.peekIdentifier() else {
			if CharacterClass.isOne(lexer.peek(), of: "({") {
				// A routine without a name; the declaration says why that will not do.
				if multiplicity == .single {
					try requireNameAfterOnly(routineType: "routine")
				}
				return try parseRoutineDeclaration(start: start, scope: scope, multiplicity: multiplicity)
			}
			if let scope, Sigil(scalar: lexer.peek()) != nil {
				// `my proto $x`: the word says nothing about a variable,
				// which is declared as it is without it.
				return try parseVariableDeclaration(scope: scope, type: nil, start: start, keywordEnd: keywordEnd)
			}
			throw makeError(.malformed(what: multiplicity == .single ? "only" : multiplicity.rawValue), at: keywordEnd)
		}
		if isKeywordEnd(at: word.end) {
			if word.text == "sub" {
				lexer.position = word.end
				if multiplicity == .single {
					try requireNameAfterOnly(routineType: "routine")
				}
			} else if let keyword = MethodKeyword(rawValue: word.text) {
				lexer.position = word.end
				if multiplicity == .single {
					try requireNameAfterOnly(routineType: "method")
				}
				return try parseMethodDeclaration(start: start, keyword: keyword, scope: scope, multiplicity: multiplicity)
			} else if let declarator = RegexDeclarator(rawValue: word.text), multiplicity == .proto, scope == nil,
				isRegexMethodHome
			{
				lexer.position = word.end
				return try parseRegexMethod(declarator, start: start, isProto: true)
			} else if Parser.unsupportedRoutineKeywords.contains(word.text) {
				if multiplicity == .multi, scope == nil, isRegexMethodHome, RegexDeclarator(rawValue: word.text) != nil,
					let context = classContexts.last, context.kind == .class
				{
					// A candidate under a name that a regex or a method of
					// the class has alone: the class can never be closed.
					var probe = lexer
					probe.position = word.end
					try probe.skipWhitespace()
					if let named = probe.peekIdentifier(), context.members[named.text]?.hasSingle == true {
						throw makeError(
							.adHoc(
								payload: "Cannot have a multi candidate for '\(named.text)' when an only method "
									+ "is also in the package '\(enclosedTypeName(of: context))'"),
							at: named.end)
					}
				}
				throw notYetImplemented("The keyword '\(word.text)'", at: lexer.position)
			}
		}
		return try parseRoutineDeclaration(start: start, scope: scope, multiplicity: multiplicity)
	}

	/// Parses a routine after its `sub` keyword: an optional name, an
	/// optional signature and the body.
	/// - Parameters:
	///   - start: Where the declaration starts, declarators included.
	///   - scope: The declarator in front of the routine, if any.
	///   - multiplicity: Whether `multi` or `proto` introduced the routine.
	///   - returnType: The type written between the declarator and `sub`,
	///     as in `our Int sub f { … }`: the type of what the routine returns.
	///   - isDetached: `anon` stands in front: the name is the routine's
	///     own and is not declared.
	mutating func parseRoutineDeclaration(
		start: Int,
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity,
		returnType: TypeConstraint? = nil,
		isDetached: Bool = false
	) throws -> TermResult {
		// On the stack while the body is parsed, so it keeps one
		// reference to what stands in front of the body; the head is read
		// and the node is built by functions of their own.
		let head = try parseRoutineHead(
			start: start, scope: scope, multiplicity: multiplicity, returnType: returnType, isDetached: isDetached)
		let body: Block
		if lexer.peek() == ";" {
			body = try parseUnitBody(scope: head.value.scope)
		} else if multiplicity == .proto, let dispatch = try parseDispatchBody(scope: head.value.scope) {
			body = dispatch
		} else {
			body = try parseBraces(scope: head.value.scope)
		}
		return try finishRoutineDeclaration(head, body: body, start: start, scope: scope, multiplicity: multiplicity)
	}

	/// A value kept out of line: a function that is on the stack through
	/// every nested block holds one reference instead of the value.
	final class Boxed<Value> {
		let value: Value

		init(_ value: Value) {
			self.value = value
		}
	}

	/// What stands in front of the body of a routine.
	struct RoutineHead {
		var name: Name?
		var nameRange: SourceRange?
		/// The name written after `anon`.
		var detachedName: Name?
		/// The scope of the parameters and the body, which is open.
		var scope: ScopeID
		var signature: Signature?
		/// A type stands between the declarator and `sub`.
		var hasTypeInFront: Bool
		var returnType: TypeConstraint?
		var associativity: Associativity?
		var traits: RoutineTraits
		var export: ExportTrait?
		var deprecation: DeprecationTrait?
		var customTraits: [CustomTrait]
		var builtinTraits: [CustomTrait] = []
		/// The operator the routine is, as its traits left it; nil for a
		/// routine that is no operator of the table.
		var changedOperator: OperatorEntry?
	}

	/// Parses a routine from its name to the brace that opens its body:
	/// the name, which is declared, the signature and the traits. The
	/// cursor is just past `sub` and ends up on the brace; the scope of
	/// the routine is open then.
	@inline(never)
	mutating func parseRoutineHead(
		start: Int,
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity,
		returnType: TypeConstraint?,
		isDetached: Bool
	) throws -> Boxed<RoutineHead> {
		var headEnd = lexer.position
		try lexer.skipWhitespace()

		var name: Name? = nil
		var nameRange: SourceRange? = nil
		var detachedName: Name? = nil
		var declaredOperator: DeclaredOperator? = nil
		if let word = lexer.peekIdentifier() {
			var nameEnd = word.end
			var qualifiedName: Name? = nil
			var modifierName: String? = nil
			if lexer.scalar(at: word.end) == ":", let qualified = peekQualifiedName(), qualified.name.parts.count > 1 {
				// `Pkg::name`: the routine belongs to the package named in
				// front of its own name. The name has one part for every
				// word, which tells it from a plain name that holds colons.
				try refusePseudoPackage(in: qualified.name, as: .routine, at: qualified.end)
				qualifiedName = qualified.name
				nameEnd = qualified.end
			} else if lexer.scalar(at: word.end) == ":" {
				// `a::b` is a name in a package and `infix:<+>` declares an
				// operator; `a:b<c>` is a plain name that happens to be long.
				if let declared = try declareOperator(named: word) {
					declaredOperator = declared
					nameEnd = declared.end
				} else if let extended = nameExtensionEnd(from: word.end) {
					// Behind the name of a category of operators the pair is
					// part of a name like any other: `term:sym<self>`.
					if OperatorCategory(rawValue: word.text) == nil,
						lexer.source.text(in: word.end..<min(word.end + 5, lexer.source.count)) == ":sym<"
					{
						throw makeError(
							.custom(
								typeName: "X::Syntax::Reserved",
								fields: [
									SyntaxError.Field("reserved", .string(":sym<> colonpair")),
									SyntaxError.Field("instead", .string("")),
								],
								message: "The :sym<> colonpair is reserved"),
							at: extended)
					}
					nameEnd = extended
				} else if let modifier = try traitModifierName(word) {
					modifierName = modifier.name
					nameEnd = modifier.end
				} else {
					let feature = lexer.scalar(at: word.end + 1) == ":" ? "Package-qualified routine names" : "Operator declarations"
					throw notYetImplemented(feature, at: lexer.position)
				}
			}
			let range = SourceRange(lexer.position, nameEnd)
			// An operator is named the way a use of it looks for its
			// routine, however the declaration brackets the symbol.
			let routineName = qualifiedName
				?? Name(declaredOperator?.name ?? modifierName ?? lexer.source.text(in: lexer.position..<nameEnd))
			name = routineName
			nameRange = range
			lexer.position = nameEnd
			headEnd = nameEnd
			try lexer.skipWhitespace()
			if isDetached {
				// After `anon` the routine knows its name and the scope
				// does not: nothing is declared, and nothing is in the way.
				detachedName = routineName
				name = nil
				nameRange = nil
			} else {
				if scope == .our && multiplicity != .multi {
					// The body of a role has no package for the routine.
					try checkPackageScope(scope, declaring: "sub", at: range.lowerBound)
				}
				try noteRoutineName(routineName.text, multiplicity: multiplicity, scope: scope, range: range)
				// Declared before the signature and the body are read: the
				// routine may call itself. A `proto` shares its name with the
				// candidates, so it is declared the way they are.
				let symbol = RoutineSymbol(
					name: routineName, nameRange: range, scope: scope ?? .my,
					multiplicity: multiplicity == .single ? .single : .multi)
				try declare(.routine(symbol))
			}
		} else if lexer.peek() == ":" && lexer.peek(1) == ":" && lexer.peek(2) == "(" {
			// `sub ::(name) { }`: the name is the text of an expression
			// that is known by now. It is one name whatever it holds.
			let nameStart = lexer.position
			lexer.advance(2)
			let routineName = Name(try parseComputedNameText())
			let range = SourceRange(nameStart, lexer.position)
			headEnd = lexer.position
			try lexer.skipWhitespace()
			if isDetached {
				detachedName = routineName
			} else {
				name = routineName
				nameRange = range
				if scope == .our && multiplicity != .multi {
					try checkPackageScope(scope, declaring: "sub", at: range.lowerBound)
				}
				try noteRoutineName(routineName.text, multiplicity: multiplicity, scope: scope, range: range)
				let symbol = RoutineSymbol(
					name: routineName, nameRange: range, scope: scope ?? .my,
					multiplicity: multiplicity == .single ? .single : .multi)
				try declare(.routine(symbol))
			}
		} else if multiplicity != .single {
			throw makeError(
				.custom(
					typeName: "X::Anon::Multi",
					fields: [
						SyntaxError.Field("multiness", .string(multiplicity.rawValue)),
						SyntaxError.Field("routine-type", .string("routine")),
					],
					message: "An anonymous routine may not take a \(multiplicity.rawValue) declarator"),
				at: lexer.position)
		}

		// One scope for the parameters and the body.
		let routineScope = openScope(.routine)
		callerContextUses.append(false)
		var signature: Signature? = nil
		if lexer.peek() == "(" {
			signature = try parseSignature()
			headEnd = lexer.position
			try lexer.skipWhitespace()
		}
		if let signature, name?.text == "MAIN", multiplicity != .proto {
			worryAboutEntryPointParameters(signature, at: nameRange?.lowerBound ?? start)
		}
		if let declaredOperator, !declaredOperator.isNew, multiplicity == .single, let signature {
			// A candidate added to the routines of the language leaves the
			// operator as it is; a routine alone stands for all of it.
			settleListAssociativity(of: declaredOperator, taking: signature)
		}
		let hasTypeInFront = returnType != nil
		var returnType = returnType
		var associativity: Associativity? = nil
		let (traits, export, deprecation) = try parseRoutineTraits(
			unsupported: "Traits on routines", returnType: &returnType, associativity: &associativity,
			operator: declaredOperator, routineName: name?.text ?? "")
		let customTraits = collectedCustomTraits
		let builtinTraits = collectedBuiltinTraits
		collectedCustomTraits = []
		collectedBuiltinTraits = []
		if lexer.peek() == ";" {
			// A semicolon in place of the body makes the rest of the
			// file the body, which only the entry point may ask for, at
			// the top of a file that has no package yet.
			try checkUnitRoutine(named: name?.text, multiplicity: multiplicity)
			hasDeclaredPackage = true
		} else if lexer.peek() != "{" {
			throw makeError(.missing(what: "block"), at: headEnd)
		}
		var changedOperator: OperatorEntry? = nil
		if let declaredOperator {
			// What the traits made of the operator, for the environment
			// to hear once the scope of the routine is closed.
			changedOperator = operators.entry(declaredOperator.category, declaredOperator.symbol)
		}
		return Boxed(
			RoutineHead(
				name: name, nameRange: nameRange, detachedName: detachedName, scope: routineScope, signature: signature,
				hasTypeInFront: hasTypeInFront, returnType: returnType, associativity: associativity, traits: traits,
				export: export, deprecation: deprecation, customTraits: customTraits, builtinTraits: builtinTraits,
				changedOperator: changedOperator))
	}

	/// Records a worry about the entry point of a program taking the
	/// container of its caller: the arguments come from the command line
	/// as values, so such a parameter can hardly ever be bound.
	/// - Parameter position: Where the name of the routine starts.
	@inline(never)
	mutating func worryAboutEntryPointParameters(_ signature: Signature, at position: Int) {
		guard signature.parameters.contains(where: { $0.traits.contains(.rw) }) else {
			return
		}
		let text = "'is rw' on parameters of 'sub MAIN' usually cannot be satisfied.\nDid you mean 'is copy'?"
		worries.append(makeError(.adHoc(payload: text), at: position))
	}

	/// Makes a routine for an infix operator of the language that takes
	/// all its operands at once, as `Z` and `X` do, group to the left when
	/// the routine takes exactly two values: a use with three operands is
	/// then two calls, not one call the routine could not accept. A trait
	/// read after the signature may still say otherwise.
	@inline(never)
	mutating func settleListAssociativity(of declared: DeclaredOperator, taking signature: Signature) {
		guard declared.category == .infix, var entry = operators.entry(.infix, declared.symbol),
			entry.associativity == .list, entry.role == .ordinary, signature.invocant == nil,
			signature.parameters.count == 2
		else {
			return
		}
		for parameter in signature.parameters {
			guard case .positional = parameter.kind, !parameter.isOptional else {
				return
			}
		}
		entry.associativity = .left
		operators.add(entry)
	}

	/// Reads the name of a routine that judges traits, as in
	/// `trait_mod:<is>`; the cursor is on the word and is not moved.
	///
	/// Such a routine is one like any other, declared and called under
	/// this name. A word in front of a colon and a symbol in brackets that
	/// is neither this nor a category of operators names nothing a
	/// program can add to.
	/// - Returns: The name of the routine and the offset just past the
	///   closing bracket, or nil when no symbol in brackets follows the word.
	@inline(never)
	mutating func traitModifierName(_ word: IdentifierToken) throws -> (name: String, end: Int)? {
		guard let written = writtenOperatorWords(colonAt: word.end) else {
			return nil
		}
		guard word.text == "trait_mod" else {
			throw makeError(
				.custom(
					typeName: "X::Syntax::Extension::Category",
					fields: [SyntaxError.Field("category", .string(word.text))],
					message: "Cannot add tokens of category '\(word.text)'"),
				at: written.end)
		}
		guard written.words.count == 1 else {
			return nil
		}
		if written.words[0] == "is" {
			declaresTraitModifiers = true
		}
		return ("trait_mod:<\(written.words[0])>", written.end)
	}

	/// Checks that a routine whose head ends in a semicolon may take the
	/// rest of the file as its body; the cursor is on the semicolon. The
	/// scope of the routine is open.
	@inline(never)
	func checkUnitRoutine(named name: String?, multiplicity: RoutineMultiplicity) throws {
		// The name is judged first, then whether the file already has a
		// package or a routine holding the rest of it, and only then the
		// kind of routine and where it stands.
		var place: String? = nil
		var suggestion = "Please use the block form."
		if name != "MAIN" {
			place = "except on a MAIN sub"
			suggestion += " If you did not mean to declare a unit-scoped sub,\n"
				+ "perhaps you accidentally placed a semicolon after routine's definition?"
		} else if hasDeclaredPackage {
			throw makeError(
				.custom(
					typeName: "X::UnitScope::TooLate",
					fields: [SyntaxError.Field("what", .string("sub"))],
					message: "Too late for unit-scoped sub definition;\nPlease use the block form."),
				at: lexer.position + 1)
		} else if multiplicity != .single {
			place = "on a \(multiplicity.rawValue) sub"
		} else if scopeFacts.count > 2 {
			// The scope of the routine itself is the second one.
			place = "in a subscope"
		}
		if let place {
			throw makeError(
				.custom(
					typeName: "X::UnitScope::Invalid",
					fields: [
						SyntaxError.Field("what", .string("sub")),
						SyntaxError.Field("where", .string(place)),
						SyntaxError.Field("suggestion", .string(suggestion)),
					],
					message: "A unit-scoped sub definition is not allowed \(place);\n" + suggestion),
				at: lexer.position + 1)
		}
	}

	/// Closes the scope of a routine whose body has been read and builds
	/// the node of the declaration; the cursor is just past the body.
	@inline(never)
	mutating func finishRoutineDeclaration(
		_ head: Boxed<RoutineHead>,
		body: Block,
		start: Int,
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity
	) throws -> TermResult {
		let name = head.value.name
		let nameRange = head.value.nameRange
		let detachedName = head.value.detachedName
		var signature = head.value.signature
		let hasTypeInFront = head.value.hasTypeInFront
		var returnType = head.value.returnType
		let associativity = head.value.associativity
		let traits = head.value.traits
		let export = head.value.export
		let deprecation = head.value.deprecation
		let usesCallerContext = callerContextUses.removeLast()
		closeScope()

		applyParametersPragma(to: &returnType)
		if let returnType {
			// The type in front of `sub` says what `-->` in the signature
			// says, so that is where the tree keeps it.
			// `Nil` is no type a value could be of: it is the value itself.
			let nilValue: ReturnValue? = returnType.name.parts == ["Nil"] && returnType.definedness == nil
				? ReturnValue(expression: Expr(kind: .typeName(returnType.name), range: returnType.range), range: returnType.range)
				: nil
			if var written = signature {
				if written.returnType != nil || written.returnValue != nil {
					// The type written first is the one the error names.
					var previous = returnType.text
					if !hasTypeInFront {
						let range = written.returnType?.range ?? written.returnValue?.range ?? returnType.range
						previous = lexer.source.text(in: range.lowerBound..<range.upperBound)
					}
					throw returnTypeRedeclared(of: name?.text ?? "", previous: previous, at: returnType.range.lowerBound)
				}
				if let nilValue {
					written.returnValue = nilValue
				} else {
					written.returnType = returnType
				}
				signature = written
			} else if body.placeholders.isEmpty {
				// Without a signature and without placeholder variables
				// the routine takes no arguments.
				var made = Signature(parameters: [], returnType: nilValue == nil ? returnType : nil, range: returnType.range)
				if let nilValue {
					made.returnValue = nilValue
				}
				signature = made
			} else {
				throw notYetImplemented(
					"A return type in front of a routine with placeholder variables", at: returnType.range.lowerBound)
			}
		}

		var declaration = RoutineDeclaration(
			scope: scope, multiplicity: multiplicity, name: name, nameRange: nameRange, signature: signature, body: body,
			traits: traits, usesCallerContext: usesCallerContext, export: export)
		if let deprecation {
			declaration.deprecation = deprecation
		}
		declaration.associativity = associativity
		declaration.detachedName = detachedName
		if !head.value.customTraits.isEmpty {
			declaration.customTraits = head.value.customTraits
		}
		if !head.value.builtinTraits.isEmpty {
			declaration.builtinTraits = head.value.builtinTraits
		}
		if let changed = head.value.changedOperator {
			// Once more, now that the traits have said how it binds, in
			// the scope the operator belongs to.
			environment.operatorDeclared(changed)
		}
		if name != nil {
			environment.routineCompleted(declaration)
		}
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .routine(declaration), range: range))
	}

	/// Parses a routine or a method after `anon`, as in
	/// `anon sub f { … }` and `anon method m { … }`: it has its name and
	/// the scope has not, so the declaration is a value and nothing else.
	/// The cursor is on `anon`.
	///
	/// A `multi` candidate cannot stand alone like that. Everything else
	/// `anon` may stand in front of is not handled.
	/// - Parameter keywordEnd: The offset just past `anon`.
	/// - Returns: The declaration, or nil (with the cursor unmoved) when
	///   neither `sub`, `method`, `submethod` nor `multi` follows.
	@inline(never)
	mutating func parseDetachedDeclaration(start: Int, keywordEnd: Int) throws -> TermResult? {
		var probe = lexer
		probe.position = keywordEnd
		try probe.skipWhitespace()
		guard let word = probe.peekIdentifier(), isKeywordEnd(at: word.end) else {
			return nil
		}
		if word.text == "sub" {
			lexer.position = word.end
			return try parseRoutineDeclaration(start: start, scope: nil, multiplicity: .single, isDetached: true)
		}
		if let keyword = MethodKeyword(rawValue: word.text) {
			lexer.position = word.end
			return try parseMethodDeclaration(
				start: start, keyword: keyword, scope: nil, multiplicity: .single, isDetached: true)
		}
		if word.text == "class" || word.text == "grammar" {
			// The class has its name, and nothing is declared for it.
			lexer.position = word.end
			return try parseClassDeclaration(
				start: start, scope: nil, isGrammar: word.text == "grammar", isDetached: true)
		}
		if let declarator = addedDeclarator(word) {
			// A word a module added declares the way `class` does.
			lexer.position = word.end
			return try parseClassDeclaration(start: start, scope: nil, isDetached: true, declarator: declarator)
		}
		if word.text == "enum" {
			// Only the keys are declared, as for one written without a name.
			lexer.position = word.end
			return try parseEnumDeclaration(start: start, scope: nil, isDetached: true)
		}
		if word.text == "multi" {
			throw makeError(
				.custom(
					typeName: "X::Declaration::Scope::Multi",
					fields: [
						SyntaxError.Field("scope", .string("anon")),
						SyntaxError.Field("declaration", .string("multi")),
					],
					message: "Cannot use 'anon' with individual multi candidates. "
						+ "Please declare an anon-scoped proto instead"),
				at: probe.position)
		}
		return nil
	}

	/// The error for `only` in front of a routine or a method without a
	/// name, which claims no name alone; the cursor is just past the
	/// keyword that follows `only`, or past `only` itself. Nothing is
	/// thrown, and the cursor stays, when a name follows.
	/// - Parameter routineType: What is declared, as the error names it.
	@inline(never)
	func requireNameAfterOnly(routineType: String) throws {
		var probe = lexer
		try probe.skipWhitespace()
		// The name of a private method stands behind its mark.
		let isPrivateName = probe.peek() == "!" && CharacterClass.isIdentifierStart(probe.peek(1))
		guard probe.peekIdentifier() == nil, !isPrivateName else {
			return
		}
		throw makeError(
			.custom(
				typeName: "X::Anon::Multi",
				fields: [
					SyntaxError.Field("multiness", .string("only")),
					SyntaxError.Field("routine-type", .string(routineType)),
				],
				message: "An anonymous \(routineType) may not take a only declarator"),
			at: probe.position)
	}

	/// Notes the name of a routine in the scope it is declared in, and
	/// refuses the declarations that only the routines and variables seen
	/// so far in that scope tell from good ones; the cursor is not moved.
	///
	/// - A variable `&name` of the scope is in the way of the first
	///   routine of that name, whatever kind of routine it is.
	/// - A name has one `proto` in a scope.
	/// - A `multi` candidate declared with `our` needs a routine of its
	///   name in the scope already: the package gets the `proto`, and a
	///   candidate alone has none to give.
	/// - Parameters:
	///   - scope: The declarator in front of the routine, if any.
	///   - range: The source covered by the name.
	@inline(never)
	mutating func noteRoutineName(
		_ name: String,
		multiplicity: RoutineMultiplicity,
		scope: DeclarationScope?,
		range: SourceRange
	) throws {
		let known = scopeFacts[scopeFacts.count - 1].routines[name]
		let isTaken = known == nil && scopeFacts[scopeFacts.count - 1].variables.contains("&" + name)
		if isTaken || (known == .proto && multiplicity == .proto) {
			throw makeError(
				.custom(
					typeName: "X::Redeclaration",
					fields: [SyntaxError.Field("symbol", .string(name))],
					message: "Redeclaration of routine '\(name)'. Did you mean to declare a multi-sub?"),
				at: range.upperBound)
		}
		if known == nil, multiplicity == .multi, let scope, scope != .my {
			throw makeError(
				.custom(
					typeName: "X::Declaration::Scope::Multi",
					fields: [
						SyntaxError.Field("scope", .string(scope.rawValue)),
						SyntaxError.Field("declaration", .string("multi")),
					],
					message: "Cannot use '\(scope.rawValue)' with individual multi candidates. "
						+ "Please declare an \(scope.rawValue)-scoped proto instead"),
				at: range.lowerBound)
		}
		if known == nil || multiplicity == .proto {
			scopeFacts[scopeFacts.count - 1].routines[name] = multiplicity
		}
	}

	/// Parses the traits between the head of a routine or a method and its
	/// body, and the space after them; the cursor is where the first would start.
	///
	/// The traits of ``RoutineTraits`` are known, each written as `is` and
	/// its word; only `export` takes an argument, the tags in parentheses.
	/// `is DEPRECATED` is read as well, with or without what to use instead.
	/// `returns Type` and `of Type` give the type of what is returned.
	/// - Parameters:
	///   - feature: How the traits that are not handled are named in the diagnostic.
	///   - returnType: The return type written so far, outside the
	///     signature; set to the one a trait gives. A routine takes one.
	///   - associativity: Set to what `is assoc<…>` says, and left alone
	///     when the trait is not written.
	///   - declared: The operator the routine is, when its name is one: the
	///     traits that say how an operator binds may stand among the others,
	///     in any order.
	///   - declaring: The keyword of the declaration, as the error for an unknown trait names it.
	/// - Returns: The traits that were written, `is export` with its tags
	///   when it is among them, and `is DEPRECATED` when it is.
	mutating func parseRoutineTraits(
		unsupported feature: String,
		returnType: inout TypeConstraint?,
		associativity: inout Associativity?,
		operator declared: DeclaredOperator? = nil,
		routineName: String = "",
		declaring: String = "sub"
	) throws -> (traits: RoutineTraits, export: ExportTrait?, deprecation: DeprecationTrait?) {
		var traits: RoutineTraits = []
		var export: ExportTrait? = nil
		var deprecation: DeprecationTrait? = nil
		var seenTraits: Set<String> = []
		var customTraits: [CustomTrait] = []
		var builtinTraits: [CustomTrait] = []
		while let word = lexer.peekIdentifier(), Parser.traitKeywords.contains(word.text), isTraitKeywordEnd(word) {
			let traitStart = lexer.position
			var probe = lexer
			probe.position = word.end
			try probe.skipWhitespace()
			if word.text == "returns" || word.text == "of" {
				// `returns Type` and `of Type` say what `-->` in the
				// signature says.
				lexer.position = probe.position
				guard let (typeName, typeEnd) = peekQualifiedName() else {
					throw makeError(.malformed(what: "trait"), at: probe.position)
				}
				guard isTypeName(typeName), let type = try parseTypeConstraint() else {
					throw invalidTypeName(typeName, at: typeEnd)
				}
				if let previous = returnType {
					throw returnTypeRedeclared(of: routineName, previous: previous.text, at: type.range.lowerBound)
				}
				returnType = type
				applyParametersPragma(to: &returnType)
				continue
			}
			if word.text == "is", let written = probe.peekIdentifier(), written.text == Parser.deprecationTraitWord {
				lexer.position = written.end
				deprecation = try parseDeprecationTrait(traitStart: traitStart)
				try lexer.skipWhitespace()
				continue
			}
			if word.text == "handles" && declaring == "method" {
				// The methods handed on to what this method returns.
				lexer.position = probe.position
				collectedHandles.append(try parseHandlesTerm(traitStart: traitStart))
				try lexer.skipWhitespace()
				continue
			}
			if word.text == "is", let written = probe.peekIdentifier(), Parser.operatorTraitWords.contains(written.text) {
				if !seenTraits.insert(written.text).inserted {
					worries.append(makeError(.adHoc(payload: "Duplicate 'is \(written.text)' trait"), at: traitStart))
				}
				guard
					try parseBindingTrait(written, traitStart: traitStart, operator: declared, associativity: &associativity)
				else {
					throw notYetImplemented(feature, at: traitStart)
				}
				continue
			}
			guard word.text == "is", let written = probe.peekIdentifier(),
				let known = RoutineTraits.words.first(where: { $0.word == written.text })
			else {
				if word.text == "is", let written = probe.peekIdentifier(), Parser.keptRoutineTraits.contains(written.text),
					let kept = try parseCustomTrait(traitStart: traitStart, ofLanguage: true)
				{
					builtinTraits.append(kept)
					try lexer.skipWhitespace()
					continue
				}
				if word.text == "is", let custom = try parseCustomTrait(traitStart: traitStart, typeAlone: true) {
					customTraits.append(custom)
					try lexer.skipWhitespace()
					continue
				}
				if word.text == "is", let written = probe.peekIdentifier(),
					!LanguageTraits.of(.routine).knows(written.text), !isTypeName(Name(written.text))
				{
					throw unknownTrait(
						written.text, declaring: declaring, expecting: LanguageTraits.of(.routine), at: written.end)
				}
				throw notYetImplemented(feature, at: traitStart)
			}
			let after = lexer.scalar(at: written.end)
			if after == "(", known.trait == .default, declaring != "sub" {
				// `is default(5)` on a method: the candidate is the
				// default one whatever the value, which nothing reads.
				lexer.position = written.end
				_ = try parseParenthesizedArguments()
				traits.insert(known.trait)
				try lexer.skipWhitespace()
				continue
			}
			if CharacterClass.isOne(after, of: ":<[") || (after == "(" && known.trait != .export) {
				// An argument after any other trait is not handled.
				throw notYetImplemented(feature, at: traitStart)
			}
			if Parser.traitsWorthOne.contains(known.trait) && traits.contains(known.trait) {
				let worry = makeError(.adHoc(payload: "Duplicate 'is \(known.word)' trait"), at: traitStart)
				worries.append(worry)
			}
			traits.insert(known.trait)
			lexer.position = written.end
			if known.trait == .export {
				export = try parseExportTrait(traitStart: traitStart, adding: export)
			}
			try lexer.skipWhitespace()
		}
		collectedCustomTraits = customTraits
		collectedBuiltinTraits = builtinTraits
		return (traits, export, deprecation)
	}

	/// True when a word among the traits of a declaration ends where a
	/// keyword ends. The parentheses of `handles("a", "b")` may touch it.
	func isTraitKeywordEnd(_ word: IdentifierToken) -> Bool {
		return isKeywordEnd(at: word.end) || (word.text == "handles" && lexer.scalar(at: word.end) == "(")
	}

	/// Parses what follows `handles` among the traits of a method or an
	/// attribute: one term, kept as written. The cursor is on the term
	/// and ends up just past it.
	///
	/// Nothing applied to the term belongs to the trait, so the brace
	/// that opens the body of a method is not taken for a subscript.
	/// - Parameters:
	///   - traitStart: Where the word `handles` starts.
	///   - takesBraces: Braces are the term, a hash or a block, as on an
	///     attribute, where no body can follow.
	@inline(never)
	mutating func parseHandlesTerm(traitStart: Int, takesBraces: Bool = false) throws -> Expr {
		if lexer.peek() == "{" && !takesBraces {
			// The body would be taken for what the trait names.
			throw makeError(.missing(what: "block (apparently claimed by expression)"), at: lexer.position)
		}
		guard !isAtListEnd(), let term = try parseTerm() else {
			throw makeError(.malformed(what: "handles trait"), at: traitStart)
		}
		return term.expression
	}

	/// The traits of the language on a routine that are kept in the tree
	/// as written (``RoutineDeclaration/builtinTraits``).
	static let keptRoutineTraits: Set<String> = ["hidden-from-USAGE", "nodal", "implementation-detail"]

	/// The error for a word after `is` that is no trait the language has
	/// for the kind of declaration and that no routine of the program
	/// judges. A word the language does know and that is not handled is
	/// reported as such instead.
	/// - Parameters:
	///   - word: The word after `is`.
	///   - declaring: What is being declared, as the message names it.
	///   - expecting: The traits the language has for it.
	@inline(never)
	func unknownTrait(_ word: String, declaring: String, expecting: LanguageTraits, at position: Int) -> SyntaxError {
		return makeError(
			.custom(
				typeName: "X::Comp::Trait::Unknown",
				fields: [
					SyntaxError.Field("type", .string("is")),
					SyntaxError.Field("subtype", .string(word)),
					SyntaxError.Field("declaring", .string(declaring)),
					SyntaxError.Field("highexpect", .string(expecting.listed)),
				],
				message: "Can't use unknown trait 'is' -> '\(word)' in \(declaring) declaration."),
			at: position)
	}

	/// The traits of a routine that say the same when written twice; the
	/// second one is worth a warning.
	static let traitsWorthOne: [RoutineTraits] = [.default, .rw, .raw, .pure]

	/// Parses a trait the language does not define, as in `is cached(5)`
	/// and `is described<short>`; the cursor is on the `is` of the trait
	/// and ends up just past the trait.
	///
	/// Such a trait means something only to a routine the program has
	/// declared under the name `trait_mod:<is>`, which is called with what
	/// is being declared and the trait as a named argument. So it is read
	/// only once such a routine has been declared in the text.
	///
	/// A word that names a type needs no such routine: a role as the word
	/// is mixed into what is being declared when nothing else takes it.
	/// - Parameters:
	///   - traitStart: Where the `is` of the trait starts.
	///   - ofLanguage: The trait is one of the language, kept as written.
	///   - typeAlone: A word that names a type is read as a trait also
	///     while the program declares no routine for traits.
	/// - Returns: The trait, or nil (with the cursor unmoved) when the
	///   program declares no such routine or no word follows `is`.
	@inline(never)
	mutating func parseCustomTrait(traitStart: Int, ofLanguage: Bool = false, typeAlone: Bool = false) throws -> CustomTrait? {
		// A trait of the language that is kept as written is read the
		// same way, whatever the program declares.
		guard ofLanguage || declaresTraitModifiers || typeAlone, let keyword = lexer.peekIdentifier(), keyword.text == "is"
		else {
			return nil
		}
		var probe = lexer
		probe.position = keyword.end
		try probe.skipWhitespace()
		lexer.position = probe.position
		guard let (name, nameEnd) = peekQualifiedName() else {
			lexer.position = traitStart
			return nil
		}
		if !ofLanguage && !declaresTraitModifiers && environment.classify(name) != .type {
			lexer.position = traitStart
			return nil
		}
		let nameRange = SourceRange(probe.position, nameEnd)
		lexer.position = nameEnd
		var argument: Expr? = nil
		if lexer.peek() == "(" {
			argument = try parseParenthesizedTerm().expression
		} else if lexer.peek() == "[" {
			argument = try parseArrayComposer().expression
		} else if lexer.peek() == "<" && !CharacterClass.isWhitespace(lexer.peek(1)) {
			let open = lexer.position
			let words = try scanAngleWords()
			argument = Expr(kind: .wordList(WordList(words: words)), range: SourceRange(open, lexer.position))
		} else if lexer.peek() == "{" && !ofLanguage {
			// Braces directly after the word are its argument, a block or
			// a hash, also where the body of a routine could follow: that
			// one stands after space.
			argument = try parseBlockTerm().expression
		}
		var trait = CustomTrait(
			name: name, nameRange: nameRange, argument: argument, range: SourceRange(traitStart, lexer.position))
		// A type as the word is handed to the routine itself, not by name.
		trait.namesType = !ofLanguage && environment.classify(name) == .type
		return trait
	}

	/// The error for a routine that says twice what it gives back.
	/// - Parameters:
	///   - name: The name of the routine; empty without one.
	///   - previous: The type or the value said first, as written.
	@inline(never)
	func returnTypeRedeclared(of name: String, previous: String, at position: Int) -> SyntaxError {
		let postfix = "(previous return type was \(previous))"
		return makeError(
			.custom(
				typeName: "X::Redeclaration",
				fields: [
					SyntaxError.Field("symbol", .string(name)),
					SyntaxError.Field("postfix", .string(postfix)),
					SyntaxError.Field("what", .string("return type for")),
				],
				message: "Redeclaration of return type for '\(name)' \(postfix)."),
			at: position)
	}

	/// Parses a trait that says how a routine binds its operands, and the
	/// space after it; the cursor is on the `is` of the trait.
	///
	/// A routine that is an operator takes all of them, and they change the
	/// operator table. Any other routine takes `is assoc<…>` alone: it has
	/// no place among the operators, but what applies it to a list, as a
	/// reduction does, asks the routine how to group.
	/// - Parameters:
	///   - word: The word after `is`, one of ``operatorTraitWords``.
	///   - traitStart: Where the `is` of the trait starts.
	///   - declared: The operator the routine is, or nil.
	///   - associativity: Set to the associativity the trait gives the
	///     routine, and left alone when it gives none.
	/// - Returns: False when the trait is not handled; the cursor is then not moved.
	@inline(never)
	mutating func parseBindingTrait(
		_ word: IdentifierToken,
		traitStart: Int,
		operator declared: DeclaredOperator?,
		associativity: inout Associativity?
	) throws -> Bool {
		let read = try parseOperatorTrait(word, traitStart: traitStart, of: declared)
		if let written = read.associativity {
			associativity = written
		}
		return read.handled
	}

	/// The word of the trait that marks a declaration as one not to be used any more.
	static let deprecationTraitWord = "DEPRECATED"

	/// Parses what follows the word `DEPRECATED` of a trait: nothing, or
	/// in parentheses what to use instead; the cursor is just past the word.
	///
	/// A text written out is kept as it is. Any other argument is computed
	/// here and now, like the code of a `BEGIN`, and the tree gets it as
	/// one: whoever emits the node gets the value without having to know
	/// which scope the argument was written in.
	/// - Parameter traitStart: Where the `is` of the trait starts.
	@inline(never)
	mutating func parseDeprecationTrait(traitStart: Int) throws -> DeprecationTrait {
		var replacement: Expr? = nil
		if lexer.peek() == "(" {
			let open = lexer.position
			let argument = try parseParenthesizedTerm().expression
			if case .parentheses(let statements) = argument.kind, !statements.isEmpty {
				if statements.count == 1, case .expression(let written) = statements[0].kind, case .string = written.kind {
					replacement = written
				} else {
					var prefix = StatementPrefix(
						keyword: .begin, body: .statement(Statement(kind: .expression(argument), range: argument.range)),
						keywordRange: SourceRange(traitStart, open))
					try runAtCompileTime(&prefix, range: argument.range)
					replacement = Expr(kind: .statementPrefix(prefix), range: argument.range)
				}
			}
		}
		return DeprecationTrait(replacement: replacement, range: SourceRange(traitStart, lexer.position))
	}

	/// Parses what follows the word `export` of a trait: nothing, or the
	/// tags in parentheses, each a colon and a word; the cursor is just
	/// past the word.
	/// - Parameters:
	///   - traitStart: Where the `is` of the trait starts.
	///   - existing: The trait as written earlier on the same declaration;
	///     the tags add up.
	mutating func parseExportTrait(traitStart: Int, adding existing: ExportTrait?) throws -> ExportTrait {
		if existing != nil {
			// Whatever is being declared, the second one is worth a warning.
			worries.append(makeError(.adHoc(payload: "Duplicate 'is export' trait"), at: traitStart))
		}
		var tags: [String] = []
		if lexer.peek() == "(" {
			let line = lexer.source.line(at: lexer.position)
			lexer.advance()
			while true {
				try lexer.skipWhitespace()
				if lexer.peek() == ")" {
					break
				}
				if lexer.isAtEnd {
					throw makeError(.failGoal(dba: "argument list", goal: "')'", lineReal: line), at: lexer.position)
				}
				guard lexer.peek() == ":", let tagEnd = lexer.identifierEnd(from: lexer.position + 1),
					!CharacterClass.isOne(lexer.scalar(at: tagEnd), of: "(<[{")
				else {
					throw notYetImplemented("Arguments of the export trait other than tags", at: lexer.position)
				}
				tags.append(lexer.source.text(in: (lexer.position + 1)..<tagEnd))
				lexer.position = tagEnd
				try lexer.skipWhitespace()
				if lexer.peek() == "," {
					lexer.advance()
				}
			}
			lexer.advance()
		}
		if tags.isEmpty {
			tags = [ExportTrait.defaultTag]
		}
		var trait = existing ?? ExportTrait(tags: [], range: SourceRange(traitStart, lexer.position))
		for tag in tags where !trait.tags.contains(tag) {
			trait.tags.append(tag)
		}
		trait.range = SourceRange(trait.range.lowerBound, lexer.position)
		return trait
	}

	/// The offset just past the extensions of a name that start at `index`:
	/// one or more groups of a colon, a word and text in angle brackets, as
	/// in `term:sym<self>`. Nil when no such group starts there.
	///
	/// A colon directly in front of a bracket, as in `infix:<+>`, names an
	/// operator and is not an extension of this kind.
	func nameExtensionEnd(from index: Int) -> Int? {
		var position = index
		while lexer.scalar(at: position) == ":", let wordEnd = lexer.identifierEnd(from: position + 1),
			lexer.scalar(at: wordEnd) == "<"
		{
			var close = wordEnd + 1
			while close < lexer.source.count && lexer.scalar(at: close) != ">"
				&& !CharacterClass.isWhitespace(lexer.scalar(at: close))
			{
				close += 1
			}
			guard lexer.scalar(at: close) == ">" else {
				break
			}
			position = close + 1
		}
		return position > index ? position : nil
	}

	/// Parses the body of a `proto` routine that is nothing but the star in
	/// braces, with or without space around it; the cursor is on the opening
	/// brace. The scope of the routine is open and stays open.
	/// - Returns: A block whose only statement is the dispatch to the
	///   candidates, or nil (with the cursor unmoved) for any other body.
	mutating func parseDispatchBody(scope: ScopeID) throws -> Block? {
		let start = lexer.position
		var probe = lexer
		probe.advance()
		try probe.skipWhitespace()
		guard probe.peek() == "*" else {
			return nil
		}
		let star = SourceRange(probe.position, probe.position + 1)
		probe.advance()
		try probe.skipWhitespace()
		guard probe.peek() == "}" else {
			return nil
		}
		lexer.position = probe.position + 1
		markStatementEnd()
		let statement = Statement(kind: .expression(Expr(kind: .protoDispatch, range: star)), range: star)
		return Block(statements: [statement], scope: scope, range: SourceRange(start, lexer.position))
	}

	// MARK: Packages

	/// True when a body is one of the terms `...`, `!!!` and `???` alone,
	/// without a text and without anything else.
	static func isStubBody(_ body: Block) -> Bool {
		guard body.statements.count == 1, case .expression(let expression) = body.statements[0].kind,
			case .stub = expression.kind
		else {
			return false
		}
		return true
	}

	/// The error for a declaration of a name that is taken.
	func symbolRedeclared(_ name: Name, at position: Int) -> SyntaxError {
		return makeError(
			.custom(
				typeName: "X::Redeclaration",
				fields: [
					SyntaxError.Field("symbol", .string(name.text)),
					SyntaxError.Field("what", .string("symbol")),
					SyntaxError.Field("postfix", .string("")),
				],
				message: "Redeclaration of symbol '\(name.text)'."),
			at: position)
	}

	/// Refuses a module, a package or a class under a name that a module
	/// with a body has, and a module or a package under the name of a
	/// class this parser has read to its end. A package gives its name up
	/// to whatever is declared under it later, and so does anything that
	/// was only announced.
	/// - Parameters:
	///   - name: The name being declared.
	///   - position: Just past the name.
	///   - isClass: The declaration is a class or a grammar.
	///   - isLexical: The declaration is a module or a package with `my`:
	///     its name belongs to the scope it stands in and hides the same
	///     name of any scope around, so only a module of that very scope
	///     is in its way.
	@inline(never)
	func refuseTakenPackageName(_ name: Name, at position: Int, isClass: Bool = false, isLexical: Bool = false) throws {
		if scopeFacts[scopeFacts.count - 1].definedModules.contains(name.text) {
			throw symbolRedeclared(name, at: position)
		}
		if isLexical {
			return
		}
		// The full name is put together only when there is a module it
		// could be the name of.
		if !definedModuleNames.isEmpty, definedModuleNames.contains(openPackagePrefix() + name.text) {
			throw symbolRedeclared(name, at: position)
		}
		guard !isClass, let record = classRecord(named: name.text), !record.isStub, !record.isLexical else {
			return
		}
		// A class of the package the declaration stands in, not one of a
		// package further out, which only shares the short name.
		var packageDepth = 0
		for depth in scopeFacts.indices {
			switch scopeFacts[depth].kind {
			case .package?, .classBody?, .roleBody?:
				packageDepth = depth
			default:
				break
			}
		}
		if record.depth >= packageDepth {
			throw symbolRedeclared(name, at: position)
		}
	}

	/// The names of the packages, classes and roles whose bodies are open
	/// around the cursor, as the prefix of what is declared there (`A::B::`).
	func openPackagePrefix() -> String {
		var prefix = ""
		for depth in scopeFacts.indices {
			switch scopeFacts[depth].kind {
			case .package(let owner)?, .classBody(let owner)?, .roleBody(let owner)?:
				prefix += owner.text + "::"
			default:
				break
			}
		}
		return prefix
	}

	/// Refuses a name in a declaration that starts with a package of the
	/// language itself, as in `module MY` and `sub OUR::b`: such a name
	/// stands for a scope or for the place a routine was called from, and
	/// nothing can be declared into it. `GLOBAL` and `PROCESS` are
	/// packages like any other for a name they come first in; alone they
	/// are refused too.
	/// - Parameters:
	///   - name: The name as written.
	///   - use: What the name is declared as.
	///   - position: Where the error points.
	@inline(never)
	func refusePseudoPackage(in name: Name, as use: DeclaredNameUse, at position: Int) throws {
		guard let first = name.parts.first, Parser.pseudoPackages.contains(first) else {
			return
		}
		if name.parts.count > 1 && (first == "GLOBAL" || first == "PROCESS") {
			return
		}
		throw makeError(
			.custom(
				typeName: "X::PseudoPackage::InDeclaration",
				fields: [
					SyntaxError.Field("pseudo-package", .string(first)), SyntaxError.Field("action", .string(use.action)),
				],
				message: use.refusal(of: first)),
			at: position)
	}

	/// What a name with packages in it is declared as.
	enum DeclaredNameUse {
		/// The name of a package, a module, a class or a grammar.
		case package
		/// The name of a routine.
		case routine

		/// What the exception says was being done with the name.
		var action: String {
			switch self {
			case .package: return "package name"
			case .routine: return "sub declaration"
			}
		}

		/// The message for a package of the language itself in the name.
		func refusal(of pseudoPackage: String) -> String {
			switch self {
			case .package: return "Cannot use pseudo package \(pseudoPackage) in package name"
			case .routine: return "Cannot use pseudo package \(pseudoPackage) in sub declaration"
			}
		}
	}

	/// The error for `is` and a name after the name of a module or a
	/// package when the name is nothing the program knows: a package has
	/// no parents, and what was meant as one does not exist. The cursor is
	/// on `is` and is not moved.
	/// - Returns: Nil when the word after `is` names a type or is a trait
	///   of the language.
	@inline(never)
	mutating func unknownPackageParent(of name: Name, traitStart: Int) throws -> SyntaxError? {
		var probe = lexer
		probe.position = traitStart + 2
		try probe.skipWhitespace()
		let saved = lexer.position
		lexer.position = probe.position
		defer { lexer.position = saved }
		guard let (parent, parentEnd) = peekQualifiedName(), !Parser.languageTypeTraits.contains(parent.text),
			environment.classify(parent) != .type
		else {
			return nil
		}
		return makeError(
			.custom(
				typeName: "X::Inheritance::UnknownParent",
				fields: [
					SyntaxError.Field("child", .string(name.text)), SyntaxError.Field("parent", .string(parent.text)),
				],
				message: "'\(name.text)' cannot inherit from '\(parent.text)' because it is unknown."),
			at: parentEnd)
	}

	/// Parses `is export`, with or without tags, among the traits of a
	/// module or a package; the cursor is on `is`.
	/// - Parameter existing: The trait as written earlier on the same
	///   declaration; the tags add up.
	/// - Returns: The trait, with the cursor just past it, or nil (with
	///   the cursor unmoved) when the word after `is` is another one.
	@inline(never)
	mutating func parsePackageExport(adding existing: ExportTrait?) throws -> ExportTrait? {
		let traitStart = lexer.position
		var probe = lexer
		probe.position = traitStart + 2
		try probe.skipWhitespace()
		guard let written = probe.peekIdentifier(), written.text == "export",
			!CharacterClass.isOne(lexer.scalar(at: written.end), of: ":<[")
		else {
			return nil
		}
		lexer.position = written.end
		return try parseExportTrait(traitStart: traitStart, adding: existing)
	}

	/// Parses a package declared with its block; the cursor is just past the keyword.
	mutating func parsePackageDeclaration(
		keyword: PackageKeyword,
		start: Int,
		scope: DeclarationScope?
	) throws -> TermResult {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		let nameStart = lexer.position
		guard let word = lexer.peekIdentifier() else {
			if lexer.peek() == "{" {
				throw notYetImplemented("Packages without a name", at: nameStart)
			}
			throw makeError(.malformed(what: keyword.rawValue), at: keywordEnd)
		}
		var parts = [word.text]
		var end = word.end
		while lexer.scalar(at: end) == ":" && lexer.scalar(at: end + 1) == ":",
			let next = lexer.identifierEnd(from: end + 2)
		{
			parts.append(lexer.source.text(in: (end + 2)..<next))
			end = next
		}
		let name = Name(parts: parts)
		let nameRange = SourceRange(nameStart, end)
		try refusePseudoPackage(in: name, as: .package, at: end)
		try refusePostDeclaredPackage(name, at: end)
		lexer.position = end
		// Like a class, a package takes `ver`, `auth` and `api` and nothing else.
		let adverbs = try parseTypeNameAdverbs()
		if lexer.peek() == ":" {
			throw notYetImplemented("Adverbs on the name of a package", at: lexer.position)
		}
		try lexer.skipWhitespace()
		var customTraits: [CustomTrait] = []
		var export: ExportTrait? = nil
		while let word = lexer.peekIdentifier(), Parser.traitKeywords.contains(word.text), isKeywordEnd(at: word.end) {
			if word.text == "is", let exported = try parsePackageExport(adding: export) {
				export = exported
				try lexer.skipWhitespace()
				continue
			}
			// Otherwise only a trait of the program's own, for its routine to judge.
			guard word.text == "is", let custom = try parseCustomTrait(traitStart: lexer.position) else {
				if word.text == "is", let refusal = try unknownPackageParent(of: name, traitStart: lexer.position) {
					throw refusal
				}
				throw notYetImplemented("Traits on packages", at: lexer.position)
			}
			customTraits.append(custom)
			try lexer.skipWhitespace()
		}
		guard lexer.peek() == "{" else {
			if lexer.peek() == ";" && !openPackagePrefix().isEmpty {
				// Inside the block of a package, a module, a class or a
				// role the rest of the file is not there to take.
				throw makeError(
					.custom(
						typeName: "X::UnitScope::TooLate",
						fields: [SyntaxError.Field("what", .string(keyword.rawValue))],
						message: "Too late for unit-scoped \(keyword.rawValue) definition;\nPlease use the block form."),
					at: lexer.position + 1)
			}
			if lexer.peek() == ";" {
				throw makeError(
					.custom(
						typeName: "X::UnitScope::MustHaveUnit",
						fields: [SyntaxError.Field("what", .string(keyword.rawValue))],
						message: "Semicolon form of '\(keyword.rawValue)' without 'unit' is illegal. "
							+ "You probably want to use 'unit \(keyword.rawValue)'"),
					at: lexer.position + 1)
			}
			throw makeError(.missing(what: "block"), at: end)
		}
		try checkPackageScope(scope, declaring: keyword.rawValue, at: nameStart)
		try refuseTakenPackageName(name, at: end, isLexical: scope == .my)
		hasDeclaredPackage = true
		declaredPackageKeywords[name.text] = keyword
		let packageScope = openScope(.package(name))
		var body = try parseBraces(scope: packageScope)
		closeScope()
		// A body that only says that it is still to be written announces
		// the package: nothing runs for it.
		let isStub = Parser.isStubBody(body)
		if !isStub && keyword == .module {
			// The scope of the block is closed: the innermost scope is
			// the one the declaration stands in, which has the name now
			// whatever declarator the module has. A body that is still
			// to be written takes no name.
			scopeFacts[scopeFacts.count - 1].definedModules.insert(name.text)
		}
		if isStub {
			body.statements = []
		} else if keyword == .module && scope != .my {
			// The scope of the block is closed: the prefix is that of the
			// scope the declaration stands in. A module declared with `my`
			// is gone with the block it stands in, where the name is free
			// again; the list knows no blocks, so it leaves such a module out.
			definedModuleNames.insert(openPackagePrefix() + name.text)
		}
		environment.packageRead(name, nameRange: nameRange, isStub: isStub)
		if let export, scope != .my {
			// The name goes with what a `use` of the unit takes, under
			// the tags of the trait.
			environment.typeExported(name, enumKeys: [], export: export)
		}

		var declaration = PackageDeclaration(
			keyword: keyword, scope: scope, name: name, nameRange: nameRange, body: body, adverbs: adverbs)
		declaration.customTraits = customTraits
		if let export {
			declaration.export = export
		}
		return TermResult(expression: Expr(kind: .package(declaration), range: SourceRange(start, lexer.position)))
	}

	// MARK: Signatures

	/// Where a signature stands as far as the order of its parameters goes.
	enum ParameterZone {
		/// Only required positional parameters so far.
		case required
		/// An optional positional parameter has been seen.
		case optional
		/// A parameter that collects arguments has been seen.
		case variadic
		/// A named parameter has been seen.
		case named

		/// How the kind of parameters that came before is named in a diagnostic.
		var description: String {
			switch self {
			case .required: return "required"
			case .optional: return "optional"
			case .variadic: return "variadic"
			case .named: return "named"
			}
		}
	}

	/// Checks that a parameter may stand where it does and moves the zone on.
	///
	/// Positional parameters come first, the required ones in front of the
	/// optional ones; after a parameter that collects arguments or is passed
	/// by name, no positional parameter may follow.
	///
	/// A parameter written like one that collects arguments but with a
	/// scalar variable (`*$f`) takes one argument and stands among the
	/// required positional ones. A name may be given to one parameter
	/// passed by name only.
	/// - Parameter earlier: The parameters of the signature in front of this one.
	func checkOrder(of parameter: Parameter, zone: inout ParameterZone, after earlier: [Parameter] = []) throws {
		switch parameter.kind {
		case .positional:
			if parameter.isOptional {
				if zone == .required {
					zone = .optional
				} else if zone != .optional {
					throw wrongOrder(parameter, misplaced: "optional positional", after: zone)
				}
			} else if zone != .required {
				throw wrongOrder(parameter, misplaced: "required", after: zone)
			}
		case .named(let names):
			if !earlier.isEmpty || names.count > 1 {
				try checkNameClash(of: parameter, named: names, after: earlier)
			}
			zone = .named
		case .slurpy:
			if parameter.variable?.sigil == .scalar {
				if zone != .required {
					throw wrongOrder(parameter, misplaced: "required", after: zone)
				}
			} else {
				zone = .variadic
			}
		case .capture:
			zone = .variadic
		}
	}

	/// Checks that none of the names a parameter is passed under is taken
	/// already, by a parameter in front of it or by itself. A parameter
	/// passed by name that has no name counts as named with nothing.
	/// - Parameters:
	///   - names: The names of the parameter.
	///   - earlier: The parameters of the signature in front of it.
	@inline(never)
	func checkNameClash(of parameter: Parameter, named names: [String], after earlier: [Parameter]) throws {
		var taken: [String] = []
		for other in earlier {
			if case .named(let otherNames) = other.kind {
				taken += otherNames.isEmpty ? [""] : otherNames
			}
		}
		for name in names.isEmpty ? [""] : names {
			if taken.contains(name) {
				throw makeError(
					.custom(
						typeName: "X::Signature::NameClash",
						fields: [SyntaxError.Field("name", .string(name))],
						message: "Name \(name) used for more than one named parameter"),
					at: parameter.range.upperBound)
			}
			taken.append(name)
		}
	}

	private func wrongOrder(_ parameter: Parameter, misplaced: String, after zone: ParameterZone) -> SyntaxError {
		let name = parameter.variable?.text ?? ""
		return makeError(
			.custom(
				typeName: "X::Parameter::WrongOrder",
				fields: [
					SyntaxError.Field("misplaced", .string(misplaced)),
					SyntaxError.Field("parameter", .string(name)),
					SyntaxError.Field("after", .string(zone.description)),
				],
				message: "Cannot put \(misplaced) parameter \(name) after \(zone.description) parameters"),
			at: parameter.range.upperBound)
	}

	/// Parses a signature; the cursor is on the opening parenthesis.
	///
	/// Every parameter is declared in the current scope, which is the scope
	/// of the routine the signature belongs to.
	///
	/// - Parameters:
	///   - ofMethod: The signature belongs to a method: its first parameter
	///     may be followed by a colon, which makes it the invocant.
	///   - ofRole: The signature belongs to a role: it stands in square
	///     brackets (the cursor is on the opening one), and a parameter may
	///     give a name to the type of its argument.
	///   - inBrackets: The signature is one nested in a parameter and
	///     stands in square brackets (the cursor is on the opening one).
	///   - isLiteral: The signature is written as a value. It may be that
	///     of a method, so its first parameter takes the colon of an
	///     invocant; nothing is ever bound to it, so that parameter is
	///     declared like the others.
	mutating func parseSignature(
		ofMethod: Bool = false,
		ofRole: Bool = false,
		inBrackets: Bool = false,
		isLiteral: Bool = false
	) throws -> Signature {
		try refuseDeepNesting()
		let start = lexer.position
		let closing: Unicode.Scalar = ofRole || inBrackets ? "]" : ")"
		lexer.advance()
		if subSignatureDepth == 0 {
			// What the signature belongs to takes no placeholder variables.
			// A nested signature says nothing new: the one around it has
			// said so, or it belongs to a list of declared variables,
			// which leaves the block around it as it is.
			scopeFacts[scopeFacts.count - 1].hasSignature = true
		}
		var parameters: [Parameter] = []
		var invocant: Parameter? = nil
		var returns: ReturnSpecification? = nil
		var multiInvocantCount: Int? = nil
		// A colon that stands where no invocant can be; reported once the
		// parameters have been read, where the list of them ends.
		var misplacedMarker: SyntaxError.Kind? = nil
		var lastParameterEnd = lexer.position
		var zone = ParameterZone.required
		while true {
			try lexer.skipWhitespace()
			let first = lexer.peek()
			if first == closing {
				break
			}
			if first == "-" && lexer.matches("-->") {
				returns = try parseReturnSpecification(closing: closing)
				break
			}
			if first == ";" {
				// In front of every parameter, or after a comma.
				try parseParameterSemicolons(after: parameters.count, into: &multiInvocantCount)
				continue
			}
			let isFirst = parameters.isEmpty && invocant == nil
			if first == "," && isFirst {
				// A comma with no parameter in front of it ends the signature.
				throw makeError(.missing(what: "block"), at: lexer.position)
			}
			let (parameter, hasInvocantMarker) = try parseParameter(asInvocant: ofMethod && isFirst)
			// The invocant counts for the order like any parameter: an
			// optional or named one refuses what follows it.
			try checkOrder(of: parameter, zone: &zone, after: parameters)
			if hasInvocantMarker {
				if misplacedMarker == nil && !ofMethod && !isLiteral {
					misplacedMarker = invocantNotAllowed
				} else if misplacedMarker == nil && !isFirst {
					misplacedMarker = SyntaxError.Kind.custom(
						typeName: "X::Syntax::Signature::InvocantMarker", fields: [],
						message: "Can only use : as invocant marker in a signature after the first parameter")
				}
				if (ofMethod || isLiteral) && isFirst {
					invocant = parameter
				} else {
					parameters.append(parameter)
					lastParameterEnd = parameter.range.upperBound
				}
				// The colon ends the parameter the way a comma does.
				continue
			}
			parameters.append(parameter)
			let parameterEnd = lexer.position
			lastParameterEnd = parameterEnd
			try lexer.skipWhitespace()
			let next = lexer.peek()
			if next == "," {
				lexer.advance()
				continue
			}
			if next == closing {
				break
			}
			if next == "-" && lexer.matches("-->") {
				returns = try parseReturnSpecification(closing: closing)
				break
			}
			if next == ";" {
				try parseParameterSemicolons(after: parameters.count, into: &multiInvocantCount)
				continue
			}
			if lexer.isAtEnd || next == "{" {
				// Without a parenthesis to close it, the signature ends where a block was expected.
				throw makeError(.missing(what: "block"), at: parameterEnd)
			}
			// Something that is no part of the parameter and no separator.
			throw makeError(.malformed(what: "parameter"), at: lexer.position)
		}
		if let misplacedMarker {
			throw makeError(misplacedMarker, at: lastParameterEnd)
		}
		lexer.advance()
		var signature = Signature(
			parameters: parameters, invocant: invocant, returnType: returns?.type, range: SourceRange(start, lexer.position))
		if let value = returns?.value {
			signature.returnValue = value
			if !isLiteral {
				noteReturnValue(value)
			}
		}
		if let multiInvocantCount {
			signature.multiInvocantCount = multiInvocantCount
		}
		return signature
	}

	/// Reads the semicolons between two parameters; the cursor is on the
	/// first one. One separates the parameters like a comma. Two say that
	/// the parameters behind them take no part in choosing among the
	/// candidates of a `multi`, which a signature says once.
	/// - Parameters:
	///   - count: How many parameters, the invocant not counted, stand in front.
	///   - multiInvocantCount: Set to `count` for two semicolons.
	@inline(never)
	mutating func parseParameterSemicolons(after count: Int, into multiInvocantCount: inout Int?) throws {
		guard lexer.peek(1) == ";" else {
			lexer.advance()
			return
		}
		if multiInvocantCount != nil {
			throw makeError(.adHoc(payload: "Can only specify ';;' once in a signature"), at: lexer.position)
		}
		multiInvocantCount = count
		lexer.advance(2)
	}

	/// What follows `-->` in a signature: a type or a value, and the
	/// offset just past it.
	struct ReturnSpecification {
		var type: TypeConstraint? = nil
		var value: ReturnValue? = nil
		var end = 0
	}

	/// Parses the arrow at the end of a signature and the type or the
	/// value after it; the cursor is on the arrow and is left on the
	/// bracket that closes the signature.
	///
	/// The name of a type, with what may be written after it, says what
	/// the routine has to give back. Anything else is the value it gives
	/// back: `Nil`, a name that stands for a value, a literal without a
	/// sign, or a variable.
	/// - Parameter closing: What ends the signature: its closing bracket,
	///   or the opening brace of the block for parameters after an arrow.
	@inline(never)
	mutating func parseReturnSpecification(closing: Unicode.Scalar) throws -> ReturnSpecification {
		let arrow = lexer.position
		if subSignatureDepth > 0 {
			throw notYetImplemented("Return types in a signature nested in a parameter", at: arrow)
		}
		lexer.advance(3)
		try lexer.skipWhitespace()
		var result = ReturnSpecification()
		var isType = false
		if let (name, nameEnd) = peekQualifiedName(), name.text != "Nil" {
			isType = isTypeName(name)
			if !isType && !namesValue(name) && !enumValueNames.contains(name.text) {
				// A word that is neither a type nor a value.
				throw makeError(.undeclared(what: "Type", symbol: name.text), at: nameEnd)
			}
		}
		if isType {
			var type = try parseTypeConstraint()
			applyParametersPragma(to: &type)
			result.type = type
			result.end = type?.range.upperBound ?? lexer.position
		} else if lexer.matches("::?") {
			let type = try parseCompileTimeType()
			result.type = type
			result.end = type.range.upperBound
		} else {
			let value = try parseReturnValue()
			result.value = value
			result.end = value.range.upperBound
			try lexer.skipWhitespace()
		}
		guard lexer.peek() == closing else {
			// A second arrow is no value at all; anything else is more
			// signature behind what ends it.
			let what = lexer.matches("-->")
				? "return value" : "return value (return constraints only allowed at the end of the signature)"
			throw makeError(.malformed(what: what), at: lexer.position)
		}
		return result
	}

	/// The names of values that every program has, whatever it declares.
	static let valueWords: Set<String> = ["True", "False", "Empty"]

	/// True for a name that stands for a value where it is written: a
	/// constant, a value of an enumeration, or a number written as a word.
	func namesValue(_ name: Name) -> Bool {
		let kind = environment.classify(name)
		if kind == .term {
			return true
		}
		guard name.parts.count == 1, kind == .unknown || kind == .routine else {
			return false
		}
		let word = name.parts[0]
		return Parser.namedNumbers[word] != nil || Parser.constantWords.contains(word) || Parser.valueWords.contains(word)
	}

	/// Parses the value after `-->` in a signature; the cursor is on its
	/// first character.
	///
	/// A variable is declared here, in the scope of the routine the
	/// signature belongs to. Any other value is one term of the kinds
	/// ``ReturnValue/expression`` lists.
	@inline(never)
	mutating func parseReturnValue() throws -> ReturnValue {
		let start = lexer.position
		if lexer.peek() == "$" {
			guard let variable = lexer.scanVariable(), variable.twigil == nil, !variable.isQualified,
				CharacterClass.isIdentifierStart(lexer.scalar(at: start + 1))
			else {
				throw makeError(.malformed(what: "return value"), at: start)
			}
			try declare(.variable(scope: .my, variable: variable))
			return ReturnValue(
				expression: Expr(kind: .variable(variable), range: variable.range), variable: variable, range: variable.range)
		}
		if let (name, nameEnd) = peekQualifiedName() {
			// A name is read here and not as a term: after it comes the end
			// of the signature, never an argument.
			var kind: ExprKind? = nil
			if name.text == "Nil" {
				kind = .typeName(name)
			} else if environment.classify(name) == .term || (name.parts.count == 1 && Parser.valueWords.contains(name.parts[0])) {
				kind = .termName(name)
			} else if enumValueNames.contains(name.text) {
				// `--> E::b`: a value of an enumeration of this text named
				// with its enumeration, read as it is where a term stands.
				let arguments = ArgumentList(arguments: [], range: SourceRange(nameEnd, nameEnd))
				kind = .call(Call(name: name, nameRange: SourceRange(start, nameEnd), arguments: arguments))
			}
			if let kind {
				lexer.position = nameEnd
				let range = SourceRange(start, nameEnd)
				return ReturnValue(expression: Expr(kind: kind, range: range), range: range)
			}
		}
		guard let expression = try parseTerm()?.expression else {
			throw makeError(.malformed(what: "return value"), at: start)
		}
		switch expression.kind {
		case .integer, .decimal, .floating, .string, .imaginary, .termName, .typeName:
			break
		case .wordList(let list) where list.number != nil:
			break
		default:
			throw makeError(.malformed(what: "return value"), at: start)
		}
		return ReturnValue(expression: expression, range: expression.range)
	}

	/// Remembers that the scope of the signature just read gives back a
	/// value its signature names, so that a `return` with a value of its
	/// own can be refused where it is written.
	mutating func noteReturnValue(_ value: ReturnValue) {
		var text = lexer.source.text(in: value.range.lowerBound..<value.range.upperBound)
		if case .string(let content) = value.expression.kind {
			text = "\"" + content + "\""
		}
		scopeFacts[scopeFacts.count - 1].returnValueText = text
		openReturnValues += 1
	}

	/// Refuses the arguments of a `return` that stands in a routine or a
	/// block whose signature names the value given back; called only
	/// while such a scope is open.
	///
	/// The `return` belongs to the innermost routine, method or block
	/// with parameters of its own around it.
	/// - Parameter position: Where the `return` is written.
	@inline(never)
	func refuseReturnArguments(at position: Int) throws {
		for facts in scopeFacts.reversed() {
			guard let kind = facts.kind else {
				return
			}
			var takesReturn = false
			switch kind {
			case .routine, .method:
				takesReturn = true
			case .block:
				takesReturn = facts.hasSignature
			default:
				break
			}
			guard takesReturn else {
				continue
			}
			if let text = facts.returnValueText {
				throw makeError(
					.adHoc(
						payload: "No return arguments allowed when return value \(text) is already specified in the signature"),
					at: position)
			}
			return
		}
	}

	/// The error for a colon after a parameter in a signature that does not belong to a method.
	var invocantNotAllowed: SyntaxError.Kind {
		return .custom(
			typeName: "X::Syntax::Signature::InvocantNotAllowed", fields: [],
			message: "Can only use the : invocant marker in the signature for a method")
	}

	/// True for a name that can stand in front of a variable as its type.
	func isTypeName(_ name: Name) -> Bool {
		if name.parts.count == 1 && (NativeType(rawValue: name.parts[0]) != nil || SizedNativeType(rawValue: name.parts[0]) != nil) {
			return true
		}
		if declaredPackageKeywords[name.text] != nil {
			// A module or a package is a name with a table of its own and
			// nothing an object could be of, whatever the environment
			// keeps it as.
			return false
		}
		if name.parts.count > 1, name.parts[0] == "OUR" || name.parts[0] == "GLOBAL",
			environment.classify(Name(parts: Array(name.parts.dropFirst()))) == .type
		{
			// `OUR::List`: the type of that name in the package named in
			// front. The name is kept whole, since the package may hold
			// another type than the one the short name finds.
			return true
		}
		return environment.classify(name) == .type
	}

	/// The error for a second type written after the type of a parameter
	/// or of what a declarator declares, as in `my Int Str $x`; the cursor
	/// is where that second type would start.
	/// - Parameter asParameter: The types stand in a signature.
	/// - Returns: Nil when no name of a type stands at the cursor.
	@inline(never)
	func secondTypeConstraintError(asParameter: Bool) -> SyntaxError? {
		guard let (name, end) = peekQualifiedName(), isTypeName(name) else {
			return nil
		}
		if asParameter {
			// The error names the parameter, which stands behind the second type.
			var probe = lexer
			probe.position = end
			var parameter: String? = nil
			if (try? probe.skipWhitespace()) != nil, let variable = probe.scanVariable() {
				parameter = variable.text
			}
			let subject = parameter.map { "Parameter \($0)" } ?? "A parameter"
			return makeError(
				.custom(
					typeName: "X::Parameter::MultipleTypeConstraints",
					fields: parameter.map { [SyntaxError.Field("parameter", .string($0))] } ?? [],
					message: "\(subject) may only have one prefix type constraint"),
				at: end)
		}
		return makeError(
			.custom(
				typeName: "X::Comp::NYI", fields: [SyntaxError.Field("feature", .string("Multiple prefix constraints"))],
				message: "Multiple prefix constraints not yet implemented. Sorry."),
			at: end)
	}

	/// The names of types of the language that a mistyped name is compared with.
	static let commonTypeNames = [
		"Any", "Array", "Associative", "Bag", "Block", "Bool", "Callable", "Capture", "Code", "Complex", "Cool",
		"Date", "DateTime", "Duration", "Exception", "Failure", "FatRat", "Hash", "Instant", "Int", "Iterable",
		"Junction", "List", "Map", "Match", "Method", "Mix", "Mu", "Nil", "Num", "Numeric", "Pair", "Positional",
		"Range", "Rat", "Real", "Routine", "Seq", "Set", "Signature", "Slip", "Str", "Stringy", "Sub", "UInt",
		"Version", "Whatever", "int", "num", "str",
	]

	/// The types a name that stands for none may have been meant to be:
	/// those of ``commonTypeNames`` the program can name that differ from
	/// it by letter case alone, or by two neighbouring letters that changed
	/// places. The nearest ones only, in the order of the list.
	func typeNameSuggestions(for name: String) -> [String] {
		let written = Array(name.unicodeScalars)
		var nearest: [String] = []
		var best = 2
		for candidate in Parser.commonTypeNames {
			var distance = 2
			if candidate.lowercased() == name.lowercased() {
				distance = 0
			} else if Parser.differsBySwap(written, Array(candidate.unicodeScalars)) {
				distance = 1
			}
			guard distance < 2, distance <= best, environment.classify(Name(candidate)) == .type || NativeType(rawValue: candidate) != nil
			else {
				continue
			}
			if distance < best {
				nearest = []
				best = distance
			}
			nearest.append(candidate)
		}
		return nearest
	}

	/// True when one text becomes the other by two neighbouring letters
	/// changing places.
	static func differsBySwap(_ left: [Unicode.Scalar], _ right: [Unicode.Scalar]) -> Bool {
		guard left.count == right.count else {
			return false
		}
		var index = 0
		while index < left.count && left[index] == right[index] {
			index += 1
		}
		guard index + 1 < left.count, left[index] == right[index + 1], left[index + 1] == right[index] else {
			return false
		}
		return Array(left[(index + 2)...]) == Array(right[(index + 2)...])
	}

	/// The error for a name in the place of a type that stands for none.
	/// A module or a package the program has declared is named as what it
	/// is: it exists, but nothing can be of it.
	@inline(never)
	func invalidParameterType(_ name: String, at position: Int) -> SyntaxError {
		guard let keyword = declaredPackageKeywords[name] else {
			let suggestions = typeNameSuggestions(for: name)
			if suggestions.isEmpty {
				return makeError(.invalidParameterType(typename: name), at: position)
			}
			let hint = suggestions.count == 1
				? "Did you mean '\(suggestions[0])'?"
				: "Did you mean one of these: " + suggestions.map { "'\($0)'" }.joined(separator: ", ") + "?"
			return makeError(
				.custom(
					typeName: "X::Parameter::InvalidType",
					fields: [SyntaxError.Field("typename", .string(name))],
					message: "Invalid typename '\(name)' in parameter declaration. \(hint)"),
				at: position)
		}
		let kind = keyword == .module ? "Module" : "Package"
		return makeError(
			.custom(
				typeName: "X::Parameter::BadType",
				fields: [SyntaxError.Field("type", .type(name))],
				message: SyntaxError.Kind.wrapped(
					"\(kind) '\(name)' is insufficiently type-like to qualify a parameter. Did you mean 'class'?")),
			at: position)
	}

	/// Parses the type in front of a parameter or a declared variable, when
	/// a word stands at the cursor, and the space after it.
	/// - Returns: The type, or nil (with the cursor unmoved) when no word stands at the cursor.
	mutating func parseTypeConstraint() throws -> TypeConstraint? {
		let start = lexer.position
		guard let word = lexer.peekIdentifier() else {
			return nil
		}
		// A type may hold a type without a term in between: the one a
		// coercion accepts, and the one after `of`.
		try refuseDeepNesting()
		typeDepth += 1
		defer {
			typeDepth -= 1
		}
		try refuseTallTree(typeDepth * NestingLimit.levelsOfType)
		var parts = [word.text]
		var end = word.end
		while lexer.scalar(at: end) == ":" && lexer.scalar(at: end + 1) == ":",
			let next = lexer.identifierEnd(from: end + 2)
		{
			parts.append(lexer.source.text(in: (end + 2)..<next))
			end = next
		}
		let name = Name(parts: parts)
		let nameEnd = end

		// Square brackets directly after the name hold the arguments that
		// select one type among those the name stands for.
		var arguments: TypeArguments? = nil
		if lexer.scalar(at: end) == "[" {
			guard isTypeName(name) else {
				throw makeError(.invalidParameterType(typename: lexer.source.text(in: start..<nameEnd)), at: start)
			}
			lexer.position = end
			arguments = try parseTypeArguments()
			end = lexer.position
			lexer.position = start
		}

		// A colon and a word directly after the name say whether the value
		// has to be defined. A colon followed by anything else is left: it
		// marks the invocant.
		var definedness: TypeDefinedness? = nil
		if lexer.scalar(at: end) == ":", let smileyEnd = lexer.identifierEnd(from: end + 1) {
			let smiley = lexer.source.text(in: (end + 1)..<smileyEnd)
			guard let written = TypeDefinedness(rawValue: smiley) else {
				throw makeError(
					.custom(
						typeName: "X::InvalidTypeSmiley",
						fields: [SyntaxError.Field("name", .string(smiley))],
						message: "Invalid type smiley ':\(smiley)' used, only ':D', ':U' and ':_' are allowed"),
					at: smileyEnd)
			}
			definedness = written
			end = smileyEnd
		}
		guard isTypeName(name) else {
			throw invalidParameterType(lexer.source.text(in: start..<nameEnd), at: start)
		}
		var coercionSource: TypeConstraint? = nil
		if lexer.scalar(at: end) == "(" {
			lexer.position = end
			coercionSource = try parseCoercionSource()
			end = lexer.position
		}
		lexer.position = end
		try lexer.skipWhitespace()
		let type = TypeConstraint(
			name: name, arguments: arguments, definedness: definedness, coercionSource: coercionSource,
			range: SourceRange(start, end))
		if lexer.position > end, lexer.peek() == "o", lexer.peek(1) == "f", arguments == nil, coercionSource == nil {
			return try parseElementTypeSuffix(of: type)
		}
		return type
	}

	/// Parses `of` and a type after the type of a parameter or a declared
	/// variable, as in `Array of Int`: the type after `of` is the one
	/// argument of the type in front, so the whole reads as `Array[Int]`.
	/// The type after `of` may have an `of` of its own, which makes
	/// `Array of Array of Int` the same as `Array[Array[Int]]`.
	///
	/// A function of its own: the form is rare, and the type in front of
	/// every parameter and variable goes through its caller.
	/// - Parameter type: The type in front, which has no arguments; the
	///   cursor is past the space after it.
	/// - Returns: The type with its argument, with the cursor past the
	///   space after it; `type` itself, with the cursor unmoved, when the
	///   word at the cursor is not `of`.
	@inline(never)
	mutating func parseElementTypeSuffix(of type: TypeConstraint) throws -> TypeConstraint {
		let keywordEnd = lexer.position + 2
		guard !CharacterClass.isWord(lexer.scalar(at: keywordEnd)), isKeywordEnd(at: keywordEnd) else {
			return type
		}
		lexer.position = keywordEnd
		try lexer.skipWhitespace()
		let elementStart = lexer.position
		guard elementStart > keywordEnd, let (elementName, elementNameEnd) = peekQualifiedName() else {
			throw makeError(.malformed(what: "trait"), at: elementStart > keywordEnd ? elementStart : keywordEnd)
		}
		guard isTypeName(elementName), let element = try parseTypeConstraint() else {
			throw invalidTypeName(elementName, at: elementNameEnd)
		}
		let kind: ExprKind
		if element.coercionSource != nil {
			kind = .coercionType(element)
		} else if element.definedness != nil {
			kind = .definiteType(element)
		} else if element.arguments != nil {
			kind = .parameterizedType(element)
		} else {
			kind = .typeName(element.name)
		}
		let list = ArgumentList(
			arguments: [.positional(Expr(kind: kind, range: element.range))], range: element.range)
		var parameterized = type
		// The text is the one brackets would give, so that the type goes
		// by the same name whichever way it is written.
		parameterized.arguments = TypeArguments(list: list, text: "[" + element.text + "]")
		parameterized.range = SourceRange(type.range.lowerBound, element.range.upperBound)
		return parameterized
	}

	/// Parses the parentheses directly after a type that make it a
	/// coercion type, as in `Int(Str)`: they hold the type of the values
	/// the coercion accepts. The cursor is on the opening parenthesis and
	/// is left just past the closing one.
	///
	/// Empty parentheses accept anything. The type inside may have
	/// parentheses of its own.
	@inline(never)
	mutating func parseCoercionSource() throws -> TypeConstraint {
		let open = lexer.position
		let line = lexer.source.line(at: open)
		lexer.advance()
		try lexer.skipWhitespace()
		let source: TypeConstraint
		if lexer.peek() == ")" {
			source = TypeConstraint(name: Name("Any"), range: SourceRange(lexer.position, lexer.position))
		} else {
			guard let written = try parseTypeConstraint() else {
				throw makeError(.failGoal(dba: "coercion type", goal: "')'", lineReal: line), at: lexer.position)
			}
			source = written
		}
		guard lexer.peek() == ")" else {
			throw makeError(.failGoal(dba: "coercion type", goal: "')'", lineReal: line), at: lexer.position)
		}
		lexer.advance()
		return source
	}

	/// Parses the arguments of a type in square brackets; the cursor is on the opening bracket.
	mutating func parseTypeArguments() throws -> TypeArguments {
		typeDepth += 1
		defer {
			typeDepth -= 1
		}
		try refuseTallTree(typeDepth * NestingLimit.levelsOfType)
		let start = lexer.position
		let line = lexer.source.line(at: start)
		lexer.advance()
		try lexer.skipWhitespace()
		var arguments: [Argument] = []
		if lexer.peek() != "]" {
			let expression = try parseExpression(tighterThan: .listPrefix)
			arguments = try self.arguments(from: expression)
			try lexer.skipWhitespace()
		}
		guard lexer.peek() == "]" else {
			throw makeError(.failGoal(dba: "type arguments", goal: "']'", lineReal: line), at: lexer.position)
		}
		lexer.advance()
		let range = SourceRange(start, lexer.position)
		return TypeArguments(
			list: ArgumentList(arguments: arguments, range: range), text: lexer.source.text(in: start..<lexer.position))
	}

	/// Parses one parameter and declares its variable.
	///
	/// The parts come in a fixed order: a type, what tells how the argument
	/// is received (`:` for a name, `*` and its kin for the rest of the
	/// arguments, `|` for all of them as one value), the variable, `?` or
	/// `!`, traits, and a default value. A colon instead of a default value
	/// marks the parameter as the invocant; the colon is consumed.
	///
	/// Two more forms stand in the place of the type and the variable: a
	/// literal value (`0`, `-1.5`, `'a'`), which only an equal argument of
	/// its type fits, and `::T`, which names the type of the argument.
	/// Conditions after `where` follow the traits.
	///
	/// The parts are read by one function each, so that the frame of this
	/// one, which stays on the stack through every nested signature and
	/// every default value, holds the node and little else.
	/// - Parameter asInvocant: The parameter stands where a method takes
	///   its invocant: when the colon follows, the variable is declared as
	///   the invocant instead of as a parameter.
	/// - Returns: The parameter, and whether the invocant colon followed it.
	mutating func parseParameter(asInvocant: Bool = false) throws -> (parameter: Parameter, hasInvocantMarker: Bool) {
		let start = lexer.position
		var parameter = Parameter(kind: .positional, type: nil, variable: nil, range: SourceRange(start, start))
		var parts = ParameterParts(start: start)
		let first = lexer.peek()
		if CharacterClass.isIdentifierStart(first) || first == ":" {
			try parseParameterType(&parameter, &parts)
		}
		try parseParameterKind(&parameter, &parts)
		try parseParameterTarget(&parameter, &parts)
		try parseParameterMark(&parameter, &parts)
		let after = lexer.peek()
		if after != "," && after != ")" {
			// Most parameters end here; the rest of the forms need
			// something between the variable and the comma.
			try parseParameterUnpacking(&parameter, &parts)
			try parseParameterTraits(&parameter, &parts)
			try parseParameterConditions(&parameter, &parts)
			try parseParameterEnd(&parameter, &parts, asInvocant: asInvocant)
		} else {
			try declareParameterName(variable: parameter.variable, sigilless: parameter.sigilless, asInvocant: false)
			parameter.range = SourceRange(start, lexer.position)
		}
		try finishParameter(&parameter, parts)
		return (parameter, parts.hasInvocantMarker)
	}

	/// What is known of a parameter while its parts are read, beyond what
	/// the node holds.
	struct ParameterParts {
		/// Where the parameter starts.
		let start: Int
		/// The names written as `:name( … )`, in source order.
		var names: [String] = []
		/// Parentheses of the form `:name( … )` that still have to be closed.
		var openNames = 0
		/// The variable names the argument itself, as in `:$y`.
		var variableGivesName = false
		/// The parameter is the name of a value, which is its one condition so far.
		var isValue = false
		/// A type is written in front of the parameter.
		var hasWrittenType = false
		/// The name of the parameter has gone to the environment.
		var isDeclared = false
		/// The parameter is never missing: it takes neither a mark nor a
		/// default value.
		var collectsArguments = false
		/// The colon of an invocant follows the parameter.
		var hasInvocantMarker = false
	}

	/// Parses what stands in front of the variable of a parameter and
	/// starts with a word or with two colons: a type, the name of a value,
	/// or the name the parameter gives to the type of its argument, with
	/// or without a type beside it. The cursor is on the first character
	/// and ends up where the rest of the parameter starts.
	@inline(never)
	mutating func parseParameterType(_ parameter: inout Parameter, _ parts: inout ParameterParts) throws {
		if lexer.peek() == ":" {
			guard lexer.peek(1) == ":" else {
				return
			}
			try parseTypeCapture(&parameter)
			if parameter.type == nil, CharacterClass.isIdentifierStart(lexer.peek()) {
				// `::T T $a`, `::T Int $a`: a type after the name.
				parameter.type = try parseTypeConstraint()
				parts.hasWrittenType = true
			}
			return
		}
		if let value = try parseValueParameter() {
			parameter.constraints = [value]
			parts.isValue = true
			return
		}
		if numberWordFollows() {
			// A number written as a word is a literal, read with the others.
			return
		}
		parameter.type = try parseTypeConstraint()
		guard parameter.type != nil else {
			return
		}
		parts.hasWrittenType = true
		if lexer.peek() == ":" && lexer.peek(1) == ":" {
			// `Int ::T $a`: the name after the type.
			try parseTypeCapture(&parameter)
		} else if CharacterClass.isIdentifierStart(lexer.peek()), let refusal = secondTypeConstraintError(asParameter: true) {
			throw refusal
		}
	}

	/// True when one of the numbers that are written as a word stands at
	/// the cursor (`Inf`, `NaN`, `pi`, `π`, `tau`, `τ`, `e`, `𝑒`) and the
	/// program has given the word no other meaning.
	func numberWordFollows() -> Bool {
		guard let word = lexer.peekIdentifier(),
			Parser.namedNumbers[word.text] != nil || Parser.namedConstants[word.text] != nil
		else {
			return false
		}
		let kind = environment.classify(Name(word.text))
		return kind == .unknown || kind == .routine
	}

	/// Parses the name a parameter gives to the type of its argument, or
	/// the type that stands for the class around the signature; the
	/// cursor is on the two colons. Space after the name is skipped when
	/// more of the parameter follows it.
	///
	/// The name is declared at once: the rest of the signature may use it
	/// as a type. One signature captures a name once.
	@inline(never)
	mutating func parseTypeCapture(_ parameter: inout Parameter) throws {
		let start = lexer.position
		if lexer.peek(2) == "?" {
			parameter.type = try parseCompileTimeType()
			return
		}
		guard let captureEnd = lexer.identifierEnd(from: start + 2) else {
			throw notYetImplemented("Type captures and compile-time types in signatures", at: start)
		}
		let text = lexer.source.text(in: (start + 2)..<captureEnd)
		if scopeFacts[scopeFacts.count - 1].typeCaptures.contains(text) {
			throw makeError(
				.custom(
					typeName: "X::Redeclaration",
					fields: [
						SyntaxError.Field("symbol", .string(text)),
						SyntaxError.Field("postfix", .string("")),
						SyntaxError.Field("what", .string("symbol")),
					],
					message: "Redeclaration of symbol '\(text)'."),
				at: captureEnd)
		}
		let capture = TypeCapture(name: Name(text), range: SourceRange(start, captureEnd))
		if CharacterClass.isOne(lexer.scalar(at: captureEnd), of: "?!") {
			// The mark belongs behind a variable, not behind the type.
			throw makeError(.malformed(what: "parameter"), at: captureEnd)
		}
		lexer.position = captureEnd
		try declare(.typeCapture(capture))
		scopeFacts[scopeFacts.count - 1].typeCaptures.append(text)
		parameter.typeCapture = capture
		// A variable or a type may follow; anything else ends the parameter here.
		var probe = lexer
		try probe.skipWhitespace()
		let next = probe.peek()
		// `::T :$n`, `::T :n($x)`: behind a space a colon in front of a name
		// starts a named parameter. Any other colon marks the invocant.
		let startsNamed = next == ":" && probe.position > captureEnd
			&& (Sigil(scalar: probe.peek(1)) != nil || CharacterClass.isIdentifierStart(probe.peek(1)))
		if startsNamed || Sigil(scalar: next) != nil || CharacterClass.isIdentifierStart(next)
			|| CharacterClass.isOne(next, of: "\\*+|")
		{
			lexer.position = probe.position
		}
	}

	/// Parses `::?CLASS` in the place of the type of a parameter: the
	/// class around the signature, or for a signature in a role the class
	/// the role is added to. The cursor is on the two colons; space after
	/// the name is skipped.
	/// - Returns: A type whose name is the text as written, `::?CLASS`.
	@inline(never)
	mutating func parseCompileTimeType() throws -> TypeConstraint {
		let start = lexer.position
		// `::?ROLE` is the role around the signature, the same way.
		let isRole = lexer.matches("::?ROLE")
		let written = isRole ? "::?ROLE" : "::?CLASS"
		let length = written.unicodeScalars.count
		guard lexer.matches(written), !CharacterClass.isWord(lexer.peek(length)) else {
			throw notYetImplemented("Type captures and compile-time types in signatures", at: start)
		}
		var range = SourceRange(start, start + length)
		// Outside of every class the name stands for nothing; the term reports it.
		_ = try compileTimeTypeReference(isRole ? "ROLE" : "CLASS", written: written, range: range)
		lexer.advance(length)
		// A colon and one of the three letters say whether the value has
		// to be defined; a colon alone marks the invocant and is left.
		var definedness: TypeDefinedness? = nil
		if lexer.peek() == ":", let written = TypeDefinedness(rawValue: String(lexer.peek(1))),
			!CharacterClass.isWord(lexer.peek(2))
		{
			definedness = written
			lexer.advance(2)
			range = SourceRange(start, lexer.position)
		}
		// `::?CLASS() $x`: parentheses directly after make the class one
		// that what is given is coerced to.
		if let source = parseCoercionSuffix() {
			range = SourceRange(start, lexer.position)
			try lexer.skipWhitespace()
			var target = Name(written)
			if !isRole, let context = classContexts.last, context.kind == .class, !context.name.text.hasPrefix("<") {
				// In a class the name stands for that class, which is
				// known here by its own name: the coercion is then one
				// into a type like any other. In a role the class is
				// known only when the role is composed.
				target = context.name
			}
			return TypeConstraint(name: target, definedness: definedness, coercionSource: source, range: range)
		}
		try lexer.skipWhitespace()
		return TypeConstraint(name: Name(written), definedness: definedness, range: range)
	}

	/// Parses what tells how a parameter receives its argument: `*`, `**`
	/// or `+` for the rest of the arguments, `|` and an optional name for
	/// all of them as one value, a colon for a name, with the names written
	/// as `:name(`. The cursor is left on the variable.
	mutating func parseParameterKind(_ parameter: inout Parameter, _ parts: inout ParameterParts) throws {
		switch lexer.peek() {
		case "*":
			if lexer.peek(1) == "*" {
				parameter.kind = .slurpy(.unflattening)
				lexer.advance(2)
			} else {
				parameter.kind = .slurpy(.flattening)
				lexer.advance()
			}
		case "+" where !signedLiteralFollows():
			// A plus sign directly in front of a number starts a literal.
			parameter.kind = .slurpy(.singleArgument)
			lexer.advance()
		case "|":
			parameter.kind = .capture
			lexer.advance()
			if let nameEnd = lexer.identifierEnd(from: lexer.position) {
				// The name stands for the whole argument list, like a name
				// written without a sigil.
				parameter.sigilless = SigillessName(
					name: lexer.source.text(in: lexer.position..<nameEnd), range: SourceRange(lexer.position, nameEnd))
				lexer.position = nameEnd
			}
		case ":" where Sigil(scalar: lexer.peek(1)) != nil || CharacterClass.isIdentifierStart(lexer.peek(1)):
			while lexer.peek() == ":" {
				lexer.advance()
				guard let word = lexer.peekIdentifier(), lexer.scalar(at: word.end) == "(" else {
					parts.variableGivesName = true
					break
				}
				parts.names.append(word.text)
				parts.openNames += 1
				lexer.position = word.end + 1
				try lexer.skipWhitespace()
			}
			parameter.kind = .named(parts.names)
		default:
			break
		}
	}

	/// True when a sign stands at the cursor with a number directly after
	/// it: digits, a character that is a number alone, `Inf` or `NaN`.
	func signedLiteralFollows() -> Bool {
		let sign = lexer.peek()
		guard sign == "-" || sign == "+" || sign == "\u{2212}" else {
			return false
		}
		let next = lexer.peek(1)
		if CharacterClass.isDigit(next) || next == "∞" || CharacterClass.numeralValue(next) != nil {
			return true
		}
		guard let end = lexer.identifierEnd(from: lexer.position + 1) else {
			return false
		}
		return Parser.namedNumbers[lexer.source.text(in: (lexer.position + 1)..<end)] != nil
	}

	/// Parses what a parameter binds its argument to: a variable, a sigil
	/// alone, or one of the rarer forms. The cursor is where it starts.
	mutating func parseParameterTarget(_ parameter: inout Parameter, _ parts: inout ParameterParts) throws {
		guard let sigil = Sigil(scalar: lexer.peek()) else {
			try parseUnusualTarget(&parameter, &parts)
			return
		}
		if parameter.kind == .capture || parts.isValue {
			// The whole argument list has a name without a sigil, and a
			// value stands for the whole parameter: no variable follows.
			throw makeError(.malformed(what: "parameter"), at: parts.isValue ? lexer.position : parts.start)
		}
		guard var scanned = lexer.scanVariable() else {
			try parseAnonymousTarget(sigil, &parameter)
			return
		}
		if sigil == .code, let named = try operatorVariable(scanned, addsOperator: false) {
			// `&infix:<+>`: the parameter is what the operator calls in the routine.
			scanned = named
		}
		if let twigil = scanned.twigil, twigil != .dynamic {
			try acceptParameterTwigil(scanned)
		} else {
			try requireSupported(scanned, as: .parameter)
		}
		parameter.variable = scanned
		if scanned.sigil == .code && lexer.peek() == ":" && lexer.peek(1) == "(" {
			// `&f:(Int --> Bool)`: what the routine passed has to accept.
			lexer.advance()
			try parseCodeSignature(&parameter, named: scanned.text)
		}
	}

	/// Parses the signature after a parameter with the sigil `&`, which
	/// says what the routine passed has to accept; the cursor is on the
	/// opening parenthesis, just past the colon.
	///
	/// What the routine gives back is said once: by the type in front of
	/// the parameter or after the arrow in the signature, not by both.
	/// - Parameter name: The parameter as the error names it.
	@inline(never)
	mutating func parseCodeSignature(_ parameter: inout Parameter, named name: String) throws {
		let open = lexer.position
		let literal = try parseSignatureLiteral()
		if let type = parameter.type, literal.signature.returnType != nil || literal.signature.returnValue != nil {
			let postfix = "(previous return type was \(type.text))"
			throw makeError(
				.custom(
					typeName: "X::Redeclaration",
					fields: [
						SyntaxError.Field("symbol", .string(name)),
						SyntaxError.Field("postfix", .string(postfix)),
						SyntaxError.Field("what", .string("return type for")),
					],
					message: "Redeclaration of return type for '\(name)' \(postfix)."),
				at: open)
		}
		parameter.codeSignature = literal
	}

	/// Checks a parameter written with a twigil other than `*`.
	///
	/// `!` and `.` name an attribute of the invocant, so they need a
	/// method around them; the attribute behind `!` is checked like any
	/// other use of it, when the class closes. The twigils of placeholder
	/// variables and the remaining ones do not belong in a signature.
	@inline(never)
	mutating func acceptParameterTwigil(_ variable: Variable) throws {
		let start = variable.range.lowerBound
		let text = variable.text
		switch variable.twigil {
		case .attribute:
			if classContexts.isEmpty && enclosingObject == nil {
				// A method outside of every class has no attributes.
				throw noSelfError(variable)
			}
			_ = try attributeReference(variable)
		case .accessor:
			guard selfDepth > 0 else {
				throw noSelfError(variable)
			}
			if readsConstructorSignature {
				// The object is not complete yet, so no method of its
				// class can be called on it.
				throw makeError(
					.custom(
						typeName: "X::Syntax::VirtualCall",
						fields: [SyntaxError.Field("call", .string(text))],
						message: "Virtual method call \(text) may not be used on partially constructed object "
							+ "(maybe you mean \(variable.sigil.rawValue)!\(variable.name) for direct attribute access here?)"),
					at: start)
			}
			// The argument goes to the attribute of that name, which has
			// to exist like one named with `!`.
			var attribute = variable
			attribute.twigil = .attribute
			_ = try attributeReference(attribute)
		case .positionalPlaceholder, .namedPlaceholder:
			let isNamed = variable.twigil == .namedPlaceholder
			let plain = variable.sigil.rawValue + variable.name
			let right = isNamed ? ":" + plain : plain
			let kind = isNamed ? "Named" : "Positional"
			throw makeError(
				.custom(
					typeName: "X::Parameter::Placeholder",
					fields: [
						SyntaxError.Field("type", .string(isNamed ? "named" : "positional")),
						SyntaxError.Field("parameter", .string(text)),
						SyntaxError.Field("right", .string(right)),
					],
					message: SyntaxError.Kind.wrapped(
						"\(kind) placeholder variables like '\(text)' are not allowed in signatures. "
							+ "Did you mean: '\(right)' ?")),
				at: start)
		default:
			let twigil = variable.twigil?.rawValue ?? ""
			throw makeError(
				.custom(
					typeName: "X::Parameter::Twigil",
					fields: [
						SyntaxError.Field("parameter", .string(text)),
						SyntaxError.Field("twigil", .string(twigil)),
					],
					message: SyntaxError.Kind.wrapped(
						"Parameters with a '\(twigil)' twigil, like '\(text)', are not allowed in signatures.")),
				at: start)
		}
	}

	/// Parses a parameter written as a sigil alone, which has no name;
	/// after a colon it is one passed by name that no name reaches. The
	/// cursor is on the sigil.
	///
	/// A signature after `&:` says what the routine passed has to accept.
	@inline(never)
	mutating func parseAnonymousTarget(_ sigil: Sigil, _ parameter: inout Parameter) throws {
		if let error = numericVariableError(what: "parameter") {
			throw error
		}
		let after = lexer.peek(1)
		if sigil == .code && after == ":" && lexer.peek(2) == "(" {
			parameter.anonymousSigil = sigil
			lexer.advance(2)
			try parseCodeSignature(&parameter, named: sigil.rawValue)
			return
		}
		var endsThere = CharacterClass.isWhitespace(after) || CharacterClass.isOne(after, of: ",)]?!;[")
		if after == ":" {
			// The colon of an invocant, not the start of something longer.
			let further = lexer.peek(2)
			endsThere = !(CharacterClass.isOne(further, of: ":=(") || CharacterClass.isIdentifierStart(further)
				|| Sigil(scalar: further) != nil)
		}
		if !endsThere {
			if sigil == .hash && (after == "{" || after == "<") {
				// What would say something about the keys of the hash.
				parameter.anonymousSigil = sigil
				lexer.advance()
				try refuseAttachedBracket(after, of: parameter)
			}
			throw notYetImplemented("Parameters of this form", at: lexer.position)
		}
		parameter.anonymousSigil = sigil
		lexer.advance()
	}

	/// Parses what stands in the place of a variable and starts with no
	/// sigil: a name without one, a nested signature, a literal; or
	/// nothing, where the parameter needs no variable. The cursor is
	/// where the variable would start.
	@inline(never)
	mutating func parseUnusualTarget(_ parameter: inout Parameter, _ parts: inout ParameterParts) throws {
		let next = lexer.peek()
		var isSlurpy = false
		if case .slurpy = parameter.kind {
			isSlurpy = true
		}
		if next == "\\" {
			// A name without a sigil stands for the argument itself, as it
			// was passed. A backslash alone takes the argument and names
			// nothing.
			let nameStart = lexer.position + 1
			guard parameter.kind == .positional || isSlurpy || parts.openNames > 0, !parts.isValue else {
				if parameter.kind == .capture || parts.isValue {
					throw makeError(.malformed(what: "parameter"), at: lexer.position)
				}
				throw notYetImplemented("Parameters without a sigil that are passed by name", at: parts.start)
			}
			if let nameEnd = lexer.identifierEnd(from: nameStart) {
				parameter.sigilless = SigillessName(
					name: lexer.source.text(in: nameStart..<nameEnd), range: SourceRange(nameStart, nameEnd))
				lexer.position = nameEnd
				return
			}
			let after = lexer.scalar(at: nameStart)
			guard CharacterClass.isWhitespace(after) || CharacterClass.isOne(after, of: ",)]:;=") else {
				throw makeError(.malformed(what: "parameter"), at: lexer.position)
			}
			parameter.sigilless = SigillessName(name: "", range: SourceRange(nameStart, nameStart))
			lexer.position = nameStart
			return
		}
		if case .slurpy(.singleArgument) = parameter.kind, let nameEnd = lexer.identifierEnd(from: lexer.position) {
			// `+a`: after the plus sign the name needs no backslash.
			parameter.sigilless = SigillessName(
				name: lexer.source.text(in: lexer.position..<nameEnd), range: SourceRange(lexer.position, nameEnd))
			lexer.position = nameEnd
			return
		}
		if (next == "(" || next == "[") && parameter.kind != .capture {
			// A signature in the place of the variable takes the argument
			// apart; in square brackets it asks for a list to take apart.
			if parts.isValue {
				throw makeError(.malformed(what: "parameter"), at: lexer.position)
			}
			if isSlurpy {
				// `*[$a, *@rest]`: square brackets directly after the mark
				// say what `*@ [$a, *@rest]` says, an array without a name
				// that is taken apart. Parentheses there mean something
				// else, which is not handled.
				guard next == "[" else {
					throw notYetImplemented("Signatures nested in a parameter that collects arguments", at: lexer.position)
				}
				parameter.anonymousSigil = .array
			}
			parameter.subSignatureInBrackets = next == "["
			parameter.subSignature = try parseSubSignature(inBrackets: next == "[")
			return
		}
		if parameter.kind == .capture {
			// The capture needs no variable.
			return
		}
		if parameter.kind != .positional {
			if parts.openNames > 0 && CharacterClass.isIdentifierStart(next) {
				throw notYetImplemented("Parameters of this form", at: lexer.position)
			}
			if isSlurpy && CharacterClass.isIdentifierStart(next) {
				// `*a`: the star ends the signature where a block was expected.
				throw makeError(.missing(what: "block"), at: lexer.position)
			}
			if parts.variableGivesName, let word = lexer.peekIdentifier() {
				// `:D $x`: a colon and a word with no parenthesis is read
				// as a type the parameter would be passed by name with.
				throw makeError(.invalidParameterType(typename: word.text), at: lexer.position)
			}
			throw makeError(.malformed(what: "parameter"), at: lexer.position)
		}
		if parts.isValue {
			// The value is the condition of the parameter, like a literal;
			// what type it has is only known when the program runs.
			parameter.isLiteral = true
			try parseVariableAfterValue(&parameter)
			return
		}
		if startsLiteralParameter() {
			if parameter.type != nil {
				throw makeError(
					.custom(
						typeName: "X::Parameter::MultipleTypeConstraints", fields: [],
						message: "A parameter may only have one prefix type constraint"),
					at: parts.start)
			}
			if parameter.typeCapture != nil {
				throw makeError(.malformed(what: "parameter"), at: lexer.position)
			}
			// The literal is the first condition of the parameter, and its type the type.
			let scope = openScope(.constraint)
			let literal = try parseLiteralParameter()
			closeScope()
			parameter.type = TypeConstraint(name: Name(literal.typeName), range: literal.expression.range)
			parameter.constraints.append(WhereClause(expression: literal.expression, scope: scope))
			parameter.isLiteral = true
			try parseVariableAfterValue(&parameter)
			return
		}
		if parameter.type == nil && parameter.typeCapture == nil {
			throw makeError(.malformed(what: "parameter"), at: lexer.position)
		}
	}

	/// Reads the variable written after space behind a literal or the name
	/// of a value, as in `3 $a` and `True $x`; the cursor is just past
	/// the value and stays there when no variable follows.
	///
	/// The value is then the first condition of an ordinary parameter:
	/// `3 $a` says what `Int $a where 3` says. Behind the name of a value
	/// the parameter has no type, since what the name stands for is only
	/// known when the program runs.
	@inline(never)
	mutating func parseVariableAfterValue(_ parameter: inout Parameter) throws {
		guard CharacterClass.isWhitespace(lexer.peek()) else {
			return
		}
		var probe = lexer
		try probe.skipWhitespace()
		guard Sigil(scalar: probe.peek()) != nil, let variable = probe.scanVariable(), variable.twigil == nil else {
			return
		}
		lexer.position = probe.position
		try requireSupported(variable, as: .parameter)
		parameter.variable = variable
		parameter.isLiteral = false
	}

	/// Closes the parentheses of the names a parameter is passed under and
	/// reads the mark after the parameter, `?` or `!`; the cursor is just
	/// past the variable.
	mutating func parseParameterMark(_ parameter: inout Parameter, _ parts: inout ParameterParts) throws {
		switch parameter.kind {
		case .positional:
			break
		case .named:
			if parts.variableGivesName, let variable = parameter.variable {
				parts.names.append(variable.name)
				parameter.kind = .named(parts.names)
			}
			for _ in 0..<parts.openNames {
				try lexer.skipWhitespace()
				guard lexer.peek() == ")" else {
					throw makeError(.malformed(what: "parameter"), at: lexer.position)
				}
				lexer.advance()
			}
		case .slurpy, .capture:
			parts.collectsArguments = true
		}
		let next = lexer.peek()
		if next == "?" || next == "!" {
			if parts.collectsArguments || parameter.isLiteral {
				throw makeError(.malformed(what: "parameter"), at: lexer.position)
			}
			parameter.mark = next == "?" ? .optional : .required
			lexer.advance()
		}
	}

	/// Parses the brackets after the variable of a parameter. Directly
	/// behind it they give the sizes the argument has to have; after
	/// space they hold a signature that takes apart what the variable
	/// holds. The cursor is just past the variable and its mark.
	///
	/// The variable is declared before a nested signature is read, so the
	/// names come in the order they are written; that leaves no way to
	/// make it the invocant.
	@inline(never)
	mutating func parseParameterUnpacking(_ parameter: inout Parameter, _ parts: inout ParameterParts) throws {
		let attached = lexer.peek()
		// The whole argument list is taken apart with or without a name.
		let hasName = parameter.variable != nil || parameter.anonymousSigil != nil || parameter.sigilless != nil
			|| parameter.kind == .capture
		guard hasName, parameter.subSignature == nil else {
			if attached == "(" || attached == "[" {
				throw notYetImplemented("Signatures nested in a parameter", at: lexer.position)
			}
			return
		}
		// `|c($a, $b)`: the name of the whole argument list has no sizes
		// to give, so a bracket directly behind it opens the signature
		// that takes the list apart, as it does after space.
		let unpacksAttached = parameter.kind == .capture && parameter.sigilless != nil
			&& (attached == "(" || attached == "[")
		if unpacksAttached {
			// Nothing to skip: the signature starts here.
		} else if attached == "[" {
			parameter.shape = try parseParameterShape()
		} else if attached == "(" || attached == "{" || attached == "<" {
			try refuseAttachedBracket(attached, of: parameter)
		}
		guard unpacksAttached || CharacterClass.isWhitespace(lexer.peek()) || lexer.peek() == "\\" else {
			if CharacterClass.isOne(lexer.peek(), of: "([") {
				throw notYetImplemented("Signatures nested in a parameter", at: lexer.position)
			}
			return
		}
		var probe = lexer
		try probe.skipWhitespace()
		let open = probe.peek()
		guard open == "(" || open == "[" else {
			return
		}
		guard parameter.variable != nil || parameter.anonymousSigil != nil || parameter.kind == .capture else {
			// A name without a sigil takes no signature after it.
			throw notYetImplemented("Signatures nested in a parameter", at: probe.position)
		}
		let name = parameter.kind == .capture ? parameter.sigilless : nil
		try declareParameterName(variable: parameter.variable, sigilless: name, asInvocant: false)
		parts.isDeclared = parameter.variable != nil || name != nil
		lexer.position = probe.position
		parameter.subSignatureInBrackets = open == "["
		parameter.subSignature = try parseSubSignature(inBrackets: open == "[")
		if CharacterClass.isOne(lexer.peek(), of: "([") {
			throw notYetImplemented("Signatures nested in a parameter", at: lexer.position)
		}
	}

	/// Parses the sizes in square brackets directly after the variable of
	/// a parameter; the cursor is on the opening bracket.
	///
	/// The sizes are expressions, cut at commas and at semicolons. They
	/// are read before the variable is declared, so its name in them is
	/// that of a variable around; the parameters in front are visible.
	@inline(never)
	mutating func parseParameterShape() throws -> [Expr] {
		let open = lexer.position
		let line = lexer.source.line(at: open)
		lexer.advance()
		try lexer.skipWhitespace()
		let outerStopper = expressionStopper
		expressionStopper = nil
		var dimensions: [Expr] = []
		while lexer.peek() != "]" && !lexer.isAtEnd {
			let expression = try parseExpression()
			if case .listInfix(let reference, let members) = expression.kind, reference.symbol == "," {
				dimensions += members
			} else {
				dimensions.append(expression)
			}
			try lexer.skipWhitespace()
			guard lexer.peek() == ";" else {
				break
			}
			lexer.advance()
			try lexer.skipWhitespace()
		}
		expressionStopper = outerStopper
		guard lexer.peek() == "]" else {
			throw makeError(.failGoal(dba: "shape definition", goal: "']'", lineReal: line), at: lexer.position)
		}
		if dimensions.isEmpty {
			// Brackets with nothing in them say nothing about the argument.
			throw makeError(.malformed(what: "parameter"), at: open)
		}
		lexer.advance()
		return dimensions
	}

	/// The error for the type of the keys of a hash where none can be
	/// written, in a parameter and in a list of variables.
	static let unsupportedShape = SyntaxError.Kind.adHoc(
		payload: "Shape declaration is not yet implemented; please use whitespace if you meant something else")

	/// The error for a bracket directly after the variable of a parameter
	/// that gives no sizes: parentheses, which are kept free, and the
	/// braces or angle brackets after a hash, which would say something
	/// about its keys. Any other bracket is left for what follows the
	/// parameter.
	@inline(never)
	func refuseAttachedBracket(_ bracket: Unicode.Scalar, of parameter: Parameter) throws {
		if bracket == "(" {
			throw makeError(
				.adHoc(
					payload: "Shape declaration with () is reserved;\n"
						+ "  please use whitespace if you meant a subsignature for unpacking,\n"
						+ "  or use the :() form if you meant to add signature info to the function's type"),
				at: lexer.position)
		}
		if (parameter.variable?.sigil ?? parameter.anonymousSigil) == .hash {
			throw makeError(Parser.unsupportedShape, at: lexer.position)
		}
	}

	/// Parses the traits of a parameter, each written as `is` and a word;
	/// the cursor is just past what was read of the parameter so far.
	///
	/// `is required` says what the mark `!` says and leaves no trait.
	@inline(never)
	mutating func parseParameterTraits(_ parameter: inout Parameter, _ parts: inout ParameterParts) throws {
		while true {
			var probe = lexer
			try probe.skipWhitespace()
			guard let word = probe.peekIdentifier(), Parser.traitKeywords.contains(word.text),
				CharacterClass.isWhitespace(lexer.scalar(at: word.end))
			else {
				break
			}
			if word.text == "where" {
				break
			}
			let traitStart = probe.position
			probe.position = word.end
			try probe.skipWhitespace()
			guard word.text == "is", let traitWord = probe.peekIdentifier(),
				let trait = ParameterTrait(rawValue: traitWord.text)
			else {
				if word.text == "is", let traitWord = probe.peekIdentifier(), traitWord.text == "required",
					!parts.collectsArguments
				{
					parameter.mark = .required
					lexer.position = traitWord.end
					continue
				}
				if word.text == "is", let error = try secondContainerTypeError(firstTypeAt: probe.position, traitStart: traitStart) {
					throw error
				}
				if word.text == "is", let traitWord = probe.peekIdentifier(),
					!Parser.unsupportedParameterTraits.contains(traitWord.text), !isTypeName(Name(traitWord.text))
				{
					if declaresTraitModifiers {
						// A trait of the program's own, for the routine the
						// program declared for such traits to judge.
						lexer.position = traitStart
						if let custom = try parseCustomTrait(traitStart: traitStart) {
							parameter.customTraits.append(custom)
							continue
						}
					}
					throw unknownParameterTrait(traitWord.text, at: traitWord.end)
				}
				throw notYetImplemented("Traits on parameters", at: traitStart)
			}
			if parameter.traits.contains(trait) && trait != .copy {
				// Said twice, the trait says nothing new. A second copy
				// is as quiet as the first.
				worries.append(makeError(.adHoc(payload: "Duplicate 'is \(traitWord.text)' trait"), at: traitStart))
			}
			parameter.traits.append(trait)
			lexer.position = traitWord.end
		}
	}

	/// The words after `is` that are traits of a parameter in the language
	/// and are not handled.
	static let unsupportedParameterTraits: Set<String> = ["item"]

	/// The error for a word after `is` that is no trait of a parameter.
	@inline(never)
	func unknownParameterTrait(_ word: String, at position: Int) -> SyntaxError {
		return makeError(
			.custom(
				typeName: "X::Comp::Trait::Unknown",
				fields: [
					SyntaxError.Field("type", .string("is")),
					SyntaxError.Field("subtype", .string(word)),
					SyntaxError.Field("declaring", .string("a parameter")),
				],
				message: "Can't use unknown trait 'is' -> '\(word)' in a parameter declaration."),
			at: position)
	}

	/// The operators that give one of their operands as it is, so that
	/// code made from a star on either side is what the whole gives.
	static let operandGivingOperators: Set<String> = ["or", "and", "xor", "orelse", "andthen", "||", "&&", "^^", "//"]

	/// True when the value of an expression is, or may be, code that a
	/// Whatever star made: such code itself, or operands joined by the
	/// operators that give one of their operands. Parentheses hide it.
	static func givesCodeFromStar(_ expression: Expr) -> Bool {
		switch expression.kind {
		case .whateverCode:
			return true
		case .infix(let reference, let left, let right):
			return operandGivingOperators.contains(reference.canonicalSymbol)
				&& (givesCodeFromStar(left) || givesCodeFromStar(right))
		case .listInfix(let reference, let members):
			return operandGivingOperators.contains(reference.canonicalSymbol) && members.contains { givesCodeFromStar($0) }
		default:
			return false
		}
	}

	/// Parses the conditions of a parameter, each after `where`; the
	/// cursor is just past what was read of the parameter so far.
	///
	/// The variable is declared before the first condition is read: a
	/// condition may name the parameter it belongs to.
	@inline(never)
	mutating func parseParameterConditions(_ parameter: inout Parameter, _ parts: inout ParameterParts) throws {
		var hasWhere = false
		while true {
			var probe = lexer
			try probe.skipWhitespace()
			guard let word = probe.peekIdentifier(), word.text == "where", isKeywordEnd(at: word.end) else {
				break
			}
			if !parts.isDeclared {
				try declareParameterName(variable: parameter.variable, sigilless: parameter.sigilless, asInvocant: false)
				parts.isDeclared = parameter.variable != nil || parameter.sigilless != nil
			}
			hasWhere = true
			lexer.position = word.end
			try lexer.skipWhitespace()
			if isAtListEnd() || lexer.peek() == "," {
				throw makeError(.malformed(what: "parameter"), at: probe.position)
			}
			// The arrow in front of what the routine gives back ends the condition.
			let outerStopper = expressionStopper
			expressionStopper = .returnArrow
			let conditionStart = lexer.position
			let condition = try parseWhereClause(tighterThan: .itemAssignment)
			expressionStopper = outerStopper
			if case .block(let block) = condition.expression.kind, block.statements.count == 1,
				case .expression(let written) = block.statements[0].kind, Parser.givesCodeFromStar(written)
			{
				// A star already makes code of the expression it stands
				// in; the braces around it would make code that gives
				// code, which is true whatever the argument is.
				let what = "double closure; WhateverCode is already a closure without curlies, "
					+ "so either remove the curlies or use valid parameter syntax instead of *"
				throw makeError(.malformed(what: what), at: conditionStart)
			}
			parameter.constraints.append(condition)
		}
		if hasWhere, parameter.subSignature == nil, parameter.variable != nil || parameter.anonymousSigil != nil,
			CharacterClass.isWhitespace(lexer.peek())
		{
			// A signature that takes the argument apart may stand behind
			// the conditions as well as in front of them.
			var probe = lexer
			try probe.skipWhitespace()
			let open = probe.peek()
			if open == "(" || open == "[" {
				lexer.position = probe.position
				parameter.subSignatureInBrackets = open == "["
				parameter.subSignature = try parseSubSignature(inBrackets: open == "[")
			}
		}
		if hasWhere {
			// Only a default value may follow a condition.
			var after = lexer
			try after.skipWhitespace()
			var isMisplaced = lexer.peek() == "?" || lexer.peek() == "!"
			if let word = after.peekIdentifier(), Parser.traitKeywords.contains(word.text),
				CharacterClass.isWhitespace(lexer.scalar(at: word.end))
			{
				isMisplaced = true
			}
			if isMisplaced {
				throw makeError(.malformed(what: "parameter"), at: lexer.position)
			}
		}
	}

	/// Reads what ends a parameter: the colon that makes it the invocant,
	/// which is consumed, or a default value. The cursor is just past what
	/// was read of the parameter so far.
	///
	/// The name is declared before the default value is read: the
	/// expression may name the parameter itself, and those in front of it.
	/// - Parameter asInvocant: See ``parseParameter(asInvocant:)``.
	@inline(never)
	mutating func parseParameterEnd(_ parameter: inout Parameter, _ parts: inout ParameterParts, asInvocant: Bool) throws {
		var probe = lexer
		try probe.skipWhitespace()
		// A single colon after the parameter; `::` and `:=` are something else.
		let hasInvocantMarker = probe.peek() == ":" && !CharacterClass.isOne(probe.peek(1), of: ":=")
		let parameterEnd = lexer.position
		parts.hasInvocantMarker = hasInvocantMarker

		if asInvocant && hasInvocantMarker, let written = parameter.sigilless, written.name == "self" {
			// Every method has its invocant under this name already.
			throw makeError(
				.custom(
					typeName: "X::Redeclaration",
					fields: [
						SyntaxError.Field("symbol", .string("self")),
						SyntaxError.Field("postfix", .string("")),
						SyntaxError.Field("what", .string("symbol")),
					],
					message: "Redeclaration of symbol 'self'."),
				at: written.range.upperBound)
		}
		if !parts.isDeclared {
			// An invocant without a sigil is declared like any parameter
			// without one: only a variable has a declaration of its own
			// for the invocant, and the signature says which parameter it is.
			try declareParameterName(
				variable: parameter.variable, sigilless: parameter.sigilless, asInvocant: asInvocant && hasInvocantMarker)
		} else if asInvocant && hasInvocantMarker {
			// The variable went to the environment as a parameter
			// before the colon could be seen.
			throw notYetImplemented("Conditions on the invocant", at: parts.start)
		}

		if hasInvocantMarker {
			lexer.position = probe.position + 1
		} else if probe.peek() == "=" && !CharacterClass.isOne(probe.peek(1), of: "=>") {
			try parseParameterDefault(&parameter, parts, equalsAt: probe.position)
		}
		parameter.range = SourceRange(parts.start, hasInvocantMarker ? parameterEnd : lexer.position)
	}

	/// Parses the default value of a parameter.
	/// - Parameter equals: Where the `=` in front of the value stands.
	@inline(never)
	mutating func parseParameterDefault(_ parameter: inout Parameter, _ parts: ParameterParts, equalsAt equals: Int) throws {
		var refused: String? = nil
		if parameter.mark == .required {
			refused = "required"
		} else if parts.collectsArguments {
			refused = "slurpy"
		}
		if let refused {
			let name = parameter.variable?.text ?? parameter.sigilless?.name
			let subject = name.map { "\(refused) parameter \($0)" } ?? "anonymous \(refused) parameter"
			throw makeError(
				.custom(
					typeName: "X::Parameter::Default",
					fields: [
						SyntaxError.Field("how", .string(refused)),
						SyntaxError.Field("parameter", name.map { .string($0) } ?? .undefined),
					],
					message: "Cannot put default on \(subject)"),
				at: equals)
		}
		lexer.position = equals + 1
		// One value: a comma after it starts the next parameter, and so
		// does the arrow in front of what the routine gives back.
		let outerStopper = expressionStopper
		expressionStopper = .returnArrow
		let value = try parseExpression(tighterThan: Precedence.itemAssignment.looser, afterInfix: true)
		expressionStopper = outerStopper
		parameter.defaultValue = value

		// A trait belongs in front of the default value.
		var after = lexer
		try after.skipWhitespace()
		if let word = after.peekIdentifier(), Parser.traitKeywords.contains(word.text),
			CharacterClass.isWhitespace(lexer.scalar(at: word.end))
		{
			let modifierStart = after.position
			after.position = word.end
			try after.skipWhitespace()
			var modifierEnd = after.peekIdentifier()?.end ?? word.end
			if word.text == "where" {
				// The whole condition is shown; when it cannot be read,
				// the keyword alone has to do.
				lexer.position = after.position
				if (try? parseWhereClause(tighterThan: .itemAssignment)) != nil {
					modifierEnd = lexer.position
					while modifierEnd > modifierStart && CharacterClass.isWhitespace(lexer.scalar(at: modifierEnd - 1)) {
						modifierEnd -= 1
					}
				}
				// A condition nested too deep is reported as that, not as
				// a condition that stands in the wrong place.
				try refuseDeepNesting()
			}
			let modifier = lexer.source.text(in: modifierStart..<modifierEnd)
			let written = lexer.source.text(in: value.range.lowerBound..<value.range.upperBound)
			let kindOfModifier = word.text == "where" ? "post constraint" : "trait"
			throw makeError(
				.custom(
					typeName: "X::Parameter::AfterDefault",
					fields: [
						SyntaxError.Field("type", .string(kindOfModifier)),
						SyntaxError.Field("modifier", .string(modifier)),
						SyntaxError.Field("default", .string(written)),
					],
					message: SyntaxError.Kind.wrapped(
						"The \(kindOfModifier) '\(modifier)' came after the default value. "
							+ "Did you mean: ...\(modifier) = \(written) ?")),
				at: modifierEnd)
		}
		if let type = parameter.type, parts.hasWrittenType, parameter.variable?.sigil == .scalar {
			try checkLiteralDefault(value, against: type)
		}
	}

	/// Completes a parameter once all of it is read: whether a call may
	/// leave it out, the checks that need the whole of it, and what a
	/// pragma says about its type.
	mutating func finishParameter(_ parameter: inout Parameter, _ parts: ParameterParts) throws {
		switch parameter.kind {
		case .positional:
			parameter.isOptional = parameter.mark == .optional || parameter.defaultValue != nil
		case .named:
			parameter.isOptional = parameter.mark != .required
		case .slurpy:
			if parameter.type != nil && parts.hasWrittenType {
				throw typedSlurpyError(parameter, at: parts.start)
			}
		case .capture:
			break
		}
		if !parameter.traits.isEmpty && parameter.traits.contains(.rw) {
			try checkReadWrite(parameter)
		}
		if let variable = parameter.variable, variable.twigil != .attribute, variable.twigil != .accessor,
			parameter.traits.isEmpty || (!parameter.traits.contains(.rw) && !parameter.traits.contains(.copy))
		{
			// What a signature bound stays bound: `:=` on it is refused.
			scopeFacts[scopeFacts.count - 1].signatureBound.insert(variable.text)
		}
		if parts.hasWrittenType && !parts.hasInvocantMarker {
			applyParametersPragma(to: &parameter.type)
		}
	}

	/// The error for a type in front of a parameter that collects arguments.
	@inline(never)
	func typedSlurpyError(_ parameter: Parameter, at position: Int) -> SyntaxError {
		let kind = parameter.collectsNamed ? "named" : "positional"
		return makeError(
			.custom(
				typeName: "X::Parameter::TypedSlurpy",
				fields: [SyntaxError.Field("kind", .string(kind))],
				message: "Slurpy \(kind) parameters with type constraints are not supported"),
			at: position)
	}

	/// Writes what `use parameters` says into a type that says nothing
	/// itself about the value being defined: the type of a parameter, and
	/// the type of what a routine gives back. A native type is left alone,
	/// since its values are always defined.
	func applyParametersPragma(to type: inout TypeConstraint?) {
		guard let written = type, written.definedness == nil, written.native == nil,
			let wanted = environment.defaultDefinedness(of: .parameters), wanted != .any
		else {
			return
		}
		type?.definedness = wanted
	}

	/// The core types whose values a literal can be told apart from when
	/// the program is read: none of them accepts a literal of another.
	static let literalValueTypes: Set<String> = ["Int", "Str", "Num", "Rat", "Bool", "Complex", "int", "str"]

	/// The type of objects behind each native type of ``literalValueTypes``.
	static let objectTypeNames = ["int": "Int", "str": "Str"]

	/// Refuses a default value that is a literal of a type the parameter
	/// never accepts, as in `Int $x = "a"`.
	///
	/// Only what is certain from the text is judged: a plain literal
	/// against one of the types of ``literalValueTypes``, written without
	/// a coercion. Everything else waits until the program runs.
	@inline(never)
	func checkLiteralDefault(_ value: Expr, against type: TypeConstraint) throws {
		guard type.coercionSource == nil, type.arguments == nil, type.name.parts.count == 1,
			Parser.literalValueTypes.contains(type.name.parts[0])
		else {
			return
		}
		let literalType: String
		let got: SyntaxError.FieldValue
		var shown = lexer.source.text(in: value.range.lowerBound..<value.range.upperBound)
		switch value.kind {
		case .integer:
			literalType = "Int"
			got = .number(shown)
		case .decimal(let literal):
			literalType = "Rat"
			got = .number(shown)
			// A fraction of nothing but zeros is not shown.
			if literal.fractionDigits.allSatisfy({ $0 == "0" }) {
				shown = literal.integerDigits
			}
		case .floating:
			literalType = "Num"
			got = .number(shown)
		case .string(let text):
			literalType = "Str"
			got = .string(text)
			shown = text
		default:
			return
		}
		// A native type takes what the type of objects of its kind takes.
		let expected = Parser.objectTypeNames[type.name.parts[0]] ?? type.name.parts[0]
		if literalType == expected {
			return
		}
		throw makeError(
			.custom(
				typeName: "X::Parameter::Default::TypeCheck",
				fields: [
					SyntaxError.Field("what", .string("parameter")),
					SyntaxError.Field("got", got),
					SyntaxError.Field("expected", .type(expected)),
				],
				message: "Default value '\(shown)' will never bind to a parameter of type \(expected)"),
			at: value.range.upperBound)
	}

	/// Looks for a second type after `is` on a variable of a declared list,
	/// as in `my (@a is Int is Str)`: a variable is an object of one type.
	/// Traits of a parameter may stand between the two types. Outside a
	/// declared list a type after `is` is no trait of a parameter at all.
	/// The cursor is left where it was.
	/// - Parameters:
	///   - position: Where the word after the first `is` starts.
	///   - traitStart: Where that `is` starts; the error points there.
	/// - Returns: The error, or nil when no two types are written.
	@inline(never)
	mutating func secondContainerTypeError(firstTypeAt position: Int, traitStart: Int) throws -> SyntaxError? {
		guard signatureDeclarationScope != nil else {
			return nil
		}
		let saved = lexer.position
		defer {
			lexer.position = saved
		}
		guard let outer = try parseContainerType(at: position) else {
			return nil
		}
		while true {
			try lexer.skipWhitespace()
			guard let word = lexer.peekIdentifier(), word.text == "is",
				CharacterClass.isWhitespace(lexer.scalar(at: word.end))
			else {
				return nil
			}
			lexer.position = word.end
			try lexer.skipWhitespace()
			if let inner = try parseContainerType(at: lexer.position) {
				return makeError(Parser.conflictingTypes(outer: outer, inner: inner), at: traitStart)
			}
			guard let traitWord = lexer.peekIdentifier(), ParameterTrait(rawValue: traitWord.text) != nil else {
				return nil
			}
			lexer.position = traitWord.end
		}
	}

	/// Declares the name of a parameter, when it has one.
	///
	/// A parameter of a signature nested in another parameter is not filled
	/// by the call: it is declared as a variable of the routine, which the
	/// routine fills when it takes the argument apart.
	mutating func declareParameterName(variable: Variable?, sigilless: SigillessName?, asInvocant: Bool) throws {
		// The parameters of `my (…) := …` are variables of the block, like
		// those of a nested signature, with the declarator of the list.
		let isNested = subSignatureDepth > 0 || signatureDeclarationScope != nil
		if let variable {
			if variable.twigil == .attribute || variable.twigil == .accessor {
				// The argument goes to the invocant; the routine gets no variable.
				return
			}
			if isNested {
				try declare(.variable(scope: signatureDeclarationScope ?? .my, variable: variable))
			} else {
				try declare(asInvocant ? .invocant(variable) : .parameter(variable))
			}
		} else if let sigilless, !sigilless.name.isEmpty {
			let symbol = TermSymbol(
				name: sigilless.name, nameRange: sigilless.range, scope: .my, role: isNested ? .lexical : .parameter)
			try declare(.term(symbol))
		}
	}

	/// Parses a signature nested in a parameter; the cursor is on the
	/// opening parenthesis or square bracket.
	///
	/// The nested signature takes every kind of parameter the outer one
	/// takes, further nested signatures included.
	/// - Parameter inBrackets: The signature stands in square brackets.
	mutating func parseSubSignature(inBrackets: Bool = false) throws -> Signature {
		subSignatureDepth += 1
		defer {
			subSignatureDepth -= 1
		}
		if subSignatureDepth > NestingLimit.maximumSignatureDepth {
			throw makeError(.nestedTooDeep, at: lexer.position)
		}
		return try parseSignature(inBrackets: inBrackets)
	}

	/// Parses a signature written as a value where a term is expected; the
	/// cursor is on the colon in front of the parenthesis.
	@inline(never)
	mutating func parseSignatureTerm() throws -> TermResult {
		let start = lexer.position
		lexer.advance()
		if signatureLiteralIsExpression(from: lexer.position) {
			// Words in angle brackets where a parameter would start: the
			// parentheses hold a value, and the colon changes nothing.
			var term = try parseParenthesizedTerm()
			term.expression.range = SourceRange(start, lexer.position)
			return term
		}
		let literal = try parseSignatureLiteral()
		return TermResult(expression: Expr(kind: .signatureLiteral(literal), range: SourceRange(start, lexer.position)))
	}

	/// Parses a signature written as a value; the cursor is on the opening
	/// parenthesis, just past the colon.
	///
	/// The parameters get a scope of their own, opened like that of a
	/// routine: the literal is the signature of a routine without a body.
	/// Whatever signature the literal stands in does not reach into it.
	@inline(never)
	mutating func parseSignatureLiteral() throws -> SignatureLiteral {
		let scope = openScope(.routine)
		callerContextUses.append(false)
		let outerDepth = subSignatureDepth
		let outerDeclarationScope = signatureDeclarationScope
		subSignatureDepth = 0
		signatureDeclarationScope = nil
		let signature = try parseSignature(isLiteral: true)
		subSignatureDepth = outerDepth
		signatureDeclarationScope = outerDeclarationScope
		callerContextUses.removeLast()
		closeScope()
		return SignatureLiteral(signature: signature, scope: scope)
	}

	/// Parses the name of a value written in the place of a parameter, as
	/// in `sub f(red) { … }` with `red` a value of an enumeration or a
	/// constant: the argument has to match that value. The cursor is where
	/// a parameter starts.
	///
	/// A name that stands for a type is the type of a parameter and is
	/// not read here.
	/// - Returns: The condition that holds the value, or nil (with the
	///   cursor unmoved) when no name of a value stands at the cursor.
	@inline(never)
	mutating func parseValueParameter() throws -> WhereClause? {
		let start = lexer.position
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
		let name = Name(parts: parts)
		guard environment.classify(name) == .term else {
			return nil
		}
		if name.parts.count == 1 && (name.parts[0] == "True" || name.parts[0] == "False") {
			// The argument is matched against the value, and a match
			// against a boolean asks nothing of the argument.
			let outcome = name.parts[0] == "True" ? "succeed" : "fail"
			let worry = makeError(
				.adHoc(
					payload: "Literal values in signatures are smartmatched against and smartmatch with `\(name.parts[0])` "
						+ "will always \(outcome). Use the `where` clause instead."),
				at: start)
			worries.append(worry)
		}
		let scope = openScope(.constraint)
		lexer.position = end
		closeScope()
		return WhereClause(expression: Expr(kind: .termName(name), range: SourceRange(start, end)), scope: scope)
	}

	/// True when a literal value that can stand for a parameter starts at
	/// the cursor: a number, with or without a sign directly in front of
	/// it, or a quoted string.
	///
	/// A number may also be a character that is one alone (`½`, `∞`), one
	/// of the numbers written as a word, or a rational or complex number
	/// in angle brackets; the first two take a sign as digits do.
	func startsLiteralParameter() -> Bool {
		let next = lexer.peek()
		if CharacterClass.isDigit(next) || next == "'" || next == "\"" || next == "<" {
			return true
		}
		if next == "∞" || CharacterClass.numeralValue(next) != nil {
			return true
		}
		if CharacterClass.isIdentifierStart(next) {
			return numberWordFollows()
		}
		return signedLiteralFollows()
	}

	/// Tells whether the parentheses after a colon hold an expression and
	/// no signature: one of their elements starts with words in angle
	/// brackets that are no parameter. Only a lone word written as a
	/// fraction or as a complex number is one; any other such list makes
	/// the whole a value in parentheses with a colon in front of it.
	///
	/// The text is only looked at, before anything of it is read as a
	/// signature, so nothing gets declared for nothing.
	/// - Parameter open: Where the opening parenthesis stands.
	func signatureLiteralIsExpression(from open: Int) -> Bool {
		var index = open + 1
		var depth = 1
		var atElementStart = true
		let count = lexer.source.count
		while index < count {
			let scalar = lexer.scalar(at: index)
			if CharacterClass.isWhitespace(scalar) {
				index += 1
				continue
			}
			if atElementStart && depth == 1 && scalar == "<" && lexer.scalar(at: index + 1) != "<" {
				var close = index + 1
				while close < count && lexer.scalar(at: close) != ">" && !CharacterClass.isVerticalWhitespace(lexer.scalar(at: close)) {
					close += 1
				}
				guard close < count, lexer.scalar(at: close) == ">" else {
					return false
				}
				let content = lexer.source.text(in: (index + 1)..<close)
				let words = content.split(whereSeparator: { $0.isWhitespace })
				let touches = !CharacterClass.isWhitespace(lexer.scalar(at: index + 1))
					&& !CharacterClass.isWhitespace(lexer.scalar(at: close - 1))
				guard words.count == 1, touches, Parser.wordNumber(String(words[0])) != nil else {
					return true
				}
				index = close + 1
				atElementStart = false
				continue
			}
			atElementStart = false
			switch scalar {
			case "(", "[", "{":
				depth += 1
			case ")", "]", "}":
				depth -= 1
				if depth == 0 {
					return false
				}
			case ",":
				atElementStart = depth == 1
			case "'", "\"":
				// A quoted text may hold any of the characters counted here.
				index += 1
				while index < count && lexer.scalar(at: index) != scalar {
					if lexer.scalar(at: index) == "\\" {
						index += 1
					}
					index += 1
				}
			default:
				break
			}
			index += 1
		}
		return false
	}

	/// Parses a literal value written in the place of a parameter; the cursor is on its first character.
	/// - Returns: The value, and the name of the type its kind of literal has.
	@inline(never)
	mutating func parseLiteralParameter() throws -> (expression: Expr, typeName: String) {
		let start = lexer.position
		var sign = lexer.peek()
		if sign == "\u{2212}" {
			// The minus sign is another spelling of the hyphen.
			sign = "-"
		}
		if sign == "-" || sign == "+" {
			lexer.advance()
		}
		let term: TermResult?
		let next = lexer.peek()
		switch next {
		case "'":
			term = try parseSingleQuoted()
		case "\"":
			term = try parseDoubleQuoted()
		case "<" where sign != "-" && sign != "+":
			term = try parseWordList()
		default:
			if CharacterClass.isDigit(next) {
				term = try parseNumberTerm()
			} else if let word = lexer.peekIdentifier(),
				let number = Parser.namedNumbers[word.text] ?? Parser.namedConstants[word.text]
			{
				// A number that has a name instead of digits.
				lexer.position = word.end
				let literal = FloatingLiteral(text: word.text, value: number)
				term = TermResult(expression: Expr(kind: .floating(literal), range: SourceRange(start, word.end)))
			} else {
				term = try parseNumeralTerm()
			}
		}
		guard var expression = term?.expression else {
			throw makeError(.malformed(what: "parameter"), at: start)
		}
		let typeName: String
		switch expression.kind {
		case .integer:
			typeName = "Int"
		case .decimal:
			typeName = "Rat"
		case .floating:
			typeName = "Num"
		case .string where sign != "-" && sign != "+":
			typeName = "Str"
		case .wordList(let list) where list.number == .rational:
			typeName = "Rat"
		case .wordList(let list) where list.number == .complex:
			typeName = "Complex"
		case .wordList:
			// Any other words in angle brackets are no parameter: the
			// signature ends in front of them, where a block was expected.
			throw makeError(.missing(what: "block"), at: start)
		default:
			// A string that interpolates has no value until the program runs.
			throw notYetImplemented("Literal parameters of this form", at: start)
		}
		if sign == "-" {
			guard let entry = operators.entry(.prefix, "-") else {
				throw notYetImplemented("Literal parameters of this form", at: start)
			}
			let reference = OperatorReference(entry: entry, range: SourceRange(start, start + 1))
			expression = Expr(kind: .prefix(reference, expression), range: SourceRange(start, expression.range.upperBound))
		}
		return (expression, typeName)
	}

	/// Checks that a parameter may carry `is rw`; the cursor is just past the parameter.
	///
	/// The trait asks for the caller's container. An array or a hash is
	/// writable as it is, so the trait means nothing there and is refused.
	/// A parameter the call may leave out has no container to give when it
	/// is left out; that is recorded and the parse goes on, so every such
	/// parameter of a program is reported.
	///
	/// A routine, a name without a sigil and the whole argument list have
	/// no container of the caller to hand over either.
	@inline(never)
	mutating func checkReadWrite(_ parameter: Parameter) throws {
		let variable = parameter.variable
		let isOptional = parameter.isOptional
		// What the parameter is called when it is no scalar.
		var refused: String? = nil
		var message = ""
		if let variable, variable.sigil == .array || variable.sigil == .hash {
			refused = variable.text
			message = "For parameter '\(variable.text)', '\(variable.sigil.rawValue)' sigil containers "
				+ "don't need 'is rw' to be writable\n"
		} else if let variable, variable.sigil == .code {
			refused = variable.text
		} else if variable == nil, let sigil = parameter.anonymousSigil, sigil != .scalar {
			refused = sigil.rawValue
		} else if let sigilless = parameter.sigilless {
			refused = sigilless.name
		}
		if let refused {
			message += "Can only use 'is rw' on a scalar ('$' sigil) parameter, not '\(refused)'"
			throw makeError(
				.custom(
					typeName: "X::AdHoc", fields: [SyntaxError.Field("payload", .string(message))],
					message: message),
				at: lexer.position)
		}
		guard isOptional else {
			return
		}
		let declaring = variable == nil ? "an anonymous optional parameter" : "optional parameter"
		let subject = variable.map { "\(declaring) '\($0.text)'" } ?? declaring
		let sorrow = makeError(
			.custom(
				typeName: "X::Trait::Invalid",
				fields: [
					SyntaxError.Field("type", .string("is")),
					SyntaxError.Field("subtype", .string("rw")),
					SyntaxError.Field("declaring", .string(declaring)),
					SyntaxError.Field("name", .string(variable?.text ?? "")),
				],
				message: "Cannot use 'is rw' on \(subject)."),
			at: lexer.position)
		sorrows.append(sorrow)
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
			var prefix = StatementPrefix(keyword: keyword, body: .block(block), keywordRange: keywordRange)
			let range = SourceRange(start, lexer.position)
			try runAtCompileTime(&prefix, range: range)
			return TermResult(expression: Expr(kind: .statementPrefix(prefix), range: range))
		}
		// A word that elsewhere continues a statement as its modifier starts
		// a statement here: `gather for @a { … }`.
		if lexer.isAtEnd || lexer.peek() == ";" || Parser.isClosingBracket(lexer.peek()) {
			throw makeError(.missing(what: "block or statement"), at: lexer.position)
		}
		let statement = try parseStatement()
		var prefix = StatementPrefix(keyword: keyword, body: .statement(statement), keywordRange: keywordRange)
		let range = SourceRange(start, lexer.position)
		try runAtCompileTime(&prefix, range: range)
		return TermResult(expression: Expr(kind: .statementPrefix(prefix), range: range), acceptsPostfix: false)
	}

	/// Parses what `lazy`, `eager` or `sink` governs; the cursor is just
	/// past the keyword.
	///
	/// Each of them runs the block or statement after it the way `do` does
	/// and calls the method of its own name on the value, so that is what
	/// the tree holds: a method call on a `do` construct.
	mutating func parseContextPrefix(_ keyword: String, start: Int) throws -> TermResult {
		let keywordRange = SourceRange(start, lexer.position)
		if !CharacterClass.isWhitespace(lexer.peek()) {
			throw makeError(.adHoc(payload: "Whitespace required after keyword '\(keyword)'"), at: lexer.position)
		}
		var term = try parseStatementPrefix(.do, start: start)
		let end = lexer.position
		let call = MethodCall(
			invocant: term.expression, name: keyword, nameRange: keywordRange,
			arguments: ArgumentList(arguments: [], range: SourceRange(end, end)))
		term.expression = Expr(kind: .methodCall(call), range: SourceRange(start, end))
		return term
	}

	/// Hands a `BEGIN` or `CHECK` construct to the compilation environment
	/// and stores the answer in the node: the first runs before the parser
	/// reads on, the second once the unit has been read. Any other
	/// statement prefix runs when the program does.
	func runAtCompileTime(_ prefix: inout StatementPrefix, range: SourceRange) throws {
		if prefix.keyword == .begin || prefix.keyword == .check {
			prefix.compileTimeValue = try environment.evaluateAtCompileTime(prefix, range: range)
		}
	}

	// MARK: Phasers

	/// The words that are a phaser when whitespace follows them: those of
	/// a block and those of the whole program.
	static let phaserKeywords: Set<String> = Set(BlockPhase.allCases.map { $0.rawValue } + ["BEGIN", "CHECK", "INIT", "END"])

	/// Parses the phaser a word introduces, if the word is one where it
	/// stands; the cursor is on the word and stays there otherwise.
	///
	/// With whitespace after it the word is the keyword whatever the
	/// program has declared. Without, it is a name the program has
	/// declared, or else a keyword that lacks its whitespace.
	/// - Parameters:
	///   - word: The word.
	///   - start: Where the term starts.
	mutating func parsePhaserWord(_ word: IdentifierToken, start: Int) throws -> TermResult? {
		guard Parser.phaserKeywords.contains(word.text) else {
			return nil
		}
		if !CharacterClass.isWhitespace(lexer.scalar(at: word.end)) && environment.classify(Name(word.text)) != .unknown {
			return nil
		}
		lexer.position = word.end
		switch word.text {
		case "BEGIN":
			return try parseStatementPrefix(.begin, start: start)
		case "CHECK":
			return try parseStatementPrefix(.check, start: start)
		case "INIT":
			return try parseStatementPrefix(.initial, start: start)
		case "END":
			return try parseStatementPrefix(.end, start: start)
		default:
			guard let phase = BlockPhase(rawValue: word.text) else {
				return nil
			}
			return try parsePhaser(phase, start: start)
		}
	}

	/// Parses what a phaser of a block runs; the cursor is just past the keyword.
	///
	/// A block after the keyword is the body, and the expression may go on
	/// after it. Anything else is a statement, which takes the rest of the
	/// enclosing statement. The phaser belongs to the innermost open
	/// scope, which is told of it here.
	mutating func parsePhaser(_ phase: BlockPhase, start: Int) throws -> TermResult {
		let keywordRange = SourceRange(start, lexer.position)
		try requireWhitespace(afterKeyword: phase.rawValue)
		if let kind = scopeFacts[scopeFacts.count - 1].kind, kind == .constraint || kind == .attributeDefault {
			// These scopes are an expression without a block of its own
			// that could be entered and left.
			throw notYetImplemented("The phaser '\(phase.rawValue)' in this place", at: start)
		}
		scopeFacts[scopeFacts.count - 1].phases.formUnion(BlockPhaseSet(phase))
		try lexer.skipWhitespace()
		let isCondition = phase == .pre || phase == .post

		if lexer.peek() == "{" {
			let bodyStart = lexer.position
			let body: PhaserBody
			if phase.hasOutcomeTopic {
				body = .topicBlock(try parseTopicBraces())
			} else {
				body = .block(try parseBlock())
			}
			let text = isCondition ? lexer.source.text(in: bodyStart..<lexer.position) : nil
			let phaser = Phaser(phase: phase, body: body, keywordRange: keywordRange, conditionText: text)
			return TermResult(expression: Expr(kind: .phaser(phaser), range: SourceRange(start, lexer.position)))
		}
		if lexer.isAtEnd || lexer.peek() == ";" || Parser.isClosingBracket(lexer.peek()) {
			throw makeError(.missing(what: "block or statement"), at: lexer.position)
		}
		let body: PhaserBody
		let statementRange: SourceRange
		if phase.hasOutcomeTopic {
			// The statement needs a topic of its own, so it gets a block of
			// its own to have it in.
			let scope = openScope(.block)
			scopeFacts[scopeFacts.count - 1].hasSignature = true
			let topic = Variable(sigil: .scalar, name: "_", range: SourceRange(lexer.position, lexer.position))
			try declare(.parameter(topic))
			let statement = try parseStatement()
			let facts = closeScope()
			statementRange = statement.range
			let block = Block(statements: [statement], scope: scope, range: statement.range, phases: facts.phases)
			body = .topicBlock(ArrowBlock(signature: Parser.topicSignature(topic), body: block))
		} else {
			let statement = try parseStatement()
			statementRange = statement.range
			body = .statement(statement)
		}
		var text: String? = nil
		if isCondition {
			var lower = statementRange.lowerBound
			var upper = statementRange.upperBound
			while lower < upper && CharacterClass.isWhitespace(lexer.scalar(at: lower)) {
				lower += 1
			}
			while upper > lower && CharacterClass.isWhitespace(lexer.scalar(at: upper - 1)) {
				upper -= 1
			}
			text = lexer.source.text(in: lower..<upper)
		}
		let phaser = Phaser(phase: phase, body: body, keywordRange: keywordRange, conditionText: text)
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .phaser(phaser), range: range), acceptsPostfix: false)
	}

	/// The signature of a block whose only parameter is its topic, bound
	/// without a copy.
	static func topicSignature(_ topic: Variable) -> Signature {
		let parameter = Parameter(kind: .positional, type: nil, variable: topic, traits: [.raw], range: topic.range)
		return Signature(parameters: [parameter], range: topic.range)
	}

	/// Parses braces as a block that is handed its topic: one parameter,
	/// `$_`, bound without a copy. The cursor is on the opening brace.
	mutating func parseTopicBraces() throws -> ArrowBlock {
		let braceStart = lexer.position
		let scope = openScope(.block)
		scopeFacts[scopeFacts.count - 1].hasSignature = true
		let topic = Variable(sigil: .scalar, name: "_", range: SourceRange(braceStart, braceStart))
		try declare(.parameter(topic))
		let body = try parseBraces(scope: scope)
		closeScope()
		return ArrowBlock(signature: Parser.topicSignature(topic), body: body)
	}
}
