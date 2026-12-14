// Routines and methods installed after all the others, so that the native
// functions registered before keep their numbers: `atan2`, `sort` as a
// routine, the smartmatch operators as values, the text of code, and
// `Range.iterator` with `Seq.new` as far as a range needs them.

import Darwin
import RakuKitCore

enum LateRoutines {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("atan2", atan2Routine)
		runtime.addMethod("atan2", to: .cool, atan2Routine)
		runtime.registerRoutine("sort", sortRoutine)
		runtime.registerRoutine("infix:<~~>", smartmatch)
		runtime.registerRoutine("infix:<!~~>", negatedSmartmatch)
		runtime.addMethod("Str", to: .code, codeStr)
		runtime.addMethod("of", to: .code, codeOf)
		runtime.addMethod("returns", to: .code, codeOf)
		runtime.addMethod("iterator", to: .range, rangeIterator)
		runtime.addMethod("new", to: .seq, seqNew)
		runtime.registerRoutine("prefix:<~^>", prefixBufferNot)
		runtime.addMethod("new", to: .list, listNew)
		runtime.addMethod("new", to: .array, listNew)
		// Routines that are the method of the same name of their first
		// argument, with the others as its arguments: `chars($s)` is
		// `$s.chars`. As routines they can also be values (`&chars`).
		for name in ["chars", "words", "elems", "keys", "values"] {
			let method = runtime.symbols.intern(name)
			runtime.registerRoutine(name) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				guard arguments.count > 0 else {
					throw runtime.fail(.wrongArgumentCount, "\(name) takes at least 1 argument, but got 0")
				}
				var rest: [Value] = []
				var index = 1
				while index < arguments.count {
					rest.append(arguments[index])
					index += 1
				}
				return try runtime.callMethod(method, on: arguments[0], rest)
			}
		}
	}

	// MARK: Lists

	// `List.new(…)`: a list of the arguments as they are, a list among
	// them staying one element. `Slip.new(…)` the same as a slip.
	// `Array.new(…)`: an array of new containers for the arguments; a
	// single argument that holds values, outside of a container, gives
	// them (`Array.new((1, 2))` is `[1, 2]`). Any other type derived from
	// them is made as every other object is.
	static func listNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		guard type == .list || type == .slip || type == .array else {
			let entry = runtime.types.findMethod(runtime.symbols.intern("new"), in: .mu)
			return try runtime.invoke(entry, arguments)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var elements: [Value] = []
		var index = 1
		while index < arguments.count {
			elements.append(type == .array ? runtime.heap.decont(arguments[index]) : arguments[index])
			index += 1
		}
		guard type == .array else {
			return runtime.makeList(elements, type: type)
		}
		if arguments.count == 2 && !arguments[1].isContainer {
			let only = elements[0]
			if runtime.heap.isList(only) || runtime.isSeq(only) || runtime.isRange(only) {
				let values = runtime.heap.keep(try runtime.reify(only))
				elements = []
				var position = 0
				while position < runtime.heap.listCount(values.ref) {
					elements.append(runtime.listValue(values.ref, position))
					position += 1
				}
			}
		}
		let array = runtime.heap.keep(runtime.makeArray())
		for element in elements {
			try runtime.arrayPush(array, element)
		}
		return array
	}

	// MARK: Buffers

	// `~^ BUFFER`: a buffer of the same type whose every byte has its bits
	// flipped. There is no meaning for a string yet.
	static func prefixBufferNot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "prefix:<~^>", &runtime)
		let operand = runtime.heap.decont(arguments[0])
		guard BufferForms.isBuffer(runtime, operand), !Support.isTypeObject(runtime, operand) else {
			throw runtime.raise(.notYetImplemented, "prefix:<~^> not yet implemented. Sorry.")
		}
		let flipped = BufferForms.bytes(runtime, operand).map { Value.int(~$0 & 0xFF) }
		return runtime.makeList(flipped, type: runtime.heap.typeID(of: operand))
	}

	// MARK: Numbers

	// `atan2(y, x = 1)` and `y.atan2(x = 1)`: the angle of the point (x, y)
	// from the positive x axis, in radians, as a `Num`.
	static func atan2Routine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 || arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "atan2 takes 1 or 2 arguments, but got \(arguments.count)")
		}
		let y = Ordering.double(&runtime, try runtime.numify(arguments[0]))
		var x = 1.0
		if arguments.count == 2 {
			x = Ordering.double(&runtime, try runtime.numify(arguments[1]))
		}
		return .num(Darwin.atan2(y, x))
	}

	// MARK: Lists

	// `sort(…)`: the arguments sorted, as `.sort` sorts them. Code as the
	// first of several arguments is how to compare or what to compare by;
	// a single argument that holds values, outside of a container, gives
	// them (`sort(@a)`).
	static func sortRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var first = 0
		var comparator: Value?
		if arguments.count > 1 {
			let candidate = runtime.heap.decont(arguments[0])
			if candidate.isObject && (runtime.heap.isInvocable(candidate) || runtime.heap.isDispatcher(candidate))
				&& !Support.isTypeObject(runtime, candidate)
			{
				comparator = candidate
				first = 1
			}
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var source: Value
		if arguments.count - first == 1 && !arguments[first].isContainer
			&& (runtime.heap.isList(arguments[first]) || runtime.isSeq(arguments[first]) || runtime.isRange(arguments[first]))
		{
			source = arguments[first]
		} else {
			var elements: [Value] = []
			var index = first
			while index < arguments.count {
				elements.append(arguments[index])
				index += 1
			}
			source = runtime.heap.keep(runtime.makeList(elements))
		}
		let sort = runtime.symbols.intern("sort")
		if let comparator {
			return try runtime.callMethod(sort, on: source, [comparator])
		}
		return try runtime.callMethod(sort, on: source)
	}

	// MARK: Smartmatch as a routine

	// `&infix:<~~>(topic, matcher)`: what the matcher's `ACCEPTS` says of
	// the topic. With fewer than two operands a match holds.
	static func smartmatch(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 {
			return .bool(true)
		}
		try Support.expect(2, arguments, "infix:<~~>", &runtime)
		let accepts = runtime.symbols.intern("ACCEPTS")
		return try runtime.callMethod(accepts, on: arguments[1], [runtime.heap.decont(arguments[0])])
	}

	// `&infix:<!~~>`: the opposite, as a `Bool`.
	static func negatedSmartmatch(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 {
			return .bool(true)
		}
		let answer = try smartmatch(&runtime, arguments)
		return .bool(!(try runtime.truth(of: answer)))
	}

	// MARK: Code

	// `.Str` of code: its name, with a warning that code is no text; the
	// type object is an undefined value as every other.
	static func codeStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try TextForms.muStr(&runtime, arguments)
		}
		let name = try runtime.callMethod(runtime.symbols.intern("name"), on: invocant)
		// A handler block of the program may run for the warning: the
		// name is kept alive meanwhile.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(name)
		let text = "\(runtime.typeName(of: invocant)) object coerced to string (please use .gist or .raku to do that)"
		try Support.warn(&runtime, text)
		return name
	}

	// `.of` and `.returns` of code: the type of what it returns. Code
	// objects do not record a type declared with `-->` yet, so the answer
	// is `Mu`, the type of code that declares none.
	static func codeOf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// What the code was declared to return, or was given later; `Mu`
		// for code that says nothing.
		runtime.returnType(of: arguments[0])
	}

	// MARK: Iteration of a range

	// `Range.iterator`: what `Seq.new` makes a sequence of. Until there are
	// iterator objects, a range of an end gives the `Seq` of its values and
	// one without an end gives itself.
	static func rangeIterator(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isRange(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "iterator", "Range", invocant)
		}
		if runtime.isInfiniteRange(invocant.ref) {
			return invocant
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(try runtime.reify(invocant))
		return runtime.makeSeq(of: list)
	}

	// `Seq.new(iterator)`: a sequence of what the iterator gives. Only what
	// `.iterator` of a range gives is taken yet.
	static func seqNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 else {
			throw runtime.raise(.notYetImplemented, "Seq.new without an iterator not yet implemented. Sorry.")
		}
		let source = runtime.heap.decont(arguments[1])
		if runtime.isSeq(source) || runtime.isRange(source) {
			return source
		}
		throw runtime.raise(.notYetImplemented, "Seq.new with a \(runtime.typeName(of: source)) not yet implemented. Sorry.")
	}
}
