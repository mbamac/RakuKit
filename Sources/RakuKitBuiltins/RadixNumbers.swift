// Numbers written in a radix of choice: `:16<FF>`, `:2<1.1*2**10>`,
// `:16('0x20')` and `:60[12, 34, 56]`. The compiler turns the forms it does
// not compute itself into calls of `UNBASE` and `UNBASE_BRACKET`.

import RakuKitCore

extension ExceptionName {
	static let numericConfused = ExceptionName("X::Numeric::Confused")
}

enum RadixNumbers {
	static func install(into runtime: inout Runtime) {
		runtime.defineExceptionType(.numericConfused)
		runtime.registerRoutine("UNBASE", unbase)
		runtime.registerRoutine("UNBASE_BRACKET", unbaseBracket)
	}

	// MARK: UNBASE

	// `UNBASE(RADIX, TEXT)`: the number the text writes in the radix. The
	// text is digits of the radix, optionally a radix point and more
	// digits, optionally a multiplier `*BASE**EXPONENT`; digits may be
	// separated by single underscores. A text that is a number of its own
	// radix (`:2<1110>`), or starts with `0x`, `0o`, `0b` or `0d` whose
	// letter is no digit of the radix, is read as that number instead.
	// The result is an `Int`, or a `Rat` with a radix point. Anything but
	// a string is refused.
	static func unbase(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 1 else {
			throw runtime.fail(.wrongArgumentCount, "UNBASE takes 2 arguments, but got 0")
		}
		let radixValue = runtime.heap.plainInt(runtime.heap.decont(arguments[0]))
		guard radixValue.isInt else {
			throw runtime.raise(.notYetImplemented, "A radix this large is not yet implemented.")
		}
		let radix = Int(radixValue.intValue)
		guard arguments.count == 2 else {
			// `:2()` gives an empty list, `:2(1, 2)` a list of what it got.
			var values: [Value] = []
			var index = 1
			while index < arguments.count {
				values.append(arguments[index])
				index += 1
			}
			let list = runtime.makeList(values)
			throw confused(&runtime, list, radix: radix)
		}
		let argument = runtime.heap.decont(arguments[1])
		guard runtime.heap.isStr(argument) else {
			throw confused(&runtime, argument, radix: radix)
		}
		let text = runtime.heap.string(of: argument)
		let characters = Array(text)
		if let first = characters.first, first == ":" {
			return try Numification.numeric(ofText: text, &runtime)
		}
		if characters.count >= 2, characters[0] == "0", NumberReader.radixOfPrefix(characters[1]) != nil,
			NumberReader.digitValue(characters[1], radix: radix) == nil
		{
			return try Numification.numeric(ofText: text, &runtime)
		}
		return try body(&runtime, text, radix: radix)
	}

	// The failure for a value that is not a string: `:10(42)` wants the
	// text of a number, not the number.
	static func confused(_ runtime: inout Runtime, _ value: Value, radix: Int) -> Raise {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(value)
		let typeName = runtime.typeName(of: value)
		var shown = typeName
		do {
			let symbol = runtime.symbols.intern("raku")
			let raku = try runtime.heap.keep(runtime.callMethod(symbol, on: value))
			shown = try runtime.stringify(raku)
			// The value is shown as the item it was given as: `$[1, 2]`,
			// and the empty list as `$( )`.
			if runtime.heap.isList(value) {
				shown = shown == "()" ? "$( )" : "$" + shown
			}
		} catch {
			// A value without a text of its own is named by its type.
			_ = runtime.takeFault()
		}
		var message = "This call only converts base-\(radix) strings to numbers; value \(shown) is of type \(typeName), so cannot be converted!"
		var isNumber = false
		if runtime.heap.isDefined(value) && !value.isBool {
			let type = runtime.heap.typeID(of: value)
			for numeric in [TypeID.int, .num, .rat, .fatRat] where runtime.types.isSubtype(type, of: numeric) {
				isNumber = true
			}
		}
		if isNumber {
			message += "\n(If you really wanted to convert \(shown) to a base-\(radix) string, use \(shown).base(\(radix)) instead.)"
		}
		let exception = runtime.heap.keep(
			runtime.makeException(
				.numericConfused,
				message: message,
				fields: [(name: "num", value: value), (name: "base", value: .int(Int64(radix)))]
			))
		return runtime.raise(exception: exception)
	}

	/// What a radix text writes, read but not yet computed.
	struct Reading {
		/// All the digits, before and after the radix point.
		var digits: NumberReader.Digits
		/// Number of digits after the radix point.
		var fractionCount: Int
		var hasPoint: Bool
		/// `*BASE**EXPONENT`, when written.
		var base: NumberReader.Digits?
		var exponent: NumberReader.Digits?
	}

	/// Reads a radix text.
	///
	/// - Returns: The reading, or where reading stopped and why. The
	///   position counts characters of the text.
	static func read(_ text: String, radix: Int) -> Result<Reading, Malformed> {
		let characters = Array(text)
		if radix < 2 || radix > 36 {
			return .failure(Malformed(position: 0, reason: "Cannot convert radix of \(radix) (max 36)"))
		}
		let malformed = "malformed base-\(radix) number"
		if characters.isEmpty {
			return .failure(Malformed(position: 0, reason: "base-\(radix) number must begin with valid digits or '.'"))
		}
		var cursor = NumberReader.Cursor(characters: characters, index: 0, end: characters.count)
		let whole = cursor.digits(radix: radix)
		var fraction: [Int] = []
		var hasPoint = false
		if cursor.peek == "." {
			cursor.index += 1
			fraction = cursor.digits(radix: radix)
			if fraction.isEmpty {
				return .failure(Malformed(position: cursor.index, reason: malformed))
			}
			hasPoint = true
		}
		if whole.isEmpty && !hasPoint {
			return .failure(Malformed(position: cursor.index, reason: malformed))
		}
		var reading = Reading(
			digits: NumberReader.Digits(values: (whole + fraction).map { UInt8($0) }, radix: radix, negative: false),
			fractionCount: fraction.count,
			hasPoint: hasPoint
		)
		if cursor.peek == "*" {
			cursor.index += 1
			guard let base = integer(&cursor) else {
				return .failure(Malformed(position: cursor.index, reason: malformed))
			}
			guard cursor.skip("**") else {
				return .failure(Malformed(position: cursor.index, reason: malformed))
			}
			// The exponent has no sign: a number with a negative power of
			// its base is written with a radix point instead.
			guard let exponent = integer(&cursor) else {
				return .failure(Malformed(position: cursor.index, reason: malformed))
			}
			reading.base = base
			reading.exponent = exponent
		}
		if cursor.index != characters.count {
			return .failure(Malformed(position: cursor.index, reason: malformed))
		}
		return .success(reading)
	}

	struct Malformed: Error {
		var position: Int
		var reason: String
	}

	// A whole number in a multiplier: decimal digits, or a radix form
	// `:N<DIGITS>` of its own.
	static func integer(_ cursor: inout NumberReader.Cursor) -> NumberReader.Digits? {
		if cursor.peek != ":" {
			let digits = cursor.digits(radix: 10)
			if digits.isEmpty {
				return nil
			}
			return NumberReader.Digits(values: digits.map { UInt8($0) }, radix: 10, negative: false)
		}
		cursor.index += 1
		var radix = 0
		for digit in cursor.digits(radix: 10) {
			radix = min(radix * 10 + digit, 1_000)
		}
		guard radix >= 2, radix <= 36, cursor.peek == "<" else {
			return nil
		}
		cursor.index += 1
		let digits = cursor.digits(radix: radix)
		guard !digits.isEmpty, cursor.peek == ">" else {
			return nil
		}
		cursor.index += 1
		return NumberReader.Digits(values: digits.map { UInt8($0) }, radix: radix, negative: false)
	}

	// The number a radix text writes, or the failure that says where it
	// went wrong.
	static func body(_ runtime: inout Runtime, _ text: String, radix: Int) throws(Raise) -> Value {
		let reading: Reading
		switch read(text, radix: radix) {
		case .success(let value):
			reading = value
		case .failure(let problem):
			throw Numification.strNumericFailure(&runtime, text: text, position: problem.position, reason: problem.reason)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var numerator = runtime.heap.keep(Numification.integer(&runtime, reading.digits))
		var denominator = Value.int(1)
		if reading.hasPoint {
			let place: [UInt8] = [1] + [UInt8](repeating: 0, count: reading.fractionCount)
			denominator = runtime.heap.keep(runtime.makeInt(digits: place, radix: radix, negative: false))
		}
		if let baseDigits = reading.base, let exponentDigits = reading.exponent {
			let base = runtime.heap.keep(Numification.integer(&runtime, baseDigits))
			let count = runtime.heap.keep(Numification.integer(&runtime, exponentDigits))
			let power = try runtime.heap.keep(runtime.intPower(base, count))
			numerator = try runtime.heap.keep(runtime.intMultiply(numerator, power))
		}
		if !reading.hasPoint {
			return numerator
		}
		return runtime.makeRational(numerator: numerator, denominator: denominator, fat: false)
	}

	// MARK: UNBASE_BRACKET

	// `UNBASE_BRACKET(RADIX, DIGITS)`: the number written by a list of
	// digit values, most significant first, in a radix of any size. The
	// string `.` among them is the radix point; the result is then a
	// `Rat`, otherwise an `Int`.
	static func unbaseBracket(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "UNBASE_BRACKET", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let radixNumber = try runtime.numify(runtime.heap.decont(arguments[0]))
		let radix = try runtime.heap.keep(NumberConversions.truncatedInteger(&runtime, radixNumber))
		let source = try runtime.heap.keep(ListOrdering.elements(&runtime, runtime.heap.decont(arguments[1])))
		let items = ListOrdering.values(runtime, of: source)
		let total = runtime.heap.protect(.int(0))
		var fractionCount = 0
		var hasPoint = false
		for item in items {
			if runtime.heap.isStr(item) && runtime.heap.string(of: item) == "." && !hasPoint {
				hasPoint = true
				continue
			}
			let number = try runtime.numify(item)
			let digit = try runtime.heap.keep(NumberConversions.truncatedInteger(&runtime, number))
			let current = runtime.heap.scopedRoot(total)
			let shifted = try runtime.heap.keep(runtime.intMultiply(current, radix))
			let sum = runtime.intAdd(shifted, digit)
			runtime.heap.setScopedRoot(total, to: sum)
			if hasPoint {
				fractionCount += 1
			}
		}
		let value = runtime.heap.scopedRoot(total)
		if !hasPoint {
			return value
		}
		let denominator = try runtime.intPower(radix, .int(Int64(fractionCount)))
		return runtime.makeRational(numerator: value, denominator: denominator, fat: false)
	}
}
