// `Order` and the operators that give one: `cmp`, `<=>`, `leg`; the
// comparisons built on them, `before`, `after` and `=~=`; `min`, `max` and
// `minmax` as operators, routines and methods. `Endian`, the other built-in
// enumeration of integers, is made the same way as `Order`.

import RakuKitCore

/// The three values of `Order`, made once per runtime and kept alive by
/// permanent roots: the routines that return one capture them instead of
/// looking them up.
struct OrderValues {
	let less: Value
	let same: Value
	let more: Value

	/// The value of a comparison result: `Less` below zero, `Same` for
	/// zero, `More` above.
	func value(_ order: Int) -> Value {
		order < 0 ? less : (order == 0 ? same : more)
	}
}

enum Ordering {
	static let typeName = "Order"
	/// The keys of `Order` with their values, in the order of the values.
	static let keys: [(name: String, value: Int64)] = [("Less", -1), ("Same", 0), ("More", 1)]

	static func install(into runtime: inout Runtime) {
		let values = defineOrder(&runtime)
		runtime.registerRoutine("infix:<cmp>") { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Support.expect(2, arguments, "infix:<cmp>", &runtime)
			return values.value(try compare(&runtime, arguments[0], arguments[1]))
		}
		runtime.registerRoutine("infix:«<=>»") { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Support.expect(2, arguments, "infix:«<=>»", &runtime)
			guard let order = try compareNumerically(&runtime, arguments[0], arguments[1]) else {
				return runtime.nilValue
			}
			return values.value(order)
		}
		runtime.registerRoutine("infix:<leg>") { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Support.expect(2, arguments, "infix:<leg>", &runtime)
			let left = try Support.operandText(&runtime, arguments[0])
			let right = try Support.operandText(&runtime, arguments[1])
			return values.value(ListOrdering.compareText(left, right))
		}
		runtime.registerRoutine("infix:<=~=>", infixApproximatelyEqual)
		runtime.registerRoutine("infix:<before>", infixBefore)
		runtime.registerRoutine("infix:<after>", infixAfter)
		// Without operands `min` is the largest value and `max` the
		// smallest, which is what their assignment forms start from.
		runtime.registerRoutine("infix:<min>", infixMin, identity: .num(.infinity))
		runtime.registerRoutine("infix:<max>", infixMax, identity: .num(-.infinity))
		runtime.registerRoutine("infix:<minmax>", infixMinmax)
		runtime.registerRoutine("min", routineMin)
		runtime.registerRoutine("max", routineMax)
		runtime.registerRoutine("minmax", routineMinmax)
		runtime.addMethod("min", to: .any, anyMin)
		runtime.addMethod("max", to: .any, anyMax)
		runtime.addMethod("minmax", to: .any, anyMinmax)
	}

	// MARK: The types

	static func defineOrder(_ runtime: inout Runtime) -> OrderValues {
		let made = defineEnumeration(&runtime, typeName, keys)
		return OrderValues(less: made[0], same: made[1], more: made[2])
	}

	// Defines `Endian`. It registers methods, so it is called after every
	// other installation, which keeps the numbers of the native functions.
	static func installEndian(into runtime: inout Runtime) {
		_ = defineEnumeration(&runtime, "Endian", [("NativeEndian", 0), ("LittleEndian", 1), ("BigEndian", 2)])
	}

	// Defines an enumeration whose values are integers, which follow one
	// another, and gives its values. Each value is an object of the type
	// that holds its number the way an `Int` object does, so arithmetic and
	// numeric comparison take it for the number; its methods give its name.
	// The keys are terms of their own, under the short name and the name
	// with the type.
	static func defineEnumeration(
		_ runtime: inout Runtime, _ typeName: String, _ keys: [(name: String, value: Int64)]
	) -> [Value] {
		var parents: [TypeID] = [.int]
		if let enumeration = runtime.findType(named: "Enumeration") {
			parents.append(enumeration)
		}
		guard let type = try? runtime.defineType(name: typeName, parents: parents) else {
			fatalError("RakuKit: the type \(typeName) cannot be defined")
		}
		var made: [Value] = []
		for key in keys {
			let value = makeKey(&runtime, type, key.value)
			_ = runtime.heap.addPermanentRoot(value)
			made.append(value)
			for name in [key.name, "\(typeName)::\(key.name)"] {
				let container = runtime.globalVariable(name)
				do {
					try runtime.assign(value, to: container)
				} catch {
					fatalError("RakuKit: the key \(key.name) of \(typeName) cannot be stored")
				}
			}
		}
		// `.Str`, `.gist`, `.key` of a key: its name. The type object has none.
		let keyName = { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			let invocant = runtime.heap.decont(arguments[0])
			if Support.isTypeObject(runtime, invocant) {
				return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
			}
			return runtime.heap.makeStr(name(runtime, invocant, keys))
		}
		runtime.addMethod("Str", to: type, keyName)
		runtime.addMethod("gist", to: type, keyName)
		runtime.addMethod("key", to: type, keyName)
		runtime.addMethod("raku", to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			let invocant = runtime.heap.decont(arguments[0])
			if Support.isTypeObject(runtime, invocant) {
				return runtime.heap.makeStr(typeName)
			}
			return runtime.heap.makeStr("\(typeName)::\(name(runtime, invocant, keys))")
		}
		runtime.addMethod("value", to: type, keyNumber)
		runtime.addMethod("Int", to: type, keyNumber)
		runtime.addMethod("Numeric", to: type, keyNumber)
		runtime.addMethod("Real", to: type, keyNumber)
		runtime.addMethod("kv", to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let key = runtime.heap.keep(runtime.heap.makeStr(name(runtime, arguments[0], keys)))
			return runtime.makeList([key, .int(number(runtime, arguments[0]))])
		}
		runtime.addMethod("pair", to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let key = runtime.heap.keep(runtime.heap.makeStr(name(runtime, arguments[0], keys)))
			return runtime.makePair(key: key, value: .int(number(runtime, arguments[0])))
		}
		// `.succ` and `.pred` step through the keys and stay at the last
		// and the first one.
		let first = keys[0].value
		let last = keys[keys.count - 1].value
		runtime.addMethod("succ", to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			let next = number(runtime, try definiteKey(&runtime, arguments, "succ", typeName)) + 1
			return made[Int(Swift.min(next, last) - first)]
		}
		runtime.addMethod("pred", to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			let previous = number(runtime, try definiteKey(&runtime, arguments, "pred", typeName)) - 1
			return made[Int(Swift.max(previous, first) - first)]
		}
		return made
	}

	// The invocant of a method that needs a key, not the type object.
	static func definiteKey(
		_ runtime: inout Runtime, _ arguments: Arguments, _ method: String, _ typeName: String
	) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, method, typeName, invocant)
		}
		return invocant
	}

	// One value of the enumeration: an object of its type that holds its
	// number as an `Int` object does.
	static func makeKey(_ runtime: inout Runtime, _ type: TypeID, _ number: Int64) -> Value {
		runtime.heap.makeIntObject(number, type: type)
	}

	// The number of a key, and its name.
	static func number(_ runtime: borrowing Runtime, _ key: Value) -> Int64 {
		let plain = runtime.heap.plainInt(runtime.heap.decont(key))
		return plain.isInt ? plain.intValue : 0
	}

	static func name(_ runtime: borrowing Runtime, _ key: Value, _ keys: [(name: String, value: Int64)]) -> String {
		let value = number(runtime, key)
		return keys.first { $0.value == value }?.name ?? String(value)
	}

	// `.value`, `.Int`, `.Numeric`: the number, as a plain `Int`.
	static func keyNumber(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.int(number(runtime, arguments[0]))
	}

	// MARK: cmp

	/// Whether `cmp` takes a value for a real number: an `Int` (and so a
	/// `Bool`), a `Num`, a rational, or an allomorph of one of them.
	static func isReal(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		ListOrdering.isNumber(runtime, value)
	}

	/// Whether a value outside of a container is an instance of a class of
	/// the program that does `Real`: a real number too, which
	/// `Runtime.numify` turns into the number it stands for.
	static func isRealObject(_ runtime: inout Runtime, _ value: Value) -> Bool {
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject else {
			return false
		}
		let type = runtime.heap.typeID(of: value)
		guard type != .null, runtime.types.isClass(type), let real = runtime.findType(named: "Real") else {
			return false
		}
		return runtime.typeConforms(type, to: real)
	}

	// A number that compares exactly: an `Int`, or a rational with a
	// denominator other than zero.
	static func isExact(_ runtime: inout Runtime, _ number: Value) -> Bool {
		if runtime.heap.isInteger(number) {
			return true
		}
		if runtime.heap.isRational(number) {
			return !runtime.intIsZero(runtime.rationalParts(of: number).denominator)
		}
		return false
	}

	// Whether a value is the `Num` infinity of the given sign; only a
	// `Num` is, a rational with a zero denominator is not.
	static func isInfinity(_ runtime: borrowing Runtime, _ value: Value, negative: Bool) -> Bool {
		let content = runtime.heap.decont(value)
		guard content.isNum || content.isNativeNum else {
			return false
		}
		return content.numValue == (negative ? -Double.infinity : Double.infinity)
	}

	/// The order of two values as `cmp` gives it.
	///
	/// Two real numbers compare by value, an object of a class that does
	/// `Real` by the number it stands for; a NaN sorts as its text does, so
	/// it is after every number. A complex number compares with any number
	/// by the real parts and then by the imaginary ones. Two allomorphs of
	/// equal numbers compare by their texts. A number and anything else
	/// compare by their texts, except that a real infinity is before or
	/// after everything. Two pairs compare by key and then by value; two ranges
	/// by their ends; two lists element by element and then by length,
	/// a hash as the list of its pairs in order; two versions by their
	/// parts. Anything else compares by text.
	///
	/// Both values lie in rooted memory.
	///
	/// - Returns: -1, 0 or 1.
	static func compare(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Int {
		let a = runtime.heap.decont(lhs)
		let b = runtime.heap.decont(rhs)
		// Two small integers first: each question below that borrows the
		// runtime copies it for the call.
		if a.isInt && b.isInt {
			return a.intValue < b.intValue ? -1 : (a.intValue == b.intValue ? 0 : 1)
		}
		if a.isObject && a == b {
			if runtime.heap.isJunction(a) {
				// Compared through each of its values, even with itself.
				throw runtime.junctionRefused(a)
			}
			return 0
		}
		if ComplexNumbers.isComplex(&runtime, a) || ComplexNumbers.isComplex(&runtime, b) {
			if let order = try compareComplex(&runtime, a, b) {
				return order
			}
		}
		let leftReal = isReal(runtime, a) || isRealObject(&runtime, a)
		let rightReal = isReal(runtime, b) || isRealObject(&runtime, b)
		if leftReal && rightReal {
			let order = try compareReals(&runtime, a, b)
			// Two allomorphs of the same number are told apart by their
			// texts, so that `<42>` and `<0042>` have an order.
			if order == 0 && Allomorphs.isAllomorph(runtime, a) && Allomorphs.isAllomorph(runtime, b) {
				return try compareTexts(&runtime, a, b)
			}
			return order
		}
		if runtime.isRange(a) || runtime.isRange(b) {
			if let order = try compareWithRange(&runtime, a, b, leftReal: leftReal, rightReal: rightReal) {
				return order
			}
		}
		if leftReal {
			let number = runtime.plainNum(a)
			if isInfinity(runtime, number, negative: true) {
				return -1
			}
			if isInfinity(runtime, number, negative: false) {
				return 1
			}
			return try compareTexts(&runtime, a, b)
		}
		if rightReal {
			let number = runtime.plainNum(b)
			if isInfinity(runtime, number, negative: false) {
				return -1
			}
			if isInfinity(runtime, number, negative: true) {
				return 1
			}
			return try compareTexts(&runtime, a, b)
		}
		let leftDefined = runtime.heap.isDefined(a)
		let rightDefined = runtime.heap.isDefined(b)
		if leftDefined && rightDefined {
			if runtime.heap.isPair(a) && runtime.heap.isPair(b) {
				try runtime.requireNativeStack()
				let byKey = try compare(&runtime, runtime.heap.pairKey(a.ref), runtime.heap.pairKey(b.ref))
				if byKey != 0 {
					return byKey
				}
				return try compare(&runtime, runtime.heap.pairValue(a.ref), runtime.heap.pairValue(b.ref))
			}
			if Versions.isVersion(runtime, a) && Versions.isVersion(runtime, b) {
				return Versions.compare(&runtime, a, b)
			}
			if ObjectForms.isIterable(runtime, a) && ObjectForms.isIterable(runtime, b) {
				return try compareIterables(&runtime, a, b)
			}
		}
		return try compareTexts(&runtime, a, b)
	}

	// Two values of which at least one is a complex number: by the real
	// parts, then by the imaginary parts, where a real number has zero.
	// Nil when the other one is no number.
	@inline(never)
	static func compareComplex(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Int? {
		guard let left = try comparedNumber(&runtime, a), let right = try comparedNumber(&runtime, b) else {
			return nil
		}
		var order = compareNums(left.re, right.re)
		if order == 0 {
			order = compareNums(left.im, right.im)
		}
		if order == 0 && Allomorphs.isAllomorph(runtime, a) && Allomorphs.isAllomorph(runtime, b) {
			return try compareTexts(&runtime, a, b)
		}
		return order
	}

	// The parts of a value `cmp` takes for a number, or nil.
	static func comparedNumber(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> ComplexNumber? {
		if ComplexNumbers.isComplex(&runtime, value) {
			return ComplexNumbers.parts(&runtime, value)
		}
		guard isReal(runtime, value) || isRealObject(&runtime, value) else {
			return nil
		}
		let number = try runtime.numify(value)
		return ComplexNumber(real: double(&runtime, number))
	}

	static func compareTexts(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Int {
		let left = try Support.operandText(&runtime, a)
		let right = try Support.operandText(&runtime, b)
		return ListOrdering.compareText(left, right)
	}

	// Two real numbers. Exact numbers compare exactly; any other pair
	// compares as two `Num`s, where a NaN, being neither less nor greater
	// than anything, is ordered by the texts of both.
	static func compareReals(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Int {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let left = try runtime.numify(a)
		runtime.heap.protect(left)
		let right = try runtime.numify(b)
		runtime.heap.protect(right)
		if isExact(&runtime, left) && isExact(&runtime, right) {
			return try ListOrdering.compareNumbers(&runtime, left, right)
		}
		return compareNums(double(&runtime, left), double(&runtime, right))
	}

	// A number as a `Num`; a rational with a zero denominator is an
	// infinity or a NaN.
	static func double(_ runtime: inout Runtime, _ number: Value) -> Double {
		if number.isNum || number.isNativeNum {
			return number.numValue
		}
		if runtime.heap.isRational(number) {
			let parts = runtime.rationalParts(of: number)
			if runtime.intIsZero(parts.denominator) {
				let sign = runtime.intSign(parts.numerator)
				return sign == 0 ? .nan : (sign < 0 ? -.infinity : .infinity)
			}
		}
		return runtime.double(ofNumber: number)
	}

	static func compareNums(_ x: Double, _ y: Double) -> Int {
		if x < y {
			return -1
		}
		if x > y {
			return 1
		}
		if x == y {
			return 0
		}
		return ListOrdering.compareText(NumText.format(x), NumText.format(y))
	}

	// A range and a value. Two ranges compare by their lower ends, then
	// by whether the lower end is left out, then by their upper ends,
	// then by whether the upper end is left out (leaving it out puts a
	// range first); a real number is the range from it to itself; a list
	// compares with the elements of the range. Nil for anything else.
	static func compareWithRange(_ runtime: inout Runtime, _ a: Value, _ b: Value, leftReal: Bool, rightReal: Bool) throws(Raise) -> Int? {
		let leftEnds = try rangeEnds(&runtime, a, real: leftReal)
		let rightEnds = try rangeEnds(&runtime, b, real: rightReal)
		if let leftEnds, let rightEnds {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			runtime.heap.protect(leftEnds.min)
			runtime.heap.protect(leftEnds.max)
			runtime.heap.protect(rightEnds.min)
			runtime.heap.protect(rightEnds.max)
			var order = try compare(&runtime, leftEnds.min, rightEnds.min)
			if order != 0 {
				return order
			}
			order = compareFlags(leftEnds.excludesMin, rightEnds.excludesMin)
			if order != 0 {
				return order
			}
			order = try compare(&runtime, leftEnds.max, rightEnds.max)
			if order != 0 {
				return order
			}
			return compareFlags(rightEnds.excludesMax, leftEnds.excludesMax)
		}
		let leftList = runtime.heap.isList(a)
		let rightList = runtime.heap.isList(b)
		if (leftEnds != nil && rightList) || (rightEnds != nil && leftList) {
			return try compareIterables(&runtime, a, b)
		}
		return nil
	}

	static func compareFlags(_ x: Bool, _ y: Bool) -> Int {
		x == y ? 0 : (x ? 1 : -1)
	}

	// The ends of a range, or of the range from a real number to itself.
	// An upper end that is missing is an infinity.
	static func rangeEnds(_ runtime: inout Runtime, _ value: Value, real: Bool) throws(Raise) -> (min: Value, excludesMin: Bool, max: Value, excludesMax: Bool)? {
		if real {
			let number = try runtime.numify(value)
			return (number, false, number, false)
		}
		guard runtime.isRange(value) else {
			return nil
		}
		let flags = runtime.rangeFlags(value.ref)
		let max = runtime.rangeUpperEnd(value.ref)
		return (runtime.rangeLowerEnd(value.ref), flags.contains(.excludesMin), max, flags.contains(.excludesMax))
	}

	// Two values that hold values: element by element, then by length. A
	// hash takes part as its pairs in their order. Elements of a lazy
	// operand are computed one at a time, only as far as the first
	// difference or the end of the shorter operand.
	static func compareIterables(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Int {
		try runtime.requireNativeStack()
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let left = try runtime.heap.keep(orderedElements(&runtime, a))
		let right = try runtime.heap.keep(orderedElements(&runtime, b))
		var index = 0
		while true {
			// The counts are read on every turn: comparing elements can
			// call methods of the program.
			let leftHas = try hasElement(&runtime, left, index)
			let rightHas = try hasElement(&runtime, right, index)
			guard leftHas && rightHas else {
				return leftHas == rightHas ? 0 : (leftHas ? 1 : -1)
			}
			let order = try compare(&runtime, runtime.listValue(left.ref, index), runtime.listValue(right.ref, index))
			if order != 0 {
				return order
			}
			index += 1
		}
	}

	// Whether a rooted list has an element at `index`, computing it when
	// the list has a part not computed yet.
	static func hasElement(_ runtime: inout Runtime, _ list: Value, _ index: Int) throws(Raise) -> Bool {
		try runtime.firstElements(of: list, index + 1) > index
	}

	// The elements of a value as a list; the pairs of a hash sorted. A
	// `Seq` gives the list of its values it keeps (`.cache`), and a
	// range without an end a list; both compute their elements when they
	// are asked for, so that two sequences are read side by side.
	static func orderedElements(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Value {
		let content = runtime.heap.decont(value)
		if runtime.isSeq(content) {
			return try runtime.cachedList(of: content)
		}
		if !runtime.heap.isList(value) && runtime.isLazySource(value) {
			return try runtime.makeLazyList(from: value)
		}
		if runtime.heap.isHash(value) {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let pairs = runtime.heap.keep(runtime.hashPairs(value.ref))
			let sorted = try ListOrdering.mergeSort(&runtime, ListOrdering.values(runtime, of: pairs))
			return runtime.makeList(sorted)
		}
		return try ListOrdering.elements(&runtime, value)
	}

	// MARK: <=>

	/// The numeric order of two values: both are taken as numbers. Two
	/// integers or rationals compare exactly (a zero denominator as well,
	/// by the cross products); otherwise both are compared as `Num`s.
	/// Complex numbers compare by their real parts as long as their
	/// imaginary parts are negligible.
	///
	/// - Returns: -1, 0 or 1; nil when a NaN takes part.
	/// - Throws: ``Raise`` of class `X::Numeric::Real`, to become a
	///   `Failure`, for complex numbers that are not on one line.
	static func compareNumerically(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Int? {
		let a = runtime.heap.decont(lhs)
		let b = runtime.heap.decont(rhs)
		if Versions.isVersion(runtime, a) && Versions.isVersion(runtime, b) {
			return Versions.compare(&runtime, a, b)
		}
		if Support.isOfClass(runtime, a) || Support.isOfClass(runtime, b) {
			return try orderOfObjects(&runtime, a, b)
		}
		return try orderOfNumbers(&runtime, a, b)
	}

	// `<=>` with an object of a class among the operands: it counts as its
	// `Real`, not as its `Numeric`.
	@inline(never)
	static func orderOfObjects(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Int? {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let left = runtime.heap.keep(try Support.operand(&runtime, a, by: "Real"))
		let right = runtime.heap.keep(try Support.operand(&runtime, b, by: "Real"))
		return try orderOfNumbers(&runtime, left, right)
	}

	// `<=>` of two operands taken as numbers as they are. Inlined, so that
	// the way of the numbers has no call more than it needs.
	@inline(__always)
	static func orderOfNumbers(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Int? {
		let operands: NumericOperands
		switch try runtime.anyNumericOperands(a, b) {
		case .real(let real):
			operands = real
		case .complex(let x, let y):
			guard let order = complexOrder(x, y, tolerance: runtime.imaginaryTolerance()) else {
				throw runtime.asFailure(ComplexNumbers.notOrderable(&runtime))
			}
			return order
		}
		switch operands {
		case .nums(let x, let y):
			if x.isNaN || y.isNaN {
				return nil
			}
			return x < y ? -1 : (x > y ? 1 : 0)
		case .ints(let x, let y):
			return x < y ? -1 : (x > y ? 1 : 0)
		case .integers(let x, let y):
			return runtime.intCompare(x, y)
		case .rationals(let x, let y):
			// Two fractions over the same denominator compare by their
			// numerators: that orders `1/0` after `-1/0`, where the cross
			// products are both zero.
			if runtime.heap.isRational(x) && runtime.heap.isRational(y) {
				let left = runtime.rationalParts(of: x)
				let right = runtime.rationalParts(of: y)
				if runtime.intCompare(left.denominator, right.denominator) == 0 {
					return runtime.intCompare(left.numerator, right.numerator)
				}
			}
			return try ListOrdering.compareNumbers(&runtime, x, y)
		}
	}

	// The numeric order of two complex numbers by their real parts, or nil
	// when an imaginary part counts or a real part is a NaN. An imaginary
	// part is negligible when it is below the tolerance, which grows with
	// the mean of the real parts; beside a zero it is taken as it is.
	static func complexOrder(_ a: ComplexNumber, _ b: ComplexNumber, tolerance: Double) -> Int? {
		let limit = a.isZero || b.isZero ? tolerance : (a.re.magnitude + b.re.magnitude) / 2 * tolerance
		guard a.im == 0 || a.im.magnitude < limit, b.im == 0 || b.im.magnitude < limit, !a.re.isNaN, !b.re.isNaN else {
			return nil
		}
		return a.re < b.re ? -1 : (a.re > b.re ? 1 : 0)
	}

	// MARK: =~=

	/// What `=~=` tolerates when nothing says otherwise.
	static let defaultTolerance = 1e-15

	// `=~=`: whether two numbers differ by less than the tolerance, taken
	// relative to the larger magnitude when neither is zero and as it is
	// otherwise. The tolerance is `:tolerance`, else `$*TOLERANCE`. Equal
	// infinities are equal; with fewer than two operands nothing differs.
	// Two complex numbers are close when both parts are, or when `<=>`
	// takes them for the same real number.
	static func infixApproximatelyEqual(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 {
			return .bool(true)
		}
		try Support.expect(2, arguments, "infix:<=~=>", &runtime)
		var tolerance = defaultTolerance
		var given = runtime.namedArgument("tolerance", of: arguments)
		if given.isAbsent, let dynamic = runtime.dynamicVariableSeenByNative(named: runtime.symbols.intern("$*TOLERANCE")) {
			given = dynamic
		}
		if !given.isAbsent {
			let number = try runtime.numify(given)
			tolerance = double(&runtime, number)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let left = try runtime.numifyAny(arguments[0])
		runtime.heap.protect(left)
		let right = try runtime.numifyAny(arguments[1])
		if runtime.heap.isComplex(left) || runtime.heap.isComplex(right) {
			let a = runtime.complexNumber(ofNumber: left)
			let b = runtime.complexNumber(ofNumber: right)
			if isClose(a.re, b.re, tolerance) && isClose(a.im, b.im, tolerance) {
				return .bool(true)
			}
			return .bool(complexOrder(a, b, tolerance: tolerance) == 0)
		}
		return .bool(isClose(double(&runtime, left), double(&runtime, right), tolerance))
	}

	static func isClose(_ x: Double, _ y: Double, _ tolerance: Double) -> Bool {
		if x == y {
			return true
		}
		if x != 0 && y != 0 && tolerance != 0 {
			return (x - y).magnitude < max(x.magnitude, y.magnitude) * tolerance
		}
		return (x - y).magnitude < tolerance
	}

	// MARK: before and after

	// Without a second operand there is nothing to be out of order with.
	static func infixBefore(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try ordered(&runtime, arguments, "infix:<before>", -1)
	}

	static func infixAfter(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try ordered(&runtime, arguments, "infix:<after>", 1)
	}

	static func ordered(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String, _ wanted: Int) throws(Raise) -> Value {
		if arguments.count < 2 {
			return .bool(true)
		}
		try Support.expect(2, arguments, name, &runtime)
		return .bool(try compare(&runtime, arguments[0], arguments[1]) == wanted)
	}

	// MARK: min, max and minmax

	// The values the operators and routines look at: the arguments, or the
	// elements of the one argument when it is the only one and holds
	// values (a list, a `Seq`, a hash). Elements still to come have no
	// extreme: a lazy one is refused, `action` names what was asked. A
	// range on its own is one value with two ends, unless `walksRange`
	// asks for its values.
	static func candidates(
		_ runtime: inout Runtime, _ arguments: Arguments, _ action: String, walksRange: Bool = false
	) throws(Raise) -> Value {
		if arguments.count == 1 && ObjectForms.isIterable(runtime, arguments[0])
			&& (walksRange || !runtime.isRange(runtime.heap.decont(arguments[0])))
		{
			let content = runtime.heap.decont(arguments[0])
			try refuseLazy(&runtime, content, action)
			return try ListOrdering.elements(&runtime, content)
		}
		var elements: [Value] = []
		var index = 0
		while index < arguments.count {
			elements.append(arguments[index])
			index += 1
		}
		return runtime.makeList(elements)
	}

	// Of two operands that are equal the operators give the right one,
	// where the methods and routines, and the operators called with more
	// operands or with one list, give the first.
	static func infixMin(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = try runtime.heap.keep(candidates(&runtime, arguments, ".min"))
		return try extreme(&runtime, list, wanted: -1, by: .absent, lastWins: arguments.count == 2)
	}

	static func infixMax(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = try runtime.heap.keep(candidates(&runtime, arguments, ".max"))
		return try extreme(&runtime, list, wanted: 1, by: .absent, lastWins: arguments.count == 2)
	}

	static func infixMinmax(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = try runtime.heap.keep(candidates(&runtime, arguments, ".minmax"))
		return try minmax(&runtime, list, by: .absent)
	}

	// `min(…)` and `max(…)`: as the operators, with `:by` and the adverbs
	// of `adverb(of:)`. A range on its own gives its own end.
	static func routineMin(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try routineExtreme(&runtime, arguments, wanted: -1)
	}

	static func routineMax(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try routineExtreme(&runtime, arguments, wanted: 1)
	}

	static func routineExtreme(_ runtime: inout Runtime, _ arguments: Arguments, wanted: Int) throws(Raise) -> Value {
		let hasNamed = runtime.namedArgumentCount(of: arguments) > 0
		let by = hasNamed ? runtime.namedArgument("by", of: arguments) : .absent
		if arguments.count == 1 && runtime.isRange(runtime.heap.decont(arguments[0])) && by.isAbsent {
			// The adverbs `:k`, `:kv`, `:p` go on with the arguments.
			return try RangeMethods.end(&runtime, runtime.heap.decont(arguments[0]), wanted: wanted, arguments)
		}
		// Asked before anything else is called, which would not see it.
		let form = hasNamed ? try adverb(&runtime, of: arguments) : nil
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let ofHash = arguments.count == 1 && runtime.heap.isHash(arguments[0])
		// Of a range alone with something to compare by, the ends say
		// nothing.
		let list = try runtime.heap.keep(candidates(&runtime, arguments, wanted < 0 ? ".min" : ".max", walksRange: !by.isAbsent))
		return try extreme(&runtime, list, wanted: wanted, by: by, form: form, ofHash: ofHash)
	}

	// `minmax(…)`: as the operator, with `:by`.
	static func routineMinmax(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let by = runtime.namedArgument("by", of: arguments)
		if arguments.count == 1 {
			let only = runtime.heap.decont(arguments[0])
			if runtime.isRange(only) {
				try refuseLazy(&runtime, only, ".minmax")
				if by.isAbsent {
					// The numbers it has, not the ends it leaves out.
					let ends = rangeBounds(runtime, only)
					return try runtime.makeRange(from: ends.0, to: ends.1, flags: [])
				}
			}
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = try runtime.heap.keep(candidates(&runtime, arguments, ".minmax", walksRange: !by.isAbsent))
		return try minmax(&runtime, list, by: by)
	}

	// The adverb that asks `min` and `max` for every element that is as
	// small or as large as the best one: `k` for the positions, `v` for the
	// values, `kv` for both in turns, `p` for pairs of them. The first of
	// them in this order that was passed decides, and passed as false it
	// asks for nothing.
	static func adverb(_ runtime: inout Runtime, of arguments: Arguments) throws(Raise) -> String? {
		for name in ["k", "v", "kv", "p"] where !runtime.namedArgument(name, of: arguments).isAbsent {
			return try runtime.namedFlag(name, of: arguments) ? name : nil
		}
		return nil
	}

	// `.min`, `.max`, `.minmax` of anything: of its elements. The
	// comparison can be given, positionally or as `:by`.
	static func anyMin(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try methodExtreme(&runtime, arguments, wanted: -1)
	}

	static func anyMax(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try methodExtreme(&runtime, arguments, wanted: 1)
	}

	static func methodExtreme(_ runtime: inout Runtime, _ arguments: Arguments, wanted: Int) throws(Raise) -> Value {
		try refuseFailure(&runtime, arguments[0])
		if Support.isTypeObject(runtime, runtime.heap.decont(arguments[0])) {
			let forms = ["", ":&by!, ", "&by, ", "&by = Code.new, :$k!, ", "&by = Code.new, :$v!, ", "&by = Code.new, :$kv!, ", "&by = Code.new, :$p!, "]
			throw Support.noMatch(&runtime, wanted < 0 ? "min" : "max", arguments, signatures: forms.map { "(Any:D $:: \($0)*%_)" })
		}
		// Elements still to come have no extreme.
		try refuseLazy(&runtime, runtime.heap.decont(arguments[0]), wanted == 1 ? ".max" : ".min")
		// One question for all the names: most calls pass none, and looking
		// for each name costs as much as comparing two short lists.
		let hasNamed = runtime.namedArgumentCount(of: arguments) > 0
		var by = hasNamed ? runtime.namedArgument("by", of: arguments) : .absent
		if arguments.count > 1 {
			by = arguments[1]
		}
		let form = hasNamed ? try adverb(&runtime, of: arguments) : nil
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let invocant = runtime.heap.decont(arguments[0])
		let list = try runtime.heap.keep(ListOrdering.elements(&runtime, invocant))
		return try extreme(&runtime, list, wanted: wanted, by: by, form: form, ofHash: runtime.heap.isHash(invocant))
	}

	static func anyMinmax(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var by = runtime.namedArgument("by", of: arguments)
		if arguments.count > 1 {
			by = arguments[1]
		}
		try refuseFailure(&runtime, arguments[0])
		if Support.isTypeObject(runtime, runtime.heap.decont(arguments[0])) {
			throw Support.noMatch(
				&runtime, "minmax", arguments, signatures: ["(Any:D $:: *%_)", "(Any:D $:: :&by!, *%_)", "(Any:D $:: &by, *%_)"])
		}
		try refuseLazy(&runtime, runtime.heap.decont(arguments[0]), ".minmax")
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = try runtime.heap.keep(ListOrdering.elements(&runtime, runtime.heap.decont(arguments[0])))
		return try minmax(&runtime, list, by: by)
	}

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installPairs(into runtime: inout Runtime) {
		runtime.addMethod("minpairs", to: .any) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try extremePairs(&runtime, arguments, "minpairs", wanted: -1)
		}
		runtime.addMethod("maxpairs", to: .any) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try extremePairs(&runtime, arguments, "maxpairs", wanted: 1)
		}
	}

	// `.minpairs` and `.maxpairs`: a pair of the position and the value for
	// every value that ties for the extreme; of a hash its pairs. The
	// result is a list. The comparison is given positionally.
	static func extremePairs(
		_ runtime: inout Runtime, _ arguments: Arguments, _ method: String, wanted: Int
	) throws(Raise) -> Value {
		try refuseFailure(&runtime, arguments[0])
		let invocant = runtime.heap.decont(arguments[0])
		guard arguments.count <= 2, !Support.isTypeObject(runtime, invocant) else {
			throw Support.noMatch(&runtime, method, arguments, signatures: ["(Any:D $:: &by = Code.new, *%_)"])
		}
		try refuseLazy(&runtime, invocant, wanted < 0 ? ".min" : ".max")
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let ofHash = runtime.heap.isHash(invocant)
		let list = try runtime.heap.keep(ListOrdering.elements(&runtime, invocant))
		let by = arguments.count == 2 ? arguments[1] : Value.absent
		return try extreme(&runtime, list, wanted: wanted, by: by, form: "p", ofHash: ofHash)
	}

	// Refuses a lazy list, a lazy `Seq` or a range without an end, and
	// computes one nobody called lazy.
	static func refuseLazy(_ runtime: inout Runtime, _ value: Value, _ action: String) throws(Raise) {
		if runtime.heap.isList(value) || runtime.isSeq(value) || runtime.isRange(value) {
			try runtime.refuseLazy(value, action)
		}
	}

	// A method of a `Failure` throws its exception, as any method a
	// `Failure` does not have.
	static func refuseFailure(_ runtime: inout Runtime, _ invocant: Value) throws(Raise) {
		let value = runtime.heap.decont(invocant)
		if runtime.isFailure(value) {
			throw runtime.raise(failure: value)
		}
	}

	// Whether an element takes part in `min`, `max` and `minmax`: any
	// value but a type object; a `Failure` takes part, so that comparing
	// it throws.
	static func isConcrete(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		runtime.heap.isDefined(value) || runtime.isFailure(value)
	}

	// The smallest (`wanted` -1) or largest (1) defined element of a
	// rooted list; an infinity of the other sign when there is none. The
	// first of equal elements wins, or with `lastWins` the last. `by` is
	// absent, a comparator of two
	// values, or a function of one value that gives the key to compare.
	// With a `form` (see `adverb(of:)`) the result is a list that tells
	// about each of the equal elements, empty when there is none; of the
	// pairs of a hash (`ofHash`) the values are compared then, and the
	// keys stand for the positions.
	static func extreme(
		_ runtime: inout Runtime, _ list: Value, wanted: Int, by: Value, form: String? = nil, ofHash: Bool = false,
		lastWins: Bool = false
	) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let function = runtime.heap.decont(by)
		let hasFunction = !function.isAbsent && runtime.heap.isDefined(function)
		let comparator = hasFunction ? try isComparator(&runtime, function) : false
		var best = Value.absent
		var bestKey = Value.absent
		// The positions of the elements equal to the best one, kept only
		// when a form asks for them.
		var places: [Int] = []
		var index = 0
		while index < runtime.heap.listCount(list.ref) {
			var element = runtime.heap.decont(runtime.listValue(list.ref, index))
			if ofHash && form != nil && runtime.heap.isPair(element) {
				element = runtime.heap.decont(runtime.heap.pairValue(element.ref))
			}
			index += 1
			guard isConcrete(runtime, element) else {
				continue
			}
			var key = element
			if hasFunction && !comparator {
				key = runtime.heap.keep(runtime.heap.decont(try runtime.call(function, [element])))
			}
			if best.isAbsent {
				best = element
				bestKey = key
				if form != nil {
					places = [index - 1]
				}
				continue
			}
			let order: Int
			if comparator {
				let answer = runtime.heap.decont(try runtime.call(function, [element, best]))
				order = Int(Ordering.number(runtime, answer))
			} else {
				order = try compare(&runtime, key, bestKey)
			}
			if order == wanted || (order == 0 && lastWins) {
				best = element
				bestKey = key
				if form != nil {
					places = [index - 1]
				}
			} else if order == 0 && form != nil {
				places.append(index - 1)
			}
		}
		if let form {
			return extremes(&runtime, list, at: places, form, ofHash: ofHash)
		}
		if best.isAbsent {
			return .num(wanted < 0 ? .infinity : -.infinity)
		}
		return best
	}

	// Whether a function given to `min`, `max` or `minmax` compares two
	// values instead of giving the key of one. By how many it takes at
	// most, as a sort tells them apart: the value of an operator takes two
	// and requires none.
	static func isComparator(_ runtime: inout Runtime, _ function: Value) throws(Raise) -> Bool {
		let count = runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern("count"), on: function))
		return count.isInt && count.intValue >= 2
	}

	// The list a form of `min` or `max` gives for the elements of a rooted
	// list at some positions; not rooted.
	static func extremes(_ runtime: inout Runtime, _ list: Value, at places: [Int], _ form: String, ofHash: Bool) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: form == "kv" ? places.count * 2 : places.count))
		for place in places {
			var key = Value.int(Int64(place))
			var value = runtime.heap.decont(runtime.listValue(list.ref, place))
			if ofHash && runtime.heap.isPair(value) {
				let pair = value.ref
				key = runtime.heap.decont(runtime.heap.pairKey(pair))
				value = runtime.heap.decont(runtime.heap.pairValue(pair))
			}
			switch form {
			case "k":
				runtime.listPush(result, key)
			case "v":
				runtime.listPush(result, value)
			case "kv":
				runtime.listPush(result, key)
				runtime.listPush(result, value)
			default:
				let pair = runtime.heap.keep(runtime.makePair(key: key, value: value))
				runtime.listPush(result, pair)
			}
		}
		return result
	}

	// The range from the smallest to the largest defined element of a
	// rooted list, `Inf..-Inf` when there is none, so that it changes
	// nothing in another `minmax`. A range among the elements takes part
	// with its ends, a list with its own smallest and largest element. An
	// end a range leaves out is left out of the result too, unless an
	// equal one came first.
	// `by` is that of `extreme`.
	static func minmax(_ runtime: inout Runtime, _ list: Value, by: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let given = runtime.heap.decont(by)
		guard !given.isAbsent, runtime.heap.isDefined(given) else {
			return try minmax(&runtime, list, function: .absent, comparator: false)
		}
		return try minmax(&runtime, list, function: given, comparator: isComparator(&runtime, given))
	}

	// What two values compare as for `minmax`: by themselves, by the
	// answer of a comparator, or by the keys a function gives them.
	static func order(
		_ runtime: inout Runtime, _ a: Value, _ b: Value, function: Value, comparator: Bool
	) throws(Raise) -> Int {
		if function.isAbsent {
			return try compare(&runtime, a, b)
		}
		if comparator {
			let answer = runtime.heap.decont(try runtime.call(function, [a, b]))
			return Int(number(runtime, answer))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let left = runtime.heap.keep(runtime.heap.decont(try runtime.call(function, [a])))
		let right = runtime.heap.keep(runtime.heap.decont(try runtime.call(function, [b])))
		return try compare(&runtime, left, right)
	}

	static func minmax(_ runtime: inout Runtime, _ list: Value, function: Value, comparator: Bool) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var low = Value.absent
		var high = Value.absent
		var flags: RangeFlags = []
		var index = 0
		while index < runtime.heap.listCount(list.ref) {
			let element = runtime.heap.decont(runtime.listValue(list.ref, index))
			index += 1
			guard isConcrete(runtime, element) else {
				continue
			}
			var ends: (Value, Value)
			var excluded: RangeFlags = []
			if runtime.isRange(element) {
				ends = (runtime.rangeLowerEnd(element.ref), runtime.rangeUpperEnd(element.ref))
				excluded = runtime.rangeFlags(element.ref)
			} else if runtime.heap.isList(element) || runtime.isSeq(element) {
				try runtime.requireNativeStack()
				try refuseLazy(&runtime, element, ".minmax")
				let elements = try runtime.heap.keep(ListOrdering.elements(&runtime, element))
				let inner = try runtime.heap.keep(minmax(&runtime, elements, function: function, comparator: comparator))
				guard runtime.isRange(inner) else {
					continue
				}
				// Its ends as they are: a function can put the larger
				// number first, and such a range has no numbers to walk.
				ends = (runtime.rangeLowerEnd(inner.ref), runtime.rangeUpperEnd(inner.ref))
				excluded = runtime.rangeFlags(inner.ref)
			} else {
				ends = (element, element)
			}
			if low.isAbsent {
				low = ends.0
				high = ends.1
				flags = excluded.intersection([.excludesMin, .excludesMax])
				continue
			}
			if try order(&runtime, ends.0, low, function: function, comparator: comparator) < 0 {
				low = ends.0
				flags.remove(.excludesMin)
				flags.formUnion(excluded.intersection(.excludesMin))
			}
			if try order(&runtime, ends.1, high, function: function, comparator: comparator) > 0 {
				high = ends.1
				flags.remove(.excludesMax)
				flags.formUnion(excluded.intersection(.excludesMax))
			}
		}
		if low.isAbsent {
			return try runtime.makeRange(from: .num(.infinity), to: .num(-.infinity), flags: [])
		}
		return try runtime.makeRange(from: runtime.heap.plainInt(low), to: runtime.heap.plainInt(high), flags: flags)
	}

	// The smallest and the largest value of a range: its first and last
	// number when it is walked by number, its ends otherwise.
	static func rangeBounds(_ runtime: borrowing Runtime, _ range: Value) -> (Value, Value) {
		if runtime.isIntegerRange(range.ref) {
			let first = runtime.rangeFirst(range.ref)
			guard let last = runtime.rangeLast(range.ref) else {
				return (.int(first), .num(.infinity))
			}
			return (.int(first), .int(last))
		}
		return (runtime.rangeLowerEnd(range.ref), runtime.rangeUpperEnd(range.ref))
	}
}
