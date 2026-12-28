// `.gist` and `.Str` of the core types, and the decimal form of a `Num`.

import RakuKitCore

enum TextForms {
	static func install(into runtime: inout Runtime) {
		// The two names an object is asked under, looked up once: the
		// method runs for every object shown.
		let raku = runtime.symbols.intern("raku")
		let perl = runtime.symbols.intern("perl")
		runtime.addMethod("gist", to: .mu) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try objectGist(&runtime, arguments, raku: raku, perl: perl)
		}
		runtime.addMethod("Str", to: .mu, muStr)
		runtime.addMethod("gist", to: .cool, coolGist)
		runtime.addMethod("Str", to: .num, numStr)
		runtime.addMethod("Str", to: .str, strStr)
		runtime.addMethod("Str", to: .bool, boolStr)
		runtime.addMethod("gist", to: .nilType, nilGist)
		runtime.addMethod("Str", to: .nilType, nilStr)
	}

	// MARK: Helpers for other built-ins

	/// The `.gist` of a value as Swift text, the way `say` needs it.
	///
	/// The values whose method is known not to be overridden (immediate
	/// values, plain strings, `Int`s and `Rat`s) are formatted here without
	/// a method call; everything else is asked for `.gist`.
	static func gist(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> String {
		let value = runtime.heap.decont(operand)
		if value.isInt || value.isNativeInt {
			return String(value.intValue)
		}
		if value.isBool {
			return value.boolValue ? "True" : "False"
		}
		if value.isNum || value.isNativeNum {
			return NumText.format(value.numValue)
		}
		if runtime.heap.isStr(value) && runtime.heap.typeID(of: value) == .str {
			return runtime.heap.string(of: value)
		}
		if runtime.heap.isBigInt(value) && runtime.heap.typeID(of: value) == .int {
			return runtime.intDecimalString(value)
		}
		if runtime.heap.isRational(value) && runtime.heap.typeID(of: value) == .rat {
			return try RationalText.string(&runtime, value)
		}
		// Values a `take` in the code of the program passes on from are
		// read here, where it can reach its `gather`.
		try runtime.produceAhead(of: value, Int.max)
		let answer = try runtime.callMethod(runtime.names.gist, on: value)
		// A `gist` that answers something else than a `Str` is taken
		// through its `.Str`, as the list forms do.
		let text = runtime.heap.decont(answer)
		if runtime.heap.isStr(text) {
			return runtime.heap.string(of: text)
		}
		return try runtime.stringify(text)
	}

	/// What `.Str` of a type object does: a warning and the empty string.
	static func undefinedStr(_ runtime: inout Runtime, _ invocant: Value) throws(Raise) -> Value {
		try Support.warnUndefinedString(&runtime, invocant)
		return runtime.heap.makeStr("")
	}

	// MARK: Methods

	// `Mu.gist`: the name in parentheses for a type object. A defined object
	// of a type without its own `gist` shows as a constructor call; without
	// attributes that call has no arguments.
	// Installed after the other built-ins, so that the native functions
	// registered before keep their numbers.
	static func installRoutine(into runtime: inout Runtime) {
		runtime.registerRoutine("gist", gistRoutine)
	}

	// `gist(VALUE)`: the method of the value. With no value or several,
	// that of the list of them.
	static func gistRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let method = runtime.symbols.intern("gist")
		if arguments.count == 1 {
			return try runtime.callMethod(method, on: arguments[0])
		}
		var values: [Value] = []
		var index = 0
		while index < arguments.count {
			values.append(arguments[index])
			index += 1
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeList(values))
		return try runtime.callMethod(method, on: list)
	}

	static func muGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let raku = runtime.symbols.intern("raku")
		let perl = runtime.symbols.intern("perl")
		return try objectGist(&runtime, arguments, raku: raku, perl: perl)
	}

	// `muGist` with the symbols of `raku` and `perl` at hand.
	static func objectGist(_ runtime: inout Runtime, _ arguments: Arguments, raku: Symbol, perl: Symbol) throws(Raise) -> Value {
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		if runtime.types.isClass(runtime.heap.typeID(of: runtime.heap.decont(invocant))) {
			// What `.raku` gives, that of the class itself included, under
			// either of its names.
			if let answer = try Support.ownAnswer(&runtime, raku, of: invocant) {
				return answer
			}
			if let answer = try Support.ownAnswer(&runtime, perl, of: invocant) {
				return answer
			}
			return runtime.heap.makeStr(try ObjectForms.instanceForm(&runtime, invocant))
		}
		// A value of a built-in type gets here when this very method is
		// named (`1.Mu::gist`): it shows as its `.raku` does. The code a
		// Whatever star stands for has no such form, and must not fail here:
		// a test that is given one as its condition prints it.
		let value = runtime.heap.decont(invocant)
		let entry = runtime.findMethod(raku, on: value)
		if entry.isPresent && entry.owner != .mu && runtime.typeName(of: value) != Runtime.whateverCodeTypeName {
			return runtime.heap.decont(try runtime.callMethod(raku, on: value))
		}
		return runtime.heap.makeStr("\(runtime.typeName(of: invocant)).new")
	}

	// Whether an object is of a class that inherits from no built-in type
	// but `Cool` and what `Cool` inherits from: such an object has no
	// value of its own that could be shown.
	static func isPlainCool(_ runtime: inout Runtime, _ value: Value) -> Bool {
		guard Support.isDerivedObject(runtime, value), runtime.heap.header(of: value.ref).payloadKind == .null else {
			return false
		}
		for member in runtime.types.mro(of: runtime.heap.typeID(of: value)) {
			if member != .cool && member != .any && member != .mu && !runtime.types.isClass(member) && !runtime.types.isRole(member) {
				return false
			}
		}
		return true
	}

	// `Mu.Str`: a warning for a type object; for a defined object the type
	// name and the identity, which stays fixed because objects never move.
	static func muStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if !runtime.heap.isDefined(invocant) {
			return try undefinedStr(&runtime, invocant)
		}
		if invocant.holdsReference {
			return runtime.heap.makeStr("\(runtime.typeName(of: invocant))<\(invocant.ref.index)>")
		}
		return runtime.heap.makeStr(runtime.typeName(of: invocant))
	}

	// `Cool.gist`: a defined value shows as its `.Str`; an object of a class
	// of the program that is only `Cool` as every other object does.
	static func coolGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		if runtime.heap.isStr(invocant) {
			return invocant
		}
		if isPlainCool(&runtime, runtime.heap.decont(invocant)) {
			return try muGist(&runtime, arguments)
		}
		return runtime.heap.makeStr(try runtime.stringify(invocant))
	}

	static func numStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if invocant.isNum || invocant.isNativeNum {
			return runtime.heap.makeStr(NumText.format(invocant.numValue))
		}
		// The number of an instance of a class derived from `Num`.
		let number = runtime.plainNum(invocant)
		guard number.isNum else {
			return try undefinedStr(&runtime, invocant)
		}
		return runtime.heap.makeStr(NumText.format(number.numValue))
	}

	static func strStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isStr(invocant) else {
			return try undefinedStr(&runtime, invocant)
		}
		return invocant
	}

	static func boolStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard invocant.isBool else {
			return try undefinedStr(&runtime, invocant)
		}
		return runtime.heap.makeStr(invocant.boolValue ? "True" : "False")
	}

	// `Nil` is a type object, but it shows as its name without parentheses.
	static func nilGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.makeStr("Nil")
	}

	static func nilStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.warn(&runtime, "Use of Nil in string context")
		return runtime.heap.makeStr("")
	}
}

/// The decimal text of a `Num`.
enum NumText {
	/// Formats a number the way `Num.Str` does: the shortest digits that
	/// read back as the same number; fixed notation for magnitudes from
	/// 1e-4 up to (not including) 1e16, without a fraction when there is
	/// none; outside that range one digit before the point and a signed
	/// exponent of at least two digits (`1e+16`, `9.9e-05`).
	static func format(_ number: Double) -> String {
		if number.isNaN {
			return "NaN"
		}
		if number.isInfinite {
			return number < 0 ? "-Inf" : "Inf"
		}
		let sign = number.sign == .minus ? "-" : ""
		if number == 0 {
			return sign + "0"
		}
		let (digits, exponent) = shortestDigits(of: number.magnitude)
		if exponent >= -4 && exponent < 16 {
			return sign + fixed(digits, exponent)
		}
		return sign + scientific(digits, exponent)
	}

	// The shortest round-trip digits of a positive finite number, without
	// leading or trailing zeros, and the decimal exponent of the first
	// digit: 1234.5 gives ("12345", 3), 0.00015 gives ("15", -4).
	//
	// The digits come from the standard library's `description`, which
	// produces the shortest round-trip form in either fixed (`1234.5`,
	// `1000000000000000.0`) or exponent (`1.5e-05`) notation; only its
	// layout differs from the one wanted here.
	static func shortestDigits(of number: Double) -> (digits: String, exponent: Int) {
		let text = number.description
		var mantissa = Substring(text)
		var exponent = 0
		if let marker = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
			mantissa = text[..<marker]
			exponent = Int(text[text.index(after: marker)...]) ?? 0
		}
		var whole = mantissa
		var fraction = Substring("")
		if let point = mantissa.firstIndex(of: ".") {
			whole = mantissa[..<point]
			fraction = mantissa[mantissa.index(after: point)...]
		}
		// value = 0.(whole fraction) × 10^(whole.count + exponent)
		var all = Array(whole) + Array(fraction)
		var leadingExponent = whole.count + exponent - 1
		while let first = all.first, first == "0" {
			all.removeFirst()
			leadingExponent -= 1
		}
		while let last = all.last, last == "0" {
			all.removeLast()
		}
		if all.isEmpty {
			return ("0", 0)
		}
		return (String(all), leadingExponent)
	}

	static func fixed(_ digits: String, _ exponent: Int) -> String {
		if exponent < 0 {
			return "0." + String(repeating: "0", count: -exponent - 1) + digits
		}
		let integerCount = exponent + 1
		if digits.count <= integerCount {
			return digits + String(repeating: "0", count: integerCount - digits.count)
		}
		let split = digits.index(digits.startIndex, offsetBy: integerCount)
		return String(digits[..<split]) + "." + String(digits[split...])
	}

	static func scientific(_ digits: String, _ exponent: Int) -> String {
		var text = String(digits.prefix(1))
		if digits.count > 1 {
			text += "." + String(digits.dropFirst())
		}
		let magnitude = String(exponent.magnitude)
		let padded = magnitude.count < 2 ? "0" + magnitude : magnitude
		return text + "e" + (exponent < 0 ? "-" : "+") + padded
	}
}
