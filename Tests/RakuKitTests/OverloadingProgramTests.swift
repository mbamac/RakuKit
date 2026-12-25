// What a built-in operator calls on an object of a program: `Str`, `Stringy`
// and `gist`, `Numeric` and `Int`, `Bool` and `defined`, the index methods,
// the types that extend a built-in one, and `CALL-ME` on an object, a type
// and a role.
//
// Expected values come from running the language, not from the code under
// test.

import RakuKit
import Testing

/// A class whose conversion methods record that they were called.
private let logger = """
class L {
	has @.l;
	method Str { @!l.push: "Str"; "7" }
	method Stringy { @!l.push: "Stringy"; "8" }
	method gist { @!l.push: "gist"; "g" }
	method Numeric { @!l.push: "Numeric"; 9 }
	method Bool { @!l.push: "Bool"; True }
	method Int { @!l.push: "Int"; 5 }
	method Num { @!l.push: "Num"; 6e0 }
}
sub t(&c) { my $o = L.new; my $r = c($o); say "$r.raku() $o.l()" }

"""

@Suite("Programs: which conversion method an operator calls")
struct ConversionMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("\(logger)t({ ~$^a }); t({ \"$^a\" }); t({ $^a ~ '' })", "\"8\" Stringy\n\"8\" Stringy\n\"8\" Stringy\n"),
		PrintedCase("\(logger)t({ $^a.Str }); t({ $^a eq '7' })", "\"7\" Str\nBool::False Stringy\n"),
		PrintedCase("\(logger)t({ +$^a }); t({ $^a + 1 }); t({ $^a == 9 })", "9 Numeric\n10 Numeric\nBool::True Numeric\n"),
		PrintedCase("\(logger)t({ $^a div 2 }); t({ [10..20][$^a] }); t({ Int($^a) })", "2 Int\n15 Int\n5 Int\n"),
		PrintedCase("\(logger)t({ $^a.gist }); t({ ($^a, 1).gist })", "\"g\" gist\n\"(g 1)\" gist\n"),
		PrintedCase("\(logger)t({ [$^a, 1].join('-') }); t({ my %h; %h{$^a} = 1; %h.keys[0] })", "\"7-1\" Str\n\"7\" Str\n"),
		PrintedCase("class S { method Str { 'only-str' } }; say ~S.new; say S.new ~ ''; say [S.new].join", "only-str\nonly-str\nonly-str\n"),
		PrintedCase("class S { method Stringy { 'only-stringy' } }; say ~S.new; say S.new ~ '!'", "only-stringy\nonly-stringy!\n"),
		PrintedCase("class S { method gist { 'only-gist' } }; say S.new; say (S.new, 1)", "only-gist\n(only-gist 1)\n"),
		PrintedCase("class Bar { has $.bar is rw; method Stringy() { ~self } }; multi sub prefix:<~>(Bar $self) { $self.bar }; my $b = Bar.new; $b.bar = 'soft'; say \"$b\"", "soft\n"),
		PrintedCase("class N { method Numeric { '12' } }; say N.new + 1", "13\n"),
	]

	@Test("an operator calls the conversion method of its context", arguments: ConversionMethodProgramTests.cases)
	func conversion(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase("class N { method Num { 9e0 } }; N.new + 1", "X::Multi::NoMatch", nil),
		RaisedCase("class N { method Int { 9 } }; N.new + 1", "X::Multi::NoMatch", nil),
		RaisedCase("class N { method Str { '1' } }; uc(N.new)", "X::Method::NotFound", nil),
		RaisedCase("class R is Cool { method Str { '42' } }; +R.new", "X::Multi::NoMatch", nil),
		RaisedCase("class N { method Numeric { 9 } }; N.new < 1", "X::Multi::NoMatch", nil),
	]

	@Test("Num or Int alone do not make a number", arguments: ConversionMethodProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// A method named like an operator overloads nothing unless it is exported.
	static let methodCases: [PrintedCase] = [
		PrintedCase("class A { method postcircumfix:<{ }>($k) { 'pc' } }; my %h = a => 1; say %h<a>; say A.new<a>.defined", "1\nFalse\n"),
		PrintedCase("class A { method infix:<+>($o) { 'mine' }; method Numeric { 1 } }; say A.new + 1", "2\n"),
	]

	@Test("a method named like an operator does not overload it", arguments: ConversionMethodProgramTests.methodCases)
	func methods(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: truth and definedness of an object")
struct TruthMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"class B { method Bool { False } }; my $b = B.new; say ?$b, ' ', !$b, ' ', ($b || 5), ' ', ($b // 5).^name, ' ', $b.defined",
			"False True 5 B True\n"),
		PrintedCase("class B { method Bool { False } }; my $b = B.new; say $b ?? 1 !! 2; if $b { say 'yes' } else { say 'no' }", "2\nno\n"),
		// The result of Bool is made a Bool.
		PrintedCase("class B { method Bool { 0 } }; say ?B.new; say (B.new ?? 1 !! 2)", "False\n2\n"),
		PrintedCase(
			"class D { method defined { False } }; my $d = D.new; say (with $d { 1 } else { 2 }); say ?$d",
			"2\nFalse\n"),
		// Bool of a type object and of a value with a role mixed in.
		PrintedCase("class A { method Bool { False } }; say ?A, ' ', so A", "False False\n"),
		PrintedCase("say ?(5 but role { method Bool { False } })", "False\n"),
	]

	@Test("Bool decides truth and defined decides definedness", arguments: TruthMethodProgramTests.cases)
	func truth(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("// asks the defined method of the object")
	func definedOr() {
		withKnownIssue("// does not call a defined method of the class") {
			try expectStageOutput(PrintedCase("class D { method defined { False } }; my $d = D.new; say ($d // 5)", "5\n"))
		}
	}
}

@Suite("Programs: index methods of an object")
struct IndexMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("class P { method AT-POS($i) { \"p$i\" } }; my $p = P.new; say $p[0]; say $p[1, 2]", "p0\n(p1 p2)\n"),
		PrintedCase("class K { method AT-KEY($k) { \"k$k\" } }; my $k = K.new; say $k<a>; say $k<a b>; say $k{'c'}", "ka\n(ka kb)\nkc\n"),
		PrintedCase("class P { has @.d = 1, 2, 3; method AT-POS($i) is rw { @!d[$i] } }; my $p = P.new; $p[0] = 5; $p[1]++; say $p.d", "[5 3 3]\n"),
		PrintedCase("class A { method AT-KEY($k) { state $i = 0; ++$i } }; say A.new<foo bar>", "(1 2)\n"),
	]

	@Test("indexing calls AT-POS and AT-KEY once for each index", arguments: IndexMethodProgramTests.cases)
	func indexing(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("index methods delegated by an attribute")
	func delegated() {
		withKnownIssue("an attribute with `handles` of a list of index methods is refused") {
			try expectStageOutput(PrintedCase(
				"class P { has @.d handles <AT-POS elems EXISTS-POS> = 1, 2, 3 }; my $p = P.new; say $p[0], ' ', $p[*-1], ' ', $p[5]:exists",
				"1 3 False\n"))
		}
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase("class P { method AT-POS($i) { \"p$i\" } }; P.new[0] = 5", "X::Assignment::RO", nil),
	]

	@Test("a value from AT-POS cannot be written to", arguments: IndexMethodProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: classes that extend a built-in type")
struct DerivedTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("class D is Int { }; say (D.new(5) + 1).^name; say D.new(5).Int.^name", "Int\nD\n"),
		PrintedCase("class R is Cool { method Str { '42' } }; say R.new.chars; say R.new ~ 'x'", "2\n42x\n"),
		PrintedCase("class R is Cool { method Str { 'ab' } }; say R.new.uc; say R.new.chars; say R.new ~ 'c'", "AB\n2\nabc\n"),
		PrintedCase("class R is Cool { method Numeric { 5 } }; say R.new + 1; say R.new.abs", "6\n5\n"),
	]

	@Test("Str, Int and Cool parents give their behaviour", arguments: DerivedTypeProgramTests.cases)
	func derived(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("a class derived from Str takes its value by name")
	func derivedString() {
		withKnownIssue("a class derived from Str does not take `value` in `new`") {
			try expectStageOutput(PrintedCase(
				"class D is Str { }; my $d = D.new(value => 'abc'); say $d.Str.^name; say $d.uc.^name; say $d", "D\nD\nabc\n"))
		}
	}
}

@Suite("Programs: CALL-ME on a type and on a role")
struct TypeAndRoleCallMeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("class A { method CALL-ME(*@a) { \"c@a[]\" } }; say A.(); say A.(1, 2); say A(1)", "c\nc1 2\nc1\n"),
		PrintedCase("class A { method CALL-ME(:$a) { \"n$a.raku()\" } }; say A(:a)", "nBool::True\n"),
		PrintedCase(
			"role R { method CALL-ME($x) { \"r$x\" } }; say R.(1); say R(5); role S does R { }; say S(2)",
			"r1\nr5\nr2\n"),
		PrintedCase("role R { has $.v; method COERCE($x) { self.bless(v => $x) } }; say R('foo').v; say R('foo').^name", "foo\nR\n"),
		PrintedCase("class A { method CALL-ME($x) { 'call' } }; class B { method A { 'method' } }; say A(B.new)", "call\n"),
		PrintedCase("class A { method COERCE($x) { self.new } }; class B { method A { A.new } }; say A(B.new).^name", "A\n"),
		PrintedCase(
			"class A { has $.via; method COERCE($x) { self.bless(via => 'coerce') }; multi method new($x) { self.bless(via => 'new') } }; say A(5).via",
			"coerce\n"),
		PrintedCase("class A { has $.n; multi method new($n) { self.bless(n => $n) } }; say A(5).n", "5\n"),
		PrintedCase("class F { has $.n; method new($n) { self.bless(n => \"new $n\") } }; say F(5).n", "new 5\n"),
		PrintedCase(
			"class A { method CALL-ME(A:U: $x, $y) { $x + $y } }; say A(1, 2)", "3\n"),
		PrintedCase("class A { multi method CALL-ME($x) { 'one' }; multi method CALL-ME($x, $y) { 'two' } }; say A(1); say A(1, 2)", "one\ntwo\n"),
	]

	@Test("a type or a role is called through CALL-ME before coercion", arguments: TypeAndRoleCallMeProgramTests.cases)
	func typeCalls(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(
			"class XYX { method CALL-ME($x) { } }; XYX(:a)", "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		RaisedCase(
			"class XYZ { method CALL-ME($x) { } }; XYZ(3, 4, 5)", "X::AdHoc",
			"Too many positionals passed; expected 2 arguments but got 4"),
		RaisedCase(
			"class A { method CALL-ME(A:U: $x) { } }; A.new.(1)", "X::Parameter::InvalidConcreteness",
			"Invocant of method 'CALL-ME' must be a type object of type 'A', not an\nobject instance of type 'A'. Did you forget a 'multi'?"),
		RaisedCase(
			"class F { }; F(5)", "X::Coerce::Impossible",
			"Impossible coercion from 'Int' into 'F': no acceptable coercion method found"),
		RaisedCase("role R { }; R(5)", "X::Coerce::Impossible", nil),
		RaisedCase(
			"class F { method new($a, $b) { die 'called' } }; F(5)", "X::Coerce::Impossible",
			"Impossible coercion from 'Int' into 'F': no acceptable coercion method found"),
	]

	@Test("the arity of CALL-ME and a type that cannot be called", arguments: TypeAndRoleCallMeProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: an object with CALL-ME as code")
struct CallableObjectProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("class F does Callable { method CALL-ME($x) { $x * 2 } }; my &g = F.new; say g(4)", "8\n"),
		PrintedCase("class F { method CALL-ME(*@a) { @a.elems } }; my %h = f => F.new; say %h<f>(1, 2); say %h<f>.(|(1, 2, 3))", "2\n3\n"),
	]

	@Test("an object is called through a variable or a hash element", arguments: CallableObjectProgramTests.cases)
	func callable(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase("class F { method CALL-ME($x) { } }; my &g = F.new", "X::TypeCheck::Assignment", nil),
	]

	@Test("without Callable it is no value of a & variable", arguments: CallableObjectProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
