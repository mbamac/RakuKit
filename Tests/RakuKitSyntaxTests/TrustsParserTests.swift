// Tests of the parser for `trusts`: where it may stand, what it may name,
// the node it gives and the errors.
//
// Classes of errors and their fields come from running the language.

import RakuKitSyntax
import Testing

@Suite("Parser: trusts")
struct TrustsParserTests {
	static let trustCases: [TreeCase] = [
		TreeCase("class B { }\nclass A { trusts B }", "(class A (block (trusts B)))"),
		TreeCase("class B { }\nclass A { trusts B; }", "(class A (block (trusts B)))"),
		TreeCase("class B { ... }\nclass A { trusts B }", "(class A (block (trusts B)))"),
		TreeCase("class A { trusts A }", "(class A (block (trusts A)))"),
		TreeCase("class A { trusts GLOBAL }", "(class A (block (trusts GLOBAL)))"),
		TreeCase("class A { trusts Int; trusts Str }", "(class A (block (trusts Int) (trusts Str)))"),
		TreeCase("grammar G { trusts Int }", "(grammar G (block (trusts Int)))"),
	]

	@Test("a statement in the body of a class names one type", arguments: TrustsParserTests.trustCases)
	func statements(_ testCase: TreeCase) throws {
		let shown = try tree(testCase.code)
		#expect(shown.hasSuffix(testCase.tree), "parsing \(testCase.code.debugDescription): \(shown)")
	}

	@Test("the statement may stand anywhere in the body", arguments: [
		"class A { if False { trusts Int } }", "class A { method m { trusts Int } }",
		"class A { { trusts Int } }",
	])
	func anywhere(code: String) throws {
		#expect(try tree(code).contains("(trusts Int)"), "parsing \(code)")
	}

	@Test("the node names the type and the class that trusts, and covers the statement")
	func node() throws {
		let statements = try parsedStatements("class B { }; class A { trusts B }")
		let expression = try methodStatementExpression(try #require(statements.last))
		guard case .classDeclaration(let declaration) = expression.kind else {
			Issue.record("not a class: \(expression.treeDescription)")
			return
		}
		let trust = try methodStatementExpression(try #require(declaration.body.statements.first))
		#expect(trust.range == SourceRange(23, 31))
		guard case .trustDeclaration(let node) = trust.kind else {
			Issue.record("not a trust declaration: \(trust.treeDescription)")
			return
		}
		#expect(node.trusted.name.text == "B")
		#expect(node.trusted.range == SourceRange(30, 31))
		#expect(node.truster.text == "A")
	}

	@Test("a program that declares the word calls its own routine", arguments: [
		"sub trusts($x) { }; class A { trusts Int }",
		"sub trusts($x) { }; trusts 1",
	])
	func declaredWord(code: String) throws {
		#expect(try tree(code).contains("(call trusts "), "parsing \(code)")
	}

	@Test("an undeclared type is refused")
	func undeclared() {
		expectClassFormRefused(
			ClassFormErrorCase(
				"class A { trusts Nowhere }", "X::Undeclared",
				["what": .string("Type"), "symbol": .string("Nowhere")], message: "Type 'Nowhere' is not declared",
				position: 24))
	}

	static let noTargetCases: [ClassFormErrorCase] = [
		noTarget("trusts Int", position: 6),
		noTarget("sub f { trusts Int }", position: 14),
		noTarget("module M { trusts Int }", position: 17),
		noTarget("role R { trusts Int }", position: 15),
	]

	private static func noTarget(_ code: String, position: Int) -> ClassFormErrorCase {
		let text = "Could not find target for 'trusts'"
		return ClassFormErrorCase(code, "X::Comp::AdHoc", ["payload": .string(text)], message: text, position: position)
	}

	@Test("only a class can trust", arguments: TrustsParserTests.noTargetCases)
	func noTargetRefused(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("the word needs space after it")
	func withoutSpace() {
		let text = "Whitespace required after keyword 'trusts'"
		expectClassFormRefused(
			ClassFormErrorCase("class A { trusts; }", "X::Comp::AdHoc", ["payload": .string(text)], message: text))
	}

	@Test("one statement trusts one type")
	func twoTypes() {
		expectClassFormRefused(
			ClassFormErrorCase(
				"class A { trusts Int, Str }", "X::Syntax::Confused", ["reason": .string("Confused")],
				message: "Confused", position: 20))
	}

	@Test("trusts is no trait of a class or an also trait", arguments: [
		"class B { }; class A trusts B { }", "class B { }; class A { also trusts B }",
	])
	func notATrait(code: String) {
		#expect(failure(of: code) != nil, "parsing \(code)")
	}
}
