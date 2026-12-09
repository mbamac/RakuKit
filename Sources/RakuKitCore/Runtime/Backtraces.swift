// Backtraces: where an exception was thrown or a `Failure` was made, as the
// calls that were running.
//
// **The raw trace.** What is written down while the frames stand is a plain
// `List` of pairs: the code object of a frame, then the source line the
// frame was at, an `Int`, 0 when that is not known. The innermost frame
// comes first. Nothing is put into words there: a `fail` that somebody
// handles, which is most of them, never pays for a text.
//
// **The words** are made when somebody asks: the report of an error nothing
// caught, the text of a handled `Failure`, the method `Str` of a
// `Backtrace` (`traceText(of:)`).
//
// **When a trace exists.** A `Failure` gets one when it is made, and hands
// it to its exception when it is thrown. An exception whose handler block
// is running gets one the first time the program asks for it, from the
// frames that still stand under the block. Any other exception has none:
// writing one down at every throw would be paid by every `try` that
// catches.
//
// **The objects.** `Backtrace` holds a raw trace; `Backtrace::Frame` is one
// pair of it. Both are made on request and hold nothing of the frames
// themselves, only code objects, so they stay valid when the frames are
// gone.

// The types of this file.
struct BacktraceSupport {
	var backtraceType = TypeID.null
	var frameType = TypeID.null
}

/// Field indices of a `Backtrace`.
public enum BacktraceLayout {
	/// The raw trace, a `List` of pairs (code object, line); absent for a
	/// backtrace without frames.
	@inlinable @inline(__always)
	public static var frames: Int { 0 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 1 }
}

/// Field indices of a `Backtrace::Frame`.
public enum BacktraceFrameLayout {
	/// The code object of the frame.
	@inlinable @inline(__always)
	public static var code: Int { 0 }

	/// The source line the frame was at, an `Int`; 0 when unknown.
	@inlinable @inline(__always)
	public static var line: Int { 1 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 2 }
}

extension Runtime {
	// MARK: The raw trace

	// The raw trace of the frames of a task from the one at `top` down to
	// the one at `floor`. `pc` is the position of the frame at `top`; nil
	// when it is not known, and then `topLine` is the line that frame is
	// at, if that is known. A frame entered from native code ends what can
	// be told of the frames below it. The frames an error report leaves
	// out are left out here.
	//
	// The result is not rooted.
	mutating func rawTrace(
		_ task: UnsafeMutablePointer<VMTask>,
		top: Int,
		from pc: UnsafePointer<UInt64>?,
		topLine: Int?,
		floor: Int
	) -> Value {
		// The code objects are held by their frames until the list has
		// them.
		var entries: [Value] = []
		var depth = top
		var position = pc
		var known = topLine
		while depth >= floor && depth >= 0 {
			let record = task.pointee.frames[depth]
			let code = heap.codeObject(of: record.callee)
			var line = known
			if let position {
				let start = UnsafePointer(heap.codePayload(code).pointee.entry.instructions)
				line = heap.line(ofInstruction: (position - start) - 1, in: code)
			}
			if !isHiddenFromTrace(code) && (line != nil || depth == top) {
				entries.append(.object(code))
				entries.append(.int(Int64(line ?? 0)))
			}
			guard let returnPC = record.returnPC else {
				break
			}
			position = returnPC
			known = nil
			depth -= 1
		}
		return makeList(entries)
	}

	/// The calls that are running, as a raw trace: a `List` of pairs, the
	/// code object of a frame and the line it is at, the innermost frame
	/// first. Nothing is put into words; ``traceText(of:)`` does that when
	/// somebody asks.
	///
	/// A native function calls this to say where it was called from. The
	/// frame that made the call does not know its own position here, so
	/// the caller passes the line when it has it.
	///
	/// - Parameter topLine: The line the topmost frame is at; `nil` when
	///   unknown.
	/// - Returns: The trace; not rooted.
	public mutating func rawTrace(topLine: Int? = nil) -> Value {
		let task = self.task
		return rawTrace(task, top: task.pointee.frameCount - 1, from: nil, topLine: topLine, floor: 0)
	}

	/// The lines of an error report for a trace, each with its line end
	/// (`  in sub f at prog.raku line 3`).
	///
	/// - Parameter trace: A raw trace, or a `Str` that holds the lines
	///   already; anything else gives an empty text.
	public func traceText(of trace: Value) -> String {
		if heap.isStr(trace) {
			return heap.string(of: trace)
		}
		guard heap.isList(trace) else {
			return ""
		}
		var text = ""
		let count = heap.listCount(trace.ref)
		var index = 0
		while index + 1 < count {
			let code = heap.listSlot(trace.ref, Int64(index))
			let line = heap.listSlot(trace.ref, Int64(index + 1))
			if code.isObject {
				let known = line.isInt && line.intValue > 0 ? Int(line.intValue) : nil
				text += traceLine(ofCode: code.ref, line: known) + "\n"
			}
			index += 2
		}
		return text
	}

	/// The raw trace of an exception: where the `Failure` it came out of
	/// was made, or, for an exception whose handler block is running, the
	/// calls under the place it was thrown at. The second is written down
	/// the first time it is asked for and kept in the exception.
	///
	/// - Parameter exception: An exception, in rooted memory.
	/// - Returns: The trace, or absent for an exception that has none;
	///   not rooted beyond what the exception keeps.
	public mutating func backtrace(of exception: Value) -> Value {
		let object = heap.decont(exception)
		guard isException(object) else {
			return .absent
		}
		let kept = heap.field(object.ref, ExceptionLayout.backtrace)
		if heap.isList(kept) {
			return kept
		}
		let task = self.task
		var index = task.pointee.activationCount - 1
		while index >= 0 {
			let record = task.pointee.activations[index]
			if record.exception == object && Int(record.blockDepth) < task.pointee.frameCount {
				// The thrower is the frame right below the block.
				let trace = rawTrace(task, top: Int(record.blockDepth) - 1, from: record.resumePC, topLine: nil, floor: 0)
				heap.setField(object.ref, ExceptionLayout.backtrace, trace)
				return trace
			}
			index -= 1
		}
		return .absent
	}

	// MARK: The objects

	/// Tells whether a value is a `Backtrace`: an instance, not the type
	/// object. A container reference is not; read its content first.
	public func isBacktrace(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let header = heap.header(of: value.ref)
		return !header.isTypeObject && header.typeID == backtraceSupport.backtraceType
			&& Int(header.fieldCount) >= BacktraceLayout.fieldCount
	}

	/// Makes a `Backtrace` of a raw trace.
	///
	/// - Parameter trace: What ``rawTrace(topLine:)`` or
	///   ``backtrace(of:)`` returned; it does not have to be rooted.
	///   Absent gives a backtrace without frames.
	/// - Returns: The `Backtrace`; not rooted.
	public mutating func makeBacktrace(_ trace: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(trace)
		let object = heap.allocate(type: backtraceSupport.backtraceType, fieldCount: BacktraceLayout.fieldCount)
		heap.setField(object, BacktraceLayout.frames, heap.isList(trace) ? trace : .absent)
		return .object(object)
	}

	// Tells whether a value is a `Backtrace::Frame`, an instance.
	func isBacktraceFrame(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let header = heap.header(of: value.ref)
		return !header.isTypeObject && header.typeID == backtraceSupport.frameType
			&& Int(header.fieldCount) >= BacktraceFrameLayout.fieldCount
	}

	// The code object and the line of a `Backtrace::Frame`; nil for any
	// other value.
	func backtraceFrame(_ value: Value) -> (code: ObjRef, line: Int?)? {
		let frame = heap.decont(value)
		guard isBacktraceFrame(frame) else {
			return nil
		}
		let code = heap.field(frame.ref, BacktraceFrameLayout.code)
		let line = heap.field(frame.ref, BacktraceFrameLayout.line)
		guard code.isObject else {
			return nil
		}
		return (code.ref, line.isInt && line.intValue > 0 ? Int(line.intValue) : nil)
	}

	// Defines the two types. Called once, when the runtime is created.
	mutating func defineBacktraceTypes() {
		guard let backtrace = try? defineType(name: "Backtrace", parents: [.any]),
			let frame = try? defineType(name: "Backtrace::Frame", parents: [.any])
		else {
			fatalError("RakuKit: the types of backtraces cannot be defined")
		}
		backtraceSupport.backtraceType = backtrace
		backtraceSupport.frameType = frame
	}

	/// Installs the methods of `Backtrace` and `Backtrace::Frame` and the
	/// method `backtrace` of exceptions. Called once, when the runtime is
	/// created.
	mutating func installCoreBacktraces() {
		let backtrace = backtraceSupport.backtraceType
		let frame = backtraceSupport.frameType
		addMethod("backtrace", to: .exception, CoreBacktraces.exceptionBacktrace)
		addMethod("new", to: backtrace, CoreBacktraces.new)
		addMethod("Str", to: backtrace, CoreBacktraces.text)
		addMethod("full", to: backtrace, CoreBacktraces.full)
		addMethod("gist", to: backtrace, CoreBacktraces.gist)
		addMethod("list", to: backtrace, CoreBacktraces.list)
		addMethod("subname", to: frame, CoreBacktraces.frameSubname)
		addMethod("file", to: frame, CoreBacktraces.frameFile)
		addMethod("line", to: frame, CoreBacktraces.frameLine)
		addMethod("code", to: frame, CoreBacktraces.frameCode)
		addMethod("is-routine", to: frame, CoreBacktraces.frameIsRoutine)
		addMethod("is-hidden", to: frame, CoreBacktraces.frameNo)
		addMethod("is-setting", to: frame, CoreBacktraces.frameNo)
		addMethod("Str", to: frame, CoreBacktraces.frameText)
		addMethod("gist", to: frame, CoreBacktraces.frameText)
	}
}

enum CoreBacktraces {
	// `Exception.backtrace`: a `Backtrace` of what the exception knows
	// about where it comes from; one without frames when it knows
	// nothing. The type object gives the type object `Backtrace`.
	static func exceptionBacktrace(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isException(invocant) else {
			return .object(runtime.types.typeObject(of: runtime.backtraceSupport.backtraceType))
		}
		// The trace is kept by the exception, or absent.
		let trace = runtime.backtrace(of: invocant)
		return runtime.makeBacktrace(trace)
	}

	// `Backtrace.new`: the calls that are running.
	static func new(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let trace = runtime.heap.keep(runtime.rawTrace())
		return runtime.makeBacktrace(trace)
	}

	// The raw trace of the invocant; nil for anything but an instance.
	static func frames(_ runtime: inout Runtime, _ arguments: Arguments) -> Value? {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isBacktrace(invocant) else {
			return nil
		}
		return runtime.heap.field(invocant.ref, BacktraceLayout.frames)
	}

	// `Backtrace.Str`: the lines of an error report.
	static func text(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let trace = frames(&runtime, arguments) else {
			return try CoreExceptions.asAnyOther(runtime.names.str, &runtime, arguments)
		}
		return runtime.heap.makeStr(runtime.traceText(of: trace))
	}

	// `Backtrace.full`: the same lines; no frame is left out of a trace
	// that could be shown here.
	static func full(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let trace = frames(&runtime, arguments) else {
			return runtime.nilValue
		}
		return runtime.heap.makeStr(runtime.traceText(of: trace))
	}

	// `Backtrace.gist`: the number of frames.
	static func gist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let trace = frames(&runtime, arguments) else {
			return try CoreExceptions.asAnyOther(runtime.names.gist, &runtime, arguments)
		}
		let count = runtime.heap.isList(trace) ? runtime.heap.listCount(trace.ref) / 2 : 0
		return runtime.heap.makeStr("Backtrace(\(count) frames)")
	}

	// `Backtrace.list`: the frames, the innermost first.
	static func list(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let trace = frames(&runtime, arguments) else {
			return runtime.nilValue
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let count = runtime.heap.isList(trace) ? runtime.heap.listCount(trace.ref) / 2 : 0
		let result = runtime.heap.keep(runtime.makeEmptyList(capacity: count))
		var index = 0
		while index < count {
			// The invocant keeps the trace, and the trace its pairs.
			let frame = runtime.heap.allocate(type: runtime.backtraceSupport.frameType, fieldCount: BacktraceFrameLayout.fieldCount)
			runtime.heap.setField(frame, BacktraceFrameLayout.code, runtime.heap.listSlot(trace.ref, Int64(index * 2)))
			runtime.heap.setField(frame, BacktraceFrameLayout.line, runtime.heap.listSlot(trace.ref, Int64(index * 2 + 1)))
			runtime.listPush(result, .object(frame))
			index += 1
		}
		return result
	}

	// `Backtrace::Frame.subname`: the name of the code, as an error
	// report has it.
	static func frameSubname(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let frame = runtime.backtraceFrame(arguments[0]) else {
			return runtime.nilValue
		}
		return runtime.heap.makeStr(runtime.traceParts(ofCode: frame.code).name)
	}

	// `Backtrace::Frame.file`: the name of the source of the code.
	static func frameFile(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let frame = runtime.backtraceFrame(arguments[0]) else {
			return runtime.nilValue
		}
		return runtime.heap.makeStr(runtime.traceParts(ofCode: frame.code).file)
	}

	// `Backtrace::Frame.line`: the line, `Nil` when it is not known.
	static func frameLine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let frame = runtime.backtraceFrame(arguments[0]), let line = frame.line else {
			return runtime.nilValue
		}
		return .int(Int64(line))
	}

	// `Backtrace::Frame.code`: the code object of the frame.
	static func frameCode(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let frame = runtime.backtraceFrame(arguments[0]) else {
			return runtime.nilValue
		}
		return .object(frame.code)
	}

	// `Backtrace::Frame.is-routine`: whether the code is a routine and
	// not a bare block.
	static func frameIsRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let frame = runtime.backtraceFrame(arguments[0]) else {
			return .bool(false)
		}
		return .bool(runtime.traceParts(ofCode: frame.code).kind != "block")
	}

	// `is-hidden`, `is-setting`: no. A frame an error report leaves out
	// is never written down, and the code of the runtime itself has no
	// frames.
	static func frameNo(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(false)
	}

	// `Backtrace::Frame.Str`: the line of an error report, with its line
	// end.
	static func frameText(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let frame = runtime.backtraceFrame(arguments[0]) else {
			return try CoreExceptions.asAnyOther(runtime.names.str, &runtime, arguments)
		}
		return runtime.heap.makeStr(runtime.traceLine(ofCode: frame.code, line: frame.line) + "\n")
	}
}
