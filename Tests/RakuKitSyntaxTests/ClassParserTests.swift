// Tests of the parser for classes: declarations with parents, attributes,
// methods and their invocants, `self`, attribute variables, calls of
// metaobject methods, sigils in front of parentheses, and what the
// environment is told. Expected errors come from running the language.

import RakuKitSyntax
import Testing

private struct UnexpectedShape: Error {}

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

private func classDeclaration(_ code: String) throws -> ClassDeclaration {
	let expression = try firstExpression(code)
	guard case .classDeclaration(let declaration) = expression.kind else {
		Issue.record("not a class: \(expression)")
		throw UnexpectedShape()
	}
	return declaration
}

/// The expressions that are the statements of the body of a class.
private func bodyExpressions(_ code: String) throws -> [Expr] {
	var expressions: [Expr] = []
	for statement in try classDeclaration(code).body.statements {
		guard case .expression(let expression) = statement.kind else {
			Issue.record("not an expression statement: \(statement.treeDescription)")
			throw UnexpectedShape()
		}
		expressions.append(expression)
	}
	return expressions
}

private func expectTree(_ testCase: TreeCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let actual = try tree(testCase.code)
	#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)", sourceLocation: sourceLocation)
}

// MARK: - Class declarations

@Suite("Parser: class declarations")
struct ClassDeclarationParserTests {
	@Test("a class has a name, parents and a body", arguments: [
		TreeCase("class A { }", "(class A (block))"),
		TreeCase("class A is Int is Str { }", "(class A is Int is Str (block))"),
		TreeCase("my class A { }", "(my class A (block))"),
		TreeCase("our class A { }", "(our class A (block))"),
		TreeCase("class A::B { }", "(class A::B (block))"),
		TreeCase("class ABC { }\nclass XYZ is ABC { }", "(class ABC (block))\n(class XYZ is ABC (block))"),
	])
	func declarations(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the name of a class is a type from its declaration on, also when it spells a quoting keyword", arguments: [
		TreeCase("class QRS { }\nQRS.new", "(class QRS (block))\n(method new (type QRS))"),
		TreeCase("class Q { }\nQ.new", "(class Q (block))\n(method new (type Q))"),
		TreeCase("class q { }\nq.new", "(class q (block))\n(method new (type q))"),
		TreeCase("class A { method m { A } }", "(class A (block (method m (block (type A)))))"),
	])
	func nameIsType(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the body of a class holds ordinary declarations next to attributes and methods")
	func body() throws {
		let actual = try tree("class A { my $foo = 15; my sub helper($v) { $v }; our sub g { } }")
		#expect(
			actual
				== "(class A (block (my $foo (= (int 15))) (my sub helper (sig (param $v)) (block (var $v))) (our sub g (block))))")
	}

	@Test("the node carries the declarator, the name and the parents")
	func fields() throws {
		let declaration = try classDeclaration("class A is Int is Str { }")
		#expect(declaration.scope == nil)
		#expect(declaration.name == Name("A"))
		#expect(declaration.nameRange == SourceRange(6, 7))
		#expect(declaration.parents.map { $0.name.text } == ["Int", "Str"])
		#expect(try classDeclaration("my class A { }").scope == .my)
	}

	@Test("the environment learns the type first, then the scope of the body")
	func environment() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse("class A { has $!x; has $.y = 1; method m($s: $p) { } }", environment: environment)
		#expect(environment.declaredTypes.map { $0.symbol.name.text } == ["A"])
		#expect(environment.declaredTypes.map { $0.symbol.scope } == [.our])
		#expect(environment.declaredTypes.map { $0.depth } == [1])
		#expect(environment.openedKinds == [.classBody(Name("A")), .attributeDefault, .method])
		#expect(environment.declaredAttributes.map { $0.variable.text } == ["$!x", "$.y"])
		#expect(environment.declaredAttributes.map { $0.depth } == [2, 2])
		#expect(environment.declaredInvocants.map { $0.text } == ["$s"])
		#expect(environment.depth == 1)
	}

	@Test("a parent has to be a known type other than the class itself")
	func parentErrors() {
		#expect(failure(of: "class A is Nope { }")?.typeName == "X::Inheritance::UnknownParent")
		#expect(
			failure(of: "class A is Nope { }")?.primary.message == "'A' cannot inherit from 'Nope' because it is unknown.")
		#expect(failure(of: "class A is A { }")?.typeName == "X::Inheritance::SelfInherit")
		#expect(
			failure(of: "class A is Int is Int { }")?.primary.message == "Package 'A' already has parent 'Int'")
	}

	@Test("a second class of the same name in a scope is a redeclaration")
	func redeclaration() {
		#expect(failure(of: "class A { }; class A { }")?.typeName == "X::Redeclaration")
	}

	@Test("a class without a block is refused")
	func semicolonForm() {
		#expect(failure(of: "class A;")?.typeName == "X::UnitScope::MustHaveUnit")
	}

	@Test("forms of classes outside the supported subset are not yet implemented", arguments: [
		"grammar { }", "class A does Int:D { }", "class A is repr('P6int') { }",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("adverbs on the name and also in the body are read", arguments: [
		TreeCase("class A { also is Int }", "(class A is Int (block (also is Int)))"),
	])
	func alsoInBody(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("an adverb on the name of a class is kept in the node")
	func adverbOnName() throws {
		#expect(try classDeclaration("class A:ver<1> { }").adverbs.map { $0.key } == ["ver"])
	}

	@Test("a declarator in front of a class without a name is left out of the node", arguments: [
		TreeCase("my class { }", "(class <anon> (block))"),
		TreeCase("my $c = my class { }", "(my $c (= (class <anon> (block))))"),
	])
	func declaratorBeforeAnonymousClass(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}
}

// MARK: - Attributes

@Suite("Parser: attributes")
struct AttributeParserTests {
	@Test("an attribute has a sigil, a twigil, and optionally a type and a default value", arguments: [
		TreeCase(
			"class A { has $!x; has @!y; has %.h; has int $!i; has Str $.s }",
			"(class A (block (has $!x) (has @!y) (has %.h) (has int $!i) (has Str $.s)))"),
		TreeCase("class A { has num $!n; has str $!t }", "(class A (block (has num $!n) (has str $!t)))"),
		TreeCase("class A { has $.z = 5 }", "(class A (block (has $.z (= (int 5)))))"),
		TreeCase("class A { has @!y = 1, 2 }", "(class A (block (has @!y (= (list , (int 1) (int 2))))))"),
		TreeCase("class A { has $.x = self.foo }", "(class A (block (has $.x (= (method foo (self))))))"),
		TreeCase(
			"class A { has $!x = 1; has $!y = $!x }",
			"(class A (block (has $!x (= (int 1))) (has $!y (= (attr $!x)))))"),
	])
	func declarations(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the node tells the accessor, the storage name, the type and the scope of the default value")
	func fields() throws {
		let expressions = try bodyExpressions("class A { has int $!i; has @.list = 1, 2 }")
		guard case .attributeDeclaration(let first) = expressions[0].kind,
			case .attributeDeclaration(let second) = expressions[1].kind
		else {
			Issue.record("not attributes")
			return
		}
		#expect(!first.hasAccessor)
		#expect(first.storageName == "$!i")
		#expect(first.type?.native == .int)
		#expect(first.defaultValue == nil)
		#expect(second.hasAccessor)
		#expect(second.storageName == "@!list")
		#expect(second.variable.twigil == .accessor)
		#expect(second.variable.sigil == .array)
		// The class body is scope 1; the default value has the next one.
		#expect(second.defaultValue?.scope == ScopeID(2))
	}

	@Test("an attribute is used directly inside a method, also in a string and in a nested block", arguments: [
		TreeCase(
			"class A { has $!abc; method foo() { $!abc := 1 } }",
			"(class A (block (has $!abc) (method foo (sig) (block (bind (attr $!abc) (int 1))))))"),
		TreeCase(
			"class A { has %!h; method m { %!h<a> } }",
			#"(class A (block (has %!h) (method m (block (key (attr %!h) (words "a"))))))"#),
		TreeCase(
			#"class A { has $!x; method m { "v=$!x" } }"#,
			#"(class A (block (has $!x) (method m (block (interp "v=" (attr $!x))))))"#),
		TreeCase(
			"class A { method m { if 1 { $!x } }; has $!x }",
			"(class A (block (method m (block (cond (if (int 1) (block (attr $!x)))))) (has $!x)))"),
	])
	func uses(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a variable with a dot calls the accessor on the invocant", arguments: [
		TreeCase(
			"class A { has $.x; method m { $.x } }",
			"(class A (block (has $.x) (method m (block (method x (self))))))"),
		TreeCase(
			"class A { has @.x; method m { @.x } }",
			"(class A (block (has @.x) (method m (block (context @ (method x (self)))))))"),
		TreeCase("class A { method m { $.x(1) } }", "(class A (block (method m (block (method x (self) (int 1))))))"),
		TreeCase("class A { method m { $.x: 1 } }", "(class A (block (method m (block (method x (self) (int 1))))))"),
		TreeCase(
			#"class A { method m { "v=$.x" } }"#,
			#"(class A (block (method m (block (interp "v=" (method x (self)))))))"#),
		TreeCase(
			#"class A { method m { "$.n()" } }"#,
			"(class A (block (method m (block (interp (method n (self)))))))"),
	])
	func accessors(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("an attribute needs a class around its declaration and a method around its use")
	func placement() {
		#expect(failure(of: "has $!x")?.typeName == "X::Attribute::NoPackage")
		#expect(
			failure(of: "has $!x")?.primary.message
				== "You cannot declare attribute '$!x' here; maybe you'd like a class or a role?")
		#expect(failure(of: "say $!x")?.typeName == "X::Syntax::NoSelf")
		#expect(failure(of: "say $!x")?.primary.message == "Variable $!x used where no 'self' is available")
		#expect(failure(of: "class A { has $!x; sub f { $!x } }")?.typeName == "X::Syntax::NoSelf")
		#expect(failure(of: "say $.x")?.typeName == "X::Syntax::NoSelf")
	}

	@Test("an attribute that the class never declares is reported where it is used")
	func undeclared() {
		let rejected = failure(of: "class A { method m { $!x } }")
		#expect(rejected?.typeName == "X::Attribute::Undeclared")
		#expect(rejected?.primary.message == "Attribute $!x not declared in class A")
		#expect(rejected?.primary.position == 21)
		// The sigil is part of the name: `@!x` is not `$!x`.
		#expect(failure(of: "class A { has @!x; method m { $!x } }")?.typeName == "X::Attribute::Undeclared")
	}

	@Test("an attribute cannot be bound in its declaration")
	func boundDefault() {
		#expect(failure(of: "class A { has $!x := 5 }")?.primary.message == "Cannot use := to initialize an attribute")
	}

	@Test("an attribute without a twigil is an attribute that the methods name without it", arguments: [
		TreeCase("class A { has $x }", "(class A (block (has $x)))"),
	])
	func attributeWithoutTwigil(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an attribute without a twigil is seen from a method, unless a closer variable hides it", arguments: [
		"class A { has $x; method m { $x } }", "class A { has $x; method m { $x := 5 } }", "class A { has $x; method m($x) { $x } }",
	])
	func attributeWithoutTwigilInMethod(code: String) throws {
		_ = try tree(code, declared: [])
	}

	@Test("an attribute without a twigil used outside a method has no invocant to belong to")
	func attributeWithoutTwigilOutsideMethod() {
		let rejected = failure(of: "class A { has $x; my $y = $x }", declared: [])
		#expect(rejected?.typeName == "X::Syntax::NoSelf", "\(String(describing: rejected))")
	}

	@Test("forms of attributes outside the supported subset are not yet implemented", arguments: [
		"class A { has &cb }",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("an attribute may have the code sigil and a twigil", arguments: [
		TreeCase("class A { has &!cb }", "(class A (block (has &!cb)))"),
		TreeCase("class A { has &.cb }", "(class A (block (has &.cb)))"),
	])
	func codeAttribute(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("attributes may be declared together, and a type may take defined values only", arguments: [
		TreeCase("class A { has ($.a, $.b) }", "(class A (block (has-group (has $.a) (has $.b))))"),
		TreeCase("class A { has Int:D $.x = 1 }", "(class A (block (has Int:D $.x (= (int 1)))))"),
	])
	func groupsAndDefinedTypes(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test(".= after a scalar attribute makes the default a method call on its type", arguments: [
		("class A { has $.x .= new }", "(method new (type Any))"),
		("class Box { }; class A { has Box[Int] $.foo .= new: 1, 2, 3 }", "(method new "),
	])
	func methodDefault(code: String, expected: String) throws {
		let shown = try tree(code, declared: [])
		#expect(shown.contains(expected), "parsing \(code): \(shown)")
	}

	@Test("an attribute may have a type with arguments in square brackets")
	func parameterizedAttributeType() throws {
		_ = try tree("class Box { }; class A { has Box[Int] $.foo }", declared: [])
	}
}

// MARK: - Methods

@Suite("Parser: methods")
struct MethodParserTests {
	@Test("a method has a keyword, a name, a signature and a body", arguments: [
		TreeCase("class A { method foo($x) { $x } }", "(class A (block (method foo (sig (param $x)) (block (var $x)))))"),
		TreeCase("class A { method m { self } }", "(class A (block (method m (block (self)))))"),
		TreeCase(
			"class A { submethod BUILD(:$x) { } }", "(class A (block (submethod BUILD (sig (param :x $x)) (block))))"),
		TreeCase(
			"class A { proto method bar($x?) {*} }",
			"(class A (block (proto method bar (sig (param $x?)) (block (dispatch)))))"),
		TreeCase(
			"class A { proto method bar($x?) { * } }",
			"(class A (block (proto method bar (sig (param $x?)) (block (dispatch)))))"),
		TreeCase("class A { multi method bar() { 42 } }", "(class A (block (multi method bar (sig) (block (int 42)))))"),
		TreeCase(
			"class A { multi submethod bar() { 42 } }", "(class A (block (multi submethod bar (sig) (block (int 42)))))"),
		TreeCase("class A { my method m() { } }", "(class A (block (my method m (sig) (block))))"),
		TreeCase("class A { our method m() { } }", "(class A (block (our method m (sig) (block))))"),
		TreeCase("class A { method { 5 } }", "(class A (block (method (block (int 5)))))"),
		TreeCase(
			"class A { method foo-bar() { }; method don't() { } }",
			"(class A (block (method foo-bar (sig) (block)) (method don't (sig) (block))))"),
	])
	func declarations(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a long name with a colon and angle brackets is one method name")
	func longName() throws {
		let actual = try tree("class A { method foo:bar<baz>() { 5 } }")
		#expect(actual == "(class A (block (method foo:bar<baz> (sig) (block (int 5)))))")
	}

	@Test("a call names a method by its long name, the same text the declaration gives it", arguments: [
		TreeCase("$x.foo:bar<baz>()", "(method foo:bar<baz> (var $x))"),
		TreeCase("$x.foo:bar<baz>", "(method foo:bar<baz> (var $x))"),
		TreeCase("$x.foo:bar<baz>(1, 2)", "(method foo:bar<baz> (var $x) (int 1) (int 2))"),
		TreeCase("$x.foo:bar<baz>: 1", "(method foo:bar<baz> (var $x) (int 1))"),
		TreeCase("$x.foo:a<b>:c<d>()", "(method foo:a<b>:c<d> (var $x))"),
		TreeCase("$x .foo:bar<baz>()", "(method foo:bar<baz> (var $x))"),
		TreeCase(".foo:bar<baz>()", "(method foo:bar<baz> (var $_))"),
		TreeCase("$x.foo:bar<baz>.uc", "(method uc (method foo:bar<baz> (var $x)))"),
		TreeCase("$x.foo: 1", "(method foo (var $x) (int 1))"),
	])
	func longNameCalls(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the call and the declaration of a long name carry the same name")
	func longNameMatches() throws {
		let expressions = try bodyExpressions("class A { method foo:bar<baz>() { 5 }; method m { self.foo:bar<baz>() } }")
		guard case .method(let declared) = expressions[0].kind, case .method(let caller) = expressions[1].kind,
			case .expression(let body)? = caller.body.statements.first?.kind, case .methodCall(let call) = body.kind
		else {
			Issue.record("unexpected shape")
			return
		}
		#expect(declared.name == "foo:bar<baz>")
		#expect(call.name == declared.name)
		#expect(call.nameRange == SourceRange(55, 67))
	}

	@Test("words that are keywords elsewhere name methods", arguments: [
		"if", "for", "return", "new", "try", "default", "while", "do", "with", "package", "let", "else", "class",
		"method", "has", "self", "my", "sub", "when", "use", "q",
	])
	func keywordNames(name: String) throws {
		#expect(try tree("class R { method \(name)() { 1 } }") == "(class R (block (method \(name) (sig) (block (int 1)))))")
		#expect(try tree("$x.\(name)") == "(method \(name) (var $x))")
		#expect(try tree("$x.\(name)()") == "(method \(name) (var $x))")
	}

	@Test("the first parameter in front of a colon is the invocant", arguments: [
		TreeCase(
			"class A { method inv(A:D $self: $x) { $x } }",
			"(class A (block (method inv (sig (invocant A:D $self) (param $x)) (block (var $x)))))"),
		TreeCase(
			"class A { method inv(A:U $self: $x) { $self } }",
			"(class A (block (method inv (sig (invocant A:U $self) (param $x)) (block (var $self)))))"),
		TreeCase(
			"class A { method m(A:D: $x) { } }",
			"(class A (block (method m (sig (invocant A:D anonymous) (param $x)) (block))))"),
		TreeCase("class A { method m($s:) { $s } }", "(class A (block (method m (sig (invocant $s)) (block (var $s)))))"),
		TreeCase(
			"class A { method m($s: $a, :$b) { } }",
			"(class A (block (method m (sig (invocant $s) (param $a) (param :b $b)) (block))))"),
	])
	func invocants(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the invocant is kept apart from the parameters in the node")
	func invocantFields() throws {
		let expressions = try bodyExpressions("class A { method inv(A:D $self: $x) { } }")
		guard case .method(let method) = expressions[0].kind else {
			Issue.record("not a method")
			return
		}
		#expect(method.keyword == .method)
		#expect(method.scope == nil)
		#expect(method.multiplicity == .single)
		#expect(method.name == "inv")
		let signature = try #require(method.signature)
		#expect(signature.parameters.count == 1)
		#expect(signature.invocant?.variable?.text == "$self")
		#expect(signature.invocant?.type?.name == Name("A"))
		#expect(signature.invocant?.type?.definedness == .defined)
		#expect(signature.parameters[0].type == nil)
	}

	@Test("a type in a signature may say whether the value has to be defined", arguments: [
		TreeCase(
			"sub f(Int:D $a, Int:U $b, Int:_ $c, Int $d) { }",
			"(sub f (sig (param Int:D $a) (param Int:U $b) (param Int:_ $c) (param Int $d)) (block))"),
		TreeCase("sub f(Int:D $a is raw) { }", "(sub f (sig (param Int:D $a is raw)) (block))"),
		TreeCase("sub f(Int:D :$a) { }", "(sub f (sig (param Int:D :a $a)) (block))"),
		TreeCase("-> Int:D $a { }", "(arrow (sig (param Int:D $a)) (block))"),
		TreeCase("sub f(X::AdHoc:D $a) { }", "(sub f (sig (param X::AdHoc:D $a)) (block))"),
	])
	func definedness(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("any other word after the colon of a type is refused")
	func invalidSmiley() {
		let rejected = failure(of: "sub f(Int:X $a) { }")
		#expect(rejected?.typeName == "X::InvalidTypeSmiley")
		#expect(rejected?.primary.message == "Invalid type smiley ':X' used, only ':D', ':U' and ':_' are allowed")
		#expect(failure(of: "sub f(Int:Dx $a) { }")?.typeName == "X::InvalidTypeSmiley")
	}

	@Test("the invocant colon belongs after the first parameter of a method only")
	func invocantErrors() {
		#expect(failure(of: "sub f($a: $b) { }")?.typeName == "X::Syntax::Signature::InvocantNotAllowed")
		#expect(failure(of: "-> $s: $x { }")?.typeName == "X::Syntax::Signature::InvocantNotAllowed")
		#expect(
			failure(of: "class A { method m($a, $s: $x) { } }")?.typeName == "X::Syntax::Signature::InvocantMarker")
		#expect(failure(of: "class A { method m(:$s: $x) { } }")?.typeName == "X::Parameter::WrongOrder")
	}

	@Test("self needs a method around it")
	func selfPlacement() {
		#expect(failure(of: "say self")?.typeName == "X::Syntax::Self::WithoutObject")
		#expect(failure(of: "say self")?.primary.message == "'self' used where no object is available")
		#expect(failure(of: "class A { say self }")?.typeName == "X::Syntax::Self::WithoutObject")
		#expect(failure(of: "class A { sub f { self } }")?.typeName == "X::Syntax::Self::WithoutObject")
	}

	@Test("self is seen in the blocks and routines nested in a method", arguments: [
		TreeCase(
			"class A { method m { if 1 { self.foo() } } }",
			"(class A (block (method m (block (cond (if (int 1) (block (method foo (self)))))))))"),
		TreeCase(
			"class A { method m { sub f { self } } }",
			"(class A (block (method m (block (sub f (block (self)))))))"),
		TreeCase("my method m { self }", "(my method m (block (self)))"),
	])
	func selfNested(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the class around a term is named by $?CLASS and ::?CLASS", arguments: [
		TreeCase(
			"class A { method m { $?CLASS.foo } }",
			"(class A (block (method m (block (method foo (current-class A))))))"),
		TreeCase("class A { method m { ::?CLASS } }", "(class A (block (method m (block (current-class A)))))"),
		TreeCase("class A { $?CLASS }", "(class A (block (current-class A)))"),
		TreeCase(
			"class A { class B { method m { $?CLASS } } }",
			"(class A (block (class B (block (method m (block (current-class B)))))))"),
	])
	func currentClass(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("outside of a class there is no current class")
	func currentClassOutside() {
		#expect(failure(of: "say $?CLASS")?.primary.kind == .undeclared(what: "Variable", symbol: "$?CLASS"))
		#expect(failure(of: "say ::?CLASS")?.primary.kind == .undeclared(what: "Variable", symbol: "::?CLASS"))
	}

	@Test("a method without a declarator outside of a class is useless but allowed")
	func mainlineMethod() throws {
		var parser = Parser(source: Source("method m { 1 }"), environment: TestEnvironment())
		let program = try parser.parseProgram()
		#expect(program.treeDescription == "(method m (block (int 1)))")
		#expect(parser.worries.count == 1)
		#expect(
			parser.worries.first?.message
				== "Useless declaration of a has-scoped method in the mainline. Did you mean 'my method m'?")
		#expect(parser.worries.first?.position == 7)

		var quiet = Parser(source: Source("my method m { 1 }"), environment: TestEnvironment())
		_ = try quiet.parseProgram()
		#expect(quiet.worries.isEmpty)
	}

	@Test("a method with a declarator is declared like a routine")
	func lexicalMethod() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse("class A { my method m() { }; method n { } }", environment: environment)
		#expect(environment.declaredRoutines.map { $0.name.text } == ["m"])
		#expect(environment.declaredRoutines.map { $0.scope } == [.my])
	}

	@Test("an anonymous method takes no multi declarator")
	func anonymousMulti() {
		#expect(failure(of: "class A { multi method { } }")?.typeName == "X::Anon::Multi")
	}

	@Test("forms of methods outside the supported subset are not yet implemented", arguments: [
		"class A { method !p() { } }", "class A { method ^m($o) { } }",
		"class A { method m { self!p } }",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("the class around a method names the type of its invocant", arguments: [
		"class A { method m(::?CLASS:D: $x) { } }", "class A { method m(::?CLASS:U $c: $x) { } }",
		"role R { method m(::?CLASS:D: $x) { } }",
	])
	func surroundingClassAsInvocantType(code: String) throws {
		#expect(try tree(code).contains("::?CLASS"), "parsing \(code)")
	}

	// The language compiles a call of the result of a method call that has a
	// pair and arguments; the parser does not read the postfix yet.
	@Test("a pair and arguments after a method call, then a call of the result, are read")
	func pairArgumentsAndCall() throws {
		_ = try tree("class A { method m { $x.foo:bar('baz')() } }")
	}

	@Test("a pair after a method call is an argument by name of that call", arguments: [
		TreeCase("$x.foo:bar", "(method foo (var $x) (named bar (name True)))"),
		TreeCase("$x.foo:!bar", "(method foo (var $x) (named bar (name False)))"),
	])
	func pairAfterMethodCall(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - Metaobject calls, contextualizers and qualified calls

@Suite("Parser: metaobject method calls and sigils in front of parentheses")
struct MetaCallParserTests {
	@Test("a caret after the dot calls a method of the metaobject", arguments: [
		TreeCase("$x.^name", "(meta-method name (var $x))"),
		TreeCase("$x.^find_method('foo')", #"(meta-method find_method (var $x) (str "foo"))"#),
		TreeCase("$x.^can: 'foo'", #"(meta-method can (var $x) (str "foo"))"#),
		TreeCase("$x.WHAT.^name", "(meta-method name (method WHAT (var $x)))"),
		TreeCase(".^name", "(meta-method name (var $_))"),
		TreeCase("$x.HOW", "(method HOW (var $x))"),
		TreeCase("$x.HOW.isa($x, Int)", "(method isa (method HOW (var $x)) (var $x) (type Int))"),
		TreeCase("$x.WHERE", "(method WHERE (var $x))"),
		TreeCase("$x.WHICH", "(method WHICH (var $x))"),
	])
	func metaCalls(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the name follows the caret directly")
	func malformedMetaCall() {
		#expect(failure(of: "$x.^ name")?.primary.kind == .malformed(what: "postfix call"))
		#expect(failure(of: "$x .^name")?.typeName == "X::Syntax::Malformed")
	}

	@Test("a sigil directly in front of parentheses says how to take what they give", arguments: [
		TreeCase("@($x)", "(context @ (group (var $x)))"),
		TreeCase("@( $x )", "(context @ (group (var $x)))"),
		TreeCase("%(a => 1)", "(context % (group (pair a (int 1))))"),
		TreeCase("$(1, 2)", "(context $ (group (list , (int 1) (int 2))))"),
		TreeCase("@($x).elems", "(method elems (context @ (group (var $x))))"),
		TreeCase("for @( $x ) { }", "(for (context @ (group (var $x))) (block))"),
	])
	func contextualizers(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a routine of a package is called by its qualified name with parentheses", arguments: [
		TreeCase("XYZ::foo('ok 1')", #"(call XYZ::foo (str "ok 1"))"#),
		TreeCase("A::B::c()", "(call A::B::c)"),
	])
	func qualifiedCalls(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}
}
