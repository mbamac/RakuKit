// What compiled programs do with a `Seq` nobody reads, with the parameters
// `+@a` and `**@a` (in procedures, blocks and `for`), and with `take` of an
// empty `Slip`, in both heap modes. The runtime has no built-in library, so
// everything here is made of `gather`, `take`, ranges and the `probe`
// routine of the tests, which records the order in which things run.
//
// Slurpy parameters and `take` allocate while the arguments are being
// bound, which is what the stress mode is there to check: an argument that
// is a `Seq` is produced in the middle of binding.
//
// Expected values come from running the language; the programs are in
// `t/agents/test-writer/e12b/cases.txt`. Where this program differs from the
// language on purpose (`+@a` of one `Seq` is an `Array`, a procedure that
// returns a `Seq` kept in a variable is run), no case is listed.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

@Suite("Compiled programs: a Seq nobody reads")
struct SeqSinkSemanticsTests {
	static let cases: [ProbeCase] = [
		// A gather as a statement runs to its end
		ProbeCase("gather { probe(1); take 1; probe(2) }; 5", 5, probes: [1, 2]),
		// A procedure that returns a Seq, called as a statement
		ProbeCase("sub f { gather { probe(3); take 1 } }; f(); 5", 5, probes: [3]),
		ProbeCase("sub f { gather { probe(4); take 1 } }; f() if True; 5", 5, probes: [4]),
		// As the last statement of the block of a loop or of a condition
		ProbeCase("sub f { gather { probe(5); take 1 } }; for 1..2 { f() }; 5", 5, probes: [5, 5]),
		ProbeCase("sub f { gather { probe(6); take 1 } }; if True { f() }; 5", 5, probes: [6]),
		ProbeCase("sub f { gather { probe(7); take 1 } }; for 1..2 { 0; f() }; 5", 5, probes: [7, 7]),
		// A Seq that is kept, or part of a list, does not run
		ProbeCase("sub f { gather { probe(8); take 1 } }; f(), f(); 5", 5, probes: []),
		ProbeCase("my $s = gather { probe(9); take 1 }; $s; 5", 5, probes: []),
		ProbeCase("$(gather { probe(10); take 1 }); 5", 5, probes: []),
		// A Seq that is read runs when it is read, and once
		ProbeCase("my @a = gather { probe(11); take 1; take 2 }; @a", .array([1, 2]), probes: [11]),
		ProbeCase("my @a = gather { probe(12); take 1 }; @a; @a; 5", 5, probes: [12]),
		// The last statement of the unit is the value of the unit, not sunk
		ProbeCase("gather { probe(13); take 1 }", .type("Seq"), probes: []),
	]

	@Test("the result of a call or a gather that nobody reads is produced to its end", arguments: HeapMode.allCases, SeqSinkSemanticsTests.cases)
	func sunk(_ mode: HeapMode, _ testCase: ProbeCase) throws {
		try expectProbes(testCase, mode)
	}
}

@Suite("Compiled programs: take of a Slip")
struct TakeSlipSemanticsTests {
	static let cases: [ValueCase] = [
		// An empty Slip gives nothing, the way Empty does
		ValueCase("my @a = gather { take 1; take (if False { 1 }); take 2 }; @a", .array([1, 2])),
		ValueCase("my @a = gather { take (if False { 1 }); take 5 }; @a", .array([5])),
		// A list is one element
		ValueCase("my @a = gather { take 1; take (2, 3); take 4 }; @a", .array([1, .list([2, 3]), 4])),
	]

	@Test("a Slip taken gives its elements, an empty one gives none", arguments: HeapMode.allCases, TakeSlipSemanticsTests.cases)
	func taken(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

@Suite("Compiled programs: slurpy parameters +@a and **@a")
struct SlurpySemanticsTests {
	static let values: [ValueCase] = [
		// +@a: one argument that can be walked is taken apart, one level
		ValueCase("sub f(+@a) { @a }; f((1,2),3)", .array([.list([1, 2]), 3])),
		ValueCase("sub f(+@a) { @a }; f((1,2))", .array([1, 2])),
		ValueCase("sub f(+@a) { @a }; f(1,2)", .array([1, 2])),
		ValueCase("sub f(+@a) { @a }; f([1,2])", .array([1, 2])),
		ValueCase("sub f(+@a) { @a }; f($(1,2))", .array([.list([1, 2])])),
		ValueCase("sub f(+@a) { @a }; f(1..3)", .array([1, 2, 3])),
		ValueCase("sub f(+@a) { @a }; f()", .array([])),
		ValueCase("sub f(+@a) { @a }; f(5)", .array([5])),
		// A Seq as the one argument is produced to its end
		ValueCase("sub f(+@a) { @a }; f(gather { take 1; take 2 })", .array([1, 2])),
		ValueCase("sub f(+@a) { @a }; f(gather { take 1; take (2, 3); take 4 })", .array([1, .list([2, 3]), 4])),
		// **@a: every argument is one element
		ValueCase("sub f(**@a) { @a }; f((1,2),3)", .array([.list([1, 2]), 3])),
		ValueCase("sub f(**@a) { @a }; f((1,2))", .array([.list([1, 2])])),
		ValueCase("sub f(**@a) { @a }; f(1,2)", .array([1, 2])),
		ValueCase("sub f(**@a) { @a }; f([1,2])", .array([.array([1, 2])])),
		ValueCase("sub f(**@a) { @a }; f(1..3)", .array([.type("Range")])),
		ValueCase("sub f(**@a) { @a }; f()", .array([])),
		// The array is a copy of what was passed
		ValueCase("sub f(+@a) { @a[0] = 9; 0 }; my @z = 1,2; f(@z); @z", .array([1, 2])),
		ValueCase("sub f(+@a) { @a[0] = 9; 0 }; my @z = 1,2; f(@z, 5); @z", .array([1, 2])),
		// After a positional parameter
		ValueCase("sub f($x, +@a) { @a }; f(0, (1,2))", .array([1, 2])),
		ValueCase("sub f($x, +@a) { @a }; f(0, (1,2), 3)", .array([.list([1, 2]), 3])),
		ValueCase("sub f($x, +@a) { @a }; f(0)", .array([])),
		// In a block
		ValueCase("my $b = -> +@a { @a }; $b((1,2))", .array([1, 2])),
		ValueCase("my $b = -> +@a { @a }; $b(1,(2,3))", .array([1, .list([2, 3])])),
		ValueCase("my $b = -> **@a { @a }; $b((1,2))", .array([.list([1, 2])])),
	]

	@Test("a slurpy parameter takes the arguments the way its form says", arguments: HeapMode.allCases, SlurpySemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("a Seq passed as the one argument is produced once, whatever the order of its work and the body's", arguments: HeapMode.allCases)
	func seqIsProducedOnce(_ mode: HeapMode) throws {
		let run = try runProgram("sub f(+@a) { probe(0); @a }; f(gather { probe(1); take 1; probe(2); take 2 })", mode)
		#expect(run.value == .array([1, 2]), "\(run.summary)")
		#expect(run.probes.sorted { "\($0)" < "\($1)" } == [0, 1, 2], "\(run.probes)")
	}

	static let loops: [ProbeCase] = [
		ProbeCase("for (1,2),(3,4) -> +@a { probe(@a) }; 0", 0, probes: [.array([1, 2]), .array([3, 4])]),
		ProbeCase("for (1,2),(3,4) -> **@a { probe(@a) }; 0", 0, probes: [.array([.list([1, 2])]), .array([.list([3, 4])])]),
		ProbeCase("for (1,2),3 -> *@a { probe(@a) }; 0", 0, probes: [.array([1, 2]), .array([3])]),
		ProbeCase(
			"for (1..2), [3,4], $(5,6) -> +@a { probe(@a) }; 0", 0,
			probes: [.array([1, 2]), .array([3, 4]), .array([.list([5, 6])])]),
		ProbeCase(
			"for (1..2), [3,4], $(5,6) -> **@a { probe(@a) }; 0", 0,
			probes: [.array([.type("Range")]), .array([.array([3, 4])]), .array([.list([5, 6])])]),
		// After positional parameters the array is empty and the step is their number
		ProbeCase("for 1, 2, 3 -> $a, *@b { probe($a); probe(@b) }; 0", 0, probes: [1, .array([]), 2, .array([]), 3, .array([])]),
		ProbeCase("for (1,2), 3 -> $a, +@b { probe($a); probe(@b) }; 0", 0, probes: [.list([1, 2]), .array([]), 3, .array([])]),
		// The array of the loop is a copy
		ProbeCase("my @x = 1,2; for @x -> *@a { @a[0] = 7 }; @x", .array([1, 2]), probes: []),
		ProbeCase("for gather { take (1,2); take 3 } -> +@a { probe(@a) }; 0", 0, probes: [.array([1, 2]), .array([3])]),
	]

	@Test("the last parameter of a for loop may be slurpy", arguments: HeapMode.allCases, SlurpySemanticsTests.loops)
	func loop(_ mode: HeapMode, _ testCase: ProbeCase) throws {
		try expectProbes(testCase, mode)
	}
}
