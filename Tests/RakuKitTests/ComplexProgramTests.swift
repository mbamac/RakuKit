// Programs about complex numbers: construction and text forms, arithmetic and
// comparison, the step to a real number under `$*TOLERANCE`, the functions,
// rounding, and complex numbers written as strings.
//
// Expected values come from running the language, not from the code under
// test.

import RakuKit
import Testing

@Suite("Programs: complex numbers")
struct ComplexProgramTests {
	static let textCases: [PrintedCase] = [
		PrintedCase("say Complex.new(1, 2); say Complex.new(1, 2).raku; say (1+2i).Str; say (1+2i).gist; say (-1.5-2i).raku", "1+2i\n<1+2i>\n1+2i\n1+2i\n<-1.5-2i>\n"),
		PrintedCase("say (1+2i).re; say (1+2i).im; say (1+2i).re.^name; say (1+2i).reals", "1\n2\nNum\n(1 2)\n"),
		PrintedCase("say 3i; say i; say i.raku; say 2.5i; say <1+2i>.^name", "0+3i\n0+1i\n<0+1i>\n0+2.5i\nComplex\n"),
		PrintedCase("say (0+0i).raku; say Complex.new(-0e0, -0e0).raku", "<0+0i>\n<-0-0i>\n"),
		PrintedCase("say Complex.new(1, Inf).raku; say Complex.new(NaN, NaN).Str; say Complex.new(0, -Inf).Str", "<1+Inf\\i>\nNaN+NaN\\i\n0-Inf\\i\n"),
		PrintedCase("say (1+2i).WHAT; say 2i.WHAT; say (1+2i) ~~ Complex; say (1+2i) ~~ Cool; say Complex ~~ Numeric", "(Complex)\n(Complex)\nTrue\nTrue\nTrue\n"),
		PrintedCase("say (1+2i).WHICH; say (1+2i).Bool; say (0+0i).Bool", "Complex|1|2\nTrue\nFalse\n"),
		PrintedCase(#"say (3)i; say (2i)i; my $x = 4; say ($x)i; say Inf\i; say NaN\i"#, "0+3i\n-2+0i\n0+4i\n0+Inf\\i\n0+NaN\\i\n"),
	]

	@Test("construction, the i postfix and the text forms", arguments: ComplexProgramTests.textCases)
	func textForms(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let arithmeticCases: [PrintedCase] = [
		PrintedCase("say (1+2i) + (3+4i); say (1+2i) - (3+4i); say (1+2i) * (3+4i); say (1+2i) / (3+4i); say -(1+2i); say +(1+2i)", "4+6i\n-2-2i\n-5+10i\n0.44+0.08i\n-1-2i\n1+2i\n"),
		PrintedCase("say (1+2i) + 1; say 1 + (1+2i); say (1+2i) + 0.5; say (1+2i) * 2e0; say (1+2i) / 2; say i * i", "2+2i\n2+2i\n1.5+2i\n2+4i\n0.5+1i\n-1+0i\n"),
		PrintedCase("say (1+2i) ** 2; say (1+2i) ** 0; say i²", "-3+4i\n1+0i\n-1+0i\n"),
		PrintedCase("my $z = (1+2i); $z += 1; say $z; $z *= 2; say $z", "2+2i\n4+4i\n"),
		PrintedCase("say [+] (1+2i), (3+4i), 5; my @a = (1+1i), 2, 3i; say @a.sum; say @a.map(* * 2)", "9+6i\n3+4i\n(2+2i 4 0+6i)\n"),
		// The signs of zero parts after negation and subtraction from a real number.
		PrintedCase("say (-(0+1i)).raku; say (0-(0+0i)).raku; say (-(1+0i)).raku", "<0-1i>\n<0-0i>\n<-1-0i>\n"),
		PrintedCase("say (0+0i) ** 2; say (0+0i) ** 0", "0+0i\n1+0i\n"),
		PrintedCase("say (NaN ** (1+1i)).^name; say ((1+1i) ** NaN).^name", "Num\nNum\n"),
		// A negative real base with a complex exponent takes the complex logarithm.
		PrintedCase("my $z = (-1) ** -i; say ($z.re - 23.140692632779267).abs < 1e-9; say $z.im.abs < 1e-9", "True\nTrue\n"),
	]

	@Test("arithmetic, also with real operands", arguments: ComplexProgramTests.arithmeticCases)
	func arithmetic(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let comparisonCases: [PrintedCase] = [
		PrintedCase("say (1+2i) == (1+2i); say (1+2i) == (1+3i); say (1+0i) == 1; say (1+2i) != 1", "True\nFalse\nTrue\nTrue\n"),
		PrintedCase("say (1+2i) eqv (1+2i); say (1+2i) === (1+2i); say (1+0i) === 1", "True\nTrue\nFalse\n"),
		PrintedCase("say 42 <=> 42+0i; say 42 <=> 43+0i; say (3+0i) <=> (2+0i); say (1+0i) < 2", "Same\nLess\nMore\nTrue\n"),
		// A negligible imaginary part does not keep a number from being ordered.
		PrintedCase("say 42 <=> 42+1e-15i; say 42 <=> 43+1e-15i; say 42 <=> 41+1e-15i", "Same\nLess\nMore\n"),
		PrintedCase("say 42 < 43+1e-16i", "True\n"),
		PrintedCase("try { say (2+3i) > (2+2i); CATCH { default { say .^name } } }", "X::Numeric::Real\n"),
		PrintedCase("try { say (1+2i) <=> 1; CATCH { default { say .^name } } }", "X::Numeric::Real\n"),
		PrintedCase("say (1+1e-16i) ≅ 1; say (1+1e-10i) ≅ 1; say 42 ≅ 42+0i; say 41 ≅ 42+0i", "True\nFalse\nTrue\nFalse\n"),
	]

	@Test("equality, order and approximate equality", arguments: ComplexProgramTests.comparisonCases)
	func comparisons(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let realCases: [PrintedCase] = [
		PrintedCase("say Num(3+0i); say Int(3+0i); say (3+0i).Real; say (3.5+0i).Rat; say (2+0i).Int", "3\n3\n3\n3.5\n2\n"),
		PrintedCase("try { say Num(1+2i); CATCH { default { say .^name } } }", "X::Numeric::Real\n"),
		PrintedCase("try { say (1+2i).Int; CATCH { default { say .^name } } }", "X::Numeric::Real\n"),
		PrintedCase("try { say (1+2i).sign; CATCH { default { say .^name } } }", "X::Numeric::Real\n"),
		PrintedCase("{ my $*TOLERANCE = 0.1; say Num(3+0.05i) }", "3\n"),
		PrintedCase("{ my $*TOLERANCE = 0.1; say (1+0.05i) < 2 }", "True\n"),
		PrintedCase("say (1+2i).narrow; say (2.5e0+0i).narrow.^name; say (2+0i).narrow.^name; say (0+0i).narrow", "1+2i\nNum\nInt\n0\n"),
		PrintedCase("say (1+2i).isNaN; say Complex.new(NaN, 0).isNaN", "False\nTrue\n"),
	]

	@Test("a complex number as a real one, narrow and isNaN", arguments: ComplexProgramTests.realCases)
	func real(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let functionCases: [PrintedCase] = [
		PrintedCase("say abs(3+4i); say (3+4i).abs; say (3+4i).conj", "5\n5\n3-4i\n"),
		PrintedCase("say (-4+0i).sqrt; say sqrt(2i); say (1+1i).sqrt ≅ 1.09868411346781+0.4550898605622274i", "0+2i\n1+1i\nTrue\n"),
		PrintedCase("say (0+0i).polar; say (3+4i).polar", "(0 0)\n(5 0.9272952180016122)\n"),
		PrintedCase("say unpolar(2, 0).raku; say 2.unpolar(0); say 1.cis == unpolar(1, 1); say cis(0)", "<2+0i>\n2+0i\nTrue\n1+0i\n"),
		PrintedCase("say exp(0i); say (1+0i).log; say log(-1+0i); say (-8+0i).roots(3).elems", "1+0i\n0+0i\n0+3.141592653589793i\n3\n"),
		PrintedCase("say (1.5+2.5i).floor; say (1.5+2.5i).ceiling; say (1.5+2.5i).round; say (-1.5-2.5i).truncate", "1+2i\n2+3i\n2+3i\n-1-2i\n"),
		PrintedCase("say (1.55+2.45i).round(0.1)", "1.6+2.5i\n"),
	]

	@Test("abs, conj, roots, polar, logarithm and rounding", arguments: ComplexProgramTests.functionCases)
	func functions(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let stringCases: [PrintedCase] = [
		PrintedCase(#"say "1+2i".Numeric.raku; say "1-2i".Complex; say "2i".Numeric.^name; say "Inf\\i".Numeric"#, "<1+2i>\n1-2i\nComplex\n0+Inf\\i\n"),
		PrintedCase("say val('1+2i') + 1; say val('1+2i').^name; say '1.5e0+2i'.Numeric", "2+2i\nComplexStr\n1.5+2i\n"),
	]

	@Test("a string with an imaginary part is a complex number", arguments: ComplexProgramTests.stringCases)
	func strings(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
