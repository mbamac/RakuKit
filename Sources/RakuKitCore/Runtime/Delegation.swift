// Attributes that answer for the methods their class does not have:
// `has $.inner handles *`.
//
// The class keeps a mark in the record of the attribute
// (`AttributeRecord.delegatesAll`) and nothing else: no method is made, and
// introspection shows none. A call of a method the invocant does not have
// asks the marked attributes of each class (`FallbackMethods.swift`): the
// first one whose value has a method of the name gets the call, with the
// arguments as they were passed. The attribute is read from its slot, at
// every call anew.
//
// A `handles` with names is no matter of the runtime: it makes methods of
// the class, which the generator writes.

extension Runtime {
	/// The name of the native function that marks an attribute as one that
	/// answers for the methods its class does not have. One argument, the
	/// key of the attribute, which it returns. No program can write it.
	public static let delegateAllRoutineName = "delegate all methods"

	// The name of the native function that reads the attribute a call goes
	// on to.
	static let delegateTargetRoutineName = "target of a delegation"

	// The name of the native function that takes the invocant off the
	// recorded arguments of a call.
	static let delegateArgumentsRoutineName = "arguments of a delegation"

	/// Makes an attribute answer for the methods its class, and any class
	/// derived from it, does not have: a call of one goes to the value of
	/// the attribute when that has the method.
	///
	/// - Parameters:
	///   - index: The index of the attribute among those of `owner`.
	///   - owner: The class that declares the attribute.
	public mutating func delegateAll(toAttribute index: Int, of owner: TypeID) {
		types.delegateAll(toAttribute: index, of: owner)
	}

	// The first attribute of a class that is marked and whose value, in an
	// object, has a method of a name; nil when there is none. The object
	// lies in rooted memory. Fails for a type object when an attribute has
	// to be read.
	mutating func delegatingAttribute(of object: Value, declaredBy owner: TypeID, for name: Symbol) throws(Raise) -> Int? {
		guard let info = types.classInfo(owner) else {
			return nil
		}
		var index = 0
		while index < info.pointee.attributes.count {
			if info.pointee.attributes[index].delegatesAll {
				let target = try attributeValue(of: object, declaredBy: owner, index: index)
				if findMethod(name, on: target).isPresent {
					return index
				}
			}
			index += 1
		}
		return nil
	}

	// A closure that calls a method by name on the value of an attribute
	// of the invocant it is called with, with the other arguments.
	mutating func delegatingCallee(_ name: Symbol, declaredBy owner: TypeID, index: Int) -> Value {
		let code = answeringCode(Runtime.delegateTargetRoutineName, CoreDelegation.assembleDelegate)
		return makeClosure(of: code, capturing: [.int(Runtime.attributeKey(declaredBy: owner, index: index)), .int(Int64(name.id))])
	}
}

extension TypeTable {
	// Marks an attribute. What the classes remember about methods they do
	// not have is stale from then on, as after a method was added.
	func delegateAll(toAttribute index: Int, of owner: TypeID) {
		guard let info = classInfo(owner), index >= 0, index < info.pointee.attributes.count,
			!info.pointee.attributes[index].delegatesAll
		else {
			return
		}
		info.pointee.attributes[index].delegatesAll = true
		storage.pointee.epoch &+= 1
	}
}

enum CoreDelegation {
	// See `Runtime.delegateAllRoutineName`.
	static func delegateAll(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "delegate-all", &runtime)
		let key = try CoreClasses.keyArgument(&runtime, arguments[0], "delegate-all")
		runtime.delegateAll(toAttribute: key.index, of: key.owner)
		return arguments[0]
	}

	// See `Runtime.delegateTargetRoutineName`. Two arguments: the record
	// of the call and the key of the attribute.
	static func target(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "delegate-target", &runtime)
		let key = try CoreClasses.keyArgument(&runtime, arguments[1], "delegate-target")
		guard runtime.isCallRecord(arguments[0]) else {
			throw runtime.fail(.invalidOperand, "A call is delegated without a record of its arguments")
		}
		let passed = runtime.heap.field(arguments[0].ref, CallRecordLayout.positional).ref
		guard runtime.heap.listCount(passed) > 0 else {
			throw runtime.fail(.wrongArgumentCount, "Too few positionals passed; expected 1 argument but got 0")
		}
		// The record keeps the invocant alive.
		let invocant = runtime.heap.decont(runtime.heap.listSlot(passed, 0))
		return try runtime.attributeValue(of: invocant, declaredBy: key.owner, index: key.index)
	}

	// See `Runtime.delegateArgumentsRoutineName`. One argument, the record
	// of the call. Returns a record of the same arguments without the
	// first.
	static func arguments(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "delegate-arguments", &runtime)
		guard runtime.isCallRecord(arguments[0]) else {
			throw runtime.fail(.invalidOperand, "A call is delegated without a record of its arguments")
		}
		return runtime.recordWithoutInvocant(arguments[0].ref)
	}

	// The code that hands a call on to an attribute. The closure holds the
	// key of the attribute and the number of the symbol of the name.
	static func assembleDelegate(_ runtime: inout Runtime) -> CodeBuilder {
		var builder = CodeBuilder(name: "!delegate", parameterCount: 2)
		CoreFallbacks.declareAnyArguments(&builder)
		let key = builder.captureFresh()
		let name = builder.captureFresh()
		let rest = builder.newRegisters(1)
		let window = builder.newRegisters(3)
		let target = window.advanced(by: 1)
		builder.emit(.move, rest, builder.parameter(1))
		builder.emit(.move, target, builder.parameter(1))
		builder.emitLoadCapture(target.advanced(by: 1), key)
		if let reader = runtime.findRoutine(Runtime.delegateTargetRoutineName),
			let shortener = runtime.findRoutine(Runtime.delegateArgumentsRoutineName)
		{
			builder.emitCallNative(shortener, rest, argumentCount: 1)
			builder.emitCallNative(reader, target, argumentCount: 2)
		}
		builder.emitLoadCapture(window, name)
		builder.emit(.move, target.advanced(by: 1), rest)
		let site = builder.constant(callSite: [.positional, .flattened], callee: .methodName)
		builder.emitCallWith(window, argumentCount: 2, callSite: site)
		builder.emit(.ret, window)
		return builder
	}
}

extension Runtime {
	// A record of the arguments of another without the first one. The
	// record is protected here; the result is not rooted.
	mutating func recordWithoutInvocant(_ record: ObjRef) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(record))
		let copy = heap.keep(.object(heap.allocate(type: .storage, fieldCount: CallRecordLayout.fieldCount)))
		let old = heap.field(record, CallRecordLayout.positional).ref
		let count = heap.listCount(old)
		let positional = makeEmptyList(type: .list, capacity: max(count - 1, 0))
		heap.setField(copy.ref, CallRecordLayout.positional, positional)
		var index = 1
		while index < count {
			listPush(positional, heap.listSlot(old, Int64(index)))
			index += 1
		}
		heap.setField(copy.ref, CallRecordLayout.named, heap.field(record, CallRecordLayout.named))
		heap.setField(copy.ref, CallRecordLayout.names, heap.field(record, CallRecordLayout.names))
		return copy
	}
}
