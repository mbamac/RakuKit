// The way a value is converted by a coercion type: already fits, source type,
// a method named like the target, `COERCE`, `new`; what the result must be;
// nested coercions, roles and subsets as targets, and `Str(int)`.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: the order of the ways of a coercion")
struct CoercionOrderProgramTests {
	static let cases: [PrintedCase] = [
		// A method named like the target comes before COERCE and new.
		PrintedCase(#"class T { has $.how; method COERCE($v) { self.bless(how => "COERCE") }; multi method new($v) { self.bless(how => "new") } }; class S { method T { T.bless(how => "method") } }; sub f(T() $x) { $x.how }; say f(S.new), " ", f(5), " ", f(T.bless(how => "self"))"#, "method COERCE self\n"),
		PrintedCase(#"class T { has $.how; multi method new($v) { self.bless(how => "new") } }; sub f(T() $x) { $x.how }; say f(5)"#, "new\n"),
		PrintedCase(#"class T { has $.how; multi method COERCE(Int $v) { self.bless(how => "COERCE") }; multi method new($v) { self.bless(how => "new") } }; sub f(T() $x) { $x.how }; say f(5), f("a")"#, "COERCEnew\n"),
		PrintedCase(#"class T { has $.how; method COERCE(Int $v) { self.bless(how => "COERCE") }; multi method new($v) { self.bless(how => "new") } }; sub f(T() $x) { $x.how }; say f(5), f("a")"#, "COERCEnew\n"),
		// A method that cannot be called so does not stop the search.
		PrintedCase(#"class T { has $.how; method COERCE($v) { self.bless(how => "COERCE") } }; class S { method T($needed) { } }; sub f(T() $x) { $x.how }; say f(S.new)"#, "COERCE\n"),
		PrintedCase(#"class T { has $.how; method COERCE($v) { self.bless(how => "COERCE") } }; class S { multi method T(Int $n) { } }; sub f(T() $x) { $x.how }; say f(S.new)"#, "COERCE\n"),
		PrintedCase(#"class T { }; class P { method T { T.new } }; class S is P { }; sub f(T() $x) { $x.^name }; say f(S.new)"#, "T\n"),
		PrintedCase(#"class T { }; class S { submethod T { T.new } }; sub f(T() $x) { $x.^name }; say f(S.new)"#, "T\n"),
		PrintedCase(#"class T { }; class D { method T { T.new } }; class S { has $.d handles <T> = D.new }; sub f(T() $x) { $x.^name }; say f(S.new)"#, "T\n"),
		// An undefined value of a class, and a list as one value.
		PrintedCase(#"class T { method COERCE($v) { self.new } }; sub f(T() $x) { $x.^name }; say f((1, 2))"#, "T\n"),
		PrintedCase(#"class T { method COERCE($v) { self.new } }; class U is T { }; sub f(T() $x) { $x.^name }; say f(U.new)"#, "U\n"),
	]

	@Test("the first way that takes the value is used", arguments: CoercionOrderProgramTests.cases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let coercionTypeCases: [PrintedCase] = [
		PrintedCase(#"class T { method new($v) { say $*COERCION-TYPE.^name; self.bless } }; sub f(T() $x) { }; f(5)"#, "T(Any)\n"),
		PrintedCase(#"class T { method COERCE($v) { fail "bad" } }; sub f(T() $x) { $x.^name }; say f(5)"#, "Failure\n"),
		PrintedCase(#"class T { multi method new(Int $v) { fail "bad" } }; sub f(T() $x) { $x.^name }; say f(5)"#, "Failure\n"),
		PrintedCase(#"class T { method COERCE($v) { T } }; sub f(T() $x) { $x.raku }; say f(5)"#, "T\n"),
		PrintedCase(#"class T { has $.how; submethod COERCE(Int $v) { self.bless(how => "sub") }; multi method new($v) { self.bless(how => "new") } }; class U is T { }; sub f(T() $x) { $x.how }; sub g(U() $x) { $x.how }; say f(5), " ", g(5)"#, "sub new\n"),
		PrintedCase(#"class T { has $.how; multi method COERCE(T:U: Int $v) { self.bless(how => "type") } }; sub f(T() $x) { $x.how }; say f(5)"#, "type\n"),
	]

	@Test("failures, type objects and the coercion type", arguments: CoercionOrderProgramTests.coercionTypeCases)
	func results(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let impossibleCases: [RaisedCase] = [
		RaisedCase(#"class T { method COERCE($v) { Nil } }; sub f(T() $x) { }; f(5)"#, "X::Coerce::Impossible", "Impossible coercion from 'Int' into 'T': method COERCE returned a type object Nil"),
		RaisedCase(#"class T { method COERCE($v) { T } }; sub f(T:D() $x) { }; f(5)"#, "X::Coerce::Impossible", "Impossible coercion from 'Int' into 'T:D': method COERCE returned a type object T"),
		RaisedCase(#"class T { multi method new(Int $v) { 9 } }; sub f(T() $x) { }; f(5)"#, "X::Coerce::Impossible", "Impossible coercion from 'Int' into 'T': method new returned an instance of Int"),
		RaisedCase(#"class T { method COERCE(Int $v) { self.new } }; sub f(T() $x) { }; f("a")"#, "X::Coerce::Impossible", nil),
		RaisedCase(#"class T { }; class S { method !T { T.new } }; sub f(T() $x) { }; f(S.new)"#, "X::Coerce::Impossible", "Impossible coercion from 'S' into 'T': no acceptable coercion method found"),
		RaisedCase(#"class T { method COERCE($v) { die "bad" } }; sub f(T() $x) { }; f(5)"#, "X::AdHoc", "bad"),
		RaisedCase(#"class T { multi method new(Int $v) { die "bad" } }; sub f(T() $x) { }; f(5)"#, "X::AdHoc", "bad"),
		RaisedCase(#"class T { multi method COERCE(Int $a) { self.new }; multi method COERCE(Int $b) { self.new } }; sub f(T() $x) { }; f(5)"#, "X::Multi::Ambiguous", nil),
	]

	@Test("a result that does not fit, and exceptions of the methods", arguments: CoercionOrderProgramTests.impossibleCases)
	func impossible(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: nested coercions, roles and subsets as targets")
struct CoercionTargetProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f(Str(Int(Cool)) $x) { $x.raku }; say f(42.13); say f("7.9")"#, "\"42\"\n\"7.9\"\n"),
		PrintedCase(#"sub f(Str(Int(Cool)) $x) { $x.raku }; say f(42)"#, "\"42\"\n"),
		PrintedCase(#"role R { has $.v; method COERCE($v) { self.bless(:$v) } }; sub f(R() $x) { $x.v, $x ~~ R }; say f(7)"#, "(7 True)\n"),
		PrintedCase(#"role R { multi method new(Int $v) { self.bless } }; sub f(R() $x) { $x ~~ R }; say f(7)"#, "True\n"),
		// The base type of a subset decides the method, the constraint comes after.
		PrintedCase(#"subset P of Int where * > 3; class S { method P { 1 }; method Int { 9 } }; sub f(P() $x) { $x }; say f(S.new)"#, "9\n"),
		// A subset of a coercion type takes the target and the source.
		PrintedCase(#"subset P of Int(); sub f(P $x) { $x.raku }; say f("5"); my P $y = "7"; say $y.raku"#, "5\n7\n"),
		PrintedCase(#"subset P of Str:D(Numeric) where *.chars > 1; sub f(P $x) { $x.raku }; say f(42)"#, "\"42\"\n"),
		PrintedCase(#"subset P of Int() where * > 3; say "5" ~~ P, " ", "2" ~~ P"#, "True False\n"),
		PrintedCase(#"subset P of Int(); sub f(--> P) { "8" }; say f().raku"#, "8\n"),
	]

	@Test("conversion step by step, through a role and a subset", arguments: CoercionTargetProgramTests.cases)
	func targets(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"subset P of Int() where * > 3; sub f(P $x) { }; f("2")"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"subset P of Int() where * > 3; my P $x = "2""#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"sub f(int() $x) { }; f("5")"#, "X::Coerce::Impossible", "Impossible coercion from 'Str' into 'int': method int returned an instance of Int"),
	]

	@Test("a subset refuses after the conversion, a native target never works", arguments: CoercionTargetProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let builtinCases: [PrintedCase] = [
		PrintedCase(#"sub f(Array() $x) { $x.^name }; say f((1, 2)); sub g(List() $x) { $x.^name }; say g(5)"#, "Array\nList\n"),
		PrintedCase(#"sub f(Hash() $x) { $x<a> }; say f((a => 1, b => 2))"#, "1\n"),
		PrintedCase(#"sub f(Set() $x) { $x.^name, $x.elems }; say f(<a b a>)"#, "(Set 2)\n"),
		PrintedCase(#"sub f(Version() $x) { $x.raku }; say f("1.2")"#, "v1.2\n"),
		PrintedCase(#"sub f(Real() $x) { $x.^name }; say f("1.5")"#, "Rat\n"),
		PrintedCase(#"sub f(Seq() $x) { $x.^name }; say f([1])"#, "Seq\n"),
		PrintedCase(#"class A is Array { }; sub f(A() $x) { $x.^name, $x.elems }; say f((1, 2))"#, "(A 2)\n"),
		PrintedCase(#"class I is Int { }; sub f(I() $x) { $x.^name, $x + 1 }; say f(5)"#, "(I 6)\n"),
	]

	@Test("built-in targets and classes derived from them", arguments: CoercionTargetProgramTests.builtinCases)
	func builtin(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let strIntCases: [PrintedCase] = [
		PrintedCase(#"sub f(Str(int) $x) { $x.raku }; say f("a"); say f(Str); say f(int)"#, "\"a\"\nStr\n\"\"\n"),
		PrintedCase(#"say 5 ~~ Str(int), " ", "a" ~~ Str(int), " ", int ~~ Str(int), " ", Int ~~ Str(int), " ", Str ~~ Str(int), " ", 5 ~~ int"#, "False True True False True False\n"),
		PrintedCase(#"my $s = :(Str(int) $x); say $s.raku; say $s.params[0].type; say \(1) ~~ $s; say \("a") ~~ $s"#, ":(Str(int) $x)\n(Str(int))\nFalse\nTrue\n"),
	]

	@Test("Str(int) takes a string or the type int", arguments: CoercionTargetProgramTests.strIntCases)
	func strInt(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let strIntRefusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(Str(int) $x) { }; f(5)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Str(int) but got Int (5)"),
		RaisedCase(#"sub f(Str(int) $x) { }; my int $i = 5; f($i)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Str(int) but got Int (5)"),
		RaisedCase(#"sub f(Str(int) $x) { }; f(Any)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Str(int) but got Any (Any)"),
		RaisedCase(#"my Str(int) $x = 5"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $x; expected Str(int) but got Int (5)"),
	]

	@Test("Str(int) refuses a number", arguments: CoercionTargetProgramTests.strIntRefusedCases)
	func strIntRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
