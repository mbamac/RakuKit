// Tests of the parser for routines, calls, blocks used as values and the
// statement prefixes `try` and `END`: the shape of the tree, what the
// environment is told and in which order, and the constructs that are
// refused on purpose.

import RakuKitSyntax
import Testing

private struct UnexpectedShape: Error {}

private func expectTree(
	_ testCase: TreeCase, declared: [String] = commonVariables, sourceLocation: SourceLocation = #_sourceLocation
) throws {
	let actual = try tree(testCase.code, declared: declared)
	#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)", sourceLocation: sourceLocation)
}

/// The first statement of a program, which must be an expression.
private func firstExpression(_ code: String, environment: TestEnvironment = TestEnvironment(declared: commonVariables)) throws -> Expr {
	let program = try Parser.parse(code, environment: environment)
	let statement = try #require(program.statements.first)
	guard case .expression(let expression) = statement.kind else {
		Issue.record("not an expression statement: \(program.treeDescription)")
		throw UnexpectedShape()
	}
	return expression
}

private func routine(_ code: String, environment: TestEnvironment = TestEnvironment(declared: commonVariables)) throws -> RoutineDeclaration {
	let expression = try firstExpression(code, environment: environment)
	guard case .routine(let declaration) = expression.kind else {
		Issue.record("not a routine: \(expression)")
		throw UnexpectedShape()
	}
	return declaration
}

// MARK: - Routine declarations

@Suite("Parser: routine declarations")
struct RoutineDeclarationParserTests {
	@Test("a routine declaration is a term with name, signature and body", arguments: [
		TreeCase(
			"sub ok($num) { say \"ok $num\" }",
			#"(sub ok (sig (param $num)) (block (call say (interp "ok " (var $num)))))"#),
		TreeCase("sub ok_auto { ++$a }", "(sub ok_auto (block (prefix ++ (var $a))))"),
		TreeCase("sub f() { }", "(sub f (sig) (block))"),
		TreeCase("sub f($x, $y) { $x }", "(sub f (sig (param $x) (param $y)) (block (var $x)))"),
		TreeCase("multi sub foo ($x) { }", "(multi sub foo (sig (param $x)) (block))"),
		TreeCase("multi foo(Int $x, $y) { }", "(multi sub foo (sig (param Int $x) (param $y)) (block))"),
		TreeCase("my sub f { 1 }", "(my sub f (block (int 1)))"),
		TreeCase("sub { 1 }", "(sub (block (int 1)))"),
		TreeCase("sub f($) { }", "(sub f (sig (param anonymous)) (block))"),
		TreeCase("sub f(@) { }", "(sub f (sig (param @)) (block))"),
		TreeCase("sub f(Int) { }", "(sub f (sig (param Int anonymous)) (block))"),
		TreeCase("sub f($a) { $a }\nsub g { 2 }", "(sub f (sig (param $a)) (block (var $a)))\n(sub g (block (int 2)))"),
		TreeCase("my $f = sub { 1 }", "(my $f (= (sub (block (int 1)))))"),
	])
	func trees(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a routine that wrote no signature differs from one with an empty signature")
	func signaturePresence() throws {
		let none = try routine("sub f { }")
		let empty = try routine("sub f() { }")
		#expect(none.signature == nil)
		#expect(empty.signature?.parameters.isEmpty == true)
	}

	@Test("a parameter written as a plain variable is positional and required")
	func plainParameter() throws {
		let declaration = try routine("sub f(Int $x, $y) { }")
		let parameters = try #require(declaration.signature?.parameters)
		#expect(parameters.count == 2)
		#expect(parameters[0].kind == .positional)
		#expect(parameters[0].type?.name.text == "Int")
		#expect(parameters[0].variable?.text == "$x")
		#expect(parameters[0].isOptional == false)
		#expect(parameters[0].defaultValue == nil)
		#expect(parameters[0].traits.isEmpty)
		#expect(parameters[1].type == nil)
		#expect(parameters[1].variable?.text == "$y")
	}

	@Test("a parameter without a variable is anonymous")
	func anonymousParameter() throws {
		let bare = try routine("sub f($) { }")
		#expect(bare.signature?.parameters.first?.variable == nil)
		let typed = try routine("sub f(Int) { }")
		#expect(typed.signature?.parameters.first?.variable == nil)
		#expect(typed.signature?.parameters.first?.type?.name.text == "Int")
	}

	@Test("the declarator and the multiplicity are recorded")
	func declaratorAndMultiplicity() throws {
		let plain = try routine("sub f { }")
		#expect(plain.scope == nil)
		#expect(plain.multiplicity == .single)
		#expect(plain.name?.text == "f")
		let lexical = try routine("my sub f { }")
		#expect(lexical.scope == .my)
		let package = try routine("our sub f { }")
		#expect(package.scope == .our)
		let multi = try routine("multi sub f { }")
		#expect(multi.multiplicity == .multi)
		let multiShort = try routine("multi f { }")
		#expect(multiShort.multiplicity == .multi)
		let anonymous = try routine("sub { }")
		#expect(anonymous.name == nil)
		#expect(anonymous.nameRange == nil)
	}

	@Test("the scope of the body is the one opened in front of the signature")
	func bodyScope() throws {
		let environment = TestEnvironment(declared: commonVariables)
		let declaration = try routine("sub f($p) { $p }", environment: environment)
		#expect(environment.openedScopes == [declaration.body.scope])
		#expect(environment.openedKinds == [.routine])
		#expect(environment.depth == 1)
	}

	@Test("a named routine is declared in the enclosing scope before the routine scope opens")
	func declaredInEnclosingScope() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try routine("sub f($p) { }", environment: environment)
		let symbols = environment.declaredRoutines
		#expect(symbols.count == 1)
		#expect(symbols.first?.name.text == "f")
		#expect(symbols.first?.scope == .my)
		#expect(symbols.first?.multiplicity == .single)
		#expect(environment.classify(Name("f")) == .routine)
	}

	@Test("declarators and multiplicity reach the environment")
	func declarationSymbols() throws {
		let package = TestEnvironment(declared: commonVariables)
		_ = try routine("our sub f { }", environment: package)
		#expect(package.declaredRoutines.first?.scope == .our)
		let multi = TestEnvironment(declared: commonVariables)
		_ = try routine("multi sub f { }", environment: multi)
		#expect(multi.declaredRoutines.first?.multiplicity == .multi)
		let lexical = TestEnvironment(declared: commonVariables)
		_ = try routine("my sub f { }", environment: lexical)
		#expect(lexical.declaredRoutines.first?.scope == .my)
	}

	@Test("an anonymous routine is not declared")
	func anonymousIsNotDeclared() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try routine("sub { 1 }", environment: environment)
		#expect(environment.declaredRoutines.isEmpty)
		#expect(environment.openedKinds == [.routine])
	}

	@Test("a parameter is visible in the body and nowhere else")
	func parameterScope() throws {
		_ = try tree("sub f($p) { $p }", declared: [])
		let outside = failure(of: "sub f($p) { 1 }\nsay $p", declared: [])
		#expect(outside?.primary.kind == .undeclared(what: "Variable", symbol: "$p"))
	}

	@Test("a routine can call itself")
	func recursion() throws {
		try expectTree(
			TreeCase("sub f($n) { f $n }", "(sub f (sig (param $n)) (block (call f (var $n))))"), declared: [])
	}

	@Test("a routine declared inside a block is not visible after it")
	func routineEndsWithItsBlock() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse("{ sub f { 1 } }", environment: environment)
		#expect(environment.classify(Name("f")) == .unknown)
	}
}

// MARK: - Calls

@Suite("Parser: calls of routines and values")
struct CallParserTests {
	@Test("a declared routine is called with its name alone, with parentheses or as a list operator", arguments: [
		TreeCase("sub ok_auto { ++$a }\nok_auto;", "(sub ok_auto (block (prefix ++ (var $a))))\n(call ok_auto)"),
		TreeCase("sub ok($n) { }\nok 2", "(sub ok (sig (param $n)) (block))\n(call ok (int 2))"),
		TreeCase("sub ok($n) { }\nok(2)", "(sub ok (sig (param $n)) (block))\n(call ok (int 2))"),
		TreeCase("ok 2", "(call ok (int 2))"),
		TreeCase("ok;", "(call ok)"),
		TreeCase("ok(1); ok 2", "(call ok (int 1))\n(call ok (int 2))"),
		TreeCase("return 5", "(call return (int 5))"),
		TreeCase("return", "(call return)"),
		TreeCase("die", "(call die)"),
		TreeCase("die 'x'", #"(call die (str "x"))"#),
		TreeCase("foo -1", "(call foo (prefix - (int 1)))"),
		TreeCase("foo 'a', ;", #"(call foo (str "a"))"#),
		TreeCase("my $r = foo 1 and say 'and'", #"(infix and (my $r (= (call foo (int 1)))) (call say (str "and")))"#),
	])
	func routineCalls(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a list operator inside an expression takes the rest of the list", arguments: [
		TreeCase("say 'ok ', 10*say 'ok 9'", #"(call say (str "ok ") (infix * (int 10) (call say (str "ok 9"))))"#),
		TreeCase("say 1 + foo 2", "(call say (infix + (int 1) (call foo (int 2))))"),
		TreeCase("say foo 1, 2 + 3", "(call say (call foo (int 1) (infix + (int 2) (int 3))))"),
	])
	func nestedListOperators(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a value in a variable is called with parentheses or a dot and parentheses", arguments: [
		TreeCase("$x(1, 2)", "(invoke (var $x) (int 1) (int 2))"),
		TreeCase("$x()", "(invoke (var $x))"),
		TreeCase("$x.()", "(invoke (var $x))"),
		TreeCase("$x(1)(2)", "(invoke (invoke (var $x) (int 1)) (int 2))"),
		TreeCase("{ 42 }()", "(invoke (block (int 42)))"),
		TreeCase("sub f { }\nf()()", "(sub f (block))\n(invoke (call f))"),
	])
	func invocations(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a call keeps the node kind the generator relies on")
	func invocationNode() throws {
		let expression = try firstExpression("$x(1, 2)")
		guard case .invocation(let invocation) = expression.kind else {
			Issue.record("not an invocation: \(expression)")
			return
		}
		guard case .variable(let callee) = invocation.callee.kind else {
			Issue.record("the callee is not a variable: \(invocation.callee)")
			return
		}
		#expect(callee.text == "$x")
	}

	@Test("a less-than sign after a routine name starts a word list, not a comparison")
	func lessThanAfterRoutine() {
		let rejected = failure(of: "foo < 20")
		#expect(rejected?.primary.typeName == "X::Comp::FailGoal")
	}
}

// MARK: - Blocks as values

@Suite("Parser: blocks as values and statement prefixes")
struct BlockValueParserTests {
	@Test("braces in the place of a term are a block value", arguments: [
		TreeCase("my $x = { 42 }", "(my $x (= (block (int 42))))"),
		TreeCase("{ 42 }.say", "(method say (block (int 42)))"),
		TreeCase("{ 1 } + 1", "(infix + (block (int 1)) (int 1))"),
		TreeCase("my $c = { say 1 }", "(my $c (= (block (call say (int 1)))))"),
		TreeCase("say { 1 }", "(call say (block (int 1)))"),
	])
	func blockValues(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("braces that start a statement and stand alone run where they are")
	func bareBlockStatement() throws {
		#expect(try tree("{ say 1 }") == "(block (call say (int 1)))")
		let program = try Parser.parse("{ say 1 }", environment: TestEnvironment(declared: commonVariables))
		guard case .block? = program.statements.first?.kind else {
			Issue.record("the statement is not a block: \(program.treeDescription)")
			return
		}
	}

	@Test("braces that start a statement and are followed by an operator or a postfix make a value")
	func blockStartingAnExpression() throws {
		let program = try Parser.parse("{ 42 }.say", environment: TestEnvironment(declared: commonVariables))
		guard case .expression? = program.statements.first?.kind else {
			Issue.record("the statement is not an expression: \(program.treeDescription)")
			return
		}
	}

	@Test("try and END take a block or the rest of the statement", arguments: [
		TreeCase("try { die }", "(try (block (call die)))"),
		TreeCase("try die \"x\"", #"(try (call die (str "x")))"#),
		TreeCase("try 5 or 7", "(try (infix or (int 5) (int 7)))"),
		TreeCase("my $x = try { 5 } + 1", "(my $x (= (infix + (try (block (int 5))) (int 1))))"),
		TreeCase("END { say 1 }", "(END (block (call say (int 1))))"),
		TreeCase("END { say 1 }\nsay 2", "(END (block (call say (int 1))))\n(call say (int 2))"),
		TreeCase("try { die 'x' }\nsay 1", #"(try (block (call die (str "x"))))"# + "\n(call say (int 1))"),
	])
	func statementPrefixes(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the body of try and END is a block with a scope of its own")
	func prefixBodyScope() throws {
		let environment = TestEnvironment(declared: commonVariables)
		let expression = try firstExpression("try { 1 }", environment: environment)
		guard case .statementPrefix(let prefix) = expression.kind,
			case .block(let block) = prefix.body
		else {
			Issue.record("not a try block: \(expression)")
			return
		}
		#expect(prefix.keyword == .`try`)
		#expect(environment.openedScopes == [block.scope])
		#expect(environment.openedKinds == [.block])

		let phaserEnvironment = TestEnvironment(declared: commonVariables)
		let phaser = try firstExpression("END { 1 }", environment: phaserEnvironment)
		guard case .statementPrefix(let end) = phaser.kind else {
			Issue.record("not an END block: \(phaser)")
			return
		}
		#expect(end.keyword == .end)
	}

	@Test("try without a block carries a statement")
	func tryStatement() throws {
		let expression = try firstExpression("try die 'x'")
		guard case .statementPrefix(let prefix) = expression.kind, case .statement = prefix.body else {
			Issue.record("not a try statement: \(expression)")
			return
		}
	}

	@Test("the exception and match variables are always declared", arguments: [
		TreeCase("$!", "(var $!)"),
		TreeCase("~$/", "(prefix ~ (var $/))"),
		TreeCase("!$!", "(prefix ! (var $!))"),
		TreeCase("$! eq 'x'", #"(chain (var $!) eq (str "x"))"#),
		TreeCase(#""e=$!""#, #"(interp "e=" (var $!))"#),
		TreeCase(#""m=$/!""#, #"(interp "m=" (var $/) "!")"#),
	])
	func specialVariables(_ testCase: TreeCase) throws {
		try expectTree(testCase, declared: [])
	}

	@Test("a keyword with no space before the brace is an error", arguments: [("try{ 1 }", "try"), ("END{ }", "END"), ("try;", "try")])
	func whitespaceAfterKeyword(code: String, keyword: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.typeName == "X::Comp::AdHoc", "parsing \(code)")
		#expect(
			rejected?.primary.message.contains("Whitespace required after keyword '\(keyword)'") == true,
			"parsing \(code)")
	}
}

// MARK: - Errors

@Suite("Parser: errors in routines and blocks")
struct RoutineErrorTests {
	@Test("a parameter whose type is no known type is an error pointing at the type")
	func invalidParameterType() {
		let rejected = failure(of: "sub f(Foo $x) { }")
		#expect(rejected?.primary.kind == .invalidParameterType(typename: "Foo"))
		#expect(rejected?.typeName == "X::Parameter::InvalidType")
		#expect(rejected?.primary.position == 6)
	}

	@Test("a routine without a block is an error", arguments: ["sub f", "sub f($a { }"])
	func missingBlock(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .missing(what: "block"), "parsing \(code)")
	}

	@Test("a multi routine needs a name")
	func anonymousMulti() {
		let rejected = failure(of: "multi sub { }")
		#expect(rejected?.typeName == "X::Anon::Multi")
	}

	@Test("text after the closing brace of a routine on the same line is an error")
	func strangeTextAfterRoutine() {
		let rejected = failure(of: "sub f { 1 } say 2")
		#expect(rejected?.primary.kind == .confused(reason: "Strange text after block (missing semicolon or comma?)"))
	}

	@Test("a brace pair that holds nothing or a pair is a hash, one that holds anything else is a block", arguments: [
		TreeCase("my $c = {}", "(my $c (= (hash)))"),
		TreeCase("my $c = { 1 => 2 }", "(my $c (= (hash (infix => (int 1) (int 2)))))"),
		TreeCase("my $c = { 1 }", "(my $c (= (block (int 1))))"),
	])
	func hashComposer(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a parameter that is a hash takes the whole hash")
	func hashParameter() throws {
		try expectParsed(TreeCase("sub f(%h) { }", "(sub f (sig (param %h)) (block))"))
	}

	@Test("an unclosed argument list names the construct and the missing delimiter")
	func unclosedArguments() {
		let rejected = failure(of: "$x(1")
		#expect(rejected?.primary.kind == .failGoal(dba: "argument list", goal: "')'", lineReal: 1))
	}

	@Test("signatures and traits outside the supported subset are not yet implemented", arguments: [
		"sub f(\"a$x\") { }",
		"sub f(::T $a) { }", "module { }",
	])
	func notYetImplemented(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a coercion type with a definite target is accepted and says what it accepts")
	func definiteCoercionParameter() throws {
		try expectParsed(TreeCase("sub f(Int:D() $a) { }", "(sub f (sig (param Int:D(Any) $a)) (block))"))
	}

	@Test("a parameter that is a bare sigil, an unnamed named parameter or a list of parameters is accepted", arguments: [
		"sub f(:$) { }", "sub f(($a, $b)) { }", "sub f(@) { }", "sub f(%) { }", "sub f(&) { }", "sub f(*%) { }", "sub f(@ ($a, $b)) { }",
		"-> ($a, $b) { }",
	])
	func acceptedParameters(code: String) throws {
		_ = try tree(code, declared: [])
	}
}
