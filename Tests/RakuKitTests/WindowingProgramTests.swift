// `rotor`, `batch`, `toggle` and `roundrobin`, run as whole programs through
// the public API: negative gaps, `:partial`, the errors that come when the
// result is read, and endless sources, of which a bounded part is read.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: rotor")
struct RotorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1..7).rotor(2 => 1).raku"#, "((1, 2), (4, 5)).Seq\n"),
		PrintedCase(#"say (1..7).rotor(2 => 1, :partial).raku"#, "((1, 2), (4, 5), (7,)).Seq\n"),
		PrintedCase(#"say (1..7).rotor(3 => -1, :partial).raku"#, "((1, 2, 3), (3, 4, 5), (5, 6, 7), (7,)).Seq\n"),
		PrintedCase(#"say (1..7).rotor(3 => -2).raku"#, "((1, 2, 3), (2, 3, 4), (3, 4, 5), (4, 5, 6), (5, 6, 7)).Seq\n"),
		PrintedCase(#"say (1..7).rotor(3 => -2, :partial).raku"#, "((1, 2, 3), (2, 3, 4), (3, 4, 5), (4, 5, 6), (5, 6, 7), (6, 7)).Seq\n"),
		PrintedCase(#"say (1..7).rotor(3 => -3).head(3).raku"#, "((1, 2, 3), (1, 2, 3), (1, 2, 3)).Seq\n"),
		PrintedCase(#"say (1..7).rotor(1, 2 => 1, :partial).raku"#, "((1,), (2, 3), (5,), (6, 7)).Seq\n"),
		PrintedCase(#"say (1..7).rotor([1,2]).raku"#, "((1,), (2, 3), (4,), (5, 6), (7,)).Seq\n"),
		PrintedCase(#"say (1..7).rotor($[1,2]).raku"#, "((1, 2), (3, 4), (5, 6)).Seq\n"),
		PrintedCase(#"say (1..7).rotor((1,2), 3).raku"#, "((1, 2), (3, 4, 5), (6, 7)).Seq\n"),
		PrintedCase(#"say (1..7).rotor(0, 3).raku"#, "((), (1, 2, 3), (), (4, 5, 6), ()).Seq\n"),
		PrintedCase(#"say (1..7).rotor(0 => 1).head(2).raku"#, "((), ()).Seq\n"),
		PrintedCase(#"say (1..7).rotor(*).raku"#, "((1, 2, 3, 4, 5, 6, 7),).Seq\n"),
		PrintedCase(#"say (1..7).rotor(2, *).raku"#, "((1, 2), (3, 4, 5, 6, 7)).Seq\n"),
		PrintedCase(#"say (1..7).rotor(2, Inf).raku"#, "((1, 2), (3, 4, 5, 6, 7)).Seq\n"),
		PrintedCase(#"say (1..7).rotor("2").raku"#, "((1, 2), (3, 4), (5, 6)).Seq\n"),
		PrintedCase(#"say (1..7).rotor(2 => 10).raku; say (1..7).rotor(10).raku"#, "((1, 2),).Seq\n().Seq\n"),
		PrintedCase(#"say (1..7).rotor(10, :partial).raku"#, "((1, 2, 3, 4, 5, 6, 7),).Seq\n"),
		PrintedCase(#"say (1..7).rotor(3)[0].^name"#, "List\n"),
		PrintedCase(#"say (1..*).rotor(2).head(3).raku; say (1..*).rotor(2).is-lazy"#, "((1, 2), (3, 4), (5, 6)).Seq\nTrue\n"),
		PrintedCase(#"say (1..*).rotor(2 => -1).head(3).raku"#, "((1, 2), (2, 3), (3, 4)).Seq\n"),
		PrintedCase(#"my @x = 1,2,3,4; for @x.rotor(2) -> @p { @p[0]++ }; say @x"#, "[2 2 4 4]\n"),
		PrintedCase(#"say 42.rotor(1).raku"#, "((42,),).Seq\n"),
	]

	@Test("rotor cuts the values into lists", arguments: RotorProgramTests.cases)
	func rotor(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the errors of rotor and batch")
struct RotorErrorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $s = (1..7).rotor(3 => -4); say "made"; try { $s.eager }; say $!.^name; say $!.got; say $!.range"#, "made\nX::OutOfRange\n-4\n-3..^Inf\n"),
		PrintedCase(#"try { (1..7).rotor(3 => -4).eager }; say $!.message.lines[0]"#, "Rotorizing gap is out of range. Is: -4, should be in -3..^Inf; \n"),
		PrintedCase(#"my $s = (1..7).rotor(-1, 2); say "made"; try { $s.eager }; say $!.^name; say $!.got; say $!.range; say $!.what"#, "made\nX::OutOfRange\n-1\n0..^Inf\nRotorizing sublist length is\n"),
		PrintedCase(#"try { (1..7).rotor(-1 => 2).eager }; say $!.^name; say $!.range"#, "X::OutOfRange\n0..^Inf\n"),
		PrintedCase(#"try { (1..7).rotor(0) }; say $!.^name; say $!.got; say $!.range; say $!.what"#, "X::OutOfRange\n0\n1..^Inf\nBatching sublist length is\n"),
		PrintedCase(#"try { (1..7).batch(-1) }; say $!.^name; say $!.got"#, "X::OutOfRange\n-1\n"),
		PrintedCase(#"try { ().rotor(0) }; say $!.^name"#, "X::OutOfRange\n"),
		PrintedCase(#"try { (1,2).rotor().eager }; say $!.defined"#, "True\n"),
		PrintedCase(#"try { (1,2).batch(*) }; say $!.^name; try { (1,2).batch("3") }; say $!.^name"#, "X::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase(#"try { (1,2).batch(2.5) }; say $!.^name; try { (1,2).batch() }; say $!.^name"#, "X::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase(#"try { Int.rotor(1) }; say $!.^name; try { Int.batch(1) }; say $!.^name"#, "X::Multi::NoMatch\nX::Multi::NoMatch\n"),
	]

	@Test("a size out of range is an error, some at once and some when read", arguments: RotorErrorProgramTests.cases)
	func errors(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: batch")
struct BatchProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1..7).batch(:elems(3)).raku"#, "((1, 2, 3), (4, 5, 6), (7,)).Seq\n"),
		PrintedCase(#"say (1..7).batch(10**30).raku"#, "((1, 2, 3, 4, 5, 6, 7),).Seq\n"),
		PrintedCase(#"say ().batch(2).raku; say (1..*).batch(2).head(2).raku; say (1..*).batch(2).is-lazy"#, "().Seq\n((1, 2), (3, 4)).Seq\nTrue\n"),
	]

	@Test("batch cuts the values into lists of one size", arguments: BatchProgramTests.cases)
	func batch(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: toggle")
struct ToggleProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1,5,2).toggle(* < 4).raku; say (1,5,2).toggle(* > 4, :off).raku"#, "(1,).Seq\n(5, 2).Seq\n"),
		PrintedCase(#"say (1..7).toggle(* < 3, * > 5).raku"#, "(1, 2, 6, 7).Seq\n"),
		PrintedCase(#"say (1..7).toggle(* < 3, * > 4, * < 6).raku"#, "(1, 2, 5).Seq\n"),
		PrintedCase(#"my @a; my @b; (1..6).toggle({ @a.push($_); $_ < 3 }, { @b.push($_); -$_; $_ > 5 }).eager; say @a; say @b"#, "[1 2 3]\n[4 5 6]\n"),
		PrintedCase(#"my $n = 0; say (1..6).toggle({ $n++; $_ < 3 }).eager; say $n"#, "(1 2)\n3\n"),
		PrintedCase(#"say (1..*).toggle(* < 3).head(5).raku"#, "(1, 2).Seq\n"),
		PrintedCase(#"say (1..*).toggle(:off, * > 3).head(3).raku"#, "(4, 5, 6).Seq\n"),
		PrintedCase(#"say (1,2,3).toggle(* < 3).is-lazy; say (1..*).toggle(* < 3).is-lazy"#, "False\nFalse\n"),
		PrintedCase(#"say (1..7).toggle(* < 3, * > 5).is-lazy"#, "False\n"),
	]

	@Test("each test switches the output when it changes its mind", arguments: ToggleProgramTests.cases)
	func toggle(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: roundrobin")
struct RoundrobinProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say roundrobin((1,2,3), (4,), (5,6)).raku"#, "((1, 4, 5), (2, 6), (3,)).Seq\n"),
		PrintedCase(#"say roundrobin((1,2,3), (4,), (5,6), :slip).raku"#, "(1, 4, 5, 2, 6, 3).Seq\n"),
		PrintedCase(#"say roundrobin((1,2)).raku; say roundrobin(1, 2).raku"#, "((1, 2),).Seq\n((1, 2),).Seq\n"),
		PrintedCase(#"say roundrobin($(1,2), (3,)).raku"#, "(($(1, 2), 3),).Seq\n"),
		PrintedCase(#"say roundrobin().raku"#, "().Seq\n"),
		PrintedCase(#"say roundrobin((1,), (2,))[0].^name"#, "List\n"),
		PrintedCase(#"my @a = 1,2; for roundrobin(@a, (8,9)) -> $t { $t[0]++ }; say @a"#, "[2 3]\n"),
		PrintedCase(#"say roundrobin(1..*, <a b>).head(3).raku"#, "((1, \"a\"), (2, \"b\"), (3,)).Seq\n"),
		PrintedCase(#"say roundrobin(1..*, 2..*).head(3).raku; say roundrobin(1..*, <a>).is-lazy"#, "((1, 2), (2, 3), (3, 4)).Seq\nTrue\n"),
	]

	@Test("roundrobin takes one value of each source in turn", arguments: RoundrobinProgramTests.cases)
	func roundrobin(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
