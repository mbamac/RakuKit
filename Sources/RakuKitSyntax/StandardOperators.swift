// The standard precedence levels and operators of the language, as data.
//
// To add a standard operator, add one line to `makeStandardEntries()` that
// names its symbol and level; nothing else in the parser needs to change
// unless the operator has syntax of its own.

extension Precedence {
	/// Terms and circumfix operators; tighter than every operator.
	public static let term = Precedence(rank: 25)
	/// Method calls and subscripts.
	public static let methodCall = Precedence(rank: 24)
	/// `++` and `--`.
	public static let autoincrement = Precedence(rank: 23)
	/// `**`.
	public static let exponentiation = Precedence(rank: 22)
	/// Symbolic prefix operators such as `-` and `!`.
	public static let symbolicUnary = Precedence(rank: 21)
	/// `*`, `/`, `%` and the bitwise "and" and shift operators.
	public static let multiplicative = Precedence(rank: 20)
	/// `+`, `-` and the bitwise "or" and "xor" operators.
	public static let additive = Precedence(rank: 19)
	/// `x` and `xx`.
	public static let replication = Precedence(rank: 18)
	/// `~`.
	public static let concatenation = Precedence(rank: 17)
	/// `&`.
	public static let junctiveAnd = Precedence(rank: 16)
	/// `|` and `^`.
	public static let junctiveOr = Precedence(rank: 15)
	/// Named unary operators.
	public static let namedUnary = Precedence(rank: 14)
	/// `..`, `<=>`, `cmp`, `but` and the like.
	public static let structural = Precedence(rank: 13)
	/// Comparisons.
	public static let chaining = Precedence(rank: 12)
	/// `&&`.
	public static let tightAnd = Precedence(rank: 11)
	/// `||`, `//`, `^^`, `min`, `max`.
	public static let tightOr = Precedence(rank: 10)
	/// `?? !!` and the flip-flop operators.
	public static let conditional = Precedence(rank: 9)
	/// `=`, `:=`, `=>`.
	public static let itemAssignment = Precedence(rank: 8)
	/// `so` and `not`.
	public static let looseUnary = Precedence(rank: 7)
	/// `,`.
	public static let comma = Precedence(rank: 6)
	/// `Z`, `X`, `...`.
	public static let listInfix = Precedence(rank: 5)
	/// Calls written without parentheses; the right side of a list assignment.
	public static let listPrefix = Precedence(rank: 4)
	/// `and`, `andthen`.
	public static let looseAnd = Precedence(rank: 3)
	/// `or`, `xor`, `orelse`.
	public static let looseOr = Precedence(rank: 2)
	/// `==>` and `<==`.
	public static let sequencer = Precedence(rank: 1)
}

extension PrecedenceLevel {
	/// Terms take no operands, so the associativity of this level is never consulted.
	public static let term = PrecedenceLevel(name: "term", precedence: .term, associativity: .non)
	/// Method calls and subscripts.
	public static let methodCall = PrecedenceLevel(name: "method call", precedence: .methodCall, associativity: .unary)
	/// `++` and `--`.
	public static let autoincrement = PrecedenceLevel(name: "autoincrement", precedence: .autoincrement, associativity: .unary)
	/// `**`.
	public static let exponentiation = PrecedenceLevel(name: "exponentiation", precedence: .exponentiation, associativity: .right)
	/// Symbolic prefix operators.
	public static let symbolicUnary = PrecedenceLevel(name: "symbolic unary", precedence: .symbolicUnary, associativity: .unary)
	/// `*`, `/`, `%` and the bitwise "and" and shift operators.
	public static let multiplicative = PrecedenceLevel(name: "multiplicative", precedence: .multiplicative, associativity: .left)
	/// `+`, `-` and the bitwise "or" and "xor" operators.
	public static let additive = PrecedenceLevel(name: "additive", precedence: .additive, associativity: .left)
	/// `x` and `xx`.
	public static let replication = PrecedenceLevel(name: "replication", precedence: .replication, associativity: .left)
	/// `~`.
	public static let concatenation = PrecedenceLevel(name: "concatenation", precedence: .concatenation, associativity: .left)
	/// `&`.
	public static let junctiveAnd = PrecedenceLevel(name: "junctive and", precedence: .junctiveAnd, associativity: .list)
	/// `|` and `^`.
	public static let junctiveOr = PrecedenceLevel(name: "junctive or", precedence: .junctiveOr, associativity: .list)
	/// Named unary operators.
	public static let namedUnary = PrecedenceLevel(name: "named unary", precedence: .namedUnary, associativity: .unary)
	/// `..`, `<=>`, `cmp`, `but` and the like.
	public static let structural = PrecedenceLevel(name: "structural", precedence: .structural, associativity: .non)
	/// Comparisons.
	public static let chaining = PrecedenceLevel(name: "chaining", precedence: .chaining, associativity: .chain)
	/// `&&`.
	public static let tightAnd = PrecedenceLevel(name: "tight and", precedence: .tightAnd, associativity: .left)
	/// `||`, `//`, `^^`, `min`, `max`.
	public static let tightOr = PrecedenceLevel(name: "tight or", precedence: .tightOr, associativity: .left)
	/// `?? !!` and the flip-flop operators.
	public static let conditional = PrecedenceLevel(name: "conditional", precedence: .conditional, associativity: .right)
	/// `=`, `:=`, `=>`.
	public static let itemAssignment = PrecedenceLevel(name: "item assignment", precedence: .itemAssignment, associativity: .right)
	/// `so` and `not`.
	public static let looseUnary = PrecedenceLevel(name: "loose unary", precedence: .looseUnary, associativity: .unary)
	/// `,`.
	public static let comma = PrecedenceLevel(name: "comma", precedence: .comma, associativity: .list)
	/// `Z`, `X`, `...`.
	public static let listInfix = PrecedenceLevel(name: "list infix", precedence: .listInfix, associativity: .list)
	/// Calls written without parentheses.
	public static let listPrefix = PrecedenceLevel(name: "list prefix", precedence: .listPrefix, associativity: .right)
	/// `and`, `andthen`.
	public static let looseAnd = PrecedenceLevel(name: "loose and", precedence: .looseAnd, associativity: .left)
	/// `or`, `xor`, `orelse`.
	public static let looseOr = PrecedenceLevel(name: "loose or", precedence: .looseOr, associativity: .left)
	/// `==>` and `<==`.
	public static let sequencer = PrecedenceLevel(name: "sequencer", precedence: .sequencer, associativity: .list)

	/// The standard levels, tightest first.
	public static let standard: [PrecedenceLevel] = [
		.term, .methodCall, .autoincrement, .exponentiation, .symbolicUnary, .multiplicative, .additive,
		.replication, .concatenation, .junctiveAnd, .junctiveOr, .namedUnary, .structural, .chaining,
		.tightAnd, .tightOr, .conditional, .itemAssignment, .looseUnary, .comma, .listInfix, .listPrefix,
		.looseAnd, .looseOr, .sequencer,
	]
}

extension OperatorEntry {
	/// Several infix operators of one level that share their properties.
	static func infixes(
		_ level: PrecedenceLevel,
		_ symbols: [String],
		associativity: Associativity? = nil,
		traits: OperatorTraits = []
	) -> [OperatorEntry] {
		return symbols.map { OperatorEntry.infix($0, level, associativity: associativity, traits: traits) }
	}

	/// Several prefix operators of one level.
	static func prefixes(_ level: PrecedenceLevel, _ symbols: [String]) -> [OperatorEntry] {
		return symbols.map { OperatorEntry.prefix($0, level) }
	}

	/// Several postfix operators of one level.
	static func postfixes(_ level: PrecedenceLevel, _ symbols: [String]) -> [OperatorEntry] {
		return symbols.map { OperatorEntry.postfix($0, level) }
	}

	/// Other spellings of infix operators: pairs of the alternative symbol and the symbol it stands for.
	static func infixAliases(
		_ level: PrecedenceLevel,
		_ pairs: [(String, String)],
		associativity: Associativity? = nil,
		traits: OperatorTraits = []
	) -> [OperatorEntry] {
		return pairs.map {
			OperatorEntry.infix($0.0, level, associativity: associativity, traits: traits, aliasOf: $0.1)
		}
	}
}

extension OperatorTable {
	/// The operators every program starts with.
	public static let standard = OperatorTable(levels: PrecedenceLevel.standard, entries: makeStandardEntries())

	private static func makeStandardEntries() -> [OperatorEntry] {
		let comparison: OperatorTraits = [.iffy, .diffy]
		let shortCircuit: OperatorTraits = [.thunky, .iffy]
		var entries: [OperatorEntry] = []

		// Terms.
		for symbol in ["self", "now", "time", "rand", "∅", "...", "???", "!!!", "*", "**"] {
			entries.append(.term(symbol))
		}

		// Circumfix and postcircumfix.
		entries.append(.circumfix("(", ")"))
		entries.append(.circumfix("[", "]"))
		entries.append(.circumfix("{", "}"))
		entries.append(.circumfix("<", ">"))
		entries.append(.circumfix("<<", ">>"))
		entries.append(.circumfix("«", "»"))
		entries.append(.postcircumfix("(", ")"))
		entries.append(.postcircumfix("[", "]"))
		entries.append(.postcircumfix("{", "}"))
		entries.append(.postcircumfix("<", ">"))
		entries.append(.postcircumfix("<<", ">>"))
		entries.append(.postcircumfix("«", "»"))

		// Method call level.
		entries.append(.postfix("i", .methodCall))

		// Autoincrement.
		entries += OperatorEntry.prefixes(.autoincrement, ["++", "--", "++⚛", "--⚛"])
		entries += OperatorEntry.postfixes(.autoincrement, ["++", "--", "⚛++", "⚛--"])

		// Exponentiation.
		entries.append(.infix("**", .exponentiation))

		// Symbolic unary.
		entries += OperatorEntry.prefixes(.symbolicUnary, ["+", "-", "~", "?", "!", "|", "+^", "~^", "?^", "^", "⚛"])
		entries.append(.prefix("−", .symbolicUnary, aliasOf: "-"))
		// The two words that give a variable its value back when the block is left.
		entries += ["temp", "let"].map { OperatorEntry.prefix($0, .symbolicUnary, role: .localizer) }

		// Method calls written with space before the dot share the level of symbolic unary operators.
		entries.append(.infix(".", .symbolicUnary, associativity: .left, traits: .fiddly, role: .methodCall))
		entries.append(.infix(".=", .symbolicUnary, associativity: .left, traits: .fiddly, role: .methodCallAssignment))

		// Multiplicative.
		entries += OperatorEntry.infixes(
			.multiplicative, ["*", "/", "div", "gcd", "lcm", "%", "mod", "+&", "~&", "+<", "+>", "~<", "~>"])
		entries += OperatorEntry.infixes(.multiplicative, ["%%", "?&"], traits: .iffy)
		entries += OperatorEntry.infixAliases(.multiplicative, [("×", "*"), ("÷", "/")])

		// Additive.
		entries += OperatorEntry.infixes(.additive, ["+", "-", "+|", "+^", "~|", "~^"])
		entries += OperatorEntry.infixes(.additive, ["?|", "?^"], traits: .iffy)
		entries += OperatorEntry.infixAliases(.additive, [("−", "-")])

		// Replication.
		entries.append(.infix("x", .replication))
		entries.append(.infix("xx", .replication, traits: .thunky))

		// Concatenation.
		entries += OperatorEntry.infixes(.concatenation, ["~", "o"])
		entries += OperatorEntry.infixAliases(.concatenation, [("∘", "o")])

		// Junctive and.
		entries += OperatorEntry.infixes(.junctiveAnd, ["&", "(&)", "(.)"])
		entries += OperatorEntry.infixAliases(.junctiveAnd, [("∩", "(&)"), ("⊍", "(.)")])

		// Junctive or.
		entries += OperatorEntry.infixes(.junctiveOr, ["|", "^", "(|)", "(^)", "(+)", "(-)"])
		entries += OperatorEntry.infixAliases(.junctiveOr, [("∪", "(|)"), ("⊖", "(^)"), ("⊎", "(+)"), ("∖", "(-)")])

		// Structural.
		entries += OperatorEntry.infixes(
			.structural, ["..", "^..", "..^", "^..^", "<=>", "leg", "cmp", "unicmp", "coll", "but", "does"],
			traits: .diffy)

		// Chaining.
		entries += OperatorEntry.infixes(
			.chaining,
			[
				"==", "!=", "<", "<=", ">", ">=", "eq", "ne", "lt", "le", "gt", "ge", "=:=", "===", "eqv",
				"before", "after", "~~", "!~~", "=~=", "(elem)", "(cont)", "(<)", "(>)", "(<=)", "(>=)", "(==)",
				"(<+)", "(>+)", "∉", "∌", "⊄", "⊅", "⊈", "⊉", "≢",
			],
			traits: comparison)
		entries += OperatorEntry.infixAliases(
			.chaining,
			[
				("⩵", "=="), ("≠", "!="), ("≤", "<="), ("≥", ">="), ("⩶", "==="), ("≅", "=~="),
				("∈", "(elem)"), ("∊", "(elem)"), ("∋", "(cont)"), ("∍", "(cont)"), ("⊂", "(<)"), ("⊃", "(>)"),
				("⊆", "(<=)"), ("⊇", "(>=)"), ("≡", "(==)"), ("≼", "(<+)"), ("≽", "(>+)"),
			],
			traits: comparison)

		// Tight and.
		entries.append(.infix("&&", .tightAnd, traits: shortCircuit))

		// Tight or.
		entries.append(.infix("||", .tightOr, traits: shortCircuit))
		entries.append(.infix("//", .tightOr, traits: .thunky))
		entries.append(.infix("^^", .tightOr, associativity: .list, traits: shortCircuit))
		entries += OperatorEntry.infixes(.tightOr, ["min", "max"], associativity: .list)

		// Conditional.
		entries.append(.infix("??", .conditional, traits: [.thunky, .fiddly], role: .conditional))
		entries += OperatorEntry.infixes(
			.conditional, ["ff", "^ff", "ff^", "^ff^", "fff", "^fff", "fff^", "^fff^"], traits: shortCircuit)

		// Item assignment.
		entries.append(.infix("=", .itemAssignment, traits: .fiddly, role: .assignment))
		entries.append(.infix(":=", .itemAssignment, traits: .fiddly, role: .binding))
		entries.append(.infix("::=", .itemAssignment, traits: .fiddly))
		entries += OperatorEntry.infixes(.itemAssignment, ["=>", "⚛=", "⚛+=", "⚛-=", "⚛−="])
		entries += OperatorEntry.infixAliases(.itemAssignment, [("⇒", "=>")])

		// Loose unary.
		entries += OperatorEntry.prefixes(.looseUnary, ["so", "not"])

		// Comma. It has syntax of its own in the parser, but metaoperators
		// take it like any other operator, so it is not marked fiddly.
		entries.append(.infix(",", .comma, role: .comma))

		// List infix.
		entries += OperatorEntry.infixes(.listInfix, ["Z", "X", "...", "...^", "^...", "^...^", "minmax"])
		entries += OperatorEntry.infixAliases(
			.listInfix, [("…", "..."), ("…^", "...^"), ("^…", "^..."), ("^…^", "^...^")])

		// Loose and.
		entries.append(.infix("and", .looseAnd, traits: shortCircuit))
		entries += OperatorEntry.infixes(.looseAnd, ["andthen", "notandthen"], associativity: .list, traits: .thunky)

		// Loose or.
		entries.append(.infix("or", .looseOr, traits: shortCircuit))
		entries.append(.infix("xor", .looseOr, associativity: .list, traits: shortCircuit))
		entries.append(.infix("orelse", .looseOr, associativity: .list, traits: .thunky))

		// Sequencer.
		entries += OperatorEntry.infixes(.sequencer, ["==>", "<==", "==>>", "<<=="])

		return entries
	}
}
