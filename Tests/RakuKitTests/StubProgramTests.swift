// Stubs: `...`, `!!!` and `???`, their texts, routines declared again after a
// stub, and stubs called while compiling.
//
// Expected values come from running the language; where an exception given to
// a stub lends it its text, the program follows its own rule.

import RakuKit
import Testing

@Suite("Programs: stubs")
struct StubProgramTests {
	static let failingCases: [PrintedCase] = [
		PrintedCase(#"sub f { ... }; my $r = f(); say $r.^name, " ", $r.defined, " ", $r.exception.message"#, "Failure False Stub code executed\n"),
		PrintedCase(#"sub f { ... "not yet" }; my $r = f(); say $r.exception.message, " ", $r.exception.^name"#, "not yet X::StubCode\n"),
		PrintedCase(#"sub f { … }; say f().exception.^name"#, "X::StubCode\n"),
		PrintedCase(#"sub f { ...; 5 }; say f().exception.^name"#, "X::StubCode\n"),
		PrintedCase(#"sub f(--> Int) { ... }; say f().^name"#, "Failure\n"),
		PrintedCase(#"sub f { ... "a", "b", 3 }; say f().exception.message"#, "a\n"),
		PrintedCase(#"try { ... }; say $!.^name"#, "X::StubCode\n"),
		PrintedCase(#"try { !!! "x" }; say $!.^name, " ", $!.message"#, "X::StubCode x\n"),
		PrintedCase(#"sub f { !!! "boom" }; try f(); say $!.message"#, "boom\n"),
		PrintedCase(#"sub f { !!! "a", "b" }; try f(); say $!.message"#, "a\n"),
		PrintedCase(#"sub f { !!! X::AdHoc.new(:payload("mine")) }; try f(); say $!.message"#, "mine\n"),
		PrintedCase(#"say X::StubCode.new.message, "|", X::StubCode.new(message => "q").message"#, "Stub code executed|q\n"),
		PrintedCase(#"class C { method m { ... } }; say C.m.exception.^name"#, "X::StubCode\n"),
		PrintedCase(#"class C { method m { ... } }; class D is C { method m { 5 } }; say D.m"#, "5\n"),
		PrintedCase(#"role R { method m { ... } }; class C does R { method m { 6 } }; say C.m"#, "6\n"),
		PrintedCase(#"multi f(Int $x) { ... }; multi f(Str $x) { 1 }; say f(1).exception.^name, " ", f("a")"#, "X::StubCode 1\n"),
	]

	@Test("a stub gives a Failure or throws with its text", arguments: StubProgramTests.failingCases)
	func failing(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let yadaCases: [PrintedCase] = [
		PrintedCase(#"sub f { ... }; say &f.yada, " ", (sub { !!! }).yada, " ", (sub { 1 }).yada, " ", (sub { ...; 1 }).yada, " ", (sub { ... "x" }).yada"#, "True True False False True\n"),
		PrintedCase(#"sub f { ... }; say &f.raku"#, "sub f { ... }\n"),
	]

	@Test("a routine whose whole body is a stub says so", arguments: StubProgramTests.yadaCases)
	func yada(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let redefineCases: [PrintedCase] = [
		PrintedCase(#"sub f { ... }; sub f { 42 }; say f()"#, "42\n"),
		PrintedCase(#"sub f { !!! }; sub f { 42 }; say f()"#, "42\n"),
		PrintedCase(#"sub f { ??? }; sub f { 42 }; say f()"#, "42\n"),
		PrintedCase(#"sub f { ... "text" }; sub f { 42 }; say f()"#, "42\n"),
		PrintedCase(#"sub f($x) { ... }; sub f($x, $y) { 42 }; say f(1, 2)"#, "42\n"),
		PrintedCase(#"sub f { ... }; sub f { ... }; say f().^name"#, "Failure\n"),
		PrintedCase(#"sub f { ... }; my $r = f(); sub f { 42 }; say $r"#, "42\n"),
		PrintedCase(#"class C { ... }; class C { method m { 1 } }; say C.m"#, "1\n"),
		PrintedCase(#"sub f { ... }; { sub f { 7 }; say f() }"#, "7\n"),
		PrintedCase(#"sub f { ... }; sub f { !!! }; sub f { 2 }; say f()"#, "2\n"),
		PrintedCase(#"class C { ... }; class C { ... }; class C { }; say 1"#, "1\n"),
		PrintedCase(#"my class C { ... }; { class C { } }; say 1"#, "1\n"),
		PrintedCase(#"grammar G { ... }; grammar G { token TOP { a } }; say G.parse('a').Str"#, "a\n"),
		// A role that is only stubbed is no error.
		PrintedCase(#"role R { ... }; say 'x'"#, "x\n"),
	]

	@Test("a stub can be declared again, and the last definition counts", arguments: StubProgramTests.redefineCases)
	func redefine(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let beginCases: [PrintedCase] = [
		PrintedCase(#"my $r; sub f { ... }; BEGIN { $r = f().exception.^name }; sub f { 42 }; say $r; say f()"#, "X::StubCode\n42\n"),
		PrintedCase(#"sub f { !!! "early" }; my $r; BEGIN { try f(); $r = $!.message }; sub f { 1 }; say $r"#, "early\n"),
		PrintedCase(#"sub g { 9 }; my $r; BEGIN { $r = g() }; say $r"#, "9\n"),
	]

	@Test("BEGIN sees the routine as it is at that point", arguments: StubProgramTests.beginCases)
	func begin(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let beginClassCases: [PrintedCase] = [
		PrintedCase(#"class C { }; BEGIN say C.^name"#, "C\n")
	]

	@Test("BEGIN sees the class declared before it", arguments: StubProgramTests.beginClassCases)
	func beginClass(_ testCase: PrintedCase) {
		withKnownIssue("BEGIN does not see the classes of its unit") {
			try expectListProgram(testCase)
		}
	}

	static let throwingCases: [RaisedCase] = [
		RaisedCase(#"sub f { !!! "text" }; f()"#, "X::StubCode", "text"),
		RaisedCase(#"sub f { ... }; f(); say 5"#, "X::StubCode", "Stub code executed"),
		RaisedCase(#"sub f { !!! }; f(); say 5"#, "X::StubCode", "Stub code executed"),
		RaisedCase(#"sub f { ... }; say f() + 1"#, "X::StubCode", nil),
		RaisedCase(#"use fatal; sub f { ... }; f(); say 5"#, "X::StubCode", nil),
		RaisedCase(#"say 'x'; sub f { 42 }; sub f { ... }"#, "X::Redeclaration", nil),
		RaisedCase(#"say 'x'; sub f { ...; 1 }; sub f { 42 }"#, "X::Redeclaration", nil),
		RaisedCase(#"say 'x'; class C { ... }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    C"),
		RaisedCase(#"say 'x'; grammar G { ... }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    G"),
		RaisedCase(#"say 'x'; class A::B { ... }"#, "X::Package::Stubbed", "The following packages were stubbed but not defined:\n    A::B"),
		RaisedCase(#"say 'x'; class C { }; class C { ... }"#, "X::Redeclaration", "Redeclaration of symbol 'C'."),
		RaisedCase(#"say 'x'; class C { ... "t" }; class C { }"#, "X::Redeclaration", "Redeclaration of symbol 'C'."),
		RaisedCase(#"say 'x'; role R { method m { ... } }; class C does R { }"#, "X::Comp::AdHoc", "Method 'm' must be implemented by C because it is required by roles: R."),
	]

	@Test("stubs that end the program", arguments: StubProgramTests.throwingCases)
	func throwing(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let warningCases: [PrintedCase] = [
		PrintedCase(#"sub f { ??? }; say f().raku"#, "0\n"),
		PrintedCase(#"sub f { ??? "careful" }; f(); say 5"#, "5\n"),
		PrintedCase(#"sub f { ???; 5 }; say f()"#, "5\n"),
		PrintedCase(#"sub f { ??? "a", 5 }; f(); say 1"#, "1\n"),
	]

	static let warningTexts = ["Stub code executed", "careful", "Stub code executed", "a"]

	@Test("??? warns and goes on", arguments: zip(StubProgramTests.warningCases, StubProgramTests.warningTexts))
	func warning(_ testCase: PrintedCase, _ text: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)")
		#expect(host.errors.text.contains(text), "\(host.errors.text.debugDescription)")
	}
}
