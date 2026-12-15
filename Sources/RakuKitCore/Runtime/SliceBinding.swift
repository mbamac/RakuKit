// Binding to a subscript whose index may be more than one index:
// `@a[1..2] := …`, `%h<a b> := …`, `@a[*-1] := …`, `@a[] := …`.
//
// What decides is the index as it is when the binding runs. Code and the
// star stand for elements that are known only from the target, and a
// binding does not ask: it fails with `X::Bind::Slice`. A subscript without
// an index fails with `X::Bind::ZenSlice`. An index that can be walked and
// stands outside of a container (a list, a range, a sequence) binds
// element by element: index `i` gets value `i` of the right side, and `Nil`
// once the values have run out. An array takes the values themselves, so
// its elements do not follow the variables they came from; a hash takes
// what the right side holds, containers included. Any other index is one
// element, bound by the routines of `Variables.swift`.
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
			if runtime.heap.isInvocable(content) || runtime.heap.isDispatcher(content) || runtime.heap.typeID(of: content) == .whatever {
				throw runtime.bindSliceFailure(arguments[0], zen: false)
			}
			if runtime.isHyperWhatever(content) {
				// Stands for no element at all.
				return arguments[2]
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
		var indices = content
		if !runtime.heap.isList(content) || runtime.isLazyList(content) {
			indices = runtime.heap.keep(try runtime.reify(content))
		}
		// The right side: a positional value outside of a container gives
		// its elements, a range or a sequence what it produces; anything
		// else is the one value there is.
		let right = runtime.heap.decont(arguments[2])
		var values = Value.absent
		if runtime.isSeq(right) || runtime.isRange(right) || (runtime.isLazyList(right) && !arguments[2].isContainer) {
			values = runtime.heap.keep(try runtime.reify(right))
		} else if runtime.heap.isList(right) && !arguments[2].isContainer {
			values = right
		}
		let count = runtime.heap.listCount(indices.ref)
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
		// Three roots in a row: the arguments of the binding of one
		// element.
		let first = runtime.heap.protect(arguments[0])
		runtime.heap.protect(.absent)
		runtime.heap.protect(.absent)
		let row = runtime.heap.scopedRootPointer(first)
		var position = 0
		// The counts are read again on every turn: binding an element can
		// run code of the program.
		while position < runtime.heap.listCount(indices.ref) {
			let key = runtime.heap.listSlot(indices.ref, Int64(position))
			var element = runtime.nilValue
			if values.isObject {
				if position < runtime.heap.listCount(values.ref) {
					let slot = runtime.heap.listSlot(values.ref, Int64(position))
					element = slot.isAbsent ? .object(runtime.core.anyObject) : slot
				}
			} else if position == 0 {
				element = arguments[2]
			}
			if positional {
				element = runtime.heap.decont(element)
			}
			row[1] = key.isAbsent ? .object(runtime.core.anyObject) : key
			row[2] = element
			let single = Arguments(base: row, count: 3)
			if positional {
				_ = try CoreVariables.bindPosition(&runtime, single)
			} else {
				_ = try CoreVariables.bindKey(&runtime, single)
			}
			runtime.listPush(result, runtime.heap.decont(row[2]))
			position += 1
		}
		return result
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
