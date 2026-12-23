// The mathematics of complex numbers beyond `+`, `-` and `*`: division,
// powers, the exponential function and its relatives, and rounding. All of
// it works on plain data and knows nothing of the runtime.
//
// The formulas are the plain ones, without the scaling that would keep an
// intermediate result in range: the language defines its results by them,
// down to the last digit (`(1e200+1e200i).abs` is `Inf`).
//
// An operand that was a real number (`ComplexNumber.isReal`) is told apart
// where the language has a rule of its own for it.

import Darwin
import RakuKitCore

extension ComplexNumber {
	/// The distance from zero.
	var magnitude: Double {
		if isReal {
			return re.magnitude
		}
		return (re * re + im * im).squareRoot()
	}

	/// The angle from the positive real axis, from -π to π. The sign of a
	/// zero imaginary part tells the two sides of the negative axis.
	var angle: Double {
		atan2(im, re)
	}

	/// True when both parts are zero, of whatever sign.
	var isZero: Bool {
		re == 0 && im == 0
	}

	/// True when either part is not a number.
	var isNaN: Bool {
		re.isNaN || im.isNaN
	}

	/// The number with the imaginary part of the other sign.
	var conjugate: ComplexNumber {
		ComplexNumber(re: re, im: -im)
	}

	/// The number times the imaginary unit.
	var timesUnit: ComplexNumber {
		isReal ? ComplexNumber(re: 0, im: re) : ComplexNumber(re: -im, im: re)
	}

	/// The number at a distance from zero and an angle.
	static func polar(magnitude: Double, angle: Double) -> ComplexNumber {
		ComplexNumber(re: magnitude * cos(angle), im: magnitude * sin(angle))
	}

	// MARK: Division and powers

	/// The quotient. A real divisor divides each part; a complex one that
	/// is zero gives a number without a value, never a failure. Whether a
	/// real zero is a failure is for the caller to say.
	func divided(by divisor: ComplexNumber) -> ComplexNumber {
		if divisor.isReal {
			if isReal {
				return ComplexNumber(real: re / divisor.re)
			}
			return ComplexNumber(re: re / divisor.re, im: im / divisor.re)
		}
		let scale = divisor.re * divisor.re + divisor.im * divisor.im
		return ComplexNumber(
			re: (re * divisor.re + im * divisor.im) / scale,
			im: (im * divisor.re - re * divisor.im) / scale
		)
	}

	/// The power. Zero to the power zero is one, zero to any other complex
	/// power zero. A whole real exponent multiplies the number out, any
	/// other power goes through the logarithm, which for a negative real
	/// base is the complex one.
	func raised(to exponent: ComplexNumber) -> ComplexNumber {
		if exponent.isReal {
			return raised(toReal: exponent.re)
		}
		if isZero {
			return ComplexNumber(re: exponent.isZero ? 1 : 0, im: 0)
		}
		return (exponent * naturalLogarithm()).exponential()
	}

	private func raised(toReal exponent: Double) -> ComplexNumber {
		if exponent == 0 {
			return ComplexNumber(re: 1, im: 0)
		}
		if isNaN || exponent.isNaN {
			return ComplexNumber(re: .nan, im: .nan)
		}
		if exponent.isInfinite {
			let vanishes = exponent > 0 ? magnitude < 1 : magnitude > 1
			return vanishes ? ComplexNumber(re: 0, im: 0) : ComplexNumber(re: .nan, im: .nan)
		}
		if exponent == exponent.rounded(.towardZero) {
			return raised(toWhole: exponent)
		}
		return (ComplexNumber(real: exponent) * naturalLogarithm()).exponential()
	}

	// Squares the number again and again and multiplies the squares the
	// binary digits of the exponent ask for. Halving a `Double` is exact,
	// so an exponent of any size a `Double` holds is walked digit by digit.
	private func raised(toWhole exponent: Double) -> ComplexNumber {
		let one = ComplexNumber(re: 1, im: 0)
		if self == one || exponent == 1 {
			return self
		}
		var product = one
		var square = ComplexNumber(re: re, im: im)
		var rest = exponent.magnitude
		while rest > 0 {
			let half = (rest / 2).rounded(.down)
			if rest != half * 2 {
				product = product * square
			}
			rest = half
			square = square * square
		}
		return exponent < 0 ? one.divided(by: product) : product
	}

	/// The square root with a real part that is not negative; its imaginary
	/// part has the sign of the number's.
	func squareRoot() -> ComplexNumber {
		let distance = magnitude
		let real = ((distance + re) / 2).squareRoot()
		let imaginary = ((distance - re) / 2).squareRoot()
		return ComplexNumber(re: real, im: im < 0 ? -imaginary : imaginary)
	}

	// MARK: Exponential and logarithm

	/// e to the power of the number.
	func exponential() -> ComplexNumber {
		ComplexNumber.polar(magnitude: exp(re), angle: im)
	}

	/// The natural logarithm with an imaginary part from -π to π. That of a
	/// real operand is a real operand again, unless it is negative: then it
	/// has the imaginary part π.
	func naturalLogarithm() -> ComplexNumber {
		if isReal {
			return re < 0 ? ComplexNumber(re: log(-re), im: .pi) : ComplexNumber(real: log(re))
		}
		return ComplexNumber(re: log(magnitude), im: angle)
	}

	/// The number at distance one whose angle this number is: e to the
	/// power of the number times the imaginary unit. It is computed as the
	/// cosine plus the sine times the unit.
	func unitAtAngle() -> ComplexNumber {
		if isReal {
			return ComplexNumber.polar(magnitude: 1, angle: re)
		}
		let cosine = ComplexNumber(re: cos(re) * cosh(im), im: -(sin(re) * sinh(im)))
		let sine = ComplexNumber(re: sin(re) * cosh(im), im: cos(re) * sinh(im))
		return cosine + sine * ComplexNumber(re: 0, im: 1)
	}

	/// The `count` numbers whose power `count` this number is, the one with
	/// the smallest angle first.
	///
	/// - Parameter count: At least 1.
	func roots(_ count: Int) -> [ComplexNumber] {
		let distance = pow(magnitude, 1 / Double(count))
		let start = angle
		return (0..<count).map { index in
			ComplexNumber.polar(magnitude: distance, angle: (start + Double(index) * 2 * .pi) / Double(count))
		}
	}

	// MARK: Rounding

	/// Each part rounded by a rule. A zero comes out positive, as the zero
	/// of an integer is.
	func rounded(_ rule: (Double) -> Double) -> ComplexNumber {
		ComplexNumber(re: rule(re) + 0, im: rule(im) + 0)
	}

	/// The nearest whole number, half way rounding up. An infinity and a
	/// NaN stay what they are.
	static func nearest(_ number: Double) -> Double {
		let low = number.rounded(.down)
		return number - low >= 0.5 ? low + 1 : low
	}
}
