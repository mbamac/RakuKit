// Names of classes: classes inside classes and modules, names with `::`,
// packages that later become classes, `GLOBAL::`, names computed while
// compiling, and the adverbs `:ver`, `:auth` and `:api`.
//
// Expected values come from running the language; a class in a module named
// `::F` keeps an ordinary name.

import Testing

@Suite("Programs: names of classes")
struct ClassNameProgramTests {
	static let nestedCases: [PrintedCase] = [
		PrintedCase(#"class A { class B { method m { 1 } }; method g { B.m } }; say A.g, A::B.m, ' ', A::B.^name"#, "11 A::B\n"),
		PrintedCase(#"class A { class B { method m { A.^name } }; class C { method m { B.^name } } }; say A::B.m, ' ', A::C.m"#, "A A::B\n"),
		PrintedCase(#"module M { class C { method m { 1 } }; our sub f { C.m } }; say M::C.m, M::f(), ' ', M::C.^name"#, "11 M::C\n"),
		PrintedCase(#"module M { class C { class D { } } }; say M::C::D.^name"#, "M::C::D\n"),
		PrintedCase(#"module M { class C { }; our sub f { M::C.^name } }; say M::f()"#, "M::C\n"),
		PrintedCase(#"module M { { class A { method m { 1 } } }; our sub f { A.m } }; say M::f(), M::A.m"#, "11\n"),
		PrintedCase(#"module M { sub g { class A { method m { 1 } } }; our sub f { A.m } }; say M::f(), M::A.m"#, "11\n"),
		PrintedCase(#"class O { method g { class I { method m { 1 } } }; method h { I.m } }; say O.h, O::I.m"#, "11\n"),
		PrintedCase(#"class A { class A { method m { 'in' } }; method m { A.m } }; say A.m, ' ', A::A.m"#, "in in\n"),
		PrintedCase(#"class A { class Int { }; method m { Int.^name ~ (5 ~~ Int) } }; say A.m, ' ', 5 ~~ Int"#, "A::IntFalse True\n"),
		PrintedCase(#"class A { constant K = 4; enum Z <p q>; subset S of Int }; say A::K, ' ', A::Z::q == 1"#, "4 True\n"),
		PrintedCase(#"class A { sub f { 1 }; our sub g { 2 }; method m { f() + g() } }; say A.m, A::g()"#, "32\n"),
		PrintedCase(#"class A-b'c { method m { 1 } }; say A-b'c.^name"#, "A-b'c\n"),
		PrintedCase(#"class A { class B { }; method m { ::("B").^name }; method n { ::("A::B").^name } }; say A.m, ' ', A.n"#, "A::B A::B\n"),
		PrintedCase(#"class class { method m { 4 } }; say class.m"#, "4\n"),
		PrintedCase(#"class if { }; say if.^name"#, "if\n"),
	]

	@Test("a class inside a package is seen by its short and full names", arguments: ClassNameProgramTests.nestedCases)
	func nested(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let declaredInsideCases: [PrintedCase] = [
		PrintedCase(#"class A { enum Z <p q> }; say A::p"#, "p\n"),
		PrintedCase(#"class A { subset S of Int }; say A::S.^name"#, "A::S\n"),
	]

	@Test("an enum value and a subset declared in a class", arguments: ClassNameProgramTests.declaredInsideCases)
	func declaredInside(_ testCase: PrintedCase) {
		withKnownIssue("an enum value and a subset are not found by their names through the class") {
			try expectListProgram(testCase)
		}
	}

	static let qualifiedCases: [PrintedCase] = [
		PrintedCase(#"class A::B::C { }; say A::B::C.^name"#, "A::B::C\n"),
		PrintedCase(#"class A::B::C { }; class A::B { }; class A { }; say A.new.^name, ' ', A::B.new.^name, ' ', A::B::C.new.^name"#, "A A::B A::B::C\n"),
		PrintedCase(#"class A { method m { 1 } }; class A::B { method m { A.m } }; say A::B.m, A.m, ' ', A::B.new.^name"#, "11 A::B\n"),
		PrintedCase(#"module M { class A { }; class A::B is A { }; our sub f { A::B.^name } }; say M::f(), ' ', M::A::B.^mro.raku"#, "M::A::B (M::A::B, M::A, Any, Mu)\n"),
		PrintedCase(#"module M { class N::K { } }; say M::N::K.^name"#, "M::N::K\n"),
		PrintedCase(#"module M { }; class M::K { method m { 2 } }; say M::K.m"#, "2\n"),
		PrintedCase(#"module M { our $v = 3 }; class M::K { method m { $M::v } }; say M::K.m"#, "3\n"),
		PrintedCase(#"module M::N { class C { } }; class M::N::C::D { }; say M::N::C::D.^name, ' ', M::N::C.HOW.^name"#, "M::N::C::D Perl6::Metamodel::ClassHOW\n"),
		PrintedCase(#"class X::Y { method m { 2 } }; say X::Y.m, ' ', X::Y.^name, ' ', X::AdHoc.^name"#, "2 X::Y X::AdHoc\n"),
		PrintedCase(#"class X::Y is Exception { has $.a; method message { "a=$.a" } }; try die X::Y.new(a => 2); say $!.^name, ' ', $!.message"#, "X::Y a=2\n"),
		PrintedCase(#"class Int::Foo { }; say Int::Foo.^name, ' ', 5 ~~ Int"#, "Int::Foo True\n"),
		PrintedCase(#"my class A { method m { 1 } }; class A::B { method m { 2 } }; say A.m, A::B.m, ' ', GLOBAL::<A>:exists"#, "12 True\n"),
		PrintedCase(#"my class A::X { }; our class A::Y is A::X { }; say A::Y.^mro.raku"#, "(A::Y, A::X, Any, Mu)\n"),
		// A package standing for a part of a name becomes a class later and
		// keeps what it held; earlier code sees the class.
		PrintedCase(#"class A::B::C { }; my \x = A::B; class A::B { method m { 1 } }; say x.new.m"#, "1\n"),
		PrintedCase(#"class A::B { }; my \x = A; class A { method m { 1 } }; say x.new.m"#, "1\n"),
		PrintedCase(#"class A::B { our $v = 4 }; class A { our $w = 5 }; say $A::B::v, $A::w"#, "45\n"),
		PrintedCase(#"class A::B::C { method m { 'c' } }; class A::B { }; say A::B::C.m, ' ', A::B.new.^name"#, "c A::B\n"),
	]

	@Test("names with ::", arguments: ClassNameProgramTests.qualifiedCases)
	func qualified(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let globalCases: [PrintedCase] = [
		PrintedCase(#"module M { class GLOBAL::E { method m { $?PACKAGE.^name } } }; say E.m, ' ', E.^name"#, "E E\n"),
		PrintedCase(#"class GLOBAL::E { method m { 5 } }; say E.m, ' ', E.^name"#, "5 E\n"),
		PrintedCase(#"class ::F { method m { 5 } }; say F.m, ' ', F.^name"#, "5 F\n"),
		PrintedCase(#"module M { class ::F { } }; say M::F.^name"#, "M::F\n"),
		PrintedCase(#"class ::("F") { method m { 5 } }; say F.m"#, "5\n"),
		PrintedCase(#"constant N = "G"; class ::(N) { method m { 5 } }; say G.m, ' ', G.^name"#, "5 G\n"),
		PrintedCase(#"class A::("B") { }; say A::B.^name"#, "A::B\n"),
	]

	@Test("GLOBAL and names that are computed", arguments: ClassNameProgramTests.globalCases)
	func global(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let failureCases: [RaisedCase] = [
		RaisedCase(#"class A { class B { } }; B"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"module M { class C { } }; C"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"class A { method m { B.^name } }; class A::B { }"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"class A::B { method m { B.^name } }"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"class A::B::C { }; A::B.new"#, "X::AdHoc", "You cannot create an instance of this type (A::B)"),
		RaisedCase(#"class A { }; class A::B { }; class C is A { }; C::B"#, "X::AdHoc", "Could not find symbol '&B' in 'C'"),
		RaisedCase(#"A.m; class A { method m { } }"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"class OUR::E { }"#, "X::PseudoPackage::InDeclaration", "Cannot use pseudo package OUR in package name"),
		RaisedCase(#"class MY::E { }"#, "X::PseudoPackage::InDeclaration", "Cannot use pseudo package MY in package name"),
		RaisedCase(#"class CORE::E { }"#, "X::PseudoPackage::InDeclaration", "Cannot use pseudo package CORE in package name"),
	]

	@Test("names that are not seen or not allowed", arguments: ClassNameProgramTests.failureCases)
	func failure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let adverbCases: [PrintedCase] = [
		PrintedCase(#"class C:ver<1.2>:auth<me> { }; say C.^ver, ' ', C.^auth, ' ', C.^name, ' ', C.gist, ' ', C.raku, ' ', C.new.raku"#, "v1.2 me C (C) C C.new\n"),
		PrintedCase(#"class C:ver<1.2>:auth<me>:api<3> { }; say C.^api, ' ', C.^api.^name, ' ', C.^ver.^name, ' ', C.^auth.^name"#, "3 Str Version Str\n"),
		PrintedCase(#"class C { }; say C.^ver.raku, ' ', C.^auth.raku, ' ', C.^api.raku"#, "Mu \"\" \"\"\n"),
		PrintedCase(#"class C:ver(v1.2.3) { }; say C.^ver"#, "v1.2.3\n"),
		PrintedCase(#"class C:ver<1.2.*> { }; say C.^ver"#, "v1.2.*\n"),
		PrintedCase(#"class C:ver("1." ~ 5) { }; say C.^ver"#, "v1.5\n"),
		PrintedCase(#"constant V = "2.5"; class C:ver(V) { }; say C.^ver"#, "v2.5\n"),
		PrintedCase(#"class C:api(2) { }; say C.^api.raku"#, "\"2\"\n"),
		PrintedCase(#"class C:auth("a b") { }; say C.^auth.raku"#, "\"a b\"\n"),
		PrintedCase(#"my class C:ver<1.2> { }; say C.^ver"#, "v1.2\n"),
		PrintedCase(#"grammar G:ver<1.2> { }; say G.^ver"#, "v1.2\n"),
		PrintedCase(#"role R:ver<1.2>:auth<a> { }; say R.^ver, ' ', R.^auth, ' ', R.^name"#, "v1.2 a R\n"),
		PrintedCase(#"class A::B:ver<3> { }; say A::B.^ver, ' ', A::B.^name"#, "v3 A::B\n"),
	]

	@Test("versions and authorities", arguments: ClassNameProgramTests.adverbCases)
	func adverbs(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let packageValueCases: [PrintedCase] = [
		PrintedCase(#"class A::B::C { }; say A::B::C.^name, ' ', A::B.^name, ' ', A::B.HOW.^name, ' ', A.HOW.^name"#, "A::B::C A::B Perl6::Metamodel::PackageHOW Perl6::Metamodel::PackageHOW\n"),
		PrintedCase(#"module M:ver<1.2>:auth<me> { }; say M.^ver, ' ', M.^auth, ' ', M.^name"#, "v1.2 me M\n"),
		PrintedCase(#"package K:ver<1.2> { }; try K.^ver; say $!.^name"#, "X::Method::NotFound\n"),
	]

	@Test("a package as a value with a metaobject", arguments: ClassNameProgramTests.packageValueCases)
	func packageValue(_ testCase: PrintedCase) {
		withKnownIssue("a package is not a value with a metaobject") {
			try expectListProgram(testCase)
		}
	}

	static let shortNameCases: [PrintedCase] = [
		PrintedCase(#"class A { class B { } }; say A::B.^shortname"#, "B\n")
	]

	@Test("the short name of a nested class", arguments: ClassNameProgramTests.shortNameCases)
	func shortName(_ testCase: PrintedCase) {
		withKnownIssue("the metamethod shortname is not supported") {
			try expectListProgram(testCase)
		}
	}

	static let adverbFailureCases: [RaisedCase] = [
		RaisedCase(#"class C:D { }"#, "X::Syntax::Type::Adverb", "Cannot use adverb D on a type name (only 'ver', 'auth' and 'api' are understood)"),
		RaisedCase(#"class C:foo { }"#, "X::Syntax::Type::Adverb", "Cannot use adverb foo on a type name (only 'ver', 'auth' and 'api' are understood)"),
		RaisedCase(#"class C:name<Bar> { }"#, "X::Syntax::Type::Adverb", "Cannot use adverb name on a type name (only 'ver', 'auth' and 'api' are understood)"),
		RaisedCase(#"class C:!ver { }"#, "X::Comp::AdHoc", "Unable to parse class definition"),
		RaisedCase(#"my $c = class :ver<1.2> { }"#, "X::Comp::AdHoc", "Unable to parse class definition"),
		RaisedCase(#"class C:ver<1.2> { }; C:ver<1.2>.^name"#, "X::InvalidTypeSmiley", "Invalid type smiley ':ver' used, only ':D', ':U' and ':_' are allowed"),
	]

	@Test("adverbs a type name does not take", arguments: ClassNameProgramTests.adverbFailureCases)
	func adverbFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class C:foo { }}; say $!.^name, ' ', $!.adverb"#, "X::Syntax::Type::Adverb foo\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class OUR::E { }}; say $!.pseudo-package, ' ', $!.action"#, "OUR package name\n"),
	]

	@Test("the errors about names carry their fields", arguments: ClassNameProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
