// Tests of the loops, the statement modifiers, the blocks with parameters after
// an arrow, and the `use` statement. Expected values come from running the
// language.

import RakuKitSyntax
import Testing

// MARK: - while, until, repeat

@Suite("Parser: while, until and repeat")
struct LoopParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("while $x { }", "(while (var $x) (block))"),
		TreeCase("until $x { say 1 }", "(until (var $x) (block (call say (int 1))))"),
		TreeCase("while $a < 3 { $a++ }", "(while (chain (var $a) < (int 3)) (block (postfix ++ (var $a))))"),
		TreeCase("while ($x) { }", "(while (group (var $x)) (block))"),
		TreeCase("while $x -> $v { say $v }", "(while (var $x) (sig (param $v)) (block (call say (var $v))))"),
		TreeCase("until $x -> $v { }", "(until (var $x) (sig (param $v)) (block))"),
		TreeCase("while $x { }\nsay 1", "(while (var $x) (block))\n(call say (int 1))"),
	]

	static let repeatCases: [TreeCase] = [
		TreeCase("repeat { } while $x;", "(repeat while (var $x) (block))"),
		TreeCase("repeat { } until $x;", "(repeat until (var $x) (block))"),
		TreeCase("repeat while $x { }", "(repeat while (var $x) (block))"),
		TreeCase("repeat until $x { }", "(repeat until (var $x) (block))"),
		TreeCase("repeat { $a++ } while $a < 3", "(repeat while (chain (var $a) < (int 3)) (block (postfix ++ (var $a))))"),
		// The keyword may stand on the line after the closing brace.
		TreeCase("repeat {\n}\nwhile $x;", "(repeat while (var $x) (block))"),
		TreeCase("repeat { say 1 }\nuntil $x;\nsay 2", "(repeat until (var $x) (block (call say (int 1))))\n(call say (int 2))"),
		// Parameters after an arrow, in front of the body.
		TreeCase("repeat while $x -> $v { }", "(repeat while (var $x) (sig (param $v)) (block))"),
		TreeCase("repeat until $x -> $v { }", "(repeat until (var $x) (sig (param $v)) (block))"),
		TreeCase("repeat -> $v { } while $x", "(repeat while (var $x) (sig (param $v)) (block))"),
	]

	@Test("a loop has a condition and a block, with parameters after an arrow", arguments: LoopParserTests.treeCases)
	func loops(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a repeat loop is written in four forms and runs its body first", arguments: LoopParserTests.repeatCases)
	func repeatLoops(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node of a loop knows its keyword and whether the condition is tested after the body")
	func loopNode() throws {
		func loop(_ code: String) throws -> WhileLoop {
			let parsed = try parsedStatements(code)
			guard case .whileLoop(let node) = try #require(parsed.first).kind else {
				throw LoopShapeError()
			}
			return node
		}
		let plain = try loop("while $x { }")
		#expect(plain.keyword == .while)
		#expect(plain.testsAfterBody == false)
		#expect(plain.signature == nil)
		let negated = try loop("until $x { }")
		#expect(negated.keyword == .until)
		let after = try loop("repeat { } until $x;")
		#expect(after.keyword == .until)
		#expect(after.testsAfterBody)
		let before = try loop("repeat while $x { }")
		#expect(before.keyword == .while)
		#expect(before.testsAfterBody)
		let pointy = try loop("while $x -> $v { }")
		#expect(pointy.signature?.parameters.count == 1)
	}

	@Test("a repeat loop without a condition is an error naming the words that were expected")
	func repeatWithoutCondition() {
		let rejected = failure(of: "repeat { }")
		#expect(rejected?.primary.kind == .missing(what: "\"while\" or \"until\""))
		#expect(rejected?.typeName == "X::Syntax::Missing")
	}

	@Test("parameters after the condition at the end of a repeat loop are an error")
	func repeatArrowAfterCondition() {
		let rejected = failure(of: "repeat { } while $x -> $v { }")
		#expect(rejected?.typeName == "X::Comp::AdHoc")
		#expect(rejected?.primary.message.hasPrefix("Unexpected block in infix position") == true)
	}

	@Test("a loop keyword directly followed by a parenthesis is a group of errors", arguments: ["while(1) { }", "until(1) { }"])
	func keywordAsFunction(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Comp::Group", "parsing \(code)")
		#expect(rejected?.sorrows.first?.typeName == "X::Syntax::KeywordAsFunction", "parsing \(code)")
	}

	@Test("a loop without a block is an error", arguments: ["while $x", "until $x;", "for @a"])
	func loopWithoutBlock(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.primary.kind == .missing(what: "block"), "parsing \(code)")
	}

	@Test("text after the block of a loop on the same line is an error")
	func textAfterLoopBlock() {
		let rejected = failure(of: "while $x { } say 1")
		#expect(rejected?.primary.kind == .confused(reason: "Strange text after block (missing semicolon or comma?)"))
	}

	@Test("a variable that a loop declares in its parameters is not visible after the loop")
	func parameterIsLocal() {
		let rejected = failure(of: "while $x -> $v { }; say $v")
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$v"))
	}

	@Test("the parameters of a loop share one scope with its body")
	func pointyScope() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("while $x -> $v { say $v }", environment: environment)
		#expect(environment.openedKinds == [.block])
		#expect(environment.depth == 1)
		guard case .whileLoop(let loop) = try #require(program.statements.first).kind else {
			Issue.record("expected a loop")
			return
		}
		#expect(loop.body.scope == environment.openedScopes[0])
	}
}

private struct LoopShapeError: Error {}

// MARK: - for

@Suite("Parser: for")
struct ForParserTests {
	@Test("a for loop takes a list and a block that sees each element as the topic", arguments: [
		TreeCase("for 1, 2, 3 { say $_ }", "(for (list , (int 1) (int 2) (int 3)) (block (call say (var $_))))"),
		TreeCase("for @a { $_++ }", "(for (var @a) (block (postfix ++ (var $_))))"),
		TreeCase("for (1, 2) { }", "(for (group (list , (int 1) (int 2))) (block))"),
		TreeCase("for 5 { }", "(for (int 5) (block))"),
		TreeCase("for () { }", "(for (group) (block))"),
		TreeCase("for <a b> { }", #"(for (words "a" "b") (block))"#),
		TreeCase("for $x { }", "(for (var $x) (block))"),
		TreeCase("for @a, 3 { }", "(for (list , (var @a) (int 3)) (block))"),
		TreeCase("for 1 .. 3 { }", "(for (infix .. (int 1) (int 3)) (block))"),
		TreeCase("for @a { }\nsay 1", "(for (var @a) (block))\n(call say (int 1))"),
	])
	func topic(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an arrow gives the block parameters that take the elements in turn", arguments: [
		TreeCase("for @a -> $v { say $v }", "(for (var @a) (sig (param $v)) (block (call say (var $v))))"),
		TreeCase("for @a -> $v, $w { }", "(for (var @a) (sig (param $v) (param $w)) (block))"),
		TreeCase("for @a -> $v , $w { }", "(for (var @a) (sig (param $v) (param $w)) (block))"),
		TreeCase("for @a -> { }", "(for (var @a) (sig) (block))"),
		TreeCase("for 1, 2 -> $v { }", "(for (list , (int 1) (int 2)) (sig (param $v)) (block))"),
		TreeCase("for @a ->$v { }", "(for (var @a) (sig (param $v)) (block))"),
	])
	func arrow(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node of a loop has no signature unless an arrow was written, and an empty one for a bare arrow")
	func signatureNode() throws {
		func loop(_ code: String) throws -> ForLoop {
			let parsed = try parsedStatements(code)
			guard case .forLoop(let node) = try #require(parsed.first).kind else {
				throw LoopShapeError()
			}
			return node
		}
		#expect(try loop("for @a { }").signature == nil)
		let bare = try loop("for @a -> { }")
		#expect(bare.signature != nil)
		#expect(bare.signature?.parameters.isEmpty == true)
		let two = try loop("for @a -> $v, $w { }")
		#expect(two.signature?.parameters.count == 2)
	}

	@Test("a for loop with text after its block on the same line is an error")
	func textAfterBlock() {
		let rejected = failure(of: "for @a { } say 1", declared: syntaxVariables)
		#expect(rejected?.primary.kind == .confused(reason: "Strange text after block (missing semicolon or comma?)"))
	}

	@Test("for directly followed by a parenthesis is a group of errors")
	func keywordAsFunction() {
		let rejected = failure(of: "for(@a) { }", declared: syntaxVariables)
		#expect(rejected?.typeName == "X::Comp::Group")
	}
}

// MARK: - Statement modifiers

@Suite("Parser: statement modifiers")
struct StatementModifierParserTests {
	static let singleCases: [TreeCase] = [
		TreeCase("say 1 if $x", "(mod (call say (int 1)) (if (var $x)))"),
		TreeCase("say 1 unless $x", "(mod (call say (int 1)) (unless (var $x)))"),
		TreeCase("$x++ while $x < 5", "(mod (postfix ++ (var $x)) (while (chain (var $x) < (int 5))))"),
		TreeCase("$x++ until $x > 5", "(mod (postfix ++ (var $x)) (until (chain (var $x) > (int 5))))"),
		TreeCase("say $_ for 1, 2", "(mod (call say (var $_)) (for (list , (int 1) (int 2))))"),
		TreeCase("say $_ for @a", "(mod (call say (var $_)) (for (var @a)))"),
		TreeCase("say $_ for <1 2 3>", #"(mod (call say (var $_)) (for (words "1" "2" "3")))"#),
		TreeCase("$x = 1 if $a", "(mod (assign item (var $x) (int 1)) (if (var $a)))"),
		TreeCase("my $y = 1 for 1, 2", "(mod (my $y (= (int 1))) (for (list , (int 1) (int 2))))"),
		TreeCase("say 1 if $x;\nsay 2", "(mod (call say (int 1)) (if (var $x)))\n(call say (int 2))"),
	]

	static let chainCases: [TreeCase] = [
		// The one chain that is allowed: a condition first, a loop after it.
		TreeCase("say $_ if $_ %% 2 for 1, 2", "(mod (call say (var $_)) (if (infix %% (var $_) (int 2))) (for (list , (int 1) (int 2))))"),
		TreeCase("say 1 unless 0 for 1", "(mod (call say (int 1)) (unless (int 0)) (for (int 1)))"),
		TreeCase("say 1 if 1 while 0", "(mod (call say (int 1)) (if (int 1)) (while (int 0)))"),
		TreeCase("say 1 unless $x until $a", "(mod (call say (int 1)) (unless (var $x)) (until (var $a)))"),
	]

	static let blockCases: [TreeCase] = [
		// A bare block in front of a modifier is run, so it stays a block.
		TreeCase("{ $a++ } for 1, 2, 3", "(mod (block (postfix ++ (var $a))) (for (list , (int 1) (int 2) (int 3))))"),
		TreeCase("{ $a++ } if $x", "(mod (block (postfix ++ (var $a))) (if (var $x)))"),
		TreeCase("{ $a++ } while $a < 3", "(mod (block (postfix ++ (var $a))) (while (chain (var $a) < (int 3))))"),
		TreeCase("{ $a++ } until $a > 3", "(mod (block (postfix ++ (var $a))) (until (chain (var $a) > (int 3))))"),
	]

	static let nestedCases: [TreeCase] = [
		TreeCase("(1 if 0)", "(group (mod (int 1) (if (int 0))))"),
		TreeCase("my @r = (1 if 0)", "(my @r (= (group (mod (int 1) (if (int 0))))))"),
		// A modifier ends a list that stops at a comma.
		TreeCase("(1, 2, if 3)", "(group (mod (list , (int 1) (int 2)) (if (int 3))))"),
		TreeCase("[1, 2, if 0]", "(array (mod (list , (int 1) (int 2)) (if (int 0))))"),
		// A block that ends its line takes no modifier from the next line.
		TreeCase("{ say 1 }\nif 1 { }", "(block (call say (int 1)))\n(cond (if (int 1) (block)))"),
		TreeCase("{ say 1 }\nfor @a { }", "(block (call say (int 1)))\n(for (var @a) (block))"),
	]

	@Test("a statement takes one modifier", arguments: StatementModifierParserTests.singleCases)
	func single(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a condition may be followed by a loop", arguments: StatementModifierParserTests.chainCases)
	func chained(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a bare block in front of a modifier stays a block", arguments: StatementModifierParserTests.blockCases)
	func blocks(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("modifiers in lists, in brackets and after blocks", arguments: StatementModifierParserTests.nestedCases)
	func nested(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node keeps the condition and the loop in separate places")
	func node() throws {
		func modified(_ code: String) throws -> ModifiedStatement {
			let parsed = try parsedStatements(code)
			guard case .modified(let node) = try #require(parsed.first).kind else {
				throw LoopShapeError()
			}
			return node
		}
		let both = try modified("say 1 unless $x for 1, 2")
		#expect(both.condition?.keyword == .unless)
		#expect(both.loop?.keyword == .for)
		let conditionOnly = try modified("say 1 if $x")
		#expect(conditionOnly.condition?.keyword == .if)
		#expect(conditionOnly.loop == nil)
		let loopOnly = try modified("say 1 while $x")
		#expect(loopOnly.condition == nil)
		#expect(loopOnly.loop?.keyword == .while)
		let block = try modified("{ $a++ } for 1, 2")
		guard case .block = block.body.kind else {
			Issue.record("expected the block to stay a block")
			return
		}
		guard case .expression = try modified("say 1 if $x").body.kind else {
			Issue.record("expected an expression body")
			return
		}
	}

	@Test("a loop modifier does not open a scope, so a declaration in front of it stays visible")
	func modifierOpensNoScope() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("my $y = 1 for 1, 2; say $y", environment: environment)
		#expect(program.statements.count == 2)
		#expect(environment.openedScopes.isEmpty)
	}

	@Test("a second modifier of a kind that cannot follow the first reads like a missing semicolon", arguments: [
		"say 1 if 1 if 1", "say 1 unless 1 if 1", "say 1 for 1 for 2", "say 1 for 1 if 1", "say 1 while 1 unless 1",
		"say 1 if 1 for 1 if 1", "say 1 if 1 when 2", "say 1 when 1 when 2",
	])
	func rejectedChains(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .confused(reason: "Missing semicolon"), "parsing \(code)")
		#expect(rejected?.typeName == "X::Syntax::Confused", "parsing \(code)")
	}

	@Test("a when modifier tests the topic against its expression", arguments: [
		TreeCase("say 1 when $x", "(mod (call say (int 1)) (when (var $x)))"),
		TreeCase("say 1 when 2 + 3", "(mod (call say (int 1)) (when (infix + (int 2) (int 3))))"),
		TreeCase("$a++ when 1;\nsay 2", "(mod (postfix ++ (var $a)) (when (int 1)))\n(call say (int 2))"),
	])
	func whenModifier(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node of a when modifier is a condition, not a loop")
	func whenModifierNode() throws {
		let parsed = try parsedStatements("say 1 when 2")
		guard case .modified(let node) = try #require(parsed.first).kind else {
			Issue.record("expected a modified statement")
			return
		}
		#expect(node.condition?.keyword == .when)
		#expect(node.loop == nil)
	}
}

// MARK: - Arrow after if, elsif, else, unless

@Suite("Parser: parameters after a condition")
struct PointyConditionalParserTests {
	@Test("a condition may give its block a parameter that takes the value of the condition", arguments: [
		TreeCase("if $x -> $v { say $v }", "(cond (if (var $x) (sig (param $v)) (block (call say (var $v)))))"),
		TreeCase("unless $x -> $v { }", "(cond (unless (var $x) (sig (param $v)) (block)))"),
		TreeCase(
			"if $x -> $v { } elsif $a -> $w { }",
			"(cond (if (var $x) (sig (param $v)) (block)) (elsif (var $a) (sig (param $w)) (block)))"),
		TreeCase(
			"if $x { } else -> $z { say $z }",
			"(cond (if (var $x) (block)) (else (sig (param $z)) (block (call say (var $z)))))"),
		TreeCase(
			"if $x -> $v { say $v } elsif $a -> $w { say $w } else -> $z { say $z }",
			"(cond (if (var $x) (sig (param $v)) (block (call say (var $v)))) "
				+ "(elsif (var $a) (sig (param $w)) (block (call say (var $w)))) "
				+ "(else (sig (param $z)) (block (call say (var $z)))))"),
		TreeCase("if $x -> { }", "(cond (if (var $x) (sig) (block)))"),
		TreeCase("if $x -> $v { }\nsay 1", "(cond (if (var $x) (sig (param $v)) (block)))\n(call say (int 1))"),
		TreeCase("if $a == 1 -> $v { }", "(cond (if (chain (var $a) == (int 1)) (sig (param $v)) (block)))"),
		TreeCase("if $x ->$v { }", "(cond (if (var $x) (sig (param $v)) (block)))"),
	])
	func pointy(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the nodes hold the parameters of every branch and of the else block")
	func nodes() throws {
		let parsed = try parsedStatements("if $x -> $v { } elsif $a { } else -> $z, $w { }")
		guard case .conditional(let conditional) = try #require(parsed.first).kind else {
			Issue.record("expected a conditional")
			return
		}
		#expect(conditional.branches[0].signature?.parameters.count == 1)
		#expect(conditional.branches[1].signature == nil)
		#expect(conditional.elseSignature?.parameters.count == 2)
	}

	@Test("the parameters share the scope of the block and end with it")
	func scopes() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("if $x -> $v { say $v } else -> $z { say $z }", environment: environment)
		#expect(environment.openedKinds == [.block, .block])
		#expect(environment.depth == 1)
		guard case .conditional(let conditional) = try #require(program.statements.first).kind else {
			Issue.record("expected a conditional")
			return
		}
		#expect(conditional.branches[0].body.scope == environment.openedScopes[0])
		#expect(conditional.elseBlock?.scope == environment.openedScopes[1])
		let rejected = failure(of: "if $x -> $v { }; say $v")
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$v"))
	}

	@Test("elif is reported as the misspelling of elsif, like else if", arguments: [
		("if $x { } elif $a { }", "elif"), ("if $x { } else if $a { }", "else if"),
	])
	func misspelledElsif(code: String, written: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .malformedElsif(what: written), "parsing \(code)")
		#expect(rejected?.typeName == "X::Syntax::Malformed::Elsif", "parsing \(code)")
	}

	@Test("unless does not take else or elsif, with or without parameters", arguments: [
		("unless $x -> $v { } else { }", "else"), ("unless $x { } elsif $a { }", "elsif"),
	])
	func unlessElse(code: String, keyword: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .unlessElse(keyword: keyword), "parsing \(code)")
	}

	@Test("a parameter of an arrow may be a trait, optional, named or slurpy", arguments: [
		TreeCase("if $x -> $v is rw { }", "(cond (if (var $x) (sig (param $v is rw)) (block)))"),
		TreeCase("if $x -> $v? { }", "(cond (if (var $x) (sig (param $v?)) (block)))"),
		TreeCase("if $x -> :$v { }", "(cond (if (var $x) (sig (param :v $v)) (block)))"),
		TreeCase("if $x -> *@v { }", "(cond (if (var $x) (sig (param *@v)) (block)))"),
	])
	func parameterForms(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an arrow in the place of a term is a block without a topic", arguments: [
		TreeCase("-> $y { }", "(arrow (sig (param $y)) (block))"),
		TreeCase("my $c = -> $y { }", "(my $c (= (arrow (sig (param $y)) (block))))"),
		TreeCase("say -> { }", "(call say (arrow (sig) (block)))"),
		TreeCase("-> $a, $b? { }", "(arrow (sig (param $a) (param $b?)) (block))"),
		TreeCase("-> { }", "(arrow (sig) (block))"),
	])
	func arrowAsTerm(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a loop over a list takes several parameters, or none", arguments: [
		TreeCase("for @a -> $p, $q { }", "(for (var @a) (sig (param $p) (param $q)) (block))"),
		TreeCase("for @a -> { }", "(for (var @a) (sig) (block))"),
	])
	func loopParameters(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	// The arrow that may write makes every plain scalar parameter read-write;
	// an optional one, an array and a hash are left as they are.
	static let readWriteCases: [TreeCase] = [
		TreeCase("<-> $y { }", "(arrow (sig (param $y is rw)) (block))"),
		TreeCase("for @a <-> $y { }", "(for (var @a) (sig (param $y is rw)) (block))"),
		TreeCase("for @a <-> $p, $q { }", "(for (var @a) (sig (param $p is rw) (param $q is rw)) (block))"),
		TreeCase("for @a <-> $p, @q { }", "(for (var @a) (sig (param $p is rw) (param @q)) (block))"),
		TreeCase("for @a <-> $p? { }", "(for (var @a) (sig (param $p?)) (block))"),
		TreeCase("for @a <-> $p is copy { }", "(for (var @a) (sig (param $p is copy)) (block))"),
		TreeCase("for @a <-> { }", "(for (var @a) (sig) (block))"),
		TreeCase("for @a -> $p, $q { }", "(for (var @a) (sig (param $p) (param $q)) (block))"),
	]

	@Test("an arrow that may write to its parameters gives them the rw trait", arguments: PointyConditionalParserTests.readWriteCases)
	func readWriteArrow(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a type after the arrow ends the parameters of a loop block", arguments: [
		TreeCase("for @a -> $v --> Int { }", "(for (var @a) (sig (param $v) (returns Int)) (block))"),
		TreeCase("for @a -> $v, $w --> Int { }", "(for (var @a) (sig (param $v) (param $w) (returns Int)) (block))"),
	])
	func returnTypeAfterArrow(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an arrow glued to the expression in front of it is obsolete", arguments: ["for (1..3)->$n { }", "for @a-> $n { }"])
	func gluedArrow(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.typeName == "X::Obsolete", "parsing \(code)")
	}
}

// MARK: - use

@Suite("Parser: use")
struct UseParserTests {
	@Test("use names a module or a language version", arguments: [
		TreeCase("use Test;", "(use Test)"),
		TreeCase("use Test", "(use Test)"),
		TreeCase("use A::B;", "(use A::B)"),
		TreeCase("use A::B::C;", "(use A::B::C)"),
		TreeCase("use v6;", "(use v6)"),
		TreeCase("use v6.d;", "(use v6.d)"),
		TreeCase("use v6.d.PREVIEW;", "(use v6.d.PREVIEW)"),
		TreeCase("use Test;\nsay 1", "(use Test)\n(call say (int 1))"),
	])
	func statements(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node holds the module or the version and the source of the name")
	func node() throws {
		let module = try parsedStatements("use Test;")
		guard case .use(let named) = try #require(module.first).kind else {
			Issue.record("expected a use statement")
			return
		}
		#expect(named.target == .module(Name("Test")))
		#expect(named.targetRange == SourceRange(4, 8))
		let version = try parsedStatements("use v6.d;")
		guard case .use(let versioned) = try #require(version.first).kind else {
			Issue.record("expected a use statement")
			return
		}
		#expect(versioned.target == .version("6.d"))
		#expect(versioned.targetRange == SourceRange(4, 8))
		let qualified = try parsedStatements("use A::B;")
		guard case .use(let nested) = try #require(qualified.first).kind else {
			Issue.record("expected a use statement")
			return
		}
		#expect(nested.target == .module(Name(parts: ["A", "B"])))
	}

	@Test("the environment hears of the statement before the text after it is read")
	func environmentIsToldFirst() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("use Test;\nsay $brought-by-test", environment: environment)
		#expect(program.treeDescription == "(use Test)\n(call say (var $brought-by-test))")
		#expect(environment.usedModules.count == 1)
		// Without the statement the variable does not exist.
		let rejected = failure(of: "say $brought-by-test")
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$brought-by-test"))
	}

	@Test("an error of the environment ends the parse like an error of the parser")
	func environmentRefuses() {
		let rejected = failure(of: "use Nonesuch;\nsay 1")
		#expect(rejected?.typeName == "X::CompUnit::UnsatisfiedDependency")
		#expect(rejected?.primary.message == "Could not find Nonesuch")
	}

	@Test("a language version with a tag is not handled yet", arguments: [
		"use v6.d :foo",
	])
	func notYetImplemented(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("use without a name is malformed")
	func missingName() {
		let rejected = failure(of: "use ;")
		#expect(rejected?.primary.kind == .malformed(what: "use"))
	}
}
