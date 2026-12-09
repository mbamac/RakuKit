// Tests of the phasers of a block (`ENTER`, `LEAVE`, `KEEP`, `UNDO`, `FIRST`,
// `NEXT`, `LAST`, `PRE`, `POST`), of `CHECK`, of the blocks after `will` that
// are phasers, and of a handler written in the braces of a subscript.

import RakuKitSyntax
import Testing

// MARK: - Support

private struct UnexpectedNode: Error {}

/// The phaser that is the expression of the first statement.
private func firstPhaser(_ code: String) throws -> Phaser {
	let statements = try parsedStatements(code)
	guard case .expression(let expression) = try #require(statements.first).kind,
		case .phaser(let phaser) = expression.kind
	else {
		Issue.record("not a phaser: \(code)")
		throw UnexpectedNode()
	}
	return phaser
}

// MARK: - Forms

@Suite("Parser: phasers of a block")
struct PhaserParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("ENTER { say 1 }", "(phaser ENTER (block (call say (int 1))))"),
		TreeCase("LEAVE say 1", "(phaser LEAVE (call say (int 1)))"),
		TreeCase("ENTER say 1 if $x", "(phaser ENTER (mod (call say (int 1)) (if (var $x))))"),
		TreeCase("my $y = ENTER 5", "(my $y (= (phaser ENTER (int 5))))"),
		TreeCase("UNDO { }\nsay 1", "(phaser UNDO (block))\n(call say (int 1))"),
		TreeCase("PRE { 1 }", #"(phaser PRE (block (int 1)) "{ 1 }")"#),
		TreeCase("POST { 1 }", #"(phaser POST (arrow (sig (param $_ is raw)) (block (int 1))) "{ 1 }")"#),
		TreeCase("KEEP say 1", "(phaser KEEP (arrow (sig (param $_ is raw)) (block (call say (int 1)))))"),
		TreeCase("ENTER => 1", "(pair ENTER (int 1))"),
	]

	@Test("a phaser takes a block or a statement and is a term", arguments: PhaserParserTests.treeCases)
	func forms(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("every phase has its keyword", arguments: BlockPhase.allCases)
	func keywords(phase: BlockPhase) throws {
		let phaser = try firstPhaser("\(phase.rawValue) { }")
		#expect(phaser.phase == phase)
		#expect(phaser.keywordRange == SourceRange(0, phase.rawValue.unicodeScalars.count))
		let program = try Parser.parse("\(phase.rawValue) { }", environment: TestEnvironment())
		#expect(program.phases == BlockPhaseSet(phase))
	}

	@Test("only POST and KEEP get a block with a topic of their own", arguments: BlockPhase.allCases)
	func topicBlocks(phase: BlockPhase) throws {
		let withBlock = try firstPhaser("\(phase.rawValue) { 1 }")
		let withStatement = try firstPhaser("\(phase.rawValue) 1")
		let expectsTopic = phase == .post || phase == .keep
		#expect(phase.hasOutcomeTopic == expectsTopic)
		if expectsTopic {
			guard case .topicBlock(let first) = withBlock.body, case .topicBlock(let second) = withStatement.body else {
				Issue.record("\(phase.rawValue) without a topic block")
				return
			}
			#expect(first.signature.parameters.count == 1)
			#expect(first.signature.parameters.first?.variable?.text == "$_")
			#expect(second.signature.parameters.first?.variable?.text == "$_")
			#expect(second.body.statements.count == 1)
		} else {
			guard case .block = withBlock.body, case .statement = withStatement.body else {
				Issue.record("\(phase.rawValue) with an unexpected body")
				return
			}
		}
	}

	@Test("a statement after POST and KEEP stands in a scope of its own, after any other phaser in the scope around")
	func statementScopes() throws {
		let keep = TestEnvironment()
		_ = try Parser.parse("KEEP say 1", environment: keep)
		#expect(keep.openedKinds == [.block])
		#expect(keep.declarationLog == ["param $_"])
		let leave = TestEnvironment()
		_ = try Parser.parse("LEAVE my $v = 1; say $v", environment: leave)
		#expect(leave.openedKinds.isEmpty)
	}

	@Test("PRE and POST carry the text of their condition, the others carry none")
	func conditionText() throws {
		#expect(try firstPhaser("PRE { $x < 5 }").conditionText == "{ $x < 5 }")
		#expect(try firstPhaser("POST { $_ > 4 }").conditionText == "{ $_ > 4 }")
		#expect(try firstPhaser("POST $_ < 5 ;").conditionText == "$_ < 5")
		#expect(try firstPhaser("PRE   $x == 4").conditionText == "$x == 4")
		#expect(try firstPhaser("PRE {\n\t$x\n}").conditionText == "{\n\t$x\n}")
		#expect(try firstPhaser("LEAVE { 1 }").conditionText == nil)
		#expect(try firstPhaser("KEEP 1").conditionText == nil)
	}

	@Test("the expression goes on after a block and ends with a statement")
	func termForms() throws {
		let afterBlock = try tree("say ENTER { 1 } + 2")
		#expect(afterBlock == "(call say (infix + (phaser ENTER (block (int 1))) (int 2)))")
		let list = try firstPhaser("ENTER 1, 2")
		guard case .statement(let statement) = list.body, case .expression(let expression) = statement.kind,
			case .listInfix(_, let members) = expression.kind
		else {
			Issue.record("the statement after ENTER is not the whole list")
			return
		}
		#expect(members.count == 2)
	}

	@Test("with whitespace after it the word is the keyword even when the program declares the name")
	func declaredName() throws {
		let keyword = try tree("sub ENTER { 7 }; say ENTER 5")
		#expect(keyword.contains("(phaser ENTER (int 5))"))
		let name = try tree("sub ENTER { 7 }; say ENTER;")
		#expect(!name.contains("phaser"))
		let call = try tree("sub LEAVE { 7 }; LEAVE()")
		#expect(!call.contains("phaser"))
	}

	@Test("a keyword without whitespace after it is an error", arguments: [
		"ENTER", "LEAVE", "KEEP", "UNDO", "FIRST", "NEXT", "LAST", "PRE", "POST", "CHECK", "BEGIN", "INIT", "END",
	])
	func missingWhitespace(keyword: String) {
		let payload = "Whitespace required after keyword '\(keyword)'"
		#expect(failure(of: "\(keyword){ }")?.primary.kind == .adHoc(payload: payload), "\(keyword){ }")
		#expect(failure(of: "\(keyword);")?.primary.kind == .adHoc(payload: payload), "\(keyword);")
		#expect(failure(of: keyword)?.primary.kind == .adHoc(payload: payload), "\(keyword) alone")
	}

	@Test("a keyword with nothing to run is an error", arguments: BlockPhase.allCases)
	func missingBody(phase: BlockPhase) {
		#expect(failure(of: "\(phase.rawValue) ;")?.primary.kind == .missing(what: "block or statement"))
		#expect(failure(of: "(\(phase.rawValue) )")?.primary.kind == .missing(what: "block or statement"))
	}

	@Test("a phaser where no block can be entered or left is not implemented")
	func placesWithoutBlock() {
		#expect(failure(of: "sub f($p where ENTER 1) { }")?.typeName == "X::NYI")
	}
}

// MARK: - Owners

@Suite("Parser: the block a phaser belongs to")
struct PhaserOwnerParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase(
			"{ ENTER { }; LEAVE { } }", "(block (phases ENTER LEAVE) (phaser ENTER (block)) (phaser LEAVE (block)))"),
		TreeCase(
			"{ LEAVE { ENTER say 1 } }",
			"(block (phases LEAVE) (phaser LEAVE (block (phases ENTER) (phaser ENTER (call say (int 1))))))"),
		TreeCase(
			"{ LEAVE ENTER say 1 }", "(block (phases ENTER LEAVE) (phaser LEAVE (phaser ENTER (call say (int 1)))))"),
		TreeCase(
			"for 1, 2 { NEXT { }; say 1 }",
			"(for (list , (int 1) (int 2)) (block (phases NEXT) (phaser NEXT (block)) (call say (int 1))))"),
		TreeCase(
			"{ my $q will enter { } }",
			"(block (phases ENTER) (my $q (will enter (arrow (sig (param $_ is raw)) (block)))))"),
		TreeCase(
			"{ KEEP ENTER 1 }",
			"(block (phases KEEP) (phaser KEEP (arrow (sig (param $_ is raw)) (block (phases ENTER) (phaser ENTER (int 1))))))"),
	]

	@Test("a block lists the phases written directly in it", arguments: PhaserOwnerParserTests.treeCases)
	func owners(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the unit lists the phases written among its statements, not those of its blocks")
	func unitPhases() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("LEAVE say 1; (FIRST 2); if $x { UNDO { } }\nsay 3", environment: environment)
		#expect(program.phases == [.leave, .first])
		let plain = try Parser.parse("say 1; { ENTER { } }", environment: TestEnvironment())
		#expect(plain.phases.isEmpty)
	}

	@Test("a phaser in the signature of a routine belongs to the body of the routine")
	func signatureDefault() throws {
		let actual = try tree("sub f($p = ENTER 1) { }")
		#expect(actual.contains("(block (phases ENTER))"))
	}

	@Test("the set tells its phases in the order of the phases", arguments: BlockPhase.allCases)
	func setMembers(phase: BlockPhase) {
		#expect(BlockPhaseSet(phase).members == [phase])
		let all = BlockPhase.allCases.reduce(into: BlockPhaseSet()) { $0.formUnion(BlockPhaseSet($1)) }
		#expect(all.members == BlockPhase.allCases)
	}
}

// MARK: - will

@Suite("Parser: blocks after will that are phasers")
struct VariablePhaserParserTests {
	@Test("each phase after will that belongs to a block names that phase", arguments: [
		("enter", BlockPhase.enter), ("leave", .leave), ("keep", .keep), ("undo", .undo), ("first", .first),
		("next", .next), ("last", .last), ("pre", .pre),
	])
	func blockPhases(word: String, phase: BlockPhase) throws {
		let program = try Parser.parse("my $q will \(word) { 1 }", environment: TestEnvironment())
		#expect(program.phases == BlockPhaseSet(phase))
		#expect(VariablePhase(rawValue: word)?.blockPhase == phase)
		guard case .expression(let expression) = try #require(program.statements.first).kind,
			case .declaration(let declaration) = expression.kind
		else {
			Issue.record("not a declaration")
			return
		}
		#expect(declaration.traits.phasers.map(\.phase.rawValue) == [word])
	}

	@Test("the moments in the life of the program are no phase of a block", arguments: ["begin", "check", "init", "end"])
	func programPhases(word: String) {
		#expect(VariablePhase(rawValue: word) != nil)
		#expect(VariablePhase(rawValue: word)?.blockPhase == nil)
	}

	@Test("the block after will check is handed to the environment as a CHECK construct and leaves no phaser")
	func willCheck() throws {
		let environment = TestEnvironment()
		let program = try Parser.parse("my $q will check { 1 }", environment: environment)
		#expect(environment.compileTimeCalls.map(\.phaser.keyword) == [.check])
		#expect(program.phases.isEmpty)
		#expect(program.treeDescription == "(my $q)")
	}
}

// MARK: - CHECK

@Suite("Parser: CHECK")
struct CheckParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("CHECK { say 1 }", "(CHECK (block (call say (int 1))))"),
		TreeCase("CHECK say 1", "(CHECK (call say (int 1)))"),
		TreeCase("my $y = CHECK 5", "(my $y (= (CHECK (int 5))))"),
	]

	@Test("CHECK takes a block or a statement, as BEGIN does", arguments: CheckParserTests.treeCases)
	func forms(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("every CHECK is handed to the environment as soon as it was read, and the answer is kept in the node")
	func environmentIsAsked() throws {
		let environment = TestEnvironment()
		environment.answersCompileTimeCalls = true
		let program = try Parser.parse("CHECK { say 1 }\nBEGIN say 2;\nCHECK say 3", environment: environment)
		#expect(environment.compileTimeCalls.map(\.phaser.keyword) == [.check, .begin, .check])
		let values: [CompileTimeValueID?] = program.statements.map { statement in
			guard case .expression(let expression) = statement.kind, case .statementPrefix(let prefix) = expression.kind else {
				return nil
			}
			return prefix.compileTimeValue
		}
		#expect(values == [CompileTimeValueID(1), CompileTimeValueID(2), CompileTimeValueID(3)])
		#expect(program.phases.isEmpty)
	}
}

// MARK: - Routines read to their end

@Suite("Parser: routines announced to the environment")
struct RoutineCompletionParserTests {
	@Test("a routine with a name is announced once its body has been read, one without is not")
	func namedRoutines() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("sub f { 1 }\nsub { 2 }\nmy $c = sub g($p) { sub h { } }", environment: environment)
		#expect(environment.completedRoutines.map { $0.name?.text } == ["f", "h", "g"])
		#expect(environment.completedRoutines.last?.signature?.parameters.count == 1)
		// The scope of the routine is closed by the time it is announced.
		#expect(environment.depth == 1)
	}
}

// MARK: - A handler in the braces of a subscript

@Suite("Parser: a handler in the braces of a subscript")
struct SubscriptHandlerParserTests {
	@Test("the handler stands in parentheses as the key and opens the scope of a handler", arguments: ["CATCH", "CONTROL"])
	func handlerAsKey(keyword: String) throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("%h{ \(keyword) { } }", environment: environment)
		#expect(environment.openedKinds == [.handler])
		guard case .expression(let expression) = try #require(program.statements.first).kind,
			case .subscripted(let node) = expression.kind, let index = node.index,
			case .parentheses(let statements) = index.kind, case .handler(let handler) = statements.first?.kind
		else {
			Issue.record("no handler in parentheses: \(program.treeDescription)")
			return
		}
		#expect(statements.count == 1)
		#expect(handler.kind.rawValue == keyword)
	}

	@Test("the handler is one of the block around the subscript: a second one of its kind there is an error")
	func handlerOfTheBlockAround() {
		let rejected = failure(of: "{ CATCH { }; %h{ CATCH { } } }", declared: syntaxVariables)
		#expect(rejected?.typeName == "X::Phaser::Multiple")
	}

	@Test("a routine of the name called with a parenthesis is no handler")
	func callInSubscript() throws {
		let actual = try tree("%h{ CATCH() }", declared: syntaxVariables)
		#expect(!actual.contains("(CATCH (block"))
	}
}
