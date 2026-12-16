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
	}

	// MARK: Methods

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
		guard invocant.isNum else {
			return invocant
		}
		let x = invocant.numValue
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
			let name = runtime.typeName(of: invocant)
			throw Support.typeObjectInvocant(&runtime, "Int", name, invocant)
		}
		let number = try numifyKeepingFailure(&runtime, invocant)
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
			let name = runtime.typeName(of: invocant)
			throw Support.typeObjectInvocant(&runtime, "Num", name, invocant)
		}
		let number = try numifyKeepingFailure(&runtime, invocant)
		if runtime.isFailure(number) {
			return number
		}
		return .num(runtime.double(ofNumber: number))
	}

	// `.Rat` and `.FatRat` of any defined value: its numeric value as a
	// fraction. An integer is over 1, a `Num` is approximated to within
	// 1e-6. The type object counts as 0, with a warning.
	static func coolRat(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try rational(&runtime, arguments[0], fat: false)
	}

	static func coolFatRat(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try rational(&runtime, arguments[0], fat: true)
	}

	static func rational(_ runtime: inout Runtime, _ invocant: Value, fat: Bool) throws(Raise) -> Value {
		if Support.isTypeObject(runtime, invocant) {
			try Support.warnUndefinedNumeric(&runtime, invocant)
			return runtime.makeRational(numerator: .int(0), denominator: .int(1), fat: fat)
		}
		let number = try numifyKeepingFailure(&runtime, invocant)
		if runtime.isFailure(number) {
			return number
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(number)
		if runtime.heap.isRational(number) {
			if runtime.heap.isFatRational(number) == fat && runtime.heap.typeID(of: number) == (fat ? TypeID.fatRat : .rat) {
				return number
			}
			let parts = runtime.rationalParts(of: number)
			return runtime.makeRational(numerator: parts.numerator, denominator: parts.denominator, fat: fat)
		}
		if number.isNum {
			return try approximate(&runtime, number.numValue, fat: fat)
		}
		let whole = try truncatedInteger(&runtime, number)
		return runtime.makeRational(numerator: whole, denominator: .int(1), fat: fat)
	}

	/// The simplest fraction within 1e-6 of a `Num`: the first convergent
	/// of its continued fraction that is close enough. A NaN is 0/0, an
	/// infinity ±1/0.
	static func approximate(_ runtime: inout Runtime, _ value: Double, fat: Bool) throws(Raise) -> Value {
		if value.isNaN {
			return runtime.makeRational(numerator: .int(0), denominator: .int(0), fat: fat)
		}
		if value.isInfinite {
			return runtime.makeRational(numerator: .int(value > 0 ? 1 : -1), denominator: .int(0), fat: fat)
		}
		let epsilon = 1.0e-6
		let magnitude = abs(value)
		let floor = magnitude.rounded(.down)
		if magnitude == floor || floor >= 9.0e15 {
			guard let whole = runtime.intFromNum(value.rounded(.towardZero)) else {
				throw runtime.raise(.numericCannotConvert, "Cannot convert \(NumText.format(value)) to Rat")
			}
			return runtime.makeRational(numerator: whole, denominator: .int(1), fat: fat)
		}
		// Convergents h/k of the continued fraction, with the two before.
		var h = Int64(floor)
		var previousH: Int64 = 1
		var k: Int64 = 1
		var previousK: Int64 = 0
		var rest = magnitude - floor
		while rest != 0 && abs(magnitude - Double(h) / Double(k)) > epsilon {
			let inverse = 1 / rest
			let term = inverse.rounded(.down)
			rest = inverse - term
			guard term < 9.0e15 else {
				break
			}
			let step = Int64(term)
			let nextH = step.multipliedReportingOverflow(by: h)
			let nextK = step.multipliedReportingOverflow(by: k)
			if nextH.overflow || nextK.overflow {
				break
			}
			let sumH = nextH.partialValue.addingReportingOverflow(previousH)
			let sumK = nextK.partialValue.addingReportingOverflow(previousK)
			if sumH.overflow || sumK.overflow {
				break
			}
			previousH = h
			previousK = k
			h = sumH.partialValue
			k = sumK.partialValue
		}
		let numerator = Value.int(value < 0 ? -h : h)
		return runtime.makeRational(numerator: numerator, denominator: .int(k), fat: fat)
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
		return try numifyKeepingFailure(&runtime, invocant)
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
			throw runtime.raise(.numericCannotConvert, "Cannot convert \(NumText.format(value)) to Int")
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
