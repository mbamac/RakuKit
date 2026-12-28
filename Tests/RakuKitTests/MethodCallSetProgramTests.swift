// `.?m`, `.*m` and `.+m`: what they give, which classes they visit, multis,
// roles, built-in methods and junctions.
//
// Expected values come from running the language; where the program takes
// another way than a defect of it, the program follows its own rule.

import RakuKit
import Testing

@Suite("Programs: calls of a set of methods")
struct MethodCallSetProgramTests {
	static let resultCases: [PrintedCase] = [
		PrintedCase(#"class A { method m { 1 } }; class B is A { method m { 2 } }; class C is B { method m { 3 } }; my $c = C.new; say $c.?m, ' ', $c.*m.raku, ' ', $c.+m.raku, ' ', $c.?nope.raku, ' ', $c.*nope.raku"#, "3 (3, 2, 1) (3, 2, 1) Nil ()\n"),
		PrintedCase(#"class A { method m { 1 } }; say A.*m.^name, ' ', A.+m.^name"#, "List List\n"),
		// A class without a method of its own adds nothing.
		PrintedCase(#"class A { method m { 1 } }; class B is A { }; class C is B { method m { 3 } }; say C.*m.raku, ' ', C.+m.raku, ' ', C.?m, ' ', C.*nope.raku"#, "(3, 1) (3, 1) 3 ()\n"),
		// The list is complete when it is returned.
		PrintedCase(#"my @l; class A { method m { @l.push: 'A'; 1 } }; class B is A { method m { @l.push: 'B'; 2 } }; my $r = B.*m; @l.push: 'after'; say @l.join(' '), ' ', $r.join(',')"#, "B A after 2,1\n"),
		// Values are not flattened.
		PrintedCase(#"class A { method m { 1, 2 } }; class B is A { method m { slip(3, 4) } }; say B.*m.elems, ' ', B.*m[0].^name, ' ', B.*m[1].elems, ' ', B.?m.^name"#, "2 Slip 2 Slip\n"),
		PrintedCase(#"class A { method m { Nil } }; class B is A { method m { Empty } }; say B.*m.elems, ' ', B.*m[0].^name, ' ', B.*m[1].raku, ' ', B.+m.elems"#, "2 Slip Nil 2\n"),
		PrintedCase(#"class A { method m { 1 } }; class B is A { method m { fail 'x' } }; my $r = B.*m; say $r.elems, ' ', $r[0].^name, ' ', $r[0].so, ' ', $r[1]"#, "2 Failure False 1\n"),
		// A writable container stays writable.
		PrintedCase(#"class A { has $.x is rw = 5 }; class B is A { has $.x is rw = 6 }; my $b = B.new; say $b.*x.raku, ' ', $b.?x; $b.*x[0] = 9; say $b.x"#, "(6, 5) 6\n9\n"),
		PrintedCase(#"class A { has $.x is rw = 5 }; my $a = A.new; $a.?x = 7; say $a.x"#, "7\n"),
		PrintedCase(#"class A { has $.x = 5 }; my $a = A.new; say $a.?x, ' ', $a.*x.raku, ' ', $a.+x.raku"#, "5 (5,) (5,)\n"),
		// The invocant and the arguments are evaluated once, also without a method.
		PrintedCase(#"class A { method m { 1 } }; my $n = 0; sub f { $n++; A }; f().?m; f().*m; f().+m; f().?nope; f().*nope; say $n"#, "5\n"),
		PrintedCase(#"class A { }; my $n = 0; A.?nope($n++); A.*nope($n++); say $n"#, "2\n"),
		PrintedCase(#"class A { method m($a, :$n) { "A$a$n" } }; class B is A { method m($a, :$n) { "B$a$n" } }; say B.*m(1, :n(2)).join(' '), ' ', B.+m(1, n => 3).join(' '), ' ', (B.*m: 4, :n(5)).join(' '), ' ', B.?m(|(1,), :n(6))"#, "B12 A12 B13 A13 B45 A45 B16\n"),
	]

	@Test("what the three forms give", arguments: MethodCallSetProgramTests.resultCases)
	func results(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let orderCases: [PrintedCase] = [
		PrintedCase(#"class P { method m { "P" } }; class Q { method m { "Q" } }; class R is P is Q { method m { "R" } }; say R.*m.join(' ')"#, "R P Q\n"),
		PrintedCase(#"class T { method m { "T" } }; class P is T { method m { "P" } }; class Q is T { method m { "Q" } }; class R is P is Q { method m { "R" } }; say R.*m.join(' ')"#, "R P Q T\n"),
		// A submethod counts in every class of the MRO, also one that a plain
		// call does not see.
		PrintedCase(#"class A { submethod s { "A" } }; class B is A { submethod s { "B" } }; class C is B { }; say C.*s.join, ' ', C.+s.join, ' ', C.?s.raku, ' ', B.*s.join, ' ', B.?s; try C.s; say $!.^name"#, "BA BA Nil BA B\nX::Method::NotFound\n"),
		PrintedCase(#"class A { method s { "A" } }; class B is A { submethod s { "B" } }; class C is B { method s { "C" } }; say C.*s.join, ' ', B.*s.join"#, "CBA BA\n"),
		PrintedCase(#"class A { submethod s { "A" } }; class C is A { }; say C.*s.raku, ' ', C.?s.raku, ' ', C.+s.raku"#, "(\"A\",) Nil (\"A\",)\n"),
		// `callsame` works as usual, so the method of an ancestor runs twice.
		PrintedCase(#"class A { method m { "A" } }; class B is A { method m { "B" ~ callsame } }; say B.*m.join(','), ' ', B.+m.join(','), ' ', B.?m"#, "BA,A BA,A BA\n"),
	]

	@Test("the classes that are visited", arguments: MethodCallSetProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let multiCases: [PrintedCase] = [
		PrintedCase(#"class D { multi method f() { 'd' }; multi method f(Int $x) { 'dI' }; multi method f($x) { 'dA' } }; class E is D { multi method f() { 'e' }; multi method f(Int $x) { 'eI' }; multi method f($, $, $) { 'e3' } }; my $e = E.new; say $e.*f.join(' '), '|', $e.*f(1).join(' '), '|', $e.*f(2.5).join(' ')"#, "e d|eI dI|dA dA\n"),
		PrintedCase(#"class D { multi method f(Str $x) { 'dS' } }; class E is D { multi method f(Int $x) { 'eI' } }; say E.*f('a').join(' '), ' ', E.?f('a'), ' ', E.?f(1)"#, "dS dS dS eI\n"),
		// The classes before the one that fails have run.
		PrintedCase(#"my @l; class D { multi method f(Str $x) { } }; class E is D { multi method f(Int $x) { @l.push: 'e' } }; try E.*f(1); say $!.^name, ' ', @l"#, "X::Multi::NoMatch [e]\n"),
		PrintedCase(#"class D { method f($x) { 'dS' } }; class E is D { multi method f(Int $x) { 'eI' } }; say E.*f(1).join(' ')"#, "eI dS\n"),
		PrintedCase(#"class D { multi method f(Int $x) { 'dI' } }; class E is D { method f($x) { 'eA' } }; say E.*f(1).join(' ')"#, "eA dI\n"),
		PrintedCase(#"class D { proto method f(|) { "p" ~ {*} }; multi method f(Int $x) { 'dI' } }; class E is D { multi method f(Int $x) { 'eI' } }; say E.*f(1).join(' '), ' ', E.f(1)"#, "peI pdI peI\n"),
		PrintedCase(#"class D { method f($x) { 'dS' } }; class E is D { method f { 'eI' } }; say E.?f"#, "eI\n"),
	]

	@Test("one full dispatch for every class", arguments: MethodCallSetProgramTests.multiCases)
	func multi(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let dispatchFailureCases: [RaisedCase] = [
		RaisedCase(#"class D { multi method f(Int $x) { } }; class E is D { multi method f($, $, $) { } }; E.new.*f(1, 2, 3)"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class D { multi method f($x) { } }; D.*f(Mu)"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class D { multi method f($x) { } }; D.?f(1, 2)"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class D { multi method f($x) { } }; D.+f(1, 2)"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class D { method f($x) { } }; class E is D { method f { } }; E.*f"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		RaisedCase(#"class D { method f($x) { } }; class E is D { method f { } }; E.*f(1)"#, "X::AdHoc", "Too many positionals passed; expected 1 argument but got 2"),
		RaisedCase(#"class A { method f(A:D:) { } }; A.?f"#, "X::Parameter::InvalidConcreteness", nil),
		RaisedCase(#"class A { method f(A:D:) { } }; A.*f"#, "X::Parameter::InvalidConcreteness", nil),
		RaisedCase(#"class A { method f(A:D:) { } }; A.+f"#, "X::Parameter::InvalidConcreteness", nil),
		RaisedCase(#"class A { multi method f(A:D:) { } }; A.?f"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class A { method m { self.nope } }; A.?m"#, "X::Method::NotFound", "No such method 'nope' for invocant of type 'A'"),
	]

	@Test("a method that does not take the arguments", arguments: MethodCallSetProgramTests.dispatchFailureCases)
	func dispatchFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let failureCases: [RaisedCase] = [
		RaisedCase(#"class C { }; C.+nope"#, "X::Method::NotFound", "No such method 'nope' for invocant of type 'C'"),
		RaisedCase(#"class A { has $.x is rw = 5 }; A.new.?nope = 7"#, "X::Assignment::RO", nil),
		RaisedCase(#"class A { method m { 1 } }; class B is A { method m { die 'x' } }; B.*m"#, "X::AdHoc", "x"),
		RaisedCase(#"5.+nope"#, "X::Method::NotFound", "No such method 'nope' for invocant of type 'Int'"),
		RaisedCase(#"Mu.+foo"#, "X::Method::NotFound", "No such method 'foo' for invocant of type 'Mu'"),
		RaisedCase(#"any(1, -2).+abs"#, "X::Method::NotFound", "No such method 'abs' for invocant of type 'Junction'"),
		RaisedCase(#"any(1, -2).?nope"#, "X::Method::NotFound", nil),
	]

	@Test("failures of the three forms", arguments: MethodCallSetProgramTests.failureCases)
	func failure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase(#"class C { }; try C.+nope; say $!.method, ' ', $!.typename, ' ', $!.private"#, "nope C False\n")
	]

	@Test("the fields of a missing method", arguments: MethodCallSetProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let roleCases: [PrintedCase] = [
		PrintedCase(#"role R { method m { "R" } }; class A does R { method m { "A" } }; class B is A does R { }; say A.*m.join(' '), ' | ', B.*m.join(' ')"#, "A | R A\n"),
		PrintedCase(#"role R { multi method m { "R" } }; role S { multi method m(Int $x) { "S" } }; class A does R does S { }; say A.*m.join(' '), ' ', A.*m(1).join(' ')"#, "R S\n"),
		// A mixed in role is a class of its own in front.
		PrintedCase(#"role R { method m { "R" } }; class A { method m { "A" } }; my $o = A.new but R; say $o.*m.join(' '), ' ', $o.?m, ' ', $o.+m.join(' ')"#, "R A R R A\n"),
		PrintedCase(#"role R { method m { "R" } }; role S { method m { "S" } }; class A { method m { "A" } }; my $o = A.new; $o does R; $o does S; say $o.*m.join(' ')"#, "S R A\n"),
		PrintedCase(#"class A { method m { "A" } }; class B is A { }; my $o = B.new but role { method m { "mix" } }; say $o.*m.join(' ')"#, "mix A\n"),
		PrintedCase(#"role R { method m { "R" } }; say R.*m.raku, ' ', R.?m, ' ', R.new.*m.raku"#, "(\"R\",) R (\"R\",)\n"),
		PrintedCase(#"role R { method m { "R" } }; class A is R { method m { "A" } }; say A.*m.join(' ')"#, "A R\n"),
		PrintedCase(#"class P { method m { "P" } }; role R is P { method m { "R" } }; class A does R { }; say A.*m.join(' ')"#, "R P\n"),
	]

	@Test("methods of roles", arguments: MethodCallSetProgramTests.roleCases)
	func roles(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let builtinCases: [PrintedCase] = [
		PrintedCase(#"say (1, 2).*elems.raku, ' ', [1, 2].+elems.raku"#, "(2, 2) (2, 2)\n"),
		PrintedCase(#"say (-5).?abs, ' ', (-5).*abs[0], ' ', 5.*nope.raku"#, "5 5 ()\n"),
		PrintedCase(#"say Nil.*foo.raku, ' ', Nil.?foo.raku, ' ', Any.?foo.raku, ' ', Any.*foo.raku, ' ', Mu.*foo.raku"#, "() Nil Nil () ()\n"),
		PrintedCase(#"say any(1, -2).?abs.raku, ' ', any(1, -2).*abs.raku"#, "any(1, 2) ()\n"),
	]

	@Test("built-in methods and junctions", arguments: MethodCallSetProgramTests.builtinCases)
	func builtins(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
