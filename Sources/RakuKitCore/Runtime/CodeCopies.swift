// Code under another name.
//
// The name of a routine lies in its code object, which every closure of
// the routine shares. A value that has to answer `.name` with another name
// and be the same routine in everything else (a private method listed with
// its `!`) therefore needs a code object of its own: the same instructions,
// tables and constants, copied, with the other name.
//
// The copy is as large as the code; it is made only where a program asks
// for such a value.

extension Runtime {
	// A buffer of its own with the first `count` elements of another.
	private static func copied<T>(_ source: UnsafeMutablePointer<T>, _ count: Int) -> UnsafeMutablePointer<T> {
		let buffer = UnsafeMutablePointer<T>.allocate(capacity: max(count, 1))
		if count > 0 {
			buffer.update(from: source, count: count)
		}
		return buffer
	}

	// A code object like `code` whose name is `name`. The constants are the
	// same values, so the code of the blocks written in it is shared.
	// `code` is protected here; the result is not rooted.
	//
	// `bindsEveryCall`: no call takes the short way into the copy, so
	// every parameter, the invocant among them, is checked each time.
	mutating func codeObject(like code: ObjRef, named name: String, bindsEveryCall: Bool = false) -> ObjRef {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(code))
		let old = heap.codePayload(code).pointee
		let source = old.owner
		let parameterTotal = source.parameters.count
		var nameCount = 0
		for parameter in source.parameters {
			nameCount += parameter.names.count
		}
		let instructions = Runtime.copied(source.instructions, source.instructionCount)
		let captureSources = Runtime.copied(source.captureSources, Int(old.captureCount))
		let handlers = Runtime.copied(source.handlers, Int(old.handlerCount))
		let leaves = Runtime.copied(source.leaves, Int(old.leaveCount))
		let dynamics = Runtime.copied(source.dynamics, Int(old.dynamicCount) + source.lexicalCount)
		// Two numbers for each parameter, as the builder lays them out.
		let quickParameters = Runtime.copied(source.quickParameters, parameterTotal * 2)
		let bindings = Runtime.copied(source.bindings, parameterTotal)
		let bindingNames = Runtime.copied(source.bindingNames, nameCount)
		// From here on the buffers belong to the owner.
		let owner = CodeOwner(
			bindings: bindings,
			bindingNames: bindingNames,
			dynamics: dynamics,
			lexicalCount: source.lexicalCount,
			quickParameters: quickParameters,
			instructions: instructions,
			instructionCount: source.instructionCount,
			name: name,
			sourceName: source.sourceName,
			lines: source.lines,
			parameters: source.parameters,
			captureSources: captureSources,
			handlers: handlers,
			leaves: leaves,
			returnType: source.returnType,
			signatureNotes: source.signatureNotes
		)
		let payload = CodePayload(
			entry: CodeEntry(
				instructions: instructions,
				// The address of the constants is set once the object exists.
				constants: UnsafeRawPointer(instructions).assumingMemoryBound(to: Value.self),
				registerCount: old.entry.registerCount,
				parameterCount: bindsEveryCall ? -1 : old.entry.parameterCount
			),
			instructionCount: old.instructionCount,
			requiredParameterCount: old.requiredParameterCount,
			positionalCount: old.positionalCount,
			slotCount: old.slotCount,
			signatureFlags: old.signatureFlags,
			returnRegister: old.returnRegister,
			dynamicCount: old.dynamicCount,
			dynamics: dynamics,
			quickParameters: quickParameters,
			bindings: bindings,
			bindingNames: bindingNames,
			captureCount: old.captureCount,
			captureSources: captureSources,
			handlerCount: old.handlerCount,
			handlers: handlers,
			leaveCount: old.leaveCount,
			leaves: leaves,
			closureType: old.closureType,
			matchRegister: old.matchRegister,
			owner: owner
		)
		let count = heap.constantCount(of: code)
		let copy = heap.allocateWithPayload(type: .code, payload: payload, kind: .code, fieldCount: count)
		heap.codePayload(copy).pointee.entry.constants = heap.fields(of: copy)
		var index = 0
		while index < count {
			heap.setField(copy, index, heap.field(code, index))
			index += 1
		}
		return copy
	}

	/// A routine like another whose name is `name`: a closure with the
	/// same captured variables, or bare code, over a copy of the code
	/// object. What is neither (a dispatcher, a method written in Swift)
	/// is given back as it is.
	///
	/// - Parameters:
	///   - routine: The routine; it does not have to be rooted.
	///   - name: The name of the copy.
	///   - bindsEveryCall: True for a copy every call of which checks its
	///     arguments against the signature, the invocant of a method call
	///     too.
	/// - Returns: The copy; not rooted.
	public mutating func routine(like routine: Value, named name: String, bindsEveryCall: Bool = false) -> Value {
		guard routine.isObject, !heap.isDispatcher(routine) else {
			return routine
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(routine)
		if heap.isCode(routine) {
			return .object(codeObject(like: routine.ref, named: name, bindsEveryCall: bindsEveryCall))
		}
		guard heap.isClosure(routine) else {
			return routine
		}
		let code = heap.keep(
			.object(codeObject(like: heap.field(routine.ref, ClosureLayout.code).ref, named: name, bindsEveryCall: bindsEveryCall)))
		let copy = heap.keep(.object(allocateClosure(of: code.ref)))
		let count = min(heap.captureCount(ofClosure: routine.ref), heap.captureCount(ofClosure: copy.ref))
		var index = 0
		while index < count {
			heap.setField(copy.ref, ClosureLayout.firstCapture + index, heap.capture(index, of: routine.ref))
			index += 1
		}
		return copy
	}

	// The method to give a class in the place of one whose invocant is
	// written, or was compiled, for a type the class is not: a copy that
	// checks its invocant at every call, since the way a method call
	// finds it no longer vouches for the invocant. Any other code is
	// given back as it is. Not rooted.
	mutating func methodFitting(_ type: TypeID, _ method: Value) -> Value {
		guard method.isObject, !heap.isDispatcher(method), heap.isClosure(method) || heap.isCode(method) else {
			return method
		}
		let code = heap.code(of: method.ref)
		let payload = heap.codePayload(code)
		guard payload.pointee.entry.parameterCount != -1,
			let invocant = payload.pointee.owner.parameters.first(where: { $0.isInvocant }),
			invocant.type != .null, !types.isSubtype(type, of: invocant.type)
		else {
			return method
		}
		return routine(like: method, named: heap.name(ofCode: code), bindsEveryCall: true)
	}
}
