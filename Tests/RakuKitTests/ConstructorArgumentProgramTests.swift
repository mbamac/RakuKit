// The arguments of `new` and `bless` as whole programs: positional arguments
// are refused by the default constructor, own `new` methods and `multi`
// candidates beside it, redispatch to `Mu.new`, and the old constructor forms.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: arguments of constructors")
struct ConstructorArgumentProgramTests {
	static let positionalCases: [RaisedCase] = [
		RaisedCase(#"class A { has $.x }; A.new(1)"#, "X::Constructor::Positional", "Default constructor for 'A' only takes named arguments"),
		RaisedCase(#"class A { has $.x }; A.new(1, 2, :x(1))"#, "X::Constructor::Positional", "Default constructor for 'A' only takes named arguments"),
		RaisedCase(#"class A { has $.x }; A.new({ :x(1) })"#, "X::Constructor::Positional", "Default constructor for 'A' only takes named arguments"),
		RaisedCase(#"class A { has $.x }; my %h = :x(1); A.new(%h)"#, "X::Constructor::Positional", "Default constructor for 'A' only takes named arguments"),
		RaisedCase(#"class A { has $.x }; A.new("x" => 1)"#, "X::Constructor::Positional", "Default constructor for 'A' only takes named arguments"),
		RaisedCase(#"class A { has $.x }; A.new((x => 1))"#, "X::Constructor::Positional", "Default constructor for 'A' only takes named arguments"),
		RaisedCase(#"module M { our class Foo { } }; M::Foo.new(1)"#, "X::Constructor::Positional", "Default constructor for 'M::Foo' only takes named arguments"),
		RaisedCase(#"Mu.new(1)"#, "X::Constructor::Positional", "Default constructor for 'Mu' only takes named arguments"),
		RaisedCase(#"Any.new(1)"#, "X::Constructor::Positional", "Default constructor for 'Any' only takes named arguments"),
		RaisedCase(#"class A { has $.x; multi method new($v) { self.new(:x($v)) } }; A.new(1, 2)"#, "X::Constructor::Positional", "Default constructor for 'A' only takes named arguments"),
		RaisedCase(#"class A { has $.x }; A.bless(1)"#, "X::AdHoc", "Too many positionals passed; expected 1 argument but got 2"),
		RaisedCase(#"class A { has $.x }; A.bless(A.CREATE, :x(1))"#, "X::AdHoc", "Too many positionals passed; expected 1 argument but got 2"),
		RaisedCase(#"class A { has $.x; method new($v) { self.bless(:x($v)) } }; A.new"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		RaisedCase(#"class A { has $.x }; new A"#, "X::Obsolete", nil),
		RaisedCase(#"class A { has $.x }; new A(:x(1))"#, "X::Obsolete", nil),
	]

	@Test("positional arguments and old forms are refused", arguments: ConstructorArgumentProgramTests.positionalCases)
	func positional(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let allowedCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x }; try A.new(1); say $!.^name, ' ', $!.type.raku"#, "X::Constructor::Positional A\n"),
		PrintedCase(#"class A { has $.x }; my %h = :x(1); say A.new(|%h).x, A.new(|(x => 2)).x"#, "12\n"),
		// Unknown named arguments are ignored.
		PrintedCase(#"class A { has $.x }; say A.new(:y(3), :zz).raku"#, "A.new(x => Any)\n"),
		PrintedCase(#"class A { has $.x; has $.new-ish }; say A.new(:x(1), :new-ish(3)).new-ish"#, "3\n"),
		PrintedCase(#"class A { has $.x }; say (A.new: :x(1)).x, (A.new: x => 2).x, (new A: x => 3).x"#, "123\n"),
		PrintedCase(#"say Mu.new.^name, ' ', Any.new.^name, ' ', Mu.new(:a(1)).^name"#, "Mu Any Mu\n"),
		PrintedCase(#"class A is Mu { has $.x }; say A.new(:x(1)).x"#, "1\n"),
		PrintedCase(#"class A { has $.x; has $.y; method new($x, *%h) { self.bless(:$x, |%h) } }; say A.new(1).x, A.new(1, :y(2)).y"#, "12\n"),
		// A `multi method new` adds a candidate beside the inherited one.
		PrintedCase(#"class A { has $.x; multi method new($v) { self.new(:x($v)) } }; say A.new(1).x, A.new(:x(2)).x, A.new.x.raku"#, "12Any\n"),
		PrintedCase(#"class A { has $.x; method new(:$x) { self.Mu::new(:x($x + 1)) } }; say A.new(:x(1)).x"#, "2\n"),
		PrintedCase(#"class A { has $.x; method new($v) { nextwith(:x($v)) } }; say A.new(1).x"#, "1\n"),
		PrintedCase(#"class A { has $.x; method new($v) { my $o = callwith(:x($v)); $o } }; say A.new(1).x"#, "1\n"),
		PrintedCase(#"class A { has $.x; method new(*%h) { callsame } }; class B is A { has $.y; method new(*%h) { my $o := callsame; $o } }; my $b = B.new(:x(1), :y(2)); say $b.x, $b.y"#, "12\n"),
		PrintedCase(#"class A { has $.x; method new { self.bless } }; class B is A { has $.c is rw; method new { my $o = callsame; $o.c = 42; $o } }; say B.new.c"#, "42\n"),
		// A submethod `new` is not inherited.
		PrintedCase(#"class A { has $.x; submethod new(:$x) { self.bless(:x($x * 2)) } }; class B is A { }; say A.new(:x(1)).x, B.new(:x(1)).x"#, "21\n"),
	]

	@Test("own constructors and named arguments", arguments: ConstructorArgumentProgramTests.allowedCases)
	func allowed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
