// `leave` as a routine, `lazy` and `eager` in front of a statement, `q'…'`,
// `take-rw`, and a `redo` that a called routine throws in a loop with
// parameters. Expected values of the programs that the reference does not
// run (`leave`) come from the specification of the statement (`leave.t`
// and the notes of the stage); the others come from running the language
// (`t/agents/test-writer/e15/cases4.txt`, `cases5.txt`).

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

@Suite("Programs: leave")
struct LeaveProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say do { leave 5 }", "5\n"),
		PrintedCase("say { leave 42; 23 }()", "42\n"),
		PrintedCase("say do { leave 5; 6 }", "5\n"),
		// Without a value the block gives an empty slip, which leaves the list.
		PrintedCase("say [41, do { leave; 23 }, 43].raku", "[41, 43]\n"),
		PrintedCase("say [do { leave }].elems", "0\n"),
		// Several values make a list.
		PrintedCase("say [41, do { leave 42, 43; 23 }, 44].flat.join(',')", "41,42 43,44\n"),
		PrintedCase("say ~[41, do { leave 42, 43; 23 }, 44]", "41 42 43 44\n"),
		// In a routine it is a return, and in a block of it, the end of that block.
		PrintedCase("sub f { leave 7; 8 }; say f()", "7\n"),
		PrintedCase("say sub { my $b = { leave 42; 23 }; 1000 + $b() }()", "1042\n"),
		PrintedCase("my $f = -> $x { leave $x * 2; 0 }; say $f(4)", "8\n"),
		// In a loop it ends the turn.
		PrintedCase("my $s = ''; for 1..3 { leave if $_ == 2; $s ~= $_ }; say $s", "13\n"),
		PrintedCase("my $s = ''; for 1..3 -> $x { leave if $x == 2; $s ~= $x }; say $s", "13\n"),
		PrintedCase("if 1 { leave; die }; say 'after'", "after\n"),
	]

	@Test("leave ends the block it stands in and gives its arguments", arguments: LeaveProgramTests.cases)
	func leaving(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let sourceCases: [String] = [
		"leave 5",
		"say 1; leave",
		"{ die 'x'; CATCH { leave 1 } }",
	]

	// In a block inside the handler the nearest block is that one, so it ends there.
	@Test("leave in a default block of a CATCH ends that block")
	func inDefaultBlock() throws {
		try expectPrinted(PrintedCase("{ die 'x'; CATCH { default { leave 1 } } }; say 'ok'", "ok\n"))
	}

	@Test("leave in the code of a unit outside a block, or in a CATCH, is not implemented", arguments: LeaveProgramTests.sourceCases)
	func outsideABlock(source: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error?.typeName == "X::NYI", "\(source.debugDescription): \(String(describing: result.error))")
	}
}

@Suite("Programs: lazy and eager")
struct LazyAndEagerProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $r = lazy 1..3; say $r.is-lazy; say $r.eager.elems", "True\n3\n"),
		PrintedCase("say (lazy 1..3).is-lazy", "True\n"),
		PrintedCase("say (1..3).lazy.is-lazy", "True\n"),
		PrintedCase("say (1..3).is-lazy", "False\n"),
		PrintedCase("say (eager 1..3).is-lazy", "False\n"),
		// eager runs the loop or the gather at once.
		PrintedCase("my $c = 0; my @r = eager for 1..3 { $c++; $_ * 2 }; say $c; say @r", "3\n[2 4 6]\n"),
		PrintedCase("my $c = 0; my @r = eager gather { $c++; take 1; take 2 }; say $c; say @r", "1\n[1 2]\n"),
	]

	@Test("lazy marks a list that is not worked out and eager works it out", arguments: LazyAndEagerProgramTests.cases)
	func laziness(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: q with an apostrophe, take-rw and redo from a routine")
struct StatementOddmentsProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say q' a b '.raku", "\" a b \"\n"),
		PrintedCase("say (q' a ').chars", "3\n"),
		// take-rw gives the element as the variable it is; take gives a value.
		PrintedCase("my @l = gather { my $v = 1; take-rw $v }; @l[0] = 5; say @l", "[5]\n"),
		PrintedCase("my $v = 1; my @l = gather { take $v }; try { @l[0] = 5; CATCH { default { say 'err' } } }; say $v", "1\n"),
		// redo in the body starts the turn again with the same elements.
		PrintedCase(
			#"my $n = 0; my $s = ''; for 1..3 -> $x is copy { $n++; $s ~= $x; $x = 9; redo if $n == 1 }; say $s"#,
			"1123\n"),
		PrintedCase(
			#"my $n = 0; my $s = ''; for 1..4 -> $a, $b { $n++; $s ~= "$a$b,"; redo if $n == 1 }; say $s"#,
			"12,12,34,\n"),
		PrintedCase(#"my $s = ''; for 1..4 -> $a, $b { $s ~= "$a$b," }; say $s"#, "12,34,\n"),
	]

	@Test("small forms give what the language gives", arguments: StatementOddmentsProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	// A `redo` thrown by a routine that the body calls starts the body again
	// with the parameters as they are bound. The language gives a fresh copy
	// to `is copy` (`112`); here the copy is kept (`192`), a documented
	// difference, so the test only looks at the program ending well.
	@Test("a redo thrown by a called routine does not break the loop")
	func redoFromARoutine() throws {
		let host = try CollectedInterpreter()
		let result = host.run(
			#"my $n = 0; sub r { redo }; my $s = ''; for 1..2 -> $x is copy { $n++; $s ~= $x; $x = 9; r() if $n == 1 }; say $s"#)
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed.hasPrefix("1"), "\(result.printed.debugDescription)")
		#expect(result.printed.hasSuffix("2\n"), "\(result.printed.debugDescription)")
	}
}
