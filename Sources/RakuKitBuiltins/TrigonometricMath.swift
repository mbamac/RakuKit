// The mathematics of the circular and the hyperbolic functions and their
// inverses, for real and for complex numbers. All of it works on plain data
// and knows nothing of the runtime.
//
// The order of the operations is part of the result: another way to write
// the same formula changes the last digits, the sign of a zero or, for some
// functions, the branch. The formulas are therefore kept as they are even
// where a shorter or a more exact one exists.

import Darwin
import RakuKitCore

/// A trigonometric function of one number; the raw value is its name.
enum TrigonometricFunction: String, CaseIterable {
	case sin, cos, tan, sec, cosec, cotan
	case asin, acos, atan, asec, acosec, acotan
	case sinh, cosh, tanh, sech, cosech, cotanh
	case asinh, acosh, atanh, asech, acosech, acotanh

	/// Whether a real zero is an error: the function is one of the
	/// reciprocal, and the reciprocal of zero is asked for as a division.
	/// A complex zero gives a number without a value instead.
	var dividesByArgument: Bool {
		switch self {
		case .asech, .acosech, .acotanh:
			return true
		default:
			return false
		}
	}

	/// The function of a real number; NaN outside of where it is defined.
	/// For a function that ``dividesByArgument`` the number is not zero.
	func real(_ x: Double) -> Double {
		switch self {
		case .sin:
			return Darwin.sin(x)
		case .cos:
			return Darwin.cos(x)
		case .tan:
			return Darwin.tan(x)
		case .sec:
			return 1 / Darwin.cos(x)
		case .cosec:
			return 1 / Darwin.sin(x)
		case .cotan:
			return 1 / Darwin.tan(x)
		case .asin:
			return Darwin.asin(x)
		case .acos:
			return Darwin.acos(x)
		case .atan:
			return Darwin.atan(x)
		case .asec:
			return Darwin.acos(1 / x)
		case .acosec:
			return Darwin.asin(1 / x)
		case .acotan:
			return Darwin.atan(1 / x)
		case .sinh:
			return Darwin.sinh(x)
		case .cosh:
			return Darwin.cosh(x)
		case .tanh:
			return Darwin.tanh(x)
		case .sech:
			return 1 / Darwin.cosh(x)
		case .cosech:
			return 1 / Darwin.sinh(x)
		case .cotanh:
			return 1 / Darwin.tanh(x)
		case .asinh:
			return TrigonometricFunction.areaSine(x)
		case .acosh:
			return TrigonometricFunction.areaCosine(x)
		case .atanh:
			return TrigonometricFunction.areaTangent(x)
		case .asech:
			return TrigonometricFunction.areaCosine(1 / x)
		case .acosech:
			return TrigonometricFunction.areaSine(1 / x)
		case .acotanh:
			return TrigonometricFunction.areaTangent(1 / x)
		}
	}

	/// The function of a complex number.
	func complex(_ z: ComplexNumber) -> ComplexNumber {
		let one = ComplexNumber(re: 1, im: 0)
		switch self {
		case .sin:
			return z.sine
		case .cos:
			return z.cosine
		case .tan:
			return z.tangent
		case .sec:
			return one.divided(by: z.cosine)
		case .cosec:
			return one.divided(by: z.sine)
		case .cotan:
			return z.cosine.divided(by: z.sine)
		case .asin:
			return z.arcSine
		case .acos:
			return z.arcCosine
		case .atan:
			return z.arcTangent
		case .asec:
			return one.divided(by: z).arcCosine
		case .acosec:
			return one.divided(by: z).arcSine
		case .acotan:
			return one.divided(by: z).arcTangent
		case .sinh:
			return z.hyperbolicSine
		case .cosh:
			return z.hyperbolicCosine
		case .tanh:
			return z.hyperbolicTangent
		case .sech:
			return one.divided(by: z.hyperbolicCosine)
		case .cosech:
			return one.divided(by: z.hyperbolicSine)
		case .cotanh:
			return one.divided(by: z.hyperbolicTangent)
		case .asinh:
			return z.areaSine
		case .acosh:
			return z.areaCosine
		case .atanh:
			return z.areaTangent
		case .asech:
			return one.divided(by: z).areaCosine
		case .acosech:
			return one.divided(by: z).areaSine
		case .acotanh:
			return one.divided(by: z).areaTangent
		}
	}

	// MARK: Inverse hyperbolic functions of a real number

	// These are computed by their logarithms and not by the functions of
	// the system: the square of a number above 1e154 is an infinity, and
	// the language wants the infinity as the result.

	// Odd, so that the function of `-x` is exactly the negative one; a zero
	// keeps its sign, an infinity and a NaN are their own result.
	private static func areaSine(_ x: Double) -> Double {
		if x == 0 || !x.isFinite {
			return x
		}
		if x < 0 {
			return -areaSine(-x)
		}
		return Darwin.log(x + (x * x + 1).squareRoot())
	}

	private static func areaCosine(_ x: Double) -> Double {
		if x < 1 {
			return .nan
		}
		return Darwin.log(x + (x * x - 1).squareRoot())
	}

	// A zero keeps its sign, which the logarithm of one would lose.
	private static func areaTangent(_ x: Double) -> Double {
		if x == 0 {
			return x
		}
		if x == 1 {
			return .infinity
		}
		return Darwin.log((1 + x) / (1 - x)) / 2
	}
}

// The functions of a complex number the others are made of. A real number
// never gets here, it has the functions above.
extension ComplexNumber {
	// The zero added to the real part makes a negative zero positive.
	fileprivate var sine: ComplexNumber {
		ComplexNumber(re: Darwin.sin(re) * Darwin.cosh(im) + 0, im: Darwin.cos(re) * Darwin.sinh(im))
	}

	fileprivate var cosine: ComplexNumber {
		ComplexNumber(re: Darwin.cos(re) * Darwin.cosh(im), im: -(Darwin.sin(re) * Darwin.sinh(im)))
	}

	fileprivate var tangent: ComplexNumber {
		sine.divided(by: cosine)
	}

	// The number times the imaginary unit by the rule for any product,
	// which gives other signs of zeros than `timesUnit`.
	private var timesUnitInFull: ComplexNumber {
		ComplexNumber(re: 0, im: 1) * self
	}

	fileprivate var hyperbolicSine: ComplexNumber {
		-timesUnitInFull.sine.timesUnit
	}

	fileprivate var hyperbolicCosine: ComplexNumber {
		timesUnitInFull.cosine
	}

	fileprivate var hyperbolicTangent: ComplexNumber {
		-timesUnitInFull.tangent.timesUnit
	}

	fileprivate var arcSine: ComplexNumber {
		let one = ComplexNumber(real: 1)
		let root = (one - self * self).squareRoot()
		return ComplexNumber(re: 0, im: -1) * (timesUnit + root).naturalLogarithm()
	}

	fileprivate var arcCosine: ComplexNumber {
		ComplexNumber(real: .pi / 2) - arcSine
	}

	fileprivate var arcTangent: ComplexNumber {
		let one = ComplexNumber(real: 1)
		let turned = timesUnit
		let difference = (one - turned).naturalLogarithm() - (one + turned).naturalLogarithm()
		return difference.timesUnit.divided(by: ComplexNumber(real: 2))
	}

	fileprivate var areaSine: ComplexNumber {
		let one = ComplexNumber(real: 1)
		return (self + (one + self * self).squareRoot()).naturalLogarithm()
	}

	fileprivate var areaCosine: ComplexNumber {
		let one = ComplexNumber(real: 1)
		return (self + (self * self - one).squareRoot()).naturalLogarithm()
	}

	fileprivate var areaTangent: ComplexNumber {
		let one = ComplexNumber(real: 1)
		return (one + self).divided(by: one - self).naturalLogarithm().divided(by: ComplexNumber(real: 2))
	}
}
