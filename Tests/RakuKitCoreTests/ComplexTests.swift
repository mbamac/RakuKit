// Tests of complex numbers in the runtime: the object with its two parts,
// what survives a collection, the instructions for `+ - * %`, negation and
// the comparisons, the step from a complex number to a real one, and the
// place of the type in the built-in roles. The rest of the arithmetic
// belongs to the built-ins and is tested through programs.
//
// Expected values come from running the language; the results of the
// arithmetic are exact in binary, so they are compared without a tolerance.

import RakuKitCore
import Testing

private let complexTolerance = 1e-15

private func rootedComplex(_ runtime: inout Runtime, _ re: Double, _ im: Double) -> Value {
	let value = runtime.makeComplex(ComplexNumber(re: re, im: im))
	_ = runtime.heap.addPermanentRoot(value)
	return value
}

/// The parts of the value a run returned; nil when it did not return a
/// complex number.
private func parts(_ outcome: RunOutcome, _ runtime: borrowing Runtime) -> ComplexNumber? {
	guard let value = outcome.returned, runtime.heap.isComplex(value) else {
		return nil
	}
	return runtime.heap.complexParts(of: value)
}

struct ComplexPair: Sendable, CustomTestStringConvertible {
	let leftRe: Double
	let leftIm: Double
	let rightRe: Double
	let rightIm: Double
	let sum: [Double]
	let difference: [Double]
	let product: [Double]

	var testDescription: String { "(\(leftRe), \(leftIm)) and (\(rightRe), \(rightIm))" }
}

private let complexPairCases: [ComplexPair] = [
	ComplexPair(leftRe: 1, leftIm: 2, rightRe: 3, rightIm: 4, sum: [4, 6], difference: [-2, -2], product: [-5, 10]),
	ComplexPair(leftRe: 0, leftIm: 1, rightRe: 0, rightIm: 1, sum: [0, 2], difference: [0, 0], product: [-1, 0]),
	ComplexPair(leftRe: -1.5, leftIm: 0.25, rightRe: 2, rightIm: -8, sum: [0.5, -7.75], difference: [-3.5, 8.25], product: [-1, 12.5]),
	ComplexPair(leftRe: 5, leftIm: 0, rightRe: 0, rightIm: -3, sum: [5, -3], difference: [5, 3], product: [0, -15]),
]

@Suite("Complex numbers in the runtime")
struct ComplexTests {
	// MARK: The object

	@Test("an object made from two parts is a Complex and gives them back", arguments: HeapMode.allCases)
	func makeAndRead(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let value = rootedComplex(&runtime, 1.5, -2.5)
		let isComplex = runtime.heap.isComplex(value)
		let number = runtime.heap.complexParts(of: value)
		let type = runtime.heap.typeID(of: value)
		let name = runtime.typeName(of: value)
		let defined = runtime.heap.isDefined(value)
		#expect(isComplex)
		#expect(number == ComplexNumber(re: 1.5, im: -2.5))
		#expect(type == .complex)
		#expect(name == "Complex")
		#expect(defined)
	}

	@Test("the parts keep the sign of zero, infinities and NaN", arguments: HeapMode.allCases)
	func specialParts(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let zero = rootedComplex(&runtime, -0.0, 0.0)
		let special = rootedComplex(&runtime, Double.infinity, Double.nan)
		let zeroParts = runtime.heap.complexParts(of: zero)
		let specialParts = runtime.heap.complexParts(of: special)
		#expect(zeroParts.re.sign == .minus)
		#expect(zeroParts.im.sign == .plus)
		#expect(specialParts.re == Double.infinity)
		#expect(specialParts.im.isNaN)
	}

	@Test("no other value passes for a complex number", arguments: HeapMode.allCases)
	func otherValues(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let text = rootedString(&runtime, "1+2i")
		let rational = runtime.makeRationalResult(wideNumerator: 1, wideDenominator: 2, fat: false)
		_ = runtime.heap.addPermanentRoot(rational)
		let big = rootedInt(&runtime, "1180591620717411303424")
		let held = try makeContainer(&runtime, holding: rootedComplex(&runtime, 1, 1))
		let typeObject = Value.object(runtime.types.typeObject(of: .complex))
		let others: [Value] = [.int(1), .num(1.5), .bool(true), text, rational, big, held, typeObject]
		var found: [Bool] = []
		for value in others {
			let answer = runtime.heap.isComplex(value)
			found.append(answer)
		}
		#expect(found == Array(repeating: false, count: others.count))
	}

	@Test("a Complex is Numeric and neither Real nor Rational")
	func roles() throws {
		let runtime = try makeVMRuntime(.plain)
		let foundNumeric = runtime.findType(named: "Numeric")
		let foundReal = runtime.findType(named: "Real")
		let foundRational = runtime.findType(named: "Rational")
		let numeric = try #require(foundNumeric)
		let real = try #require(foundReal)
		let rational = try #require(foundRational)
		let cool = runtime.types.isSubtype(.complex, of: .cool)
		let isNumeric = runtime.typeConforms(.complex, to: numeric)
		let isReal = runtime.typeConforms(.complex, to: real)
		let isRational = runtime.typeConforms(.complex, to: rational)
		#expect(cool)
		#expect(isNumeric)
		#expect(!isReal)
		#expect(!isRational)
	}

	@Test("a Rat and a FatRat are Rational, Real and Numeric; an Int and a Num are not Rational")
	func rationalRole() throws {
		let runtime = try makeVMRuntime(.plain)
		let foundNumeric = runtime.findType(named: "Numeric")
		let foundReal = runtime.findType(named: "Real")
		let foundRational = runtime.findType(named: "Rational")
		let numeric = try #require(foundNumeric)
		let real = try #require(foundReal)
		let rational = try #require(foundRational)
		var found: [[Bool]] = []
		for type in [TypeID.rat, .fatRat, .int, .num] {
			let asRational = runtime.typeConforms(type, to: rational)
			let asReal = runtime.typeConforms(type, to: real)
			let asNumeric = runtime.typeConforms(type, to: numeric)
			found.append([asRational, asReal, asNumeric])
		}
		#expect(found == [[true, true, true], [true, true, true], [false, true, true], [false, true, true]])
	}

	// MARK: Collection

	@Test("a rooted Complex survives a collection with its parts, an unrooted one does not")
	func collection() throws {
		var runtime = try makeVMRuntime(.exact)
		let kept = rootedComplex(&runtime, 3, -4)
		let dropped = runtime.makeComplex(ComplexNumber(re: 9, im: 9))
		let droppedRef = dropped.ref
		runtime.heap.collect()
		runtime.heap.collect()
		let keptAlive = runtime.heap.isLiveObject(kept.ref)
		let droppedAlive = runtime.heap.isLiveObject(droppedRef)
		let number = runtime.heap.complexParts(of: kept)
		#expect(keptAlive)
		#expect(!droppedAlive)
		#expect(number == ComplexNumber(re: 3, im: -4))
	}

	// MARK: Instructions

	@Test("the instructions add, subtract and multiply", arguments: HeapMode.allCases, complexPairCases)
	func arithmetic(_ mode: HeapMode, _ testCase: ComplexPair) throws {
		var runtime = try makeVMRuntime(mode)
		let left = rootedComplex(&runtime, testCase.leftRe, testCase.leftIm)
		let right = rootedComplex(&runtime, testCase.rightRe, testCase.rightIm)
		let expectations: [(Opcode, [Double])] = [
			(.add, testCase.sum), (.sub, testCase.difference), (.mul, testCase.product),
		]
		for (opcode, expected) in expectations {
			let code = try assembleBinary(&runtime, opcode)
			let outcome = runCodeKeepingResult(&runtime, code, [left, right])
			let number = parts(outcome, runtime)
			#expect(number == ComplexNumber(re: expected[0], im: expected[1]), "\(opcode) of \(testCase.testDescription)")
		}
	}

	@Test("a real operand of any kind counts as a complex number without an imaginary part", arguments: HeapMode.allCases)
	func mixedOperands(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let z = rootedComplex(&runtime, 1, 2)
		let half = runtime.makeRationalResult(wideNumerator: 1, wideDenominator: 2, fat: false)
		_ = runtime.heap.addPermanentRoot(half)
		let big = rootedInt(&runtime, "1180591620717411303424")
		let others: [(Value, Double)] = [(.int(3), 3), (.num(0.5), 0.5), (half, 0.5), (big, 0x1.0p70), (.bool(true), 1)]
		let add = try assembleBinary(&runtime, .add)
		let subtract = try assembleBinary(&runtime, .sub)
		let multiply = try assembleBinary(&runtime, .mul)
		for (value, real) in others {
			let sumRight = parts(runCodeKeepingResult(&runtime, add, [z, value]), runtime)
			let sumLeft = parts(runCodeKeepingResult(&runtime, add, [value, z]), runtime)
			let difference = parts(runCodeKeepingResult(&runtime, subtract, [value, z]), runtime)
			let product = parts(runCodeKeepingResult(&runtime, multiply, [z, value]), runtime)
			#expect(sumRight == ComplexNumber(re: 1 + real, im: 2), "\(real)")
			#expect(sumLeft == ComplexNumber(re: 1 + real, im: 2), "\(real)")
			#expect(difference == ComplexNumber(re: real - 1, im: -2), "\(real)")
			#expect(product == ComplexNumber(re: real, im: 2 * real), "\(real)")
		}
	}

	@Test("negation changes the sign of both parts", arguments: HeapMode.allCases)
	func negation(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let z = rootedComplex(&runtime, 1, -2)
		let code = try assembleUnary(&runtime, .neg)
		let number = parts(runCodeKeepingResult(&runtime, code, [z]), runtime)
		#expect(number == ComplexNumber(re: -1, im: 2))
	}

	@Test("negation leaves a zero real part positive and always negates the imaginary part")
	func negationOfZeroParts() throws {
		var runtime = try makeVMRuntime(.plain)
		let unit = rootedComplex(&runtime, 0, 1)
		let real = rootedComplex(&runtime, 1, 0)
		let code = try assembleUnary(&runtime, .neg)
		let ofUnit = parts(runCodeKeepingResult(&runtime, code, [unit]), runtime)
		let ofReal = parts(runCodeKeepingResult(&runtime, code, [real]), runtime)
		#expect(ofUnit?.re.sign == .plus)
		#expect(ofUnit?.im == -1)
		#expect(ofReal?.im.sign == .minus)
	}

	@Test("== and != compare both parts", arguments: HeapMode.allCases)
	func equality(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let z = rootedComplex(&runtime, 1, 2)
		let same = rootedComplex(&runtime, 1, 2)
		let other = rootedComplex(&runtime, 1, 3)
		let onReal = rootedComplex(&runtime, 7, 0)
		let notANumber = rootedComplex(&runtime, Double.nan, 0)
		let equal = try assembleBinary(&runtime, .numEq)
		let unequal = try assembleBinary(&runtime, .numNe)
		let pairs: [(Value, Value, Bool)] = [
			(z, same, true), (z, other, false), (onReal, .int(7), true), (.num(7), onReal, true),
			(z, .int(1), false), (notANumber, notANumber, false),
		]
		for (index, pair) in pairs.enumerated() {
			let first = runCode(&runtime, equal, [pair.0, pair.1])
			let second = runCode(&runtime, unequal, [pair.0, pair.1])
			#expect(first.returned == .bool(pair.2), "pair \(index)")
			#expect(second.returned == .bool(!pair.2), "pair \(index)")
		}
	}

	@Test("an order comparison takes a number with a negligible imaginary part for its real part", arguments: HeapMode.allCases)
	func orderOfNegligible(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let almost = rootedComplex(&runtime, 43, complexTolerance / 10)
		let less = try assembleBinary(&runtime, .numLt)
		let greater = try assembleBinary(&runtime, .numGt)
		let lessOrEqual = try assembleBinary(&runtime, .numLe)
		let first = runCode(&runtime, less, [.int(42), almost])
		let second = runCode(&runtime, greater, [almost, .int(42)])
		let third = runCode(&runtime, lessOrEqual, [almost, .int(43)])
		#expect(first.returned == .bool(true))
		#expect(second.returned == .bool(true))
		#expect(third.returned == .bool(true))
	}

	@Test("an order comparison of a number with an imaginary part throws X::Numeric::Real", arguments: HeapMode.allCases)
	func orderOfComplex(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let larger = rootedComplex(&runtime, 2, 3)
		let smaller = rootedComplex(&runtime, 2, 2)
		// The bound itself is not negligible.
		let atTheBound = rootedComplex(&runtime, 43, complexTolerance)
		for opcode in [Opcode.numLt, .numLe, .numGt, .numGe] {
			let code = try assembleBinary(&runtime, opcode)
			let outcome = runCode(&runtime, code, [larger, smaller])
			#expect(outcome.failure?.typeName == "X::Numeric::Real", "\(opcode)")
		}
		let less = try assembleBinary(&runtime, .numLt)
		let bound = runCode(&runtime, less, [.int(42), atTheBound])
		#expect(bound.failure?.typeName == "X::Numeric::Real")
	}

	@Test("the remainder is computed with the real numbers the operands stand for", arguments: HeapMode.allCases)
	func remainder(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seven = rootedComplex(&runtime, 7, 0)
		let complex = rootedComplex(&runtime, 1, 2)
		let code = try assembleBinary(&runtime, .mod)
		let fine = runCode(&runtime, code, [seven, .int(4)])
		let refused = runCode(&runtime, code, [complex, .int(2)])
		let number = fine.returned
		let isNum = number?.isNum ?? false
		#expect(isNum)
		#expect(number?.numValue == 3)
		#expect(refused.failure?.typeName == "X::Numeric::Real")
	}

	// MARK: The entries for built-ins

	@Test("numifyAny leaves a complex number, numify gives the real number it stands for", arguments: HeapMode.allCases)
	func numify(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let z = rootedComplex(&runtime, 1, 2)
		let real = rootedComplex(&runtime, 5, 0)
		let kept = try runtime.numifyAny(z)
		let same = kept == z
		let plain = try runtime.numifyAny(.int(3))
		let asReal = try runtime.numify(real)
		let isNum = asReal.isNum
		#expect(same)
		#expect(plain == .int(3))
		#expect(isNum)
		#expect(asReal.numValue == 5)
		do throws(Raise) {
			_ = try runtime.numify(z)
			Issue.record("a number with an imaginary part has no real value")
		} catch {
			let fault = runtime.takeFault()
			#expect(fault?.typeName == "X::Numeric::Real")
		}
	}

	@Test("a number of any kind reads as a complex one")
	func complexNumberOfNumber() throws {
		var runtime = try makeVMRuntime(.plain)
		let z = rootedComplex(&runtime, 1, 2)
		let ofComplex = runtime.complexNumber(ofNumber: z)
		let ofInt = runtime.complexNumber(ofNumber: .int(4))
		let ofNum = runtime.complexNumber(ofNumber: .num(0.5))
		#expect(ofComplex == ComplexNumber(re: 1, im: 2))
		#expect(ofInt == ComplexNumber(re: 4, im: 0))
		#expect(ofNum == ComplexNumber(re: 0.5, im: 0))
	}

	@Test("the real part of a complex number is taken up to the tolerance")
	func realPart() throws {
		var runtime = try makeVMRuntime(.plain)
		let negligible = rootedComplex(&runtime, 2.5, -complexTolerance / 100)
		let value = try runtime.realPart(ofComplex: negligible)
		#expect(value == 2.5)
		let complex = rootedComplex(&runtime, 2.5, 1)
		do throws(Raise) {
			_ = try runtime.realPart(ofComplex: complex)
			Issue.record("a number with an imaginary part has no real part to give")
		} catch {
			let fault = runtime.takeFault()
			#expect(fault?.typeName == "X::Numeric::Real")
		}
	}

	@Test("two operands of which one is complex come as two complex numbers", arguments: HeapMode.allCases)
	func anyNumericOperands(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let z = rootedComplex(&runtime, 1, 2)
		let found = try runtime.anyNumericOperands(.int(3), z)
		var left = ComplexNumber(re: 0, im: 0)
		var right = ComplexNumber(re: 0, im: 0)
		var isComplex = false
		if case .complex(let first, let second) = found {
			isComplex = true
			left = first
			right = second
		}
		let reals = try runtime.anyNumericOperands(.int(3), .int(4))
		var isReal = false
		if case .real(.ints(3, 4)) = reals {
			isReal = true
		}
		#expect(isComplex)
		#expect(left == ComplexNumber(re: 3, im: 0))
		#expect(right == ComplexNumber(re: 1, im: 2))
		#expect(isReal)
	}

	// MARK: Constants and snapshots

	@Test("a complex constant of a code object is the same object at every run", arguments: HeapMode.allCases)
	func constant(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "unit")
		let result = builder.newRegister()
		builder.emit(.loadConst, result, builder.constant(complex: ComplexNumber(re: 0, im: 2)))
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		runtime.heap.collect()
		let first = runCode(&runtime, code)
		let second = runCode(&runtime, code)
		let number = parts(first, runtime)
		#expect(number == ComplexNumber(re: 0, im: 2))
		#expect(first == second)
	}

	@Test("a snapshot carries a complex constant, also through its bytes", arguments: HeapMode.allCases)
	func snapshot(_ mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		var builder = CodeBuilder(name: "unit")
		let result = builder.newRegister()
		builder.emit(.loadConst, result, builder.constant(complex: ComplexNumber(re: -1.5, im: 2)))
		builder.emit(.ret, result)
		let code = try assembleCode(&source, builder)
		let snapshot = try source.captureSnapshot(baseline: baseline)
		let encoded = source.encodeSnapshot(snapshot)
		let bytes = try #require(encoded)

		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		try copy.adopt(snapshot, baseline: copyBaseline)
		copy.heap.collect()
		let copied = parts(runCode(&copy, code), copy)
		#expect(copied == ComplexNumber(re: -1.5, im: 2))

		var decoded = try makeVMRuntime(mode)
		let decodedBaseline = decoded.captureBaseline()
		let fromBytes = decodeBytes(bytes, by: decoded, baseline: decodedBaseline)
		let restored = try #require(fromBytes)
		try decoded.adopt(restored, baseline: decodedBaseline)
		decoded.heap.collect()
		let read = parts(runCode(&decoded, code), decoded)
		#expect(read == ComplexNumber(re: -1.5, im: 2))
	}
}
