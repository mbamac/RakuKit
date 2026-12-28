// Methods of `Range` beyond its text forms: what it says about its ends,
// its number, indices, sum and random values, its reverse, smartmatching against
// it, and `Range.new`; also `.Range` of the number types. Arithmetic on a
// range is in the core.

import RakuKitCore

extension ExceptionName {
	/// `X::Range::Rand::InvalidEndpoints`: `.rand` of a range that has no
	/// number to choose.
	static let rangeRandInvalidEndpoints = ExceptionName("X::Range::Rand::InvalidEndpoints")
}

enum RangeMethods {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("new", to: .range, rangeNew)
		runtime.addMethod("excludes-min", to: .range, excludesMin)
		runtime.addMethod("excludes-max", to: .range, excludesMax)
		runtime.addMethod("infinite", to: .range, infinite)
		runtime.addMethod("is-int", to: .range, isInt)
		runtime.addMethod("bounds", to: .range, bounds)
		runtime.addMethod("int-bounds", to: .range, intBoundsMethod)
		runtime.addMethod("minmax", to: .range, minmax)
		runtime.addMethod("Numeric", to: .range, numeric)
		runtime.addMethod("sum", to: .range, sum)
		runtime.addMethod("pick", to: .range, pick)
		runtime.addMethod("roll", to: .range, roll)
		runtime.addMethod("reverse", to: .range, reverse)
		runtime.addMethod("ACCEPTS", to: .range, accepts)
		runtime.addMethod("elems", to: .range, elems)
	}

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installKeys(into runtime: inout Runtime) {
		runtime.addMethod("keys", to: .range, keys)
	}

	// `.keys`: the indices of the values, a `Seq` over the range `0..^n`
	// for the `n` values counted without walking them, so its iterator
	// can tell how many are left; for a range without an end, over `0..*`,
	// lazy. The type object has none, as for any other value.
	static func keys(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isRange(invocant) else {
			return runtime.makeEmptyList(type: .list)
		}
		if runtime.isInfiniteRange(invocant.ref) {
			return try runtime.makeSeq(over: runtime.makeRange(min: 0, max: nil))
		}
		let count = try runtime.rangeCount(invocant)
		return try runtime.makeSeq(over: runtime.makeRange(from: .int(0), to: count, flags: .excludesMax))
	}

	// `.elems`: the number of values. A range without an end has none it
	// could give: the answer is a failure, which throws when it is used.
	static func elems(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if Support.isTypeObject(runtime, runtime.heap.decont(arguments[0])) {
			// A type object is one value, as for every other type.
			return .int(1)
		}
		let invocant = try range(&runtime, arguments, "elems")
		if runtime.isInfiniteRange(invocant.ref) {
			throw runtime.asFailure(
				runtime.raise(
					ExceptionName("X::Cannot::Lazy"),
					"Cannot .elems a lazy list",
					fields: [FaultField("action", .string(".elems"))]
				)
			)
		}
		return try runtime.rangeCount(invocant)
	}

	// The range an invocant is, or the failure of a method that needs one.
	static func range(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isRange(invocant) else {
			throw Support.typeObjectInvocant(&runtime, method, "Range", invocant)
		}
		return invocant
	}

	// Whether both ends are integers of either form.
	static func hasIntegerEnds(_ runtime: borrowing Runtime, _ range: Value) -> Bool {
		runtime.heap.isInteger(runtime.rangeLowerEnd(range.ref)) && runtime.heap.isInteger(runtime.rangeUpperEnd(range.ref))
	}

	// Whether a value is a number a range compares numerically: a real
	// number, `Inf` and `NaN` included.
	static func isNumber(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		value.isNum || runtime.isRealNumber(value)
	}

	// MARK: Construction

	// `Range.new(min, max, :excludes-min, :excludes-max)`: the range the
	// operators make of the two ends.
	static func rangeNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 3 else {
			throw runtime.raise(.notYetImplemented, "The default constructor of Range not yet implemented. Sorry.")
		}
		var flags: RangeFlags = []
		if try runtime.namedFlag("excludes-min", of: arguments) {
			flags.insert(.excludesMin)
		}
		if try runtime.namedFlag("excludes-max", of: arguments) {
			flags.insert(.excludesMax)
		}
		return try Support.asInstance(&runtime, runtime.makeRange(from: arguments[1], to: arguments[2], flags: flags), of: arguments[0])
	}

	// MARK: The ends

	static func excludesMin(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try range(&runtime, arguments, "excludes-min")
		return .bool(runtime.rangeFlags(invocant.ref).contains(.excludesMin))
	}

	static func excludesMax(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try range(&runtime, arguments, "excludes-max")
		return .bool(runtime.rangeFlags(invocant.ref).contains(.excludesMax))
	}

	static func infinite(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try range(&runtime, arguments, "infinite")
		return .bool(runtime.isInfiniteRange(invocant.ref))
	}

	// `.is-int`: whether both ends are integers.
	static func isInt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try range(&runtime, arguments, "is-int")
		return .bool(hasIntegerEnds(runtime, invocant))
	}

	// `.bounds`: the two ends, as a list.
	static func bounds(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try range(&runtime, arguments, "bounds")
		return runtime.makeList([runtime.rangeLowerEnd(invocant.ref), runtime.rangeUpperEnd(invocant.ref)])
	}

	/// The first and the last integer a range covers: for ends that are
	/// integers, the ends with the ones left out taken off; for a lower end
	/// that is a whole number and a finite real upper end, the floors of
	/// the two. `nil` when there are no such bounds.
	///
	/// The two values can be fresh; the caller roots them.
	static func intBounds(_ runtime: inout Runtime, _ range: Value) throws(Raise) -> (Value, Value)? {
		let flags = runtime.rangeFlags(range.ref)
		let min = runtime.rangeLowerEnd(range.ref)
		let max = runtime.rangeUpperEnd(range.ref)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if hasIntegerEnds(runtime, range) {
			let from = runtime.heap.keep(flags.contains(.excludesMin) ? runtime.intAdd(min, .int(1)) : min)
			let to = flags.contains(.excludesMax) ? runtime.intSubtract(max, .int(1)) : max
			return (from, to)
		}
		guard let lowFloor = try floor(&runtime, min), let highFloor = try floor(&runtime, max) else {
			return nil
		}
		runtime.heap.protect(lowFloor)
		runtime.heap.protect(highFloor)
		guard try runtime.rangeOrder(lowFloor, min) == 0 else {
			return nil
		}
		let from = runtime.heap.keep(flags.contains(.excludesMin) ? runtime.intAdd(lowFloor, .int(1)) : lowFloor)
		var to = highFloor
		if flags.contains(.excludesMax), try runtime.rangeOrder(highFloor, max) == 0 {
			to = runtime.intSubtract(highFloor, .int(1))
		}
		return (from, to)
	}

	/// The largest integer not above a real number, as an `Int` of either
	/// form; `nil` for anything else, an infinity and `NaN` included.
	static func floor(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Value? {
		if runtime.heap.isInteger(value) {
			return value
		}
		if value.isNum {
			guard value.numValue.isFinite else {
				return nil
			}
			return runtime.intFromNum(value.numValue.rounded(.down))
		}
		if runtime.heap.isRational(value) {
			let parts = runtime.rationalParts(of: value)
			if runtime.intIsZero(parts.denominator) {
				return nil
			}
			return runtime.intFloorDivide(parts.numerator, parts.denominator)
		}
		guard runtime.isRealNumber(value) else {
			return nil
		}
		let number = try runtime.numify(value)
		if number.isInt || number.isNum || runtime.heap.isBigInt(number) || runtime.heap.isRational(number) {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			return try floor(&runtime, runtime.heap.keep(number))
		}
		return nil
	}

	// `.int-bounds`: the first and the last integer, as a list; a failure
	// when the range has none.
	static func intBoundsMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try range(&runtime, arguments, "int-bounds")
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		guard let found = try intBounds(&runtime, invocant) else {
			throw runtime.asFailure(runtime.raise(.adHoc, "Cannot determine integer bounds"))
		}
		let (from, to) = found
		runtime.heap.protect(from)
		runtime.heap.protect(to)
		return runtime.makeList([from, to])
	}

	// `.minmax`: the first and the last integer of a range of integers,
	// the two ends of any other; a failure for such a range that leaves
	// an end out. With a function to compare by, given positionally or as
	// `:by`, the ends say nothing and the values are looked at.
	static func minmax(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count > 1 || !runtime.namedArgument("by", of: arguments).isAbsent {
			return try Ordering.anyMinmax(&runtime, arguments)
		}
		let invocant = try range(&runtime, arguments, "minmax")
		if hasIntegerEnds(runtime, invocant) {
			return try intBoundsMethod(&runtime, arguments)
		}
		if !runtime.rangeFlags(invocant.ref).isEmpty {
			throw runtime.asFailure(runtime.raise(.adHoc, "Cannot return minmax on Range with excluded ends"))
		}
		return runtime.makeList([runtime.rangeLowerEnd(invocant.ref), runtime.rangeUpperEnd(invocant.ref)])
	}

	// MARK: Numbers

	// `.Numeric`: the number of values. A range of reals that is not one of
	// integers counts the steps of one that fit between its ends without
	// walking them; a range without an end has `Inf` of them.
	static func numeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if !runtime.heap.isDefined(runtime.heap.decont(arguments[0])) {
			// The type object is a value without a number, as for `Mu`.
			return try Numification.muNumeric(&runtime, arguments)
		}
		let invocant = try range(&runtime, arguments, "Numeric")
		if let count = try Support.ownCount(&runtime, invocant) {
			// A class derived from `Range` says itself how many it has.
			return count
		}
		let min = runtime.rangeLowerEnd(invocant.ref)
		let max = runtime.rangeUpperEnd(invocant.ref)
		if hasIntegerEnds(runtime, invocant) || !(isNumber(runtime, min) && isNumber(runtime, max)) {
			return try runtime.rangeCount(invocant)
		}
		if try runtime.rangeOrder(min, max) > 0 {
			return .int(0)
		}
		if runtime.isInfiniteRange(invocant.ref) {
			return .num(.infinity)
		}
		let flags = runtime.rangeFlags(invocant.ref)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var difference = runtime.heap.keep(try runtime.numericDifference(max, min))
		if flags.contains(.excludesMin) {
			difference = runtime.heap.keep(try runtime.numericDifference(difference, .int(1)))
		}
		if try runtime.rangeOrder(difference, .int(0)) < 0 {
			difference = .int(0)
		}
		guard let whole = try floor(&runtime, difference) else {
			return .num(.nan)
		}
		runtime.heap.protect(whole)
		var count = runtime.heap.keep(runtime.intAdd(whole, .int(1)))
		if flags.contains(.excludesMax), try runtime.rangeOrder(whole, difference) == 0 {
			count = runtime.intSubtract(count, .int(1))
		}
		return count
	}

	// `.sum`: the sum of the values. The integers of a range are summed
	// without walking them; a range without an end sums to an infinity, or
	// to `NaN` without both.
	static func sum(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try range(&runtime, arguments, "sum")
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if let found = try intBounds(&runtime, invocant) {
			let (from, to) = found
			runtime.heap.protect(from)
			runtime.heap.protect(to)
			let span = runtime.heap.keep(runtime.intAdd(runtime.heap.keep(runtime.intSubtract(to, from)), .int(1)))
			if runtime.intSign(span) <= 0 {
				return .int(0)
			}
			let ends = runtime.heap.keep(runtime.intAdd(from, to))
			let product = runtime.heap.keep(try runtime.intMultiply(ends, span))
			return runtime.intFloorDivide(product, .int(2))
		}
		let min = runtime.rangeLowerEnd(invocant.ref)
		let max = runtime.rangeUpperEnd(invocant.ref)
		let noLower = min.isNum && min.numValue == -.infinity
		let noUpper = max.isNum && max.numValue == .infinity
		if noLower {
			return .num(noUpper ? .nan : -.infinity)
		}
		if noUpper {
			return .num(.infinity)
		}
		let list = runtime.heap.keep(try runtime.reify(invocant))
		return try ListAggregates.sumOf(&runtime, list)
	}

	// MARK: Random values

	/// The routine of the prelude that makes the lazy sequence without end
	/// of `.roll(*)`: one argument, what to call `.roll` on.
	static let endlessRollRoutineName = "ROLL-ENDLESS"

	// `.roll`: one value at random, `Nil` for an empty range; `.roll(n)`:
	// a sequence of n of them, each chosen anew; `.roll(*)` without end.
	static func roll(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try range(&runtime, arguments, "roll")
		try refuseEndless(&runtime, invocant, ".roll from")
		if arguments.count < 2 {
			return try oneAtRandom(&runtime, invocant)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let wanted = runtime.heap.decont(arguments[1])
		if runtime.heap.isInvocable(wanted) || runtime.heap.isDispatcher(wanted) || TypeAndEquivalence.isHyperWhatever(&runtime, wanted) {
			throw Support.noMatch(
				&runtime, "roll", arguments,
				signatures: ["(Range:D $:: Whatever, *%_)", "(Range:D $:: *%_)", "(Range $:: Int(Cool) $todo, *%_)"])
		}
		if asksForAll(runtime, wanted) {
			// Values without end come from the prelude, one `.roll` each
			// time the sequence is asked for one.
			guard let producer = runtime.exportedRoutine(named: endlessRollRoutineName, ofModule: Repetition.coreModuleName) else {
				throw runtime.raise(.notYetImplemented, "roll(*) of a Range not yet implemented. Sorry.")
			}
			return try runtime.call(producer, [invocant])
		}
		let count = try repetitions(&runtime, wanted)
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var made = 0
		while made < count {
			let value = try oneAtRandom(&runtime, invocant)
			if value == runtime.nilValue {
				break
			}
			runtime.listPush(result, value)
			made += 1
		}
		return runtime.makeSeq(of: result)
	}

	// The failure of choosing from a range without an end, which has no
	// value it could choose fairly.
	static func refuseEndless(_ runtime: inout Runtime, _ range: Value, _ action: String) throws(Raise) {
		guard runtime.isInfiniteRange(range.ref) else {
			return
		}
		throw runtime.asFailure(
			runtime.raise(
				ExceptionName("X::Cannot::Lazy"),
				"Cannot \(action) a lazy list",
				fields: [FaultField("action", .string(action)), FaultField("what", .string("Range"))]
			)
		)
	}

	// Whether a number of values asked for is `*` or `Inf`.
	static func asksForAll(_ runtime: borrowing Runtime, _ wanted: Value) -> Bool {
		if wanted.isNum {
			return wanted.numValue == .infinity
		}
		return wanted.isObject && runtime.heap.typeID(of: wanted) == .whatever
	}

	// `.pick`: one value at random; `.pick(n)`: n different ones;
	// `.pick(*)`: all of them, in an order chosen at random; `.pick(**)`:
	// all of them over and over. Code is given the number of values and
	// tells how many to pick.
	static func pick(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try range(&runtime, arguments, "pick")
		try refuseEndless(&runtime, invocant, ".pick from")
		if arguments.count < 2 {
			return try oneAtRandom(&runtime, invocant)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var wanted = runtime.heap.decont(arguments[1])
		if TypeAndEquivalence.isHyperWhatever(&runtime, wanted) {
			let values = runtime.heap.keep(try runtime.reify(invocant))
			return try runtime.callMethod(runtime.symbols.intern("pick"), on: values, [wanted])
		}
		if runtime.heap.isInvocable(wanted) || runtime.heap.isDispatcher(wanted) {
			let count = runtime.heap.keep(try runtime.rangeCount(invocant))
			wanted = runtime.heap.keep(runtime.heap.decont(try runtime.call(wanted, [count])))
		}
		let all = asksForAll(runtime, wanted)
		var count = Int.max
		if !all {
			count = try repetitions(&runtime, wanted)
		}
		if count <= 0 {
			return runtime.makeSeq(of: runtime.heap.keep(runtime.makeEmptyList(type: .list)))
		}
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var machineSized = false
		if runtime.isIntegerRange(invocant.ref), let last = runtime.rangeLast(invocant.ref) {
			let first = runtime.rangeFirst(invocant.ref)
			let (difference, overflow) = last.subtractingReportingOverflow(first)
			machineSized = !overflow && difference < Int64.max
			let size = last < first ? 0 : difference + 1
			if machineSized && size > 0 && Int64(count) < size / 3 {
				// Few of many: chosen one by one, without listing the range.
				var chosen = Set<Int64>()
				while chosen.count < count {
					let number = first + Int64(runtime.randomBelow(UInt64(size)))
					if chosen.insert(number).inserted {
						runtime.listPush(result, .int(number))
					}
				}
				return runtime.makeSeq(of: result)
			}
		}
		if !machineSized, !all, hasIntegerEnds(runtime, invocant), let found = try intBounds(&runtime, invocant) {
			// Few of a number of values no machine integer holds: offsets
			// at random, told apart by their digits.
			let (from, to) = found
			runtime.heap.protect(from)
			runtime.heap.protect(to)
			let span = runtime.heap.keep(runtime.intAdd(runtime.heap.keep(runtime.intSubtract(to, from)), .int(1)))
			let third = runtime.heap.keep(runtime.intFloorDivide(span, .int(3)))
			if runtime.intSign(span) > 0 && runtime.intCompare(.int(Int64(count)), third) < 0 {
				var chosen = Set<String>()
				while chosen.count < count {
					let step = runtime.heap.openScope()
					let offset = runtime.heap.keep(try randomBelow(&runtime, span))
					let number = runtime.heap.keep(runtime.intAdd(from, offset))
					if chosen.insert(runtime.intDecimalString(number)).inserted {
						runtime.listPush(result, number)
					}
					runtime.heap.closeScope(step)
				}
				return runtime.makeSeq(of: result)
			}
		}
		let list = runtime.heap.keep(try runtime.reify(invocant))
		var order = Array(0..<runtime.heap.listCount(list.ref))
		// A shuffle that stops when enough are chosen.
		var position = 0
		while position < min(count, order.count) {
			let other = position + Int(runtime.randomBelow(UInt64(order.count - position)))
			order.swapAt(position, other)
			runtime.listPush(result, runtime.listValue(list.ref, order[position]))
			position += 1
		}
		return runtime.makeSeq(of: result)
	}

	// A number of values asked for, at least 0.
	static func repetitions(_ runtime: inout Runtime, _ wanted: Value) throws(Raise) -> Int {
		let number = try NumericOperators.integer(&runtime, wanted)
		let plain = runtime.heap.plainInt(number)
		guard plain.isInt else {
			return runtime.intSign(plain) < 0 ? 0 : Int.max
		}
		return Int(max(plain.intValue, 0))
	}

	// One value at random of a range with an end; `Nil` when it has none.
	static func oneAtRandom(_ runtime: inout Runtime, _ range: Value) throws(Raise) -> Value {
		if runtime.isIntegerRange(range.ref), let last = runtime.rangeLast(range.ref) {
			let first = runtime.rangeFirst(range.ref)
			guard last >= first else {
				return runtime.nilValue
			}
			let (span, overflow) = last.subtractingReportingOverflow(first)
			if !overflow {
				// The span is below the largest `Int64`.
				return .int(first + Int64(runtime.randomBelow(UInt64(span) + 1)))
			}
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if hasIntegerEnds(runtime, range), let found = try intBounds(&runtime, range) {
			// Ends of any size: an offset at random, without listing the
			// range.
			let (from, to) = found
			runtime.heap.protect(from)
			runtime.heap.protect(to)
			let span = runtime.heap.keep(runtime.intAdd(runtime.heap.keep(runtime.intSubtract(to, from)), .int(1)))
			guard runtime.intSign(span) > 0 else {
				return runtime.nilValue
			}
			let offset = runtime.heap.keep(try randomBelow(&runtime, span))
			return runtime.intAdd(from, offset)
		}
		let list = runtime.heap.keep(try runtime.reify(range))
		let count = runtime.heap.listCount(list.ref)
		guard count > 0 else {
			return runtime.nilValue
		}
		return runtime.listValue(list.ref, Int(runtime.randomBelow(UInt64(count))))
	}

	// Installed last, so that the native functions registered before keep
	// their numbers.
	static func installRandAndTypeRanges(into runtime: inout Runtime) {
		runtime.defineExceptionType(.rangeRandInvalidEndpoints)
		runtime.addMethod("rand", to: .range, rangeRand)
		runtime.addMethod("Range", to: .int) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try typeRange(&runtime, arguments, "Int")
		}
		runtime.addMethod("Range", to: .num) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try typeRange(&runtime, arguments, "Num")
		}
		for (type, name) in [(TypeID.rat, "Rat"), (TypeID.fatRat, "FatRat")] {
			runtime.addMethod("Range", to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try typeRange(&runtime, arguments, name)
			}
		}
	}

	// Installed last, in the place of the methods of the core, which know
	// no adverbs.
	static func installEndAdverbs(into runtime: inout Runtime) {
		runtime.addMethod("min", to: .range) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try end(&runtime, runtime.heap.decont(arguments[0]), wanted: -1, arguments)
		}
		runtime.addMethod("max", to: .range) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try end(&runtime, runtime.heap.decont(arguments[0]), wanted: 1, arguments)
		}
	}

	// `.min` and `.max` of a range (`wanted` below or above 0): the end as
	// written, `Inf` for one without an upper end. `:k` gives the index of
	// the end instead (0, or the last index, `Inf` when there is none),
	// `:kv` both, `:p` both as a pair; of the three the first present
	// decides, and a false one gives the end. Without them `:by` asks for
	// the extreme of the values; code to compare by is not taken
	// positionally. The routines `min` and `max` of a range alone hand
	// their arguments on, adverbs included.
	static func end(_ runtime: inout Runtime, _ range: Value, wanted: Int, _ arguments: Arguments) throws(Raise) -> Value {
		guard runtime.isRange(range) else {
			return runtime.nilValue
		}
		if arguments.count > 1 {
			let forms = ["", ":$k!, ", ":$kv!, ", ":$p!, ", ":&by!, "]
			throw Support.noMatch(&runtime, wanted < 0 ? "min" : "max", arguments, signatures: forms.map { "(Range $:: \($0)*%_)" })
		}
		let value = wanted < 0 ? runtime.rangeLowerEnd(range.ref) : runtime.rangeUpperEnd(range.ref)
		var form = ""
		for name in ["k", "kv", "p"] where !runtime.namedArgument(name, of: arguments).isAbsent {
			form = name
			break
		}
		if form.isEmpty, !runtime.namedArgument("by", of: arguments).isAbsent {
			return try Ordering.methodExtreme(&runtime, arguments, wanted: wanted)
		}
		guard !form.isEmpty, try runtime.namedFlag(form, of: arguments) else {
			return value
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(range)
		let index = runtime.heap.keep(try wanted < 0 ? .int(0) : lastIndex(&runtime, range))
		switch form {
		case "k":
			return index
		case "kv":
			return runtime.makeList([index, value])
		default:
			return runtime.makePair(key: index, value: value)
		}
	}

	// The last index of a range, `Inf` when it cannot be counted.
	static func lastIndex(_ runtime: inout Runtime, _ range: Value) throws(Raise) -> Value {
		if runtime.isInfiniteRange(range.ref) {
			return .num(.infinity)
		}
		do {
			let count = runtime.heap.plainInt(try runtime.rangeCount(range))
			guard runtime.heap.isInteger(count) else {
				return .num(.infinity)
			}
			return runtime.intSubtract(count, .int(1))
		} catch {
			if Support.mustPassOn(runtime) {
				throw error
			}
			// What cannot be counted has no last index to give.
			_ = runtime.takeFault()
			return .num(.infinity)
		}
	}

	// `Int.Range`, `Num.Range`, `Rat.Range`, `FatRat.Range`: the values a
	// type object of a number type stands for. `Int` has no end on either
	// side and takes neither infinity, `UInt` starts at 0; the others run
	// from `-Inf` to `Inf`. An instance has no such method.
	static func typeRange(_ runtime: inout Runtime, _ arguments: Arguments, _ declaring: String) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let name = runtime.typeName(of: invocant)
		guard Support.isTypeObject(runtime, invocant) else {
			throw runtime.raise(
				.invalidConcreteness,
				Support.wrapWords(
					"Invocant of method 'Range' must be a type object of type '\(declaring)', not an object instance of type '\(name)'.  Did you forget a 'multi'?"))
		}
		if declaring != "Int" {
			return try runtime.makeRange(from: .num(-.infinity), to: .num(.infinity), flags: [])
		}
		if name == "UInt" {
			return try runtime.makeRange(from: .int(0), to: .num(.infinity), flags: [.excludesMax])
		}
		return try runtime.makeRange(from: .num(-.infinity), to: .num(.infinity), flags: [.excludesMin, .excludesMax])
	}

	// `.rand` of a range: a `Num` at random between the ends, never one an
	// end leaves out. Only a range of real numbers has one, and only when
	// its ends are finite and further apart than 1e-15; anything else is a
	// failure.
	static func rangeRand(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try range(&runtime, arguments, "rand")
		let min = runtime.rangeLowerEnd(invocant.ref)
		let max = runtime.rangeUpperEnd(invocant.ref)
		guard (min.isNum || runtime.isRealNumber(min)) && (max.isNum || runtime.isRealNumber(max)) else {
			throw runtime.asFailure(runtime.raise(.adHoc, "Can only get a random value on Real values, did you mean .pick?"))
		}
		let low = runtime.double(ofNumber: try runtime.numify(min))
		let high = runtime.double(ofNumber: try runtime.numify(max))
		var problem: String?
		if low > high {
			let lowText = try runtime.stringify(min)
			let highText = try runtime.stringify(max)
			problem = "Impossible to get a random number from range containing no values.\n"
				+ "The sequence (...) operator supports descension between \(lowText) and \(highText),\n"
				+ "but for a random number between \(lowText) and \(highText), (\(highText)..\(lowText)).rand is\n"
				+ "likely to be functionally equivalent to what was meant by (\(lowText)..\(highText)).rand"
		} else if low == high {
			problem = "Impossible to generate random numbers for a range where endpoints are equal"
		} else if high - low < 1e-15 {
			problem = "Currently unable to generate random numbers for a range where endpoints are within 1e-15 of each other"
		} else if low.isNaN || high.isNaN {
			problem = "Impossible to get a random from a range with a NaN endpoint"
		} else if low.isInfinite || high.isInfinite {
			problem = "Impossible to get a random number from an infinite range"
		}
		if let problem {
			throw runtime.asFailure(runtime.raise(.rangeRandInvalidEndpoints, problem))
		}
		let flags = runtime.rangeFlags(invocant.ref)
		let span = high - low
		var value: Double
		repeat {
			value = low + runtime.randomUnit() * span
		} while (flags.contains(.excludesMin) && value == low) || (flags.contains(.excludesMax) && value == high)
		return .num(value)
	}

	// A random integer from 0 up to, not including, a positive bound of
	// any size. Below a bound that fits a machine integer it is exact;
	// above, 64 bits more are drawn than the bound has, which leaves the
	// bias of the remainder below one part in 2^64.
	static func randomBelow(_ runtime: inout Runtime, _ bound: Value) throws(Raise) -> Value {
		let plain = runtime.heap.plainInt(bound)
		if plain.isInt {
			return .int(Int64(runtime.randomBelow(UInt64(plain.intValue))))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(bound)
		let target = runtime.heap.keep(try runtime.intShiftLeft(bound, .int(64)))
		var drawn: Value = .int(0)
		var reach: Value = .int(1)
		while runtime.intCompare(reach, target) < 0 {
			// 62 bits at a time: a chunk is a small `Int` and never negative.
			let chunk = Value.int(Int64(runtime.randomBits() >> 2))
			let shifted = runtime.heap.keep(try runtime.intShiftLeft(drawn, .int(62)))
			drawn = runtime.heap.keep(runtime.intAdd(shifted, chunk))
			reach = runtime.heap.keep(try runtime.intShiftLeft(reach, .int(62)))
		}
		return runtime.intFloorRemainder(drawn, bound)
	}

	// MARK: Order

	// `.reverse`: a sequence of the values from the last to the first; a
	// failure for a range without an end.
	static func reverse(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try range(&runtime, arguments, "reverse")
		if runtime.isInfiniteRange(invocant.ref) {
			throw runtime.asFailure(
				runtime.raise(
					ExceptionName("X::Cannot::Lazy"),
					"Cannot .reverse a lazy list",
					fields: [FaultField("action", .string(".reverse")), FaultField("what", .string(""))]
				)
			)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(try runtime.reify(invocant))
		let count = runtime.heap.listCount(list.ref)
		let reversed = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
		var index = count - 1
		while index >= 0 {
			runtime.listPush(reversed, runtime.listValue(list.ref, index))
			index -= 1
		}
		// The numbers of a range of integers are counted, as forwards.
		if hasIntegerEnds(runtime, invocant) {
			return Support.countedSeq(&runtime, of: reversed)
		}
		return runtime.makeSeq(of: reversed)
	}

	// MARK: Smartmatch

	// `.ACCEPTS(topic)`: whether the topic lies in the range. An integer
	// against integer ends compares as integers; against ends that are both
	// numbers, the topic is taken as a number, and one that is none lies
	// outside. Against other ends the topic is ordered with `cmp`. A range
	// as the topic lies in the range when both its ends do, with what they
	// leave out. A type object lies in no range.
	static func accepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try TypeAndEquivalence.typeAccepts(&runtime, invocant, arguments[1])
		}
		let topic = runtime.heap.decont(arguments[1])
		if Support.isTypeObject(runtime, topic) {
			return .bool(false)
		}
		if runtime.isRange(topic) {
			return .bool(try rangeAcceptsRange(&runtime, invocant, topic))
		}
		let flags = runtime.rangeFlags(invocant.ref)
		let min = runtime.rangeLowerEnd(invocant.ref)
		let max = runtime.rangeUpperEnd(invocant.ref)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var subject = topic
		if isNumber(runtime, min) && isNumber(runtime, max) {
			let isCool = runtime.types.isSubtype(runtime.heap.typeID(of: topic), of: .cool)
			if isCool && !isNumber(runtime, topic) {
				// What cannot be a number lies outside a range of numbers.
				do {
					subject = runtime.heap.keep(try runtime.numify(topic))
				} catch {
					if Support.mustPassOn(runtime) {
						throw error
					}
					if runtime.takeFailure() == nil {
						_ = runtime.takeFault()
					}
					return .bool(false)
				}
			}
		}
		let fromBelow = try runtime.rangeOrder(subject, min)
		if flags.contains(.excludesMin) ? fromBelow <= 0 : fromBelow < 0 {
			return .bool(false)
		}
		let fromAbove = try runtime.rangeOrder(subject, max)
		return .bool(flags.contains(.excludesMax) ? fromAbove < 0 : fromAbove <= 0)
	}

	// Whether every value of one range lies in another, as far as their
	// ends tell. The ends of the inner range are taken as numbers when the
	// lower end of the outer one is a number (an end that is none lies
	// outside), and as text, compared by code point, otherwise.
	static func rangeAcceptsRange(_ runtime: inout Runtime, _ outer: Value, _ inner: Value) throws(Raise) -> Bool {
		let outerFlags = runtime.rangeFlags(outer.ref)
		let innerFlags = runtime.rangeFlags(inner.ref)
		let outerMin = runtime.rangeLowerEnd(outer.ref)
		let low: Int
		let high: Int
		if isNumber(runtime, outerMin) {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			do {
				var innerMin = runtime.rangeLowerEnd(inner.ref)
				if !isNumber(runtime, innerMin) {
					innerMin = runtime.heap.keep(try runtime.numify(innerMin))
				}
				var innerMax = runtime.rangeUpperEnd(inner.ref)
				if !isNumber(runtime, innerMax) {
					innerMax = runtime.heap.keep(try runtime.numify(innerMax))
				}
				// An end that is neither above, below nor equal (not a
				// number) lies in no range.
				guard let lowOrder = try numericOrder(&runtime, innerMin, outerMin),
					let highOrder = try numericOrder(&runtime, innerMax, runtime.rangeUpperEnd(outer.ref))
				else {
					return false
				}
				low = lowOrder
				high = highOrder
			} catch {
				if Support.mustPassOn(runtime) {
					throw error
				}
				if runtime.takeFailure() == nil {
					_ = runtime.takeFault()
				}
				return false
			}
		} else {
			low = compareScalars(
				try runtime.stringify(runtime.rangeLowerEnd(inner.ref)), try runtime.stringify(outerMin))
			high = compareScalars(
				try runtime.stringify(runtime.rangeUpperEnd(inner.ref)),
				try runtime.stringify(runtime.rangeUpperEnd(outer.ref)))
		}
		let lowFits = low > 0 || (low == 0 && !(!innerFlags.contains(.excludesMin) && outerFlags.contains(.excludesMin)))
		guard lowFits else {
			return false
		}
		return high < 0 || (high == 0 && !(!innerFlags.contains(.excludesMax) && outerFlags.contains(.excludesMax)))
	}

	// The order of two numbers: -1, 0 or 1, and nil when they are not
	// ordered at all (a rational with a zero denominator and numerator,
	// `NaN`), which `rangeOrder` would take for equal.
	static func numericOrder(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Int? {
		let order = try runtime.rangeOrder(a, b)
		if order != 0 {
			return order
		}
		guard let equal = runtime.findRoutine("infix:<==>") else {
			return 0
		}
		return try runtime.truth(of: runtime.callNative(equal, [a, b])) ? 0 : nil
	}

	// The order of two texts by code point: -1, 0 or 1.
	static func compareScalars(_ x: String, _ y: String) -> Int {
		if x.unicodeScalars.elementsEqual(y.unicodeScalars) {
			return 0
		}
		return x.unicodeScalars.lexicographicallyPrecedes(y.unicodeScalars) ? -1 : 1
	}

	// MARK: Identity

	/// Whether two ranges are the same value: of one type, with ends that
	/// are the same values, leaving out the same ends.
	static func identical(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Bool {
		guard runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b), runtime.rangeFlags(a.ref) == runtime.rangeFlags(b.ref),
			try ValueIdentity.identical(&runtime, runtime.rangeLowerEnd(a.ref), runtime.rangeLowerEnd(b.ref))
		else {
			return false
		}
		return try ValueIdentity.identical(&runtime, runtime.rangeUpperEnd(a.ref), runtime.rangeUpperEnd(b.ref))
	}

	/// Whether two ranges are equivalent: of one type, with equivalent ends,
	/// leaving out the same ends.
	static func equivalent(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Bool {
		guard runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b), runtime.rangeFlags(a.ref) == runtime.rangeFlags(b.ref),
			try TypeAndEquivalence.equivalent(&runtime, runtime.rangeLowerEnd(a.ref), runtime.rangeLowerEnd(b.ref))
		else {
			return false
		}
		return try TypeAndEquivalence.equivalent(&runtime, runtime.rangeUpperEnd(a.ref), runtime.rangeUpperEnd(b.ref))
	}
}
