// What is made of all the values of a list at once: `sum`, `.head`,
// `.permutations`; the contextualizers `list` and `item` as routines;
// `Pair.Hash`; and the constants `pi`, `tau` and `e`.

import Foundation
import RakuKitCore

enum ListAggregates {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("sum", sumRoutine)
		runtime.addMethod("sum", to: .any, anySum)
		runtime.addMethod("head", to: .any, anyHead)
		runtime.addMethod("permutations", to: .any, anyPermutations)
		runtime.addMethod("Hash", to: .pair, pairHash)
		runtime.registerRoutine("list", listRoutine)
		runtime.registerRoutine("item", itemRoutine)
		for (name, value) in [("pi", Double.pi), ("π", Double.pi), ("tau", 2 * Double.pi), ("τ", 2 * Double.pi), ("e", M_E), ("𝑒", M_E)] {
			runtime.registerRoutine(name) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try Support.expect(0, arguments, name, &runtime)
				return .num(value)
			}
		}
	}

	// MARK: Sums

	/// The sum of the elements of a list as `+` adds them, from 0: an `Int`
	/// for integers, whatever the arithmetic gives otherwise.
	///
	/// - Parameter list: A list, in rooted memory.
	/// - Returns: The sum; not rooted.
	static func sumOf(_ runtime: inout Runtime, _ list: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let total = runtime.heap.protect(.int(0))
		var index = 0
		while index < runtime.heap.listCount(list.ref) {
			let element = runtime.listValue(list.ref, index)
			let sum = try runtime.numericSum(runtime.heap.scopedRoot(total), element)
			runtime.heap.setScopedRoot(total, to: sum)
			index += 1
		}
		return runtime.heap.scopedRoot(total)
	}

	// The values a method of all the values works on: those of a list, a
	// `Seq` produced to its end, a range, the pairs of a hash; any other
	// value is a list of itself. The result is not rooted.
	static func values(_ runtime: inout Runtime, _ invocant: Value) throws(Raise) -> Value {
		let value = runtime.heap.decont(invocant)
		if runtime.heap.isList(value) && !Support.isTypeObject(runtime, value) {
			// A list with elements still to come cannot give them all.
			try runtime.refuseLazy(value, "list", onto: "List")
			return value
		}
		if runtime.isSeq(value) || runtime.isRange(value) {
			return try runtime.reify(value)
		}
		if runtime.heap.isHash(value) && !Support.isTypeObject(runtime, value) {
			return runtime.hashPairs(value.ref)
		}
		return runtime.makeList([value])
	}

	// `.sum`: the sum of the values.
	static func anySum(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(try values(&runtime, arguments[0]))
		return try sumOf(&runtime, list)
	}

	// `sum(…)`: the sum of the arguments. A single argument that holds
	// values, and is not held by a container, is summed as its method does
	// (`sum(@a)`, `sum(1..10)`); several arguments are added as numbers
	// each.
	static func sumRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 && !arguments[0].isContainer {
			let only = arguments[0]
			if runtime.heap.isList(only) || runtime.isSeq(only) || runtime.isRange(only) || runtime.heap.isHash(only) {
				return try runtime.callMethod(runtime.symbols.intern("sum"), on: only)
			}
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var elements: [Value] = []
		var index = 0
		while index < arguments.count {
			elements.append(arguments[index])
			index += 1
		}
		let list = runtime.heap.keep(runtime.makeList(elements))
		return try sumOf(&runtime, list)
	}

	// MARK: The first values

	// `.head`: the first value, `Nil` when there is none; `.head(n)`: a
	// `Seq` of the first n values, all of them for `*`, none for n below
	// 1. A `Seq` or a range without an end gives only what is asked for.
	static func anyHead(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var wanted = 1
		var all = false
		if arguments.count > 1 {
			let count = runtime.heap.decont(arguments[1])
			if count.isObject && runtime.heap.typeID(of: count) == .whatever {
				all = true
			} else {
				wanted = try RangeMethods.repetitions(&runtime, count)
			}
		}
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var index = 0
		while all || index < wanted {
			let value = try valueAt(&runtime, invocant, index, wholeOnly: all)
			if value.isAbsent {
				break
			}
			if arguments.count == 1 {
				return value
			}
			runtime.listPush(result, value)
			index += 1
		}
		if arguments.count == 1 {
			return runtime.nilValue
		}
		return runtime.makeSeq(of: result)
	}

	// The value at a position of what `.head` reads; absent behind the
	// last one. `invocant` lies in rooted memory.
	static func valueAt(_ runtime: inout Runtime, _ invocant: Value, _ index: Int, wholeOnly: Bool) throws(Raise) -> Value {
		if runtime.isSeq(invocant) {
			if wholeOnly && runtime.isEndlessSeq(invocant) {
				throw runtime.raise(
					ExceptionName("X::Cannot::Lazy"),
					"Cannot .head a lazy list",
					fields: [FaultField("action", .string(".head"))]
				)
			}
			return try runtime.seqValue(invocant, at: index)
		}
		if runtime.isRange(invocant) {
			if wholeOnly && runtime.isInfiniteRange(invocant.ref) {
				throw runtime.raise(
					ExceptionName("X::Cannot::Lazy"),
					"Cannot .head a lazy list",
					fields: [FaultField("action", .string(".head"))]
				)
			}
			return try runtime.rangeValue(invocant, at: index)
		}
		if runtime.isLazyList(invocant) {
			// The elements up to the one asked for are computed now.
			if wholeOnly {
				throw runtime.lazyListRefused(".head")
			}
			guard try runtime.reifyList(invocant, toCount: index + 1) else {
				return .absent
			}
			return runtime.listValue(invocant.ref, index)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(try values(&runtime, invocant))
		guard index < runtime.heap.listCount(list.ref) else {
			return .absent
		}
		return runtime.listValue(list.ref, index)
	}

	// MARK: Permutations

	/// The most permutations `.permutations` makes.
	static let permutationLimit = 1 << 20

	// `.permutations`: a `Seq` of every order of the values, each a list,
	// in the order of their positions: `(1, 2, 3)` first, `(3, 2, 1)`
	// last. Nothing has one order, the empty one.
	static func anyPermutations(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let source = runtime.heap.keep(try values(&runtime, arguments[0]))
		let count = runtime.heap.listCount(source.ref)
		var total = 1
		for factor in stride(from: 2, through: max(count, 1), by: 1) {
			total *= factor
			if total > permutationLimit {
				throw runtime.raise(.internalError, "More than \(permutationLimit) permutations cannot be made at once")
			}
		}
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: total))
		var order = Array(0..<count)
		while true {
			let permutation = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
			for position in order {
				runtime.listPush(permutation, runtime.listValue(source.ref, position))
			}
			runtime.listPush(result, permutation)
			// The next order in lexicographic order of the positions.
			var pivot = count - 2
			while pivot >= 0 && order[pivot] > order[pivot + 1] {
				pivot -= 1
			}
			if pivot < 0 {
				break
			}
			var swap = count - 1
			while order[swap] < order[pivot] {
				swap -= 1
			}
			order.swapAt(pivot, swap)
			order[(pivot + 1)...].reverse()
		}
		return runtime.makeSeq(of: result)
	}

	// MARK: Contextualizers

	// `list(…)`: a `List` of the arguments. A single argument that holds
	// values, outside of a container, gives its values instead; a `Seq` is
	// given back as it is.
	static func listRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 && !arguments[0].isContainer {
			let only = arguments[0]
			if runtime.isSeq(only) {
				return only
			}
			if runtime.heap.isList(only) || runtime.isRange(only) || runtime.heap.isHash(only) {
				return try runtime.callMethod(runtime.symbols.intern("List"), on: only)
			}
		}
		var elements: [Value] = []
		var index = 0
		while index < arguments.count {
			elements.append(arguments[index])
			index += 1
		}
		return runtime.makeList(elements)
	}

	// `item(…)`: one argument as one item, as `$(…)` makes it; several, or
	// none, as one list in an item.
	static func itemRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			return try ListMethods.itemContextualizer(&runtime, arguments)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var elements: [Value] = []
		var index = 0
		while index < arguments.count {
			elements.append(arguments[index])
			index += 1
		}
		let list = runtime.heap.keep(runtime.makeList(elements))
		// A read-only container, as `.item` makes for a list.
		let container = runtime.makeScalar(descriptor: runtime.core.itemDescriptor)
		runtime.heap.setField(container.ref, ScalarLayout.value, list)
		return container
	}

	// MARK: Pairs

	// `Pair.Hash`: a `Hash` of the one pair.
	static func pairHash(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isPair(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "Hash", "Pair", invocant)
		}
		return try runtime.callNative(runtime.intrinsics.hashLiteral, [invocant])
	}
}
