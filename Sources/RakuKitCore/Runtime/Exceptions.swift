// Exceptions: their classes, how native code throws them, and how the
// machine finds the handler.
//
// The path of an exception:
//
// 1. Native code describes the failure (`raise`, `fail`) and throws the
//    empty Swift error `Raise`. Swift unwinds the *native* frames up to the
//    interpreter loop that made the native call. The frames of the virtual
//    machine are untouched by that: they are not on the native stack.
// 2. The loop looks for a handler among its frames, innermost first, with
//    every frame still in place. A frame is protected by the handlers of its
//    code whose range contains the position the frame is at.
// 3. The handler decides what happens. `try` drops the frames above its own,
//    stores the exception into the frame's `$!` and continues after the
//    protected code. A handler that runs a block (`CATCH`, `CONTROL`) will
//    call that block on top of the frames that are still there, and only
//    afterwards either drop them or, for `.resume`, return into them.
// 4. When no frame of the loop has a handler, the loop gives up. If it was
//    entered from a native function, that function sees a `Raise` in turn,
//    the frames of the loop are dropped, and the search goes on in the loop
//    below. A native function in between ends what could be resumed, which
//    is why code that has to be resumable across a callback is not native.
// 5. At the bottom the host gets the description: class name, message,
//    line.
//
// The exception *object* is made when a handler takes the failure, or when
// the program threw one itself. A failure that travels all the way to the
// host never needs one.

/// The name of an exception class.
///
/// Native code names the class of what it throws; the runtime finds the
/// type by that name when the exception is made. A throw site therefore
/// does not care where the class is defined: in the runtime, as now, or in
/// Raku code loaded at start.
///
/// The classes the core itself throws are constants here. A module that
/// throws a class of its own declares a constant the same way and defines
/// the class once, with ``Runtime/defineExceptionType(_:parent:)``:
///
/// ```swift
/// extension ExceptionName {
/// 	static let strNumeric = ExceptionName("X::Str::Numeric")
/// }
/// …
/// runtime.defineExceptionType(.strNumeric)
/// ```
public struct ExceptionName: Sendable, Hashable {
	/// The full name of the class, for example `X::Numeric::DivideByZero`.
	public let name: String

	/// Names a class.
	public init(_ name: String) {
		self.name = name
	}

	/// `Exception`.
	public static let exception = ExceptionName("Exception")
	/// `X::AdHoc`: `die` with a value that is not an exception, and every
	/// failure that has no class of its own.
	public static let adHoc = ExceptionName("X::AdHoc")
	/// `X::Numeric::Overflow`.
	public static let numericOverflow = ExceptionName("X::Numeric::Overflow")
	/// `X::Numeric::Underflow`.
	public static let numericUnderflow = ExceptionName("X::Numeric::Underflow")
	/// `X::Numeric::DivideByZero`.
	public static let divideByZero = ExceptionName("X::Numeric::DivideByZero")
	/// `X::Numeric::CannotConvert`.
	public static let numericCannotConvert = ExceptionName("X::Numeric::CannotConvert")
	/// `X::Numeric::Uninitialized`.
	public static let numericUninitialized = ExceptionName("X::Numeric::Uninitialized")
	/// `X::Str::Numeric`.
	public static let strNumeric = ExceptionName("X::Str::Numeric")
	/// `X::TypeCheck`.
	public static let typeCheck = ExceptionName("X::TypeCheck")
	/// `X::TypeCheck::Assignment`.
	public static let typeCheckAssignment = ExceptionName("X::TypeCheck::Assignment")
	/// `X::TypeCheck::Binding`.
	public static let typeCheckBinding = ExceptionName("X::TypeCheck::Binding")
	/// `X::TypeCheck::Binding::Parameter`.
	public static let typeCheckBindingParameter = ExceptionName("X::TypeCheck::Binding::Parameter")
	/// `X::Assignment::RO`.
	public static let assignmentRO = ExceptionName("X::Assignment::RO")
	/// `X::Method::NotFound`.
	public static let methodNotFound = ExceptionName("X::Method::NotFound")
	/// `X::NYI`.
	public static let notYetImplemented = ExceptionName("X::NYI")
	/// `X::NoZeroArgMeaning`.
	public static let noZeroArgMeaning = ExceptionName("X::NoZeroArgMeaning")
	/// `X::Multi::NoMatch`.
	public static let multiNoMatch = ExceptionName("X::Multi::NoMatch")
	/// `X::Multi::Ambiguous`.
	public static let multiAmbiguous = ExceptionName("X::Multi::Ambiguous")
	/// `X::OutOfRange`.
	public static let outOfRange = ExceptionName("X::OutOfRange")
	/// `X::Parameter::InvalidConcreteness`.
	public static let invalidConcreteness = ExceptionName("X::Parameter::InvalidConcreteness")
	/// `RakuKit::InternalError`: a limit of the interpreter itself.
	public static let internalError = ExceptionName("RakuKit::InternalError")

	// The classes every runtime starts with, each after its parent.
	// `Exception` and `X::AdHoc` are defined with the core types, because
	// their numbers are fixed.
	static let coreClasses: [(name: ExceptionName, parent: ExceptionName)] = [
		(.numericOverflow, .exception),
		(.numericUnderflow, .exception),
		(.divideByZero, .exception),
		(.numericCannotConvert, .exception),
		(.numericUninitialized, .exception),
		(.strNumeric, .exception),
		(.typeCheck, .exception),
		(.typeCheckAssignment, .typeCheck),
		(.typeCheckBinding, .typeCheck),
		(.typeCheckBindingParameter, .typeCheckBinding),
		(.assignmentRO, .exception),
		(.methodNotFound, .exception),
		(.notYetImplemented, .exception),
		(.noZeroArgMeaning, .exception),
		(.multiNoMatch, .exception),
		(.multiAmbiguous, .exception),
		(.outOfRange, .exception),
		(.invalidConcreteness, .exception),
		(.internalError, .exception),
	]
}

/// The native side of exceptions, and the pattern for throwing one.
///
/// **Throwing from native code** is one line, with the class and the
/// message:
///
/// ```swift
/// throw runtime.raise(.divideByZero, "Attempt to divide \(shown) by zero using div")
/// ```
///
/// - the class is an ``ExceptionName``: a constant of the core, or one the
///   module declared for itself;
/// - the message is the complete text a person reads, as the language words
///   it;
/// - `raise` allocates nothing. Whatever the function holds, rooted or
///   not, it can throw: the exception object is made later, and only if the
///   program catches the failure;
/// - a helper that builds the failure returns the `Raise` and lets its
///   caller throw, as `runtime.raise` itself does.
///
/// `runtime.fail(code, message)` still works and throws the class that
/// goes with the code (see ``InternalFault/Code/exceptionName``). New code
/// names the class.
///
/// **Throwing an object** the program made, or one built here with
/// attributes of its own, is `throw runtime.raise(exception: value)`.
enum CoreExceptions {
	// `die`. An exception is thrown as it is; any other single value
	// becomes the payload of an `X::AdHoc`; several values are joined into
	// its message.
	static func die(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 0 {
			throw runtime.raise(.adHoc, "Died")
		}
		if arguments.count == 1 {
			let value = runtime.heap.decont(arguments[0])
			if runtime.isException(value) {
				throw runtime.raise(exception: value)
			}
			throw runtime.raise(exception: runtime.makeAdHoc(payload: value))
		}
		var text = ""
		var index = 0
		while index < arguments.count {
			text += try runtime.stringify(arguments[index])
			index += 1
		}
		throw runtime.raise(.adHoc, text)
	}

	// `die` written without arguments: the argument is the `$!` of the
	// routine the `die` stands in. The exception it holds is thrown again,
	// the same object; without one this is `die` proper.
	static func dieAgain(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			let current = runtime.heap.decont(arguments[0])
			if runtime.isException(current) {
				throw runtime.raise(exception: current)
			}
		}
		throw runtime.raise(.adHoc, "Died")
	}

	// `Exception.message`: the message as a string.
	static func exceptionMessage(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let text = runtime.exceptionMessage(of: arguments[0])
		return runtime.heap.makeStr(text)
	}

	// What a method does for an invocant that is not an exception object:
	// the type object `Exception` or one of its kin, which is to behave
	// like every other type object. The method is found where `Any` has
	// it.
	static func asAnyOther(_ name: Symbol, _ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let entry = runtime.types.findMethod(name, in: .any)
		guard entry.isPresent else {
			return runtime.heap.makeStr(runtime.typeName(of: arguments[0]))
		}
		return try runtime.invoke(entry, arguments)
	}

	// `Exception.Str`: the message of an exception.
	static func exceptionStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard runtime.isException(arguments[0]) else {
			return try asAnyOther(runtime.names.str, &runtime, arguments)
		}
		return try exceptionMessage(&runtime, arguments)
	}

	// `Exception.gist`: the message of an exception. The type object of an
	// exception class shows as every type object does, by the last part of
	// its name in parentheses: `(AdHoc)` for `X::AdHoc`.
	static func exceptionGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if runtime.isException(invocant) {
			return try exceptionMessage(&runtime, arguments)
		}
		if invocant.isObject && runtime.heap.header(of: invocant.ref).isTypeObject {
			// The parts of a name are separated by `::`; cutting at every
			// colon leaves the last part last.
			let name = runtime.typeName(of: invocant)
			let short = name.split(separator: ":").last.map { String($0) } ?? name
			return runtime.heap.makeStr("(\(short))")
		}
		return try asAnyOther(runtime.names.gist, &runtime, arguments)
	}

	// `X::AdHoc.payload`: the value `die` was given.
	static func adHocPayload(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.isException(invocant) else {
			return runtime.nilValue
		}
		return runtime.heap.field(invocant.ref, ExceptionLayout.payload)
	}
}

extension Runtime {
	// MARK: Classes

	/// Finds a type by its name.
	///
	/// - Returns: The type, or `nil` when no type has the name. Of several
	///   types defined under one name the last one answers.
	public func findType(named name: String) -> TypeID? {
		guard let symbol = symbols.lookup(name) else {
			return nil
		}
		return typeNames[symbol]
	}

	/// Defines an exception class, unless a type of that name exists.
	///
	/// - Parameters:
	///   - name: The class.
	///   - parent: The class it inherits from, defined on the way if need
	///     be; `Exception` when left out.
	/// - Returns: The type.
	@discardableResult
	public mutating func defineExceptionType(_ name: ExceptionName, parent: ExceptionName = .exception) -> TypeID {
		if let existing = findType(named: name.name) {
			return existing
		}
		let parentType = name == parent ? TypeID.exception : defineExceptionType(parent)
		guard let type = try? defineType(name: name.name, parents: [parentType]) else {
			fatalError("RakuKit: the exception class \(name.name) cannot be defined")
		}
		return type
	}

	mutating func installCoreExceptions() {
		for entry in ExceptionName.coreClasses {
			defineExceptionType(entry.name, parent: entry.parent)
		}
		registerRoutine("die", CoreExceptions.die)
		intrinsics.dieAgain = natives.register(name: "die-again", CoreExceptions.dieAgain)
		addMethod("message", to: .exception, CoreExceptions.exceptionMessage)
		addMethod("Str", to: .exception, CoreExceptions.exceptionStr)
		addMethod("gist", to: .exception, CoreExceptions.exceptionGist)
		addMethod("payload", to: .adHoc, CoreExceptions.adHocPayload)
	}

	/// Tells whether a value is an exception: an instance of `Exception` or
	/// of a class derived from it. A container reference is not; read its
	/// content first.
	public func isException(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let header = heap.header(of: value.ref)
		return !header.isTypeObject
			&& Int(header.fieldCount) >= ExceptionLayout.fieldCount
			&& types.isSubtype(header.typeID, of: .exception)
	}

	// MARK: Making exceptions

	/// Makes an exception of a class with a message.
	///
	/// - Parameters:
	///   - name: The class; a class that is not defined yet is defined as
	///     a direct child of `Exception`.
	///   - message: The message.
	/// - Returns: The exception; not rooted.
	public mutating func makeException(_ name: ExceptionName, message: String) -> Value {
		let type = defineExceptionType(name)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let text = heap.keep(heap.makeStr(message))
		let exception = heap.allocate(type: type, fieldCount: ExceptionLayout.fieldCount)
		heap.setField(exception, ExceptionLayout.payload, text)
		return .object(exception)
	}

	/// Makes the `X::AdHoc` that carries a value.
	///
	/// - Parameter payload: The value; its text is the message.
	/// - Returns: The exception; not rooted.
	public mutating func makeAdHoc(payload: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(payload)
		let exception = heap.allocate(type: .adHoc, fieldCount: ExceptionLayout.fieldCount)
		heap.setField(exception, ExceptionLayout.payload, heap.decont(payload))
		return .object(exception)
	}

	/// The message of an exception: what `.message` returns.
	///
	/// - Parameter exception: An exception, in rooted memory; a container
	///   is replaced by its content.
	/// - Returns: The message. A value that is not an exception gives the
	///   name of its type.
	public mutating func exceptionMessage(of exception: Value) -> String {
		let object = heap.decont(exception)
		guard isException(object) else {
			return typeName(of: object)
		}
		let payload = heap.field(object.ref, ExceptionLayout.payload)
		if heap.isStr(payload) {
			return heap.string(of: payload)
		}
		if payload.isAbsent {
			return ""
		}
		do {
			return try stringify(payload)
		} catch {
			// A payload that cannot be shown must not replace the
			// exception it belongs to.
			clearPendingFailure()
			return typeName(of: payload)
		}
	}

	// MARK: Throwing

	/// Describes a failure and returns the error to throw. This is the
	/// function the `fail` of the earlier interface has become; it throws
	/// the exception class that goes with the code.
	///
	/// ```swift
	/// throw runtime.fail(.integerOverflow, "Int overflow in addition")
	/// ```
	///
	/// - Parameters:
	///   - code: The kind of the failure.
	///   - message: A description for the person reading the error.
	/// - Returns: The error to throw.
	public mutating func fail(_ code: InternalFault.Code, _ message: String) -> Raise {
		pendingFault = InternalFault(code: code, message: message)
		pendingThrowDepth = -1
		heap.setPermanentRoot(core.pendingException, to: .absent)
		return Raise()
	}

	/// Describes an exception of a class and returns the error to throw.
	///
	/// ```swift
	/// throw runtime.raise(.divideByZero, "Attempt to divide 5 by zero using div")
	/// ```
	///
	/// Nothing is allocated here. The exception object is made when a
	/// handler of the program takes the exception; an exception nothing
	/// catches reaches the host as its class name and message.
	///
	/// - Parameters:
	///   - name: The class of the exception.
	///   - message: The message, complete.
	/// - Returns: The error to throw.
	public mutating func raise(_ name: ExceptionName, _ message: String) -> Raise {
		pendingFault = InternalFault(code: .exception, message: message, typeName: name.name)
		pendingThrowDepth = -1
		heap.setPermanentRoot(core.pendingException, to: .absent)
		return Raise()
	}

	/// Makes an exception object the pending failure and returns the error
	/// to throw.
	///
	/// - Parameter exception: An exception. It does not have to be rooted
	///   when it is passed; a value that is not an exception is wrapped in
	///   an `X::AdHoc`.
	/// - Returns: The error to throw.
	public mutating func raise(exception: Value) -> Raise {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var thrown = heap.keep(heap.decont(exception))
		if !isException(thrown) {
			thrown = heap.keep(makeAdHoc(payload: thrown))
		}
		// The message is read before the exception becomes pending:
		// reading it can call methods, and a failure in one of them would
		// take the place of this one.
		let message = exceptionMessage(of: thrown)
		pendingFault = InternalFault(code: .exception, message: message, typeName: typeName(of: thrown))
		pendingThrowDepth = -1
		heap.setPermanentRoot(core.pendingException, to: thrown)
		return Raise()
	}

	/// Returns the description of the pending failure and forgets the
	/// failure. Whoever catches a ``Raise`` and does not pass it on calls
	/// this, or ``takeException()``.
	public mutating func takeFault() -> InternalFault? {
		let fault = pendingFault
		clearPendingFailure()
		return fault
	}

	/// Returns the pending failure as an exception object, making the
	/// object if the failure did not have one yet, and forgets the failure.
	///
	/// - Returns: The exception, not rooted; `nil` when nothing is pending.
	public mutating func takeException() -> Value? {
		guard pendingFault != nil else {
			return nil
		}
		let exception = pendingExceptionObject()
		clearPendingFailure()
		return exception
	}

	mutating func clearPendingFailure() {
		pendingFault = nil
		pendingThrowDepth = -1
		heap.setPermanentRoot(core.pendingException, to: .absent)
	}

	// The pending failure as an object, made now if it was only a
	// description so far. It stays pending, and rooted as such.
	mutating func pendingExceptionObject() -> Value {
		let existing = heap.permanentRoot(core.pendingException)
		var exception = existing
		if existing.isAbsent {
			let fault = pendingFault ?? InternalFault(code: .invalidOperand, message: "The program failed without a description")
			exception = makeException(ExceptionName(fault.typeName), message: fault.message)
			heap.setPermanentRoot(core.pendingException, to: exception)
		}
		// Where it was thrown, unless it has been thrown before: an
		// exception thrown again keeps its origin.
		if isException(exception) && heap.field(exception.ref, ExceptionLayout.frame).isAbsent {
			if pendingThrowDepth >= 0 {
				heap.setField(exception.ref, ExceptionLayout.frame, .int(Int64(pendingThrowDepth)))
			}
			if let line = pendingFault?.line {
				heap.setField(exception.ref, ExceptionLayout.line, .int(Int64(line)))
			}
		}
		return exception
	}

	// MARK: Handlers

	// What `findHandler` answers when the loop that asks has no frame left
	// to run: an address no instruction has.
	static var loopEnded: UnsafePointer<UInt64> {
		UnsafePointer<UInt64>(bitPattern: 8).unsafelyUnwrapped
	}

	// Looks for the handler of the pending failure among the frames of one
	// interpreter loop: from the topmost frame down to `floor`, the frame
	// the loop was entered for. `pc` is the loop's program counter, just
	// past the instruction that failed.
	//
	// When a handler takes the failure, its action is carried out and the
	// result is the instruction to continue at, in what is then the topmost
	// frame. Otherwise nothing has changed and the result is nil.
	//
	// A third outcome is ``loopEnded``: the frame the loop was entered for
	// has been ended by a `return` from further up, and the loop has
	// nothing to go on with. It is told by the result, so that the loop
	// reads no state of the runtime to find out.
	@inline(never)
	mutating func findHandler(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>, floor: Int) -> UnsafePointer<UInt64>? {
		if returnEndedLoop {
			// A control instruction ended the frame and threw to say so;
			// no failure is pending.
			returnEndedLoop = false
			return Runtime.loopEnded
		}
		noteFaultLocation(task, pc)
		// A `return` on its way to its routine is not an exception either:
		// it ends at the frame of that routine, wherever that is, and no
		// handler in between takes it.
		if returning {
			let next = finishPendingReturn(task, floor: floor)
			if returnEndedLoop {
				returnEndedLoop = false
				return Runtime.loopEnded
			}
			return next
		}
		// An `exit` on its way out is not an exception: nothing takes it.
		guard pendingFault != nil, !exiting else {
			return nil
		}
		// Everything thrown so far is an ordinary exception; control
		// exceptions will carry their own category.
		let category = ExceptionCategories.catch.rawValue
		let frames = task.pointee.frames
		var depth = task.pointee.frameCount - 1
		// The position of a frame is the instruction before the one it
		// would continue with: the failing one, or the call it waits in.
		var position = pc
		while depth >= floor {
			let code = heap.codeObject(of: frames[depth].callee)
			let info = heap.codePayload(code)
			let count = Int(info.pointee.handlerCount)
			if count > 0 {
				let at = UInt32(truncatingIfNeeded: (position - UnsafePointer(info.pointee.entry.instructions)) - 1)
				var index = 0
				while index < count {
					let handler = info.pointee.handlers[index]
					if at >= handler.start && at < handler.end && handler.categories.rawValue & category != 0 {
						return enterHandler(task, depth, handler, UnsafePointer(info.pointee.entry.instructions))
					}
					index += 1
				}
			}
			// The frame the loop was entered for has no return address;
			// the frames above it all have one.
			guard depth > floor, let returnPC = frames[depth].returnPC else {
				break
			}
			position = returnPC
			depth -= 1
		}
		return nil
	}

	// Carries out a handler that takes the pending failure, in the frame at
	// `depth`.
	mutating func enterHandler(
		_ task: UnsafeMutablePointer<VMTask>,
		_ depth: Int,
		_ handler: HandlerInfo,
		_ instructions: UnsafePointer<UInt64>
	) -> UnsafePointer<UInt64> {
		// The object is made while every frame is still a root.
		let exception = pendingExceptionObject()
		switch handler.action {
		case .unwindAndStore:
			unwindFrames(task, to: depth + 1)
			let record = task.pointee.frames[depth]
			task.pointee.top = Int(record.limit)
			let slot = task.pointee.registers + Int(record.base) + Int(handler.register)
			// The exception goes into the variable as it is: what was
			// thrown is what the program finds there, whatever the
			// variable would accept in an assignment.
			if slot.pointee.isContainer {
				heap.setField(slot.pointee.ref, ScalarLayout.value, exception)
			} else {
				slot.pointee = exception
			}
		}
		clearPendingFailure()
		return instructions + Int(handler.target)
	}
}
