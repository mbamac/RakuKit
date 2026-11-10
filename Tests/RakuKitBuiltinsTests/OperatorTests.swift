// Numeric and string operators without an instruction of their own, the
// truth methods and operators, and the successor and predecessor of strings
// and booleans.
//
// Expected values come from running the language, not from the code under
// test; scripts/vectors/builtins-vectors.raku reproduces them.

import RakuKitCore
import Testing

// MARK: Data

private let shiftLeft = "infix:«+<»"
private let shiftRight = "infix:«+>»"

let bitwiseCases: [RoutineCase] = [
	RoutineCase("infix:<+|>", [.int(4), .int(1)], .int(5)),
	RoutineCase("infix:<+|>", [.text("12"), .text("3")], .int(15)),
	RoutineCase("infix:<+|>", [.num(5.7), .int(0)], .int(5)),
	RoutineCase("infix:<+|>", [.num(.infinity), .int(1)], .faultMessage(.invalidOperand, "Cannot convert Inf to Int")),
	RoutineCase("infix:<+|>", [.num(-Double.infinity), .int(1)], .faultMessage(.invalidOperand, "Cannot convert -Inf to Int")),
	RoutineCase("infix:<+|>", [.num(.nan), .int(1)], .faultMessage(.invalidOperand, "Cannot convert NaN to Int")),
	RoutineCase("infix:<+|>", [.num(1e19), .int(0)], .fault(.integerOverflow)),
	RoutineCase("infix:<+&>", [.int(7), .int(-2)], .int(6)),
	RoutineCase("infix:<+&>", [.int(-5), .int(3)], .int(3)),
	RoutineCase("infix:<+&>", [.num(-5.7), .int(-1)], .int(-5)),
	RoutineCase("infix:<+^>", [.int(15), .int(8)], .int(7)),
	RoutineCase("infix:<+^>", [.int(5), .int(5)], .int(0)),
	RoutineCase("infix:<+^>", [.int(-1), .int(1)], .int(-2)),
	RoutineCase("prefix:<+^>", [.int(1)], .int(-2)),
	RoutineCase("prefix:<+^>", [.int(0)], .int(-1)),
	RoutineCase("prefix:<+^>", [.int(-2)], .int(1)),
]

let shiftCases: [RoutineCase] = [
	RoutineCase(shiftRight, [.int(20), .int(1)], .int(10)),
	RoutineCase(shiftRight, [.int(-20), .int(1)], .int(-10)),
	RoutineCase(shiftRight, [.int(-1), .int(1)], .int(-1)),
	RoutineCase(shiftRight, [.int(-1), .int(10)], .int(-1)),
	RoutineCase(shiftRight, [.int(-1), .int(100)], .int(-1)),
	RoutineCase(shiftRight, [.int(5), .int(100)], .int(0)),
	// A negative count shifts the other way.
	RoutineCase(shiftRight, [.int(3), .int(-2)], .int(12)),
	RoutineCase(shiftLeft, [.int(5), .int(1)], .int(10)),
	RoutineCase(shiftLeft, [.int(1), .int(-1)], .int(0)),
	RoutineCase(shiftLeft, [.int(0), .int(100)], .int(0)),
	RoutineCase(shiftLeft, [.int(1), .int(62)], .int(4_611_686_018_427_387_904)),
	RoutineCase(shiftLeft, [.int(-1), .int(63)], .int(Int64.min)),
	// The language continues with a big integer where 64 bits end.
	RoutineCase(shiftLeft, [.int(1), .int(63)], .fault(.integerOverflow)),
	RoutineCase(shiftLeft, [.int(1), .int(70)], .fault(.integerOverflow)),
]

let powerCases: [RoutineCase] = [
	RoutineCase("infix:<**>", [.int(2), .int(3)], .int(8)),
	RoutineCase("infix:<**>", [.int(5), .int(0)], .int(1)),
	RoutineCase("infix:<**>", [.int(0), .int(0)], .int(1)),
	RoutineCase("infix:<**>", [.int(7), .int(1)], .int(7)),
	RoutineCase("infix:<**>", [.int(1), .int(100)], .int(1)),
	RoutineCase("infix:<**>", [.int(-2), .int(3)], .int(-8)),
	RoutineCase("infix:<**>", [.text("2"), .text("3")], .int(8)),
	RoutineCase("infix:<**>", [.int(2), .int(62)], .int(4_611_686_018_427_387_904)),
	RoutineCase("infix:<**>", [.int(-2), .int(63)], .int(Int64.min)),
	// The language continues with a big integer where 64 bits end.
	RoutineCase("infix:<**>", [.int(2), .int(63)], .fault(.integerOverflow)),
	RoutineCase("infix:<**>", [.int(2), .int(100)], .fault(.integerOverflow)),
	// A negative exponent gives a Rat in the language.
	RoutineCase("infix:<**>", [.int(2), .int(-2)], .fault(.unsupported)),
	RoutineCase("infix:<**>", [.int(1), .int(-1)], .fault(.unsupported)),
	RoutineCase("infix:<**>", [.int(0), .int(-1)], .fault(.unsupported)),
	// A Num operand gives a Num.
	RoutineCase("infix:<**>", [.num(2), .int(3)], .num(8)),
	RoutineCase("infix:<**>", [.int(2), .num(3)], .num(8)),
	RoutineCase("infix:<**>", [.num(2), .int(63)], .num(9_223_372_036_854_775_808)),
]

let divisionCases: [RoutineCase] = [
	RoutineCase("infix:<div>", [.int(7), .int(2)], .int(3)),
	RoutineCase("infix:<div>", [.int(-7), .int(2)], .int(-4)),
	RoutineCase("infix:<div>", [.int(7), .int(-2)], .int(-4)),
	RoutineCase("infix:<div>", [.int(-7), .int(-2)], .int(3)),
	RoutineCase("infix:<div>", [.int(6), .int(3)], .int(2)),
	RoutineCase("infix:<div>", [.int(-6), .int(3)], .int(-2)),
	RoutineCase("infix:<div>", [.int(0), .int(5)], .int(0)),
	RoutineCase("infix:<div>", [.text("7"), .int(2)], .int(3)),
	RoutineCase("infix:<div>", [.num(7), .int(2)], .int(3)),
	RoutineCase("infix:<div>", [.int(Int64.max), .int(-1)], .int(-Int64.max)),
	RoutineCase("infix:<div>", [.int(Int64.min), .int(-1)], .fault(.integerOverflow)),
	RoutineCase("infix:<div>", [.int(7), .int(0)], .faultMessage(.divisionByZero, "Attempt to divide 7 by zero using div")),
	RoutineCase("infix:<mod>", [.int(7), .int(3)], .int(1)),
	RoutineCase("infix:<mod>", [.int(-7), .int(3)], .int(2)),
	RoutineCase("infix:<mod>", [.int(7), .int(-3)], .int(-2)),
	RoutineCase("infix:<mod>", [.int(-7), .int(-3)], .int(-1)),
	RoutineCase("infix:<mod>", [.int(25), .int(13)], .int(12)),
	RoutineCase("infix:<mod>", [.int(Int64.min), .int(-1)], .int(0)),
	RoutineCase("infix:<mod>", [.num(5.5), .int(2)], .num(1.5)),
	// The language reports a remainder by zero as a division by zero.
	RoutineCase("infix:<mod>", [.int(7), .int(0)], .faultMessage(.divisionByZero, "Attempt to divide 7 by zero using div")),
]

let absCases: [RoutineCase] = [
	RoutineCase("abs", [.int(-14)], .int(14)),
	RoutineCase("abs", [.int(14)], .int(14)),
	RoutineCase("abs", [.int(0)], .int(0)),
	RoutineCase("abs", [.num(-2.5)], .num(2.5)),
	RoutineCase("abs", [.num(-0.0)], .num(0)),
	RoutineCase("abs", [.text("-3")], .int(3)),
	RoutineCase("abs", [.int(Int64.min)], .fault(.integerOverflow)),
]

let numericPrefixCases: [RoutineCase] = [
	RoutineCase("prefix:<+>", [.text("0x0a")], .int(10)),
	RoutineCase("prefix:<+>", [.text(" 12 ")], .int(12)),
	RoutineCase("prefix:<+>", [.text("1e3")], .num(1000)),
	RoutineCase("prefix:<+>", [.int(5)], .int(5)),
	RoutineCase("prefix:<+>", [.num(2.5)], .num(2.5)),
	RoutineCase("prefix:<+>", [.bool(true)], .int(1)),
	RoutineCase("prefix:<+>", [.bool(false)], .int(0)),
	RoutineCase("prefix:<+>", [.text("abc")], .fault(.invalidOperand)),
]

let stringifyingPrefixCases: [RoutineCase] = [
	RoutineCase("prefix:<~>", [.int(42)], .text("42")),
	RoutineCase("prefix:<~>", [.int(-7)], .text("-7")),
	RoutineCase("prefix:<~>", [.text("abc")], .text("abc")),
	RoutineCase("prefix:<~>", [.text("")], .text("")),
	RoutineCase("prefix:<~>", [.bool(true)], .text("True")),
	RoutineCase("prefix:<~>", [.num(1.5)], .text("1.5")),
	RoutineCase("prefix:<~>", [.num(-0.0)], .text("-0")),
	RoutineCase("prefix:<~>", [.num(1e16)], .text("1e+16")),
]

let stringComparisonCases: [RoutineCase] = [
	RoutineCase("infix:<eq>", [.text("abc"), .text("abc")], .bool(true)),
	RoutineCase("infix:<eq>", [.text("abc"), .text("abd")], .bool(false)),
	RoutineCase("infix:<eq>", [.text(""), .text("")], .bool(true)),
	// Canonically equivalent strings are equal.
	RoutineCase("infix:<eq>", [.text("e\u{301}"), .text("\u{E9}")], .bool(true)),
	// Other types are compared by their text.
	RoutineCase("infix:<eq>", [.bool(true), .text("True")], .bool(true)),
	RoutineCase("infix:<eq>", [.num(1.5), .text("1.5")], .bool(true)),
	RoutineCase("infix:<ne>", [.text("a"), .text("a")], .bool(false)),
	RoutineCase("infix:<ne>", [.text("a"), .text("b")], .bool(true)),
	RoutineCase("infix:<lt>", [.text("a"), .text("ab")], .bool(true)),
	RoutineCase("infix:<lt>", [.text(""), .text("a")], .bool(true)),
	RoutineCase("infix:<lt>", [.text("Z"), .text("a")], .bool(true)),
	RoutineCase("infix:<lt>", [.text("a"), .text("B")], .bool(false)),
	RoutineCase("infix:<lt>", [.text("a"), .text("a")], .bool(false)),
	// Strings compare by text, not by value.
	RoutineCase("infix:<lt>", [.text("10"), .text("9")], .bool(true)),
	RoutineCase("infix:<lt>", [.int(10), .int(9)], .bool(true)),
	RoutineCase("infix:<le>", [.text("a"), .text("a")], .bool(true)),
	RoutineCase("infix:<le>", [.text("b"), .text("a")], .bool(false)),
	RoutineCase("infix:<gt>", [.text("\u{E9}"), .text("f")], .bool(true)),
	RoutineCase("infix:<gt>", [.text("b"), .text("a")], .bool(true)),
	RoutineCase("infix:<gt>", [.text("a"), .text("a")], .bool(false)),
	RoutineCase("infix:<ge>", [.text("b"), .text("a")], .bool(true)),
	RoutineCase("infix:<ge>", [.text("a"), .text("a")], .bool(true)),
	RoutineCase("infix:<ge>", [.text("a"), .text("b")], .bool(false)),
]

/// A value and its truth.
struct TruthCase: Sendable, CustomTestStringConvertible {
	let operand: Operand
	let truth: Bool

	init(_ operand: Operand, _ truth: Bool) {
		self.operand = operand
		self.truth = truth
	}

	var testDescription: String { "\(operand.testDescription) is \(truth)" }
}

let truthCases: [TruthCase] = [
	TruthCase(.int(0), false),
	TruthCase(.int(1), true),
	TruthCase(.int(-1), true),
	TruthCase(.num(0), false),
	TruthCase(.num(-0.0), false),
	TruthCase(.num(0.5), true),
	TruthCase(.num(.nan), true),
	TruthCase(.num(.infinity), true),
	TruthCase(.bool(true), true),
	TruthCase(.bool(false), false),
	TruthCase(.text(""), false),
	TruthCase(.text("0"), true),
	TruthCase(.text(" "), true),
	TruthCase(.text("0.0"), true),
	TruthCase(.text("00"), true),
	TruthCase(.text("False"), true),
	TruthCase(.nilValue, false),
	TruthCase(.typeObject("Mu"), false),
	TruthCase(.typeObject("Any"), false),
	TruthCase(.typeObject("Int"), false),
	TruthCase(.typeObject("Str"), false),
]

/// A string and its successor and predecessor; a predecessor of `nil` means
/// that stepping back runs out of range.
struct StepCase: Sendable, CustomTestStringConvertible {
	let source: String
	let successor: String
	let predecessor: String?

	init(_ source: String, _ successor: String, _ predecessor: String?) {
		self.source = source
		self.successor = successor
		self.predecessor = predecessor
	}

	var testDescription: String { source.debugDescription }
}

/// Only the part before the first dot steps; its last character has to be a
/// letter or digit of ASCII, otherwise the string stays as it is.
let stepCases: [StepCase] = [
	StepCase("a", "b", nil),
	StepCase("z", "aa", "y"),
	StepCase("az", "ba", "ay"),
	StepCase("zz", "aaa", "zy"),
	StepCase("Zz", "AAa", "Zy"),
	StepCase("Az", "Ba", "Ay"),
	StepCase("zZ", "aaA", "zY"),
	StepCase("A", "B", nil),
	StepCase("Z", "AA", "Y"),
	StepCase("0", "1", nil),
	StepCase("9", "10", "8"),
	StepCase("99", "100", "98"),
	StepCase("a0", "a1", nil),
	StepCase("a9", "b0", "a8"),
	StepCase("z9", "aa0", "z8"),
	StepCase("A9", "B0", "A8"),
	StepCase("aZ9", "bA0", "aZ8"),
	StepCase("Zz9", "AAa0", "Zz8"),
	StepCase("-9", "-10", "-8"),
	StepCase("x-1", "x-2", "x-0"),
	StepCase("a-z", "a-aa", "a-y"),
	StepCase("foo.txt", "fop.txt", "fon.txt"),
	StepCase("ab.cd", "ac.cd", "aa.cd"),
	StepCase("99.9", "100.9", "98.9"),
	StepCase("Zz.9", "AAa.9", "Zy.9"),
	StepCase("a.b.c", "b.b.c", nil),
	// A last character that does not step leaves the string alone.
	StepCase("a-", "a-", "a-"),
	StepCase("...9", "...9", "...9"),
	StepCase("", "", ""),
	StepCase(" ", " ", " "),
]

// MARK: Tests

struct OperatorTests {
	@Test("bitwise operators", arguments: bitwiseCases)
	func bitwiseOperators(_ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, .plain)
	}

	@Test("shifts", arguments: shiftCases)
	func shifts(_ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, .plain)
	}

	@Test("exponentiation", arguments: powerCases)
	func exponentiation(_ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, .plain)
	}

	@Test("integer division and remainder", arguments: divisionCases)
	func integerDivision(_ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, .plain)
	}

	@Test("abs", arguments: absCases)
	func absoluteValue(_ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, .plain)
	}

	@Test("numeric prefix", arguments: HeapMode.allCases, numericPrefixCases)
	func numericPrefix(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("stringifying prefix", arguments: HeapMode.allCases, stringifyingPrefixCases)
	func stringifyingPrefix(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("string comparisons", arguments: HeapMode.allCases, stringComparisonCases)
	func stringComparisons(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("stringifying a type object gives an empty string and a warning", arguments: HeapMode.allCases)
	func stringifyingTypeObject(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let reply = try callRoutine(&runtime, "prefix:<~>", [.typeObject("Str")])
		#expect(reply.matches(.text("")), "got \(reply)")
		let errors = sink.standardError
		#expect(errors.hasPrefix(undefinedStringWarning("Str")))
	}

	@Test("a numeric prefix on Nil is zero with a warning", arguments: HeapMode.allCases)
	func numericPrefixOfNil(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let reply = try callRoutine(&runtime, "prefix:<+>", [.nilValue])
		#expect(reply.matches(.int(0)), "got \(reply)")
		let errors = sink.standardError
		#expect(errors.hasPrefix("Use of Nil in numeric context\n"))
	}

	@Test("operators read the content of a container", arguments: HeapMode.allCases)
	func operatorsReadContainers(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let text = rootedText(&runtime, "0x0a")
		let container = try makeContainer(&runtime, holding: text)
		let plus = try callRoutine(&runtime, "prefix:<+>", values: [container])
		let tilde = try callRoutine(&runtime, "prefix:<~>", values: [container])
		let equal = try callRoutine(&runtime, "infix:<eq>", values: [container, text])
		#expect(plus.matches(.int(10)), "got \(plus)")
		#expect(tilde.matches(.text("0x0a")), "got \(tilde)")
		#expect(equal.matches(.bool(true)), "got \(equal)")
	}

	// MARK: Truth

	@Test(".Bool is the truth of a value", arguments: HeapMode.allCases, truthCases)
	func boolMethodIsTheTruth(_ mode: HeapMode, _ truthCase: TruthCase) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let reply = callMethodNamed(&runtime, "Bool", on: truthCase.operand)
		#expect(reply.matches(.bool(truthCase.truth)), "\(truthCase.testDescription); got \(reply)")
	}

	@Test("so is the truth of a value", arguments: HeapMode.allCases, truthCases)
	func soIsTheTruth(_ mode: HeapMode, _ truthCase: TruthCase) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let reply = try callRoutine(&runtime, "prefix:<so>", [truthCase.operand])
		#expect(reply.matches(.bool(truthCase.truth)), "\(truthCase.testDescription); got \(reply)")
	}

	@Test("not is the opposite of the truth of a value", arguments: HeapMode.allCases, truthCases)
	func notIsTheOppositeTruth(_ mode: HeapMode, _ truthCase: TruthCase) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let reply = try callRoutine(&runtime, "prefix:<not>", [truthCase.operand])
		#expect(reply.matches(.bool(!truthCase.truth)), "\(truthCase.testDescription); got \(reply)")
	}

	@Test("so and not look at the content of a container", arguments: HeapMode.allCases)
	func truthOperatorsReadContainers(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let zeroBox = try makeContainer(&runtime, holding: .int(0))
		let text = rootedText(&runtime, "x")
		let textBox = try makeContainer(&runtime, holding: text)
		let soZero = try callRoutine(&runtime, "prefix:<so>", values: [zeroBox])
		let soText = try callRoutine(&runtime, "prefix:<so>", values: [textBox])
		let notZero = try callRoutine(&runtime, "prefix:<not>", values: [zeroBox])
		#expect(soZero.matches(.bool(false)), "got \(soZero)")
		#expect(soText.matches(.bool(true)), "got \(soText)")
		#expect(notZero.matches(.bool(true)), "got \(notZero)")
	}

	@Test("a defined object is true", arguments: HeapMode.allCases)
	func definedObjectIsTrue(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let type = try runtime.defineType(name: "Counter", parents: [.any])
		let instance = makeInstance(&runtime, of: type)
		let reply = callMethodNamed(&runtime, "Bool", on: instance)
		#expect(reply.matches(.bool(true)), "got \(reply)")
	}

	// MARK: Succession

	@Test("Str.succ steps the last letter or digit of the part before a dot", arguments: HeapMode.allCases, stepCases)
	func strSuccessor(_ mode: HeapMode, _ stepCase: StepCase) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let source = rootedText(&runtime, stepCase.source)
		let reply = callMethodNamed(&runtime, "succ", on: source)
		#expect(reply.matches(.text(stepCase.successor)), "succ of \(stepCase.testDescription); got \(reply)")
	}

	@Test("Str.pred steps back, and fails where nothing precedes", arguments: HeapMode.allCases, stepCases)
	func strPredecessor(_ mode: HeapMode, _ stepCase: StepCase) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let source = rootedText(&runtime, stepCase.source)
		let reply = callMethodNamed(&runtime, "pred", on: source)
		let expected: Expected
		if let previous = stepCase.predecessor {
			expected = .text(previous)
		} else {
			expected = .faultMessage(.invalidOperand, "Decrement out of range")
		}
		#expect(reply.matches(expected), "pred of \(stepCase.testDescription); got \(reply)")
	}

	@Test("Bool.succ is True and Bool.pred is False", arguments: HeapMode.allCases)
	func boolSuccessionSaturates(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let falseSucc = callMethodNamed(&runtime, "succ", on: Value.bool(false))
		let trueSucc = callMethodNamed(&runtime, "succ", on: Value.bool(true))
		let falsePred = callMethodNamed(&runtime, "pred", on: Value.bool(false))
		let truePred = callMethodNamed(&runtime, "pred", on: Value.bool(true))
		#expect(falseSucc.matches(.bool(true)), "got \(falseSucc)")
		#expect(trueSucc.matches(.bool(true)), "got \(trueSucc)")
		#expect(falsePred.matches(.bool(false)), "got \(falsePred)")
		#expect(truePred.matches(.bool(false)), "got \(truePred)")
	}
}
