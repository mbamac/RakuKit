// Parameters that are attributes (`$!x`, `@!a`, `%!h`, `$.x`), attributes
// declared without a twigil, and `is default` on a multi method.
//
// Expected values come from running the language; where a condition on such a
// parameter fails, the attribute is not written.

import RakuKit
import Testing

@Suite("Programs: attributive parameters")
struct AttributeParameterProgramTests {
	static let assignCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.s; method ss($!s) { 3 } }; my $x = A.new; say $x.ss("f"), " ", $x.s"#, "3 f\n"),
		PrintedCase(#"class A { has @.a; method sa(@!a) { 4 }; method xa(*@!a) { 6 } }; my $x = A.new; say $x.sa([1, 2]), " ", $x.a; say $x.xa(1, 2, 3), " ", $x.a"#, "4 [1 2]\n6 [1 2 3]\n"),
		PrintedCase(#"class A { has %.h; method sh(%!h) { 5 }; method xh(*%!h) { 7 } }; my $x = A.new; say $x.sh({ a => 1 }), " ", $x.h; say $x.xh(b => 2), " ", $x.h"#, "5 {a => 1}\n7 {b => 2}\n"),
		// The argument is copied, not bound.
		PrintedCase(#"class A { has $.s = 1; method m($!s) { $!s++; $!s } }; my $x = A.new; my $v = 5; say $x.m($v), " ", $v, " ", $x.s"#, "6 5 6\n"),
		PrintedCase(#"class A { has $.s = 1; method m($!s) { } }; my $x = A.new; my $v = 5; $x.m($v); $v = 9; say $x.s"#, "5\n"),
		PrintedCase(#"class A { has @.a; method m(@!a) { } }; my $x = A.new; my @v = 1, 2; $x.m(@v); @v.push(3); say $x.a, " ", $x.a =:= @v"#, "[1 2] False\n"),
		PrintedCase(#"class A { has %.a; method m(%!a) { } }; my $x = A.new; my %v = a => 1; $x.m(%v); %v<b> = 2; say $x.a.elems"#, "1\n"),
		PrintedCase(#"class A { has $.s = 1; method m(:other($!s)) { 1 } }; my $x = A.new; $x.m(:other(5)); say $x.s"#, "5\n"),
		PrintedCase(#"class A { has $.s = 1; has $.t; method m($!s, $!t) { 1 } }; my $x = A.new; $x.m(5, 6); say $x.s, " ", $x.t"#, "5 6\n"),
		PrintedCase(#"class A { has $.s = 1; method m($!s is copy) { 1 } }; my $x = A.new; $x.m(4); say $x.s"#, "4\n"),
		PrintedCase(#"class A { has $.s = 1; method m($!s is rw) { 1 } }; my $x = A.new; my $v = 4; $x.m($v); $v = 5; say $x.s"#, "4\n"),
		PrintedCase(#"class A { has $.s = 1; method m([$!s, $b]) { $b } }; my $x = A.new; say $x.m([4, 5]), " ", $x.s"#, "5 4\n"),
		PrintedCase(#"class A { has $.s = 1; method m($a, $b = $!s) { $b } }; say A.new.m(4)"#, "1\n"),
		PrintedCase(#"class A { has $.s = 1; multi method m(Int $!s) { "i" }; multi method m(Str $!s) { "s" } }; my $x = A.new; say $x.m(4), $x.s; say $x.m("a"), $x.s"#, "i4\nsa\n"),
		PrintedCase(#"class A { has $.s = 1; submethod m($!s) { 1 } }; my $x = A.new; $x.m(4); say $x.s"#, "4\n"),
		PrintedCase(#"class A { has $!s = 1; method m($s: $!s) { 1 }; method g { $!s } }; my $x = A.new; $x.m(4); say $x.g"#, "4\n"),
		PrintedCase(#"class A { has $.s = 1; method m($!s!) { 1 } }; my $x = A.new; $x.m(5); say $x.s"#, "5\n"),
		PrintedCase(#"role R { has $.x; method m($!x) { 1 } }; class A does R { }; my $a = A.new; $a.m(5); say $a.x"#, "5\n"),
		PrintedCase(#"class A { has $.x is readonly; method m($!x) { 1 } }; my $a = A.new; $a.m(3); say $a.x"#, "3\n"),
		PrintedCase(#"class A { has $.x is default(5); method m($!x) { 1 } }; my $a = A.new; $a.m(Nil); say $a.x"#, "5\n"),
		PrintedCase(#"class A { has $.s = 1; method m(Int $!s) { 1 } }; my $x = A.new; $x.m(7); say $x.s"#, "7\n"),
	]

	@Test("an attributive parameter assigns to the attribute", arguments: AttributeParameterProgramTests.assignCases)
	func assigns(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// An optional parameter without an argument writes the attribute too.
	static let absentCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.s = 1; method m(:$!s) { }; method o(:$!s = 9) { } }; my $x = A.new; $x.m(:s(5)); say $x.s; $x.m; say $x.s.raku; $x.o; say $x.s"#, "5\nAny\n9\n"),
		PrintedCase(#"class A { has $.s = 1; method m($!s?) { }; method o($!s = 9) { } }; my $x = A.new; $x.m; say $x.s.raku; $x.o; say $x.s"#, "Any\n9\n"),
		PrintedCase(#"class A { has $.x = 7; has $.z = 8; submethod BUILD(:$!x) { } }; my $a = A.new(z => 3); say $a.x.raku, " ", $a.z"#, "Any 8\n"),
		PrintedCase(#"class A { has $.x = 7; submethod BUILD(:$!x = 9) { } }; say A.new.x"#, "9\n"),
		PrintedCase(#"class A { has $.x = 7; submethod TWEAK(:$!x) { } }; say A.new.x.raku, " ", A.new(x => 3).x"#, "Any 3\n"),
		PrintedCase(#"class A { has $.x; has @.y; submethod BUILD(:$!x, :@!y) { } }; my $a = A.new(x => 5, y => [1, 2]); say $a.x, " ", $a.y"#, "5 [1 2]\n"),
		PrintedCase(#"class A { has @.x = 1, 2; submethod BUILD(:@!x) { } }; say A.new.x.raku"#, "[]\n"),
		PrintedCase(#"class A { has %.x = a => 1; submethod BUILD(:%!x) { } }; say A.new.x.raku"#, "{}\n"),
		PrintedCase(#"class A { has @.x = 1, 2; method m(:@!x) { } }; my $a = A.new; $a.m; say $a.x"#, "[]\n"),
		PrintedCase(#"class A { has Int $.x; submethod BUILD(Int :$!x) { } }; say A.new.x.raku"#, "Int\n"),
		PrintedCase(#"class A { has Int $.x = 4; submethod BUILD(:$!x = 5) { } }; say A.new.x"#, "5\n"),
		PrintedCase(#"class A { has $.x; submethod BUILD(:$x) { $!x = $x } }; say A.new(x => 3).x"#, "3\n"),
	]

	@Test("an absent argument resets the attribute", arguments: AttributeParameterProgramTests.absentCases)
	func absent(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeCases: [RaisedCase] = [
		RaisedCase(#"class A { has Int $.s = 1; method m($!s) { } }; A.new.m("a")"#, "X::TypeCheck::Assignment", #"Type check failed in assignment to $!s; expected Int but got Str ("a")"#),
		RaisedCase(#"class A { has $.s = 1; method m(Int $!s) { } }; A.new.m("a")"#, "X::TypeCheck::Binding::Parameter", #"Type check failed in binding to parameter '$!s'; expected Int but got Str ("a")"#),
		RaisedCase(#"class A { has @.a; method m(@!a) { } }; A.new.m(5)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '@!a'; expected Positional but got Int (5)"),
		RaisedCase(#"class A { has %.a; method m(%!a) { } }; A.new.m(5)"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"class A { has $.s = 1; method m($!s where * > 3) { } }; A.new.m(2)"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$!s'; expected anonymous constraint to be met but got Int (2)"),
		RaisedCase(#"class A { has Int $.x; submethod BUILD(:$!x) { } }; A.new"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!x; expected Int but got Any (Any)"),
		RaisedCase(#"class A { has Str $.x; method m(:$!x) { } }; A.new(x => "q").m"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!x; expected Str but got Any (Any)"),
		RaisedCase(#"class A { has $.s = 1; method m($!s) { } }; A.new.m"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		RaisedCase(#"class A { has $.s = 1; method n(:$!s!) { } }; A.new.n"#, "X::AdHoc", "Required named parameter 's' not passed"),
		RaisedCase(#"class A { has $.s = 1; method m($!s) { } }; A.m(4)"#, "X::AdHoc", "Cannot look up attributes in a A type object. Did you forget a '.new'?"),
	]

	@Test("the errors of an attributive parameter", arguments: AttributeParameterProgramTests.typeCases)
	func types(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let orderCases: [PrintedCase] = [
		// The condition is checked before the attribute is written.
		PrintedCase(#"class A { has $.s = 1; method m($!s where * > 3) { } }; my $x = A.new; try $x.m(2); say $x.s"#, "1\n"),
		PrintedCase(#"class A { has $.s = 1; method m($!s where { $_ > 3 }) { } }; my $x = A.new; try $x.m(2); say $x.s"#, "1\n"),
		PrintedCase(#"class A { has $.s = 1; multi method m($!s where { $_ > 3 }) { "big" }; multi method m($y) { "small" } }; my $x = A.new; say $x.m(2), " ", $x.s; say $x.m(7), " ", $x.s"#, "small 1\nbig 7\n"),
		// A call whose later parameter fails leaves the object as it was.
		PrintedCase(#"class A { has $.s = 1; method m($!s, Int $y) { } }; my $x = A.new; try $x.m(2, "a"); say $x.s"#, "1\n"),
		PrintedCase(#"class A { has $.s = 1; multi method m($!s, Int $y) { "i" }; multi method m($a, Str $y) { "s" } }; my $x = A.new; say $x.m(2, "a"), " ", $x.s"#, "s 1\n"),
		PrintedCase(#"class A { has @.a; method m(@!a) { } }; my $x = A.new; $x.m((1, 2)); say $x.a; $x.a.push(3); say $x.a"#, "[1 2]\n[1 2 3]\n"),
	]

	@Test("when the attribute is written", arguments: AttributeParameterProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nativeCases: [PrintedCase] = [
		PrintedCase(#"class A { has int $!i; has num $!n; has str $!s; method mi($!i) { }; method mn($!n) { }; method ms($!s) { }; method g { say $!i, " ", $!n, " ", $!s } }; my $o = A.new; $o.mi: 42; $o.mn: 1.5e0; $o.ms: "x"; $o.g"#, "42 1.5 x\n"),
		PrintedCase(#"class A { has int $!i; has num $!n; method mi(:$!i) { }; method mn(:$!n) { }; method g { say $!i, " ", $!n } }; my $o = A.new; $o.mi: i => 69; $o.mn: n => 2.5e0; $o.g"#, "69 2.5\n"),
		PrintedCase(#"class A { has int8 $!i; method mi($!i) { }; method g { $!i } }; my $o = A.new; $o.mi(300); say $o.g"#, "44\n"),
		PrintedCase(#"class A { has int $!i; method mi(int $!i) { }; method g { $!i } }; my $o = A.new; $o.mi(3); say $o.g"#, "3\n"),
		PrintedCase(#"class A { has int $!i = 5; method mi($!i) { }; method g { $!i } }; my $o = A.new; try $o.mi("a"); try $o.mi(1.5); say $o.g"#, "5\n"),
	]

	@Test("native attributes as parameters", arguments: AttributeParameterProgramTests.nativeCases)
	func natives(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nativeFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { has int $!i; method mi($!i) { } }; A.new.mi("a")"#, "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Str"),
		RaisedCase(#"class A { has int $!i; method mi($!i) { } }; A.new.mi(1.5)"#, "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Rat"),
		RaisedCase(#"class A { has int $!i; method mi($!i) { } }; A.new.mi(Int)"#, "X::AdHoc", "Cannot unbox a type object (Int) to int."),
		RaisedCase(#"class A { has num $!n; method mi($!n) { } }; A.new.mi(3)"#, "X::AdHoc", "This type cannot unbox to a native number: P6opaque, Int"),
		RaisedCase(#"class A { has int $!i; method mo(:$!i) { } }; A.new.mo"#, "X::AdHoc", "Cannot unbox a type object (Any) to int."),
	]

	@Test("what a native attribute cannot take", arguments: AttributeParameterProgramTests.nativeFailureCases)
	func nativeFailures(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let blockCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.foo; method b($b) { with $b -> $!foo { self } } }; say A.new.b("foo").foo"#, "foo\n"),
		PrintedCase(#"class A { has $.foo; method b { for 1, 2, 3 -> $!foo { }; $!foo } }; say A.new.b"#, "3\n"),
		PrintedCase(#"class A { has $.foo; method b { my &f = -> $!foo { $!foo + 1 }; say f(4), " ", $!foo } }; A.new.b"#, "5 4\n"),
		PrintedCase(#"class A { has $.foo; has $.bar; method b { for (1, 2), (3, 4) -> ($!foo, $!bar) { }; say $!foo, " ", $!bar } }; A.new.b"#, "3 4\n"),
		PrintedCase(#"class A { has $.foo; method b { sub f($!foo) { }; f(7); $!foo } }; say A.new.b"#, "7\n"),
		PrintedCase(#"class A { has $.foo; method b { given 5 -> $!foo { 1 }; $!foo } }; say A.new.b"#, "5\n"),
		PrintedCase(#"class A { has @.foo; method b { for (1, 2), (3, 4) -> @!foo { }; @!foo } }; say A.new.b"#, "[3 4]\n"),
	]

	@Test("a block or a sub inside a method writes the attribute", arguments: AttributeParameterProgramTests.blockCases)
	func blocks(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// `$.x` as a parameter of a method is the attribute.
	static let dotCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x is rw; method m($.x) { } }; my $a = A.new; $a.m(5); say $a.x"#, "5\n"),
		PrintedCase(#"class A { has $.x; method m($.x) { } }; my $a = A.new; $a.m(5); say $a.x"#, "5\n"),
		PrintedCase(#"class A { has $.x; method m(:$.x) { } }; my $a = A.new; $a.m(x => 5); say $a.x"#, "5\n"),
		PrintedCase(#"class A { has @.x; method m(@.x) { } }; my $a = A.new; $a.m([1, 2]); say $a.x"#, "[1 2]\n"),
		PrintedCase(#"class A { has $.x; method m($.x) { } }; say A.^find_method("m").signature.params[1].twigil"#, ".\n"),
		PrintedCase(#"class A { has $.s = 1; method m($!s) { } }; my $s = A.^find_method("m").signature; say $s.params[1].name, " ", $s.params[1].twigil"#, "$!s !\n"),
		PrintedCase(#"class A { has $.s; has $.t; method m($!s, $!t) { } }; say A.^find_method("m").signature.raku"#, ":(A $:: $!s, $!t, *%_)\n"),
	]

	@Test("$.x as a parameter and how a signature shows attributes", arguments: AttributeParameterProgramTests.dotCases)
	func dots(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let declarationCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { has $.x; submethod s($.x) { } }"#, "X::Syntax::VirtualCall", "Virtual method call $.x may not be used on partially constructed object (maybe you mean $!x for direct attribute access here?)"),
		RaisedCase(#"say 'x'; class A { has $.x; submethod TWEAK(:$.x) { } }"#, "X::Syntax::VirtualCall", nil),
		RaisedCase(#"say 'x'; sub f($!x) { }"#, "X::Syntax::NoSelf", "Variable $!x used where no 'self' is available"),
		RaisedCase(#"say 'x'; sub f(@!x) { }"#, "X::Syntax::NoSelf", "Variable @!x used where no 'self' is available"),
		RaisedCase(#"say 'x'; sub f(:$!x) { }"#, "X::Syntax::NoSelf", "Variable $!x used where no 'self' is available"),
		RaisedCase(#"say 'x'; sub f($.x) { }"#, "X::Syntax::NoSelf", "Variable $.x used where no 'self' is available"),
		RaisedCase(#"say 'x'; my $b = -> $!x { }"#, "X::Syntax::NoSelf", "Variable $!x used where no 'self' is available"),
		RaisedCase(#"say 'x'; class A { has $.x; sub f($!x) { } }"#, "X::Syntax::NoSelf", "Variable $!x used where no 'self' is available"),
		RaisedCase(#"say 'x'; method m($!x) { }"#, "X::Syntax::NoSelf", nil),
		RaisedCase(#"say 'x'; class A { method m($!nosuch) { } }"#, "X::Attribute::Undeclared", "Attribute $!nosuch not declared in class A"),
		RaisedCase(#"say 'x'; class A { method m(:$!nosuch) { } }"#, "X::Attribute::Undeclared", "Attribute $!nosuch not declared in class A"),
		RaisedCase(#"say 'x'; class A { method m(@!nosuch) { } }"#, "X::Attribute::Undeclared", "Attribute @!nosuch not declared in class A"),
		RaisedCase(#"say 'x'; class A { has $.x; method m(@!x) { } }"#, "X::Attribute::Undeclared", "Attribute @!x not declared in class A"),
		RaisedCase(#"say 'x'; class P { has $.x }; class A is P { method m($!x) { } }"#, "X::Attribute::Undeclared", "Attribute $!x not declared in class A"),
		RaisedCase(#"say 'x'; role R { method m($!x) { } }"#, "X::Attribute::Undeclared", "Attribute $!x not declared in role R"),
		RaisedCase(#"say 'x'; role R { method m($!x) { } }; class A does R { has $!x }"#, "X::Attribute::Undeclared", "Attribute $!x not declared in role R"),
		RaisedCase(#"say 'x'; class A { method m($.nosuch) { } }"#, "X::Attribute::Undeclared", nil),
	]

	@Test("where an attributive parameter cannot be written", arguments: AttributeParameterProgramTests.declarationCases)
	func declarations(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { method m($!nosuch) { } }}; say $!.symbol, " ", $!.package-kind, " ", $!.package-name, " ", $!.what"#, "$!nosuch class A attribute\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{role R { method m($!x) { } }}; say $!.package-kind"#, "role\n"),
		PrintedCase(#"class A { has $.s = 1; method m($!s) { } }; try A.new.m; say $!.^name"#, "X::AdHoc\n"),
		PrintedCase(#"class A { has Int $.s; method m($!s) { } }; try A.new.m("a"); say $!.symbol"#, "$!s\n"),
	]

	@Test("the fields of the errors of an attributive parameter", arguments: AttributeParameterProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let twigilLessCases: [PrintedCase] = [
		PrintedCase(#"class A { has $x = 3; has @y = 1, 2; method m { $x++; @y.push(3); say $x, " ", $!x, " ", @y, " ", @!y } }; A.new.m"#, "4 4 [1 2 3] [1 2 3]\n"),
		PrintedCase(#"class A { has @something is rw; method doit { @something = <1 2 3>; self!something }; method !something { "private" } }; say A.new.doit"#, "private\n"),
		PrintedCase(#"class A { has $x; method m($x) { say $x, " ", $!x.raku } }; A.new.m(4)"#, "4 Any\n"),
	]

	@Test("an attribute declared without a twigil", arguments: AttributeParameterProgramTests.twigilLessCases)
	func twigilLess(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let twigilLessFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { has @something is rw }; A.new.something"#, "X::Method::NotFound", "No such method 'something' for invocant of type 'A'")
	]

	@Test("an attribute without a twigil has no accessor", arguments: AttributeParameterProgramTests.twigilLessFailureCases)
	func twigilLessFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: is default on a multi method")
struct DefaultMultiMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { multi method d(Int $x) { 2 * $x }; multi method d(Int $x) is default { 3 * $x } }; say A.d(3)"#, "9\n"),
		// A narrower type still comes first.
		PrintedCase(#"class A { multi method d(Int $x) { "int" }; multi method d($x) is default { "any" } }; say A.d(3), " ", A.d("a")"#, "int any\n"),
		PrintedCase(#"class A { multi method d is default { "a" }; multi method d(*@a) { "b" } }; say A.d, A.d(2)"#, "ab\n"),
		PrintedCase(#"class A { multi method d(*@a) { "b" }; multi method d is default { "a" } }; say A.d, A.d(2)"#, "ab\n"),
		PrintedCase(#"class A { multi method d(Int $x) { "i" ~ callsame.raku }; multi method d(Int $x) is default { "d" ~ callsame.raku }; multi method d($x) { "any" } }; say A.d(3)"#, "d\"any\"\n"),
		PrintedCase(#"class A { multi method d(Int $x) { "A" } }; class B is A { multi method d(Int $x) { "B" } }; class C is B { multi method d(Int $x) is default { "C" } }; say B.d(1), C.d(1)"#, "BC\n"),
		PrintedCase(#"class A { multi method d(Int $x) is default { "A" } }; class B is A { multi method d(Int $x) { "B" } }; say B.d(1)"#, "B\n"),
		PrintedCase(#"class A { method d is default { "a" } }; say A.d"#, "a\n"),
		PrintedCase(#"class A { multi method d(Int $x) is default(5) { "a" } }; say A.d(1)"#, "a\n"),
	]

	@Test("is default settles a tie between multi methods", arguments: DefaultMultiMethodProgramTests.cases)
	func ties(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let failureCases: [RaisedCase] = [
		RaisedCase(#"class A { multi method d(Int $x) { }; multi method d(Int $x) { } }; A.d(3)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"class A { multi method d(Int $x) is default { }; multi method d(Int $x) is default { } }; A.d(3)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"say 'x'; my $a of Int is default("foo")"#, "X::Parameter::Default::TypeCheck", "Default value 'foo' will never bind to a variable of type Int"),
	]

	@Test("a tie that is not settled", arguments: DefaultMultiMethodProgramTests.failureCases)
	func failures(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let messageCases: [PrintedCase] = [
		PrintedCase(#"class A { multi method d(Int $x) is default { }; multi method d(Int $x) is default { } }; try A.d(3); say $!.message.lines.grep(*.contains(") is default")).elems"#, "2\n")
	]

	@Test("the signatures of an ambiguous call say which are the default", arguments: DefaultMultiMethodProgramTests.messageCases)
	func message(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
