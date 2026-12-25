// Tests of the interpreter loop: values, arithmetic, comparisons, truth,
// jumps, containers and concatenation. Calls, frames and limits are in
// `VMCallTests`; frames as roots of the collector in `VMFrameRootTests`.
//
// Expected values are written out by hand from the rules of the language
// (the remainder takes the sign of the divisor, an `Int` that does not fit is
// an error for now, a NaN is unordered), not computed by the code under test.

import RakuKitCore
import Testing

// MARK: Cases

struct ArithmeticCase: Sendable, CustomTestStringConvertible {
	let opcode: Opcode
	let lhs: Value
	let rhs: Value
	let expected: ExpectedResult

	init(_ opcode: Opcode, _ lhs: Value, _ rhs: Value, _ expected: ExpectedResult) {
		self.opcode = opcode
		self.lhs = lhs
		self.rhs = rhs
		self.expected = expected
	}

	var testDescription: String {
		"\(opcode) \(describeScalar(lhs)) \(describeScalar(rhs))"
	}
}

struct ImmediateCase: Sendable, CustomTestStringConvertible {
	let opcode: Opcode
	let operand: Value
	let immediate: Int
	let expected: ExpectedResult

	init(_ opcode: Opcode, _ operand: Value, _ immediate: Int, _ expected: ExpectedResult) {
		self.opcode = opcode
		self.operand = operand
		self.immediate = immediate
		self.expected = expected
	}

	var testDescription: String {
		"\(opcode) \(describeScalar(operand)) \(immediate)"
	}
}

struct UnaryCase: Sendable, CustomTestStringConvertible {
	let operand: Value
	let expected: ExpectedResult

	init(_ operand: Value, _ expected: ExpectedResult) {
		self.operand = operand
		self.expected = expected
	}

	var testDescription: String {
		describeScalar(operand)
	}
}

struct ComparisonCase: Sendable, CustomTestStringConvertible {
	let lhs: Value
	let rhs: Value
	let order: OrderKind

	init(_ lhs: Value, _ rhs: Value, _ order: OrderKind) {
		self.lhs = lhs
		self.rhs = rhs
		self.order = order
	}

	var testDescription: String {
		"\(describeScalar(lhs)) \(describeScalar(rhs))"
	}
}

struct IncrementCase: Sendable, CustomTestStringConvertible {
	let opcode: Opcode
	// `nil` stands for a container that was never assigned to.
	let initial: Value?
	let result: Value
	let content: Value

	init(_ opcode: Opcode, _ initial: Value?, result: Value, content: Value) {
		self.opcode = opcode
		self.initial = initial
		self.result = result
		self.content = content
	}

	var testDescription: String {
		"\(opcode) \(initial.map(describeScalar) ?? "undefined")"
	}
}

private let arithmeticCases: [ArithmeticCase] = [
	// Addition.
	ArithmeticCase(.add, .int(2), .int(3), .value(.int(5))),
	ArithmeticCase(.add, .int(-4), .int(4), .value(.int(0))),
	ArithmeticCase(.add, .int(Int64.max), .int(Int64.min), .value(.int(-1))),
	ArithmeticCase(.add, .int(Int64.max), .int(1), .bigInt("9223372036854775808")),
	ArithmeticCase(.add, .int(1), .int(Int64.max), .bigInt("9223372036854775808")),
	ArithmeticCase(.add, .int(Int64.min), .int(-1), .bigInt("-9223372036854775809")),
	ArithmeticCase(.add, .num(1.5), .num(2.25), .value(.num(3.75))),
	ArithmeticCase(.add, .int(1), .num(0.5), .value(.num(1.5))),
	ArithmeticCase(.add, .num(0.5), .int(1), .value(.num(1.5))),
	ArithmeticCase(.add, .bool(true), .bool(true), .value(.int(2))),
	ArithmeticCase(.add, .bool(true), .int(1), .value(.int(2))),
	ArithmeticCase(.add, .int(1), .bool(false), .value(.int(1))),
	// Subtraction.
	ArithmeticCase(.sub, .int(5), .int(7), .value(.int(-2))),
	ArithmeticCase(.sub, .int(0), .int(0), .value(.int(0))),
	ArithmeticCase(.sub, .int(Int64.min), .int(1), .bigInt("-9223372036854775809")),
	ArithmeticCase(.sub, .int(Int64.max), .int(-1), .bigInt("9223372036854775808")),
	ArithmeticCase(.sub, .int(0), .int(Int64.min), .bigInt("9223372036854775808")),
	ArithmeticCase(.sub, .int(-1), .int(Int64.max), .value(.int(Int64.min))),
	ArithmeticCase(.sub, .num(2.5), .int(1), .value(.num(1.5))),
	ArithmeticCase(.sub, .num(1.0), .num(0.25), .value(.num(0.75))),
	ArithmeticCase(.sub, .bool(false), .bool(true), .value(.int(-1))),
	// Multiplication.
	ArithmeticCase(.mul, .int(6), .int(7), .value(.int(42))),
	ArithmeticCase(.mul, .int(-3), .int(4), .value(.int(-12))),
	ArithmeticCase(.mul, .int(0), .int(Int64.max), .value(.int(0))),
	ArithmeticCase(.mul, .int(3_000_000_000), .int(3_000_000_000), .value(.int(9_000_000_000_000_000_000))),
	ArithmeticCase(.mul, .int(4_000_000_000), .int(4_000_000_000), .bigInt("16000000000000000000")),
	ArithmeticCase(.mul, .int(Int64.max), .int(2), .bigInt("18446744073709551614")),
	ArithmeticCase(.mul, .int(Int64.min), .int(-1), .bigInt("9223372036854775808")),
	ArithmeticCase(.mul, .int(Int64.min), .int(Int64.min), .bigInt("85070591730234615865843651857942052864")),
	ArithmeticCase(.mul, .int(2), .num(1.5), .value(.num(3.0))),
	ArithmeticCase(.mul, .num(0.5), .num(0.5), .value(.num(0.25))),
	ArithmeticCase(.mul, .bool(true), .int(5), .value(.int(5))),
	ArithmeticCase(.mul, .bool(false), .int(5), .value(.int(0))),
	// The remainder has the sign of the divisor.
	ArithmeticCase(.mod, .int(7), .int(3), .value(.int(1))),
	ArithmeticCase(.mod, .int(-7), .int(3), .value(.int(2))),
	ArithmeticCase(.mod, .int(7), .int(-3), .value(.int(-2))),
	ArithmeticCase(.mod, .int(-7), .int(-3), .value(.int(-1))),
	ArithmeticCase(.mod, .int(25), .int(13), .value(.int(12))),
	ArithmeticCase(.mod, .int(6), .int(-3), .value(.int(0))),
	ArithmeticCase(.mod, .int(-6), .int(3), .value(.int(0))),
	ArithmeticCase(.mod, .int(0), .int(5), .value(.int(0))),
	// A remainder by zero is a Failure, which throws when it is used.
	ArithmeticCase(.mod, .int(5), .int(0), .failure("X::Numeric::DivideByZero")),
	ArithmeticCase(.mod, .int(0), .int(0), .failure("X::Numeric::DivideByZero")),
	ArithmeticCase(.mod, .int(Int64.min), .int(-1), .value(.int(0))),
	ArithmeticCase(.mod, .int(Int64.max), .int(-1), .value(.int(0))),
	// 2^63 is congruent to 2 modulo 3, so -2^63 is congruent to 1.
	ArithmeticCase(.mod, .int(Int64.min), .int(3), .value(.int(1))),
	// max is smaller than |min|, so the floor of max / min is -1 and the
	// remainder is max + min.
	ArithmeticCase(.mod, .int(Int64.max), .int(Int64.min), .value(.int(-1))),
	ArithmeticCase(.mod, .num(7.5), .num(2.0), .value(.num(1.5))),
	ArithmeticCase(.mod, .num(-7.5), .num(2.0), .value(.num(0.5))),
	ArithmeticCase(.mod, .num(7.5), .num(-2.0), .value(.num(-0.5))),
	ArithmeticCase(.mod, .num(-7.5), .num(-2.0), .value(.num(-1.5))),
	ArithmeticCase(.mod, .int(7), .num(2.5), .value(.num(2.0))),
	ArithmeticCase(.mod, .bool(true), .int(2), .value(.int(1))),
]

private let immediateCases: [ImmediateCase] = [
	ImmediateCase(.addImm, .int(5), -1, .value(.int(4))),
	ImmediateCase(.addImm, .int(5), 0, .value(.int(5))),
	ImmediateCase(.addImm, .int(5), 32767, .value(.int(32772))),
	ImmediateCase(.addImm, .int(5), -32768, .value(.int(-32763))),
	ImmediateCase(.addImm, .int(Int64.max), 1, .bigInt("9223372036854775808")),
	ImmediateCase(.addImm, .int(Int64.min), -1, .bigInt("-9223372036854775809")),
	ImmediateCase(.addImm, .num(1.5), 2, .value(.num(3.5))),
	ImmediateCase(.addImm, .bool(true), 1, .value(.int(2))),
	ImmediateCase(.mulImm, .int(6), 7, .value(.int(42))),
	ImmediateCase(.mulImm, .int(-3), -3, .value(.int(9))),
	ImmediateCase(.mulImm, .int(Int64.max), 2, .bigInt("18446744073709551614")),
	ImmediateCase(.mulImm, .int(Int64.min), -1, .bigInt("9223372036854775808")),
	ImmediateCase(.mulImm, .num(1.5), 2, .value(.num(3.0))),
	ImmediateCase(.mulImm, .bool(false), 5, .value(.int(0))),
	ImmediateCase(.modImm, .int(7), 3, .value(.int(1))),
	ImmediateCase(.modImm, .int(-7), 3, .value(.int(2))),
	ImmediateCase(.modImm, .int(7), -3, .value(.int(-2))),
	ImmediateCase(.modImm, .int(-7), -3, .value(.int(-1))),
	ImmediateCase(.modImm, .int(25), 13, .value(.int(12))),
	ImmediateCase(.modImm, .int(5), 0, .failure("X::Numeric::DivideByZero")),
	ImmediateCase(.modImm, .int(Int64.min), -1, .value(.int(0))),
	ImmediateCase(.modImm, .num(7.5), 2, .value(.num(1.5))),
	ImmediateCase(.modImm, .num(-7.5), 2, .value(.num(0.5))),
	ImmediateCase(.modImm, .bool(true), 2, .value(.int(1))),
]

private let negationCases: [UnaryCase] = [
	UnaryCase(.int(5), .value(.int(-5))),
	UnaryCase(.int(-5), .value(.int(5))),
	UnaryCase(.int(0), .value(.int(0))),
	UnaryCase(.int(Int64.max), .value(.int(-Int64.max))),
	UnaryCase(.int(Int64.min), .bigInt("9223372036854775808")),
	UnaryCase(.num(1.5), .value(.num(-1.5))),
	UnaryCase(.num(-2.5), .value(.num(2.5))),
	UnaryCase(.bool(true), .value(.int(-1))),
	UnaryCase(.bool(false), .value(.int(0))),
]

private let comparisonCases: [ComparisonCase] = [
	ComparisonCase(.int(1), .int(2), .less),
	ComparisonCase(.int(2), .int(2), .equal),
	ComparisonCase(.int(3), .int(2), .greater),
	ComparisonCase(.int(-1), .int(1), .less),
	ComparisonCase(.int(Int64.min), .int(Int64.max), .less),
	ComparisonCase(.int(Int64.max), .int(Int64.min), .greater),
	ComparisonCase(.int(Int64.max), .int(Int64.max), .equal),
	ComparisonCase(.num(1.0), .num(2.0), .less),
	ComparisonCase(.num(2.0), .num(2.0), .equal),
	ComparisonCase(.num(3.0), .num(2.0), .greater),
	ComparisonCase(.num(-0.0), .num(0.0), .equal),
	ComparisonCase(.num(-Double.infinity), .num(Double.infinity), .less),
	ComparisonCase(.num(Double.infinity), .num(Double.infinity), .equal),
	ComparisonCase(.int(1), .num(1.5), .less),
	ComparisonCase(.int(2), .num(2.0), .equal),
	ComparisonCase(.num(2.5), .int(2), .greater),
	ComparisonCase(.num(Double.nan), .num(1.0), .unordered),
	ComparisonCase(.num(1.0), .num(Double.nan), .unordered),
	ComparisonCase(.num(Double.nan), .num(Double.nan), .unordered),
	ComparisonCase(.num(Double.nan), .int(1), .unordered),
	ComparisonCase(.int(1), .num(Double.nan), .unordered),
	ComparisonCase(.bool(true), .int(1), .equal),
	ComparisonCase(.bool(false), .bool(true), .less),
	ComparisonCase(.bool(true), .bool(true), .equal),
]

private let incrementCases: [IncrementCase] = [
	// An undefined content counts as 0, and the postfix forms return that 0.
	IncrementCase(.preInc, nil, result: .int(1), content: .int(1)),
	IncrementCase(.postInc, nil, result: .int(0), content: .int(1)),
	IncrementCase(.preDec, nil, result: .int(-1), content: .int(-1)),
	IncrementCase(.postDec, nil, result: .int(0), content: .int(-1)),
	IncrementCase(.preInc, .int(5), result: .int(6), content: .int(6)),
	IncrementCase(.postInc, .int(5), result: .int(5), content: .int(6)),
	IncrementCase(.preDec, .int(5), result: .int(4), content: .int(4)),
	IncrementCase(.postDec, .int(5), result: .int(5), content: .int(4)),
	IncrementCase(.preInc, .int(-1), result: .int(0), content: .int(0)),
	IncrementCase(.preInc, .num(1.5), result: .num(2.5), content: .num(2.5)),
	IncrementCase(.postInc, .num(1.5), result: .num(1.5), content: .num(2.5)),
	IncrementCase(.preDec, .num(1.5), result: .num(0.5), content: .num(0.5)),
	IncrementCase(.postDec, .num(2.5), result: .num(2.5), content: .num(1.5)),
]

// Whether the fused comparison jumps, given how the operands relate. A NaN
// is unordered: neither "less" nor "equal" nor "greater", which is why a
// negated comparison is not the opposite comparison.
private func fusedJumpIsTaken(_ opcode: Opcode, _ order: OrderKind) -> Bool {
	let lessOrEqual = order == .less || order == .equal
	let greaterOrEqual = order == .greater || order == .equal
	switch opcode {
	case .jumpIfEq: return order == .equal
	case .jumpIfNe: return order != .equal
	case .jumpIfLt: return order == .less
	case .jumpIfNotLt: return order != .less
	case .jumpIfLe: return lessOrEqual
	case .jumpIfNotLe: return !lessOrEqual
	case .jumpIfGt: return order == .greater
	case .jumpIfNotGt: return order != .greater
	case .jumpIfGe: return greaterOrEqual
	case .jumpIfNotGe: return !greaterOrEqual
	default: return false
	}
}

// The same for the instructions that produce a `Bool`.
private func comparisonHolds(_ opcode: Opcode, _ order: OrderKind) -> Bool {
	switch opcode {
	case .numEq: return order == .equal
	case .numNe: return order != .equal
	case .numLt: return order == .less
	case .numLe: return order == .less || order == .equal
	case .numGt: return order == .greater
	case .numGe: return order == .greater || order == .equal
	default: return false
	}
}

// The values the truth tests use, with their truth. Containers hold a value;
// the truth of a container is the truth of its content.
private func makeTruthCases(_ runtime: inout Runtime) throws -> [(String, Value, Bool)] {
	let emptyText = rootedString(&runtime, "")
	let zeroText = rootedString(&runtime, "0")
	let zeroPointZeroText = rootedString(&runtime, "0.0")
	let spaceText = rootedString(&runtime, " ")
	let falseText = rootedString(&runtime, "False")
	let word = rootedString(&runtime, "a")
	let zeroContainer = try makeContainer(&runtime, holding: .int(0))
	let textContainer = try makeContainer(&runtime, holding: zeroText)
	let emptyContainer = try makeContainer(&runtime)
	let nilValue = runtime.nilValue
	let intType = Value.object(runtime.types.typeObject(of: .int))
	let anyType = Value.object(runtime.types.typeObject(of: .any))
	let muType = Value.object(runtime.types.typeObject(of: .mu))
	var cases: [(String, Value, Bool)] = []
	cases.append(("0", .int(0), false))
	cases.append(("1", .int(1), true))
	cases.append(("-5", .int(-5), true))
	cases.append(("Int64.min", .int(Int64.min), true))
	cases.append(("0e0", .num(0.0), false))
	cases.append(("-0e0", .num(-0.0), false))
	cases.append(("0.5e0", .num(0.5), true))
	cases.append(("NaN", .num(Double.nan), true))
	cases.append(("Inf", .num(Double.infinity), true))
	cases.append(("-Inf", .num(-Double.infinity), true))
	cases.append(("False", .bool(false), false))
	cases.append(("True", .bool(true), true))
	cases.append(("Nil", nilValue, false))
	cases.append(("Int type object", intType, false))
	cases.append(("Any type object", anyType, false))
	cases.append(("Mu type object", muType, false))
	cases.append(("''", emptyText, false))
	cases.append(("'0'", zeroText, true))
	cases.append(("'0.0'", zeroPointZeroText, true))
	cases.append(("' '", spaceText, true))
	cases.append(("'False'", falseText, true))
	cases.append(("'a'", word, true))
	cases.append(("container of 0", zeroContainer, false))
	cases.append(("container of '0'", textContainer, true))
	cases.append(("empty container", emptyContainer, false))
	return cases
}

@Suite("VM loop")
struct VMLoopTests {
	// MARK: Values

	@Test(arguments: HeapMode.allCases)
	func moveCopiesEveryKindOfValue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let text = rootedString(&runtime, "text")
		let container = try makeContainer(&runtime, holding: .int(3))
		let nilValue = runtime.nilValue
		let code = try assembleUnary(&runtime, .move)
		let values: [Value] = [.int(7), .num(2.5), .bool(true), text, container, nilValue]
		for value in values {
			let outcome = runCode(&runtime, code, [value])
			#expect(outcome == .value(value))
		}
	}

	@Test(arguments: [
		Int64(0), 1, -1, 5, Int64(Int32.max), Int64(Int32.min),
		Int64(Int32.max) + 1, Int64(Int32.min) - 1, Int64.max, Int64.min,
	])
	func loadIntProducesTheNumber(value: Int64) throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "loadInt", parameterCount: 0)
		let result = builder.newRegister()
		builder.emitLoadInt(result, value)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		#expect(outcome == .value(.int(value)))
	}

	@Test(arguments: HeapMode.allCases)
	func loadConstProducesEveryKindOfConstant(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "loadConst", parameterCount: 1)
		let which = builder.parameter(0)
		let result = builder.newRegister()
		let text = builder.constant(string: "text constant")
		let number = builder.constant(num: -2.5)
		let integer = builder.constant(int: 1 << 40)
		let type = builder.constant(typeObject: .num)
		let textLabel = builder.newLabel()
		let numberLabel = builder.newLabel()
		let integerLabel = builder.newLabel()
		let selector = builder.newRegister()
		builder.emitLoadInt(selector, 0)
		builder.emitJump(.jumpIfEq, which, selector, to: textLabel)
		builder.emitLoadInt(selector, 1)
		builder.emitJump(.jumpIfEq, which, selector, to: numberLabel)
		builder.emitLoadInt(selector, 2)
		builder.emitJump(.jumpIfEq, which, selector, to: integerLabel)
		builder.emit(.loadConst, result, type)
		builder.emit(.ret, result)
		builder.bind(textLabel)
		builder.emit(.loadConst, result, text)
		builder.emit(.ret, result)
		builder.bind(numberLabel)
		builder.emit(.loadConst, result, number)
		builder.emit(.ret, result)
		builder.bind(integerLabel)
		builder.emit(.loadConst, result, integer)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)

		let textOutcome = runCode(&runtime, code, [.int(0)])
		let textResult = resultString(textOutcome, &runtime)
		let numberOutcome = runCode(&runtime, code, [.int(1)])
		let integerOutcome = runCode(&runtime, code, [.int(2)])
		let typeOutcome = runCode(&runtime, code, [.int(3)])
		let numType = Value.object(runtime.types.typeObject(of: .num))
		#expect(textResult == "text constant")
		#expect(numberOutcome == .value(.num(-2.5)))
		#expect(integerOutcome == .value(.int(1 << 40)))
		#expect(typeOutcome == .value(numType))
	}

	@Test func loadBoolAndLoadNil() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "constants", parameterCount: 1)
		let which = builder.parameter(0)
		let result = builder.newRegister()
		let zero = builder.newRegister()
		let trueLabel = builder.newLabel()
		let nilLabel = builder.newLabel()
		builder.emitLoadInt(zero, 0)
		builder.emitJump(.jumpIfEq, which, zero, to: trueLabel)
		builder.emitLoadInt(zero, 1)
		builder.emitJump(.jumpIfEq, which, zero, to: nilLabel)
		builder.emitLoadBool(result, false)
		builder.emit(.ret, result)
		builder.bind(trueLabel)
		builder.emitLoadBool(result, true)
		builder.emit(.ret, result)
		builder.bind(nilLabel)
		builder.emit(.loadNil, result)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let trueOutcome = runCode(&runtime, code, [.int(0)])
		let nilOutcome = runCode(&runtime, code, [.int(1)])
		let falseOutcome = runCode(&runtime, code, [.int(2)])
		let nilValue = runtime.nilValue
		#expect(trueOutcome == .value(.bool(true)))
		#expect(falseOutcome == .value(.bool(false)))
		#expect(nilOutcome == .value(nilValue))
	}

	// MARK: Arithmetic

	@Test(arguments: arithmeticCases)
	func arithmeticInstruction(testCase: ArithmeticCase) throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleBinary(&runtime, testCase.opcode)
		let outcome = runCode(&runtime, code, [testCase.lhs, testCase.rhs])
		let matches = testCase.expected.matches(outcome, runtime)
		#expect(matches, "\(outcome)")
	}

	@Test(arguments: immediateCases)
	func arithmeticInstructionWithAnImmediate(testCase: ImmediateCase) throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleImmediate(&runtime, testCase.opcode, immediate: testCase.immediate)
		let outcome = runCode(&runtime, code, [testCase.operand])
		let matches = testCase.expected.matches(outcome, runtime)
		#expect(matches, "\(outcome)")
	}

	@Test(arguments: negationCases)
	func negation(testCase: UnaryCase) throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleUnary(&runtime, .neg)
		let outcome = runCode(&runtime, code, [testCase.operand])
		let matches = testCase.expected.matches(outcome, runtime)
		#expect(matches, "\(outcome)")
	}

	@Test func negatingNumZeroGivesNegativeZero() throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleUnary(&runtime, .neg)
		let outcome = runCode(&runtime, code, [.num(0.0)])
		let result = try #require(outcome.returned)
		#expect(result.isNum)
		#expect(result.numValue == 0)
		#expect(result.numValue.sign == .minus)
	}

	@Test func divisionByZeroDescribesTheOperation() throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleBinary(&runtime, .mod)
		let outcome = runCodeKeepingResult(&runtime, code, [.int(Int64.max), .int(0)])
		let result = try #require(outcome.returned)
		let isFailure = runtime.isFailure(result)
		let exception = runtime.heap.field(result.ref, FailureLayout.exception)
		let className = runtime.typeName(of: exception)
		let message = runtime.exceptionMessage(of: exception)
		#expect(isFailure)
		#expect(className == "X::Numeric::DivideByZero")
		#expect(message == "Attempt to divide 9223372036854775807 by zero using %", "\(message)")
	}

	@Test func sumThatDoesNotFitIsABigIntAndComesBackToAnImmediateValue() throws {
		var runtime = try makeVMRuntime(.plain)
		let add = try assembleBinary(&runtime, .add)
		let sub = try assembleBinary(&runtime, .sub)
		let big = runCodeKeepingResult(&runtime, add, [.int(Int64.max), .int(1)])
		let bigValue = try #require(big.returned)
		let isBig = runtime.heap.isBigInt(bigValue)
		let back = runCode(&runtime, sub, [bigValue, .int(1)])
		#expect(isBig)
		#expect(back == .value(.int(Int64.max)))
	}

	@Test func failureLeavesNoFramesBehind() throws {
		var runtime = try makeVMRuntime(.plain)
		let failing = runtime.addMethod("testFailDivision", to: .mu) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			throw inner.fail(.divisionByZero, "Attempt to divide 1 by zero using test")
		}
		let code = try assembleNativeForwarder(&runtime, failing, argumentCount: 2)
		let outcome = runCode(&runtime, code, [.int(1), .int(0)])
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		let leftover = runtime.takeFault()
		#expect(outcome.failure?.code == .divisionByZero)
		#expect(depth == 0)
		#expect(top == 0)
		#expect(leftover == nil)
	}

	// MARK: Comparisons

	@Test(arguments: fusedJumpOpcodes)
	func fusedJumpFollowsTheComparison(opcode: Opcode) throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleBranch(&runtime, opcode)
		for testCase in comparisonCases {
			let outcome = runCode(&runtime, code, [testCase.lhs, testCase.rhs])
			let expected = fusedJumpIsTaken(opcode, testCase.order)
			#expect(outcome == .value(.bool(expected)), "\(opcode) \(testCase.testDescription)")
		}
	}

	@Test(arguments: [Opcode.numEq, .numNe, .numLt, .numLe, .numGt, .numGe])
	func comparisonInstructionProducesABool(opcode: Opcode) throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleBinary(&runtime, opcode)
		for testCase in comparisonCases {
			let outcome = runCode(&runtime, code, [testCase.lhs, testCase.rhs])
			let expected = comparisonHolds(opcode, testCase.order)
			#expect(outcome == .value(.bool(expected)), "\(opcode) \(testCase.testDescription)")
		}
	}

	@Test func negatedJumpIsNotTheOppositeComparisonForNaN() throws {
		var runtime = try makeVMRuntime(.plain)
		let notLess = try assembleBranch(&runtime, .jumpIfNotLt)
		let greaterOrEqual = try assembleBranch(&runtime, .jumpIfGe)
		let notLessOutcome = runCode(&runtime, notLess, [.num(Double.nan), .num(1.0)])
		let greaterOrEqualOutcome = runCode(&runtime, greaterOrEqual, [.num(Double.nan), .num(1.0)])
		#expect(notLessOutcome == .value(.bool(true)))
		#expect(greaterOrEqualOutcome == .value(.bool(false)))
	}

	// MARK: Truth

	@Test(arguments: HeapMode.allCases)
	func toBoolGivesTheTruthOfAValue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let cases = try makeTruthCases(&runtime)
		let code = try assembleUnary(&runtime, .toBool)
		for (label, value, truth) in cases {
			let outcome = runCode(&runtime, code, [value])
			#expect(outcome == .value(.bool(truth)), "\(label)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func notGivesTheNegatedTruth(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let cases = try makeTruthCases(&runtime)
		let code = try assembleUnary(&runtime, .not)
		for (label, value, truth) in cases {
			let outcome = runCode(&runtime, code, [value])
			#expect(outcome == .value(.bool(!truth)), "\(label)")
		}
	}

	@Test(arguments: [Opcode.jumpIfTrue, .jumpIfFalse])
	func jumpOnTruthFollowsTheTruthOfTheRegister(opcode: Opcode) throws {
		var runtime = try makeVMRuntime(.plain)
		let cases = try makeTruthCases(&runtime)
		let code = try assembleTruthBranch(&runtime, opcode)
		for (label, value, truth) in cases {
			let outcome = runCode(&runtime, code, [value])
			let jumps = opcode == .jumpIfTrue ? truth : !truth
			#expect(outcome == .value(.int(jumps ? 1 : 0)), "\(label)")
		}
	}

	@Test(arguments: [Opcode.jumpIfTrue, .jumpIfFalse])
	func jumpOnTruthLeavesTheRegisterAsItIs(opcode: Opcode) throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "unchanged", parameterCount: 1)
		let target = builder.newLabel()
		builder.emitJump(opcode, builder.parameter(0), to: target)
		builder.emit(.ret, builder.parameter(0))
		builder.bind(target)
		builder.emit(.ret, builder.parameter(0))
		let code = try assembleCode(&runtime, builder)
		let text = rootedString(&runtime, "text")
		let container = try makeContainer(&runtime, holding: .int(0))
		let nilValue = runtime.nilValue
		let values: [Value] = [.int(7), .int(0), .num(0.0), .bool(true), .bool(false), text, container, nilValue]
		for value in values {
			let outcome = runCode(&runtime, code, [value])
			#expect(outcome == .value(value), "\(opcode)")
		}
	}

	// MARK: Containers

	@Test(arguments: HeapMode.allCases)
	func newScalarMakesAContainerHoldingTheDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "newScalar", parameterCount: 0)
		let untyped = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$x")
		let typed = builder.constant(descriptorWithConstraint: .int, defaultType: .int, name: "$n")
		let result = builder.newRegister()
		let other = builder.newRegister()
		builder.emit(.newScalar, result, untyped)
		builder.emit(.newScalar, other, typed)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		let container = try #require(outcome.returned)
		let content = runtime.heap.decont(container)
		let type = runtime.heap.typeID(of: container)
		let descriptor = runtime.heap.field(container.ref, ScalarLayout.descriptor)
		let name = runtime.heap.string(of: runtime.heap.field(descriptor.ref, DescriptorLayout.name))
		let anyType = Value.object(runtime.types.typeObject(of: .any))
		let defined = runtime.heap.isDefined(content)
		#expect(container.isContainer)
		#expect(type == .scalar)
		#expect(content == anyType)
		#expect(!defined)
		#expect(name == "$x")
	}

	@Test(arguments: HeapMode.allCases)
	func newScalarTakesTheDefaultFromItsDescriptor(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "typed scalar", parameterCount: 0)
		let typed = builder.constant(descriptorWithConstraint: .int, defaultType: .int, name: "$n")
		let result = builder.newRegister()
		builder.emit(.newScalar, result, typed)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		let container = try #require(outcome.returned)
		let content = runtime.heap.decont(container)
		let intType = Value.object(runtime.types.typeObject(of: .int))
		#expect(content == intType)
	}

	@Test(arguments: HeapMode.allCases)
	func assignStoresTheValueInTheContainer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "assign", parameterCount: 1)
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$x")
		let scalar = builder.newRegister()
		builder.emit(.newScalar, scalar, descriptor)
		builder.emit(.assign, scalar, builder.parameter(0))
		builder.emit(.ret, scalar)
		let code = try assembleCode(&runtime, builder)
		let text = rootedString(&runtime, "text")
		let values: [Value] = [.int(42), .num(1.5), .bool(true), text]
		for value in values {
			let outcome = runCode(&runtime, code, [value])
			let container = try #require(outcome.returned)
			let content = runtime.heap.decont(container)
			#expect(container.isContainer)
			#expect(content == value)
		}
	}

	@Test(arguments: HeapMode.allCases)
	func assigningNilRestoresTheDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "assign nil", parameterCount: 0)
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$x")
		let scalar = builder.newRegister()
		let value = builder.newRegister()
		builder.emit(.newScalar, scalar, descriptor)
		builder.emitLoadInt(value, 5)
		builder.emit(.assign, scalar, value)
		builder.emit(.loadNil, value)
		builder.emit(.assign, scalar, value)
		builder.emit(.ret, scalar)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		let container = try #require(outcome.returned)
		let content = runtime.heap.decont(container)
		let anyType = Value.object(runtime.types.typeObject(of: .any))
		#expect(content == anyType)
	}

	@Test(arguments: HeapMode.allCases)
	func assigningAContainerStoresItsContent(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let source = try makeContainer(&runtime, holding: .int(7))
		var builder = CodeBuilder(name: "assign container", parameterCount: 1)
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$x")
		let scalar = builder.newRegister()
		builder.emit(.newScalar, scalar, descriptor)
		builder.emit(.assign, scalar, builder.parameter(0))
		builder.emit(.ret, scalar)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code, [source])
		let container = try #require(outcome.returned)
		let content = runtime.heap.decont(container)
		#expect(content == .int(7))
		#expect(!content.isContainer)
	}

	@Test(arguments: HeapMode.allCases)
	func assignmentChecksTheTypeConstraint(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "constrained", parameterCount: 1)
		let descriptor = builder.constant(descriptorWithConstraint: .int, defaultType: .int, name: "$n")
		let scalar = builder.newRegister()
		builder.emit(.newScalar, scalar, descriptor)
		builder.emit(.assign, scalar, builder.parameter(0))
		builder.emit(.ret, scalar)
		let code = try assembleCode(&runtime, builder)
		let text = rootedString(&runtime, "text")

		let intOutcome = runCodeKeepingResult(&runtime, code, [.int(3)])
		let boolOutcome = runCodeKeepingResult(&runtime, code, [.bool(true)])
		let numOutcome = runCodeKeepingResult(&runtime, code, [.num(1.5)])
		let textOutcome = runCodeKeepingResult(&runtime, code, [text])
		let intContainer = try #require(intOutcome.returned)
		let boolContainer = try #require(boolOutcome.returned)
		let intContent = runtime.heap.decont(intContainer)
		let boolContent = runtime.heap.decont(boolContainer)
		let numFault = try #require(numOutcome.failure)
		#expect(intContent == .int(3))
		// `Bool` is an `Int`.
		#expect(boolContent == .bool(true))
		#expect(numFault.code == .typeCheckFailed)
		#expect(numFault.message.contains("$n"))
		#expect(numFault.message.contains("expected Int but got Num"))
		#expect(textOutcome.failure?.code == .typeCheckFailed)
	}

	@Test(arguments: HeapMode.allCases)
	func assignmentToAReadOnlyContainerFails(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "read only", parameterCount: 0)
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$x", isRW: false)
		let scalar = builder.newRegister()
		let value = builder.newRegister()
		builder.emit(.newScalar, scalar, descriptor)
		builder.emitLoadInt(value, 1)
		builder.emit(.assign, scalar, value)
		builder.emit(.ret, scalar)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		#expect(outcome.failure?.code == .exception)
		#expect(outcome.failure?.typeName == "X::AdHoc")
		#expect(outcome.failure?.message == "Cannot assign to a readonly variable or a value")
	}

	@Test func assignmentToAValueThatIsNotAContainerFails() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "assign to value", parameterCount: 2)
		builder.emit(.assign, builder.parameter(0), builder.parameter(1))
		builder.emit(.ret, builder.parameter(0))
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code, [.int(1), .int(2)])
		#expect(outcome.failure?.code == .readOnlyAssignment)
	}

	@Test(arguments: HeapMode.allCases)
	func decontReadsAContainerAndLeavesOtherValuesAlone(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let text = rootedString(&runtime, "text")
		let container = try makeContainer(&runtime, holding: .int(7))
		let textContainer = try makeContainer(&runtime, holding: text)
		let code = try assembleUnary(&runtime, .decont)
		let fromContainer = runCode(&runtime, code, [container])
		let fromTextContainer = runCode(&runtime, code, [textContainer])
		let fromInt = runCode(&runtime, code, [.int(5)])
		let fromText = runCode(&runtime, code, [text])
		#expect(fromContainer == .value(.int(7)))
		#expect(fromTextContainer == .value(text))
		#expect(fromInt == .value(.int(5)))
		#expect(fromText == .value(text))
	}

	@Test(arguments: incrementCases)
	func incrementAndDecrementOfAContainer(testCase: IncrementCase) throws {
		var runtime = try makeVMRuntime(.plain)
		let container = try makeContainer(&runtime, holding: testCase.initial)
		let code = try assembleUnary(&runtime, testCase.opcode)
		let outcome = runCode(&runtime, code, [container])
		let content = runtime.heap.decont(container)
		#expect(outcome == .value(testCase.result))
		#expect(content == testCase.content)
	}

	@Test(arguments: [Opcode.preInc, .postInc, .preDec, .postDec])
	func incrementOfATypedUndefinedContainerStartsFromZero(opcode: Opcode) throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "typed step", parameterCount: 0)
		let descriptor = builder.constant(descriptorWithConstraint: .int, defaultType: .int, name: "$t")
		let scalar = builder.newRegister()
		let result = builder.newRegister()
		builder.emit(.newScalar, scalar, descriptor)
		builder.emit(opcode, result, scalar)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		let isIncrement = opcode == .preInc || opcode == .postInc
		let isPrefix = opcode == .preInc || opcode == .preDec
		let updated: Int64 = isIncrement ? 1 : -1
		#expect(outcome == .value(.int(isPrefix ? updated : 0)))
	}

	@Test(arguments: [Opcode.preInc, .postInc, .preDec, .postDec])
	func incrementOfAValueThatIsNotAContainerFails(opcode: Opcode) throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleUnary(&runtime, opcode)
		let outcome = runCode(&runtime, code, [.int(5)])
		#expect(outcome.failure?.code == .exception)
		#expect(outcome.failure?.typeName == "X::Multi::NoMatch")
		let routine: String
		switch opcode {
		case .preInc: routine = "prefix:<++>"
		case .preDec: routine = "prefix:<-->"
		case .postInc: routine = "postfix:<++>"
		default: routine = "postfix:<-->"
		}
		// Only the first line is fixed: the candidates that follow depend on
		// what the operators are.
		let first = outcome.failure?.message.split(separator: "\n", maxSplits: 1).first.map(String.init)
		#expect(first == "Cannot resolve caller \(routine)(Int:D); the following candidates")
	}

	@Test func incrementThatDoesNotFitStoresABigInt() throws {
		var runtime = try makeVMRuntime(.plain)
		let high = try makeContainer(&runtime, holding: .int(Int64.max))
		let low = try makeContainer(&runtime, holding: .int(Int64.min))
		let increment = try assembleUnary(&runtime, .preInc)
		let decrement = try assembleUnary(&runtime, .postDec)
		let highOutcome = runCodeKeepingResult(&runtime, increment, [high])
		let lowOutcome = runCodeKeepingResult(&runtime, decrement, [low])
		let highContent = runtime.heap.decont(high)
		let lowContent = runtime.heap.decont(low)
		let highBig = runtime.heap.isBigInt(highContent)
		let lowBig = runtime.heap.isBigInt(lowContent)
		let highText = highBig ? runtime.heap.intDecimalString(highContent) : ""
		let lowText = lowBig ? runtime.heap.intDecimalString(lowContent) : ""
		// The pre-increment returns the new value, the post-decrement the
		// old one.
		let lowReturned = lowOutcome.returned
		#expect(highOutcome.failure == nil)
		#expect(lowOutcome.failure == nil)
		#expect(highBig)
		#expect(lowBig)
		#expect(highText == "9223372036854775808")
		#expect(lowText == "-9223372036854775809")
		#expect(lowReturned == .int(Int64.min))
	}

	// MARK: Concatenation

	@Test(arguments: HeapMode.allCases)
	func concatJoinsTwoStrings(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleBinary(&runtime, .concat)
		let pairs: [(String, String)] = [("ab", "cd"), ("", "x"), ("x", ""), ("", ""), ("ą", "żź"), ("a b", " c")]
		for (left, right) in pairs {
			let lhs = rootedString(&runtime, left)
			let rhs = rootedString(&runtime, right)
			let outcome = runCode(&runtime, code, [lhs, rhs])
			let joined = resultString(outcome, &runtime)
			#expect(joined == left + right)
		}
	}

	@Test(arguments: HeapMode.allCases)
	func concatMakesANewString(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleBinary(&runtime, .concat)
		let lhs = rootedString(&runtime, "same")
		let rhs = rootedString(&runtime, "")
		let outcome = runCode(&runtime, code, [lhs, rhs])
		let result = try #require(outcome.returned)
		#expect(result != lhs)
		#expect(result.isObject)
	}

	@Test(arguments: HeapMode.allCases)
	func concatTurnsIntegersAndContainerContentsIntoText(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleBinary(&runtime, .concat)
		let text = rootedString(&runtime, "x")
		let container = try makeContainer(&runtime, holding: text)
		let integerThenInteger = runCodeKeepingResult(&runtime, code, [.int(1), .int(2)])
		let integerThenText = runCodeKeepingResult(&runtime, code, [.int(-5), text])
		let textThenInteger = runCodeKeepingResult(&runtime, code, [text, .int(0)])
		let fromContainer = runCodeKeepingResult(&runtime, code, [container, container])
		let first = resultString(integerThenInteger, &runtime)
		let second = resultString(integerThenText, &runtime)
		let third = resultString(textThenInteger, &runtime)
		let fourth = resultString(fromContainer, &runtime)
		#expect(first == "12")
		#expect(second == "-5x")
		#expect(third == "x0")
		#expect(fourth == "xx")
	}

	// MARK: Coercion through methods

	@Test(arguments: HeapMode.allCases)
	func operandsOfAUserTypeAreCoercedThroughItsMethods(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let meters = try runtime.defineType(name: "Meters", parents: [.any])
		runtime.addMethod("Numeric", to: meters) { _, _ in Value.int(10) }
		runtime.addMethod("Str", to: meters) { inner, _ in inner.heap.makeStr("10m") }
		runtime.addMethod("Bool", to: meters) { _, _ in Value.bool(false) }
		let instance = makeInstance(&runtime, of: meters)
		let bang = rootedString(&runtime, "!")

		let add = try assembleBinary(&runtime, .add)
		let multiply = try assembleBinary(&runtime, .mul)
		let equal = try assembleBinary(&runtime, .numEq)
		let less = try assembleBinary(&runtime, .numLt)
		let concat = try assembleBinary(&runtime, .concat)
		let negate = try assembleUnary(&runtime, .neg)
		let toBool = try assembleUnary(&runtime, .toBool)
		let not = try assembleUnary(&runtime, .not)

		let sum = runCode(&runtime, add, [instance, .int(5)])
		let product = runCode(&runtime, multiply, [instance, instance])
		let isTen = runCode(&runtime, equal, [instance, .int(10)])
		let isLess = runCode(&runtime, less, [instance, .int(11)])
		let joined = runCode(&runtime, concat, [instance, bang])
		let joinedText = resultString(joined, &runtime)
		let negated = runCode(&runtime, negate, [instance])
		let truth = runCode(&runtime, toBool, [instance])
		let opposite = runCode(&runtime, not, [instance])
		#expect(sum == .value(.int(15)))
		#expect(product == .value(.int(100)))
		#expect(isTen == .value(.bool(true)))
		#expect(isLess == .value(.bool(true)))
		#expect(joinedText == "10m!")
		#expect(negated == .value(.int(-10)))
		#expect(truth == .value(.bool(false)))
		#expect(opposite == .value(.bool(true)))
	}

	@Test func anObjectWithoutNumericCannotBeAnOperand() throws {
		var runtime = try makeVMRuntime(.plain)
		let plain = try runtime.defineType(name: "Plain", parents: [.any])
		let instance = makeInstance(&runtime, of: plain)
		let add = try assembleBinary(&runtime, .add)
		let compare = try assembleBinary(&runtime, .numLt)
		let sum = runCode(&runtime, add, [instance, .int(1)])
		let comparison = runCode(&runtime, compare, [.int(1), instance])
		#expect(sum.failure?.code == .methodNotFound)
		#expect(comparison.failure?.code == .methodNotFound)
	}

	@Test func aNumericThatDoesNotReturnANumberIsRejected() throws {
		var runtime = try makeVMRuntime(.plain)
		let weird = try runtime.defineType(name: "Weird", parents: [.any])
		runtime.addMethod("Numeric", to: weird) { inner, _ in inner.nilValue }
		let instance = makeInstance(&runtime, of: weird)
		let add = try assembleBinary(&runtime, .add)
		let outcome = runCode(&runtime, add, [instance, .int(1)])
		#expect(outcome.failure?.code == .invalidOperand)
	}

	@Test func truthOfAnObjectWithoutABoolMethodIsTrue() throws {
		var runtime = try makeVMRuntime(.plain)
		let plain = try runtime.defineType(name: "Plain", parents: [.any])
		let instance = makeInstance(&runtime, of: plain)
		let toBool = try assembleUnary(&runtime, .toBool)
		let outcome = runCode(&runtime, toBool, [instance])
		#expect(outcome == .value(.bool(true)))
	}

	@Test func aBoolMethodThatDoesNotReturnABoolDecidesByTheTruthOfWhatItReturns() throws {
		var runtime = try makeVMRuntime(.plain)
		let one = try runtime.defineType(name: "One", parents: [.any])
		runtime.addMethod("Bool", to: one) { _, _ in Value.int(1) }
		let zero = try runtime.defineType(name: "Zero", parents: [.any])
		runtime.addMethod("Bool", to: zero) { _, _ in Value.int(0) }
		let text = try runtime.defineType(name: "Text", parents: [.any])
		runtime.addMethod("Bool", to: text) { inner, _ in inner.heap.makeStr("x") }
		let toBool = try assembleUnary(&runtime, .toBool)
		for (type, expected) in [(one, true), (zero, false), (text, true)] {
			let instance = makeInstance(&runtime, of: type)
			let outcome = runCode(&runtime, toBool, [instance])
			#expect(outcome == .value(.bool(expected)), "type \(type.raw)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func incrementOfANonNumberAsksForSuccAndPred(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let counter = try runtime.defineType(name: "Counter", parents: [.any])
		runtime.addMethod("succ", to: counter) { _, _ in Value.int(100) }
		runtime.addMethod("pred", to: counter) { _, _ in Value.int(-100) }
		let instance = makeInstance(&runtime, of: counter)
		let incremented = try makeContainer(&runtime, holding: instance)
		let postIncremented = try makeContainer(&runtime, holding: instance)
		let decremented = try makeContainer(&runtime, holding: instance)
		let preInc = try assembleUnary(&runtime, .preInc)
		let postInc = try assembleUnary(&runtime, .postInc)
		let preDec = try assembleUnary(&runtime, .preDec)

		let preIncOutcome = runCode(&runtime, preInc, [incremented])
		let postIncOutcome = runCode(&runtime, postInc, [postIncremented])
		let preDecOutcome = runCode(&runtime, preDec, [decremented])
		let incrementedContent = runtime.heap.decont(incremented)
		let postIncrementedContent = runtime.heap.decont(postIncremented)
		let decrementedContent = runtime.heap.decont(decremented)
		#expect(preIncOutcome == .value(.int(100)))
		#expect(incrementedContent == .int(100))
		#expect(postIncOutcome == .value(instance))
		#expect(postIncrementedContent == .int(100))
		#expect(preDecOutcome == .value(.int(-100)))
		#expect(decrementedContent == .int(-100))
	}

	@Test func incrementOfAnObjectWithoutSuccFails() throws {
		var runtime = try makeVMRuntime(.plain)
		let plain = try runtime.defineType(name: "Plain", parents: [.any])
		let instance = makeInstance(&runtime, of: plain)
		let container = try makeContainer(&runtime, holding: instance)
		let preInc = try assembleUnary(&runtime, .preInc)
		let outcome = runCode(&runtime, preInc, [container])
		let content = runtime.heap.decont(container)
		#expect(outcome.failure?.code == .methodNotFound)
		#expect(content == instance)
	}

	// MARK: Instruction and routine agree

	// The instruction is a shortcut for the routine of the operator: whatever
	// the operands, both have to give the same value or the same failure.
	@Test(arguments: [
		(Opcode.add, "infix:<+>"), (Opcode.sub, "infix:<->"), (Opcode.mul, "infix:<*>"), (Opcode.mod, "infix:<%>"),
	])
	func arithmeticInstructionAgreesWithItsRoutine(opcode: Opcode, routine: String) throws {
		var runtime = try makeVMRuntime(.plain)
		let instruction = try assembleBinary(&runtime, opcode)
		let call = try assembleRoutineCall(&runtime, routine, argumentCount: 2)
		for testCase in arithmeticCases where testCase.opcode == opcode {
			let direct = runCodeKeepingResult(&runtime, instruction, [testCase.lhs, testCase.rhs])
			let routed = runCodeKeepingResult(&runtime, call, [testCase.lhs, testCase.rhs])
			let same = sameResult(direct, routed, runtime)
			let matches = testCase.expected.matches(routed, runtime)
			#expect(same, "\(testCase.testDescription): \(direct) / \(routed)")
			#expect(matches, "\(testCase.testDescription): \(routed)")
		}
	}

	@Test(arguments: [
		(Opcode.numEq, "infix:<==>"), (Opcode.numNe, "infix:<!=>"), (Opcode.numLt, "infix:«<»"),
		(Opcode.numLe, "infix:«<=»"), (Opcode.numGt, "infix:«>»"), (Opcode.numGe, "infix:«>=»"),
	])
	func comparisonInstructionAgreesWithItsRoutine(opcode: Opcode, routine: String) throws {
		var runtime = try makeVMRuntime(.plain)
		let instruction = try assembleBinary(&runtime, opcode)
		let call = try assembleRoutineCall(&runtime, routine, argumentCount: 2)
		for testCase in comparisonCases {
			let direct = runCode(&runtime, instruction, [testCase.lhs, testCase.rhs])
			let routed = runCode(&runtime, call, [testCase.lhs, testCase.rhs])
			let expected = comparisonHolds(opcode, testCase.order)
			#expect(routed == .value(.bool(expected)), "\(routine) \(testCase.testDescription)")
			#expect(direct == routed, "\(routine) \(testCase.testDescription)")
		}
	}

	@Test func negationAndTruthInstructionsAgreeWithTheirRoutines() throws {
		var runtime = try makeVMRuntime(.plain)
		let cases = try makeTruthCases(&runtime)
		let negate = try assembleUnary(&runtime, .neg)
		let negateRoutine = try assembleRoutineCall(&runtime, "prefix:<->", argumentCount: 1)
		let toBool = try assembleUnary(&runtime, .toBool)
		let toBoolRoutine = try assembleRoutineCall(&runtime, "prefix:<?>", argumentCount: 1)
		let not = try assembleUnary(&runtime, .not)
		let notRoutine = try assembleRoutineCall(&runtime, "prefix:<!>", argumentCount: 1)
		for testCase in negationCases {
			let direct = runCodeKeepingResult(&runtime, negate, [testCase.operand])
			let routed = runCodeKeepingResult(&runtime, negateRoutine, [testCase.operand])
			let same = sameResult(direct, routed, runtime)
			#expect(same, "neg \(testCase.testDescription)")
		}
		for (label, value, _) in cases {
			let truthDirect = runCode(&runtime, toBool, [value])
			let truthRouted = runCode(&runtime, toBoolRoutine, [value])
			let notDirect = runCode(&runtime, not, [value])
			let notRouted = runCode(&runtime, notRoutine, [value])
			#expect(truthDirect == truthRouted, "\(label)")
			#expect(notDirect == notRouted, "\(label)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func concatInstructionAgreesWithItsRoutine(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let instruction = try assembleBinary(&runtime, .concat)
		let call = try assembleRoutineCall(&runtime, "infix:<~>", argumentCount: 2)
		let lhs = rootedString(&runtime, "left ")
		let rhs = rootedString(&runtime, "right")
		let direct = runCode(&runtime, instruction, [lhs, rhs])
		let directText = resultString(direct, &runtime)
		let routed = runCode(&runtime, call, [lhs, rhs])
		let routedText = resultString(routed, &runtime)
		#expect(directText == "left right")
		#expect(routedText == "left right")
	}
}

// Two outcomes are the same when they return the same value (big integers by
// their digits) or fail in the same way.
private func sameResult(_ first: RunOutcome, _ second: RunOutcome, _ runtime: borrowing Runtime) -> Bool {
	switch (first, second) {
	case (.value(let left), .value(let right)):
		if runtime.isFailure(left) || runtime.isFailure(right) {
			guard runtime.isFailure(left) && runtime.isFailure(right) else {
				return false
			}
			let leftName = runtime.typeName(of: runtime.heap.field(left.ref, FailureLayout.exception))
			let rightName = runtime.typeName(of: runtime.heap.field(right.ref, FailureLayout.exception))
			return leftName == rightName
		}
		if runtime.heap.isBigInt(left) || runtime.heap.isBigInt(right) {
			return runtime.heap.isBigInt(left) && runtime.heap.isBigInt(right)
				&& runtime.heap.intDecimalString(left) == runtime.heap.intDecimalString(right)
		}
		return left == right
	case (.fault(let left), .fault(let right)):
		return left.code == right.code
	default:
		return false
	}
}
