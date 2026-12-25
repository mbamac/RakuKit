// `.Int`, `.Num` and `.narrow`, and the conversions between the kinds of
// numbers that other built-ins share.

import RakuKitCore

enum NumberConversions {
	static func install(into runtime: inout Runtime) {
		// `Rat` and `FatRat` have their own `Int` and `Num`.
		runtime.addMethod("Int", to: .cool, coolInt)
		runtime.addMethod("Num", to: .cool, coolNum)
		runtime.addMethod("Rat", to: .cool, coolRat)
		runtime.addMethod("FatRat", to: .cool, coolFatRat)
		runtime.addMethod("Real", to: .cool, coolReal)
	}

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installNarrow(into runtime: inout Runtime) {
		for type in [TypeID.int, .num, .rat, .fatRat] {
			runtime.addMethod("narrow", to: type, narrow)
		}
		if let allomorph = runtime.findType(named: Allomorphs.allomorphName) {
			runtime.addMethod("narrow", to: allomorph, allomorphNarrow)
		}
		for type in [TypeID.int, .num, .rat, .fatRat] {
			runtime.addMethod("Bridge", to: type, bridge)
		}
		for type in [TypeID.rat, .fatRat] {
			runtime.addMethod("norm", to: type, norm)
		}
		runtime.addMethod("UInt", to: .cool, coolUInt)
	}

	// MARK: Methods

	// `.Bridge` of a real number: the `Num` it computes as.
	static func bridge(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			let name = runtime.typeName(of: invocant)
			throw runtime.raise(.numericUninitialized, "Use of uninitialized value of type \(name) in numeric context")
		}
		if runtime.isNumBox(invocant) {
			// An instance of a class derived from `Num` is a `Num`.
			return invocant
		}
		// An allomorph gives its number.
		let number = try runtime.numify(invocant)
		return .num(runtime.double(ofNumber: number))
	}

	// `.norm` of a rational, which is always kept reduced: the number
	// itself.
	static func norm(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard !Support.isTypeObject(runtime, invocant) else {
			throw Rationals.noAttributes(&runtime, invocant)
		}
		return invocant
	}

	// `.UInt`: `.Int` of a value that is not below zero.
	static func coolUInt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try coolInt(&runtime, arguments)
		if runtime.isFailure(number) || runtime.intSign(runtime.heap.plainInt(number)) >= 0 {
			return number
		}
		let shown = runtime.intDecimalString(runtime.heap.plainInt(number))
		let fields = [
			FaultField("what", .string("Coercion to UInt")), FaultField("got", .number(shown)),
			FaultField("range", .string("0..^Inf")),
		]
		throw runtime.asFailure(runtime.raise(.outOfRange, "Coercion to UInt out of range. Is: \(shown), should be in 0..^Inf", fields: fields))
	}

	// `.narrow`: the number as an `Int` where one holds it. A rational
	// with the denominator 1 is its numerator; a `Num` whose integer part
	// is approximately equal to it (`≅`, relative to the larger magnitude)
	// is that integer; anything else, an `Int` included, stays as it is.
	static func narrow(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "narrow", runtime.typeName(of: invocant), invocant)
		}
		if runtime.heap.isRational(invocant) {
			let parts = runtime.rationalParts(of: invocant)
			if runtime.intCompare(parts.denominator, .int(1)) == 0 {
				return runtime.heap.plainInt(parts.numerator)
			}
			return invocant
		}
		let plain = runtime.plainNum(invocant)
		guard plain.isNum else {
			return invocant
		}
		let x = plain.numValue
		guard let whole = runtime.intFromNum(x) else {
			return invocant
		}
		let y = runtime.double(ofNumber: whole)
		if x == y {
			return whole
		}
		let tolerance = Ordering.defaultTolerance
		if x != 0 && y != 0 {
			return (x - y).magnitude < max(x.magnitude, y.magnitude) * tolerance ? whole : invocant
		}
		return (x - y).magnitude < tolerance ? whole : invocant
	}

	// `.narrow` of an allomorph: its number.
	static func allomorphNarrow(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard Allomorphs.isAllomorph(runtime, invocant) else {
			throw Support.typeObjectInvocant(&runtime, "narrow", runtime.typeName(of: invocant), invocant)
		}
		return Allomorphs.numericPart(runtime, invocant)
	}

	// `.Int` of any defined value: its numeric value truncated toward zero.
	static func coolInt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			if isUncountedType(runtime, invocant) {
				try Support.warnUndefinedNumeric(&runtime, invocant)
				return .int(0)
			}
			let name = runtime.typeName(of: invocant)
			throw Support.typeObjectInvocant(&runtime, "Int", name, invocant)
		}
		let number = try realNumber(&runtime, invocant, target: "Int")
		if runtime.isFailure(number) {
			return number
		}
		if number.isNum && !number.numValue.isFinite {
			// No integer to give: the answer is a `Failure`, which throws
			// only when it is used.
			let shown = NumText.format(number.numValue)
			let fields = [FaultField("target", .type("Int")), FaultField("source", .number(shown))]
			throw runtime.asFailure(runtime.raise(.numericCannotConvert, "Cannot convert \(shown) to Int", fields: fields))
		}
		return try truncatedInteger(&runtime, number)
	}

	// `.Num` of any defined value: its numeric value as the nearest `Num`.
	static func coolNum(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			if isUncountedType(runtime, invocant) {
				try Support.warnUndefinedNumeric(&runtime, invocant)
				return .num(0)
			}
			let name = runtime.typeName(of: invocant)
			throw Support.typeObjectInvocant(&runtime, "Num", name, invocant)
		}
		if runtime.isNumBox(invocant) {
			// An instance of a class derived from `Num` is one already.
			return invocant
		}
		let number = try realNumber(&runtime, invocant, target: "Num")
		if runtime.isFailure(number) {
			return number
		}
		let value = runtime.double(ofNumber: number)
		// A text that writes zero with a minus sign is the negative zero.
		if value == 0 && isNegativeText(runtime, invocant) {
			return .num(-0.0)
		}
		return .num(value)
	}

	// Whether a value is a `Str`, not an allomorph, whose first character
	// behind the spaces is a minus sign.
	static func isNegativeText(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		let content = runtime.heap.decont(value)
		guard runtime.heap.isStr(content), runtime.heap.typeID(of: content) == .str else {
			return false
		}
		let text = runtime.heap.string(of: content)
		let first = text.unicodeScalars.first { !$0.properties.isWhitespace }
		return first == "-" || first == "\u{2212}"
	}

	// The type objects `Cool` and `Nil`, which `.Int` and `.Num` take for
	// zero.
	static func isUncountedType(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		let type = runtime.heap.typeID(of: runtime.heap.decont(value))
		return type == .cool || type == .nilType
	}

	// `.Rat` and `.FatRat` of any defined value: its numeric value as a
	// fraction. An integer is over 1, a `Num` is approximated to within
	// 1e-6. The type object counts as 0, with a warning.
	static func coolRat(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let epsilon = try epsilonArgument(&runtime, arguments)
		return try rational(&runtime, arguments[0], fat: false, epsilon: epsilon)
	}

	static func coolFatRat(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let epsilon = try epsilonArgument(&runtime, arguments)
		return try rational(&runtime, arguments[0], fat: true, epsilon: epsilon)
	}

	// `.Rat(EPSILON)`: how far from a `Num` its fraction may be.
	static func epsilonArgument(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Double? {
		guard arguments.count > 1 else {
			return nil
		}
		let given = runtime.heap.decont(arguments[1])
		if runtime.heap.isStr(given) && runtime.heap.typeID(of: given) == .str {
			let shown = runtime.heap.string(of: given)
			throw Support.bindingFailure(&runtime, parameter: "epsilon", expected: "Real", got: "Str (\"\(shown)\")")
		}
		return Ordering.double(&runtime, try runtime.numify(given))
	}

	static func rational(_ runtime: inout Runtime, _ invocant: Value, fat: Bool, epsilon: Double?) throws(Raise) -> Value {
		if Support.isTypeObject(runtime, invocant) {
			try Support.warnUndefinedNumeric(&runtime, invocant)
			return runtime.makeRational(numerator: .int(0), denominator: .int(1), fat: fat)
		}
		let number = try realNumber(&runtime, invocant, target: fat ? "FatRat" : "Rat")
		if runtime.isFailure(number) {
			return number
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(number)
		// Only a `Num` is approximated; the other numbers are exact. Text
		// and a `FatRat` take no epsilon at all.
		let source = runtime.heap.decont(invocant)
		if epsilon != nil && (runtime.heap.typeID(of: source) == .str || Rationals.isFat(runtime, source)) {
			throw Support.tooManyPositionals(&runtime, expected: 1, got: 2)
		}
		if runtime.heap.isRational(number) {
			// An instance of a class derived from the type is of the type.
			if runtime.heap.isFatRational(number) == fat, runtime.types.isSubtype(runtime.heap.typeID(of: number), of: fat ? .fatRat : .rat) {
				return number
			}
			if !fat && runtime.heap.isFatRational(number) && !runtime.intFitsUInt64(runtime.heap.denominator(of: number)) {
				throw runtime.asFailure(runtime.raise(.adHoc, "Cannot convert from FatRat to Rat because denominator is too big"))
			}
			let parts = runtime.rationalParts(of: number)
			return runtime.makeRational(numerator: parts.numerator, denominator: parts.denominator, fat: fat)
		}
		if number.isNum {
			return try approximate(&runtime, number.numValue, fat: fat, epsilon: epsilon ?? 1.0e-6)
		}
		let whole = try truncatedInteger(&runtime, number)
		return runtime.makeRational(numerator: whole, denominator: .int(1), fat: fat)
	}

	/// The fraction of a `Num`: the first convergent of its continued
	/// fraction within `epsilon` of it. A NaN is 0/0, an infinity ±1/0.
	static func approximate(_ runtime: inout Runtime, _ value: Double, fat: Bool, epsilon: Double) throws(Raise) -> Value {
		if value.isNaN {
			return runtime.makeRational(numerator: .int(0), denominator: .int(0), fat: fat)
		}
		if value.isInfinite {
			return runtime.makeRational(numerator: .int(value > 0 ? 1 : -1), denominator: .int(0), fat: fat)
		}
		let magnitude = abs(value)
		let floor = magnitude.rounded(.down)
		var rest = magnitude - floor
		guard rest != 0, var numerator = BigInteger(truncating: floor) else {
			guard let whole = runtime.intFromNum(value) else {
				throw runtime.raise(.numericCannotConvert, "Cannot convert \(NumText.format(value)) to Rat")
			}
			return runtime.makeRational(numerator: whole, denominator: .int(1), fat: fat)
		}
		// Convergents numerator/denominator, with the two before.
		var previousNumerator = BigInteger(1)
		var denominator = BigInteger(1)
		var previousDenominator = BigInteger(0)
		while rest != 0 && abs(magnitude - BigInteger.ratio(numerator, denominator)) > epsilon {
			let inverse = 1 / rest
			let term = inverse.rounded(.down)
			rest = inverse - term
			guard let step = BigInteger(truncating: term) else {
				break
			}
			(previousNumerator, numerator) = (numerator, step * numerator + previousNumerator)
			(previousDenominator, denominator) = (denominator, step * denominator + previousDenominator)
		}
		if value < 0 {
			numerator = -numerator
		}
		return BigNumbers.rational(&runtime, numerator, denominator, fat: fat, degrade: false)
	}

	// `.Real` of any defined value: its numeric value, or the `Failure` a
	// string that is no number gives. A type object of a number counts as
	// the zero of its kind, any other as 0, with a warning.
	static func coolReal(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			try Support.warnUndefinedNumeric(&runtime, invocant)
			let type = runtime.heap.typeID(of: invocant)
			if runtime.types.isSubtype(type, of: .num) {
				return .num(0)
			}
			if runtime.types.isSubtype(type, of: .rat) || runtime.types.isSubtype(type, of: .fatRat) {
				let fat = runtime.types.isSubtype(type, of: .fatRat)
				return runtime.makeRational(numerator: .int(0), denominator: .int(1), fat: fat)
			}
			return .int(0)
		}
		if runtime.isNumBox(invocant) {
			// An instance of a class derived from `Num` is a real number
			// already, as one of a class derived from `Int` is.
			return invocant
		}
		let number = try ComplexNumbers.numberOrFailure(&runtime, invocant)
		guard runtime.heap.isComplex(number) else {
			return number
		}
		// An imaginary part that counts gives a `Failure` here, where the
		// other conversions throw.
		do {
			return .num(try ComplexNumbers.realPart(&runtime, ofValue: number, target: "Real"))
		} catch {
			throw runtime.asFailure(error)
		}
	}

	// The real number of an operand of an operator on integers, which needs
	// it here and now. Not rooted.
	static func integerOperand(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Value {
		let number = try realNumber(&runtime, operand, target: "Int")
		if runtime.isFailure(number) {
			throw runtime.raise(failure: number)
		}
		return number
	}

	// The real number of a value that is to become one of the type
	// `target`, or the `Failure` its `.Numeric` gave. A complex number
	// with an imaginary part that counts is refused. Not rooted.
	static func realNumber(_ runtime: inout Runtime, _ operand: Value, target: String) throws(Raise) -> Value {
		let number = try ComplexNumbers.numberOrFailure(&runtime, operand)
		guard runtime.heap.isComplex(number) else {
			return number
		}
		return .num(try ComplexNumbers.realPart(&runtime, ofValue: number, target: target))
	}

	/// The numeric value of a value, or the `Failure` its `.Numeric` gave:
	/// the form for a conversion that is itself allowed to fail
	/// (`+"abc"`, `"abc".Int`), where ``Runtime/numify(_:)`` would throw.
	///
	/// - Returns: A number, as ``Runtime/numify(_:)`` returns it, or a
	///   `Failure`; check with ``Runtime/isFailure(_:)``. Not rooted.
	static func numifyKeepingFailure(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Value {
		let value = runtime.heap.decont(operand)
		if runtime.heap.isStr(value) {
			let answer = runtime.heap.decont(try runtime.callMethod(runtime.names.numeric, on: value))
			if runtime.isFailure(answer) {
				return answer
			}
			return try runtime.numify(answer)
		}
		return try runtime.numify(value)
	}

	// MARK: Helpers for other built-ins

	/// A number truncated toward zero, as an `Int` of either form.
	///
	/// - Parameter number: A value ``Runtime/numify(_:)`` returned.
	/// - Returns: The `Int`; it can be a fresh object and is not rooted.
	/// - Throws: ``Raise`` for an infinity, a NaN and a rational with a
	///   zero denominator.
	static func truncatedInteger(_ runtime: inout Runtime, _ number: Value) throws(Raise) -> Value {
		if number.isBool {
			return .int(number.boolValue ? 1 : 0)
		}
		if runtime.heap.isInteger(number) {
			return number
		}
		if runtime.heap.isRational(number) {
			return try Rationals.truncated(&runtime, number)
		}
		let value = number.numValue
		guard let whole = runtime.intFromNum(value) else {
			let shown = NumText.format(value)
			let fields = [FaultField("target", .type("Int")), FaultField("source", .number(shown))]
			throw runtime.raise(.numericCannotConvert, "Cannot convert \(shown) to Int", fields: fields)
		}
		return whole
	}

	/// The failure of a division by zero, naming the dividend the way its
	/// `.Str` shows it, or not at all when it is zero.
	///
	/// - Parameters:
	///   - dividend: A value ``Runtime/numify(_:)`` returned.
	///   - how: The end of the message, for example `using div`.
	static func divisionByZero(_ runtime: inout Runtime, _ dividend: Value, _ how: String) -> Raise {
		// The text of a `Rat` can call code; the dividend is also the
		// numerator of the exception.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(dividend)
		let text = dividendText(&runtime, dividend)
		return Support.divisionByZero(&runtime, dividend: text, numerator: dividend, how)
	}

	static func dividendText(_ runtime: inout Runtime, _ number: Value) -> String? {
		if number.isNum {
			// A NaN is not zero, so it is named.
			return number.numValue == 0 ? nil : NumText.format(number.numValue)
		}
		if runtime.heap.isRational(number) {
			if runtime.intIsZero(runtime.heap.numerator(of: number)) {
				return nil
			}
			do {
				return try RationalText.string(&runtime, number)
			} catch {
				// A dividend without a text of its own is left out rather
				// than replacing the failure being reported.
				_ = runtime.takeFault()
				return nil
			}
		}
		if runtime.intIsZero(number) {
			return nil
		}
		return runtime.intDecimalString(number)
	}
}
