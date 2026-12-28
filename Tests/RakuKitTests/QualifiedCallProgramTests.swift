// `.Type::m`: a call that names the class or the role the method comes from.
//
// Expected values come from running the language; where the program takes
// another way than a defect of it, the program follows its own rule.

import RakuKit
import Testing

@Suite("Programs: qualified method calls")
struct QualifiedCallProgramTests {
	static let classCases: [PrintedCase] = [
		PrintedCase(#"class A { method m { "A" } }; class B is A { method m { "B" } }; class C is B { method m { "C" } }; my $c = C.new; say $c.A::m, $c.B::m, $c.C::m, C.A::m"#, "ABCA\n"),
		PrintedCase(#"class A { method m { "A" } }; class B is A { }; class C is B { method m { "C" } }; say C.B::m"#, "A\n"),
		PrintedCase(#"class A { method m($x, :$y) { "A$x$y" } }; class B is A { }; say B.A::m(1, :y(2)), ' ', (B.A::m: 1, :y(2))"#, "A12 A12\n"),
		// `callsame` goes on along the MRO of the named class.
		PrintedCase(#"class A { method m { callsame.raku } }; class B is A { method m { "B" } }; say B.A::m"#, "Nil\n"),
		PrintedCase(#"class P { method m { "P" } }; class A is P { method m { "A" ~ callsame } }; class B is A { method m { "B" ~ callsame } }; say B.m, ' ', B.A::m, ' ', B.P::m"#, "BAP AP P\n"),
		PrintedCase(#"class P { method m { "P" } }; class Q is P { method m { "Q" ~ callsame } }; class R is P { method m { "R" ~ callsame } }; class X is Q is R { method m { "X" ~ callsame } }; say X.m, ' ', X.Q::m, ' ', X.R::m"#, "XQRP QP RP\n"),
		PrintedCase(#"class A { method m { "A" ~ self.^name } }; class B is A { method m { "B" } }; say B.A::m"#, "AB\n"),
		PrintedCase(#"class A { method m { self.A::m2 }; method m2 { "A" } }; class B is A { method m2 { "B" } }; say B.m"#, "A\n"),
		PrintedCase(#"class A { method m { "A" } }; class B is A { method m { "B" }; method k($o) { $o.A::m } }; say B.k(A), B.k(B)"#, "AA\n"),
		PrintedCase(#"class A { method WHAT { "w" }; method Str { "s" } }; say A.A::Str, A.A::WHAT"#, "sw\n"),
		PrintedCase(#"class A { method m { "A" } }; class B is A { method m { "B" } }; my $n = B.new; say $n.A::m.^name, ' ', $n.A::m().lc, ' ', "{$n.A::m}", ' ', $n.A::m ~ "x""#, "Str a A Ax\n"),
		PrintedCase(#"class A { method m { "A" } }; class B is A { method m { "B" } }; my $o = B.new but role { method m { "mix" } }; say $o.A::m, $o.B::m, $o.m"#, "ABmix\n"),
		PrintedCase(#"module M { our class A { method m { "MA" } } }; class B is M::A { method m { "B" } }; say B.M::A::m"#, "MA\n"),
		PrintedCase(#"subset S of Int; say (-3).S::abs"#, "3\n"),
		PrintedCase(#"my \T = Int; say (-3).T::abs"#, "3\n"),
		PrintedCase(#"say (-3).::("Int")::abs"#, "3\n"),
		PrintedCase(#"say 42.Cool::abs, ' ', 1.Mu::gist, ' ', (1, 2).List::join("-"), ' ', [1, 2].List::join("-")"#, "42 1 1-2 1-2\n"),
		// Submethods, accessors and multis of the named class count.
		PrintedCase(#"class A { submethod s { "A" } }; class B is A { }; say B.A::s"#, "A\n"),
		PrintedCase(#"class A { has $.x = 5 }; say A.new.A::x.^name, ' ', A.new.A::x + 1, ' ', "{A.new.A::x}""#, "Int 6 5\n"),
		PrintedCase(#"class A { multi method m(Int) { "AI" }; multi method m($) { "A" } }; class B is A { multi method m(Str) { "BS" } }; say B.A::m("a"), ' ', B.B::m("a"), ' ', B.B::m(1), ' ', B.A::m(1)"#, "A BS AI AI\n"),
		PrintedCase(#"role R is Int { }; class A does R { }; say A.new(3).Int::abs"#, "3\n"),
	]

	@Test("a class named in the call", arguments: QualifiedCallProgramTests.classCases)
	func classes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let spellingCases: [PrintedCase] = [
		PrintedCase(#"say (-42).::Int::abs, ' ', (-42).Int::abs, ' ', (42).::Cool::abs, ' ', (5).::abs"#, "42 42 42 5\n"),
		PrintedCase(#"$_ = -4; say .Int::abs, ' ', .::Int::abs"#, "4 4\n"),
		PrintedCase(#"role R { method m { "R" } }; class A does R { method m { $_ = self; .R::m } }; say A.m"#, "R\n"),
	]

	@Test("spellings of a qualified call", arguments: QualifiedCallProgramTests.spellingCases)
	func spelling(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let syntaxCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; .::"#, "X::Syntax::Malformed", "Malformed class-qualified postfix call"),
		RaisedCase(#"say 'x'; 5.::abs"#, "X::Syntax::Number::IllegalDecimal", nil),
		RaisedCase(#"say 'x'; 5.Nowhere::abs"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"say 'x'; sub f { 5.Nowhere::abs }"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"say 'x'; class A { has $.x; method m { $.A::x } }"#, "X::NYI", nil),
		RaisedCase(#"say 'x'; role R { method m { } }; class A does R { method m { $.R::m } }"#, "X::NYI", nil),
	]

	@Test("spellings that are refused", arguments: QualifiedCallProgramTests.syntaxCases)
	func syntax(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let refusedCases = [
		"class A { method m { } }; my $n = 'm'; A.A::\"$n\"()",
		"role R[$n] { method m { } }; class A does R[3] { }; A.R[3]::m",
	]

	@Test("a qualified name is a plain name", arguments: QualifiedCallProgramTests.refusedCases)
	func refused(_ source: String) throws {
		try expectNotCompiled(source)
	}

	static let qualifierCases: [RaisedCase] = [
		RaisedCase(#"class A { method m { } }; class C is A { method m { } }; A.C::m"#, "X::Method::InvalidQualifier", "Cannot dispatch to method m on C because it is not inherited or done by A"),
		RaisedCase(#"class A { }; class B is A { }; B.A::nope"#, "X::Method::InvalidQualifier", "Cannot dispatch to method nope on A because it is not inherited or done by B"),
		RaisedCase(#"42.Str::abs"#, "X::Method::InvalidQualifier", "Cannot dispatch to method abs on Str because it is not inherited or done by Int"),
		RaisedCase(#"42.Any::abs"#, "X::Method::InvalidQualifier", "Cannot dispatch to method abs on Any because it is not inherited or done by Int"),
		RaisedCase(#"1.List::join"#, "X::Method::InvalidQualifier", "Cannot dispatch to method join on List because it is not inherited or done by Int"),
		RaisedCase(#"5.Int::nope"#, "X::Method::InvalidQualifier", "Cannot dispatch to method nope on Int because it is not inherited or done by Int"),
		RaisedCase(#"5.Numeric::nope"#, "X::Method::InvalidQualifier", "Cannot dispatch to method nope on Numeric because it is not inherited or done by Int"),
		RaisedCase(#"class A { submethod s { } }; class B is A { }; B.B::s"#, "X::Method::InvalidQualifier", nil),
		RaisedCase(#"class A { my method m { }; method n { } }; A.A::m"#, "X::Method::InvalidQualifier", nil),
		RaisedCase(#"role R { method m { } }; 5.R::m"#, "X::Method::InvalidQualifier", "Cannot dispatch to method m on R because it is not inherited or done by Int"),
		RaisedCase(#"role R { method m { } }; class A does R { }; A.R::nope"#, "X::Method::InvalidQualifier", "Cannot dispatch to method nope on R because it is not inherited or done by A"),
		RaisedCase(#"role R { method m { } }; class A does R { method m { } }; class B { method k($o) { $o.R::m } }; B.k(3)"#, "X::Method::InvalidQualifier", "Cannot dispatch to method m on R because it is not inherited or done by Int"),
		// A role gives only its own methods.
		RaisedCase(#"role R { has $.x = 3 }; class A does R { }; A.new.R::x"#, "X::Method::InvalidQualifier", "Cannot dispatch to method x on R because it is not inherited or done by A"),
		RaisedCase(#"class P { method m { } }; role R is P { }; class A does R { method m { } }; A.R::m"#, "X::Method::InvalidQualifier", "Cannot dispatch to method m on R because it is not inherited or done by A"),
	]

	@Test("a type that does not give the method", arguments: QualifiedCallProgramTests.qualifierCases)
	func qualifier(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase(#"try 42.Str::abs; say $!.method, ' ', $!.invocant, ' ', $!.qualifier-type.raku"#, "abs 42 Str\n")
	]

	@Test("the fields of a wrong qualifier", arguments: QualifiedCallProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let roleCases: [PrintedCase] = [
		PrintedCase(#"role R { method m { "R" ~ self.^name } }; class A does R { method m { "A" ~ self.R::m } }; class B is A { method m { "B" ~ self.R::m } }; say A.m, ' ', B.m, ' ', B.new.R::m"#, "ARA BRB RB\n"),
		PrintedCase(#"role R { method m { "R" } }; class A does R { }; say A.R::m, A.A::m"#, "RR\n"),
		PrintedCase(#"role R { method m { "R" } }; role S does R { method m { "S" ~ self.R::m } }; class A does S { method m { "A" ~ self.S::m } }; say A.m, ' ', A.R::m, ' ', A.S::m"#, "ASR R SR\n"),
		PrintedCase(#"role R { method m { "R" } }; role S does R { }; class A does S { method m { "A" } }; say A.S::m, A.R::m"#, "RR\n"),
		PrintedCase(#"role R { method m { "R" } }; role S does R { method m { "S" } }; class A does S { method m { "A" } }; say A.S::m, A.R::m"#, "SR\n"),
		PrintedCase(#"role R { method m { "R" } }; role S { method m { "S" } }; class A does R does S { method m { self.R::m ~ self.S::m } }; say A.m"#, "RS\n"),
		PrintedCase(#"role R { method m { "R" ~ callsame.raku } }; class P { method m { "P" } }; class A is P does R { method m { "A" ~ self.R::m } }; say A.m"#, "ARNil\n"),
		PrintedCase(#"role R { method m { self.P::m } }; class P { method m { "P" } }; class A is P does R { }; say A.m"#, "P\n"),
		PrintedCase(#"class P { method m { "P" } }; role R { method m { "R" ~ self.P::m } }; class A is P does R { }; say A.m"#, "RP\n"),
		PrintedCase(#"role R { method m { "R" } }; class A { method m { "A" } }; my $o = A.new but R; say $o.m, $o.A::m, $o.R::m"#, "RAR\n"),
		PrintedCase(#"role R { method m { "R" } }; my $o = 5 but R; say $o.R::m, ' ', $o.Int::abs"#, "R 5\n"),
		PrintedCase(#"role R { method m { "R" } }; role S { method m { "S" } }; class A { method m { "A" } }; my $o = A.new; $o does R; $o does S; say $o.m, $o.R::m, $o.S::m, $o.A::m"#, "SRSA\n"),
		PrintedCase(#"role R { method m { "R" } }; role S { method k { "S" ~ self.R::m } }; class A does R does S { method m { "A" } }; say A.k"#, "SR\n"),
		PrintedCase(#"role R { method m { "R" } }; say R.R::m, R.new.R::m"#, "RR\n"),
		PrintedCase(#"role R { method m { "R" } }; class A is R { method m { "A" ~ callsame } }; say A.m, ' ', A.R::m"#, "AR R\n"),
		PrintedCase(#"role R { submethod s { "R" } }; class A does R { }; class B is A { }; say A.R::s, B.R::s, A.s"#, "RRR\n"),
		PrintedCase(#"role R { method !p { "R" }; method k { self!p } }; class A does R { method !p { "A" } }; say A.R::k"#, "A\n"),
		PrintedCase(#"my @a = 1, 2; say @a.Positional::of.raku, ' ', 5.Real::Num"#, "Mu 5\n"),
		// The candidates of a multi of a role are reached.
		PrintedCase(#"role R { multi method m(Int) { "RI" } }; class A does R { multi method m(Int) { "AI" } }; say A.R::m(1), ' ', A.new.R::m(1)"#, "RI RI\n"),
		PrintedCase(#"role R { multi method m(Int) { "RI" } }; class A does R { }; say A.R::m(1)"#, "RI\n"),
	]

	@Test("a role named in the call", arguments: QualifiedCallProgramTests.roleCases)
	func roles(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let parametricCases: [PrintedCase] = [
		PrintedCase(#"role R[$n] { method m { "R$n" } }; class A does R[3] { method m { "A" ~ self.R::m } }; say A.m, ' ', A.R::m, ' ', A.new.R::m"#, "AR3 R3 R3\n"),
		PrintedCase(#"role R[$n] { method m { "R$n" } }; class A does R[3] { method m { "A" } }; class B is A does R[4] { method m { "B" } }; say B.R::m, A.R::m"#, "R4R3\n"),
		// The role of the class around the call comes before that of the object.
		PrintedCase(#"role R[$n] { method m { "R$n" } }; class A does R[3] { method m { "A" }; method k { self.R::m } }; class B is A does R[4] { method m { "B" }; method j { self.R::m } }; say B.k, B.j, B.new.k"#, "R3R4R3\n"),
		PrintedCase(#"role R { method m { "R" } }; role R[$n] { method m { "R$n" } }; class A does R does R[4] { method m { "A" } }; say A.R::m"#, "R\n"),
		PrintedCase(#"role R { method m { "R" } }; role R[$n] { method m { "R$n" } }; class A does R[4] { method m { "A" } }; say A.R::m"#, "R4\n"),
		PrintedCase(#"role R[$n] { method m { "R$n" } }; role S does R[5] { method m { "S" ~ self.R::m } }; class A does R[3] does S { method m { "A" ~ self.R::m ~ self.S::m } }; say A.m"#, "AR3SR5\n"),
		PrintedCase(#"role R[$n] { method m { "R$n" } }; my $o = (5 but R[1]) but R[2]; say $o.m, ' ', $o.R::m"#, "R2 R2\n"),
	]

	@Test("a role with parameters named in the call", arguments: QualifiedCallProgramTests.parametricCases)
	func parametric(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let ambiguousCases: [RaisedCase] = [
		RaisedCase(#"role R[$n] { method m { } }; class A does R[3] does R[4] { method m { self.R::m } }; A.m"#, "X::AdHoc", "Ambiguous concretization lookup for R"),
		RaisedCase(#"role R[$n] { method m { } }; class A does R[3] does R[4] { method m { } }; A.R::m"#, "X::AdHoc", "Ambiguous concretization lookup for R"),
	]

	@Test("two roles of one name", arguments: QualifiedCallProgramTests.ambiguousCases)
	func ambiguous(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
