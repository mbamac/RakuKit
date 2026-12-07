// `.tree`: a value that can be walked as a sequence of the `.tree` of its
// elements, kept as one item, so that the levels of nested lists stay
// apart when the result is flattened. Arguments say how deep it goes or
// what code makes each level.

import RakuKitCore

enum Trees {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("tree", to: .any, anyTree)
	}

	// The forms, by their arguments:
	//
	// - none, or `*`: every level, all the way down;
	// - a number (any `Cool` value, taken as an `Int`): so many levels;
	//   zero or less is the invocant itself;
	// - code and more arguments after it: the code is called with the
	//   sequence of the `.tree` of the elements with the other arguments,
	//   or, without other arguments, with the invocant itself;
	// - a list whose first element is code: its elements, as if they were
	//   passed one by one.
	//
	// A value that cannot be walked, and a type object without arguments,
	// is its own answer. The sequence is made at once, not as it is read.
	static func anyTree(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isDefined(invocant) else {
			if arguments.count > 1 {
				throw noMatch(&runtime, arguments)
			}
			return invocant
		}
		if arguments.count == 1 {
			return try everyLevel(&runtime, invocant)
		}
		var first = runtime.heap.decont(arguments[1])
		var rest: [Value] = []
		if arguments.count == 2 {
			if runtime.heap.typeID(of: first) == .whatever && runtime.heap.isDefined(first) {
				return try everyLevel(&runtime, invocant)
			}
			if runtime.heap.isList(first), runtime.heap.listCount(first.ref) > 0,
				isCallable(runtime, runtime.heap.decont(runtime.listValue(first.ref, 0)))
			{
				let list = first.ref
				first = runtime.heap.decont(runtime.listValue(list, 0))
				var index = 1
				while index < runtime.heap.listCount(list) {
					rest.append(runtime.listValue(list, index))
					index += 1
				}
			} else if !isCallable(runtime, first) {
				guard runtime.types.isSubtype(runtime.heap.typeID(of: first), of: .cool) else {
					throw noMatch(&runtime, arguments)
				}
				return try levels(&runtime, invocant, first)
			}
		} else {
			guard isCallable(runtime, first) else {
				throw noMatch(&runtime, arguments)
			}
			var index = 2
			while index < arguments.count {
				rest.append(arguments[index])
				index += 1
			}
		}
		guard runtime.heap.isIterable(invocant) else {
			return invocant
		}
		guard !rest.isEmpty else {
			return try runtime.call(first, [invocant])
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(first)
		for argument in rest {
			runtime.heap.protect(argument)
		}
		let elements = runtime.heap.keep(try elementTrees(&runtime, invocant, rest))
		let sequence = runtime.heap.keep(runtime.makeSeq(of: elements))
		return try runtime.call(first, [sequence])
	}

	// The form without arguments.
	static func everyLevel(_ runtime: inout Runtime, _ invocant: Value) throws(Raise) -> Value {
		guard runtime.heap.isIterable(invocant) else {
			return invocant
		}
		return try itemizedTrees(&runtime, invocant, [])
	}

	// The form with a number of levels. `count` is the argument without
	// its container, in rooted memory.
	static func levels(_ runtime: inout Runtime, _ invocant: Value, _ count: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// The number as `.Int` gives it, but a text that is no number
		// fails here instead of giving a `Failure`.
		let numeric = runtime.heap.keep(try runtime.numify(count))
		let whole = runtime.heap.keep(try NumberConversions.truncatedInteger(&runtime, numeric))
		let number = runtime.heap.plainInt(whole)
		guard runtime.heap.isIterable(invocant), runtime.intSign(number) > 0 else {
			return invocant
		}
		// A number too large for 64 bits is more levels than any value has.
		let fewer: Value = number.isInt ? .int(number.intValue - 1) : number
		return try itemizedTrees(&runtime, invocant, [fewer])
	}

	// The `.tree` of every element, called with `arguments`, as a `Seq`
	// in a new read-only container: one item.
	static func itemizedTrees(_ runtime: inout Runtime, _ invocant: Value, _ arguments: [Value]) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		for argument in arguments {
			runtime.heap.protect(argument)
		}
		let elements = runtime.heap.keep(try elementTrees(&runtime, invocant, arguments))
		let sequence = runtime.heap.keep(runtime.makeSeq(of: elements))
		let container = runtime.makeScalar(descriptor: runtime.core.itemDescriptor)
		runtime.heap.setField(container.ref, ScalarLayout.value, sequence)
		return container
	}

	// A `List` of the `.tree` of every element of a value that can be
	// walked, each called with `arguments`: the elements of a list, the
	// values of a sequence or a range, the pairs of a hash. The invocant
	// and the arguments lie in rooted memory; the list is not rooted.
	static func elementTrees(_ runtime: inout Runtime, _ invocant: Value, _ arguments: [Value]) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let source: Value
		if runtime.heap.isHash(invocant) {
			source = runtime.heap.keep(runtime.hashPairs(invocant.ref))
		} else {
			source = runtime.heap.keep(try runtime.reify(invocant))
		}
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		guard runtime.heap.isList(source) else {
			return result
		}
		let tree = runtime.symbols.intern("tree")
		var index = 0
		// Counted every turn: the code the elements run can change the
		// list.
		while index < runtime.heap.listCount(source.ref) {
			let element = runtime.listValue(source.ref, index)
			let answer = try runtime.callMethod(tree, on: element, arguments)
			runtime.listPush(result, answer)
			index += 1
		}
		return result
	}

	// Whether a value, without its container, is code that can be called.
	static func isCallable(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		runtime.heap.isDefined(value) && runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .code)
	}

	// The failure of a call no form takes.
	static func noMatch(_ runtime: inout Runtime, _ arguments: Arguments) -> Raise {
		var shown: [String] = []
		var index = 0
		while index < arguments.count {
			let value = runtime.heap.decont(arguments[index])
			let definite = runtime.heap.isDefined(value) ? "D" : "U"
			shown.append("\(runtime.typeName(of: value)):\(definite)")
			index += 1
		}
		let invocant = shown.removeFirst()
		let candidates = [
			"(Any:U $:: *%_)",
			"(Any:D $:: *%_)",
			"(Any:D $:: Whatever, *%_)",
			"(Any:D $:: Int(Cool) $count, *%_)",
			"(Any:D $:: @ (&first, *@rest), *%_)",
			"(Any:D $:: &first, *@rest, *%_)",
		]
		let text = "Cannot resolve caller tree(\(invocant): \(shown.joined(separator: ", "))); none of these signatures matches:\n"
			+ candidates.map { "    " + $0 }.joined(separator: "\n")
		return runtime.raise(.multiNoMatch, text)
	}
}
