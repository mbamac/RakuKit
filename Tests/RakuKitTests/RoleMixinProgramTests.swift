// `but` and `does`: mixing a role into an array, a hash, a range, a routine, a
// value or a type object, the parents a role brings with it, the initializer,
// the type a mix makes and what cannot be mixed in.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let roleR = #"role R { has $.n = 5; method r { "r" } }; "#

@Suite("Programs: a role mixed into a container or a routine")
struct RoleMixinTargetProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(roleR + #"my %h = a => 1; %h does R; say %h.r, " ", %h<a>, " ", %h ~~ R, " ", %h.n"#, "r 1 True 5\n"),
		PrintedCase(roleR + #"my @a = 1, 2; @a does R; @a = 3, 4, 5; say @a.r, " ", @a.elems, " ", @a.n"#, "r 3 5\n"),
		PrintedCase(roleR + #"my $r = (1..3) but R; say $r.r, " ", $r.elems, " ", $r.sum, " ", $r.n"#, "r 3 6 5\n"),
		PrintedCase(roleR + #"my $r = 2..4; $r does R; say $r.r, " ", $r.min"#, "r 2\n"),
		PrintedCase(roleR + #"sub f { 42 }; &f does R; say f(), " ", &f.r, " ", &f.n"#, "42 r 5\n"),
		PrintedCase(roleR + #"my $s = sub { 7 }; my $t = $s but R; say $t(), " ", $t.r, " ", $s ~~ R"#, "7 r False\n"),
		PrintedCase(roleR + #"my $h = { a => 1 }; $h does R; say $h.r, " ", $h<a>"#, "r 1\n"),
		PrintedCase(#"role R { }; my @a; @a does R; my %h; %h does R; say @a.^name, " ", %h.^name, " ", ((1..2) but R).^name"#, "Array+{R} Hash+{R} Range+{R}\n"),
		PrintedCase(#"role R { }; sub f { }; &f does R; say &f.^name"#, "Sub+{R}\n"),
		// `is` with a role no candidate of a trait takes mixes it in.
		PrintedCase(#"role R { method r { "r" } }; sub f is R { }; say &f ~~ R, " ", &f.r"#, "True r\n"),
		// A value mixed into an object gives it the method of its type.
		PrintedCase(#"class A { }; my $o = A.new; $o does 7; say $o ~~ A, " ", $o.Int"#, "True 7\n"),
	]

	@Test("the object keeps what it was and gets the role", arguments: RoleMixinTargetProgramTests.cases)
	func targets(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the parents a mixed role brings")
struct RoleMixinParentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class P { method p { "p" }; method m { "P" } }; class K { method m { "K" } }; role R is P { }; my $o = K.new but R; say $o.p, " ", $o.m, " ", $o ~~ P, " ", $o.^mro.map(*.^name).join(" ")"#, "p K True K+{R} K P Any Mu\n"),
		PrintedCase(#"class P { }; role R is P { }; say (5 but R).^mro.map(*.^name).join(" ")"#, "Int+{R} Int Cool P Any Mu\n"),
		PrintedCase(#"role R[::T] is T { }; class K { }; class P { method p { "p" } }; say (K.new but R[P]).p"#, "p\n"),
		// The parent's attributes are built too.
		PrintedCase(#"class P { has $.x = 3 }; class K { }; role R is P { }; say (K.new but R).x"#, "3\n"),
		PrintedCase(#"class Q { }; class K is Q { }; role R is Q { }; say (K.new but R) ~~ Q"#, "True\n"),
	]

	@Test("they go behind the type of the object", arguments: RoleMixinParentProgramTests.cases)
	func parents(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"class K { }; role R is K { }; K.new does R"#, "X::AdHoc", "Package 'K+{R}' already has parent 'K'"),
	]

	@Test("the type of the object cannot become its parent", arguments: RoleMixinParentProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: the initializer and the construction of a mixed role")
struct RoleMixinInitializerProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role R { has $.x }; my $o = "s" but R(7); say $o.x, " ", $o"#, "7 s\n"),
		PrintedCase(#"role R { has $.x }; my $o = "s" but R(x => 3); say $o.x"#, "3\n"),
		PrintedCase(#"role R { has $.x }; my @a; @a does R(5); say @a.x"#, "5\n"),
		// An array for `has @.x` is taken the way `new` takes it.
		PrintedCase(#"role R { has @.x }; say ("s" but R([1, 2])).x.raku"#, "[1, 2]\n"),
		PrintedCase(#"role R { has $.v = 1; submethod TWEAK { print "tweak " } }; class C { submethod TWEAK { print "ctweak " } }; my $o = C.new; $o does R; say $o.v"#, "ctweak tweak 1\n"),
		PrintedCase(#"role R { has $.n = 1 }; my $a = 5 but R; my $b = 5 but R; say $a.n, $b.n"#, "11\n"),
		PrintedCase(#"role R { has $.n is rw = 1 }; class C { }; my $a = C.new but R; $a.n = 2; my $b = $a.clone; say $b.n"#, "2\n"),
	]

	@Test("the attributes of the role are built when it is mixed in", arguments: RoleMixinInitializerProgramTests.cases)
	func built(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"role R { has Int $.x }; "s" but R("no")"#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"role R { has $.x; has $.y }; 1 but R(7)"#, "X::Role::Initialization", "Can only supply an initialization value for a role if it has a single public attribute, but this is not the case for 'R'"),
		RaisedCase(#"role R { }; 1 but R(7)"#, "X::Role::Initialization", nil),
		RaisedCase(#"role R { has $.x is required }; 5 but R"#, "X::Attribute::Required", nil),
	]

	@Test("an initializer the role cannot take", arguments: RoleMixinInitializerProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: the type a mix makes")
struct RoleMixinTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role R { }; class C { }; say (C.new but R).WHAT === (C.new but R).WHAT"#, "True\n"),
		PrintedCase(#"role R { }; role Q { }; class C { }; say (C.new but (R, Q)).WHAT === (C.new but (Q, R)).WHAT"#, "False\n"),
		PrintedCase(#"role R { }; role Q { }; class C { }; my $x = C.new but R; $x does Q; say $x.^name"#, "C+{R}+{Q}\n"),
		PrintedCase(#"role R { }; role Q { }; class C { }; say (C.new but (R, Q)).^name"#, "C+{R,Q}\n"),
		PrintedCase(#"role R { }; class C { }; my $x = C.new but R; $x does R; say $x.^name"#, "C+{R}+{R}\n"),
		PrintedCase(#"role R { }; class C { }; my $a = C.new; my $b = $a; $a does R; say $a === $b, " ", $b ~~ R"#, "True True\n"),
		PrintedCase(#"role R { }; class C { }; my $a = C.new; my $b = $a but R; say $a ~~ R, " ", $b ~~ R, " ", $a === $b"#, "False True False\n"),
		PrintedCase(#"role R { }; class C { method clone { print "clone "; callsame } }; my $x = C.new but R; say "end""#, "clone end\n"),
		PrintedCase(#"role R { }; say (5 but R) === (5 but R), " ", (5 but R) === 5, " ", 5 == (5 but R)"#, "True False True\n"),
		PrintedCase(#"role R { }; say (5 but R) + 1, " ", ((5 but R) + 1).^name, " ", (5 but R).^name"#, "6 Int Int+{R}\n"),
		PrintedCase(#"role S { method Str { "custom" } }; my $x = 5 but S; say "$x""#, "custom\n"),
		PrintedCase(#"role B { method Bool { False } }; say ?(5 but B)"#, "False\n"),
		PrintedCase(#"say (3 but False).so, " ", 3 but False"#, "False 3\n"),
		PrintedCase(#"my $x = 42 but "x"; say "$x", " ", $x + 1"#, "x 43\n"),
		PrintedCase(#"role R { }; say (Int but R).^name"#, "Int+{R}\n"),
		PrintedCase(#"my $x = 1 but role { method z { "z" } }; say $x.z"#, "z\n"),
		// A role mixed into a role goes into the class that stands in for it.
		PrintedCase(#"role R { }; role Q { method q { "q" } }; say (R but Q).q"#, "q\n"),
		// A parameter that cannot be assigned to keeps the mix to itself.
		PrintedCase(#"role R { }; sub f($p) { $p does R; $p.^name }; my $v = 5; say f($v), " ", $v.^name"#, "Int+{R} Int\n"),
	]

	@Test("the same roles in the same order give the same type", arguments: RoleMixinTypeProgramTests.cases)
	func types(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"class K { }; 5 but K"#, "X::Mixin::NotComposable", "Cannot mix in non-composable type K into object of type Int"),
		RaisedCase(#"5 but Int"#, "X::Mixin::NotComposable", nil),
		RaisedCase(#"5 but Nil"#, "X::Mixin::NotComposable", nil),
		RaisedCase(#"class K { }; my $x = 5; $x does K"#, "X::Mixin::NotComposable", nil),
		RaisedCase(#"5 does 7"#, "X::AdHoc", "Cannot use 'does' operator on an Int, did you mean 'but'?"),
		RaisedCase(#"my $a = 1; $a does 7"#, "X::AdHoc", "Cannot use 'does' operator on an Int, did you mean 'but'?"),
		RaisedCase(#"my $a = "x"; $a does 7"#, "X::AdHoc", "Cannot use 'does' operator on a Str, did you mean 'but'?"),
		RaisedCase(#"role R { }; Int does R"#, "X::Does::TypeObject", "Cannot use 'does' operator on a type object Int."),
		RaisedCase(#"role R { }; my $x; $x does R"#, "X::Does::TypeObject", nil),
		RaisedCase(#"role R { }; 5 but R but R"#, "X::Syntax::NonAssociative", nil),
		RaisedCase(#"role R { }; my $x = 1; $x but= R"#, "X::Syntax::CannotMeta", nil),
	]

	@Test("what cannot be mixed in", arguments: RoleMixinTypeProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
