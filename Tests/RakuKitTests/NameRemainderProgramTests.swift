// Forms of names found by the test suite of the language: constants of a
// package by a computed name, packages seen from inside and from `EVAL`,
// names a block hides, attributes of exceptions about names and defaults,
// and a few declarations.
//
// Expected values come from running the language; where it does not do what
// its test suite asks for, the test suite decides.

import Testing

@Suite("Programs: constants and packages reached by name")
struct PackageReachProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"package P { our constant $a = 1; our constant @b = 2, 3; our constant %c = x => 4; our constant &d = { 5 }; our constant E = 6 }; say ::('$P::a'), ' ', ::('@P::b'), ' ', ::('%P::c')<x>, ' ', ::('&P::d')(), ' ', ::('P::E')"#, "1 (2 3) 4 5 6\n"),
		PrintedCase(#"BEGIN our constant &begin-not = CORE::<&not>; say begin-not(False)"#, "True\n"),
		PrintedCase(#"my $our = 'OUR'; ::($our)::A44 := class { our $x = 41 }; say $::($our)::A44::x"#, "41\n"),
		PrintedCase(#"{ try { die 'x' }; say $::('!').^name }"#, "X::AdHoc\n"),
		// A package of the package is found from a routine inside it.
		PrintedCase(#"package P { our package Q { our sub pkg { 1 } }; our sub g { Q::pkg() } }; say P::g()"#, "1\n"),
		PrintedCase(#"module M { our package Our::Package { } }; say M::Our::Package.^name"#, "M::Our::Package\n"),
		PrintedCase(#"package P { }; say EVAL q[P.^name]"#, "P\n"),
	]

	@Test("the name is found", arguments: PackageReachProgramTests.cases)
	func found(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"package ThisEmpty { }; EVAL q[ThisEmpty.no_such_sub_or_prop]"#, "X::Method::NotFound", nil),
		RaisedCase(#"module ThisEmpty { }; EVAL q[ThisEmpty.no_such_sub_or_prop]"#, "X::Method::NotFound", nil),
	]

	@Test("a package from outside is a package in EVAL", arguments: PackageReachProgramTests.errorCases)
	func inEval(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: names that a block or a routine shares")
struct SharedNameProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $t; for 'a' { $t = sub { $OUTER::_ } }; say $t()"#, "a\n"),
		PrintedCase(#"my $t; given 'b' { $t = sub { $OUTER::_ } }; say $t()"#, "b\n"),
		PrintedCase(#"module A { }; { my module A { } }; say 1"#, "1\n"),
		PrintedCase(#"my module foo { }; sub foo() { 'sub' }; say foo.HOW ~~ Metamodel::ModuleHOW, ' ', &foo()"#, "True sub\n"),
	]

	@Test("each name keeps its meaning", arguments: SharedNameProgramTests.cases)
	func shared(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: what an exception about a name or a default holds")
struct NameExceptionFieldProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class Foo { }; try EVAL q[use strict; $foo = 10]; say $!.^name; say $!.suggestions ~~ 'Foo'"#, "X::Undeclared\nTrue\n"),
		PrintedCase(#"try EVAL q[my Int $a is default(Nil)]; say $!.^name; say $!.got === Nil"#, "X::Parameter::Default::TypeCheck\nTrue\n"),
		PrintedCase(#"try EVAL q[my Int @a is default(Nil)]; say $!.got === Nil"#, "True\n"),
		PrintedCase(#"try EVAL q[class A { has Int $.a is default('foo') }]; say $!.^name; say $!.got"#, "X::TypeCheck::Attribute::Default\nfoo\n"),
		PrintedCase(#"try EVAL q[class A { has Int $.a is default(Nil) }]; say $!.got === Nil"#, "True\n"),
	]

	@Test("the fields are filled", arguments: NameExceptionFieldProgramTests.cases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: declarations found by the names tests")
struct NameDeclarationRemainderProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class C { has %.a{Str:D} is rw is default(42) }; say C.new.a<x>"#, "42\n"),
		PrintedCase(#"my (:@even, :@odd) := classify { $_ %% 2 ?? 'even' !! 'odd' }, (1, 2, 3, 4, 5); say @even; say @odd"#, "[2 4]\n[1 3 5]\n"),
		PrintedCase(#"class M { method postcircumfix:<[ ]>($i) { "p$i" } }; my $/ := M.new; say $0"#, "p0\n"),
		PrintedCase(#"EVAL 'my proto $!'; EVAL 'my proto $/'; say 'ok'"#, "ok\n"),
	]

	@Test("the declaration is accepted", arguments: NameDeclarationRemainderProgramTests.cases)
	func accepted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"my a;"#, "X::Syntax::Malformed", nil),
		RaisedCase(#"my a = 10;"#, "X::Syntax::Malformed", nil),
	]

	@Test("a name without a sigil is no declaration", arguments: NameDeclarationRemainderProgramTests.errorCases)
	func malformed(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
