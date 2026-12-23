// Binding to a subscript whose index may be more than one index:
// `@a[1..2] := …`, `%h<a b> := …`, `@a[*-1] := …`, `@a[] := …`.
//
// What decides is the index as it is when the binding runs. Code, `*` and
// `**` stand for elements that are known only from the target,
// and a binding does not ask: it fails with `X::Bind::Slice`. A subscript
// without an index fails with `X::Bind::ZenSlice`. An index that can be
// walked and stands outside of a container (a list, a range, a sequence)
// binds element by element: the indices take the values of the right side
// in order, and `Nil` once the values have run out. A list among the
// indices takes the next values like any index and shows only in the shape
// of the result. An array takes the values themselves, so its elements do
// not follow the variables they came from; a hash takes what the right
// side holds, containers included. Any other index is one element, bound by
// the routines of `Variables.swift`.
//
// Which elements a list of indices stands for is settled before the first
// one is bound, by the rules of reading a slice: a range without an end
// stops at the last element, a lazy list nested in the indices stops at the
// first element that is missing. Only a lazy list that is the whole index
// and has an end is walked while the elements are bound, so that it makes
// the array longer by every index past its end.
//
// The two classes are defined when one of them is first thrown, unless
// the program or the prelude has declared them: `X::Bind::ZenSlice` below
// `X::Bind::Slice`, which is not an `X::Bind`.

extension ExceptionName {
	/// `X::Bind::Slice`.
	public static let bindSlice = ExceptionName("X::Bind::Slice")
	/// `X::Bind::ZenSlice`.
	public static let bindZenSlice = ExceptionName("X::Bind::ZenSlice")
}

enum CoreSliceBinding {
	// See `BindingIntrinsics.bindPositionSlice`.
	static func bindPositionSlice(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try bindSlice(&runtime, arguments, positional: true)
	}

	// See `BindingIntrinsics.bindKeySlice`.
	static func bindKeySlice(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try bindSlice(&runtime, arguments, positional: false)
	}

	// See `BindingIntrinsics.bindZenSlice`.
	static func bindZenSlice(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "bind-zen-slice", &runtime)
		throw runtime.bindSliceFailure(arguments[0], zen: true)
	}

	static func bindSlice(_ runtime: inout Runtime, _ arguments: Arguments, positional: Bool) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, positional ? "bind-position-slice" : "bind-key-slice", &runtime)
		let index = arguments[1]
		let content = runtime.heap.decont(index)
		if content.isObject {
			// Code, in a container or not, and the star.
			if runtime.heap.isInvocable(content) || runtime.heap.isDispatcher(content) || runtime.heap.typeID(of: content) == .whatever
				|| runtime.isHyperWhatever(content)
			{
				throw runtime.bindSliceFailure(arguments[0], zen: false)
			}
		}
		let walks = !index.isContainer && (runtime.heap.isList(content) || runtime.isRange(content) || runtime.isSeq(content))
		guard walks else {
			if positional {
				return try CoreVariables.bindPosition(&runtime, arguments)
			}
			return try CoreVariables.bindKey(&runtime, arguments)
		}

		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// The right side: a positional value outside of a container gives
		// its elements, a range or a sequence what it produces; anything
		// else is the one value there is. The values are asked for one by
		// one, as many as there are indices, so a right side without an
		// end is as good as any.
		let right = runtime.heap.decont(arguments[2])
		var walker = Value.absent
		if runtime.isSeq(right) || runtime.isRange(right) || (runtime.heap.isList(right) && !arguments[2].isContainer) {
			// The binding is the reader of a sequence.
			try runtime.claimSeq(right)
			walker = runtime.heap.keep(try runtime.makeValueIterator(over: right))
			if walker.isObject && runtime.heap.typeID(of: walker) != .forIterator {
				// A range that was listed instead: its list is walked.
				walker = runtime.heap.keep(try runtime.makeValueIterator(over: walker))
			}
		}
		// Three roots in a row: the arguments of the binding of one
		// element.
		let first = runtime.heap.protect(arguments[0])
		runtime.heap.protect(.absent)
		runtime.heap.protect(.absent)
		var state = BoundValues(
			walker: walker, single: arguments[2], row: runtime.heap.scopedRootPointer(first), positional: positional)
		if positional && !runtime.isRange(content) && runtime.isLazySource(content) && !runtime.comesWithoutEnd(content) {
			return try bindWalkedIndices(&runtime, content, &state)
		}
		// Every other index is settled before the first element is bound:
		// a range without an end stops at the last element there is, and
		// a lazy list among the indices at the first element that is
		// missing.
		let found = try runtime.subscriptKeys(of: index, in: arguments[0], positional: positional)
		let keys = runtime.heap.keep(found.keys)
		return try bindKeys(&runtime, keys, &state)
	}

	// What a binding to several elements hands out: the values of the
	// right side in order, and where the binding of one element takes its
	// arguments from. Everything it names lies in rooted memory.
	struct BoundValues {
		// The iterator over the values, or absent for a right side that
		// is one value.
		var walker: Value
		// The right side as it is, for the first index when it is the one
		// value.
		var single: Value
		// Three roots in a row: target, index, value.
		var row: UnsafeMutablePointer<Value>
		var positional: Bool
		var taken = 0
		var ended = false
	}

	// Binds the element under one index to the next value of the right
	// side, `Nil` once the values have run out. An array takes the value
	// itself, a hash what the right side holds. Returns the value, which
	// stays alive in the row of roots until the next element is bound.
	static func bindNext(_ runtime: inout Runtime, _ key: Value, _ state: inout BoundValues) throws(Raise) -> Value {
		var element = runtime.nilValue
		// The index is in the row before a value is asked for, which can
		// run code and collect.
		state.row[1] = key.isAbsent ? .object(runtime.core.anyObject) : key
		if state.walker.isObject {
			if !state.ended {
				let next = try runtime.forIteratorNext(state.walker)
				if next.isAbsent {
					state.ended = true
				} else {
					element = next
				}
			}
		} else if state.taken == 0 {
			element = state.single
		}
		state.taken += 1
		if state.positional {
			element = runtime.heap.decont(element)
		}
		state.row[2] = element
		let single = Arguments(base: state.row, count: 3)
		do {
			if state.positional {
				_ = try CoreVariables.bindPosition(&runtime, single)
			} else {
				_ = try CoreVariables.bindKey(&runtime, single)
			}
		} catch {
			// An index below zero is the failure of a binding to one
			// element; among several it is thrown.
			throw runtime.asThrown(error)
		}
		return runtime.heap.decont(state.row[2])
	}

	// Binds the elements under a list of keys as `Runtime.subscriptKeys`
	// gives it: a list among the keys is a slice in the slice, which takes
	// the next values like any other index and gives a list of its own in
	// the result. The keys lie in rooted memory; the result is not rooted.
	static func bindKeys(_ runtime: inout Runtime, _ keys: Value, _ state: inout BoundValues) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: runtime.heap.listCount(keys.ref)))
		var position = 0
		// The count is read again on every turn: binding an element can
		// run code of the program.
		while position < runtime.heap.listCount(keys.ref) {
			let key = runtime.heap.elementValue(keys.ref, Int64(position))
			position += 1
			if !key.isContainer && runtime.heap.isList(key) {
				runtime.listPush(result, try bindKeys(&runtime, key, &state))
			} else {
				runtime.listPush(result, try bindNext(&runtime, key, &state))
			}
		}
		return result
	}

	// Binds the elements under a lazy list of indices that has an end: the
	// indices are taken one by one and each is bound as it comes, so the
	// array grows by those that point past its end. A list among them is
	// settled against the array as it is by then. `indices` lies in rooted
	// memory; the result is not rooted.
	@inline(never)
	static func bindWalkedIndices(_ runtime: inout Runtime, _ indices: Value, _ state: inout BoundValues) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		// A sequence of indices is read where it is.
		try runtime.keepSeq(indices)
		let iterator = runtime.heap.keep(try runtime.makeValueIterator(over: indices))
		guard iterator.isObject, runtime.heap.typeID(of: iterator) == .forIterator else {
			return result
		}
		while true {
			// One scope an index: their number is not known.
			let turn = runtime.heap.openScope()
			defer { runtime.heap.closeScope(turn) }
			let next = try runtime.forIteratorNext(iterator)
			if next.isAbsent {
				return result
			}
			let key = runtime.heap.keep(next)
			let isCode = key.isObject && (runtime.heap.isInvocable(key) || runtime.heap.isDispatcher(key))
			guard !key.isContainer && (runtime.heap.isList(key) || runtime.isRange(key) || runtime.isSeq(key) || isCode) else {
				runtime.listPush(result, try bindNext(&runtime, key, &state))
				continue
			}
			let inner = runtime.heap.keep(runtime.makeEmptyList(type: .list))
			if try runtime.appendSubscriptKeys(key, in: state.row[0], positional: true, to: inner) {
				runtime.listPush(result, try bindKeys(&runtime, inner, &state))
			} else if runtime.heap.listCount(inner.ref) > 0 {
				let one = runtime.heap.elementValue(inner.ref, 0)
				runtime.listPush(result, try bindNext(&runtime, one, &state))
			}
		}
	}
}

extension Runtime {
	// The failure of a binding to a slice. `target` is what is
	// subscripted, as it is; the failure names its type.
	@inline(never)
	mutating func bindSliceFailure(_ target: Value, zen: Bool) -> Raise {
		let name = typeName(of: target)
		defineExceptionType(.bindSlice)
		if zen {
			defineExceptionType(.bindZenSlice, parent: .bindSlice)
			return raise(.bindZenSlice, "Cannot bind to \(name) zen slice", fields: [FaultField("type", .type(name))])
		}
		return raise(.bindSlice, "Cannot bind to \(name) slice", fields: [FaultField("type", .type(name))])
	}
}
