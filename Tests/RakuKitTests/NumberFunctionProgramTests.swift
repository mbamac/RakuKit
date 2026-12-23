// Programs about the number functions: rounding, `base` and `parse-base`,
// `polymod`, `expmod`, primality, greatest common divisor and least common
// multiple, the highest and lowest set bit, roots, powers and logarithms,
// signs and narrowing, random numbers, and strings read as numbers.
//
// Expected values come from running the language, not from the code under
// test. Which numbers a seed gives is not pinned, only that it gives them
// again.

import RakuKit
import Testing

@Suite("Programs: number functions")
struct NumberFunctionProgramTests {
	static let roundingCases: [PrintedCase] = [
		PrintedCase("say 2.5.round; say (-2.5).round; say 2.5.floor; say 2.5.ceiling; say (-2.5).truncate; say (-7/2).floor", "3\n-2\n2\n3\n-2\n-4\n"),
		PrintedCase("say round(2.6); say floor(-2.6); say ceiling(-2.6); say truncate(-2.6)", "3\n-3\n-2\n-2\n"),
		PrintedCase("say 2.5.round.^name; say 1.5e0.floor.^name; say 7.round(2); say 7.round(2).^name", "Int\nInt\n8\nInt\n"),
		// The result of rounding to a unit has the type of the unit.
		PrintedCase("say 3.14159.round(0.01); say 3.14159.round(0.01).^name; say 3.14159e0.round(0.01).^name", "3.14\nRat\nRat\n"),
		PrintedCase("say 1234.round(100); say 1.5.round(1e0).^name", "1200\nNum\n"),
	]

	@Test("rounding, and the type of the result", arguments: NumberFunctionProgramTests.roundingCases)
	func rounding(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let radixCases: [PrintedCase] = [
		PrintedCase("say 255.base(16); say (-255).base(2); say 10.base(36); say 10.5.base(10, 3); say (1/3).base(10, 4)", "FF\n-11111111\nA\n10.500\n0.3333\n"),
		PrintedCase("say 3.14.base(10); say (1/3).base(3); say 10.5.base(2)", "3.14\n0.1\n1010.1\n"),
		PrintedCase("say (1/3).base-repeating.raku; say (19/55).base-repeating(10).raku; say 0.5.base-repeating(2).raku", "(\"0.\", \"3\")\n(\"0.3\", \"45\")\n(\"0.1\", \"\")\n"),
		PrintedCase("say '1010'.parse-base(2); say 'ff'.parse-base(16); say '-ff'.parse-base(16); say 'z'.parse-base(36)", "10\n255\n-255\n35\n"),
		PrintedCase("say '1.8'.parse-base(16); say parse-base('101', 2)", "1.5\n5\n"),
		PrintedCase("try { say '2'.parse-base(2); CATCH { default { say .^name } } }", "X::Str::Numeric\n"),
		PrintedCase("try { say '1'.parse-base(37).sink; CATCH { default { say .^name } } }", "X::Syntax::Number::RadixOutOfRange\n"),
		// All the digits of a fraction, when there is an end to them.
		PrintedCase("say (1/128).base(10, *); say (1/3).base(3, *); try { (1/3).base(10, *).sink; CATCH { default { say .^name } } }", "0.0078125\n0.1\nX::OutOfRange\n"),
		PrintedCase("try { say 5.base(37).sink; CATCH { default { say .^name } } }", "X::OutOfRange\n"),
		PrintedCase("try { say 1.5.base(1).sink; CATCH { default { say .^name } } }", "X::OutOfRange\n"),
	]

	@Test("base, base-repeating and parse-base", arguments: NumberFunctionProgramTests.radixCases)
	func radixes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let polymodCases: [PrintedCase] = [
		PrintedCase("say 1234567.polymod(10, 10, 10); say 86400.polymod(60, 60, 24); say 100.polymod(7)", "(7 6 5 1234)\n(0 0 0 1)\n(2 14)\n"),
		PrintedCase("say (2**70).polymod(2**32).raku", "(0, 274877906944).Seq\n"),
		PrintedCase("say 120.polymod(10 xx 2)", "(0 2 1)\n"),
		// An endless list of divisors stops when nothing is left.
		PrintedCase("say 10.polymod(10 xx *); say 0.polymod(10 xx *)", "(0 1)\n()\n"),
		PrintedCase("try { say (-1).polymod(2).sink; CATCH { default { say .^name } } }", "X::OutOfRange\n"),
		PrintedCase("try { say 5.polymod(0).List; CATCH { default { say .^name } } }", "X::Numeric::DivideByZero\n"),
	]

	@Test("polymod gives the remainders and the last quotient", arguments: NumberFunctionProgramTests.polymodCases)
	func polymod(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let expmodCases: [PrintedCase] = [
		PrintedCase("say 7.expmod(3, 10); say expmod(2, 100, 1000); say 3.expmod(-1, 7); say 4.expmod(13, 497)", "3\n376\n5\n445\n"),
		PrintedCase("say 3.expmod(-4, 4); say -3.expmod(-4, 4); say 42.expmod(-1, 1)", "1\n-1\n0\n"),
		// The result lies from 0 up to the modulus; modulo 1 it is 0.
		PrintedCase("say (-3).expmod(3, 7); say 3.expmod(2, 1); try { say 3.expmod(2, 0); CATCH { default { say 'died' } } }", "1\n0\ndied\n"),
		PrintedCase("try { say 42.expmod(-42, 42); CATCH { default { say 'died' } } }", "died\n"),
		PrintedCase("try { say 42.expmod(-1, 7); CATCH { default { say 'died' } } }", "died\n"),
		PrintedCase("say 2988348162058574136915891421498819466320163312926952423791023078876139.expmod(2351399303373464486466122544523690094744975233415544072992656881240319, 10**40)", "1527229998585248450016808958343740453059\n"),
	]

	@Test("expmod, also with a negative exponent", arguments: NumberFunctionProgramTests.expmodCases)
	func expmod(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let divisorCases: [PrintedCase] = [
		PrintedCase("say 7.is-prime; say 1.is-prime; say (-3).is-prime; say 0.is-prime", "True\nFalse\nFalse\nFalse\n"),
		PrintedCase("say is-prime(2**127 - 1); say (2**128).is-prime; say 561.is-prime", "True\nFalse\nFalse\n"),
		PrintedCase("say 12 gcd 18; say 12 lcm 18; say (2**70) gcd (2**35); say -4 lcm 6", "6\n36\n34359738368\n12\n"),
		PrintedCase("say [gcd] 100, 75, 50; say [lcm] 1..10", "25\n2520\n"),
		PrintedCase("say 1024.msb; say 1024.lsb; say (-1024).msb; say (-1024).lsb; say 0.msb; say 0.lsb; say (2**100).msb", "10\n10\n10\n10\nNil\nNil\n100\n"),
		PrintedCase("say (-1).msb; say (-2).msb; say (-129).msb; say (-128).msb; say 255.msb; say (-12).lsb", "0\n1\n8\n7\n7\n2\n"),
	]

	@Test("primality, gcd, lcm, msb and lsb", arguments: NumberFunctionProgramTests.divisorCases)
	func divisors(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let logarithmCases: [PrintedCase] = [
		PrintedCase("say sqrt(16); say 2.sqrt; say (0e0).sqrt; say (4/9).sqrt", "4\n1.4142135623730951\n0\n0.6666666666666666\n"),
		PrintedCase("say sqrt(-1); say (-4).sqrt; say log(-1)", "NaN\nNaN\nNaN\n"),
		PrintedCase("say log(1); say log(8, 2); say log2(8); say 100.log10; say log(0)", "0\n3\n3\n2\n-Inf\n"),
		PrintedCase("say exp(0); say 1.exp; say exp(2, 3); say 10.log; say log(100, 10)", "1\n2.718281828459045\n9\n2.302585092994046\n2\n"),
		// The logarithm of a number beyond the range of a Num is finite.
		PrintedCase("say (10**1000).log10; say (10**1000).log10 == 1000", "1000\nTrue\n"),
		PrintedCase("say 3.exp(2); say 3.exp(2).^name; try { say 8.log(1).sink; CATCH { default { say .^name } } }", "8\nInt\nX::Numeric::DivideByZero\n"),
	]

	@Test("roots, powers and logarithms, NaN for a negative number", arguments: NumberFunctionProgramTests.logarithmCases)
	func logarithms(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let signCases: [PrintedCase] = [
		PrintedCase("say (-3).abs; say abs(-3.5); say (-2**70).abs; say (-0e0).abs; say (-1/3).abs", "3\n3.5\n1180591620717411303424\n0\n0.333333\n"),
		PrintedCase("say (-3).sign; say 0.sign; say 2.5.sign; say NaN.sign; say (-Inf).sign", "-1\n0\n1\nNaN\n-1\n"),
		PrintedCase("say 2.0.narrow.^name; say 2.5.narrow.^name; say 2e0.narrow.^name; say 2.5e0.narrow.^name", "Int\nRat\nInt\nNum\n"),
		PrintedCase("say <2+0i>.narrow.^name; say FatRat.new(4,2).narrow.^name", "Int\nInt\n"),
		PrintedCase("say (-7) mod 2; say 7.5 % 2; say 5e0 mod 2e0; say Inf % 2; say 5e0 % Inf", "1\n1.5\n1\nNaN\nNaN\n"),
		// `mod` needs an integer quotient: an infinity or NaN has none.
		PrintedCase("try { say Inf mod 2e0; CATCH { default { say .^name } } }; try { say NaN mod 2e0; CATCH { default { say .^name } } }", "X::Numeric::CannotConvert\nX::Numeric::CannotConvert\n"),
		PrintedCase("try { say 5 mod Inf; CATCH { default { say .^name } } }", "X::Numeric::CannotConvert\n"),
	]

	@Test("abs, sign, narrow and the remainder", arguments: NumberFunctionProgramTests.signCases)
	func signs(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let randomCases: [PrintedCase] = [
		PrintedCase("say (rand < 1) && (rand >= 0); say 10.rand < 10; say (-5).rand <= 0", "True\nTrue\nTrue\n"),
		PrintedCase("say rand.WHAT; say 5.rand.WHAT", "(Num)\n(Num)\n"),
		PrintedCase("say srand(7); say srand(7).^name", "7\nInt\n"),
		PrintedCase("sub r($s) { srand($s); for 1..99 { rand }; rand }; say r(314159) == r(314159); say r(0) == r(0); say r(0) != r(1)", "True\nTrue\nTrue\n"),
		// Every routine that draws is ruled by the seed.
		PrintedCase("sub p($s) { srand($s); ((^100).roll(5).List, (1..20).pick(*).List, 5.rand, <a b c d>.pick(*).List, <a b c d>.roll, (1..6).rand).raku }; say p(3) eq p(3); say p(3) ne p(4)", "True\nTrue\n"),
	]

	@Test("random numbers stay in range, and a seed repeats them", arguments: NumberFunctionProgramTests.randomCases)
	func random(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let numificationCases: [PrintedCase] = [
		PrintedCase("say '3'.Int; say '3.5'.Numeric.raku; say '1e3'.Numeric.raku; say '0x1F'.Int; say ' 42 '.Int", "3\n3.5\n1000e0\n31\n42\n"),
		PrintedCase("say '-7/2'.Numeric.raku; say '1_000'.Int", "-3.5\n1000\n"),
		PrintedCase("try { say +\"abc\"; CATCH { default { say .^name } } }", "X::Str::Numeric\n"),
		PrintedCase("try { say 'x1'.Int + 1; CATCH { default { say .^name; say .source; say .pos } } }", "X::Str::Numeric\nx1\n0\n"),
		PrintedCase("say val('42').raku; say val('4.5').raku; say val('4e0').raku; say val('abc').raku; say <42>.^name", "IntStr.new(42, \"42\")\nRatStr.new(4.5, \"4.5\")\nNumStr.new(4e0, \"4e0\")\n\"abc\"\nIntStr\n"),
		PrintedCase("say val('1+2i').raku; say <1+2i>.^name", "ComplexStr.new(<1+2i>, \"1+2i\")\nComplex\n"),
		PrintedCase("say Int.new(5); say Int.new('42'); say Int.new", "5\n42\n0\n"),
		PrintedCase("class Foo is Int {}; say Foo.new(42); say Foo.new(42).^name; say Foo.new(42) + 1; say (Foo.new(42) + 1).^name", "42\nFoo\n43\nInt\n"),
	]

	@Test("strings read as numbers, val, and Int.new", arguments: NumberFunctionProgramTests.numificationCases)
	func numification(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
