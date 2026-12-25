// `sort`, `reverse` and `join`: the methods that take the elements of any
// value apart and put them in a new order or a new text; the routines
// `join`, `reverse`, `head` and `tail`.

import RakuKitCore

enum ListOrdering {
	static func install(into runtime: inout Runtime) {
		// Registered on `Any`, as every value is a list of itself and a
		// hash is a list of its pairs.
		runtime.addMethod("sort", to: .any, anySort)
		runtime.addMethod("reverse", to: .any, anyReverse)
		runtime.addMethod("join", to: .any, anyJoin)
		runtime.registerRoutine("join", joinRoutine)
		runtime.declareSignature(of: "join", RoutineSignature(.optional, .rest))
	}

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installRoutineForms(into runtime: inout Runtime) {
		runtime.registerRoutine("head", headRoutine)
		runtime.declareSignature(of: "head", RoutineSignature(.anything, .rest))
		runtime.registerRoutine("reverse", reverseRoutine)
		runtime.registerRoutine("tail", tailRoutine)
		runtime.declareSignature(of: "tail", RoutineSignature(.anything, .rest))
	}

	// MARK: Routines

	// `head(n, …)`: what `.head(n)` of the values gives. The values follow
	// the single-argument rule: one that holds values, outside of a
	// container, gives them; several, or one in a container, are a list of
	// them.
	static func headRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try LateForms.delegated(&runtime, arguments, "head")
	}

	// `tail(n, …)`: what `.tail(n)` of the values gives, by the same rule
	// as `head`.
	static func tailRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try LateForms.delegated(&runtime, arguments, "tail")
	}

	// `reverse(…)`: what `.reverse` of the values gives. A single positional
	// value (a list, an array or a range) gives its elements even in a
	// container; otherwise the single-argument rule holds. Without
	// arguments there is nothing to reverse, which is a `Failure`. A `Seq`
	// given stays readable.
	static func reverseRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 0 {
			let name = "reverse()"
			throw runtime.asFailure(runtime.raise(
				.noZeroArgMeaning,
				"No zero-argument meaning for: \(name)",
				fields: [FaultField("name", .string(name))]
			))
		}
		try Support.keepSequences(&runtime, arguments)
		let reverse = runtime.symbols.intern("reverse")
		if arguments.count == 1 {
			let only = runtime.heap.decont(arguments[0])
			if runtime.heap.isDefined(only) && (runtime.heap.isList(only) || runtime.isRange(only)) {
				return try runtime.callMethod(reverse, on: only)
			}
			if !arguments[0].isContainer && runtime.heap.isIterable(only) {
				return try runtime.callMethod(reverse, on: only)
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
		let values = runtime.heap.keep(runtime.makeList(elements))
		return try runtime.callMethod(reverse, on: values)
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
	// `Order`. The result is a `Seq`; with `:k` it is the `List` of the
	// positions the elements had, in their sorted order.
	static func anySort(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// Asked before anything else is called, which would not see it.
		let positionsOnly = try runtime.namedFlag("k", of: arguments)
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
		let order: [Value]
		if arguments.count == 2 {
			order = try sortWithBlock(&runtime, items, runtime.heap.decont(arguments[1]))
		} else {
			var positions: [Value] = []
			positions.reserveCapacity(items.count)
			for index in items.indices {
				positions.append(.int(Int64(index)))
			}
			order = try mergeSort(&runtime, positions) { (runtime: inout Runtime, a: Value, b: Value) throws(Raise) -> Int in
				try compare(&runtime, items[Int(a.intValue)], items[Int(b.intValue)])
			}
		}
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: order.count))
		for position in order {
			runtime.listPush(result, positionsOnly ? position : items[Int(position.intValue)])
		}
		if positionsOnly {
			return result
		}
		return Support.countedSeq(&runtime, of: result)
	}

	// `.reverse`: the elements, last first, as a `Seq`. A list with
	// elements still to come has no last one: that is a `Failure`.
	static func anyReverse(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.heap.isShaped(invocant) {
			try ShapedForms.refuseDimensions(&runtime, invocant, "reverse")
		}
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
		// The elements in their containers, so that they can be assigned
		// to; an element of an array never assigned is the container the
		// subscript gives for it, which makes the element when assigned to.
		let elementAt = runtime.heap.isArray(source) ? runtime.findRoutine("postcircumfix:<[ ]>") : nil
		var index = count - 1
		while index >= 0 {
			var slot = runtime.heap.elementValue(source.ref, Int64(index))
			if slot.isAbsent {
				if let elementAt {
					slot = runtime.heap.keep(try runtime.callNative(elementAt, [source, .int(Int64(index))]))
				} else {
					slot = runtime.listValue(source.ref, index)
				}
			}
			runtime.listPush(result, slot)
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
	// positional one giving its elements, joined as `.join` does. Without
	// arguments the separator is empty and so is the text. A `Seq` among
	// them stays readable, unlike one `.join` is called on.
	static func joinRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 0 {
			return runtime.heap.makeStr("")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let separator = try runtime.stringify(arguments[0])
		try Support.keepSequences(&runtime, arguments, from: 1)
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
		// An instance of a class derived from `Num` holds one, without a
		// form of its own to tell it by.
		return runtime.heap.isBigInt(value) || runtime.heap.isRational(value)
			|| runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .num)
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
	// parameters gives for a pair of elements. The result is the positions
	// of the elements, as `Int` values, in their sorted order.
	static func sortWithBlock(_ runtime: inout Runtime, _ items: [Value], _ block: Value) throws(Raise) -> [Value] {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var positions: [Value] = []
		positions.reserveCapacity(items.count)
		for index in items.indices {
			positions.append(.int(Int64(index)))
		}
		let arity = runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern("count"), on: block))
		if arity.isInt && arity.intValue >= 2 {
			return try mergeSort(&runtime, positions) { (runtime: inout Runtime, a: Value, b: Value) throws(Raise) -> Int in
				let answer = try runtime.call(block, [items[Int(a.intValue)], items[Int(b.intValue)]])
				return try comparatorAnswer(&runtime, answer)
			}
		}
		// The keys are kept in a list, which roots them, beside their
		// positions; the positions are sorted by the keys.
		let keys = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: items.count))
		for item in items {
			runtime.listPush(keys, runtime.heap.decont(try runtime.call(block, [item])))
		}
		return try mergeSort(&runtime, positions) { (runtime: inout Runtime, a: Value, b: Value) throws(Raise) -> Int in
			try compare(&runtime, runtime.listValue(keys.ref, Int(a.intValue)), runtime.listValue(keys.ref, Int(b.intValue)))
		}
	}

	// What a comparator gave, as a number: an `Order` or an `Int` as it is,
	// `True` as 1 and `False` as 0 (so that `{ $^a < $^b }` puts the two
	// in the other order when it holds), anything else as its number. Only
	// the sign counts.
	static func comparatorAnswer(_ runtime: inout Runtime, _ answer: Value) throws(Raise) -> Int {
		let value = runtime.heap.decont(answer)
		if value.isBool {
			return value.boolValue ? 1 : 0
		}
		let plain = runtime.heap.plainInt(value)
		if plain.isInt {
			return plain.intValue < 0 ? -1 : (plain.intValue > 0 ? 1 : 0)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(value)
		let number = try runtime.numify(value)
		if runtime.heap.isInteger(number) {
			return runtime.intSign(number)
		}
		let real = Ordering.double(&runtime, number)
		return real < 0 ? -1 : (real > 0 ? 1 : 0)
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
					// The right element goes first only when the left one
					// is strictly greater: equal elements keep their order.
					// The left one is asked about first, so that a
					// comparator answering only true or false still decides.
					if try compare(&runtime, source[left], source[right]) > 0 {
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
