// Programs with classes of their own that are numbers: a class that does
// `Real` and gives its value by `Bridge`, a class that does `Numeric` and
// gives it by `Numeric`, and classes that do `Rational`.
//
// Expected values come from running the language, not from the code under
// test.

import RakuKit
import Testing

// A number with two fixed decimal places.
private let fixedPoint = "class Fixed2 does Real { has Int $.h; multi method new(Int $a) { self.bless(:h($a * 100)) }; "
	+ "multi method new(Rat $a) { self.bless(:h(floor($a * 100))) }; method Bridge() { $.h.Bridge / 100.Bridge } }; "

private let rational = "class R does Rational[Int,Int] {}; "

@Suite("Programs: number types of the program")
struct UserNumericTypeProgramTests {
	static let realCases: [PrintedCase] = [
		PrintedCase(fixedPoint + "my $a = Fixed2.new(3); say $a ~~ Real; say $a ~~ Numeric; say $a ~~ Rational; say $a.^name", "True\nTrue\nFalse\nFixed2\n"),
		PrintedCase(fixedPoint + "my $a = Fixed2.new(3); say $a + 1; say 1 + $a; say $a * $a; say $a - 0.5; say $a / 2; say -$a; say $a % 2", "4\n4\n9\n2.5\n1.5\n-3\n1\n"),
		PrintedCase(fixedPoint + "my $a = Fixed2.new(3); my $b = Fixed2.new(5); say $a < $b; say $a == Fixed2.new(3); say $a == 3; say $a <=> $b; say $a cmp 3; say $a ** 2", "True\nTrue\nTrue\nLess\nSame\n9\n"),
		PrintedCase(fixedPoint + "my $a = Fixed2.new(-3.14); say $a.Int; say $a.Rat; say $a.Num; say $a.abs; say $a.floor; say $a.ceiling; say $a.round; say $a.truncate; say $a.sign", "-3\n-3.14\n-3.14\n3.14\n-4\n-3\n-3\n-3\n-1\n"),
		PrintedCase(fixedPoint + "say Fixed2.new(1.01).succ; say Fixed2.new(1.01).pred; say Fixed2.new(0).Bool; say Fixed2.new(1.99).Bool", "2.01\n0.010000000000000009\nFalse\nTrue\n"),
		PrintedCase(fixedPoint + "my $a = Fixed2.new(2); say $a.sqrt; say sqrt($a); say abs($a); say floor($a); say $a.Str; say $a.gist; say \"v $a\"", "1.4142135623730951\n1.4142135623730951\n2\n2\n2\n2\nv 2\n"),
		PrintedCase(fixedPoint + "my $a = Fixed2.new(255); say $a.base(16); say $a.isNaN; say Fixed2.new(0).exp; say Fixed2.new(1).log", "FF\nFalse\n1\n0\n"),
		PrintedCase("class V does Real { method Num { 2.5e0 }; method Bridge { self.Num } }; say V.new + 1; say V.new.Int; say V.new > 2", "3.5\n2\nTrue\n"),
		PrintedCase("role W does Real { method Bridge { 7e0 } }; class K does W {}; say K.new + 1; say K.new ~~ Real; say K.new ~~ Numeric", "8\nTrue\nTrue\n"),
	]

	@Test("a class that does Real computes as the number its Bridge gives", arguments: UserNumericTypeProgramTests.realCases)
	func real(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let numericCases: [PrintedCase] = [
		PrintedCase("class N does Numeric { multi method Numeric { 42 } }; say N.new + 1; say N.new == 42; say N.new ~~ Numeric; say N.new ~~ Real", "43\nTrue\nTrue\nFalse\n"),
		PrintedCase("class N does Numeric { multi method Numeric { 42 } }; say N.new.Bool; say N.new.succ; say N.new.pred", "True\n43\n41\n"),
		PrintedCase("class N does Numeric { multi method Numeric { 42 } }; say (N.new)i", "0+42i\n"),
	]

	@Test("a class that does Numeric computes as what its Numeric gives", arguments: UserNumericTypeProgramTests.numericCases)
	func numeric(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let rationalCases: [PrintedCase] = [
		PrintedCase(rational + "my $o = R.new: 6, 8; say $o.numerator; say $o.denominator; say $o.nude.raku; say $o ~~ Rational; say $o ~~ Real; say $o ~~ Numeric", "3\n4\n(3, 4)\nTrue\nTrue\nTrue\n"),
		PrintedCase(rational + "say R.new.nude.raku; say R.new(5).nude.raku; say R.new(5, 0).nude.raku", "(0, 1)\n(5, 1)\n(1, 0)\n"),
		PrintedCase(rational + "say R.new(-5, 0).nude.raku; say R.new(0, 0).nude.raku; say R.new(2, -4).nude.raku", "(-1, 0)\n(0, 0)\n(-1, 2)\n"),
		PrintedCase(rational + "say R.new(42, 31337).so; say R.new(0, 5).so; say R.new(0, 0).so", "True\nFalse\nFalse\n"),
		PrintedCase(rational + "class S is R {}; my $o = S.new: 42, 31337; say $o ~~ S & R & Rational; say $o.nude.raku; say $o.^name", "True\n(42, 31337)\nS\n"),
		PrintedCase(rational + "say R ~~ Rational; say R.^name", "True\nR\n"),
		PrintedCase("class Foo is Int {}; class Bar does Rational[Foo, Foo] {}; my $o = Bar.new: Foo.new(10), Foo.new: 20; say $o.numerator.^name; say $o.numerator; say $o.denominator; say $o.numerator eqv Foo.new(1)", "Foo\n1\n2\nTrue\n"),
	]

	@Test("a class that does Rational reduces its parts and keeps their types", arguments: UserNumericTypeProgramTests.rationalCases)
	func rationalClasses(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
