// `import` from a module written in the same file, `require`, and the order in
// which names of packages appear.
//
// Expected values come from running the language.

import Testing

@Suite("Programs: import from a module of the same file")
struct SameFileImportProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"module A { sub f is export { 1 } }; import A; say f()"#, "1\n"),
		PrintedCase(#"module A { sub f is export(:t) { 2 } }; import A :t; say f()"#, "2\n"),
		// A routine is visible before the `import` in the text.
		PrintedCase(#"module A { sub f is export { 3 } }; say f(); import A"#, "3\n"),
		PrintedCase(#"module A { sub f is export { 4 } }; import A; import A; say f()"#, "4\n"),
		PrintedCase(#"class C { sub g is export { 4 } }; import C; say g()"#, "4\n"),
		PrintedCase(#"package P { sub g is export { 5 } }; import P; say g()"#, "5\n"),
		PrintedCase(#"module A { sub f is export { } }; say A::.keys.grep('EXPORT'), ' ', A::EXPORT::ALL::.keys"#, "(EXPORT) (&f)\n"),
		PrintedCase(#"module A { sub f is export(:t) { } }; say A::EXPORT::.keys.sort.join(' ')"#, "ALL t\n"),
		// Two modules may export one name as long as nobody imports both.
		PrintedCase(#"module A { sub f is export { 'a' } }; module B { sub f is export { 'b' } }; say 1"#, "1\n"),
		PrintedCase(#"module A { sub f is export { 'a' } }; module B { sub f is export { 'b' } }; import B; say f()"#, "b\n"),
		PrintedCase(#"module M { enum Day is export <Mon Tue> }; import M; say Tue.value, ' ', Day(0)"#, "1 Mon\n"),
		PrintedCase(#"package T { our $s = 1 }; { temp $T::s = 2; say $T::s }; say $T::s"#, "2\n1\n"),
		PrintedCase(#"say Foo1::bar(); module Foo1 { our sub bar { 5 } }"#, "5\n"),
		PrintedCase(#"say $Foo2::x.raku; package Foo2 { our $x = 42 }; say $Foo2::x"#, "Any\n42\n"),
		PrintedCase(#"module A is export { }; say 1"#, "1\n"),
		PrintedCase(#"package P is export { }; say 1"#, "1\n"),
		// An exported module or package is brought by the import.
		PrintedCase(#"module Outer { module M is export { our sub f { 5 } } }; import Outer; say M::f()"#, "5\n"),
		PrintedCase(#"module Outer { package P is export { our sub f { 6 } } }; import Outer; say P::f()"#, "6\n"),
		PrintedCase(#"module Outer { package P is export(:t) { our sub f { 7 } } }; import Outer :t; say P::f()"#, "7\n"),
	]

	@Test("what import brings", arguments: SameFileImportProgramTests.cases)
	func importing(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"module A { sub f is export { } }; import A :nope"#, "X::Import::NoSuchTag", nil),
		RaisedCase(#"module A { sub f is export { 1 } }; { import A; }; f()"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"module A { sub f is export { } }; sub f { }; import A"#, "X::Redeclaration", nil),
		RaisedCase(#"module P { sub f { } }; P::f()"#, "X::AdHoc", "Could not find symbol '&f' in 'P'"),
	]

	@Test("what import refuses", arguments: SameFileImportProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: require")
struct RequireProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"require Test; say 1"#, "1\n"),
		PrintedCase(#"require Test <&pass>; pass 'x'"#, "ok 1 - x\n"),
		PrintedCase(#"my $n = 'Test'; require ::($n) <&pass>; pass 'y'"#, "ok 1 - y\n"),
		PrintedCase(#"{ require Test; say ::('Test').^name }; say ::('Test').defined"#, "Test\nFalse\n"),
		PrintedCase(#"try require NoSuchModuleHere; say $!.^name"#, "X::CompUnit::UnsatisfiedDependency\n"),
		PrintedCase(#"my $n = 'NoSuchModuleHere'; try require ::($n); say $!.^name"#, "X::CompUnit::UnsatisfiedDependency\n"),
	]

	@Test("loading at run time", arguments: RequireProgramTests.cases)
	func requiring(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"say 1; require NoSuchModuleHere"#, "X::CompUnit::UnsatisfiedDependency", nil, printed: "1\n"),
		RaisedCase(#"require Test <&nosuch-routine>"#, "X::Import::MissingSymbols", nil),
	]

	@Test("a module or a name that is missing", arguments: RequireProgramTests.errorCases)
	func missing(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
