// What compiled arrays and lists do: making them, indexing, the elements an
// assignment makes visible, copies against shared arrays, the one-argument
// rule of assignment and of the array constructor, `Nil` as an element, a
// conditional that gives nothing, and the containers of the elements. Every
// test that does not depend on the heap runs in both heap modes; the large
// arrays are the ones that cross the size of a small object.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/lists.programs`, and each row below is
// one of their programs or a variation of one. A list is `.list`, an array
// `.array`, an empty result of a conditional `.slip`; an element an array
// never assigned reads as `.type("Any")`.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

@Suite("Compiled programs: arrays and lists")
struct ListSemanticsTests {
	static let values: [ValueCase] = [
		// Making them
		ValueCase("my @a = (1,2,3); @a", .array([1, 2, 3])),
		ValueCase("my @a = 1,2,3; @a", .array([1, 2, 3])),
		ValueCase("my @a = 5; @a", .array([5])),
		ValueCase("my @a = (); @a", .array([])),
		ValueCase("my @a; @a", .array([])),
		ValueCase("(1,2,3)", .list([1, 2, 3])),
		ValueCase("(1,2)", .list([1, 2])),
		ValueCase("()", .list([])),
		ValueCase("(1,)", .list([1])),
		ValueCase("[1,2]", .array([1, 2])),
		ValueCase("[]", .array([])),
		ValueCase("<a b c>", .list(["a", "b", "c"])),
		ValueCase("(1, 'a', 2.5)", .list([1, "a", .rat("5", "2")])),
		ValueCase("my $s = (1,2,3); $s", .list([1, 2, 3])),
		ValueCase("my $s = 1,2,3; $s", 1),
		ValueCase("1, 2", .list([1, 2])),
		// One argument that is a list or an array is taken apart
		ValueCase("my @a = (1,2),(3,4); @a", .array([.list([1, 2]), .list([3, 4])])),
		ValueCase("my @a = [1,2],[3,4]; @a", .array([.array([1, 2]), .array([3, 4])])),
		ValueCase("my @a = [1,2]; @a", .array([1, 2])),
		ValueCase("my @a = (1,2),; @a", .array([.list([1, 2])])),
		ValueCase("my @b = (1,(2,3)); @b", .array([1, .list([2, 3])])),
		ValueCase("[(1,2)]", .array([1, 2])),
		ValueCase("[(1,2),]", .array([.list([1, 2])])),
		ValueCase("[()]", .array([])),
		ValueCase("[[]]", .array([])),
		ValueCase("[1, [2, 3]]", .array([1, .array([2, 3])])),
		ValueCase("(1, (2, 3))", .list([1, .list([2, 3])])),
		ValueCase("((),)", .list([.list([])])),
		// An array copied, an array shared
		ValueCase("my @a = 1,2; my @b = @a, 3; @b", .array([.array([1, 2]), 3])),
		ValueCase("my $s = (1,2); my @b = $s, 3; @b", .array([.list([1, 2]), 3])),
		ValueCase("my @a = 1,2,3; my @b = @a; @b[0] = 9; @a", .array([1, 2, 3])),
		ValueCase("my @a = 1,2,3; my @b = @a; @b[0] = 9; @b", .array([9, 2, 3])),
		ValueCase("my @a = 1,2,3; my $x = @a; $x[0] = 9; @a", .array([9, 2, 3])),
		ValueCase("my @a = 1,2,3; my @b = 4,5; @a = @b; @b[0] = 0; @a", .array([4, 5])),
		ValueCase("my @a = 1,2,3; @a = 7; @a", .array([7])),
		ValueCase("my @a = 1,2,3; my $e = @a[0]; $e = 9; @a", .array([1, 2, 3])),
		ValueCase("my @a = 1,2; (@a = 3,4)", .array([3, 4])),
		// Indexes
		ValueCase("my @a = 1,2,3; @a[1]", 2),
		ValueCase("my @a = 1,2,3; @a[0]", 1),
		ValueCase("my @a = 1,2,3; @a[2]", 3),
		ValueCase("(1,2,3)[1]", 2),
		ValueCase("my @a = 1,2,3; my $i = 1.7; @a[$i]", 2),
		ValueCase("my @a = 1,2,3; @a[0] = 9; @a", .array([9, 2, 3])),
		ValueCase("my @a = 1,2,3; @a[0] = 9; @a[0] + @a[1]", 11),
		ValueCase("my @a = (1,2),(3,4); @a[1][0]", 3),
		ValueCase("my @a = [1,2],[3,4]; @a[1][0]", 3),
		ValueCase("5[0]", 5),
		ValueCase("'abc'[0]", "abc"),
		ValueCase("my $x = 5; $x[0]", 5),
		// Past the end
		ValueCase("my @a = 1,2,3; @a[5]", .type("Any")),
		ValueCase("my @a = 1,2,3; my $i = 5; @a[$i]", .type("Any")),
		ValueCase("my @a = 1,2,3; @a[5]; @a", .array([1, 2, 3])),
		ValueCase("my @a = 1,2,3; @a[3]; @a", .array([1, 2, 3])),
		ValueCase("(1,2,3)[5]", .nilValue),
		ValueCase("my @a = 1,2,3; @a[5] = 9; @a", .array([1, 2, 3, .type("Any"), .type("Any"), 9])),
		ValueCase("my @a = 1,2,3; @a[3] = 4; @a", .array([1, 2, 3, 4])),
		ValueCase("my @a; @a[2] = 'x'; @a", .array([.type("Any"), .type("Any"), "x"])),
		ValueCase("my @a; @a[0] = 1; @a[1] = 2; @a", .array([1, 2])),
		// How many elements: what a list holds, element by element
		ValueCase("(Nil,)", .list([.nilValue])),
		ValueCase("(1, Nil, 2)", .list([1, .nilValue, 2])),
		ValueCase("my $x = (1,2,3); $x", .list([1, 2, 3])),
		// Types
		ValueCase("(1,2).WHAT", .type("List")),
		ValueCase("[1,2].WHAT", .type("Array")),
		ValueCase("<a b>.WHAT", .type("List")),
		ValueCase("my @a; @a.WHAT", .type("Array")),
		ValueCase("().WHAT", .type("List")),
		ValueCase("(1).WHAT", .type("Int")),
		ValueCase("(1,).WHAT", .type("List")),
		ValueCase("<a>.WHAT", .type("Str")),
		// Several targets
		ValueCase("my $a; my $b; ($a, $b) = 1, 2; $a", 1),
		ValueCase("my $a; my $b; ($a, $b) = 1, 2; $b", 2),
		ValueCase("my $a = 1; my $b = 2; ($a, $b) = ($b, $a); $a * 10 + $b", 21),
		ValueCase("my $c; my @d; ($c, @d) = 1, 2, 3; $c", 1),
		ValueCase("my $c; my @d; ($c, @d) = 1, 2, 3; @d", .array([2, 3])),
		ValueCase("my $x; ($x) = 5; $x", 5),
		ValueCase("my $a = 1; my $b = 2; my $l = ($a, $b); $a = 9; $l", .list([9, 2])),
		// Nil as an element and as a value
		ValueCase("my @a = Nil; @a", .array([.type("Any")])),
		ValueCase("my @a = Nil, Nil; @a", .array([.type("Any"), .type("Any")])),
		ValueCase("my @a = 1,2; @a[1] = Nil; @a", .array([1, .type("Any")])),
		ValueCase("my @a = 1,2; @a[0] = Nil; @a[0].WHAT", .type("Any")),
		ValueCase("my $x = 5; $x = Nil; $x", .type("Any")),
		ValueCase("my $x = Nil; $x", .type("Any")),
		// A conditional that gives nothing
		ValueCase("(if 0 { 1 })", .slip([])),
		ValueCase("(if 1 { 1 })", 1),
		ValueCase("(if 0 { 1 } else { 2 })", 2),
		ValueCase("(unless 1 { 1 })", .slip([])),
		ValueCase("(unless 0 { 5 })", 5),
		ValueCase("(if 0 { 1 } elsif 0 { 2 })", .slip([])),
		ValueCase("(if 1 { })", .nilValue),
		ValueCase("my @a = (if 0 { 1 }); @a", .array([])),
		ValueCase("(1, (if 0 { 2 }), 3)", .list([1, 3])),
		ValueCase("my $x = (if 0 { 1 }); $x", .slip([])),
	]

	@Test("an array or a list has the elements and the type the language gives it", arguments: HeapMode.allCases, ListSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let printing: [PrintingCase] = [
		PrintingCase(source: "my @a = 1,2,3; say @a", says: [[.array([1, 2, 3])]]),
		PrintingCase(source: "say (1,2); say (); say [1,2]; say []", says: [[.list([1, 2])], [.list([])], [.array([1, 2])], [.array([])]]),
		PrintingCase(source: "my @a = 1,2; say @a, 3", says: [[.array([1, 2]), 3]]),
		PrintingCase(source: "say 1, (2, 3)", says: [[1, .list([2, 3])]]),
		PrintingCase(source: "say (if 0 { 1 })", says: [[.slip([])]]),
	]

	@Test("a list passed to a procedure arrives as one argument per element", arguments: HeapMode.allCases, ListSemanticsTests.printing)
	func listsArrive(_ mode: HeapMode, _ testCase: PrintingCase) throws {
		let run = try runProgram(testCase.source, mode)
		#expect(run.failure == nil, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(run.says == testCase.says, "\(testCase.source.debugDescription)")
	}

	static let faults: [RuntimeErrorCase] = [
		// The subscript itself gives a `Failure`; the error comes when the value is used.
		RuntimeErrorCase(source: "my @a = 1,2,3; my $i = -1; @a[$i] + 1", typeName: "X::OutOfRange", message: "Index out of range. Is: -1, should be in 0..^Inf"),
		RuntimeErrorCase(source: "my @a = 1,2,3; @a[*-9] + 1", typeName: "X::OutOfRange", message: "Effective index out of range. Is: -6, should be in 0..^Inf"),
		RuntimeErrorCase(source: "my $l = (1,2,3); $l[0] = 9", typeName: "X::Assignment::RO", message: ""),
	]

	@Test("an index that is wrong, or a list that is assigned to, is an error of the program", arguments: HeapMode.allCases, ListSemanticsTests.faults)
	func faultsOfLists(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		if !testCase.message.isEmpty {
			#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
		}
	}

	@Test("a literal negative index is found when compiling", arguments: HeapMode.allCases)
	func negativeLiteralIndex(_ mode: HeapMode) throws {
		let run = try runProgram("1;\nmy @a = 1,2,3;\n@a[-1]", mode)
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Obsolete")
		#expect(failure.primary.line == 3)
	}

	@Test("an empty word list is a compile error", arguments: HeapMode.allCases)
	func emptyWordList(_ mode: HeapMode) throws {
		let run = try runProgram("1;\n<>", mode)
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Obsolete")
		#expect(failure.primary.line == 2)
	}

	@Test("the index of an array that grows is read after the growth", arguments: HeapMode.allCases)
	func largeArrays(_ mode: HeapMode) throws {
		let run = try runProgram("""
			my @a;
			@a[1500] = 7;
			@a[0] = 1;
			@a[1023] = 2;
			@a[1500] * 100 + @a[1023] * 10 + @a[0]
			""", mode)
		#expect(run.value == 721, "\(run.summary)")
		let neighbours = try runProgram("my @a; @a[1500] = 7; @a[1499]", mode)
		#expect(neighbours.value == .type("Any"), "\(neighbours.summary)")
	}

	@Test("a value read from beyond the end is a copy: assigning to it does not touch the array, assigning to the index does", arguments: HeapMode.allCases)
	func readingBeyondTheEnd(_ mode: HeapMode) throws {
		let copy = try runProgram("my @a = 1,2; my $e = @a[5]; $e = 9; @a", mode)
		#expect(copy.value == .array([1, 2]), "\(copy.summary)")
		let direct = try runProgram("my @a = 1,2; @a[5] = 9; @a", mode)
		#expect(direct.value == .array([1, 2, .type("Any"), .type("Any"), .type("Any"), 9]), "\(direct.summary)")
	}

	@Test("the same variable can be an array, grow and be read again in one program", arguments: HeapMode.allCases)
	func growingAndReading(_ mode: HeapMode) throws {
		let run = try runProgram("my @a = 1; @a[1] = 2; @a[2] = 3; @a[0] + @a[1] + @a[2]", mode)
		#expect(run.value == 6, "\(run.summary)")
		let whole = try runProgram("my @a = 1; @a[1] = 2; @a[2] = 3; @a", mode)
		#expect(whole.value == .array([1, 2, 3]), "\(whole.summary)")
	}
}
