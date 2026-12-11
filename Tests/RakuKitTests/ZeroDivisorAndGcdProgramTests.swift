// Three groups of operator behaviour run as whole programs through the
// public API: `++` and `--` on a range, a zero divisor for `div`, `%`, `%%`
// and `mod`, and the operators `gcd` and `lcm` (zero, negative operands,
// operands beyond 64 bits, operands that are not `Int`).
//
// Expected values come from running the language, not from the code under
// test; each program is a line of `t/agents/test-writer/e18/snippets9.txt`,
// run one process per line with a time limit (`out9.txt`).
//
// Not pinned on purpose: `0 lcm 0` (the reference stops with an internal
// "Value out of range" error that no test of the language asks for), the
// numerator of a failure whose dividend is a `Rat` or a `Num` (this
// implementation leaves the field out) and the "Did you mean" tail of the
// message about a missing method.

import RakuKit
import Testing

private func expectPrinted(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

// MARK: ++ and -- on a range

@Suite("Programs: ++ and -- on a range")
struct RangeStepProgramTests {
	// A range has neither `succ` nor `pred`, so the step operators die with a
	// missing-method error and leave the variable as it was.
	static let cases: [PrintedCase] = [
		PrintedCase("my $r = 1..3; try { $r++ }; say $!.^name; say $!.method; say $!.typename; say $r", "X::Method::NotFound\nsucc\nRange\n1..3\n"),
		PrintedCase("my $r = ^5; try { $r-- }; say $!.^name; say $!.method; say $!.typename; say $r", "X::Method::NotFound\npred\nRange\n^5\n"),
		PrintedCase("my $r = 1..3; try { ++$r }; say $!.method; try { --$r }; say $!.method; say $r", "succ\npred\n1..3\n"),
		PrintedCase("my $r = 1..3; try { my $s = $r++; say 'no' }; say $!.^name; say $r", "X::Method::NotFound\n1..3\n"),
		PrintedCase("try { (1..3).succ }; say $!.method; try { (^5).pred }; say $!.method", "succ\npred\n"),
		PrintedCase(
			"my $r = 1..3; try { $r++ }; say $!.message.starts-with(\"No such method 'succ' for invocant of type 'Range'\")", "True\n"),
		PrintedCase(
			"my $r = ^5; try { $r-- }; say $!.message.starts-with(\"No such method 'pred' for invocant of type 'Range'\")", "True\n"),
		PrintedCase("my $r = 1..3; say $r.WHAT; say $r.defined; try { $r++ }; say $r.WHAT", "(Range)\nTrue\n(Range)\n"),
	]

	@Test("a step operator on a range is a missing-method error and changes nothing", arguments: RangeStepProgramTests.cases)
	func steps(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: A zero divisor

@Suite("Programs: a zero divisor for div, %, %% and mod")
struct ZeroDivisorProgramTests {
	static let cases: [PrintedCase] = [
		// `div`, `%` and `%%` with an integer dividend give a Failure that carries the operator and the dividend.
		PrintedCase(
			"my $f = 9 div 0; say $f.^name; say $f.handled; my $e = $f.exception; say $e.^name; say $e.using; say $e.numerator; say $e.message",
			"Failure\nFalse\nX::Numeric::DivideByZero\ndiv\n9\nAttempt to divide 9 by zero using div\n"),
		PrintedCase(
			"my $f = 9 % 0; say $f.^name; my $e = $f.exception; say $e.^name; say $e.using; say $e.numerator; say $e.message",
			"Failure\nX::Numeric::DivideByZero\n%\n9\nAttempt to divide 9 by zero using %\n"),
		PrintedCase("my $f = (-7) div 0; say $f.exception.numerator; say $f.exception.using", "-7\ndiv\n"),
		PrintedCase(
			"my $f = 100000000000000000000 div 0; say $f.exception.numerator; say $f.exception.message",
			"100000000000000000000\nAttempt to divide 100000000000000000000 by zero using div\n"),
		PrintedCase("my $f = 100000000000000000000 % 0; say $f.exception.numerator; say $f.exception.using", "100000000000000000000\n%\n"),
		PrintedCase(
			"my $f = 100000000000000000000 %% 0; say $f.^name; say $f.exception.numerator; say $f.exception.using",
			"Failure\n100000000000000000000\ninfix:<%%>\n"),
		PrintedCase("my $f = 0 div 0; say $f.^name; say $f.exception.numerator; my $g = 0 % 0; say $g.^name; say $g.exception.numerator", "Failure\n0\nFailure\n0\n"),
		// A Rat or Num dividend, or a Num or Rat zero for `div`, still gives a Failure of the same class.
		PrintedCase("my $f = -7.5 div 0; say $f.^name; say $f.exception.^name; say $f.exception.using", "Failure\nX::Numeric::DivideByZero\ndiv\n"),
		PrintedCase("my $f = 7 div 0.0; say $f.^name; say $f.exception.^name; say $f.exception.using", "Failure\nX::Numeric::DivideByZero\ndiv\n"),
		PrintedCase("my $f = 7 div 0e0; say $f.^name; say $f.exception.^name; say $f.exception.using", "Failure\nX::Numeric::DivideByZero\ndiv\n"),
		PrintedCase("my $f = 5 % 0e0; say $f.^name; say $f.exception.numerator; say $f.exception.using", "Failure\n5\n%\n"),
		PrintedCase("my $f = 1e0 % 0; say $f.^name; say $f.exception.^name", "Failure\nX::Numeric::DivideByZero\n"),
		PrintedCase("say (5 %% 0e0).^name", "Failure\n"),
		// The failure is undefined and false; using it as a value throws.
		PrintedCase("my $f = 9 div 0; say $f.defined; say so $f; say (9 div 0) // 'undef'", "False\nFalse\nundef\n"),
		PrintedCase("my $f = 9 % 0; say $f.defined; say (9 % 0) // 'undef'", "False\nundef\n"),
		PrintedCase("try { say 9 div 0 }; say $!.^name; say $!.message", "X::Numeric::DivideByZero\nAttempt to divide 9 by zero using div\n"),
		PrintedCase("try { say 9 % 0 }; say $!.^name; say $!.message", "X::Numeric::DivideByZero\nAttempt to divide 9 by zero using %\n"),
		// `mod` throws at once, naming `div` because it is built on it.
		PrintedCase(
			"try { say 9 mod 0 }; say $!.^name; say $!.message; say $!.using; say $!.numerator",
			"X::Numeric::DivideByZero\nAttempt to divide 9 by zero using div\ndiv\n9\n"),
		PrintedCase(
			"try { say 1 mod 0 }; say $!.^name; say $!.message; say $!.using; say $!.numerator",
			"X::Numeric::DivideByZero\nAttempt to divide 1 by zero using div\ndiv\n1\n"),
		PrintedCase(
			"try { say 100000000000000000000 mod 0 }; say $!.^name; say $!.message",
			"X::Numeric::DivideByZero\nAttempt to divide 100000000000000000000 by zero using div\n"),
		PrintedCase("try { say 5.5 mod 0 }; say $!.^name; say $!.message", "X::Numeric::DivideByZero\nAttempt to divide 5.5 by zero using div\n"),
		PrintedCase("try { say 5.5 mod 0e0 }; say $!.^name; say $!.message", "X::Numeric::DivideByZero\nAttempt to divide 5.5 by zero using div\n"),
		PrintedCase("try { say 5 mod 0.0 }; say $!.^name; say $!.message", "X::Numeric::DivideByZero\nAttempt to divide 5 by zero using div\n"),
		// `%` with a Rat dividend or a Rat divisor throws at once; the message names the floor it cannot take.
		PrintedCase("try { say 1.5 % 0 }; say $!.^name; say $!.message", "X::Numeric::DivideByZero\nAttempt to divide by zero when calling .floor on Rational\n"),
		PrintedCase("try { say <3/2> % 0 }; say $!.^name; say $!.message", "X::Numeric::DivideByZero\nAttempt to divide by zero when calling .floor on Rational\n"),
		PrintedCase("try { say 5 % 0.0 }; say $!.^name; say $!.message", "X::Numeric::DivideByZero\nAttempt to divide by zero when calling .floor on Rational\n"),
		// A non-zero divisor is unaffected.
		PrintedCase("say 7 mod 3; say -7 mod 3; say 7 mod -3; say -7 mod -3; say 5.5 mod 2", "1\n2\n-2\n-1\n1.5\n"),
		PrintedCase("say 7 % 3; say -7 % 3; say 7 % -3; say -7 % -3; say 5.5 % 2", "1\n2\n-2\n-1\n1.5\n"),
		PrintedCase("say 7 div 2; say -7 div 2; say 7 div -2; say -7 div -2; say 7.5 div 2", "3\n-4\n-4\n3\n3\n"),
	]

	@Test("division by zero is a failure or an exception that names the operator and the dividend", arguments: ZeroDivisorProgramTests.cases)
	func zeroDivisor(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: gcd and lcm

@Suite("Programs: the operators gcd and lcm")
struct GcdAndLcmProgramTests {
	static let cases: [PrintedCase] = [
		// Zero and negative operands: the result is never negative.
		PrintedCase("say 0 gcd 0; say 0 gcd 5; say 5 gcd 0; say -4 gcd 6; say -4 gcd -6; say 4 gcd -6; say 0 gcd -0", "0\n5\n5\n2\n2\n2\n0\n"),
		PrintedCase("say 0 lcm 5; say 5 lcm 0; say -4 lcm 6; say -4 lcm -6; say 4 lcm -6; say 0 lcm -5", "0\n0\n12\n12\n12\n0\n"),
		PrintedCase("say (0 lcm 5).^name; say (0 gcd 0).^name; say (-4 lcm -6).^name; say (-4 gcd 6).^name", "Int\nInt\nInt\nInt\n"),
		// Operands beyond 64 bits, on either side and with either sign.
		PrintedCase(
			"say 18446744073709551616 gcd 4294967296; say 18446744073709551616 gcd 12; say 36893488147419103232 gcd 24",
			"4294967296\n4\n8\n"),
		PrintedCase(
			"say 18446744073709551616 lcm 6; say 18446744073709551615 lcm 18446744073709551617",
			"55340232221128654848\n340282366920938463463374607431768211455\n"),
		PrintedCase("say (18446744073709551616 lcm 6).^name; say (36893488147419103232 gcd 24).^name", "Int\nInt\n"),
		PrintedCase(
			"say -18446744073709551616 gcd 12; say 18446744073709551616 gcd -12; say -18446744073709551616 lcm 3; say 0 gcd 18446744073709551616; say 0 lcm 18446744073709551616",
			"4\n4\n55340232221128654848\n18446744073709551616\n0\n"),
		PrintedCase(
			"say 9223372036854775807 gcd 9223372036854775806; say 9223372036854775807 lcm 2; say -9223372036854775808 gcd 4; say -9223372036854775808 lcm 3",
			"1\n18446744073709551614\n4\n27670116110564327424\n"),
		PrintedCase(
			"say 123123123123123123123123123 gcd 3; say 123123123123123123123123123 gcd 2; say 3 gcd 123123123123123123123123123; say 7 gcd 123123123123123123123123123",
			"3\n1\n3\n1\n"),
		PrintedCase(
			"say 123123123123123123123123123123 gcd 123123123123123123123123123; say 123123123123123123123123123123 lcm 123123123123123123123123123",
			"123\n123246369492615738861985108107984861738615492369246123\n"),
		PrintedCase(
			"say 123123123123123123123123123 lcm 3; say 123123123123123123123123123 lcm 2; say 3 lcm 123123123123123123123123123; say 7 lcm 123123123123123123123123123",
			"123123123123123123123123123\n246246246246246246246246246\n123123123123123123123123123\n861861861861861861861861861\n"),
		PrintedCase("say -123123123123123123123123123 lcm 2; say -123123123123123123123123123 gcd 3", "246246246246246246246246246\n3\n"),
		// A Rat or a Num is cut to an Int first (towards zero), then the result is an Int.
		PrintedCase("say 1.5 gcd 6; say 7.9 gcd 4.9; say -7.9 gcd 4.9; say 10.1 gcd 5.3; say (10.1 gcd 5.3).^name", "1\n1\n1\n5\nInt\n"),
		PrintedCase("say 1e0 gcd 6; say 6.9e0 gcd 4e0; say 10.1e0 gcd 5.3e0; say (10.1e0 gcd 5.3e0).^name", "1\n2\n5\nInt\n"),
		PrintedCase(
			"say 10.1 lcm 5.3; say (10.1 lcm 5.3).^name; say 10.1e0 lcm 5.3e0; say (10.1e0 lcm 5.3e0).^name; say -7.9 lcm 4.9",
			"10\nInt\n10\nInt\n28\n"),
		PrintedCase("say <6/1> gcd 4; say <7/2> gcd 4; say <7/2> lcm 4; say 3.0 gcd 6.0; say <9/3> lcm 2", "2\n1\n12\n3\n6\n"),
		// A string is numified; one that is no number is an error.
		PrintedCase(
			"say '12' gcd '18'; say '12' lcm '18'; say ('12' gcd '18').^name; say '12.7' gcd '18'; say '12.7' lcm '18'; say '12' gcd 18.5; say 12 lcm '18.5'",
			"6\n36\nInt\n6\n36\n6\n36\n"),
		PrintedCase(
			"try { say 'abc' gcd 4 }; say $!.^name; say $!.message",
			"X::Str::Numeric\nCannot convert string to number: base-10 number must begin with valid digits or '.' in '<HERE>abc' (indicated by <HERE>)\n"),
		PrintedCase("try { say 4 lcm 'x' }; say $!.^name", "X::Str::Numeric\n"),
		// Infinity and NaN cannot become an Int.
		PrintedCase("try { say Inf gcd 4 }; say $!.^name; say $!.message", "X::Numeric::CannotConvert\nCannot convert Inf to Int\n"),
		PrintedCase("try { say NaN lcm 4 }; say $!.^name; say $!.message", "X::Numeric::CannotConvert\nCannot convert NaN to Int\n"),
		PrintedCase("try { say -Inf gcd 4 }; say $!.^name; say $!.message", "X::Numeric::CannotConvert\nCannot convert -Inf to Int\n"),
		// Chains, precedence, the reduction, the assignment forms and the routine names.
		PrintedCase("say 12 gcd 18 gcd 27; say 4 lcm 6 lcm 10; say 12 gcd 18 == 6; say 4 lcm 6 + 1", "3\n60\nTrue\n13\n"),
		PrintedCase("say 25 gcd 26; say 1 lcm 2 lcm 3; say 50 gcd 70 gcd 100 gcd 2005", "1\n6\n5\n"),
		PrintedCase("my $x = 12; $x gcd= 18; say $x; $x lcm= 4; say $x", "6\n12\n"),
		PrintedCase("say infix:<gcd>(12, 18); say infix:<lcm>(4, 6)", "6\n12\n"),
	]

	@Test("gcd and lcm cut to Int, accept any size and never give a negative result", arguments: GcdAndLcmProgramTests.cases)
	func gcdAndLcm(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
