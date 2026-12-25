// `BUILD` and `TWEAK` as whole programs: their parameters, also native ones,
// what a value they return means, `fail` and exceptions, `method` and `multi`
// forms, and submethods coming from roles.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: BUILD and TWEAK")
struct BuildTweakProgramTests {
	static let parameterCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x; has @.a; has %.h; submethod BUILD(:$!x, :@!a, :%!h) { } }; say A.new(:x(1), :a(1,2), :h{:k(1)}).raku"#, "A.new(x => 1, a => [1, 2], h => {:k(1)})\n"),
		PrintedCase(#"class A { has $.x; submethod BUILD(:y($!x)) { } }; say A.new(:y(1)).x, ' ', A.new(:x(1)).x.raku"#, "1 Any\n"),
		PrintedCase(#"class A { has $.x; method m($!x) { self } }; say A.new.m(5).x"#, "5\n"),
		PrintedCase(#"class A { has $.x; has $.y; submethod BUILD(:$!x = 5, :$!y = $!x + 1) { } }; say A.new.x, A.new.y, A.new(:x(1)).y"#, "562\n"),
		PrintedCase(#"class A { has &.f; submethod BUILD(:&!f) { } }; say A.new(:f({ 7 })).f.()"#, "7\n"),
		PrintedCase(#"class A { has %.h; submethod BUILD(:%!h) { } }; my %z = :1a; my $o = A.new(:h(%z)); %z<b> = 2; say $o.h.raku"#, "{:a(1)}\n"),
		PrintedCase(#"class A { has $.a is rw; submethod BUILD(:$!a) { } }; my $z = 1; my $o = A.new(:a($z)); $o.a = 4; say $o.a, $z"#, "41\n"),
		// Every named argument of `new` reaches BUILD, also unknown ones.
		PrintedCase(#"class A { has $.x; has $.y; submethod BUILD(*%r) { $!y = %r.keys.sort.join(',') } }; class B is A { has $.q }; say B.new(:x(1), :z(2), :q(3)).y"#, "q,x,z\n"),
		PrintedCase(#"class A { submethod BUILD() { print %_.raku } }; A.new(:x(1))"#, "{:x(1)}"),
		PrintedCase(#"class A { has $.x = 9; submethod TWEAK(:$x) { say $x.raku, ' ', $!x } }; A.new(:x(1)); A.new"#, "1 1\nAny 9\n"),
		PrintedCase(#"class A { has $.x = 9; submethod TWEAK(:$!x) { } }; say A.new(:x(1)).x, ' ', A.new.x.raku"#, "1 Any\n"),
		PrintedCase(#"class A { has $.x = 9; submethod TWEAK(:$!x = 3) { } }; say A.new(:x(1)).x, A.new.x"#, "13\n"),
		PrintedCase(#"class A { has Int $.x; submethod BUILD(:$!x) { } }; say A.new(:x(3)).x"#, "3\n"),
	]

	@Test("parameters that write attributes", arguments: BuildTweakProgramTests.parameterCases)
	func parameters(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nativeCases: [PrintedCase] = [
		PrintedCase(#"class A { has int $.x; has num $.n; has str $.s; submethod BUILD(:$!x, :$!n, :$!s) { } }; my $a = A.new(:x(1), :n(2e0), :s<a>); say $a.x, ' ', $a.n, ' ', $a.s"#, "1 2 a\n"),
		PrintedCase(#"class A { has int $.x; submethod BUILD(int :$!x = 4) { } }; say A.new(:x(1)).x, A.new.x"#, "14\n"),
		PrintedCase(#"class A { has uint8 $.x; submethod BUILD(:$!x) { } }; say A.new(:x(300)).x, ' ', A.new(:x(-1)).x"#, "44 255\n"),
		PrintedCase(#"class A { has uint8 $.x; submethod BUILD(uint8 :$!x) { } }; say A.new(:x(300)).x"#, "44\n"),
		PrintedCase(#"class A { has num32 $.a; submethod BUILD(num32 :$!a) { } }; say A.new(:a(1.5e0)).a"#, "1.5\n"),
		PrintedCase(#"class A { has int $.i; submethod BUILD(:$i = 3) { $!i = $i } }; say A.new.i, A.new(:i(0)).i"#, "30\n"),
		PrintedCase(#"class A { has str $.s = "a"; submethod BUILD(:$s) { $!s = $s if $s } }; say A.new.s, A.new(:s<b>).s"#, "ab\n"),
		PrintedCase(#"class A { has int $.i; submethod TWEAK(:$!i) { } }; say A.new(:i(8)).i"#, "8\n"),
		PrintedCase(#"role R { has int $.i; submethod BUILD(:$!i) { } }; class A does R { }; say A.new(:i(6)).i"#, "6\n"),
	]

	@Test("native attributes written by parameters", arguments: BuildTweakProgramTests.nativeCases)
	func natives(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let parameterFailureCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { has $.x; submethod BUILD(:$.x) { } }"#, "X::Syntax::VirtualCall", "Virtual method call $.x may not be used on partially constructed object (maybe you mean $!x for direct attribute access here?)"),
		RaisedCase(#"class A { has $.x; submethod BUILD(:$!x!) { } }; A.new"#, "X::AdHoc", "Required named parameter 'x' not passed"),
		RaisedCase(#"class A { has Int $.x; submethod BUILD(:$!x) { } }; A.new(:x("a"))"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!x; expected Int but got Str (\"a\")"),
		RaisedCase(#"class A { has Int $.x; submethod BUILD(:$!x) { } }; A.new"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!x; expected Int but got Any (Any)"),
		RaisedCase(#"class A { has Int $.x; submethod BUILD(Str :$!x) { } }; A.new(:x(3))"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$!x'; expected Str but got Int (3)"),
		RaisedCase(#"class A { has $.x; submethod BUILD(Int :$x) { $!x = $x } }; A.new(:x("a"))"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int but got Str (\"a\")"),
		RaisedCase(#"class A { has @.a; submethod BUILD(:@!a) { } }; A.new(:a(5))"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '@!a'; expected Positional but got Int (5)"),
		RaisedCase(#"class A { has int $.x; submethod BUILD(:$!x) { } }; A.new"#, "X::AdHoc", "Cannot unbox a type object (Any) to int."),
		RaisedCase(#"class A { has int $.x; submethod BUILD(:$!x) { } }; A.new(:x("a"))"#, "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Str"),
		RaisedCase(#"class A { submethod BUILD($x) { } }; A.new"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		RaisedCase(#"class A { submethod BUILD(--> Int) { "a" } }; A.new"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int but got Str (\"a\")"),
	]

	@Test("arguments that do not fit the parameters", arguments: BuildTweakProgramTests.parameterFailureCases)
	func parameterFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let returnCases: [PrintedCase] = [
		PrintedCase(#"class A { submethod BUILD { return 42 } }; say A.new.raku"#, "A.new\n"),
		PrintedCase(#"class A { submethod BUILD { return Nil } }; say A.new.raku"#, "A.new\n"),
		PrintedCase(#"class A { submethod BUILD { return Int }; submethod TWEAK { return self.CREATE } }; say A.new.raku"#, "A.new\n"),
		// A Failure ends the construction and is what `new` returns.
		PrintedCase(#"class A { submethod BUILD { fail "noway" } }; my $r = A.new; say $r.^name, ' ', $r.defined, ' ', $r.exception.message"#, "Failure False noway\n"),
		PrintedCase(#"class A { submethod TWEAK { fail "noway" } }; my $r = A.new; say $r.^name, ' ', $r.defined"#, "Failure False\n"),
		PrintedCase(#"class A { submethod BUILD { fail "noway" }; submethod TWEAK { say 'TWEAK' } }; class B is A { submethod BUILD { say 'B' } }; my $r = B.new; say $r.defined"#, "False\n"),
		PrintedCase(#"class A { submethod BUILD { Failure.new("ret") } }; my $r = A.new; say $r.defined, ' ', $r.exception.message"#, "False ret\n"),
		PrintedCase(#"class A { submethod BUILD { fail "noway" } }; my $r = A.bless; say $r.^name, ' ', $r.defined"#, "Failure False\n"),
		PrintedCase(#"class A { method new { fail "n" } }; my $r = A.new; say $r.defined"#, "False\n"),
		PrintedCase(#"class A { has $.x = Failure.new("dflt") }; my $o = A.new; say $o.defined"#, "True\n"),
		PrintedCase(#"class A { has $.x = fail "dflt" }; say A.new.^name"#, "A\n"),
		PrintedCase(#"class A { submethod BUILD { X::AdHoc.new(:payload<x>) } }; say A.new.raku"#, "A.new\n"),
	]

	@Test("what BUILD and TWEAK return", arguments: BuildTweakProgramTests.returnCases)
	func returned(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let dieCases: [RaisedCase] = [
		RaisedCase(#"class A { submethod BUILD { die "bang" }; submethod TWEAK { say 'TWEAK' } }; class B is A { submethod BUILD { say 'B' } }; B.new"#, "X::AdHoc", "bang"),
		RaisedCase(#"class A { submethod TWEAK { die "bang" } }; A.new"#, "X::AdHoc", "bang"),
		RaisedCase(#"class A { submethod BUILD { Failure.new("sunk"); 1 } }; A.new"#, "X::AdHoc", "sunk"),
		RaisedCase(#"class A { submethod BUILD { fail "noway" } }; my A $r = A.new"#, "X::TypeCheck::Assignment", nil),
	]

	@Test("an exception leaves new unchanged", arguments: BuildTweakProgramTests.dieCases)
	func exception(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let methodCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x; method BUILD(:$x) { say 'A.BUILD ', self.^name; $!x = $x } }; say A.new(:x(1)).x"#, "A.BUILD A\n1\n"),
		// A method is inherited, so the plan calls it once for every class.
		PrintedCase(#"class A { has $.x; method BUILD(:$x) { say 'A.BUILD ', self.^name; $!x = $x } }; class B is A { has $.y = 3 }; my $b = B.new(:x(1), :y(2)); say $b.x, $b.y"#, "A.BUILD B\nA.BUILD B\n13\n"),
		PrintedCase(#"class A { method TWEAK { say 'A ', self.^name } }; class B is A { }; class C is B { method TWEAK { say 'C' } }; B.new; C.new"#, "A B\nA B\nA C\nA C\nC\n"),
		PrintedCase(#"class A { method TWEAK { say 'A ', self.^name } }; class B is A { method TWEAK { say 'B'; callsame } }; B.new"#, "A B\nB\nA B\n"),
		PrintedCase(#"class A { submethod TWEAK { say 'A ', self.^name } }; class B is A { submethod TWEAK { say 'B'; nextsame } }; B.new"#, "A B\nB\n"),
	]

	@Test("BUILD and TWEAK as methods", arguments: BuildTweakProgramTests.methodCases)
	func methods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let multiCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x; multi submethod BUILD(Int :$x!) { say 'Int'; $!x = $x }; multi submethod BUILD(Str :$x!) { say 'Str'; $!x = $x }; multi submethod BUILD { say 'none' } }; A.new(:x(1)); A.new(:x<a>); A.new; A.new(:x(1.5))"#, "Int\nStr\nnone\nnone\n"),
		// Several candidates fit: the first one declared.
		PrintedCase(#"class A { multi submethod BUILD(:$y!) { say 'y' }; multi submethod BUILD(:$x!) { say 'x' } }; A.new(:x(1)); A.new(:x(1), :y(1))"#, "x\ny\n"),
		PrintedCase(#"class A { proto submethod BUILD(|) { say 'proto'; {*} }; multi submethod BUILD { say 'a' } }; class B is A { multi submethod BUILD { say 'b' } }; B.new"#, "proto\na\nb\n"),
	]

	@Test("multi submethods", arguments: BuildTweakProgramTests.multiCases)
	func multi(_ testCase: PrintedCase) {
		withKnownIssue("multi and proto submethods are not supported") {
			try expectListProgram(testCase)
		}
	}

	static let noCandidateCases: [RaisedCase] = [
		RaisedCase(#"class A { multi submethod BUILD(Int :$x!) { } }; A.new"#, "X::Multi::NoMatch", nil)
	]

	@Test("no candidate of a multi submethod", arguments: BuildTweakProgramTests.noCandidateCases)
	func noCandidate(_ testCase: RaisedCase) {
		withKnownIssue("multi submethods are not supported") {
			try expectRaised(testCase)
		}
	}

	static let multiFailureCases: [RaisedCase] = [
		RaisedCase(#"role R1 { submethod TWEAK { } }; role R2 { submethod TWEAK { } }; class A does R1 does R2 { }"#, "X::Role::Unresolved::Method", "Method 'TWEAK' must be resolved by class A because it exists in multiple roles (R2, R1)"),
		RaisedCase(#"role R1 { method TWEAK { } }; role R2 { method TWEAK { } }; class A does R1 does R2 { }"#, "X::Role::Unresolved::Method", "Method 'TWEAK' must be resolved by class A because it exists in multiple roles (R2, R1)"),
	]

	@Test("two roles with one submethod", arguments: BuildTweakProgramTests.multiFailureCases)
	func multiFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let roleCases: [PrintedCase] = [
		PrintedCase(#"role R { has $.r; submethod BUILD(:$!r) { say 'R.BUILD' } }; class A does R { }; say A.new(:r(1)).r"#, "R.BUILD\n1\n"),
		// The submethod of the class hides the one of the role.
		PrintedCase(#"role R { has $.r; submethod BUILD(:$!r) { say 'R.BUILD' } }; class A does R { submethod BUILD { say 'A.BUILD' } }; say A.new(:r(1)).r.raku"#, "A.BUILD\nAny\n"),
		PrintedCase(#"role R { has $.r; method BUILD(:$!r) { say 'R.BUILD' } }; class A does R { has $.a }; my $o = A.new(:r(1), :a(2)); say $o.r, ' ', $o.a.raku"#, "R.BUILD\n1 Any\n"),
		PrintedCase(#"role R { submethod TWEAK { say 'R.TWEAK' } }; class A does R { submethod TWEAK { say 'A.TWEAK' } }; A.new"#, "A.TWEAK\n"),
		PrintedCase(#"role R { submethod TWEAK { say 'R.TWEAK' } }; class A does R { }; A.new"#, "R.TWEAK\n"),
		PrintedCase(#"role R1 { submethod TWEAK { say 'R1' } }; role R2 { submethod TWEAK { say 'R2' } }; class A does R1 does R2 { submethod TWEAK { say 'A' } }; A.new"#, "A\n"),
		PrintedCase(#"role R1 { method TWEAK { say 'R1' } }; role R2 { method TWEAK { say 'R2' } }; class A does R1 does R2 { method TWEAK { self.R1::TWEAK; self.R2::TWEAK; say 'A' } }; A.new"#, "R1\nR2\nA\n"),
		PrintedCase(#"role R1 { method TWEAK { say 'R1' } }; role R2 does R1 { method TWEAK { say 'R2' } }; class A does R2 { }; A.new"#, "R2\n"),
		PrintedCase(#"role R { has $.r = 5; submethod TWEAK { say self.^name, ' ', $!r } }; class A does R { }; class B is A { }; R.new; B.new"#, "R 5\nB 5\n"),
		// A mixed in role runs its submethods too, with the value in place.
		PrintedCase(#"role R { has $.r = 5; submethod TWEAK { say 'T ', $!r } }; my $b = 5 but R; say $b.r"#, "T 5\n5\n"),
	]

	@Test("BUILD and TWEAK of roles", arguments: BuildTweakProgramTests.roleCases)
	func roles(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let mixedValueCases: [PrintedCase] = [
		PrintedCase(#"role R { has $.r = 5; submethod TWEAK { say 'T ', $!r } }; my $a = 5 but R(7); say $a.r"#, "T 7\n7\n")
	]

	@Test("TWEAK of a role mixed in with a value", arguments: BuildTweakProgramTests.mixedValueCases)
	func mixedValue(_ testCase: PrintedCase) {
		withKnownIssue("TWEAK of a mixed in role runs before the value given to the role is in place") {
			try expectListProgram(testCase)
		}
	}
}
