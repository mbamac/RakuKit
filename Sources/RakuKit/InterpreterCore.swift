// The machinery behind `Interpreter`: the thread that owns the runtime, the
// queue that carries work to it, and the conversions between what the
// runtime knows and what the host sees.

import Foundation
import RakuKitBuiltins
import RakuKitCompiler
import RakuKitCore
import RakuKitPrelude
import RakuKitSyntax

// A piece of work for the interpreter's thread. It gets the runtime by
// `inout`: the runtime is a local variable of that thread and is never
// reachable from anywhere else.
typealias InterpreterJob = @Sendable (inout Runtime) -> Void

// The work waiting for the interpreter's thread.
final class JobQueue: @unchecked Sendable {
	private let condition = NSCondition()
	private var jobs: [InterpreterJob] = []
	private var stopped = false

	func enqueue(_ job: @escaping InterpreterJob) {
		condition.lock()
		jobs.append(job)
		condition.signal()
		condition.unlock()
	}

	// Lets the thread end once the queue is empty.
	func stop() {
		condition.lock()
		stopped = true
		condition.signal()
		condition.unlock()
	}

	// The next job, waiting for one if need be; nil when the queue has been
	// stopped and everything enqueued before has run.
	func next() -> InterpreterJob? {
		condition.lock()
		defer { condition.unlock() }
		while jobs.isEmpty && !stopped {
			condition.wait()
		}
		if jobs.isEmpty {
			return nil
		}
		return jobs.removeFirst()
	}
}

// The output handlers of the host. Set from any thread, read by the
// interpreter's thread.
final class OutputHandlers: @unchecked Sendable {
	private let lock = NSLock()
	private var output: Interpreter.OutputHandler?
	private var errorOutput: Interpreter.OutputHandler?

	func handler(for channel: OutputChannel) -> Interpreter.OutputHandler? {
		lock.withLock { channel == .standardOutput ? output : errorOutput }
	}

	func setHandler(_ handler: Interpreter.OutputHandler?, for channel: OutputChannel) {
		lock.withLock {
			if channel == .standardOutput {
				output = handler
			} else {
				errorOutput = handler
			}
		}
	}

	// Hands text to the handler of the host, or to the stream of the
	// process when the host has set none. The handler runs outside the
	// lock, so it may set handlers itself.
	func deliver(_ text: String, to channel: OutputChannel) {
		if let handler = handler(for: channel) {
			handler(text)
			return
		}
		let data = Data(text.utf8)
		switch channel {
		case .standardOutput:
			FileHandle.standardOutput.write(data)
		case .standardError:
			FileHandle.standardError.write(data)
		}
	}
}

// Where the program's standard input comes from: the handler of the host,
// set from any thread, or the standard input of the process when the host
// has set none. Read by the interpreter's thread only.
final class InputSource: @unchecked Sendable {
	private let lock = NSLock()
	private var handler: Interpreter.InputHandler?
	// The bytes at the end of the last piece read from the process that
	// did not make a whole character yet. Touched by the interpreter's
	// thread only.
	private var incomplete: [UInt8] = []

	func currentHandler() -> Interpreter.InputHandler? {
		lock.withLock { handler }
	}

	func setHandler(_ handler: Interpreter.InputHandler?) {
		lock.withLock { self.handler = handler }
	}

	// The next piece of input; nil at its end. The handler runs outside
	// the lock, so it may set handlers itself.
	func read() -> String? {
		if let handler = currentHandler() {
			return handler()
		}
		while true {
			let data = FileHandle.standardInput.availableData
			if data.isEmpty {
				// The end of the input: what was left over is all there
				// will be of its character.
				if incomplete.isEmpty {
					return nil
				}
				let rest = String(decoding: incomplete, as: UTF8.self)
				incomplete = []
				return rest
			}
			var bytes = incomplete
			bytes.append(contentsOf: data)
			let whole = InputSource.wholeCharacters(in: bytes)
			incomplete = Array(bytes[whole...])
			if whole > 0 {
				return String(decoding: bytes[..<whole], as: UTF8.self)
			}
		}
	}

	// The length of the longest prefix of UTF-8 bytes that does not end in
	// the middle of a character.
	static func wholeCharacters(in bytes: [UInt8]) -> Int {
		var index = bytes.count - 1
		var back = 0
		// A character is at most four bytes, so its first byte is among
		// the last four.
		while index >= 0 && back < 4 {
			let byte = bytes[index]
			if byte & 0xC0 != 0x80 {
				let needed = byte >= 0xF0 ? 4 : (byte >= 0xE0 ? 3 : (byte >= 0xC0 ? 2 : 1))
				return needed > back + 1 ? index : bytes.count
			}
			index -= 1
			back += 1
		}
		return bytes.count
	}
}

// A slot one thread fills and another reads after being signalled.
final class ResultBox<T>: @unchecked Sendable {
	var value: T?
}

// What the host can read from a value without asking the interpreter.
// `Int`, `Num`, `Str` and `Bool` values never change, and neither does the
// type of a value or whether it is defined, so a copy taken when the handle
// is made stays true.
struct ValueSnapshot: Sendable {
	enum Content: Sendable {
		case int(Int)
		// An `Int` beyond 64 bits, as its decimal digits.
		case bigInt(String)
		case double(Double)
		case string(String)
		case bool(Bool)
		case other
	}

	var content: Content
	var isDefined: Bool
	var typeName: String
}

// A value kept alive for the host, with what the host can read of it.
struct RootedValue: Sendable {
	var root: RootIndex
	var snapshot: ValueSnapshot
}

enum EvaluationOutcome: Sendable {
	case value(RootedValue)
	case failure(RakuError)
}

// How a whole program ended.
struct ProgramOutcome: Sendable {
	// The value of the last statement, when it was asked for and the
	// program got that far.
	var value: RootedValue? = nil
	// The compilation error or the exception nothing caught.
	var failure: RakuError? = nil
	// The status the program gave to `exit`, also when it did so in a
	// block that runs at its end, after a failure.
	var exitStatus: Int? = nil
}

// What links the interpreter's thread with everything that wants work done
// on it: the queue, the roots waiting to be released, and the runtime while
// a procedure of the host runs.
//
// It is an object of its own because the thread and the native functions
// that wrap the procedures of the host hold it for as long as the thread
// lives, and must not hold the interpreter: the thread ends when the
// interpreter is destroyed.
final class ThreadBridge: @unchecked Sendable {
	// What a call into the interpreter is.
	enum Entry {
		// A whole unit, or a change of what programs see (`evaluate`,
		// `run`, `register`): never from inside the interpreter.
		case program
		// An operation on a handle: from a procedure of the host too.
		case handle
	}

	// The key under which the interpreter's thread marks itself; the mark
	// is the address of its bridge, which no other interpreter shares.
	static let threadMarkKey = "RakuKit.interpreter.bridge"

	let queue = JobQueue()
	// The interpreter the thread works for. Set once, before the thread
	// starts. Whenever a program runs, somebody waits for it holding the
	// interpreter or one of its handles, so the reference is alive then.
	weak var core: InterpreterCore?

	// The two below belong to the interpreter's thread.
	//
	// The runtime, while a procedure of the host is running and has not
	// called back into the interpreter: the one stretch in which code on
	// the interpreter's thread may use it. Nil at every other time, in a
	// handler of output or input in particular.
	var hostRuntime: UnsafeMutablePointer<Runtime>? = nil
	// Set when an operation a procedure of the host made ended with the
	// program calling `exit`: the procedure is told, and whatever it does
	// about it, the program ends when the procedure returns.
	var exitIsPending = false

	private let releaseLock = NSLock()
	private var released: [RootIndex] = []

	var mark: Int {
		Int(bitPattern: Unmanaged.passUnretained(self).toOpaque())
	}

	var isOnInterpreterThread: Bool {
		(Thread.current.threadDictionary[ThreadBridge.threadMarkKey] as? Int) == mark
	}

	// Gives up the root of a handle that died. The root table belongs to
	// the interpreter's thread: a handle that dies there while a procedure
	// of the host runs is released at once, and every other one waits for
	// the next job. Nobody waits for the release: a handle can die on any
	// thread.
	func release(_ root: RootIndex) {
		if isOnInterpreterThread, let runtime = hostRuntime {
			runtime.pointee.heap.removePermanentRoot(root)
			return
		}
		releaseLock.withLock { released.append(root) }
	}

	// Releases the roots of the handles that died since the last job.
	func drainReleases(_ runtime: inout Runtime) {
		let roots = releaseLock.withLock { () -> [RootIndex] in
			if released.isEmpty {
				return []
			}
			let taken = released
			released.removeAll(keepingCapacity: true)
			return taken
		}
		for root in roots {
			runtime.heap.removePermanentRoot(root)
		}
	}

	// Runs work on the interpreter's thread and waits for its result. The
	// work is told whether it runs nested: inside a procedure of the host,
	// at once, instead of as a job of its own.
	func perform<T: Sendable>(_ entry: Entry, _ work: @escaping @Sendable (inout Runtime, _ nested: Bool) -> T) -> T {
		if isOnInterpreterThread {
			// A job would wait for the one that is running, which is
			// waiting for the caller.
			guard let runtime = hostRuntime else {
				preconditionFailure("RakuKit: a handler of output or input called back into its own interpreter")
			}
			precondition(entry == .handle, "RakuKit: a procedure of the host called evaluate, run or register of its own interpreter")
			// The work has the runtime to itself, like the procedure had.
			hostRuntime = nil
			defer { hostRuntime = runtime }
			return work(&runtime.pointee, true)
		}
		let box = ResultBox<T>()
		let done = DispatchSemaphore(value: 0)
		queue.enqueue { runtime in
			box.value = work(&runtime, false)
			done.signal()
		}
		done.wait()
		guard let value = box.value else {
			fatalError("RakuKit: the interpreter's thread finished a job without a result")
		}
		return value
	}

	// Runs work on the interpreter's thread as a job in the same queue,
	// and gives the thread of the caller back until the work is done.
	func performAsync<T: Sendable>(_ work: @escaping @Sendable (inout Runtime, _ nested: Bool) -> T) async -> T {
		await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
			queue.enqueue { runtime in
				continuation.resume(returning: work(&runtime, false))
			}
		}
	}
}

// One interpreter: a runtime and the thread it lives on.
final class InterpreterCore: @unchecked Sendable {
	// The stack of the interpreter's thread. Raku calls do not use it:
	// their frames are in the runtime's own memory. What uses it is the
	// recursive-descent parser, the code generator walking the tree, and
	// native code that calls back into the loop. The size costs address
	// space only, and it is generous because unoptimized builds have frames
	// many times larger than optimized ones.
	static let stackSize = 256 << 20

	let handlers = OutputHandlers()
	let input = InputSource()
	let bridge = ThreadBridge()

	init(configuration: Interpreter.Configuration) throws {
		let startup = ResultBox<RakuError>()
		let ready = DispatchSemaphore(value: 0)
		let bridge = self.bridge
		let handlers = self.handlers
		let input = self.input
		bridge.core = self
		let thread = Thread {
			InterpreterCore.run(
				bridge: bridge,
				handlers: handlers,
				input: input,
				configuration: configuration,
				startup: startup,
				ready: ready
			)
		}
		thread.name = "RakuKit interpreter"
		thread.stackSize = InterpreterCore.stackSize
		thread.start()
		ready.wait()
		if let failure = startup.value {
			throw failure
		}
	}

	deinit {
		// The thread runs what is still queued and then destroys the
		// runtime itself, the roots of the handles that died with it.
		bridge.queue.stop()
	}

	// The body of the interpreter's thread. The runtime is created, used
	// and destroyed here and nowhere else.
	static func run(
		bridge: ThreadBridge,
		handlers: OutputHandlers,
		input: InputSource,
		configuration: Interpreter.Configuration,
		startup: ResultBox<RakuError>,
		ready: DispatchSemaphore
	) {
		Thread.current.threadDictionary[ThreadBridge.threadMarkKey] = bridge.mark
		do {
			var runtime = try Runtime()
			installBuiltins(into: &runtime)
			// Text compiled while a program runs finds its modules where
			// the program itself does.
			Compiler.installEval(into: &runtime, sources: InterpreterCore.moduleSources)
			// A module loaded while a program runs is found there too.
			Compiler.installRequire(into: &runtime, sources: InterpreterCore.moduleSources)
			// The part of the core written in Raku comes last: it is
			// compiled with everything above in place, or taken from the
			// snapshot an earlier interpreter of the process left, or an
			// earlier process in the directory the host named for that.
			// Nothing of the host is in the runtime yet, so every
			// interpreter is in the same state here.
			try Compiler.startRuntime(
				&runtime, modules: InterpreterCore.preludeModule, cacheDirectory: configuration.startupCacheDirectory)
			runtime.outputHandler = { channel, text in
				handlers.deliver(text, to: channel)
			}
			runtime.inputProvider = {
				input.read()
			}
			apply(configuration, to: &runtime)
			noteStart(&runtime)
			ready.signal()
			while let job = bridge.queue.next() {
				bridge.drainReleases(&runtime)
				job(&runtime)
			}
		} catch {
			startup.value = RakuError(
				typeName: RakuError.internalErrorTypeName,
				message: "The interpreter could not be set up: \(error)",
				line: nil
			)
			ready.signal()
		}
	}

	// The built-in routines that reach the system without asking the
	// runtime themselves; the check is put in front of each. Every routine
	// of the library asks by itself today.
	static let routinesNeedingSystemAccess: [String] = []

	// Where modules come from: the directories the runtime keeps, read
	// through the file system, and then the modules shipped with the
	// library. Reading asks no permission of its own: the compiler asks
	// only for files below the directories the host named and those a
	// program was allowed to add.
	static var moduleSources: ModuleSources {
		ModuleSources(
			bundled: InterpreterCore.preludeModule,
			readFile: { path in
				try? String(contentsOfFile: path, encoding: .utf8)
			}
		)
	}

	// The variables of the process that describe the program that runs;
	// each is made anew the first time a program names it.
	static let programVariables = ["$PROGRAM", "$PROGRAM-NAME"]

	// The variable of the process that holds the instant the interpreter
	// started at, as the package of the process keeps it.
	static let startInstantVariable = Runtime.processVariableName("$INIT-INSTANT")

	// Reads the clock once, when the interpreter is ready for its first
	// program, and leaves the instant as a variable of the process
	// (`$*INIT-INSTANT`). The name is bound to the value itself, so
	// nothing can be assigned to it. This runs behind the part of the
	// core that may come from a snapshot: the instant is that of this
	// interpreter and of no earlier one. A runtime without the routine
	// that reads the clock gets no such variable.
	static func noteStart(_ runtime: inout Runtime) {
		guard let now = runtime.exportedRoutine(named: "now", ofModule: Compiler.coreModule) else {
			return
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		guard let instant = try? runtime.call(now) else {
			_ = runtime.takeFault()
			return
		}
		runtime.heap.protect(instant)
		runtime.bindPackageVariable(startInstantVariable, to: instant)
	}

	// Tells the runtime what the host lets the program see. Read once:
	// the settings of an interpreter never change.
	static func apply(_ configuration: Interpreter.Configuration, to runtime: inout Runtime) {
		let isOpen = configuration.systemAccess == .full
		runtime.host.allowsSystemAccess = isOpen
		runtime.host.arguments = configuration.arguments
		runtime.host.executablePath = configuration.executablePath
		runtime.host.preloadedModules = configuration.preloadedModules
		if let directory = configuration.workingDirectory {
			runtime.host.workingDirectory = directory
		} else if isOpen {
			runtime.host.workingDirectory = FileManager.default.currentDirectoryPath
		}
		// The directories of modules are absolute from here on: a
		// relative one is meant from the directory the program starts in.
		var paths: [String] = []
		for path in configuration.modulePaths where !path.isEmpty {
			var absolute = path
			if !absolute.hasPrefix("/") {
				let base = runtime.host.workingDirectory
				absolute = (base.hasSuffix("/") ? base : base + "/") + absolute
			}
			paths.append(ModuleSources.normalized(absolute))
		}
		runtime.host.modulePaths = paths
		for name in routinesNeedingSystemAccess {
			runtime.requireSystemAccess(forRoutine: name)
		}
		// The environment the host gave; without one, that of the process
		// for a program that may reach the system, and an empty one for
		// every other.
		let environment = configuration.environment ?? (isOpen ? ProcessInfo.processInfo.environment : [:])
		runtime.environmentProvider = {
			var entries: [(name: String, value: String)] = []
			for (name, value) in environment {
				entries.append((name: name, value: value))
			}
			return entries
		}
	}

	// Runs work on the interpreter's thread and waits for its result.
	func perform<T: Sendable>(_ entry: ThreadBridge.Entry, _ work: @escaping @Sendable (inout Runtime, _ nested: Bool) -> T) -> T {
		bridge.perform(entry, work)
	}

	// Runs work on the interpreter's thread without holding the thread of
	// the caller.
	func performAsync<T: Sendable>(_ work: @escaping @Sendable (inout Runtime, _ nested: Bool) -> T) async -> T {
		await bridge.performAsync(work)
	}

	// MARK: Work done on the interpreter's thread

	// The modules shipped with the library, for the compiler: the source of
	// a module is the file under its name in the resources of the prelude,
	// with `::` in the name as a directory separator.
	static func preludeModule(_ name: String) -> ModuleSource? {
		let parts = name.components(separatedBy: "::")
		// A name is made of identifiers; anything else names no file here.
		for part in parts {
			let isPlain = part.unicodeScalars.allSatisfy { scalar in
				scalar == "-" || scalar == "'" || scalar == "_" || scalar.properties.isAlphabetic || scalar.properties.numericType != nil
			}
			if part.isEmpty || !isPlain {
				return nil
			}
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

	// Compiles and runs one unit as a whole program: the unit, then what
	// it queued for its end. `name` is what the program is told its source
	// is called.
	//
	// A host that evaluates code wants the value of the last statement:
	// it is rooted, before anything else can allocate, and handed back,
	// and a failure is only described in the outcome. A program run as a
	// script (`asScript`) has no use for the value, and its failure is
	// written to its standard error here, at the moment it happens: before
	// the blocks that run at the end of the program, which may write too.
	static func run(_ source: String, name: String, asScript: Bool, _ runtime: inout Runtime) -> ProgramOutcome {
		var outcome = ProgramOutcome()
		runtime.exitStatus = nil
		runtime.host.programName = name
		// What the last program was told about itself is not true of this
		// one.
		for variable in programVariables {
			runtime.forgetGlobalVariable(variable)
		}
		let unit: CompiledUnit
		do {
			// Nobody reads the value of a script: its code looks at the
			// value of the last statement like at every other.
			unit = try Compiler.compile(source, name: name, in: &runtime, sources: InterpreterCore.moduleSources, asScript: asScript)
		} catch {
			// What a script writes about a program that did not compile:
			// the errors with their places, as plain text.
			var report: String?
			if let failure = error as? ParseFailure {
				outcome.failure = RakuError(failure)
				report = failure.report(style: .plain)
			} else if error is CompileTimeExit {
				// Code that ran while the program was read ended it: no
				// failure, and the status is in the runtime.
			} else {
				outcome.failure = RakuError(
					typeName: RakuError.internalErrorTypeName,
					message: "The compiler failed: \(error)",
					line: nil,
					kind: .compilation
				)
			}
			if asScript, let failure = outcome.failure {
				runtime.write((report ?? failure.message) + "\n", to: .standardError)
			}
			// A module loaded before the error may have queued blocks for
			// the end of the program; they belong to this run.
			runtime.runEndPhasers()
			outcome.exitStatus = runtime.exitStatus
			return outcome
		}
		// The warnings of a program that compiled go to its standard error
		// before it runs, in the plain form of the compilation errors.
		// Writing does not allocate on the heap, so the code of the unit
		// needs no root for it.
		if !unit.worries.isEmpty {
			runtime.write(SyntaxError.report(worries: unit.worries, style: .plain), to: .standardError)
		}
		do {
			let result = try runtime.call(.object(unit.code))
			if !asScript {
				outcome.value = rooted(result, &runtime)
			}
		} catch {
			// An `exit` is no failure. For anything else the description
			// is taken first: the blocks that run at the end of the
			// program may fail themselves, and their failures are not the
			// program's.
			if !runtime.takeExit() {
				let fault = runtime.pendingFault
				// A script may ask for the report in another form, which
				// takes the failure; its description is read before.
				let alternative = asScript ? alternativeExceptionReport(&runtime) : nil
				_ = runtime.takeFault()
				let failure = RakuError(fault)
				outcome.failure = failure
				if let alternative {
					runtime.write(alternative, to: .standardError)
				} else if asScript {
					// The message, and the calls that were running.
					runtime.write(fault?.report ?? failure.message + "\n", to: .standardError)
				}
			}
		}
		// The unit is a whole program: what it queued for its end runs now,
		// with the result already rooted. A block that calls `exit` has the
		// last word on the status. A script whose blocks at the end failed
		// has failed, unless it chose its status itself.
		runtime.runEndPhasers()
		outcome.exitStatus = runtime.exitStatus
		if asScript && outcome.exitStatus == nil && runtime.endPhasersFailed {
			outcome.exitStatus = 1
		}
		return outcome
	}

	// Compiles and runs one unit for a host that wants its value. A
	// program that ended itself with `exit` has no value: the host gets
	// `Nil`.
	static func evaluate(_ source: String, name: String, _ runtime: inout Runtime) -> EvaluationOutcome {
		let outcome = run(source, name: name, asScript: false, &runtime)
		if let failure = outcome.failure {
			return .failure(failure)
		}
		if let value = outcome.value {
			return .value(value)
		}
		return .value(rooted(runtime.nilValue, &runtime))
	}

	// Keeps a value alive for the host and copies what the host can read
	// of it. Neither step allocates in the heap, so a value fresh from a
	// call is safe once it has been through here. A container is replaced
	// by its content: the host holds values.
	static func rooted(_ value: Value, _ runtime: inout Runtime) -> RootedValue {
		let content = runtime.heap.decont(value)
		return RootedValue(root: runtime.heap.addPermanentRoot(content), snapshot: snapshot(of: content, runtime))
	}

	static func snapshot(of value: Value, _ runtime: borrowing Runtime) -> ValueSnapshot {
		let content: ValueSnapshot.Content
		if value.isInt {
			content = .int(Int(value.intValue))
		} else if value.isNum {
			content = .double(value.numValue)
		} else if value.isBool {
			content = .bool(value.boolValue)
		} else if runtime.heap.isBigInt(value) {
			// An `Int` is recognized by what it holds: one a role was
			// mixed into is an object whatever its size.
			let plain = runtime.heap.plainInt(value)
			if plain.isInt {
				content = .int(Int(plain.intValue))
			} else {
				content = .bigInt(runtime.heap.intDecimalString(value))
			}
		} else if runtime.heap.isStr(value) {
			content = .string(runtime.heap.string(of: value))
		} else {
			content = .other
		}
		return ValueSnapshot(content: content, isDefined: runtime.heap.isDefined(value), typeName: runtime.typeName(of: value))
	}
}

extension RakuError {
	// A program that did not compile. One error is reported under its own
	// class; several under the class of the group, with every message.
	init(_ failure: ParseFailure) {
		self.init(typeName: failure.typeName, message: failure.message, line: failure.primary.line, kind: .compilation)
	}

	// A program that ended with an exception nothing in it caught: the class
	// of the exception, its message and the line it was thrown at.
	init(_ fault: InternalFault?) {
		self.init(
			typeName: fault?.typeName ?? RakuError.internalErrorTypeName,
			message: fault?.message ?? "The program failed without a description",
			line: fault?.line
		)
	}
}
