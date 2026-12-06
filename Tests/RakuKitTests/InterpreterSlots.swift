// A limit on how many interpreters work at the same time in the tests of this
// target.
//
// Every interpreter runs on a thread of its own, outside the pool that runs
// the tests, so the number of workers of the test runner does not bound the
// processor time the tests take. A slot is taken when an interpreter is made
// and given back when it is released; the tool run as a process takes one for
// the length of the run.
//
// The limit is 4 and can be changed with the environment variable
// `RAKUKIT_TEST_INTERPRETERS`, a whole number of at least 1; anything else
// leaves it at 4.
//
// The type `Interpreter` below stands in for the one of the library in every
// file of this target, so a test that writes `Interpreter()` takes a slot
// without being changed. A test that needs two interpreters at once makes
// the second one with `sharingSlotWith:`: both then hold a single slot, and
// the test cannot wait for itself.
//
// There are two pools of slots, because one pool deadlocks. A synchronous
// test waits for a slot on a semaphore and so keeps its thread of the test
// pool; an asynchronous test holds its slot across `await`s and needs a
// free thread of that pool to go on and give the slot back. When every thread
// is stopped on the semaphore, no asynchronous test can finish, and none of
// the slots it holds is ever freed. Hence:
//
// - the synchronous pool is a semaphore, as before, with the limit minus
//   one slots;
// - the asynchronous pool has one slot, taken without stopping a thread
//   (`AsyncSlotGate` suspends the waiting test), by the `async` form of the
//   initializers: a test written as `async` must make its interpreters with
//   `try await`.
//
// Together the pools give the limit (3 + 1 by default). With a limit of 1
// the pools cannot be split, so each keeps one slot and up to 2 interpreters
// work at once; that is the only case in which the limit is exceeded. At
// least one thread of the test pool stays free for an asynchronous test as
// long as the synchronous holders finish on their own, which they do.

import Dispatch
import Foundation
import RakuKit

enum InterpreterLimit {
	/// The number of interpreters that may work at once.
	static let permits: Int = {
		let fallback = 4
		guard let text = ProcessInfo.processInfo.environment["RAKUKIT_TEST_INTERPRETERS"],
			let number = Int(text), number >= 1
		else {
			return fallback
		}
		return number
	}()

	/// The slots of the synchronous pool: all but the one of the asynchronous
	/// pool, and at least one.
	static let synchronousPermits = max(1, permits - 1)

	/// The synchronous pool.
	static let semaphore = DispatchSemaphore(value: synchronousPermits)

	/// The asynchronous pool, of one slot.
	static let asynchronousGate = AsyncSlotGate(permits: 1)

	/// Runs a body while holding a slot.
	static func withSlot<Result>(_ body: () throws -> Result) rethrows -> Result {
		semaphore.wait()
		defer { semaphore.signal() }
		return try body()
	}
}

/// A counting gate whose waiters are suspended, not blocked, so that a task
/// waiting for a slot does not keep a thread of the test pool.
final class AsyncSlotGate: @unchecked Sendable {
	private let lock = NSLock()
	private var available: Int
	private var waiters: [CheckedContinuation<Void, Never>] = []

	init(permits: Int) {
		available = permits
	}

	/// Takes a slot, suspending the caller until there is one. Waiters are
	/// served in the order they came.
	func acquire() async {
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			lock.lock()
			if available > 0 {
				available -= 1
				lock.unlock()
				continuation.resume()
			} else {
				waiters.append(continuation)
				lock.unlock()
			}
		}
	}

	/// Gives a slot back; callable from `deinit`.
	func release() {
		lock.lock()
		if waiters.isEmpty {
			available += 1
			lock.unlock()
		} else {
			let next = waiters.removeFirst()
			lock.unlock()
			next.resume()
		}
	}
}

/// One slot of the limit, held for as long as the object lives.
final class InterpreterSlot: Sendable {
	private let isAsynchronous: Bool

	/// Takes a slot of the synchronous pool, blocking the thread until there
	/// is one. Not for use in an `async` function.
	init() {
		isAsynchronous = false
		InterpreterLimit.semaphore.wait()
	}

	/// Takes the slot of the asynchronous pool, suspending the task.
	init() async {
		isAsynchronous = true
		await InterpreterLimit.asynchronousGate.acquire()
	}

	deinit {
		if isAsynchronous {
			InterpreterLimit.asynchronousGate.release()
		} else {
			InterpreterLimit.semaphore.signal()
		}
	}
}

/// The interpreter of the library, holding a slot of the limit from the
/// moment it is made until it is released.
final class Interpreter: @unchecked Sendable {
	typealias OutputHandler = RakuKit.Interpreter.OutputHandler
	typealias ProgramResult = RakuKit.Interpreter.ProgramResult
	typealias Configuration = RakuKit.Interpreter.Configuration
	typealias SystemAccess = RakuKit.Interpreter.SystemAccess
	typealias InputHandler = RakuKit.Interpreter.InputHandler
	typealias HostArguments = RakuKit.Interpreter.HostArguments
	typealias HostProcedure = RakuKit.Interpreter.HostProcedure

	// The slot is declared after the interpreter and given back after it: `deinit` releases the interpreter first.
	private var inner: RakuKit.Interpreter?
	private let slot: InterpreterSlot

	/// - Parameters:
	///   - configuration: The settings of the interpreter; `nil` makes it
	///     the way `Interpreter()` of the library does.
	///   - other: An interpreter whose slot this one shares, or `nil` to
	///     take a slot of its own.
	init(configuration: Configuration? = nil, sharingSlotWith other: Interpreter? = nil) throws {
		slot = other?.slot ?? InterpreterSlot()
		if let configuration {
			inner = try RakuKit.Interpreter(configuration: configuration)
		} else {
			inner = try RakuKit.Interpreter()
		}
	}

	/// The form for an `async` test: the slot comes from the asynchronous
	/// pool and no thread is blocked waiting for it. Use `try await`.
	init(configuration: Configuration? = nil, sharingSlotWith other: Interpreter? = nil) async throws {
		if let shared = other?.slot {
			slot = shared
		} else {
			slot = await InterpreterSlot()
		}
		if let configuration {
			inner = try RakuKit.Interpreter(configuration: configuration)
		} else {
			inner = try RakuKit.Interpreter()
		}
	}

	deinit {
		inner = nil
	}

	var output: OutputHandler? {
		get { inner?.output }
		set { inner?.output = newValue }
	}

	var errorOutput: OutputHandler? {
		get { inner?.errorOutput }
		set { inner?.errorOutput = newValue }
	}

	var input: InputHandler? {
		get { inner?.input }
		set { inner?.input = newValue }
	}

	@discardableResult
	func evaluate(_ source: String, sourceName: String? = nil) throws -> RakuValue {
		try inner!.evaluate(source, sourceName: sourceName)
	}

	func run(_ source: String, sourceName: String? = nil) -> ProgramResult {
		inner!.run(source, sourceName: sourceName)
	}

	func register(_ name: String, _ procedure: @escaping HostProcedure) throws {
		try inner!.register(name, procedure)
	}

	// The `async` forms: the same names, chosen by the context of the call.

	@discardableResult
	func evaluate(_ source: String, sourceName: String? = nil) async throws -> RakuValue {
		try await inner!.evaluate(source, sourceName: sourceName)
	}

	func run(_ source: String, sourceName: String? = nil) async -> ProgramResult {
		await inner!.run(source, sourceName: sourceName)
	}

	func register(_ name: String, _ procedure: @escaping HostProcedure) async throws {
		try await inner!.register(name, procedure)
	}
}
