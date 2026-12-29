// Binding: what a call does when it is more than "a frame for exactly these
// positional arguments", and the control instructions that go with it.
//
// A call takes one of two ways. The short way is in the loop: a closure or a
// code object whose signature is a row of positionals, called with exactly
// that many. Everything else comes here:
//
// - a dispatcher, which first chooses a candidate, or runs its `proto`;
// - code whose signature has to be bound (`bindsSignature`): parameters that
//   are optional, named, typed, or collect the rest;
// - a call that passes arguments by name or flattens some (`callWith`);
// - a call of plain code with the wrong number of arguments, and of code
//   with optional parameters at its end.
//
// The arguments of a call are described by `CallArguments`: a row of
// positional values and a row of named ones with their names, wherever in
// rooted memory they lie. For an ordinary call that is the registers of the
// caller; for a call with flattened arguments and for the `{*}` of a `proto`
// it is the storage of lists made for the purpose.
//
// Binding writes one value per parameter, in the order of the signature,
// into a row of scoped roots, and only when the whole signature is bound
// copies the row into the registers the new frame starts with: parameter
// `i` is register `i`. The arguments are therefore never overwritten while
// they are still being read, and a call that fails has changed nothing.
//
// What binding decides: which argument belongs to which parameter, whether
// the numbers fit, whether every argument has the type its parameter asks
// for, what a parameter gets that was left out, and what the collecting
// parameters hold. What it leaves to the code of the callee, which the
// compiler emits at its start: taking a scalar argument as an item, the
// container of an `is copy` parameter, and the default values, which are
// expressions of the callee. A parameter with a default value that was left
// out is absent in its register, and the code tests for that
// (`jumpIfPresent`). A signature written behind a parameter is left to the
// code as well: it takes the bound argument apart with the binding of
// `Signatures.swift`, which is this one applied to the arguments a value
// stands for, in the running frame.

/// The arguments of one call, wherever they lie. The memory is rooted by
/// whoever describes the call.
struct CallArguments {
	// The positional arguments, as they were passed: containers included.
	var positional: UnsafePointer<Value>
	var positionalCount: Int
	// The symbol of the name of each named argument; nil when there are
	// none.
	var names: UnsafePointer<UInt32>?
	// The named arguments, as they were passed.
	var named: UnsafePointer<Value>?
	var namedCount: Int
}

/// Field indices of the record of a call's arguments: what the hidden
/// parameter of a `proto` with a body holds, and what `{*}` dispatches on.
/// A cell of the runtime's own; no program sees one.
enum CallRecordLayout {
	// A list of the positional arguments, as passed.
	static let positional = 0
	// A list of the named arguments, as passed.
	static let named = 1
	// A cell of bytes: the symbol of each named argument's name, 32 bits
	// each.
	static let names = 2
	// The dispatcher the `proto` was run by; absent when the `proto` was
	// called by other means, which leaves `{*}` nothing to dispatch to.
	static let dispatcher = 3
	// In the record a constrained `multi` candidate holds: a cell of bytes,
	// the rest of the plan of the call behind that candidate (see
	// `Runtime.candidatesBehind`). Absent in the record of a `proto`, whose
	// `{*}` chooses among all the candidates.
	static let remaining = 4
	// The routine the frame that holds the record is a call of, when the
	// call has somewhere to go on to: a candidate a dispatcher chose, a
	// method, a routine entered by a call that went on from another.
	// Absent in the record of a `proto`, and in that of code called by
	// itself: such a frame is no place to go on from.
	static let callee = 5
	// The wrappers of the routine as they were when the call started, a
	// list, and how many of them the call still has in front of the
	// routine itself; -1 when the routine has been reached. Absent for a
	// routine nobody wrapped.
	static let wrappers = 6
	static let wrapNext = 7
	// Where in the order of the invocant's classes the search for the
	// next method goes on: an index, -1 when there is none left, absent
	// while nobody has asked (the place is then found by the routine).
	static let methodNext = 8
	// The record of the call this one is a step of, when it is one: what
	// is left there is what follows when nothing is left here.
	static let outer = 9

	static let fieldCount = 10
}

/// Field indices of the failure of a type check, after the fields of every
/// exception.
enum TypeCheckLayout {
	// The type object of the type that was asked for; absent when the
	// check was not one of a type.
	static let expected = ExceptionLayout.fieldCount
	// What was passed.
	static let got = ExceptionLayout.fieldCount + 1

	static let fieldCount = ExceptionLayout.fieldCount + 2
}

// What a parameter has against an argument: the answer of the one rule the
// binding of a call and the choice among `multi` candidates share
// (`Runtime.scalarRefusal`, `Runtime.sigilRefusal`).
enum ArgumentRefusal {
	// Nothing: the parameter takes the argument.
	case none
	// The argument is not of the type, or not what the sigil asks for.
	case type
	// Of the type, but an instance where a type object is asked for, or
	// the other way round.
	case concreteness
	// An array or a hash that is not held to the type of the parameter.
	case elements
	// Code that does not say it returns the type of the parameter.
	case returns
	// Code that does not take what the signature behind the parameter
	// takes.
	case signature
}

extension ExceptionName {
	/// `X::ControlFlow::Return`.
	public static let controlFlowReturn = ExceptionName("X::ControlFlow::Return")
	/// `X::NoDispatcher`.
	public static let noDispatcher = ExceptionName("X::NoDispatcher")
}

/// The native functions compiled code calls around calls and returns.
///
/// **Named arguments and native functions.** A native function is handed
/// its positional arguments: the registers of the call. A call of a
/// built-in routine or method that passes an argument by name or flattens
/// one goes through `callWith`, which keeps the named arguments in the
/// runtime while the function runs; the function asks for the ones it
/// knows (see ``Arguments``) and ignores the rest. Still refused by the
/// compiler with `X::NYI`: such arguments to a method whose name is
/// computed when the call runs, and to `next`, `last`, `redo` and `die`.
enum CoreControl {
	// The class name of the failure a `return` travels as while it crosses
	// native code on its way to its routine. No type has it.
	static let returnTypeName = "RakuKit::Return"

	// The methods `expected` and `got` of the failure of a type check: the
	// fields `raiseTypeCheck` filled, `Nil` in an exception made without
	// them.
	static func typeCheckField(_ runtime: inout Runtime, _ arguments: Arguments, _ field: Int) -> Value {
		let invocant = arguments[0]
		guard invocant.isObject, Int(runtime.heap.header(of: invocant.ref).fieldCount) >= TypeCheckLayout.fieldCount else {
			return runtime.nilValue
		}
		let value = runtime.heap.field(invocant.ref, field)
		return value.isAbsent ? runtime.nilValue : value
	}

	static func typeCheckExpected(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		typeCheckField(&runtime, arguments, TypeCheckLayout.expected)
	}

	static func typeCheckGot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		typeCheckField(&runtime, arguments, TypeCheckLayout.got)
	}

	// Gives a dispatcher its `proto`. Two arguments: the dispatcher and the
	// closure of the `proto`. Returns the dispatcher.
	static func setProto(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "set-proto", &runtime)
		let dispatcher = runtime.heap.decont(arguments[0])
		let proto = runtime.heap.decont(arguments[1])
		guard runtime.heap.isDispatcher(dispatcher), runtime.heap.isInvocable(proto) else {
			throw runtime.fail(.invalidOperand, "set-proto needs a dispatcher and a routine")
		}
		runtime.heap.setField(dispatcher.ref, DispatcherLayout.proto, proto)
		return dispatcher
	}

	// `{*}` where no dispatcher is at work. One argument: the name the
	// failure mentions.
	static func noDispatcher(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var name = "{*}"
		if arguments.count > 0, runtime.heap.isStr(runtime.heap.decont(arguments[0])) {
			name = runtime.heap.string(of: runtime.heap.decont(arguments[0]))
		}
		throw runtime.noDispatcher(name)
	}

	// `return` written where no routine is around it.
	static func returnOutside(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.raise(.controlFlowReturn, "Attempt to return outside of any Routine")
	}

	// The failure of a turn of a loop whose block takes a number of
	// elements the loop cannot give it. Three arguments: the fewest and
	// the most the block takes, and the number there is.
	static func wrongElementCount(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "wrong-element-count", &runtime)
		guard arguments[0].isInt, arguments[1].isInt, arguments[2].isInt else {
			throw runtime.fail(.invalidOperand, "wrong-element-count needs three numbers")
		}
		throw runtime.wrongPositionalCount(
			Int(arguments[2].intValue),
			fewest: Int(arguments[0].intValue),
			most: Int(arguments[1].intValue),
			takesRest: false
		)
	}

	// What the parameter of a loop's block that collects arguments holds
	// in one turn. The first argument is the raw value of
	// `ParameterInfo.Slurp`; the second, when there is one, the element of
	// the turn, as its slot holds it.
	static func loopSlurpy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 1, arguments[0].isInt else {
			throw runtime.fail(.invalidOperand, "loop-slurpy needs the way the parameter collects")
		}
		let how = UInt8(truncatingIfNeeded: arguments[0].intValue)
		return try runtime.collectLoopElement(arguments.count > 1 ? arguments[1] : .absent, how: how)
	}

	// The type check of a parameter that is bound by compiled code, not by
	// a call: the parameter of a block that a loop runs in its own frame.
	// Three arguments: the value, the type object of the parameter's type,
	// the name of the parameter. Returns the value.
	//
	// A fourth argument, `True`, makes it the check of a binding that is
	// not to a parameter: a name without a sigil declared with a type
	// (`my Int \x = …`), whose failure names no parameter.
	//
	// With a whole number for the second argument the check is made by a
	// signature compiled code carries as a constant, by the rules of a
	// call. A number that is not negative is the index of a parameter: the
	// first argument is the value, the third the code that carries the
	// signature, and the value is checked against that one parameter the
	// way a call checks an argument (`Runtime.checkArgument`). Returns the
	// value. A negative number binds a whole signature; see `bindInPlace`.
	static func checkParameterType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count >= 2 && arguments[1].isInt {
			let mode = arguments[1].intValue
			if mode < 0 {
				return try bindInPlace(&runtime, arguments, count: Int(-mode - 1))
			}
			// The generator alone writes this call, once per turn of a
			// loop: what the third argument is, is not asked again here.
			guard arguments.count == 3, arguments[2].isObject else {
				throw runtime.fail(.invalidOperand, "check-parameter-type needs the code that carries a signature")
			}
			let code = runtime.heap.codeObject(of: arguments[2].ref)
			let info = runtime.heap.codePayload(code)
			let slot = Int(mode)
			guard slot < Int(info.pointee.slotCount) else {
				throw runtime.fail(.invalidOperand, "check-parameter-type needs the index of a parameter")
			}
			let binding = UnsafePointer(info.pointee.bindings) + slot
			// The common case of a loop, without a call: a parameter of
			// one value that asks for a type and nothing about being
			// defined, and a value of exactly that type. Everything
			// else goes the way of a call, which gives the same answer
			// for this case.
			if binding.pointee.sigil == ParameterInfo.Sigil.scalar.rawValue,
				binding.pointee.native == ParameterInfo.Native.none.rawValue,
				binding.pointee.flags & ParameterBinding.definedness == 0,
				runtime.heap.typeID(of: runtime.heap.decont(arguments[0])).raw == binding.pointee.type
			{
				return arguments[0]
			}
			try runtime.checkArgument(arguments[0], binding, code, slot)
			return arguments[0]
		}
		if arguments.count != 4 {
			try CoreOperators.expect(3, arguments, "check-parameter-type", &runtime)
		}
		let value = runtime.heap.decont(arguments[0])
		let expected = runtime.heap.typeID(of: arguments[1])
		let actual = runtime.heap.typeID(of: value)
		// The type tables are asked first, as `typeConforms` asks them: they
		// are reached through one pointer, while a call of a method that
		// borrows the whole runtime may be handed a copy of it, and this
		// runs for every turn of a loop.
		if actual == .null || !(runtime.types.isSubtype(actual, of: expected) || runtime.typeConforms(actual, to: expected)) {
			// A subset asks its condition, once, and a type that narrows
			// or coerces takes what it would take without converting it.
			// Only a value the type tables have refused comes here; it
			// lies in the register of the call while a condition runs.
			if actual != .null, runtime.types.isSubset(expected) || runtime.isCoercionType(expected),
				try runtime.belongs(arguments[0], to: expected)
			{
				return arguments[0]
			}
			if arguments.count == 4 && arguments[3].isBool && arguments[3].boolValue {
				throw runtime.plainBindingTypeFailure(expected: expected, value)
			}
			let name = runtime.heap.isStr(arguments[2]) ? runtime.heap.string(of: arguments[2]) : ""
			throw runtime.bindingTypeFailure(name, expected: runtime.types.name(of: expected), type: expected, value)
		}
		return arguments[0]
	}

	// `&return` called as a value: the nearest routine on the stack of
	// calls returns what the call was given, nothing as `Nil`, several
	// values as a list. See `Runtime.controlRoutineValue`.
	static func returnAsValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let depth = runtime.nearestRoutineFrame(calledAs: Runtime.returnValueRoutineName)
		guard depth >= 0 else {
			throw runtime.raise(.controlFlowReturn, "Attempt to return outside of any Routine")
		}
		if arguments.count == 0 {
			throw runtime.returnToFrame(depth, runtime.nilValue)
		}
		if arguments.count == 1 {
			// A routine hands out a value, not the variable it was in.
			throw runtime.returnToFrame(depth, runtime.heap.decont(arguments[0]))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: arguments.count))
		var index = 0
		while index < arguments.count {
			runtime.listPush(list, arguments[index])
			index += 1
		}
		throw runtime.returnToFrame(depth, list)
	}

	// `&fail` called as a value: the nearest routine on the stack of calls
	// returns a `Failure` made of what the call was given, as `fail`
	// written in that routine would; a `Failure` given is the one
	// returned, armed again. Where no routine is running the failure is
	// thrown. See `Runtime.controlRoutineValue`.
	static func failAsValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var failure = Value.absent
		if arguments.count == 1 {
			let given = runtime.heap.decont(arguments[0])
			if runtime.isFailure(given) {
				runtime.setHandled(given, false)
				failure = given
			}
		}
		if failure.isAbsent {
			let exception = runtime.heap.keep(try runtime.failureException(arguments, from: 0, count: arguments.count))
			let trace = runtime.rawTrace(topLine: nil)
			failure = runtime.heap.keep(runtime.makeFailure(exception, rawTrace: trace))
		}
		let depth = runtime.nearestRoutineFrame(calledAs: Runtime.failValueRoutineName)
		guard depth >= 0 else {
			throw runtime.raise(failure: failure)
		}
		throw runtime.returnToFrame(depth, failure)
	}

	// Binds values to a signature in the running frame, as a call binds
	// its arguments, for a block that runs where it stands and takes more
	// than plain variables: the block of a loop, of a condition, of
	// `given`. The window of registers holds the code that carries the
	// signature, the number that says how many values there are (`-1`
	// minus that many), and the values, each as it is, as the positional
	// arguments of the call; registers behind them are not looked at.
	//
	// The window is at least as long as the signature has parameters: when
	// the whole signature is bound, register `i` holds what parameter `i`
	// holds at the start of a frame, and the code behind the call finishes
	// each parameter the way the start of a routine does. A failed binding
	// throws what a failed call throws and has written nothing.
	@inline(never)
	static func bindInPlace(_ runtime: inout Runtime, _ arguments: Arguments, count: Int) throws(Raise) -> Value {
		guard arguments.count >= count + 2, arguments[0].isObject, runtime.heap.isInvocable(arguments[0]) else {
			throw runtime.fail(.invalidOperand, "check-parameter-type needs the code that carries a signature and its values")
		}
		let code = runtime.heap.codeObject(of: arguments[0].ref)
		let slots = Int(runtime.heap.codePayload(code).pointee.slotCount)
		let call = CallArguments(
			positional: UnsafePointer(arguments.base + 2),
			positionalCount: count,
			names: nil,
			named: nil,
			namedCount: 0
		)
		guard slots > 0 else {
			try runtime.bindSignature(code, call, into: nil, dispatcher: .absent, chooser: .absent, previous: .absent)
			return runtime.nilValue
		}
		// One scoped root per parameter, in a row, as a call has them: the
		// registers, which hold the values being bound, are written only
		// when the whole signature is bound.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let first = runtime.heap.protect(.absent)
		var slot = 1
		while slot < slots {
			runtime.heap.protect(.absent)
			slot += 1
		}
		let bound = runtime.heap.scopedRootPointer(first)
		try runtime.bindSignature(code, call, into: bound, dispatcher: .absent, chooser: .absent, previous: .absent)
		slot = 1
		while slot < slots {
			arguments.base[slot] = bound[slot]
			slot += 1
		}
		// The first register of the window is where the result goes.
		return bound[0]
	}
}

extension Runtime {
	// MARK: Entering a frame

	// Makes a frame for `callee`, called with `arguments`, whose registers
	// start at slot `base`. The callee is a closure, a code object or a
	// dispatcher, rooted by the caller, as the arguments are. Returns the
	// first instruction of the new frame.
	//
	// This is the way every call takes that is not the short one, so it
	// takes exactly what such a call has to say; a call that goes on from
	// a record of an earlier one has `enterFrameContinuing`.
	@inline(never)
	mutating func enterFrameBinding(
		_ task: UnsafeMutablePointer<VMTask>,
		_ callee: Value,
		_ arguments: CallArguments,
		base: Int,
		resultSlot: Int,
		returnPC: UnsafePointer<UInt64>?
	) throws(Raise) -> UnsafePointer<UInt64> {
		do {
			return try enterFrameWith(
				task,
				callee,
				arguments,
				base: base,
				resultSlot: resultSlot,
				returnPC: returnPC,
				chosenBy: Value(tagWord: Value.absentTag, payload: 0),
				previous: Value(tagWord: Value.absentTag, payload: 0)
			)
		} catch {
			// The call cannot be made as it is. An object that is no
			// code is called through its method `CALL-ME`, when it has
			// one. With a junction among the arguments that the code
			// does not take, the call is made for each value of the
			// junction instead; nothing asks about either before a call
			// has failed.
			if callee.isObject && !heap.isInvocable(callee) && !heap.isDispatcher(callee) {
				return try enterCallMe(task, callee, arguments, base: base, resultSlot: resultSlot, returnPC: returnPC)
			}
			return try enterThreaded(task, callee, arguments, base: base, resultSlot: resultSlot, returnPC: returnPC)
		}
	}

	// A call of an object that is no code, for the failure that is
	// pending: when the object has a method `CALL-ME`, the frame of the
	// code that calls the method with the arguments of the call is
	// entered in place of the frame of the call. Otherwise the failure is
	// thrown on as it is. `callee` and the arguments are rooted by the
	// caller.
	@inline(never)
	mutating func enterCallMe(
		_ task: UnsafeMutablePointer<VMTask>,
		_ callee: Value,
		_ arguments: CallArguments,
		base: Int,
		resultSlot: Int,
		returnPC: UnsafePointer<UInt64>?
	) throws(Raise) -> UnsafePointer<UInt64> {
		guard threadingApplies, let driver = classSupport.callMeDriver else {
			throw Raise()
		}
		// `Nil` answers every method it does not have with itself; that is
		// no `CALL-ME`, and a call of `Nil` stays the failure it is.
		guard callee != nilValue, findMethod(classSupport.callMe, on: callee).kind != .absent else {
			throw Raise()
		}
		if base + 2 > task.pointee.registerCapacity {
			// The failure of the call stays the one that is told.
			throw Raise()
		}
		clearPendingFailure()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// The arguments may lie in the very registers the frame starts
		// with, so they are recorded before those are written.
		let record = heap.keep(makeCallRecord(arguments, dispatcher: .absent))
		let closure = heap.permanentRoot(driver)
		// Nothing allocates between this and the frame, which makes the
		// registers roots.
		task.pointee.registers[base] = callee
		task.pointee.registers[base + 1] = record
		return try pushFrame(
			task,
			callee: closure.ref,
			entry: heap.payloadPointer(closure.ref),
			base: base,
			argumentCount: 2,
			resultSlot: resultSlot,
			returnPC: returnPC
		)
	}

	// `enterFrameBinding` for a call a dispatcher has already had its say
	// about: `chosenBy` is the dispatcher that chose `callee`, and
	// `previous` the record of the candidate that declined the call and
	// handed it on; either can be absent.
	@inline(never)
	mutating func enterFrameContinuing(
		_ task: UnsafeMutablePointer<VMTask>,
		_ callee: Value,
		_ arguments: CallArguments,
		base: Int,
		resultSlot: Int,
		returnPC: UnsafePointer<UInt64>?,
		chosenBy: Value,
		previous: Value
	) throws(Raise) -> UnsafePointer<UInt64> {
		try enterFrameWith(
			task,
			callee,
			arguments,
			base: base,
			resultSlot: resultSlot,
			returnPC: returnPC,
			chosenBy: chosenBy,
			previous: previous
		)
	}

	// The body of both: inlined into each, so that the common one is
	// compiled with nothing chosen and nothing handed on.
	@inline(__always)
	mutating func enterFrameWith(
		_ task: UnsafeMutablePointer<VMTask>,
		_ callee: Value,
		_ arguments: CallArguments,
		base: Int,
		resultSlot: Int,
		returnPC: UnsafePointer<UInt64>?,
		chosenBy: Value,
		previous: Value
	) throws(Raise) -> UnsafePointer<UInt64> {
		var target = callee
		// The dispatcher, when what runs is its `proto`: the body of the
		// `proto` dispatches through it.
		var dispatcher = Value.absent
		// The dispatcher, when what runs is a candidate it chose: a
		// constrained candidate keeps the rest of the plan.
		var chooser = chosenBy
		if deferralSupport.wrappedCount != 0 && entersWrappers(target, previous: previous) {
			// A wrapped routine, or a wrapped dispatcher: its wrappers
			// come first.
			return try enterWrapped(
				task, target, arguments, base: base, resultSlot: resultSlot, returnPC: returnPC, chooser: chosenBy, previous: previous)
		}
		if !heap.isInvocable(target) {
			guard heap.isDispatcher(target) else {
				throw notCallable(target)
			}
			// A candidate is kept alive by its dispatcher, which the caller
			// has rooted.
			let chosen = try resolveDispatcher(target.ref, arguments)
			if chosen.runsProto {
				dispatcher = target
			} else {
				chooser = target
			}
			target = .object(chosen.callee)
			if !chosen.runsProto && deferralSupport.wrappedCount != 0 && entersWrappers(target, previous: previous) {
				// A wrapped candidate.
				return try enterWrapped(
					task, target, arguments, base: base, resultSlot: resultSlot, returnPC: returnPC, chooser: chooser, previous: previous)
			}
		}
		let code = heap.codeObject(of: target.ref)
		let info = heap.codePayload(code)
		let registers = task.pointee.registers

		if !SignatureFlags(rawValue: info.pointee.signatureFlags).contains(.binds) {
			// A row of positionals, taken as they lie.
			// The number of positional arguments is judged first, as in a
			// signature that is bound.
			try checkArgumentCount(target.ref, arguments.positionalCount)
			// Asked about the dispatcher first: a candidate it chose
			// goes past with that one comparison.
			if chooser.isAbsent, previous.isAbsent,
				info.pointee.signatureFlags & (SignatureFlags.typesUnchecked.rawValue | SignatureFlags.invocantUnchecked.rawValue) != 0
			{
				// A `multi` candidate called as a value: no dispatcher
				// has looked at the types of the arguments. Or a method
				// that may have been called as one: no search by type
				// is known to have found it.
				try checkUnchosenCandidate(code, arguments)
			}
			if arguments.namedCount > 0 && info.pointee.signatureFlags & SignatureFlags.ignoresNamed.rawValue == 0 {
				throw unexpectedNamedArgument(arguments, 0)
			}
			if base + arguments.positionalCount > task.pointee.registerCapacity {
				throw stackExhausted()
			}
			if arguments.positional != UnsafePointer(registers + base) {
				var index = 0
				while index < arguments.positionalCount {
					registers[base + index] = arguments.positional[index]
					index += 1
				}
			}
			return try pushFrame(
				task,
				callee: target.ref,
				entry: heap.payloadPointer(target.ref),
				base: base,
				argumentCount: arguments.positionalCount,
				resultSlot: resultSlot,
				returnPC: returnPC
			)
		}

		let slots = Int(info.pointee.slotCount)
		if base + Int(info.pointee.entry.registerCount) > task.pointee.registerCapacity {
			throw stackExhausted()
		}
		// One scoped root per parameter. Roots protected in a row are
		// adjacent, so they serve as the row the binding writes into; it is
		// copied into the registers only when the whole signature is bound,
		// because the arguments may lie in those very registers.
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let first = heap.protect(.absent)
		var slot = 1
		while slot < slots {
			heap.protect(.absent)
			slot += 1
		}
		let bound = heap.scopedRootPointer(first)
		try bindSignature(code, arguments, into: bound, dispatcher: dispatcher, chooser: chooser, previous: previous, callee: target)
		slot = 0
		while slot < slots {
			registers[base + slot] = bound[slot]
			slot += 1
		}
		// Nothing allocates between the copy and the frame, which makes
		// the registers roots.
		return try pushFrame(
			task,
			callee: target.ref,
			entry: heap.payloadPointer(target.ref),
			base: base,
			argumentCount: slots,
			resultSlot: resultSlot,
			returnPC: returnPC
		)
	}

	// What a call of a dispatcher runs: the candidate chosen for the
	// arguments, or the `proto` when it has a body of its own, which then
	// reaches the candidates through `{*}`. A `proto` whose body is `{*}`
	// alone is not run, but its signature is checked all the same: a call
	// the `proto` does not take never reaches a candidate.
	mutating func resolveDispatcher(_ dispatcher: ObjRef, _ arguments: CallArguments) throws(Raise) -> (callee: ObjRef, runsProto: Bool) {
		let proto = heap.field(dispatcher, DispatcherLayout.proto)
		if proto.isObject {
			let code = heap.codeObject(of: proto.ref)
			let flags = SignatureFlags(rawValue: heap.codePayload(code).pointee.signatureFlags)
			if !flags.contains(.onlyStar) {
				return (callee: proto.ref, runsProto: true)
			}
			if types.isMethodType(heap.codePayload(code).pointee.closureType) {
				// The `proto` of a method counts the arguments and leaves
				// their types, and the names, to the candidates.
				try checkMethodProtoCount(code, flags, arguments.positionalCount)
			} else if flags.contains(.binds) {
				try bindSignature(code, arguments, into: nil, dispatcher: .absent, chooser: .absent, previous: .absent)
			} else {
				try checkArgumentCount(proto.ref, arguments.positionalCount)
				if arguments.namedCount > 0 && !flags.contains(.ignoresNamed) {
					throw unexpectedNamedArgument(arguments, 0)
				}
			}
		}
		let candidate = try chooseCandidate(dispatcher, arguments)
		return (callee: candidate, runsProto: false)
	}

	// What the `proto` of a method whose body is `{*}` alone asks of a
	// call: a number of positional arguments its signature takes.
	@inline(never)
	mutating func checkMethodProtoCount(_ code: ObjRef, _ flags: SignatureFlags, _ passed: Int) throws(Raise) {
		let info = heap.codePayload(code)
		let fewest = Int(info.pointee.requiredParameterCount)
		let most = Int(info.pointee.positionalCount)
		let takesRest = flags.contains(.slurpyPositional) || flags.contains(.capture)
		if passed < fewest || (!takesRest && passed > most) {
			throw wrongPositionalCount(passed, fewest: fewest, most: most, takesRest: takesRest)
		}
	}

	// MARK: Binding a signature

	// Binds the arguments of a call to the parameters of `code`.
	//
	// With `bound`, a row of rooted slots, one per parameter, each slot
	// gets what its parameter holds at the start of the frame. Without it
	// nothing is made and nothing is stored: the call is only checked,
	// which is what a dispatcher does with the signature of a `proto` it
	// does not run.
	//
	// The order of the checks is the order in which a failed call is
	// described: first the number of positional arguments, then the
	// parameters from left to right (a type that does not fit, a required
	// named argument that is missing), then named arguments nobody asked
	// for.
	//
	// `callee` is the routine the frame is going to be a call of, when the
	// binding is that of a call: the record of the call names it where the
	// call has somewhere to go on to (`Redispatch.swift`).
	mutating func bindSignature(
		_ code: ObjRef,
		_ arguments: CallArguments,
		into bound: UnsafeMutablePointer<Value>?,
		dispatcher: Value,
		chooser: Value,
		previous: Value,
		callee: Value = Value(tagWord: Value.absentTag, payload: 0)
	) throws(Raise) {
		// The parameters are read as plain numbers, from the table of the
		// code object: nothing is copied and nothing is counted on the way.
		// The descriptions with their names are looked at only to word a
		// failure.
		let info = heap.codePayload(code)
		let table = UnsafePointer(info.pointee.bindings)
		let count = Int(info.pointee.slotCount)
		let flags = SignatureFlags(rawValue: info.pointee.signatureFlags)
		let most = Int(info.pointee.positionalCount)
		let fewest = Int(info.pointee.requiredParameterCount)
		let takesRest = flags.contains(.slurpyPositional) || flags.contains(.capture)
		let passed = arguments.positionalCount
		if passed < fewest || (passed > most && !takesRest) {
			if passed > most && flags.contains(.defaultConstructor) {
				throw constructorTakesNoPositionals(arguments.positional[0])
			}
			if passed > most && flags.contains(.defaultClone) {
				throw cloneTakesNoPositionals(arguments)
			}
			throw wrongPositionalCount(passed, fewest: fewest, most: most, takesRest: takesRest)
		}

		var position = 0
		var slot = 0
		while slot < count {
			let parameter = table + slot
			let kind = parameter.pointee.kind
			if kind == ParameterInfo.Kind.positional.rawValue {
				if position < passed {
					let argument = arguments.positional[position]
					try checkArgument(argument, parameter, code, slot)
					if parameter.pointee.sigil == ParameterInfo.Sigil.array.rawValue, let bound {
						bound[slot] = try positionalForArray(argument)
					} else if parameter.pointee.native != ParameterInfo.Native.none.rawValue, let bound {
						bound[slot] = try nativeArgument(argument, parameter)
					} else {
						bound?[slot] = argument
					}
				} else if let bound {
					bound[slot] = try missingChecked(parameter, code, slot)
				}
				position += 1
			} else if kind == ParameterInfo.Kind.named.rawValue {
				let found = namedArgument(for: parameter, info, arguments)
				if found >= 0, let named = arguments.named {
					if parameter.pointee.nameCount > 1 && arguments.namedCount > 1 {
						try refuseShadowedNames(of: parameter, info, arguments, taken: found)
					}
					try checkArgument(named[found], parameter, code, slot)
					bound?[slot] = named[found]
				} else if parameter.pointee.flags & ParameterBinding.optional == 0 {
					throw missingNamedArgument(code, slot)
				} else if let bound {
					bound[slot] = try missingChecked(parameter, code, slot)
				}
			} else if let bound {
				if kind == ParameterInfo.Kind.slurpyPositional.rawValue {
					let how = parameter.pointee.flags & (ParameterBinding.slurpsOneArgument | ParameterBinding.slurpsUnflattened)
					if parameter.pointee.more & ParameterBinding.keepsArgument != 0 {
						bound[slot] = try keepPositionals(arguments, from: most, how)
					} else if how == 0 {
						bound[slot] = try slurpPositionals(arguments, from: most)
					} else {
						bound[slot] = try collectPositionals(arguments, from: most, how)
					}
				} else if kind == ParameterInfo.Kind.slurpyNamed.rawValue {
					bound[slot] = slurpNamed(arguments, declaredBy: info, slot: slot)
				} else if kind == ParameterInfo.Kind.arguments.rawValue {
					if !dispatcher.isObject && (chooser.isObject || previous.isObject) {
						bound[slot] = makeCandidateRecord(arguments, of: code, callee: callee, chooser: chooser, previous: previous)
					} else {
						let record = makeCallRecord(arguments, dispatcher: dispatcher)
						if dispatcher.isObject && previous.isObject {
							// A `proto` that is a step of another call:
							// what is left of that call follows its
							// candidates.
							heap.setField(record.ref, CallRecordLayout.outer, previous)
						}
						if !dispatcher.isObject && callee.isObject && types.isMethodType(info.pointee.closureType) {
							// A method always has somewhere to go on to:
							// the classes behind the one that declares it.
							// Nothing was allocated since the record was.
							heap.setField(record.ref, CallRecordLayout.callee, callee)
						}
						bound[slot] = record
					}
				} else if parameter.pointee.flags & ParameterBinding.keepsCapture != 0 {
					// `|c`: what no parameter in front of it took.
					bound[slot] = makeCapture(of: arguments, from: position, declaredBy: info, before: slot)
				} else {
					// `|` keeps nothing.
					bound[slot] = nilValue
				}
			}
			slot += 1
		}

		if arguments.namedCount > 0 && !flags.contains(.slurpyNamed) && !flags.contains(.capture) && !flags.contains(.ignoresNamed) {
			// The first one passed that nobody asked for is the one named
			// in the failure.
			var index = 0
			while index < arguments.namedCount {
				if !isDeclaredName(arguments, index, info) {
					throw unexpectedNamedArgument(arguments, index)
				}
				index += 1
			}
		}
	}

	// What an array parameter holds for an argument that passed its check:
	// the argument, or, for a sequence, the list of the values the
	// sequence keeps from now on, so that the parameter is something
	// positional that can be read any number of times.
	@inline(never)
	mutating func positionalForArray(_ argument: Value) throws(Raise) -> Value {
		let value = heap.decont(argument)
		if !heap.isList(value) && isSeq(value) {
			return try cachedList(of: value)
		}
		return argument
	}

	// The index of the named argument a parameter takes, or -1. Of several
	// arguments passed under one name the last one counts; of the names a
	// parameter has (`:x(:$y)`), the one written last, the innermost, is
	// looked for first. Names are compared as the numbers of their symbols.
	func namedArgument(for parameter: UnsafePointer<ParameterBinding>, _ info: UnsafeMutablePointer<CodePayload>, _ arguments: CallArguments) -> Int {
		guard let names = arguments.names else {
			return -1
		}
		let own = info.pointee.bindingNames + Int(parameter.pointee.nameStart)
		var candidate = Int(parameter.pointee.nameCount) - 1
		while candidate >= 0 {
			let wanted = own[candidate]
			var index = arguments.namedCount - 1
			while index >= 0 {
				if names[index] == wanted {
					return index
				}
				index -= 1
			}
			candidate -= 1
		}
		return -1
	}

	// A parameter with several names takes the argument passed under one
	// of them. An argument passed under another of its names is one nobody
	// asked for, and fails the call: one such argument by its name, several
	// by their number and their names, in the order they were passed.
	// `taken` is the index of the argument the parameter takes.
	@inline(never)
	mutating func refuseShadowedNames(
		of parameter: UnsafePointer<ParameterBinding>,
		_ info: UnsafeMutablePointer<CodePayload>,
		_ arguments: CallArguments,
		taken: Int
	) throws(Raise) {
		guard let names = arguments.names else {
			return
		}
		let own = info.pointee.bindingNames + Int(parameter.pointee.nameStart)
		let ownCount = Int(parameter.pointee.nameCount)
		var shadowed: [String] = []
		var index = 0
		while index < arguments.namedCount {
			let passed = names[index]
			if passed != names[taken] {
				var candidate = 0
				while candidate < ownCount {
					if own[candidate] == passed {
						let name = symbols.name(of: Symbol(id: passed))
						if !shadowed.contains(name) {
							shadowed.append(name)
						}
						break
					}
					candidate += 1
				}
			}
			index += 1
		}
		if shadowed.count == 1 {
			throw raise(.adHoc, "Unexpected named argument '\(shadowed[0])' passed")
		}
		if shadowed.count > 1 {
			throw raise(.adHoc, "\(shadowed.count)  unexpected named arguments passed (\(shadowed.joined(separator: ",")))")
		}
	}

	// Tells whether some named parameter of the code takes the named
	// argument at `index`. Every name in the table of names belongs to a
	// named parameter.
	//
	// `before` limits the question to the parameters in front of one: a
	// parameter that collects the named arguments nobody asked for also
	// gets those a named parameter written behind it takes.
	func isDeclaredName(_ arguments: CallArguments, _ index: Int, _ info: UnsafeMutablePointer<CodePayload>, before limit: Int = Int.max) -> Bool {
		guard let names = arguments.names else {
			return false
		}
		let wanted = names[index]
		let table = info.pointee.bindings
		let count = min(Int(info.pointee.slotCount), limit)
		var slot = 0
		while slot < count {
			if table[slot].kind == ParameterInfo.Kind.named.rawValue {
				let own = info.pointee.bindingNames + Int(table[slot].nameStart)
				var candidate = 0
				while candidate < Int(table[slot].nameCount) {
					if own[candidate] == wanted {
						return true
					}
					candidate += 1
				}
			}
			slot += 1
		}
		return false
	}

	// The failure of a call that leaves out a named parameter it has to
	// pass.
	@inline(never)
	mutating func missingNamedArgument(_ code: ObjRef, _ slot: Int) -> Raise {
		let parameter = heap.codePayload(code).pointee.owner.parameters[slot]
		var name = parameter.name
		if let first = parameter.names.first {
			name = symbols.name(of: first)
		}
		return raise(.adHoc, "Required named parameter '\(name)' not passed")
	}

	@inline(never)
	mutating func unexpectedNamedArgument(_ arguments: CallArguments, _ index: Int) -> Raise {
		var name = ""
		if let names = arguments.names {
			name = symbols.name(of: Symbol(id: names[index]))
		}
		return raise(.adHoc, "Unexpected named argument '\(name)' passed")
	}

	// What a scalar parameter of a native type is bound to: the argument,
	// or, for an object that stands for a number (a value of an
	// enumeration, a number a role was mixed into), the number itself,
	// which is what a native parameter holds. The argument has passed
	// `checkArgument`. Nothing is allocated. Kept out of line: only an
	// argument that is an object comes past the first test.
	@inline(never)
	mutating func nativeArgument(_ argument: Value, _ parameter: UnsafePointer<ParameterBinding>) throws(Raise) -> Value {
		if parameter.pointee.flags & ParameterBinding.wantsContainer != 0 && argument.isContainer {
			// Declared `is rw`: the place itself is bound.
			return argument
		}
		let value = heap.decont(argument)
		let native = ParameterInfo.Native(rawValue: parameter.pointee.native) ?? .none
		guard value.isObject, !native.isSized, native.kind == .int || native.kind == .num else {
			// A value of a type with a size is cut down by the code of
			// the routine.
			return argument
		}
		return try unbox(value, as: native)
	}

	// Checks an argument against what its parameter asks for: the sigil
	// first, then the type.
	//
	// The parameter is the entry of the code's table of plain numbers;
	// `code` and `slot` say which parameter it is, for the failure, which
	// alone reads its name.
	mutating func checkArgument(_ argument: Value, _ parameter: UnsafePointer<ParameterBinding>, _ code: ObjRef, _ slot: Int) throws(Raise) {
		let value = heap.decont(argument)
		let native = parameter.pointee.native
		let sigil = parameter.pointee.sigil
		if native != ParameterInfo.Native.none.rawValue {
			if sigil == ParameterInfo.Sigil.array.rawValue {
				// An array of a native type (`int @a`) takes an array
				// that keeps values of exactly that type as they are,
				// kind and size, and nothing else.
				if !heap.isPacked(value) || packedElement(of: value.ref).rawValue != native {
					throw nativeArrayFailure(code, slot, native, value)
				}
				return
			}
			if parameter.pointee.flags & ParameterBinding.wantsContainer != 0 && argument.isContainer {
				// Declared `is rw`: the routine writes to the place it is
				// given, which has to be a native one of the same kind.
				let family = nativeFamily(ofArgument: argument)
				if family != Runtime.nativeFamily(native) {
					throw nativePlaceFailure(argument, family, native, code, slot)
				}
			}
			// A native parameter takes a value of exactly its kind.
			try checkUnboxes(value, as: ParameterInfo.Native(rawValue: native) ?? .none)
			return
		}
		if sigil == ParameterInfo.Sigil.scalar.rawValue {
			switch scalarRefusal(value, parameter) {
			case .none:
				return
			case .concreteness:
				throw concretenessFailure(code, slot, value)
			default:
				if parameter.pointee.type == classSupport.positionalRole.raw && isSeq(value) {
					// A sequence passes for something positional, read
					// through the values it keeps from now on.
					try keepSeq(value)
					return
				}
				throw argumentTypeFailure(code, slot, expected: nil, type: TypeID(raw: parameter.pointee.type), value)
			}
		}
		// The common case, in line and without a call: an array for `@`,
		// a hash for `%`, code for `&`, and a parameter that asks nothing
		// beyond its sigil.
		if parameter.pointee.more & ParameterBinding.looksInside == 0 {
			if sigil == ParameterInfo.Sigil.array.rawValue {
				if heap.isList(value) {
					return
				}
			} else if sigil == ParameterInfo.Sigil.hash.rawValue {
				if heap.isHash(value) {
					return
				}
			} else if heap.isInvocable(value) || heap.isDispatcher(value) {
				return
			}
		}
		let refusal = sigilRefusal(value, parameter, code, slot, forChoice: false)
		if refusal != .none {
			throw sigilFailure(refusal, value, parameter, code, slot)
		}
		if sigil == ParameterInfo.Sigil.array.rawValue && !heap.isList(value) {
			// A `Seq` bound to `@` is read through the values it keeps,
			// any number of times.
			try keepSeq(value)
		}
	}

	// The failure of a native parameter declared `is rw` that is given a
	// variable it cannot write to as its own: a variable of no native type
	// (`family` 0) is no place for a native value at all, a native one of
	// another kind is of the wrong type.
	@inline(never)
	mutating func nativePlaceFailure(_ argument: Value, _ family: UInt8, _ native: UInt8, _ code: ObjRef, _ slot: Int) -> Raise {
		let value = heap.decont(argument)
		let wanted = "\(ParameterInfo.Native(rawValue: native) ?? .int)"
		guard family == 0 else {
			return argumentTypeFailure(code, slot, expected: wanted, type: nil, value)
		}
		let name = heap.codePayload(code).pointee.owner.parameters[slot].name
		let type = typeName(of: value)
		let shown = writtenForm(of: value)
		return raise(
			.parameterRW,
			// One whole sentence, broken into lines at its spaces.
			Runtime.wrapWords(
				"Parameter '\(name)' expects a writable native container of type \(wanted) as an argument, but got a variable that holds '\(shown)' (\(type)) and is of no native type."),
			fields: [
				FaultField("symbol", .string(name))
			]
		)
	}

	// The failure of an array parameter of a native type given anything
	// but an array of native values.
	@inline(never)
	mutating func nativeArrayFailure(_ code: ObjRef, _ slot: Int, _ native: UInt8, _ value: Value) -> Raise {
		let name = heap.codePayload(code).pointee.owner.parameters[slot].name
		let kind = ParameterInfo.Native(rawValue: native) ?? .int
		return bindingTypeFailure(name, expected: "Positional[\(kind)]", type: classSupport.positionalRole, value)
	}

	// What a parameter left out holds, see `missingArgument`; a parameter
	// that asks for an instance and has no default value to give one is
	// refused the type object it would hold.
	@inline(__always)
	mutating func missingChecked(_ parameter: UnsafePointer<ParameterBinding>, _ code: ObjRef, _ slot: Int) throws(Raise) -> Value {
		let value = missingArgument(parameter)
		if parameter.pointee.flags & (ParameterBinding.wantsDefined | ParameterBinding.hasDefault) == ParameterBinding.wantsDefined,
			parameter.pointee.sigil == ParameterInfo.Sigil.scalar.rawValue,
			parameter.pointee.native == ParameterInfo.Native.none.rawValue
		{
			throw concretenessFailure(code, slot, value)
		}
		return value
	}

	// What a parameter of one value has against an argument, outside of
	// its container: the one rule the binding of a call and the choice
	// among `multi` candidates judge such an argument by. The type first,
	// then whether the argument is an instance or a type object.
	//
	// Declared `mutating` though it changes nothing: a method that is not
	// is handed a copy of the whole runtime by a caller that is, on every
	// call, and this is on the way of every argument that is bound.
	@inline(__always)
	mutating func scalarRefusal(_ value: Value, _ parameter: UnsafePointer<ParameterBinding>) -> ArgumentRefusal {
		let wanted = parameter.pointee.type
		// Nearly no parameter asks about its argument being defined; one
		// that does is judged by its type first, like the others.
		let asksDefinedness = parameter.pointee.flags & ParameterBinding.definedness != 0
		if wanted == TypeID.mu.raw && !asksDefinedness {
			return .none
		}
		let type = heap.typeID(of: value)
		// The same type is the common case, and needs no look at the
		// hierarchy.
		if type.raw == wanted && !asksDefinedness {
			return .none
		}
		// A number or a truth value held in the value itself is `Any`
		// without a look at the table of types.
		if wanted == TypeID.any.raw && (value.isInt || value.isNum || value.isBool) {
			return parameter.pointee.flags & ParameterBinding.wantsUndefined != 0 ? .concreteness : .none
		}
		if wanted != TypeID.mu.raw && type.raw != wanted && (type == .null || !typeConforms(type, to: TypeID(raw: wanted))) {
			return .type
		}
		if asksDefinedness {
			let wantsDefined = parameter.pointee.flags & ParameterBinding.wantsDefined != 0
			if heap.isInstance(value) != wantsDefined {
				return .concreteness
			}
		}
		return .none
	}

	// What a parameter with `@`, `%` or `&` has against an argument,
	// outside of its container: the one rule for the binding of a call
	// and for the choice among `multi` candidates. `code` and `slot` say
	// which parameter it is: the signature written behind a parameter
	// with `&` is found through them.
	//
	// The sigil is asked first. `forChoice` is the choice among
	// candidates, which differs in one thing it has always done: what
	// the parameter asks about being defined is asked of the argument.
	//
	// Then, for a parameter written with a type
	// (`ParameterBinding.checksElements`): an array or a hash has to be
	// held to the type of the parameter or a narrower one, and code has
	// to say that it returns such a type. What an array or a hash holds
	// is never looked at. Code passed to a parameter with a signature
	// behind it (`ParameterBinding.checksSignature`) has to take every
	// call that signature takes. A type object is asked neither.
	//
	// `mutating` for the reason `scalarRefusal` is.
	@inline(never)
	mutating func sigilRefusal(
		_ value: Value,
		_ parameter: UnsafePointer<ParameterBinding>,
		_ code: ObjRef,
		_ slot: Int,
		forChoice: Bool
	) -> ArgumentRefusal {
		let sigil = parameter.pointee.sigil
		let type = heap.typeID(of: value)
		let role = sigilRole(sigil)
		var fits: Bool
		if sigil == ParameterInfo.Sigil.array.rawValue {
			fits = heap.isList(value) || passesForSigil(value, role)
		} else if sigil == ParameterInfo.Sigil.hash.rawValue {
			fits = heap.isHash(value) || passesForSigil(value, role)
		} else {
			fits = heap.isInvocable(value) || heap.isDispatcher(value)
		}
		if !fits {
			// An instance of a type that does the role of the sigil, and
			// the type object of such a type, which stands for nothing
			// but is of the type.
			fits = type != .null && typeConforms(type, to: role)
		}
		if !fits {
			return .type
		}
		if forChoice {
			let asked = parameter.pointee.flags & ParameterBinding.definedness
			if asked != 0 && heap.isInstance(value) != (asked == ParameterBinding.wantsDefined) {
				return .concreteness
			}
		}
		let more = parameter.pointee.more
		guard more & ParameterBinding.looksInside != 0, value.isObject, !heap.header(of: value.ref).isTypeObject else {
			return .none
		}
		let wanted = TypeID(raw: parameter.pointee.type)
		if sigil == ParameterInfo.Sigil.code.rawValue {
			if more & ParameterBinding.checksElements != 0 {
				// Code that says nothing about what it returns says
				// `Mu`, and is taken by no parameter that asks.
				// A type that narrows or coerces (`--> Int:D`) is judged
				// by the type its values end up with.
				let said = heap.typeID(of: returnType(of: value))
				let returned = said == .null ? said : coercionTarget(of: said)
				if returned == .null || returned == .mu || !typeConforms(returned, to: wanted) {
					return .returns
				}
			}
			if more & ParameterBinding.checksSignature != 0, heap.isInvocable(value) {
				let behind = heap.codePayload(code).pointee.owner.parameters[slot].subSignature
				let own = behind >= 0 ? heap.field(code, Int(behind)) : Value.absent
				if heap.isInvocable(own),
					!signature(heap.codeObject(of: value.ref), fitsInto: heap.codeObject(of: own.ref), depth: 0)
				{
					return .signature
				}
			}
			return .none
		}
		if more & ParameterBinding.checksElements != 0 && !holdsElements(value, of: wanted, sigil: sigil) {
			return .elements
		}
		return .none
	}

	// Tells whether an array or a hash is held to `wanted` or a narrower
	// type: by the descriptor of its elements, or, for a hash that keeps
	// its keys as objects, by its type. A subset counts as narrower than
	// its base. A container that takes anything is not, whatever it holds.
	mutating func holdsElements(_ value: Value, of wanted: TypeID, sigil: UInt8) -> Bool {
		var descriptor = Value.absent
		if sigil == ParameterInfo.Sigil.array.rawValue, heap.isList(value) {
			descriptor = heap.field(value.ref, ListLayout.descriptor)
		} else if sigil == ParameterInfo.Sigil.hash.rawValue, heap.isHash(value) {
			descriptor = heap.field(value.ref, HashLayout.descriptor)
		}
		if descriptor.isObject {
			let constraint = heap.field(descriptor.ref, DescriptorLayout.constraint)
			if constraint.isObject {
				let held = heap.typeID(of: constraint)
				if typeConforms(held, to: wanted) || typeConforms(types.subsetBase(of: held), to: wanted) {
					return true
				}
			}
		}
		if sigil == ParameterInfo.Sigil.hash.rawValue, heap.isHash(value) {
			let type = heap.typeID(of: value)
			if type != .hash, let held = containerElementType(of: type),
				typeConforms(held, to: wanted) || typeConforms(types.subsetBase(of: held), to: wanted)
			{
				return true
			}
		}
		if value.isObject, !heap.isList(value), !heap.isHash(value), !heap.header(of: value.ref).isTypeObject {
			// An object of a class that does the role of the sigil with
			// the type as its argument (`does Positional[Int]`) says
			// itself what its elements are.
			let isArray = sigil == ParameterInfo.Sigil.array.rawValue
			let role = isArray ? classSupport.positionalRole : classSupport.associativeRole
			guard isArray || sigil == ParameterInfo.Sigil.hash.rawValue, builtinRoles[role.raw] != nil,
				let facade = try? parameterizedPositionalType(role, element: wanted)
			else {
				return false
			}
			return typeConforms(heap.typeID(of: value), to: facade)
		}
		return false
	}

	// The failure of an argument a parameter with `@`, `%` or `&` does
	// not take, worded by what was refused.
	@inline(never)
	mutating func sigilFailure(
		_ refusal: ArgumentRefusal,
		_ value: Value,
		_ parameter: UnsafePointer<ParameterBinding>,
		_ code: ObjRef,
		_ slot: Int
	) -> Raise {
		let sigil = parameter.pointee.sigil
		let roleName: String
		var roleType: TypeID? = nil
		if sigil == ParameterInfo.Sigil.array.rawValue {
			roleName = "Positional"
		} else if sigil == ParameterInfo.Sigil.hash.rawValue {
			roleName = "Associative"
			roleType = .map
		} else {
			roleName = "Callable"
		}
		let description = heap.codePayload(code).pointee.owner.parameters[slot]
		let name = description.name.isEmpty ? "<anon>" : description.name
		let wantedName = "\(roleName)[\(types.name(of: TypeID(raw: parameter.pointee.type)))]"
		let role = sigilRole(sigil)
		switch refusal {
		case .elements:
			// One whole sentence for each case, so that each can be
			// worded, and translated, on its own.
			let sentence: String
			if let typed = typedContainerObject(of: value) {
				// An array of another type of elements is shown with its
				// elements, a hash by its type alone.
				sentence = heap.typeID(of: value) == .array
					? "expected \(wantedName) but got \(describeAsWritten(value))"
					: "expected \(wantedName) but got \(typeName(of: typed))"
			} else if [TypeID.list, .array, .map, .hash, .range, .pair].contains(heap.typeID(of: value))
				|| heap.typeID(of: value) == findType(named: Runtime.objectHashLiteralTypeName)
			{
				// What takes anything: what it holds does not matter.
				let shown = describeAsWritten(value, expected: role)
				sentence = sigil == ParameterInfo.Sigil.array.rawValue
					? "expected \(wantedName) but got \(shown). You have to pass an explicitly typed array, not one that just might happen to contain elements of the correct type."
					: "expected \(wantedName) but got \(shown). You have to pass an explicitly typed hash, not one that just might happen to contain elements of the correct type."
			} else {
				sentence = "expected \(wantedName) but got \(describeAsWritten(value, expected: role))"
			}
			return raiseTypeCheck(
				.typeCheckBindingParameter,
				"Type check failed in binding to parameter '\(name)'; " + Runtime.wrapWords(sentence),
				expected: role,
				got: value,
				symbol: name
			)
		case .returns:
			return bindingTypeFailure(description.name, expected: wantedName, type: role, value)
		case .signature:
			var expected = ""
			if description.subSignature >= 0 {
				let behind = heap.field(code, Int(description.subSignature))
				if heap.isInvocable(behind) {
					// As a signature behind a parameter is shown.
					expected = ":" + signatureText(ofCode: heap.codeObject(of: behind.ref), depth: 0, leavesOut: .mu)
				}
			}
			var got = typeName(of: value)
			if heap.isInvocable(value) {
				got = ":" + signatureText(ofCode: heap.codeObject(of: value.ref), depth: 0)
			}
			return raiseTypeCheck(
				.typeCheckBindingParameter,
				"Signature constraint check failed in binding to parameter '\(name)'; expected \(expected) but got \(got)",
				expected: role,
				got: value,
				symbol: name
			)
		default:
			if parameter.pointee.more & ParameterBinding.checksElements != 0 {
				// A parameter written with a type names the role with it,
				// whatever was passed.
				return bindingTypeFailure(description.name, expected: wantedName, type: role, value)
			}
			if sigil == ParameterInfo.Sigil.array.rawValue, [TypeID.hash, .map].contains(heap.typeID(of: value)) {
				// A hash where an array is asked for is told what an
				// array of the wrong kind is told.
				let shown = describeAsWritten(value, expected: role)
				let sentence =
					"expected \(roleName) but got \(shown). You have to pass an explicitly typed array, not one that just might happen to contain elements of the correct type."
				return raiseTypeCheck(
					.typeCheckBindingParameter,
					"Type check failed in binding to parameter '\(name)'; " + Runtime.wrapWords(sentence),
					expected: role,
					got: value,
					symbol: name
				)
			}
			return argumentTypeFailure(code, slot, expected: roleName, type: roleType, value)
		}
	}

	// Whether a value that is no list (no hash) of its own may still be
	// bound to a parameter with the sigil of `role`: an instance of a type
	// that does the role (a `Range` for `@`, a `Pair` for `%`), and a
	// `Seq` for `@`, which is read through the values it keeps. Asked only
	// where the common case has said no.
	@inline(never)
	func passesForSigil(_ value: Value, _ role: TypeID) -> Bool {
		guard value.isObject, !heap.header(of: value.ref).isTypeObject else {
			return false
		}
		if role == classSupport.positionalRole && isSeq(value) {
			return true
		}
		let type = heap.typeID(of: value)
		return type != .null && typeConforms(type, to: role)
	}

	// The failure of an argument that does not fit parameter `slot` of
	// `code`. `expected` names what a sigil asks for; without it the type
	// is named.
	@inline(never)
	mutating func argumentTypeFailure(_ code: ObjRef, _ slot: Int, expected: String?, type: TypeID?, _ value: Value) -> Raise {
		let description = heap.codePayload(code).pointee.owner.parameters[slot]
		let name = description.name
		var wanted = expected ?? types.name(of: type ?? .any)
		if expected == nil, description.constraint >= 0 {
			// A parameter written with a subset is bound by the type the
			// subset refines, and names the subset when it refuses.
			let said = heap.field(code, Int(description.constraint))
			if said.isObject, heap.header(of: said.ref).isTypeObject {
				let written = heap.typeID(of: said)
				if types.subsetBase(of: written) != written {
					wanted = types.name(of: written)
				}
			}
		}
		return bindingTypeFailure(name, expected: wanted, type: type, value)
	}

	// The failure of an argument of the right type that is a type object
	// where the parameter asks for an instance, or the other way round.
	// The message is one sentence broken into lines at the spaces between
	// its words, so where the breaks fall depends on the names in it.
	@inline(never)
	mutating func concretenessFailure(_ code: ObjRef, _ slot: Int, _ value: Value) -> Raise {
		let parameter = heap.codePayload(code).pointee.owner.parameters[slot]
		let routine = heap.name(ofCode: code)
		let wanted = types.name(of: parameter.type)
		let got = typeName(of: value)
		// A parameter that is a type alone has no name to show.
		let shownName = parameter.name.isEmpty ? "<anon>" : parameter.name
		// One whole sentence for each of the four cases, so that each can
		// be worded, and translated, on its own.
		let sentence: String
		switch (parameter.isInvocant, parameter.definedness == .defined) {
		case (true, true):
			sentence = "Invocant of method '\(routine)' must be an object instance of type '\(wanted)', not a type object of type '\(got)'. Did you forget a '.new'?"
		case (true, false):
			sentence = "Invocant of method '\(routine)' must be a type object of type '\(wanted)', not an object instance of type '\(got)'. Did you forget a 'multi'?"
		case (false, true):
			sentence = "Parameter '\(shownName)' of routine '\(routine)' must be an object instance of type '\(wanted)', not a type object of type '\(got)'. Did you forget a '.new'?"
		case (false, false):
			sentence = "Parameter '\(shownName)' of routine '\(routine)' must be a type object of type '\(wanted)', not an object instance of type '\(got)'. Did you forget a 'multi'?"
		}
		let type = defineExceptionType(.invalidConcreteness)
		if types.classInfo(type) != nil {
			// A class declared in the language says both by the names of
			// the types, as strings.
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let expected = heap.keep(heap.makeStr(wanted))
			let passed = heap.keep(heap.makeStr(got))
			let routineName = heap.keep(heap.makeStr(routine))
			let parameterName = heap.keep(heap.makeStr(shownName))
			let made = heap.keep(
				makeException(
					.invalidConcreteness, message: Runtime.wrapWords(sentence),
					fields: [
						(name: "expected", value: expected),
						(name: "got", value: passed),
						(name: "routine", value: routineName),
						(name: "param", value: parameterName),
						(name: "should-be-concrete", value: .bool(parameter.definedness == .defined)),
						(name: "param-is-invocant", value: .bool(parameter.isInvocant)),
					]))
			return raise(exception: made)
		}
		return raiseTypeCheck(.invalidConcreteness, Runtime.wrapWords(sentence), expected: parameter.type, got: value)
	}

	// Breaks a finished message into lines at the spaces between its
	// words: a word that would bring a line to `width` characters starts
	// the next one. Where the breaks fall depends on the names in the
	// message, which is why this is a step of its own after the wording.
	static func wrapWords(_ sentence: String, width: Int = 72) -> String {
		var text = ""
		var lineLength = 0
		for word in sentence.split(separator: " ") {
			if lineLength == 0 {
				text += word
				lineLength = word.count
			} else if lineLength + 1 + word.count >= width {
				text += "\n" + word
				lineLength = word.count
			} else {
				text += " " + word
				lineLength += 1 + word.count
			}
		}
		return text
	}

	// A value as the failures of type checks show it: the name of its
	// type and, in parentheses, the value the way a program would write
	// it. `value` is without a container and lies in rooted memory.
	//
	// The forms the core knows itself are made here; any other value is
	// asked for its `raku` method, and one without it for its `gist`.
	//
	// A type that is asked for as something associative gets the name of
	// the type alone: `expected` is then `Associative`, `Map` or a type
	// derived from them. Nil stands for a check by sigil or by a type
	// without that property.
	mutating func describeAsWritten(_ value: Value, expected: TypeID? = nil) -> String {
		let name = typeName(of: value)
		if let expected, typeConforms(expected, to: .map) || builtinRoles[expected.raw] == .associative {
			return name
		}
		if heap.typeID(of: value) == .array, let typed = typedContainerObject(of: value) {
			// An array held to a type of elements is named with that
			// type, and written as the call that makes it.
			let full = typeName(of: typed)
			var elements = writtenForm(of: value, depth: 0)
			if elements.hasPrefix("[") && elements.hasSuffix("]") {
				elements = String(elements.dropFirst().dropLast())
			}
			return "\(full) (\(full).new(\(elements)))"
		}
		if heap.isPacked(value) {
			// An array of native values, likewise: `array[int32].new(1)`.
			var elements = writtenForm(of: value, depth: 0)
			if elements.hasPrefix("[") && elements.hasSuffix("]") {
				elements = String(elements.dropFirst().dropLast())
				return "\(name) (\(name).new(\(elements)))"
			}
		}
		return "\(name) (\(writtenForm(of: value, depth: 0)))"
	}

	/// A value the way a program would write it: what the failures of type
	/// checks show in parentheses, and the text a `raku` method of the
	/// types handled here would give.
	///
	/// The core writes what it knows the structure of: type objects,
	/// `Bool`, small `Int`, `Num`, and, element by element, `Array`,
	/// `List`, `Hash` and `Pair`. Every other value is asked for its `raku`
	/// method (a string is quoted there), and one without the method for
	/// its text.
	///
	/// - Parameters:
	///   - value: A value in rooted memory; a container is read first.
	///   - depth: How deep in a structure the value lies; structures
	///     nested deeper than a few levels are cut short, which also ends
	///     a structure that holds itself.
	public mutating func writtenForm(of value: Value, depth: Int = 0) -> String {
		let value = heap.decont(value)
		if value.isObject && heap.header(of: value.ref).isTypeObject {
			return typeName(of: value)
		}
		if value.isBool {
			return value.boolValue ? "Bool::True" : "Bool::False"
		}
		if value.isInt {
			return String(value.intValue)
		}
		if value.isNum {
			// A `Num` is written with an exponent, which tells it from a
			// rational.
			guard var text = try? stringify(value) else {
				clearPendingFailure()
				return typeName(of: value)
			}
			if !text.contains("e") && !text.contains("Inf") && !text.contains("NaN") {
				text += "e0"
			}
			return text
		}
		if depth > 8 {
			return "..."
		}
		if heap.isList(value) {
			var parts: [String] = []
			var index = 0
			// Read again on every turn: writing an element can call
			// methods.
			// The elements there are: a message computes nothing.
			while heap.isList(value) && index < heap.reifiedCount(value.ref) {
				let slot = heap.elementValue(value.ref, Int64(index))
				parts.append(writtenForm(of: slot.isAbsent ? .object(core.anyObject) : slot, depth: depth + 1))
				index += 1
			}
			if heap.isArray(value) {
				return "[" + parts.joined(separator: ", ") + "]"
			}
			if parts.isEmpty && heap.isSlip(value) {
				return "Empty"
			}
			// A list of one element is told from a value in parentheses
			// by its comma.
			return parts.count == 1 ? "(\(parts[0]),)" : "(" + parts.joined(separator: ", ") + ")"
		}
		if heap.isPair(value) {
			return writtenPair(key: heap.pairKey(value.ref), value: heap.pairValue(value.ref), depth: depth)
		}
		if heap.isHash(value) {
			// By key, as every text of a hash is.
			var entries: [(key: String, text: String)] = []
			var entry = 0
			while heap.isHash(value) && entry < heap.hashEntryCount(value.ref) {
				let key = heap.hashEntryKey(value.ref, entry)
				if !key.isAbsent {
					let text = writtenPair(key: key, value: heap.hashEntrySlot(value.ref, entry), depth: depth)
					entries.append((key: heap.string(of: key), text: text))
				}
				entry += 1
			}
			entries.sort { $0.key < $1.key }
			var parts: [String] = []
			for item in entries {
				parts.append(item.text)
			}
			return "{" + parts.joined(separator: ", ") + "}"
		}
		let raku = symbols.intern("raku")
		if findMethod(raku, on: value).isPresent {
			if let answer = try? callMethod(raku, on: value) {
				let text = heap.decont(answer)
				if heap.isStr(text) {
					return heap.string(of: text)
				}
			} else {
				// A failed `raku` must not replace the failure being
				// reported.
				clearPendingFailure()
			}
		}
		if heap.isStr(value) {
			// Without the method, as on a runtime that has no library: the
			// quotes and what would end them.
			var quoted = ""
			for character in heap.string(of: value) {
				if character == "\"" || character == "\\" {
					quoted.append("\\")
				}
				quoted.append(character)
			}
			return "\"\(quoted)\""
		}
		guard let text = try? stringify(value) else {
			clearPendingFailure()
			return typeName(of: value)
		}
		return text
	}

	// A pair as a program would write it: `:key(value)` for a key that is
	// a word, with the short forms for `True` and `False`, and
	// `"key" => value` for any other key.
	mutating func writtenPair(key: Value, value: Value, depth: Int) -> String {
		let content = heap.decont(value)
		let keyValue = heap.decont(key)
		var isWord = false
		var word = ""
		if heap.isStr(keyValue) && heap.typeID(of: keyValue) == .str {
			word = heap.string(of: keyValue)
			isWord = !word.isEmpty && (word.first?.isLetter ?? false || word.first == "_")
			for character in word where !(character.isLetter || character.isNumber || character == "_" || character == "-") {
				isWord = false
			}
		}
		if !isWord {
			return writtenForm(of: keyValue, depth: depth + 1) + " => " + writtenForm(of: content, depth: depth + 1)
		}
		if content.isBool {
			return content.boolValue ? ":\(word)" : ":!\(word)"
		}
		return ":\(word)(\(writtenForm(of: content, depth: depth + 1)))"
	}

	// The failure of an argument that does not have the type of its
	// parameter. The value is shown as its type and, in parentheses, the
	// way it would be written. `value` lies in rooted memory.
	@inline(never)
	mutating func bindingTypeFailure(
		_ parameter: String, expected: String, type: TypeID? = nil, _ value: Value, symbol: String? = nil
	) -> Raise {
		let shown = describeAsWritten(value, expected: type)
		// A parameter that is a type alone, or a type in front of a
		// sub-signature, has no name to show.
		let name = parameter.isEmpty ? "<anon>" : parameter
		return raiseTypeCheck(
			.typeCheckBindingParameter,
			"Type check failed in binding to parameter '\(name)'; expected \(expected) but got \(shown)",
			expected: type,
			got: value,
			symbol: symbol ?? name
		)
	}

	// The failure of a binding that is not to a parameter (a name without
	// a sigil declared with a type) to a value of another type. `value`
	// lies in rooted memory.
	@inline(never)
	mutating func plainBindingTypeFailure(expected type: TypeID, _ value: Value) -> Raise {
		let shown = describeAsWritten(value, expected: type)
		return raiseTypeCheck(
			.typeCheckBinding,
			"Type check failed in binding; expected \(types.name(of: type)) but got \(shown)",
			expected: type,
			got: value
		)
	}

	// Throws the failure of a check of an argument as an object that
	// holds, after the fields of every exception, what was expected and
	// what was passed: the methods `expected` and `got` read them. The
	// object is made at once; such a failure is not on any path that has
	// to be cheap. `got` lies in rooted memory.
	mutating func raiseTypeCheck(
		_ name: ExceptionName, _ message: String, expected: TypeID?, got: Value, symbol: String? = nil
	) -> Raise {
		let type = defineExceptionType(name)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(got)
		if types.classInfo(type) != nil {
			// A class declared in Raku holds both in attributes of its
			// own, wherever its slots put them.
			var fields = [(name: "got", value: heap.decont(got))]
			if let expected {
				fields.append((name: "expected", value: .object(types.typeObject(of: expected))))
			}
			if let symbol {
				// What was bound to, for a class that names it.
				fields.append((name: "symbol", value: heap.keep(heap.makeStr(symbol))))
			}
			let made = heap.keep(makeException(name, message: message, fields: fields))
			return raise(exception: made)
		}
		let text = heap.keep(heap.makeStr(message))
		let exception = heap.allocate(type: type, fieldCount: TypeCheckLayout.fieldCount)
		heap.setField(exception, ExceptionLayout.payload, text)
		if let expected {
			heap.setField(exception, TypeCheckLayout.expected, .object(types.typeObject(of: expected)))
		}
		heap.setField(exception, TypeCheckLayout.got, heap.decont(got))
		return raise(exception: .object(exception))
	}

	// What the register of a parameter holds when its argument was left
	// out: nothing when the code of the callee computes a default value,
	// otherwise what such a variable holds without ever being assigned.
	mutating func missingArgument(_ parameter: UnsafePointer<ParameterBinding>) -> Value {
		let binding = parameter.pointee
		if binding.flags & ParameterBinding.hasDefault != 0 {
			return .absent
		}
		if binding.native != ParameterInfo.Native.none.rawValue {
			if binding.sigil == ParameterInfo.Sigil.array.rawValue {
				return makeMissingNativeArray(ParameterInfo.Native(rawValue: binding.native) ?? .int)
			}
			// The zero of the native type, whatever its size.
			switch (ParameterInfo.Native(rawValue: binding.native) ?? .none).kind {
			case .int:
				return .int(0)
			case .num:
				return .num(0)
			case .str:
				return heap.makeStr("")
			default:
				break
			}
		}
		if binding.sigil == ParameterInfo.Sigil.array.rawValue || binding.sigil == ParameterInfo.Sigil.hash.rawValue {
			if binding.more & ParameterBinding.checksElements != 0 {
				return makeHeldContainer(binding)
			}
			return binding.sigil == ParameterInfo.Sigil.array.rawValue ? makeArray() : makeHash()
		}
		return .object(types.typeObject(of: TypeID(raw: binding.absentType)))
	}

	// What an array parameter of a native type (`int @a?`) holds when it
	// was left out: a new empty `Array` held to that type of elements, as
	// a parameter written with any other type gets one.
	@inline(never)
	mutating func makeMissingNativeArray(_ native: ParameterInfo.Native) -> Value {
		// The cases are named like the types.
		guard let element = findType(named: "\(native)") else {
			return makeArray()
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let descriptor = makeDescriptor(constraint: element, defaultValue: .object(types.typeObject(of: element)), name: "")
		heap.protect(.object(descriptor))
		return makeArray(descriptor: descriptor)
	}

	// What an array or a hash parameter written with a type holds when it
	// was left out: a new empty array or hash held to that type, the kind
	// of object the parameter would have taken.
	@inline(never)
	mutating func makeHeldContainer(_ binding: ParameterBinding) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let type = TypeID(raw: binding.type)
		let descriptor = makeDescriptor(constraint: type, defaultValue: .object(types.typeObject(of: type)), name: "")
		heap.protect(.object(descriptor))
		return binding.sigil == ParameterInfo.Sigil.array.rawValue ? makeArray(descriptor: descriptor) : makeHash(descriptor: descriptor)
	}

	// MARK: Collecting parameters

	// `*@a`: a new array of the positional arguments from `start` on,
	// flattened. Every element gets a container of its own, so nothing the
	// callee does to the array reaches the caller's variables.
	//
	// A last argument that says its values have no end is not read here:
	// its values come behind the others when the array is asked for them
	// (`slurpLazily`). In any other place such an argument fails the
	// call.
	mutating func slurpPositionals(_ arguments: CallArguments, from start: Int) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let array = heap.keep(makeArray())
		var index = start
		while index < arguments.positionalCount {
			let argument = withoutSlipHolder(arguments.positional[index])
			if index == arguments.positionalCount - 1, try slurpLazily(argument, into: array) {
				break
			}
			try slurp(argument, into: array)
			index += 1
		}
		return array
	}

	// The last argument of a collecting parameter, when it stands outside
	// of a container and says that it is lazy (`isLazySource`): the
	// array gets a pending part that gives the values of the source
	// behind the elements it has, each in a container of its own, and the
	// result is true. The values are taken as they come: a list among
	// them is one element. Any other argument adds nothing: a source that
	// does not say it is lazy is read to its end, like every other. Both
	// values lie in rooted memory.
	@inline(never)
	mutating func slurpLazily(_ argument: Value, into array: Value) throws(Raise) -> Bool {
		guard !argument.isContainer, isLazySource(argument) else {
			return false
		}
		// A collecting parameter reads a sequence where it is: the values
		// are kept, and the same sequence can be passed again.
		try keepSeq(argument)
		let iterator = try makeValueIterator(over: argument)
		guard iterator.isObject, heap.typeID(of: iterator) == .forIterator else {
			return false
		}
		// Nothing allocates between the making of the iterator and here.
		heap.setField(array.ref, ListLayout.pending, iterator)
		return true
	}

	// The elements of a positional object, a `Seq` or a `Range` that
	// stands where every one of them is needed, as a positional object
	// that has them all. A source without an end refuses
	// (`X::Cannot::Lazy`). The value lies in rooted memory, outside of a
	// container; the result is not rooted.
	@inline(never)
	mutating func wholeList(of source: Value) throws(Raise) -> Value {
		// Asked firmly: an argument that is lazy and has an end is read
		// to it where it is not the last one.
		try wholeElements(of: source, "list", onto: "List", forcing: true)
	}

	// Tells whether a value, outside of a container, says that its values
	// have no end: a `Seq` marked so, a range without an end, or a
	// positional object whose pending part comes, however many lists
	// away, from one of the two.
	func comesWithoutEnd(_ value: Value) -> Bool {
		reach(of: value) == .endless
	}

	// A `Slip` among the arguments gives its elements to a collecting
	// parameter whether or not it was passed in a container; only a
	// positional parameter takes it whole. This takes such a `Slip` out
	// of its container and leaves every other argument as it is. Only an
	// argument is looked at this way: a `Slip` held by an element of an
	// array that is passed stays one element.
	func withoutSlipHolder(_ argument: Value) -> Value {
		if argument.isContainer {
			let content = heap.decont(argument)
			if heap.isSlip(content) {
				return content
			}
		}
		return argument
	}

	// Adds an argument to the array of `**@a` or `+@a` as one element; a
	// `Slip` adds its elements instead, each as one element, and an empty
	// one adds nothing. Both values lie in rooted memory.
	mutating func collect(_ argument: Value, into array: Value) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let slip = withoutSlipHolder(argument)
		if heap.isSlip(slip) {
			var index = 0
			// The elements there are: a `Slip` with a part still to come
			// gives the ones computed so far.
			while index < heap.reifiedCount(slip.ref) {
				let element = heap.elementValue(slip.ref, Int64(index))
				let holder = heap.keep(
					makeItemHolder(element.isAbsent ? holeValue(of: slip.ref, otherwise: .object(core.anyObject)) : element))
				listPush(array, holder)
				index += 1
			}
			return
		}
		let holder = heap.keep(makeItemHolder(argument))
		listPush(array, holder)
	}

	// `**@a` and `+@a`: a new array of the positional arguments from
	// `start` on, each of them one element. `how` holds the bits of
	// `ParameterBinding` that tell the two apart: with
	// `slurpsOneArgument`, a single argument outside of a container that
	// can be walked stands for the list of arguments, so the array gets
	// its elements, one level deep: those of a positional value, the
	// values of a sequence or a range, the pairs of a hash.
	//
	// Every element gets a container of its own, like those of `*@a`. A
	// sequence is produced to its end here, so what its producer throws
	// is thrown by the call.
	@inline(never)
	mutating func collectPositionals(_ arguments: CallArguments, from start: Int, _ how: UInt8) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if how & ParameterBinding.slurpsOneArgument != 0, arguments.positionalCount == start + 1 {
			let single = arguments.positional[start]
			if !single.isContainer, isSeq(single), !isLazySource(single) {
				// A sequence that is the one argument gives the list of
				// its values, kept, and no array is made around them.
				return try reify(single)
			}
		}
		let array = heap.keep(makeArray())
		if how & ParameterBinding.slurpsOneArgument != 0, arguments.positionalCount == start + 1,
			try collectElements(of: arguments.positional[start], into: array)
		{
			return array
		}
		var index = start
		while index < arguments.positionalCount {
			collect(arguments.positional[index], into: array)
			index += 1
		}
		return array
	}

	// What a collecting parameter that keeps what it is given holds
	// (`+a`, and `*@a`, `**@a`, `+@a` declared `is raw`): never an array
	// of its own with containers of its own. `how` says which of the
	// three it is, as the flags of the parameter say it.
	//
	// With `+`, a single argument outside of a container that can be
	// walked is the value itself, as it was passed, so that a sequence
	// stays one and values without an end are not asked for. With `*`,
	// the result is a new `List` of the arguments with every list among
	// them that stands outside of a container replaced by its elements,
	// however deep; the elements are the ones the lists hold, containers
	// included. Anything else is a new `List` of the arguments, each as
	// it was passed.
	@inline(never)
	mutating func keepPositionals(_ arguments: CallArguments, from start: Int, _ how: UInt8) throws(Raise) -> Value {
		if how & ParameterBinding.slurpsOneArgument != 0, arguments.positionalCount == start + 1 {
			let single = arguments.positional[start]
			if !single.isContainer, heap.isInstance(single),
				isSeq(single) || isRange(single) || heap.isList(single) || heap.isHash(single)
			{
				// A sequence, a list that is no array, a hash and anything
				// whose values have no end stay what they are. An array
				// and a range give a new `List` of their elements, the
				// ones the array holds, containers included.
				let isArray = heap.isList(single) && heap.typeID(of: single) != .list && !isLazyList(single) && !heap.isPacked(single)
				let isClosedRange = isRange(single) && !isInfiniteRange(single.ref)
				guard isArray || isClosedRange else {
					return single
				}
				let scope = heap.openScope()
				defer { heap.closeScope(scope) }
				var whole = Value.absent
				if isArray {
					whole = try wholeList(of: single)
				} else {
					whole = try reify(single)
				}
				let elements = heap.keep(whole)
				let list = heap.keep(makeEmptyList(type: .list, capacity: heap.listCount(elements.ref)))
				var index = 0
				// Counted anew on every turn: adding to a list can collect.
				while index < heap.listCount(elements.ref) {
					let slot = heap.listSlot(elements.ref, Int64(index))
					listPush(list, slot.isAbsent ? .object(core.anyObject) : slot)
					index += 1
				}
				return list
			}
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let list = heap.keep(makeEmptyList(type: .list))
		let flattens = how & (ParameterBinding.slurpsOneArgument | ParameterBinding.slurpsUnflattened) == 0
		var index = start
		while index < arguments.positionalCount {
			if flattens {
				try keepFlattened(arguments.positional[index], into: list, depth: 0)
			} else {
				listPush(list, arguments.positional[index])
			}
			index += 1
		}
		return list
	}

	// Adds an argument to the list of a collecting parameter that keeps
	// what it is given and flattens: a list outside of a container gives
	// its elements as it holds them, a sequence or a range the values it
	// produces, and anything else is one element, as it is. Both values
	// lie in rooted memory.
	mutating func keepFlattened(_ argument: Value, into list: Value, depth: Int) throws(Raise) {
		guard !argument.isContainer, heap.isInstance(argument), depth < Runtime.maximumSignatureDepth else {
			listPush(list, argument)
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var elements = Value.absent
		if isSeq(argument) || isRange(argument) {
			elements = heap.keep(try reify(argument))
		} else if heap.isList(argument) {
			elements = heap.keep(try wholeList(of: argument))
		} else {
			listPush(list, argument)
			return
		}
		var index = 0
		// Counted anew on every turn: adding to a list can collect.
		while index < heap.listCount(elements.ref) {
			let slot = heap.listSlot(elements.ref, Int64(index))
			index += 1
			if slot.isAbsent {
				listPush(list, .object(core.anyObject))
			} else {
				let element = heap.keep(slot)
				try keepFlattened(element, into: list, depth: depth + 1)
			}
		}
	}

	// The single argument of `+@a`: when it can be walked and stands
	// outside of a container, its elements are added to the array, each
	// as one element, and the result is true. Otherwise nothing is added.
	// Both values lie in rooted memory.
	mutating func collectElements(of single: Value, into array: Value) throws(Raise) -> Bool {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var elements = Value.absent
		if single.isContainer {
			// An item is one thing, whatever it holds.
			return false
		} else if try slurpLazily(single, into: array) {
			// Values without an end are not read: the array has them as
			// its pending part.
			return true
		} else if isSeq(single) || isRange(single) {
			// The values of a sequence are kept: see `slurpLazily`.
			try keepSeq(single)
			elements = heap.keep(try reify(single))
		} else if heap.isHash(single) {
			elements = heap.keep(hashPairs(single.ref))
		} else if heap.isList(single) {
			// All of them: a part not computed yet is computed here.
			elements = heap.keep(try wholeList(of: single))
		} else {
			return false
		}
		var index = 0
		while index < heap.listCount(elements.ref) {
			let element = heap.elementValue(elements.ref, Int64(index))
			let holder = heap.keep(
				makeItemHolder(element.isAbsent ? holeValue(of: elements.ref, otherwise: .object(core.anyObject)) : element))
			listPush(array, holder)
			index += 1
		}
		return true
	}

	// What a parameter of a loop's block that collects arguments holds in
	// one turn. `how` is the raw value of `ParameterInfo.Slurp`; the
	// element of the turn is collected by the same rule as the arguments
	// of a call that passes it alone. Without an element the array is
	// empty: the parameters in front took the elements of the turn.
	// `element` lies in rooted memory.
	mutating func collectLoopElement(_ element: Value, how: UInt8) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let array = heap.keep(makeArray())
		if element.isAbsent {
			return array
		}
		if how == ParameterInfo.Slurp.flattening.rawValue {
			let argument = withoutSlipHolder(element)
			if try !slurpLazily(argument, into: array) {
				try slurp(argument, into: array)
			}
			return array
		}
		if how == ParameterInfo.Slurp.singleArgument.rawValue, try collectElements(of: element, into: array) {
			return array
		}
		collect(element, into: array)
		return array
	}

	// Adds an argument to a slurpy array. A positional value outside of a
	// container gives its elements, each by the same rule, and so do a
	// `Seq` and a `Range`, which are read to their end here; a hash
	// outside of a container gives its pairs; everything else, a list held
	// in a container included, is one element. `argument` lies in rooted
	// memory, `array` too.
	mutating func slurp(_ argument: Value, into array: Value) throws(Raise) {
		if !argument.isContainer && (heap.isList(argument) || isSeq(argument) || isRange(argument)) {
			// A list among the elements is slurped in its place: one
			// level of the native stack for each level of the nesting.
			try requireNativeStack()
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			// The values of a sequence are kept: see `slurpLazily`.
			try keepSeq(argument)
			// Every element, or a refusal: nothing is left out silently.
			let elements = heap.keep(try wholeList(of: argument))
			var index = 0
			while index < heap.listCount(elements.ref) {
				let element = heap.elementValue(elements.ref, Int64(index))
				// The element is held while the ones nested in it are
				// read: reading may run code that changes the list.
				let inner = heap.openScope()
				defer { heap.closeScope(inner) }
				let held = heap.keep(element.isAbsent ? holeValue(of: elements.ref, otherwise: .object(core.anyObject)) : element)
				try slurp(held, into: array)
				index += 1
			}
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if !argument.isContainer && heap.isHash(argument) {
			let pairs = heap.keep(hashPairs(argument.ref))
			var index = 0
			while index < heap.listCount(pairs.ref) {
				let holder = heap.keep(makeItemHolder(heap.listSlot(pairs.ref, Int64(index))))
				listPush(array, holder)
				index += 1
			}
			return
		}
		let holder = heap.keep(makeItemHolder(argument))
		listPush(array, holder)
	}

	// A plain container holding a value, for a value that has to pass as
	// one element where a bare one would be taken apart. `value` lies in
	// rooted memory.
	mutating func makeItemHolder(_ value: Value) -> Value {
		let container = makeScalar(descriptor: core.defaultDescriptor)
		heap.setField(container.ref, ScalarLayout.value, heap.decont(value))
		return container
	}

	// `*%h`: a new hash of the named arguments no parameter asked for,
	// each as it was passed. An argument passed in a container keeps it:
	// the hash shares the element with whoever passed it. One passed as a
	// value is that value, in no container: it reads as what it is, and
	// there is nothing to assign to. A key added later is an element like
	// that of any hash.
	//
	// `slot` is the parameter. One declared `is copy` shares nothing: every
	// element is a container of its own with the value passed. That is
	// read from the description of the parameter, which only this way of
	// binding looks at.
	mutating func slurpNamed(_ arguments: CallArguments, declaredBy info: UnsafeMutablePointer<CodePayload>, slot: Int) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let hash = heap.keep(makeHash())
		guard let names = arguments.names, let named = arguments.named else {
			return hash
		}
		let described = info.pointee.owner.parameters
		let copies = slot < described.count && described[slot].isCopy
		var index = 0
		while index < arguments.namedCount {
			if !isDeclaredName(arguments, index, info, before: slot) {
				var element = named[index]
				if copies {
					element = heap.keep(makeItemHolder(element))
				}
				// A name passed twice replaces the element: the last wins.
				hashBind(hash.ref, key: symbols.name(of: Symbol(id: names[index])), element)
			}
			index += 1
		}
		return hash
	}

	// MARK: The record of a call

	// Records the arguments of a call, for the `{*}` of the `proto` that
	// is about to run.
	mutating func makeCallRecord(_ arguments: CallArguments, dispatcher: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(dispatcher)
		let record = heap.allocate(type: .storage, fieldCount: CallRecordLayout.fieldCount)
		heap.protect(.object(record))
		heap.setField(record, CallRecordLayout.dispatcher, dispatcher)

		let positional = makeEmptyList(type: .list, capacity: arguments.positionalCount)
		heap.setField(record, CallRecordLayout.positional, positional)
		var index = 0
		while index < arguments.positionalCount {
			listPush(positional, arguments.positional[index])
			index += 1
		}

		let named = makeEmptyList(type: .list, capacity: arguments.namedCount)
		heap.setField(record, CallRecordLayout.named, named)
		var bytes: [UInt8] = []
		if let names = arguments.names, let values = arguments.named {
			index = 0
			while index < arguments.namedCount {
				listPush(named, values[index])
				withUnsafeBytes(of: names[index]) { bytes.append(contentsOf: $0) }
				index += 1
			}
		}
		let cell = heap.makeBytes(bytes)
		heap.setField(record, CallRecordLayout.names, .object(cell))
		return .object(record)
	}

	// The record a constrained `multi` candidate is given: the arguments of
	// the call, the dispatcher, and the rest of the plan behind the
	// candidate. `chooser` is the dispatcher that has just chosen the
	// candidate, whose candidates are then walked once more to find what
	// follows it; `previous` is the record of the candidate that declined
	// the call and handed it on, or of the call that went on to this one,
	// whose rest has been taken up by one. `callee` is the candidate, the
	// routine the record says its frame is a call of.
	//
	// The rest is every candidate behind this one that takes the
	// arguments, not only those a candidate that declines hands the call
	// on to: a candidate that takes the call can still go on to the ones
	// behind it (`callsame`).
	//
	// With both, the candidate was chosen by a dispatcher that is itself a
	// step of another call (a `multi` used as a wrapper, the `proto` a
	// wrapper went on to): what is left of that call follows the
	// candidates, as `outer`. A `previous` that holds wrappers is a step
	// through the wrappers of a routine (`Wrapping.swift`): the record of
	// a wrapper is that step itself, and the record of the routine, once
	// the wrappers are behind, is what the routine would have had.
	mutating func makeCandidateRecord(_ arguments: CallArguments, of code: ObjRef, callee: Value, chooser: Value, previous: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let record = heap.keep(makeCallRecord(arguments, dispatcher: .absent))
		heap.setField(record.ref, CallRecordLayout.callee, callee)
		if previous.isObject {
			// A call that named a class keeps to the order of that class
			// in every routine it goes on to.
			let place = heap.field(previous.ref, CallRecordLayout.methodNext)
			if place.isInt, place.intValue >> DeferralSupport.qualifierShift > 0 {
				heap.setField(record.ref, CallRecordLayout.methodNext, place)
			}
		}
		if chooser.isObject {
			heap.setField(record.ref, CallRecordLayout.dispatcher, chooser)
			let cell = heap.makeBytes(candidatesBehind(code, of: chooser.ref, arguments))
			heap.setField(record.ref, CallRecordLayout.remaining, .object(cell))
			if previous.isObject {
				heap.setField(record.ref, CallRecordLayout.outer, previous)
			}
			return record
		}
		// `previous` alone.
		let steps = heap.field(previous.ref, CallRecordLayout.wrappers).isObject
		let remaining = heap.field(previous.ref, CallRecordLayout.remaining)
		heap.setField(record.ref, CallRecordLayout.dispatcher, heap.field(previous.ref, CallRecordLayout.dispatcher))
		heap.setField(record.ref, CallRecordLayout.outer, heap.field(previous.ref, CallRecordLayout.outer))
		if steps {
			// The candidates left are those behind the wrapped routine,
			// which is not among them.
			heap.setField(record.ref, CallRecordLayout.remaining, remaining)
			heap.setField(record.ref, CallRecordLayout.methodNext, heap.field(previous.ref, CallRecordLayout.methodNext))
			let left = heap.field(previous.ref, CallRecordLayout.wrapNext)
			if left.isInt && left.intValue >= 0 {
				// A wrapper: its frame is a step of the call of the
				// routine it wraps.
				heap.setField(record.ref, CallRecordLayout.callee, heap.field(previous.ref, CallRecordLayout.callee))
				heap.setField(record.ref, CallRecordLayout.wrappers, heap.field(previous.ref, CallRecordLayout.wrappers))
				heap.setField(record.ref, CallRecordLayout.wrapNext, left)
			}
			return record
		}
		if remaining.isObject {
			// The first of the candidates left is this one.
			var rest: [UInt8] = []
			for number in planIndices(remaining.ref).dropFirst() {
				withUnsafeBytes(of: number) { rest.append(contentsOf: $0) }
			}
			let cell = heap.makeBytes(rest)
			heap.setField(record.ref, CallRecordLayout.remaining, .object(cell))
		}
		return record
	}

	// The slots of a list as a row of values. A list that never held an
	// element has no storage; its row is empty, and the pointer is only
	// there to be one.
	func listElements(_ list: ObjRef) -> UnsafePointer<Value> {
		let storage = heap.field(list, ListLayout.storage)
		return storage.isObject ? heap.fields(of: storage.ref) : UnsafePointer(task.pointee.registers)
	}

	// The arguments a record holds. They stay valid as long as the record
	// is alive and nothing is added to its lists, which nothing ever is.
	func callArguments(of record: ObjRef) -> CallArguments {
		let positional = heap.field(record, CallRecordLayout.positional).ref
		let named = heap.field(record, CallRecordLayout.named).ref
		let names = heap.bytes(of: heap.field(record, CallRecordLayout.names).ref)
		return CallArguments(
			positional: listElements(positional),
			positionalCount: heap.listCount(positional),
			names: names.baseAddress?.assumingMemoryBound(to: UInt32.self),
			named: listElements(named),
			namedCount: heap.listCount(named)
		)
	}

	@inline(never)
	mutating func noDispatcher(_ name: String) -> Raise {
		raise(
			.noDispatcher,
			"\(name) is not in the dynamic scope of a dispatcher",
			fields: [FaultField("redispatcher", .string(name))]
		)
	}

	// MARK: Control instructions

	// Carries out the control instruction in front of `pc`, in the topmost
	// frame, whose registers start at `regs`. `floor` is the frame the
	// loop was entered for.
	//
	// Returns the instruction the loop goes on with, in the frame that is
	// the topmost afterwards. When the frame the loop was entered for has
	// returned, there is none: `returnEndedLoop` is set and the function
	// throws, with no failure pending.
	@inline(never)
	mutating func executeControl(
		_ task: UnsafeMutablePointer<VMTask>,
		_ pc: UnsafePointer<UInt64>
	) throws(Raise) -> UnsafePointer<UInt64> {
		// The registers of the running frame, and the frame the loop was
		// entered for, are found here rather than handed in: the loop then
		// keeps nothing alive for this function.
		let top = task.pointee.frameCount - 1
		let regs = task.pointee.registers + Int(task.pointee.frames[top].base)
		let word = (pc - 1).pointee
		let a = Instruction.a(word)
		guard let operation = ControlOpcode(rawValue: Instruction.controlOpcode(word)) else {
			throw fail(.invalidOperand, "The code holds a control instruction that does not exist")
		}
		switch operation {
		case .jumpIfPresent:
			return regs[a].isAbsent ? pc : pc + Instruction.signedWide(word)

		case .definedness:
			let value = regs[Instruction.b(word)]
			// Numbers held in the value itself are always defined.
			if value.isInt || value.isNum {
				regs[a] = .bool(true)
				return pc
			}
			let content = heap.decont(value)
			// A class with a method `defined` written in the language
			// answers through it; no program that declares none gets
			// past the count.
			if classSupport.definedMethodCount != 0 && hasDefinedMethod(content) {
				regs[a] = .absent
				return pc
			}
			// A `Slip` without elements stands for no value at all.
			let isEmptySlip = heap.isSlip(content) && heap.reifiedCount(content.ref) == 0 && !isLazyList(content)
			regs[a] = .bool(heap.isDefined(content) && !isEmptySlip)
			return pc

		case .jumpIfSunk:
			let value = regs[a]
			// Numbers held in the value itself are neither. An undefined
			// value may be a failure, also in a container; a sequence
			// held in a container is an item nobody walks.
			if value.isInt || value.isNum || (heap.isDefined(value) && !isSeq(value)) {
				// An object whose class has a method `sink` of its own
				// is asked; no program that declares none gets past the
				// count.
				if classSupport.sinkMethodCount != 0 && hasSinkMethod(value) {
					return pc
				}
				return pc + Instruction.signedWide(word)
			}
			return pc

		case .selfItem:
			let given = regs[Instruction.b(word)]
			// A container is the item already, and stays the one the
			// method gave; nearly every other value is its own item.
			if given.isContainer || !heap.needsItemCare(given) {
				regs[a] = given
				return pc
			}
			// The value stays in its register over the allocation.
			regs[a] = try makeItem(given, holding: given, mode: ItemMode.always)
			return pc

		case .callWith:
			let record = task.pointee.frames[task.pointee.frameCount - 1]
			let site = record.constants[Instruction.wide(word)]
			return try callWith(task, base: (regs - task.pointee.registers) + a + 1, site: site.ref, returnPC: pc)

		case .deferredEntry:
			return try enterDeferred(task, pc, result: a)

		case .dispatch:
			let record = regs[Instruction.b(word)]
			let running = task.pointee.frames[task.pointee.frameCount - 1].callee
			guard record.isObject, heap.typeID(of: record) == .storage,
				Int(heap.header(of: record.ref).fieldCount) == CallRecordLayout.fieldCount,
				heap.isDispatcher(heap.field(record.ref, CallRecordLayout.dispatcher))
			else {
				throw noDispatcher(heap.name(ofCode: heap.codeObject(of: running)))
			}
			// The record lies in a register of the running frame, so the
			// dispatcher, its candidates and the arguments stay alive.
			let dispatcher = heap.field(record.ref, CallRecordLayout.dispatcher).ref
			let arguments = callArguments(of: record.ref)
			let base = (regs - task.pointee.registers) + a + 1
			if heap.field(record.ref, CallRecordLayout.remaining).isObject {
				// A candidate that declined its call hands it on to the
				// next one of the plan.
				let next = try nextCandidate(ofRecord: record.ref)
				return try enterFrameContinuing(
					task,
					.object(next),
					arguments,
					base: base,
					resultSlot: base - 1,
					returnPC: pc,
					chosenBy: .absent,
					previous: record
				)
			}
			let candidate = try chooseCandidate(dispatcher, arguments)
			return try enterFrameContinuing(
				task,
				.object(candidate),
				arguments,
				base: base,
				resultSlot: base - 1,
				returnPC: pc,
				chosenBy: .object(dispatcher),
				previous: heap.field(record.ref, CallRecordLayout.outer)
			)

		case .returnFrom:
			// The frame a loop was entered for is the nearest one, from
			// the top down, that has no address to return to.
			var floor = top
			while floor > 0 && task.pointee.frames[floor].returnPC != nil {
				floor -= 1
			}
			guard let next = try returnFrom(task, token: regs[Instruction.b(word)], value: regs[a], floor: floor, pc) else {
				returnEndedLoop = true
				throw Raise()
			}
			return next

		case .endHandler:
			return try endHandler(task, handled: regs[a] == .bool(true), pc)

		case .leaveTo:
			return try leaveScopes(task, pc, to: pc + Instruction.signedWide(word))

		case .leaveReturn:
			// What `ret` does, after the leave actions of the frame.
			guard let next = try completeReturn(task, to: top, regs[a], floor: loopFloor(task), pc) else {
				returnEndedLoop = true
				throw Raise()
			}
			return next

		case .endLeave:
			return try endLeaveAction(task)
		}
	}

	// A call with arguments passed by name or flattened. The callee is in
	// the register in front of `base`, the argument registers follow, and
	// `site` says how to read them.
	mutating func callWith(
		_ task: UnsafeMutablePointer<VMTask>,
		base: Int,
		site: ObjRef,
		returnPC: UnsafePointer<UInt64>
	) throws(Raise) -> UnsafePointer<UInt64> {
		let registers = task.pointee.registers
		var callee = heap.decont(registers[base - 1])
		guard let words = heap.bytes(of: site).baseAddress?.assumingMemoryBound(to: UInt32.self) else {
			throw fail(.invalidOperand, "A call site without a description")
		}
		// The native function to call, when the callee turns out to be one.
		var native: NativeID? = nil
		// The method to call on each value of the invocant, when that is a
		// junction without such a method.
		var threaded: Symbol? = nil
		let ofMethod = words[0] & CallSite.calleeIsMethodName != 0
		if words[0] & (CallSite.calleeIsMethodName | CallSite.calleeIsNative) != 0 {
			guard callee.isInt, let number = UInt32(exactly: callee.intValue) else {
				throw fail(.invalidOperand, "A call site whose callee is not what it describes")
			}
			if words[0] & CallSite.calleeIsNative != 0 {
				native = NativeID(raw: number)
			} else {
				// The invocant is the first argument register, flattened
				// arguments or not, and holds no container.
				let name = Symbol(id: number)
				let entry = findMethod(name, on: registers[base])
				if threadsOverInvocant(entry, heap.decont(registers[base])) {
					threaded = name
				} else {
					switch entry.kind {
					case .code:
						callee = .object(entry.code)
						registers[base - 1] = callee
					case .native:
						native = entry.native
					case .absent:
						// `handles *` or `FALLBACK` of a class of the
						// invocant, called with the arguments as they are.
						guard let answer = try answerForMissing(name, on: heap.decont(registers[base])) else {
							throw methodNotFound(name, heap.decont(registers[base]))
						}
						callee = answer
						registers[base - 1] = callee
					}
				}
			}
		}
		if words[0] & CallSite.flattens == 0 {
			// The arguments are read where they lie: the positional ones
			// first, the named ones after them.
			let positionalCount = Int(words[1])
			let arguments = CallArguments(
				positional: UnsafePointer(registers + base),
				positionalCount: positionalCount,
				names: words + 3,
				named: UnsafePointer(registers + base + positionalCount),
				namedCount: Int(words[2])
			)
			if let threaded {
				let rest = CallArguments(
					positional: arguments.positional + 1,
					positionalCount: positionalCount - 1,
					names: arguments.names,
					named: arguments.named,
					namedCount: arguments.namedCount
				)
				return try enterMethodThreaded(
					task, threaded, invocant: registers[base], rest, base: base, resultSlot: base - 1, returnPC: returnPC)
			}
			if let native {
				// No frame: the result is there when the function returns,
				// and the caller goes on.
				registers[base - 1] = try callNativeThreading(native, with: arguments, ofMethod: ofMethod)
				return returnPC
			}
			return try enterFrameBinding(task, callee, arguments, base: base, resultSlot: base - 1, returnPC: returnPC)
		}

		// How many arguments there are is known only now. They are
		// gathered in two lists, which keep them alive and give them a
		// place to be read from while the registers are being filled.
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let count = Int(words[1])
		let positional = heap.keep(makeEmptyList(type: .list, capacity: count))
		let named = heap.keep(makeEmptyList(type: .list, capacity: 4))
		var names: [UInt32] = []
		var slot = 0
		while slot < count {
			let argument = registers[base + slot]
			let kind = words[3 + 2 * slot]
			if kind == CallSite.positional {
				listPush(positional, argument)
			} else if kind == CallSite.named {
				names.append(words[4 + 2 * slot])
				listPush(named, argument)
			} else {
				try flatten(argument, positional, named, &names)
			}
			slot += 1
		}
		let nameMemory = UnsafeMutablePointer<UInt32>.allocate(capacity: max(names.count, 1))
		defer { nameMemory.deallocate() }
		for (index, name) in names.enumerated() {
			nameMemory[index] = name
		}
		let arguments = CallArguments(
			positional: listElements(positional.ref),
			positionalCount: heap.listCount(positional.ref),
			names: UnsafePointer(nameMemory),
			named: listElements(named.ref),
			namedCount: names.count
		)
		if let threaded, arguments.positionalCount > 0 {
			// The invocant is the first of the gathered arguments.
			let rest = CallArguments(
				positional: arguments.positional + 1,
				positionalCount: arguments.positionalCount - 1,
				names: arguments.names,
				named: arguments.named,
				namedCount: arguments.namedCount
			)
			return try enterMethodThreaded(
				task, threaded, invocant: arguments.positional[0], rest, base: base, resultSlot: base - 1, returnPC: returnPC)
		}
		if let native {
			var direct = arguments
			if direct.positionalCount == 0 {
				// A list without elements has no storage of its own. The
				// argument registers of the call give the call an address
				// that is its alone.
				direct.positional = UnsafePointer(registers + base)
			}
			registers[base - 1] = try callNativeThreading(native, with: direct, ofMethod: ofMethod)
			return returnPC
		}
		return try enterFrameBinding(task, callee, arguments, base: base, resultSlot: base - 1, returnPC: returnPC)
	}

	// An argument written with `|`: a positional object, a `Seq` and a
	// range give their elements
	// as positional arguments, as they are, without looking into them; a
	// hash gives its entries, and a pair itself, as named arguments;
	// anything else is one positional argument. A container is read first,
	// so a list held in a scalar is taken apart too.
	mutating func flatten(_ argument: Value, _ positional: Value, _ named: Value, _ names: inout [UInt32]) throws(Raise) {
		// A `Capture` among the arguments of a `Capture` comes back
		// here: one level of the native stack for each.
		try requireNativeStack()
		let value = heap.decont(argument)
		if heap.isList(value) {
			if isLazyList(value) {
				// Every element is an argument: all of them, or a refusal.
				_ = try wholeList(of: value)
			}
			var index = 0
			while index < heap.listCount(value.ref) {
				let element = heap.elementValue(value.ref, Int64(index))
				listPush(positional, element.isAbsent ? holeValue(of: value.ref, otherwise: .object(core.anyObject)) : element)
				index += 1
			}
			return
		}
		if isSeq(value) || isRange(value) {
			// Values that are produced on demand are arguments one by one
			// as well: all of them, by the rule of a list with a part
			// still to come. The list of them is a positional object that
			// is whole, and goes the way above.
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			try flatten(heap.keep(try wholeList(of: value)), positional, named, &names)
			return
		}
		if heap.isHash(value) {
			// A hash that keeps its keys as objects stores each under its
			// identity; the name of the argument is the text of the key
			// the program gave.
			let keepsObjects = isObjectHash(value.ref)
			var entry = 0
			while entry < heap.hashEntryCount(value.ref) {
				let key = heap.hashEntryKey(value.ref, entry)
				if !key.isAbsent {
					var name = heap.string(of: key)
					if keepsObjects {
						// The text may be the answer of a method, which
						// can change the hash: the entry is read again
						// behind it, and one that is gone is passed over.
						name = try hashKey(hashKeyObject(value.ref, entry))
						if entry >= heap.hashEntryCount(value.ref) || heap.hashEntryKey(value.ref, entry).isAbsent {
							entry += 1
							continue
						}
					}
					names.append(symbols.intern(name).id)
					listPush(named, heap.hashEntrySlot(value.ref, entry))
				}
				entry += 1
			}
			return
		}
		if heap.isPair(value) {
			let key = try hashKey(heap.pairKey(value.ref))
			names.append(symbols.intern(key).id)
			listPush(named, heap.pairValue(value.ref))
			return
		}
		if value.isObject, heap.typeID(of: value) == .storage,
			Int(heap.header(of: value.ref).fieldCount) == CallRecordLayout.fieldCount
		{
			// The record of a call's arguments, which only code of the
			// runtime's own holds (the value of a built-in routine):
			// every argument goes on as it was passed, its container
			// included, the named ones under their names.
			let recorded = callArguments(of: value.ref)
			var index = 0
			while index < recorded.positionalCount {
				listPush(positional, recorded.positional[index])
				index += 1
			}
			if let recordedNames = recorded.names, let recordedValues = recorded.named {
				index = 0
				while index < recorded.namedCount {
					names.append(recordedNames[index])
					listPush(named, recordedValues[index])
					index += 1
				}
			}
			return
		}
		if isCapture(value) {
			// The arguments a capture keeps go where they came from.
			try flatten(heap.field(value.ref, CaptureObjectLayout.positional), positional, named, &names)
			try flatten(heap.field(value.ref, CaptureObjectLayout.named), positional, named, &names)
			return
		}
		listPush(positional, value)
	}

	// MARK: return from a nested block

	// Tells whether the frame at `depth` is the activation a token stands
	// for: whether its code keeps a token, and the one in its register is
	// this one.
	//
	// A whole number in the place of a token names the frame by its place
	// among the frames: the return of `&return` called as a value, which
	// ends a routine that made no token for it. The frames above that one
	// are given up on the way and none is added, so the number means the
	// same frame until the return arrives.
	// Tells whether a frame of a task that waits for a value of the
	// producer `task` runs for, directly or through other producers,
	// holds the token of a routine.
	func heldByConsumer(_ token: Value, of task: UnsafeMutablePointer<VMTask>) -> Bool {
		guard token.isContainer else {
			return false
		}
		var waiting = task.pointee.consumer
		while let current = waiting {
			var depth = current.pointee.frameCount - 1
			while depth >= 0 {
				if frameHolds(token, current, at: depth) {
					return true
				}
				depth -= 1
			}
			waiting = current.pointee.consumer
		}
		return false
	}

	func frameHolds(_ token: Value, _ task: UnsafeMutablePointer<VMTask>, at depth: Int) -> Bool {
		if token.isInt {
			return Int(token.intValue) == depth
		}
		let record = task.pointee.frames[depth]
		let register = heap.codePayload(heap.codeObject(of: record.callee)).pointee.returnRegister
		return register >= 0 && task.pointee.registers[Int(record.base) + Int(register)] == token
	}

	// `return` in a block nested in its routine: ends the frame of the
	// routine, which is the frame that holds the token the block captured,
	// together with every frame above it.
	//
	// The frame is looked for among all the frames alive. When it is one
	// of the frames of the running loop, it is ended here. When it lies
	// further down, native code is in between; the return then travels the
	// way a failure does, as a `Raise` that no handler takes, and every
	// loop on the way looks for the frame among its own (`findHandler`).
	// When no frame holds the token, the routine has returned already, and
	// that is the failure.
	//
	// A handler block that takes control exceptions (`CONTROL`), in a
	// frame of the running loop between here and the routine, sees the
	// return first: the return is then thrown as a control exception, and
	// goes on to its routine when no such block takes it
	// (`carryOnReturn`). `pc` is the position of the topmost frame.
	mutating func returnFrom(
		_ task: UnsafeMutablePointer<VMTask>,
		token: Value,
		value: Value,
		floor: Int,
		_ pc: UnsafePointer<UInt64>
	) throws(Raise) -> UnsafePointer<UInt64>? {
		if token.isContainer
			&& searchHandlers(
				task,
				pc,
				floor: floor,
				from: task.pointee.frameCount - 1,
				0,
				category: ExceptionCategories.return.rawValue,
				label: .absent,
				stoppingAt: token
			) != nil
		{
			// Both lie in registers until the cell holds them, and the
			// cell is rooted as soon as it exists.
			let cell = heap.allocate(type: .storage, fieldCount: 2)
			heap.setField(cell, 0, token)
			heap.setField(cell, 1, value)
			throw raiseControl(.return, payload: .object(cell))
		}
		return try performReturn(task, token: token, value: value, floor: floor, pc)
	}

	// The return itself, see `returnFrom`.
	mutating func performReturn(
		_ task: UnsafeMutablePointer<VMTask>,
		token: Value,
		value: Value,
		floor: Int,
		_ pc: UnsafePointer<UInt64>
	) throws(Raise) -> UnsafePointer<UInt64>? {
		var target = -1
		if token.isContainer {
			var depth = task.pointee.frameCount - 1
			while depth >= 0 {
				if frameHolds(token, task, at: depth) {
					target = depth
					break
				}
				depth -= 1
			}
		}
		if target < 0 && !heldByConsumer(token, of: task) {
			throw raise(
				.controlFlowReturn,
				"Attempt to return outside of immediately-enclosing Routine (i.e. `return` execution is outside the dynamic scope of the Routine where `return` was used)",
				fields: [FaultField("out-of-dynamic-scope", .boolean(true))]
			)
		}
		// A frame a running leave action was called above does not end
		// before the action has: such a return travels like one that aims
		// below the loop, and gets as far as the action. So does a return
		// out of a producer (a block of a lazy `map`, a `gather`) whose
		// routine waits in the task that asked for the value: the
		// producer ends, and the return goes on where that task stands.
		if target >= 0 && target >= floor && target > leaveBarrier(task, floor: floor) {
			return try completeReturn(task, to: target, value, floor: floor, pc)
		}
		// The token and the value travel in the slot of the pending
		// exception, in a cell of their own; both lie in rooted memory
		// until the cell holds them.
		let cell = heap.allocate(type: .storage, fieldCount: 2)
		heap.setField(cell, 0, token)
		heap.setField(cell, 1, value)
		clearPendingFailure()
		pendingFault = InternalFault(code: .exception, message: "A return is on its way to its routine", typeName: CoreControl.returnTypeName)
		heap.setPermanentRoot(core.pendingException, to: .object(cell))
		throw Raise()
	}

	// Ends the frame at `depth`, which belongs to the running loop, with a
	// value: what `ret` does in that frame, wherever the loop is. The
	// frames from the topmost down to that one are left first, each with
	// its leave actions; `pc` is the position of the topmost. Returns
	// where the caller of the frame goes on; nil when the frame is the one
	// the loop was entered for, whose caller is not in the loop.
	//
	// The leave actions run as frames of the loop (`continueUnwinding`),
	// so what is returned here can also be the first instruction of one of
	// them; the return then arrives once the last of them has ended.
	//
	// When a leave action failed, that failure is thrown in place of the
	// return, at the caller, and the result is what came of that. When
	// nothing in the loop takes it, or the caller is not in the loop, the
	// loop is told to give up (`searchIsOver`) by a throw.
	mutating func completeReturn(
		_ task: UnsafeMutablePointer<VMTask>,
		to depth: Int,
		_ value: Value,
		floor: Int,
		_ pc: UnsafePointer<UInt64>
	) throws(Raise) -> UnsafePointer<UInt64>? {
		let record = task.pointee.frames[depth]
		// The slot belongs to the caller, so the value is rooted there
		// while the leave actions run.
		task.pointee.registers[Int(record.resultSlot)] = value
		_ = beginUnwinding(task, .frameReturn, to: depth, from: pc, floor: floor)
		guard let next = continueUnwinding(task) else {
			searchIsOver = true
			throw Raise()
		}
		if next == Runtime.loopEnded {
			return nil
		}
		return next
	}

	// Where a return arrives: the caller of the frame that returned goes
	// on, or the loop ends when that caller is not in it. The result is as
	// that of `findHandler`.
	mutating func finishFrameReturn(_ task: UnsafeMutablePointer<VMTask>, _ unwinding: Unwinding) -> UnsafePointer<UInt64>? {
		let depth = Int(unwinding.count)
		let floor = Int(unwinding.floor)
		// The position the unwinding ends with is where the last frame it
		// gave up was called from.
		var caller: UnsafePointer<UInt64>? = nil
		if depth > floor {
			caller = unwinding.position
		}
		if caller != nil {
			task.pointee.top = Int(task.pointee.frames[depth - 1].limit)
		}
		if unwinding.failureCount > 0 || unwinding.exited != 0 {
			raiseUnwindingFailures(unwinding)
			guard let caller else {
				return nil
			}
			return throwAnew(task, at: caller, floor: floor)
		}
		return caller ?? Runtime.loopEnded
	}

	// True while a `return` is on its way out through native code: the
	// pending failure is then no exception, and no handler takes it.
	var returning: Bool {
		pendingFault?.typeName == CoreControl.returnTypeName
	}

	// A loop that was left with a `Raise` asks whether a return on its way
	// ends at one of its frames. If so the return is carried out: the
	// result is where the loop goes on, or nil with `returnEndedLoop` set
	// when the frame is the one the loop was entered for. Otherwise
	// nothing has changed, and the return travels on. `pc` is the position
	// of the topmost frame of the loop. Throws when a leave action of the
	// frames the return ends has failed, see `completeReturn`.
	mutating func finishPendingReturn(
		_ task: UnsafeMutablePointer<VMTask>,
		floor: Int,
		_ pc: UnsafePointer<UInt64>
	) throws(Raise) -> UnsafePointer<UInt64>? {
		let cell = heap.permanentRoot(core.pendingException)
		guard cell.isObject, heap.typeID(of: cell) == .storage else {
			return nil
		}
		let token = heap.field(cell.ref, 0)
		// Not a frame a running leave action was called above, see
		// `performReturn`.
		let lowest = max(floor, leaveBarrier(task, floor: floor) + 1)
		var depth = task.pointee.frameCount - 1
		while depth >= lowest {
			if frameHolds(token, task, at: depth) {
				let value = heap.field(cell.ref, 1)
				clearPendingFailure()
				if let next = try completeReturn(task, to: depth, value, floor: floor, pc) {
					return next
				}
				returnEndedLoop = true
				return nil
			}
			depth -= 1
		}
		return nil
	}

	// MARK: return and fail as values

	/// The name the routine behind `&return` is registered under. No call
	/// by name reaches it: `return` written as a call is an instruction.
	public static let returnValueRoutineName = "return to the nearest routine"

	/// The name the routine behind `&fail` is registered under.
	public static let failValueRoutineName = "fail from the nearest routine"

	/// `&return` and `&fail` as values a program can hold, pass on and
	/// call: code that, called with a value, ends the nearest routine on
	/// the stack of calls with it, whoever wrote the call. `fail` makes a
	/// `Failure` of what it is called with and returns that.
	///
	/// The native function behind such a value is registered when the
	/// value is first asked for, behind every function the runtime started
	/// with; the value is made once and kept.
	///
	/// - Parameter name: `return` or `fail`.
	/// - Returns: The value, a `Sub` of that name; `nil` for any other
	///   name.
	public mutating func controlRoutineValue(named name: String) -> Value? {
		let routine: String
		switch name {
		case "return":
			routine = Runtime.returnValueRoutineName
		case "fail":
			routine = Runtime.failValueRoutineName
		default:
			return nil
		}
		if let native = findRoutine(routine) {
			return callableValue(of: native, named: name)
		}
		let native: NativeID
		if name == "return" {
			native = registerRoutine(routine, CoreControl.returnAsValue)
		} else {
			native = registerRoutine(routine, CoreControl.failAsValue)
		}
		return callableValue(of: native, named: name)
	}

	// The frame of the nearest routine on the stack of calls, as its place
	// among the frames, or -1. `routine` is the name the native function
	// that asks is registered under: the frame of the code that stands for
	// that function as a value, through which it was called, is no routine
	// of the program and is passed over.
	func nearestRoutineFrame(calledAs routine: String) -> Int {
		var wrapper = ObjRef.null
		if let native = findRoutine(routine), let root = operatorValues[native.raw] {
			let value = heap.permanentRoot(root)
			if value.isObject {
				wrapper = heap.codeObject(of: value.ref)
			}
		}
		var depth = task.pointee.frameCount - 1
		while depth >= 0 {
			let code = heap.codeObject(of: task.pointee.frames[depth].callee)
			if code != wrapper && types.isSubtype(heap.closureType(of: code), of: .routine) {
				return depth
			}
			depth -= 1
		}
		return -1
	}

	// Sends a value on its way to the frame at `depth` as what that frame
	// returns: the return travels the way one from a nested block does
	// when native code lies in between (`performReturn`), and the loop
	// that owns the frame carries it out. `value` lies in rooted memory.
	// The result is thrown by the caller.
	mutating func returnToFrame(_ depth: Int, _ value: Value) -> Raise {
		let cell = heap.allocate(type: .storage, fieldCount: 2)
		heap.setField(cell, 0, .int(Int64(depth)))
		heap.setField(cell, 1, value)
		clearPendingFailure()
		pendingFault = InternalFault(code: .exception, message: "A return is on its way to its routine", typeName: CoreControl.returnTypeName)
		heap.setPermanentRoot(core.pendingException, to: .object(cell))
		return Raise()
	}

	/// Installs the native functions compiled code calls around calls and
	/// returns. Called once, when the runtime is created.
	mutating func installCoreControl() {
		// The classes are defined here, ahead of the other exception
		// classes, because their methods are.
		let typeCheck = defineExceptionType(.typeCheck)
		addMethod("expected", to: typeCheck, CoreControl.typeCheckExpected)
		addMethod("got", to: typeCheck, CoreControl.typeCheckGot)
		let concreteness = defineExceptionType(.invalidConcreteness)
		addMethod("expected", to: concreteness, CoreControl.typeCheckExpected)
		addMethod("got", to: concreteness, CoreControl.typeCheckGot)
		intrinsics.setProto = natives.register(name: "set-proto", CoreControl.setProto)
		intrinsics.noDispatcher = natives.register(name: "no-dispatcher", CoreControl.noDispatcher)
		intrinsics.returnOutside = natives.register(name: "return-outside", CoreControl.returnOutside)
		intrinsics.wrongElementCount = natives.register(name: "wrong-element-count", CoreControl.wrongElementCount)
		intrinsics.loopSlurpy = natives.register(name: "loop-slurpy", CoreControl.loopSlurpy)
		intrinsics.checkParameterType = natives.register(name: "check-parameter-type", CoreControl.checkParameterType)
	}
}
