// Tests of starting a runtime through a store of snapshots
// (`Compiler.startRuntime(_:modules:store:)`): the first start loads the
// units from their source and leaves a snapshot, the next one with the same
// texts takes it over, a changed text is another key, a unit that fails
// leaves nothing, a module run ahead of its `use` stays out of sight until
// the `use`, and a store that several threads ask at once builds a snapshot
// once.
//
// The tests run on runtimes without the built-in library, so the units and
// the modules are small texts that the core alone can run. Every test makes
// its own `PreludeStore`: nothing else fills it, so what a start comes to
// does not depend on the other tests that run at the same time. The tests
// choose the path with the argument `store:`, never with the environment.
//
// Expected values come from running the language where it has an opinion;
// what a start reports and what a store keeps is the compiler's own, so
// those rows state it.

import Dispatch
import Foundation
import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

// MARK: Helpers

// What the provider of a test answers with. A unit of the core prelude that
// is not named has an empty text, so a test is about the units it names.
struct TestTexts: Sendable {
	// The text of a unit, by the name in `Compiler.corePreludeUnits`.
	var units: [String: String] = [:]
	// The text of a module, by the name a `use` gives.
	var modules: [String: String] = [:]
	// Units the provider has no source for.
	var missingUnits: [String] = []
	// What follows the name of a unit or a module in the name of its
	// source; the names of the sources are part of what a snapshot is found
	// by.
	var sourceExtension = ".rakumod"
}

func makeProvider(_ texts: TestTexts) -> ModuleProvider {
	{ name in
		if texts.missingUnits.contains(name) {
			return nil
		}
		if let text = texts.units[name] {
			return ModuleSource(text: text, name: name + texts.sourceExtension)
		}
		if Compiler.corePreludeUnits.contains(name) {
			return ModuleSource(text: "", name: name + texts.sourceExtension)
		}
		if let text = texts.modules[name] {
			return ModuleSource(text: text, name: name + texts.sourceExtension)
		}
		return nil
	}
}

// How many times the code of a unit ran, over all runtimes and threads.
private final class RunCount: @unchecked Sendable {
	private let lock = NSLock()
	private var value = 0

	func increment() {
		lock.lock()
		value += 1
		lock.unlock()
	}

	var count: Int {
		lock.lock()
		defer { lock.unlock() }
		return value
	}
}

// A runtime as the compiler tests make it; with a counter, one that has a
// routine `count-run` too, which a unit calls to be counted.
private func makeStartRuntime(_ mode: HeapMode, recorder: CallRecorder, counter: RunCount?) throws -> Runtime {
	var runtime = try makeCompilerRuntime(mode, recorder: recorder)
	if let counter {
		runtime.registerRoutine("count-run") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			counter.increment()
			return .bool(true)
		}
	}
	return runtime
}

struct ProgramReport {
	var outcome: UnitOutcome
	// The arguments of the `say`s of this program only.
	var says: [[ShownValue]]

	var value: ShownValue? {
		if case .value(let shown) = outcome {
			return shown
		}
		return nil
	}

	var failure: ParseFailure? {
		if case .failure(let failure) = outcome {
			return failure
		}
		return nil
	}

	var summary: String {
		ProgramRun(outcomes: [outcome], says: [], probes: []).summary
	}
}

struct StartReport {
	var start: PreludeStart?
	var startFailure: CorePreludeFailure?
	var startError: String?
	// The state of the module `Test` and the names of all modules right
	// after the start, before any program.
	var stateAfterStart: ModuleState?
	var namesAfterStart: [String] = []
	// What the units and the modules said while the start ran.
	var startSays: [[ShownValue]] = []
	var programs: [ProgramReport] = []
	var stateAfterPrograms: ModuleState?

	var description: String {
		"start \(String(describing: start)), failure \(String(describing: startFailure)), error \(startError ?? "-")"
	}

	func value(of index: Int) -> ShownValue? {
		index < programs.count ? programs[index].value : nil
	}
}

// Starts a runtime that is already made, then runs programs in it one after
// another, the way a host runs them, with the `END` blocks after each. The
// directories the programs find modules in, and the files in them, are
// given by the test.
private func startAndRun(
	_ runtime: inout Runtime, recorder: CallRecorder, texts: TestTexts, store: PreludeStore?,
	files: [String: String], modulePaths: [String], programs: [String], cacheDirectory: String? = nil
) -> StartReport {
	var report = StartReport()
	let provider = makeProvider(texts)
	do {
		report.start = try Compiler.startRuntime(&runtime, modules: provider, store: store, cacheDirectory: cacheDirectory)
	} catch let failure as CorePreludeFailure {
		report.startFailure = failure
		return report
	} catch {
		report.startError = String(describing: error)
		return report
	}
	report.stateAfterStart = runtime.moduleState("Test")
	report.namesAfterStart = runtime.moduleNames
	report.startSays = recorder.says
	runtime.host.allowsSystemAccess = true
	runtime.host.modulePaths = modulePaths
	let sources = ModuleSources(bundled: provider, readFile: { path in files[path] })
	for program in programs {
		let before = recorder.says.count
		runtime.exitStatus = nil
		let outcome: UnitOutcome
		do {
			let unit = try Compiler.compile(program, in: &runtime, sources: sources)
			do throws(Raise) {
				let result = try runtime.call(.object(unit.code))
				outcome = .value(ShownValue(of: result, &runtime))
			} catch {
				if runtime.takeExit() {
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
		report.programs.append(ProgramReport(outcome: outcome, says: Array(recorder.says[before...])))
	}
	report.stateAfterPrograms = runtime.moduleState("Test")
	return report
}

// Makes a runtime on a thread with a large stack and starts it; a cache
// directory, when given, is where snapshot files are looked for and left.
func startAndRun(
	_ texts: TestTexts, store: PreludeStore?, mode: HeapMode = .plain, files: [String: String] = [:],
	modulePaths: [String] = [], programs: [String] = [], cacheDirectory: String? = nil
) throws -> StartReport {
	try onLargeStack {
		let recorder = CallRecorder()
		var runtime = try makeStartRuntime(mode, recorder: recorder, counter: nil)
		return startAndRun(
			&runtime, recorder: recorder, texts: texts, store: store, files: files, modulePaths: modulePaths, programs: programs,
			cacheDirectory: cacheDirectory)
	}
}

// The failure of loading the units without a store; nil when it succeeds.
private func referenceFailure(_ texts: TestTexts) throws -> CorePreludeFailure? {
	try onLargeStack {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(.plain, recorder: recorder)
		do {
			try Compiler.loadCorePrelude(into: &runtime, modules: makeProvider(texts))
			return nil
		} catch let failure as CorePreludeFailure {
			return failure
		}
	}
}

// The module `Test` of these tests. It says when its body runs and when its
// `END` block runs, so that a test counts both from what was said; the class
// is there because the real module has a class of its own.
private let parkedTestModule = """
unit module Test;
say 'Test body';
my class Marker { }
sub test-answer is export { 'answer' }
END { say 'Test end' }
"""

// Another module under the same name, as a program of its own would bring.
private let ownTestModule = """
unit module Test;
say 'Own body';
my class Marker { }
sub own-answer is export { 'own' }
END { say 'Own end' }
"""

// A unit that leaves a class and a routine behind.
private let answerUnit = """
class X::Str::Numeric is Exception {
	has $.source;
}

sub prelude-answer { 42 }
"""

// MARK: Publishing and adopting

@Suite("Starting a runtime: snapshots of the store")
struct PreludeStartSnapshotTests {
	@Test("the first start leaves a snapshot, the next one takes it over, and the code of the unit works in both", arguments: HeapMode.allCases)
	func publishedThenAdopted(_ mode: HeapMode) throws {
		let store = PreludeStore()
		let texts = TestTexts(units: ["core::Exception": answerUnit])
		let programs = ["prelude-answer()", "X::Str::Numeric.new(source => 'abc').source"]
		let first = try startAndRun(texts, store: store, mode: mode, programs: programs)
		#expect(first.start == .published, "\(first.description)")
		#expect(store.snapshotCount == 1)
		let second = try startAndRun(texts, store: store, mode: mode, programs: programs)
		#expect(second.start == .adopted, "\(second.description)")
		#expect(store.snapshotCount == 1)
		for report in [first, second] {
			#expect(report.value(of: 0) == .some(.int(42)), "\(report.programs.map(\.summary))")
			#expect(report.value(of: 1) == .some(.text("abc")), "\(report.programs.map(\.summary))")
		}
	}

	@Test("a runtime that took a snapshot over starts out with the state the unit left, and no runtime sees the work of another")
	func independentRuntimes() throws {
		let store = PreludeStore()
		let texts = TestTexts(units: ["core::Exception": "my $state = 0;\nsub bump { $state++; $state }"])
		let first = try startAndRun(texts, store: store, programs: ["bump(); bump()"])
		let second = try startAndRun(texts, store: store, programs: ["bump()"])
		let third = try startAndRun(texts, store: store, programs: ["bump()"])
		#expect(first.start == .published)
		#expect(second.start == .adopted)
		#expect(third.start == .adopted)
		#expect(first.value(of: 0) == .some(.int(2)), "\(first.programs.map(\.summary))")
		#expect(second.value(of: 0) == .some(.int(1)), "\(second.programs.map(\.summary))")
		#expect(third.value(of: 0) == .some(.int(1)), "\(third.programs.map(\.summary))")
	}

	@Test("a changed text is another key: it leaves a snapshot of its own and uses nothing of the first")
	func changedTextIsAnotherKey() throws {
		let store = PreludeStore()
		let one = TestTexts(units: ["core::Exception": "sub prelude-answer { 42 }"])
		let other = TestTexts(units: ["core::Exception": "sub prelude-answer { 43 }"])
		let first = try startAndRun(one, store: store, programs: ["prelude-answer()"])
		let second = try startAndRun(other, store: store, programs: ["prelude-answer()"])
		#expect(first.start == .published)
		#expect(second.start == .published, "\(second.description)")
		#expect(store.snapshotCount == 2)
		#expect(first.value(of: 0) == .some(.int(42)))
		#expect(second.value(of: 0) == .some(.int(43)))
		// The first key is still there, and still the first.
		let again = try startAndRun(one, store: store, programs: ["prelude-answer()"])
		#expect(again.start == .adopted, "\(again.description)")
		#expect(again.value(of: 0) == .some(.int(42)))
		#expect(store.snapshotCount == 2)
	}

	@Test("the modules that are run ahead of a use are part of the key: another text, or none, is another key")
	func parkedTextsAreInTheKey() throws {
		let store = PreludeStore()
		let plain = TestTexts()
		let withTest = TestTexts(modules: ["Test": parkedTestModule])
		let withOther = TestTexts(modules: ["Test": ownTestModule])
		#expect(try startAndRun(plain, store: store).start == .published)
		#expect(try startAndRun(withTest, store: store).start == .published)
		#expect(try startAndRun(withOther, store: store).start == .published)
		#expect(store.snapshotCount == 3)
		#expect(try startAndRun(withTest, store: store).start == .adopted)
		#expect(try startAndRun(plain, store: store).start == .adopted)
		#expect(store.snapshotCount == 3)
	}

	@Test("a runtime set up another way is another key")
	func anotherSetUpIsAnotherKey() throws {
		let store = PreludeStore()
		let texts = TestTexts(units: ["core::Exception": answerUnit])
		let plain = try startAndRun(texts, store: store, mode: .plain, programs: ["prelude-answer()"])
		let stress = try startAndRun(texts, store: store, mode: .stress, programs: ["prelude-answer()"])
		#expect(plain.start == .published)
		#expect(stress.start == .published, "\(stress.description)")
		#expect(store.snapshotCount == 2)
		#expect(stress.value(of: 0) == .some(.int(42)))
	}

	@Test("without a store the units are loaded from their source and no module is run ahead")
	func withoutAStore() throws {
		let texts = TestTexts(units: ["core::Exception": answerUnit], modules: ["Test": parkedTestModule])
		let report = try startAndRun(texts, store: nil, programs: ["prelude-answer()", "use Test; test-answer()"])
		#expect(report.start == .source, "\(report.description)")
		#expect(report.stateAfterStart == nil)
		#expect(report.namesAfterStart.isEmpty)
		#expect(report.startSays.isEmpty)
		#expect(report.value(of: 0) == .some(.int(42)))
		// The first use runs the module: its body, then its end.
		#expect(report.value(of: 1) == .some(.text("answer")), "\(report.programs.map(\.summary))")
		#expect(report.programs.count == 2)
		#expect(report.programs[1].says == [["Test body"], ["Test end"]])
		#expect(report.stateAfterPrograms == .loaded)
	}

	@Test("a store with as many keys as it keeps serves the next key from the source and leaves nothing")
	func theStoreIsFull() throws {
		let store = PreludeStore()
		#expect(PreludeStore.capacity == 4)
		var reports: [StartReport] = []
		for number in 1...5 {
			let texts = TestTexts(units: ["core::Sets": "sub variant { \(number) }"])
			reports.append(try startAndRun(texts, store: store, programs: ["variant()"]))
		}
		for number in 1...4 {
			#expect(reports[number - 1].start == .published, "key \(number): \(reports[number - 1].description)")
		}
		#expect(reports[4].start == .unpublished(.storeIsFull), "\(reports[4].description)")
		for number in 1...5 {
			#expect(reports[number - 1].value(of: 0) == .some(.int(Int64(number))), "key \(number)")
		}
		#expect(store.snapshotCount == 4)
		// The keys that are in the store go on being served; the fifth never is.
		let first = try startAndRun(TestTexts(units: ["core::Sets": "sub variant { 1 }"]), store: store, programs: ["variant()"])
		let fifth = try startAndRun(TestTexts(units: ["core::Sets": "sub variant { 5 }"]), store: store, programs: ["variant()"])
		#expect(first.start == .adopted, "\(first.description)")
		#expect(fifth.start == .unpublished(.storeIsFull), "\(fifth.description)")
		#expect(fifth.value(of: 0) == .some(.int(5)))
	}

	@Test("a unit that loads a module of the provider leaves no snapshot, and the key is not tried again")
	func moduleOutsideTheKey() throws {
		let store = PreludeStore()
		let texts = TestTexts(
			units: ["core::Types": "use Helper;"], modules: ["Helper": "unit module Helper;\nsub helped is export { 'helped' }"])
		let first = try startAndRun(texts, store: store)
		#expect(first.start == .unpublished(.moduleOutsideKey("Helper")), "\(first.description)")
		#expect(store.snapshotCount == 0)
		let second = try startAndRun(texts, store: store)
		#expect(second.start == .unpublished(.moduleOutsideKey("Helper")), "\(second.description)")
		#expect(store.snapshotCount == 0)
	}
}

// MARK: Units that fail

enum BrokenUnit: CaseIterable, Sendable, CustomTestStringConvertible {
	case dies
	case doesNotCompile
	case hasNoSource

	var testDescription: String {
		switch self {
		case .dies: return "dies"
		case .doesNotCompile: return "does not compile"
		case .hasNoSource: return "has no source"
		}
	}

	var texts: TestTexts {
		switch self {
		case .dies: return TestTexts(units: ["core::Types": "die 'the unit broke'"])
		case .doesNotCompile: return TestTexts(units: ["core::Types": "class {{{\n"])
		case .hasNoSource: return TestTexts(missingUnits: ["core::Lists"])
		}
	}
}

@Suite("Starting a runtime: units that fail")
struct PreludeStartFailureTests {
	@Test("the failure is the one loading without a store gives, and nothing is left in the store", arguments: BrokenUnit.allCases)
	func sameFailureAndNoSnapshot(_ broken: BrokenUnit) throws {
		let reference = try #require(try referenceFailure(broken.texts))
		let store = PreludeStore()
		let report = try startAndRun(broken.texts, store: store)
		let failure = try #require(report.startFailure, "\(report.description)")
		#expect(failure.unit == reference.unit)
		#expect(failure.problem == reference.problem)
		#expect(report.start == nil)
		#expect(store.snapshotCount == 0)
		// The key is free again: the same texts fail the same way.
		let again = try startAndRun(broken.texts, store: store)
		#expect(again.startFailure?.unit == reference.unit)
		#expect(again.startFailure?.problem == reference.problem)
		#expect(store.snapshotCount == 0)
		// And a good text is started and left as usual.
		let good = try startAndRun(TestTexts(units: ["core::Types": "sub prelude-answer { 42 }"]), store: store, programs: ["prelude-answer()"])
		#expect(good.start == .published, "\(good.description)")
		#expect(good.value(of: 0) == .some(.int(42)))
		#expect(store.snapshotCount == 1)
	}

	@Test("a unit with no source names itself, as loading without a store does")
	func missingSourceNamesTheUnit() throws {
		let report = try startAndRun(BrokenUnit.hasNoSource.texts, store: PreludeStore())
		#expect(report.startFailure?.unit == "core::Lists")
		#expect(report.startFailure?.problem == "no source")
	}
}

// MARK: The module that is run ahead of its use

@Suite("Starting a runtime: the module Test is parked")
struct PreludeStartParkedModuleTests {
	private static let texts = TestTexts(modules: ["Test": parkedTestModule])

	@Test("the body runs at the start, the record is out of sight, and its END block belongs only to programs that use it", arguments: HeapMode.allCases)
	func parkedUntilUsed(_ mode: HeapMode) throws {
		let store = PreludeStore()
		let programs = [
			"say 'plain'",
			"test-answer()",
			"use Test; test-answer()",
			"say 'plain again'",
			"use Test; 1",
		]
		let first = try startAndRun(Self.texts, store: store, mode: mode, programs: programs)
		let second = try startAndRun(Self.texts, store: store, mode: mode, programs: programs)
		#expect(first.start == .published, "\(first.description)")
		#expect(second.start == .adopted, "\(second.description)")
		let parked = ModuleState.parked(text: TextDigest(of: parkedTestModule), failure: nil)
		for report in [first, second] {
			#expect(report.stateAfterStart == parked, "\(String(describing: report.stateAfterStart))")
			#expect(report.namesAfterStart == ["Test"])
			#expect(report.programs.count == 5)
			guard report.programs.count == 5 else {
				continue
			}
			// No use, no end block, and no exports.
			#expect(report.programs[0].says == [["plain"]], "\(report.programs[0].summary)")
			let hidden = report.programs[1].failure
			#expect(hidden?.primary.typeName == "X::Undeclared::Symbols", "\(report.programs[1].summary)")
			// The first use takes the record over; the body does not run again.
			#expect(report.programs[2].value == .text("answer"), "\(report.programs[2].summary)")
			#expect(report.programs[2].says == [["Test end"]])
			// Every program that uses the module has the end block, once.
			#expect(report.programs[3].says == [["plain again"]])
			#expect(report.programs[4].says == [["Test end"]])
			#expect(report.stateAfterPrograms == .loaded)
		}
		// The body ran in the runtime that loaded the units, and in no other.
		#expect(first.startSays == [["Test body"]])
		#expect(second.startSays.isEmpty)
	}

	@Test("a module of the program under the same name wins, and the parked one neither runs again nor ends")
	func ownModuleWins() throws {
		let store = PreludeStore()
		let programs = [
			"use Test; own-answer()",
			"say 'plain'",
			"use Test; own-answer()",
			"use Test; test-answer()",
		]
		let files = ["/lib/Test.rakumod": ownTestModule]
		for _ in 0..<2 {
			let report = try startAndRun(Self.texts, store: store, files: files, modulePaths: ["/lib"], programs: programs)
			#expect(report.stateAfterStart == .parked(text: TextDigest(of: parkedTestModule), failure: nil))
			guard report.programs.count == 4 else {
				Issue.record("\(report.description)")
				continue
			}
			#expect(report.programs[0].value == .text("own"), "\(report.programs[0].summary)")
			#expect(report.programs[0].says == [["Own body"], ["Own end"]], "\(report.programs[0].summary)")
			#expect(report.programs[1].says == [["plain"]])
			#expect(report.programs[2].says == [["Own end"]])
			// What only the parked module exports is not there.
			#expect(report.programs[3].failure?.primary.typeName == "X::Undeclared::Symbols", "\(report.programs[3].summary)")
			#expect(report.stateAfterPrograms == .loaded)
		}
	}

	@Test("a module of the program with the same text as the parked one is the parked one: the body does not run again")
	func sameTextIsTheParkedModule() throws {
		let store = PreludeStore()
		let programs = ["use Test; test-answer()", "use Test; 1"]
		let files = ["/lib/Test.rakumod": parkedTestModule]
		for _ in 0..<2 {
			let report = try startAndRun(Self.texts, store: store, files: files, modulePaths: ["/lib"], programs: programs)
			guard report.programs.count == 2 else {
				Issue.record("\(report.description)")
				continue
			}
			#expect(report.programs[0].value == .text("answer"), "\(report.programs[0].summary)")
			#expect(report.programs[0].says == [["Test end"]])
			#expect(report.programs[1].says == [["Test end"]])
			#expect(report.stateAfterPrograms == .loaded)
		}
	}
}

// MARK: A parked module that fails

enum BrokenModule: CaseIterable, Sendable, CustomTestStringConvertible {
	case syntaxError
	case dies

	var testDescription: String {
		switch self {
		case .syntaxError: return "syntax error"
		case .dies: return "die in the body"
		}
	}

	var text: String {
		switch self {
		case .syntaxError: return "unit module Test;\nclass {{{\n"
		case .dies: return "unit module Test;\ndie 'body broke'\n"
		}
	}
}

@Suite("Starting a runtime: a parked module that fails")
struct PreludeStartBrokenModuleTests {
	@Test("the start succeeds, and a use fails the way it fails without a store, the first time and the next", arguments: BrokenModule.allCases)
	func sameFailureAtTheUse(_ broken: BrokenModule) throws {
		let texts = TestTexts(modules: ["Test": broken.text])
		let programs = ["use Test; 1", "use Test; 1"]
		let parked = try startAndRun(texts, store: PreludeStore(), programs: programs)
		let source = try startAndRun(texts, store: nil, programs: programs)
		#expect(parked.start == .published, "\(parked.description)")
		#expect(source.start == .source)
		guard case .parked(let digest, let message)? = parked.stateAfterStart else {
			Issue.record("the module is not parked: \(String(describing: parked.stateAfterStart))")
			return
		}
		#expect(digest == TextDigest(of: broken.text))
		#expect(message != nil)
		#expect(parked.programs.count == 2 && source.programs.count == 2)
		guard parked.programs.count == 2, source.programs.count == 2 else {
			return
		}
		for index in 0..<2 {
			let withSnapshot = parked.programs[index].failure
			let withoutSnapshot = source.programs[index].failure
			#expect(withSnapshot != nil, "use \(index): \(parked.programs[index].summary)")
			#expect(withoutSnapshot != nil, "use \(index): \(source.programs[index].summary)")
			#expect(withSnapshot?.primary.typeName == withoutSnapshot?.primary.typeName, "use \(index)")
			#expect(withSnapshot?.primary.message == withoutSnapshot?.primary.message, "use \(index)")
			#expect(withSnapshot?.primary.line == withoutSnapshot?.primary.line, "use \(index)")
		}
		if case .failed? = parked.stateAfterPrograms {
		} else {
			Issue.record("the module did not end as failed: \(String(describing: parked.stateAfterPrograms))")
		}
	}

	// A known difference: a module that calls `exit` in its body ends the
	// program that uses it first when it is run at the use. Run ahead of the
	// use, the exit has no program to end, so the use fails with a message,
	// the way the second use of such a module fails either way.
	@Test("exit in the body: run ahead of the use it is a failure of the use; run at the use it ends the program")
	func exitInTheBody() throws {
		let text = "unit module Test;\nexit(3)\n"
		let texts = TestTexts(modules: ["Test": text])
		let programs = ["use Test; 1", "use Test; 1", "say 'later'"]
		let parked = try startAndRun(texts, store: PreludeStore(), programs: programs)
		let source = try startAndRun(texts, store: nil, programs: programs)
		#expect(parked.start == .published, "\(parked.description)")
		let message = "ended the program while it was loaded"
		guard parked.programs.count == 3, source.programs.count == 3 else {
			Issue.record("\(parked.description) / \(source.description)")
			return
		}
		// Run ahead of the use: the start is no program, and the use fails.
		#expect(parked.programs[0].failure?.primary.message.contains(message) == true, "\(parked.programs[0].summary)")
		#expect(parked.programs[1].failure?.primary.message.contains(message) == true, "\(parked.programs[1].summary)")
		// Run at the use: the first use ends the program, the second fails.
		#expect(source.programs[0].failure == nil, "\(source.programs[0].summary)")
		#expect(source.programs[1].failure?.primary.message.contains(message) == true, "\(source.programs[1].summary)")
		// Nothing of it is left for the program after.
		#expect(parked.programs[2].says == [["later"]])
		#expect(source.programs[2].says == [["later"]])
	}
}

// MARK: Threads

// What one thread of a test saw, as plain values.
struct ThreadStart: Sendable {
	var start: PreludeStart?
	var failure: String?
	var value: ShownValue?
}

private final class Gathered<Item: Sendable>: @unchecked Sendable {
	private let lock = NSLock()
	private var items: [Item?]

	init(count: Int) {
		items = Array(repeating: nil, count: count)
	}

	func store(_ item: Item, at index: Int) {
		lock.lock()
		items[index] = item
		lock.unlock()
	}

	func values() -> [Item] {
		lock.lock()
		defer { lock.unlock() }
		var result: [Item] = []
		for item in items {
			guard let item else {
				fatalError("a thread of the test ended without a result")
			}
			result.append(item)
		}
		return result
	}
}

// Runs a body on several threads that start together, each with a stack
// large enough to compile on, and waits for all of them.
func runOnThreads<Item: Sendable>(_ count: Int, _ body: @escaping @Sendable (Int) -> Item) -> [Item] {
	let ready = DispatchSemaphore(value: 0)
	let go = DispatchSemaphore(value: 0)
	let finished = DispatchSemaphore(value: 0)
	let gathered = Gathered<Item>(count: count)
	for index in 0..<count {
		let thread = Thread {
			ready.signal()
			go.wait()
			gathered.store(body(index), at: index)
			finished.signal()
		}
		thread.stackSize = 64 << 20
		thread.start()
	}
	for _ in 0..<count {
		ready.wait()
	}
	for _ in 0..<count {
		go.signal()
	}
	for _ in 0..<count {
		finished.wait()
	}
	return gathered.values()
}

// Starts a runtime on the calling thread, whatever comes of it, and runs
// `prelude-answer()` in it.
private func startForThread(_ texts: TestTexts, store: PreludeStore, mode: HeapMode, counter: RunCount) -> ThreadStart {
	do {
		let recorder = CallRecorder()
		var runtime = try makeStartRuntime(mode, recorder: recorder, counter: counter)
		let report = startAndRun(
			&runtime, recorder: recorder, texts: texts, store: store, files: [:], modulePaths: [],
			programs: ["prelude-answer()"])
		return ThreadStart(
			start: report.start, failure: report.startFailure.map { "\($0.unit): \($0.problem)" } ?? report.startError,
			value: report.value(of: 0))
	} catch {
		return ThreadStart(start: nil, failure: "the runtime could not be made: \(error)", value: nil)
	}
}

@Suite("Starting a runtime: threads that ask the same store")
struct PreludeStartThreadTests {
	private static let threadCount = 8

	@Test(
		"eight threads on an empty store: one loads the source and leaves the snapshot, the others take it over, and the unit runs once",
		.timeLimit(.minutes(2)), arguments: HeapMode.allCases)
	func oneBuildsTheOthersAdopt(_ mode: HeapMode) throws {
		let store = PreludeStore()
		let counter = RunCount()
		let texts = TestTexts(units: ["core::Exception": "count-run();\nsub prelude-answer { 42 }"])
		let results = runOnThreads(Self.threadCount) { _ in
			startForThread(texts, store: store, mode: mode, counter: counter)
		}
		var published = 0
		var adopted = 0
		for result in results {
			#expect(result.failure == nil, "\(result.failure ?? "")")
			#expect(result.value == .some(.int(42)), "\(String(describing: result.start))")
			switch result.start {
			case .published?: published += 1
			case .adopted?: adopted += 1
			default: Issue.record("another way of starting: \(String(describing: result.start))")
			}
		}
		#expect(published == 1)
		#expect(adopted == Self.threadCount - 1)
		#expect(counter.count == 1, "the unit ran \(counter.count) times")
		#expect(store.snapshotCount == 1)
	}

	@Test("eight threads on an empty store with a unit that fails: every one gets the failure and none waits for ever", .timeLimit(.minutes(2)))
	func everyoneGetsTheFailure() throws {
		let store = PreludeStore()
		let counter = RunCount()
		let texts = TestTexts(units: ["core::Exception": "count-run();\ndie 'the unit broke'"])
		let results = runOnThreads(Self.threadCount) { _ in
			startForThread(texts, store: store, mode: .plain, counter: counter)
		}
		for result in results {
			#expect(result.start == nil, "\(String(describing: result.start))")
			#expect(result.failure == "core::Exception: the unit broke", "\(result.failure ?? "-")")
		}
		#expect(store.snapshotCount == 0)
		// Every thread tried the unit by itself; none relied on another's try.
		#expect(counter.count >= 1)
		// The key is free: a good text starts normally afterwards.
		let good = try startAndRun(TestTexts(units: ["core::Exception": "sub prelude-answer { 42 }"]), store: store, programs: ["prelude-answer()"])
		#expect(good.start == .published, "\(good.description)")
	}
}
