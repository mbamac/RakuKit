// What compiled code calls for the blocks that run at the entry and the
// exit of a scope, and for a scope in which a `Failure` is not allowed to
// pass.
//
// The blocks themselves need nothing from here: those of the entry and of
// a loop are code in line, those of the exit are leave actions
// (`LeaveInfo`). What is here is the failure of a check, the test of a
// value under `use fatal`, the routines `emit` and `done`, and the clone of
// a closure, which starts the blocks that run once anew.

extension Runtime {
	/// The name of the routine that fails a check made before or after a
	/// block: two arguments, the word of the check (`PRE` or `POST`) and
	/// the text of its condition as it is written, both `Str`. It always
	/// throws `X::Phaser::PrePost`. No program can write the name.
	public static let phaserCheckRoutineName = "phaser check failed"

	/// The name of the routine that looks at the value of a call in a
	/// scope where a `Failure` counts as thrown: one argument, the value.
	/// An unhandled `Failure` is thrown; anything else is returned as it
	/// is. Compiled code calls it only for a value that is not defined. No
	/// program can write the name.
	public static let fatalRoutineName = "fatal value"

	/// Makes a closure of the same code as another, with the same captured
	/// variables, except those that are a closure's own
	/// (``CodeBuilder/captureFresh()``): the copy gets new ones, so what
	/// the code does once per closure it does once more. A capture marked
	/// with ``CodeBuilder/renewCaptureOnClone(_:)`` is replaced by an
	/// empty container of the same kind.
	///
	/// - Parameter closure: A closure; it does not have to be rooted.
	/// - Returns: The copy; not rooted.
	public mutating func cloneClosure(_ closure: ObjRef) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(closure))
		let code = heap.field(closure, ClosureLayout.code).ref
		let copy = heap.keep(.object(allocateClosure(of: code)))
		let info = heap.codePayload(code)
		let count = min(heap.captureCount(ofClosure: closure), Int(info.pointee.captureCount))
		var index = 0
		while index < count {
			let source = info.pointee.captureSources[index]
			var value = heap.capture(index, of: closure)
			if source & CaptureSource.notRegister != 0 && source & CaptureSource.fromCapture == 0 {
				value = makeFreshCapture(for: copy.ref)
			} else if source & CaptureSource.renewedByClone != 0 {
				value = makeEmptyContainer(like: value)
			}
			heap.setField(copy.ref, ClosureLayout.firstCapture + index, value)
			index += 1
		}
		return copy
	}

	// A new container of the kind of another, with nothing stored in it:
	// a `Scalar` with the same descriptor, an array or a hash with the
	// same descriptor of elements, an array of a type of its own an empty
	// one of that type. Anything else that is no container for one value
	// (an array with a shape, an object of a class that stores for
	// itself) is given back as it is. The model is held by a closure the
	// caller has rooted.
	mutating func makeEmptyContainer(like model: Value) -> Value {
		if model.isContainer {
			guard heap.typeID(of: model) == .scalar else {
				return makeScalar(descriptor: core.defaultDescriptor)
			}
			var descriptor = heap.field(model.ref, ScalarLayout.descriptor).ref
			if DescriptorFlags(rawValue: heap.aux(of: descriptor)).contains(.vivifying) {
				descriptor = core.defaultDescriptor
			}
			return makeScalar(descriptor: descriptor)
		}
		guard model.isObject, !heap.header(of: model.ref).isTypeObject else {
			return makeScalar(descriptor: core.defaultDescriptor)
		}
		if heap.isHash(model) {
			return makeHash(like: model)
		}
		if heap.isList(model) && heap.typeID(of: model) == .array {
			let own = heap.field(model.ref, ListLayout.descriptor)
			return makeArray(descriptor: own.isObject ? own.ref : .null)
		}
		if heap.isArray(model) && !heap.isShaped(model) {
			// An array of a type of its own (`Array[Int]`, a native
			// array): an empty one of that type.
			return makeArray(like: model)
		}
		// An object of a kind that is not known here (a shaped array, a
		// `SetHash`): a container of another kind in its place would
		// break the code that reads it, so the clone shares the one the
		// original holds.
		return model
	}

	/// Installs the routines and the method of this file. Called once,
	/// when the runtime is created, behind the installations before it:
	/// the numbers of what those registered stay as they are. The support
	/// of traits installed from here defines one type, `Variable`.
	mutating func installCorePhaserSupport() {
		registerRoutine(Runtime.phaserCheckRoutineName, CorePhaserSupport.checkFailed)
		registerRoutine(Runtime.fatalRoutineName, CorePhaserSupport.fatalValue)
		registerRoutine(Runtime.failureFromErrorRoutineName, CoreFailures.newFromError)
		registerRoutine("emit", CoreControlExceptions.emit)
		registerRoutine("done", CoreControlExceptions.done)
		addMethod("clone", to: .block, CorePhaserSupport.cloneCode)
		addMethod("Numeric", to: .adHoc, CoreExceptions.adHocNumeric)
		installTraitSupport()
		installRegexTruth()
	}
}

enum CorePhaserSupport {
	// The failure of a `PRE` or a `POST`. The exception keeps the
	// condition as it is written; the message shows it without the white
	// space around it.
	static func checkFailed(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "phaser-check-failed", &runtime)
		let word = runtime.heap.decont(arguments[0])
		let text = runtime.heap.decont(arguments[1])
		guard runtime.heap.isStr(word), runtime.heap.isStr(text) else {
			throw runtime.fail(.invalidOperand, "phaser-check-failed needs the word of the check and the text of its condition")
		}
		let phaser = runtime.heap.string(of: word)
		let condition = runtime.heap.string(of: text)
		var shown = Substring(condition)
		while let first = shown.first, first.isWhitespace {
			shown.removeFirst()
		}
		while let last = shown.last, last.isWhitespace {
			shown.removeLast()
		}
		let kind = phaser == "POST" ? "Postcondition" : "Precondition"
		throw runtime.resumable(runtime.raise(
			.phaserPrePost,
			"\(kind) '\(shown)' failed",
			fields: [FaultField("phaser", .string(phaser)), FaultField("condition", .string(condition))]
		))
	}

	// The value of a call where a `Failure` counts as thrown.
	static func fatalValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count > 0 else {
			return runtime.nilValue
		}
		try runtime.sink(arguments[0])
		return arguments[0]
	}

	// `clone` of a block or a routine: see `Runtime.cloneClosure`. What is
	// no closure, a bare code object or a dispatcher, is its own clone.
	static func cloneCode(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isClosure(invocant) else {
			return invocant
		}
		return runtime.cloneClosure(invocant.ref)
	}
}
