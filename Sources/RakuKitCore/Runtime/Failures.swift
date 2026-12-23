// `Failure`: an exception that has not been thrown yet.
//
// A routine that cannot do what it was asked returns a `Failure` in place
// of a value (`fail`). Whoever gets it can ask whether it is one, which
// marks it as handled, or use it as if it were the value, which throws the
// exception it carries, there and then.
//
// **The object.** A `Failure` is undefined and false, like a type object,
// and the machine tests both without calling anything. So an instance is
// made with the mark of a type object in its header: every inline test
// answers rightly, and costs what it cost before. What tells an instance
// from the type object `Failure` itself is that it has fields.
//
// **Handled.** The methods that ask about it (`Bool`, `so`, `not`,
// `defined`) and the test of truth of a condition mark it. The test of
// definedness that `//` and `with` compile to does not call anything;
// compiled code follows it, on the side that found nothing defined, with a
// test of truth, which marks. The program can also set the mark itself:
// `.handled` gives it as something to assign to.
//
// **Use.** Turning it into a number or a text, showing it, listing it,
// calling a method it does not have, leaving it as the value of a statement
// nobody reads (`sink`), or storing it into a typed variable throws the
// exception when the `Failure` is not handled. The exception then tells
// where the `Failure` was made, and the report adds where it was thrown
// when that is another place.

extension TypeID {
	/// `Failure`.
	@inlinable @inline(__always)
	public static var failure: TypeID { TypeID(raw: 35) }
}

/// Field indices of a `Failure`.
public enum FailureLayout {
	/// The exception.
	@inlinable @inline(__always)
	public static var exception: Int { 0 }

	/// Whether the failure has been handled: a `Bool`, or a container of
	/// the mark once the program has asked for it as something to assign
	/// to. Read it with ``Runtime/isHandled(_:)``.
	@inlinable @inline(__always)
	public static var handled: Int { 1 }

	/// Where the failure was made: the calls that were running, as
	/// ``Runtime/rawTrace(topLine:)`` lists them, or the lines of an
	/// error report, each with its line end, as one `Str`; absent when
	/// that is not known.
	@inlinable @inline(__always)
	public static var trace: Int { 2 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 3 }
}

extension Heap {
	/// Tells whether a value is an instance where a type asks for one
	/// with `:D`, or refuses one with `:U`: anything defined, and a
	/// `Failure`. An instance of `Failure` carries the mark of a type
	/// object, so that the tests of the machine take it for undefined, but
	/// it is an object like any other to a parameter, a variable and a
	/// smartmatch that ask for an instance.
	///
	/// Only the header is read: the failure is neither handled nor thrown.
	/// For a defined value this costs what ``isDefined(_:)`` costs; the
	/// question about `Failure` is asked only of what looks undefined.
	@inlinable @inline(__always)
	public func isInstance(_ value: Value) -> Bool {
		let content = decont(value)
		guard content.isObject else {
			return !content.isAbsent
		}
		let found = self.header(of: content.ref)
		if !found.isTypeObject {
			return true
		}
		return found.typeID == .failure && Int(found.fieldCount) >= FailureLayout.fieldCount
	}
}

extension InternalFault {
	/// What a program that ends with this failure writes to its standard
	/// error: the message and, when it is known where the failure was
	/// thrown, the calls that were running, one per line, followed by an
	/// empty line. For the exception of a `Failure` the calls are those
	/// that were running when the `Failure` was made; where it was thrown
	/// follows under `Actually thrown at:` when that is another place.
	public var report: String {
		var thrown = ""
		for line in trace {
			thrown += line + "\n"
		}
		var text = message + "\n"
		if originTrace.isEmpty {
			text += thrown
		} else {
			text += originTrace
			if !thrown.isEmpty && !originTrace.hasSuffix(thrown) {
				text += "\nActually thrown at:\n" + thrown
			}
		}
		if !thrown.isEmpty || !originTrace.isEmpty {
			text += "\n"
		}
		return text
	}
}

extension Runtime {
	/// The name of the routine that makes the `Failure` of a `fail`
	/// written in a routine: the arguments of `fail`, then the line it is
	/// written at. No program can write the name.
	public static let failRoutineName = "fail value"

	/// The name of the routine that looks at the value of a statement
	/// nobody reads: one argument. No program can write the name.
	public static let sinkRoutineName = "sink value"

	/// The name of the routine that looks at the value nobody reads of a
	/// call whose result may have something to say about that even when
	/// it is defined (a process that ended badly): one argument. A value
	/// whose type has a method `sink` is asked; any other passes. No
	/// program can write the name.
	public static let sinkResultRoutineName = "sink result"

	/// The name of the routine that tells whether the type of a value has
	/// a method written in a program under a name: two arguments, the
	/// value and the symbol of the name as an `Int`. No program can write
	/// the name.
	public static let hasCodeMethodRoutineName = "has code method"

	/// The name of the routine that ends a `try` whose governed code gave
	/// a value: two arguments, the value and the container of `$!`.
	public static let tryValueRoutineName = "try value"

	/// The name of the routine that makes the `Failure` of a `Failure.new`
	/// written without arguments: one argument, the container of the `$!`
	/// of the routine it is written in. No program can write the name.
	public static let failureFromErrorRoutineName = "failure from error"

	/// Tells whether a value is a `Failure`: an instance, not the type
	/// object. A container reference is not; read its content first.
	public func isFailure(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let header = heap.header(of: value.ref)
		return header.typeID == .failure && Int(header.fieldCount) >= FailureLayout.fieldCount
	}

	/// Tells whether a `Failure` has been handled.
	///
	/// The mark is a `Bool`, or, once the program has asked for it as
	/// something to assign to, a container; whatever the program stored
	/// there counts by its truth, as far as that can be told without
	/// calling anything: a number other than 0 and any other defined value
	/// are true.
	public func isHandled(_ failure: Value) -> Bool {
		let mark = heap.decont(heap.field(failure.ref, FailureLayout.handled))
		if mark.isBool {
			return mark.boolValue
		}
		if mark.isInt {
			return mark.intValue != 0
		}
		return mark.isObject && !heap.header(of: mark.ref).isTypeObject
	}

	/// Marks a `Failure` as handled.
	public mutating func markHandled(_ failure: Value) {
		setHandled(failure, true)
	}

	// Sets the mark of a `Failure`, in the container the program has got
	// hold of when there is one.
	mutating func setHandled(_ failure: Value, _ handled: Bool) {
		let mark = heap.field(failure.ref, FailureLayout.handled)
		if mark.isContainer {
			heap.setField(mark.ref, ScalarLayout.value, .bool(handled))
		} else {
			heap.setField(failure.ref, FailureLayout.handled, .bool(handled))
		}
	}

	/// Makes a `Failure` that carries an exception.
	///
	/// - Parameters:
	///   - exception: The exception; it does not have to be rooted.
	///   - trace: Where the failure is made, as the lines of an error
	///     report, each with its line end; empty when that is not known.
	/// - Returns: The `Failure`; not rooted.
	public mutating func makeFailure(_ exception: Value, trace: String = "") -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(exception)
		let text = trace.isEmpty ? Value.absent : heap.keep(heap.makeStr(trace))
		return makeFailure(exception, rawTrace: text)
	}

	/// Makes a `Failure` that carries an exception and tells where it was
	/// made by the calls that were running, not yet put into words.
	///
	/// - Parameters:
	///   - exception: The exception; it does not have to be rooted.
	///   - rawTrace: What ``rawTrace(topLine:)`` returned, or absent
	///     when the place is not known; it does not have to be rooted.
	/// - Returns: The `Failure`; not rooted.
	public mutating func makeFailure(_ exception: Value, rawTrace: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(exception)
		heap.protect(rawTrace)
		// Undefined and false to every test the machine makes inline.
		let failure = heap.allocate(type: .failure, fieldCount: FailureLayout.fieldCount, flags: .typeObject)
		heap.setField(failure, FailureLayout.exception, heap.decont(exception))
		heap.setField(failure, FailureLayout.handled, .bool(false))
		heap.setField(failure, FailureLayout.trace, rawTrace)
		return .object(failure)
	}

	/// Turns the failure a native function has just described into a
	/// `Failure` to return, in place of throwing it:
	///
	/// ```swift
	/// return runtime.failure(runtime.raise(.divideByZero, message, fields: fields))
	/// ```
	///
	/// The exception is made now, with its attributes. Where the function
	/// was called from is not known to it, so the `Failure` tells where it
	/// is thrown, when it is.
	///
	/// - Parameter raise: What ``raise(_:_:)`` or ``fail(_:_:)`` returned.
	/// - Returns: The `Failure`; not rooted.
	public mutating func failure(_ raise: Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		guard let exception = takeException() else {
			return nilValue
		}
		heap.protect(exception)
		return makeFailure(exception)
	}

	/// Throws the failure a native function has just described so that
	/// the program gets it as a `Failure`, the result of the call:
	///
	/// ```swift
	/// throw runtime.asFailure(runtime.raise(.divideByZero, message, fields: fields))
	/// ```
	///
	/// The loop that made the call catches the throw, makes the `Failure`
	/// there, where it knows the place the call stands at, and puts it
	/// where the result of the call goes; the program goes on behind the
	/// call. So the `Failure` tells where it was made, which one returned
	/// with ``failure(_:)`` cannot. When the throw does not come out of
	/// an instruction that has a result (it passes through native code
	/// that needed the value, or no code of the program made the call), it
	/// is an ordinary throw of the exception.
	///
	/// - Parameter raise: What ``raise(_:_:)`` or ``fail(_:_:)`` returned.
	/// - Returns: The error to throw.
	public mutating func asFailure(_ raise: Raise) -> Raise {
		failureIsPending = true
		return raise
	}

	/// Makes an error that was thrown to become a `Failure`
	/// (``asFailure(_:)``) an ordinary throw again. For native code that
	/// asked for one element among several (an index of a slice) and has
	/// no place for the `Failure` of that one: it catches the error and
	/// throws what this returns. Any other error passes unchanged.
	///
	/// - Parameter raise: The error that was caught.
	/// - Returns: The error to throw.
	public mutating func asThrown(_ raise: Raise) -> Raise {
		failureIsPending = false
		return raise
	}

	/// What whoever called native code from Swift, outside of any loop,
	/// does with a throw made by ``asFailure(_:)``: takes the pending
	/// failure as the `Failure` the program would have got.
	///
	/// - Returns: The `Failure`, not rooted and without a place it was
	///   made at; `nil`, with whatever is pending left alone, when the
	///   last throw was not made that way (``failureIsPending``).
	public mutating func takeFailure() -> Value? {
		guard failureIsPending else {
			return nil
		}
		failureIsPending = false
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		guard let exception = takeException() else {
			return nil
		}
		heap.protect(exception)
		return makeFailure(exception)
	}

	// Native code called by the instruction in front of `pc`, in the
	// topmost frame of `task`, has thrown what is to be a `Failure`. The
	// `Failure` is made, with the calls that are running as the place it
	// was made at, and becomes the result of the instruction; the result
	// is where the frame goes on. Nil, with the failure still pending as
	// an ordinary exception, when the instruction has no result to give.
	mutating func deliverFailure(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>) -> UnsafePointer<UInt64>? {
		guard task.pointee.frameCount > 0, pendingFault != nil, !exiting, !returning, !resuming,
			pendingCategory == ExceptionCategories.catch.rawValue
		else {
			return nil
		}
		let word = (pc - 1).pointee
		switch Instruction.opcode(word) {
		case .callNative, .callMethod, .control, .add, .sub, .mul, .mod, .addImm, .mulImm, .modImm, .neg, .concat, .atPos:
			break
		default:
			return nil
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		guard let taken = takeException() else {
			return nil
		}
		let exception = heap.keep(taken)
		let trace = rawTrace(task, top: task.pointee.frameCount - 1, from: pc, topLine: nil, floor: 0)
		let made = makeFailure(exception, rawTrace: trace)
		let frame = task.pointee.frames[task.pointee.frameCount - 1]
		task.pointee.registers[Int(frame.base) + Instruction.a(word)] = made
		return pc
	}

	/// Describes the exception of a `Failure` as thrown and marks the
	/// `Failure` as handled: what every use of an unhandled one does.
	///
	/// - Parameter failure: A `Failure`, in rooted memory.
	/// - Returns: The error to throw.
	public mutating func raise(failure: Value) -> Raise {
		markHandled(failure)
		let trace = heap.field(failure.ref, FailureLayout.trace)
		let origin = traceText(of: trace)
		let error = raiseObject(heap.field(failure.ref, FailureLayout.exception), keepingOrigin: false, asControl: false)
		pendingFault?.originTrace = origin
		// The exception tells where the `Failure` was made from now on.
		let thrown = heap.permanentRoot(core.pendingException)
		if isException(thrown) && heap.isList(trace) {
			heap.setField(thrown.ref, ExceptionLayout.backtrace, trace)
		}
		return resumable(error)
	}

	// Tells whether a value nobody reads is to be asked what it thinks of
	// that: an object, outside of a container, whose class has a method
	// `sink` written in a program. A value in a container is an item
	// somebody put away; the methods the library gives every value say
	// nothing.
	@inline(never)
	func hasSinkMethod(_ value: Value) -> Bool {
		guard value.isObject, !heap.header(of: value.ref).isTypeObject else {
			return false
		}
		let type = heap.typeID(of: value)
		guard type != .null else {
			return false
		}
		return types.findMethod(classSupport.sink, in: type).kind == .code
	}

	// Tells whether a value, outside of a container, is an object or a
	// type object of a class that has a method `defined` written in the
	// language: such a value says itself whether it is defined.
	func hasDefinedMethod(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let type = heap.typeID(of: value)
		guard type != .null else {
			return false
		}
		return types.findMethod(classSupport.defined, in: type).kind == .code
	}

	/// Throws the exception of a value that is an unhandled `Failure`;
	/// does nothing for any other value. This is what happens to the
	/// value of a statement nobody reads.
	///
	/// - Parameter value: The value, in rooted memory.
	public mutating func sink(_ value: Value) throws(Raise) {
		let content = heap.decont(value)
		if isFailure(content) && !isHandled(content) {
			throw raise(failure: content)
		}
	}

	// What a `Failure` says of itself as a text: the message of its
	// exception and where it was made.
	mutating func failureText(_ failure: Value) -> String {
		let message = exceptionMessage(of: heap.field(failure.ref, FailureLayout.exception))
		return message + "\n" + traceText(of: heap.field(failure.ref, FailureLayout.trace))
	}

	// The exception a `Failure` is made of from the arguments of `fail`
	// or of `Failure.new`: none is "Failed", an exception is itself, any
	// other single value the payload of an `X::AdHoc`, several are joined
	// into its message. The arguments lie in rooted memory; the result is
	// not rooted.
	mutating func failureException(_ arguments: Arguments, from first: Int, count: Int) throws(Raise) -> Value {
		if count == 0 {
			return makeException(.adHoc, message: "Failed")
		}
		if count == 1 {
			let value = heap.decont(arguments[first])
			if isException(value) {
				return value
			}
			if value.isObject && value != nilValue && heap.header(of: value.ref).isTypeObject
				&& types.isSubtype(heap.typeID(of: value), of: .exception)
			{
				// The type object of an exception class: the message
				// names it, as that of `die` with one does. Any other
				// type object is a payload that says nothing.
				return makeException(.adHoc, message: "Failed with undefined \(typeName(of: value))")
			}
			return makeAdHoc(payload: value)
		}
		var text = ""
		var index = first
		while index < first + count {
			text += try stringify(arguments[index])
			index += 1
		}
		return makeException(.adHoc, message: text)
	}
}

enum CoreFailures {
	// The maker of the `Failure` of a `fail`: the arguments of `fail`,
	// then the line `fail` is written at. Where the routines that are
	// running were called from is written into the `Failure` now, while
	// their frames stand.
	static func failValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 1 else {
			throw runtime.fail(.wrongArgumentCount, "fail needs the line it is written at")
		}
		let line = arguments[arguments.count - 1]
		if arguments.count == 2 {
			// A `Failure` that is failed with is the one returned, armed
			// again: whoever handled it has not handled it for the caller.
			let given = runtime.heap.decont(arguments[0])
			if runtime.isFailure(given) {
				runtime.setHandled(given, false)
				return given
			}
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let exception = runtime.heap.keep(try runtime.failureException(arguments, from: 0, count: arguments.count - 1))
		// Only the calls are written down; they are put into words when
		// somebody asks.
		let trace = runtime.rawTrace(topLine: line.isInt ? Int(line.intValue) : nil)
		return runtime.makeFailure(exception, rawTrace: trace)
	}

	// The value of a statement nobody reads. A sequence outside of a
	// container is run for what its producer does.
	//
	// Returns whether the value is an object with a method `sink` written
	// in a program. That method is for the code that asked to call, by an
	// instruction of its own: called from here it would run on the native
	// stack, and a `take` in it could not suspend its `gather`.
	static func sinkValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count > 0 else {
			return .bool(false)
		}
		try runtime.sink(arguments[0])
		if runtime.isSeq(arguments[0]) {
			try runtime.drain(arguments[0])
			return .bool(false)
		}
		return .bool(runtime.classSupport.sinkMethodCount != 0 && runtime.hasSinkMethod(arguments[0]))
	}

	// The value nobody reads of a call whose result knows what being
	// unread means: a `Failure` is thrown like anywhere else, and an
	// instance of a type with a method `sink` is asked.
	static func sinkResult(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count > 0 else {
			return runtime.nilValue
		}
		try runtime.sink(arguments[0])
		let content = runtime.heap.decont(arguments[0])
		guard content.isObject, !runtime.heap.header(of: content.ref).isTypeObject else {
			return runtime.nilValue
		}
		let name = runtime.symbols.intern("sink")
		if runtime.findMethod(name, on: content).isPresent {
			// The argument lies in a register, which keeps it alive.
			_ = try runtime.callMethod(name, on: content)
		}
		return runtime.nilValue
	}

	// Tells whether the type of a value, a type object included, has a
	// method written in a program under a name. Two arguments: the value
	// and the symbol of the name, as an `Int`. Compiled code asks before
	// it gives a method call a meaning of its own (`.return`): a method
	// a class declares under the name comes first.
	static func hasCodeMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "has-code-method", &runtime)
		let value = runtime.heap.decont(arguments[0])
		guard value.isObject, arguments[1].isInt else {
			return .bool(false)
		}
		let type = runtime.heap.typeID(of: value)
		guard type != .null else {
			return .bool(false)
		}
		let name = Symbol(id: UInt32(truncatingIfNeeded: arguments[1].intValue))
		return .bool(runtime.types.findMethod(name, in: type).kind == .code)
	}

	// The end of a `try` whose governed code gave a value: a `Failure`
	// that is not handled counts as thrown. Its exception goes into `$!`
	// (the second argument) and the value of the `try` is `Nil`.
	static func tryValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "try", &runtime)
		let value = runtime.heap.decont(arguments[0])
		guard runtime.isFailure(value), !runtime.isHandled(value) else {
			return arguments[0]
		}
		runtime.markHandled(value)
		if arguments[1].isContainer {
			runtime.heap.setField(arguments[1].ref, ScalarLayout.value, runtime.heap.field(value.ref, FailureLayout.exception))
		}
		return runtime.nilValue
	}

	// `Failure.new`: with nothing "Failed", with a text or an exception a
	// failure of that.
	static func new(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// Called on a failure nobody has handled, it is a use of that
		// failure like any other method: its exception is thrown.
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.isFailure(invocant) && !runtime.isHandled(invocant) {
			throw runtime.raise(failure: invocant)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if arguments.count == 1 {
			// The form a failure is written out in: the exception by
			// name. What is passed as its backtrace is not kept; the
			// failure tells of where this one is made.
			let index = runtime.namedIndex("exception", of: arguments)
			if index >= 0 {
				let named = runtime.heap.decont(runtime.namedArgumentValue(at: index, of: arguments))
				if runtime.isException(named) {
					return runtime.makeFailure(named)
				}
			}
		}
		let exception = runtime.heap.keep(try runtime.failureException(arguments, from: 1, count: arguments.count - 1))
		return runtime.makeFailure(exception)
	}

	// `Failure.new` written without arguments: the argument is the `$!` of
	// the routine it stands in. The exception it holds is what the
	// `Failure` carries; without one the `Failure` is as `new` makes it.
	static func newFromError(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			let current = runtime.heap.decont(arguments[0])
			if runtime.isException(current) {
				return runtime.makeFailure(current)
			}
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let exception = runtime.heap.keep(runtime.makeException(.adHoc, message: "Failed"))
		return runtime.makeFailure(exception)
	}

	static func exception(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard runtime.isFailure(arguments[0]) else {
			return runtime.nilValue
		}
		return runtime.heap.field(arguments[0].ref, FailureLayout.exception)
	}

	// `.handled`: the mark, as something the program can assign to. The
	// container is made the first time somebody asks; a `Failure` nobody
	// asks keeps a plain `Bool`.
	static func handled(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isFailure(invocant) else {
			return .bool(false)
		}
		let mark = runtime.heap.field(invocant.ref, FailureLayout.handled)
		if mark.isContainer {
			return mark
		}
		// Nothing allocates between the container being made and the
		// `Failure` holding it.
		let container = runtime.makeScalar(descriptor: runtime.core.defaultDescriptor)
		runtime.heap.setField(container.ref, ScalarLayout.value, mark)
		runtime.heap.setField(invocant.ref, FailureLayout.handled, container)
		return container
	}

	// `.Bool` and `.so`, `.defined`: no, and asking handles it.
	static func no(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if runtime.isFailure(arguments[0]) {
			runtime.markHandled(arguments[0])
		}
		return .bool(false)
	}

	// `.not`: yes, and asking handles it.
	static func yes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if runtime.isFailure(arguments[0]) {
			runtime.markHandled(arguments[0])
		}
		return .bool(true)
	}

	// `.Str` and `.gist`: an unhandled failure is thrown; a handled one
	// says so, with its message and where it was made. The type object
	// shows as every type object does.
	static func text(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.isFailure(invocant) else {
			return runtime.heap.makeStr("(Failure)")
		}
		guard runtime.isHandled(invocant) else {
			throw runtime.raise(failure: invocant)
		}
		let text = "(HANDLED) " + runtime.failureText(invocant)
		return runtime.heap.makeStr(text)
	}

	// `.Numeric` and `.Num`: thrown, or not a number once handled.
	static func numeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if runtime.isFailure(invocant) && !runtime.isHandled(invocant) {
			throw runtime.raise(failure: invocant)
		}
		return .num(.nan)
	}

	// `.Int`: thrown, or the type `Int` once handled.
	static func int(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if runtime.isFailure(invocant) && !runtime.isHandled(invocant) {
			throw runtime.raise(failure: invocant)
		}
		return .object(runtime.types.typeObject(of: .int))
	}

	// `.self`, `.list`: thrown, or the failure itself once handled.
	static func itself(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if runtime.isFailure(invocant) && !runtime.isHandled(invocant) {
			throw runtime.raise(failure: invocant)
		}
		return invocant
	}

	// `.sink`: thrown, or nothing once handled.
	static func sink(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.sink(arguments[0])
		return runtime.nilValue
	}

	// A method a `Failure` does not have: the exception is thrown,
	// handled or not. The type object answers as `Nil` does.
	static func fallback(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.isFailure(invocant) else {
			return runtime.nilValue
		}
		throw runtime.raise(failure: invocant)
	}
}

extension Runtime {
	/// Installs the type `Failure`'s methods and the routines compiled
	/// code calls for `fail`, for statements nobody reads the value of and
	/// for `try`. Called once, when the runtime is created.
	mutating func installCoreFailures() {
		registerRoutine(Runtime.failRoutineName, CoreFailures.failValue)
		registerRoutine(Runtime.sinkRoutineName, CoreFailures.sinkValue)
		registerRoutine(Runtime.sinkResultRoutineName, CoreFailures.sinkResult)
		registerRoutine(Runtime.hasCodeMethodRoutineName, CoreFailures.hasCodeMethod)
		registerRoutine(Runtime.tryValueRoutineName, CoreFailures.tryValue)
		addMethod("new", to: .failure, CoreFailures.new)
		addMethod("exception", to: .failure, CoreFailures.exception)
		addMethod("handled", to: .failure, CoreFailures.handled)
		addMethod("Bool", to: .failure, CoreFailures.no)
		addMethod("so", to: .failure, CoreFailures.no)
		addMethod("defined", to: .failure, CoreFailures.no)
		addMethod("not", to: .failure, CoreFailures.yes)
		addMethod("Str", to: .failure, CoreFailures.text)
		addMethod("gist", to: .failure, CoreFailures.text)
		addMethod("Numeric", to: .failure, CoreFailures.numeric)
		addMethod("Num", to: .failure, CoreFailures.numeric)
		addMethod("Int", to: .failure, CoreFailures.int)
		addMethod("self", to: .failure, CoreFailures.itself)
		addMethod("list", to: .failure, CoreFailures.itself)
		addMethod("sink", to: .failure, CoreFailures.sink)
		setFallbackMethod(of: .failure, CoreFailures.fallback)
	}
}
