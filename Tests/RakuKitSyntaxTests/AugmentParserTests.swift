// Tests of the parser for `augment`: the pragma it needs and its lexical
// reach, the node of the body, the traits and attributes it takes, the
// environment hook and the errors with their fields.
//
// Classes of errors and their fields come from running the language.

import RakuKitSyntax
import Testing

private func augmentation(_ code: String) throws -> TypeAugmentation {
	let program = try Parser.parse(code, environment: TestEnvironment(declared: commonVariables))
	let statement = try #require(program.statements.last)
	guard case .expression(let expression) = statement.kind, case .typeAugmentation(let augmentation) = expression.kind else {
		Issue.record("not an augmentation: \(program.treeDescription)")
		throw UnexpectedAugmentation()
	}
	return augmentation
}

private struct UnexpectedAugmentation: Error {}

private let pragma = "use MONKEY-TYPING; "

@Suite("Parser: augment")
struct AugmentParserTests {
	@Test("the node names the class and holds the body")
	func node() throws {
		let shown = try tree(pragma + "augment class Int { method m { 1 } }")
		#expect(shown.hasSuffix("(augment class Int (block (method m (block (int 1)))))"), "\(shown)")
		let declaration = try augmentation(pragma + "augment class Int { }")
		#expect(declaration.name == Name("Int"))
		#expect(!declaration.isGrammar)
		#expect(declaration.roles.isEmpty)
		#expect(declaration.nameRange == SourceRange(33, 36))
	}

	@Test("class and grammar mean the same here")
	func grammar() throws {
		let declaration = try augmentation(pragma + "grammar G { }; augment grammar G { token t { a } }")
		#expect(declaration.isGrammar)
		#expect(try augmentation(pragma + "grammar G { }; augment class G { }").name == Name("G"))
		#expect(try augmentation(pragma + "class A { }; augment grammar A { }").name == Name("A"))
	}

	@Test("the body is a class body, nothing is declared, and the environment is told at its end")
	func environment() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse(pragma + "augment class Int { method m { 1 } }", environment: environment)
		#expect(environment.declaredTypes.isEmpty)
		#expect(environment.completedTypes.isEmpty)
		#expect(environment.openedKinds.first == .classBody(Name("Int")))
		#expect(environment.augmentedTypes.map { $0.augmentation.name.text } == ["Int"])
		#expect(environment.augmentedTypes.map { $0.depth } == [1])
		#expect(environment.depth == 1)
	}

	@Test("a body may augment another class, which is announced first")
	func nested() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse(
			pragma + "class A { }; class B { }; augment class A { augment class B { } }", environment: environment)
		#expect(environment.augmentedTypes.map { $0.augmentation.name.text } == ["B", "A"])
	}

	@Test("the body takes what the body of a class takes", arguments: [
		"augment class Int { has $.x }",
		"augment class Int { method m { self } }",
		"augment class Int { class Inner { } }",
		"augment class Int { our $v }",
		"augment class Int { method m { $?CLASS } }",
		"augment class Int { { ... } }",
		"augment class Int is rw { }",
		"augment class Int is hidden { }",
	])
	func body(code: String) throws {
		_ = try tree(pragma + code)
	}

	@Test("a role is taken in after does and after also does")
	func roles() throws {
		let head = try augmentation(pragma + "role R { }; augment class Int does R { }")
		#expect(head.roles.map { $0.name.text } == ["R"])
		let also = try augmentation(pragma + "role R { }; augment class Int { also does R }")
		#expect(also.roles.map { $0.name.text } == ["R"])
	}

	@Test("an attribute the class declares is used directly")
	func knownAttribute() throws {
		_ = try tree(pragma + "class A { has $!x }; augment class A { method m { $!x } }")
		// A class of the same name in an inner block is another class.
		_ = try tree(pragma + "my class A { has $!x }; { my class A { has $!y } }; augment class A { method m { $!x } }")
		_ = try tree(pragma + "role R { has $!r }; class A does R { }; augment class A { method m { $!r } }")
	}

	@Test("an attribute the class does not declare is refused")
	func unknownAttribute() {
		let rejected = failure(of: pragma + "class A { has $!x }; augment class A { method m { $!nope } }")
		#expect(rejected?.typeName == "X::Attribute::Undeclared", "\(String(describing: rejected))")
	}

	static let refusedCases: [ClassFormErrorCase] = [
		ClassFormErrorCase(
			"augment class Int { }", "X::Syntax::Augment::WithoutMonkeyTyping",
			message: "augment not allowed without 'use MONKEY-TYPING'"),
		ClassFormErrorCase("augment class NoSuch { }", "X::Syntax::Augment::WithoutMonkeyTyping"),
		ClassFormErrorCase(
			"use MONKEY-TYPING; augment class NoSuch { }", "X::Augment::NoSuchType",
			["package-kind": .string("class"), "package": .string("NoSuch")],
			message: "You tried to augment class NoSuch, but it does not exist"),
		ClassFormErrorCase(
			"use MONKEY-TYPING; augment grammar NoSuch { }", "X::Augment::NoSuchType", ["package-kind": .string("grammar")]),
		ClassFormErrorCase(
			"use MONKEY-TYPING; augment class { }", "X::Anon::Augment", ["package-kind": .string("class")],
			message: "Cannot augment anonymous class"),
		ClassFormErrorCase("use MONKEY-TYPING; augment grammar { }", "X::Anon::Augment", ["package-kind": .string("grammar")]),
		ClassFormErrorCase(
			"use MONKEY-TYPING; role R { }; augment class R { }", "X::Syntax::Augment::Illegal", ["package": .string("R")],
			message: "Cannot augment R because it is closed"),
		ClassFormErrorCase(
			"use MONKEY-TYPING; role R { }; augment role R { }", "X::Syntax::Augment::Illegal", ["package": .string("R")]),
		ClassFormErrorCase(
			"use MONKEY-TYPING; subset S of Int; augment subset S { }", "X::Syntax::Augment::Illegal", ["package": .string("S")]),
		ClassFormErrorCase("use MONKEY-TYPING; class A { }; augment role A { }", "X::Redeclaration", ["symbol": .string("A")]),
		ClassFormErrorCase("use MONKEY-TYPING; augment class Int:D { }", "X::Syntax::Augment::Adverb"),
		ClassFormErrorCase(
			"use MONKEY-TYPING; augment class Int:auth<x> { }", "X::Syntax::Augment::Adverb",
			message: "Cannot put adverbs on a typename when augmenting"),
		ClassFormErrorCase("use MONKEY-TYPING; augment class Int:foo { }", "X::Syntax::Augment::Adverb"),
		ClassFormErrorCase("use MONKEY-TYPING; class A { }; augment class A;", "X::UnitScope::TooLate", ["what": .string("class")]),
		ClassFormErrorCase(
			"use MONKEY-TYPING; augment sub f { }", "X::Declaration::Scope",
			["scope": .string("augment"), "declaration": .string("sub")],
			message: "Cannot use 'augment' with sub declaration"),
		ClassFormErrorCase("use MONKEY-TYPING; augment Int { }", "X::Syntax::Malformed", ["what": .string("augment")]),
		ClassFormErrorCase("use MONKEY-TYPING; my augment class Int { }", "X::Syntax::Malformed", grouped: true),
		ClassFormErrorCase("use MONKEY-TYPING; supersede class Int { }", "X::NYI"),
		ClassFormErrorCase(
			"use MONKEY-TYPING; class P { }; class A { }; augment class A is P { }", "X::Comp::AdHoc",
			message: "Parents cannot be added to class 'A' after it has been composed"),
		ClassFormErrorCase(
			"use MONKEY-TYPING; class P { }; class A { }; augment class A { also is P }", "X::Comp::AdHoc",
			message: "Parents cannot be added to class 'A' after it has been composed"),
	]

	@Test("augmentations that are refused", arguments: AugmentParserTests.refusedCases)
	func refused(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("ver and api on the name are read and dropped", arguments: [
		"augment class Int:ver<1.2> { }", "augment class Int:api<2> { }", "augment class Int:ver<1>:api<2> { }",
	])
	func versionAdverbs(code: String) throws {
		#expect(try augmentation(pragma + code).name == Name("Int"), "parsing \(code)")
	}

	@Test("the pragma is in force from its statement to the end of its block", arguments: [
		"use MONKEY-TYPING; augment class Int { }",
		"use MONKEY; augment class Int { }",
		"use MONKEY-TYPING; { augment class Int { } }",
		"{ use MONKEY-TYPING; augment class Int { } }",
		"use MONKEY-TYPING; { no MONKEY-TYPING; }; augment class Int { }",
		"no MONKEY-TYPING; use MONKEY-TYPING; augment class Int { }",
	])
	func pragmaAllows(code: String) throws {
		_ = try tree(code)
	}

	@Test("outside the reach of the pragma augment is refused", arguments: [
		"{ use MONKEY-TYPING; }; augment class Int { }",
		"{ use MONKEY; }; augment class Int { }",
		"use MONKEY-TYPING; no MONKEY-TYPING; augment class Int { }",
		"use MONKEY-TYPING; { no MONKEY-TYPING; augment class Int { } }",
		"augment class Int { }; use MONKEY-TYPING",
	])
	func pragmaDoesNotAllow(code: String) {
		#expect(failure(of: code)?.typeName == "X::Syntax::Augment::WithoutMonkeyTyping", "parsing \(code)")
	}
}
