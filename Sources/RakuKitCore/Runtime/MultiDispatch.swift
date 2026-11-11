// Multiple dispatch: several routines under one name, chosen by arguments.
//
// The name of a set of `multi` routines holds a dispatcher: a callable
// object that owns the candidates. Calling it chooses a candidate and calls
// that. The choice has three layers:
//
// 1. The candidates are sorted once per set, from the narrowest signatures
//    to the widest, into groups of candidates none of which is narrower
//    than another. Adding a candidate throws the sorted order away.
// 2. A call walks the groups in order and takes the candidates of the first
//    group that accept the arguments: one is the answer, several are an
//    ambiguity, none in any group is "no match".
// 3. The answer is remembered under the types of the arguments, so that the
//    next call with arguments of the same types is one table probe.
//
// What a later signature can add fits into these layers without changing
// them: a candidate whose choice depends on more than the types (a `where`
// constraint, named arguments) is found by layer 2 every time and never
// entered in layer 3; an explicit `proto` is a closure the dispatcher calls
// first, which reaches layer 2 from its body.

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
	/// - Parameter name: The name the candidates are declared under, for
	///   messages.
	/// - Returns: The dispatcher, an object of type `Sub`; not rooted.
	public mutating func makeDispatcher(name: String) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let nameValue = heap.keep(heap.makeStr(name))
		let candidates = heap.keep(makeEmptyList(type: .list))
		let dispatcher = heap.allocate(type: .sub, fieldCount: DispatcherLayout.fieldCount, payloadKind: .dispatcher)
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
		listPush(heap.field(dispatcher.ref, DispatcherLayout.candidates), routine)
		// Both tables describe the old set.
		heap.setField(dispatcher.ref, DispatcherLayout.order, .absent)
		heap.setField(dispatcher.ref, DispatcherLayout.cache, .absent)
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
	public mutating func candidateGroups(of dispatcher: Value) -> [[Int]] {
		let cell = candidateOrder(dispatcher.ref)
		let memory = heap.payloadPointer(cell)
		let count = Int(memory.load(as: Int32.self))
		var groups: [[Int]] = []
		var group: [Int] = []
		var position = 0
		while position < count {
			let item = Int(memory.load(fromByteOffset: 4 + 4 * position, as: Int32.self))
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
		return .object(try chooseCandidate(target.ref, base, arguments.count))
	}

	// MARK: The choice

	// What the cache knows an argument by: its type and whether it is an
	// instance or the type object. Two arguments with the same key are the
	// same to every signature that looks at types and definedness only.
	@inline(__always)
	func typeKey(_ argument: Value) -> UInt32 {
		let value = heap.decont(argument)
		let type = heap.typeID(of: value).raw
		let isTypeObject = value.isObject && heap.header(of: value.ref).isTypeObject
		return type << 1 | (isTypeObject ? 0 : 1)
	}

	// The candidate for a call. The dispatcher and the arguments are rooted
	// by the caller.
	mutating func chooseCandidate(_ dispatcher: ObjRef, _ arguments: UnsafePointer<Value>, _ count: Int) throws(Raise) -> ObjRef {
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		guard count <= MultiCache.maximumArity else {
			let index = try walkCandidates(dispatcher, arguments, count)
			return heap.listSlot(candidates, Int64(index)).ref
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
		let index = try walkCandidates(dispatcher, arguments, count)
		// Every choice made so far depends on types alone. A candidate
		// whose acceptance depends on more must not get here.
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

	// Tells whether a candidate accepts the arguments: their number fits and
	// each is of the type its parameter asks for. A type object passes as
	// its type.
	func accepts(_ candidate: ObjRef, _ arguments: UnsafePointer<Value>, _ count: Int) -> Bool {
		let code = heap.codeObject(of: candidate)
		if count > heap.parameterCount(of: code) || count < heap.requiredParameterCount(of: code) {
			return false
		}
		let parameters = heap.parameters(of: code)
		var position = 0
		while position < count {
			let type = heap.typeID(of: heap.decont(arguments[position]))
			if type == .null || !types.isSubtype(type, of: parameters[position].type) {
				return false
			}
			position += 1
		}
		return true
	}

	// The slow way to a candidate: the first group, narrowest first, with a
	// candidate that accepts the arguments. Returns the index of the
	// candidate.
	mutating func walkCandidates(_ dispatcher: ObjRef, _ arguments: UnsafePointer<Value>, _ count: Int) throws(Raise) -> Int {
		let order = candidateOrder(dispatcher)
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		let memory = heap.payloadPointer(order)
		let itemCount = Int(memory.load(as: Int32.self))
		var accepted: [Int] = []
		var position = 0
		while position < itemCount {
			let item = Int(memory.load(fromByteOffset: 4 + 4 * position, as: Int32.self))
			position += 1
			if item >= 0 {
				if accepts(heap.listSlot(candidates, Int64(item)).ref, arguments, count) {
					accepted.append(item)
				}
				continue
			}
			// The end of a group.
			if accepted.count == 1 {
				return accepted[0]
			}
			if accepted.count > 1 {
				throw ambiguousCall(dispatcher, accepted, arguments, count)
			}
		}
		throw noMatchingCandidate(dispatcher, arguments, count)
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
			for index in group {
				items.append(Int32(index))
			}
			items.append(-1)
		}
		// The dispatcher is rooted by the caller; the order is plain data
		// until it is stored.
		let cell = heap.allocate(type: .storage, payloadBytes: 4 * (items.count + 1))
		let memory = heap.payloadPointer(cell)
		memory.storeBytes(of: Int32(items.count), as: Int32.self)
		for (position, item) in items.enumerated() {
			memory.storeBytes(of: item, toByteOffset: 4 + 4 * position, as: Int32.self)
		}
		heap.setField(dispatcher, DispatcherLayout.order, .object(cell))
		return cell
	}

	// Tells whether one row of parameters is narrower than another of the
	// same length: each type is the other's or derived from it, and at
	// least one differs.
	func isNarrower(_ narrow: [ParameterInfo], than wide: [ParameterInfo]) -> Bool {
		guard narrow.count == wide.count else {
			return false
		}
		var differs = false
		for position in 0..<narrow.count {
			if !types.isSubtype(narrow[position].type, of: wide[position].type) {
				return false
			}
			if narrow[position].type != wide[position].type {
				differs = true
			}
		}
		return differs
	}

	// Sorts the candidates into groups. A candidate is narrower than
	// another when both take the same numbers of arguments and its
	// parameters are narrower. A group is everything not yet placed that
	// has nothing narrower left unplaced.
	func sortCandidates(_ dispatcher: ObjRef) -> [[Int]] {
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		let total = heap.listCount(candidates)
		var signatures: [[ParameterInfo]] = []
		var required: [Int] = []
		var index = 0
		while index < total {
			let code = heap.codeObject(of: heap.listSlot(candidates, Int64(index)).ref)
			signatures.append(heap.parameters(of: code))
			required.append(heap.requiredParameterCount(of: code))
			index += 1
		}

		var placed = [Bool](repeating: false, count: total)
		var placedCount = 0
		var groups: [[Int]] = []
		while placedCount < total {
			var group: [Int] = []
			for candidate in 0..<total where !placed[candidate] {
				var blocked = false
				for other in 0..<total where !placed[other] && other != candidate {
					if required[other] == required[candidate] && isNarrower(signatures[other], than: signatures[candidate]) {
						blocked = true
						break
					}
				}
				if !blocked {
					group.append(candidate)
				}
			}
			// "Narrower" has no cycles, so a group is never empty; the
			// test only keeps a mistake here from looping for ever.
			if group.isEmpty {
				for candidate in 0..<total where !placed[candidate] {
					group.append(candidate)
				}
			}
			for candidate in group {
				placed[candidate] = true
			}
			placedCount += group.count
			groups.append(group)
		}
		return groups
	}

	// MARK: Failures

	// A signature as messages show it: `(Int $a, $b)`. A parameter that
	// takes `Any` is written without its type.
	func describeSignature(_ candidate: ObjRef) -> String {
		var parts: [String] = []
		for parameter in heap.parameters(of: heap.codeObject(of: candidate)) {
			if parameter.type == .any {
				parts.append(parameter.name)
			} else if parameter.name.isEmpty {
				parts.append(types.name(of: parameter.type))
			} else {
				parts.append("\(types.name(of: parameter.type)) \(parameter.name)")
			}
		}
		return "(" + parts.joined(separator: ", ") + ")"
	}

	@inline(never)
	mutating func noMatchingCandidate(_ dispatcher: ObjRef, _ arguments: UnsafePointer<Value>, _ count: Int) -> Raise {
		var shown: [String] = []
		var position = 0
		while position < count {
			let value = heap.decont(arguments[position])
			let isTypeObject = value.isObject && heap.header(of: value.ref).isTypeObject
			shown.append(typeName(of: value) + (isTypeObject ? ":U" : ":D"))
			position += 1
		}
		let name = heap.string(of: heap.field(dispatcher, DispatcherLayout.name))
		var message = "Cannot resolve caller \(name)(\(shown.joined(separator: ", "))); none of these signatures matches:"
		for candidate in candidates(of: .object(dispatcher)) {
			message += "\n    " + describeSignature(candidate.ref)
		}
		return raise(.multiNoMatch, message)
	}

	@inline(never)
	mutating func ambiguousCall(_ dispatcher: ObjRef, _ accepted: [Int], _ arguments: UnsafePointer<Value>, _ count: Int) -> Raise {
		var shown: [String] = []
		var position = 0
		while position < count {
			shown.append(typeName(of: arguments[position]))
			position += 1
		}
		let name = heap.string(of: heap.field(dispatcher, DispatcherLayout.name))
		let all = candidates(of: .object(dispatcher))
		var message = "Ambiguous call to '\(name)(\(shown.joined(separator: ", ")))'; these signatures all match:"
		for index in accepted {
			message += "\n  " + describeSignature(all[index].ref)
		}
		return raise(.multiAmbiguous, message)
	}
}
