// The body of a class is a block run where it stands: when it runs, how often,
// its phasers and variables, what it may say, and what `$?CLASS` and
// `::?CLASS` name.
//
// Expected values come from running the language, not from the code under
// test.

import Testing

@Suite("Programs: the body of a class")
struct ClassBodyOrderProgramTests {
	static let orderCases: [PrintedCase] = [
		PrintedCase(#"say 1; class A { say 2; method m { say 'm' }; say 3 }; say 4; A.m"#, "1\n2\n3\n4\nm\n"),
		// new does not run the body again.
		PrintedCase(#"class A { say 'body' }; A.new; A.new"#, "body\n"),
		PrintedCase(#"class A { BEGIN { say 'begin' }; INIT { say 'init' }; ENTER { say 'enter' }; LEAVE { say 'leave' }; say 'body'; CHECK { say 'check' } }; say 'after'"#, "begin\ncheck\ninit\nenter\nbody\nleave\nafter\n"),
		PrintedCase(#"sub f { class A { say 'body' }; 1 }; f(); f()"#, "body\nbody\n"),
		PrintedCase(#"for ^2 { class A { say 'body' } }"#, "body\nbody\n"),
		PrintedCase(#"sub f { class A { say 'body'; method m { 3 } } }; say A.m"#, "3\n"),
		PrintedCase(#"class A { class B { say 'B' }; say 'A' }"#, "B\nA\n"),
		// The class is complete at its closing brace.
		PrintedCase(#"class A { method m { 3 }; say A.new.m }"#, "3\n"),
		PrintedCase(#"class A { constant K = A.^name; method m { K } }; say A.m"#, "A\n"),
		PrintedCase(#"class A { has $.x = do { say 'default' }; say 'body' }; A.new"#, "body\ndefault\n"),
		PrintedCase(#"class A { my $n = 0; method m { ++$n } }; say A.m, A.m, A.new.m"#, "123\n"),
		PrintedCase(#"class A { say 'a'; last; say 'b' } for 1; say 'end'"#, "a\nend\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { EVAL 'method x { 4 }' }; say A.x"#, "4\n"),
	]

	@Test("when the body runs", arguments: ClassBodyOrderProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let bodyFailureCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { die "oops" }"#, "X::AdHoc", "oops", printed: "x\n"),
		// The body of a class is no routine to return from.
		RaisedCase(#"class A { return 5 }; say 'no'"#, "X::ControlFlow::Return", "Attempt to return outside of any Routine"),
		RaisedCase(#"class A { self }"#, "X::Syntax::Self::WithoutObject", "'self' used where no object is available"),
		RaisedCase(#"class A { my $x = self.^name }"#, "X::Syntax::Self::WithoutObject", "'self' used where no object is available"),
		RaisedCase(#"class A { $.x = 5 }"#, "X::Syntax::NoSelf", "Variable $.x used where no 'self' is available"),
		RaisedCase(#"class A { nosuch() }"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"class A { method m { nosuch() } }"#, "X::Undeclared::Symbols", nil),
	]

	@Test("what a body may not do", arguments: ClassBodyOrderProgramTests.bodyFailureCases)
	func bodyFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let compileTimeCases: [PrintedCase] = [
		PrintedCase(#"class A { method m { $?CLASS } }; say A.m === A"#, "True\n"),
		PrintedCase(#"class A { method m { ::?CLASS } }; class B is A { }; say B.m === A"#, "True\n"),
		PrintedCase(#"class A { class B { method m { $?CLASS.^name } }; method m { $?CLASS.^name } }; say A::B.m, ' ', A.m"#, "A::B A\n"),
		PrintedCase(#"class A { method m(::?CLASS:D: ::?CLASS $x) { 1 } }; say A.new.m(A); try A.new.m(5); say $!.^name; try A.m(A); say $!.^name"#, "1\nX::TypeCheck::Binding::Parameter\nX::Parameter::InvalidConcreteness\n"),
		PrintedCase(#"class A { our $v = $?CLASS.^name; method m { $v } }; say A.m, ' ', $A::v"#, "A A\n"),
		PrintedCase(#"class A { sub f { $?CLASS.^name }; method m { my &g = { $?CLASS.^name }; f() ~ g() } }; say A.m"#, "AA\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { method m { EVAL('$?CLASS.^name') } }; say A.m"#, "A\n"),
		PrintedCase(#"role R { method m { $?ROLE.^name ~ $?CLASS.^name }; method p { $?PACKAGE.^name } }; class A does R { }; say A.m, ' ', A.p"#, "RA R\n"),
		PrintedCase(#"grammar G { method m { $?CLASS.^name ~ $?PACKAGE.^name } }; say G.m"#, "GG\n"),
		PrintedCase(#"class A { method m { self.WHAT.^name } }; class B is A { }; say B.m"#, "B\n"),
		PrintedCase(#"class A { method m { A.new } }; say A.m.^name"#, "A\n"),
		PrintedCase(#"class A { method m { ::("A") } }; say A.m === A"#, "True\n"),
		PrintedCase(#"class A { method m { ::("Zork") } }; say A.m.exception.^name, ' ', A.m.exception.message"#, "X::NoSuchSymbol No such symbol 'Zork'\n"),
		PrintedCase(#"class A { }; my $n = "A"; say ::($n).new.^name, ' ', ::("A") === A"#, "A True\n"),
		PrintedCase(#"{ my class A { }; say ::("A").^name }; say ::("A").defined"#, "A\nFalse\n"),
	]

	@Test("$?CLASS, ::?CLASS and names looked up while running", arguments: ClassBodyOrderProgramTests.compileTimeCases)
	func compileTime(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let compileFailureCases: [RaisedCase] = [
		RaisedCase(#"say $?CLASS"#, "X::Undeclared", nil),
		RaisedCase(#"sub f { $?CLASS }"#, "X::Undeclared", nil),
		RaisedCase(#"module M { our sub f { $?CLASS } }"#, "X::Undeclared", nil),
		RaisedCase(#"class A { method m { $?ROLE } }"#, "X::Undeclared", nil),
		RaisedCase(#"class A { method m { $?CLASS = 5 } }; A.m"#, "X::Assignment::RO", nil),
	]

	@Test("$?CLASS outside a class", arguments: ClassBodyOrderProgramTests.compileFailureCases)
	func compileFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let classTypeCases: [PrintedCase] = [
		PrintedCase(#"class A { has ::?CLASS $.n }; say A.new(n => A.new).n.^name; try A.new(n => 5); say $!.^name"#, "A\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"class A { method t { my ::?CLASS $x; $x.^name } }; say A.t"#, "A\n"),
	]

	@Test("::?CLASS as the type of an attribute or a variable", arguments: ClassBodyOrderProgramTests.classTypeCases)
	func classType(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let classOutsideCases: [RaisedCase] = [
		RaisedCase(#"::?CLASS; 1"#, "X::NoSuchSymbol", "No such symbol '::?CLASS'")
	]

	@Test("::?CLASS outside a class", arguments: ClassBodyOrderProgramTests.classOutsideCases)
	func classOutside(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let unitPackageCases: [PrintedCase] = [
		PrintedCase(#"say $?PACKAGE.^name"#, "GLOBAL\n")
	]

	@Test("$?PACKAGE in the unit", arguments: ClassBodyOrderProgramTests.unitPackageCases)
	func unitPackage(_ testCase: PrintedCase) {
		withKnownIssue("$?PACKAGE outside a class or a role is not supported") {
			try expectListProgram(testCase)
		}
	}

	static let moduleNameCases: [PrintedCase] = [
		PrintedCase(#"module M { our sub f { $?MODULE.^name }; class C { method m { $?MODULE.^name ~ ' ' ~ $?PACKAGE.^name ~ ' ' ~ $?CLASS.^name } } }; say M::f(), ' ', M::C.m"#, "M M M::C M::C\n"),
		PrintedCase(#"module M { module N { class C { method m { $?MODULE.^name } } } }; say M::N::C.m"#, "M::N\n"),
	]

	@Test("$?MODULE inside a module", arguments: ClassBodyOrderProgramTests.moduleNameCases)
	func moduleName(_ testCase: PrintedCase) {
		withKnownIssue("the variable $?MODULE is not supported") {
			try expectListProgram(testCase)
		}
	}

	static let moduleOutsideCases: [RaisedCase] = [
		RaisedCase(#"say $?MODULE"#, "X::Undeclared", nil)
	]

	@Test("$?MODULE outside a module", arguments: ClassBodyOrderProgramTests.moduleOutsideCases)
	func moduleOutside(_ testCase: RaisedCase) {
		withKnownIssue("the variable $?MODULE is not supported") {
			try expectRaised(testCase)
		}
	}
}

@Suite("Programs: classes and roles at BEGIN time")
struct BeginTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"BEGIN { class C { method m { "m" } }; say C.m }"#, "m\n"),
		PrintedCase(#"BEGIN { role R { method m { "r" } }; say R.m }"#, "r\n"),
		PrintedCase(#"class C { BEGIN { say C.^name } }; say 1"#, "C\n1\n"),
		PrintedCase(#"class C { method m { "m" } }; constant X = C.m; say X"#, "m\n"),
	]

	@Test("types declared there, a class named in its own body and in a constant", arguments: BeginTypeProgramTests.cases)
	func made(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"role R { }; BEGIN { say R.^name }"#, "X::NYI", nil)
	]

	@Test("a role of the unit used there is refused", arguments: BeginTypeProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
