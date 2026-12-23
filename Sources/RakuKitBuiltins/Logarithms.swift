// `log`, `log2` and `log10`, each as a routine and as a method. An integer
// or a fraction that no `Num` holds is scaled to a significand and a power
// of 2, whose logarithms are added: its `Num` would be an infinity or zero,
// its logarithm is finite.

import Darwin
import RakuKitCore

enum Logarithms {
	static func install(into runtime: inout Runtime) {
		NumberFunctions.install(
			NumberFunction(
				name: "log",
				most: 2,
				candidates: [
					"(Numeric $x)", "(Numeric $x, Numeric $base)", "(Cool $x)", "(Cool $x, Cool $base)", "(num $x --> num)",
				],
				worker: "log",
				workerCandidates: methodForms,
				countsByCandidates: true,
				body: logarithm
			),
			into: &runtime)
		let functions: [(name: String, body: NumberFunction.Body)] = [
			("log2", binaryLogarithm), ("log10", decimalLogarithm),
		]
		for entry in functions {
			NumberFunctions.install(
				NumberFunction(
					name: entry.name,
					candidates: ["(Numeric $x)", "(Cool $x)"],
					worker: "log",
					workerArguments: "Num:D",
					workerCandidates: methodForms,
					body: entry.body
				),
				into: &runtime)
		}
	}

	// The forms of the method `log` for a kind of number.
	static func methodForms(_ kind: NumberKind) -> [String] {
		let ofNumeric = ["(Numeric:D $:: Cool $base, *%_)", "(Numeric:D $:: Numeric $base, *%_)"]
		let ofReal = ["(Real:D $:: *%_)", "(Real:D $:: Real $base, *%_)"]
		switch kind {
		case .num:
			return ["(Num:D $:: *%_)", "(Num:D $:: Num \\base, *%_)"] + ofReal + ofNumeric
		case .integer, .rational, .real:
			return ofReal + ofNumeric
		case .complex:
			return ["(Complex:D $:: *%_)"] + ofNumeric
		case .numeric:
			return ofNumeric
		case .other:
			return ["(Cool:D $:: *%_)", "(Cool:D $:: $base, *%_)"]
		}
	}

	// MARK: Real numbers

	// The number as `significand · 2^exponent` when it is positive and its
	// `Num` would be an infinity or zero; `nil` when the `Num` serves.
	static func scaled(_ runtime: inout Runtime, _ number: Value) -> (significand: Double, exponent: Int)? {
		if number.isInt || number.isNum {
			return nil
		}
		if runtime.heap.isRational(number) {
			let parts = runtime.rationalParts(of: number)
			guard runtime.intSign(parts.numerator) > 0, !runtime.intIsZero(parts.denominator) else {
				return nil
			}
			let value = runtime.rationalToNum(number)
			if value.isFinite && value >= Double.leastNormalMagnitude {
				return nil
			}
			return runtime.intRatioScaledNum(parts.numerator, parts.denominator)
		}
		guard runtime.heap.isInteger(number), runtime.intSign(number) > 0, !runtime.double(ofNumber: number).isFinite else {
			return nil
		}
		return runtime.intScaledNum(number)
	}

	// The `Num` of a real number for a logarithm: a negative fraction too
	// small for a `Num` stays negative, so that its logarithm is NaN.
	static func argumentValue(_ runtime: inout Runtime, _ number: Value) -> Double {
		let value = Ordering.double(&runtime, number)
		if value == 0 && runtime.heap.isRational(number) && runtime.intSign(runtime.heap.numerator(of: number)) < 0 {
			return .nan
		}
		return value
	}

	// The logarithms of 2 are split in a high part, whose product with an
	// exponent is exact, and the rest.
	static func natural(_ runtime: inout Runtime, _ number: Value) -> Double {
		if let (significand, exponent) = scaled(&runtime, number) {
			let e = Double(exponent)
			return e * 6.93147180369123816490e-01 + (e * 1.90821492927058770002e-10 + Darwin.log(significand))
		}
		return Darwin.log(argumentValue(&runtime, number))
	}

	static func binary(_ runtime: inout Runtime, _ number: Value) -> Double {
		if let (significand, exponent) = scaled(&runtime, number) {
			return Double(exponent) + Darwin.log2(significand)
		}
		return Darwin.log(argumentValue(&runtime, number)) / Darwin.log(2.0)
	}

	static func decimal(_ runtime: inout Runtime, _ number: Value) -> Double {
		if let (significand, exponent) = scaled(&runtime, number) {
			let e = Double(exponent)
			return e * 3.01029995663611771306e-01 + (e * 3.69423907715893204e-13 + Darwin.log10(significand))
		}
		return Darwin.log(argumentValue(&runtime, number)) / Darwin.log(10.0)
	}

	// MARK: Functions

	// `log(x)`: the natural logarithm; `log(x, base)`: the quotient of the
	// two natural logarithms, which fails as a Num division by zero when
	// the base is 1.
	static func logarithm(_ runtime: inout Runtime, _ number: Value, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(number)
		if arguments.count < 2 {
			if runtime.heap.isComplex(number) {
				return runtime.makeComplex(runtime.heap.complexParts(of: number).naturalLogarithm())
			}
			return .num(natural(&runtime, number))
		}
		let given = try NumberFunctions.secondNumber(&runtime, arguments, "log") { (runtime: inout Runtime) -> [String] in
			let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
			return methodForms(NumberFunctions.kind(&runtime, of: type))
		}
		let base = runtime.heap.keep(given)
		if runtime.heap.isComplex(number) || runtime.heap.isComplex(base) {
			let value = runtime.complexNumber(ofNumber: number)
			let radix = runtime.complexNumber(ofNumber: base)
			return try ComplexNumbers.logarithm(&runtime, value, base: radix)
		}
		let dividend = natural(&runtime, number)
		let divisor = natural(&runtime, base)
		if divisor == 0 {
			throw runtime.asFailure(Support.divisionByZero(&runtime, dividend: dividend == 0 ? nil : NumText.format(dividend), numerator: .num(dividend), "using /"))
		}
		return .num(dividend / divisor)
	}

	static func binaryLogarithm(_ runtime: inout Runtime, _ number: Value, _: Arguments) throws(Raise) -> Value {
		if runtime.heap.isComplex(number) {
			return complexLogarithm(&runtime, number, base: 2)
		}
		return .num(binary(&runtime, number))
	}

	static func decimalLogarithm(_ runtime: inout Runtime, _ number: Value, _: Arguments) throws(Raise) -> Value {
		if runtime.heap.isComplex(number) {
			return complexLogarithm(&runtime, number, base: 10)
		}
		return .num(decimal(&runtime, number))
	}

	// The logarithm of a complex number to a real base: each part divided
	// by the logarithm of the base.
	static func complexLogarithm(_ runtime: inout Runtime, _ number: Value, base: Double) -> Value {
		let parts = runtime.heap.complexParts(of: number).naturalLogarithm()
		return runtime.makeComplex(parts.divided(by: ComplexNumber(real: Darwin.log(base))))
	}
}
