// What a class gets from several roles: which method wins, what is a conflict,
// what a stub asks for, how `multi` candidates add up, the attributes and
// parents roles bring, and the failures, also in a text given to `EVAL`.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let evalPragma = "use MONKEY-SEE-NO-EVAL; "

@Suite("Programs: which method a class gets from its roles")
struct RoleCompositionWinnerProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role R { method m { "R" } }; class C does R { method m { "C" } }; say C.m"#, "C\n"),
		PrintedCase(#"class P { method m { "P" } }; role R { method m { "R" } }; class C is P does R { }; say C.m"#, "R\n"),
		PrintedCase(#"role B { method m { "B" } }; role X does B { }; role Y does B { }; class C does X does Y { }; say C.m"#, "B\n"),
		PrintedCase(#"role A { method m { "A" } }; role B { method m { "B" } }; role R does A does B { method m { "R" } }; class C does R { }; say C.m"#, "R\n"),
		PrintedCase(#"role A { method m { "meth" } }; role B { has $.m = "attr" }; class C does A does B { }; say C.new.m"#, "meth\n"),
		PrintedCase(#"role A { method m { "meth" } }; class C does A { has $.m = "acc" }; say C.new.m"#, "acc\n"),
		PrintedCase(#"role A { my method m { "x" } }; class C does A { }; say C.^can("m").elems"#, "0\n"),
		PrintedCase(#"role R { submethod BUILD { print "R " } }; class C does R { }; C.new; say "end""#, "R end\n"),
		PrintedCase(#"role R is rw { has $.a }; class C does R { }; my $o = C.new; $o.a = 3; say $o.a"#, "3\n"),
		PrintedCase(#"class P { method p { "p" } }; role R is P { }; class C does R { }; say C.p, " ", C ~~ P"#, "p True\n"),
		PrintedCase(#"class P { }; class Q { }; role R is P { }; class C is Q does R { }; say C.^mro.map(*.^name).join(" ")"#, "C Q P Any Mu\n"),
		PrintedCase(#"role R[::T] { method m { T.^name } }; class A does R[Int] { }; class B is A does R[Str] { }; say B.R::m"#, "Str\n"),
	]

	@Test("the class, a role and a parent in this order", arguments: RoleCompositionWinnerProgramTests.cases)
	func winner(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let multiCases: [PrintedCase] = [
		PrintedCase(#"role A { multi method f(Int) { "I" } }; role B { multi method f(Str) { "S" } }; class C does A does B { }; say C.f(1), C.f("a")"#, "IS\n"),
		PrintedCase(#"role A { multi method f(Int $x) { "A" } }; class C does A { multi method f(Int $y) { "C" } }; say C.f(1), " ", C.^lookup("f").candidates.elems"#, "C 1\n"),
		PrintedCase(#"role A { multi method f(Int) { "a" } }; role B { multi method f(Int:D) { "b" } }; class C does A does B { }; say C.f(Int), " ", C.^lookup("f").candidates.elems"#, "a 2\n"),
		PrintedCase(#"role R[::T] { multi method f(T) { T.^name } }; class C does R[Str] does R[Int] { }; say C.f(1), C.f("a")"#, "IntStr\n"),
		PrintedCase(#"role A { proto method f(|) { * } }; class C does A { multi method f(Int) { "i" } }; say C.f(1)"#, "i\n"),
	]

	@Test("multi candidates of the roles and the class add up", arguments: RoleCompositionWinnerProgramTests.multiCases)
	func candidates(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let requirementCases: [PrintedCase] = [
		PrintedCase(#"class P { method m { "P" } }; role R { method m { ... } }; class C is P does R { }; say C.m"#, "P\n"),
		PrintedCase(#"role R { method m { ... } }; class C does R { has $.m = 5 }; say C.new.m"#, "5\n"),
		PrintedCase(#"role R { method abs { ... } }; class C does R { has $.n handles <abs> = -3 }; say C.new.abs"#, "3\n"),
		PrintedCase(#"role A { method m { ... } }; role B { method m { "B" } }; class C does A does B { }; say C.m"#, "B\n"),
		PrintedCase(#"role R { method gist { ... } }; class C does R { }; say C.new.defined"#, "True\n"),
		PrintedCase(#"role A { multi method f(Int) { ... } }; role B { multi method f(Int) { "B" } }; class C does A does B { }; say C.f(1)"#, "B\n"),
		PrintedCase(#"role R { method m { !!! } }; class C does R { method m { "ok" } }; say C.m"#, "ok\n"),
		PrintedCase(#"role A { method !p { "A" } }; role B { method !p { "B" } }; class C does A does B { method !p { "C" }; method m { self!p } }; say C.m"#, "C\n"),
	]

	@Test("a stub is met by a method, an attribute, a delegation or another role", arguments: RoleCompositionWinnerProgramTests.requirementCases)
	func requirements(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: conflicts and requirements of roles that are refused")
struct RoleCompositionErrorProgramTests {
	static let conflictCases: [RaisedCase] = [
		RaisedCase(#"role A { method m { } }; role B { method m { } }; class C does A does B { }"#, "X::Role::Unresolved::Method", "Method 'm' must be resolved by class C because it exists in multiple roles (B, A)"),
		RaisedCase(#"role R[::T] { method m { } }; class C does R[Int] does R[Str] { }"#, "X::Role::Unresolved::Method", nil),
		RaisedCase(#"role A { submethod BUILD { } }; role B { submethod BUILD { } }; class C does A does B { }"#, "X::Role::Unresolved::Method", nil),
		RaisedCase(#"role A { multi method f(Int $x) { } }; role B { multi method f(Int $y) { } }; class C does A does B { }"#, "X::Role::Unresolved::Multi", nil),
		RaisedCase(#"role A { method !p { } }; role B { method !p { } }; class C does A does B { }"#, "X::Role::Unresolved::Method", nil),
		RaisedCase(#"role A { multi method f(Int) { } }; class C does A { method f { } }"#, "X::Comp::AdHoc", "Cannot have a multi candidate for 'f' when an only method is also in the package 'C'"),
		RaisedCase(#"role R { method m { ... } }; class C does R { }"#, "X::Comp::AdHoc", "Method 'm' must be implemented by C because it is required by roles: R."),
		RaisedCase(#"role A { method m { ... } }; role B { method m { ... } }; class C does A does B { }"#, "X::Comp::AdHoc", "Method 'm' must be implemented by C because it is required by roles: B, A."),
		RaisedCase(#"role R { multi method f(Int) { ... } }; class C does R { }"#, "X::Role::Unimplemented::Multi", nil),
		RaisedCase(#"role R { multi method f(Int) { ... } }; class C does R { multi method f(Any) { } }"#, "X::Role::Unimplemented::Multi", nil),
		RaisedCase(#"role R[::T] { method m { 1 } }; class C does R[Int] does R[Str] { method m { 2 } }; C.new.R::m"#, "X::AdHoc", "Ambiguous concretization lookup for R"),
	]

	@Test("a conflict or a stub nothing meets", arguments: RoleCompositionErrorProgramTests.conflictCases)
	func conflicts(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let declarationCases: [RaisedCase] = [
		RaisedCase(#"role R { has $!x }; class C does R { has $!x }"#, "X::Role::Attribute::Exists", "Attribute '$!x' already exists in the class 'C', but a role also wishes to compose it"),
		RaisedCase(#"role A { has $!x }; role B { has $!x }; class C does A does B { }"#, "X::Role::Attribute::Conflicts", nil),
		RaisedCase(#"role A { has $.x }; role B { has @.x }; class C does A does B { }"#, "X::Comp::AdHoc", "Two or more attributes declared that both want an accessor method 'x'"),
		RaisedCase(#"class C does Int { }"#, "X::Composition::NotComposable", "Int is not composable, so C cannot compose it"),
		RaisedCase(#"role R does Nope { }"#, "X::InvalidType", nil),
		RaisedCase(#"role R { our sub f { } }"#, "X::Declaration::OurScopeInRole", nil),
		RaisedCase(#"class P { }; role R is P { }; class C is P does R { }"#, "X::Comp::AdHoc", "Package 'C' already has parent 'P'"),
		RaisedCase(#"role R is R { }"#, "X::Inheritance::SelfInherit", nil),
		RaisedCase(#"role R { has $!v; method m { $!w } }"#, "X::Attribute::Undeclared", nil),
	]

	@Test("a declaration the roles do not allow", arguments: RoleCompositionErrorProgramTests.declarationCases)
	func declarations(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let evalCases: [PrintedCase] = [
		PrintedCase(evalPragma + #"role A { method m { } }; role B { method m { } }; try EVAL 'class C does A does B { }'; say $! ~~ X::Role::Unresolved::Method"#, "True\n"),
		PrintedCase(evalPragma + #"role R { method m { ... } }; try EVAL 'class C does R { }'; say $!.message"#, "Method 'm' must be implemented by C because it is required by roles: R.\n"),
		PrintedCase(evalPragma + #"role A { has $!x }; role B { has $!x }; try EVAL 'class C does A does B { }'; say $! ~~ X::Role::Attribute::Conflicts"#, "True\n"),
		PrintedCase(evalPragma + #"role A { multi method f(Int) { } }; role B { multi method f(Int) { } }; try EVAL 'class C does A does B { }'; say $! ~~ X::Role::Unresolved::Multi"#, "True\n"),
		PrintedCase(evalPragma + #"role R { method m { "r" } }; say EVAL 'class C does R { }; C.m'"#, "r\n"),
	]

	@Test("a text given to EVAL sees the roles around it", arguments: RoleCompositionErrorProgramTests.evalCases)
	func inEval(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
