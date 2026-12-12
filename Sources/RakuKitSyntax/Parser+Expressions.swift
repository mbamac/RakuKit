// The expression parser: operator precedence over the operator table.
//
// Operands go on one stack, operators that still wait for their right side on
// another. An incoming infix operator first folds every waiting operator that
// binds tighter; what happens at equal precedence is decided by the
// associativity of the incoming operator. Prefix and postfix operators wait
// on the same stack as infix operators, so that `-2 ** 2` folds the power
// before the negation.

extension Parser {
	/// An operand on the stack.
	struct Operand {
		var expression: Expr
		/// The operand is a scalar variable or a declaration of one, which
		/// makes an `=` after it an item assignment.
		var isItemTarget: Bool
		/// Set when the expression is a comparison chain that an operator of
		/// this precedence may still extend. A chain in parentheses is a
		/// different node and is never extended.
		var openChain: Precedence?
	}

	/// An infix operator that waits for its right operand.
	struct PendingInfix {
		var entry: OperatorEntry
		var range: SourceRange
		/// The precedence an incoming operator is compared with. It differs
		/// from the operator's own for list assignment, which takes
		/// everything down to the next loose operator as its right side.
		var comparisonPrecedence: Precedence
		/// The middle part of a conditional operator.
		var conditionalMiddle: Expr?
		var assignmentKind: AssignmentKind?
		/// For an assignment operator such as `+=`: the operator in front of
		/// the `=`. `entry` is then the made-up entry of the whole operator.
		var assignmentBase: OperatorReference? = nil
		/// A comma at the end of a list has no right operand.
		var lacksRightOperand = false
		/// The operator is `:=`.
		var isBinding = false
	}

	/// A method call after its invocant: the name and the arguments.
	struct MethodCallSuffix {
		var name: String
		var nameRange: SourceRange
		var arguments: ArgumentList
		/// From the dot to the end of the arguments.
		var range: SourceRange
		/// The type written in front of the name and `::`, as in `.Foo::bar`.
		var qualifier: TypeConstraint? = nil
	}

	/// Something applied to the term in front of it.
	enum PostfixOperation {
		case symbol(OperatorEntry, SourceRange)
		case methodCall(MethodCallSuffix)
		/// A call of a method of the metaobject, written with `.^`.
		case metaMethodCall(MethodCallSuffix)
		/// A subscript; the range covers the brackets and the adverbs after them.
		case subscripted(kind: SubscriptKind, index: Expr?, range: SourceRange, adverbs: [PairLiteral] = [])
		/// A call of the term's value; the range covers the argument list.
		case invocation(ArgumentList, range: SourceRange)
		/// A call of a method named by a quoted string; the range runs from
		/// the dot to the end of the arguments.
		case indirectMethodCall(name: Expr, arguments: ArgumentList, range: SourceRange)
		/// A call of a routine written like a method call, with `.&`: the
		/// term is the first argument.
		case routineCall(MethodCallSuffix)
		/// A prefix operator applied like a method, as in `$x.:<->`; the
		/// range runs from the dot to the closing bracket.
		case prefixCall(OperatorEntry, SourceRange)
		/// A method called on every element of the term instead of on the
		/// term, as in `@a>>.abs`; the range runs from the angle brackets
		/// to the end of the arguments.
		case hyperMethodCall(MethodCallSuffix)

		var precedence: Precedence {
			switch self {
			case .symbol(let entry, _): return entry.precedence
			case .methodCall, .metaMethodCall, .subscripted, .invocation, .indirectMethodCall, .routineCall, .prefixCall,
				.hyperMethodCall:
				return .methodCall
			}
		}

		var symbol: String {
			switch self {
			case .symbol(let entry, _): return entry.symbol
			case .hyperMethodCall(let suffix): return ">>." + suffix.name
			case .prefixCall(let entry, _): return ".:<" + entry.symbol + ">"
			case .routineCall(let suffix): return ".&" + suffix.name
			case .methodCall(let suffix): return "." + suffix.name
			case .metaMethodCall(let suffix): return ".^" + suffix.name
			case .subscripted(let kind, _, _, _): return kind == .positional ? "[ ]" : "{ }"
			case .invocation: return "( )"
			case .indirectMethodCall: return ".\"\""
			}
		}
	}

	/// An operator on the stack.
	enum PendingOperator {
		case prefix(OperatorEntry, SourceRange)
		case postfix(PostfixOperation)
		case infix(PendingInfix)

		var comparisonPrecedence: Precedence {
			switch self {
			case .prefix(let entry, _): return entry.precedence
			case .postfix(let operation): return operation.precedence
			case .infix(let infix): return infix.comparisonPrecedence
			}
		}

		var symbol: String {
			switch self {
			case .prefix(let entry, _): return entry.symbol
			case .postfix(let operation): return operation.symbol
			case .infix(let infix): return infix.entry.symbol
			}
		}
	}

	/// Parses an expression.
	/// - Parameters:
	///   - limit: When given, only infix operators that bind tighter than it belong to the expression.
	///   - afterInfix: The expression is the right side of an operator; this only selects the error for a missing term.
	///   - leading: A term that has been parsed already and is the first of the expression; the cursor is just past it.
	///   - adverbsAreTooLoose: The expression is the middle of a conditional operator: a pair written with a
	///     colon after an operand binds looser than anything that may stand there, so it is left for the caller.
	mutating func parseExpression(
		tighterThan limit: Precedence? = nil,
		afterInfix: Bool = false,
		leading: TermResult? = nil,
		adverbsAreTooLoose: Bool = false
	) throws -> Expr {
		var operands: [Operand] = []
		var pending: [PendingOperator] = []
		var expectsRightOperand = afterInfix
		var leadingTerm = leading

		parsing: while true {
			// Nothing is skipped after a term parsed by the caller: only what
			// follows it directly is one of its postfixes.
			if leadingTerm == nil {
				try lexer.skipWhitespace()
				if let last = pending.last, case .infix(var comma) = last, comma.entry.role == .comma, isAtListEnd() {
					comma.lacksRightOperand = true
					pending[pending.count - 1] = .infix(comma)
					break parsing
				}
			}
			try parseOperand(
				into: &operands, pending: &pending, afterInfix: expectsRightOperand, leading: leadingTerm,
				adverbsAreTooLoose: adverbsAreTooLoose)
			leadingTerm = nil

			while true {
				if lexer.position == statementEndMark {
					break parsing
				}
				if try parseSuperscriptPower(tighterThan: limit, into: &operands, pending: &pending) {
					continue
				}
				let beforeInfix = lexer.position
				try lexer.skipWhitespace()
				guard let match = try matchInfix() ?? impliedComma(after: operands.last) else {
					if !adverbsAreTooLoose, adverbFollows(at: lexer.position),
						try applyAdverb(to: &operands, pending: &pending, tighterThan: limit)
					{
						continue
					}
					lexer.position = beforeInfix
					break parsing
				}
				let entry = match.entry
				if let limit, !(entry.precedence > limit) {
					if match.length == 0, !adverbsAreTooLoose, let first = operands.popLast() {
						// Pairs in a row where no comma may follow, as
						// on the right of an item assignment: together
						// they are one term, a list of their own.
						var pairs = [first.expression]
						var end = lexer.position
						while adverbFollows(at: lexer.position) {
							let start = lexer.position
							let pair = try parseColonPair()
							pairs.append(Expr(kind: .pair(pair), range: SourceRange(start, lexer.position)))
							end = lexer.position
							try lexer.skipWhitespace()
						}
						lexer.position = end
						let range = SourceRange(first.expression.range.lowerBound, end)
						let list = Expr(kind: .listInfix(OperatorReference(entry: entry, range: SourceRange(end, end)), pairs), range: range)
						let statement = Statement(kind: .expression(list), range: range)
						operands.append(
							Operand(expression: Expr(kind: .parentheses([statement]), range: range), isItemTarget: false, openChain: nil))
						continue
					}
					lexer.position = beforeInfix
					break parsing
				}
				let infixStart = lexer.position
				let range = SourceRange(infixStart, infixStart + match.length)

				while let top = pending.last, top.comparisonPrecedence > entry.precedence {
					Parser.reduce(&operands, &pending)
				}
				if let top = pending.last, top.comparisonPrecedence == entry.precedence {
					switch entry.associativity {
					case .non:
						throw makeError(.nonAssociative(left: top.symbol, right: entry.symbol), at: infixStart)
					case .left, .chain:
						Parser.reduce(&operands, &pending)
					case .list:
						if top.symbol != entry.symbol {
							throw makeError(.nonListAssociative(left: top.symbol, right: entry.symbol), at: infixStart)
						}
					case .right, .unary:
						break
					}
				}
				lexer.advance(match.length)
				expectsRightOperand = true

				if let base = match.assignmentBase {
					// Reported here and not where the operator is recognized:
					// an operator is looked at more often than it is consumed.
					if !base.traits.isDisjoint(with: [.fiddly, .diffy]) {
						let sorrow = makeError(
							.cannotMeta(meta: "assign", symbol: base.symbol, dba: "", reason: "too fiddly or diffy"),
							at: infixStart)
						sorrows.append(sorrow)
					}
					// The operator in front of the `=` decides how much the right
					// side takes: one value when it binds tighter than the comma,
					// the whole list down to the next loose operator otherwise.
					let takesOneValue = base.precedence > .comma
					let baseRange = SourceRange(infixStart, range.upperBound - 1)
					let infix = PendingInfix(
						entry: entry, range: range,
						comparisonPrecedence: takesOneValue ? entry.precedence : .listPrefix,
						conditionalMiddle: nil, assignmentKind: nil,
						assignmentBase: OperatorReference(entry: base, range: baseRange))
					pending.append(.infix(infix))
					continue parsing
				}

				switch entry.role {
				case .methodCall:
					// Applies to the operand on the left like a postfix; no right operand follows.
					let dotEnd = lexer.position
					let skipped = try lexer.skipWhitespace()
					if lexer.peekIdentifier() == nil {
						if skipped {
							// A dot with space around it and no name is how
							// other languages join two strings.
							throw makeError(
								.obsolete(old: ". to concatenate strings", replacement: "~", when: "in Raku"), at: dotEnd)
						}
						throw makeError(
							.malformed(what: "postfix call (only basic method calls that exclusively use a dot can be detached)"),
							at: lexer.position)
					}
					let suffix = try parseMethodCallSuffix(dotStart: infixStart)
					if let target = operands.popLast() {
						let expression = Parser.apply(.methodCall(suffix), to: target.expression)
						operands.append(Operand(expression: expression, isItemTarget: target.isItemTarget, openChain: nil))
					}
				case .methodCallAssignment:
					// Like the method call above, with the result assigned to the operand.
					try parseMethodCallAssignment(operatorStart: infixStart, operatorRange: range, into: &operands)
				case .conditional:
					let middle = try parseExpression(tighterThan: .itemAssignment, afterInfix: true, adverbsAreTooLoose: true)
					try expectConditionalSeparator(openedAt: infixStart)
					let infix = PendingInfix(
						entry: entry, range: SourceRange(infixStart, lexer.position),
						comparisonPrecedence: entry.precedence, conditionalMiddle: middle, assignmentKind: nil)
					pending.append(.infix(infix))
					continue parsing
				case .assignment:
					let isItem = operands.last?.isItemTarget ?? false
					let infix = PendingInfix(
						entry: entry, range: range,
						comparisonPrecedence: isItem ? entry.precedence : .listPrefix,
						conditionalMiddle: nil, assignmentKind: isItem ? .item : .list)
					pending.append(.infix(infix))
					continue parsing
				case .binding:
					if let target = operands.last?.expression {
						try requireBindable(target)
					}
					var infix = PendingInfix(
						entry: entry, range: range, comparisonPrecedence: entry.precedence,
						conditionalMiddle: nil, assignmentKind: nil)
					infix.isBinding = true
					pending.append(.infix(infix))
					continue parsing
				case .comma, .ordinary, .localizer, .infixedFunction:
					if entry.precedence == .conditional && entry.symbol.contains("ff") {
						// A flip-flop matches its sides against the topic,
						// which it uses without naming it.
						scopeFacts[scopeFacts.count - 1].usesTopic = true
						_ = environment.isDeclared(Variable(sigil: .scalar, name: "_", range: range))
					}
					let infix = PendingInfix(
						entry: entry, range: range, comparisonPrecedence: entry.precedence,
						conditionalMiddle: nil, assignmentKind: nil)
					pending.append(.infix(infix))
					continue parsing
				}
			}
		}

		while !pending.isEmpty {
			Parser.reduce(&operands, &pending)
		}
		guard let result = operands.first else {
			throw makeError(.confused(reason: "Confused"), at: lexer.position)
		}
		let expression = Parser.curryingWhatever(result.expression)
		if Parser.isFeed(expression) {
			// The feed operators bind loosest of all, so a feed is always
			// the whole of the expression it stands in.
			return try feedCalls(expression)
		}
		return expression
	}

	// MARK: Rare branches of an expression
	//
	// `parseExpression` calls itself through every nested term, and all the
	// locals of all its branches share its one frame. What is seldom
	// written is parsed by the functions below, each with a frame of its
	// own that is gone again before the parser descends any further, so
	// that deeply nested source does not run out of stack.

	/// Takes raised digits directly after an operand as a power: the
	/// operator `**` with the number they spell on its right, so `2²**3`
	/// groups from the right and `-2²` negates the square.
	/// - Parameter limit: The limit of the expression; the digits belong to it only when `**` does.
	/// - Returns: False, with nothing changed, when no raised digit stands at the cursor.
	@inline(never)
	mutating func parseSuperscriptPower(
		tighterThan limit: Precedence?,
		into operands: inout [Operand],
		pending: inout [PendingOperator]
	) throws -> Bool {
		guard let power = operators.entry(.infix, "**"), limit.map({ power.precedence > $0 }) ?? true,
			let exponent = scanSuperscriptExponent()
		else {
			return false
		}
		while let top = pending.last, top.comparisonPrecedence > power.precedence {
			Parser.reduce(&operands, &pending)
		}
		let infix = PendingInfix(
			entry: power, range: exponent.range, comparisonPrecedence: power.precedence,
			conditionalMiddle: nil, assignmentKind: nil)
		pending.append(.infix(infix))
		operands.append(Operand(expression: exponent, isItemTarget: false, openChain: nil))
		// Unlike the right side of a written `**`, the digits take
		// nothing after them: what follows applies to the power.
		var isFolded = false
		while let postfix = try parsePostfix(afterNumber: false) {
			if !isFolded {
				Parser.reduce(&operands, &pending)
				isFolded = true
			}
			if let target = operands.popLast() {
				let applied = Parser.apply(postfix, to: target.expression)
				operands.append(Operand(expression: applied, isItemTarget: false, openChain: nil))
			}
		}
		return true
	}

	/// Reports a pair written with a colon after an expression that is one
	/// literal and nothing else: the pair is passed to what the expression
	/// calls, and a literal calls nothing.
	/// - Parameter operands: The operands of the expression so far, with no operator waiting.
	@inline(never)
	func refuseAdverbOnLiteral(_ operands: [Operand]) throws {
		guard operands.count == 1, let operand = operands.first, adverbFollows(at: lexer.position),
			Parser.takesNoAdverb(operand.expression)
		else {
			return
		}
		let what = lexer.source.text(in: operand.expression.range)
		throw makeError(
			.custom(
				typeName: "X::Syntax::Adverb", fields: [SyntaxError.Field("what", .string(what))],
				message: "You can't adverb \(what)"),
			at: lexer.position)
	}

	/// Parses what follows a `.=` and puts the assignment in the place of
	/// the operand on the left; the cursor is just past the operator.
	/// - Parameters:
	///   - operatorStart: Where the `.=` starts.
	///   - operatorRange: The range of the `.=`.
	@inline(never)
	mutating func parseMethodCallAssignment(
		operatorStart: Int,
		operatorRange: SourceRange,
		into operands: inout [Operand]
	) throws {
		try lexer.skipWhitespace()
		if lexer.peek() == "\"" || lexer.peek() == "'" {
			try parseQuotedMethodCallAssignment(
				operatorStart: operatorStart, operatorRange: operatorRange, into: &operands)
			return
		}
		if lexer.peekIdentifier() == nil {
			throw notYetImplemented("The .= operator in front of anything but a method name", at: operatorStart)
		}
		var suffix = try parseMethodCallSuffix(dotStart: operatorStart)
		if suffix.qualifier != nil {
			throw notYetImplemented("The .= operator with a package-qualified method name", at: operatorStart)
		}
		try parseAdverbArguments(into: &suffix)
		if let target = operands.popLast() {
			let call = MethodCall(
				invocant: target.expression, name: suffix.name, nameRange: suffix.nameRange,
				arguments: suffix.arguments)
			let expression = Expr(
				kind: .methodCallAssignment(call), range: target.expression.range.union(suffix.range))
			operands.append(Operand(expression: expression, isItemTarget: target.isItemTarget, openChain: nil))
		}
	}

	/// Parses a `.=` whose method is named by a quoted string; the cursor
	/// is on the opening quote.
	///
	/// The name of the method is what the string gives when the program
	/// runs. The call is written out as an assignment of its result; the
	/// code generator sees the same node as target and invocant and
	/// evaluates it once.
	@inline(never)
	mutating func parseQuotedMethodCallAssignment(
		operatorStart: Int,
		operatorRange: SourceRange,
		into operands: inout [Operand]
	) throws {
		guard let target = operands.last else {
			throw makeError(.malformed(what: ".="), at: operatorStart)
		}
		let quoted = lexer.peek() == "'" ? try parseSingleQuoted() : try parseDoubleQuoted()
		guard lexer.peek() == "(" else {
			throw makeError(.adHoc(payload: Parser.quotedMethodNameWithoutArguments), at: lexer.position)
		}
		let arguments = try parseParenthesizedArguments()
		let call = IndirectMethodCall(invocant: target.expression, name: quoted.expression, arguments: arguments)
		let whole = target.expression.range.union(SourceRange(operatorStart, lexer.position))
		let assignment = Assignment(
			kind: target.isItemTarget ? .item : .list, target: target.expression,
			value: Expr(kind: .indirectMethodCall(call), range: whole), operatorRange: operatorRange)
		operands.removeLast()
		operands.append(
			Operand(
				expression: Expr(kind: .assignment(assignment), range: whole),
				isItemTarget: target.isItemTarget, openChain: nil))
	}

	/// The digits a superscript digit stands for, by scalar value.
	static let superscriptDigits: [UInt32: Character] = [
		0x2070: "0", 0xB9: "1", 0xB2: "2", 0xB3: "3", 0x2074: "4", 0x2075: "5", 0x2076: "6", 0x2077: "7",
		0x2078: "8", 0x2079: "9",
	]

	/// Reads an exponent written in superscript digits at the cursor, with
	/// an optional superscript sign in front of them, as in `⁻¹²`.
	/// - Returns: The number as an expression, or nil (with the cursor
	///   unmoved) when no superscript digit stands there.
	mutating func scanSuperscriptExponent() -> Expr? {
		let start = lexer.position
		var index = start
		var isNegative = false
		switch lexer.scalar(at: index).value {
		case 0x207B, 0xAF:
			// The superscript minus, and the macron that looks like one.
			isNegative = true
			index += 1
		case 0x207A:
			index += 1
		default:
			break
		}
		var digits = ""
		while index < lexer.source.count, let digit = Parser.superscriptDigits[lexer.scalar(at: index).value] {
			digits.append(digit)
			index += 1
		}
		guard !digits.isEmpty else {
			return nil
		}
		lexer.position = index
		let significant = digits.drop { $0 == "0" }
		let literal = IntegerLiteral(digits: significant.isEmpty ? "0" : String(significant), radix: 10)
		let range = SourceRange(start, index)
		let number = Expr(kind: .integer(literal), range: range)
		guard isNegative, let minus = operators.entry(.prefix, "-") else {
			return number
		}
		let reference = OperatorReference(entry: minus, range: SourceRange(start, start + 1))
		return Expr(kind: .prefix(reference, number), range: range)
	}

	/// True at a place where a list may stop after a comma.
	func isAtListEnd() -> Bool {
		if lexer.isAtEnd {
			return true
		}
		let next = lexer.peek()
		if next == ";" || Parser.isClosingBracket(next) {
			return true
		}
		if let word = lexer.peekIdentifier(), Parser.statementModifiers.contains(word.text), isConditionKeyword(word) {
			return true
		}
		return false
	}

	// MARK: Operands

	/// Parses prefix operators, a term and its postfix operators, and puts
	/// the term and the operators on the stacks.
	/// - Parameters:
	///   - leading: A term the caller has parsed already; it takes no prefix operators.
	///   - adverbsAreTooLoose: A pair written with a colon after a subscript is not taken as its adverb.
	mutating func parseOperand(
		into operands: inout [Operand],
		pending: inout [PendingOperator],
		afterInfix: Bool,
		leading: TermResult? = nil,
		adverbsAreTooLoose: Bool = false
	) throws {
		var prefixes: [PendingPrefix] = []
		let term: TermResult
		if let leading {
			term = leading
		} else {
			while true {
				try lexer.skipWhitespace()
				guard let prefix = try matchPrefix() else {
					break
				}
				prefixes.append(prefix)
			}
			guard let parsed = try parseTerm() else {
				throw missingTermError(after: prefixes.last?.entry, afterInfix: afterInfix)
			}
			term = parsed
		}
		var postfixes: [PostfixOperation] = []
		if term.acceptsPostfix {
			while true {
				// An adverb after a subscript, with or without space in
				// front of it, changes what the subscript does.
				var probe = lexer
				try probe.skipWhitespace()
				if !adverbsAreTooLoose, adverbFollows(at: probe.position),
					case .subscripted(let kind, let index, let range, var adverbs)? = postfixes.last
				{
					lexer.position = probe.position
					adverbs.append(try parseColonPair())
					let extended = SourceRange(range.lowerBound, lexer.position)
					postfixes[postfixes.count - 1] = .subscripted(kind: kind, index: index, range: extended, adverbs: adverbs)
					continue
				}
				if case .pair = term.expression.kind, postfixes.isEmpty, adverbFollows(at: lexer.position) {
					// A pair directly after a pair is the next element of
					// the list, not something applied to the first.
					break
				}
				if adverbsAreTooLoose, adverbFollows(at: lexer.position), !Parser.endsWithMethodCall(postfixes) {
					// Where no adverb is taken, a pair standing directly after
					// the term ends the operand like one after space does;
					// whoever closes the expression reports it. After a method
					// call the pair is an argument of the call instead.
					break
				}
				guard let postfix = try parsePostfix(afterNumber: term.isNumber && postfixes.isEmpty) else {
					break
				}
				postfixes.append(postfix)
			}
		}
		// A scalar variable with anything applied after it no longer makes an
		// `=` an item assignment: `$x[0] = 1, 2` assigns the list.
		let isItemTarget = term.isItemTarget && postfixes.isEmpty
		operands.append(Operand(expression: term.expression, isItemTarget: isItemTarget, openChain: nil))

		// Whichever of the outermost prefix and the outermost postfix binds
		// looser is applied last, so it goes on the stack first.
		var firstPrefix = 0
		var lastPostfix = postfixes.count - 1
		while firstPrefix < prefixes.count && lastPostfix >= 0 {
			let prefix = prefixes[firstPrefix]
			let postfix = postfixes[lastPostfix]
			if postfix.precedence > prefix.entry.precedence {
				pending.append(.prefix(prefix.entry, prefix.range))
				firstPrefix += 1
			} else if postfix.precedence < prefix.entry.precedence {
				pending.append(.postfix(postfix))
				lastPostfix -= 1
			} else {
				throw makeError(.nonAssociative(left: prefix.entry.symbol, right: postfix.symbol), at: lexer.position)
			}
		}
		while firstPrefix < prefixes.count {
			pending.append(.prefix(prefixes[firstPrefix].entry, prefixes[firstPrefix].range))
			firstPrefix += 1
		}
		while lastPostfix >= 0 {
			pending.append(.postfix(postfixes[lastPostfix]))
			lastPostfix -= 1
		}
	}

	/// True when the last of the postfixes read so far is a method call.
	///
	/// A function of its own, so that the copy of the postfix it looks at
	/// is not one more local in the frame of `parseOperand`, which stays
	/// on the stack through every nested term.
	@inline(never)
	static func endsWithMethodCall(_ postfixes: [PostfixOperation]) -> Bool {
		guard case .methodCall? = postfixes.last else {
			return false
		}
		return true
	}

	/// A prefix operator read from the source.
	struct PendingPrefix {
		var entry: OperatorEntry
		var range: SourceRange
	}

	/// Reads a prefix operator at the cursor, if one starts there.
	mutating func matchPrefix() throws -> PendingPrefix? {
		let start = lexer.position
		if lexer.matches("->") || lexer.matches("<->") {
			// The arrow of a block with parameters, which is a term; not a negation.
			return nil
		}
		guard let match = operators.longestMatch(.prefix, in: lexer.scalars, at: start) else {
			return nil
		}
		// A term that is at least as long wins: `!!!` is a term, not three negations.
		if let term = operators.longestMatch(.term, in: lexer.scalars, at: start), term.length >= match.length {
			return nil
		}
		let first = lexer.peek()
		if first == lexer.peek(1) && (first == "?" || first == "~" || first == "^") {
			let doubled = String(first) + String(first)
			throw makeError(.duplicatedPrefix(prefixes: doubled), at: start + 2)
		}
		let end = start + match.length
		// A prefix spelled as a word is a routine call when `(` follows it directly.
		if CharacterClass.isIdentifierStart(first) && !isKeywordEnd(at: end) {
			return nil
		}
		// Doubled angle brackets or a guillemet directly after the symbol
		// make the operator apply to every element; they open no word list.
		let opensHyper = lexer.scalar(at: end) == "«" || (lexer.scalar(at: end) == "<" && lexer.scalar(at: end + 1) == "<")
		if opensHyper && !CharacterClass.isIdentifierStart(first) {
			throw notYetImplemented("Hyper operators", at: start)
		}
		lexer.position = end
		return PendingPrefix(entry: match.entry, range: SourceRange(start, end))
	}

	/// The error for a place where a term is required and none starts.
	func missingTermError(after prefix: OperatorEntry?, afterInfix: Bool) -> SyntaxError {
		let position = lexer.position
		if let match = operators.longestMatch(.infix, in: lexer.scalars, at: position) {
			return makeError(.infixInTermPosition(infix: match.entry.symbol), at: position + match.length)
		}
		if let prefix {
			let symbol = prefix.symbol
			return makeError(
				.adHoc(
					payload: "Prefix \(symbol) requires an argument, but no valid term found.\n"
						+ "Did you mean \(symbol) to be an opening bracket for a declarator block?"),
				at: position)
		}
		if afterInfix {
			return makeError(.adHoc(payload: "Missing required term after infix"), at: position)
		}
		return makeError(.confused(reason: "Bogus statement"), at: position)
	}

	// MARK: Infix operators

	/// An infix operator found in the source.
	struct InfixMatch {
		/// The operator as the expression parser weighs it. For an assignment
		/// operator such as `+=` this entry is made up on the spot: the symbol
		/// with its `=`, right-associative at the precedence of assignment.
		var entry: OperatorEntry
		/// The number of scalars the operator takes, the `=` of an assignment operator included.
		var length: Int
		/// The operator in front of the `=` of an assignment operator.
		var assignmentBase: OperatorEntry?
	}

	/// The infix operator that starts at `position`: the longest symbol of
	/// the table and, directly after it, the `=` that turns it into an
	/// assignment operator.
	func infixOperator(at position: Int) -> InfixMatch? {
		if let stopper = expressionStopper, lexer.scalar(at: position) == stopper {
			// The character closes what the expression stands in.
			return nil
		}
		if lexer.scalar(at: position) == "[" {
			// An infix operator in square brackets is that operator, with
			// its precedence; the brackets may be doubled and so on.
			if lexer.scalar(at: position + 1) == "&" {
				return infixedFunction(at: position)
			}
			guard let inner = infixOperator(at: position + 1), inner.assignmentBase == nil,
				inner.entry.role == .ordinary || inner.entry.role == .infixedFunction,
				!inner.entry.traits.contains(.fiddly),
				lexer.scalar(at: position + 1 + inner.length) == "]"
			else {
				return nil
			}
			let length = inner.length + 2
			if lexer.scalar(at: position + length) == "=" {
				let assignment = OperatorEntry(
					category: .infix, symbol: inner.entry.symbol + "=", precedence: .itemAssignment, associativity: .right)
				return InfixMatch(entry: assignment, length: length + 1, assignmentBase: inner.entry)
			}
			return InfixMatch(entry: inner.entry, length: length, assignmentBase: nil)
		}
		guard let match = operators.longestMatch(.infix, in: lexer.scalars, at: position) else {
			return nil
		}
		let entry = match.entry
		// A minus directly in front of `>` is the arrow of a block with
		// parameters, as in `if $x -> $v { }`, and ends the expression; in
		// front of `>>` it is the operand of a hyper operator.
		if entry.symbol == "-" && lexer.scalar(at: position + 1) == ">" && lexer.scalar(at: position + 2) != ">" {
			return nil
		}
		// `<->` is the arrow of a block that may write to its parameters,
		// not a comparison with a negated block.
		if lexer.scalar(at: position) == "<" && lexer.scalar(at: position + 1) == "-"
			&& lexer.scalar(at: position + 2) == ">"
		{
			return nil
		}
		// The symbols that only begin like an assignment operator (`==`, `<=`,
		// `=>`, `=:=`) are longer symbols of the table and were preferred above.
		// The operators with a node of their own stay as they are; after `??`
		// in particular comes the middle of the conditional, whatever it starts with.
		// `:=` is among the takers although it has a node: `:==` must be
		// refused as an assignment operator, not read as a binding to nothing.
		let takesAssignment = entry.role == .ordinary || entry.role == .comma || entry.role == .binding
		if takesAssignment && lexer.scalar(at: position + match.length) == "=" {
			let assignment = OperatorEntry(
				category: .infix, symbol: entry.symbol + "=", precedence: .itemAssignment, associativity: .right)
			return InfixMatch(entry: assignment, length: match.length + 1, assignmentBase: entry)
		}
		return InfixMatch(entry: entry, length: match.length, assignmentBase: nil)
	}

	/// The comma that is understood between two pairs written with a colon
	/// one after the other, as in `:a :b` and `:a:b`: an operator of no
	/// width. Nil when the operand in front is no such pair or no pair
	/// follows at the cursor.
	func impliedComma(after operand: Operand?) -> InfixMatch? {
		guard let operand, case .pair = operand.expression.kind,
			adverbFollows(at: lexer.position), let comma = operators.entry(.infix, ",")
		else {
			return nil
		}
		return InfixMatch(entry: comma, length: 0, assignmentBase: nil)
	}

	/// Finds the infix operator at the cursor without consuming it.
	func matchInfix() throws -> InfixMatch? {
		let position = lexer.position
		if lexer.peek(1) == "~" {
			try refuseForeignMatchOperator(at: position)
		}
		guard let match = infixOperator(at: position) else {
			if lexer.peek() == "[" {
				// Where an operator is expected, a bracket holds one. A
				// subscript that was meant stands directly after its term.
				if infixOperator(at: position + 1) != nil {
					throw notYetImplemented("Infix operators in brackets", at: position)
				}
				throw makeError(.missing(what: "infix inside []"), at: position + 1)
			}
			// A metaoperator prefix in front of an operator, as in `!eq` or `R-`.
			// `!!` is the second half of the conditional operator, not a negation.
			if CharacterClass.isOne(lexer.peek(), of: "!RS") && lexer.peek(1) != "!" {
				if let base = operators.longestMatch(.infix, in: lexer.scalars, at: position + 1) {
					try refuseMetaoperator(lexer.peek(), on: base.entry, at: position)
					throw notYetImplemented("Metaoperators", at: position)
				}
			}
			return nil
		}
		if match.assignmentBase?.symbol == "!=" {
			// `!==` negates `==`; it assigns nothing.
			throw notYetImplemented("Metaoperators", at: position)
		}
		// `X` and `Z` in front of an operator are metaoperators; that includes
		// `X=` and `Z=`, which cross and zip with assignment.
		let plain = match.assignmentBase ?? match.entry
		let isCrossOrZip = plain.symbol == "X" || plain.symbol == "Z"
		if isCrossOrZip, let base = operators.longestMatch(.infix, in: lexer.scalars, at: position + 1) {
			try refuseMetaoperator(lexer.peek(), on: base.entry, at: position)
			throw notYetImplemented("Metaoperators", at: position)
		}
		return match
	}

	/// Reports `=~` and `!~` where an infix operator is expected: how other
	/// languages write a match and a negated match. `=~=` and `!~~` are
	/// operators of their own, and `!~` counts only with space after it.
	/// - Parameter position: Where an infix operator would start; a tilde stands one further.
	@inline(never)
	func refuseForeignMatchOperator(at position: Int) throws {
		let first = lexer.scalar(at: position)
		let third = lexer.scalar(at: position + 2)
		if first == "=" && third != "=" {
			throw makeError(
				.obsolete(old: "=~ to do pattern matching", replacement: "~~", when: "in Raku"), at: position + 2)
		}
		if first == "!" && CharacterClass.isWhitespace(third) {
			throw makeError(
				.obsolete(old: "!~ to do negated pattern matching", replacement: "!~~", when: "in Raku"),
				at: position + 2)
		}
	}

	/// Reports a metaoperator that its operator can never take: an operator
	/// with syntax of its own takes none, and only an operator that gives
	/// a truth value can be negated.
	/// - Parameters:
	///   - prefix: The letter or mark of the metaoperator.
	///   - base: The operator it stands in front of.
	@inline(never)
	func refuseMetaoperator(_ prefix: Unicode.Scalar, on base: OperatorEntry, at position: Int) throws {
		let reason: String
		if base.symbol == "=" && prefix != "!" {
			// The plain assignment has syntax of its own and still takes
			// these: `X=` and `Z=` assign pairwise, `R=` assigns leftwards.
			return
		}
		if base.traits.contains(.fiddly) {
			reason = "too fiddly"
		} else if prefix == "!" && !base.traits.contains(.iffy) {
			reason = "not iffy enough"
		} else {
			return
		}
		let meta: String
		switch prefix {
		case "!": meta = "negate"
		case "R": meta = "reverse the args of"
		case "S": meta = "sequence the args of"
		case "X": meta = "cross with"
		default: meta = "zip with"
		}
		let level = operators.levels.first { $0.precedence == base.precedence }?.name ?? ""
		throw makeError(.cannotMeta(meta: meta, symbol: base.symbol, dba: level, reason: reason), at: position)
	}

	/// True for an expression that can take no pair written with a colon
	/// after it: a literal number or string.
	static func takesNoAdverb(_ expression: Expr) -> Bool {
		switch expression.kind {
		case .integer, .decimal, .floating, .string:
			return true
		default:
			return false
		}
	}

	/// Consumes the `!!` of a conditional operator, or explains what stands in its place.
	mutating func expectConditionalSeparator(openedAt start: Int) throws {
		try lexer.skipWhitespace()
		if lexer.matches("!!") {
			lexer.advance(2)
			return
		}
		let position = lexer.position
		if lexer.matches("::") {
			throw makeError(.conditionalSecondPartInvalid(secondPart: "::"), at: position)
		}
		if adverbFollows(at: position), lexer.peek(1) != "!" {
			// A pair written with a colon binds looser than the middle of
			// the operator; it is named as it is written.
			_ = try parseColonPair()
			let written = lexer.source.text(in: position..<lexer.position)
			throw makeError(.conditionalPrecedenceTooLoose(symbol: written), at: position)
		}
		if lexer.peek() == ":" && lexer.peek(1) != "=" {
			throw makeError(.conditionalSecondPartInvalid(secondPart: ":"), at: position)
		}
		if let match = infixOperator(at: position) {
			throw makeError(.conditionalPrecedenceTooLoose(symbol: match.entry.symbol), at: position)
		}
		throw missingConditionalSeparator(openedAt: start, at: position)
	}

	/// The error for a conditional operator whose `!!` is not where it is
	/// expected and nothing else explains what stands there.
	/// - Parameters:
	///   - start: Where the `??` starts.
	///   - position: Where the `!!` should be.
	@inline(never)
	func missingConditionalSeparator(openedAt start: Int, at position: Int) -> SyntaxError {
		// A `!!` written somewhere in the middle went to a term there, most
		// often as the argument of a call without parentheses.
		if lexer.source.text(in: start..<position).contains("!!") {
			return makeError(
				.custom(
					typeName: "X::Syntax::ConditionalOperator::SecondPartGobbled", fields: [],
					message: "Your !! was gobbled by the expression in the middle; please parenthesize"),
				at: position)
		}
		return makeError(.confused(reason: "Confused: Found ?? but no !!"), at: start)
	}

	// MARK: Folding

	/// Reports a left side that `:=` can never give a new meaning. The
	/// errors point at the start of that left side.
	///
	/// Bound are variables, their declarations, attributes and the
	/// elements of arrays and hashes; whether an element can take a
	/// binding is known when the program runs. Everything else is refused:
	/// a value, a call, a list in parentheses. The variable of a package
	/// has one container for everyone who names it and cannot be made to
	/// mean another; a constant keeps the value it was declared with; a
	/// term that is restored when the block is left stands for the value
	/// it had, not for a name. A variable that a signature bound, a name
	/// without a sigil and the name of a type are refused with the reason.
	@inline(never)
	func requireBindable(_ target: Expr) throws {
		let start = target.range.lowerBound
		// What cannot be bound again, as the error names it, and the reason.
		var rebound: (name: String, reason: String, isType: Bool)? = nil
		// The left side as the plain error names it; nil when it has no name.
		var named: String? = nil
		switch target.kind {
		case .variable(let variable):
			if variable.isQualified || isConstantVariable(variable.text) {
				break
			}
			guard variable.twigil == nil, isSignatureBound(variable.text) else {
				return
			}
			rebound = (
				variable.text,
				"it was bound in a signature and variables bound in signatures cannot be rebound "
					+ "unless they were declared with the 'is rw' or 'is copy' traits", false
			)
		case .declaration, .anonymousVariable, .subscripted, .attributeVariable:
			return
		case .termName(let name):
			rebound = (name.text, "it is a term and terms cannot be rebound", false)
		case .typeName(let name):
			if name.parts.count == 1 && Parser.pseudoPackages.contains(name.text) {
				named = "pseudo-package \(name.text)"
			} else {
				rebound = (name.text, "Types cannot be rebound", true)
			}
		case .signatureLiteral:
			throw notYetImplemented("Binding to a signature that is written as a value", at: start)
		default:
			break
		}
		if let rebound {
			throw makeError(
				.custom(
					typeName: "X::Bind::Rebind",
					fields: [
						SyntaxError.Field("target", .string(rebound.name)),
						SyntaxError.Field("is-type", rebound.isType ? .boolean(true) : .undefined),
					],
					message: SyntaxError.Kind.wrapped("Cannot bind to '\(rebound.name)' because \(rebound.reason)")),
				at: start)
		}
		throw makeError(
			.custom(
				typeName: "X::Bind", fields: [SyntaxError.Field("target", named.map { .string($0) } ?? .undefined)],
				message: named.map { "Cannot bind to \($0)" } ?? "Cannot use bind operator with this left-hand side"),
			at: start)
	}

	/// Applies the operator on top of the stack to its operands.
	static func reduce(_ operands: inout [Operand], _ pending: inout [PendingOperator]) {
		guard let top = pending.popLast() else {
			return
		}
		switch top {
		case .prefix(let entry, let range):
			guard let operand = operands.popLast() else {
				return
			}
			let whole = range.union(operand.expression.range)
			let expression: Expr
			if entry.role == .localizer, let keyword = LocalizerKeyword(rawValue: entry.symbol) {
				let localized = Localized(keyword: keyword, target: operand.expression, keywordRange: range)
				expression = Expr(kind: .localized(localized), range: whole)
			} else {
				let reference = OperatorReference(entry: entry, range: range)
				expression = Expr(kind: .prefix(reference, operand.expression), range: whole)
			}
			operands.append(Operand(expression: expression, isItemTarget: operand.isItemTarget, openChain: nil))
		case .postfix(let operation):
			guard let operand = operands.popLast() else {
				return
			}
			let expression = apply(operation, to: operand.expression)
			operands.append(Operand(expression: expression, isItemTarget: operand.isItemTarget, openChain: nil))
		case .infix(let infix):
			reduceInfix(infix, &operands, &pending)
		}
	}

	private static func reduceInfix(
		_ infix: PendingInfix,
		_ operands: inout [Operand],
		_ pending: inout [PendingOperator]
	) {
		let reference = OperatorReference(entry: infix.entry, range: infix.range)

		if infix.entry.associativity == .list {
			// Every occurrence of the operator directly below belongs to the same list.
			var operatorCount = 1
			while let below = pending.last, case .infix(let other) = below,
				other.entry.symbol == infix.entry.symbol, other.entry.precedence == infix.entry.precedence
			{
				pending.removeLast()
				operatorCount += 1
			}
			let wanted = operatorCount + (infix.lacksRightOperand ? 0 : 1)
			let count = min(wanted, operands.count)
			let members = operands[(operands.count - count)...].map { $0.expression }
			operands.removeLast(count)
			var range = infix.range
			for member in members {
				range = range.union(member.range)
			}
			let expression = Expr(kind: .listInfix(reference, members), range: range)
			operands.append(Operand(expression: expression, isItemTarget: false, openChain: nil))
			return
		}

		guard let right = operands.popLast(), let left = operands.popLast() else {
			return
		}
		let range = left.expression.range.union(right.expression.range)

		if let middle = infix.conditionalMiddle {
			let ternary = Ternary(condition: left.expression, whenTrue: middle, whenFalse: right.expression)
			operands.append(
				Operand(
					expression: Expr(kind: .ternary(ternary), range: range),
					isItemTarget: right.isItemTarget, openChain: nil))
		} else if let kind = infix.assignmentKind {
			let assignment = Assignment(
				kind: kind, target: left.expression, value: right.expression, operatorRange: infix.range)
			operands.append(
				Operand(
					expression: Expr(kind: .assignment(assignment), range: range),
					isItemTarget: left.isItemTarget, openChain: nil))
		} else if let base = infix.assignmentBase {
			let assignment = CompoundAssignment(
				baseOperator: base, target: left.expression, value: right.expression, operatorRange: infix.range)
			operands.append(
				Operand(
					expression: Expr(kind: .compoundAssignment(assignment), range: range),
					isItemTarget: left.isItemTarget, openChain: nil))
		} else if infix.isBinding {
			let binding = Binding(target: left.expression, value: right.expression, operatorRange: infix.range)
			operands.append(
				Operand(
					expression: Expr(kind: .binding(binding), range: range),
					isItemTarget: left.isItemTarget, openChain: nil))
		} else if infix.entry.associativity == .chain {
			var chain = Chain(operands: [left.expression, right.expression], operators: [reference])
			if left.openChain == infix.entry.precedence, case .chain(let earlier) = left.expression.kind {
				chain = earlier
				chain.operands.append(right.expression)
				chain.operators.append(reference)
			}
			operands.append(
				Operand(
					expression: Expr(kind: .chain(chain), range: range),
					isItemTarget: right.isItemTarget, openChain: infix.entry.precedence))
		} else if infix.entry.role == .infixedFunction {
			operands.append(
				Operand(
					expression: infixedFunctionCall(reference, left.expression, right.expression),
					isItemTarget: false, openChain: nil))
		} else {
			operands.append(
				Operand(
					expression: Expr(kind: .infix(reference, left.expression, right.expression), range: range),
					isItemTarget: right.isItemTarget, openChain: nil))
		}
	}

	/// Builds the node for a postfix operation on an expression.
	static func apply(_ operation: PostfixOperation, to expression: Expr) -> Expr {
		switch operation {
		case .symbol(let entry, let range):
			let reference = OperatorReference(entry: entry, range: range)
			return Expr(kind: .postfix(reference, expression), range: expression.range.union(range))
		case .methodCall(let suffix):
			if let qualifier = suffix.qualifier {
				let call = QualifiedMethodCall(
					invocant: expression, qualifier: qualifier, name: suffix.name, nameRange: suffix.nameRange,
					arguments: suffix.arguments)
				return Expr(kind: .qualifiedMethodCall(call), range: expression.range.union(suffix.range))
			}
			let call = MethodCall(
				invocant: expression, name: suffix.name, nameRange: suffix.nameRange, arguments: suffix.arguments)
			return Expr(kind: .methodCall(call), range: expression.range.union(suffix.range))
		case .metaMethodCall(let suffix):
			let call = MethodCall(
				invocant: expression, name: suffix.name, nameRange: suffix.nameRange, arguments: suffix.arguments)
			return Expr(kind: .metaMethodCall(call), range: expression.range.union(suffix.range))
		case .prefixCall(let entry, let range):
			// `$x.:<->` is `-$x`: the operator, applied where a method would be.
			let reference = OperatorReference(entry: entry, range: range)
			return Expr(kind: .prefix(reference, expression), range: expression.range.union(range))
		case .hyperMethodCall(let suffix):
			return hyperMethodCall(suffix, on: expression)
		case .routineCall(let suffix):
			// `$x.&f(1)` is `f($x, 1)`: an ordinary call by name.
			let name = Name(parts: (suffix.qualifier?.name.parts ?? []) + [suffix.name])
			let range = expression.range.union(suffix.range)
			let arguments = ArgumentList(arguments: [.positional(expression)] + suffix.arguments.arguments, range: range)
			let nameStart = suffix.qualifier?.range.lowerBound ?? suffix.nameRange.lowerBound
			let call = Call(name: name, nameRange: SourceRange(nameStart, suffix.nameRange.upperBound), arguments: arguments)
			return Expr(kind: .call(call), range: range)
		case .subscripted(let kind, let index, let range, let adverbs):
			let node = Subscript(base: expression, kind: kind, index: index, bracketRange: range, adverbs: adverbs)
			return Expr(kind: .subscripted(node), range: expression.range.union(range))
		case .invocation(let arguments, let range):
			let node = Invocation(callee: expression, arguments: arguments)
			return Expr(kind: .invocation(node), range: expression.range.union(range))
		case .indirectMethodCall(let name, let arguments, let range):
			let node = IndirectMethodCall(invocant: expression, name: name, arguments: arguments)
			return Expr(kind: .indirectMethodCall(node), range: expression.range.union(range))
		}
	}
}
