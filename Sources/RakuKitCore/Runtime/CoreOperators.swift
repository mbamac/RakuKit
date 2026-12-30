// The operators the virtual machine has instructions for: their complete
// semantics, callable as routines, and the pattern for adding more.

/// The operators of the core, as native functions.
///
/// This file is the pattern for built-in routines: operators and functions
/// that compiled code calls by name.
///
/// **A routine without an instruction** (most of them: `abs`, `say`,
/// `infix:<+|>`, `infix:<eq>`) is one native function and one registration:
///
/// ```swift
/// static func prefixNot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
/// 	try expect(1, arguments, "prefix:<!>", &runtime)
/// 	return .bool(!(try runtime.truth(of: arguments[0])))
/// }
/// …
/// runtime.registerRoutine("prefix:<!>", prefixNot)
/// ```
///
/// The compiler finds the routine with `findRoutine` and emits a native
/// call. The rules of ``CoreMethods`` apply unchanged: arguments are rooted
/// by the caller, values the function creates and keeps across an
/// allocation are protected in a scope, failure is a thrown `Raise`. Unlike
/// a method's invocant, *every* argument of a routine can be a container:
/// read values with `runtime.heap.decont(_:)`.
///
/// A module outside the core (the built-in library) offers one public
/// function, `installBuiltins(into: inout Runtime)`, that makes all its
/// `registerRoutine` and `addMethod` calls. Whoever creates the runtime
/// calls it right after `Runtime.init`; there is no global list of
/// built-ins.
///
/// **A routine with an inline path** has, in addition, an opcode. The rule
/// that keeps the two honest: *the native function is the definition, the
/// instruction is a shortcut*. The case in the loop handles the operand
/// kinds worth handling inline (two small `Int`s, two `Num`s) and for
/// everything else, overflow included, calls the same Swift function the
/// routine is registered with. To add one:
///
/// 1. write the full semantics as a function here (`arithmetic`, `compare`
///    and `concat` are the examples) and register its routine in
///    `installCoreOperators`;
/// 2. add the opcode to `Opcode` with its operand shape;
/// 3. add the case to the loop in `Execute.swift`: inline path first, then
///    the call of the function from step 1;
/// 4. have the benchmark guard measured before and after — a new case
///    changes the code of the whole loop.
///
/// Coercions go through methods, as the language defines them: an operand
/// that is not a number is asked for `.Numeric`, one that is not a string
/// for `.Str`. An operator therefore learns a new type when that type gets
/// the method, not by growing a case here.
///
/// **Numbers come in four kinds**, and ``Runtime/numericOperands(_:_:)``
/// sorts a pair of operands into the arithmetic it calls for (see
/// ``NumericOperands``). `arithmetic` below is the worked example of an
/// operator over all four; a numeric operator elsewhere follows it case by
/// case, with the `Int` cases calling the `int…` functions of the runtime
/// and the rational case ending in
/// ``Runtime/makeRationalResult(numerator:denominator:fat:)``.
enum CoreOperators {
	enum Arithmetic {
		case add, sub, mul, mod
	}

	enum Relation {
		case equal, less, lessOrEqual, greater, greaterOrEqual
	}

	// MARK: Coercion

	// A number that is a heap object: a big Int, a Rat, a FatRat or a
	// Complex.
	@inline(__always)
	static func isNumberObject(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let kind = runtime.heap.header(of: value.ref).payloadKind.raw
		return kind == PayloadKind.bigInt.raw || kind == PayloadKind.rational.raw || kind == PayloadKind.complex.raw
	}

	// The real number of one operand: an Int of either form, a Num or a
	// rational. This is what nearly every caller can compute with; a
	// complex number is taken for the real number it stands for, or
	// refused (`Runtime.realPart(ofComplex:)`).
	static func numeric(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Value {
		let value = runtime.heap.decont(operand)
		if value.isInt || value.isNum {
			return value
		}
		let number = try coerced(&runtime, value)
		if runtime.heap.isComplex(number) {
			return .num(try runtime.realPart(ofComplex: number))
		}
		return number
	}

	// The number of one operand, of any kind: an Int of either form, a
	// Num, a rational or a Complex. `Bool` is an `Int` and needs no method
	// call; anything that is not a number is asked for `.Numeric`.
	static func coerced(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Value {
		let value = runtime.heap.decont(operand)
		if value.isInt || value.isNum {
			return value
		}
		if value.isBool {
			return .int(value.boolValue ? 1 : 0)
		}
		if value.isNativeInt {
			return .int(value.intValue)
		}
		if value.isNativeNum {
			return .num(value.numValue)
		}
		if isNumberObject(runtime, value) {
			return value
		}
		if runtime.isNumBox(value) {
			// An instance of a class derived from `Num` is the number it
			// holds, as one of a class derived from `Int` is by its form.
			return runtime.heap.field(value.ref, NumBoxLayout.value)
		}
		try runtime.produceAhead(of: value, Int.max)
		let answer: Value
		do {
			answer = try runtime.callMethod(runtime.names.numeric, on: value)
		} catch {
			// A number is needed here and now: what the method meant to
			// hand back as a failure is thrown instead.
			runtime.failureIsPending = false
			throw Raise()
		}
		let coerced = runtime.heap.decont(answer)
		if runtime.isFailure(coerced) {
			// The value could not be turned into a number, and here a
			// number is needed: the failure is used, which throws it. It
			// lies nowhere but in this frame, and nothing allocates
			// before its exception is the pending one.
			throw runtime.raise(failure: coerced)
		}
		if coerced.isInt || coerced.isNum || isNumberObject(runtime, coerced) {
			// The type object of `Complex` counts as the complex zero,
			// whatever zero the method that warned about it gave.
			if value.isObject, !runtime.heap.isComplex(coerced), runtime.heap.header(of: value.ref).isTypeObject,
				runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .complex)
			{
				return runtime.makeComplex(ComplexNumber(re: 0, im: 0))
			}
			return coerced
		}
		if coerced != value, coerced.isBool || coerced.isObject {
			return try coercedFurther(&runtime, coerced)
		}
		return try bridged(&runtime, value, coerced)
	}

	// What `.Numeric` gave when that is no number and not the operand
	// itself: a text is numified, a `Bool` counts as 0 or 1, and another
	// object is asked in turn. A row of objects that never ends in a
	// number is given up on.
	@inline(never)
	static func coercedFurther(_ runtime: inout Runtime, _ first: Value) throws(Raise) -> Value {
		var answer = first
		var round = 0
		while round < 16 {
			if answer.isInt || answer.isNum {
				return answer
			}
			if answer.isBool {
				return .int(answer.boolValue ? 1 : 0)
			}
			if isNumberObject(runtime, answer) {
				return answer
			}
			if runtime.heap.isStr(answer) {
				// The number the text stands for, or its failure, thrown.
				return try coerced(&runtime, answer)
			}
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			runtime.heap.protect(answer)
			let given: Value
			do {
				given = try runtime.callMethod(runtime.names.numeric, on: answer)
			} catch {
				runtime.failureIsPending = false
				throw Raise()
			}
			let next = runtime.heap.decont(given)
			if runtime.isFailure(next) {
				throw runtime.raise(failure: next)
			}
			if next == answer {
				return try bridged(&runtime, answer, next)
			}
			// Nothing allocates between here and the protection above.
			answer = next
			round += 1
		}
		throw runtime.fail(.invalidOperand, "Numeric of \(runtime.typeName(of: first)) never gives a number")
	}

	// The number behind an object that is a real number by its role and
	// not by its form: an instance of a class that does `Real` gives
	// itself as its `.Numeric`, and the number to compute with as its
	// `.Bridge`. Such an object is computed with as a `Num`: whatever
	// real number `Bridge` gives, an `Int` or a rational included, is
	// turned into one, and what is no number is numified first. An object
	// that gives itself as its bridge has no number.
	//
	// The names are looked up here, on a way few operands take, and not
	// kept with the names the loop reads.
	@inline(never)
	static func bridged(_ runtime: inout Runtime, _ value: Value, _ coerced: Value) throws(Raise) -> Value {
		if coerced.isObject, !runtime.heap.header(of: coerced.ref).isTypeObject,
			let real = runtime.findType(named: "Real"), let bridge = runtime.symbols.lookup("Bridge")
		{
			let type = runtime.heap.typeID(of: coerced)
			if type != .null, runtime.typeConforms(type, to: real), runtime.findMethod(bridge, on: coerced).isPresent {
				// The call keeps its receiver alive.
				var answer = runtime.heap.decont(try runtime.callMethod(bridge, on: coerced))
				if !(answer.isInt || answer.isNum || isNumberObject(runtime, answer)) {
					guard answer != coerced else {
						throw runtime.fail(
							.invalidOperand,
							"Bridge of \(runtime.typeName(of: coerced)) returned the object itself instead of a number"
						)
					}
					// A text, or another object with a number of its own.
					answer = try CoreOperators.coerced(&runtime, answer)
				}
				if answer.isNum || runtime.heap.isComplex(answer) {
					return answer
				}
				return .num(runtime.double(ofNumber: answer))
			}
		}
		throw runtime.fail(.invalidOperand, "Numeric of \(runtime.typeName(of: value)) returned \(runtime.typeName(of: coerced)), which the interpreter cannot compute with yet")
	}

	// The type object of a number type (`Int`, `Num`, `Rat`, `FatRat`) as
	// an operand of an operator of two numbers is an error, not a 0 with a
	// warning: the operator has no candidate for it. Other type objects
	// (`Any`, `Str`) still count as 0, with the warning their `.Numeric`
	// gives, and so does a number type object for a prefix.
	@inline(__always)
	static func refuseNumberTypeObject(_ runtime: inout Runtime, _ operand: Value) throws(Raise) {
		let value = runtime.heap.decont(operand)
		guard value.isObject, runtime.heap.header(of: value.ref).isTypeObject else {
			return
		}
		let type = runtime.heap.typeID(of: value)
		if runtime.isCoercionType(type) {
			// The type object of a coercion (`Int()`) is derived from its
			// target for the methods it answers with, and is no number
			// type itself: it counts as 0 with the warning, like the type
			// object of any type that is no number.
			return
		}
		// Not `Complex`: its type object is an operand, the complex zero
		// with a warning.
		for number in [TypeID.int, .num, .rat, .fatRat] where runtime.types.isSubtype(type, of: number) {
			let name = runtime.typeName(of: value)
			throw runtime.raise(.numericUninitialized, "Use of uninitialized value of type \(name) in numeric context")
		}
		if isRealClass(&runtime, type) {
			let name = runtime.typeName(of: value)
			throw runtime.raise(.numericUninitialized, "Use of uninitialized value of type \(name) in numeric context")
		}
	}

	// Whether a type is a class of a program that does `Real`: its type
	// object is no operand either, as the type object of a number of the
	// core is none. Asked for type objects only.
	@inline(never)
	static func isRealClass(_ runtime: inout Runtime, _ type: TypeID) -> Bool {
		guard type != .null, runtime.types.classInfo(type) != nil, let real = runtime.findType(named: "Real") else {
			return false
		}
		return runtime.typeConforms(type, to: real)
	}

	// Two operands as real numbers: what an operator that has no meaning
	// for complex numbers computes with. A complex operand is taken for
	// the real number it stands for, or refused.
	static func numericPair(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> NumericOperands {
		switch try coercedPair(&runtime, lhs, rhs) {
		case .real(let operands):
			return operands
		case .complex(let left, let right):
			return .nums(try runtime.realPart(of: left), try runtime.realPart(of: right))
		}
	}

	// Two operands as numbers of any kind.
	static func coercedPair(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> AnyNumericOperands {
		try refuseNumberTypeObject(&runtime, lhs)
		try refuseNumberTypeObject(&runtime, rhs)
		let left = try coerced(&runtime, lhs)
		// A coercion can return a fresh heap object (the big Int a string
		// numifies to), and the second coercion can allocate: the first
		// result has to survive it.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(left)
		let right = try coerced(&runtime, rhs)
		if left.isInt && right.isInt {
			return .real(.ints(left.intValue, right.intValue))
		}
		// In front of the test for a `Num`: a `Num` and a `Complex` are
		// complex operands.
		if runtime.heap.isComplex(left) || runtime.heap.isComplex(right) {
			let leftParts = runtime.complexNumber(ofNumber: left)
			let rightParts = runtime.complexNumber(ofNumber: right)
			return .complex(leftParts, rightParts)
		}
		if left.isNum || right.isNum {
			let leftNum = runtime.double(ofNumber: left)
			let rightNum = runtime.double(ofNumber: right)
			return .real(.nums(leftNum, rightNum))
		}
		if runtime.heap.isRational(left) || runtime.heap.isRational(right) {
			return .real(.rationals(left, right))
		}
		return .real(.integers(left, right))
	}

	// The text of one operand: a string as it is, anything else through
	// its `.Str` method.
	static func string(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> String {
		let value = runtime.heap.decont(operand)
		if runtime.heap.isStr(value) {
			return runtime.heap.string(of: value)
		}
		try runtime.produceAhead(of: value, Int.max)
		let answer = try runtime.callMethod(runtime.names.str, on: value)
		let coerced = runtime.heap.decont(answer)
		guard runtime.heap.isStr(coerced) else {
			throw runtime.fail(.invalidOperand, "Str of \(runtime.typeName(of: value)) returned \(runtime.typeName(of: coerced)) instead of a Str")
		}
		return runtime.heap.string(of: coerced)
	}

	// MARK: Semantics

	// The remainder with the sign of the divisor. The divisor is neither 0
	// nor -1: the first has no remainder, the second overflows the hardware
	// operation for the smallest Int.
	@inline(__always)
	static func flooredRemainder(_ dividend: Int64, _ divisor: Int64) -> Int64 {
		let remainder = dividend % divisor
		return remainder != 0 && (remainder ^ divisor) < 0 ? remainder + divisor : remainder
	}

	/// `+`, `-`, `*` and `%` on any two operands.
	static func arithmetic(_ operation: Arithmetic, _ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Value {
		// A range and a number make a range (`Ranges.swift`).
		if let moved = try runtime.rangeArithmetic(operation, lhs, rhs) {
			return moved
		}
		// An object whose class computes with it itself. Numbers of every
		// form are told apart here, so that they pay no call for it.
		if mayComputeItself(runtime, lhs) || mayComputeItself(runtime, rhs),
			let answer = try objectArithmetic(operation, &runtime, lhs, rhs)
		{
			return answer
		}
		if operation == .mod, asksForReal(runtime, lhs) || asksForReal(runtime, rhs),
			let answer = try remainderThroughReal(&runtime, lhs, rhs)
		{
			return answer
		}
		let operands: NumericOperands
		switch try coercedPair(&runtime, lhs, rhs) {
		case .real(let real):
			operands = real
		case .complex(let left, let right):
			if operation != .mod {
				return ComplexArithmetic.arithmetic(operation, &runtime, left, right)
			}
			// A remainder is one of real numbers.
			operands = .nums(try runtime.realPart(of: left), try runtime.realPart(of: right))
		}
		switch operands {
		case .ints(let left, let right):
			// A result that leaves 64 bits is computed again in 128, where
			// it always fits, and becomes a big Int.
			switch operation {
			case .add:
				let outcome = left.addingReportingOverflow(right)
				if outcome.overflow {
					return runtime.makeInt(Int128(left) + Int128(right))
				}
				return .int(outcome.partialValue)
			case .sub:
				let outcome = left.subtractingReportingOverflow(right)
				if outcome.overflow {
					return runtime.makeInt(Int128(left) - Int128(right))
				}
				return .int(outcome.partialValue)
			case .mul:
				let outcome = left.multipliedReportingOverflow(by: right)
				if outcome.overflow {
					return runtime.makeInt(Int128(left) * Int128(right))
				}
				return .int(outcome.partialValue)
			case .mod:
				if right == 0 {
					// Thrown to the loop, which makes the failure the
					// result of the operation, with the place it stands at.
					let error = remainderByZero(&runtime, dividend: .int(left))
					throw runtime.asFailure(error)
				}
				return .int(right == -1 ? 0 : flooredRemainder(left, right))
			}
		case .integers(let left, let right):
			switch operation {
			case .add:
				return runtime.intAdd(left, right)
			case .sub:
				return runtime.intSubtract(left, right)
			case .mul:
				return try runtime.intMultiply(left, right)
			case .mod:
				if runtime.intIsZero(right) {
					let error = remainderByZero(&runtime, dividend: left)
					throw runtime.asFailure(error)
				}
				return runtime.intFloorRemainder(left, right)
			}
		case .rationals(let left, let right):
			return try RationalArithmetic.arithmetic(operation, &runtime, left, right)
		case .nums(let left, let right):
			switch operation {
			case .add:
				return .num(left + right)
			case .sub:
				return .num(left - right)
			case .mul:
				return .num(left * right)
			case .mod:
				if right == 0 {
					// Not a NaN: a remainder by zero is a failure for every
					// kind of number.
					let error = remainderByZero(&runtime, dividend: .num(left))
					throw runtime.asFailure(error)
				}
				// The remainder with the sign of the divisor, as for Int.
				return .num(left - (left / right).rounded(.down) * right)
			}
		}
	}

	// Tells whether a value is an object whose class has the method
	// `Runtime.objectArithmeticMethodName`: an instance that is neither a
	// number nor a string. Nothing is asked before some class has been
	// given a method of that name, and nothing is interned here.
	//
	// The runtime is taken `inout` although nothing is changed: a
	// function that is not inlined and borrows it reads the heap through
	// a copy of the whole heap record.
	static func computesItself(_ runtime: inout Runtime, _ value: Value) -> Bool {
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject,
			!isNumberObject(runtime, value), !runtime.heap.isStr(value),
			let method = runtime.symbols.lookup(Runtime.objectArithmeticMethodName)
		else {
			return false
		}
		let type = runtime.heap.typeID(of: value)
		return type != .null && runtime.types.findMethod(method, in: type).isPresent
	}

	// The cheap test in front of `objectArithmetic`: an operand that is
	// an object and no number. Inlined into its callers, like
	// `isNumberObject`, so it reads the heap in place.
	@inline(__always)
	static func mayComputeItself(_ runtime: borrowing Runtime, _ operand: Value) -> Bool {
		let value = runtime.heap.decont(operand)
		guard value.isObject else {
			return false
		}
		let kind = runtime.heap.header(of: value.ref).payloadKind.raw
		return kind != PayloadKind.bigInt.raw && kind != PayloadKind.rational.raw && kind != PayloadKind.complex.raw
	}

	// `+`, `-`, `*` and `%` with an operand whose class computes them
	// itself, because the result is not the number the operands numify
	// to: a point in time and a length of time give a point in time. The
	// left operand is asked first, then the right one; the method gets
	// the symbol of the operator, the other operand and whether the
	// object it is called on stood on the right. `Nil` from the method
	// means that the operands are computed with as numbers, and so does
	// nil from here. A junction is no operand for the method: it is left
	// to the way that refuses it.
	@inline(never)
	static func objectArithmetic(_ operation: Arithmetic, _ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Value? {
		let left = runtime.heap.decont(lhs)
		let right = runtime.heap.decont(rhs)
		guard left.isObject || right.isObject else {
			return nil
		}
		let leftComputes = computesItself(&runtime, left)
		guard leftComputes || computesItself(&runtime, right) else {
			return nil
		}
		guard !runtime.heap.isJunction(left), !runtime.heap.isJunction(right) else {
			return nil
		}
		let symbol: String
		switch operation {
		case .add: symbol = "+"
		case .sub: symbol = "-"
		case .mul: symbol = "*"
		case .mod: symbol = "%"
		}
		if leftComputes {
			return try askObject(symbol, &runtime, left, other: right, reversed: false)
		}
		return try askObject(symbol, &runtime, right, other: left, reversed: true)
	}

	// Unary minus on an object whose class computes it itself; see
	// `objectArithmetic`. The method gets the name `neg` and `Nil` for
	// the other operand.
	@inline(never)
	static func objectNegation(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Value? {
		let value = runtime.heap.decont(operand)
		guard computesItself(&runtime, value) else {
			return nil
		}
		return try askObject("neg", &runtime, value, other: runtime.nilValue, reversed: false)
	}

	// Calls the method `Runtime.objectArithmeticMethodName` of `receiver`.
	// The result is not rooted; nil when the method gave `Nil`.
	static func askObject(_ operation: String, _ runtime: inout Runtime, _ receiver: Value, other: Value, reversed: Bool) throws(Raise) -> Value? {
		guard let method = runtime.symbols.lookup(Runtime.objectArithmeticMethodName) else {
			return nil
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(receiver)
		runtime.heap.protect(other)
		let name = runtime.heap.keep(runtime.heap.makeStr(operation))
		let answer = runtime.heap.decont(try runtime.callMethod(method, on: receiver, [name, other, .bool(reversed)]))
		return answer == runtime.nilValue ? nil : answer
	}

	// The failure of `%` with a zero divisor. The dividend is named the
	// way its `.Str` shows it, and left out when it is zero.
	static func remainderByZero(_ runtime: inout Runtime, dividend: Value) -> Raise {
		// A big Int dividend may be fresh; it becomes an attribute below.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(dividend)
		var shown = ""
		if dividend.isInt {
			if dividend.intValue != 0 {
				shown = " " + String(dividend.intValue)
			}
		} else if dividend.isNum {
			// A NaN is not zero, so it is named.
			if dividend.numValue != 0 {
				// The text of a Num belongs to its `Str` method, which the
				// core does not define itself; without one the number is
				// shown in a plain form.
				if let text = try? string(&runtime, dividend) {
					shown = " " + text
				} else {
					// The missing method must not replace this failure.
					_ = runtime.takeFault()
					shown = " " + describe(dividend.numValue)
				}
			}
		} else {
			// A big Int, which is never zero.
			shown = " " + runtime.intDecimalString(dividend)
		}
		// The attributes of `X::Numeric::DivideByZero`. The numerator is the
		// dividend itself, zero and a big Int included, which a plain
		// description cannot carry: the exception is made now.
		let using = runtime.heap.keep(runtime.heap.makeStr("%"))
		let exception = runtime.heap.keep(
			runtime.makeException(
				.divideByZero,
				message: "Attempt to divide\(shown) by zero using %",
				fields: [
					(name: "using", value: using),
					(name: "numerator", value: dividend),
				]
			))
		return runtime.raise(exception: exception)
	}

	// A floating-point number in a plain form: without a fraction when it
	// has none.
	static func describe(_ number: Double) -> String {
		if number == number.rounded() && abs(number) < 1e15 {
			return String(Int64(number))
		}
		return String(number)
	}

	/// Unary minus on any operand.
	static func negate(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Value {
		let given = runtime.heap.decont(operand)
		if given.isObject && runtime.heap.header(of: given.ref).isTypeObject && runtime.heap.typeID(of: given) == .mu {
			// No candidate of the operator takes `Mu`; any other type
			// object counts as 0, with a warning.
			throw runtime.raise(.multiNoMatch, CoreOperators.negateMuMessage)
		}
		if mayComputeItself(runtime, given), let answer = try objectNegation(&runtime, operand) {
			return answer
		}
		let value = try coerced(&runtime, operand)
		if value.isNum {
			return .num(-value.numValue)
		}
		if runtime.heap.isComplex(value) {
			return runtime.makeComplex(-runtime.heap.complexParts(of: value))
		}
		if runtime.heap.isRational(value) {
			let type = runtime.heap.typeID(of: value)
			if type == .rat || type == .fatRat || !runtime.types.isClass(type) {
				return RationalArithmetic.negate(&runtime, value)
			}
			return try negateDerivedRational(&runtime, value, type)
		}
		// The smallest small Int has a big negation, and the big Int just
		// above the small range a small one.
		return runtime.intNegate(value)
	}

	// The negation of a rational number of a class derived from `Rat` or
	// `FatRat`: an object of that class with the attributes of the
	// operand.
	@inline(never)
	static func negateDerivedRational(_ runtime: inout Runtime, _ value: Value, _ type: TypeID) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(value)
		let negated = runtime.heap.keep(RationalArithmetic.negate(&runtime, value))
		let made = runtime.heap.keep(try runtime.makeInstance(of: type, holding: negated))
		try runtime.cloneAttributes(of: value, into: made)
		return made
	}

	// The failure of `-Mu`, with the candidates of the operator.
	static let negateMuMessage = "Cannot resolve caller prefix:<->(Mu:U); none of these signatures matches:\n"
		+ [
			"(\\a)", "(Real:D $a)", "(Int:D \\a --> Int:D)", "(int $a --> int)", "(uint $a --> int)",
			"(Num:D $a --> Num:D)", "(num $a --> num)", "(Rat:D $a --> Rat:D)", "(FatRat:D $a --> FatRat:D)",
			"(Complex:D $a --> Complex:D)", "(Duration:D $a --> Duration:D)",
		].map { "    " + $0 }.joined(separator: "\n")

	/// `==`, `<`, `<=`, `>` and `>=` on any two operands; `!=` is the
	/// negation of `==`.
	static func compare(_ relation: Relation, _ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Bool {
		if let order = try objectOrder(&runtime, lhs, rhs) {
			switch relation {
			case .equal: return order == 0
			case .less: return order < 0
			case .lessOrEqual: return order <= 0
			case .greater: return order > 0
			case .greaterOrEqual: return order >= 0
			}
		}
		if relation != .equal, asksForReal(runtime, lhs) || asksForReal(runtime, rhs),
			let answer = try compareThroughReal(relation, &runtime, lhs, rhs)
		{
			return answer
		}
		let operands: NumericOperands
		switch try coercedPair(&runtime, lhs, rhs) {
		case .real(let real):
			operands = real
		case .complex(let left, let right):
			if relation == .equal {
				return left.re == right.re && left.im == right.im
			}
			// Complex numbers have no order: the operands are compared as
			// the real numbers they stand for, or refused.
			operands = .nums(try runtime.realPart(of: left), try runtime.realPart(of: right))
		}
		switch operands {
		case .ints(let left, let right):
			switch relation {
			case .equal: return left == right
			case .less: return left < right
			case .lessOrEqual: return left <= right
			case .greater: return left > right
			case .greaterOrEqual: return left >= right
			}
		case .integers(let left, let right):
			let order = runtime.intCompare(left, right)
			switch relation {
			case .equal: return order == 0
			case .less: return order < 0
			case .lessOrEqual: return order <= 0
			case .greater: return order > 0
			case .greaterOrEqual: return order >= 0
			}
		case .rationals(let left, let right):
			return try RationalArithmetic.compare(relation, &runtime, left, right)
		case .nums(let left, let right):
			switch relation {
			case .equal: return left == right
			case .less: return left < right
			case .lessOrEqual: return left <= right
			case .greater: return left > right
			case .greaterOrEqual: return left >= right
			}
		}
	}

	// An operator that needs an order (`<`, `<=>`, `%`) takes an instance
	// of a class of the program by its method `Real`, not by `Numeric`:
	// an object without that method has no place in the order, whatever
	// number it would give.

	// Tells whether an operand is such an instance: an object that is
	// neither a number, a text nor anything else the runtime keeps data
	// for, of a class that is not one of the core types.
	@inline(__always)
	static func asksForReal(_ runtime: borrowing Runtime, _ operand: Value) -> Bool {
		let value = runtime.heap.decont(operand)
		guard value.isObject else {
			return false
		}
		let header = runtime.heap.header(of: value.ref)
		return !header.isTypeObject && header.payloadKind == .null && header.typeID.raw > lastFixedTypeNumber
			&& runtime.types.isClass(header.typeID)
	}

	// The highest number among the types the runtime knows by number.
	static let lastFixedTypeNumber: UInt32 = 35

	// What the method `Real` of such an instance gives, not rooted; nil
	// when it gives the instance itself, which is a number by its role
	// and goes the way of those.
	@inline(never)
	static func realAnswer(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Value? {
		let name = runtime.symbols.intern("Real")
		guard runtime.findMethod(name, on: value).isPresent else {
			throw runtime.raise(
				.multiNoMatch,
				"Cannot resolve caller Real(\(runtime.typeName(of: value)):D: ); none of these signatures matches:\n    (Mu:U \\v:: *%_)"
			)
		}
		let answer = runtime.heap.decont(try runtime.callMethod(name, on: value))
		return answer == value ? nil : answer
	}

	// The two operands with every such instance replaced by what its
	// `Real` gives, compared. Nil when nothing was replaced.
	@inline(never)
	static func compareThroughReal(_ relation: Relation, _ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Bool? {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var left = runtime.heap.decont(lhs)
		var right = runtime.heap.decont(rhs)
		runtime.heap.protect(left)
		runtime.heap.protect(right)
		var replaced = false
		if asksForReal(runtime, left), let answer = try realAnswer(&runtime, left) {
			left = answer
			runtime.heap.protect(left)
			replaced = true
		}
		if asksForReal(runtime, right), let answer = try realAnswer(&runtime, right) {
			right = answer
			runtime.heap.protect(right)
			replaced = true
		}
		guard replaced else {
			return nil
		}
		return try compare(relation, &runtime, left, right)
	}

	// The same for the remainder.
	@inline(never)
	static func remainderThroughReal(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Value? {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var left = runtime.heap.decont(lhs)
		var right = runtime.heap.decont(rhs)
		runtime.heap.protect(left)
		runtime.heap.protect(right)
		var replaced = false
		if asksForReal(runtime, left), let answer = try realAnswer(&runtime, left) {
			left = answer
			runtime.heap.protect(left)
			replaced = true
		}
		if asksForReal(runtime, right), let answer = try realAnswer(&runtime, right) {
			right = answer
			runtime.heap.protect(right)
			replaced = true
		}
		guard replaced else {
			return nil
		}
		return try arithmetic(.mod, &runtime, left, right)
	}

	// The order of two objects of one type that is no number and no
	// string, when the type has one of its own that numbers do not
	// express: two versions compare part by part. The library answers
	// through the routine registered under
	// `Runtime.objectOrderRoutineName`: -1, 0 or 1, or `Nil` for objects
	// it has no order for, which are then compared as numbers.
	@inline(never)
	static func objectOrder(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Int? {
		let left = runtime.heap.decont(lhs)
		let right = runtime.heap.decont(rhs)
		guard left.isObject, right.isObject, runtime.heap.typeID(of: left) == runtime.heap.typeID(of: right),
			!runtime.heap.header(of: left.ref).isTypeObject, !runtime.heap.header(of: right.ref).isTypeObject,
			!runtime.heap.isStr(left), !isNumberObject(runtime, left),
			let routine = runtime.findRoutine(Runtime.objectOrderRoutineName)
		else {
			return nil
		}
		let answer = try runtime.callNative(routine, [left, right])
		guard answer.isInt else {
			return nil
		}
		return Int(answer.intValue)
	}

	/// `~` on any two operands.
	///
	/// Two strings are joined in line; everything else, which may call a
	/// method, is one call of a function that hands back a value. The
	/// callers, the loop of the interpreter among them, then hold no text
	/// across a call and call nothing whose way of being called depends
	/// on the order in which the optimizer reaches them.
	@inline(__always)
	static func concat(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Value {
		let left = runtime.heap.decont(lhs)
		let right = runtime.heap.decont(rhs)
		if runtime.heap.isStr(left), runtime.heap.isStr(right) {
			// Both texts are copied out before the allocation.
			return runtime.heap.makeStr(runtime.heap.string(of: left) + runtime.heap.string(of: right))
		}
		return try concatAny(&runtime, lhs, rhs)
	}

	// `~` on operands that are not both strings.
	@inline(never)
	static func concatAny(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Value {
		// Both texts are copied out as Swift strings, so nothing on the heap
		// has to survive between the two coercions and the allocation.
		let left: String
		do {
			left = try operandText(&runtime, lhs)
		} catch {
			// A buffer has no text, so two of them end up here; asked only
			// now, the question costs strings nothing.
			guard runtime.areBuffers(lhs, rhs) else {
				throw error
			}
			runtime.clearPendingFailure()
			return runtime.joinedBuffers(lhs, rhs)
		}
		let right = try operandText(&runtime, rhs)
		return runtime.heap.makeStr(left + right)
	}

	// The text of an operand of `~`: an object of a class of the program
	// that has a method `Stringy` written in the language is asked through
	// it; every other value turns into text as it does anywhere. The
	// operand lies in rooted memory.
	@inline(never)
	static func operandText(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> String {
		let value = runtime.heap.decont(operand)
		guard value.isObject, !runtime.heap.isStr(value), !runtime.heap.header(of: value.ref).isTypeObject,
			let name = runtime.symbols.lookup("Stringy"), runtime.findMethod(name, on: value).kind == .code
		else {
			return try string(&runtime, operand)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let answer = try runtime.callMethod(name, on: value)
		let kept = runtime.heap.keep(answer)
		return try string(&runtime, kept)
	}

	/// The truth of any value.
	static func truth(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Bool {
		let value = runtime.heap.decont(operand)
		if value.isBool {
			return value.boolValue
		}
		if value.isInt || value.isNativeInt {
			return value.intValue != 0
		}
		if value.isNum || value.isNativeNum {
			// A NaN is true: it is not equal to zero.
			return value.numValue != 0
		}
		if value.isNativeUInt {
			return value.uintValue != 0
		}
		if value.isAbsent {
			return false
		}
		if runtime.heap.header(of: value.ref).isTypeObject {
			if runtime.isFailure(value) {
				// Asking a failure whether it is true is handling it.
				runtime.markHandled(value)
			}
			// The type object of a class that has written a `Bool` of its
			// own is asked; any other is false. None of the types the
			// runtime knows by number has such a method.
			if runtime.heap.header(of: value.ref).typeID.raw > lastFixedTypeNumber, writesOwnBool(&runtime, value, over: .mu) {
				return try ownTruth(&runtime, value)
			}
			return false
		}
		if runtime.heap.isStr(value) && runtime.heap.header(of: value.ref).typeID == .str {
			// Only the empty string is false; "0" is true. This holds for
			// `Str` itself: an object of a derived type is a string to the
			// runtime too, but has its own say about its truth (the string
			// "0" that is also the number 0 is false).
			return !runtime.heap.string(of: value).isEmpty
		}
		if runtime.heap.isBigInt(value) {
			// Zero is nearly always a small Int; the one that is not is a
			// zero a role was mixed into. An `Int` of another type than
			// `Int` itself, a mixin or an instance of a class derived
			// from it, may have a `Bool` of its own, which is asked.
			if runtime.heap.header(of: value.ref).typeID == .int || !writesOwnBool(&runtime, value, over: .int) {
				return runtime.heap.bigIntView(value).count != 0
			}
		}
		let entry = runtime.findMethod(runtime.names.bool, on: value)
		guard entry.isPresent else {
			// A defined object without an opinion is true.
			return true
		}
		try runtime.produceAhead(of: value, 1)
		return try ownTruth(&runtime, value)
	}

	// Tells whether the type of a value has a method `Bool` written in the
	// language that is not the one a base type has: a class of the program
	// that says what its truth is, or a role with such a method mixed into
	// a value. `value` is an object without a container.
	@inline(never)
	static func writesOwnBool(_ runtime: inout Runtime, _ value: Value, over base: TypeID) -> Bool {
		let name = runtime.names.bool
		let found = runtime.types.findMethod(name, in: runtime.heap.header(of: value.ref).typeID)
		guard found.kind == .code else {
			return false
		}
		let general = runtime.types.findMethod(name, in: base)
		return !(general.kind == .code && general.code == found.code)
	}

	// The truth a value gives through its method `Bool`, which it has.
	// `value` is without a container.
	@inline(never)
	static func ownTruth(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Bool {
		let returned = try runtime.callMethod(runtime.names.bool, on: value)
		let answer = runtime.heap.decont(returned)
		if !answer.isBool, answer != value,
			answer.isInt || answer.isNum || (answer.isObject && (runtime.heap.isStr(answer) || isNumberObject(runtime, answer)))
		{
			// A number or a text in place of a `Bool`: its own truth.
			return try truth(&runtime, answer)
		}
		guard answer.isBool else {
			throw runtime.fail(.invalidOperand, "Bool of \(runtime.typeName(of: value)) returned \(runtime.typeName(of: answer)) instead of a Bool")
		}
		return answer.boolValue
	}

	// The failure of `++` and `--` on what is no variable. The routine is
	// named as the program used it: by its place and its symbol. The
	// operand is described as a call that found no candidate describes an
	// argument. `value` is without a container.
	@inline(never)
	static func stepOfValue(_ runtime: inout Runtime, _ value: Value, by delta: Int64, returningOld: Bool) -> Raise {
		let routine = "\(returningOld ? "postfix" : "prefix"):<\(delta > 0 ? "++" : "--")>"
		let isTypeObject = value.isObject && runtime.heap.header(of: value.ref).isTypeObject
		let operand = "\(runtime.typeName(of: value)):\(isTypeObject ? "U" : "D")"
		return runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller \(routine)(\(operand)); the following candidates\nmatch the type but require mutable arguments:\n    (Mu:D $a is rw)"
		)
	}

	/// `++` and `--` on a container.
	///
	/// An undefined content counts as 0, and that 0 is also what the
	/// postfix forms return. A content that is not a number is asked for
	/// `.succ` or `.pred`.
	static func step(_ runtime: inout Runtime, _ target: Value, by delta: Int64, returningOld: Bool) throws(Raise) -> Value {
		guard target.isContainer else {
			throw stepOfValue(&runtime, target, by: delta, returningOld: returningOld)
		}
		if target.isProxy {
			// The step starts from what the proxy says now; the store at
			// its end goes to the code of the proxy.
			_ = try runtime.fetchProxy(target.ref)
		} else if runtime.heap.field(target.ref, ScalarLayout.descriptor).ref == runtime.core.itemDescriptor {
			// A value held as one item, and a variable a signature bound
			// read-only: the step is that of the value, which nothing
			// can be stored into.
			throw stepOfValue(&runtime, runtime.heap.decont(target), by: delta, returningOld: returningOld)
		}
		// A natively typed variable is not a plain scalar to the inline
		// path of the instruction, which sends it here; its content is
		// always a number of its kind, so the step is done in place. An
		// `int` that would leave 64 bits goes on to the general way, which
		// reports it.
		let native = runtime.heap.aux(of: runtime.heap.field(target.ref, ScalarLayout.descriptor).ref)
		if native == DescriptorFlags.rw.rawValue | DescriptorFlags.nativeInt.rawValue {
			let old = runtime.heap.field(target.ref, ScalarLayout.value)
			if old.isInt {
				// Native integers wrap around at 64 bits.
				let updated = Value.int(old.intValue &+ delta)
				runtime.heap.setField(target.ref, ScalarLayout.value, updated)
				return returningOld ? old : updated
			}
		} else if native == DescriptorFlags.rw.rawValue | DescriptorFlags.nativeNum.rawValue {
			let old = runtime.heap.field(target.ref, ScalarLayout.value)
			if old.isNum {
				let updated = Value.num(old.numValue + Double(delta))
				runtime.heap.setField(target.ref, ScalarLayout.value, updated)
				return returningOld ? old : updated
			}
		} else if native & DescriptorFlags.nativeSized.rawValue != 0, native & DescriptorFlags.rw.rawValue != 0,
			native & DescriptorFlags.native.rawValue != 0, runtime.heap.typeID(of: target) == .scalar
		{
			// A native type with a size wraps around at its own ends.
			let sized = runtime.nativeType(of: DescriptorFlags(rawValue: native))
			return try runtime.stepSized(target.ref, by: delta, returningOld: returningOld, sized)
		}
		if let element = runtime.packedReferenceTarget(target.ref) {
			// An element of an array of a native integer type: the step
			// wraps around at 64 bits, as that of a native variable does,
			// and the array cuts the result down to its own size.
			let held = runtime.heap.field(target.ref, ScalarLayout.value)
			let native = runtime.packedElement(of: element.array)
			if held.isInt, native.kind == .int {
				let updated = Value.int(held.intValue &+ delta)
				try runtime.assign(updated, to: target)
				if native == .int || returningOld {
					// A full machine word is stored as it is.
					return returningOld ? held : updated
				}
				return runtime.heap.elementValue(element.array, Int64(element.index))
			}
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var old = runtime.heap.decont(target)
		let updated: Value
		if !runtime.heap.isDefined(old) {
			// A step is a use of what the target holds: a failure nobody
			// has handled is thrown, the one of an earlier step included.
			if runtime.isFailure(old) && !runtime.isHandled(old) {
				runtime.heap.protect(old)
				throw runtime.raise(failure: old)
			}
			// The type object `Bool` steps like `False`, and `Num` like
			// `0e0`.
			let isBool = old.isObject && runtime.heap.typeID(of: old) == .bool
			let isNum = old.isObject && runtime.heap.typeID(of: old) == .num
			if isNum {
				old = .num(0)
				updated = .num(Double(delta))
			} else {
				old = isBool ? .bool(false) : .int(0)
				updated = isBool ? .bool(delta > 0) : .int(delta)
			}
		} else if runtime.heap.isInteger(old) {
			// The old value has to outlive the assignment below, which
			// drops it from the container; a big Int is an object.
			runtime.heap.protect(old)
			updated = runtime.intAdd(old, .int(delta))
			runtime.heap.protect(updated)
		} else if old.isNum {
			updated = .num(old.numValue + Double(delta))
		} else if runtime.isNumBox(old) {
			// An object of a class derived from `Num`, a value of an
			// enumeration of such numbers included: the step is taken on
			// the number it holds and gives a plain one. The old value
			// has to outlive the assignment below.
			runtime.heap.protect(old)
			updated = .num(runtime.plainNum(old).numValue + Double(delta))
		} else {
			// The old value has to outlive the assignment below, which
			// drops it from the container; the new one is fresh.
			runtime.heap.protect(old)
			let method = delta > 0 ? runtime.names.succ : runtime.names.pred
			let answer: Value
			do {
				// A `FALLBACK` answers for a class without the method.
				answer = try runtime.callWrittenMethod(method, on: old)
			} catch {
				// A step that has no result (`'a'.pred`) gives a failure,
				// which the target then holds.
				guard let failure = runtime.takeFailure() else {
					throw error
				}
				answer = failure
			}
			updated = runtime.heap.decont(answer)
			runtime.heap.protect(updated)
		}
		try runtime.assign(updated, to: target)
		if !returningOld, runtime.heap.field(target.ref, ScalarLayout.descriptor) == .object(runtime.core.vivifyDescriptor),
			runtime.isSubscriptProxy(target.ref)
		{
			// The element of an object whose class stores through a
			// method reads as what the class made of the new value: a
			// bag has no weight below zero.
			return runtime.heap.decont(target)
		}
		if !returningOld, let element = runtime.packedReferenceTarget(target.ref) {
			// The element of an array of a native type reads as what the
			// array made of the new value: it wraps around at the ends
			// of the type.
			let stored = runtime.heap.elementValue(element.array, Int64(element.index))
			return stored.isAbsent ? updated : stored
		}
		return returningOld ? old : updated
	}

	// MARK: Routines

	// Checks the argument count of a routine with a fixed arity.
	static func expect(_ count: Int, _ arguments: Arguments, _ name: String, _ runtime: inout Runtime) throws(Raise) {
		if arguments.count != count {
			throw runtime.fail(.wrongArgumentCount, "\(name) takes \(count) arguments, but got \(arguments.count)")
		}
	}

	static func infixPlus(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<+>", identity: .int(0), single: .numberOrFailure) {
			return answer
		}
		try expect(2, arguments, "infix:<+>", &runtime)
		return try arithmetic(.add, &runtime, arguments[0], arguments[1])
	}

	// Without operands the difference is 0; one operand is given back as
	// a number, not negated.
	static func infixMinus(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<->", identity: .int(0), single: .numberOrFailure) {
			return answer
		}
		try expect(2, arguments, "infix:<->", &runtime)
		return try arithmetic(.sub, &runtime, arguments[0], arguments[1])
	}

	static func infixTimes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<*>", identity: .int(1), single: .numberOrFailure) {
			return answer
		}
		try expect(2, arguments, "infix:<*>", &runtime)
		return try arithmetic(.mul, &runtime, arguments[0], arguments[1])
	}

	static func infixModulo(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<%>", identity: nil, single: .numberOrFailure) {
			return answer
		}
		try expect(2, arguments, "infix:<%>", &runtime)
		return try arithmetic(.mod, &runtime, arguments[0], arguments[1])
	}

	static func prefixMinus(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "prefix:<->", &runtime)
		return try negate(&runtime, arguments[0])
	}

	static func infixConcat(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			// One buffer of bytes is itself: it has no text to give.
			let operand = runtime.heap.decont(arguments[0])
			if runtime.heap.isList(operand), let blob = runtime.findType(named: "Blob"),
				runtime.types.isSubtype(runtime.heap.typeID(of: operand), of: blob)
			{
				return operand
			}
		}
		if let answer = try runtime.fewOperands(arguments, "infix:<~>", identity: .string(""), single: .text) {
			return answer
		}
		if arguments.count > 2 {
			// The routine joins as many operands as it is given, from
			// left to right.
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			var joined = runtime.heap.keep(try concat(&runtime, arguments[0], arguments[1]))
			var index = 2
			while index < arguments.count {
				joined = runtime.heap.keep(try concat(&runtime, joined, arguments[index]))
				index += 1
			}
			return joined
		}
		return try concat(&runtime, arguments[0], arguments[1])
	}

	// With fewer than two operands an equality holds.
	static func infixEqual(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 {
			return .bool(true)
		}
		try expect(2, arguments, "infix:<==>", &runtime)
		return .bool(try compare(.equal, &runtime, arguments[0], arguments[1]))
	}

	static func infixNotEqual(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 {
			return .bool(true)
		}
		try expect(2, arguments, "infix:<!=>", &runtime)
		do {
			return .bool(!(try compare(.equal, &runtime, arguments[0], arguments[1])))
		} catch {
			// With a junction among the operands the answer is the
			// negation of `==` as a whole: a truth value, not a junction
			// of negations.
			guard let each = try runtime.autothreaded(infixEqual, arguments) else {
				throw Raise()
			}
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			return .bool(!(try truth(&runtime, runtime.heap.keep(each))))
		}
	}

	static func infixLess(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:«<»", &runtime)
		return .bool(try compare(.less, &runtime, arguments[0], arguments[1]))
	}

	static func infixLessOrEqual(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:«<=»", &runtime)
		return .bool(try compare(.lessOrEqual, &runtime, arguments[0], arguments[1]))
	}

	static func infixGreater(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:«>»", &runtime)
		return .bool(try compare(.greater, &runtime, arguments[0], arguments[1]))
	}

	static func infixGreaterOrEqual(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:«>=»", &runtime)
		return .bool(try compare(.greaterOrEqual, &runtime, arguments[0], arguments[1]))
	}

	static func prefixSo(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "prefix:<?>", &runtime)
		return .bool(try truth(&runtime, arguments[0]))
	}

	static func prefixNot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "prefix:<!>", &runtime)
		return .bool(!(try truth(&runtime, arguments[0])))
	}

	static func prefixIncrement(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "prefix:<++>", &runtime)
		return try step(&runtime, arguments[0], by: 1, returningOld: false)
	}

	static func prefixDecrement(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "prefix:<-->", &runtime)
		return try step(&runtime, arguments[0], by: -1, returningOld: false)
	}

	static func postfixIncrement(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "postfix:<++>", &runtime)
		return try step(&runtime, arguments[0], by: 1, returningOld: true)
	}

	static func postfixDecrement(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "postfix:<-->", &runtime)
		return try step(&runtime, arguments[0], by: -1, returningOld: true)
	}

	// What compiled code calls instead of an operator that would have to
	// start from nothing and cannot: an assignment operator such as `x=` on
	// an undefined target. The argument is the name of the operator's
	// routine.
	static func noZeroArgumentMeaning(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var name = "the operator"
		if arguments.count > 0 && runtime.heap.isStr(arguments[0]) {
			name = runtime.heap.string(of: arguments[0])
		}
		throw runtime.raise(.noZeroArgMeaning, "No zero-argument meaning for: \(name)")
	}
}

/// What the routine of an infix operator returns when it is called without
/// arguments: the neutral element of the operator.
///
/// It is given where the routine is registered
/// (``Runtime/registerRoutine(_:_:identity:)``), as plain data, so the
/// compiler can load it as a constant where it is needed instead of making
/// a call:
///
/// ```swift
/// runtime.registerRoutine("infix:<+|>", infixBitwiseOr, identity: .int(0))
/// runtime.registerRoutine("infix:<~|>", infixStringOr, identity: .string(""))
/// ```
public enum OperatorIdentity: Sendable, Equatable {
	/// An `Int`: 0 for `+`, 1 for `*`, -1 for `+&`.
	case int(Int64)
	/// A `Num`: an infinity for `min` and `max`.
	case num(Double)
	/// A `Str`: the empty string for `~`.
	case string(String)
}

/// What the routine of an infix operator gives for a single operand, as a
/// reduction of one value calls it: `[+] '5'` is 5, `[~] 5` is `"5"`,
/// `[min] '5'` is `'5'`.
public enum SingleOperand: Sendable {
	/// The operand as a number; one that is no number is thrown.
	case number
	/// The operand as a number, as the prefix `+` gives it: a string that
	/// is no number is a `Failure`, the answer of the routine, not a throw.
	case numberOrFailure
	/// The operand as a string.
	case text
	/// The operand as it is, without its container.
	case itself
}

extension Runtime {
	/// The answer of the routine of an infix operator called with fewer
	/// than two operands, as a reduction calls it for no value or one:
	/// without operands its identity, or a failure of class
	/// `X::NoZeroArgMeaning` when it has none; one operand as `single`
	/// says. `nil` for two operands or more, which the routine computes.
	///
	/// ```swift
	/// if let answer = try runtime.fewOperands(arguments, "infix:<+|>", identity: .int(0), single: .itself) {
	/// 	return answer
	/// }
	/// ```
	public mutating func fewOperands(
		_ arguments: Arguments,
		_ name: String,
		identity: OperatorIdentity?,
		single: SingleOperand
	) throws(Raise) -> Value? {
		if arguments.count >= 2 {
			return nil
		}
		if arguments.count == 1 {
			switch single {
			case .number:
				return try numify(arguments[0])
			case .numberOrFailure:
				// The method is called here, not through `numify`, which
				// needs a number and turns the failure into a throw. A
				// native `.Numeric` throws its failure as a pending one:
				// that passes through the routine untouched, and the call
				// of the routine gets the `Failure` as its result. A
				// method of the program returns the `Failure` as a value.
				let operand = heap.decont(arguments[0])
				if heap.isStr(operand) {
					let answer = heap.decont(try callMethod(names.numeric, on: operand))
					if isFailure(answer) {
						return answer
					}
					return try numifyAny(answer)
				}
				// A complex number is the answer as it is: the operators
				// that ask this way all compute with complex numbers.
				return try numifyAny(operand)
			case .text:
				return heap.makeStr(try CoreOperators.operandText(&self, arguments[0]))
			case .itself:
				return heap.decont(arguments[0])
			}
		}
		switch identity {
		case .int(let number):
			return .int(number)
		case .num(let number):
			return .num(number)
		case .string(let text):
			return heap.makeStr(text)
		case nil:
			throw asFailure(raise(.noZeroArgMeaning, "No zero-argument meaning for: \(name)"))
		}
	}
}

extension Runtime {
	/// The name a library registers the routine under that orders two
	/// objects of one type for the numeric comparisons (`==`, `<` …) when
	/// the objects are no numbers and have an order of their own. It takes
	/// the two objects and returns -1, 0 or 1, or `Nil` when it knows no
	/// order for them: they are then compared as numbers.
	public static let objectOrderRoutineName = "order of objects"

	/// The name of the method a class written in the language computes
	/// `+`, `-`, `*`, `%` and unary minus with when one of the operands
	/// is an instance of it. The method takes the symbol of the operator
	/// as a `Str` (`+`, `-`, `*`, `%`, or `neg` for unary minus), the
	/// other operand outside of its container (`Nil` for unary minus),
	/// and `True` when the instance stood on the right. It returns the
	/// result, or `Nil` to have the operands computed with as numbers.
	/// Of two such operands the left one is asked.
	public static let objectArithmeticMethodName = "ARITHMETIC"

	/// Registers the routines of the operators that have instructions.
	/// Called once, when the runtime is created. See ``CoreOperators`` for
	/// the pattern.
	mutating func installCoreOperators() {
		// The identity is what the operator means without operands; `%` has
		// no such meaning.
		registerRoutine("infix:<+>", CoreOperators.infixPlus, identity: .int(0))
		registerRoutine("infix:<->", CoreOperators.infixMinus, identity: .int(0))
		registerRoutine("infix:<*>", CoreOperators.infixTimes, identity: .int(1))
		registerRoutine("infix:<%>", CoreOperators.infixModulo)
		registerRoutine("prefix:<->", CoreOperators.prefixMinus)
		registerRoutine("infix:<~>", CoreOperators.infixConcat, identity: .string(""))
		noZeroArgumentMeaning = natives.register(name: "no-zero-argument-meaning", CoreOperators.noZeroArgumentMeaning)
		registerRoutine("infix:<==>", CoreOperators.infixEqual)
		registerRoutine("infix:<!=>", CoreOperators.infixNotEqual)
		// A symbol that contains an angle bracket is quoted with « », as
		// the parser derives the name of an operator's routine.
		registerRoutine("infix:«<»", CoreOperators.infixLess)
		registerRoutine("infix:«<=»", CoreOperators.infixLessOrEqual)
		registerRoutine("infix:«>»", CoreOperators.infixGreater)
		registerRoutine("infix:«>=»", CoreOperators.infixGreaterOrEqual)
		registerRoutine("prefix:<?>", CoreOperators.prefixSo)
		registerRoutine("prefix:<!>", CoreOperators.prefixNot)
		registerRoutine("prefix:<++>", CoreOperators.prefixIncrement)
		registerRoutine("prefix:<-->", CoreOperators.prefixDecrement)
		registerRoutine("postfix:<++>", CoreOperators.postfixIncrement)
		registerRoutine("postfix:<-->", CoreOperators.postfixDecrement)
	}

	/// The Raku truth of a value: what `?` and conditions test.
	///
	/// - Throws: ``Raise`` when a `Bool` method of the value fails.
	public mutating func truth(of value: Value) throws(Raise) -> Bool {
		try CoreOperators.truth(&self, value)
	}

	/// The text of a value: a string as it is, anything else through its
	/// `.Str` method.
	///
	/// - Throws: ``Raise`` when the value has no usable `.Str`.
	public mutating func stringify(_ value: Value) throws(Raise) -> String {
		try CoreOperators.string(&self, value)
	}

	/// The real number of a value: a number as it is, anything else
	/// through its `.Numeric` method. An instance of a class that does
	/// `Real` is asked for its `.Bridge`.
	///
	/// A complex number is no result of this function: one whose imaginary
	/// part is negligible gives its real part as a `Num`, any other is
	/// refused (``realPart(ofComplex:)``). A function that computes with
	/// complex numbers too asks ``numifyAny(_:)``.
	///
	/// - Returns: A small `Int`, a `Num`, or an object: a big `Int`
	///   (``Heap/isBigInt(_:)``) or a rational (``Heap/isRational(_:)``).
	///   An object result can be fresh and is not rooted.
	/// - Throws: ``Raise`` when the value has no usable `.Numeric`, and of
	///   class `X::Numeric::Real` for a complex number that stands for no
	///   real one.
	public mutating func numify(_ value: Value) throws(Raise) -> Value {
		try CoreOperators.numeric(&self, value)
	}

	/// The number of a value, of any kind: what ``numify(_:)`` gives, or a
	/// `Complex` (``Heap/isComplex(_:)``) as it is.
	///
	/// ```swift
	/// let number = try runtime.numifyAny(arguments[0])
	/// if runtime.heap.isComplex(number) {
	/// 	let parts = runtime.heap.complexParts(of: number)
	/// 	…
	/// }
	/// ```
	///
	/// - Returns: A small `Int`, a `Num`, or an object: a big `Int`, a
	///   rational or a `Complex`. An object result can be fresh and is not
	///   rooted.
	/// - Throws: ``Raise`` when the value has no usable `.Numeric`.
	public mutating func numifyAny(_ value: Value) throws(Raise) -> Value {
		try CoreOperators.coerced(&self, value)
	}

	/// Coerces two operands to real numbers and tells which arithmetic
	/// they call for. This is the first step of every numeric operator
	/// with two operands that has no meaning for complex numbers; a
	/// complex operand is treated as by ``numify(_:)``.
	///
	/// - Returns: The operands sorted into a ``NumericOperands`` case.
	///   Operands that are objects can be fresh and are not rooted.
	/// - Throws: ``Raise`` when an operand has no usable `.Numeric`.
	public mutating func numericOperands(_ lhs: Value, _ rhs: Value) throws(Raise) -> NumericOperands {
		try CoreOperators.numericPair(&self, lhs, rhs)
	}

	/// Coerces two operands to numbers of any kind: the first step of a
	/// numeric operator that computes with complex numbers too.
	///
	/// ```swift
	/// switch try runtime.anyNumericOperands(arguments[0], arguments[1]) {
	/// case .complex(let left, let right):
	/// 	return runtime.makeComplex(left * right)
	/// case .real(let operands):
	/// 	…	// the four cases of `NumericOperands`
	/// }
	/// ```
	///
	/// - Returns: The operands sorted into an ``AnyNumericOperands`` case.
	///   Operands that are objects can be fresh and are not rooted.
	/// - Throws: ``Raise`` when an operand has no usable `.Numeric`.
	public mutating func anyNumericOperands(_ lhs: Value, _ rhs: Value) throws(Raise) -> AnyNumericOperands {
		try CoreOperators.coercedPair(&self, lhs, rhs)
	}
}

/// Two operands of a numeric operator after coercion, when the operator
/// takes complex numbers too.
public enum AnyNumericOperands {
	/// Neither operand is complex.
	case real(NumericOperands)
	/// At least one `Complex`. An operand that was a real number has been
	/// converted and is marked (``ComplexNumber/isReal``): `+`, `-` and
	/// `*` of ``ComplexNumber`` compute with it as the language does with
	/// a real operand, and an operator of the library that tells the two
	/// apart (a division by a real number divides each part) asks the
	/// mark.
	case complex(ComplexNumber, ComplexNumber)
}

/// Two operands of a numeric operator after coercion, sorted by the
/// arithmetic they call for.
///
/// The cases follow the way numbers of different kinds combine: a `Num` on
/// either side makes the operation a `Num` operation; otherwise a rational
/// on either side makes it a rational one; otherwise it is an integer
/// operation, on machine integers when both operands are small.
public enum NumericOperands {
	/// Two small `Int`s. The result may still not fit in 64 bits; the
	/// `int…` functions of the runtime take care of that.
	case ints(Int64, Int64)
	/// Two `Int`s of which at least one is big. Compute with the `int…`
	/// functions of the runtime.
	case integers(Value, Value)
	/// At least one `Rat` or `FatRat`; the other operand is a rational or
	/// an `Int`. Read the parts with ``Runtime/rationalParts(of:)`` and end
	/// in ``Runtime/makeRationalResult(numerator:denominator:fat:)``.
	case rationals(Value, Value)
	/// At least one `Num`; the other operand has been converted.
	case nums(Double, Double)
}
