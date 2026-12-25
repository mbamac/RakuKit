// Tests of the parser for the forms that carry types: coercion types, a type
// named after `of` and `returns`, conditions on variables and attributes, the
// traits of attributes, packages in the names of routines, methods under the
// name of an operator, an invocant in the argument list of a call, the
// invocant mark in a signature literal, `&$x` and `::( … )`.
//
// Every form here is accepted by the language (`t/agents/test-writer/e22/syntax.txt`
// runs them one by one); the trees follow the node descriptions of the syntax
// module (`TreeDescription.swift`). The programs that must be refused name the
// class of the error.

import RakuKitSyntax
import Testing

// MARK: - Coercion types

@Suite("Parser: coercion types")
struct CoercionTypeParserTests {
	@Test("a type with parentheses after it names the type it makes and the type it takes", arguments: [
		TreeCase("sub f(Int() $a) { }", "(sub f (sig (param Int(Any) $a)) (block))"),
		TreeCase("sub f(Int(Str) $a) { }", "(sub f (sig (param Int(Str) $a)) (block))"),
		TreeCase("sub f(Int:D(Str) $a) { }", "(sub f (sig (param Int:D(Str) $a)) (block))"),
		TreeCase("sub f(Int:D() $a) { }", "(sub f (sig (param Int:D(Any) $a)) (block))"),
		TreeCase("sub f(Str(Num(Int)) $a) { }", "(sub f (sig (param Str(Num(Int)) $a)) (block))"),
		TreeCase("sub f(Int(Str) $a, Num() $b) { }", "(sub f (sig (param Int(Str) $a) (param Num(Any) $b)) (block))"),
		TreeCase("sub f(--> Int(Str)) { }", "(sub f (sig (returns Int(Str))) (block))"),
		TreeCase("my Int(Str) $x", "(my Int(Str) $x)"),
		TreeCase("my Int(Str) $x = 5", "(my Int(Str) $x (= (int 5)))"),
	])
	func forms(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node of a parameter keeps the target in the name and the source apart")
	func node() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("sub f(Int:D(Str(Num)) $a) { }", environment: environment)
		let parameter = try #require(environment.completedRoutines.first?.signature?.parameters.first)
		let type = try #require(parameter.type)
		#expect(type.name.text == "Int")
		#expect(type.definedness == .defined)
		#expect(type.targetText == "Int:D")
		#expect(type.text == "Int:D(Str(Num))")
		let source = try #require(type.coercionSource)
		#expect(source.name.text == "Str")
		#expect(source.coercionSource?.name.text == "Num")
		#expect(source.coercionSource?.coercionSource == nil)
	}

	@Test("a type without parentheses has no source of a coercion")
	func plainType() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("sub f(Int $a) { }", environment: environment)
		let type = try #require(environment.completedRoutines.first?.signature?.parameters.first?.type)
		#expect(type.coercionSource == nil)
		#expect(type.text == "Int")
	}

	@Test("a coercion type without its closing parenthesis is a syntax error")
	func unclosed() {
		#expect(failure(of: "sub f(Int(Str $a) { }") != nil)
	}
}

// MARK: - Types after of and returns, conditions on variables

@Suite("Parser: types and conditions of variables")
struct VariableTypeParserTests {
	@Test("a type after of is the type of the variable", arguments: [
		TreeCase("my $x of Int", "(my Int $x)"),
		TreeCase("my @a of Int", "(my Int @a)"),
		TreeCase("my %h of Int", "(my Int %h)"),
		TreeCase("my $x of Int = 5", "(my Int $x (= (int 5)))"),
		TreeCase("my $x of Int:D = 5", "(my Int:D $x (= (int 5)))"),
	])
	func ofType(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a type in front of the variable and one after of are two types", arguments: [
		"my Int $x of Str", "my Int @a of Str",
	])
	func conflictingTypes(code: String) {
		#expect(failure(of: code, declared: syntaxVariables)?.typeName == "X::Syntax::Variable::ConflictingTypes", "parsing \(code)")
	}

	@Test("a condition after where is part of the traits of the variable and comes last", arguments: [
		TreeCase("my $y where 5", "(my $y (where (int 5)))"),
		TreeCase("my Int $y where 5", "(my Int $y (where (int 5)))"),
		TreeCase("my $y is default(42) where 42", "(my $y (is default (group (int 42))) (where (int 42)))"),
	])
	func whereOnVariable(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the words returns and of name the type a routine gives, as the arrow does", arguments: [
		TreeCase("sub f returns Int { }", "(sub f (sig (returns Int)) (block))"),
		TreeCase("sub f of Int { }", "(sub f (sig (returns Int)) (block))"),
		TreeCase("sub f(Int $p) returns Int(Str) { }", "(sub f (sig (param Int $p) (returns Int(Str))) (block))"),
		TreeCase("class A { method m() returns Int { 1 } }", "(class A (block (method m (sig (returns Int)) (block (int 1)))))"),
	])
	func returnTypeTrait(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - Attributes with traits

@Suite("Parser: the traits of attributes")
struct AttributeTraitParserTests {
	@Test("an attribute takes a default, a type of container and a condition", arguments: [
		TreeCase("class A { has $.z is default(42) }", "(class A (block (has $.z (is default (group (int 42))))))"),
		TreeCase("class A { has $.z where 5 }", "(class A (block (has $.z (where (int 5)))))"),
		TreeCase(
			"class A { has $.z is default(42) where 42 }",
			"(class A (block (has $.z (is default (group (int 42))) (where (int 42)))))"),
		TreeCase("class A { has @.a is Blob }", "(class A (block (has @.a (is Blob))))"),
		TreeCase("class A { has Int $.z is default(1) = 2 }", "(class A (block (has Int $.z (is default (group (int 1))) (= (int 2)))))"),
	])
	func traits(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node keeps the traits of the attribute apart from its default value")
	func node() throws {
		let expressions = try bodyOfFirstClass("class A { has $.z is default(42) where 42; has @.a is Blob }")
		guard case .attributeDeclaration(let first) = expressions[0].kind,
			case .attributeDeclaration(let second) = expressions[1].kind
		else {
			Issue.record("not attributes")
			return
		}
		#expect(first.traits.defaultValue != nil)
		#expect(first.traits.constraint != nil)
		#expect(first.traits.containerType == nil)
		#expect(second.traits.defaultValue == nil)
		#expect(second.traits.constraint == nil)
		#expect(second.traits.containerType?.name.text == "Blob")
	}

	@Test("is required is kept in the node of the attribute")
	func requiredTrait() throws {
		let expressions = try bodyOfFirstClass("class A { has $.x is required }")
		guard case .attributeDeclaration(let attribute) = expressions[0].kind else {
			Issue.record("not an attribute")
			return
		}
		#expect(attribute.requirement != nil)
		#expect(attribute.requirement?.reason == nil)
	}

	@Test("a trait of an attribute nobody defines is unknown")
	func unknownTrait() {
		#expect(failure(of: "class A { has $.x is nonsense }")?.typeName == "X::Comp::Trait::Unknown")
	}

	@Test("a condition in front of a trait is not a form of the language")
	func conditionFirst() {
		#expect(failure(of: "class A { has $.z where 5 is default(42) }") != nil)
	}
}

private func bodyOfFirstClass(_ code: String) throws -> [Expr] {
	let program = try Parser.parse(code, environment: TestEnvironment(declared: commonVariables))
	let statement = try #require(program.statements.first)
	guard case .expression(let expression) = statement.kind, case .classDeclaration(let declaration) = expression.kind else {
		Issue.record("not a class: \(program.treeDescription)")
		return []
	}
	return declaration.body.statements.compactMap { statement in
		if case .expression(let expression) = statement.kind {
			return expression
		}
		return nil
	}
}

// MARK: - Names, methods and calls

@Suite("Parser: names of routines, operator methods and calls with an invocant")
struct InvocantAndNameParserTests {
	@Test("a routine may be named with a package", arguments: [
		TreeCase("sub List::x { }", "(sub List::x (block))"),
		TreeCase("sub A::B::c($a) { }", "(sub A::B::c (sig (param $a)) (block))"),
	])
	func packageName(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a method may be named after an operator and is then a method like any other")
	func operatorMethod() throws {
		let text = try tree("class A { method postcircumfix:<{ }>($k) { 1 } }", declared: syntaxVariables)
		#expect(text.hasPrefix("(class A (block (method postcircumfix:"), "\(text)")
	}

	@Test("a call with a value and a colon in the parentheses is a call of a method on that value", arguments: [
		TreeCase("key($a:)", "(method key (var $a))"),
		TreeCase("f($a: 1, 2)", "(method f (var $a) (int 1) (int 2))"),
		TreeCase("f($a: 1)", "(method f (var $a) (int 1))"),
	])
	func invocantInArguments(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("values without a colon after the first one in the parentheses are an ordinary call", arguments: [
		TreeCase("f($a, 1)", "(call f (var $a) (int 1))"),
		TreeCase("f($a)", "(call f (var $a))"),
	])
	func noInvocant(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a signature literal may mark its first parameter as the invocant")
	func signatureWithInvocant() throws {
		let text = try tree("my $s = :(\\SELF: $a, :$b)", declared: syntaxVariables)
		#expect(text.contains("(invocant \\SELF)"), "\(text)")
		#expect(text.contains("(param $a)"), "\(text)")
		#expect(text.contains("(param :b $b)"), "\(text)")
	}

	@Test("an ampersand before a scalar is the scalar, which a pair of parentheses calls", arguments: [
		TreeCase("&$x", "(var $x)"),
		TreeCase("&$x()", "(invoke (var $x))"),
		TreeCase("&$x(1, 2)", "(invoke (var $x) (int 1) (int 2))"),
	])
	func ampersandBeforeScalar(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - Names looked up when the code runs

@Suite("Parser: ::( … )")
struct IndirectLookupParserTests {
	@Test("a name in parentheses after two colons is a call of the lookup routine", arguments: [
		TreeCase("::('Nope')", #"(call INDIRECT-NAME-LOOKUP (str "Nope"))"#),
		TreeCase(#"::("Nope")"#, #"(call INDIRECT-NAME-LOOKUP (str "Nope"))"#),
		TreeCase("::($x)", "(call INDIRECT-NAME-LOOKUP (var $x))"),
		TreeCase("say ::('Nope')", #"(call say (call INDIRECT-NAME-LOOKUP (str "Nope")))"#),
	])
	func lookup(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("two colons before the name of a type are still that type", arguments: [
		TreeCase("::Int", "(type Int)"),
		// A name written out that a visible type goes by needs no lookup.
		TreeCase("::('Int')", "(type Int)"),
		TreeCase(#"say ::("Int")"#, "(call say (type Int))"),
	])
	func markedType(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}
