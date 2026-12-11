// Tests of what compiled handlers (`CATCH`, `CONTROL`), `when`, `next`, `last`
// and `redo`, labels, and the phasers `BEGIN` and `INIT` do, and of the code
// the generator emits for them. This target has no library, so the programs
// use what the core gives: arithmetic, comparisons, `die`, `say` of a stand-in.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/` (`catch`, `loopcontrol`, `phasers`), and
// each row below is one of them or a variation. Every loop ends.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

// MARK: Loop control

@Suite("Compiled programs: next, last and redo")
struct LoopControlSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my $i = 0; my $s = 0; while $i < 5 { $i++; next if $i == 3; $s += $i }; $s", 12),
		ValueCase("my $i = 0; my $s = 0; until $i > 5 { $i++; next if $i == 2; $s += $i }; $s", 19),
		ValueCase("my $s = 0; for 1, 2, 3, 4 { last if $_ == 3; $s += $_ }; $s", 3),
		ValueCase("my $s = 0; for 1, 2, 3, 4 { next if $_ == 2; $s += $_ }; $s", 8),
		ValueCase("my $i = 0; repeat { $i++; last if $i == 3 } while $i < 10; $i", 3),
		ValueCase("my $i = 0; repeat { $i++; next if $i == 2 } while $i < 4; $i", 4),
		ValueCase("my $i = 0; while True { $i++; last if $i > 3 }; $i", 4),
		// redo runs the body again for the same element, without testing again.
		ValueCase("my $n = 0; for 1, 2 { $n++; redo if $n == 1 }; $n", 3),
		ValueCase("my $s = ''; my $n = 0; for 1, 2 { $n++; redo if $n == 1; $s ~= \"$_:$n \" }; $s", "1:2 2:3 "),
		// In a nested loop the nearest one is meant.
		ValueCase("my $c = 0; for 1, 2 { for 1, 2 { $c++; last } }; $c", 2),
		ValueCase("my $i = 0; my $c = 0; while $i < 3 { $i++; for 1, 2 { next }; $c++ }; $c", 3),
		// A block and an if are not loops.
		ValueCase("my $c = 0; for 1, 2, 3 { { next if $_ == 2 }; $c++ }; $c", 2),
		ValueCase("my $c = 0; for 1, 2, 3 { if $_ == 2 { next }; $c++ }; $c", 2),
		// try does not take a loop control.
		ValueCase("my $c = 0; for 1, 2, 3 { try { next }; $c++ }; $c", 0),
		ValueCase("my $c = 0; for 1, 2, 3 { try { next if $_ == 2 }; $c++ }; $c", 2),
		// The control reaches the loop through calls.
		ValueCase("my $c = 0; sub f { last }; for 1, 2, 3 { $c++; f() }; $c", 1),
		ValueCase("my $c = 0; sub f { next }; for 1, 2, 3 { f(); $c++ }; $c", 0),
		ValueCase("my $c = 0; my $b = { next }; for 1, 2 { $b(); $c++ }; $c", 0),
		ValueCase("my $c = 0; my $b = { last }; for 1, 2 { $c++; $b() }; $c", 1),
		// For with several parameters.
		ValueCase("my $s = 0; for 1, 2, 3, 4 -> $a, $b { $s += $a * 10 + $b; last }; $s", 12),
	]

	@Test("next, last and redo act on the nearest loop, also from a call", arguments: HeapMode.allCases, LoopControlSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let labelled: [ValueCase] = [
		ValueCase("my $c = 0; OUT: for 1, 2, 3 { for 4, 5 { $c++; next OUT } }; $c", 3),
		ValueCase("my $c = 0; OUT: for 1, 2, 3 { for 4, 5 { $c++; last OUT } }; $c", 1),
		ValueCase("my $c = 0; OUT: for 1, 2 { for 3, 4 { $c++; last OUT if $_ == 4 }; $c += 10 }; $c", 2),
		ValueCase("my $i = 0; my $c = 0; LOOP: while $i < 4 { $i++; for 1, 2 { next LOOP if $i < 3 }; $c++ }; $c", 2),
		ValueCase("my $c = 0; A: B: for 1, 2, 3 { $c++; last B if $_ == 2 }; $c", 2),
		// The inner label hides the outer one of the same name.
		ValueCase("my $c = 0; OUT: for 1, 2 { OUT: for 3, 4 { last OUT }; $c++ }; $c", 2),
		// A repeat loop with a label: next goes to its condition, last ends it.
		ValueCase("my $i = 0; L: repeat { $i++; for 1, 2 { next L } } while $i < 3; $i", 3),
		ValueCase("my $i = 0; L: repeat { $i++; for 1, 2 { last L } } while $i < 3; $i", 1),
		ValueCase("my $i = 0; L: repeat { $i++; for 1, 2 { next L } } until $i >= 2; $i", 2),
		// Arrow blocks reach the loop too.
		ValueCase("my $c = 0; my $b = -> { next }; for 1, 2, 3 { $b() if $_ == 2; $c++ }; $c", 2),
		ValueCase("my $c = 0; my $b = -> { last }; for 1, 2, 3 { $b() if $_ == 2; $c++ }; $c", 1),
		// The label is an object: a closure from one turn works in the next.
		ValueCase("my $c = 0; my $b; OUT: for 1, 2, 3 { $b = { last OUT }; $c++; $b() if $_ == 2 }; $c", 2),
		ValueCase("my $c = 0; OUT: for 1, 2 { my $b = { last OUT }; for 3, 4 { $b(); $c++ } }; $c", 0),
		ValueCase("my $c = 0; OUT: for 1, 2 { my $b = { next OUT }; for 3, 4 { $c++; $b() } }; $c", 2),
	]

	@Test("a label names its loop, and the jump may come from a call", arguments: HeapMode.allCases, LoopControlSemanticsTests.labelled)
	func labels(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let outside: [(String, String)] = [
		("next", "next without loop construct"),
		("last", "last without loop construct"),
		("redo", "redo without loop construct"),
		("OUT: for 1 { }; sub f { next OUT }; f()", "labeled next without loop construct"),
		("OUT: for 1 { }; my $b = { last OUT }; $b()", "labeled last without loop construct"),
		("FOO: { last FOO }", "labeled last without loop construct"),
		("my $b = { next }; $b()", "next without loop construct"),
	]

	@Test("a control outside of a loop is an error of the running program", arguments: HeapMode.allCases, LoopControlSemanticsTests.outside)
	func outsideOfALoop(_ mode: HeapMode, _ testCase: (String, String)) throws {
		let (source, message) = testCase
		let run = try runProgram(source, mode)
		let fault = try #require(run.fault, "\(source.debugDescription): \(run.summary)")
		#expect(fault.typeName == "X::ControlFlow", "\(source.debugDescription)")
		#expect(fault.message == message, "\(source.debugDescription)")
	}

	@Test("work before the control is done, and the program stops at it", arguments: HeapMode.allCases)
	func outsideOfALoopAfterWork(_ mode: HeapMode) throws {
		let run = try runProgram("say 'a'; last; say 'b'", mode)
		#expect(run.says == [["a"]])
		#expect(run.fault?.typeName == "X::ControlFlow")
	}

	@Test("try takes the error a control outside of a loop becomes", arguments: HeapMode.allCases)
	func tryTakesTheError(_ mode: HeapMode) throws {
		try expectValue(ValueCase("my $c = 0; try { last }; $c++; $c", 1), mode)
		try expectValue(ValueCase("my $c = 0; { next; CATCH { default { $c = 5 } } }; $c", 5), mode)
	}

	@Test("two labels of one name in a scope are a redeclaration", arguments: HeapMode.allCases)
	func redeclaredLabel(_ mode: HeapMode) throws {
		let run = try runProgram("A: for 1 { }; A: for 1 { }", mode)
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Redeclaration")
		#expect(failure.primary.message == "Redeclaration of symbol 'A'.")
	}
}

// MARK: CATCH, CONTROL, when

@Suite("Compiled programs: handlers and when")
struct HandlerSemanticsTests {
	static let values: [ValueCase] = [
		// The block takes the exception; the rest of the scope does not run.
		ValueCase("my $r = 0; { die 'x'; $r = 1; CATCH { default { $r = 2 } } }; $r", 2),
		ValueCase("my $r = 0; for 1, 2, 3 { die 'x'; CATCH { default { $r++ } } }; $r", 3),
		ValueCase("my $r = 0; sub f { die 'x'; CATCH { default { $r = 4 } } }; f(); $r", 4),
		ValueCase("my $r = 0; sub f { die 'x' }; { f(); CATCH { default { $r = 5 } } }; $r", 5),
		ValueCase("my $r = 0; try { die 'x'; CATCH { default { $r = 6 } } }; $r", 6),
		// The value of a handled scope is Nil, unless the block returns.
		ValueCase("sub f { die 'x'; CATCH { default { 7 } } }; f()", .nilValue),
		ValueCase("sub f { die 'x'; CATCH { default { return 7 } } }; f()", 7),
		ValueCase("my $f = { die 'x'; CATCH { default { 7 } } }; $f()", .nilValue),
		// `when` needs ACCEPTS from the library: its programs are in RakuKitTests.
		// Exceptions in the block: the handlers of its own scope are passed over.
		ValueCase("my $r = 0; try { { die 'x'; CATCH { default { die 'y' } } }; CATCH { default { $r = 3 } } }; $r", 3),
		ValueCase("my $r = 0; { { die 'x'; CATCH { default { .rethrow } } }; CATCH { default { $r = 4 } } }; $r", 4),
		ValueCase("my $r = 0; { { die 'x'; CATCH { default { die $_ } } }; CATCH { default { $r = 5 } } }; $r", 5),
		// A handler takes no return, and a return goes through try.
		ValueCase("my $ok = 1; sub bar { CATCH { default { $ok = 0 } }; return 1 }; bar(); $ok", 1),
		ValueCase("sub f { try { return 5 }; 6 }; f()", 5),
		ValueCase("sub f { my $c = { return 5 }; try { $c() }; 6 }; f()", 5),
		ValueCase("sub f { my $c = -> $x { return $x }; try { $c(8) }; 6 }; f()", 8),
		// .resume continues after the throw.
		ValueCase("my $r = 0; { die 'x'; $r = 7; CATCH { default { .resume } } }; $r", 7),
		ValueCase("my $r = 1; for 1, 2, 3, 4 { $r *= 2; die; CATCH { default { .resume } } }; $r", 16),
	]

	@Test("a handler takes what its scope throws", arguments: HeapMode.allCases, HandlerSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("two handlers of one kind in a scope are an error of the syntax", arguments: HeapMode.allCases)
	func twoHandlers(_ mode: HeapMode) throws {
		let run = try runProgram("{ CATCH { default { } }; CATCH { default { } } }", mode)
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Phaser::Multiple")
	}
}

// MARK: BEGIN, INIT and END

@Suite("Compiled programs: BEGIN, INIT and END")
struct PhaserSemanticsTests {
	static let printing: [PrintingCase] = [
		PrintingCase("say 0; BEGIN say 1", [[1], [0]]),
		PrintingCase("BEGIN { say 'b' }; say 'm'", [["b"], ["m"]]),
		PrintingCase("say 0; INIT say 1", [[1], [0]]),
		PrintingCase("say 'main'; INIT { say 'i' }; BEGIN { say 'b' }", [["b"], ["i"], ["main"]]),
		PrintingCase("BEGIN { say 'a' }; BEGIN { say 'b' }; say 'c'", [["a"], ["b"], ["c"]]),
		PrintingCase("INIT { say 'i1' }; INIT { say 'i2' }; say 'm'", [["i1"], ["i2"], ["m"]]),
		// Once, wherever they stand.
		PrintingCase("sub f { BEGIN say 'b' }; f(); f()", [["b"]]),
		PrintingCase("for 1, 2 { BEGIN say 'b' }", [["b"]]),
		PrintingCase("for 1, 2 { INIT { say 'i' }; say $_ }", [["i"], [1], [2]]),
		PrintingCase("sub f { INIT say 'i' }; f(); f(); say 'm'", [["i"], ["m"]]),
		// A value taken at compile time.
		PrintingCase("my $x = BEGIN 5; say $x", [[5]]),
		PrintingCase("say BEGIN 5", [[5]]),
		PrintingCase("sub f { say BEGIN 5 }; f(); f()", [[5], [5]]),
		PrintingCase("my $v = INIT 5; say $v", [[5]]),
		// Variables: a write in BEGIN survives only when the declaration has no initializer.
		PrintingCase("my $x; BEGIN { $x = 7 }; say $x", [[7]]),
		PrintingCase("my $x = 5; BEGIN { $x = 7 }; say $x", [[5]]),
		PrintingCase("my $c = 0; BEGIN { $c++ }; say $c", [[0]]),
		PrintingCase("my $c; INIT { $c = 5 }; say $c", [[5]]),
		PrintingCase("my $c = 1; INIT { $c = 5 }; say $c", [[1]]),
		PrintingCase("my $x = 5; BEGIN { say $x.WHAT }", [[.type("Any")]]),
	]

	@Test("BEGIN runs before the program, INIT right before it, in the order of the text", arguments: HeapMode.allCases, PhaserSemanticsTests.printing)
	func printed(_ mode: HeapMode, _ testCase: PrintingCase) throws {
		let run = try runProgram(testCase.source, mode)
		#expect(run.failure == nil && run.fault == nil, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(run.says == testCase.says, "\(testCase.source.debugDescription): \(run.summary)")
	}

	@Test("the three phasers run in their order, and END in reverse", arguments: HeapMode.allCases)
	func allThree(_ mode: HeapMode) throws {
		let source = "BEGIN say 'b1'; BEGIN say 'b2'; INIT say 'i1'; INIT say 'i2'; say 'main'; END { say 'e1' }; END { say 'e2' }"
		let result = try runEnding([source], mode)
		#expect(result.run.says == [["b1"], ["b2"], ["i1"], ["i2"], ["main"], ["e2"], ["e1"]], "\(result.run.summary)")
	}

	@Test("an exception in BEGIN is an error of compiling, and the program does not run", arguments: HeapMode.allCases)
	func failedBegin(_ mode: HeapMode) throws {
		let run = try runProgram("say 'a'; BEGIN { die 'x' }; say 'b'", mode)
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Comp::BeginTime")
		#expect(run.says.isEmpty)
	}

	@Test("the BEGIN before an error of the syntax has run", arguments: HeapMode.allCases)
	func beginBeforeSyntaxError(_ mode: HeapMode) throws {
		let run = try runProgram("BEGIN say 'b'; )", mode)
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Syntax::Confused")
		#expect(run.says == [["b"]])
	}

	@Test("an exception in INIT is an error of the program, and no END block runs", arguments: HeapMode.allCases)
	func failedInit(_ mode: HeapMode) throws {
		let result = try runEnding(["END { say 'end' }; INIT { die 'boom' }; say 'main'"], mode)
		let fault = try #require(result.run.fault, "\(result.run.summary)")
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "boom")
		#expect(result.run.says.isEmpty)
	}

	@Test("an exception in the program does not stop the END blocks", arguments: HeapMode.allCases)
	func failedProgram(_ mode: HeapMode) throws {
		let result = try runEnding(["say 'main'; die 'x'; END { say 'end' }"], mode)
		#expect(result.run.says == [["main"], ["end"]], "\(result.run.summary)")
		#expect(result.run.fault?.typeName == "X::AdHoc")
	}

	@Test("exit in BEGIN ends the program with its status", arguments: HeapMode.allCases)
	func exitInBegin(_ mode: HeapMode) throws {
		let result = try runEnding(["say 'no'; BEGIN { exit 3 }"], mode)
		#expect(result.status == 3, "\(result.run.summary)")
		#expect(result.run.says.isEmpty)
	}

	@Test("a BEGIN in a block that is entered over and over compiles and runs without error", arguments: HeapMode.allCases)
	func beginInALoop(_ mode: HeapMode) throws {
		let run = try runProgram("my $s = 0; for 1, 2, 3 { my $v; BEGIN { $v = 4 }; $s += $v }; $s", mode)
		#expect(run.fault == nil && run.failure == nil, "\(run.summary)")
	}

	static let values: [ValueCase] = [
		ValueCase("my $x = BEGIN 5; $x", 5),
		ValueCase("my $x; BEGIN { $x = 7 }; $x", 7),
		ValueCase("my $v = INIT 5; $v", 5),
		ValueCase("my $c; INIT { $c = 5 }; sub f { $c }; f()", 5),
	]

	@Test("the value a phaser gave is the value of the term, with collection on every allocation too", arguments: HeapMode.allCases, PhaserSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

// MARK: The code emitted

@Suite("Bytecode generation: control")
struct ControlBytecodeTests {
	private func handlers(of source: String) throws -> [HandlerInfo] {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(.plain, recorder: recorder)
		let unit = try Compiler.compile(source, in: &runtime)
		return runtime.heap.handlers(of: unit.code)
	}

	@Test("a loop that does not use any control has the plain instructions: no call, no control instruction", arguments: [
		"my $i = 0; while $i < 3 { $i++ }",
		"my $i = 0; repeat { $i++ } while $i < 3",
		"my @a; my $s = 0; for @a { $s += $_ }",
	])
	func plainLoop(_ source: String) throws {
		let lines = try disassembly(of: source)
		// A `for` asks for its source and its count once, before the loop, and
		// for the count once more on its way out.
		let expectedCalls = source.contains("for ") ? 3 : 0
		// The call that stands behind the test of definedness of an assignment
		// operator (`undefined-operand`) is not run for a defined target.
		let calls = lines.lines(of: "callNative").filter { !$0.hasSuffix(", undefined-operand") }
		#expect(calls.count == expectedCalls, "\(lines)")
		for control in ["endHandler", "leaveTo", "leaveReturn"] {
			#expect(lines.count(of: control) == 0, "\(control) in \(lines)")
		}
	}

	@Test("a last in the body of its own loop is a plain jump", arguments: [
		"my $i = 0; while $i < 9 { $i++; last if $i == 3 }",
		"my $i = 0; while $i < 9 { $i++; next if $i == 3 }",
		"my @a; my $n = 0; for @a { $n++; redo if $n == 1 }",
		"my @a; OUT: for @a { for @a { last OUT } }",
	])
	func jumpInTheSameFrame(_ source: String) throws {
		let lines = try disassembly(of: source)
		// Only the two calls each `for` makes before its loop and the one it
		// makes on its way out to read the count again; the control is a jump.
		let loops = source.components(separatedBy: "for ").count - 1
		#expect(lines.count(of: "callNative") == 3 * loops, "\(lines)")
	}

	@Test("a loop has a handler for each of next, last and redo, and nothing else", arguments: [
		"my $i = 0; while $i < 3 { $i++ }",
		"my @a; for @a { }",
		"my $i = 0; repeat { $i++ } while $i < 3",
	])
	func loopHandlers(_ source: String) throws {
		let table = try handlers(of: source)
		let loopEntries = table.filter { $0.action == .unwindAndJump }
		#expect(loopEntries.count == 3, "\(table)")
		#expect(Set(loopEntries.map(\.categories.rawValue)) == [ExceptionCategories.next.rawValue, ExceptionCategories.last.rawValue, ExceptionCategories.redo.rawValue])
		#expect(table.count == 3)
	}

	@Test("the handler of a labelled loop carries the label")
	func labelledLoopHandlers() throws {
		let labelled = try handlers(of: "my @a; OUT: for @a { }")
		#expect(labelled.count == 3)
		#expect(labelled.allSatisfy { $0.label != HandlerInfo.noLabel })
		let plain = try handlers(of: "my @a; for @a { }")
		#expect(plain.allSatisfy { $0.label == HandlerInfo.noLabel })
	}

	@Test("a scope with CATCH gets one handler that calls a block, with a group of its own; the inner one comes first")
	func catchHandlers() throws {
		let table = try handlers(of: "{ { die 'x'; CATCH { default { } } }; CATCH { default { } } }")
		let invoking = table.filter { $0.action == .invoke }
		#expect(invoking.count == 2, "\(table)")
		#expect(invoking.allSatisfy { $0.group != 0 })
		#expect(Set(invoking.map(\.group)).count == 2)
		#expect(invoking.allSatisfy { $0.categories == .catch })
		// The inner scope is the narrower range, and it is tried first.
		let ranges = invoking.map { $0.end - $0.start }
		#expect(ranges[0] < ranges[1], "\(invoking)")
	}

	@Test("CATCH and CONTROL of one scope share a group")
	func sharedGroup() throws {
		let table = try handlers(of: "{ die 'x'; CATCH { default { } }; CONTROL { default { } } }")
		let invoking = table.filter { $0.action == .invoke }
		#expect(invoking.count == 2, "\(table)")
		#expect(Set(invoking.map(\.group)).count == 1)
		#expect(invoking.allSatisfy { $0.group != 0 })
		#expect(Set(invoking.map(\.categories.rawValue)) == [ExceptionCategories.catch.rawValue, ExceptionCategories.control.rawValue])
	}

	@Test("a try with CATCH does not take everything itself")
	func tryWithCatch() throws {
		let plain = try handlers(of: "try { die 'x' }")
		#expect(plain.filter { $0.action == .unwindAndStore }.count == 1)
		let withCatch = try handlers(of: "try { die 'x'; CATCH { default { } } }")
		#expect(withCatch.filter { $0.action == .unwindAndStore }.isEmpty, "\(withCatch)")
		#expect(withCatch.filter { $0.action == .invoke }.count == 1)
	}

	@Test("a unit without INIT has no jumps to a section of its own, a unit with INIT has them")
	func initSection() throws {
		let without = try disassembly(of: "my $x = 1; $x + 1")
		#expect(without.count(of: "jump") == 0, "\(without)")
		let with = try disassembly(of: "my $x = 1; INIT { say 2 }; $x + 1")
		#expect(with.count(of: "jump") >= 1, "\(with)")
	}

	@Test("the listing of a literal does not change: nothing of the new constructs is in a plain unit")
	func plainUnitIsUnchanged() throws {
		let lines = try disassembly(of: "5")
		#expect(lines == ["loadNil r0", "loadInt r0, 5", "decont r0, r0", "ret r0"])
		#expect(try handlers(of: "5").isEmpty)
	}
}
