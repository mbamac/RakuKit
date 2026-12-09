// The blocks that run at the entry and the exit of a scope (`ENTER`, `LEAVE`,
// `KEEP`, `UNDO`, `PRE`, `POST`) and in a loop (`FIRST`, `NEXT`, `LAST`), run
// as whole programs: the order they run in on every kind of exit, what counts
// as a successful exit, what they see in `$_`, and the failure of a check.
//
// Expected values come from running the language. A line ending with
// `// spec` states a rule fixed on purpose: the end of a turn runs every `NEXT`
// first, then the queue of `LEAVE`/`KEEP`/`UNDO`, then `POST`; several `LAST`
// run last to first; `KEEP` sees the value of its scope in `$_`; a failing
// `POST` does not replace the exception that ended the scope.

import RakuKit
import Testing

// A program is run with a harness in front of it that prints the log of the
// phasers, the value of the block and the exception it ended with.
private let blockHarness =
	#"my $s; sub t(&code, $l) { $s = ''; my $r = try code(); my $e = $!; say $l ~ ': ' ~ $s ~ ' | ' ~ ($r.defined ?? $r !! 'undef') ~ ' | ' ~ ($e.defined ?? $e.^name ~ '(' ~ $e.message ~ ')' !! '-') }; "#

private let loopHarness = #"my $s = ''; sub show($l) { say $l ~ ': ' ~ $s; $s = '' }; "#

private func block(_ body: String, _ printed: String) -> PrintedCase {
	PrintedCase(blockHarness + body, printed)
}

private func loop(_ body: String, _ printed: String) -> PrintedCase {
	PrintedCase(loopHarness + body, printed)
}

private func plain(_ body: String, _ printed: String) -> PrintedCase {
	PrintedCase(body, printed)
}

private func expectPrinted(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

@Suite("Programs: phasers of a block")
struct BlockPhaserOrderProgramTests {
	static let cases: [PrintedCase] = [
		block(#"t({ PRE { $s ~= 'P1'; True }; PRE { $s ~= 'P2'; True }; ENTER { $s ~= 'E1' }; ENTER { $s ~= 'E2' }; LEAVE { $s ~= 'L1' }; KEEP { $s ~= 'K1' }; UNDO { $s ~= 'U1' }; LEAVE { $s ~= 'L2' }; KEEP { $s ~= 'K2' }; UNDO { $s ~= 'U2' }; POST { $s ~= 'Q1'; True }; POST { $s ~= 'Q2'; True }; $s ~= 'body'; 42 }, 'B1')"#, "B1: P1P2E1E2bodyK2L2K1L1Q2Q1 | 42 | -\n"),
		block(#"t({ ENTER { $s ~= 'E' }; LEAVE { $s ~= 'L1' }; KEEP { $s ~= 'K' }; UNDO { $s ~= 'U' }; LEAVE { $s ~= 'L2' }; POST { $s ~= 'Q'; True }; $s ~= 'body'; Nil }, 'B2')"#, "B2: EbodyL2UL1Q | undef | -\n"),
		block(#"t({ ENTER { $s ~= 'E' }; LEAVE { $s ~= 'L' }; KEEP { $s ~= 'K' }; UNDO { $s ~= 'U' }; POST { $s ~= 'Q'; True }; $s ~= 'body'; die 'boom' }, 'B3')"#, "B3: EbodyULQ | undef | X::AdHoc(boom)\n"),
		block(#"t({ $s ~= 'body'; POST { $s ~= 'Q'; True }; UNDO { $s ~= 'U' }; KEEP { $s ~= 'K' }; LEAVE { $s ~= 'L' }; ENTER { $s ~= 'E' }; PRE { $s ~= 'P'; True }; 1 }, 'B4')"#, "B4: PEbodyLKQ | 1 | -\n"),
		block(#"sub r1 { ENTER $s ~= 'E'; LEAVE $s ~= 'L'; KEEP $s ~= 'K'; UNDO $s ~= 'U'; return 5; $s ~= 'X' }; t({ r1() }, 'B5')"#, "B5: EKL | 5 | -\n"),
		block(#"sub r2 { ENTER $s ~= 'E'; LEAVE $s ~= 'L'; KEEP $s ~= 'K'; UNDO $s ~= 'U'; fail 'f'; $s ~= 'X' }; t({ my $f = r2(); $f.so; 'fail-handled' }, 'B6')"#, "B6: EUL | fail-handled | -\n"),
		block(#"sub r3 { ENTER $s ~= 'E'; LEAVE $s ~= 'L'; KEEP $s ~= 'K'; UNDO $s ~= 'U'; return; }; t({ r3() }, 'B7')"#, "B7: EUL | undef | -\n"),
		block(#"sub r4 { ENTER $s ~= 'E'; LEAVE $s ~= 'L'; KEEP $s ~= 'K'; UNDO $s ~= 'U'; die 'd' }; t({ r4() }, 'B8')"#, "B8: EUL | undef | X::AdHoc(d)\n"),
		block(#"t({ LEAVE $s ~= 'Lo'; { LEAVE $s ~= 'Li'; die 'x'; } }, 'B9')"#, "B9: LiLo | undef | X::AdHoc(x)\n"),
		block(#"t({ LEAVE $s ~= 'L'; CATCH { default { $s ~= 'C' } }; ENTER $s ~= 'E'; die 'x'; }, 'B10')"#, "B10: ECL | undef | -\n"),
		block(#"t({ LEAVE $s ~= 'Lo'; CATCH { default { $s ~= 'C' } }; { LEAVE $s ~= 'Li'; die 'x'; } }, 'B11')"#, "B11: CLiLo | undef | -\n"),
		block(#"t({ LEAVE $s ~= 'L1'; LEAVE { $s ~= 'L2'; die 'inleave' }; LEAVE $s ~= 'L3'; 1 }, 'B12')"#, "B12: L3L2L1 | undef | X::AdHoc(inleave)\n"),
		block(#"t({ LEAVE die 'a'; LEAVE die 'b'; 1 }, 'B13')"#, "B13:  | undef | X::PhaserExceptions(Multiple exceptions were thrown by LEAVE/POST phasers)\n"),
		block(#"t({ LEAVE die 'inleave'; die 'body'; }, 'B14')"#, "B14:  | undef | X::AdHoc(inleave)\n"),
		block(#"t({ ENTER { $s ~= 'E1'; die 'e' }; ENTER { $s ~= 'E2' }; LEAVE { $s ~= 'L' }; UNDO { $s ~= 'U' }; $s ~= 'body'; }, 'B15')"#, "B15: E1UL | undef | X::AdHoc(e)\n"),
		block(#"t({ $s ~= 'body'; die 'x'; LEAVE $s ~= 'L'; }, 'B16')"#, "B16: bodyL | undef | X::AdHoc(x)\n"),
		block(#"t({ $s ~= 'b'; LEAVE $s ~= 'L' }, 'B18')"#, "B18: bL | undef | -\n"),
		block(#"t({ $s ~= 'b'; ENTER 7 }, 'B19')"#, "B19: b | 7 | -\n"),
	]

	@Test("every kind of exit of a block runs its phasers in the order of their kind", arguments: BlockPhaserOrderProgramTests.cases)
	func order(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let sourceCases: [PrintedCase] = [
		plain(#"my $s = ''; EVAL q{ ENTER $s ~= 'E'; LEAVE $s ~= 'L'; $s ~= 'b' }; say $s"#, "EbL\n"),
		plain(#"my $v; ENTER { $v = 'entered' }; say $v"#, "entered\n"),
		plain(#"my $v = 1; ENTER { say "ENTER sees v: {$v.raku}" }; say $v"#, "ENTER sees v: Any\n1\n"),
		plain(#"LEAVE { say 'left mainline' }; say 'body'"#, "body\nleft mainline\n"),
		plain(#"END { say 'end' }; LEAVE { say 'leave' }; say 'body'"#, "body\nleave\nend\n"),
		plain(#"sub t { LEAVE say "LEAVE sees \$_: {$_.raku}"; $_ = 5; 42 }; t()"#, "LEAVE sees $_: 5\n"),
		plain(#"sub foo { LEAVE { say 'OK' }; die 'foobar' }; try foo(); say $!.message"#, "OK\nfoobar\n"),
		plain(#"sub thrower { LEAVE say "LEAVE thrower"; die 'y' }; { thrower(); CATCH { default { say "CATCH" } } }; say "after""#, "CATCH\nLEAVE thrower\nafter\n"),
		plain(#"my $s; try { LEAVE { $s = $!.defined ?? $!.message !! 'undef' }; die 'foo' }; say $s"#, "foo\n"),
		plain(#"sub t { LEAVE say "LEAVE sees: {$!.defined}"; die 'x' }; try t()"#, "LEAVE sees: False\n"),
		plain(#"sub foo() { LEAVE die 'wtf'; LEAVE die 'omg'; }; try foo(); say $!.^name; say $!.exceptions.map(*.message).join(','); say $!.message"#, "X::PhaserExceptions\nomg,wtf\nMultiple exceptions were thrown by LEAVE/POST phasers\n"),
		plain(#"-> { LEAVE say (7 - ENTER 5) }()"#, "2\n"),
		plain(#"my $x = 0; sub f { ENTER $x++; 1 }; f(); f(); say $x"#, "2\n"),
		plain(#"UNDO { say 'undone' }; Nil"#, "undone\n"),
		plain(#"UNDO { say 'undone' }; try { die 'foobar' }; say 'after'"#, "after\nundone\n"),
	]

	@Test("phasers of a unit, of EVAL and of a routine give what the language gives", arguments: BlockPhaserOrderProgramTests.sourceCases)
	func units(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	// A phaser that throws does not reach the `CATCH` of its own block; the
	// block that surrounds it gets the exception.
	static let catchCases: [PrintedCase] = [
		plain(#"sub k { ENTER die 'enter21'; CATCH { default { say "CATCH saw: {.message}" } }; 1 }; try k(); say "outer: " ~ $!.message"#, "outer: enter21\n"),
		plain(#"try { { LEAVE die 'leave'; CATCH { default { say "CATCH saw: {.message}" } } } }; say "outer: " ~ $!.message"#, "outer: leave\n"),
		plain(#"try { { KEEP die 'keep'; CATCH { default { say "CATCH saw: {.message}" } }; 1 } }; say "outer: " ~ $!.message"#, "outer: keep\n"),
		plain(#"try { { POST die 'post'; CATCH { default { say "CATCH saw: {.message}" } }; 1 } }; say "outer: " ~ $!.message"#, "outer: post\n"),
		plain(#"try { for 1 { FIRST die 'first'; CATCH { default { say "CATCH saw: {.message}" } } } }; say "outer: " ~ $!.message"#, "outer: first\n"),
		plain(#"try { for 1 { NEXT die 'next'; CATCH { default { say "CATCH saw: {.message}" } } } }; say "outer: " ~ $!.message"#, "outer: next\n"),
		plain(#"try { for 1 { LAST die 'last'; CATCH { default { say "CATCH saw: {.message}" } } } }; say "outer: " ~ $!.message"#, "outer: last\n"),
		plain(#"try { { die 'body'; CATCH { default { say "CATCH saw: {.message}" } } } }; say "outer: " ~ ($!.defined ?? $!.message !! 'none')"#, "CATCH saw: body\nouter: none\n"),
	]

	@Test("an exception thrown by a phaser skips the CATCH of the block it belongs to", arguments: BlockPhaserOrderProgramTests.catchCases)
	func catchSkipped(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	// The queue of a block that is left before the closures exist, and a block
	// whose body is only a phaser.
	@Test("a block without phasers runs as it did, and a body that is only a phaser gives its value")
	func noPhasers() throws {
		try expectPrinted(plain(#"my $x = 0; for 1..3 { $x += $_ }; say $x; sub f { 5 }; say f()"#, "6\n5\n"))
		try expectPrinted(plain(#"say do { ENTER 5 }"#, "5\n"))
	}
}

@Suite("Programs: phasers of a loop")
struct LoopPhaserOrderProgramTests {
	static let cases: [PrintedCase] = [
		loop(#"for 1..2 { NEXT $s ~= "N$_"; LEAVE $s ~= "L$_"; $s ~= "b$_" }; show 'L1'"#, "L1: b1N1L1b2N2L2\n"), // spec
		loop(#"for 1..2 { LEAVE $s ~= "L$_"; NEXT $s ~= "N$_"; $s ~= "b$_" }; show 'L2'"#, "L2: b1N1L1b2N2L2\n"), // spec
		loop(#"for 1..2 { NEXT $s ~= "N$_"; LEAVE $s ~= "L$_"; $s ~= "b$_"; next; $s ~= 'X' }; show 'L3'"#, "L3: b1N1L1b2N2L2\n"),
		loop(#"for 1..3 { FIRST $s ~= 'F'; NEXT $s ~= "N$_"; LEAVE $s ~= "L$_"; LAST $s ~= "Z$_"; $s ~= "b$_"; last if $_ == 2 }; show 'L4'"#, "L4: Fb1N1L1b2L2Z2\n"), // spec
		loop(#"for 1..2 { LAST $s ~= 'Z1'; LAST $s ~= 'Z2'; FIRST $s ~= 'F1'; FIRST $s ~= 'F2'; NEXT $s ~= 'N1'; NEXT $s ~= 'N2'; ENTER $s ~= 'E1'; ENTER $s ~= 'E2'; LEAVE $s ~= 'L1'; LEAVE $s ~= 'L2' }; show 'L5'"#, "L5: F1F2E1E2N2N1L2L1E1E2N2N1L2L1Z2Z1\n"), // spec
		loop(#"try { for 1..3 { NEXT $s ~= "N$_"; LEAVE $s ~= "L$_"; LAST $s ~= "Z$_"; die 'x' if $_ == 2 } }; show 'L6'"#, "L6: N1L1L2\n"), // spec
		loop(#"sub r7 { for 1..3 { NEXT $s ~= "N$_"; LEAVE $s ~= "L$_"; LAST $s ~= "Z$_"; return 7 if $_ == 2 } }; r7(); show 'L7'"#, "L7: N1L1L2\n"), // spec
		loop(#"my $redone = 0; for 1..2 { ENTER $s ~= "E$_"; NEXT $s ~= "N$_"; LEAVE $s ~= "L$_"; FIRST $s ~= 'F'; $s ~= "b$_"; if $_ == 1 && !$redone++ { redo } }; show 'L8'"#, "L8: FE1b1L1E1b1N1L1E2b2N2L2\n"), // spec
		loop(#"my $i = 0; while $i < 2 { FIRST $s ~= 'F'; ENTER $s ~= "E$i"; NEXT $s ~= "N$i"; LEAVE $s ~= "L$i"; LAST $s ~= "Z$i"; $i++ }; show 'L9'"#, "L9: FE0N1L1E1N2L2Z2\n"), // spec
		loop(#"my $i = 0; while $i < 5 { NEXT $s ~= "N$i"; LEAVE $s ~= "L$i"; LAST $s ~= "Z$i"; $i++; last if $i == 2 }; show 'L10'"#, "L10: N1L1L2Z2\n"), // spec
		loop(#"loop (my $j = 0; $j < 2; $j++) { NEXT $s ~= "N$j"; LEAVE $s ~= "L$j"; LAST $s ~= "Z$j"; $s ~= "b$j" }; show 'L11'"#, "L11: b0N0L0b1N1L1Z2\n"), // spec
		loop(#"my $i = 0; repeat { FIRST $s ~= 'F'; NEXT $s ~= "N$i"; LEAVE $s ~= "L$i"; LAST $s ~= "Z$i"; $i++ } while $i < 2; show 'L12'"#, "L12: FN1L1N2L2Z2\n"), // spec
		loop(#"for () { FIRST $s ~= 'F'; LAST $s ~= 'Z' }; show 'L13a'"#, "L13a: \n"),
		loop(#"my $i = 5; while $i < 2 { FIRST $s ~= 'F'; LAST $s ~= 'Z' }; show 'L13b'"#, "L13b: \n"),
		loop(#"loop (my $k = 5; $k < 2; $k++) { FIRST $s ~= 'F'; LAST $s ~= 'Z' }; show 'L13c'"#, "L13c: \n"),
		loop(#"for <a b c> -> $x { LAST $s ~= "Z$x"; NEXT $s ~= "N$x" }; show 'L14'"#, "L14: NaNbNcZc\n"),
		loop(#"{ FIRST $s ~= 'F'; NEXT $s ~= 'N'; LAST $s ~= 'Z'; $s ~= 'b' }; show 'L15'"#, "L15: Fb\n"),
		loop(#"sub s16 { FIRST $s ~= 'F'; NEXT $s ~= 'N'; LAST $s ~= 'Z'; $s ~= 'b' }; s16(); s16(); show 'L16'"#, "L16: Fbb\n"),
		loop(#"for 1..2 -> $o { for 1..2 { FIRST $s ~= "F$o" } }; show 'L17'"#, "L17: F1F2\n"),
		loop(#"$s ~= "m$_" for 1..2; show 'L18'"#, "L18: m1m2\n"),
		loop(#"for 1..3 { $s ~= "b$_"; NEXT { $s ~= "N$_"; last } ; LAST $s ~= "Z$_" }; show 'L19'"#, "L19: b1N1Z1\n"),
		loop(#"for 1..3 { LEAVE { $s ~= "L$_" }; $s ~= "b$_"; NEXT $s ~= "N$_"; next if $_ == 1; $s ~= "c$_" }; show 'L20'"#, "L20: b1N1L1b2c2N2L2b3c3N3L3\n"), // spec
		loop(#"for 1..3 { LEAVE { $s ~= "L$_"; last if $_ == 2 }; $s ~= "b$_"; LAST $s ~= "Z$_" }; show 'M1'"#, "M1: b1L1b2L2Z2\n"),
		loop(#"for 1..3 { FIRST { $s ~= 'F'; last }; $s ~= "b$_" }; show 'M20'"#, "M20: F\n"),
		loop(#"for 1..2 { ENTER $s ~= "E$_"; FIRST $s ~= 'F'; PRE { $s ~= "P$_"; True } }; show 'M14'"#, "M14: P1FE1P2E2\n"),
		loop(#"for 1..3 { my $v = FIRST 10 + $_; $s ~= "[$v]" }; show 'M15'"#, "M15: [11][11][11]\n"),
		loop(#"for 1..3 { my $v = ENTER $_ * 2; $s ~= "[$v]" }; show 'M16'"#, "M16: [2][4][6]\n"),
		loop(#"my ($a, $b, $c) = 0, 0, 0; sub { loop { FIRST $a++; LAST $b++; last if ++$c == 5 } }(); $s = "$a $b $c"; show 'M17'"#, "M17: 1 1 5\n"),
		loop(#"my ($a, $b, $c) = 0, 0, 0; sub { do loop { FIRST $a++; LAST $b++; last if ++$c == 5 } }(); $s = "$a $b $c"; show 'M18'"#, "M18: 1 1 5\n"),
		plain(#"my @a; for 1..2 { @a.push("b$_"); NEXT @a.push("N$_"); LEAVE @a.push("L$_"); KEEP @a.push("K$_"); POST { @a.push("P$_"); True }; $_ }; say @a"#, "[b1 N1 K1 L1 P1 b2 N2 K2 L2 P2]\n"), // spec
		plain(#"my $s = ''; for 1..2 { LAST $s ~= 'Z1'; LAST $s ~= 'Z2'; }; say $s"#, "Z2Z1\n"), // spec
		plain(#"my $s = ''; for 1..2 { NEXT $s ~= 'N1'; NEXT $s ~= 'N2'; }; say $s"#, "N2N1N2N1\n"),
		plain(#"my $s = ''; for 1..2 { FIRST $s ~= 'F1'; FIRST $s ~= 'F2'; }; say $s"#, "F1F2\n"),
		plain(#"my $s = ''; my $i = 0; while $i++ < 2 { LAST $s ~= 'Z1'; LAST $s ~= 'Z2'; }; say $s"#, "Z2Z1\n"), // spec
		plain(#"my $s = ''; for 1..3 { NEXT $s ~= "N$_"; LEAVE $s ~= "L$_"; last if $_ == 2 }; say $s"#, "N1L1L2\n"), // spec
		plain(#"my $s = ''; for 1..2 { NEXT $s ~= "N$_"; LEAVE $s ~= "L$_"; redo if $_ == 1 && !$++ }; say $s"#, "L1N1L1N2L2\n"), // spec
		plain(#"my $s = ''; sub f { for 1..2 { NEXT $s ~= "N$_"; LEAVE $s ~= "L$_" }; }; f(); say $s"#, "N1L1N2L2\n"), // spec
		plain(#"my $s = ''; for 1..2 { NEXT $s ~= "N$_"; { LEAVE $s ~= "Li$_" } ; LEAVE $s ~= "L$_" }; say $s"#, "Li1N1L1Li2N2L2\n"), // spec
		plain(#"for 1..3 { FIRST print "F$_ "; LAST print "L$_ "; }; say ''"#, "F1 L3 \n"),
		plain(#"my $i = 5; while $i < 2 { LAST print 'Z' }; say 'empty while'"#, "empty while\n"),
		plain(#"my $s = ''; for 1..2 { ENTER $s ~= 'e'; LEAVE $s ~= 'l' }; say $s"#, "elel\n"),
	]

	@Test("the phasers of a loop run on each kind of end of a turn in the order of the language", arguments: LoopPhaserOrderProgramTests.cases)
	func order(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	// The blocks of `map` and `grep` are loop bodies for `FIRST` only; `NEXT`
	// and `LAST` in them are not run yet.
	@Test("FIRST runs in the block of a map, NEXT and LAST do not run there yet")
	func mapBlock() throws {
		try expectPrinted(loop(#"my @r = (1..3).map({ NEXT $s ~= "N$_"; LAST $s ~= "Z$_"; FIRST $s ~= 'F'; $_ * 2 }); say @r.join(','); show 'M19'"#, "2,4,6\nM19: F\n"))
	}
}
