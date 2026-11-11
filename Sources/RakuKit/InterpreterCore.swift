// The machinery behind `Interpreter`: the thread that owns the runtime, the
// queue that carries work to it, and the conversions between what the
// runtime knows and what the host sees.

import Foundation
import RakuKitBuiltins
import RakuKitCompiler
import RakuKitCore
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

// A slot one thread fills and another reads after being signalled.
final class ResultBox<T>: @unchecked Sendable {
	var value: T?
}

// What the host can read from a value without asking the interpreter.
// `Int`, `Num`, `Str` and `Bool` values never change, so a copy taken when
// the handle is made stays true.
enum ValueSnapshot: Sendable {
	case int(Int)
	case double(Double)
	case string(String)
	case bool(Bool)
	case other
}

enum EvaluationOutcome: Sendable {
	case value(RootIndex, ValueSnapshot)
	case failure(RakuError)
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

	// The key under which the interpreter's thread marks itself, and the
	// mark: the address of its queue, which no other interpreter shares.
	static let threadMarkKey = "RakuKit.interpreter.queue"

	static func threadMark(of queue: JobQueue) -> Int {
		Int(bitPattern: Unmanaged.passUnretained(queue).toOpaque())
	}

	let handlers = OutputHandlers()
	private let queue = JobQueue()

	init() throws {
		let startup = ResultBox<RakuError>()
		let ready = DispatchSemaphore(value: 0)
		let queue = self.queue
		let handlers = self.handlers
		let thread = Thread {
			InterpreterCore.run(queue: queue, handlers: handlers, startup: startup, ready: ready)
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
		// The thread runs what is still queued (the release of roots held by
		// handles that died just now) and then destroys the runtime itself.
		queue.stop()
	}

	// The body of the interpreter's thread. The runtime is created, used
	// and destroyed here and nowhere else.
	static func run(queue: JobQueue, handlers: OutputHandlers, startup: ResultBox<RakuError>, ready: DispatchSemaphore) {
		Thread.current.threadDictionary[threadMarkKey] = threadMark(of: queue)
		do {
			var runtime = try Runtime()
			installBuiltins(into: &runtime)
			runtime.outputHandler = { channel, text in
				handlers.deliver(text, to: channel)
			}
			ready.signal()
			while let job = queue.next() {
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

	// Runs work on the interpreter's thread without waiting for it.
	func enqueue(_ job: @escaping InterpreterJob) {
		queue.enqueue(job)
	}

	// Runs work on the interpreter's thread and waits for its result.
	func perform<T: Sendable>(_ work: @escaping @Sendable (inout Runtime) -> T) -> T {
		// A call from the interpreter's own thread (from an output handler)
		// would wait for a job that can only start once the caller returns.
		let mark = Thread.current.threadDictionary[InterpreterCore.threadMarkKey] as? Int
		precondition(mark != InterpreterCore.threadMark(of: queue), "RakuKit: an output handler called back into its own interpreter")

		let box = ResultBox<T>()
		let done = DispatchSemaphore(value: 0)
		queue.enqueue { runtime in
			box.value = work(&runtime)
			done.signal()
		}
		done.wait()
		guard let value = box.value else {
			fatalError("RakuKit: the interpreter's thread finished a job without a result")
		}
		return value
	}

	// MARK: Work done on the interpreter's thread

	// Compiles and runs one unit. The result is rooted before anything else
	// can allocate.
	static func evaluate(_ source: String, _ runtime: inout Runtime) -> EvaluationOutcome {
		let unit: CompiledUnit
		do {
			unit = try Compiler.compile(source, in: &runtime)
		} catch let failure as ParseFailure {
			return .failure(RakuError(failure))
		} catch {
			return .failure(RakuError(
				typeName: RakuError.internalErrorTypeName,
				message: "The compiler failed: \(error)",
				line: nil
			))
		}
		let result: Value
		do {
			result = try runtime.call(.object(unit.code))
		} catch {
			// The description is taken first: the blocks that run at the
			// end of the program may fail themselves, and their failures
			// are not the program's.
			let failure = RakuError(runtime.takeFault())
			runtime.runEndPhasers()
			return .failure(failure)
		}
		let root = runtime.heap.addPermanentRoot(result)
		let readable = snapshot(of: result, runtime)
		// The unit is a whole program: what it queued for its end runs now,
		// with the result already rooted.
		runtime.runEndPhasers()
		return .value(root, readable)
	}

	static func snapshot(of value: Value, _ runtime: borrowing Runtime) -> ValueSnapshot {
		if value.isInt {
			return .int(Int(value.intValue))
		}
		if value.isNum {
			return .double(value.numValue)
		}
		if value.isBool {
			return .bool(value.boolValue)
		}
		if runtime.heap.isStr(value) {
			return .string(runtime.heap.string(of: value))
		}
		return .other
	}
}

extension RakuError {
	// A program that did not compile. One error is reported under its own
	// class; several under the class of the group, with every message.
	init(_ failure: ParseFailure) {
		var errors = failure.sorrows
		if let panic = failure.panic {
			errors.append(panic)
		}
		let primary = failure.primary
		var messages: [String] = []
		for error in errors {
			messages.append(error.message)
		}
		self.init(
			typeName: errors.count > 1 ? "X::Comp::Group" : primary.typeName,
			message: messages.joined(separator: "\n"),
			line: primary.line
		)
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
