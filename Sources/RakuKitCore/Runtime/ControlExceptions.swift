// Control exceptions: `next`, `last`, `redo`, `warn` and a `return` that a
// `CONTROL` block gets to see, and the methods that throw an exception
// object again or resume it.
//
// A control exception travels the way an exception does, as a pending
// failure and a thrown `Raise`, and is told apart by its category
// (`Runtime.pendingCategory`). Handlers name the categories they take, so
// a `try` never sees a `next` and a loop never sees a `die`.
//
// Code that stands in the frame of its loop does not throw at all: the
// compiler emits a jump. What is thrown here comes from a frame further
// in: a routine called in the loop, a block passed on, a `CATCH`.
//
// What happens to one that no handler takes depends on its kind, and is
// decided where the search ends (`Runtime.dispatchPending`): a warning is
// written to the standard error of the program and the program goes on; a
// `next`, `last` or `redo` becomes the exception `X::ControlFlow`, thrown
// where the routine was called.

extension TypeID {
	/// `Label`: the label of a loop or a block.
	@inlinable @inline(__always)
	public static var label: TypeID { TypeID(raw: 30) }
}

/// Field indices of a `Label`.
///
/// A label is matched by identity: a `next` written with a label ends the
/// turn of the loop whose handler names that very object. Two labels of
/// the same name are two objects.
public enum LabelLayout {
	/// The name, a `Str`.
	@inlinable @inline(__always)
	public static var name: Int { 0 }

	/// The name of the source the label is declared in, a `Str`.
	@inlinable @inline(__always)
	public static var file: Int { 1 }

	/// The line of the declaration, an `Int`; absent when unknown.
	@inlinable @inline(__always)
	public static var line: Int { 2 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 3 }
}

extension ExceptionName {
	/// `X::ControlFlow`: a `next`, `last` or `redo` outside a loop.
	public static let controlFlow = ExceptionName("X::ControlFlow")
	/// `X::PhaserExceptions`: more than one leave action of a scope failed.
	public static let phaserExceptions = ExceptionName("X::PhaserExceptions")
	/// `CX::Next`.
	public static let controlNext = ExceptionName("CX::Next")
	/// `CX::Last`.
	public static let controlLast = ExceptionName("CX::Last")
	/// `CX::Redo`.
	public static let controlRedo = ExceptionName("CX::Redo")
	/// `CX::Return`.
	public static let controlReturn = ExceptionName("CX::Return")
	/// `CX::Warn`.
	public static let controlWarn = ExceptionName("CX::Warn")
	/// `CX::Succeed`.
	public static let controlSucceed = ExceptionName("CX::Succeed")
	/// `CX::Proceed`.
	public static let controlProceed = ExceptionName("CX::Proceed")
	/// `CX::Take`.
	public static let controlTake = ExceptionName("CX::Take")
	/// `CX::Emit`.
	public static let controlEmit = ExceptionName("CX::Emit")
	/// `CX::Done`.
	public static let controlDone = ExceptionName("CX::Done")
	/// `X::Phaser::PrePost`: a check made before or after a block failed.
	public static let phaserPrePost = ExceptionName("X::Phaser::PrePost")
}

// The types of control exceptions, kept at hand so that nothing is looked
// up by name while an exception is on its way.
//
// The runtime keeps this in front of what the interpreter loop reads of
// it: a field added here moves all of that.
struct ControlSupport: BitwiseCopyable {
	var nextType = TypeID.null
	var lastType = TypeID.null
	var redoType = TypeID.null
	var returnType = TypeID.null
	var warnType = TypeID.null
	var takeType = TypeID.null
	var emitType = TypeID.null
	var doneType = TypeID.null
	// The permanent root of the code a leave action is called through
	// (`Runtime.assembleLeaveCaller`).
	var leaveCaller = RootIndex(raw: UInt32.max)
	// The same for a leave action that takes an argument.
	var leaveCallerWithArgument = RootIndex(raw: UInt32.max)
}

enum CoreControlExceptions {
	// The class name of the failure a `.resume` travels as on its way to
	// the loop that runs the frame to resume. No type has it.
	static let resumeTypeName = "RakuKit::Resume"

	// The categories a loop takes.
	static let loopCategories = ExceptionCategories.next.rawValue | ExceptionCategories.last.rawValue | ExceptionCategories.redo.rawValue

	// The categories a `when` block takes.
	static let whenCategories = ExceptionCategories.succeed.rawValue | ExceptionCategories.proceed.rawValue

	// The categories only a handler block of the program takes; without
	// one, what was thrown is an error.
	static let blockCategories = ExceptionCategories.take.rawValue | ExceptionCategories.emit.rawValue
		| ExceptionCategories.done.rawValue | ExceptionCategories.otherControl.rawValue

	// The role a class of the program does to make its instances control
	// exceptions.
	static let controlRoleName = "X::Control"

	// The name of the routine that tells a handler block which loop a
	// `next`, `last` or `redo` it has caught was meant for: one argument,
	// the exception; the answer is the `Label` it was thrown with, and
	// `Nil` for one thrown without a label and for any other value. For
	// code of the prelude that runs a loop under a label it is given as
	// a value: the handlers of a loop name their label in the code, so
	// such a loop compares for itself (`=:=`, a label is told by
	// identity) and lets what is not meant for it pass.
	static let controlLabelRoutineName = "CONTROL-LABEL"

	// See `controlLabelRoutineName`.
	static func controlLabel(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, controlLabelRoutineName, &runtime)
		let exception = runtime.heap.decont(arguments[0])
		// The field holds other things for other control exceptions (the
		// value of a `take`, the cell of a `return`).
		guard runtime.isException(exception), let category = runtime.controlCategory(of: exception),
			category.rawValue & loopCategories != 0
		else {
			return runtime.nilValue
		}
		let label = runtime.heap.field(exception.ref, ExceptionLayout.label)
		guard label.isObject, runtime.heap.typeID(of: label) == .label, !runtime.heap.header(of: label.ref).isTypeObject else {
			return runtime.nilValue
		}
		return label
	}

	// `succeed`: ends the `when` block that is running and the block
	// around it, whose value is the argument: without one `Nil`, several
	// as the list of them. Code that stands in the frame of its `when`
	// block does not get here: the compiler emits a jump.
	static func succeed(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var value = runtime.nilValue
		if arguments.count == 1 {
			value = runtime.heap.decont(arguments[0])
		} else if arguments.count > 1 {
			// The arguments lie in registers until the list holds them.
			value = try CoreLists.makeList(&runtime, arguments)
		}
		throw runtime.resumable(runtime.raiseControl(.succeed, payload: value))
	}

	// `proceed`: ends the `when` block that is running; the block around
	// it goes on with the statement after the `when`.
	static func proceed(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(0, arguments, "proceed", &runtime)
		throw runtime.resumable(runtime.raiseControl(.proceed, payload: .absent))
	}

	// `next`, `last`, `redo`: with one argument, the label of the loop
	// that is meant.
	static func next(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.raiseLoopControl(.next, arguments)
	}

	static func last(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.raiseLoopControl(.last, arguments)
	}

	static func redo(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.raiseLoopControl(.redo, arguments)
	}

	// `warn`: the arguments joined are the message. The call returns 0
	// once the warning has been dealt with and resumed, which is done by
	// whoever takes it, not here.
	//
	// A junction among the arguments gives a warning for each of its
	// values. The machine would call the function for each value, but the
	// first warning thrown would end that: they are given here instead,
	// one after the other, each where it stands (`Runtime.warn`).
	static func warn(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var index = 0
		while index < arguments.count {
			if runtime.isJunction(arguments[index]) {
				for text in try junctionWarningTexts(&runtime, arguments) {
					try runtime.warn(text)
				}
				return .int(0)
			}
			index += 1
		}
		var text = ""
		index = 0
		while index < arguments.count {
			text += try runtime.stringify(arguments[index])
			index += 1
		}
		if arguments.count == 0 {
			text = "Warning: something's wrong"
		}
		throw runtime.resumable(runtime.raiseControl(.warn, message: text, payload: .absent))
	}

	// The texts of the warnings `warn` gives for arguments among which
	// stand junctions: one for each combination of values, the leftmost
	// argument varying slowest. All of them are made before the first
	// warning is given, which may run code of the program.
	static func junctionWarningTexts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> [String] {
		var texts = [""]
		var index = 0
		while index < arguments.count {
			let pieces = try warningPieces(&runtime, arguments[index])
			var joined: [String] = []
			joined.reserveCapacity(texts.count * pieces.count)
			for text in texts {
				for piece in pieces {
					joined.append(text + piece)
				}
			}
			texts = joined
			index += 1
		}
		return texts
	}

	// What a value stands for in the text of a warning: the value as a
	// `Str`; for a junction, what each of its values stands for, a junction
	// among them with its own values. The values stay reachable through
	// the junction, which a register of the call holds.
	static func warningPieces(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> [String] {
		guard let junction = CoreJunctions.parts(runtime, runtime.heap.decont(value)) else {
			return [try runtime.stringify(value)]
		}
		var pieces: [String] = []
		let count = runtime.heap.listCount(junction.values)
		var index = 0
		while index < count {
			let element = runtime.heap.listSlot(junction.values, Int64(index))
			pieces += try warningPieces(&runtime, element)
			index += 1
		}
		return pieces
	}

	// `emit`: hands a value to whoever receives the values of the block
	// that runs. Nothing in the core receives them: what is thrown is a
	// control exception for the handler blocks of the program, and an
	// error when none takes it.
	static func emit(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var value = runtime.nilValue
		if arguments.count == 1 {
			value = runtime.heap.decont(arguments[0])
		} else if arguments.count > 1 {
			// The arguments lie in registers until the list holds them.
			value = try CoreLists.makeList(&runtime, arguments)
		}
		throw runtime.resumable(runtime.raiseControl(.emit, payload: value))
	}

	// `done`: ends the block whose values somebody receives; thrown like
	// `emit`.
	static func done(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.resumable(runtime.raiseControl(.done, payload: .absent))
	}

	// `Exception.throw`: throws the object, as a new throw.
	static func throwException(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard runtime.isException(arguments[0]) else {
			throw runtime.typeObjectInvocant("throw", arguments[0])
		}
		throw runtime.resumable(runtime.raiseObject(arguments[0], keepingOrigin: false, asControl: true))
	}

	// `Exception.rethrow`: throws the object again; it goes on telling
	// where it was thrown first.
	static func rethrow(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard runtime.isException(arguments[0]) else {
			throw runtime.typeObjectInvocant("rethrow", arguments[0])
		}
		let raised = runtime.raiseObject(arguments[0], keepingOrigin: true, asControl: true)
		runtime.pendingRethrown = true
		throw raised
	}

	// `Exception.resume`: the frame that threw the exception goes on after
	// the instruction that threw. Only an exception whose handler block is
	// running can be resumed, and only one thrown by an instruction that
	// has something to go on with: a call of `die`, `warn` or `.throw`.
	//
	// The frames are not touched here: the request travels as a `Raise` to
	// the loop that runs the thrower, which carries it out
	// (`Runtime.finishResume`).
	static func resume(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.isException(invocant) else {
			throw runtime.typeObjectInvocant("resume", invocant)
		}
		if arguments.count > 1 {
			throw runtime.wrongPositionalCount(arguments.count, fewest: 1, most: 1, takesRest: false)
		}
		guard !runtime.heap.field(invocant.ref, ExceptionLayout.frame).isAbsent else {
			throw runtime.raise(.adHoc, "Can only resume an exception object")
		}
		let task = runtime.task
		var found = -1
		var index = task.pointee.activationCount - 1
		while index >= 0 {
			let record = task.pointee.activations[index]
			if record.exception == invocant && Int(record.blockDepth) < task.pointee.frameCount {
				found = index
				break
			}
			index -= 1
		}
		guard found >= 0 else {
			throw runtime.raise(.adHoc, "Too late to resume this exception")
		}
		guard task.pointee.activations[found].resumable != 2 else {
			throw runtime.raise(.adHoc, "Too late to resume this exception")
		}
		guard task.pointee.activations[found].resumable != 0 else {
			throw runtime.raise(.adHoc, "This exception is not resumable")
		}
		runtime.clearPendingFailure()
		runtime.pendingFault = InternalFault(code: .exception, message: "An exception is being resumed", typeName: resumeTypeName)
		runtime.resumeRecord = found
		throw Raise()
	}

	// `Label.name`.
	static func labelName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard invocant.isObject, !runtime.heap.header(of: invocant.ref).isTypeObject,
			Int(runtime.heap.header(of: invocant.ref).fieldCount) >= LabelLayout.fieldCount
		else {
			return runtime.nilValue
		}
		return runtime.heap.field(invocant.ref, LabelLayout.name)
	}
}

extension Runtime {
	// MARK: Labels

	/// Makes a `Label`.
	///
	/// A label is what a `next`, `last` or `redo` is matched by, as an
	/// object: the code of a loop names it in its handlers
	/// (``CodeBuilder/addLoopHandler(from:to:target:categories:label:)``),
	/// and code that throws to that loop passes the same object to the
	/// routine.
	///
	/// - Parameters:
	///   - name: The name of the label.
	///   - file: The name of the source it is declared in.
	///   - line: The line of the declaration; 0 when unknown.
	/// - Returns: The label; not rooted.
	public mutating func makeLabel(name: String, file: String, line: Int = 0) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let nameValue = heap.keep(heap.makeStr(name))
		let fileValue = heap.keep(heap.makeStr(file))
		let label = heap.allocate(type: .label, fieldCount: LabelLayout.fieldCount)
		heap.setField(label, LabelLayout.name, nameValue)
		heap.setField(label, LabelLayout.file, fileValue)
		if line > 0 {
			heap.setField(label, LabelLayout.line, .int(Int64(line)))
		}
		return .object(label)
	}

	// MARK: Throwing control exceptions

	// The class a control exception of a category is thrown as, and the
	// word its message names it by.
	func controlClass(_ category: ExceptionCategories) -> (name: ExceptionName, word: String) {
		switch category {
		case .next:
			return (.controlNext, "next")
		case .last:
			return (.controlLast, "last")
		case .redo:
			return (.controlRedo, "redo")
		case .return:
			return (.controlReturn, "return")
		case .succeed:
			return (.controlSucceed, "succeed")
		case .proceed:
			return (.controlProceed, "proceed")
		case .take:
			return (.controlTake, "take")
		case .emit:
			return (.controlEmit, "emit")
		case .done:
			return (.controlDone, "done")
		default:
			return (.controlWarn, "warn")
		}
	}

	/// Describes a control exception and returns the error to throw.
	/// Nothing is allocated.
	///
	/// - Parameters:
	///   - category: One of `.next`, `.last`, `.redo`, `.warn`, `.return`.
	///   - message: The message; left out, the text a control exception
	///     shows when it is printed.
	///   - payload: For `next`, `last` and `redo` the label that was
	///     named, absent without one. It does not have to be rooted.
	/// - Returns: The error to throw.
	public mutating func raiseControl(_ category: ExceptionCategories, message: String? = nil, payload: Value) -> Raise {
		let named = controlClass(category)
		pendingFault = InternalFault(
			code: .exception,
			message: message ?? "<\(named.word) control exception>",
			typeName: named.name.name
		)
		throwerResumes = false
		pendingThrowDepth = -1
		pendingCategory = category.rawValue
		heap.setPermanentRoot(core.pendingException, to: .absent)
		heap.setPermanentRoot(core.pendingLabel, to: payload)
		return Raise()
	}

	// Such a jump cannot be resumed: the routine that made it has nothing
	// to go on with. The object of one, thrown by the method `throw`, can.
	mutating func raiseLoopControl(_ category: ExceptionCategories, _ arguments: Arguments) -> Raise {
		var label = Value.absent
		if arguments.count > 0 {
			label = heap.decont(arguments[0])
		}
		return raiseControl(category, payload: label)
	}

	// The category a control exception object is thrown as; nil for any
	// other exception.
	func controlCategory(of exception: Value) -> ExceptionCategories? {
		let type = heap.typeID(of: exception)
		if type == controlSupport.nextType {
			return .next
		}
		if type == controlSupport.lastType {
			return .last
		}
		if type == controlSupport.redoType {
			return .redo
		}
		if type == controlSupport.returnType {
			return .return
		}
		if type == controlSupport.warnType {
			return .warn
		}
		if type == controlSupport.takeType {
			return .take
		}
		if type == controlSupport.emitType {
			return .emit
		}
		if type == controlSupport.doneType {
			return .done
		}
		// A class of the program that does the role of control
		// exceptions. The role is declared in Raku code loaded at start;
		// a runtime without it has no such classes.
		if type != .null, let role = findType(named: CoreControlExceptions.controlRoleName), typeConforms(type, to: role) {
			return .otherControl
		}
		return nil
	}

	// Makes an exception object the pending failure.
	//
	// `keepingOrigin` leaves what the object says about where it was
	// thrown; without it the object tells of this throw from now on.
	// `asControl` throws the object of a control exception as what it is;
	// without it every object is an ordinary exception, as `die` throws
	// it.
	mutating func raiseObject(_ exception: Value, keepingOrigin: Bool, asControl: Bool) -> Raise {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var thrown = heap.keep(heap.decont(exception))
		if !isException(thrown) {
			thrown = heap.keep(makeAdHoc(payload: thrown))
		}
		if !keepingOrigin {
			heap.setField(thrown.ref, ExceptionLayout.frame, .absent)
			heap.setField(thrown.ref, ExceptionLayout.line, .absent)
			heap.setField(thrown.ref, ExceptionLayout.backtrace, .absent)
		}
		// The message is read before the exception becomes pending:
		// reading it can call methods, and a failure in one of them would
		// take the place of this one.
		var message = exceptionMessage(of: thrown)
		if heap.field(thrown.ref, ExceptionLayout.payload).isAbsent {
			message = describedMessage(of: thrown)
		}
		var category = ExceptionCategories.catch
		var label = Value.absent
		if asControl, let control = controlCategory(of: thrown) {
			category = control
			label = heap.field(thrown.ref, ExceptionLayout.label)
		}
		pendingFault = InternalFault(code: .exception, message: message, typeName: typeName(of: thrown))
		throwerResumes = false
		pendingRethrown = false
		junctionIsPending = false
		pendingThrowDepth = -1
		pendingCategory = category.rawValue
		heap.setPermanentRoot(core.pendingException, to: thrown)
		heap.setPermanentRoot(core.pendingLabel, to: label)
		return Raise()
	}

	// What an error report says for an exception that carries no message
	// in the machine's own field: what the method `message` its class
	// wrote gives, and for a class that wrote none, that the program died
	// with it. `exception` lies in rooted memory.
	@inline(never)
	mutating func describedMessage(of exception: Value) -> String {
		let name = symbols.intern("message")
		if findMethod(name, on: exception).kind == .code {
			do {
				// Nothing is pending yet: the caller describes the
				// exception once it has the message.
				let answer = try callMethod(name, on: exception)
				return try stringify(answer)
			} catch {
				// A message that cannot be read must not take the place
				// of the exception it belongs to.
				clearPendingFailure()
			}
		}
		let type = typeName(of: exception)
		if heap.typeID(of: exception) == .adHoc {
			return "Unexplained error"
		}
		// A control exception says what it is.
		if let control = controlCategory(of: exception), control != .otherControl {
			return "<\(controlClass(control).word) control exception>"
		}
		return "Died with \(type)"
	}

	// The failure of a method of exception objects called on a type
	// object.
	@inline(never)
	mutating func typeObjectInvocant(_ method: String, _ invocant: Value) -> Raise {
		// The message is one sentence broken into lines of at most 72
		// characters at the spaces between its words, so where the breaks
		// fall depends on the names in it.
		let words = "Invocant of method '\(method)' must be an object instance of type 'Exception', not a type object of type '\(typeName(of: invocant))'. Did you forget a '.new'?"
			.split(separator: " ")
		var text = ""
		var lineLength = 0
		for word in words {
			if lineLength == 0 {
				text += word
				lineLength = word.count
			} else if lineLength + 1 + word.count > 72 {
				text += "\n" + word
				lineLength = word.count
			} else {
				text += " " + word
				lineLength += 1 + word.count
			}
		}
		return raise(.invalidConcreteness, text)
	}

	/// Installs the classes, routines and methods of this file. Called
	/// once, when the runtime is created, after `die` is registered.
	mutating func installCoreControlExceptions() {
		defineExceptionType(.controlFlow)
		defineExceptionType(.controlFlowReturn, parent: .controlFlow)
		defineExceptionType(.phaserExceptions)
		controlSupport.nextType = defineExceptionType(.controlNext)
		controlSupport.lastType = defineExceptionType(.controlLast)
		controlSupport.redoType = defineExceptionType(.controlRedo)
		controlSupport.returnType = defineExceptionType(.controlReturn)
		controlSupport.warnType = defineExceptionType(.controlWarn)
		defineExceptionType(.controlSucceed)
		defineExceptionType(.controlProceed)
		controlSupport.takeType = defineExceptionType(.controlTake)
		controlSupport.emitType = defineExceptionType(.controlEmit)
		controlSupport.doneType = defineExceptionType(.controlDone)
		defineExceptionType(.phaserPrePost)
		registerRoutine("succeed", CoreControlExceptions.succeed)
		registerRoutine("proceed", CoreControlExceptions.proceed)
		registerRoutine("next", CoreControlExceptions.next)
		registerRoutine("last", CoreControlExceptions.last)
		registerRoutine("redo", CoreControlExceptions.redo)
		registerRoutine("warn", CoreControlExceptions.warn)
		addMethod("throw", to: .exception, CoreControlExceptions.throwException)
		addMethod("rethrow", to: .exception, CoreControlExceptions.rethrow)
		addMethod("resume", to: .exception, CoreControlExceptions.resume)
		addMethod("name", to: .label, CoreControlExceptions.labelName)
	}

	// The code a leave action is called through: one parameter, the
	// action; it calls the action without arguments and ends with
	// `endLeave`, which hands control back to the unwinding.
	//
	// The frame of this code is what stands between the frame that is
	// being left and its action. It returns to the position of the frame
	// below, as any frame does, so that frame reads as waiting in a call
	// to everything that walks the frames; and an action stays what it
	// is everywhere else, a callable that ends with `ret`.
	//
	// With `takesArgument` the code has a second parameter, which it
	// hands to the action as its one argument.
	static func assembleLeaveCaller(takesArgument: Bool = false) -> CodeBuilder {
		var builder = CodeBuilder(name: "!leave", parameterCount: takesArgument ? 2 : 1)
		// The second parameter lies right after the first, where the
		// argument of the call is read from.
		builder.emitCall(builder.parameter(0), argumentCount: takesArgument ? 1 : 0)
		builder.emitEndLeave()
		return builder
	}

	// Called once, when the runtime is created, after everything code
	// needs to be assembled is in place.
	mutating func installLeaveCaller() {
		controlSupport.leaveCaller = makeLeaveCaller(takesArgument: false)
		controlSupport.leaveCallerWithArgument = makeLeaveCaller(takesArgument: true)
	}

	mutating func makeLeaveCaller(takesArgument: Bool) -> RootIndex {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let code: ObjRef
		do {
			code = try Runtime.assembleLeaveCaller(takesArgument: takesArgument).finish(&self)
		} catch {
			fatalError("RakuKit: the caller of leave actions cannot be assembled: \(error)")
		}
		heap.protect(.object(code))
		let closure = makeClosure(of: code)
		return heap.addPermanentRoot(closure)
	}
}
