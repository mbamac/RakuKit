// `FALLBACK`: when it is called, what it is given and what it gives back, how
// it is inherited and chosen, how it stands beside delegation, and `CALL-ME`
// mixed into a routine.
//
// Expected values come from running the language.

import Foundation
import RakuKit
import Testing

@Suite("Programs: FALLBACK takes the names no method has")
struct FallbackMethodProgramTests {
	static let argumentCases: [PrintedCase] = [
		PrintedCase(#"class A { method FALLBACK(|c) { c.raku } }; say A.foo; say A.foo(1, "b"); say A.foo(1, :x(2)); say A.new.foo(3)"#, "\\(\"foo\")\n\\(\"foo\", 1, \"b\")\n\\(\"foo\", 1, :x(2))\n\\(\"foo\", 3)\n"),
		PrintedCase(#"class A { method FALLBACK(|c) { c.raku } }; say (A.foo: 1, :y)"#, "\\(\"foo\", 1, :y)\n"),
		PrintedCase(#"class A { method FALLBACK($name, |c) { "$name {c.raku} {self.raku}" } }; say A.foo; say A.new.bar(1, :x)"#, "foo \\() A\nbar \\(1, :x) A.new\n"),
		// The name is a Str; a named argument nobody asks for is dropped.
		PrintedCase(#"class A { method FALLBACK($name) { $name.^name ~ " $name" } }; say A.foo; say A.foo(:x)"#, "Str foo\nStr foo\n"),
		PrintedCase(#"class A { method FALLBACK($name, *@a, *%h) { "$name {@a.raku} {%h.raku}" } }; say A.foo; say A.foo(1, 2, :z(3)); say A.foo((1, 2), 3)"#, "foo [] {}\nfoo [1, 2] {:z(3)}\nfoo [1, 2, 3] {}\n"),
		// The containers of the arguments reach the method.
		PrintedCase(#"class A { method FALLBACK($name, $x is rw) { $x = 9 } }; my $v = 1; A.foo($v); say $v"#, "9\n"),
		PrintedCase(#"class A { method FALLBACK($name, $x is raw) { $x.VAR.^name } }; my $v = 1; say A.foo($v); say A.foo(1)"#, "Scalar\nInt\n"),
		PrintedCase(#"class A { method FALLBACK($name, $x is copy) { $x++; $x } }; say A.foo(1)"#, "2\n"),
		PrintedCase(#"class A { method FALLBACK($name) { $name } }; say A.a-b'c; say A.été"#, "a-b'c\nété\n"),
		PrintedCase(#"class A { method FALLBACK($name, :$x) { "x={$x.raku}" } }; say A.foo(:x(5)); say A.foo(:y(5))"#, "x=5\nx=Any\n"),
		PrintedCase(#"class A { method FALLBACK($name) { %_.raku } }; say A.foo(:x(5))"#, "{:x(5)}\n"),
		PrintedCase(#"class A { method FALLBACK($n) { "F $n" } }; say A.FALLBACK("q")"#, "F q\n"),
	]

	@Test("FALLBACK gets the name and then the arguments of the call", arguments: FallbackMethodProgramTests.argumentCases)
	func arguments(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// The invocant and the name count among the arguments.
	static let bindingCases: [RaisedCase] = [
		RaisedCase(#"class A { method FALLBACK($n) { } }; A.foo(1)"#, "X::AdHoc", "Too many positionals passed; expected 2 arguments but got 3"),
		RaisedCase(#"class A { method FALLBACK { "none" } }; A.foo"#, "X::AdHoc", "Too many positionals passed; expected 1 argument but got 2"),
		RaisedCase(#"class A { method FALLBACK(Int $name) { } }; A.foo"#, "X::TypeCheck::Binding::Parameter", #"Type check failed in binding to parameter '$name'; expected Int but got Str ("foo")"#),
		RaisedCase(#"class A { method FALLBACK($name, Int $x) { } }; A.foo("a")"#, "X::TypeCheck::Binding::Parameter", #"Type check failed in binding to parameter '$x'; expected Int but got Str ("a")"#),
		RaisedCase(#"class A { method FALLBACK($name, Int $x) { } }; A.foo"#, "X::AdHoc", "Too few positionals passed; expected 3 arguments but got 2"),
		RaisedCase(#"class A { method FALLBACK($n) { } }; A.FALLBACK"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		RaisedCase(#"class A { method FALLBACK(A:D: $n) { "D $n" } }; A.x"#, "X::Parameter::InvalidConcreteness", "Invocant of method 'FALLBACK' must be an object instance of type 'A',\nnot a type object of type 'A'. Did you forget a '.new'?"),
	]

	@Test("FALLBACK binds its parameters like any method", arguments: FallbackMethodProgramTests.bindingCases)
	func binding(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let resultCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.v is rw = 1; method FALLBACK($name) is rw { $!v } }; my $a = A.new; $a.foo = 5; say $a.v"#, "5\n"),
		PrintedCase(#"class A { has $.v = 1; method FALLBACK($name) { return-rw $!v } }; my $a = A.new; $a.foo = 5; say $a.v"#, "5\n"),
		PrintedCase(#"class A { method FALLBACK($name) { fail "no $name" } }; my $f = A.foo; say $f.defined, " ", $f.exception.message"#, "False no foo\n"),
		PrintedCase(#"class A { method FALLBACK($name) { Nil } }; say A.foo.raku"#, "Nil\n"),
		PrintedCase(#"class A { method FALLBACK($name) { (1, 2) } }; my @a = A.foo; say @a.raku"#, "[1, 2]\n"),
	]

	@Test("the result of FALLBACK is that of an ordinary method", arguments: FallbackMethodProgramTests.resultCases)
	func results(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let resultFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { has $.v = 1; method FALLBACK($name) { $!v } }; my $a = A.new; $a.foo = 5"#, "X::Assignment::RO", "Cannot modify an immutable Int (1)"),
		RaisedCase(#"class A { method FALLBACK($name --> Int) { "x" } }; A.foo"#, "X::TypeCheck::Return", #"Type check failed for return value; expected Int but got Str ("x")"#),
		RaisedCase(#"class A { method FALLBACK($name) { die "no $name" } }; A.foo"#, "X::AdHoc", "no foo"),
	]

	@Test("the errors of the result of FALLBACK", arguments: FallbackMethodProgramTests.resultFailureCases)
	func resultFailures(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let declarationCases: [PrintedCase] = [
		PrintedCase(#"class A { method FALLBACK($name) { "A $name" } }; class B is A { }; class C is A { method FALLBACK($name) { "C $name" } }; say B.x; say C.x; say B.new.x"#, "A x\nC x\nA x\n"),
		PrintedCase(#"role R { method FALLBACK($name) { "R $name" } }; class A does R { }; say A.x; say R.new.x; say R.x"#, "R x\nR x\nR x\n"),
		PrintedCase(#"role R { method FALLBACK($name) { "R $name" } }; my $a = 5 but R; say $a.x; say $a.abs"#, "R x\n5\n"),
		PrintedCase(#"role R { method FALLBACK($name) { "R $name" } }; class A { method FALLBACK($name) { "A $name" } }; say (A.new but R).x; say (A.new does R).x"#, "R x\nR x\n"),
		PrintedCase(#"role R { method FALLBACK($name) { "R $name" } }; class A does R { method FALLBACK($name) { "A $name" } }; say A.x"#, "A x\n"),
		// A submethod FALLBACK is used by the subclasses as well.
		PrintedCase(#"class A { submethod FALLBACK($name) { "A $name" } }; class B is A { }; say A.x; say B.x"#, "A x\nA x\n"),
		PrintedCase(#"class A { submethod FALLBACK($n) { "A $n" } }; class B is A { }; class C is B { submethod FALLBACK($n) { "C $n" } }; say B.x; say C.x"#, "A x\nC x\n"),
		PrintedCase(#"class A { method FALLBACK($n) { "F $n" } }; my $x = A.new; $x does role { method rr { 1 } }; say $x.rr; say $x.zz"#, "1\nF zz\n"),
		PrintedCase(#"class A { method FALLBACK($n, |c) { &?ROUTINE.name ~ " " ~ $n } }; say A.y"#, "FALLBACK y\n"),
	]

	@Test("FALLBACK is inherited, composed and mixed in", arguments: FallbackMethodProgramTests.declarationCases)
	func declarations(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let notCountedCases: [RaisedCase] = [
		RaisedCase(#"class A { method !FALLBACK($name) { } }; A.x"#, "X::Method::NotFound", "No such method 'x' for invocant of type 'A'"),
		RaisedCase(#"class A { our method FALLBACK($name) { } }; A.x"#, "X::Method::NotFound", "No such method 'x' for invocant of type 'A'"),
		RaisedCase(#"class A { }; A.^add_method("FALLBACK", method ($n) { "added $n" }); A.x"#, "X::Method::NotFound", "No such method 'x' for invocant of type 'A'"),
		RaisedCase(#"role R { method FALLBACK($n) { } }; role Q { method FALLBACK($n) { } }; class A does R does Q { }"#, "X::Role::Unresolved::Method", "Method 'FALLBACK' must be resolved by class A because it exists in multiple roles (Q, R)"),
	]

	@Test("what is not a FALLBACK of the class", arguments: FallbackMethodProgramTests.notCountedCases)
	func notCounted(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let redispatchCases: [PrintedCase] = [
		PrintedCase(#"class A { method FALLBACK($name) { "A $name" } }; class C is A { method FALLBACK($name) { "C $name " ~ callsame } }; say C.x"#, "C x A x\n"),
		PrintedCase(#"class A { method FALLBACK($name) { "A $name" } }; class C is A { method FALLBACK($name) { "C " ~ callwith("z") } }; say C.x"#, "C A z\n"),
		PrintedCase(#"class A { method FALLBACK($name) { "A $name" } }; class C is A { method FALLBACK($name) { nextsame } }; say C.x"#, "A x\n"),
		PrintedCase(#"class A { method FALLBACK($name) { "A " ~ callsame.raku } }; say A.x"#, "A Nil\n"),
		PrintedCase(#"role R { method FALLBACK($name) { "R " ~ callsame } }; class A { method FALLBACK($name) { "A $name" } }; say (A.new but R).x"#, "R A x\n"),
		PrintedCase(#"class A { method FALLBACK($n, |c) { samewith("again", |c) if $n eq "x"; "end $n" } }; say A.y"#, "end y\n"),
	]

	@Test("callsame and its relatives go on to the next FALLBACK", arguments: FallbackMethodProgramTests.redispatchCases)
	func redispatch(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let multiCases: [PrintedCase] = [
		PrintedCase(#"class A { multi method FALLBACK("a") { "is a" }; multi method FALLBACK($n) { "other $n" } }; say A.a; say A.b"#, "is a\nother b\n"),
		PrintedCase(#"class A { multi method FALLBACK($n, Int) { "Int" }; multi method FALLBACK($n, Str) { "Str" } }; say A.b(1); say A.b("s")"#, "Int\nStr\n"),
		PrintedCase(#"class A { multi method FALLBACK($n, Int $x) { "Int " ~ callsame }; multi method FALLBACK($n, $x) { "Any" } }; say A.b(1)"#, "Int Any\n"),
		PrintedCase(#"class A { multi method FALLBACK("a") { "A a" } }; class B is A { multi method FALLBACK("b") { "B b" } }; say B.a; say B.b"#, "A a\nB b\n"),
		PrintedCase(#"class A { multi method FALLBACK(A:U: $n) { "U $n" }; multi method FALLBACK(A:D: $n) { "D $n" } }; say A.x; say A.new.x"#, "U x\nD x\n"),
		PrintedCase(#"role R { multi method FALLBACK("a") { "R a" } }; class A does R { multi method FALLBACK("b") { "A b" } }; say A.a; say A.b"#, "R a\nA b\n"),
		PrintedCase(#"class A { proto method FALLBACK(|) { "p(" ~ {*} ~ ")" }; multi method FALLBACK($n) { $n } }; say A.zz"#, "p(zz)\n"),
		PrintedCase(#"class A { multi method FALLBACK($n, |c) { "m $n" }; multi method FALLBACK("x", $a) { "x1 " ~ $a ~ " " ~ callsame } }; say A.x(5); say A.x; say A.y(5)"#, "x1 5 m x\nm x\nm y\n"),
		PrintedCase(#"class A { multi method FALLBACK($n, Int) { } }; try A.b(1.5); say $!.^name; say $!.message.starts-with('Cannot resolve caller FALLBACK(A:U: Str:D, Rat:D); none of these signatures matches')"#, "X::Multi::NoMatch\nTrue\n"),
	]

	@Test("a multi FALLBACK chooses by all the arguments, the name first", arguments: FallbackMethodProgramTests.multiCases)
	func multi(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let noCandidateCases: [RaisedCase] = [
		RaisedCase(#"class A { multi method FALLBACK("a") { } }; A.b"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class A { multi method FALLBACK("a") { } }; class B is A { multi method FALLBACK("b") { } }; B.c"#, "X::Multi::NoMatch", nil),
	]

	@Test("no candidate of a multi FALLBACK", arguments: FallbackMethodProgramTests.noCandidateCases)
	func noCandidate(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let lookupCases: [PrintedCase] = [
		// Methods of every object come first.
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n" } }; say A.elems; say A.say-hi; say A.uc; say A.abs"#, "1\nF say-hi\nF uc\nF abs\n"),
		PrintedCase(#"class A { has $.a = 1; method FALLBACK($n) { "F $n" } }; say A.new.a; say A.new.b"#, "1\nF b\n"),
		// A private method and a private attribute are not found with a dot.
		PrintedCase(#"class A { has $!p = 1; method FALLBACK($n) { "F $n" } }; say A.new.p"#, "F p\n"),
		PrintedCase(#"class A { method !p { 1 }; method FALLBACK($n) { "F $n" }; method q { say self.p; say self!p } }; A.q"#, "F p\n1\n"),
		PrintedCase(#"class A { submethod s { "sub" }; method FALLBACK($n, |c) { "F $n" } }; class B is A { }; say A.s; say B.s"#, "sub\nF s\n"),
		PrintedCase(#"class P { method s { "parent" } }; class A is P { method FALLBACK($n, |c) { "F $n" } }; say A.s"#, "parent\n"),
		PrintedCase(#"class A is Mu { method FALLBACK($n) { "M $n" } }; say A.x; say A.elems"#, "M x\nM elems\n"),
		PrintedCase(#"class A is Int { method FALLBACK($n) { "I $n" } }; say A.x; say A.new(5).foo; say A.new(5).abs"#, "I x\nI foo\n5\n"),
		PrintedCase(#"class A { method CALL-ME(|c) { "call {c.raku}" }; method FALLBACK($n, |c) { "F $n" } }; my $a = A.new; say $a(1); say $a.x"#, "call \\(1)\nF x\n"),
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n" } }; say A.sink.raku; say A.new.sink.raku"#, "Nil\nNil\n"),
	]

	@Test("FALLBACK is asked only when ordinary lookup finds nothing", arguments: FallbackMethodProgramTests.lookupCases)
	func lookup(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let lookupFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { method m($x) { }; method FALLBACK($n, |c) { } }; A.m"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		RaisedCase(#"class A { method m($x) { }; method FALLBACK($n, |c) { } }; A.m(1, 2)"#, "X::AdHoc", "Too many positionals passed; expected 2 arguments but got 3"),
		RaisedCase(#"class A { multi method m(Int $x) { }; method FALLBACK($n, |c) { } }; A.m("a")"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class A { has $.a = 1; method FALLBACK($n) { } }; A.a"#, "X::AdHoc", "Cannot look up attributes in a A type object. Did you forget a '.new'?"),
		RaisedCase(#"class A { method FALLBACK($n, |c) { } }; A.CALL-ME"#, "X::Method::NotFound", "No such method 'CALL-ME' for invocant of type 'A'"),
		RaisedCase(#"class A is Mu { method FALLBACK($n, |c) { } }; A."CALL-ME"(1)"#, "X::Method::NotFound", "No such method 'CALL-ME' for invocant of type 'A'"),
		RaisedCase(#"class A { method FALLBACK($n, |c) { } }; my $a = A.new; $a(1)"#, "X::Method::NotFound", "No such method 'CALL-ME' for invocant of type 'A'"),
	]

	@Test("a method that is there reports its own error", arguments: FallbackMethodProgramTests.lookupFailureCases)
	func lookupFailures(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let introspectionCases: [PrintedCase] = [
		PrintedCase(#"class A { method FALLBACK($n) { "F $n" } }; say A.can("foo").elems, " ", A.^can("foo").elems; say A.^lookup("foo")"#, "0 0\n(Mu)\n"),
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n" } }; say A.^find_method("foo").(A, 1)"#, "F foo\n"),
		PrintedCase(#"class A { method FALLBACK($n) { "F $n" } }; say A.?foo; say A.new.?foo; say (A.*foo).elems; say A.?elems"#, "F foo\nF foo\n0\n1\n"),
	]

	@Test("introspection does not see the names FALLBACK answers", arguments: FallbackMethodProgramTests.introspectionCases)
	func introspection(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let callFormCases: [PrintedCase] = [
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n {c.raku}" } }; my $n = "dyn"; say A."$n"(); say A."$n"(1); say A."a b"(); say A.""()"#, "F dyn \\()\nF dyn \\(1)\nF a b \\()\nF  \\()\n"),
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n" } }; say (foo A: 1)"#, "F foo\n"),
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n" } }; say (A, A)».nosuch; say (A, A).map(*.nosuch).join(",")"#, "(F nosuch F nosuch)\nF nosuch,F nosuch\n"),
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n" }; method t { $.foo ~ $.bar(1) ~ self.baz } }; say A.t"#, "F fooF barF baz\n"),
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n" } }; my $a = A.new; $a .= foo; say $a"#, "F foo\n"),
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n" } }; say any(A, A).foo"#, "any(F foo, F foo)\n"),
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n" } }; class B is A { }; say B.A::brak; say A.A::brak"#, "F brak\nF brak\n"),
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n" }; method m { self.A::zip } }; say A.m"#, "F zip\n"),
		PrintedCase(#"class A { }; class B is A { method FALLBACK($n, |c) { "F $n" } }; say B.x"#, "F x\n"),
	]

	@Test("every form of method call can reach FALLBACK", arguments: FallbackMethodProgramTests.callFormCases)
	func callForms(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let callFormFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { method FALLBACK($n, |c) { } }; A.+foo"#, "X::Method::NotFound", nil),
		RaisedCase(#"class A { method FALLBACK($n, |c) { } }; A.^nosuch"#, "X::Method::NotFound", nil),
		RaisedCase(#"class A { method FALLBACK($n, |c) { } }; class B is A { }; B.Int::abs"#, "X::Method::InvalidQualifier", "Cannot dispatch to method abs on Int because it is not inherited or done by B"),
		RaisedCase(#"class A { }; class B is A { method FALLBACK($n, |c) { } }; B.A::x"#, "X::Method::InvalidQualifier", "Cannot dispatch to method x on A because it is not inherited or done by B"),
		RaisedCase(#"say 'x'; class A { method FALLBACK($n, |c) { }; method t { self!nosuch } }"#, "X::Method::NotFound", nil),
	]

	@Test("calls that never reach FALLBACK", arguments: FallbackMethodProgramTests.callFormFailureCases)
	func callFormFailures(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let implicitCases: [PrintedCase] = [
		PrintedCase(#"class A { method FALLBACK($n, |c) { say "F-$n"; 3 } }; my $a = A.new; say ?$a; say $a.defined; say $a ~~ A; say $a.gist; my $b = $a.clone; say $a === $b"#, "True\nTrue\nTrue\nA.new\nFalse\n"),
		// Smartmatching an ordinary object against a number is just False.
		PrintedCase(#"class A { method FALLBACK($n, |c) { say "F-$n"; 3 } }; my $a = A.new; say $a ~~ 5; say 5 ~~ $a"#, "False\nFalse\n"),
		PrintedCase(#"class A { }; say A.new ~~ 5"#, "False\n"),
		// `++` calls succ, which an object does not have.
		PrintedCase(#"class A { method FALLBACK($n, |c) { say "F-$n"; 3 } }; my $a = A.new; $a++; say $a"#, "F-succ\n3\n"),
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n" } }; say A.new.BUILD; say A.new.DESTROY; say A.TWEAK; say A.STORE"#, "F BUILD\nF DESTROY\nF TWEAK\nF STORE\n"),
	]

	@Test("implicit calls do not go to FALLBACK", arguments: FallbackMethodProgramTests.implicitCases)
	func implicitCalls(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let implicitFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { method FALLBACK($n, |c) { say "F-$n"; 7 } }; my $a = A.new; +$a"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class A { method FALLBACK($n, |c) { say "F-$n"; 7 } }; my $a = A.new; $a + 1"#, "X::Multi::NoMatch", nil),
	]

	@Test("a number is not asked of FALLBACK", arguments: FallbackMethodProgramTests.implicitFailureCases)
	func implicitFailures(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// FALLBACK and a `handles *` attribute: class by class along the MRO, the
	// delegates of a class before its FALLBACK.
	static let delegationOrderCases: [PrintedCase] = [
		PrintedCase(#"class T { method t { "t" } }; class A { method FALLBACK($n, |c) { "F $n" }; has $.d handles * = T.new }; say A.new.t; say A.new.u"#, "t\nF u\n"),
		PrintedCase(#"class T { method t { "t" } }; class P { method FALLBACK($n, |c) { "PF $n" } }; class A is P { has $.d handles * = T.new }; say A.new.t; say A.new.u"#, "t\nPF u\n"),
		PrintedCase(#"class T { method t { "t" } }; class P { has $.d handles * = T.new }; class A is P { method FALLBACK($n, |c) { "AF $n" } }; say A.new.t; say A.new.u"#, "AF t\nAF u\n"),
		PrintedCase(#"class T { method t { "t" } }; class A { has $.d handles * = T.new; method t { "own" }; method FALLBACK($n, |c) { "F $n" } }; say A.new.t"#, "own\n"),
		PrintedCase(#"class T { method t { "t" } }; role R { has $.d handles * = T.new }; class A does R { method FALLBACK($n, |c) { "F $n" } }; say A.new.t; say A.new.u"#, "t\nF u\n"),
		// A subclass and a mixin keep the order of the parent.
		PrintedCase(#"class T { method t { "t" } }; class P { has $.d handles * = T.new; method FALLBACK($n, |c) { "F $n" } }; class A is P { }; class B is A { }; say P.new.t; say A.new.t; say B.new.t; say A.new.u"#, "t\nt\nt\nF u\n"),
		PrintedCase(#"class T { method t { "t" } }; class P { has $.d handles * = T.new; method FALLBACK($n, |c) { "F $n" } }; say (P.new but role { method zz { 1 } }).t"#, "t\n"),
		PrintedCase(#"class T { method t { "t" } }; class P { has $.d handles * = T.new; submethod FALLBACK($n, |c) { "F $n" } }; class A is P { }; say P.new.t; say A.new.t"#, "t\nt\n"),
		// A delegate by name is a method of the class.
		PrintedCase(#"class A { method FALLBACK($n, |c) { "F $n" }; method s handles <uc> { "a" } }; say A.uc; say A.other"#, "A\nF other\n"),
	]

	@Test("delegation and FALLBACK", arguments: FallbackMethodProgramTests.delegationOrderCases)
	func delegationOrder(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

/// Whether the garbage collector is told to run before every allocation; a
/// recursion down to the limit would take hours then.
private let underGCStress: Bool = {
	guard let setting = ProcessInfo.processInfo.environment["RAKUKIT_GC_STRESS"] else {
		return false
	}
	return !setting.isEmpty && setting != "0"
}()

@Suite("Programs: a FALLBACK that recurses without an end", .serialized, .timeLimit(.minutes(5)))
struct FallbackRecursionProgramTests {
	/// `FALLBACK` calls a missing method on itself, so it is asked again.
	static let declaration = "my class A { method FALLBACK($n) { self.nope } }"

	@Test("try takes the error of calls nested too deep and the program goes on", .enabled(if: !underGCStress))
	func caught() throws {
		try expectListProgram(PrintedCase(
			"{ \(FallbackRecursionProgramTests.declaration); try A.x; say $!.message.substr(0, 25) }; say \"after\"",
			"Calls are nested too deep\nafter\n"))
	}

	@Test("without a handler the host receives the error", .enabled(if: !underGCStress))
	func reachesTheHost() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "{ \(FallbackRecursionProgramTests.declaration); A.x }")
		#expect(error.message.hasPrefix("Calls are nested too deep"), "\(error.typeName): \(error.message.prefix(200))")
		#expect(error.kind == .execution)
		#expect(try host.evaluate("1 + 1").int == 2)
	}
}

@Suite("Programs: CALL-ME mixed into a routine")
struct MixedCallMeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub t { "plain" }; &t does role { method CALL-ME { "in" } }; say t(); say &t(); say t; say &t.()"#, "in\nin\nin\nin\n"),
		// Before a candidate of the proto is chosen.
		PrintedCase(#"proto sub t(|) { * }; multi sub t() { "wrong" }; &t does role { method CALL-ME { "in" } }; say t(); say &t()"#, "in\nin\n"),
		PrintedCase(#"multi sub t() { "right" }; &t.candidates[0] does role { method CALL-ME { "in" } }; say t(); say &t()"#, "in\nin\n"),
		PrintedCase(#"class A { method m { "plain" } }; A.^find_method("m") does role { method CALL-ME(|c) { "in" } }; say A.m; say A.^find_method("m")(A)"#, "in\nin\n"),
		PrintedCase(#"class A { }; my $o = A.new; $o does role { method CALL-ME($x) { "o$x" } }; say $o(1); say $o.(2); say 3.$o"#, "o1\no2\no3\n"),
	]

	@Test("a CALL-ME mixed into a routine takes its calls", arguments: MixedCallMeProgramTests.cases)
	func mixedCallMe(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let signatureCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub t($x) { "plain" }; &t does role { method CALL-ME(|c) { c.raku } }; t(1, 2)"#, "X::TypeCheck::Argument", nil)
	]

	@Test("the arguments are still checked against the routine when compiling", arguments: MixedCallMeProgramTests.signatureCases)
	func signature(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
