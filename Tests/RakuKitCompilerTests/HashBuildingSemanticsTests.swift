// How a compiled hash is built from a list of elements, in both heap modes.
//
// There are two rules. Braces (`{ ... }`) flatten their elements the way a
// slurpy parameter `*@a` does, and then read what is left one level deep:
// a pair is a key and a value, a hash that is not in a container gives its
// pairs, anything else is a key followed by a value. Assignment (`%h = ...`)
// and `%( ... )` read the elements one level deep without flattening. What
// is in a container (`$(...)`, a scalar variable) is one element in both.
//
// The runtime has no built-in library, so a key that is a list or a hash
// (whose text comes from the library) is not used here; the programs with
// such keys, and the printed hashes, are in
// `Tests/Vectors/programs/hash-building.txt`.
//
// Expected values come from running the language; the programs are in
// `scripts/vectors/programs/hash-building.programs`. The order of the keys
// shown is the order they were stored in, which the language does not fix.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

@Suite("Compiled programs: a hash made with braces")
struct BraceHashSemanticsTests {
	static let values: [ValueCase] = [
		// A list of words, written in a list or in nested lists, is flattened
		ValueCase("my $h = { nums => 1, <a b c d> }; $h", .hash(["nums", "a", "c"], [1, "b", "d"])),
		ValueCase("my $h = { nums => 1, (<a b>, <c d>) }; $h", .hash(["nums", "a", "c"], [1, "b", "d"])),
		ValueCase("my $h = { nums => 1, ((<a b>), (<c d>,)) }; $h", .hash(["nums", "a", "c"], [1, "b", "d"])),
		ValueCase("my $h = { nums => 1, (1, (2, (3, 4))) }; $h", .hash(["nums", "1", "3"], [1, 2, 4])),
		// An array and what its elements make
		ValueCase("my $h = { nums => 1, [<a b>] }; $h", .hash(["nums", "a"], [1, "b"])),
		ValueCase("my $h = { nums => 1, ([1,2],[3,4]) }; $h", .hash(["nums", "1", "3"], [1, 2, 4])),
		ValueCase("my @arr = <p q>; my $h = { nums => 1, @arr }; $h", .hash(["nums", "p"], [1, "q"])),
		// A range, a hash that is not in a container, pairs, a slip, a bound list
		ValueCase("my $h = { nums => 1, 1..4 }; $h", .hash(["nums", "1", "3"], [1, 2, 4])),
		ValueCase("my %src = u => 1; my $h = { nums => 1, %src }; $h", .hash(["nums", "u"], [1, 1])),
		ValueCase("my $h = { nums => 1, (a => 1, b => 2) }; $h", .hash(["nums", "a", "b"], [1, 1, 2])),
		ValueCase("my $h = { nums => 1, [a => 1, b => 2] }; $h", .hash(["nums", "a", "b"], [1, 1, 2])),
		ValueCase("my $h = { nums => 1, |<a b> }; $h", .hash(["nums", "a"], [1, "b"])),
		ValueCase("my $l := <m n>; my $h = { nums => 1, $l }; $h", .hash(["nums", "m"], [1, "n"])),
		// The value of a pair stays what it is
		ValueCase("my $h = { k => (1,2) }; $h", .hash(["k"], [.list([1, 2])])),
		ValueCase("my $h = { k => [1,2] }; $h", .hash(["k"], [.array([1, 2])])),
		// Elements after the flattened ones are still read in order
		ValueCase("my $h = { c => 3, <a b>, 'd', 4 }; $h", .hash(["c", "a", "d"], [3, "b", 4])),
		// A large flattened range, in a heap that collects before every allocation
		ValueCase("my $h = { x => 0, 1..200 }; $h.elems", 101),
		ValueCase("my $h = { x => 0, 1..200 }; $h<199>", 200),
	]

	@Test("braces flatten their elements and then read them one level deep", arguments: HeapMode.allCases, BraceHashSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let oddNumbers: [RuntimeErrorCase] = [
		// What is flattened leaves a key without a value
		RuntimeErrorCase("my $h = { nums => 1, [<a b>], 3 }", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		RuntimeErrorCase("my $h = { nums => 1, (1,2), 5 }", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		// What is in a container is one element, so it is a key without a value
		RuntimeErrorCase("my $h = { nums => 1, $(<a b>) }", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		RuntimeErrorCase("my $sc = <s t>; my $h = { nums => 1, $sc }", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		RuntimeErrorCase("my $h = { nums => 1, $(a => 1, b => 2) }", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		RuntimeErrorCase("my %src = u => 1; my $item = %src; my $h = { nums => 1, $item }", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
	]

	@Test("what braces leave without a value, or keep in a container, is an odd number of elements", arguments: HeapMode.allCases, BraceHashSemanticsTests.oddNumbers)
	func oddNumber(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		let firstLine = fault.message.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
		#expect(firstLine == testCase.message, "\(testCase.source.debugDescription): \(firstLine)")
	}
}

@Suite("Compiled programs: a hash made by assignment")
struct AssignedHashSemanticsTests {
	static let values: [ValueCase] = [
		// A pair, a hash that is not in a container: pairs; a list or an array alone: the elements
		ValueCase("my %src = u => 1; my %h = nums => 1, %src; %h", .hash(["nums", "u"], [1, 1])),
		ValueCase("my %h = [<a b>]; %h", .hash(["a"], ["b"])),
		// One element on the right side is read even when it is in a container
		ValueCase("my $sc = <s t>; my %h = $sc; %h", .hash(["s"], ["t"])),
		ValueCase("my $sc = <s t>; %( $sc )", .hash(["s"], ["t"])),
		ValueCase("%( <a b c d> )", .hash(["a", "c"], ["b", "d"])),
		ValueCase("%( [<a b>] )", .hash(["a"], ["b"])),
		// A list that is the value of a pair stays a list, and as a value it stays one
		ValueCase("my %h = 'k', (1,2), 'z', 4; %h", .hash(["k", "z"], [.list([1, 2]), 4])),
		// An array of pairs
		ValueCase("my @p = a => 1, b => 2; my %h = @p; %h", .hash(["a", "b"], [1, 2])),
		// The hash is read while it is being replaced
		ValueCase("my %h = a => 5; %h = z => %h<a>, y => 2; %h", .hash(["z", "y"], [5, 2])),
		ValueCase("my %h = a => 1; %h = %h, b => 2; %h", .hash(["a", "b"], [1, 2])),
		ValueCase("my %h = a => 1, b => 2; my %g = %h; %g<a> = 9; %h<a>", 1),
	]

	@Test("assignment reads the elements one level deep and does not flatten them", arguments: HeapMode.allCases, AssignedHashSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let oddNumbers: [RuntimeErrorCase] = [
		// A list, an array, a range and a list of pairs are one element each: a key without a value
		RuntimeErrorCase("my %h = nums => 1, <a b c d>", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		RuntimeErrorCase("my %h = nums => 1, [<a b>]", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		RuntimeErrorCase("my @arr = <p q>; my %h = nums => 1, @arr", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		RuntimeErrorCase("my %h = nums => 1, 1..4", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		RuntimeErrorCase("my %h = nums => 1, (a => 1, b => 2)", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		RuntimeErrorCase("my %h = nums => 1, (1, (2, (3, 4)))", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		// A hash in a container is a key, not its pairs
		RuntimeErrorCase("my %src = u => 1; my $item = %src; my %h = nums => 1, $item", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		// The same in `%( )`
		RuntimeErrorCase("my $h = %( nums => 1, <a b c d> )", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		RuntimeErrorCase("my $h = %( nums => 1, [<a b>] )", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
	]

	@Test("what assignment finds as one element without a value is an odd number of elements", arguments: HeapMode.allCases, AssignedHashSemanticsTests.oddNumbers)
	func oddNumber(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		let firstLine = fault.message.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
		#expect(firstLine == testCase.message, "\(testCase.source.debugDescription): \(firstLine)")
	}

	@Test("a hash that failed to fill keeps what it had", arguments: HeapMode.allCases)
	func failedFillKeepsTheHash(_ mode: HeapMode) throws {
		let run = try runProgram("my %h = a => 1; try { %h = nums => 1, <a b c d> }; %h", mode)
		#expect(run.value == .hash(["a"], [1]), "\(run.summary)")
	}
}
