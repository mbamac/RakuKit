// Submethods: who sees them, their namespace, multi and proto submethods,
// those of roles, the type `Submethod`, and `BUILD` of several roles.
//
// Expected values come from running the language; where the program takes
// another way than a defect of it, the program follows its own rule.

import RakuKit
import Testing

@Suite("Programs: submethods")
struct SubmethodProgramTests {
	static let lookupCases: [PrintedCase] = [
		PrintedCase(#"class A { submethod s { "A" ~ self.^name } }; say A.s, A.new.s"#, "AAAA\n"),
		PrintedCase(#"class A { submethod s { "A" } }; class B is A { submethod s { "B" ~ self.A::s } }; say B.s"#, "BA\n"),
		// Below its class the search goes on to the methods of the ancestors.
		PrintedCase(#"class P { method s { "P" } }; class A is P { submethod s { "A" } }; class B is A { }; say A.s, B.s"#, "AP\n"),
		PrintedCase(#"class A { submethod Str { "sA" }; submethod Bool { False } }; class B is A { }; say "{A.new}", ' ', ?A.new, ' ', ?B.new"#, "sA False True\n"),
		PrintedCase(#"class A { submethod gist { "gA" } }; class B is A { }; say A.new.gist, ' ', B.new.gist"#, "gA B.new\n"),
		PrintedCase(#"class A { submethod s($x, :$y) { "s$x$y" } }; say A.s(1, :y(2)), ' ', (A.s: 1, :y(3))"#, "s12 s13\n"),
		PrintedCase(#"class A { submethod s { "A" } }; class B is A { }; say A.can("s").elems, B.can("s").elems, A.^can("s").elems, B.^can("s").elems; say B.^find_method("s").raku"#, "1010\nMu\n"),
		PrintedCase(#"class A { submethod s { "A" }; method m { self.s } }; say A.m"#, "A\n"),
		// A mixed in object is not of the class itself.
		PrintedCase(#"class A { submethod s { "A" } }; class B is A { }; my $o = A.new but role { method z { } }; try $o.s; say $!.^name, ' ', $o.*s.raku"#, "X::Method::NotFound (\"A\",)\n"),
		PrintedCase(#"class A { submethod s { "A" } }; my $o = A.new; $o does role { method z { } }; try $o.s; say $!.^name"#, "X::Method::NotFound\n"),
		// `callsame` of a submethod has nothing to call, and a method never
		// reaches the submethod of a parent.
		PrintedCase(#"class P { submethod s { "P" } }; class A is P { method s { "A" ~ callsame.raku } }; say A.s"#, "ANil\n"),
		PrintedCase(#"class P { method s { "P" } }; class A is P { submethod s { "A" ~ callsame.raku } }; say A.s, A.new.s"#, "ANilANil\n"),
	]

	@Test("who sees a submethod", arguments: SubmethodProgramTests.lookupCases)
	func lookup(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let missingCases: [RaisedCase] = [
		RaisedCase(#"class A { submethod s { } }; class B is A { }; B.s"#, "X::Method::NotFound", "No such method 's' for invocant of type 'B'"),
		RaisedCase(#"class A { submethod s { } }; class B is A { }; B.new.s"#, "X::Method::NotFound", "No such method 's' for invocant of type 'B'"),
		RaisedCase(#"class A { submethod s { } }; class B is A { method m { self.s } }; B.m"#, "X::Method::NotFound", "No such method 's' for invocant of type 'B'"),
		RaisedCase(#"class A { submethod s { }; method m { self.s } }; class B is A { }; B.m"#, "X::Method::NotFound", "No such method 's' for invocant of type 'B'"),
		RaisedCase(#"class A { submethod s($x) { } }; A.s"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		RaisedCase(#"class A { my submethod s { } }; A.s"#, "X::Method::NotFound", "No such method 's' for invocant of type 'A'"),
	]

	@Test("a submethod that is not seen", arguments: SubmethodProgramTests.missingCases)
	func missing(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let declarationCases: [PrintedCase] = [
		PrintedCase(#"submethod s { 5 }; say 5"#, "5\n"),
		PrintedCase(#"class A { my submethod s { "x{self.^name}" }; method m { s(self) } }; say A.m"#, "xA\n"),
		PrintedCase(#"class A { our submethod s { "x" } }; say &A::s.^name"#, "Submethod\n"),
	]

	@Test("lexical submethods", arguments: SubmethodProgramTests.declarationCases)
	func declaration(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let multiCases: [PrintedCase] = [
		PrintedCase(#"class A { multi submethod f(Str $x) { "S" }; multi submethod f(Int $x) { "I" } }; class B is A { }; say A.f("a"), A.f(1); try B.f("a"); say $!.^name"#, "SI\nX::Method::NotFound\n"),
		PrintedCase(#"class A { proto submethod f(|) { "p" ~ {*} }; multi submethod f(Int $x) { "I" } }; class B is A { }; say A.f(1), ' ', A.^lookup("f").^name; try B.f(1); say $!.^name"#, "pI Submethod\nX::Method::NotFound\n"),
		PrintedCase(#"class A { proto submethod f(|) {*}; multi submethod f() { "e" } }; say A.f"#, "e\n"),
		// The dispatcher of a class has no candidates of its parent.
		PrintedCase(#"class A { multi submethod f(Int $x) { "AI" } }; class B is A { multi submethod f(Str $x) { "BS" } }; say B.f("a"), ' ', B.A::f(1); try B.f(1); say $!.^name"#, "BS AI\nX::Multi::NoMatch\n"),
		PrintedCase(#"class A { multi method f(Int $x) { "AI" } }; class B is A { multi submethod f(Str $x) { "BS" } }; say B.f("a"); try B.f(1); say $!.^name; try B.*f(1); say $!.^name"#, "BS\nX::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase(#"class A { multi submethod f(Int $x) { "AI" } }; class B is A { multi method f(Str $x) { "BS" } }; say B.f("a"); try B.f(1); say $!.^name"#, "BS\nX::Multi::NoMatch\n"),
		PrintedCase(#"class A { multi submethod f(Int $x) { "I" ~ callsame }; multi submethod f($x) { "A" } }; say A.f(1)"#, "IA\n"),
		PrintedCase(#"class A { multi submethod f(Int $x) { "I" } }; say A.new.*f(1).raku, ' ', A.new.?f(1); try A.new.?f("a"); say $!.^name"#, "(\"I\",) I\nX::Multi::NoMatch\n"),
	]

	@Test("multi and proto submethods", arguments: SubmethodProgramTests.multiCases)
	func multi(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let multiFailureCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { proto method f(|) {*}; multi submethod f(Str $x) { } }"#, "X::Method::Duplicate", "Package 'A' already has a submethod 'f' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { multi submethod f(Int $x) { }; submethod f { } }"#, "X::Comp::AdHoc", "Cannot have a multi candidate for 'f' when an only method is also in the package 'A'"),
	]

	@Test("multi submethods that are refused", arguments: SubmethodProgramTests.multiFailureCases)
	func multiFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let roleCases: [PrintedCase] = [
		PrintedCase(#"role R { submethod s { "R" ~ self.^name } }; class A does R { }; class B is A { }; say A.s, ' ', A.^lookup("s").^name; try B.s; say $!.^name"#, "RA Submethod\nX::Method::NotFound\n"),
		PrintedCase(#"role R { submethod s { "R" } }; class A does R { submethod s { "A" ~ self.R::s } }; say A.s"#, "AR\n"),
		PrintedCase(#"role R { submethod s { "R" } }; class A does R { method s { "A" } }; say A.s"#, "A\n"),
		PrintedCase(#"role R { method s { "R" } }; class A does R { submethod s { "A" } }; class B is A { }; say A.s; try B.s; say $!.^name"#, "A\nX::Method::NotFound\n"),
		PrintedCase(#"role R { submethod s { "R" } }; role S { submethod s { "S" } }; class A does R does S { submethod s { "A" } }; say A.s"#, "A\n"),
		PrintedCase(#"role R { submethod s { "R" } }; my $o = 5 but R; say $o.s, ' ', $o.*s.raku, ' ', R.s, R.new.s"#, "R (\"R\",) RR\n"),
		PrintedCase(#"role R { submethod s { ... } }; class A does R { submethod s { 1 } }; say A.s"#, "1\n"),
		PrintedCase(#"role R { multi submethod f(Int) { "RI" } }; role S { multi submethod f(Str) { "SS" } }; class A does R does S { }; say A.f(1), A.f("a")"#, "RISS\n"),
		PrintedCase(#"role R { multi submethod f() { "R" } }; role S { multi submethod f() { "S" } }; class A does R does S { multi submethod f() { "A" } }; say A.f"#, "A\n"),
	]

	@Test("submethods of roles", arguments: SubmethodProgramTests.roleCases)
	func roles(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let roleFailureCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; role R { submethod s { } }; role S { submethod s { } }; class A does R does S { }"#, "X::Role::Unresolved::Method", "Method 's' must be resolved by class A because it exists in multiple roles (S, R)"),
		RaisedCase(#"say 'x'; role R { submethod s { ... } }; class A does R { }"#, "X::Comp::AdHoc", nil),
		RaisedCase(#"say 'x'; role R { multi submethod f() { } }; role S { multi submethod f() { } }; class A does R does S { }"#, "X::Role::Unresolved::Multi", nil),
	]

	@Test("submethods of two roles that clash", arguments: SubmethodProgramTests.roleFailureCases)
	func roleFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let typeCases: [PrintedCase] = [
		PrintedCase(#"class A { submethod s { } }; my $s = A.^lookup("s"); say $s.^name, ' ', $s ~~ Submethod, ' ', $s ~~ Method, ' ', $s ~~ Routine, ' ', $s.name, ' ', $s.arity"#, "Submethod True False True s 1\n"),
		PrintedCase(#"say Submethod.^mro.map(*.^name).join(' ')"#, "Submethod Routine Block Code Any Mu\n"),
		PrintedCase(#"say Submethod.^name, ' ', Submethod.gist, ' ', Submethod.raku, ' ', Submethod ~~ Method, ' ', Method ~~ Submethod"#, "Submethod (Submethod) Submethod False False\n"),
		PrintedCase(#"say Submethod.WHICH.^name, ' ', (Submethod but True).WHICH.^name"#, "ValueObjAt ValueObjAt\n"),
		PrintedCase(#"my Submethod $r; say $r.^name, ' ', $r ~~ Submethod, ' ', $r.defined"#, "Submethod True False\n"),
		PrintedCase(#"say (submethod { }).^name, ' ', (method { }).^name"#, "Submethod Method\n"),
		PrintedCase(#"my $s = anon submethod ($x) { "s{self}$x" }; say $s.^name, ' ', $s(1, 2), ' ', 5.$s(3)"#, "Submethod s12 s53\n"),
		PrintedCase(#"my $s = submethod ($x) { "s{self}$x" }; say $s.^name, ' ', 5.$s(3)"#, "Submethod s53\n"),
		PrintedCase(#"class A { submethod s($x) { "s$x" } }; my $s = A.^lookup("s"); say A.$s(1), ' ', $s(A, 2), ' ', A.can("s")[0].^name"#, "s1 s2 Submethod\n"),
		PrintedCase(#"class A { submethod s { &?ROUTINE.^name } }; say A.s"#, "Submethod\n"),
	]

	@Test("the type Submethod", arguments: SubmethodProgramTests.typeCases)
	func type(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { method m { } }; my Submethod $s = A.^lookup("m")"#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"class A { submethod s { } }; my Method $s = A.^lookup("s")"#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"class A { submethod s($x) { } }; my $s = A.^lookup("s"); 5.$s(3)"#, "X::TypeCheck::Binding::Parameter", nil),
	]

	@Test("a submethod is not a method", arguments: SubmethodProgramTests.typeFailureCases)
	func typeFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// `BUILD` and `TWEAK` as multi submethods of several roles are no conflict:
	// all of them run, in the order of the roles.
	static let buildCases: [PrintedCase] = [
		PrintedCase(#"my @l; role R { multi submethod BUILD() { @l.push('R') } }; role S { multi submethod BUILD() { @l.push('S') } }; class A does R does S { }; A.new; say @l.join(' ')"#, "R S\n"),
		PrintedCase(#"my @l; role R { multi submethod TWEAK() { @l.push('R') } }; role S { multi submethod TWEAK() { @l.push('S') } }; class A does R does S { }; A.new; say @l.join(' ')"#, "R S\n"),
		PrintedCase(#"my $a = 0; my $b = 0; role R { multi submethod BUILD() { $a++ } }; role S { multi submethod BUILD() { $b++ } }; class A does R does S { multi submethod BUILD() { } }; A.new; say $a, $b"#, "00\n"),
		// Different signatures make one choice.
		PrintedCase(#"my $a = 0; my $b = 0; role R { multi submethod BUILD(:$x!) { $a++ } }; role S { multi submethod BUILD(:$y!) { $b++ } }; class A does R does S { }; A.new(:x); say $a, $b"#, "10\n"),
		PrintedCase(#"my $a = 0; my $b = 0; role R { multi submethod BUILD() { $a++ } }; role S does R { multi submethod BUILD() { $b++ } }; class A does S { }; A.new; say $a, $b"#, "01\n"),
		PrintedCase(#"my $a = 0; my $b = 0; role R { submethod BUILD() { $a++ } }; role S { submethod TWEAK() { $b++ } }; class A does R does S { }; A.new; say $a, $b"#, "11\n"),
		// Roles mixed into an object run them too.
		PrintedCase(#"my @l; role R { multi submethod BUILD() { @l.push('R') } }; role S { multi submethod BUILD() { @l.push('S') } }; class A { }; my $o = A.new; say @l.elems; $o does (R, S); say @l.join(' ')"#, "0\nR S\n"),
		PrintedCase(#"my @l; role R { multi submethod BUILD() { @l.push('R') } }; role S { multi submethod BUILD() { @l.push('S') } }; class A { }; my $o = A.new; $o does R; $o does S; say @l.join(' ')"#, "R S\n"),
		PrintedCase(#"my @l; role R { submethod BUILD { @l.push("RB") }; submethod TWEAK { @l.push("RT") } }; role S { submethod BUILD { @l.push("SB") } }; class A { submethod BUILD { @l.push("AB") } }; my $o = A.new; $o does R; $o does S; say @l.join(" ")"#, "AB RB RT SB\n"),
		PrintedCase(#"my @l; role R { submethod BUILD { @l.push("RB") } }; role S { submethod TWEAK { @l.push("ST") } }; my $o = 5 but (R, S); say @l.join(" ")"#, "RB ST\n"),
	]

	@Test("BUILD and TWEAK of several roles", arguments: SubmethodProgramTests.buildCases)
	func build(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let buildFailureCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; role R { submethod BUILD() { } }; role S { submethod BUILD() { } }; class A does R does S { }"#, "X::Role::Unresolved::Method", "Method 'BUILD' must be resolved by class A because it exists in multiple roles (S, R)"),
		RaisedCase(#"role R { multi submethod foo() { } }; role S { multi submethod foo() { } }; class A { }; my $o = A.new; $o does (R, S)"#, "X::Role::Unresolved::Multi", nil),
	]

	@Test("other submethods of two roles still clash", arguments: SubmethodProgramTests.buildFailureCases)
	func buildFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
