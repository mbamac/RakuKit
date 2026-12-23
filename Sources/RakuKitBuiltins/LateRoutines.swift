// Routines and methods installed after all the others, so that the native
// functions registered before keep their numbers: `atan2`, `sort` as a
// routine, the smartmatch operators as values, the text of code, and
// `Seq.new` of an iterator object.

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
		runtime.addMethod("new", to: .seq, seqNew)
		runtime.registerRoutine("prefix:<~^>", prefixBufferNot)
		runtime.addMethod("new", to: .list, listNew)
		runtime.addMethod("new", to: .array, listNew)
		// Routines that are the method of the same name of their first
		// argument, with the others as its arguments: `chars($s)` is
		// `$s.chars`. As routines they can also be values (`&chars`). The
		// routine `elems` takes the one value and nothing by name.
		for name in ["chars", "words", "elems", "keys", "values"] {
			let method = runtime.symbols.intern(name)
			let alone = name == "elems"
			runtime.registerRoutine(name) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				guard arguments.count > 0 else {
					throw runtime.fail(.wrongArgumentCount, "\(name) takes at least 1 argument, but got 0")
				}
				if alone {
					try ArrayMutation.refuseNamed(&runtime, arguments, name)
					try Support.expect(1, arguments, name, &runtime)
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
		let invocant = runtime.heap.decont(arguments[0])
		let type = runtime.heap.typeID(of: invocant)
		if type == .array {
			// The shape asked for, or that of the array `new` was called on;
			// the star asks for none.
			let given = runtime.namedArgument("shape", of: arguments)
			var sizes: [Int]?
			var descriptor = ObjRef.null
			if runtime.heap.isShaped(invocant) {
				let own = runtime.heap.field(invocant.ref, ListLayout.descriptor)
				if own.isObject {
					descriptor = own.ref
				}
				if given.isAbsent {
					sizes = runtime.shape(of: invocant.ref)
				}
			}
			if !given.isAbsent {
				sizes = try runtime.shapeSizes(from: [given])
			}
			if let sizes {
				return try ShapedForms.new(&runtime, arguments, descriptor, sizes)
			}
		}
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
				if runtime.reach(of: only) >= .lazy {
					// Lazy values stay so in the array.
					return try runtime.makeLazyList(type: type, from: only)
				}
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
	// them (`sort(@a)`). `:k` is passed on to the method; nothing to sort is
	// an error. A `Seq` given stays readable, unlike one `.sort` is called
	// on.
	static func sortRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// Asked before anything else is called, which would not see it.
		let positions = runtime.namedArgument("k", of: arguments)
		if arguments.count == 0 {
			throw runtime.raise(.adHoc, "Must specify something to sort")
		}
		try Support.keepSequences(&runtime, arguments)
		var named: [(name: String, value: Value)] = []
		if !positions.isAbsent {
			named.append((name: "k", value: positions))
		}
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
			return try runtime.callMethod(sort, on: source, [comparator], named: named)
		}
		return try runtime.callMethod(sort, on: source, [], named: named)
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

	// MARK: Sequences of iterators

	// `Seq.new(iterator)`: a sequence of what an iterator gives, taken
	// from the same place as the iterator takes them: an iterator object
	// of the library, or an object of the program with a method
	// `pull-one`. Any other value, a list or a `Seq` too, or more than one
	// value, matches neither form of the constructor.
	static func seqNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			// No iterator: a sequence that has been read already, which is
			// what the text of such a sequence stands for.
			return runtime.makeConsumedSeq()
		}
		if arguments.count == 2 {
			let source = runtime.heap.decont(arguments[1])
			if runtime.isIterator(source) || runtime.isForeignIterator(source) {
				return try runtime.makeSeq(overIterator: source)
			}
		}
		// Described as a call that found no candidate describes its
		// arguments.
		var shown: [String] = []
		var index = 0
		while index < arguments.count {
			let content = runtime.heap.decont(arguments[index])
			shown.append("\(runtime.typeName(of: content)):\(Support.isTypeObject(runtime, content) ? "U" : "D")")
			index += 1
		}
		let invocant = shown.removeFirst()
		let passed = shown.isEmpty ? "" : " " + shown.joined(separator: ", ")
		throw runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller new(\(invocant):\(passed)); none of these signatures matches:\n"
				+ "    (Seq $:: Iterator:D $iter, *%_)\n    (Seq $:: *%_)")
	}
}
