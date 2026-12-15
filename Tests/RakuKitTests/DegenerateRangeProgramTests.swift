// Ranges whose ends are `NaN` or an infinity, a lazy `map` or `grep` that
// runs in sink context and ends with `last`, and a `Match` unpacked in a
// subsignature.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of `roundF.txt` in `t/agents/test-writer/e22/`,
// run one process per line with a time limit in both front-ends (`run.pl`).
// Only `.head` reads a range that never ends.

import RakuKit
import Testing

@Suite("Programs: ranges with NaN or an infinity at an end")
struct DegenerateRangeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (NaN..NaN).head(3)", "(NaN NaN NaN)\n"),
		PrintedCase("say (NaN^..NaN).head(3)", "(NaN NaN NaN)\n"),
		PrintedCase("say (-Inf..5).head(2)", "(-Inf -Inf)\n"),
		// No value when the lower end is NaN and the upper end is anything but NaN, or the range excludes the end.
		PrintedCase("say (NaN..^NaN).head(3)", "()\n"),
		PrintedCase("say (NaN..1).head(3)", "()\n"),
		// A finite lower end counts up when the upper end is NaN.
		PrintedCase("say (1..NaN).head(3)", "(1 2 3)\n"),
		PrintedCase("say (Inf..0).elems", "0\n"),
	]

	@Test("a range with NaN or an infinity at an end gives the values the language gives", arguments: DegenerateRangeProgramTests.cases)
	func ends(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let sinkCases: [PrintedCase] = [
		PrintedCase(#"(1..*).map({ say $_; last if $_ > 2 }); say "done""#, "1\n2\n3\ndone\n"),
		PrintedCase(#"(1..*).grep({ say $_; last if $_ > 2; True }); say "done""#, "1\n2\n3\ndone\n"),
	]

	@Test("a lazy map or grep over a range without an end runs in sink context until last", arguments: DegenerateRangeProgramTests.sinkCases)
	func sink(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a Match in a subsignature")
struct MatchSubsignatureProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f($ ($a, $b)) { say "$a|$b" }; "ab" ~~ /(.)(.)/; f($/)"#, "a|b\n"),
		// A capture that took no part comes as an undefined value, and a named one by its name.
		PrintedCase(
			#"sub f($m ($a, $b?, $c?, :$x)) { say $a.Str, "|", $b.defined, "|", $c.defined, "|", $x.Str }; "abc" ~~ /(a)[(z)|b](q)?$<x>=c/; f($/)"#,
			"a|False|False|c\n"),
	]

	@Test("the positional captures of a Match bind the positional parameters and the named ones the named", arguments: MatchSubsignatureProgramTests.cases)
	func unpacked(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
