// `handles`: a method that delegates the names of a string or a list to what it
// returns, and an attribute that delegates with `*` whatever its value has a
// method for.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: handles on a method")
struct MethodDelegationProgramTests {
	static let nameCases: [PrintedCase] = [
		PrintedCase(#"class A { method s() handles "uc" { "test" } }; say A.new.uc; say A.uc"#, "TEST\nTEST\n"),
		PrintedCase(#"class A { method n() handles <sqrt floor> { 4e0 } }; say A.sqrt; say A.floor"#, "2\n4\n"),
		PrintedCase(#"class A { method i handles "base" { 255 } }; say A.base(16)"#, "FF\n"),
		PrintedCase(#"class A { method s handles("uc") { "a" } }; say A.uc"#, "A\n"),
		PrintedCase(#"class A { constant N = "uc"; method s handles (N) { "a" } }; say A.uc"#, "A\n"),
		PrintedCase(#"class A { method s handles <uc lc> { "aB" } }; say A.uc; say A.lc; say A.s.uc"#, "AB\nab\nAB\n"),
		PrintedCase(#"class A { method s handles <uc> returns Str { "a" } }; say A.uc"#, "A\n"),
		PrintedCase(#"class A { method s returns Str handles <uc> { "a" } }; say A.uc"#, "A\n"),
		PrintedCase(#"class A { method s(--> Str) handles <uc> { "a" } }; say A.uc"#, "A\n"),
		// Two traits add up.
		PrintedCase(#"class A { method s handles <uc> handles <lc> { "aB" } }; say A.uc; say A.lc"#, "AB\nab\n"),
	]

	@Test("the names of a string or a list are delegated", arguments: MethodDelegationProgramTests.nameCases)
	func names(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let targetCases: [PrintedCase] = [
		// The arguments go to the method of the result only.
		PrintedCase(#"class A { method s($x = "d") handles "uc" { "t$x" } }; say A.uc; say A.s("q")"#, "TD\ntq\n"),
		PrintedCase(#"class A { method s handles <foo> { class { method foo(|c) { c.raku } } } }; say A.foo; say A.foo(1, :x)"#, "\\()\n\\(1, :x)\n"),
		// The delegating method is called by name on self, each time.
		PrintedCase(#"class A { method s handles <uc> { "a" } }; class B is A { method s { "b" } }; say A.uc; say B.uc"#, "A\nB\n"),
		PrintedCase(#"class A { multi method s(Int) handles <uc> { "a" }; multi method s() { "b" } }; say A.uc"#, "B\n"),
		PrintedCase(#"class A { multi method s handles <uc> { "a" } }; say A.uc"#, "A\n"),
		PrintedCase(#"class A { my $n = 0; method s handles <uc lc> { $n++; "a" }; method n { $n } }; A.uc; A.lc; A.uc; say A.n"#, "3\n"),
		// The container of the result comes through.
		PrintedCase(#"class B { has $.v is rw = 1 }; class A { has $.b = B.new; method t handles "v" { $!b } }; my $a = A.new; $a.v = 5; say $a.v; say $a.b.v"#, "5\n5\n"),
		PrintedCase(#"class A { method m handles <uc CALL-ME> { "ab" but role { method CALL-ME($x) { "c$x" } } } }; say A.(1)"#, "c1\n"),
	]

	@Test("the result of the method is asked again at every call", arguments: MethodDelegationProgramTests.targetCases)
	func targets(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let memberCases: [PrintedCase] = [
		PrintedCase(#"class A { method s handles <uc> { "a" } }; class B is A { }; say B.uc; say B.can("uc").elems, " ", B.^find_method("uc").name, " ", B.^find_method("uc").^name"#, "A\n1 uc Method\n"),
		PrintedCase(#"class A { method s handles <uc> { "a" } }; class B is A { method uc { "own " ~ callsame } }; say B.uc"#, "own A\n"),
		PrintedCase(#"class P { method uc { "parent" } }; class A is P { method s handles <uc> { "a" } }; say A.uc"#, "A\n"),
		PrintedCase(#"class A { method s handles <gist Str> { "ab" } }; say A.new.gist; say ~A.new"#, "ab\nab\n"),
		PrintedCase(#"class A { method d handles <AT-KEY> { %(a => 1) } }; say A.new<a>"#, "1\n"),
		PrintedCase(#"class A { method s handles <uc> { "a" } }; say A.?uc; say (A.*uc).raku"#, "A\n(\"A\",)\n"),
		PrintedCase(#"role R { method s handles <uc> { "a" } }; class A does R { }; say A.uc; say R.new.uc; say (5 but R).uc"#, "A\nA\nA\n"),
	]

	@Test("a delegated name is a method of the class", arguments: MethodDelegationProgramTests.memberCases)
	func members(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		// The object that lacks the method is the result, not the delegator.
		PrintedCase(#"class A { method s handles <uc nosuch> { "test" } }; say A.uc; try A.nosuch; say $!.^name, " ", $!.typename, " ", $!.method"#, "TEST\nX::Method::NotFound Str nosuch\n"),
		PrintedCase(#"class A { method s handles <nosuch> { "test" } }; try A.?nosuch; say $!.^name, " ", $!.typename"#, "X::Method::NotFound Str\n"),
	]

	@Test("a delegated method that is missing is reported on its target", arguments: MethodDelegationProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { method s handles <uc> { "a" }; method uc { "own" } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'uc' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { method uc { "own" }; method s handles <uc> { "a" } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'uc' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { method s handles <uc> { "a" }; method t handles <uc> { "b" } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'uc' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { method s handles <uc> { "a" }; multi method uc(Int) { } }"#, "X::Comp::AdHoc", "Cannot have a multi candidate for 'uc' when an only method is also in the package 'A'"),
		RaisedCase(#"say 'x'; class A { method s handles { "aB" } }"#, "X::Syntax::Missing", "Missing block (apparently claimed by expression)"),
		RaisedCase(#"class A { method s($x) handles "uc" { "t$x" } }; A.uc"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		// A trait on a private or a lexical method does nothing.
		RaisedCase(#"class A { method !s handles <uc> { "a" } }; A.uc"#, "X::Method::NotFound", "No such method 'uc' for invocant of type 'A'"),
		RaisedCase(#"class A { my method s handles <uc> { "a" } }; A.uc"#, "X::Method::NotFound", "No such method 'uc' for invocant of type 'A'"),
		RaisedCase(#"class A { method s handles () { "aB" } }; A.uc"#, "X::Method::NotFound", "No such method 'uc' for invocant of type 'A'"),
	]

	@Test("delegations that cannot be made", arguments: MethodDelegationProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: handles * on an attribute")
struct WildcardDelegationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x handles * = "ab" }; my $a = A.new; say $a.uc; say $a.chars"#, "AB\n2\n"),
		// What every object has, and what the class or a parent has, is not delegated.
		PrintedCase(#"class A { has $.x handles * = "ab" }; my $a = A.new; say $a.elems; say $a.Str.chars > 2"#, "1\nTrue\n"),
		PrintedCase(#"class A { has $.x handles * = "ab"; method x { "over" } }; say A.new.uc; say A.new.x"#, "AB\nover\n"),
		PrintedCase(#"class A { has $.x handles * = "ab"; method uc { "own" } }; class B is A { }; say A.new.uc; say B.new.uc; say B.new.lc"#, "own\nown\nab\n"),
		PrintedCase(#"class P { method uc { "parent" } }; class A is P { has $.x handles * = "Ab" }; say A.new.uc; say A.new.lc"#, "parent\nab\n"),
		// It does not show in introspection.
		PrintedCase(#"class A { has $.x handles * = "ab" }; my $a = A.new; say $a.?uc; say (try $a.?nosuch).raku; say $a.can("uc").elems, " ", $a.^can("uc").elems, " ", ($a.*uc).elems"#, "AB\nNil\n0 0 0\n"),
		// The attribute is read at every call.
		PrintedCase(#"class A { has $.x is rw handles * = "ab" }; my $a = A.new; say $a.uc; $a.x = "zz"; say $a.uc"#, "AB\nZZ\n"),
		PrintedCase(#"class A { has $.x handles * = "xx"; has $.y handles * = "yy" }; say A.new.uc"#, "XX\n"),
		PrintedCase(#"class A { has $.x handles *; has $.y handles * = "yy" }; my $a = A.new; say $a.uc; say $a.elems"#, "YY\n1\n"),
		PrintedCase(#"class B { method m(*@a, *%h) { "{@a.raku} {%h.raku}" } }; class A { has $.b handles * = B.new }; say A.new.m(1, 2, :z(3))"#, "[1, 2] {:z(3)}\n"),
		PrintedCase(#"class B { has $.v is rw = 1 }; class A { has $.b handles * = B.new }; my $a = A.new; $a.v = 5; say $a.v; say $a.b.v"#, "5\n5\n"),
		PrintedCase(#"class A { has $.x handles * = "ab" }; class B is A { }; say B.new.uc"#, "AB\n"),
		PrintedCase(#"role R { has $!x handles * = "Ab" }; class A does R { }; say A.new.uc; say R.new.uc"#, "AB\nAB\n"),
	]

	@Test("whatever the value can do is delegated", arguments: WildcardDelegationProgramTests.cases)
	func wildcard(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// An attribute without a value is its declared type object.
	static let typedCases: [PrintedCase] = [
		PrintedCase(#"class T { method nm { "tt" } }; class A { has T $!x handles * }; say A.new.nm"#, "tt\n"),
		PrintedCase(#"class T { method nm { "tt" } }; class A { has T $.x handles * }; say A.new.nm"#, "tt\n"),
	]

	@Test("a delegating attribute without a value", arguments: WildcardDelegationProgramTests.typedCases)
	func typed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"class A { has $.x handles * = "ab" }; A.new.nosuch"#, "X::Method::NotFound", "No such method 'nosuch' for invocant of type 'A'"),
		RaisedCase(#"class T { method nm { "tt" } }; class A { has T $!x handles * }; A.new.zz"#, "X::Method::NotFound", "No such method 'zz' for invocant of type 'A'"),
		RaisedCase(#"class T { method nm { "tt" } }; class A { has T $!x handles * }; A.nm"#, "X::AdHoc", "Cannot look up attributes in a A type object. Did you forget a '.new'?"),
		// Calling the object itself is not forwarded.
		RaisedCase(#"class A { has $.x handles * = "ab" but role { method CALL-ME($x) { "c$x" } } }; A.new.(1)"#, "X::Method::NotFound", "No such method 'CALL-ME' for invocant of type 'A'"),
	]

	@Test("what a wildcard delegation does not give", arguments: WildcardDelegationProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
