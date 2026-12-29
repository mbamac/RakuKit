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
// An attribute declared with anything else than one `*` answers for some
// names only (`handles /^x/`, `handles SomeRole`) or for all of them
// (`handles **`). Its class then also has a private method the generator
// has written, found by the name of the attribute, which is asked about
// every name. The class keeps it as it keeps any other private method, so
// the record of the attribute did not have to grow for it.
//
// A `handles` with names written out is no matter of the runtime: it makes
// methods of the class, which the generator writes. Names that are computed
// (`handles @names`) are turned into the same methods here, once, while the
// class is built (`delegateNames(in:toAttribute:)`).

extension Runtime {
	/// The name of the native function that tells whether a value written
	/// after `handles` takes the name of a method. Three arguments: the
	/// value, the name, a `Str`, and whether the value of the attribute
	/// has the method; returns a `Bool`. Registered by the library. No
	/// program can write the name.
	public static let delegationSelectorRoutineName = "selects a method to delegate"

	/// The name of the native function that gives a class the methods a
	/// computed value after `handles` names. Two arguments: the key of the
	/// attribute and the value; returns the list of what in the value is
	/// no name (``delegateNames(in:toAttribute:)``). Registered by the
	/// library. No program can write the name.
	public static let delegateNamesRoutineName = "delegate the methods named"

	/// The name of the private method that says which missing methods an
	/// attribute answers for. It takes the invocant, the name of the
	/// method, a `Str`, and whether the value of the attribute has it.
	/// Without such a method the attribute answers for what its value has.
	/// No program can write the name.
	///
	/// - Parameter attribute: The name of the attribute with its sigil and
	///   the twigil `!`.
	public static func delegationJudge(for attribute: String) -> String {
		"handles of " + attribute
	}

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

	// The first attribute of a class that is marked and answers for a name
	// in an object; nil when there is none. The object lies in rooted
	// memory. Fails for a type object when an attribute has to be read.
	mutating func delegatingAttribute(of object: Value, declaredBy owner: TypeID, for name: Symbol) throws(Raise) -> Int? {
		guard let info = types.classInfo(owner) else {
			return nil
		}
		var index = 0
		while index < info.pointee.attributes.count {
			if info.pointee.attributes[index].delegatesAll {
				let target = try attributeValue(of: object, declaredBy: owner, index: index)
				let hasMethod = findMethod(name, on: target).isPresent
				if try attribute(index, of: owner, answersFor: name, of: object, hasMethod: hasMethod) {
					return index
				}
			}
			index += 1
		}
		return nil
	}

	// Whether a marked attribute answers for a name: what the method that
	// judges it says, or, without one, whether its value has the method.
	mutating func attribute(
		_ index: Int, of owner: TypeID, answersFor name: Symbol, of object: Value, hasMethod: Bool
	) throws(Raise) -> Bool {
		guard let info = types.classInfo(owner), !info.pointee.privateMethods.isEmpty else {
			return hasMethod
		}
		let variable = info.pointee.attributes[index].declaration.variableName
		guard let judge = symbols.lookup(Runtime.delegationJudge(for: variable)) else {
			return hasMethod
		}
		let code = types.privateMethod(judge, of: owner)
		guard !code.isNull else {
			return hasMethod
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let text = heap.keep(heap.makeStr(symbols.name(of: name)))
		// The class keeps the method alive.
		let answer = heap.keep(try call(.object(code), [object, text, .bool(hasMethod)]))
		return try truth(of: answer)
	}

	/// Gives a class a method for every name in a value written after
	/// `handles` that was computed while the class is built: a text names
	/// a method of the class and of the value of the attribute, a pair
	/// one of the class with the one it calls, and a list holds any
	/// number of both. The value is read now; what becomes of a list
	/// later is no matter of the class.
	///
	/// - Parameters:
	///   - value: The value, in rooted memory; a container is read.
	///   - key: The key of the attribute, an `Int`.
	/// - Returns: A new list of what names no method and has to be asked
	///   about a name instead; not rooted.
	/// - Throws: ``Raise`` of class `X::Method::Duplicate` for a method
	///   the class declares itself, and when `key` is the key of nothing.
	public mutating func delegateNames(in value: Value, toAttribute key: Value) throws(Raise) -> Value {
		let place = try CoreClasses.keyArgument(&self, key, Runtime.delegateNamesRoutineName)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let rest = heap.keep(makeEmptyList())
		try delegateNames(in: value, toAttribute: place.index, of: place.owner, collecting: rest)
		return rest
	}

	// The same for a value or an element of it. `rest` gets what is no
	// name. Both are rooted by the caller.
	mutating func delegateNames(in value: Value, toAttribute index: Int, of owner: TypeID, collecting rest: Value) throws(Raise) {
		let content = heap.decont(value)
		guard heap.isInstance(content) else {
			listPush(rest, content)
			return
		}
		if heap.isStr(content) {
			let name = heap.string(of: content)
			try addDelegate(name, calling: name, onAttribute: index, of: owner)
		} else if heap.isPair(content) {
			let name = try stringify(heap.pairKey(content.ref))
			let target = try stringify(heap.pairValue(content.ref))
			try addDelegate(name, calling: target, onAttribute: index, of: owner)
		} else if heap.isList(content) {
			// One level of the native stack for every list in a list.
			try requireNativeStack()
			var element = 0
			while element < heap.listCount(content.ref) {
				try delegateNames(in: listValue(content.ref, element), toAttribute: index, of: owner, collecting: rest)
				element += 1
			}
		} else {
			listPush(rest, content)
		}
	}

	// Gives a class one method that calls another by name on the value of
	// an attribute.
	mutating func addDelegate(_ name: String, calling target: String, onAttribute index: Int, of owner: TypeID) throws(Raise) {
		let symbol = symbols.intern(name)
		let own = types.ownMethod(symbol, of: owner)
		if own.kind == .code, let info = types.classInfo(owner),
			!info.pointee.roleMethods.contains(where: { $0.name == symbol && $0.code == own.code })
		{
			// A method a role brought gives way to one of the class.
			let typeName = types.name(of: owner)
			throw raise(
				ExceptionName("X::Method::Duplicate"),
				"Package '\(typeName)' already has a method '\(name)' (did you mean to declare a multi method?)",
				fields: [
					FaultField("method-type", .string("method")), FaultField("method", .string(name)),
					FaultField("typename", .string(typeName)),
				]
			)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let method = heap.keep(delegatingCallee(symbols.intern(target), declaredBy: owner, index: index))
		try addCodeMethod(name, to: owner, method)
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
