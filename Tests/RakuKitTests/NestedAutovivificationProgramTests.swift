// Subscripts of several dimensions on arrays and hashes, `@a[i;j]` and
// `%h{a;b}`: what they give, the levels that an assignment makes, and their
// adverbs.
//
// Expected values come from running the language, not from the code under
// test. For `:!exists` and for binding to a hash slice the programs expect
// what the other forms of them do.

import RakuKit
import Testing

// Binding a variable to an element makes nothing; an assignment to the
// variable makes the containers on the way, and the element is then the same
// container as the variable.
@Suite("Programs: binding to a nested element")
struct NestedBindingProgramTests {
	static let containerCases: [PrintedCase] = [
		PrintedCase(
			"my $u; my $e := $u<a><b>; say $u.raku; $e = 42; say $u.raku; say $u<a><b> =:= $e",
			"Any\n${:a(${:b(42)})}\nTrue\n"),
		PrintedCase(
			"my %h; my $e := %h<a><b>; say %h.raku; $e = 42; say %h.raku; say %h<a><b> =:= $e",
			"{}\n{:a(${:b(42)})}\nTrue\n"),
		PrintedCase(
			"my $u; my $e := $u[1][2]; say $u.raku; $e = 42; say $u.raku; say $u[1][2] =:= $e",
			"Any\n$[Any, [Any, Any, 42]]\nTrue\n"),
		PrintedCase(
			"my @a; my $e := @a[1][2]; say @a.raku; $e = 42; say @a.raku; say @a[1][2] =:= $e",
			"[]\n[Any, [Any, Any, 42]]\nTrue\n"),
		PrintedCase("my $u; my $e := $u<a><b>; say $u<a>:exists; say $u<a><b>:exists", "False\nFalse\n"),
	]

	@Test("nothing is made until the variable is assigned", arguments: NestedBindingProgramTests.containerCases)
	func containers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let writeCases: [PrintedCase] = [
		PrintedCase("my $u; my $e := $u<a><b>; $e = 1; say $u.raku", "${:a(${:b(1)})}\n"),
		PrintedCase("my @a; my $e := @a[1][2]; $e = 5; say @a.raku", "[Any, [Any, Any, 5]]\n"),
		PrintedCase("my %h; my $e := %h<a><b><c>; $e = 3; say %h.raku", "{:a(${:b(${:c(3)})})}\n"),
		PrintedCase("my $u; $u<a> := 5; say $u.raku", "${:a(5)}\n"),
		PrintedCase("my @a; @a[1][0] := 5; say @a.raku", "[Any, [5]]\n"),
		PrintedCase("my $u; $u[0] := 5; say $u.raku", "$[5]\n"),
		PrintedCase("my $u; $u<a><b> = 2; say $u.raku", "${:a(${:b(2)})}\n"),
		PrintedCase("my $u; $u[0] = 1; say $u.raku", "$[1]\n"),
		PrintedCase("my $u; push $u<a>, 1; say $u.raku", "${:a($[1])}\n"),
	]

	@Test("a write through the variable or the subscript makes the whole path", arguments: NestedBindingProgramTests.writeCases)
	func writes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let readCases: [PrintedCase] = [
		PrintedCase("my $u; my $e = $u<a><b>; say $u.raku", "Any\n"),
		PrintedCase("my $u; my $v = $u<a><b><c>; say $u.raku", "Any\n"),
		PrintedCase("my $u; my $v = $u[1][2]; say $u.raku", "Any\n"),
		PrintedCase("my $u; sub f($x) {}; f($u<a>); say $u.raku", "Any\n"),
		PrintedCase("my $u; sub f($x is rw) {}; f($u<a>); say $u.raku", "Any\n"),
		PrintedCase("my %h; my $v := %h<x>; say %h.elems", "0\n"),
		PrintedCase("my @a; my $v := @a[3]; say @a.elems", "0\n"),
		PrintedCase("my $u; say $u<a>:exists; say $u<a><b>:exists; say $u.raku", "False\nFalse\nAny\n"),
		PrintedCase("my $u; $u<a><b>:delete; say $u.raku", "Any\n"),
		PrintedCase("my $u; for $u<a> { }; say $u.raku", "Any\n"),
	]

	@Test("reading, passing on and binding one level make nothing", arguments: NestedBindingProgramTests.readCases)
	func reads(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a hash subscript of several dimensions")
struct HashDimensionProgramTests {
	static let readCases: [PrintedCase] = [
		// Always a list, also for single keys
		PrintedCase("my %h = a => {x => 1}; say %h{'a';'x'}.raku", "(1,)\n"),
		PrintedCase("my %h = a => {x => 1}; say %h{'a';}", "{x => 1}\n"),
		PrintedCase("my %h = a => {x => 1, y => 2}, b => {x => 3, y => 4}; say %h{<a b>; 'x'}", "(1 3)\n"),
		PrintedCase("my %h = a => {x => 1, y => 2}, b => {x => 3, y => 4}; say %h{<a b>; <x y>}", "(1 2 3 4)\n"),
		PrintedCase("my %h = a => {x => 1}, b => {x => 3}; say %h{*; 'x'}.sort", "(1 3)\n"),
		PrintedCase("my %h; my $v = %h{'a';'b'}; say %h.elems", "0\n"),
	]

	@Test("reading gives a list and makes no level", arguments: HashDimensionProgramTests.readCases)
	func reading(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let writeCases: [PrintedCase] = [
		PrintedCase("my %h; my $r = (%h{'a';'b'} = 5, 6); say $r; say %h", "(5)\n{a => {b => 5}}\n"),
		PrintedCase("my %h; %h{<a b>; <x y>} = 1, 2, 3, 4; say %h<a><x>, %h<a><y>, %h<b><x>, %h<b><y>", "1234\n"),
		PrintedCase("my %h; %h{'a';'b';'c'} = 1; say %h", "{a => {b => {c => 1}}}\n"),
		PrintedCase("my %h; %h{*; 'x'} = 1; say %h.elems", "0\n"),
		PrintedCase("my %h = a => {}, b => {}; %h{*; 'x'} = 1, 2; say %h.values.map(*<x>).sort", "(1 2)\n"),
		// A list in a container is one key, and code is not called
		PrintedCase("my %h; my $l = <a b>; %h{$l; 'x'} = 1; say %h.elems; say %h{'a b'}<x>", "1\n1\n"),
		PrintedCase("my %h; my $c = sub { print 'called ' }; %h{$c; 'x'} = 1; say %h.elems", "1\n"),
		PrintedCase("my $u; $u{'a';'b'} = 1; say $u.^name; say $u<a><b>", "Hash\n1\n"),
	]

	@Test("an assignment makes the missing levels", arguments: HashDimensionProgramTests.writeCases)
	func writing(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let adverbCases: [PrintedCase] = [
		PrintedCase(
			"my %h = a => {x => 1}; say %h{'a'; 'x'}:exists; say %h{'a'; 'y'}:exists; say %h{'a'; 'x'}:!exists",
			"True\nFalse\nFalse\n"),
		PrintedCase("my %h = a => {x => 1}; say %h{'a'; <x y>}:exists", "(True False)\n"),
		PrintedCase("my %h; say %h{'q'; 'r'}:exists; say %h.elems", "False\n0\n"),
		PrintedCase(
			"my %h = a => {x => 1}; try { %h{'a'; 'x'}:delete }; say $!.^name; say %h", "X::Multi::NoMatch\n{a => {x => 1}}\n"),
		PrintedCase("my %h = a => {x => 1}; try { %h{'a'; 'x'}:k }; say $!.^name", "X::Multi::NoMatch\n"),
	]

	@Test("only :exists is taken", arguments: HashDimensionProgramTests.adverbCases)
	func adverbs(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [PrintedCase] = [
		PrintedCase("my %h = a => [1]; try { %h{'a'; 0} = 2 }; say $!.defined", "True\n"),
		PrintedCase("my %h; try { %h{'a';'b'} := 1 }; say $!.^name", "X::Bind::Slice\n"),
		PrintedCase("my %h; try { %h{'a';'b'}++ }; say $!.defined", "True\n"),
		PrintedCase("my @m; try { @m[0;*] := 1 }; say $!.^name", "X::Bind::Slice\n"),
	]

	@Test("what a slice cannot do", arguments: HashDimensionProgramTests.refusedCases)
	func refused(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: an array subscript of several dimensions")
struct ArrayDimensionProgramTests {
	static let assignmentCases: [PrintedCase] = [
		PrintedCase("my @e; @e[0,1;0] = 7, 8; say @e", "[[7] [8]]\n"),
		PrintedCase("my @e; @e[1;2] = 7; say @e", "[(Any) [(Any) (Any) 7]]\n"),
		PrintedCase("my @e; @e[1;0,1] = 7; say @e", "[(Any) [7 (Any)]]\n"),
		PrintedCase("my @e; @e[*;0] = 7; say @e.elems", "0\n"),
		PrintedCase("my @e; @e[0;*] = 7; say @e", "[[7]]\n"),
		PrintedCase("my @a = [1,2], [3,4]; @a[*;0] = 7, 8, 9; say @a", "[[7 2] [8 4]]\n"),
		// The values on the right are all taken before the first is written
		PrintedCase("my @e; @e[0,1;0] = 7, 8; @e[0,1;0] = @e[1,0;0]; say @e", "[[8] [7]]\n"),
	]

	@Test("an assignment makes the missing levels and fills the places in order", arguments: ArrayDimensionProgramTests.assignmentCases)
	func assignment(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let readCases: [PrintedCase] = [
		PrintedCase(
			"my @a = [1,2], [3,4]; say @a[0;*-1].raku; say @a[*-1;*-1].raku; say @a[(0,);1].raku", "(2,)\n(4,)\n(2,)\n"),
		PrintedCase("my @a = [1,2], [3,4]; say @a[5;0].raku; say @a[0;8,9].raku; say @a.elems", "Any\n(Any, Any)\n2\n"),
	]

	@Test("a dimension that may pick several gives a list, and reading makes nothing", arguments: ArrayDimensionProgramTests.readCases)
	func reading(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let dimensionCases: [PrintedCase] = [
		// Code gives the indices of its dimension, a list of them too
		PrintedCase("my @a = [1,2,3],[4,5,6]; say @a[{0,1};0]; say @a[0;{0,1}]; say @a[0;*-1]", "(1 4)\n(1 2)\n(3)\n"),
		// A lazy dimension stops at the first element that is missing, a finite one does not
		PrintedCase("my @a = [1,2,3],[4,5,6]; say @a[0;lazy 1..4]", "(2 3)\n"),
		PrintedCase("my @a = [1,2,3],[4,5,6]; say @a[0..5;0]", "(1 4 (Any) (Any) (Any) (Any))\n"),
	]

	@Test("code, a lazy range and a long range as a dimension", arguments: ArrayDimensionProgramTests.dimensionCases)
	func dimensions(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let endlessCases: [PrintedCase] = [
		PrintedCase("my @a = [1,2,3],[4,5,6]; say @a[0;1..*]", "(2 3)\n"),
		PrintedCase("my @a = [1,2,3],[4,5,6]; say @a[1..*;0]", "(4)\n"),
		PrintedCase("my @a = [1,2,3],[4,5,6]; @a[0;1..*] = 8,9; say @a", "[[1 8 9] [4 5 6]]\n"),
	]

	@Test(
		"a dimension without an end is cut at the end of its level", .timeLimit(.minutes(1)),
		arguments: ArrayDimensionProgramTests.endlessCases)
	func endless(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let adverbCases: [PrintedCase] = [
		PrintedCase(
			"my @a = [1,2], [3,4]; say @a[0;1]:exists; say @a[0;5]:exists; say @a[5;0]:exists; say @a.elems",
			"True\nFalse\nFalse\n2\n"),
		PrintedCase("my @a = [1,2], [3,4]; say @a[0;1]:k; say @a[0;1]:v; say @a[0;1]:kv; say @a[0;1]:p", "(0 1)\n2\n((0 1) 2)\n(0 1) => 2\n"),
		PrintedCase("my @a = [1,2], [3,4]; say (@a[0;5]:k).raku; say (@a[5;0]:v).raku; say (@a[0;5]:p).raku", "()\n()\n()\n"),
		PrintedCase("my @a = [1,2], [3,4]; say @a[0;1]:delete; say @a[0;1]:exists; say @a", "2\nFalse\n[[1] [3 4]]\n"),
		// A missing element of a row that exists, and one of a missing row
		PrintedCase(
			"my @a = [1,2], [3,4]; say (@a[0;5]:delete).raku; say (@a[5;0]:delete).raku; say @a", "Any\nNil\n[[1 2] [3 4]]\n"),
		// An adverb turned off reads the element
		PrintedCase(
			"my @a = [1,2], [3,4]; say @a[1;0]:!k; say @a[1;0]:!v; say @a[1;0]:!kv; say @a[1;0]:!p; say @a[1;0]:!delete; say @a.elems",
			"3\n3\n3\n3\n3\n2\n"),
		PrintedCase("my @a = [1,2], [3,4]; say @a[1;0]:!exists; say @a[1;5]:!exists; say @a[1;0]:exists(False)", "False\nTrue\nFalse\n"),
	]

	@Test("adverbs with single indices", arguments: ArrayDimensionProgramTests.adverbCases)
	func adverbs(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [PrintedCase] = [
		PrintedCase("my @a = [1,2], [3,4]; try { @a[0;1]:exists:kv }; say $!.^name", "X::Multi::NoMatch\n"),
		PrintedCase("my @a = [1,2], [3,4]; try { @a[0;1]:zorp }; say $!.^name", "X::Multi::NoMatch\n"),
		PrintedCase(
			"my @a = [1,2], [3,4]; try { my $x = @a[*;0]:exists; $x.sink }; say $!.^name; say $!.message",
			"X::NYI\n:exists on multi-dimensional slices not yet implemented. Sorry.\n"),
		PrintedCase("my @a = [1,2], [3,4]; my $x = (@a[0;\"1\"]:delete); say $x.defined; say $x.exception.^name", "False\nX::NYI\n"),
	]

	@Test("adverbs that are not taken", arguments: ArrayDimensionProgramTests.refusedCases)
	func refused(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
