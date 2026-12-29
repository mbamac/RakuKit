// A call that goes on to the next routine in line: `callsame`, `callwith`,
// `nextsame`, `nextwith`, `nextcallee`, `lastcall`, `samewith`.
//
// What is next belongs to a call, and a call keeps it in its record
// (`CallRecordLayout`): the hidden parameter of every routine whose text
// holds one of the words. The record of a frame that has somewhere to go on
// to names the routine the frame is a call of. From the inside out, what is
// left to go on to is:
//
// 1. the rest of the candidates of a `multi` that take the arguments the
//    call started with, in the order a call walks them;
// 2. for a method, the methods of the same name in the classes behind the
//    one that declares it, in the order of the invocant's classes; a class
//    whose candidates were already in the list of step 1 is passed over.
//
// A word finds its record on the stack of calls: the nearest frame whose
// code keeps a record that names a routine. Frames of code without a record
// are passed over, so a block, a `sub` called by itself and a routine of the
// library between the word and its routine change nothing.
//
// Going on uses the place up: the next word in the same frame gets what
// follows. The routine entered is given what is left behind it, so a word in
// that routine goes on from there.
//
// The word itself is one native function that answers with something to
// call, or with `Nil` when nothing is left; the compiler emits the call of
// the answer as an ordinary call. The answer is a closure of one piece of
// code of the runtime's own (`DeferralSupport.calleeDriver`) that holds the
// routine, what is left behind it and the arguments, and enters the routine
// in a frame like any other (`ControlOpcode.deferredEntry`): nothing of a
// call that goes on lies on the stack of the host.

/// What the runtime keeps for calls that go on to the next routine.
struct DeferralSupport {
	// The code of the closures a call goes on through; a permanent root of
	// the code object. Its closures capture four values: the routine to
	// enter (or the number of a native function), the record of what is
	// left behind it, the record of the arguments to pass (absent for the
	// arguments the closure is called with), and an invocant to put in
	// front of the arguments (absent for none).
	var calleeDriver: RootIndex? = nil
	// While a call that went on from a method of a class runs the
	// built-in method behind it: the invocant, whose class is not asked
	// again for the element the built-in method reads. Belongs to the
	// call in progress; null otherwise.
	var bypassedReceiver = ObjRef.null
	// The wrapped routines, each by the place of its object, and how many
	// there are: the long way into a frame asks whether its callee is
	// wrapped only while this is not zero. See `Wrapping.swift`.
	var wrapped: [UInt32: WrapEntry] = [:]
	var wrappedCount = 0
	// The wrapped built-in routines: the number of the native function to
	// the place of the routine's value.
	var wrappedNatives: [UInt32: UInt32] = [:]
	// The type `Proxy`; see `Proxies.swift`. The same in every runtime
	// with the same baseline.
	var proxyType = TypeID.null
	// While the declaration of a class tells a metaclass of the program
	// what its header says (`Runtime.handHeaderToMetaclass`): the class
	// while its parents are told, which the declaration has set, and
	// each role while it is told, which the body composes. Null
	// otherwise. It lies here, behind a type and in front of a whole
	// word, where it moves no other field of the runtime.
	var declaredType = TypeID.null
	// How many calls of the code of proxies are under way, one inside
	// the other; see `Runtime.maximumProxyDepth`. Zero at rest.
	var proxyDepth = 0
}

/// The words that go on to the next routine. The raw value is what the code
/// the compiler emits hands the native function.
public enum RedispatchWord: Int64, Sendable, CaseIterable {
	case callsame = 0
	case callwith = 1
	case nextsame = 2
	case nextwith = 3
	case nextcallee = 4
	case lastcall = 5

	/// The word as a program writes it.
	public var name: String {
		String(describing: self)
	}

	// Whether the routine gone on to gets the arguments written behind the
	// word, not those the running call started with.
	var passesOwnArguments: Bool {
		self == .callwith || self == .nextwith || self == .nextcallee
	}

	// Whether a method that uses the word leaves its invocant out of the
	// arguments it writes.
	var addsInvocant: Bool {
		self == .callwith || self == .nextwith
	}
}

extension Runtime {
	/// The name the native function behind the words is registered under.
	/// No program can write it.
	public static let redispatchRoutineName = "go on to the next routine"
	/// The name of the native function that answers with the routine a
	/// frame is the call of. No program can write it.
	public static let runningRoutineName = "the routine being run"
	/// The name of the native function behind `samewith`. No program can
	/// write it.
	public static let sameRoutineName = "the routine to call again"
}

enum CoreRedispatch {
	// One argument: the raw value of a `RedispatchWord`. Returns what to
	// call to go on, `Nil` when nothing is left, and `True` for `lastcall`.
	static func next(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count > 0, arguments[0].isInt, let word = RedispatchWord(rawValue: arguments[0].intValue) else {
			throw runtime.fail(.invalidOperand, "\(Runtime.redispatchRoutineName) needs the number of a word")
		}
		return try runtime.nextCallee(for: word)
	}

	// No argument. Returns the routine the calling frame is the call of.
	static func runningRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let task = runtime.task
		let top = task.pointee.frameCount - 1
		guard top >= 0 else {
			return runtime.nilValue
		}
		let frame = task.pointee.frames[top]
		let running = Value.object(frame.callee)
		if runtime.heap.isInvocable(running) {
			// The body of a `proto` runs for its dispatcher, which is the
			// routine the program knows under the name: the record of
			// such a call names the dispatcher and no routine.
			let slot = runtime.recordSlot(ofCode: runtime.heap.codeObject(of: frame.callee))
			if slot >= 0 {
				let record = task.pointee.registers[Int(frame.base) + slot]
				if runtime.isCallRecord(record), !runtime.heap.field(record.ref, CallRecordLayout.callee).isObject {
					let dispatcher = runtime.heap.field(record.ref, CallRecordLayout.dispatcher)
					if runtime.heap.isDispatcher(dispatcher) {
						return dispatcher
					}
				}
			}
		}
		return running
	}

	// `samewith`. Two arguments: the routine the word is written in and
	// the record of its call, either `Nil` when there is none. Returns what
	// to call with the arguments of the word.
	static func sameRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count > 1 else {
			throw runtime.fail(.wrongArgumentCount, "\(Runtime.sameRoutineName) needs a routine and a record")
		}
		let routine = runtime.heap.decont(arguments[0])
		if runtime.heap.isDispatcher(routine) {
			// Written in the body of a `proto`.
			return routine
		}
		guard runtime.heap.isInvocable(routine) else {
			throw runtime.raise(.adHoc, "Cannot use samewith outside of a routine")
		}
		let record = arguments[1]
		guard runtime.isCallRecord(record) else {
			return routine
		}
		let dispatcher = runtime.heap.field(record.ref, CallRecordLayout.dispatcher)
		guard runtime.heap.isDispatcher(dispatcher) else {
			// A routine that is no candidate is called again as it is,
			// with nothing but the arguments written.
			return routine
		}
		let positional = runtime.heap.field(record.ref, CallRecordLayout.positional).ref
		if runtime.isMethodRoutine(routine), runtime.heap.listCount(positional) > 0 {
			// The candidates of a method are chosen for an invocant, which
			// the word leaves out.
			let invocant = runtime.heap.listSlot(positional, 0)
			// The candidates are those of the class the word is written
			// in, whatever class the call was made on: a class derived
			// from it adds nothing to them. Its class keeps that
			// dispatcher alive.
			let declared = runtime.dispatcher(ofMethodCandidate: routine) ?? dispatcher
			return runtime.makeDeferredCallee(declared, state: .absent, record: .absent, invocant: invocant)
		}
		return dispatcher
	}

	// `callsame` as a routine, which is what `&callsame` holds: calls what
	// is next with the arguments the running call started with.
	static func callsame(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let callee = runtime.heap.keep(try runtime.nextCallee(for: .callsame))
		guard runtime.heap.isInvocable(callee) else {
			return runtime.nilValue
		}
		return try runtime.call(callee, [])
	}

	// `callwith` as a routine: calls what is next with its own arguments.
	static func callwith(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let callee = runtime.heap.keep(try runtime.nextCallee(for: .callwith))
		guard runtime.heap.isInvocable(callee) else {
			return runtime.nilValue
		}
		var passed: [Value] = []
		var index = 0
		while index < arguments.count {
			passed.append(arguments[index])
			index += 1
		}
		return try runtime.call(callee, passed)
	}

	// `nextcallee` as a routine.
	static func nextcallee(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.nextCallee(for: .nextcallee)
	}

	// `lastcall` as a routine.
	static func lastcall(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.nextCallee(for: .lastcall)
	}

	// The code of the closures a call goes on through: it takes whatever
	// it is called with, keeps a record of that, and enters the routine
	// its closure holds.
	static func assembleDriver() -> CodeBuilder {
		var builder = CodeBuilder(name: "", parameterCount: 2)
		builder.closureType = .sub
		var rest = ParameterInfo()
		rest.kind = .capture
		builder.declareParameter(0, rest)
		var record = ParameterInfo()
		record.kind = .arguments
		builder.declareParameter(1, record)
		builder.bindsSignature = true
		var capture = 0
		while capture < DeferralSupport.captureCount {
			_ = builder.captureFresh()
			capture += 1
		}
		let result = builder.newRegisters(1)
		builder.emitDeferredEntry(result)
		builder.emit(.ret, result)
		return builder
	}
}

extension DeferralSupport {
	// What a closure of the driver captures, in this order.
	static let targetCapture = 0
	static let stateCapture = 1
	static let recordCapture = 2
	static let invocantCapture = 3
	static let captureCount = 4
	// The register of the driver's own record of its arguments: its
	// second parameter.
	static let recordRegister = 1

	// `CallRecordLayout.methodNext` of a call that named a class: the
	// number of that class plus one above `qualifierShift`, and the place
	// in the order of that class below it, `placeMask` while nobody has
	// asked. A place by the invocant's own classes has nothing above the
	// shift.
	static let qualifierShift: Int64 = 32
	static let placeMask: Int64 = 0xFFFF_FFFF
}

extension Runtime {
	// MARK: Finding the record

	// The functions of this file that only ask are declared `mutating` all
	// the same: one that is not is handed a copy of the whole runtime by
	// every caller.

	// Tells whether a value is the record of a call.
	mutating func isCallRecord(_ value: Value) -> Bool {
		value.isObject && heap.typeID(of: value) == .storage
			&& Int(heap.header(of: value.ref).fieldCount) == CallRecordLayout.fieldCount
	}

	// Tells whether a routine is a method: code whose closures are of the
	// type `Method` or `Submethod`, or of a type derived from either.
	mutating func isMethodRoutine(_ routine: Value) -> Bool {
		guard heap.isInvocable(routine) else {
			return false
		}
		let type = heap.codePayload(heap.codeObject(of: routine.ref)).pointee.closureType
		return types.isMethodType(type)
	}

	// The register in which a frame of the code keeps the record of its
	// call, or -1 for code that keeps none.
	mutating func recordSlot(ofCode code: ObjRef) -> Int {
		let info = heap.codePayload(code)
		let count = Int(info.pointee.slotCount)
		var slot = 0
		while slot < count {
			if info.pointee.bindings[slot].kind == ParameterInfo.Kind.arguments.rawValue {
				return slot
			}
			slot += 1
		}
		return -1
	}

	// The record a word goes on from: that of the nearest frame, from the
	// top of the stack of calls down, whose record names the routine the
	// frame is a call of. `inMethod` says whether the code of that frame
	// is a method. Nil when no frame has such a record.
	//
	// The frames of a producer (`gather`, a lazy `map`) stand on a task of
	// their own; behind them the search goes on in the task that asked the
	// producer for a value, which is where the code around the `gather`
	// waits.
	//
	// `ownsCall` says that the frame is the call of the routine its record
	// names. The frame of a wrapper is not: its record names the routine
	// it wraps.
	mutating func findDeferralRecord() -> (record: ObjRef, inMethod: Bool, ownsCall: Bool)? {
		var searched: UnsafeMutablePointer<VMTask>? = task
		while let current = searched {
			var depth = current.pointee.frameCount - 1
			while depth >= 0 {
				let frame = current.pointee.frames[depth]
				let running = Value.object(frame.callee)
				if heap.isInvocable(running) {
					let code = heap.codeObject(of: frame.callee)
					let slot = recordSlot(ofCode: code)
					if slot >= 0 {
						let value = current.pointee.registers[Int(frame.base) + slot]
						if isCallRecord(value) {
							let callee = heap.field(value.ref, CallRecordLayout.callee)
							if callee.isObject {
								return (record: value.ref, inMethod: isMethodRoutine(running), ownsCall: callee == running)
							}
						}
					}
				}
				depth -= 1
			}
			searched = current.pointee.consumer
		}
		return nil
	}

	// MARK: What is next

	// What a word answers with: something to call that enters the next
	// routine in line, `Nil` when nothing is left, `True` for `lastcall`.
	// Not rooted.
	mutating func nextCallee(for word: RedispatchWord) throws(Raise) -> Value {
		guard let found = findDeferralRecord() else {
			throw noDispatcher(word.name)
		}
		// The record lies in a register of a frame, which keeps it and
		// everything it holds alive.
		let record = found.record
		if word == .lastcall {
			cutDeferral(record)
			return .bool(true)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// The invocant of a method is the first of the arguments its call
		// started with.
		var first = Value.absent
		let positional = heap.field(record, CallRecordLayout.positional).ref
		if heap.listCount(positional) > 0 {
			first = heap.listSlot(positional, 0)
		}
		let next = try nextDeferral(record, invocant: first)
		guard !next.target.isAbsent else {
			return nilValue
		}
		heap.protect(next.target)
		heap.protect(next.state)
		var invocant = Value.absent
		if word.addsInvocant && found.inMethod && found.ownsCall {
			// A method leaves its invocant out of what it writes; a
			// wrapper of a method, which is handed the invocant like any
			// argument, writes it.
			invocant = first
		}
		if word == .nextcallee && isMethodRoutine(next.target) {
			// The value a program holds stands for the method: it is of
			// the method's type and answers to its name.
			let type = heap.codePayload(heap.codeObject(of: next.target.ref)).pointee.closureType
			return makeDeferredMethod(next.target, state: next.state, invocant: invocant, type: type)
		}
		return makeDeferredCallee(
			next.target,
			state: next.state,
			record: word.passesOwnArguments ? .absent : .object(record),
			invocant: invocant
		)
	}

	// Leaves a call nothing to go on to.
	mutating func cutDeferral(_ record: ObjRef) {
		if heap.field(record, CallRecordLayout.remaining).isObject {
			let empty = heap.makeBytes([])
			heap.setField(record, CallRecordLayout.remaining, .object(empty))
		}
		heap.setField(record, CallRecordLayout.methodNext, .int(-1))
		heap.setField(record, CallRecordLayout.wrapNext, .int(-1))
		heap.setField(record, CallRecordLayout.outer, .absent)
	}

	// The numbers of a plan as the bytes a record keeps of it.
	mutating func planBytes(_ numbers: ArraySlice<Int32>) -> [UInt8] {
		var bytes: [UInt8] = []
		for number in numbers {
			withUnsafeBytes(of: number) { bytes.append(contentsOf: $0) }
		}
		return bytes
	}

	// The next routine in line behind the call a record belongs to, and
	// what the record of that routine's call starts from; the place is
	// used up in `record`. `target` is absent when nothing is left, the
	// number of a native function when the next method is one written in
	// Swift, and otherwise something to call. `state`, when not absent, is
	// a cell laid out like a record whose list of candidates starts with
	// `target`. Neither is rooted; `record` is, by the caller.
	//
	// `record` may also be the cell a record names as `outer`: what is
	// left of the call the record's own call is a step of. `invocant` is
	// the first argument of the running call, which a method goes on
	// with; absent when the call has no arguments.
	mutating func nextDeferral(_ record: ObjRef, invocant: Value) throws(Raise) -> (target: Value, state: Value) {
		let dispatcher = heap.field(record, CallRecordLayout.dispatcher)
		let remaining = heap.field(record, CallRecordLayout.remaining)
		let wrappers = heap.field(record, CallRecordLayout.wrappers)
		let left = heap.field(record, CallRecordLayout.wrapNext)
		if wrappers.isObject, left.isInt, left.intValue >= 0 {
			// The wrappers come first, the one put on last before the
			// others, and behind them the routine itself. What is entered
			// is told how many wrappers are left behind it.
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let count = left.intValue
			let state = heap.keep(.object(heap.allocate(type: .storage, fieldCount: CallRecordLayout.fieldCount)))
			heap.setField(state.ref, CallRecordLayout.callee, heap.field(record, CallRecordLayout.callee))
			heap.setField(state.ref, CallRecordLayout.wrappers, wrappers)
			heap.setField(state.ref, CallRecordLayout.wrapNext, .int(count - 1))
			heap.setField(state.ref, CallRecordLayout.dispatcher, dispatcher)
			heap.setField(state.ref, CallRecordLayout.remaining, remaining)
			heap.setField(state.ref, CallRecordLayout.methodNext, heap.field(record, CallRecordLayout.methodNext))
			heap.setField(state.ref, CallRecordLayout.outer, heap.field(record, CallRecordLayout.outer))
			heap.setField(record, CallRecordLayout.wrapNext, .int(count - 1))
			if count > 0 {
				return (target: heap.listSlot(wrappers.ref, count - 1), state: state)
			}
			return (target: wrappedOriginal(heap.field(record, CallRecordLayout.callee)), state: state)
		}
		if remaining.isObject, heap.isDispatcher(dispatcher) {
			// Behind the first candidate an ambiguity is no failure: the
			// candidates follow in the order they were declared.
			let numbers = planIndices(remaining.ref).filter { $0 != MultiPlan.ambiguityMark }
			if let first = numbers.first {
				let scope = heap.openScope()
				defer { heap.closeScope(scope) }
				let candidates = heap.field(dispatcher.ref, DispatcherLayout.candidates).ref
				let target = heap.listSlot(candidates, Int64(first))
				let state = heap.keep(.object(heap.allocate(type: .storage, fieldCount: CallRecordLayout.fieldCount)))
				heap.setField(state.ref, CallRecordLayout.dispatcher, dispatcher)
				heap.setField(state.ref, CallRecordLayout.outer, heap.field(record, CallRecordLayout.outer))
				// The routine entered takes the first number as its own.
				let whole = heap.makeBytes(planBytes(numbers[...]))
				heap.setField(state.ref, CallRecordLayout.remaining, .object(whole))
				let rest = heap.makeBytes(planBytes(numbers.dropFirst()))
				heap.setField(record, CallRecordLayout.remaining, .object(rest))
				return (target: target, state: state)
			}
		}
		let method = nextMethod(record, invocant: invocant)
		if !method.isAbsent {
			let place = heap.field(record, CallRecordLayout.methodNext)
			if method.isObject, place.isInt, place.intValue >> DeferralSupport.qualifierShift > 0 {
				// The method entered goes on by the order of the class
				// the call named, from behind its own place.
				return (target: method, state: qualifiedState(place))
			}
			return (target: method, state: .absent)
		}
		// Nothing is left of this call: what is left of the call it is a
		// step of follows.
		let outer = heap.field(record, CallRecordLayout.outer)
		if outer.isObject {
			return try nextDeferral(outer.ref, invocant: invocant)
		}
		return (target: .absent, state: .absent)
	}

	// What a method reached by a call that named a class starts from: a
	// cell laid out like a record that holds the place in the order of
	// that class and nothing else. Not rooted.
	mutating func qualifiedState(_ place: Value) -> Value {
		let state = heap.allocate(type: .storage, fieldCount: CallRecordLayout.fieldCount)
		heap.setField(state, CallRecordLayout.methodNext, place)
		return .object(state)
	}

	// Something to call that enters a method found by the name of a class
	// (`$o.A::m`) so that it goes on by the order of that class. The
	// method itself is answered where that changes nothing: the class is
	// the invocant's own, or the method keeps no record to go on from.
	// Not rooted; `method` is kept alive by its class.
	mutating func qualifiedCallee(_ method: Value, of qualifier: TypeID, on type: TypeID) -> Value {
		guard qualifier != type, method.isObject else {
			return method
		}
		if heap.isInvocable(method) {
			guard recordSlot(ofCode: heap.codeObject(of: method.ref)) >= 0 else {
				return method
			}
		} else if !heap.isDispatcher(method) {
			return method
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let place = (Int64(qualifier.raw) + 1) << DeferralSupport.qualifierShift | DeferralSupport.placeMask
		let state = heap.keep(qualifiedState(.int(place)))
		return makeDeferredCallee(method, state: state, record: .absent, invocant: .absent)
	}

	// The name a routine, or a dispatcher, is a method under.
	mutating func methodName(of routine: Value) -> String {
		if heap.isDispatcher(routine) {
			let name = heap.field(routine.ref, DispatcherLayout.name)
			return heap.isStr(name) ? heap.string(of: name) : ""
		}
		return heap.name(ofCode: heap.codeObject(of: routine.ref))
	}

	// Tells whether two dispatchers hold a candidate in common: a class
	// without a `proto` of its own starts with the candidates of the
	// class it inherits the name from.
	mutating func sharesCandidates(_ left: ObjRef, _ right: ObjRef) -> Bool {
		let own = heap.field(left, DispatcherLayout.candidates).ref
		let other = heap.field(right, DispatcherLayout.candidates).ref
		var index = 0
		while index < heap.listCount(own) {
			let candidate = heap.listSlot(own, Int64(index))
			var position = 0
			while position < heap.listCount(other) {
				if heap.listSlot(other, Int64(position)) == candidate {
					return true
				}
				position += 1
			}
			index += 1
		}
		return false
	}

	// The next method in line behind the one a record belongs to: the
	// method of the same name in the nearest class behind the one that
	// declares the running one, in the order of the classes of the
	// invocant. A method written in Swift is answered by the number of its
	// function; absent stands for none, and for a record of no method.
	// The place is used up in `record`.
	mutating func nextMethod(_ record: ObjRef, invocant first: Value) -> Value {
		let callee = heap.field(record, CallRecordLayout.callee)
		let marker = heap.field(record, CallRecordLayout.methodNext)
		if marker.isInt && marker.intValue < 0 {
			return .absent
		}
		guard callee.isObject, isMethodRoutine(callee), !first.isAbsent else {
			return .absent
		}
		// What the classes hold under the name: the dispatcher, for a
		// candidate.
		let dispatcher = heap.field(record, CallRecordLayout.dispatcher)
		let current = heap.isDispatcher(dispatcher) ? dispatcher : callee
		let invocant = heap.decont(first)
		let type = heap.typeID(of: invocant)
		guard type.raw != 0 else {
			return .absent
		}
		var name = symbols.intern(methodName(of: current))
		// A call that named a class (`$o.A::m`) goes on by the order of
		// that class, not by that of the invocant's own.
		var qualifier: Int64 = 0
		var placed = false
		var start = -1
		if marker.isInt {
			qualifier = marker.intValue >> DeferralSupport.qualifierShift
			let place = marker.intValue & DeferralSupport.placeMask
			if qualifier == 0 || place != DeferralSupport.placeMask {
				start = Int(place)
				placed = true
			}
		}
		let members = types.mro(of: qualifier == 0 ? type : TypeID(raw: UInt32(qualifier - 1)))
		let marked = qualifier << DeferralSupport.qualifierShift
		if !placed {
			for (index, member) in members.enumerated() {
				let entry = types.ownMethod(name, of: member)
				if entry.kind == .code && entry.code == current.ref {
					start = index + 1
					break
				}
			}
			if start < 0 {
				// A class may have been given the code under a name that
				// is not the code's own (`.^add_method('m', method () { })`):
				// the name it is a method under is the one to go on by.
				search: for (index, member) in members.enumerated() {
					for candidate in types.ownMethodNames(of: member) where candidate != name {
						let entry = types.ownMethod(candidate, of: member)
						if entry.kind == .code && entry.code == current.ref {
							name = candidate
							start = index + 1
							break search
						}
					}
				}
			}
		}
		guard start >= 0 else {
			// The routine is no method of the invocant's classes: called
			// as a routine, or by another name.
			heap.setField(record, CallRecordLayout.methodNext, .int(-1))
			return .absent
		}
		// Whether any class of the invocant is hidden, by itself or by
		// another: almost never.
		var hides = false
		for member in members {
			if let info = types.classInfo(member), info.pointee.isHidden || !info.pointee.hides.isEmpty {
				hides = true
				break
			}
		}
		var position = start
		while position < members.count {
			if hides && types.isPassedBy(members, at: position) {
				// A call handed on does not reach a hidden class.
				position += 1
				continue
			}
			let entry = types.ownMethod(name, of: members[position])
			position += 1
			switch entry.kind {
			case .absent:
				continue
			case .native:
				heap.setField(record, CallRecordLayout.methodNext, .int(marked | Int64(position)))
				return .int(Int64(entry.native.raw))
			case .code:
				if heap.isDispatcher(.object(entry.code)), heap.isDispatcher(current), sharesCandidates(entry.code, current.ref) {
					// Its candidates were in the list already.
					continue
				}
				heap.setField(record, CallRecordLayout.methodNext, .int(marked | Int64(position)))
				return .object(entry.code)
			}
		}
		heap.setField(record, CallRecordLayout.methodNext, .int(-1))
		return .absent
	}

	// MARK: Entering the next routine

	// Something to call that enters `target`; see `DeferralSupport`. The
	// values are protected here; the result is not rooted.
	mutating func makeDeferredCallee(_ target: Value, state: Value, record: Value, invocant: Value) -> Value {
		guard let root = deferralSupport.calleeDriver else {
			fatalError("RakuKit: the code a call goes on through was never assembled")
		}
		let code = heap.permanentRoot(root)
		return makeClosure(of: code.ref, capturing: [target, state, record, invocant])
	}

	// What `nextcallee` answers with when the next routine is a method:
	// a closure of the same code, entered the same way, whose cell says
	// the type of the method (`Method`, `Submethod`) where a closure of
	// the driver would say `Sub`. Everything that asks whether code is a
	// method asks the code object, which is still the driver's; the type
	// of the cell is what a program sees. It is called with the arguments
	// written at the call. The values are protected here; the result is
	// not rooted.
	@inline(never)
	mutating func makeDeferredMethod(_ target: Value, state: Value, invocant: Value, type: TypeID) -> Value {
		guard let root = deferralSupport.calleeDriver else {
			fatalError("RakuKit: the code a call goes on through was never assembled")
		}
		let code = heap.permanentRoot(root).ref
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(target)
		heap.protect(state)
		heap.protect(invocant)
		let closure = heap.allocate(
			type: type,
			fieldCount: ClosureLayout.firstCapture + DeferralSupport.captureCount,
			payloadBytes: MemoryLayout<CodeEntry>.stride,
			payloadKind: .closure
		)
		heap.payloadPointer(closure).storeBytes(of: heap.codePayload(code).pointee.entry, as: CodeEntry.self)
		heap.setField(closure, ClosureLayout.code, .object(code))
		heap.setField(closure, ClosureLayout.firstCapture + DeferralSupport.targetCapture, target)
		heap.setField(closure, ClosureLayout.firstCapture + DeferralSupport.stateCapture, state)
		heap.setField(closure, ClosureLayout.firstCapture + DeferralSupport.invocantCapture, invocant)
		return .object(closure)
	}

	/// The routine a value made by a word that goes on to the next routine
	/// (`nextcallee`) stands for: what a call of the value enters. Absent
	/// for any other value, and for one that stands for a method written
	/// in Swift. The name of such a value is the name of this routine.
	public mutating func deferredTarget(of value: Value) -> Value {
		guard let root = deferralSupport.calleeDriver, value.isObject, heap.isClosure(value),
			heap.codeObject(of: value.ref) == heap.permanentRoot(root).ref
		else {
			return .absent
		}
		let target = heap.field(value.ref, ClosureLayout.firstCapture + DeferralSupport.targetCapture)
		return target.isObject ? target : .absent
	}

	// A record of the arguments of another with an invocant in front. Not
	// rooted.
	mutating func recordWithInvocant(_ invocant: Value, _ record: ObjRef) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(invocant)
		heap.protect(.object(record))
		let copy = heap.keep(.object(heap.allocate(type: .storage, fieldCount: CallRecordLayout.fieldCount)))
		let old = heap.field(record, CallRecordLayout.positional).ref
		let count = heap.listCount(old)
		let positional = makeEmptyList(type: .list, capacity: count + 1)
		heap.setField(copy.ref, CallRecordLayout.positional, positional)
		listPush(positional, invocant)
		var index = 0
		while index < count {
			listPush(positional, heap.listSlot(old, Int64(index)))
			index += 1
		}
		heap.setField(copy.ref, CallRecordLayout.named, heap.field(record, CallRecordLayout.named))
		heap.setField(copy.ref, CallRecordLayout.names, heap.field(record, CallRecordLayout.names))
		return copy
	}

	// `ControlOpcode.deferredEntry`, in the topmost frame, which is a call
	// of a closure of the driver: enters the routine the closure holds
	// with the result bound for register `a` of this frame. Returns the
	// instruction the loop goes on with.
	@inline(never)
	mutating func enterDeferred(
		_ task: UnsafeMutablePointer<VMTask>,
		_ pc: UnsafePointer<UInt64>,
		result a: Int
	) throws(Raise) -> UnsafePointer<UInt64> {
		let frame = task.pointee.frames[task.pointee.frameCount - 1]
		let regs = task.pointee.registers + Int(frame.base)
		// The running closure is a root for as long as the frame is, and
		// so is everything it captured.
		let running = frame.callee
		let target = heap.field(running, ClosureLayout.firstCapture + DeferralSupport.targetCapture)
		let state = heap.field(running, ClosureLayout.firstCapture + DeferralSupport.stateCapture)
		var source = heap.field(running, ClosureLayout.firstCapture + DeferralSupport.recordCapture)
		let invocant = heap.field(running, ClosureLayout.firstCapture + DeferralSupport.invocantCapture)
		if !source.isObject {
			source = regs[DeferralSupport.recordRegister]
		}
		guard isCallRecord(source) else {
			throw fail(.invalidOperand, "A call goes on without a record of its arguments")
		}
		if !invocant.isAbsent {
			source = recordWithInvocant(invocant, source.ref)
			// The register keeps the new record alive while the call it
			// describes is entered.
			regs[DeferralSupport.recordRegister] = source
		}
		var arguments = callArguments(of: source.ref)
		let base = Int(frame.base) + a + 1
		if target.isInt {
			// A method written in Swift: no frame, the result is there
			// when the function returns.
			guard let number = UInt32(exactly: target.intValue) else {
				throw fail(.invalidOperand, "A call goes on to a native function that does not exist")
			}
			if arguments.positionalCount == 0 {
				// A list without elements has no storage of its own; the
				// registers above the result give the call an address.
				arguments.positional = UnsafePointer(task.pointee.registers + base)
			}
			// The built-in method answers for the object as it is; where
			// it reads an element it does not ask the class again.
			let outer = deferralSupport.bypassedReceiver
			defer { deferralSupport.bypassedReceiver = outer }
			if arguments.positionalCount > 0 {
				let invocant = heap.decont(arguments.positional[0])
				if invocant.isObject {
					deferralSupport.bypassedReceiver = invocant.ref
				}
			}
			regs[a] = try callNativeThreading(NativeID(raw: number), with: arguments, ofMethod: true)
			return pc
		}
		if state.isObject {
			return try enterFrameContinuing(
				task,
				target,
				arguments,
				base: base,
				resultSlot: base - 1,
				returnPC: pc,
				chosenBy: .absent,
				previous: state
			)
		}
		return try enterFrameBinding(task, target, arguments, base: base, resultSlot: base - 1, returnPC: pc)
	}

	// MARK: Installation

	/// Installs what a call that goes on to the next routine needs: the
	/// native functions behind the words and the code such a call is
	/// entered through. Called once, when the runtime is created, after
	/// everything code needs to be assembled is in place.
	mutating func installCoreRedispatch() {
		registerRoutine(Runtime.redispatchRoutineName, CoreRedispatch.next)
		registerRoutine(Runtime.runningRoutineName, CoreRedispatch.runningRoutine)
		registerRoutine(Runtime.sameRoutineName, CoreRedispatch.sameRoutine)
		// The words as routines, for a program that holds one as a value
		// (`&callsame`); a call written with the word never gets here.
		registerRoutine("callsame", CoreRedispatch.callsame)
		registerRoutine("callwith", CoreRedispatch.callwith)
		registerRoutine("nextcallee", CoreRedispatch.nextcallee)
		registerRoutine("lastcall", CoreRedispatch.lastcall)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let code: ObjRef
		do {
			code = try CoreRedispatch.assembleDriver().finish(&self)
		} catch {
			fatalError("RakuKit: the code a call goes on through cannot be assembled: \(error)")
		}
		deferralSupport.calleeDriver = heap.addPermanentRoot(.object(code))
	}
}
