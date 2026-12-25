// Anonymous classes and the scope of a class name: `my`, `our` and no
// declarator, in blocks, routines and classes; the classes a method sees
// outside itself.
//
// Expected values come from running the language; an unknown name is reported
// as a name, not as a routine.

import Testing

@Suite("Programs: anonymous classes and the scope of a class")
struct ClassScopeProgramTests {
	static let anonymousCases: [PrintedCase] = [
		PrintedCase(#"my $c = class { }; say $c.^name.starts-with('<anon|'), ' ', $c.gist eq '(' ~ $c.^name ~ ')', ' ', $c.raku eq $c.^name"#, "True True True\n"),
		PrintedCase(#"my $c = class :: { }; say $c.^name.starts-with('<anon|'), ' ', $c.gist eq '(' ~ $c.^name ~ ')'"#, "True True\n"),
		PrintedCase(#"my $c = class { has $.x }; my $o = $c.new(x => 5); say $o.raku eq $c.^name ~ '.new(x => 5)', ' ', $o.gist eq $o.raku"#, "True True\n"),
		PrintedCase(#"my $c = class { }; my $d = class { }; say $c === $d, ' ', $c.^name eq $d.^name, ' ', $c.WHICH eq $d.WHICH"#, "False False False\n"),
		PrintedCase(#"class P { method m { 1 } }; my $c = class :: is P { }; say $c.m, ' ', $c.^mro.elems"#, "1 4\n"),
		PrintedCase(#"my $c = anon class Foo { method m { $?CLASS.^name } }; say $c.^name, ' ', $c.gist, ' ', $c.raku, ' ', $c.new.raku, ' ', $c.m"#, "Foo (Foo) Foo Foo.new Foo\n"),
		PrintedCase(#"my $c = anon class Foo { }; my $d = anon class Foo { }; say $c === $d, ' ', $c.^name, ' ', $d.^name"#, "False Foo Foo\n"),
		PrintedCase(#"class Foo { method m { 1 } }; my $c = anon class Foo { method m { 2 } }; say Foo.m, $c.m"#, "12\n"),
		PrintedCase(#"my $c = anon class Foo is Int { }; say $c.new(5) + 1, ' ', $c.^mro.raku"#, "6 (Foo, Int, Cool, Any, Mu)\n"),
		// One type per declaration in the text, however often it runs.
		PrintedCase(#"sub f { class { } }; say f() === f()"#, "True\n"),
		PrintedCase(#"my @c = (^2).map({ class { } }); say @c[0] === @c[1]"#, "True\n"),
		PrintedCase(#"my $c = anon class Foo { }; try ::("Foo").new; say $!.^name"#, "X::NoSuchSymbol\n"),
		PrintedCase(#"try (class { }).nope; say $!.^name"#, "X::Method::NotFound\n"),
		PrintedCase(#"sub f { return class { method m { 7 } } }; say f().m"#, "7\n"),
	]

	@Test("classes without a name", arguments: ClassScopeProgramTests.anonymousCases)
	func anonymous(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let anonymousFailureCases: [RaisedCase] = [
		RaisedCase(#"class P { }; my $c = class is P { }"#, "X::Comp::AdHoc", "Unable to parse class definition"),
		RaisedCase(#"my $c = anon class Foo { method m { Foo.^name } }"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"my $c = anon class Foo { }; Foo"#, "X::Undeclared::Symbols", "Undeclared name:\n    Foo used at line 1"),
		RaisedCase(#"state class A { }"#, "X::Declaration::Scope", "Cannot use 'state' with class declaration"),
		RaisedCase(#"has class A { }"#, "X::Declaration::Scope", "Cannot use 'has' with class declaration"),
	]

	@Test("forms of anonymous classes that are refused", arguments: ClassScopeProgramTests.anonymousFailureCases)
	func anonymousFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let scopeCases: [PrintedCase] = [
		PrintedCase(#"{ class A { method m { 3 } } }; say A.m"#, "3\n"),
		PrintedCase(#"{ our class A { method m { 3 } } }; say A.m, OUR::A.m, GLOBAL::A.m"#, "333\n"),
		PrintedCase(#"sub f { class A { method m { 3 } } }; say A.m"#, "3\n"),
		PrintedCase(#"if True { class A { method m { 3 } } }; say A.m"#, "3\n"),
		PrintedCase(#"sub f { my class A { method m { 3 } }; A }; say f().m, ' ', f().^name"#, "3 A\n"),
		PrintedCase(#"class O { my class I { method m { 3 } }; method g { I.m } }; say O.g"#, "3\n"),
		PrintedCase(#"class O { my class I { }; method g { I.^name } }; say O.g"#, "O::I\n"),
		PrintedCase(#"class O { our class I { method m { 3 } } }; say O::I.m, ' ', O::I.^name"#, "3 O::I\n"),
		PrintedCase(#"{ my class A { method m { 1 } }; { my class A { method m { 2 } }; say A.m }; say A.m }"#, "2\n1\n"),
		PrintedCase(#"my class A { }; say OUR::<A>:exists, GLOBAL::<A>:exists, MY::<A>:exists"#, "FalseFalseTrue\n"),
		PrintedCase(#"class A { }; say OUR::<A>:exists, GLOBAL::<A>:exists, MY::<A>:exists"#, "TrueTrueTrue\n"),
		PrintedCase(#"{ class A { method m { 1 } }; { say A.m }; }; { say A.m }"#, "1\n1\n"),
		PrintedCase(#"my class A::B { }; say A::B.^name, ' ', GLOBAL::<A>:exists"#, "A::B False\n"),
		// Methods see the variables of the latest run of their surroundings.
		PrintedCase(#"sub f($x) { my class A { method m { $x } }; A }; my $a = f(1); my $b = f(2); say $a.m, $b.m"#, "22\n"),
		PrintedCase(#"sub f($x) { my $y = $x; class { method m { $y } } }; my $a = f(1); my $b = f(2); say $a.m, $b.m"#, "22\n"),
		PrintedCase(#"my $x = 5; class A { method m { $x } }; $x = 6; say A.m"#, "6\n"),
	]

	@Test("where the name of a class is seen", arguments: ClassScopeProgramTests.scopeCases)
	func scope(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let scopeFailureCases: [RaisedCase] = [
		RaisedCase(#"{ my class A { }; A.new }; A"#, "X::Undeclared::Symbols", "Undeclared name:\n    A used at line 1"),
		RaisedCase(#"sub f { my class A { } }; A"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"class O { my class I { } }; I"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"class O { my class I { } }; my $r = O::I; say 1"#, "X::AdHoc", "Could not find symbol '&I' in 'O'"),
	]

	@Test("a my class is not seen from outside", arguments: ClassScopeProgramTests.scopeFailureCases)
	func scopeFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
