// Typed compile-time errors.

/// One compile-time diagnostic: a typed error with the fields its Raku
/// exception class carries, and the place in the source it points at.
///
/// The same type serves errors that stop the parse, errors collected along the
/// way and warnings; ``ParseFailure`` says which is which.
public struct SyntaxError: Error, Equatable, Sendable {
	/// What went wrong, with the fields of the exception class.
	public var kind: Kind

	/// The scalar offset the diagnostic points at.
	public var position: Int

	/// The one-based line of ``position``.
	public var line: Int

	/// The one-based column of ``position``.
	public var column: Int

	/// The text of the line before ``position`` (at most 40 scalars), or `<BOL>` when there is none.
	public var pre: String

	/// The text of the line from ``position`` on (at most 40 scalars), or `<EOL>` when there is none.
	public var post: String

	/// The name of the source the diagnostic belongs to.
	public var sourceName: String

	/// Creates a diagnostic for a place in a source.
	/// - Parameters:
	///   - kind: What went wrong.
	///   - position: The scalar offset the diagnostic points at.
	///   - source: The source the offset belongs to.
	public init(_ kind: Kind, at position: Int, in source: Source) {
		let offset = max(0, min(position, source.count))
		self.kind = kind
		self.position = offset
		self.line = source.line(at: offset)
		self.column = source.column(at: offset)
		self.sourceName = source.name

		let preStart = max(source.lineStart(at: offset), offset - SyntaxError.contextLength)
		let before = source.text(in: preStart..<offset)
		self.pre = before.isEmpty ? "<BOL>" : before

		var postEnd = offset
		let limit = min(source.count, offset + SyntaxError.contextLength)
		while postEnd < limit && !CharacterClass.isVerticalWhitespace(source.scalars[postEnd]) {
			postEnd += 1
		}
		let after = source.text(in: offset..<postEnd)
		self.post = after.isEmpty ? "<EOL>" : after
	}

	/// The name of the Raku exception class, for example `X::Syntax::Confused`.
	public var typeName: String {
		return kind.typeName
	}

	/// The text of the diagnostic, as the exception class words it.
	public var message: String {
		return kind.message
	}

	/// The attributes of the exception class, in declaration order.
	public var fields: [Field] {
		return kind.fields
	}

	private static let contextLength = 40

	/// One attribute of an exception class.
	public struct Field: Equatable, Sendable {
		/// The attribute name as the exception class spells it.
		public var name: String

		/// The attribute value.
		public var value: FieldValue

		/// Creates an attribute.
		public init(_ name: String, _ value: FieldValue) {
			self.name = name
			self.value = value
		}
	}

	/// The value of an exception attribute.
	public enum FieldValue: Equatable, Sendable {
		/// A string.
		case string(String)
		/// An integer.
		case integer(Int)
		/// A boolean.
		case boolean(Bool)
		/// An attribute left undefined.
		case undefined
	}

	/// The kinds of compile-time diagnostics, one per exception class.
	public enum Kind: Equatable, Sendable {
		/// `X::Syntax::Confused`: the parser cannot continue; `reason` says why.
		case confused(reason: String)
		/// `X::Syntax::Missing`: a required element is absent.
		case missing(what: String)
		/// `X::Syntax::Malformed`: a construct started but could not be completed.
		case malformed(what: String)
		/// `X::Syntax::Malformed::Elsif`: `else if` written instead of `elsif`.
		case malformedElsif(what: String)
		/// `X::Syntax::UnlessElse`: `unless` followed by `else` or `elsif`.
		case unlessElse(keyword: String)
		/// `X::Syntax::KeywordAsFunction`: a statement keyword directly followed by `(`.
		case keywordAsFunction(word: String, needParens: Bool)
		/// `X::Syntax::NonAssociative`: two non-associative operators of equal precedence in a row.
		case nonAssociative(left: String, right: String)
		/// `X::Syntax::NonListAssociative`: two different list-associative operators of equal precedence in a row.
		case nonListAssociative(left: String, right: String)
		/// `X::Syntax::InfixInTermPosition`: an infix operator where a term is required.
		case infixInTermPosition(infix: String)
		/// `X::Syntax::DuplicatedPrefix`: `??`, `~~` or `^^` where a term is required.
		case duplicatedPrefix(prefixes: String)
		/// `X::Syntax::ConditionalOperator::PrecedenceTooLoose`: a loose operator between `??` and `!!`.
		case conditionalPrecedenceTooLoose(symbol: String)
		/// `X::Syntax::ConditionalOperator::SecondPartInvalid`: something other than `!!` after `??`.
		case conditionalSecondPartInvalid(secondPart: String)
		/// `X::Syntax::CannotMeta`: a metaoperator applied to an operator that does not take it.
		/// `meta` names what was attempted, `symbol` is the operator, `dba` the name of its kind
		/// and `reason` why it is refused.
		case cannotMeta(meta: String, symbol: String, dba: String, reason: String)
		/// `X::Syntax::Number::IllegalDecimal`: a decimal point not followed by a digit.
		case illegalDecimal
		/// `X::Syntax::Variable::Initializer`: a variable used in its own initializer.
		case variableInitializer(name: String)
		/// `X::Backslash::NonVariableDollar`: a `$` in a string that starts no variable.
		case nonVariableDollar
		/// `X::Backslash::UnrecognizedSequence`: an unknown backslash sequence in a string.
		case unrecognizedBackslash(sequence: String, suggestion: String?)
		/// `X::Comp::FailGoal`: the closing delimiter of a construct is missing.
		case failGoal(dba: String, goal: String, lineReal: Int)
		/// `X::Undeclared`: a symbol used without a declaration.
		case undeclared(what: String, symbol: String)
		/// `X::Obsolete`: a construct of another language.
		case obsolete(old: String, replacement: String, when: String)
		/// `X::Worry::P5::LeadingZero`: a decimal literal written with a leading zero.
		case leadingZero(value: String)
		/// `X::NYI`: a construct this implementation does not handle yet.
		case notYetImplemented(feature: String)
		/// `X::Comp::AdHoc`: a compile-time error that has no class of its own.
		case adHoc(payload: String)
		/// Any other exception class, for diagnostics raised by the compilation environment.
		case custom(typeName: String, fields: [Field], message: String)

		/// The name of the Raku exception class.
		public var typeName: String {
			switch self {
			case .confused: return "X::Syntax::Confused"
			case .missing: return "X::Syntax::Missing"
			case .malformed: return "X::Syntax::Malformed"
			case .malformedElsif: return "X::Syntax::Malformed::Elsif"
			case .unlessElse: return "X::Syntax::UnlessElse"
			case .keywordAsFunction: return "X::Syntax::KeywordAsFunction"
			case .nonAssociative: return "X::Syntax::NonAssociative"
			case .nonListAssociative: return "X::Syntax::NonListAssociative"
			case .infixInTermPosition: return "X::Syntax::InfixInTermPosition"
			case .duplicatedPrefix: return "X::Syntax::DuplicatedPrefix"
			case .conditionalPrecedenceTooLoose: return "X::Syntax::ConditionalOperator::PrecedenceTooLoose"
			case .conditionalSecondPartInvalid: return "X::Syntax::ConditionalOperator::SecondPartInvalid"
			case .cannotMeta: return "X::Syntax::CannotMeta"
			case .illegalDecimal: return "X::Syntax::Number::IllegalDecimal"
			case .variableInitializer: return "X::Syntax::Variable::Initializer"
			case .nonVariableDollar: return "X::Backslash::NonVariableDollar"
			case .unrecognizedBackslash: return "X::Backslash::UnrecognizedSequence"
			case .failGoal: return "X::Comp::FailGoal"
			case .undeclared: return "X::Undeclared"
			case .obsolete: return "X::Obsolete"
			case .leadingZero: return "X::Worry::P5::LeadingZero"
			case .notYetImplemented: return "X::NYI"
			case .adHoc: return "X::Comp::AdHoc"
			case .custom(let typeName, _, _): return typeName
			}
		}

		/// The attributes of the exception class, in declaration order.
		public var fields: [Field] {
			switch self {
			case .confused(let reason):
				return [Field("reason", .string(reason))]
			case .missing(let what), .malformed(let what), .malformedElsif(let what):
				return [Field("what", .string(what))]
			case .unlessElse(let keyword):
				return [Field("keyword", .string(keyword))]
			case .keywordAsFunction(let word, let needParens):
				return [Field("word", .string(word)), Field("needparens", .boolean(needParens))]
			case .nonAssociative(let left, let right), .nonListAssociative(let left, let right):
				return [Field("left", .string(left)), Field("right", .string(right))]
			case .infixInTermPosition(let infix):
				return [Field("infix", .string(infix))]
			case .duplicatedPrefix(let prefixes):
				return [Field("prefixes", .string(prefixes))]
			case .conditionalPrecedenceTooLoose(let symbol):
				return [Field("operator", .string(symbol))]
			case .conditionalSecondPartInvalid(let secondPart):
				return [Field("second-part", .string(secondPart))]
			case .cannotMeta(let meta, let symbol, let dba, let reason):
				return [
					Field("meta", .string(meta)), Field("operator", .string(symbol)),
					Field("reason", .string(reason)), Field("dba", .string(dba)),
				]
			case .illegalDecimal, .nonVariableDollar:
				return []
			case .variableInitializer(let name):
				return [Field("name", .string(name))]
			case .unrecognizedBackslash(let sequence, let suggestion):
				let suggested: FieldValue
				if let suggestion {
					suggested = .string(suggestion)
				} else {
					suggested = .undefined
				}
				return [Field("sequence", .string(sequence)), Field("suggestion", suggested)]
			case .failGoal(let dba, let goal, let lineReal):
				return [Field("dba", .string(dba)), Field("goal", .string(goal)), Field("line-real", .integer(lineReal))]
			case .undeclared(let what, let symbol):
				return [Field("what", .string(what)), Field("symbol", .string(symbol))]
			case .obsolete(let old, let replacement, let when):
				return [Field("old", .string(old)), Field("replacement", .string(replacement)), Field("when", .string(when))]
			case .leadingZero(let value):
				return [Field("value", .string(value))]
			case .notYetImplemented(let feature):
				return [Field("feature", .string(feature))]
			case .adHoc(let payload):
				return [Field("payload", .string(payload))]
			case .custom(_, let fields, _):
				return fields
			}
		}

		/// The text of the diagnostic.
		///
		/// These sentences belong to the language: programs match them, so
		/// they are fixed English text and not user interface strings.
		public var message: String {
			switch self {
			case .confused(let reason):
				return reason
			case .missing(let what):
				return "Missing \(what)"
			case .malformed(let what):
				return "Malformed \(what)"
			case .malformedElsif(let what):
				return "In Raku, please use \"elsif' instead of \"\(what)\""
			case .unlessElse(let keyword):
				return "\"unless\" does not take \"\(keyword)\", please rewrite using \"if\""
			case .keywordAsFunction(let word, let needParens):
				let advice = needParens ? "around the parentheses." : "instead of parentheses."
				return "The word '\(word)' is interpreted as a '\(word)()' function call. Please use whitespace \(advice)"
			case .nonAssociative(let left, let right):
				return "Operators '\(left)' and '\(right)' are non-associative and require parentheses"
			case .nonListAssociative(let left, let right):
				return "Only identical operators may be list associative; since '\(left)' and '\(right)' differ, they are non-associative and you need to clarify with parentheses"
			case .infixInTermPosition(let infix):
				return "Preceding context expects a term, but found infix \(infix) instead."
			case .duplicatedPrefix(let prefixes):
				let single = prefixes.unicodeScalars.first.map { String($0) } ?? prefixes
				return "Expected a term, but found either infix \(prefixes) or redundant prefix \(single)"
			case .conditionalPrecedenceTooLoose(let symbol):
				return "Precedence of \(symbol) is too loose to use inside ?? !!; please parenthesize"
			case .conditionalSecondPartInvalid(let secondPart):
				return "Please use !! rather than \(secondPart)"
			case .cannotMeta(let meta, let symbol, let dba, let reason):
				return "Cannot \(meta) \(symbol) because \(dba) operators are \(reason)"
			case .illegalDecimal:
				return "Decimal point must be followed by digit"
			case .variableInitializer(let name):
				return "Cannot use variable \(name) in declaration to initialize itself"
			case .nonVariableDollar:
				return "Non-variable $ must be backslashed"
			case .unrecognizedBackslash(let sequence, let suggestion):
				let base = "Unrecognized backslash sequence: '\\\(sequence)'"
				if let suggestion {
					return "\(base). Did you mean \(suggestion)?"
				}
				return base
			case .failGoal(let dba, let goal, let lineReal):
				return "Unable to parse expression in \(dba); couldn't find final \(goal) (corresponding starter was at line \(lineReal))"
			case .undeclared(let what, let symbol):
				let base = "\(what) '\(symbol)' is not declared"
				if what == "Variable" {
					return "\(base). Perhaps you forgot a 'sub' if this was\nintended to be part of a signature?"
				}
				return base
			case .obsolete(let old, let replacement, let when):
				let moment = when.prefix(1).uppercased() + String(when.dropFirst())
				return "Unsupported use of \(old). \(moment) please use: \(replacement)."
			case .leadingZero(let value):
				return "Leading 0 has no meaning. If you meant to create an octal number, use '0o' prefix; like, '0o\(value)'. If you meant to create a string, please add quotation marks."
			case .notYetImplemented(let feature):
				return "\(feature) not yet implemented. Sorry."
			case .adHoc(let payload):
				return payload
			case .custom(_, _, let message):
				return message
			}
		}
	}
}

/// The outcome of a parse that did not produce a program.
///
/// A parse stops at the first error it cannot recover from (the panic). Errors
/// it could step over (sorrows) and warnings (worries) collected before that
/// point travel with it, so that all of them can be reported together.
public struct ParseFailure: Error, Equatable, Sendable {
	/// The error that stopped the parse, or nil when the parse reached the end and only sorrows remain.
	public let panic: SyntaxError?

	/// Errors the parser stepped over; any of them makes the program invalid.
	public let sorrows: [SyntaxError]

	/// Warnings collected before the failure.
	public let worries: [SyntaxError]

	/// Creates a failure from the error that stopped the parse.
	public init(panic: SyntaxError, sorrows: [SyntaxError] = [], worries: [SyntaxError] = []) {
		self.panic = panic
		self.sorrows = sorrows
		self.worries = worries
	}

	/// Creates a failure of a parse that reached the end with errors it had
	/// stepped over. Returns nil when there are none.
	public init?(sorrows: [SyntaxError], worries: [SyntaxError] = []) {
		if sorrows.isEmpty {
			return nil
		}
		self.panic = nil
		self.sorrows = sorrows
		self.worries = worries
	}

	/// The error to show first: the panic, or the first sorrow.
	public var primary: SyntaxError {
		return panic ?? sorrows[0]
	}

	/// True when several diagnostics have to be reported as one group.
	public var isGroup: Bool {
		let errorCount = sorrows.count + (panic == nil ? 0 : 1)
		return errorCount > 1 || !worries.isEmpty
	}

	/// The name of the Raku exception class to raise: the class of the only
	/// error, or `X::Comp::Group` when there is more than one diagnostic.
	public var typeName: String {
		return isGroup ? "X::Comp::Group" : primary.typeName
	}
}
