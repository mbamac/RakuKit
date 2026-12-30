// Tests of the parser for the forms around roles and metaobjects: package
// declarators a module adds, methods of the metaobject, traits of the
// program on roles and packages, a type as the word of a trait, a package
// with a stash, and what is refused. Expected errors come from running the
// language.

import RakuKitSyntax
import Testing

/// An environment whose module `M` gives the declarators of the given words.
private func declaring(_ words: [String], declared: [String] = commonVariables) -> TestEnvironment {
	let environment = TestEnvironment(declared: declared)
	environment.declaratorsByModule["M"] = words.enumerated().map {
		PackageDeclarator(word: $0.element, metaclass: CompileTimeValueID($0.offset + 1))
	}
	return environment
}

private func program(_ code: String, _ environment: TestEnvironment) throws -> Program {
	return try Parser.parse(code, environment: environment)
}

/// The word of the declarator of each class and role of a text, in the order
/// the parser finished them; "-" for a type declared without one.
private func declaratorWords(_ code: String, _ environment: TestEnvironment) throws -> [String] {
	_ = try program(code, environment)
	return environment.completedTypes.map { type in
		switch type {
		case .classDeclaration(let declaration):
			return declaration.declarator?.word ?? "-"
		case .roleDeclaration(let declaration):
			return declaration.declarator?.word ?? "-"
		}
	}
}

/// The tree of the last statement of a text.
private func lastTree(_ code: String, _ environment: TestEnvironment) throws -> String {
	let statements = try program(code, environment).statements
	return try #require(statements.last).treeDescription
}

private func refusal(_ code: String, _ environment: TestEnvironment) -> ParseFailure? {
	do {
		let parsed = try program(code, environment)
		Issue.record("expected a syntax failure for \(code.debugDescription), got \(parsed.treeDescription)")
		return nil
	} catch let failure as ParseFailure {
		return failure
	} catch {
		Issue.record("expected a ParseFailure, got \(error)")
		return nil
	}
}

@Suite("Parser: package declarators a module adds")
struct AddedDeclaratorParserTests {
	@Test("a new word declares the way class does")
	func newWord() throws {
		let environment = declaring(["controller"])
		#expect(try lastTree("use M; controller Home { }", environment) == "(controller Home (block))")
		#expect(environment.completedTypes.count == 1)
		guard case .classDeclaration(let declaration) = try #require(environment.completedTypes.first) else {
			Issue.record("not a class")
			return
		}
		#expect(declaration.declarator?.word == "controller")
		#expect(declaration.declarator?.metaclass == CompileTimeValueID(1))
		#expect(!declaration.isGrammar)
	}

	@Test("the word works with a declarator of a scope, with unit and without a name", arguments: [
		"use M; my controller Home { }",
		"use M; our controller Home { }",
		"use M; unit controller Home;",
		"use M; controller { }",
	])
	func forms(code: String) throws {
		let environment = declaring(["controller"])
		let statements = try program(code, environment).statements
		#expect(try #require(statements.last).treeDescription.contains("controller"), "parsing \(code)")
	}

	@Test("a word with a metaclass of its own replaces the way of class, grammar and role")
	func replaced() throws {
		#expect(try declaratorWords("use M; class A { }; role R { }; grammar G { }", declaring(["class", "role", "grammar"]))
			== ["class", "role", "grammar"])
		#expect(try declaratorWords("class A { }; role R { }", declaring(["class", "role"])) == ["-", "-"])
	}

	@Test("an entry holds from the use statement on, not before and not for the class around")
	func position() throws {
		#expect(try declaratorWords("class A { }; use M; class B { }", declaring(["class"])) == ["-", "class"])
		#expect(try declaratorWords("class A { use M; }", declaring(["class"])) == ["-"])
	}

	@Test("the entries end with the block the use stands in")
	func endOfBlock() throws {
		#expect(try declaratorWords("{ use M; class A { } }; class B { }", declaring(["class"])) == ["class", "-"])
		#expect(try lastTree("{ use M }; controller 5", declaring(["controller"])) == "(call controller (int 5))")
	}

	@Test("the declarators of the place a text is compiled at hold from its start")
	func atStart() throws {
		let environment = TestEnvironment(declared: commonVariables)
		environment.declaratorsAtStart = [PackageDeclarator(word: "controller", metaclass: CompileTimeValueID(1))]
		#expect(try lastTree("controller Home { }", environment) == "(controller Home (block))")
	}

	@Test("the word is an ordinary name before a parenthesis")
	func ordinary() throws {
		#expect(try lastTree("use M; controller(1)", declaring(["controller"])) == "(call controller (int 1))")
	}

	@Test("a semicolon directly after the word is refused")
	func semicolon() {
		let rejected = refusal("use M; controller;", declaring(["controller"]))
		#expect(rejected?.typeName == "X::Comp::AdHoc")
		#expect(rejected?.primary.message == "Whitespace required after keyword 'controller'")
	}
}

@Suite("Parser: methods of the metaobject")
struct MetaobjectMethodParserTests {
	@Test("a method with a caret stands beside a method of the same name", arguments: [
		"class A { method ^m($o) { }; method m() { } }",
		"class A { method m() { }; method ^m($o) { } }",
		"use MONKEY-TYPING; class A { }; augment class A { method ^m($o) { } }",
	])
	func besideMethod(code: String) throws {
		#expect(try tree(code).contains("(method ^m (sig (param $o))"), "parsing \(code)")
	}

	@Test("a second method of the metaobject under a name is refused")
	func twice() {
		let rejected = failure(of: "class A { method ^m($o) { }; method ^m($o) { } }")
		#expect(rejected?.typeName == "X::Comp::AdHoc")
		#expect(rejected?.primary.message == "Package 'A' already has a meta-method 'm'")
	}

	@Test("the other forms are not yet implemented", arguments: [
		"class A { multi method ^m($o) { } }",
		"class A { submethod ^m($o) { } }",
		"class A { my method ^m($o) { } }",
		"role R { method ^m($o) { } }",
		"module M { method ^m($o) { } }",
		"method ^m($o) { }",
	])
	func refused(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}
}

@Suite("Parser: traits of the program on roles and packages")
struct TypeTraitParserTests {
	@Test("a role takes a trait of the program in its head and after also", arguments: [
		TreeCase("role R is cecha { }", "(role R (is cecha) (block))"),
		TreeCase("role R is cecha('x') { }", #"(role R (is cecha (group (str "x"))) (block))"#),
	])
	func role(_ testCase: TreeCase) throws {
		let environment = TestEnvironment()
		environment.traitModifiers = true
		#expect(try lastTree(testCase.code, environment) == testCase.tree, "parsing \(testCase.code)")
	}

	@Test("also adds the trait to the role")
	func alsoRole() throws {
		let environment = TestEnvironment()
		environment.traitModifiers = true
		#expect(try lastTree("role R { also is cecha }", environment).contains("(is cecha)"))
	}

	@Test("a module and a package take a trait of the program", arguments: [
		TreeCase("module M is cecha { }", "(module M (is cecha) (block))"),
		TreeCase("package P is cecha { }", "(package P (is cecha) (block))"),
		TreeCase("module M is cecha('x') { }", #"(module M (is cecha (group (str "x"))) (block))"#),
	])
	func packages(_ testCase: TreeCase) throws {
		let environment = TestEnvironment()
		environment.traitModifiers = true
		#expect(try lastTree(testCase.code, environment) == testCase.tree, "parsing \(testCase.code)")
	}

	@Test("a trait_mod of the text makes the trait known")
	func fromText() throws {
		let code = "multi trait_mod:<is>(Mu:U $m, :$cecha!) { }; module M is cecha { }"
		#expect(try lastTree(code, TestEnvironment()) == "(module M (is cecha) (block))")
	}

	@Test("without a trait_mod a word after is on a package is taken for a parent nothing has", arguments: [
		"module M is cecha { }", "package P is cecha { }",
	])
	func withoutTraitModifier(code: String) {
		#expect(failure(of: code)?.typeName == "X::Inheritance::UnknownParent", "parsing \(code)")
	}

	@Test("a word that names a type where the trait is read is marked", arguments: [
		("role description { }; sub f is description('x') { }", true),
		("sub f is description('x') { }", false),
		("role description { }; sub f is description { }", true),
	])
	func namesType(code: String, expected: Bool) throws {
		let environment = TestEnvironment()
		environment.traitModifiers = true
		_ = try program(code, environment)
		let routine = try #require(environment.completedRoutines.first(where: { $0.name?.text == "f" }))
		let trait = try #require(routine.customTraits.first)
		#expect(trait.namesType == expected, "parsing \(code)")
	}
}

@Suite("Parser: the class and role around as types, outside of them")
struct CompileTimeTypeOutsideParserTests {
	@Test("::?CLASS and ::?ROLE that nothing has", arguments: [
		("my ::?CLASS $x", "::?CLASS"),
		("sub f(::?CLASS $x) { }", "::?CLASS"),
		("class C { method m { ::?ROLE } }", "::?ROLE"),
		("module M { sub f { ::?CLASS } }", "::?CLASS"),
	])
	func outside(code: String, symbol: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::NoSuchSymbol", "parsing \(code)")
		#expect(rejected?.primary.fields.first { $0.name == "symbol" }?.value == .string(symbol), "parsing \(code)")
	}
}

@Suite("Parser: forms around roles that are refused or read")
struct RoleStageRefusalParserTests {
	@Test("a role parameter that only names a type takes no mark", arguments: [
		"role R[::T?] { }", "role R[::T!] { }",
	])
	func typeCaptureMarks(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Syntax::Malformed", "parsing \(code)")
		#expect(rejected?.primary.fields.first { $0.name == "what" }?.value == .string("parameter"), "parsing \(code)")
	}

	@Test("a variable after the capture takes the mark")
	func captureAndVariable() throws {
		#expect(try tree("role R[::T $?] { }").hasPrefix("(role R"))
	}

	@Test("a subset of a type that a signature captures is not yet implemented", arguments: [
		"role R[::T] { my subset S of T }",
		"sub f(::T $x) { my subset S of T }",
	])
	func subsetOfCapture(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a method of the metaobject called by a computed name is not yet implemented", arguments: [
		"$x.^$a", "$x.^\"m\"", "$x.^&a",
	])
	func computedName(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("HOW and WHAT are no methods of the metaobject", arguments: ["$x.^HOW", "$x.^WHAT"])
	func howAndWhat(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Comp::AdHoc", "parsing \(code)")
		#expect(rejected?.primary.message == "Cannot use .^ on a non-identifier method call", "parsing \(code)")
	}

	@Test("a class may take the name a module of a closed block had")
	func classAfterLexicalModule() throws {
		#expect(try tree("{ my module A { } }; class A { }").contains("(class A (block))"))
	}

	@Test("a name a module has in the same scope is taken", arguments: [
		"my module A { }; class A { }",
		"my module A { }; my module A { }",
		"my module A { }; module A { }",
		"module A { }; my module A { }",
		"module A { }; { module A { } }",
	])
	func nameOfModuleTaken(code: String) {
		#expect(failure(of: code)?.typeName == "X::Redeclaration", "parsing \(code)")
	}

	@Test("a module declared with my in another scope hides the one around it")
	func lexicalModuleHides() throws {
		#expect(throws: Never.self) { try tree("module A { }; { my module A { } }") }
		#expect(throws: Never.self) { try tree("{ my module A { } }; { my module A { } }; module A { }") }
	}

	@Test("the stash of a package is its WHO")
	func packageStash() throws {
		let shown = try tree("my package P { }; P::<x> = 1")
		#expect(shown.contains("(method WHO (call P))"), "\(shown)")
	}
}
