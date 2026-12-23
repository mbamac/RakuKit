// Arrays with a shape (`my @a[2;3]`), run as whole programs through the public
// API: every form of the declaration, `.shape`, `.raku` and `.gist`,
// attributes, `state`, constructors, assignment of the whole array, natively
// typed arrays with a shape and the leaves as elements to write.
//
// Expected values come from running the language. Where the language dies
// inside or loses data (a shape given as an array, `new` with values on a
// shaped array, `state`, an unassigned `str` element, self-assignment, a typed
// array assigned to an untyped one, a native source of another length), the
// values are those the other shaped arrays give.

import RakuKit
import Testing

@Suite("Programs: declaring an array with a shape")
struct ShapedArrayDeclarationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a[3]; say @a.shape; say @a.elems; say @a.raku; say @a"#, "(3)\n3\nArray.new(:shape(3,), [Any, Any, Any])\n[(Any) (Any) (Any)]\n"),
		PrintedCase(#"my @a[2;3]; say @a.shape; say @a.elems; my @b[2,3]; say @b.shape"#, "(2 3)\n2\n(2 3)\n"),
		PrintedCase(#"my @a[(2;3)]; say @a.shape; my @b[(2,3)]; say @b.shape; my $d = (2, 3); my @c[$d]; say @c.shape"#, "(2 3)\n(2 3)\n(2 3)\n"),
		PrintedCase(#"sub f($n) { my @a[$n]; @a.shape }; say f(2); say f(3)"#, "(2)\n(3)\n"),
		PrintedCase(#"constant N = 2; my @a[N]; say @a.shape; my @b[1+2]; say @b.shape"#, "(2)\n(3)\n"),
		PrintedCase(#"my @d = 2, 3; my @a[@d]; say @a.shape.raku; my @b[|@d]; say @b.shape.raku"#, "(2, 3)\n(2, 3)\n"),
		PrintedCase(#"my @a[2.5]; say @a.shape; my @b["3"]; say @b.shape; my @c[True]; say @c.shape; my @d[2.5e0]; say @d.shape"#, "(2)\n(3)\n(1)\n(2)\n"),
		PrintedCase(#"my @a[*]; say @a.shape; @a.push(1); say @a; my $w = *; my @b[$w]; say @b.shape"#, "(*)\n[1]\n(*)\n"),
		PrintedCase(#"my @a[Int]; say @a.shape; my $u; my @b[$u]; say @b.shape"#, "(*)\n(*)\n"),
		PrintedCase(#"enum E <A B C>; my @a[E]; say @a.shape; my @b[Bool]; say @b.shape"#, "(3)\n(2)\n"),
		PrintedCase(#"my @a\ [3]; say @a.shape; my @b.[2] = 42; say @b.raku"#, "(3)\n[Any, Any, 42]\n"),
		PrintedCase(#"my @a[3]; say @a ~~ Array; say @a ~~ Positional; say @a.^name"#, "True\nTrue\nArray\n"),
		PrintedCase(#"my Int @a[2]; say @a.^name; say @a.raku; say @a; my @b[2] of Int; say @b.^name"#, "Array[Int]\nArray[Int].new(:shape(2,), [Int, Int])\n[(Int) (Int)]\nArray[Int]\n"),
		PrintedCase(#"my int @a[2;2]; say @a.^name; say @a.raku"#, "array[int]\narray[int].new(:shape(2, 2), [0, 0], [0, 0])\n"),
		PrintedCase(#"my num @n[2]; say @n.raku; my str @s[2]; say @s.raku"#, "array[num].new(:shape(2,), [0e0, 0e0])\narray[str].new(:shape(2,), [\"\", \"\"])\n"),
		PrintedCase(#"my @*a[3]; say @*a.shape"#, "(3)\n"),
		PrintedCase(#"our @a[2;2]; say @a.shape; our Int @b[2]; say @b.^name"#, "(2 2)\nArray[Int]\n"),
		PrintedCase(#"sub f() { state @a[3]; @a[0]++; @a[0] }; f(); say f()"#, "2\n"),
		PrintedCase(#"sub f() { state int @a[2]; @a[1]++; @a[1] }; f(); say f()"#, "2\n"),
		PrintedCase(#"sub f() { state @a; @a.push(1); @a.elems }; f(); say f()"#, "2\n"),
	]

	@Test("each form of the declaration gives the shape", arguments: ShapedArrayDeclarationProgramTests.cases)
	func declared(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: an array with a shape as an attribute and a value")
struct ShapedArrayValueProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class C { has @.a[2;2]; has Int @.b[2]; has int @.c[2;3] }; my $c = C.new; say $c.a.shape; say $c.b.^name; say $c.c.shape"#, "(2 2)\nArray[Int]\n(2 3)\n"),
		PrintedCase(#"class C { has @.a[2;2] }; my $x = C.new; my $y = C.new; $x.a[0;0] = 1; say $x.a[0;0]; say $y.a[0;0]:exists"#, "1\nFalse\n"),
		PrintedCase(#"class C { has @.a[2;2] }; say C.new(a => (<a b>, <c d>)).a.raku"#, "Array.new(:shape(2, 2), [\"a\", \"b\"], [\"c\", \"d\"])\n"),
		PrintedCase(#"my $n = 3; class D { has @.a[$n] }; say D.new.a.shape; role R { has @.r[2] }; class E does R { }; say E.new.r.shape"#, "(3)\n(2)\n"),
		PrintedCase(#"class C { has @.a[2] }; my $c = C.new; $c.a = 7, 8; say $c.a; $c.a[0] = 1; say $c.a; say $c.a.shape"#, "[7 8]\n[1 8]\n(2)\n"),
		PrintedCase(#"my @a[2;2] = (1, 2), (3, 4); my @b = @a; say @b; say @b.shape"#, "[1 2 3 4]\n(*)\n"),
		PrintedCase(#"my @a[2] = 1, 2; sub f(@p is copy) { @p.shape }; sub g(*@p) { @p }; say f(@a); say g(@a)"#, "(*)\n[1 2]\n"),
		PrintedCase(#"my @a[2] = 1, 2; my $s = @a; my @b := @a; say $s.shape; say @b.shape; @b[0] = 9; say @a; say (@a, 5).elems"#, "(2)\n(2)\n[9 2]\n2\n"),
		PrintedCase(#"my @a[3]; @a := [1, 2]; say @a.shape; say @a"#, "(*)\n[1 2]\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try { EVAL q[my @a[3] := [1]] }; say $! ~~ X::Bind"#, "True\n"),
		PrintedCase(#"my @a; say @a.shape; say Array.shape; say Array[Int].shape; try { (1, 2).shape }; say $!.^name; my @b[2]; try { @b.shape = 1 }; say $!.defined; say @b.shape"#, "(*)\n(*)\n(*)\nX::Method::NotFound\nTrue\n(2)\n"),
	]

	@Test("the shape goes with the array, not with a copy", arguments: ShapedArrayValueProgramTests.cases)
	func values(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: constructing an array with a shape")
struct ShapedArrayConstructorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say Array.new(:shape(2;2)).shape; say Array.new(:shape(2, 2)).shape; say Array.new(:shape(Bool)).shape; say Array.new(:shape(*), 1).shape"#, "(2 2)\n(2 2)\n(2)\n(*)\n"),
		PrintedCase(#"say Array[Int].new(:shape(2), 1, 2).raku; say array[int].new(:shape(2), 1, 2).raku"#, "Array[Int].new(:shape(2,), [1, 2])\narray[int].new(:shape(2,), [1, 2])\n"),
		PrintedCase(#"say Array.new(:shape(3), (1, 2)).raku; say Array.new(:shape(2, 2), ((1, 2), (3, 4))).raku"#, "Array.new(:shape(3,), [1, 2, Any])\nArray.new(:shape(2, 2), [1, 2], [3, 4])\n"),
		PrintedCase(#"say array[int].new(:shape(2, 2), (1, 2), (3, 4)).raku"#, "array[int].new(:shape(2, 2), [1, 2], [3, 4])\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; my @a[2;2] = (1, 2), (3, 4); my $b = EVAL @a.raku; say $b eqv @a; my int @c[2;2] = (1, 2), (3, 4); say EVAL(@c.raku).raku"#, "True\narray[int].new(:shape(2, 2), [1, 2], [3, 4])\n"),
		PrintedCase(#"my @a[2;2] = (1, 2), (3, 4); my $e = @a.new; say $e.shape; say $e[0;0]:exists"#, "(2 2)\nFalse\n"),
		PrintedCase(#"my @a[2;2] .= new; say @a.shape; my @b[2;2] .= new(:shape(2, 2), <a b>, <c d>); say @b"#, "(2 2)\n[[a b]\n [c d]]\n"),
		PrintedCase(#"my @a[2] .= new(1, 2); say @a; say @a.shape"#, "[1 2]\n(2)\n"),
		PrintedCase(#"my @a .= new(:shape(2), 1, 2); say @a; say @a.shape"#, "[1 2]\n(*)\n"),
	]

	@Test("the constructor takes the shape and the values", arguments: ShapedArrayConstructorProgramTests.cases)
	func constructed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: assigning a whole array with a shape")
struct ShapedArrayAssignmentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a[2;2] = (1, 2), (3, 4); say @a; @a = [[5, 6], [7, 8]]; say @a"#, "[[1 2]\n [3 4]]\n[[5 6]\n [7 8]]\n"),
		PrintedCase(#"my @a[2;2] = (1..2).map({ ($_, $_) }); say @a.raku; @a = (1..2), (3..4); say @a.raku"#, "Array.new(:shape(2, 2), [1, 1], [2, 2])\nArray.new(:shape(2, 2), [1, 2], [3, 4])\n"),
		PrintedCase(#"my @a[2;2] = (1, 2), (3, 4); @a = ((9,),); say @a.raku; @a = (); say @a.raku"#, "Array.new(:shape(2, 2), [9, Any], [Any, Any])\nArray.new(:shape(2, 2), [Any, Any], [Any, Any])\n"),
		PrintedCase(#"my @a[2;2]; try { @a = (5, 6), (7, 8, 9) }; say @a.raku"#, "Array.new(:shape(2, 2), [Any, Any], [Any, Any])\n"),
		PrintedCase(#"my @a[2;2]; @a = (1..*).map({ ($_, $_) }); say @a.raku; @a = (1..*), (5 xx *); say @a.raku"#, "Array.new(:shape(2, 2), [1, 1], [2, 2])\nArray.new(:shape(2, 2), [1, 2], [5, 5])\n"),
		PrintedCase(#"my @a[2;2] = (1, (2, 3)), (4, 5); say @a[0;1].raku"#, "$(2, 3)\n"),
		PrintedCase(#"my @a[2;2] = (1, 2), (3, 4); my @b[2;2] = @a; @b[0;0] = 9; say @a[0;0]; say @b[0;0]"#, "1\n9\n"),
		PrintedCase(#"my @a[2;2] = (1, 2), (3, 4); my @c[4] = @a; say @c"#, "[1 2 3 4]\n"),
		PrintedCase(#"my Int @i[2] = 1, 2; my @u[2] = @i; say @u; my Int @j[2] = @u; say @j.raku"#, "[1 2]\nArray[Int].new(:shape(2,), [1, 2])\n"),
		PrintedCase(#"my int @n[2] = 1, 2; my @u[2] = @n; say @u; my int @m[2] = @u; say @m"#, "[1 2]\n[1 2]\n"),
		PrintedCase(#"my @a[2;2] = (1, 2), (3, 4); @a = @a; say @a.raku"#, "Array.new(:shape(2, 2), [1, 2], [3, 4])\n"),
		PrintedCase(#"my @a[3] = 1, 2, 3; @a = 9; say @a; @a = Nil; say @a.raku; @a = slip(1, 2); say @a"#, "[9 (Any) (Any)]\nArray.new(:shape(3,), [Any, Any, Any])\n[1 2 (Any)]\n"),
		PrintedCase(#"my @a[3] = 1..*; say @a; @a = 5 xx *; say @a; my @p = 7, 8; @a = @p; say @a"#, "[1 2 3]\n[5 5 5]\n[7 8 (Any)]\n"),
		PrintedCase(#"my @a[3] = 1, 2, 3; @a = @a.reverse; say @a; @a = @a.rotate; say @a"#, "[3 2 1]\n[2 1 3]\n"),
		PrintedCase(#"my @a[2] = 1, 2; my $x := @a[0]; @a = 3, 4; say $x; say @a"#, "1\n[3 4]\n"),
		PrintedCase(#"my @a[2] = 1, 2; { temp @a; @a[0] = 9; say @a }; say @a"#, "[9 2]\n[1 2]\n"),
	]

	@Test("assignment clears the array and writes from the start", arguments: ShapedArrayAssignmentProgramTests.cases)
	func assigned(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: natively typed arrays with a shape")
struct NativeShapedArrayProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my int @a[3] = 1, 2; say @a; @a = (); say @a"#, "[1 2 0]\n[0 0 0]\n"),
		PrintedCase(#"my int @x = 1, 2; my int @a[3] = @x; say @a"#, "[1 2 0]\n"),
		PrintedCase(#"my int @a[3] = 1..*; say @a"#, "[1 2 3]\n"),
		PrintedCase(#"my int8 @a[2;2] = (200, 1), (2, -129); say @a; @a[0;0] = 300; say @a[0;0]"#, "[[-56 1]\n [2 127]]\n44\n"),
		PrintedCase(#"my int @a[2;3] Z= 0..5; say @a"#, "[[0 1 2]\n [3 4 5]]\n"),
		PrintedCase(#"my int @a[2;2] Z= 1..2; say @a; my int @b[2;2] Z= 1..9; say @b"#, "[[1 2]\n [0 0]]\n[[1 2]\n [3 4]]\n"),
		PrintedCase(#"my int @a[2;2]; @a »=» 3; say @a; @a »+=» 1; say @a; @a>>++; say @a"#, "[[3 3]\n [3 3]]\n[[4 4]\n [4 4]]\n[[5 5]\n [5 5]]\n"),
		PrintedCase(#"my int @a[2;2] = (1, 2), (3, 4); $_ *= 10 for @a; say @a; @a.map({ $_ = $_ + 1 }).eager; say @a"#, "[[10 20]\n [30 40]]\n[[11 21]\n [31 41]]\n"),
		PrintedCase(#"my int @a[2] = 1, 2; say @a ~~ Positional[Int]; say @a ~~ Positional[int]; my str @s[2]; say @s ~~ Positional[str]"#, "True\nTrue\nTrue\n"),
		PrintedCase(#"my int @a[4] = 1, 2, 3, 4; say @a[^2].raku; say @a[0,1].raku"#, "(1, 2)\n(1, 2)\n"),
	]

	@Test("a native array with a shape holds zeros and wraps", arguments: NativeShapedArrayProgramTests.cases)
	func native(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the leaves of an array with a shape as elements to write")
struct ShapedArrayLeafProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a[2;2]; $_ = 7 for @a; say @a"#, "[[7 7]\n [7 7]]\n"),
		PrintedCase(#"my @a[2;2]; @a.map({ $_ = 5 }).eager; say @a"#, "[[5 5]\n [5 5]]\n"),
		PrintedCase(#"my @a[2;2]; for @a <-> $x { $x = 1 }; say @a[1;1]"#, "1\n"),
		PrintedCase(#"my @a[2;2]; $_ = 3 for @a.values; say @a"#, "[[3 3]\n [3 3]]\n"),
		PrintedCase(#"my @a[2;2]; .value = 4 for @a.pairs; say @a"#, "[[4 4]\n [4 4]]\n"),
		PrintedCase(#"my @a[2;2]; @a.iterator.pull-one = 9; say @a.raku"#, "Array.new(:shape(2, 2), [9, Any], [Any, Any])\n"),
		PrintedCase(#"my @a[2;2]; @a>>++; say @a"#, "[[1 1]\n [1 1]]\n"),
		PrintedCase(#"my @a[2;2]; say @a.values.elems; say @a.raku; say @a[0;0]:exists"#, "4\nArray.new(:shape(2, 2), [Any, Any], [Any, Any])\nFalse\n"),
	]

	@Test("a loop or a method writes the elements, reading alone does not assign", arguments: ShapedArrayLeafProgramTests.cases)
	func leaves(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
