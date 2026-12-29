// Tests of starting a runtime with the real core prelude through a store of
// snapshots: the prelude of the library does not make a runtime refuse its
// state, a runtime that took a snapshot over runs programs the way one that
// loaded the source does, and a runtime that has been given the environment
// or the arguments of the process cannot leave a snapshot.
//
// The runtime is set up here the way the interpreter sets it up (`Runtime()`,
// `installBuiltins`, `installEval`, then `Compiler.startRuntime`), because
// the interpreter does not take a store as an argument; programs are run the
// way a script is run. Programs are compared by what they do: what they
// write to the standard output and the standard error, whether they fail,
// and the status they end with. The state of two runtimes is not compared
// by a digest: a program that loaded the source twice does not leave the
// same cells twice.
//
// The expected output comes from running the language; the script that
// runs the same programs and prints it is `scripts/prelude-start-probes.sh`.
//
// This target imports the modules the interpreter is made of directly,
// because it is the only one that has all of them.

import Foundation
import RakuKitBuiltins
import RakuKitCompiler
import RakuKitCore
import RakuKitPrelude
import Testing

// MARK: Helpers

// The source of a prelude module: the file under its name in the resources
// of the prelude, `::` in the name standing for a directory separator.
private func snapshotPreludeModule(_ name: String) -> ModuleSource? {
	let parts = name.components(separatedBy: "::")
	for part in parts where part.isEmpty || part.contains("/") || part == ".." {
		return nil
	}
	var url = preludeResourcesDirectory
	for part in parts.dropLast() {
		url = url.appending(path: part, directoryHint: .isDirectory)
	}
	url = url.appending(path: parts[parts.count - 1] + ".rakumod", directoryHint: .notDirectory)
	guard let text = try? String(contentsOf: url, encoding: .utf8) else {
		return nil
	}
	return ModuleSource(text: text, name: url.path(percentEncoded: false))
}

// Where programs find their modules: the library, and then files.
private func snapshotModuleSources() -> ModuleSources {
	ModuleSources(
		bundled: snapshotPreludeModule,
		readFile: { path in
			try? String(contentsOfFile: path, encoding: .utf8)
		})
}

private final class SnapshotResultBox<Output: Sendable>: @unchecked Sendable {
	var result: Result<Output, any Error>?
}

// Runs a body on a thread with the stack the interpreter gives its own,
// because compiling takes a deep stack, and waits for it.
private func onSnapshotStack<Output: Sendable>(_ body: @escaping @Sendable () throws -> Output) throws -> Output {
	let box = SnapshotResultBox<Output>()
	let finished = DispatchSemaphore(value: 0)
	let thread = Thread {
		box.result = Result { try body() }
		finished.signal()
	}
	thread.stackSize = 256 << 20
	thread.start()
	finished.wait()
	guard let result = box.result else {
		fatalError("the thread of the test ended without a result")
	}
	return try result.get()
}

// What a program wrote, in the order of its two streams.
private final class SnapshotStreams: @unchecked Sendable {
	var output = ""
	var errors = ""
}

// What a program did, as far as a test compares it.
struct SnapshotRun: Equatable, Sendable {
	var output: String
	var errors: String
	// The way it failed; nil for a program that ran to its end or called
	// `exit`.
	var failure: String?
	var status: Int?
}

// Compiles and runs one program the way a script is run: the failure is
// written to the standard error, the blocks that run at its end follow, and
// the status is what the program or its blocks gave to `exit`.
private func runSnapshotProgram(_ source: String, name: String, _ runtime: inout Runtime, _ streams: SnapshotStreams) -> SnapshotRun {
	streams.output = ""
	streams.errors = ""
	runtime.exitStatus = nil
	runtime.host.programName = name
	for variable in ["$PROGRAM", "$PROGRAM-NAME"] {
		runtime.forgetGlobalVariable(variable)
	}
	var failure: String?
	do {
		let unit = try Compiler.compile(source, name: name, in: &runtime, sources: snapshotModuleSources(), asScript: true)
		do throws(Raise) {
			_ = try runtime.call(.object(unit.code))
		} catch {
			if !runtime.takeExit() {
				if let fault = runtime.takeFault() {
					failure = "\(fault.typeName): \(fault.message)"
					runtime.write(failure! + "\n" + fault.trace.joined(separator: "\n") + "\n", to: .standardError)
				} else {
					failure = "failed without a description"
					runtime.write(failure! + "\n", to: .standardError)
				}
			}
		}
	} catch {
		failure = String(describing: error)
		runtime.write(failure! + "\n", to: .standardError)
	}
	runtime.runEndPhasers()
	var status = runtime.exitStatus
	if status == nil && runtime.endPhasersFailed {
		status = 1
	}
	return SnapshotRun(output: streams.output, errors: streams.errors, failure: failure, status: status)
}

// What one session came to: how the runtime started, and what each program
// of the session did.
struct SnapshotSession: Sendable {
	var start: PreludeStart
	var runs: [SnapshotRun]
}

struct SnapshotProbe: Sendable {
	var label: String
	var source: String
	// The exact output, when the language gives one.
	var output: String?
	// What the output ends with, for a program whose first lines are only
	// compared between the sessions.
	var outputEnd: String?
	// Texts the standard error has to hold; none means it is empty.
	var errorParts: [String] = []
	// Whether the program ends with a failure.
	var fails = false
	var status: Int?
}

// Starts a runtime the way the interpreter does, with the store given, and
// runs the programs in it one after another.
private func runSnapshotSession(store: PreludeStore?, probes: [SnapshotProbe]) throws -> SnapshotSession {
	try onSnapshotStack {
		var runtime = try Runtime()
		installBuiltins(into: &runtime)
		Compiler.installEval(into: &runtime, sources: snapshotModuleSources())
		let start = try Compiler.startRuntime(&runtime, modules: snapshotPreludeModule, store: store)
		let streams = SnapshotStreams()
		runtime.outputHandler = { channel, text in
			switch channel {
			case .standardOutput: streams.output += text
			case .standardError: streams.errors += text
			}
		}
		runtime.environmentProvider = { [] }
		runtime.host.allowsSystemAccess = true
		runtime.host.workingDirectory = "/work"
		var runs: [SnapshotRun] = []
		for probe in probes {
			runs.append(runSnapshotProgram(probe.source, name: "probe.raku", &runtime, streams))
		}
		return SnapshotSession(start: start, runs: runs)
	}
}

private func expectProbe(_ probe: SnapshotProbe, _ run: SnapshotRun, _ session: String) {
	let context = "\(session): \(probe.label)\noutput: \(run.output.debugDescription)\nerrors: \(run.errors.debugDescription)\nfailure: \(run.failure ?? "-")"
	if let output = probe.output {
		#expect(run.output == output, "\(context)")
	}
	if let end = probe.outputEnd {
		#expect(run.output.hasSuffix(end), "\(context)")
	}
	if probe.errorParts.isEmpty {
		#expect(run.errors.isEmpty, "\(context)")
	}
	for part in probe.errorParts {
		#expect(run.errors.contains(part), "\(context)\nmissing: \(part.debugDescription)")
	}
	#expect((run.failure != nil) == probe.fails, "\(context)")
	if let status = probe.status {
		#expect(run.status == status, "\(context)\nstatus: \(String(describing: run.status))")
	}
}

// The programs of the comparison. Output that is given was produced by
// running the program in the language; the ones with a part only compared
// between the sessions name library behaviour that has its own text. The
// first program is the first text of the runtime that is compiled while it
// runs, so its trace names `EVAL_0`.
private let snapshotProbes: [SnapshotProbe] = [
	SnapshotProbe(
		label: "a failure inside the text of an EVAL",
		source: "use MONKEY-SEE-NO-EVAL;\nsub g { EVAL 'die \"boom\"' }\ng();\n",
		output: "", errorParts: ["boom", "at EVAL_0 line 1"], fails: true),
	SnapshotProbe(
		label: "the text of an EVAL that does not compile",
		source: "use MONKEY-SEE-NO-EVAL;\ntry EVAL '1 +';\nsay $!.^name;\nsay EVAL '6 * 7';\n",
		outputEnd: "\n42\n"),
	SnapshotProbe(
		label: "classes",
		source: """
			class Animal {
				has $.name;
				method speak { "..." }
				method describe { "{$.name} says {self.speak}" }
			}
			class Dog is Animal {
				method speak { "Woof" }
			}
			say Dog.new(name => 'Rex').describe;
			say Animal.new(name => 'Generic').describe;

			""",
		output: "Rex says Woof\nGeneric says ...\n"),
	SnapshotProbe(
		label: "roles",
		source: "role Greets { method greet { \"Hello from {self.^name}\" } }\nclass Person does Greets { }\nsay Person.new.greet;\nsay Person.new ~~ Greets;\n",
		output: "Hello from Person\nTrue\n"),
	SnapshotProbe(
		label: "parametric roles, metaobjects and a built type",
		source: """
			role R[::T] { method t { T.^name } }
			class C does R[Int] { has $.x = 1; method m { "m" } }
			role M { method tag { "tag" } }
			say C.new.t, " ", C.^roles.map(*.^name).join(" "), " ", C.^attributes[0].name;
			say C.^attributes[0].get_value(C.new), " ", C.^can("m").elems, " ", C.^lookup("m")(C);
			say (5 but M).tag, " ", C.new.WALK("m").invoke.join;
			my $t = Metamodel::ClassHOW.new_type(:name<Built>);
			$t.^add_method("greet", method () { "hi" });
			$t.^compose;
			say $t.greet, " ", $t.^name;

			""",
		output: "Int R[Int] $!x\n1 1 m\ntag m\nhi Built\n"),
	SnapshotProbe(
		label: "exception classes of the prelude",
		source: """
			try { my $r = 1 div 0; CATCH { default { say .^name } } }
			sub f(Int() $x) { $x }; try f("abc"); say $!.^name;
			say (5 %% 0).exception.^name;
			class X::Mine is Exception { method message { "mine" } }
			try { X::Mine.new.throw; CATCH { when X::Mine { say "caught " ~ .message } } }

			""",
		output: "X::Numeric::DivideByZero\nX::Str::Numeric\nX::Numeric::DivideByZero\ncaught mine\n"),
	SnapshotProbe(
		label: "metaoperators",
		source: "say (1,2) X+ (10,20); say <a b> X~ <x y>; say (1,2) Z+ (10,20);\nsay [+] 1,2,3,4; say [*] 1..5;\nmy @a = 1, 2, 3; @a Z+= 10, 20, 30; say @a;\n",
		output: "(11 21 12 22)\n(ax ay bx by)\n(11 22)\n10\n120\n[11 22 33]\n"),
	SnapshotProbe(
		label: "sets",
		source: "say (set(1,2,3) (|) set(3,4)).keys.sort;\nsay (set(1,2,3) (&) set(2,3,4)).keys.sort;\nsay (<a b c> (-) <b>).keys.sort;\n",
		output: "(1 2 3 4)\n(2 3)\n(a c)\n"),
	SnapshotProbe(
		label: "lists",
		source: "my @a = 1..5;\nsay @a.map(* * 2);\nsay @a.grep(* %% 2);\nsay @a.reverse;\nsay @a.sum;\n",
		output: "(2 4 6 8 10)\n(2 4)\n(5 4 3 2 1)\n15\n"),
	SnapshotProbe(
		label: "the Test module with a plan",
		source: "use Test;\nplan 3;\nok 1, 'first';\nis 2 + 2, 4, 'sum';\nis-deeply (1, 2), (1, 2), 'deep';\n",
		output: "1..3\nok 1 - first\nok 2 - sum\nok 3 - deep\n"),
	SnapshotProbe(
		label: "the Test module with a failed test",
		source: "use Test;\nplan 2;\nok 1, 'fine';\nis 1, 2, 'bad';\n",
		output: "1..2\nok 1 - fine\nnot ok 2 - bad\n", errorParts: ["# Failed test 'bad'"], status: 1),
	SnapshotProbe(
		label: "the Test module with a subtest and no plan",
		source: "use Test;\nsubtest 'inner', {\n\tplan 2;\n\tok 1, 'x';\n\tok 1, 'y';\n}\ndone-testing;\n",
		output: "# Subtest: inner\n    1..2\n    ok 1 - x\n    ok 2 - y\nok 1 - inner\n1..1\n"),
	SnapshotProbe(
		label: "a program without the Test module after programs that used it",
		source: "say 'plain';\n",
		output: "plain\n"),
	SnapshotProbe(
		label: "the name of the program and the working directory",
		source: "say $*PROGRAM-NAME;\nsay $*CWD.Str;\n",
		output: "probe.raku\n/work\n"),
]

@Suite("Starting an interpreter: the real prelude and its snapshot")
struct PreludeSnapshotProgramTests {
	@Test("the prelude of the library leaves a snapshot, and the next runtime takes it over", .timeLimit(.minutes(5)))
	func thePreludeIsNotRefused() throws {
		let store = PreludeStore()
		let first = try runSnapshotSession(store: store, probes: [])
		let second = try runSnapshotSession(store: store, probes: [])
		#expect(first.start == .published, "\(first.start)")
		#expect(second.start == .adopted, "\(second.start)")
		#expect(store.snapshotCount == 1)
		#expect(store.heapByteCount > 0)
	}

	@Test("programs do the same when the runtime loaded the source, left a snapshot, or took one over", .timeLimit(.minutes(10)))
	func sameProgramsSameBehaviour() throws {
		let store = PreludeStore()
		let published = try runSnapshotSession(store: store, probes: snapshotProbes)
		let adopted = try runSnapshotSession(store: store, probes: snapshotProbes)
		let source = try runSnapshotSession(store: nil, probes: snapshotProbes)
		#expect(published.start == .published, "\(published.start)")
		#expect(adopted.start == .adopted, "\(adopted.start)")
		#expect(source.start == .source)
		#expect(published.runs.count == snapshotProbes.count)
		#expect(adopted.runs.count == snapshotProbes.count)
		#expect(source.runs.count == snapshotProbes.count)
		for (index, probe) in snapshotProbes.enumerated() {
			guard index < published.runs.count, index < adopted.runs.count, index < source.runs.count else {
				break
			}
			expectProbe(probe, source.runs[index], "loaded from the source")
			expectProbe(probe, published.runs[index], "left a snapshot")
			expectProbe(probe, adopted.runs[index], "took a snapshot over")
			#expect(published.runs[index] == source.runs[index], "\(probe.label): left a snapshot against the source")
			#expect(adopted.runs[index] == source.runs[index], "\(probe.label): took a snapshot over against the source")
		}
	}
}

// MARK: The state of the process

struct ProcessStateCase: Sendable, CustomTestStringConvertible {
	var label: String
	var source: String
	// Whether the runtime that ran the program has to refuse to give its state.
	var refuses: Bool

	var testDescription: String {
		label
	}
}

private let processStateCases = [
	ProcessStateCase(label: "the environment", source: "say %*ENV<HOME>;\n", refuses: true),
	ProcessStateCase(label: "the arguments", source: "say @*ARGS.elems;\n", refuses: true),
	ProcessStateCase(label: "neither", source: "say 'plain';\n", refuses: false),
]

@Suite("Starting an interpreter: what belongs to one run of the process")
struct PreludeSnapshotProcessStateTests {
	@Test("a runtime that has been given the environment or the arguments refuses to give its state", .timeLimit(.minutes(5)), arguments: processStateCases)
	func refusal(_ stateCase: ProcessStateCase) throws {
		let refusal: SnapshotRefusal? = try onSnapshotStack {
			var runtime = try Runtime()
			installBuiltins(into: &runtime)
			Compiler.installEval(into: &runtime, sources: snapshotModuleSources())
			let baseline = runtime.captureBaseline()
			try Compiler.startRuntime(&runtime, modules: snapshotPreludeModule, store: nil)
			runtime.environmentProvider = { [(name: "HOME", value: "/home/probe")] }
			runtime.host.arguments = ["one"]
			runtime.host.allowsSystemAccess = true
			let streams = SnapshotStreams()
			runtime.outputHandler = { channel, text in
				if channel == .standardOutput {
					streams.output += text
				}
			}
			let run = runSnapshotProgram(stateCase.source, name: "probe.raku", &runtime, streams)
			if let failure = run.failure {
				Issue.record("the program of the test failed: \(failure)")
			}
			do throws(SnapshotRefusal) {
				_ = try runtime.captureSnapshot(baseline: baseline)
				return nil
			} catch {
				return error
			}
		}
		if stateCase.refuses {
			#expect(refusal == .processStateRead, "\(String(describing: refusal))")
		} else {
			#expect(refusal != .processStateRead, "\(String(describing: refusal))")
		}
	}
}
