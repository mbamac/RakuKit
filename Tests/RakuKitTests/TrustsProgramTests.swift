// `trusts`: who may call a private method of another type.
//
// Expected values come from running the language; where the program takes
// another way than a defect of it, the program follows its own rule. Long
// messages are compared with their lines joined.

import RakuKit
import Testing

@Suite("Programs: trusts")
struct TrustsProgramTests {
	static let trustedCases: [PrintedCase] = [
		// An object of a subclass is a good invocant.
		PrintedCase(#"class B { ... }; class A { trusts B; method !p { "p" ~ self.^name } }; class B { method m($o) { $o!A::p } }; class C is A { }; say B.m(A), ' ', B.m(C)"#, "pA pC\n"),
		PrintedCase(#"class B { ... }; class A { method !p { "p" }; trusts B }; class B { method m($o) { $o!A::p } }; say B.m(A)"#, "p\n"),
		PrintedCase(#"class B { ... }; class A { trusts B; method !p($x, :$y) { "p$x$y" } }; class B { method m($o) { ($o!A::p(1, :y(2)), ($o!A::p: 3, :y(4))).join(' ') } }; say B.m(A)"#, "p12 p34\n"),
		PrintedCase(#"class B { ... }; class A { trusts B; method !p { 1 } }; class B { sub f($o) { $o!A::p }; method m($o) { f($o) }; method n($o) { ($o,).map({ $_!A::p }).List.raku } }; say B.m(A), ' ', B.n(A)"#, "1 (1,)\n"),
		PrintedCase(#"class B { ... }; class C { ... }; class A { trusts B; trusts C; method !p { 1 } }; class B { method m($o) { $o!A::p } }; class C { method m($o) { $o!A::p } }; say B.m(A), C.m(A)"#, "11\n"),
		PrintedCase(#"class B { }; class A { trusts B; trusts B }; say 'ok'"#, "ok\n"),
		PrintedCase(#"class A { trusts A; method !p { 1 }; method m { self!A::p } }; say A.m"#, "1\n"),
		// The statement acts when it is compiled, wherever it stands.
		PrintedCase(#"class B { ... }; class A { if False { trusts B }; method !p { 1 } }; class B { method m($o) { $o!A::p } }; say B.m(A)"#, "1\n"),
		PrintedCase(#"class B { ... }; class A { method z { trusts B }; method !p { 1 } }; class B { method m($o) { $o!A::p } }; say B.m(A)"#, "1\n"),
		PrintedCase(#"class B { ... }; grammar A { trusts B; method !p { 1 } }; class B { method m($o) { $o!A::p } }; say B.m(A)"#, "1\n"),
		PrintedCase(#"subset S of Int; class A { trusts S }; say 'ok'"#, "ok\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class B { ... }; class A { trusts B; method !p { 1 } }; class B { method m($o) { EVAL '$o!A::p' } }; say B.m(A)"#, "1\n"),
		PrintedCase(#"class B { ... }; class A { trusts B; has $!x = 5; method !x is rw { $!x } }; class B { method m($o) { $o!A::x = 7; $o!A::x } }; say B.m(A.new)"#, "7\n"),
	]

	@Test("a trusted type calls a private method", arguments: TrustsProgramTests.trustedCases)
	func trusted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// `GLOBAL` is the code outside of every package.
	static let globalCases: [PrintedCase] = [
		PrintedCase(#"class A { trusts GLOBAL; method !p { "p" } }; say A!A::p, A.new!A::p, ' ', (A, A)»!A::p.raku"#, "pp (\"p\", \"p\")\n"),
		PrintedCase(#"class A { trusts GLOBAL; method !p { "p" } }; sub f($o) { $o!A::p }; my $c = { $_!A::p }; say f(A), $c(A)"#, "pp\n"),
		PrintedCase(#"class A { trusts GLOBAL; method !p($x) { "p$x" } }; say (A, A)»!A::p(3).raku, ' ', (A!A::p: 4)"#, "(\"p3\", \"p3\") p4\n"),
		PrintedCase(#"grammar G { trusts GLOBAL; method !p { "p" } }; say G!G::p"#, "p\n"),
		PrintedCase(#"module M { our class A { trusts GLOBAL; method !p { "p" } } }; say M::A!M::A::p"#, "p\n"),
		PrintedCase(#"module M { class A { trusts M; method !p { "p" } }; our sub f { A!A::p } }; say M::f()"#, "p\n"),
	]

	@Test("trusting the program and a module", arguments: TrustsProgramTests.globalCases)
	func global(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let bindingCases: [RaisedCase] = [
		RaisedCase(#"class B { ... }; class A { trusts B; method !p { } }; class B { method m($o) { $o!A::p } }; B.m(5)"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"class A { trusts GLOBAL; method !p { } }; (A, 5)»!A::p"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"class B { ... }; class A { trusts B }; class B { method m($o) { $o!A::nope } }; B.m(A)"#, "X::Method::NotFound", "No such private method '!nope' for invocant of type 'A'"),
		// Trust is for methods only.
		RaisedCase(#"class B { ... }; class A { trusts B; has $!x = 5 }; class B { method m($o) { $o!A::x } }; B.m(A.new)"#, "X::Method::NotFound", "No such private method '!x' for invocant of type 'A'"),
	]

	@Test("trust does not change what is found", arguments: TrustsProgramTests.bindingCases)
	func binding(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// The calling package and the method named in the call.
	static let distrustCases: [PrintedCase] = [
		PrintedCase(#"class A { method !p { } }; class B { method m($o) { $o!A::p } }"#, "B p A"),
		// The check comes before the method is looked for.
		PrintedCase(#"class A { }; class B { method m($o) { $o!A::nope } }"#, "B nope A"),
		// Exactly the trusted type: not a subclass, a nested class or a class
		// that does a trusted role.
		PrintedCase(#"class B { }; class A { trusts B; method !p { } }; class C is B { method m($o) { $o!A::p } }"#, "C p A"),
		PrintedCase(#"class B { ... }; class A { trusts B; method !p { } }; class B { class I { method m($o) { $o!A::p } } }"#, "B::I p A"),
		PrintedCase(#"role R { }; class A { trusts R; method !p { } }; class C does R { method m($o) { $o!A::p } }"#, "C p A"),
		// A subclass of the truster has methods of its own, not trusted.
		PrintedCase(#"class B { }; class A { trusts B; method !p { } }; class D is A { method !q { } }; class C { method m($o) { $o!D::q } }"#, "C q D"),
		PrintedCase(#"class B { ... }; class A { trusts B; method !p { } }; class D is A { method !q { } }; class B { method m($o) { $o!D::q } }"#, "B q D"),
		PrintedCase(#"class B { ... }; class A { trusts B; method !p { } }; class D is A { }; class B { method m($o) { $o!D::p } }"#, "B p D"),
		PrintedCase(#"class A { trusts GLOBAL; method !p { } }; class B { method m { A!A::p } }"#, "B p A"),
		PrintedCase(#"class A { trusts GLOBAL; method !p { } }; module M { our sub f { A!A::p } }"#, "M p A"),
		// A trusted role gives nothing: the call in its body is the role's.
		PrintedCase(#"class A { ... }; role R { method m($o) { $o!A::p } }; class A { trusts R; method !p { } }"#, "R p A"),
		PrintedCase(#"role R { ... }; class A { trusts R; method !p { } }; role R { method m($o) { $o!A::p } }"#, "R p A"),
		PrintedCase(#"class A { method !p { } }; class B { method m($o) { try $o!A::p; 3 } }"#, "B p A"),
		PrintedCase(#"class A { method !p { } }; class B { method m($o) { ($o,)»!A::p } }"#, "B p A"),
	]

	@Test("an untrusted caller is refused when it is compiled", arguments: TrustsProgramTests.distrustCases)
	func distrust(_ testCase: PrintedCase) throws {
		let parts = testCase.printed.split(separator: " ")
		let (caller, method, source) = (parts[0], parts[1], parts[2])
		let program = "use MONKEY-SEE-NO-EVAL; try EVAL Q{\(testCase.source)}; say $!.^name.split('+')[0]; say $!.calling-package, ' ', $!.method, ' ', $!.source-package; say $!.message.lines.join(' ')"
		try expectListProgram(PrintedCase(program, "X::Method::Private::Permission\n\(testCase.printed)\nCannot call private method '\(method)' on package '\(source)' because it does not trust the '\(caller)' package.\n"))
	}

	static let unqualifiedCases: [RaisedCase] = [
		// Trust is never used without the name of the type.
		RaisedCase(#"say 'x'; class B { ... }; class A { trusts B; method !p { } }; class B { method m($o) { $o!p } }"#, "X::Method::NotFound", "No such private method '!p' for invocant of type 'B'"),
		RaisedCase(#"say 'x'; class A { trusts GLOBAL; method !p { } }; A!p"#, "X::Method::Private::Unqualified", nil),
	]

	@Test("an unqualified call looks in the calling class", arguments: TrustsProgramTests.unqualifiedCases)
	func unqualified(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let targetCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { trusts Nowhere }"#, "X::Undeclared", "Type 'Nowhere' is not declared"),
		RaisedCase(#"say 'x'; trusts Int"#, "X::Comp::AdHoc", "Could not find target for 'trusts'"),
		RaisedCase(#"say 'x'; { trusts Int }"#, "X::Comp::AdHoc", "Could not find target for 'trusts'"),
		RaisedCase(#"say 'x'; sub f { trusts Int }"#, "X::Comp::AdHoc", "Could not find target for 'trusts'"),
		RaisedCase(#"say 'x'; module M { trusts Int }"#, "X::Comp::AdHoc", "Could not find target for 'trusts'"),
		RaisedCase(#"say 'x'; role R { trusts Int }"#, "X::Comp::AdHoc", "Could not find target for 'trusts'"),
		RaisedCase(#"say 'x'; class A { trusts; }"#, "X::Comp::AdHoc", "Whitespace required after keyword 'trusts'"),
		RaisedCase(#"say 'x'; class B { ... }; class C { ... }; class A { trusts B, C }"#, "X::Syntax::Confused", "Confused"),
	]

	@Test("trusts in a wrong place or form", arguments: TrustsProgramTests.targetCases)
	func target(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { trusts Nowhere }}; say $!.what, ' ', $!.symbol"#, "Type Nowhere\n")
	]

	@Test("the fields of an undeclared trusted type", arguments: TrustsProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases = [
		"class A { also trusts Int }",
		"class A trusts Int { }",
	]

	@Test("trusts is a statement of the body only", arguments: TrustsProgramTests.refusedCases)
	func refused(_ source: String) throws {
		try expectNotCompiled(source)
	}
}
