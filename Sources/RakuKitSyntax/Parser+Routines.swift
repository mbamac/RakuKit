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
			var nameEnd = word.end
			if lexer.scalar(at: word.end) == ":" {
				// `a::b` is a name in a package and `infix:<+>` declares an
				// operator; `a:b<c>` is a plain name that happens to be long.
				guard let extended = nameExtensionEnd(from: word.end) else {
					let feature = lexer.scalar(at: word.end + 1) == ":" ? "Package-qualified routine names" : "Operator declarations"
					throw notYetImplemented(feature, at: lexer.position)
				}
				nameEnd = extended
			}
			let range = SourceRange(lexer.position, nameEnd)
			let routineName = Name(lexer.source.text(in: lexer.position..<nameEnd))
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
		let traits = try parseRoutineTraits(unsupported: "Traits on routines")
		guard lexer.peek() == "{" else {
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

		let declaration = RoutineDeclaration(
			scope: scope, multiplicity: multiplicity, name: name, nameRange: nameRange, signature: signature, body: body,
			traits: traits, usesCallerContext: usesCallerContext)
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .routine(declaration), range: range))
	}

	/// Parses the traits between the head of a routine or a method and its
	/// body, and the space after them; the cursor is where the first would start.
	///
	/// The traits of ``RoutineTraits`` are known, each written as `is` and
	/// its word without an argument.
	/// - Parameter feature: How the traits that are not handled are named in the diagnostic.
	/// - Returns: The traits that were written.
	mutating func parseRoutineTraits(unsupported feature: String) throws -> RoutineTraits {
		var traits: RoutineTraits = []
		while let word = lexer.peekIdentifier(), Parser.traitKeywords.contains(word.text), isKeywordEnd(at: word.end) {
			let traitStart = lexer.position
			var probe = lexer
			probe.position = word.end
			try probe.skipWhitespace()
			// An argument after the trait, as in `is export(:DEFAULT)`, is not handled.
			guard word.text == "is", let written = probe.peekIdentifier(),
				let known = RoutineTraits.words.first(where: { $0.word == written.text }),
				!CharacterClass.isOne(lexer.scalar(at: written.end), of: "(:<[")
			else {
				throw notYetImplemented(feature, at: traitStart)
			}
			if known.trait == .default && traits.contains(.default) {
				let worry = makeError(.adHoc(payload: "Duplicate 'is default' trait"), at: traitStart)
				worries.append(worry)
			}
			traits.insert(known.trait)
			lexer.position = written.end
			try lexer.skipWhitespace()
		}
		return traits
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
		if lexer.scalar(at: end) == ":" {
			throw notYetImplemented("Adverbs on the name of a package", at: end)
		}
		let name = Name(parts: parts)
		let nameRange = SourceRange(nameStart, end)
		lexer.position = end
		try lexer.skipWhitespace()
		if let word = lexer.peekIdentifier(), Parser.traitKeywords.contains(word.text), isKeywordEnd(at: word.end) {
			throw notYetImplemented("Traits on packages", at: lexer.position)
		}
		guard lexer.peek() == "{" else {
			if lexer.peek() == ";" {
				throw notYetImplemented("Packages that take the rest of the file", at: lexer.position)
			}
			throw makeError(.missing(what: "block"), at: end)
		}
		let packageScope = openScope(.package(name))
		let body = try parseBraces(scope: packageScope)
		closeScope()

		let declaration = PackageDeclaration(keyword: keyword, scope: scope, name: name, nameRange: nameRange, body: body)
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
	mutating func parseSignature(ofMethod: Bool = false, ofRole: Bool = false) throws -> Signature {
		let start = lexer.position
		let closing: Unicode.Scalar = ofRole ? "]" : ")"
		lexer.advance()
		var parameters: [Parameter] = []
		var invocant: Parameter? = nil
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
				throw notYetImplemented("Return types in signatures", at: lexer.position)
			}
			let isFirst = parameters.isEmpty && invocant == nil
			let (parameter, hasInvocantMarker) = try parseParameter(
				asInvocant: ofMethod && isFirst, allowsTypeCapture: ofRole)
			// The invocant counts for the order like any parameter: an
			// optional or named one refuses what follows it.
			try checkOrder(of: parameter, zone: &zone)
			if hasInvocantMarker {
				if misplacedMarker == nil && !ofMethod {
					misplacedMarker = invocantNotAllowed
				} else if misplacedMarker == nil && !isFirst {
					misplacedMarker = SyntaxError.Kind.custom(
						typeName: "X::Syntax::Signature::InvocantMarker", fields: [],
						message: "Can only use : as invocant marker in a signature after the first parameter")
				}
				if ofMethod && isFirst {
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
				throw notYetImplemented("Return types in signatures", at: lexer.position)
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
		return Signature(parameters: parameters, invocant: invocant, range: SourceRange(start, lexer.position))
	}

	/// The error for a colon after a parameter in a signature that does not belong to a method.
	var invocantNotAllowed: SyntaxError.Kind {
		return .custom(
			typeName: "X::Syntax::Signature::InvocantNotAllowed", fields: [],
			message: "Can only use the : invocant marker in the signature for a method")
	}

	/// True for a name that can stand in front of a variable as its type.
	func isTypeName(_ name: Name) -> Bool {
		if name.parts.count == 1 && NativeType(rawValue: name.parts[0]) != nil {
			return true
		}
		return environment.classify(name) == .type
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
		if lexer.scalar(at: end) == "(" {
			throw notYetImplemented("Coercion types", at: start)
		}
		guard isTypeName(name) else {
			throw makeError(.invalidParameterType(typename: lexer.source.text(in: start..<nameEnd)), at: start)
		}
		lexer.position = end
		try lexer.skipWhitespace()
		return TypeConstraint(
			name: name, arguments: arguments, definedness: definedness, range: SourceRange(start, end))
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
		} else {
			type = try parseTypeConstraint()
			if type != nil && lexer.matches("::") {
				throw notYetImplemented("Type captures after a type", at: lexer.position)
			}
		}

		var kind = ParameterKind.positional
		var names: [String] = []
		// Parentheses of the form `:name( … )` that still have to be closed.
		var openNames = 0
		// The variable names the argument itself, as in `:$y`.
		var variableGivesName = false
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
			if CharacterClass.isIdentifierStart(lexer.peek()) {
				throw notYetImplemented("Capture parameters with a name", at: lexer.position)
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
		case "\\":
			throw notYetImplemented("Parameters without a sigil", at: lexer.position)
		case "(", "[":
			throw notYetImplemented("Signatures nested in a parameter", at: lexer.position)
		default:
			break
		}

		let next = lexer.peek()
		var variable: Variable? = nil
		var constraints: [WhereClause] = []
		var isLiteral = false
		if Sigil(scalar: next) != nil {
			if let scanned = lexer.scanVariable() {
				try requireSupported(scanned, as: .parameter)
				variable = scanned
			} else {
				// A sigil alone is a parameter without a name.
				let after = lexer.peek(1)
				let endsThere = CharacterClass.isWhitespace(after) || CharacterClass.isOne(after, of: ",)]?!")
				if !endsThere || variableGivesName {
					throw notYetImplemented("Parameters of this form", at: lexer.position)
				}
				lexer.advance()
			}
		} else if kind == .capture {
			// The capture needs no variable.
		} else if kind != .positional {
			if openNames > 0 && CharacterClass.isIdentifierStart(next) {
				throw notYetImplemented("Parameters of this form", at: lexer.position)
			}
			throw makeError(.malformed(what: "parameter"), at: lexer.position)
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
				throw notYetImplemented("Traits on parameters", at: traitStart)
			}
			traits.append(trait)
			lexer.position = traitWord.end
		}

		// Conditions. The variable is declared before the first is read:
		// a condition may name the parameter it belongs to.
		var isDeclared = false
		var hasWhere = false
		while true {
			var probe = lexer
			try probe.skipWhitespace()
			guard let word = probe.peekIdentifier(), word.text == "where", isKeywordEnd(at: word.end) else {
				break
			}
			if let variable, !isDeclared {
				try declare(.parameter(variable))
				isDeclared = true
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
		if let variable {
			if !isDeclared {
				try declare(asInvocant && hasInvocantMarker ? .invocant(variable) : .parameter(variable))
			} else if asInvocant && hasInvocantMarker {
				// The variable went to the environment as a parameter
				// before the colon could be seen.
				throw notYetImplemented("Conditions on the invocant", at: start)
			}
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
		let end = hasInvocantMarker ? parameterEnd : lexer.position
		let parameter = Parameter(
			kind: kind, type: type, variable: variable, mark: mark, isOptional: isOptional,
			defaultValue: defaultValue, traits: traits, constraints: constraints, isLiteral: isLiteral,
			typeCapture: typeCapture, range: SourceRange(start, end))
		return (parameter, hasInvocantMarker)
	}

	/// True when a literal value that can stand for a parameter starts at
	/// the cursor: a number, with or without a sign directly in front of
	/// it, or a quoted string.
	func startsLiteralParameter() -> Bool {
		let next = lexer.peek()
		if CharacterClass.isDigit(next) || next == "'" || next == "\"" {
			return true
		}
		return (next == "-" || next == "+") && CharacterClass.isDigit(lexer.peek(1))
	}

	/// Parses a literal value written in the place of a parameter; the cursor is on its first character.
	/// - Returns: The value, and the name of the type its kind of literal has.
	mutating func parseLiteralParameter() throws -> (expression: Expr, typeName: String) {
		let start = lexer.position
		let sign = lexer.peek()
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

	/// Hands a `BEGIN` construct to the compilation environment, which runs
	/// it before the parser reads on, and stores the answer in the node.
	/// Any other statement prefix runs when the program does.
	func runAtCompileTime(_ prefix: inout StatementPrefix, range: SourceRange) throws {
		if prefix.keyword == .begin {
			prefix.compileTimeValue = try environment.evaluateAtCompileTime(prefix, range: range)
		}
	}
}
