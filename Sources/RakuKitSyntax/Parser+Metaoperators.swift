// Metaoperators: operators made from other operators, as in `R-`, `X+`,
// `!eq`, `»+«` and `[R-]=`, and the marks that apply a prefix or a postfix
// operator to every element.
//
// The tree holds no node for any of them. A form that only reorders its
// operands is written out as the operator it stands for (`a R- b` is
// `b - a`). Every other form is a call: routines of the library make the
// routine of the metaoperator from the routine of the operator underneath,
// and that is called with the operands, so `a X+ b` reads
// `METAOP_CROSS(&infix:<+>, &METAOP_REDUCE_LEFT)(a, b)`.
//
// Everything here is seldom written and is kept out of the frames of the
// expression parser, like the forms in `Parser+Operators.swift`.

/// How a metaoperator is put together, outermost part first.
indirect enum MetaShape {
	/// An operator of the table, or a routine named in square brackets.
	case plain(OperatorEntry)
	/// `!op`: the opposite truth value.
	case negated(MetaShape)
	/// `Rop`: the operands the other way round.
	case reversed(MetaShape)
	/// `Xop`: the operator applied to every combination of elements.
	case cross(MetaShape)
	/// `Zop`: the operator applied to the elements pairwise.
	case zip(MetaShape)
	/// `»op«` and its variants: the operator applied element by element.
	/// A side whose marks point away from the operator may be shorter
	/// than the other and is then repeated.
	case hyper(MetaShape, dwimLeft: Bool, dwimRight: Bool)
	/// `op=`: the result is assigned to the left operand.
	case assigning(MetaShape)
}

/// What the expression parser carries along for an infix operator that is
/// a metaoperator. A reference, so that it adds one word to the values the
/// parser keeps in its frames.
final class MetaInfix {
	let shape: MetaShape
	/// The right side takes a whole list, down to the next loose operator.
	let takesList: Bool
	/// Why the form cannot be: reported when the operator is consumed,
	/// since an operator is looked at more often than that.
	let refusal: SyntaxError.Kind?

	init(shape: MetaShape, takesList: Bool, refusal: SyntaxError.Kind?) {
		self.shape = shape
		self.takesList = takesList
		self.refusal = refusal
	}
}

extension Parser {
	// MARK: Reading an infix operator with its metaoperators

	/// An infix operator as it is spelled, metaoperators included.
	struct InfixSpelling {
		var shape: MetaShape
		/// The operator as the expression parser weighs it; for a
		/// metaoperator a made-up entry whose symbol is the text as written.
		var entry: OperatorEntry
		var length: Int
		/// False for an operator of the table, alone, in square brackets
		/// or with the `=` of an assignment operator after it.
		var isMeta: Bool
		/// The operator of the table in front of the `=` of an assignment operator.
		var assignmentBase: OperatorEntry? = nil
		/// The spelling ends in the `=` of an assignment operator whose
		/// operator binds no tighter than the comma.
		var takesList = false
		var refusal: SyntaxError.Kind? = nil
	}

	/// True when an infix operator that starts with these two scalars may
	/// be more than a symbol of the table.
	static func opensMetaoperator(_ first: Unicode.Scalar, _ second: Unicode.Scalar) -> Bool {
		switch first {
		case "[", "R", "S", "X", "Z", "«", "»":
			return true
		case "!":
			return second != "!"
		case "<", ">":
			return second == first
		default:
			return false
		}
	}

	/// The marks of a hyper operator at `index`: how many scalars they
	/// take (zero when none stand there) and whether they point left.
	func hyperMarks(at index: Int) -> (length: Int, pointsLeft: Bool) {
		let first = lexer.scalar(at: index)
		switch first {
		case "«":
			return (1, true)
		case "»":
			return (1, false)
		case "<", ">":
			return lexer.scalar(at: index + 1) == first ? (2, first == "<") : (0, false)
		default:
			return (0, false)
		}
	}

	/// The infix operator at `position` where the first scalars allow a
	/// metaoperator.
	/// - Parameter reportingRefusals: False where the text is only looked
	///   at to tell an operator from a term: a form that cannot be is then
	///   not seen, and neither is one that starts like a term (a negation,
	///   which starts like a prefix operator, and a hyper operator that
	///   starts like a list of words).
	@inline(never)
	func spelledInfixOperator(at position: Int, reportingRefusals: Bool) -> InfixMatch? {
		guard let spelling = infixSpelling(at: position, lenient: !reportingRefusals) else {
			return nil
		}
		var match = InfixMatch(entry: spelling.entry, length: spelling.length, assignmentBase: spelling.assignmentBase)
		if spelling.isMeta {
			match.meta = MetaInfix(shape: spelling.shape, takesList: spelling.takesList, refusal: spelling.refusal)
		}
		return match
	}

	/// The longest symbol of the table at `position`, unless it is the
	/// start of the arrow of a block.
	/// - Parameter end: An offset the symbol must not reach past, where
	///   the marks that close a hyper operator stand; the readers of
	///   metaoperators hand it down to the operator underneath.
	func tableInfix(at position: Int, endingBy end: Int? = nil) -> OperatorTable.Match? {
		guard var match = operators.longestMatch(.infix, in: lexer.scalars, at: position) else {
			return nil
		}
		var scanLimit = infixScanLimit
		if let end, end < (scanLimit ?? Int.max) {
			scanLimit = end
		}
		if let limit = scanLimit, position + match.length > limit {
			// The symbol ends where the brackets around it close: in
			// `infix:<!==>` the operator is `==`, not the `==>` that the
			// closing bracket would complete.
			var shorter: OperatorTable.Match? = nil
			var length = limit - position
			while length > 0 {
				if let entry = operators.entry(.infix, lexer.source.text(in: position..<(position + length))) {
					shorter = OperatorTable.Match(entry: entry, length: length)
					break
				}
				length -= 1
			}
			guard let shorter else {
				return nil
			}
			match = shorter
		}
		// A minus directly in front of `>` is the arrow of a block with
		// parameters, as in `if $x -> $v { }`, and ends the expression; in
		// front of `>>` it is the operand of a hyper operator.
		if match.entry.symbol == "-" && lexer.scalar(at: position + 1) == ">" && lexer.scalar(at: position + 2) != ">" {
			return nil
		}
		// `<->` is the arrow of a block that may write to its parameters,
		// not a comparison with a negated block.
		if lexer.scalar(at: position) == "<" && lexer.scalar(at: position + 1) == "-"
			&& lexer.scalar(at: position + 2) == ">"
		{
			return nil
		}
		return match
	}

	/// Reads an infix operator and, directly after it, the `=` that turns
	/// it into an assignment operator.
	func infixSpelling(at position: Int, lenient: Bool, endingBy end: Int? = nil) -> InfixSpelling? {
		// The readers of metaoperators come back here for the operator
		// underneath, once for every mark and every bracket in a row.
		// None of them can throw, so a row too long for the stack reads
		// as no operator, and the next place that can report does.
		if nesting.refuses() {
			return nil
		}
		guard let spelling = infixCore(at: position, lenient: lenient, endingBy: end) else {
			return nil
		}
		guard lexer.scalar(at: position + spelling.length) == "=", position + spelling.length < (end ?? Int.max) else {
			return spelling
		}
		if spelling.assignmentBase != nil {
			return spelling
		}
		if case .assigning = spelling.shape {
			return spelling
		}
		if !spelling.isMeta {
			// The operators with a node of their own stay as they are. `:=`
			// is among the takers although it has one: `:==` must be
			// refused as an assignment operator, not read as a binding to
			// nothing.
			let role = spelling.entry.role
			guard role == .ordinary || role == .comma || role == .binding || role == .infixedFunction else {
				return spelling
			}
		}
		return assigning(spelling, at: position)
	}

	/// The assignment operator made from a spelling and the `=` after it.
	func assigning(_ base: InfixSpelling, at position: Int) -> InfixSpelling {
		let length = base.length + 1
		// A routine in brackets has no operator the tree could name, so it
		// is assigned through the library like a metaoperator.
		let isMeta = base.isMeta || base.entry.role == .infixedFunction
		let symbol = isMeta ? lexer.source.text(in: position..<(position + length)) : base.entry.symbol + "="
		let entry = OperatorEntry(category: .infix, symbol: symbol, precedence: .itemAssignment, associativity: .right)
		var result = InfixSpelling(shape: .assigning(base.shape), entry: entry, length: length, isMeta: isMeta)
		result.assignmentBase = isMeta ? nil : base.entry
		result.takesList = !(base.entry.precedence > .comma)
		result.refusal = base.refusal
		if isMeta, result.refusal == nil, !base.entry.traits.isDisjoint(with: [.fiddly, .diffy]) {
			result.refusal = .cannotMeta(
				meta: "assign", symbol: base.entry.symbol, dba: "", reason: "too fiddly or diffy")
		}
		return result
	}

	/// Reads an infix operator without the `=` of an assignment operator
	/// after it: the longest of a symbol of the table and a metaoperator.
	func infixCore(at position: Int, lenient: Bool, endingBy end: Int? = nil) -> InfixSpelling? {
		let first = lexer.scalar(at: position)
		if first == "[" {
			return bracketedInfix(at: position, lenient: lenient, endingBy: end)
		}
		var best: InfixSpelling? = nil
		if let match = tableInfix(at: position, endingBy: end) {
			best = InfixSpelling(shape: .plain(match.entry), entry: match.entry, length: match.length, isMeta: false)
		}
		var candidate: InfixSpelling? = nil
		switch first {
		case "!":
			// `!!` is the second half of the conditional operator.
			if !lenient && lexer.scalar(at: position + 1) != "!" {
				candidate = prefixedInfix(first, at: position, lenient: lenient, endingBy: end)
			}
		case "R", "S", "X", "Z":
			candidate = prefixedInfix(first, at: position, lenient: lenient, endingBy: end)
		case "»", ">":
			candidate = hyperInfix(at: position, lenient: lenient, endingBy: end)
		case "«", "<":
			// Where a term may stand as well, these open a list of words.
			if !lenient {
				candidate = hyperInfix(at: position, lenient: lenient, endingBy: end)
			}
		default:
			break
		}
		if let candidate, candidate.length > (best?.length ?? 0), !lenient || candidate.refusal == nil {
			return candidate
		}
		return best
	}

	/// Reads an infix operator in square brackets: that operator, with
	/// its precedence. The brackets may be doubled and so on.
	func bracketedInfix(at position: Int, lenient: Bool, endingBy end: Int? = nil) -> InfixSpelling? {
		if lexer.scalar(at: position + 1) == "&" {
			guard let match = infixedFunction(at: position) else {
				return nil
			}
			return InfixSpelling(shape: .plain(match.entry), entry: match.entry, length: match.length, isMeta: false)
		}
		guard var inner = infixSpelling(at: position + 1, lenient: lenient, endingBy: end.map { $0 - 1 }),
			lexer.scalar(at: position + 1 + inner.length) == "]"
		else {
			return nil
		}
		if !inner.isMeta && inner.assignmentBase == nil {
			// Of the operators with syntax of their own only the plain
			// assignment and the comma can stand in brackets.
			let role = inner.entry.role
			let isPlain = role == .ordinary || role == .infixedFunction
			guard role == .assignment || role == .comma || (isPlain && !inner.entry.traits.contains(.fiddly)) else {
				return nil
			}
		}
		inner.length += 2
		return inner
	}

	/// Reads a metaoperator written as a mark in front of an operator:
	/// `!`, `R`, `S`, `X` or `Z`.
	func prefixedInfix(_ mark: Unicode.Scalar, at position: Int, lenient: Bool, endingBy end: Int? = nil) -> InfixSpelling? {
		guard let inner = infixSpelling(at: position + 1, lenient: lenient, endingBy: end) else {
			return nil
		}
		let length = inner.length + 1
		if !inner.isMeta, inner.entry.role == .methodCall || inner.entry.role == .methodCallAssignment,
			CharacterClass.isIdentifierStart(lexer.scalar(at: position + length))
		{
			// A name with a dot and a method after it, as in `X.new`.
			return nil
		}
		var result = inner
		result.length = length
		result.isMeta = true
		result.assignmentBase = nil
		result.takesList = false
		result.refusal = inner.refusal ?? metaRefusal(mark, on: inner)
		let symbol = lexer.source.text(in: position..<(position + length))
		switch mark {
		case "X", "Z":
			// Whatever the operator underneath, the result is a list operator.
			result.entry = OperatorEntry(category: .infix, symbol: symbol, precedence: .listInfix, associativity: .list)
			result.shape = mark == "X" ? .cross(inner.shape) : .zip(inner.shape)
			return result
		case "R":
			result.shape = .reversed(inner.shape)
			if inner.entry.associativity == .left {
				result.entry.associativity = .right
			} else if inner.entry.associativity == .right {
				result.entry.associativity = .left
			}
		case "!":
			result.shape = .negated(inner.shape)
		default:
			// `S` only says that the operands are computed in order, which
			// they always are: the operator underneath is applied as it is.
			break
		}
		result.entry.symbol = symbol
		result.entry.aliasOf = nil
		result.entry.role = .ordinary
		return result
	}

	/// Reads a hyper operator: an infix operator between two marks, each
	/// a guillemet or doubled angle brackets, pointing either way.
	func hyperInfix(at position: Int, lenient: Bool, endingBy end: Int? = nil) -> InfixSpelling? {
		let open = hyperMarks(at: position)
		guard open.length > 0 else {
			return nil
		}
		let start = position + open.length
		guard var inner = infixSpelling(at: start, lenient: lenient, endingBy: end.map({ $0 - open.length })) else {
			return nil
		}
		if hyperMarks(at: start + inner.length).length != open.length {
			// The longest operator may have taken what closes the form:
			// `>>+>>` holds the symbol `+>`, and `<<R~<<` the symbol `~<`
			// under the reversal. The longest reading that ends where
			// closing marks stand is the one meant.
			var shorter: InfixSpelling? = nil
			var close = start + inner.length - 1
			while close > start {
				if hyperMarks(at: close).length == open.length,
					let spelling = infixSpelling(at: start, lenient: lenient, endingBy: close),
					start + spelling.length == close
				{
					shorter = spelling
					break
				}
				close -= 1
			}
			guard let shorter else {
				return nil
			}
			inner = shorter
		}
		let close = hyperMarks(at: start + inner.length)
		let length = open.length + inner.length + close.length
		if let end, position + length > end {
			return nil
		}
		var result = inner
		result.length = length
		result.isMeta = true
		result.assignmentBase = nil
		result.takesList = false
		result.refusal = inner.refusal ?? metaRefusal("»", on: inner)
		result.shape = .hyper(inner.shape, dwimLeft: open.pointsLeft, dwimRight: !close.pointsLeft)
		result.entry.symbol = lexer.source.text(in: position..<(position + length))
		result.entry.aliasOf = nil
		result.entry.role = .ordinary
		return result
	}

	/// Why a metaoperator cannot be made from an operator: an operator
	/// with syntax of its own takes none, and only an operator that gives
	/// a truth value can be negated. Nil when it can be made.
	/// - Parameters:
	///   - mark: The letter or mark of the metaoperator; `»` for a hyper operator.
	///   - inner: The operator it is made from.
	func metaRefusal(_ mark: Unicode.Scalar, on inner: InfixSpelling) -> SyntaxError.Kind? {
		var symbol = inner.entry.symbol
		var level = operators.levels.first { $0.precedence == inner.entry.precedence }?.name ?? ""
		var isFiddly = inner.entry.traits.contains(.fiddly)
		if case .assigning = inner.shape {
			// An assignment operator that takes a list on its right has
			// syntax of its own; one that takes a single value has not.
			isFiddly = inner.takesList
			symbol = "="
			level = "list assignment"
		} else if !inner.isMeta {
			switch inner.entry.role {
			case .assignment:
				// The plain assignment still takes these: `X=` and `Z=`
				// assign pairwise, `R=` assigns leftwards.
				isFiddly = false
			case .binding:
				level = mark == "X" || mark == "Z" ? "list-infix" : "list assignment"
			case .methodCall, .methodCallAssignment:
				level = "dotty-infix"
			case .conditional:
				level = "ternary"
			default:
				break
			}
		}
		let reason: String
		if isFiddly {
			reason = "too fiddly"
		} else if mark == "!" && !inner.entry.traits.contains(.iffy) {
			reason = "not iffy enough"
		} else {
			return nil
		}
		let meta: String
		switch mark {
		case "!": meta = "negate"
		case "R": meta = "reverse the args of"
		case "S": meta = "sequence the args of"
		case "X": meta = "cross with"
		case "Z": meta = "zip with"
		default: meta = "hyper with"
		}
		return .cannotMeta(meta: meta, symbol: symbol, dba: level, reason: reason)
	}

	/// Reports a metaoperator that cannot be; the cursor is just past it.
	///
	/// A dot with space after it and no name is how other languages join
	/// two strings, with or without a metaoperator in front of the dot.
	/// - Parameter start: Where the operator starts.
	@inline(never)
	func refuseMetaoperator(_ refusal: SyntaxError.Kind, at start: Int) throws {
		if case .cannotMeta(_, let symbol, _, _) = refusal, symbol == "." {
			var probe = lexer
			let skipped = try probe.skipWhitespace()
			if skipped && probe.peekIdentifier() == nil {
				throw makeError(
					.obsolete(old: ". to concatenate strings", replacement: "~", when: "in Raku"), at: lexer.position)
			}
		}
		throw makeError(refusal, at: start)
	}

	/// Tells the scopes that the routines a metaoperator is made from are
	/// used here. The nodes for them are built later, when the operands
	/// are known, by functions that see no scope; a routine that is a
	/// variable of an outer scope must be recorded as used where the
	/// operator stands.
	@inline(never)
	mutating func noteRoutines(of shape: MetaShape, range: SourceRange) throws {
		switch shape {
		case .plain(let entry):
			let name = entry.role == .infixedFunction ? Parser.infixedFunctionName(entry.symbol) : entry.routineName
			_ = try variableReference(Variable(sigil: .code, name: name, range: range))
		case .negated(let inner), .reversed(let inner), .cross(let inner), .zip(let inner), .assigning(let inner),
			.hyper(let inner, _, _):
			try noteRoutines(of: inner, range: range)
		}
	}

	/// The waiting operator for a metaoperator that was just consumed.
	@inline(never)
	mutating func metaPendingInfix(_ match: InfixMatch, range: SourceRange) throws -> PendingInfix {
		var infix = PendingInfix(
			entry: match.entry, range: range, comparisonPrecedence: match.entry.precedence,
			conditionalMiddle: nil, assignmentKind: nil)
		guard let meta = match.meta else {
			return infix
		}
		if let refusal = meta.refusal {
			try refuseMetaoperator(refusal, at: range.lowerBound)
		}
		try noteRoutines(of: meta.shape, range: range)
		if meta.takesList {
			infix.comparisonPrecedence = .listPrefix
		}
		infix.meta = meta
		return infix
	}

	// MARK: The routine of a metaoperator

	/// The routines of the library that make the routine of a
	/// metaoperator from the routine of the operator underneath.
	static let reversingRoutineName = "METAOP_REVERSE"
	static let crossRoutineName = "METAOP_CROSS"
	static let zipRoutineName = "METAOP_ZIP"
	static let hyperRoutineName = "METAOP_HYPER"
	static let assigningRoutineName = "METAOP_ASSIGN"
	/// The routine of the library that compares neighbours: it is called
	/// with operands and the routines between them in turn, as in
	/// `METAOP_CHAIN(a, &op1, b, &op2, c)`.
	static let chainRoutineName = "METAOP_CHAIN"
	/// The routines of the library that apply a prefix or a postfix
	/// operator, or any routine of one argument, to every element.
	static let hyperPrefixRoutineName = "METAOP_HYPER_PREFIX"
	static let hyperPostfixRoutineName = "METAOP_HYPER_POSTFIX"
	static let hyperApplyRoutineName = "METAOP_HYPER_APPLY"
	/// The routine of the library that makes a call on every element and
	/// is told what is called, so that it can say itself whether the call
	/// asks about a list as a whole or reaches into nested lists.
	static let hyperCalledRoutineName = "METAOP_HYPER_CALLED"

	/// A routine by its name, as a value.
	static func routineValue(_ name: String, range: SourceRange) -> Expr {
		return Expr(kind: .variable(Variable(sigil: .code, name: name, range: range)), range: range)
	}

	/// A call of a routine of the library by its name.
	static func libraryCall(_ name: String, _ arguments: [Argument], range: SourceRange) -> Expr {
		let call = Call(name: Name(name), nameRange: range, arguments: ArgumentList(arguments: arguments, range: range))
		return Expr(kind: .call(call), range: range)
	}

	/// The name of the routine that reduces a list with a metaoperator,
	/// which depends on how the metaoperator associates.
	static func reducerName(forShape shape: MetaShape) -> String {
		switch shape {
		case .plain(let entry):
			return reducerName(for: entry)
		case .negated(let inner), .assigning(let inner), .hyper(let inner, _, _):
			return reducerName(forShape: inner)
		case .reversed(let inner):
			let name = reducerName(forShape: inner)
			if name == "METAOP_REDUCE_LEFT" {
				return "METAOP_REDUCE_RIGHT"
			}
			return name == "METAOP_REDUCE_RIGHT" ? "METAOP_REDUCE_LEFT" : name
		case .cross, .zip:
			return "METAOP_REDUCE_LISTINFIX"
		}
	}

	/// An expression whose value is the routine of a metaoperator.
	///
	/// Each layer is a call of a routine of the library with the routine
	/// of the layer underneath. A cross and a zip also get the routine
	/// that reduces a list with the operator underneath, for the case of
	/// more than two lists; a hyper operator is told by name
	/// (`dwim-left`, `dwim-right`) which sides may be repeated.
	/// - Parameters:
	///   - range: The source of the operator.
	///   - delayed: Some operands were written out as code to be called
	///     when the operator needs their value (``delayingOperands(_:under:operatorRange:)``).
	///     An operator that does not compute all its operands is then
	///     named by ``delayedRoutineName``, called with its symbol: the
	///     routine that gives knows about such code. The operators that
	///     hand a topic to their right side call code as it is.
	@inline(never)
	static func metaRoutine(_ shape: MetaShape, range: SourceRange, delayed: Bool = false) -> Expr {
		switch shape {
		case .plain(let entry):
			if delayed, entry.role != .infixedFunction, delayedOperand(of: entry, at: nil) == .value {
				let symbol = Expr(kind: .string(entry.canonicalSymbol), range: range)
				return libraryCall(delayedRoutineName, [.positional(symbol)], range: range)
			}
			let name = entry.role == .infixedFunction ? infixedFunctionName(entry.symbol) : entry.routineName
			return routineValue(name, range: range)
		case .negated(let inner):
			return libraryCall(
				negatingRoutineName, [.positional(metaRoutine(inner, range: range, delayed: delayed))], range: range)
		case .reversed(let inner):
			return libraryCall(
				reversingRoutineName, [.positional(metaRoutine(inner, range: range, delayed: delayed))], range: range)
		case .assigning(let inner):
			return libraryCall(assigningRoutineName, [.positional(metaRoutine(inner, range: range))], range: range)
		case .cross(let inner), .zip(let inner):
			var name = zipRoutineName
			if case .cross = shape {
				name = crossRoutineName
			}
			let reducer = routineValue(reducerName(forShape: inner), range: range)
			return libraryCall(
				name, [.positional(metaRoutine(inner, range: range, delayed: delayed)), .positional(reducer)],
				range: range)
		case .hyper(let inner, let dwimLeft, let dwimRight):
			var arguments = [Argument.positional(metaRoutine(inner, range: range))]
			let yes = Expr(kind: .termName(Name("True")), range: range)
			if dwimLeft {
				arguments.append(.named(NamedArgument(name: "dwim-left", nameRange: range, value: yes)))
			}
			if dwimRight {
				arguments.append(.named(NamedArgument(name: "dwim-right", nameRange: range, value: yes)))
			}
			return libraryCall(hyperRoutineName, arguments, range: range)
		}
	}

	// MARK: Operands computed only when they are needed
	//
	// `0 && f()` does not call `f`. Under a cross or a zip the operator is
	// a routine and gets values, so an operand that must not be computed
	// ahead is written out as code: a routine without parameters whose
	// body is the operand, which the operator calls when it needs the
	// value. Only the elements of a list written in parentheses are
	// treated so, each on its own: `0 Xand (f(), g())` calls neither. Any
	// other operand is one value, computed where it stands.

	/// The routine of the library that gives, for the symbol of an
	/// operator that does not compute all its operands, the routine that
	/// applies it to operands of which some are code to be called for
	/// their value.
	static let delayedRoutineName = "METAOP_THUNKED"

	/// What an operand becomes that an operator computes only when it
	/// needs it.
	enum DelayedOperand {
		/// Code without parameters that gives the value.
		case value
		/// Code that takes the value of the left side and gives the value
		/// of the operand computed with that as its topic.
		case topic
	}

	/// Whether an operator computes the operand at a position, counted
	/// from zero, only when it needs it, and how.
	/// - Parameter index: The position; nil asks about any position at all.
	static func delayedOperand(of entry: OperatorEntry, at index: Int?) -> DelayedOperand? {
		guard entry.traits.contains(.thunky) else {
			return nil
		}
		var first = 1
		var kind = DelayedOperand.value
		switch entry.canonicalSymbol {
		case "xx":
			// The left side is computed anew for every repetition.
			return index == nil || index == 0 ? .value : nil
		case "&&", "||", "//", "and", "or", "xor":
			break
		case "^^":
			// The first two operands are always needed.
			first = 2
		case "andthen", "notandthen", "orelse":
			kind = .topic
		default:
			return nil
		}
		if let index, index < first {
			return nil
		}
		return kind
	}

	/// An operand written out as code, or nil when it stays the value it
	/// is: a literal gives the same value whenever it is computed, and a
	/// block in the place of an operand with a topic is called with the
	/// topic as it stands.
	static func delayed(
		_ operand: Expr,
		as kind: DelayedOperand,
		entry: OperatorEntry,
		operatorRange: SourceRange
	) -> Expr? {
		switch operand.kind {
		case .integer, .decimal, .floating, .imaginary, .string:
			return nil
		case .block, .arrowBlock:
			if kind == .topic {
				return nil
			}
		default:
			break
		}
		switch kind {
		case .value:
			return Expr(kind: .whateverCode(WhateverCode(body: operand, parameterCount: 0)), range: operand.range)
		case .topic:
			// The operator itself, applied to the parameter and the
			// operand, makes the parameter the topic of the operand.
			let start = operand.range.lowerBound
			let parameter = Expr(kind: .whateverParameter(0), range: SourceRange(start, start))
			let reference = OperatorReference(entry: entry, range: operatorRange)
			let body = Expr(kind: .listInfix(reference, [parameter, operand]), range: operand.range)
			return Expr(kind: .whateverCode(WhateverCode(body: body, parameterCount: 1)), range: operand.range)
		}
	}

	/// A list written in parentheses with its elements written out as
	/// code; nil when the operand is no such list or all its elements
	/// stay values.
	static func delayingElements(
		of operand: Expr,
		as kind: DelayedOperand,
		entry: OperatorEntry,
		operatorRange: SourceRange
	) -> Expr? {
		guard case .parentheses(let statements) = operand.kind, statements.count == 1, statements[0].labels.isEmpty,
			case .expression(let list) = statements[0].kind, case .listInfix(let reference, let members) = list.kind,
			reference.symbol == ","
		else {
			return nil
		}
		var isChanged = false
		var rewritten: [Expr] = []
		for member in members {
			if let code = delayed(member, as: kind, entry: entry, operatorRange: operatorRange) {
				rewritten.append(code)
				isChanged = true
			} else {
				rewritten.append(member)
			}
		}
		guard isChanged else {
			return nil
		}
		var statement = statements[0]
		statement.kind = .expression(Expr(kind: .listInfix(reference, rewritten), range: list.range))
		return Expr(kind: .parentheses([statement]), range: operand.range)
	}

	/// The operands of a metaoperator with those written out as code that
	/// the operator underneath computes only when it needs them; nil when
	/// all of them stay as they are.
	///
	/// Under a cross and a zip the elements of a list in parentheses are
	/// written out. Under a negation the operand as a whole is, as it
	/// would be for the operator alone. The operands of a hyper operator
	/// are always computed.
	@inline(never)
	static func delayingOperands(_ operands: [Expr], under shape: MetaShape, operatorRange: SourceRange) -> [Expr]? {
		let entry: OperatorEntry
		var takesWhole = false
		switch shape {
		case .cross(.plain(let base)), .zip(.plain(let base)):
			entry = base
		case .negated(.plain(let base)):
			entry = base
			takesWhole = true
		default:
			return nil
		}
		guard entry.role != .infixedFunction, delayedOperand(of: entry, at: nil) != nil else {
			return nil
		}
		var isChanged = false
		var rewritten = operands
		for (index, operand) in operands.enumerated() {
			guard let kind = delayedOperand(of: entry, at: index) else {
				continue
			}
			var code: Expr? = nil
			if takesWhole {
				// A star, or code made from stars, is taken over by the
				// operator like by any other.
				let value = curryingWhatever(operand)
				switch value.kind {
				case .term("*"), .whateverCode:
					break
				default:
					code = delayed(value, as: kind, entry: entry, operatorRange: operatorRange)
				}
			} else {
				code = delayingElements(of: operand, as: kind, entry: entry, operatorRange: operatorRange)
			}
			if let code {
				rewritten[index] = code
				isChanged = true
			}
		}
		return isChanged ? rewritten : nil
	}

	/// The arguments of a reduction with a cross or a zip, treated like
	/// the operands of that operator written between them; nil when all
	/// of them stay as they are.
	@inline(never)
	static func delayingArguments(_ arguments: [Argument], under shape: MetaShape, operatorRange: SourceRange) -> [Argument]? {
		switch shape {
		case .cross, .zip:
			break
		default:
			return nil
		}
		// A single argument is the list of the lists, not one of them.
		guard arguments.count > 1 else {
			return nil
		}
		var operands: [Expr] = []
		for argument in arguments {
			// An argument that is taken apart has no position of its own.
			guard case .positional(let operand) = argument else {
				return nil
			}
			operands.append(operand)
		}
		guard let rewritten = delayingOperands(operands, under: shape, operatorRange: operatorRange) else {
			return nil
		}
		return rewritten.map { Argument.positional($0) }
	}

	/// The arguments of a reduction with an operator that does not compute
	/// all its operands, or with the negation of one, treated like the
	/// operands of that operator written between them: `[&&] 0, f()` and
	/// `[\&&] 0, f()` do not call `f`. Each argument on a position the
	/// operator may leave unread is written out as code
	/// (``delayed(_:as:entry:operatorRange:)``); nil when all of them stay
	/// as they are.
	///
	/// Only a list written out qualifies, and only when its first value
	/// is an argument of its own: values taken out of an argument with `|`
	/// have positions that are not known here, and the first value is
	/// where every partial result of a triangle starts. A single list
	/// (`[&&] @a`) is one value, computed before it is reduced. A star,
	/// code made from stars and a pair stay the values they are.
	@inline(never)
	static func delayingReductionArguments(
		_ arguments: [Argument],
		under shape: MetaShape,
		operatorRange: SourceRange
	) -> [Argument]? {
		let entry: OperatorEntry
		switch shape {
		case .plain(let base), .negated(.plain(let base)):
			entry = base
		default:
			return nil
		}
		guard entry.role != .infixedFunction, arguments.count > 1, case .positional = arguments[0],
			delayedOperand(of: entry, at: nil) != nil, delayedOperand(of: entry, at: 0) == nil
		else {
			return nil
		}
		var isChanged = false
		var rewritten = arguments
		for (index, argument) in arguments.enumerated() {
			guard case .positional(let operand) = argument, let kind = delayedOperand(of: entry, at: index) else {
				continue
			}
			let value = curryingWhatever(operand)
			switch value.kind {
			case .whateverCode:
				// Code made of stars is a value of the reduction: marking the
				// arguments as changed routes it through the thunked form,
				// which hands such code over without calling it.
				isChanged = true
				continue
			case .term("*"), .pair:
				continue
			default:
				break
			}
			if let code = delayed(value, as: kind, entry: entry, operatorRange: operatorRange) {
				rewritten[index] = .positional(code)
				isChanged = true
			}
		}
		return isChanged ? rewritten : nil
	}

	// MARK: Applying a metaoperator

	/// The node for a metaoperator applied to its operands.
	///
	/// A reversal applies what is underneath to the operands the other
	/// way round, so `a R- b` is the node of `b - a` and the right operand
	/// is computed first. An assignment operator made from an operator of
	/// the table is the node such an operator always has. Everything else
	/// is a call of the routine of the metaoperator.
	/// - Parameters:
	///   - operands: The operands in source order; more than two for a list operator.
	///   - itemTargets: For each operand, whether an `=` after it would assign one item.
	///   - operatorRange: The source of the operator.
	///   - range: The source of the whole application.
	@inline(never)
	static func applyMeta(
		_ shape: MetaShape,
		to operands: [Expr],
		itemTargets: [Bool],
		operatorRange: SourceRange,
		range: SourceRange
	) -> Expr {
		switch shape {
		case .reversed(let inner):
			let applied = applyMeta(
				inner, to: operands.reversed(), itemTargets: itemTargets.reversed(), operatorRange: operatorRange,
				range: range)
			if case .listInfix(let reference, _) = applied.kind, reference.symbol == "," {
				// The reversed list is one value, as if written in
				// parentheses: where a list of arguments is read, its
				// commas do not separate arguments.
				let statement = Statement(kind: .expression(applied), range: range)
				return Expr(kind: .parentheses([statement]), range: range)
			}
			return applied
		case .plain(let entry):
			return plainApplication(
				entry, to: operands, itemTargets: itemTargets, operatorRange: operatorRange, range: range)
		case .assigning(.plain(let entry)) where entry.role != .infixedFunction && operands.count == 2:
			let assignment = CompoundAssignment(
				baseOperator: OperatorReference(entry: entry, range: operatorRange), target: operands[0],
				value: operands[1], operatorRange: operatorRange)
			return Expr(kind: .compoundAssignment(assignment), range: range)
		default:
			var values = operands
			var isDelayed = false
			if let rewritten = delayingOperands(operands, under: shape, operatorRange: operatorRange) {
				values = rewritten
				isDelayed = true
			}
			let arguments = ArgumentList(arguments: values.map { Argument.positional($0) }, range: range)
			let callee = metaRoutine(shape, range: operatorRange, delayed: isDelayed)
			return Expr(kind: .invocation(Invocation(callee: callee, arguments: arguments)), range: range)
		}
	}

	/// The node an operator of the table has when the expression parser
	/// applies it to these operands.
	static func plainApplication(
		_ entry: OperatorEntry,
		to operands: [Expr],
		itemTargets: [Bool],
		operatorRange: SourceRange,
		range: SourceRange
	) -> Expr {
		let reference = OperatorReference(entry: entry, range: operatorRange)
		if operands.count == 2 {
			if entry.role == .assignment {
				let isItem = itemTargets.first ?? false
				let assignment = Assignment(
					kind: isItem ? .item : .list, target: operands[0], value: operands[1], operatorRange: operatorRange)
				return Expr(kind: .assignment(assignment), range: range)
			}
			if entry.role == .infixedFunction {
				return infixedFunctionCall(reference, operands[0], operands[1])
			}
			if entry.associativity == .chain {
				return Expr(kind: .chain(Chain(operands: operands, operators: [reference])), range: range)
			}
			if entry.associativity != .list {
				return Expr(kind: .infix(reference, operands[0], operands[1]), range: range)
			}
		}
		return Expr(kind: .listInfix(reference, operands), range: range)
	}

	/// The operand that replaces the two operands of a metaoperator.
	@inline(never)
	static func metaOperand(_ meta: MetaInfix, _ infix: PendingInfix, _ left: Operand, _ right: Operand) -> Operand {
		let range = left.expression.range.union(right.expression.range)
		if infix.entry.associativity == .chain {
			let routine = metaRoutine(meta.shape, range: infix.range)
			return chained(routine, infix, left, right)
		}
		let expression = applyMeta(
			meta.shape, to: [left.expression, right.expression], itemTargets: [left.isItemTarget, right.isItemTarget],
			operatorRange: infix.range, range: range)
		return Operand(expression: expression, isItemTarget: false, openChain: nil)
	}

	/// True for the left operand of a comparison that a comparison made
	/// from a metaoperator started and an operator of this precedence may
	/// still extend.
	static func isOpenMetaChain(_ left: Operand, _ precedence: Precedence) -> Bool {
		guard left.openChain == precedence else {
			return false
		}
		switch left.expression.kind {
		case .invocation:
			return true
		case .call(let call):
			return call.name.text == chainRoutineName
		default:
			return false
		}
	}

	/// The operand for a comparison with a metaoperator in it, or one
	/// that extends such a comparison.
	///
	/// A single comparison is a call of the routine of the metaoperator.
	/// A longer one cannot be a chain node, which names its operators by
	/// their symbols: it is a call of ``chainRoutineName`` with the
	/// operands and the routines between them in turn, so every operand
	/// is still computed once.
	/// - Parameter routine: The routine of the incoming operator.
	@inline(never)
	static func chained(_ routine: Expr, _ infix: PendingInfix, _ left: Operand, _ right: Operand) -> Operand {
		let range = left.expression.range.union(right.expression.range)
		let precedence = infix.entry.precedence
		var arguments: [Argument] = []
		if left.openChain == precedence {
			switch left.expression.kind {
			case .call(let call) where call.name.text == chainRoutineName:
				arguments = call.arguments.arguments
			case .invocation(let single) where single.arguments.arguments.count == 2:
				arguments = [single.arguments.arguments[0], .positional(single.callee), single.arguments.arguments[1]]
			case .chain(let chain):
				for (index, operand) in chain.operands.enumerated() {
					if index > 0 {
						let reference = chain.operators[index - 1]
						arguments.append(.positional(routineValue(reference.routineName, range: reference.range)))
					}
					arguments.append(.positional(operand))
				}
			default:
				break
			}
		}
		let expression: Expr
		if arguments.isEmpty {
			let pair = ArgumentList(
				arguments: [.positional(left.expression), .positional(right.expression)], range: range)
			expression = Expr(kind: .invocation(Invocation(callee: routine, arguments: pair)), range: range)
		} else {
			arguments.append(.positional(routine))
			arguments.append(.positional(right.expression))
			let call = Call(
				name: Name(chainRoutineName), nameRange: infix.range,
				arguments: ArgumentList(arguments: arguments, range: range))
			expression = Expr(kind: .call(call), range: range)
		}
		return Operand(expression: expression, isItemTarget: false, openChain: precedence)
	}

	// MARK: Prefix and postfix operators applied to every element

	/// Takes the marks after a prefix operator that make it apply to
	/// every element of its operand, as in `-« @a` and `-<< @a`.
	/// - Parameters:
	///   - entry: The operator.
	///   - start: Where the operator starts.
	///   - end: The offset just past the operator, where the marks stand.
	@inline(never)
	mutating func hyperPrefix(_ entry: OperatorEntry, start: Int, end: Int) -> PendingPrefix {
		var marked = entry
		marked.role = .hyperPrefix
		lexer.position = end + hyperMarks(at: end).length
		return PendingPrefix(entry: marked, range: SourceRange(start, end))
	}

	/// The node for a prefix operator applied to every element of an
	/// expression: a call of the library routine with the routine of the
	/// operator and the expression.
	@inline(never)
	static func hyperPrefixCall(_ entry: OperatorEntry, range: SourceRange, on operand: Expr) -> Expr {
		var plain = entry
		plain.role = .ordinary
		let routine = routineValue(plain.routineName, range: range)
		return libraryCall(
			hyperPrefixRoutineName, [.positional(routine), .positional(operand)], range: range.union(operand.range))
	}

	/// The node for a postfix operation applied to every element of an
	/// expression.
	///
	/// A postfix operator is handed to the library as its routine, a
	/// method by its name. Anything else is written as a routine of one
	/// argument that applies it to that argument. A subscript is applied
	/// to every element as it is: `@a»[0]` reads
	/// `METAOP_HYPER_APPLY(@a, *.[0])`. A call, of the element or of a
	/// routine with the element, is applied like a postfix operator:
	/// `@a».&f` reads `METAOP_HYPER_POSTFIX(*.&f, @a)`. A call that says
	/// what it calls in a way the library can look at is made by
	/// ``hyperCalled(_:on:)``.
	@inline(never)
	static func hyperPostfix(_ operation: PostfixOperation, on expression: Expr) -> Expr {
		if let call = hyperCallee(of: operation) {
			return hyperCalled(call, on: expression)
		}
		switch operation {
		case .symbol(let entry, let range):
			let routine = routineValue(entry.routineName, range: range)
			return libraryCall(
				hyperPostfixRoutineName, [.positional(routine), .positional(expression)],
				range: expression.range.union(range))
		case .methodCall(let suffix) where suffix.qualifier == nil:
			return hyperMethodCall(suffix, on: expression)
		case .power(_, _, let range):
			// Raised digits are a postfix operator without a routine of
			// its own: the routine that raises its argument to the power
			// stands in for it, and like an operator it reaches the
			// elements of nested lists.
			let end = expression.range.upperBound
			let parameter = Expr(kind: .whateverParameter(0), range: SourceRange(end, end))
			let body = apply(operation, to: parameter)
			let code = Expr(kind: .whateverCode(WhateverCode(body: body, parameterCount: 1)), range: range)
			return libraryCall(
				hyperPostfixRoutineName, [.positional(code), .positional(expression)],
				range: expression.range.union(range))
		case .routineCall(let suffix) where suffix.qualifier == nil && wholeListRoutines.contains(suffix.name):
			return hyperApplication(operation, on: expression, routine: hyperApplyRoutineName)
		case .markedMethodCall(let call) where asksWholeList(call):
			return hyperApplication(operation, on: expression, routine: hyperApplyRoutineName)
		case .routineCall, .codeCall, .invocation, .markedMethodCall:
			// A call works on single values, so it reaches the elements of
			// nested lists like a postfix operator does, and an array
			// gives an array. Here are the calls ``hyperCallee(of:)`` has
			// nothing to hand over for: of the element itself, of a
			// private method, and of a routine the program has not
			// declared.
			return hyperApplication(operation, on: expression, routine: hyperPostfixRoutineName)
		default:
			return hyperApplication(operation, on: expression, routine: hyperApplyRoutineName)
		}
	}

	/// The routines of the library that ask about a list as a whole: called
	/// like a method on every element, as in `@a».&elems`, such a routine
	/// gets the elements as they are and is not handed down into them.
	static let wholeListRoutines: Set<String> = ["elems"]

	/// True for a call with a mark of one of ``wholeListRoutines``
	/// (`.?&elems`).
	@inline(never)
	static func asksWholeList(_ call: MarkedCallSuffix) -> Bool {
		guard call.mode != nil, case .code(let callee) = call.method, case .variable(let variable) = callee.kind else {
			return false
		}
		return variable.sigil == .code && wholeListRoutines.contains(variable.name)
	}

	/// A call on every element that says what it calls.
	struct HyperCallee {
		/// What is called: the name of a method as a string, or the code.
		var callee: Expr
		/// The call to make on an element. When the callee has to be worked
		/// out, the second parameter of the code around the call stands in
		/// its place.
		var operation: PostfixOperation
		/// Whether that code takes the callee as a second argument.
		var takesCallee: Bool
	}

	/// What a postfix operation calls, for the calls on every element that
	/// ``hyperCalledRoutineName`` makes: `».?m`, `».T::m`, `»."…"()`,
	/// `».$v`, `».&{ … }`, `».&f`, the ones that take a mark also with one.
	///
	/// A name written out, a variable and a routine of the program stay
	/// where they are written: reading them again for every element changes
	/// nothing. Anything else (a string that names a method, an expression
	/// that gives code, a block) is worked out once, by the call of the
	/// library, which hands it on.
	/// - Returns: The call, or nil for every other operation, and for one
	///   that calls a routine the program has not declared or goes through
	///   a list of candidates.
	@inline(never)
	static func hyperCallee(of operation: PostfixOperation) -> HyperCallee? {
		switch operation {
		case .methodCall(let suffix) where suffix.qualifier != nil:
			let name = Expr(kind: .string(suffix.name), range: suffix.nameRange)
			return HyperCallee(callee: name, operation: operation, takesCallee: false)
		case .indirectMethodCall(let name, let arguments, let range):
			let handed = PostfixOperation.indirectMethodCall(
				name: handedCallee(for: name), arguments: arguments, range: range)
			return HyperCallee(callee: name, operation: handed, takesCallee: true)
		case .codeCall(let callee, let arguments, let range):
			if isPlainVariable(callee) {
				return HyperCallee(callee: callee, operation: operation, takesCallee: false)
			}
			let handed = PostfixOperation.codeCall(
				callee: handedCallee(for: callee), arguments: arguments, range: range)
			return HyperCallee(callee: callee, operation: handed, takesCallee: true)
		case .routineCall(let suffix) where suffix.namesProgramRoutine:
			let routine = routineValue(suffix.name, range: suffix.nameRange)
			return HyperCallee(callee: routine, operation: operation, takesCallee: false)
		case .markedMethodCall(let call) where call.mode != nil:
			return markedHyperCallee(of: call)
		default:
			return nil
		}
	}

	/// ``hyperCallee(of:)`` for a method call with a mark after the dot.
	@inline(never)
	static func markedHyperCallee(of call: MarkedCallSuffix) -> HyperCallee? {
		var handed = call
		switch call.method {
		case .name(let name):
			let text = Expr(kind: .string(name), range: call.suffix.nameRange)
			return HyperCallee(callee: text, operation: .markedMethodCall(call), takesCallee: false)
		case .text(let name):
			handed.method = .text(handedCallee(for: name))
			return HyperCallee(callee: name, operation: .markedMethodCall(handed), takesCallee: true)
		case .code(let callee):
			if case .variable(let variable) = callee.kind {
				// A list of candidates is told by the sigil of the variable,
				// which therefore has to stay in the call.
				guard variable.sigil == .scalar || (variable.sigil == .code && call.suffix.namesProgramRoutine) else {
					return nil
				}
				return HyperCallee(callee: callee, operation: .markedMethodCall(call), takesCallee: false)
			}
			handed.method = .code(handedCallee(for: callee))
			return HyperCallee(callee: callee, operation: .markedMethodCall(handed), takesCallee: true)
		}
	}

	/// The second parameter of the code that calls on an element, in the
	/// place of the expression whose value it is given.
	static func handedCallee(for callee: Expr) -> Expr {
		return Expr(kind: .whateverParameter(1), range: callee.range)
	}

	/// The node for a call on every element that says what it calls:
	/// `@a».?m` reads `METAOP_HYPER_CALLED(@a, 'm', *.?m)`, and
	/// `@a»."$n"()` hands over code of two parameters, the element and the
	/// name: `METAOP_HYPER_CALLED(@a, "$n", *."{*}"())`.
	@inline(never)
	static func hyperCalled(_ call: HyperCallee, on expression: Expr) -> Expr {
		let end = expression.range.upperBound
		let parameter = Expr(kind: .whateverParameter(0), range: SourceRange(end, end))
		let body = apply(call.operation, to: parameter)
		let made = WhateverCode(body: body, parameterCount: call.takesCallee ? 2 : 1)
		let code = Expr(kind: .whateverCode(made), range: body.range)
		return libraryCall(
			hyperCalledRoutineName, [.positional(expression), .positional(call.callee), .positional(code)],
			range: expression.range.union(body.range))
	}

	/// The node for a postfix operation written as code of one argument
	/// that a routine of the library calls for the values of an expression.
	/// - Parameter routine: ``hyperApplyRoutineName``, which calls the code
	///   for every element and takes the expression first, or
	///   ``hyperPostfixRoutineName``, which also walks into nested lists and
	///   takes the code first.
	@inline(never)
	static func hyperApplication(_ operation: PostfixOperation, on expression: Expr, routine: String) -> Expr {
		let end = expression.range.upperBound
		let parameter = Expr(kind: .whateverParameter(0), range: SourceRange(end, end))
		let body = apply(operation, to: parameter)
		let code = Expr(kind: .whateverCode(WhateverCode(body: body, parameterCount: 1)), range: body.range)
		var arguments = [Argument.positional(expression), .positional(code)]
		if routine == hyperPostfixRoutineName {
			arguments.reverse()
		}
		return libraryCall(routine, arguments, range: expression.range.union(body.range))
	}

	// MARK: Metaoperators named as routines

	/// The routine of a metaoperator named between `&[` and `]`, as in
	/// `&[R-]`; the cursor is on the `&`.
	/// - Returns: The term, or nil (with the cursor unmoved) when the
	///   brackets hold no such operator.
	@inline(never)
	mutating func parseBracketedMetaoperatorValue() throws -> TermResult? {
		let start = lexer.position
		guard let match = infixOperator(at: start + 2, reportingRefusals: true),
			lexer.scalar(at: start + 2 + match.length) == "]"
		else {
			return nil
		}
		let end = start + 2 + match.length + 1
		guard let value = try infixRoutineValue(match, range: SourceRange(start, end)) else {
			return nil
		}
		lexer.position = end
		return TermResult(expression: value)
	}

	/// The routine of an infix operator that is a metaoperator or an
	/// assignment operator; nil for an operator of the table, which has
	/// a routine of its own name.
	mutating func infixRoutineValue(_ match: InfixMatch, range: SourceRange) throws -> Expr? {
		let shape: MetaShape
		if let meta = match.meta {
			if let refusal = meta.refusal {
				throw makeError(refusal, at: range.lowerBound)
			}
			shape = meta.shape
		} else if let base = match.assignmentBase {
			shape = .assigning(.plain(base))
		} else {
			return nil
		}
		try noteRoutines(of: shape, range: range)
		return Parser.metaRoutine(shape, range: range)
	}

	/// The routine of a metaoperator named like the routine of an
	/// operator, as in `&infix:<R/>`, `&prefix:<-«>` and `&postfix:<»i>`.
	///
	/// A prefix or a postfix operator with hyper marks is a routine of
	/// one argument that applies the operator to every element of it.
	/// - Parameters:
	///   - word: The word of the category.
	///   - colonAt: The offset just past the word, where a colon stands.
	///   - range: The source of the whole name.
	/// - Returns: The routine, or nil when the symbol is an operator of
	///   the table or no metaoperator.
	@inline(never)
	mutating func metaoperatorValue(category word: String, colonAt: Int, range: SourceRange) throws -> Expr? {
		guard let category = OperatorCategory(rawValue: word),
			let written = operatorSymbol(category: category, colonAt: colonAt), written.closing == nil,
			operators.entry(category, written.symbol) == nil
		else {
			return nil
		}
		// The symbol starts after the opening bracket and the space behind it.
		var index = colonAt + 1
		index += lexer.scalar(at: index) == "<" && lexer.scalar(at: index + 1) == "<" ? 2 : 1
		while CharacterClass.isWhitespace(lexer.scalar(at: index)) {
			index += 1
		}
		if lexer.scalar(at: colonAt + 1) == "[" {
			// In square brackets the symbol is a quoted text.
			index += 1
		}
		let symbolEnd = index + written.symbol.unicodeScalars.count
		let end = range.upperBound
		let parameter = Expr(kind: .whateverParameter(0), range: SourceRange(end, end))
		switch category {
		case .infix:
			infixScanLimit = symbolEnd
			let found = infixOperator(at: index, reportingRefusals: true)
			infixScanLimit = nil
			guard let match = found, index + match.length == symbolEnd else {
				return nil
			}
			return try infixRoutineValue(match, range: range)
		case .prefix:
			if let reducer = try reducingRoutine(at: index, symbolEnd: symbolEnd) {
				// `&prefix:<[+]>`: a reduction is a prefix operator.
				return reducer
			}
			guard let match = operators.longestMatch(.prefix, in: lexer.scalars, at: index) else {
				return nil
			}
			let marks = hyperMarks(at: index + match.length)
			guard marks.length > 0, marks.pointsLeft, index + match.length + marks.length == symbolEnd else {
				return nil
			}
			let body = Parser.hyperPrefixCall(match.entry, range: range, on: parameter)
			return Expr(kind: .whateverCode(WhateverCode(body: body, parameterCount: 1)), range: range)
		case .postfix:
			let marks = hyperMarks(at: index)
			guard marks.length > 0, !marks.pointsLeft,
				let match = operators.longestMatch(.postfix, in: lexer.scalars, at: index + marks.length),
				index + marks.length + match.length == symbolEnd
			else {
				return nil
			}
			let body = Parser.hyperPostfix(.symbol(match.entry, range), on: parameter)
			return Expr(kind: .whateverCode(WhateverCode(body: body, parameterCount: 1)), range: range)
		default:
			return nil
		}
	}
}
