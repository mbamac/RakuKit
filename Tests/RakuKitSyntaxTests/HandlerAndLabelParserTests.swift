// Tests of the labels, the CATCH and CONTROL blocks, `when` and `default`, the
// BEGIN and INIT prefixes, and method calls on the topic. Expected values come
// from running the language.

import RakuKitSyntax
import Testing

// MARK: - Labels

@Suite("Parser: labels")
struct LabelParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("FOO: for @a { }", "(labeled FOO (for (var @a) (block)))"),
		TreeCase("FOO: for @a { next FOO }", "(labeled FOO (for (var @a) (block (call next (label FOO)))))"),
		TreeCase("FOO: while $x { last FOO }", "(labeled FOO (while (var $x) (block (call last (label FOO)))))"),
		TreeCase(
			"FOO: while $x { last FOO if $x }",
			"(labeled FOO (while (var $x) (block (mod (call last (label FOO)) (if (var $x))))))"),
		TreeCase("A: B: for @a { redo B }", "(labeled A (labeled B (for (var @a) (block (call redo (label B))))))"),
		TreeCase("FOO: say 1", "(labeled FOO (call say (int 1)))"),
		TreeCase("FOO: { say 1 }", "(labeled FOO (block (call say (int 1))))"),
		TreeCase("FOO:\nfor @a { }", "(labeled FOO (for (var @a) (block)))"),
		// A label hides a type of its name from the declaration on.
		TreeCase("Int: for @a { next Int }", "(labeled Int (for (var @a) (block (call next (label Int)))))"),
		// A nested scope may use the name again.
		TreeCase(
			"FOO: for @a { FOO: for @a { last FOO } }",
			"(labeled FOO (for (var @a) (block (labeled FOO (for (var @a) (block (call last (label FOO))))))))"),
		// The loop words are calls without arguments when nothing follows them.
		TreeCase("for @a { next }", "(for (var @a) (block (call next)))"),
		TreeCase("for @a { last }", "(for (var @a) (block (call last)))"),
		TreeCase("for @a { redo }", "(for (var @a) (block (call redo)))"),
		TreeCase("for @a { next if $x }", "(for (var @a) (block (mod (call next) (if (var $x)))))"),
		// Outside the scope of the label the name is an ordinary unknown routine.
		TreeCase("{ FOO: say 1 }\nnext FOO", "(block (labeled FOO (call say (int 1))))\n(call next (call FOO))"),
	]

	@Test("a label in front of a statement wraps it, and a use of the name inside is a label term", arguments: LabelParserTests.treeCases)
	func labels(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node of a statement keeps its labels in source order and covers them")
	func labelNodes() throws {
		let parsed = try parsedStatements("A: B: for @a { }")
		let statement = try #require(parsed.first)
		#expect(statement.labels.map(\.name) == ["A", "B"])
		#expect(statement.range.lowerBound == 0)
		let first = try #require(statement.labels.first)
		#expect(first.nameRange == SourceRange(0, 1))
		#expect(first.range == SourceRange(0, 2))
		#expect(try #require(parsedStatements("say 1").first).labels.isEmpty)
	}

	@Test("a label is declared in the scope its statement stands in, before the statement is read")
	func declaration() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse("FOO: for @a { BAR: say 1 }", environment: environment)
		#expect(environment.declaredLabels.map(\.label.name) == ["FOO", "BAR"])
		#expect(environment.declaredLabels.map(\.depth) == [1, 2])
	}

	@Test("a second label of the same name in one scope is a redeclaration, reported past the colon")
	func redeclaration() {
		for code in ["FOO: for @a { }\nFOO: for @a { }", "FOO: say 1; FOO: say 2"] {
			let rejected = failure(of: code, declared: syntaxVariables)
			#expect(rejected?.typeName == "X::Redeclaration", "parsing \(code.debugDescription)")
			#expect(rejected?.primary.message == "Redeclaration of symbol 'FOO'.", "parsing \(code.debugDescription)")
		}
	}

	@Test("a label does not clash with a variable of its name")
	func labelAndVariable() throws {
		_ = try tree("my $FOO; FOO: say 1", declared: syntaxVariables)
	}

	@Test("a name that stands for a package is never a label term, though it may be declared as one")
	func pseudoPackage() throws {
		let statements = try parsedStatements("OUTER: for @a { next OUTER }")
		#expect(try #require(statements.first).labels.map(\.name) == ["OUTER"])
		let text = try tree("OUTER: for @a { next OUTER }", declared: syntaxVariables)
		#expect(text == "(labeled OUTER (for (var @a) (block (call next (type OUTER)))))")
	}
}

// MARK: - CATCH, CONTROL, when, default

@Suite("Parser: handlers, when and default")
struct HandlerParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("CATCH { }", "(CATCH (block))"),
		TreeCase("CONTROL { }", "(CONTROL (block))"),
		TreeCase("CATCH { default { say 1 } }", "(CATCH (block (default (block (call say (int 1))))))"),
		TreeCase("CATCH { when 1 { say 2 } }", "(CATCH (block (when (int 1) (block (call say (int 2))))))"),
		TreeCase("CATCH { when Int { }; default { } }", "(CATCH (block (when (type Int) (block)) (default (block))))"),
		TreeCase("CONTROL { default { } }", "(CONTROL (block (default (block))))"),
		TreeCase("{ die; CATCH { default { } } }", "(block (call die) (CATCH (block (default (block)))))"),
		TreeCase("CATCH { default { say 1 } }\nsay 2", "(CATCH (block (default (block (call say (int 1))))))\n(call say (int 2))"),
		TreeCase("{ CATCH { }; CONTROL { } }", "(block (CATCH (block)) (CONTROL (block)))"),
		TreeCase("when $x { }", "(when (var $x) (block))"),
		TreeCase("when 'a' { say 1 }", #"(when (str "a") (block (call say (int 1))))"#),
		TreeCase("when $x < 3 { }", "(when (chain (var $x) < (int 3)) (block))"),
		TreeCase("default { say 1 }", "(default (block (call say (int 1))))"),
		TreeCase("for @a { when 1 { say 1 }; default { say 2 } }",
			"(for (var @a) (block (when (int 1) (block (call say (int 1)))) (default (block (call say (int 2))))))"),
		// Handlers may stand in nested blocks: each scope has its own.
		TreeCase("{ CATCH { }; { CATCH { } } }", "(block (CATCH (block)) (block (CATCH (block))))"),
	]

	@Test("CATCH and CONTROL are statements holding a block, and when and default hold a block of their own", arguments: HandlerParserTests.treeCases)
	func handlers(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the nodes tell the kind of the handler and the condition of when")
	func nodes() throws {
		let parsed = try parsedStatements("CATCH { }\nCONTROL { }\nwhen 1 { }\ndefault { }")
		guard parsed.count == 4,
			case .handler(let first) = parsed[0].kind, case .handler(let second) = parsed[1].kind,
			case .when(let third) = parsed[2].kind, case .when(let fourth) = parsed[3].kind
		else {
			Issue.record("unexpected statements")
			return
		}
		#expect(first.kind == .catch)
		#expect(second.kind == .control)
		#expect(first.keywordRange == SourceRange(0, 5))
		#expect(third.condition != nil)
		#expect(fourth.condition == nil)
	}

	@Test("the block of a handler opens a scope of the handler kind")
	func handlerScope() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse("CATCH { }\nCONTROL { }", environment: environment)
		#expect(environment.openedKinds == [.handler, .handler])
		#expect(environment.depth == 1)
	}

	@Test("a second handler of a kind in one scope is an error naming the kind, at the first block")
	func multipleHandlers() {
		for kind in ["CATCH", "CONTROL"] {
			let rejected = failure(of: "{ \(kind) { }; \(kind) { } }")
			#expect(rejected?.typeName == "X::Phaser::Multiple", "\(kind)")
			#expect(rejected?.primary.message == "Only one \(kind) block is allowed", "\(kind)")
			#expect(rejected?.primary.column == 3, "\(kind)")
		}
		// A scope of its own may have one again.
		_ = try? tree("{ CATCH { }; { CATCH { } } }")
	}

	@Test("a handler keyword followed by something that is not a block is an error", arguments: ["CATCH 5", "CONTROL 5", "default 5"])
	func handlerWithoutBlock(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .missing(what: "block"), "parsing \(code)")
	}

	@Test("whitespace is required after the keyword", arguments: ["CATCH{ }", "CONTROL{ }", "default{ }"])
	func keywordNeedsWhitespace(code: String) {
		let rejected = failure(of: code)
		let keyword = code.prefix { $0 != "{" }
		#expect(rejected?.primary.kind == .adHoc(payload: "Whitespace required after keyword '\(keyword)'"), "parsing \(code)")
	}

	@Test("a when written like a call is a group of errors, as for the other keywords")
	func whenAsFunction() {
		let rejected = failure(of: "when(1) { }")
		#expect(rejected?.typeName == "X::Comp::Group")
		#expect(rejected?.sorrows.first?.typeName == "X::Syntax::KeywordAsFunction")
	}

	@Test("a when with parameters is not implemented yet")
	func whenWithParameters() {
		#expect(failure(of: "when 1 -> $t { }")?.typeName == "X::NYI")
	}

	@Test("the phasers of other constructs are not implemented yet", arguments: ["QUIT { }", "CLOSE { }", "DOC BEGIN { }"])
	func otherPhasers(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}
}

// MARK: - BEGIN and INIT

@Suite("Parser: BEGIN and INIT")
struct CompileTimePhaserParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("BEGIN { say 1 }", "(BEGIN (block (call say (int 1))))"),
		TreeCase("INIT { say 1 }", "(INIT (block (call say (int 1))))"),
		TreeCase("BEGIN say 1", "(BEGIN (call say (int 1)))"),
		TreeCase("INIT say 1", "(INIT (call say (int 1)))"),
		TreeCase("my $y = BEGIN 5", "(my $y (= (BEGIN (int 5))))"),
		TreeCase("say 0; BEGIN say 1", "(call say (int 0))\n(BEGIN (call say (int 1)))"),
	]

	@Test("BEGIN and INIT take a block or a statement, as END does", arguments: CompileTimePhaserParserTests.treeCases)
	func phasers(_ testCase: TreeCase) throws {
		let actual = try tree(testCase.code)
		#expect(actual.contains("BEGIN") || actual.contains("INIT"))
		#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}

	@Test("every BEGIN is handed to the environment once, as soon as it was read, and the answer is kept in the node")
	func environmentIsAsked() throws {
		let environment = TestEnvironment()
		environment.answersCompileTimeCalls = true
		let program = try Parser.parse("BEGIN { say 1 }\nINIT { say 2 }\nBEGIN say 3", environment: environment)
		#expect(environment.compileTimeCalls.count == 2)
		#expect(environment.compileTimeCalls.map(\.phaser.keyword) == [.begin, .begin])
		#expect(environment.compileTimeCalls[0].range == SourceRange(0, 15))
		let values: [CompileTimeValueID?] = program.statements.map { statement in
			guard case .expression(let expression) = statement.kind, case .statementPrefix(let prefix) = expression.kind else {
				return nil
			}
			return prefix.compileTimeValue
		}
		// The INIT in the middle was not handed over: it has no value.
		#expect(values == [CompileTimeValueID(1), nil, CompileTimeValueID(2)])
	}

	@Test("an environment that runs nothing leaves the value of BEGIN empty, and INIT never has one")
	func noAnswer() throws {
		let environment = TestEnvironment()
		let program = try Parser.parse("BEGIN { 1 }\nINIT { 2 }", environment: environment)
		for statement in program.statements {
			guard case .expression(let expression) = statement.kind, case .statementPrefix(let prefix) = expression.kind else {
				Issue.record("expected a statement prefix")
				continue
			}
			#expect(prefix.compileTimeValue == nil)
		}
		#expect(environment.compileTimeCalls.count == 1)
	}

	@Test("the environment is asked before the text after the construct is read, so a later error comes second")
	func askedBeforeLaterText() {
		let environment = TestEnvironment()
		let result = Result { try Parser.parse("BEGIN { 1 }\n)", environment: environment) }
		#expect((try? result.get()) == nil)
		#expect(environment.compileTimeCalls.count == 1)
	}

	@Test("a BEGIN or INIT with nothing after the terminator is a missing block or statement", arguments: ["BEGIN ;", "INIT ;"])
	func missingBody(code: String) {
		#expect(failure(of: code)?.primary.kind == .missing(what: "block or statement"), "parsing \(code)")
	}

	@Test("a BEGIN glued to nothing needs whitespace after the keyword")
	func keywordAlone() {
		#expect(failure(of: "BEGIN")?.primary.kind == .adHoc(payload: "Whitespace required after keyword 'BEGIN'"))
	}
}

// MARK: - Method calls on the topic

@Suite("Parser: method calls on the topic")
struct TopicMethodParserTests {
	static let sameAsExplicit: [TreeCase] = [
		TreeCase(".say", "$_.say"),
		TreeCase(".chars", "$_.chars"),
		TreeCase(".uc.lc", "$_.uc.lc"),
		TreeCase(".push(1, 2)", "$_.push(1, 2)"),
		TreeCase(".push: 1, 2", "$_.push: 1, 2"),
		TreeCase(".[0]", "$_[0]"),
		TreeCase(".()", "$_()"),
		TreeCase(".[0].say", "$_[0].say"),
		TreeCase(".chars + 1", "$_.chars + 1"),
		TreeCase("say .chars", "say $_.chars"),
		TreeCase("say(.chars)", "say($_.chars)"),
	]

	@Test("a method call on the topic gives the tree of the same call on $_", arguments: TopicMethodParserTests.sameAsExplicit)
	func sameTree(_ testCase: TreeCase) throws {
		let topic = try tree(testCase.code, declared: syntaxVariables)
		let explicit = try tree(testCase.tree, declared: syntaxVariables)
		#expect(topic == explicit, "parsing \(testCase.code)")
	}

	@Test("the tree of a plain call on the topic is a method node on $_")
	func plainTree() throws {
		#expect(try tree(".say") == "(method say (var $_))")
		#expect(try tree(".uc.lc") == "(method lc (method uc (var $_)))")
	}

	@Test("braces holding a call on the topic are a block: the topic is used")
	func braceIsBlock() throws {
		#expect(try tree("{ .chars }") == "(block (method chars (var $_)))")
		#expect(try tree("for @a { .say }", declared: syntaxVariables) == "(for (var @a) (block (method say (var $_))))")
	}

	@Test("a handler that calls a method on the topic parses")
	func handlerWithTopicCalls() throws {
		#expect(try tree("CATCH { default { .rethrow } }") == "(CATCH (block (default (block (method rethrow (var $_))))))")
		#expect(try tree("CATCH { default { .resume } }") == "(CATCH (block (default (block (method resume (var $_))))))")
	}

	@Test("a dot followed by a digit is a number, not a method call")
	func numberAfterDot() throws {
		#expect(try tree(".5") == "(rat 0.5)")
	}

	@Test("the marks after the dot apply to the topic as well", arguments: [
		TreeCase(".?abs", "(method? abs (var $_))"),
		TreeCase(".+abs", "(method+ abs (var $_))"),
		TreeCase(".*abs", "(method* abs (var $_))"),
	])
	func markedCalls(_ testCase: TreeCase) throws {
		#expect(try tree(testCase.code) == testCase.tree)
	}
}

// MARK: - Qualified names

@Suite("Parser: qualified type names")
struct QualifiedNameParserTests {
	@Test("a qualified name the environment knows as a type is one type term")
	func typeTerm() throws {
		#expect(try tree("X::AdHoc") == "(type X::AdHoc)")
		#expect(try tree("CX::Warn") == "(type CX::Warn)")
	}

	@Test("a qualified type takes the postfixes of any term")
	func postfixes() throws {
		let qualified = try tree("X::AdHoc.new(payload => 1)", declared: syntaxVariables)
		let plain = try tree("Int.new(payload => 1)", declared: syntaxVariables)
		#expect(qualified == plain.replacing("(type Int)", with: "(type X::AdHoc)"))
	}

	@Test("a qualified type is a condition of when and the right side of a smartmatch")
	func inConditions() throws {
		#expect(try tree("when X::AdHoc { }") == "(when (type X::AdHoc) (block))")
		let qualified = try tree("$x ~~ CX::Warn", declared: syntaxVariables)
		let plain = try tree("$x ~~ Int", declared: syntaxVariables)
		#expect(qualified == plain.replacing("(type Int)", with: "(type CX::Warn)"))
	}

	@Test("a handler may name a qualified type", arguments: [
		TreeCase("CATCH { when X::AdHoc { } }", "(CATCH (block (when (type X::AdHoc) (block))))"),
		TreeCase("CONTROL { when CX::Warn { } }", "(CONTROL (block (when (type CX::Warn) (block))))"),
	])
	func inHandlers(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a name ending in colons is not implemented yet", arguments: ["Foo::"])
	func notImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a qualified name the environment does not know as a type is a call")
	func unknownQualifiedNameIsCall() throws {
		#expect(try tree("Foo::Bar") == "(call Foo::Bar)")
	}
}
