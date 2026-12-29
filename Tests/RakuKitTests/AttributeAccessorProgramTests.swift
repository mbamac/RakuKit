// Accessors of positional and associative attributes used from outside, mutators
// written by hand, what a `$.x` accessor does not allow, `push` that checks all
// values first, and a role put on the container of an attribute with `does`.

import RakuKit
import Testing

@Suite("Programs: the accessor of @. and %. gives the container itself")
struct AttributeContainerAccessorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has @.a; has %.h }; my $o = A.new(a => (1, 2)); $o.a = 4, 5; $o.h = a => 1; say $o.raku"#, "A.new(a => [4, 5], h => {:a(1)})\n"),
		PrintedCase(#"class A { has @.a }; my $o = A.new(a => (1, 2)); $o.a[0] = 9; $o.a.push(3); say $o.a"#, "[9 2 3]\n"),
		PrintedCase(#"class A { has @.a }; my $o = A.new(a => (1, 2)); my @b := $o.a; @b[0] = 9; say $o.a"#, "[9 2]\n"),
		PrintedCase(#"class A { has @.a }; my $o = A.new(a => (1, 2)); $o.a .= reverse; say $o.a; $o.a ,= 3; say $o.a.elems"#, "[2 1]\n2\n"),
		PrintedCase(#"class A { has @.a }; my $o = A.new(a => (1, 2)); $o.a = Nil; say $o.a; $o.a = Empty; say $o.a"#, "[(Any)]\n[]\n"),
		PrintedCase(#"class A { has %.h }; my $o = A.new; $o.h<a><b> = 5; say $o.h; $o.h = b => 1; $o.h = {c => 2}; say $o.h"#, "{a => {b => 5}}\n{c => 2}\n"),
		PrintedCase(#"class A { has @.a is rw }; my $o = A.new; $o.a = 4, 5; say $o.a, " ", A.^lookup("a").rw"#, "[4 5] True\n"),
		PrintedCase(#"class A { has @.a is readonly }; my $o = A.new; $o.a = 4, 5; say $o.a, " ", A.^lookup("a").rw"#, "[4 5] False\n"),
		PrintedCase(#"class A { has Int @.a }; my $o = A.new(a => (1, 2)); try { $o.a = "x", }; say $!.^name; say $o.a; try { $o.a = 3, "x" }; say $!.^name; say $o.a"#, "X::TypeCheck::Assignment\n[1 2]\nX::TypeCheck::Assignment\n[1 2]\n"),
		PrintedCase(#"class A { has &.c is rw }; my $o = A.new; $o.c = { 5 }; say $o.c.()"#, "5\n"),
		PrintedCase(#"class A { has @.a; has %.h; method s { @.a = 4, 5; %.h = a => 1; self } }; say A.new.s.raku"#, "A.new(a => [4, 5], h => {:a(1)})\n"),
		PrintedCase(#"class A { has $.a is rw; method s { $.a = 5; self } }; say A.new.s.a"#, "5\n"),
		PrintedCase(#"class A { has $.a }; my $o = A.new(a => [1, 2]); $o.a[0] = 9; say $o.a"#, "[9 2]\n"),
		// The sigil of the accessor gives the context.
		PrintedCase(#"class A { has $.a; method l { @.a }; method h { %.a } }; say A.new(a => (1, 2)).l.raku; say A.new(a => (b => 1)).h.raku"#, "(1, 2)\n{:b(1)}\n"),
		PrintedCase(#"class A { has @.a; method s { $.a } }; say A.new(a => (1, 2)).s.raku"#, "$[1, 2]\n"),
	]

	@Test("assigning and mutating works without is rw", arguments: AttributeContainerAccessorProgramTests.cases)
	func container(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"class A { has $.a }; A.new(a => 5).a = 6"#, "X::Assignment::RO", "Cannot modify an immutable Int (5)"),
		RaisedCase(#"class A { has $.a }; A.new.a = 6"#, "X::Assignment::RO", "Cannot modify an immutable 'Any' type object"),
		RaisedCase(#"class A { has $.a }; A.new.a //= 6"#, "X::Assignment::RO", "Cannot modify an immutable 'Any' type object"),
		RaisedCase(#"class A { has $.a; method s { $.a = 5 } }; A.new.s"#, "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RaisedCase(#"say 'x'; class A { has $.a }; A.new(a => 5).a := 6"#, "X::Bind", "Cannot use bind operator with this left-hand side"),
		RaisedCase(#"say 'x'; class A { has $.a; method s { $.a := 6 } }"#, "X::Bind", "Cannot use bind operator with this left-hand side"),
	]

	@Test("a scalar accessor without is rw is not writable", arguments: AttributeContainerAccessorProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let bindCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.a; method b($v is rw) { $!a := $v; self } }; my $v = 1; my $o = A.new.b($v); $v = 2; say $o.a"#, "2\n"),
		PrintedCase(#"class A { has Int $.a; method b { $!a := "x" } }; try A.new.b; say $!.^name"#, "X::TypeCheck::Binding\n"),
		PrintedCase(#"class A { has Int @.a; method b { @!a := ["x"] } }; try A.new.b; say $!.^name; say $!.expected.^name"#, "X::TypeCheck::Binding\nPositional[Int]\n"),
	]

	@Test("binding an attribute in its class is type checked", arguments: AttributeContainerAccessorProgramTests.bindCases)
	func binding(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let vivifyCases: [PrintedCase] = [
		PrintedCase(#"class A { has Int @.a }; my $o = A.new(a => (2, 3)); try { $o.a[42]<foo> = 3 }; say $!.^name; say $o.a.join("|")"#, "X::TypeCheck::Assignment\n2|3\n"),
		PrintedCase(#"class A { has Int %.h }; my $o = A.new; try { $o.h<x><y> = 3 }; say $!.^name; say $o.h.elems"#, "X::TypeCheck::Assignment\n0\n"),
	]

	@Test("no element is created when the value type does not allow it", arguments: AttributeContainerAccessorProgramTests.vivifyCases)
	func vivification(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// push and append check every value before the first one is added.
	static let pushCases: [PrintedCase] = [
		PrintedCase(#"class A { has Int @.a }; my $o = A.new(a => (2, 3, 4, 5)); try { $o.a.push: 1, [2, 3] }; say $!.^name; say $o.a.join("|")"#, "X::TypeCheck::Assignment\n2|3|4|5\n"),
		PrintedCase(#"my Int @a = 1, 2; try { @a.append(3, "x") }; say $!.^name; say @a.join("|")"#, "X::TypeCheck::Assignment\n1|2\n"),
		PrintedCase(#"my Int @a = 1, 2; try { @a.push(3, "x") }; say $!.^name; say @a.join("|")"#, "X::TypeCheck::Assignment\n1|2\n"),
		PrintedCase(#"my Int @a = 1, 2; try { @a.unshift(3, "x") }; say $!.^name; say @a.join("|")"#, "X::TypeCheck::Assignment\n1|2\n"),
		PrintedCase(#"my Int @a = 1, 2; @a.push(3, 4); @a.append(5, 6); say @a.join("|")"#, "1|2|3|4|5|6\n"),
	]

	@Test("push of values of which one has a wrong type changes nothing", arguments: AttributeContainerAccessorProgramTests.pushCases)
	func push(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let mutatorCases: [PrintedCase] = [
		PrintedCase(#"my $calls = 0; class V { has Int $.v = 0; method v is rw { $calls++; return-rw Proxy.new(FETCH => sub ($) { $!v }, STORE => sub ($, $new) { $!v = $new + 1 }) } }; my $o = V.new(v => 6); say $calls; say $o.v, " ", $calls; $calls = 0; $o.v = 13; say $calls; say $o.v, " ", $calls"#, "0\n6 1\n1\n14 2\n"),
		PrintedCase(#"my $calls = 0; class V { has Int $.v = 0; method v is rw { $calls++; { return-rw Proxy.new(FETCH => sub ($) { $!v }, STORE => sub ($, $new) { $!v = $new }) } } }; my $o = V.new(v => 6); $o.v = 2; say $o.v, " ", $calls"#, "2 2\n"),
		// $!v inside a method literal reads the object of the enclosing method.
		PrintedCase(#"class V { has Int $.v = 0; method v is rw { return-rw Proxy.new(FETCH => method () { $!v }, STORE => method ($new) { $!v = $new + 1 }) } }; my $o = V.new(v => 6); say $o.v; $o.v = 13; say $o.v"#, "6\n14\n"),
		PrintedCase(#"class A { has $.a; method m($o) { my $m = method { $!a }; $o.$m } }; say A.new(a => 5).m(A.new(a => 7))"#, "7\n"),
		PrintedCase(#"class B { }; class A { has $.a; method m($o) { my $m = method { $!a }; $o.$m } }; say A.new(a => 5).m(B.new)"#, "5\n"),
	]

	@Test("a method declared next to the attribute replaces the accessor", arguments: AttributeContainerAccessorProgramTests.mutatorCases)
	func mutators(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	@Test("an attribute in a method literal without an object to read from")
	func noObject() throws {
		try expectRaised(RaisedCase(#"class A { has $!x; my $m = method { $!x }; method g { $m } }; A.g.(5)"#, "X::AdHoc", nil))
	}
}

@Suite("Programs: does on an attribute puts the role on its container")
struct AttributeDoesProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role F { method f { 7 } }; class A { has @.a does F }; my $o = A.new(a => (1, 2)); say $o.a.f, " ", $o.a, " ", $o.a.^name, " ", $o.a ~~ F"#, "7 [1 2] Array+{F} True\n"),
		PrintedCase(#"role F { method f { 7 } }; class A { has %.a does F }; my $o = A.new(a => (b => 2)); say $o.a.f, $o.a.elems, " ", $o.a.^name"#, "71 Hash+{F}\n"),
		PrintedCase(#"role F { method f { 7 } }; class A { has @.a does F = 1, 2 }; say A.new.a.f, A.new.a.elems"#, "72\n"),
		PrintedCase(#"role F { method f { 7 } }; class A { has @.a does F }; my $o = A.new; $o.a.push(1); say A.new.a.elems, $o.clone.a.f"#, "07\n"),
		PrintedCase(#"role F { method f { 7 } }; role G { method g { 8 } }; class A { has @.a does F does G }; say A.new.a.f, A.new.a.g, " ", A.new.a.^name"#, "78 Array+{F}+{G}\n"),
		PrintedCase(#"role F[$v] { method f { $v } }; class A { has @.a does F[4] }; say A.new.a.f"#, "4\n"),
		PrintedCase(#"role F { method elems { 77 } }; class A { has @.a does F }; say A.new(a => (1, 2)).a.elems"#, "77\n"),
		PrintedCase(#"role F { method f { 7 } }; class A { has Int @.a does F }; say A.new(a => (1, 2)).a.f; try A.new(a => ("x",)); say $!.^name"#, "7\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"role F { method f { 7 } }; class A { has int $.a does F }; say A.new.a"#, "0\n"),
		PrintedCase(#"role F { method f { 1 } }; class A { has ($.a, @.b) does F }; my $o = A.new; say $o.a.f, $o.b.f"#, "11\n"),
		PrintedCase(#"role F { method f { 1 } }; class A { has @.a does F; method s { @!a = 1, 2; @!a.f }; method b { @!a := [3]; @!a.f } }; say A.new.s; try A.new.b; say $!.^name"#, "1\nX::Method::NotFound\n"),
		PrintedCase(#"role F { method f { 1 } }; class A { has @.a does F }; class B is A { }; role R { has @.r does F }; class C does R { }; say B.new.a.f, C.new.r.f"#, "11\n"),
		PrintedCase(#"role F { method f { 7 } }; class A { has &.a does F }; say A.new.a.f"#, "7\n"),
		// Every object has its own container and its own attributes of the role.
		PrintedCase(#"role F { has $.n is rw = 3 }; class A { has @.a does F }; my $o = A.new; $o.a.n = 9; say $o.a.n, A.new.a.n"#, "93\n"),
	]

	@Test("the role is on the container, not on the value", arguments: AttributeDoesProgramTests.cases)
	func does(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let scalarContainerCases: [PrintedCase] = [
		PrintedCase(#"role F { method f { 7 } }; class A { has $.a does F }; my $o = A.new; say $o.a.f, $o.a.VAR.f, " ", $o.a.VAR.^name, " ", $o.a.defined"#, "77 Scalar+{F} True\n"),
		// An assignment works and leaves the role on the container.
		PrintedCase(#"role F { method f { 7 } }; class A { has $.a does F }; my $o = A.new(a => 5); say $o.a, " ", $o.a.VAR.f"#, "5 7\n"),
		PrintedCase(#"role F { method f { 7 } }; class A { has $.a does F = 5 }; say A.new.a, A.new.a.VAR.f"#, "57\n"),
		PrintedCase(#"role F { method f { 7 } }; class A { has $.a does F is rw }; my $o = A.new; $o.a = 5; say $o.a, $o.a.VAR.f"#, "57\n"),
		PrintedCase(#"role F { has $.n is rw = 3 }; class A { has $.a does F }; my $o = A.new; my $p = A.new; $o.a.VAR.n = 9; say $o.a.VAR.n, $p.a.VAR.n, " ", $o.a.VAR =:= $p.a.VAR"#, "93 False\n"),
		// A trait of the program that mixes a role into the container of an attribute.
		PrintedCase(#"role doc { has $.doc is rw }; multi trait_mod:<is>(Attribute $a, doc, $arg) { $a.container.VAR does doc($arg) }; class A { has $.d is doc("b"); has @.e is doc("t") }; my $o = A.new; say $o.d.VAR.doc, $o.e.doc"#, "bt\n"),
	]

	@Test("a role on the scalar container of an attribute", arguments: AttributeDoesProgramTests.scalarContainerCases)
	func scalarContainer(_ testCase: PrintedCase) {
		withKnownIssue("a role is not yet put on the scalar container of an attribute") {
			try expectListProgram(testCase)
		}
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class F { }; class A { has @.a does F }"#, "X::Composition::NotComposable", "F is not composable, so an attribute cannot compose it"),
		RaisedCase(#"say 'x'; class A { has @.a does Int }"#, "X::Composition::NotComposable", "Int is not composable, so an attribute cannot compose it"),
	]

	@Test("only a role can be put on an attribute", arguments: AttributeDoesProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
