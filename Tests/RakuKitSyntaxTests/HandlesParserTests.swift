// Tests of the parser for `handles` on methods and attributes: every form of
// the term after the word, several traits, the order with other traits and
// the places where the trait is refused.
//
// Classes of errors and their fields come from running the language.

import RakuKitSyntax
import Testing

/// The statements of the body of the class declared last.
private func handlingBody(_ program: String) throws -> [Statement] {
	let statements = try parsedStatements(program, declared: methodFormVariables)
	let expression = try methodStatementExpression(try #require(statements.last))
	guard case .classDeclaration(let declaration) = expression.kind else {
		Issue.record("not a class: \(expression.treeDescription)")
		throw UnexpectedMethodForm()
	}
	return declaration.body.statements
}

private func handlingMethod(_ program: String) throws -> MethodDeclaration {
	let expression = try methodStatementExpression(try #require(try handlingBody(program).first))
	guard case .method(let method) = expression.kind else {
		Issue.record("not a method: \(expression.treeDescription)")
		throw UnexpectedMethodForm()
	}
	return method
}

private func handlingAttribute(_ program: String) throws -> AttributeDeclaration {
	let expression = try methodStatementExpression(try #require(try handlingBody(program).first))
	guard case .attributeDeclaration(let attribute) = expression.kind else {
		Issue.record("not an attribute: \(expression.treeDescription)")
		throw UnexpectedMethodForm()
	}
	return attribute
}

/// A term after `handles`, as written and as the tree shows it.
struct HandlesTermCase: Sendable, CustomTestStringConvertible {
	let written: String
	let shown: String

	init(_ written: String, _ shown: String) {
		self.written = written
		self.shown = shown
	}

	var testDescription: String {
		written
	}
}

@Suite("Parser: handles")
struct HandlesParserTests {
	static let termCases: [HandlesTermCase] = [
		HandlesTermCase("'uc'", #"(str "uc")"#),
		HandlesTermCase("<uc>", #"(words "uc")"#),
		HandlesTermCase("<sqrt floor>", #"(words "sqrt" "floor")"#),
		HandlesTermCase("<uc *>", #"(words "uc" "*")"#),
		HandlesTermCase("*", "(term *)"),
		HandlesTermCase("**", "(term **)"),
		HandlesTermCase(":big<uc>", #"(pair big (words "uc"))"#),
		HandlesTermCase("big => 'uc'", #"(pair big (str "uc"))"#),
		HandlesTermCase("('uc')", #"(group (str "uc"))"#),
		HandlesTermCase("('uc', *)", #"(group (list , (str "uc") (term *)))"#),
		HandlesTermCase("()", "(group)"),
		HandlesTermCase("Str", "(type Str)"),
		HandlesTermCase("5", "(int 5)"),
		HandlesTermCase("$x", "(var $x)"),
	]

	@Test("one term follows the word on a method", arguments: HandlesParserTests.termCases)
	func onMethod(_ testCase: HandlesTermCase) throws {
		let code = "class A { method s handles \(testCase.written) { } }"
		#expect(
			try tree(code) == "(class A (block (method s (handles \(testCase.shown)) (block))))",
			"parsing \(code)")
	}

	@Test("one term follows the word on an attribute", arguments: HandlesParserTests.termCases)
	func onAttribute(_ testCase: HandlesTermCase) throws {
		let code = "class A { has $.x handles \(testCase.written); }"
		#expect(
			try tree(code) == "(class A (block (has $.x (handles \(testCase.shown)))))",
			"parsing \(code)")
	}

	@Test("the parentheses may follow the word at once")
	func parenthesesAtOnce() throws {
		#expect(
			try tree(#"class A { method s handles("uc") { } }"#)
				== #"(class A (block (method s (handles (group (str "uc"))) (block))))"#)
	}

	@Test("a regex is a term", arguments: [
		"class A { method s handles /^x/ { } }", "class A { has $.x handles /^x/; }",
	])
	func regex(code: String) throws {
		#expect(try tree(code).contains("(handles (regex "), "parsing \(code)")
	}

	@Test("a list may mix a name, a star and a regex")
	func mixed() throws {
		let shown = try tree("class A { has $.x handles ('uc', *, /^x/); }")
		#expect(shown.contains(#"(handles (group (list , (str "uc") (term *) (regex "#), "\(shown)")
	}

	static let attributeCases: [TreeCase] = [
		TreeCase("class A { has $!x handles *; }", "(class A (block (has $!x (handles (term *)))))"),
		TreeCase("class A { has Str $!x handles *; }", "(class A (block (has Str $!x (handles (term *)))))"),
		TreeCase("class A { has @.a handles 'elems'; }", #"(class A (block (has @.a (handles (str "elems")))))"#),
		TreeCase("class A { has %.h handles <keys>; }", #"(class A (block (has %.h (handles (words "keys")))))"#),
		TreeCase("class A { has $x handles 'uc'; }", #"(class A (block (has $x (handles (str "uc")))))"#),
		TreeCase(
			"class A { has $.x handles <a b> = 1 }",
			#"(class A (block (has $.x (handles (words "a" "b")) (= (int 1)))))"#),
		TreeCase("role R { has $.x handles 'uc' }", #"(role R (block (has $.x (handles (str "uc")))))"#),
		TreeCase("role R { method s handles 'uc' { } }", #"(role R (block (method s (handles (str "uc")) (block))))"#),
	]

	@Test("the trait stands before the default value and in roles", arguments: HandlesParserTests.attributeCases)
	func attributeForms(_ testCase: TreeCase) throws {
		#expect(try tree(testCase.code) == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}

	@Test("several traits add up, in source order")
	func several() throws {
		let method = try handlingMethod("class A { method s handles 'uc' handles <lc> { } }")
		#expect(method.handles.map { $0.treeDescription } == [#"(str "uc")"#, #"(words "lc")"#])
		let attribute = try handlingAttribute("class A { has $.x handles 'uc' handles *; }")
		#expect(attribute.handles.map { $0.treeDescription } == [#"(str "uc")"#, "(term *)"])
	}

	@Test("the trait stands before and after other traits", arguments: [
		"class A { method s handles <uc> returns Str { } }", "class A { method s returns Str handles <uc> { } }",
		"class A { method s is rw handles <uc> { } }", "class A { method s handles <uc> is rw { } }",
		"class A { method s($x) handles <uc> { } }", "class A { method s(--> Str) handles <uc> { } }",
		"class A { multi method s handles <uc> { } }",
	])
	func withOtherTraits(code: String) throws {
		#expect(try handlingMethod(code).handles.map { $0.treeDescription } == [#"(words "uc")"#], "parsing \(code)")
	}

	@Test("an attribute with is rw and handles keeps both")
	func rwAttribute() throws {
		let attribute = try handlingAttribute("class A { has $.a is rw handles 'uc'; }")
		#expect(attribute.handles.count == 1)
	}

	@Test("a private or a lexical method keeps the trait, which does nothing", arguments: [
		"class A { method !s handles 'uc' { } }", "class A { my method s handles 'uc' { } }",
	])
	func harmless(code: String) throws {
		#expect(try handlingMethod(code).handles.count == 1, "parsing \(code)")
	}

	@Test("the source range of the term")
	func ranges() throws {
		let attribute = try handlingAttribute("class A { has $.x handles <a b>; }")
		#expect(attribute.handles.first?.range == SourceRange(26, 31))
		let method = try handlingMethod("class A { method s handles 'uc' { } }")
		#expect(method.handles.first?.range == SourceRange(27, 31))
	}

	// MARK: Refused

	@Test("no term stands in front of the body")
	func bodyInsteadOfTerm() {
		let what = "block (apparently claimed by expression)"
		expectClassFormRefused(
			ClassFormErrorCase(
				"class A { method s handles { } }", "X::Syntax::Missing", ["what": .string(what)],
				message: "Missing \(what)", position: 27))
	}

	@Test("a method with handles still needs its body")
	func missingBody() {
		#expect(failure(of: "class A { method s handles 'uc'; }")?.typeName == "X::Syntax::Missing")
	}

	@Test("a term has to follow")
	func nothingAfter() {
		expectClassFormRefused(
			ClassFormErrorCase(
				"class A { has $.x handles; }", "X::Syntax::Malformed", ["what": .string("handles trait")],
				message: "Malformed handles trait", position: 18))
	}

	@Test("only a method and an attribute hand names on", arguments: [
		"class A { submethod s handles 'uc' { } }", "sub f() handles 'uc' { }",
	])
	func otherRoutines(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a variable takes no handles", arguments: [
		"my $v handles 'uc';", "class A { my $.x handles 'uc'; }",
	])
	func otherDeclarations(code: String) {
		#expect(failure(of: code) != nil, "parsing \(code)")
	}

	@Test("handles behind a list of attributes holds for each of them")
	func groupOfAttributes() throws {
		#expect(
			try tree("class A { has ($.x, $.y) handles <uc>; }")
				== #"(class A (block (has-group (has $.x (handles (words "uc"))) (has $.y (handles (words "uc"))))))"#)
	}
}
