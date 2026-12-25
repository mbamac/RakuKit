// Tests of the parser for whitespace hidden with a backslash and for the
// places where whitespace decides the meaning: between a term and what is
// applied to it, between a name and its arguments, and after the keyword of
// a condition. Where hiding whitespace changes nothing, the tree of the code
// is the tree of the same code without the backslash.

import RakuKitSyntax
import Testing

/// Code written with hidden whitespace and the code that means the same.
struct SameTreeCase: Sendable, CustomTestStringConvertible {
	let code: String
	let plain: String

	init(_ code: String, _ plain: String) {
		self.code = code
		self.plain = plain
	}

	var testDescription: String { code.debugDescription }
}

/// What the tests of this file may use without declaring it.
private let declaredNames = ["$x", "$n", "$m", "@a", "%h", "&f", "&foo"]

private func expectSameTree(_ testCase: SameTreeCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let actual = try tree(testCase.code, declared: declaredNames)
	let expected = try tree(testCase.plain, declared: declaredNames)
	#expect(actual == expected, "parsing \(testCase.code.debugDescription)", sourceLocation: sourceLocation)
}

// MARK: - Between a term and what is applied to it

@Suite("Parser: whitespace hidden with a backslash")
struct HiddenWhitespaceParserTests {
	static let methodCases: [SameTreeCase] = [
		SameTreeCase("$x\\ .m", "$x.m"),
		SameTreeCase("$x\\.m", "$x.m"),
		SameTreeCase("$x\\ \\ .m", "$x.m"),
		SameTreeCase("$x.\\ m", "$x.m"),
		SameTreeCase("$x\\#`(c).m", "$x.m"),
		SameTreeCase("$x\\ # c\n.m", "$x.m"),
		SameTreeCase("$x\\\n=begin comment\nhidden\n=end comment\n.m", "$x.m"),
		SameTreeCase("$x.m\\ (1)", "$x.m(1)"),
		SameTreeCase("\"abc\"\\ .\\ chars", "\"abc\".chars"),
		SameTreeCase("$x\\ ++", "$x++"),
		SameTreeCase("$x\\ ;", "$x;"),
	]

	@Test("a method call or a postfix operator after hidden whitespace is as if it stood directly after the term", arguments: HiddenWhitespaceParserTests.methodCases)
	func methodCalls(_ testCase: SameTreeCase) throws {
		try expectSameTree(testCase)
	}

	static let subscriptCases: [SameTreeCase] = [
		SameTreeCase("@a\\ [1]", "@a[1]"),
		SameTreeCase("@a\\[1]", "@a[1]"),
		SameTreeCase("%h\\ <a>", "%h<a>"),
		SameTreeCase("%h\\{'a'}", "%h{'a'}"),
		SameTreeCase("&f\\ .\\ (1)", "&f.(1)"),
		SameTreeCase("@a.\\ [1]", "@a[1]"),
	]

	@Test("a subscript or a call of a code variable after hidden whitespace is applied to the term", arguments: HiddenWhitespaceParserTests.subscriptCases)
	func subscripts(_ testCase: SameTreeCase) throws {
		try expectSameTree(testCase)
	}

	static let argumentCases: [SameTreeCase] = [
		SameTreeCase("foo\\ (1)", "foo(1)"),
		SameTreeCase("foo\\(1)", "foo(1)"),
		SameTreeCase("A::foo\\ (1)", "A::foo(1)"),
		SameTreeCase("foo \\ .lc", "foo .lc"),
		SameTreeCase("(:foo\\ (\"bar\"))", "(:foo(\"bar\"))"),
		SameTreeCase("(:foo\\ <bar>)", "(:foo<bar>)"),
		SameTreeCase("f(\\ 5, 5)", "f(5, 5)"),
		SameTreeCase("f( 5\\ , 5)", "f( 5 , 5)"),
		SameTreeCase("1 +\\ 2", "1 + 2"),
		SameTreeCase("1 \\ + 2", "1 + 2"),
		SameTreeCase("$n+\\ +$m", "$n + +$m"),
		SameTreeCase("3 \\\n+ 4", "3 + 4"),
	]

	@Test("hidden whitespace between a name and its arguments, or around an operator, changes nothing", arguments: HiddenWhitespaceParserTests.argumentCases)
	func argumentLists(_ testCase: SameTreeCase) throws {
		try expectSameTree(testCase)
	}

	@Test("a name followed by a backslash and a method call is called without arguments")
	func callWithoutArgumentsBeforeAMethodCall() throws {
		let statements = try parsedStatements("foo\\ .lc", declared: declaredNames)
		let statement = try #require(statements.first)
		guard case .expression(let expression) = statement.kind, case .methodCall(let call) = expression.kind else {
			Issue.record("expected a method call, got \(statement.treeDescription)")
			return
		}
		#expect(call.name == "lc")
		guard case .call(let inner) = call.invocant.kind else {
			Issue.record("expected the invocant to be a call, got \(call.invocant.treeDescription)")
			return
		}
		#expect(inner.name.text == "foo")
		#expect(inner.arguments.arguments.isEmpty)
	}

	@Test("a name followed by hidden whitespace and a term takes the term as its argument")
	func callWithTheTermAsArgument() throws {
		let statements = try parsedStatements("foo \\ .lc", declared: declaredNames)
		let statement = try #require(statements.first)
		guard case .expression(let expression) = statement.kind, case .call(let call) = expression.kind else {
			Issue.record("expected a call, got \(statement.treeDescription)")
			return
		}
		#expect(call.name.text == "foo")
		#expect(call.arguments.arguments.count == 1)
	}

	@Test("hidden whitespace between a name and a term that is no postfix is a stray backslash")
	func strayBackslash() {
		let rejected = failure(of: "foo\\ 'X'", declared: declaredNames)
		#expect(rejected?.typeName == "X::Syntax::Confused")
		#expect(rejected?.primary.message == "Bogus postfix")
	}

	@Test("a backslash that ends the source after a term is a confused parse")
	func backslashAtTheEnd() {
		let rejected = failure(of: "$x\\", declared: declaredNames)
		#expect(rejected?.typeName == "X::Syntax::Confused")
	}

	@Test("hidden whitespace in front of a postfix operator does not let a second term follow")
	func twoTermsAfterHiddenWhitespace() {
		let rejected = failure(of: "$n\\ ++ $m", declared: declaredNames)
		#expect(rejected?.typeName == "X::Syntax::Confused")
		#expect(rejected?.primary.message == "Two terms in a row")
	}
}

// MARK: - A dot in front of a postfix operator

@Suite("Parser: a dot in front of a postfix operator")
struct DottedPostfixParserTests {
	static let cases: [TreeCase] = [
		TreeCase("$x.++", "(postfix ++ (var $x))"),
		TreeCase("$x.--", "(postfix -- (var $x))"),
		// A name after the dot is a method, even when it starts like an operator.
		TreeCase("$x.i", "(method i (var $x))"),
	]

	@Test("the dot may stand in front of a postfix operator", arguments: DottedPostfixParserTests.cases)
	func dotBeforePostfix(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a postfix operator with a dot in front of it does not take a term after it")
	func noTermAfter() {
		let rejected = failure(of: "$x.++ $m", declared: declaredNames)
		#expect(rejected?.typeName == "X::Syntax::Confused")
	}

	@Test("a dot with whitespace around it and no method name is how other languages join strings", arguments: [
		"$x. ++", "$x . ++", "$x. 'a'", "1 . ++",
	])
	func obsoleteConcatenation(code: String) {
		let rejected = failure(of: code, declared: declaredNames)
		#expect(rejected?.typeName == "X::Obsolete", "parsing \(code.debugDescription)")
		#expect(rejected?.primary.message.contains(". to concatenate strings") == true, "parsing \(code.debugDescription)")
	}

	@Test("a postfix call with whitespace before the dot only is a malformed detached call")
	func detachedCall() {
		let rejected = failure(of: "$x .++", declared: declaredNames)
		#expect(rejected?.typeName == "X::Syntax::Malformed")
	}
}

// MARK: - The point after an integer

@Suite("Parser: a decimal point with nothing after it")
struct DecimalPointParserTests {
	@Test("a point and a word or an adverb is one sorrow, not a group", arguments: ["42. i", "42.:all", "say 42.:all"])
	func singleSorrow(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Syntax::Number::IllegalDecimal", "parsing \(code.debugDescription)")
		#expect(rejected?.isGroup == false, "parsing \(code.debugDescription)")
	}

	@Test("a point in front of a character that cannot follow it is a group", arguments: ["42.,", "42.:", "42.=", "1."])
	func group(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Comp::Group", "parsing \(code.debugDescription)")
		#expect(rejected?.sorrows.first?.typeName == "X::Syntax::Number::IllegalDecimal", "parsing \(code.debugDescription)")
	}

	@Test("a point and whitespace and a postfix operator is a group of the point and the dot")
	func pointAndObsoleteDot() {
		let rejected = failure(of: "42. ++")
		#expect(rejected?.typeName == "X::Comp::Group")
		#expect(rejected?.sorrows.first?.typeName == "X::Syntax::Number::IllegalDecimal")
		#expect(rejected?.isGroup == true)
	}
}

// MARK: - Where an operator is expected

@Suite("Parser: a bracket where an operator is expected")
struct BracketInInfixPositionTests {
	@Test("a bracket after whitespace is no subscript: the infix inside it is missing")
	func missingInfix() {
		let rejected = failure(of: "@a [0]", declared: declaredNames)
		#expect(rejected?.typeName == "X::Syntax::Missing")
		#expect(rejected?.primary.kind == .missing(what: "infix inside []"))
	}

	@Test("an operator in the bracket is the infix itself")
	func operatorInBrackets() throws {
		try expectParsed(TreeCase("1 [+] 2", "(infix + (int 1) (int 2))"))
	}

	@Test("a bracket right after the term is a subscript as before")
	func attachedBracketStaysASubscript() throws {
		try expectParsed(TreeCase("@a[0]", "(index (var @a) (int 0))"))
	}
}

// MARK: - A sigil and a backslash

@Suite("Parser: a sigil that stands alone")
struct LoneSigilParserTests {
	@Test("a dollar and a backslash at the end of the source is a confused parse at the dollar")
	func dollarBackslashAtTheEnd() {
		let rejected = failure(of: "say $\\")
		#expect(rejected?.typeName == "X::Syntax::Confused")
		#expect(rejected?.primary.position == 5)
	}
}

// MARK: - A body that is a semicolon

@Suite("Parser: a routine whose body is a semicolon")
struct UnitScopedRoutineParserTests {
	@Test("a semicolon in place of the body of a routine is an error that names the block form", arguments: [
		"sub foo;", "sub;", "multi foo;", "sub foo($x);",
	])
	func semicolonForBody(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::UnitScope::Invalid", "parsing \(code.debugDescription)")
		let fields = rejected?.primary.fields ?? []
		#expect(fields.first { $0.name == "what" }?.value == .string("sub"), "parsing \(code.debugDescription)")
		#expect(fields.first { $0.name == "where" }?.value == .string("except on a MAIN sub"), "parsing \(code.debugDescription)")
		#expect(fields.contains { $0.name == "suggestion" }, "parsing \(code.debugDescription)")
		// The error is reported just past the semicolon.
		#expect(rejected?.primary.position == code.unicodeScalars.count, "parsing \(code.debugDescription)")
		#expect(rejected?.primary.message.hasPrefix("A unit-scoped sub definition is not allowed except on a MAIN sub;") == true)
	}

	@Test("the entry point may be unit-scoped and takes the rest of the unit as its body", arguments: [
		"sub MAIN; say 1", "sub MAIN($x); say $x", "unit sub MAIN; say 1", "unit sub MAIN($x); say $x",
	])
	func mainTakesTheRest(code: String) throws {
		let statements = try parsedStatements(code, declared: [])
		#expect(statements.count == 1, "parsing \(code)")
	}

	@Test("a routine with neither a body nor a semicolon is a missing block")
	func missingBlock() {
		let rejected = failure(of: "sub foo")
		#expect(rejected?.typeName == "X::Syntax::Missing")
	}
}

// MARK: - Keywords of conditions and loops

@Suite("Parser: whitespace after the keyword of a condition or a loop")
struct SpacedKeywordParserTests {
	@Test("a keyword with nothing declared under its name needs whitespace after it", arguments: [
		("1 if+1", "if"), ("1 if", "if"), ("for@a { }", "for"), ("1 unless", "unless"), ("while@a { }", "while"),
	])
	func whitespaceRequired(code: String, keyword: String) {
		let rejected = failure(of: code, declared: declaredNames)
		#expect(rejected?.typeName == "X::Comp::AdHoc", "parsing \(code.debugDescription)")
		#expect(rejected?.primary.message == "Whitespace required after keyword '\(keyword)'", "parsing \(code.debugDescription)")
	}

	static let keywordCases: [TreeCase] = [
		TreeCase("1 if 1", "(mod (int 1) (if (int 1)))"),
		TreeCase("1 if #c\n 1", "(mod (int 1) (if (int 1)))"),
		TreeCase("1 if\n1", "(mod (int 1) (if (int 1)))"),
	]

	@Test("whitespace or a comment after the keyword makes it the keyword", arguments: SpacedKeywordParserTests.keywordCases)
	func keywordWithSpace(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a routine declared under the name of a keyword is called when no whitespace follows", arguments: [
		("say if;", "(call say (call if))"), ("if;", "(call if)"),
	])
	func declaredName(code: String, expected: String) throws {
		let actual = try tree(code, declared: ["&if"])
		#expect(actual == expected, "parsing \(code.debugDescription)")
	}

	@Test("the keyword is still the keyword in front of whitespace when a routine has its name")
	func declaredNameWithWhitespaceAfterIt() {
		let rejected = failure(of: "say if ;", declared: ["&if"])
		#expect(rejected != nil)
	}
}
