// Programs about the number types themselves: the text forms of `Int`, `Rat`,
// `FatRat` and `Num`, fractions with a zero denominator, the conversions
// between the types, identity, the fall of a `Rat` to a `Num` when the
// denominator outgrows 64 bits, and the roles the types do.
//
// Expected values come from running the language, not from the code under
// test.

import RakuKit
import Testing

@Suite("Programs: number types")
struct NumericTypeProgramTests {
	static let textCases: [PrintedCase] = [
		PrintedCase("say 5.Str; say 5.raku; say 5.gist; say (-5).raku; say (2**70).raku", "5\n5\n5\n-5\n1180591620717411303424\n"),
		PrintedCase("say 1.5.Str; say 1.5.raku; say 1.5.gist", "1.5\n1.5\n1.5\n"),
		PrintedCase("say (1/3).Str; say (1/3).raku; say 2.0.raku; say (-7/2).raku", "0.333333\n<1/3>\n2.0\n-3.5\n"),
		PrintedCase("say 100.Rat.raku; say (1/3*3).raku; say (-1/3).Str; say (22/7).Str; say (1/7).Str", "100.0\n1.0\n-0.333333\n3.142857\n0.142857\n"),
		PrintedCase("say (0.1 + 0.2 == 0.3); say (1/3 + 1/6).raku; say (5 - 1/2).raku", "True\n0.5\n4.5\n"),
		PrintedCase("say 1e0.Str; say 1e0.raku; say 1.5e0.gist; say 1e100.raku; say 1e-7.raku", "1\n1e0\n1.5\n1e+100\n1e-07\n"),
		PrintedCase("say (10e0**15).gist; say (10e0**16).gist", "1000000000000000\n1e+16\n"),
		PrintedCase("say (-0e0).Str; say (-0e0).raku; say (-0e0).gist", "-0\n-0e0\n-0\n"),
		PrintedCase("say Inf.raku; say (-Inf).raku; say NaN.raku; say Inf.Str; say (-Inf).gist; say NaN.gist", "Inf\n-Inf\nNaN\nInf\n-Inf\nNaN\n"),
		PrintedCase("say FatRat.new(1,3).Str; say FatRat.new(1,3).raku; say FatRat.new(4,2).raku; say FatRat.new(1,3).gist", "0.333333\nFatRat.new(1, 3)\nFatRat.new(2, 1)\n0.333333\n"),
	]

	@Test("every number type has its Str, raku and gist forms", arguments: NumericTypeProgramTests.textCases)
	func textForms(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let zeroDenominatorCases: [PrintedCase] = [
		PrintedCase("say <1/0>.raku; say <-1/0>.raku; say <0/0>.raku", "<1/0>\n<-1/0>\n<0/0>\n"),
		PrintedCase("say <1/0>.numerator; say <1/0>.denominator; say <5/0>.nude; say (-5/0).nude.raku", "1\n0\n(1 0)\n(-1, 0)\n"),
		PrintedCase("for <1/0>, <-1/0>, <0/0>, 1.5, FatRat.new(0,0) -> $r { say $r.isNaN }", "False\nFalse\nTrue\nFalse\nTrue\n"),
		PrintedCase("say NaN.Rat.raku; say Inf.Rat.raku; say (-Inf).Rat.raku; say Inf.FatRat.raku", "<0/0>\n<1/0>\n<-1/0>\nFatRat.new(1, 0)\n"),
		PrintedCase("try { say <1/0>.Str; CATCH { default { say .^name } } }", "X::Numeric::DivideByZero\n"),
		PrintedCase("try { say <1/0>.floor.sink; CATCH { default { say .^name } } }", "X::Numeric::DivideByZero\n"),
		PrintedCase("try { say <1/0>.ceiling.sink; CATCH { default { say .^name } } }", "X::Numeric::DivideByZero\n"),
		PrintedCase("say <1/0> eqv <1/0>; say <2/4> === <1/2>", "True\nTrue\n"),
	]

	@Test("a fraction with a zero denominator keeps the sign, and only some of its forms work", arguments: NumericTypeProgramTests.zeroDenominatorCases)
	func zeroDenominator(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let conversionCases: [PrintedCase] = [
		PrintedCase("say <3/4>.nude.raku; say FatRat.new(6,8).nude.raku", "(3, 4)\n(3, 4)\n"),
		PrintedCase("say 1.5.FatRat.raku; say 2.Rat.raku; say 2.FatRat.^name; say 0.333e0.Rat.raku", "FatRat.new(3, 2)\n2.0\nFatRat\n0.333\n"),
		PrintedCase("say (1/3).Rat.^name; say FatRat.new(1,3).Rat.raku", "Rat\n<1/3>\n"),
		PrintedCase("say 7/2 + 1e0; say (7/2).Int; say (7/2).Num.raku", "4.5\n3\n3.5e0\n"),
	]

	@Test("Rat, FatRat, Int and Num convert into each other", arguments: NumericTypeProgramTests.conversionCases)
	func conversions(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let identityCases: [PrintedCase] = [
		PrintedCase("say 1.5.WHICH; say 5.WHICH; say 1e0.WHICH; say FatRat.new(3,2).WHICH; say (1+2i).WHICH", "Rat|3/2\nInt|5\nNum|1\nFatRat|3/2\nComplex|1|2\n"),
		PrintedCase("say 1.5 eqv 1.5; say 1.5 eqv 1.5e0; say 1.5 eqv FatRat.new(3,2); say 2.0 eqv 2", "True\nFalse\nFalse\nFalse\n"),
	]

	@Test("WHICH and eqv tell the types apart", arguments: NumericTypeProgramTests.identityCases)
	func identity(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let degradationCases: [PrintedCase] = [
		PrintedCase("say (1/2 ** 70).WHAT; say ((1/3) ** 41).WHAT; say (FatRat.new(1,3) ** 50).WHAT", "(Num)\n(Num)\n(FatRat)\n"),
		PrintedCase("say (2/3) ** 100", "2.4596544265798292e-18\n"),
		PrintedCase("say (1/10**19).^name; say (1/10**20).^name; say 1/10**20", "Rat\nNum\n1e-20\n"),
	]

	@Test("a Rat becomes a Num when the denominator outgrows 64 bits, a FatRat does not", arguments: NumericTypeProgramTests.degradationCases)
	func degradation(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let roleCases: [PrintedCase] = [
		PrintedCase("say 1.^roles.map(*.^name); say (1+2i).^roles.map(*.^name)", "(Real Numeric)\n(Numeric)\n"),
		PrintedCase("say 1.5 ~~ Rational; say 1.5 ~~ Real; say 1.5 ~~ Numeric; say 1 ~~ Rational; say 1 ~~ Real; say FatRat.new(1,2) ~~ Rational", "True\nTrue\nTrue\nFalse\nTrue\nTrue\n"),
		PrintedCase("say (1+2i) ~~ Numeric; say (1+2i) ~~ Real; say 1e0 ~~ Real; say 1e0 ~~ Rational", "True\nFalse\nTrue\nFalse\n"),
	]

	@Test("the types do the roles Numeric, Real and Rational", arguments: NumericTypeProgramTests.roleCases)
	func roles(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
