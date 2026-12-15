// The list routines `cross`, `zip` and `cache`, `substr` as a routine, and
// the methods `.cache` and `.batch` of any value.
//
// `cross` and `zip` are the operators `X` and `Z` under a name: the work is
// done by the routines of the prelude behind the operators. With `:with`
// the given operator combines the values, as the metaoperators `Xop` and
// `Zop` do.

import RakuKitCore

enum ListRoutines {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("cross", cross)
		runtime.registerRoutine("zip", zip)
		runtime.registerRoutine("cache", cacheRoutine)
		runtime.registerRoutine("substr", substrRoutine)
		runtime.addMethod("cache", to: .any, anyCache)
		runtime.addMethod("batch", to: .any, anyBatch)
	}

	// MARK: cross and zip

	// `cross(list, …)`: every combination of one value from each list, as
	// `X` makes them; `:with(&op)` applies the operator to each.
	static func cross(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try combine(&runtime, arguments, plain: "infix:<X>", meta: "METAOP_CROSS")
	}

	// `zip(list, …)`: the first values of all lists, then the second
	// ones, as `Z` makes them; `:with(&op)` applies the operator to each.
	static func zip(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try combine(&runtime, arguments, plain: "infix:<Z>", meta: "METAOP_ZIP")
	}

	// The comparisons: more than two values are combined as a chain.
	static let chainingOperators: Set<String> = [
		"infix:<==>", "infix:<!=>", "infix:<≠>", "infix:«<»", "infix:«<=»", "infix:<≤>", "infix:«>»",
		"infix:«>=»", "infix:<≥>", "infix:<eq>", "infix:<ne>", "infix:<lt>", "infix:<le>", "infix:<gt>",
		"infix:<ge>", "infix:<eqv>", "infix:<===>", "infix:<=:=>", "infix:<~~>", "infix:<before>",
		"infix:<after>", "infix:<%%>",
	]

	// The operators that group to the right: more than two values are
	// combined from the right.
	static let rightOperators: Set<String> = ["infix:<**>"]

	// The routine of the prelude that combines more than two values with
	// an operator given as a value: the operator has no other mark of how
	// it groups than its name.
	static func reducerName(for name: String) -> String {
		if rightOperators.contains(name) {
			return "METAOP_REDUCE_RIGHT"
		}
		if chainingOperators.contains(name) {
			return "METAOP_REDUCE_CHAIN"
		}
		return "METAOP_REDUCE_LEFT"
	}

	// The name of a routine given as a value; empty for code without one.
	static func nameOfCode(_ runtime: inout Runtime, _ callable: Value) -> String {
		if runtime.heap.isDispatcher(callable) {
			let name = runtime.heap.field(callable.ref, DispatcherLayout.name)
			return runtime.heap.isStr(name) ? runtime.heap.string(of: name) : ""
		}
		guard runtime.heap.isInvocable(callable) else {
			return ""
		}
		return runtime.heap.name(ofCode: runtime.heap.code(of: callable.ref))
	}

	static func combine(_ runtime: inout Runtime, _ arguments: Arguments, plain: String, meta: String) throws(Raise) -> Value {
		var operands: [Value] = []
		var index = 0
		while index < arguments.count {
			operands.append(arguments[index])
			index += 1
		}
		let given = runtime.namedArgument("with", of: arguments)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let operation = given.isAbsent ? given : runtime.heap.decont(given)
		var name = ""
		if !operation.isAbsent {
			guard runtime.heap.isInvocable(operation) || runtime.heap.isDispatcher(operation) else {
				throw runtime.raise(
					.typeCheckBinding,
					"Type check failed in binding to parameter '&with'; expected Callable but got \(runtime.typeName(of: operation))")
			}
			name = nameOfCode(&runtime, operation)
		}
		// The comma is what the operator alone applies.
		if operation.isAbsent || name == "infix:<,>" {
			guard let routine = runtime.exportedRoutine(named: plain, ofModule: Repetition.coreModuleName) else {
				throw runtime.raise(.internalError, "The routine \(plain) is missing")
			}
			return runtime.heap.decont(try runtime.call(routine, operands, named: []))
		}
		let reducer = reducerName(for: name)
		guard let maker = runtime.exportedRoutine(named: meta, ofModule: Repetition.coreModuleName),
			let reduction = runtime.exportedRoutine(named: reducer, ofModule: Repetition.coreModuleName)
		else {
			throw runtime.raise(.internalError, "The routine \(meta) is missing")
		}
		let applied = runtime.heap.keep(runtime.heap.decont(try runtime.call(maker, [operation, reduction], named: [])))
		return runtime.heap.decont(try runtime.call(applied, operands, named: []))
	}

	// MARK: cache

	// `cache(…)`: the values as a list that can be read more than once. A
	// `Seq` gives the list it keeps; one list, range or hash outside of a
	// container gives an array of its elements; anything else an array
	// of the arguments.
	static func cacheRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let array = runtime.heap.keep(runtime.makeArray())
		if arguments.count == 1 {
			let only = runtime.heap.decont(arguments[0])
			if runtime.isSeq(only) {
				return try runtime.callMethod(runtime.symbols.intern("cache"), on: only)
			}
			let walked = runtime.heap.isList(only) || runtime.isRange(only) || runtime.heap.isHash(only)
			if !arguments[0].isContainer && runtime.heap.isDefined(only) && walked {
				if runtime.heap.isList(only) && runtime.reach(of: only) >= .lazy {
					// Lazy elements stay so in the array.
					return try runtime.makeLazyList(type: .array, from: only)
				}
				var values = only
				if runtime.heap.isList(only) {
					try runtime.refuseLazy(only, "cache")
				}
				if runtime.heap.isHash(only) {
					values = runtime.heap.keep(runtime.hashPairs(only.ref))
				} else if runtime.isRange(only) {
					values = runtime.heap.keep(try runtime.reify(only))
				}
				var position = 0
				while position < runtime.heap.listCount(values.ref) {
					try runtime.arrayPush(array, runtime.listValue(values.ref, position))
					position += 1
				}
				return array
			}
		}
		var index = 0
		while index < arguments.count {
			try runtime.arrayPush(array, arguments[index])
			index += 1
		}
		return array
	}

	// `.cache` of a value that is no list or sequence: its `.list`, which
	// is a list of the value itself for one value.
	static func anyCache(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.callMethod(runtime.symbols.intern("list"), on: runtime.heap.decont(arguments[0]))
	}

	// MARK: batch

	// `.batch(n)` or `.batch(:elems(n))`: a `Seq` of lists of `n`
	// elements in turn, the last one shorter when the elements run out.
	// The elements of an array are given in their containers.
	static func anyBatch(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		var given = arguments.count == 2 ? arguments[1] : Value.absent
		if arguments.count == 1 {
			given = runtime.namedArgument("elems", of: arguments)
		}
		guard runtime.heap.isDefined(invocant), arguments.count <= 2, !given.isAbsent,
			let size = try batchSize(&runtime, runtime.heap.decont(given))
		else {
			throw batchNoMatch(&runtime, arguments)
		}
		if size < 1 {
			throw runtime.raise(
				.outOfRange,
				"Batching sublist length is out of range. Is: \(size), should be in 1..^Inf",
				fields: [
					FaultField("what", .string("Batching sublist length")), FaultField("got", .integer(Int(size))),
					FaultField("range", .string("1..^Inf")),
				])
		}
		if try TypeAndEquivalence.isLazyValue(&runtime, invocant) {
			throw runtime.raise(
				ExceptionName("X::Cannot::Lazy"),
				"Cannot batch a lazy list onto a List",
				fields: [FaultField("action", .string("batch")), FaultField("what", .string("List"))]
			)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var list = runtime.heap.keep(runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern("list"), on: invocant)))
		if runtime.isSeq(list) || runtime.isRange(list) {
			list = runtime.heap.keep(try runtime.reify(list))
		}
		if !runtime.heap.isList(list) {
			list = runtime.heap.keep(runtime.makeList([list]))
		}
		try runtime.refuseLazy(list, "batch", onto: "List")
		let count = Int64(runtime.heap.listCount(list.ref))
		let batches = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var start: Int64 = 0
		while start < count {
			let end = count - start > size ? start + size : count
			var slots: [Value] = []
			var index = start
			while index < end {
				let slot = runtime.heap.listSlot(list.ref, index)
				slots.append(slot.isAbsent ? runtime.listValue(list.ref, Int(index)) : slot)
				index += 1
			}
			runtime.listPush(batches, runtime.heap.keep(runtime.makeList(slots)))
			start = end
		}
		return runtime.makeSeq(of: batches)
	}

	// The length of a batch: an `Int`, `Bool` included; `nil` for any
	// other value. A length beyond the native range is as long as any list.
	static func batchSize(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Int64? {
		if value.isInt {
			return value.intValue
		}
		if value.isBool {
			return value.boolValue ? 1 : 0
		}
		guard value.isObject, runtime.heap.isDefined(value), runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .int) else {
			return nil
		}
		let plain = runtime.heap.plainInt(value)
		if plain.isInt {
			return plain.intValue
		}
		guard runtime.heap.isBigInt(plain) else {
			return nil
		}
		return runtime.intSign(plain) < 0 ? Int64.min : Int64.max
	}

	// The failure of `.batch` called without a length it can use, as the
	// choice between its two forms reports it.
	static func batchNoMatch(_ runtime: inout Runtime, _ arguments: Arguments) -> Raise {
		var described: [String] = []
		var index = 1
		while index < arguments.count {
			let value = runtime.heap.decont(arguments[index])
			described.append(runtime.typeName(of: value) + (runtime.heap.isDefined(value) ? ":D" : ":U"))
			index += 1
		}
		let invocant = runtime.heap.decont(arguments[0])
		let own = runtime.typeName(of: invocant) + (runtime.heap.isDefined(invocant) ? ":D" : ":U")
		let call = "batch(\(own): " + described.joined(separator: ", ") + ")"
		return runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller \(call); none of these signatures matches:\n"
				+ "    (Any:D $:: Int:D :$elems!, *%_)\n    (Any:D $:: Int:D $batch, *%_)")
	}

	// MARK: substr

	// `substr(text, from?, chars?)`: the method of the first argument. A
	// junction among the arguments makes one call for each of its values.
	static func substrRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 1 && arguments.count <= 3 else {
			throw runtime.fail(.wrongArgumentCount, "substr takes 1 to 3 arguments, but got \(arguments.count)")
		}
		var rest: [Value] = []
		var index = 0
		while index < arguments.count {
			if runtime.isJunction(arguments[index]) {
				throw runtime.junctionRefused(arguments[index])
			}
			if index > 0 {
				rest.append(arguments[index])
			}
			index += 1
		}
		return try runtime.callMethod(runtime.symbols.intern("substr"), on: arguments[0], rest)
	}
}
