// Methods of the positional types `List`, `Array` and `Slip`, `.elems` of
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
		runtime.registerRoutine("flat", flatRoutine)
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

	// `.flat`: the elements of a positional invocant with every list inside
	// it taken apart, except those held in a container; any other value is
	// a list of itself.
	static func anyFlat(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		if runtime.heap.isList(invocant) {
			flattenElements(&runtime, of: invocant, into: result)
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
				flattenElements(&runtime, of: only, into: result)
			} else {
				runtime.listPush(result, arguments[0])
			}
			return result
		}
		var index = 0
		while index < arguments.count {
			flatten(&runtime, arguments[index], into: result)
			index += 1
		}
		return result
	}

	// MARK: Flattening

	// Appends a slot to `result`, taking it apart when it is a positional
	// object outside of a container. Both lists are rooted by the caller,
	// and so is everything they hold.
	static func flatten(_ runtime: inout Runtime, _ slot: Value, into result: Value) {
		if !slot.isContainer && runtime.heap.isList(slot) {
			flattenElements(&runtime, of: slot, into: result)
		} else {
			runtime.listPush(result, slot)
		}
	}

	// Appends the elements of a positional object, each one flattened. An
	// element of an array that was never assigned is the default of the
	// array's elements.
	static func flattenElements(_ runtime: inout Runtime, of list: Value, into result: Value) {
		var index = 0
		while index < runtime.heap.listCount(list.ref) {
			let slot = runtime.heap.listSlot(list.ref, Int64(index))
			if slot.isAbsent {
				let element = runtime.listValue(list.ref, index)
				runtime.listPush(result, element)
			} else {
				flatten(&runtime, slot, into: result)
			}
			index += 1
		}
	}
}
