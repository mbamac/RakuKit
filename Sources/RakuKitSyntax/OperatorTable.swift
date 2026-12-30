// The operator table: the data that drives the expression parser.

/// The grammatical category of an operator.
public enum OperatorCategory: String, Sendable, Hashable, CaseIterable {
	/// A symbol that stands for a value, such as `now`.
	case term
	/// An operator written before its operand.
	case prefix
	/// An operator written between its operands.
	case infix
	/// An operator written after its operand.
	case postfix
	/// A pair of delimiters around an expression, such as `( )`.
	case circumfix
	/// A pair of delimiters after an operand, such as the subscript `[ ]`.
	case postcircumfix
}

/// How operators of equal precedence combine.
public enum Associativity: String, Sendable, Hashable {
	/// `a op b op c` is `(a op b) op c`.
	case left
	/// `a op b op c` is `a op (b op c)`.
	case right
	/// `a op b op c` is an error.
	case non
	/// `a op b op c` is `(a op b) and (b op c)`, with `b` evaluated once.
	case chain
	/// `a op b op c` is one operation on the list `a, b, c`; only the same operator may repeat.
	case list
	/// The operator takes one operand.
	case unary
}

/// The binding strength of an operator. A greater value binds tighter.
///
/// A precedence is a path: the rank of a standard level followed by steps
/// taken from it. This leaves room for any number of levels between two
/// existing ones, which a program needs when it declares an operator as
/// tighter or looser than another.
public struct Precedence: Hashable, Comparable, Sendable {
	/// The rank of the standard level, then +1 for each step tighter and -1 for each step looser.
	private let path: [Int8]

	/// Creates the precedence of a standard level.
	init(rank: Int8) {
		path = [rank]
	}

	private init(path: [Int8]) {
		self.path = path
	}

	/// A precedence just above this one: tighter than it, looser than everything that was tighter.
	public var tighter: Precedence {
		return Precedence(path: path + [1])
	}

	/// A precedence just below this one: looser than it, tighter than everything that was looser.
	public var looser: Precedence {
		return Precedence(path: path + [-1])
	}

	/// True when `lhs` binds looser than `rhs`.
	public static func < (lhs: Precedence, rhs: Precedence) -> Bool {
		// A path that ends early compares as if it continued with zeros, so
		// a level sits between its looser and its tighter neighbours.
		let count = max(lhs.path.count, rhs.path.count)
		for index in 0..<count {
			let left = index < lhs.path.count ? lhs.path[index] : 0
			let right = index < rhs.path.count ? rhs.path[index] : 0
			if left != right {
				return left < right
			}
		}
		return false
	}
}

/// A named standard precedence level.
public struct PrecedenceLevel: Equatable, Sendable {
	/// The name of the level, for example `multiplicative`.
	public let name: String

	/// The binding strength of the level.
	public let precedence: Precedence

	/// The associativity an operator of this level has unless its entry says otherwise.
	public let associativity: Associativity

	/// Creates a level.
	public init(name: String, precedence: Precedence, associativity: Associativity) {
		self.name = name
		self.precedence = precedence
		self.associativity = associativity
	}
}

/// Properties of an operator that metaoperators and the compiler ask about.
public struct OperatorTraits: OptionSet, Hashable, Sendable {
	/// The bit set of the traits.
	public let rawValue: UInt8

	/// Creates a set of traits from its bits.
	public init(rawValue: UInt8) {
		self.rawValue = rawValue
	}

	/// The result is a truth value, so the operator can be negated.
	public static let iffy = OperatorTraits(rawValue: 1 << 0)
	/// The result has another type than the operands, so the operator cannot be turned into an assignment.
	public static let diffy = OperatorTraits(rawValue: 1 << 1)
	/// The operator has syntax of its own and cannot take part in metaoperators.
	public static let fiddly = OperatorTraits(rawValue: 1 << 2)
	/// At least one operand is evaluated only when needed.
	public static let thunky = OperatorTraits(rawValue: 1 << 3)
}

/// Operators the parser treats structurally instead of as plain applications.
public enum OperatorRole: Sendable, Hashable {
	/// A plain application of the operator to its operands.
	case ordinary
	/// `=`: item or list assignment, chosen by the form of the left side.
	case assignment
	/// `:=`: binding; the right side is one value whatever the left side is.
	case binding
	/// `??`: the conditional operator, closed by `!!`.
	case conditional
	/// `.` with space before it: a method call on the left operand.
	case methodCall
	/// `.=`: a method call that assigns its result to the left operand.
	case methodCallAssignment
	/// `,`: the list separator; it may end a list without a right operand.
	case comma
	/// `temp` and `let`: the operand is what gets its value back when the
	/// block is left, not a value to compute with.
	case localizer
	/// A routine named in square brackets where an infix operator is
	/// expected, as in `3 [&atan2] 4`: a call of the routine with the two
	/// operands. The symbol of the entry is the name with its `&`.
	case infixedFunction
	/// A prefix operator with `«` or `<<` directly after it, as in `-« @a`:
	/// it is applied to every element of its operand. No entry of the
	/// table has this role; the parser gives it to the copy of an entry
	/// that waits for such an operand.
	case hyperPrefix
}

/// One operator: a line of the operator table.
public struct OperatorEntry: Equatable, Sendable {
	/// The grammatical category.
	public var category: OperatorCategory

	/// The symbol as written; for circumfix and postcircumfix operators, the opening delimiter.
	public var symbol: String

	/// The closing delimiter of a circumfix or postcircumfix operator.
	public var closing: String?

	/// The binding strength.
	public var precedence: Precedence

	/// How the operator combines with operators of equal precedence.
	public var associativity: Associativity

	/// Properties metaoperators and the compiler ask about.
	public var traits: OperatorTraits

	/// Whether the parser builds a dedicated node for the operator.
	public var role: OperatorRole

	/// The symbol of the operator this one is another spelling of, for example `*` for `×`.
	public var aliasOf: String?

	/// True when the text being parsed declares a routine for the operator
	/// in a scope that is still open: a new operator, or one more routine
	/// for a standard one. A use of the operator has to find that routine.
	public var isDeclaredInProgram = false

	/// Creates an operator entry.
	public init(
		category: OperatorCategory,
		symbol: String,
		closing: String? = nil,
		precedence: Precedence,
		associativity: Associativity,
		traits: OperatorTraits = [],
		role: OperatorRole = .ordinary,
		aliasOf: String? = nil
	) {
		self.category = category
		self.symbol = symbol
		self.closing = closing
		self.precedence = precedence
		self.associativity = associativity
		self.traits = traits
		self.role = role
		self.aliasOf = aliasOf
	}

	/// The symbol with alternative spellings resolved.
	public var canonicalSymbol: String {
		return aliasOf ?? symbol
	}

	/// The name of the routine that implements the operator, for example `infix:<+>`.
	public var routineName: String {
		return OperatorEntry.routineName(category: category, symbol: canonicalSymbol, closing: closing)
	}

	/// Builds the routine name of an operator.
	static func routineName(category: OperatorCategory, symbol: String, closing: String?) -> String {
		var body = symbol
		if let closing {
			body += " " + closing
		}
		// Angle brackets cannot quote a symbol that contains them, and the
		// other pair cannot quote one that holds what it would take for
		// more than a character: such a symbol stands in angle brackets
		// with a backslash in front of each of its own.
		let scalars = body.unicodeScalars
		let hasAngle = scalars.contains("<") || scalars.contains(">")
		if hasAngle && !scalars.contains(where: { CharacterClass.isOne($0, of: "«»$\\\"'") }) {
			return "\(category.rawValue):«\(body)»"
		}
		if hasAngle {
			var escaped = String.UnicodeScalarView()
			for scalar in scalars {
				if scalar == "<" || scalar == ">" {
					escaped.append("\\")
				}
				escaped.append(scalar)
			}
			return "\(category.rawValue):<\(String(escaped))>"
		}
		return "\(category.rawValue):<\(body)>"
	}

	/// The text between the brackets of a routine name without the
	/// backslashes ``routineName(category:symbol:closing:)`` puts in front
	/// of angle brackets.
	private static func unescapedAngles(_ text: Substring) -> String {
		let scalars = Array(text.unicodeScalars)
		var plain = String.UnicodeScalarView()
		for (index, scalar) in scalars.enumerated() {
			if scalar == "\\", index + 1 < scalars.count, scalars[index + 1] == "<" || scalars[index + 1] == ">" {
				continue
			}
			plain.append(scalar)
		}
		return String(plain)
	}

	/// Takes the name of the routine behind an operator apart, as
	/// ``routineName`` builds it: `infix:<+>`, `circumfix:«< >»`.
	/// - Parameter name: The name, without the sigil `&`.
	/// - Returns: The category, the symbol and the closing part of an
	///   operator that has one; nil for a name of any other form.
	public static func parts(
		ofRoutineNamed name: String
	) -> (category: OperatorCategory, symbol: String, closing: String?)? {
		guard let colon = name.firstIndex(of: ":"), let category = OperatorCategory(rawValue: String(name[..<colon])) else {
			return nil
		}
		let bracketed = name[name.index(after: colon)...]
		guard let opener = bracketed.first, let closer = bracketed.last, bracketed.count > 2,
			(opener == "<" && closer == ">") || (opener == "«" && closer == "»")
		else {
			return nil
		}
		let words = bracketed.dropFirst().dropLast().split(separator: " ", omittingEmptySubsequences: true)
		let takesTwo = category == .circumfix || category == .postcircumfix
		guard words.count == (takesTwo ? 2 : 1) else {
			return nil
		}
		if opener == "<" {
			return (category, unescapedAngles(words[0]), takesTwo ? unescapedAngles(words[1]) : nil)
		}
		return (category, String(words[0]), takesTwo ? String(words[1]) : nil)
	}

	/// The operator a routine name stands for, as it binds when nothing
	/// says otherwise: an infix operator like `+`, a prefix operator like
	/// the prefix `-`, a postfix operator like `++`, delimiters after an
	/// operand like a subscript.
	/// - Parameter name: The name of the routine, without the sigil `&`.
	/// - Returns: The entry, or nil for a name that is not that of the routine of an operator.
	public static func declared(routineNamed name: String) -> OperatorEntry? {
		guard let parts = parts(ofRoutineNamed: name) else {
			return nil
		}
		var entry: OperatorEntry
		switch parts.category {
		case .infix:
			entry = .infix(parts.symbol, .additive)
		case .prefix:
			entry = .prefix(parts.symbol, .symbolicUnary)
		case .postfix:
			entry = .postfix(parts.symbol, .autoincrement)
		case .term:
			entry = .term(parts.symbol)
		case .circumfix:
			entry = .circumfix(parts.symbol, parts.closing ?? "")
		case .postcircumfix:
			entry = .postcircumfix(parts.symbol, parts.closing ?? "")
		}
		entry.isDeclaredInProgram = true
		return entry
	}

	/// An infix operator of a standard level.
	public static func infix(
		_ symbol: String,
		_ level: PrecedenceLevel,
		associativity: Associativity? = nil,
		traits: OperatorTraits = [],
		role: OperatorRole = .ordinary,
		aliasOf: String? = nil
	) -> OperatorEntry {
		return OperatorEntry(
			category: .infix, symbol: symbol, precedence: level.precedence,
			associativity: associativity ?? level.associativity, traits: traits, role: role, aliasOf: aliasOf)
	}

	/// A prefix operator of a standard level.
	public static func prefix(
		_ symbol: String,
		_ level: PrecedenceLevel,
		traits: OperatorTraits = [],
		role: OperatorRole = .ordinary,
		aliasOf: String? = nil
	) -> OperatorEntry {
		return OperatorEntry(
			category: .prefix, symbol: symbol, precedence: level.precedence,
			associativity: .unary, traits: traits, role: role, aliasOf: aliasOf)
	}

	/// A postfix operator of a standard level.
	public static func postfix(
		_ symbol: String,
		_ level: PrecedenceLevel,
		traits: OperatorTraits = [],
		aliasOf: String? = nil
	) -> OperatorEntry {
		return OperatorEntry(
			category: .postfix, symbol: symbol, precedence: level.precedence,
			associativity: .unary, traits: traits, aliasOf: aliasOf)
	}

	/// A symbol that stands for a value.
	public static func term(_ symbol: String) -> OperatorEntry {
		return OperatorEntry(category: .term, symbol: symbol, precedence: .term, associativity: .non)
	}

	/// A pair of delimiters around an expression.
	public static func circumfix(_ opening: String, _ closing: String) -> OperatorEntry {
		return OperatorEntry(
			category: .circumfix, symbol: opening, closing: closing, precedence: .term, associativity: .non)
	}

	/// A pair of delimiters after an operand.
	public static func postcircumfix(_ opening: String, _ closing: String) -> OperatorEntry {
		return OperatorEntry(
			category: .postcircumfix, symbol: opening, closing: closing, precedence: .methodCall,
			associativity: .unary)
	}
}

/// The operators known at one point of a program.
///
/// The table is a value: a block keeps a copy when it opens and puts it back
/// when it closes, so an operator declared inside the block ends with it.
public struct OperatorTable: Sendable {
	/// The standard precedence levels, tightest first.
	public private(set) var levels: [PrecedenceLevel]

	/// Entries by category and symbol.
	private var entriesByCategory: [OperatorCategory: [String: OperatorEntry]] = [:]

	/// Entries by category and first scalar of the symbol, longest symbol first.
	private var candidates: [OperatorCategory: [Unicode.Scalar: [Candidate]]] = [:]

	private struct Candidate: Sendable {
		let entry: OperatorEntry
		let scalars: [Unicode.Scalar]
		/// The symbol ends in a word character, so it must not run into a following word.
		let isWordLike: Bool
	}

	/// A symbol found in source text.
	public struct Match: Sendable {
		/// The operator found.
		public let entry: OperatorEntry
		/// The number of scalars the symbol takes.
		public let length: Int
	}

	/// Creates a table.
	/// - Parameters:
	///   - levels: The named precedence levels, tightest first.
	///   - entries: The operators.
	public init(levels: [PrecedenceLevel], entries: [OperatorEntry]) {
		self.levels = levels
		for entry in entries {
			add(entry)
		}
	}

	/// Adds an operator, replacing an entry of the same category and symbol.
	public mutating func add(_ entry: OperatorEntry) {
		let scalars = Array(entry.symbol.unicodeScalars)
		guard let first = scalars.first, let last = scalars.last else {
			return
		}
		entriesByCategory[entry.category, default: [:]][entry.symbol] = entry

		let candidate = Candidate(entry: entry, scalars: scalars, isWordLike: CharacterClass.isWord(last))
		var list = candidates[entry.category, default: [:]][first, default: []]
		list.removeAll { $0.entry.symbol == entry.symbol }
		// Longest first, so that the first candidate that fits is the longest match.
		let index = list.firstIndex { $0.scalars.count < scalars.count } ?? list.count
		list.insert(candidate, at: index)
		candidates[entry.category, default: [:]][first] = list
	}

	/// Records that the program declares a routine for an operator: the
	/// entry of the operator and those of its other spellings get
	/// ``OperatorEntry/isDeclaredInProgram``.
	/// - Parameters:
	///   - category: The category of the operator.
	///   - canonicalSymbol: The symbol the routine is named with.
	public mutating func markDeclaredInProgram(_ category: OperatorCategory, canonicalSymbol: String) {
		guard let bySymbol = entriesByCategory[category] else {
			return
		}
		for var entry in bySymbol.values where entry.canonicalSymbol == canonicalSymbol && !entry.isDeclaredInProgram {
			entry.isDeclaredInProgram = true
			add(entry)
		}
	}

	/// Records that the program declares a routine for one spelling of an
	/// operator: the entry with exactly this symbol gets
	/// ``OperatorEntry/isDeclaredInProgram``, its other spellings do not.
	/// - Parameters:
	///   - category: The category of the operator.
	///   - symbol: The symbol the routine is named with.
	public mutating func markDeclaredInProgram(_ category: OperatorCategory, symbol: String) {
		guard var entry = entriesByCategory[category]?[symbol], !entry.isDeclaredInProgram else {
			return
		}
		entry.isDeclaredInProgram = true
		add(entry)
	}

	/// The operator with the given category and symbol, if the table has one.
	public func entry(_ category: OperatorCategory, _ symbol: String) -> OperatorEntry? {
		return entriesByCategory[category]?[symbol]
	}

	/// All operators of a category, ordered by symbol.
	public func entries(in category: OperatorCategory) -> [OperatorEntry] {
		guard let bySymbol = entriesByCategory[category] else {
			return []
		}
		return bySymbol.keys.sorted().compactMap { bySymbol[$0] }
	}

	/// All operators of a precedence, ordered by category and symbol.
	public func entries(at precedence: Precedence) -> [OperatorEntry] {
		var result: [OperatorEntry] = []
		for category in OperatorCategory.allCases {
			result += entries(in: category).filter { $0.precedence == precedence }
		}
		return result
	}

	/// The standard level with the given name.
	public func level(named name: String) -> PrecedenceLevel? {
		return levels.first { $0.name == name }
	}

	/// The longest operator of a category whose symbol starts at `index`.
	///
	/// A symbol that ends in a word character matches only when no word
	/// character follows it: `x` is an operator in `'a' x 3` and part of a
	/// name in `xyz`.
	public func longestMatch(_ category: OperatorCategory, in scalars: [Unicode.Scalar], at index: Int) -> Match? {
		guard index >= 0, index < scalars.count, let list = candidates[category]?[scalars[index]] else {
			return nil
		}
		search: for candidate in list {
			let count = candidate.scalars.count
			if index + count > scalars.count {
				continue
			}
			var offset = 1
			while offset < count {
				if scalars[index + offset] != candidate.scalars[offset] {
					continue search
				}
				offset += 1
			}
			if candidate.isWordLike && index + count < scalars.count && CharacterClass.isWord(scalars[index + count]) {
				continue
			}
			return Match(entry: candidate.entry, length: count)
		}
		return nil
	}

	/// The longest operator of a category at the start of a text.
	public func longestMatch(_ category: OperatorCategory, in text: String) -> Match? {
		return longestMatch(category, in: Array(text.unicodeScalars), at: 0)
	}
}
