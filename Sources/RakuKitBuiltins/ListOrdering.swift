// `sort`, `reverse` and `join`: the methods that take the elements of any
// value apart and put them in a new order or a new text.

import RakuKitCore

enum ListOrdering {
	static func install(into runtime: inout Runtime) {
		// Registered on `Any`, as every value is a list of itself and a
		// hash is a list of its pairs.
		runtime.addMethod("sort", to: .any, anySort)
		runtime.addMethod("reverse", to: .any, anyReverse)
		runtime.addMethod("join", to: .any, anyJoin)
		runtime.registerRoutine("join", joinRoutine)
		runtime.declareSignature(of: "join", RoutineSignature("($, *@)", required: 1, most: nil))
	}

	// MARK: Elements

	// The elements of a value: a positional object itself, a `Seq` or a
	// `Range` as the list of all it holds, a hash as the list of its
	// pairs, anything else (a type object too) as a list of the one value.
	// Elements of a list nobody called lazy are computed here; a lazy list
	// is given as it is, for the caller to refuse or to read its front.
	// `value` lies in rooted memory; the result can be fresh and is not
	// rooted.
	static func elements(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Value {
		if runtime.heap.isList(value) {
			if runtime.reach(of: value) == .unreified {
				try runtime.refuseLazy(value, "list", onto: "List")
			}
			return value
		}
		let content = runtime.heap.decont(value)
		if runtime.isSeq(content) || runtime.isRange(content) {
			return try runtime.reify(content)
		}
		if runtime.heap.isHash(value) {
			return runtime.hashPairs(value.ref)
		}
		return runtime.makeList([value])
	}

	// The elements of a list as values, in Swift memory. They stay alive
	// as long as the list does and nothing changes it.
	static func values(_ runtime: borrowing Runtime, of list: Value) -> [Value] {
		var result: [Value] = []
		let count = runtime.heap.listCount(list.ref)
		result.reserveCapacity(count)
		var index = 0
		while index < count {
			result.append(runtime.listValue(list.ref, index))
			index += 1
		}
		return result
	}

	// MARK: Methods

	// `.sort`: the elements in the order of `cmp`, equal elements in their
	// original order. A block of one parameter gives the key each element
	// is compared by; a block of two compares two elements and returns an
	// `Order`. The result is a `Seq`.
	static func anySort(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count > 2 {
			throw runtime.fail(.wrongArgumentCount, "sort takes at most 1 argument, but got \(arguments.count - 1)")
		}
		// Elements still to come cannot be put in order.
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.reach(of: invocant) >= .lazy && (runtime.heap.isList(invocant) || runtime.isSeq(invocant)) {
			throw runtime.lazyListRefused(".sort", onto: runtime.heap.isArray(invocant) ? "Array" : "List")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let source = try runtime.heap.keep(elements(&runtime, arguments[0]))
		let items = values(runtime, of: source)
		let sorted: [Value]
		if arguments.count == 2 {
			sorted = try sortWithBlock(&runtime, items, runtime.heap.decont(arguments[1]))
		} else {
			sorted = try mergeSort(&runtime, items)
		}
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: sorted.count))
		for element in sorted {
			runtime.listPush(result, element)
		}
		return Support.countedSeq(&runtime, of: result)
	}

	// `.reverse`: the elements, last first, as a `Seq`. A list with
	// elements still to come has no last one: that is a `Failure`.
	static func anyReverse(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.heap.isList(invocant) && runtime.reach(of: invocant) >= .lazy {
			let isArray = runtime.heap.isArray(invocant)
			throw runtime.asFailure(runtime.lazyListRefused(isArray ? ".reverse" : "reverse", onto: isArray ? "Array" : "List"))
		}
		if runtime.isSeq(invocant) && runtime.isLazySource(invocant) {
			throw runtime.asFailure(runtime.lazyListRefused(".reverse", onto: "Seq"))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let source = try runtime.heap.keep(elements(&runtime, arguments[0]))
		let count = runtime.heap.listCount(source.ref)
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
		var index = count - 1
		while index >= 0 {
			runtime.listPush(result, runtime.listValue(source.ref, index))
			index -= 1
		}
		return Support.countedSeq(&runtime, of: result)
	}

	// `.join`: the texts of the elements with the separator between them;
	// no separator is the empty one.
	static func anyJoin(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count > 2 {
			throw runtime.fail(.wrongArgumentCount, "join takes at most 1 argument, but got \(arguments.count - 1)")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var separator = ""
		if arguments.count == 2 {
			separator = try runtime.stringify(arguments[1])
		}
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.isSeq(invocant) && runtime.reach(of: invocant) >= .lazy {
			// None of the values of a lazy sequence is asked for.
			return runtime.heap.makeStr("...")
		}
		let source = try runtime.heap.keep(elements(&runtime, arguments[0]))
		return try joinText(&runtime, source, separator, endless: runtime.isLazyList(source))
	}

	// `join(separator, *@list)`: the arguments after the separator, a
	// positional one giving its elements, joined as `.join` does.
	static func joinRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let separator = try runtime.stringify(arguments[0])
		let source = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var endless = false
		var index = 1
		while index < arguments.count {
			let argument = arguments[index]
			if !argument.isContainer && runtime.heap.isList(argument) && runtime.reach(of: argument) >= .lazy {
				// The elements computed so far, then the mark of those
				// still to come; nothing behind them is reached.
				try ListMethods.flattenElements(&runtime, of: argument, into: source, computedOnly: true)
				endless = true
				break
			}
			try ListMethods.flatten(&runtime, argument, into: source)
			index += 1
		}
		return try joinText(&runtime, source, separator, endless: endless)
	}

	// The texts of the elements of a rooted list with the separator between
	// them. A list with elements still to come gives those it has, then
	// `...` in the place of the others; their values are not asked for.
	static func joinText(_ runtime: inout Runtime, _ source: Value, _ separator: String, endless: Bool = false) throws(Raise) -> Value {
		var parts: [String] = []
		var index = 0
		// The count is read again on every turn: `.Str` of an element is a
		// method call, and it may change the list.
		// prefix: a lazy list gives the elements computed so far.
		while index < runtime.heap.reifiedCount(source.ref) {
			let element = runtime.listValue(source.ref, index)
			parts.append(try runtime.stringify(element))
			index += 1
		}
		if endless {
			parts.append("...")
		}
		return runtime.heap.makeStr(parts.joined(separator: separator))
	}

	// MARK: Order

	/// Compares two strings by code point, which is what `cmp` does for
	/// strings.
	///
	/// - Returns: -1, 0 or 1 as `lhs` is before, the same as or after `rhs`.
	static func compareText(_ lhs: String, _ rhs: String) -> Int {
		if lhs == rhs {
			return 0
		}
		return lhs.unicodeScalars.lexicographicallyPrecedes(rhs.unicodeScalars) ? -1 : 1
	}

	// Whether `cmp` compares a value as a number: a number, a `Bool`, or an
	// allomorph, which is a string and a number at once.
	static func isNumber(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		if value.isInt || value.isNum || value.isNativeInt || value.isNativeNum || value.isBool {
			return true
		}
		guard value.isObject, !Support.isTypeObject(runtime, value) else {
			return false
		}
		if runtime.heap.isStr(value) {
			let type = runtime.heap.typeID(of: value)
			return type != .str && (runtime.types.isSubtype(type, of: .int) || runtime.types.isSubtype(type, of: .num) || runtime.types.isSubtype(type, of: .rat))
		}
		return runtime.heap.isBigInt(value) || runtime.heap.isRational(value)
	}

	/// The order of two values as `cmp` gives it (``Ordering/compare(_:_:_:)``).
	///
	/// Both values are in rooted memory.
	///
	/// - Returns: -1, 0 or 1.
	static func compare(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Int {
		try Ordering.compare(&runtime, lhs, rhs)
	}

	// Two numbers of any kind. A NaN is neither less nor greater than
	// anything, so it compares as equal to everything here.
	static func compareNumbers(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Int {
		switch try runtime.numericOperands(lhs, rhs) {
		case .ints(let left, let right):
			return left < right ? -1 : (left == right ? 0 : 1)
		case .integers(let left, let right):
			return runtime.intCompare(left, right)
		case .nums(let left, let right):
			return left < right ? -1 : (left > right ? 1 : 0)
		case .rationals(let left, let right):
			// Both are rooted by the operands they came from, or are
			// numbers that need no root. The denominators are positive, so
			// the cross products order the fractions.
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			runtime.heap.protect(left)
			runtime.heap.protect(right)
			let x = runtime.rationalParts(of: left)
			let y = runtime.rationalParts(of: right)
			let crossLeft = try runtime.intMultiply(x.numerator, y.denominator)
			runtime.heap.protect(crossLeft)
			let crossRight = try runtime.intMultiply(y.numerator, x.denominator)
			return runtime.intCompare(crossLeft, crossRight)
		}
	}

	// Sorting with a block: by the keys a block of one parameter gives,
	// computed once for each element, or by the `Order` a block of two
	// parameters gives for a pair of elements.
	static func sortWithBlock(_ runtime: inout Runtime, _ items: [Value], _ block: Value) throws(Raise) -> [Value] {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let arity = runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern("count"), on: block))
		if arity.isInt && arity.intValue >= 2 {
			return try mergeSort(&runtime, items) { (runtime: inout Runtime, a: Value, b: Value) throws(Raise) -> Int in
				let answer = runtime.heap.decont(try runtime.call(block, [a, b]))
				return Int(Ordering.number(runtime, answer))
			}
		}
		// The keys are kept in a list, which roots them, beside their
		// positions; the positions are sorted by the keys.
		let keys = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: items.count))
		var positions: [Value] = []
		for (index, item) in items.enumerated() {
			runtime.listPush(keys, runtime.heap.decont(try runtime.call(block, [item])))
			positions.append(.int(Int64(index)))
		}
		let order = try mergeSort(&runtime, positions) { (runtime: inout Runtime, a: Value, b: Value) throws(Raise) -> Int in
			try compare(&runtime, runtime.listValue(keys.ref, Int(a.intValue)), runtime.listValue(keys.ref, Int(b.intValue)))
		}
		return order.map { items[Int($0.intValue)] }
	}

	// A stable merge sort, bottom up, by `compare` unless another order is
	// given. The comparison can call into Raku code, so the standard
	// library's sort, which cannot throw the interpreter's error, is not
	// used.
	static func mergeSort(
		_ runtime: inout Runtime,
		_ items: [Value],
		by compare: (inout Runtime, Value, Value) throws(Raise) -> Int = ListOrdering.compare
	) throws(Raise) -> [Value] {
		var source = items
		var target = items
		var width = 1
		while width < source.count {
			var start = 0
			while start < source.count {
				let middle = min(start + width, source.count)
				let end = min(start + 2 * width, source.count)
				var left = start
				var right = middle
				var out = start
				while left < middle && right < end {
					// The right element goes first only when it is
					// strictly less: equal elements keep their order.
					if try compare(&runtime, source[right], source[left]) < 0 {
						target[out] = source[right]
						right += 1
					} else {
						target[out] = source[left]
						left += 1
					}
					out += 1
				}
				while left < middle {
					target[out] = source[left]
					left += 1
					out += 1
				}
				while right < end {
					target[out] = source[right]
					right += 1
					out += 1
				}
				start += 2 * width
			}
			swap(&source, &target)
			width *= 2
		}
		return source
	}
}
