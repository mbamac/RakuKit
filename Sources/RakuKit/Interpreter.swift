// The interpreter as a host application sees it.

import RakuKitCore

/// A Raku interpreter embedded in the host application.
///
/// Every interpreter owns its heap and a thread of its own with a large
/// stack. Calls made on any thread are carried over to that thread and
/// return when the work is done, one call at a time, so an interpreter can
/// be shared between threads and tasks. Several interpreters in one process
/// are independent of each other: they share no values, no types and no
/// settings.
///
/// A program sees only what the host provides. Without handlers, what the
/// program prints goes to the standard output and standard error of the
/// process.
///
/// ```swift
/// let raku = try Interpreter()
/// raku.output = { text in print(text, terminator: "") }
/// let sum = try raku.evaluate("1 + 2")
/// print(sum.int ?? 0)   // 3
/// ```
public final class Interpreter: Sendable {
	/// Receives a piece of text written by the program.
	///
	/// A handler is called on the interpreter's thread, in the order the
	/// program writes, while the call that runs the program is still in
	/// progress. It must not call back into the same interpreter.
	///
	/// - Parameter text: The text exactly as written, line ends included.
	public typealias OutputHandler = @Sendable (_ text: String) -> Void

	private let core: InterpreterCore

	/// Creates an interpreter with an empty program state.
	///
	/// - Throws: ``RakuError`` when the interpreter cannot be set up, for
	///   example when the system refuses the memory for its heap.
	public init() throws {
		core = try InterpreterCore()
	}

	/// Where the program's standard output (`say`, `print`) goes. `nil`, the
	/// initial value, sends it to the standard output of the process.
	public var output: OutputHandler? {
		get { core.handlers.handler(for: .standardOutput) }
		set { core.handlers.setHandler(newValue, for: .standardOutput) }
	}

	/// Where the program's standard error (warnings) goes. `nil`, the initial
	/// value, sends it to the standard error of the process.
	public var errorOutput: OutputHandler? {
		get { core.handlers.handler(for: .standardError) }
		set { core.handlers.setHandler(newValue, for: .standardError) }
	}

	/// Compiles and runs Raku source code and returns the value of its last
	/// statement.
	///
	/// Each call is a compilation unit of its own running in the same
	/// interpreter: what earlier calls declared with `our`, and the types and
	/// routines they defined, stays available; their `my` variables do not.
	///
	/// The call returns when the program has finished. Text the program
	/// writes is delivered to ``output`` and ``errorOutput`` before the call
	/// returns.
	///
	/// Nothing is written on behalf of a failure: the error is thrown, after
	/// the blocks the program queued for its end (`END`) have run. A program
	/// that ends itself with `exit` has no value; the call returns `Nil`.
	/// Use ``run(_:sourceName:)`` to learn the exit status.
	///
	/// - Parameters:
	///   - source: The source code.
	///   - sourceName: What the program is told its source is called, for
	///     example by `callframe`, and what the diagnostics of a test module
	///     show: usually a file path. `nil`, the default, stands for `-e`.
	/// - Returns: A handle to the resulting value; `Nil` for empty source.
	/// - Throws: ``RakuError`` when the source does not compile or the
	///   program dies with an exception nobody caught.
	@discardableResult
	public func evaluate(_ source: String, sourceName: String? = nil) throws -> RakuValue {
		let outcome = core.perform { runtime in
			InterpreterCore.evaluate(source, name: sourceName ?? "-e", &runtime)
		}
		switch outcome {
		case .value(let root, let snapshot):
			return RakuValue(core: core, root: root, snapshot: snapshot)
		case .failure(let error):
			throw error
		}
	}

	// MARK: Running a script

	/// How a program run as a script ended; the result of
	/// ``Interpreter/run(_:sourceName:)``.
	///
	/// The two properties are independent. A program can end without
	/// either (it ran to its end), with a status alone (it called `exit`),
	/// with an error alone (it did not compile, or died), or with both: a
	/// block that runs at the end of the program (`END`) may call `exit`
	/// after the program has died, and then the status is the program's
	/// last word. A host that turns the result into a process exit status
	/// uses ``exitStatus`` when there is one, and otherwise 1 for an error
	/// and 0 without.
	public struct ProgramResult: Sendable, Equatable {
		/// The compilation error, or the exception nothing in the program
		/// caught; `nil` when there was neither. Its message has already
		/// been written to the standard error of the program, at the
		/// moment the program failed: before the blocks that run at its
		/// end.
		public let error: RakuError?

		/// The status the program gave to `exit`, as the program gave it:
		/// it is not reduced to the range a process can return. `nil`
		/// means the program never called `exit`; it says nothing about
		/// success, which ``error`` tells.
		public let exitStatus: Int?
	}

	/// Compiles and runs Raku source code the way a command runs a script:
	/// to its end, for its effects and its exit status.
	///
	/// Like ``evaluate(_:sourceName:)``, each call is a compilation unit of
	/// its own in the same interpreter, the call returns when the program
	/// has finished, and it can be made from any thread: the work is
	/// carried over to the interpreter's thread, one call at a time. It
	/// differs in what happens at the end. Nothing is thrown: a
	/// compilation error or an exception nobody caught is written to the
	/// standard error of the program (``errorOutput``) at the moment it
	/// happens, before the blocks the program queued for its end (`END`)
	/// run, and is also returned. The value of the last statement is not
	/// kept.
	///
	/// - Parameters:
	///   - source: The source code.
	///   - sourceName: What the program is told its source is called, for
	///     example by `callframe`, and what the diagnostics of a test module
	///     show: the path as the user gave it. `nil`, the default, stands
	///     for `-e`.
	/// - Returns: How the program ended: its error, if any, and the status
	///   it gave to `exit`, if it called it.
	public func run(_ source: String, sourceName: String? = nil) -> ProgramResult {
		let outcome = core.perform { runtime in
			InterpreterCore.run(source, name: sourceName ?? "-e", asScript: true, &runtime)
		}
		return ProgramResult(error: outcome.failure, exitStatus: outcome.exitStatus)
	}
}
