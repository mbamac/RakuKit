// Helpers of the tests of the host-facing API beyond `evaluate`: values the
// host builds, procedures it registers, settings it gives, calls from other
// threads.
//
// A procedure of the host runs on the interpreter's thread, so whatever a test
// closure records goes into an object that guards its state with a lock.

import Foundation
import RakuKit
import Testing

/// One short word for a value, for expectations: the number, the text, `True`
/// or `False`, and for anything else the name of its type.
func brief(_ value: RakuValue) -> String {
	if let number = value.int {
		return String(number)
	}
	if let digits = value.decimalString {
		return digits
	}
	if let text = value.string {
		return text
	}
	if let truth = value.bool {
		return truth ? "True" : "False"
	}
	if let number = value.double {
		return String(describing: number)
	}
	return value.typeName
}

/// The error a body throws; `nil` when it throws nothing. Anything that is not
/// a `RakuError` is recorded as a problem: the API throws nothing else.
func thrownError<T>(_ body: () throws -> T) -> RakuError? {
	do {
		_ = try body()
	} catch let error as RakuError {
		return error
	} catch {
		Issue.record("\(error) is not a RakuError")
	}
	return nil
}

/// The error an asynchronous body throws; see `thrownError`.
func thrownError<T>(_ body: () async throws -> T) async -> RakuError? {
	do {
		_ = try await body()
	} catch let error as RakuError {
		return error
	} catch {
		Issue.record("\(error) is not a RakuError")
	}
	return nil
}

extension CollectedInterpreter {
	/// Runs source and returns the value. An error of the program is recorded
	/// as an issue that names its class, its message and its line, and the
	/// result is `nil`: an expectation on the value then fails on top of it,
	/// but the reason is in the report.
	func evaluateReporting(_ source: String) -> RakuValue? {
		do {
			return try interpreter.evaluate(source)
		} catch let error as RakuError {
			Issue.record("\(source.debugDescription) raised \(error.typeName): \(error.message) (line \(String(describing: error.line)))")
		} catch {
			Issue.record("\(source.debugDescription) threw \(error), which is no RakuError")
		}
		return nil
	}
}

/// Notes a closure of the host makes while the program runs, in order.
final class Notes: @unchecked Sendable {
	private let lock = NSLock()
	private var stored: [String] = []
	private var storedValues: [RakuValue] = []

	func add(_ note: String) {
		lock.withLock { stored.append(note) }
	}

	func keep(_ value: RakuValue) {
		lock.withLock { storedValues.append(value) }
	}

	var all: [String] {
		lock.withLock { stored }
	}

	var values: [RakuValue] {
		lock.withLock { storedValues }
	}
}

/// A failure of the host that is no `RakuError`.
struct HostProblem: Error {
	let code: Int
}

/// A failure of the host that describes itself.
struct DescribedHostProblem: LocalizedError {
	var errorDescription: String? {
		"described failure"
	}
}
