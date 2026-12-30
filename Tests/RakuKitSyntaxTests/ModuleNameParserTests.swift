// Tests of `$?MODULE`, of packages in the place of a type, of names that start
// with `OUR` and `GLOBAL`, of a package nothing declares, of `require` with
// more around it and of the words that stand before a module is declared.
// Expected values come from running the language.

import RakuKitSyntax
import Testing

@Suite("Parser: $?MODULE")
struct CurrentModuleParserTests {
	@Test("the module around the text is named", arguments: [
		"module M { $?MODULE }",
		"module M { ::?MODULE }",
		"module M { class C { method m { $?MODULE } } }",
		"unit module M; $?MODULE",
	])
	func inside(code: String) throws {
		#expect(try tree(code).contains("(current-module)"), "parsing \(code)")
	}

	@Test("without a module around it the name is unknown", arguments: [
		("$?MODULE", "X::Undeclared"),
		("package P { $?MODULE }", "X::Undeclared"),
		("module M { }; $?MODULE", "X::Undeclared"),
		("::?MODULE", "X::NoSuchSymbol"),
	])
	func outside(code: String, typeName: String) {
		#expect(failure(of: code)?.typeName == typeName, "parsing \(code)")
	}

	@Test("the environment may know a module the text does not show")
	func fromEnvironment() throws {
		let environment = TestEnvironment()
		environment.insideModule = true
		let program = try Parser.parse("$?MODULE", environment: environment)
		#expect(program.treeDescription == "(current-module)")
	}
}

@Suite("Parser: packages, OUR and names nothing declares")
struct PackageAsTypeParserTests {
	@Test("a package is no type, whatever the environment keeps it as", arguments: [
		("my package P { }; my P $x", "X::Syntax::Variable::BadType"),
		("my package P { }; sub f(P $x) { }", "X::Parameter::BadType"),
		("my package P { }; class C is P { }", "X::Inheritance::Unsupported"),
	])
	func noType(code: String, typeName: String) {
		#expect(failure(of: code)?.typeName == typeName, "parsing \(code)")
		#expect(failure(of: code, declared: ["type:P"])?.typeName == typeName, "parsing \(code) with P known as a type")
	}

	@Test("a method called on a package that only the text knows is a method")
	func methodOnPackage() throws {
		#expect(try tree("my package P { }; P.x").contains("(method x (call P))"))
	}

	static let pseudoCases: [TreeCase] = [
		TreeCase("GLOBAL", "(type GLOBAL)"),
		TreeCase("OUR", "(type OUR)"),
		TreeCase("::OUR::Foo", #"(name (step OUR) (key-written "Foo"))"#),
	]

	@Test("GLOBAL and OUR alone and behind the root", arguments: PackageAsTypeParserTests.pseudoCases)
	func pseudo(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a role named through OUR keeps the whole name")
	func ourRole() throws {
		#expect(try tree("class C does OUR::List { }", declared: ["type:List"]).contains("does OUR::List"))
	}

	static let writtenPackageCases: [TreeCase] = [
		TreeCase("Foo::", "(name (step Foo) (package))"),
		TreeCase("Foo::.keys", "(method keys (name (step Foo) (package)))"),
		TreeCase("Foo::<Bar>", #"(name (step Foo) (key "Bar"))"#),
		TreeCase("Foo::{$a}", "(name (step Foo) (key-computed (var $a)))"),
		TreeCase("Terrain::Hill::", "(name (step Terrain) (step Hill) (package))"),
		TreeCase("Foo::<$x>", "(var $Foo::x)"),
		TreeCase("Terrain::Hill::<$mountain>", "(var $Terrain::Hill::mountain)"),
	]

	@Test("a package nothing declares is looked for when the program runs", arguments: PackageAsTypeParserTests.writtenPackageCases)
	func writtenPackage(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

@Suite("Parser: require with more around it, packages of variables, post-declaration")
struct RequireAndPostDeclarationParserTests {
	static let requireCases: [TreeCase] = [
		TreeCase("require Foo if $x;", "(mod (require Foo) (if (var $x)))"),
		TreeCase("require ::($x) <&a &b>;", #"(require (name (var $x)) (words "&a" "&b"))"#),
	]

	@Test("require with a modifier or a list of names", arguments: RequireAndPostDeclarationParserTests.requireCases)
	func require(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a typed variable of a package keeps the qualified name")
	func qualifiedDeclaration() throws {
		let statements = try parsedStatements("my Int $C::x = 1")
		guard case .expression(let expression) = try #require(statements.first).kind,
			case .declaration(let declaration) = expression.kind
		else {
			Issue.record("not a declaration")
			return
		}
		#expect(declaration.scope == .my)
		#expect(declaration.variable.isQualified)
		#expect(declaration.variable.packageParts == ["C"])
	}

	@Test("is export with a tag keeps the tag", arguments: ["package P is export(:t) { }", "unit module M is export(:t);"])
	func exportTag(code: String) throws {
		#expect(try tree(code).contains("(tags t)"), "parsing \(code)")
	}

	@Test("a word in another block does not forbid the module", arguments: [
		"{ RT1 }; module RT1 { }",
		"{ foo 1 }; { module foo { } }",
	])
	func otherBlock(code: String) {
		#expect(throws: Never.self) {
			_ = try Parser.parse(code, environment: TestEnvironment(declared: commonVariables))
		}
	}

	@Test("a word in the same or in an outer scope does", arguments: [
		"RT1; module RT1 { }",
		"Foo 1; { module Foo { } }",
	])
	func sameScope(code: String) {
		#expect(failure(of: code)?.typeName == "X::Undeclared::Symbols", "parsing \(code)")
	}
}
