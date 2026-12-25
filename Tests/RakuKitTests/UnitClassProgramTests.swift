// `unit class`: the semicolon form in a program and in a module file, the
// places where it may not stand, and the forms of a class declaration that are
// not understood.
//
// Expected values come from running the language; a unit declaration in an
// inner block is refused.

import RakuKit
import Testing

@Suite("Programs: unit classes and forms of a class declaration")
struct UnitClassProgramTests {
	static let unitCases: [PrintedCase] = [
		PrintedCase(#"unit class A; method m { 1 }; say A.m"#, "1\n"),
		PrintedCase(#"unit class A; method m { 1 }; class B { method m { 2 } }; say A::B.m, ' ', $?PACKAGE.^name"#, "2 A\n"),
		PrintedCase(#"my $x = 1; unit class A; method m { $x }; say A.m"#, "1\n"),
		PrintedCase(#"sub f { 2 }; unit class A; say f()"#, "2\n"),
		PrintedCase(#"use Test; unit class A; say A.^name"#, "A\n"),
		PrintedCase(#"{ 1 }; unit class A; say A.^name"#, "A\n"),
		PrintedCase(#"BEGIN { 1 }; unit class A; say A.^name"#, "A\n"),
		PrintedCase(#"unit class A is Int; say A.^mro.raku"#, "(A, Int, Cool, Any, Mu)\n"),
		PrintedCase(#"unit class A; also is Int; has $.x; say A.^mro.raku"#, "(A, Int, Cool, Any, Mu)\n"),
		PrintedCase(#"unit class A; also is rw; has $.x; my $a = A.new; $a.x = 3; say $a.x"#, "3\n"),
		PrintedCase(#"unit grammar A; token TOP { a }; say A.parse('a').Str"#, "a\n"),
		PrintedCase(#"unit module A; class B { }; say B.^name"#, "A::B\n"),
	]

	@Test("the rest of the file is the body", arguments: UnitClassProgramTests.unitCases)
	func unit(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"class A; method m { 1 }"#, "X::UnitScope::MustHaveUnit", "Semicolon form of 'class' without 'unit' is illegal. You probably want to use 'unit class'"),
		RaisedCase(#"my class A; say 1"#, "X::UnitScope::MustHaveUnit", "Semicolon form of 'class' without 'unit' is illegal. You probably want to use 'unit class'"),
		RaisedCase(#"class B { }; unit class A;"#, "X::UnitScope::TooLate", "Too late for unit-scoped class definition;\nPlease use the block form."),
		RaisedCase(#"unit class A; unit class B;"#, "X::UnitScope::TooLate", "Too late for unit-scoped class definition;\nPlease use the block form."),
		RaisedCase(#"{ unit class A; }"#, "X::UnitScope::Invalid", "A unit-scoped class definition is not allowed in a subscope;\nPlease use the block form."),
		RaisedCase(#"unit my class A;"#, "X::Syntax::Malformed", "Malformed unit"),
	]

	@Test("places where unit may not stand", arguments: UnitClassProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let formCases: [RaisedCase] = [
		RaisedCase(#"class A"#, "X::Comp::AdHoc", "Unable to parse class definition"),
		RaisedCase(#"class A(Int $x) { }"#, "X::Comp::AdHoc", "Unable to parse class definition"),
		RaisedCase(#"class A[Int] { }"#, "X::Comp::AdHoc", "Unable to parse class definition"),
		RaisedCase(#"class A<a> { }"#, "X::Comp::AdHoc", "Unable to parse class definition"),
		RaisedCase(#"class A : B { }"#, "X::Comp::AdHoc", "Unable to parse class definition"),
		RaisedCase(#"class A is Int, is Str { }"#, "X::Comp::AdHoc", "Unable to parse class definition"),
		RaisedCase(#"class A extends Int { }"#, "X::Comp::AdHoc", "Unable to parse class definition"),
		RaisedCase(#"class 5A { }"#, "X::Comp::AdHoc", "Unable to parse class definition"),
		RaisedCase(#"class A { method m { 1 }"#, "X::Syntax::Missing", "Missing block"),
		RaisedCase(#"class A {} class B {}"#, "X::Syntax::Confused", "Strange text after block (missing semicolon or comma?)"),
		RaisedCase(#"class A { } is Int"#, "X::Syntax::Confused", "Strange text after block (missing semicolon or comma?)"),
		RaisedCase(#"class A { method m { 5 } method n { 6 } }"#, "X::Syntax::Confused", "Strange text after block (missing semicolon or comma?)"),
	]

	@Test("forms of a declaration that are not understood", arguments: UnitClassProgramTests.formCases)
	func forms(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let expressionCases: [PrintedCase] = [
		PrintedCase(#"say class { method m { 1 } }.m"#, "1\n"),
		PrintedCase(#"say (class A { method m { 1 } }).new.m"#, "1\n"),
		PrintedCase(#"my $c = class A { method m { 1 } }; say $c === A, ' ', $c.m"#, "True 1\n"),
		PrintedCase(#"say (class A { }).^name, (my class B { }).^name, (role C { }).^name, (grammar D { }).^name"#, "ABCD\n"),
		PrintedCase(#"my @a = class A { }, class B { }; say @a.raku"#, "[A, B]\n"),
		PrintedCase(#"sub f($x) { $x.^name }; say f(class A { })"#, "A\n"),
		PrintedCase(#"say class A { }.new.^name"#, "A\n"),
		PrintedCase(#"my $r = do { class A { method m { 1 } } }; say $r === A"#, "True\n"),
		PrintedCase("class A {}\nclass B {}\nsay A.^name ~ B.^name", "AB\n"),
	]

	@Test("a declaration is a term whose value is the type", arguments: UnitClassProgramTests.expressionCases)
	func expression(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	/// The settings of an interpreter whose modules are in the directory.
	private func moduleSettings(_ directory: ModuleDirectory) -> Interpreter.Configuration {
		var configuration = Interpreter.Configuration()
		configuration.modulePaths = [directory.path]
		return configuration
	}

	@Test("a module that is a unit class gives its class to the program")
	func unitClassModule() throws {
		let directory = try ModuleDirectory()
		try directory.write("Greeter.rakumod", "unit class Greeter;\nhas $.name = 'world';\nmethod hello { \"hello, $!name\" }")
		let host = try CollectedInterpreter(configuration: moduleSettings(directory))
		try host.evaluate("use Greeter; say Greeter.new.hello; say Greeter.new(name => 'x').hello")
		#expect(host.output.text == "hello, world\nhello, x\n")
	}

	@Test("a unit class with a qualified name, traits and a nested class")
	func qualifiedUnitClassModule() throws {
		let directory = try ModuleDirectory()
		try directory.write("Base.rakumod", "unit class Base;\nmethod base { 'base' }")
		try directory.write(
			"Deep/Tool.rakumod",
			"use Base;\nunit class Deep::Tool;\nalso is Base;\nalso is rw;\nhas $.x;\nclass Part { method p { 'part' } }\nmethod part { Part.p }")
		let host = try CollectedInterpreter(configuration: moduleSettings(directory))
		try host.evaluate("use Deep::Tool; my $t = Deep::Tool.new; $t.x = 2; say $t.base, $t.x, $t.part, ' ', Deep::Tool::Part.p")
		#expect(host.output.text == "base2part part\n")
	}

	// The rest of the file is the body of the role, run when it is composed.
	@Test("a module that is a unit role is composed by the program")
	func unitRoleModule() throws {
		let directory = try ModuleDirectory()
		try directory.write("Named.rakumod", "unit role Named;\nmethod name { 'named' }")
		let host = try CollectedInterpreter(configuration: moduleSettings(directory))
		try host.evaluate("use Named; class A does Named { }; say A.name")
		#expect(host.output.text == "named\n")
	}

	@Test("a module that is a unit class is loaded once and its class stays for the next program")
	func unitClassModuleAcrossPrograms() throws {
		let directory = try ModuleDirectory()
		try directory.write("Counter.rakumod", "unit class Counter;\nmy $n = 0;\nmethod bump { ++$n }")
		let host = try CollectedInterpreter(configuration: moduleSettings(directory))
		try host.evaluate("use Counter; say Counter.bump")
		try host.evaluate("use Counter; say Counter.bump")
		#expect(host.output.text == "1\n2\n")
	}
}
