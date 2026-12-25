// `Rat` and `FatRat`: their methods, their constructor, and the rational
// arithmetic of the operators that are not core instructions (`/`, `**`,
// `div`, `mod`, `abs`).
//
// The objects, the creation of arithmetic results and `+ - * %`, negation
// and the comparisons live in the core; everything here ends in one of its
// two creation points: `makeRationalResult` for arithmetic (reduces, and
// gives a `Rat` with a too large denominator up for a `Num`) and
// `makeRational` for the constructor, `succ` and `pred` (reduces only).

import RakuKitCore

enum Rationals {
	static func install(into runtime: inout Runtime) {
		for type in [TypeID.rat, TypeID.fatRat] {
			runtime.addMethod("numerator", to: type, ratNumerator)
			runtime.addMethod("denominator", to: type, ratDenominator)
			runtime.addMethod("Num", to: type, ratNum)
			runtime.addMethod("Int", to: type, ratInt)
			runtime.addMethod("Numeric", to: type, ratNumeric)
			// Without its own method a defined rational would be true even
			// when it is zero.
			runtime.addMethod("Bool", to: type, ratBool)
			runtime.addMethod("succ", to: type, ratSucc)
			runtime.addMethod("pred", to: type, ratPred)
			runtime.addMethod("Str", to: type, ratStr)
			runtime.addMethod("gist", to: type, ratGist)
			runtime.addMethod("raku", to: type, ratRaku)
		}
		runtime.addMethod("new", to: .rat, ratNew)
		runtime.addMethod("new", to: .fatRat, fatRatNew)
	}

	// MARK: Methods

	// The attributes of a type object do not exist.
	static func noAttributes(_ runtime: inout Runtime, _ invocant: Value) -> Raise {
		runtime.raise(.adHoc, "Cannot look up attributes in a \(runtime.typeName(of: invocant)) type object. Did you forget a '.new'?")
	}

	static func ratNumerator(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isRational(invocant) else {
			throw noAttributes(&runtime, invocant)
		}
		return runtime.heap.numerator(of: invocant)
	}

	static func ratDenominator(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isRational(invocant) else {
			throw noAttributes(&runtime, invocant)
		}
		return runtime.heap.denominator(of: invocant)
	}

	static func ratNum(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isRational(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "Num", "Rational", invocant)
		}
		return .num(runtime.rationalToNum(invocant))
	}

	static func ratInt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isRational(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "Int", "Rational", invocant)
		}
		if runtime.intIsZero(runtime.heap.denominator(of: invocant)) {
			// A failure, which throws only when it is used.
			throw runtime.asFailure(Support.divisionByZero(&runtime, dividend: nil, numerator: nil, "when calling .Int on Rational"))
		}
		return try truncated(&runtime, invocant)
	}

	static func ratNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isRational(invocant) else {
			// The type object is the zero of its own type.
			try Support.warnUndefinedNumeric(&runtime, invocant)
			let fat = runtime.types.isSubtype(runtime.heap.typeID(of: invocant), of: .fatRat)
			return runtime.makeRational(numerator: .int(0), denominator: .int(1), fat: fat)
		}
		return invocant
	}

	// Zero is false, 0/0 included; 1/0 is true.
	static func ratBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isRational(invocant) else {
			return .bool(false)
		}
		return .bool(!runtime.intIsZero(runtime.heap.numerator(of: invocant)))
	}

	static func ratSucc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try step(&runtime, arguments[0], up: true)
	}

	static func ratPred(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try step(&runtime, arguments[0], up: false)
	}

	static func ratStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isRational(invocant) else {
			return try TextForms.undefinedStr(&runtime, invocant)
		}
		let text = try RationalText.string(&runtime, invocant)
		return runtime.heap.makeStr(text)
	}

	static func ratGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isRational(invocant) else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		let text = try RationalText.string(&runtime, invocant)
		return runtime.heap.makeStr(text)
	}

	static func ratRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isRational(invocant) else {
			return runtime.heap.makeStr(runtime.typeName(of: invocant))
		}
		let text = RationalText.raku(&runtime, invocant)
		return runtime.heap.makeStr(text)
	}

	static func ratNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try construct(&runtime, arguments, fat: false)
	}

	static func fatRatNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try construct(&runtime, arguments, fat: true)
	}

	// `Rat.new(nu = 0, de = 1)`: both parts are `Int`s; the fraction is
	// reduced and keeps its kind however large the denominator.
	static func construct(_ runtime: inout Runtime, _ arguments: Arguments, fat: Bool) throws(Raise) -> Value {
		if arguments.count > 3 {
			throw runtime.fail(.wrongArgumentCount, "Too many positionals passed; expected 1 to 3 arguments but got \(arguments.count)")
		}
		var numerator = Value.int(0)
		var denominator = Value.int(1)
		if arguments.count > 1 {
			numerator = try integerParameter(&runtime, arguments[1], "nu")
		}
		if arguments.count > 2 {
			denominator = try integerParameter(&runtime, arguments[2], "de")
		}
		// Both parts come from the arguments, which the caller roots.
		let made = runtime.makeRational(numerator: numerator, denominator: denominator, fat: fat)
		if runtime.intIsZero(denominator) {
			// A fraction without a denominator is of the built-in type
			// whatever class the constructor was called on.
			return made
		}
		return try Support.asInstance(&runtime, made, of: arguments[0])
	}

	// A parameter declared `Int:D`: a defined `Int` (a `Bool` is one) and
	// nothing else, without coercion.
	static func integerParameter(_ runtime: inout Runtime, _ argument: Value, _ name: String) throws(Raise) -> Value {
		let value = runtime.heap.decont(argument)
		if value.isBool {
			return .int(value.boolValue ? 1 : 0)
		}
		if runtime.heap.isInteger(value) {
			return value
		}
		if Allomorphs.isAllomorph(runtime, value) {
			let number = Allomorphs.numericPart(runtime, value)
			if runtime.heap.isInteger(number) {
				return number
			}
		}
		if Support.isTypeObject(runtime, value) && runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .int) {
			let type = runtime.typeName(of: value)
			let text = "Parameter '\(name)' of routine 'new' must be an object instance of type 'Int', not a type object of type '\(type)'.  Did you forget a '.new'?"
			throw runtime.raise(
				.invalidConcreteness, Support.wrapWords(text),
				fields: [FaultField("expected", .string("Int")), FaultField("got", .string(type))])
		}
		let shown = describe(&runtime, value)
		throw Support.bindingFailure(&runtime, parameter: name, expected: "Int", got: shown)
	}

	// A value the way a type check failure shows it: the type, and in
	// parentheses the value as code would write it.
	static func describe(_ runtime: inout Runtime, _ value: Value) -> String {
		let name = runtime.typeName(of: value)
		if Support.isTypeObject(runtime, value) {
			return name
		}
		if runtime.heap.isStr(value) {
			return "\(name) (\"\(runtime.heap.string(of: value))\")"
		}
		if runtime.heap.isRational(value) {
			return "\(name) (\(RationalText.raku(&runtime, value)))"
		}
		return runtime.describeForMessage(value)
	}

	// MARK: Arithmetic

	/// True for a defined `FatRat`.
	static func isFat(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		guard runtime.heap.isRational(value) else {
			return false
		}
		return runtime.heap.isFatRational(value)
	}

	/// A rational truncated toward zero: its `.Int`.
	///
	/// - Throws: ``Raise`` for a zero denominator.
	static func truncated(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Value {
		let numerator = runtime.heap.numerator(of: value)
		let denominator = runtime.heap.denominator(of: value)
		if runtime.intIsZero(denominator) {
			throw Support.divisionByZero(&runtime, dividend: nil, numerator: nil, "when calling .Int on Rational")
		}
		if numerator.isInt && denominator.isInt {
			// The denominator is positive, so the hardware division, which
			// rounds toward zero, cannot overflow.
			return .int(numerator.intValue / denominator.intValue)
		}
		let top = BigNumbers.integer(runtime, numerator)
		let bottom = BigNumbers.integer(runtime, denominator)
		let magnitude = BigNumbers.magnitude(top).floorDivided(by: bottom).quotient
		return BigNumbers.value(&runtime, top.isNegative ? -magnitude : magnitude)
	}

	/// `abs` of a rational: the same fraction and kind with the sign
	/// dropped. Like negation it does not give a `Rat` up for a `Num`, and
	/// an instance of a class stays one, with the attributes it has.
	static func absolute(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Value {
		let numerator = runtime.heap.numerator(of: value)
		if runtime.intSign(numerator) >= 0 {
			return value
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(value)
		let fat = isFat(runtime, value)
		let positive = runtime.intAbsolute(numerator)
		// `value` is rooted above, and its denominator with it.
		let denominator = runtime.heap.denominator(of: value)
		let made = runtime.makeRational(numerator: positive, denominator: denominator, fat: fat)
		guard runtime.types.isClass(runtime.heap.typeID(of: value)) else {
			return made
		}
		let instance = runtime.heap.keep(try Support.asInstance(&runtime, made, of: value))
		try runtime.cloneAttributes(of: value, into: instance)
		return instance
	}

	// `succ` and `pred`: one added to or taken from the value, of the same
	// type and without giving a `Rat` up for a `Num`. The result for an
	// instance of a class has no value in the attributes of the class.
	static func step(_ runtime: inout Runtime, _ invocant: Value, up: Bool) throws(Raise) -> Value {
		guard runtime.heap.isRational(invocant) else {
			throw runtime.raise(
				.numericUninitialized,
				"Use of uninitialized value of type \(runtime.typeName(of: invocant)) in numeric context"
			)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(invocant)
		let fat = isFat(runtime, invocant)
		let numerator = runtime.heap.numerator(of: invocant)
		let denominator = runtime.heap.denominator(of: invocant)
		// n ± d has no divisor in common with d that n has not, so the
		// fraction stays reduced; a zero denominator leaves it unchanged.
		let moved = up ? runtime.intAdd(numerator, denominator) : runtime.intSubtract(numerator, denominator)
		let made = runtime.makeRational(numerator: moved, denominator: denominator, fat: fat)
		return try Support.asInstance(&runtime, made, of: invocant)
	}

	/// `lhs / rhs` for operands of which one is a rational and the other a
	/// rational or an `Int`.
	static func divide(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) -> Value {
		let leftFat = isFat(runtime, lhs)
		let rightFat = isFat(runtime, rhs)
		let fat = leftFat || rightFat
		let a = runtime.rationalParts(of: lhs)
		let b = runtime.rationalParts(of: rhs)
		if a.numerator.isInt && a.denominator.isInt && b.numerator.isInt && b.denominator.isInt {
			// Products of two 64-bit parts always fit in 128 bits.
			let numerator = Int128(a.numerator.intValue) * Int128(b.denominator.intValue)
			let denominator = Int128(a.denominator.intValue) * Int128(b.numerator.intValue)
			return runtime.makeRationalResult(wideNumerator: numerator, wideDenominator: denominator, fat: fat)
		}
		// The parts are copied out before anything is allocated, so the
		// operands need no protection.
		let x = BigNumbers.parts(runtime, a)
		let y = BigNumbers.parts(runtime, b)
		return BigNumbers.rational(&runtime, x.numerator * y.denominator, x.denominator * y.numerator, fat: fat, degrade: true)
	}

	/// A rational to an integer power: numerator and denominator raised
	/// separately, the result made by the arithmetic creation point. A
	/// negative power is the reciprocal.
	///
	/// - Throws: ``Raise`` when a part of the power is too long: a numeric
	///   overflow for a positive exponent, an underflow for a negative one.
	static func power(_ runtime: inout Runtime, _ base: Value, _ exponent: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(base)
		runtime.heap.protect(exponent)
		let fat = isFat(runtime, base)
		let parts = runtime.rationalParts(of: base)
		let negative = runtime.intSign(exponent) < 0
		let count = negative ? runtime.intNegate(exponent) : exponent
		runtime.heap.protect(count)
		let top: Value
		let bottom: Value
		do {
			top = try runtime.intPower(parts.numerator, count)
			runtime.heap.protect(top)
			bottom = try runtime.intPower(parts.denominator, count)
			runtime.heap.protect(bottom)
		} catch {
			if negative {
				_ = runtime.takeFault()
				throw runtime.raise(.numericUnderflow, "Numeric underflow")
			}
			throw error
		}
		if negative {
			return runtime.makeRationalResult(numerator: bottom, denominator: top, fat: fat)
		}
		return runtime.makeRationalResult(numerator: top, denominator: bottom, fat: fat)
	}

	/// `a mod b` when a rational is involved: `a - (a div b) · b`, where
	/// `div` divides the integer parts of both operands.
	///
	/// - Throws: ``Raise`` when an operand has a zero denominator or the
	///   integer part of `b` is zero.
	static func modulo(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(lhs)
		runtime.heap.protect(rhs)
		let left = try NumberConversions.truncatedInteger(&runtime, lhs)
		runtime.heap.protect(left)
		let right = try NumberConversions.truncatedInteger(&runtime, rhs)
		if runtime.intIsZero(right) {
			throw NumberConversions.divisionByZero(&runtime, lhs, "using div")
		}
		// From here on nothing is allocated until the result is made.
		let wholeQuotient = runtime.intFloorDivide(left, right)
		let quotient = BigNumbers.integer(runtime, wholeQuotient)
		let leftFat = isFat(runtime, lhs)
		let rightFat = isFat(runtime, rhs)
		let fat = leftFat || rightFat
		let leftParts = runtime.rationalParts(of: lhs)
		let rightParts = runtime.rationalParts(of: rhs)
		let a = BigNumbers.parts(runtime, leftParts)
		let b = BigNumbers.parts(runtime, rightParts)
		let numerator = a.numerator * b.denominator - quotient * b.numerator * a.denominator
		return BigNumbers.rational(&runtime, numerator, a.denominator * b.denominator, fat: fat, degrade: true)
	}
}

/// Conversions between the runtime's `Int` values and ``BigInteger``, for
/// the computations of this module that combine several large numbers.
///
/// Working on Swift values keeps such a computation away from the heap: it
/// allocates only when its result is made, so nothing in between needs
/// rooting. The cost is a copy of every operand, which is why the common
/// cases of small numbers are computed on machine integers instead.
enum BigNumbers {
	/// An `Int` of either form (or a `Bool`) as a ``BigInteger``.
	static func integer(_ runtime: borrowing Runtime, _ value: Value) -> BigInteger {
		if value.isInt {
			return BigInteger(value.intValue)
		}
		if value.isBool {
			return BigInteger(value.boolValue ? 1 : 0)
		}
		return BigInteger(copying: runtime.heap.bigIntView(value))
	}

	/// The magnitude of a number.
	static func magnitude(_ number: BigInteger) -> BigInteger {
		number.isNegative ? -number : number
	}

	/// The `Int` value of a ``BigInteger``, small when it fits in 64 bits.
	/// The result is not rooted.
	static func value(_ runtime: inout Runtime, _ number: BigInteger) -> Value {
		if let small = number.int64Value {
			return .int(small)
		}
		let mark = runtime.intWorkspace.mark()
		let view = IntArithmetic.view(copying: number.limbs, negative: number.isNegative, &runtime.intWorkspace)
		let value = runtime.heap.makeInt(view)
		runtime.intWorkspace.release(mark)
		return value
	}

	/// Numerator and denominator read out of the heap.
	static func parts(_ runtime: borrowing Runtime, _ parts: (numerator: Value, denominator: Value)) -> (numerator: BigInteger, denominator: BigInteger) {
		(integer(runtime, parts.numerator), integer(runtime, parts.denominator))
	}

	/// The rational `numerator / denominator`, made by the arithmetic
	/// creation point when `degrade` is set and by the constructor's
	/// otherwise. The result is not rooted.
	static func rational(_ runtime: inout Runtime, _ numerator: BigInteger, _ denominator: BigInteger, fat: Bool, degrade: Bool) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let top = value(&runtime, numerator)
		runtime.heap.protect(top)
		let bottom = value(&runtime, denominator)
		if degrade {
			return runtime.makeRationalResult(numerator: top, denominator: bottom, fat: fat)
		}
		return runtime.makeRational(numerator: top, denominator: bottom, fat: fat)
	}
}
