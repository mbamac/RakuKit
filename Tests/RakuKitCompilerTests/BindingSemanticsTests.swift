// Tests of what compiled binding, the identity operator, the defined-or
// operators and the conditional operator do. Every test that does not depend
// on the heap runs in both heap modes.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/binding.programs`, and each row below is
// one of their programs or a variation of one.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

// MARK: :=

@Suite("Compiled programs: binding")
struct BindingSemanticsTests {
	static let values: [ValueCase] = [
		// Two names, one container.
		ValueCase("my $b = 1; my $a := $b; $a = 2; $b", 2),
		ValueCase("my $b = 1; my $a := $b; $b = 3; $a", 3),
		ValueCase("my $b = 1; my $a := $b; $a++; $b", 2),
		ValueCase("my $x = 1; my $y := $x; my $z := $y; $z = 4; $x", 4),
		ValueCase("my $x = 1; { my $y := $x; $y = 9 }; $x", 9),
		// Binding again leaves the earlier alias where it was.
		ValueCase("my $b = 1; my $a := $b; my $c = 9; $b := $c; $b = 7; $a * 100 + $c", 107),
		ValueCase("my $x = 1; my $y := $x; $y := 2; $x", 1),
		ValueCase("my $x = 1; my $y = 2; my $z := $x; $z := $y; $z = 7; $x * 10 + $y", 17),
		// A value, and binding as an expression.
		ValueCase("my $a := 5; $a", 5),
		ValueCase("my $f = 0; ($f := $f + 1) == 1", true),
		ValueCase("my $f = 0; my $r = ($f := $f + 1); $r", 1),
		ValueCase("my $f = 0; $f := $f + 1; $f", 1),
		// Arrays.
		ValueCase("my @a = 1,2,3; my @b := @a; @b[0] = 9; @a", .array([9, 2, 3])),
		ValueCase("my @a = 1,2,3; my @b := @a; @a[1] = 8; @b", .array([1, 8, 3])),
		ValueCase("my @a = 1,2; my @b := @a; @a =:= @b", true),
		// What the code of a procedure or a block sees: a closure made before
		// the binding sees the new container.
		ValueCase("my $x; sub f { $x }; $x := 5; f()", 5),
		ValueCase("my $a = 10; my $b := $a; sub f { $b = 20 }; f(); $a", 20),
		ValueCase("my $a = 10; my $b := $a; my $g = { $b }; $a = 3; $g()", 3),
		ValueCase("my $x = 1; my $y = 2; my $g = { $x := $y }; $g(); $y = 5; $x", 5),
		ValueCase("my $a = 1; my $b = 2; my $c := $a; my $d := $b; $c = 5; $d = 6; $a + $b", 11),
		// A package variable.
		ValueCase("our $x := 5; $x", 5),
		ValueCase("my $y = 3; our $x := $y; $y = 4; $x", 4),
	]

	@Test("a bound name is the container of what it is bound to, until it is bound again", arguments: HeapMode.allCases, BindingSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	// The language says X::AdHoc, "Cannot assign to an immutable value".
	@Test("a name bound to a value cannot be assigned to", arguments: HeapMode.allCases)
	func assignmentToABoundValue(_ mode: HeapMode) throws {
		let run = try runProgram("my $a := 5; $a = 6", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::AdHoc", "\(run.summary)")
		#expect(fault.message == "Cannot assign to an immutable value", "\(run.summary)")
	}

	@Test("a name bound to a value is that value", arguments: HeapMode.allCases)
	func boundValueHasItsType(_ mode: HeapMode) throws {
		let run = try runProgram("my $a := 5; $a.WHAT", mode)
		#expect(run.value == .type("Int"), "\(run.summary)")
	}
}

// MARK: =:=

struct IdentityCase: Sendable, CustomTestStringConvertible {
	let source: String
	let expected: Bool

	init(_ source: String, _ expected: Bool) {
		self.source = source
		self.expected = expected
	}

	var testDescription: String { source.debugDescription }
}

@Suite("Compiled programs: the identity operator")
struct IdentitySemanticsTests {
	// Containers are the same when they are one container; values that are
	// not in a container are the same when they are one object or one
	// immediate value. Two strings or two numbers from literals are left
	// out: whether they are one object is up to the implementation.
	static let cases: [IdentityCase] = [
		IdentityCase("my $a; my $b; $a =:= $b", false),
		IdentityCase("my $a; $a =:= $a", true),
		IdentityCase("my @a; @a =:= @a", true),
		IdentityCase("my @a = 1; @a[0] =:= @a[0]", true),
		IdentityCase("my $a = 1; my $b = 1; $a =:= $b", false),
		IdentityCase("my $a = 1; $a =:= 1", false),
		IdentityCase("(1,2) =:= (1,2)", false),
		IdentityCase("my $x = 5; my $y := $x; $x =:= $y", true),
		IdentityCase("my %h; %h =:= %h", true),
		IdentityCase("my %h = a => 1; %h<a> =:= %h<a>", true),
		IdentityCase("my @a = 1,2; my @b = 1,2; @a =:= @b", false),
		IdentityCase("my $a = 1; my $b := $a; $b := 2; $a =:= $b", false),
		IdentityCase("my $a = 'ab'; my $b = 'a' ~ 'b'; $a =:= $b", false),
	]

	@Test("two things are identical when they are one container or one value, whatever they hold", arguments: HeapMode.allCases, IdentitySemanticsTests.cases)
	func identity(_ mode: HeapMode, _ testCase: IdentityCase) throws {
		let run = try runProgram(testCase.source, mode)
		#expect(run.value == .bool(testCase.expected), "\(testCase.source.debugDescription): \(run.summary)")
	}

	// As an infix, with no container on either side and an immediate value or
	// a type object on one, the operator is a failure: the question has no
	// meaning there. A container, a list or a routine on the sides keeps it
	// an answer.
	static let failing: [String] = ["1 =:= 1", "Int =:= Int", "Int =:= Str", "1 =:= 1.0", "Mu =:= Mu", "Any =:= Any"]

	@Test("two values with no container on either side are no question for the identity infix", arguments: HeapMode.allCases, IdentitySemanticsTests.failing)
	func identityOfBareValues(_ mode: HeapMode, _ source: String) throws {
		let run = try runProgram(source, mode)
		#expect(run.value == .type("Failure"), "\(source.debugDescription): \(run.summary)")
	}

	@Test("a container on one side keeps the identity infix an answer", arguments: HeapMode.allCases)
	func identityWithOneContainer(_ mode: HeapMode) throws {
		let typed = try runProgram("my $a; $a =:= Any", mode)
		#expect(typed.value == .bool(false), "\(typed.summary)")
		let bound = try runProgram("my $a = 1; my $b := $a; $b =:= 1", mode)
		#expect(bound.value == .bool(false), "\(bound.summary)")
	}
}

// MARK: // and //=

@Suite("Compiled programs: defined-or")
struct DefinedOrSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("0 // 5", 0),
		ValueCase("'' // 5", ""),
		ValueCase("Any // 5", 5),
		ValueCase("Nil // 5", 5),
		ValueCase("my $a; $a // 5", 5),
		ValueCase("my $a = 3; $a // 5", 3),
		// The result is the operand, so it can be assigned to.
		ValueCase("my $a = 1; ($a // 5) = 9; $a", 9),
		// The level of ||, from the left.
		ValueCase("0 || 2 // 3", 2),
		ValueCase("Any // 0 || 7", 7),
		ValueCase("1 && 2 // 3", 2),
		ValueCase("Any // Any // 4", 4),
		// //=
		ValueCase("my $a; $a //= 5; $a", 5),
		ValueCase("my $a = 3; $a //= 5; $a", 3),
		ValueCase("my $a = 0; $a //= 5; $a", 0),
		ValueCase("my $a; $a //= 5; $a //= 6; $a", 5),
		ValueCase("my @a; @a[2] //= 'x'; @a", .array([.type("Any"), .type("Any"), "x"])),
		ValueCase("my @a = 1; @a[0] //= 9; @a", .array([1])),
		ValueCase("my %h; %h<a> //= 1; %h<a>", 1),
		ValueCase("my %h = a => 0; %h<a> //= 1; %h<a>", 0),
		ValueCase("my $a; my $b; $a //= $b //= 6; $a * 10 + $b", 66),
		ValueCase("my $a //= 4; $a", 4),
	]

	@Test("defined-or gives its left operand when that is defined, and its right one otherwise", arguments: HeapMode.allCases, DefinedOrSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let lazy: [ProbeCase] = [
		ProbeCase("probe(1) // probe(2)", 1, probes: [1]),
		ProbeCase("probe(Any) // probe(2)", 2, probes: [.type("Any"), 2]),
		ProbeCase("my $a = 1; $a //= probe(9); $a", 1, probes: []),
		ProbeCase("my $a; $a //= probe(9); $a", 9, probes: [9]),
		ProbeCase("Any // probe(1) // probe(2)", 1, probes: [1]),
	]

	@Test("the right operand is evaluated only when the left one is not defined", arguments: HeapMode.allCases, DefinedOrSemanticsTests.lazy)
	func laziness(_ mode: HeapMode, _ testCase: ProbeCase) throws {
		try expectProbes(testCase, mode)
	}

	@Test("a constant that is the result of defined-or cannot be assigned to", arguments: HeapMode.allCases)
	func assignmentToAConstant(_ mode: HeapMode) throws {
		let run = try runProgram("my $a; ($a // 5) = 9", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::Assignment::RO", "\(run.summary)")
		#expect(fault.message == "Cannot modify an immutable Int (5)", "\(run.summary)")
	}
}

// MARK: ?? !!

@Suite("Compiled programs: the conditional operator as a target")
struct ConditionalTargetSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("1 ?? 2 !! 3", 2),
		ValueCase("0 ?? 1 !! 0 ?? 2 !! 3", 3),
		ValueCase("1 ?? 1 ?? 'a' !! 'b' !! 'c'", "a"),
		ValueCase("0 ?? 1 ?? 'a' !! 'b' !! 'c'", "c"),
		// The chosen branch is a variable, so it can be assigned to.
		ValueCase("my $a = 1; ($a ?? $a !! 0) = 7; $a", 7),
		ValueCase("my $a = 0; my $b = 0; ($a ?? $a !! $b) = 7; $b", 7),
		ValueCase("my $a = 0; my $b = 0; ($a ?? $a !! $b) = 7; $a", 0),
		ValueCase("my $x = 3; $x > 2 ?? 'big' !! 'small'", "big"),
	]

	@Test("the conditional operator is a right-associative choice between two operands and a place to assign to", arguments: HeapMode.allCases, ConditionalTargetSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("a branch that is a constant cannot be assigned to", arguments: HeapMode.allCases)
	func assignmentToAConstantBranch(_ mode: HeapMode) throws {
		let run = try runProgram("my $a = 0; ($a ?? $a !! 0) = 7", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::Assignment::RO", "\(run.summary)")
	}
}

// MARK: Negation and power

@Suite("Compiled programs: the minus sign and the power")
struct NegationSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("-2**2", -4),
		ValueCase("(-2)**2", 4),
		ValueCase("my $x = 2; -$x ** 2", -4),
		ValueCase("2 ** 3 ** 2", 512),
		ValueCase("-2 ** 2 + 1", -3),
		ValueCase("1 + 2 * 3 ** 2", 19),
	]

	@Test("a power binds tighter than the minus sign in front of it", arguments: HeapMode.allCases, NegationSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}
