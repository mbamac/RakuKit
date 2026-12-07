// Tests of the parser for grammars: the `grammar` declaration, `token`,
// `rule` and `regex` in the body of a grammar, a class or a role, protoregexes
// with `{*}`, candidates named with `:sym<…>`, `<sym>`, calls of subrules with
// arguments, and what is still refused as not yet implemented.

import RakuKitSyntax
import Testing

private func expectTree(_ testCase: TreeCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let actual = try tree(testCase.code)
	#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)", sourceLocation: sourceLocation)
}

private func firstExpression(_ code: String) throws -> Expr {
	let program = try Parser.parse(code, environment: TestEnvironment(declared: commonVariables))
	let statement = try #require(program.statements.first)
	guard case .expression(let expression) = statement.kind else {
		Issue.record("not an expression statement: \(program.treeDescription)")
		throw GrammarShapeError()
	}
	return expression
}

private struct GrammarShapeError: Error {}

@Suite("Parser: grammars")
struct GrammarParserTests {
	@Test("a grammar has a name, parents and a body, and is not reported as not yet implemented", arguments: [
		TreeCase("grammar G { }", "(grammar G (block))"),
		TreeCase("my grammar G { }", "(my grammar G (block))"),
		TreeCase("our grammar G { }", "(our grammar G (block))"),
		TreeCase("grammar A::B { }", "(grammar A::B (block))"),
		TreeCase("grammar H { }\ngrammar G is H { }", "(grammar H (block))\n(grammar G is H (block))"),
	])
	func declarations(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a grammar is a class declaration that says so")
	func grammarFlag() throws {
		let grammarExpression = try firstExpression("grammar G { }")
		guard case .classDeclaration(let grammarDeclaration) = grammarExpression.kind else {
			Issue.record("not a class declaration: \(grammarExpression)")
			return
		}
		#expect(grammarDeclaration.isGrammar)
		let classExpression = try firstExpression("class C { }")
		guard case .classDeclaration(let classDeclaration) = classExpression.kind else {
			Issue.record("not a class declaration: \(classExpression)")
			return
		}
		#expect(!classDeclaration.isGrammar)
	}

	@Test("token, rule and regex declare named regexes in the body of a grammar", arguments: [
		TreeCase(#"grammar G { token t {a} }"#, #"(grammar G (block (token t (lit "a"))))"#),
		TreeCase(#"grammar G { rule r {a} }"#, #"(grammar G (block (rule r (lit "a"))))"#),
		TreeCase(#"grammar G { regex r {a} }"#, #"(grammar G (block (regex r (lit "a"))))"#),
		// A token does not backtrack: its subrule is cut off and its quantifier does not give back
		TreeCase("grammar G { token t {<alpha>} }", "(grammar G (block (token t (cut (rule alpha)))))"),
		TreeCase(
			"grammar G { token t {<alpha>}; token u {<t>} }",
			"(grammar G (block (token t (cut (rule alpha))) (token u (cut (rule t)))))"),
		TreeCase("grammar G { token integer {\\d+} }", "(grammar G (block (token integer (quant +: (class digit)))))"),
		TreeCase("grammar G { regex t {<alpha>} }", "(grammar G (block (regex t (rule alpha))))"),
	])
	func namedRegexes(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the name of a regex may have hyphens")
	func hyphenatedName() throws {
		let actual = try tree("grammar G { token a-or-b {<[ab]>} }")
		#expect(actual.hasPrefix("(grammar G (block (token a-or-b (cclass"), "got \(actual)")
	}

	@Test("a token, a rule and a regex are also named regexes in a class and in a role", arguments: [
		TreeCase(#"class C { token t {a} }"#, #"(class C (block (token t (lit "a"))))"#),
		TreeCase(#"role R { token t {a} }"#, #"(role R (block (token t (lit "a"))))"#),
		TreeCase(#"role R { rule r {a} }"#, #"(role R (block (rule r (lit "a"))))"#),
		TreeCase(#"role R { regex r {a} }"#, #"(role R (block (regex r (lit "a"))))"#),
	])
	func regexesInClassesAndRoles(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a named regex is a node of its own that keeps the declarator, the name and the pattern")
	func regexMethodNode() throws {
		let program = try Parser.parse(
			"grammar G { rule r {a} }", environment: TestEnvironment(declared: commonVariables))
		let statement = try #require(program.statements.first)
		guard case .expression(let expression) = statement.kind, case .classDeclaration(let declaration) = expression.kind else {
			Issue.record("not a grammar: \(program.treeDescription)")
			return
		}
		let inner = try #require(declaration.body.statements.first)
		guard case .expression(let member) = inner.kind, case .regexMethod(let method) = member.kind else {
			Issue.record("not a named regex: \(inner.treeDescription)")
			return
		}
		#expect(method.declarator == .rule)
		#expect(method.name == "r")
		#expect(method.symbol == nil)
		#expect(!method.isProto)
		#expect(method.regex != nil)
	}

	@Test("a protoregex has a body that only says to choose among the candidates", arguments: [
		TreeCase("grammar G { proto token t {*} }", "(grammar G (block (proto token t)))"),
		TreeCase("grammar G { proto token t { <...> } }", "(grammar G (block (proto token t)))"),
		TreeCase("grammar G { proto rule r {*} }", "(grammar G (block (proto rule r)))"),
		TreeCase("grammar G { proto regex r {*} }", "(grammar G (block (proto regex r)))"),
	])
	func protoregexes(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a candidate keeps the whole name, and <sym> is the capture of the symbol as a literal", arguments: [
		TreeCase(
			"grammar G { token t:sym<abc> { <sym> } }",
			#"(grammar G (block (token t:sym<abc> (cut (alias sym (lit "abc"))))))"#),
		TreeCase(
			"grammar G { token t:sym<a> { <sym> } }",
			#"(grammar G (block (token t:sym<a> (cut (alias sym (lit "a"))))))"#),
		TreeCase(
			"grammar G { token t:sym<===> { <sym> } }",
			#"(grammar G (block (token t:sym<===> (cut (alias sym (lit "==="))))))"#),
	])
	func candidates(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a candidate can capture its symbol with a named capture of its own")
	func symbolCapture() throws {
		let actual = try tree("grammar G { token t:sym<bang> { $<sym>=['!'] } }")
		#expect(actual.hasPrefix("(grammar G (block (token t:sym<bang> "), "got \(actual)")
		#expect(actual.contains("sym"), "got \(actual)")
	}

	@Test("a call of a subrule can take arguments, which the tree shows as the block that makes the call")
	func subruleArguments() throws {
		let actual = try tree("grammar G { token t {<foo(1)>} }")
		#expect(actual.hasPrefix("(grammar G (block (token t (cut (rule foo (block"), "got \(actual)")
		let named = try tree("grammar G { token t {<foo(|%args, :arg1<678>)>} }", declared: ["%args"])
		#expect(named.hasPrefix("(grammar G (block (token t (cut (rule foo (block"), "got \(named)")
	}

	@Test("a character class can be captured under a name")
	func namedClass() throws {
		let actual = try tree("grammar G { token t {<unum=:No+:Nl>} }")
		#expect(actual.hasPrefix("(grammar G (block (token t (cut (alias unum (cclass"), "got \(actual)")
	}

	@Test("a negated subrule with a space is the call of the rule and a character")
	func negatedSubrule() throws {
		let actual = try tree("grammar G { token a {x}; token n {^ <- a>+ $} }")
		#expect(actual.hasPrefix("(grammar G (block (token a (lit \"x\")) (token n"), "got \(actual)")
	}

	@Test("a named regex opens a scope of its own")
	func scope() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse("grammar G { token t {a} }", environment: environment)
		#expect(environment.depth == 1)
		#expect(environment.openedKinds.contains(.regex))
	}

	@Test("a regex can have a signature, and a subrule can be called with arguments after a colon")
	func signaturesAndColonArguments() throws {
		let signature = try tree("grammar G { token t($a, :$k) {b} }")
		#expect(signature.hasPrefix("(grammar G (block (token t"), "got \(signature)")
		let call = try tree("grammar G { token t {<z: 'q', 5>} }")
		#expect(call.hasPrefix("(grammar G (block (token t (cut (rule z (block"), "got \(call)")
	}

	@Test("a regex with a signature or with values of the program keeps a method of its own, a plain one does not")
	func regexMethodBody() throws {
		func method(of code: String) throws -> RegexMethodDeclaration {
			let program = try Parser.parse(code, environment: TestEnvironment(declared: commonVariables))
			let statement = try #require(program.statements.first)
			guard case .expression(let expression) = statement.kind, case .classDeclaration(let declaration) = expression.kind,
				let inner = declaration.body.statements.first, case .expression(let member) = inner.kind,
				case .regexMethod(let regexMethod) = member.kind
			else {
				Issue.record("not a named regex: \(program.treeDescription)")
				throw GrammarShapeError()
			}
			return regexMethod
		}
		#expect(try method(of: "grammar G { token t {a} }").method == nil)
		#expect(try method(of: "grammar G { token t($a) {a} }").method != nil)
		#expect(try method(of: "grammar G { token t {a { 1 }} }").method != nil)
	}

	@Test("what grammars do not cover yet is reported as not yet implemented", arguments: [
		"grammar G { proto token t($a) {*} }",
		"grammar G { proto token t {a} }",
		"grammar G { proto token t:sym<a> {*} }",
		"grammar G { token t:foo<a> {a} }",
	])
	func notYetImplemented(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a declarator and a pattern in braces with no name stand for a regex that is a value, also in the body of a grammar", arguments: [
		"grammar G { token {a} }", "class C { regex { a } }",
	])
	func regexWithoutNameInABody(code: String) throws {
		let shown = try tree(code)
		#expect(shown.contains("(regex "), "parsing \(code.debugDescription): \(shown)")
	}
}
