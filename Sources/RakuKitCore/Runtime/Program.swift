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

	/// The line of the call, an `Int`; `Nil` when unknown.
	@inlinable @inline(__always)
	public static var line: Int { 1 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 2 }
}

enum CoreProgram {
	// The class name of the failure an `exit` travels as. No type has it.
	static let exitTypeName = "RakuKit::Exit"

	// `exit`: ends the program with a status, 0 when none is given. The
	// blocks queued for the end of the program still run.
	static func exit(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var status = 0
		if arguments.count > 0 {
			let number = try runtime.numify(arguments[0])
			guard number.isInt else {
				throw runtime.raise(.adHoc, "The exit status has to be a small Int, not \(runtime.typeName(of: number))")
			}
			status = Int(number.intValue)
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
			let number = try runtime.numify(arguments[0])
			guard number.isInt else {
				throw runtime.raise(.adHoc, "The level of a call frame has to be a small Int, not \(runtime.typeName(of: number))")
			}
			level = Int(number.intValue)
		}
		guard level >= 1 else {
			// The running frame does not write its position down between
			// instructions, so its own line is not known here.
			throw runtime.raise(.notYetImplemented, "callframe for the running frame itself not yet implemented. Sorry.")
		}
		guard let location = runtime.callerLocation(level) else {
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

	static func callFrameLine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		callFrameField(&runtime, arguments, CallFrameLayout.line)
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

	/// Installs the routines of this file. Called once, when the runtime
	/// is created.
	mutating func installCoreProgram() {
		registerRoutine("exit", CoreProgram.exit)
		registerRoutine("callframe", CoreProgram.callframe)
		registerRoutine("note", CoreProgram.note)
		addMethod("file", to: .callFrame, CoreProgram.callFrameFile)
		addMethod("line", to: .callFrame, CoreProgram.callFrameLine)
		intrinsics.exportRoutine = natives.register(name: "export-routine", CoreProgram.exportRoutine)
	}
}
