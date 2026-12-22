// `splice` on arrays: the type and the default of what it gives back, the
// forms of its arguments, its errors with their fields, and the array left as
// it was after an error.
//
// Expected values come from running the language, not from the code under
// test. Where the elements put in are a list that is not copied by the
// language, the program expects new elements, as `push` makes them.

import RakuKit
import Testing

@Suite("Programs: what splice gives back")
struct SpliceResultProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my @a = 1..5; my $r = @a.splice(1, 2); say $r.^name; say $r; say @a", "Array\n[2 3]\n[1 4 5]\n"),
		PrintedCase("my @a = 1..5; my $r = splice(@a, 1, 2); say $r; say @a", "[2 3]\n[1 4 5]\n"),
		PrintedCase(
			"my Int @a = 1..5; say @a.splice(0, 1).^name; say @a.splice(0, 0).^name; say @a.splice(0, 0).elems",
			"Array[Int]\nArray[Int]\n0\n"),
		PrintedCase("my @a is default(42) = 1, 2, 3; my $r = @a.splice(0, 1); say $r[5]", "42\n"),
		PrintedCase("my @a = 1, 2; say @a.splice(2).raku; say @a.raku", "[]\n[1, 2]\n"),
		// A removed element stays the same container
		PrintedCase("my @a = 1, 2, 3; my $x := @a[1]; my $r := @a.splice(1, 1); $x = 9; say $r", "[9]\n"),
	]

	@Test("the result is a new array of the type of the array, with its default", arguments: SpliceResultProgramTests.cases)
	func results(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let subclassCases: [PrintedCase] = [
		PrintedCase("class A is Array {}; my $a = A.new(1, 2, 3); say $a.splice(0, 1).^name", "A\n")
	]

	@Test(
		"the result of a subclass of Array is of that class",
		.disabled("a subclass of Array cannot be constructed yet"),
		arguments: SpliceResultProgramTests.subclassCases
	)
	func subclass(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the arguments of splice")
struct SpliceArgumentProgramTests {
	static let rangeCases: [PrintedCase] = [
		PrintedCase("my @a = 1, 2, 3; say @a.splice; say @a.elems", "[1 2 3]\n0\n"),
		PrintedCase("my @a = 1, 2, 3; say splice(@a); say @a.elems", "[1 2 3]\n0\n"),
		PrintedCase("my @a = 1..5; say @a.splice(2); say @a", "[3 4 5]\n[1 2]\n"),
		PrintedCase("my @a = 1..5; say @a.splice(*, 0, 9).elems; say @a", "0\n[1 2 3 4 5 9]\n"),
		PrintedCase("my @a = 1..5; say @a.splice(2, *); say @a", "[3 4 5]\n[1 2]\n"),
		PrintedCase("my @a = 1..5; say @a.splice(3, 100); say @a", "[4 5]\n[1 2 3]\n"),
		// Code for the offset is called with the count, code for the size with what is left
		PrintedCase("my @a = 1..5; say @a.splice({ say $_; 1 }, { say $_; 2 }); say @a", "5\n4\n[2 3]\n[1 4 5]\n"),
		PrintedCase("my @a = 1..5; say @a.splice(*, { say $_; 0 }).elems", "0\n0\n"),
		PrintedCase("my @a = 1..5; say @a.splice(<1>, True); say @a", "[2]\n[1 3 4 5]\n"),
		// What code answers for the offset is taken as an integer
		PrintedCase("my @a = 1,2,3; @a.splice({ 1.9 }, 0, 9); say @a; say @a.splice({ 1.9 }, 1); say @a", "[1 9 2 3]\n[9]\n[1 2 3]\n"),
	]

	@Test("the offset and the size may be missing, a star or code", arguments: SpliceArgumentProgramTests.rangeCases)
	func ranges(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let insertedCases: [PrintedCase] = [
		// One positional argument gives its elements, in a container too
		PrintedCase("my @a = 1, 2; my $n = (7, 8); @a.splice(1, 0, $n); say @a", "[1 7 8 2]\n"),
		PrintedCase("my @a = 1, 2; @a.splice(1, 0, $[7, 8]); say @a", "[1 7 8 2]\n"),
		PrintedCase("my @a = 1, 2; @a.splice(1, 0, $(7..9)); say @a", "[1 7 8 9 2]\n"),
		// Several arguments are one element each
		PrintedCase("my @a = 1, 2; @a.splice(1, 0, (7, 8), (9,)); say @a.raku", "[1, (7, 8), (9,), 2]\n"),
		PrintedCase("my @a = 1, 2; my %h = x => 1; @a.splice(1, 0, %h); say @a.raku", "[1, {:x(1)}, 2]\n"),
		PrintedCase("my @a = 1, 2; @a.splice(1, 0, (x => 3)); say @a.raku", "[1, :x(3), 2]\n"),
		PrintedCase("my @a = 1, 2; @a.splice(1, 0, set(1)); say @a.elems; say @a[1].^name", "3\nSet\n"),
		PrintedCase("my @a = 1, 2; @a.splice(1, 0, Nil); say @a.raku", "[1, Any, 2]\n"),
		PrintedCase("my @a = 1, 2; @a.splice(1, 0, Empty); say @a.raku", "[1, 2]\n"),
		PrintedCase("my @a = 1, 2; @a.splice(1, 0, 1, (lazy 3, 4)); say @a.elems", "4\n"),
		// What is put in is copied into new elements
		PrintedCase("my @n = 7, 8; my @a = 1, 2, 3; @a.splice(1, 1, @n); @a[1] = 5; say @n; say @a", "[7 8]\n[1 5 8 3]\n"),
		PrintedCase("my @a = 1, 2, 3; @a.splice(1, 1, (7, 8)); @a[1] = 5; say @a", "[1 5 8 3]\n"),
	]

	@Test("the values put in", arguments: SpliceArgumentProgramTests.insertedCases)
	func inserted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the errors of splice")
struct SpliceErrorProgramTests {
	static let rangeCases: [PrintedCase] = [
		PrintedCase(
			"my @a = 1, 2, 3; try { @a.splice(7) }; say $!.^name; say $!.what; say $!.got; say $!.range; say @a",
			"X::OutOfRange\nOffset argument to splice\n7\n0..3\n[1 2 3]\n"),
		PrintedCase(
			"my @a = 1, 2, 3; try { @a.splice(-1) }; say $!.^name; say $!.got; say $!.range; say @a",
			"X::OutOfRange\n-1\n0..3\n[1 2 3]\n"),
		PrintedCase(
			"my @a = 1, 2, 3; try { @a.splice(1, -1) }; say $!.^name; say $!.what; say $!.got; say $!.range; say @a",
			"X::OutOfRange\nSize argument to splice\n-1\n0..^2\n[1 2 3]\n"),
		// The offset is checked before the size
		PrintedCase("my @a = 1, 2, 3; try { @a.splice(7, -1) }; say $!.what; say @a", "Offset argument to splice\n[1 2 3]\n"),
	]

	@Test("an offset or a size out of range", arguments: SpliceErrorProgramTests.rangeCases)
	func ranges(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let sourceCases: [PrintedCase] = [
		PrintedCase(
			"my @a = 1, 2, 3; try { @a.splice(0, 0, 1..*) }; say $!.^name; say $!.action; say $!.what; say @a",
			"X::Cannot::Lazy\nsplice in\nArray\n[1 2 3]\n"),
		PrintedCase("my Int @a = 1, 2; try { @a.splice(0, 0, 1..*) }; say $!.what", "Array[Int]\n"),
		// The offset is checked before the source
		PrintedCase("my @a = 1, 2, 3; try { @a.splice(7, 0, 1..*) }; say $!.^name; say @a", "X::OutOfRange\n[1 2 3]\n"),
	]

	@Test("a lazy source is refused", arguments: SpliceErrorProgramTests.sourceCases)
	func lazySources(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeCases: [PrintedCase] = [
		PrintedCase(
			"""
			my Int @a = 1, 2; try { @a.splice(0, 0, "a") }; say $!.^name; say $!.action; say $!.got.^name;
			say $!.expected.^name; say $!.message; say @a
			""",
			"X::TypeCheck::Splice\nsplice\nStr\nInt\nType check failed in splice; expected Int but got Str (Str)\n[1 2]\n"),
		PrintedCase("my Int @a = 1, 2; try { @a.splice(0, 1, 3, \"a\") }; say $!.^name; say @a", "X::TypeCheck::Splice\n[1 2]\n"),
		PrintedCase(
			"my Int @a = 1, 2; try { @a.splice(0, 0, Nil) }; say $!.^name; say $!.got.^name; say @a",
			"X::TypeCheck::Splice\nAny\n[1 2]\n"),
		PrintedCase("my Int @a = 1, 2; try { @a.splice(0, 0, \"a\") }; say $! ~~ X::TypeCheck", "True\n"),
	]

	@Test("a value of another type is refused and the array stays", arguments: SpliceErrorProgramTests.typeCases)
	func types(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let receiverCases: [PrintedCase] = [
		PrintedCase("my $u; try { splice $u, 0, 0, 1 }; say $!.^name; say $u.defined", "X::Multi::NoMatch\nFalse\n"),
		PrintedCase("try { (1, 2).splice(0) }; say $!.^name", "X::Multi::NoMatch\n"),
	]

	@Test("only an array can be spliced", arguments: SpliceErrorProgramTests.receiverCases)
	func receivers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
