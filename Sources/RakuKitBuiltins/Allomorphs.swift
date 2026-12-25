// Allomorphs: `IntStr`, `RatStr`, `NumStr` and `ComplexStr`, values that are
// a number and the text it was read from at once, and the routine `val` that
// makes them.

import RakuKitCore

/// Field indices of an allomorph.
///
/// An allomorph is a string object (``PayloadKind/str``, so the runtime
/// treats it as a string wherever it reads text) with one traced field in
/// front of the payload: the number. Every allomorph type shares the layout;
/// only the kind of number differs.
enum AllomorphLayout {
	/// The numeric value: an `Int` of either form, a `Rat`, a `Num` or a
	/// `Complex`.
	static let numeric = 0
	/// Number of fields.
	static let fieldCount = 1
}

enum Allomorphs {
	static let allomorphName = "Allomorph"
	static let intStrName = "IntStr"
	static let ratStrName = "RatStr"
	static let numStrName = "NumStr"
	static let complexStrName = "ComplexStr"

	static func install(into runtime: inout Runtime) {
		// `Allomorph` comes before the numeric parent, so its methods and
		// those of `Str` are found before the ones of `Int`, `Rat` and
		// `Num`, which do not know this layout. Those of `Complex` do.
		let allomorph = define(&runtime, allomorphName, parents: [.str])
		define(&runtime, intStrName, parents: [allomorph, .int])
		let ratStr = define(&runtime, ratStrName, parents: [allomorph, .rat])
		define(&runtime, numStrName, parents: [allomorph, .num])
		let complexStr = define(&runtime, complexStrName, parents: [allomorph, .complex])

		runtime.addMethod("new", to: allomorph, allomorphNew)
		runtime.addMethod("Numeric", to: allomorph, allomorphNumeric)
		runtime.addMethod("Real", to: allomorph, allomorphNumeric)
		// The number of a `ComplexStr` is not real yet.
		runtime.addMethod("Real", to: complexStr, ComplexNumbers.complexReal)
		runtime.addMethod("Int", to: allomorph, allomorphInt)
		runtime.addMethod("Num", to: allomorph, allomorphNum)
		runtime.addMethod("Bool", to: allomorph, allomorphBool)
		runtime.addMethod("Str", to: allomorph, allomorphStr)
		runtime.addMethod("gist", to: allomorph, allomorphGist)
		runtime.addMethod("raku", to: allomorph, allomorphRaku)
		runtime.addMethod("succ", to: allomorph, allomorphSucc)
		runtime.addMethod("pred", to: allomorph, allomorphPred)
		runtime.addMethod("ACCEPTS", to: allomorph, allomorphAccepts)
		runtime.addMethod("numerator", to: ratStr, ratStrNumerator)
		runtime.addMethod("denominator", to: ratStr, ratStrDenominator)
		runtime.addMethod("nude", to: ratStr, ratStrNude)

		runtime.registerRoutine("val", valRoutine)
	}

	@discardableResult
	static func define(_ runtime: inout Runtime, _ name: String, parents: [TypeID]) -> TypeID {
		guard let type = try? runtime.defineType(name: name, parents: parents) else {
			fatalError("RakuKit: the type \(name) cannot be defined")
		}
		return type
	}

	// MARK: Making allomorphs

	/// Makes an allomorph of the type that fits the number.
	///
	/// - Parameters:
	///   - text: The text the number was read from.
	///   - number: What `Str.Numeric` gave for the text; it can be a fresh,
	///     unrooted object.
	/// - Returns: The allomorph, not rooted; `nil` for a number no
	///   allomorph type holds.
	static func make(_ runtime: inout Runtime, text: String, number: Value) -> Value? {
		let name: String
		if runtime.heap.isInteger(number) {
			name = intStrName
		} else if runtime.heap.isRational(number) {
			name = ratStrName
		} else if number.isNum {
			name = numStrName
		} else if runtime.heap.isComplex(number) {
			name = complexStrName
		} else {
			return nil
		}
		guard let type = runtime.findType(named: name) else {
			return nil
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(number)
		let object = runtime.heap.allocateWithPayload(
			type: type,
			payload: StrPayload(string: text),
			kind: .str,
			fieldCount: AllomorphLayout.fieldCount
		)
		runtime.heap.setField(object, AllomorphLayout.numeric, number)
		return .object(object)
	}

	/// Tells whether a value is a defined allomorph.
	static func isAllomorph(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject, runtime.heap.isStr(value),
			runtime.heap.typeID(of: value) != .str, let type = runtime.findType(named: allomorphName)
		else {
			return false
		}
		return runtime.types.isSubtype(runtime.heap.typeID(of: value), of: type)
	}

	// `val`: each argument read as a number where it can be. A string that
	// reads as a number becomes the allomorph of that number with the
	// string as its text; any other string stays as it is. Several
	// arguments give a list; a list or a slip as the only argument gives
	// one of its elements, of the same kind.
	static func valRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			let single = runtime.heap.decont(arguments[0])
			guard runtime.heap.isList(single) else {
				return try val(&runtime, single)
			}
			let type: TypeID = runtime.heap.isSlip(single) ? .slip : .list
			return try valElements(&runtime, ListOrdering.values(runtime, of: single), type: type)
		}
		var values: [Value] = []
		var index = 0
		while index < arguments.count {
			values.append(arguments[index])
			index += 1
		}
		return try valElements(&runtime, values, type: .list)
	}

	// The list of what `val` makes of each value. The values are rooted
	// by the caller: they are arguments or elements of an argument.
	static func valElements(_ runtime: inout Runtime, _ values: [Value], type: TypeID) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: type, capacity: values.count))
		for value in values {
			// The new element is pushed before the next allocation.
			let element = try val(&runtime, value)
			runtime.listPush(result, element)
		}
		return result
	}

	static func val(_ runtime: inout Runtime, _ argument: Value) throws(Raise) -> Value {
		let value = runtime.heap.decont(argument)
		// A pair comes from `:name(…)` in a word list and passes as it is.
		if runtime.heap.isPair(value) {
			return value
		}
		guard runtime.heap.isStr(value) else {
			let text = uselessValMessage(runtime.typeName(of: value))
			try runtime.warn(text)
			return value
		}
		if runtime.heap.typeID(of: value) != .str {
			// Already an allomorph.
			return value
		}
		let text = runtime.heap.string(of: value)
		// Blanks alone are no number, although `Str.Numeric` reads them as
		// 0; the empty string is one.
		if !text.isEmpty && text.allSatisfy({ $0.isWhitespace }) {
			return value
		}
		let number: Value
		do {
			number = try runtime.numifyAny(value)
		} catch {
			if Support.mustPassOn(runtime) {
				throw error
			}
			// Text that is not a number is not an error here.
			_ = runtime.takeFault()
			return value
		}
		// A vulgar fraction reads as its allomorph already.
		if isAllomorph(runtime, number) {
			return number
		}
		return make(&runtime, text: text, number: number) ?? value
	}

	static func uselessValMessage(_ typeName: String) -> String {
		"Value of type \(typeName) uselessly passed to val()"
	}

	// MARK: Methods

	// The number of a defined allomorph. The invocant is rooted for the
	// call, and the number with it.
	static func numericPart(_ runtime: borrowing Runtime, _ invocant: Value) -> Value {
		runtime.heap.field(invocant.ref, AllomorphLayout.numeric)
	}

	// Calls a method of the number of an allomorph with the arguments the
	// allomorph got.
	static func delegate(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, method, allomorphName, invocant)
		}
		var rest: [Value] = []
		var index = 1
		while index < arguments.count {
			rest.append(arguments[index])
			index += 1
		}
		let symbol = runtime.symbols.intern(method)
		let number = numericPart(runtime, invocant)
		return try runtime.callMethod(symbol, on: number, rest)
	}

	// `IntStr.new(NUMBER, TEXT)` and its kin: the allomorph of a number of
	// the kind the type holds, with any text.
	static func allomorphNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 3 else {
			throw runtime.fail(.wrongArgumentCount, "new takes 2 arguments, but got \(arguments.count - 1)")
		}
		let type = runtime.heap.typeID(of: arguments[0])
		// An instance of a class derived from `Num` gives its number.
		let number = runtime.plainNum(runtime.heap.decont(arguments[1]))
		let expected: String
		let parameter: String
		let fits: Bool
		if runtime.types.isSubtype(type, of: .int) {
			expected = "Int"
			parameter = "$i"
			fits = runtime.heap.isInteger(number) && !number.isBool
		} else if runtime.types.isSubtype(type, of: .rat) {
			expected = "Rat"
			parameter = "$r"
			fits = runtime.heap.isRational(number)
		} else if runtime.types.isSubtype(type, of: .num) {
			expected = "Num"
			parameter = "$n"
			fits = number.isNum
		} else if runtime.types.isSubtype(type, of: .complex) {
			expected = "Complex"
			parameter = "$c"
			fits = runtime.heap.isComplex(number)
		} else {
			let name = runtime.typeName(of: arguments[0])
			throw runtime.raise(.notYetImplemented, "\(name).new not yet implemented. Sorry.")
		}
		guard fits, runtime.heap.isDefined(number) else {
			let got = runtime.typeName(of: number)
			var shown = got
			if runtime.heap.isDefined(number) {
				shown = try runtime.stringify(number)
			}
			throw runtime.raise(
				.typeCheckBindingParameter,
				"Type check failed in binding to parameter '\(parameter)'; expected \(expected) but got \(got) (\(shown))"
			)
		}
		let text = try runtime.stringify(arguments[2])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(number)
		let object = runtime.heap.allocateWithPayload(
			type: type,
			payload: StrPayload(string: text),
			kind: .str,
			fieldCount: AllomorphLayout.fieldCount
		)
		runtime.heap.setField(object, AllomorphLayout.numeric, number)
		return .object(object)
	}

	// `.Numeric` and `.Real`: the number. The type object counts as the
	// zero of the kind of number it holds, with a warning.
	static func allomorphNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			try Support.warnUndefinedNumeric(&runtime, invocant)
			let type = runtime.heap.typeID(of: invocant)
			if runtime.types.isSubtype(type, of: .num) {
				return .num(0)
			}
			if runtime.types.isSubtype(type, of: .rat) {
				return runtime.makeRational(numerator: .int(0), denominator: .int(1), fat: false)
			}
			if runtime.types.isSubtype(type, of: .complex) {
				return runtime.makeComplex(ComplexNumber(re: 0, im: 0))
			}
			return .int(0)
		}
		return numericPart(runtime, invocant)
	}

	static func allomorphInt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			try Support.warnUndefinedNumeric(&runtime, invocant)
			return .int(0)
		}
		let number = numericPart(runtime, invocant)
		if runtime.heap.isComplex(number) {
			return try ComplexNumbers.converted(&runtime, arguments, "Int", target: "Int")
		}
		return try NumberConversions.truncatedInteger(&runtime, number)
	}

	static func allomorphNum(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			try Support.warnUndefinedNumeric(&runtime, invocant)
			return .num(0)
		}
		let number = numericPart(runtime, invocant)
		if runtime.heap.isComplex(number) {
			return try ComplexNumbers.converted(&runtime, arguments, "Num", target: "Num")
		}
		return .num(runtime.double(ofNumber: number))
	}

	// `.Bool` follows the number: `<0>` is false although its text is not
	// empty.
	static func allomorphBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			return .bool(false)
		}
		let number = numericPart(runtime, invocant)
		return .bool(try runtime.truth(of: number))
	}

	// `.Str`: the text, as a plain string; that of a type object is empty,
	// with a warning.
	static func allomorphStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			return try TextForms.undefinedStr(&runtime, invocant)
		}
		return runtime.heap.makeStr(runtime.heap.string(of: invocant))
	}

	// `.gist`: the allomorph itself, which reads as its text.
	static func allomorphGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		return invocant
	}

	// `.raku`: a constructor call with the number and the text,
	// `IntStr.new(16, "0x10")`.
	static func allomorphRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		let typeName = runtime.typeName(of: invocant)
		if Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(typeName)
		}
		let number = numericPart(runtime, invocant)
		let numberText: String
		if runtime.heap.isInteger(number) {
			numberText = runtime.intDecimalString(number)
		} else if runtime.heap.isRational(number) {
			numberText = RationalText.raku(&runtime, number)
		} else if runtime.heap.isComplex(number) {
			numberText = ComplexForms.raku(runtime.heap.complexParts(of: number))
		} else {
			numberText = numRaku(number.numValue)
		}
		let text = quotedString(runtime.heap.string(of: invocant))
		return runtime.heap.makeStr("\(typeName).new(\(numberText), \(text))")
	}

	// `.succ` and `.pred` step the number; the result is a plain number.
	static func allomorphSucc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try step(&runtime, arguments, "succ", by: 1)
	}

	static func allomorphPred(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try step(&runtime, arguments, "pred", by: -1)
	}

	static func step(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String, by delta: Double) throws(Raise) -> Value {
		let invocant = arguments[0]
		if !Support.isTypeObject(runtime, invocant) {
			let number = numericPart(runtime, invocant)
			if number.isNum {
				return .num(number.numValue + delta)
			}
		}
		return try delegate(&runtime, arguments, method)
	}

	// Smartmatch against an allomorph: a numeric topic is compared with
	// the number, any other topic with the text (`'5.0' ~~ <5>` is false,
	// `5.0 ~~ <5>` true).
	static func allomorphAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			return try TypeAndEquivalence.typeAccepts(&runtime, invocant, arguments[1])
		}
		let topic = runtime.heap.decont(arguments[1])
		if !runtime.heap.isDefined(topic) {
			return .bool(false)
		}
		let topicType = runtime.heap.typeID(of: topic)
		var numeric = false
		for type in [TypeID.int, .num, .rat, .fatRat, .complex] where runtime.types.isSubtype(topicType, of: type) {
			numeric = true
		}
		if numeric {
			return try TypeAndEquivalence.numericAccepts(&runtime, arguments)
		}
		if runtime.heap.isStr(topic) {
			return try TypeAndEquivalence.strAccepts(&runtime, arguments)
		}
		// Neither a number nor a string: both have to agree.
		let asText = runtime.heap.decont(try TypeAndEquivalence.strAccepts(&runtime, arguments))
		if !(asText.isBool && asText.boolValue) {
			return .bool(false)
		}
		return try TypeAndEquivalence.numericAccepts(&runtime, arguments)
	}

	// MARK: RatStr

	static func ratStrNumerator(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try delegate(&runtime, arguments, "numerator")
	}

	static func ratStrDenominator(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try delegate(&runtime, arguments, "denominator")
	}

	static func ratStrNude(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try delegate(&runtime, arguments, "nude")
	}

	// MARK: Text forms

	// A `Num` as source code: the text of `.Str` with an exponent, so that
	// it reads back as a `Num` (`1000e0`, `1.5e0`, `1e+20`, `Inf`).
	static func numRaku(_ number: Double) -> String {
		let text = NumText.format(number)
		if number.isNaN || number.isInfinite || text.contains("e") {
			return text
		}
		return text + "e0"
	}

	// A string as source code: between double quotes, with the characters
	// that would end the string or start an interpolation escaped.
	static func quotedString(_ text: String) -> String {
		var result = "\""
		for scalar in text.unicodeScalars {
			switch scalar {
			case "\\", "\"", "$", "@", "%", "&", "{":
				result += "\\" + String(scalar)
			case "\n":
				result += "\\n"
			case "\t":
				result += "\\t"
			case "\r":
				result += "\\r"
			default:
				if scalar.value < 0x20 || scalar.value == 0x7F {
					result += "\\x[" + String(scalar.value, radix: 16, uppercase: true) + "]"
				} else {
					result.unicodeScalars.append(scalar)
				}
			}
		}
		return result + "\""
	}
}
