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
		/// Set when the operator is a metaoperator; `entry` is then a
		/// made-up entry that says how it binds.
		var meta: MetaInfix? = nil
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
		/// A positional subscript of several dimensions, each of them one
		/// index whatever the program does, as in `@a[1; $i]`: the element
		/// under the first index subscripted with the next, and so on. The
		/// range covers the brackets.
		case nestedSubscripts(indices: [Expr], range: SourceRange)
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
		/// Any other postfix operation applied to every element of the
		/// term, as in `@a»++` and `@a>>[0]`.
		indirect case hyper(PostfixOperation)
		/// Code called with the term as its first argument, written with
		/// `.&` and a block or parentheses, as in `$x.&{ … }` and
		/// `$x.&(&f)(1)`; the range runs from the dot to the end of the
		/// arguments.
		case codeCall(callee: Expr, arguments: ArgumentList, range: SourceRange)
		/// A power written in raised digits after the marks that apply
		/// what follows to every element, as in `@a»²`: the operator `**`
		/// with the number the digits spell; the range covers the digits.
		case power(OperatorEntry, exponent: Expr, range: SourceRange)

		var precedence: Precedence {
			switch self {
			case .symbol(let entry, _): return entry.precedence
			case .hyper(let operation): return operation.precedence
			case .methodCall, .metaMethodCall, .subscripted, .nestedSubscripts, .invocation, .indirectMethodCall, .routineCall,
				.prefixCall, .hyperMethodCall, .codeCall, .power:
				return .methodCall
			}
		}

		var symbol: String {
			switch self {
			case .symbol(let entry, _): return entry.symbol
			case .hyper(let operation): return ">>" + operation.symbol
			case .codeCall: return ".&"
			case .power: return "**"
			case .hyperMethodCall(let suffix): return ">>." + suffix.name
			case .prefixCall(let entry, _): return ".:<" + entry.symbol + ">"
			case .routineCall(let suffix): return ".&" + suffix.name
			case .methodCall(let suffix): return "." + suffix.name
			case .metaMethodCall(let suffix): return ".^" + suffix.name
			case .subscripted(let kind, _, _, _): return kind == .positional ? "[ ]" : "{ }"
			case .nestedSubscripts: return "[ ]"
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
		// A pair written with a colon binds like an item assignment; only
		// where that still belongs to this expression can the pair go to an
		// operator instead of to the subscript in front of it.
		let adverbsReachPrefixes = limit.map { Precedence.itemAssignment > $0 } ?? true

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
				adverbsAreTooLoose: adverbsAreTooLoose, adverbsReachPrefixes: adverbsReachPrefixes)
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
						while pairFollows(at: lexer.position) {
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
				if let left = operands.last?.expression, case .prefix = left.kind {
					noteRangePrecedence(match, left: left)
				}
				lexer.advance(match.length)
				expectsRightOperand = true

				if match.meta != nil {
					pending.append(.infix(try metaPendingInfix(match, range: range)))
					continue parsing
				}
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
					if base.canonicalSymbol == "," {
						// With a target that is no variable the routine of
						// the comma is handed to the library (``commaAssignmentCall``).
						try noteRoutines(of: .plain(base), range: range)
					}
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
						if let slice = Parser.dimensionsAsSlice(target) {
							operands[operands.count - 1].expression = slice
						} else {
							try requireBindable(target)
						}
					}
					// A binding takes a list on its right whatever stands on
					// its left, like a list assignment: `$x := 1, 2` binds
					// both values.
					var infix = PendingInfix(
						entry: entry, range: range, comparisonPrecedence: .listPrefix,
						conditionalMiddle: nil, assignmentKind: nil)
					infix.isBinding = true
					pending.append(.infix(infix))
					continue parsing
				case .comma, .ordinary, .localizer, .infixedFunction, .hyperPrefix:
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
		let expression =
			try sawHyperWhatever ? curryingHyperWhatever(result.expression) : Parser.curryingWhatever(result.expression)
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
		if CharacterClass.isOne(lexer.peek(), of: "[{<«") {
			try parseSubscriptAssignment(operatorStart: operatorStart, operatorRange: operatorRange, into: &operands)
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

	/// Parses a `.=` in front of a subscript, as in `@a .= [1, 2]`; the
	/// cursor is on the opening bracket.
	///
	/// A subscript is applied like a method, so the operator assigns what
	/// the subscript gives to what it was applied to. The node is that
	/// assignment written out, with the left side standing twice in the
	/// tree: as the target and under the subscript. A left side that does
	/// something when it is evaluated therefore does it twice.
	@inline(never)
	mutating func parseSubscriptAssignment(
		operatorStart: Int,
		operatorRange: SourceRange,
		into operands: inout [Operand]
	) throws {
		guard let target = operands.last else {
			throw makeError(.malformed(what: ".="), at: operatorStart)
		}
		let start = lexer.position
		let operation: PostfixOperation
		switch lexer.peek() {
		case "[":
			operation = try parseSubscript(start: start)
		case "{":
			operation = try parseBraceSubscript(start: start)
		case "«":
			operation = try parseGuillemetSubscript(start: start)
		default:
			operation = try parseAngleSubscript(start: start)
		}
		let value = Parser.apply(operation, to: target.expression)
		let whole = target.expression.range.union(SourceRange(operatorStart, lexer.position))
		let assignment = Assignment(
			kind: target.isItemTarget ? .item : .list, target: target.expression, value: value,
			operatorRange: operatorRange)
		operands.removeLast()
		operands.append(
			Operand(
				expression: Expr(kind: .assignment(assignment), range: whole),
				isItemTarget: target.isItemTarget, openChain: nil))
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
	///   - adverbsReachPrefixes: The expression takes a pair written with a colon after an operand, so
	///     one after a subscript under a prefix operator is left for the expression to hand to that operator.
	mutating func parseOperand(
		into operands: inout [Operand],
		pending: inout [PendingOperator],
		afterInfix: Bool,
		leading: TermResult? = nil,
		adverbsAreTooLoose: Bool = false,
		adverbsReachPrefixes: Bool = false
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
					!(adverbsReachPrefixes && Parser.adverbGoesToPrefix(prefixes)),
					Parser.endsWithSeveralDimensions(postfixes)
				{
					lexer.position = probe.position
					try parseDimensionAdverb(onto: &postfixes)
					continue
				}
				if !adverbsAreTooLoose, adverbFollows(at: probe.position),
					!(adverbsReachPrefixes && Parser.adverbGoesToPrefix(prefixes)),
					case .subscripted(let kind, let index, let range, var adverbs)? = postfixes.last
				{
					lexer.position = probe.position
					adverbs.append(try parseColonPair())
					let extended = SourceRange(range.lowerBound, lexer.position)
					postfixes[postfixes.count - 1] = .subscripted(kind: kind, index: index, range: extended, adverbs: adverbs)
					continue
				}
				if case .pair = term.expression.kind, postfixes.isEmpty, pairFollows(at: lexer.position) {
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
			if case .block = term.expression.kind, !postfixes.isEmpty {
				try refuseDoubleClosure(term.expression, calledBy: postfixes)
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

	/// True when the last of the postfixes read so far is a subscript
	/// whose indices or keys are cut by semicolons, in any of the forms
	/// the parser gives it.
	///
	/// A function of its own for the reason ``endsWithMethodCall(_:)`` is.
	@inline(never)
	static func endsWithSeveralDimensions(_ postfixes: [PostfixOperation]) -> Bool {
		switch postfixes.last {
		case .nestedSubscripts?:
			return true
		case .routineCall(let suffix)?:
			return isDimensionCall(suffix)
		default:
			return false
		}
	}

	/// True for the call a subscript with several dimensions was turned
	/// into. No program can write that call: the name range is empty only
	/// when the brackets stood for it.
	static func isDimensionCall(_ suffix: MethodCallSuffix) -> Bool {
		guard suffix.qualifier == nil, suffix.nameRange.count == 0 else {
			return false
		}
		return suffix.name == dimensionedElementRoutineName || suffix.name == dimensionedKeyRoutineName
	}

	/// Reads one adverb after a subscript with several dimensions, the
	/// last of the postfixes; the cursor is on the colon.
	///
	/// With an adverb what the dimensions give is known only when the
	/// program runs, also when every dimension is one index: the subscript
	/// becomes the call of the routine of the library, and each adverb an
	/// argument passed to it by name.
	///
	/// A function of its own for the reason ``endsWithMethodCall(_:)`` is.
	@inline(never)
	mutating func parseDimensionAdverb(onto postfixes: inout [PostfixOperation]) throws {
		var suffix: MethodCallSuffix
		switch postfixes.last {
		case .nestedSubscripts(let indices, let range)?:
			let arguments = ArgumentList(arguments: indices.map { Argument.positional($0) }, range: range)
			suffix = MethodCallSuffix(
				name: Parser.dimensionedElementRoutineName, nameRange: SourceRange(range.lowerBound, range.lowerBound),
				arguments: arguments, range: range)
		case .routineCall(let call)?:
			suffix = call
		default:
			return
		}
		let adverb = try parseColonPair()
		suffix.arguments.arguments.append(
			.named(NamedArgument(name: adverb.key, nameRange: adverb.keyRange, value: adverb.value)))
		suffix.range = SourceRange(suffix.range.lowerBound, lexer.position)
		suffix.arguments.range = suffix.range
		postfixes[postfixes.count - 1] = .routineCall(suffix)
	}

	/// The plain subscript that stands for a subscript with several
	/// dimensions on the left of `:=`, or nil when the expression is no
	/// such subscript.
	///
	/// What several dimensions pick is a list of elements, and a list of
	/// elements takes no binding. The refusal belongs to the running
	/// program and names the type of what is subscripted, like the one for
	/// a subscript that holds the star: so the star is what the dimensions
	/// are replaced with, and the code generator needs no case of its own.
	/// Dimensions that are each one index never get here; they are
	/// subscripts one on the other.
	@inline(never)
	static func dimensionsAsSlice(_ target: Expr) -> Expr? {
		guard case .call(let call) = target.kind, call.hasInvocantArgument, call.nameRange.count == 0,
			call.name.parts.count == 1, case .positional(let base)? = call.arguments.arguments.first
		else {
			return nil
		}
		let kind: SubscriptKind
		switch call.name.text {
		case dimensionedElementRoutineName:
			kind = .positional
		case dimensionedKeyRoutineName:
			kind = .associative
		default:
			return nil
		}
		let brackets = SourceRange(base.range.upperBound, target.range.upperBound)
		let star = Expr(kind: .term("*"), range: brackets)
		let node = Subscript(base: base, kind: kind, index: star, bracketRange: brackets)
		return Expr(kind: .subscripted(node), range: target.range)
	}

	/// The node for a subscript of several dimensions that are each one
	/// index: a subscript for every dimension, each on the one before it.
	/// Written that way the element is read, assigned to, bound and made
	/// when it is missing like any element of a nested array.
	/// - Parameters:
	///   - indices: The indices, at least two.
	///   - bracketRange: The source covered by the brackets.
	///   - expression: What is subscripted.
	@inline(never)
	static func nestedSubscripts(_ indices: [Expr], bracketRange: SourceRange, on expression: Expr) -> Expr {
		var result = expression
		for (level, index) in indices.enumerated() {
			// Every level but the last ends at its index, so that no two
			// nodes cover the same source.
			let end = level == indices.count - 1 ? bracketRange.upperBound : index.range.upperBound
			let covered = SourceRange(bracketRange.lowerBound, end)
			let node = Subscript(base: result, kind: .positional, index: index, bracketRange: covered)
			result = Expr(kind: .subscripted(node), range: expression.range.union(covered))
		}
		return result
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

	/// True when a pair written with a colon after the operand of these
	/// prefix operators belongs to one of them and not to the subscript it
	/// stands after, as in `!%h<a>:exists`.
	///
	/// The pair binds like an item assignment, so it goes to the loosest
	/// operation that binds tighter than that: with a prefix operator of
	/// such a precedence in front of the term, that is the prefix. After a
	/// loose prefix such as `so` the subscript keeps the pair. `temp` and
	/// `let` make no call that could carry the pair, so the subscript
	/// keeps it there as well.
	///
	/// A function of its own: the case is rare, and `parseOperand` stays
	/// on the stack through every nested term.
	@inline(never)
	static func adverbGoesToPrefix(_ prefixes: [PendingPrefix]) -> Bool {
		return prefixes.contains { $0.entry.precedence > .itemAssignment && $0.entry.role != .localizer }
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
			return hyperPrefix(match.entry, start: start, end: end)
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
		/// Set when the operator is a metaoperator; `entry` is then a
		/// made-up entry whose symbol is the operator as written.
		var meta: MetaInfix? = nil
	}

	/// The infix operator that starts at `position`: the longest symbol of
	/// the table and, directly after it, the `=` that turns it into an
	/// assignment operator; or a metaoperator.
	/// - Parameter reportingRefusals: True where an infix operator is
	///   consumed: a metaoperator that cannot be is then found and carries
	///   the reason. Where the text is only looked at to tell an operator
	///   from a term, such a form is no operator.
	func infixOperator(at position: Int, reportingRefusals: Bool = false) -> InfixMatch? {
		let first = lexer.scalar(at: position)
		if let stopper = expressionStopper, first == stopper {
			// The character closes what the expression stands in.
			return nil
		}
		if Parser.opensMetaoperator(first, lexer.scalar(at: position + 1)) {
			return spelledInfixOperator(at: position, reportingRefusals: reportingRefusals)
		}
		guard let match = tableInfix(at: position) else {
			return nil
		}
		let entry = match.entry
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
			pairFollows(at: lexer.position), let comma = operators.entry(.infix, ",")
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
		guard let match = infixOperator(at: position, reportingRefusals: true) else {
			if lexer.peek() == "[" {
				// Where an operator is expected, a bracket holds one. A
				// subscript that was meant stands directly after its term.
				if infixOperator(at: position + 1) != nil {
					throw notYetImplemented("Infix operators in brackets", at: position)
				}
				throw makeError(.missing(what: "infix inside []"), at: position + 1)
			}
			return nil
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

	/// The operators that make a range, and what the prefix operators
	/// often meant for the whole range are said to do.
	static let rangeSymbols: Set<String> = ["..", "^..", "..^", "^..^"]
	static let rangePrefixActions = ["|": "apply a Slip flattener to", "~": "stringify"]

	/// Warns about `|` or `~` in front of the left end of a range, as in
	/// `|1..3`: a prefix operator binds tighter than the range, so it
	/// applies to the end and not to the range. Called when the infix
	/// operator is taken, with its whole left operand on top of the
	/// operands. Where warnings are fatal this is an error.
	/// - Parameter match: The infix operator: a range operator, as it is,
	///   negated or with its operands the other way round, or any other.
	@inline(never)
	mutating func noteRangePrecedence(_ match: InfixMatch, left: Expr) {
		var shape = match.meta?.shape ?? .plain(match.entry)
		var isWrapped = true
		while isWrapped {
			switch shape {
			case .negated(let inner), .reversed(let inner):
				shape = inner
			default:
				isWrapped = false
			}
		}
		guard match.assignmentBase == nil, case .plain(let entry) = shape, entry.role == .ordinary,
			Parser.rangeSymbols.contains(entry.symbol), case .prefix(let reference, _) = left.kind,
			let action = Parser.rangePrefixActions[reference.canonicalSymbol]
		else {
			return
		}
		let diagnostic = makeError(.rangePrecedence(action: action), at: left.range.lowerBound)
		if worriesAreFatal {
			sorrows.append(diagnostic)
		} else {
			worries.append(diagnostic)
		}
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
			} else if entry.role == .hyperPrefix {
				expression = hyperPrefixCall(entry, range: range, on: operand.expression)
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

	/// Whether an expression is a variable written by its name.
	static func isPlainVariable(_ expression: Expr) -> Bool {
		if case .variable = expression.kind {
			return true
		}
		return false
	}

	/// The node for `target ,= value` where the target is no variable, as
	/// in `$o.items ,= 1` and `[] ,= 42`.
	///
	/// The node of an assignment operator writes its target out twice,
	/// once to read and once to store, which only a variable can be
	/// without being computed twice. Any other target is handed to the
	/// routine the library makes for an assignment operator: it gets the
	/// target once, as the container or the list it is, and assigns to it
	/// the list of the target and the value.
	@inline(never)
	static func commaAssignmentCall(
		_ base: OperatorReference,
		_ target: Expr,
		_ value: Expr,
		operatorRange: SourceRange
	) -> Expr {
		let routine = routineValue(base.routineName, range: base.range)
		let callee = libraryCall(assigningRoutineName, [.positional(routine)], range: operatorRange)
		let range = target.range.union(value.range)
		let arguments = ArgumentList(arguments: [.positional(target), .positional(value)], range: range)
		return Expr(kind: .invocation(Invocation(callee: callee, arguments: arguments)), range: range)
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
			var expression = Expr(kind: .listInfix(reference, members), range: range)
			if let meta = infix.meta {
				expression = applyMeta(
					meta.shape, to: members, itemTargets: members.map { _ in false }, operatorRange: infix.range,
					range: range)
			}
			operands.append(Operand(expression: expression, isItemTarget: false, openChain: nil))
			return
		}

		guard let right = operands.popLast(), let left = operands.popLast() else {
			return
		}
		let range = left.expression.range.union(right.expression.range)

		if let meta = infix.meta {
			operands.append(metaOperand(meta, infix, left, right))
		} else if infix.entry.associativity == .chain && isOpenMetaChain(left, infix.entry.precedence) {
			// A comparison of the table after one made from a metaoperator
			// goes on in the form that one started.
			operands.append(chained(routineValue(reference.routineName, range: infix.range), infix, left, right))
		} else if let middle = infix.conditionalMiddle {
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
		} else if let base = infix.assignmentBase, base.canonicalSymbol == ",", !Parser.isPlainVariable(left.expression) {
			operands.append(
				Operand(
					expression: commaAssignmentCall(base, left.expression, right.expression, operatorRange: infix.range),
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
		case .hyper(let operation):
			return hyperPostfix(operation, on: expression)
		case .codeCall(let callee, let arguments, let range):
			// `$x.&{ … }(1)` calls the block with `$x` and 1.
			let whole = expression.range.union(range)
			let passed = ArgumentList(arguments: [.positional(expression)] + arguments.arguments, range: whole)
			let node = Invocation(callee: callee, arguments: passed, hasInvocantArgument: true)
			return Expr(kind: .invocation(node), range: whole)
		case .power(let entry, let exponent, let range):
			let reference = OperatorReference(entry: entry, range: range)
			return Expr(kind: .infix(reference, expression, exponent), range: expression.range.union(range))
		case .routineCall(let suffix):
			// `$x.&f(1)` is `f($x, 1)`: an ordinary call by name.
			let name = Name(parts: (suffix.qualifier?.name.parts ?? []) + [suffix.name])
			let range = expression.range.union(suffix.range)
			let arguments = ArgumentList(arguments: [.positional(expression)] + suffix.arguments.arguments, range: range)
			let nameStart = suffix.qualifier?.range.lowerBound ?? suffix.nameRange.lowerBound
			let call = Call(
				name: name, nameRange: SourceRange(nameStart, suffix.nameRange.upperBound), arguments: arguments,
				hasInvocantArgument: true)
			return Expr(kind: .call(call), range: range)
		case .subscripted(let kind, let index, let range, let adverbs):
			let node = Subscript(base: expression, kind: kind, index: index, bracketRange: range, adverbs: adverbs)
			return Expr(kind: .subscripted(node), range: expression.range.union(range))
		case .nestedSubscripts(let indices, let range):
			return nestedSubscripts(indices, bracketRange: range, on: expression)
		case .invocation(let arguments, let range):
			let node = Invocation(callee: expression, arguments: arguments)
			return Expr(kind: .invocation(node), range: expression.range.union(range))
		case .indirectMethodCall(let name, let arguments, let range):
			let node = IndirectMethodCall(invocant: expression, name: name, arguments: arguments)
			return Expr(kind: .indirectMethodCall(node), range: expression.range.union(range))
		}
	}
}
