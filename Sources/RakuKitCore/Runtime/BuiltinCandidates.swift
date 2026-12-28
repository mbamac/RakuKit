// The candidates of built-in routines, and how a `multi` of a program joins
// a routine of the library.
//
// A built-in routine is one native function, whatever it is called with. Its
// candidates are data given beside its registration
// (`describeRoutine(_:candidates:isComplete:)`): one row of parameters each.
// From them comes a dispatcher nobody sees, made the first time it is asked
// for: one candidate per row, code that binds the row and hands the
// arguments, as they were passed, to the native function.
//
// The rows seldom cover everything the function takes. Unless the
// description says that it is complete, the dispatcher has one more
// candidate, the routine itself as a value, which takes any call at all. It
// is no part of the order of the candidates: it comes behind every one of
// them, a tie among the described candidates alone is left to it, and it is
// not shown among the candidates. So a call no row covers reaches the native
// function as if nothing had been described.
//
// A `multi` a program declares under the name of a routine of the library
// starts from these candidates, the way an inner scope starts from the
// candidates of an outer one. A routine of the library that is no dispatcher
// and has no description is the candidate of last resort alone.

/// What a built-in routine written in Swift takes, candidate by candidate.
public struct RoutineCandidates: Sendable, Equatable {
	/// The candidates, in the order of declaration.
	public var signatures: [RoutineSignature]
	/// Whether the candidates are everything the routine takes: a call
	/// none of them accepts fails. Without it such a call goes to the
	/// native function.
	public var isComplete: Bool

	/// Describes the candidates of a routine.
	public init(signatures: [RoutineSignature], isComplete: Bool = false) {
		self.signatures = signatures
		self.isComplete = isComplete
	}
}

enum CoreBuiltinCandidates {
	// The candidate a `multi` declaration is the value of, where it stands
	// in an expression. Two arguments: the dispatcher of the name, and how
	// far from the end of its candidates the declaration lies, counted
	// among the candidates its scope declares (1 for the last). The
	// candidates of a scope are added in the order they are written,
	// behind whatever the dispatcher started with.
	static func declaredCandidate(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.declaredCandidateRoutineName, &runtime)
		let dispatcher = runtime.heap.decont(arguments[0])
		guard runtime.heap.isDispatcher(dispatcher), arguments[1].isInt else {
			return dispatcher
		}
		let list = runtime.heap.field(dispatcher.ref, DispatcherLayout.candidates).ref
		let index = Int64(runtime.heap.listCount(list)) - arguments[1].intValue
		guard index >= 0, index < Int64(runtime.heap.listCount(list)) else {
			return dispatcher
		}
		return runtime.heap.listSlot(list, index)
	}
}

extension Runtime {
	/// The name of the routine compiled code calls for the value of a
	/// `multi` declaration that stands in an expression.
	public static let declaredCandidateRoutineName = "candidate as declared"

	/// The names of the routines of the library that are single routines
	/// in the language: a `multi` of a program under one of them stands
	/// alone and hides the routine.
	public static let soleRoutineNames: Set<String> = [
		"callframe", "callsame", "callwith", "nextsame", "nextwith", "nextcallee", "lastcall", "samewith",
		"emit", "leave", "make", "proceed", "now", "time", "from-json", "to-json", "repl",
	]

	mutating func installCoreBuiltinCandidates() {
		registerRoutine(Runtime.declaredCandidateRoutineName, CoreBuiltinCandidates.declaredCandidate)
		registerRoutine(Runtime.coercionTypeAcceptsRoutineName, CoreCoercionTypes.typeAccepts)
	}

	// A `multi` candidate that binds no signature, called without a
	// dispatcher having chosen it (`&f.candidates[0](…)`): the arguments
	// are checked against its parameters as a binding checks them, and
	// nothing is bound. Kept out of line: no call a dispatcher makes
	// comes here.
	//
	// A method that is no candidate has its invocant checked and nothing
	// else: called as a value (`$m(5)`, `5.$m`) it is handed whatever
	// stands first, where a method call would have found it by the type
	// of the invocant. The number of arguments has been judged already.
	@inline(never)
	mutating func checkUnchosenCandidate(_ code: ObjRef, _ arguments: CallArguments) throws(Raise) {
		let info = heap.codePayload(code)
		if info.pointee.signatureFlags & SignatureFlags.typesUnchecked.rawValue == 0 {
			if arguments.positionalCount > 0 && info.pointee.slotCount > 0 {
				// Most calls that come here found the method by the type
				// of the invocant after all (a call by a computed name,
				// a call handed on to a parent class): the class itself
				// or one derived from it, told from the table of types
				// alone. The rule of the binding, which also words the
				// failure, is asked only when that does not settle it.
				let wanted = info.pointee.bindings[0].type
				let type = heap.typeID(of: heap.decont(arguments.positional[0]))
				if type.raw == wanted || (type.raw != 0 && types.isSubtype(type, of: TypeID(raw: wanted))) {
					return
				}
				try checkArgument(arguments.positional[0], UnsafePointer(info.pointee.bindings), code, 0)
			}
			return
		}
		try bindSignature(code, arguments, into: nil, dispatcher: .absent, chooser: .absent, previous: .absent)
	}

	// Where the table of routine values keeps the dispatcher made of the
	// description of a native function: under the number of the function
	// with the highest bit set, which no function has.
	static let describedDispatcherKey: UInt32 = 1 << 31

	// The native function a value stands for, when the value is a
	// built-in routine as a program holds it (`&say`).
	mutating func nativeRoutine(ofCallable value: Value) -> (native: NativeID, name: String)? {
		guard value.isObject, heap.isClosure(value) else {
			return nil
		}
		let name = heap.name(ofCode: heap.codeObject(of: value.ref))
		guard !name.isEmpty, let native = findRoutine(name), let root = operatorValues[native.raw],
			heap.permanentRoot(root) == value
		else {
			return nil
		}
		return (native, name)
	}

	// Code for one described candidate of a native function: it binds the
	// parameters of the description, so that it is sorted and chosen like
	// any candidate, and hands the arguments of its call, as they were
	// passed, to the function. Returns its closure, not rooted.
	mutating func makeBuiltinCandidate(of native: NativeID, named name: String, _ parameters: [ParameterInfo]) -> Value? {
		var builder = CodeBuilder(name: name, parameterCount: parameters.count + 1)
		builder.closureType = .sub
		for (index, parameter) in parameters.enumerated() {
			// The description was made for no code: it has none of the
			// constants a parameter can point at.
			var own = parameter
			own.subSignature = -1
			own.defaultCode = -1
			own.constraint = -1
			if own.isOptional {
				// Left out, the parameter holds the type object of its
				// type, which is not what `:D` asks for; the native
				// function has its own default, and gets the arguments
				// as they were passed.
				own.definedness = .any
			}
			builder.declareParameter(index, own)
		}
		var record = ParameterInfo()
		record.kind = .arguments
		builder.declareParameter(parameters.count, record)
		builder.bindsSignature = true
		let window = builder.newRegisters(2)
		builder.emitLoadInt(window, Int64(native.raw))
		builder.emit(.move, window.advanced(by: 1), builder.parameter(parameters.count))
		let site = builder.constant(callSite: [.flattened], callee: .native)
		builder.emitCallWith(window, argumentCount: 1, callSite: site)
		builder.emit(.ret, window)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		guard let code = try? builder.finish(&self) else {
			return nil
		}
		heap.protect(.object(code))
		return makeClosure(of: code)
	}

	// The dispatcher made of what is known of a native function: its
	// described candidates, and, unless they are said to be complete, the
	// routine itself as the candidate of last resort. Made once and kept.
	mutating func builtinDispatcher(of native: NativeID, named name: String) -> Value? {
		let key = native.raw | Runtime.describedDispatcherKey
		if let root = operatorValues[key] {
			return heap.permanentRoot(root)
		}
		let described = routineCandidates[native]
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let dispatcher = heap.keep(makeDispatcher(name: name))
		for signature in described?.signatures ?? [] {
			guard let made = makeBuiltinCandidate(of: native, named: name, signature.parameters) else {
				return nil
			}
			let candidate = heap.keep(made)
			listPush(heap.field(dispatcher.ref, DispatcherLayout.candidates), candidate)
		}
		if !(described?.isComplete ?? false) {
			guard let whole = callableValue(of: native, named: name) else {
				return nil
			}
			listPush(heap.field(dispatcher.ref, DispatcherLayout.candidates), whole)
			heap.setField(dispatcher.ref, DispatcherLayout.fallback, whole)
		}
		heap.setField(dispatcher.ref, DispatcherLayout.described, dispatcher)
		operatorValues[key] = heap.addPermanentRoot(dispatcher)
		return dispatcher
	}

	// The dispatcher of a built-in routine that was given candidates, for
	// the routine as a value; nil for any other value.
	mutating func describedDispatcher(ofCallable value: Value) -> Value? {
		guard let found = nativeRoutine(ofCallable: value), routineCandidates[found.native] != nil else {
			return nil
		}
		return builtinDispatcher(of: found.native, named: found.name)
	}

	// Starts a new dispatcher from a routine of the library that is no
	// dispatcher: `multi` candidates a program declares under its name add
	// to what the routine does. Both values lie in rooted memory.
	mutating func startFromBuiltin(_ routine: Value, _ dispatcher: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if let found = nativeRoutine(ofCallable: routine), let made = builtinDispatcher(of: found.native, named: found.name) {
			let base = heap.keep(made)
			let inherited = heap.field(base.ref, DispatcherLayout.candidates).ref
			var index = 0
			while index < heap.listCount(inherited) {
				try addCandidate(heap.listSlot(inherited, Int64(index)), to: dispatcher)
				index += 1
			}
			heap.setField(dispatcher.ref, DispatcherLayout.inherited, .int(Int64(index)))
			heap.setField(dispatcher.ref, DispatcherLayout.fallback, heap.field(base.ref, DispatcherLayout.fallback))
			heap.setField(dispatcher.ref, DispatcherLayout.described, base)
			return
		}
		// A routine written in the language, with one body: it takes
		// whatever no candidate of the program does.
		try addCandidate(routine, to: dispatcher)
		heap.setField(dispatcher.ref, DispatcherLayout.inherited, .int(1))
		heap.setField(dispatcher.ref, DispatcherLayout.fallback, routine)
	}

	// Hands what a dispatcher knows of the routine of the library it
	// started from on to a dispatcher that starts from it.
	mutating func inheritBuiltin(from outer: ObjRef, to dispatcher: ObjRef) {
		heap.setField(dispatcher, DispatcherLayout.fallback, heap.field(outer, DispatcherLayout.fallback))
		heap.setField(dispatcher, DispatcherLayout.described, heap.field(outer, DispatcherLayout.described))
	}

	// The place of the candidate of last resort among the candidates of a
	// dispatcher; -1 when it has none, or when a candidate of the program
	// with the same signature has taken its place.
	mutating func fallbackIndex(of dispatcher: ObjRef) -> Int {
		let fallback = heap.field(dispatcher, DispatcherLayout.fallback)
		guard fallback.isObject else {
			return -1
		}
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		var index = heap.listCount(candidates) - 1
		while index >= 0 {
			if heap.listSlot(candidates, Int64(index)) == fallback {
				return index
			}
			index -= 1
		}
		return -1
	}

	// Tells whether a tie is one among the described candidates of a
	// built-in routine alone, in a dispatcher that has the routine itself
	// to fall back on: the descriptions do not say everything, so the
	// routine decides. `tied` are indices into the candidates.
	mutating func tieIsLeftToBuiltin(_ dispatcher: ObjRef, _ tied: [Int]) -> Bool {
		let base = heap.field(dispatcher, DispatcherLayout.described)
		guard base.isObject, fallbackIndex(of: dispatcher) >= 0 else {
			return false
		}
		let own = heap.field(dispatcher, DispatcherLayout.candidates).ref
		let described = heap.field(base.ref, DispatcherLayout.candidates).ref
		for index in tied {
			let candidate = heap.listSlot(own, Int64(index))
			var found = false
			var position = 0
			while position < heap.listCount(described) && !found {
				found = heap.listSlot(described, Int64(position)) == candidate
				position += 1
			}
			if !found {
				return false
			}
		}
		return true
	}

	// The candidates of a dispatcher as a program is shown them: without
	// the native function that stands behind described candidates.
	mutating func shownCandidates(of dispatcher: Value) -> [Value] {
		var result = candidates(of: dispatcher)
		if heap.field(dispatcher.ref, DispatcherLayout.described).isObject {
			let hidden = fallbackIndex(of: dispatcher.ref)
			if hidden >= 0 {
				result.remove(at: hidden)
			}
		}
		return result
	}

	/// The dispatcher a `multi` candidate belongs to.
	///
	/// A candidate a program declares holds the dispatcher of its name
	/// among the variables it captured; a candidate of a built-in routine
	/// belongs to the routine as a value.
	///
	/// - Parameter candidate: A closure; a container is replaced by its
	///   content.
	/// - Returns: The dispatcher, or the built-in routine; `nil` for
	///   anything that is no candidate of a `multi`. Held by the
	///   candidate, or kept by the runtime.
	public mutating func dispatcher(ofCandidate candidate: Value) -> Value? {
		let value = heap.decont(candidate)
		guard value.isObject, heap.isClosure(value) else {
			return nil
		}
		let count = heap.captureCount(ofClosure: value.ref)
		var index = 0
		while index < count {
			let held = heap.decont(heap.capture(index, of: value.ref))
			if heap.isDispatcher(held) {
				let list = heap.field(held.ref, DispatcherLayout.candidates).ref
				var position = 0
				while position < heap.listCount(list) {
					if heap.listSlot(list, Int64(position)) == value {
						return held
					}
					position += 1
				}
			}
			index += 1
		}
		// A described candidate of a built-in routine goes by the name of
		// the routine.
		let name = heap.name(ofCode: heap.codeObject(of: value.ref))
		guard !name.isEmpty, let native = findRoutine(name),
			let root = operatorValues[native.raw | Runtime.describedDispatcherKey]
		else {
			return nil
		}
		let base = heap.permanentRoot(root)
		let list = heap.field(base.ref, DispatcherLayout.candidates).ref
		let fallback = heap.field(base.ref, DispatcherLayout.fallback)
		var position = 0
		while position < heap.listCount(list) {
			let member = heap.listSlot(list, Int64(position))
			if member == value && member != fallback {
				return callableValue(of: native, named: name)
			}
			position += 1
		}
		return nil
	}

	/// The candidates a built-in routine was described with, if it was
	/// given any.
	public func candidates(ofRoutine native: NativeID) -> RoutineCandidates? {
		routineCandidates[native]
	}
}
