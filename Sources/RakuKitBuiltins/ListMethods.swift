// Methods of the positional types `List`, `Array` and `Slip`, `.Seq` and
// `.cache` of lists and sequences, `.elems` and `.item` of every value, and
// `flat`.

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
		runtime.addMethod("Slip", to: .any, anySlip)
		runtime.addMethod("item", to: .mu, muItem)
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

	// MARK: Sequences

	// `.Seq` of a list: a sequence of its elements.
	static func listSeq(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isList(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "Seq", "List", invocant)
		}
		return runtime.makeSeq(of: invocant)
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
	// the list contributes its own `.Str`, so nesting disappears.
	static func listStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isList(invocant) else {
			return TextForms.undefinedStr(&runtime, invocant)
		}
		var parts: [String] = []
		var index = 0
		while index < runtime.heap.listCount(invocant.ref) {
			let element = runtime.listValue(invocant.ref, index)
			parts.append(try runtime.stringify(element))
			index += 1
		}
		return runtime.heap.makeStr(parts.joined(separator: " "))
	}

	// `.Bool`: true when there is an element.
	static func listBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isList(invocant) else {
			return .bool(false)
		}
		return .bool(runtime.heap.listCount(invocant.ref) > 0)
	}

	// `.Numeric` and `.Int`: the number of elements. The type object counts
	// as 0, with the warning of an undefined value.
	static func listNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isList(invocant) else {
			Support.warnUndefinedNumeric(runtime, invocant)
			return .int(0)
		}
		return .int(Int64(runtime.heap.listCount(invocant.ref)))
	}

	// `.flat`: the elements of a positional invocant, a `Seq` or a `Range`
	// with every list inside it taken apart, except those held in a
	// container; any other value is a list of itself.
	static func anyFlat(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		if runtime.heap.isList(invocant) {
			try flattenElements(&runtime, of: invocant, into: result)
		} else if runtime.isSeq(invocant) || runtime.isRange(invocant) {
			try flattenSequence(&runtime, invocant, into: result)
		} else {
			runtime.listPush(result, invocant)
		}
		return result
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
		if arguments.count == 1 {
			let only = runtime.heap.decont(arguments[0])
			if runtime.heap.isList(only) {
				try flattenElements(&runtime, of: only, into: result)
			} else if runtime.isSeq(only) || runtime.isRange(only) {
				try flattenSequence(&runtime, only, into: result)
			} else {
				runtime.listPush(result, arguments[0])
			}
			return result
		}
		var index = 0
		while index < arguments.count {
			try flatten(&runtime, arguments[index], into: result)
			index += 1
		}
		return result
	}

	// MARK: Flattening

	// Appends a slot to `result`, taking it apart when it is a positional
	// object, a `Seq` or a `Range` outside of a container. Both lists are
	// rooted by the caller, and so is everything they hold.
	static func flatten(_ runtime: inout Runtime, _ slot: Value, into result: Value) throws(Raise) {
		if slot.isContainer {
			runtime.listPush(result, slot)
		} else if runtime.heap.isList(slot) {
			try flattenElements(&runtime, of: slot, into: result)
		} else if runtime.isSeq(slot) || runtime.isRange(slot) {
			try flattenSequence(&runtime, slot, into: result)
		} else {
			runtime.listPush(result, slot)
		}
	}

	// Appends everything a `Seq` or a `Range` holds, each value flattened.
	// The list of a range is new, so it is rooted here.
	static func flattenSequence(_ runtime: inout Runtime, _ sequence: Value, into result: Value) throws(Raise) {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = try runtime.heap.keep(runtime.reify(sequence))
		try flattenElements(&runtime, of: list, into: result)
	}

	// Appends the elements of a positional object, each one flattened. An
	// element of an array that was never assigned is the default of the
	// array's elements.
	static func flattenElements(_ runtime: inout Runtime, of list: Value, into result: Value) throws(Raise) {
		var index = 0
		while index < runtime.heap.listCount(list.ref) {
			let slot = runtime.heap.listSlot(list.ref, Int64(index))
			if slot.isAbsent {
				let element = runtime.listValue(list.ref, index)
				runtime.listPush(result, element)
			} else {
				try flatten(&runtime, slot, into: result)
			}
			index += 1
		}
	}
}
