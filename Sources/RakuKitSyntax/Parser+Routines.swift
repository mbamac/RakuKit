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
				return try parseRoutineDeclaration(start: start, scope: scope, multiplicity: multiplicity)
			}
			throw makeError(.malformed(what: multiplicity.rawValue), at: keywordEnd)
		}
		if isKeywordEnd(at: word.end) {
			if word.text == "sub" {
				lexer.position = word.end
			} else if let keyword = MethodKeyword(rawValue: word.text) {
				lexer.position = word.end
				return try parseMethodDeclaration(start: start, keyword: keyword, scope: scope, multiplicity: multiplicity)
			} else if let declarator = RegexDeclarator(rawValue: word.text), multiplicity == .proto, scope == nil,
				isRegexMethodHome
			{
				lexer.position = word.end
				return try parseRegexMethod(declarator, start: start, isProto: true)
			} else if Parser.unsupportedRoutineKeywords.contains(word.text) {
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
	mutating func parseRoutineDeclaration(
		start: Int,
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity,
		returnType: TypeConstraint? = nil
	) throws -> TermResult {
		var headEnd = lexer.position
		try lexer.skipWhitespace()

		var name: Name? = nil
		var nameRange: SourceRange? = nil
		var declaredOperator: DeclaredOperator? = nil
		if let word = lexer.peekIdentifier() {
			var nameEnd = word.end
			var qualifiedName: Name? = nil
			if lexer.scalar(at: word.end) == ":", let qualified = peekQualifiedName(), qualified.name.parts.count > 1 {
				// `Pkg::name`: the routine belongs to the package named in
				// front of its own name. The name has one part for every
				// word, which tells it from a plain name that holds colons.
				qualifiedName = qualified.name
				nameEnd = qualified.end
			} else if lexer.scalar(at: word.end) == ":" {
				// `a::b` is a name in a package and `infix:<+>` declares an
				// operator; `a:b<c>` is a plain name that happens to be long.
				if let declared = try declareOperator(named: word) {
					declaredOperator = declared
					nameEnd = declared.end
				} else if let extended = nameExtensionEnd(from: word.end) {
					nameEnd = extended
				} else {
					let feature = lexer.scalar(at: word.end + 1) == ":" ? "Package-qualified routine names" : "Operator declarations"
					throw notYetImplemented(feature, at: lexer.position)
				}
			}
			let range = SourceRange(lexer.position, nameEnd)
			// An operator is named the way a use of it looks for its
			// routine, however the declaration brackets the symbol.
			let routineName = qualifiedName ?? Name(declaredOperator?.name ?? lexer.source.text(in: lexer.position..<nameEnd))
			name = routineName
			nameRange = range
			lexer.position = nameEnd
			headEnd = nameEnd
			try lexer.skipWhitespace()
			// Declared before the signature and the body are read: the
			// routine may call itself. A `proto` shares its name with the
			// candidates, so it is declared the way they are.
			let symbol = RoutineSymbol(
				name: routineName, nameRange: range, scope: scope ?? .my,
				multiplicity: multiplicity == .single ? .single : .multi)
			try declare(.routine(symbol))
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
		var returnType = returnType
		var associativity: Associativity? = nil
		let (traits, export, deprecation) = try parseRoutineTraits(
			unsupported: "Traits on routines", returnType: &returnType, associativity: &associativity,
			operator: declaredOperator)
		guard lexer.peek() == "{" else {
			if lexer.peek() == ";" {
				// A semicolon in place of the body would make the rest of
				// the file the body, which only the entry point may ask for.
				if name?.text == "MAIN" {
					throw notYetImplemented("Unit-scoped sub declarations", at: start)
				}
				let suggestion = "Please use the block form. If you did not mean to declare a unit-scoped sub,\n"
					+ "perhaps you accidentally placed a semicolon after routine's definition?"
				throw makeError(
					.custom(
						typeName: "X::UnitScope::Invalid",
						fields: [
							SyntaxError.Field("what", .string("sub")),
							SyntaxError.Field("where", .string("except on a MAIN sub")),
							SyntaxError.Field("suggestion", .string(suggestion)),
						],
						message: "A unit-scoped sub definition is not allowed except on a MAIN sub;\n" + suggestion),
					at: lexer.position + 1)
			}
			throw makeError(.missing(what: "block"), at: headEnd)
		}
		let body: Block
		if multiplicity == .proto, let dispatch = try parseDispatchBody(scope: routineScope) {
			body = dispatch
		} else {
			body = try parseBraces(scope: routineScope)
		}
		let usesCallerContext = callerContextUses.removeLast()
		closeScope()

		if let returnType {
			// The type in front of `sub` says what `-->` in the signature
			// says, so that is where the tree keeps it.
			if var written = signature {
				if written.returnType != nil {
					throw notYetImplemented("Two return types of one routine", at: returnType.range.lowerBound)
				}
				written.returnType = returnType
				signature = written
			} else if body.placeholders.isEmpty {
				// Without a signature and without placeholder variables
				// the routine takes no arguments.
				signature = Signature(parameters: [], returnType: returnType, range: returnType.range)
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
		if name != nil {
			environment.routineCompleted(declaration)
		}
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .routine(declaration), range: range))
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
	/// - Returns: The traits that were written, `is export` with its tags
	///   when it is among them, and `is DEPRECATED` when it is.
	mutating func parseRoutineTraits(
		unsupported feature: String,
		returnType: inout TypeConstraint?,
		associativity: inout Associativity?,
		operator declared: DeclaredOperator? = nil
	) throws -> (traits: RoutineTraits, export: ExportTrait?, deprecation: DeprecationTrait?) {
		var traits: RoutineTraits = []
		var export: ExportTrait? = nil
		var deprecation: DeprecationTrait? = nil
		while let word = lexer.peekIdentifier(), Parser.traitKeywords.contains(word.text), isKeywordEnd(at: word.end) {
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
				if returnType != nil {
					throw notYetImplemented("Two return types of one routine", at: type.range.lowerBound)
				}
				returnType = type
				continue
			}
			if word.text == "is", let written = probe.peekIdentifier(), written.text == Parser.deprecationTraitWord {
				lexer.position = written.end
				deprecation = try parseDeprecationTrait(traitStart: traitStart)
				try lexer.skipWhitespace()
				continue
			}
			if word.text == "is", let written = probe.peekIdentifier(), Parser.operatorTraitWords.contains(written.text) {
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
				throw notYetImplemented(feature, at: traitStart)
			}
			let after = lexer.scalar(at: written.end)
			if CharacterClass.isOne(after, of: ":<[") || (after == "(" && known.trait != .export) {
				// An argument after any other trait is not handled.
				throw notYetImplemented(feature, at: traitStart)
			}
			if known.trait == .default && traits.contains(.default) {
				let worry = makeError(.adHoc(payload: "Duplicate 'is default' trait"), at: traitStart)
				worries.append(worry)
			}
			traits.insert(known.trait)
			lexer.position = written.end
			if known.trait == .export {
				export = try parseExportTrait(traitStart: traitStart, adding: export)
			}
			try lexer.skipWhitespace()
		}
		return (traits, export, deprecation)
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
		if let declared {
			if let written = try parseOperatorTraits(of: declared) {
				associativity = written
			}
			return lexer.position != traitStart
		}
		guard word.text == "assoc" else {
			return false
		}
		var probe = lexer
		probe.position = word.end
		guard let written = Parser.scanAssociativity(&probe) else {
			return false
		}
		associativity = written
		lexer.position = probe.position
		try lexer.skipWhitespace()
		return true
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
		lexer.position = end
		let adverbs = try parseNameAdverbs()
		if lexer.peek() == ":" {
			throw notYetImplemented("Adverbs on the name of a package", at: lexer.position)
		}
		try lexer.skipWhitespace()
		if let word = lexer.peekIdentifier(), Parser.traitKeywords.contains(word.text), isKeywordEnd(at: word.end) {
			throw notYetImplemented("Traits on packages", at: lexer.position)
		}
		guard lexer.peek() == "{" else {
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
		hasDeclaredPackage = true
		let packageScope = openScope(.package(name))
		let body = try parseBraces(scope: packageScope)
		closeScope()

		let declaration = PackageDeclaration(
			keyword: keyword, scope: scope, name: name, nameRange: nameRange, body: body, adverbs: adverbs)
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
	func checkOrder(of parameter: Parameter, zone: inout ParameterZone) throws {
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
		case .named:
			zone = .named
		case .slurpy, .capture:
			zone = .variadic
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
		var returnType: TypeConstraint? = nil
		// A colon that stands where no invocant can be; reported once the
		// parameters have been read, where the list of them ends.
		var misplacedMarker: SyntaxError.Kind? = nil
		var lastParameterEnd = lexer.position
		var zone = ParameterZone.required
		while true {
			try lexer.skipWhitespace()
			if lexer.peek() == closing {
				break
			}
			if lexer.matches("-->") {
				returnType = try parseReturnType(closing: closing)
				break
			}
			let isFirst = parameters.isEmpty && invocant == nil
			let (parameter, hasInvocantMarker) = try parseParameter(
				asInvocant: ofMethod && isFirst, allowsTypeCapture: ofRole)
			// The invocant counts for the order like any parameter: an
			// optional or named one refuses what follows it.
			try checkOrder(of: parameter, zone: &zone)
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
			if lexer.matches("-->") {
				returnType = try parseReturnType(closing: closing)
				break
			}
			if next == ";" {
				throw notYetImplemented("Signatures with several parts", at: lexer.position)
			}
			// Without a parenthesis to close it, the signature ends where a block was expected.
			throw makeError(.missing(what: "block"), at: parameterEnd)
		}
		if let misplacedMarker {
			throw makeError(misplacedMarker, at: lastParameterEnd)
		}
		lexer.advance()
		return Signature(
			parameters: parameters, invocant: invocant, returnType: returnType, range: SourceRange(start, lexer.position))
	}

	/// Parses the arrow at the end of a signature and the type after it;
	/// the cursor is on the arrow and is left on the bracket that closes
	/// the signature.
	///
	/// Only the name of a type is handled, with what may be written after
	/// it; a value in its place is not.
	mutating func parseReturnType(closing: Unicode.Scalar) throws -> TypeConstraint {
		let arrow = lexer.position
		if subSignatureDepth > 0 {
			throw notYetImplemented("Return types in a signature nested in a parameter", at: arrow)
		}
		lexer.advance(3)
		try lexer.skipWhitespace()
		guard let type = try parseTypeConstraint() else {
			throw notYetImplemented("Return values in signatures that are not the name of a type", at: arrow)
		}
		guard lexer.peek() == closing else {
			throw makeError(.malformed(what: "return value"), at: lexer.position)
		}
		return type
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
			return makeError(
				.custom(
					typeName: "X::Parameter::MultipleTypeConstraints", fields: [],
					message: "A parameter may only have one prefix type constraint"),
				at: end)
		}
		return makeError(
			.custom(
				typeName: "X::Comp::NYI", fields: [SyntaxError.Field("feature", .string("Multiple prefix constraints"))],
				message: "Multiple prefix constraints not yet implemented. Sorry."),
			at: end)
	}

	/// Parses the type in front of a parameter or a declared variable, when
	/// a word stands at the cursor, and the space after it.
	/// - Returns: The type, or nil (with the cursor unmoved) when no word stands at the cursor.
	mutating func parseTypeConstraint() throws -> TypeConstraint? {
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
			throw makeError(.invalidParameterType(typename: lexer.source.text(in: start..<nameEnd)), at: start)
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
			throw notYetImplemented("Coercion types after 'of' in a type", at: elementStart)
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
	/// its type fits, and, for a role, `::T`, which names the type of the
	/// argument. Conditions after `where` follow the traits.
	/// - Parameters:
	///   - asInvocant: The parameter stands where a method takes its
	///     invocant: when the colon follows, the variable is declared as the
	///     invocant instead of as a parameter.
	///   - allowsTypeCapture: The parameter belongs to a role.
	/// - Returns: The parameter, and whether the invocant colon followed it.
	mutating func parseParameter(
		asInvocant: Bool = false,
		allowsTypeCapture: Bool = false
	) throws -> (parameter: Parameter, hasInvocantMarker: Bool) {
		let start = lexer.position
		var type: TypeConstraint? = nil
		var typeCapture: TypeCapture? = nil
		// Empty, or the one condition of a parameter written as a named value.
		var valueCondition: [WhereClause] = []
		if lexer.matches("::") {
			guard allowsTypeCapture, let captureEnd = lexer.identifierEnd(from: start + 2) else {
				throw notYetImplemented("Type captures and compile-time types in signatures", at: start)
			}
			let captured = Name(lexer.source.text(in: (start + 2)..<captureEnd))
			let capture = TypeCapture(name: captured, range: SourceRange(start, captureEnd))
			lexer.position = captureEnd
			// Declared at once: the rest of the signature may name the type.
			try declare(.typeCapture(capture))
			typeCapture = capture
			// A variable may follow; anything else ends the parameter here.
			var probe = lexer
			try probe.skipWhitespace()
			if Sigil(scalar: probe.peek()) != nil {
				lexer.position = probe.position
			}
		} else if let value = try parseValueParameter() {
			valueCondition = [value]
		} else {
			type = try parseTypeConstraint()
			if type != nil && lexer.matches("::") {
				throw notYetImplemented("Type captures after a type", at: lexer.position)
			}
			if type != nil, CharacterClass.isIdentifierStart(lexer.peek()),
				let refusal = secondTypeConstraintError(asParameter: true)
			{
				throw refusal
			}
		}

		var kind = ParameterKind.positional
		var names: [String] = []
		// Parentheses of the form `:name( … )` that still have to be closed.
		var openNames = 0
		// The variable names the argument itself, as in `:$y`.
		var variableGivesName = false
		// The name written after `|`.
		var capturedList: SigillessName? = nil
		switch lexer.peek() {
		case "*":
			if lexer.peek(1) == "*" {
				kind = .slurpy(.unflattening)
				lexer.advance(2)
			} else {
				kind = .slurpy(.flattening)
				lexer.advance()
			}
		case "+" where !CharacterClass.isDigit(lexer.peek(1)):
			// A plus sign directly in front of a digit starts a literal.
			kind = .slurpy(.singleArgument)
			lexer.advance()
		case "|":
			kind = .capture
			lexer.advance()
			if let nameEnd = lexer.identifierEnd(from: lexer.position) {
				// The name stands for the whole argument list, like a name
				// written without a sigil.
				capturedList = SigillessName(
					name: lexer.source.text(in: lexer.position..<nameEnd), range: SourceRange(lexer.position, nameEnd))
				lexer.position = nameEnd
				var probe = lexer
				try probe.skipWhitespace()
				if CharacterClass.isOne(probe.peek(), of: "([") {
					throw notYetImplemented("Signatures nested in a capture parameter", at: probe.position)
				}
			}
		case ":" where Sigil(scalar: lexer.peek(1)) != nil || CharacterClass.isIdentifierStart(lexer.peek(1)):
			while lexer.peek() == ":" {
				lexer.advance()
				guard let word = lexer.peekIdentifier(), lexer.scalar(at: word.end) == "(" else {
					variableGivesName = true
					break
				}
				names.append(word.text)
				openNames += 1
				lexer.position = word.end + 1
				try lexer.skipWhitespace()
			}
			kind = .named(names)
		default:
			break
		}

		let next = lexer.peek()
		var variable: Variable? = nil
		var sigilless: SigillessName? = capturedList
		var subSignature: Signature? = nil
		var subSignatureInBrackets = false
		var anonymousSigil: Sigil? = nil
		var codeSignature: SignatureLiteral? = nil
		var constraints: [WhereClause] = []
		var isLiteral = false
		if next == "\\" {
			// A name without a sigil stands for the argument itself. Only a
			// plain positional parameter is written this way.
			let nameStart = lexer.position + 1
			guard let nameEnd = lexer.identifierEnd(from: nameStart) else {
				throw makeError(.malformed(what: "parameter"), at: lexer.position)
			}
			guard kind == .positional else {
				throw notYetImplemented("Parameters without a sigil that are passed by name or collect arguments", at: start)
			}
			sigilless = SigillessName(
				name: lexer.source.text(in: nameStart..<nameEnd), range: SourceRange(nameStart, nameEnd))
			lexer.position = nameEnd
		} else if (next == "(" || next == "[") && kind != .capture {
			// A signature in the place of the variable takes the argument
			// apart; in square brackets it asks for a list to take apart.
			if case .slurpy = kind {
				throw notYetImplemented("Signatures nested in a parameter that collects arguments", at: lexer.position)
			}
			subSignatureInBrackets = next == "["
			subSignature = try parseSubSignature(inBrackets: subSignatureInBrackets)
		} else if let sigil = Sigil(scalar: next) {
			if let scanned = lexer.scanVariable() {
				try requireSupported(scanned, as: .parameter)
				variable = scanned
				if scanned.sigil == .code && lexer.peek() == ":" && lexer.peek(1) == "(" {
					// `&f:(Int --> Bool)`: what the routine passed has to accept.
					lexer.advance()
					codeSignature = try parseSignatureLiteral()
				}
			} else {
				// A sigil alone is a parameter without a name; after a colon
				// it is one passed by name that no name reaches.
				let after = lexer.peek(1)
				let endsThere = CharacterClass.isWhitespace(after) || CharacterClass.isOne(after, of: ",)]?!")
				if let error = numericVariableError(what: "parameter") {
					throw error
				}
				if !endsThere {
					throw notYetImplemented("Parameters of this form", at: lexer.position)
				}
				anonymousSigil = sigil
				lexer.advance()
			}
		} else if kind == .capture {
			// The capture needs no variable.
		} else if kind != .positional {
			if openNames > 0 && CharacterClass.isIdentifierStart(next) {
				throw notYetImplemented("Parameters of this form", at: lexer.position)
			}
			throw makeError(.malformed(what: "parameter"), at: lexer.position)
		} else if !valueCondition.isEmpty {
			// The value is the condition of the parameter, like a literal;
			// what type it has is only known when the program runs.
			constraints += valueCondition
			isLiteral = true
		} else if startsLiteralParameter() {
			if type != nil {
				throw makeError(
					.custom(
						typeName: "X::Parameter::MultipleTypeConstraints", fields: [],
						message: "A parameter may only have one prefix type constraint"),
					at: start)
			}
			if typeCapture != nil {
				throw makeError(.malformed(what: "parameter"), at: lexer.position)
			}
			// The literal is the first condition of the parameter, and its type the type.
			let scope = openScope(.constraint)
			let literal = try parseLiteralParameter()
			closeScope()
			type = TypeConstraint(name: Name(literal.typeName), range: literal.expression.range)
			constraints.append(WhereClause(expression: literal.expression, scope: scope))
			isLiteral = true
		} else if type == nil && typeCapture == nil {
			throw makeError(.malformed(what: "parameter"), at: lexer.position)
		}
		if kind == .capture && variable != nil {
			throw makeError(.malformed(what: "parameter"), at: start)
		}
		if !valueCondition.isEmpty && !isLiteral {
			// A value stands for the whole parameter; nothing follows it.
			throw makeError(.malformed(what: "parameter"), at: lexer.position)
		}
		if variableGivesName, let variable {
			names.append(variable.name)
			kind = .named(names)
		}
		for _ in 0..<openNames {
			try lexer.skipWhitespace()
			guard lexer.peek() == ")" else {
				throw makeError(.malformed(what: "parameter"), at: lexer.position)
			}
			lexer.advance()
		}

		// A parameter that collects arguments is never missing: it takes
		// neither a mark nor a default value.
		var collectsArguments = kind == .capture
		if case .slurpy = kind {
			collectsArguments = true
		}
		var mark: ParameterMark? = nil
		if let written = ParameterMark(rawValue: String(lexer.peek())) {
			if collectsArguments || isLiteral {
				throw makeError(.malformed(what: "parameter"), at: lexer.position)
			}
			mark = written
			lexer.advance()
		}
		// The variable is declared before a condition is read, which may
		// name the parameter it belongs to, and before a nested signature.
		var isDeclared = false
		if subSignature == nil && (variable != nil || anonymousSigil != nil) && !collectsArguments {
			// A signature after the variable takes apart what the variable holds.
			var probe = lexer
			try probe.skipWhitespace()
			if probe.peek() == "(" || probe.peek() == "[" {
				// Declared first, so the names come in the order they are
				// written; that leaves no way to make it the invocant.
				try declareParameterName(variable: variable, sigilless: nil, asInvocant: false)
				isDeclared = variable != nil
				lexer.position = probe.position
				subSignatureInBrackets = probe.peek() == "["
				subSignature = try parseSubSignature(inBrackets: subSignatureInBrackets)
			}
		}
		if CharacterClass.isOne(lexer.peek(), of: "([") {
			throw notYetImplemented("Signatures nested in a parameter", at: lexer.position)
		}

		var traits: [ParameterTrait] = []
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
				if word.text == "is", let error = try secondContainerTypeError(firstTypeAt: probe.position, traitStart: traitStart) {
					throw error
				}
				throw notYetImplemented("Traits on parameters", at: traitStart)
			}
			traits.append(trait)
			lexer.position = traitWord.end
		}

		// Conditions.
		var hasWhere = false
		while true {
			var probe = lexer
			try probe.skipWhitespace()
			guard let word = probe.peekIdentifier(), word.text == "where", isKeywordEnd(at: word.end) else {
				break
			}
			if !isDeclared {
				try declareParameterName(variable: variable, sigilless: sigilless, asInvocant: false)
				isDeclared = variable != nil || sigilless != nil
			}
			hasWhere = true
			lexer.position = word.end
			try lexer.skipWhitespace()
			if isAtListEnd() || lexer.peek() == "," {
				throw makeError(.malformed(what: "parameter"), at: probe.position)
			}
			constraints.append(try parseWhereClause(tighterThan: .itemAssignment))
		}
		if hasWhere {
			// Only a default value may follow a condition.
			var after = lexer
			try after.skipWhitespace()
			var isMisplaced = ParameterMark(rawValue: String(lexer.peek())) != nil
			if let word = after.peekIdentifier(), Parser.traitKeywords.contains(word.text),
				CharacterClass.isWhitespace(lexer.scalar(at: word.end))
			{
				isMisplaced = true
			}
			if isMisplaced {
				throw makeError(.malformed(what: "parameter"), at: lexer.position)
			}
		}

		var probe = lexer
		try probe.skipWhitespace()
		// A single colon after the parameter; `::` and `:=` are something else.
		let hasInvocantMarker = probe.peek() == ":" && !CharacterClass.isOne(probe.peek(1), of: ":=")
		let parameterEnd = lexer.position

		// Declared before the default value is read: the expression may name
		// the parameter itself, and those in front of it.
		if !isDeclared {
			// An invocant without a sigil is declared like any parameter
			// without one: only a variable has a declaration of its own
			// for the invocant, and the signature says which parameter it is.
			try declareParameterName(
				variable: variable, sigilless: sigilless, asInvocant: asInvocant && hasInvocantMarker)
		} else if asInvocant && hasInvocantMarker {
			// The variable went to the environment as a parameter
			// before the colon could be seen.
			throw notYetImplemented("Conditions on the invocant", at: start)
		}

		var defaultValue: Expr? = nil
		if hasInvocantMarker {
			lexer.position = probe.position + 1
		} else if probe.peek() == "=" && !CharacterClass.isOne(probe.peek(1), of: "=>") {
			var refused: String? = nil
			if mark == .required {
				refused = "required"
			} else if collectsArguments {
				refused = "slurpy"
			}
			if let refused {
				let name = variable?.text
				let subject = name.map { "\(refused) parameter \($0)" } ?? "anonymous \(refused) parameter"
				throw makeError(
					.custom(
						typeName: "X::Parameter::Default",
						fields: [
							SyntaxError.Field("how", .string(refused)),
							SyntaxError.Field("parameter", name.map { .string($0) } ?? .undefined),
						],
						message: "Cannot put default on \(subject)"),
					at: probe.position)
			}
			let valueStart = probe.position + 1
			lexer.position = valueStart
			// One value: a comma after it starts the next parameter.
			let value = try parseExpression(tighterThan: Precedence.itemAssignment.looser, afterInfix: true)
			defaultValue = value

			// A trait belongs in front of the default value.
			var after = lexer
			try after.skipWhitespace()
			if let word = after.peekIdentifier(), Parser.traitKeywords.contains(word.text),
				CharacterClass.isWhitespace(lexer.scalar(at: word.end))
			{
				let modifierStart = after.position
				after.position = word.end
				try after.skipWhitespace()
				let modifierEnd = after.peekIdentifier()?.end ?? word.end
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
		}

		var isOptional = false
		switch kind {
		case .positional:
			isOptional = mark == .optional || defaultValue != nil
		case .named:
			isOptional = mark != .required
		case .slurpy, .capture:
			break
		}
		if traits.contains(.rw) {
			try checkReadWrite(variable: variable, isOptional: isOptional)
		}
		if let variable, !traits.contains(.rw), !traits.contains(.copy) {
			// What a signature bound stays bound: `:=` on it is refused.
			scopeFacts[scopeFacts.count - 1].signatureBound.insert(variable.text)
		}
		let end = hasInvocantMarker ? parameterEnd : lexer.position
		let parameter = Parameter(
			kind: kind, type: type, variable: variable, mark: mark, isOptional: isOptional,
			defaultValue: defaultValue, traits: traits, constraints: constraints, isLiteral: isLiteral,
			typeCapture: typeCapture, sigilless: sigilless, subSignature: subSignature,
			subSignatureInBrackets: subSignatureInBrackets, anonymousSigil: anonymousSigil,
			codeSignature: codeSignature, range: SourceRange(start, end))
		return (parameter, hasInvocantMarker)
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
			if isNested {
				try declare(.variable(scope: signatureDeclarationScope ?? .my, variable: variable))
			} else {
				try declare(asInvocant ? .invocant(variable) : .parameter(variable))
			}
		} else if let sigilless {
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
		return try parseSignature(inBrackets: inBrackets)
	}

	/// Parses a signature written as a value where a term is expected; the
	/// cursor is on the colon in front of the parenthesis.
	@inline(never)
	mutating func parseSignatureTerm() throws -> TermResult {
		let start = lexer.position
		lexer.advance()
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
		let scope = openScope(.constraint)
		lexer.position = end
		closeScope()
		return WhereClause(expression: Expr(kind: .termName(name), range: SourceRange(start, end)), scope: scope)
	}

	/// True when a literal value that can stand for a parameter starts at
	/// the cursor: a number, with or without a sign directly in front of
	/// it, or a quoted string.
	func startsLiteralParameter() -> Bool {
		let next = lexer.peek()
		if CharacterClass.isDigit(next) || next == "'" || next == "\"" {
			return true
		}
		return (next == "-" || next == "+" || next == "\u{2212}") && CharacterClass.isDigit(lexer.peek(1))
	}

	/// Parses a literal value written in the place of a parameter; the cursor is on its first character.
	/// - Returns: The value, and the name of the type its kind of literal has.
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
		switch lexer.peek() {
		case "'":
			term = try parseSingleQuoted()
		case "\"":
			term = try parseDoubleQuoted()
		default:
			term = try parseNumberTerm()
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
	mutating func checkReadWrite(variable: Variable?, isOptional: Bool) throws {
		if let variable, variable.sigil == .array || variable.sigil == .hash {
			let sigil = variable.sigil.rawValue
			let name = variable.text
			let message = "For parameter '\(name)', '\(sigil)' sigil containers don't need 'is rw' to be writable\n"
				+ "Can only use 'is rw' on a scalar ('$' sigil) parameter, not '\(name)'"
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
					SyntaxError.Field("name", variable.map { .string($0.text) } ?? .undefined),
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
