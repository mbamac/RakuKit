// A coercion type as a value, the form `T(...)` in an expression (a type or a
// call), coercive candidates of a multi and coercion types made from the
// parameter of a generic role.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: a coercion type as a value")
struct CoercionTypeValueProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say Int().^name, " ", Int().raku, " ", Int().gist; say Int(Str).^name, " ", Int(Str).raku, " ", Int(Str).gist"#, "Int(Any) Int(Any) (Int(Any))\nInt(Str) Int(Str) (Int(Str))\n"),
		PrintedCase(#"say Int:D().^name; say Int(Str(Any)).^name"#, "Int:D(Any)\nInt(Str(Any))\n"),
		PrintedCase(#"say Int().HOW.^name; say Int(Str).^target_type, Int(Str).^constraint_type, Int().^constraint_type"#, "Perl6::Metamodel::CoercionHOW\n(Int)(Str)(Any)\n"),
		PrintedCase(#"say Int() === Int(Any), " ", Int() =:= Int(), " ", Int() === Int, " ", Int(Str) eqv Int(Str), " ", Int(Str).WHAT === Int(Str)"#, "True True False True True\n"),
		PrintedCase(#"say Int ~~ Int(Str), " ", Str ~~ Int(Str), " ", Rat ~~ Int(Str)"#, "True True False\n"),
		PrintedCase(#"say Int(Str) ~~ Int, " ", Int(Str) ~~ Str, " ", Int(Str) ~~ Int(), " ", Int(Str) ~~ Cool, " ", Int(Str) ~~ Any"#, "True False True True True\n"),
		PrintedCase(#"say 5 ~~ Int(Str), " ", "x" ~~ Int(Str), " ", 5.5 ~~ Int(Str), " ", 5 ~~ Int:D(), " ", Mu ~~ Int()"#, "True True False True False\n"),
		PrintedCase(#"say 5.isa(Int()), " ", 5.does(Int())"#, "False True\n"),
		PrintedCase(#"given "7" { when Int(Str) { say "yes" }; default { say "no" } }"#, "yes\n"),
		PrintedCase(#"say Int().defined, " ", ?Int(Str), " ", Int().DEFINITE"#, "False False False\n"),
		PrintedCase(#"say Int().^archetypes.coercive; say Int().^nominalize, Int().^nominal_target"#, "1\n(Int)(Int)\n"),
		PrintedCase(#"class T { method cm { self.^name } }; say T().cm, " ", T(Int).cm"#, "T(Any) T(Int)\n"),
		PrintedCase(#"class T { }; say T(Int).^name"#, "T(Int)\n"),
	]

	@Test("its name, identity and the values it matches", arguments: CoercionTypeValueProgramTests.cases)
	func value(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let coerceMethodCases: [PrintedCase] = [
		PrintedCase(#"say Int(Str).^coerce("8").raku, " ", Int().^coerce("8").raku, " ", Int(Str).^coerce(5).raku"#, "8 8 5\n"),
		PrintedCase(#"try Int(Str).^coerce(4.5); say $!.message"#, "Impossible coercion from 'Rat' into 'Int': value is of unacceptable type Rat\n"),
		PrintedCase(#"say Array[Int()].^name"#, "Array[Int(Any)]\n"),
		PrintedCase(#"say (sub (Int(Str) $x) { }).signature.raku; say (sub (Int() $x) { }).signature.params[0].type.^name"#, ":(Int(Str) $x)\nInt(Any)\n"),
		PrintedCase(#"sub f(Int(Str) $x) { }; say &f.signature.params[0].type.^name, " ", &f.signature.params[0].coerce_type.raku, " ", &f.signature.params[0].raku"#, "Int(Str) Int Int(Str) $x\n"),
		PrintedCase(#"sub f(--> Int()) { "5" }; say &f.returns.^name, " ", &f.signature.raku"#, "Int(Any) :( --> Int(Any))\n"),
		PrintedCase(#"sub f(Int(Str) $x) { }; say &f.cando(\("5")).elems, &f.cando(\(5.5)).elems, &f.cando(\(5)).elems, " ", &f.signature.ACCEPTS(\("5")), " ", &f.signature.ACCEPTS(\(5.5))"#, "101 True False\n"),
	]

	@Test("coerce, parameters and signatures of a coercion type", arguments: CoercionTypeValueProgramTests.coerceMethodCases)
	func introspection(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"Int().new"#, "X::AdHoc", "You cannot create an instance of this type (Int(Any))"),
		RaisedCase(#"Int().new(5)"#, "X::AdHoc", "You cannot create an instance of this type (Int(Any))"),
		RaisedCase(#"Int().^mro"#, "X::Method::NotFound", nil),
		RaisedCase(#"say 'x'; role R { }; class B does R() { }"#, "X::Composition::NotComposable", "R(Any) is not composable, so B cannot compose it"),
		RaisedCase(#"say 'x'; my Int(Str, Rat) $x"#, "X::Comp::FailGoal", nil),
		RaisedCase(#"say 'x'; sub f(Int(Str, Rat) $x) { }"#, "X::Comp::FailGoal", nil),
		RaisedCase(#"say 'x'; my Int():D $x"#, "X::Syntax::Malformed", nil),
	]

	@Test("what a coercion type does not allow", arguments: CoercionTypeValueProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	@Test("a coercion type cannot be a parent")
	func parent() throws {
		try expectNotCompiled("class A is Int(Str) { }")
	}
}

@Suite("Programs: T(...) in an expression")
struct CoercionCallProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say Int("8").raku, " ", Int(8.5).raku, " ", Int(5).raku"#, "8 8 5\n"),
		PrintedCase(#"say Int().^name, " ", Int(Any).^name, " ", Int(Nil).^name"#, "Int(Any) Int(Any) Int(Nil)\n"),
		PrintedCase(#"say Int("x").^name"#, "Failure\n"),
		PrintedCase(#"my $v = "7"; my \a = -42; say Int($v).raku, Int(a).raku, Str(a).raku"#, "7-42\"-42\"\n"),
		PrintedCase(#"say Int.("8").raku"#, "8\n"),
		PrintedCase(#"say Str(5).raku, " ", Str(5, 6).raku, " ", Array(1, 2).raku, " ", List(5).raku"#, "\"5\" \"5 6\" [1, 2] (5,)\n"),
		PrintedCase(#"say Int:D("8").raku"#, "8\n"),
		PrintedCase(#"say Any(5), Mu(5), Cool(5)"#, "555\n"),
		PrintedCase(#"class T { has $.v; method CALL-ME($x) { "called $x" } }; say T(5); say T().^name; say T(Int).^name"#, "called 5\nT(Any)\nT(Int)\n"),
		PrintedCase(#"class T { has $.v; multi method new($x) { self.bless(v => $x) } }; say T(5); say T(5, 6)"#, "T.new(v => 5)\nT.new(v => $(5, 6))\n"),
		PrintedCase(#"class T { has $.v; method COERCE($x) { self.bless(v => $x) } }; say T(5).v, " ", T((5, 6)).v.raku, " ", T(5, 6).v.raku, " ", T(T.new(v => 9)).v, " ", T([5]).v.raku"#, "5 (5, 6) (5, 6) 9 [5]\n"),
		PrintedCase(#"role R { has Str:D $.attr is required; multi method new(Int:D $n) { self.new(attr => $n.Str) }; multi method COERCE(Str:D $s) { R.new(attr => $s) } }; say R("a").attr, R(42).attr"#, "a42\n"),
		PrintedCase(#"role R { multi method COERCE(Str:D $s) { self.new } }; say R("a").^name, " ", R("a") ~~ R"#, "R True\n"),
		PrintedCase(#"subset P of Int where * > 3; say P("5"), P(5), " ", P().^name"#, "55 P(Any)\n"),
		// A routine of the same name is reached only through its sigil.
		PrintedCase(#"class T { }; sub T(|c) { "sub {c.raku}" }; say T().^name; say T(Str).^name; say &T(); say &T(Str)"#, "T(Any)\nT(Str)\nsub \\()\nsub \\(Str)\n"),
		PrintedCase(#"sub T(|c) { "sub {c.raku}" }; class T { }; say T().^name; say T(Str).^name"#, "T(Any)\nT(Str)\n"),
		PrintedCase(#"sub Int(|c) { "sub {c.raku}" }; say Int().^name, " ", Int("8").raku"#, "Int(Any) 8\n"),
		PrintedCase(#"class T { }; sub T() { "sub" }; say T().^name; say T"#, "T(Any)\n(T)\n"),
	]

	@Test("an empty list or a type name gives the type, a value calls", arguments: CoercionCallProgramTests.cases)
	func calls(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// A coercion type called as a value turns its argument into its target.
	static let typeCallCases: [PrintedCase] = [
		PrintedCase(#"say Int(Str)("8").raku"#, "8\n"),
		PrintedCase(#"say Int()("8").raku"#, "8\n"),
		PrintedCase(#"my $t = Int(Str); say $t.^name, " ", $t("8").raku, " ", $t.("8").raku"#, "Int(Str) 8 8\n"),
		PrintedCase(#"say Int(Str:D).^name"#, "Int(Str:D)\n"),
	]

	@Test("a coercion type that is called converts", arguments: CoercionCallProgramTests.typeCallCases)
	func typeCalled(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"Int(Str)(4.5)"#, "X::Coerce::Impossible", "Impossible coercion from 'Rat' into 'Int': value is of unacceptable type Rat"),
		RaisedCase(#"Int("8", :a)"#, "X::Coerce::Impossible", "Impossible coercion from 'Str' into 'Int': named arguments passed"),
		RaisedCase(#"Int(:a)"#, "X::Method::NotFound", nil),
		RaisedCase(#"Int.()"#, "X::Method::NotFound", nil),
		RaisedCase(#"Int.CALL-ME("8")"#, "X::Method::NotFound", nil),
		RaisedCase(#"class T { }; T(5)"#, "X::Coerce::Impossible", "Impossible coercion from 'Int' into 'T': no acceptable coercion method found"),
		RaisedCase(#"Positional(5)"#, "X::Coerce::Impossible", "Impossible coercion from 'Int' into 'Positional': no acceptable coercion method found"),
		RaisedCase(#"class T { has $.v; multi method new($x) { self.bless(v => $x) } }; T(v => 5)"#, "X::Method::NotFound", nil),
		RaisedCase(#"role R { multi method COERCE(Str:D $s) { self.new } }; R(4.5)"#, "X::Coerce::Impossible", nil),
		RaisedCase(#"subset P of Int where * > 3; P("2")"#, "X::Coerce::Impossible", "Impossible coercion from 'Str' into 'P': method Int returned an instance of Int"),
		RaisedCase(#"int("8")"#, "X::Coerce::Impossible", "Impossible coercion from 'Str' into 'int': method int returned an instance of Int"),
		RaisedCase(#"say 'x'; Int(Nowhere)"#, "X::Undeclared::Symbols", nil),
	]

	@Test("calls that cannot convert", arguments: CoercionCallProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: coercive candidates of a multi")
struct CoercionMultiProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"multi f(Int() $x) { "Int()" }; multi f(Int $x) { "Int" }; try f(5); say $!.^name; say f("5"), " ", f(5.5)"#, "X::Multi::Ambiguous\nInt() Int()\n"),
		PrintedCase(#"multi f(Int() $x) { "Int()" }; multi f(Cool $x) { "Cool" }; say f(5), " ", f("5"), " ", f([1]), " ", f(Any)"#, "Int() Cool Cool Int()\n"),
		PrintedCase(#"multi f(Int() $x) { "Int()" }; multi f(Any $x) { "Any" }; say f(5); my $v = "5"; try f($v); say $!.^name"#, "Int()\nX::Multi::Ambiguous\n"),
		PrintedCase(#"multi f(Int() $x) { "Int()" }; multi f(Str() $x) { "Str()" }; say f(5), " ", f("5"); try f(5.5); say $!.^name"#, "Int() Str()\nX::Multi::Ambiguous\n"),
		PrintedCase(#"multi f(Int(Cool) $x) { "Int(Cool)" }; multi f(Str $x) { "Str" }; say f(5), " ", f("5"), " ", f(5.5)"#, "Int(Cool) Str Int(Cool)\n"),
		PrintedCase(#"multi f(Int(Cool:D) $x) { "D" }; multi f(Cool:U $x) { "U" }; say f(5), f("5"), f(Str), f(Int)"#, "DDUD\n"),
		// The candidate is chosen before the conversion, which does not undo the choice.
		PrintedCase(#"multi f(Int() $x) { "Int() {$x.^name}" }; multi f(Rat $x) { "Rat" }; say f("x"); say f(1.5); say f(1.5e0)"#, "Int() Failure\nRat\nInt() Int\n"),
		PrintedCase(#"multi f(Int() $x where * > 3) { "big" }; multi f($x) { "any" }; say f("5"), " ", f("2")"#, "big any\n"),
		PrintedCase(#"subset F of Int(); multi f(F $x) { $x.raku }; say f("42"), f(42)"#, "4242\n"),
		PrintedCase(#"subset F of Int(); multi f(F $x) { "F" }; multi f(Str $x) { "S" }; say f("42"), f(42)"#, "SF\n"),
		PrintedCase(#"proto f(Int() $x) {*}; multi f(Int $x) { "I" }; multi f(Str $x) { "S" }; say f("5"), f(5)"#, "SI\n"),
		PrintedCase(#"proto f(Int() $x) { {*} }; multi f($x) { $x.raku }; say f("5")"#, "\"5\"\n"),
		PrintedCase(#"class A { multi method m(Int() $x) { "c$x" }; multi method m(Int $x) { "i$x" } }; say A.m("5"); try A.m(5); say $!.^name"#, "c5\nX::Multi::Ambiguous\n"),
		PrintedCase(#"multi f(Int() $x) { "a" }; multi f(Int() $x, Int() $y) { "b" }; say f("1"), f("1", "2")"#, "ab\n"),
		PrintedCase(#"multi f(Int() $x) { "a" }; multi f(Int(Any) $x) { "b" }; try f("1"); say $!.^name"#, "X::Multi::Ambiguous\n"),
	]

	@Test("the source type orders the candidates", arguments: CoercionMultiProgramTests.cases)
	func multi(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; multi f(Int:D(Str) $x) { }; f(4.5)"#, "X::TypeCheck::Argument", nil),
		RaisedCase(#"say 'x'; multi f(Int(Str) $x) { }; multi f(Str $x) { }; f(5.5)"#, "X::TypeCheck::Argument", nil),
	]

	@Test("a literal that no candidate takes is refused when compiling", arguments: CoercionMultiProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a coercion type from the parameter of a role")
struct CoercionGenericProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role R[::T] { method foo(T $v) { $v }; method ty { T.^name } }; class C does R[Str:D(Numeric)] { }; say C.new.foo(pi).^name, " ", C.ty"#, "Str Str:D(Numeric)\n"),
		PrintedCase(#"role R[::T1, ::T2] { method foo(T1 $a, T2 $b) { ($a, $b) } }; class C does R[Int:D(Str), Bool(Any)] { }; say C.new.foo("42", 0).raku; say C.^roles[0].^name"#, "(42, Bool::False)\nR[Int:D(Str),Bool(Any)]\n"),
		PrintedCase(#"role R[::T] { method foo(T() $v) { $v }; method ty { T().^name } }; class C does R[Int] { }; say C.new.foo("5").raku, " ", C.ty"#, "5 Int(Any)\n"),
		PrintedCase(#"role R[::T, ::S] { method foo(T(S) $v) { $v }; method ty { T(S).^name } }; class C does R[Int, Str] { }; say C.new.foo("5").raku, " ", C.ty"#, "5 Int(Str)\n"),
		PrintedCase(#"role R[::T] { has T $.v; has T @.a; method r(--> T) { "8" }; method l { my T $x = "6"; $x } }; class C does R[Int()] { }; say C.new(v => "5", a => ("1", "2")).v.raku; say C.new(a => ("1",)).a[0].raku; say C.r.raku, C.l.raku"#, "5\n1\n86\n"),
		PrintedCase(#"role R[::T] { has T() $.v }; class C does R[Int] { }; say C.new(v => "5").v.raku"#, "5\n"),
		PrintedCase(#"class V { has $.v; method COERCE(::?CLASS:U: Any:D $v) { self.new(:$v) } }; role R[::T] { method foo(T $x) { $x } }; class C does R[V:D(Int)] { }; say C.new.foo(42).v"#, "42\n"),
		PrintedCase(#"sub f(::T $x, T() $y) { $y.raku }; say f(5, "6"); say f("a", 6)"#, "6\n\"6\"\n"),
		PrintedCase(#"role R[Int() $x] { method m { $x.raku } }; class C does R["5"] { }; say C.m"#, "5\n"),
		PrintedCase(#"role R[::T] { method m { T.^name } }; say R[Int(Str)].new.m"#, "Int(Str)\n"),
		PrintedCase(#"class Bar { method m(::?CLASS() $x) { $x.^name }; method COERCE($v) { self.new } }; say Bar.m(5)"#, "Bar\n"),
		PrintedCase(#"role R { method COERCE($v) { self.new }; method m(::?CLASS() $x) { $x.^name } }; class C does R { }; say C.m(5)"#, "C\n"),
	]

	@Test("T, T() and T(S) after the substitution", arguments: CoercionGenericProgramTests.cases)
	func generic(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"role R[::T] { method foo(T $v) { $v } }; class C does R[Str:D(Numeric)] { }; C.new.foo([1, 2])"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$v'; expected Str:D(Numeric) but got Array ([1, 2])"),
		RaisedCase(#"role R[::T, ::S] { method foo(T(S) $v) { $v } }; class C does R[Int, Str] { }; C.new.foo(4.5)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$v'; expected Int(Str) but got Rat (4.5)"),
	]

	@Test("the refusal names the substituted type", arguments: CoercionGenericProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
