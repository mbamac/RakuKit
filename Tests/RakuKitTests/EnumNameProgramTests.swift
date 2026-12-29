// The names of an enumeration: a key is a term, a key two enumerations share,
// what a key collides with, and the names inside packages, classes, roles and
// modules.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let shared = "enum E <a b>; enum F <b c>; "

@Suite("Programs: a key of an enumeration is a term")
struct EnumTermProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"enum E <a q>; say q -1; say q - 1; say q+1; say q < 6"#, "0\n0\n2\nTrue\n"),
		PrintedCase(#"sub q($x) { "sub $x" }; enum E <p q>; say q(5); say q + 0"#, "sub 5\n1\n"),
		PrintedCase(#"enum E <p q>; say E::q(0)"#, "p\n"),
		PrintedCase(#"sub a { "sub" }; enum E <a b>; say a, " ", a()"#, "a sub\n"),
		PrintedCase(#"enum E <a b>; sub a { "sub" }; say a, " ", a()"#, "a sub\n"),
		// A key stands before the names the language has.
		PrintedCase(#"enum E <Int pi>; say pi, " ", pi + 0"#, "pi 1\n"),
		PrintedCase(#"enum E <uc x>; say uc("y"), " ", uc + 0"#, "Y 0\n"),
		PrintedCase(#"enum E <p a>; sub f(\a) { a }; say f(5)"#, "5\n"),
		PrintedCase(#"my $a = 5; enum E <a b>; say a, " ", $a"#, "a 5\n"),
	]

	@Test("only an operator may follow a key", arguments: EnumTermProgramTests.cases)
	func terms(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say "x"; enum E <a b>; say a 1"#, "X::Syntax::Confused", nil),
		RaisedCase(#"say "x"; enum E <a b>; a(1)"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"say "x"; enum E <a b>; my \a = 1"#, "X::Redeclaration", nil),
		RaisedCase(#"say "x"; enum E <a b>; constant a = 1"#, "X::Redeclaration", nil),
		RaisedCase(#"say "x"; my \a = 1; enum E <a b>"#, "X::Redeclaration", nil),
		RaisedCase(#"say "x"; enum E <a b>; class b { }"#, "X::Redeclaration", "Redeclaration of symbol 'b'."),
	]

	@Test("a key is no procedure and no second name", arguments: EnumTermProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a key two enumerations share")
struct EnumSharedKeyProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(shared + #"say E::b.value, " ", F::b.value, " ", a, " ", c"#, "1 0 a c\n"),
		PrintedCase(shared + #"try { say b }; say $!.^name, " ", $!.alias, " ", $!.package-type, " ", $!.package-name"#, "X::PoisonedAlias b enum F\n"),
		PrintedCase(shared + #"my $x = b; say "ok""#, "ok\n"),
		PrintedCase(#"enum E <a b>; { my enum F <b>; say b.^name }"#, "F\n"),
		PrintedCase(#"class b { }; enum E <a b>; try { say b.value }; say $!.^name; say E::b.value"#, "X::PoisonedAlias\n1\n"),
	]

	@Test("the bare name fails when used, the full names work", arguments: EnumSharedKeyProgramTests.cases)
	func shareKey(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(
			shared + #"say b"#, "X::PoisonedAlias",
			"Cannot directly use poisoned alias 'b' because it was declared by several enums. Please access it via explicit package name like: 'F::b'"),
		RaisedCase(shared + #"say b.value"#, "X::PoisonedAlias", nil),
	]

	@Test("using the shared name throws", arguments: EnumSharedKeyProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: enumerations in classes, roles and modules")
struct EnumScopeNameProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class C { enum E <a b>; method m { a } }; say C::E::b, C::a, C.m, " ", C::a === C::E::a"#, "baa True\n"),
		// The name of the type and of its values leaves the package out.
		PrintedCase(#"class C { enum E <a b> }; say C::E.^name, " ", C::a.raku, " ", C::E.gist"#, "E E::a (E)\n"),
		PrintedCase(#"module M { enum E <a b> }; say M::E::a, M::b, " ", M::E.^name"#, "ab E\n"),
		PrintedCase(#"class C { my enum E <a b> }; say ::("C::E::a").defined, " ", ::("C::a").defined"#, "False False\n"),
		PrintedCase(#"module M { my enum E <a b> }; say ::("M::E::a").defined, " ", ::("M::a").defined"#, "False False\n"),
		PrintedCase(#"role R { my enum E <a b>; method m { b } }; class C does R { }; say C.m"#, "b\n"),
		PrintedCase(#"{ enum E <a b> }; say OUR::E::b"#, "b\n"),
		PrintedCase(#"sub f { my enum E <a b>; b.value }; say f()"#, "1\n"),
		PrintedCase(#"module M { my enum E is export <F G> }; import M; say F, " ", E::G"#, "F G\n"),
		PrintedCase(#"module M { enum E is export(:t) <F G> }; import M :t; say G"#, "G\n"),
		// A key named like a quoting word is that key behind the name of a package.
		PrintedCase(#"module M { enum E is export <p q r> }; import M; say M::q - 1; say M::q + 0"#, "0\n1\n"),
		PrintedCase(#"enum E <p q r>; say E::q - 1; say E::q + 0"#, "0\n1\n"),
		PrintedCase(#"module M { our enum E <p q r> }; say M::q - 1; say M::q + 0"#, "0\n1\n"),
	]

	@Test("the keys reach as far as the package and the export", arguments: EnumScopeNameProgramTests.cases)
	func scoped(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say "x"; class A { enum Z <p q> }; class B is A { method m { p } }"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"say "x"; module M { enum E <a b> }; say a"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"say "x"; { my enum E <p q> }; say p"#, "X::Undeclared::Symbols", nil),
		// A bare `q` in front of parentheses quotes, even when a key has that name.
		RaisedCase(#"say "x"; enum E <p q r>; say q (1)"#, "X::Syntax::Confused", nil),
	]

	@Test("the bare key stays in its scope", arguments: EnumScopeNameProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: enumerations exported by module files")
struct EnumModuleNameProgramTests {
	private func run(_ source: String, modules: [(String, String)]) throws -> ProgramResult {
		let directory = try ModuleDirectory()
		for (name, text) in modules {
			try directory.write(name, text)
		}
		var configuration = Interpreter.Configuration()
		configuration.modulePaths = [directory.path]
		let host = try CollectedInterpreter(configuration: configuration)
		return host.run(source)
	}

	@Test("the values of an imported enumeration are typed values")
	func imported() throws {
		let result = try run(
			"use Colours; say blue, ' ', blue.value, ' ', Colour(0), ' ', blue ~~ Colour",
			modules: [("Colours.rakumod", "unit module Colours;\nenum Colour is export <red blue>;\n")])
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "blue 1 red True\n")
	}

	@Test("a key named like a quoting word is reached through the name of its module")
	func quotingWordKey() throws {
		let modules = [("M.rakumod", "unit module M;\nenum E is export <p q r>;\n")]
		let result = try run("use M; say M::q - 1; say M::q + 0", modules: modules)
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "0\n1\n")
		let refused = try run("say 'x'; use M; say q (1)", modules: modules)
		#expect(refused.error?.typeName == "X::Syntax::Confused")
		#expect(refused.printed == "")
	}

	@Test("two modules that export one key cannot be used together")
	func twoModules() throws {
		let result = try run(
			"say 'x'; use First; use Second",
			modules: [
				("First.rakumod", "unit module First;\nenum A is export <p q>;\n"),
				("Second.rakumod", "unit module Second;\nenum B is export <q r>;\n"),
			])
		#expect(result.error?.typeName == "X::Redeclaration")
		#expect(result.printed == "")
	}

	@Test("two exported enumerations of one module cannot share a key")
	func oneModule() throws {
		let result = try run(
			"say 'x'; use Both",
			modules: [("Both.rakumod", "unit module Both;\nenum A is export <p q>;\nenum B is export <q r>;\n")])
		#expect(result.error?.typeName == "X::Export::NameClash")
		#expect(result.printed == "")
	}
}
