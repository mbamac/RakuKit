// What an item container does to a `Range`, a `Seq` and a hash, and what a
// `Slip` does among the arguments of a slurpy parameter, in both heap modes.
//
// An item (`$(...)`, a scalar variable, a parameter `$x`, the result of a
// routine that is a variable) is one element: a loop over it has one turn,
// and the thing that is walked is the container's content. The runtime has
// no built-in library, so a `Slip` here is made by the prefix `|` or by a
// condition that did not run, and what is printed is read back as values.
//
// The programs that print with the library, the forms of `Slip` and `Range`
// and the arrays of one element are in
// `Tests/Vectors/programs/item-and-slip.txt`. Expected values come from
// running the language; the programs are in
// `scripts/vectors/programs/item-and-slip.programs` and in further program
// lists kept outside the repository.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

@Suite("Compiled programs: an item that can be walked is one element")
struct ItemSemanticsTests {
	static let loops: [ProbeCase] = [
		// Without a container the elements are walked
		ProbeCase("for 1..3 { probe($_) }; 0", 0, probes: [1, 2, 3]),
		ProbeCase("sub f { 1..3 }; for f() { probe($_) }; 0", 0, probes: [1, 2, 3]),
		// In a container the whole thing is one turn
		ProbeCase("for $(1..3) { probe($_) }; 0", 0, probes: [.type("Range")]),
		ProbeCase("my $r = 1..3; for $r { probe($_) }; 0", 0, probes: [.type("Range")]),
		ProbeCase("for $(gather { take 1; take 2 }) { probe($_) }; 0", 0, probes: [.type("Seq")]),
		ProbeCase("my %h = a => 1; for $(%h) { probe($_) }; 0", 0, probes: [.hash(["a"], [1])]),
		ProbeCase("my %h = a => 1; for %h { probe($_) }; 0", 0, probes: [.pair("a", 1)]),
		// The result of a routine that is a variable, and a parameter
		ProbeCase("sub f { my $r = 1..3; $r }; for f() { probe($_) }; 0", 0, probes: [.type("Range")]),
		ProbeCase("sub f { my $r = 1..3; return $r }; for f() { probe($_) }; 0", 0, probes: [.type("Range")]),
		ProbeCase("sub g($x) { for $x { probe($_) } }; g(1..3); 0", 0, probes: [.type("Range")]),
		ProbeCase("my $f = -> $x { for $x { probe($_) } }; $f(1..3); 0", 0, probes: [.type("Range")]),
		ProbeCase("sub g($x) { for $x { probe($_) } }; g((1,2)); 0", 0, probes: [.list([1, 2])]),
	]

	@Test("a loop over an item has one turn, and over the thing itself a turn for every element", arguments: HeapMode.allCases, ItemSemanticsTests.loops)
	func loop(_ mode: HeapMode, _ testCase: ProbeCase) throws {
		try expectProbes(testCase, mode)
	}

	static let values: [ValueCase] = [
		ValueCase("my @a = 1, $(1..3), 4; @a", .array([1, .type("Range"), 4])),
		ValueCase("my @a = 1, 1..3, 4; @a", .array([1, .type("Range"), 4])),
	]

	@Test("an item among the elements of a list is one element", arguments: HeapMode.allCases, ItemSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

@Suite("Compiled programs: a Slip among the arguments of a slurpy parameter")
struct SlipArgumentSemanticsTests {
	static let values: [ValueCase] = [
		// A Slip that is an argument gives its elements to every form of slurpy parameter, in a container or not
		ValueCase("sub s(*@a) { @a }; my $s = |(1,2); s($s, 3)", .array([1, 2, 3])),
		ValueCase("sub s(+@a) { @a }; my $s = |(1,2); s($s, 3)", .array([1, 2, 3])),
		ValueCase("sub s(**@a) { @a }; my $s = |(1,2); s($s, 3)", .array([1, 2, 3])),
		// The one argument of `+@a` and `**@a` that is a Slip is taken apart
		ValueCase("sub s(*@a) { @a }; my $s = |(1,2); s($s)", .array([1, 2])),
		ValueCase("sub s(+@a) { @a }; my $s = |(1,2); s($s)", .array([1, 2])),
		ValueCase("sub s(**@a) { @a }; my $s = |(1,2); s($s)", .array([1, 2])),
		// An empty Slip gives nothing
		ValueCase("sub s(*@a) { @a }; s((if 0 { 1 }), 3)", .array([3])),
		ValueCase("sub s(+@a) { @a }; s((if 0 { 1 }), 3)", .array([3])),
		ValueCase("sub s(**@a) { @a }; s((if 0 { 1 }), 3)", .array([3])),
		ValueCase("sub s(+@a) { @a }; s((if 0 { 1 }))", .array([])),
		// The number of arguments is counted before the Slip is taken apart
		ValueCase("sub s(+@a) { @a }; s((if 0 { 1 }), (1,2))", .array([.list([1, 2])])),
		// A parameter that is not slurpy takes the Slip whole; a slurpy one after it takes the elements
		ValueCase("sub p($x) { $x.WHAT }; my $s = |(1,2); p($s)", .type("Slip")),
		ValueCase("sub q($x, *@r) { @r }; my $s = |(1,2); q(0, $s, 3)", .array([1, 2, 3])),
		// An element of an array that holds a Slip stays one element
		ValueCase("sub s(*@a) { @a }; my @a; @a[0] = |(1,2); @a[1] = 3; s(@a)", .array([.slip([1, 2]), 3])),
		// A list made with a comma takes the Slip apart as it is made
		ValueCase("my $s = |(1,2); (1, $s, 3)", .list([1, 1, 2, 3])),
	]

	@Test("a Slip that is an argument of a slurpy parameter gives its elements", arguments: HeapMode.allCases, SlipArgumentSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let loops: [ProbeCase] = [
		// The element of an array that holds a Slip is taken apart by the last parameter of a loop
		ProbeCase("my @a; @a[0] = |(1,2); @a[1] = 3; for @a -> *@x { probe(@x) }; 0", 0, probes: [.array([1, 2]), .array([3])]),
		ProbeCase("my @a; @a[0] = |(1,2); @a[1] = 3; for @a -> +@x { probe(@x) }; 0", 0, probes: [.array([1, 2]), .array([3])]),
		ProbeCase("my @a; @a[0] = |(1,2); @a[1] = 3; for @a -> **@x { probe(@x) }; 0", 0, probes: [.array([1, 2]), .array([3])]),
	]

	@Test("the last parameter of a loop takes the elements of a Slip that is in the array", arguments: HeapMode.allCases, SlipArgumentSemanticsTests.loops)
	func loop(_ mode: HeapMode, _ testCase: ProbeCase) throws {
		try expectProbes(testCase, mode)
	}
}
