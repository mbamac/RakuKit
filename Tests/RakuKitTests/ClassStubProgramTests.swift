// Stubbed classes as whole programs: a later definition completes the stub in
// place, traits of the stub stay, the places where a stub may not stand (as a
// parent, as a composed role) and the report of what was never defined.
//
// Expected values come from running the language; where the language loses
// data or methods on completion, the program keeps them.

import Testing

@Suite("Programs: completing a stubbed class")
struct ClassStubProgramTests {
	static let completionCases: [PrintedCase] = [
		PrintedCase(#"class A { ... }; my $t = A; class A { method m { 1 } }; say $t === A, ' ', $t.m"#, "True 1\n"),
		PrintedCase(#"class A { ... }; sub f(A $x) { $x.m }; class A { method m { 7 } }; say f(A.new)"#, "7\n"),
		PrintedCase(#"my class A { ... }; my A $v; class B { has A $.a }; my class A { method m { 7 } }; say B.new(a => A.new).a.m, ' ', $v.^name"#, "7 A\n"),
		PrintedCase(#"class A { ... }; class A { ... }; class A { method m { 1 } }; say A.m"#, "1\n"),
		PrintedCase(#"class A {   ...   }; class A { method m { 1 } }; say A.m"#, "1\n"),
		PrintedCase(#"class A { ...; }; class A { method m { 1 } }; say A.m"#, "1\n"),
		PrintedCase(#"class A { ... }; say A.new.^name; class A { }"#, "A\n"),
		PrintedCase(#"class A::B { ... }; class A::B { method m { 3 } }; say A::B.m"#, "3\n"),
		// Traits of the stub stay and add to those of the definition.
		PrintedCase(#"class P { method p { 5 } }; class A is P { ... }; class A { method m { 1 } }; say A.p, ' ', A.^parents.raku"#, "5 (P,)\n"),
		PrintedCase(#"class P { }; class Q { }; class A is P { ... }; class A is Q { method m { 1 } }; say A.^mro.raku"#, "(A, P, Q, Any, Mu)\n"),
		PrintedCase(#"role R { method r { 6 } }; class A does R { ... }; class A { method m { 1 } }; say A.r, ' ', A.^roles.raku"#, "6 (R,)\n"),
		PrintedCase(#"class A is rw { ... }; class A { has $.x }; my $a = A.new; $a.x = 3; say $a.x"#, "3\n"),
		// The version and the authority, from the stub or from the definition.
		PrintedCase(#"class A:ver<1.0> { ... }; class A:ver<2.0> { method m { 3 } }; say A.^ver"#, "v1.0\n"),
		PrintedCase(#"class A { ... }; class A:ver<2.0>:auth<me> { method m { 3 } }; say A.^ver, ' ', A.^auth"#, "v2.0 me\n"),
		PrintedCase(#"class A:auth<you> { ... }; class A:ver<3> { }; say A.^ver, ' ', A.^auth"#, "v3 you\n"),
		// A stub of one kind completed by another kind of declaration.
		PrintedCase(#"module A { ... }; class A { method m { 4 } }; say A.m, ' ', A.new.m"#, "4 4\n"),
		PrintedCase(#"package A { ... }; class A { method m { 5 } }; say A.m, ' ', A.new.m"#, "5 5\n"),
		PrintedCase(#"class A { ... }; grammar A { token TOP { a } }; say A.^mro.map(*.^name).grep('Grammar').elems, ' ', A.parse('a').Str"#, "1 a\n"),
		PrintedCase(#"package A { our $x = 3 }; class A { method m { 1 } }; say A.m, ' ', $A::x"#, "1 3\n"),
		// Where the completion may stand.
		PrintedCase(#"{ class A { ... }; class A { method m { 1 } } }; say A.m"#, "1\n"),
		PrintedCase(#"{ my class A { ... }; my class A { method m { 1 } }; say A.m }"#, "1\n"),
		PrintedCase(#"class A { ... }; { class A { method m { 1 } } }; say A.m"#, "1\n"),
		PrintedCase(#"my class A { ... }; { class A { method m { 1 } }; say A.m }"#, "1\n"),
		// Stubs only at the end of the unit: a use in between is fine.
		PrintedCase(#"class A { ... }; class B { method f { A.m } }; class A { method m { 'late' } }; say B.f"#, "late\n"),
		PrintedCase(#"role R { ... }; say R.^name"#, "R\n"),
	]

	@Test("a definition fills the type the stub made", arguments: ClassStubProgramTests.completionCases)
	func completion(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let packageCompletionCases: [PrintedCase] = [
		PrintedCase(#"class A { ... }; module A { our sub m { 1 } }; say A::m(), ' ', A.HOW.^name"#, "1 Perl6::Metamodel::ClassHOW\n"),
		PrintedCase(#"class A { ... }; package A { our sub m { 1 } }; say A::m(), ' ', A.HOW.^name"#, "1 Perl6::Metamodel::ClassHOW\n"),
	]

	@Test("a stubbed class completed by a module or a package", arguments: ClassStubProgramTests.packageCompletionCases)
	func packageCompletion(_ testCase: PrintedCase) {
		withKnownIssue("a module or a package does not complete a stubbed class") {
			try expectListProgram(testCase)
		}
	}

	// Anything beside the stub makes an ordinary body: the class is complete
	// and the stub runs when the body does.
	static let bodyCases: [RaisedCase] = [
		RaisedCase(#"class A { ... ; method z { 9 } }; say 1"#, "X::StubCode", "Stub code executed"),
		RaisedCase(#"class A { method z { 9 }; ... }; say 1"#, "X::StubCode", "Stub code executed"),
		RaisedCase(#"class A { { ... } }; say 1"#, "X::StubCode", "Stub code executed"),
		RaisedCase(#"class A { !!! "text" }; say 1"#, "X::StubCode", "text"),
		RaisedCase(#"class A { ... "text" }; class A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
	]

	@Test("a body with a text or with more than a stub is not a stub", arguments: ClassStubProgramTests.bodyCases)
	func ordinaryBody(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let stubbedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { ... }; class B { ... }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A\n    B"),
		RaisedCase(#"class A { ... }; my class Z { ... }; class B { ... }; class Z { }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A\n    B"),
		RaisedCase(#"class A { !!! }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A"),
		RaisedCase(#"class A { ??? }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A"),
		RaisedCase(#"class A { … }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A"),
		RaisedCase(#"{ class A { ... } }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A"),
		RaisedCase(#"sub f { my class A { ... } }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A"),
		RaisedCase(#"module M { class A { ... } }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A"),
		RaisedCase(#"module A { ... }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A"),
		RaisedCase(#"package A { ... }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A"),
		RaisedCase(#"anon class A { ... }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A"),
		RaisedCase(#"class { ... }"#, "X::Package::Stubbed", nil),
		RaisedCase(#"say 'x'; class A { ... }; { my class A { method m { 1 } } }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A"),
		RaisedCase(#"use MONKEY-SEE-NO-EVAL; class A { ... }; EVAL 'class A { method m { 1 } }'"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A"),
		RaisedCase(#"class A { ... }; subset A of Int"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A"),
		RaisedCase(#"say 'x'; class A { ... }; role A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"say 'x'; role A { ... }; class A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"module A { our $x = 3 }; class A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"class P { }; class A is P { ... }; class A is P { }"#, "X::Comp::AdHoc", "Package 'A' already has parent 'P'"),
	]

	@Test("what was stubbed and never defined is reported when the unit ends", arguments: ClassStubProgramTests.stubbedCases)
	func stubbed(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let parentCases: [RaisedCase] = [
		RaisedCase(#"class A { ... }; class B is A { }; class A { }"#, "X::Inheritance::NotComposed", "'B' cannot inherit from 'A' because 'A' isn't composed yet (maybe it is stubbed)"),
		RaisedCase(#"class A { ... }; class B is A { }"#, "X::Inheritance::NotComposed", "'B' cannot inherit from 'A' because 'A' isn't composed yet (maybe it is stubbed)"),
		RaisedCase(#"class A { ... }; class B { also is A }; class A { }"#, "X::Inheritance::NotComposed", "'B' cannot inherit from 'A' because 'A' isn't composed yet (maybe it is stubbed)"),
		RaisedCase(#"class A { ... }; class B is A { ... }; class A { }; class B { }"#, "X::Inheritance::NotComposed", "'B' cannot inherit from 'A' because 'A' isn't composed yet (maybe it is stubbed)"),
		RaisedCase(#"class A { class B is A { } }"#, "X::Inheritance::NotComposed", "'A::B' cannot inherit from 'A' because 'A' isn't composed yet (maybe it is stubbed)"),
		RaisedCase(#"class A { ... }; class B does A { }; class A { }"#, "X::Composition::NotComposable", "A is not composable, so B cannot compose it"),
		RaisedCase(#"role R { ... }; say R.new"#, "X::Role::Parametric::NoSuchCandidate", nil),
		RaisedCase(#"role R { ... }; class B does R { }"#, "X::Role::Parametric::NoSuchCandidate", nil),
	]

	@Test("a stub is no parent and no role to compose", arguments: ClassStubProgramTests.parentCases)
	func parents(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { ... }; class B { ... }}; say $!.^name, ' ', $!.packages.join(',')"#, "X::Package::Stubbed A,B\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { ... }; class B is A { }; class A { }}; say $!.^name, ' ', $!.child-name, ' ', $!.parent-name"#, "X::Inheritance::NotComposed B A\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { ... }; class B does A { }; class A { }}; say $!.^name, ' ', $!.target-name"#, "X::Composition::NotComposable B\n"),
	]

	@Test("the errors about stubs carry the names", arguments: ClassStubProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
