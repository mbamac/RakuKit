// Wrappers of routines: `.wrap`, `.unwrap`, the handle and its `.restore`.
//
// A wrapped routine stays the object it is, so everything that holds it
// sees the wrapper. Two things change. The count of parameters the routine
// keeps for the short way into a frame becomes one no call can pass, so
// every call of it takes the long way; and the runtime keeps, beside the
// routine, the list of its wrappers, the one put on last at the end. The
// long way asks whether what it is about to enter is wrapped only while
// some routine is (`DeferralSupport.wrappedCount`).
//
// A call of a wrapped routine enters the wrapper put on last, with the
// arguments of the call. The record of that frame says which routine the
// call is of and how many wrappers are left behind it, which is how
// `callsame` in a wrapper finds the next wrapper and, behind the last, the
// routine itself (`Runtime.nextDeferral`). The list of wrappers is never
// changed, only replaced: a call in progress keeps the one it started
// with.
//
// A wrapper that keeps no record of its call (a block without a
// signature) is entered through the code a call goes on through, whose
// frame keeps the record for it.
//
// A built-in routine is a native function, which compiled code calls by
// its number without looking at the value of the routine. Wrapping one
// also puts a function of the runtime's own in the place of the native
// function: it calls the value of the routine, and so the wrappers. The
// function that was there gets a number of its own, and its value is what
// the wrappers reach in the end.

/// What the runtime keeps of one wrapped routine.
struct WrapEntry {
	// Permanent roots of the routine and of the list of its wrappers.
	var routine: RootIndex
	var wrappers: RootIndex
	// What the routine kept for the short way in before it was wrapped.
	var parameterCount: Int32
	// For a built-in routine: its number, the function that was there,
	// and a permanent root of the value that calls that function.
	var native: NativeID? = nil
	var original: NativeFunction? = nil
	var originalValue: RootIndex? = nil
}

/// Field indices of a `Routine::WrapHandle`.
enum WrapHandleLayout {
	static let routine = 0
	static let wrapper = 1
	static let fieldCount = 2
}

extension ExceptionName {
	/// `X::Routine::Unwrap`.
	public static let routineUnwrap = ExceptionName("X::Routine::Unwrap")
}

extension Runtime {
	/// The name of the type of the handles ``wrap(_:with:)`` returns.
	public static let wrapHandleTypeName = "Routine::WrapHandle"

	// MARK: Wrapping

	/// Puts a wrapper on top of the wrappers of a routine: from the next
	/// call on, a call of the routine runs the wrapper, which reaches the
	/// routine by going on (`callsame`). The routine stays the object it
	/// is; everything that holds it sees the wrapper.
	///
	/// - Parameters:
	///   - routine: A routine, a candidate of a `multi` or a dispatcher; a
	///     container is replaced by its content.
	///   - wrapper: Anything that can be called.
	/// - Returns: The handle that takes the wrapper off again, an object of
	///   type `Routine::WrapHandle`; not rooted.
	/// - Throws: ``Raise`` when either value is not what it has to be.
	public mutating func wrap(_ routine: Value, with wrapper: Value) throws(Raise) -> Value {
		let target = heap.decont(routine)
		let code = heap.decont(wrapper)
		guard heap.isInvocable(target) || heap.isDispatcher(target) else {
			throw fail(.invalidOperand, "Only a routine can be wrapped")
		}
		var callable = heap.isInvocable(code) || heap.isDispatcher(code)
		if !callable && code.isObject && heap.isDefined(code) {
			callable = findMethod(classSupport.callMe, on: code).kind != .absent
		}
		guard callable else {
			throw raise(
				ExceptionName("X::TypeCheck::Binding::Parameter"),
				"Type check failed in binding to parameter '&wrapper'; expected Callable but got \(describeForMessage(code))"
			)
		}
		guard let handleType = findType(named: Runtime.wrapHandleTypeName) else {
			throw fail(.invalidOperand, "The type of wrap handles is missing")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(target)
		heap.protect(code)
		let key = target.ref.index
		// The list of wrappers is made anew: a call in progress keeps the
		// one it started with.
		var old = Value.absent
		if let entry = deferralSupport.wrapped[key] {
			old = heap.permanentRoot(entry.wrappers)
		}
		let count = old.isObject ? heap.listCount(old.ref) : 0
		let list = heap.keep(makeEmptyList(type: .list, capacity: count + 1))
		var index = 0
		while index < count {
			listPush(list, heap.listSlot(old.ref, Int64(index)))
			index += 1
		}
		listPush(list, code)
		if let entry = deferralSupport.wrapped[key] {
			heap.setPermanentRoot(entry.wrappers, to: list)
		} else {
			var entry = WrapEntry(
				routine: heap.addPermanentRoot(target),
				wrappers: heap.addPermanentRoot(list),
				parameterCount: -1
			)
			if heap.isInvocable(target) {
				// No call takes the short way into the routine from here
				// on.
				let own = heap.payloadPointer(target.ref)
				entry.parameterCount = own.load(fromByteOffset: 20, as: Int32.self)
				own.storeBytes(of: Int32(-1), toByteOffset: 20, as: Int32.self)
			}
			deferralSupport.wrapped[key] = entry
			deferralSupport.wrappedCount = deferralSupport.wrapped.count
			try wrapNative(of: target)
		}
		let handle = heap.allocate(type: handleType, fieldCount: WrapHandleLayout.fieldCount)
		heap.setField(handle, WrapHandleLayout.routine, target)
		heap.setField(handle, WrapHandleLayout.wrapper, code)
		return .object(handle)
	}

	/// Takes the wrapper a handle stands for off its routine. Of a wrapper
	/// that was put on the routine more than once, the one put on last
	/// goes.
	///
	/// - Parameter handle: What ``wrap(_:with:)`` returned.
	/// - Returns: `false` when no wrapper of the handle is on the routine
	///   any more.
	/// - Throws: ``Raise`` of class `X::Routine::Unwrap` when `handle` is
	///   no handle.
	public mutating func restoreWrap(_ handle: Value) throws(Raise) -> Bool {
		let value = heap.decont(handle)
		guard let handleType = findType(named: Runtime.wrapHandleTypeName), value.isObject, heap.isDefined(value),
			heap.typeID(of: value) == handleType
		else {
			throw raise(.routineUnwrap, "Cannot unwrap routine: invalid wrap handle")
		}
		// A handle is good for as long as its wrapper is on the routine:
		// two handles of one wrapper put on twice are the same handle.
		let target = heap.field(value.ref, WrapHandleLayout.routine)
		let wrapper = heap.field(value.ref, WrapHandleLayout.wrapper)
		guard target.isObject, let entry = deferralSupport.wrapped[target.ref.index] else {
			return false
		}
		let old = heap.permanentRoot(entry.wrappers)
		let count = old.isObject ? heap.listCount(old.ref) : 0
		var found = -1
		var index = count - 1
		while index >= 0 {
			if heap.listSlot(old.ref, Int64(index)) == wrapper {
				found = index
				break
			}
			index -= 1
		}
		guard found >= 0 else {
			return false
		}
		if count == 1 {
			// The routine is what it was.
			if heap.isInvocable(target) {
				heap.payloadPointer(target.ref).storeBytes(of: entry.parameterCount, toByteOffset: 20, as: Int32.self)
			}
			if let native = entry.native, let original = entry.original {
				natives.functions[Int(native.raw)] = original
				deferralSupport.wrappedNatives[native.raw] = nil
			}
			heap.removePermanentRoot(entry.routine)
			heap.removePermanentRoot(entry.wrappers)
			if let root = entry.originalValue {
				heap.removePermanentRoot(root)
			}
			deferralSupport.wrapped[target.ref.index] = nil
			deferralSupport.wrappedCount = deferralSupport.wrapped.count
			return true
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let list = heap.keep(makeEmptyList(type: .list, capacity: count - 1))
		index = 0
		while index < count {
			if index != found {
				listPush(list, heap.listSlot(old.ref, Int64(index)))
			}
			index += 1
		}
		heap.setPermanentRoot(entry.wrappers, to: list)
		return true
	}

	/// Tells whether a routine has a wrapper at the moment.
	///
	/// - Parameter routine: Any value; a container is replaced by its
	///   content. A value that is no routine has none.
	public func isWrapped(_ routine: Value) -> Bool {
		let target = heap.decont(routine)
		return target.isObject && deferralSupport.wrapped[target.ref.index] != nil
	}

	// MARK: Built-in routines

	// A built-in routine that has just got its first wrapper: when
	// `target` is the value of a native function, a function of the
	// runtime's own takes the place of that function, so that a call by
	// the number of the function runs the wrappers too. The function that
	// was there is registered under a number of its own.
	mutating func wrapNative(of target: Value) throws(Raise) {
		var found: UInt32? = nil
		for (number, root) in operatorValues where heap.permanentRoot(root) == target {
			found = number
			break
		}
		guard let number = found, var entry = deferralSupport.wrapped[target.ref.index] else {
			return
		}
		let native = NativeID(raw: number)
		let original = natives.function(native)
		let name = heap.name(ofCode: heap.codeObject(of: target.ref))
		let kept = natives.register(name: "original of \(name)", original)
		guard let value = callableValue(of: kept, named: name) else {
			return
		}
		entry.native = native
		entry.original = original
		entry.originalValue = heap.addPermanentRoot(value)
		deferralSupport.wrapped[target.ref.index] = entry
		deferralSupport.wrappedNatives[number] = target.ref.index
		natives.functions[Int(number)] = { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try runtime.callWrappedNative(native, arguments)
		}
	}

	// What stands in the place of a wrapped native function: the call goes
	// to the value of the routine, which runs the wrappers.
	mutating func callWrappedNative(_ native: NativeID, _ arguments: Arguments) throws(Raise) -> Value {
		guard let key = deferralSupport.wrappedNatives[native.raw], let entry = deferralSupport.wrapped[key] else {
			throw fail(.invalidOperand, "A wrapped built-in routine lost its wrappers")
		}
		var positional: [Value] = []
		var index = 0
		while index < arguments.count {
			positional.append(arguments[index])
			index += 1
		}
		var named: [(name: String, value: Value)] = []
		if nativeNamed.count > 0, nativeNamed.owner == UnsafePointer(arguments.base), let names = nativeNamed.names,
			let values = nativeNamed.values
		{
			index = 0
			while index < nativeNamed.count {
				named.append((name: symbols.name(of: Symbol(id: names[index])), value: values[index]))
				index += 1
			}
		}
		let routine = heap.permanentRoot(entry.routine)
		return try call(routine, positional, named: named)
	}

	// What the wrappers of a routine reach behind the last of them: the
	// routine, or, for a built-in one, the value that calls the native
	// function that was there before the routine was wrapped.
	mutating func wrappedOriginal(_ routine: Value) -> Value {
		guard routine.isObject, let entry = deferralSupport.wrapped[routine.ref.index], let root = entry.originalValue else {
			return routine
		}
		return heap.permanentRoot(root)
	}

	// MARK: Entering a wrapped routine

	// Tells whether a call that is about to enter `target` runs its
	// wrappers first. `previous` is what the call goes on from, if
	// anything: a call that has the wrappers of `target` behind it enters
	// the routine itself.
	mutating func entersWrappers(_ target: Value, previous: Value) -> Bool {
		guard target.isObject, deferralSupport.wrapped[target.ref.index] != nil else {
			return false
		}
		if previous.isObject, heap.field(previous.ref, CallRecordLayout.wrappers).isObject,
			heap.field(previous.ref, CallRecordLayout.wrapNext) == .int(-1),
			heap.field(previous.ref, CallRecordLayout.callee) == target
		{
			return false
		}
		return true
	}

	// Enters the wrapper put on `target` last, in place of `target`, with
	// the arguments of the call. `chooser` and `previous` are what the
	// call of `target` was made with (`enterFrameWith`): what would have
	// followed `target` follows its wrappers and itself. Everything lies
	// in rooted memory.
	@inline(never)
	mutating func enterWrapped(
		_ task: UnsafeMutablePointer<VMTask>,
		_ target: Value,
		_ arguments: CallArguments,
		base: Int,
		resultSlot: Int,
		returnPC: UnsafePointer<UInt64>?,
		chooser: Value,
		previous: Value
	) throws(Raise) -> UnsafePointer<UInt64> {
		guard let entry = deferralSupport.wrapped[target.ref.index] else {
			throw fail(.invalidOperand, "A routine lost its wrappers while it was entered")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let wrappers = heap.keep(heap.permanentRoot(entry.wrappers))
		let count = heap.listCount(wrappers.ref)
		let state = heap.keep(.object(heap.allocate(type: .storage, fieldCount: CallRecordLayout.fieldCount)))
		heap.setField(state.ref, CallRecordLayout.callee, target)
		heap.setField(state.ref, CallRecordLayout.wrappers, wrappers)
		heap.setField(state.ref, CallRecordLayout.wrapNext, .int(Int64(count - 1)))
		if chooser.isObject {
			// A candidate: the candidates behind it follow.
			heap.setField(state.ref, CallRecordLayout.dispatcher, chooser)
			let cell = heap.makeBytes(candidatesBehind(heap.codeObject(of: target.ref), of: chooser.ref, arguments))
			heap.setField(state.ref, CallRecordLayout.remaining, .object(cell))
			if previous.isObject {
				heap.setField(state.ref, CallRecordLayout.outer, previous)
			}
		} else if previous.isObject {
			if heap.field(previous.ref, CallRecordLayout.wrappers).isObject {
				// The routine is itself a wrapper, or what a wrapper went
				// on to: the rest of that call follows.
				heap.setField(state.ref, CallRecordLayout.outer, previous)
			} else {
				// The first of the candidates left is the routine.
				let place = heap.field(previous.ref, CallRecordLayout.methodNext)
				if place.isInt, place.intValue >> DeferralSupport.qualifierShift > 0 {
					// A call that named a class keeps to its order.
					heap.setField(state.ref, CallRecordLayout.methodNext, place)
				}
				heap.setField(state.ref, CallRecordLayout.dispatcher, heap.field(previous.ref, CallRecordLayout.dispatcher))
				heap.setField(state.ref, CallRecordLayout.outer, heap.field(previous.ref, CallRecordLayout.outer))
				let remaining = heap.field(previous.ref, CallRecordLayout.remaining)
				if remaining.isObject {
					var rest: [UInt8] = []
					for number in planIndices(remaining.ref).dropFirst() {
						withUnsafeBytes(of: number) { rest.append(contentsOf: $0) }
					}
					let cell = heap.makeBytes(rest)
					heap.setField(state.ref, CallRecordLayout.remaining, .object(cell))
				}
			}
		}
		var wrapper = heap.listSlot(wrappers.ref, Int64(count - 1))
		if heap.isInvocable(wrapper), recordSlot(ofCode: heap.codeObject(of: wrapper.ref)) < 0 {
			// A wrapper that keeps no record of its call: the frame it is
			// entered through keeps it.
			wrapper = heap.keep(makeDeferredCallee(wrapper, state: .absent, record: .absent, invocant: .absent))
		}
		return try enterFrameContinuing(
			task,
			wrapper,
			arguments,
			base: base,
			resultSlot: resultSlot,
			returnPC: returnPC,
			chosenBy: .absent,
			previous: state
		)
	}

	// MARK: Installation

	/// Installs the type of wrap handles and the methods of wrapping.
	/// Called once, when the runtime is created, behind everything else.
	mutating func installCoreWrapping() {
		guard let handle = try? defineType(name: Runtime.wrapHandleTypeName, parents: [.any]) else {
			fatalError("RakuKit: the type of wrap handles cannot be defined")
		}
		addMethod("restore", to: handle, CoreWrapping.restore)
		addMethod("wrap", to: .routine, CoreWrapping.wrap)
		addMethod("unwrap", to: .routine, CoreWrapping.unwrap)
		addMethod("is-wrapped", to: .routine, CoreWrapping.isWrapped)
	}
}

enum CoreWrapping {
	// `$routine.wrap($wrapper)`: the handle.
	static func wrap(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 else {
			throw runtime.fail(
				.wrongArgumentCount,
				"Too \(arguments.count < 2 ? "few" : "many") positionals passed; expected 2 arguments but got \(arguments.count)")
		}
		return try runtime.wrap(arguments[0], with: arguments[1])
	}

	// `$routine.unwrap($handle)`: takes the wrapper of the handle off the
	// routine the handle was made for, whichever routine the method is
	// called on.
	static func unwrap(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 else {
			throw runtime.fail(
				.wrongArgumentCount,
				"Too \(arguments.count < 2 ? "few" : "many") positionals passed; expected 2 arguments but got \(arguments.count)")
		}
		guard try runtime.restoreWrap(arguments[1]) else {
			throw runtime.raise(.routineUnwrap, "Cannot unwrap routine: invalid wrap handle")
		}
		return runtime.emptyValue
	}

	// `$routine.is-wrapped`.
	static func isWrapped(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(runtime.isWrapped(arguments[0]))
	}

	// `$handle.restore`: whether the wrapper was still on.
	static func restore(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(try runtime.restoreWrap(arguments[0]))
	}
}
