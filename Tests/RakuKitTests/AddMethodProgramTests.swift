// `.^add_method` on a composed class: who sees the method, what a role does
// with it, built-in types, a place of a call that already ran, and what is a
// duplicate. Every case runs in an interpreter of its own, so a method added
// to a built-in type stays there.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: a method added to a class")
struct AddMethodToClassProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { }; my $o = A.new; A.^add_method("m", method () { "M" }); say $o.m, A.m, A.new.m"#, "MMM\n"),
		PrintedCase(#"class A { }; class B is A { }; my $o = B.new; A.^add_method("m", method () { self.^name }); say $o.m, B.m"#, "BB\n"),
		PrintedCase(#"class A { method m { "A" } }; class B is A { }; my $o = B.new; B.^add_method("m", method () { "B" ~ callsame }); say $o.m, A.new.m"#, "BAA\n"),
		PrintedCase(#"class A { }; my $n = "m"; A.^add_method("m", method () { "M" }); say A."$n"(), A.?m, (A.new, A.new)».m.join"#, "MMMM\n"),
		PrintedCase(#"class A { }; A.^add_method("m", method () { "M" }); say A.^can("m").elems, A.^lookup("m").name ne "nothing", " ", A.^methods.grep({ .name eq "m" || .name eq "<anon>" || .name eq "" }).elems > 0"#, "1True True\n"),
		PrintedCase(#"class A { }; A.^add_method("m", method () { "M" }); say (A.new but role { }).m"#, "M\n"),
		// `add_method` gives the method it added.
		PrintedCase(#"class A { }; my $r = A.^add_method("m", method () { "M" }); say $r ~~ Method, " ", $r(A)"#, "True M\n"),
		// A place of a call that already ran sees the new method.
		PrintedCase(#"class P { method m { "P" } }; class A is P { }; sub call($o) { $o.m }; print call(A.new); A.^add_method("m", method () { "A" }); print call(A.new)"#, "PA"),
		PrintedCase(#"class A { }; sub call($o) { $o.?m // "-" }; print call(A.new); A.^add_method("m", method () { "A" }); print call(A.new)"#, "-A"),
		PrintedCase(#"class A { method FALLBACK($n) { "F" } }; sub call($o) { $o.m }; print call(A.new); A.^add_method("m", method () { "A" }); print call(A.new)"#, "FA"),
		PrintedCase(#"class A { }; sub call($o) { ?$o }; print call(A.new), " "; A.^add_method("Bool", method () { False }); say call(A.new)"#, "True False\n"),
		PrintedCase(#"class A { }; sub call($o) { "$o".starts-with("A<") }; print call(A.new), " "; A.^add_method("Str", method () { "s" }); say "" ~ A.new"#, "True s\n"),
		PrintedCase(#"class A { }; A.^add_method("ACCEPTS", method ($x) { $x == 1 }); say 1 ~~ A.new, 2 ~~ A.new"#, "TrueFalse\n"),
		PrintedCase(#"class A { }; A.^add_method("FALLBACK", method ($n) { "F $n" }); say A.new.zz"#, "F zz\n"),
		PrintedCase(#"class A { }; A.^add_method("z", submethod () { "s" }); say A.z"#, "s\n"),
		PrintedCase(#"class A { }; A.^add_method("z", -> $self, $x { "$x" }); A.^add_method("y", sub ($self) { "y" }); say A.z(2), A.y"#, "2y\n"),
		// The code keeps its own name.
		PrintedCase(#"class A { }; sub foo($self) { "s" }; A.^add_method("bar", &foo); say A.^lookup("bar").name"#, "foo\n"),
	]

	@Test("objects, subclasses and places of calls", arguments: AddMethodToClassProgramTests.cases)
	func added(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"class A { method m { } }; A.^add_method("m", method () { })"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"class A { has $.x }; A.^add_method("x", method () { })"#, "X::Method::Duplicate", nil),
		RaisedCase(#"class A { multi method m(Int) { } }; A.^add_method("m", method () { })"#, "X::Method::Duplicate", nil),
		RaisedCase(#"class A { }; A.^add_method("m", method () { }); A.^add_method("m", method () { })"#, "X::Method::Duplicate", nil),
		RaisedCase(#"class A { }; A.^add_method("m", A.^can("new")); A.m"#, "X::Method::NotFound", nil),
		RaisedCase(#"class B { method m { "B" } }; class A { }; A.^add_method("m", B.^lookup("m")); A.m"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"subset S of Int; S.^add_method("m", method () { })"#, "X::Method::NotFound", nil),
		RaisedCase(#"module M { }; M.^add_method("m", method () { })"#, "X::Method::NotFound", nil),
	]

	@Test("duplicates and places a method cannot go", arguments: AddMethodToClassProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a method added to a built-in type")
struct AddMethodToBuiltinProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"Int.^add_method("double", method () { self * 2 }); say 4.double, " ", (2 ** 70).double, " ", True.double"#, "8 2361183241434822606848 2\n"),
		PrintedCase(#"Int.^add_method("d", method () { self + 1 }); my int $n = 4; say $n.d"#, "5\n"),
		PrintedCase(#"Cool.^add_method("tw", method () { self ~ self }); say "a".tw, 1.tw"#, "aa11\n"),
		PrintedCase(#"Any.^add_method("hi", method () { "hi" }); class A { }; say A.hi, 3.hi"#, "hihi\n"),
		PrintedCase(#"sub call($x) { $x.?extra // "-" }; print call(1.5); Rat.^add_method("extra", method () { "E" }); print call(1.5)"#, "-E"),
		PrintedCase(#"Str.^add_method("abs", method () { "S" }); say "5".abs"#, "S\n"),
		PrintedCase(#"enum E <a b>; E.^add_method("z", method () { "z" }); say a.z"#, "z\n"),
	]

	@Test("values of the type and of its subtypes", arguments: AddMethodToBuiltinProgramTests.cases)
	func builtin(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"Int.^add_method("abs", method () { })"#, "X::Method::Duplicate", nil)
	]

	@Test("a method the type has", arguments: AddMethodToBuiltinProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a method added to a role")
struct AddMethodToRoleProgramTests {
	// A class of the same text is composed before the program runs, so the
	// classes composed afterwards are those of an `EVAL`.
	static let cases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; role R { }; R.^candidates[0].^add_method("m", method () { "M" }); say EVAL q[class C does R { }; C.m]"#, "M\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; role R { }; class C does R { }; R.^candidates[0].^add_method("m", method () { "M" }); say EVAL(q[class D does R { }; D.m]), " ", (try C.m).defined"#, "M False\n"),
		// A role with one candidate takes the method through its group.
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; role R { }; R.^add_method("m", method () { "M" }); say EVAL q[class C does R { }; C.m]"#, "M\n"),
	]

	@Test("classes composed afterwards get it", arguments: AddMethodToRoleProgramTests.cases)
	func role(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
