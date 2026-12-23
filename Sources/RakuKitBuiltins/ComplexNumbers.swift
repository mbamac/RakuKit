// `Complex`: its constructor and methods, the methods of `Cool` whose
// result is a complex number (`cis`, `unpolar`, `roots`, `conj`,
// `Complex`), the routines of the same names, and `postfix:<i>`.
//
// A method of `Complex` is also what a `ComplexStr` answers with, whose
// object is a string: a method takes its invocant through `invocant`,
// which knows both.

import Darwin
import RakuKitCore

enum ComplexNumbers {
	// The forms of the methods that have several, as the failure of a call
	// on the type object lists them.
	static let rootSignatures = ["(Cool:D $:: *%_)", "(Complex:D $:: *%_)"]
	static let exponentialSignatures = ["(Complex:D $:: *%_)", "(Numeric:D $:: $base, *%_)"]
	static let logarithmSignatures = ["(Complex:D $:: *%_)", "(Numeric:D $:: Cool $base, *%_)"]
	static let roundSignatures = ["(Complex:D $:: *%_)", "(Complex:D $:: Real(Any) $scale, *%_)"]

	static func install(into runtime: inout Runtime) {
		installNumber(into: &runtime)
		installFunctions(into: &runtime)
		installConversions(into: &runtime)
		installCoolForms(into: &runtime)
	}

	static func installNumber(into runtime: inout Runtime) {
		runtime.addMethod("new", to: .complex, complexNew)
		runtime.addMethod("re", to: .complex, realPartMethod)
		runtime.addMethod("im", to: .complex, imaginaryPartMethod)
		runtime.addMethod("reals", to: .complex, reals)
		runtime.addMethod("polar", to: .complex, polar)
		runtime.addMethod("isNaN", to: .complex, isNaN)
		runtime.addMethod("Bool", to: .complex, complexBool)
		runtime.addMethod("ACCEPTS", to: .complex, TypeAndEquivalence.numericAccepts)
		runtime.addMethod("Capture", to: .complex) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Captures.accessorCapture(&runtime, arguments, ["im", "re"])
		}
	}

	static func installFunctions(into runtime: inout Runtime) {
		let functions: [(name: String, signatures: [String], function: (ComplexNumber) -> ComplexNumber)] = [
			("conj", [], { $0.conjugate }),
			("cis", [], { $0.unitAtAngle() }),
			("sqrt", rootSignatures, { $0.squareRoot() }),
			("log2", [], { $0.naturalLogarithm().divided(by: ComplexNumber(real: log(2.0))) }),
			("log10", [], { $0.naturalLogarithm().divided(by: ComplexNumber(real: log(10.0))) }),
			("floor", [], { $0.rounded { $0.rounded(.down) } }),
			("ceiling", [], { $0.rounded { $0.rounded(.up) } }),
			("truncate", [], { $0.rounded { $0.rounded(.towardZero) } }),
		]
		for entry in functions {
			let (name, signatures, function) = entry
			runtime.addMethod(name, to: .complex) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try Support.expect(1, arguments, name, &runtime)
				let number = try invocant(&runtime, arguments, name, signatures)
				return runtime.makeComplex(function(number))
			}
		}
		runtime.addMethod("exp", to: .complex, exponential)
		runtime.addMethod("log", to: .complex, logarithmMethod)
		runtime.addMethod("round", to: .complex, roundMethod)
		runtime.addMethod("roots", to: .complex, rootsMethod)
		runtime.addMethod("narrow", to: .complex, narrow)
		runtime.addMethod("sign", to: .complex, sign)
		runtime.addMethod("unpolar", to: .complex, noUnpolar)
		runtime.addMethod("succ", to: .complex) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try step(&runtime, arguments, by: 1)
		}
		runtime.addMethod("pred", to: .complex) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try step(&runtime, arguments, by: -1)
		}
	}

	static func installConversions(into runtime: inout Runtime) {
		runtime.addMethod("Numeric", to: .complex, complexNumeric)
		runtime.addMethod("Complex", to: .complex, complexComplex)
		runtime.addMethod("Real", to: .complex, complexReal)
		// Each converts the real part with the method of the same name of
		// `Num`. An unsigned integer is an integer first.
		for (method, target) in [("Num", "Num"), ("Int", "Int"), ("Rat", "Rat"), ("FatRat", "FatRat"), ("UInt", "Int")] {
			runtime.addMethod(method, to: .complex) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try converted(&runtime, arguments, method, target: target)
			}
		}
	}

	static func installCoolForms(into runtime: inout Runtime) {
		runtime.addMethod("Complex", to: .cool, coolComplex)
		runtime.addMethod("conj", to: .cool, coolConj)
		runtime.addMethod("cis", to: .cool, coolCis)
		runtime.addMethod("unpolar", to: .cool, coolUnpolar)
		runtime.addMethod("roots", to: .cool, rootsMethod)
		runtime.registerRoutine("cis", cisRoutine)
		runtime.registerRoutine("unpolar", unpolarRoutine)
		runtime.registerRoutine("roots", rootsMethod)
		runtime.declareSignature(of: "cis", RoutineSignature("($, *%)", required: 1, most: 1))
		runtime.declareSignature(of: "unpolar", RoutineSignature("($, $, *%)", required: 2, most: 2))
		runtime.declareSignature(of: "roots", RoutineSignature("($, $, *%)", required: 2, most: 2))
		runtime.registerRoutine("postfix:<i>", postfixUnit)
	}

	// MARK: Reading values

	/// Tells whether a value outside of a container is a complex number: a
	/// `Complex` or a `ComplexStr`, not a type object.
	@inline(__always)
	static func isComplex(_ runtime: inout Runtime, _ value: Value) -> Bool {
		runtime.heap.isComplex(value) || isComplexStr(&runtime, value)
	}

	/// Tells whether a value outside of a container is a `ComplexStr`.
	@inline(__always)
	static func isComplexStr(_ runtime: inout Runtime, _ value: Value) -> Bool {
		guard value.isObject, runtime.heap.isStr(value) else {
			return false
		}
		let type = runtime.heap.typeID(of: value)
		return type != .str && !runtime.heap.header(of: value.ref).isTypeObject && runtime.types.isSubtype(type, of: .complex)
	}

	/// The parts of a value ``isComplex(_:_:)`` is true for.
	static func parts(_ runtime: inout Runtime, _ value: Value) -> ComplexNumber {
		if runtime.heap.isComplex(value) {
			return runtime.heap.complexParts(of: value)
		}
		return runtime.heap.complexParts(of: runtime.heap.field(value.ref, AllomorphLayout.numeric))
	}

	/// The number of a value, a complex one included, or the `Failure` its
	/// `.Numeric` gave: what `NumberConversions.numifyKeepingFailure` is for
	/// real numbers. The result is not rooted.
	static func numberOrFailure(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Value {
		let value = runtime.heap.decont(operand)
		if runtime.heap.isStr(value) {
			let answer = runtime.heap.decont(try runtime.callMethod(runtime.names.numeric, on: value))
			if runtime.isFailure(answer) {
				return answer
			}
			return try runtime.numifyAny(answer)
		}
		return try runtime.numifyAny(value)
	}

	// The invocant of a method that needs a number, not the type object.
	// A method with several forms names them in its failure.
	static func invocant(
		_ runtime: inout Runtime, _ arguments: Arguments, _ method: String, _ signatures: [String] = []
	) throws(Raise) -> ComplexNumber {
		let value = runtime.heap.decont(arguments[0])
		if isComplex(&runtime, value) {
			return parts(&runtime, value)
		}
		if signatures.isEmpty {
			throw Support.typeObjectInvocant(&runtime, method, "Complex", value)
		}
		throw Support.noMatch(&runtime, method, arguments, signatures: signatures)
	}

	// The invocant of a method that reads the parts as attributes.
	static func attributes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> ComplexNumber {
		let value = runtime.heap.decont(arguments[0])
		guard isComplex(&runtime, value) else {
			throw Rationals.noAttributes(&runtime, value)
		}
		return parts(&runtime, value)
	}

	// An argument for a parameter declared `Real`: its number, or nil for
	// a value of another type, a type object among them.
	static func realArgument(_ runtime: inout Runtime, _ argument: Value) throws(Raise) -> Double? {
		let value = runtime.heap.decont(argument)
		if runtime.isJunction(value) {
			// The call is made for each value of the junction.
			throw runtime.junctionRefused(value)
		}
		guard runtime.isRealNumber(value) || Ordering.isRealObject(&runtime, value) else {
			return nil
		}
		let number = try runtime.numify(value)
		return Ordering.double(&runtime, number)
	}

	// True for the type object of a type of real numbers, whose methods
	// need an instance, where those of other types take it for zero.
	static func isRealTypeObject(_ runtime: inout Runtime, _ value: Value) -> Bool {
		guard Support.isTypeObject(runtime, value) else {
			return false
		}
		let type = runtime.heap.typeID(of: value)
		for number in [TypeID.int, .num, .rat, .fatRat] where runtime.types.isSubtype(type, of: number) {
			return true
		}
		return false
	}

	// The number the invocant of a method of `Cool` stands for.
	static func coolNumber(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		if isRealTypeObject(&runtime, value) {
			throw Support.typeObjectInvocant(&runtime, method, "Real", value)
		}
		return try runtime.numifyAny(value)
	}

	// MARK: The step to a real number

	/// The real number a complex one stands for where a value of the type
	/// `target` is needed: its real part, as long as the imaginary part is
	/// closer to zero than `$*TOLERANCE`.
	///
	/// - Parameters:
	///   - number: The parts.
	///   - source: The number as the failure gives it back; it does not
	///     have to be rooted.
	///   - target: The name of the type the number was to become.
	/// - Throws: ``Raise`` of class `X::Numeric::Real`, a plain throw.
	static func realPart(
		_ runtime: inout Runtime, of number: ComplexNumber, source: Value, target: String
	) throws(Raise) -> Double {
		if number.isReal || number.im == 0 || number.im.magnitude < runtime.imaginaryTolerance() {
			return number.re
		}
		let shown = ComplexForms.text(number)
		throw notReal(&runtime, shown: shown, source: source, target: target, reason: "imaginary part not zero")
	}

	/// ``realPart(_:of:source:target:)`` for a value that is itself the
	/// source of the failure.
	///
	/// - Parameter value: A value ``isComplex(_:_:)`` is true for.
	static func realPart(_ runtime: inout Runtime, ofValue value: Value, target: String) throws(Raise) -> Double {
		let number = parts(&runtime, value)
		return try realPart(&runtime, of: number, source: value, target: target)
	}

	// The failure of a complex number where a real one is needed. The
	// exception is made now: a number among its attributes is an object.
	static func notReal(
		_ runtime: inout Runtime, shown: String, source: Value?, target: String, reason: String
	) -> Raise {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if let source {
			runtime.heap.protect(source)
		}
		var fields: [(name: String, value: Value)] = []
		if let type = runtime.findType(named: target) {
			fields.append((name: "target", value: .object(runtime.types.typeObject(of: type))))
		}
		let reasonText = runtime.heap.keep(runtime.heap.makeStr(reason))
		fields.append((name: "reason", value: reasonText))
		let sourceValue = source ?? runtime.heap.keep(runtime.heap.makeStr(shown))
		fields.append((name: "source", value: sourceValue))
		let message = "Cannot convert \(shown) to \(target): \(reason)"
		let exception = runtime.heap.keep(runtime.makeException(.numericReal, message: message, fields: fields))
		return runtime.raise(exception: exception)
	}

	/// The failure of `<=>` on numbers that are not on one line.
	static func notOrderable(_ runtime: inout Runtime) -> Raise {
		notReal(&runtime, shown: "Complex", source: nil, target: "Real", reason: "Complex is not numerically orderable")
	}

	// MARK: The number itself

	// `Complex.new`: zero; `Complex.new(re, im)`: two real numbers.
	static func complexNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			return runtime.makeComplex(ComplexNumber(re: 0, im: 0))
		}
		if arguments.count == 3, let real = try realArgument(&runtime, arguments[1]),
			let imaginary = try realArgument(&runtime, arguments[2])
		{
			return runtime.makeComplex(ComplexNumber(re: real, im: imaginary))
		}
		throw Support.noMatch(
			&runtime, "new", arguments, signatures: ["(Complex $:: *%_)", "(Complex $:: Num $re, Num $im, *%_)"])
	}

	static func realPartMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.num(try attributes(&runtime, arguments).re)
	}

	static func imaginaryPartMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.num(try attributes(&runtime, arguments).im)
	}

	static func reals(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try invocant(&runtime, arguments, "reals")
		return runtime.makeList([.num(number.re), .num(number.im)])
	}

	// `.polar`: the distance from zero and the angle.
	static func polar(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try attributes(&runtime, arguments)
		return runtime.makeList([.num(number.magnitude), .num(number.angle)])
	}

	static func isNaN(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(try invocant(&runtime, arguments, "isNaN").isNaN)
	}

	// Zero is false, whatever the signs of its parts; a NaN is true.
	static func complexBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isComplex(&runtime, value) else {
			return .bool(false)
		}
		return .bool(!parts(&runtime, value).isZero)
	}

	// MARK: Conversions

	// `.Numeric`: the number itself; the type object counts as zero, with
	// a warning.
	static func complexNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		if runtime.heap.isComplex(value) {
			return value
		}
		try Support.warnUndefinedNumeric(&runtime, value)
		return runtime.makeComplex(ComplexNumber(re: 0, im: 0))
	}

	// `.Complex` of a complex number: itself, the type object included; of
	// a `ComplexStr` its number.
	static func complexComplex(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		if runtime.heap.isComplex(value) {
			return value
		}
		if isComplexStr(&runtime, value) {
			return Allomorphs.numericPart(runtime, value)
		}
		if runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .str) {
			throw Support.typeObjectInvocant(&runtime, "Complex", runtime.typeName(of: value), value)
		}
		return value
	}

	/// `.Real` of a complex number: its real part, or a `Failure` when the
	/// imaginary part counts. The type object is zero, with a warning.
	static func complexReal(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isComplex(&runtime, value) else {
			try Support.warnUndefinedNumeric(&runtime, value)
			return .num(0)
		}
		do {
			return .num(try realPart(&runtime, ofValue: value, target: "Real"))
		} catch {
			throw runtime.asFailure(error)
		}
	}

	/// The conversion of a complex number to a type of real numbers: the
	/// method of that name of its real part, called with the arguments
	/// behind the invocant.
	///
	/// - Parameters:
	///   - method: The name of the method.
	///   - target: The type a failure names.
	static func converted(
		_ runtime: inout Runtime, _ arguments: Arguments, _ method: String, target: String
	) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isComplex(&runtime, value) else {
			throw Support.typeObjectInvocant(&runtime, method, "Complex", value)
		}
		let real = try realPart(&runtime, ofValue: value, target: target)
		var rest: [Value] = []
		var index = 1
		while index < arguments.count {
			rest.append(arguments[index])
			index += 1
		}
		return try runtime.callMethod(runtime.symbols.intern(method), on: .num(real), rest)
	}

	// `.Complex` of any other value: its number, with an imaginary part of
	// zero unless it is complex already.
	static func coolComplex(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		if isRealTypeObject(&runtime, value) {
			throw Support.typeObjectInvocant(&runtime, "Complex", "Real", value)
		}
		let number = try numberOrFailure(&runtime, value)
		if runtime.isFailure(number) || runtime.heap.isComplex(number) {
			return number
		}
		return runtime.makeComplex(runtime.complexNumber(ofNumber: number))
	}

	// MARK: Rounding

	/// A complex number with both parts rounded down, up or toward zero.
	/// `value` is one ``isComplex(_:_:)`` is true for; the result is not
	/// rooted.
	static func floor(_ runtime: inout Runtime, _ value: Value) -> Value {
		let number = parts(&runtime, value)
		return runtime.makeComplex(number.rounded { $0.rounded(.down) })
	}

	/// See ``floor(_:_:)``.
	static func ceiling(_ runtime: inout Runtime, _ value: Value) -> Value {
		let number = parts(&runtime, value)
		return runtime.makeComplex(number.rounded { $0.rounded(.up) })
	}

	/// See ``floor(_:_:)``.
	static func truncate(_ runtime: inout Runtime, _ value: Value) -> Value {
		let number = parts(&runtime, value)
		return runtime.makeComplex(number.rounded { $0.rounded(.towardZero) })
	}

	/// A complex number with both parts rounded to the nearest whole
	/// number, or to the nearest multiple of a unit; half way rounds up.
	///
	/// - Parameters:
	///   - value: One ``isComplex(_:_:)`` is true for, in rooted memory
	///     when there is a unit.
	///   - unit: The unit as the program gave it.
	/// - Returns: The number; not rooted.
	/// - Throws: ``Raise`` for a unit that is zero or no real number.
	static func round(_ runtime: inout Runtime, _ value: Value, unit: Value?) throws(Raise) -> Value {
		let number = parts(&runtime, value)
		guard let unit else {
			return runtime.makeComplex(number.rounded(ComplexNumber.nearest))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let given = runtime.heap.decont(unit)
		if Support.isTypeObject(runtime, given) {
			throw runtime.raise(
				.numericUninitialized, "Use of uninitialized value of type \(runtime.typeName(of: given)) in numeric context")
		}
		var scale = runtime.heap.keep(try runtime.numifyAny(given))
		if runtime.heap.isComplex(scale) {
			scale = .num(try realPart(&runtime, ofValue: scale, target: "Real"))
		}
		let real = try multiple(&runtime, number.re, of: scale)
		let imaginary = try multiple(&runtime, number.im, of: scale)
		return runtime.makeComplex(ComplexNumber(re: real, im: imaginary))
	}

	// The multiple of a unit nearest to a number. The count of units is
	// multiplied with the unit as it is, so that a unit of 1/100 gives the
	// number nearest to the decimal fraction. The unit is rooted.
	static func multiple(_ runtime: inout Runtime, _ number: Double, of unit: Value) throws(Raise) -> Double {
		let size = Ordering.double(&runtime, unit)
		if size == 0 {
			throw Support.divisionByZero(
				&runtime, dividend: number == 0 ? nil : NumText.format(number), numerator: .num(number), "using /")
		}
		let count = (number / size + 0.5).rounded(.down)
		guard let whole = runtime.intFromNum(count) else {
			return count * size
		}
		runtime.heap.protect(whole)
		let product = try runtime.numericProduct(whole, unit)
		return Ordering.double(&runtime, product)
	}

	static func roundMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		_ = try invocant(&runtime, arguments, "round", roundSignatures)
		if arguments.count > 2 {
			throw Support.noMatch(&runtime, "round", arguments, signatures: roundSignatures)
		}
		return try round(&runtime, runtime.heap.decont(arguments[0]), unit: arguments.count == 2 ? arguments[1] : nil)
	}

	// MARK: Functions

	/// The quotient of two operands of which at least one is complex. A
	/// real divisor that is zero gives a `Failure`; a complex one does not.
	static func quotient(_ runtime: inout Runtime, _ dividend: ComplexNumber, _ divisor: ComplexNumber) throws(Raise) -> Value {
		if divisor.isReal && divisor.re == 0 {
			let shown = dividend.isZero ? nil : ComplexForms.text(dividend)
			let numerator = runtime.makeComplex(dividend)
			throw runtime.asFailure(Support.divisionByZero(&runtime, dividend: shown, numerator: numerator, "using /"))
		}
		return runtime.makeComplex(dividend.divided(by: divisor))
	}

	/// The logarithm to a base, for two operands of which at least one is
	/// complex: the quotient of the natural logarithms. A negative real
	/// operand has none (NaN); only a complex one has the logarithm with
	/// an imaginary part.
	static func logarithm(_ runtime: inout Runtime, _ number: ComplexNumber, base: ComplexNumber) throws(Raise) -> Value {
		let dividend = number.isReal ? ComplexNumber(real: log(number.re)) : number.naturalLogarithm()
		let divisor = base.isReal ? ComplexNumber(real: log(base.re)) : base.naturalLogarithm()
		return try quotient(&runtime, dividend, divisor)
	}

	// `z.exp`: e to the power z; `z.exp(base)`: `base ** z`.
	static func exponential(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try invocant(&runtime, arguments, "exp", exponentialSignatures)
		if arguments.count == 1 {
			return runtime.makeComplex(number.exponential())
		}
		try Support.expect(2, arguments, "exp", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let exponent = runtime.heap.keep(runtime.makeComplex(number))
		return try NumericOperators.power(&runtime, arguments[1], exponent)
	}

	// `z.log`: the natural logarithm; `z.log(base)`: that to a base.
	static func logarithmMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try invocant(&runtime, arguments, "log", logarithmSignatures)
		if arguments.count == 1 {
			return runtime.makeComplex(number.naturalLogarithm())
		}
		try Support.expect(2, arguments, "log", &runtime)
		let base = try runtime.numifyAny(arguments[1])
		return try logarithm(&runtime, number, base: runtime.complexNumber(ofNumber: base))
	}

	// `.narrow`: zero is the `Int` 0; a number whose imaginary part is
	// negligible beside the real one is its real part narrowed; any other
	// stays as it is.
	static func narrow(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try invocant(&runtime, arguments, "narrow")
		if number.isZero {
			return .int(0)
		}
		if number.re != 0 {
			let share = (number.im / number.re).magnitude
			if share == 0 || share < runtime.imaginaryTolerance() {
				return try runtime.callMethod(runtime.symbols.intern("narrow"), on: .num(number.re))
			}
		}
		return runtime.heap.decont(arguments[0])
	}

	// `.sign`: that of the real number the complex one stands for.
	static func sign(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = runtime.heap.keep(try runtime.numifyAny(arguments[0]))
		let real = try realPart(&runtime, ofValue: number, target: "Real")
		return try runtime.callMethod(runtime.symbols.intern("sign"), on: .num(real))
	}

	// `.succ` and `.pred`: the real part one more or one less. The type
	// object counts as zero.
	static func step(_ runtime: inout Runtime, _ arguments: Arguments, by delta: Double) throws(Raise) -> Value {
		let value = try runtime.numifyAny(arguments[0])
		let number = runtime.complexNumber(ofNumber: value)
		return runtime.makeComplex(ComplexNumber(re: number.re + delta, im: number.im))
	}

	// `.conj` of a value that is no `Complex`: a real number is its own
	// conjugate and stays what it is.
	static func coolConj(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "conj", &runtime)
		let value = runtime.heap.decont(arguments[0])
		if runtime.isRealNumber(value) {
			return value
		}
		let number = try coolNumber(&runtime, arguments, "conj")
		guard runtime.heap.isComplex(number) else {
			return number
		}
		return runtime.makeComplex(runtime.heap.complexParts(of: number).conjugate)
	}

	// MARK: Polar form

	// `x.cis`: the number at distance 1 and angle x.
	static func coolCis(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "cis", &runtime)
		let number = try coolNumber(&runtime, arguments, "cis")
		return runtime.makeComplex(runtime.complexNumber(ofNumber: number).unitAtAngle())
	}

	// The routine takes a real number and nothing that would have to be
	// converted to one.
	static func cisRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "cis", &runtime)
		guard let angle = try realArgument(&runtime, arguments[0]) else {
			throw noRoutineMatch(&runtime, "cis", arguments, "(Real $a)")
		}
		return runtime.makeComplex(ComplexNumber(real: angle).unitAtAngle())
	}

	// `distance.unpolar(angle)`. On a number the angle has to be a real
	// number; any other invocant is read as a number, and so is the angle.
	static func coolUnpolar(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "unpolar", &runtime)
		let isNumber = runtime.isRealNumber(runtime.heap.decont(arguments[0]))
		let number = try coolNumber(&runtime, arguments, "unpolar")
		if runtime.heap.isComplex(number) {
			throw BufferMethods.noMethod(&runtime, arguments, "unpolar")
		}
		let distance = Ordering.double(&runtime, number)
		if !isNumber {
			let given = try runtime.numify(arguments[1])
			let angle = Ordering.double(&runtime, given)
			return runtime.makeComplex(ComplexNumber.polar(magnitude: distance, angle: angle))
		}
		guard let angle = try realArgument(&runtime, arguments[1]) else {
			let shown = Rationals.describe(&runtime, runtime.heap.decont(arguments[1]))
			throw runtime.raise(
				.typeCheckBindingParameter,
				"Type check failed in binding to parameter '$angle'; expected Real but got \(shown)",
				fields: [FaultField("symbol", .string("$angle")), FaultField("expected", .type("Real"))]
			)
		}
		return runtime.makeComplex(ComplexNumber.polar(magnitude: distance, angle: angle))
	}

	static func unpolarRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "unpolar", &runtime)
		guard let distance = try realArgument(&runtime, arguments[0]), let angle = try realArgument(&runtime, arguments[1]) else {
			throw noRoutineMatch(&runtime, "unpolar", arguments, "(Real $mag, Real $angle)")
		}
		return runtime.makeComplex(ComplexNumber.polar(magnitude: distance, angle: angle))
	}

	// A complex number is no distance. Without a method of its own it
	// would get the one of `Cool`.
	static func noUnpolar(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw BufferMethods.noMethod(&runtime, arguments, "unpolar")
	}

	// The failure of a routine none of whose forms takes the arguments.
	static func noRoutineMatch(
		_ runtime: inout Runtime, _ routine: String, _ arguments: Arguments, _ signature: String
	) -> Raise {
		var described: [String] = []
		var index = 0
		while index < arguments.count {
			let value = runtime.heap.decont(arguments[index])
			described.append(runtime.typeName(of: value) + (runtime.heap.isDefined(value) ? ":D" : ":U"))
			index += 1
		}
		return runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller \(routine)(\(described.joined(separator: ", "))); none of these signatures matches:\n    \(signature)"
		)
	}

	// MARK: Roots

	// `x.roots(n)` and `roots(x, n)`: the n numbers whose n-th power is x,
	// as a `Seq`. The first root is the number itself; NaN stands for a
	// count below one and for a number with a part that is not finite.
	static func rootsMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "roots", &runtime)
		let value = try coolNumber(&runtime, arguments, "roots")
		let number = runtime.complexNumber(ofNumber: value)
		let count = try rootCount(&runtime, arguments[1])
		if count < 1 {
			return .num(.nan)
		}
		if count == 1 {
			return runtime.makeComplex(number)
		}
		guard number.re.isFinite && number.im.isFinite else {
			return .num(.nan)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
		for root in number.roots(count) {
			// Each number is in the list before the next one is made.
			runtime.listPush(list, runtime.makeComplex(root))
		}
		return Support.countedSeq(&runtime, of: list)
	}

	// The number of roots asked for: the integer of the argument.
	static func rootCount(_ runtime: inout Runtime, _ argument: Value) throws(Raise) -> Int {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var number = runtime.heap.keep(try runtime.numifyAny(argument))
		if runtime.heap.isComplex(number) {
			number = .num(try realPart(&runtime, ofValue: number, target: "Int"))
		}
		let whole = runtime.heap.plainInt(try NumberConversions.truncatedInteger(&runtime, number))
		if whole.isInt {
			return Int(whole.intValue)
		}
		if runtime.intSign(whole) < 0 {
			return 0
		}
		throw runtime.fail(.invalidOperand, "Too many roots to compute: \(runtime.intDecimalString(whole))")
	}

	// MARK: The imaginary unit

	// `(expression)i`: the value times the imaginary unit. The type object
	// of a number has no value to multiply; that of any other type is
	// asked for its number.
	static func postfixUnit(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "postfix:<i>", &runtime)
		let value = runtime.heap.decont(arguments[0])
		if isRealTypeObject(&runtime, value) {
			throw Support.typeObjectInvocant(&runtime, "Num", runtime.typeName(of: value), value)
		}
		let number = try runtime.numifyAny(value)
		return runtime.makeComplex(runtime.complexNumber(ofNumber: number).timesUnit)
	}
}
