// Tests of what compiled programs do about `exit`, `callframe` and `use`:
// the status a program ends with and what still runs after `exit`, the place
// a routine was called from, and modules whose source a provider hands over
// as text. Every test runs in both heap modes.
//
// Expected values come from running the language where it has an opinion;
// the way modules are found is the compiler's own, so those rows state it.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

// MARK: Helpers

/// What a program run the way a host runs it came to: the outcome of every
/// unit, whether it ended in `exit`, the status, and the standard error.
struct EndedProgram {
	var run: ProgramRun
	/// For every unit, whether it ended in `exit`.
	var exited: [Bool]
	/// The status after the last unit; `nil` when `exit` was not called.
	var status: Int?
	var errorText: String
}

/// Compiles and runs units one after another in one runtime, then runs the
/// `END` blocks after each, the way `rakuswift` does. A unit that ends in
/// `exit` is not a failure. `modules` is the table a provider answers from;
/// `nil` gives no provider at all.
func runEnding(_ sources: [String], name: String = "-e", modules: [String: String]? = nil, _ mode: HeapMode = .plain) throws -> EndedProgram {
	try onLargeStack {
		try runEndingOnThisThread(sources, name: name, modules: modules, mode)
	}
}

/// The body of `runEnding`; compilation needs the large stack of the caller.
private func runEndingOnThisThread(_ sources: [String], name: String, modules: [String: String]?, _ mode: HeapMode) throws -> EndedProgram {
	let recorder = CallRecorder()
	var runtime = try makeCompilerRuntime(mode, recorder: recorder)
	let sink = ErrorTextSink()
	runtime.outputHandler = { channel, text in
		if channel == .standardError {
			sink.text += text
		}
	}
	let provider: ModuleProvider? = modules.map { table in
		{ moduleName in table[moduleName].map { ModuleSource(text: $0, name: moduleName + ".rakumod") } }
	}
	var outcomes: [UnitOutcome] = []
	var exited: [Bool] = []
	var status: Int?
	for source in sources {
		runtime.exitStatus = nil
		let outcome: UnitOutcome
		var ended = false
		do {
			let unit = try Compiler.compile(source, name: name, in: &runtime, modules: provider)
			do throws(Raise) {
				let result = try runtime.call(.object(unit.code))
				outcome = .value(ShownValue(of: result, &runtime))
			} catch {
				if runtime.takeExit() {
					ended = true
					outcome = .value(.nilValue)
				} else {
					let fault = runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
					outcome = .fault(fault)
				}
			}
		} catch let failure as ParseFailure {
			outcome = .failure(failure)
		} catch {
			outcome = .unexpected(String(describing: error))
		}
		runtime.runEndPhasers()
		outcomes.append(outcome)
		exited.append(ended)
		status = runtime.exitStatus
	}
	let run = ProgramRun(outcomes: outcomes, says: recorder.says, probes: recorder.probes)
	return EndedProgram(run: run, exited: exited, status: status, errorText: sink.text)
}

// MARK: exit

@Suite("Compiled programs: exit")
struct ExitSemanticsTests {
	@Test("exit ends the program with its status, and nothing after it runs", arguments: HeapMode.allCases)
	func endsTheProgram(_ mode: HeapMode) throws {
		let result = try runEnding(["say 'a'; exit(3); say 'b'"], mode)
		#expect(result.run.says == [["a"]], "\(result.run.summary)")
		#expect(result.exited == [true])
		#expect(result.status == 3)
	}

	@Test("exit without an argument has the status 0", arguments: HeapMode.allCases)
	func withoutArgument(_ mode: HeapMode) throws {
		let result = try runEnding(["say 'a'; exit; say 'b'"], mode)
		#expect(result.run.says == [["a"]], "\(result.run.summary)")
		#expect(result.exited == [true])
		#expect(result.status == 0)
	}

	@Test("a program that does not call exit has no status", arguments: HeapMode.allCases)
	func noStatus(_ mode: HeapMode) throws {
		let result = try runEnding(["say 'a'"], mode)
		#expect(result.exited == [false])
		#expect(result.status == nil)
	}

	@Test("try does not catch exit, and the error variable is left alone", arguments: HeapMode.allCases)
	func notCaught(_ mode: HeapMode) throws {
		let result = try runEnding(["try { exit(2) }; say 'after'"], mode)
		#expect(result.run.says.isEmpty, "\(result.run.summary)")
		#expect(result.exited == [true])
		#expect(result.status == 2)
		let kept = try runEnding(["try { die 'x' }; try { say $!.message; exit(2) }; say 'after'"], mode)
		#expect(kept.run.says == [["x"]], "\(kept.run.summary)")
		#expect(kept.status == 2)
	}

	@Test("exit from deep inside procedures and loops reaches the top", arguments: HeapMode.allCases)
	func deepInside(_ mode: HeapMode) throws {
		let result = try runEnding(["sub f { exit(4) }\nsub g { try { f() }; say 'no' }\nfor 1, 2 { g(); say 'no' }\nsay 'no'"], mode)
		#expect(result.run.says.isEmpty, "\(result.run.summary)")
		#expect(result.exited == [true])
		#expect(result.status == 4)
	}

	@Test("END blocks run after exit", arguments: HeapMode.allCases)
	func endAfterExit(_ mode: HeapMode) throws {
		let result = try runEnding(["END { say 'end' }; exit(1)"], mode)
		#expect(result.run.says == [["end"]], "\(result.run.summary)")
		#expect(result.status == 1)
	}

	@Test("exit in an END block sets the status, and the error of the program stays", arguments: HeapMode.allCases)
	func endOverrides(_ mode: HeapMode) throws {
		let result = try runEnding(["END { exit(5) }; die 'boom'"], mode)
		#expect(result.run.fault?.typeName == "X::AdHoc", "\(result.run.summary)")
		#expect(result.run.fault?.message == "boom", "\(result.run.summary)")
		#expect(result.status == 5)
	}

	@Test("an exit in an END block ends that block only", arguments: HeapMode.allCases)
	func otherEndsStillRun(_ mode: HeapMode) throws {
		let result = try runEnding(["END { say 'second' }; END { say 'first'; exit(7); say 'never' }"], mode)
		#expect(result.run.says == [["first"], ["second"]], "\(result.run.summary)")
		#expect(result.status == 7)
		#expect(result.errorText.isEmpty, "\(result.errorText.debugDescription)")
	}

	@Test("after an exit the next program in the same runtime catches exceptions as usual", arguments: HeapMode.allCases)
	func nextProgramIsNormal(_ mode: HeapMode) throws {
		let result = try runEnding(["exit(1)", "try { die 'x' }; $!.message", "my $a = 1; $a + 1"], mode)
		#expect(result.exited == [true, false, false])
		#expect(result.run.outcomes.count == 3)
		if case .value(let second) = result.run.outcomes[1] {
			#expect(second == "x")
		} else {
			Issue.record("the second program did not give a value: \(result.run.summary)")
		}
		#expect(result.run.value == 2, "\(result.run.summary)")
		#expect(result.status == nil)
	}
}

// MARK: note

@Suite("Compiled programs: note")
struct NoteSemanticsTests {
	@Test("note writes its arguments and a line end on the standard error and gives True", arguments: HeapMode.allCases)
	func writes(_ mode: HeapMode) throws {
		let result = try runEnding(["note 'a', 1; note 'b'"], mode)
		#expect(result.errorText == "a1\nb\n", "\(result.errorText.debugDescription)")
		#expect(result.run.says.isEmpty)
		let value = try runEnding(["note 'x'"], mode)
		#expect(value.run.value == true, "\(value.run.summary)")
	}

	@Test("note without arguments says it was noted", arguments: HeapMode.allCases)
	func withoutArguments(_ mode: HeapMode) throws {
		let result = try runEnding(["note"], mode)
		#expect(result.errorText == "Noted\n", "\(result.errorText.debugDescription)")
	}
}

// MARK: callframe

struct CallFrameCase: Sendable, CustomTestStringConvertible {
	let source: String
	let expected: ShownValue

	init(_ source: String, _ expected: ShownValue) {
		self.source = source
		self.expected = expected
	}

	var testDescription: String { source.debugDescription }
}

@Suite("Compiled programs: callframe")
struct CallFrameSemanticsTests {
	static let cases: [CallFrameCase] = [
		// 1 is the place the running routine was called from.
		CallFrameCase("sub f { callframe(1).line }\n1;\nf()", "3"),
		CallFrameCase("sub f { callframe(1).line }\nmy $r = f();\n$r", "2"),
		CallFrameCase("sub f { callframe(1).file }\nf()", "./sub/f.t"),
		// 2 is the place the caller of the running routine was called from.
		CallFrameCase("sub inner { callframe(2).line }\nsub outer { inner() }\n1;\nouter()", "4"),
		CallFrameCase("sub inner { callframe(1).line }\nsub outer {\n1;\ninner() }\nouter()", "4"),
		CallFrameCase("sub inner { callframe(2).file }\nsub outer { inner() }\nouter()", "./sub/f.t"),
		// The choice of a multi candidate is not a frame.
		CallFrameCase("multi f(Int $a) { callframe(1).line }\nmulti f(Str $a) { 0 }\n1;\nf(5)", "4"),
		// The body of a loop runs in the frame around it.
		CallFrameCase("sub f { callframe(1).line }\nmy $r;\nfor 1, 2 {\n$r = f()\n}\n$r", "4"),
		CallFrameCase("sub f { callframe(1).line }\nmy $r;\nmy $i = 0;\nwhile $i < 2 {\n$r = f();\n$i++\n}\n$r", "5"),
		// No frame that far up.
		CallFrameCase("sub f { callframe(99).WHAT }\nf()", .type("Failure")),
	]

	@Test("a level outside the stack gives a Failure that says so", arguments: HeapMode.allCases)
	func outsideTheStack(_ mode: HeapMode) throws {
		// In sink context the Failure throws what it holds.
		let result = try runEnding(["callframe(99);\n1"], mode)
		let fault = try #require(result.run.fault, "\(result.run.summary)")
		#expect(fault.typeName == "X::AdHoc", "\(result.run.summary)")
		#expect(fault.message == "No callframe at level 99", "\(result.run.summary)")
	}

	@Test("callframe names the place a routine was called from: its line and the name of the source", arguments: HeapMode.allCases, CallFrameSemanticsTests.cases)
	func place(_ mode: HeapMode, _ testCase: CallFrameCase) throws {
		let result = try runEnding([testCase.source], name: "./sub/f.t", mode)
		#expect(result.run.value == testCase.expected, "\(testCase.source.debugDescription): expected \(testCase.expected), got \(result.run.summary)")
	}

	@Test("the source of a program given with -e is called -e", arguments: HeapMode.allCases)
	func dashE(_ mode: HeapMode) throws {
		let result = try runEnding(["sub f { callframe(1).file }\nf()"], mode)
		#expect(result.run.value == "-e", "\(result.run.summary)")
		let line = try runEnding(["sub f { callframe(1).line }\n\nf()"], mode)
		#expect(line.run.value == "3", "\(line.run.summary)")
	}

	@Test("the frame of the running routine itself is a CallFrame", arguments: HeapMode.allCases)
	func levelZero(_ mode: HeapMode) throws {
		let result = try runEnding(["sub f { callframe(0).WHAT }\nf()"], mode)
		#expect(result.run.value == .type("CallFrame"), "\(result.run.summary)")
	}

	@Test("callframe is a CallFrame", arguments: HeapMode.allCases)
	func type(_ mode: HeapMode) throws {
		let result = try runEnding(["sub f { callframe(1).WHAT }\nf()"], mode)
		#expect(result.run.value == .type("CallFrame"), "\(result.run.summary)")
	}
}

// MARK: Modules

@Suite("Compiled programs: modules from a provider")
struct ModuleSemanticsTests {
	static let table: [String: String] = [
		"M": "our sub hello { 'hi' }\nsub hidden { 'h' }",
		"Pick": "our proto sub pick(|) {*}\nour multi sub pick(Int $a) { 'int' }\nour multi sub pick(Str $a) { 'str' }",
		"Counter": "my $count = 0;\nour sub bump { $count++; $count }\nsay 'loaded'",
		"Ender": "END { say 'module end' }",
		"Broken": "my $x = ;",
		"Dies": "die 'in module'",
		"Ok": "our sub ok { 1 }",
	]

	@Test("an our routine of a module is visible after use, a plain routine is not", arguments: HeapMode.allCases)
	func visibility(_ mode: HeapMode) throws {
		let visible = try runEnding(["use M; hello()"], modules: Self.table, mode)
		#expect(visible.run.value == "hi", "\(visible.run.summary)")
		let hidden = try runEnding(["use M; hidden()"], modules: Self.table, mode)
		let failure = try #require(hidden.run.failure, "\(hidden.run.summary)")
		#expect(failure.primary.typeName == "X::Undeclared::Symbols")
	}

	@Test("the candidates of an our multi of a module are all imported", arguments: HeapMode.allCases)
	func multiCandidates(_ mode: HeapMode) throws {
		let result = try runEnding(["use Pick; pick(1) ~ pick('a')"], modules: Self.table, mode)
		#expect(result.run.value == "intstr", "\(result.run.summary)")
	}

	@Test("the code of a module runs once, and its variables are shared by every unit that uses it", arguments: HeapMode.allCases)
	func runsOnce(_ mode: HeapMode) throws {
		let result = try runEnding(["use Counter; bump()", "use Counter; bump()", "use Counter; bump()"], modules: Self.table, mode)
		#expect(result.run.says == [["loaded"]], "\(result.run.summary)")
		#expect(result.run.value == 3, "\(result.run.summary)")
	}

	@Test("a name imported in a block is unknown after it", arguments: HeapMode.allCases)
	func useInABlock(_ mode: HeapMode) throws {
		let inside = try runEnding(["{ use M; hello() }"], modules: Self.table, mode)
		#expect(inside.run.value == "hi", "\(inside.run.summary)")
		let outside = try runEnding(["{ use M; hello() };\nhello()"], modules: Self.table, mode)
		let failure = try #require(outside.run.failure, "\(outside.run.summary)")
		#expect(failure.primary.typeName == "X::Undeclared::Symbols")
	}

	@Test("the END blocks of a module run after those of the program", arguments: HeapMode.allCases)
	func endOfAModule(_ mode: HeapMode) throws {
		let result = try runEnding(["use Ender; END { say 'program end' }"], modules: Self.table, mode)
		#expect(result.run.says == [["program end"], ["module end"]], "\(result.run.summary)")
	}

	@Test("a module that is not there is an unsatisfied dependency that names it", arguments: HeapMode.allCases)
	func unknownModule(_ mode: HeapMode) throws {
		let result = try runEnding(["1;\nuse Nonesuch"], modules: Self.table, mode)
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.typeName == "X::CompUnit::UnsatisfiedDependency", "\(result.run.summary)")
		#expect(failure.primary.message.hasPrefix("Could not find Nonesuch in:"), "\(failure.primary.message)")
	}

	@Test("without a provider every use is an unsatisfied dependency", arguments: HeapMode.allCases)
	func noProvider(_ mode: HeapMode) throws {
		let result = try runEnding(["use M"], mode)
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.typeName == "X::CompUnit::UnsatisfiedDependency", "\(result.run.summary)")
	}

	@Test("a module with an error of the syntax fails with the whole report of the module", arguments: HeapMode.allCases)
	func brokenModule(_ mode: HeapMode) throws {
		let result = try runEnding(["use Broken; 1"], modules: Self.table, mode)
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.typeName == "X::Comp::AdHoc", "\(result.run.summary)")
		#expect(failure.primary.message.contains("Broken"), "\(failure.primary.message)")
		// The payload is the report of the module, the heading included.
		#expect(failure.primary.message.contains("Error while compiling"), "\(failure.primary.message)")
	}

	@Test("a module whose code throws makes the program fail", arguments: HeapMode.allCases)
	func throwingModule(_ mode: HeapMode) throws {
		let result = try runEnding(["use Dies; 1"], modules: Self.table, mode)
		#expect(result.run.value == nil, "\(result.run.summary)")
		#expect(result.run.summary.contains("in module"), "\(result.run.summary)")
	}

	@Test("a routine of the program with the name of an imported one is a redeclaration", arguments: HeapMode.allCases)
	func redeclaration(_ mode: HeapMode) throws {
		let result = try runEnding(["use Ok; sub ok { 2 }"], modules: Self.table, mode)
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.typeName == "X::Redeclaration", "\(result.run.summary)")
	}

	@Test("a closure of the program can capture an imported routine", arguments: HeapMode.allCases)
	func closureCapturesImport(_ mode: HeapMode) throws {
		let result = try runEnding(["use M; my $f = { hello() }; $f()"], modules: Self.table, mode)
		#expect(result.run.value == "hi", "\(result.run.summary)")
	}
}
