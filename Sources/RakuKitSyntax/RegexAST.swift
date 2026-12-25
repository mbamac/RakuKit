// The syntax tree of a regex.
//
// A regex is a small language of its own inside the program. Its tree is kept
// apart from the tree of expressions, but the two meet: a regex literal is an
// expression, and a regex can hold blocks of code.

/// A regex written in the program, such as `/ \d+ /`.
public struct RegexLiteral: Equatable, Sendable {
	/// The pattern.
	public var pattern: RegexNode
	/// The scope the compilation environment opened for the regex. A regex is
	/// code with a lexical scope of its own: what the pattern declares and the
	/// blocks it holds belong to this scope.
	public var scope: ScopeID
	/// The source covered by the regex, delimiters included.
	public var range: SourceRange

	/// Creates a regex literal node.
	public init(pattern: RegexNode, scope: ScopeID, range: SourceRange) {
		self.pattern = pattern
		self.scope = scope
		self.range = range
	}
}

/// One node of a regex.
public struct RegexNode: Equatable, Sendable {
	/// What the node matches.
	public var kind: RegexNodeKind
	/// The source covered by the node.
	public var range: SourceRange

	/// Creates a regex node.
	public init(kind: RegexNodeKind, range: SourceRange) {
		self.kind = kind
		self.range = range
	}
}

/// The forms of a regex node.
public indirect enum RegexNodeKind: Equatable, Sendable {
	/// Nodes matched one after the other.
	case sequence([RegexNode])
	/// Branches of which one has to match.
	case alternation(RegexBranchOrder, [RegexNode])
	/// Branches that all have to match the same text.
	case conjunction(RegexBranchOrder, [RegexNode])
	/// Text matched as it is, grapheme by grapheme.
	case literal(String)
	/// One character of a built-in class, or one that is not of it.
	case builtinClass(RegexBuiltinClass, negated: Bool)
	/// One character of a class put together from lists, ranges, properties and other classes.
	case characterClass(RegexCharacterClass)
	/// A position in the text; matches without taking a character.
	case anchor(RegexAnchor)
	/// A node repeated.
	case quantified(RegexQuantifier)
	/// A call of another regex by name.
	case subrule(RegexSubrule)
	/// Square brackets: grouping without capture.
	case group(RegexNode)
	/// A capture of what the inner node matches.
	case capture(RegexCapture)
	/// A block of code run when the match reaches it; it always succeeds.
	case codeBlock(Block)
	/// A block of code whose truth decides whether the match goes on.
	case codeAssertion(Block, negated: Bool)
	/// A pattern that has to be followed by a closing pattern.
	case goal(RegexGoal)
	/// A node the match cannot go back into once it has matched: `atom:`,
	/// and every group and subrule where backtracking is switched off.
	case cut(RegexNode)
	/// A literal or a class matched with case or marks ignored.
	case modified(RegexMatchModifiers, RegexNode)
	/// A pattern that has to match, or must not match, in front of or
	/// behind the position; no text is taken.
	case lookaround(RegexLookaround)
	/// `<(` and `)>`: where the text of the match starts or ends.
	case captureMarker(isStart: Bool)
	/// `$0`, `$<name>`: the text an earlier capture matched.
	case backreference(RegexCaptureName)
	/// A variable or a block whose value is matched.
	case interpolation(RegexInterpolation)
	/// `<!>`: never matches.
	case fail
}

/// How text is compared, as `:i` and `:m` set it.
public struct RegexMatchModifiers: Equatable, Sendable {
	/// `:i`: letters match whatever their case.
	public var ignoresCase: Bool
	/// `:m`: letters match whatever marks they carry.
	public var ignoresMarks: Bool

	/// Creates a set of modifiers.
	public init(ignoresCase: Bool = false, ignoresMarks: Bool = false) {
		self.ignoresCase = ignoresCase
		self.ignoresMarks = ignoresMarks
	}

	/// True when text is compared as it is written.
	public var isPlain: Bool {
		!ignoresCase && !ignoresMarks
	}
}

/// A pattern looked for around the position without taking text.
public struct RegexLookaround: Equatable, Sendable {
	/// True for `after`: the pattern has to end at the position. It is
	/// matched forwards, from every start that could end there.
	public var isBehind: Bool
	/// True when the pattern must not match.
	public var isNegated: Bool
	/// The pattern.
	public var pattern: RegexNode
	/// The name the assertion captures an empty match under, for `<before …>`
	/// and `<after …>` written without `?`, `!` or a dot.
	public var captureName: String?

	/// Creates a lookaround node.
	public init(isBehind: Bool, isNegated: Bool, pattern: RegexNode, captureName: String? = nil) {
		self.isBehind = isBehind
		self.isNegated = isNegated
		self.pattern = pattern
		self.captureName = captureName
	}
}

/// The name of a capture: its number or its word.
public enum RegexCaptureName: Equatable, Sendable {
	/// `$0`, `$1`, …
	case positional(Int)
	/// `$<name>`
	case named(String)
}

/// A value of the program matched inside a regex.
public struct RegexInterpolation: Equatable, Sendable {
	/// Where the value comes from.
	public var source: RegexInterpolationSource
	/// True for the forms in angle brackets (`<$x>`, `<@x>`, `<{ … }>`): a
	/// string is compiled as a regex. False for a bare variable: a string
	/// is matched as it is.
	public var isPattern: Bool
	/// True when the elements of a list are tried in their order, as after
	/// `||`; false when the longest one that matches is taken.
	public var isSequential: Bool

	/// Creates an interpolation node.
	public init(source: RegexInterpolationSource, isPattern: Bool, isSequential: Bool = false) {
		self.source = source
		self.isPattern = isPattern
		self.isSequential = isSequential
	}
}

/// Where an interpolated value comes from.
public enum RegexInterpolationSource: Equatable, Sendable {
	/// A variable. An array is an alternation of its elements, the longest first.
	case variable(Expr)
	/// A block; its result is used.
	case block(Block)
}

/// How the branches of an alternation or a conjunction are tried.
public enum RegexBranchOrder: String, Equatable, Sendable {
	/// `|` and `&`: the branch with the longest declarative prefix first.
	case longestToken = "|"
	/// `||` and `&&`: in the order written.
	case sequential = "||"
}

/// The character classes that have a symbol of their own.
public enum RegexBuiltinClass: String, Equatable, Sendable, CaseIterable {
	/// `.`: any character.
	case any
	/// `\d`: a decimal digit.
	case digit
	/// `\w`: a letter, a digit or an underscore.
	case word
	/// `\s`: whitespace.
	case space
	/// `\h`: whitespace that stays on the line.
	case horizontalSpace
	/// `\v`: whitespace that ends a line.
	case verticalSpace
	/// `\n`: a line end, whichever way it is written.
	case newline
}

/// The positions a regex can ask for.
public enum RegexAnchor: String, Equatable, Sendable, CaseIterable {
	/// `^`: the start of the text.
	case startOfString = "^"
	/// `$`: the end of the text.
	case endOfString = "$"
	/// `^^`: the start of a line.
	case startOfLine = "^^"
	/// `$$`: the end of a line.
	case endOfLine = "$$"
	/// `<<`: between a non-word and a word character.
	case leftWordBoundary = "<<"
	/// `>>`: between a word and a non-word character.
	case rightWordBoundary = ">>"
	/// `<|w>`: either word boundary.
	case wordBoundary = "<|w>"
	/// `<!|w>`: anywhere but at a word boundary.
	case notWordBoundary = "<!|w>"
}

/// How a quantifier gives back what it took.
public enum RegexQuantifierMode: String, Equatable, Sendable {
	/// As much as possible first, then less.
	case greedy
	/// As little as possible first, then more.
	case frugal
	/// As much as possible, never less.
	case ratchet
}

/// A repeated node.
public struct RegexQuantifier: Equatable, Sendable {
	/// The node that is repeated.
	public var atom: RegexNode
	/// The least number of repetitions.
	public var minimum: Int
	/// The greatest number of repetitions; nil for no limit.
	public var maximum: Int?
	/// How the quantifier backtracks.
	public var mode: RegexQuantifierMode
	/// What has to stand between two repetitions, if anything.
	public var separator: RegexSeparator?
	/// A block that gives the bounds when the match reaches the quantifier;
	/// ``minimum`` and ``maximum`` are not used then.
	public var bounds: Block?

	/// Creates a quantifier node.
	public init(
		atom: RegexNode,
		minimum: Int,
		maximum: Int?,
		mode: RegexQuantifierMode = .greedy,
		separator: RegexSeparator? = nil,
		bounds: Block? = nil
	) {
		self.atom = atom
		self.minimum = minimum
		self.maximum = maximum
		self.mode = mode
		self.separator = separator
		self.bounds = bounds
	}
}

/// The separator of a quantifier.
public struct RegexSeparator: Equatable, Sendable {
	/// What stands between two repetitions.
	public var pattern: RegexNode
	/// True for `%%`: the separator may also follow the last repetition.
	public var allowsTrailing: Bool

	/// Creates a separator node.
	public init(pattern: RegexNode, allowsTrailing: Bool) {
		self.pattern = pattern
		self.allowsTrailing = allowsTrailing
	}
}

/// What a call of another regex leaves in the match.
public enum RegexSubruleBinding: Equatable, Sendable {
	/// `<name>`: the result is captured under the given name.
	case capture(as: String)
	/// `<.name>`: the text is matched and nothing is captured.
	case nonCapturing
	/// `<?name>` and `<!name>`: only whether it would match counts; no text is taken.
	case lookahead(negated: Bool)
}

/// A call of another regex by name.
///
/// The name is resolved by the compiler: it is a built-in rule such as
/// `alpha`, a regex in lexical scope, or a method of the grammar.
public struct RegexSubrule: Equatable, Sendable {
	/// The name of the regex that is called.
	public var name: String
	/// What the call leaves in the match.
	public var binding: RegexSubruleBinding
	/// The arguments, if any are written.
	public var arguments: ArgumentList?
	/// Further names the result is captured under, as `x` in `<x=name>`.
	public var aliases: [String]
	/// For a regex declared in lexical scope: the variable that holds it.
	/// Nil for a name that is a built-in rule or a method of the grammar.
	public var callee: Expr?
	/// True when ``callee`` gives a method of a grammar, as for a name
	/// with packages in front of it (`<Outer::Inner::rule>`): it is called
	/// with the match in progress as its one argument, like a method of
	/// the grammar the regex belongs to. A regex of the lexical scope is
	/// called with the text and the position instead.
	public var calleeIsMethod = false
	/// For a call with arguments: a block that makes the call. Its topic is
	/// the match in progress, and its one statement calls the method
	/// ``name`` on the topic with ``arguments``, in a scope of its own
	/// nested in that of the regex. Kept behind an array so that the node
	/// stays small.
	var callStorage: [Block] = []

	/// The block that makes a call with arguments; nil for a call without.
	public var call: Block? {
		get { callStorage.first }
		set { callStorage = newValue.map { [$0] } ?? [] }
	}

	/// Creates a subrule node.
	public init(
		name: String, binding: RegexSubruleBinding, arguments: ArgumentList? = nil, aliases: [String] = [],
		callee: Expr? = nil, call: Block? = nil
	) {
		self.name = name
		self.binding = binding
		self.arguments = arguments
		self.aliases = aliases
		self.callee = callee
		self.callStorage = call.map { [$0] } ?? []
	}
}

/// The declarators of a named regex.
public enum RegexDeclarator: String, Equatable, Sendable {
	/// `regex`: the pattern backtracks.
	case regex
	/// `token`: the pattern does not go back into what has matched.
	case token
	/// `rule`: as `token`, and whitespace in the pattern matches whitespace.
	case rule
}

/// A regex declared as a method of a grammar, a class or a role:
/// `token name { … }`, and `proto token name {*}`.
///
/// The method is called on a match in progress and gives the match of its
/// pattern at the position of that match, or `Nil`. A name with `:sym<…>`
/// makes the method a candidate of the `proto` regex of the name in front
/// of the colon.
public struct RegexMethodDeclaration: Equatable, Sendable {
	/// The declarator.
	public var declarator: RegexDeclarator
	/// The name of the method as written, `:sym<…>` included.
	public var name: String
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The text between the brackets of `:sym<…>`; nil for a name without.
	/// Inside the pattern `<sym>` has been replaced by a capture named
	/// `sym` of this text.
	public var symbol: String?
	/// True for a `proto`: the method chooses among the candidates, and
	/// ``regex`` is nil.
	public var isProto: Bool
	/// The pattern; nil for a `proto`.
	public var regex: RegexLiteral?
	/// True for the node that stands inside the method of ``method``: an
	/// expression that matches the pattern on the object the method was
	/// called on and gives the match or `Nil`. False for the declaration.
	public var isBody: Bool
	var methodStorage: [MethodDeclaration] = []
	/// The traits the language does not define, written between the name
	/// or the signature and the pattern, in source order; see
	/// ``CustomTrait``. Empty for nearly every regex.
	public var customTraits: [CustomTrait] = []

	/// For a regex with parameters, or one whose pattern needs values of
	/// the program (code, variables, calls with arguments): the method the
	/// class gets under ``name``. Its scope holds the parameters, `self`
	/// and a `$/` of its own, which the code inside the pattern sees; its
	/// body is one statement, this declaration again with ``isBody`` set.
	/// Nil for a pattern that needs nothing of the program: the regex is
	/// then the method itself.
	public var method: MethodDeclaration? {
		get { methodStorage.first }
		set { methodStorage = newValue.map { [$0] } ?? [] }
	}

	/// Creates a regex method node.
	public init(
		declarator: RegexDeclarator, name: String, nameRange: SourceRange, symbol: String? = nil, isProto: Bool = false,
		regex: RegexLiteral?, isBody: Bool = false, method: MethodDeclaration? = nil
	) {
		self.declarator = declarator
		self.name = name
		self.nameRange = nameRange
		self.symbol = symbol
		self.isProto = isProto
		self.regex = regex
		self.isBody = isBody
		self.methodStorage = method.map { [$0] } ?? []
	}
}

/// A capture.
public struct RegexCapture: Equatable, Sendable {
	/// The name of a named capture; nil for a positional one, which is numbered by its place in the pattern.
	public var name: String?
	/// The number written for a positional capture, as in `$2=(…)`; nil
	/// when the place in the pattern gives the number.
	public var index: Int?
	/// What is captured.
	public var pattern: RegexNode
	/// True for parentheses: the captures made inside belong to this
	/// capture. False for a name given to a pattern that is no capture
	/// (`$<x>=[…]`): the captures made inside stay where they would be
	/// without the name.
	public var holdsCaptures: Bool

	/// Creates a capture node.
	public init(name: String?, index: Int? = nil, pattern: RegexNode, holdsCaptures: Bool = true) {
		self.name = name
		self.index = index
		self.pattern = pattern
		self.holdsCaptures = holdsCaptures
	}
}

/// A pattern between an opening that has already matched and the closing it requires.
public struct RegexGoal: Equatable, Sendable {
	/// The closing pattern.
	public var goal: RegexNode
	/// The pattern in front of the closing one.
	public var pattern: RegexNode

	/// Creates a goal node.
	public init(goal: RegexNode, pattern: RegexNode) {
		self.goal = goal
		self.pattern = pattern
	}
}

/// A character class put together from sets that are added and taken away.
public struct RegexCharacterClass: Equatable, Sendable {
	/// The sets in source order.
	public var terms: [RegexClassTerm]

	/// Creates a character class node.
	public init(terms: [RegexClassTerm]) {
		self.terms = terms
	}
}

/// One set of a character class.
public struct RegexClassTerm: Equatable, Sendable {
	/// True when the set is taken away from what the terms before it gave.
	public var isSubtracted: Bool
	/// The set.
	public var set: RegexClassSet

	/// Creates a term of a character class.
	public init(isSubtracted: Bool, set: RegexClassSet) {
		self.isSubtracted = isSubtracted
		self.set = set
	}
}

/// The sets a character class is put together from.
public enum RegexClassSet: Equatable, Sendable {
	/// Characters and ranges listed in brackets.
	case items([RegexClassItem])
	/// The characters that have a Unicode property.
	case property(RegexUnicodeProperty)
	/// The characters another rule matches, such as `alpha`.
	case named(String)
}

/// One entry of a bracketed list of characters.
public enum RegexClassItem: Equatable, Sendable {
	/// One character.
	case character(String)
	/// All characters from the first to the second, both included.
	case range(String, String)
	/// A built-in class, or its complement.
	case builtin(RegexBuiltinClass, negated: Bool)
}

/// A Unicode property used as a set of characters.
public struct RegexUnicodeProperty: Equatable, Sendable {
	/// The name of the property, or of a value of the general category or script.
	public var name: String
	/// The value the property has to have; nil when the name alone decides.
	public var value: String?
	/// True when the characters without the property are meant.
	public var isNegated: Bool

	/// Creates a property node.
	public init(name: String, value: String?, isNegated: Bool) {
		self.name = name
		self.value = value
		self.isNegated = isNegated
	}
}
