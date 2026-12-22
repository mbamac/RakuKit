// Tests of the two forms of an `Int` in the runtime and of the one place that
// chooses between them: whatever fits in 64 bits is an immediate value,
// everything else is a heap object, so that two equal integers always have
// the same form. Also big integers and the collector: live numbers survive
// a collection, in the mode that collects before every allocation too, and
// the limit on the length of a number stops a runaway result with an error.
//
// Expected values are written out by hand or computed by an independent
// route (Python-free: the decimal text of factorials and Fibonacci numbers
// is part of the test).

import RakuKitCore
import Testing

/// What an operation that can fail came to.
private enum Attempt {
	case value(Value)
	case fault(InternalFault)
}

private func attempt(_ runtime: inout Runtime, _ body: (inout Runtime) throws(Raise) -> Value) -> Attempt {
	do throws(Raise) {
		let value = try body(&runtime)
		return .value(value)
	} catch {
		let fault = runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
		return .fault(fault)
	}
}

/// An `Int` from decimal text, rooted for the rest of the test.
private func integer(_ runtime: inout Runtime, _ text: String) -> Value {
	guard let value = runtime.makeInt(decimal: text) else {
		preconditionFailure("not a decimal number: \(text)")
	}
	_ = runtime.heap.addPermanentRoot(value)
	return value
}

/// Roots a value for the rest of the test and returns it.
private func kept(_ runtime: inout Runtime, _ value: Value) -> Value {
	_ = runtime.heap.addPermanentRoot(value)
	return value
}

private struct MissingValue: Error {}

/// A value that an operation was expected to produce; records an issue and
/// stops the test when it failed instead. A plain function and not
/// `#require`, because the runtime cannot be captured by the closure of the
/// macro.
private func produced(_ value: Value?, sourceLocation: SourceLocation = #_sourceLocation) throws -> Value {
	guard let value else {
		Issue.record("the operation did not give a value", sourceLocation: sourceLocation)
		throw MissingValue()
	}
	return value
}

/// The decimal text of an `Int` of either form.
private func render(_ runtime: borrowing Runtime, _ value: Value) -> String {
	runtime.heap.intDecimalString(value)
}

/// The decimal text of an `Int` that may be missing.
private func renderIfPresent(_ runtime: borrowing Runtime, _ value: Value?) -> String? {
	guard let value else {
		return nil
	}
	return runtime.heap.intDecimalString(value)
}

struct IntCanonicalFormTests {
	// MARK: The one place

	@Test("a result that does not fit in 64 bits is a heap object and one that does is a plain value", arguments: HeapMode.allCases)
	func boundaries(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let max = Value.int(Int64.max)
		let min = Value.int(Int64.min)

		let upFresh = runtime.intAdd(max, .int(1))
		let up = kept(&runtime, upFresh)
		let upIsBig = runtime.heap.isBigInt(up)
		let upText = render(runtime, up)
		let down = runtime.intSubtract(up, .int(1))
		#expect(upIsBig)
		#expect(upText == "9223372036854775808")
		#expect(down == max)

		let lowFresh = runtime.intSubtract(min, .int(1))
		let low = kept(&runtime, lowFresh)
		let lowIsBig = runtime.heap.isBigInt(low)
		let lowText = render(runtime, low)
		let lowBack = runtime.intAdd(low, .int(1))
		#expect(lowIsBig)
		#expect(lowText == "-9223372036854775809")
		#expect(lowBack == min)

		let negatedMinimumFresh = runtime.intNegate(min)
		let negatedMinimum = kept(&runtime, negatedMinimumFresh)
		let negatedIsBig = runtime.heap.isBigInt(negatedMinimum)
		let negatedText = render(runtime, negatedMinimum)
		let negatedBack = runtime.intNegate(negatedMinimum)
		#expect(negatedIsBig)
		#expect(negatedText == "9223372036854775808")
		#expect(negatedBack == min)

		let absoluteFresh = runtime.intAbsolute(min)
		let absolute = kept(&runtime, absoluteFresh)
		let absoluteIsBig = runtime.heap.isBigInt(absolute)
		let absoluteText = render(runtime, absolute)
		#expect(absoluteIsBig)
		#expect(absoluteText == "9223372036854775808")

		let quotientFresh = runtime.intFloorDivide(min, .int(-1))
		let quotient = kept(&runtime, quotientFresh)
		let quotientIsBig = runtime.heap.isBigInt(quotient)
		let quotientText = render(runtime, quotient)
		#expect(quotientIsBig)
		#expect(quotientText == "9223372036854775808")

		let zero = runtime.intSubtract(up, up)
		#expect(zero == .int(0))
	}

	@Test("2**64 - 2**64 + 5 is the plain value 5", arguments: HeapMode.allCases)
	func cancellingToASmallValue(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let twoTo64 = try produced(power(&runtime, 2, 64))
		let powerIsBig = runtime.heap.isBigInt(twoTo64)
		let difference = runtime.intSubtract(twoTo64, twoTo64)
		let five = runtime.intAdd(difference, .int(5))
		#expect(powerIsBig)
		#expect(difference == .int(0))
		#expect(five == .int(5))
	}

	@Test("the smallest 64-bit integer is a plain value however it is reached", arguments: HeapMode.allCases)
	func smallestIntegerIsImmediate(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let fromText = runtime.makeInt(decimal: "-9223372036854775808")
		let fromMagnitude = runtime.makeInt(magnitude: UInt128(1) << 63, negative: true)
		let fromWide = runtime.makeInt(-(Int128(1) << 63))
		let fromPower = try produced(power(&runtime, 2, 63))
		let negatedPower = runtime.intNegate(fromPower)
		let viaDigits = runtime.makeInt(digits: [8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], radix: 16, negative: true)
		#expect(fromText == .int(Int64.min))
		#expect(fromMagnitude == .int(Int64.min))
		#expect(fromWide == .int(Int64.min))
		#expect(negatedPower == .int(Int64.min))
		#expect(viaDigits == .int(Int64.min))
	}

	@Test("parsed text of every size has the canonical form", arguments: HeapMode.allCases)
	func parsedText(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let zeros = runtime.makeInt(decimal: "-0")
		let padded = runtime.makeInt(decimal: "0000000000000000000000000000000000000000012")
		let plus = runtime.makeInt(decimal: "+7")
		let largestSmall = runtime.makeInt(decimal: "9223372036854775807")
		let smallestBig = integer(&runtime, "9223372036854775808")
		let paddedBig = integer(&runtime, "000000000000000009223372036854775808")
		let bigIsBig = runtime.heap.isBigInt(smallestBig)
		let paddedIsBig = runtime.heap.isBigInt(paddedBig)
		let sameNumber = runtime.intCompare(smallestBig, paddedBig)
		let refused = runtime.makeInt(decimal: "12x")
		#expect(zeros == .int(0))
		#expect(padded == .int(12))
		#expect(plus == .int(7))
		#expect(largestSmall == .int(Int64.max))
		#expect(bigIsBig)
		#expect(paddedIsBig)
		#expect(sameNumber == 0)
		#expect(refused == nil)
	}

	@Test("two equal numbers reached by different routes have the same form and compare equal", arguments: HeapMode.allCases)
	func equalNumbersFromDifferentRoutes(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let viaSumFresh = runtime.intAdd(.int(Int64.max), .int(1))
		let viaSum = kept(&runtime, viaSumFresh)
		let viaProduct = try produced(multiply(&runtime, .int(1 << 32), .int(1 << 31)))
		let viaPower = try produced(power(&runtime, 2, 63))
		let viaText = integer(&runtime, "9223372036854775808")
		let viaShift = try produced(shiftLeft(&runtime, .int(1), 63))
		let all = [viaSum, viaProduct, viaPower, viaText, viaShift]
		for candidate in all {
			let isBig = runtime.heap.isBigInt(candidate)
			let text = render(runtime, candidate)
			let order = runtime.intCompare(candidate, viaSum)
			#expect(isBig)
			#expect(text == "9223372036854775808")
			#expect(order == 0)
		}
	}

	@Test("a big integer has exactly as many limbs as it needs", arguments: HeapMode.allCases)
	func limbsAreNormalized(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let twoTo64 = try produced(power(&runtime, 2, 64))
		let twoTo128 = try produced(multiply(&runtime, twoTo64, twoTo64))
		let twoTo192 = try produced(multiply(&runtime, twoTo128, twoTo64))
		let counts = [
			runtime.heap.bigIntView(twoTo64).count,
			runtime.heap.bigIntView(twoTo128).count,
			runtime.heap.bigIntView(twoTo192).count,
		]
		#expect(counts == [2, 3, 4])
		// Dividing back shrinks the number, and the one limb it ends with is
		// the top limb of a two-limb number.
		let backFresh = runtime.intFloorDivide(twoTo192, twoTo64)
		let back = kept(&runtime, backFresh)
		let backCount = runtime.heap.bigIntView(back).count
		#expect(backCount == 3)
		let oneBelowFresh = runtime.intSubtract(twoTo128, .int(1))
		let oneBelow = kept(&runtime, oneBelowFresh)
		let belowView = runtime.heap.bigIntView(oneBelow)
		#expect(belowView.count == 2)
		#expect(belowView.limbs[0] == UInt64.max)
		#expect(belowView.limbs[1] == UInt64.max)
	}

	// MARK: Operations on values

	@Test("bitwise operations and shifts of the specification on values of either form", arguments: HeapMode.allCases)
	func bitwiseOnValues(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let minusTwoTo70 = integer(&runtime, "-1180591620717411303424")
		let twoTo70 = integer(&runtime, "1180591620717411303424")
		let orResult = runtime.intBitwise(.or, minusTwoTo70, .int(1))
		let orText = render(runtime, orResult)
		let xorResult = runtime.intBitwise(.xor, minusTwoTo70, twoTo70)
		let xorText = render(runtime, xorResult)
		let notResult = runtime.intBitwiseNot(twoTo70)
		let notText = render(runtime, notResult)
		let smallAnd = runtime.intBitwise(.and, .int(-5), .int(3))
		let smallOr = runtime.intBitwise(.or, .int(-5), .int(3))
		let smallXor = runtime.intBitwise(.xor, .int(-5), .int(3))
		#expect(orText == "-1180591620717411303423")
		#expect(xorText == "-2361183241434822606848")
		#expect(notText == "-1180591620717411303425")
		#expect(smallAnd == .int(3))
		#expect(smallOr == .int(-5))
		#expect(smallXor == .int(-8))
		let lowered = integer(&runtime, "-1180591620717411303425")
		let shifted = try produced(shiftRight(&runtime, lowered, 3))
		let shiftedText = render(runtime, shifted)
		#expect(shiftedText == "-147573952589676412929")
		let tiny = shiftRight(&runtime, .int(5), 100)
		let huge = shiftRight(&runtime, .int(-1), 100)
		let left = try produced(shiftLeft(&runtime, .int(1), 100))
		let leftText = render(runtime, left)
		let negativeCount = shiftLeft(&runtime, .int(1), -1)
		#expect(tiny == .int(0))
		#expect(huge == .int(-1))
		#expect(leftText == "1267650600228229401496703205376")
		#expect(negativeCount == .int(0))
	}

	@Test("division and remainder of values of either form round down", arguments: HeapMode.allCases)
	func divisionOnValues(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let twoTo70 = integer(&runtime, "1180591620717411303424")
		let minusTwoTo70 = integer(&runtime, "-1180591620717411303424")
		let quotientFresh = runtime.intFloorDivide(twoTo70, .int(3))
		let quotient = kept(&runtime, quotientFresh)
		let remainder = runtime.intFloorRemainder(twoTo70, .int(3))
		let negativeQuotientFresh = runtime.intFloorDivide(minusTwoTo70, .int(3))
		let negativeQuotient = kept(&runtime, negativeQuotientFresh)
		let negativeRemainder = runtime.intFloorRemainder(minusTwoTo70, .int(3))
		let otherSign = runtime.intFloorRemainder(twoTo70, .int(-3))
		let minimum = runtime.intFloorRemainder(.int(Int64.min), .int(3))
		let quotientText = render(runtime, quotient)
		let negativeQuotientText = render(runtime, negativeQuotient)
		#expect(quotientText == "393530540239137101141")
		#expect(remainder == .int(1))
		#expect(negativeQuotientText == "-393530540239137101142")
		#expect(negativeRemainder == .int(2))
		#expect(otherSign == .int(-2))
		#expect(minimum == .int(1))
	}

	@Test("the greatest common divisor of values is never negative")
	func gcdOnValues() throws {
		var runtime = try makeVMRuntime(.plain)
		let twoTo70 = integer(&runtime, "1180591620717411303424")
		let twoTo35 = integer(&runtime, "34359738368")
		let divisor = runtime.intGCD(twoTo70, twoTo35)
		let negative = runtime.intGCD(.int(-4), .int(-6))
		let withZero = runtime.intGCD(.int(0), .int(-5))
		let divisorText = render(runtime, divisor)
		#expect(divisorText == "34359738368")
		#expect(negative == .int(2))
		#expect(withZero == .int(5))
	}

	// MARK: Conversions

	@Test("conversions between integers and numbers")
	func conversions() throws {
		var runtime = try makeVMRuntime(.plain)
		let twoTo63Fresh = runtime.intAdd(.int(Int64.max), .int(1))
		let twoTo63 = kept(&runtime, twoTo63Fresh)
		let twoTo1024 = try produced(power(&runtime, 2, 1024))
		let thirty = integer(&runtime, "1000000000000000019884624838656")
		let withTie = integer(&runtime, "9007199254740993")
		let numOfTwoTo63 = runtime.intToNum(twoTo63)
		let numOfTwoTo1024 = runtime.intToNum(twoTo1024)
		let numOfThirty = runtime.intToNum(thirty)
		let numOfTie = runtime.intToNum(withTie)
		let numOfMinimum = runtime.intToNum(.int(Int64.min))
		#expect(numOfTwoTo63 == 0x1.0p63)
		#expect(numOfTwoTo1024 == Double.infinity)
		#expect(numOfThirty == 1e30)
		#expect(numOfTie == 9007199254740992)
		#expect(numOfMinimum == -0x1.0p63)

		// Big results are cells: rooted before the next one is made.
		let fromThirty = runtime.intFromNum(1e30)
		if let fromThirty {
			_ = runtime.heap.addPermanentRoot(fromThirty)
		}
		let fromTwoTo63 = runtime.intFromNum(0x1.0p63)
		if let fromTwoTo63 {
			_ = runtime.heap.addPermanentRoot(fromTwoTo63)
		}
		let fromMinimum = runtime.intFromNum(-0x1.0p63)
		let fromNaN = runtime.intFromNum(Double.nan)
		let fromInfinity = runtime.intFromNum(Double.infinity)
		let fromHalf = runtime.intFromNum(-2.5)
		let thirtyText = renderIfPresent(runtime, fromThirty)
		let twoTo63Text = renderIfPresent(runtime, fromTwoTo63)
		#expect(thirtyText == "1000000000000000019884624838656")
		#expect(twoTo63Text == "9223372036854775808")
		#expect(fromMinimum == .int(Int64.min))
		#expect(fromNaN == nil)
		#expect(fromInfinity == nil)
		#expect(fromHalf == .int(-2))
	}

	@Test("a quotient of integers converts to the nearest number rounded once")
	func quotientToNum() throws {
		var runtime = try makeVMRuntime(.plain)
		let threeTo700 = try produced(power(&runtime, 3, 700))
		let threeTo699 = try produced(power(&runtime, 3, 699))
		let three = runtime.intRatioToNum(threeTo700, threeTo699)
		let third = runtime.intRatioToNum(.int(1), .int(3))
		let tooLarge = runtime.intRatioToNum(.int(Int64.max), .int(3))
		let infinite = runtime.intRatioToNum(.int(5), .int(0))
		let negativeInfinite = runtime.intRatioToNum(.int(-5), .int(0))
		let notANumber = runtime.intRatioToNum(.int(0), .int(0))
		#expect(three == 3.0)
		#expect(third == 1.0 / 3.0)
		#expect(tooLarge == 0x1.5555555555555p61)
		#expect(infinite == Double.infinity)
		#expect(negativeInfinite == -Double.infinity)
		#expect(notANumber.isNaN)
	}

	// MARK: The limit on the length of a number

	@Test("a result longer than the limit is an error, and one within it is not", arguments: HeapMode.allCases)
	func lengthLimit(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let twoTo128 = try produced(power(&runtime, 2, 128))
		runtime.maximumIntLimbs = 4
		let within = multiply(&runtime, twoTo128, .int(1 << 62))
		let withinText = renderIfPresent(runtime, within)
		let product = attempt(&runtime) { (inner: inout Runtime) throws(Raise) -> Value in
			try inner.intMultiply(twoTo128, twoTo128)
		}
		let power = attempt(&runtime) { (inner: inout Runtime) throws(Raise) -> Value in
			try inner.intPower(.int(2), .int(1000))
		}
		let shift = attempt(&runtime) { (inner: inout Runtime) throws(Raise) -> Value in
			try inner.intShiftLeft(.int(1), .int(1000))
		}
		#expect(withinText == "1569275433846670190958947355801916604025588861116008628224")
		for (name, outcome) in [("product", product), ("power", power), ("shift", shift)] {
			switch outcome {
			case .value:
				Issue.record("the \(name) of a number beyond the limit was computed")
			case .fault(let fault):
				#expect(fault.code == .numberTooLarge, "\(name)")
				#expect(fault.message == "Numeric overflow", "\(name)")
			}
		}
	}

	@Test("powers of zero, one and minus one do not depend on the size of the exponent")
	func hugeExponents() throws {
		var runtime = try makeVMRuntime(.plain)
		let huge = integer(&runtime, "1180591620717411303424")
		let hugeOdd = integer(&runtime, "1180591620717411303425")
		let zero = power(&runtime, 0, huge)
		let one = power(&runtime, 1, huge)
		let minusOne = power(&runtime, -1, hugeOdd)
		let plusOne = power(&runtime, -1, huge)
		#expect(zero == .int(0))
		#expect(one == .int(1))
		#expect(minusOne == .int(-1))
		#expect(plusOne == .int(1))
		let overflow = attempt(&runtime) { (inner: inout Runtime) throws(Raise) -> Value in
			try inner.intPower(.int(2), huge)
		}
		if case .fault(let fault) = overflow {
			#expect(fault.code == .numberTooLarge)
			#expect(fault.message == "Numeric overflow")
		} else {
			Issue.record("2 to the power of 2^70 was computed")
		}
	}

	@Test("a shift by a count beyond 64 bits is an error that names the width of the count")
	func shiftCountBeyondTheRange() throws {
		var runtime = try makeVMRuntime(.plain)
		let count = integer(&runtime, "1180591620717411303424")
		for leftward in [true, false] {
			let outcome = attempt(&runtime) { (inner: inout Runtime) throws(Raise) -> Value in
				if leftward {
					return try inner.intShiftLeft(.int(1), count)
				}
				return try inner.intShiftRight(.int(1), count)
			}
			guard case .fault(let fault) = outcome else {
				Issue.record("a shift by 2^70 was computed")
				continue
			}
			#expect(fault.code == .exception)
			#expect(fault.typeName == "X::AdHoc")
			#expect(fault.message == "Cannot unbox 71 bit wide bigint into native integer. Did you mix int and Int or literals?")
		}
	}

	// MARK: Collection

	@Test("big integers that are rooted survive collections, and one that is not is collected", arguments: HeapMode.allCases)
	func bigIntegersAndTheCollector(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let texts = [
			"18446744073709551616", "-515377520732011331036461129765621272702107522001",
			"100000000000000000000000000000000000000000000000000", "9223372036854775808",
		]
		var values: [Value] = []
		for text in texts {
			values.append(integer(&runtime, text))
		}
		let loose = try produced(runtime.makeInt(decimal: "340282366920938463463374607431768211456"))
		let looseRef = loose.ref
		runtime.heap.collect()
		runtime.heap.collect()
		var rendered: [String] = []
		for value in values {
			rendered.append(render(runtime, value))
		}
		let looseAlive = runtime.heap.isLiveObject(looseRef)
		#expect(rendered == texts)
		#expect(!looseAlive)
	}

	@Test("factorials computed with a result kept in a scoped root are exact in both heap modes", arguments: HeapMode.allCases)
	func factorials(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let scope = runtime.heap.openScope()
		let slot = runtime.heap.protect(.int(1))
		var seen: [Int: String] = [:]
		var factor: Int64 = 2
		while factor <= 50 {
			let current = runtime.heap.scopedRoot(slot)
			let next = try produced(multiply(&runtime, current, .int(factor)))
			runtime.heap.setScopedRoot(slot, to: next)
			if [20, 21, 25, 30, 40, 50].contains(Int(factor)) {
				seen[Int(factor)] = render(runtime, next)
			}
			factor += 1
		}
		runtime.heap.closeScope(scope)
		#expect(seen[20] == "2432902008176640000")
		#expect(seen[21] == "51090942171709440000")
		#expect(seen[25] == "15511210043330985984000000")
		#expect(seen[30] == "265252859812191058636308480000000")
		#expect(seen[40] == "815915283247897734345611269596115894272000000000")
		#expect(seen[50] == "30414093201713378043612608166064768844377641568960512000000000000")
	}

	@Test("Fibonacci numbers computed with two scoped roots cross the 64-bit boundary correctly", arguments: HeapMode.allCases)
	func fibonacci(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let scope = runtime.heap.openScope()
		let first = runtime.heap.protect(.int(0))
		let second = runtime.heap.protect(.int(1))
		var seen: [Int: String] = [:]
		var index = 1
		while index < 300 {
			let a = runtime.heap.scopedRoot(first)
			let b = runtime.heap.scopedRoot(second)
			let sum = runtime.intAdd(a, b)
			runtime.heap.setScopedRoot(first, to: b)
			runtime.heap.setScopedRoot(second, to: sum)
			index += 1
			if [92, 93, 94, 100, 300].contains(index) {
				seen[index] = render(runtime, sum)
			}
		}
		runtime.heap.closeScope(scope)
		#expect(seen[92] == "7540113804746346429")
		#expect(seen[93] == "12200160415121876738")
		#expect(seen[94] == "19740274219868223167")
		#expect(seen[100] == "354224848179261915075")
		#expect(seen[300] == "222232244629420445529739893461909967206666939096499764990979600")
	}

	@Test("a large number in the stress mode is not freed while the arena holds its limbs")
	func largeNumberUnderStress() throws {
		var runtime = try makeVMRuntime(.stress)
		let threeTo1000 = try produced(power(&runtime, 3, 1000))
		let text = render(runtime, threeTo1000)
		let squared = try produced(multiply(&runtime, threeTo1000, threeTo1000))
		let squaredText = render(runtime, squared)
		let again = integer(&runtime, text)
		let sameNumber = runtime.intCompare(again, threeTo1000)
		#expect(text.count == 478)
		#expect(squaredText.count == 955)
		#expect(sameNumber == 0)
	}
}

// MARK: Helpers that take a failure for an absent value; a result is rooted for the rest of the test

private func multiply(_ runtime: inout Runtime, _ a: Value, _ b: Value) -> Value? {
	let outcome = attempt(&runtime) { (inner: inout Runtime) throws(Raise) -> Value in
		try inner.intMultiply(a, b)
	}
	if case .value(let value) = outcome {
		_ = runtime.heap.addPermanentRoot(value)
		return value
	}
	return nil
}

private func power(_ runtime: inout Runtime, _ base: Int64, _ exponent: Int64) -> Value? {
	power(&runtime, base, Value.int(exponent))
}

private func power(_ runtime: inout Runtime, _ base: Int64, _ exponent: Value) -> Value? {
	let outcome = attempt(&runtime) { (inner: inout Runtime) throws(Raise) -> Value in
		try inner.intPower(.int(base), exponent)
	}
	if case .value(let value) = outcome {
		_ = runtime.heap.addPermanentRoot(value)
		return value
	}
	return nil
}

private func shiftLeft(_ runtime: inout Runtime, _ value: Value, _ count: Int64) -> Value? {
	let outcome = attempt(&runtime) { (inner: inout Runtime) throws(Raise) -> Value in
		try inner.intShiftLeft(value, .int(count))
	}
	if case .value(let result) = outcome {
		_ = runtime.heap.addPermanentRoot(result)
		return result
	}
	return nil
}

private func shiftRight(_ runtime: inout Runtime, _ value: Value, _ count: Int64) -> Value? {
	let outcome = attempt(&runtime) { (inner: inout Runtime) throws(Raise) -> Value in
		try inner.intShiftRight(value, .int(count))
	}
	if case .value(let result) = outcome {
		_ = runtime.heap.addPermanentRoot(result)
		return result
	}
	return nil
}
