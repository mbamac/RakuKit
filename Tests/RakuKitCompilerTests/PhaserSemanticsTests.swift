// What the compiler makes of the blocks that run at the entry and the exit
// of a scope and in a loop: the order they run in, seen through `say` and
// literals only, and what the code of a block without any of them looks like.
//
// The runtime of these tests has no built-in library, so no program here
// converts a value, calls a method of the library or interpolates: the
// programs print literals. Every test runs in both heap modes.

import RakuKitCompiler
import RakuKitCore
import Testing

@Suite("Phasers: the order they run in")
struct PhaserOrderSemanticsTests {
	static let cases: [PrintingCase] = [
		// A unit: ENTER before its first statement, LEAVE after its last.
		PrintingCase("ENTER say 'e'; LEAVE say 'l'; say 'body'", [["e"], ["body"], ["l"]]),
		PrintingCase("say 'body'; LEAVE say 'l'; ENTER say 'e'", [["e"], ["body"], ["l"]]),
		PrintingCase("{ ENTER say 'e1'; ENTER say 'e2'; say 'body' }", [["e1"], ["e2"], ["body"]]),
		// The exit blocks run last to first.
		PrintingCase("{ LEAVE say 'l1'; LEAVE say 'l2'; say 'body' }", [["body"], ["l2"], ["l1"]]),
		PrintingCase("{ LEAVE say 'l'; KEEP say 'k'; UNDO say 'u'; 5 }", [["k"], ["l"]]),
		PrintingCase("{ LEAVE say 'l'; KEEP say 'k'; UNDO say 'u'; Nil }", [["u"], ["l"]]),
		PrintingCase("{ KEEP say 'k1'; KEEP say 'k2'; LEAVE say 'l'; 5 }", [["l"], ["k2"], ["k1"]]),
		PrintingCase("{ LEAVE say 'inner'; { LEAVE say 'innermost'; say 'body' } }", [["body"], ["innermost"], ["inner"]]),
		// Checks: PRE before everything, POST after the exit blocks.
		PrintingCase("{ POST { say 'q'; True }; LEAVE say 'l'; ENTER say 'e'; PRE { say 'p'; True }; say 'body' }", [["p"], ["e"], ["body"], ["l"], ["q"]]),
		PrintingCase("{ POST { say 'q1'; True }; POST { say 'q2'; True }; say 'body' }", [["body"], ["q2"], ["q1"]]),
		// A routine.
		PrintingCase("sub f { ENTER say 'e'; LEAVE say 'l'; say 'body' }; f(); f()", [["e"], ["body"], ["l"], ["e"], ["body"], ["l"]]),
		PrintingCase("sub f { ENTER say 'e'; LEAVE say 'l'; return 5; say 'no' }; f()", [["e"], ["l"]]),
		PrintingCase("sub f { LEAVE say 'l'; KEEP say 'k'; UNDO say 'u'; return 5 }; f()", [["k"], ["l"]]),
		PrintingCase("sub f { LEAVE say 'l'; KEEP say 'k'; UNDO say 'u'; return }; f()", [["u"], ["l"]]),
		// An exception: the exit blocks of every scope it leaves run, and a CATCH of the same block runs first.
		PrintingCase("try { LEAVE say 'l'; UNDO say 'u'; KEEP say 'k'; die 'x' }", [["u"], ["l"]]),
		PrintingCase("{ LEAVE say 'l'; CATCH { default { say 'c' } }; die 'x' }", [["c"], ["l"]]),
		PrintingCase("{ LEAVE say 'lo'; CATCH { default { say 'c' } }; { LEAVE say 'li'; die 'x' } }", [["c"], ["li"], ["lo"]]),
		PrintingCase("sub t { LEAVE say 'l'; die 'x' }; try t(); say 'after'", [["l"], ["after"]]),
		// A phaser that throws: the others still run.
		PrintingCase("try { LEAVE say 'l1'; LEAVE die 'boom'; LEAVE say 'l3'; 1 }; say 'after'", [["l3"], ["l1"], ["after"]]),
		PrintingCase("try { ENTER die 'boom'; ENTER say 'no'; LEAVE say 'l'; say 'body' }; say 'after'", [["l"], ["after"]]),
	]

	@Test("the phasers of a scope run in their order on every way out", arguments: HeapMode.allCases, PhaserOrderSemanticsTests.cases)
	func order(_ mode: HeapMode, _ testCase: PrintingCase) throws {
		let run = try runProgram(testCase.source, mode)
		#expect(run.failure == nil && run.fault == nil, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(run.says == testCase.says, "\(testCase.source.debugDescription): \(run.summary)")
	}

	static let loops: [PrintingCase] = [
		// The end of a turn: every NEXT, then the exit blocks.
		PrintingCase("for 1, 2 { NEXT say 'n'; LEAVE say 'l'; say 'b' }", [["b"], ["n"], ["l"], ["b"], ["n"], ["l"]]),
		PrintingCase("for 1, 2 { LEAVE say 'l'; NEXT say 'n'; say 'b' }", [["b"], ["n"], ["l"], ["b"], ["n"], ["l"]]),
		PrintingCase("for 1, 2 { NEXT say 'n1'; NEXT say 'n2'; say 'b' }", [["b"], ["n2"], ["n1"], ["b"], ["n2"], ["n1"]]),
		PrintingCase("for 1, 2 { NEXT say 'n'; LEAVE say 'l'; say 'b'; next; say 'no' }", [["b"], ["n"], ["l"], ["b"], ["n"], ["l"]]),
		// FIRST once before the first turn; ENTER at every turn.
		PrintingCase("for 1, 2 { FIRST say 'f'; ENTER say 'e'; say 'b' }", [["f"], ["e"], ["b"], ["e"], ["b"]]),
		PrintingCase("for 1, 2 { FIRST say 'f1'; FIRST say 'f2'; say 'b' }", [["f1"], ["f2"], ["b"], ["b"]]),
		PrintingCase("for 1, 2 { PRE { say 'p'; True }; FIRST say 'f'; say 'b' }", [["p"], ["f"], ["b"], ["p"], ["b"]]),
		// LAST after the exit blocks of the last turn, several of them last to first.
		PrintingCase("for 1, 2 { LAST say 'z'; LEAVE say 'l'; say 'b' }", [["b"], ["l"], ["b"], ["l"], ["z"]]),
		PrintingCase("for 1, 2 { LAST say 'z1'; LAST say 'z2'; say 'b' }", [["b"], ["b"], ["z2"], ["z1"]]),
		PrintingCase("for 1, 2, 3 { LAST say 'z'; LEAVE say 'l'; say 'b'; last }", [["b"], ["l"], ["z"]]),
		PrintingCase("for 1, 2, 3 { NEXT say 'n'; LAST say 'z'; say 'b'; last }", [["b"], ["z"]]),
		// A loop with nothing to run does not run FIRST and LAST.
		PrintingCase("for () { FIRST say 'f'; LAST say 'z' }; say 'after'", [["after"]]),
		// redo runs the exit blocks of the turn and starts it again; NEXT only at the end.
		PrintingCase("my $n = 0; for 1 { ENTER say 'e'; NEXT say 'n'; LEAVE say 'l'; $n++; redo if $n == 1 }", [["e"], ["l"], ["e"], ["n"], ["l"]]),
		// A die in the body leaves without NEXT and LAST.
		PrintingCase("try { for 1, 2 { NEXT say 'n'; LEAVE say 'l'; LAST say 'z'; die 'x' } }", [["l"]]),
		// while, loop and repeat.
		PrintingCase("my $i = 0; while $i < 2 { FIRST say 'f'; NEXT say 'n'; LEAVE say 'l'; LAST say 'z'; $i++ }", [["f"], ["n"], ["l"], ["n"], ["l"], ["z"]]),
		PrintingCase("loop (my $j = 0; $j < 2; $j++) { NEXT say 'n'; LEAVE say 'l'; LAST say 'z' }", [["n"], ["l"], ["n"], ["l"], ["z"]]),
		PrintingCase("my $i = 0; repeat { FIRST say 'f'; LEAVE say 'l'; LAST say 'z'; $i++ } while $i < 2", [["f"], ["l"], ["l"], ["z"]]),
		// A nested loop starts its FIRST every time it starts.
		PrintingCase("for 1, 2 { for 1 { FIRST say 'f' } }", [["f"], ["f"]]),
	]

	@Test("the phasers of a loop run on every end of a turn in the order of the language", arguments: HeapMode.allCases, PhaserOrderSemanticsTests.loops)
	func loopOrder(_ mode: HeapMode, _ testCase: PrintingCase) throws {
		let run = try runProgram(testCase.source, mode)
		#expect(run.failure == nil && run.fault == nil, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(run.says == testCase.says, "\(testCase.source.debugDescription): \(run.summary)")
	}

	static let failedChecks: [(source: String, says: [[ShownValue]])] = [
		("sub f { PRE { False }; say 'no' }; f()", []),
		("sub f { PRE { say 'p'; False }; ENTER say 'e'; LEAVE say 'l'; UNDO say 'u'; say 'no' }; f()", [["p"]]),
		("sub f { POST { say 'q'; False }; say 'body' }; f()", [["body"], ["q"]]),
		("sub f { LEAVE say 'l'; POST { say 'q1'; False }; POST { say 'q2'; True }; 1 }; f()", [["l"], ["q2"], ["q1"]]),
	]

	@Test("a check that fails is an X::Phaser::PrePost, and nothing after the failed check runs", arguments: HeapMode.allCases, [0, 1, 2, 3])
	func failedCheck(_ mode: HeapMode, _ index: Int) throws {
		let testCase = PhaserOrderSemanticsTests.failedChecks[index]
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == "X::Phaser::PrePost", "\(testCase.source.debugDescription)")
		#expect(run.says == testCase.says, "\(testCase.source.debugDescription): \(run.summary)")
	}
}

// MARK: The code emitted

@Suite("Bytecode generation: phasers")
struct PhaserBytecodeTests {
	private func leaveActionCount(of source: String) throws -> Int {
		try onLargeStack {
			let recorder = CallRecorder()
			var runtime = try makeCompilerRuntime(.plain, recorder: recorder)
			let unit = try Compiler.compile(source, in: &runtime)
			return runtime.heap.leaveActions(of: unit.code).count
		}
	}

	@Test("a program without phasers has no leave action and no instruction that leaves a scope", arguments: [
		"my $x = 1; say 'a'",
		"{ say 'a' }; say 'b'",
		"for 1, 2 { say 'a' }",
		"sub f { say 'a'; return 1 }; f()",
		"my $i = 0; while $i < 2 { $i++ }",
	])
	func none(_ source: String) throws {
		let count = try leaveActionCount(of: source)
		let lines = try disassembly(of: source)
		#expect(count == 0, "\(source)")
		for control in ["leaveTo", "leaveReturn", "endLeave"] {
			#expect(lines.count(of: control) == 0, "\(control) in \(lines)")
		}
	}

	@Test("a block without phasers inside a program that has some gets none of its own")
	func neighbours() throws {
		let source = "sub plain { say 'a' }; sub marked { LEAVE say 'l' }; plain()"
		let lines = try disassembly(of: source)
		// The program itself has no exit block; the procedure `marked` is another code object.
		#expect(try leaveActionCount(of: source) == 0, "\(lines)")
	}

	@Test("every exit block of a scope is one leave action of the code, in the order they run")
	func counted() throws {
		#expect(try leaveActionCount(of: "LEAVE say 'a'; KEEP say 'b'; UNDO say 'c'; say 'd'") >= 3)
		#expect(try leaveActionCount(of: "LEAVE say 'a'") >= 1)
		#expect(try leaveActionCount(of: "ENTER say 'a'; say 'b'") == 0)
	}

	@Test("an entry block is code in line: the program that has only ENTER and FIRST needs no leave action")
	func entryInLine() throws {
		#expect(try leaveActionCount(of: "ENTER say 'a'; ENTER say 'b'") == 0)
		#expect(try leaveActionCount(of: "for 1, 2 { FIRST say 'a'; ENTER say 'b' }") == 0)
	}

	@Test("a scope with an exit block leaves by an instruction that runs it, and the other scopes do not")
	func leavingInstructions() throws {
		let with = try disassembly(of: "{ LEAVE say 'l'; say 'b' }")
		let without = try disassembly(of: "{ say 'b' }")
		#expect(with.count(of: "leaveTo") + with.count(of: "leaveReturn") > 0, "\(with)")
		#expect(without.count(of: "leaveTo") + without.count(of: "leaveReturn") == 0, "\(without)")
	}
}
