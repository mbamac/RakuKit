// Tests of the parser for roles, types with arguments, `subset`
// declarations, conditions and literals in signatures, and `is default`.
// Expected errors come from running the language.

import RakuKitSyntax
import Testing

private struct UnexpectedShape: Error {}

/// The expression statements of a program, in order.
private func expressions(_ code: String, environment: TestEnvironment = TestEnvironment(declared: commonVariables)) throws -> [Expr] {
	var result: [Expr] = []
	for statement in try Parser.parse(code, environment: environment).statements {
		guard case .expression(let expression) = statement.kind else {
			Issue.record("not an expression statement: \(statement.treeDescription)")
			throw UnexpectedShape()
		}
		result.append(expression)
	}
	return result
}

private func expectTree(_ testCase: TreeCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let actual = try tree(testCase.code)
	#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)", sourceLocation: sourceLocation)
}

// MARK: - Role declarations

@Suite("Parser: role declarations")
struct RoleDeclarationParserTests {
	@Test("a role has a name, roles it takes in and a body like that of a class", arguments: [
		TreeCase("role R { }", "(role R (block))"),
		TreeCase("my role R { }", "(my role R (block))"),
		TreeCase("role A::B { }", "(role A::B (block))"),
		TreeCase(
			"role R { has $!a; method m() { $!a } }",
			"(role R (block (has $!a) (method m (sig) (block (attr $!a)))))"),
		TreeCase("role A { }\nrole B does A { }", "(role A (block))\n(role B does A (block))"),
		TreeCase("role R { }\nR.new", "(role R (block))\n(method new (type R))"),
	])
	func declarations(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the parameters of a role stand in square brackets and may name the type of an argument", arguments: [
		TreeCase("role R[::T] { }", "(role R (sig (param ::T anonymous)) (block))"),
		TreeCase("role R [::T] { }", "(role R (sig (param ::T anonymous)) (block))"),
		TreeCase("role R[] { }", "(role R (sig) (block))"),
		TreeCase("role R[$x] { method m { $x } }", "(role R (sig (param $x)) (block (method m (block (var $x)))))"),
		TreeCase(
			"role R[::T, $x] { method m { T } }",
			"(role R (sig (param ::T anonymous) (param $x)) (block (method m (block (type T)))))"),
		TreeCase("role R[::T $x] { }", "(role R (sig (param ::T $x)) (block))"),
		TreeCase("role R[::T = Int] { }", "(role R (sig (param ::T anonymous (= (type Int)))) (block))"),
		TreeCase(
			"role R[::T] { method m(T $v) { } }",
			"(role R (sig (param ::T anonymous)) (block (method m (sig (param T $v)) (block))))"),
		TreeCase(
			"role R[::T] { }\nrole Q[::T] does R[T] { }",
			"(role R (sig (param ::T anonymous)) (block))\n(role Q does R[T] (sig (param ::T anonymous)) (block))"),
	])
	func parameters(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the node carries the declarator, the name, the parameters and the roles")
	func fields() throws {
		let all = try expressions("role A { }\nmy role R[::T, $x] does A { }")
		guard case .roleDeclaration(let declaration) = all[1].kind else {
			Issue.record("not a role: \(all[1])")
			return
		}
		#expect(declaration.scope == .my)
		#expect(declaration.name == Name("R"))
		#expect(declaration.nameRange == SourceRange(19, 20))
		#expect(declaration.signature?.parameters.count == 2)
		#expect(declaration.signature?.parameters.first?.typeCapture?.name == Name("T"))
		#expect(declaration.signature?.parameters.first?.typeCapture?.range == SourceRange(21, 24))
		#expect(declaration.signature?.range == SourceRange(20, 29))
		#expect(declaration.roles.map { $0.name.text } == ["A"])
	}

	@Test("the environment learns the role first, then one scope for the parameters and the body")
	func environment() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse("role R[::T, $p] { has $!a; method m { } }", environment: environment)
		#expect(environment.declaredRoles.map { $0.symbol.name.text } == ["R"])
		#expect(environment.declaredRoles.map { $0.symbol.scope } == [.our])
		#expect(environment.declaredRoles.map { $0.depth } == [1])
		#expect(environment.openedKinds == [.roleBody(Name("R")), .method])
		#expect(environment.declaredTypeCaptures.map { $0.name.text } == ["T"])
		#expect(environment.declaredAttributes.map { $0.variable.text } == ["$!a"])
		#expect(environment.declaredAttributes.map { $0.depth } == [2])
		#expect(environment.declaredTypes.isEmpty)
		#expect(environment.depth == 1)
	}

	@Test("roles may share a name; a class and a role may not")
	func redeclaration() throws {
		#expect(try tree("role R { }; role R[::T] { }") == "(role R (block))\n(role R (sig (param ::T anonymous)) (block))")
		#expect(failure(of: "class R { }; role R { }")?.typeName == "X::Redeclaration")
		#expect(failure(of: "role R { }; class R { }")?.typeName == "X::Redeclaration")
	}

	@Test("a role cannot take in itself or a name that is no type")
	func composedRoleErrors() {
		#expect(failure(of: "role R does R { }")?.typeName == "X::InvalidType")
		#expect(failure(of: "role R does Nope { }")?.primary.message == "Invalid typename 'Nope'")
	}

	@Test("a role without a block is refused")
	func semicolonForm() {
		#expect(failure(of: "role R;")?.typeName == "X::UnitScope::MustHaveUnit")
		#expect(failure(of: "role R")?.typeName == "X::Syntax::Missing")
	}

	@Test("a type declared in a role needs my, because the body of a role belongs to no package")
	func packageScopedTypeInRole() throws {
		#expect(failure(of: "role R { class Inner { } }")?.typeName == "X::Declaration::OurScopeInRole")
		#expect(failure(of: "role R { our role Inner { } }")?.typeName == "X::Declaration::OurScopeInRole")
		#expect(try tree("role R { my class Inner { } }") == "(role R (block (my class Inner (block))))")
	}

	@Test("an attribute used in a role has to be declared in it")
	func undeclaredAttribute() {
		let rejected = failure(of: "role R { method m { $!x } }")
		#expect(rejected?.typeName == "X::Attribute::Undeclared")
		#expect(rejected?.primary.message == "Attribute $!x not declared in role R")
	}

	@Test("a role takes the export trait among its roles, with the tags and the range of the trait")
	func exportTrait() throws {
		let plain = try expressions("role R is export { }")
		guard case .roleDeclaration(let declaration) = plain[0].kind else {
			Issue.record("not a role")
			return
		}
		#expect(declaration.export?.tags == ["DEFAULT"])
		#expect(declaration.export?.range != nil)

		let all = try expressions("role P { }\nrole R[::T] does P is export(:a) { }")
		guard case .roleDeclaration(let parametric) = all[1].kind else {
			Issue.record("not a role")
			return
		}
		#expect(parametric.export?.tags == ["a"])
		#expect(parametric.signature != nil)
		#expect(parametric.roles.count == 1)
		#expect(try tree("role R is export(:a, :b) { }") == "(role R (is export) (tags a b) (block))")
	}

	@Test("forms of roles outside the supported subset are not yet implemented", arguments: [
		"role A { }; role R does A:D { }",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a role takes a parent after is and adverbs on its name", arguments: [
		("role R is Int { }", "(role R is Int (block))"),
		("role R:ver<1> { }", "(role R (adverb ver "),
	])
	func parentsAndAdverbs(code: String, expected: String) throws {
		let shown = try tree(code)
		#expect(shown.hasPrefix(expected), "parsing \(code): \(shown)")
	}
}

// MARK: - Roles of a class

@Suite("Parser: roles in the head of a class")
struct ClassRolesParserTests {
	@Test("a class lists its roles after does, among its parents", arguments: [
		TreeCase("role R { }\nclass C does R { }", "(role R (block))\n(class C does R (block))"),
		TreeCase(
			"role R { }\nrole Q { }\nclass C does R is Int does Q { }",
			"(role R (block))\n(role Q (block))\n(class C is Int does R does Q (block))"),
		TreeCase(
			"role R[::T] { }\nclass C does R[Int] { }",
			"(role R (sig (param ::T anonymous)) (block))\n(class C does R[Int] (block))"),
		TreeCase("role R { }\nclass C does R does R { }", "(role R (block))\n(class C does R does R (block))"),
	])
	func roles(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a role of a class carries the arguments written after its name")
	func roleArguments() throws {
		let all = try expressions("role R[::T, $x] { }\nclass C does R[Int, 'a'] { }")
		guard case .classDeclaration(let declaration) = all[1].kind else {
			Issue.record("not a class: \(all[1])")
			return
		}
		let role = try #require(declaration.roles.first)
		#expect(role.name == Name("R"))
		#expect(role.arguments?.text == "[Int, 'a']")
		#expect(role.arguments?.list.arguments.count == 2)
		#expect(role.text == "R[Int, 'a']")
		#expect(role.range == SourceRange(33, 44))
		#expect(declaration.parents.isEmpty)
	}

	@Test("what stands after does has to be a known type")
	func unknownRole() {
		let rejected = failure(of: "class C does Nope { }")
		#expect(rejected?.typeName == "X::InvalidType")
		#expect(rejected?.primary.message == "Invalid typename 'Nope'")
		#expect(rejected?.primary.position == 17)
	}
}

// MARK: - Attributes that come from roles

@Suite("Parser: attributes of roles used in a class")
struct RoleAttributeUseParserTests {
	@Test("a class may use the attributes of the roles in its head", arguments: [
		TreeCase(
			"role R { has $!secret = 7 }\nclass C does R { method m { $!secret } }",
			"(role R (block (has $!secret (= (int 7)))))\n(class C does R (block (method m (block (attr $!secret)))))"),
		TreeCase(
			"role R[::T] { has $!s }\nclass C does R[Int] { method m { $!s } }",
			"(role R (sig (param ::T anonymous)) (block (has $!s)))\n"
				+ "(class C does R[Int] (block (method m (block (attr $!s)))))"),
		TreeCase(
			"role A { has $!x }\nrole B does A { }\nclass C does B { method m { $!x } }",
			"(role A (block (has $!x)))\n(role B does A (block))\n(class C does B (block (method m (block (attr $!x)))))"),
		TreeCase(
			"role R { has $.a }\nrole R[::T] { has $!b }\nclass C does R[Int] { method m { $!a; $!b } }",
			"(role R (block (has $.a)))\n(role R (sig (param ::T anonymous)) (block (has $!b)))\n"
				+ "(class C does R[Int] (block (method m (block (attr $!a) (attr $!b)))))"),
	])
	func roleAttributes(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("an attribute neither the class nor its roles declare is still refused")
	func undeclared() {
		let rejected = failure(of: "role R { has $!secret }; class C does R { method m { $!nope } }")
		#expect(rejected?.typeName == "X::Attribute::Undeclared")
		#expect(rejected?.primary.message == "Attribute $!nope not declared in class C")
		#expect(failure(of: "class C { method m { $!nope } }")?.typeName == "X::Attribute::Undeclared")
	}

	@Test("a role has to declare the attributes it uses itself")
	func roleUsesOwnAttributesOnly() {
		let rejected = failure(of: "role A { has $!x }; role B does A { method m { $!x } }")
		#expect(rejected?.primary.message == "Attribute $!x not declared in role B")
	}

	@Test("with a role the parser has not read, the attributes of a class are not checked")
	func unknownRole() throws {
		// `Int` stands for any type that was declared somewhere else.
		#expect(
			try tree("class C does Int { method m { $!nope } }")
				== "(class C does Int (block (method m (block (attr $!nope)))))")
		#expect(
			try tree("role B does Int { }\nclass C does B { method m { $!nope } }")
				== "(role B does Int (block))\n(class C does B (block (method m (block (attr $!nope)))))")
	}
}

// MARK: - Methods named with their type

@Suite("Parser: method calls that name the type of the method")
struct QualifiedMethodCallParserTests {
	@Test("a type and two colons in front of the method name say where the method is taken from", arguments: [
		TreeCase("$x.Int::m()", "(method-of Int m (var $x))"),
		TreeCase("$x.Int::m", "(method-of Int m (var $x))"),
		TreeCase("$x.Int::m(1, :a)", "(method-of Int m (var $x) (int 1) (named a (name True)))"),
		TreeCase("$x.Int::m: 5", "(method-of Int m (var $x) (int 5))"),
		TreeCase("$x.A::B::m()", "(method-of A::B m (var $x))"),
		TreeCase("$x.Nope::m()", "(method-of Nope m (var $x))"),
		TreeCase("$x.Int::m.n", "(method n (method-of Int m (var $x)))"),
		TreeCase("$x .Int::m()", "(method-of Int m (var $x))"),
		TreeCase(
			"class C { method n { self.Int::TWEAK() } }",
			"(class C (block (method n (block (method-of Int TWEAK (self))))))"),
		TreeCase(#""a$x.Int::m()b""#, #"(interp "a" (method-of Int m (var $x)) "b")"#),
	])
	func calls(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the node carries the type, the name of the method and their places")
	func fields() throws {
		let all = try expressions("$x.A::B::m(1)")
		guard case .qualifiedMethodCall(let call) = all[0].kind else {
			Issue.record("not a qualified method call: \(all[0])")
			return
		}
		#expect(call.qualifier.name == Name(parts: ["A", "B"]))
		#expect(call.qualifier.range == SourceRange(3, 7))
		#expect(call.qualifier.arguments == nil)
		#expect(call.name == "m")
		#expect(call.nameRange == SourceRange(9, 10))
		#expect(call.arguments.arguments.count == 1)
		#expect(all[0].range == SourceRange(0, 13))
	}

	@Test("a name has to follow the colons")
	func missingName() {
		#expect(failure(of: "$x.Int::")?.typeName == "X::Syntax::Malformed")
	}

	@Test("a qualified name of a metaobject method is not yet implemented")
	func metaMethod() {
		#expect(failure(of: "$x.^Int::m()")?.typeName == "X::NYI")
	}
}

// MARK: - The surroundings as types

@Suite("Parser: the class, the role and the package around a term")
struct CompileTimeTypeParserTests {
	@Test("in a role the class is the one the role is added to, and the role is the role", arguments: [
		TreeCase("role R { method m { $?CLASS } }", "(role R (block (method m (block (composing-class R)))))"),
		TreeCase("role R { method m { ::?CLASS } }", "(role R (block (method m (block (composing-class R)))))"),
		TreeCase("role R { method m { $?ROLE } }", "(role R (block (method m (block (current-role R)))))"),
		TreeCase("role R { method m { ::?ROLE } }", "(role R (block (method m (block (current-role R)))))"),
		TreeCase("class C { method m { $?CLASS } }", "(class C (block (method m (block (current-class C)))))"),
		TreeCase(
			"role R { my class I { method m { $?ROLE; $?CLASS } } }",
			"(role R (block (my class I (block (method m (block (current-role R) (current-class I)))))))"),
	])
	func classAndRole(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the package is a term anywhere", arguments: [
		TreeCase("$?PACKAGE", "(current-package)"),
		TreeCase("::?PACKAGE", "(current-package)"),
		TreeCase("$?PACKAGE.^name", "(meta-method name (current-package))"),
		TreeCase("role R { method m { $?PACKAGE } }", "(role R (block (method m (block (current-package)))))"),
	])
	func package(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the role is unknown outside of a role", arguments: ["$?ROLE", "class C { method m { $?ROLE } }"])
	func roleOutsideRole(code: String) {
		#expect(failure(of: code)?.typeName == "X::Undeclared", "parsing \(code)")
	}

	@Test("written as the name of a type, a role that is not around is a symbol nothing has", arguments: [
		"::?ROLE", "sub f { ::?ROLE }", "module M { ::?ROLE }",
	])
	func roleTypeOutsideRole(code: String) {
		#expect(failure(of: code)?.typeName == "X::NoSuchSymbol", "parsing \(code)")
	}
}

// MARK: - Types with arguments

@Suite("Parser: types with arguments in square brackets")
struct ParameterizedTypeParserTests {
	@Test("square brackets directly after the name of a type hold its arguments", arguments: [
		TreeCase("Int[Str]", "(type-of Int (type Str))"),
		TreeCase("Int[Str, 'a']", #"(type-of Int (type Str) (str "a"))"#),
		TreeCase("Int[ Str ]", "(type-of Int (type Str))"),
		TreeCase("Int[]", "(type-of Int)"),
		TreeCase("Int[Str].new", "(method new (type-of Int (type Str)))"),
		TreeCase("Int[Num[Str]]", "(type-of Int (type-of Num (type Str)))"),
		TreeCase("Int[:x]", "(type-of Int (named x (name True)))"),
		TreeCase("X::AdHoc[Int]", "(type-of X::AdHoc (type Int))"),
		TreeCase("role R[::T] { }\nR[Int]", "(role R (sig (param ::T anonymous)) (block))\n(type-of R (type Int))"),
	])
	func terms(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the node carries the name, the arguments and their text")
	func fields() throws {
		let all = try expressions("Int[Str, 5]")
		guard case .parameterizedType(let type) = all[0].kind else {
			Issue.record("not a type with arguments: \(all[0])")
			return
		}
		#expect(type.name == Name("Int"))
		#expect(type.definedness == nil)
		#expect(type.arguments?.text == "[Str, 5]")
		#expect(type.arguments?.list.range == SourceRange(3, 11))
		#expect(type.range == SourceRange(0, 11))
		#expect(type.text == "Int[Str, 5]")
	}

	@Test("a type with arguments is the type of a parameter", arguments: [
		TreeCase("sub f(Int[Str] $v) { }", "(sub f (sig (param Int[Str] $v)) (block))"),
		TreeCase("sub f(Int[Str]:D $v) { }", "(sub f (sig (param Int[Str]:D $v)) (block))"),
	])
	func parameterTypes(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the arguments need their closing bracket")
	func unclosed() {
		#expect(failure(of: "Int[Str")?.primary.kind == .failGoal(dba: "type arguments", goal: "']'", lineReal: 1))
	}

	@Test("does and but take a type, a type with arguments or a list of types on the right", arguments: [
		TreeCase("$x but Int", "(infix but (var $x) (type Int))"),
		TreeCase("$x does Int", "(infix does (var $x) (type Int))"),
		TreeCase("$x does (Int, Str)", "(infix does (var $x) (group (list , (type Int) (type Str))))"),
		TreeCase("$x but Int[Str]", "(infix but (var $x) (type-of Int (type Str)))"),
		TreeCase("$x but 'five'", #"(infix but (var $x) (str "five"))"#),
	])
	func mixinOperators(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("does and but do not chain")
	func mixinOperatorsDoNotChain() {
		#expect(failure(of: "$x does Int does Str")?.typeName == "X::Syntax::NonAssociative")
		#expect(failure(of: "$x but Int but Str")?.typeName == "X::Syntax::NonAssociative")
	}

	@Test("methods of the metaobject take arguments by position and by name", arguments: [
		TreeCase("$x.^attributes(:local)", "(meta-method attributes (var $x) (named local (name True)))"),
		TreeCase("$x.^parents(:local(1))", "(meta-method parents (var $x) (named local (group (int 1))))"),
		TreeCase("$x.^can('m')", #"(meta-method can (var $x) (str "m"))"#),
		TreeCase("$x.^mro", "(meta-method mro (var $x))"),
	])
	func metaMethodArguments(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}
}

// MARK: - Conditions and literals in signatures

@Suite("Parser: conditions and literal values in signatures")
struct ConstrainedParameterParserTests {
	@Test("a condition after where is a block or an expression that ends at a comma", arguments: [
		TreeCase(
			"sub f($v where { $_ > 0 }) { }",
			"(sub f (sig (param $v (where (block (chain (var $_) > (int 0)))))) (block))"),
		TreeCase("sub f($v where $_ > 0) { }", "(sub f (sig (param $v (where (chain (var $_) > (int 0))))) (block))"),
		TreeCase("sub f($v where 5, $w) { }", "(sub f (sig (param $v (where (int 5))) (param $w)) (block))"),
		TreeCase("sub f($v where Int) { }", "(sub f (sig (param $v (where (type Int)))) (block))"),
		TreeCase(
			"sub f($v where { $v > 0 }) { }",
			"(sub f (sig (param $v (where (block (chain (var $v) > (int 0)))))) (block))"),
		TreeCase(
			"sub f($w, $v where { $v > $w }) { }",
			"(sub f (sig (param $w) (param $v (where (block (chain (var $v) > (var $w)))))) (block))"),
		TreeCase(
			"sub f(Int $v where 5 = 3) { }", "(sub f (sig (param Int $v (where (int 5)) (= (int 3)))) (block))"),
		TreeCase("sub f($v is copy where Int) { }", "(sub f (sig (param $v is copy (where (type Int)))) (block))"),
		TreeCase(
			"sub f($v where Int where Str) { }",
			"(sub f (sig (param $v (where (type Int)) (where (type Str)))) (block))"),
		TreeCase("sub f(Int where 5) { }", "(sub f (sig (param Int anonymous (where (int 5)))) (block))"),
		TreeCase("sub f(:$v where 5) { }", "(sub f (sig (param :v $v (where (int 5)))) (block))"),
		TreeCase("sub f($v? where 5) { }", "(sub f (sig (param $v? (where (int 5)))) (block))"),
		TreeCase(
			"class A { method m($v where { $v > 0 }) { } }",
			"(class A (block (method m (sig (param $v (where (block (chain (var $v) > (int 0)))))) (block))))"),
	])
	func conditions(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a condition has a scope of its own")
	func conditionScope() throws {
		let environment = TestEnvironment(declared: commonVariables)
		let program = try Parser.parse("sub f($v where { $_ }, $w where 5) { }", environment: environment)
		#expect(environment.openedKinds == [.routine, .constraint, .block, .constraint])
		guard case .expression(let expression)? = program.statements.first?.kind,
			case .routine(let routine) = expression.kind
		else {
			Issue.record("not a routine: \(program.treeDescription)")
			return
		}
		let parameters = routine.signature?.parameters ?? []
		#expect(parameters.map { $0.constraints.count } == [1, 1])
		#expect(parameters.first?.constraints.first?.scope == environment.openedScopes[1])
		#expect(parameters.last?.constraints.first?.scope == environment.openedScopes[3])
		#expect(parameters.map { $0.isLiteral } == [false, false])
	}

	@Test("a condition needs an expression, and only a default value may follow it", arguments: [
		"sub f($v where) { }", "sub f($v where 1 is copy) { }", "sub f($v where 1?) { }",
	])
	func malformedConditions(code: String) {
		#expect(failure(of: code)?.typeName == "X::Syntax::Malformed", "parsing \(code)")
	}

	@Test("a condition belongs in front of the default value")
	func conditionAfterDefault() {
		#expect(failure(of: "sub f($v = 3 where 1) { }")?.typeName == "X::Parameter::AfterDefault")
	}

	@Test("a literal value is a parameter of its type that only an equal argument fits", arguments: [
		TreeCase("multi f(0) { }", "(multi sub f (sig (param Int literal (where (int 0)))) (block))"),
		TreeCase("multi f('a') { }", #"(multi sub f (sig (param Str literal (where (str "a")))) (block))"#),
		TreeCase(#"multi f("a") { }"#, #"(multi sub f (sig (param Str literal (where (str "a")))) (block))"#),
		TreeCase("multi f(1.5) { }", "(multi sub f (sig (param Rat literal (where (rat 1.5)))) (block))"),
		TreeCase("multi f(1e0) { }", "(multi sub f (sig (param Num literal (where (num 1e0)))) (block))"),
		TreeCase("multi f(-1) { }", "(multi sub f (sig (param Int literal (where (prefix - (int 1))))) (block))"),
		TreeCase("multi f(+1) { }", "(multi sub f (sig (param Int literal (where (int 1)))) (block))"),
		TreeCase(
			"multi f(0, $v) { }", "(multi sub f (sig (param Int literal (where (int 0))) (param $v)) (block))"),
		TreeCase("sub f(0) { }", "(sub f (sig (param Int literal (where (int 0)))) (block))"),
		TreeCase(
			"multi f(0 where Int) { }",
			"(multi sub f (sig (param Int literal (where (int 0)) (where (type Int)))) (block))"),
	])
	func literals(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the node of a literal parameter says so and has no variable")
	func literalFields() throws {
		let all = try expressions("multi f(-1) { }")
		guard case .routine(let routine) = all[0].kind, let parameter = routine.signature?.parameters.first else {
			Issue.record("not a routine with a parameter: \(all[0])")
			return
		}
		#expect(parameter.isLiteral)
		#expect(parameter.variable == nil)
		#expect(parameter.kind == .positional)
		#expect(!parameter.isOptional)
		#expect(parameter.type?.name == Name("Int"))
		#expect(parameter.type?.range == SourceRange(8, 10))
		#expect(parameter.constraints.count == 1)
		#expect(parameter.range == SourceRange(8, 10))
	}

	@Test("a literal takes no type in front of it and no mark after it")
	func literalErrors() {
		#expect(failure(of: "multi f(Int 0) { }")?.typeName == "X::Parameter::MultipleTypeConstraints")
		#expect(failure(of: "multi f(0?) { }")?.typeName == "X::Syntax::Malformed")
	}

	@Test("forms of conditions and literals outside the supported subset are not yet implemented", arguments: [
		#"multi f("a$x") { }"#,
		"class A { method m($s where 1: $v) { } }",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}
}

// MARK: - The default candidate

@Suite("Parser: the trait that marks the default candidate")
struct DefaultCandidateParserTests {
	@Test("is default stands between the signature and the body", arguments: [
		TreeCase("multi f($v) is default { }", "(multi sub f (sig (param $v)) (is default) (block))"),
		TreeCase("sub f is default { }", "(sub f (is default) (block))"),
		TreeCase("multi f($v) { }", "(multi sub f (sig (param $v)) (block))"),
		TreeCase(
			"class A { multi method m($v) is default { } }",
			"(class A (block (multi method m (sig (param $v)) (is default) (block))))"),
	])
	func trait(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the trait written twice is noted and counts once")
	func duplicate() throws {
		var parser = Parser(
			source: Source("multi f($v) is default is default { }"), environment: TestEnvironment(declared: commonVariables))
		let program = try parser.parseProgram()
		#expect(program.treeDescription == "(multi sub f (sig (param $v)) (is default) (block))")
		#expect(parser.worries.map { $0.message } == ["Duplicate 'is default' trait"])
	}

	@Test("other traits of routines are not yet implemented", arguments: [
		"sub f is default(True) { }",
		"class A { method m is assoc<left> { } }",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a trait nobody defines is unknown")
	func unknownTrait() {
		#expect(failure(of: "sub f is nonsense { }")?.typeName == "X::Comp::Trait::Unknown")
	}

	@Test("returns and of name the type of a method without a signature of its own", arguments: [
		TreeCase("class A { method m returns Int { 1 } }", "(class A (block (method m (sig (returns Int)) (block (int 1)))))"),
		TreeCase("class A { method m of Int { 1 } }", "(class A (block (method m (sig (returns Int)) (block (int 1)))))"),
		TreeCase("class A { submethod s returns Str:D { } }", "(class A (block (submethod s (sig (returns Str:D)) (block))))"),
	])
	func methodReturnTypeWithoutSignature(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}
}

// MARK: - Subsets

@Suite("Parser: subset declarations")
struct SubsetParserTests {
	@Test("a subset has a name, optionally a type it narrows and a condition", arguments: [
		TreeCase(
			"subset Pos of Int where { $_ > 0 }", "(subset Pos of Int (where (block (chain (var $_) > (int 0)))))"),
		TreeCase("subset Pos of Int where $_ > 0", "(subset Pos of Int (where (chain (var $_) > (int 0))))"),
		TreeCase("subset Pos of Int", "(subset Pos of Int)"),
		TreeCase("subset Pos where 5", "(subset Pos (where (int 5)))"),
		TreeCase("subset Pos", "(subset Pos)"),
		TreeCase("my subset Pos of Int:D where 5", "(my subset Pos of Int:D (where (int 5)))"),
		TreeCase("our subset A::B of Int", "(our subset A::B of Int)"),
		TreeCase("subset Pos of Int where 1, 2", "(subset Pos of Int (where (list , (int 1) (int 2))))"),
		TreeCase("subset Pos of Int[Str]", "(subset Pos of Int[Str])"),
	])
	func declarations(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a subset takes the export trait on either side of the type it narrows, in front of the condition", arguments: [
		TreeCase("subset S of Int is export", "(subset S of Int (is export))"),
		TreeCase("subset S is export of Int", "(subset S of Int (is export))"),
		TreeCase("subset S is export(:a) of Int", "(subset S of Int (is export) (tags a))"),
		TreeCase("subset S is export", "(subset S (is export))"),
		TreeCase("my subset S of Int is export", "(my subset S of Int (is export))"),
		TreeCase(
			"subset S of Int is export where { $_ > 0 }",
			"(subset S of Int (is export) (where (block (chain (var $_) > (int 0)))))"),
	])
	func exportTrait(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the name of a subset is a type once the declaration has been read", arguments: [
		TreeCase("subset Pos of Int; sub f(Pos $v) { }", "(subset Pos of Int)\n(sub f (sig (param Pos $v)) (block))"),
		TreeCase("subset Pos of Int; Pos", "(subset Pos of Int)\n(type Pos)"),
		TreeCase(
			"subset Pos of Int where 5; subset Small of Pos",
			"(subset Pos of Int (where (int 5)))\n(subset Small of Pos)"),
	])
	func nameIsType(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the node carries the declarator, the name, the type and the condition")
	func fields() throws {
		let all = try expressions("my subset Pos of Int where 5")
		guard case .subsetDeclaration(let declaration) = all[0].kind else {
			Issue.record("not a subset: \(all[0])")
			return
		}
		#expect(declaration.scope == .my)
		#expect(declaration.name == Name("Pos"))
		#expect(declaration.nameRange == SourceRange(10, 13))
		#expect(declaration.baseType?.name == Name("Int"))
		#expect(declaration.baseType?.range == SourceRange(17, 20))
		#expect(declaration.constraint != nil)
		#expect(all[0].range == SourceRange(0, 28))
	}

	@Test("the environment learns the type after the condition, which has a scope of its own")
	func environment() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse("subset Pos of Int where { $_ > 0 }", environment: environment)
		#expect(environment.declaredTypes.map { $0.symbol.name.text } == ["Pos"])
		#expect(environment.declaredTypes.map { $0.symbol.scope } == [.our])
		#expect(environment.openedKinds == [.constraint, .block])
		#expect(environment.depth == 1)
	}

	@Test("the type a subset narrows has to be known, and its name free")
	func errors() {
		let unknown = failure(of: "subset Pos of Nope")
		#expect(unknown?.typeName == "X::InvalidType")
		#expect(unknown?.primary.message == "Invalid typename 'Nope'")
		#expect(unknown?.primary.position == 18)
		#expect(failure(of: "subset Pos of Int; subset Pos of Int")?.typeName == "X::Redeclaration")
		#expect(failure(of: "class Pos { }; subset Pos of Int")?.typeName == "X::Redeclaration")
		#expect(failure(of: "subset Pos where")?.typeName == "X::Syntax::Malformed")
	}

	@Test("forms of subsets outside the supported subset are not yet implemented", arguments: [
		"subset Pos:ver<1> of Int",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}
}
