// The methods and routines of arrays with a shape, of one dimension and of
// more, run as whole programs through the public API. With two or more
// dimensions the number of elements is the first dimension, and the other
// methods go over the leaves row by row.
//
// Expected values come from running the language. Where the language dies
// inside (`clone` of one dimension, `head`, `first` and `tail` without an
// argument, methods of a native array of two dimensions, smartmatch of two
// shaped arrays), the results are those over the leaves.

import RakuKit
import Testing

@Suite("Programs: methods of an array with a shape of one dimension")
struct ShapedArrayOneDimensionMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a[3] = 3, 1, 2; say @a.elems; say @a.end; say @a.Int; say +@a; say ?@a; say @a.keys.raku"#, "3\n2\n3\n3\nTrue\n(0, 1, 2).Seq\n"),
		PrintedCase(#"my @a[3] = 3, 1, 2; say @a.sort; say @a.join("|"); say @a.sum; say @a.map(* * 2); say @a.grep(* > 1)"#, "(1 2 3)\n3|1|2\n6\n(6 2 4)\n(3 2)\n"),
		PrintedCase(#"my @a[3] = 3, 1, 2; say @a.reverse; say @a.reverse.^name; say @a.rotate"#, "(2 1 3)\nSeq\n(1 2 3)\n"),
		PrintedCase(#"my int @a[3] = 3, 1, 2; say @a.reverse.raku; say @a.rotate.raku"#, "array[int].new(:shape(3,), [2, 1, 3])\narray[int].new(:shape(3,), [1, 2, 3])\n"),
		PrintedCase(#"my @a[3] = 3, 1, 2; say @a.head; say @a.tail; say @a.first; say @a.first(* < 2); say @a.head(2)"#, "3\n2\n3\n1\n(3 1)\n"),
		PrintedCase(#"my @a[2] = 3, 1; say @a.kv.raku; say @a.pairs; say @a.antipairs"#, "(0, 3, 1, 1).Seq\n(0 => 3 1 => 1)\n(3 => 0 1 => 1)\n"),
		PrintedCase(#"my @a[3] = 3, 1, 2; say @a; say @a.gist; say @a.raku; say @a.Str"#, "[3 1 2]\n[3 1 2]\nArray.new(:shape(3,), [3, 1, 2])\n3 1 2\n"),
		PrintedCase(#"my @a[2] = 1, 2; my @w := @a.Array; say @w.shape; @w[0] = 9; say @w; say @a"#, "(*)\n[9 2]\n[1 2]\n"),
		PrintedCase(#"my @a[2]; @a[0] = 1; say @a.List.raku; @a[1] = 5; say @a».succ.raku"#, "(1, Any)\n(2, 6)\n"),
		PrintedCase(#"my @a[3] = 3, 1, 2; @a .= sort; say @a; @a .= reverse; say @a; @a .= map(* + 1); say @a; say @a.shape"#, "[1 2 3]\n[3 2 1]\n[4 3 2]\n(3)\n"),
		PrintedCase(#"my @a[2] = 1, 2; my $c = @a.clone; $c[0] = 9; say $c.shape; say @a; say $c"#, "(2)\n[1 2]\n[9 2]\n"),
		PrintedCase(#"my @a[2] = 1, 2; my @b[2] = 1, 2; say @a eqv @b; say @a eqv (1, 2); say @a === @a; say @a === @b; say @a.eager === @a; say @a.is-lazy"#, "True\nFalse\nTrue\nFalse\nTrue\nFalse\n"),
		PrintedCase(#"my Int @a[2]; say @a.of.^name; say @a.default.^name; say @a.Array.^name"#, "Int\nInt\nArray[Int]\n"),
	]

	@Test("methods go over the elements of one dimension", arguments: ShapedArrayOneDimensionMethodProgramTests.cases)
	func methods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

private let grid = #"my @a[2;2] = <a b>, <c d>; "#
private let numbers = #"my @n[2;2] = (4, 1), (3, 2); "#

@Suite("Programs: methods of an array with a shape of two dimensions")
struct ShapedArrayLeafMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(grid + #"say @a.elems; say @a.end; say @a.Int; say +@a; say ?@a"#, "2\n1\n2\n2\nTrue\n"),
		PrintedCase(grid + #"say @a.keys.raku"#, "((0, 0), (0, 1), (1, 0), (1, 1)).Seq\n"),
		PrintedCase(grid + #"say @a.values; say @a.map(* x 2); say @a.grep(/c/).elems; say @a.join("|"); say @a.Str"#, "(a b c d)\n(aa bb cc dd)\n1\na|b|c|d\na b c d\n"),
		PrintedCase(grid + #"say @a.flat; say @a.List; say @a.Array; say @a.Seq; say |@a; say elems(@a)"#, "(a b c d)\n(a b c d)\n[a b c d]\n(a b c d)\nabcd\n2\n"),
		PrintedCase(grid + #"say @a.kv.raku"#, "((0, 0), \"a\", (0, 1), \"b\", (1, 0), \"c\", (1, 1), \"d\").Seq\n"),
		PrintedCase(grid + #"say @a.pairs; say @a.antipairs; say @a.invert"#, "((0 0) => a (0 1) => b (1 0) => c (1 1) => d)\n(a => (0 0) b => (0 1) c => (1 0) d => (1 1))\n(a => (0 0) b => (0 1) c => (1 0) d => (1 1))\n"),
		PrintedCase(grid + #"say @a.grep("c", :k); say @a.first("c", :k); say @a.first("b", :p)"#, "(2)\n2\n1 => b\n"),
		PrintedCase(grid + #"say @a.head; say @a.first; say @a.tail; say @a.head(2); say @a.skip(3)"#, "a\na\nd\n(a b)\n(d)\n"),
		PrintedCase(numbers + #"say @n.sum; say [+] @n; say @n.reduce(* - *); say @n.min; say @n.max; say @n.minmax; say @n.sort"#, "10\n10\n-2\n1\n4\n1..4\n(1 2 3 4)\n"),
		PrintedCase(numbers + #"say @n.unique; say @n.rotor(2); say @n.batch(3); say @n.combinations(3).elems; say @n.permutations.elems"#, "(4 1 3 2)\n((4 1) (3 2))\n((4 1 3) (2))\n4\n24\n"),
		PrintedCase(numbers + #"say @n.Set.elems; say @n.classify(* %% 2).elems; say @n.pick(*).sum; say @n.roll(5).elems; say (@n Z (1, 2, 3, 4)).elems"#, "4\n2\n10\n5\n4\n"),
		PrintedCase(numbers + #"say (any(@n) == 3).so; sub f(*@x) { @x }; say f(@n); say @n.produce(* + *)"#, "True\n[4 1 3 2]\n(4 5 8 10)\n"),
		PrintedCase(grid + #"say @a.reduce(&infix:<~>); say @a.produce(&infix:<~>)"#, "abcd\n(a ab abc abcd)\n"),
		PrintedCase(grid + #"say keys(@a).elems; say values(@a); say join(",", @a); say map(* x 2, @a)"#, "4\n(a b c d)\na,b,c,d\n(aa bb cc dd)\n"),
		PrintedCase(numbers + #"say sum(@n); say sort(@n); say min(@n); say kv(@n).elems"#, "10\n(1 2 3 4)\n1\n8\n"),
		PrintedCase(grid + #"say @a; say @a.raku"#, "[[a b]\n [c d]]\nArray.new(:shape(2, 2), [\"a\", \"b\"], [\"c\", \"d\"])\n"),
		PrintedCase(#"my @a[2;2;2]; say @a.raku; say @a[0;0;0]:exists"#, "Array.new(:shape(2, 2, 2), [[Any, Any], [Any, Any]], [[Any, Any], [Any, Any]])\nFalse\n"),
		PrintedCase(#"my @a[1;1;1]; say @a.raku"#, "Array.new(:shape(1, 1, 1), [[Any],],)\n"),
		PrintedCase(#"my @a[2;2;2] = ((1, 2), (3, 4)), ((5, 6), (7, 8)); say @a"#, "[[[1 2]\n  [3 4]]\n [[5 6]\n  [7 8]]]\n"),
		PrintedCase(#"my @a[11] = ^11; say @a.gist; my @b[2;11] = (^11), (^11); say @b.gist"#, "[0 1 2 3 4 5 6 7 8 9 ...]\n[[0 1 2 3 4 5 6 7 8 9 ...]\n [0 1 2 3 4 5 6 7 8 9 ...]]\n"),
		PrintedCase(numbers + #"say (@n »+» 1).raku"#, "(5, 2, 4, 3)\n"),
		PrintedCase(grid + #"my $c = @a.clone; $c[0;0] = "z"; say @a[0;0]; say $c.shape; say $c eqv @a"#, "a\n(2 2)\nFalse\n"),
		PrintedCase(grid + #"my @b[2;2] = <a b>, <c d>; say @a eqv @b; say @a ~~ @b"#, "True\nTrue\n"),
		PrintedCase(grid + #"say @a.eager === @a; say @a.is-lazy; say @a.shape"#, "True\nFalse\n(2 2)\n"),
		PrintedCase(grid + #"my @w := @a.Array; say @w.shape; @w[0] = "z"; say @a[0;0]"#, "(*)\na\n"),
	]

	@Test("methods go over the leaves, row by row", arguments: ShapedArrayLeafMethodProgramTests.cases)
	func methods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nativeCases: [PrintedCase] = [
		PrintedCase(#"my int @a[2;2] = (4, 1), (3, 2); say @a.min; say @a.max; say @a.sum; say @a.minmax"#, "1\n4\n10\n1..4\n"),
		PrintedCase(#"my int @a[2;2] = (1, 1), (2, 2); say @a.unique.List; say @a.squish.List; say @a.repeated.List"#, "(1 2)\n(1 2)\n(1 2)\n"),
		PrintedCase(#"my int @a[2;2] = (1, 2), (3, 4); say @a.head(2); say @a.tail(2); say @a.elems; say @a.keys.elems"#, "(1 2)\n(3 4)\n2\n4\n"),
		PrintedCase(#"my int @a[2;2] = (1, 2), (3, 4); say @a.List.raku; say @a.values.sum"#, "(1, 2, 3, 4)\n10\n"),
	]

	@Test("a native array of two dimensions answers over its leaves", arguments: ShapedArrayLeafMethodProgramTests.nativeCases)
	func native(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
