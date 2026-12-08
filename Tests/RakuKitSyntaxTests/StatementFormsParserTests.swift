// Tests of the statement forms of the control flow: the counted `loop`,
// `once`, `quietly`, `lazy`, `eager` and `sink` in front of a statement, the
// forms that are obsolete, the block an expression took, `without` with an
// else, an initializer without a value, and the contextualizers written with
// a sigil in front of brackets. Expected values come from running the
// language; `t/agents/test-writer/e15/syntax.raku` and `syntax2.raku` print
// the kinds and messages.

import RakuKitSyntax
import Testing

// MARK: - loop

@Suite("Parser: loop")
struct CountedLoopParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("loop { }", "(loop (block))"),
		TreeCase("loop { last }", "(loop (block (call last)))"),
		// Empty parts are no expressions, so this is the bare loop.
		TreeCase("loop (;;) { }", "(loop (block))"),
		TreeCase("loop (; $x; ) { }", "(loop _ (var $x) _ (block))"),
		TreeCase(
			"loop (my $i = 0; $i < 3; $i++) { say $i }",
			"(loop (my $i (= (int 0))) (chain (var $i) < (int 3)) (postfix ++ (var $i)) (block (call say (var $i))))"),
		TreeCase("loop ($x = 0;; $x++) { }", "(loop (assign item (var $x) (int 0)) _ (postfix ++ (var $x)) (block))"),
		TreeCase("FOO: loop { next FOO }", "(labeled FOO (loop (block (call next (label FOO)))))"),
		TreeCase("loop { }\nsay 1", "(loop (block))\n(call say (int 1))"),
	]

	@Test("a loop has three optional expressions in parentheses and a block", arguments: CountedLoopParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a variable declared in the parentheses is visible after the loop")
	func declarationBelongsToTheEnclosingScope() throws {
		let shown = try tree("loop (my $i = 0;;) { }; say $i", declared: [])
		#expect(shown.hasSuffix("(call say (var $i))"), "\(shown)")
	}

	@Test("the node keeps the three expressions in their places")
	func node() throws {
		func loop(_ code: String) throws -> CountedLoop {
			let parsed = try parsedStatements(code)
			guard case .loop(let node) = try #require(parsed.first).kind else {
				throw CountedLoopShapeError()
			}
			return node
		}
		let bare = try loop("loop { }")
		#expect(bare.initializer == nil && bare.condition == nil && bare.step == nil)
		let middle = try loop("loop (; $x; ) { }")
		#expect(middle.initializer == nil && middle.condition != nil && middle.step == nil)
		let all = try loop("loop ($a; $b; $x) { }")
		#expect(all.initializer != nil && all.condition != nil && all.step != nil)
	}

	static let malformedCases: [(String, String)] = [
		("loop (1) { }", "loop spec (expected 3 semicolon-separated expressions but got 1)"),
		("loop (1; 2) { }", "loop spec (expected 3 semicolon-separated expressions but got 2)"),
		("loop (1; 2; 3; 4) { }", "loop spec (expected 3 semicolon-separated expressions but got more)"),
		("loop () { }", "loop spec (expected 3 semicolon-separated expressions)"),
	]

	@Test("a loop specification without three expressions is malformed", arguments: CountedLoopParserTests.malformedCases)
	func malformedSpecification(_ code: String, _ what: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.typeName == "X::Syntax::Malformed", "parsing \(code)")
		#expect(rejected?.primary.kind == .malformed(what: what), "parsing \(code)")
	}

	@Test("a loop takes no parameters", arguments: ["loop (;;) -> $x { }", "loop -> $x { }"])
	func noParameters(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.primary.kind == .missing(what: "block"), "parsing \(code)")
	}

	@Test("text after the block of a loop on the same line is an error", arguments: ["loop { } while 1", "loop (;;) { last } say 1"])
	func textAfterBlock(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.primary.kind == .confused(reason: "Strange text after block (missing semicolon or comma?)"), "parsing \(code)")
	}
}

private struct CountedLoopShapeError: Error {}

// MARK: - once, quietly, lazy, eager, sink

@Suite("Parser: once, quietly, lazy, eager and sink")
struct PrefixStatementParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("once { say 1 }", "(once (block (call say (int 1))))"),
		TreeCase("quietly { say 2 }", "(quietly (block (call say (int 2))))"),
		TreeCase("my $v = once { 42 }", "(my $v (= (once (block (int 42)))))"),
		TreeCase("lazy for @a { }", "(method lazy (do (for (var @a) (block))))"),
		TreeCase("eager 5", "(method eager (do (int 5)))"),
		TreeCase("sink 5", "(method sink (do (int 5)))"),
	]

	@Test("the words take a block or a statement, and the last three call a method on the result", arguments: PrefixStatementParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a word that needs white space after it is an error without it", arguments: ["once", "quietly", "lazy", "eager", "sink"])
	func whitespaceRequired(word: String) {
		let rejected = failure(of: word)
		#expect(rejected?.primary.kind == .adHoc(payload: "Whitespace required after keyword '\(word)'"), "parsing \(word)")
		#expect(rejected?.typeName == "X::Comp::AdHoc", "parsing \(word)")
	}

	@Test("a routine of the program with the name of the word is called")
	func declaredNameWins() throws {
		let shown = try tree("sub once { 7 }\nsay once", declared: [])
		#expect(shown.hasSuffix("(call say (call once))"), "\(shown)")
	}
}

// MARK: - Obsolete forms

@Suite("Parser: forms that are obsolete")
struct ObsoleteLoopParserTests {
	static let cases: [(String, String, String)] = [
		("do { 1 } while 0", "do...while", "repeat...while or repeat...until"),
		("do { 1 } until 0", "do...until", "repeat...while or repeat...until"),
		("do { 1 } for 1, 2", "do...for", "repeat...while or repeat...until"),
		("foreach (1, 2) { }", "'foreach'", "'for'"),
		("foreach @a { }", "'foreach'", "'for'"),
		("for (;;) { last }", "C-style \"for (;;)\" loop", "\"loop (;;)\""),
		("for (my $i = 0; $i < 3; $i++) { }", "C-style \"for (;;)\" loop", "\"loop (;;)\""),
		("for (1..3)->$n { }", "-> as postfix", "either . to call a method, or whitespace to delimit a pointy block"),
		("for @a->$n { }", "-> as postfix", "either . to call a method, or whitespace to delimit a pointy block"),
	]

	@Test("a form of another language is X::Obsolete with what to write instead", arguments: ObsoleteLoopParserTests.cases)
	func obsolete(_ code: String, _ old: String, _ replacement: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.typeName == "X::Obsolete", "parsing \(code)")
		#expect(rejected?.primary.kind == .obsolete(old: old, replacement: replacement, when: "in Raku"), "parsing \(code)")
	}

	@Test("a space in front of the arrow is fine", arguments: [
		TreeCase("for (1..3) ->$n { }", "(for (group (infix .. (int 1) (int 3))) (sig (param $n)) (block))"),
	])
	func spacedArrow(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - A block claimed by an expression

@Suite("Parser: a block that the expression took")
struct GobbledBlockParserTests {
	static let cases: [String] = [
		"if { }", "unless { }", "while { }", "until { }", "given { }", "for { }", "when { }", "with { }", "if 1.. { }",
		"for 1.. { }",
	]

	@Test("an expression that ends in braces leaves the statement without a block: a group of errors", arguments: GobbledBlockParserTests.cases)
	func gobbled(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.typeName == "X::Comp::Group", "parsing \(code)")
		#expect(rejected?.sorrows.first?.typeName == "X::Syntax::BlockGobbled", "parsing \(code)")
		#expect(rejected?.sorrows.first?.message == "Expression needs parens to avoid gobbling block", "parsing \(code)")
		#expect(rejected?.primary.typeName == "X::Syntax::Missing", "parsing \(code)")
		#expect(rejected?.primary.kind == .missing(what: "block (apparently claimed by expression)"), "parsing \(code)")
	}

	@Test("both errors stand after the closing brace")
	func position() {
		let rejected = failure(of: "if { }", declared: syntaxVariables)
		#expect(rejected?.primary.position == 6)
		#expect(rejected?.sorrows.first?.position == 6)
	}

	@Test("an expression that does not end in braces leaves a plain missing block", arguments: ["if 1 say 1", "while $x", "for @a"])
	func plainMissing(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.typeName == "X::Syntax::Missing", "parsing \(code)")
		#expect(rejected?.primary.kind == .missing(what: "block"), "parsing \(code)")
	}
}

// MARK: - without, initializers and contextualizers

@Suite("Parser: without, initializers and sigils before brackets")
struct StatementDetailParserTests {
	static let withoutCases: [(String, String)] = [
		("without 1 { } else { }", "else"),
		("without 1 { } elsif 2 { }", "elsif"),
		("without 1 { } orwith 2 { }", "orwith"),
	]

	@Test("without takes no else, elsif or orwith", arguments: StatementDetailParserTests.withoutCases)
	func withoutElse(_ code: String, _ word: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Syntax::WithoutElse", "parsing \(code)")
		#expect(
			rejected?.primary.message == "\"without\" does not take \"\(word)\", please rewrite using \"with\"",
			"parsing \(code)")
	}

	@Test("with takes an else and an orwith", arguments: [
		TreeCase("with $x { } orwith $a { } else { }", "(cond (with (var $x) (block)) (orwith (var $a) (block)) (else (block)))"),
	])
	func withBranches(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	static let initializerCases: [(String, String)] = [
		("my $x =", "initializer"),
		("my $x = ;", "initializer"),
		("my @a =", "initializer"),
		("my $x :=", "binding"),
		("(my $x =)", "initializer"),
	]

	@Test("a declaration with an equals sign and no value is malformed", arguments: StatementDetailParserTests.initializerCases)
	func missingInitializer(_ code: String, _ what: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Syntax::Malformed", "parsing \(code)")
		#expect(rejected?.primary.kind == .malformed(what: what), "parsing \(code)")
	}

	@Test("a sigil in front of brackets contextualizes what they hold", arguments: ["$[1, 2, 3]", "${ a => 1 }"])
	func contextualizerBrackets(code: String) throws {
		let shown = try tree(code)
		#expect(shown.hasPrefix("(context $"), "\(code): \(shown)")
	}

	@Test("a sigil alone is an anonymous variable", arguments: ["$++", "@ = 1, 2"])
	func anonymousSigil(code: String) throws {
		_ = try tree(code)
	}
}

// MARK: - leave and q'

@Suite("Parser: leave and the apostrophe as a quote")
struct LeaveAndApostropheParserTests {
	static let leaveCases: [TreeCase] = [
		TreeCase("leave 5", "(call leave (int 5))"),
		TreeCase("leave", "(call leave)"),
		TreeCase("leave 1, 2", "(call leave (int 1) (int 2))"),
		TreeCase("do { leave 5 }", "(do (block (call leave (int 5))))"),
		TreeCase("leave 5 if $x", "(mod (call leave (int 5)) (if (var $x)))"),
	]

	@Test("leave is an ordinary call", arguments: LeaveAndApostropheParserTests.leaveCases)
	func leaveIsACall(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	static let quoteCases: [TreeCase] = [
		TreeCase("q' a b '", #"(str " a b ")"#),
		TreeCase("q' a '", #"(str " a ")"#),
	]

	@Test("an apostrophe after q is the delimiter of the quote", arguments: LeaveAndApostropheParserTests.quoteCases)
	func apostropheQuote(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a word that the apostrophe follows without a space is two terms in a row", arguments: ["say q'abc'", "q'x'"])
	func gluedApostrophe(code: String) {
		let rejected = failure(of: code)
		#expect(rejected != nil, "parsing \(code)")
	}
}
