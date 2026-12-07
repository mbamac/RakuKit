// Tests of what compiled programs do: source is compiled and run, and the
// value of its last statement, the calls it made and the errors it raised
// are compared with what the language prescribes. Every test that does not
// depend on the heap runs in both heap modes.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

/// A program and the value of its last statement.
struct ValueCase: Sendable, CustomTestStringConvertible {
	let source: String
	let expected: ShownValue

	init(_ source: String, _ expected: ShownValue) {
		self.source = source
		self.expected = expected
	}

	var testDescription: String {
		source.debugDescription
	}
}

/// A program, the value of its last statement and the operands the probe
/// routine saw, in order.
struct ProbeCase: Sendable, CustomTestStringConvertible {
	let source: String
	let expected: ShownValue
	let probes: [ShownValue]

	init(_ source: String, _ expected: ShownValue, probes: [ShownValue]) {
		self.source = source
		self.expected = expected
		self.probes = probes
	}

	var testDescription: String {
		source.debugDescription
	}
}

/// Runs a value case and expects its value.
func expectValue(_ testCase: ValueCase, _ mode: HeapMode, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let run = try runProgram(testCase.source, mode)
	#expect(run.value == testCase.expected, "\(testCase.source.debugDescription): expected \(testCase.expected), got \(run.summary)", sourceLocation: sourceLocation)
}

/// Runs a probe case and expects its value and the operands it evaluated.
func expectProbes(_ testCase: ProbeCase, _ mode: HeapMode, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let run = try runProgram(testCase.source, mode)
	#expect(run.value == testCase.expected, "\(testCase.source.debugDescription): expected \(testCase.expected), got \(run.summary)", sourceLocation: sourceLocation)
	#expect(run.probes == testCase.probes, "\(testCase.source.debugDescription): operands evaluated", sourceLocation: sourceLocation)
}

// MARK: Arithmetic and precedence

@Suite("Compiled programs: arithmetic and precedence")
struct ArithmeticSemanticsTests {
	// The first six are the examples that show the precedence rules.
	static let cases: [ValueCase] = [
		ValueCase("5 +< 1 + 1", 11),
		ValueCase("my $a = 0 or 5", 5),
		ValueCase("my $a = 0 or 5; $a", 0),
		ValueCase("(1 xor 1)", .nilValue),
		ValueCase("1 < 2 < 2", false),
		ValueCase("-2 ** 2", -4),
		ValueCase("0_0_1_4", 14),
		ValueCase("1 + 2 * 3", 7),
		ValueCase("(1 + 2) * 3", 9),
		ValueCase("10 - 3 - 2", 5),
		ValueCase("2 * 3 + 4 * 5", 26),
		ValueCase("2 ** 3 ** 2", 512),
		ValueCase("2 * 3 ** 2", 18),
		ValueCase("-(-13)", 13),
		ValueCase("1 - -1", 2),
		ValueCase("7 % 3", 1),
		ValueCase("-7 % 3", 2),
		ValueCase("7 % -3", -2),
		ValueCase("-7 % -3", -1),
		ValueCase("25 % 13", 12),
		ValueCase("1 ~ 2 + 3", "15"),
		ValueCase("'a' ~ 'b' ~ 'c'", "abc"),
		ValueCase("0x10 + 0b11 + 0o7", 26),
		ValueCase("9223372036854775807", 9223372036854775807),
		ValueCase("1 +< 3 + 1", 9),
	]

	@Test("an expression has the value the precedence and associativity rules give it", arguments: HeapMode.allCases, ArithmeticSemanticsTests.cases)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let outgrowing: [ValueCase] = [
		ValueCase("9223372036854775807 + 1", .bigInt("9223372036854775808")),
		ValueCase("-9223372036854775807 - 2", .bigInt("-9223372036854775809")),
		ValueCase("9223372036854775807 * 2", .bigInt("18446744073709551614")),
		ValueCase("my $x = 9223372036854775807; $x + 1", .bigInt("9223372036854775808")),
		ValueCase("my $big = 9223372036854775807; $big++; $big", .bigInt("9223372036854775808")),
		ValueCase("my $big = 9223372036854775807; ++$big", .bigInt("9223372036854775808")),
		ValueCase("my $big = -9223372036854775808; --$big", .bigInt("-9223372036854775809")),
		// Coming back below 2^63 gives the immediate form again, which
		// compares equal to a literal.
		ValueCase("9223372036854775808 - 1", 9223372036854775807),
		ValueCase("9223372036854775808 - 9223372036854775808", 0),
		ValueCase("-9223372036854775809 + 1", -9223372036854775808),
		ValueCase("9223372036854775808 == 9223372036854775807 + 1", true),
	]

	@Test("an Int result that does not fit in 64 bits is a big Int, and one that fits again is a small one", arguments: HeapMode.allCases, ArithmeticSemanticsTests.outgrowing)
	func resultsGrowAndShrink(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let numericLiterals: [ValueCase] = [
		// A decimal point without an exponent makes a Rat, in lowest terms.
		ValueCase("1.5", .rat("3", "2")),
		ValueCase(".5", .rat("1", "2")),
		ValueCase("3.0", .rat("3", "1")),
		ValueCase("0.10", .rat("1", "10")),
		ValueCase("1_000.5", .rat("2001", "2")),
		ValueCase("0.000001", .rat("1", "1000000")),
		// A denominator beyond 64 bits stays as it is: a literal reduces
		// but does not fall back to a Num.
		ValueCase("0.1234567890123456789012345", .rat("246913578024691357802469", "2000000000000000000000000")),
		ValueCase("1.5e0", .num(1.5)),
		ValueCase("1e3", .num(1000.0)),
		// An integer literal of any length is exact.
		ValueCase("9223372036854775808", .bigInt("9223372036854775808")),
		ValueCase("99999999999999999999999", .bigInt("99999999999999999999999")),
		ValueCase("-9223372036854775808", -9223372036854775808),
		ValueCase("0xFFFFFFFFFFFFFFFFFF", .bigInt("4722366482869645213695")),
		ValueCase("0b1000000000000000000000000000000000000000000000000000000000000000", .bigInt("9223372036854775808")),
		ValueCase("0o1000000000000000000000", .bigInt("9223372036854775808")),
	]

	@Test("numeric literals have the exact value and type of their text", arguments: HeapMode.allCases, ArithmeticSemanticsTests.numericLiterals)
	func literals(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("a program that fails keeps what it printed before the failure")
	func outputBeforeAFailure() throws {
		// The value of the last statement is not sunk (a host may want the Failure), so something follows the failing one.
		let run = try runProgram("say 'before'; 7 % 0; 1")
		#expect(run.says == [["before"]])
		#expect(run.fault?.typeName == "X::Numeric::DivideByZero")
	}
}

// MARK: Assignment operators

// Only the operators with an instruction of their own, and the two the
// stand-in routines provide, can run in this target: the others need the
// built-in library and are tested with it.
@Suite("Compiled programs: assignment operators")
struct CompoundAssignmentSemanticsTests {
	static let cases: [ValueCase] = [
		ValueCase("my $a = 1; $a += 2; $a", 3),
		ValueCase("my $a = 5; $a -= 2; $a", 3),
		ValueCase("my $a = 3; $a *= 4; $a", 12),
		ValueCase("my $a = 7; $a %= 4; $a", 3),
		ValueCase("my $a = -7; $a %= 4; $a", 1),
		ValueCase("my $a = 2; $a **= 3; $a", 8),
		ValueCase("my $a = 1; $a +<= 3; $a", 8),
		ValueCase("my $a = 'a'; $a ~= 'b'; $a", "ab"),
		ValueCase("my $a = 'a'; $a ~= 1 + 1; $a", "a2"),
		// The value of the expression is the new value, and the target
		// itself: another assignment can follow.
		ValueCase("my $a = 5; ($a += 1)", 6),
		ValueCase("my $a = 1; ($a += 1) += 10; $a", 12),
		ValueCase("my $a = 1; ($a += 1)++; $a", 3),
		ValueCase("my $a = 1; ++($a += 1); $a", 3),
		ValueCase("my $a = 1; ($a += 1) *= 5; $a", 10),
		// The right side is evaluated before the left is read.
		ValueCase("my $a = 1; $a += $a += 1; $a", 4),
		ValueCase("my $a = 1; $a += ++$a; $a", 4),
		ValueCase("my $a = 1; my $b = 2; $a += $b += 3; $a", 6),
		ValueCase("my $a = 1; my $b = 2; $a += $b += 3; $b", 5),
		// The right side takes what the operator's precedence allows.
		ValueCase("my $a = 2; $a *= 3 + 4; $a", 14),
		ValueCase("my $a = 10; $a -= 2 - 1; $a", 9),
		ValueCase("my $a = 2; $a **= 2 ** 2; $a", 16),
		// An integer that outgrows 64 bits becomes a big one.
		ValueCase("my $a = 9223372036854775807; $a += 1; $a", .bigInt("9223372036854775808")),
		ValueCase("my $a = -9223372036854775808; $a -= 1; $a", .bigInt("-9223372036854775809")),
		ValueCase("my $a = 4611686018427387904; $a *= 2; $a", .bigInt("9223372036854775808")),
		ValueCase("my $a = 9223372036854775808; $a -= 1; $a", 9223372036854775807),
	]

	@Test("an assignment operator reads the target, computes, stores, and gives the target", arguments: HeapMode.allCases, CompoundAssignmentSemanticsTests.cases)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let probed: [ProbeCase] = [
		// The target is evaluated once: `&&` gives the container of its
		// right operand, and the probe in the left operand runs once.
		ProbeCase("my $a = 1; (probe(7) && $a) += 2; $a", 3, probes: [7]),
		ProbeCase("my $a = 1; (probe(7) && $a) ~= 'x'; $a", "1x", probes: [7]),
		ProbeCase("my $a = 1; (probe(7) && $a) += probe(2); $a", 3, probes: [7, 2]),
	]

	@Test("the target of an assignment operator is evaluated once", arguments: HeapMode.allCases, CompoundAssignmentSemanticsTests.probed)
	func targetOnce(_ mode: HeapMode, _ testCase: ProbeCase) throws {
		try expectProbes(testCase, mode)
	}

	@Test("a target that is not a container is a failure while running, after what the program printed", arguments: [
		"1 += 1", "'a' ~= 'b'", "my $x = 1; ($x + 1) += 1", "my $x = 1; $x++ += 1",
	])
	func targetNotAContainer(_ source: String) throws {
		let run = try runProgram("say 'start'; " + source)
		#expect(run.says == [["start"]], "\(source)")
		#expect(run.fault?.typeName == "X::Assignment::RO", "\(source): \(run.summary)")
	}

	@Test("the assignment is one expression: the operator is not applied to the value of the variable twice")
	func operatorAppliedOnce() throws {
		let run = try runProgram("my $a = 1; $a += probe(5); $a")
		#expect(run.value == 6)
		#expect(run.probes == [5])
	}
}

// MARK: Comparisons and chains

@Suite("Compiled programs: comparisons")
struct ChainSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("1 < 2", true),
		ValueCase("2 < 1", false),
		ValueCase("1 <= 1", true),
		ValueCase("2 <= 1", false),
		ValueCase("3 > 2", true),
		ValueCase("2 > 3", false),
		ValueCase("2 >= 2", true),
		ValueCase("1 >= 2", false),
		ValueCase("1 == 1", true),
		ValueCase("1 == 2", false),
		ValueCase("1 != 1", false),
		ValueCase("1 != 2", true),
		ValueCase("1 < 2 < 3", true),
		ValueCase("1 < 2 < 2", false),
		ValueCase("1 < 3 == 3", true),
		ValueCase("1 == 1 == 1", true),
		ValueCase("1 < 2 > 1", true),
		ValueCase("3 > 2 > 2 > 1", false),
		ValueCase("1 < 2 <= 2 < 3", true),
		ValueCase("!1 == 0", true),
		ValueCase("!0 == 0", false),
	]

	@Test("a comparison or a chain of them is a Bool with the value the operators give", arguments: HeapMode.allCases, ChainSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let probes: [ProbeCase] = [
		ProbeCase("probe(1) < probe(2) < probe(3)", true, probes: [1, 2, 3]),
		ProbeCase("probe(1) < probe(0) < probe(3)", false, probes: [1, 0]),
		ProbeCase("probe(3) > probe(2) > probe(2) > probe(1)", false, probes: [3, 2, 2]),
		ProbeCase("probe(1) == probe(1) == probe(1)", true, probes: [1, 1, 1]),
		ProbeCase("probe(2) < probe(1)", false, probes: [2, 1]),
	]

	@Test("every operand of a chain is evaluated once, left to right, and the chain stops at the first False", arguments: HeapMode.allCases, ChainSemanticsTests.probes)
	func operandsEvaluatedOnce(_ mode: HeapMode, _ testCase: ProbeCase) throws {
		try expectProbes(testCase, mode)
	}

	@Test("a comparison of integers has the same value in a condition and as a value", arguments: HeapMode.allCases)
	func conditionAndValueAgree(_ mode: HeapMode) throws {
		let run = try runProgram("my $r = 1 < 2; if 1 < 2 { say 'then', $r } else { say 'else', $r }", mode)
		#expect(run.says == [["then", true]], "\(run.summary)")
	}
}

// MARK: && || and or xor

@Suite("Compiled programs: logical operators")
struct LogicSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("1 && 2", 2),
		ValueCase("0 && 2", 0),
		ValueCase("'' && 2", ""),
		ValueCase("1 || 2", 1),
		ValueCase("0 || ''", ""),
		ValueCase("0 || 2", 2),
		ValueCase("1 and 2", 2),
		ValueCase("0 and 2", 0),
		ValueCase("0 or 2", 2),
		ValueCase("2 or 0", 2),
		ValueCase("0 or 0", 0),
		ValueCase("1 ^^ 0", 1),
		ValueCase("0 ^^ 1", 1),
		ValueCase("1 ^^ 1", .nilValue),
		ValueCase("0 ^^ ''", ""),
		ValueCase("'' ^^ 0", 0),
		ValueCase("1 xor 0", 1),
		ValueCase("0 xor 0", 0),
		ValueCase("1 xor 1", .nilValue),
		ValueCase("0 xor 0 xor 0", 0),
		ValueCase("0 ^^ 2 ^^ 0", 2),
		ValueCase("1 ^^ 2 ^^ 0", .nilValue),
		ValueCase("Nil xor 0", 0),
		ValueCase("0 xor Nil", .nilValue),
		ValueCase("(5 and 0 xor 0 || 3)", 3),
		ValueCase("(0 xor 0 ^^ 42 or 1)", 42),
		ValueCase("(1 and 0 xor 1 or 0)", 1),
		ValueCase("(1 and 0 xor 0 || 1)", 1),
		ValueCase("1 && 2 && 3", 3),
		ValueCase("0 || 0 || 7", 7),
		ValueCase("'0' && 'yes'", "yes"),
	]

	@Test("the operators return an operand, not a Bool", arguments: HeapMode.allCases, LogicSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let probes: [ProbeCase] = [
		ProbeCase("probe(0) && probe(5)", 0, probes: [0]),
		ProbeCase("probe(3) || probe(5)", 3, probes: [3]),
		ProbeCase("probe(0) and probe(5)", 0, probes: [0]),
		ProbeCase("probe(3) or probe(5)", 3, probes: [3]),
		ProbeCase("probe(1) && probe(5)", 5, probes: [1, 5]),
		ProbeCase("probe(0) || probe(5)", 5, probes: [0, 5]),
		ProbeCase("probe(0) ^^ probe(5)", 5, probes: [0, 5]),
		ProbeCase("probe(1) ^^ probe(2) ^^ probe(3)", .nilValue, probes: [1, 2]),
		ProbeCase("probe(1) xor probe(0) xor probe(0)", 1, probes: [1, 0, 0]),
		ProbeCase("probe(0) xor probe(0) xor probe(0)", 0, probes: [0, 0, 0]),
	]

	@Test("operands are evaluated left to right and only as far as the result needs", arguments: HeapMode.allCases, LogicSemanticsTests.probes)
	func shortCircuit(_ mode: HeapMode, _ testCase: ProbeCase) throws {
		try expectProbes(testCase, mode)
	}

	@Test("an operand after the second true one of an exclusive or is not evaluated", arguments: HeapMode.allCases)
	func exclusiveOrStopsAtTheSecondTrueOperand(_ mode: HeapMode) throws {
		let run = try runProgram("my $x = 0; 1 ^^ 2 ^^ ($x = 5); $x", mode)
		#expect(run.value == 0, "\(run.summary)")
	}

	@Test("the right operand of && is evaluated only when the left one is true", arguments: HeapMode.allCases)
	func andSkipsTheAssignment(_ mode: HeapMode) throws {
		let run = try runProgram("my $x = 1; 0 && ($x = 2); $x", mode)
		#expect(run.value == 1, "\(run.summary)")
		let other = try runProgram("my $x = 1; 1 && ($x = 2); $x", mode)
		#expect(other.value == 2, "\(other.summary)")
	}

	@Test("the result of and is the variable's value, not a reference that later changes", arguments: HeapMode.allCases)
	func resultIsAValue(_ mode: HeapMode) throws {
		let run = try runProgram("my $x = 1; my $y = $x && 7; $x = 3; $y", mode)
		#expect(run.value == 7, "\(run.summary)")
		let copy = try runProgram("my $x = 5; my $y = $x || 7; $x = 3; $y", mode)
		#expect(copy.value == 5, "\(copy.summary)")
	}
}

// MARK: ! not so ? and the conditional operator

@Suite("Compiled programs: truth operators and the conditional operator")
struct TruthSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("!0", true),
		ValueCase("!1", false),
		ValueCase("!'0'", false),
		ValueCase("!''", true),
		ValueCase("not 0", true),
		ValueCase("not 1", false),
		ValueCase("so 2", true),
		ValueCase("so 0", false),
		ValueCase("?2", true),
		ValueCase("?''", false),
		ValueCase("?'0'", true),
		ValueCase("?Nil", false),
		ValueCase("!Nil", true),
		ValueCase("?Any", false),
		ValueCase("my $x; ?$x", false),
		ValueCase("my $x = 5; !$x", false),
		ValueCase("not 0 == 1", true),
		ValueCase("1 ?? 2 !! 3", 2),
		ValueCase("0 ?? 2 !! 3", 3),
		ValueCase("0 ?? 2 !! 0 ?? 3 !! 4", 4),
		ValueCase("1 || 0 ?? 5 !! 6", 5),
		ValueCase("1 < 2 ?? 'y' !! 'n'", "y"),
		ValueCase("2 < 1 ?? 'y' !! 'n'", "n"),
		ValueCase("my $x = 0; $x ?? 'y' !! 'n'", "n"),
	]

	@Test("truth is the language's: only 0, the empty string, Nil, type objects and False are false", arguments: HeapMode.allCases, TruthSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("the conditional operator evaluates only the branch it chooses", arguments: HeapMode.allCases)
	func ternaryIsLazy(_ mode: HeapMode) throws {
		let taken = try runProgram("1 ?? probe(2) !! probe(3)", mode)
		#expect(taken.probes == [2])
		let other = try runProgram("0 ?? probe(2) !! probe(3)", mode)
		#expect(other.probes == [3])
	}
}

// MARK: ++ and --

@Suite("Compiled programs: increment and decrement")
struct IncrementSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my $c = 1; $c++", 1),
		ValueCase("my $c = 1; $c++; $c", 2),
		ValueCase("my $c = 1; ++$c", 2),
		ValueCase("my $c = 1; ++$c; $c", 2),
		ValueCase("my $c = 1; $c--", 1),
		ValueCase("my $c = 1; $c--; $c", 0),
		ValueCase("my $c = 1; --$c", 0),
		ValueCase("my $c = 1; $c++; ++$c; ++$c; $c", 4),
		ValueCase("my $c = 3; $c--; --$c; $c", 1),
		ValueCase("my $q = 1; $q++ + $q++", 3),
		ValueCase("my $c = 1; ++$c ** 2", 4),
		// A variable nobody has set yet counts from zero.
		ValueCase("my $u; $u++", 0),
		ValueCase("my $u; $u++; $u", 1),
		ValueCase("my $v; ++$v", 1),
		ValueCase("my $w; $w--", 0),
		ValueCase("my $w; $w--; $w", -1),
		ValueCase("my $y; --$y", -1),
	]

	@Test("prefix forms give the new value, postfix forms the old one, and both change the variable", arguments: HeapMode.allCases, IncrementSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

// MARK: Interpolation

@Suite("Compiled programs: interpolation")
struct InterpolationSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my $b = 9; \"ok $b\"", "ok 9"),
		ValueCase("my $counter = 1; \"ok $counter\"", "ok 1"),
		ValueCase("my $b = 9; \"$b.\"", "9."),
		ValueCase("my $b = 9; \"$b..\"", "9.."),
		ValueCase("my $b = 9; \"\\$b\"", "$b"),
		ValueCase("my $b = 9; \"$b$b\"", "99"),
		ValueCase("my $b = 9; \"$b%\"", "9%"),
		ValueCase("my $b = 9; \"$b+1\"", "9+1"),
		ValueCase("my $b = 9; 'ok $b'", "ok $b"),
		ValueCase("my $s = 'str'; \"x $s y\"", "x str y"),
		ValueCase("my $b = 9; \"34: $b\\n\" ~ 'end'", "34: 9\nend"),
		ValueCase("my $b = 9; $b = 10; \"b is $b\"", "b is 10"),
		ValueCase("\"plain\"", "plain"),
		ValueCase("\"\"", ""),
		// A block of code inside the string: the value of the block is the
		// text, whatever follows it stays text.
		ValueCase("my $b = 'B'; \"{$b}x\"", "Bx"),
		ValueCase("\"{1 + 1}\"", "2"),
		ValueCase("my $b = 'B'; \"x{$b}\"", "xB"),
		ValueCase("my $b = 'B'; \"<{$b}>\"", "<B>"),
		ValueCase("\"{ 1 + 1 }{ 2 + 2 }\"", "24"),
		ValueCase("\"a{1}b{2}c\"", "a1b2c"),
		ValueCase("my $b = 'B'; $b = 'C'; \"{$b}\"", "C"),
	]

	@Test("a double-quoted string has the text of its parts, a variable read when the string is evaluated", arguments: HeapMode.allCases, InterpolationSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

// MARK: if, elsif, else, unless, blocks

@Suite("Compiled programs: conditional statements and blocks")
struct ConditionalSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("if 1 { 'yes' } else { 'no' }", "yes"),
		ValueCase("if 0 { 'yes' } else { 'no' }", "no"),
		ValueCase("if 0 { 'a' } elsif 0 { 'b' } else { 'c' }", "c"),
		ValueCase("if 0 { 'a' } elsif 2 { 'b' } else { 'c' }", "b"),
		ValueCase("if 1 { 'a' } elsif 2 { 'b' } else { 'c' }", "a"),
		ValueCase("unless 0 { 'u' }", "u"),
		ValueCase("(1) ?? 'p' !! 'q'", "p"),
		ValueCase("if (1) { 'parens' }", "parens"),
		ValueCase("my $z = 0; if $z == 0 { 'expr' }", "expr"),
		ValueCase("my $z = 5; if $z == 0 { 'zero' } elsif $z < 10 { 'small' } else { 'big' }", "small"),
		ValueCase("my $x = 5; { $x = 7 }; $x", 7),
	]

	@Test("the chosen branch gives the value of the statement", arguments: HeapMode.allCases, ConditionalSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("only the chosen branch runs", arguments: HeapMode.allCases)
	func onlyTheChosenBranchRuns(_ mode: HeapMode) throws {
		let run = try runProgram("if 0 { say 'a' } elsif 1 { say 'b' } else { say 'c' }", mode)
		#expect(run.says == [["b"]], "\(run.summary)")
		let lastBranch = try runProgram("if 0 { say 'a' } elsif 0 { say 'b' } else { say 'c' }", mode)
		#expect(lastBranch.says == [["c"]], "\(lastBranch.summary)")
	}

	@Test("a skipped unless body does not run, and the program goes on", arguments: HeapMode.allCases)
	func unlessSkipsItsBody(_ mode: HeapMode) throws {
		let run = try runProgram("unless 1 { say 'never' }\nsay 'after'", mode)
		#expect(run.says == [["after"]], "\(run.summary)")
	}

	@Test("a block used as a statement runs once, where it stands", arguments: HeapMode.allCases)
	func blockRunsOnce(_ mode: HeapMode) throws {
		let run = try runProgram("say 'before';\n{ say 'block runs once' }\nsay 'after'", mode)
		#expect(run.says == [["before"], ["block runs once"], ["after"]], "\(run.summary)")
	}

	@Test("a block that ends in a semicolon-terminated statement and a trailing semicolon runs the same", arguments: HeapMode.allCases)
	func blockWithTrailingSemicolon(_ mode: HeapMode) throws {
		let run = try runProgram("{ my $x = 6; say 'ok ', $x; };\nsay 'next'", mode)
		#expect(run.says == [["ok ", 6], ["next"]], "\(run.summary)")
	}

	@Test("elsif and else on the lines after the closing brace belong to the if", arguments: HeapMode.allCases)
	func branchesOnFollowingLines(_ mode: HeapMode) throws {
		let run = try runProgram("if 0 { say 'no' }\nelsif 0 { say 'no' }\nelse { say 'else taken' }", mode)
		#expect(run.says == [["else taken"]], "\(run.summary)")
		let taken = try runProgram("if 1 { say 'if taken' }\nelsif 1 { say 'no' }\nelse { say 'no' }", mode)
		#expect(taken.says == [["if taken"]], "\(taken.summary)")
	}

	@Test("two blocks in a row each run", arguments: HeapMode.allCases)
	func twoBlocks(_ mode: HeapMode) throws {
		let run = try runProgram("{ say 1 };\n{ say 2 }", mode)
		#expect(run.says == [[1], [2]], "\(run.summary)")
	}
}

// MARK: Calls

@Suite("Compiled programs: calls")
struct CallSemanticsTests {
	@Test("a call passes its arguments in order and its value is the value of the routine", arguments: HeapMode.allCases)
	func sayArguments(_ mode: HeapMode) throws {
		let run = try runProgram("say 'ok ', 1 + 2", mode)
		#expect(run.says == [["ok ", 3]], "\(run.summary)")
		#expect(run.value == true)
	}

	@Test("a call used as an operand gives its value: say returns True", arguments: HeapMode.allCases)
	func sayAsAnOperand(_ mode: HeapMode) throws {
		let run = try runProgram("say 'ok ', 10*say 'ok 9'", mode)
		#expect(run.says == [["ok 9"], ["ok ", 10]], "\(run.summary)")
	}

	@Test("a routine call with parentheses and one without are the same call", arguments: HeapMode.allCases)
	func parenthesizedCall(_ mode: HeapMode) throws {
		let run = try runProgram("say('a', 'b'); say 'c', 'd'", mode)
		#expect(run.says == [["a", "b"], ["c", "d"]], "\(run.summary)")
	}

	@Test("an argument that is a variable is passed with its current value", arguments: HeapMode.allCases)
	func variableArgument(_ mode: HeapMode) throws {
		let run = try runProgram("my $x = 1; say $x; $x = 2; say $x", mode)
		#expect(run.says == [[1], [2]], "\(run.summary)")
	}

	@Test("a method of a core type can be called on a literal and on a variable", arguments: HeapMode.allCases)
	func methodCalls(_ mode: HeapMode) throws {
		let literal = try runProgram("5.Str", mode)
		#expect(literal.value == "5", "\(literal.summary)")
		let variable = try runProgram("my $x = 12; $x.Str", mode)
		#expect(variable.value == "12", "\(variable.summary)")
		let sum = try runProgram("(2 + 3).Str", mode)
		#expect(sum.value == "5", "\(sum.summary)")
	}

	@Test("a method that does not exist is a failure of the program, not of the compiler", arguments: HeapMode.allCases)
	func missingMethod(_ mode: HeapMode) throws {
		let run = try runProgram("5.nonesuch", mode)
		#expect(run.fault?.typeName == "X::Method::NotFound", "\(run.summary)")
	}
}

// MARK: Errors of the compiler

/// A program that must not compile, the class of the error, and the line it
/// is reported on.
struct CompileErrorCase: Sendable, CustomTestStringConvertible {
	let source: String
	let typeName: String
	let line: Int

	init(_ source: String, _ typeName: String, line: Int) {
		self.source = source
		self.typeName = typeName
		self.line = line
	}

	var testDescription: String {
		"\(source.debugDescription) -> \(typeName) at line \(line)"
	}
}

@Suite("Compiled programs: errors found while compiling")
struct CompileErrorTests {
	// Two lines come before the construct, so a line number that is lost
	// or taken from the wrong place shows. The operators here have no routine
	// in this target (it does not depend on the built-in library), so the
	// compiler cannot call them.
	static let notImplemented: [CompileErrorCase] = [
		CompileErrorCase("1;\n2;\n7 div 2", "X::NYI", line: 3),
		CompileErrorCase("1;\n2;\n2 x 3", "X::NYI", line: 3),
		CompileErrorCase("1;\n2;\n5 +& 3", "X::NYI", line: 3),
		CompileErrorCase("1;\n2;\n'a' lt 'b'", "X::NYI", line: 3),
	]

	@Test("a construct the compiler does not handle yet is an X::NYI error with the line of the construct", arguments: CompileErrorTests.notImplemented)
	func notYetImplemented(_ testCase: CompileErrorCase) throws {
		let run = try runProgram(testCase.source)
		let failure = try #require(run.failure, "\(testCase.testDescription): \(run.summary)")
		#expect(failure.primary.typeName == testCase.typeName, "\(testCase.testDescription)")
		#expect(failure.primary.line == testCase.line, "\(testCase.testDescription)")
		let isNotYetImplemented: Bool
		if case .notYetImplemented = failure.primary.kind {
			isNotYetImplemented = true
		} else {
			isNotYetImplemented = false
		}
		#expect(isNotYetImplemented, "\(testCase.testDescription)")
	}

	@Test("a program that does not compile runs nothing, not even the statements before the error")
	func nothingRunsAfterACompileError() throws {
		let run = try runProgram("say 'first';\n$nope")
		#expect(run.failure != nil)
		#expect(run.says.isEmpty)
	}

	@Test("a call of an unknown routine is an X::Undeclared::Symbols error naming the routine and its line")
	func undeclaredRoutine() throws {
		let run = try runProgram("1;\n2;\nfoo(1)")
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Undeclared::Symbols")
		#expect(failure.primary.line == 3)
		#expect(failure.primary.message == "Undeclared routine:\n    foo used at line 3")
	}

	@Test("an unknown routine used without parentheses is the same error")
	func undeclaredRoutineWithoutParentheses() throws {
		let run = try runProgram("foo 1")
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Undeclared::Symbols")
		#expect(failure.primary.line == 1)
	}

	@Test("an unknown routine called with named or flattened arguments is the same error, not one about the arguments", arguments: [
		"1;\n2;\nnonesuch(a => 1)", "1;\n2;\nnonesuch(:a)", "1;\n2;\nnonesuch(1, a => 1)", "1;\n2;\nmy @a = 1;\nnonesuch(|@a)",
	])
	func undeclaredRoutineWithNamedArguments(source: String) throws {
		let run = try runProgram(source)
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Undeclared::Symbols", "\(source.debugDescription)")
		#expect(failure.primary.message.hasPrefix("Undeclared routine:\n    nonesuch used at line"), "\(source.debugDescription)")
	}

	@Test("an undeclared variable is an X::Undeclared error from the parser, on its line")
	func undeclaredVariable() throws {
		let run = try runProgram("1;\n2;\n$nope")
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Undeclared")
		#expect(failure.primary.line == 3)
	}

	@Test("a warning does not stop the program: the unit compiles and the warning is reported with it")
	func warningDoesNotStop() throws {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(.plain, recorder: recorder)
		let unit = try Compiler.compile("my $x = 1; my $x; $x", in: &runtime)
		#expect(unit.worries.count == 1)
		#expect(unit.worries.first?.typeName == "X::Redeclaration")
	}
}
