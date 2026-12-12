// The flip-flop operators `ff`, `fff` and their forms that leave out an end,
// run as whole programs through the public API: when each turns on and off,
// what each gives back, the state that belongs to one occurrence of the
// operator (kept between calls of the routine that holds it, one per
// occurrence), and how many times each side is computed.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: flip-flop operators")
struct FlipFlopProgramTests {
	static let rangeCases: [PrintedCase] = [
		PrintedCase("say (^10).grep({ 3 ff 5 })", "(3 4 5)\n"),
		PrintedCase("say (^10).grep({ 3 ff^ 5 })", "(3 4)\n"),
		PrintedCase("say (^10).grep({ 3 ^ff 5 })", "(4 5)\n"),
		PrintedCase("say (^10).grep({ 3 ^ff^ 5 })", "(4)\n"),
		PrintedCase("say (^10).grep({ 3 fff 5 })", "(3 4 5)\n"),
		PrintedCase("say (^10).grep({ 3 fff^ 5 })", "(3 4)\n"),
		PrintedCase("say (^10).grep({ 3 ^fff 5 })", "(4 5)\n"),
		PrintedCase("say (^10).grep({ 3 ^fff^ 5 })", "(4)\n"),
		PrintedCase("say (^6).grep({ $_ == 2 ff * })", "(2 3 4 5)\n"),
		PrintedCase("say (^6).grep({ $_ == 2 fff * })", "(2 3 4 5)\n"),
		PrintedCase("say (^6).grep({ * ff $_ == 2 })", "(0 1 2 3 4 5)\n"),
		PrintedCase("say (^10).grep({ $_ == 3 ff $_ == 5 }).elems", "3\n"),
		PrintedCase("say (1..10).grep({ $_ %% 3 ff $_ %% 4 })", "(3 4 6 7 8 9 10)\n"),
		PrintedCase("say (1..8).grep({ 2 ff 4 }).elems", "3\n"),
		PrintedCase("say (1..5).first({ 3 ff 4 })", "3\n"),
	]

	@Test("the end the flip-flop turns on and off at", arguments: FlipFlopProgramTests.rangeCases)
	func ranges(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// The same value that turns it on may turn it off: `ff` looks at the
	// right side at once, `fff` only on the next value.
	static let sameEndCases: [PrintedCase] = [
		PrintedCase("say <a b c a b c>.grep({ $_ eq 'a' ff $_ eq 'a' })", "(a a)\n"),
		PrintedCase("say <a b c a b c>.grep({ $_ eq 'a' fff $_ eq 'a' })", "(a b c a)\n"),
		PrintedCase("say <a b c a b c>.grep({ $_ eq 'a' ff^ $_ eq 'a' })", "()\n"),
		PrintedCase("say <a b c a b c>.grep({ $_ eq 'a' fff^ $_ eq 'a' })", "(a b c)\n"),
		PrintedCase("say (^6).map({ $_ == 1 ff $_ == 1 })", "(Nil 1 Nil Nil Nil Nil)\n"),
		PrintedCase("say (^6).map({ $_ == 1 fff $_ == 1 })", "(Nil 1 2 3 4 5)\n"),
	]

	@Test("one value that is both ends", arguments: FlipFlopProgramTests.sameEndCases)
	func sameEnd(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// While it is on the operator gives the number of the value, counted
	// from one; off, it gives Nil.
	static let valueCases: [PrintedCase] = [
		PrintedCase("say (^6).map({ $_ == 1 ff $_ == 3 })", "(Nil 1 2 3 Nil Nil)\n"),
		PrintedCase("say (^6).map({ $_ == 1 ff^ $_ == 3 })", "(Nil 1 2 Nil Nil Nil)\n"),
		PrintedCase("say (^6).map({ $_ == 1 fff $_ == 3 })", "(Nil 1 2 3 Nil Nil)\n"),
		PrintedCase("say (^6).map({ $_ == 1 ^ff $_ == 3 })", "(Nil Nil 2 3 Nil Nil)\n"),
		PrintedCase("say (^6).map({ $_ == 1 ^ff^ $_ == 3 })", "(Nil Nil 2 Nil Nil Nil)\n"),
		PrintedCase("say (^6).map({ ($_ == 1 ff $_ == 3).so })", "(False True True True False False)\n"),
		PrintedCase("say (^6).map({ ($_ == 1 ff $_ == 3) ?? 'on' !! 'off' })", "(off on on on off off)\n"),
	]

	@Test("what the operator gives back", arguments: FlipFlopProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let statementCases: [PrintedCase] = [
		PrintedCase("for 1..6 { say $_ if 2 ff 4 }", "2\n3\n4\n"),
		PrintedCase("for 1..6 { say $_ if 2 fff 4 }", "2\n3\n4\n"),
		PrintedCase("say $_ if 2 ff 4 for 1..6", "2\n3\n4\n"),
		PrintedCase("for <a b c d e> { say $_ if /b/ ff /d/ }", "b\nc\nd\n"),
		PrintedCase("for <a b c d e> { say $_ if /b/ ff^ /d/ }", "b\nc\n"),
		PrintedCase("for <a b c d e> { say $_ if /b/ ^ff /d/ }", "c\nd\n"),
		PrintedCase("for <a b c d e> { say $_ if /b/ ^ff^ /d/ }", "c\n"),
		PrintedCase("say <a b c d>.grep({ /b/ ff /c/ }).join", "bc\n"),
	]

	@Test("flip-flops in statements and with patterns on both sides", arguments: FlipFlopProgramTests.statementCases)
	func statements(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// The state belongs to the place in the program where the operator is
	// written, not to a call.
	static let stateCases: [PrintedCase] = [
		PrintedCase("sub f($x) { $x == 2 ff $x == 4 }; say (1..5).map({ f($_) ?? 1 !! 0 })", "(0 1 1 1 0)\n"),
		PrintedCase("sub f($x) { ($x == 2 ff $x == 4) ?? 1 !! 0 }; say (1..3).map(&f); say (4..5).map(&f)", "(0 1 1)\n(1 0)\n"),
		PrintedCase("my @r; for 1..3 { for 1..6 { push @r, $_ if 2 ff 4 } }; say @r", "[2 3 4 2 3 4 2 3 4]\n"),
		PrintedCase("my @r; for 1..2 { for 1..4 { @r.push($_) if 2 ff 3 } }; say @r", "[2 3 2 3]\n"),
		PrintedCase("my @r; for 1..8 { push @r, $_ if 2 ff 4 and 3 ff 6 }; say @r", "[3 4]\n"),
		PrintedCase("my @a; for 1..8 { @a.push($_) if 2 ff 4; @a.push(-$_) if 3 ff 6 }; say @a", "[2 3 -3 4 -4 -5 -6]\n"),
	]

	@Test("each occurrence of the operator has a state of its own", arguments: FlipFlopProgramTests.stateCases)
	func state(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// How often each side is computed: operands are evaluated only while they
	// can change the state. The left side is computed while the operator is
	// off, the right side while it is on (for `ff` also on the value that
	// turned it on, for `fff` from the next value). Values 1..6, ends 2 and 4:
	// `ff` 1+2+1+1+1+1 = 7 calls, `fff` 1+1+1+1+1+1 = 6.
	static let countCases: [PrintedCase] = [
		PrintedCase(
			"my $n = 0; my @r; for 1..6 { $n++; push @r, $_ if ($_ == 2 ff $_ == 4) }; say @r; say $n", "[2 3 4]\n6\n"),
		PrintedCase(
			"my $calls = 0; sub l($x) { $calls++; $x == 2 }; sub r($x) { $calls++; $x == 4 }; my @r = (1..6).grep({ l($_) ff r($_) }); say @r; say $calls",
			"[2 3 4]\n7\n"),
		PrintedCase(
			"my $calls = 0; sub l($x) { $calls++; $x == 2 }; sub r($x) { $calls++; $x == 4 }; my @r = (1..6).grep({ l($_) fff r($_) }); say @r; say $calls",
			"[2 3 4]\n6\n"),
	]

	@Test("how often each side is computed", arguments: FlipFlopProgramTests.countCases)
	func counts(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
