// Tests of the syntax around names: adverbs that are part of a name, `no
// strict`, `use dynamic-scope`, `require`, traits of packages, names given by
// constants, and the errors about names. Expected values come from running
// the language.

import RakuKitSyntax
import Testing

/// Parses a program with a fresh environment and hands that environment back.
private func environmentAfter(_ code: String, declared: [String] = commonVariables) throws -> TestEnvironment {
	let environment = TestEnvironment(declared: declared)
	_ = try Parser.parse(code, environment: environment)
	return environment
}

@Suite("Parser: adverbs in the name of a variable")
struct NamePairParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("my $a:b<c> = 1; $a:b<c>", "(my $a:b<c> (= (int 1)))\n(var $a:b<c>)"),
		// One name in every way of writing the value.
		TreeCase(
			"my $x:foo<a b>; $x:foo«a b»; $x:foo['a','b']; $x:foo('a','b')",
			"(my $x:foo<a b>)\n(var $x:foo<a b>)\n(var $x:foo<a b>)\n(var $x:foo<a b>)"),
		TreeCase("my $a:bar; $a:bar", "(my $a:bar)\n(var $a:bar)"),
		// An adverb of a subscript stays one.
		TreeCase("%h<a>:exists", #"(key (var %h) (words "a") (adverb exists (name True)))"#),
	]

	@Test("the pairs are part of the name", arguments: NamePairParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a value that is not known while reading cannot be in a name")
	func tooComplex() {
		#expect(failure(of: "my $a:b<c>; $a:b[$x]")?.typeName == "X::Syntax::Extension::TooComplex")
	}
}

@Suite("Parser: no strict")
struct NoStrictParserTests {
	@Test("the first use of an unknown variable declares it with our")
	func declares() throws {
		let environment = try environmentAfter("no strict; $zz = 3; @ll = 1")
		#expect(environment.declarationLog == ["our $zz", "our @ll"])
	}

	@Test("a variable of a block is declared again outside it")
	func again() throws {
		let environment = try environmentAfter("no strict; { $bb = 5 }; $bb")
		#expect(environment.declarationLog == ["our $bb", "our $bb"])
	}

	@Test("where the variable must still be declared", arguments: [
		"{ no strict; }; $ww = 1",
		"no strict; { use strict; $qq = 1 }",
		"use strict; $zz = 1",
		"no strict; role R { method m { $rr } }",
	])
	func strict(code: String) {
		#expect(failure(of: code)?.typeName == "X::Undeclared", "parsing \(code)")
	}

	@Test("a variable of the same name with another sigil is suggested")
	func suggestion() {
		let rejected = failure(of: "my @foo; $foo")
		#expect(rejected?.typeName == "X::Undeclared")
		#expect(rejected?.primary.message.contains("Did you mean '@foo'?") == true)
	}
}

@Suite("Parser: dynamic-scope and traits of anonymous variables")
struct DynamicScopeParserTests {
	@Test("the pragma makes declarations dynamic", arguments: [
		"use dynamic-scope; my $v",
		"use dynamic-scope <$v>; my $v",
		"use dynamic-scope; { my $v }",
		"my $v is dynamic",
	])
	func dynamic(code: String) throws {
		#expect(try tree(code).contains("(is dynamic)"), "parsing \(code)")
	}

	@Test("the pragma covers only its names and its block, and false turns it off", arguments: [
		"use dynamic-scope <$w>; my $v",
		"{ use dynamic-scope; }; my $v",
		"use dynamic-scope; { use dynamic-scope <$w>; my $v }",
		"use dynamic-scope; my $v is dynamic(0)",
	])
	func notDynamic(code: String) throws {
		#expect(try !tree(code).contains("(is dynamic)"), "parsing \(code)")
	}

	@Test("an argument of is dynamic that is no literal is not yet implemented")
	func argument() {
		#expect(failure(of: "my $v is dynamic($x)")?.typeName == "X::NYI")
	}

	@Test("an anonymous variable with a trait becomes a declaration")
	func anonymousWithTrait() throws {
		#expect(try tree("my % is default(42)").contains("anon|"))
	}
}

@Suite("Parser: require")
struct RequireParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("require Foo;", "(require Foo)"),
		TreeCase("require Foo::Bar <&a $b>;", #"(require Foo::Bar (words "&a" "$b"))"#),
		TreeCase("require ::($x);", "(require (name (var $x)))"),
	]

	@Test("the forms of require", arguments: RequireParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the environment hears of require, and the listed names are known after it")
	func environmentHears() throws {
		let environment = try environmentAfter("require Foo <$c>; $c")
		#expect(environment.usedModules.map { $0.keyword } == [.require])
	}

	@Test("require in the place of a term is read")
	func term() throws {
		let text = try tree("my $m = require Foo; try require Bar")
		#expect(text.contains("(require Foo)"))
		#expect(text.contains("(require Bar)"))
	}

	@Test("a file or a variable after require is not yet implemented", arguments: [
		#"require "x.rakumod""#, "require $x",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a routine of the program named require is called")
	func ownRoutine() throws {
		let text = try tree("sub require($v) { }; require 1")
		#expect(text.contains("(call require (int 1))"))
	}
}

@Suite("Parser: packages, their traits and names with packages")
struct PackageTraitParserTests {
	@Test("is export on a module or a package", arguments: [
		"module M is export { }",
		"package P is export(:t) { }",
		"unit module M is export;",
		"module M:ver<1>:auth<me>:api<2> is export { }",
	])
	func export(code: String) throws {
		#expect(try tree(code).contains("(is export)"), "parsing \(code)")
	}

	@Test("other traits of a package", arguments: [
		("module M is rw { }", "X::NYI"),
		("module M is nosuchtype { }", "X::Inheritance::UnknownParent"),
		("my package A { package B; 1 }", "X::UnitScope::TooLate"),
		("Foo 1; module Foo { }", "X::Undeclared::Symbols"),
		("unit module MY;", "X::PseudoPackage::InDeclaration"),
		("unit module OUR;", "X::PseudoPackage::InDeclaration"),
		("module GLOBAL { }", "X::PseudoPackage::InDeclaration"),
		("module PROCESS { }", "X::PseudoPackage::InDeclaration"),
		("package CORE { }", "X::PseudoPackage::InDeclaration"),
		("class CALLER::Foo { }", "X::PseudoPackage::InDeclaration"),
		("sub OUR::b { }", "X::PseudoPackage::InDeclaration"),
		("sub MY::b { }", "X::PseudoPackage::InDeclaration"),
		("my ($A::x, $b)", "X::NYI"),
	])
	func refused(code: String, typeName: String) {
		#expect(failure(of: code)?.typeName == typeName, "parsing \(code)")
	}

	@Test("names that are not pseudo-packages in these places", arguments: [
		"sub GLOBAL::b { }",
		"module Foo::MY { }",
		"class PARENT { }",
		"class GLOBAL::Foo { }",
	])
	func allowed(code: String) {
		#expect(throws: Never.self) {
			_ = try Parser.parse(code, environment: TestEnvironment(declared: commonVariables))
		}
	}

	@Test("a typed or state variable of a package is a declaration that declares no name", arguments: [
		"my Int $C::x = 1", "state $B::x",
	])
	func packageVariable(code: String) throws {
		let environment = try environmentAfter(code)
		#expect(environment.declarationLog.isEmpty, "parsing \(code)")
		#expect(try tree(code).contains("::x"), "parsing \(code)")
	}
}

@Suite("Parser: dynamic variables, slangs and names given by constants")
struct DynamicNameParserTests {
	static let errorCases: [(String, String)] = [
		("$*a; my $*a", "X::Dynamic::Postdeclaration"),
		("say $*FOO::BAR", "X::Dynamic::Package"),
		("$*OH::BAZ::WAZ", "X::Dynamic::Package"),
		("my $*A::b", "X::Dynamic::Package"),
		("$~Nope", "X::Comp::AdHoc"),
		(#"my $n; sub ::($n) { }"#, "X::Comp::AdHoc"),
		("my $foo::; $foo", "X::Undeclared"),
	]

	@Test("names that are refused", arguments: DynamicNameParserTests.errorCases)
	func refused(code: String, typeName: String) {
		#expect(failure(of: code)?.typeName == typeName, "parsing \(code)")
	}

	@Test("a use in another block, or in the declaration itself, is no post-declaration", arguments: [
		"{ $*a }; my $*a", "my $*a = $*a", "my $*a; $*a", "$*DYNAMIC::x",
	])
	func allowed(code: String) {
		#expect(throws: Never.self) {
			_ = try Parser.parse(code, environment: TestEnvironment(declared: commonVariables))
		}
	}

	static let slangCases: [TreeCase] = [
		TreeCase("$~MAIN", "(method new (type Slang))"),
		TreeCase("$~Quote", "(method new (type Slang))"),
		TreeCase("$~Regex", "(method new (type Slang))"),
	]

	@Test("a slang is an object of the class Slang", arguments: DynamicNameParserTests.slangCases)
	func slang(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a routine may be named like a keyword when it is declared", arguments: [
		("sub my($v) { }; my(1)", "(call my (int 1))"),
		("sub if($v) { }; if(1)", "(call if (int 1))"),
		("sub while($v) { }; while(1)", "(call while (int 1))"),
	])
	func keywordRoutine(code: String, expected: String) throws {
		#expect(try tree(code).contains(expected), "parsing \(code)")
	}

	@Test("the name of a routine given by a written text is declared under that name")
	func computedRoutineName() throws {
		let environment = try environmentAfter(#"sub ::('with space') { }"#)
		#expect(environment.declaredRoutines.map { $0.name.text } == ["with space"])
	}
}
