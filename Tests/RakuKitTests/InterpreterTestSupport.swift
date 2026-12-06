// Shared helpers of the tests of the public API: a collector for the text a
// program writes, and interpreters wired to collectors.
//
// Output handlers are `@Sendable` and run on the interpreter's thread, so a
// collector is a class that guards its state with a lock.

import Foundation
import RakuKit
import Testing

/// Collects the pieces of text a handler receives, in order.
final class OutputCollector: @unchecked Sendable {
	private let lock = NSLock()
	private var storedPieces: [String] = []
	private var storedThreads: [ObjectIdentifier] = []
	private var storedOnMainThread: [Bool] = []

	/// A handler that appends to this collector.
	var handler: Interpreter.OutputHandler {
		{ [self] text in
			lock.withLock {
				storedPieces.append(text)
				storedThreads.append(ObjectIdentifier(Thread.current))
				storedOnMainThread.append(Thread.isMainThread)
			}
		}
	}

	/// Every piece, in the order the handler was called.
	var pieces: [String] {
		lock.withLock { storedPieces }
	}

	/// All the text, joined.
	var text: String {
		lock.withLock { storedPieces.joined() }
	}

	/// The threads the handler ran on, one entry per call.
	var threads: [ObjectIdentifier] {
		lock.withLock { storedThreads }
	}

	/// Whether any call ran on the main thread.
	var anyOnMainThread: Bool {
		lock.withLock { storedOnMainThread.contains(true) }
	}

	/// The text split into lines, without line ends; a final line end does not
	/// make an empty last line.
	var lines: [String] {
		let all = text
		var result = all.components(separatedBy: "\n")
		if result.last == "" {
			result.removeLast()
		}
		return result
	}
}

/// An interpreter whose output and error output go to collectors.
struct CollectedInterpreter {
	let interpreter: Interpreter
	let output: OutputCollector
	let errors: OutputCollector

	/// - Parameters:
	///   - configuration: What the program may reach; `nil` makes the
	///     interpreter the way `Interpreter()` of the library does.
	///   - other: A host whose slot of the limit on working
	///     interpreters this one shares; a test that holds two hosts at once
	///     passes the first to the second (see `InterpreterSlots.swift`).
	init(configuration: Interpreter.Configuration? = nil, sharingSlotWith other: CollectedInterpreter? = nil) throws {
		interpreter = try Interpreter(configuration: configuration, sharingSlotWith: other?.interpreter)
		output = OutputCollector()
		errors = OutputCollector()
		interpreter.output = output.handler
		interpreter.errorOutput = errors.handler
	}

	/// The form for an `async` test (`try await`): the slot comes from the
	/// asynchronous pool, without blocking a thread of the test pool.
	init(configuration: Interpreter.Configuration? = nil, sharingSlotWith other: CollectedInterpreter? = nil) async throws {
		interpreter = try await Interpreter(configuration: configuration, sharingSlotWith: other?.interpreter)
		output = OutputCollector()
		errors = OutputCollector()
		interpreter.output = output.handler
		interpreter.errorOutput = errors.handler
	}

	/// Runs source and returns the value; the test fails when the program
	/// throws.
	@discardableResult
	func evaluate(_ source: String) throws -> RakuValue {
		try interpreter.evaluate(source)
	}
}

/// The settings of an interpreter whose program reaches everything the
/// process does: the environment, files.
func fullAccessConfiguration() -> Interpreter.Configuration {
	var configuration = Interpreter.Configuration()
	configuration.systemAccess = .full
	return configuration
}

/// What a throwing `evaluate` reported, for expectations.
func raisedError(_ interpreter: Interpreter, _ source: String) throws -> RakuError {
	do {
		_ = try interpreter.evaluate(source)
	} catch let error as RakuError {
		return error
	}
	Issue.record("\(source.debugDescription) ran without an error")
	throw MissingErrorFailure.ranWithoutError
}

enum MissingErrorFailure: Error {
	case ranWithoutError
}

/// A slot one thread fills and another reads after being signalled.
final class ThreadResultBox<T>: @unchecked Sendable {
	private let lock = NSLock()
	private var stored: T?

	var value: T? {
		get { lock.withLock { stored } }
		set { lock.withLock { stored = newValue } }
	}
}
