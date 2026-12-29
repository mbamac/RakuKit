// Tests of the parser for forms of the text rather than of the program:
// quoting with paired characters, the words of a quoted list, a package
// written with two colons, a regex with no name, and braces that stand first
// in an element of an array composer or of parentheses.

import RakuKitSyntax
import Testing

private struct UnexpectedShape: Error {
	let description: String
}

// MARK: - Quoting with paired characters

@Suite("Parser: quoting with paired characters")
struct PairedQuoteParserTests {
	static let quoteCases: [TreeCase] = [
		TreeCase("q〝 a 〞", #"(str " a ")"#),
		TreeCase("q‘ a ’", #"(str " a ")"#),
		TreeCase("q‚ a ’", #"(str " a ")"#),
		TreeCase("q‘ ‚ a ’", #"(str " ‚ a ")"#),
		TreeCase("q「 a 」", #"(str " a ")"#),
		TreeCase("q⦅ a ⦆", #"(str " a ")"#),
		TreeCase("q《 a 》", #"(str " a ")"#),
	]

	@Test("a character that is the opener of a pair is closed by the other character of the pair", arguments: PairedQuoteParserTests.quoteCases)
	func pairedDelimiters(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an opener that is closed by another character than the one in the text is never closed")
	func notClosed() {
		let rejected = failure(of: "q⦍ a ⦎")
		#expect(rejected != nil)
		#expect(rejected?.primary.message.contains("⦐") == true)
	}

	@Test("a character that only closes a pair cannot open a quote")
	func closerAsOpener() {
		let rejected = failure(of: "q’ a ’")
		#expect(rejected?.typeName == "X::Comp::AdHoc")
		#expect(rejected?.primary.message == "Use of a closing delimiter for an opener is reserved")
	}
}

// MARK: - Words of a quoted list

@Suite("Parser: the words of a quoted list")
struct QuotedListWordsParserTests {
	@Test("spaces that forbid a line break are part of a word", arguments: [UInt32(0xA0), 0x2007, 0x202F])
	func spacesThatJoin(value: UInt32) throws {
		let space = String(Character(try #require(Unicode.Scalar(value))))
		let actual = try tree("<a\(space)b\(space)c>")
		#expect(actual == "(words \"a\(space)b\(space)c\")", "separator U+\(String(value, radix: 16))")
	}

	@Test("the other spaces separate words", arguments: [UInt32(0x20), 0x09, 0x2003, 0x3000, 0x2028, 0x0A])
	func spacesThatSeparate(value: UInt32) throws {
		let space = String(Character(try #require(Unicode.Scalar(value))))
		let actual = try tree("<a\(space)b\(space)c>")
		#expect(actual == "(words \"a\" \"b\" \"c\")", "separator U+\(String(value, radix: 16))")
	}
}

// MARK: - A package written with two colons

@Suite("Parser: a package as a value")
struct PackageValueParserTests {
	/// The tree of the last statement of a program.
	private func lastLine(_ code: String, declared: [String] = commonVariables) throws -> String {
		let text = try tree(code, declared: declared)
		return String(text.split(separator: "\n").last ?? "")
	}

	@Test("two colons after the name of a declared type ask the type for its table of names", arguments: [
		("class A { }\nA::", "(method WHO (type A))"),
		("X::AdHoc::", "(method WHO (type X::AdHoc))"),
		("class A::B { }\nA::B::", "(method WHO (type A::B))"),
		("class A { }\nA::<&foo>", #"(key (method WHO (type A)) (words "&foo"))"#),
		("class A { }\nA::<$o>", #"(key (method WHO (type A)) (words "$o"))"#),
	])
	func packageTable(code: String, expected: String) throws {
		let actual = try lastLine(code)
		#expect(actual == expected, "parsing \(code.debugDescription)")
	}

	@Test("a variable of a package declared with a declarator is the variable of the package", arguments: [
		"class A { }\nmy $A::y = 6", "my $B::x = 7", "our $B::x = 7",
	])
	func qualifiedDeclarator(code: String) throws {
		let actual = try lastLine(code)
		#expect(actual.hasPrefix("(assign"), "parsing \(code.debugDescription): \(actual)")
		#expect(actual.contains("(var $"), "parsing \(code.debugDescription): \(actual)")
		#expect(actual.contains("::"), "parsing \(code.debugDescription): \(actual)")
	}

	@Test("a declarator on a variable of a package without a value is just the variable")
	func qualifiedDeclaratorWithoutValue() throws {
		#expect(try lastLine("my $A::b") == "(var $A::b)")
	}

	@Test("a declarator on a variable of a package declares nothing in the environment")
	func nothingIsDeclared() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("my $B::x = 7", environment: environment)
		#expect(environment.declarationLog.isEmpty)
	}

	@Test("forms of a package name that are not done yet", arguments: [
		"my Int $B::x", "class A { }\nA::$x",
	])
	func notYetDone(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code.debugDescription)")
	}

	@Test("a name made from parentheses behind the name of a package is looked up when the program runs")
	func indirectName() throws {
		#expect(try lastLine("class A { }\nA::($x)") == #"(call INDIRECT-NAME-LOOKUP (interp "A::" (group (var $x))))"#)
	}
}

// MARK: - A declaration changes how the text after it is read

@Suite("Parser: a declaration changes the meaning of what follows")
struct DeclarationChangesMeaningParserTests {
	@Test("a word list after a name that is no routine is an argument whether or not the routine is declared")
	func wordListAfterRoutineName() throws {
		let expected = #"(call foo (words "a"))"#
		let undeclared = try tree("foo <a>", declared: [])
		let declared = try tree("sub foo($x) { }\nfoo <a>", declared: [])
		#expect(undeclared == expected)
		#expect(declared.hasSuffix(expected), "\(declared)")
	}

	@Test("a word list after the name of a type is a comparison with nothing after it")
	func wordListAfterTypeName() {
		let rejected = failure(of: "class Foo { }\nsay Foo <a>")
		#expect(rejected?.typeName == "X::Comp::AdHoc")
		#expect(rejected?.primary.message.hasPrefix("Missing required term after infix") == true)
	}

	@Test("a keyword with no whitespace after it is an error until a routine of its name is declared")
	func keywordNameBeforeAndAfter() throws {
		let before = failure(of: "say if;", declared: [])
		#expect(before != nil)
		let after = try tree("sub if() { 1 }\nsay if;", declared: [])
		#expect(after.hasSuffix("(call say (call if))"), "\(after)")
	}

	@Test("a package written with two colons is a value once a class of its name is declared")
	func packageBeforeAndAfterClass() throws {
		let before = failure(of: "A::")
		#expect(before?.typeName == "X::NYI")
		let after = try tree("class A { }\nA::")
		#expect(after.hasSuffix("(method WHO (type A))"), "\(after)")
	}
}

// MARK: - A byte order mark

@Suite("Parser: a byte order mark at the start of the source")
struct ByteOrderMarkParserTests {
	@Test("the mark in front of the first statement is skipped, and the offsets count it")
	func skipped() throws {
		let statements = try parsedStatements("\u{FEFF}say 3")
		#expect(statements.count == 1)
		let statement = try #require(statements.first)
		#expect(statement.treeDescription == "(call say (int 3))")
		#expect(statement.range.lowerBound == 1)
	}

	@Test("a source that is only the mark is an empty program")
	func onlyTheMark() throws {
		let statements = try parsedStatements("\u{FEFF}")
		#expect(statements.isEmpty)
	}

	@Test("an error after the mark is placed with the mark counted")
	func errorPosition() {
		let rejected = failure(of: "\u{FEFF}3 +")
		#expect(rejected?.primary.position == 4)
		#expect(rejected?.primary.line == 1)
		#expect(rejected?.primary.pre == "\u{FEFF}3 +")
	}

	@Test("a mark anywhere else is no whitespace", arguments: ["\u{FEFF}\u{FEFF}3", "1;\u{FEFF}2", " \u{FEFF}3", "\n\u{FEFF}3"])
	func elsewhere(code: String) {
		#expect(failure(of: code) != nil, "parsing \(code.debugDescription)")
	}

	@Test("in a string and in a word list the mark is an ordinary character")
	func insideText() throws {
		let actual = try tree("<a\u{FEFF}b>")
		#expect(actual == "(words \"a\u{FEFF}b\")")
	}
}

// MARK: - A regex with no name

@Suite("Parser: a regex with no name")
struct AnonymousRegexParserTests {
	private func isRegexValue(_ code: String) throws -> Bool {
		let statements = try parsedStatements(code, declared: [])
		guard statements.count == 1, case .expression(let expression) = statements[0].kind else {
			return false
		}
		if case .regex = expression.kind {
			return true
		}
		return false
	}

	@Test("a declarator and a pattern in braces make a regex that is a value", arguments: [
		"regex { <[ } > ]> }", "regex { a }", "token { a }", "rule { a b }", "my regex { a }",
	])
	func withoutName(code: String) throws {
		let isValue = try isRegexValue(code)
		#expect(isValue, "parsing \(code.debugDescription)")
	}

	@Test("a declarator, a name and a pattern declare a regex")
	func withName() throws {
		let isValue = try isRegexValue("regex r { a }")
		#expect(!isValue)
	}
}

// MARK: - Braces as the first thing in an element

/// What a statement that stands in an element is.
private enum ElementShape: Equatable {
	/// A block that is a value (`ExprKind.block`).
	case blockValue
	/// A hash that is a value.
	case hashValue
	/// A block that runs where it stands (`StatementKind.block`).
	case blockStatement
	case other
}

private func shape(of statement: Statement) -> ElementShape {
	switch statement.kind {
	case .block:
		return .blockStatement
	case .expression(let expression):
		switch expression.kind {
		case .block: return .blockValue
		case .hashComposer: return .hashValue
		default: return .other
		}
	default:
		return .other
	}
}

/// The statements between the brackets or the parentheses of a program that is one such term.
private func elements(of code: String) throws -> [Statement] {
	let statements = try parsedStatements(code, declared: [])
	guard statements.count == 1, case .expression(let expression) = statements[0].kind else {
		throw UnexpectedShape(description: "not one expression: \(code.debugDescription)")
	}
	switch expression.kind {
	case .arrayComposer(let inner), .parentheses(let inner):
		return inner
	default:
		throw UnexpectedShape(description: "neither brackets nor parentheses: \(expression.treeDescription)")
	}
}

/// The statements that brackets or parentheses with several statements hold: they are read as one
/// list whose members are the statements, each in parentheses of its own.
private func listedElements(of code: String) throws -> [Statement] {
	let inner = try elements(of: code)
	guard inner.count == 1, case .expression(let expression) = inner[0].kind,
		case .listInfix(_, let members) = expression.kind
	else {
		throw UnexpectedShape(description: "not a list of statements: \(code.debugDescription)")
	}
	return try members.map { member in
		guard case .parentheses(let statements) = member.kind, statements.count == 1 else {
			throw UnexpectedShape(description: "not a statement in parentheses: \(member.treeDescription)")
		}
		return statements[0]
	}
}

@Suite("Parser: braces first in an element of brackets or parentheses")
struct BracesAsValuesParserTests {
	@Test("braces that stand alone between brackets or parentheses are a block that is a value", arguments: [
		"[{ 42; }]", "[{ 42 }]", "({ 42 })", "({ 42; })", "[{ $^a + 1 }]",
	])
	func blockIsAValue(code: String) throws {
		let inner = try elements(of: code)
		let last = try #require(inner.last)
		#expect(shape(of: last) == .blockValue, "parsing \(code.debugDescription)")
		for statement in inner {
			#expect(shape(of: statement) != .blockStatement, "parsing \(code.debugDescription)")
		}
	}

	@Test("braces after a semicolon are a block that is the second element", arguments: ["[1; { 42 }]", "(1; { 42 })"])
	func blockAfterSemicolon(code: String) throws {
		let listed = try listedElements(of: code)
		#expect(listed.map { shape(of: $0) } == [.other, .blockValue], "parsing \(code.debugDescription)")
	}

	@Test("the placeholders of such a block are its parameters")
	func placeholders() throws {
		let inner = try elements(of: "[{ $^a + 1 }]")
		let statement = try #require(inner.first)
		guard case .expression(let expression) = statement.kind, case .block(let block) = expression.kind else {
			Issue.record("expected a block value, got \(statement.treeDescription)")
			return
		}
		#expect(block.placeholders.map { $0.written.text } == ["$^a"])
	}

	@Test("braces that hold a pair or nothing are a hash that is a value", arguments: ["({ a => 1 })", "[{ }]", "({ })"])
	func hashIsAValue(code: String) throws {
		let inner = try elements(of: code)
		let statement = try #require(inner.first)
		#expect(shape(of: statement) == .hashValue, "parsing \(code.debugDescription)")
	}

	@Test("braces first in a list are the first element of the list")
	func firstOfAList() throws {
		let inner = try elements(of: "[{ 42; }, 1]")
		let statement = try #require(inner.first)
		guard case .expression(let expression) = statement.kind, case .listInfix(_, let operands) = expression.kind else {
			Issue.record("expected a list, got \(statement.treeDescription)")
			return
		}
		let first = try #require(operands.first)
		guard case .block = first.kind else {
			Issue.record("expected a block, got \(first.treeDescription)")
			return
		}
		#expect(operands.count == 2)
	}

	@Test("a statement modifier after braces governs a block that runs where it stands")
	func modifiedBlock() throws {
		let inner = try elements(of: "({ 42 } if 1)")
		let statement = try #require(inner.first)
		guard case .modified(let modified) = statement.kind else {
			Issue.record("expected a modified statement, got \(statement.treeDescription)")
			return
		}
		#expect(shape(of: modified.body) == .blockStatement)
	}

	@Test("braces that end a line end the element, and the next braces are another element", arguments: [
		"[{ 42 }\n{ 43 }]", "({ 42 }\n{ 43 })",
	])
	func lineEndEndsTheElement(code: String) throws {
		let inner = try listedElements(of: code)
		#expect(inner.count == 2, "parsing \(code.debugDescription)")
		#expect(inner.map { shape(of: $0) } == [.blockValue, .blockValue], "parsing \(code.debugDescription)")
	}

	@Test("the body of a block inside the brackets still has blocks that run where they stand", arguments: [
		"[ sub { { 1 } } ]", "({ { 1 }; 2 })",
	])
	func nestedBlocksRun(code: String) throws {
		let inner = try elements(of: code)
		let statement = try #require(inner.first)
		guard case .expression(let expression) = statement.kind else {
			Issue.record("expected an expression, got \(statement.treeDescription)")
			return
		}
		let body: Block
		switch expression.kind {
		case .routine(let routine): body = routine.body
		case .block(let block): body = block
		default:
			Issue.record("expected a routine or a block, got \(expression.treeDescription)")
			return
		}
		let first = try #require(body.statements.first)
		#expect(shape(of: first) == .blockStatement, "parsing \(code.debugDescription)")
	}

	@Test("braces outside brackets and parentheses are a block that runs where it stands")
	func outsideBrackets() throws {
		let statements = try parsedStatements("{ 42; }", declared: [])
		let statement = try #require(statements.first)
		#expect(shape(of: statement) == .blockStatement)
	}

	@Test("an if statement in parentheses is still a statement")
	func conditionInParentheses() throws {
		let actual = try tree("(if 1 { 42 })", declared: [])
		#expect(actual.hasPrefix("(group (cond"), "\(actual)")
	}
}
