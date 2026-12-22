// Slices of arrays: assignment and binding through nested and lazy lists of
// indices, how a lazy index is cut short, `**`, the slice of a buffer, and
// what a negative index does.
//
// Expected values come from running the language, not from the code under
// test. Where the language fails for a form that must work here (a range from
// `*`, a lazy slip among the indices, `:=` to `**`) the programs expect the
// behaviour that is meant.

import RakuKit
import Testing

@Suite("Programs: assignment and binding through a slice")
struct SliceAssignmentProgramTests {
	static let assignmentCases: [PrintedCase] = [
		PrintedCase(
			#"my @a = 11..15; say (@a[1,(lazy 3,4,5)] = "a"...*).raku; say @a.raku"#,
			"(\"a\", (\"b\", \"c\"))\n[11, \"a\", 13, \"b\", \"c\"]\n"),
		PrintedCase(
			#"my @a = 11..15; say (@a[lazy 1,2,(4,5),4,5] = "a"...*).raku; say @a.raku"#,
			"(\"a\", \"b\", (\"e\", \"d\"), \"e\")\n[11, \"a\", \"b\", 14, \"e\", \"d\"]\n"),
		PrintedCase("my @a = 1,2,3; @a[1,2] = (5, (6, 7)); say @a.raku", "[1, 5, (6, 7)]\n"),
		PrintedCase("my @a = 1,2,3; say (@a[0,(1,2)] = 7,8,9).raku; say @a.raku", "(7, (8, 9))\n[7, 8, 9]\n"),
		// A list of targets that holds lists of targets
		PrintedCase(#"my ($a,$b,$c,$d); ($a,($b,($c,)),$d) = 1,2,3,4; say "$a $b $c $d""#, "1 2 3 4\n"),
		// Every value is taken before the first element is written
		PrintedCase("my @a = 1,2,3; @a[0,1] = @a[1,0]; say @a", "[2 1 3]\n"),
		PrintedCase("my @a = 1,2,3; @a[0,1] = flat @a[1,0]; say @a", "[2 1 3]\n"),
		PrintedCase("my @a = 1,2,3; @a[*] = @a.reverse; say @a", "[3 2 1]\n"),
		PrintedCase("my @a; @a[1..3] = 1,2,3; say @a.raku", "[Any, 1, 2, 3]\n"),
		// An endless index does not make the array longer
		PrintedCase("my @a = 1,2; @a[1..*] = 7,8,9; say @a.raku", "[1, 7]\n"),
		PrintedCase("my @a; @a[1..*] = 7,8,9; say @a.elems", "0\n"),
		PrintedCase("my @a = 1,2,3; @a[*-1] = 9; say @a", "[1 2 9]\n"),
	]

	@Test("assignment through nested and lazy indices", arguments: SliceAssignmentProgramTests.assignmentCases)
	func assignment(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let bindingCases: [PrintedCase] = [
		PrintedCase(
			#"my @a = 11..15; say (@a[1,(lazy 3,4,5),2] := "a"...*).raku; say @a.raku"#,
			"(\"a\", (\"b\", \"c\"), \"d\")\n[11, \"a\", \"d\", \"b\", \"c\"]\n"),
		PrintedCase(
			#"my @a = 11..15; say (@a[lazy 1,2,(4,5),4,5] := "a"...*).raku; say @a.raku"#,
			"(\"a\", \"b\", (\"c\", \"d\"), \"e\", \"f\")\n[11, \"a\", \"b\", 14, \"e\", \"f\"]\n"),
		// A lazy index at the top makes the array longer
		PrintedCase(
			#"my @a = 11..15; @a[lazy 1,2,7,8] := "a"...*; say @a.raku"#,
			"[11, \"a\", \"b\", 14, 15, Any, Any, \"c\", \"d\"]\n"),
		PrintedCase(#"my @a = 11..15; @a[1..*] := "a"...*; say @a.raku"#, "[11, \"a\", \"b\", \"c\", \"d\"]\n"),
		PrintedCase(#"my @a = 11..15; my @i := (1,(2,3)); say (@a[@i] := <a b>).raku"#, "(\"a\", (\"b\", Nil))\n"),
	]

	@Test("binding through nested and lazy indices", arguments: SliceAssignmentProgramTests.bindingCases)
	func binding(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [PrintedCase] = [
		PrintedCase("my @a = 1,2; my $x = 5; try { @a[*] := $x }; say $!.^name; say @a", "X::Bind::Slice\n[1 2]\n"),
		PrintedCase("my %h = a => 1; try { %h{*} := 1 }; say $!.^name", "X::Bind::Slice\n"),
		PrintedCase("my @a = 1,2; try { @a[] := 1 }; say $!.^name", "X::Bind::ZenSlice\n"),
	]

	@Test("a whole slice takes no binding", arguments: SliceAssignmentProgramTests.refusedCases)
	func refused(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: how far a lazy index reaches")
struct CutLazyIndexProgramTests {
	static let cases: [PrintedCase] = [
		// A range from * to * is the whole list
		PrintedCase("say (0,1)[* .. *]", "(0 1)\n"),
		PrintedCase("my @a = 1,2,3; say @a[* .. 1]", "(1 2)\n"),
		PrintedCase("my @a = 1,2,3; say @a[* .. *]", "(1 2 3)\n"),
		// A lazy slip among the indices makes the list of them lazy
		PrintedCase("my @idx3 := 0,1,2,|(lazy 3,4),5,6; say <a b>[@idx3]", "(a b)\n"),
		PrintedCase("say <a b>[0, 1, 2, |(lazy 3, 4), 5, 6]", "(a b)\n"),
		// A lazy index stops at the first element that does not exist, a hole too
		PrintedCase("my @a = 1,2,3; @a[1]:delete; say @a[lazy 0..3]", "(1)\n"),
		PrintedCase("my @a = 1,2,3; say @a[lazy 1..9]", "(2 3)\n"),
		// An endless range is cut at the end of the array, a finite one is not
		PrintedCase("my @a = 1,2,3; say @a[2..*]; say @a[2..5].raku", "(3)\n(3, Any, Any, Any)\n"),
		PrintedCase("my @a = 1,2,3; say @a[1, 2..*]", "(2 (3))\n"),
	]

	@Test("a lazy index is cut short", arguments: CutLazyIndexProgramTests.cases)
	func reach(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: stars and sublists in a slice")
struct SliceShapeProgramTests {
	static let cases: [PrintedCase] = [
		// A star among the indices is the sublist of every position
		PrintedCase("my @a = 1,2,3; say @a[*,0].raku", "((1, 2, 3), 1)\n"),
		PrintedCase("my @a = 1,2,3; say @a[*,(*,1)].raku", "((1, 2, 3), ((1, 2, 3), 2))\n"),
		// A sublist with no index is left out
		PrintedCase("my @a = 1,2,3; say @a[1,(lazy 7,8)].raku", "(2,)\n"),
		PrintedCase("my @a = 1,2,3; say @a[0,(),(1,())].raku", "(1, (2,))\n"),
	]

	@Test("the result has the shape of the indices", arguments: SliceShapeProgramTests.cases)
	func shapes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the subscript with two stars")
struct LeafSliceProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my @a = 0,[1,[2,{a=>3}]],$(4,5); say @a[**].raku", "(0, 1, 2, :a(3), 4, 5).Seq\n"),
		PrintedCase("my @a; say @a[**].raku", "().Seq\n"),
		PrintedCase("my @a = 1,2,3; $_++ for @a[**]; say @a", "[2 3 4]\n"),
		PrintedCase(
			"my @a = 1,2,3; my $h = **; say @a[$h]; say @a[**]:k; say @a[**]:delete; say @a",
			"(1 2 3)\n(1 2 3)\n(1 2 3)\n[1 2 3]\n"),
		PrintedCase("my @a = 1,2; try { @a[**] = 9,8 }; say $!.^name; say @a", "X::Assignment::RO\n[1 2]\n"),
		PrintedCase("my @a = 1,2; try { @a[**] := 1 }; say $!.^name; say @a", "X::Bind::Slice\n[1 2]\n"),
	]

	@Test("it reads the leaves, writes through them, and takes no assignment or binding", arguments: LeafSliceProgramTests.cases)
	func leaves(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a slice of a buffer")
struct BufferSliceProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $b = Buf.new(0,0,0); $b[0,1] = 2,3; say $b.list", "(2 3 0)\n"),
		PrintedCase("my $b = Buf.new(1,2,3); say $b[0,2]", "(1 3)\n"),
	]

	@Test("it reads and writes the bytes", arguments: BufferSliceProgramTests.cases)
	func buffers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a negative index")
struct NegativeIndexProgramTests {
	static let failureCases: [PrintedCase] = [
		PrintedCase(
			"my @a = 1,2,3; my $i = -1; my $f = @a[$i]; say $f.^name; say $f.defined; say $f.exception.^name; say $f.exception.what; say $f.exception.got; say $f.exception.range",
			"Failure\nFalse\nX::OutOfRange\nIndex\n-1\n0..^Inf\n"),
		PrintedCase(
			"my @a = 1,2,3; my $i = -1; my $f = (@a[$i] := 9); say $f.^name; say $f.exception.^name; say $f.exception.got; say @a",
			"Failure\nX::OutOfRange\n-1\n[1 2 3]\n"),
		PrintedCase("my @a = 1,2,3; my $i = -1; say @a[$i] // 'd'", "d\n"),
		PrintedCase("my @a = 1,2,3; say @a[-0.5]", "1\n"),
	]

	@Test("reading and binding give a Failure", arguments: NegativeIndexProgramTests.failureCases)
	func failures(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let thrownCases: [PrintedCase] = [
		PrintedCase("my @a = 1,2,3; my $i = -1; try { @a[$i] := 9; }; say $!.^name; say @a", "X::OutOfRange\n[1 2 3]\n"),
		PrintedCase("my @a = 1,2,3; my $i = -1; try { @a[$i] = 9; }; say $!.^name; say $!.got; say @a", "X::OutOfRange\n-1\n[1 2 3]\n"),
		// An assignment is thrown also where its value is read
		PrintedCase(
			"my @a = 1,2,3; my $i = -1; try { my $r = (@a[$i] = 9); say 'read' }; say $!.^name; say @a",
			"X::OutOfRange\n[1 2 3]\n"),
		PrintedCase("my @a = 1,2,3; my $i = -1; try { @a[$i] += 1 }; say $!.^name", "X::OutOfRange\n"),
		PrintedCase("my @a = 1,2,3; try { sink @a[*-5] }; say $!.what; say $!.got", "Effective index\n-2\n"),
		PrintedCase(#"my @a = 1,2,3; my $i = "-1"; try { sink @a[$i] }; say $!.^name"#, "X::OutOfRange\n"),
		PrintedCase("my @a; my $neg = -1; try { sink @a[$neg][0]:exists }; say $!.^name", "X::OutOfRange\n"),
		PrintedCase("my $u; my $i = -1; try { $u[$i] = 5 }; say $!.^name", "X::OutOfRange\n"),
		// The value held in a variable is enough under `try` and `use fatal`
		PrintedCase("my @a = 1,2,3; my $i = -1; try { my $w = @a[$i]; say 'no' }; say $!.^name", "X::OutOfRange\n"),
		PrintedCase("my @a = 1,2,3; my $i = -1; try { use fatal; my $w = @a[$i]; say 'no' }; say $!.^name", "X::OutOfRange\n"),
		PrintedCase("my @a = 1,2,3; my $i = -1; try { say @a[$i] // 'd' }", "d\n"),
		PrintedCase("my @a = 1,2,3; my $i = -1; try { sink @a[0,$i] }; say $!.^name; say @a", "X::OutOfRange\n[1 2 3]\n"),
		PrintedCase("my @a = 1,2,3; my $i = -1; try { @a[$i]:delete; }; say $!.^name; say @a", "X::OutOfRange\n[1 2 3]\n"),
	]

	@Test("assigning, using the value and asking below it throw", arguments: NegativeIndexProgramTests.thrownCases)
	func thrown(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let quietCases: [PrintedCase] = [
		PrintedCase("my @a = 1,2,3; my $i = -1; say @a[$i]:exists; say (@a[$i]:k).raku", "False\n()\n"),
		PrintedCase("my $u; my $i = -1; say $u[$i].raku; say $u.raku; say ($u[$i]).^name", "Any\nAny\nAny\n"),
		PrintedCase("my $u; say $u[5].raku; say $u[*-1].raku; say $u[1.5].raku", "Any\nAny\nAny\n"),
		PrintedCase("my Int $u; my $i = -1; say $u[$i].raku", "Any\n"),
		PrintedCase(#"say ("a".."z")[3]:exists; say ("a".."z")[30]:exists"#, "True\nFalse\n"),
	]

	@Test("asking about it, and reading below an undefined variable, are no errors", arguments: NegativeIndexProgramTests.quietCases)
	func quiet(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
