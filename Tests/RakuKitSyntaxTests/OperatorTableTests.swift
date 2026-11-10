// Tests of the operator table: the standard levels and their operators as
// data, longest-match lookup, and adding operators while a program is parsed.
// The expectations are written out here; they do not read the table's own
// definitions.

import RakuKitSyntax
import Testing

/// One standard level: its name, its associativity and the operators that must sit on it.
struct LevelExpectation: Sendable, CustomTestStringConvertible {
	let name: String
	/// Nil where the level is not consulted (terms take no operands).
	let associativity: Associativity?
	let operators: [Entry]

	struct Entry: Sendable {
		let category: OperatorCategory
		let symbol: String
	}

	var testDescription: String {
		return name
	}

	init(_ name: String, _ associativity: Associativity?, _ operators: [Entry] = []) {
		self.name = name
		self.associativity = associativity
		self.operators = operators
	}
}

private func infixes(_ symbols: String) -> [LevelExpectation.Entry] {
	return symbols.split(separator: " ").map { LevelExpectation.Entry(category: .infix, symbol: String($0)) }
}

private func prefixes(_ symbols: String) -> [LevelExpectation.Entry] {
	return symbols.split(separator: " ").map { LevelExpectation.Entry(category: .prefix, symbol: String($0)) }
}

private func postfixes(_ symbols: String) -> [LevelExpectation.Entry] {
	return symbols.split(separator: " ").map { LevelExpectation.Entry(category: .postfix, symbol: String($0)) }
}

private func terms(_ symbols: String) -> [LevelExpectation.Entry] {
	return symbols.split(separator: " ").map { LevelExpectation.Entry(category: .term, symbol: String($0)) }
}

private func circumfixes(_ openers: String) -> [LevelExpectation.Entry] {
	return openers.split(separator: " ").map { LevelExpectation.Entry(category: .circumfix, symbol: String($0)) }
}

private func postcircumfixes(_ openers: String) -> [LevelExpectation.Entry] {
	return openers.split(separator: " ").map { LevelExpectation.Entry(category: .postcircumfix, symbol: String($0)) }
}

// The 25 levels from the tightest to the loosest. The operators are those of
// the language's own precedence table; symbols the table treats structurally
// (`!!` closes `??`, `:` marks adverbs and invocant colons) are not entries.
let expectedLevels: [LevelExpectation] = [
	LevelExpectation(
		"term", nil,
		terms("self now time ∅ ... ??? !!!") + circumfixes("( [ { < << «")),
	LevelExpectation(
		"method call", .unary,
		postfixes("i") + postcircumfixes("( [ { < << «")),
	LevelExpectation(
		"autoincrement", .unary,
		prefixes("++ -- ++⚛ --⚛") + postfixes("++ -- ⚛++ ⚛--")),
	LevelExpectation("exponentiation", .right, infixes("**")),
	LevelExpectation(
		"symbolic unary", .unary,
		prefixes("+ - − ~ ? ! | +^ ~^ ?^ ^ ⚛") + infixes(". .=")),
	LevelExpectation(
		"multiplicative", .left,
		infixes("* × / ÷ div gcd lcm % mod +& ~& +< +> ~< ~> %% ?&")),
	LevelExpectation("additive", .left, infixes("+ - − +| +^ ~| ~^ ?| ?^")),
	LevelExpectation("replication", .left, infixes("x xx")),
	LevelExpectation("concatenation", .left, infixes("~ o ∘")),
	LevelExpectation("junctive and", .list, infixes("& (&) ∩ (.) ⊍")),
	LevelExpectation("junctive or", .list, infixes("| ^ (|) ∪ (^) ⊖ (+) ⊎ (-) ∖")),
	LevelExpectation("named unary", .unary),
	LevelExpectation("structural", .non, infixes(".. ^.. ..^ ^..^ <=> leg cmp unicmp coll but does")),
	LevelExpectation(
		"chaining", .chain,
		infixes(
			"== ⩵ != ≠ < <= ≤ > >= ≥ eq ne lt le gt ge =:= === ⩶ eqv before after ~~ !~~ =~= ≅ "
				+ "(elem) ∈ ∊ ∉ (cont) ∋ ∍ ∌ (<) ⊂ ⊄ (>) ⊃ ⊅ (<=) ⊆ ⊈ (>=) ⊇ ⊉ (==) ≡ ≢ (<+) ≼ (>+) ≽")),
	LevelExpectation("tight and", .left, infixes("&&")),
	LevelExpectation("tight or", .left, infixes("|| // ^^ min max")),
	LevelExpectation("conditional", .right, infixes("?? ff ^ff ff^ ^ff^ fff ^fff fff^ ^fff^")),
	LevelExpectation("item assignment", .right, infixes("= := => ⇒ ⚛= ⚛+= ⚛-= ⚛−=")),
	LevelExpectation("loose unary", .unary, prefixes("so not")),
	LevelExpectation("comma", .list, infixes(",")),
	LevelExpectation("list infix", .list, infixes("Z X ... … ...^ …^ ^... ^… ^...^ ^…^ minmax")),
	LevelExpectation("list prefix", .right),
	LevelExpectation("loose and", .left, infixes("and andthen notandthen")),
	LevelExpectation("loose or", .left, infixes("or xor orelse")),
	LevelExpectation("sequencer", .list, infixes("==> <== ==>> <<==")),
]

// Operators whose associativity differs from that of their level.
struct AssociativityOverride: Sendable, CustomTestStringConvertible {
	let symbol: String
	let associativity: Associativity

	var testDescription: String {
		return "\(symbol) is \(associativity)"
	}
}

let associativityOverrides: [AssociativityOverride] = [
	AssociativityOverride(symbol: "||", associativity: .left),
	AssociativityOverride(symbol: "//", associativity: .left),
	AssociativityOverride(symbol: "^^", associativity: .list),
	AssociativityOverride(symbol: "min", associativity: .list),
	AssociativityOverride(symbol: "max", associativity: .list),
	AssociativityOverride(symbol: "and", associativity: .left),
	AssociativityOverride(symbol: "andthen", associativity: .list),
	AssociativityOverride(symbol: "notandthen", associativity: .list),
	AssociativityOverride(symbol: "or", associativity: .left),
	AssociativityOverride(symbol: "xor", associativity: .list),
	AssociativityOverride(symbol: "orelse", associativity: .list),
]

@Suite("Operator table: standard levels")
struct OperatorTableLevelTests {
	@Test("there are 25 levels, tightest first, with the expected names")
	func levelNamesInOrder() {
		let names = OperatorTable.standard.levels.map { $0.name }
		#expect(names == expectedLevels.map { $0.name })
		#expect(names.count == 25)
	}

	@Test("each level binds strictly looser than the one before it")
	func precedencesDecrease() {
		let levels = OperatorTable.standard.levels
		for index in 1..<levels.count {
			#expect(
				levels[index].precedence < levels[index - 1].precedence,
				"\(levels[index].name) must be looser than \(levels[index - 1].name)")
		}
	}

	@Test("every level has the expected associativity")
	func levelAssociativity() {
		let levels = OperatorTable.standard.levels
		#expect(levels.count == expectedLevels.count)
		for (level, expected) in zip(levels, expectedLevels) {
			if let associativity = expected.associativity {
				#expect(level.associativity == associativity, "level \(level.name)")
			}
		}
	}

	@Test("levels can be looked up by name")
	func levelLookup() {
		let table = OperatorTable.standard
		for expected in expectedLevels {
			#expect(table.level(named: expected.name)?.name == expected.name)
		}
		#expect(table.level(named: "no such level") == nil)
	}

	@Test("every operator of a level is in the table with its category and precedence", arguments: expectedLevels)
	func operatorsOfLevel(expected: LevelExpectation) throws {
		let table = OperatorTable.standard
		let level = try #require(table.level(named: expected.name))
		for member in expected.operators {
			let entry = try #require(
				table.entry(member.category, member.symbol), "\(member.category) \(member.symbol) is missing")
			#expect(entry.precedence == level.precedence, "\(member.category) \(member.symbol)")
			#expect(entry.category == member.category)
			#expect(entry.symbol == member.symbol)
		}
	}

	@Test("operators take the associativity of their level unless they say otherwise", arguments: expectedLevels)
	func operatorAssociativity(expected: LevelExpectation) throws {
		let table = OperatorTable.standard
		let overridden = Set(associativityOverrides.map { $0.symbol })
		for member in expected.operators where member.category == .infix && !overridden.contains(member.symbol) {
			guard let associativity = expected.associativity, expected.name != "symbolic unary" else {
				continue
			}
			let entry = try #require(table.entry(.infix, member.symbol))
			#expect(entry.associativity == associativity, "infix \(member.symbol)")
		}
	}

	@Test("operators that differ from their level have their own associativity", arguments: associativityOverrides)
	func overriddenAssociativity(override: AssociativityOverride) throws {
		let entry = try #require(OperatorTable.standard.entry(.infix, override.symbol))
		#expect(entry.associativity == override.associativity)
	}

	@Test("prefix and postfix operators are unary")
	func unaryOperatorsAreUnary() {
		let table = OperatorTable.standard
		for entry in table.entries(in: .prefix) + table.entries(in: .postfix) {
			#expect(entry.associativity == .unary, "\(entry.category) \(entry.symbol)")
		}
	}

	@Test("the named unary level has no operators of its own")
	func namedUnaryIsEmpty() throws {
		let table = OperatorTable.standard
		let level = try #require(table.level(named: "named unary"))
		#expect(table.entries(at: level.precedence).isEmpty)
	}

	@Test("other spellings resolve to the operator they stand for", arguments: [
		("×", "*"), ("÷", "/"), ("−", "-"), ("≠", "!="), ("≤", "<="), ("≥", ">="), ("∘", "o"),
		("∈", "(elem)"), ("⇒", "=>"), ("…", "..."),
	])
	func infixAliases(alias: String, canonical: String) throws {
		let entry = try #require(OperatorTable.standard.entry(.infix, alias))
		#expect(entry.symbol == alias)
		#expect(entry.canonicalSymbol == canonical)
	}

	@Test("a plain operator is its own canonical symbol")
	func canonicalSymbolOfPlainOperator() throws {
		let entry = try #require(OperatorTable.standard.entry(.infix, "+"))
		#expect(entry.canonicalSymbol == "+")
		#expect(entry.routineName == "infix:<+>")
	}

	@Test("the routine name of an alias is that of its canonical operator")
	func routineNameOfAlias() throws {
		let entry = try #require(OperatorTable.standard.entry(.infix, "×"))
		#expect(entry.routineName == "infix:<*>")
	}

	@Test("the same symbol can be an operator in different categories")
	func categoriesAreSeparate() throws {
		let table = OperatorTable.standard
		let prefixPlus = try #require(table.entry(.prefix, "+"))
		let infixPlus = try #require(table.entry(.infix, "+"))
		#expect(prefixPlus.precedence != infixPlus.precedence)
		let prefixIncrement = try #require(table.entry(.prefix, "++"))
		let postfixIncrement = try #require(table.entry(.postfix, "++"))
		#expect(prefixIncrement.precedence == postfixIncrement.precedence)
		#expect(table.entry(.postfix, "+") == nil)
	}

	@Test("entries can be listed by category and by precedence")
	func listing() throws {
		let table = OperatorTable.standard
		let additive = try #require(table.level(named: "additive"))
		let symbols = table.entries(at: additive.precedence).map { $0.symbol }
		#expect(symbols.contains("+"))
		#expect(symbols.contains("-"))
		#expect(!symbols.contains("*"))
		let infixSymbols = table.entries(in: .infix).map { $0.symbol }
		#expect(infixSymbols == infixSymbols.sorted())
		#expect(infixSymbols.contains("<=>"))
		#expect(table.entries(in: .prefix).allSatisfy { $0.category == .prefix })
	}

	// The level of these two is provisional (it follows the reference front end).
	@Test("temp and let are prefix operators of the symbolic unary level", arguments: ["temp", "let"])
	func tempAndLet(symbol: String) throws {
		let table = OperatorTable.standard
		let level = try #require(table.level(named: "symbolic unary"))
		let entry = try #require(table.entry(.prefix, symbol))
		#expect(entry.precedence == level.precedence)
	}
}

@Suite("Operator table: precedence values")
struct PrecedenceValueTests {
	@Test("a step looser or tighter lands strictly between two neighbouring levels")
	func stepsStayBetweenLevels() {
		let levels = OperatorTable.standard.levels
		for index in 1..<levels.count {
			let tighter = levels[index - 1].precedence
			let looser = levels[index].precedence
			#expect(looser.tighter > looser)
			#expect(looser.tighter < tighter, "tighter than \(levels[index].name) is still looser than \(levels[index - 1].name)")
			#expect(tighter.looser < tighter)
			#expect(tighter.looser > looser, "looser than \(levels[index - 1].name) is still tighter than \(levels[index].name)")
		}
	}

	@Test("steps can be taken repeatedly without reaching a neighbour")
	func repeatedSteps() throws {
		let table = OperatorTable.standard
		let additive = try #require(table.level(named: "additive")).precedence
		let multiplicative = try #require(table.level(named: "multiplicative")).precedence
		var precedence = additive
		for _ in 0..<50 {
			precedence = precedence.tighter
		}
		#expect(precedence > additive)
		#expect(precedence < multiplicative)
	}

	@Test("a tighter step and a looser step cancel out only in order")
	func tighterAndLooserOrdering() throws {
		let additive = try #require(OperatorTable.standard.level(named: "additive")).precedence
		#expect(additive.tighter.looser < additive.tighter)
		#expect(additive.tighter.looser > additive)
		#expect(additive.looser.tighter > additive.looser)
		#expect(additive.looser.tighter < additive)
	}

	@Test("equal paths are equal and hash alike")
	func equality() throws {
		let additive = try #require(OperatorTable.standard.level(named: "additive")).precedence
		#expect(additive == additive)
		#expect(additive.tighter == additive.tighter)
		#expect(additive.tighter != additive.looser)
		#expect(Set([additive, additive, additive.tighter]).count == 2)
	}
}

@Suite("Operator table: longest match")
struct LongestMatchTests {
	struct MatchCase: Sendable, CustomTestStringConvertible {
		let category: OperatorCategory
		let text: String
		let symbol: String?

		var testDescription: String {
			return "\(category) in \(text.debugDescription)"
		}
	}

	static let cases: [MatchCase] = [
		MatchCase(category: .infix, text: "<=> 1", symbol: "<=>"),
		MatchCase(category: .infix, text: "<= 1", symbol: "<="),
		MatchCase(category: .infix, text: "< 1", symbol: "<"),
		MatchCase(category: .infix, text: "=== 1", symbol: "==="),
		MatchCase(category: .infix, text: "== 1", symbol: "=="),
		MatchCase(category: .infix, text: "==> 1", symbol: "==>"),
		MatchCase(category: .infix, text: "==>> 1", symbol: "==>>"),
		MatchCase(category: .infix, text: "=:= 1", symbol: "=:="),
		MatchCase(category: .infix, text: "!~~ 1", symbol: "!~~"),
		MatchCase(category: .infix, text: "~~ 1", symbol: "~~"),
		MatchCase(category: .infix, text: "**2", symbol: "**"),
		MatchCase(category: .infix, text: "*2", symbol: "*"),
		MatchCase(category: .infix, text: "+< 1", symbol: "+<"),
		MatchCase(category: .infix, text: "+^ 1", symbol: "+^"),
		MatchCase(category: .infix, text: "...^ 1", symbol: "...^"),
		MatchCase(category: .infix, text: "... 1", symbol: "..."),
		MatchCase(category: .infix, text: "^..^ 1", symbol: "^..^"),
		MatchCase(category: .infix, text: "^.. 1", symbol: "^.."),
		MatchCase(category: .infix, text: ".. 1", symbol: ".."),
		MatchCase(category: .infix, text: "&& 1", symbol: "&&"),
		MatchCase(category: .infix, text: "(elem) 1", symbol: "(elem)"),
		MatchCase(category: .infix, text: "xx 2", symbol: "xx"),
		MatchCase(category: .infix, text: "x 2", symbol: "x"),
		MatchCase(category: .infix, text: "andthen 1", symbol: "andthen"),
		MatchCase(category: .infix, text: "and 1", symbol: "and"),
		MatchCase(category: .infix, text: "×2", symbol: "×"),
		MatchCase(category: .prefix, text: "++$x", symbol: "++"),
		MatchCase(category: .prefix, text: "+^1", symbol: "+^"),
		MatchCase(category: .prefix, text: "+1", symbol: "+"),
		MatchCase(category: .prefix, text: "not 1", symbol: "not"),
		MatchCase(category: .prefix, text: "so 1", symbol: "so"),
		MatchCase(category: .postfix, text: "++ 1", symbol: "++"),
		MatchCase(category: .postfix, text: "--;", symbol: "--"),
		// A symbol that ends in a letter is no operator when a word character follows it.
		MatchCase(category: .infix, text: "xyz", symbol: nil),
		MatchCase(category: .infix, text: "x2", symbol: nil),
		MatchCase(category: .infix, text: "eqx 1", symbol: nil),
		MatchCase(category: .infix, text: "andy", symbol: nil),
		MatchCase(category: .prefix, text: "nothing", symbol: nil),
		MatchCase(category: .prefix, text: "sorry", symbol: nil),
		// Nothing matches at a letter or digit that starts no operator.
		MatchCase(category: .infix, text: "7", symbol: nil),
		MatchCase(category: .infix, text: "", symbol: nil),
		MatchCase(category: .postfix, text: "+", symbol: nil),
	]

	@Test("the longest operator at the start of a text wins", arguments: LongestMatchTests.cases)
	func longestMatch(_ testCase: MatchCase) {
		let match = OperatorTable.standard.longestMatch(testCase.category, in: testCase.text)
		#expect(match?.entry.symbol == testCase.symbol)
		if let symbol = testCase.symbol {
			#expect(match?.length == symbol.unicodeScalars.count)
		}
	}

	@Test("matching can start in the middle of a scalar array")
	func matchAtOffset() throws {
		let scalars = Array("1 <=> 2".unicodeScalars)
		let table = OperatorTable.standard
		let match = try #require(table.longestMatch(.infix, in: scalars, at: 2))
		#expect(match.entry.symbol == "<=>")
		#expect(match.length == 3)
		#expect(table.longestMatch(.infix, in: scalars, at: 0) == nil)
		#expect(table.longestMatch(.infix, in: scalars, at: scalars.count) == nil)
		#expect(table.longestMatch(.infix, in: scalars, at: -1) == nil)
	}

	@Test("a word operator at the end of the text matches")
	func wordOperatorAtEnd() {
		#expect(OperatorTable.standard.longestMatch(.infix, in: "xx")?.entry.symbol == "xx")
		#expect(OperatorTable.standard.longestMatch(.infix, in: "x")?.entry.symbol == "x")
	}

	@Test("the length counts scalars, not bytes")
	func lengthInScalars() throws {
		let match = try #require(OperatorTable.standard.longestMatch(.infix, in: "≠ 1"))
		#expect(match.length == 1)
	}
}

@Suite("Operator table: adding operators")
struct OperatorAdditionTests {
	@Test("an added operator is found with the precedence of its level")
	func addedOperator() throws {
		var table = OperatorTable.standard
		#expect(table.entry(.infix, "±") == nil)
		table.add(.infix("±", .additive))
		let entry = try #require(table.entry(.infix, "±"))
		let additive = try #require(table.level(named: "additive"))
		#expect(entry.precedence == additive.precedence)
		#expect(entry.associativity == additive.associativity)
		#expect(table.longestMatch(.infix, in: "± 1")?.entry.symbol == "±")
		#expect(table.entries(at: additive.precedence).contains { $0.symbol == "±" })
	}

	@Test("the table is a value: a copy that gains an operator leaves the original alone")
	func tableIsAValue() {
		let original = OperatorTable.standard
		var copy = original
		copy.add(.infix("±", .additive))
		#expect(copy.entry(.infix, "±") != nil)
		#expect(original.entry(.infix, "±") == nil)
		#expect(OperatorTable.standard.entry(.infix, "±") == nil)
	}

	@Test("an added operator replaces an entry of the same category and symbol")
	func replacingAnEntry() throws {
		var table = OperatorTable.standard
		table.add(.infix("+", .multiplicative))
		let replaced = try #require(table.entry(.infix, "+"))
		let multiplicative = try #require(table.level(named: "multiplicative"))
		#expect(replaced.precedence == multiplicative.precedence)
		let untouched = try #require(OperatorTable.standard.entry(.infix, "+"))
		let additive = try #require(OperatorTable.standard.level(named: "additive"))
		#expect(untouched.precedence == additive.precedence)
		// The prefix of the same symbol is a different operator.
		#expect(table.entry(.prefix, "+") != nil)
	}

	@Test("a longer added operator wins over a shorter standard one")
	func addedOperatorIsLonger() throws {
		var table = OperatorTable.standard
		table.add(.infix("<=>>", .structural))
		let match = try #require(table.longestMatch(.infix, in: "<=>> 1"))
		#expect(match.entry.symbol == "<=>>")
		#expect(match.length == 4)
		#expect(table.longestMatch(.infix, in: "<=> 1")?.entry.symbol == "<=>")
	}

	@Test("an operator can be made tighter or looser than a standard level")
	func operatorBetweenLevels() throws {
		let table = OperatorTable.standard
		let additive = try #require(table.level(named: "additive"))
		let multiplicative = try #require(table.level(named: "multiplicative"))
		let entry = OperatorEntry(
			category: .infix, symbol: "⊕", precedence: additive.precedence.tighter, associativity: .left)
		var extended = table
		extended.add(entry)
		let added = try #require(extended.entry(.infix, "⊕"))
		#expect(added.precedence > additive.precedence)
		#expect(added.precedence < multiplicative.precedence)
	}

	@Test("an operator added between two statements takes part in parsing the next one")
	func addedWhileParsing() throws {
		var parser = Parser(
			source: Source("my $x = 1;\n$x = 2 ± 3;\n$x = 1 + 2 ± 3 * 4"),
			environment: TestEnvironment())
		let first = try #require(try parser.parseNextStatement())
		#expect(first.treeDescription == "(my $x (= (int 1)))")

		// Without the operator the second statement is not valid.
		#expect(failure(of: "$x = 2 ± 3", declared: ["$x"]) != nil)

		parser.operators.add(.infix("±", .additive))
		let second = try #require(try parser.parseNextStatement())
		#expect(second.treeDescription == "(assign item (var $x) (infix ± (int 2) (int 3)))")
		let third = try #require(try parser.parseNextStatement())
		#expect(
			third.treeDescription
				== "(assign item (var $x) (infix ± (infix + (int 1) (int 2)) (infix * (int 3) (int 4))))")
		let end = try parser.parseNextStatement()
		#expect(end == nil)
	}

	@Test("an operator of a tighter level binds tighter than its neighbours")
	func addedOperatorPrecedenceInParser() throws {
		var table = OperatorTable.standard
		table.add(.infix("⊗", .multiplicative))
		let program = try Parser.parse("1 + 2 ⊗ 3", environment: TestEnvironment(), operators: table)
		#expect(program.treeDescription == "(infix + (int 1) (infix ⊗ (int 2) (int 3)))")
	}

	@Test("a non-associative operator added later is rejected in a row")
	func addedNonAssociativeOperator() throws {
		var table = OperatorTable.standard
		table.add(.infix("⋈", .structural))
		let rejected = failure(of: "1 ⋈ 2 ⋈ 3", operators: table)
		#expect(rejected?.primary.kind == .nonAssociative(left: "⋈", right: "⋈"))
	}

	@Test("the operators in effect survive a block that closes")
	func blockKeepsOperatorsOfItsOutside() throws {
		var parser = Parser(source: Source("{ my $y = 1 }\nsay 1 ± 2"), environment: TestEnvironment())
		parser.operators.add(.infix("±", .additive))
		let block = try #require(try parser.parseNextStatement())
		#expect(block.treeDescription == "(block (my $y (= (int 1))))")
		#expect(parser.operators.entry(.infix, "±") != nil)
		let call = try #require(try parser.parseNextStatement())
		#expect(call.treeDescription == "(call say (infix ± (int 1) (int 2)))")
	}

	@Test("a block does not leave added operators behind in the standard table")
	func standardTableIsNotAffected() throws {
		var parser = Parser(source: Source("{ 1 }"), environment: TestEnvironment())
		parser.operators.add(.infix("±", .additive))
		_ = try parser.parseProgram()
		#expect(OperatorTable.standard.entry(.infix, "±") == nil)
	}
}
