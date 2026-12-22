// `unique`, `repeated` and `squish` with `:as` and `:with`, run as whole
// programs through the public API: what is compared, what is given back and
// in which order `:with` gets its arguments.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: unique")
struct UniqueProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1, 1.0, '1', 1e0, 1).unique.raku"#, "(1, 1.0, \"1\", 1e0).Seq\n"),
		PrintedCase(#"say (NaN, NaN).unique.raku"#, "(NaN,).Seq\n"),
		PrintedCase(#"say ((1,2),(1,2)).unique.elems; say ((1,2),(1,2)).unique(:with(&[eqv])).elems"#, "2\n1\n"),
		PrintedCase(#"say (Int, Str, Any, Nil, Int).unique.raku"#, "(Int, Str, Any, Nil).Seq\n"),
		PrintedCase(#"say <a A b B a b c>.unique(:as(&lc)).raku"#, "(\"a\", \"b\", \"c\").Seq\n"),
		PrintedCase(#"say <a A b B a b c>.unique(:with({ $^a.lc eq $^b.lc })).raku"#, "(\"a\", \"b\", \"c\").Seq\n"),
		PrintedCase(#"my @c; (1,2,3).unique(:with(-> $a, $b { @c.push("$a-$b"); False })).eager; say @c.raku"#, "[\"2-1\", \"3-1\", \"3-2\"]\n"),
		PrintedCase(#"my $n = 0; (1,2,3).unique(:as({ $n++; $_ })).eager; say $n"#, "3\n"),
		PrintedCase(#"my @x = 1,1,2; $_++ for @x.unique; say @x"#, "[2 1 3]\n"),
		PrintedCase(#"say unique((1,2),(1,2)).raku"#, "((1, 2), (1, 2)).Seq\n"),
		PrintedCase(#"say unique(<a A b>, :as(&lc)).raku; say unique().raku"#, "(\"a\", \"b\").Seq\n().Seq\n"),
		PrintedCase(#"say (1,1).unique(:nothing).raku"#, "(1,).Seq\n"),
		PrintedCase(#"say (1..*).unique.head(3).raku; say (1..*).unique.is-lazy"#, "(1, 2, 3).Seq\nTrue\n"),
		PrintedCase(#"say (1,2).lazy.unique(:as({ $_ })).is-lazy; say (1..*).unique(:as(-*)).head(2).raku"#, "True\n(1, 2).Seq\n"),
		PrintedCase(#"say 42.unique.raku; say Int.unique.raku"#, "(42,).Seq\n(Int,).Seq\n"),
	]

	@Test("unique keeps the first of each value", arguments: UniqueProgramTests.cases)
	func unique(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: repeated")
struct RepeatedProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1,1,1,2,2).repeated.raku"#, "(1, 1, 2).Seq\n"),
		PrintedCase(#"say <a A b B a b c>.repeated(:as(&lc)).raku"#, "(\"A\", \"B\", \"a\", \"b\").Seq\n"),
		PrintedCase(#"say <a A b B a b c>.repeated(:with({ $^a.lc eq $^b.lc })).raku"#, "(\"A\", \"B\", \"a\", \"b\").Seq\n"),
		PrintedCase(#"say repeated((1,1)).raku; say repeated().raku"#, "(1,).Seq\n().Seq\n"),
		PrintedCase(#"say (1,1,1).repeated(:with(&[==])).raku"#, "(1, 1).Seq\n"),
		PrintedCase(#"say (1..*).map(* div 2).repeated.head(2).raku"#, "(1, 2).Seq\n"),
	]

	@Test("repeated gives every value but the first of its kind", arguments: RepeatedProgramTests.cases)
	func repeated(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: squish")
struct SquishProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1,1,2,2,1).squish.raku"#, "(1, 2, 1).Seq\n"),
		PrintedCase(#"say <a A b B a>.squish(:as(&lc)).raku"#, "(\"a\", \"b\", \"a\").Seq\n"),
		PrintedCase(#"my @c; my @r = (1,2,2,3).squish(:with(-> $a, $b { @c.push("$a-$b"); $a == $b })); say @c.raku; say @r"#, "[\"1-2\", \"2-2\", \"2-3\"]\n[1 2 3]\n"),
		PrintedCase(#"my @c; my @r = (1,2,3).squish(:as({ @c.push($_); $_ })); say @c.raku"#, "[1, 2, 3]\n"),
		PrintedCase(#"my @r = (1,2,3,4,9).squish(:with({ $^b - $^a <= 1 })); say @r"#, "[1 9]\n"),
		PrintedCase(#"my @r = (1,2,4,3,9).squish(:with({ $^b - $^a <= 1 })); say @r"#, "[1 4 9]\n"),
		PrintedCase(#"say (1, 1.0, '1', 1e0, 1e0).squish.raku"#, "(1, 1.0, \"1\", 1e0).Seq\n"),
		PrintedCase(#"say squish((1,1,2,1)).raku; say squish().raku"#, "(1, 2, 1).Seq\n().Seq\n"),
		PrintedCase(#"say (Int, Int, Any).squish.raku"#, "(Int, Any).Seq\n"),
		PrintedCase(#"say (1..*).squish.head(3).raku; say (1..*).squish.is-lazy"#, "(1, 2, 3).Seq\nTrue\n"),
	]

	@Test("squish compares each value with the one before it in the source", arguments: SquishProgramTests.cases)
	func squish(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
