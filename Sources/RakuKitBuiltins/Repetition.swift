// `xx`: a sequence of one value, or of what code gives, a number of times.
//
// The compiler calls the routine `Runtime.repeatValueRoutineName` when the
// left side is one value it can compute once (a literal, a variable, a
// type), and the routine `REPEAT-THUNK` of the prelude with a block when
// the left side has to be computed for every copy. `infix:<xx>` is the
// operator as a value and the routine of `xx=`.
//
// A sequence of a number of copies that can be listed is made at once. One
// without an end, or longer than can be listed, is made by the routine
// `REPEAT-VALUE` of the prelude, which produces the copies when they are
// asked for.

import RakuKitCore

enum Repetition {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine(Runtime.repeatValueRoutineName, repeatValue)
		runtime.registerRoutine("infix:<xx>", infixRepeatList)
	}

	/// The name of the module of the prelude units that start with every
	/// interpreter.
	static let coreModuleName = "RakuKit core"

	/// The most copies made at once; more are produced on demand.
	static let listedCopyLimit = 1 << 24

	// How many copies a count asks for: a number, `nil` for no end.
	static func copies(_ runtime: inout Runtime, _ count: Value) throws(Raise) -> Int64? {
		let given = runtime.heap.decont(count)
		if given.isObject && runtime.heap.typeID(of: given) == .whatever {
			return nil
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var number = runtime.heap.keep(try runtime.numify(given))
		if number.isNum {
			let value = number.numValue
			if value.isNaN {
				throw runtime.raise(.numericCannotConvert, "Cannot convert NaN to Int")
			}
			if value == .infinity {
				return nil
			}
			if value == -.infinity {
				throw runtime.raise(.numericCannotConvert, "Cannot convert -Inf to Int")
			}
			number = .int(Int64(max(min(value.rounded(.towardZero), 9.0e18), -9.0e18)))
		} else if runtime.heap.isRational(number) {
			number = runtime.heap.keep(try NumericOperators.integer(&runtime, number))
		}
		let plain = runtime.heap.plainInt(number)
		if plain.isInt {
			return max(plain.intValue, 0)
		}
		return runtime.intSign(plain) < 0 ? 0 : Int64.max
	}

	// A `Seq` of a value the given number of times; the value lies in
	// rooted memory.
	static func listedCopies(_ runtime: inout Runtime, _ value: Value, _ count: Int64) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: Int(count)))
		// A slip gives its elements in every copy, as in any list.
		let isSlip = runtime.heap.isSlip(value)
		var made: Int64 = 0
		while made < count {
			if isSlip {
				var index = 0
				while index < runtime.heap.listCount(value.ref) {
					runtime.listPush(list, runtime.listValue(value.ref, index))
					index += 1
				}
			} else {
				runtime.listPush(list, value)
			}
			made += 1
		}
		return runtime.makeSeq(of: list)
	}

	// The sequence the prelude produces on demand for a count that cannot
	// be listed.
	// A sequence without an end says it is lazy.
	static func producedCopies(_ runtime: inout Runtime, _ routine: String, _ left: Value, _ count: Value) throws(Raise) -> Value {
		guard let producer = runtime.exportedRoutine(named: routine, ofModule: coreModuleName) else {
			throw runtime.raise(.notYetImplemented, "xx with this many copies not yet implemented. Sorry.")
		}
		let endless = try copies(&runtime, count) == nil
		let sequence = runtime.heap.decont(try runtime.call(producer, [left, count], named: []))
		if endless && runtime.isSeq(sequence) {
			// Asking for all its values fails instead of producing them
			// without end.
			runtime.heap.setAux(
				of: sequence.ref, to: runtime.heap.aux(of: sequence.ref) | SeqFlags.lazy | Runtime.endlessSeqFlag)
		}
		return sequence
	}

	// `value xx count` for a value computed once: two arguments, the value
	// and the count. The count is a number of times (a list counts its
	// elements, a string is read as a number), `*` and `Inf` have no end,
	// and below 1 there are no copies.
	static func repeatValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, Runtime.repeatValueRoutineName, &runtime)
		var value = runtime.heap.decont(arguments[0])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if runtime.isSeq(value) && !runtime.isEndlessSeq(value) {
			// A sequence can be read once; every copy is the list of its
			// values.
			value = runtime.heap.keep(try runtime.reify(value))
		}
		if runtime.heap.isSlip(value) {
			// Every copy of a slip gives all its elements.
			try runtime.forceWhole(value, "list", onto: "List")
		}
		guard let count = try copies(&runtime, arguments[1]), count <= Int64(listedCopyLimit) else {
			// Copies of an empty slip without end would give nothing ever:
			// each copy is `Nil` instead.
			if runtime.heap.isSlip(value) && runtime.heap.listCount(value.ref) == 0 {
				value = runtime.nilValue
			}
			return try producedCopies(&runtime, "REPEAT-VALUE", value, arguments[1])
		}
		return listedCopies(&runtime, value, count)
	}

	// `infix:<xx>`: without operands a failure, with one the operand; code
	// on the left is called for every copy, anything else is copied.
	static func infixRepeatList(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 0 {
			throw runtime.raise(.noZeroArgMeaning, "No zero-argument meaning for: infix:<xx>")
		}
		if arguments.count == 1 {
			return runtime.heap.decont(arguments[0])
		}
		try Support.expect(2, arguments, "infix:<xx>", &runtime)
		let left = runtime.heap.decont(arguments[0])
		if left.isObject && (runtime.heap.isInvocable(left) || runtime.heap.isDispatcher(left)) && !Support.isTypeObject(runtime, left) {
			return try producedCopies(&runtime, "REPEAT-THUNK", left, arguments[1])
		}
		return try repeatValue(&runtime, arguments)
	}
}
