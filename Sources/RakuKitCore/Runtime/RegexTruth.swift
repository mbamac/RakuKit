// The truth of a regex.
//
// A regex asked whether it is true matches the topic of the place it was
// written at, as that topic is when the question is asked, and leaves the
// result in the `$/` of that place. A regex therefore remembers the two
// variables: the closure the program holds has two fields behind its
// captures, the topic and `$/`, which the code of the place puts there
// through the routine registered here. A regex without them (one that is
// matched where it stands, one of the library) is true like any object.

extension Runtime {
	/// The name of the routine that gives a regex the variables of the
	/// place it is written at: three arguments, the regex, the topic and
	/// `$/`, the last two as they are, with their containers. The result
	/// is the regex the program holds from then on. No program can write
	/// the name.
	public static let regexContextRoutineName = "regex context"

	// Installs the routine and the method of this file. Called once, at
	// the very end of the installation of the core.
	mutating func installRegexTruth() {
		registerRoutine(Runtime.regexContextRoutineName, CoreRegexTruth.regexContext)
		addMethod("Bool", to: .regex, CoreRegexTruth.regexBool)
	}

	// The number of captures the code of a closure declares.
	func declaredCaptureCount(ofClosure closure: ObjRef) -> Int {
		let code = heap.field(closure, ClosureLayout.code)
		guard code.isObject else {
			return 0
		}
		return Int(heap.codePayload(code.ref).pointee.captureCount)
	}
}

enum CoreRegexTruth {
	static func regexContext(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, Runtime.regexContextRoutineName, &runtime)
		let regex = arguments[0]
		guard regex.isObject else {
			return regex
		}
		let header = runtime.heap.header(of: regex.ref)
		let held = Int(header.fieldCount)
		guard !header.isTypeObject, header.payloadKind == .closure,
			held == ClosureLayout.firstCapture + runtime.declaredCaptureCount(ofClosure: regex.ref)
		else {
			return regex
		}
		// The regex and the variables lie in the registers of the caller.
		let copy = runtime.heap.allocate(
			type: header.typeID,
			fieldCount: held + 2,
			payloadBytes: MemoryLayout<CodeEntry>.stride,
			payloadKind: .closure
		)
		runtime.heap.payloadPointer(copy).copyMemory(
			from: runtime.heap.payloadPointer(regex.ref), byteCount: MemoryLayout<CodeEntry>.stride)
		var field = 0
		while field < held {
			runtime.heap.setField(copy, field, runtime.heap.field(regex.ref, field))
			field += 1
		}
		runtime.heap.setField(copy, held, arguments[1])
		runtime.heap.setField(copy, held + 1, arguments[2])
		return .object(copy)
	}

	// `Regex.Bool`.
	static func regexBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let regex = arguments[0]
		guard regex.isObject else {
			return .bool(true)
		}
		let header = runtime.heap.header(of: regex.ref)
		if header.isTypeObject {
			return .bool(false)
		}
		let captures = runtime.declaredCaptureCount(ofClosure: regex.ref)
		guard header.payloadKind == .closure, Int(header.fieldCount) == ClosureLayout.firstCapture + captures + 2 else {
			return .bool(true)
		}
		let topic = runtime.heap.decont(runtime.heap.field(regex.ref, ClosureLayout.firstCapture + captures))
		if topic.isAbsent || (topic.isObject && runtime.heap.header(of: topic.ref).isTypeObject) {
			// Nothing to match against.
			return .bool(false)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let accepts = runtime.symbols.intern("ACCEPTS")
		let matched = try runtime.callMethod(accepts, on: regex, [topic])
		let result = runtime.heap.keep(matched)
		// The regex is rooted by the caller.
		let slash = runtime.heap.field(regex.ref, ClosureLayout.firstCapture + captures + 1)
		if slash.isContainer {
			try runtime.assign(result, to: slash)
		}
		return .bool(try runtime.truth(of: result))
	}
}
