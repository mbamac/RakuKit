// Tests of the `gather` prefix and of `given`, as a statement and as a
// modifier. Expected values come from running the language.

import RakuKitSyntax
import Testing

private struct UnexpectedShape: Error {}

// MARK: - gather

@Suite("Parser: gather")
struct GatherParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("gather { take 1 }", "(gather (block (call take (int 1))))"),
		TreeCase("gather { take 1; take 2 }", "(gather (block (call take (int 1)) (call take (int 2))))"),
		TreeCase("gather { }", "(gather (block))"),
		TreeCase("gather for 1, 2 { take $_ }", "(gather (for (list , (int 1) (int 2)) (block (call take (var $_)))))"),
		TreeCase("gather take 5", "(gather (call take (int 5)))"),
		TreeCase("gather { take 1 }.list", "(method list (gather (block (call take (int 1)))))"),
		TreeCase("(gather { take 1 }).elems", "(method elems (group (gather (block (call take (int 1))))))"),
		TreeCase("my $s = gather { take 1 }", "(my $s (= (gather (block (call take (int 1))))))"),
		TreeCase("my @a = gather for 1, 2 { take $_ }; @a", "(my @a (= (gather (for (list , (int 1) (int 2)) (block (call take (var $_)))))))\n(var @a)"),
		TreeCase("gather { take 1, 2 }", "(gather (block (call take (int 1) (int 2))))"),
		TreeCase("gather {\n\ttake 1\n}\nsay 2", "(gather (block (call take (int 1))))\n(call say (int 2))"),
	]

	@Test("gather takes a block or the rest of the statement, and take is an ordinary call", arguments: GatherParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node is a statement prefix with its own keyword, and a block body has a scope of its own")
	func node() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("gather { take 1 }", environment: environment)
		guard case .expression(let expression) = try #require(program.statements.first).kind,
			case .statementPrefix(let prefix) = expression.kind,
			case .block(let block) = prefix.body
		else {
			Issue.record("not a gather block: \(program.treeDescription)")
			return
		}
		#expect(prefix.keyword == .gather)
		#expect(prefix.keyword.rawValue == "gather")
		#expect(prefix.compileTimeValue == nil)
		#expect(prefix.keywordRange == SourceRange(0, 6))
		#expect(environment.openedScopes == [block.scope])
		#expect(environment.openedKinds == [.block])
		#expect(environment.compileTimeCalls.isEmpty)
	}

	@Test("a statement body is kept as a statement")
	func statementBody() throws {
		let program = try Parser.parse("gather take 5", environment: TestEnvironment(declared: syntaxVariables))
		guard case .expression(let expression) = try #require(program.statements.first).kind,
			case .statementPrefix(let prefix) = expression.kind,
			case .statement = prefix.body
		else {
			Issue.record("not a gather statement: \(program.treeDescription)")
			return
		}
		#expect(prefix.keyword == .gather)
	}

	@Test("a gather is not run when the parser reads it", arguments: ["gather { take 1 }", "gather take 1"])
	func notRunAtCompileTime(code: String) throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		environment.answersCompileTimeCalls = true
		let program = try Parser.parse(code, environment: environment)
		#expect(environment.compileTimeCalls.isEmpty)
		guard case .expression(let expression) = try #require(program.statements.first).kind,
			case .statementPrefix(let prefix) = expression.kind
		else {
			Issue.record("not a prefix: \(program.treeDescription)")
			return
		}
		#expect(prefix.compileTimeValue == nil)
	}

	@Test("the keyword must be followed by white space", arguments: ["gather{ take 1 }", "gather", "gather;"])
	func whitespaceRequired(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .adHoc(payload: "Whitespace required after keyword 'gather'"), "parsing \(code)")
		#expect(rejected?.typeName == "X::Comp::AdHoc", "parsing \(code)")
		#expect(rejected?.primary.position == 6, "parsing \(code)")
		#expect(rejected?.primary.pre == "gather", "parsing \(code)")
	}

	@Test("the error for a missing space in front of the block shows the block")
	func whitespaceRequiredPost() {
		let rejected = failure(of: "gather{ take 1 }")
		#expect(rejected?.primary.post == "{ take 1 }")
	}
}

// MARK: - given

@Suite("Parser: given")
struct GivenParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("given 5 { }", "(given (int 5) (block))"),
		TreeCase("given 5 { say $_ }", "(given (int 5) (block (call say (var $_))))"),
		TreeCase("given $x { say $_ }", "(given (var $x) (block (call say (var $_))))"),
		TreeCase("given 5 -> $v { say $v }", "(given (int 5) (sig (param $v)) (block (call say (var $v))))"),
		TreeCase("given 5 ->$v { }", "(given (int 5) (sig (param $v)) (block))"),
		TreeCase("given $x { }\nsay 1", "(given (var $x) (block))\n(call say (int 1))"),
		TreeCase("given 1, 2 { }", "(given (list , (int 1) (int 2)) (block))"),
		TreeCase("given ($x) { }", "(given (group (var $x)) (block))"),
		TreeCase(
			"given 5 { when 5 { say 1 }; default { say 2 } }",
			"(given (int 5) (block (when (int 5) (block (call say (int 1)))) (default (block (call say (int 2))))))"),
		TreeCase(
			"given $x { when 1 { }; when 2 { } }",
			"(given (var $x) (block (when (int 1) (block)) (when (int 2) (block))))"),
		TreeCase("given 5 { given 6 { } }", "(given (int 5) (block (given (int 6) (block))))"),
	]

	static let modifierCases: [TreeCase] = [
		TreeCase("say $_ given 5", "(mod (call say (var $_)) (given (int 5)))"),
		TreeCase("say $_ given $x", "(mod (call say (var $_)) (given (var $x)))"),
		TreeCase("$a = $_ + 1 given 5", "(mod (assign item (var $a) (infix + (var $_) (int 1))) (given (int 5)))"),
		TreeCase("say $_ given 1, 2", "(mod (call say (var $_)) (given (list , (int 1) (int 2))))"),
		TreeCase(
			"say $_ if $_ > 2 given 5",
			"(mod (call say (var $_)) (if (chain (var $_) > (int 2))) (given (int 5)))"),
		TreeCase(
			"say 1 unless $x given 5", "(mod (call say (int 1)) (unless (var $x)) (given (int 5)))"),
		TreeCase("say $_ given 5;\nsay 2", "(mod (call say (var $_)) (given (int 5)))\n(call say (int 2))"),
	]

	@Test("given has a value and a block, which may take the value as a parameter", arguments: GivenParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("given after a statement, alone or after a condition", arguments: GivenParserTests.modifierCases)
	func modifiers(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node has the value, the optional parameters, the block and the keyword")
	func node() throws {
		func given(_ code: String) throws -> GivenStatement {
			let parsed = try parsedStatements(code)
			guard case .given(let node) = try #require(parsed.first).kind else {
				throw UnexpectedShape()
			}
			return node
		}
		let plain = try given("given 5 { say 1 }")
		#expect(plain.signature == nil)
		#expect(plain.keywordRange == SourceRange(0, 5))
		#expect(plain.body.statements.count == 1)
		let pointy = try given("given 5 -> $v, $w { }")
		#expect(pointy.signature?.parameters.count == 2)
		#expect(pointy.body.statements.isEmpty)
	}

	@Test("the node of a modifier is a loop modifier of its own keyword")
	func modifierNode() throws {
		let parsed = try parsedStatements("say 1 given $x")
		guard case .modified(let modified) = try #require(parsed.first).kind else {
			Issue.record("not a modified statement")
			return
		}
		#expect(modified.condition == nil)
		#expect(modified.loop?.keyword == .given)
		#expect(modified.loop?.keyword.rawValue == "given")
		#expect(StatementModifierKeyword.given.isLoop)
		#expect(StatementModifierKeyword.if.isLoop == false)
		let both = try parsedStatements("say 1 if $a given $x")
		guard case .modified(let combined) = try #require(both.first).kind else {
			Issue.record("not a modified statement")
			return
		}
		#expect(combined.condition?.keyword == .if)
		#expect(combined.loop?.keyword == .given)
	}

	@Test("a block of given with parameters opens one scope in which the parameter is visible")
	func arrowScope() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("given 5 -> $v { say $v }", environment: environment)
		#expect(program.statements.count == 1)
		#expect(environment.openedKinds.first == .block)
		#expect(environment.depth == 1)
	}

	@Test("the parameter is not visible after the block")
	func arrowParameterIsLocal() {
		let rejected = failure(of: "given 5 -> $v { 1 }; say $v")
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$v"))
	}

	@Test("the topic of the statement is read before the parameter exists")
	func topicIsOutsideTheBlock() {
		let rejected = failure(of: "given $v -> $v { 1 }")
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$v"))
	}

	@Test("given without a block names the missing block at the end of the value")
	func withoutBlock() {
		let rejected = failure(of: "given 5")
		#expect(rejected?.primary.kind == .missing(what: "block"))
		#expect(rejected?.typeName == "X::Syntax::Missing")
		#expect(rejected?.primary.position == 7)
		#expect(rejected?.primary.pre == "given 5")
		#expect(rejected?.primary.post == "<EOL>")
	}

	@Test("a parenthesis directly after the keyword is a group of errors, the first one about the keyword")
	func keywordAsFunction() {
		let rejected = failure(of: "given(5) { 1 }")
		#expect(rejected?.typeName == "X::Comp::Group")
		#expect(rejected?.isGroup == true)
		#expect(rejected?.errors.first?.typeName == "X::Syntax::KeywordAsFunction")
		#expect(rejected?.errors.first?.kind == .keywordAsFunction(word: "given", needParens: false))
	}

	@Test("the keyword must be followed by white space", arguments: ["given{ }", "given;"])
	func whitespaceRequired(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .adHoc(payload: "Whitespace required after keyword 'given'"), "parsing \(code)")
	}

	@Test("a modifier that follows a loop modifier reads like a missing semicolon", arguments: [
		"say 1 given 5 given 6", "say 1 given 5 for 6", "say 1 given 5 if 6", "say 1 for 5 given 6", "say 1 if 1 given 5 given 6",
	])
	func rejectedChains(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .confused(reason: "Missing semicolon"), "parsing \(code)")
		#expect(rejected?.typeName == "X::Syntax::Confused", "parsing \(code)")
	}
}
