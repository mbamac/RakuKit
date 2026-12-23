// What is made of all the values of a list at once: `sum`, `.head`,
// `.permutations`, `.combinations`; the contextualizers `list` and `item` as routines;
// `Pair.Hash`; and the constants `pi`, `tau` and `e`.

import Foundation
import RakuKitCore

// Field indices of the iterator behind `.head(code)`.
enum HeadIteratorLayout {
	// The iterator over the source; absent once it has ended.
	static let source = 0
	// The values read and not given yet, a `List`, from `start` on.
	static let buffer = 1
	// The position of the first value of the buffer not given yet.
	static let start = 2
	// How many values are left out at the end, an `Int` above 0.
	static let left = 3
	static let fieldCount = 4
}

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
			let sum: Value
			if runtime.isJunction(element) || runtime.isJunction(runtime.heap.scopedRoot(total)),
				let plus = runtime.routineValue(named: "infix:<+>")
			{
				// A junction is no argument of the call of `.sum`, so only
				// a call of the operator threads through its values.
				sum = try runtime.call(plus, [runtime.heap.scopedRoot(total), element])
			} else {
				sum = try runtime.numericSum(runtime.heap.scopedRoot(total), element)
			}
			runtime.heap.setScopedRoot(total, to: sum)
			index += 1
		}
		return runtime.heap.scopedRoot(total)
	}

	// The values a method of all the values works on: those of a list, a
	// `Seq` produced to its end, a range, the pairs of a hash; any other
	// value is a list of itself. A lazy source is refused with `action`
	// and `what`. The result is not rooted.
	static func values(
		_ runtime: inout Runtime, _ invocant: Value, _ action: String = "list", onto what: String = "List"
	) throws(Raise) -> Value {
		let value = runtime.heap.decont(invocant)
		if runtime.heap.isList(value) && !Support.isTypeObject(runtime, value) {
			// A list with lazy elements still to come cannot give them all.
			try runtime.refuseLazy(value, action, onto: what)
			return value
		}
		if runtime.isSeq(value) || runtime.isRange(value) {
			// A lazy sequence cannot give them all either.
			try runtime.refuseLazy(value, action, onto: what)
			return try runtime.reify(value)
		}
		if runtime.heap.isHash(value) && !Support.isTypeObject(runtime, value) {
			return runtime.hashPairs(value.ref)
		}
		return runtime.makeList([value])
	}

	// `.sum`: the sum of the values.
	static func anySum(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// Asked before anything else is called, which would not see it.
		if try runtime.namedFlag("wrap", of: arguments) {
			let invocant = runtime.heap.decont(arguments[0])
			// Only integers wrap; any other array is summed as usual.
			let kind = runtime.nativeArrayKind(invocant)
			if runtime.heap.isPacked(invocant) && (kind == "int" || kind == "uint") {
				return try NativeArrays.wrappingSum(&runtime, invocant)
			}
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(try values(&runtime, arguments[0], ".sum", onto: "Seq"))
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
	// Code says how many values to leave out at the end (`headAllButLast`).
	static func anyHead(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if arguments.count > 1 {
			let count = runtime.heap.decont(arguments[1])
			if Trees.isCallable(runtime, count) {
				return try headAllButLast(&runtime, invocant, count)
			}
		}
		// The reader of a sequence, asked once: the values are read by
		// index below.
		try runtime.claimSeq(invocant)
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

	// `.head(code)`: the code is called once, with 0, and minus what it
	// gives is how many values to leave out at the end (`*-2`: two). The
	// `Seq` gives the other values as they are read: each one once the
	// values that have to follow it have been read. Leaving out none or
	// fewer gives all the values, as lazy as the source.
	static func headAllButLast(_ runtime: inout Runtime, _ invocant: Value, _ code: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let source = runtime.heap.keep(invocant)
		let answer = runtime.heap.keep(try runtime.call(code, [.int(0)]))
		let number = runtime.heap.plainInt(try NumericOperators.integer(&runtime, answer))
		let left: Int
		if number.isInt {
			let given = number.intValue
			left = given >= 0 ? 0 : (given == Int64.min ? Int.max : Int(-given))
		} else {
			left = runtime.intSign(number) < 0 ? Int.max : 0
		}
		guard left > 0, let type = runtime.findType(named: headIteratorTypeName) else {
			return try runtime.makeSeq(over: source)
		}
		let iterator = runtime.heap.keep(try runtime.makeIterator(over: source))
		let buffer = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		let object = runtime.heap.keep(.object(runtime.heap.allocate(type: type, fieldCount: HeadIteratorLayout.fieldCount)))
		runtime.heap.setField(object.ref, HeadIteratorLayout.source, iterator)
		runtime.heap.setField(object.ref, HeadIteratorLayout.buffer, buffer)
		runtime.heap.setField(object.ref, HeadIteratorLayout.start, .int(0))
		runtime.heap.setField(object.ref, HeadIteratorLayout.left, .int(Int64(left)))
		return try runtime.makeSeq(overIterator: object)
	}

	// The iterator behind `.head(code)`, a type no program can name. It
	// says nothing of being lazy, so neither does its `Seq`.
	static let headIteratorTypeName = "head iterator"

	// Registered behind everything else, so that the native functions
	// registered before keep their numbers.
	static func installHeadIterator(into runtime: inout Runtime) {
		guard let type = try? runtime.defineType(name: headIteratorTypeName, parents: [.any]) else {
			fatalError("RakuKit: the type \(headIteratorTypeName) cannot be defined")
		}
		runtime.addMethod("pull-one", to: type, headIteratorPullOne)
	}

	// `pull-one` of the iterator behind `.head(code)`: values of the source
	// are read until more than the number left out wait in the buffer;
	// then the first of them is given. `IterationEnd` once the source has
	// ended: what waits then is what is left out.
	static func headIteratorPullOne(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard let type = runtime.findType(named: headIteratorTypeName),
			invocant.isObject, runtime.heap.typeID(of: invocant) == type,
			!runtime.heap.header(of: invocant.ref).isTypeObject
		else {
			return runtime.iterationEnd
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let object = runtime.heap.keep(invocant)
		let left = Int(runtime.heap.field(object.ref, HeadIteratorLayout.left).intValue)
		var start = Int(runtime.heap.field(object.ref, HeadIteratorLayout.start).intValue)
		let pullOne = runtime.symbols.intern("pull-one")
		while runtime.heap.listCount(runtime.heap.field(object.ref, HeadIteratorLayout.buffer).ref) - start <= left {
			let source = runtime.heap.field(object.ref, HeadIteratorLayout.source)
			guard !source.isAbsent else {
				return runtime.iterationEnd
			}
			let value = try runtime.callMethod(pullOne, on: source)
			if value == runtime.iterationEnd {
				// What is left out is let go.
				let empty = runtime.makeEmptyList(type: .list)
				runtime.heap.setField(object.ref, HeadIteratorLayout.buffer, empty)
				runtime.heap.setField(object.ref, HeadIteratorLayout.source, .absent)
				runtime.heap.setField(object.ref, HeadIteratorLayout.start, .int(0))
				return runtime.iterationEnd
			}
			runtime.listPush(runtime.heap.field(object.ref, HeadIteratorLayout.buffer), value)
		}
		let buffer = runtime.heap.keep(runtime.heap.field(object.ref, HeadIteratorLayout.buffer))
		let value = runtime.heap.keep(runtime.listValue(buffer.ref, start))
		start += 1
		let count = runtime.heap.listCount(buffer.ref)
		if start >= 64 && start * 2 >= count {
			// The values given so far leave the buffer.
			let rest = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count - start))
			for index in start..<count {
				runtime.listPush(rest, runtime.listValue(buffer.ref, index))
			}
			runtime.heap.setField(object.ref, HeadIteratorLayout.buffer, rest)
			start = 0
		}
		runtime.heap.setField(object.ref, HeadIteratorLayout.start, .int(Int64(start)))
		return value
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
			if wholeOnly && runtime.reach(of: invocant) >= .lazy {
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
		let source = runtime.heap.keep(try values(&runtime, arguments[0], ".elems", onto: ""))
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
		return Support.countedSeq(&runtime, of: result)
	}

	// MARK: Combinations

	// Installed last, so that the native functions registered before keep
	// their numbers.
	static func installCombinations(into runtime: inout Runtime) {
		runtime.addMethod("combinations", to: .any, anyCombinations)
	}

	// `.combinations`: a `Seq` of the ways to choose values from the list,
	// each a list in the order of their positions; the empty choice first,
	// then the choices of one value, of two, up to all of them.
	// `.combinations(k)` makes only the choices of `k` values, none for a
	// `k` below 0 or above the count; `.combinations(range)` the choices of
	// each size in the range, clipped to `0…count`.
	static func anyCombinations(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count <= 2 else {
			throw runtime.fail(.wrongArgumentCount, "Too many positionals passed; expected 1 or 2 arguments but got \(arguments.count)")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let source = runtime.heap.keep(try values(&runtime, arguments[0], ".elems", onto: ""))
		let count = runtime.heap.listCount(source.ref)
		var smallest = 0
		var largest = count
		if arguments.count == 2 {
			(smallest, largest) = try combinationSizes(&runtime, runtime.heap.decont(arguments[1]), count)
		}
		smallest = max(smallest, 0)
		largest = min(largest, count)
		var total = 0
		if smallest <= largest {
			for size in smallest...largest {
				total += binomial(count, size, limit: permutationLimit)
				if total > permutationLimit {
					throw runtime.raise(.internalError, "More than \(permutationLimit) combinations cannot be made at once")
				}
			}
		}
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: total))
		if smallest > largest {
			return Support.countedSeq(&runtime, of: result)
		}
		for size in smallest...largest {
			// The positions of each choice, in lexicographic order.
			var positions = Array(0..<size)
			while true {
				let choice = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: size))
				for position in positions {
					runtime.listPush(choice, runtime.listValue(source.ref, position))
				}
				runtime.listPush(result, choice)
				var pivot = size - 1
				while pivot >= 0 && positions[pivot] == count - size + pivot {
					pivot -= 1
				}
				if pivot < 0 {
					break
				}
				positions[pivot] += 1
				var next = pivot + 1
				while next < size {
					positions[next] = positions[next - 1] + 1
					next += 1
				}
			}
		}
		return Support.countedSeq(&runtime, of: result)
	}

	// The smallest and the largest size `.combinations` is asked for, by an
	// integer or a range; possibly outside `0…count`, possibly empty.
	static func combinationSizes(_ runtime: inout Runtime, _ wanted: Value, _ count: Int) throws(Raise) -> (Int, Int) {
		guard runtime.isRange(wanted) else {
			let size = clippedSize(runtime, try NumericOperators.integer(&runtime, wanted), count)
			return (size, size)
		}
		if RangeMethods.hasIntegerEnds(runtime, wanted), let found = try RangeMethods.intBounds(&runtime, wanted) {
			return (clippedSize(runtime, found.0, count), clippedSize(runtime, found.1, count))
		}
		// Other ends as numbers: a lower end below 0 starts at 0, an upper
		// one beyond the count stops there; the rest is truncated.
		let flags = runtime.rangeFlags(wanted.ref)
		let low = try runtime.numify(runtime.rangeLowerEnd(wanted.ref))
		let lowNumber = runtime.heap.keep(low)
		let high = try runtime.numify(runtime.rangeUpperEnd(wanted.ref))
		let lowValue = numberValue(&runtime, lowNumber)
		let highValue = numberValue(&runtime, high)
		guard !lowValue.isNaN, !highValue.isNaN else {
			return (1, 0)
		}
		var smallest = 0
		if lowValue >= 0 {
			let start = lowValue + (flags.contains(.excludesMin) ? 1 : 0)
			smallest = start > Double(count) ? count + 1 : Int(start)
		}
		var largest = count
		if highValue <= Double(count) {
			let end = highValue - (flags.contains(.excludesMax) ? 1 : 0)
			largest = end < 0 ? -1 : Int(end)
		}
		return (smallest, largest)
	}

	// An integer as a size of a choice: one beyond the count of values, or
	// below 0, chooses nothing however far it lies, so it is cut to one past
	// either end.
	static func clippedSize(_ runtime: borrowing Runtime, _ number: Value, _ count: Int) -> Int {
		let plain = runtime.heap.plainInt(number)
		guard plain.isInt else {
			return runtime.intSign(plain) < 0 ? -1 : count + 1
		}
		return Int(max(min(plain.intValue, Int64(count) + 1), -1))
	}

	// A real number as a `Double`, for comparing range ends with counts.
	static func numberValue(_ runtime: inout Runtime, _ number: Value) -> Double {
		guard number.isNum || runtime.heap.isRational(number) || runtime.heap.isInteger(number) else {
			return Double.nan
		}
		return runtime.double(ofNumber: number)
	}

	// The number of ways to choose `k` of `n` values, or a number above
	// `limit` when it is larger.
	static func binomial(_ n: Int, _ k: Int, limit: Int) -> Int {
		let shorter = min(k, n - k)
		guard shorter >= 0 else {
			return 0
		}
		var result = 1
		var step = 0
		while step < shorter {
			// Exact at each step: the product of i consecutive numbers is
			// divisible by i!.
			let (product, overflow) = result.multipliedReportingOverflow(by: n - step)
			if overflow {
				return limit + 1
			}
			result = product / (step + 1)
			if result > limit {
				return limit + 1
			}
			step += 1
		}
		return result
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
