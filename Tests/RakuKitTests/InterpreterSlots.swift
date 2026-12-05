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

	static let semaphore = DispatchSemaphore(value: permits)

	/// Runs a body while holding a slot.
	static func withSlot<Result>(_ body: () throws -> Result) rethrows -> Result {
		semaphore.wait()
		defer { semaphore.signal() }
		return try body()
	}
}

/// One slot of the limit, held for as long as the object lives.
final class InterpreterSlot: Sendable {
	init() {
		InterpreterLimit.semaphore.wait()
	}

	deinit {
		InterpreterLimit.semaphore.signal()
	}
}

/// The interpreter of the library, holding a slot of the limit from the
/// moment it is made until it is released.
final class Interpreter: @unchecked Sendable {
	typealias OutputHandler = RakuKit.Interpreter.OutputHandler
	typealias ProgramResult = RakuKit.Interpreter.ProgramResult

	// The slot is declared after the interpreter and given back after it: `deinit` releases the interpreter first.
	private var inner: RakuKit.Interpreter?
	private let slot: InterpreterSlot

	/// - Parameter other: An interpreter whose slot this one shares, or
	///   `nil` to take a slot of its own.
	init(sharingSlotWith other: Interpreter? = nil) throws {
		slot = other?.slot ?? InterpreterSlot()
		inner = try RakuKit.Interpreter()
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

	@discardableResult
	func evaluate(_ source: String, sourceName: String? = nil) throws -> RakuValue {
		try inner!.evaluate(source, sourceName: sourceName)
	}

	func run(_ source: String, sourceName: String? = nil) -> ProgramResult {
		inner!.run(source, sourceName: sourceName)
	}
}
