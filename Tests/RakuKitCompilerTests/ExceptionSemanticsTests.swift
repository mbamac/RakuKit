// What compiled `try`, `die`, `$!` and `END` do: the value of `try`, the
// state of `$!` after a success and after a failure, `die` with and without
// arguments, nested `try`, an error from inside a procedure, the class and
// message of the errors of the language, and the `END` blocks that are
// queued when the program compiles and run when it ends. Every test that
// does not depend on the heap runs in both heap modes.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/exceptions.programs`, and each row below
// is one of their programs or a variation of one.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

/// Collects what the runtime writes to the standard error. A class, because
/// the handler closure outlives the call that installs it.
final class ErrorTextSink: @unchecked Sendable {
	var text = ""
}

/// Compiles and runs one unit, then runs the `END` blocks, the way a host
/// runs a program; returns the run and what went to the standard error.
func runProgramWithEndBlocks(_ source: String, _ mode: HeapMode = .plain) throws -> (run: ProgramRun, errorText: String) {
	try onLargeStack {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(mode, recorder: recorder)
		let sink = ErrorTextSink()
		runtime.outputHandler = { channel, text in
			if channel == .standardError {
				sink.text += text
			}
		}
		let outcome = runUnit(source, &runtime)
		runtime.runEndPhasers()
		let run = ProgramRun(outcomes: [outcome], says: recorder.says, probes: recorder.probes)
		return (run, sink.text)
	}
}

@Suite("Compiled programs: try and $!")
struct TrySemanticsTests {
	static let values: [ValueCase] = [
		// The value of try
		ValueCase("try { 42 }", 42),
		ValueCase("try 42", 42),
		ValueCase("try 1 + 1", 2),
		ValueCase("try { die 'x' }", .nilValue),
		ValueCase("try die 'x'", .nilValue),
		ValueCase("my $r = try { 40 + 2 }; $r", 42),
		ValueCase("my $r = try { die 'x'; 5 }; $r", .type("Any")),
		ValueCase("my $r = try die 'x'; $r", .type("Any")),
		ValueCase("my $x = 0; try { $x = 1; die 'x'; $x = 2 }; $x", 1),
		// $! after a failure
		ValueCase("try { die 'x' }; $!.message", "x"),
		ValueCase("try { die }; $!.message", "Died"),
		ValueCase("try { die 42 }; $!.message", "42"),
		ValueCase("try { die 42 }; $!.payload", 42),
		ValueCase("try { die 'a', 'b' }; $!.message", "ab"),
		ValueCase("try { die 'Here is ', 3 }; $!.message", "Here is 3"),
		ValueCase("try { die '' }; $!.message", ""),
		ValueCase("try { die 'x' }; ?$!", true),
		ValueCase("try { die 'x' }; $!.Str", "x"),
		ValueCase("try { die \"foo\\n\" }; $!.message", "foo\n"),
		// $! after a success, and before any try
		ValueCase("try { 5 }; $!", .nilValue),
		ValueCase("try { 5 }; ?$!", false),
		ValueCase("try { 5 }; !$!", true),
		ValueCase("$!", .nilValue),
		ValueCase("!$!", true),
		ValueCase("try { die 'x' }; try { 5 }; $!", .nilValue),
		ValueCase("try { die 'a' }; try { 1 }; ?$!", false),
		// Later failures replace earlier ones
		ValueCase("try { die 'x' }; try { die 'y' }; $!.message", "y"),
		// die without arguments throws the current $! again
		ValueCase("try { die 'first' }; try { die }; $!.message", "first"),
		ValueCase("my $e; try { die 'x' }; $e = $!; try { die $e }; $!.message", "x"),
		// Nested try
		ValueCase("try { try { die 'inner' }; die 'outer' }; $!.message", "outer"),
		ValueCase("try { try { die 'inner' }; 5 }; ?$!", false),
		ValueCase("try { try { die 'inner' }; 5 }; $!", .nilValue),
		ValueCase("my $m = ''; try { try { die 'inner' }; $m = $!.message; die 'outer' }; $m ~ '/' ~ $!.message", "inner/outer"),
		ValueCase("my $n = 0; try { try { die 'a' }; $n = $n + 1; try { die 'b' }; $n = $n + 1 }; $n", 2),
		// An error from inside a procedure
		ValueCase("sub f { die 'in f' }; try { f() }; $!.message", "in f"),
		ValueCase("sub f { die 'in f' }; try f(); $!.message", "in f"),
		ValueCase("sub f { die 'in f' }; sub g { f() }; try g(); $!.message", "in f"),
		ValueCase("sub f { die 'in f' }; my $n = 0; try { f(); $n = 1 }; $n", 0),
		ValueCase("sub f($n) { $n == 0 ?? die 'bottom' !! f($n - 1) }; try f(500); $!.message", "bottom"),
		ValueCase("sub f { die 'in f' }; try f(); 'after'", "after"),
		ValueCase("sub f { try { die 'x' }; 5 }; f()", 5),
		ValueCase("sub f { try { die 'x' }; $!.message }; f()", "x"),
		// Errors of the language caught by try
		ValueCase("try { 7 % 0; 1 }; $!.message", "Attempt to divide 7 by zero using %"),
		ValueCase("try { 5.nonesuch }; $!.message", "No such method 'nonesuch' for invocant of type 'Int'"),
		// $! belongs to a routine: what a routine sets is not seen by the
		// caller, and the caller's is not seen inside; a bare block shares
		// the one of the routine or unit around it
		ValueCase("sub g { try { die 'x' } }; g(); $!", .nilValue),
		ValueCase("sub g { try { die 'x' }; $!.message }; g()", "x"),
		ValueCase("sub g { try { die 'x' }; $!.message }; try { die 'y' }; g() ~ $!.message", "xy"),
		ValueCase("try { die 'outer' }; sub g { $! }; g()", .nilValue),
		ValueCase("try { die 'outer' }; sub g { 1 }; g(); $!.message", "outer"),
		ValueCase("try { die 'first' }; sub g { try { die }; $!.message }; g()", "Died"),
		ValueCase("sub g { try { die 'x' }; 5 }; try { die 'y' }; g(); $!.message", "y"),
		ValueCase("sub g { die 'in g' }; sub h { try { g() }; $!.message }; h()", "in g"),
		ValueCase("sub g { die 'in g' }; sub h { try { g() }; $!.message }; h(); $!", .nilValue),
		ValueCase("{ try { die 'x' } }; $!.message", "x"),
		ValueCase("sub g { { try { die 'x' } }; $!.message }; g()", "x"),
		ValueCase("my $c = { try { die 'x' } }; $c(); $!.message", "x"),
		ValueCase("sub g { my $c = { try { die 'x' } }; $c(); $!.message }; g()", "x"),
		// Failing and recovering, many times
		ValueCase("sub r($n) { try { die 'x' }; $n == 0 ?? 0 !! r($n - 1) }; r(1000)", 0),
		ValueCase("our $c = 0; sub r($n) { try { die 'x' }; $c = $c + 1; $n == 0 ?? $c !! r($n - 1) }; r(999)", 1000),
	]

	@Test("try gives the value of its block, or Nil when the block died, and sets $!", arguments: HeapMode.allCases, TrySemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("code after the die in a try does not run, the code after the try does", arguments: HeapMode.allCases)
	func codeAfterTheDie(_ mode: HeapMode) throws {
		let run = try runProgram("say 'a'; try { say 'b'; die 'c'; say 'never' }; say 'd'", mode)
		#expect(run.says == [["a"], ["b"], ["d"]], "\(run.summary)")
	}

	@Test("a failure in a procedure leaves the frames as they were: the rest of the program runs normally", arguments: HeapMode.allCases)
	func framesAreRestored(_ mode: HeapMode) throws {
		let run = try runProgram("""
			sub deep($n) { $n == 0 ?? die 'bottom' !! deep($n - 1) }
			my $k = 0;
			try deep(300);
			$k = $k + 1;
			try deep(300);
			$k = $k + 1;
			sub fine($n) { $n == 0 ?? 7 !! fine($n - 1) }
			$k * 100 + fine(300)
			""", mode)
		#expect(run.value == 207, "\(run.summary)")
	}

	@Test("a die inside a try inside a procedure called from a try is caught by the nearest try", arguments: HeapMode.allCases)
	func nearestTry(_ mode: HeapMode) throws {
		let run = try runProgram("""
			sub inner { try { die 'near' }; die 'far' }
			try { inner() };
			$!.message
			""", mode)
		#expect(run.value == .text("far"), "\(run.summary)")
	}
}

@Suite("Compiled programs: die that nothing catches")
struct DieSemanticsTests {
	static let cases: [RuntimeErrorCase] = [
		RuntimeErrorCase(source: "die 'x'", typeName: "X::AdHoc", message: "x"),
		RuntimeErrorCase(source: "die", typeName: "X::AdHoc", message: "Died"),
		RuntimeErrorCase(source: "die 42", typeName: "X::AdHoc", message: "42"),
		RuntimeErrorCase(source: "die 'a', 'b'", typeName: "X::AdHoc", message: "ab"),
		RuntimeErrorCase(source: "die ''", typeName: "X::AdHoc", message: ""),
		RuntimeErrorCase(source: "try { die 'first' }; die", typeName: "X::AdHoc", message: "first"),
		RuntimeErrorCase(source: "sub f { die 'in f' }; f()", typeName: "X::AdHoc", message: "in f"),
		RuntimeErrorCase(source: "my $e; try { die 'x' }; $e = $!; die $e", typeName: "X::AdHoc", message: "x"),
		// A Failure is thrown when its statement is sunk; the last statement is not, so another follows.
		RuntimeErrorCase(source: "7 % 0; 1", typeName: "X::Numeric::DivideByZero", message: "Attempt to divide 7 by zero using %"),
		RuntimeErrorCase(source: "5.nonesuch", typeName: "X::Method::NotFound", message: "No such method 'nonesuch' for invocant of type 'Int'"),
	]

	@Test("an exception that nothing catches ends the program with its class and message", arguments: HeapMode.allCases, DieSemanticsTests.cases)
	func uncaught(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}

	@Test("the failure carries the line of the statement that raised it", arguments: HeapMode.allCases)
	func line(_ mode: HeapMode) throws {
		let run = try runProgram("1;\n2;\ndie 'x'", mode)
		#expect(run.fault?.line == 3, "\(run.summary)")
		let inProcedure = try runProgram("sub f {\n1;\ndie 'x'\n}\n1;\nf()", mode)
		#expect(inProcedure.fault?.line == 3 || inProcedure.fault?.line == 6, "\(inProcedure.summary)")
	}

	@Test("a bare die in a routine does not see the exception caught by the caller", arguments: HeapMode.allCases)
	func bareDieInAnotherRoutine(_ mode: HeapMode) throws {
		let run = try runProgram("try { die 'caller' }; sub g { die }; g()", mode)
		#expect(run.fault?.message == "Died", "\(run.summary)")
	}

	@Test("the error of an increment of a literal is a multi dispatch failure, as the language has it", arguments: HeapMode.allCases)
	func incrementOfALiteral(_ mode: HeapMode) throws {
		let run = try runProgram("1++", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.code == .exception, "\(run.summary)")
		#expect(fault.typeName == "X::Multi::NoMatch", "\(run.summary)")
		#expect(fault.message.hasPrefix("Cannot resolve caller"), "\(run.summary)")
	}

	@Test("an assignment operator on a variable that has no value, for an operator without a neutral element, has no meaning", arguments: HeapMode.allCases)
	func noZeroArgumentMeaning(_ mode: HeapMode) throws {
		let run = try runProgram("my $a; $a %= 2", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.code == .exception, "\(run.summary)")
		#expect(fault.typeName == "X::NoZeroArgMeaning", "\(run.summary)")
		#expect(fault.message == "No zero-argument meaning for: infix:<%>", "\(run.summary)")
	}

	@Test("a call of something that is not code says the method it lacks", arguments: HeapMode.allCases)
	func notCallable(_ mode: HeapMode) throws {
		let run = try runProgram("my $x = 5; $x()", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::Method::NotFound", "\(run.summary)")
		#expect(fault.message == "No such method 'CALL-ME' for invocant of type 'Int'", "\(run.summary)")
	}

	@Test("what the program printed before the die stays printed, and what follows does not run", arguments: HeapMode.allCases)
	func outputAroundTheDie(_ mode: HeapMode) throws {
		let run = try runProgram("say 'a'; die 'b'; say 'c'", mode)
		#expect(run.says == [["a"]])
		#expect(run.fault?.message == "b")
	}

	@Test("a die with an exception object throws that object: the same class and message", arguments: HeapMode.allCases)
	func dieWithAnException(_ mode: HeapMode) throws {
		let run = try runProgram("try { 7 % 0; 1 }; die $!", mode)
		#expect(run.fault?.typeName == "X::Numeric::DivideByZero", "\(run.summary)")
		#expect(run.fault?.message == "Attempt to divide 7 by zero using %", "\(run.summary)")
	}
}

@Suite("Compiled programs: END")
struct EndSemanticsTests {
	static let printing: [PrintingCase] = [
		PrintingCase(source: "END { say 'first' }; END { say 'second' }; say 'main'", says: [["main"], ["second"], ["first"]]),
		PrintingCase(source: "say 'a'; END { say 'end' }; say 'b'", says: [["a"], ["b"], ["end"]]),
		PrintingCase(source: "END { say 'a' }; END { say 'b' }; END { say 'c' }", says: [["c"], ["b"], ["a"]]),
		PrintingCase(source: "our $o = 1; my $m = 2; END { say \"o=$o m=$m\" }; $o = 10; $m = 20", says: [["o=10 m=20"]]),
		PrintingCase(source: "our $flag = 0; END { say $flag }; END { $flag = 1; say 'set' }", says: [["set"], [1]]),
		PrintingCase(source: "my $flag = 0; END { say $flag }; END { $flag = 1; say 'set' }", says: [["set"], [1]]),
		PrintingCase(source: "sub f { END { say 'in sub end' } }; say 'main'", says: [["main"], ["in sub end"]]),
		PrintingCase(source: "if 1 { END { say 'in branch' } }; say 'main'", says: [["main"], ["in branch"]]),
		PrintingCase(source: "if 0 { END { say 'not reached end' } }; say 'main'", says: [["main"], ["not reached end"]]),
		PrintingCase(source: "sub f { say 'f' }; END { f() }; say 'main'", says: [["main"], ["f"]]),
		PrintingCase(source: "END { say 'only' }", says: [["only"]]),
		PrintingCase(source: "END { say 'e' }; { END { say 'inner' } }; say 'main'", says: [["main"], ["inner"], ["e"]]),
		// The order is the exact reverse of the order in the source, however
		// deep the blocks are nested
		PrintingCase(source: "sub f { END { say 'f1' }; sub g { END { say 'g' } }; END { say 'f2' } }; END { say 'unit' }", says: [["unit"], ["f2"], ["g"], ["f1"]]),
		PrintingCase(source: "END { say 'a' }; { END { say 'b' }; { END { say 'c' } }; END { say 'd' } }; END { say 'e' }", says: [["e"], ["d"], ["c"], ["b"], ["a"]]),
	]

	@Test("END blocks run when the program ends, the last one first, whether or not control passed them", arguments: HeapMode.allCases, EndSemanticsTests.printing)
	func order(_ mode: HeapMode, _ testCase: PrintingCase) throws {
		let result = try runProgramWithEndBlocks(testCase.source, mode)
		#expect(result.run.failure == nil, "\(testCase.source.debugDescription): \(result.run.summary)")
		#expect(result.run.says == testCase.says, "\(testCase.source.debugDescription)")
		#expect(result.errorText.isEmpty, "\(result.errorText.debugDescription)")
	}

	@Test("END blocks are queued when the program compiles, once each", arguments: HeapMode.allCases)
	func queuedWhenCompiling(_ mode: HeapMode) throws {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(mode, recorder: recorder)
		let unit = try Compiler.compile("END { say 'a' }; if 0 { END { say 'b' } }; sub f { END { say 'c' } }; say 'never run'", in: &runtime)
		let queued = runtime.endPhaserCount
		#expect(queued == 3)
		#expect(recorder.says.isEmpty)
		_ = unit
	}

	@Test("running the unit queues nothing: the queue is as long as it was after compiling", arguments: HeapMode.allCases)
	func runningQueuesNothing(_ mode: HeapMode) throws {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(mode, recorder: recorder)
		let unit = try Compiler.compile("sub f { END { say 'c' } }; f(); f(); f()", in: &runtime)
		let before = runtime.endPhaserCount
		do throws(Raise) {
			_ = try runtime.call(.object(unit.code))
		} catch {
			Issue.record("the program failed: \(String(describing: runtime.takeFault()))")
		}
		let after = runtime.endPhaserCount
		#expect(after == before)
		runtime.runEndPhasers()
		#expect(recorder.says == [["c"]])
	}

	@Test("END blocks run after a die that nothing caught, and the die is still the result", arguments: HeapMode.allCases)
	func afterDie(_ mode: HeapMode) throws {
		let result = try runProgramWithEndBlocks("say 'main'; END { say 'e1' }; die 'boom'; END { say 'e2' }", mode)
		#expect(result.run.says == [["main"], ["e2"], ["e1"]], "\(result.run.summary)")
		#expect(result.run.fault?.typeName == "X::AdHoc")
		#expect(result.run.fault?.message == "boom")
	}

	@Test("END blocks run after an error of the language too", arguments: HeapMode.allCases)
	func afterAnError(_ mode: HeapMode) throws {
		let result = try runProgramWithEndBlocks("END { say 'cleanup' }; say 'start'; 7 % 0; 1", mode)
		#expect(result.run.says == [["start"], ["cleanup"]], "\(result.run.summary)")
		#expect(result.run.fault?.typeName == "X::Numeric::DivideByZero")
	}

	@Test("a die in an END block is reported on the standard error and is not a failure of the program", arguments: HeapMode.allCases)
	func failureInEnd(_ mode: HeapMode) throws {
		let result = try runProgramWithEndBlocks("END { die 'in end' }; say 'main'", mode)
		#expect(result.run.failure == nil)
		#expect(result.run.fault == nil, "\(result.run.summary)")
		#expect(result.run.says == [["main"]])
		#expect(result.errorText == "Some exceptions were thrown in END blocks:\n  X::AdHoc: in end\n", "\(result.errorText.debugDescription)")
	}

	@Test("the other END blocks still run after one failed, and every failure is reported", arguments: HeapMode.allCases)
	func othersStillRun(_ mode: HeapMode) throws {
		let result = try runProgramWithEndBlocks("END { die 'first failure' }; END { say 'other' }; END { die 'second failure' }; say 'main'", mode)
		#expect(result.run.says == [["main"], ["other"]], "\(result.run.summary)")
		#expect(result.errorText.contains("second failure"), "\(result.errorText.debugDescription)")
		#expect(result.errorText.contains("first failure"), "\(result.errorText.debugDescription)")
	}

	@Test("the queue is empty again after the END blocks ran", arguments: HeapMode.allCases)
	func queueIsEmptied(_ mode: HeapMode) throws {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(mode, recorder: recorder)
		_ = try Compiler.compile("END { say 'a' }; END { say 'b' }", in: &runtime)
		let queued = runtime.endPhaserCount
		#expect(queued == 2)
		runtime.runEndPhasers()
		let left = runtime.endPhaserCount
		#expect(left == 0)
		runtime.runEndPhasers()
		#expect(recorder.says == [["b"], ["a"]])
	}

	@Test("an END block sees the variable of the scope it was written in, also when that scope was never entered", arguments: HeapMode.allCases)
	func variablesOfAnUnenteredScope(_ mode: HeapMode) throws {
		let result = try runProgramWithEndBlocks("sub f { my $v = 5; END { say 'ran' } }; say 'main'", mode)
		#expect(result.run.says == [["main"], ["ran"]], "\(result.run.summary)")
	}
}
