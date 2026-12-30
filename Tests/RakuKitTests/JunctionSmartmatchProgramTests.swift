// Junctions met by the smartmatch, by `~`, by a range, by a subscript and by a
// loop: a junction on the left that collapses to one answer, a junction on the
// right that stops at the first state that decides, the sixteen combinations of
// `~` on two junctions, a junction as a key, and a parameter that is a junction.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: smartmatch with a junction")
struct JunctionSmartmatchProgramTests {
	static let leftCases: [PrintedCase] = [
		PrintedCase("say (1|2) ~~ 1; say (1|2) ~~ 3; say (1&2) ~~ 1; say (1|2) ~~ Int", "True\nFalse\nFalse\nTrue\n"),
		PrintedCase("say (1|2) ~~ Str; say all(1,2) ~~ Int; say none(1,2) ~~ Str; say one(1,2) ~~ 2", "False\nTrue\nTrue\nTrue\n"),
		// A pattern that is a regex gives a junction of matches.
		PrintedCase("say (1|2) ~~ /1/; say ('ab'|'cd') ~~ /a/; say all('ab','ac') ~~ /a/", "any(｢1｣, Nil)\nany(｢a｣, Nil)\nall(｢a｣, ｢a｣)\n"),
		PrintedCase("say all(1,2,3) ~~ Mu; say any(1,2) ~~ Any", "True\nTrue\n"),
	]

	@Test("a junction on the left collapses to one answer", arguments: JunctionSmartmatchProgramTests.leftCases)
	func left(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let rightCases: [PrintedCase] = [
		PrintedCase("say 1 ~~ (1|2); say 3 ~~ (1|2); say 'x' ~~ all(Str, Any); say 1 ~~ none(2, 3)", "True\nFalse\nTrue\nTrue\n"),
		PrintedCase("my $e = 0; say \"a\" ~~ one(\"a\", { $e = 1; False }); say $e", "True\n1\n"),
		PrintedCase("my $e = 0; say \"a\" ~~ any(\"b\", { $e = 1; True }); say $e", "True\n1\n"),
		PrintedCase("my $e = 0; say \"a\" ~~ all(\"a\", { $e = 1; True }); say $e", "True\n1\n"),
	]

	@Test("a junction on the right says what its states say", arguments: JunctionSmartmatchProgramTests.rightCases)
	func right(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// The states after the one that decides are not matched.
	static let shortCircuitCases: [PrintedCase] = [
		PrintedCase("my $e = 0; say \"a\" ~~ all(\"b\", { $e = 1; True }); say $e", "False\n0\n"),
		PrintedCase("my $e = 0; say \"a\" ~~ any(\"a\", { $e = 1; True }); say $e", "True\n0\n"),
		PrintedCase("my $e = 0; say \"a\" ~~ none(\"a\", { $e = 1; True }); say $e", "False\n0\n"),
	]

	@Test("a junction on the right stops at the first state that decides", arguments: JunctionSmartmatchProgramTests.shortCircuitCases)
	func shortCircuit(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: ~ on two junctions")
struct JunctionConcatenationProgramTests {
	// One program per kind on the left, four kinds on the right in the order all, any, one, none.
	static let cases: [PrintedCase] = [
		PrintedCase(
			"say (all(1,2) ~ all(3,4)); say (all(1,2) ~ any(3,4)); say (all(1,2) ~ one(3,4)); say (all(1,2) ~ none(3,4))",
			"all(13, 14, 23, 24)\nall(any(13, 14), any(23, 24))\nall(one(13, 14), one(23, 24))\nall(none(13, 14), none(23, 24))\n"),
		PrintedCase(
			"say (any(1,2) ~ all(3,4)); say (any(1,2) ~ any(3,4)); say (any(1,2) ~ one(3,4)); say (any(1,2) ~ none(3,4))",
			"all(any(13, 14), any(23, 24))\nany(13, 14, 23, 24)\nany(one(13, 14), one(23, 24))\nnone(any(13, 14), any(23, 24))\n"),
		PrintedCase(
			"say (one(1,2) ~ all(3,4)); say (one(1,2) ~ any(3,4)); say (one(1,2) ~ one(3,4)); say (one(1,2) ~ none(3,4))",
			"all(one(13, 14), one(23, 24))\none(any(13, 14), any(23, 24))\none(one(13, 14), one(23, 24))\nnone(one(13, 14), one(23, 24))\n"),
		PrintedCase(
			"say (none(1,2) ~ all(3,4)); say (none(1,2) ~ any(3,4)); say (none(1,2) ~ one(3,4)); say (none(1,2) ~ none(3,4))",
			"none(all(13, 14), all(23, 24))\nnone(any(13, 14), any(23, 24))\nnone(one(13, 14), one(23, 24))\nnone(13, 14, 23, 24)\n"),
	]

	@Test("the kinds of two junctions decide the shape of what ~ makes of them", arguments: JunctionConcatenationProgramTests.cases)
	func combinations(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: junctions as ends, keys and parameters")
struct JunctionPositionProgramTests {
	static let rangeCases: [PrintedCase] = [
		PrintedCase("say (1|2)..3; say (1|2)..(3&4)", "any(1..3, 2..3)\nall(any(1..3, 2..3), any(1..4, 2..4))\n"),
	]

	@Test("a junction as the end of a range makes a junction of ranges", arguments: JunctionPositionProgramTests.rangeCases)
	func ranges(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let keyCases: [PrintedCase] = [
		PrintedCase("my %h = a => 1, b => 2; say %h{any <a b>}; say %h{all <a b>}", "any(1, 2)\nall(1, 2)\n"),
		PrintedCase("my @a = 5, 6; say @a[0|1]; say @a[all 0, 1]", "any(5, 6)\nall(5, 6)\n"),
		// Assigning to the junction of the elements assigns to each one.
		PrintedCase("my %h; %h{any <a b>} = 7; say %h.sort", "(a => 7 b => 7)\n"),
		PrintedCase("my %h; %h{any <a b>}.push: 4; say %h.sort", "(a => [4] b => [4])\n"),
		PrintedCase("my $h = {a => 1, c => 3}; $h{any <a b>} = 7; say $h.sort", "(a => 7 b => 7 c => 3)\n"),
		PrintedCase("my @a = 1, 2, 3; @a[any 0, 1] = 7; say @a", "[7 7 3]\n"),
	]

	@Test("a junction as a key is a junction of the elements", arguments: JunctionPositionProgramTests.keyCases)
	func keys(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let parameterCases: [PrintedCase] = [
		PrintedCase("sub foo($x) { 1 }; try foo(Junction); say $!.^name", "X::TypeCheck::Binding::Parameter\n"),
		PrintedCase("sub f(Int $x) { $x + 1 }; say f(1|2); say f(all(1,2))", "any(2, 3)\nall(2, 3)\n"),
		PrintedCase("sub f(Mu $x) { $x.^name }; say f(1|2)", "Junction\n"),
		PrintedCase("say (1|2).^name; say (1|2).Bool; say so (1&2); say (1|2) + 1", "Junction\nTrue\nTrue\nany(2, 3)\n"),
		PrintedCase("say (1|2|3) == 2; say (1&2) == 1; say (1|2) < 2", "any(False, True, False)\nall(True, False)\nany(True, False)\n"),
	]

	@Test("a parameter that does not take a junction makes the call run for each state", arguments: JunctionPositionProgramTests.parameterCases)
	func parameters(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// The loop runs for each state of a junction when the parameter is typed.
	static let loopCases: [PrintedCase] = [
		PrintedCase("for 1|2 -> Any $x { say $x }", "1\n2\n"),
		PrintedCase("for 1|2 { say $_ }", "any(1, 2)\n"),
	]

	@Test("a loop whose parameter is typed runs for the states of a junction", arguments: JunctionPositionProgramTests.loopCases)
	func loops(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: whether a junction is defined")
struct JunctionDefinedProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say any(Str,).defined, ' ', defined(any(Str,))", "False False\n"),
		PrintedCase("say any(1, Str).defined, ' ', defined(any(1, Str))", "True True\n"),
		PrintedCase("say all(1, Str).defined, ' ', defined(all(1, 2))", "False True\n"),
		PrintedCase("say one(1, Str).defined, ' ', defined(one(1, 2))", "True False\n"),
		PrintedCase("say none(Str, Int).defined, ' ', defined(none(1, Str))", "True False\n"),
		PrintedCase("say any().defined, ' ', all().defined, ' ', one().defined, ' ', none().defined", "False True False True\n"),
		PrintedCase("say any(all(Str, 1), one(Str, Int)).defined, ' ', defined(all(any(1, Str), none(Str,)))", "False True\n"),
		PrintedCase("say Junction.defined, ' ', defined(Junction), ' ', any(Junction).defined", "False False False\n"),
		PrintedCase("say any(1, Str).defined.^name, ' ', defined(any(Str,)).^name", "Bool Bool\n"),
	]

	@Test("the answer is one Bool, by the kind of the junction", arguments: JunctionDefinedProgramTests.cases)
	func defined(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let chainCases: [PrintedCase] = [
		PrintedCase("say any(Str,) // 5", "5\n"),
		PrintedCase("with any(Str,) { say 'yes' } else { say 'no' }", "no\n"),
	]

	@Test("// and with ask the same question", arguments: JunctionDefinedProgramTests.chainCases)
	func chain(_ testCase: PrintedCase) {
		withKnownIssue("// and with do not ask the values of a junction yet") {
			try expectStageOutput(testCase)
		}
	}
}
