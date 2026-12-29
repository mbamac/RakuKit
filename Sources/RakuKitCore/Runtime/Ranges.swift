// Ranges whose ends are not two integers of 64 bits: how the range
// operators make them from ends of any kind, and how their values follow
// one another.
//
// A range whose lower end is an `Int` of 64 bits and whose upper end is one
// too, or none at all, is walked by number (`rangeFirst`, `rangeLast`):
// that is the range of almost every loop, and nothing here touches it.
// Every other range keeps its ends as they were given, after the coercions
// of the operators, and its values are made one after the other when they
// are asked for:
//
// - a number steps by one from the lower end, as long as it does not pass
//   the upper end (`1.1..4` gives 1.1, 2.1 and 3.1);
// - a string of one character steps by code point to a string of one
//   character (`'Y'..'d'` passes the punctuation between the cases);
// - strings of the same number of code points step place by place, each
//   place from its character in the first string to its character in the
//   second, up or down, the last place running fastest;
// - any other string steps with `succ` until it passes the upper end or
//   grows longer than it (`'a'..'zz'`);
// - anything else steps with `succ` and compares with `cmp`.
//
// A range with an infinite end (`*`, `Inf`, `-Inf`) is lazy: it cannot
// become a list, but it can be walked and indexed.

extension Runtime {
	/// The name of the routine of the library that answers `[ ]` with
	/// adverbs or without an index: the routine
	/// ``positionalSubscriptRoutineName`` of the core hands it its
	/// arguments as they are. No program can write the name.
	public static let positionalAdverbsRoutineName = "subscript adverbs [ ]"

	/// The bit of the header of a `Seq` that says its producer never ends
	/// (`1 xx *`): such a sequence can be indexed and walked, but asking
	/// for all its values fails with `X::Cannot::Lazy` instead of producing
	/// them without end. The library sets it.
	public static let endlessSeqFlag: UInt16 = 1 << 1

	/// Tells whether a value is a `Seq` whose producer never ends.
	public func isEndlessSeq(_ value: Value) -> Bool {
		isSeq(value) && heap.aux(of: value.ref) & Runtime.endlessSeqFlag != 0
	}

	// The failure of asking for all the values of something without an
	// end; `action` names what was asked (`.elems`, `list`).
	mutating func cannotBeLazy(_ action: String, onto what: String = "") -> Raise {
		if what.isEmpty {
			return raise(
				ExceptionName("X::Cannot::Lazy"),
				"Cannot \(action) a lazy list",
				fields: [FaultField("action", .string(action))]
			)
		}
		return raise(
			ExceptionName("X::Cannot::Lazy"),
			"Cannot \(action) a lazy list onto a \(what)",
			fields: [FaultField("action", .string(action)), FaultField("what", .string(what))]
		)
	}

	// MARK: Telling ranges apart

	/// Tells whether a range is walked by number: its lower end is an
	/// `Int` that fits 64 bits, and its upper end is one too or is
	/// missing. ``rangeFirst(_:)`` and ``rangeLast(_:)`` describe only such
	/// a range.
	public func isIntegerRange(_ range: ObjRef) -> Bool {
		let min = heap.field(range, RangeLayout.min)
		guard min.isInt else {
			return false
		}
		let max = heap.field(range, RangeLayout.max)
		return max.isInt || isPositiveInfinity(max)
	}

	/// The lower end of a range as it was given: a number, a string,
	/// `-Inf` for `*`, or any other value.
	public func rangeLowerEnd(_ range: ObjRef) -> Value {
		heap.field(range, RangeLayout.min)
	}

	/// The upper end of a range as it was given; `Inf` for a range
	/// without one.
	public func rangeUpperEnd(_ range: ObjRef) -> Value {
		let max = heap.field(range, RangeLayout.max)
		if max.isObject && heap.typeID(of: max) == .whatever {
			return .num(.infinity)
		}
		return max
	}

	/// Tells whether a range has no end on one side: an upper end of
	/// `Inf` or a lower end of `-Inf` (what `*` stands for), or a `NaN`.
	/// Such a range is lazy.
	public func isInfiniteRange(_ range: ObjRef) -> Bool {
		let max = rangeUpperEnd(range)
		if max.isNum && (max.numValue == .infinity || max.numValue.isNaN) {
			return true
		}
		let min = rangeLowerEnd(range)
		return min.isNum && (min.numValue == -.infinity || min.numValue.isNaN)
	}

	// An upper end that is no end: `Inf`, or the `Whatever` a range of
	// integers keeps for it.
	func isPositiveInfinity(_ value: Value) -> Bool {
		if value.isNum {
			return value.numValue == .infinity
		}
		return value.isObject && heap.typeID(of: value) == .whatever
	}

	/// Tells whether a value is a defined real number: an `Int` of either
	/// form, a `Num`, a `Rat`, a `FatRat`, a `Bool`, or a value of a type
	/// derived from one of them (an allomorph). A container is not; read
	/// its content first.
	public func isRealNumber(_ value: Value) -> Bool {
		if value.isInt || value.isNum || value.isBool || value.isNativeInt || value.isNativeNum {
			return true
		}
		guard value.isObject, !heap.header(of: value.ref).isTypeObject else {
			return false
		}
		let type = heap.typeID(of: value)
		return types.isSubtype(type, of: .int) || types.isSubtype(type, of: .num)
			|| types.isSubtype(type, of: .rat) || types.isSubtype(type, of: .fatRat)
	}

	// MARK: Making ranges

	/// Makes a range from two ends of any kind, as the range operators do.
	///
	/// Two `Int`s that fit 64 bits make a range of integers
	/// (``makeRange(min:max:flags:)``). Otherwise the ends are coerced the
	/// way the language coerces them: `*` is `-Inf` below and `Inf` above;
	/// a real lower end makes a `Cool` upper end a number (`1..'10'`,
	/// `1..@a`); a list or a `Match` as the lower end is its number, and so
	/// is a list or a `Match` as the upper end then. Anything else is kept
	/// as it is: two strings make a range of strings.
	///
	/// - Parameters:
	///   - lower: The lower end; a container is read.
	///   - upper: The upper end; a container is read.
	///   - flags: Which ends are left out.
	/// - Returns: The range; not rooted.
	/// - Throws: ``Raise`` of class `X::Range::InvalidArg` for an end that
	///   is a `Range` or a `Seq`, and whatever a coercion throws.
	public mutating func makeRange(from lower: Value, to upper: Value, flags: RangeFlags) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var low = heap.keep(heap.decont(lower))
		var high = heap.keep(heap.decont(upper))
		if low.isInt && high.isInt {
			return makeRange(min: low.intValue, max: high.intValue, flags: flags)
		}
		for end in [low, high] where heap.isJunction(end) {
			// A range has one value at each end: the operator is carried
			// out for each value of the junction.
			throw junctionRefused(end)
		}
		for end in [low, high] where isRange(end) {
			throw invalidRangeEnd(end)
		}
		if isSeq(low) || isSeq(high) {
			throw invalidRangeEnd(.object(types.typeObject(of: .seq)))
		}
		for end in [low, high] where isComplexNumber(end) {
			throw invalidRangeEnd(end)
		}
		let lowIsStar = isWhateverValue(low)
		let highIsStar = isWhateverValue(high)
		if lowIsStar || highIsStar {
			if lowIsStar {
				low = .num(-.infinity)
			}
			if highIsStar {
				high = .num(.infinity)
			}
		} else if isRealNumber(low) {
			// The upper end of a real range is a number too, when it is
			// something that can be one.
			if !isRealNumber(high) && heap.isDefined(high) && types.isSubtype(heap.typeID(of: high), of: .cool) {
				high = heap.keep(try numify(high))
			}
		} else if (heap.isList(low) && heap.isDefined(low)) || isMatch(low) {
			low = heap.keep(try numify(low))
			if (heap.isList(high) && heap.isDefined(high)) || isMatch(high) {
				high = heap.keep(try numify(high))
			}
		}
		if low.isInt && high.isInt {
			return makeRange(min: low.intValue, max: high.intValue, flags: flags)
		}
		if low.isInt && isPositiveInfinity(high) {
			return makeRange(min: low.intValue, max: nil, flags: flags)
		}
		let range = heap.allocate(type: .range, fieldCount: RangeLayout.fieldCount, aux: flags.rawValue)
		heap.setField(range, RangeLayout.min, low)
		heap.setField(range, RangeLayout.max, high)
		return .object(range)
	}

	// `*` as an end: the `Whatever` object, or its type object.
	func isWhateverValue(_ value: Value) -> Bool {
		value.isObject && heap.typeID(of: value) == .whatever
	}

	// A complex number, which has no place on a line.
	func isComplexNumber(_ value: Value) -> Bool {
		guard value.isObject, !heap.header(of: value.ref).isTypeObject, let complex = findType(named: "Complex") else {
			return false
		}
		return types.isSubtype(heap.typeID(of: value), of: complex)
	}

	// The failure of an end no range can have: `got` is the end, or the
	// type object `Seq` for a sequence, which is not to be read here.
	mutating func invalidRangeEnd(_ got: Value) -> Raise {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(got)
		let name = ExceptionName("X::Range::InvalidArg")
		let message = "\(typeName(of: got)) objects are not valid endpoints for Ranges"
		let exception = heap.keep(makeException(name, message: message, fields: [(name: "got", value: got)]))
		return raise(exception: exception)
	}

	// MARK: Arithmetic on ranges

	/// `+`, `-` and `*` of a range and a real number: the range whose ends
	/// are the ends of the range with the number added, subtracted or
	/// multiplied, leaving out the same ends. A number can be subtracted
	/// from a range, not a range from a number. `nil` when the operands are
	/// not such a pair; the operator then works on their numbers.
	mutating func rangeArithmetic(_ operation: CoreOperators.Arithmetic, _ lhs: Value, _ rhs: Value) throws(Raise) -> Value? {
		let left = heap.decont(lhs)
		let right = heap.decont(rhs)
		guard left.isObject || right.isObject, operation != .mod else {
			return nil
		}
		let range: Value
		let number: Value
		let rangeFirst: Bool
		if isRange(left) && isRealNumber(right) {
			range = left
			number = right
			rangeFirst = true
		} else if isRange(right) && isRealNumber(left) && operation != .sub {
			range = right
			number = left
			rangeFirst = false
		} else {
			return nil
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(range)
		heap.protect(number)
		let low = rangeLowerEnd(range.ref)
		let high = rangeUpperEnd(range.ref)
		let newLow = heap.keep(
			try CoreOperators.arithmetic(operation, &self, rangeFirst ? low : number, rangeFirst ? number : low)
		)
		let newHigh = heap.keep(
			try CoreOperators.arithmetic(operation, &self, rangeFirst ? high : number, rangeFirst ? number : high)
		)
		let moved = try makeRange(from: newLow, to: newHigh, flags: rangeFlags(range.ref))
		let type = heap.typeID(of: range)
		guard type != .range else {
			return moved
		}
		// A range of a class derived from `Range` gives one of that
		// class, with no attribute set.
		heap.protect(moved)
		return try makeInstance(of: type, holding: moved)
	}

	/// The sum of two values as `+` computes it: numbers of any kind, and a
	/// range moved by a number.
	///
	/// - Returns: The sum; it can be fresh and is not rooted.
	public mutating func numericSum(_ lhs: Value, _ rhs: Value) throws(Raise) -> Value {
		try CoreOperators.arithmetic(.add, &self, lhs, rhs)
	}

	/// The difference of two values as `-` computes it.
	///
	/// - Returns: The difference; it can be fresh and is not rooted.
	public mutating func numericDifference(_ lhs: Value, _ rhs: Value) throws(Raise) -> Value {
		try CoreOperators.arithmetic(.sub, &self, lhs, rhs)
	}

	/// The product of two values as `*` computes it.
	///
	/// - Returns: The product; it can be fresh and is not rooted.
	public mutating func numericProduct(_ lhs: Value, _ rhs: Value) throws(Raise) -> Value {
		try CoreOperators.arithmetic(.mul, &self, lhs, rhs)
	}

	// MARK: Order

	/// The order of two values as a range sees it: -1, 0 or 1. Two real
	/// numbers compare as numbers, two strings by their code points, and
	/// anything else as `cmp` orders it.
	///
	/// - Throws: ``Raise`` when a value cannot be compared.
	public mutating func rangeOrder(_ a: Value, _ b: Value) throws(Raise) -> Int {
		let left = heap.decont(a)
		let right = heap.decont(b)
		if isRealNumber(left) && isRealNumber(right) {
			if try CoreOperators.compare(.less, &self, left, right) {
				return -1
			}
			return try CoreOperators.compare(.greater, &self, left, right) ? 1 : 0
		}
		if heap.isStr(left) && heap.isStr(right) {
			let x = heap.string(of: left)
			let y = heap.string(of: right)
			return x < y ? -1 : (x > y ? 1 : 0)
		}
		guard let cmp = findRoutine("infix:<cmp>") else {
			throw raise(.notYetImplemented, "Ranges of \(typeName(of: left)) not yet implemented. Sorry.")
		}
		// An `Order` is an `Int` object of its enumeration.
		let order = heap.plainInt(try numify(try callNative(cmp, [left, right])))
		guard order.isInt else {
			return 0
		}
		return order.intValue < 0 ? -1 : (order.intValue > 0 ? 1 : 0)
	}

	// MARK: Walking a range

	/// Hands the values of a range that is not walked by number to `visit`,
	/// one after the other, until there are no more or `visit` returns
	/// false. A range without an end never runs out of values: `visit`
	/// has to stop the walk.
	///
	/// - Parameters:
	///   - range: The range, in rooted memory.
	///   - visit: Called with each value, which is rooted only for the
	///     duration of the call.
	/// - Throws: ``Raise`` for what `succ`, `pred`, the comparisons and
	///   `visit` throw.
	public mutating func walkRange(_ range: Value, _ visit: (inout Runtime, Value) throws(Raise) -> Bool) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let flags = rangeFlags(range.ref)
		let low = rangeLowerEnd(range.ref)
		let high = rangeUpperEnd(range.ref)
		if low.isNum && low.numValue == .infinity {
			return
		}
		let endless = isPositiveInfinity(high) || (high.isNum && high.numValue.isNaN)
		// `NaN` is below nothing but itself: a range that starts at it has
		// values, `NaN` again and again, only when it also ends at it and
		// keeps that end.
		if low.isNum && low.numValue.isNaN
			&& !(high.isNum && high.numValue.isNaN && !flags.contains(.excludesMax))
		{
			return
		}
		// A range whose lower end lies above its upper end is empty. An
		// upper end that is no end is above everything.
		if !endless, try rangeOrder(low, high) > 0 {
			return
		}
		let current = heap.protect(.absent)
		if isRealNumber(low) {
			// The end stays what it was given as (a value of an
			// enumeration); the values of the range are plain numbers.
			var value = heap.plainInt(low)
			if flags.contains(.excludesMin) {
				value = try CoreOperators.arithmetic(.add, &self, low, .int(1))
			}
			while true {
				heap.setScopedRoot(current, to: value)
				if !endless {
					let order = try rangeOrder(value, high)
					if order > 0 || (order == 0 && flags.contains(.excludesMax)) {
						return
					}
				}
				if !(try visit(&self, value)) {
					return
				}
				value = try CoreOperators.arithmetic(.add, &self, value, .int(1))
			}
		}
		if heap.isStr(low) {
			try walkStrings(low, high, flags: flags, endless: endless, current: current, visit)
			return
		}
		// Anything else steps with `succ` and stops behind the upper end.
		var value = low
		if flags.contains(.excludesMin) {
			value = try callMethod(names.succ, on: low)
		}
		while true {
			heap.setScopedRoot(current, to: value)
			if isFailure(value) {
				return
			}
			if !endless {
				let order = try rangeOrder(value, high)
				if order > 0 || (order == 0 && flags.contains(.excludesMax)) {
					return
				}
			}
			if !(try visit(&self, value)) {
				return
			}
			value = try callMethod(names.succ, on: value)
		}
	}

	// The values of a range whose lower end is a string. `current` is the
	// scoped root that keeps the value at hand.
	private mutating func walkStrings(
		_ low: Value,
		_ high: Value,
		flags: RangeFlags,
		endless: Bool,
		current: ScopedRoot,
		_ visit: (inout Runtime, Value) throws(Raise) -> Bool
	) throws(Raise) {
		let lowText = heap.string(of: low)
		if endless {
			var value = low
			if flags.contains(.excludesMin) {
				value = try callMethod(names.succ, on: low)
			}
			while true {
				heap.setScopedRoot(current, to: value)
				if !(try visit(&self, value)) {
					return
				}
				value = try callMethod(names.succ, on: value)
			}
		}
		let highIsString = heap.isStr(high)
		var highText = ""
		if highIsString {
			highText = heap.string(of: high)
		} else {
			highText = try stringify(high)
		}
		let excludesEnd = flags.contains(.excludesMax)
		if lowText.count == 1 && highText.count == 1 {
			// One character to one character: the code points between them.
			guard let first = lowText.unicodeScalars.first?.value, let last = highText.unicodeScalars.first?.value else {
				return
			}
			var code = flags.contains(.excludesMin) ? first + 1 : first
			let end = excludesEnd ? Int64(last) - 1 : Int64(last)
			while Int64(code) <= end {
				// The surrogates are no characters.
				if code >= 0xD800 && code <= 0xDFFF {
					code = 0xE000
					continue
				}
				guard let scalar = Unicode.Scalar(code) else {
					return
				}
				let value = heap.makeStr(String(Character(scalar)))
				heap.setScopedRoot(current, to: value)
				if !(try visit(&self, value)) {
					return
				}
				code += 1
			}
			return
		}
		var startValue = low
		if flags.contains(.excludesMin) {
			startValue = try callMethod(names.succ, on: low)
			heap.setScopedRoot(current, to: startValue)
		}
		let start = try stringify(startValue)
		let startScalars = Array(start.unicodeScalars)
		let endScalars = Array(highText.unicodeScalars)
		if highIsString && startScalars.count == endScalars.count && !startScalars.isEmpty {
			// Place by place, each from its first character to its last,
			// up or down; the last place runs fastest.
			var places = startScalars
			while true {
				var text = String.UnicodeScalarView()
				text.append(contentsOf: places)
				let string = String(text)
				if excludesEnd && string == highText {
					return
				}
				let value = heap.makeStr(string)
				heap.setScopedRoot(current, to: value)
				if !(try visit(&self, value)) {
					return
				}
				var place = places.count - 1
				while place >= 0 {
					let from = places[place].value
					let to = endScalars[place].value
					if from != to {
						var next = from < to ? from + 1 : from - 1
						if next >= 0xD800 && next <= 0xDFFF {
							next = from < to ? 0xE000 : 0xD7FF
						}
						places[place] = Unicode.Scalar(next) ?? endScalars[place]
						break
					}
					places[place] = startScalars[place]
					place -= 1
				}
				if place < 0 {
					return
				}
			}
		}
		// Step with `succ` while the strings stay below the upper end and
		// no longer than it, or with `pred` while they stay above it.
		var value = heap.makeStr(start)
		heap.setScopedRoot(current, to: value)
		let startOrder = try stringOrder(value, high, highText, highIsString)
		if startOrder == 0 {
			if !excludesEnd {
				_ = try visit(&self, value)
			}
			return
		}
		let upward = startOrder < 0
		while true {
			heap.setScopedRoot(current, to: value)
			if excludesEnd, try stringOrder(value, high, highText, highIsString) == 0 {
				return
			}
			if !(try visit(&self, value)) {
				return
			}
			let next = heap.decont(try callMethod(upward ? names.succ : names.pred, on: value))
			if isFailure(next) || !heap.isStr(next) {
				return
			}
			heap.setScopedRoot(current, to: next)
			let order = try stringOrder(next, high, highText, highIsString)
			if upward && (order > 0 || heap.string(of: next).count > highText.count) {
				return
			}
			if !upward && order < 0 {
				return
			}
			value = next
		}
	}

	// The order of a string and the upper end of a range of strings: by
	// code points when the end is a string too, as `cmp` orders them
	// otherwise.
	private mutating func stringOrder(_ value: Value, _ high: Value, _ highText: String, _ highIsString: Bool) throws(Raise) -> Int {
		guard highIsString else {
			return try rangeOrder(value, high)
		}
		let text = heap.string(of: value)
		return text < highText ? -1 : (text > highText ? 1 : 0)
	}

	// MARK: What a walk gives

	/// How many values a range has, as `.elems` counts them: an `Int` of
	/// either form. A range of integers of any size is counted without
	/// being walked.
	///
	/// - Parameter range: A range, in rooted memory.
	/// - Returns: The number; it can be fresh and is not rooted.
	/// - Throws: ``Raise`` of class `X::Cannot::Lazy` for a range without
	///   an end, and what the walk throws.
	public mutating func rangeCount(_ range: Value) throws(Raise) -> Value {
		if isIntegerRange(range.ref), let last = rangeLast(range.ref) {
			let first = rangeFirst(range.ref)
			return .int(last < first ? 0 : last - first + 1)
		}
		if isInfiniteRange(range.ref) {
			throw raise(
				ExceptionName("X::Cannot::Lazy"),
				"Cannot .elems a lazy list",
				fields: [FaultField("action", .string(".elems"))]
			)
		}
		let low = rangeLowerEnd(range.ref)
		let high = rangeUpperEnd(range.ref)
		if heap.isInteger(low) && heap.isInteger(high) {
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let flags = rangeFlags(range.ref)
			let first = heap.keep(flags.contains(.excludesMin) ? intAdd(low, .int(1)) : low)
			let last = heap.keep(flags.contains(.excludesMax) ? intSubtract(high, .int(1)) : high)
			if intCompare(last, first) < 0 {
				return .int(0)
			}
			return intAdd(heap.keep(intSubtract(last, first)), .int(1))
		}
		var count: Int64 = 0
		try walkRange(range) { (_: inout Runtime, _: Value) throws(Raise) -> Bool in
			count += 1
			return true
		}
		return .int(count)
	}

	/// The value of a range at a position, from 0: the value the walk gives
	/// there. Absent when the range ends before it.
	///
	/// - Parameters:
	///   - range: A range, in rooted memory.
	///   - position: The position; not negative.
	/// - Returns: The value; not rooted.
	public mutating func rangeValue(_ range: Value, at position: Int) throws(Raise) -> Value {
		if isIntegerRange(range.ref) {
			let (number, overflow) = rangeFirst(range.ref).addingReportingOverflow(Int64(position))
			if overflow {
				return .absent
			}
			if let last = rangeLast(range.ref), number > last {
				return .absent
			}
			return .int(number)
		}
		var found = Value.absent
		var index = 0
		try walkRange(range) { (_: inout Runtime, value: Value) throws(Raise) -> Bool in
			if index == position {
				found = value
				return false
			}
			index += 1
			return true
		}
		return found
	}

	// All the values of a range that is not walked by number, as a new
	// `List`. The range lies in rooted memory.
	mutating func reifyWalkedRange(_ range: Value) throws(Raise) -> Value {
		if isInfiniteRange(range.ref) {
			throw raise(
				ExceptionName("X::Cannot::Lazy"),
				"Cannot list a lazy list onto a List",
				fields: [FaultField("action", .string("list")), FaultField("what", .string("List"))]
			)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let list = heap.keep(makeEmptyList(type: .list))
		let isStrings = heap.isStr(rangeLowerEnd(range.ref))
		let limit = isStrings ? Runtime.maximumStringRangeCount : 1 << 28
		try walkRange(range) { (runtime: inout Runtime, value: Value) throws(Raise) -> Bool in
			if runtime.heap.listCount(list.ref) >= limit {
				if isStrings {
					throw runtime.raise(.adHoc, "A range of strings with more than \(limit) elements")
				}
				throw runtime.raise(.internalError, "A range of more than \(limit) elements cannot become a list")
			}
			runtime.listPush(list, value)
			return true
		}
		return list
	}

	// The value that follows one in a range without an end that is not
	// walked by number: one more for a number, `succ` for anything else.
	// What a `for` loop over such a range steps with.
	mutating func rangeSuccessor(of value: Value) throws(Raise) -> Value {
		if isRealNumber(value) {
			return try CoreOperators.arithmetic(.add, &self, value, .int(1))
		}
		return heap.decont(try callMethod(names.succ, on: value))
	}

	// What a `for` loop walks for a range that is not walked by number: the
	// list of its values, or, for a range without an end, an iterator
	// object that holds the value it gives next (absent when there is
	// none). The range lies in rooted memory.
	mutating func walkedRangeForSource(_ range: Value) throws(Raise) -> Value {
		if !isInfiniteRange(range.ref) {
			return try reifyWalkedRange(range)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let first = heap.keep(try rangeValue(range, at: 0))
		let iterator = heap.allocate(type: .forIterator, fieldCount: ForIteratorLayout.fieldCount)
		heap.setField(iterator, ForIteratorLayout.source, range)
		heap.setField(iterator, ForIteratorLayout.next, first)
		return .object(iterator)
	}

	// The next turn of a `for` loop over a range without an end that is not
	// walked by number: the value the iterator holds, which is replaced by
	// the one after it. The iterator lies in rooted memory.
	mutating func walkedRangeIteratorNext(_ iterator: Value, _ value: Value) throws(Raise) -> Value {
		if value.isAbsent {
			return .absent
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(value)
		let following = try rangeSuccessor(of: value)
		heap.setField(iterator.ref, ForIteratorLayout.next, following)
		return value
	}
}
