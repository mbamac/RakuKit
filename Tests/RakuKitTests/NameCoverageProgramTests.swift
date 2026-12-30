// Behaviour of names that the other files leave out: nested package names,
// `CALLER::` from `EVAL`, `our` routines called before their surroundings ran,
// binding by computed names, constants of blocks, `COMPILING::` and the
// operators on a name looked up through `MY::`.
//
// Expected values come from running the language; where it does not do what
// its test suite asks for, the test suite decides.

import Testing

@Suite("Programs: nested packages, EVAL and our routines")
struct NameCoverageProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"module P { our package A::B { our $v = 4; our sub f { $?PACKAGE.^name } }; our sub g { A::B::f() ~ $A::B::v } }; say P::g()"#, "P::A::B4\n"),
		PrintedCase(#"my $a is dynamic = 1; say EVAL(q[$CALLER::a]).raku"#, "Nil\n"),
		PrintedCase(#"my $a is dynamic = 1; say EVAL q[$CALLER::CALLER::a]"#, "1\n"),
		PrintedCase(#"sub f { EVAL q[$CALLER::CALLER::a] }; my $a is dynamic = 1; say f().raku"#, "Nil\n"),
		// An `our` routine is there before the routine around it has run.
		PrintedCase(#"my $x = 5; sub f { our sub i { $x } }; say &OUR::i()"#, "5\n"),
		PrintedCase(#"sub f { state $s = 7; our sub i { $s } }; say &OUR::i().raku"#, "Any\n"),
		PrintedCase(#"sub f { our sub i { END { say 'end' }; 3 } }; say &OUR::i()"#, "3\nend\n"),
		PrintedCase(#"try die 'x'; say EVAL(q[$!]).message"#, "x\n"),
		PrintedCase(#"try die 'y'; say $::('!').message"#, "y\n"),
		PrintedCase(#"{ our constant @l = 1, 2 }; say ::('@l'); say @OUR::l"#, "(1 2)\n(1 2)\n"),
		PrintedCase(#"{ our constant %h = a => 1 }; say ::('%h'); say %OUR::h"#, "a => 1\na => 1\n"),
		PrintedCase(#"{ my constant @m = 1, 2 }; say ::('@m').defined"#, "False\n"),
		PrintedCase(#"constant $foo = 8224; constant $bar = COMPILING::<$foo>; say $bar"#, "8224\n"),
		PrintedCase(#"constant @foo = [1, 2, 8224]; constant $bar = COMPILING::<@foo>[2]; say $bar"#, "8224\n"),
		PrintedCase(#"constant $foo = 8224; constant $bar = try COMPILING::<$foo>; say $bar"#, "8224\n"),
		PrintedCase(#"constant @foo = [1, 2, 8224]; constant $bar = try COMPILING::<@foo>[2]; say $bar"#, "8224\n"),
		PrintedCase(#"class C { has %.a{Str:D} is rw is default(42) }; my $c = C.new; $c.a<x>++; say $c.a<x>; $c.a<x> = Nil; say $c.a<x>; $c.a<y> = 1; $c.a<y>:delete; say $c.a<y>"#, "43\n42\n42\n"),
	]

	@Test("what the program prints", arguments: NameCoverageProgramTests.cases)
	func printed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"module P { our package A::B { our sub f { } } }; A::B::f()"#, "X::AdHoc", nil),
		RaisedCase(#"my ($a) := \(3); $a++"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"my ($a) := \(3); --$a"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"my ($a) := \(3); $a = 4"#, "X::AdHoc", nil),
		RaisedCase(#"module M { }; EVAL 'module M { }'"#, "X::Redeclaration", nil),
		RaisedCase(#"EVAL q[::Nope]"#, "X::NoSuchSymbol+{X::Comp}", nil),
	]

	@Test("what the program refuses", arguments: NameCoverageProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// Only that it fails: the class of the error is not settled.
	static let failingCases: [String] = [
		#"role P[::U] { }; EVAL 'class C does P[::T] { }'"#,
	]

	@Test("a role argument that names nothing is refused", arguments: NameCoverageProgramTests.failingCases)
	func failing(_ source: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error != nil, "\(source.debugDescription)")
	}
}

@Suite("Programs: binding by a computed name and through MY")
struct ComputedBindingCoverageProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f { state $s = 1; my $y = 2; $::('s') := $y; $y = 3; $s }; say f()"#, "3\n"),
		PrintedCase(#"my ($a, $b) = 1, 2; my $y = 9; $::('b') := $y; $y = 8; say "$a $b""#, "1 8\n"),
		PrintedCase(#"sub f($p is copy) { my $y = 5; $::('p') := $y; $y = 6; $p }; say f(1)"#, "6\n"),
		PrintedCase(#"my &f = { 1 }; my &g = { 2 }; my $n = '&g'; ::($n) := &f; say g()"#, "1\n"),
		PrintedCase(#"my $*k = 1; my $f = 5; MY::<$*k> := $f; $f = 6; say $*k"#, "6\n"),
		PrintedCase(#"sub mk { my $*x = 2; return { OUTER::<$*x> } }; say mk()()"#, "2\n"),
		PrintedCase(#"my $x = 1; my $k = '$x'; say MY::{$k}:p; say MY::{$k}:kv"#, "$x => 1\n($x 1)\n"),
	]

	@Test("the variable is replaced or listed", arguments: ComputedBindingCoverageProgramTests.cases)
	func bound(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let operatorCases: [PrintedCase] = [
		PrintedCase(#"my $x = 1; MY::<$x> = 2; say $x"#, "2\n"),
		PrintedCase(#"my $x = 1; MY::<$x> += 3; say $x"#, "4\n"),
		PrintedCase(#"my $x = 1; MY::<$x>++; say $x"#, "2\n"),
		PrintedCase(#"my $x = 1; MY::<$x> .= succ; say $x"#, "2\n"),
		PrintedCase(#"my @a; MY::<@a> = 1, 2; say @a"#, "[1 2]\n"),
	]

	@Test("operators on a name behind MY", arguments: ComputedBindingCoverageProgramTests.operatorCases)
	func operators(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
