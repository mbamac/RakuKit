// Autothreading: a call that was handed a junction where it takes one value
// is made once for each value of the junction, and the junction of the
// results, of the same kind, is the result of the call.
//
// Nothing on the way of a call that works asks whether an argument is a
// junction. The question is asked where a call has already failed:
//
// - the binding of a signature or the choice of a `multi` candidate fails,
//   and one of the arguments is a junction the code does not take
//   (`enterThreaded`);
// - a routine entered on the short way, which checks nothing, finds a
//   junction when the code at its start puts a parameter in place: the
//   `item` instruction, which has to look at every value that can be
//   walked anyway, refuses it (`ItemMode.refusingJunctions`), and the
//   frame, which has done nothing yet, gives way to the repeated call;
// - a method is called on a junction that has no such method
//   (`methodNotFound`);
// - a native function needs one value of an argument that is a junction:
//   its conversions find no method for it, or it says so itself
//   (`junctionRefused`).
//
// The last three are throws with `junctionIsPending` set. The loop that
// catches one finds the instruction that failed and carries the call out
// anew (`deliverAutothreaded`), the way it turns a throw into a `Failure`.
//
// Which junction is taken apart first decides the shape of the result: the
// leftmost `all` or `none` among the positional arguments, then the
// leftmost `any` or `one`, then the arguments passed by name in their
// order. The calls made for its values fail in their turn when another
// junction is left, and are taken apart the same way. A parameter of the
// type `Mu` or `Junction` takes a junction as it is.
//
// Code written in the language is called again from a frame of the
// machine, not from Swift: the frame of a small piece of code (the
// drivers below) that walks the values and calls. So a call that is
// repeated can do everything a call can (`take`, a `return` through it,
// an exception that is resumed). A native function is called again from
// Swift, as it was called the first time.

// The fields of the state a driver works on: a cell of the runtime's own,
// its one argument. It must not have as many fields as the record of a
// call, which the flattening of arguments tells by that number.
enum ThreadLayout {
	// What is called for each value: a closure, a code object or a
	// dispatcher; for a call of a method on each value of a junction, the
	// number of the method's name as an `Int`.
	static let callee = 0
	// The arguments, as a record of a call (`CallRecordLayout`); without
	// the invocant when a method is called on each value.
	static let record = 1
	// The values of the junction, a `List`.
	static let values = 2
	// The results so far, a `List`.
	static let results = 3
	// The raw value of the kind of the junction.
	static let kind = 4
	// Which argument of the record the values take the place of: the
	// index of a positional one, or -(index + 1) of a named one.
	static let position = 5
	// The index of the next value.
	static let next = 6
	// The value the call in progress is made for.
	static let current = 7

	static let fieldCount = 8
}

enum CoreAutothreading {
	static let driverName = "!thread"
	static let callMeName = "!call-me"

	// The state a driver handed to one of its native functions.
	static func stateOf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> ObjRef {
		guard arguments.count >= 1, arguments[0].isObject, runtime.heap.typeID(of: arguments[0]) == .storage,
			Int(runtime.heap.header(of: arguments[0].ref).fieldCount) == ThreadLayout.fieldCount
		else {
			throw runtime.fail(.invalidOperand, "A call for each value of a junction without its state")
		}
		return arguments[0].ref
	}

	// Puts the next value of the junction in its place among the
	// arguments and gives back what to call; nothing at all (the register
	// is left without a value) when every value has had its call.
	static func next(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let state = try stateOf(&runtime, arguments)
		let values = runtime.heap.field(state, ThreadLayout.values).ref
		let index = Int(runtime.heap.field(state, ThreadLayout.next).intValue)
		guard index < runtime.heap.listCount(values) else {
			return .absent
		}
		let value = runtime.heap.listSlot(values, Int64(index))
		runtime.heap.setField(state, ThreadLayout.next, .int(Int64(index + 1)))
		runtime.heap.setField(state, ThreadLayout.current, value)
		let callee = runtime.heap.field(state, ThreadLayout.callee)
		if !callee.isInt {
			let record = runtime.heap.field(state, ThreadLayout.record).ref
			let position = Int(runtime.heap.field(state, ThreadLayout.position).intValue)
			if position >= 0 {
				runtime.setListSlot(runtime.heap.field(record, CallRecordLayout.positional).ref, position, value)
			} else {
				runtime.setListSlot(runtime.heap.field(record, CallRecordLayout.named).ref, -position - 1, value)
			}
		}
		return callee
	}

	// The arguments of the call in progress: the record, which the call
	// flattens.
	static func record(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let state = try stateOf(&runtime, arguments)
		return runtime.heap.field(state, ThreadLayout.record)
	}

	// The value the call in progress is made for: the invocant, when a
	// method is called on each value.
	static func current(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let state = try stateOf(&runtime, arguments)
		return runtime.heap.field(state, ThreadLayout.current)
	}

	// Keeps the result of the call that has just returned. Two arguments:
	// the state and the result.
	static func collect(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let state = try stateOf(&runtime, arguments)
		try CoreOperators.expect(2, arguments, "collect", &runtime)
		// The list is reachable from the state, and the result lies in a
		// register of the driver.
		runtime.listPush(runtime.heap.field(state, ThreadLayout.results), runtime.heap.decont(arguments[1]))
		return arguments[0]
	}

	// The junction of the results.
	static func finish(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let state = try stateOf(&runtime, arguments)
		let kind = JunctionKind(rawValue: runtime.heap.field(state, ThreadLayout.kind).intValue) ?? .any
		return runtime.makeJunction(kind, of: runtime.heap.field(state, ThreadLayout.results))
	}

	// `junction.THREAD(&code)`: the code is called with each value, and
	// the junction of what it gives back, of the same kind, is the
	// result. The calls are made from here, so nothing that leaves the
	// code for a frame further out passes through them.
	static func thread(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "THREAD", &runtime)
		guard let junction = CoreJunctions.parts(runtime, runtime.heap.decont(arguments[0])) else {
			throw runtime.fail(.invalidOperand, "THREAD needs a junction to call the code for")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let total = runtime.heap.listCount(junction.values)
		let results = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: total))
		var index = 0
		while index < total {
			// The values stay reachable from the invocant.
			let value = runtime.heap.listSlot(junction.values, Int64(index))
			let result = try runtime.call(arguments[1], [value])
			// The list has room for it.
			runtime.listPush(results, runtime.heap.decont(result))
			index += 1
		}
		return runtime.makeJunction(junction.kind, of: results)
	}

	// `target[index]` as a function of two arguments, for an index that
	// is a junction.
	static func atPos(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "at-pos", &runtime)
		return try CoreLists.atPos(&runtime, arguments[0], arguments[1])
	}

	// See `Runtime.junctionTurnsRoutineName`.
	static func junctionTurns(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.junctionTurnsRoutineName, &runtime)
		let source = arguments[0]
		guard runtime.heap.isList(source), !runtime.isLazyList(source) else {
			return source
		}
		let count = runtime.heap.listCount(source.ref)
		var index = 0
		while index < count && !runtime.heap.isJunction(runtime.heap.decont(runtime.heap.listSlot(source.ref, Int64(index)))) {
			index += 1
		}
		guard index < count else {
			return source
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let turns = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count + 1))
		index = 0
		while index < count {
			// The elements stay reachable from the source.
			try runtime.appendJunctionValues(runtime.heap.listSlot(source.ref, Int64(index)), to: turns)
			index += 1
		}
		return turns
	}

	// The native functions a driver calls.
	struct Intrinsics {
		var next = NativeID(raw: 0)
		var record = NativeID(raw: 0)
		var current = NativeID(raw: 0)
		var collect = NativeID(raw: 0)
		var finish = NativeID(raw: 0)
	}

	// The code that makes a call once for each value of a junction. One
	// parameter, the state. In a loop: the next value is put in place and
	// the callee fetched; the call is made with the arguments of the
	// record flattened; the result is kept. At the end the junction of
	// the results is returned.
	//
	// `ofMethod` gives the driver that calls a method on each value: the
	// callee is then the name, and the value goes in front of the
	// flattened arguments as the invocant.
	static func assembleDriver(_ intrinsics: Intrinsics, ofMethod: Bool) -> CodeBuilder {
		var builder = CodeBuilder(name: driverName, parameterCount: 1)
		let state = builder.parameter(0)
		let window = builder.newRegisters(ofMethod ? 3 : 2)
		let first = window.advanced(by: 1)
		let turn = builder.newLabel()
		let call = builder.newLabel()
		let done = builder.newLabel()
		builder.bind(turn)
		builder.emit(.move, window, state)
		builder.emitCallNative(intrinsics.next, window, argumentCount: 1)
		builder.emitJumpIfPresent(window, to: call)
		builder.emitJump(to: done)
		builder.bind(call)
		if ofMethod {
			builder.emit(.move, first, state)
			builder.emitCallNative(intrinsics.current, first, argumentCount: 1)
			let rest = first.advanced(by: 1)
			builder.emit(.move, rest, state)
			builder.emitCallNative(intrinsics.record, rest, argumentCount: 1)
			let site = builder.constant(callSite: [.positional, .flattened], callee: .methodName)
			builder.emitCallWith(window, argumentCount: 2, callSite: site)
		} else {
			builder.emit(.move, first, state)
			builder.emitCallNative(intrinsics.record, first, argumentCount: 1)
			let site = builder.constant(callSite: [.flattened])
			builder.emitCallWith(window, argumentCount: 1, callSite: site)
		}
		builder.emit(.move, first, window)
		builder.emit(.move, window, state)
		builder.emitCallNative(intrinsics.collect, window, argumentCount: 2)
		builder.emitJump(to: turn)
		builder.bind(done)
		builder.emit(.move, window, state)
		builder.emitCallNative(intrinsics.finish, window, argumentCount: 1)
		builder.emit(.ret, window)
		return builder
	}

	// The code that calls the method `CALL-ME` on an object that was
	// called as if it were code. Two parameters: the object, and the
	// record of the arguments of the call, which go on flattened behind
	// the object as the invocant.
	static func assembleCallMe(_ name: Symbol) -> CodeBuilder {
		var builder = CodeBuilder(name: callMeName, parameterCount: 2)
		let window = builder.newRegisters(3)
		let invocant = window.advanced(by: 1)
		builder.emitLoadInt(window, Int64(name.id))
		builder.emit(.move, invocant, builder.parameter(0))
		builder.emit(.move, invocant.advanced(by: 1), builder.parameter(1))
		let site = builder.constant(callSite: [.positional, .flattened], callee: .methodName)
		builder.emitCallWith(window, argumentCount: 2, callSite: site)
		builder.emit(.ret, window)
		return builder
	}
}

extension Runtime {
	// MARK: What library code asks and says

	/// Tells whether a value is a junction. A container is asked about its
	/// content; the type object `Junction` is not one.
	public func isJunction(_ value: Value) -> Bool {
		heap.isJunction(heap.decont(value))
	}

	/// Tells whether a parameter of a type takes a junction as it is:
	/// `Mu` does, and `Junction` itself.
	public func takesJunction(_ type: TypeID) -> Bool {
		type == .mu || types.isSubtype(junctionSupport.type, of: type)
	}

	/// The failure of native code that was handed a junction where it
	/// takes one value.
	///
	/// ```swift
	/// if runtime.isJunction(arguments[1]) {
	/// 	throw runtime.junctionRefused(arguments[1])
	/// }
	/// ```
	///
	/// The loop that made the call catches the throw and calls the
	/// function again, once for each value of the junction that stands
	/// among its arguments, the leftmost `all` or `none` first; the
	/// junction of the results is the result of the call. A function
	/// called as a method is not called again for a junction that is its
	/// invocant. So the function refuses before it has done anything that
	/// must not happen twice, and only where it would otherwise fail or
	/// answer for the junction as if it were a value: a call that works
	/// pays nothing for the question.
	///
	/// A function that converts its arguments with ``numify(_:)``,
	/// ``stringify(_:)`` or ``numericOperands(_:_:)`` does not have to
	/// ask: the conversion of a junction throws this by itself.
	///
	/// When the throw does not come out of an instruction that can be
	/// carried out anew (it passes through native code that needed the
	/// value, or the junction is not an argument of the call), it is an
	/// ordinary failure of a type check.
	///
	/// - Parameter value: The junction; named in the failure.
	/// - Returns: The error to throw.
	@inline(never)
	public mutating func junctionRefused(_ value: Value) -> Raise {
		let error = raise(.typeCheckBinding, "Type check failed in binding; expected Any but got \(typeName(of: value))")
		junctionIsPending = true
		return error
	}

	/// What a native function does when another one it called with its own
	/// arguments has thrown because of a junction, and the answer it owes
	/// is not simply that of the other for each value: it has the other
	/// called for each value here, and makes its answer of the junction.
	/// The negation of an operator is the case: `!=` is `not ==` of the
	/// operands as a whole, a truth value and no junction.
	///
	/// ```swift
	/// do {
	/// 	return .bool(!(try equal(&runtime, arguments)))
	/// } catch {
	/// 	guard let each = try runtime.autothreaded(equalRoutine, arguments) else {
	/// 		throw Raise()
	/// 	}
	/// 	return .bool(!(try runtime.truth(of: runtime.heap.keep(each))))
	/// }
	/// ```
	///
	/// - Parameters:
	///   - function: The function to call for each value.
	///   - arguments: Its arguments, with the junction among them.
	///   - start: The first argument that is looked at; 1 keeps the
	///     invocant of a method as it is.
	/// - Returns: The junction of the results, not rooted; `nil`, with the
	///   failure still pending, when the last throw was not made because
	///   of a junction (``junctionIsPending``) or no junction is among the
	///   arguments.
	public mutating func autothreaded(_ function: NativeFunction, _ arguments: Arguments, from start: Int = 0) throws(Raise) -> Value? {
		guard junctionIsPending else {
			return nil
		}
		junctionIsPending = false
		return try threadNative(function, arguments, from: start)
	}

	/// Gives the type `Junction` a method of the name, which refuses a
	/// junction as its invocant: a call of the method on a junction is
	/// made on each of its values instead, and the junction of the
	/// answers is the answer. The type object `Junction` gets the answer
	/// of the method `Mu` has under the name.
	///
	/// A method library code adds to `Mu` is found for a junction too,
	/// and answers for it as for one value; this is what library code
	/// calls after it, for each such method whose answer is that of the
	/// values (`list`, `put`).
	///
	/// - Parameter name: The name of the method.
	public mutating func refuseJunctions(inMethodNamed name: String) {
		let symbol = symbols.intern(name)
		let refusal = addMethod(name, to: junctionSupport.type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			guard runtime.heap.isJunction(runtime.heap.decont(arguments[0])) else {
				return try runtime.invoke(runtime.types.findMethod(symbol, in: .mu), arguments)
			}
			throw runtime.junctionRefused(arguments[0])
		}
		junctionSupport.refusals.append(refusal.raw)
	}

	// MARK: Which junction

	// Whether what is pending is a failure a call can be made over for:
	// an exception of the program's kind, and not the end of the memory
	// calls are made in.
	//
	// It changes nothing: it is `mutating` because it is asked for every
	// operator that meets a junction, and a getter that is not would be
	// handed a copy of the whole runtime where it is not inlined. For the
	// same reason only the kind of the failure is read here: comparing the
	// failure with nil copies its description. The class of the exception,
	// which `exhaustionIsPending` reads, comes last.
	var threadingApplies: Bool {
		mutating get {
			guard let code = pendingFault?.code, code != .stackExhausted,
				pendingCategory == ExceptionCategories.catch.rawValue
			else {
				return false
			}
			return !exiting && !returning && !resuming && !exhaustionIsPending
		}
	}

	// Whether a parameter does not take a junction as it is.
	func refusesJunction(_ parameter: UnsafePointer<ParameterBinding>) -> Bool {
		if parameter.pointee.sigil != ParameterInfo.Sigil.scalar.rawValue
			|| parameter.pointee.native != ParameterInfo.Native.none.rawValue
		{
			return true
		}
		return !takesJunction(TypeID(raw: parameter.pointee.type))
	}

	// Whether `code` does not take a junction as its positional argument
	// `index`. One that goes to a parameter that collects arguments is
	// taken.
	func refusesJunction(_ code: ObjRef, positional index: Int) -> Bool {
		let info = heap.codePayload(code)
		guard index < Int(info.pointee.positionalCount) else {
			return false
		}
		// The positional parameters are the first ones of the signature.
		return refusesJunction(UnsafePointer(info.pointee.bindings) + index)
	}

	// Whether `code` does not take a junction as the argument passed
	// under the name `name`.
	func refusesJunction(_ code: ObjRef, named name: UInt32) -> Bool {
		let info = heap.codePayload(code)
		let table = UnsafePointer(info.pointee.bindings)
		var slot = 0
		while slot < Int(info.pointee.slotCount) {
			if table[slot].kind == ParameterInfo.Kind.named.rawValue {
				let own = info.pointee.bindingNames + Int(table[slot].nameStart)
				var candidate = 0
				while candidate < Int(table[slot].nameCount) {
					if own[candidate] == name {
						return refusesJunction(table + slot)
					}
					candidate += 1
				}
			}
			slot += 1
		}
		return false
	}

	// The argument a failed call is made over for: the index of a
	// positional one, or -(index + 1) of a named one; nil when no junction
	// among the arguments is to blame. `code` is what was called, when
	// that is one piece of code: its parameters say which junctions it
	// takes. Without it (a dispatcher, a native function) every junction
	// counts. Positional arguments in front of `start` are not looked at.
	func junctionToThread(in arguments: CallArguments, from start: Int, refusedBy code: ObjRef?) -> Int? {
		var later: Int? = nil
		var index = start
		while index < arguments.positionalCount {
			let value = heap.decont(arguments.positional[index])
			var refused = heap.isJunction(value)
			if refused, let code {
				refused = refusesJunction(code, positional: index)
			}
			if refused {
				let kind = heap.field(value.ref, JunctionLayout.kind).intValue
				if kind == JunctionKind.all.rawValue || kind == JunctionKind.none.rawValue {
					return index
				}
				if later == nil {
					later = index
				}
			}
			index += 1
		}
		if let later {
			return later
		}
		guard let names = arguments.names, let named = arguments.named else {
			return nil
		}
		index = 0
		while index < arguments.namedCount {
			var refused = heap.isJunction(heap.decont(named[index]))
			if refused, let code {
				refused = refusesJunction(code, named: names[index])
			}
			if refused {
				return -index - 1
			}
			index += 1
		}
		return nil
	}

	// MARK: Calls of code

	// The state of a driver. `callee`, `junction` and `record` lie in
	// rooted memory.
	mutating func makeThreadState(callee: Value, junction: Value, record: Value, position: Int) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let state = heap.allocate(type: .storage, fieldCount: ThreadLayout.fieldCount)
		heap.protect(.object(state))
		let content = heap.decont(junction)
		heap.setField(state, ThreadLayout.callee, callee)
		heap.setField(state, ThreadLayout.record, record)
		heap.setField(state, ThreadLayout.values, heap.field(content.ref, JunctionLayout.values))
		heap.setField(state, ThreadLayout.kind, heap.field(content.ref, JunctionLayout.kind))
		heap.setField(state, ThreadLayout.position, .int(Int64(position)))
		heap.setField(state, ThreadLayout.next, .int(0))
		let results = makeEmptyList(type: .list, capacity: heap.listCount(heap.field(content.ref, JunctionLayout.values).ref))
		heap.setField(state, ThreadLayout.results, results)
		return .object(state)
	}

	// Makes the frame of a driver where the frame of the call would have
	// been: its registers start at `base`, and its result goes where the
	// result of the call goes.
	mutating func enterDriver(
		_ task: UnsafeMutablePointer<VMTask>,
		_ driver: RootIndex?,
		_ state: Value,
		base: Int,
		resultSlot: Int,
		returnPC: UnsafePointer<UInt64>?
	) throws(Raise) -> UnsafePointer<UInt64> {
		guard let driver else {
			throw fail(.unsupported, "A call for each value of a junction before the runtime is ready for one")
		}
		let closure = heap.permanentRoot(driver)
		if base >= task.pointee.registerCapacity {
			throw stackExhausted()
		}
		// Nothing allocates between this and the frame, which makes the
		// register a root.
		task.pointee.registers[base] = state
		return try pushFrame(
			task,
			callee: closure.ref,
			entry: heap.payloadPointer(closure.ref),
			base: base,
			argumentCount: 1,
			resultSlot: resultSlot,
			returnPC: returnPC
		)
	}

	// A call that could not be made, for the failure that is pending: when
	// a junction among the arguments is to blame, the frame of the driver
	// that makes the call for each of its values is entered in place of
	// the frame of the call. Otherwise the failure is thrown on as it is.
	// `callee` is a closure, a code object or a dispatcher, rooted by the
	// caller, as the arguments are.
	@inline(never)
	mutating func enterThreaded(
		_ task: UnsafeMutablePointer<VMTask>,
		_ callee: Value,
		_ arguments: CallArguments,
		base: Int,
		resultSlot: Int,
		returnPC: UnsafePointer<UInt64>?
	) throws(Raise) -> UnsafePointer<UInt64> {
		guard threadingApplies, callee.isObject else {
			throw Raise()
		}
		var code: ObjRef? = nil
		if heap.isInvocable(callee) {
			code = heap.codeObject(of: callee.ref)
		} else if !heap.isDispatcher(callee) {
			throw Raise()
		}
		guard let position = junctionToThread(in: arguments, from: 0, refusedBy: code) else {
			throw Raise()
		}
		var junction = Value.absent
		if position >= 0 {
			junction = arguments.positional[position]
		} else if let named = arguments.named {
			junction = named[-position - 1]
		}
		clearPendingFailure()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let record = heap.keep(makeCallRecord(arguments, dispatcher: .absent))
		let state = heap.keep(makeThreadState(callee: callee, junction: junction, record: record, position: position))
		return try enterDriver(task, junctionSupport.routineDriver, state, base: base, resultSlot: resultSlot, returnPC: returnPC)
	}

	// A call of a method on a junction that has no such method: the frame
	// of the driver that calls the method on each value is entered.
	// `arguments` are those behind the invocant; they and the invocant
	// lie in rooted memory.
	@inline(never)
	mutating func enterMethodThreaded(
		_ task: UnsafeMutablePointer<VMTask>,
		_ name: Symbol,
		invocant: Value,
		_ arguments: CallArguments,
		base: Int,
		resultSlot: Int,
		returnPC: UnsafePointer<UInt64>?
	) throws(Raise) -> UnsafePointer<UInt64> {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let record = heap.keep(makeCallRecord(arguments, dispatcher: .absent))
		let state = heap.keep(makeThreadState(callee: .int(Int64(name.id)), junction: invocant, record: record, position: 0))
		return try enterDriver(task, junctionSupport.methodDriver, state, base: base, resultSlot: resultSlot, returnPC: returnPC)
	}

	// Whether a call of the method `entry` on `invocant` is a call on
	// each value of a junction: the junction has no method of the name,
	// or only the one that refuses. `mutating` although it changes
	// nothing: a method that only reads is handed a copy of the whole
	// runtime by every caller that is not inlined into.
	mutating func threadsOverInvocant(_ entry: MethodEntry, _ invocant: Value) -> Bool {
		guard heap.isJunction(invocant) else {
			return false
		}
		switch entry.kind {
		case .absent:
			return true
		case .native:
			return junctionSupport.refusals.contains(entry.native.raw)
		case .code:
			return false
		}
	}

	// MARK: Calls of native functions

	// Calls a native function again for the failure that is pending: once
	// for each value of the junction among its arguments that is to
	// blame, and for the junctions that are left the same way. Returns
	// the junction of the results, not rooted; nil, with the failure
	// still pending, when no argument is a junction. Arguments in front
	// of `start` are not looked at: the invocant of a method stays what
	// it is.
	//
	// The function is handed a row of its own, so that the arguments of
	// the caller stay as they are; the arguments passed by name go with
	// it.
	//
	// `keepingContainers` is for a subscript: the element of each key
	// goes into the junction as the container it is, so that an
	// assignment to the junction, or a method that creates the element,
	// reaches the elements.
	@inline(never)
	mutating func threadNative(
		_ function: NativeFunction,
		_ arguments: Arguments,
		from start: Int,
		keepingContainers: Bool = false
	) throws(Raise) -> Value? {
		guard threadingApplies else {
			return nil
		}
		let call = CallArguments(
			positional: UnsafePointer(arguments.base),
			positionalCount: arguments.count,
			names: nil,
			named: nil,
			namedCount: 0
		)
		guard let position = junctionToThread(in: call, from: start, refusedBy: nil),
			let junction = CoreJunctions.parts(self, heap.decont(arguments[position]))
		else {
			return nil
		}
		clearPendingFailure()
		// A junction among the values of a junction is threaded by this
		// function calling itself: one level of the native stack each.
		try requireNativeStack()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// Roots protected in a row are adjacent.
		let first = heap.protect(arguments[0])
		var index = 1
		while index < arguments.count {
			heap.protect(arguments[index])
			index += 1
		}
		let row = heap.scopedRootPointer(first)
		let values = heap.keep(.object(junction.values))
		let total = heap.listCount(junction.values)
		let results = heap.keep(makeEmptyList(type: .list, capacity: total))
		let outer = nativeNamed
		defer { nativeNamed = outer }
		if nativeNamed.owner == UnsafePointer(arguments.base) {
			nativeNamed.owner = UnsafePointer(row)
		}
		let block = Arguments(base: row, count: arguments.count)
		index = 0
		while index < total {
			row[position] = heap.listSlot(values.ref, Int64(index))
			let result: Value
			do {
				result = try function(&self, block)
			} catch {
				guard junctionIsPending else {
					throw Raise()
				}
				junctionIsPending = false
				guard let threaded = try threadNative(function, block, from: start, keepingContainers: keepingContainers) else {
					throw Raise()
				}
				result = threaded
			}
			// The list has room for it, so nothing allocates before the
			// result is reachable.
			listPush(results, keepingContainers ? result : heap.decont(result))
			index += 1
		}
		return makeJunction(junction.kind, of: results)
	}

	/// The name of the routine that makes the list a `for` loop walks out
	/// of the one it was given, for a block whose one parameter does not
	/// take a junction: one argument, what the loop walks; every element
	/// that is a junction gives its values in its place, a junction among
	/// them its own. Anything that is no list with a junction in it is
	/// given back as it came. No program can write the name; the compiler
	/// looks the routine up to emit its call.
	public static let junctionTurnsRoutineName = "junction turns"

	// Appends an element to the turns of a loop: a junction gives its
	// values, each looked at the same way; anything else goes in as it is.
	// The element is reachable from rooted memory, as the list is.
	//
	// Junctions nest without a bound, one level of the native stack each:
	// a nesting the stack has no room for is the error of calls nested
	// too deep.
	mutating func appendJunctionValues(_ element: Value, to turns: Value) throws(Raise) {
		guard let parts = CoreJunctions.parts(self, heap.decont(element)) else {
			listPush(turns, element)
			return
		}
		try requireNativeStack()
		let count = heap.listCount(parts.values)
		var index = 0
		while index < count {
			try appendJunctionValues(heap.listSlot(parts.values, Int64(index)), to: turns)
			index += 1
		}
	}

	// Whether every value of a junction is a container, or a junction of
	// containers: what a subscript with a junction of keys gives.
	//
	// The junctions still to look at are kept in a list of their own, not
	// on the native stack: the question is asked where nothing can fail,
	// and junctions nest without a bound. Nothing is allocated on the
	// heap meanwhile, so the references stay good.
	func holdsOnlyContainers(_ junction: ObjRef) -> Bool {
		var waiting: [ObjRef] = [junction]
		while let next = waiting.popLast() {
			let values = heap.field(next, JunctionLayout.values)
			guard values.isObject else {
				return false
			}
			let count = heap.listCount(values.ref)
			if count == 0 {
				return false
			}
			var index = 0
			while index < count {
				let slot = heap.listSlot(values.ref, Int64(index))
				if !slot.isContainer {
					guard heap.isJunction(slot) else {
						return false
					}
					waiting.append(slot.ref)
				}
				index += 1
			}
		}
		return true
	}

	// Assigns a value to every container a junction holds. The junction
	// is one `holdsOnlyContainers` accepts; it and the value are
	// protected here.
	@inline(never)
	mutating func assignToEach(of junction: Value, _ value: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(junction)
		heap.protect(value)
		let values = heap.keep(heap.field(junction.ref, JunctionLayout.values))
		var index = 0
		while index < heap.listCount(values.ref) {
			try assign(value, to: heap.listSlot(values.ref, Int64(index)))
			index += 1
		}
	}

	// `left ~ right` for two junctions, which is not the operator carried
	// out for each value of one and then of the other: the result always
	// lists the values of the left side first. Two junctions of the same
	// kind give one junction of that kind of every pair joined (two `one`
	// excepted). Otherwise the result is a junction over the values of
	// the left side, each joined to a junction over the values of the
	// right side; the outer one has the kind of the left side and the
	// inner ones that of the right, unless the right side is an `all` or
	// a `none` and the left an `any` or a `one`, where the kinds change
	// places. Nil when one of the operands is no junction. Both lie in
	// rooted memory; the result is not rooted.
	@inline(never)
	mutating func concatJunctions(_ left: Value, _ right: Value) throws(Raise) -> Value? {
		guard let first = CoreJunctions.parts(self, heap.decont(left)), let second = CoreJunctions.parts(self, heap.decont(right)) else {
			return nil
		}
		clearPendingFailure()
		junctionIsPending = false
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let leftValues = heap.keep(.object(first.values))
		let rightValues = heap.keep(.object(second.values))
		// The row the operator is handed for each pair.
		// Roots protected in a row are adjacent.
		let firstOperand = heap.protect(.absent)
		heap.protect(.absent)
		let row = heap.scopedRootPointer(firstOperand)
		let block = Arguments(base: row, count: 2)
		let isFlat = first.kind == second.kind && first.kind != .one
		let swaps = (second.kind == .all || second.kind == .none) && (first.kind == .any || first.kind == .one)
		let outerKind = swaps ? second.kind : first.kind
		let innerKind = swaps ? first.kind : second.kind
		let leftCount = heap.listCount(leftValues.ref)
		let rightCount = heap.listCount(rightValues.ref)
		let outer = heap.keep(makeEmptyList(type: .list, capacity: isFlat ? leftCount * rightCount : leftCount))
		var index = 0
		while index < leftCount {
			let inner = isFlat ? outer : heap.keep(makeEmptyList(type: .list, capacity: rightCount))
			var other = 0
			while other < rightCount {
				row[0] = heap.listSlot(leftValues.ref, Int64(index))
				row[1] = heap.listSlot(rightValues.ref, Int64(other))
				let joined: Value
				do {
					joined = try CoreOperators.infixConcat(&self, block)
				} catch {
					// A value that is a junction itself.
					guard junctionIsPending else {
						throw Raise()
					}
					junctionIsPending = false
					guard let threaded = try threadNative(CoreOperators.infixConcat, block, from: 0) else {
						throw Raise()
					}
					joined = threaded
				}
				// The list has room for it.
				listPush(inner, heap.decont(joined))
				other += 1
			}
			if !isFlat {
				let made = makeJunction(innerKind, of: inner)
				listPush(outer, made)
			}
			index += 1
		}
		return makeJunction(isFlat ? first.kind : outerKind, of: outer)
	}

	// `callNative(_:with:)` for a call the loop cannot carry out anew
	// itself (`callWith`): a junction the function refuses is taken apart
	// here. `ofMethod` says that the first argument is the invocant.
	mutating func callNativeThreading(_ native: NativeID, with arguments: CallArguments, ofMethod: Bool) throws(Raise) -> Value {
		do {
			return try callNative(native, with: arguments)
		} catch {
			guard junctionIsPending else {
				throw Raise()
			}
			junctionIsPending = false
			// The named arguments are in place again for the calls that
			// follow, as they were for the first.
			let outer = nativeNamed
			defer { nativeNamed = outer }
			var own = NativeNamedArguments()
			if arguments.namedCount > 0 {
				own.owner = arguments.positional
				own.names = arguments.names
				own.values = arguments.named
				own.count = arguments.namedCount
			}
			nativeNamed = own
			let block = Arguments(base: UnsafeMutablePointer(mutating: arguments.positional), count: arguments.positionalCount)
			guard let result = try threadNative(natives.function(native), block, from: ofMethod ? 1 : 0) else {
				throw Raise()
			}
			return result
		}
	}

	// The native function that does what an instruction with operands
	// does, for the instructions that compute with their operands in the
	// loop.
	func operatorFunction(_ opcode: Opcode) -> NativeFunction? {
		switch opcode {
		case .add, .addImm:
			return CoreOperators.infixPlus
		case .sub:
			return CoreOperators.infixMinus
		case .mul, .mulImm:
			return CoreOperators.infixTimes
		case .mod, .modImm:
			return CoreOperators.infixModulo
		case .neg:
			return CoreOperators.prefixMinus
		case .concat:
			return CoreOperators.infixConcat
		case .numEq, .numNe, .jumpIfEq, .jumpIfNe:
			return CoreOperators.infixEqual
		case .numLt, .jumpIfLt, .jumpIfNotLt:
			return CoreOperators.infixLess
		case .numLe, .jumpIfLe, .jumpIfNotLe:
			return CoreOperators.infixLessOrEqual
		case .numGt, .jumpIfGt, .jumpIfNotGt:
			return CoreOperators.infixGreater
		case .numGe, .jumpIfGe, .jumpIfNotGe:
			return CoreOperators.infixGreaterOrEqual
		case .atPos:
			return CoreAutothreading.atPos
		default:
			return nil
		}
	}

	// MARK: The instruction that failed

	// The instruction in front of `pc`, in the topmost frame of `task`,
	// has thrown because of a junction (`junctionIsPending`). When it is
	// one that can be carried out for each value of the junction, that is
	// done, and the result is where the loop goes on: behind the
	// instruction, with the junction of the results in its register, or
	// in the frame of a driver. Nil, with the failure pending as an
	// ordinary one, when the instruction is no such, or no junction is
	// among its operands.
	//
	// A comparison gives a junction of truth values. One fused with a
	// jump needs a truth value, so there the junction is asked for its
	// own; and `!=` is the negation of `==` as a whole.
	@inline(never)
	mutating func deliverAutothreaded(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>) -> UnsafePointer<UInt64>? {
		guard task.pointee.frameCount > 0, threadingApplies else {
			return nil
		}
		do {
			return try carryOutThreaded(task, pc)
		} catch {
			// What is pending now is the failure of one of the calls.
			junctionIsPending = false
			return nil
		}
	}

	mutating func carryOutThreaded(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>) throws(Raise) -> UnsafePointer<UInt64>? {
		let word = (pc - 1).pointee
		let top = task.pointee.frameCount - 1
		let frame = task.pointee.frames[top]
		let regs = task.pointee.registers + Int(frame.base)
		let a = Instruction.a(word)
		let opcode = Instruction.opcode(word)
		switch opcode {
		case .callNative:
			let function = natives.functions[Instruction.c(word)]
			let number = UInt32(Instruction.c(word))
			if Instruction.b(word) == 2, let concat = findRoutine("infix:<~>"), concat.raw == number,
				let joined = try concatJunctions(regs[a], regs[a + 1])
			{
				regs[a] = joined
				return pc
			}
			// The element under each key of a junction of keys is kept as
			// the container it is.
			let isSubscript = number == intrinsics.atKey.raw || givesElements(NativeID(raw: number))
			guard
				let result = try threadNative(
					function, Arguments(base: regs + a, count: Instruction.b(word)), from: 0, keepingContainers: isSubscript)
			else {
				return nil
			}
			regs[a] = result
			return pc

		case .callMethod:
			// The instruction has put the invocant in place without its
			// container.
			let invocant = regs[a]
			let count = Instruction.b(word)
			let name = Symbol(id: UInt32(truncatingIfNeeded: frame.constants[Instruction.c(word)].rawPayload))
			let type = heap.typeID(of: invocant)
			guard type.raw != 0 else {
				return nil
			}
			let entry = types.findMethod(name, in: type)
			if threadsOverInvocant(entry, invocant) {
				clearPendingFailure()
				let base = Int(frame.base) + a
				let rest = CallArguments(
					positional: UnsafePointer(regs + a + 1),
					positionalCount: count - 1,
					names: nil,
					named: nil,
					namedCount: 0
				)
				return try enterMethodThreaded(task, name, invocant: invocant, rest, base: base, resultSlot: base, returnPC: pc)
			}
			guard entry.kind == .native else {
				return nil
			}
			guard let result = try threadNative(natives.function(entry.native), Arguments(base: regs + a, count: count), from: 1) else {
				return nil
			}
			regs[a] = result
			return pc

		case .item:
			guard Instruction.c(word) == ItemMode.refusingJunctions else {
				return nil
			}
			return try restartThreaded(task)

		default:
			break
		}

		guard let function = operatorFunction(opcode) else {
			return nil
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// The operands, in a row that is rooted.
		var count = 2
		var start = 0
		let first: ScopedRoot
		switch opcode {
		case .neg:
			first = heap.protect(regs[Instruction.b(word)])
			count = 1
		case .addImm, .mulImm, .modImm:
			first = heap.protect(regs[Instruction.b(word)])
			heap.protect(.int(Int64(Instruction.signedC(word))))
		case .add, .sub, .mul, .mod, .concat, .numEq, .numNe, .numLt, .numLe, .numGt, .numGe:
			first = heap.protect(regs[Instruction.b(word)])
			heap.protect(regs[Instruction.c(word)])
		case .atPos:
			// Only the index: a junction that is indexed is one value.
			first = heap.protect(regs[Instruction.b(word)])
			heap.protect(regs[Instruction.c(word)])
			start = 1
		default:
			// A comparison fused with a jump.
			first = heap.protect(regs[a])
			heap.protect(regs[Instruction.b(word)])
		}
		let operands = heap.scopedRootPointer(first)
		if opcode == .concat, let joined = try concatJunctions(operands[0], operands[1]) {
			regs[a] = joined
			return pc
		}
		guard
			let threaded = try threadNative(
				function, Arguments(base: operands, count: count), from: start, keepingContainers: opcode == .atPos)
		else {
			return nil
		}
		let result = heap.keep(threaded)
		switch opcode {
		case .numNe:
			regs[a] = .bool(!(try CoreOperators.truth(&self, result)))
			return pc
		case .jumpIfEq, .jumpIfLt, .jumpIfLe, .jumpIfGt, .jumpIfGe:
			return try CoreOperators.truth(&self, result) ? pc + Instruction.signedC(word) : pc
		case .jumpIfNe, .jumpIfNotLt, .jumpIfNotLe, .jumpIfNotGt, .jumpIfNotGe:
			return try CoreOperators.truth(&self, result) ? pc : pc + Instruction.signedC(word)
		default:
			regs[a] = result
			return pc
		}
	}

	// The topmost frame is that of a routine whose start has found a
	// junction in a parameter that takes one value. The routine was
	// entered without a look at its arguments, which still lie in its
	// first registers, and has run nothing but the code that puts
	// parameters in place. The frame is dropped as it is, and the frame of
	// the driver that makes the call for each value takes its place.
	mutating func restartThreaded(_ task: UnsafeMutablePointer<VMTask>) throws(Raise) -> UnsafePointer<UInt64>? {
		let top = task.pointee.frameCount - 1
		let frame = task.pointee.frames[top]
		let code = heap.codeObject(of: frame.callee)
		let info = heap.codePayload(code)
		let flags = SignatureFlags(rawValue: info.pointee.signatureFlags)
		// A frame the general binding has filled holds what the parameters
		// hold, not the arguments; and that binding lets no junction in
		// where one is refused.
		guard !flags.contains(.binds) || flags.contains(.quick) else {
			return nil
		}
		let base = Int(frame.base)
		let registers = task.pointee.registers
		// A parameter left out, to be given its default value, holds
		// nothing: the call did not pass it.
		var count = Int(info.pointee.positionalCount)
		while count > 0 && registers[base + count - 1].isAbsent {
			count -= 1
		}
		let arguments = CallArguments(
			positional: UnsafePointer(registers + base),
			positionalCount: count,
			names: nil,
			named: nil,
			namedCount: 0
		)
		guard let position = junctionToThread(in: arguments, from: 0, refusedBy: code), position >= 0 else {
			return nil
		}
		clearPendingFailure()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let record = heap.keep(makeCallRecord(arguments, dispatcher: .absent))
		let state = heap.keep(
			makeThreadState(callee: .object(frame.callee), junction: arguments.positional[position], record: record, position: position))
		task.pointee.frameCount = top
		do {
			return try enterDriver(
				task, junctionSupport.routineDriver, state, base: base, resultSlot: Int(frame.resultSlot), returnPC: frame.returnPC)
		} catch {
			// The frame is still what the failure is thrown in.
			task.pointee.frameCount = top + 1
			throw Raise()
		}
	}

	// MARK: Setup

	/// Installs what makes a call over for each value of a junction: the
	/// native functions of the drivers and the drivers themselves. Called
	/// once, when the runtime is created, after everything code needs to
	/// be assembled is in place.
	mutating func installCoreAutothreading() {
		var intrinsics = CoreAutothreading.Intrinsics()
		intrinsics.next = natives.register(name: "thread-next", CoreAutothreading.next)
		intrinsics.record = natives.register(name: "thread-record", CoreAutothreading.record)
		intrinsics.current = natives.register(name: "thread-current", CoreAutothreading.current)
		intrinsics.collect = natives.register(name: "thread-collect", CoreAutothreading.collect)
		intrinsics.finish = natives.register(name: "thread-finish", CoreAutothreading.finish)
		junctionSupport.routineDriver = makeThreadDriver(intrinsics, ofMethod: false)
		junctionSupport.methodDriver = makeThreadDriver(intrinsics, ofMethod: true)
		// The code that calls `CALL-ME` is assembled the same way, and
		// registers nothing either.
		classSupport.callMe = symbols.intern("CALL-ME")
		classSupport.callMeDriver = makeCallMeDriver()
		// A type every value converts through gives a junction a method
		// that would answer for it as for one value; the junction's own
		// refuses instead.
		junctionSupport.refusals.append(junctionSupport.refusal.raw)
		let numeric = addMethod("Numeric", to: junctionSupport.type, CoreJunctions.refuse)
		junctionSupport.refusals.append(numeric.raw)
		addMethod("THREAD", to: junctionSupport.type, CoreAutothreading.thread)
	}

	mutating func makeThreadDriver(_ intrinsics: CoreAutothreading.Intrinsics, ofMethod: Bool) -> RootIndex {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let code: ObjRef
		do {
			code = try CoreAutothreading.assembleDriver(intrinsics, ofMethod: ofMethod).finish(&self)
		} catch {
			fatalError("RakuKit: the code that calls for each value of a junction cannot be assembled: \(error)")
		}
		heap.protect(.object(code))
		let closure = makeClosure(of: code)
		return heap.addPermanentRoot(closure)
	}

	mutating func makeCallMeDriver() -> RootIndex {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let code: ObjRef
		do {
			code = try CoreAutothreading.assembleCallMe(classSupport.callMe).finish(&self)
		} catch {
			fatalError("RakuKit: the code that calls `CALL-ME` cannot be assembled: \(error)")
		}
		heap.protect(.object(code))
		let closure = makeClosure(of: code)
		return heap.addPermanentRoot(closure)
	}
}
