// Closures: what a program calls.
//
// A code object is the static part of a block or a routine: instructions and
// constants. What a program holds and calls is a closure: an object of type
// `Block`, `Sub` or another type derived from `Code`, made from a code
// object each time execution passes the place where the block or routine is
// written.
//
// A closure captures by value, and what it captures are containers. Every
// variable of a program is a container object already (a `Scalar`, an
// `Array`), and the register of the variable holds the reference to it. The
// closure copies those references when it is made; the code of the closure
// reads them back with `loadCapture`. Both sides then work on the same
// container, and nothing has to be kept of the frame that made the closure.
// A scope that is entered again makes new containers, so the closures of two
// passes share nothing.
//
// Two things follow for the compiler:
//
// - a block nested two levels deep that uses a variable of the outermost
//   scope makes the level in between capture it too (`capture(outerCapture:)`
//   in the builder);
// - a variable that is captured *and* rebound with `:=` after the closure
//   was made cannot live in a register alone, because the closure would keep
//   the old binding. The compiler knows both facts when it lays out the
//   scope, and gives such a variable one more level of indirection.

/// The native functions behind closures and their kin.
///
/// **Calling Raku code from a native function.** A routine that takes a
/// block (a comparison for a sort, a callback) receives it as an argument
/// and calls it with ``Runtime/call(_:_:)`` or, when the values to pass
/// already lie in rooted memory, ``Runtime/call(_:with:)``:
///
/// ```swift
/// static func callTwice(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
/// 	try CoreOperators.expect(1, arguments, "call-twice", &runtime)
/// 	// The block is an argument, so it is rooted for the whole call. The
/// 	// first result is not: nothing here needs it after the second call.
/// 	_ = try runtime.call(arguments[0])
/// 	return try runtime.call(arguments[0])
/// }
/// …
/// runtime.registerRoutine("call-twice", callTwice)
/// ```
///
/// The rules that come with it:
///
/// - the callee can be a closure, a code object or a dispatcher of `multi`
///   candidates; anything else fails with "not callable";
/// - the result is not rooted. Keep it (`runtime.heap.keep`) before the
///   next allocation or call if it is used afterwards;
/// - a failure of the called code arrives as a thrown ``Raise``. Let it
///   pass (`try`). The frames of the called code are gone by then, and the
///   handler search continues in the code that called the native function;
/// - a native function that swallows the failure takes its description
///   with ``Runtime/takeFault()`` (or the exception object with
///   ``Runtime/takeException()``), so that it does not stay pending;
/// - the called code runs in a nested loop on the native stack. It can
///   throw through the native function, but nothing can be suspended or
///   resumed across it. A routine whose block has to be able to do that
///   belongs in the prelude.
enum CoreCallables {
	// The closure's capture `index` becomes `value`. Compiled code uses it
	// for a closure that had to be made before something it captures: two
	// routines of one scope that call each other.
	static func setCapture(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "set-capture", &runtime)
		let closure = runtime.heap.decont(arguments[0])
		let index = arguments[1]
		guard runtime.heap.isClosure(closure), index.isInt,
			index.intValue >= 0, Int(index.intValue) < runtime.heap.captureCount(ofClosure: closure.ref)
		else {
			throw runtime.fail(.invalidOperand, "set-capture needs a closure and the index of one of its captures")
		}
		runtime.heap.setField(closure.ref, ClosureLayout.firstCapture + Int(index.intValue), arguments[2])
		return closure
	}

	// A new dispatcher under a name. A second argument is a dispatcher
	// whose candidates the new one starts with: `multi` declarations in an
	// inner scope add to what the outer scope has without changing it.
	static func newDispatcher(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 || arguments.count == 2, runtime.heap.isStr(runtime.heap.decont(arguments[0])) else {
			throw runtime.fail(.invalidOperand, "new-dispatcher needs a name and at most one dispatcher to start from")
		}
		let name = runtime.heap.string(of: runtime.heap.decont(arguments[0]))
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let dispatcher = runtime.heap.keep(runtime.makeDispatcher(name: name))
		if arguments.count == 2 {
			let outer = runtime.heap.decont(arguments[1])
			if outer == .bool(false) {
				// A set of its own, which a `proto` of the program
				// starts: the operator of the library under the name is
				// out of sight.
				return dispatcher
			}
			if !runtime.heap.isDispatcher(outer), runtime.heap.isInvocable(outer) {
				// A routine of the library with one body, or a native
				// function: the candidates of the program add to it.
				try runtime.startFromBuiltin(outer, dispatcher)
				return dispatcher
			}
			guard runtime.heap.isDispatcher(outer) else {
				throw runtime.fail(.invalidOperand, "new-dispatcher can only start from another dispatcher or a routine")
			}
			let inherited = runtime.heap.field(outer.ref, DispatcherLayout.candidates).ref
			var index = 0
			while index < runtime.heap.listCount(inherited) {
				try runtime.addCandidate(runtime.heap.listSlot(inherited, Int64(index)), to: dispatcher)
				index += 1
			}
			// What follows is declared in the inner scope, and hides a
			// candidate of the outer one that has the same signature.
			runtime.heap.setField(dispatcher.ref, DispatcherLayout.inherited, .int(Int64(index)))
			runtime.inheritBuiltin(from: outer.ref, to: dispatcher.ref)
		} else if let builtin = runtime.operatorValue(named: name) {
			// Candidates a program declares for an operator of the
			// library add to what the operator does already: the routine
			// of the library is there as if declared further out, takes
			// whatever no candidate of the program does, and gives way
			// to one with its own signature.
			try runtime.addCandidate(builtin, to: dispatcher)
			runtime.heap.setField(dispatcher.ref, DispatcherLayout.inherited, .int(1))
		}
		return dispatcher
	}

	// The topic of a block: the argument it was called with, or, when it
	// was called without one, the topic of the code around it.
	static func blockTopic(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "block-topic", &runtime)
		return arguments[0].isAbsent ? arguments[1] : arguments[0]
	}

	// The failure of an assignment to a parameter. A parameter is the
	// value that was passed, kept in a register without a container, so
	// there is nothing an assignment could find out at run time; the
	// compiler knows, and calls this.
	static func readonlyAssignment(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.raise(.adHoc, "Cannot assign to a readonly variable or a value")
	}

	static func addCandidate(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "add-candidate", &runtime)
		let dispatcher = runtime.heap.decont(arguments[0])
		try runtime.addCandidate(arguments[1], to: dispatcher)
		return dispatcher
	}
}

extension Heap {
	/// Number of values a closure has captured.
	public func captureCount(ofClosure closure: ObjRef) -> Int {
		Int(header(of: closure).fieldCount) - ClosureLayout.firstCapture
	}

	/// A captured value of a closure.
	public func capture(_ index: Int, of closure: ObjRef) -> Value {
		field(closure, ClosureLayout.firstCapture + index)
	}
}

extension Runtime {
	// A closure of `code` whose captures are still absent. The code object
	// is rooted by the caller.
	mutating func allocateClosure(of code: ObjRef) -> ObjRef {
		let type = heap.codePayload(code).pointee.closureType
		let count = Int(heap.codePayload(code).pointee.captureCount)
		let closure = heap.allocate(
			type: type,
			fieldCount: ClosureLayout.firstCapture + count,
			payloadBytes: MemoryLayout<CodeEntry>.stride,
			payloadKind: .closure
		)
		// The copy of the entry is what makes a call of the closure as
		// short as a call of the bare code.
		heap.payloadPointer(closure).storeBytes(of: heap.codePayload(code).pointee.entry, as: CodeEntry.self)
		heap.setField(closure, ClosureLayout.code, .object(code))
		return closure
	}

	// The `closure` instruction: a closure of `code`, a constant of the
	// running frame, with its captures taken from that frame as the code
	// object says.
	@inline(never)
	mutating func makeClosure(_ task: UnsafeMutablePointer<VMTask>, _ code: ObjRef) -> Value {
		let closure = allocateClosure(of: code)
		let info = heap.codePayload(code)
		let count = Int(info.pointee.captureCount)
		if count > 0 {
			let record = task.pointee.frames[task.pointee.frameCount - 1]
			let registers = task.pointee.registers + Int(record.base)
			let sources = info.pointee.captureSources
			var index = 0
			while index < count {
				let source = sources[index]
				let slot = Int(source & 0xFFFF)
				let value: Value
				if source & CaptureSource.notRegister == 0 {
					value = registers[slot]
				} else if source & CaptureSource.fromCapture != 0 {
					value = heap.field(record.callee, ClosureLayout.firstCapture + slot)
				} else {
					value = makeFreshCapture(for: closure)
				}
				heap.setField(closure, ClosureLayout.firstCapture + index, value)
				index += 1
			}
		}
		return .object(closure)
	}

	// The container a closure gets for a capture that is its own
	// (`CaptureSource.fresh`). The closure is held by nothing yet; the
	// captures it has not been given so far are absent.
	@inline(never)
	mutating func makeFreshCapture(for closure: ObjRef) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(closure))
		return makeScalar(descriptor: core.defaultDescriptor)
	}

	/// Makes a closure from Swift code.
	///
	/// - Parameters:
	///   - code: A code object.
	///   - captures: The captured values, as many as the code declares, in
	///     the order of its capture indices. A captured variable is passed
	///     as its container.
	/// - Returns: The closure, an object of the closure type of the code;
	///   not rooted.
	///
	/// Passing a number of captures other than ``Heap/captureCount(of:)``
	/// says for the code is a mistake of the caller and stops the process,
	/// as misuse of the assembler does: this is the interface of the code
	/// generator, not something a program can reach with its own values.
	public mutating func makeClosure(of code: ObjRef, capturing captures: [Value] = []) -> Value {
		precondition(captures.count == heap.captureCount(of: code), "the code captures \(heap.captureCount(of: code)) values, not \(captures.count)")
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(code))
		for capture in captures {
			heap.protect(capture)
		}
		let closure = allocateClosure(of: code)
		for (index, capture) in captures.enumerated() {
			heap.setField(closure, ClosureLayout.firstCapture + index, capture)
		}
		return .object(closure)
	}

	/// Stores the result of a match into the `$/` of the code that called
	/// the native function that is running.
	///
	/// `$/` is a lexical variable, so a built-in that matches on behalf of
	/// its caller cannot name it. The caller's code object says which
	/// register of its frame holds the container
	/// (``CodeBuilder/matchRegister``); code that declared none is left
	/// alone.
	///
	/// "The caller" is the topmost frame of the virtual machine, which is
	/// right for a native function called from compiled code, directly or
	/// through other native functions.
	///
	/// - Parameter value: A `Match`, or `Nil` for a match that failed. It
	///   is stored as it is, without the checks of an assignment.
	public mutating func setCallerMatch(_ value: Value) {
		let task = self.task
		let depth = task.pointee.frameCount
		guard depth > 0 else {
			return
		}
		let record = task.pointee.frames[depth - 1]
		let register = heap.codePayload(heap.codeObject(of: record.callee)).pointee.matchRegister
		guard register >= 0 else {
			return
		}
		let slot = task.pointee.registers[Int(record.base) + Int(register)]
		if slot.isContainer {
			heap.setField(slot.ref, ScalarLayout.value, heap.decont(value))
		}
	}

	/// Installs the native functions compiled code calls for closures and
	/// dispatchers. Called once, when the runtime is created.
	mutating func installCoreCallables() {
		intrinsics.setCapture = natives.register(name: "set-capture", CoreCallables.setCapture)
		intrinsics.newDispatcher = natives.register(name: "new-dispatcher", CoreCallables.newDispatcher)
		intrinsics.addCandidate = natives.register(name: "add-candidate", CoreCallables.addCandidate)
		intrinsics.blockTopic = natives.register(name: "block-topic", CoreCallables.blockTopic)
		intrinsics.readonlyAssignment = natives.register(name: "readonly-assignment", CoreCallables.readonlyAssignment)
	}

	/// Calls a native function from Swift code, by its identifier.
	///
	/// The arguments are protected for the duration of the call; the result
	/// is not rooted.
	///
	/// - Parameters:
	///   - native: The function: a built-in routine found with
	///     ``findRoutine(_:)``, for example.
	///   - arguments: The arguments.
	/// - Returns: What the function returned.
	/// - Throws: ``Raise`` when the function fails.
	public mutating func callNative(_ native: NativeID, _ arguments: [Value]) throws(Raise) -> Value {
		// Native code calling native code, as in `invoke`.
		try requireNativeStack()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// At least one slot, so that the block has an address even without
		// arguments.
		let first = heap.protect(arguments.first ?? .absent)
		for argument in arguments.dropFirst() {
			heap.protect(argument)
		}
		let function = natives.function(native)
		return try function(&self, Arguments(base: heap.scopedRootPointer(first), count: arguments.count))
	}
}
