// Methods of the positional types `List`, `Array` and `Slip`, `.Seq`,
// `.cache` and `.rotate` of lists and sequences, `.elems` and `.item` of
// every value, and `flat`.

import RakuKitCore

enum ListMethods {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("elems", to: .any, anyElems)
		runtime.addMethod("flat", to: .any, anyFlat)
		runtime.addMethod("gist", to: .list, listGist)
		runtime.addMethod("Str", to: .list, listStr)
		runtime.addMethod("Bool", to: .list, listBool)
		runtime.addMethod("Numeric", to: .list, listNumeric)
		runtime.addMethod("Int", to: .list, listNumeric)
		runtime.addMethod("Seq", to: .list, listSeq)
		runtime.addMethod("cache", to: .list, listCache)
		runtime.addMethod("Seq", to: .seq, seqSeq)
		runtime.addMethod("cache", to: .seq, seqCache)
		runtime.addMethod("Seq", to: .range, rangeSeq)
		runtime.addMethod("Slip", to: .any, anySlip)
		runtime.addMethod("Array", to: .any, anyArray)
		runtime.addMethod("List", to: .any, anyList)
		runtime.addMethod("eager", to: .any, anyEager)
		runtime.addMethod("values", to: .any, anyValues)
		runtime.addMethod("AT-POS", to: .any, anyAtPos)
		for type in [TypeID.list, TypeID.seq, TypeID.range, TypeID.map] {
			runtime.addMethod("lazy", to: type, iterableLazy)
		}
		runtime.addMethod("is-lazy", to: .mu, muIsLazy)
		// Takes the place of the method of the core, which knows no `Seq`
		// marked by `.lazy`.
		runtime.addMethod("is-lazy", to: .seq, seqIsLazy)
		runtime.addMethod("sink", to: .mu, muSink)
		runtime.addMethod("take", to: .mu, muTake)
		runtime.addMethod("item", to: .mu, muItem)
		runtime.registerRoutine(Runtime.itemContextualizerRoutineName, itemContextualizer)
		runtime.registerRoutine("flat", flatRoutine)
	}

	// MARK: Items

	// `.item`: the invocant as one item, what `$(…)` makes of it. A value
	// that can be walked (a list, a slip, a hash, a `Seq`, a `Range`) is
	// put in a new read-only container, which keeps it one element of a
	// list it goes into; a slip in one still gives its elements there, as
	// the list decides. Any other value, a type object too, is its own
	// item. The method gets the invocant without its container, so the
	// container of `$x.item` is always a new one.
	static func muItem(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isIterable(invocant) else {
			return invocant
		}
		// The invocant stays in its argument register, so the allocation
		// cannot lose it; the container is filled before anything else is
		// allocated.
		let container = runtime.makeScalar(descriptor: runtime.core.itemDescriptor)
		runtime.heap.setField(container.ref, ScalarLayout.value, invocant)
		return container
	}

	// `$( … )`: a value that comes in a container is already one item, and
	// the container is what it gives, so that `$(@a[0]) = …` assigns to
	// the element; anything else is made an item as `.item` does.
	static func itemContextualizer(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "item contextualizer", &runtime)
		if arguments[0].isContainer {
			return arguments[0]
		}
		return try muItem(&runtime, arguments)
	}

	// MARK: Slips

	// `.Slip`: a `Slip` of what the invocant holds, which gives its values
	// to the list it is put into. A slip is its own answer; a positional
	// object gives its elements (an array its containers), a `Seq` or a
	// `Range` all it holds, a hash its pairs, a capture its positional
	// arguments; anything else, a type object too, is the one element.
	static func anySlip(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var content = runtime.heap.decont(arguments[0])
		if runtime.heap.isSlip(content) {
			return content
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if runtime.isCapture(content) {
			content = runtime.heap.field(content.ref, CaptureObjectLayout.positional)
		}
		if runtime.isSeq(content) || runtime.isRange(content) {
			content = try runtime.heap.keep(runtime.reify(content))
		} else if runtime.heap.isHash(content) {
			content = runtime.heap.keep(runtime.hashPairs(content.ref))
		}
		guard runtime.heap.isList(content) else {
			let slip = runtime.heap.keep(runtime.makeEmptyList(type: .slip, capacity: 1))
			runtime.listPush(slip, content)
			return slip
		}
		let count = runtime.heap.listCount(content.ref)
		let slip = runtime.heap.keep(runtime.makeEmptyList(type: .slip, capacity: count))
		var index = 0
		while index < count {
			// An element of an array that was never assigned is the
			// default of the array's elements.
			let slot = runtime.heap.listSlot(content.ref, Int64(index))
			runtime.listPush(slip, slot.isAbsent ? runtime.listValue(content.ref, index) : slot)
			index += 1
		}
		return slip
	}

	// MARK: Conversions

	// What `.list` of the invocant gives: the values the invocant stands
	// for as a positional object. A list is itself, a `Seq` or a `Range`
	// gives all its values, a hash its pairs, any other value is a list of
	// itself; a class may say otherwise with a method `list` of its own.
	// The result is not rooted.
	static func listOf(_ runtime: inout Runtime, _ invocant: Value) throws(Raise) -> Value {
		if runtime.heap.isList(invocant) && !Support.isTypeObject(runtime, invocant) {
			return invocant
		}
		return runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern("list"), on: invocant))
	}

	// `.Array`: a new array whose elements are new containers holding the
	// values of `.list` of the invocant.
	static func anyArray(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let source = runtime.heap.keep(try listOf(&runtime, invocant))
		let array = runtime.heap.keep(runtime.makeArray())
		guard runtime.heap.isList(source) && !Support.isTypeObject(runtime, source) else {
			try runtime.arrayPush(array, source)
			return array
		}
		if runtime.isLazyList(source) {
			// Elements still to come stay so in the array.
			return try runtime.makeLazyList(type: .array, from: source)
		}
		var index = 0
		while index < runtime.heap.listCount(source.ref) {
			try runtime.arrayPush(array, runtime.listValue(source.ref, index))
			index += 1
		}
		return array
	}

	// `.List`: a list is itself. A slip gives a list of the same elements,
	// an array a list of the values its containers hold, with `Nil` for an
	// element never assigned; anything else the list `.list` gives.
	static func anyList(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let source = runtime.heap.keep(try listOf(&runtime, invocant))
		guard runtime.heap.isList(source) && !Support.isTypeObject(runtime, source) else {
			let single = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: 1))
			runtime.listPush(single, source)
			return single
		}
		let isArray = runtime.heap.isArray(source)
		if !isArray && !runtime.heap.isSlip(source) {
			return source
		}
		if runtime.isLazyList(source) {
			// Elements still to come stay so in the list.
			return try runtime.makeLazyList(type: .list, from: source)
		}
		let count = runtime.heap.listCount(source.ref)
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
		var index = 0
		while index < count && index < runtime.heap.listCount(source.ref) {
			let slot = runtime.heap.listSlot(source.ref, Int64(index))
			if slot.isAbsent {
				runtime.listPush(list, runtime.nilValue)
			} else {
				runtime.listPush(list, isArray ? runtime.heap.decont(slot) : slot)
			}
			index += 1
		}
		return list
	}

	// `.eager`: the list `.list` gives, all of whose values exist. A `Seq`
	// and a `Range` have a method of their own.
	static func anyEager(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try listOf(&runtime, runtime.heap.decont(arguments[0]))
	}

	// `.values`: a positional object gives a sequence of its elements (an
	// array its containers), a pair a sequence of its value, a `Seq` is its
	// own values and none of its code runs here, a type object has none;
	// anything else gives what `.list` gives. A hash has a method of its
	// own.
	static func anyValues(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return runtime.makeEmptyList(type: .list)
		}
		if runtime.isSeq(invocant) {
			// A `List`, as `.list` gives; eager until lists can be lazy.
			return try listOf(&runtime, invocant)
		}
		if runtime.isLazyList(invocant) {
			return try lazySeq(&runtime, of: invocant)
		}
		if runtime.heap.isList(invocant) {
			return runtime.makeSeq(of: invocant)
		}
		if runtime.heap.isPair(invocant) {
			// The pair lies in the register of the argument.
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: 1))
			runtime.listPush(list, runtime.heap.pairValue(invocant.ref))
			return runtime.makeSeq(of: list)
		}
		return try listOf(&runtime, invocant)
	}

	// `.AT-POS(index)`: the element at the index, as `[index]` gives it:
	// the container of an array element, or of a `Seq` element handed over
	// with `take-rw`, which can be assigned to. The subscript does not ask
	// this method, so a class that has its own does not change `[ ]`.
	static func anyAtPos(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "AT-POS", &runtime)
		guard let index = runtime.findRoutine("postcircumfix:<[ ]>") else {
			throw runtime.raise(.internalError, "The routine postcircumfix:<[ ]> is missing")
		}
		return try runtime.callNative(index, [runtime.heap.decont(arguments[0]), arguments[1]])
	}

	// MARK: Laziness

	/// The bit of the header of a `Seq` that `.lazy` sets: the sequence
	/// says it is lazy, whatever its values are.
	static let lazySeqFlag: UInt16 = 1 << 0

	// `.lazy` of a value that can be walked: a `Seq` of the same values
	// that says it is lazy. A `Seq` is marked itself, so that none of its
	// code runs here; a range without an end is lazy already and is its
	// own answer. A list with elements still to come gives them as they are
	// asked for; the values of the others are all there when the `Seq` is
	// made.
	static func iterableLazy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "lazy", runtime.typeName(of: invocant), invocant)
		}
		if runtime.isLazyList(invocant) {
			return try lazySeq(&runtime, of: invocant)
		}
		if runtime.isSeq(invocant) {
			markLazy(&runtime, invocant)
			return invocant
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var values = invocant
		if runtime.isRange(invocant) {
			if runtime.isInfiniteRange(invocant.ref) {
				return invocant
			}
			values = runtime.heap.keep(try runtime.reify(invocant))
		} else if runtime.heap.isHash(invocant) {
			values = runtime.heap.keep(runtime.hashPairs(invocant.ref))
		}
		let seq = runtime.heap.keep(runtime.makeSeq(of: values))
		markLazy(&runtime, seq)
		return seq
	}

	static func markLazy(_ runtime: inout Runtime, _ seq: Value) {
		runtime.heap.setAux(of: seq.ref, to: runtime.heap.aux(of: seq.ref) | lazySeqFlag)
	}

	// `.is-lazy` of a value that is not a sequence: false.
	static func muIsLazy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(false)
	}

	// `.is-lazy` of a `Seq`: whether `.lazy` made or marked it.
	static func seqIsLazy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isSeq(invocant) else {
			return .bool(false)
		}
		return .bool(runtime.heap.aux(of: invocant.ref) & lazySeqFlag != 0)
	}

	// `.sink`: what is done with a value nobody reads. For most values that
	// is nothing; a type with something to do has a method of its own.
	static func muSink(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.nilValue
	}

	// `.take`: the invocant handed over as `take` would, to the `gather`
	// that runs the code.
	static func muTake(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let take = runtime.findRoutine("take") else {
			throw runtime.raise(.internalError, "The routine take is missing")
		}
		return try runtime.callNative(take, [runtime.heap.decont(arguments[0])])
	}

	// MARK: Sequences

	// `.Seq` of a list: a sequence of its elements.
	static func listSeq(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isList(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "Seq", "List", invocant)
		}
		if runtime.isLazyList(invocant) {
			return try lazySeq(&runtime, of: invocant)
		}
		return runtime.makeSeq(of: invocant)
	}

	// `.Seq` of a range: a sequence of its numbers.
	static func rangeSeq(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isRange(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "Seq", "Range", invocant)
		}
		if runtime.isLazySource(invocant) {
			// A range without an end gives its numbers as they are asked for.
			return try lazySeq(&runtime, of: invocant)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = try runtime.heap.keep(runtime.reify(invocant))
		return runtime.makeSeq(of: list)
	}

	// `.cache` of a list: the list itself, which keeps its elements.
	static func listCache(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.decont(arguments[0])
	}

	// `.Seq` of a sequence: the sequence itself.
	static func seqSeq(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.decont(arguments[0])
	}

	// `.cache` of a sequence: the list of its values, which the sequence
	// keeps, so it can be read again.
	static func seqCache(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isSeq(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "cache", "Seq", invocant)
		}
		return try runtime.reify(invocant)
	}

	/// Number of elements `.gist` shows before it ends the list with `...`.
	static let gistElementLimit = 100

	// MARK: Methods

	// `.elems`: the number of elements of a positional object; any other
	// value, a type object included, is a list of one.
	static func anyElems(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isList(invocant) else {
			return .int(1)
		}
		if runtime.isLazyList(invocant) {
			// Elements still to come have no number.
			throw runtime.asFailure(runtime.lazyListRefused(".elems"))
		}
		return .int(Int64(runtime.heap.listCount(invocant.ref)))
	}

	// `.gist`: the gists of the elements between parentheses (square
	// brackets for an array), separated by a space. A long list shows its
	// first elements and `...`.
	static func listGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isList(invocant) else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		let isArray = runtime.heap.isArray(invocant)
		if runtime.isLazyList(invocant) {
			// Elements still to come are not computed to be shown.
			return runtime.heap.makeStr(isArray ? "[...]" : "(...)")
		}
		var parts: [String] = []
		var index = 0
		// The count is read again on every turn: `.gist` of an element is
		// a method call, and it may change the array.
		while index < runtime.heap.listCount(invocant.ref) {
			if index == gistElementLimit {
				parts.append("...")
				break
			}
			let element = runtime.listValue(invocant.ref, index)
			parts.append(try TextForms.gist(&runtime, element))
			index += 1
		}
		let body = parts.joined(separator: " ")
		return runtime.heap.makeStr(isArray ? "[" + body + "]" : "(" + body + ")")
	}

	// `.Str`: the texts of the elements, separated by a space. A list inside
	// the list contributes its own `.Str`, so nesting disappears. A list
	// with elements still to come gives those it has and `...`.
	static func listStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isList(invocant) else {
			return try TextForms.undefinedStr(&runtime, invocant)
		}
		let endless = runtime.isLazyList(invocant)
		var parts: [String] = []
		var index = 0
		while index < runtime.heap.listCount(invocant.ref) {
			let element = runtime.listValue(invocant.ref, index)
			parts.append(try runtime.stringify(element))
			index += 1
		}
		if endless {
			parts.append("...")
		}
		return runtime.heap.makeStr(parts.joined(separator: " "))
	}

	// `.Bool`: true when there is an element. A list with elements still to
	// come computes one to know.
	static func listBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isList(invocant) else {
			return .bool(false)
		}
		if runtime.heap.listCount(invocant.ref) == 0 && runtime.isLazyList(invocant) {
			return .bool(try runtime.reifyList(invocant, toCount: 1))
		}
		return .bool(runtime.heap.listCount(invocant.ref) > 0)
	}

	// `.Numeric` and `.Int`: the number of elements. The type object counts
	// as 0, with the warning of an undefined value.
	static func listNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isList(invocant) else {
			try Support.warnUndefinedNumeric(&runtime, invocant)
			return .int(0)
		}
		try runtime.refuseLazy(invocant, ".elems")
		return .int(Int64(runtime.heap.listCount(invocant.ref)))
	}

	// `.flat`: the elements of a positional invocant, a `Seq` or a `Range`
	// with every list inside it taken apart, except those held in a
	// container; any other value is a list of itself. A source whose values
	// cannot all be asked for gives a `Seq` that takes them on demand.
	static func anyFlat(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if isOpenEnded(runtime, invocant) {
			return try lazySeq(&runtime, of: invocant)
		}
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var tail = Value.absent
		if runtime.heap.isList(invocant) {
			try flattenElements(&runtime, of: invocant, into: result, tail: &tail)
		} else if runtime.isSeq(invocant) || runtime.isRange(invocant) {
			try flattenSequence(&runtime, invocant, into: result, tail: &tail)
		} else {
			runtime.listPush(result, invocant)
		}
		return try flatResult(&runtime, result, tail: tail, of: invocant)
	}

	// MARK: Routines

	// `flat`: the arguments with every list among them taken apart, the
	// lists inside those too, except a list held in a container. A single
	// argument is taken apart even when it is in a container, as an
	// assignment to an array does.
	static func flatRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var tail = Value.absent
		if arguments.count == 1 {
			let only = runtime.heap.decont(arguments[0])
			if isOpenEnded(runtime, only) {
				return try lazySeq(&runtime, of: only)
			}
			if runtime.heap.isList(only) {
				try flattenElements(&runtime, of: only, into: result, tail: &tail)
			} else if runtime.isSeq(only) || runtime.isRange(only) {
				try flattenSequence(&runtime, only, into: result, tail: &tail)
			} else {
				runtime.listPush(result, arguments[0])
			}
			return try flatResult(&runtime, result, tail: tail, of: only)
		}
		var index = 0
		while index < arguments.count {
			try flatten(&runtime, arguments[index], into: result, tail: &tail)
			index += 1
		}
		return try flatResult(&runtime, result, tail: tail, of: .absent)
	}

	// MARK: Flattening

	// Whether a value outside of a container gives values that cannot all
	// be asked for now: a list with elements still to come, a range without
	// an end, a `Seq` whose producer is not known to end.
	static func isOpenEnded(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		if runtime.isRange(value) {
			return runtime.isInfiniteRange(value.ref)
		}
		return runtime.isLazyList(value) || runtime.isEndlessSeq(value)
	}

	// What `flat` gives for the values it has taken apart. When a source
	// without a known end was met (`tail`), the values before it come first
	// and its own values follow as they are asked for; such a `Seq` does not
	// say it is lazy, as its source list does not. A `Seq` marked lazy gives
	// a `Seq` marked so too.
	static func flatResult(_ runtime: inout Runtime, _ result: Value, tail: Value, of source: Value) throws(Raise) -> Value {
		if tail.isAbsent {
			if !source.isAbsent && runtime.isSeq(source) && runtime.isLazySource(source) {
				let seq = runtime.heap.keep(runtime.makeSeq(of: result))
				markLazy(&runtime, seq)
				return seq
			}
			return result
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(tail)
		// The values taken so far are the elements the list has; those of
		// the tail are its part still to come.
		let list = runtime.heap.keep(try runtime.makeLazyList(type: .list, from: tail))
		let count = runtime.heap.listCount(result.ref)
		var index = 0
		while index < count {
			runtime.listPush(list, runtime.heap.listSlot(result.ref, Int64(index)))
			index += 1
		}
		let seq = runtime.heap.keep(try lazySeq(&runtime, of: list))
		if runtime.isSeq(seq) {
			runtime.heap.setAux(of: seq.ref, to: runtime.heap.aux(of: seq.ref) & ~SeqFlags.lazy)
		}
		return seq
	}

	// Refuses a source without a known end that `flatten` met, where its
	// values cannot be given on demand: the failure of asking it for all of
	// them.
	static func refuseTail(_ runtime: inout Runtime, _ tail: Value) throws(Raise) {
		if tail.isAbsent {
			return
		}
		if runtime.heap.isList(tail) {
			try runtime.refuseLazy(tail, "flat")
		}
		throw runtime.lazyListRefused("list", onto: "List")
	}

	// Appends a slot to `result`, taking it apart when it is a positional
	// object, a `Seq` or a `Range` outside of a container. Both lists are
	// rooted by the caller, and so is everything they hold. A source
	// without a known end is refused.
	static func flatten(_ runtime: inout Runtime, _ slot: Value, into result: Value) throws(Raise) {
		var tail = Value.absent
		try flatten(&runtime, slot, into: result, tail: &tail)
		try refuseTail(&runtime, tail)
	}

	// See `flatten(_:_:into:)`. The first source without a known end is
	// not taken apart but kept in `tail`, where it stays reachable from what
	// the caller roots. Nothing behind a range without an end is reached;
	// anything behind another such source, which may end, is refused.
	static func flatten(_ runtime: inout Runtime, _ slot: Value, into result: Value, tail: inout Value) throws(Raise) {
		if !tail.isAbsent {
			if runtime.isRange(tail) {
				return
			}
			try refuseTail(&runtime, tail)
		}
		if slot.isContainer {
			runtime.listPush(result, slot)
		} else if isOpenEnded(runtime, slot) {
			tail = slot
		} else if runtime.heap.isList(slot) {
			try flattenElements(&runtime, of: slot, into: result, tail: &tail)
		} else if runtime.isSeq(slot) || runtime.isRange(slot) {
			try flattenSequence(&runtime, slot, into: result, tail: &tail)
		} else {
			runtime.listPush(result, slot)
		}
	}

	// Appends everything a `Seq` or a `Range` holds, each value flattened.
	// The list of a range is new, so it is rooted here; its values are
	// numbers, so a `tail` never lies in it.
	static func flattenSequence(_ runtime: inout Runtime, _ sequence: Value, into result: Value, tail: inout Value) throws(Raise) {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = try runtime.heap.keep(runtime.reify(sequence))
		try flattenElements(&runtime, of: list, into: result, tail: &tail)
	}

	// Appends the elements of a positional object, each one flattened. An
	// element of an array that was never assigned is the default of the
	// array's elements. A list with elements still to come is refused,
	// unless only those it has are asked for (`computedOnly`).
	static func flattenElements(_ runtime: inout Runtime, of list: Value, into result: Value, computedOnly: Bool = false) throws(Raise) {
		var tail = Value.absent
		try flattenElements(&runtime, of: list, into: result, computedOnly: computedOnly, tail: &tail)
		try refuseTail(&runtime, tail)
	}

	// See `flattenElements(_:of:into:computedOnly:)` and
	// `flatten(_:_:into:tail:)`.
	static func flattenElements(_ runtime: inout Runtime, of list: Value, into result: Value, computedOnly: Bool = false, tail: inout Value) throws(Raise) {
		if !computedOnly {
			try runtime.refuseLazy(list, "flat")
		}
		var index = 0
		while index < runtime.heap.listCount(list.ref) {
			if !tail.isAbsent && runtime.isRange(tail) {
				// Nothing behind a range without an end is reached.
				return
			}
			let slot = runtime.heap.listSlot(list.ref, Int64(index))
			if slot.isAbsent {
				try refuseTail(&runtime, tail)
				let element = runtime.listValue(list.ref, index)
				runtime.listPush(result, element)
			} else {
				try flatten(&runtime, slot, into: result, tail: &tail)
			}
			index += 1
		}
	}

	// MARK: Lazy lists

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installLazyForms(into runtime: inout Runtime) {
		runtime.registerRoutine(lazyValueRoutineName, lazyValue)
		runtime.addMethod("end", to: .any, anyEnd)
		runtime.registerRoutine("end", anyEnd)
		runtime.declareSignature(of: "end", RoutineSignature("($, *%)", required: 1, most: 1))
	}

	// The name of the routine that gives its argument back: the code with
	// which `.map` walks a list that has elements still to come. A name no
	// program can write.
	static let lazyValueRoutineName = "lazy list value"

	// See `lazyValueRoutineName`.
	static func lazyValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "lazy list value", &runtime)
		return runtime.heap.decont(arguments[0])
	}

	// A `Seq` of the values of a source that gives them on demand (a list
	// with elements still to come, a range without an end), taken from it
	// as they are asked for. It says it is lazy, and asking it for all its
	// values fails instead of producing them without end. The walk is that
	// of `.map` of the prelude, which runs as code of the language and so
	// can stop between two values; nested lists are not taken apart. The
	// source lies in rooted memory; the result is not rooted.
	static func lazySeq(_ runtime: inout Runtime, of source: Value) throws(Raise) -> Value {
		guard let code = runtime.routineValue(named: lazyValueRoutineName) else {
			throw runtime.raise(.internalError, "The routine \(lazyValueRoutineName) is missing")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(code)
		let seq = runtime.heap.keep(runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern("map"), on: source, [code])))
		if runtime.isSeq(seq) {
			runtime.heap.setAux(of: seq.ref, to: runtime.heap.aux(of: seq.ref) | SeqFlags.lazy | Runtime.endlessSeqFlag)
		}
		return seq
	}

	// `.end` and `end(…)`: the index of the last element, one less than
	// `.elems`. A list with elements still to come has none.
	static func anyEnd(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "end", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.isSeq(invocant) && runtime.isLazySource(invocant) {
			throw runtime.lazyListRefused(".end")
		}
		try runtime.refuseLazy(invocant, ".elems")
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let count = runtime.heap.keep(runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern("elems"), on: invocant)))
		if runtime.isFailure(count) {
			throw runtime.raise(failure: count)
		}
		let number = runtime.heap.keep(try runtime.numify(count))
		if number.isInt {
			return .int(number.intValue - 1)
		}
		guard let subtract = runtime.findRoutine("infix:<->") else {
			throw runtime.raise(.internalError, "The routine infix:<-> is missing")
		}
		return try runtime.callNative(subtract, [number, .int(1)])
	}

	// MARK: Rotation

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installRotate(into runtime: inout Runtime) {
		runtime.addMethod("rotate", to: .list, rotate)
		runtime.addMethod("rotate", to: .seq, rotate)
	}

	// `.rotate(n = 1)`: a `Seq` of the elements from the one at `n` on,
	// then those in front of it; a negative `n` counts from the end. The
	// amount is truncated to an integer, a string read as a number. An
	// array gives the containers of its elements. A list without an end
	// cannot be rotated.
	static func rotate(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "rotate", runtime.typeName(of: invocant), invocant)
		}
		if arguments.count > 2 {
			throw runtime.fail(.wrongArgumentCount, "rotate takes 0 or 1 arguments, but got \(arguments.count - 1)")
		}
		var amount: Int64 = 1
		if arguments.count == 2 {
			let number = try NumberConversions.truncatedInteger(&runtime, try runtime.numify(arguments[1]))
			let whole = runtime.heap.plainInt(number)
			guard whole.isInt else {
				throw runtime.raise(.adHoc, "Cannot unbox a bigint this wide into a native integer")
			}
			amount = whole.intValue
		}
		if try TypeAndEquivalence.isLazyValue(&runtime, invocant) {
			throw runtime.raise(
				ExceptionName("X::Cannot::Lazy"),
				"Cannot rotate a lazy list onto a List",
				fields: [FaultField("action", .string("rotate")), FaultField("what", .string("List"))]
			)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var list = invocant
		if runtime.isSeq(invocant) {
			list = runtime.heap.keep(try runtime.reify(invocant))
		}
		let count = Int64(runtime.heap.listCount(list.ref))
		var rotated: [Value] = []
		if count > 0 {
			let start = (amount % count + count) % count
			var step: Int64 = 0
			while step < count {
				let index = (start + step) % count
				let slot = runtime.heap.listSlot(list.ref, index)
				rotated.append(slot.isAbsent ? runtime.listValue(list.ref, Int(index)) : slot)
				step += 1
			}
		}
		let result = runtime.heap.keep(runtime.makeList(rotated))
		return runtime.makeSeq(of: result)
	}
}
