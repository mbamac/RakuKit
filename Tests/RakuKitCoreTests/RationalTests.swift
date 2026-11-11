// Tests of the rational numbers of the runtime: the object that holds a
// numerator and a denominator, the one place every result of arithmetic comes
// from (it reduces the fraction, moves the sign to the numerator and falls
// back to a floating-point number when the denominator outgrows 64 bits),
// the constructor that does not fall back, and the conversions.
//
// Expected values are worked out by hand from the rules; the decimal texts
// of the powers are part of the test.

import RakuKitCore
import Testing

/// What a value turned out to be, with numbers as decimal text.
private enum Shape: Equatable, CustomStringConvertible {
	case rat(String, String)
	case fatRat(String, String)
	case num(Double)
	case other

	var description: String {
		switch self {
		case .rat(let numerator, let denominator): return "Rat \(numerator)/\(denominator)"
		case .fatRat(let numerator, let denominator): return "FatRat \(numerator)/\(denominator)"
		case .num(let value): return "Num \(value)"
		case .other: return "something else"
		}
	}
}

private func shape(_ runtime: borrowing Runtime, _ value: Value) -> Shape {
	if value.isNum {
		return .num(value.numValue)
	}
	if runtime.heap.isRational(value) {
		let numerator = runtime.heap.intDecimalString(runtime.heap.numerator(of: value))
		let denominator = runtime.heap.intDecimalString(runtime.heap.denominator(of: value))
		return runtime.heap.isFatRational(value) ? .fatRat(numerator, denominator) : .rat(numerator, denominator)
	}
	return .other
}

private func integer(_ runtime: inout Runtime, _ text: String) -> Value {
	guard let value = runtime.makeInt(decimal: text) else {
		preconditionFailure("not a decimal number: \(text)")
	}
	_ = runtime.heap.addPermanentRoot(value)
	return value
}

/// A fraction handed to the constructor, and what comes out.
struct FractionCase: Sendable, CustomTestStringConvertible {
	let numerator: String
	let denominator: String
	let fat: Bool
	/// The expected result of the arithmetic form.
	fileprivate let arithmetic: ExpectedShape
	/// The expected result of the constructor.
	fileprivate let written: ExpectedShape

	var testDescription: String { "\(numerator) / \(denominator)\(fat ? " (fat)" : "")" }
}

/// An expected result, with a number as the exact double.
fileprivate enum ExpectedShape: Sendable {
	case rat(String, String)
	case fatRat(String, String)
	case num(Double)

	fileprivate var shape: Shape {
		switch self {
		case .rat(let numerator, let denominator): return .rat(numerator, denominator)
		case .fatRat(let numerator, let denominator): return .fatRat(numerator, denominator)
		case .num(let value): return .num(value)
		}
	}
}

private let twoTo64 = "18446744073709551616"
private let twoTo70 = "1180591620717411303424"
private let threeTo41 = "36472996377170786403"

// Every fraction with its arithmetic result and its written form. The two
// differ only where the reduced denominator reaches 2^64.
private let fractionCases: [FractionCase] = [
	FractionCase(numerator: "2", denominator: "4", fat: false, arithmetic: .rat("1", "2"), written: .rat("1", "2")),
	FractionCase(numerator: "2", denominator: "-4", fat: false, arithmetic: .rat("-1", "2"), written: .rat("-1", "2")),
	FractionCase(numerator: "-1", denominator: "-2", fat: false, arithmetic: .rat("1", "2"), written: .rat("1", "2")),
	FractionCase(numerator: "-1", denominator: "2", fat: false, arithmetic: .rat("-1", "2"), written: .rat("-1", "2")),
	FractionCase(numerator: "6", denominator: "3", fat: false, arithmetic: .rat("2", "1"), written: .rat("2", "1")),
	FractionCase(numerator: "0", denominator: "7", fat: false, arithmetic: .rat("0", "1"), written: .rat("0", "1")),
	FractionCase(numerator: "0", denominator: "-7", fat: false, arithmetic: .rat("0", "1"), written: .rat("0", "1")),
	FractionCase(numerator: "7", denominator: "1", fat: false, arithmetic: .rat("7", "1"), written: .rat("7", "1")),
	// A zero denominator keeps the sign of the numerator and nothing else.
	FractionCase(numerator: "1", denominator: "0", fat: false, arithmetic: .rat("1", "0"), written: .rat("1", "0")),
	FractionCase(numerator: "6", denominator: "0", fat: false, arithmetic: .rat("1", "0"), written: .rat("1", "0")),
	FractionCase(numerator: "-5", denominator: "0", fat: false, arithmetic: .rat("-1", "0"), written: .rat("-1", "0")),
	FractionCase(numerator: "0", denominator: "0", fat: false, arithmetic: .rat("0", "0"), written: .rat("0", "0")),
	// Parts that are big integers are reduced too.
	FractionCase(numerator: "-" + threeTo41, denominator: threeTo41, fat: false, arithmetic: .rat("-1", "1"), written: .rat("-1", "1")),
	FractionCase(numerator: "3298534883328", denominator: "3298534883328", fat: false, arithmetic: .rat("1", "1"), written: .rat("1", "1")),
	FractionCase(numerator: twoTo70, denominator: "1180591620717411303425", fat: false, arithmetic: .num(1.0), written: .rat(twoTo70, "1180591620717411303425")),
	FractionCase(numerator: twoTo70, denominator: "590295810358705651712", fat: false, arithmetic: .rat("2", "1"), written: .rat("2", "1")),
	// The denominator below, at and above 2^64.
	FractionCase(numerator: "1", denominator: "18446744073709551615", fat: false, arithmetic: .rat("1", "18446744073709551615"), written: .rat("1", "18446744073709551615")),
	FractionCase(numerator: "1", denominator: twoTo64, fat: false, arithmetic: .num(0x1.0p-64), written: .rat("1", twoTo64)),
	FractionCase(numerator: "1", denominator: "18446744073709551617", fat: false, arithmetic: .num(0x1.0p-64), written: .rat("1", "18446744073709551617")),
	FractionCase(numerator: "1", denominator: twoTo70, fat: false, arithmetic: .num(0x1.0p-70), written: .rat("1", twoTo70)),
	FractionCase(numerator: "1", denominator: "-" + twoTo70, fat: false, arithmetic: .num(-0x1.0p-70), written: .rat("-1", twoTo70)),
	FractionCase(numerator: "3", denominator: "36893488147419103232", fat: false, arithmetic: .num(3 * 0x1.0p-65), written: .rat("3", "36893488147419103232")),
	// A FatRat never falls back to a Num.
	FractionCase(numerator: "1", denominator: twoTo64, fat: true, arithmetic: .fatRat("1", twoTo64), written: .fatRat("1", twoTo64)),
	FractionCase(numerator: "1", denominator: twoTo70, fat: true, arithmetic: .fatRat("1", twoTo70), written: .fatRat("1", twoTo70)),
	FractionCase(numerator: "2", denominator: "4", fat: true, arithmetic: .fatRat("1", "2"), written: .fatRat("1", "2")),
	FractionCase(numerator: "4", denominator: "2", fat: true, arithmetic: .fatRat("2", "1"), written: .fatRat("2", "1")),
]

struct RationalTests {
	@Test("the constructor reduces, moves the sign and keeps a Rat whatever the denominator", arguments: HeapMode.allCases, fractionCases)
	func constructor(_ mode: HeapMode, _ testCase: FractionCase) throws {
		var runtime = try makeVMRuntime(mode)
		let numerator = integer(&runtime, testCase.numerator)
		let denominator = integer(&runtime, testCase.denominator)
		let value = runtime.makeRational(numerator: numerator, denominator: denominator, fat: testCase.fat)
		let result = shape(runtime, value)
		#expect(result == testCase.written.shape, "\(testCase.testDescription): got \(result)")
	}

	@Test("the arithmetic form also falls back to a Num when the denominator outgrows 64 bits", arguments: HeapMode.allCases, fractionCases)
	func arithmeticResult(_ mode: HeapMode, _ testCase: FractionCase) throws {
		var runtime = try makeVMRuntime(mode)
		let numerator = integer(&runtime, testCase.numerator)
		let denominator = integer(&runtime, testCase.denominator)
		let value = runtime.makeRationalResult(numerator: numerator, denominator: denominator, fat: testCase.fat)
		let result = shape(runtime, value)
		#expect(result == testCase.arithmetic.shape, "\(testCase.testDescription): got \(result)")
	}

	@Test("parts computed in 128 bits give the same results", arguments: HeapMode.allCases)
	func wideParts(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let reduced = runtime.makeRationalResult(wideNumerator: 2, wideDenominator: -4, fat: false)
		_ = runtime.heap.addPermanentRoot(reduced)
		let falling = runtime.makeRationalResult(wideNumerator: 1, wideDenominator: Int128(1) << 64, fat: false)
		let bigParts = runtime.makeRationalResult(wideNumerator: Int128(1) << 100, wideDenominator: Int128(1) << 101, fat: false)
		_ = runtime.heap.addPermanentRoot(bigParts)
		let zero = runtime.makeRationalResult(wideNumerator: 0, wideDenominator: -5, fat: false)
		_ = runtime.heap.addPermanentRoot(zero)
		let infinite = runtime.makeRationalResult(wideNumerator: 5, wideDenominator: 0, fat: false)
		_ = runtime.heap.addPermanentRoot(infinite)
		let minimum = runtime.makeRationalResult(wideNumerator: Int128(Int64.min), wideDenominator: -1, fat: false)
		_ = runtime.heap.addPermanentRoot(minimum)
		let fat = runtime.makeRationalResult(wideNumerator: 1, wideDenominator: Int128(1) << 64, fat: true)
		_ = runtime.heap.addPermanentRoot(fat)
		let reducedShape = shape(runtime, reduced)
		let fallingShape = shape(runtime, falling)
		let bigPartsShape = shape(runtime, bigParts)
		let zeroShape = shape(runtime, zero)
		let infiniteShape = shape(runtime, infinite)
		let minimumShape = shape(runtime, minimum)
		let fatShape = shape(runtime, fat)
		#expect(reducedShape == .rat("-1", "2"))
		#expect(fallingShape == .num(0x1.0p-64))
		#expect(bigPartsShape == .rat("1", "2"))
		#expect(zeroShape == .rat("0", "1"))
		#expect(infiniteShape == .rat("1", "0"))
		#expect(minimumShape == .rat("9223372036854775808", "1"))
		#expect(fatShape == .fatRat("1", twoTo64))
	}

	@Test("a product of two fractions is reduced before the limit on the denominator is looked at", arguments: HeapMode.allCases)
	func reductionBeforeTheLimit(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		// (2^40 / 3) * (3 / 2^40) has the parts 3 * 2^40 over 3 * 2^40:
		// reduced first, the result is 1, and the limit does not matter.
		let first = runtime.makeRationalResult(wideNumerator: 3 * (Int128(1) << 40), wideDenominator: 3 * (Int128(1) << 40), fat: false)
		_ = runtime.heap.addPermanentRoot(first)
		// A denominator of 2^63 is below the limit, 2^64 is not.
		let below = runtime.makeRationalResult(wideNumerator: 1, wideDenominator: Int128(1) << 63, fat: false)
		_ = runtime.heap.addPermanentRoot(below)
		let at = runtime.makeRationalResult(wideNumerator: 1, wideDenominator: Int128(1) << 64, fat: false)
		let firstShape = shape(runtime, first)
		let belowShape = shape(runtime, below)
		let atShape = shape(runtime, at)
		#expect(firstShape == .rat("1", "1"))
		#expect(belowShape == .rat("1", "9223372036854775808"))
		#expect(atShape == .num(0x1.0p-64))
	}

	// MARK: Reading

	@Test("the parts of a rational, and of an integer as a rational over one", arguments: HeapMode.allCases)
	func parts(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let numerator = integer(&runtime, "-" + twoTo70)
		let value = runtime.makeRational(numerator: numerator, denominator: .int(6), fat: false)
		_ = runtime.heap.addPermanentRoot(value)
		let ofRational = runtime.rationalParts(of: value)
		let ofInteger = runtime.rationalParts(of: .int(5))
		let ofBool = runtime.rationalParts(of: .bool(true))
		let numeratorText = runtime.heap.intDecimalString(ofRational.numerator)
		let denominatorText = runtime.heap.intDecimalString(ofRational.denominator)
		// -2^70 / 6 = -2^69 / 3.
		#expect(numeratorText == "-590295810358705651712")
		#expect(denominatorText == "3")
		#expect(ofInteger.numerator == .int(5))
		#expect(ofInteger.denominator == .int(1))
		#expect(ofBool.numerator == .int(1))
		#expect(ofBool.denominator == .int(1))
	}

	@Test("a rational converts to the nearest Num, and a zero denominator to an infinity or a NaN", arguments: HeapMode.allCases)
	func conversionToNum(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let threeTo700 = integer(&runtime, bigPower(3, 700))
		let threeTo699 = integer(&runtime, bigPower(3, 699))
		let third = runtime.makeRational(numerator: .int(1), denominator: .int(3), fat: false)
		_ = runtime.heap.addPermanentRoot(third)
		let three = runtime.makeRational(numerator: threeTo700, denominator: threeTo699, fat: false)
		_ = runtime.heap.addPermanentRoot(three)
		let positive = runtime.makeRational(numerator: .int(1), denominator: .int(0), fat: false)
		_ = runtime.heap.addPermanentRoot(positive)
		let negative = runtime.makeRational(numerator: .int(-5), denominator: .int(0), fat: false)
		_ = runtime.heap.addPermanentRoot(negative)
		let zero = runtime.makeRational(numerator: .int(0), denominator: .int(0), fat: false)
		_ = runtime.heap.addPermanentRoot(zero)
		let bigDenominator = integer(&runtime, twoTo70)
		let tiny = runtime.makeRational(numerator: .int(1), denominator: bigDenominator, fat: false)
		_ = runtime.heap.addPermanentRoot(tiny)
		let thirdNum = runtime.rationalToNum(third)
		let threeNum = runtime.rationalToNum(three)
		let positiveNum = runtime.rationalToNum(positive)
		let negativeNum = runtime.rationalToNum(negative)
		let zeroNum = runtime.rationalToNum(zero)
		let tinyNum = runtime.rationalToNum(tiny)
		#expect(thirdNum == 1.0 / 3.0)
		#expect(threeNum == 3.0)
		#expect(positiveNum == Double.infinity)
		#expect(negativeNum == -Double.infinity)
		#expect(zeroNum.isNaN)
		#expect(tinyNum == 0x1.0p-70)
	}

	@Test("a number of any kind is read as a Num", arguments: HeapMode.allCases)
	func doubleOfNumber(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let half = runtime.makeRational(numerator: .int(1), denominator: .int(2), fat: false)
		_ = runtime.heap.addPermanentRoot(half)
		let big = integer(&runtime, twoTo64)
		let fromNum = runtime.double(ofNumber: .num(2.5))
		let fromInteger = runtime.double(ofNumber: .int(-7))
		let fromBig = runtime.double(ofNumber: big)
		let fromRational = runtime.double(ofNumber: half)
		#expect(fromNum == 2.5)
		#expect(fromInteger == -7.0)
		#expect(fromBig == 0x1.0p64)
		#expect(fromRational == 0.5)
	}

	// MARK: Kinds

	@Test("a Rat and a FatRat are objects of their own types and are not Ints", arguments: HeapMode.allCases)
	func kinds(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let rat = runtime.makeRational(numerator: .int(1), denominator: .int(3), fat: false)
		_ = runtime.heap.addPermanentRoot(rat)
		let fat = runtime.makeRational(numerator: .int(1), denominator: .int(3), fat: true)
		_ = runtime.heap.addPermanentRoot(fat)
		let ratIsRational = runtime.heap.isRational(rat)
		let ratIsFat = runtime.heap.isFatRational(rat)
		let fatIsRational = runtime.heap.isRational(fat)
		let fatIsFat = runtime.heap.isFatRational(fat)
		let ratIsInteger = runtime.heap.isInteger(rat)
		let integerIsRational = runtime.heap.isRational(.int(1))
		let ratType = runtime.typeName(of: rat)
		let fatType = runtime.typeName(of: fat)
		#expect(ratIsRational)
		#expect(!ratIsFat)
		#expect(fatIsRational)
		#expect(fatIsFat)
		#expect(!ratIsInteger)
		#expect(!integerIsRational)
		#expect(ratType == "Rat")
		#expect(fatType == "FatRat")
	}

	@Test("rationals survive a collection, in both heap modes, with their parts", arguments: HeapMode.allCases)
	func collection(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let numerator = integer(&runtime, "-" + threeTo41)
		let denominator = integer(&runtime, "36472996377170786404")
		let value = runtime.makeRational(numerator: numerator, denominator: denominator, fat: false)
		_ = runtime.heap.addPermanentRoot(value)
		runtime.heap.collect()
		runtime.heap.collect()
		let result = shape(runtime, value)
		#expect(result == .rat("-36472996377170786403", "36472996377170786404"))
	}
}

/// The decimal text of `base` to the power `exponent`, by repeated
/// multiplication of decimal digits: a route to the number that shares
/// nothing with the arithmetic under test.
private func bigPower(_ base: Int, _ exponent: Int) -> String {
	var digits: [Int] = [1]
	var step = 0
	while step < exponent {
		var carry = 0
		var index = 0
		while index < digits.count {
			let product = digits[index] * base + carry
			digits[index] = product % 10
			carry = product / 10
			index += 1
		}
		while carry > 0 {
			digits.append(carry % 10)
			carry /= 10
		}
		step += 1
	}
	return String(digits.reversed().map { Character(String($0)) })
}
