// What compiled arithmetic on native integers does at the edge of 64 bits: an
// operation wraps around when its text says both operands are machine
// integers (a variable or parameter declared `int`, or a whole-number
// literal that fits) and at least one of them is declared `int`. Anything
// else is the ordinary operation, whose result may be an `Int` of any size,
// and assigning such a result to an `int` is an error.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/variables.programs`, and each row below
// is one of their programs with the value of its last statement in place of
// the output.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

private let maximum = "9223372036854775807"
private let minimum = "-9223372036854775808"

@Suite("Compiled programs: native integers wrap around")
struct NativeWrapSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my int $x = \(maximum); $x + 1", .int(Int64.min)),
		ValueCase("my int $x = \(maximum); 1 + $x", .int(Int64.min)),
		ValueCase("my int $x = \(maximum); $x * 2", -2),
		ValueCase("my int $x = \(maximum); $x * $x", 1),
		ValueCase("my int $x = \(maximum); $x + 1 + 1", .int(Int64.min + 1)),
		ValueCase("my int $x = \(maximum); ($x + 1) * 2", 0),
		ValueCase("my int $x = \(maximum); $x + (1)", .int(Int64.min)),
		ValueCase("my int $x = \(maximum); my int $y = 2; $x ** $y", 1),
		ValueCase("my int $x = \(minimum); $x - 1", .int(Int64.max)),
		ValueCase("my int $x = \(minimum); -$x", .int(Int64.min)),
		ValueCase("my int $x = \(maximum); -($x + 1)", .int(Int64.min)),
		ValueCase("my int $x = 4611686018427387904; $x * 4", 0),
		// Increments and operators with an assignment.
		ValueCase("my int $x = \(maximum); $x++; $x", .int(Int64.min)),
		ValueCase("my int $x = \(minimum); $x--; $x", .int(Int64.max)),
		ValueCase("my int $x = \(maximum); ++$x", .int(Int64.min)),
		ValueCase("my int $x = \(maximum); $x += 1; $x", .int(Int64.min)),
		ValueCase("my int $x = \(maximum); $x -= -1; $x", .int(Int64.min)),
		ValueCase("my int $x = \(maximum); $x -= -1; $x *= 3; $x", .int(Int64.min)),
		ValueCase("my int $x = \(maximum); $x = $x + 1; $x", .int(Int64.min)),
		ValueCase("my int $x = \(maximum); my int $y = 1; my int $z = $x + $y; $z", .int(Int64.min)),
		// A parameter, and a variable that a closure uses.
		ValueCase("sub f(int $a) { $a + 1 }; f(\(maximum))", .int(Int64.min)),
		ValueCase("my int $x = \(maximum); my $c = { $x + 1 }; $c()", .int(Int64.min)),
		// The wrapped result is an ordinary Int, and stays wrapped in an ordinary variable.
		ValueCase("my int $x = \(maximum); my $z = $x + 1; $z", .int(Int64.min)),
		ValueCase("my int $x = \(maximum); ($x + 1).WHAT", .type("Int")),
		ValueCase("my int $x = \(maximum); my $y = $x + 1; $y = $y + 1; $y", .int(Int64.min + 1)),
		// Where no wrapping is due nothing changes.
		ValueCase("my int $x = 5; $x + 1", 6),
		ValueCase("my int $x = 5; $x++; $x", 6),
	]

	@Test("an operation whose text is on native integers wraps, and one that is not does not", arguments: HeapMode.allCases, NativeWrapSemanticsTests.values)
	func wraps(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let unwrapped: [ValueCase] = [
		// An operand that is an object `Int`, `True`, a literal that does not fit, or not whole.
		ValueCase("my int $x = \(maximum); my $y = 1; $x + $y", .bigInt("9223372036854775808")),
		ValueCase("my int $x = \(maximum); my $y = 1; $x + 1 + $y", .int(Int64.min + 1)),
		ValueCase("my int $x = \(maximum); my $y = 1; $y + $x + 1", .bigInt("9223372036854775809")),
		ValueCase("my int $x = \(maximum); my Int $y = 1; $x + $y", .bigInt("9223372036854775808")),
		ValueCase("my int $x = \(maximum); $x + True", .bigInt("9223372036854775808")),
		ValueCase("my int $x = \(maximum); $x + 9223372036854775808", .bigInt("18446744073709551615")),
		ValueCase("my $x = \(maximum); $x + 1", .bigInt("9223372036854775808")),
		ValueCase("my $x = \(maximum); $x * 2", .bigInt("18446744073709551614")),
	]

	@Test("an operand that is not a machine integer by its text makes the operation an ordinary one", arguments: HeapMode.allCases, NativeWrapSemanticsTests.unwrapped)
	func doesNotWrap(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("my int $x = \(maximum); my $y = 1; $x = $x + $y", "X::AdHoc", "Cannot unbox 64 bit wide bigint into native integer. Did you mix int and Int or literals?"),
		RuntimeErrorCase("my int $x = \(maximum); my $y = 1; $x += $y", "X::AdHoc", "Cannot unbox 64 bit wide bigint into native integer. Did you mix int and Int or literals?"),
	]

	@Test("a result outside 64 bits that is assigned to a native integer is an error", arguments: HeapMode.allCases, NativeWrapSemanticsTests.errors)
	func overflowIsAnError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}

	@Test("the code of an operation on native integers hands its result to the wrapping routine, and ordinary code does not")
	func listing() throws {
		let native = try disassembly(of: "my int $x = 1; $x + 1")
		#expect(native.filter { $0.hasSuffix("wrap-int") }.count == 1, "\(native)")
		let ordinary = try disassembly(of: "my $x = 1; $x + 1")
		#expect(ordinary.filter { $0.hasSuffix("wrap-int") }.isEmpty, "\(ordinary)")
		let mixed = try disassembly(of: "my int $x = 1; my $y = 1; $x + $y")
		#expect(mixed.filter { $0.hasSuffix("wrap-int") }.isEmpty, "\(mixed)")
	}
}
