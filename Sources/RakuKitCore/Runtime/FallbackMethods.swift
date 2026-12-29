// Calls of a method the invocant does not have.
//
// When the ordinary lookup of a method a program calls has found nothing,
// the classes of the invocant are asked a second time, in the order of the
// linearization. Each of them can answer in two ways, the first one first:
//
// - with an attribute declared `handles *`, whose value has a method of the
//   name (`Delegation.swift`);
// - with a method or a submethod `FALLBACK`, which is called with the name in
//   front of the arguments.
//
// A call that finds its method pays nothing for this. The instruction that
// calls a method fails as it always did, and the failure is what asks:
// `findHandler` hands it to `answerMissingMethod`, and the other ways of a
// call by name (`callWith`, a name computed by the program) ask where they
// would fail.
//
// Only a call a program has written asks. What the runtime calls by itself
// (`Numeric`, `gist`, `DESTROY`, …) goes through `Runtime.callMethod`, which
// does not.
//
// The answer is always something to call with the arguments of the call as
// they are, the invocant first: a closure of a piece of code of the runtime's
// own that rearranges the arguments and makes the call that is meant. The
// name of that code starts with `!`, which keeps its frame out of every
// error report.

extension Runtime {
	/// The name of the native function that puts the name of a method into
	/// the recorded arguments of its call. No program can write it.
	static let fallbackArgumentsRoutineName = "arguments of a fallback"

	// The method that answers for the names a class has no method for.
	static let fallbackMethodName = "FALLBACK"

	/// Installs the native functions of this file and of `Delegation.swift`.
	/// Called once, when the runtime is created, behind everything else, so
	/// that the numbers of the native functions before it stay as they are.
	mutating func installCoreFallbacks() {
		registerRoutine(Runtime.fallbackArgumentsRoutineName, CoreFallbacks.arguments)
		registerRoutine(Runtime.delegateTargetRoutineName, CoreDelegation.target)
		registerRoutine(Runtime.delegateArgumentsRoutineName, CoreDelegation.arguments)
		registerRoutine(Runtime.delegateAllRoutineName, CoreDelegation.delegateAll)
		addMethod("add_method", to: classSupport.metaType, CoreRoleVariants.howAddMethod)
		addMethod("add_multi_method", to: classSupport.metaType, CoreRoleVariants.howAddMultiMethod)
		addMethod("candidates", to: classSupport.roleMetaType, CoreRoleVariants.howCandidates)
		registerRoutine(Runtime.roleVariantRoutineName, CoreRoleVariants.roleVariant)
		registerRoutine(Runtime.definiteRoutineName, CoreMetaObjects.definite)
		registerRoutine(Runtime.parameterizeByNameRoutineName, CoreRoleVariants.parameterizeByName)
	}

	// MARK: The question

	// Whether some class of a type may answer for a method the type does
	// not have: the cheap question, in front of the one below.
	mutating func hasAnswerer(_ type: TypeID) -> Bool {
		let asked = types.isSubset(type) ? types.subsetBase(of: type) : type
		// What a class remembers is asked before the name is looked up:
		// nearly every question ends there.
		if let known = types.rememberedAnswerForMissing(asked) {
			return known
		}
		if types.isRole(asked) {
			// A role as the invocant: the class that stands in for it
			// has the methods the role declares (`answerOfPun`).
			return true
		}
		return types.mayAnswerForMissing(asked, symbols.lookup(Runtime.fallbackMethodName) ?? .null)
	}

	// Something to call in the place of a method the invocant does not
	// have, with the invocant and the arguments of the call; nil when no
	// class of the invocant answers for the name. `type` is where the
	// search starts: the type of the invocant, or the class a call names.
	//
	// The invocant lies in rooted memory and holds no container; absent
	// when only the type is known, and then no attribute is asked. Fails
	// when an attribute has to be asked and the invocant is a type
	// object. The result is not rooted.
	@inline(never)
	mutating func answerForMissing(_ name: Symbol, in type: TypeID, on invocant: Value) throws(Raise) -> Value? {
		// Calling an object as code and putting a value aside are no calls
		// by name, also where a program writes them as such.
		guard type != .null, name != classSupport.callMe, name != classSupport.sink, hasAnswerer(type) else {
			return nil
		}
		if types.isRole(type) {
			return try answerOfPun(name, for: type)
		}
		let fallback = symbols.lookup(Runtime.fallbackMethodName) ?? .null
		if let info = types.classInfo(type), info.pointee.primitive & PrimitiveMark.made != 0 {
			// A type with a metaobject of the program's own: that is
			// asked, and nothing else.
			return try methodOfPrimitive(name, in: type)
		}
		// A subset has no methods of its own.
		for member in types.mro(of: types.isSubset(type) ? types.subsetBase(of: type) : type) {
			if invocant.isObject, let index = try delegatingAttribute(of: invocant, declaredBy: member, for: name) {
				return delegatingCallee(name, declaredBy: member, index: index)
			}
			let entry = types.ownFallback(of: member, fallback)
			if entry.kind == .code {
				return fallbackCallee(.object(entry.code), name: name)
			}
		}
		return nil
	}

	// The answer for a role that is the invocant itself, whatever the
	// call looks like (the role in a variable, a name computed when the
	// call runs): the method of the class that stands in for the role,
	// called on that class. The role has only the methods every type
	// inherits, so a name the role declares always ends here. Nil when
	// the class has no such method and nothing of it answers for one;
	// fails when the role cannot be made a class. The result is not
	// rooted.
	@inline(never)
	mutating func answerOfPun(_ name: Symbol, for role: TypeID) throws(Raise) -> Value? {
		try refuseUnmetRequirements(of: role)
		let pun = try composedPun(of: role)
		guard types.findMethod(name, in: pun).isPresent || hasAnswerer(pun) else {
			return nil
		}
		let code = answeringCode(Runtime.delegateArgumentsRoutineName, CoreFallbacks.assemblePunCall)
		// The type object is kept alive by the table of types.
		return makeClosure(of: code, capturing: [.object(types.typeObject(of: pun)), .int(Int64(name.id))])
	}

	// The same for the type of the invocant itself.
	mutating func answerForMissing(_ name: Symbol, on invocant: Value) throws(Raise) -> Value? {
		try answerForMissing(name, in: heap.typeID(of: invocant), on: invocant)
	}

	// Whether a call of a method the invocant does not have would be
	// answered. A question that fails counts as an answer: the call asks
	// again and fails the same way.
	mutating func somethingAnswers(for name: Symbol, on invocant: Value) -> Bool {
		let receiver = heap.decont(invocant)
		let type = heap.typeID(of: receiver)
		guard type != .null, hasAnswerer(type) else {
			return false
		}
		do {
			return try answerForMissing(name, on: receiver) != nil
		} catch {
			clearPendingFailure()
			return true
		}
	}

	// A closure that calls a `FALLBACK` with a name in front of the
	// arguments it is called with. The method is kept alive by its class.
	mutating func fallbackCallee(_ method: Value, name: Symbol) -> Value {
		let code = answeringCode(Runtime.fallbackArgumentsRoutineName, CoreFallbacks.assembleFallback)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let text = heap.keep(heap.makeStr(symbols.name(of: name)))
		return makeClosure(of: code, capturing: [method, text])
	}

	// Set in the key under which a piece of answering code is kept among
	// the values made for native functions. What is kept is a code object,
	// not a closure, so it must never be found as the value of the
	// function itself (a routine looked up by a name computed at run time).
	static let answeringCodeKey: UInt32 = 1 << 30

	// The code of the closures above and of those of `Delegation.swift`:
	// assembled the first time it is needed, and kept from then on under
	// the number of the native function it calls first, where the values
	// made for native functions are kept.
	mutating func answeringCode(_ routine: String, _ assemble: (inout Runtime) -> CodeBuilder) -> ObjRef {
		guard let native = findRoutine(routine) else {
			fatalError("RakuKit: the native function '\(routine)' was never registered")
		}
		let key = native.raw | Runtime.answeringCodeKey
		if let root = operatorValues[key] {
			return heap.permanentRoot(root).ref
		}
		let builder = assemble(&self)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let code: ObjRef
		do {
			code = try builder.finish(&self)
		} catch {
			fatalError("RakuKit: the code that answers for a missing method cannot be assembled: \(error)")
		}
		operatorValues[key] = heap.addPermanentRoot(.object(code))
		return code
	}

	// MARK: The calls that ask

	// The instruction in front of `pc`, in the topmost frame of `task`,
	// has thrown because of a method that is missing. When it is a call of
	// a method by name and a class of the invocant answers for the name,
	// the frame of the answer is entered, and the result is where the loop
	// goes on. Nil, with a failure pending, for everything else: the same
	// failure, or the one the question or the call ended in.
	@inline(never)
	mutating func answerMissingMethod(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>) -> UnsafePointer<UInt64>? {
		guard task.pointee.frameCount > 0 else {
			return nil
		}
		let word = (pc - 1).pointee
		guard Instruction.opcode(word) == .callMethod else {
			return nil
		}
		let frame = task.pointee.frames[task.pointee.frameCount - 1]
		let a = Instruction.a(word)
		let registers = task.pointee.registers + Int(frame.base) + a
		let name = Symbol(id: UInt32(truncatingIfNeeded: frame.constants[Instruction.c(word)].rawPayload))
		// The instruction has put the invocant in place without its
		// container.
		let invocant = registers[0]
		let type = heap.typeID(of: invocant)
		// A method that is there and has failed the same way inside is no
		// missing method of this call.
		guard type != .null, !types.findMethod(name, in: type).isPresent, hasAnswerer(type) else {
			return nil
		}
		clearPendingFailure()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		do {
			guard let answer = try answerForMissing(name, on: invocant) else {
				_ = methodNotFound(name, invocant)
				return nil
			}
			let callee = heap.keep(answer)
			let arguments = CallArguments(
				positional: UnsafePointer(registers),
				positionalCount: Instruction.b(word),
				names: nil,
				named: nil,
				namedCount: 0
			)
			let base = Int(frame.base) + a
			return try enterFrameBinding(task, callee, arguments, base: base, resultSlot: base, returnPC: pc)
		} catch {
			// What is pending now is why the answer could not be called.
			return nil
		}
	}

	/// Calls a method by name as a call written in the program does: when
	/// the invocant has no such method, a class of it that answers for the
	/// names it does not have (`handles *`, `FALLBACK`) is asked.
	///
	/// ``callMethod(_:on:_:)`` is for the calls the runtime makes by
	/// itself, which never reach a `FALLBACK`.
	///
	/// - Parameters:
	///   - name: The method name.
	///   - invocant: The object to call the method on.
	///   - positional: The positional arguments after the invocant.
	///   - named: The arguments passed by name.
	/// - Returns: The result of the call, not rooted.
	/// - Throws: ``Raise`` when nothing answers for the name or the call
	///   fails.
	public mutating func callWrittenMethod(
		_ name: Symbol,
		on invocant: Value,
		_ positional: [Value] = [],
		named: [(name: String, value: Value)] = []
	) throws(Raise) -> Value {
		let receiver = heap.decont(invocant)
		if !findMethod(name, on: receiver).isPresent {
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			heap.protect(receiver)
			for argument in positional {
				heap.protect(argument)
			}
			for argument in named {
				heap.protect(argument.value)
			}
			if let answer = try answerForMissing(name, on: receiver) {
				return try call(heap.keep(answer), [receiver] + positional, named: named)
			}
		}
		return try callMethod(name, on: receiver, positional, named: named)
	}
}

extension TypeTable {
	// Whether some class of the linearization of a type answers for
	// methods the type does not have. A class remembers the answer until a
	// method is added to any type, which a new `FALLBACK` is and what
	// `delegateAll` counts as.
	// The answer a class remembers, while it is still good; nil when it
	// has to be worked out, and for a type that is no class of a program.
	func rememberedAnswerForMissing(_ type: TypeID) -> Bool? {
		guard let info = classInfo(type), info.pointee.missingEpoch == storage.pointee.epoch else {
			return nil
		}
		return info.pointee.answersMissing
	}

	func mayAnswerForMissing(_ type: TypeID, _ fallback: Symbol) -> Bool {
		guard let info = classInfo(type) else {
			return answersForMissing(type, fallback)
		}
		let epoch = storage.pointee.epoch
		if info.pointee.missingEpoch != epoch {
			info.pointee.answersMissing = answersForMissing(type, fallback)
			info.pointee.missingEpoch = epoch
		}
		return info.pointee.answersMissing
	}

	func answersForMissing(_ type: TypeID, _ fallback: Symbol) -> Bool {
		if let info = classInfo(type), info.pointee.primitive & PrimitiveMark.made != 0 {
			// Its metaobject is asked for every method.
			return true
		}
		for member in mro(of: type) {
			if ownFallback(of: member, fallback).isPresent {
				return true
			}
			if let info = classInfo(member), info.pointee.attributes.contains(where: { $0.delegatesAll }) {
				return true
			}
		}
		return false
	}

	// The `FALLBACK` a type declares itself, a method or a submethod.
	// Unlike any other submethod it answers for derived classes as well:
	// the search is made class by class, not on the invocant's type.
	func ownFallback(of type: TypeID, _ fallback: Symbol) -> MethodEntry {
		guard fallback != .null else {
			return .absent
		}
		if let info = classInfo(type) {
			if info.pointee.ignoresFallback {
				return .absent
			}
			if let submethod = info.pointee.submethods[fallback] {
				return submethod
			}
		}
		return ownMethod(fallback, of: type)
	}
}

enum CoreFallbacks {
	// See `Runtime.fallbackArgumentsRoutineName`. Two arguments: the
	// record of a call and the name, a `Str`. Returns a record of the
	// same call with the name behind the invocant.
	static func arguments(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "fallback-arguments", &runtime)
		guard runtime.isCallRecord(arguments[0]) else {
			throw runtime.fail(.invalidOperand, "A fallback is called without a record of its arguments")
		}
		return runtime.recordInserting(arguments[1], into: arguments[0].ref)
	}

	// The code that calls a `FALLBACK`: it takes whatever it is called
	// with, puts the name behind the invocant, and calls the method its
	// closure holds.
	static func assembleFallback(_ runtime: inout Runtime) -> CodeBuilder {
		var builder = CodeBuilder(name: "!fallback", parameterCount: 2)
		CoreFallbacks.declareAnyArguments(&builder)
		let method = builder.captureFresh()
		let name = builder.captureFresh()
		let window = builder.newRegisters(2)
		builder.emit(.move, window, builder.parameter(1))
		builder.emitLoadCapture(window.advanced(by: 1), name)
		if let native = runtime.findRoutine(Runtime.fallbackArgumentsRoutineName) {
			builder.emitCallNative(native, window, argumentCount: 2)
		}
		builder.emit(.move, window.advanced(by: 1), window)
		builder.emitLoadCapture(window, method)
		let site = builder.constant(callSite: [.flattened])
		builder.emitCallWith(window, argumentCount: 1, callSite: site)
		builder.emit(.ret, window)
		return builder
	}

	// The code that hands a call on a role on to the class that stands in
	// for it. The closure holds the type object of that class and the
	// number of the symbol of the name; the arguments go on as they are,
	// without the role in front.
	static func assemblePunCall(_ runtime: inout Runtime) -> CodeBuilder {
		var builder = CodeBuilder(name: "!pun", parameterCount: 2)
		CoreFallbacks.declareAnyArguments(&builder)
		let pun = builder.captureFresh()
		let name = builder.captureFresh()
		let rest = builder.newRegisters(1)
		let window = builder.newRegisters(3)
		builder.emit(.move, rest, builder.parameter(1))
		if let shortener = runtime.findRoutine(Runtime.delegateArgumentsRoutineName) {
			builder.emitCallNative(shortener, rest, argumentCount: 1)
		}
		builder.emitLoadCapture(window, name)
		builder.emitLoadCapture(window.advanced(by: 1), pun)
		builder.emit(.move, window.advanced(by: 2), rest)
		let site = builder.constant(callSite: [.positional, .flattened], callee: .methodName)
		builder.emitCallWith(window, argumentCount: 2, callSite: site)
		builder.emit(.ret, window)
		return builder
	}

	// Gives code its two parameters: one that lets every argument in and
	// keeps none, and the record of the arguments as they were passed.
	static func declareAnyArguments(_ builder: inout CodeBuilder) {
		builder.closureType = .sub
		var rest = ParameterInfo()
		rest.kind = .capture
		builder.declareParameter(0, rest)
		var record = ParameterInfo()
		record.kind = .arguments
		builder.declareParameter(1, record)
		builder.bindsSignature = true
	}
}

extension Runtime {
	// A record of the arguments of another with one more behind the first.
	// Both are protected here; the result is not rooted.
	mutating func recordInserting(_ value: Value, into record: ObjRef) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(value)
		heap.protect(.object(record))
		let copy = heap.keep(.object(heap.allocate(type: .storage, fieldCount: CallRecordLayout.fieldCount)))
		let old = heap.field(record, CallRecordLayout.positional).ref
		let count = heap.listCount(old)
		let positional = makeEmptyList(type: .list, capacity: count + 1)
		heap.setField(copy.ref, CallRecordLayout.positional, positional)
		var index = 0
		while index < count {
			listPush(positional, heap.listSlot(old, Int64(index)))
			if index == 0 {
				listPush(positional, value)
			}
			index += 1
		}
		heap.setField(copy.ref, CallRecordLayout.named, heap.field(record, CallRecordLayout.named))
		heap.setField(copy.ref, CallRecordLayout.names, heap.field(record, CallRecordLayout.names))
		return copy
	}
}
