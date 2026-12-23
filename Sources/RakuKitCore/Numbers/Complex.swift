// `Complex`: the layout of the object, the value its two parts make, and
// what the operators with instructions do when an operand is complex.
//
// The type lives in the core for the reason `Rat` does: `+`, `-`, `*`,
// negation and the numeric comparisons are core functions shared with
// their instructions. Everything else (division, powers, the functions,
// the text forms, the constructor) is built-in code on top of what is
// here.

extension TypeID {
	/// `Complex`.
	@inlinable @inline(__always)
	public static var complex: TypeID { TypeID(raw: 36) }
}

extension PayloadKind {
	/// Marks the object of a complex number. No Swift value is stored
	/// under this kind; it tells the representation, whatever the type of
	/// the object.
	@inlinable @inline(__always)
	public static var complex: PayloadKind { PayloadKind(raw: 13) }
}

extension ExceptionName {
	/// `X::Numeric::Real`: a number that stands for no real number where
	/// one is needed.
	public static let numericReal = ExceptionName("X::Numeric::Real")
}

/// Field indices of a complex object. Both fields hold a `Num`, so the
/// collector finds no reference in them.
public enum ComplexLayout {
	/// The real part.
	@inlinable @inline(__always)
	public static var real: Int { 0 }

	/// The imaginary part.
	@inlinable @inline(__always)
	public static var imaginary: Int { 1 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 2 }
}

/// A complex number as plain data: nothing in it refers to the heap, so
/// it needs no root and can be kept across any allocation.
///
/// An operand that was a real number is marked (``isReal``): the
/// operators below then compute as the language does with a real and a
/// complex operand, which is not what an imaginary part of zero would
/// give. `1 + (2-0i)` keeps the negative zero, and `Inf * (1+1i)` has no
/// `NaN` in it.
public struct ComplexNumber: BitwiseCopyable, Sendable, Equatable {
	/// The real part.
	public var re: Double
	/// The imaginary part; zero for a real operand.
	public var im: Double
	/// True for an operand that was a real number and has no imaginary
	/// part at all. Two numbers that differ only in this are equal.
	public var isReal: Bool

	/// Creates a complex number from its parts.
	@inlinable @inline(__always)
	public init(re: Double, im: Double) {
		self.re = re
		self.im = im
		self.isReal = false
	}

	/// The real operand of an operator whose other operand is complex.
	@inlinable @inline(__always)
	public init(real: Double) {
		self.re = real
		self.im = 0
		self.isReal = true
	}

	/// Both parts equal, as `==` of the language compares them: a `NaN`
	/// in either part equals nothing.
	@inlinable @inline(__always)
	public static func == (a: ComplexNumber, b: ComplexNumber) -> Bool {
		a.re == b.re && a.im == b.im
	}

	/// The sum. A real operand changes the real part only.
	@inlinable @inline(__always)
	public static func + (a: ComplexNumber, b: ComplexNumber) -> ComplexNumber {
		if a.isReal {
			return b.isReal ? ComplexNumber(real: a.re + b.re) : ComplexNumber(re: a.re + b.re, im: b.im)
		}
		if b.isReal {
			return ComplexNumber(re: a.re + b.re, im: a.im)
		}
		return ComplexNumber(re: a.re + b.re, im: a.im + b.im)
	}

	/// The difference. A real number taken away changes the real part
	/// only; a complex number taken from a real one gives its imaginary
	/// part negated.
	@inlinable @inline(__always)
	public static func - (a: ComplexNumber, b: ComplexNumber) -> ComplexNumber {
		if a.isReal {
			return b.isReal ? ComplexNumber(real: a.re - b.re) : ComplexNumber(re: a.re - b.re, im: -b.im)
		}
		if b.isReal {
			return ComplexNumber(re: a.re - b.re, im: a.im)
		}
		return ComplexNumber(re: a.re - b.re, im: a.im - b.im)
	}

	/// The product. A real operand multiplies each part.
	@inlinable @inline(__always)
	public static func * (a: ComplexNumber, b: ComplexNumber) -> ComplexNumber {
		if a.isReal {
			return b.isReal ? ComplexNumber(real: a.re * b.re) : ComplexNumber(re: a.re * b.re, im: a.re * b.im)
		}
		if b.isReal {
			return ComplexNumber(re: a.re * b.re, im: a.im * b.re)
		}
		return ComplexNumber(re: a.re * b.re - a.im * b.im, im: a.re * b.im + a.im * b.re)
	}

	/// The negation as the prefix operator of the language computes it:
	/// the real part taken from zero, so that a zero of either sign gives
	/// a positive zero, and the imaginary part with its sign changed.
	@inlinable @inline(__always)
	public static prefix func - (a: ComplexNumber) -> ComplexNumber {
		if a.isReal {
			return ComplexNumber(real: -a.re)
		}
		return ComplexNumber(re: 0 - a.re, im: -a.im)
	}
}

extension Heap {
	/// Tells whether a value is a defined complex number. A container
	/// reference is not, and neither is a string that is also a complex
	/// number (`ComplexStr`): read the content of the first, ask the
	/// second for its number.
	@inlinable @inline(__always)
	public func isComplex(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.complex.raw
	}

	/// The parts of a complex number.
	///
	/// - Parameter value: A value for which ``isComplex(_:)`` is true.
	public func complexParts(of value: Value) -> ComplexNumber {
		ComplexNumber(
			re: field(value.ref, ComplexLayout.real).numValue,
			im: field(value.ref, ComplexLayout.imaginary).numValue
		)
	}
}

extension Runtime {
	/// Creates a `Complex`.
	///
	/// - Returns: The object, not rooted. One allocation.
	public mutating func makeComplex(_ number: ComplexNumber) -> Value {
		let object = heap.allocate(type: .complex, fieldCount: ComplexLayout.fieldCount, payloadKind: .complex)
		heap.setField(object, ComplexLayout.real, .num(number.re))
		heap.setField(object, ComplexLayout.imaginary, .num(number.im))
		return .object(object)
	}

	/// A number of any kind as a complex number: a `Complex` as it is, a
	/// real number as one marked real (``ComplexNumber/isReal``), with an
	/// imaginary part of zero.
	///
	/// - Parameter value: A value ``numifyAny(_:)`` returned.
	public mutating func complexNumber(ofNumber value: Value) -> ComplexNumber {
		if heap.isComplex(value) {
			return heap.complexParts(of: value)
		}
		return ComplexNumber(real: double(ofNumber: value))
	}

	// One part of a complex literal as a `Num`: digits with an optional
	// point and exponent, `Inf`, `∞` or `NaN`, each with an optional sign.
	static func literalPart(_ text: Substring) -> Double? {
		var body = text
		var negative = false
		if let sign = body.first, sign == "-" || sign == "+" || sign == "\u{2212}" {
			negative = sign != "+"
			body = body.dropFirst()
		}
		let magnitude: Double
		switch body {
		case "Inf", "\u{221E}":
			magnitude = Double.infinity
		case "NaN":
			magnitude = Double.nan
		default:
			// Only what a literal of the language writes: the conversion
			// of the standard library takes other spellings too.
			guard let first = body.first, first.isASCII, first.isNumber || first == ".",
				body.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == "e" || $0 == "E" || $0 == "+" || $0 == "-") }),
				let number = Double(body)
			else {
				return nil
			}
			magnitude = number
		}
		return negative ? -magnitude : magnitude
	}

	/// The complex number the text of a literal gives: `1+2i`, `-1.5-2e3i`,
	/// `2i`, and `0+Inf\i` with the backslash that keeps a word from the
	/// `i`. Underscores between digits are left out.
	///
	/// - Returns: `nil` for a text that is no complex literal, a real
	///   number included.
	public static func complexLiteral(_ text: String) -> ComplexNumber? {
		var body = Substring(text.filter { $0 != "_" })
		guard body.last == "i" else {
			return nil
		}
		body = body.dropLast()
		if body.last == "\\" {
			body = body.dropLast()
		}
		// The sign between the parts: the last one that neither starts
		// the text nor belongs to an exponent.
		var split: Substring.Index? = nil
		var index = body.endIndex
		while index > body.startIndex {
			index = body.index(before: index)
			let character = body[index]
			guard character == "+" || character == "-" || character == "\u{2212}", index > body.startIndex else {
				continue
			}
			let before = body[body.index(before: index)]
			if before != "e" && before != "E" {
				split = index
				break
			}
		}
		guard let split else {
			// An imaginary number alone.
			guard let imaginary = literalPart(body) else {
				return nil
			}
			return ComplexNumber(re: 0, im: imaginary)
		}
		guard let real = literalPart(body[..<split]), let imaginary = literalPart(body[split...]) else {
			return nil
		}
		return ComplexNumber(re: real, im: imaginary)
	}

	/// How far from zero the imaginary part of a complex number may be
	/// for the number to pass for a real one: what `$*TOLERANCE` holds
	/// where the running code can see it, else 1e-15.
	public mutating func imaginaryTolerance() -> Double {
		let standard = 1e-15
		guard let name = symbols.lookup("$*TOLERANCE"), let found = dynamicVariableSeenByNative(named: name) else {
			return standard
		}
		let value = heap.decont(found)
		if value.isNum {
			return value.numValue
		}
		if value.isInt {
			return Double(value.intValue)
		}
		if heap.isRational(value) {
			return rationalToNum(value)
		}
		return standard
	}

	/// The real number a complex number stands for where a real one is
	/// needed: its real part, as long as the imaginary part is closer to
	/// zero than ``imaginaryTolerance()``.
	///
	/// - Throws: ``Raise`` of class `X::Numeric::Real` otherwise. It is a
	///   plain throw; a caller whose result may be a `Failure` passes it
	///   through ``asFailure(_:)``.
	public mutating func realPart(of number: ComplexNumber) throws(Raise) -> Double {
		if number.isReal || number.im == 0 || abs(number.im) < imaginaryTolerance() {
			return number.re
		}
		let shown = ComplexArithmetic.describe(number)
		throw raise(
			.numericReal,
			"Cannot convert \(shown) to Real: imaginary part not zero",
			fields: [
				FaultField("target", .type("Real")),
				FaultField("reason", .string("imaginary part not zero")),
				FaultField("source", .number(shown)),
			]
		)
	}

	/// ``realPart(of:)`` for an object.
	///
	/// - Parameter value: A value for which ``Heap/isComplex(_:)`` is
	///   true.
	public mutating func realPart(ofComplex value: Value) throws(Raise) -> Double {
		try realPart(of: heap.complexParts(of: value))
	}
}

/// What the operators with instructions do with complex operands. The
/// operands arrive as plain data, after numeric coercion.
enum ComplexArithmetic {
	// `+`, `-` and `*`. The remainder has no meaning for complex numbers:
	// the caller computes it with the real numbers the operands stand
	// for.
	@inline(never)
	static func arithmetic(
		_ operation: CoreOperators.Arithmetic,
		_ runtime: inout Runtime,
		_ left: ComplexNumber,
		_ right: ComplexNumber
	) -> Value {
		switch operation {
		case .add:
			return runtime.makeComplex(left + right)
		case .sub:
			return runtime.makeComplex(left - right)
		case .mul:
			return runtime.makeComplex(left * right)
		case .mod:
			preconditionFailure("the remainder of complex numbers reached the complex arithmetic")
		}
	}

	// One part of a complex number in a plain form, for the text of a
	// failure: the text forms of numbers belong to the library.
	static func describe(part: Double) -> String {
		if part.isNaN {
			return "NaN"
		}
		if part.isInfinite {
			return part < 0 ? "-Inf" : "Inf"
		}
		return CoreOperators.describe(part)
	}

	// A complex number as a literal writes it: `1+2i`, `1-2i`, and a
	// backslash in front of the `i` where a letter would run into it.
	static func describe(_ number: ComplexNumber) -> String {
		let imaginary = describe(part: abs(number.im))
		let sign = number.im < 0 || (number.im == 0 && number.im.sign == .minus) ? "-" : "+"
		let separator = number.im.isFinite ? "" : "\\"
		return describe(part: number.re) + sign + imaginary + separator + "i"
	}
}
