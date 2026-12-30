// Tests of names that are walked package by package: the pseudo-packages,
// the root `::`, computed parts and keys. Only forms that are one walked name
// whatever the parser keeps for older forms are checked here. Expected values
// come from running the language.

import RakuKitSyntax
import Testing

@Suite("Parser: walked names")
struct WalkedNameParserTests {
	static let keyCases: [TreeCase] = [
		// A key in angle brackets or braces at the root takes the sigil.
		TreeCase("$::<x>", #"(name $ (key "$x"))"#),
		TreeCase("$::{'x'}", #"(name $ (key "$x"))"#),
		TreeCase("::<$x>", #"(name (key "$x"))"#),
		TreeCase("::{'$x'}", #"(name (key "$x"))"#),
		TreeCase("MY::{$a}", "(name (step MY) (key-computed (var $a)))"),
		TreeCase("MY::<$a $b>", #"(name (step MY) (keys "$a" "$b"))"#),
		TreeCase("OUTER::OUTER::<$x>", #"(name (step OUTER) (step OUTER) (key "$x"))"#),
		TreeCase("CALLER::CALLER::<$x>", #"(name (step CALLER) (step CALLER) (key "$x"))"#),
		// A name without a sigil that is written as the last part is the key.
		TreeCase("MY::A1", #"(name (step MY) (key-written "A1"))"#),
		TreeCase("CORE::infix:<+>", #"(name (step CORE) (key-written "infix:<+>"))"#),
		// The twigil belongs to the name looked up, not to a package.
		TreeCase("$?MY::q", #"(name $? (step MY) (key "$?q"))"#),
		TreeCase("$::<x>:exists", #"(name $ (key "$x") (adverb exists (name True)))"#),
	]

	@Test("the key and the steps of a walked name", arguments: WalkedNameParserTests.keyCases)
	func keys(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	static let valueCases: [TreeCase] = [
		TreeCase("::", "(name (package))"),
		TreeCase("::.keys", "(method keys (name (package)))"),
		TreeCase("MY::.keys", "(method keys (name (step MY) (package)))"),
		TreeCase("OUTER::OUTER::", "(name (step OUTER) (step OUTER) (package))"),
		TreeCase("::($x)::($a)", "(name (step-computed (var $x)) (step-computed (var $a)))"),
		TreeCase(#"A::("B")::C"#, #"(name (step A) (step-computed (str "B")) (step C))"#),
		TreeCase(#"::A::("B")::C"#, #"(name (step A) (step-computed (str "B")) (step C))"#),
	]

	@Test("a walked name without a key is the package itself", arguments: WalkedNameParserTests.valueCases)
	func values(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a hundred steps make one flat node")
	func hundredSteps() throws {
		let code = String(repeating: "OUTER::", count: 100)
		let expected = "(name" + String(repeating: " (step OUTER)", count: 100) + " (package))"
		#expect(try tree(code) == expected)
	}

	@Test("a step to the caller marks the routine", arguments: [
		"sub g() { CALLER::CALLER::<$x> }",
		"sub g() { CALLER::($x) }",
		"sub g() { CALLERS::; CALLER::OUTER::<$x> }",
	])
	func callerStep(code: String) throws {
		let program = try Parser.parse(code, environment: TestEnvironment(declared: commonVariables))
		let statement = try #require(program.statements.first)
		guard case .expression(let expression) = statement.kind, case .routine(let routine) = expression.kind else {
			Issue.record("not a routine: \(program.treeDescription)")
			return
		}
		#expect(routine.usesCallerContext, "parsing \(code)")
	}

	@Test("a package nothing declares, with a key, is a variable of that package")
	func undeclaredPackageKey() throws {
		#expect(try tree("Terrain::<$mountain>") == "(var $Terrain::mountain)")
	}

	@Test("a walked name can be assigned to and bound", arguments: [
		"MY::<$x> = 1",
		"MY::<$x> := $a",
		"$MY::x := $a",
		"$::<x> := $a",
		"$A::x := $a",
		"MY::{$a}++",
		"OUTER::OUTER::<$x> := $a",
	])
	func targets(code: String) {
		#expect(throws: Never.self) {
			_ = try Parser.parse(code, environment: TestEnvironment(declared: commonVariables))
		}
	}

	static let declarationRefusals: [String] = [
		#"my $::("foo")"#,
		"my $Foo::($x)",
	]

	@Test("a variable cannot be declared by a computed name", arguments: WalkedNameParserTests.declarationRefusals)
	func indirectDeclaration(code: String) {
		#expect(failure(of: code)?.typeName == "X::Syntax::Variable::IndirectDeclaration", "parsing \(code)")
	}

	@Test("a variable declared by a name written out has that name")
	func declaredByKey() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse("my $::<!@#$> = 1", environment: environment)
		#expect(environment.declarationLog == ["my $!@#$"])
	}
}
