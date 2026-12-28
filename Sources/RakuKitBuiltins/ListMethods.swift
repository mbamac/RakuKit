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
		runtime.addMethod("AT-POS", to: .any, SubscriptMethods.anyAtPos)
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

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	//
	// `List` declares `elems` beside `Any`, so that a call of every method
	// of the name (`(1, 2).*elems`) finds both. The function is the same
	// one, which asks what it is given, so the usual call answers as
	// before, for an array and a class derived from a list as well.
	static func installCount(into runtime: inout Runtime) {
		runtime.addMethod("elems", to: .list, anyElems)
	}

	// MARK: Items

	// `.item`: the invocant as one item, what `$(…)` makes of it: put in a
	// new read-only container, which keeps a value that can be walked (a
	// list, a hash, a `Seq`, a `Range`) one element of a list it goes
	// into; a slip in one still gives its elements there, as the list
	// decides. Any other value, a type object too, is in such a container
	// as well, so that `.VAR` of it is a `Scalar`. The method gets the
	// invocant without its container, so the container of `$x.item` is
	// always a new one.
	static func muItem(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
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
		if runtime.reach(of: content) != .whole && (runtime.heap.isList(content) || runtime.isSeq(content)) {
			// Values still to come stay so in the slip, which a list it goes
			// into takes as they are asked for.
			return try runtime.makeLazyList(type: .slip, from: content)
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
			let slot = runtime.heap.elementValue(content.ref, Int64(index))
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
		// The leaves of an array with a shape keep the type of its elements.
		var descriptor = ObjRef.null
		if runtime.heap.isShaped(source) && !runtime.heap.isPacked(source) {
			let own = runtime.heap.field(source.ref, ListLayout.descriptor)
			if own.isObject {
				descriptor = own.ref
			}
		}
		let array = runtime.heap.keep(runtime.makeArray(descriptor: descriptor))
		guard runtime.heap.isList(source) && !Support.isTypeObject(runtime, source) else {
			try runtime.arrayPush(array, source)
			return array
		}
		if runtime.reach(of: source) >= .lazy {
			// Elements still to come stay so in the array.
			return try runtime.makeLazyList(type: .array, from: source)
		}
		// Those of a source nobody called lazy are computed now.
		try runtime.refuseLazy(source, "Array")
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
		if Support.isDerivedObject(runtime, invocant), runtime.isRange(invocant), let own = try Support.ownValues(&runtime, invocant) {
			// A class derived from `Range` says itself what it holds.
			return own
		}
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
			let slot = runtime.heap.elementValue(source.ref, Int64(index))
			if slot.isAbsent {
				// A leaf nothing was stored into reads as the default.
				runtime.listPush(list, runtime.heap.isShaped(source) ? runtime.listValue(source.ref, index) : runtime.nilValue)
			} else {
				runtime.listPush(list, isArray ? runtime.heap.decont(slot) : slot)
			}
			index += 1
		}
		return list
	}

	// `.eager`: the list `.list` gives, all of whose values are computed
	// here, those of a lazy list too; values known to have no end refuse.
	// A `Seq` and a `Range` have a method of their own.
	static func anyEager(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(try listOf(&runtime, runtime.heap.decont(arguments[0])))
		try runtime.forceWhole(list, ".eager")
		return list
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
			// The list `.list` gives, none of whose values is produced
			// here: the reader of the sequence.
			return try runtime.consumingList(of: invocant)
		}
		if runtime.isLazyList(invocant) {
			return try runtime.makeSeq(over: invocant)
		}
		if runtime.heap.isPacked(invocant) {
			return packedElements(&runtime, invocant)
		}
		if runtime.heap.isList(invocant) {
			return runtime.makeSeq(of: try withoutHoles(&runtime, invocant))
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

	// `.values` of a native array: a `List` of containers that stand for its
	// elements, so that they can be assigned to. The array lies in rooted
	// memory; the result is not rooted.
	static func packedElements(_ runtime: inout Runtime, _ array: Value) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let count = runtime.heap.listCount(array.ref)
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
		var index = 0
		while index < count {
			// Into the list at once: there is room, so nothing is made
			// between the two.
			runtime.listPush(result, runtime.elementSlot(array.ref, index))
			index += 1
		}
		return result
	}

	// A positional object whose elements are all there, for a sequence to
	// be made of: the object itself, or for an array with elements never
	// assigned a list with the container the subscript gives in the place
	// of each, which reads as the default and makes the element when it is
	// assigned to. An empty slot in a sequence would be taken for its end.
	// The object lies in rooted memory; the result is not rooted.
	static func withoutHoles(_ runtime: inout Runtime, _ list: Value) throws(Raise) -> Value {
		guard runtime.heap.isArray(list) else {
			return list
		}
		if runtime.heap.isPacked(list) {
			// No holes, but a sequence holds values: they are copied out.
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let count = runtime.heap.listCount(list.ref)
			let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
			var index = 0
			while index < count {
				runtime.listPush(result, runtime.heap.elementValue(list.ref, Int64(index)))
				index += 1
			}
			return result
		}
		if runtime.heap.isShaped(list) {
			// The leaves have no index of one number to be subscripted by.
			return runtime.leafSlots(of: list.ref)
		}
		let count = runtime.heap.listCount(list.ref)
		var index = 0
		while index < count && !runtime.heap.listSlot(list.ref, Int64(index)).isAbsent {
			index += 1
		}
		if index == count {
			return list
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
		index = 0
		while index < count {
			let slot = runtime.heap.listSlot(list.ref, Int64(index))
			runtime.listPush(
				result, slot.isAbsent ? try runtime.elements(of: list, at: .int(Int64(index)), positional: true) : slot)
			index += 1
		}
		return result
	}

	// MARK: Laziness

	// `.lazy` of a value that can be walked: a new `Seq` of the same values
	// that says it is lazy. Nothing of the invocant runs here; its values
	// are taken from it as the `Seq` is asked for them.
	static func iterableLazy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "lazy", runtime.typeName(of: invocant), invocant)
		}
		// A `Seq` stays free for other readers until the new one is read.
		return try runtime.makeSeq(over: invocant, lazy: true, claimingLate: true)
	}

	// `.is-lazy` of a value that is not a sequence: false.
	static func muIsLazy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(false)
	}

	// `.is-lazy` of a `Seq`: whether its values come from a source that
	// said it is lazy, or `.lazy` made it.
	static func seqIsLazy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isSeq(invocant) else {
			return .bool(false)
		}
		// A sequence another reader has taken has no answer.
		if runtime.isConsumedSeq(invocant) {
			throw runtime.seqConsumed()
		}
		return .bool(runtime.reach(of: invocant) >= .lazy)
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
			// Elements still to come are taken as the sequence is asked for
			// them.
			return try runtime.makeSeq(over: invocant)
		}
		// All the elements are there: the iterator can tell how many.
		let seq = runtime.makeSeq(of: try withoutHoles(&runtime, invocant))
		runtime.foretellCount(of: seq)
		return seq
	}

	// `.Seq` of a range: a sequence of its numbers.
	static func rangeSeq(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isRange(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "Seq", "Range", invocant)
		}
		if runtime.isLazySource(invocant) {
			// A range without an end gives its numbers as they are asked for.
			return try runtime.makeSeq(over: invocant)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = try runtime.heap.keep(runtime.reify(invocant))
		let seq = runtime.makeSeq(of: list)
		// A range of integers or of strings tells how many values it has;
		// one of other numbers does not.
		let min = runtime.rangeLowerEnd(invocant.ref)
		let max = runtime.rangeUpperEnd(invocant.ref)
		if RangeMethods.hasIntegerEnds(runtime, invocant) || (runtime.heap.isStr(min) && runtime.heap.isStr(max)) {
			runtime.foretellCount(of: seq)
		}
		return seq
	}

	// `.cache` of a list: the list itself, which keeps its elements.
	static func listCache(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.decont(arguments[0])
	}

	// `.Seq` of a sequence: the sequence itself.
	static func seqSeq(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.decont(arguments[0])
	}

	// `.cache` of a sequence: the list of its values, the same every time,
	// which the sequence keeps, so it can be read again. None of the values
	// is produced here.
	static func seqCache(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isSeq(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "cache", "Seq", invocant)
		}
		return try runtime.cachedList(of: invocant)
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
		// Only a list with a part still to come is asked about it: the
		// questions cost a copy of the runtime each.
		if runtime.heap.field(invocant.ref, ListLayout.pending).isObject {
			if runtime.reach(of: invocant) >= .lazy {
				// Lazy elements still to come have no number.
				throw runtime.asFailure(runtime.lazyListRefused(".elems"))
			}
			// Those of a list nobody called lazy are computed to be counted.
			try runtime.refuseLazy(invocant, ".elems")
		}
		if runtime.heap.isShaped(invocant) {
			// The size of the first dimension.
			return .int(Int64(runtime.elementCount(of: invocant.ref)))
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
		if runtime.reach(of: invocant) >= .lazy {
			if runtime.isInsideLazyPart(invocant) {
				// Lazy elements still to come are not computed to be shown.
				return runtime.heap.makeStr(isArray ? "[...]" : "(...)")
			}
			// A list whose lazy `Slip` nothing has entered yet is read like
			// any other, as far as the text shows; the list may stay
			// unfinished.
			_ = try runtime.firstElements(of: invocant, gistElementLimit + 1)
		} else {
			// Those of a list nobody called lazy are computed.
			try runtime.refuseLazy(invocant, "gist")
		}
		let text = try SelfReferenceForms.write(&runtime, invocant, .gist) { (runtime: inout Runtime) throws(Raise) -> String in
			if runtime.heap.isShaped(invocant) {
				return try ShapedForms.gist(&runtime, invocant)
			}
			var parts: [String] = []
			var index = 0
			// The count is read again on every turn: `.gist` of an element is
			// a method call, and it may change the array. Only the computed
			// elements are read.
			while index < runtime.heap.reifiedCount(invocant.ref) {
				if index == gistElementLimit {
					parts.append("...")
					break
				}
				let element = runtime.listValue(invocant.ref, index)
				parts.append(try TextForms.gist(&runtime, element))
				index += 1
			}
			let body = parts.joined(separator: " ")
			return isArray ? "[" + body + "]" : "(" + body + ")"
		}
		return runtime.heap.makeStr(text)
	}

	// `.Str`: the texts of the elements, separated by a space. A list inside
	// the list contributes its own `.Str`, so nesting disappears. A list
	// with lazy elements still to come gives those it has and `...`; one
	// nobody called lazy computes them all.
	static func listStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isList(invocant) else {
			return try TextForms.undefinedStr(&runtime, invocant)
		}
		if runtime.reach(of: invocant) == .unreified {
			try runtime.refuseLazy(invocant, "Str")
		}
		let endless = runtime.isLazyList(invocant)
		let text = try SelfReferenceForms.write(&runtime, invocant, .str) { (runtime: inout Runtime) throws(Raise) -> String in
			var parts: [String] = []
			var index = 0
			// prefix: a lazy list shows the elements computed so far.
			while index < runtime.heap.reifiedCount(invocant.ref) {
				let element = runtime.listValue(invocant.ref, index)
				parts.append(try runtime.stringify(element))
				index += 1
			}
			if endless {
				parts.append("...")
			}
			return parts.joined(separator: " ")
		}
		return runtime.heap.makeStr(text)
	}

	// `.Bool`: true when there is an element. A list with elements still to
	// come computes one to know.
	static func listBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isList(invocant) else {
			return .bool(false)
		}
		return .bool(try runtime.firstElements(of: invocant, 1) > 0)
	}

	// `.Numeric` and `.Int`: the number of elements. The type object counts
	// as 0, with the warning of an undefined value; a lazy list has no
	// number.
	static func listNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isList(invocant) else {
			try Support.warnUndefinedNumeric(&runtime, invocant)
			return .int(0)
		}
		if let count = try Support.ownCount(&runtime, invocant) {
			// A class derived from a list says itself how many it has.
			return count
		}
		if runtime.reach(of: invocant) >= .lazy {
			throw runtime.asFailure(runtime.lazyListRefused(".elems"))
		}
		try runtime.refuseLazy(invocant, ".elems")
		if runtime.heap.isShaped(invocant) {
			return .int(Int64(runtime.elementCount(of: invocant.ref)))
		}
		return .int(Int64(runtime.heap.listCount(invocant.ref)))
	}

	// `.flat`: the elements of a positional invocant, a `Seq` or a `Range`
	// with every list inside it taken apart, except those held in a
	// container; any other value is its only value. The result is a `Seq`;
	// a source whose values cannot all be asked for gives one that takes
	// them on demand.
	//
	// A number of levels (`.flat(2)`) takes lists apart only that deep;
	// `:hammer` takes apart lists held in containers too.
	static func anyFlat(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		// Asked before anything else is called, which would not see them.
		let hammer = try runtime.namedFlag("hammer", of: arguments)
		let levels = arguments.count > 1 ? try flatLevels(&runtime, arguments[1]) : Int.max
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if isOpenEnded(runtime, invocant) {
			return try lazyFlat(&runtime, invocant)
		}
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		if (hammer || levels != Int.max) && isFlattenable(runtime, runtime.heap.decont(invocant)) {
			try flattenLevels(&runtime, runtime.heap.decont(invocant), into: result, levels: levels, hammer: hammer)
			return try flatResult(&runtime, result, tail: .absent, of: invocant)
		}
		var tail = Value.absent
		if runtime.heap.isList(invocant) {
			try flattenElements(&runtime, of: invocant, into: result, tail: &tail)
		} else if runtime.isSeq(invocant) || runtime.isRange(invocant) {
			try flattenSequence(&runtime, invocant, into: result, tail: &tail)
		} else if runtime.heap.isHash(runtime.heap.decont(invocant)) {
			// A hash gives its pairs.
			try flatten(&runtime, runtime.heap.decont(invocant), into: result, tail: &tail)
		} else {
			runtime.listPush(result, invocant)
		}
		return try flatResult(&runtime, result, tail: tail, of: invocant)
	}

	// The number of levels `.flat` takes lists apart to: `*`, an infinity
	// and a negative number are no limit; any other number counts as its
	// integer part.
	static func flatLevels(_ runtime: inout Runtime, _ argument: Value) throws(Raise) -> Int {
		let given = runtime.heap.decont(argument)
		if given.isObject && runtime.heap.typeID(of: given) == .whatever {
			return Int.max
		}
		let number = try runtime.numify(given)
		if number.isInt {
			return number.intValue < 0 ? Int.max : Int(number.intValue)
		}
		let real = Ordering.double(&runtime, number)
		if real.isNaN || real < 0 || real >= Double(Int.max) {
			return Int.max
		}
		return Int(real)
	}

	// Whether `.flat` takes a value apart: a defined list, `Seq`, range or
	// hash.
	static func isFlattenable(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		guard value.isObject, runtime.heap.isDefined(value) else {
			return false
		}
		return runtime.heap.isList(value) || runtime.isSeq(value) || runtime.isRange(value) || runtime.heap.isHash(value)
	}

	// Appends the values of a list, `Seq`, range or hash (outside of a
	// container), each taken apart as far as `levels` more levels allow; a
	// value held in a container only with `hammer`. A value that is not
	// taken apart is appended as it lies, its container included. A value
	// with no known end that would be taken apart is refused.
	static func flattenLevels(_ runtime: inout Runtime, _ source: Value, into result: Value, levels: Int, hammer: Bool) throws(Raise) {
		try runtime.requireNativeStack()
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list: Value
		var pairs = false
		if runtime.heap.isList(source) {
			try runtime.refuseLazy(source, "flat")
			list = source
		} else if runtime.isSeq(source) || runtime.isRange(source) {
			if isOpenEnded(runtime, source) {
				throw runtime.lazyListRefused("flat", onto: "List")
			}
			list = try runtime.heap.keep(runtime.reify(source))
		} else {
			list = runtime.heap.keep(runtime.hashPairs(source.ref))
			pairs = true
		}
		var index = 0
		while index < runtime.heap.reifiedCount(list.ref) {
			let slot = runtime.heap.elementValue(list.ref, Int64(index))
			if slot.isAbsent || pairs {
				// An element never assigned is the default of the elements.
				runtime.listPush(result, runtime.listValue(list.ref, index))
			} else {
				let content = runtime.heap.decont(slot)
				if levels > 0 && (hammer || !slot.isContainer) && isFlattenable(runtime, content) {
					try flattenLevels(&runtime, content, into: result, levels: levels - 1, hammer: hammer)
				} else {
					runtime.listPush(result, slot)
				}
			}
			index += 1
		}
	}

	// MARK: Routines

	// `flat`: the arguments with every list among them taken apart, the
	// lists inside those too, except a list held in a container. A single
	// argument is taken apart even when it is in a container, as an
	// assignment to an array does. The result is a `Seq`, as of `.flat`.
	static func flatRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var tail = Value.absent
		if arguments.count == 1 {
			let only = runtime.heap.decont(arguments[0])
			if isOpenEnded(runtime, only) {
				return try lazyFlat(&runtime, only)
			}
			if runtime.heap.isList(only) {
				try flattenElements(&runtime, of: only, into: result, tail: &tail)
			} else if runtime.isSeq(only) || runtime.isRange(only) {
				try flattenSequence(&runtime, only, into: result, tail: &tail)
			} else if runtime.heap.isHash(only) {
				// A hash gives its pairs.
				try flatten(&runtime, only, into: result, tail: &tail)
			} else {
				runtime.listPush(result, arguments[0])
			}
			return try flatResult(&runtime, result, tail: tail, of: only)
		}
		var index = 0
		do {
			while index < arguments.count {
				try flatten(&runtime, arguments[index], into: result, tail: &tail)
				index += 1
			}
		} catch {
			// A `take` passing on out of the values of one argument stops
			// the routine, which is carried out again from the start.
			if runtime.isTakePending {
				Support.readAgain(&runtime, (0..<arguments.count).map { arguments[$0] })
			}
			throw error
		}
		Support.endReading(&runtime, (0..<arguments.count).map { arguments[$0] })
		return try flatResult(&runtime, result, tail: tail, of: .absent)
	}

	// MARK: Flattening

	// Whether a value outside of a container gives values that cannot all
	// be asked for now: a list with lazy elements still to come, a range
	// without an end, a `Seq` known to have none. Values that are merely
	// not computed yet are computed by whoever walks them, and so are those
	// of a lazy `Seq` with an end, whose result says it is lazy again.
	static func isOpenEnded(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		if runtime.isSeq(value) {
			return runtime.reach(of: value) == .endless
		}
		return runtime.reach(of: value) >= .lazy
	}

	/// The name of the routine of the prelude that takes apart the values
	/// of a source without a known end as they are asked for: one
	/// argument, the source; it gives a `Seq` that says of itself what the
	/// source says, and asks ``flatPieceRoutineName`` for each value.
	static let lazyFlatRoutineName = "FLAT-LAZY"

	/// The name of the routine that takes one value apart for `flat`: one
	/// argument, the value as it lies (a container is kept); it gives a
	/// list of what the value gives, or, for a source without a known end,
	/// a `Seq` that takes it apart on demand.
	static let flatPieceRoutineName = "FLAT-PIECE"

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installLazyFlat(into runtime: inout Runtime) {
		runtime.registerRoutine(flatPieceRoutineName, flatPiece)
	}

	// The values of a source without a known end, each taken apart when it
	// is asked for. A range gives values that are no lists, so its own
	// `Seq` does. Without the routine of the prelude (a runtime without
	// it) the values are given as they are.
	static func lazyFlat(_ runtime: inout Runtime, _ source: Value) throws(Raise) -> Value {
		if !runtime.isRange(source),
			let producer = runtime.exportedRoutine(named: lazyFlatRoutineName, ofModule: Repetition.coreModuleName) {
			return runtime.heap.decont(try runtime.call(producer, [source], named: []))
		}
		return try runtime.makeSeq(over: source, lazy: true)
	}

	// See `flatPieceRoutineName`. A value held in a container is one
	// value; a list, a `Seq` or a range outside of one gives its values,
	// each taken apart the same way.
	static func flatPiece(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, flatPieceRoutineName, &runtime)
		let value = arguments[0]
		if !value.isContainer && isOpenEnded(runtime, value) {
			return try lazyFlat(&runtime, value)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		try flatten(&runtime, value, into: result)
		return result
	}

	// What `flat` gives for the values it has taken apart: always a `Seq`.
	// When a source without a known end was met (`tail`), the values before
	// it come first and its own values follow as they are asked for; such a
	// `Seq` says of itself what the tail says. A `Seq` marked lazy gives a
	// `Seq` marked so too; otherwise every value is at hand already.
	static func flatResult(_ runtime: inout Runtime, _ result: Value, tail: Value, of source: Value) throws(Raise) -> Value {
		if tail.isAbsent {
			if !source.isAbsent && runtime.isSeq(source) && runtime.isLazySource(source) {
				return try runtime.makeSeq(over: result, lazy: true)
			}
			return runtime.makeSeq(of: result)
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
		return try runtime.makeSeq(over: list)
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
		} else if runtime.heap.isHash(slot) && runtime.heap.isDefined(slot) {
			// A hash outside of a container gives its pairs.
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let pairs = runtime.heap.keep(runtime.hashPairs(slot.ref))
			var index = 0
			while index < runtime.heap.listCount(pairs.ref) {
				runtime.listPush(result, runtime.heap.decont(runtime.heap.listSlot(pairs.ref, Int64(index))))
				index += 1
			}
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
		// Every list within a list comes by here, those of a `Seq` too.
		try runtime.requireNativeStack()
		if !computedOnly {
			try runtime.refuseLazy(list, "flat")
		}
		var index = 0
		// prefix: with `computedOnly` the elements computed so far are all
		// that is asked for; otherwise there is nothing else.
		while index < runtime.heap.reifiedCount(list.ref) {
			if !tail.isAbsent && runtime.isRange(tail) {
				// Nothing behind a range without an end is reached.
				return
			}
			let slot = runtime.heap.elementValue(list.ref, Int64(index))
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
		runtime.addMethod("end", to: .any, anyEnd)
		runtime.registerRoutine("end", anyEnd)
		runtime.declareSignature(of: "end", RoutineSignature(.value, .named))
	}

	// `.end` and `end(…)`: the index of the last element, one less than
	// `.elems`. A lazy list has none; one nobody called lazy is computed
	// to know.
	static func anyEnd(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "end", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.isSeq(invocant) && runtime.isLazySource(invocant) {
			throw runtime.lazyListRefused(".end")
		}
		if !runtime.isSeq(invocant) {
			// A sequence is left to its `.elems`, which may know the
			// number without producing a value.
			try runtime.refuseLazy(invocant, ".elems")
		}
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
		try ShapedForms.refuseDimensions(&runtime, invocant, "rotate")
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
				let slot = runtime.heap.elementValue(list.ref, index)
				rotated.append(slot.isAbsent ? runtime.listValue(list.ref, Int(index)) : slot)
				step += 1
			}
		}
		let result = runtime.heap.keep(runtime.makeList(rotated))
		return runtime.makeSeq(of: result)
	}
}
