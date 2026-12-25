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

	/// The scalar offset the parser had reached when it gave up, which is
	/// what the exception reports as its `pos`. It differs from
	/// ``position`` where the diagnostic points back at something already
	/// read: at the end of a statement in front of the space that was
	/// skipped, or at the start of a name that turned out to be unknown.
	public var detectedPosition: Int

	/// Creates a diagnostic for a place in a source.
	/// - Parameters:
	///   - kind: What went wrong.
	///   - position: The scalar offset the diagnostic points at.
	///   - source: The source the offset belongs to.
	///   - detectedAt: The offset the parser had reached, when that is not `position`.
	public init(_ kind: Kind, at position: Int, in source: Source, detectedAt: Int? = nil) {
		let offset = max(0, min(position, source.count))
		self.kind = kind
		self.position = offset
		self.detectedPosition = max(0, min(detectedAt ?? offset, source.count))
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

	/// The attributes every compile-time exception has besides those of
	/// its own class: where the error is and what the text around it looks
	/// like.
	///
	/// `filename` is ``sourceName`` as it stands: whoever names the source
	/// decides what a program sees there. `column` is left undefined, and
	/// the list `highexpect` is not named at all: it stays empty.
	public var compilationFields: [Field] {
		return [
			Field("filename", .string(sourceName)),
			Field("line", .integer(line)),
			Field("column", .undefined),
			Field("pos", .integer(detectedPosition)),
			Field("pre", .string(pre)),
			Field("post", .string(post)),
			Field("is-compile-time", .boolean(true)),
		]
	}

	/// Every attribute of the exception object: those of the class
	/// (``fields``), then those of a compile-time exception
	/// (``compilationFields``). A class that lacks one of the latter simply
	/// does not get it.
	public var exceptionFields: [Field] {
		// An attribute the class itself carries under the name of a
		// compile-time one keeps its own meaning: the position in a text
		// that could not be read as a number is a place in that text.
		let own = kind.fields
		return own + compilationFields.filter { field in !own.contains { $0.name == field.name } }
	}

	/// How a report marks the place of an error.
	public enum ReportStyle: Equatable, Sendable {
		/// For a file or a pipe: the place is marked with `<HERE>`.
		case plain
		/// For a terminal: the place is marked with an eject sign, and the
		/// heading and the text around the place are coloured.
		case terminal

		var red: String { self == .terminal ? "\u{1B}[31m" : "" }
		var green: String { self == .terminal ? "\u{1B}[32m" : "" }
		var yellow: String { self == .terminal ? "\u{1B}[33m" : "" }
		var clear: String { self == .terminal ? "\u{1B}[0m" : "" }
		var eject: String { self == .terminal ? "\u{23CF}" : "<HERE>" }

		/// The heading of a report, without what follows it on the line.
		var heading: String { "\(red)===\(clear)SORRY!\(red)===\(clear)" }
	}

	/// The report of this diagnostic, as the exception shows itself when
	/// nothing catches it: an optional heading that names the source, the
	/// message, the source and the line, and the line of text with the
	/// place marked. The text does not end with a line break.
	///
	/// This text belongs to the language like the messages do: programs
	/// and their tests read it.
	/// - Parameters:
	///   - style: How the place is marked.
	///   - withHeading: False for a diagnostic reported as one of a group, under the heading of the group.
	public func report(style: ReportStyle = .plain, withHeading: Bool = true) -> String {
		var text = ""
		let isNamed = !sourceName.isEmpty
		if withHeading {
			text += style.heading + " Error while compiling" + (isNamed ? " \(sourceName)" : ":") + "\n"
		}
		text += message
		if isNamed {
			text += "\nat \(sourceName):\(line)"
		} else if line != 1 {
			text += "\nat line \(line)"
		}
		text += "\n------> \(style.green)\(pre)\(style.yellow)\(style.eject)\(style.red)\(post)\(style.clear)"
		return text
	}

	/// The report of warnings alone, for a program that compiled: a
	/// heading, then every warning indented. The text ends with a line break.
	/// - Returns: The report, or an empty string without warnings.
	public static func report(worries: [SyntaxError], style: ReportStyle = .plain) -> String {
		if worries.isEmpty {
			return ""
		}
		return "Potential difficulties:\n" + indentedReports(of: worries, style: style)
	}

	/// The reports of warnings, each without a heading, indented by four
	/// places and ended with a line break.
	static func indentedReports(of worries: [SyntaxError], style: ReportStyle) -> String {
		var text = ""
		for worry in worries {
			let report = worry.report(style: style, withHeading: false)
			for line in report.split(separator: "\n", omittingEmptySubsequences: false) {
				if !line.isEmpty {
					text += "    "
				}
				text += String(line)
				text += "\n"
			}
		}
		return text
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
		/// A type, given by its name: the attribute holds the type object.
		case type(String)
		/// A number, given by its text as a literal writes it (`1.5`,
		/// `Inf`): the attribute holds the number the text gives.
		case number(String)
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
		/// `X::QuoteWords::Missing::Closer`: a subscript of words taken as written that nothing closes.
		/// `openerLine` is the line of the opening bracket; the message names it.
		case quoteWordsMissingCloser(opener: String, closer: String, openerLine: Int)
		/// `X::Parameter::InvalidType`: a word in front of a parameter that names no type.
		case invalidParameterType(typename: String)
		/// `X::Syntax::Regex::Unterminated`: the text ends inside a regex.
		case regexUnterminated
		/// `X::Syntax::Regex::NullRegex`: a regex that holds nothing.
		case regexNull
		/// `X::Syntax::Regex::SolitaryQuantifier`: a quantifier with nothing in front of it.
		case regexSolitaryQuantifier
		/// `X::Syntax::Regex::UnrecognizedMetachar`: a character that is neither a word character nor syntax.
		case regexUnrecognizedMetachar(metachar: String)
		/// `X::Syntax::Regex::Unspace`: a backslash in front of whitespace in a regex.
		case regexUnspace(char: String)
		/// `X::Syntax::Regex::InsignificantWhitespace`: a space between two word characters, which matches nothing.
		case regexInsignificantWhitespace
		/// `X::Undeclared`: a symbol used without a declaration.
		case undeclared(what: String, symbol: String)
		/// `X::Obsolete`: a construct of another language.
		case obsolete(old: String, replacement: String, when: String)
		/// `X::Worry::P5::LeadingZero`: a decimal literal written with a leading zero.
		case leadingZero(value: String)
		/// `X::Worry::Precedence::Range`: a prefix operator in front of the left end of a range, where it applies to that end only.
		case rangePrecedence(action: String)
		/// `X::NYI`: a construct this implementation does not handle yet.
		case notYetImplemented(feature: String)
		/// `X::Comp::AdHoc`: a compile-time error that has no class of its own.
		case adHoc(payload: String)
		/// `X::Comp::AdHoc`: constructs stand inside one another deeper than the memory for reading and compiling them allows.
		case nestedTooDeep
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
			case .quoteWordsMissingCloser: return "X::QuoteWords::Missing::Closer"
			case .invalidParameterType: return "X::Parameter::InvalidType"
			case .regexUnterminated: return "X::Syntax::Regex::Unterminated"
			case .regexNull: return "X::Syntax::Regex::NullRegex"
			case .regexSolitaryQuantifier: return "X::Syntax::Regex::SolitaryQuantifier"
			case .regexUnrecognizedMetachar: return "X::Syntax::Regex::UnrecognizedMetachar"
			case .regexUnspace: return "X::Syntax::Regex::Unspace"
			case .regexInsignificantWhitespace: return "X::Syntax::Regex::InsignificantWhitespace"
			case .undeclared: return "X::Undeclared"
			case .obsolete: return "X::Obsolete"
			case .leadingZero: return "X::Worry::P5::LeadingZero"
			case .rangePrecedence: return "X::Worry::Precedence::Range"
			case .notYetImplemented: return "X::NYI"
			case .adHoc, .nestedTooDeep: return "X::Comp::AdHoc"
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
			case .illegalDecimal, .nonVariableDollar, .regexUnterminated, .regexNull, .regexSolitaryQuantifier,
				.regexInsignificantWhitespace:
				return []
			case .invalidParameterType(let typename):
				return [Field("typename", .string(typename))]
			case .regexUnrecognizedMetachar(let metachar):
				return [Field("metachar", .string(metachar))]
			case .regexUnspace(let char):
				return [Field("char", .string(char))]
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
			case .quoteWordsMissingCloser(let opener, let closer, _):
				return [Field("opener", .string(opener)), Field("closer", .string(closer))]
			case .undeclared(let what, let symbol):
				return [Field("what", .string(what)), Field("symbol", .string(symbol))]
			case .obsolete(let old, let replacement, let when):
				return [Field("old", .string(old)), Field("replacement", .string(replacement)), Field("when", .string(when))]
			case .leadingZero(let value):
				return [Field("value", .string(value))]
			case .rangePrecedence(let action):
				return [Field("action", .string(action))]
			case .notYetImplemented(let feature):
				return [Field("feature", .string(feature))]
			case .adHoc(let payload):
				return [Field("payload", .string(payload))]
			case .nestedTooDeep:
				return [Field("payload", .string(Kind.nestedTooDeepText))]
			case .custom(_, let fields, _):
				return fields
			}
		}

		/// Breaks a message into lines the way the language lays out its
		/// longer diagnostics: the words are joined with single spaces, and a
		/// word that would bring a line to the width starts the next line.
		///
		/// The count of a line includes one place for each of its words, the
		/// first one too. A word that is too long for any line stands on a
		/// line of its own.
		static func wrapped(_ text: String, width: Int = 72) -> String {
			var lines: [String] = []
			var line: [Substring] = []
			var used = 0
			for word in text.split(whereSeparator: { $0.isWhitespace }) {
				let length = word.count
				if used + length < width {
					line.append(word)
					used += 1 + length
				} else if line.isEmpty {
					lines.append(String(word))
					used = 0
				} else {
					lines.append(line.joined(separator: " "))
					line = [word]
					used = length
				}
			}
			if !line.isEmpty {
				lines.append(line.joined(separator: " "))
			}
			return lines.joined(separator: "\n")
		}

		/// The text of the diagnostic.
		///
		/// These sentences belong to the language: programs match them, so
		/// they are fixed English text and not user interface strings. The
		/// longer ones are broken into lines, and a program that matches a
		/// message sees those line breaks.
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
				return Kind.wrapped(
					"The word '\(word)' is interpreted as a '\(word)()' function call. Please use whitespace \(advice)")
			case .nonAssociative(let left, let right):
				return "Operators '\(left)' and '\(right)' are non-associative and require parentheses"
			case .nonListAssociative(let left, let right):
				return "Only identical operators may be list associative; since '\(left)' and '\(right)' differ, they are non-associative and you need to clarify with parentheses"
			case .infixInTermPosition(let infix):
				return Kind.wrapped("Preceding context expects a term, but found infix \(infix) instead.")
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
			case .quoteWordsMissingCloser(let opener, let closer, let openerLine):
				return Kind.wrapped(
					"Unable to parse quote-words subscript; couldn't find '\(closer)' (corresponding '\(opener)' was at line \(openerLine))")
			case .invalidParameterType(let typename):
				return Kind.wrapped("Invalid typename '\(typename)' in parameter declaration.")
			case .regexUnterminated:
				return "Regex not terminated."
			case .regexNull:
				return Kind.wrapped(
					"Null regex not allowed. Please use .comb if you wanted to produce a sequence of characters from a string.")
			case .regexSolitaryQuantifier:
				return "Quantifier quantifies nothing"
			case .regexUnrecognizedMetachar(let metachar):
				return "Unrecognized regex metacharacter \(metachar) (must be quoted to match literally)"
			case .regexUnspace(let char):
				var code = char.unicodeScalars.first.map { String($0.value, radix: 16) } ?? ""
				if code.count < 2 {
					code = "0" + code
				}
				return Kind.wrapped(
					"No unspace allowed in regex; if you meant to match the literal character, please enclose in single quotes ('\(char)') or use a backslashed form like \\x\(code).")
			case .regexInsignificantWhitespace:
				return Kind.wrapped(
					"Space is not significant here; please use quotes or :s (:sigspace) modifier (or, to suppress this warning, omit the space, or otherwise change the spacing).")
			case .undeclared(let what, let symbol):
				let base = "\(what) '\(symbol)' is not declared"
				if what == "Variable" {
					return Kind.wrapped("\(base). Perhaps you forgot a 'sub' if this was intended to be part of a signature?")
				}
				return Kind.wrapped(base)
			case .obsolete(let old, let replacement, let when):
				let moment = when.prefix(1).uppercased() + String(when.dropFirst())
				return Kind.wrapped("Unsupported use of \(old). \(moment) please use: \(replacement).")
			case .leadingZero(let value):
				// Digits above seven cannot be what an octal number was meant to be.
				let hint = value.contains("8") || value.contains("9")
					? ", but note that \(value) is not a valid octal number" : "; like, '0o\(value)'"
				return Kind.wrapped(
					"Leading 0 has no meaning. If you meant to create an octal number, use '0o' prefix\(hint). If you meant to create a string, please add quotation marks.")
			case .rangePrecedence(let action):
				// Two sentences on a line each, whatever their length.
				return "To \(action) a range, parenthesize the whole range.\n"
					+ "(Or parenthesize the whole endpoint expression, if you meant that.)"
			case .notYetImplemented(let feature):
				return "\(feature) not yet implemented. Sorry."
			case .adHoc(let payload):
				return payload
			case .nestedTooDeep:
				return Kind.nestedTooDeepText
			case .custom(_, _, let message):
				return message
			}
		}

		/// What is said about text nested too deep.
		static let nestedTooDeepText = "The program text is nested too deep"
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

	/// The errors in the order they are reported: those the parser stepped
	/// over, then the one that stopped it.
	public var errors: [SyntaxError] {
		if let panic {
			return sorrows + [panic]
		}
		return sorrows
	}

	/// The message of the exception to raise: that of the only error, or
	/// for a group the messages of the errors and then of the warnings,
	/// one per line.
	public var message: String {
		if !isGroup {
			return primary.message
		}
		return (errors + worries).map { $0.message }.joined(separator: "\n")
	}

	/// The report of the failure, as the exception shows itself when
	/// nothing catches it. The text does not end with a line break.
	///
	/// A single error is reported under a heading that names the source.
	/// A group has a bare heading, then every error with its place, then
	/// the warnings, indented, under a line of their own.
	/// - Parameter style: How the place of an error is marked.
	public func report(style: SyntaxError.ReportStyle = .plain) -> String {
		if !isGroup {
			return primary.report(style: style)
		}
		var text = style.heading + "\n"
		for error in errors {
			text += error.report(style: style, withHeading: false) + "\n"
		}
		if !worries.isEmpty {
			text += "Other potential difficulties:\n" + SyntaxError.indentedReports(of: worries, style: style)
		}
		// Every part ends its line; the report as a whole does not.
		text.removeLast()
		return text
	}
}
