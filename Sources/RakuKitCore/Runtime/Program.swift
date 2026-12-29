// What a program needs from whoever runs it: ending with a status, knowing
// where it was called from, writing to its standard error, and the routines
// of modules.
//
// `exit` travels the way an exception does, as a pending failure and a
// thrown `Raise`, because that is the one way out of nested native code and
// nested loops. It differs in one thing: no handler takes it. It is told
// apart by the class name of its failure, so a native function that
// swallows whatever its callee threw swallows it like anything else, and
// nothing is left behind.

extension TypeID {
	/// `CallFrame`: where a routine was called from.
	@inlinable @inline(__always)
	public static var callFrame: TypeID { TypeID(raw: 29) }
}

/// Field indices of a `CallFrame`.
public enum CallFrameLayout {
	/// The name of the source of the calling code, a `Str`.
	@inlinable @inline(__always)
	public static var file: Int { 0 }

	/// The line of the call, an `Int`; `Nil` when unknown. The method
	/// `line` gives it as a `Str`.
	@inlinable @inline(__always)
	public static var line: Int { 1 }

	/// The code the frame is a call of: a routine or a block. Absent in a
	/// frame object that stands for a place alone.
	@inlinable @inline(__always)
	public static var code: Int { 2 }

	/// The variables of the frame a program can ask for by name
	/// (``Runtime/callFrame(level:line:)`` says which), a `Map` from the
	/// name with its sigil to the variable. Absent in a frame object that
	/// stands for a place alone.
	@inlinable @inline(__always)
	public static var my: Int { 3 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 4 }
}

enum CoreProgram {
	// The class name of the failure an `exit` travels as. No type has it.
	static let exitTypeName = "RakuKit::Exit"

	// `exit`: ends the program with a status, 0 when none is given. The
	// blocks queued for the end of the program still run; the closures
	// that wait for the scopes the program is in to be left do not.
	static func exit(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var status = 0
		if arguments.count > 0 {
			let number = try runtime.numify(arguments[0])
			guard number.isInt else {
				throw runtime.raise(.adHoc, "The exit status has to be a small Int, not \(runtime.typeName(of: number))")
			}
			status = Int(number.intValue)
		}
		// Code that has declared `&*EXIT` gets the status in place of
		// the end of the program, and what it returns is what `exit`
		// returns. The variable lies in a register of a frame that is
		// waiting, which keeps what it holds alive.
		if let handler = runtime.dynamicVariableSeenByNative(named: runtime.symbols.intern("&*EXIT")) {
			let callable = runtime.heap.decont(handler)
			if runtime.heap.isInvocable(callable) || runtime.heap.isDispatcher(callable) {
				return try runtime.call(callable, [.int(Int64(status))])
			}
		}
		throw runtime.raiseExit(status: status)
	}

	// `callframe(N)`: where the routine N calls up was called from. 1 is
	// the routine that calls `callframe`: the answer is the place of the
	// call that started it. Without a frame that far up, `Nil`.
	//
	// Only routines and blocks used as values have frames: a block that
	// runs where it stands (the body of a loop or of a conditional) is not
	// counted.
	static func callframe(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var level = 0
		if arguments.count > 0 {
			level = try frameLevel(&runtime, arguments[0])
		}
		// The running frame does not write its position down between
		// instructions: its own line is known only to a call written with
		// the name, which hands it over (`callframeAt`).
		return try runtime.callFrame(level: level, line: nil)
	}

	// `callframe` written by name: the compiler puts the line of the call
	// in front of the arguments, which is the line of the running frame.
	static func callframeAt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 1, arguments[0].isInt else {
			throw runtime.fail(.invalidOperand, "\(Runtime.callFrameRoutineName) needs a line")
		}
		var level = 0
		if arguments.count > 1 {
			level = try frameLevel(&runtime, arguments[1])
		}
		return try runtime.callFrame(level: level, line: Int(arguments[0].intValue))
	}

	// The level `callframe` was given: an `Int`, as its parameter says.
	// Anything else is refused the way a parameter refuses an argument of
	// the wrong type; nothing is turned into a number.
	@inline(never)
	static func frameLevel(_ runtime: inout Runtime, _ argument: Value) throws(Raise) -> Int {
		let value = runtime.heap.decont(argument)
		if value.isInt {
			return Int(value.intValue)
		}
		if value.isBool {
			return value.boolValue ? 1 : 0
		}
		if runtime.heap.isBigInt(value) {
			throw runtime.raise(.adHoc, "The level of a call frame has to be a small Int, not \(runtime.typeName(of: value))")
		}
		let shown = runtime.describeAsWritten(value, expected: .int)
		throw runtime.raiseTypeCheck(
			.typeCheckBindingParameter,
			"Type check failed in binding to parameter '$level'; " + Runtime.wrapWords("expected Int but got \(shown)"),
			expected: .int,
			got: value,
			symbol: "$level"
		)
	}

	// `.code` of a `CallFrame`.
	static func callFrameCode(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let code = callFrameField(&runtime, arguments, CallFrameLayout.code)
		return code.isAbsent ? runtime.nilValue : code
	}

	// `.my` of a `CallFrame`.
	static func callFrameMy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let variables = callFrameField(&runtime, arguments, CallFrameLayout.my)
		return variables.isAbsent ? runtime.nilValue : variables
	}

	// `callframe-of-assertion`: where the test that is being reported was
	// written. No arguments. The answer is the place of the nearest call,
	// from the routine that asks downwards, made by code that is neither
	// of the source the asking routine stands in nor a routine declared
	// `is test-assertion`: a test module asks from its own routines, and a
	// program wraps tests in routines of its own that it marks. Without
	// such a frame, `Nil`.
	static func assertionCaller(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let location = runtime.assertionCallerLocation() else {
			return runtime.nilValue
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let file = runtime.heap.keep(runtime.heap.makeStr(location.file))
		let frame = runtime.heap.allocate(type: .callFrame, fieldCount: CallFrameLayout.fieldCount)
		runtime.heap.setField(frame, CallFrameLayout.file, file)
		if let line = location.line {
			runtime.heap.setField(frame, CallFrameLayout.line, .int(Int64(line)))
		} else {
			runtime.heap.setField(frame, CallFrameLayout.line, runtime.nilValue)
		}
		return .object(frame)
	}

	static func callFrameField(_ runtime: inout Runtime, _ arguments: Arguments, _ field: Int) -> Value {
		let invocant = arguments[0]
		guard invocant.isObject, !runtime.heap.header(of: invocant.ref).isTypeObject,
			Int(runtime.heap.header(of: invocant.ref).fieldCount) >= CallFrameLayout.fieldCount
		else {
			return runtime.nilValue
		}
		return runtime.heap.field(invocant.ref, field)
	}

	static func callFrameFile(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		callFrameField(&runtime, arguments, CallFrameLayout.file)
	}

	// `.line` of a `CallFrame`: the number as a `Str`.
	static func callFrameLine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let line = callFrameField(&runtime, arguments, CallFrameLayout.line)
		guard line.isInt else {
			return line.isAbsent ? runtime.nilValue : line
		}
		return runtime.heap.makeStr(String(line.intValue))
	}

	// `note`: what `say` writes, on the standard error of the program.
	// The text is assembled first and written once, so a failing `.gist`
	// writes nothing.
	static func note(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 0 {
			runtime.write("Noted\n", to: .standardError)
			return .bool(true)
		}
		var text = ""
		var index = 0
		while index < arguments.count {
			text += try gistText(&runtime, arguments[index])
			index += 1
		}
		runtime.write(text + "\n", to: .standardError)
		return .bool(true)
	}

	// The `.gist` of a value as text. The values of the exact types whose
	// method cannot have been replaced, and whose text the core knows
	// itself, are formatted without a method call: a small `Int`, a `Bool`,
	// a plain `Str`, a big `Int`. Everything else, an object of a derived
	// type included, is asked for `.gist`.
	static func gistText(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> String {
		let value = runtime.heap.decont(operand)
		// Once a built-in type has been given a method written in the
		// language, that method may be the `gist` of these values.
		if !runtime.classSupport.builtinsAugmented {
			if value.isInt {
				return String(value.intValue)
			}
			if value.isBool {
				return value.boolValue ? "True" : "False"
			}
			if runtime.heap.isStr(value) && runtime.heap.typeID(of: value) == .str {
				return runtime.heap.string(of: value)
			}
			if runtime.heap.isBigInt(value) && runtime.heap.typeID(of: value) == .int {
				return runtime.intDecimalString(value)
			}
		}
		try runtime.produceAhead(of: value, Int.max)
		let answer = try runtime.callMethod(runtime.names.gist, on: value)
		return try runtime.stringify(answer)
	}

	// What the code of a module calls, at the entry of its unit, for every
	// routine it exports. Three arguments: the name of the module, the
	// name of the routine, the routine.
	static func exportRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "export-routine", &runtime)
		let module = runtime.heap.decont(arguments[0])
		let name = runtime.heap.decont(arguments[1])
		guard runtime.heap.isStr(module), runtime.heap.isStr(name) else {
			throw runtime.fail(.invalidOperand, "export-routine needs the names of a module and of a routine")
		}
		runtime.addExport(runtime.heap.string(of: name), runtime.heap.decont(arguments[2]), toModule: runtime.heap.string(of: module))
		return runtime.nilValue
	}
}

extension Runtime {
	// MARK: exit

	/// Tells whether the failure on its way out is an `exit`, and if so
	/// forgets it: the status stays in ``exitStatus``. Whoever catches a
	/// ``Raise`` at the end of a program asks this before it takes the
	/// failure for an exception.
	public mutating func takeExit() -> Bool {
		guard exiting else {
			return false
		}
		clearPendingFailure()
		return true
	}

	/// Ends the program with a status, as `exit` does, and returns the
	/// error to throw. Native code uses it to pass on an `exit` it learned
	/// of in some other way than by a ``Raise``: from code that ran while
	/// a text it compiled was being read.
	///
	/// - Parameter status: The status; it is stored in ``exitStatus``.
	/// - Returns: The error to throw.
	public mutating func raiseExit(status: Int) -> Raise {
		exitStatus = status
		pendingFault = InternalFault(code: .exception, message: "The program called exit", typeName: CoreProgram.exitTypeName)
		throwerResumes = false
		pendingThrowDepth = -1
		heap.setPermanentRoot(core.pendingException, to: .absent)
		return Raise()
	}

	// True while an `exit` is on its way out through the frames: the
	// pending failure is then no exception, and no handler takes it.
	var exiting: Bool {
		pendingFault?.typeName == CoreProgram.exitTypeName
	}

	// MARK: Callers

	/// The name a library registers the routine under that notes a call of
	/// code declared `is DEPRECATED`. Compiled code calls it at the start
	/// of such a routine or accessor, with five arguments: the alternative
	/// the trait names (`Nil` when none), the kind of code (`Sub`,
	/// `Method`, `Submethod`), its name, its package and the name of the
	/// source it is written in. The place of the call it notes is
	/// ``callerLocation(_:)`` at level 1.
	public static let deprecatedCallRoutineName = "deprecated call"

	/// The name the routine behind a `callframe` written by name is
	/// registered under: the line of the call, then the arguments of
	/// `callframe`. No program can write the name.
	public static let callFrameRoutineName = "callframe at a line"

	/// What stands in front of the name of a variable that code lists
	/// only so that a frame can tell which variables it has
	/// (``callFrame(level:line:)``): no lookup of a dynamic variable asks
	/// for a name that starts with it.
	public static let lexicalOnlyMark = "\u{1}"

	/// A `CallFrame` for a frame of the stack of calls.
	///
	/// Level 0 is the frame of the code that asks, level 1 the frame that
	/// called it, and so on. Only routines and blocks used as values have
	/// frames: a block that runs where it stands is not counted.
	///
	/// The object says where the frame stands (`file`, `line`), which
	/// code it is a call of (`code`), and which of its variables a
	/// program can ask for by name (`my`): the variables declared
	/// `is dynamic` and the ones with the twigil `*`, each as the variable
	/// itself, so a store reaches it.
	///
	/// - Parameters:
	///   - level: How many frames up from the running one.
	///   - line: The line the running frame stands at, for level 0, where
	///     nothing else knows it; `nil` when the caller does not know it
	///     either.
	/// - Returns: The object, not rooted.
	/// - Throws: ``Raise`` that becomes a `Failure` (``asFailure(_:)``)
	///   without a frame that far up, and for a negative level.
	public mutating func callFrame(level: Int, line: Int?) throws(Raise) -> Value {
		let top = task.pointee.frameCount - 1
		let index = top - level
		guard level >= 0, index >= 0 else {
			// No frame that far up: a failure, which reads as false.
			throw asFailure(raise(.adHoc, "No callframe at level \(level)"))
		}
		let record = task.pointee.frames[index]
		let code = heap.codeObject(of: record.callee)
		var place = line
		if level > 0 {
			// A frame waits in the call that made the frame above it,
			// which keeps the address to return to; a frame entered from
			// native code keeps none.
			place = nil
			if let returnPC = task.pointee.frames[index + 1].returnPC {
				let start = UnsafePointer(heap.codePayload(code).pointee.entry.instructions)
				place = heap.line(ofInstruction: (returnPC - start) - 1, in: code)
			}
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let file = heap.keep(heap.makeStr(heap.sourceName(ofCode: code)))
		let frame = heap.keep(.object(heap.allocate(type: .callFrame, fieldCount: CallFrameLayout.fieldCount)))
		heap.setField(frame.ref, CallFrameLayout.file, file)
		if let place {
			heap.setField(frame.ref, CallFrameLayout.line, .int(Int64(place)))
		} else {
			heap.setField(frame.ref, CallFrameLayout.line, nilValue)
		}
		// The code of the frame as a program sees code: a closure. Code
		// that was called bare (the unit, a block run in place of a call)
		// is given one, of the type its closures have, when it captures
		// nothing.
		var running = Value.object(record.callee)
		if !heap.isClosure(running), heap.captureCount(of: code) == 0 {
			running = makeClosure(of: code)
		}
		heap.setField(frame.ref, CallFrameLayout.code, running)
		// The variables a caller further up can see by name are the ones
		// the code declares for that: each is bound into the map as the
		// variable it is.
		let variables = heap.keep(makeHash(type: .map))
		heap.setField(frame.ref, CallFrameLayout.my, variables)
		let info = heap.codePayload(code)
		// Where the frame stands, as an instruction of its code; -1 for
		// the running frame, whose position nobody wrote down.
		var at = -1
		if level > 0, let returnPC = task.pointee.frames[index + 1].returnPC {
			at = (returnPC - UnsafePointer(info.pointee.entry.instructions)) - 1
		}
		var entry = 0
		while entry < Int(info.pointee.dynamicCount) {
			let declared = info.pointee.dynamics[entry]
			entry += 1
			if at >= 0 && declared.isAlways == 0 && (at < Int(declared.start) || at >= Int(declared.end)) {
				continue
			}
			var variable = task.pointee.registers[Int(record.base) + Int(declared.register)]
			if declared.isBoxed != 0 && variable.isContainer {
				variable = heap.field(variable.ref, ScalarLayout.value)
			}
			if variable.isAbsent {
				// Not in scope yet, or never entered.
				continue
			}
			var name = symbols.name(of: Symbol(id: declared.name))
			if name.hasPrefix(Runtime.lexicalOnlyMark) {
				// Not a dynamic variable: the frame says what it holds,
				// and nobody stores into it from outside.
				name.removeFirst(Runtime.lexicalOnlyMark.count)
				variable = heap.decont(variable)
			}
			if hashFind(variables.ref, name).isAbsent {
				// The variables of an inner scope are listed first.
				hashBind(variables.ref, key: name, variable)
			}
		}
		return frame
	}

	/// Where code was declared: the name of its source and the line its
	/// first instruction stands for.
	///
	/// - Parameter code: A closure or a code object; a container is
	///   replaced by its content.
	/// - Returns: `nil` for a value that is no code, and for code that
	///   has no line (code the runtime assembled itself).
	public func codeLocation(of code: Value) -> (file: String, line: Int)? {
		let value = heap.decont(code)
		guard heap.isInvocable(value) else {
			return nil
		}
		let object = heap.codeObject(of: value.ref)
		guard let line = heap.line(ofInstruction: 0, in: object) else {
			return nil
		}
		return (file: heap.sourceName(ofCode: object), line: line)
	}

	/// Where the frame `level` calls above the running one waits: the name
	/// of the source of its code and the line of the call it is in.
	///
	/// - Parameter level: 1 for the caller of the running frame, 2 for the
	///   caller of that one, and so on.
	/// - Returns: The place, or `nil` when there is no such frame or the
	///   frame below it was entered from native code, which has no place
	///   in a source.
	public func callerLocation(_ level: Int) -> (file: String, line: Int?)? {
		let frames = task.pointee.frames
		let index = task.pointee.frameCount - 1 - level
		guard level >= 1, index >= 0 else {
			return nil
		}
		// A frame waits in the call that made the frame above it, which
		// keeps the address to return to.
		guard let returnPC = frames[index + 1].returnPC else {
			return nil
		}
		let code = heap.codeObject(of: frames[index].callee)
		let start = UnsafePointer(heap.codePayload(code).pointee.entry.instructions)
		// The address is the one after the call.
		let line = heap.line(ofInstruction: (returnPC - start) - 1, in: code)
		return (file: heap.sourceName(ofCode: code), line: line)
	}

	/// Where a test reported by the running routine was written: the place
	/// of the nearest call, from the running frame downwards, made by code
	/// that is neither of the source the running routine stands in nor
	/// marked ``RoutineMarks/testAssertion``.
	///
	/// - Returns: The place, or `nil` when every frame below is such code
	///   or was entered from native code.
	public func assertionCallerLocation() -> (file: String, line: Int?)? {
		let frames = task.pointee.frames
		let top = task.pointee.frameCount - 1
		guard top >= 1 else {
			return nil
		}
		let asking = heap.sourceName(ofCode: heap.codeObject(of: frames[top].callee))
		// The nearest frame that is not code of the asking source is where
		// the test stands, unless it is told otherwise further out: every
		// frame of a routine marked as a test assertion, from there
		// outwards, moves the place to the call of that routine. The
		// outermost such routine has the last word.
		var chosen = -1
		var index = top - 1
		while index >= 0 {
			let code = heap.codeObject(of: frames[index].callee)
			if chosen < 0 {
				if heap.sourceName(ofCode: code) != asking {
					chosen = index
				} else {
					index -= 1
					continue
				}
			}
			if heap.marks(ofCode: code).contains(.testAssertion), index > 0, frames[index].returnPC != nil {
				chosen = index - 1
			}
			index -= 1
		}
		// A frame waits in the call that made the frame above it, which
		// keeps the address to return to; a frame entered from native
		// code has no place in a source.
		guard chosen >= 0, let returnPC = frames[chosen + 1].returnPC else {
			return nil
		}
		let code = heap.codeObject(of: frames[chosen].callee)
		let start = UnsafePointer(heap.codePayload(code).pointee.entry.instructions)
		let line = heap.line(ofInstruction: (returnPC - start) - 1, in: code)
		return (file: heap.sourceName(ofCode: code), line: line)
	}

	/// The routines of the infix operators that take any number of
	/// operands at once. The value of such an operator
	/// (``operatorValue(named:)``) takes any number of arguments, and its
	/// `.count` has no limit.
	public static let listOperatorRoutines: Set<String> = [
		"infix:<,>", "infix:<~>", "infix:<min>", "infix:<max>", "infix:<minmax>",
		"infix:<&&>", "infix:<||>", "infix:<//>", "infix:<^^>", "infix:<and>", "infix:<or>", "infix:<xor>",
		"infix:<&>", "infix:<|>", "infix:<^>", "infix:<Z>", "infix:<X>",
		"infix:<andthen>", "infix:<notandthen>", "infix:<orelse>",
	]

	/// The routine of an operator as a value a program can hold and
	/// call: `&infix:<==>`. The value is code that hands its arguments to
	/// the built-in routine; it is made once for each operator and kept.
	///
	/// The value of an infix operator takes two arguments and may be
	/// called with one or with none: the routine gets as many as were
	/// passed. Its `.count` is 2 and its `.arity` 0. The operators of
	/// ``listOperatorRoutines`` take any number.
	///
	/// - Parameter name: The name of the routine, `infix:<==>`.
	/// - Returns: The value, a `Sub` named like the routine; `nil` when
	///   no built-in routine has the name or the name is not that of an
	///   infix, prefix or postfix operator.
	public mutating func operatorValue(named name: String) -> Value? {
		var arity = 0
		if name.hasPrefix("infix:") {
			arity = 2
		} else if name.hasPrefix("prefix:") || name.hasPrefix("postfix:") {
			arity = 1
		}
		guard arity > 0, let native = findRoutine(name) else {
			return nil
		}
		if let root = operatorValues[native.raw] {
			return heap.permanentRoot(root)
		}
		if Runtime.listOperatorRoutines.contains(name) {
			// An operator that takes any number of operands at once: its
			// value hands on whatever it is called with, and says so
			// (`.count` has no limit).
			return routineValue(named: name)
		}
		var builder = CodeBuilder(name: name, parameterCount: arity)
		builder.closureType = .sub
		let window = builder.newRegisters(arity)
		if arity == 2 {
			// The routine of an infix operator says itself what it means
			// with one operand and with none, so the value takes up to
			// two arguments and hands on as many as it was given.
			builder.optionalParameterCount = 2
			let one = builder.newLabel()
			let two = builder.newLabel()
			builder.emitJumpIfPresent(builder.parameter(0), to: one)
			builder.emitCallNative(native, window, argumentCount: 0)
			builder.emit(.ret, window)
			builder.bind(one)
			builder.emit(.move, window, builder.parameter(0))
			builder.emitJumpIfPresent(builder.parameter(1), to: two)
			builder.emitCallNative(native, window, argumentCount: 1)
			builder.emit(.ret, window)
			builder.bind(two)
			builder.emit(.move, window.advanced(by: 1), builder.parameter(1))
			builder.emitCallNative(native, window, argumentCount: 2)
			builder.emit(.ret, window)
		} else {
			builder.emit(.move, window, builder.parameter(0))
			builder.emitCallNative(native, window, argumentCount: 1)
			builder.emit(.ret, window)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		guard let code = try? builder.finish(&self) else {
			return nil
		}
		heap.protect(.object(code))
		let closure = makeClosure(of: code)
		operatorValues[native.raw] = heap.addPermanentRoot(closure)
		return closure
	}

	/// A built-in routine written in Swift as a value a program can hold,
	/// compare and call: `&say`. The value is code that hands whatever it
	/// is called with, positional and named, as it was passed, to the
	/// routine; it is made once for each routine and kept, so two uses of
	/// the name give the same object.
	///
	/// An operator has ``operatorValue(named:)``, whose code takes the
	/// operands where they lie.
	///
	/// - Parameter name: The name of the routine, `say`.
	/// - Returns: The value, a `Sub` named like the routine; `nil` when
	///   no built-in routine has the name.
	public mutating func routineValue(named name: String) -> Value? {
		guard let native = findRoutine(name) else {
			return nil
		}
		return callableValue(of: native, named: name)
	}

	/// A native function as a value that can be called: code that hands
	/// every argument it is called with, as it was passed, to the
	/// function. Made once for each function and kept. A built-in routine
	/// by its name, and a built-in method called by a qualified name
	/// (`self.Mu::WHICH`), whose first argument is the invocant.
	///
	/// - Parameters:
	///   - native: The function.
	///   - name: What the value goes by.
	///   - ofMethod: Says that the function is a method. It is then handed
	///     its invocant without a container, as a call by name hands it
	///     over: a native method asks its first argument what it is and
	///     reads no container. A routine gets every argument as it was
	///     passed. The two never share a function, so the value kept for
	///     one is right for it.
	/// - Returns: The value, kept alive by the runtime; `nil` when no code
	///   can be assembled.
	public mutating func callableValue(of native: NativeID, named name: String, ofMethod: Bool = false) -> Value? {
		if let root = operatorValues[native.raw] {
			return heap.permanentRoot(root)
		}
		// Two parameters nobody wrote: one that lets every argument in
		// and keeps none, and the record of the arguments as they were
		// passed, which the call below takes apart again.
		var builder = CodeBuilder(name: name, parameterCount: 2)
		builder.closureType = .sub
		var rest = ParameterInfo()
		rest.kind = .capture
		builder.declareParameter(0, rest)
		var record = ParameterInfo()
		record.kind = .arguments
		builder.declareParameter(1, record)
		builder.bindsSignature = true
		let window = builder.newRegisters(2)
		builder.emitLoadInt(window, Int64(native.raw))
		builder.emit(.move, window.advanced(by: 1), builder.parameter(1))
		if ofMethod, let bare = findRoutine(Runtime.bareInvocantRoutineName) {
			builder.emitCallNative(bare, window.advanced(by: 1), argumentCount: 1)
		}
		let site = builder.constant(callSite: [.flattened], callee: .native)
		builder.emitCallWith(window, argumentCount: 1, callSite: site)
		builder.emit(.ret, window)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		guard let code = try? builder.finish(&self) else {
			return nil
		}
		heap.protect(.object(code))
		let closure = makeClosure(of: code)
		if ofMethod {
			// The value a program holds is a `Method`. The code stays that
			// of a routine: it is handed its invocant like any argument
			// and has no class to go on to, which is what the binder and
			// the words that defer read from the code. Nothing is
			// allocated between the closure and this.
			heap.headerPointer(Int(closure.ref.index)).pointee.typeID = .method
		}
		operatorValues[native.raw] = heap.addPermanentRoot(closure)
		return closure
	}

	// `%*ENV`: the hash of the package `GLOBAL` under that name, filled
	// from the environment the first time it is asked for. What the
	// program stores into it afterwards stays.
	mutating func environmentHash() -> Value {
		let hash = globalVariable("%ENV")
		if environmentIsLoaded || !heap.isHash(hash) {
			return hash
		}
		environmentIsLoaded = true
		guard let source = environmentProvider else {
			return hash
		}
		// A value that reads as a number is an allomorph, as `val` makes
		// it, when the library has the routine.
		let allomorph = findRoutine("val")
		// The hash is a variable of a package, which keeps it alive.
		for entry in source() {
			let scope = heap.openScope()
			var text = heap.keep(heap.makeStr(entry.value))
			if let allomorph {
				do {
					text = heap.keep(try callNative(allomorph, [text]))
				} catch {
					clearPendingFailure()
				}
			}
			do {
				try hashStore(hash.ref, key: entry.name, text)
			} catch {
				clearPendingFailure()
			}
			heap.closeScope(scope)
		}
		return hash
	}

	/// What the declarations of a routine say about it: the marks of a
	/// closure's code, or of all the candidates of a `multi` together.
	///
	/// - Parameter callable: A closure, a code object or a dispatcher;
	///   anything else has no marks.
	public func marks(ofCallable callable: Value) -> RoutineMarks {
		let value = heap.decont(callable)
		guard value.isObject else {
			return []
		}
		if heap.isDispatcher(value) {
			var marks: RoutineMarks = []
			let candidates = heap.field(value.ref, DispatcherLayout.candidates)
			if heap.isList(candidates) {
				var index = 0
				while index < heap.listCount(candidates.ref) {
					let candidate = heap.listSlot(candidates.ref, Int64(index))
					if heap.isInvocable(candidate) {
						marks.formUnion(heap.marks(ofCode: heap.codeObject(of: candidate.ref)))
					}
					index += 1
				}
			}
			let proto = heap.field(value.ref, DispatcherLayout.proto)
			if heap.isInvocable(proto) {
				marks.formUnion(heap.marks(ofCode: heap.codeObject(of: proto.ref)))
			}
			// The flags add up; the associativity is a number, and two
			// candidates that say different ones add up to nonsense. It
			// has a reader of its own (`associativity(ofCallable:)`).
			marks.associativity = nil
			return marks
		}
		guard heap.isInvocable(value) else {
			return []
		}
		return heap.marks(ofCode: heap.codeObject(of: value.ref))
	}

	/// The dynamic variable of a name that is in scope in one of the
	/// frames that called the running one, nearest first.
	///
	/// - Parameter name: The symbol of the name the variable was declared
	///   under in its code object.
	/// - Returns: What the variable stands for, as it is; `nil` when no
	///   calling frame has one in scope.
	public func dynamicVariable(named name: Symbol) -> Value? {
		let found = findDynamicVariable(name.id)
		return found.isAbsent ? nil : found
	}

	/// The dynamic variable of a name as a built-in routine sees it: one
	/// the code that called the routine declares itself counts too, before
	/// those of the frames that called that code.
	///
	/// The running frame does not say where it is, so whether a variable
	/// it declares is in scope cannot be told from its position. The
	/// register tells: it holds the variable, a container that carries
	/// the name, from the entry of the variable's scope on, and what it
	/// holds once that scope has been left is not a variable of the name
	/// unless the same scope has been entered again.
	///
	/// - Parameter name: The symbol of the name with sigil and twigil.
	/// - Returns: What the variable stands for, as it is; `nil` when
	///   there is none.
	public func dynamicVariableSeenByNative(named name: Symbol) -> Value? {
		let top = task.pointee.frameCount - 1
		if top >= 0 {
			let record = task.pointee.frames[top]
			let info = heap.codePayload(heap.codeObject(of: record.callee))
			let text = symbols.name(of: name)
			var index = 0
			while index < Int(info.pointee.dynamicCount) {
				let entry = info.pointee.dynamics[index]
				index += 1
				if entry.name != name.id {
					continue
				}
				var value = task.pointee.registers[Int(record.base) + Int(entry.register)]
				if entry.isBoxed != 0 {
					value = heap.decont(value)
				}
				if !value.isAbsent && (entry.isAlways != 0 || isVariable(value, named: text)) {
					return value
				}
			}
		}
		return dynamicVariable(named: name)
	}

	// MARK: Modules

	/// Tells whether a module has been loaded into this runtime.
	public func isModuleLoaded(_ name: String) -> Bool {
		moduleExports[name] != nil
	}

	/// Marks a module as loaded. Called before the unit of the module
	/// runs: the unit then adds what it exports.
	public mutating func beginModule(_ name: String) {
		if moduleExports[name] == nil {
			moduleExports[name] = []
		}
	}

	/// Adds a routine to what a module exports. The routine is kept alive
	/// for as long as the runtime lives.
	///
	/// - Parameters:
	///   - name: The name of the routine, without `&`.
	///   - routine: A closure or a dispatcher.
	///   - module: The name of the module.
	public mutating func addExport(_ name: String, _ routine: Value, toModule module: String) {
		let root = heap.addPermanentRoot(routine)
		moduleExports[module, default: []].append((name: name, root: root))
	}

	/// The routines a loaded module exports, in the order it declared
	/// them. Empty for a module that is not loaded.
	public func exports(ofModule name: String) -> [(name: String, routine: Value)] {
		var result: [(name: String, routine: Value)] = []
		for entry in moduleExports[name] ?? [] {
			result.append((name: entry.name, routine: heap.permanentRoot(entry.root)))
		}
		return result
	}

	/// The routine a module exports under a name; of several exported
	/// under one name the one exported last. `nil` when there is none.
	///
	/// - Parameters:
	///   - name: The name of the routine, without `&`.
	///   - module: The name of the module.
	public func exportedRoutine(named name: String, ofModule module: String) -> Value? {
		guard let entries = moduleExports[module] else {
			return nil
		}
		var index = entries.count - 1
		while index >= 0 {
			if entries[index].name == name {
				return heap.permanentRoot(entries[index].root)
			}
			index -= 1
		}
		return nil
	}

	/// Installs the routines of this file. Called once, when the runtime
	/// is created.
	mutating func installCoreProgram() {
		registerRoutine("exit", CoreProgram.exit)
		registerRoutine("callframe", CoreProgram.callframe)
		registerRoutine("callframe-of-assertion", CoreProgram.assertionCaller)
		registerRoutine("note", CoreProgram.note)
		addMethod("file", to: .callFrame, CoreProgram.callFrameFile)
		addMethod("line", to: .callFrame, CoreProgram.callFrameLine)
		intrinsics.exportRoutine = natives.register(name: "export-routine", CoreProgram.exportRoutine)
	}
}
