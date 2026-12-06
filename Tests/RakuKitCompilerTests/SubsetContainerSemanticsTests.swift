// A variable or an attribute typed with a subset made by the program, and a
// `for` loop that takes several elements at a turn, in both heap modes.
//
// The condition of a subset runs when a value is assigned, in the middle of
// the assignment, so the stress mode is what finds a value that is not kept
// while the condition runs. The runtime has no built-in library: the base
// type of a subset is checked without a method call, and the subset of the
// core prelude (`UInt`) is in `Tests/Vectors/programs/subsets-and-binding.txt`.
//
// Expected values come from running the language; the programs are in
// `scripts/vectors/programs/subsets-and-binding.programs`.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

private let small = "subset Small of Int where { $_ < 10 }; "
private let tiny = small + "subset Tiny of Small where { $_ < 3 }; "
private let holder = small + "class C { has Small $.x }; "

@Suite("Compiled programs: a variable typed with a subset")
struct SubsetContainerSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase(small + "my Small $v = 5; $v", 5),
		ValueCase(small + "my Small $v = 5; $v = 9; $v", 9),
		ValueCase(small + "my Small $v = 5; $v++; $v", 6),
		ValueCase(small + "my Small $v; $v.defined", false),
		// Nil and the type object of the subset give the variable back its default
		ValueCase(small + "my Small $v = 5; $v = Nil; $v.defined", false),
		ValueCase(small + "my Small $v = 5; $v = Small; $v.defined", false),
		// More than one subset, and the same one in a procedure and in a loop
		ValueCase(small + "subset Big of Int where { $_ > 100 }; my Big $b = 500; my Small $s = 5; $b + $s", 505),
		ValueCase(small + "sub f { my Small $v = 3; $v }; f()", 3),
		ValueCase(small + "my Small $v = 0; for 1..3 { $v = $_ }; $v", 3),
		// A subset of a subset
		ValueCase(tiny + "my Tiny $t = 2; $t", 2),
		ValueCase(tiny + "my Tiny $t = 2; $t = 0; $t", 0),
		// An attribute
		ValueCase(holder + "C.new(x => 3).x", 3),
		ValueCase(holder + "C.new.x.defined", false),
	]

	@Test("a value that is of the base type and meets the condition is assigned", arguments: HeapMode.allCases, SubsetContainerSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [RuntimeErrorCase] = [
		// The condition is not met
		RuntimeErrorCase(
			small + "my Small $v = 50", "X::TypeCheck::Assignment",
			"Type check failed in assignment to $v; expected Small but got Int (50)"),
		RuntimeErrorCase(
			small + "my Small $v = 5; $v = 50", "X::TypeCheck::Assignment",
			"Type check failed in assignment to $v; expected Small but got Int (50)"),
		RuntimeErrorCase(
			small + "my Small $v = 5; $v += 10", "X::TypeCheck::Assignment",
			"Type check failed in assignment to $v; expected Small but got Int (15)"),
		// The base type is not met
		RuntimeErrorCase(
			small + "my Small $v = 'a'", "X::TypeCheck::Assignment",
			"Type check failed in assignment to $v; expected Small but got Str (\"a\")"),
		// A subset of a subset needs both conditions
		RuntimeErrorCase(
			tiny + "my Tiny $t = 5", "X::TypeCheck::Assignment",
			"Type check failed in assignment to $t; expected Tiny but got Int (5)"),
		RuntimeErrorCase(
			tiny + "my Tiny $t = 50", "X::TypeCheck::Assignment",
			"Type check failed in assignment to $t; expected Tiny but got Int (50)"),
		RuntimeErrorCase(
			tiny + "my Tiny $t = 'x'", "X::TypeCheck::Assignment",
			"Type check failed in assignment to $t; expected Tiny but got Str (\"x\")"),
		// An attribute, set by the constructor or by the accessor
		RuntimeErrorCase(
			holder + "C.new(x => 30)", "X::TypeCheck::Assignment",
			"Type check failed in assignment to $!x; expected Small but got Int (30)"),
	]

	@Test("a value that is not of the base type or does not meet a condition is refused, with the name of the subset", arguments: HeapMode.allCases, SubsetContainerSemanticsTests.errors)
	func refused(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}

	@Test("a refused value leaves the variable as it was", arguments: HeapMode.allCases)
	func refusedValueIsNotKept(_ mode: HeapMode) throws {
		let run = try runProgram(small + "my Small $v = 5; try { $v = 50 }; $v", mode)
		#expect(run.value == 5, "\(run.summary)")
	}

	@Test("the condition runs once for every assignment", arguments: HeapMode.allCases)
	func conditionRunsOnce(_ mode: HeapMode) throws {
		let run = try runProgram(
			"my $n = 0; subset Seen of Int where { $n++; True }; my Seen $v = 1; $v = 2; $v = 3; $n", mode)
		#expect(run.value == 3, "\(run.summary)")
	}
}

@Suite("Compiled programs: a for loop that takes several elements at a turn")
struct ForLoopBindingSemanticsTests {
	static let loops: [ProbeCase] = [
		// Over a range, a Seq and an array
		ProbeCase("for 1..4 -> $a, $b { probe($a); probe($b) }; 0", 0, probes: [1, 2, 3, 4]),
		ProbeCase("for 1..6 -> $a, $b, $c { probe($a + $b + $c) }; 0", 0, probes: [6, 15]),
		ProbeCase("for gather { take 1; take 2; take 3; take 4 } -> $a, $b { probe($a + $b) }; 0", 0, probes: [3, 7]),
		ProbeCase("my @a = 1, 2, 3, 4; for @a -> $a, $b { probe($a + $b) }; 0", 0, probes: [3, 7]),
		// A typed parameter
		ProbeCase("for 1..4 -> Int $a, Int $b { probe($a + $b) }; 0", 0, probes: [3, 7]),
		// An optional parameter and one with a default value take what is missing at the end
		ProbeCase("for 1..3 -> $a, $b? { probe($a); probe($b) }; 0", 0, probes: [1, 2, 3, .type("Mu")]),
		ProbeCase("for 1..3 -> $a, $b = 9 { probe($a); probe($b) }; 0", 0, probes: [1, 2, 3, 9]),
		ProbeCase("for gather { take 1; take 2; take 3 } -> $a, $b? { probe($a); probe($b) }; 0", 0, probes: [1, 2, 3, .type("Mu")]),
		ProbeCase("for gather { take 1; take 2; take 3 } -> $a, $b = 9 { probe($a); probe($b) }; 0", 0, probes: [1, 2, 3, 9]),
		ProbeCase("my @a = 1, 2, 3; for @a -> $a, $b = 0 { probe($b) }; 0", 0, probes: [2, 0]),
		// The control of the loop from a body that has parameters
		ProbeCase("for 1..4 -> $a, $b { next if $a == 1; probe($b) }; 0", 0, probes: [4]),
		ProbeCase("for 1..5 -> $a, $b { last if $a == 3; probe($a) }; 0", 0, probes: [1]),
		ProbeCase("for 1..10 -> $a, $b { probe($a); last if $b >= 4 }; 0", 0, probes: [1, 3]),
		// Loops inside each other keep their own elements
		ProbeCase("for 1..2 -> $a, $b { for 1..4 -> $c, $d { probe($c + $d) } }; 0", 0, probes: [3, 7]),
	]

	@Test("every turn takes as many elements as the loop has parameters", arguments: HeapMode.allCases, ForLoopBindingSemanticsTests.loops)
	func loop(_ mode: HeapMode, _ testCase: ProbeCase) throws {
		try expectProbes(testCase, mode)
	}

	static let redoCases: [ProbeCase] = [
		// redo runs the body again for the same elements, without taking new ones
		ProbeCase("my $n = 0; for 1..4 -> $a, $b { probe($a); $n++; redo if $n == 1 }; $n", 3, probes: [1, 1, 3]),
		ProbeCase("my $n = 0; for 1..3 -> $a, $b = 9 { probe($b); $n++; redo if $n == 2 }; $n", 3, probes: [2, 9, 9]),
	]

	@Test("redo keeps the elements the turn has taken", arguments: HeapMode.allCases, ForLoopBindingSemanticsTests.redoCases)
	func redo(_ mode: HeapMode, _ testCase: ProbeCase) throws {
		try expectProbes(testCase, mode)
	}

	static let shortOfElements: [(source: String, probes: [ShownValue], message: String)] = [
		("for 1..3 -> $a, $b { probe($a); probe($b) }", [1, 2], "Too few positionals passed; expected 2 arguments but got 1"),
		("for 1..2 -> $a, $b, $c { probe($a) }", [], "Too few positionals passed; expected 3 arguments but got 2"),
		("for gather { take 1; take 2; take 3 } -> $a, $b { probe($a); probe($b) }", [1, 2], "Too few positionals passed; expected 2 arguments but got 1"),
	]

	@Test("a turn that finds fewer elements than the loop needs is an error that says how many it needs", arguments: HeapMode.allCases)
	func tooFew(_ mode: HeapMode) throws {
		for testCase in ForLoopBindingSemanticsTests.shortOfElements {
			let run = try runProgram(testCase.source, mode)
			let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
			#expect(fault.typeName == "X::AdHoc", "\(testCase.source.debugDescription): \(fault.typeName)")
			#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
			#expect(run.probes == testCase.probes, "\(testCase.source.debugDescription): \(run.probes)")
		}
	}
}
