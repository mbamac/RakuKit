// Tests that the state a runtime starts out with does not depend on when or
// where it was made: two runtimes set up the same way (the core and the
// built-in library) have the same baseline, whether they are made one after
// the other, one after another was destroyed, or at the same time on two
// threads.
//
// A snapshot is placed only into a runtime whose baseline equals that of
// the runtime it came from, so a baseline that varies from one start to the
// next makes every snapshot useless. When the digests differ, the failure
// message names the parts that differ and the first cell of the heap.
//
// The same check with the routines that compile text added, and across
// two runs of the process, is in the tests of the library module.

import Foundation
import RakuKitBuiltins
import RakuKitCore
import Testing

// A runtime set up as a host sets one up, without the parts that need the
// compiler.
private func makeStartupRuntime() throws -> Runtime {
	var runtime = try Runtime()
	installBuiltins(into: &runtime)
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

// Runs a body on a thread of its own with room for a runtime to be set up,
// and waits for it.
private final class StartupBox<Output: Sendable>: @unchecked Sendable {
	var result: Result<Output, any Error>?
}

private func onStartupThread<Output: Sendable>(_ body: @escaping @Sendable () throws -> Output) throws -> Output {
	let box = StartupBox<Output>()
	let finished = DispatchSemaphore(value: 0)
	let thread = Thread {
		box.result = Result { try body() }
		finished.signal()
	}
	thread.stackSize = 64 << 20
	thread.start()
	finished.wait()
	guard let result = box.result else {
		fatalError("the thread of the test ended without a result")
	}
	return try result.get()
}

@Suite("Startup repeatability")
struct StartupRepeatabilityTests {
	@Test func twoRuntimesAliveAtTheSameTimeStartOutTheSame() throws {
		let first = try makeStartupRuntime()
		let second = try makeStartupRuntime()
		let firstBaseline = first.captureBaseline()
		let secondBaseline = second.captureBaseline()
		let equal = firstBaseline == secondBaseline
		let report = startupDifferenceReport(first, second)
		#expect(report.isEmpty, "\(report)")
		#expect(equal)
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

	@Test func theBaselineDoesNotChangeWithTheRuntimesMadeBefore() throws {
		var digests: [StateDigest] = []
		var round = 0
		while round < 4 {
			let runtime = try makeStartupRuntime()
			digests.append(runtime.captureBaseline().digest)
			round += 1
		}
		for digest in digests {
			let sections = digest.differingSections(from: digests[0])
			#expect(sections.isEmpty, "differing sections: \(sections)\n\(digests[0].description)\n\(digest.description)")
		}
	}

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

	@Test func aRuntimeMadeOnAnotherThreadStartsOutLikeOneMadeHere() throws {
		let here = try makeStartupRuntime()
		let hereDigest = here.captureBaseline().digest
		let there = try onStartupThread { () throws -> StateDigest in
			let runtime = try makeStartupRuntime()
			return runtime.captureBaseline().digest
		}
		let sections = hereDigest.differingSections(from: there)
		#expect(sections.isEmpty, "differing sections: \(sections)\n\(hereDigest.description)\n\(there.description)")
	}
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
