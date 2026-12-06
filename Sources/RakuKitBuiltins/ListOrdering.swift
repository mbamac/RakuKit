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
	// `value` lies in rooted memory; the result can be fresh and is not
	// rooted.
	static func elements(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Value {
		if runtime.heap.isList(value) {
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
	// original order. A comparison block is not supported yet.
	static func anySort(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count > 1 {
			throw runtime.raise(.notYetImplemented, "Sorting with a comparison block is not yet implemented.")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let source = try runtime.heap.keep(elements(&runtime, arguments[0]))
		let items = values(runtime, of: source)
		let sorted = try mergeSort(&runtime, items)
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: sorted.count))
		for element in sorted {
			runtime.listPush(result, element)
		}
		return result
	}

	// `.reverse`: the elements, last first.
	static func anyReverse(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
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
		return result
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
		let source = try runtime.heap.keep(elements(&runtime, arguments[0]))
		return try joinText(&runtime, source, separator)
	}

	// `join(separator, *@list)`: the arguments after the separator, a
	// positional one giving its elements, joined as `.join` does.
	static func joinRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let separator = try runtime.stringify(arguments[0])
		let source = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var index = 1
		while index < arguments.count {
			try ListMethods.flatten(&runtime, arguments[index], into: source)
			index += 1
		}
		return try joinText(&runtime, source, separator)
	}

	// The texts of the elements of a rooted list with the separator between
	// them.
	static func joinText(_ runtime: inout Runtime, _ source: Value, _ separator: String) throws(Raise) -> Value {
		var parts: [String] = []
		var index = 0
		// The count is read again on every turn: `.Str` of an element is a
		// method call, and it may change the list.
		while index < runtime.heap.listCount(source.ref) {
			let element = runtime.listValue(source.ref, index)
			parts.append(try runtime.stringify(element))
			index += 1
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

	/// The order of two values as `cmp` gives it: two numbers by value, two
	/// pairs by key and then by value, two lists element by element and
	/// then by length, anything else by the text of both.
	///
	/// Both values are in rooted memory.
	///
	/// - Returns: -1, 0 or 1.
	static func compare(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Int {
		let a = runtime.heap.decont(lhs)
		let b = runtime.heap.decont(rhs)
		if isNumber(runtime, a) && isNumber(runtime, b) {
			return try compareNumbers(&runtime, a, b)
		}
		if runtime.heap.isPair(a) && runtime.heap.isPair(b) {
			let leftKey = runtime.heap.pairKey(a.ref)
			let rightKey = runtime.heap.pairKey(b.ref)
			let byKey = try compare(&runtime, leftKey, rightKey)
			if byKey != 0 {
				return byKey
			}
			let leftValue = runtime.heap.pairValue(a.ref)
			let rightValue = runtime.heap.pairValue(b.ref)
			return try compare(&runtime, leftValue, rightValue)
		}
		if runtime.heap.isList(a) && runtime.heap.isList(b) {
			var index = 0
			while index < runtime.heap.listCount(a.ref) && index < runtime.heap.listCount(b.ref) {
				let left = runtime.listValue(a.ref, index)
				let right = runtime.listValue(b.ref, index)
				let order = try compare(&runtime, left, right)
				if order != 0 {
					return order
				}
				index += 1
			}
			let leftCount = runtime.heap.listCount(a.ref)
			let rightCount = runtime.heap.listCount(b.ref)
			return leftCount < rightCount ? -1 : (leftCount == rightCount ? 0 : 1)
		}
		let left = try runtime.stringify(a)
		let right = try runtime.stringify(b)
		return compareText(left, right)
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

	// A stable merge sort by `compare`, bottom up. The comparison can call
	// into Raku code, so the standard library's sort, which cannot throw
	// the interpreter's error, is not used.
	static func mergeSort(_ runtime: inout Runtime, _ items: [Value]) throws(Raise) -> [Value] {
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
