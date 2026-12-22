// `reduce`, `produce`, `min`, `max` and `minmax`, run as whole programs
// through the public API: the grouping the routine asks for, routines of more
// than two parameters, empty sources and the adverbs of `min` and `max`.
//
// Expected values come from running the language. Four differ on purpose:
// `produce` with a chaining operator works on a `Seq`, `last` in `produce`
// keeps the value already made, `min` with `&by` and `:!k` uses `&by`, and
// `minmax` passes over an empty list.

import RakuKit
import Testing

@Suite("Programs: reduce and produce by the grouping of the routine")
struct ReductionGroupingProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1,2,3,4).reduce(&[-]); say (1,2,3,4).produce(&[-]).raku"#, "-8\n(1, -1, -4, -8).Seq\n"),
		PrintedCase(#"say (2,3,2).reduce(&[**]); say (2,3,2).produce(&[**]).raku"#, "512\n(2, 9, 512).Seq\n"),
		PrintedCase(#"say (1,2,3).reduce(&[=>]).raku"#, "1 => 2 => 3\n"),
		PrintedCase(#"say (1,2,3).reduce(&[<]); say (1,2,2,5).produce(&[<]).raku"#, "True\n(Bool::True, Bool::True, Bool::False, Bool::False).Seq\n"),
		PrintedCase(#"say (1,2,3).Seq.produce(&[<]).raku"#, "(Bool::True, Bool::True, Bool::True).Seq\n"),
		PrintedCase(#"my \s = (1,2,3).map(* + 0); say [\<] s"#, "(True True True)\n"),
		PrintedCase(#"say (1,2,3).reduce(&[,]).raku; say (1,2,3).produce(&[,]).raku"#, "(1, 2, 3)\n((1,), (1, 2), (1, 2, 3)).Seq\n"),
		PrintedCase(#"say (3,1,2).produce(&[min]).raku; say (1,2,3).reduce(&max)"#, "(3, 1, 1).Seq\n3\n"),
		PrintedCase(#"sub f($a, $b) is assoc<right> { "($a$b)" }; say <a b c d>.reduce(&f); say <a b c d>.produce(&f).raku"#, "(a(b(cd)))\n(\"d\", \"(cd)\", \"(b(cd))\", \"(a(b(cd)))\").Seq\n"),
		PrintedCase(#"sub f($a, $b) is assoc<left> { "($a$b)" }; say <a b c d>.reduce(&f)"#, "(((ab)c)d)\n"),
		PrintedCase(#"sub f($a, $b, $c) is assoc<right> { "($a$b$c)" }; say <a b c d e>.reduce(&f); say <a b c d e>.produce(&f).raku"#, "(ab(cde))\n(\"e\", \"(cde)\", \"(ab(cde))\").Seq\n"),
		PrintedCase(#"sub infix:<§>($a, $b) is assoc<right> { "($a$b)" }; say <a b c>.reduce(&infix:<§>)"#, "(a(bc))\n"),
		PrintedCase(#"sub f($a, $b) is assoc<right> { $a - $b }; say reduce(&f, 10, 3, 2)"#, "9\n"),
	]

	@Test("the routine says how it groups, not the place it is used in", arguments: ReductionGroupingProgramTests.cases)
	func grouping(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: reduce and produce with routines of another arity")
struct ReductionArityProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1..5).reduce({ $^a + $^b * $^c }); say (1..5).produce({ $^a + $^b * $^c }).raku"#, "27\n(1, 7, 27).Seq\n"),
		PrintedCase(#"say (1..4).reduce({ $^a + $^b * $^c }); say (1..4).produce({ $^a + $^b * $^c }).raku"#, "7\n(1, 7).Seq\n"),
		PrintedCase(#"say (1,2).produce({ $^a + $^b * $^c }).raku; try { (1,2).reduce({ $^a + $^b * $^c }) }; say $!.^name"#, "(1,).Seq\nX::AdHoc\n"),
		PrintedCase(#"say (1..4).reduce(-> $a, $b, $c? { "$a|$b|$c" })"#, "1|2|3\n"),
		PrintedCase(#"say (1,2,3).reduce(-> *@a { @a.elems })"#, "2\n"),
		PrintedCase(#"try { (1,2).reduce(-> $a { 1 }) }; say $!.^name; try { (1,2).produce(-> $a { 1 }).eager }; say $!.^name"#, "X::AdHoc\nX::AdHoc\n"),
		PrintedCase(#"say ().reduce(&[+]); say ().reduce(&[*]); say ().reduce(&[**]); say ().reduce(&[<]); say ().reduce(&[min])"#, "0\n1\n1\nTrue\nInf\n"),
		PrintedCase(#"say ().produce(&[+]).raku; say ().produce(&[**]).raku; say ().produce(&[<]).raku"#, "().Seq\n(1,).Seq\n(Bool::True,).Seq\n"),
		PrintedCase(#"say (1,).reduce(&[+]); say (1,).produce(&[+]).raku"#, "1\n(1,).Seq\n"),
		PrintedCase(#"try { ().reduce({ $^a + $^b }) }; say $!.^name; say ().produce({ $^a + $^b }).raku"#, "X::AdHoc\n().Seq\n"),
		PrintedCase(#"sub f($a, $b) { $a }; try { ("a",).reduce(&f) }; say $!.^name; say ("a",).produce(&f).raku"#, "X::AdHoc\n(\"a\",).Seq\n"),
		PrintedCase(#"say (1,2,3,4).reduce({ last if $^b == 3; $^a + $b })"#, "3\n"),
		PrintedCase(#"say (1,2,3,4).produce({ last if $^b == 3; $^a + $b }).raku"#, "(1, 3).Seq\n"),
		PrintedCase(#"say (1,2,3,4).produce({ next if $^b == 2; $^a + $b }).raku"#, "(1, 4, 8).Seq\n"),
		PrintedCase(#"say Int.reduce(&[+]).raku; say Int.produce(&[+]).raku"#, "Nil\nNil\n"),
		PrintedCase(#"try { (1,2).reduce(3) }; say $!.^name"#, "X::Multi::NoMatch\n"),
	]

	@Test("the parameters decide how many values a step takes", arguments: ReductionArityProgramTests.cases)
	func arity(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: min and max with adverbs")
struct ExtremeAdverbProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a = 3,1,4,1,5,5; say @a.min(:k).raku; say @a.min(:v).raku; say @a.min(:kv).raku; say @a.min(:p).raku"#, "(1, 3)\n(1, 1)\n(1, 1, 3, 1)\n(1 => 1, 3 => 1)\n"),
		PrintedCase(#"my @a = 3,1,4,1,5,5; say @a.max(:k).raku; say @a.max(:kv).raku"#, "(4, 5)\n(4, 5, 5, 5)\n"),
		PrintedCase(#"my @a = 3,1,4,1,5,5; say @a.min(:!k).raku; say @a.min(-*, :!k); say @a.min(-*, :!p)"#, "1\n5\n5\n"),
		PrintedCase(#"my @a = 3,1,4,1,5,5; say @a.min(:k, :v).raku; say @a.min(:nothing)"#, "(1, 3)\n1\n"),
		PrintedCase(#"say ().min(:k).raku; say ().max(:p).raku; say ().min; say ().max"#, "()\n()\nInf\n-Inf\n"),
		PrintedCase(#"say (1,).min(:k).raku; say (1,).minpairs.raku"#, "(0,)\n(0 => 1,)\n"),
		PrintedCase(#"say (Any, 3, 1).min(:k).raku; say (Any, 3, 1).min; say (Any, 3, 1).max"#, "(2,)\n1\n3\n"),
		PrintedCase(#"say (Any, Int).min; say (Any, Int).max; say (Any, Int).min(:k).raku"#, "Inf\n-Inf\n()\n"),
		PrintedCase(#"say (1, 1.0).min.raku; say (1, 1.0).max.raku; say (1 min 1.0).raku; say (1 max 1.0).raku"#, "1\n1\n1.0\n1.0\n"),
		PrintedCase(#"say (1, NaN, 3).max; say (1, NaN, 3).min; say (10, '9', 2).max.raku"#, "NaN\n1\n\"9\"\n"),
		PrintedCase(#"say (-3, 2, 1).min(*.abs); say (-3, 2, 1).max(:by(*.abs), :k).raku"#, "1\n(0,)\n"),
		PrintedCase(#"my $n = 0; (1,2,3).min({ $n++; $_ }); say $n"#, "3\n"),
		PrintedCase(#"say {b => 1, a => 2}.min.raku; say {b => 1, a => 2}.max(:k).raku; say {b => 1, a => 2}.min(*.value).raku"#, ":a(2)\n(\"a\",)\n:b(1)\n"),
		PrintedCase(#"say (1..^5).min; say (1..^5).max; say max(1..^5); say min(1..^5, 0)"#, "1\n5\n5\n0\n"),
		PrintedCase(#"say (3..5).min(:k); say (3..5).max(:k); say (3..5).max(:kv).raku; say (3..5).max(:p).raku"#, "0\n2\n(2, 5)\n2 => 5\n"),
		PrintedCase(#"say (3..5).min(:v); say (1..5).min(:by(-*))"#, "3\n5\n"),
		PrintedCase(#"try { (1..5).min(-*) }; say $!.^name"#, "X::Multi::NoMatch\n"),
		PrintedCase(#"say min(3, 1, 1, :k).raku; say max((1, 2), :p).raku"#, "(1, 2)\n(1 => 2,)\n"),
		PrintedCase(#"try { Int.min }; say $!.^name; say 42.min(:k).raku"#, "X::Multi::NoMatch\n(0,)\n"),
	]

	@Test("adverbs give every value that ties, undefined values are passed over", arguments: ExtremeAdverbProgramTests.cases)
	func extremes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: minpairs and maxpairs")
struct ExtremePairsProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a = 3,1,4,1,5,5; say @a.minpairs.raku; say @a.maxpairs.raku"#, "(1 => 1, 3 => 1)\n(4 => 5, 5 => 5)\n"),
		PrintedCase(#"say ().minpairs.raku; say ().maxpairs.raku"#, "()\n()\n"),
		PrintedCase(#"say (Any, 3, 1, Int).minpairs.raku; say (Any, 3, 1).maxpairs.raku"#, "(2 => 1,)\n(1 => 3,)\n"),
		PrintedCase(#"say {b => 1, a => 2, c => 1}.minpairs.sort.raku; say {b => 1, a => 2}.maxpairs.raku"#, "(:b(1), :c(1)).Seq\n(:a(2),)\n"),
		PrintedCase(#"say (1..5).minpairs.raku; say (1..5).maxpairs.raku"#, "(0 => 1,)\n(4 => 5,)\n"),
	]

	@Test("every index that holds the extreme is given with its value", arguments: ExtremePairsProgramTests.cases)
	func pairs(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: minmax")
struct MinmaxProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say ().minmax.raku; say (1,).minmax.raku; say (Any, 1, 3).minmax.raku"#, "Inf..-Inf\n1..1\n1..3\n"),
		PrintedCase(#"say (1^..3, 5..^9).minmax.raku; say (2..^5, 4).minmax.raku"#, "1^..^9\n2..^5\n"),
		PrintedCase(#"say ((3,1), (9,2)).minmax.raku; say ((), 7).minmax.raku"#, "1..9\n7..7\n"),
		PrintedCase(#"say minmax(3,1,2).raku; say (1 minmax 3).raku"#, "1..3\n1..3\n"),
		PrintedCase(#"say (1..5).minmax.raku; say (1^..^5).minmax.raku; say (5..1).minmax.raku"#, "(1, 5)\n(2, 4)\n(5, 1)\n"),
		PrintedCase(#"say (1..5).minmax(:by(-*)).raku; say minmax(1..^5).raku"#, "5..1\n1..4\n"),
		PrintedCase(#"my $f = (1.5..^3.5).minmax; say $f.^name; say $f.exception.^name; $f.so"#, "Failure\nX::AdHoc\n"),
		PrintedCase(#"say {b => 1, a => 2}.minmax.raku"#, ":a(2)..:b(1)\n"),
		PrintedCase(#"say (1..10).minmax({ ($_ - 3) * ($_ - 5) }).raku"#, "4..10\n"),
	]

	@Test("minmax gives the range of the extremes", arguments: MinmaxProgramTests.cases)
	func minmax(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
