// Multiple dispatch: several routines under one name, chosen by arguments.
//
// The name of a set of `multi` routines holds a dispatcher: a callable
// object that owns the candidates. Calling it chooses a candidate and calls
// that. The choice has three layers:
//
// 1. The candidates are sorted once per set, from the narrowest signatures
//    to the widest, into groups of candidates none of which is narrower
//    than another. Adding a candidate throws the sorted order away.
// 2. A call walks the groups in order and makes a plan: the candidates to
//    try, in order. In a group, the candidates that accept the arguments by
//    number, type and name are looked at. When one of them has to be bound
//    to know whether it takes the call (a `where` condition, a named
//    parameter), they are all tried in the order they were declared, and
//    the first that binds wins; a candidate that cannot decline ends the
//    plan. Otherwise one candidate is the answer, and of several the only
//    one declared `is default`, then the only one whose arity is exactly
//    the number of arguments; failing that the plan ends in an ambiguity.
//    A plan that runs out of candidates is "no match".
// 3. A plan that is one candidate which cannot decline is remembered under
//    the types of the arguments, so that the next call with arguments of
//    the same types is one table probe. Nothing that depends on the value
//    of an argument is ever remembered.
//
// A candidate whose parameters are constrained checks its conditions
// itself, in its own frame, where they can see the parameters bound so far.
// It is given a record of the call that also holds the rest of the plan;
// when a condition fails, its code dispatches on through that record
// (`ControlOpcode.dispatch`), in a frame like any other.
//
// Named arguments take no part in the order of layer 1, except that of two
// candidates that are otherwise tied the one that has to be bound comes
// first. In layer 2 they filter: a candidate does not accept a call that
// passes a name it has no parameter for, leaves out a named parameter it
// requires, or passes a value of the wrong type under a name. A call that
// passes named arguments is planned every time and never entered in
// layer 3.
//
// An explicit `proto` is a closure the dispatcher holds. When its body is
// `{*}` alone, the dispatcher checks the call against its signature and goes
// on to layer 2; otherwise the dispatcher runs it, and its `{*}` reaches
// layer 2 with the arguments the `proto` was called with.

// The table of remembered choices: a storage cell without traced fields.
// Every slot is 40 bytes:
//
//   + 0   UInt64      hash of the argument types; 0 marks an empty slot
//   + 8   Int32       index of the chosen candidate
//   +12   Int32       number of arguments
//   +16   UInt32 × 6  the type of each argument, see `typeKey`
//
// The slot is picked by the hash alone and overwritten on a collision: the
// table is a cache, and what falls out of it is found again by the walk.
// It holds indices, not references, so the collector has nothing to trace.
enum MultiCache {
	static let slotCount = 64
	static let slotBytes = 40
	static let maximumArity = 6
}

/// What a call of a dispatcher does, in order: the candidates to try, and
/// how the call ends when all of them decline.
public struct MultiPlan: Sendable, Equatable {
	/// The candidates to try, as indices into the candidates of the
	/// dispatcher in declaration order. Every one but the last can decline
	/// the call: its parameters are constrained by more than their types.
	public var candidates: [Int] = []
	/// When not empty, the plan ends in an ambiguity among these
	/// candidates; otherwise a plan whose candidates all decline ends in
	/// "no match".
	public var ambiguous: [Int] = []
	/// Whether the plan is one candidate that cannot decline, chosen by
	/// the types of positional arguments alone: what the dispatcher
	/// remembers for the next call with arguments of the same types.
	public var isCacheable = false

	/// Creates an empty plan: "no match".
	public init() {}

	// In the bytes a call record keeps of a plan: what follows are the
	// candidates of an ambiguity.
	static let ambiguityMark: Int32 = -2
	// In the sorted order of the candidates: the candidate stands here as
	// one that takes arguments its coercions have nothing left to do
	// with.
	static let coercedMark: Int32 = 1 << 30
	// The traits of a candidate the sorted order keeps beside it: it can
	// decline a call, and it has to be bound to know that it takes one.
	static let declines: UInt8 = 1
	static let isBound: UInt8 = 2
	// And: a positional parameter of it coerces its argument.
	static let coerces: UInt8 = 4
}

extension Heap {
	/// Tells whether a value is a dispatcher of `multi` candidates. A
	/// container reference is not; read its content first.
	@inlinable @inline(__always)
	public func isDispatcher(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.dispatcher.raw
	}
}

extension Runtime {
	// MARK: Building

	/// Makes a dispatcher without candidates.
	///
	/// - Parameters:
	///   - name: The name the candidates are declared under, for
	///     messages.
	///   - type: The type of the object: `Sub`, or the type of the
	///     routines the dispatcher stands for.
	/// - Returns: The dispatcher; not rooted.
	public mutating func makeDispatcher(name: String, type: TypeID = .sub) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let nameValue = heap.keep(heap.makeStr(name))
		let candidates = heap.keep(makeEmptyList(type: .list))
		// The untraced bytes have the shape of the entry of code, with a
		// parameter count no call can pass. A method call reads the entry
		// of what the method table holds before it knows what that is; a
		// dispatcher found there then fails the test for the short way
		// and is called the long way, where it chooses its candidate.
		let dispatcher = heap.allocate(
			type: type,
			fieldCount: DispatcherLayout.fieldCount,
			payloadBytes: MemoryLayout<CodeEntry>.stride,
			payloadKind: .dispatcher
		)
		heap.payloadPointer(dispatcher).storeBytes(of: Int32(-1), toByteOffset: 20, as: Int32.self)
		heap.setField(dispatcher, DispatcherLayout.candidates, candidates)
		heap.setField(dispatcher, DispatcherLayout.name, nameValue)
		return .object(dispatcher)
	}

	/// Adds a candidate to a dispatcher.
	///
	/// - Parameters:
	///   - candidate: A closure or a code object; a container is replaced
	///     by its content.
	///   - dispatcher: The dispatcher, in rooted memory.
	/// - Throws: ``Raise`` when either value is not what it has to be.
	public mutating func addCandidate(_ candidate: Value, to dispatcher: Value) throws(Raise) {
		let routine = heap.decont(candidate)
		guard heap.isDispatcher(dispatcher), heap.isInvocable(routine) else {
			throw fail(.invalidOperand, "A multi candidate has to be a routine added to a dispatcher")
		}
		// Both tables describe the old set.
		heap.setField(dispatcher.ref, DispatcherLayout.order, .absent)
		heap.setField(dispatcher.ref, DispatcherLayout.cache, .absent)
		let inherited = heap.field(dispatcher.ref, DispatcherLayout.inherited)
		if inherited.isInt && inherited.intValue > 0 {
			try replaceInherited(routine, in: dispatcher, among: Int(inherited.intValue))
			return
		}
		listPush(heap.field(dispatcher.ref, DispatcherLayout.candidates), routine)
	}

	// Adds a candidate to a dispatcher that started with the candidates of
	// an enclosing scope: one of those with the same signature goes.
	mutating func replaceInherited(_ routine: Value, in dispatcher: Value, among inherited: Int) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(routine)
		let old = heap.field(dispatcher.ref, DispatcherLayout.candidates).ref
		let added = heap.parameters(of: heap.codeObject(of: routine.ref))
		var hidden = -1
		var index = 0
		while index < inherited && hidden < 0 {
			let other = heap.parameters(of: heap.codeObject(of: heap.listSlot(old, Int64(index)).ref))
			if Runtime.haveSameSignature(added, other) {
				hidden = index
			}
			index += 1
		}
		if hidden < 0 {
			listPush(.object(old), routine)
			return
		}
		let fresh = heap.keep(makeEmptyList(type: .list, capacity: heap.listCount(old)))
		index = 0
		while index < heap.listCount(old) {
			if index != hidden {
				listPush(fresh, heap.listSlot(old, Int64(index)))
			}
			index += 1
		}
		listPush(fresh, routine)
		heap.setField(dispatcher.ref, DispatcherLayout.candidates, fresh)
		heap.setField(dispatcher.ref, DispatcherLayout.inherited, .int(Int64(inherited - 1)))
	}

	// Tells whether two signatures take exactly the same calls as far as
	// their parameters say: the same kinds, types, sigils and names in the
	// same order, and no condition on either side.
	//
	// `ignoringInvocant` leaves the invocants out: a method a role brought
	// and one the class declares differ in the type of the invocant alone
	// (`Mu` and the class), and still take the same calls on the class.
	static func haveSameSignature(_ left: [ParameterInfo], _ right: [ParameterInfo], ignoringInvocant: Bool = false) -> Bool {
		let own = left.filter { $0.kind != .arguments && !(ignoringInvocant && $0.isInvocant) }
		let other = right.filter { $0.kind != .arguments && !(ignoringInvocant && $0.isInvocant) }
		guard own.count == other.count else {
			return false
		}
		for (a, b) in zip(own, other) {
			if a.kind != b.kind || a.type != b.type || a.sigil != b.sigil || a.native != b.native
				|| a.definedness != b.definedness || a.isOptional != b.isOptional || a.names != b.names
				|| a.isRW != b.isRW || a.isConstrained || b.isConstrained
			{
				return false
			}
		}
		return true
	}

	/// The candidates of a dispatcher, in declaration order.
	public func candidates(of dispatcher: Value) -> [Value] {
		let list = heap.field(dispatcher.ref, DispatcherLayout.candidates).ref
		var result: [Value] = []
		var index = 0
		while index < heap.listCount(list) {
			result.append(heap.listSlot(list, Int64(index)))
			index += 1
		}
		return result
	}

	/// The candidates of a dispatcher as a call walks them: groups of
	/// indices into ``candidates(of:)``, the group of the narrowest
	/// signatures first.
	///
	/// - Parameter dispatcher: The dispatcher, in rooted memory; the order
	///   is computed, and remembered, if no call has needed it yet.
	///
	/// A candidate with a coercing parameter stands in two groups: where
	/// the type its coercion ends in puts it, and where the type the
	/// coercion starts from does.
	public mutating func candidateGroups(of dispatcher: Value) -> [[Int]] {
		orderItems(of: dispatcher.ref).map { group in group.map { Int($0 & ~MultiPlan.coercedMark) } }
	}

	// The sorted order as a call walks it: groups of items, each the
	// index of a candidate, with `MultiPlan.coercedMark` where the
	// candidate stands as one whose coercions have nothing to do.
	mutating func orderItems(of dispatcher: ObjRef) -> [[Int32]] {
		let cell = candidateOrder(dispatcher)
		let memory = heap.payloadPointer(cell)
		let count = Int(memory.load(as: Int32.self))
		var groups: [[Int32]] = []
		var group: [Int32] = []
		var position = 0
		while position < count {
			let item = memory.load(fromByteOffset: 4 + 4 * position, as: Int32.self)
			if item < 0 {
				groups.append(group)
				group = []
			} else {
				group.append(item)
			}
			position += 1
		}
		return groups
	}

	// The candidates of one group of the sorted order that take a call,
	// as indices, without those in `taken`: a candidate that stands in
	// two groups is looked at where the call reaches it first.
	//
	// A candidate with a coercing parameter takes an argument of the type
	// the coercion ends in or of the type it starts from, and no other
	// (`Int(Str)` takes no `Rat`); where it stands marked, only one of the
	// end type. `traits` are the bytes `candidateTraits` gives.
	mutating func fitting(
		_ group: [Int32], of candidates: ObjRef, _ call: CallArguments, without taken: [Int], _ traits: UnsafeRawPointer
	) -> [Int] {
		var result: [Int] = []
		for item in group {
			let index = Int(item & ~MultiPlan.coercedMark)
			if taken.contains(index) || result.contains(index) {
				continue
			}
			let candidate = heap.listSlot(candidates, Int64(index)).ref
			guard accepts(candidate, call) else {
				continue
			}
			if traits.load(fromByteOffset: index, as: UInt8.self) & MultiPlan.coerces != 0,
				!arrivesCoerced(candidate, call, orFromSource: item & MultiPlan.coercedMark == 0)
			{
				continue
			}
			result.append(index)
		}
		return result
	}

	/// Chooses the candidate a call with the given arguments would run,
	/// without running it.
	///
	/// - Parameters:
	///   - dispatcher: A dispatcher.
	///   - arguments: The arguments of the call.
	/// - Returns: The candidate. It is held by the dispatcher, so it stays
	///   alive as long as the dispatcher does.
	/// - Throws: ``Raise`` when no candidate accepts the arguments
	///   (`X::Multi::NoMatch`) or several of the same group do
	///   (`X::Multi::Ambiguous`).
	public mutating func resolveMulti(_ dispatcher: Value, _ arguments: [Value]) throws(Raise) -> Value {
		let target = heap.decont(dispatcher)
		guard heap.isDispatcher(target) else {
			throw notCallable(target)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let first = heap.protect(target)
		for argument in arguments {
			heap.protect(argument)
		}
		let base = UnsafePointer(heap.scopedRootPointer(first)) + 1
		let call = CallArguments(positional: base, positionalCount: arguments.count, names: nil, named: nil, namedCount: 0)
		return .object(try chooseCandidate(target.ref, call))
	}

	/// The plan a call with the given arguments would follow, without
	/// running anything.
	///
	/// - Parameters:
	///   - dispatcher: A dispatcher.
	///   - arguments: The positional arguments of the call.
	///   - named: The arguments passed by name.
	/// - Returns: The plan. Without candidates and without an ambiguity it
	///   stands for "no match".
	/// - Throws: ``Raise`` when `dispatcher` is not one.
	public mutating func dispatchPlan(
		_ dispatcher: Value,
		_ arguments: [Value],
		named: [(name: String, value: Value)] = []
	) throws(Raise) -> MultiPlan {
		let target = heap.decont(dispatcher)
		guard heap.isDispatcher(target) else {
			throw notCallable(target)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let first = heap.protect(target)
		for argument in arguments {
			heap.protect(argument)
		}
		for argument in named {
			heap.protect(argument.value)
		}
		let names = UnsafeMutablePointer<UInt32>.allocate(capacity: max(named.count, 1))
		defer { names.deallocate() }
		for (index, argument) in named.enumerated() {
			names[index] = symbols.intern(argument.name).id
		}
		let base = UnsafePointer(heap.scopedRootPointer(first)) + 1
		let call = CallArguments(
			positional: base,
			positionalCount: arguments.count,
			names: UnsafePointer(names),
			named: base + arguments.count,
			namedCount: named.count
		)
		return buildPlan(target.ref, call)
	}

	/// The candidates a call still has to try after the one that holds a
	/// record of it: what the frame of a constrained candidate remembers.
	///
	/// - Parameter record: The record of a call, as the hidden parameter
	///   of a constrained candidate holds it.
	/// - Returns: The candidates in the order they would be tried; empty
	///   for a record without a plan, and for anything that is no record.
	public func remainingCandidates(ofCallRecord record: Value) -> [Value] {
		guard record.isObject, heap.typeID(of: record) == .storage,
			Int(heap.header(of: record.ref).fieldCount) == CallRecordLayout.fieldCount
		else {
			return []
		}
		let dispatcher = heap.field(record.ref, CallRecordLayout.dispatcher)
		let remaining = heap.field(record.ref, CallRecordLayout.remaining)
		guard heap.isDispatcher(dispatcher), remaining.isObject else {
			return []
		}
		let all = candidates(of: dispatcher)
		var result: [Value] = []
		for index in planIndices(remaining.ref) {
			if index < 0 {
				break
			}
			result.append(all[Int(index)])
		}
		return result
	}

	// The numbers a cell of a plan holds: indices of candidates, and after
	// `MultiPlan.ambiguityMark` the candidates of an ambiguity.
	func planIndices(_ cell: ObjRef) -> [Int32] {
		let bytes = heap.bytes(of: cell)
		var result: [Int32] = []
		var offset = 0
		while offset + 4 <= bytes.count {
			result.append(bytes.loadUnaligned(fromByteOffset: offset, as: Int32.self))
			offset += 4
		}
		return result
	}

	// MARK: The choice

	// What the cache knows an argument by: its type, whether it is an
	// instance or the type object, and whether it was passed in a
	// container. Two arguments with the same key are the same to every
	// signature without conditions and without native parameters.
	@inline(__always)
	func typeKey(_ argument: Value) -> UInt32 {
		let value = heap.decont(argument)
		let type = heap.typeID(of: value).raw
		// An instance of `Failure` is an instance to a candidate that asks
		// for one, though it carries the mark of a type object: its key
		// is not that of the type object `Failure`.
		let isTypeObject = !heap.isInstance(value)
		// Whether the container is a native one is not in the key: reading
		// that costs every call two more loads per argument. A dispatcher
		// with a native parameter among its candidates remembers nothing
		// instead (`chooseSlowly`).
		return type << 2 | (argument.isContainer ? 2 : 0) | (isTypeObject ? 0 : 1)
	}

	// Tells whether some candidate has a native positional parameter.
	func hasNativeCandidate(_ candidates: ObjRef) -> Bool {
		var index = 0
		while index < heap.listCount(candidates) {
			let info = heap.codePayload(heap.codeObject(of: heap.listSlot(candidates, Int64(index)).ref))
			let table = UnsafePointer(info.pointee.bindings)
			var position = 0
			while position < Int(info.pointee.positionalCount) {
				// A parameter that looks into its argument tells two
				// arguments of one type apart as well: what an array is
				// held to, or what code takes, is no more in the key than
				// a native container is.
				if table[position].native != ParameterInfo.Native.none.rawValue
					|| table[position].more & ParameterBinding.looksInside != 0
				{
					return true
				}
				position += 1
			}
			index += 1
		}
		return false
	}

	// The kind of native variable an argument is: 0 for none, 1 for an
	// integer with a sign, 2 for one without, 3 for a number, 4 for a
	// string.
	@inline(__always)
	mutating func nativeFamily(ofArgument argument: Value) -> UInt8 {
		guard argument.isContainer, heap.typeID(of: argument) == .scalar else {
			return 0
		}
		let descriptor = heap.field(argument.ref, ScalarLayout.descriptor).ref
		if descriptor == core.vivifyDescriptor {
			// The stand-in for an element of an array: of the kind of
			// the elements when the array is one of a native type. It
			// goes on as it is, so that a parameter that keeps its
			// argument writes into the array.
			return nativeFamily(ofElementStandIn: argument.ref)
		}
		let flags = DescriptorFlags(rawValue: heap.aux(of: descriptor))
		if flags.contains(.nativeInt) {
			return flags.contains(.nativeUnsigned) ? 2 : 1
		}
		if flags.contains(.nativeNum) {
			return 3
		}
		return flags.contains(.nativeStr) ? 4 : 0
	}

	// The same for the stand-in of an element (`VivifierLayout`): the kind
	// of the elements of the array it stands in, 0 when that is no array
	// of a native type.
	@inline(never)
	mutating func nativeFamily(ofElementStandIn container: ObjRef) -> UInt8 {
		guard Int(heap.header(of: container).fieldCount) > VivifierLayout.array else {
			return 0
		}
		let array = heap.field(container, VivifierLayout.array)
		guard heap.isPacked(array) else {
			return 0
		}
		return Runtime.nativeFamily(packedElement(of: array.ref).rawValue)
	}

	// The same for the native type of a parameter, by its raw number.
	static func nativeFamily(_ raw: UInt8) -> UInt8 {
		guard let native = ParameterInfo.Native(rawValue: raw) else {
			return 0
		}
		switch native.kind {
		case .int:
			return native.isUnsigned ? 2 : 1
		case .num:
			return 3
		case .str:
			return 4
		default:
			return 0
		}
	}

	// The candidate for a call. The dispatcher and the arguments are rooted
	// by the caller.
	mutating func chooseCandidate(_ dispatcher: ObjRef, _ call: CallArguments) throws(Raise) -> ObjRef {
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		let arguments = call.positional
		let count = call.positionalCount
		// A choice is remembered by the types of the positional arguments;
		// one that also depends on the names passed is made anew.
		//
		// This function is the whole of a remembered choice. Everything
		// else a choice can need is in `chooseSlowly`, which is not
		// inlined: what the plan of a call takes (arrays, their cleanup)
		// must not lie in the frame of this function.
		guard count <= MultiCache.maximumArity && call.namedCount == 0 else {
			return try chooseSlowly(dispatcher, call, hash: 0, slotOffset: -1)
		}

		var hash: UInt64 = 0xCBF2_9CE4_8422_2325 ^ UInt64(count)
		var position = 0
		while position < count {
			hash = (hash ^ UInt64(typeKey(arguments[position]))) &* 0x0000_0100_0000_01B3
			position += 1
		}
		// Zero marks an empty slot.
		hash |= 1
		let slotOffset = Int((hash >> 1) % UInt64(MultiCache.slotCount)) * MultiCache.slotBytes

		let cache = heap.field(dispatcher, DispatcherLayout.cache)
		if cache.isObject {
			let slot = heap.payloadPointer(cache.ref) + slotOffset
			if slot.load(as: UInt64.self) == hash && Int(slot.load(fromByteOffset: 12, as: Int32.self)) == count {
				var same = true
				position = 0
				while position < count {
					if slot.load(fromByteOffset: 16 + 4 * position, as: UInt32.self) != typeKey(arguments[position]) {
						same = false
						break
					}
					position += 1
				}
				if same {
					vmStatistics.multiCacheHits += 1
					let index = Int(slot.load(fromByteOffset: 8, as: Int32.self))
					return heap.listSlot(candidates, Int64(index)).ref
				}
			}
		}

		vmStatistics.multiCacheMisses += 1
		return try chooseSlowly(dispatcher, call, hash: hash, slotOffset: slotOffset)
	}

	// The choice the table of remembered choices does not answer: the plan
	// of the call is made, and its first candidate is the answer. With a
	// slot of the table (`slotOffset` not negative), a plan that can be
	// remembered is entered there under `hash`.
	@inline(never)
	mutating func chooseSlowly(_ dispatcher: ObjRef, _ call: CallArguments, hash: UInt64, slotOffset: Int) throws(Raise) -> ObjRef {
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		let arguments = call.positional
		let count = call.positionalCount
		let plan = buildPlan(dispatcher, call)
		let index = try firstOfPlan(plan, dispatcher, call)
		// Only a plan that is one candidate which cannot decline depends
		// on the types alone, also among candidates with named parameters:
		// which of them a call without names satisfies is the same every
		// time. Any other plan is made anew for every call. So is every
		// plan of a dispatcher with a native parameter among its
		// candidates: whether an argument is a native variable is not
		// part of what the table knows an argument by.
		guard plan.isCacheable, slotOffset >= 0, !hasNativeCandidate(candidates) else {
			return heap.listSlot(candidates, Int64(index)).ref
		}
		var position = 0
		var table = heap.field(dispatcher, DispatcherLayout.cache)
		if !table.isObject {
			let cell = heap.allocate(type: .storage, payloadBytes: MultiCache.slotCount * MultiCache.slotBytes)
			table = .object(cell)
			heap.setField(dispatcher, DispatcherLayout.cache, table)
		}
		let slot = heap.payloadPointer(table.ref) + slotOffset
		slot.storeBytes(of: hash, as: UInt64.self)
		slot.storeBytes(of: Int32(index), toByteOffset: 8, as: Int32.self)
		slot.storeBytes(of: Int32(count), toByteOffset: 12, as: Int32.self)
		position = 0
		while position < count {
			slot.storeBytes(of: typeKey(arguments[position]), toByteOffset: 16 + 4 * position, as: UInt32.self)
			position += 1
		}
		return heap.listSlot(candidates, Int64(index)).ref
	}

	// Tells whether a candidate accepts a call: the number of positional
	// arguments fits, each is of the type its parameter asks for, every
	// named parameter the candidate requires is passed with a value of its
	// type, and no name is passed that the candidate has no use for. A type
	// object passes as its type. A native parameter takes a native variable
	// only, and one declared `is rw` a container only. The conditions of
	// constrained parameters are not looked at: the candidate checks them
	// itself when it is entered.
	//
	// Declared `mutating` though it changes nothing: it asks the rule of
	// the binding, which is, so that neither is handed a copy of the
	// runtime.
	//
	// `givenVariables` answers as if every argument were a variable: the
	// failure of a dispatch asks so, to tell the candidates that only
	// want something to write to from those that do not fit at all.
	mutating func accepts(_ candidate: ObjRef, _ call: CallArguments, givenVariables: Bool = false) -> Bool {
		let code = heap.codeObject(of: candidate)
		let info = heap.codePayload(code)
		let flags = SignatureFlags(rawValue: info.pointee.signatureFlags)
		let count = call.positionalCount
		let most = Int(info.pointee.positionalCount)
		if count < Int(info.pointee.requiredParameterCount) {
			return false
		}
		if count > most && !flags.contains(.slurpyPositional) && !flags.contains(.capture) {
			return false
		}
		// The positional parameters are the first ones of the signature.
		// Read from the table of plain numbers, as the binding reads them.
		let table = UnsafePointer(info.pointee.bindings)
		// The parameters behind `;;` take no part in the choice: what
		// they ask is asked when the candidate chosen is bound.
		var judged = most
		let front = Int(heap.signatureNotes(ofCode: code).multiInvocantCount)
		if front >= 0 && front < judged {
			judged = front
		}
		var position = 0
		while position < count && position < judged {
			let argument = call.positional[position]
			let value = heap.decont(argument)
			let parameter = table + position
			// The rule of the binding: the type and what is asked about
			// being defined for a parameter of one value; for an array, a
			// hash or a routine parameter the role of the sigil, and,
			// where the parameter asks, what the argument holds, returns
			// or takes.
			if heap.typeID(of: value) == .null {
				return false
			}
			if parameter.pointee.sigil == ParameterInfo.Sigil.scalar.rawValue {
				if scalarRefusal(value, parameter) != .none {
					return false
				}
			} else if sigilRefusal(value, parameter, code, position, forChoice: true) != .none {
				return false
			}
			let bits = parameter.pointee.flags
			// A candidate does not unbox: a native parameter takes a
			// native variable of its own kind and nothing else. Integers
			// with and without a sign are two kinds; the sizes of one
			// kind are not told apart. What an array parameter of a
			// native type takes was asked above.
			if parameter.pointee.native != ParameterInfo.Native.none.rawValue
				&& parameter.pointee.sigil == ParameterInfo.Sigil.scalar.rawValue
				&& nativeFamily(ofArgument: argument) != Runtime.nativeFamily(parameter.pointee.native)
			{
				return false
			}
			// An array parameter of a native type takes an array whose
			// elements are of that kind and no other: one that does not
			// fit is no candidate, instead of a failed binding later.
			if parameter.pointee.native != ParameterInfo.Native.none.rawValue
				&& parameter.pointee.sigil == ParameterInfo.Sigil.array.rawValue
			{
				guard heap.isPacked(value),
					Runtime.nativeFamily(packedElement(of: value.ref).rawValue) == Runtime.nativeFamily(parameter.pointee.native)
				else {
					return false
				}
			}
			if bits & ParameterBinding.wantsContainer != 0 && !argument.isContainer && !givenVariables {
				return false
			}
			position += 1
		}
		if !flags.contains(.binds) {
			return call.namedCount == 0 || flags.contains(.ignoresNamed)
		}
		var slot = 0
		while slot < Int(info.pointee.slotCount) {
			let parameter = table + slot
			slot += 1
			guard parameter.pointee.kind == ParameterInfo.Kind.named.rawValue else {
				continue
			}
			let found = namedArgument(for: parameter, info, call)
			if found < 0 {
				if parameter.pointee.flags & ParameterBinding.optional == 0 {
					return false
				}
				continue
			}
			// The value passed under the name has to fit as well: the
			// candidates of a group are told apart by it.
			guard let named = call.named else {
				continue
			}
			let value = heap.decont(named[found])
			if parameter.pointee.sigil == ParameterInfo.Sigil.scalar.rawValue {
				// The type alone: what a named parameter asks about being
				// defined is left to the binding of the candidate.
				if scalarRefusal(value, parameter) == .type {
					return false
				}
			} else if parameter.pointee.more & ParameterBinding.looksInside != 0,
				sigilRefusal(value, parameter, code, slot - 1, forChoice: true) != .none
			{
				// A named array, hash or routine parameter is looked at
				// only when it asks what its argument holds.
				return false
			}
		}
		if call.namedCount > 0 && !flags.contains(.slurpyNamed) && !flags.contains(.capture) && !flags.contains(.ignoresNamed) {
			var index = 0
			while index < call.namedCount {
				if !isDeclaredName(call, index, info) {
					return false
				}
				index += 1
			}
		}
		return true
	}

	// Tells whether a candidate takes exactly as many positional arguments
	// as a call passes, with no parameter that could be left out or could
	// take more.
	func hasExactArity(_ candidate: ObjRef, _ count: Int) -> Bool {
		let info = heap.codePayload(heap.codeObject(of: candidate))
		let flags = SignatureFlags(rawValue: info.pointee.signatureFlags)
		return Int(info.pointee.positionalCount) == count
			&& Int(info.pointee.requiredParameterCount) == count
			&& !flags.contains(.slurpyPositional)
			&& !flags.contains(.capture)
	}

	// The type that stands for the role a sigil asks for.
	func sigilRole(_ sigil: UInt8) -> TypeID {
		switch sigil {
		case ParameterInfo.Sigil.array.rawValue:
			return classSupport.positionalRole
		case ParameterInfo.Sigil.hash.rawValue:
			return classSupport.associativeRole
		case ParameterInfo.Sigil.code.rawValue:
			return classSupport.callableRole
		default:
			return .any
		}
	}

	func signatureFlags(ofCandidate candidate: ObjRef) -> SignatureFlags {
		SignatureFlags(rawValue: heap.codePayload(heap.codeObject(of: candidate)).pointee.signatureFlags)
	}

	// The slow way to a candidate: the plan of a call, see the head of
	// this file. Nothing is run; the dispatcher and the arguments are
	// rooted by the caller.
	mutating func buildPlan(_ dispatcher: ObjRef, _ call: CallArguments) -> MultiPlan {
		var plan = MultiPlan()
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		// Whether a candidate can decline, or has to be bound, was found
		// out when the candidates were sorted.
		let traits = candidateTraits(dispatcher)
		for group in orderItems(of: dispatcher) {
			if !plan.ambiguous.isEmpty {
				// Behind an ambiguity only what the failure lists.
				plan.ambiguous.append(contentsOf: self.fitting(group, of: candidates, call, without: plan.ambiguous, traits))
				continue
			}
			var fitting = self.fitting(group, of: candidates, call, without: plan.candidates, traits)
			var needsBinding = false
			for index in fitting where traits.load(fromByteOffset: index, as: UInt8.self) & MultiPlan.isBound != 0 {
				needsBinding = true
			}
			if fitting.isEmpty {
				continue
			}
			if needsBinding {
				// Tried in the order they were declared; one that cannot
				// decline is where the plan ends.
				for index in fitting {
					plan.candidates.append(index)
					if traits.load(fromByteOffset: index, as: UInt8.self) & MultiPlan.declines == 0 {
						plan.isCacheable = plan.candidates.count == 1 && call.namedCount == 0
						return plan
					}
				}
				continue
			}
			if fitting.count > 1 {
				var defaults: [Int] = []
				for index in fitting where signatureFlags(ofCandidate: heap.listSlot(candidates, Int64(index)).ref).contains(.isDefault) {
					defaults.append(index)
				}
				if defaults.count == 1 {
					fitting = defaults
				} else {
					var exact: [Int] = []
					for index in defaults.isEmpty ? fitting : defaults where hasExactArity(heap.listSlot(candidates, Int64(index)).ref, call.positionalCount) {
						exact.append(index)
					}
					if exact.count == 1 {
						fitting = exact
					}
				}
			}
			if fitting.count == 1 {
				plan.candidates.append(fitting[0])
				plan.isCacheable = plan.candidates.count == 1 && call.namedCount == 0
				return plan
			}
			if tieIsLeftToBuiltin(dispatcher, fitting) {
				// What is described of a built-in routine does not tell
				// these apart: the routine itself takes the call.
				continue
			}
			plan.ambiguous = fitting
		}
		return plan
	}

	// The candidate a call starts with, or the failure its plan stands for.
	mutating func firstOfPlan(_ plan: MultiPlan, _ dispatcher: ObjRef, _ call: CallArguments) throws(Raise) -> Int {
		if let first = plan.candidates.first {
			return first
		}
		if !plan.ambiguous.isEmpty {
			throw ambiguousCall(dispatcher, plan.ambiguous, call)
		}
		throw noMatchingCandidate(dispatcher, call)
	}

	// Every candidate behind one of them that takes the arguments of a
	// call by number, type and name, in the order a call walks them, as
	// the bytes a call record keeps. This is the plan of the call carried
	// on past the candidate at which a call ends: the groups in order, and
	// in a group the candidates in the order they were declared. Of
	// several candidates of a group none of which has to be bound, the
	// only one declared `is default`, or the only one of exactly the
	// call's arity, stands for the group; where that settles nothing, the
	// mark of an ambiguity comes in front of them, once, and everything
	// behind it follows as it is. A candidate that declines its call fails
	// at the mark; a call that goes on of its own accord passes it.
	//
	// `own` is the code of the candidate; without it among the candidates
	// that take the call, nothing is behind it. The dispatcher and the
	// arguments are rooted by the caller.
	mutating func candidatesBehind(_ own: ObjRef, of dispatcher: ObjRef, _ call: CallArguments) -> [UInt8] {
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		let numbers = walkOrder(of: dispatcher, call)
		var position = -1
		for (place, number) in numbers.enumerated() where number >= 0 {
			if heap.codeObject(of: heap.listSlot(candidates, Int64(number)).ref) == own {
				position = place
				break
			}
		}
		guard position >= 0 else {
			return []
		}
		var bytes: [UInt8] = []
		for number in numbers[(position + 1)...] {
			withUnsafeBytes(of: number) { bytes.append(contentsOf: $0) }
		}
		return bytes
	}

	// The candidates that take the arguments of a call by number, type
	// and name, in the order a call walks them, with the mark of an
	// ambiguity where one stands; see `candidatesBehind`.
	mutating func walkOrder(of dispatcher: ObjRef, _ call: CallArguments) -> [Int32] {
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		var numbers: [Int32] = []
		var marked = false
		var taken: [Int] = []
		let traits = candidateTraits(dispatcher)
		for group in orderItems(of: dispatcher) {
			var fitting = self.fitting(group, of: candidates, call, without: taken, traits)
			taken.append(contentsOf: fitting)
			var needsBinding = false
			for index in fitting where traits.load(fromByteOffset: index, as: UInt8.self) & MultiPlan.isBound != 0 {
				needsBinding = true
			}
			if fitting.isEmpty {
				continue
			}
			if !marked && !needsBinding && fitting.count > 1 {
				var defaults: [Int] = []
				for index in fitting where signatureFlags(ofCandidate: heap.listSlot(candidates, Int64(index)).ref).contains(.isDefault) {
					defaults.append(index)
				}
				if defaults.count == 1 {
					fitting = defaults
				} else {
					var exact: [Int] = []
					for index in defaults.isEmpty ? fitting : defaults where hasExactArity(heap.listSlot(candidates, Int64(index)).ref, call.positionalCount) {
						exact.append(index)
					}
					if exact.count == 1 {
						fitting = exact
					}
				}
				if fitting.count > 1 {
					if tieIsLeftToBuiltin(dispatcher, fitting) {
						continue
					}
					numbers.append(MultiPlan.ambiguityMark)
					marked = true
				}
			}
			for index in fitting {
				numbers.append(Int32(index))
			}
		}
		return numbers
	}

	// MARK: What a routine is made of

	/// The candidates of a routine in the order they were declared: of a
	/// dispatcher its candidates, of a built-in routine that was described
	/// with candidates one value for each, of anything else that can be
	/// called the routine itself.
	///
	/// - Parameter routine: A closure, a code object or a dispatcher; a
	///   container is replaced by its content.
	/// - Returns: The candidates; empty for a value that cannot be called.
	///   They are held by the routine, or kept by the runtime, and stay
	///   alive as long as the routine does.
	public mutating func candidateValues(of routine: Value) -> [Value] {
		let value = heap.decont(routine)
		if heap.isDispatcher(value) {
			return shownCandidates(of: value)
		}
		guard heap.isInvocable(value) else {
			return []
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(value)
		if let described = describedDispatcher(ofCallable: value) {
			return shownCandidates(of: described)
		}
		return [value]
	}

	/// The candidates of a routine that take a call by the number, the
	/// types and the names of its arguments, in the order a call would try
	/// them, without running anything. Conditions on parameters are not
	/// looked at.
	///
	/// - Parameters:
	///   - routine: A closure, a code object or a dispatcher; a container
	///     is replaced by its content.
	///   - arguments: The positional arguments of the call.
	///   - named: The arguments passed by name.
	/// - Returns: The candidates; for a routine that is no dispatcher, the
	///   routine itself when its signature takes the call.
	/// - Throws: ``Raise`` when `routine` cannot be called.
	public mutating func acceptingCandidates(
		of routine: Value,
		_ arguments: [Value],
		named: [(name: String, value: Value)] = []
	) throws(Raise) -> [Value] {
		let target = heap.decont(routine)
		guard heap.isDispatcher(target) || heap.isInvocable(target) else {
			throw notCallable(target)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let first = heap.protect(target)
		for argument in arguments {
			heap.protect(argument)
		}
		for argument in named {
			heap.protect(argument.value)
		}
		let names = UnsafeMutablePointer<UInt32>.allocate(capacity: max(named.count, 1))
		defer { names.deallocate() }
		for (index, argument) in named.enumerated() {
			names[index] = symbols.intern(argument.name).id
		}
		let base = UnsafePointer(heap.scopedRootPointer(first)) + 1
		let call = CallArguments(
			positional: base,
			positionalCount: arguments.count,
			names: UnsafePointer(names),
			named: base + arguments.count,
			namedCount: named.count
		)
		// A built-in routine with described candidates answers through
		// the dispatcher made of them, which the runtime keeps.
		var chooser = target
		if !heap.isDispatcher(target), let described = describedDispatcher(ofCallable: target) {
			chooser = described
		}
		guard heap.isDispatcher(chooser) else {
			return accepts(target.ref, call) ? [target] : []
		}
		let all = candidates(of: chooser)
		// The native function behind described candidates is not one of
		// them.
		let hidden = heap.field(chooser.ref, DispatcherLayout.described).isObject ? fallbackIndex(of: chooser.ref) : -1
		var result: [Value] = []
		for number in walkOrder(of: chooser.ref, call) where number >= 0 && Int(number) != hidden {
			result.append(all[Int(number)])
		}
		return result
	}

	// The candidate a constrained candidate that declines its call hands
	// the call on to, and the rest of the plan behind it. Fails the way the
	// plan ends when nothing is left: no match, or an ambiguity.
	mutating func nextCandidate(ofRecord record: ObjRef) throws(Raise) -> ObjRef {
		let dispatcher = heap.field(record, CallRecordLayout.dispatcher).ref
		let numbers = planIndices(heap.field(record, CallRecordLayout.remaining).ref)
		let call = callArguments(of: record)
		guard let first = numbers.first else {
			throw noMatchingCandidate(dispatcher, call)
		}
		if first == MultiPlan.ambiguityMark {
			throw ambiguousCall(dispatcher, numbers.dropFirst().map { Int($0) }, call)
		}
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		return heap.listSlot(candidates, Int64(first)).ref
	}

	// MARK: The sorted order

	// The cell that holds the sorted candidates: a count of items, then the
	// items, each the index of a candidate or -1 for the end of a group.
	// Computed on first use after a change of the set.
	mutating func candidateOrder(_ dispatcher: ObjRef) -> ObjRef {
		let existing = heap.field(dispatcher, DispatcherLayout.order)
		if existing.isObject {
			return existing.ref
		}
		var items: [Int32] = []
		for group in sortCandidates(dispatcher) {
			items.append(contentsOf: group)
			items.append(-1)
		}
		// What a call asks of every candidate that fits, found out once:
		// one byte per candidate, in declaration order, behind the items.
		// Bit 0: the candidate can decline a call; bit 1: it has to be
		// bound to know that it takes one.
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		var traits: [UInt8] = []
		var index = 0
		while index < heap.listCount(candidates) {
			let candidate = heap.listSlot(candidates, Int64(index)).ref
			var bits: UInt8 = 0
			if canDecline(candidate) {
				bits |= MultiPlan.declines
			}
			if needsBinding(candidate) {
				bits |= MultiPlan.isBound
			}
			if coercesPositional(candidate) {
				bits |= MultiPlan.coerces
			}
			traits.append(bits)
			index += 1
		}
		// The dispatcher is rooted by the caller; the order is plain data
		// until it is stored.
		let cell = heap.allocate(type: .storage, payloadBytes: 4 * (items.count + 1) + traits.count)
		let memory = heap.payloadPointer(cell)
		memory.storeBytes(of: Int32(items.count), as: Int32.self)
		for (position, item) in items.enumerated() {
			memory.storeBytes(of: item, toByteOffset: 4 + 4 * position, as: Int32.self)
		}
		for (position, bits) in traits.enumerated() {
			memory.storeBytes(of: bits, toByteOffset: 4 + 4 * items.count + position, as: UInt8.self)
		}
		heap.setField(dispatcher, DispatcherLayout.order, .object(cell))
		return cell
	}

	// The bytes of the candidates' traits in the cell of the sorted
	// order, one per candidate; see `candidateOrder`. Valid while the
	// dispatcher keeps the cell: until a candidate is added.
	@inline(__always)
	mutating func candidateTraits(_ dispatcher: ObjRef) -> UnsafeRawPointer {
		let memory = heap.payloadPointer(candidateOrder(dispatcher))
		return UnsafeRawPointer(memory) + 4 + 4 * Int(memory.load(as: Int32.self))
	}

	// What the order of the candidates looks at in one signature.
	struct CandidateShape {
		// What the order looks at in one positional parameter.
		struct Position {
			// The type by name: the role of the sigil for an array, a
			// hash or a routine parameter.
			var type: TypeID
			var isNative: Bool
			var isConstrained: Bool
			var isRW: Bool
			// The invocant of a method a role brought: it stands for
			// whatever class the role was composed into, which the
			// method does not know.
			var isOpenInvocant: Bool
		}

		// The positional parameters, in order.
		var positions: [Position]
		// The fewest positional arguments the candidate takes.
		var required: Int
		// Whether a parameter takes whatever positional arguments are left.
		var takesRest: Bool
		// Whether the candidate has to be bound to know that it takes a
		// call: a constrained or a named parameter.
		var needsBinding: Bool
	}

	// Tells whether what constrains a parameter is a coercion and nothing
	// else (`Int() $x`): the candidate takes every value of the type the
	// coercion starts from, and cannot decline one.
	mutating func onlyCoerces(_ parameter: ParameterInfo) -> Bool {
		guard coercion(of: parameter) != nil else {
			return false
		}
		return parameter.constraint < 0 && !parameter.isLiteral && !parameter.hasShape && !parameter.shown.contains(" where ")
	}

	// The coercion a scalar parameter is written with (`Int() $x`,
	// `Int(Str) $x`): the type it ends in and the type it starts from,
	// each as the one type of the hierarchy that stands for it in the
	// order of the candidates. The description of the parameter keeps the
	// coercion in its text alone; nil for a parameter that takes its
	// argument as it is.
	mutating func coercion(of parameter: ParameterInfo) -> (target: TypeID, source: TypeID)? {
		guard !coercionRecords.isEmpty, parameter.isConstrained, parameter.sigil == .scalar,
			let type = coercionType(ofParameter: parameter), let record = coercionRecords[type.raw], record.source != .null
		else {
			return nil
		}
		return (bindingType(of: record.target) ?? record.target, bindingType(of: record.source) ?? record.source)
	}

	// Tells whether a candidate can decline a call it accepts by number,
	// type and name: some parameter of it is constrained by more than a
	// coercion. Declared `mutating` so that it is handed no copy of the
	// runtime.
	mutating func canDecline(_ candidate: ObjRef) -> Bool {
		let info = heap.codePayload(heap.codeObject(of: candidate))
		guard SignatureFlags(rawValue: info.pointee.signatureFlags).contains(.constrained) else {
			return false
		}
		for parameter in info.pointee.owner.parameters where parameter.isConstrained {
			if !onlyCoerces(parameter) && !Runtime.onlyCapturesType(parameter) {
				return true
			}
		}
		return false
	}

	// Tells whether a candidate has to be bound to know that it takes a
	// call: a named parameter, or one that can decline.
	mutating func needsBinding(_ candidate: ObjRef) -> Bool {
		signatureFlags(ofCandidate: candidate).contains(.named) || canDecline(candidate)
	}

	// Tells whether a candidate has a positional parameter with a coercion
	// that takes part in the order: such a candidate is sorted twice, see
	// `sortCandidates`.
	mutating func coercesPositional(_ candidate: ObjRef) -> Bool {
		guard !coercionRecords.isEmpty else {
			return false
		}
		let info = heap.codePayload(heap.codeObject(of: candidate))
		let parameters = Array(info.pointee.owner.parameters.prefix(Int(info.pointee.positionalCount)))
		for parameter in parameters where parameter.isMultiInvocant {
			if coercion(of: parameter) != nil {
				return true
			}
		}
		return false
	}

	// Tells whether every argument of a call that goes to a coercing
	// parameter of a candidate is of the type the coercion ends in
	// already: the call is one the candidate takes as if the parameter
	// were of that type.
	//
	// With `orFromSource`, an argument of the type the coercion starts
	// from passes as well: what the candidate takes at all.
	mutating func arrivesCoerced(_ candidate: ObjRef, _ call: CallArguments, orFromSource: Bool) -> Bool {
		let info = heap.codePayload(heap.codeObject(of: candidate))
		var position = 0
		let parameters = Array(info.pointee.owner.parameters.prefix(Int(info.pointee.positionalCount)))
		for parameter in parameters {
			defer { position += 1 }
			guard position < call.positionalCount, parameter.isMultiInvocant, let record = coercion(of: parameter) else {
				continue
			}
			let argument = heap.decont(call.positional[position])
			let type = heap.typeID(of: argument)
			if typeConforms(type, to: record.target) {
				// Of the type the coercion ends in, type object or not:
				// nothing is converted, so the source has nothing to ask.
				continue
			}
			if orFromSource && (record.source == .mu || typeConforms(type, to: record.source))
				// `Int(Cool:D)` converts no type object.
				&& isDefinedAsSourceAsks(argument, parameter)
			{
				continue
			}
			return false
		}
		return true
	}

	// Whether an argument is defined the way the source of a parameter's
	// coercion asks (`Int(Cool:D)`); true for a source that does not ask.
	// Declared `mutating` so that it is handed no copy of the runtime.
	mutating func isDefinedAsSourceAsks(_ argument: Value, _ parameter: ParameterInfo) -> Bool {
		guard let type = coercionType(ofParameter: parameter), let record = coercionRecords[type.raw],
			let source = coercionRecords[record.source.raw], source.source == .null
		else {
			return true
		}
		return fitsDefinedness(argument, source.definedness)
	}

	// The class a role gave this very candidate to; null when no role
	// brought it. The classes are walked one by one: this runs when the
	// order of a dispatcher is computed, which is once for a set of
	// candidates, and only for a candidate whose invocant has no type.
	// Declared `mutating` though it changes nothing, so that it is not
	// handed a copy of the runtime.
	@inline(never)
	mutating func roleCandidateHome(_ candidate: ObjRef) -> TypeID {
		var raw: UInt32 = 1
		let last = UInt32(types.count)
		while raw <= last {
			let type = TypeID(raw: raw)
			raw += 1
			guard let info = types.classInfo(type), !info.pointee.roleMethods.isEmpty else {
				continue
			}
			for entry in info.pointee.roleMethods where entry.code == candidate {
				return type
			}
		}
		return .null
	}

	// Whether what makes a parameter more than its type is only that it
	// names the type of its argument (`::T`): that takes every argument
	// the type takes, so it orders nothing among the candidates.
	static func onlyCapturesType(_ parameter: ParameterInfo) -> Bool {
		!parameter.typeCaptureNames.isEmpty && parameter.constraint < 0 && !parameter.isLiteral && !parameter.hasShape
			&& !parameter.shown.contains(" where ")
	}

	// `asSource` reads a coercing parameter as one of the type the
	// coercion starts from; without it, as one of the type it ends in.
	mutating func candidateShape(_ candidate: ObjRef, asSource: Bool = true) -> CandidateShape {
		let code = heap.codeObject(of: candidate)
		let info = heap.codePayload(code)
		let flags = SignatureFlags(rawValue: info.pointee.signatureFlags)
		var positional: [CandidateShape.Position] = []
		var declines = false
		for parameter in info.pointee.owner.parameters
		where parameter.isConstrained && !onlyCoerces(parameter) && !Runtime.onlyCapturesType(parameter) {
			declines = true
		}
		for parameter in info.pointee.owner.parameters.prefix(Int(info.pointee.positionalCount)) {
			guard parameter.isMultiInvocant else {
				// Behind `;;`: the parameter orders nothing, whatever it
				// asks for.
				positional.append(CandidateShape.Position(type: .mu, isNative: false, isConstrained: false, isRW: false, isOpenInvocant: false))
				continue
			}
			var type = parameter.sigil == .scalar ? parameter.type : sigilRole(parameter.sigil.rawValue)
			var isOpenInvocant = parameter.isInvocant && parameter.type == .mu
			if isOpenInvocant {
				// A method a role brought is ordered as one of the class
				// the role was composed into.
				let home = roleCandidateHome(candidate)
				if home != .null {
					type = home
					isOpenInvocant = false
				}
			}
			if let record = coercion(of: parameter) {
				// A coercion is ordered as a type a value can have:
				// the one it starts from, or the one it ends in.
				type = asSource ? record.source : record.target
			}
			positional.append(CandidateShape.Position(
				type: type,
				isNative: parameter.native != .none,
				// A parameter that looks into its argument (`Int @a`,
				// `&f:(Int)`) takes less than its sigil says, like one
				// with a condition. A coercion alone is no condition.
				isConstrained: (parameter.isConstrained && !onlyCoerces(parameter) && !Runtime.onlyCapturesType(parameter))
					|| parameter.checksElements
					|| (parameter.sigil == .code && parameter.subSignature >= 0),
				isRW: parameter.isRW,
				isOpenInvocant: isOpenInvocant
			))
		}
		return CandidateShape(
			positions: positional,
			required: Int(info.pointee.requiredParameterCount),
			takesRest: flags.contains(.slurpyPositional) || flags.contains(.capture),
			needsBinding: flags.contains(.named) || (flags.contains(.constrained) && declines)
		)
	}

	// Tells whether one signature is narrower than another.
	//
	// The positional parameters both have are compared one by one; two
	// signatures with different numbers of them are compared only when
	// they require equally many arguments. A type is narrower than one it
	// is derived from, and two types neither of which is derived from the
	// other are tied. A signature is narrower when no parameter of it is
	// wider and at least one is narrower. Signatures tied in every
	// parameter are told apart by what else they take: one without a
	// parameter for the rest is narrower than one with it, and, between
	// two that agree in that, one that has to be bound is narrower than
	// one that does not.
	//
	// Two parameters of the same type are told apart by what else they ask
	// for: a constrained one is narrower than one without a condition, and
	// one declared `is rw` than one that is not. A native parameter is
	// narrower than one of the type its values have. Whether a parameter
	// asks for an instance or a type object plays no part.
	func isNarrower(_ narrow: CandidateShape, than wide: CandidateShape) -> Bool {
		var compared = narrow.positions.count
		if narrow.positions.count != wide.positions.count {
			if narrow.required != wide.required {
				return !narrow.takesRest && wide.takesRest
			}
			compared = min(narrow.positions.count, wide.positions.count)
		}
		var narrower = 0
		var tied = 0
		for position in 0..<compared {
			let own = narrow.positions[position]
			let other = wide.positions[position]
			if own.isOpenInvocant || other.isOpenInvocant {
				// The candidates of one method are all called on the same
				// class; one that a role brought is not wider for it.
				tied += 1
			} else if own.type == other.type && own.isNative == other.isNative {
				if (own.isConstrained && !other.isConstrained) || (own.isRW && !other.isRW) {
					narrower += 1
				} else if own.isConstrained == other.isConstrained && own.isRW == other.isRW {
					tied += 1
				}
			} else if own.type == other.type {
				if own.isNative {
					narrower += 1
				}
			} else if other.type == .mu || typeConforms(own.type, to: other.type) || (other.type == .cool && isRoleType(own.type)) {
				// A role is also narrower than `Cool`, which no role is
				// derived from: a role type object passes for it.
				narrower += 1
			} else if own.type != .mu && !typeConforms(other.type, to: own.type) && !(own.type == .cool && isRoleType(other.type)) {
				tied += 1
			}
		}
		if narrower > 0 && narrower + tied == compared {
			return true
		}
		if tied != compared {
			return false
		}
		if narrow.takesRest != wide.takesRest {
			return !narrow.takesRest
		}
		return narrow.needsBinding && !wide.needsBinding
	}

	// Tells whether a type is a role: one a program declared, or one of the
	// built-in types that stand for roles.
	func isRoleType(_ type: TypeID) -> Bool {
		types.isRole(type) || builtinRoles[type.raw] != nil
	}

	// Sorts the candidates into groups. A group is everything not yet
	// placed that has nothing narrower left unplaced; within a group the
	// candidates keep the order they were declared in.
	//
	// The candidate of last resort takes no part: it is a group of its
	// own behind every other.
	//
	// A candidate with a coercing positional parameter (`Int() $x`) is
	// sorted twice, as two candidates would be: once as taking the type
	// the coercion ends in, marked with `MultiPlan.coercedMark`, and once
	// as taking the type it starts from. A call reaches it at the first
	// place only with arguments that are of the end type already.
	//
	// Returns the groups as items: the index of a candidate, with the
	// mark or without.
	mutating func sortCandidates(_ dispatcher: ObjRef) -> [[Int32]] {
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		let last = fallbackIndex(of: dispatcher)
		var items: [Int32] = []
		var shapes: [CandidateShape] = []
		var index = 0
		while index < heap.listCount(candidates) {
			defer { index += 1 }
			if index == last {
				continue
			}
			let candidate = heap.listSlot(candidates, Int64(index)).ref
			if coercesPositional(candidate) {
				items.append(Int32(index) | MultiPlan.coercedMark)
				shapes.append(candidateShape(candidate, asSource: false))
			}
			items.append(Int32(index))
			shapes.append(candidateShape(candidate))
		}

		let total = items.count
		var placed = [Bool](repeating: false, count: total)
		var placedCount = 0
		var groups: [[Int32]] = []
		while placedCount < total {
			var group: [Int] = []
			for entry in 0..<total where !placed[entry] {
				var blocked = false
				for other in 0..<total where !placed[other] && other != entry {
					if isNarrower(shapes[other], than: shapes[entry]) {
						blocked = true
						break
					}
				}
				if !blocked {
					group.append(entry)
				}
			}
			// "Narrower" has no cycles, so a group is never empty; the
			// test only keeps a mistake here from looping for ever.
			if group.isEmpty {
				for entry in 0..<total where !placed[entry] {
					group.append(entry)
				}
			}
			for entry in group {
				placed[entry] = true
			}
			placedCount += group.count
			groups.append(group.map { items[$0] })
		}
		if last >= 0 {
			groups.append([Int32(last)])
		}
		return groups
	}

	// MARK: Failures

	// A signature as messages show it: `(Int $a, $b)`, the text a
	// signature gives of itself when it is printed. A candidate is a
	// routine, whatever its code was built as: a parameter that takes
	// `Any` is written without its type.
	func describeSignature(_ candidate: ObjRef) -> String {
		signatureText(
			ofCode: heap.codeObject(of: candidate), depth: 0, leavesOut: .any, asGist: true,
			invocant: heap.isClosure(.object(candidate)) ? classGiven(roleMethod: candidate) : .null)
	}

	// The named arguments of a call as the failures of a dispatch show
	// them: `:name(Type)`, and a `Bool` as the pair that passes it.
	func describeNamedArguments(_ call: CallArguments) -> [String] {
		guard let names = call.names, let named = call.named else {
			return []
		}
		// Listed by name, whatever order the call passed them in.
		var entries: [(name: String, text: String)] = []
		var index = 0
		while index < call.namedCount {
			let name = symbols.name(of: Symbol(id: names[index]))
			let value = heap.decont(named[index])
			if value.isBool {
				entries.append((name: name, text: value.boolValue ? ":\(name)" : ":!\(name)"))
			} else {
				entries.append((name: name, text: ":\(name)(\(typeName(of: value)))"))
			}
			index += 1
		}
		entries.sort { $0.name < $1.name }
		return entries.map { $0.text }
	}

	// Tells whether the candidates are methods: their first parameter is
	// the invocant, which the failures show apart from the arguments.
	func takesInvocant(_ candidates: [Value]) -> Bool {
		guard let first = candidates.first else {
			return false
		}
		return heap.parameters(of: heap.codeObject(of: first.ref)).first?.isInvocant ?? false
	}

	// The arguments of a call as a failure lists them: `A, B`, or, for a
	// method, `Invocant: A, B`.
	static func joinArguments(_ shown: [String], invocantFirst: Bool) -> String {
		guard invocantFirst, let invocant = shown.first else {
			return shown.joined(separator: ", ")
		}
		let rest = shown.dropFirst().joined(separator: ", ")
		// The space behind the colon stays when nothing follows it.
		return "\(invocant): \(rest)"
	}

	@inline(never)
	mutating func noMatchingCandidate(_ dispatcher: ObjRef, _ call: CallArguments) -> Raise {
		let all = candidates(of: .object(dispatcher))
		if call.positionalCount > 1 {
			// The constructor every class inherits stands among the
			// candidates of a `new` a class declares: positional arguments
			// none of them takes are refused the way it refuses them.
			for candidate in all where signatureFlags(ofCandidate: candidate.ref).contains(.defaultConstructor) {
				return constructorTakesNoPositionals(call.positional[0])
			}
		}
		// When the signature of a candidate shows a condition (a `where`,
		// or a subset as a type, which is shown as one), the arguments
		// are listed as what they are, not as their types: the types do
		// not tell why nothing matched. A parameter written as a literal
		// shows no condition and does not count.
		var showsValues = false
		for candidate in all where signatureFlags(ofCandidate: candidate.ref).contains(.constrained) {
			for parameter in heap.parameters(of: heap.codeObject(of: candidate.ref)) where parameter.isConstrained && !parameter.isLiteral {
				// A coercion alone, or a type known only when the code
				// runs, is constrained without showing a condition.
				if parameter.constraint >= 0 || parameter.hasShape || parameter.shown.contains(" where ") {
					showsValues = true
				}
			}
		}
		var shown: [String] = []
		var position = 0
		while position < call.positionalCount {
			let value = heap.decont(call.positional[position])
			let isTypeObject = value.isObject && heap.header(of: value.ref).isTypeObject
			if showsValues {
				var text = isTypeObject ? "(\(typeName(of: value)))" : ((try? stringify(value)) ?? typeName(of: value))
				if text.count > 23 {
					text = String(text.prefix(20)) + "..."
				}
				shown.append(text)
			} else {
				shown.append(typeName(of: value) + (isTypeObject ? ":U" : ":D"))
			}
			position += 1
		}
		shown += describeNamedArguments(call)
		let name = heap.string(of: heap.field(dispatcher, DispatcherLayout.name))
		// A call without arguments is shown with an ellipsis in their place.
		let passed = shown.isEmpty ? "..." : Runtime.joinArguments(shown, invocantFirst: takesInvocant(all))
		// A `proto` nobody has declared a candidate for says so. A
		// dispatcher without one cannot come out of a program; made by
		// other means, it lists the candidates it has: none.
		if all.isEmpty && heap.field(dispatcher, DispatcherLayout.proto).isObject {
			return multiFailure(
				.multiNoMatch,
				"Cannot resolve caller \(name)(\(passed)); Routine does not have any candidates.  Is only the proto defined?",
				dispatcher, call, ambiguous: nil
			)
		}
		// The candidates that take the arguments by type and only miss a
		// variable to write to are listed apart from the rest.
		var unwritable: [ObjRef] = []
		var others: [ObjRef] = []
		for candidate in all {
			if !accepts(candidate.ref, call) && accepts(candidate.ref, call, givenVariables: true) {
				unwritable.append(candidate.ref)
			} else {
				others.append(candidate.ref)
			}
		}
		var message = "Cannot resolve caller \(name)(\(passed)); "
		if unwritable.isEmpty {
			message += "none of these signatures matches:"
		} else {
			message += "the following candidates\nmatch the type but require mutable arguments:"
			for candidate in unwritable {
				message += "\n    " + describeSignature(candidate)
			}
			if !others.isEmpty {
				message += "\n\nThe following do not match for other reasons:"
			}
		}
		for candidate in others {
			message += "\n    " + describeSignature(candidate)
		}
		return multiFailure(.multiNoMatch, message, dispatcher, call, ambiguous: nil)
	}

	// The failure of a dispatch as an object that tells what was called
	// and with what: the dispatcher, the arguments as a `Capture`, and,
	// for an ambiguity, the candidates that tie. The dispatcher and the
	// arguments are rooted by the caller.
	@inline(never)
	mutating func multiFailure(
		_ name: ExceptionName, _ message: String, _ dispatcher: ObjRef, _ call: CallArguments, ambiguous: [Int]?
	) -> Raise {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let positional = heap.keep(makeEmptyList(type: .list, capacity: call.positionalCount))
		var index = 0
		while index < call.positionalCount {
			listPush(positional, call.positional[index])
			index += 1
		}
		let named = heap.keep(makeHash(type: .map))
		if let names = call.names, let values = call.named {
			index = 0
			while index < call.namedCount {
				hashBind(named.ref, key: symbols.name(of: Symbol(id: names[index])), values[index])
				index += 1
			}
		}
		let capture = heap.keep(makeCapture(positional: positional, named: named))
		let made = heap.keep(
			makeException(
				name, message: message,
				fields: [
					(name: "dispatcher", value: .object(dispatcher)),
					(name: "capture", value: capture),
				]))
		guard let ambiguous else {
			return raise(exception: made)
		}
		let tied = heap.keep(makeEmptyList(type: .list, capacity: ambiguous.count))
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		for number in ambiguous where number >= 0 && number < heap.listCount(candidates) {
			listPush(tied, heap.listSlot(candidates, Int64(number)))
		}
		// The class keeps them in an array attribute.
		for member in types.mro(of: heap.typeID(of: made)) {
			guard let slot = types.attributeIndex(named: "ambiguous", sigil: .array, in: member) else {
				continue
			}
			let suspended = suspendFailure()
			do {
				let target = try attribute(of: made, declaredBy: member, index: slot)
				try assign(tied, to: target)
			} catch {
				clearPendingFailure()
			}
			restoreFailure(suspended)
			break
		}
		return raise(exception: made)
	}

	@inline(never)
	mutating func ambiguousCall(_ dispatcher: ObjRef, _ accepted: [Int], _ call: CallArguments) -> Raise {
		var shown: [String] = []
		var position = 0
		while position < call.positionalCount {
			shown.append(typeName(of: call.positional[position]))
			position += 1
		}
		shown += describeNamedArguments(call)
		let name = heap.string(of: heap.field(dispatcher, DispatcherLayout.name))
		let all = candidates(of: .object(dispatcher))
		let passed = Runtime.joinArguments(shown, invocantFirst: takesInvocant(all))
		var message = "Ambiguous call to '\(name)(\(passed))'; these signatures all match:"
		for index in accepted {
			message += "\n  " + describeSignature(all[index].ref)
			if signatureFlags(ofCandidate: all[index].ref).contains(.isDefault) {
				message += " is default"
			}
		}
		return multiFailure(.multiAmbiguous, message, dispatcher, call, ambiguous: accepted)
	}
}
