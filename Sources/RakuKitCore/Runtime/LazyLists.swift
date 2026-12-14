// Lists and arrays whose elements are not all computed yet.
//
// A positional object can have a part that is still to come: its field
// `ListLayout.pending` then holds the iterator object a `for` loop walks
// produced values through (`ForIteratorLayout`), standing at the first
// value the list has not taken yet. The elements the list has are ordinary
// elements: the count, the storage and every reader of them stay what they
// are, and the inline path of the subscript instruction never asks. Only a
// reader that wants an element past the count, or all of them, has to: an
// index past the count takes values from the iterator up to that index
// (`reifyList`), and the end of the values makes the list an ordinary one.
//
// Such a list is made only of a source that says it is lazy: a `Seq` marked
// so (`SeqFlags.lazy`, `Runtime.endlessSeqFlag`), a range without an end,
// or another such list. So the pending part may have no end, and a reader
// that needs every element refuses (`X::Cannot::Lazy`) instead of asking
// for them; a source that does not say it is lazy is read to its end where
// the list is made, as before.
//
// Native code that reads `heap.listCount` sees the elements computed so
// far. A function that needs more asks first:
//
// ```swift
// // All the elements, or a refusal:
// try runtime.refuseLazy(invocant, ".elems")
// // The first `count` elements, as far as there are that many:
// _ = try runtime.reifyList(invocant, toCount: count)
// ```

extension Runtime {
	// MARK: Telling

	/// Tells whether a value is a positional object with a part that is
	/// not computed yet. A container reference is not (read its content
	/// first), and neither is a type object.
	public func isLazyList(_ value: Value) -> Bool {
		heap.isList(value) && heap.field(value.ref, ListLayout.pending).isObject
	}

	/// Tells whether a value, outside of a container, gives its values on
	/// demand and says so: a `Seq` that is marked lazy or endless, a range
	/// without an end, a positional object with a part not computed yet.
	/// Assigned to an array, or made a list of, such a value is not read
	/// to its end.
	public func isLazySource(_ value: Value) -> Bool {
		if isSeq(value) {
			return heap.aux(of: value.ref) & (SeqFlags.lazy | Runtime.endlessSeqFlag) != 0
		}
		if isRange(value) {
			return isInfiniteRange(value.ref)
		}
		return isLazyList(value)
	}

	// MARK: Making

	// The iterator object over a `Seq`, a `Range` or a positional object
	// with a pending part, standing at its first value. The source lies in
	// rooted memory; the result is not rooted.
	mutating func makeValueIterator(over source: Value) throws(Raise) -> Value {
		if isRange(source) && !isIntegerRange(source.ref) {
			return try walkedRangeForSource(source)
		}
		let iterator = heap.allocate(type: .forIterator, fieldCount: ForIteratorLayout.fieldCount)
		heap.setField(iterator, ForIteratorLayout.source, source)
		let first = isRange(source) ? rangeFirst(source.ref) : 0
		heap.setField(iterator, ForIteratorLayout.next, .int(first))
		return .object(iterator)
	}

	// Makes a positional object one without elements whose values are
	// those of `source`, taken when they are asked for. Both lie in rooted
	// memory; `source` is one `isLazySource` accepts.
	mutating func setPending(_ list: ObjRef, from source: Value) throws(Raise) {
		let iterator = try makeValueIterator(over: source)
		guard iterator.isObject, heap.typeID(of: iterator) == .forIterator else {
			// A range that turned out to have an end was listed instead.
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let whole = heap.keep(iterator)
			heap.setField(list, ListLayout.pending, .absent)
			if heap.isArray(.object(list)) {
				try arrayStore(list, from: whole)
			}
			return
		}
		// The iterator is reachable from the list before anything else
		// allocates.
		heap.setField(list, ListLayout.pending, iterator)
		heap.setField(list, ListLayout.storage, .absent)
		heap.setField(list, ListLayout.count, .int(0))
	}

	/// Makes a `List` or an `Array` of the values of a lazy source, none
	/// of which is asked for here.
	///
	/// - Parameters:
	///   - type: `List`, `Array` or a type derived from one of them.
	///   - source: A value ``isLazySource(_:)`` accepts; it does not have
	///     to be rooted. Any other value gives an object without elements.
	/// - Returns: The object; not rooted.
	/// - Throws: ``Raise`` for what the first value of a range throws.
	public mutating func makeLazyList(type: TypeID = .list, from source: Value) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let values = heap.keep(heap.decont(source))
		let list = heap.keep(makeEmptyList(type: type))
		if isLazySource(values) {
			try setPending(list.ref, from: values)
		}
		return list
	}

	// MARK: Reading

	/// Computes elements of a positional object with a pending part until
	/// it has `needed` of them or its values have ended; the end makes it
	/// an ordinary object. An array gets a container of its own for each
	/// value, made with the descriptor of its elements.
	///
	/// - Parameters:
	///   - list: A positional object, in rooted memory; one without a
	///     pending part is left as it is.
	///   - needed: The number of elements asked for.
	/// - Returns: Whether the object has at least `needed` elements now.
	/// - Throws: ``Raise`` for what the producer of a value throws, or a
	///   value that fails the type constraint of the array's elements.
	@inline(never)
	public mutating func reifyList(_ list: Value, toCount needed: Int) throws(Raise) -> Bool {
		let isArray = heap.isArray(list)
		// The variable the list was read from may be given another value
		// by the code that produces one.
		let outer = heap.openScope()
		defer { heap.closeScope(outer) }
		heap.protect(list)
		while heap.listCount(list.ref) < needed {
			let pending = heap.field(list.ref, ListLayout.pending)
			guard pending.isObject else {
				return false
			}
			// One scope a value: the number of values has no bound.
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			// Code that produces a value may ask this list for one too,
			// and end its pending part: the iterator is held here.
			let iterator = heap.keep(pending)
			let fromList = heap.isList(heap.field(iterator.ref, ForIteratorLayout.source))
			let produced = try forIteratorNext(iterator)
			if produced.isAbsent {
				if heap.field(list.ref, ListLayout.pending) == iterator {
					heap.setField(list.ref, ListLayout.pending, .absent)
				}
				return heap.listCount(list.ref) >= needed
			}
			let value = heap.keep(produced)
			if isArray {
				let container = heap.keep(makeScalar(descriptor: elementDescriptor(list.ref)))
				try assign(value, to: container)
				listPush(list, container)
			} else {
				// An element of another list comes without the container
				// that list holds it in.
				listPush(list, fromList ? heap.decont(value) : value)
			}
		}
		return true
	}

	/// The failure of asking a lazy list for all its elements; `action`
	/// names what was asked (`.elems`, `push to`), `what` the kind of
	/// object the elements were to go onto, when there is one.
	public mutating func lazyListRefused(_ action: String, onto what: String = "") -> Raise {
		cannotBeLazy(action, onto: what)
	}

	/// Refuses a positional object with a pending part: what native code
	/// that needs every element of its operand calls first. Any other
	/// value passes.
	///
	/// - Parameters:
	///   - value: The value, outside of a container.
	///   - action: What was asked, for the failure (`.elems`, `join`).
	///   - what: The kind of object the elements were to go onto, if any.
	/// - Throws: ``Raise`` of class `X::Cannot::Lazy`.
	public mutating func refuseLazy(_ value: Value, _ action: String, onto what: String = "") throws(Raise) {
		if isLazyList(value) {
			throw cannotBeLazy(action, onto: what)
		}
	}
}

enum CoreLazyLists {
	// `.is-lazy` of a positional object: whether a part of it is not
	// computed yet.
	static func isLazy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(runtime.isLazyList(runtime.heap.decont(arguments[0])))
	}

	// See `Runtime.sameKindHashRoutineName`.
	static func sameKindHash(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.sameKindHashRoutineName, &runtime)
		return runtime.makeHash(like: runtime.heap.decont(arguments[0]))
	}

	// See `Runtime.sameKindArrayRoutineName`.
	static func sameKindArray(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.sameKindArrayRoutineName, &runtime)
		return runtime.makeArray(like: runtime.heap.decont(arguments[0]))
	}

	// See `Runtime.declareRoleRoutineName`.
	static func declareRole(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.declareRoleRoutineName, &runtime)
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let wanted = runtime.heap.typeID(of: runtime.heap.decont(arguments[1]))
		guard type != .null, let role = runtime.builtinRoles[wanted.raw] else {
			throw runtime.fail(.invalidOperand, "\(Runtime.declareRoleRoutineName) needs a type and one of the built-in roles")
		}
		runtime.builtinRoleDoers.append((type: type, role: role))
		return runtime.nilValue
	}
}

extension Runtime {
	/// The name of the routine that makes an empty hash of the kind of
	/// another: one argument, an associative object. A hash that keeps its
	/// keys as objects gives one of the same type, with the same type of
	/// keys and the same descriptor of values; any other value gives a
	/// plain `Hash`. For code of the prelude that builds the result of an
	/// operation on a hash key by key.
	public static let sameKindHashRoutineName = "HASH-LIKE"

	/// The name of the routine that says of a type that it does one of
	/// the built-in roles that stand in as types (`Positional`,
	/// `Associative`, `Callable`, `Iterable`, `Numeric`, `Real`, `Stringy`): two
	/// arguments, the type object of a class or a role and the type
	/// object of the built-in role. Every type that is or does the first
	/// passes for the second from then on, in a binding, in the choice of
	/// a `multi` candidate and in a smartmatch. For code of the prelude,
	/// whose classes cannot compose those names.
	public static let declareRoleRoutineName = "DECLARE-BUILTIN-ROLE"

	/// An empty hash of the kind of `model`: for a hash that keeps its
	/// keys as objects one of the same type with the same type of keys
	/// and descriptor of values, for anything else a plain `Hash`.
	///
	/// - Parameter model: The value, outside of a container; it does not
	///   have to be rooted.
	/// - Returns: The hash; not rooted.
	public mutating func makeHash(like model: Value) -> Value {
		guard model.isObject, heap.isHash(model), !heap.header(of: model.ref).isTypeObject else {
			return makeHash()
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(model)
		let own = heap.field(model.ref, HashLayout.descriptor)
		let descriptor = own.isObject ? own.ref : ObjRef.null
		guard isObjectHash(model.ref) else {
			return makeHash(descriptor: descriptor)
		}
		return makeObjectHash(
			keyType: heap.field(model.ref, HashLayout.keyType),
			descriptor: descriptor,
			type: heap.typeID(of: model)
		)
	}

	/// The name of the routine that makes an empty array of the kind of
	/// another: one argument, a positional object. An array gives one of
	/// the same type with the same descriptor of elements (their type
	/// constraint and default); any other value gives a plain `Array`. For
	/// code of the prelude that builds the result of an operation on an
	/// array element by element.
	public static let sameKindArrayRoutineName = "ARRAY-LIKE"

	/// An empty array of the kind of `model`: for an array one of the same
	/// type with the same descriptor of elements, for anything else a
	/// plain `Array`.
	///
	/// - Parameter model: The value, outside of a container; it does not
	///   have to be rooted.
	/// - Returns: The array; not rooted.
	public mutating func makeArray(like model: Value) -> Value {
		guard model.isObject, heap.isArray(model), !heap.header(of: model.ref).isTypeObject else {
			return makeArray()
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(model)
		let array = heap.keep(makeEmptyList(type: heap.typeID(of: model)))
		let descriptor = heap.field(model.ref, ListLayout.descriptor)
		if descriptor.isObject {
			heap.setField(array.ref, ListLayout.descriptor, descriptor)
		}
		return array
	}

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreLazyLists() {
		addMethod("is-lazy", to: .list, CoreLazyLists.isLazy)
		registerRoutine(Runtime.sameKindHashRoutineName, CoreLazyLists.sameKindHash)
		registerRoutine(Runtime.declareRoleRoutineName, CoreLazyLists.declareRole)
		registerRoutine(Runtime.junctionTurnsRoutineName, CoreAutothreading.junctionTurns)
	}

	/// Installs `ARRAY-LIKE`. Called once, when the runtime is created,
	/// behind every other native function, so that the numbers of those
	/// stay as they are.
	mutating func installCoreSameKindArray() {
		registerRoutine(Runtime.sameKindArrayRoutineName, CoreLazyLists.sameKindArray)
	}
}
