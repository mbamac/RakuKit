// Tests of what a host sees of starting an interpreter from a snapshot: the
// module `Test` starts every program anew and its end block belongs only to
// programs that say `use Test`, a module of the program under that name
// wins over the library's, the host can have it imported for every program,
// interpreters on several threads agree, and the tool gives the same output,
// error output and exit code whether snapshots are used or turned off.
//
// The interpreters of these tests use the store of the process, as every
// interpreter does; what is compared is what programs do.

import Foundation
import RakuKit
import RakuKitPrelude
import Testing

// MARK: Helpers

private func snapshotConfiguration(paths: [String] = [], preloaded: [String] = []) -> Interpreter.Configuration {
	var configuration = Interpreter.Configuration()
	configuration.modulePaths = paths
	configuration.preloadedModules = preloaded
	return configuration
}

private final class SnapshotGathered<Item: Sendable>: @unchecked Sendable {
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

// MARK: The module Test and the programs of one interpreter

@Suite("Interpreters from a snapshot: the module Test")
struct PreludeSnapshotTestModuleTests {
	@Test("every program that says use Test starts with a plan and a count of its own")
	func everyProgramStartsAnew() throws {
		let host = try CollectedInterpreter()
		let program = "use Test; plan 1; ok 1, 'a'"
		_ = try host.evaluate(program)
		_ = try host.evaluate(program)
		#expect(host.output.lines == ["1..1", "ok 1 - a", "1..1", "ok 1 - a"], "\(host.output.lines)")
		#expect(host.errors.lines.isEmpty, "\(host.errors.lines)")
	}

	@Test("a program that does not say use Test gets nothing of the module, before or after one that does")
	func noEndBlockWithoutUse() throws {
		let host = try CollectedInterpreter()
		_ = host.interpreter.run("say 'before'")
		_ = host.interpreter.run("use Test; plan 1; ok 1, 'a'")
		_ = host.interpreter.run("say 'after'")
		_ = host.interpreter.run("use Test; plan 1; ok 1, 'b'")
		_ = host.interpreter.run("say 'last'")
		let expected = ["before", "1..1", "ok 1 - a", "after", "1..1", "ok 1 - b", "last"]
		#expect(host.output.lines == expected, "\(host.output.lines)")
		#expect(host.errors.lines.isEmpty, "\(host.errors.lines)")
	}

	@Test("a failed test does not count against the next program, and a program that does not compile does not spoil the next one")
	func failureDoesNotCarryOver() throws {
		let host = try CollectedInterpreter()
		let first = host.interpreter.run("use Test; plan 1; ok 0, 'bad'")
		let broken = host.interpreter.run("use Test; plan 1; ok 1, 'never' +")
		let second = host.interpreter.run("use Test; plan 1; ok 1, 'good'")
		#expect(first.exitStatus == 1, "\(first)")
		#expect(broken.error != nil)
		#expect(second.exitStatus == nil || second.exitStatus == 0, "\(second)")
		#expect(host.output.lines.suffix(2) == ["1..1", "ok 1 - good"], "\(host.output.lines)")
	}

	@Test("a module Test of a directory of the host wins over the one of the library, and only its end block runs")
	func directoryModuleWins() throws {
		let directory = try ModuleDirectory()
		try directory.write(
			"Test.rakumod", "unit module Test;\nsay 'own body';\nsub which-test is export { 'mine' }\nEND { say 'own end' }")
		let host = try CollectedInterpreter(configuration: snapshotConfiguration(paths: [directory.path]))
		_ = host.interpreter.run("say 'before'")
		#expect(try host.evaluate("use Test; which-test()").string == "mine")
		_ = host.interpreter.run("say 'after'")
		_ = host.interpreter.run("use Test; 1")
		#expect(host.output.lines == ["before", "own body", "own end", "after", "own end"], "\(host.output.lines)")
	}

	@Test("a copy of the module of the library in a directory of the host does what the library's does")
	func copyOfTheLibraryModule() throws {
		let text = try String(contentsOf: preludeResourcesDirectory.appending(path: "Test.rakumod"), encoding: .utf8)
		let directory = try ModuleDirectory()
		try directory.write("Test.rakumod", text)
		let program = "use Test; plan 2; ok 1, 'a'; is 2 + 3, 5, 'b'"
		let plain = try CollectedInterpreter()
		let copied = try CollectedInterpreter(configuration: snapshotConfiguration(paths: [directory.path]))
		let plainResults = [plain.interpreter.run(program), plain.interpreter.run(program)]
		let copiedResults = [copied.interpreter.run(program), copied.interpreter.run(program)]
		#expect(plainResults == copiedResults, "\(plainResults) \(copiedResults)")
		#expect(copied.output.lines == plain.output.lines, "\(copied.output.lines)")
		#expect(copied.errors.lines == plain.errors.lines, "\(copied.errors.lines)")
		let once = ["1..2", "ok 1 - a", "ok 2 - b"]
		#expect(plain.output.lines == once + once, "\(plain.output.lines)")
	}

	@Test("the module the host has every program import is the one of the library, and every program has its own plan")
	func preloadedModule() throws {
		let host = try CollectedInterpreter(configuration: snapshotConfiguration(preloaded: ["Test"]))
		_ = host.interpreter.run("plan 1; ok 1, 'pre'")
		_ = host.interpreter.run("say 'plain'")
		_ = host.interpreter.run("plan 1; ok 1, 'again'")
		#expect(host.output.lines == ["1..1", "ok 1 - pre", "plain", "1..1", "ok 1 - again"], "\(host.output.lines)")
		#expect(host.errors.lines.isEmpty, "\(host.errors.lines)")
	}
}

// MARK: Interpreters on several threads

struct ThreadedOutcome: Equatable, Sendable {
	var lines: [String]
	var errors: [String]
	var exitStatus: Int?
	var value: Int?
	var problem: String?
}

@Suite("Interpreters from a snapshot: several threads")
struct PreludeSnapshotThreadTests {
	@Test("eight interpreters made and used on eight threads give the same results", .timeLimit(.minutes(5)))
	func eightThreads() throws {
		let count = 8
		let gathered = SnapshotGathered<ThreadedOutcome>(count: count)
		let finished = DispatchSemaphore(value: 0)
		for index in 0..<count {
			let thread = Thread {
				let outcome: ThreadedOutcome
				do {
					let host = try CollectedInterpreter()
					let result = host.interpreter.run("use Test;\nplan 2;\nok 1, 'a';\nis 2 + 3, 5, 'b';\n")
					let value = try host.evaluate("[+] 1..10").int
					outcome = ThreadedOutcome(
						lines: host.output.lines, errors: host.errors.lines, exitStatus: result.exitStatus, value: value,
						problem: result.error.map { String(describing: $0) })
				} catch {
					outcome = ThreadedOutcome(lines: [], errors: [], exitStatus: nil, value: nil, problem: String(describing: error))
				}
				gathered.store(outcome, at: index)
				finished.signal()
			}
			thread.start()
		}
		for _ in 0..<count {
			finished.wait()
		}
		let outcomes = gathered.values()
		let expected = ThreadedOutcome(
			lines: ["1..2", "ok 1 - a", "ok 2 - b"], errors: [], exitStatus: nil, value: 55, problem: nil)
		for (index, outcome) in outcomes.enumerated() {
			// A program that ends without `exit` has no status; one of the
			// Test module that passed has none or 0.
			var seen = outcome
			if seen.exitStatus == 0 {
				seen.exitStatus = nil
			}
			#expect(seen == expected, "thread \(index): \(outcome)")
		}
	}
}

// MARK: The tool

struct ToolRunReport: Equatable {
	var output: String
	var errors: String
	var status: Int32
}

// The switch that turns snapshots off for the whole process, as the tool
// reads it from its environment.
enum SnapshotSwitch: CaseIterable, Sendable, CustomTestStringConvertible {
	case unset
	case off
	case zero

	var value: String? {
		switch self {
		case .unset: return nil
		case .off: return "off"
		case .zero: return "0"
		}
	}

	var testDescription: String {
		switch self {
		case .unset: return "snapshots on"
		case .off: return "RAKUKIT_PRELUDE_SNAPSHOT=off"
		case .zero: return "RAKUKIT_PRELUDE_SNAPSHOT=0"
		}
	}
}

private func runToolReport(_ arguments: [String], _ snapshots: SnapshotSwitch) throws -> ToolRunReport? {
	guard let tool = locateTool() else {
		return nil
	}
	let sandbox = try ToolSandbox()
	var environment: [String: String] = [:]
	if let value = snapshots.value {
		environment["RAKUKIT_PRELUDE_SNAPSHOT"] = value
	}
	guard let result = try runTool(tool, arguments, in: sandbox, environment: environment) else {
		return nil
	}
	return ToolRunReport(output: result.standardOutput, errors: result.standardError, status: result.status)
}

struct ToolProgram: Sendable, CustomTestStringConvertible {
	var label: String
	var code: String
	var output: String
	// Parts the standard error holds; none means it is empty.
	var errorParts: [String]
	var status: Int32

	var testDescription: String {
		label
	}
}

private let toolPrograms = [
	ToolProgram(label: "a plain program", code: "say 'plain'", output: "plain\n", errorParts: [], status: 0),
	ToolProgram(
		label: "a program with the Test module", code: "use Test; plan 2; ok 1, 'a'; ok 1, 'b'",
		output: "1..2\nok 1 - a\nok 2 - b\n", errorParts: [], status: 0),
	ToolProgram(
		label: "a program with a failed test", code: "use Test; plan 1; ok 0, 'a'", output: "1..1\nnot ok 1 - a\n",
		errorParts: ["# Failed test 'a'"], status: 1),
	ToolProgram(label: "a program that dies", code: "sub g { die 'boom' }; g()", output: "", errorParts: ["boom"], status: 1),
]

@Suite("The command-line tool: snapshots of started runtimes")
struct PreludeSnapshotToolTests {
	@Test("the output, the error output and the exit code are the same with snapshots on and turned off", .timeLimit(.minutes(5)), arguments: toolPrograms)
	func sameWithAndWithoutSnapshots(_ program: ToolProgram) throws {
		var reports: [(SnapshotSwitch, ToolRunReport)] = []
		for snapshots in SnapshotSwitch.allCases {
			guard let report = try runToolReport(["-e", program.code], snapshots) else {
				return
			}
			reports.append((snapshots, report))
		}
		for (snapshots, report) in reports {
			#expect(report.output == program.output, "\(snapshots.testDescription): \(report.output.debugDescription)")
			#expect(report.status == program.status, "\(snapshots.testDescription): \(report.status)")
			if program.errorParts.isEmpty {
				#expect(report.errors.isEmpty, "\(snapshots.testDescription): \(report.errors.debugDescription)")
			}
			for part in program.errorParts {
				#expect(report.errors.contains(part), "\(snapshots.testDescription): \(report.errors.debugDescription)")
			}
		}
		let first = reports[0].1
		for (snapshots, report) in reports.dropFirst() {
			#expect(report == first, "\(snapshots.testDescription) against snapshots on")
		}
	}
}
