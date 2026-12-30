// Packages and their `Stash`: the live view in both directions, creation on
// writing, binding and deleting, packages in between, packages and modules as
// values, repeated declarations, `$?PACKAGE`, `GLOBAL` and `our`.
//
// Expected values come from running the language.

import Testing

@Suite("Programs: the Stash of a package")
struct PackageStashProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"package F { our $a = 1 }; my $s = F::; $F::b = 2; say $s<$b>; $s<$c> = 3; say $F::c; say F:: === F.WHO"#, "2\n3\nTrue\n"),
		PrintedCase(#"package F { our $a = 1 }; F::<$a>:delete; say F::<$a>:exists, ' ', F::.elems"#, "False 0\n"),
		PrintedCase(#"package F { }; F::<$n> = 8; say $F::n"#, "8\n"),
		PrintedCase(#"my $x = 5; package P { }; P::<$b> := $x; $x = 6; say $P::b"#, "6\n"),
		PrintedCase(#"package F { our $x = 1 }; my $y = 5; $F::x := $y; $y = 6; say $F::x"#, "6\n"),
		PrintedCase(#"package P { }; say P::.^name, ' ', P::.^mro.map(*.^name).join(' ')"#, "Stash Stash Hash Map Cool Any Mu\n"),
		PrintedCase(#"package A { package B { } }; say A::B::.gist, ' ', A::B::.Str"#, "A::B A::B\n"),
		PrintedCase(#"say Int.WHO.^name, ' ', 5.WHO.Str"#, "Stash Int\n"),
		PrintedCase(#"class K { }; say ~K.new.WHO"#, "K\n"),
		PrintedCase(#"package E { }; say ?E::, ' ', ?Stash.new, ' ', Stash.new.gist"#, "False False <anon>\n"),
		PrintedCase(#"package K { our $a; our sub s { }; our @l; class C { } }; say K::.keys.sort.join(' ')"#, "$a &s @l C\n"),
		PrintedCase(#"package K { our $*o = 1 }; say K::.keys.join(' ')"#, "$*o\n"),
	]

	@Test("the same table from both sides", arguments: PackageStashProgramTests.cases)
	func stash(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unknownCases: [PrintedCase] = [
		PrintedCase(#"package Foo { }; say $Foo::nope.raku, ' ', Foo::<$nope>.raku, ' ', Foo::<$nope>:exists"#, "Any Any False\n"),
		PrintedCase(#"package Foo { }; say &Foo::nope.raku"#, "Any\n"),
		PrintedCase(#"say Nope::<$x>.raku"#, "Any\n"),
		PrintedCase(#"$Terrain::mountain = 108; say Terrain::<$mountain>"#, "108\n"),
		// Reading does not create the packages on the way.
		PrintedCase(#"say $Zed::Q::nope.raku; say MY::<Zed>:exists, GLOBAL::<Zed>:exists"#, "Any\nFalseFalse\n"),
	]

	@Test("names the package does not have", arguments: PackageStashProgramTests.unknownCases)
	func unknown(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unknownArrayCases: [PrintedCase] = [
		PrintedCase(#"package Foo { }; say @Foo::nope.raku"#, "Any\n"),
	]

	@Test("an array the package does not have is nothing too", arguments: PackageStashProgramTests.unknownArrayCases)
	func unknownArray(_ testCase: PrintedCase) {
		withKnownIssue("an array of a package that nothing declares is read as an empty array") {
			try expectListProgram(testCase)
		}
	}

	static let liveCases: [PrintedCase] = [
		// A Stash held before the write shows what was written.
		PrintedCase(#"$Foo::x = 1; my $s = Foo::; $Foo::y = 2; say $s<$y>"#, "2\n"),
		PrintedCase(#"my $s = Foo::; @Foo::l.push(1); %Foo::h<a> = 1; $Foo::n++; $Foo::m += 2; say $s.keys.sort"#, "($m $n %h @l)\n"),
		PrintedCase(#"sub f { Foo:: }; $Foo::a = 1; my $s = f(); $Foo::b = 2; say $s.keys.sort"#, "($a $b)\n"),
		// Reading makes no key.
		PrintedCase(#"package Foo { }; say $Foo::nope.raku; say Foo::.keys.elems; $Foo::nope = 1; say Foo::<$nope>:exists"#, "Any\n0\nTrue\n"),
	]

	@Test("a Stash shows the variables written after it was taken", arguments: PackageStashProgramTests.liveCases)
	func live(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let laterRoleCases: [PrintedCase] = [
		PrintedCase(#"EVAL q[role List { method foo { 'role' } }; class C1 does OUR::List { }; say C1.new.foo]"#, "role\n"),
		PrintedCase(#"EVAL q[role List { method foo { 'role' } }]; EVAL q[class C2 does OUR::List { }]; say ::OUR::C2.new.foo"#, "role\n"),
	]

	@Test("a role named through OUR, in one EVAL or in two", arguments: PackageStashProgramTests.laterRoleCases)
	func laterRole(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unknownErrorCases: [RaisedCase] = [
		RaisedCase(#"package Foo { }; Foo::f()"#, "X::AdHoc", "Could not find symbol '&f' in 'Foo'"),
		RaisedCase(#"package Foo { }; my $r = Foo::Bar; say 1"#, "X::AdHoc", nil),
		RaisedCase(#"package P { our Int $n = 1 }; P::<$n> = 'a'"#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"our Int %h; %h<a> = 'x'"#, "X::TypeCheck::Assignment", nil),
	]

	@Test("what a package refuses", arguments: PackageStashProgramTests.unknownErrorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let createCases: [PrintedCase] = [
		PrintedCase(#"$Foo::Bar::x = 1; say $Foo::Bar::x, ' ', ::('Foo').^shortname, ' ', ::('Foo::Bar').HOW ~~ Metamodel::PackageHOW"#, "1 Foo True\n"),
		PrintedCase(#"package Foo { }; $Foo::Bar::x = 2; say $Foo::Bar::x, ' ', ::('Foo::Bar').^name"#, "2 Foo::Bar\n"),
		PrintedCase(#"@A::l.push(3); %A::h<k> = 4; say @A::l, ' ', %A::h<k>"#, "[3] 4\n"),
		PrintedCase(#"@OUR::l = 1, 2; say @OUR::l.^name, ' ', @OUR::l.elems"#, "Array 2\n"),
		PrintedCase(#"%OUR::h = a => 1; say %OUR::h.^name"#, "Hash\n"),
		PrintedCase(#"$::('OUR')::A42::x = 43; say $OUR::A42::x"#, "43\n"),
	]

	@Test("writing creates what is missing", arguments: PackageStashProgramTests.createCases)
	func create(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let declaredNameCases: [PrintedCase] = [
		PrintedCase(#"my $Foo::x = 6; say $Foo::x"#, "6\n"),
		PrintedCase(#"our $Foo::y = 1; say $Foo::y"#, "1\n"),
		PrintedCase(#"my Int $C::x = 2; say $C::x"#, "2\n"),
		PrintedCase(#"state $B::x = 3; say $B::x"#, "3\n"),
		PrintedCase(#"my $GLOBAL::g = 1; say $GLOBAL::g"#, "1\n"),
		PrintedCase(#"my $MY::z = 2; say $z"#, "2\n"),
		PrintedCase(#"my $OUR::w = 3; say $OUR::w"#, "3\n"),
		PrintedCase(#"class GLOBAL::Foo { }; say GLOBAL::Foo.^name, ' ', Foo.^name"#, "Foo Foo\n"),
		PrintedCase(#"sub GLOBAL::agl { 1 }; say &*agl()"#, "1\n"),
		PrintedCase(#"package Foo { }; sub Foo::b { 2 }; say Foo::b()"#, "2\n"),
		PrintedCase(#"module Foo::MY { }; say 1"#, "1\n"),
	]

	@Test("a name with packages in a declaration", arguments: PackageStashProgramTests.declaredNameCases)
	func declaredName(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let pseudoNameCases: [RaisedCase] = [
		RaisedCase(#"sub OUR::b { }"#, "X::PseudoPackage::InDeclaration", nil),
		RaisedCase(#"sub MY::b { }"#, "X::PseudoPackage::InDeclaration", nil),
		RaisedCase(#"module MY { }"#, "X::PseudoPackage::InDeclaration", nil),
		RaisedCase(#"class CALLER::Foo { }"#, "X::PseudoPackage::InDeclaration", nil),
		RaisedCase(#"unit module OUR;"#, "X::PseudoPackage::InDeclaration", nil),
		RaisedCase(#"module PROCESS { }"#, "X::PseudoPackage::InDeclaration", nil),
		RaisedCase(#"module GLOBAL { }"#, "X::PseudoPackage::InDeclaration", nil),
	]

	@Test("pseudo-packages in a declaration", arguments: PackageStashProgramTests.pseudoNameCases)
	func pseudoName(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: packages and modules as values")
struct PackageValueProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"package P0 { }; say P0.defined, ' ', P0.gist, ' ', P0.raku, ' ', P0.^name, ' ', P0 ~~ Any, ' ', P0 ~~ Cool"#, "False (P0) P0 P0 True False\n"),
		PrintedCase(#"package P0 { }; say P0.WHICH.^name"#, "ValueObjAt\n"),
		PrintedCase(#"module M { }; say M.HOW ~~ Metamodel::ModuleHOW, ' ', M.gist"#, "True (M)\n"),
		PrintedCase(#"module M:ver<1.2>:auth<me> { }; say M.^ver, ' ', M.^auth"#, "v1.2 me\n"),
		PrintedCase(#"module M { }; say M.^auth.raku, ' ', M.^ver.^name"#, "\"\" Mu\n"),
		PrintedCase(#"package A { package B { } }; say A::B.^name, ' ', A::B.^shortname"#, "A::B B\n"),
		PrintedCase(#"my $p = my package M { }; say $p.^name, ' ', OUR::<M>:exists"#, "M False\n"),
		PrintedCase(#"unit module Foo::Bar; class C { }; say C.^name"#, "Foo::Bar::C\n"),
	]

	@Test("what a package is", arguments: PackageValueProgramTests.cases)
	func values(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let anonymousCases: [PrintedCase] = [
		PrintedCase(#"say (package { }).^name"#, "<anon>\n"),
		PrintedCase(#"say (module { }).^name.starts-with('<anon')"#, "True\n"),
	]

	@Test("a package without a name is a value too", arguments: PackageValueProgramTests.anonymousCases)
	func anonymous(_ testCase: PrintedCase) {
		withKnownIssue("a package or a module without a name is not supported") {
			try expectListProgram(testCase)
		}
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"package P0 { }; P0.new"#, "X::AdHoc", "You cannot create an instance of this type (P0)"),
		RaisedCase(#"package P0 { }; P0.nope"#, "X::Method::NotFound", nil),
		RaisedCase(#"package P { }; my P $x"#, "X::Syntax::Variable::BadType", nil),
		RaisedCase(#"package P { }; sub f(P $x) { }"#, "X::Parameter::BadType", nil),
		RaisedCase(#"package P { }; class C is P { }"#, "X::Inheritance::Unsupported", nil),
		RaisedCase(#"package P { }; class C does P { }"#, "X::Composition::NotComposable", nil),
		RaisedCase(#"module T is nosuchtype { }"#, "X::Inheritance::UnknownParent", nil),
		RaisedCase(#"my package A { package B; 1 + 1 }"#, "X::UnitScope::TooLate", nil),
	]

	@Test("what a package cannot be", arguments: PackageValueProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let redeclarationCases: [PrintedCase] = [
		PrintedCase(#"package A { our $a = 1 }; package A { our $b = 2 }; say $A::a + $A::b"#, "3\n"),
		PrintedCase(#"package A { }; module A { }; say 1"#, "1\n"),
		PrintedCase(#"package A { our $x = 7 }; class A { }; say $A::x"#, "7\n"),
		PrintedCase(#"{ my module M { } }; { my module M { } }; say 1"#, "1\n"),
		PrintedCase(#"module A::B { }; module A { }; say A::B.^name"#, "A::B\n"),
		PrintedCase(#"class A::B { }; class A { }; say A::B.^name, ' ', A.new.^name"#, "A::B A\n"),
		PrintedCase(#"class A { }; class A::B { }; say A::B.^name"#, "A::B\n"),
		PrintedCase(#"package Foo { our $a = 1 }; EVAL q[package Foo { our $b = 2 }]; say $Foo::a + $Foo::b"#, "3\n"),
	]

	@Test("a second declaration of a name", arguments: PackageValueProgramTests.redeclarationCases)
	func redeclare(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let redeclarationErrorCases: [RaisedCase] = [
		RaisedCase(#"module M { }; module M { }"#, "X::Redeclaration", nil),
		RaisedCase(#"class M { }; module M { }"#, "X::Redeclaration", nil),
		RaisedCase(#"module M { }; class M { }"#, "X::Redeclaration", nil),
		RaisedCase(#"my module M { }; my module M { }"#, "X::Redeclaration", nil),
	]

	@Test("a module or a class is declared once", arguments: PackageValueProgramTests.redeclarationErrorCases)
	func redeclareRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: $?PACKAGE, GLOBAL and our")
struct GlobalAndOurProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say $?PACKAGE === GLOBAL"#, "True\n"),
		PrintedCase(#"package P { say $?PACKAGE === P, ' ', ::?PACKAGE.^name }"#, "True P\n"),
		PrintedCase(#"module M { class C { method m { $?MODULE === M } } }; say M::C.m"#, "True\n"),
		PrintedCase(#"module M { say ::?MODULE.^name }"#, "M\n"),
		PrintedCase(#"role R { method m { $?PACKAGE.^name } }; class C does R { }; say C.m"#, "R\n"),
		PrintedCase(#"say GLOBAL, ' ', GLOBAL.WHO === GLOBAL::"#, "(GLOBAL) True\n"),
		PrintedCase(#"GLOBAL::<$n> = 1; say $*n"#, "1\n"),
		PrintedCase(#"$GLOBAL::o = 'g'; $PROCESS::o = 'p'; say $*o"#, "g\n"),
		PrintedCase(#"my $f = $*nosuch; say $f.defined; say $f.exception.^name"#, "False\nX::Dynamic::NotFound\n"),
		PrintedCase(#"{ our $r = 1 }; say $OUR::r"#, "1\n"),
		PrintedCase(#"say $OUR::r.raku; { our $r = 1 }"#, "Any\n"),
		PrintedCase(#"say @OUR::l.elems; { our @l = 1, 2 }"#, "0\n"),
		PrintedCase(#"say &OUR::inner(); sub f { our sub inner { 'in' } }"#, "in\n"),
		PrintedCase(#"our $x = 1; { our $x; say $x }"#, "1\n"),
		PrintedCase(#"sub f { our $q = 5 }; f(); say $OUR::q"#, "5\n"),
		PrintedCase(#"package P { our sub c { 1 }; say OUR::c() }"#, "1\n"),
	]

	@Test("the current package and the variables of packages", arguments: GlobalAndOurProgramTests.cases)
	func packageVariables(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let evalCases: [PrintedCase] = [
		PrintedCase(#"EVAL q[our $e = 5]; say OUR::<$e>; say EVAL q[our $e; $e]"#, "5\n5\n"),
		PrintedCase(#"EVAL q[our $e = 6]; say ::('$e')"#, "6\n"),
		PrintedCase(#"EVAL q[our constant KK = 3]; say EVAL q[KK]"#, "3\n"),
		PrintedCase(#"EVAL q[our class CC { }]; say EVAL q[CC.^name]"#, "CC\n"),
	]

	@Test("our from the text of EVAL", arguments: GlobalAndOurProgramTests.evalCases)
	func fromEval(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let evalErrorCases: [RaisedCase] = [
		RaisedCase(#"EVAL q[our $e = 5]; EVAL q[$e]"#, "X::Undeclared", nil),
	]

	@Test("a variable of EVAL is not seen by its bare name", arguments: GlobalAndOurProgramTests.evalErrorCases)
	func bareFromEval(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
