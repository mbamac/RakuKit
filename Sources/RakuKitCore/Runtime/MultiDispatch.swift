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
// Named arguments take no part in the order of layer 1, except that of two
// candidates that are otherwise tied the one with named parameters comes
// first. In layer 2 they filter: a candidate does not accept a call that
// passes a name it has no parameter for, or leaves out a named parameter it
// requires. A call that passes named arguments is found by layer 2 every
// time and never entered in layer 3.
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
		// The untraced bytes have the shape of the entry of code, with a
		// parameter count no call can pass. A method call reads the entry
		// of what the method table holds before it knows what that is; a
		// dispatcher found there then fails the test for the short way
		// and is called the long way, where it chooses its candidate.
		let dispatcher = heap.allocate(
			type: .sub,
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
		let call = CallArguments(positional: base, positionalCount: arguments.count, names: nil, named: nil, namedCount: 0)
		return .object(try chooseCandidate(target.ref, call))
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
	mutating func chooseCandidate(_ dispatcher: ObjRef, _ call: CallArguments) throws(Raise) -> ObjRef {
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		let arguments = call.positional
		let count = call.positionalCount
		// A choice is remembered by the types of the positional arguments;
		// one that also depends on the names passed is made anew.
		guard count <= MultiCache.maximumArity && call.namedCount == 0 else {
			let index = try walkCandidates(dispatcher, call)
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
		let index = try walkCandidates(dispatcher, call)
		// Without named arguments the choice depends on the types alone,
		// also among candidates with named parameters: which of them a
		// call without names satisfies is the same every time.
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
	// named parameter the candidate requires is passed, and no name is
	// passed that the candidate has no use for. A type object passes as its
	// type.
	func accepts(_ candidate: ObjRef, _ call: CallArguments) -> Bool {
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
		var position = 0
		while position < count && position < most {
			let type = heap.typeID(of: heap.decont(call.positional[position]))
			let wanted = table[position].type
			if type == .null || (type.raw != wanted && !typeConforms(type, to: TypeID(raw: wanted))) {
				return false
			}
			let asked = table[position].flags & ParameterBinding.definedness
			if asked != 0 && heap.isDefined(call.positional[position]) != (asked == ParameterBinding.wantsDefined) {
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
			if parameter.pointee.kind == ParameterInfo.Kind.named.rawValue
				&& parameter.pointee.flags & ParameterBinding.optional == 0
				&& namedArgument(for: parameter, info, call) < 0
			{
				return false
			}
			slot += 1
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

	// The slow way to a candidate: the first group, narrowest first, with a
	// candidate that accepts the call. Returns the index of the candidate.
	//
	// Within a group the candidates are tried in the order they were
	// declared, and a candidate with named parameters that accepts the
	// call ends the group: the ones after it are not looked at. Of several
	// that are left, the one whose arity is exactly the number of
	// arguments wins over those that only reach it through optional
	// parameters; without such a one the call is ambiguous.
	mutating func walkCandidates(_ dispatcher: ObjRef, _ call: CallArguments) throws(Raise) -> Int {
		let order = candidateOrder(dispatcher)
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		let memory = heap.payloadPointer(order)
		let itemCount = Int(memory.load(as: Int32.self))
		var accepted: [Int] = []
		var groupDecided = false
		var position = 0
		while position < itemCount {
			let item = Int(memory.load(fromByteOffset: 4 + 4 * position, as: Int32.self))
			position += 1
			if item >= 0 {
				if groupDecided {
					continue
				}
				let candidate = heap.listSlot(candidates, Int64(item)).ref
				if accepts(candidate, call) {
					accepted.append(item)
					let flags = SignatureFlags(rawValue: heap.codePayload(heap.codeObject(of: candidate)).pointee.signatureFlags)
					if flags.contains(.named) {
						groupDecided = true
					}
				}
				continue
			}
			// The end of a group.
			groupDecided = false
			if accepted.count == 1 {
				return accepted[0]
			}
			if accepted.count > 1 {
				var exact = -1
				var exactCount = 0
				for index in accepted where hasExactArity(heap.listSlot(candidates, Int64(index)).ref, call.positionalCount) {
					exact = index
					exactCount += 1
				}
				if exactCount == 1 {
					return exact
				}
				throw ambiguousCall(dispatcher, accepted, call)
			}
		}
		throw noMatchingCandidate(dispatcher, call)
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

	// What the order of the candidates looks at in one signature.
	struct CandidateShape {
		// The types of the positional parameters, in order.
		var types: [TypeID]
		// The fewest positional arguments the candidate takes.
		var required: Int
		// Whether a parameter takes whatever positional arguments are left.
		var takesRest: Bool
		var hasNamed: Bool
	}

	func candidateShape(_ candidate: ObjRef) -> CandidateShape {
		let code = heap.codeObject(of: candidate)
		let info = heap.codePayload(code)
		let flags = SignatureFlags(rawValue: info.pointee.signatureFlags)
		var positional: [TypeID] = []
		for parameter in info.pointee.owner.parameters.prefix(Int(info.pointee.positionalCount)) {
			positional.append(parameter.type)
		}
		return CandidateShape(
			types: positional,
			required: Int(info.pointee.requiredParameterCount),
			takesRest: flags.contains(.slurpyPositional) || flags.contains(.capture),
			hasNamed: flags.contains(.named)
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
	// two that agree in that, one with named parameters is narrower than
	// one without.
	func isNarrower(_ narrow: CandidateShape, than wide: CandidateShape) -> Bool {
		var compared = narrow.types.count
		if narrow.types.count != wide.types.count {
			if narrow.required != wide.required {
				return !narrow.takesRest && wide.takesRest
			}
			compared = min(narrow.types.count, wide.types.count)
		}
		var narrower = 0
		var tied = 0
		for position in 0..<compared {
			let own = narrow.types[position]
			let other = wide.types[position]
			if own == other {
				tied += 1
			} else if other == .mu || typeConforms(own, to: other) {
				narrower += 1
			} else if own != .mu && !typeConforms(other, to: own) {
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
		return narrow.hasNamed && !wide.hasNamed
	}

	// Sorts the candidates into groups. A group is everything not yet
	// placed that has nothing narrower left unplaced; within a group the
	// candidates keep the order they were declared in.
	func sortCandidates(_ dispatcher: ObjRef) -> [[Int]] {
		let candidates = heap.field(dispatcher, DispatcherLayout.candidates).ref
		let total = heap.listCount(candidates)
		var shapes: [CandidateShape] = []
		var index = 0
		while index < total {
			shapes.append(candidateShape(heap.listSlot(candidates, Int64(index)).ref))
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
					if isNarrower(shapes[other], than: shapes[candidate]) {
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
			if parameter.kind == .arguments {
				// Not written in the signature.
				continue
			}
			if !parameter.shown.isEmpty {
				parts.append(parameter.shown)
			} else if parameter.type == .any {
				parts.append(parameter.name)
			} else if parameter.name.isEmpty {
				parts.append(types.name(of: parameter.type))
			} else {
				parts.append("\(types.name(of: parameter.type)) \(parameter.name)")
			}
		}
		return "(" + parts.joined(separator: ", ") + ")"
	}

	// The named arguments of a call as the failures of a dispatch show
	// them: `:name(Type)`, and a `Bool` as the pair that passes it.
	func describeNamedArguments(_ call: CallArguments) -> [String] {
		var shown: [String] = []
		guard let names = call.names, let named = call.named else {
			return shown
		}
		var index = 0
		while index < call.namedCount {
			let name = symbols.name(of: Symbol(id: names[index]))
			let value = heap.decont(named[index])
			if value.isBool {
				shown.append(value.boolValue ? ":\(name)" : ":!\(name)")
			} else {
				shown.append(":\(name)(\(typeName(of: value)))")
			}
			index += 1
		}
		return shown
	}

	@inline(never)
	mutating func noMatchingCandidate(_ dispatcher: ObjRef, _ call: CallArguments) -> Raise {
		var shown: [String] = []
		var position = 0
		while position < call.positionalCount {
			let value = heap.decont(call.positional[position])
			let isTypeObject = value.isObject && heap.header(of: value.ref).isTypeObject
			shown.append(typeName(of: value) + (isTypeObject ? ":U" : ":D"))
			position += 1
		}
		shown += describeNamedArguments(call)
		let name = heap.string(of: heap.field(dispatcher, DispatcherLayout.name))
		// A call without arguments is shown with an ellipsis in their place.
		let passed = shown.isEmpty ? "..." : shown.joined(separator: ", ")
		let all = candidates(of: .object(dispatcher))
		// A `proto` nobody has declared a candidate for says so. A
		// dispatcher without one cannot come out of a program; made by
		// other means, it lists the candidates it has: none.
		if all.isEmpty && heap.field(dispatcher, DispatcherLayout.proto).isObject {
			return raise(
				.multiNoMatch,
				"Cannot resolve caller \(name)(\(passed)); Routine does not have any candidates.  Is only the proto defined?"
			)
		}
		var message = "Cannot resolve caller \(name)(\(passed)); none of these signatures matches:"
		for candidate in all {
			message += "\n    " + describeSignature(candidate.ref)
		}
		return raise(.multiNoMatch, message)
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
		var message = "Ambiguous call to '\(name)(\(shown.joined(separator: ", ")))'; these signatures all match:"
		for index in accepted {
			message += "\n  " + describeSignature(all[index].ref)
		}
		return raise(.multiAmbiguous, message)
	}
}
