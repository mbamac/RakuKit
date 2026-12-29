// Parameterized roles: which variant of a role the arguments pick, what type
// `R[...]` is and what passes for it, when the body of a role runs, the types a
// role names, and the failures.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: the variant of a role the arguments pick")
struct ParametricRoleVariantProgramTests {
	static let variantCases: [PrintedCase] = [
		PrintedCase(#"role R[Int $x] { method k { "int" } }; role R[Str $x] { method k { "str" } }; class A does R[1] { }; class B does R["a"] { }; say A.k, " ", B.k"#, "int str\n"),
		PrintedCase(#"role R { method k { 0 } }; role R[::T] { method k { 1 } }; role R[::T, ::U] { method k { 2 } }; class A does R { }; class B does R[Int] { }; class C does R[Int, Str] { }; say A.k, B.k, C.k"#, "012\n"),
		PrintedCase(#"role R[Int $n where * > 5] { method k { "big" } }; role R[Int $n] { method k { "any" } }; say R[9].new.k, " ", R[1].new.k"#, "big any\n"),
		PrintedCase(#"role R[$a, $b = $a + 1] { method k { "$a $b" } }; say R[1].new.k, " ", R[1, 5].new.k"#, "1 2 1 5\n"),
		PrintedCase(#"role R[:$k!] { method k { $k } }; class C does R[:k(7)] { }; say C.k"#, "7\n"),
		PrintedCase(#"role R[Str] { method k { "s" } }; say R["a"].new.k, R[Str].new.k"#, "ss\n"),
		PrintedCase(#"role R[::T $x] { method k { T.^name ~ " " ~ $x } }; say R[5].new.k"#, "Int 5\n"),
		PrintedCase(#"role R[*@a] { method k { @a.elems } }; say R[1, 2, 3].new.k"#, "3\n"),
		PrintedCase(#"role R[::T] { method of-type { T } }; say R[Int].new.of-type.^name"#, "Int\n"),
	]

	@Test("the arguments pick the variant", arguments: ParametricRoleVariantProgramTests.variantCases)
	func variants(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let keyCases: [PrintedCase] = [
		PrintedCase(#"role R[::T] { }; say R[Int] === R[Int], " ", R[Int] === R[Str]"#, "True False\n"),
		PrintedCase(#"role R[$v] { }; say R["a"] === R["a"], " ", R[1] === R[1e0]"#, "True False\n"),
		PrintedCase(#"role R[$v] { }; say R[<1/2>] === R[<1/2>]"#, "True\n"),
		PrintedCase(#"role R[::T] { }; say R[Int].^name, " ", R[1].^name"#, "R[Int] R[Int]\n"),
		PrintedCase(#"role R[::T, ::U] { }; say R[Int, Str].^name"#, "R[Int,Str]\n"),
		PrintedCase(#"role R[::T] { }; say R[Int].gist, " ", R[Int].raku"#, "(R[Int]) R[Int]\n"),
		PrintedCase(#"role R { }; say R === R[]"#, "True\n"),
		PrintedCase(#"role R[$v] { }; my $p = 1; my $a = R[$p]; $p = 2; say $a === R[1]"#, "True\n"),
		PrintedCase(#"role R[:$k] { }; say R[:k(2)] === R[:k(3)]"#, "False\n"),
		// Named arguments are part of the type and compared like the others.
		PrintedCase(#"role R[:$k] { }; say R[:k(2)] === R[:k(2)]"#, "True\n"),
		PrintedCase(#"role R[Int $x] { }; say R["a"].^name; say "ok""#, "R[Str]\nok\n"),
	]

	@Test("R[...] is one type for equal arguments and is named after them", arguments: ParametricRoleVariantProgramTests.keyCases)
	func keys(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: what passes for a role with arguments")
struct ParametricRoleSubtypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role R[::T] { }; class C does R[Int] { }; say C ~~ R[Int], " ", C ~~ R[Cool], " ", C ~~ R[Str], " ", C ~~ R"#, "True True False True\n"),
		// Named arguments are part of the type, and a test of types passes
		// over them beside positional ones; alone they ask for an equal type.
		PrintedCase(#"role R[:$k] { }; class C does R[:k(1)] { }; say R[:k(2)] ~~ R[:k(2)], " ", R[:k(3)] ~~ R[:k(2)], " ", C ~~ R[:k(2)]"#, "True False False\n"),
		PrintedCase(#"role R[::T, :$k] { }; say R[Int, :k(1)] ~~ R[Int, :k(2)], " ", R[Int, :k(1)] === R[Int, :k(2)]"#, "True False\n"),
		// An array as the argument is told from another one with the same
		// elements; only numbers are compared as values.
		PrintedCase(#"role R[$v] { }; say R[[1]] ~~ R[[1]], " ", R[[1]] ~~ R"#, "False True\n"),
		PrintedCase(#"role R[::T] { }; say R[Int] ~~ R, " ", R ~~ R[Int], " ", R[Int] ~~ R[Cool], " ", R[Cool] ~~ R[Int]"#, "True False True False\n"),
		PrintedCase(#"role R[::T, ::U] { }; say R[Int, Str] ~~ R[Int]"#, "False\n"),
		PrintedCase(#"role R[$v] { }; say R[5] ~~ R[Int], " ", R[5] ~~ R[5e0], " ", R[5] ~~ R[6], " ", R[Int] ~~ R[5]"#, "True True False False\n"),
		PrintedCase(#"role A { }; class S does A { }; role R[::T] { }; class C does R[S] { }; say C ~~ R[A]"#, "True\n"),
		PrintedCase(#"role R[::T] { }; multi f(R $x) { "R" }; multi f(R[Int] $x) { "Int" }; multi f(R[Cool] $x) { "Cool" }; class C does R[Int] { }; say f(C.new)"#, "Int\n"),
		PrintedCase(#"role R[::T] { }; class C does R[Int] { }; my R[Cool] $x = C.new; say $x.^name; try { my R[Str] $y = C.new }; say $!.^name"#, "C\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"role R[::T] { }; my R of Int $x; say $x.^name"#, "R[Int]\n"),
		PrintedCase(#"role R[::T] { }; role Q[::T] does R[T] { }; class C does Q[Int] { }; say C ~~ R[Int], " ", Q[Str] ~~ R[Str]"#, "True True\n"),
		PrintedCase(#"role R[::T] does T { }; role M { }; say R[M] ~~ M"#, "True\n"),
		PrintedCase(#"role R[::T] is T { }; class Bar { }; say R[Bar] ~~ Bar"#, "True\n"),
		PrintedCase(#"role R { }; class C does R { }; say C.isa(R)"#, "False\n"),
		PrintedCase(#"role R[::T] { }; sub f(R[Int] $x) { "ok" }; class C does R[Str] { }; try f(C.new); say $!.^name"#, "X::TypeCheck::Binding::Parameter\n"),
	]

	@Test("arguments are compared one by one", arguments: ParametricRoleSubtypeProgramTests.cases)
	func passes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: when the body of a role runs")
struct ParametricRoleBodyProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role R[::T] { print ::?CLASS.^name, " " }; class A does R[Int] { }; class B does R[Int] { }; class C is A { }; say "end""#, "A B end\n"),
		PrintedCase(#"role R { print "R " }; role Q does R { print "Q " }; class C does Q does R { }; say "end""#, "R Q end\n"),
		PrintedCase(#"role A[::T] { print "body " }; my $x = 0 but A[10]; my $y = 1 but A[10]; say "end""#, "body end\n"),
		PrintedCase(#"role R { print "body " }; say "a"; R.new; R.new; say "b""#, "a\nbody b\n"),
	]

	@Test("once for each pair of a class and a variant", arguments: ParametricRoleBodyProgramTests.cases)
	func body(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let orderCases: [PrintedCase] = [
		PrintedCase(#"role A { print "A " }; role B { print "B " }; class C does A does B { print "C " }; say "end""#, "B A C end\n"),
	]

	@Test("the bodies of several roles run from the last role to the first", arguments: ParametricRoleBodyProgramTests.orderCases)
	func bodyOrder(_ testCase: PrintedCase) {
		withKnownIssue("the bodies of several roles run in the order in which the roles are written") {
			try expectListProgram(testCase)
		}
	}
}

@Suite("Programs: the types a role names")
struct ParametricRoleTypeNameProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role R[::T] { has T $.a; has T @.b; method m(T $x) { $x } }; class C does R[Int] { }; say C.new.a.^name, " ", C.new(a => 1).a; try C.new.m("s"); say $!.^name"#, "Int 1\nX::TypeCheck::Binding::Parameter\n"),
		PrintedCase(#"role R[::T] { has T @.b }; say R[Int].new.b.of.^name"#, "Int\n"),
		PrintedCase(#"role R { has ::?CLASS $.a }; class K does R { }; say K.new(a => K.new).a.^name; try K.new(a => R.new); say $!.^name"#, "K\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"role R { method who { ::?CLASS.^name ~ " " ~ ::?ROLE.^name } }; class K does R { }; say K.who"#, "K R\n"),
		PrintedCase(#"role R { method mk { my ::?CLASS @a; @a.of.^name } }; class K does R { }; say K.mk"#, "K\n"),
		PrintedCase(#"role R[::T] { method t(T:D $x) { "d" } }; class C does R[Int] { }; say C.t(1); try C.t(Int); say $!.^name"#, "d\nX::Parameter::InvalidConcreteness\n"),
		PrintedCase(#"role R[::T] { method t { T.new.^name } }; class C does R[Int] { }; say C.t"#, "Int\n"),
		PrintedCase(#"role R[::T] { method t($x) { $x ~~ T } }; class C does R[Int] { }; say C.t(1), " ", C.t("a")"#, "True False\n"),
	]

	@Test("::?CLASS, ::?ROLE and the parameter of a type stand for types", arguments: ParametricRoleTypeNameProgramTests.cases)
	func names(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: roles with arguments that fail")
struct ParametricRoleErrorProgramTests {
	static let cases: [RaisedCase] = [
		RaisedCase(#"role R[::T] { }; class C does R[1, 2] { }"#, "X::Role::Parametric::NoSuchCandidate", nil),
		RaisedCase(#"role R[Int $x] { }; R["a"].new"#, "X::Role::Parametric::NoSuchCandidate", nil),
		RaisedCase(#"role R[::T] { }; role R[$v] { }; class C does R[1] { }"#, "X::Role::Parametric::NoSuchCandidate", nil),
		RaisedCase(#"role R[::T?] { }"#, "X::Syntax::Malformed", "Malformed parameter"),
		RaisedCase(#"class K { }; say K[1]"#, "X::NotParametric", "K cannot be parameterized"),
		RaisedCase(#"role R { die "boom" }; class C does R { }"#, "X::Role::Instantiation", nil),
		RaisedCase(#"role R[NoSuch] { }"#, "X::Parameter::InvalidType", nil),
		RaisedCase(#"role R[::T] { my subset S of T; }; class C does R[Int] { }"#, "X::NYI", nil),
	]

	@Test("a failure of the parameterization", arguments: ParametricRoleErrorProgramTests.cases)
	func failed(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
