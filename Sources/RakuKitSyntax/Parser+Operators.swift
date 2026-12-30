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
			let words = try operatorWords(colonAt: word.end)
		else {
			return nil
		}
		let written = try operatorParts(category, words)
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
			entry = .circumfix(written.symbol, written.closing ?? "")
		case .postcircumfix:
			entry = .postcircumfix(written.symbol, written.closing ?? "")
		}
		let name = OperatorEntry.routineName(category: category, symbol: written.symbol, closing: written.closing)
		if category == .infix && written.symbol == ";" {
			// The semicolon between statements is no operator and does
			// not become one: the routine is one like any other, reached
			// by its name alone.
			return DeclaredOperator(name: name, end: written.end, category: category, symbol: written.symbol, isNew: false)
		}
		let isNew = operators.entry(category, written.symbol) == nil
		if isNew {
			operators.add(entry)
		} else if var respelled = operators.entry(category, written.symbol), respelled.aliasOf != nil {
			// Another spelling of a standard operator (`×` for `*`) gets
			// a routine of its own: from here on it is an operator by
			// itself that binds as before, and the standard spelling
			// stays what it was.
			respelled.aliasOf = nil
			operators.add(respelled)
		}
		if sharesOperatorSpellings {
			operators.markDeclaredInProgram(category, canonicalSymbol: written.symbol)
		} else {
			operators.markDeclaredInProgram(category, symbol: written.symbol)
		}
		if category == .term {
			declaresSymbolTerms = true
		}
		if category == .postcircumfix {
			declaresPostcircumfixes = true
		}
		if category == .circumfix {
			declaresCircumfixes = true
		}
		if let known = operators.entry(category, written.symbol) {
			environment.operatorDeclared(known)
		}
		return DeclaredOperator(name: name, end: written.end, category: category, symbol: written.symbol, isNew: isNew)
	}

	/// Reads the colon and the bracketed symbol that follow the word of a
	/// category, written out or as an expression whose value is known
	/// while the program is read; nothing is consumed.
	/// - Parameter colonAt: The offset just past the word.
	/// - Returns: The words of the symbol, or nil when no symbol in brackets stands there.
	mutating func operatorWords(colonAt: Int) throws -> OperatorWords? {
		if let written = writtenOperatorWords(colonAt: colonAt) {
			return written
		}
		return try computedOperatorWords(colonAt: colonAt)
	}

	/// Reads the symbol of an operator that is not simply written out: an
	/// expression in square brackets, as in `infix:[$sym]` and
	/// `prefix:["\x[2213]"]`, or words that interpolate, as in
	/// `circumfix:«$both»` and `circumfix:<< {sym} >>`. Nothing is consumed.
	///
	/// A quoted text, whatever stands for characters in it, is known here.
	/// Any other expression is asked of the compilation environment, which
	/// knows the constants and runs code while the program is read.
	/// - Parameter colonAt: The offset just past the word of the category.
	/// - Returns: The words of the symbol, or nil when neither kind of
	///   bracket follows the colon.
	@inline(never)
	mutating func computedOperatorWords(colonAt: Int) throws -> OperatorWords? {
		guard lexer.scalar(at: colonAt) == ":" else {
			return nil
		}
		return try computedBracketWords(open: colonAt + 1, inVariableName: false)
	}

	/// Reads the words an expression in brackets stands for while the
	/// program is read, as ``computedOperatorWords(colonAt:)`` does, from
	/// the opening bracket on. Nothing is consumed.
	/// - Parameters:
	///   - open: The offset where the opening bracket would stand.
	///   - inVariableName: The brackets give the value of a pair that is
	///     part of the name of a variable, as in `$x:key('a', 'b')`:
	///     parentheses are read like square brackets, and a number
	///     written out is the word it is written as.
	@inline(never)
	mutating func computedBracketWords(open: Int, inVariableName: Bool) throws -> OperatorWords? {
		let opener = lexer.scalar(at: open)
		let isBracket = opener == "[" || (inVariableName && opener == "(")
		guard isBracket || opener == "«" || (opener == "<" && lexer.scalar(at: open + 1) == "<") else {
			return nil
		}
		let resume = lexer.position
		let outerMark = statementEndMark
		lexer.position = open
		let value: Expr
		if isBracket {
			let line = lexer.source.line(at: open)
			let closer: Unicode.Scalar = opener == "[" ? "]" : ")"
			lexer.advance()
			try lexer.skipWhitespace()
			let outerStopper = expressionStopper
			expressionStopper = nil
			value = try parseExpression()
			expressionStopper = outerStopper
			try lexer.skipWhitespace()
			guard lexer.peek() == closer else {
				throw makeError(.failGoal(dba: "colon pair", goal: "'\(closer)'", lineReal: line), at: lexer.position)
			}
			lexer.advance()
		} else {
			value = try parseInterpolatingWords().expression
		}
		let end = lexer.position
		lexer.position = resume
		statementEndMark = outerMark
		if let text = Parser.writtenText(of: value) {
			return OperatorWords(words: Parser.words(of: text), end: end)
		}
		if inVariableName, let words = writtenNameWords(of: value) {
			return OperatorWords(words: words, end: end)
		}
		let shown = lexer.source.text(in: value.range.lowerBound..<value.range.upperBound)
		if let parts = Parser.interpolatedWordParts(of: value) {
			if let words = try computedWords(of: parts) {
				return OperatorWords(words: words, end: end)
			}
			throw makeError(
				.custom(
					typeName: "X::Syntax::Extension::TooComplex",
					fields: [SyntaxError.Field("name", .string(shown))],
					message: "Colon pair value '\(shown)' too complex to use in name"),
				at: end)
		}
		guard Parser.mayBeKnownEarly(value),
			let text = try environment.compileTimeText(of: value, range: value.range)
		else {
			throw makeError(
				.custom(
					typeName: "X::Syntax::Extension::TooComplex",
					fields: [SyntaxError.Field("name", .string(shown))],
					message: "Colon pair value '\(shown)' too complex to use in name"),
				at: end)
		}
		return OperatorWords(words: Parser.words(of: text), end: end)
	}

	/// The words of a value in the name of a variable that is written out
	/// as numbers, or as numbers and quoted texts with commas between
	/// them: each number is the word it is written as. Nil for anything
	/// else.
	func writtenNameWords(of value: Expr) -> [String]? {
		var members = [value]
		if case .listInfix(let reference, let listed) = value.kind, reference.symbol == "," {
			members = listed
		}
		var words: [String] = []
		for member in members {
			switch member.kind {
			case .string(let text):
				words += Parser.words(of: text)
			case .integer:
				let written = lexer.source.text(in: member.range.lowerBound..<member.range.upperBound)
				guard written.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }) else {
					return nil
				}
				words.append(written)
			default:
				return nil
			}
		}
		return words
	}

	/// Reads the pairs written directly after the name of a variable, as
	/// in `$today:foo<a b>:bar`: they are part of the name. The cursor is
	/// just past the name and moves past the pairs.
	///
	/// A pair is a colon and a word, with or without a value in `<…>`,
	/// `«…»`, `[…]` or `(…)`. The value is known while the program is
	/// read, and however it is written the name holds its words in
	/// `<…>` with one space between them, so every spelling of the same
	/// words names the same variable. Pairs written after space, and
	/// pairs after anything that is not the name itself, are no part of
	/// it.
	@inline(never)
	mutating func takeNamePairs(of variable: inout Variable) throws {
		guard lexer.position == variable.range.upperBound, lexer.peek() == ":",
			CharacterClass.isIdentifierStart(lexer.peek(1)),
			variable.twigil == nil || variable.twigil == .dynamic,
			CharacterClass.isIdentifierStart(variable.name.unicodeScalars.first ?? " ")
		else {
			return
		}
		var name = variable.name
		var index = lexer.position
		while lexer.scalar(at: index) == ":", let wordEnd = lexer.identifierEnd(from: index + 1) {
			name += ":" + lexer.source.text(in: (index + 1)..<wordEnd)
			index = wordEnd
			var value = bracketedOperatorWords(open: index)
			if value == nil {
				value = try computedBracketWords(open: index, inVariableName: true)
			}
			if let value {
				name += "<" + value.words.joined(separator: " ") + ">"
				index = value.end
			}
		}
		lexer.position = index
		variable.name = name
		variable.range = SourceRange(variable.range.lowerBound, index)
	}

	/// A part of a list of words that interpolates.
	enum InterpolatedWordPart {
		/// A word written out.
		case word(String)
		/// Text that is cut into words once its value is known.
		case split(Expr)
		/// A value that is one word whatever its text.
		case whole(Expr)
	}

	/// The parts of a list of words that is put together when the program
	/// runs, in source order; nil for any other expression.
	///
	/// The tree of such a list is a call of the routine that gathers the
	/// words. Its parts are taken apart here so that each can be asked of
	/// the compilation environment as the plain text it is, which the
	/// environment knows without running anything when the text is made
	/// of constants.
	static func interpolatedWordParts(of value: Expr) -> [InterpolatedWordPart]? {
		guard case .call(let call) = value.kind, call.name.text == quoteWordsRoutine else {
			return nil
		}
		var parts: [InterpolatedWordPart] = []
		// The first argument only says whether the words become values.
		for argument in call.arguments.arguments.dropFirst() {
			guard case .positional(let item) = argument else {
				return nil
			}
			switch item.kind {
			case .string(let word):
				parts.append(.word(word))
			case .call(let inner) where inner.name.text == quoteSplitRoutine:
				guard inner.arguments.arguments.count == 1, case .positional(let text) = inner.arguments.arguments[0] else {
					return nil
				}
				parts.append(.split(text))
			default:
				parts.append(.whole(item))
			}
		}
		return parts
	}

	/// The words the parts of an interpolating list of words stand for,
	/// or nil when the text of one of them is not known while the program
	/// is read.
	/// The text of an expression that is nothing but a constant this
	/// text declared with a number or a quoted text written out, alone or
	/// as the only part of a text that interpolates: what the constant
	/// was written with, known without running anything. Nil for every
	/// other expression. The last declaration of the name counts.
	func writtenConstantText(of expression: Expr) -> String? {
		var named = expression
		if case .interpolated(let segments) = expression.kind, segments.count == 1, case .expression(let only) = segments[0] {
			named = only
		}
		let value: Expr?
		switch named.kind {
		case .variable(let variable):
			value = constantInitializers[variable.text]
		case .termName(let name):
			value = constantInitializers[name.text]
		default:
			value = nil
		}
		guard let value else {
			return nil
		}
		switch value.kind {
		case .string(let text):
			return text
		case .integer(let literal) where literal.radix == 10:
			return literal.digits.filter { $0 != "_" }
		default:
			return nil
		}
	}

	@inline(never)
	func computedWords(of parts: [InterpolatedWordPart]) throws -> [String]? {
		var words: [String] = []
		for part in parts {
			switch part {
			case .word(let word):
				words.append(word)
			case .split(let expression):
				if let text = writtenConstantText(of: expression) {
					words += Parser.words(of: text)
					continue
				}
				guard let text = try environment.compileTimeText(of: expression, range: expression.range) else {
					return nil
				}
				words += Parser.words(of: text)
			case .whole(let expression):
				if let text = writtenConstantText(of: expression) {
					words.append(text)
					continue
				}
				guard Parser.mayBeKnownEarly(expression),
					let text = try environment.compileTimeText(of: expression, range: expression.range)
				else {
					return nil
				}
				words.append(text)
			}
		}
		return words
	}

	/// Reads the symbol that turns a variable such as `&infix` into the
	/// name of the routine behind an operator when the symbol is not
	/// simply written out, as in `&infix:[$sym]`; the cursor is just past
	/// the variable and is not moved.
	/// - Returns: The name of the routine and the offset just past the
	///   closing bracket, or nil when no such symbol follows.
	@inline(never)
	mutating func computedOperatorRoutineName(after variable: Variable) throws -> (name: String, end: Int)? {
		guard variable.sigil == .code, variable.twigil == nil, let category = OperatorCategory(rawValue: variable.name),
			let words = try computedOperatorWords(colonAt: variable.range.upperBound),
			let written = operatorSymbol(category: category, from: words)
		else {
			return nil
		}
		let name = OperatorEntry.routineName(category: category, symbol: written.symbol, closing: written.closing)
		return (name, written.end)
	}

	/// The text of an expression that is quoted text written out: one
	/// text, a list of words, or texts with commas between them, which
	/// stand for their words in order.
	static func writtenText(of value: Expr) -> String? {
		switch value.kind {
		case .string(let text):
			return text
		case .wordList(let list) where list.number == nil:
			return list.words.joined(separator: " ")
		case .listInfix(let reference, let members) where reference.symbol == ",":
			var texts: [String] = []
			for member in members {
				guard case .string(let text) = member.kind else {
					return nil
				}
				texts.append(text)
			}
			return texts.joined(separator: " ")
		default:
			return nil
		}
	}

	/// False for an expression whose value is code or a pattern: no text
	/// that could name an operator comes of it, whenever it is computed.
	static func mayBeKnownEarly(_ value: Expr) -> Bool {
		switch value.kind {
		case .regex, .match, .block, .arrowBlock, .routine, .hashComposer, .objectHashComposer, .integer, .decimal,
			.floating, .typeName:
			return false
		default:
			return true
		}
	}

	/// Checks the words of the symbol of an operator that is being
	/// declared against what its category takes: two for an operator
	/// with an opening and a closing part, one for any other.
	/// - Returns: The symbol the table knows the operator by, with
	///   another spelling of a standard operator replaced by the standard
	///   one, and the closing part.
	func operatorParts(
		_ category: OperatorCategory, _ written: OperatorWords
	) throws -> (symbol: String, closing: String?, end: Int) {
		let needs = category == .circumfix || category == .postcircumfix ? 2 : 1
		let fields = [
			SyntaxError.Field("category", .string(category.rawValue)), SyntaxError.Field("needs", .integer(needs)),
		]
		if written.words.isEmpty {
			throw makeError(
				.custom(typeName: "X::Syntax::Extension::Null", fields: [], message: "Null operator is not allowed"),
				at: written.end)
		}
		if written.words.count < needs {
			throw makeError(
				.custom(
					typeName: "X::Syntax::AddCategorical::TooFewParts", fields: fields,
					message: "Not enough symbols provided for categorical of type \(category.rawValue); needs \(needs)"),
				at: written.end)
		}
		if written.words.count > needs {
			throw makeError(
				.custom(
					typeName: "X::Syntax::AddCategorical::TooManyParts", fields: fields,
					message: "Too many symbols provided for categorical of type \(category.rawValue); needs only \(needs)"),
				at: written.end)
		}
		// The symbol stays as written: a routine for another spelling of a
		// standard operator is behind that spelling alone.
		let symbol = written.words[0]
		if let hint = Parser.specialForms[OperatorEntry.routineName(category: category, symbol: symbol, closing: nil)] {
			let fields = [
				SyntaxError.Field("category", .string(category.rawValue)), SyntaxError.Field("opname", .string(symbol)),
				SyntaxError.Field("hint", .string(hint)),
			]
			let message = "Cannot override \(category.rawValue) operator '\(symbol)', as it is a special form "
				+ "handled directly by the compiler" + (hint.isEmpty ? "" : "\n" + hint)
			throw makeError(
				.custom(typeName: "X::Syntax::Extension::SpecialForm", fields: fields, message: message), at: written.end)
		}
		return (symbol, needs == 2 ? written.words[1] : nil, written.end)
	}

	/// The operators no routine can stand behind, by the name such a
	/// routine would have, each with what the error suggests instead.
	static let specialForms: [String: String] = [
		"infix:<=>": "", "infix:<:=>": "", "infix:<::=>": "",
		"infix:<~~>": "(consider implementing an ACCEPTS method)", "prefix:<|>": "",
	]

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
		// Delimiters need code that takes what stands between them: a
		// variable under their name makes them no part of the grammar.
		let category = OperatorCategory(rawValue: variable.name)
		if addsOperator && category != .circumfix && category != .postcircumfix {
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

	/// Parses one trait that says how a routine binds its operands, and
	/// the space after it: `is tighter`, `is looser` and `is equiv` with
	/// the operator they compare with, and `is assoc<…>`. The cursor is on
	/// the `is` of the trait and stays there when the trait is not handled.
	///
	/// Only an operator the declaration added changes; a routine for an
	/// operator that existed leaves it as it was, and a routine that is
	/// no operator has no place in the table at all.
	/// - Parameters:
	///   - trait: The word after `is`, one of ``operatorTraitWords``.
	///   - traitStart: Where the `is` of the trait starts.
	///   - declared: The operator the routine is, or nil.
	/// - Returns: Whether the trait was read, and the associativity it
	///   gives the routine itself, as `is assoc` and `is equiv` of an
	///   infix operator do; nil when it gives none.
	@inline(never)
	mutating func parseOperatorTrait(
		_ trait: IdentifierToken, traitStart: Int, of declared: DeclaredOperator?
	) throws -> (handled: Bool, associativity: Associativity?) {
		var written: Associativity? = nil
		var entry = declared.flatMap { operators.entry($0.category, $0.symbol) }
		var probe = lexer
		probe.position = trait.end
		if trait.text == "assoc" {
			guard let scanned = Parser.scanAssociativity(&probe) else {
				return (false, nil)
			}
			guard let associativity = scanned.value else {
				let name = "&" + (declared?.name ?? "")
				let reason = "Unknown associativity '\(scanned.word)'"
				throw makeError(
					.custom(
						typeName: "X::Comp::Trait::Invalid",
						fields: [
							SyntaxError.Field("type", .string("is")), SyntaxError.Field("subtype", .string("assoc")),
							SyntaxError.Field("declaring", .string("sub")), SyntaxError.Field("name", .string(name)),
							SyntaxError.Field("reason", .string(reason)),
						],
						message: "Cannot use 'is assoc' on sub '\(name)' because:\n    \(reason)"),
					at: traitStart)
			}
			if declared == nil {
				// A routine that is no operator has no place among them,
				// but what applies it to a list asks it how to group.
				written = associativity
			} else if entry?.category == .infix {
				entry?.associativity = associativity
				written = associativity
			}
		} else {
			var named = try scanOperatorArgument(&probe, category: declared?.category)
			if named == nil, let computed = try computedOperatorArgument(after: trait.end) {
				named = computed.entry
				probe.position = computed.end
			}
			guard let other = named else {
				if let refusal = bindingArgumentRefusal(trait, of: declared, traitStart: traitStart) {
					throw refusal
				}
				return (false, nil)
			}
			switch trait.text {
			case "tighter":
				entry?.precedence = other.precedence.tighter
			case "looser":
				entry?.precedence = other.precedence.looser
			default:
				// The level alone: how the routine groups its operands
				// stays its own.
				entry?.precedence = other.precedence
			}
			// Whether the result is a truth value, and whether it is of
			// another type than the operands, goes with the level.
			let inherited = other.traits.intersection([.iffy, .diffy])
			if let own = entry?.traits {
				entry?.traits = own.subtracting([.iffy, .diffy]).union(inherited)
			}
		}
		if declared != nil, let entry {
			operators.add(entry)
		}
		lexer.position = probe.position
		try lexer.skipWhitespace()
		return (true, written)
	}

	/// Reads the operator a trait names as a routine whose symbol is not
	/// simply written out, as in `is tighter(&infix:[$sym])` and
	/// `is equiv(&infix:«$sym»)`; nothing is consumed.
	/// - Parameter position: The offset just past the word of the trait, where the parenthesis stands.
	/// - Returns: The operator and the offset just past the closing
	///   parenthesis, or nil for an argument of any other form and for a
	///   symbol the table does not have.
	@inline(never)
	mutating func computedOperatorArgument(after position: Int) throws -> (entry: OperatorEntry, end: Int)? {
		guard lexer.scalar(at: position) == "(" else {
			return nil
		}
		var index = position + 1
		while CharacterClass.isWhitespace(lexer.scalar(at: index)) {
			index += 1
		}
		guard lexer.scalar(at: index) == "&", let wordEnd = lexer.identifierEnd(from: index + 1),
			let category = OperatorCategory(rawValue: lexer.source.text(in: (index + 1)..<wordEnd)),
			let words = try computedOperatorWords(colonAt: wordEnd),
			let written = operatorSymbol(category: category, from: words),
			let entry = operators.entry(category, written.symbol)
		else {
			return nil
		}
		index = written.end
		while CharacterClass.isWhitespace(lexer.scalar(at: index)) {
			index += 1
		}
		guard lexer.scalar(at: index) == ")" else {
			return nil
		}
		return (entry, index + 1)
	}

	/// The error for `is tighter`, `is looser` or `is equiv` whose argument
	/// names no operator, for the forms that can be told from the text:
	/// no argument at all, a symbol alone on a routine that is no
	/// operator, and a routine in parentheses that is no operator.
	/// - Parameter trait: The word after `is`; the argument would follow it directly.
	/// - Returns: The error, or nil for an argument of any other form.
	@inline(never)
	func bindingArgumentRefusal(_ trait: IdentifierToken, of declared: DeclaredOperator?, traitStart: Int) -> SyntaxError? {
		let next = lexer.scalar(at: trait.end)
		if declared == nil && (next == "<" || next == "«") {
			// The class is that of an error a routine raises with a text
			// alone, which is what applying the trait does.
			let message = "Operator given to 'is \(trait.text)' does not appear to be an operator"
			return makeError(
				.custom(typeName: "X::AdHoc", fields: [SyntaxError.Field("payload", .string(message))], message: message),
				at: traitStart)
		}
		if next == "(" {
			var index = trait.end + 1
			while CharacterClass.isWhitespace(lexer.scalar(at: index)) {
				index += 1
			}
			var digits = index
			while CharacterClass.isOne(lexer.scalar(at: digits), of: "0123456789") {
				digits += 1
			}
			if digits > index {
				// A whole number where a routine has to stand.
				var close = digits
				while CharacterClass.isWhitespace(lexer.scalar(at: close)) {
					close += 1
				}
				guard lexer.scalar(at: close) == ")" else {
					return nil
				}
				let number = lexer.source.text(in: index..<digits)
				return invalidBindingTrait(trait, of: declared, got: "Int (\(number))", traitStart: traitStart)
			}
			guard lexer.scalar(at: index) == "&", let nameEnd = lexer.identifierEnd(from: index + 1),
				lexer.scalar(at: nameEnd) != ":"
			else {
				return nil
			}
			let wanted = trait.text == "equiv" ? "equivalent to" : "\(trait.text) for"
			let message = "No precedence found to be \(wanted)"
			return makeError(
				.custom(typeName: "X::AdHoc", fields: [SyntaxError.Field("payload", .string(message))], message: message),
				at: traitStart)
		}
		guard !CharacterClass.isOne(next, of: "<«[") else {
			return nil
		}
		return invalidBindingTrait(trait, of: declared, got: "Bool (Bool::True)", traitStart: traitStart)
	}

	/// The error for `is tighter`, `is looser` or `is equiv` given a value
	/// that is no routine.
	/// - Parameter got: The type of the value and, in parentheses, the value as it is shown.
	@inline(never)
	func invalidBindingTrait(
		_ trait: IdentifierToken, of declared: DeclaredOperator?, got: String, traitStart: Int
	) -> SyntaxError {
		let name = "&" + (declared?.name ?? "")
		let reason = "Type check failed in binding to parameter '&\(trait.text)'; "
			+ "expected Callable but got \(got)"
		return makeError(
			.custom(
				typeName: "X::Comp::Trait::Invalid",
				fields: [
					SyntaxError.Field("type", .string("is")), SyntaxError.Field("subtype", .string(trait.text)),
					SyntaxError.Field("declaring", .string("sub")), SyntaxError.Field("name", .string(name)),
					SyntaxError.Field("reason", .string(reason)),
				],
				message: "Cannot use 'is \(trait.text)' on sub '\(name)' because:\n    \(reason)"),
			at: traitStart)
	}

	/// Reads the argument of `is assoc`: a word in angle brackets, or as a
	/// string in parentheses.
	/// - Parameter probe: A cursor just past the word `assoc`; it ends up past the argument.
	/// - Returns: The word and the associativity it names, which is nil
	///   for a word that names none; nil for an argument of any other form.
	static func scanAssociativity(_ probe: inout Lexer) -> (word: String, value: Associativity?)? {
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
		guard let word = probe.scanIdentifier() else {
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
		let associativity = Associativity(rawValue: word)
		return (word, associativity == .unary ? nil : associativity)
	}

	/// Reads the operator a trait names: as a routine in parentheses
	/// (`(&infix:<+>)`, `(&[+])`), or by its symbol alone, in angle
	/// brackets or as a quoted text in parentheses (`<+>`, `('+')`). A
	/// symbol alone names an operator of the category of the operator
	/// being declared.
	/// - Parameters:
	///   - probe: A cursor just past the word of the trait; it ends up past the argument.
	///   - category: The category of the operator being declared; nil
	///     for a routine that is no operator, which can only name a routine.
	/// - Returns: The operator, or nil for an argument of any other form.
	/// - Throws: An error when the symbol names no operator.
	func scanOperatorArgument(_ probe: inout Lexer, category: OperatorCategory?) throws -> OperatorEntry? {
		if probe.peek() == "<" || probe.peek() == "«" {
			guard let category, let written = bracketedOperatorWords(open: probe.position),
				let symbol = operatorSymbol(category: category, from: written)
			else {
				return nil
			}
			probe.position = written.end
			return try operatorNamed(symbol.symbol, in: category, at: probe.position)
		}
		guard probe.peek() == "(" else {
			return nil
		}
		probe.advance()
		try probe.skipWhitespace()
		if probe.peek() == "'" || probe.peek() == "\"" {
			let quote = probe.peek()
			let textStart = probe.position + 1
			var index = textStart
			while index < lexer.source.count && lexer.scalar(at: index) != quote && lexer.scalar(at: index) != "\\" {
				index += 1
			}
			guard let category, lexer.scalar(at: index) == quote else {
				return nil
			}
			probe.position = index + 1
			try probe.skipWhitespace()
			guard probe.peek() == ")" else {
				return nil
			}
			probe.advance()
			return try operatorNamed(lexer.source.text(in: textStart..<index), in: category, at: probe.position)
		}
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

	/// Makes an operator declared as a constant bind like the operator
	/// whose routine the constant holds, as in
	/// `constant &infix:<plus> = &infix:<+>`, when both are of one
	/// category. Any other value leaves the operator as it was declared.
	/// - Parameters:
	///   - name: The name of the constant without its sigil; nothing
	///     happens unless it is the name of the routine of an operator.
	///   - initializer: What the constant is given.
	@inline(never)
	mutating func aliasOperator(named name: String, to initializer: Initializer) {
		let value: Expr
		switch initializer {
		case .assign(let written), .bind(let written):
			value = written
		}
		guard case .variable(let source) = value.kind, source.sigil == .code,
			let alias = OperatorEntry.parts(ofRoutineNamed: name),
			let original = OperatorEntry.parts(ofRoutineNamed: source.name), alias.category == original.category,
			var entry = operators.entry(alias.category, alias.symbol), entry.role == .ordinary, entry.aliasOf == nil,
			let other = operators.entry(original.category, original.symbol), other.role == .ordinary
		else {
			return
		}
		entry.precedence = other.precedence
		entry.associativity = other.associativity
		entry.traits = other.traits
		operators.add(entry)
		environment.operatorDeclared(entry)
	}

	/// The operator of a category with the given symbol, for a trait that
	/// names it by the symbol alone.
	func operatorNamed(_ symbol: String, in category: OperatorCategory, at position: Int) throws -> OperatorEntry {
		if let entry = operators.entry(category, symbol) {
			return entry
		}
		let name = "&" + OperatorEntry.routineName(category: category, symbol: symbol, closing: nil)
		throw makeError(
			.custom(
				typeName: "X::NoSuchSymbol", fields: [SyntaxError.Field("symbol", .string(name))],
				message: "No such symbol '\(name)'"),
			at: position)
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
		if let known = operators.entry(.term, written.symbol) {
			environment.operatorDeclared(known)
		}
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

	/// Reads a `require` statement; the cursor is on the keyword.
	///
	/// The module is named by words (`require Some::Module`) or by an
	/// expression in parentheses after two colons (`require ::($name)`).
	/// A list of words in angle brackets may follow: the names to take
	/// from the module. Nothing is loaded while the text is read; the
	/// environment is told of the statement at once, so that it knows
	/// the names the text after it may use.
	/// - Returns: The statement, with the cursor past it; nil (with the
	///   cursor unmoved) for a module given by a file or a variable and
	///   for anything else after the module, which are not read.
	@inline(never)
	mutating func parseRequire(start: Int, keywordEnd: Int) throws -> Statement? {
		let saved = lexer.position
		var probe = lexer
		probe.position = keywordEnd
		try probe.skipWhitespace()
		let targetStart = probe.position
		guard computedNamePartFollows(at: targetStart) || CharacterClass.isIdentifierStart(lexer.scalar(at: targetStart))
		else {
			return nil
		}
		lexer.position = targetStart
		var statement: UseStatement
		if computedNamePartFollows(at: targetStart) {
			lexer.advance(2)
			let name = try parseComputedNamePart()
			statement = UseStatement(
				keyword: .require, target: .module(Name(parts: [])), targetRange: SourceRange(targetStart, lexer.position))
			statement.computedName = name
		} else if let (name, end) = peekQualifiedName() {
			lexer.position = end
			let adverbs = try parseNameAdverbs()
			statement = UseStatement(
				keyword: .require, target: .module(name), targetRange: SourceRange(targetStart, end), adverbs: adverbs)
		} else {
			lexer.position = saved
			return nil
		}
		probe = lexer
		try probe.skipWhitespace()
		if probe.peek() == "<" && probe.peek(1) != "<" {
			lexer.position = probe.position
			statement.arguments = try parseWordList().expression
			probe = lexer
			try probe.skipWhitespace()
		}
		// The statement ends there, or a modifier follows (`require Foo if $x`).
		var endsThere = probe.isAtEnd || probe.peek() == ";" || Parser.isClosingBracket(probe.peek())
		if !endsThere, let word = probe.peekIdentifier(), Parser.statementModifiers.contains(word.text),
			isKeywordEnd(at: word.end)
		{
			endsThere = true
		}
		guard endsThere else {
			lexer.position = saved
			return nil
		}
		try environment.use(statement)
		return Statement(kind: .use(statement), range: SourceRange(start, lexer.position))
	}

	/// Parses delimiters a program has declared around an expression
	/// where the opening one starts like something else a term can start
	/// with: a word, a sigil, a quote, a digit. The cursor is where a term
	/// is expected.
	///
	/// A sigil with a name directly after it stays a variable: the
	/// delimiter is taken only when what follows could not go on a variable.
	/// - Returns: The call, or nil (with the cursor unmoved) when no such delimiter stands there.
	@inline(never)
	mutating func parseEarlyCircumfix() throws -> TermResult? {
		let start = lexer.position
		// The brackets of the language are read where they always are.
		guard !CharacterClass.isOne(lexer.peek(), of: "([{<"),
			let match = operators.longestMatch(.circumfix, in: lexer.scalars, at: start),
			match.entry.isDeclaredInProgram
		else {
			return nil
		}
		let after = lexer.scalar(at: start + match.length)
		if match.length == 1, Sigil(scalar: lexer.peek()) != nil,
			CharacterClass.isIdentifierStart(after) || CharacterClass.isOne(after, of: "*?!.^:=~$@%&([{<")
		{
			return nil
		}
		return try parseDeclaredCircumfix()
	}

	/// Parses delimiters a program has declared after an operand, as in
	/// `$x⌊1⌋` after `sub postcircumfix:<⌊ ⌋>`; the cursor is at `start`,
	/// where the opening one would stand.
	///
	/// The routine behind the delimiters is called with two arguments:
	/// the operand and the list of what stands between the delimiters.
	/// - Returns: The call as a postfix operation, or nil (with the cursor
	///   unmoved) when no declared opening delimiter stands there.
	@inline(never)
	mutating func parseDeclaredPostcircumfix(start: Int) throws -> PostfixOperation? {
		guard let match = operators.longestMatch(.postcircumfix, in: lexer.scalars, at: start),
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
			throw makeError(.failGoal(dba: "postcircumfix", goal: "'\(closing)'", lineReal: line), at: lexer.position)
		}
		let contentRange = SourceRange(start + match.length, lexer.position)
		lexer.advance(closing.unicodeScalars.count)
		let range = SourceRange(start, lexer.position)
		let content = Expr(kind: .parentheses(statements), range: contentRange)
		let suffix = MethodCallSuffix(
			name: match.entry.routineName, nameRange: range,
			arguments: ArgumentList(arguments: [.positional(content)], range: contentRange), range: range)
		return .routineCall(suffix)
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

	/// The routine of an operator named in square brackets at the cursor
	/// with a symbol that is not simply written out, as in
	/// `[&infix:[$sym]]` and `[&infix:«$sym»]`, as an infix operator that
	/// binds like `+`; nothing is consumed.
	///
	/// Read only where an infix operator is consumed: the symbol is an
	/// expression, which a look ahead does not parse.
	/// - Returns: The operator, or nil when the brackets hold anything else.
	@inline(never)
	mutating func computedInfixedFunction() throws -> InfixMatch? {
		let position = lexer.position
		guard let wordEnd = lexer.identifierEnd(from: position + 2),
			let category = OperatorCategory(rawValue: lexer.source.text(in: (position + 2)..<wordEnd)),
			let words = try computedOperatorWords(colonAt: wordEnd),
			let written = operatorSymbol(category: category, from: words),
			lexer.scalar(at: written.end) == "]"
		else {
			return nil
		}
		let name = OperatorEntry.routineName(category: category, symbol: written.symbol, closing: written.closing)
		let entry = OperatorEntry(
			category: .infix, symbol: "&" + name, precedence: .additive, associativity: .left, role: .infixedFunction)
		return InfixMatch(entry: entry, length: written.end + 1 - position, assignmentBase: nil)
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
			try refuseQuestionArguments(suffix)
			if suffix.qualifier == nil {
				return PostfixOperation.hyperMethodCall(suffix)
			}
			return PostfixOperation.hyper(.methodCall(suffix))
		}
		lexer.position = start + marks.length
		// Whitespace hidden with a backslash between the marks and what
		// they apply changes nothing, as in `@a»\ .++`.
		try lexer.skipHiddenWhitespace()
		if lexer.peek() == "." && lexer.peek(1) == "=" && CharacterClass.isIdentifierStart(lexer.peek(2)) {
			return .hyper(try parseHyperMethodAssignment())
		}
		if lexer.peek() == "." && CharacterClass.isOne(lexer.peek(1), of: "?*+") && lexer.peek(2) == "=" {
			// No mark goes with `.=`: nothing that could be applied
			// starts here, not even a call that is written wrong.
			throw makeError(.malformed(what: "postfix"), at: lexer.position)
		}
		if let power = parseHyperPower() {
			return .hyper(power)
		}
		if let subscripted = try parseHyperSubscript() {
			return .hyper(subscripted)
		}
		if lexer.peek() == "." && lexer.peek(1) == "$" && lexer.peek(2) == "(" {
			// `@a».$( * + 1 )`: what the parentheses give is code, taken
			// as one item, which changes nothing about it.
			return .hyper(try parseCodeCall(dotStart: lexer.position))
		}
		// Told by the dot: declared delimiters after an operand are the
		// call of a routine too, but not one the program named.
		let followsDot = lexer.peek() == "."
		if let operation = try parseAttachedPostfix(afterNumber: false) {
			if case .markedMethodCall(let call) = operation, call.mode == .first {
				throw notYetImplemented("A list of candidates called on every element", at: start)
			}
			return .hyper(followsDot ? notingProgramRoutine(operation) : operation)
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

	/// A call of a routine by its name on every element (`».&f`, `».?&f`)
	/// with a note whether the program has declared the routine so far; any
	/// other operation as it is.
	///
	/// The library is given a routine of the program as a value, to see
	/// what the program says about it. Any other name goes the way without
	/// the value: not every built-in routine has one, and an unknown name
	/// has to fail as the call it is.
	@inline(never)
	mutating func notingProgramRoutine(_ operation: PostfixOperation) -> PostfixOperation {
		switch operation {
		case .routineCall(var suffix):
			guard suffix.qualifier == nil else {
				return operation
			}
			suffix.namesProgramRoutine = environment.isDeclared(
				Variable(sigil: .code, name: suffix.name, range: suffix.nameRange))
			return .routineCall(suffix)
		case .markedMethodCall(var call):
			guard case .code(let callee) = call.method, case .variable(let variable) = callee.kind, variable.sigil == .code,
				!variable.isQualified
			else {
				return operation
			}
			// With a twigil it is a variable and no name of a routine.
			call.suffix.namesProgramRoutine = variable.twigil != nil || environment.isDeclared(variable)
			return .markedMethodCall(call)
		default:
			return operation
		}
	}

	/// Parses `.=` and a method after the marks that apply what follows
	/// to every element, as in `@a».=abs`: every element is assigned what
	/// the method gives when called on it. The cursor is on the dot.
	@inline(never)
	mutating func parseHyperMethodAssignment() throws -> PostfixOperation {
		let start = lexer.position
		lexer.advance(2)
		let suffix = try parseMethodCallSuffix(dotStart: start)
		if suffix.qualifier != nil {
			throw notYetImplemented("The .= operator with a package-qualified method name", at: start)
		}
		return .methodCallAssignment(suffix)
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
	/// is on the dot; the `&` behind it may be a `$` in front of
	/// parentheses.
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
	/// - Parameter sigil: The sigil the variable has to have: `$`, or `&`
	///   for code kept in an attribute, as in `self.&!m()` and `$x.&.m()`.
	/// - Returns: The call, or nil (with the cursor unmoved) when no
	///   variable follows the dot.
	@inline(never)
	mutating func parseVariableCodeCall(dotStart: Int, sigil: Sigil = .scalar) throws -> PostfixOperation? {
		lexer.advance()
		guard let variable = lexer.scanVariable(), variable.sigil == sigil else {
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

	/// True when the symbol of a prefix operator is written like a
	/// reduction: something in square brackets, as in `[+]`.
	static func isReductionSymbol(_ symbol: String) -> Bool {
		let scalars = symbol.unicodeScalars
		return scalars.count > 2 && scalars.first == "[" && scalars.last == "]"
	}

	/// Parses a use of a prefix operator a program has declared with the
	/// symbol of a reduction, as `[+] 1, 2, 3` after `sub prefix:<[+]>`;
	/// the cursor is on the opening bracket.
	///
	/// Such an operator is used the way the reduction is: it takes the
	/// whole list after it, or the one in parentheses directly behind it,
	/// and the routine is called with the values of that list.
	/// - Returns: The call, or nil (with the cursor unmoved) when no such operator stands there.
	@inline(never)
	mutating func parseDeclaredReduction() throws -> TermResult? {
		let start = lexer.position
		guard let match = operators.longestMatch(.prefix, in: lexer.scalars, at: start),
			match.entry.isDeclaredInProgram, Parser.isReductionSymbol(match.entry.symbol)
		else {
			return nil
		}
		let end = start + match.length
		let headRange = SourceRange(start, end)
		lexer.position = end
		var arguments = ArgumentList(arguments: [], range: SourceRange(end, end))
		var tookList = false
		if lexer.peek() == "(" {
			arguments = try parseParenthesizedArguments(pairsAreValues: true)
		} else if CharacterClass.isWhitespace(lexer.peek()) {
			try lexer.skipWhitespace()
			if isAtListEnd() {
				lexer.position = end
			} else {
				let expression = try parseExpression(tighterThan: .listPrefix)
				arguments = ArgumentList(
					arguments: try self.arguments(from: expression, pairsAreValues: true), range: expression.range)
				tookList = true
			}
		}
		let call = Call(name: Name(match.entry.routineName), nameRange: headRange, arguments: arguments)
		let range = SourceRange(start, max(end, arguments.range.upperBound))
		return TermResult(expression: Expr(kind: .call(call), range: range), acceptsPostfix: !tookList)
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
		if let declared = try parseDeclaredReduction() {
			return declared
		}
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
		// The flat list becomes assignments that hold one another.
		nestedHeight += values.count
		try refuseTallTree(nestedHeight)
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
			try applyTopOperator(&operands, &pending)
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
		case .pseudoPackage(var term):
			// The key of a walked name is asked about like the key of a hash.
			term.adverbs.append(pair)
			term.range = range
			kind = .pseudoPackage(term)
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
		try raiseTop(&operands, above: target.height)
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
