// The operators of the first operator stage, run as whole programs through
// the public API: the order values and the comparison operators, `min`,
// `max` and `minmax`, `%%`, the boolean operators called by their routine
// names (also with no argument and with one), the numeric routines, the
// successor and predecessor of strings and booleans, `sort` with a block,
// assignment into a list with a `*`, `eqv` on objects, named Unicode
// sequences and the minus sign U+2212.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of `t/agents/test-writer/e18/snippets*.txt`,
// run one process per line with a time limit. Where this implementation
// differs on purpose, the test says what it pins and why.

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

// MARK: Order

@Suite("Programs: the Order values")
struct OrderValueProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say Less; say Same; say More", "Less\nSame\nMore\n"),
		PrintedCase("say Less.raku; say (Less, More).raku", "Order::Less\n(Order::Less, Order::More)\n"),
		PrintedCase("say +Less; say (+Less).^name; say +Same; say +More", "-1\nInt\n0\n1\n"),
		PrintedCase("say Less + 1", "0\n"),
		PrintedCase("say Less ~~ Int; say More ~~ Order; say Same.^name", "True\nTrue\nOrder\n"),
		PrintedCase("say Less.kv", "(Less -1)\n"),
		PrintedCase("say More.pair", "More => 1\n"),
		PrintedCase("say Same.Bool; say Less.Bool", "False\nTrue\n"),
		PrintedCase("say Less.Bool; say Same.Bool; say More.Bool; say Less.Bool.^name", "True\nFalse\nTrue\nBool\n"),
		// The successor and predecessor stop at the ends and stay Order values.
		PrintedCase("say More.succ; say Less.succ; say Same.succ; say Less.pred; say More.pred; say Same.pred", "More\nSame\nMore\nLess\nSame\nLess\n"),
		PrintedCase("say More.succ.^name; say Less.pred.^name; say Same.succ.^name", "Order\nOrder\nOrder\n"),
		PrintedCase("say Less.Real; say Less.Real.^name; say More.Real; say Same.Real.^name; say Same.Real", "-1\nInt\n1\nInt\n0\n"),
		PrintedCase("say Less.Int; say More.Int; say Less.Numeric", "-1\n1\n-1\n"),
		PrintedCase("say Less.key; say Less.value", "Less\n-1\n"),
		PrintedCase("say Less.WHAT; say Less.defined; say Order.WHAT", "(Order)\nTrue\n(Order)\n"),
		PrintedCase("say (Less, Same, More).map(*.Int)", "(-1 0 1)\n"),
		PrintedCase("say Less < More; say Less == -1; say Less eq 'Less'; say Less ~ ''", "True\nTrue\nTrue\nLess\n"),
		PrintedCase("say Less.Str; say Less.gist; say \"{Same}\"", "Less\nLess\nSame\n"),
		PrintedCase("say (1 cmp 2) == Less; say (2 cmp 1) === More", "True\nTrue\n"),
		PrintedCase("say Order::Less; say Order::More.raku", "Less\nOrder::More\n"),
		PrintedCase("say (3 <=> 3) + 5", "5\n"),
		PrintedCase("say (1 <=> 2).raku; say (1 <=> 2).WHAT", "Order::Less\n(Order)\n"),
		PrintedCase("say ('a' leg 'b').WHAT", "(Order)\n"),
	]

	@Test("the three values print, convert and compare like the language's", arguments: OrderValueProgramTests.cases)
	func values(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Comparison

@Suite("Programs: cmp, <=>, leg, before, after and =~=")
struct ComparisonProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say 1 <=> 2; say 2 <=> 2; say 3 <=> 2", "Less\nSame\nMore\n"),
		PrintedCase("say 1 cmp 2; say 'a' cmp 'b'; say 'b' cmp 'a'; say 1 cmp 1", "Less\nLess\nMore\nSame\n"),
		// NaN has no order for <=>, and the answer is Nil.
		PrintedCase("say NaN <=> 1; say 1 <=> NaN", "Nil\nNil\n"),
		PrintedCase("say <1/0> <=> <-1/0>", "More\n"),
		PrintedCase("say <-1/0> <=> <1/0>", "Less\n"),
		PrintedCase("say <1/0> <=> <1/0>", "Same\n"),
		PrintedCase("say 'a' leg 'b'; say 'b' leg 'a'; say 'a' leg 'a'; say 10 leg 9", "Less\nMore\nSame\nLess\n"),
		// cmp of different kinds compares as text unless both are numbers.
		PrintedCase("say 1 cmp 'a'; say 'a' cmp 1; say 10 cmp '9'", "Less\nMore\nLess\n"),
		PrintedCase(
			"say NaN cmp NaN; say Inf cmp 1; say -Inf cmp 1; say Inf cmp Inf; say 1 cmp Inf; say 1 cmp -Inf",
			"Same\nMore\nLess\nSame\nLess\nMore\n"),
		PrintedCase("say Inf cmp 'a'; say 'a' cmp Inf", "More\nLess\n"),
		PrintedCase(
			"say (1, 2) cmp (1, 3); say (1, 2, 3) cmp (1, 2); say (1, 2) cmp (1, 2); say () cmp (1,)",
			"Less\nMore\nSame\nLess\n"),
		PrintedCase("say (1..3) cmp (1..4); say (1..3) cmp (1..3); say (2..3) cmp (1..9)", "Less\nSame\nMore\n"),
		PrintedCase("say 5 cmp (1..3); say 0 cmp (1..3)", "More\nLess\n"),
		PrintedCase("say (1, 2) cmp (1..2)", "Same\n"),
		PrintedCase("say v1.2 cmp v1.10; say v1.2 cmp v1.2", "Less\nSame\n"),
		PrintedCase("say (a => 1) cmp (a => 2); say (a => 2) cmp (a => 1); say (a => 1) cmp (b => 0)", "Less\nMore\nLess\n"),
		PrintedCase("say {a => 1} cmp {a => 2}; say {a => 1, b => 2} cmp {b => 2, a => 1}", "Less\nSame\n"),
		PrintedCase("say 1/3 cmp 0.5; say 0.5 cmp 1/3; say 0.5 cmp 1/2", "Less\nMore\nSame\n"),
		PrintedCase(
			"say Rat.new(1, 0) cmp Rat.new(-1, 0); say Rat.new(1, 0) cmp Inf; say Rat.new(0, 0) cmp 0; "
				+ "say Rat.new(-1, 0) cmp -Inf; say Rat.new(1, 0) cmp 5",
			"More\nSame\nMore\nSame\nMore\n"),
		PrintedCase("say FatRat.new(1, 0) cmp 1; say FatRat.new(1, 3) cmp 1/3", "More\nSame\n"),
		PrintedCase("say 3 <=> 2.5; say 2.5 <=> 3; say '3' <=> 3; say 1/2 <=> 0.5", "More\nLess\nSame\nSame\n"),
		PrintedCase("say 3 cmp 3.0; say 3 cmp 3e0", "Same\nSame\n"),
		PrintedCase("say 'a' cmp 'B'; say 'A' cmp 'b'", "More\nLess\n"),
		PrintedCase("say 1.0 cmp 1; say 0.5e0 cmp 1/2", "Same\nSame\n"),
		PrintedCase("say (2**70) cmp (2**70 + 1); say (2**70) cmp 1e30; say -(2**70) cmp 0", "Less\nLess\nLess\n"),
		PrintedCase("say 9 <=> 10; say '9' leg '10'; say 9 cmp 10", "Less\nMore\nLess\n"),
		PrintedCase("say () cmp (); say (1,) cmp ()", "Same\nMore\n"),
		PrintedCase("say Nil cmp Nil", "Same\n"),
		PrintedCase("say Any cmp Any", "Same\n"),
		PrintedCase("say NaN <=> NaN; say Inf <=> Inf; say Inf <=> -Inf; say -Inf <=> 0", "Nil\nSame\nMore\nLess\n"),
		PrintedCase("say 1 before 2; say 2 before 1; say 'a' after 'b'; say 'b' after 'a'; say 1 before 1", "True\nFalse\nFalse\nTrue\nFalse\n"),
		PrintedCase("say 3 before 3.5", "True\n"),
		PrintedCase("say 'abc' before 'abd'; say 'abc' after 'abd'", "True\nFalse\n"),
		// The same routines called by name.
		PrintedCase(
			"say infix:«<=>»(2, 1); say infix:<leg>('a', 'b'); say infix:<cmp>(1, 1); say infix:<cmp>('b', 'a')",
			"More\nLess\nSame\nMore\n"),
		// Approximate equality: the default tolerance, the dynamic variable and the named argument.
		PrintedCase("say 1 =~= 1; say 1 =~= 1.1; say 0.1 + 0.2 =~= 0.3; say 0.1 + 0.2 == 0.3", "True\nFalse\nTrue\nTrue\n"),
		PrintedCase("{ my $*TOLERANCE = 0.1; say 1 =~= 1.05; say 1 =~= 1.5 }", "True\nFalse\n"),
		PrintedCase("say infix:<=~=>(1, 1.05, :tolerance(0.1)); say infix:<=~=>(1, 1.05)", "True\nFalse\n"),
		PrintedCase("say Inf =~= Inf; say Inf =~= 1; say -Inf =~= -Inf; say 0 =~= 0", "True\nFalse\nTrue\nTrue\n"),
	]

	@Test("the comparison operators give the order the language gives", arguments: ComparisonProgramTests.cases)
	func comparisons(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Operators with no argument and with one

@Suite("Programs: operators called by name with few arguments")
struct FewArgumentOperatorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say infix:<before>(); say infix:<after>(); say infix:<before>(1); say infix:<after>('x')", "True\nTrue\nTrue\nTrue\n"),
		PrintedCase("say infix:<===>(); say infix:<===>(1)", "True\nTrue\n"),
		PrintedCase("say infix:<==>(); say infix:<==>(5); say infix:<!=>(); say infix:<!=>(5)", "True\nTrue\nTrue\nTrue\n"),
		PrintedCase("say infix:<->(); say infix:<->(42); say infix:<->(5, 3); say infix:<−>(42)", "0\n42\n2\n42\n"),
		PrintedCase("say infix:<−>(10, 4)", "6\n"),
		PrintedCase("say infix:<&&>(1, 2); say infix:<&&>(0, 2); say infix:<||>(0, 3); say infix:<||>(4, 3); say infix:<//>(Any, 4); say infix:<//>(0, 4)", "2\n0\n3\n4\n4\n0\n"),
		PrintedCase("say infix:<and>(0, 5); say infix:<and>(1, 5); say infix:<or>(0, 5); say infix:<or>(2, 5)", "0\n5\n5\n2\n"),
		PrintedCase("say infix:<^^>(1, 0); say infix:<^^>(1, 1).raku; say infix:<^^>(0, 0); say infix:<xor>(0, 7); say infix:<xor>(1, 1).raku", "1\nNil\n0\n7\nNil\n"),
		PrintedCase(
			"say infix:<&&>(); say infix:<||>(); say infix:<//>().raku; say infix:<^^>(); say infix:<and>(); say infix:<or>(); say infix:<xor>()",
			"True\nFalse\nAny\nFalse\nTrue\nFalse\nFalse\n"),
		PrintedCase("say infix:<&&>(5); say infix:<||>(0); say infix:<//>(0); say infix:<^^>(5); say infix:<xor>(0)", "5\n0\n0\n5\n0\n"),
		PrintedCase("say infix:<&&>(1, 0, 3); say infix:<||>(0, 0, 7); say infix:<//>(Any, Any, 9); say infix:<&&>(1, 2, 3)", "0\n7\n9\n3\n"),
		// The assignment operator takes its first argument as a container.
		PrintedCase("my $x = 1; infix:<=>($x, 5); say $x", "5\n"),
		PrintedCase("my $x = 1; say infix:<=>($x, 5); say $x", "5\n5\n"),
		PrintedCase("say not(0); say not(1); say so(0); say so('a'); say not('a'); say so(Any)", "True\nFalse\nFalse\nTrue\nFalse\nFalse\n"),
		PrintedCase("say so 3; say not 3; say (so 0).^name", "True\nFalse\nBool\n"),
	]

	@Test("an operator named like a routine takes any number of arguments the language allows", arguments: FewArgumentOperatorProgramTests.cases)
	func fewArguments(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: min, max and minmax

@Suite("Programs: min, max and minmax")
struct MinMaxProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say 3 min 5; say 3 max 5; say 'a' max 'b'; say 'a' min 'b'; say 3 min 3", "3\n5\nb\na\n3\n"),
		PrintedCase("say 2 min 3 min 1; say 2 max 3 max 1", "1\n3\n"),
		PrintedCase("say (1 min 2) max 3; say 1 min (2 max 3)", "3\n1\n"),
		PrintedCase("say infix:<min>(); say infix:<max>(); say infix:<min>(7); say infix:<min>(3, 1, 2); say infix:<max>(3, 1, 2)", "Inf\n-Inf\n7\n1\n3\n"),
		PrintedCase("say min(3, 1, 2); say max(3, 1, 2); say min(); say max(); say min(5); say max('a', 'c', 'b')", "1\n3\nInf\n-Inf\n5\nc\n"),
		PrintedCase("say min(1, 2.5, 1/2); say max(1, 2.5, 1/2)", "0.5\n2.5\n"),
		PrintedCase("say (3, 1, 2).min; say (3, 1, 2).max; say (3, 1, 2).minmax; say <b c a>.min; say <b c a>.max", "1\n3\n1..3\na\nc\n"),
		// An undefined value does not take part.
		PrintedCase("say (3, Any, 1).min; say (3, Any, 1).max; say (Any, Any).min", "1\n3\nInf\n"),
		// A block of one parameter gives the key, a block of two compares.
		PrintedCase("say <apple fig banana>.min(*.chars); say <apple fig banana>.max(*.chars)", "fig\nbanana\n"),
		PrintedCase(
			"say <apple fig banana>.min({ $^a.chars <=> $^b.chars }); say <apple fig banana>.max({ $^a.chars <=> $^b.chars })",
			"fig\nbanana\n"),
		PrintedCase("say min(<apple fig banana>, :by(*.chars)); say max(<apple fig banana>, :by({ $^a.chars <=> $^b.chars }))", "fig\nbanana\n"),
		PrintedCase("say <a b c>.max({ $^b cmp $^a })", "a\n"),
		PrintedCase("say (1, 2, 3).min(:by(*.Str)); say (3,1,2).max(*.Str)", "1\n3\n"),
		PrintedCase("say minmax(3, 1, 2); say minmax(5); say (5, 1, 9).minmax", "1..3\n5..5\n1..9\n"),
		PrintedCase("say 3 minmax 1", "1..3\n"),
		// A failure is not skipped: using it in the comparison throws it.
		PrintedCase("sub f { fail 'boom' }; try { my $r = f() min 3 }; say $!.message", "boom\n"),
		PrintedCase("sub f { fail 'boom' }; try { my $r = 3 min f() }; say $!.message", "boom\n"),
		PrintedCase("sub f { fail 'boom' }; try { my $r = f() max f() }; say $!.message", "boom\n"),
		PrintedCase("sub f { fail 'boom' }; try { my $r = (1, f(), 3).min }; say $!.message", "boom\n"),
		PrintedCase("sub f { fail 'boom' }; try { my $r = min(f(), 2) }; say $!.message", "boom\n"),
		PrintedCase("sub f { fail 'boom' }; try { my $r = f().min }; say $!.^name", "X::AdHoc\n"),
		PrintedCase("sub f { fail 'boom' }; try { my $r = (2, f()).minmax }; say $!.message", "boom\n"),
	]

	@Test("the least and the greatest are found as the language finds them", arguments: MinMaxProgramTests.cases)
	func minMax(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: %% and the boolean operators

@Suite("Programs: %% and the boolean operators")
struct DivisibleAndBooleanProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say 9 %% 3; say 10 %% 3; say -9 %% 3; say 9 %% -3; say 5.5 %% 0.5; say 7 %% 2", "True\nFalse\nTrue\nTrue\nTrue\nFalse\n"),
		PrintedCase("say 1 %% 1; say 0 %% 5; say 1.5 %% 0.5; say 1.5 %% 0.4; say <7/2> %% <1/2>", "True\nTrue\nTrue\nFalse\nTrue\n"),
		PrintedCase("say 100000000000000000000 %% 10; say 100000000000000000001 %% 10; say (2**70) %% (2**35)", "True\nFalse\nTrue\n"),
		// Zero as the divisor is a Failure that carries the numbers.
		PrintedCase("say (9 %% 0).^name; say (9 %% 0).exception.message", "Failure\nAttempt to divide 9 by zero using infix:<%%>\n"),
		PrintedCase("my $e = (9 %% 0).exception; say $e.^name; say $e.using; say $e.numerator", "X::Numeric::DivideByZero\ninfix:<%%>\n9\n"),
		PrintedCase("say (5 %% 0).exception.^name; say (5.5 %% 0).exception.^name", "X::Numeric::DivideByZero\nX::Numeric::DivideByZero\n"),
		PrintedCase("say infix:<%%>(5); say infix:<%%>(10, 5); say infix:<%%>(10, 3)", "True\nTrue\nFalse\n"),
		PrintedCase("say infix:<%%>(0, 5); say infix:<%%>(-6, 3)", "True\nTrue\n"),
		PrintedCase("say (6 %% 4).^name", "Bool\n"),
		// ?|, ?& and ?^ always give a Bool.
		PrintedCase("say 1 ?| 0; say 0 ?| 0; say 1 ?& 0; say 1 ?& 2; say 1 ?^ 1; say 1 ?^ 0; say 0 ?^ 0", "True\nFalse\nFalse\nTrue\nFalse\nTrue\nFalse\n"),
		PrintedCase("say (5 ?| 0).^name; say (5 ?& 6).^name; say (5 ?^ 0).^name", "Bool\nBool\nBool\n"),
		PrintedCase(
			"say infix:<?|>(); say infix:<?&>(); say infix:<?^>(); say infix:<?|>(5); say infix:<?&>(0); say infix:<?^>('a')",
			"False\nTrue\nFalse\nTrue\nFalse\nTrue\n"),
		PrintedCase("say infix:<?|>(0, 0).raku; say infix:<?^>(1, 1).raku", "Bool::False\nBool::False\n"),
		PrintedCase("say ?^ 5; say ?^ 0; say prefix:<?^>(0); say prefix:<?^>('a')", "False\nTrue\nTrue\nFalse\n"),
		PrintedCase("say 7 ?^ 3; say (7 ?^ 3).^name", "False\nBool\n"),
	]

	@Test("divisibility and the boolean bit operators answer as the language does", arguments: DivisibleAndBooleanProgramTests.cases)
	func divisibleAndBoolean(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Numeric routines

@Suite("Programs: floor, ceiling, round, truncate, sqrt, exp, log, sign and the rest")
struct NumericRoutineProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say floor(3.7); say floor(-3.7); say ceiling(3.2); say ceiling(-3.2); say truncate(3.7); say truncate(-3.7)", "3\n-4\n4\n-3\n3\n-3\n"),
		// Halves round towards positive infinity.
		PrintedCase("say round(2.5); say round(-2.5); say round(3.5); say round(2.4); say round(-2.6)", "3\n-2\n4\n2\n-3\n"),
		PrintedCase("say 3.7.floor; say 3.2.ceiling; say 3.7.truncate; say 2.5.round; say 7.floor; say 7.round", "3\n4\n3\n3\n7\n7\n"),
		PrintedCase("say 3.5.floor; say (-0.5).ceiling; say (-0.5).round; say 0.5.round; say 1.5.round; say (-1.5).round; say (-0.5).truncate", "3\n0\n0\n1\n2\n-1\n0\n"),
		PrintedCase(
			"say 3.7.floor.^name; say (-3.7e0).floor.^name; say 2.5e0.round.^name; say 3.2e0.ceiling.^name; say 3.7e0.truncate.^name",
			"Int\nInt\nInt\nInt\nInt\n"),
		PrintedCase("say Inf.floor; say (-Inf).ceiling; say Inf.round; say NaN.floor; say NaN.round; say Inf.truncate", "Inf\n-Inf\nInf\nNaN\nNaN\nInf\n"),
		PrintedCase("say 1e30.floor; say 1e30.Int", "1000000000000000019884624838656\n1000000000000000019884624838656\n"),
		PrintedCase("say sqrt(4); say sqrt(4).^name; say sqrt(-1); say sqrt(2); say 4.sqrt; say sqrt(0.25); say sqrt(0); say sqrt(Inf)", "2\nNum\nNaN\n1.4142135623730951\n2\n0.5\n0\nInf\n"),
		PrintedCase("say sqrt(16.0); say 16.sqrt.^name; say sqrt(1/4); say (1/4).sqrt.^name", "4\nNum\n0.5\nNum\n"),
		PrintedCase("say exp(0); say exp(2, 3); say exp(1); say exp(0, 5); say (2).exp", "1\n9\n2.718281828459045\n1\n7.38905609893065\n"),
		PrintedCase("say exp(2, 2).^name; say exp(1, 2); say exp(2, 10)", "Int\n2\n100\n"),
		PrintedCase("say log(100, 10); say log(1); say log(8, 2); say log(0); say log(-1); say log(2.718281828459045e0)", "2\n0\n3\n-Inf\nNaN\n1\n"),
		// The logarithm of a number with a base is the quotient of two logarithms, so it is not always exact.
		PrintedCase("say log(1000, 10); say log(1024, 2); say log(9, 3)", "2.9999999999999996\n10\n2\n"),
		// exp(x, base) is base ** x, so the type is the type of that power.
		PrintedCase("say exp(2, 2).^name; say exp(2.5, 2).^name; say exp(1e0, 2).^name; say exp(2, 0.5).^name; say exp(1/2, 2).^name; say exp(2, 1/2).^name", "Int\nNum\nNum\nRat\nNum\nRat\n"),
		PrintedCase("say exp(2, 3); say exp(0.5, 2); say exp(2, 0.5); say exp(2.5, 2); say exp(1e0, 2)", "9\n1.4142135623730951\n0.25\n5.656854249492381\n2\n"),
		// A base whose logarithm is zero divides by zero: the answer is a failure, not a number.
		PrintedCase("my $f = log(8, 1); say $f.^name; say $f.handled; say $f.exception.^name", "Failure\nFalse\nX::Numeric::DivideByZero\n"),
		PrintedCase("say log(1, 1).^name; say log(8, 2).^name; say log(8, 4).^name; say log(8, 0).^name; say log(0, 2).^name", "Failure\nNum\nNum\nNum\nNum\n"),
		PrintedCase(
			"say sign(5); say sign(-5); say sign(0); say sign(2.5); say sign(-0.5e0); say NaN.sign; say sign(Inf); say sign(-Inf); say 7.sign; say (1/3).sign",
			"1\n-1\n0\n1\n-1\nNaN\n1\n-1\n1\n1\n"),
		PrintedCase("say 1.isNaN; say NaN.isNaN; say Inf.isNaN; say 0.5.isNaN; say (-5).isNaN", "False\nTrue\nFalse\nFalse\nFalse\n"),
		PrintedCase("say Int.new; say Int.new(5); say Int.new('7'); say Int.new(2.9)", "0\n5\n7\n2\n"),
		PrintedCase("say Int.new(-3); say Int.new(1e3)", "-3\n1000\n"),
		PrintedCase("say Num.new; say Num.new(2); say Num.new(2.5); say Num.new(2).^name", "0\n2\n2.5\nNum\n"),
		PrintedCase("say (-255).base(16); say 255.base(16); say 35.base(36); say 0.base(2); say 255.base(8); say 255.base(2)", "-FF\nFF\nZ\n0\n377\n11111111\n"),
		PrintedCase("say (2**70).base(16); say (2**100).base(2).chars; say (-(2**70)).base(36)", "400000000000000000\n101\n-6X5KXTVUWILUKG\n"),
		PrintedCase("say 1.5e0.succ; say 1.5e0.pred; say 0e0.pred; say (-1e0).succ; say 1.5e0.succ.^name", "2.5\n0.5\n-1\n0\nNum\n"),
		PrintedCase("say 'hello'.tc; say tc('hello world'); say 'ǆ'.tc; say ''.tc; say 'ß'.tc", "Hello\nHello world\nǅ\n\nSs\n"),
		PrintedCase("say 'x'.tc; say 'xyz abc'.tc; say tc('élan')", "X\nXyz abc\nÉlan\n"),
	]

	@Test("the numeric routines and methods give the values and the types the language gives", arguments: NumericRoutineProgramTests.cases)
	func numericRoutines(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Ranges, pairs and self

@Suite("Programs: Range.Seq, Pair.new, antipair and self")
struct ObjectMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1..3).Seq; say (1..3).Seq.^name; say (1..0).Seq; say (1..3).Seq.elems", "(1 2 3)\nSeq\n()\n3\n"),
		PrintedCase("say (5..7).Seq.list", "(5 6 7)\n"),
		PrintedCase("say Pair.new(1, 2); say Pair.new(:key<a>, :value(3)); say Pair.new('x', 'y').key; say Pair.new(1, 2).value", "1 => 2\na => 3\nx\n2\n"),
		PrintedCase("say Pair.new(key => 'a', value => 'b')", "a => b\n"),
		PrintedCase("say (a => 1).antipair; say (a => 1).Pair; say (a => 1).Pair.^name; say (a => 1).antipair.key", "1 => a\na => 1\nPair\n1\n"),
		PrintedCase("say 5.self; say 'a'.self; say Mu.self.^name; say Mu.new.self.^name; say (1, 2).self", "5\na\nMu\nMu\n(1 2)\n"),
		PrintedCase("say 5.self + 1", "6\n"),
	]

	@Test("the small methods of ranges, pairs and every object answer as the language does", arguments: ObjectMethodProgramTests.cases)
	func objectMethods(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: sort with a block

@Suite("Programs: sort with a block")
struct SortBlockProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say <b c a>.sort({ $^a cmp $^b }); say <bb a ccc>.sort(*.chars); say <bb a ccc>.sort({ $^b.chars <=> $^a.chars })", "(a b c)\n(a bb ccc)\n(ccc bb a)\n"),
		// The sort is stable: equal keys keep the order they had.
		PrintedCase("say <a1 b1 c2 d1 e2>.sort({ $^a.substr(1) cmp $^b.substr(1) }); say <a1 b1 c2 d1 e2>.sort(*.substr(1))", "(a1 b1 d1 c2 e2)\n(a1 b1 d1 c2 e2)\n"),
		// A block of one parameter is called once per element.
		PrintedCase("my $n = 0; my @r = <b a c>.sort({ $n++; $_ }); say $n; say @r", "3\n[a b c]\n"),
		PrintedCase("my $n = 0; my @r = <b a c>.sort({ $n++; $^a cmp $^b }); say $n > 0; say @r", "True\n[a b c]\n"),
		PrintedCase("say (3, 1, 2).sort({ $^b <=> $^a }); say (3, 1, 2).sort({ $^a <=> $^b }); say <b a>.sort({ $^a leg $^b })", "(3 2 1)\n(1 2 3)\n(a b)\n"),
		PrintedCase("say (10, 9, 100).sort; say (10, 9, 100).sort({ $^a cmp $^b }); say <10 9 100>.sort({ $^a leg $^b })", "(9 10 100)\n(9 10 100)\n(10 100 9)\n"),
		PrintedCase("say (-2, 1, -3).sort(*.abs); say (-2, 1, -3).sort({ $^a.abs <=> $^b.abs })", "(1 -2 -3)\n(1 -2 -3)\n"),
		PrintedCase("say (1, 2, 3).sort({ $^a <=> $^b }).WHAT", "(Seq)\n"),
		PrintedCase("say <c a b>.sort({ $^a leg $^b }); say <c a b>.sort({ $^b leg $^a })", "(a b c)\n(c b a)\n"),
		PrintedCase("say (5, 3, 9).sort({ $^a < $^b ?? Less !! $^a > $^b ?? More !! Same })", "(3 5 9)\n"),
		PrintedCase("say (<a 1>, <b 1>, <c 0>).sort({ $^a[1] <=> $^b[1] })", "((c 0) (a 1) (b 1))\n"),
		PrintedCase("say <x y z>.sort({ Same }); say <x y z>.sort({ 0 })", "(x y z)\n(x y z)\n"),
		PrintedCase("say (3,1,2).sort(&infix:<cmp>); say (3,1,2).sort(-*)", "(1 2 3)\n(3 2 1)\n"),
		PrintedCase("say <aa b ccc>.sort(*.chars).reverse", "(ccc aa b)\n"),
		// Every form of sort gives a Seq.
		PrintedCase("say (3,1,2).sort.WHAT; say <b a>.sort.WHAT; my @a = 3,1; say @a.sort.WHAT; say (3,1).sort(*.Int).WHAT; say ().sort.WHAT", "(Seq)\n(Seq)\n(Seq)\n(Seq)\n(Seq)\n"),
		PrintedCase("my @a = 3, 1, 2; my @b = @a.sort; say @b.WHAT; say @b; say @a", "(Array)\n[1 2 3]\n[3 1 2]\n"),
	]

	@Test("sort takes a block as a key or as a comparison", arguments: SortBlockProgramTests.cases)
	func sortWithBlock(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Increment and decrement

@Suite("Programs: the successor and predecessor of strings and booleans")
struct StringStepProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $x = 'α'; $x++; say $x; $x = 'ω'; $x++; say $x; $x = 'Σ'; $x++; say $x", "β\nαα\nΤ\n"),
		// The Greek letters have a gap at the final sigma: it has no successor, and the one before it skips it.
		PrintedCase("my $x = 'ξ'; $x++; say $x; $x = 'ρ'; $x++; say $x; $x = 'ς'; $x++; say $x", "ο\nσ\nς\n"),
		PrintedCase("my $x = 'Ω'; $x++; say $x", "ΑΑ\n"),
		PrintedCase("my $x = 'א'; $x++; say $x; $x = 'ת'; $x++; say $x; $x = 'ע'; $x++; say $x", "ב\nאא\nף\n"),
		PrintedCase("my $x = 'а'; $x++; say $x; $x = 'я'; $x++; say $x", "б\nаа\n"),
		PrintedCase("my $x = '९'; $x++; say $x; $x = '१'; $x++; say $x; $x = '०९'; $x++; say $x", "१०\n२\n१०\n"),
		PrintedCase("my $x = '٩'; $x++; say $x; $x = '٠'; $x++; say $x", "١٠\n١\n"),
		PrintedCase("my $x = '⁹'; $x++; say $x; $x = '²'; $x++; say $x; $x = '¹'; $x++; say $x; $x = '⁰'; $x++; say $x", "¹⁰\n³\n²\n¹\n"),
		PrintedCase("my $x = '³'; $x++; say $x; $x = '⁴'; $x--; say $x; $x = '⁵'; $x++; say $x; $x = '⁸'; $x++; say $x", "⁴\n³\n⁶\n⁹\n"),
		PrintedCase("my $x = '₉'; $x++; say $x; $x = '₂'; $x++; say $x; $x = '₀'; $x++; say $x", "₁₀\n₃\n₁\n"),
		PrintedCase("my $x = '₃'; $x++; say $x; $x = '₄'; $x--; say $x", "₄\n₃\n"),
		PrintedCase("my $x = '²'; $x--; say $x; $x = '₂'; $x--; say $x; $x = '١'; $x--; say $x; $x = 'β'; $x--; say $x", "¹\n₁\n٠\nα\n"),
		PrintedCase("my $x = 'b'; $x--; say $x; $x = 'B'; $x--; say $x; $x = 'a9'; $x--; say $x; $x = 'a1'; $x--; say $x", "a\nA\na8\na0\n"),
		PrintedCase("say 'b'.pred; say 'a'.succ; say 'z'.succ; say 'Z'.succ; say 'zz'.succ; say 'az'.succ", "a\nb\naa\nAA\naaa\nba\n"),
		// Below the first of a series there is nothing: the decrement gives a Failure.
		PrintedCase("my $x = 'a'; $x--; say $x ~~ Failure; say $x.exception.message", "True\nDecrement out of range\n"),
		PrintedCase("try { say 'a'.pred }; say $!.message", "Decrement out of range\n"),
		PrintedCase("my $x = 'α'; $x--; say $x ~~ Failure; $x = 'א'; $x--; say $x ~~ Failure", "True\nTrue\n"),
		PrintedCase("my $x = 'A'; $x--; say $x ~~ Failure; $x = '٠'; $x--; say $x ~~ Failure", "True\nTrue\n"),
		PrintedCase("my $y = 'a'; my $z = $y--; say $z; say $y ~~ Failure", "a\nTrue\n"),
		PrintedCase("my $x = 'a'; my $r = --$x; say $r.^name; say $x.^name", "Failure\nFailure\n"),
		PrintedCase("my $x = 'a'; $x--; $x = 5; say $x", "5\n"),
		// A type object of Bool steps as False does.
		PrintedCase("my Bool $b; $b++; say $b; my Bool $c; $c--; say $c.raku", "True\nBool::False\n"),
		PrintedCase("my $b = Bool; $b++; say $b; say $b.^name", "True\nBool\n"),
		PrintedCase("my $b = Bool; $b--; say $b.raku", "Bool::False\n"),
		PrintedCase("my $b = True; $b++; say $b; $b = False; $b++; say $b; $b = True; $b--; say $b", "True\nTrue\nFalse\n"),
	]

	@Test("a string steps through the scripts of the language, and runs out below the first letter", arguments: StringStepProgramTests.cases)
	func steps(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Lists, objects and names

@Suite("Programs: a star in a list assignment, eqv on objects and named sequences")
struct MiscellaneousOperatorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my ($a, $b); ($a, *, $b) = 1..3; say \"$a $b\"", "1 3\n"),
		PrintedCase("my ($a, $b); ($a, *, $b) = 1, 2, 3, 4; say \"$a $b\"", "1 3\n"),
		PrintedCase("my ($a, $b, $c); (*, $a, *, $b) = 1..4; say \"$a $b\"", "2 4\n"),
		// Two instances of one class are equivalent when their .raku texts are.
		PrintedCase("class C { has $.x }; say C.new(x => 1) eqv C.new(x => 1); say C.new(x => 1) eqv C.new(x => 2)", "True\nFalse\n"),
		PrintedCase("class C { has $.x }; my $c = C.new(x => 1); say $c eqv $c; say C.new(x => 1) eqv C.new(x => 1).clone", "True\nTrue\n"),
		PrintedCase("class C { has $.x }; class D { has $.x }; say C.new(x => 1) eqv D.new(x => 1)", "False\n"),
		PrintedCase("class C { }; say C.new eqv C.new; say C eqv C; say C eqv Int", "True\nTrue\nFalse\n"),
		PrintedCase(#"say "\c[united states]".ords; say "\c[canada]".ords; say "\c[united states]".chars; say "\c[canada]".chars"#, "(127482 127480)\n(127464 127462)\n1\n1\n"),
		PrintedCase(#"say "\c[united states]" eq "\x1F1FA\x1F1F8""#, "True\n"),
		PrintedCase(#"say "\c[united states, canada]".chars"#, "2\n"),
	]

	@Test("small forms of assignment, equivalence and names behave as the language does", arguments: MiscellaneousOperatorProgramTests.cases)
	func miscellaneous(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: The minus sign

@Suite("Programs: the minus sign U+2212")
struct MinusSignProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say 1e−2; say 5e−1", "0.01\n0.5\n"),
		PrintedCase("say 1e−2 + 1; say 5E−1", "1.01\n0.5\n"),
		PrintedCase("say −5; say 3 − 1; say 10 −  4", "-5\n2\n6\n"),
		PrintedCase("multi f(−1) { 'neg' }; multi f($) { 'other' }; say f(-1); say f(1)", "neg\nother\n"),
		PrintedCase("sub f(−1) { 'neg' }; say f(−1)", "neg\n"),
	]

	@Test("the typographic minus works as the hyphen in numbers and operators", arguments: MinusSignProgramTests.cases)
	func minus(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Warnings about useless values

@Suite("Programs: a literal operand that nothing reads")
struct UselessUseProgramTests {
	/// The lines of the error output that carry the warning, as the Roast file filters them.
	private func warningLines(_ text: String) -> [String] {
		text.split(separator: "\n").map(String.init).filter { $0.contains("Useless") }
	}

	@Test("a program that is run reports the operands of xor but the first")
	func xorOperands() throws {
		let host = try CollectedInterpreter()
		_ = host.runAsScript("uc 'f♥oo' xor 'b♥ar'")
		let lines = warningLines(host.errors.text)
		#expect(lines.count == 1, "\(host.errors.text.debugDescription)")
		#expect(lines.first?.contains("Useless use of constant string 'b♥ar' in sink context") == true)
	}

	@Test("every operand after the first is reported once")
	func severalOperands() throws {
		let host = try CollectedInterpreter()
		_ = host.runAsScript("uc 'f♥oo' xor 'b♥ar' xor 'b♥er' xor 'b♥az'")
		let lines = warningLines(host.errors.text)
		#expect(lines.count == 3, "\(host.errors.text.debugDescription)")
		for word in ["b♥ar", "b♥er", "b♥az"] {
			#expect(lines.contains { $0.contains(word) }, "\(word)")
		}
	}

	@Test("an operand that is a call is wanted and is not reported")
	func wantedOperands() throws {
		let host = try CollectedInterpreter()
		_ = host.runAsScript("uc 'f♥oo' xor 'b♥ar'.uc xor 'b♥er'.uc xor 'b♥az'")
		let lines = warningLines(host.errors.text)
		#expect(lines.count == 1, "\(host.errors.text.debugDescription)")
		#expect(lines.first?.contains("b♥az") == true)
	}

	@Test("a value the host asks for is not sunk, so evaluate says nothing")
	func evaluateIsQuiet() throws {
		let host = try CollectedInterpreter()
		_ = try host.evaluate("uc 'f♥oo' xor 'b♥ar'")
		#expect(host.errors.text.isEmpty, "\(host.errors.text.debugDescription)")
	}

	@Test("a statement that another follows is sunk whatever the host does")
	func middleStatement() throws {
		let host = try CollectedInterpreter()
		_ = try host.evaluate("1 or 2; 3")
		let lines = warningLines(host.errors.text)
		#expect(lines.count == 1, "\(host.errors.text.debugDescription)")
		#expect(lines.first?.contains("Useless use of constant integer 2 in sink context") == true)
	}

	@Test("the last statement of a text given to EVAL is not sunk either")
	func evalIsQuiet() throws {
		let host = try CollectedInterpreter()
		_ = host.runAsScript(#"EVAL q[uc 'f♥oo' xor 'b♥ar']; say 'end'"#)
		#expect(host.errors.text.isEmpty, "\(host.errors.text.debugDescription)")
	}
}

// MARK: Identity

@Suite("Programs: =:= as an infix and as a routine")
struct IdentityProgramTests {
	// An infix with no container on either side and a value or a type object
	// on one is a failure here; the routine answers with a Bool for any two
	// things, which is what `cmp-ok` relies on.
	static let failureCases: [PrintedCase] = [
		PrintedCase("say (1 =:= 1).WHAT", "(Failure)\n"),
		PrintedCase("say (Int =:= Int).WHAT", "(Failure)\n"),
		PrintedCase("say (Mu =:= Mu).WHAT", "(Failure)\n"),
		PrintedCase("say (1 =:= 1.0).WHAT", "(Failure)\n"),
	]

	@Test("two bare values or type objects are no question for the infix", arguments: IdentityProgramTests.failureCases)
	func infixOfBareValues(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let cases: [PrintedCase] = [
		PrintedCase("say &infix:<=:=>(1, 1); say &infix:<=:=>(Mu, Mu); say &infix:<=:=>(Int, Str); say &infix:<=:=>(1, 1.0)", "True\nTrue\nFalse\nFalse\n"),
		PrintedCase("say infix:<=:=>(1, 1); say infix:<=:=>(Mu, Mu); say infix:<=:=>(Int, Str)", "True\nTrue\nFalse\n"),
		PrintedCase(
			"my $a = 1; my $b := $a; my $c = 1; say $a =:= $b; say $a =:= $c; say &infix:<=:=>($a, $b); say &infix:<=:=>($a, $c)",
			"True\nFalse\nTrue\nFalse\n"),
		// A container on one side keeps the infix an answer.
		PrintedCase("my $a = 1; say $a =:= 1; say 1 =:= $a; say $a =:= Any", "False\nFalse\nFalse\n"),
		PrintedCase("say &say =:= &say; say &say =:= &put", "True\nFalse\n"),
		PrintedCase("my &f = &infix:<=:=>; my $a; my $b; say f($a, $a); say f($a, $b)", "True\nFalse\n"),
		PrintedCase(
			"use Test; plan 2; cmp-ok Mu, '=:=', Mu, 'same type object'; my $x = 1; cmp-ok $x, '=:=', $x, 'same container'",
			"1..2\nok 1 - same type object\nok 2 - same container\n"),
	]

	@Test("the routine and the infix with a container agree with the language", arguments: IdentityProgramTests.cases)
	func routine(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Operators as values

@Suite("Programs: an operator or a routine as a value")
struct OperatorValueProgramTests {
	static let cases: [PrintedCase] = [
		// Called directly, an operator takes as many arguments as are written.
		PrintedCase("say &infix:<==>(); say &infix:<==>(5); say &[==](False); say &[==](1, 1); say &[==](1, 2)", "True\nTrue\nTrue\nTrue\nFalse\n"),
		PrintedCase("say &infix:<&&>(1, 0, 3); say &infix:<||>(0, 0, 7); say &infix:<//>(Any, Any, 9)", "0\n7\n9\n"),
		PrintedCase("say &infix:<+>(1, 2); say &[+](1, 2); say &[-](5, 3); say &infix:<->(5); say &[<=>](1, 2); say &[cmp]('a', 'b')", "3\n3\n2\n5\nLess\nLess\n"),
		// Kept in a variable, it takes its two operands.
		PrintedCase("my &f = &infix:<+>; say f(2, 3); my &g = &infix:<==>; say g(1, 1); say g(1, 2); my &h = &[<=>]; say h(2, 1)", "5\nTrue\nFalse\nMore\n"),
		PrintedCase("my &f = &infix:<->; say f(5, 3)", "2\n"),
		PrintedCase("my &a = &infix:<=>; my $v; a($v, 5); say $v", "5\n"),
		// A built-in routine is a value of its own: a Sub that takes any arguments.
		PrintedCase(#"my &p = &say; p("x", "y")"#, "xy\n"),
		PrintedCase("my $x = &say; say $x.^name; say $x.WHAT; say $x ~~ Callable; say $x.defined", "Sub\n(Sub)\nTrue\nTrue\n"),
		PrintedCase("say &say.arity; say &say.count; say &put.arity; say &put.count", "0\nInf\n0\nInf\n"),
		PrintedCase(#"my $s = CORE::<&say>; $s("core")"#, "core\n"),
		// A named argument and a container go through the value to the routine.
		PrintedCase("my &m = &max; say m(1, 5, 3); say m(4, 2, 9, :by({ $^b <=> $^a }))", "5\n2\n"),
		PrintedCase("my &m = &min; say m(1, 5, 3); say m(4, 2, 9, :by({ $^b <=> $^a }))", "1\n9\n"),
	]

	@Test("the value of an operator or a routine behaves as the language's", arguments: OperatorValueProgramTests.cases)
	func values(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Forms of assignment

@Suite("Programs: ^^=, xor=, andthen=, orelse=, notandthen= and ,=")
struct SpecialAssignmentProgramTests {
	static let cases: [PrintedCase] = [
		// Exactly one true operand is the result; both true is Nil, which the variable shows as Any; none true gives the right one.
		PrintedCase("my $a = 1; $a ^^= 0; say $a", "1\n"),
		PrintedCase("my $a = 1; $a ^^= 1; say $a.raku", "Any\n"),
		PrintedCase("my $a = 0; $a ^^= 5; say $a", "5\n"),
		PrintedCase("my $a = 0; $a ^^= 0; say $a", "0\n"),
		PrintedCase("my $a = 1; $a xor= 0; say $a", "1\n"),
		PrintedCase("my $a = 1; $a xor= 1; say $a.raku", "Any\n"),
		PrintedCase("my $a = 0; $a xor= 5; say $a", "5\n"),
		PrintedCase("my $a = 0; $a xor= 0; say $a", "0\n"),
		PrintedCase("my $a = 1; my $r = ($a ^^= 0); say $r; say $a", "1\n1\n"),
		// Both operands are computed.
		PrintedCase("my $c = 0; my $a = 1; $a ^^= $c++; say $c; my $d = 0; my $b = 0; $b xor= $d++; say $d", "1\n1\n"),
		// Assignment only when the target is (not) defined.
		PrintedCase("my $a; $a orelse= 5; say $a", "5\n"),
		PrintedCase("my $a = 3; $a orelse= 5; say $a", "3\n"),
		PrintedCase("my $a = 3; $a andthen= 5; say $a", "5\n"),
		PrintedCase("my $a; $a andthen= 5; say $a.raku", "Any\n"),
		PrintedCase("my $a = 3; $a notandthen= 5; say $a.raku", "3\n"),
		PrintedCase("my $a; $a notandthen= 5; say $a", "5\n"),
		// The right side is not computed when nothing is assigned.
		PrintedCase("my $t = 0; my $a = 3; $a orelse= $t++; say $t; say $a", "0\n3\n"),
		PrintedCase("my $t = 0; my $a; $a orelse= $t++; say $t; say $a", "1\n0\n"),
		PrintedCase("my $t = 0; my $a; $a andthen= $t++; say $t; say $a.raku", "0\nAny\n"),
		PrintedCase("my $t = 0; my $a = 3; $a notandthen= $t++; say $t; say $a", "0\n3\n"),
		PrintedCase("my $t = 0; 42 orelse= $t++; say $t", "0\n"),
		// The value of the expression.
		PrintedCase("my $a = 3; say ($a orelse= 5); my $b; say ($b orelse= 6); say $b", "3\n6\n6\n"),
		PrintedCase("my $a = 3; say ($a andthen= 5).raku; my $b; say ($b andthen= 6).raku", "5\nEmpty\n"),
		PrintedCase("my $a = 3; say ($a notandthen= 5).raku; my $b; say ($b notandthen= 6)", "Empty\n6\n"),
		// A block on the right is a value, assigned without being called.
		PrintedCase("my $h = 1; $h andthen= { 7 }; say $h.WHAT", "(Block)\n"),
		PrintedCase("my $c = 0; my $h = 1; $h andthen= { $c++ }; say $c; say $h.WHAT", "0\n(Block)\n"),
		PrintedCase("my $c = 0; my $h; $h orelse= { $c++ }; say $c; say $h.WHAT", "0\n(Block)\n"),
		PrintedCase("my $c = 0; my $h = 1; $h notandthen= { $c++ }; say $c; say $h", "0\n1\n"),
		// ,= makes the target a list of itself and the value; an array is not printed, because it holds itself.
		PrintedCase("my @a = 1; @a ,= 2; say @a.elems", "2\n"),
		PrintedCase("my $a = 1; $a ,= 2; say $a.elems; say $a[1]; say $a[0] =:= $a", "2\n2\nTrue\n"),
		PrintedCase("my $a = 1; $a ,= 2; $a ,= 3; say $a.elems; say $a[1]", "2\n3\n"),
		PrintedCase("my %h = a => 1; %h ,= (b => 2); say %h.elems", "2\n"),
		PrintedCase("my %h = a => 1; my %g = b => 2; %h ,= %g; say %h.elems", "2\n"),
	]

	@Test("the forms of assignment that are not a plain operator", arguments: SpecialAssignmentProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: a compound assignment on a failure")
struct FailureAssignmentProgramTests {
	// A failure nobody has looked at is thrown by the operator that meets it;
	// an undefined target is the neutral element of the operator.
	static let cases: [PrintedCase] = [
		PrintedCase("sub f { fail 'boom' }; my $x = f(); try { $x += 1 }; say $!.message", "boom\n"),
		PrintedCase("sub f { fail 'boom' }; my $x = f(); try { $x ~= 'a' }; say $!.message", "boom\n"),
		PrintedCase("sub f { fail 'boom' }; my $x = f(); try { $x++ }; say $!.message", "boom\n"),
		PrintedCase("sub f { fail 'boom' }; my $x = f(); try { $x -= 1 }; say $!.message", "boom\n"),
		PrintedCase("my $x; $x += 1; say $x; my $y; $y ~= 'a'; say $y; my $z; $z *= 5; say $z", "1\na\n5\n"),
	]

	@Test("an unhandled failure is thrown, an undefined target is the neutral element", arguments: FailureAssignmentProgramTests.cases)
	func failures(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Method assignment

@Suite("Programs: $( ) as the target of an assignment")
struct ItemTargetProgramTests {
	static let cases: [PrintedCase] = [
		// The parentheses give the scalar container as it is, so assigning to it assigns to the element or the variable.
		PrintedCase("my @a = 1,2; $(@a[0]) = 5; say @a", "[5 2]\n"),
		PrintedCase("my $x = 1; $($x) = 3; say $x", "3\n"),
		PrintedCase("my @a = 1,2; my $p := $(@a[0]); $p = 9; say @a", "[9 2]\n"),
		// A comma after the assignment ends it: the assignment is of one value.
		PrintedCase("my $y; ($($y) = 4, 5); say $y", "4\n"),
		// A list is no container, so there is nothing to assign to.
		PrintedCase("my @l = 1; try { $(@l) = 3; say 'no' }; say $!.^name", "X::AdHoc\n"),
		PrintedCase("my @a = 1,2; try { $(@a) = 3; say 'no' }; say $!.^name; say $!.message", "X::AdHoc\nCannot assign to a readonly variable or a value\n"),
	]

	@Test("assigning to $( ) assigns to the container inside it", arguments: ItemTargetProgramTests.cases)
	func itemTarget(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: .= after any target, STORE and a type on a name without a sigil")
struct MethodAssignmentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $x = -3; $x .= "abs"(); say $x"#, "3\n"),
		// The target is computed once.
		PrintedCase(#"my @a = -1, -2; my $i = 0; @a[$i++] .= "abs"(); say @a; say $i"#, "[1 -2]\n1\n"),
		PrintedCase(#"my %h = a => 'x'; my $n = 0; %h{'a' ~ ($n++).substr(0, 0)} .= "uc"(); say %h; say $n"#, "{a => X}\n1\n"),
		PrintedCase(#"my @a = -4, -9; my $n = 0; @a[do { $n++; 1 }] .= "abs"(); say @a; say $n"#, "[-4 9]\n1\n"),
		PrintedCase(#"(my $y = -3) .= "abs"(); say $y"#, "3\n"),
		PrintedCase(#"my $m = 'abc'; my $meth = 'uc'; $m .= "$meth"(); say $m"#, "ABC\n"),
		// Assigning to an object that is no container calls its STORE.
		// The class has its own accessor: a trait on an attribute is not available yet.
		PrintedCase(#"class C { has $!v; method v { $!v }; method STORE($x) { $!v = $x; self } }; my \c = C.new; c = 5; say c.v"#, "5\n"),
		PrintedCase(#"class C { has $!v; method v { $!v }; method STORE($x) { $!v = $x * 2; self } }; my C \c .= new; c = 7; say c.v"#, "14\n"),
		PrintedCase(#"class C { has $!v; method v { $!v }; method STORE($x) { $!v = $x; self } }; my \c = C.new; c = 1; c = 2; say c.v"#, "2\n"),
		PrintedCase(#"class C { has $!v; method v { $!v }; method STORE($x) { $!v = $x; self } }; my $o = C.new; $o = 5; say $o.WHAT"#, "(Int)\n"),
		// A type on a name without a sigil.
		PrintedCase(#"my Int \x .= new; say x; say x.WHAT"#, "0\n(Int)\n"),
		PrintedCase(#"class Q { has $.a = 1 }; my Q \q .= new(a => 9); say q.a"#, "9\n"),
		PrintedCase(#"my Int \x .= new(5); say x"#, "5\n"),
		PrintedCase(#"class P { has $.a = 3 }; my P \p .= new; say p.a; say p.WHAT"#, "3\n(P)\n"),
		PrintedCase(#"my \y .= new; say y.^name"#, "Mu\n"),
		PrintedCase(#"try { EVAL 'my Int \x .= Str; 1' }; say $!.^name"#, "X::TypeCheck::Binding\n"),
	]

	@Test("the method assignment and the assignment to an object", arguments: MethodAssignmentProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
