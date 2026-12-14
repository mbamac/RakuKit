// Junctions as arguments and as operands, run as whole programs through the
// public API: a call whose parameter does not take a junction is made once for
// each value of it and the results are a junction of the same kind; the order
// in which several junctions are taken apart; the values that are not taken
// apart (`Mu`, `Junction`, the metamethods); and a junction given to the test
// functions of the `Test` module.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: a junction as an argument of a routine")
struct AutothreadingRoutineProgramTests {
	static let parameterCases: [PrintedCase] = [
		PrintedCase("sub f(Int $x) { $x + 1 }; say f(1|2); sub g($x) { $x * 2 }; say g(1|2)", "any(2, 3)\nany(2, 4)\n"),
		PrintedCase(#"sub f(Any $x) { "<$x>" }; say f(1|2)"#, "any(<1>, <2>)\n"),
		PrintedCase("sub f(Mu $x) { $x.WHAT }; say f(1|2); sub g(Junction $x) { 'j' }; say g(1|2)", "(Junction)\nj\n"),
		PrintedCase("sub f(Int $x) { $x * 2 }; say f(none(1,2)); say f(all(1,2))", "none(2, 4)\nall(2, 4)\n"),
		PrintedCase("sub f(Int $x) { say $x }; f(1|2)", "1\n2\n"),
		PrintedCase(
			"sub f(Int $x) { $x }; say f(1|2).WHAT; say f(1&2) == 1; say so f(1|2) == 2",
			"(Junction)\nall(True, False)\nTrue\n"),
		PrintedCase("sub f($x) { $x }; say f(any(1,2)).^name", "Junction\n"),
	]

	@Test("a routine whose parameter takes no junction is called for each value of it", arguments: AutothreadingRoutineProgramTests.parameterCases)
	func parameters(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// Several junctions: the innermost result is the last one taken apart.
	static let severalCases: [PrintedCase] = [
		PrintedCase(
			"sub f(Int $x, Int $y) { $x + $y }; say f(1|2, 10|20); say f(1&2, 10&20); say f(1|2, 10&20)",
			"any(any(11, 21), any(12, 22))\nall(all(11, 21), all(12, 22))\nall(any(11, 12), any(21, 22))\n"),
		// A parameter of type `Mu` is not taken apart; the other is.
		PrintedCase("sub f(Mu $a, Int $b) { $b }; say f(1|2, 3|4)", "any(3, 4)\n"),
		PrintedCase(
			"say any(1,2) + all(10,20); say none(1,2) + any(10,20)",
			"all(any(11, 12), any(21, 22))\nnone(any(11, 21), any(12, 22))\n"),
		PrintedCase(
			"say one(1,2) + all(10,20); say all(1,2) + one(10,20)",
			"all(one(11, 12), one(21, 22))\nall(one(11, 21), one(12, 22))\n"),
	]

	@Test("all and none are taken apart before any and one", arguments: AutothreadingRoutineProgramTests.severalCases)
	func several(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let namedAndMultiCases: [PrintedCase] = [
		PrintedCase("sub n(:$a) { $a + 1 }; say n(a => 1|2)", "any(2, 3)\n"),
		PrintedCase(
			"sub n(Int :$a, Int :$b) { $a * $b }; say n(a => 1|2, b => 3&4)", "any(all(3, 4), all(6, 8))\n"),
		PrintedCase(
			#"multi m(Int $x) { "int $x" }; multi m(Str $x) { "str $x" }; say m(1|"a")"#, "any(int 1, str a)\n"),
	]

	@Test("an argument by name and a candidate of a multi routine are called for each value", arguments: AutothreadingRoutineProgramTests.namedAndMultiCases)
	func namedAndMulti(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// `take` and the end of the routine reach the caller through the calls made
	// for the values.
	@Test("a value taken inside the calls made for the values reaches the gather")
	func take() throws {
		try expectStageOutput(
			PrintedCase(
				"my @r = gather { sub t(Int $x) { take $x }; t(1|2) }; say @r.elems; say @r", "2\n[1 2]\n"))
	}
}

@Suite("Programs: a junction as the invocant of a method and the operand of an operator")
struct AutothreadingOperatorProgramTests {
	static let methodCases: [PrintedCase] = [
		PrintedCase("class C { method m($x) { $x + 1 } }; say C.new.m(1|2)", "any(2, 3)\n"),
		PrintedCase("my $j = 1|2; say $j.succ", "any(2, 3)\n"),
		// The methods of the junction itself are not taken apart.
		PrintedCase("say (1|2).WHAT; say (1|2).defined", "(Junction)\nTrue\n"),
		PrintedCase("say (1|2).Str", "any(1, 2)\n"),
	]

	@Test("a method the junction has no use for is called on each value", arguments: AutothreadingOperatorProgramTests.methodCases)
	func methods(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let operatorCases: [PrintedCase] = [
		PrintedCase(
			"say (1|2) + 1; say (1|2) * (3&4); say (1|2) + (3|4)",
			"any(2, 3)\nall(any(3, 6), any(4, 8))\nany(any(4, 5), any(5, 6))\n"),
		PrintedCase(
			#"say (1|2) == 2; say ("a"|"b") eq "b""#, "any(False, True)\nany(False, True)\n"),
		PrintedCase("say 5 == any(1,5); say 5 < all(6,7); say 5 < all(6,4)", "any(False, True)\nall(True, True)\nall(True, False)\n"),
		// The negated comparison is the negation of the whole.
		PrintedCase("say (1|2) != 2", "False\n"),
	]

	@Test("an operator is applied to each value of a junction", arguments: AutothreadingOperatorProgramTests.operatorCases)
	func operators(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let truthCases: [PrintedCase] = [
		PrintedCase("say so (1|2) == 3; say so (1|2) == 2; say so 3 == any(1,2,3)", "False\nTrue\nTrue\n"),
		PrintedCase("if 1|2 == 2 { say 'yes' } else { say 'no' }", "yes\n"),
		PrintedCase("say ?(0|1); say ?(0&1); say !(0|0)", "True\nFalse\nTrue\n"),
		PrintedCase("say (3 == any(1,2,3)) ?? 'y' !! 'n'", "y\n"),
	]

	@Test("a junction in a condition is asked for its truth", arguments: AutothreadingOperatorProgramTests.truthCases)
	func truth(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let smartmatchCases: [PrintedCase] = [
		PrintedCase("say all(1,2,3) ~~ Int", "True\n"),
		PrintedCase("say all(1,2,3) ~~ Mu", "True\n"),
		PrintedCase("say (1|2) ~~ Junction", "True\n"),
	]

	@Test("a junction matched against a type is taken apart unless the type is Mu or Junction", arguments: AutothreadingOperatorProgramTests.smartmatchCases)
	func smartmatch(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a junction given to the functions of the Test module")
struct AutothreadingTestModuleProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("use Test; ok Mu.new; done-testing", "ok 1 - \n1..1\n"),
		PrintedCase("use Test; ok any(0,1); ok all(1,1); nok any(0,0); done-testing", "ok 1 - \nok 2 - \nok 3 - \n1..3\n"),
		PrintedCase("use Test; nok all(1,0); done-testing", "ok 1 - \n1..1\n"),
		PrintedCase("use Test; ok 1|0, 'any'; done-testing", "ok 1 - any\n1..1\n"),
		PrintedCase("use Test; is (1|2), (1|2), 'junctions'; done-testing", "ok 1 - junctions\n1..1\n"),
		PrintedCase("use Test; isa-ok any(1,2), Junction; done-testing", "ok 1 - The object is-a 'Junction'\n1..1\n"),
	]

	@Test("a junction is one value for the test, not a test for each of its values", arguments: AutothreadingTestModuleProgramTests.cases)
	func junctions(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
