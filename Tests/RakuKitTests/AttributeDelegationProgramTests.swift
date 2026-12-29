// `handles` on an attribute: the forms of the selector, a role or a type as the
// selector, clashes with methods, writable results and positional or
// associative targets.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: the selector of handles on an attribute")
struct AttributeDelegationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x handles "uc" = "ab" }; say A.new.uc"#, "AB\n"),
		PrintedCase(#"class A { has $.x handles <uc lc> = "aB" }; say A.new.uc, A.new.lc"#, "ABab\n"),
		PrintedCase(#"class A { has $.x handles ("uc", :low<lc>, big => "uc") = "aB" }; say A.new.uc, A.new.low, A.new.big; try A.new.lc; say $!.^name"#, "ABabAB\nX::Method::NotFound\n"),
		PrintedCase(#"class A { has $.x handles :low<lc> = "aB" }; say A.new.low"#, "ab\n"),
		PrintedCase(#"class A { has $.x handles (:low<lc>, :up("uc")) = "aB" }; say A.new.low, A.new.up"#, "abAB\n"),
		// A hash is a matched selector, so the name has to be a key.
		PrintedCase(#"class A { has $.x handles %(low => "lc") = "aB" }; try A.new.low; say $!.^name; try A.new.lc; say $!.^name"#, "X::Method::NotFound\nX::Method::NotFound\n"),
		PrintedCase(#"class A { has $.x handles {low => "lc"} = "aB" }; try A.new.low; say $!.^name; try A.new.lc; say $!.^name"#, "X::Method::NotFound\nX::Method::NotFound\n"),
		PrintedCase(#"class A { has $.x handles [<uc lc>] = "aB" }; say A.new.uc"#, "AB\n"),
		PrintedCase(#"class A { has $.x handles (<uc lc>, <tc>) = "aB" }; say A.new.uc, A.new.tc"#, "ABAB\n"),
		PrintedCase(#"class A { has $.x handles Str = "aB" }; say A.new.uc, A.new.chars; try A.new.nosuch; say $!.^name"#, "AB2\nX::Method::NotFound\n"),
		PrintedCase(#"class A { has $.x handles (Str, "nosuch") = "aB" }; say A.new.uc; try A.new.nosuch; say $!.typename"#, "AB\nStr\n"),
		PrintedCase(#"class A { has $.x handles /^u/ = "aB" }; say A.new.uc; try A.new.lc; say $!.^name; try A.new.uz; say $!.^name"#, "AB\nX::Method::NotFound\nX::Method::NotFound\n"),
		PrintedCase(#"class A { has $.x handles * = "aB" }; say A.new.uc"#, "AB\n"),
		PrintedCase(#"class A { has $.x handles ** = "aB" }; say A.new.uc; try A.new.nosuch; say $!.^name"#, "AB\nX::Method::NotFound\n"),
		PrintedCase(#"class A { has $.x handles { $_ eq "uc" } = "aB" }; say A.new.uc; try A.new.lc; say $!.^name"#, "AB\nX::Method::NotFound\n"),
		PrintedCase(#"class A { my @n = <uc lc>; has $.x handles @n = "aB" }; try A.new.uc; say $!.^name"#, "X::Method::NotFound\n"),
		PrintedCase(#"class A { constant n = <uc lc>; has $.x handles n = "aB" }; say A.new.uc, A.new.lc"#, "ABab\n"),
		PrintedCase(#"class A { has $.x handles <uc> handles <lc> = "aB" }; say A.new.uc, A.new.lc"#, "ABab\n"),
		PrintedCase(#"class A { has $.x handles<uc lc> = "aB" }; say A.new.uc"#, "AB\n"),
		PrintedCase(#"class A { has $.x handles () = "aB" }; try A.new.uc; say $!.^name"#, "X::Method::NotFound\n"),
		PrintedCase(#"class A { has $.x handles Nil = "aB" }; say A.new.uc; say A.new.defined"#, "AB\nTrue\n"),
	]

	@Test("names, lists, pairs, types, patterns and blocks", arguments: AttributeDelegationProgramTests.cases)
	func selectors(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeCases: [PrintedCase] = [
		PrintedCase(#"role R { method a { "a" }; method b { "b" } }; class T does R { method c { "c" }; method a { "ta" } }; class A { has $.x handles R = T.new }; say A.new.a, A.new.b; try A.new.c; say $!.^name; say A.new ~~ R"#, "tab\nX::Method::NotFound\nFalse\n"),
		PrintedCase(#"role Q { method q { "q" } }; role R does Q { method a { "a" } }; class T does R { }; class A { has $.x handles R = T.new }; say A.new.a, A.new.q"#, "aq\n"),
		PrintedCase(#"role R[::T] { method a { T.^name } }; class T does R[Int] { }; class A { has $.x handles R[Int] = T.new }; say A.new.a"#, "Int\n"),
		PrintedCase(#"role R { has $.a = 5 }; class T does R { }; class A { has $.x handles R = T.new }; say A.new.a"#, "5\n"),
		PrintedCase(#"class P { method p { "p" } }; class T is P { method t { "t" } }; class A { has $.x handles T = T.new }; say A.new.p, A.new.t"#, "pt\n"),
		PrintedCase(#"class T { method a { "a" } }; class A { has $.x handles T = 5 }; try A.new.a; say $!.^name; say $!.typename"#, "X::Method::NotFound\nInt\n"),
		PrintedCase(#"subset S of Str; class A { has $.x handles S = "aB" }; say A.new.uc"#, "AB\n"),
		PrintedCase(#"enum E <a b>; class A { has $.x handles E = E::a }; say A.new.key"#, "a\n"),
	]

	@Test("a type or a role as the selector", arguments: AttributeDelegationProgramTests.typeCases)
	func types(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let formCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x is rw handles <uc> = "aB" }; my $o = A.new; $o.x = "zz"; say $o.uc"#, "ZZ\n"),
		PrintedCase(#"class A { has $.x handles <uc> is rw = "aB" }; my $o = A.new; $o.x = "zz"; say $o.uc"#, "ZZ\n"),
		PrintedCase(#"class A { has $x handles <uc> = "aB" }; say A.new.uc"#, "AB\n"),
		PrintedCase(#"class A { has $!x is built handles <uc> }; say A.new(x => "q").uc"#, "Q\n"),
		PrintedCase(#"class A { has $.x handles <substr index> = "abcd" }; say A.new.substr(1, 2), A.new.index("c")"#, "bc2\n"),
		PrintedCase(#"class T { method m(*@a, *%h) { "{@a.raku} {%h.raku}" } }; class A { has $.x handles (:n<m>) = T.new }; say A.new.n(1, 2, :b, c => 3)"#, "[1, 2] {:b, :c(3)}\n"),
		PrintedCase(#"class A { has &.c handles <arity> = -> $a, $b { } }; say A.new.arity"#, "2\n"),
		PrintedCase(#"class A { has $.x handles <uc> = "aB" }; say A.new.clone(x => "q").uc"#, "Q\n"),
		PrintedCase(#"class A { has $.x handles <uc> is default("dd") }; say A.new.uc"#, "DD\n"),
		PrintedCase(#"class A { has $.x handles <lazy-one> = Failure.new("boo") }; try A.new.lazy-one; say $!.message"#, "boo\n"),
		PrintedCase(#"class A { has int $.x handles <abs> = -4 }; say A.new.abs"#, "4\n"),
		PrintedCase(#"class T { has $.v is rw = 1 }; class A { has $.x is built(:bind) handles <v> }; my $o = A.new(x => T.new); $o.v = 4; say $o.v"#, "4\n"),
		PrintedCase(#"class A { has $.x handles <uc> }; try A.new.uc; say $!.^name"#, "X::Method::NotFound\n"),
		PrintedCase(#"class A { has Int $.x handles <abs> }; try A.new.abs; say $!.^name"#, "X::Parameter::InvalidConcreteness\n"),
	]

	@Test("other shapes of the declaration and arguments", arguments: AttributeDelegationProgramTests.formCases)
	func forms(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let writableCases: [PrintedCase] = [
		PrintedCase(#"class T { has $.v is rw = 1; has $.r = 2 }; class A { has $.x handles <v r> = T.new }; my $o = A.new; $o.v = 5; $o.v++; say $o.v; try $o.r = 6; say $!.message"#, "6\nCannot modify an immutable Int (2)\n"),
		PrintedCase(#"class T { has $.v is rw = 1 }; class A { has $.x handles * = T.new }; my $o = A.new; $o.v = 5; say $o.v"#, "5\n"),
		PrintedCase(#"class T { has $.v is rw = 1 }; class A { has $.x handles T = T.new }; my $o = A.new; $o.v = 5; say $o.v"#, "5\n"),
	]

	@Test("the container of the result comes through", arguments: AttributeDelegationProgramTests.writableCases)
	func writable(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let positionalCases: [PrintedCase] = [
		PrintedCase(#"class A { has @.a handles <push elems AT-POS EXISTS-POS list> }; my $o = A.new; $o.push(1, 2); $o[1] = 7; say $o.elems, " ", $o[1], " ", $o.a, " ", $o.list"#, "2 7 [1 7] [1 7]\n"),
		PrintedCase(#"class A { has %.h handles <AT-KEY EXISTS-KEY DELETE-KEY keys> }; my $o = A.new; $o<a> = 5; say $o<a>, " ", $o<a>:exists, " ", $o.keys; say $o<a>:delete; say $o.h"#, "5 True (a)\n5\n{}\n"),
		// With `*` the methods that every object has are not delegated.
		PrintedCase(#"class A { has @.a handles * }; my $o = A.new(a => (3, 1)); say $o.elems; try $o.push(5); say $!.^name; say $o.pop; say $o.shift"#, "1\nX::Multi::NoMatch\n1\n3\n"),
	]

	@Test("delegation to a positional or an associative attribute", arguments: AttributeDelegationProgramTests.positionalCases)
	func positional(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let memberCases: [PrintedCase] = [
		PrintedCase(#"class P { method uc { "parent" } }; class A is P { has $.x handles <uc> = "aB" }; say A.new.uc"#, "AB\n"),
		PrintedCase(#"class P { method uc { "parent" } }; class A is P { has $.x handles /uc/ = "aB" }; say A.new.uc"#, "parent\n"),
		PrintedCase(#"class A { has $.x handles <uc> = "aB" }; class B is A { method uc { "sub" ~ callsame } }; say B.new.uc"#, "subAB\n"),
		PrintedCase(#"class A { has $.x handles <elems gist Str Bool raku> = (1, 2) }; my $o = A.new; say $o.elems, " ", $o.gist, " ", ~$o, " ", ?$o"#, "2 (1 2) 1 2 True\n"),
		PrintedCase(#"class A { has $.x handles <y> = "aB"; has $.y = 3 }; try A.new.y; say $!.message"#, "No such method 'y' for string 'aB'\n"),
		PrintedCase(#"role R { method uc { "role" } }; class A does R { has $.x handles <uc> = "aB" }; say A.new.uc"#, "AB\n"),
		PrintedCase(#"role R { has $.x handles <uc> = "aB" }; class A does R { }; say A.new.uc"#, "AB\n"),
		PrintedCase(#"role R { has $.x handles * = "aB" }; class A does R { }; say A.new.uc; say (5 but R).tclc"#, "AB\n5\n"),
		// A delegated name is a method of the class, a wildcard is none.
		PrintedCase(#"class A { has $.x handles <uc> = "aB" }; my $m = A.^lookup("uc"); say $m.name, " ", $m.^name, " ", A.^can("uc").elems, " ", $m.(A.new)"#, "uc Method 1 AB\n"),
		PrintedCase(#"class A { has $.x handles <uc> = "aB" }; say A.new.?uc, A.new.*uc, (A.new xx 2)».uc"#, "AB(AB)(AB AB)\n"),
		PrintedCase(#"class A { has $.x handles * = "aB" }; say A.new.can("uc").elems, A.^can("uc").elems, A.new.?uc, A.new."uc"()"#, "00ABAB\n"),
		PrintedCase(#"class A { has $.x handles * = 1; has $.y handles * = "aB" }; say A.new.uc; try A.new.nosuch; say $!.^name"#, "1\nX::Method::NotFound\n"),
		PrintedCase(#"class A { has $.x handles * = "aB"; method FALLBACK($n, |) { "fb$n" } }; say A.new.uc, A.new.nosuch"#, "ABfbnosuch\n"),
		PrintedCase(#"class A { has $.x handles <uc> = "aB"; method FALLBACK($n, |) { "fb$n" } }; say A.new.uc, A.new.lc"#, "ABfblc\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { method z { } }; augment class A { has $.x handles <uc> = "aB" }; say A.new.uc"#, "AB\n"),
	]

	@Test("a delegated name among the other methods", arguments: AttributeDelegationProgramTests.memberCases)
	func members(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let duplicateCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { has $.x handles <uc> = "aB"; method uc { "own" } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'uc' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { method uc { "own" }; has $.x handles <uc> = "aB" }"#, "X::Method::Duplicate", "Package 'A' already has a method 'uc' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { has $.x handles <x> = "aB" }"#, "X::Method::Duplicate", "Package 'A' already has a method 'x' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { has $.y = 3; has $.x handles <y> = "aB" }"#, "X::Method::Duplicate", "Package 'A' already has a method 'y' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { has $.x handles <a> = 1; has $.y handles <a> = 2 }"#, "X::Method::Duplicate", "Package 'A' already has a method 'a' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { my $.x = 5; has $.y handles <x> = 5 }"#, "X::Method::Duplicate", "Package 'A' already has a method 'x' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { has ($.x, $.y) handles <uc> }"#, "X::Method::Duplicate", "Package 'A' already has a method 'uc' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; role R { has $.x handles <uc> = "aB" }; class A does R { method uc { "own" } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'uc' (did you mean to declare a multi method?)"),
	]

	@Test("a delegated name that the class has already", arguments: AttributeDelegationProgramTests.duplicateCases)
	func duplicates(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { has $.x = "aB" handles <uc> }"#, "X::Syntax::Confused", "Two terms in a row"),
		RaisedCase(#"class A { has %.h handles * }; my $o = A.new; $o<a> = 5"#, "X::AdHoc", "Type A does not support associative indexing."),
		RaisedCase(#"class A { has $.x handles <CALL-ME> = { $_ * 2 } }; A.new.(4)"#, "X::Method::NotFound", nil),
	]

	@Test("what a delegation does not give", arguments: AttributeDelegationProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
