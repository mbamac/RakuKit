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
	/// - Parameter source: The source code.
	/// - Returns: A handle to the resulting value; `Nil` for empty source.
	/// - Throws: ``RakuError`` when the source does not compile or the
	///   program dies with an exception nobody caught.
	@discardableResult
	public func evaluate(_ source: String) throws -> RakuValue {
		let outcome = core.perform { runtime in
			InterpreterCore.evaluate(source, &runtime)
		}
		switch outcome {
		case .value(let root, let snapshot):
			return RakuValue(core: core, root: root, snapshot: snapshot)
		case .failure(let error):
			throw error
		}
	}
}
