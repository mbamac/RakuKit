// Steps to the scopes around a calling frame (`CALLER::OUTER::` and the
// like), `$?MODULE`, packages declared with `my` in places of a type, and a
// package that only a variable made.
//
// Expected values come from running the language.

import Testing

@Suite("Programs: a lexical step after CALLER")
struct CallerThenScopeProgramTests {
	static let cases: [PrintedCase] = [
		// The scopes the routine of the caller was declared in.
		PrintedCase(#"my $x = 102; { my $x = 104; sub g($f) { $f() }; { say g({ $CALLER::OUTER::x }) } }"#, "104\n"),
		PrintedCase(#"sub f1($f) { my $x = 1; $f() }; my $x = 102; { my $x = 104; say f1({ $CALLER::OUTER::x }) }"#, "102\n"),
		// The variable of the routine that has the name too is passed by.
		PrintedCase(#"my $x = 1; sub g($f) { my $x = 2; $f() }; say g({ $CALLER::OUTER::x })"#, "1\n"),
		PrintedCase(#"my $y = 7; sub h($f) { $f() }; say h({ $CALLER::UNIT::y })"#, "7\n"),
		PrintedCase(#"sub not($v) { $v }; sub h($f) { $f() }; say h({ &CALLER::SETTING::not(True) })"#, "False\n"),
		PrintedCase(#"my $v = 3; sub f($g) { $g() }; say f({ $CALLERS::OUTER::v })"#, "3\n"),
		// A step from inside a block that runs where it stands.
		PrintedCase(#"my $z = 1; { my $z = 2; if True { say $CALLER::OUTER::z } }"#, "1\n"),
		// A routine that was made by EVAL.
		PrintedCase(#"sub not($v) { $v }; my $f = EVAL('-> $fn { $fn() }'); say $f({ &CALLER::SETTING::not(True) })"#, "True\n"),
		PrintedCase(#"my $x110 = 110; my $f = EVAL('my $x110 is dynamic = 113; -> $fn { my $x110 is dynamic = 114; $fn() }'); say $f({ $CALLER::UNIT::x110 })"#, "113\n"),
		PrintedCase(#"my $f = EVAL('my $w = 5; -> $fn { $fn() }'); say $f({ $CALLER::OUTER::w })"#, "5\n"),
		// The same by computed names.
		PrintedCase(#"my $x110 = 110; my $unit = 'UNIT'; my $f = EVAL('my $x110 is dynamic = 113; -> $fn { my $x110 is dynamic = 114; $fn() }'); say $f({ $CALLER::($unit)::x110 })"#, "113\n"),
		PrintedCase(#"sub not($v) { $v }; my $setting = 'SETTING'; my $f = EVAL('-> $fn { $fn() }'); say $f({ &CALLER::($setting)::not(True) })"#, "True\n"),
	]

	@Test("the scopes around a calling frame", arguments: CallerThenScopeProgramTests.cases)
	func scopes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: $?MODULE and packages declared with my")
struct ModuleNameAndMyPackageProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"module M { say $?MODULE.^name, ' ', ::?MODULE.^name }"#, "M M\n"),
		PrintedCase(#"unit module M; say $?MODULE.^name"#, "M\n"),
		PrintedCase(#"module M { say EVAL '$?MODULE.^name' }"#, "M\n"),
		PrintedCase(#"module M { class C { method m { ::?MODULE.^name } } }; say M::C.m"#, "M\n"),
		// A role named like a class of the language, taken from the package.
		PrintedCase(#"role List { method foo { 'role' } }; class C does OUR::List { }; say C.new.foo, ' ', ::OUR::C.new.foo"#, "role role\n"),
		PrintedCase(#"{ my module MM { our sub f { 1 } }; say MM::f() }; { my module MM { our sub f { 2 } }; say MM::f() }"#, "1\n2\n"),
	]

	@Test("the module around the text", arguments: ModuleNameAndMyPackageProgramTests.cases)
	func module(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"say ::?MODULE"#, "X::NoSuchSymbol", nil),
		RaisedCase(#"package P { say $?MODULE }"#, "X::Undeclared", nil),
		RaisedCase(#"module M { }; say $?MODULE"#, "X::Undeclared", nil),
		RaisedCase(#"my package P { }; my P $x"#, "X::Syntax::Variable::BadType", nil),
		RaisedCase(#"my package P { }; sub f(P $x) { }"#, "X::Parameter::BadType", nil),
		RaisedCase(#"my package P { }; class C is P { }"#, "X::Inheritance::Unsupported", nil),
		RaisedCase(#"my package P { }; class C does P { }"#, "X::Composition::NotComposable", nil),
		// The semicolon form is too late only inside the body of a package.
		RaisedCase(#"my module M { { package B; } }"#, "X::UnitScope::TooLate", nil),
		RaisedCase(#"class C { package B; }"#, "X::UnitScope::TooLate", nil),
		RaisedCase(#"{ package B; }"#, "X::UnitScope::MustHaveUnit", nil),
		RaisedCase(#"if 1 { package B; }"#, "X::UnitScope::MustHaveUnit", nil),
		RaisedCase(#"sub f { module B; }"#, "X::UnitScope::MustHaveUnit", nil),
	]

	@Test("where there is no module and what a package cannot be", arguments: ModuleNameAndMyPackageProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a package made by writing a variable")
struct WrittenPackageProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"$Foo::x = 1; my $s = Foo::; say $s<$x>; say Foo::.keys; say Foo::<$x>"#, "1\n($x)\n1\n"),
		PrintedCase(#"$Foo::x = 2; say Foo::.^name"#, "Stash\n"),
		PrintedCase(#"$Foo::x = 3; my $k = '$x'; say Foo::{'$x'}, ' ', Foo::{$k}"#, "3 3\n"),
		PrintedCase(#"$Terrain::Hill::mountain = 108; say Terrain::Hill::<$mountain>, ' ', Terrain::Hill::.keys"#, "108 ($mountain)\n"),
		PrintedCase(#"$Foo::x = 4; $Foo::y = 5; say Foo::.keys.sort.join(' ')"#, "$x $y\n"),
	]

	@Test("the package is there to be asked", arguments: WrittenPackageProgramTests.cases)
	func written(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
