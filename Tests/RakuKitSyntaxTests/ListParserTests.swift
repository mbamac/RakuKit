// Tests of the parser for arrays, subscripts, array composers and word lists.

import RakuKitSyntax
import Testing

private let arrayVariables = commonVariables + ["@a"]

private func expectTree(_ testCase: TreeCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let actual = try tree(testCase.code, declared: arrayVariables)
	#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)", sourceLocation: sourceLocation)
}

private func firstExpression(_ code: String) throws -> Expr {
	let program = try Parser.parse(code, environment: TestEnvironment(declared: arrayVariables))
	let statement = try #require(program.statements.first)
	guard case .expression(let expression) = statement.kind else {
		Issue.record("not an expression statement: \(program.treeDescription)")
		throw ListShapeError()
	}
	return expression
}

private struct ListShapeError: Error {}

@Suite("Parser: arrays and subscripts")
struct ArrayParserTests {
	@Test("an array is declared with the sigil and takes a list", arguments: [
		TreeCase("my @a = (1, 2, 3)", "(my @a (= (group (list , (int 1) (int 2) (int 3)))))"),
		TreeCase("my @a = 1, 2, 3", "(my @a (= (list , (int 1) (int 2) (int 3))))"),
		TreeCase("my @a = 1", "(my @a (= (int 1)))"),
		TreeCase("my @a", "(my @a)"),
		TreeCase("@a = 5", "(assign list (var @a) (int 5))"),
	])
	func declarations(_ testCase: TreeCase) throws {
		let actual = try tree(testCase.code, declared: commonVariables + (testCase.code.hasPrefix("my") ? [] : ["@a"]))
		#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}

	@Test("an element is read with square brackets after any term", arguments: [
		TreeCase("@a[0]", "(index (var @a) (int 0))"),
		TreeCase("@a[]", "(index (var @a))"),
		TreeCase("'ok ' ~ @a[0]", #"(infix ~ (str "ok ") (index (var @a) (int 0)))"#),
		TreeCase("@a[1 + 1]", "(index (var @a) (infix + (int 1) (int 1)))"),
		TreeCase("@a[0][1]", "(index (index (var @a) (int 0)) (int 1))"),
		TreeCase("$x[0]", "(index (var $x) (int 0))"),
		TreeCase("(1, 2, 3)[1]", "(index (group (list , (int 1) (int 2) (int 3))) (int 1))"),
		TreeCase("<a b c>[1]", #"(index (words "a" "b" "c") (int 1))"#),
		TreeCase("say @a[0]", "(call say (index (var @a) (int 0)))"),
	])
	func subscripts(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("assignment after a postfix is a list assignment")
	func assignmentToElement() throws {
		try expectTree(TreeCase("$x[0] = 1, 2", "(assign list (index (var $x) (int 0)) (list , (int 1) (int 2)))"))
		try expectTree(TreeCase("@a[0] = 1, 2", "(assign list (index (var @a) (int 0)) (list , (int 1) (int 2)))"))
		try expectTree(TreeCase("@a[5] = 9", "(assign list (index (var @a) (int 5)) (int 9))"))
	}

	@Test("a subscript node knows its base and whether it has an index")
	func subscriptNode() throws {
		let element = try firstExpression("@a[0]")
		guard case .subscripted(let node) = element.kind else {
			Issue.record("not a subscript: \(element)")
			return
		}
		#expect(node.kind == .positional)
		#expect(node.index != nil)
		let all = try firstExpression("@a[]")
		guard case .subscripted(let empty) = all.kind else {
			Issue.record("not a subscript: \(all)")
			return
		}
		#expect(empty.index == nil)
	}

	@Test("division is still division after a term")
	func divisionIsNotARegex() throws {
		try expectTree(TreeCase("$a / 2", "(infix / (var $a) (int 2))"))
		try expectTree(TreeCase("@a[0] / 2", "(infix / (index (var @a) (int 0)) (int 2))"))
	}

	@Test("an array that was never declared is an undeclared variable")
	func undeclaredArray() {
		let rejected = failure(of: "@a[0]", declared: commonVariables)
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "@a"))
	}

	@Test("a negative literal index is rejected as a construct of another language", arguments: ["@a[-1]", "@a[-3]"])
	func negativeLiteralIndex(code: String) {
		let rejected = failure(of: code, declared: arrayVariables)
		#expect(rejected?.typeName == "X::Obsolete", "parsing \(code)")
		#expect(rejected?.primary.message.contains("a negative") == true, "parsing \(code)")
	}

	@Test("a negative index that comes from an expression is accepted", arguments: ["@a[$x]", "@a[0 - 1]"])
	func negativeComputedIndex(code: String) throws {
		_ = try tree(code, declared: arrayVariables)
	}

	@Test("an unclosed subscript or array composer names the construct", arguments: [
		("@a[0", "subscript", "']'"), ("[1, 2", "array composer", "']'"),
	])
	func unclosed(code: String, dba: String, goal: String) {
		let rejected = failure(of: code, declared: arrayVariables)
		#expect(rejected?.primary.kind == .failGoal(dba: dba, goal: goal, lineReal: 1), "parsing \(code)")
		#expect(rejected?.typeName == "X::Comp::FailGoal", "parsing \(code)")
	}

	@Test("forms of arrays outside the supported subset are not yet implemented", arguments: [
		"my @a[3]",
	])
	func notYetImplemented(code: String) {
		let rejected = failure(of: code, declared: arrayVariables)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a list of words in doubled brackets is a list of words", arguments: [
		TreeCase("<<a b>>", #"(words "a" "b")"#),
		TreeCase("<<a>>", #"(words "a")"#),
		TreeCase("<<>>", "(words)"),
		TreeCase("[<<a b>>]", #"(array (words "a" "b"))"#),
		TreeCase("@a[<<0 1>>]", #"(index (var @a) (words "0" "1"))"#),
	])
	func doubledBrackets(_ testCase: TreeCase) throws {
		let actual = try tree(testCase.code, declared: arrayVariables)
		#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}
}

@Suite("Parser: array composers")
struct ArrayComposerParserTests {
	@Test("square brackets in the place of a term make an array", arguments: [
		TreeCase("[1, 2]", "(array (list , (int 1) (int 2)))"),
		TreeCase("[]", "(array)"),
		TreeCase("[1]", "(array (int 1))"),
		TreeCase("[flat 'a', <2 three>]", #"(array (call flat (str "a") (words "2" "three")))"#),
		TreeCase("[[1, 2], [3]]", "(array (list , (array (list , (int 1) (int 2))) (array (int 3))))"),
		TreeCase("my @b = [1, 2]", "(my @b (= (array (list , (int 1) (int 2)))))"),
		TreeCase("[1, 2].elems", "(method elems (array (list , (int 1) (int 2))))"),
		TreeCase("[1, 2][0]", "(index (array (list , (int 1) (int 2))) (int 0))"),
	])
	func composers(_ testCase: TreeCase) throws {
		let actual = try tree(testCase.code)
		#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}

	@Test("statements cut by semicolons are the elements of one list between the brackets")
	func composerNode() throws {
		let expression = try firstExpression("[1; 2]")
		guard case .arrayComposer(let statements) = expression.kind else {
			Issue.record("not an array composer: \(expression)")
			return
		}
		#expect(statements.map { $0.treeDescription } == ["(list , (group (int 1)) (group (int 2)))"])
	}

	@Test("a list in parentheses is a group, not an array", arguments: [
		TreeCase("(1, 2).elems", "(method elems (group (list , (int 1) (int 2))))"),
		TreeCase("(1, 2)", "(group (list , (int 1) (int 2)))"),
	])
	func groups(_ testCase: TreeCase) throws {
		let actual = try tree(testCase.code)
		#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}
}

@Suite("Parser: word lists")
struct WordListParserTests {
	@Test("angle brackets in the place of a term list words", arguments: [
		TreeCase("<a b c>", #"(words "a" "b" "c")"#),
		TreeCase("< >", "(words)"),
		TreeCase("<  a   b  >", #"(words "a" "b")"#),
		TreeCase("<a>", #"(words "a")"#),
		TreeCase("<a <b> c>", #"(words "a" "<b>" "c")"#),
		TreeCase("<5 6>", #"(words "5" "6")"#),
		TreeCase("<a\nb>", #"(words "a" "b")"#),
		TreeCase("3 == <a b c>.elems", #"(chain (int 3) == (method elems (words "a" "b" "c")))"#),
		TreeCase("say <a b>", #"(call say (words "a" "b"))"#),
		TreeCase("1 < 2", "(chain (int 1) < (int 2))"),
	])
	func words(_ testCase: TreeCase) throws {
		let actual = try tree(testCase.code)
		#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}

	@Test("the node holds the words as text")
	func wordNode() throws {
		let expression = try firstExpression("<1/2 x>")
		guard case .wordList(let list) = expression.kind else {
			Issue.record("not a word list: \(expression)")
			return
		}
		#expect(list.words == ["1/2", "x"])
	}

	@Test("an empty pair of angle brackets is an obsolete construct")
	func emptyAngles() {
		let rejected = failure(of: "<>")
		#expect(rejected?.typeName == "X::Obsolete")
	}

	@Test("a word list that is never closed names the construct")
	func unclosed() {
		let rejected = failure(of: "say <a b")
		#expect(rejected?.primary.kind == .failGoal(dba: "quote words", goal: "'>'", lineReal: 1))
	}
}
