// Traits of a class: `also is`, `also does`, `also is rw`, the accessors of an
// `is rw` class, roles named after `is`, hidden classes and `hides`, and the
// parents a class may not have.
//
// Expected values come from running the language; a parent named twice and a
// class inheriting from itself are refused with one error.

import Testing

@Suite("Programs: traits of a class")
struct ClassTraitProgramTests {
	static let alsoCases: [PrintedCase] = [
		PrintedCase(#"class P { method p { 1 } }; class A { also is P }; say A.p, ' ', A.^mro.raku"#, "1 (A, P, Any, Mu)\n"),
		PrintedCase(#"class P { method p { 1 } }; class A { method m { 2 }; also is P; method n { 3 } }; say A.p, A.m, A.n"#, "123\n"),
		PrintedCase(#"class P { }; class Q { }; class A is P { also is Q }; say A.^mro.raku"#, "(A, P, Q, Any, Mu)\n"),
		PrintedCase(#"role R { method r { 1 } }; class A { also does R }; say A.r, ' ', A ~~ R"#, "1 True\n"),
		PrintedCase(#"role R[$x] { method r { $x } }; class A { also does R[5] }; say A.r"#, "5\n"),
		PrintedCase(#"class A { also is rw; has $.x }; my $a = A.new; $a.x = 3; say $a.x"#, "3\n"),
		PrintedCase(#"class A { has $.x; also is rw }; my $a = A.new; $a.x = 3; say $a.x"#, "3\n"),
		PrintedCase(#"class Q { method m { 'Q' } }; class A { also hides Q; method m { 'A' ~ callsame().raku } }; say A.m"#, "ANil\n"),
		PrintedCase(#"class Q { also is hidden; method m { 'Q' } }; class A is Q { method m { 'A' ~ (callsame() // 'nil') } }; say A.m"#, "Anil\n"),
	]

	@Test("a trait written inside the body", arguments: ClassTraitProgramTests.alsoCases)
	func also(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let alsoFailureCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class P { }; also is P"#, "X::Comp::AdHoc", "Could not find target for 'also'"),
		RaisedCase(#"class P { }; class A { method m { also is P } }"#, "X::Comp::AdHoc", "Could not find target for 'also'"),
		// A routine is no target for a trait of a class.
		RaisedCase(#"sub f { also is rw; 5 }; say f()"#, "X::Comp::AdHoc", "Could not find target for 'also'"),
		RaisedCase(#"class A { also }"#, "X::Comp::AdHoc", "No valid trait found after 'also'"),
		RaisedCase(#"class A { also nosuch }"#, "X::Comp::AdHoc", "No valid trait found after 'also'"),
		RaisedCase(#"class A { also is Nowhere }"#, "X::Inheritance::UnknownParent", "'A' cannot inherit from 'Nowhere' because it is unknown."),
		RaisedCase(#"class P { }; class A is P { also is P }"#, "X::Comp::AdHoc", "Package 'A' already has parent 'P'"),
	]

	@Test("also without a target or a trait", arguments: ClassTraitProgramTests.alsoFailureCases)
	func alsoFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let writableCases: [PrintedCase] = [
		PrintedCase(#"class A is rw { has $.a; has @.b; has %.c }; my $o = A.new; $o.a = 1; $o.b = 1, 2; $o.c = (a => 1); say $o.a, ' ', $o.b.raku, ' ', $o.c.raku"#, "1 [1, 2] {:a(1)}\n"),
		PrintedCase(#"class A is rw { has $.e is readonly }; try A.new.e = 5; say $!.^name"#, "X::Assignment::RO\n"),
		// Each class keeps its own setting.
		PrintedCase(#"class A is rw { has $.a }; class B is A { has $.b }; my $o = B.new; $o.a = 1; say $o.a; try $o.b = 2; say $!.^name"#, "1\nX::Assignment::RO\n"),
		PrintedCase(#"class A { has $.a }; class B is A is rw { has $.b }; my $o = B.new; $o.b = 1; say $o.b; try $o.a = 2; say $!.^name"#, "1\nX::Assignment::RO\n"),
		// Attributes of a role follow the class it is composed into.
		PrintedCase(#"role R { has $.a }; class A does R is rw { has $.b }; my $o = A.new; $o.b = 1; $o.a = 2; say $o.a, $o.b"#, "21\n"),
		PrintedCase(#"role R is rw { has $.a }; class A does R { has $.b }; my $o = A.new; $o.a = 1; say $o.a; try $o.b = 2; say $!.^name"#, "1\nX::Assignment::RO\n"),
		PrintedCase(#"class A is rw { has $.a is rw }; my $o = A.new; $o.a = 1; say $o.a"#, "1\n"),
		// Methods written in the class stay as they are.
		PrintedCase(#"class A is rw { has $.x; method m { 5 } }; my $a = A.new; $a.x = 4; say $a.x; try A.new.m = 6; say $!.^name"#, "4\nX::Assignment::RO\n"),
		PrintedCase(#"class A is rw is rw { has $.a }; my $o = A.new; $o.a = 1; say $o.a"#, "1\n"),
		PrintedCase(#"class A is rw { has Int $.a }; try A.new.a = 'x'; say $!.^name"#, "X::TypeCheck::Assignment\n"),
	]

	@Test("is rw makes the public attributes writable", arguments: ClassTraitProgramTests.writableCases)
	func writable(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let writableClassAttributeCases: [PrintedCase] = [
		PrintedCase(#"class A is rw { has $x; my $.y = 3; method m { 5 } }; A.y = 4; say A.y; try A.new.m = 6; say $!.^name"#, "4\nX::Assignment::RO\n")
	]

	@Test("is rw makes a class attribute writable", arguments: ClassTraitProgramTests.writableClassAttributeCases)
	func writableClassAttribute(_ testCase: PrintedCase) {
		withKnownIssue("class attributes declared with my are not supported") {
			try expectListProgram(testCase)
		}
	}

	static let rolesAsParentCases: [PrintedCase] = [
		PrintedCase(#"role R { method r { 1 } }; class A is R { }; say A.r, ' ', A ~~ R, ' ', A.^mro.raku, ' ', A.^roles.raku"#, "1 True (A, R, Any, Mu) (R,)\n"),
		PrintedCase(#"role R { has $.z = 4 }; class A is R { method m { $.z } }; say A.new.m, ' ', A.^parents.raku"#, "4 (R,)\n"),
		PrintedCase(#"class P { }; role R is P { }; class A does R { }; say A.^mro.raku"#, "(A, P, Any, Mu)\n"),
		PrintedCase(#"role R { }; class A is R does R { }; say A.^mro.raku"#, "(A, R, Any, Mu)\n"),
	]

	@Test("a role named after is becomes a parent", arguments: ClassTraitProgramTests.rolesAsParentCases)
	func roleAsParent(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let parametricRoleAsParentCases: [PrintedCase] = [
		PrintedCase(#"role R[$x] { method r { $x } }; class A is R[3] { }; say A.r"#, "3\n")
	]

	@Test("a role with an argument named after is", arguments: ClassTraitProgramTests.parametricRoleAsParentCases)
	func parametricRoleAsParent(_ testCase: PrintedCase) {
		withKnownIssue("a class cannot inherit from a role with arguments") {
			try expectListProgram(testCase)
		}
	}

	static let hiddenCases: [PrintedCase] = [
		PrintedCase(#"class P { method m { 'P' } }; class Q is P is hidden { method m { 'Q' ~ callsame } }; class A is Q { method m { 'A' ~ callsame } }; say A.m, ' ', A.^mro.raku, ' ', A.^mro_unhidden.raku"#, "AP (A, Q, P, Any, Mu) (A, P, Any, Mu)\n"),
		PrintedCase(#"class P { method m { 'P' } }; class Q is P { method m { 'Q' } }; class A hides Q { method m { 'A' ~ callsame } }; say A.m, ' ', A.^mro.raku, ' ', A.^mro_unhidden.raku, ' ', A ~~ Q"#, "AP (A, Q, P, Any, Mu) (A, P, Any, Mu) True\n"),
		// An ordinary call still finds the methods of a hidden class.
		PrintedCase(#"class P { method m { 'P' } }; class Q is P is hidden { method m { 'Q' }; method n { 'n' } }; class A is Q { }; say A.m, A.n"#, "Qn\n"),
		PrintedCase(#"class Q is hidden { method m { 1 } }; class A is Q { method m { nextsame } }; say A.m.raku"#, "Nil\n"),
		// A method of a hidden class takes no unknown named argument.
		PrintedCase(#"class Q is hidden { method m($a) { 1 } }; try Q.m(1, :x); say $!.message"#, "Unexpected named argument 'x' passed\n"),
		PrintedCase(#"class Q is hidden { method m($a) { 1 } }; class B is Q { method m($a) { 2 } }; say B.m(1, :x)"#, "2\n"),
		PrintedCase(#"class P { method m($a) { 1 } }; class A hides P { method m($a) { 2 }; method n { 3 } }; say A.m(1, :x), A.n(:x)"#, "23\n"),
		PrintedCase(#"class Q { submethod BUILD { say 'Q' } }; class A hides Q { submethod BUILD { say 'A' } }; A.new"#, "Q\nA\n"),
	]

	@Test("hidden classes are passed over by redispatch", arguments: ClassTraitProgramTests.hiddenCases)
	func hidden(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let parentCases: [PrintedCase] = [
		PrintedCase(#"class A is ::("Int") { }; say A.^mro.raku"#, "(A, Int, Cool, Any, Mu)\n"),
		PrintedCase(#"constant C = Int; class A is C { }; say A.^mro.raku"#, "(A, Int, Cool, Any, Mu)\n"),
		PrintedCase(#"class A is Mu { }; say A.^mro.raku, ' ', A ~~ Any, ' ', A.new.^name"#, "(A, Mu) False A\n"),
		PrintedCase(#"class A is Any { }; say A.^mro.raku"#, "(A, Any, Mu)\n"),
		PrintedCase(#"class A is Cool { }; say A.^mro.raku"#, "(A, Cool, Any, Mu)\n"),
		PrintedCase(#"class P { }; grammar G is P { }; say G.^mro.raku"#, "(G, P, Any, Mu)\n"),
		PrintedCase(#"class P { }; class Q is P { }; class A is Q is P { }; say A.^mro.raku"#, "(A, Q, P, Any, Mu)\n"),
	]

	@Test("parents and the order they stand in", arguments: ClassTraitProgramTests.parentCases)
	func parents(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let parentFailureCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A is A { }"#, "X::Inheritance::SelfInherit", "'A' cannot inherit from itself."),
		RaisedCase(#"class A::B is A::B { }"#, "X::Inheritance::SelfInherit", "'A::B' cannot inherit from itself."),
		RaisedCase(#"role RA does RA { }"#, "X::InvalidType", "Invalid typename 'RA'"),
		RaisedCase(#"class A is Nowhere { }"#, "X::Inheritance::UnknownParent", "'A' cannot inherit from 'Nowhere' because it is unknown."),
		RaisedCase(#"class A is ::Nowhere { }"#, "X::Inheritance::UnknownParent", "'A' cannot inherit from 'Nowhere' because it is unknown."),
		RaisedCase(#"class A is Nowhere::Too { }"#, "X::Inheritance::UnknownParent", "'A' cannot inherit from 'Nowhere::Too' because it is unknown."),
		RaisedCase(#"class A is nosuchtrait { }"#, "X::Inheritance::UnknownParent", "'A' cannot inherit from 'nosuchtrait' because it is unknown."),
		RaisedCase(#"class A is readonly { }"#, "X::Inheritance::UnknownParent", "'A' cannot inherit from 'readonly' because it is unknown."),
		RaisedCase(#"class D is C { }; class C { }"#, "X::Inheritance::UnknownParent", nil),
		RaisedCase(#"class A does Nowhere { }"#, "X::InvalidType", "Invalid typename 'Nowhere'"),
		RaisedCase(#"class A hides Nowhere { }"#, "X::InvalidType", "Invalid typename 'Nowhere'"),
		RaisedCase(#"class P { }; class A does P { }"#, "X::Composition::NotComposable", "P is not composable, so A cannot compose it"),
		RaisedCase(#"class P { }; class A is P is P { }"#, "X::Comp::AdHoc", "Package 'A' already has parent 'P'"),
		RaisedCase(#"class P { }; role R is P { }; class A is P does R { }"#, "X::Comp::AdHoc", "Package 'A' already has parent 'P'"),
		RaisedCase(#"class P { }; class A hides P is P { }"#, "X::Comp::AdHoc", "Package 'A' already has parent 'P'"),
		RaisedCase(#"class P { }; class Q is P { }; class A is P is Q { }"#, "X::Comp::AdHoc", "Could not build C3 linearization: ambiguous hierarchy"),
		RaisedCase(#"subset S of Int; class A is S { }"#, "X::Inheritance::Unsupported", "S does not support inheritance, so A cannot inherit from it"),
		RaisedCase(#"enum E <p q>; class A is E { }"#, "X::Inheritance::Unsupported", "E does not support inheritance, so A cannot inherit from it"),
		RaisedCase(#"module M { }; class A is M { }"#, "X::Inheritance::Unsupported", "M does not support inheritance, so A cannot inherit from it"),
		RaisedCase(#"package K { }; class A is K { }"#, "X::Inheritance::Unsupported", "K does not support inheritance, so A cannot inherit from it"),
		RaisedCase(#"class A is int { }"#, "X::Inheritance::Unsupported", "int does not support inheritance, so A cannot inherit from it"),
		RaisedCase(#"class A is Int:D { }"#, "X::Inheritance::Unsupported", "Int:D does not support inheritance, so A cannot inherit from it"),
		RaisedCase(#"role R { method r { ... } }; class A is R { method r { 2 } }"#, "X::Comp::AdHoc", "Class A can't pun role R because it has required methods: r. Did you mean to use \"does\" instead?"),
		RaisedCase(#"class A is 5 { }"#, "X::Comp::AdHoc", "Invalid name"),
	]

	@Test("parents that are refused", arguments: ClassTraitProgramTests.parentFailureCases)
	func parentFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let selfInheritCases: [PrintedCase] = [
		// Only the words are fixed for a class completing its own stub.
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { ... }; class A is A { }}; say $!.message.contains('cannot inherit from itself')"#, "True\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { also is A }}; say $!.message.contains('cannot inherit from itself')"#, "True\n"),
	]

	@Test("a class cannot inherit from itself from inside", arguments: ClassTraitProgramTests.selfInheritCases)
	func selfInherit(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A is A { }}; say $!.^name, ' ', $!.name"#, "X::Inheritance::SelfInherit A\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A is Nowhere { }}; say $!.child, ' ', $!.parent"#, "A Nowhere\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A does Nowhere { }}; say $!.typename"#, "Nowhere\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{subset S of Int; class A is S { }}; say $!.child-typename"#, "A\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class P { }; class A does P { }}; say $!.target-name"#, "A\n"),
	]

	@Test("the errors about parents carry their fields", arguments: ClassTraitProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let lostParentCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{subset S of Int; class A is S { }}; say $!.parent.^name"#, "S\n")
	]

	@Test("the parent carried by an error is a subset of the failed text", arguments: ClassTraitProgramTests.lostParentCases)
	func lostParent(_ testCase: PrintedCase) {
		withKnownIssue("a subset declared by a text that does not compile is not kept") {
			try expectListProgram(testCase)
		}
	}
}
