// `clone` as whole programs: scalar attributes get containers of their own,
// arrays and hashes are shared unless given, named arguments set public
// attributes, type objects, subclasses, mixins and own `clone` methods.
//
// Expected values come from running the language, except that here `clone`
// works with an unsigned native attribute.

import RakuKit
import Testing

@Suite("Programs: clone")
struct CloneProgramTests {
	static let copyCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x; has @.a; has %.h }; my $o = A.new(:x(1), :a(1,2), :h{:k(1)}); my $c = $o.clone; $o.a.push(3); $c.h<z> = 5; say $o.a.raku, $c.a.raku; say $o.h.raku; say $o.a =:= $c.a"#, "[1, 2, 3][1, 2, 3]\n{:k(1), :z(5)}\nTrue\n"),
		PrintedCase(#"class A { has $.x is rw }; my $o = A.new(:x(1)); my $c = $o.clone; $c.x = 2; say $o.x, $c.x"#, "12\n"),
		PrintedCase(#"class A { has $!p = 5; method p { $!p }; method sp($v) { $!p = $v; self } }; my $o = A.new; my $c = $o.clone; $c.sp(7); say $o.p, $c.p"#, "57\n"),
		PrintedCase(#"class A { has $.x = 1; submethod BUILD { say 'BUILD' }; submethod TWEAK { say 'TWEAK' } }; my $o = A.new; say '---'; say $o.clone.x, $o.clone(:x(4)).x"#, "BUILD\nTWEAK\n---\n14\n"),
		PrintedCase(#"class A { has $.x is required }; my $o = A.new(:x(1)); say $o.clone.x, $o.clone(:x(Nil)).x.raku"#, "1Any\n"),
		PrintedCase(#"class A { has @.a[3] }; my $o = A.new(:a(1,2,3)); my $c = $o.clone; $c.a[0] = 9; say $o.a.join(',')"#, "9,2,3\n"),
		PrintedCase(#"class A { has $.x }; my $o = A.new(:x[1,2]); my $c = $o.clone; $c.x.push(3); say $o.x.raku; say $o === $c, ' ', $o eqv $c, ' ', $o.WHICH eq $c.WHICH"#, "[1, 2, 3]\nFalse True False\n"),
		PrintedCase(#"class A { has &.f }; my $o = A.new(:f({ 1 })); say $o.clone(:f({ 2 })).f.(), $o.f.()"#, "21\n"),
	]

	@Test("what a clone shares with its original", arguments: CloneProgramTests.copyCases)
	func copy(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let boundCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x is built(:bind) }; my $v = 1; my $o = A.new(:x($v)); my $c = $o.clone; $v = 2; say $o.x, $c.x"#, "21\n")
	]

	@Test("a clone of an object with a bound attribute", arguments: CloneProgramTests.boundCases)
	func bound(_ testCase: PrintedCase) {
		withKnownIssue("the trait is built with an argument is not supported") {
			try expectListProgram(testCase)
		}
	}

	static let argumentCases: [PrintedCase] = [
		// A given array or hash gets a container of its own.
		PrintedCase(#"class A { has $.x; has @.a }; my $o = A.new(:x(1), :a(1,2)); my $c = $o.clone(:a(7,8)); $c.a.push(9); say $o.a.raku, $c.a.raku, $c.x"#, "[1, 2][7, 8, 9]1\n"),
		PrintedCase(#"class A { has @.a }; my $o = A.new(:a(1,2)); say $o.clone(:a(5)).a.raku, $o.clone(:a([3,4])).a.raku, $o.clone(:a(Nil)).a.raku, $o.clone(:a(())).a.raku"#, "[5][3, 4][Any][]\n"),
		PrintedCase(#"class A { has $.x; has @.a; has %.h }; my $o = A.new(:x(1), :a(1,2), :h{:k(1)}); my $c = $o.clone(:x(5)); $c.a.push(3); say $o.x, $c.x, ' ', $o.a.raku"#, "15 [1, 2, 3]\n"),
		// Unknown names, private attributes and names without a twigil are ignored.
		PrintedCase(#"class A { has $.x; has $!p = 5; method p { $!p } }; my $o = A.new(:x(1)); my $c = $o.clone(:nothing(3), :p(8)); say $c.x, $c.p"#, "15\n"),
		PrintedCase(#"class A { has $x = 5; method get { $x } }; say A.new.clone(:x(8)).get"#, "5\n"),
		PrintedCase(#"class A { has $.x is default(5) }; say A.new(:x(1)).clone(:x(Nil)).x"#, "5\n"),
		PrintedCase(#"class A { has $.x }; my $o = A.new(:x(1)); say $o.clone(:x(Any)).x.raku, $o.x"#, "Any1\n"),
		PrintedCase(#"class A { has Int $.x }; my $o = A.new(:x(1)); say $o.clone(:x(4)).x, $o.x, $o.clone(:x(Nil)).x.raku"#, "41Int\n"),
		PrintedCase(#"class P { has $.p = 1; has $.x = 1 }; class A is P { has $.x = 2; has $.q = 3; method px { self.P::x } }; my $c = A.new.clone(:p(8), :x(9), :q(7)); say $c.p, $c.x, $c.q, $c.px"#, "8979\n"),
		PrintedCase(#"class A { has int $.i = 3; has num $.n = 1e0; has str $.s = "q" }; my $o = A.new; my $c = $o.clone(:i(5), :n(2e0), :s<w>); say $c.i, $c.n, $c.s, $o.i, $o.s"#, "52w3q\n"),
		PrintedCase(#"class A { has int $.i = 3 }; say A.new.clone(:i(0)).i"#, "0\n"),
		PrintedCase(#"class A { has uint $.u = 3 }; say A.new.clone(:u(5)).u, A.new.clone.u"#, "53\n"),
	]

	@Test("named arguments of clone", arguments: CloneProgramTests.argumentCases)
	func arguments(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let kindCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x }; say A.clone === A; say Int.clone.raku, Mu.clone.raku"#, "True\nIntMu\n"),
		PrintedCase(#"class P { has $.p }; class A is P { has $.a }; my $c = A.new(:p(1), :a(2)).clone; say $c.^name, $c.p, $c.a"#, "A12\n"),
		PrintedCase(#"role R { has $.r = 7 }; class A { has $.x }; my $o = A.new(:x(1)) but R; my $c = $o.clone; say $c.^name, ' ', $c.r, $c.x, ' ', $c ~~ R; my $d = $o.clone(:r(1), :x(3)); say $d.r, $d.x"#, "A+{R} 71 True\n13\n"),
		PrintedCase(#"role R { has $.r is rw = 7 }; class A { has $.x }; my $o = A.new(:x(1)) but R; my $c = $o.clone; $c.r = 8; say $o.r, $c.r"#, "78\n"),
		PrintedCase(#"class A { has $.x; method clone { say 'own'; callwith(:x($!x * 10)) } }; say A.new(:x(2)).clone.x"#, "own\n20\n"),
		PrintedCase(#"class A { has $.x; has @.a; method clone { nextwith(:a(@!a.clone), |%_) } }; my $o = A.new(:x(2), :a(1,2)); my $c = $o.clone(:x(3)); $c.a.push(5); say $o.a.raku, $c.a.raku, $c.x"#, "[1, 2][1, 2, 5]3\n"),
		PrintedCase(#"class A { has $.x; method clone(|c) { callsame } }; say A.new(:x(2)).clone.x, A.new(:x(2)).clone(:x(5)).x"#, "25\n"),
		PrintedCase(#"class A { has $.x; method clone(*%h) { my $c = callsame; say $c.x; $c } }; A.new(:x(2)).clone(:x(5))"#, "5\n"),
		PrintedCase(#"say 5.clone, "a".clone, (1,2).clone.raku, (1..3).clone.raku, 1.5.clone"#, "5a(1, 2)1..31.5\n"),
	]

	@Test("type objects, subclasses, mixins and own clone", arguments: CloneProgramTests.kindCases)
	func kinds(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let failureCases: [RaisedCase] = [
		RaisedCase(#"class A { has $.x }; A.clone(:x(1))"#, "X::AdHoc", "Cannot set attribute values when cloning a type object"),
		RaisedCase(#"class A { has $.x }; A.new(:x(1)).clone(1)"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class A { has Int $.x }; A.new(:x(1)).clone(:x("a"))"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!x; expected Int but got Str (\"a\")"),
		RaisedCase(#"class A { has int $.i = 3 }; A.new.clone(:i("a"))"#, "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Str"),
	]

	@Test("clone calls that fail", arguments: CloneProgramTests.failureCases)
	func failure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
