// Where a coercion type converts: variables, elements of arrays and hashes,
// attributes, binding, and the values returned by a routine. Parameters are
// tested on their own.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: a variable of a coercion type")
struct CoercionVariableProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my Int() $x; say $x.raku, " ", $x.VAR.of, " ", $x.VAR.default.raku"#, "Int (Int(Any)) Int\n"),
		PrintedCase(#"my Int() $x = "5"; say $x.raku; $x = "6"; say $x.raku; $x = Nil; say $x.raku; $x = Int; say $x.raku; $x = "abc"; say $x.^name"#, "5\n6\nInt\nInt\nFailure\n"),
		PrintedCase(#"my Int() $x = "5"; try { $x = Str }; say $!.message; say $x"#, "Cannot create an Int from a 'Str' type object\n5\n"),
		PrintedCase(#"my Int(Str) $x = "5"; try { my $v = 4.5; $x = $v }; say $!.message; say $x"#, "Type check failed in assignment to $x; expected Int(Str) but got Rat (4.5)\n5\n"),
		PrintedCase(#"my Int:D() $x = "5"; try { $x = Int }; say $!.^name; try { $x = Nil }; say $!.^name; say $x"#, "X::Coerce::Impossible\nX::Coerce::Impossible\n5\n"),
		PrintedCase(#"my Int:D() $x; say $x.raku"#, "Int\n"),
		PrintedCase(#"my Int() ($a, $b) = "1", "2"; say $a.raku, $b.raku"#, "12\n"),
		PrintedCase(#"my Int() $x = "5"; $x ~= "1"; say $x.raku; $x++; $x += "2"; say $x.raku"#, "51\n54\n"),
		PrintedCase(#"my Int() $x = 5; $x .= Str; say $x.raku"#, "5\n"),
		PrintedCase(#"my Int() $x is default("7"); say $x.raku"#, "7\n"),
		PrintedCase(#"my Str() $x = 5; { temp $x = 6; say $x.raku }; say $x.raku"#, "\"6\"\n\"5\"\n"),
		PrintedCase(#"state Int() $x = "5"; our Int() $y = "6"; say $x.raku, $y.raku"#, "56\n"),
		// Binding does not convert.
		PrintedCase(#"my Int() $x := "5"; say $x.raku; my Int() $y := 5; say $y.raku"#, "\"5\"\n5\n"),
		PrintedCase(#"class T { method COERCE($v) { say "c"; self.new } }; my T() $x = 5; my $y = $x; $x = $y; say 1"#, "c\n1\n"),
		PrintedCase(#"class T { method COERCE($v) { die "bad" } }; my T() $x = T; try $x = 5; say $!.message; say $x"#, "bad\n(T)\n"),
	]

	@Test("the value is converted when it is assigned", arguments: CoercionVariableProgramTests.cases)
	func variable(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; my Int(Str) $x; $x = 4.5"#, "X::Syntax::Number::LiteralType", nil),
		RaisedCase(#"say 'x'; my Int:D(Str) $x"#, "X::Syntax::Variable::MissingInitializer", "Variable definition of type Int:D(Str) needs to be given an initializer"),
		RaisedCase(#"my Callable() $c = 5"#, "X::Coerce::Impossible", "Impossible coercion from 'Int' into 'Callable': no acceptable coercion method found"),
	]

	@Test("variables that cannot be declared or filled", arguments: CoercionVariableProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: elements of a coercion type")
struct CoercionElementProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my Int() @a = "1", 2, 3.7; say @a.raku; say @a.^name, " ", @a.of"#, "Array[Int(Any)].new(1, 2, 3)\nArray[Int(Any)] (Int(Any))\n"),
		PrintedCase(#"my Int() @a; @a[2] = "5"; @a.push("6"); @a.append("7", "8"); @a.unshift("0"); say @a.elems, " ", @a.grep(*.defined).map(*.^name).unique, " ", @a[*-1].raku"#, "7 (Int) 8\n"),
		PrintedCase(#"my Int() @a; @a[1] = "1"; say @a[0].raku, " ", @a[7].raku"#, "Int Int\n"),
		PrintedCase(#"my Int() @a = "1"; @a[0] := "7"; say @a[0].raku"#, "7\n"),
		PrintedCase(#"my Int() @a; @a[0] = "x"; say @a[0].^name; @a.push("x"); say @a.elems"#, "Failure\n2\n"),
		PrintedCase(#"my Int() @a = "1", "2"; $_ = "5" for @a; say @a.raku"#, "Array[Int(Any)].new(5, 5)\n"),
		PrintedCase(#"my Int() @a = "1", "2"; say @a.WHAT === Array[Int()], " ", @a ~~ Positional[Int], " ", @a ~~ Positional[Int()]"#, "True True True\n"),
		PrintedCase(#"my Int() @a[2] = "1", "2"; @a[0] = "9"; say @a"#, "[9 2]\n"),
		PrintedCase(#"my Int() %h = a => "1"; %h<b> = "2"; %h.push((c => "3")); say %h.sort.raku; say %h.of"#, "(:a(1), :b(2), :c(3)).Seq\n(Int(Any))\n"),
		PrintedCase(#"my Int() %h; %h<a> = "x"; say %h<a>.^name; say %h<z>.raku"#, "Failure\nInt\n"),
		PrintedCase(#"my @a of Int() = "1", "2"; say @a.raku"#, "Array[Int(Any)].new(1, 2)\n"),
		PrintedCase(#"my Array[Int()] $a .= new("1", 2); say $a.raku"#, "Array[Int(Any)].new(1, 2)\n"),
		PrintedCase(#"my Rat(Str) @a = "3.141", 1.0; say @a.raku"#, "Array[Rat(Str)].new(3.141, 1.0)\n"),
	]

	@Test("every element is converted", arguments: CoercionElementProgramTests.cases)
	func element(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"my Int(Str) @a; my $v = 4.5; @a = $v,"#, "X::TypeCheck::Assignment", "Type check failed for an element of @a; expected Int(Str) but got Rat (4.5)"),
		RaisedCase(#"my Int(Str) @a; my $v = 4.5; @a[0] = $v"#, "X::TypeCheck::Assignment", "Type check failed for an element of @a; expected Int(Str) but got Rat (4.5)"),
		RaisedCase(#"my Int(Str) @a; my $v = 4.5; @a.push($v)"#, "X::TypeCheck::Assignment", "Type check failed for an element of @a; expected Int(Str) but got Rat (4.5)"),
		RaisedCase(#"my Int:D() @a = "1", 2; @a[0] = Int"#, "X::Coerce::Impossible", "Impossible coercion from 'Int' into 'Int:D': method Int returned a type object Int"),
	]

	@Test("an element outside of the source type", arguments: CoercionElementProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: an attribute of a coercion type")
struct CoercionAttributeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has Int(Str) $.x is rw }; my $o = A.new(x => "5"); say $o.x.raku; $o.x = "7"; say $o.x.raku; $o.x = Nil; say $o.x.raku"#, "5\n7\nInt\n"),
		PrintedCase(#"class A { has Int(Str) $.x is rw }; my $o = A.new(x => "5"); try { my $v = 4.5; $o.x = $v }; say $!.message; say $o.x"#, "Type check failed in assignment to $!x; expected Int(Str) but got Rat (4.5)\n5\n"),
		PrintedCase(#"class A { has Int() $.x = "9" }; say A.new.x.raku, A.new(x => 3.7).x.raku, A.new.clone(x => "4").x.raku"#, "934\n"),
		PrintedCase(#"class A { has Int() $!x; submethod BUILD(:$!x) { }; method g { $!x } }; say A.new(x => "5").g.raku"#, "5\n"),
		PrintedCase(#"class A { has Int() $!x; method s { $!x = "3"; $!x } }; say A.new.s.raku"#, "3\n"),
		PrintedCase(#"class A { has Int:D() $.x is required }; say A.new(x => "5").x.raku"#, "5\n"),
		PrintedCase(#"class A { has Int() @.a }; say A.new(a => ("1", "2")).a.raku"#, "Array[Int(Any)].new(1, 2)\n"),
		PrintedCase(#"class A { has Int() %.h }; say A.new(h => (a => "1")).h<a>.raku"#, "1\n"),
		PrintedCase(#"class A { has Int() $.x }; my $o = A.new; say $o.x.raku"#, "Int\n"),
		PrintedCase(#"class T { has $.v; method COERCE($v) { self.bless(:$v) } }; class A { has T() $.x }; say A.new(x => 5).x.v"#, "5\n"),
	]

	@Test("new, defaults, accessors and BUILD convert", arguments: CoercionAttributeProgramTests.cases)
	func attribute(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"class T { method COERCE($v) { die "bad" } }; class A { has T() $.x }; A.new(x => 5)"#, "X::AdHoc", "bad"),
		RaisedCase(#"class A { has Int(Str) $.x }; A.new(x => 4.5)"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!x; expected Int(Str) but got Rat (4.5)"),
	]

	@Test("an attribute that cannot be converted", arguments: CoercionAttributeProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a routine that returns a coercion type")
struct CoercionReturnProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f(--> Str(Int)) { my $c = 5; $c }; say f().raku, " ", f().VAR.^name"#, "\"5\" Str\n"),
		PrintedCase(#"sub f($x --> Str:D(Int:D)) { return $x }; say f(5).raku, f("a").raku"#, "\"5\"\"a\"\n"),
		PrintedCase(#"class T { method COERCE($v) { fail "bad" } }; sub f($x --> T()) { $x }; say f(5).^name"#, "Failure\n"),
		PrintedCase(#"sub f($x --> Array()) { $x }; say f((1, 2)).raku"#, "[1, 2]\n"),
		PrintedCase(#"class A { method m($x --> Int()) { $x }; multi method n($x --> Int()) { $x } }; say A.m("5").raku, A.n("6").raku"#, "56\n"),
		PrintedCase(#"my Int() sub f($x) { $x }; say f("5").raku"#, "5\n"),
		PrintedCase(#"sub f($x --> Int:D()) { $x }; say f("5").raku; say f("x").^name"#, "5\nFailure\n"),
	]

	@Test("the returned value is converted", arguments: CoercionReturnProgramTests.cases)
	func returned(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(--> Int()) { (1|2) }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int(Any) but got Junction (any(1, 2))"),
		RaisedCase(#"sub f($x --> Str:D(Int:D)) { $x }; f(Int)"#, "X::TypeCheck::Return", "Type check failed for return value; expected Str:D(Int:D) but got Int (Int)"),
		RaisedCase(#"sub f($x --> Int:D()) { $x }; f(Int)"#, "X::Coerce::Impossible", "Impossible coercion from 'Int' into 'Int:D': method Int returned a type object Int"),
		RaisedCase(#"sub f() is rw returns Int() { state $c = "5" }; f() = "7""#, "X::Assignment::RO", "Cannot modify an immutable Int (5)"),
	]

	@Test("a returned value that cannot be converted", arguments: CoercionReturnProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
