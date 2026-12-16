// Probes of the state a runtime starts out with, set up as the interpreter
// sets it up: the core, the built-in library and the routines that compile
// text (`Runtime()`, `installBuiltins`, `installEval`).
//
// The baseline digest has to be the same in every start of the process, or
// a snapshot kept from one start fits no later one. Three probes:
//
// - in the process: two runtimes made one after the other and two made at
//   the same time on two threads have equal baselines;
// - between processes: when the environment variable
//   `RAKUKIT_BASELINE_DIGEST_FILE` names a file, the first probe writes the
//   text of its digest there, and two runs of the test process can be
//   compared byte for byte; without the variable nothing is written;
// - the prelude: two loads of the core prelude from its sources give equal
//   states. This one is not required of the library for a snapshot to work
//   (a snapshot is one state, not two loads), so a difference is recorded
//   as a known issue and does not fail the run; the message names what
//   differs.
//
// This target imports the modules the interpreter is made of directly,
// because it is the only one that has all of them.

import Foundation
import RakuKitBuiltins
import RakuKitCompiler
import RakuKitCore
import RakuKitPrelude
import Testing

/// The environment variable that names the file the baseline digest is
/// written to.
private let baselineDigestFileVariable = "RAKUKIT_BASELINE_DIGEST_FILE"

// MARK: Helpers

// A runtime as far as the interpreter sets it up before the prelude.
private func makeStartupRuntime() throws -> Runtime {
	var runtime = try Runtime()
	installBuiltins(into: &runtime)
	Compiler.installEval(into: &runtime)
	return runtime
}

// Says where the states of two runtimes differ; the empty string when they
// do not.
private func startupDifferenceReport(_ first: borrowing Runtime, _ second: borrowing Runtime) -> String {
	let firstDigest = first.stateDigest()
	let secondDigest = second.stateDigest()
	let sections = firstDigest.differingSections(from: secondDigest)
	if sections.isEmpty {
		return ""
	}
	var lines = ["differing sections: \(sections.joined(separator: ", "))"]
	if let difference = first.firstHeapDifference(from: second) {
		lines.append(
			"first differing heap cell at granule \(difference.granule): "
				+ "\(difference.typeName) \(difference.text ?? "-") against \(difference.otherTypeName) \(difference.otherText ?? "-")"
		)
	}
	if sections.contains("symbols") {
		var index = 1
		while index <= min(first.symbols.count, second.symbols.count) {
			let left = first.symbols.name(of: Symbol(id: UInt32(index)))
			let right = second.symbols.name(of: Symbol(id: UInt32(index)))
			if left != right {
				lines.append("first differing symbol \(index): \(left) against \(right)")
				break
			}
			index += 1
		}
		lines.append("symbol counts \(first.symbols.count) and \(second.symbols.count)")
	}
	if sections.contains("natives") {
		var index = 0
		while index < min(first.natives.count, second.natives.count) {
			let left = first.natives.name(of: NativeID(raw: UInt32(index)))
			let right = second.natives.name(of: NativeID(raw: UInt32(index)))
			if left != right {
				lines.append("first differing native \(index): \(left) against \(right)")
				break
			}
			index += 1
		}
		lines.append("native counts \(first.natives.count) and \(second.natives.count)")
	}
	if sections.contains("types") {
		let left = first.types.namedTypes
		let right = second.types.namedTypes
		var index = 0
		while index < min(left.count, right.count) {
			if left[index].name != right[index].name {
				lines.append("first differing type \(index): \(left[index].name) against \(right[index].name)")
				break
			}
			index += 1
		}
		lines.append("type counts \(left.count) and \(right.count)")
	}
	lines.append("digest of the first:\n\(firstDigest.description)")
	lines.append("digest of the second:\n\(secondDigest.description)")
	return lines.joined(separator: "\n")
}

// The source of a prelude module: the file under its name in the resources
// of the prelude, `::` in the name standing for a directory separator.
private func preludeModule(_ name: String) -> ModuleSource? {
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

private final class StartupBox<Output: Sendable>: @unchecked Sendable {
	var result: Result<Output, any Error>?
}

// Runs a body on a thread with the stack the interpreter gives its own,
// because compiling takes a deep stack, and waits for it.
private func onInterpreterStack<Output: Sendable>(_ body: @escaping @Sendable () throws -> Output) throws -> Output {
	let box = StartupBox<Output>()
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

private final class StartupResults: @unchecked Sendable {
	private let lock = NSLock()
	private var slots: [Result<StateDigest, any Error>?] = [nil, nil]

	func store(_ result: Result<StateDigest, any Error>, at index: Int) {
		lock.lock()
		slots[index] = result
		lock.unlock()
	}

	func values() throws -> [StateDigest] {
		lock.lock()
		let taken = slots
		lock.unlock()
		var digests: [StateDigest] = []
		for slot in taken {
			guard let slot else {
				fatalError("a thread of the test ended without a result")
			}
			digests.append(try slot.get())
		}
		return digests
	}
}

// MARK: Probes

@Suite("Startup state")
struct StartupStateProbeTests {
	/// In the process, one runtime after the other; also the probe between
	/// processes.
	@Test func twoRuntimesMadeInTurnStartOutTheSameAndTheDigestCanBeWritten() throws {
		let first = try makeStartupRuntime()
		let second = try makeStartupRuntime()
		let firstBaseline = first.captureBaseline()
		let secondBaseline = second.captureBaseline()
		let equal = firstBaseline == secondBaseline
		let report = startupDifferenceReport(first, second)
		#expect(report.isEmpty, "\(report)")
		#expect(equal)
		// The text for the comparison between two runs of the process.
		if let path = ProcessInfo.processInfo.environment[baselineDigestFileVariable], !path.isEmpty {
			let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
			try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
			try (firstBaseline.digest.description + "\n").write(toFile: path, atomically: true, encoding: .utf8)
		}
	}

	@Test func aRuntimeMadeAfterAnotherWasDestroyedStartsOutTheSame() throws {
		let firstDigest: StateDigest
		do {
			let first = try makeStartupRuntime()
			firstDigest = first.captureBaseline().digest
		}
		let second = try makeStartupRuntime()
		let secondDigest = second.captureBaseline().digest
		let sections = firstDigest.differingSections(from: secondDigest)
		#expect(sections.isEmpty, "differing sections: \(sections)\n\(firstDigest.description)\n\(secondDigest.description)")
	}

	/// In the process, two runtimes on two threads at the same time.
	@Test func runtimesMadeAtTheSameTimeOnTwoThreadsStartOutTheSame() throws {
		let ready = DispatchSemaphore(value: 0)
		let start = DispatchSemaphore(value: 0)
		let finished = DispatchSemaphore(value: 0)
		let results = StartupResults()
		for index in 0..<2 {
			let thread = Thread {
				ready.signal()
				start.wait()
				let outcome = Result<StateDigest, any Error> {
					let runtime = try makeStartupRuntime()
					return runtime.captureBaseline().digest
				}
				results.store(outcome, at: index)
				finished.signal()
			}
			thread.stackSize = 64 << 20
			thread.start()
		}
		ready.wait()
		ready.wait()
		start.signal()
		start.signal()
		finished.wait()
		finished.wait()
		let digests = try results.values()
		let sections = digests[0].differingSections(from: digests[1])
		#expect(sections.isEmpty, "differing sections: \(sections)\n\(digests[0].description)\n\(digests[1].description)")
	}

	/// Two loads of the core prelude from its sources. A difference is
	/// recorded as a known issue: it does not stop a snapshot from
	/// working, but it shows that the generation of the prelude is not
	/// repeatable, and the message says where (it also goes to the output
	/// of the test).
	@Test func twoLoadsOfThePreludeFromSourceGiveEqualStates() throws {
		let report = try onInterpreterStack { () throws -> String in
			var first = try makeStartupRuntime()
			try Compiler.loadCorePrelude(into: &first, modules: preludeModule)
			first.heap.collect()
			var second = try makeStartupRuntime()
			try Compiler.loadCorePrelude(into: &second, modules: preludeModule)
			second.heap.collect()
			return startupDifferenceReport(first, second)
		}
		if !report.isEmpty {
			print("two loads of the prelude differ:\n\(report)")
		}
		withKnownIssue("generation of the prelude may not be repeatable", isIntermittent: true) {
			#expect(report.isEmpty, "\(report)")
		}
	}
}
