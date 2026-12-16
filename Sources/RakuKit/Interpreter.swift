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
/// A program sees only what the host provides: an interpreter is created
/// with a ``Configuration``, and without one the program reaches no files,
/// no processes and no environment. Without handlers, what the program
/// prints goes to the standard output and standard error of the process,
/// and what it reads comes from the standard input of the process.
///
/// ```swift
/// let raku = try Interpreter()
/// raku.output = { text in print(text, terminator: "") }
/// let sum = try raku.evaluate("1 + 2")
/// print(sum.int ?? 0)   // 3
/// ```
///
/// Every method that waits for the interpreter's thread has an `async` form
/// of the same name, which gives the caller's thread back while it waits.
/// Calls of both forms run in the order they were made, each one whole;
/// the program always runs on the interpreter's thread. Cancelling the
/// task that waits does not stop a program.
public final class Interpreter: Sendable {
	/// Receives a piece of text written by the program.
	///
	/// A handler is called on the interpreter's thread, in the order the
	/// program writes, while the call that runs the program is still in
	/// progress. It must not call back into the same interpreter.
	///
	/// - Parameter text: The text exactly as written, line ends included.
	public typealias OutputHandler = @Sendable (_ text: String) -> Void

	/// Gives the program a piece of its standard input.
	///
	/// A handler is called on the interpreter's thread whenever the program
	/// reads and has used up what it was given. It may block: the program
	/// waits. It must not call back into the same interpreter.
	///
	/// - Returns: The next piece of text, of any length: it does not have
	///   to be a line. `nil` at the end of the input; the handler is asked
	///   again when the program reads once more.
	public typealias InputHandler = @Sendable () -> String?

	/// What a program may reach outside the interpreter.
	public enum SystemAccess: Sendable {
		/// Nothing: no files, no processes, no environment of the host.
		/// An operation that needs them fails in the program with the
		/// exception `X::RakuKit::Denied`, which the program can catch.
		case none
		/// Everything the host process itself can reach.
		case full
	}

	/// The settings an interpreter is created with. They are read once,
	/// when the interpreter is made, and never change for it: two
	/// interpreters share none of them.
	public struct Configuration: Sendable {
		/// Whether the program may reach files, processes and the
		/// environment of the host. Initially ``SystemAccess/none``.
		public var systemAccess: SystemAccess = .none

		/// Directories searched for modules (`use`), in order, before the
		/// modules shipped with the library. Naming a directory here
		/// provides it to the program: its modules are read whatever
		/// ``systemAccess`` says.
		public var modulePaths: [String] = []

		/// Modules loaded and imported into every unit, as if each began
		/// with a `use` of them.
		public var preloadedModules: [String] = []

		/// The program's arguments, `@*ARGS`.
		public var arguments: [String] = []

		/// The program's environment, `%*ENV`. `nil`, the initial value,
		/// stands for the environment of the process under
		/// ``SystemAccess/full`` and for an empty one under
		/// ``SystemAccess/none``. What the program stores into `%*ENV`
		/// never changes the environment of the process.
		public var environment: [String: String]? = nil

		/// The program's working directory, `$*CWD`, an absolute path.
		/// `nil`, the initial value, stands for the working directory of
		/// the process under ``SystemAccess/full`` and for `/` under
		/// ``SystemAccess/none``. The directory belongs to the
		/// interpreter: the working directory of the process is never
		/// changed.
		public var workingDirectory: String? = nil

		/// The path of the program that runs Raku code, `$*EXECUTABLE`.
		/// `nil`, the initial value, leaves it undefined.
		public var executablePath: String? = nil

		/// The absolute path of a directory where the interpreter keeps
		/// what makes the next start of the same program fast: the state
		/// an interpreter is in before it runs anything, as a file. `nil`,
		/// the initial value, keeps no file: the library writes nothing
		/// unless a directory is named here.
		///
		/// With a directory, the first interpreter of a process takes its
		/// state from the file there, and writes the file when there is
		/// none that fits. A file fits one build of the host program and
		/// the modules shipped with it; the directory keeps the files of
		/// a few builds, and removes those nobody has used for two weeks.
		/// A directory that is not there is made, for the user of the
		/// process alone. Nothing about the directory is ever an error
		/// and nothing is reported: when a file cannot be read or
		/// written, the interpreter starts the way it does without one,
		/// and behaves the same.
		///
		/// The content of the directory is trusted like the program
		/// itself. Name a directory that belongs to the user of the
		/// process and that nobody else can write to, such as one below
		/// the caches directory of the application; a directory or file
		/// that somebody else owns or can write to is passed by. The
		/// setting says nothing about what the program may reach: it
		/// applies whatever ``systemAccess`` says, and the program sees
		/// nothing of it.
		public var startupCacheDirectory: String? = nil

		/// Creates the settings of an isolated interpreter: no access to
		/// the system, no arguments, an empty environment.
		public init() {}
	}

	/// The arguments of one call of a host procedure.
	public struct HostArguments: Sendable {
		/// The positional arguments, in order, without their containers.
		public let positional: [RakuValue]

		/// The arguments passed by name (`:name(value)`, `:flag`), without
		/// their containers. Of several passed under one name the last
		/// one is here.
		public let named: [String: RakuValue]
	}

	/// A procedure of the host that a Raku program can call; see
	/// ``Interpreter/register(_:_:)``.
	///
	/// - Parameter arguments: What the program passed. The values are
	///   handles and stay valid after the procedure has returned.
	/// - Returns: The result of the call in the program: a handle of the
	///   same interpreter, or a value the host builds (`.string("1.0")`,
	///   ``RakuValue/nilValue``). A handle of another interpreter is copied
	///   when it is a simple value and is an exception in the program
	///   otherwise.
	/// - Throws: Anything. The program gets it as an exception, thrown
	///   where it called the procedure, that `try` and `CATCH` catch: a
	///   ``RakuError`` as an exception of the class it names, when the
	///   interpreter has such a class, and every other error as an
	///   `X::AdHoc` whose message describes the error.
	public typealias HostProcedure = @Sendable (_ arguments: HostArguments) throws -> RakuValue

	private let core: InterpreterCore

	/// Creates an isolated interpreter with an empty program state: one
	/// with the settings of ``Configuration/init()``.
	///
	/// - Throws: ``RakuError`` when the interpreter cannot be set up, for
	///   example when the system refuses the memory for its heap.
	public init() throws {
		core = try InterpreterCore(configuration: Configuration())
	}

	/// Creates an interpreter with the given settings and an empty program
	/// state.
	///
	/// - Parameter configuration: What the program may reach and what it
	///   is told about the world it runs in.
	/// - Throws: ``RakuError`` when the interpreter cannot be set up, for
	///   example when the system refuses the memory for its heap.
	public init(configuration: Configuration) throws {
		core = try InterpreterCore(configuration: configuration)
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

	/// Where the program's standard input (`$*IN`, `get`, `lines`, `prompt`)
	/// comes from. `nil`, the initial value, reads the standard input of the
	/// process, whatever the interpreter's access to the system is.
	public var input: InputHandler? {
		get { core.input.currentHandler() }
		set { core.input.setHandler(newValue) }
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
	/// The call must not be made from a host procedure or a handler of the
	/// same interpreter: that ends the process with a message.
	///
	/// - Parameters:
	///   - source: The source code.
	///   - sourceName: What the program is told its source is called, for
	///     example by `callframe`, and what the diagnostics of a test module
	///     show: usually a file path. `nil`, the default, stands for `-e`.
	/// - Returns: A handle to the resulting value; `Nil` for empty source.
	/// - Throws: ``RakuError`` when the source does not compile
	///   (``RakuError/Kind/compilation``) or the program dies with an
	///   exception nobody caught (``RakuError/Kind/execution``).
	@discardableResult
	public func evaluate(_ source: String, sourceName: String? = nil) throws -> RakuValue {
		let outcome = core.perform(.program) { runtime, _ in
			InterpreterCore.evaluate(source, name: sourceName ?? "-e", &runtime)
		}
		return try value(of: outcome)
	}

	/// Compiles and runs Raku source code without holding the caller's
	/// thread; the `async` form of ``evaluate(_:sourceName:)``.
	@discardableResult
	public func evaluate(_ source: String, sourceName: String? = nil) async throws -> RakuValue {
		let outcome = await core.performAsync { runtime, _ in
			InterpreterCore.evaluate(source, name: sourceName ?? "-e", &runtime)
		}
		return try value(of: outcome)
	}

	private func value(of outcome: EvaluationOutcome) throws -> RakuValue {
		switch outcome {
		case .value(let rooted):
			return RakuValue(core: core, rooted: rooted)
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
		let outcome = core.perform(.program) { runtime, _ in
			InterpreterCore.run(source, name: sourceName ?? "-e", asScript: true, &runtime)
		}
		return ProgramResult(error: outcome.failure, exitStatus: outcome.exitStatus)
	}

	/// Compiles and runs Raku source code as a script without holding the
	/// caller's thread; the `async` form of ``run(_:sourceName:)``.
	public func run(_ source: String, sourceName: String? = nil) async -> ProgramResult {
		let outcome = await core.performAsync { runtime, _ in
			InterpreterCore.run(source, name: sourceName ?? "-e", asScript: true, &runtime)
		}
		return ProgramResult(error: outcome.failure, exitStatus: outcome.exitStatus)
	}

	// MARK: Procedures of the host

	/// Makes a procedure of the host callable from Raku under a name.
	///
	/// ```swift
	/// try raku.register("host-version") { _ in .string("1.0") }
	/// try raku.evaluate("say host-version()")
	/// ```
	///
	/// The procedure is a routine like the built-in ones: every unit
	/// compiled after the registration sees it (`evaluate`, `run`, text the
	/// program compiles itself, modules). It takes any arguments; their
	/// number and types are for the procedure to check.
	///
	/// The procedure runs on the interpreter's thread, inside the call that
	/// runs the program, and the program waits for it. It may use the
	/// handles it is given (``RakuValue/call(_:named:)``,
	/// ``RakuValue/invoke(_:_:named:)``, elements, attributes): those
	/// operations run at once, as a part of the running program. It must
	/// not call `evaluate`, `run` or `register` of the same interpreter:
	/// that ends the process with a message. A procedure that hands work to
	/// another thread and waits there for an operation of this interpreter
	/// never returns, and nothing can detect that.
	///
	/// A `return`, a control exception or a resumed exception of the
	/// program does not travel through a procedure of the host: code the
	/// procedure calls back cannot leave or re-enter the code that called
	/// the procedure.
	///
	/// The interpreter keeps the procedure until it is destroyed. A
	/// procedure that captures its ``Interpreter`` strongly keeps the
	/// interpreter, its thread and its heap alive for good; capture it
	/// weakly.
	///
	/// - Parameters:
	///   - name: The name of the routine: an identifier of Raku (letters,
	///     digits, `_`, and `-` or `'` between parts that start with a
	///     letter), without a sigil and without `::`.
	///   - procedure: The procedure.
	/// - Throws: ``RakuError`` with the type name `RakuKit::InvalidArgument`
	///   for a name of another form, and `X::Redeclaration` when the name
	///   is taken: by a built-in routine, a type, a routine the program
	///   has declared, or an earlier registration.
	public func register(_ name: String, _ procedure: @escaping HostProcedure) throws {
		let bridge = core.bridge
		let failure = core.perform(.program) { runtime, _ in
			InterpreterCore.register(name, procedure, bridge, &runtime)
		}
		if let failure {
			throw failure
		}
	}

	/// Makes a procedure of the host callable from Raku without holding
	/// the caller's thread; the `async` form of ``register(_:_:)``.
	public func register(_ name: String, _ procedure: @escaping HostProcedure) async throws {
		let bridge = core.bridge
		let failure = await core.performAsync { runtime, _ in
			InterpreterCore.register(name, procedure, bridge, &runtime)
		}
		if let failure {
			throw failure
		}
	}
}
