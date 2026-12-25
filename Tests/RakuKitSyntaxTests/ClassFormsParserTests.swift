// Tests of the parser for the forms of class declarations: traits of
// classes and roles, `also`, adverbs on names, the semicolon form after
// `unit`, classes with a name that is not declared, traits and groups of
// attributes, rules named with their grammar, and a call whose first
// argument takes a colon.
//
// Classes of errors and their fields come from running the language.

import RakuKitSyntax
import Testing

/// Code that is refused: the class of the error, the fields that are compared,
/// and, where given, the whole message and the offset.
struct ClassFormErrorCase: Sendable, CustomTestStringConvertible {
	let code: String
	let typeName: String
	let fields: [String: SyntaxError.FieldValue]
	let message: String?
	let position: Int?
	/// True when the error is the main one of a group of diagnostics; the
	/// class, the fields and the message are then those of that error.
	let grouped: Bool

	init(
		_ code: String, _ typeName: String, _ fields: [String: SyntaxError.FieldValue] = [:],
		message: String? = nil, position: Int? = nil, grouped: Bool = false
	) {
		self.grouped = grouped
		self.code = code
		self.typeName = typeName
		self.fields = fields
		self.message = message
		self.position = position
	}

	var testDescription: String {
		code.debugDescription
	}
}

func expectClassFormRefused(_ testCase: ClassFormErrorCase, sourceLocation: SourceLocation = #_sourceLocation) {
	let rejected = failure(of: testCase.code, sourceLocation: sourceLocation)
	let context: Comment = "parsing \(testCase.code.debugDescription)"
	if testCase.grouped {
		#expect(rejected?.typeName == "X::Comp::Group", context, sourceLocation: sourceLocation)
		#expect(rejected?.primary.typeName == testCase.typeName, context, sourceLocation: sourceLocation)
	} else {
		#expect(rejected?.typeName == testCase.typeName, context, sourceLocation: sourceLocation)
	}
	for (name, value) in testCase.fields {
		let found = rejected?.primary.fields.first(where: { $0.name == name })?.value
		#expect(found == value, "field \(name) of \(testCase.code.debugDescription)", sourceLocation: sourceLocation)
	}
	if let message = testCase.message {
		#expect(rejected?.primary.message == message, context, sourceLocation: sourceLocation)
	}
	if let position = testCase.position {
		#expect(rejected?.primary.position == position, context, sourceLocation: sourceLocation)
	}
}

/// The expressions of the statements of a program that are expressions.
private func formExpressions(_ code: String, environment: TestEnvironment = TestEnvironment(declared: commonVariables)) throws -> [Expr] {
	try Parser.parse(code, environment: environment).statements.compactMap { statement in
		if case .expression(let expression) = statement.kind {
			return expression
		}
		return nil
	}
}

/// The class declared by the last statement.
private func lastClass(_ code: String) throws -> ClassDeclaration {
	let expression = try #require(try formExpressions(code).last)
	guard case .classDeclaration(let declaration) = expression.kind else {
		Issue.record("not a class: \(expression)")
		throw UnexpectedClassForm()
	}
	return declaration
}

/// The role declared by the last statement.
private func lastRole(_ code: String) throws -> RoleDeclaration {
	let expression = try #require(try formExpressions(code).last)
	guard case .roleDeclaration(let declaration) = expression.kind else {
		Issue.record("not a role: \(expression)")
		throw UnexpectedClassForm()
	}
	return declaration
}

private struct UnexpectedClassForm: Error {}

private func expectFormTree(_ testCase: TreeCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let actual = try tree(testCase.code)
	#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)", sourceLocation: sourceLocation)
}

// MARK: - Traits

@Suite("Parser: traits of classes and roles")
struct ClassTraitFormsParserTests {
	@Test("is rw, is hidden and hides are kept in the node")
	func flags() throws {
		let both = try lastClass("class A is rw is hidden { }")
		#expect(both.isRW)
		#expect(both.isHidden)
		#expect(both.parents.isEmpty)
		let hiding = try lastClass("class P { }; class A hides P { }")
		#expect(hiding.parents.map { $0.name.text } == ["P"])
		#expect(hiding.hiddenParents.map { $0.name.text } == ["P"])
		#expect(!hiding.isRW)
		#expect(!hiding.isHidden)
	}

	@Test("a parent may have two colons in front of its name")
	func colonsInFrontOfParent() throws {
		let declaration = try lastClass("class P { }; class A is ::P { }")
		#expect(declaration.parents.map { $0.name.text } == ["P"])
		#expect(declaration.hiddenParents.isEmpty)
	}

	static let refusedCases: [ClassFormErrorCase] = [
		ClassFormErrorCase("class A is Nope { }", "X::Inheritance::UnknownParent", ["child": .string("A"), "parent": .string("Nope")]),
		ClassFormErrorCase("class A is nope { }", "X::Inheritance::UnknownParent", ["child": .string("A"), "parent": .string("nope")]),
		ClassFormErrorCase(
			"class A is readonly { }", "X::Inheritance::UnknownParent", ["child": .string("A"), "parent": .string("readonly")]),
		ClassFormErrorCase("class A hides Nope { }", "X::InvalidType", ["typename": .string("Nope")], position: 18),
		ClassFormErrorCase("class A does Nope { }", "X::InvalidType", ["typename": .string("Nope")]),
		ClassFormErrorCase(
			"class A is Int:D { }", "X::Inheritance::Unsupported",
			["child-typename": .string("A"), "parent": .type("Int")],
			message: "Int:D does not support inheritance, so A cannot inherit from it"),
		ClassFormErrorCase("class A is 5 { }", "X::Comp::AdHoc", message: "Invalid name", position: 11),
		ClassFormErrorCase("class A is A { }", "X::Inheritance::SelfInherit", ["name": .string("A")]),
		ClassFormErrorCase(
			"class P { }; class A hides P is P { }", "X::Comp::AdHoc", message: "Package 'A' already has parent 'P'"),
		ClassFormErrorCase(
			"class P { }; class A is P hides P { }", "X::Comp::AdHoc", message: "Package 'A' already has parent 'P'"),
	]

	@Test("traits that are refused", arguments: ClassTraitFormsParserTests.refusedCases)
	func refused(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	static let notComposedCases: [ClassFormErrorCase] = [
		ClassFormErrorCase(
			"class A {...}; class B is A { }", "X::Inheritance::NotComposed",
			["child-name": .string("B"), "parent-name": .string("A")],
			message: "'B' cannot inherit from 'A' because 'A' isn't composed yet (maybe it is stubbed)"),
		ClassFormErrorCase(
			"class A { class B is A { } }", "X::Inheritance::NotComposed",
			["child-name": .string("A::B"), "parent-name": .string("A")]),
		ClassFormErrorCase(
			"class A {...}; class B { also is A }", "X::Inheritance::NotComposed",
			["child-name": .string("B"), "parent-name": .string("A")]),
		ClassFormErrorCase(
			"class A { class B { also is A } }", "X::Inheritance::NotComposed",
			["child-name": .string("A::B"), "parent-name": .string("A")]),
	]

	@Test("a class that is not composed yet cannot be a parent", arguments: ClassTraitFormsParserTests.notComposedCases)
	func notComposed(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("a stub that was completed is a parent", arguments: [
		"class A {...}; class A { }; class B is A { }",
		"class A {...}; class A is Int { }; class B is A { }",
		"grammar A {...}; grammar A { }; grammar B is A { }",
		// A stub in an inner block is another class than the one of the same name outside.
		"my class A { }\n{ my class A { ... } }\nmy class B is A { }",
		"{ my class A { ... } }\nmy class A { }\nmy class B is A { }",
		"my class A { }\n{ my class A { ... }; my class A { } }\nmy class B is A { }",
	])
	func composed(code: String) throws {
		_ = try tree(code)
	}

	@Test("a role takes is rw and a parent for the classes it is added to")
	func roleTraits() throws {
		let writable = try lastRole("role R is rw { }")
		#expect(writable.isRW)
		#expect(writable.parents.isEmpty)
		let parented = try lastRole("role R is Int { }")
		#expect(parented.parents.map { $0.name.text } == ["Int"])
		#expect(!parented.isRW)
		let both = try lastRole("role R is rw is Int is Str { }")
		#expect(both.isRW)
		#expect(both.parents.map { $0.name.text } == ["Int", "Str"])
		let exported = try lastRole("role R is Int is export { }")
		#expect(exported.export != nil)
		#expect(exported.parents.map { $0.name.text } == ["Int"])
	}
}

// MARK: - also

@Suite("Parser: also in the body of a class or a role")
struct AlsoTraitParserTests {
	@Test("a trait after also joins the traits of the node", arguments: [
		TreeCase("class A { also is Int }", "(class A is Int (block (also is Int)))"),
		TreeCase("role R { }\nclass C { also does R }", "(role R (block))\n(class C does R (block (also does R)))"),
		TreeCase("class A { also is rw }", "(class A is rw (block (also is rw)))"),
		TreeCase("class A { also is hidden }", "(class A is hidden (block (also is hidden)))"),
		TreeCase("class P { }\nclass A { also hides P }", "(class P (block))\n(class A is P hides P (block (also hides P)))"),
		TreeCase("role R { also is Int }", "(role R is Int (block (also is Int)))"),
		TreeCase("role R { also is rw }", "(role R is rw (block (also is rw)))"),
		TreeCase("role Q { }\nrole R { also does Q }", "(role Q (block))\n(role R does Q (block (also does Q)))"),
		TreeCase("grammar G { also is Int }", "(grammar G is Int (block (also is Int)))"),
		TreeCase("unit class A;\nalso is Int;", "(class A is Int (block (also is Int)))"),
	])
	func trait(_ testCase: TreeCase) throws {
		try expectFormTree(testCase)
	}

	@Test("the traits of also stand behind those of the head")
	func order() throws {
		let declaration = try lastClass("class P { }; class Q { }; class A is P { has $.x; also is Q }")
		#expect(declaration.parents.map { $0.name.text } == ["P", "Q"])
		let withRoles = try lastClass("role R { }; role S { }; class A does R { also does S }")
		#expect(withRoles.roles.map { $0.name.text } == ["R", "S"])
	}

	@Test("also gives the class export and custom flags like the head")
	func exportAfterAlso() throws {
		let declaration = try lastClass("class A { also is export }")
		#expect(declaration.export != nil)
	}

	@Test("the attributes of a role taken in by also are used directly")
	func roleAttributesAfterAlso() throws {
		_ = try tree("role R { has $!r }; class C { also does R; method m { $!r } }")
	}

	static let refusedCases: [ClassFormErrorCase] = [
		ClassFormErrorCase("also is Int", "X::Comp::AdHoc", message: "Could not find target for 'also'", position: 0),
		ClassFormErrorCase("class A { method m { also is Int } }", "X::Comp::AdHoc", message: "Could not find target for 'also'"),
		ClassFormErrorCase("class A { sub f { also is Int } }", "X::Comp::AdHoc", message: "Could not find target for 'also'"),
		ClassFormErrorCase("class A { { also is Int } }", "X::Comp::AdHoc", message: "Could not find target for 'also'"),
		ClassFormErrorCase("role R { method m { also is Int } }", "X::Comp::AdHoc", message: "Could not find target for 'also'"),
		ClassFormErrorCase("class A { also 5 }", "X::Comp::AdHoc", message: "No valid trait found after 'also'", position: 15),
		ClassFormErrorCase(
			"class P { }; class A is P { also is P }", "X::Comp::AdHoc", message: "Package 'A' already has parent 'P'"),
		ClassFormErrorCase("class A { also is Nope }", "X::Inheritance::UnknownParent", ["child": .string("A"), "parent": .string("Nope")]),
	]

	@Test("also that has no target or no trait is refused", arguments: AlsoTraitParserTests.refusedCases)
	func refused(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("a class cannot take itself as a parent with also")
	func selfByAlso() {
		let rejected = failure(of: "class A { also is A }")
		#expect(rejected?.primary.message.contains("cannot inherit from itself") == true, "\(String(describing: rejected))")
	}
}

// MARK: - Adverbs on names

@Suite("Parser: adverbs on the names of types")
struct TypeNameAdverbParserTests {
	@Test("ver, auth and api are kept in the node of a class", arguments: [
		"class C:ver<1.2>:auth<me>:api<3> { }",
		"class C:ver(v1.2):auth<me>:api(3) { }",
		#"class C:ver("1." ~ 5):auth("me"):api<3> { }"#,
		"grammar C:ver<1.2>:auth<me>:api<3> { }",
	])
	func classAdverbs(code: String) throws {
		#expect(try lastClass(code).adverbs.map { $0.key } == ["ver", "auth", "api"], "parsing \(code)")
	}

	@Test("a role and a class without a declared name keep them as well")
	func otherAdverbs() throws {
		#expect(try lastRole("role R:ver<1>:auth<me> { }").adverbs.map { $0.key } == ["ver", "auth"])
		let anonymous = try #require(try formExpressions("anon class Foo:ver<1> { }").first)
		guard case .anonymousClass(let declaration) = anonymous.kind else {
			Issue.record("not an anonymous class")
			return
		}
		#expect(declaration.adverbs.map { $0.key } == ["ver"])
	}

	@Test("a parent may follow the adverbs")
	func adverbsThenParent() throws {
		let declaration = try lastClass("class C:ver<1> is Int { }")
		#expect(declaration.parents.map { $0.name.text } == ["Int"])
		#expect(declaration.adverbs.map { $0.key } == ["ver"])
	}

	static let refusedCases: [ClassFormErrorCase] = [
		ClassFormErrorCase(
			"class C:D { }", "X::Syntax::Type::Adverb", ["adverb": .string("D")],
			message: "Cannot use adverb D on a type name (only 'ver', 'auth' and 'api' are understood)"),
		ClassFormErrorCase("class C:foo { }", "X::Syntax::Type::Adverb", ["adverb": .string("foo")]),
		ClassFormErrorCase("class C:name<x> { }", "X::Syntax::Type::Adverb", ["adverb": .string("name")]),
		ClassFormErrorCase("role C:D { }", "X::Syntax::Type::Adverb", ["adverb": .string("D")]),
		ClassFormErrorCase("class :ver<1> { }", "X::Comp::AdHoc", message: "Unable to parse class definition"),
	]

	@Test("other adverbs are refused", arguments: TypeNameAdverbParserTests.refusedCases)
	func refused(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}
}

// MARK: - Forms of the head

@Suite("Parser: the form of a class declaration")
struct ClassDefinitionFormParserTests {
	static let unparsableCases: [ClassFormErrorCase] = [
		ClassFormErrorCase("class A", "X::Comp::AdHoc", message: "Unable to parse class definition", position: 7),
		ClassFormErrorCase("class A(Int) { }", "X::Comp::AdHoc", message: "Unable to parse class definition", position: 7),
		ClassFormErrorCase("class A<a> { }", "X::Comp::AdHoc", message: "Unable to parse class definition", position: 7),
		ClassFormErrorCase("class A[Int] { }", "X::Comp::AdHoc", message: "Unable to parse class definition"),
		ClassFormErrorCase("class A is Int, is Str { }", "X::Comp::AdHoc", message: "Unable to parse class definition"),
		ClassFormErrorCase("class A extends B { }", "X::Comp::AdHoc", message: "Unable to parse class definition", position: 8),
		ClassFormErrorCase("class 5A { }", "X::Comp::AdHoc", message: "Unable to parse class definition"),
		ClassFormErrorCase("class P { }; class is P { }", "X::Comp::AdHoc", message: "Unable to parse class definition"),
		ClassFormErrorCase("class A;", "X::UnitScope::MustHaveUnit", ["what": .string("class")], position: 8),
		ClassFormErrorCase("my class A;", "X::UnitScope::MustHaveUnit", ["what": .string("class")]),
		ClassFormErrorCase("class A { ", "X::Syntax::Missing", ["what": .string("block")]),
		ClassFormErrorCase("class A { } 5", "X::Syntax::Confused"),
		ClassFormErrorCase("class.new", "X::Comp::AdHoc"),
	]

	@Test("what is no declaration of a class", arguments: ClassDefinitionFormParserTests.unparsableCases)
	func unparsable(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	static let pseudoPackageCases: [ClassFormErrorCase] = [
		ClassFormErrorCase(
			"class OUR::E { }", "X::PseudoPackage::InDeclaration",
			["pseudo-package": .string("OUR"), "action": .string("package name")],
			message: "Cannot use pseudo package OUR in package name"),
		ClassFormErrorCase("class MY::E { }", "X::PseudoPackage::InDeclaration", ["pseudo-package": .string("MY")]),
		ClassFormErrorCase("class CORE::E { }", "X::PseudoPackage::InDeclaration", ["pseudo-package": .string("CORE")]),
	]

	@Test("a pseudo-package is no part of the name of a class", arguments: ClassDefinitionFormParserTests.pseudoPackageCases)
	func pseudoPackages(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("GLOBAL may stand in front of the name")
	func global() throws {
		_ = try tree("class GLOBAL::E { }")
	}

	@Test("two colons in front of a name change nothing")
	func colonsInFrontOfName() throws {
		let environment = TestEnvironment(declared: commonVariables)
		let program = try Parser.parse("class ::F { }", environment: environment)
		#expect(program.treeDescription == "(class F (block))")
		#expect(environment.declaredTypes.map { $0.symbol.name.text } == ["F"])
	}

	@Test("a class may have the name of the keyword, and its name is then a term")
	func classNamedClass() throws {
		let actual = try tree("class class { }; class.new")
		#expect(actual == "(class class (block))\n(method new (type class))")
		#expect(try tree("class class { }; class B { }").hasSuffix("(class B (block))"))
	}

	@Test("after anon the class has its name and nothing is declared for it", arguments: [
		"anon class Foo { }", "my $t = anon class Foo { }", "anon class Foo is Int { }",
	])
	func anonymousDeclaresNothing(code: String) throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse(code, environment: environment)
		#expect(environment.declaredTypes.isEmpty, "parsing \(code)")
		#expect(environment.completedTypes.isEmpty, "parsing \(code)")
		#expect(environment.openedKinds.contains(.classBody(Name("Foo"))), "parsing \(code)")
	}

	@Test("the node of an anon class holds the name as written")
	func anonymousName() throws {
		for code in ["anon class Foo { }", "anon grammar Foo { }"] {
			let expression = try #require(try formExpressions(code).first)
			guard case .anonymousClass(let declaration) = expression.kind else {
				Issue.record("not an anonymous class: \(code)")
				continue
			}
			#expect(declaration.name == Name("Foo"))
			#expect(declaration.isGrammar == code.contains("grammar"))
		}
	}

	@Test("an anon class is in the way of no class of its name", arguments: [
		"anon class Foo { }; class Foo { }",
		"class Foo { }; anon class Foo { }",
		"anon class Foo { }; anon class Foo { }",
	])
	func anonymousNoRedeclaration(code: String) throws {
		_ = try tree(code)
	}
}

// MARK: - unit

@Suite("Parser: unit class, unit grammar and unit role")
struct UnitTypeParserTests {
	@Test("the rest of the file is the body", arguments: [
		TreeCase("unit class A;", "(class A (block))"),
		TreeCase("unit class A;\nhas $.x;\nmethod m { 1 }", "(class A (block (has $.x) (method m (block (int 1)))))"),
		TreeCase("unit class A;\nsay 1;\nsay 2", "(class A (block (call say (int 1)) (call say (int 2))))"),
		TreeCase("unit class A is Int;\nhas $.x;", "(class A is Int (block (has $.x)))"),
		TreeCase("unit grammar G;\ntoken TOP { a }", #"(grammar G (block (token TOP (lit "a"))))"#),
		TreeCase("unit role R;\nmethod m { 1 }", "(role R (block (method m (block (int 1)))))"),
		TreeCase("unit class A { }", "(class A (block))"),
	])
	func body(_ testCase: TreeCase) throws {
		try expectFormTree(testCase)
	}

	@Test("a role after unit may take parameters")
	func parameters() throws {
		let declaration = try lastRole("unit role R[::T];")
		#expect(declaration.signature != nil)
	}

	@Test("statements in front of the declaration are allowed", arguments: [
		"use Foo;\nunit class A;", "my $v;\nunit class A;", "sub f { };\nunit class A;",
		"{ };\nunit class A;", "BEGIN 1;\nunit class A;",
	])
	func afterStatements(code: String) throws {
		_ = try tree(code)
	}

	@Test("the class is declared, and known in its own body")
	func declared() throws {
		let environment = TestEnvironment(declared: commonVariables)
		let program = try Parser.parse("unit class A;\nsay A.new", environment: environment)
		#expect(environment.declaredTypes.map { $0.symbol.name.text } == ["A"])
		#expect(environment.openedKinds == [.classBody(Name("A"))])
		#expect(program.treeDescription == "(class A (block (call say (method new (type A)))))")
	}

	@Test("a block form of a package may follow unit")
	func moduleBlock() throws {
		let statements = try parsedStatements("unit module M { }")
		#expect(statements.count == 1)
		guard case .expression(let expression)? = statements.first?.kind, case .package = expression.kind else {
			Issue.record("not a package")
			return
		}
	}

	static let refusedCases: [ClassFormErrorCase] = [
		ClassFormErrorCase("class B { }; unit class A;", "X::UnitScope::TooLate", ["what": .string("class")]),
		ClassFormErrorCase("unit class A; unit class B;", "X::UnitScope::TooLate", ["what": .string("class")]),
		ClassFormErrorCase("module B { }; unit class A;", "X::UnitScope::TooLate", ["what": .string("class")]),
		ClassFormErrorCase("unit module B; unit class A;", "X::UnitScope::TooLate", ["what": .string("class")]),
		ClassFormErrorCase("role B { }; unit grammar A;", "X::UnitScope::TooLate", ["what": .string("grammar")]),
		ClassFormErrorCase("class B { }; unit role A;", "X::UnitScope::TooLate", ["what": .string("role")]),
		ClassFormErrorCase("class B { }; { unit module M; }", "X::UnitScope::TooLate", ["what": .string("module")]),
		ClassFormErrorCase(
			"{ unit class A; }", "X::UnitScope::Invalid",
			["what": .string("class"), "where": .string("in a subscope"), "suggestion": .string("Please use the block form.")]),
		ClassFormErrorCase("{ unit role A; }", "X::UnitScope::Invalid", ["what": .string("role")]),
		ClassFormErrorCase("unit my class A;", "X::Syntax::Malformed", ["what": .string("unit")]),
		ClassFormErrorCase("my unit class A;", "X::Syntax::Malformed", grouped: true),
		ClassFormErrorCase("unit class A", "X::Comp::AdHoc", message: "Unable to parse class definition"),
	]

	@Test("the semicolon form where it cannot stand", arguments: UnitTypeParserTests.refusedCases)
	func refused(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}
}

// MARK: - Traits and groups of attributes

@Suite("Parser: traits of attributes and attributes declared together")
struct AttributeFormsParserTests {
	private func attribute(_ code: String) throws -> AttributeDeclaration {
		let declaration = try lastClass(code)
		for statement in declaration.body.statements {
			if case .expression(let expression) = statement.kind, case .attributeDeclaration(let attribute) = expression.kind {
				return attribute
			}
		}
		Issue.record("no attribute in \(code)")
		throw UnexpectedClassForm()
	}

	private func group(_ code: String) throws -> [AttributeDeclaration] {
		let declaration = try lastClass(code)
		for statement in declaration.body.statements {
			if case .expression(let expression) = statement.kind, case .attributeGroup(let attributes) = expression.kind {
				return attributes
			}
		}
		Issue.record("no group in \(code)")
		throw UnexpectedClassForm()
	}

	@Test("is required is kept with its argument")
	func required() throws {
		let bare = try attribute("class A { has $.x is required }")
		#expect(bare.requirement != nil)
		#expect(bare.requirement?.reason == nil)
		let reason = try attribute(#"class A { has $.x is required("why") }"#)
		#expect(reason.requirement?.reason?.treeDescription.contains(#"(str "why")"#) == true)
		let condition = try attribute("class A { has $.x is required(False) }")
		#expect(condition.requirement?.reason?.treeDescription.contains("False") == true)
		#expect(try attribute("class A { has $.x }").requirement == nil)
	}

	@Test("is readonly is kept, also next to is rw")
	func readonly() throws {
		#expect(try attribute("class A { has $.x is readonly }").isReadonly)
		let both = try attribute("class A is rw { has $.x is rw is readonly }")
		#expect(both.isReadonly)
		#expect(both.isRW)
		#expect(!(try attribute("class A { has $.x }")).isReadonly)
	}

	@Test("of names the type of the value or of the elements", arguments: [
		("class A { has @.a of int }", "int"), ("class A { has $.a of Int }", "Int"),
		("class A { has %.h of Str }", "Str"),
	])
	func ofType(code: String, name: String) throws {
		#expect(try attribute(code).type?.name.text == name, "parsing \(code)")
	}

	@Test("a type of an attribute may say that it takes defined values only, or name a package", arguments: [
		"class A { has Int:D $.x = 1 }",
		"class A { has Int:D $.x is required }",
		"class A { has Any:D $.x = 1 }",
		"class A { has Int:D @.a }",
		"class A { has Int:D %.h }",
		"class Foo::Bar { }; class A { has Foo::Bar $.a }",
	])
	func definedTypes(code: String) throws {
		_ = try tree(code)
	}

	static let refusedCases: [ClassFormErrorCase] = [
		ClassFormErrorCase("class A { has Int:D $.x }", "X::Syntax::Variable::MissingInitializer", ["what": .string("attribute")]),
		ClassFormErrorCase("class A { has Int:D $!x }", "X::Syntax::Variable::MissingInitializer", ["what": .string("attribute")]),
		ClassFormErrorCase(
			"class A { has Int $.a of Str }", "X::Syntax::Variable::ConflictingTypes",
			["outer": .type("Int"), "inner": .type("Str")],
			message: "Str not allowed here; variable list already declared with type Int"),
		ClassFormErrorCase(
			"class A { has Int (Str $.a) }", "X::Syntax::Variable::ConflictingTypes",
			["outer": .type("Int"), "inner": .type("Str")]),
		ClassFormErrorCase(
			"class A { has class B { } }", "X::Declaration::Scope",
			["scope": .string("has"), "declaration": .string("class")],
			message: "Cannot use 'has' with class declaration"),
		ClassFormErrorCase("class A { has role B { } }", "X::Declaration::Scope", ["declaration": .string("role")]),
		ClassFormErrorCase(
			"class A { has ($.a, $.b) = 1 }", "X::Comp::AdHoc",
			message: "Cannot assign to a list of 'has' scoped declarations"),
		ClassFormErrorCase(
			"class A { has ($.a, $.b) := 1 }", "X::Comp::AdHoc",
			message: "Cannot assign to a list of 'has' scoped declarations"),
		ClassFormErrorCase("class A { has ($.a, $.b) is default(1) }", "X::NYI"),
	]

	@Test("forms of attributes that are refused", arguments: AttributeFormsParserTests.refusedCases)
	func refused(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("several attributes are declared at once", arguments: [
		TreeCase("class A { has ($a, $.b, @!c) }", "(class A (block (has-group (has $a) (has $.b) (has @!c))))"),
		TreeCase("class A { has Int ($.a, $.b) }", "(class A (block (has-group (has Int $.a) (has Int $.b))))"),
		TreeCase("class A { has (Int $.a, Str $.b) }", "(class A (block (has-group (has Int $.a) (has Str $.b))))"),
		TreeCase("class A { has ( $.this,\n $.that ) }", "(class A (block (has-group (has $.this) (has $.that))))"),
	])
	func groups(_ testCase: TreeCase) throws {
		try expectFormTree(testCase)
	}

	@Test("the traits behind the parentheses hold for every attribute")
	func groupTraits() throws {
		let writable = try group("class A { has ($.x, $.y) is rw }")
		#expect(writable.map { $0.isRW } == [true, true])
		let readonly = try group("class A { has ($.x, $.y) is readonly }")
		#expect(readonly.map { $0.isReadonly } == [true, true])
		let required = try group("class A { has ($.x, $.y) is required }")
		#expect(required.map { $0.requirement != nil } == [true, true])
	}

	@Test("the environment hears of every attribute of a group")
	func groupDeclarations() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse("class A { has ($a, $.b, @!c); method m { $a; $!b; @!c } }", environment: environment)
		#expect(environment.declaredAttributes.count == 3)
	}
}

// MARK: - Rules named with their grammar

@Suite("Parser: rules named with their grammar")
struct QualifiedSubruleParserTests {
	@Test("the name of the capture holds the whole name", arguments: [
		("<G::t>", "(rule G::t)"), ("<.G::t>", "(rule .G::t)"), ("<x=G::t>", "(rule x=G::t)"), ("<?G::t>", "(rule ?G::t)"),
	])
	func assertion(written: String, expected: String) throws {
		let shown = try tree("grammar G { token t { a } }; grammar H { token TOP { \(written) } }")
		#expect(shown.contains(expected), "parsing \(written): \(shown)")
	}

	@Test("a name of more than two parts")
	func deeper() throws {
		let shown = try tree("grammar A::B { token t { a } }; grammar H { token TOP { <A::B::t> } }")
		#expect(shown.contains("(rule A::B::t)"), "\(shown)")
	}

	@Test("the grammar may be declared further down")
	func later() throws {
		let shown = try tree("grammar H { token TOP { <Later::t> } }; grammar Later { token t { a } }")
		#expect(shown.contains("(rule Later::t)"), "\(shown)")
	}

	@Test("arguments for a rule named with its grammar are not yet implemented", arguments: [
		"grammar G { token t { a } }; grammar H { token TOP { <G::t(2)> } }",
		"grammar G { token t { a } }; grammar H { token TOP { <G::t: 2> } }",
	])
	func arguments(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}
}

// MARK: - A colon after the first argument

@Suite("Parser: a call whose first argument has a colon after it")
struct ListInvocantCallParserTests {
	@Test("the value in front of the colon is the invocant of a method", arguments: [
		("foo $a: 1, 2", "$a.foo(1, 2)"), ("foo $a : 1", "$a.foo(1)"), ("foo $a:", "$a.foo()"),
		("xyzzy { $^x }: 1, 2", "{ $^x }.xyzzy(1, 2)"), ("xyzzy { $^x } : 1", "{ $^x }.xyzzy(1)"),
		// Space written with a backslash is space as well.
		("xyzzy { $^x }\\ : 1", "{ $^x }.xyzzy(1)"),
		("(foo $a: 1)", "($a.foo(1))"),
	])
	func invocant(code: String, same: String) throws {
		#expect(try tree(code) == tree(same), "parsing \(code.debugDescription)")
	}

	@Test("a pair after a comma is a named argument, not a colon of an invocant")
	func pairIsNoInvocant() throws {
		let shown = try tree("say $x, :foo")
		#expect(shown.hasPrefix("(call say "), "\(shown)")
	}

	@Test("a pair right after the first argument is an adverb, which a variable does not take")
	func pairIsAnAdverb() {
		#expect(failure(of: "say $x :foo")?.typeName == "X::Syntax::Adverb")
	}

	@Test("a list in front of the colon is no invocant", arguments: ["foo $a, $b: 1", "foo 1, 2: 3"])
	func listIsNoInvocant(code: String) {
		#expect(failure(of: code) != nil)
	}
}
