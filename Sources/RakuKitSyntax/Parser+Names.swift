// Names that are walked package by package: `$MY::x`, `OUTER::OUTER::<$x>`,
// `CALLER::`, `::<$x>`, `$::($name)`, `Foo::($part)::x`.
//
// One reader takes all of them. It reads the parts in a loop, however many
// there are, and builds one flat node; nothing here calls itself for a
// further part, so a name of a hundred parts costs no more stack than a
// name of one.

extension Parser {
	/// True when two colons and an opening parenthesis stand at `index`:
	/// a part of a name that is given by an expression.
	func computedNamePartFollows(at index: Int) -> Bool {
		return lexer.scalar(at: index) == ":" && lexer.scalar(at: index + 1) == ":" && lexer.scalar(at: index + 2) == "("
	}

	/// Parses a name that is walked package by package. The cursor is
	/// where the name proper starts, past a sigil and a twigil: on its
	/// first word, or on the two colons of a name that starts at the
	/// place it is written in.
	///
	/// A part is a word or an expression in parentheses; two colons
	/// stand between the parts. After the last pair of colons a key may
	/// follow in angle brackets or braces, with or without a dot in front
	/// of it. A word that ends the name is the key when a sigil stands in
	/// front of the name, and when the name starts with a package of the
	/// language itself; otherwise it is the last package walked.
	/// - Parameters:
	///   - sigil: The sigil in front of the name, already read.
	///   - twigil: The twigil after it, already read.
	///   - start: Where the term starts.
	@inline(never)
	mutating func parseWalkedName(sigil: Sigil?, twigil: Twigil?, start: Int) throws -> TermResult {
		var steps: [NameStep] = []
		var endsInColons = false
		if lexer.peek() == ":" && lexer.peek(1) == ":" {
			lexer.advance(2)
			endsInColons = true
		}
		while true {
			if endsInColons && lexer.peek() == "(" {
				steps.append(.computed(try parseComputedNamePart()))
			} else if let wordEnd = lexer.identifierEnd(from: lexer.position) {
				var text = lexer.source.text(in: lexer.position..<wordEnd)
				var partEnd = wordEnd
				if lexer.scalar(at: wordEnd) == ":", let category = OperatorCategory(rawValue: text),
					let named = operatorRoutineName(category: category, colonAt: wordEnd)
				{
					// `CORE::infix:<+>`: the routine of an operator, by
					// the name a use of the operator looks for.
					text = named.name
					partEnd = named.end
				}
				steps.append(.name(text, SourceRange(lexer.position, partEnd)))
				lexer.position = partEnd
			} else {
				break
			}
			endsInColons = false
			guard lexer.peek() == ":" && lexer.peek(1) == ":" else {
				break
			}
			lexer.advance(2)
			endsInColons = true
		}
		var key: NameKey? = nil
		if endsInColons {
			key = try parseWalkedKey(sigil: sigil, twigil: twigil)
			if key == nil && sigil != nil {
				// A sigil, packages, and nothing they could hold.
				throw makeError(.confused(reason: "Confused"), at: lexer.position)
			}
		} else if case .name(let last, _)? = steps.last {
			if let sigil {
				steps.removeLast()
				key = .name(sigil.rawValue + (twigil?.rawValue ?? "") + last, isWritten: false)
			} else if steps.count > 1, case .name(let first, _) = steps[0], Parser.pseudoPackages.contains(first) {
				steps.removeLast()
				key = .name(last, isWritten: true)
			}
		}
		noteCallerSteps(steps)
		let range = SourceRange(start, lexer.position)
		let term = PseudoPackageTerm(
			sigil: sigil, twigil: twigil, steps: steps, key: key, namesPackage: endsInColons, range: range)
		return TermResult(expression: Expr(kind: .pseudoPackage(term), range: range), isItemTarget: sigil == .scalar)
	}

	/// Parses the expression in parentheses that gives a part of a name;
	/// the cursor is on the opening parenthesis and ends up just past the
	/// closing one.
	/// - Throws: An error when the parentheses hold nothing or more than
	///   one value: no name comes of that.
	@inline(never)
	mutating func parseComputedNamePart() throws -> Expr {
		let open = lexer.position
		let value = try parseParenthesizedTerm().expression
		guard case .parentheses(let statements) = value.kind, statements.count == 1,
			case .expression(let part) = statements[0].kind
		else {
			throw makeError(.adHoc(payload: "Cannot look up empty name"), at: open)
		}
		return part
	}

	/// Parses the key written after the last two colons of a walked
	/// name: one name or several in angle brackets, or an expression in
	/// braces, each with or without a dot in front. The cursor is just
	/// past the colons.
	///
	/// A key written out is known here, and behind a sigil the sigil and
	/// the twigil are put in front of it: `$::<x>` asks for `$x`.
	/// - Returns: The key, or nil (with the cursor unmoved) when no
	///   bracket follows: the name stands for the package itself.
	@inline(never)
	mutating func parseWalkedKey(sigil: Sigil?, twigil: Twigil?) throws -> NameKey? {
		var index = lexer.position
		if lexer.scalar(at: index) == "." && CharacterClass.isOne(lexer.scalar(at: index + 1), of: "{<") {
			index += 1
		}
		let prefix = sigil.map { $0.rawValue + (twigil?.rawValue ?? "") } ?? ""
		let opener = lexer.scalar(at: index)
		if opener == "<" && lexer.scalar(at: index + 1) != "<" {
			lexer.position = index
			let words = try scanAngleWords()
			if words.count == 1 {
				return .name(prefix + words[0], isWritten: false)
			}
			guard sigil == nil, !words.isEmpty else {
				throw notYetImplemented("Lookups of several names behind a sigil", at: index)
			}
			return .words(words)
		}
		if opener == "{" {
			let line = lexer.source.line(at: index)
			lexer.position = index + 1
			try lexer.skipWhitespace()
			let outerStopper = expressionStopper
			expressionStopper = nil
			let value = try parseExpression()
			expressionStopper = outerStopper
			try lexer.skipWhitespace()
			guard lexer.peek() == "}" else {
				throw makeError(.failGoal(dba: "subscript", goal: "'}'", lineReal: line), at: lexer.position)
			}
			lexer.advance()
			if case .string(let text) = value.kind {
				return .name(prefix + text, isWritten: false)
			}
			return .computed(value)
		}
		if opener == "«" || (opener == "<" && lexer.scalar(at: index + 1) == "<") {
			throw notYetImplemented("Lookups by words that interpolate", at: index)
		}
		return nil
	}

	/// Tells the routine or the method the cursor stands in that a name
	/// in it steps to the code that called it.
	@inline(never)
	mutating func noteCallerSteps(_ steps: [NameStep]) {
		guard !callerContextUses.isEmpty else {
			return
		}
		for step in steps {
			if case .name("CALLER", _) = step {
				callerContextUses[callerContextUses.count - 1] = true
				return
			}
		}
	}

	/// Builds the node for a variable whose name starts with a package of
	/// the language itself, as in `$MY::x` and `$*DYNAMIC::x`, from the
	/// variable as it was read; nil for every other variable.
	@inline(never)
	mutating func walkedVariable(_ variable: Variable) -> Expr? {
		guard isWalkedVariable(variable) else {
			return nil
		}
		var parts = Name.split(variable.name)
		guard let last = parts.popLast() else {
			return nil
		}
		let steps = parts.map { NameStep.name($0, variable.range) }
		noteCallerSteps(steps)
		let key = NameKey.name(variable.sigil.rawValue + (variable.twigil?.rawValue ?? "") + last, isWritten: false)
		let term = PseudoPackageTerm(
			sigil: variable.sigil, twigil: variable.twigil, steps: steps, key: key, range: variable.range)
		return Expr(kind: .pseudoPackage(term), range: variable.range)
	}

	/// Whether a variable that was read, with the cursor just past it,
	/// is the start of a walked name: its name starts with a package of
	/// the language itself, or a part given by an expression follows it.
	func startsWalkedName(_ variable: Variable) -> Bool {
		if variable.twigil == nil, variable.range.upperBound == lexer.position, computedNamePartFollows(at: lexer.position) {
			return true
		}
		return isWalkedVariable(variable)
	}

	/// Whether a variable written out in full is a walked name: its name
	/// starts with a package of the language itself, and it has no twigil
	/// or one that belongs to the name looked up (`*`, `?`).
	func isWalkedVariable(_ variable: Variable) -> Bool {
		guard variable.isQualified, Parser.pseudoPackages.contains(Name.split(variable.name).first ?? "") else {
			return false
		}
		switch variable.twigil {
		case nil, .dynamic?, .compileTime?:
			return true
		default:
			return false
		}
	}

	/// Whether a name written with words and colons, at the cursor, is
	/// read as a walked name: a part given by an expression follows it,
	/// or its first word is a package of the language itself. A call
	/// with parentheses, a type and a declared value keep the forms every
	/// other name has for them.
	/// - Parameters:
	///   - name: The words read so far.
	///   - nameEnd: The offset just past the last word.
	///   - endsName: No two colons follow the last word.
	@inline(never)
	mutating func isWalkedWordName(_ name: Name, nameEnd: Int, endsName: Bool) throws -> Bool {
		if computedNamePartFollows(at: nameEnd) {
			return true
		}
		guard let first = name.parts.first, Parser.pseudoPackages.contains(first) else {
			return false
		}
		if !endsName {
			return true
		}
		if try argumentListStart(after: nameEnd) != nil {
			return false
		}
		switch environment.classify(name) {
		case .type, .term:
			return false
		case .unknown, .routine, .label:
			return true
		}
	}

	/// Parses a term that starts with two colons and is no name of a
	/// type the program can see: a name looked up from the place it is
	/// written in. The cursor is on the first colon, at `start`.
	/// - Returns: The term, or nil (with the cursor unmoved) when what
	///   follows the colons starts no such name.
	@inline(never)
	mutating func parseRootName(start: Int) throws -> TermResult? {
		let after = lexer.scalar(at: start + 2)
		let startsPart = after == "(" || CharacterClass.isIdentifierStart(after)
		let startsKey = CharacterClass.isOne(after, of: "<{")
			|| (after == "." && !CharacterClass.isDigit(lexer.scalar(at: start + 3)))
		let standsAlone = CharacterClass.isWhitespace(after) || CharacterClass.isOne(after, of: ");,")
			|| start + 2 >= lexer.source.count
		guard startsPart || startsKey || standsAlone else {
			return nil
		}
		let walked = try parseWalkedName(sigil: nil, twigil: nil, start: start)
		if case .pseudoPackage(let term) = walked.expression.kind, term.key == nil, term.steps.count == 1,
			case .computed(let only) = term.steps[0], case .string(let text) = only.kind
		{
			// A name written out that a type visible here goes by: the
			// scopes are searched first when the code runs, and they
			// are known now. This is how a class declared with `my`, or
			// in the class around, is found by its short name.
			let parts = Name.split(text)
			let isPlain = !parts.isEmpty && parts.allSatisfy { part in
				guard let first = part.unicodeScalars.first, CharacterClass.isIdentifierStart(first) else {
					return false
				}
				return part.unicodeScalars.allSatisfy { CharacterClass.isWord($0) || $0 == "-" || $0 == "'" }
			}
			if isPlain, environment.classify(Name(parts: parts)) == .type {
				return TermResult(expression: Expr(kind: .typeName(Name(parts: parts)), range: term.range))
			}
		}
		return walked
	}

	/// Parses the variable of a declaration that is written with two
	/// colons after its sigil, as in `my $::<name>`; the cursor is on the
	/// sigil.
	///
	/// A name in angle brackets, or a quoted text in braces, is the name
	/// of the variable, whatever characters it holds: it is known here,
	/// so the declaration is one like any other. A name given by an
	/// expression in parentheses cannot be declared.
	/// - Returns: The variable, with the cursor past it, or nil (with the
	///   cursor unmoved) for any other form.
	@inline(never)
	mutating func parseRootDeclaredVariable(sigil: Sigil) throws -> Variable? {
		let start = lexer.position
		guard lexer.peek(1) == ":", lexer.peek(2) == ":" else {
			return nil
		}
		if lexer.peek(3) == "(" {
			throw indirectDeclarationError(at: start)
		}
		guard CharacterClass.isOne(lexer.peek(3), of: "<{") else {
			return nil
		}
		lexer.position = start + 3
		guard case .name(let name, _)? = try parseWalkedKey(sigil: nil, twigil: nil) else {
			throw notYetImplemented("Declarations of variables by a name that is not written out", at: start)
		}
		return Variable(sigil: sigil, name: name, range: SourceRange(start, lexer.position))
	}

	/// The error for a declared variable whose name is given by an
	/// expression.
	func indirectDeclarationError(at position: Int) -> SyntaxError {
		return makeError(
			.custom(
				typeName: "X::Syntax::Variable::IndirectDeclaration", fields: [],
				message: "Cannot declare a variable by indirect name (use a hash instead?)"),
			at: position)
	}
}
