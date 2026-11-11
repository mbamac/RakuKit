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

	/// Creates a subrule node.
	public init(name: String, binding: RegexSubruleBinding, arguments: ArgumentList? = nil) {
		self.name = name
		self.binding = binding
		self.arguments = arguments
	}
}

/// A capture.
public struct RegexCapture: Equatable, Sendable {
	/// The name of a named capture; nil for a positional one, which is numbered by its place in the pattern.
	public var name: String?
	/// What is captured.
	public var pattern: RegexNode

	/// Creates a capture node.
	public init(name: String?, pattern: RegexNode) {
		self.name = name
		self.pattern = pattern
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
