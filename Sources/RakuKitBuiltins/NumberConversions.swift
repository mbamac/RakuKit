// `.Int` and `.Num`, and the conversions between the kinds of numbers that
// other built-ins share.

import RakuKitCore

enum NumberConversions {
	static func install(into runtime: inout Runtime) {
		// `Rat` and `FatRat` have their own `Int` and `Num`.
		runtime.addMethod("Int", to: .cool, coolInt)
		runtime.addMethod("Num", to: .cool, coolNum)
	}

	// MARK: Methods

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
		let text = dividendText(&runtime, dividend)
		return Support.divisionByZero(&runtime, dividend: text, how)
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
