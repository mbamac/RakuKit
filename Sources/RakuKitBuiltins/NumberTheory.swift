// `polymod`, `expmod`, `is-prime`, `msb` and `lsb`.

import RakuKitCore

enum NumberTheory {
	static func install(into runtime: inout Runtime) {
		for type in [TypeID.int, .num, .rat, .fatRat] {
			runtime.addMethod("polymod", to: type, polymod)
		}
		runtime.addMethod("expmod", to: .int, expmodMethod)
		runtime.registerRoutine("expmod", expmodRoutine)
		runtime.addMethod("is-prime", to: .cool, isPrime)
		runtime.registerRoutine("is-prime", isPrime)
		runtime.addMethod("msb", to: .int, msb)
		runtime.registerRoutine("msb", msb)
		runtime.addMethod("lsb", to: .int, lsb)
		runtime.registerRoutine("lsb", lsb)
	}

	// MARK: Primes and bits

	// `.is-prime` and `is-prime(…)`: whether the number is a prime. A
	// value that is not a whole number is not one; text is read as a
	// number first, and a complex number must stand for a real one.
	static func isPrime(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "is-prime", &runtime)
		let value = runtime.heap.decont(arguments[0])
		if NumericFunctions.isNumberTypeObject(runtime, value) {
			throw Support.typeObjectInvocant(&runtime, "is-prime", runtime.typeName(of: value), value)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = runtime.heap.keep(try runtime.numify(value))
		var whole = number
		if number.isNum {
			guard number.numValue.isFinite, number.numValue == number.numValue.rounded(),
				let converted = runtime.intFromNum(number.numValue)
			else {
				return .bool(false)
			}
			whole = runtime.heap.keep(converted)
		} else if runtime.heap.isRational(number) {
			let parts = runtime.rationalParts(of: number)
			guard parts.denominator == .int(1) else {
				return .bool(false)
			}
			whole = parts.numerator
		}
		return .bool(runtime.intIsProbablePrime(whole))
	}

	// The integer `msb` and `lsb` look at.
	static func bitOperand(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String) throws(Raise) -> Value {
		try Support.expect(1, arguments, name, &runtime)
		let value = runtime.heap.decont(arguments[0])
		if value.isBool {
			return .int(value.boolValue ? 1 : 0)
		}
		if Support.isTypeObject(runtime, value) {
			throw Support.typeObjectInvocant(&runtime, name, "Int", value)
		}
		let number = try runtime.numify(value)
		guard runtime.heap.isInteger(number) else {
			throw Support.noMatch(&runtime, name, arguments, signatures: ["(Int:D $:: *%_)"])
		}
		return number
	}

	// The position of the highest bit, `Nil` for 0. A negative number is
	// taken in two's complement: the highest bit that differs from the
	// sign, which for -1 is 0.
	static func msb(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = runtime.heap.keep(try bitOperand(&runtime, arguments, "msb"))
		if runtime.intIsZero(number) {
			return runtime.nilValue
		}
		if runtime.intSign(number) > 0 {
			return .int(Int64(runtime.intBitLength(number) - 1))
		}
		// The bits of |n| - 1; for -1 there are none.
		let below = runtime.heap.keep(runtime.intAbsolute(number))
		let magnitude = runtime.intSubtract(below, .int(1))
		return .int(Int64(runtime.intBitLength(magnitude)))
	}

	// The position of the lowest bit, `Nil` for 0.
	static func lsb(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try bitOperand(&runtime, arguments, "lsb")
		guard let position = runtime.intTrailingZeroBits(number) else {
			return runtime.nilValue
		}
		return .int(Int64(position))
	}

	// MARK: expmod

	// The routine takes anything that has an `.Int`.
	static func expmodRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(3, arguments, "expmod", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let base = runtime.heap.keep(try NumericOperators.integer(&runtime, arguments[0]))
		let exponent = runtime.heap.keep(try NumericOperators.integer(&runtime, arguments[1]))
		let modulus = runtime.heap.keep(try NumericOperators.integer(&runtime, arguments[2]))
		return try powerModulo(&runtime, base, exponent, modulus)
	}

	// The method takes `Int`s only.
	static func expmodMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(3, arguments, "expmod", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let base = runtime.heap.keep(try NumericOperators.integer(&runtime, arguments[0]))
		let exponent = runtime.heap.keep(try Rationals.integerParameter(&runtime, arguments[1], "base"))
		let modulus = runtime.heap.keep(try Rationals.integerParameter(&runtime, arguments[2], "mod"))
		return try powerModulo(&runtime, base, exponent, modulus)
	}

	// `base ** exponent` modulo a positive modulus, from 0 up to it. A
	// negative exponent raises the inverse of the base. The operands are
	// rooted.
	static func powerModulo(_ runtime: inout Runtime, _ base: Value, _ exponent: Value, _ modulus: Value) throws(Raise) -> Value {
		if runtime.intSign(modulus) <= 0 {
			throw runtime.raise(.adHoc, "expmod needs a positive modulus")
		}
		if runtime.intCompare(modulus, .int(1)) == 0 {
			return .int(0)
		}
		if runtime.intSign(exponent) >= 0 {
			return try runtime.intPowerModulo(base, exponent, modulus)
		}
		guard let inverse = runtime.intInverseModulo(base, modulus) else {
			throw runtime.raise(.adHoc, "expmod: the number has no inverse for this modulus")
		}
		let root = runtime.heap.keep(inverse)
		let count = runtime.heap.keep(runtime.intNegate(exponent))
		return try runtime.intPowerModulo(root, count, modulus)
	}

	// MARK: polymod

	// The divisors of `polymod`, one at a time: the arguments, a list or a
	// sequence among them giving its values as they are asked for.
	struct Divisors {
		var sources: [(value: Value, isSequence: Bool, isLazy: Bool)] = []
		var current = 0
		var index = 0

		// Whether a divisor comes from a source that says it is lazy.
		var isLazy: Bool {
			sources.contains { $0.isLazy }
		}

		// The next divisor, not rooted; `nil` when there are no more.
		mutating func next(_ runtime: inout Runtime) throws(Raise) -> Value? {
			while current < sources.count {
				let source = sources[current]
				if !source.isSequence {
					current += 1
					return source.value
				}
				let value = try runtime.seqValue(source.value, at: index)
				if !value.isAbsent {
					index += 1
					return runtime.heap.decont(value)
				}
				current += 1
				index = 0
			}
			return nil
		}
	}

	// `.polymod(DIVISORS)`: the remainders of dividing by one divisor after
	// another, and what is left. A divisor of 1 ends the division; so does
	// running out of a lazy list of divisors, or nothing left to divide,
	// without a zero at the end.
	static func polymod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "polymod", runtime.typeName(of: invocant), invocant)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var rest = runtime.heap.keep(try runtime.numify(invocant))
		if isNegative(&runtime, rest) {
			let shown = try runtime.stringify(rest)
			let fields = [
				FaultField("what", .string("invocant to polymod")), FaultField("got", .number(shown)),
				FaultField("range", .string("0..^Inf")),
			]
			throw runtime.asFailure(runtime.raise(.outOfRange, "invocant to polymod out of range. Is: \(shown), should be in 0..^Inf", fields: fields))
		}
		var divisors = Divisors()
		var position = 1
		while position < arguments.count {
			let value = runtime.heap.decont(arguments[position])
			if runtime.isSeq(value) || runtime.isRange(value) || runtime.heap.isList(value) {
				let isLazy = runtime.isLazySource(value)
				let sequence = runtime.heap.keep(try runtime.makeSeq(over: value))
				divisors.sources.append((sequence, true, isLazy))
			} else {
				divisors.sources.append((value, false, false))
			}
			position += 1
		}
		guard let remainder = runtime.findRoutine("infix:<%>"), let subtract = runtime.findRoutine("infix:<->"),
			let divide = runtime.findRoutine("infix:</>")
		else {
			throw runtime.raise(.internalError, "An arithmetic routine is missing")
		}
		let isLazy = divisors.isLazy
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		let restRoot = runtime.heap.protect(rest)
		while true {
			let turn = runtime.heap.openScope()
			defer { runtime.heap.closeScope(turn) }
			rest = runtime.heap.scopedRoot(restRoot)
			guard let next = try divisors.next(&runtime) else {
				runtime.listPush(result, rest)
				break
			}
			let given = runtime.heap.keep(next)
			if NumericFunctions.isNumberTypeObject(runtime, given) {
				throw runtime.raise(.numericUninitialized, "Use of uninitialized value of type \(runtime.typeName(of: given)) in numeric context")
			}
			let divisor = runtime.heap.keep(try runtime.numify(given))
			// An `Int` divided by an `Int` stays one; anything else goes
			// by `%` and `/`, and so does what such a step left.
			let whole = runtime.heap.isInteger(rest) && runtime.heap.isInteger(divisor)
			if !(try runtime.truth(of: divisor)) {
				throw NumberConversions.divisionByZero(&runtime, rest, "using polymod")
			}
			let value: Value
			let quotient: Value
			if whole {
				if runtime.intCompare(divisor, .int(1)) <= 0 {
					runtime.listPush(result, rest)
					break
				}
				let both = runtime.intDivideWithRemainder(rest, divisor)
				value = runtime.heap.keep(both.remainder)
				quotient = runtime.heap.keep(both.quotient)
			} else {
				if Ordering.double(&runtime, divisor) == 1 {
					runtime.listPush(result, rest)
					break
				}
				value = runtime.heap.keep(try runtime.callNative(remainder, [rest, divisor]))
				let difference = runtime.heap.keep(try runtime.callNative(subtract, [rest, value]))
				quotient = runtime.heap.keep(try runtime.callNative(divide, [difference, divisor]))
			}
			runtime.heap.setScopedRoot(restRoot, to: quotient)
			let hasRemainder = try runtime.truth(of: value)
			if isLazy && !hasRemainder {
				if !(try runtime.truth(of: quotient)) {
					break
				}
			}
			// A remainder of zero is the `Int` 0 whatever divided.
			runtime.listPush(result, hasRemainder ? value : .int(0))
		}
		return runtime.makeSeq(of: result)
	}

	static func isNegative(_ runtime: inout Runtime, _ number: Value) -> Bool {
		if runtime.heap.isInteger(number) {
			return runtime.intSign(runtime.heap.plainInt(number)) < 0
		}
		return Ordering.double(&runtime, number) < 0
	}
}
