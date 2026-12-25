// Tests of the parser for the forms that dispatch and redispatch rest on:
// sub-signatures written without a space, `.$m`, `&?ROUTINE`, operators kept
// in variables, stubs with a message, method declarators, `anon` and `only`
// routines, the scopes of multis and redeclarations.
//
// Classes of errors come from running the language; where two writings have to
// mean the same, their trees are compared.

import RakuKitSyntax
import Testing

private let redispatchVariables = syntaxVariables + ["$m"]

private func redispatchTree(_ code: String) throws -> String {
	try tree(code, declared: redispatchVariables)
}

/// Two writings that must give the same tree.
struct EquivalentFormsCase: Sendable, CustomTestStringConvertible {
	let first: String
	let second: String

	init(_ first: String, _ second: String) {
		self.first = first
		self.second = second
	}

	var testDescription: String {
		first.debugDescription
	}
}

/// A piece of code and a part its tree must show.
struct TreePartCase: Sendable, CustomTestStringConvertible {
	let code: String
	let part: String

	init(_ code: String, _ part: String) {
		self.code = code
		self.part = part
	}

	var testDescription: String {
		code.debugDescription
	}
}

/// Code that is refused, with its class and the fields that are compared.
struct RefusedFormCase: Sendable, CustomTestStringConvertible {
	let code: String
	let typeName: String
	let fields: [String: String]

	init(_ code: String, _ typeName: String, _ fields: [String: String] = [:]) {
		self.code = code
		self.typeName = typeName
		self.fields = fields
	}

	var testDescription: String {
		code.debugDescription
	}
}

private func expectSameTree(_ testCase: EquivalentFormsCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let first = try redispatchTree(testCase.first)
	let second = try redispatchTree(testCase.second)
	#expect(first == second, "parsing \(testCase.first.debugDescription)", sourceLocation: sourceLocation)
}

private func expectPart(_ testCase: TreePartCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let shown = try redispatchTree(testCase.code)
	#expect(shown.contains(testCase.part), "parsing \(testCase.code.debugDescription): \(shown)", sourceLocation: sourceLocation)
}

private func expectRefused(_ testCase: RefusedFormCase, sourceLocation: SourceLocation = #_sourceLocation) {
	let rejected = failure(of: testCase.code, declared: redispatchVariables, sourceLocation: sourceLocation)
	#expect(rejected?.typeName == testCase.typeName, "parsing \(testCase.code)", sourceLocation: sourceLocation)
	for (name, value) in testCase.fields {
		let found = rejected?.primary.fields.first(where: { $0.name == name })?.value
		#expect(found == .string(value), "field \(name) of \(testCase.code)", sourceLocation: sourceLocation)
	}
}

private func expectAccepted(_ code: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
	_ = try Parser.parse(code, environment: TestEnvironment(declared: redispatchVariables))
}

// MARK: - Sub-signatures without a space

@Suite("Parser: sub-signatures after a capture and a slurpy")
struct RedispatchSubSignatureParserTests {
	static let sameCases: [EquivalentFormsCase] = [
		EquivalentFormsCase("sub f(|c($a, $b)) { }", "sub f(|c ($a, $b)) { }"),
		EquivalentFormsCase("sub f(|c[$a]) { }", "sub f(|c [$a]) { }"),
		EquivalentFormsCase("sub f(*[$a, *@r]) { }", "sub f(*@ [$a, *@r]) { }"),
		EquivalentFormsCase("sub f(**[$a, *@r]) { }", "sub f(**@ [$a, *@r]) { }"),
		EquivalentFormsCase("sub f(+[$a, *@r]) { }", "sub f(+@ [$a, *@r]) { }"),
	]

	@Test("a sub-signature written without a space means the same", arguments: RedispatchSubSignatureParserTests.sameCases)
	func same(_ testCase: EquivalentFormsCase) throws {
		try expectSameTree(testCase)
	}

	@Test("a sub-signature in parentheses after a star is not implemented")
	func starParentheses() {
		expectRefused(RefusedFormCase("sub f(*($a)) { }", "X::NYI"))
	}
}

// MARK: - Calls through a variable and self references

@Suite("Parser: .$m, &?ROUTINE and &?BLOCK")
struct RedispatchTermParserTests {
	static let invokeCases: [TreePartCase] = [
		TreePartCase("21.$m()", "(invoke (var $m) (int 21))"),
		TreePartCase("$x.$m", "(invoke (var $m) (var $x))"),
		TreePartCase("$x.$m: 1, 2", "(invoke (var $m) (var $x) (int 1) (int 2))"),
		TreePartCase("$x.$m(2).$m(3)", "(invoke (var $m) (invoke (var $m) (var $x) (int 2)) (int 3))"),
		TreePartCase("sub f { &?ROUTINE }", "(term &?ROUTINE)"),
		TreePartCase("{ &?BLOCK }", "(term &?BLOCK)"),
		TreePartCase("&?ROUTINE", "(term &?ROUTINE)"),
	]

	@Test("a call through a variable and the terms of the routine and block", arguments: RedispatchTermParserTests.invokeCases)
	func parts(_ testCase: TreePartCase) throws {
		try expectPart(testCase)
	}

	static let nameCases = ["my \\proto := 1; proto.foo", "my \\multi := 1; multi.WHAT"]

	@Test("a sigilless name of a declarator is a term", arguments: RedispatchTermParserTests.nameCases)
	func sigillessNames(code: String) throws {
		try expectAccepted(code)
	}
}

// MARK: - Operators as variables and parameters

@Suite("Parser: operators kept in variables")
struct RedispatchOperatorVariableParserTests {
	static let cases: [TreePartCase] = [
		TreePartCase("my &infix:<@@> = -> $a, $b { $a * $b }; 3 @@ 4", "(infix @@ (int 3) (int 4))"),
		TreePartCase("sub f(&infix:<+>) { }", "&infix:<+>"),
	]

	@Test("a variable with an operator name declares the operator", arguments: RedispatchOperatorVariableParserTests.cases)
	func declared(_ testCase: TreePartCase) throws {
		try expectPart(testCase)
	}

	@Test("the operator ends with the block that declares it")
	func scoped() {
		let rejected = failure(of: "{ my &infix:<@@> = -> $a, $b { $a }; }; 3 @@ 4")
		#expect(rejected?.primary.kind == .confused(reason: "Two terms in a row"))
	}

	@Test("an operator that was not declared is two terms in a row")
	func undeclared() {
		let rejected = failure(of: "sub f(&infix:<@@>) { 1 @@ 2 }; 3 @@ 4")
		#expect(rejected?.primary.kind == .confused(reason: "Two terms in a row"))
	}
}

// MARK: - Stubs with a message

@Suite("Parser: stubs with a message")
struct RedispatchStubParserTests {
	static let cases: [TreePartCase] = [
		TreePartCase("sub f { !!! \"x\" }", "(!!! (str \"x\"))"),
		TreePartCase("... 42", "(... (int 42))"),
		TreePartCase("??? \"x\"", "(??? (str \"x\"))"),
		TreePartCase("!!!(\"a\") ~ \"b\"", "(infix ~ (!!! (str \"a\")) (str \"b\"))"),
		TreePartCase("!!! \"a\" if 1", "(!!! (str \"a\"))"),
		TreePartCase("sub f { ... }", "(stub ...)"),
		TreePartCase("sub f { !!! }", "(stub !!!)"),
		TreePartCase("!!!()", "(stub !!!)"),
	]

	@Test("a message belongs to the stub, a modifier does not", arguments: RedispatchStubParserTests.cases)
	func stubs(_ testCase: TreePartCase) throws {
		try expectPart(testCase)
	}
}

@Suite("Parser: the stub written as one character")
struct RedispatchEllipsisParserTests {
	static let cases: [EquivalentFormsCase] = [
		EquivalentFormsCase("sub f { … }", "sub f { ... }"),
		EquivalentFormsCase("sub f { … \"x\" }", "sub f { ... \"x\" }"),
	]

	@Test("the ellipsis character means what three dots mean", arguments: RedispatchEllipsisParserTests.cases)
	func same(_ testCase: EquivalentFormsCase) throws {
		try expectSameTree(testCase)
	}

	/// The canonical symbol of the list operator of the first statement.
	private func listOperator(_ code: String) throws -> String? {
		let statement = try #require(try parsedStatements(code).first)
		guard case .expression(let expression) = statement.kind, case .listInfix(let reference, _) = expression.kind else {
			return nil
		}
		return reference.canonicalSymbol
	}

	@Test("after a term the character is the infix operator, shown as it is written")
	func infix() throws {
		let shown = try redispatchTree("1 … 5")
		#expect(shown == "(list … (int 1) (int 5))", "\(shown)")
		let dots = try #require(try listOperator("1 ... 5"))
		let character = try listOperator("1 … 5")
		#expect(character == dots)
	}
}

// MARK: - The argument of a stub

@Suite("Parser: a stub that is given a call")
struct RedispatchStubArgumentParserTests {
	static let arguments = ["X::AdHoc.new(:payload(\"mine\"))", "X::A.new", "Foo::bar()"]

	@Test("the argument of a stub is the whole call, also one that starts with a qualified name", arguments: RedispatchStubArgumentParserTests.arguments)
	func whole(argument: String) throws {
		let inner = try redispatchTree(argument)
		let shown = try redispatchTree("!!! " + argument)
		#expect(shown == "(!!! \(inner))", "\(shown)")
	}
}

// MARK: - Types announced as read

@Suite("Parser: the environment is told of a type read to its end")
struct RedispatchCompletedTypeParserTests {
	private func completed(_ code: String) throws -> [CompletedType] {
		let environment = TestEnvironment(declared: redispatchVariables)
		_ = try Parser.parse(code, environment: environment)
		return environment.completedTypes
	}

	static let classCases: [(code: String, isStub: Bool)] = [
		("class C { }", false),
		("class C { ... }", true),
		("class C { !!! }", true),
		("class C { ??? }", true),
		("class C { … }", true),
		("class C { ... \"t\" }", false),
		("class C { !!! \"t\" }", false),
		("my class C { }", false),
	]

	@Test("a class is announced once, a stub without a text is one", arguments: RedispatchCompletedTypeParserTests.classCases)
	func classes(testCase: (code: String, isStub: Bool)) throws {
		let types = try completed(testCase.code)
		#expect(types.count == 1)
		let type = try #require(types.first)
		#expect(type.name.text == "C")
		#expect(type.isStub == testCase.isStub, "\(testCase.code)")
	}

	@Test("a grammar is announced as a grammar")
	func grammar() throws {
		let type = try #require(try completed("grammar G { ... }").first)
		#expect(type.isStub)
		guard case .classDeclaration(let declaration) = type else {
			Issue.record("a grammar is not announced as a class declaration")
			return
		}
		#expect(declaration.isGrammar)
	}

	@Test("a role is announced as a role")
	func role() throws {
		let type = try #require(try completed("role R { ... }").first)
		#expect(type.isStub)
		#expect(type.name.text == "R")
		guard case .roleDeclaration = type else {
			Issue.record("a role is not announced as a role declaration")
			return
		}
	}

	static let anonymous = ["class { }", "role { }", "my $x = class { }"]

	@Test("a type without a name is not announced", arguments: RedispatchCompletedTypeParserTests.anonymous)
	func unnamed(code: String) throws {
		let types = try completed(code)
		#expect(types.isEmpty)
	}

	@Test("a nested class is announced before the one around it")
	func order() throws {
		let types = try completed("class A { class B { } }; class C { }")
		#expect(types.map { $0.name.text } == ["B", "A", "C"])
	}

	static let stubbedAgain = [
		"class C { ... }; class C { }",
		"class C { ... }; class C { ... }; class C { }",
		"grammar G { !!! }; grammar G { }",
		"my class C { ... }; { class C { } }",
	]

	@Test("a type that was only stubbed may be declared again", arguments: RedispatchCompletedTypeParserTests.stubbedAgain)
	func again(code: String) throws {
		_ = try completed(code)
	}

	static let redeclared = [
		"class C { }; class C { ... }",
		"class C { }; class C { }",
		"class C { ... \"t\" }; class C { }",
	]

	@Test("a type that was defined is not declared twice", arguments: RedispatchCompletedTypeParserTests.redeclared)
	func twice(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Redeclaration", "parsing \(code)")
	}
}

// MARK: - Nesting on the stack of a test thread

/// `open` written `depth` times around `core`, then `close` as often.
private func nest(_ open: String, _ core: String, _ close: String, depth: Int = 12) -> String {
	String(repeating: open, count: depth) + core + String(repeating: close, count: depth)
}

// The parser descends recursively, so the size of its stack frames limits how
// deep a program may nest. These programs are parsed on the thread of the
// test, which has 512 KiB of stack, on purpose without a larger stack: when
// the frames of the parser grow too much, the test process dies here (a bus
// error). Then make the frames smaller, do not give the test more stack or
// fewer levels.
@Suite("Parser: nesting on a small stack")
struct RedispatchNestingParserTests {
	static let cases = [
		nest("f(", "1", ")"),
		nest("$x.m(", "1", ")"),
		nest("@a[", "0", "]"),
		nest("(", "1", ")"),
		nest("{ ", "1", " }"),
	]

	@Test("twelve levels of calls, subscripts, parentheses and blocks parse", arguments: RedispatchNestingParserTests.cases)
	func nested(code: String) throws {
		try expectAccepted(code)
	}

	// The frames of declarations are on the stack while the value behind the
	// `=` is read.
	static let declarationCases = [
		nest("my $a = sub { my $b = sub { ", "1", " } }", depth: 6),
		(0..<12).reversed().reduce("1") { "my ($a\($1), $b\($1)) = (\($0))" },
	]

	@Test("twelve levels of declarations with a value parse", arguments: RedispatchNestingParserTests.declarationCases)
	func declarations(code: String) throws {
		try expectAccepted(code)
	}
}

// MARK: - Methods with has, anon and only

@Suite("Parser: method declarators, anon and only routines")
struct RedispatchDeclaratorParserTests {
	static let sameCases: [EquivalentFormsCase] = [
		EquivalentFormsCase("class A { has Str method m() { } }", "class A { has method m(--> Str) { } }"),
	]

	@Test("a type in front of has method is the return type", arguments: RedispatchDeclaratorParserTests.sameCases)
	func returnType(_ testCase: EquivalentFormsCase) throws {
		try expectSameTree(testCase)
	}

	static let acceptedCases = [
		"class A { has method m() { } }",
		"sub foo { }; anon sub foo() { }",
		"anon method m { }",
		"only sub f { }",
		"our proto a(|) {*}; our multi a() { }",
		"multi a() { }; our multi a(Int) { }",
		"proto a(|) {*}; { proto a(|) {*} }",
		"{ my &x; { sub x { } } }",
		"sub f(&x) { }; sub x { }",
	]

	@Test("declarations that are accepted", arguments: RedispatchDeclaratorParserTests.acceptedCases)
	func accepted(code: String) throws {
		try expectAccepted(code)
	}

	static let anonCases: [TreePartCase] = [
		TreePartCase("anon sub foo() { }", "(anon sub foo"),
		TreePartCase("anon class A { }", "(class A (block))"),
	]

	@Test("an anon sub keeps its name apart", arguments: RedispatchDeclaratorParserTests.anonCases)
	func anonymous(_ testCase: TreePartCase) throws {
		try expectPart(testCase)
	}

	static let refusedCases: [RefusedFormCase] = [
		RefusedFormCase("class A { has Str method m(--> Int) { } }", "X::Redeclaration"),
		RefusedFormCase("class A { has Str method m { } }", "X::NYI"),
		RefusedFormCase("anon multi sub f() { }", "X::Declaration::Scope::Multi", ["scope": "anon", "declaration": "multi"]),
		RefusedFormCase("only sub {}", "X::Anon::Multi", ["multiness": "only", "routine-type": "routine"]),
		RefusedFormCase("only {}", "X::Anon::Multi", ["multiness": "only", "routine-type": "routine"]),
		RefusedFormCase("only sub () {}", "X::Anon::Multi", ["multiness": "only", "routine-type": "routine"]),
		RefusedFormCase("class A { only method {} }", "X::Anon::Multi", ["multiness": "only", "routine-type": "method"]),
		RefusedFormCase("our multi a() { }", "X::Declaration::Scope::Multi", ["scope": "our", "declaration": "multi"]),
		RefusedFormCase("proto a(|) {*}; { our multi a() { } }", "X::Declaration::Scope::Multi"),
		RefusedFormCase("proto x($a) {}; proto x($c, $d) {}", "X::Redeclaration", ["symbol": "x"]),
		RefusedFormCase("my &x; sub x { }", "X::Redeclaration"),
		RefusedFormCase("my &x; multi x() { }", "X::Redeclaration"),
		RefusedFormCase("sub f(&x) { sub x { } }", "X::Redeclaration"),
	]

	@Test("declarations that are refused", arguments: RedispatchDeclaratorParserTests.refusedCases)
	func refused(_ testCase: RefusedFormCase) {
		expectRefused(testCase)
	}
}
