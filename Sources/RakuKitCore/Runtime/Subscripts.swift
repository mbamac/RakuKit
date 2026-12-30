// Subscripts beyond the element of an array or a hash: an object whose
// class answers a subscript itself, the removal of an element, the
// identity a value has as the key of a hash that keeps its keys as objects,
// and the names of the routines the compiler calls for a subscript with
// adverbs.
//
// A class answers a subscript through methods written in the language:
// `AT-KEY` and `AT-POS` give the element, `EXISTS-KEY` and `EXISTS-POS`
// tell whether there is one, `DELETE-KEY` and `DELETE-POS` remove it,
// `ASSIGN-KEY` and `ASSIGN-POS` store into it. They are asked where a
// subscript of anything else would fail or mean the value itself, so a
// subscript of an array or a hash never looks for them; and no value is
// asked at all until a program has given some class such a method.
//
// What `AT-KEY` gives is the element, and when it is a container, storing
// into the element stores into that. A class with `ASSIGN-KEY` wants to
// be told instead: its element is handed out in a container of its own
// that holds what `AT-KEY` gave, so reading it is reading any container,
// and whose every assignment calls `ASSIGN-KEY` with the key and the
// value. The container is a variant of the one that stands for a missing
// element of an array, told apart by its number of fields.
//
// The methods are called from here, by Swift, the way arithmetic calls
// `Numeric`: what holds for code called through a native function holds
// for them.

/// Field indices of the container that stands for an element of an object
/// whose class stores elements through a method. The first four fields are
/// those of ``VivifierLayout``: the owner is the object, the place is the
/// index or key as the program gave it.
public enum SubscriptProxyLayout {
	/// `True` when the element was asked for with `[ ]`, `False` for `{ }`.
	@inlinable @inline(__always)
	public static var isPositional: Int { 4 }

	/// What the field ``isPositional`` holds instead of a truth value for
	/// an element asked for with several indices (`$o[1;2]`): the place is
	/// then the list of the indices, and the method is given each of them.
	@inlinable @inline(__always)
	public static var severalIndices: Int64 { 2 }

	/// Number of fields. More than a container for a missing element has,
	/// which is what tells the two apart.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 5 }
}

extension Runtime {
	// MARK: Names the compiler looks up

	/// The name of the routine behind `[ ]` with adverbs. Positional
	/// arguments: what is subscripted, as it is, and the index as it is,
	/// left out for empty brackets. The adverbs are passed by name in the
	/// order they are written (`exists`, `delete`, `k`, `v`, `kv`, `p`,
	/// and whatever else the program wrote), each with the value it was
	/// given. The compiler calls it for every subscript with adverbs
	/// except a lone `:exists` on one index.
	public static let positionalSubscriptRoutineName = "postcircumfix:<[ ]>"

	/// The name of the routine behind `{ }` and `< >` with adverbs; see
	/// ``positionalSubscriptRoutineName``.
	public static let associativeSubscriptRoutineName = "postcircumfix:<{ }>"

	/// The name of the routine that makes the hash of `:{ … }`, whose
	/// keys are kept as the objects they are: the arguments of
	/// `hash-literal`. No program can write the name.
	public static let objectHashRoutineName = "object hash literal"

	/// The name of the routine that makes the hash of a variable declared
	/// with a key type, `my %h{Any}`, and of `Hash[Value, Key].new(…)`:
	/// the type object of the keys, the type object of the values, then
	/// what the hash is to hold. No program can write the name.
	public static let objectHashVariableRoutineName = "object hash variable"

	/// The name of the routine that makes the hash of a variable declared
	/// with a key type under the name of the variable: the type object of
	/// the keys, the type object of the values, the name with its sigil.
	/// The name is what the hash answers when asked for it, and what a
	/// failed assignment to one of its values calls it. No program can
	/// write the name of the routine.
	public static let namedObjectHashRoutineName = "named object hash variable"

	/// The name of the routine that carries out one of the methods behind
	/// a subscript (`AT-KEY`, `ASSIGN-POS` …) called on a variable that
	/// may hold nothing yet. A method gets its invocant without the
	/// container, so it could never make an array or a hash of the
	/// variable; the routine gets the container. The arguments: the name
	/// of the method, a `Str`; the invocant as it is; then the arguments
	/// of the method as they are. The result is that of the method. No
	/// program can write the name.
	public static let unsetVariableSubscriptRoutineName = "subscript method of a variable"

	// MARK: Classes that answer a subscript

	// Tells whether a subscript of `receiver`, outside of a container, may
	// be one its class answers with a method of its own: anything that is
	// no array (no hash, for a key) by what it holds, and an array or a
	// hash of a class a program declared (`class B is Array`). The arrays
	// and hashes of the built-in types never ask a class. Only asked
	// where some class has such a method at all.
	@inline(never)
	mutating func classMayAnswer(_ receiver: Value, positional: Bool) -> Bool {
		guard positional ? heap.isList(receiver) : heap.isHash(receiver) else {
			return true
		}
		return receiver.isObject && types.isClass(heap.typeID(of: receiver))
	}

	// Tells whether a value, in a container or not, is a role itself: the
	// type object of a role, not an object of a class that does one.
	// Mutating only so that the call copies nothing.
	mutating func holdsRoleItself(_ value: Value) -> Bool {
		let held = heap.decont(value)
		guard held.isObject else {
			return false
		}
		let header = heap.header(of: held.ref)
		return header.isTypeObject && types.isRole(header.typeID)
	}

	// Tells whether a value, outside of a container, is an object or a
	// type object of a class that has the method `name` written in the
	// language. Mutating only so that the call copies nothing: every
	// subscript of an object of a class asks several times.
	mutating func hasSubscriptMethod(_ name: Symbol, _ receiver: Value) -> Bool {
		guard classSupport.subscriptMethodCount != 0, receiver.isObject else {
			return false
		}
		if receiver.ref == deferralSupport.bypassedReceiver {
			// The method of the class has gone on to the built-in one
			// (`callsame`), which must not come back to it.
			return false
		}
		let type = heap.typeID(of: receiver)
		guard type != .null else {
			return false
		}
		return types.findMethod(name, in: type).kind == .code
	}

	// The keys of an object whose class answers `{ }` itself, as its method
	// `keys` gives them, appended to `keys`. Everything lies in rooted
	// memory.
	@inline(never)
	mutating func appendKeysThroughMethod(of object: Value, to keys: Value) throws(Raise) {
		guard let name = symbols.lookup("keys"), findMethod(name, on: object).isPresent else {
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let answer = heap.keep(try callMethod(name, on: object))
		let found = heap.keep(try reify(answer))
		guard heap.isList(found) else {
			listPush(keys, found)
			return
		}
		var position = 0
		while position < heap.listCount(found.ref) {
			let slot = heap.elementValue(found.ref, Int64(position))
			listPush(keys, slot.isAbsent ? nilValue : heap.decont(slot))
			position += 1
		}
	}

	// The number of elements an object whose class answers `[ ]` itself
	// says it has, for code given as an index (`[*-1]`); nil when the
	// class of `receiver` has no such method or no method `elems` written
	// in the language. `receiver` is outside of a container, in rooted
	// memory.
	@inline(never)
	mutating func elementCountThroughMethod(_ receiver: Value) throws(Raise) -> Int64? {
		// A list of a class with its own `elems` is asked like any other
		// object; the built-in method of lists is not code and is passed
		// over, so a list without one counts its elements itself.
		guard hasSubscriptMethod(classSupport.atPos, receiver), let name = symbols.lookup("elems"),
			findMethod(name, on: receiver).kind == .code
		else {
			return nil
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let answer = heap.keep(try callMethod(name, on: receiver))
		let count = heap.plainInt(heap.decont(answer))
		return count.isInt ? count.intValue : nil
	}

	// The index or key as a method behind a subscript gets it: a key as it
	// is, without its container; an index as the whole number it stands
	// for, so that `["1"]` and `[1.7]` reach the class as `1`, and code is
	// asked first (`[*-1]`). `receiver` is outside of a container; both
	// values lie in rooted memory. The result is not rooted.
	mutating func subscriptArgument(_ key: Value, of receiver: Value, positional: Bool) throws(Raise) -> Value {
		let place = heap.decont(key)
		guard positional, !place.isInt else {
			return place
		}
		if place.isObject && heap.header(of: place.ref).isTypeObject {
			// No number at all: the class is shown what was written.
			return place
		}
		return .int(try elementPlace(place, in: receiver).position)
	}

	// The element `key` of an object whose class answers the subscript
	// itself, or nil when the class of `receiver` has no method for it.
	// `receiver` is outside of a container; both values lie in rooted
	// memory. The result is not rooted.
	//
	// `forStore` says that the element is the target of an assignment
	// written straight to the subscript (`$o[0] = 5`). A class with a
	// method `ASSIGN-POS` or `ASSIGN-KEY` is then not asked for the
	// element at all: the result is a container that hands the value
	// assigned to it to that method, and reads as what the method
	// answered. Every other store (`++`, `+=`, an element made on the way
	// to a deeper one) goes into what `AT-POS` or `AT-KEY` gave.
	mutating func elementThroughMethod(_ receiver: Value, _ key: Value, positional: Bool, forStore: Bool = false) throws(Raise) -> Value? {
		let reader = positional ? classSupport.atPos : classSupport.atKey
		let writer = positional ? classSupport.assignPos : classSupport.assignKey
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if positional, classSupport.subscriptMethodCount & ClassSupport.operatorMethodMark != 0,
			let element = try elementThroughOperatorMethod(receiver, key)
		{
			return element
		}
		if forStore, hasSubscriptMethod(writer, receiver) {
			let place = heap.keep(try subscriptArgument(key, of: receiver, positional: positional))
			return subscriptProxy(of: receiver, at: place, holding: .object(core.anyObject), positional: positional)
		}
		if forStore, positional ? heap.isList(receiver) : heap.isHash(receiver) {
			// An array or a hash of a class that reads through a method
			// of its own and stores like any other: the element to store
			// into is its own.
			return nil
		}
		guard hasSubscriptMethod(reader, receiver) else {
			if holdsRoleItself(receiver) {
				// A role as a value: the class that stands in for it
				// answers the subscript with the method the role brought.
				try refuseUnmetRequirements(of: heap.typeID(of: receiver))
				let pun = Value.object(types.typeObject(of: try composedPun(of: heap.typeID(of: receiver))))
				if hasSubscriptMethod(reader, pun) {
					return try elementThroughMethod(pun, key, positional: positional, forStore: forStore)
				}
			}
			return nil
		}
		let place = heap.keep(try subscriptArgument(key, of: receiver, positional: positional))
		let element = heap.keep(try callMethod(reader, on: receiver, [place]))
		if element.isContainer {
			// A method that hands out a container has said where a store
			// goes: into that container, and nobody else is told.
			return element
		}
		guard hasSubscriptMethod(writer, receiver) else {
			return element
		}
		// The class gave a value and stores through a method: the element
		// goes out in a container that tells the class about every
		// assignment.
		return subscriptProxy(of: receiver, at: place, holding: heap.decont(element), positional: positional)
	}

	// The element a class with a method named as the operator `[ ]`
	// gives: such a method answers the whole subscript, gets the index as
	// it was written, and what it gives is the element. Nil when the
	// class of `receiver` has no such method. Only asked once some class
	// has one (`ClassSupport.operatorMethodMark`), so that no other
	// subscript pays for the name. `receiver` is outside of a container;
	// both values lie in rooted memory. The result is not rooted.
	@inline(never)
	mutating func elementThroughOperatorMethod(_ receiver: Value, _ key: Value) throws(Raise) -> Value? {
		guard let whole = symbols.lookup(Runtime.positionalSubscriptRoutineName), hasSubscriptMethod(whole, receiver) else {
			return nil
		}
		return try callMethod(whole, on: receiver, [heap.decont(key)])
	}

	// The container that stands for an element of an object whose class
	// stores through a method: an assignment to it calls the method
	// (`storeThroughProxy`). Everything lies in rooted memory; the result
	// is not rooted.
	mutating func subscriptProxy(of receiver: Value, at place: Value, holding value: Value, positional: Bool) -> Value {
		let container = heap.allocate(type: .scalar, fieldCount: SubscriptProxyLayout.fieldCount)
		heap.setField(container, ScalarLayout.descriptor, .object(core.vivifyDescriptor))
		heap.setField(container, ScalarLayout.value, value)
		heap.setField(container, VivifierLayout.array, receiver)
		heap.setField(container, VivifierLayout.index, place)
		heap.setField(container, SubscriptProxyLayout.isPositional, .bool(positional))
		return .container(container)
	}

	/// The name of the method that tells whether the elements of a class
	/// that does the role named ``keyedRoleName`` can be changed. It is
	/// asked of the type object.
	public static let keyedMutabilityMethodName = "mutable"

	// A subscript with a key of a container that holds the type object
	// of a class of keyed elements (a set, a bag, a mix) first makes the
	// container hold an empty object of the class, as a subscript of an
	// empty variable makes it hold a hash; here already when the element
	// is read, because what the element is belongs to the object. A
	// class whose elements cannot be changed refuses. `receiver` is the
	// type object, `target` the container, in rooted memory. Returns the
	// new object, which the container keeps alive, or nil for every
	// other type object.
	@inline(never)
	mutating func vivifiedKeyedObject(_ receiver: Value, in target: Value) throws(Raise) -> Value? {
		guard hasSubscriptMethod(classSupport.atKey, receiver) else {
			return nil
		}
		let type = heap.typeID(of: receiver)
		guard takesKeyType(type), let asker = symbols.lookup(Runtime.keyedMutabilityMethodName),
			types.findMethod(asker, in: type).isPresent
		else {
			return nil
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let answer = heap.keep(try callMethod(asker, on: receiver))
		guard try truth(of: answer) else {
			let message = "Cannot modify an immutable '\(types.name(of: type))' type object"
			guard types.classInfo(defineExceptionType(.assignmentRO)) != nil else {
				// No class with attributes to fill in.
				throw fail(.readOnlyAssignment, message)
			}
			let exception = heap.keep(makeException(.assignmentRO, message: message, fields: [(name: "value", value: receiver)]))
			throw raise(exception: exception)
		}
		let made = heap.keep(try callMethod(classSupport.new, on: receiver))
		try assign(made, to: target)
		return made
	}

	// Tells whether a container that stands for an element is one made by
	// `elementThroughMethod`.
	func isSubscriptProxy(_ container: ObjRef) -> Bool {
		Int(heap.header(of: container).fieldCount) == SubscriptProxyLayout.fieldCount
	}

	// An assignment to the container `elementThroughMethod` made: the
	// class of the owner is told. The container and the value lie in
	// rooted memory. Returns what the method answered, not rooted: the
	// caller stores it into the container, which then reads as what the
	// assignment gave.
	mutating func storeThroughProxy(_ container: ObjRef, _ value: Value) throws(Raise) -> Value {
		let owner = heap.field(container, VivifierLayout.array)
		let place = heap.field(container, VivifierLayout.index)
		let kind = heap.field(container, SubscriptProxyLayout.isPositional)
		if kind == .int(SubscriptProxyLayout.severalIndices) {
			// Several indices: the method takes each, then the value.
			var given: [Value] = []
			var index = 0
			let count = heap.listCount(place.ref)
			while index < count {
				given.append(heap.elementValue(place.ref, Int64(index)))
				index += 1
			}
			given.append(value)
			return try callMethod(classSupport.assignPos, on: owner, given)
		}
		let positional = kind == .bool(true)
		let writer = positional ? classSupport.assignPos : classSupport.assignKey
		return try callMethod(writer, on: owner, [place, value])
	}

	// MARK: Existence and removal

	/// Tells whether an element exists: `target[key]:exists` or
	/// `target{key}:exists` for one index or key. A class with a method
	/// `EXISTS-POS` or `EXISTS-KEY` answers through it.
	///
	/// - Parameters:
	///   - target: What is subscripted, as it is; in rooted memory.
	///   - key: The index or key; in rooted memory.
	///   - positional: True for `[ ]`, false for `{ }`.
	/// - Throws: ``Raise`` when the index or key cannot be used, or the
	///   method fails.
	public mutating func elementExists(_ target: Value, at key: Value, positional: Bool) throws(Raise) -> Bool {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let first = heap.protect(target)
		heap.protect(key)
		let block = Arguments(base: heap.scopedRootPointer(first), count: 2)
		let answer: Value
		if positional {
			answer = try CoreVariables.existsPosition(&self, block)
		} else {
			answer = try CoreVariables.existsKey(&self, block)
		}
		return answer == .bool(true)
	}

	// What a class with `EXISTS-POS` or `EXISTS-KEY` says about one of
	// its elements, or nil when the class of `receiver` has no such
	// method. `receiver` is outside of a container; both values lie in
	// rooted memory.
	mutating func existsThroughMethod(_ receiver: Value, _ key: Value, positional: Bool) throws(Raise) -> Bool? {
		let asker = positional ? classSupport.existsPos : classSupport.existsKey
		guard hasSubscriptMethod(asker, receiver) else {
			return nil
		}
		if !positional, heap.header(of: receiver.ref).isTypeObject, takesKeyType(heap.typeID(of: receiver)) {
			// The type of a set, a bag or a mix has no elements, and
			// asking makes none.
			return false
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let place = heap.keep(try subscriptArgument(key, of: receiver, positional: positional))
		let answer = heap.keep(try callMethod(asker, on: receiver, [place]))
		return try truth(of: answer)
	}

	/// Removes an element: what `:delete` does for one index or key. An
	/// element of an array becomes one that was never assigned, and an
	/// array that ends in such elements gets shorter by them; a key of a
	/// hash goes with its value. A class with a method `DELETE-POS` or
	/// `DELETE-KEY` removes through it.
	///
	/// - Parameters:
	///   - target: What is subscripted, as it is; in rooted memory.
	///   - key: The index or key; in rooted memory.
	///   - positional: True for `[ ]`, false for `{ }`.
	/// - Returns: What the element was: its container, or what the method
	///   gave; ``Value/absent`` when there was no such element. Not
	///   rooted: nothing holds it any more.
	/// - Throws: ``Raise`` when `target` holds something elements cannot
	///   be removed from, or the method fails.
	public mutating func elementDelete(_ target: Value, at key: Value, positional: Bool) throws(Raise) -> Value {
		let receiver = heap.decont(target)
		let remover = positional ? classSupport.deletePos : classSupport.deleteKey
		if hasSubscriptMethod(remover, receiver) {
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let place = heap.keep(try subscriptArgument(key, of: receiver, positional: positional))
			return try callMethod(remover, on: receiver, [place])
		}
		if positional {
			// Code as the index is run first: it may store into the target.
			let place = try elementPlace(key, in: target)
			let object = heap.decont(target)
			guard place.position >= 0, heap.isDefined(object) else {
				return .absent
			}
			guard heap.isArray(object) else {
				// Only an array lets go of an element: a list, a range and
				// a sequence keep theirs, and a value that is no list has
				// the one element it is. The subscript gives the failure.
				throw asFailure(raise(.adHoc, "Can not remove elements from a \(typeName(of: object))"))
			}
			if heap.isShaped(object), let sizes = shape(of: object.ref) {
				// One index of an array with a fixed shape: with more
				// dimensions it names no element, and an index outside of
				// the one dimension is refused.
				guard sizes.count == 1 else {
					throw notEnoughDimensions("delete from", got: 1, needed: sizes.count)
				}
				guard place.position < Int64(sizes[0]) else {
					throw dimensionOutOfRange(place.position, dimension: 1, size: sizes[0])
				}
			}
			if let kind = nativeArrayKind(object) {
				throw nativeDeletionRefused(kind)
			}
			if isLazyList(object) && Int(place.position) >= heap.reifiedCount(object.ref) {
				// An element still to come has to be there to be removed:
				// it is computed, and those in front of it with it.
				// Nothing allocates between this and the removal below, so
				// the array is still there even when the code that produced
				// the element gave the target another value.
				_ = try reifyList(object, toCount: Int(place.position) + 1)
			}
			return arrayDelete(object.ref, at: Int(place.position))
		}
		// The text of the key can be the answer of a method, which may
		// change what the target holds: the target is read after it.
		let text = try hashKey(key, in: target)
		let object = heap.decont(target)
		guard heap.isDefined(object) else {
			return .absent
		}
		guard heap.isHash(object) else {
			if isListOfItself(object) && !heap.isPair(object) {
				// As above, for a value that has no keys.
				throw asFailure(raise(.adHoc, "Can not remove values from a \(typeName(of: object))"))
			}
			throw raise(.adHoc, "Cannot delete a key of \(typeName(of: object))")
		}
		if isImmutableMap(object.ref) {
			// A `Map` keeps its keys, and says so for one it lacks too.
			throw asFailure(raise(.adHoc, "Can not remove values from a \(typeName(of: object))"))
		}
		return hashDelete(object.ref, text)
	}

	/// Removes an element of an array: the place becomes one that was
	/// never assigned. When it was the last one, the array gets shorter
	/// by it and by every such place in front of it.
	///
	/// - Parameters:
	///   - array: An array.
	///   - index: The index, not negative.
	/// - Returns: The slot the element had, or ``Value/absent`` when the
	///   array has no element there. Not rooted: the array no longer
	///   holds it.
	public mutating func arrayDelete(_ array: ObjRef, at index: Int) -> Value {
		// Among the elements there are: one still to come is not there.
		var count = heap.reifiedCount(array)
		guard index >= 0, index < count, !heap.isGuardedList(array) else {
			// No such element, or an array this function does not take
			// elements out of: one whose places all have a value.
			return .absent
		}
		let storage = heap.field(array, ListLayout.storage).ref
		let slot = heap.field(storage, index)
		heap.setField(storage, index, .absent)
		// An array with a part still to come does not end here: its last
		// computed element is followed by those that are not computed yet,
		// and taking the place away would hand its index to the next of
		// them.
		if index == count - 1 && !heap.field(array, ListLayout.pending).isObject && heap.aux(of: array) & ListFlags.shaped.rawValue == 0 {
			while count > 0 && heap.field(storage, count - 1).isAbsent {
				count -= 1
			}
			heap.setField(array, ListLayout.count, .int(Int64(count)))
		}
		return slot
	}

	// MARK: Slices

	/// The indices or keys a subscript is about.
	///
	/// A subscript is a slice when what stands between the brackets is,
	/// outside of a container, a list, a `Seq`, a range or the star; empty
	/// brackets (an absent `index`) and the star stand for every element.
	/// Anything in a container is one index, a list included. Code as an
	/// index (`*-1`) is called with the number of elements of the target
	/// and what it gives is looked at again, so `0..*-2` is a slice. A
	/// range of indices without an end stops at the last element of the
	/// target; a target that has no end either is refused.
	///
	/// - Parameters:
	///   - index: What stands between the brackets, as it is; in rooted
	///     memory. Absent for empty brackets.
	///   - target: What is subscripted, as it is; in rooted memory.
	///   - positional: True for `[ ]`, false for `{ }`.
	/// - Returns: The keys as a new list, not rooted, and whether the
	///   subscript is a slice. An element of the list is one index or key,
	///   left in its container when it had one; an element that is a list
	///   outside of a container holds the keys of a slice nested in this
	///   one. Without a slice the list has exactly one element.
	/// - Throws: ``Raise`` for what code given as an index throws, and of
	///   class `X::Cannot::Lazy` for an endless index on an endless target.
	public mutating func subscriptKeys(of index: Value, in target: Value, positional: Bool) throws(Raise) -> (keys: Value, isSlice: Bool) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let keys = heap.keep(makeEmptyList(type: .list))
		let isSlice = try appendSubscriptKeys(index, in: target, positional: positional, to: keys)
		return (keys, isSlice)
	}

	// Appends the keys `index` stands for to `keys`; true when it stands
	// for a slice. See `subscriptKeys`. Everything lies in rooted memory.
	mutating func appendSubscriptKeys(_ index: Value, in target: Value, positional: Bool, to keys: Value) throws(Raise) -> Bool {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if index.isContainer {
			// One index, whatever the container holds.
			listPush(keys, index)
			return false
		}
		// A list among the indices is taken apart by this function
		// calling itself, directly or through `appendLazyKeys`: one
		// level of the native stack for each level of the nesting.
		try requireNativeStack()
		var given = index
		if positional {
			// Code may give code again; the bound keeps code that gives
			// itself from going on for ever.
			var turns = 0
			while turns < ElementPlace.nestedCodeLimit && given.isObject && (heap.isInvocable(given) || heap.isDispatcher(given)) {
				var wanted = 1
				if !heap.isDispatcher(given) {
					let code = heap.code(of: given.ref)
					wanted = heap.parameterCount(of: code)
					if wanted == 0 && heap.parameters(of: code).contains(where: { $0.kind == .slurpyPositional || $0.kind == .capture }) {
						wanted = 1
					}
				}
				let count = Value.int(try codeIndexCount(of: target))
				// What the code gives is taken as it is: a list or a
				// range it gives outside of a container is a slice.
				given = heap.keep(try call(given, [Value](repeating: count, count: wanted)))
				turns += 1
				if given.isContainer {
					listPush(keys, given)
					return false
				}
			}
		}
		if !given.isObject && !given.isAbsent {
			// What code as an index gives nearly always: one number. None
			// of the questions below is for it.
			listPush(keys, given)
			return false
		}
		let isEverything = given.isAbsent || (given.isObject && heap.isDefined(given) && heap.typeID(of: given) == .whatever)
		if isEverything {
			if positional {
				let count = try positionCount(of: target)
				var position: Int64 = 0
				while position < count {
					listPush(keys, .int(position))
					position += 1
				}
			} else {
				let object = heap.decont(target)
				if heap.isHash(object) {
					var entry = 0
					while entry < heap.hashEntryCount(object.ref) {
						let key = hashKeyObject(object.ref, entry)
						if !key.isAbsent {
							listPush(keys, key)
						}
						entry += 1
					}
				} else if hasSubscriptMethod(classSupport.atKey, object) {
					// A class that answers `{ }` itself says which keys it
					// has.
					try appendKeysThroughMethod(of: object, to: keys)
				}
			}
			return true
		}
		// A list that is all there, which is what a list of indices nearly
		// always is, is asked nothing more: the questions about ranges,
		// sequences and lazy sources are calls, and each has its price.
		// Both tests here are reads in line; the second is `isRange`,
		// written out for the same reason.
		let isPlainList = heap.isList(given) && !heap.field(given.ref, ListLayout.pending).isObject
		let ranged = !isPlainList && given.isObject && heap.typeID(of: given) == .range
			&& !heap.header(of: given.ref).isTypeObject
		if positional, ranged, let last = try lastIndexOfRangeFromStar(given.ref, in: target) {
			// A range of indices that starts at the star starts at the
			// first element: `[* .. *]` is every element there is.
			guard last < 1 << 28 else {
				throw raise(.internalError, "A slice of more than \(1 << 28) elements cannot be made")
			}
			var next: Int64 = 0
			while next <= last {
				listPush(keys, .int(next))
				next += 1
			}
			return true
		}
		if ranged && isIntegerRange(given.ref) {
			var next = rangeFirst(given.ref)
			let last: Int64
			if let end = rangeLast(given.ref) {
				last = end
			} else {
				guard positional else {
					throw raise(
						ExceptionName("X::Cannot::Lazy"),
						"Cannot use a lazy list as the keys of a slice",
						fields: [FaultField("action", .string("slice"))]
					)
				}
				// An endless range of indices ends with the target,
				// which says so itself when it has no end either.
				last = try positionCount(of: target) - 1
				if next > last && next > 0 && isListOfItself(heap.decont(target)) {
					// As in `appendLazyKeys`: indices that start past the
					// one position of a value that is not positional keep
					// the first, and the element under it fails.
					listPush(keys, .int(next))
					return true
				}
			}
			guard last < next || last - next < 1 << 28 else {
				throw raise(.internalError, "A slice of more than \(1 << 28) elements cannot be made")
			}
			while next <= last {
				listPush(keys, .int(next))
				next += 1
			}
			return true
		}
		if !isPlainList && positional && !ranged && isLazySource(given) {
			try appendLazyKeys(given, in: target, to: keys)
			return true
		}
		var list = given
		if !isPlainList && (ranged || isSeq(given) || isLazyList(given)) {
			// Every key: values still to come are computed here. A
			// sequence of keys is read where it is: the keys of one
			// subscript can be asked for more than once.
			try keepSeq(given)
			list = heap.keep(try reify(given))
		}
		guard heap.isList(list) else {
			listPush(keys, given)
			return false
		}
		var position = 0
		while position < heap.listCount(list.ref) {
			let slot = heap.elementValue(list.ref, Int64(position))
			position += 1
			if slot.isAbsent {
				listPush(keys, nilValue)
				continue
			}
			if slot.isContainer || !slot.isObject {
				// One index or key, as nearly every element of the list
				// is: a number, or a variable.
				listPush(keys, slot)
				continue
			}
			// A range or a sequence, told in line by its type; a type
			// object is neither.
			let type = heap.typeID(of: slot)
			let isWalked = (type == .range || type == .seq) && !heap.header(of: slot.ref).isTypeObject
			let isCode = positional && (heap.isInvocable(slot) || heap.isDispatcher(slot))
			let isStar = positional && heap.isDefined(slot) && type == .whatever
			if !(heap.isList(slot) || isWalked || isCode || isStar) {
				listPush(keys, slot)
				continue
			}
			// A list in the list is a slice in the slice, and so is the
			// star, which stands for every element; code is asked and
			// gives one index, or such a list. A slice in the slice that
			// stands for no element at all leaves nothing behind.
			let inner = heap.keep(makeEmptyList(type: .list))
			if try appendSubscriptKeys(slot, in: target, positional: positional, to: inner) {
				if heap.listCount(inner.ref) > 0 {
					listPush(keys, inner)
				}
			} else if heap.listCount(inner.ref) > 0 {
				listPush(keys, heap.elementValue(inner.ref, 0))
			}
		}
		return true
	}

	// The last index a range of indices stands for when its lower end is
	// the star, which a range keeps as `-Inf`: the upper end when it is a
	// whole number, the last element of the target when there is none.
	// Nil for every other range. The target lies in rooted memory.
	mutating func lastIndexOfRangeFromStar(_ range: ObjRef, in target: Value) throws(Raise) -> Int64? {
		let min = heap.field(range, RangeLayout.min)
		guard min.isNum, min.numValue == -.infinity else {
			return nil
		}
		let max = heap.field(range, RangeLayout.max)
		if isPositiveInfinity(max) {
			return try positionCount(of: target) - 1
		}
		guard max.isInt else {
			return nil
		}
		return rangeFlags(range).contains(.excludesMax) ? max.intValue - 1 : max.intValue
	}

	// Appends the keys a lazy list of indices stands for in `[ ]`: the
	// indices are taken one by one, and the first that points at no
	// element of the target ends the slice, so the slice of a target
	// shorter than the indices is as short as the target and is not
	// filled up. A list among the indices is a slice in the slice, as in
	// any index. Everything lies in rooted memory.
	@inline(never)
	mutating func appendLazyKeys(_ index: Value, in target: Value, to keys: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if comesWithoutEnd(index) && isLazySource(heap.decont(target)) {
			// Neither side would ever end the slice.
			throw raise(
				ExceptionName("X::Cannot::Lazy"),
				"Cannot use a lazy list as the keys of a slice",
				fields: [FaultField("action", .string("slice"))]
			)
		}
		// A sequence of indices is read where it is: the keys of one
		// subscript can be asked for more than once.
		try keepSeq(index)
		let iterator = heap.keep(try makeValueIterator(over: index))
		guard iterator.isObject, heap.typeID(of: iterator) == .forIterator else {
			return
		}
		var isFirst = true
		while true {
			// One scope an index: their number has no bound.
			let turn = heap.openScope()
			defer { heap.closeScope(turn) }
			let next = try forIteratorNext(iterator)
			if next.isAbsent {
				return
			}
			let key = heap.keep(next)
			let isCode = key.isObject && (heap.isInvocable(key) || heap.isDispatcher(key))
			if !key.isContainer && (heap.isList(key) || isRange(key) || isSeq(key) || isCode) {
				let inner = heap.keep(makeEmptyList(type: .list))
				if try appendSubscriptKeys(key, in: target, positional: true, to: inner) {
					if heap.listCount(inner.ref) > 0 {
						listPush(keys, inner)
					}
				} else if heap.listCount(inner.ref) > 0 {
					listPush(keys, heap.elementValue(inner.ref, 0))
				}
				continue
			}
			let position = try elementPosition(key)
			guard try positionExists(position, in: target) else {
				if isFirst && position > 0 && isListOfItself(heap.decont(target)) {
					// A value that is not positional has the one position,
					// and indices that start past it point at nothing:
					// the index is kept, and the element under it fails
					// the way it does in a slice that is not lazy.
					listPush(keys, key)
				}
				return
			}
			isFirst = false
			listPush(keys, key)
		}
	}

	// Whether a value without a container around it counts as a list of
	// itself in `[ ]`: a defined value that is neither positional nor one
	// of those whose elements past the end are `Nil`.
	func isListOfItself(_ object: Value) -> Bool {
		guard heap.isDefined(object), object != nilValue else {
			return false
		}
		return !(isSeq(object) || isRange(object) || heap.isList(object) || isMatch(object) || isCapture(object)
			|| isFailure(object))
	}

	// Whether a value without a container around it is the type object
	// `Mu`: the subscripts are routines whose candidates take `Any`, so it
	// has no elements at all, not even the missing ones of a variable
	// waiting to become an array. Only `Mu` itself is asked about: roles,
	// subsets and junction types stand outside `Any` too and have rules of
	// their own.
	func hasNoSubscript(_ object: Value) -> Bool {
		object.isObject && heap.header(of: object.ref).isTypeObject && heap.typeID(of: object) == .mu
	}

	// The failure of a subscript of such a type object: no candidate of
	// the routine takes it. `[ ]` shows what it was called with as values,
	// `{ }` as types.
	@inline(never)
	mutating func subscriptRefused(_ object: Value, _ index: Value, positional: Bool) -> Raise {
		let key = heap.decont(index)
		let keyIsTypeObject = key.isObject && heap.header(of: key.ref).isTypeObject
		let passed: String
		if positional {
			var shown = keyIsTypeObject ? "(\(typeName(of: key)))" : ((try? stringify(key)) ?? typeName(of: key))
			if shown.count > 23 {
				shown = String(shown.prefix(20)) + "..."
			}
			passed = "(\(typeName(of: object))), \(shown)"
		} else {
			passed = "\(typeName(of: object)):U, \(typeName(of: key))\(keyIsTypeObject ? ":U" : ":D")"
		}
		let routine = positional ? "postcircumfix:<[ ]>" : "postcircumfix:<{ }>"
		return raise(
			.multiNoMatch,
			"Cannot resolve caller \(routine)(\(passed)); none of these signatures matches:\n    (Any \\SELF, |)"
		)
	}

	// Whether the target of `[ ]` has an element at a position; an element
	// that is produced on demand is produced to find out. The target lies
	// in rooted memory.
	mutating func positionExists(_ position: Int64, in target: Value) throws(Raise) -> Bool {
		guard position >= 0 else {
			return false
		}
		let object = heap.decont(target)
		if isSeq(object) {
			// Asked of the values where they are, so they are kept.
			try keepSeq(object)
			return !(try seqValue(object, at: Int(position))).isAbsent
		}
		if isRange(object) {
			guard isIntegerRange(object.ref) else {
				return !(try rangeValue(object, at: Int(position))).isAbsent
			}
			guard let last = rangeLast(object.ref) else {
				return true
			}
			return rangeFirst(object.ref) + position <= last
		}
		if heap.isList(object) {
			if position >= Int64(heap.reifiedCount(object.ref)) && isLazyList(object) {
				_ = try reifyList(object, toCount: Int(position) + 1)
			}
			return !heap.elementValue(object.ref, position).isAbsent
		}
		if isMatch(object) {
			let captures = matchPositionalCaptures(of: object)
			return captures.isObject && position < Int64(heap.listCount(captures.ref))
		}
		// Anything else is a list of itself.
		return heap.isDefined(object) && position == 0
	}

	/// The element or the elements a subscript without adverbs gives:
	/// `target[index]` or `target{index}` in full, slices included.
	///
	/// A single element is what the subscript of one index gives: the
	/// container of the element, or one that creates the element when it
	/// is assigned to. A slice is a `List` of those, so assigning to the
	/// slice assigns to the elements, and a slice nested in the index
	/// gives a list nested in the result.
	///
	/// - Parameters:
	///   - target: What is subscripted, as it is; in rooted memory.
	///   - index: What stands between the brackets, as it is; in rooted
	///     memory.
	///   - positional: True for `[ ]`, false for `{ }`.
	///   - forStore: The subscript is the target of an assignment written
	///     straight to it. Only an object whose class answers the
	///     subscript itself cares: one index or key, and every key of a
	///     list of keys in `{ }`, then goes to its method `ASSIGN-POS` or
	///     `ASSIGN-KEY` without the element being asked for. The elements
	///     of a list of indices in `[ ]` are read all the same.
	/// - Returns: The element or the list; not rooted.
	public mutating func elements(of target: Value, at index: Value, positional: Bool, forStore: Bool = false) throws(Raise) -> Value {
		if index.isContainer || index.isInt {
			return try singleElement(of: target, at: index, positional: positional, forStore: forStore)
		}
		if positional && isTwoStars(index) {
			return try leafElements(of: target)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if positional, index.isAbsent || (index.isObject && heap.isDefined(index) && heap.typeID(of: index) == .whatever) {
			let receiver = heap.decont(target)
			if heap.isShaped(receiver), heap.isGuardedList(receiver.ref), !heap.header(of: receiver.ref).isTypeObject,
				(shape(of: receiver.ref)?.count ?? 1) > 1
			{
				// Every element of an array with several dimensions: its
				// leaves; without an index, the array itself.
				return index.isAbsent ? receiver : leafSlots(of: receiver.ref)
			}
			if hasSubscriptMethod(classSupport.atPos, receiver), !heap.isList(receiver) {
				// Every element of an object that is no list is the
				// object: its class is asked for single elements only.
				let whole = heap.keep(makeEmptyList(type: .list, capacity: 1))
				listPush(whole, receiver)
				return whole
			}
		}
		let isCode = positional && index.isObject && (heap.isInvocable(index) || heap.isDispatcher(index))
		let found = try subscriptKeys(of: index, in: target, positional: positional)
		let keys = heap.keep(found.keys)
		guard found.isSlice else {
			let key = heap.listCount(keys.ref) > 0 ? heap.elementValue(keys.ref, 0) : index
			if isCode && !key.isContainer {
				// A position code worked out is reported as such when it
				// points in front of the first element (`@a[*-9]`).
				let position = try elementPosition(key)
				if position < 0 {
					let object = heap.decont(target)
					let holdsNothing = target.isContainer && !heap.isDefined(object) && object != nilValue
					if holdsNothing {
						// Counted from the end of a variable that holds
						// nothing: no element, and nothing that could
						// become one.
						return .object(core.anyObject)
					}
					let isItem = !(isSeq(object) || isRange(object) || heap.isList(object) || isMatch(object))
					throw indexOutOfRange(ElementPlace(position: position, isComputed: true), ofItem: isItem)
				}
			}
			return try singleElement(of: target, at: key, positional: positional, forStore: forStore)
		}
		if positional && forStore {
			// Asked in line first: an array, which is what a slice is
			// assigned to nearly always, never gets as far as the call.
			let held = heap.decont(target)
			if heap.isList(held) && !heap.isArray(held) && isWritableBuffer(held) {
				// The bytes of a buffer are no containers: the slice that
				// is assigned to is one of containers that store into the
				// buffer.
				return try bufferSliceElements(of: held, keys: keys)
			}
		}
		let slice = heap.keep(try sliceElements(of: target, keys: keys, positional: positional, forStore: forStore && !positional))
		if positional, !forStore, !heap.isList(index), !isSeq(index), heap.isPacked(heap.decont(target)) {
			// Read with a range, the star or code, a slice of an array of
			// a native type is such an array; one that is assigned to
			// stays the list of its elements.
			return try nativeSlice(slice, of: heap.decont(target), index: index)
		}
		return slice
	}

	// The element under one index or key. Both lie in rooted memory.
	mutating func singleElement(of target: Value, at key: Value, positional: Bool, forStore: Bool = false) throws(Raise) -> Value {
		if positional {
			return try CoreLists.atPos(&self, target, key, instruction: forStore ? Instruction.storeMark : 0)
		}
		return try CoreHashes.atKey(&self, target, key, forStore: forStore)
	}

	// The list of the elements under the keys `subscriptKeys` gave.
	// Everything lies in rooted memory; the result is not rooted.
	mutating func sliceElements(of target: Value, keys: Value, positional: Bool, forStore: Bool = false) throws(Raise) -> Value {
		// A list among the keys is a slice of its own: one level of the
		// native stack for each level of the nesting.
		try requireNativeStack()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let count = heap.listCount(keys.ref)
		let result = heap.keep(makeEmptyList(type: .list, capacity: count))
		var position = 0
		while position < heap.listCount(keys.ref) {
			let key = heap.elementValue(keys.ref, Int64(position))
			position += 1
			if !key.isContainer && heap.isList(key) {
				listPush(result, try sliceElements(of: target, keys: key, positional: positional, forStore: forStore))
			} else if positional {
				do {
					listPush(result, try singleElement(of: target, at: key, positional: true, forStore: forStore))
				} catch {
					// An index that points at no element anywhere is the
					// failure of the one element it was written for; among
					// the indices of a slice there is no place for it, and
					// it is thrown.
					throw asThrown(error)
				}
			} else {
				listPush(result, try singleElement(of: target, at: key, positional: positional, forStore: forStore))
			}
		}
		return result
	}

	// MARK: The identity of a value

	// The identity of a junction: a value, the same as another of the same
	// kind whose values are the same in the same order. Without this two
	// junctions written alike would be two keys of a hash that keeps its
	// keys as objects. `values` is the list of the junction, which the
	// caller keeps alive.
	@inline(never)
	mutating func junctionIdentityText(_ name: String, _ kind: JunctionKind, _ values: Value) throws(Raise) -> String {
		// A junction among the values comes back here: one level of the
		// native stack for each level of the nesting.
		try requireNativeStack()
		var texts: [String] = []
		var index = 0
		while index < heap.listCount(values.ref) {
			texts.append(try identityText(of: listValue(values.ref, index)))
			index += 1
		}
		return name + "|\(kind)(" + texts.joined(separator: ", ") + ")"
	}

	/// The text that stands for the identity of a value: two values have
	/// the same text exactly when they are the same value. A number, a
	/// string and a `Bool` are told by their type and what they hold, so
	/// `42`, `"42"` and `<42>` are three values; a type object by its
	/// type; any other object by itself. A class with a method `WHICH`
	/// written in the language answers through it.
	///
	/// This is the key of a hash that keeps its keys as objects, and what
	/// `.WHICH` of the library is made of.
	///
	/// - Parameter value: The value, in rooted memory; a container is
	///   replaced by its content.
	/// - Throws: ``Raise`` when the method `WHICH` of the value fails.
	public mutating func identityText(of value: Value) throws(Raise) -> String {
		let content = heap.decont(value)
		if content.isInt {
			return "Int|\(content.intValue)"
		}
		if content.isNum {
			return "Num|\(content.numValue.bitPattern)"
		}
		if content.isBool {
			return content.boolValue ? "Bool|True" : "Bool|False"
		}
		guard content.isObject else {
			return "Mu|"
		}
		let name = typeName(of: content)
		if heap.header(of: content.ref).isTypeObject {
			return name + "|U"
		}
		if let parts = junctionParts(content) {
			return try junctionIdentityText(name, parts.kind, parts.values)
		}
		let type = heap.typeID(of: content)
		if classSupport.whichMethodCount != 0, type != .null, types.findMethod(classSupport.which, in: type).kind == .code {
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let answer = heap.keep(try callMethod(classSupport.which, on: content))
			return try CoreOperators.string(&self, answer)
		}
		if heap.isComplex(content) {
			// Told by the bits of its parts, as a `Num` is: a negative
			// zero is not a positive one, and every `NaN` is the same.
			let parts = heap.complexParts(of: content)
			let real = parts.re.isNaN ? Double.nan.bitPattern : parts.re.bitPattern
			let imaginary = parts.im.isNaN ? Double.nan.bitPattern : parts.im.bitPattern
			return "\(name)|\(real)|\(imaginary)"
		}
		if type != .str, heap.isStr(content), let place = enumerationPosition(of: content) {
			// Two keys of an enumeration that hold one text are two
			// values; a number of one shows as its key below.
			return "\(name)|\(place.index)"
		}
		if heap.isStr(content) || heap.isBigInt(content) || heap.isRational(content) {
			// Told by what it holds: the text of the value says it all.
			return name + "|" + (try CoreOperators.string(&self, content))
		}
		if heap.isPair(content) {
			let held = heap.pairValue(content.ref)
			if !held.isContainer {
				// A pair of a key and a plain value is a value: two
				// written alike are one key. With its value in a
				// container it is the variable it holds, told by itself.
				//
				// A pair in a pair is told the same way, one level of
				// the native stack for each.
				try requireNativeStack()
				let key = try identityText(of: heap.pairKey(content.ref))
				return name + "|" + key + "|" + (try identityText(of: held))
			}
		}
		// Objects do not move, and one that is a key stays alive.
		return name + "|#\(content.ref.index)"
	}

	/// Whether two values are the same by what their classes say: for a
	/// pair of values of which at least one is an object of a class with
	/// a method `WHICH` written in the language, whether both have the
	/// same ``identityText(of:)``. Nil for every other pair, which is told
	/// apart without asking anybody; no value is asked before a class has
	/// such a method.
	///
	/// - Parameters:
	///   - lhs: One value; in rooted memory.
	///   - rhs: The other; in rooted memory.
	/// - Throws: ``Raise`` when a method `WHICH` fails.
	public mutating func identityThroughMethod(_ lhs: Value, _ rhs: Value) throws(Raise) -> Bool? {
		guard classSupport.whichMethodCount != 0 else {
			return nil
		}
		let a = heap.decont(lhs)
		let b = heap.decont(rhs)
		guard hasWhichMethod(a) || hasWhichMethod(b) else {
			return nil
		}
		let first = try identityText(of: a)
		let second = try identityText(of: b)
		return first == second
	}

	// Tells whether a value, outside of a container, is an object of a
	// class with a method `WHICH` written in the language.
	func hasWhichMethod(_ value: Value) -> Bool {
		guard value.isObject, !heap.header(of: value.ref).isTypeObject else {
			return false
		}
		let type = heap.typeID(of: value)
		return type != .null && types.findMethod(classSupport.which, in: type).kind == .code
	}

	// MARK: What code says it returns

	/// The name of the routine that gives a closure another return type:
	/// two arguments, the closure and the type object; the result is a
	/// new closure of the same code and the same captures that answers
	/// `.of` with the type. Code that is no closure is returned as it is.
	/// Nothing is checked when the closure returns. For the core prelude,
	/// whose composition of two routines returns what the outer one says.
	public static let codeWithReturnTypeRoutineName = "CODE-WITH-RETURN-TYPE"

	/// The type object of what a callable says it returns: the type
	/// written after `-->`, `returns` or `of` where its code was
	/// declared, or the one it was given later
	/// (``codeWithReturnTypeRoutineName``); `Mu` for code that says
	/// nothing, for a routine written in Swift and for anything that is
	/// no code. A dispatcher answers for its `proto`.
	///
	/// - Parameter callable: The value; a container is replaced by its
	///   content.
	public func returnType(of callable: Value) -> Value {
		let content = heap.decont(callable)
		let anything = Value.object(types.typeObject(of: .mu))
		if heap.isDispatcher(content) {
			let proto = heap.field(content.ref, DispatcherLayout.proto)
			return proto.isObject ? returnType(of: proto) : anything
		}
		if heap.isClosure(content) {
			let code = heap.code(of: content.ref)
			let own = ClosureLayout.firstCapture + heap.captureCount(of: code)
			if Int(heap.header(of: content.ref).fieldCount) > own {
				// A closure that was given a type of its own carries it
				// behind its captures.
				let given = heap.field(content.ref, own)
				return given.isObject ? given : anything
			}
			return .object(types.typeObject(of: heap.returnType(ofCode: code)))
		}
		if heap.isCode(content) {
			return .object(types.typeObject(of: heap.returnType(ofCode: content.ref)))
		}
		return anything
	}

	// A copy of a closure that says it returns `type`: the same code and
	// captures, and the type object in one more field behind them. Both
	// values are protected here; the result is not rooted.
	mutating func closure(_ closure: ObjRef, returning type: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(closure))
		heap.protect(type)
		let code = heap.code(of: closure)
		let own = ClosureLayout.firstCapture + heap.captureCount(of: code)
		let copy = heap.allocate(
			type: heap.typeID(of: .object(closure)),
			fieldCount: own + 1,
			payloadBytes: MemoryLayout<CodeEntry>.stride,
			payloadKind: .closure
		)
		heap.payloadPointer(copy).storeBytes(of: heap.codePayload(code).pointee.entry, as: CodeEntry.self)
		var index = 0
		while index < own {
			heap.setField(copy, index, heap.field(closure, index))
			index += 1
		}
		heap.setField(copy, own, type)
		return .object(copy)
	}

	// MARK: Objects a loop walks

	// The values a `for` loop walks for an object, outside of a
	// container, whose class has a method `iterator` written in the
	// language: what its method `list` gives, a `Seq` produced to its
	// end. Nil for every other value, which is one turn. The value lies
	// in rooted memory; the result is not rooted.
	mutating func listThroughMethod(_ source: Value) throws(Raise) -> Value? {
		guard classSupport.iteratorMethodCount != 0, source.isObject, !heap.header(of: source.ref).isTypeObject else {
			return nil
		}
		let type = heap.typeID(of: source)
		// Both methods have to be the class's own: the `list` every value
		// has is this very question.
		guard type != .null, types.findMethod(classSupport.iterator, in: type).kind == .code,
			types.findMethod(classSupport.list, in: type).kind == .code
		else {
			return nil
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let listed = heap.keep(heap.decont(try callMethod(classSupport.list, on: source)))
		// Every element: a list with a part still to come is computed.
		let whole = try reify(listed)
		return heap.isList(whole) ? whole : nil
	}

	// MARK: Hashes that keep their keys as objects

	/// Makes a `Hash` whose keys are kept as the objects they are: two
	/// keys are the same when ``identityText(of:)`` says so, and the
	/// methods that give keys give the objects.
	///
	/// - Parameters:
	///   - keyType: The type object every key has to be an instance of;
	///     ``Value/absent`` for any.
	///   - descriptor: The descriptor of the value containers, or `.null`.
	///   - type: The type of the hash: `Hash`, or a type derived from it
	///     that names the types of values and keys
	///     (``objectHashType(named:)``).
	/// - Returns: The hash; not rooted.
	public mutating func makeObjectHash(keyType: Value = .absent, descriptor: ObjRef = .null, type: TypeID = .hash) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(keyType)
		if !descriptor.isNull {
			heap.protect(.object(descriptor))
		}
		let keys = heap.keep(makeHash())
		let hash = heap.allocate(
			type: type,
			fieldCount: type == .hash ? HashLayout.objectFieldCount : instanceFieldCount(of: type, atLeast: HashLayout.objectFieldCount),
			payloadKind: .hash
		)
		heap.setField(hash, HashLayout.count, .int(0))
		heap.setField(hash, HashLayout.used, .int(0))
		if !descriptor.isNull {
			heap.setField(hash, HashLayout.descriptor, .object(descriptor))
		}
		heap.setField(hash, HashLayout.keyObjects, keys)
		heap.setField(hash, HashLayout.keyType, keyType)
		return .object(hash)
	}

	/// The type of the hashes that keep their keys as objects under one
	/// name, such as `Hash[Any,Int]`: a type derived from `Hash`, defined
	/// the first time the name is asked for. A value of it is a `Hash` to
	/// every test and has the methods of one; only its name and its type
	/// object are its own.
	///
	/// - Parameter name: The name, with the types of values and keys in
	///   brackets.
	/// - Returns: The type; `Hash` itself when no such type can be defined.
	public mutating func objectHashType(named name: String) -> TypeID {
		if let existing = findType(named: name) {
			return existing
		}
		return (try? defineType(name: name, parents: [.hash])) ?? .hash
	}

	/// Makes a hash of one of the types ``objectHashType(named:)`` gave
	/// to a hash that exists: what `new` on the type object of such a hash
	/// answers. The hash keeps its keys as objects of the type the hashes
	/// of that type keep, and holds what the arguments give, taken the way
	/// braces take what they hold.
	///
	/// - Parameters:
	///   - type: The type of the hash.
	///   - arguments: The arguments of the call, in rooted memory.
	///   - first: The index of the first argument the hash is to hold.
	/// - Returns: The hash, not rooted; nil for a type no hash that keeps
	///   its keys as objects has been made of.
	/// - Throws: ``Raise`` for an argument the hash cannot hold.
	public mutating func makeObjectHash(ofType type: TypeID, holding arguments: Arguments, from first: Int) throws(Raise) -> Value? {
		guard let keys = objectHashKeyTypes[type.raw] else {
			return nil
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let keyType: Value = keys == .null ? .absent : .object(types.typeObject(of: keys))
		var descriptor = ObjRef.null
		if let values = containerElementTypes[type.raw] {
			// The values are held to the type the hash type names.
			descriptor = objectHashValueDescriptor(values)
			if !descriptor.isNull {
				heap.protect(.object(descriptor))
			}
		}
		let hash = heap.keep(makeObjectHash(keyType: keyType, descriptor: descriptor, type: type))
		try CoreSubscripts.fill(&self, hash, arguments, from: first)
		return hash
	}

	// The descriptor of the value containers of a hash that keeps its
	// keys as objects and its values to a type; null for `Any`, which
	// needs none. A type that narrows or coerces (`Int:D`, `Int(Str)`)
	// constrains the containers the way it constrains those of a variable
	// declared with it: one that only narrows by the type it narrows and
	// the mark of the descriptor, a coercion as a type of its own; both
	// start with the type object of the target. The result is not rooted.
	//
	// `name` is the name of the variable the hash belongs to; with one,
	// a hash of `Any` gets a descriptor too, which takes every value and
	// only carries the name.
	mutating func objectHashValueDescriptor(_ values: TypeID, name: String = "") -> ObjRef {
		if values == .any {
			if name.isEmpty {
				return .null
			}
			return makeDescriptor(constraint: .mu, defaultValue: .object(core.anyObject), name: name)
		}
		var constraint = values
		var initial = values
		var definedness = ParameterInfo.Definedness.any
		if let record = coercionRecords[values.raw] {
			initial = record.target
			definedness = record.definedness
			if record.source == .null {
				constraint = record.target
			}
		}
		return makeDescriptor(
			constraint: constraint, defaultValue: .object(types.typeObject(of: initial)), name: name, definedness: definedness)
	}

	/// Makes an empty hash that keeps its keys as objects of one type and
	/// its values to another: the hash of a variable declared with a type
	/// of keys (`my Int %h{Str}`). The hash is of the type named after
	/// both (`Hash[Int,Str]`), which is defined on the way.
	///
	/// - Parameters:
	///   - keyType: The type object of the keys, as the declaration wrote
	///     it: for `%h{Int:D}` and `%h{Int(Str)}` the type object of the
	///     type ``coercionType(target:definedness:source:)`` gives. It is
	///     what `.keyof` answers, and what a key is turned into.
	///   - valueType: The type object of the values, written the same
	///     way; anything that is no object leaves the values untyped.
	///   - variable: The name of the variable the hash is made for, with
	///     its sigil; empty for a hash that belongs to none.
	/// - Returns: The hash; not rooted. The arguments do not have to be
	///   rooted either.
	public mutating func makeObjectHash(keyType: Value, valueType: Value, name variable: String = "") -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(keyType)
		heap.protect(valueType)
		let name = "Hash[\(typeName(of: valueType)),\(typeName(of: keyType))]"
		let type = objectHashType(named: name)
		objectHashKeyTypes[type.raw] = heap.typeID(of: keyType)
		var descriptor = ObjRef.null
		if valueType.isObject {
			// The type of the values, which a binding to `my T %h` is
			// checked against.
			let values = heap.typeID(of: valueType)
			containerElementTypes[type.raw] = values
			// The values are held to their type (`my Bool %h{Mu}`); one
			// that takes anything needs no descriptor.
			descriptor = objectHashValueDescriptor(values, name: variable)
			if !descriptor.isNull {
				heap.protect(.object(descriptor))
			}
		}
		return makeObjectHash(keyType: keyType, descriptor: descriptor, type: type)
	}

	/// The hash of a package variable declared with a type of keys
	/// (`our %h{Any}`): the variable of the global package under `name`
	/// as a hash that keeps its keys as objects, made on first use like
	/// ``globalVariable(_:)`` makes every other.
	///
	/// - Parameters:
	///   - name: The name with its sigil and package, for example `%A::h`.
	///   - keyType: The type object of the keys.
	///   - valueType: The type object of the values.
	/// - Returns: The hash, which is rooted; nil when the variable exists
	///   already as something else, a hash of strings or one of other
	///   types: what holds it cannot be replaced under those who use it.
	public mutating func globalObjectHash(_ name: String, keyType: Value, valueType: Value) -> Value? {
		let symbol = symbols.intern(name)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let made = heap.keep(makeObjectHash(keyType: keyType, valueType: valueType, name: name))
		guard let slot = globals[symbol] else {
			globals[symbol] = heap.addPermanentRoot(made)
			return made
		}
		let existing = heap.permanentRoot(slot)
		guard existing.isObject, heap.isHash(existing), isObjectHash(existing.ref),
			heap.typeID(of: existing) == heap.typeID(of: made)
		else {
			return nil
		}
		return existing
	}

	/// The type a hash was declared to hold values of (`my Int %h`): the
	/// type object its value containers are constrained to, or for a hash
	/// of instances only or type objects only (`my Int:D %h`) the type
	/// narrowed the same way, made now and not rooted.
	///
	/// - Parameter value: Any value, outside of a container, reachable
	///   from a root.
	/// - Returns: The type; nil for a hash declared without a type of
	///   values, for a type object and for what is no hash.
	public mutating func hashValueType(_ value: Value) -> Value? {
		guard value.isObject, heap.isHash(value), !heap.header(of: value.ref).isTypeObject else {
			return nil
		}
		let descriptor = heap.field(value.ref, HashLayout.descriptor)
		guard descriptor.isObject else {
			return nil
		}
		let constraint = heap.field(descriptor.ref, DescriptorLayout.constraint)
		guard constraint.isObject, heap.typeID(of: constraint) != .mu else {
			return nil
		}
		return declaredType(ofDescriptor: descriptor.ref)
	}

	/// The name of the type of a hash from `:{ … }`: any value under any
	/// key.
	public static let objectHashLiteralTypeName = "Hash[Mu,Mu,Any]"

	/// Tells whether an associative object keeps its keys as objects.
	///
	/// A hash of a class has the fields of such a hash whether it is one
	/// or not, with its attributes behind them: what tells is the object
	/// that holds the keys.
	// Always inlined: it reads one header and one field, and called as an
	// ordinary method it is handed a copy of the whole runtime.
	@inlinable @inline(__always)
	public func isObjectHash(_ hash: ObjRef) -> Bool {
		Int(heap.header(of: hash).fieldCount) >= HashLayout.objectFieldCount && heap.field(hash, HashLayout.keyObjects).isObject
	}

	/// The type object the keys of a hash that keeps them as objects have
	/// to be instances of; ``Value/absent`` for any, and for every other
	/// hash.
	public func hashKeyType(_ hash: ObjRef) -> Value {
		isObjectHash(hash) ? heap.field(hash, HashLayout.keyType) : .absent
	}

	/// The text a value is stored under as a key of `target`: for a hash
	/// that keeps its keys as objects the identity of the value, which is
	/// remembered with the hash so that the key can be given back; for
	/// anything else the text that ``hashKey(_:)`` gives.
	///
	/// A hash declared with a type of keys is asked about that type here
	/// and nowhere else (``keyOfDeclaredType(_:_:)``): every way to an
	/// element, to read, store, bind, ask or remove, comes through this
	/// function, and only after the hash has turned out to keep its keys
	/// as objects, so that a hash of strings pays nothing for it.
	///
	/// - Parameters:
	///   - value: The key; in rooted memory.
	///   - target: What is subscripted, as it is; in rooted memory.
	/// - Throws: ``Raise`` when the value has no usable text, and what the
	///   coercion of the key throws.
	public mutating func hashKey(_ value: Value, in target: Value) throws(Raise) -> String {
		let before = heap.decont(target)
		guard before.isObject, heap.isHash(before), isObjectHash(before.ref) else {
			return try hashKey(value)
		}
		var key = heap.decont(value)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// The coercion and the identity can run code of the program,
		// which may give the variable the key came in another value.
		heap.protect(key)
		let wanted = heap.field(before.ref, HashLayout.keyType)
		if wanted.isObject {
			// The two common cases are told here, without the table of
			// the types that narrow or coerce. A value whose own type is
			// the type of the keys is a key: no value has a type that
			// narrows or coerces, or a subset, as its own, so for such a
			// type of keys this never holds; a type object is left to the
			// full check, which knows whether the type asks for an
			// instance. And everything below `Any` is a key of `Any`;
			// `Mu` and a junction are not below it, and are decided
			// there too.
			let wantedType = heap.typeID(of: wanted)
			let actual = heap.typeID(of: key)
			let isInstance = !key.isObject || !heap.header(of: key.ref).isTypeObject
			let fits = (isInstance && actual == wantedType)
				|| (wantedType == .any && actual != .null && types.isSubtype(actual, of: .any))
			if !fits {
				// Nothing else holds the key that a coercion made yet.
				key = heap.keep(try keyOfDeclaredType(key, wanted))
			}
		}
		let text = try identityText(of: key)
		// The identity can be the answer of a method: the hash is read
		// again after it.
		let hash = heap.decont(target)
		if hash.isObject, heap.isHash(hash), isObjectHash(hash.ref) {
			let keys = heap.field(hash.ref, HashLayout.keyObjects)
			if keys.isObject, hashFind(keys.ref, text).isAbsent {
				hashBind(keys.ref, key: text, key)
			}
		}
		return text
	}

	// The key a hash declared with a type of keys stores a value under.
	// The type is the one the declaration wrote, kept by the hash as a
	// type object (`HashLayout.keyType`): a plain type, one narrowed with
	// `:D` or `:U`, or a coercion (`Int(Str)`), for which the type table
	// knows the target, the source and what is asked about the value
	// being defined (`coercionRecords`).
	//
	// A key of the type, defined the way the type asks, comes back as it
	// is. A coercion turns a key its source takes into one of its
	// target; a `Failure` the conversion gave is thrown, whatever the key
	// was wanted for, since nothing can be stored under it. Every other
	// key fails as an argument of a parameter `key` of that type does. A
	// junction the type does not take is refused the way a routine
	// refuses one, so that the subscript is carried out for each of its
	// values.
	//
	// `key` is outside of a container and in rooted memory, `wanted` the
	// type object. The result is not rooted.
	@inline(never)
	mutating func keyOfDeclaredType(_ key: Value, _ wanted: Value) throws(Raise) -> Value {
		let type = heap.typeID(of: wanted)
		let actual = heap.typeID(of: key)
		if type == .mu {
			return key
		}
		if actual != .null, coercionRecords[type.raw] == nil, !types.isSubset(type), types.isSubtype(actual, of: type) {
			// The plain case, told without a call that could run code.
			return key
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let made = heap.keep(try coerced(key, through: type))
		if made.isAbsent {
			if key.isObject, !heap.header(of: key.ref).isTypeObject, heap.isJunction(key) {
				throw junctionRefused(key)
			}
			throw bindingTypeFailure("key", expected: types.name(of: type), type: type, key)
		}
		if isFailure(made), !isHandled(made) {
			throw raise(failure: made)
		}
		return made
	}

	/// The key of an entry as the program gave it: for a hash that keeps
	/// its keys as objects the object, for any other hash the string.
	///
	/// - Parameters:
	///   - hash: An associative object.
	///   - entry: The number of the entry, as for `heap.hashEntryKey`.
	/// - Returns: The key; ``Value/absent`` for the gap a removed element
	///   left.
	public func hashKeyObject(_ hash: ObjRef, _ entry: Int) -> Value {
		let stored = heap.hashEntryKey(hash, entry)
		guard !stored.isAbsent, isObjectHash(hash) else {
			return stored
		}
		let keys = heap.field(hash, HashLayout.keyObjects)
		guard keys.isObject else {
			return stored
		}
		let found = hashFind(keys.ref, heap.string(of: stored))
		return found.isAbsent ? stored : found
	}

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, after every other installation: the numbers of
	/// the native functions before stay as they are.
	mutating func installCoreSubscripts() {
		classSupport.atKey = symbols.intern("AT-KEY")
		classSupport.atPos = symbols.intern("AT-POS")
		classSupport.assignKey = symbols.intern("ASSIGN-KEY")
		classSupport.assignPos = symbols.intern("ASSIGN-POS")
		classSupport.existsKey = symbols.intern("EXISTS-KEY")
		classSupport.existsPos = symbols.intern("EXISTS-POS")
		classSupport.deleteKey = symbols.intern("DELETE-KEY")
		classSupport.deletePos = symbols.intern("DELETE-POS")
		classSupport.which = symbols.intern("WHICH")
		classSupport.iterator = symbols.intern("iterator")
		classSupport.list = symbols.intern("list")
		registerRoutine(Runtime.objectHashRoutineName, CoreSubscripts.objectHashLiteral)
		registerRoutine(Runtime.objectHashVariableRoutineName, CoreSubscripts.objectHashVariable)
		registerRoutine(Runtime.codeWithReturnTypeRoutineName, CoreSubscripts.codeWithReturnType)
		registerRoutine(Runtime.namedObjectHashRoutineName, CoreSubscripts.namedObjectHashVariable)
	}
}

enum CoreSubscripts {
	// See `Runtime.namedObjectHashRoutineName`. The arguments lie in the
	// registers of the caller.
	static func namedObjectHashVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, Runtime.namedObjectHashRoutineName, &runtime)
		let name = runtime.heap.decont(arguments[2])
		return runtime.makeObjectHash(
			keyType: runtime.heap.decont(arguments[0]),
			valueType: runtime.heap.decont(arguments[1]),
			name: runtime.heap.isStr(name) ? runtime.heap.string(of: name) : "")
	}

	// A closure with another return type; see
	// `Runtime.codeWithReturnTypeRoutineName`.
	static func codeWithReturnType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.codeWithReturnTypeRoutineName, &runtime)
		let callable = runtime.heap.decont(arguments[0])
		guard runtime.heap.isClosure(callable) else {
			return callable
		}
		return runtime.closure(callable.ref, returning: runtime.heap.decont(arguments[1]))
	}

	// `:{ … }`: a new hash that keeps its keys as objects, holding what
	// the expression between the braces gives. The arguments are taken
	// the way `hash-literal` takes its own.
	static func objectHashLiteral(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let type = runtime.objectHashType(named: Runtime.objectHashLiteralTypeName)
		runtime.objectHashKeyTypes[type.raw] = .null
		let hash = runtime.heap.keep(runtime.makeObjectHash(type: type))
		try fill(&runtime, hash, arguments, from: 0)
		return hash
	}

	// Gives a new hash what the arguments from `first` on hold, taken the
	// way `hash-literal` takes its own. The hash lies in rooted memory.
	static func fill(_ runtime: inout Runtime, _ hash: Value, _ arguments: Arguments, from first: Int) throws(Raise) {
		guard arguments.count > first else {
			return
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let elements = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var index = first
		while index < arguments.count {
			let argument = runtime.withoutSlipHolder(arguments[index])
			try runtime.flattenHashElements(argument, heldByArray: false, into: elements)
			index += 1
		}
		try runtime.hashFill(hash.ref, from: elements)
	}

	// The hash of a variable declared with a key type, and of
	// `Hash[Value, Key].new(…)`. The arguments: the type object of the
	// keys, the type object of the values, then what the hash is to hold,
	// taken the way `hash-literal` takes its own. The hash is of the type
	// named after both types; the type of the values is not checked.
	static func objectHashVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 2 else {
			throw runtime.fail(.invalidOperand, "\(Runtime.objectHashVariableRoutineName) needs the types of keys and values")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let keyType = runtime.heap.decont(arguments[0])
		let valueType = runtime.heap.decont(arguments[1])
		let hash = runtime.heap.keep(runtime.makeObjectHash(keyType: keyType, valueType: valueType))
		try fill(&runtime, hash, arguments, from: 2)
		return hash
	}
}
