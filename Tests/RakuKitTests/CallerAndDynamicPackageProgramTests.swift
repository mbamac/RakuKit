// `CALLER::`, `CALLERS::` and `DYNAMIC::`: who the caller is, the need for
// `is dynamic`, assignment and binding.
//
// Expected values come from running the language; where it is inconsistent
// they follow its test suite and its documentation.

import Testing

@Suite("Programs: CALLER::")
struct CallerPseudoPackageProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f { $CALLER::a }; my $a is dynamic = 7; say f()"#, "7\n"),
		PrintedCase(#"sub f { CALLER::<$a> }; my $a is dynamic = 7; say f()"#, "7\n"),
		PrintedCase(#"sub f { $CALLER::nosuch.raku }; say f()"#, "Nil\n"),
		// Asking whether it exists needs no `is dynamic`.
		PrintedCase(#"sub f { CALLER::<$x>:exists }; my $x = 1; say f(), ' ', (sub { CALLER::<$nosuch>:exists })()"#, "True False\n"),
		PrintedCase(#"sub f { ~CALLER::<$/> }; 'abc' ~~ /b/; say f()"#, "b\n"),
		PrintedCase(#"sub f { CALLER::<$*bar> }; my $*bar = 2; say f()"#, "2\n"),
		// An alias of a dynamic variable is dynamic.
		PrintedCase(#"sub f { $CALLER::y }; my $x is dynamic = 1; my $y := $x; say f()"#, "1\n"),
		PrintedCase(#"sub f { CALLER::<$a>.VAR.dynamic }; my $a is dynamic = 1; say f()"#, "True\n"),
		// A block that runs in place: the block around it.
		PrintedCase(#"my $a is dynamic = 3; if True { say $CALLER::a }"#, "3\n"),
		PrintedCase(#"my $a is dynamic = 3; for 1 { say $CALLER::a }"#, "3\n"),
		// The call site and the blocks around it that run in place.
		PrintedCase(#"sub f { $CALLER::a }; my $a is dynamic = 1; for 1 { say f() }"#, "1\n"),
		PrintedCase(#"sub f { $CALLER::a }; my $a is dynamic = 1; if True { say f() }"#, "1\n"),
		PrintedCase(#"sub f { $CALLER::a }; my $a is dynamic = 1; say "{ f() }""#, "1\n"),
		// Kinds of callers.
		PrintedCase(#"class C { method m { $CALLER::a } }; sub g { my $a is dynamic = 2; C.m }; say g()"#, "2\n"),
		PrintedCase(#"multi f(Int $n) { $CALLER::a }; sub g { my $a is dynamic = 2; f(1) }; say g()"#, "2\n"),
		PrintedCase(#"sub f { $CALLER::a }; my &h = &f; sub g { my $a is dynamic = 2; h() }; say g()"#, "2\n"),
		PrintedCase(#"sub f { $CALLER::a }; sub g { my $a is dynamic = 2; &f() ~ &f.() }; say g()"#, "22\n"),
		PrintedCase(#"sub infix:<foo>($l, $r) { $CALLER::a }; sub g { my $a is dynamic = 4; 1 foo 2 }; say g()"#, "4\n"),
		PrintedCase(#"sub f { $CALLER::CALLER::a }; sub g { f() }; my $a is dynamic = 8; say g()"#, "8\n"),
		PrintedCase(#"sub f { if True { say $CALLER::a.raku; say $CALLER::CALLER::a } }; my $a is dynamic = 5; f()"#, "Nil\n5\n"),
		// A closure stops the search; a function of the library has no names.
		PrintedCase(#"sub f { $CALLER::a.raku }; my $a is dynamic = 1; say (1,).map({ f() })"#, "(Nil)\n"),
		PrintedCase(#"sub f($v) { $CALLER::a.raku }; sub g { my $a is dynamic = 1; (1,).map(&f) }; say g()"#, "(Nil)\n"),
		PrintedCase(#"sub f { $CALLER::a.raku }; my $a is dynamic = 1; say EVAL 'f()'"#, "Nil\n"),
		PrintedCase(#"my $a is dynamic = 1; say EVAL q[$CALLER::CALLER::a]"#, "1\n"),
		// A default of a parameter looks at the caller of the routine.
		PrintedCase(#"my $a is dynamic = 3; sub f($p = $CALLER::a) { $p }; say f()"#, "3\n"),
		// Nobody calls the main program.
		PrintedCase(#"say $CALLER::nosuch.raku"#, "Nil\n"),
		PrintedCase(#"sub f { $CALLER::CALLER::CALLER::CALLER::x.raku }; say f()"#, "Nil\n"),
	]

	@Test("the variables of the caller", arguments: CallerPseudoPackageProgramTests.cases)
	func caller(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let notDynamicCases: [RaisedCase] = [
		RaisedCase(#"sub f { $CALLER::x }; my $x = 1; f()"#, "X::Caller::NotDynamic", "Cannot access '$x' through CALLER, because it is not declared as dynamic"),
		RaisedCase(#"my $x = 1; { say $CALLER::x }"#, "X::Caller::NotDynamic", "Cannot access '$x' through CALLER, because it is not declared as dynamic"),
		RaisedCase(#"sub f { $CALLER::x = 5 }; my $x = 1; f()"#, "X::Caller::NotDynamic", "Cannot access '$x' through CALLER, because it is not declared as dynamic"),
		RaisedCase(#"sub f { my $n = 9; $CALLER::x := $n }; my $x = 1; f()"#, "X::Caller::NotDynamic", "Cannot access '$x' through CALLER, because it is not declared as dynamic"),
		RaisedCase(#"sub f { CALLER::<$x>:p }; my $x = 1; say f()"#, "X::Caller::NotDynamic", "Cannot access '$x' through CALLER, because it is not declared as dynamic"),
		RaisedCase(#"sub f { $CALLER::_ }; $_ = 1; f()"#, "X::Caller::NotDynamic", "Cannot access '$_' through CALLER, because it is not declared as dynamic"),
		RaisedCase(#"sub f { $CALLER::_ }; for 1 { f() }"#, "X::Caller::NotDynamic", nil),
		RaisedCase(#"sub f { $CALLER::p }; sub g($p is copy) { f() }; g(1)"#, "X::Caller::NotDynamic", nil),
		RaisedCase(#"sub f { $CALLER::s }; state $s = 1; f()"#, "X::Caller::NotDynamic", nil),
		RaisedCase(#"sub f { CALLER::<K> }; constant K = 1; f()"#, "X::Caller::NotDynamic", nil),
	]

	@Test("a variable that is not dynamic is refused", arguments: CallerPseudoPackageProgramTests.notDynamicCases)
	func notDynamic(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let writeCases: [PrintedCase] = [
		PrintedCase(#"sub f { $CALLER::x = 5 }; my $x is dynamic = 1; f(); say $x"#, "5\n"),
		PrintedCase(#"sub f { $CALLER::x++; $CALLER::x += 10 }; my $x is dynamic = 1; f(); say $x"#, "12\n"),
		PrintedCase(#"sub f { my $n = 9; $CALLER::x := $n }; my $x is dynamic = 1; f(); say $x"#, "9\n"),
	]

	@Test("assigning and binding through CALLER", arguments: CallerPseudoPackageProgramTests.writeCases)
	func write(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let writeErrorCases: [RaisedCase] = [
		RaisedCase(#"sub f { $CALLER::x = 'a' }; my Int $x is dynamic = 1; f()"#, "X::TypeCheck::Assignment", nil),
	]

	@Test("assignment through CALLER checks the type", arguments: CallerPseudoPackageProgramTests.writeErrorCases)
	func writeType(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: CALLERS::")
struct CallersPseudoPackageProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f { $CALLERS::x.raku }; my $x = 1; say f()"#, "Nil\n"),
		PrintedCase(#"sub f { $CALLERS::x }; sub g { f() }; sub h { my $x is dynamic = 5; g() }; say h()"#, "5\n"),
		// A variable that is not dynamic is passed over.
		PrintedCase(#"sub f { $CALLERS::x }; sub m { my $x is dynamic = 5; my sub n { my $x = 6; f() }; n() }; say m()"#, "5\n"),
		PrintedCase(#"sub f { $CALLERS::nosuch.raku }; say f()"#, "Nil\n"),
		PrintedCase(#"sub f { CALLERS::<$*v> }; my $*v = 3; say f()"#, "3\n"),
		PrintedCase(#"sub f { my $n = 9; $CALLERS::x := $n }; sub g { f() }; my $x is dynamic = 1; g(); say $x"#, "9\n"),
	]

	@Test("the variables of all the callers", arguments: CallersPseudoPackageProgramTests.cases)
	func callers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: DYNAMIC::")
struct DynamicPseudoPackageProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $a is dynamic = 1; say $DYNAMIC::a"#, "1\n"),
		PrintedCase(#"sub f { $DYNAMIC::a }; sub g { f() }; my $a is dynamic = 2; say g()"#, "2\n"),
		PrintedCase(#"my $a is dynamic = 1; { say $DYNAMIC::a }"#, "1\n"),
		// The scopes around the text are not searched, only the callers.
		PrintedCase(#"sub mk { my $a is dynamic = 1; return sub { $DYNAMIC::a.raku } }; say mk()()"#, "Nil\n"),
		PrintedCase(#"sub f { $DYNAMIC::x.raku }; my $x = 1; say f()"#, "Nil\n"),
		// `$x` and `$*x` are two names.
		PrintedCase(#"my $*x = 1; say $DYNAMIC::x.raku"#, "Nil\n"),
		PrintedCase(#"my $y is dynamic = 1; say DYNAMIC::<$*y>.defined"#, "False\n"),
		PrintedCase(#"sub f { $*DYNAMIC::x80 }; my $*x80 = 3; say f()"#, "3\n"),
		PrintedCase(#"$GLOBAL::g1 = 4; say $*DYNAMIC::g1"#, "4\n"),
		PrintedCase(#"$PROCESS::p1 = 5; say $*DYNAMIC::p1"#, "5\n"),
		PrintedCase(#"say $*DYNAMIC::nosuch.defined"#, "False\n"),
		PrintedCase(#"my $*x80 = 1; my $y = 2; $*DYNAMIC::x80 := $y; $y = 3; say $*x80"#, "3\n"),
		PrintedCase(#"my $*x80 = 1; my $z = 4; ::('DYNAMIC')::('$*x80') := $z; say $*x80"#, "4\n"),
	]

	@Test("the dynamic names", arguments: DynamicPseudoPackageProgramTests.cases)
	func dynamic(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
