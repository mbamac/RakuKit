// The routines behind the operators of the first operator stage, called by
// name on the built-ins alone: the numeric routines, `%%`, the boolean bit
// operators, `min` and `max`, `before` and `after`, `=~=`, the operators that
// the language lets be called with no argument or with one, and the boolean
// operators called as routines. Every case also runs in the mode that
// collects before each allocation.
//
// Expected values come from running the language, not from the code under
// test; the programs of Tests/RakuKitTests/OperatorProgramTests.swift show
// the same values through the whole interpreter.

import RakuKitCore
import Testing

// MARK: Data

private let infinity = Double.infinity

let numericRoutineCases: [RoutineCase] = [
	RoutineCase("floor", [.num(3.7)], .int(3)),
	RoutineCase("floor", [.num(-3.7)], .int(-4)),
	RoutineCase("floor", [.int(7)], .int(7)),
	RoutineCase("floor", [.num(infinity)], .num(infinity)),
	RoutineCase("floor", [.num(.nan)], .nan),
	RoutineCase("ceiling", [.num(3.2)], .int(4)),
	RoutineCase("ceiling", [.num(-3.2)], .int(-3)),
	RoutineCase("ceiling", [.num(-infinity)], .num(-infinity)),
	RoutineCase("truncate", [.num(3.7)], .int(3)),
	RoutineCase("truncate", [.num(-3.7)], .int(-3)),
	// The language gives an Int of any size, so a double beyond 64 bits becomes a big integer.
	RoutineCase("truncate", [.num(1e30)], .bigInt("1000000000000000019884624838656")),
	RoutineCase("floor", [.num(1e30)], .bigInt("1000000000000000019884624838656")),
	// A half goes to the greater neighbour.
	RoutineCase("round", [.num(2.5)], .int(3)),
	RoutineCase("round", [.num(-2.5)], .int(-2)),
	RoutineCase("round", [.num(0.5)], .int(1)),
	RoutineCase("round", [.num(1.5)], .int(2)),
	RoutineCase("round", [.num(-1.5)], .int(-1)),
	RoutineCase("round", [.num(-0.5)], .int(0)),
	RoutineCase("round", [.num(2.4)], .int(2)),
	RoutineCase("sqrt", [.int(4)], .num(2)),
	RoutineCase("sqrt", [.int(2)], .num(1.4142135623730951)),
	RoutineCase("sqrt", [.int(-1)], .nan),
	RoutineCase("sqrt", [.int(0)], .num(0)),
	RoutineCase("sqrt", [.num(infinity)], .num(infinity)),
	RoutineCase("sign", [.int(5)], .int(1)),
	RoutineCase("sign", [.int(-5)], .int(-1)),
	RoutineCase("sign", [.int(0)], .int(0)),
	RoutineCase("sign", [.num(-0.5)], .int(-1)),
	RoutineCase("sign", [.num(infinity)], .int(1)),
	RoutineCase("sign", [.num(.nan)], .nan),
	RoutineCase("exp", [.int(0)], .num(1)),
	RoutineCase("exp", [.int(1)], .num(2.718281828459045)),
	RoutineCase("exp", [.int(2), .int(3)], .int(9)),
	RoutineCase("exp", [.int(2), .int(10)], .int(100)),
	RoutineCase("log", [.int(8), .int(2)], .num(3)),
	RoutineCase("log", [.int(100), .int(10)], .num(2)),
	// A logarithm with a base is a quotient of two logarithms and is not always exact.
	RoutineCase("log", [.int(1000), .int(10)], .num(2.9999999999999996)),
	RoutineCase("log", [.int(1)], .num(0)),
	RoutineCase("log", [.int(0)], .num(-infinity)),
	RoutineCase("log", [.int(-1)], .nan),
	RoutineCase("tc", [.text("hello world")], .text("Hello world")),
	RoutineCase("tc", [.text("ǆ")], .text("ǅ")),
	RoutineCase("tc", [.text("ß")], .text("Ss")),
	RoutineCase("tc", [.text("")], .text("")),
]

let divisibleCases: [RoutineCase] = [
	RoutineCase("infix:<%%>", [.int(9), .int(3)], .bool(true)),
	RoutineCase("infix:<%%>", [.int(10), .int(3)], .bool(false)),
	RoutineCase("infix:<%%>", [.int(-9), .int(3)], .bool(true)),
	RoutineCase("infix:<%%>", [.int(9), .int(-3)], .bool(true)),
	RoutineCase("infix:<%%>", [.int(0), .int(5)], .bool(true)),
	RoutineCase("infix:<%%>", [.num(1.5), .num(0.5)], .bool(true)),
	RoutineCase("infix:<%%>", [.num(1.5), .num(0.4)], .bool(false)),
	RoutineCase("infix:<%%>", [.integer("100000000000000000000"), .int(10)], .bool(true)),
	RoutineCase("infix:<%%>", [.integer("100000000000000000001"), .int(10)], .bool(false)),
	// With one argument the answer is True, as it is for the other comparison operators.
	RoutineCase("infix:<%%>", [.int(5)], .bool(true)),
	// A zero divisor is a Failure that names the operator and the dividend.
	RoutineCase(
		"infix:<%%>", [.int(9), .int(0)],
		.failureMessage("X::Numeric::DivideByZero", "Attempt to divide 9 by zero using infix:<%%>")),
	RoutineCase(
		"infix:<%%>", [.num(5.5), .int(0)], .failureOf("X::Numeric::DivideByZero")),
]

let booleanBitCases: [RoutineCase] = [
	RoutineCase("infix:<?|>", [.int(1), .int(0)], .bool(true)),
	RoutineCase("infix:<?|>", [.int(0), .int(0)], .bool(false)),
	RoutineCase("infix:<?|>", [], .bool(false)),
	RoutineCase("infix:<?|>", [.int(5)], .bool(true)),
	RoutineCase("infix:<?&>", [.int(1), .int(0)], .bool(false)),
	RoutineCase("infix:<?&>", [.int(1), .int(2)], .bool(true)),
	RoutineCase("infix:<?&>", [], .bool(true)),
	RoutineCase("infix:<?&>", [.int(0)], .bool(false)),
	RoutineCase("infix:<?^>", [.int(1), .int(1)], .bool(false)),
	RoutineCase("infix:<?^>", [.int(1), .int(0)], .bool(true)),
	RoutineCase("infix:<?^>", [.int(0), .int(0)], .bool(false)),
	RoutineCase("infix:<?^>", [], .bool(false)),
	RoutineCase("infix:<?^>", [.text("a")], .bool(true)),
	RoutineCase("prefix:<?^>", [.int(5)], .bool(false)),
	RoutineCase("prefix:<?^>", [.int(0)], .bool(true)),
	RoutineCase("prefix:<?^>", [.text("a")], .bool(false)),
]

let minMaxCases: [RoutineCase] = [
	RoutineCase("infix:<min>", [.int(3), .int(5)], .int(3)),
	RoutineCase("infix:<min>", [.int(5), .int(3)], .int(3)),
	RoutineCase("infix:<min>", [.int(3), .int(1), .int(2)], .int(1)),
	RoutineCase("infix:<min>", [.int(7)], .int(7)),
	RoutineCase("infix:<min>", [], .num(infinity)),
	RoutineCase("infix:<max>", [.int(3), .int(5)], .int(5)),
	RoutineCase("infix:<max>", [.text("a"), .text("b")], .text("b")),
	RoutineCase("infix:<max>", [.int(3), .int(1), .int(2)], .int(3)),
	RoutineCase("infix:<max>", [], .num(-infinity)),
	RoutineCase("min", [.int(3), .int(1), .int(2)], .int(1)),
	RoutineCase("min", [.int(5)], .int(5)),
	RoutineCase("min", [], .num(infinity)),
	RoutineCase("max", [.text("a"), .text("c"), .text("b")], .text("c")),
	RoutineCase("max", [], .num(-infinity)),
]

let fewArgumentCases: [RoutineCase] = [
	RoutineCase("infix:<before>", [.int(1), .int(2)], .bool(true)),
	RoutineCase("infix:<before>", [.int(2), .int(1)], .bool(false)),
	RoutineCase("infix:<before>", [.int(1), .int(1)], .bool(false)),
	RoutineCase("infix:<before>", [], .bool(true)),
	RoutineCase("infix:<before>", [.int(1)], .bool(true)),
	RoutineCase("infix:<after>", [.text("b"), .text("a")], .bool(true)),
	RoutineCase("infix:<after>", [.text("a"), .text("b")], .bool(false)),
	RoutineCase("infix:<after>", [], .bool(true)),
	RoutineCase("infix:<after>", [.text("x")], .bool(true)),
	RoutineCase("infix:<===>", [], .bool(true)),
	RoutineCase("infix:<===>", [.int(1)], .bool(true)),
	RoutineCase("infix:<==>", [], .bool(true)),
	RoutineCase("infix:<==>", [.int(5)], .bool(true)),
	RoutineCase("infix:<!=>", [], .bool(true)),
	RoutineCase("infix:<!=>", [.int(5)], .bool(true)),
	RoutineCase("infix:<->", [], .int(0)),
	RoutineCase("infix:<->", [.int(42)], .int(42)),
	RoutineCase("infix:<->", [.int(5), .int(3)], .int(2)),
]

let approximateCases: [RoutineCase] = [
	RoutineCase("infix:<=~=>", [.int(1), .int(1)], .bool(true)),
	RoutineCase("infix:<=~=>", [.int(1), .num(1.1)], .bool(false)),
	RoutineCase("infix:<=~=>", [.num(0.1 + 0.2), .num(0.3)], .bool(true)),
	RoutineCase("infix:<=~=>", [.num(infinity), .num(infinity)], .bool(true)),
	RoutineCase("infix:<=~=>", [.num(infinity), .int(1)], .bool(false)),
	RoutineCase("infix:<=~=>", [.num(-infinity), .num(-infinity)], .bool(true)),
	RoutineCase("infix:<=~=>", [.int(0), .int(0)], .bool(true)),
]

let logicalRoutineCases: [RoutineCase] = [
	RoutineCase("infix:<&&>", [.int(1), .int(2)], .int(2)),
	RoutineCase("infix:<&&>", [.int(0), .int(2)], .int(0)),
	RoutineCase("infix:<&&>", [.int(1), .int(0), .int(3)], .int(0)),
	RoutineCase("infix:<&&>", [.int(1), .int(2), .int(3)], .int(3)),
	RoutineCase("infix:<&&>", [.int(5)], .int(5)),
	RoutineCase("infix:<&&>", [], .bool(true)),
	RoutineCase("infix:<||>", [.int(0), .int(3)], .int(3)),
	RoutineCase("infix:<||>", [.int(4), .int(3)], .int(4)),
	RoutineCase("infix:<||>", [.int(0), .int(0), .int(7)], .int(7)),
	RoutineCase("infix:<||>", [.int(0)], .int(0)),
	RoutineCase("infix:<||>", [], .bool(false)),
	RoutineCase("infix:<//>", [.typeObject("Any"), .int(4)], .int(4)),
	RoutineCase("infix:<//>", [.int(0), .int(4)], .int(0)),
	RoutineCase("infix:<//>", [.typeObject("Any"), .typeObject("Any"), .int(9)], .int(9)),
	RoutineCase("infix:<//>", [.int(0)], .int(0)),
	RoutineCase("infix:<and>", [.int(0), .int(5)], .int(0)),
	RoutineCase("infix:<and>", [.int(1), .int(5)], .int(5)),
	RoutineCase("infix:<and>", [], .bool(true)),
	RoutineCase("infix:<or>", [.int(0), .int(5)], .int(5)),
	RoutineCase("infix:<or>", [.int(2), .int(5)], .int(2)),
	RoutineCase("infix:<or>", [], .bool(false)),
	RoutineCase("infix:<^^>", [.int(1), .int(0)], .int(1)),
	RoutineCase("infix:<^^>", [.int(0), .int(0)], .int(0)),
	RoutineCase("infix:<^^>", [.int(5)], .int(5)),
	RoutineCase("infix:<^^>", [], .bool(false)),
	RoutineCase("infix:<xor>", [.int(0), .int(7)], .int(7)),
	RoutineCase("infix:<xor>", [.int(0)], .int(0)),
	RoutineCase("infix:<xor>", [], .bool(false)),
	RoutineCase("not", [.int(0)], .bool(true)),
	RoutineCase("not", [.int(1)], .bool(false)),
	RoutineCase("not", [.text("a")], .bool(false)),
	RoutineCase("so", [.text("a")], .bool(true)),
	RoutineCase("so", [.int(0)], .bool(false)),
	RoutineCase("so", [.typeObject("Any")], .bool(false)),
]

// MARK: Tests

struct OperatorRoutineTests {
	@Test("floor, ceiling, round, truncate, sqrt, sign, exp, log and tc", arguments: HeapMode.allCases, numericRoutineCases)
	func numericRoutines(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("divisibility", arguments: HeapMode.allCases, divisibleCases)
	func divisibility(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("the boolean bit operators", arguments: HeapMode.allCases, booleanBitCases)
	func booleanBits(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("min and max", arguments: HeapMode.allCases, minMaxCases)
	func minMax(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("comparison operators with no argument or one", arguments: HeapMode.allCases, fewArgumentCases)
	func fewArguments(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("approximate equality", arguments: HeapMode.allCases, approximateCases)
	func approximate(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("the logical operators as routines", arguments: HeapMode.allCases, logicalRoutineCases)
	func logicalRoutines(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}
}
