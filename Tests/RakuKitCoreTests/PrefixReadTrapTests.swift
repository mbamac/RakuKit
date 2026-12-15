// Tests of the trap for readers of a list that is not whole
// (`HeapConfiguration.trapsPrefixReads`, the variable `RAKUKIT_LAZY_TRAP`).
//
// The positive control of the trap: without it a run with the variable set
// that finds nothing would prove nothing. Each check runs in a process of
// its own, so that the variable never leaks into the runtimes of other tests
// that run at the same time, and so that the trap, which ends the process,
// can be seen.

import Foundation
import RakuKitCore
import Testing

@Suite("The trap for readers of a list that is not whole")
struct PrefixReadTrapTests {
	@Test("the variable turns the trap on, and a value of 0 or none leaves it off")
	func environmentVariable() async {
		await #expect(processExitsWith: .success) {
			// The stress mode turns the trap on by itself; a run of the
			// tests under stress must not decide what is checked here.
			unsetenv(HeapConfiguration.stressEnvironmentVariable)
			setenv(HeapConfiguration.prefixTrapEnvironmentVariable, "1", 1)
			precondition(HeapConfiguration.fromEnvironment().trapsPrefixReads)
			setenv(HeapConfiguration.prefixTrapEnvironmentVariable, "0", 1)
			precondition(!HeapConfiguration.fromEnvironment().trapsPrefixReads)
			unsetenv(HeapConfiguration.prefixTrapEnvironmentVariable)
			precondition(!HeapConfiguration.fromEnvironment().trapsPrefixReads)
		}
	}

	@Test("the stress mode turns the trap on")
	func stressTurnsItOn() {
		#expect(HeapConfiguration.stress.trapsPrefixReads)
		#expect(!HeapConfiguration().trapsPrefixReads)
	}

	// A reader of the count of a list with a part that is not computed ends
	// the process; only a debug build looks at the trap.
	#if DEBUG
	@Test("a reader of the count of a list that is not whole ends the process")
	func readerOfTheCountEndsTheProcess() async {
		await #expect(processExitsWith: .failure) {
			var configuration = HeapConfiguration()
			configuration.trapsPrefixReads = true
			var task = TaskConfiguration()
			task.registerCapacity = 1 << 14
			task.frameCapacity = 1 << 10
			task.backtrackCapacity = 1 << 10
			var runtime = try Runtime(configuration: configuration, task: task)
			let source = runtime.makeRange(min: 1, max: nil)
			let list = try runtime.makeLazyList(from: source)
			_ = runtime.heap.listCount(list.ref)
		}
	}

	@Test("a reader that asks for the computed elements does not end the process")
	func readerOfTheComputedElementsPasses() async {
		await #expect(processExitsWith: .success) {
			var configuration = HeapConfiguration()
			configuration.trapsPrefixReads = true
			var task = TaskConfiguration()
			task.registerCapacity = 1 << 14
			task.frameCapacity = 1 << 10
			task.backtrackCapacity = 1 << 10
			var runtime = try Runtime(configuration: configuration, task: task)
			let source = runtime.makeRange(min: 1, max: nil)
			let list = try runtime.makeLazyList(from: source)
			precondition(runtime.heap.reifiedCount(list.ref) == 0)
		}
	}

	@Test("without the trap the same read passes")
	func readerPassesWithoutTheTrap() async {
		await #expect(processExitsWith: .success) {
			var task = TaskConfiguration()
			task.registerCapacity = 1 << 14
			task.frameCapacity = 1 << 10
			task.backtrackCapacity = 1 << 10
			var runtime = try Runtime(configuration: HeapConfiguration(), task: task)
			let source = runtime.makeRange(min: 1, max: nil)
			let list = try runtime.makeLazyList(from: source)
			_ = runtime.heap.listCount(list.ref)
		}
	}
	#endif
}
