// `is required` as whole programs: when it is checked, with what reason, and
// how it works for private, array, hash and native attributes.
//
// Expected values come from running the language, except that here a native
// attribute given zero counts as given, and a native array keeps its default
// and can be required.

import RakuKit
import Testing

@Suite("Programs: required attributes")
struct RequiredAttributeProgramTests {
	static let failureCases: [RaisedCase] = [
		RaisedCase(#"class A { has $.x is required }; A.new"#, "X::Attribute::Required", "The attribute '$!x' is required, but you did not provide a value for it."),
		RaisedCase(#"class A { has $.x is required("powod") }; A.new"#, "X::Attribute::Required", "The attribute '$!x' is required because powod,\nbut you did not provide a value for it."),
		RaisedCase(#"class A { has $.x is required("bo tak") }; A.bless"#, "X::Attribute::Required", "The attribute '$!x' is required because bo tak,\nbut you did not provide a value for it."),
		RaisedCase(#"class A { has $.x is required("a" ~ "b") }; A.new"#, "X::Attribute::Required", "The attribute '$!x' is required because ab,\nbut you did not provide a value for it."),
		// Only a string is a reason.
		RaisedCase(#"class A { has $.x is required(42) }; A.new"#, "X::Attribute::Required", "The attribute '$!x' is required, but you did not provide a value for it."),
		// A private attribute cannot be given to `new`.
		RaisedCase(#"class A { has $!x is required }; A.new"#, "X::Attribute::Required", "The attribute '$!x' is required, but you did not provide a value for it."),
		RaisedCase(#"class A { has $!x is required }; A.new(:x(3))"#, "X::Attribute::Required", "The attribute '$!x' is required, but you did not provide a value for it."),
		// An own BUILD that does not write it.
		RaisedCase(#"class A { has $.x is required; submethod BUILD { } }; A.new(:x(3))"#, "X::Attribute::Required", nil),
		// Neither TWEAK nor a default saves it.
		RaisedCase(#"class A { has $.x is required; submethod TWEAK { $!x = 42 } }; A.new"#, "X::Attribute::Required", nil),
		RaisedCase(#"class A { has $.x is required = 42 }; A.new"#, "X::Attribute::Required", nil),
		// The first missing attribute in the order of declaration.
		RaisedCase(#"class A { has $.a is required; has $.b is required }; A.new"#, "X::Attribute::Required", "The attribute '$!a' is required, but you did not provide a value for it."),
		RaisedCase(#"class A { has $.a is required; has $.b is required }; A.new(:a(1))"#, "X::Attribute::Required", "The attribute '$!b' is required, but you did not provide a value for it."),
		RaisedCase(#"class A { has @.x is required }; A.new"#, "X::Attribute::Required", "The attribute '@!x' is required, but you did not provide a value for it."),
		RaisedCase(#"class A { has %.x is required }; A.new"#, "X::Attribute::Required", "The attribute '%!x' is required, but you did not provide a value for it."),
		RaisedCase(#"class A { has &.x is required }; A.new"#, "X::Attribute::Required", "The attribute '&!x' is required, but you did not provide a value for it."),
		RaisedCase(#"class A { has int $.x is required }; A.new"#, "X::Attribute::Required", nil),
		RaisedCase(#"class A { has num $.x is required }; A.new"#, "X::Attribute::Required", nil),
		RaisedCase(#"class A { has str $.x is required }; A.new"#, "X::Attribute::Required", nil),
		RaisedCase(#"class A { has uint $.x is required }; A.new"#, "X::Attribute::Required", nil),
		RaisedCase(#"class A { has int @.a is required }; A.new"#, "X::Attribute::Required", nil),
		RaisedCase(#"role R { has $.x is required("rola") }; class A does R { }; A.new"#, "X::Attribute::Required", "The attribute '$!x' is required because rola,\nbut you did not provide a value for it."),
		// Parents are built in full before the class is checked.
		RaisedCase(#"class P { has $.p = do { say 'default p'; 1 }; submethod TWEAK { say 'P.TWEAK' } }; class A is P { has $.y is required }; A.new"#, "X::Attribute::Required", nil, printed: "default p\nP.TWEAK\n"),
		// Defaults of the class itself have not run yet.
		RaisedCase(#"class A { has $.x = do { say 'default x'; 42 }; has $.y is required }; A.new"#, "X::Attribute::Required", nil),
	]

	@Test("a missing required attribute", arguments: RequiredAttributeProgramTests.failureCases)
	func failure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let givenCases: [PrintedCase] = [
		PrintedCase(#"class A { has $!x is required; method x { $!x }; submethod BUILD(:$!x) { } }; say A.new(:x(3)).x"#, "3\n"),
		// A parameter with a twigil writes the attribute even without an argument.
		PrintedCase(#"class A { has $!x is required; method x { $!x }; submethod BUILD(:$!x) { } }; say A.new.x.raku"#, "Any\n"),
		PrintedCase(#"class A { has $.x is required; submethod BUILD(:$!x = 42) { } }; say A.new.x"#, "42\n"),
		PrintedCase(#"class A { has $.x is required; submethod BUILD { $!x = Nil } }; say A.new.x.raku"#, "Any\n"),
		PrintedCase(#"class A { has $.x is required; submethod BUILD { $!x := 5 } }; say A.new.x"#, "5\n"),
		PrintedCase(#"class A { has $.x is required }; say A.new(:x(Nil)).x.raku, ' ', A.new(:x(Mu)).x.raku"#, "Any Mu\n"),
		PrintedCase(#"class A { has @.x is required }; say A.new(:x(())).x.raku, A.new(:x(Empty)).x.raku, A.new(:x(Nil)).x.raku"#, "[][][Any]\n"),
		PrintedCase(#"class A { has %.x is required }; say A.new(:x({})).x.raku, A.new(:x(())).x.raku"#, "{}{}\n"),
		PrintedCase(#"class A { has int $.x is required }; say A.new(:x(0)).x, A.new(:x(3)).x"#, "03\n"),
		PrintedCase(#"class A { has num $.x is required }; say A.new(:x(0e0)).x, A.new(:x(3e0)).x"#, "03\n"),
		PrintedCase(#"class A { has str $.x is required }; say '[', A.new(:x('')).x, ']', A.new(:x<a>).x"#, "[]a\n"),
		PrintedCase(#"class A { has uint $.x is required }; say A.new(:x(0)).x"#, "0\n"),
		PrintedCase(#"class A { has int @.a is required }; say A.new(:a(1, 2)).a.join(',')"#, "1,2\n"),
		PrintedCase(#"class A { has int @.a = 1, 2 }; say A.new.a.join(',')"#, "1,2\n"),
		PrintedCase(#"class A { has &.x is required }; say A.new(:x({ 1 })).x.()"#, "1\n"),
		PrintedCase(#"class A { has Int $.x is required }; say A.new(:x(Int)).x.raku"#, "Int\n"),
		// A false argument of the trait asks for nothing.
		PrintedCase(#"class A { has $.x is required(False); has $.y is required("") }; say A.new.x.raku, A.new.y.raku"#, "AnyAny\n"),
		PrintedCase(#"class A { has $.x is required }; try A.new; say $!.^name, ' ', $!.name, ' ', $!.why"#, "X::Attribute::Required $!x 1\n"),
		PrintedCase(#"class A { has $.x is required("bo") }; try A.new; say $!.why"#, "bo\n"),
		PrintedCase(#"class A { has $.x is required }; try A.new; say $! ~~ X::MOP, ' ', $!.^mro.map(*.^name).join(',')"#, "True X::Attribute::Required,Exception,Any,Mu\n"),
		PrintedCase(#"class A { has $.x is required }; class B { has $.x is required("a") }; class C { has $.x }; say A.^attributes[0].required.raku, B.^attributes[0].required.raku, C.^attributes[0].required.raku"#, "1\"a\"Mu\n"),
	]

	@Test("what satisfies a required attribute", arguments: RequiredAttributeProgramTests.givenCases)
	func given(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
