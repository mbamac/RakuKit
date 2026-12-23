// Natively typed arrays declared as variables (`my int @a`), run as whole
// programs through the public API: the declarators, every way of writing an
// element, what is refused, lazy sources, the types of the results of methods
// and the writes through `for`, `map` and `is rw`.
//
// Expected values come from running the language. Where the language loses
// data or dies inside (self-assignment through `map`, `:v` and `:k` of a
// missing element, `tail` of an empty array, `our int @a`, a default of a
// native attribute, a swap of two elements through a slice, a lazy range),
// the values are those of a plain array.

import RakuKit
import Testing

@Suite("Programs: declaring a natively typed array")
struct NativeArrayDeclarationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my int @a; say @a.^name; say @a.of.^name; say @a.elems; say @a.raku"#, "array[int]\nint\n0\narray[int].new()\n"),
		PrintedCase(#"my @a of int = 1, 2; say @a.^name; say @a"#, "array[int]\n[1 2]\n"),
		PrintedCase(#"my num @a = 1e0, 2.5e0; say @a.raku; my str @s = "a", "b"; say @s.raku"#, "array[num].new(1e0, 2.5e0)\narray[str].new(\"a\", \"b\")\n"),
		PrintedCase(#"my int8 @a; say @a.^name; my uint16 @b; say @b.^name; my num32 @c; say @c.^name"#, "array[int8]\narray[uint16]\narray[num32]\n"),
		PrintedCase(#"my int @b; say @b.WHAT === array[int]; say @b.VAR.^name; say @b.shape.raku"#, "True\narray[int]\n(*,)\n"),
		PrintedCase(#"my int (@a, @b); say @a.^name; say @b.^name"#, "array[int]\narray[int]\n"),
		PrintedCase(#"our int @a = 1, 2; say @a; say @a.^name"#, "[1 2]\narray[int]\n"),
		PrintedCase(#"sub f() { state int @a; @a.push(@a.elems); @a }; f(); say f().raku"#, "array[int].new(0, 1)\n"),
		PrintedCase(#"class C { has int @.a = 1, 2 }; say C.new.a.raku"#, "array[int].new(1, 2)\n"),
		PrintedCase(#"class C { has int @.a }; say C.new(a => (3, 4)).a.raku; say C.new.a.raku"#, "array[int].new(3, 4)\narray[int].new()\n"),
		PrintedCase(#"my int @a = 1, 2; @a = 4, 5, 6; say @a; say @a.^name"#, "[4 5 6]\narray[int]\n"),
		PrintedCase(#"my int @a = 1, 2; @a = (); say @a.elems; @a = 7; say @a; @a = Empty; say @a.elems"#, "0\n[7]\n0\n"),
		PrintedCase(#"my int @b = 1; my int @a := @b; @a[0] = 5; say @b[0]"#, "5\n"),
		PrintedCase(#"say $*KERNEL.bits"#, "64\n"),
	]

	@Test("every declarator gives a natively typed array", arguments: NativeArrayDeclarationProgramTests.cases)
	func declared(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: sizes and wrapping of a declared native array")
struct NativeArrayWrappingProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my int8 @a = 200, -129; say @a"#, "[-56 127]\n"),
		PrintedCase(#"my int8 @a; @a[0] = 200; @a[1,2] = 200, 201; @a.push(200); @a.unshift(200); say @a"#, "[-56 -56 -56 -55 -56]\n"),
		PrintedCase(#"my int8 @a = 1; @a.append(200, 201); @a.prepend(202, 203); say @a"#, "[-54 -53 1 -56 -55]\n"),
		PrintedCase(#"my int8 @a = 1, 2, 3; @a.splice(1, 1, 200); say @a"#, "[1 -56 3]\n"),
		PrintedCase(#"my int8 @a = 1; $_ = 200 for @a; say @a; @a.map({ $_ = 201 }).eager; say @a"#, "[-56]\n[-55]\n"),
		PrintedCase(#"my int8 @a = 0; say (@a[0] = 200); say @a[0]; say ++@a[0]; say @a[0] += 200"#, "200\n-56\n-55\n-111\n"),
		PrintedCase(#"my int8 @a; @a[0] = 2**40; say @a[0]"#, "0\n"),
		PrintedCase(#"my uint8 @a; @a[0] = -1; say @a[0]; my uint @b = -1; say @b[0]"#, "255\n18446744073709551615\n"),
		PrintedCase(#"my int16 @a = 40000; say @a; my int32 @b = 3000000000; say @b"#, "[-25536]\n[-1294967296]\n"),
		PrintedCase(#"my num32 @a = 1.1e0; say @a[0]; @a[0] = 1e300; say @a[0]"#, "1.100000023841858\nInf\n"),
		PrintedCase(#"my int @a = 9223372036854775807; @a[0]++; say @a[0]"#, "-9223372036854775808\n"),
		PrintedCase(#"my uint64 @a = 18446744073709551615; say @a[0]; say @a[0].^name"#, "18446744073709551615\nInt\n"),
		PrintedCase(#"my int @a; try { @a[0] = 2**64 }; say $!.^name; say @a.elems"#, "X::AdHoc\n0\n"),
		PrintedCase(#"my int8 @a = 100, 100; say @a.sum; say @a.sum(:wrap)"#, "200\n200\n"),
		PrintedCase(#"my int @a = 2**62, 2**62, 2**62; say @a.sum; say @a.sum(:wrap); say @a.sum(:!wrap)"#, "13835058055282163712\n-4611686018427387904\n13835058055282163712\n"),
		PrintedCase(#"my uint @a = 18446744073709551615, 2; say @a.sum"#, "18446744073709551617\n"),
	]

	@Test("every way of writing wraps to the size of the element", arguments: NativeArrayWrappingProgramTests.cases)
	func wraps(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: holes, ranges and negative indices of a declared native array")
struct NativeArrayHoleProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my int @a; @a[3] = 1; say @a.raku"#, "array[int].new(0, 0, 0, 1)\n"),
		PrintedCase(#"my num @a; @a[1] = 1e0; say @a.raku"#, "array[num].new(0e0, 1e0)\n"),
		PrintedCase(#"my str @s; @s[2] = "x"; say @s.raku; say @s[1].raku; say @s[9].raku; say @s.elems"#, "array[str].new(\"\", \"\", \"x\")\n\"\"\n\"\"\n3\n"),
		PrintedCase(#"my @x; @x[2] = 1; my int @a = @x; say @a"#, "[0 0 1]\n"),
		PrintedCase(#"my int @a = 1, 2; say @a[5]; say @a[5]:exists; say @a[1]:exists; say @a.elems"#, "0\nFalse\nTrue\n2\n"),
		PrintedCase(#"my int @a = 1, 2, 3; say @a[^2].raku; say @a[1..*].raku"#, "array[int].new(1, 2)\narray[int].new(2, 3)\n"),
		PrintedCase(#"my int @a = 1, 2, 3; say @a[0,1].^name; say @a[*].raku"#, "List\narray[int].new(1, 2, 3)\n"),
		PrintedCase(#"my int @a = 1; say @a[0..3].raku; say @a.elems"#, "array[int].new(1, 0, 0, 0)\n1\n"),
		PrintedCase(#"my int @a = 1, 2, 3; say @a[my $ = ^2]"#, "3\n"),
		PrintedCase(#"my int @a = 1, 2; @a[5,6] = 7, 8; say @a"#, "[1 2 0 0 0 7 8]\n"),
		PrintedCase(#"my int @a = 1, 2, 3; @a[1..2] = 9; say @a"#, "[1 9 0]\n"),
		PrintedCase(#"my int @a = 1; my $i = -1; try { @a[$i] }; say $!.^name; say $!.range"#, "X::OutOfRange\n0..^Inf\n"),
		PrintedCase(#"my int @a = 1; my $i = -1; try { @a[$i] = 5 }; say $!.^name; say @a"#, "X::OutOfRange\n[1]\n"),
		PrintedCase(#"my int @a; try { @a[*-1] }; say $!.^name"#, "X::OutOfRange\n"),
		PrintedCase(#"my int @a = 5; say @a[0]:v; say @a[0]:k; say @a[0]:p; say @a[7]:k; say @a[0,1,7]:k"#, "5\n0\n0 => 5\n()\n(0)\n"),
	]

	@Test("a gap is the zero of the type and a negative index is refused", arguments: NativeArrayHoleProgramTests.cases)
	func holes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: what a declared native array refuses")
struct NativeArrayDeclaredErrorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my int @a = 1; try { @a[0] = "x" }; say $!.^name; say $!.message; say @a"#, "X::TypeCheck\nType check failed in assignment to int array element #0; expected int but got Str (\"x\")\n[1]\n"),
		PrintedCase(#"my int @a; try { @a[0] = Nil }; say $!.^name; say @a.elems"#, "X::TypeCheck\n0\n"),
		PrintedCase(#"my num @a; try { @a[0] = 1 }; say $!.^name; my str @s; try { @s[0] = 1 }; say $!.^name"#, "X::TypeCheck\nX::TypeCheck\n"),
		PrintedCase(#"my int @a = True, <5>; say @a"#, "[1 5]\n"),
		PrintedCase(#"my int @a = 1; try { @a.push("x") }; say $!.^name; say $!.operation; say @a"#, "X::TypeCheck\npush to int array\n[1]\n"),
		PrintedCase(#"my int @a = 1; try { @a.unshift("x") }; say $!.^name; say $!.operation; say @a"#, "X::TypeCheck\nunshift to int array\n[1]\n"),
		PrintedCase(#"my int @a = 1; try { @a.push(2, "x") }; say $!.^name; say @a"#, "X::AdHoc\n[1 2]\n"),
		PrintedCase(#"my int @a = 1; try { @a.unshift(2, "x") }; say $!.^name; say @a; try { @a.prepend(2, "x") }; say @a"#, "X::AdHoc\n[1]\n[1]\n"),
		PrintedCase(#"my int @a = 1; try { @a.push((1, 2)) }; say $!.defined; my @b = 2, 3; @a.append(@b); say @a"#, "True\n[1 2 3]\n"),
		PrintedCase(#"my int @a = 1, 2, 3; try { @a = 7, 8, "x" }; say $!.^name; say @a"#, "X::AdHoc\n[1 2 3]\n"),
		PrintedCase(#"my int @a; try { push @a, "s" }; say $!.^name; say @a.elems"#, "X::TypeCheck\n0\n"),
		PrintedCase(#"my int @a = 1; try { $_ = "x" for @a }; say $!.^name; say @a"#, "X::AdHoc\n[1]\n"),
		PrintedCase(#"try { my int @a := [1, 2] }; say $!.^name"#, "X::TypeCheck::Binding\n"),
		PrintedCase(#"my int @a = 1; try { @a[0] := 2 }; say $!.^name; say $!.target"#, "X::Bind\na native int array\n"),
		PrintedCase(#"my int8 @a = 1; try { @a[0]:delete }; say $!.^name; say $!.target; try { @a[7]:delete }; say $!.^name"#, "X::Delete\na native int array\nX::Delete\n"),
		PrintedCase(#"my int @a = 1, 2; try { @a.splice(11, 1) }; say $!.^name; say $!.range"#, "X::OutOfRange\n0..2\n"),
	]

	@Test("a value of another type, binding and deleting are refused", arguments: NativeArrayDeclaredErrorProgramTests.cases)
	func refused(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: lazy sources of a declared native array")
struct NativeArrayLazySourceProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my int @a = 1; try { @a = lazy 1..10 }; say $!.^name; say $!.what; say $!.action; say @a"#, "X::Cannot::Lazy\narray[int]\nstore\n[1]\n"),
		PrintedCase(#"my int @a = 1; try { @a = 1 xx * }; say $!.^name; say @a"#, "X::Cannot::Lazy\n[1]\n"),
		PrintedCase(#"my int @a = 1; try { @a = 1..* }; say $!.^name; say @a"#, "X::Cannot::Lazy\n[1]\n"),
		PrintedCase(#"my int @a = 1; my $r = @a.append(1..*); say $r.exception.^name; say $r.exception.action; say @a"#, "X::Cannot::Lazy\n.append\n[1]\n"),
		PrintedCase(#"my int @a = 1; my $r = @a.unshift(1..*); say $r.exception.action; say @a"#, ".unshift\n[1]\n"),
		PrintedCase(#"my int @a = 1; try { @a.splice(0, 0, 1..Inf) }; say $!.^name; say $!.action; say @a"#, "X::Cannot::Lazy\nsplice in\n[1]\n"),
		PrintedCase(#"my int @a = 1..3; say @a; say @a.is-lazy"#, "[1 2 3]\nFalse\n"),
	]

	@Test("an endless source is refused and the array is left as it was", arguments: NativeArrayLazySourceProgramTests.cases)
	func lazy(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: writing an element of a native array through an alias")
struct NativeArrayWriteProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my int @a = 1, 2; $_++ for @a; say @a"#, "[2 3]\n"),
		PrintedCase(#"my int @a = 1, 2; for @a -> $x is rw { $x *= 10 }; say @a"#, "[10 20]\n"),
		PrintedCase(#"my int @a = 1, 2; for @a <-> $x { $x++ }; say @a"#, "[2 3]\n"),
		PrintedCase(#"my int @a = 1, 2; for @a -> \x { x = x + 1 }; say @a"#, "[2 3]\n"),
		PrintedCase(#"my int @a = 1, 2; @a.map({ $_ = $_ + 5 }).eager; say @a"#, "[6 7]\n"),
		PrintedCase(#"my int @a = 1, 2; @a.first = 42; say @a"#, "[42 2]\n"),
		PrintedCase(#"my int @a = 1, 2; @a.head = 8; @a.tail = 9; say @a"#, "[8 9]\n"),
		PrintedCase(#"my int @a = 5, 1; @a.first(* < 3) = 7; say @a"#, "[5 7]\n"),
		PrintedCase(#"my int @a = 1, 2; $_ = 9 for @a.values; say @a"#, "[9 9]\n"),
		PrintedCase(#"my int @a = 1, 2; .value = 7 for @a.pairs; say @a"#, "[7 7]\n"),
		PrintedCase(#"my int @a = 1, 2; for @a.kv -> $k, $v is rw { $v = $v * 3 }; say @a"#, "[3 6]\n"),
		PrintedCase(#"my int @a = 1, 2; @a>>++; say @a; @a »+=» 1; say @a"#, "[2 3]\n[3 4]\n"),
		PrintedCase(#"sub f($x is rw) { $x = 9 }; my int @a = 1, 2; f(@a[0]); say @a"#, "[9 2]\n"),
		PrintedCase(#"sub f(int $x is rw) { $x++ }; my int @a = 1, 2; f(@a[1]); say @a"#, "[1 3]\n"),
		PrintedCase(#"my int @a = 1; for @a { @a.push($_ + 1) if $_ < 3 }; say @a"#, "[1 2 3]\n"),
		PrintedCase(#"my int @a = 1, 2; @a[0,1] = @a[1,0]; say @a"#, "[2 1]\n"),
		PrintedCase(#"my int @a = 1, 2; @a = @a.map(* + 1); say @a"#, "[2 3]\n"),
		PrintedCase(#"my int @a = 1, 2, 3; @a = @a.grep(* > 1); say @a"#, "[2 3]\n"),
		PrintedCase(#"my int @a = 1, 2, 3; @a = (@a[2], @a[0]); say @a; @a = |@a, 4; say @a"#, "[3 1]\n[3 1 4]\n"),
		PrintedCase(#"my int @a = 1, 2; @a = @a.reverse; say @a"#, "[2 1]\n"),
	]

	@Test("writing through a loop, a method or a parameter reaches the array", arguments: NativeArrayWriteProgramTests.cases)
	func writes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the results of methods on a native array")
struct NativeArrayResultProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my int @a = 3, 1, 2; say @a.sort.raku; say @a.reverse.raku; say @a.rotate.raku"#, "array[int].new(1, 2, 3)\narray[int].new(2, 1, 3)\narray[int].new(1, 2, 3)\n"),
		PrintedCase(#"my int @a = 3, 1, 3; say @a.unique.raku; say @a.repeated.raku; say @a.squish.raku"#, "array[int].new(3, 1)\narray[int].new(3)\narray[int].new(3, 1, 3)\n"),
		PrintedCase(#"my int @a = 1, 2, 3; say @a.unique(:as(* %% 2)).raku; say @a.squish(:with(-> $x, $y { True })).raku"#, "array[int].new(1, 2)\narray[int].new(1)\n"),
		PrintedCase(#"my int @a = 3, 1, 2; say @a.head(2).raku; say @a.tail(2).raku; say @a.head(*).^name"#, "array[int].new(3, 1)\narray[int].new(1, 2)\nSeq\n"),
		PrintedCase(#"my int @a = 3, 1, 2; say @a.splice(0, 1).raku; say @a"#, "array[int].new(3)\n[1 2]\n"),
		PrintedCase(#"my int @a = 1, 2; say @a.map(* + 1).^name; say @a.grep(1).^name; say @a.keys.^name; say @a.kv.^name; say @a.sort({ $_ }).^name"#, "Seq\nSeq\nSeq\nSeq\nSeq\n"),
		PrintedCase(#"my int @a = 1, 2; say @a.values.^name; say @a.List.raku; say @a.Array.raku; my @b = @a; say @b.^name; say [@a].raku"#, "List\n(1, 2)\n[1, 2]\nArray\n[1, 2]\n"),
		PrintedCase(#"my int @a = 1, 2; my $c = @a.clone; $c[0] = 9; say @a; say $c.raku"#, "[1 2]\narray[int].new(9, 2)\n"),
		PrintedCase(#"my int @a = 1, 2; say @a.push(3) === @a; say @a.eager === @a"#, "True\nTrue\n"),
		PrintedCase(#"my int @a; say @a.head.raku; say @a.first.raku; say @a.tail.raku"#, "0\n0\n0\n"),
		PrintedCase(#"my int @a; say @a.rotate.raku; say @a.head(0).raku; say @a.tail(0).raku"#, "array[int].new()\narray[int].new()\narray[int].new()\n"),
		PrintedCase(#"my int @a; say @a.min; say @a.max; say @a.first(9).raku"#, "Inf\n-Inf\nNil\n"),
		PrintedCase(#"my int @a; try { @a.pop }; say $!.^name; say $!.what; try { @a.shift }; say $!.^name"#, "X::Cannot::Empty\narray[int]\nX::Cannot::Empty\n"),
		// A comparison that takes no argument cannot be given two, on a plain array too.
		PrintedCase(#"my @a = 1, 2, 3; try { @a.squish(:with({ True })).eager }; say $!.^name; say @a.squish(:with(-> $x, $y { True }))"#, "X::AdHoc\n(1)\n"),
		PrintedCase(#"my @l = %(k => array[int].new(1)); say (array[int].new(2), 1).raku"#, "(array[int].new(2), 1)\n"),
		PrintedCase(#"my int @i = 1, 0; my @b = 5, 6; say @b[@i]:k"#, "(1 0)\n"),
	]

	@Test("copies keep the element type, other results are plain lists", arguments: NativeArrayResultProgramTests.cases)
	func results(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the type of a declared native array")
struct NativeArrayTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my int @a; say @a ~~ Positional[Int]; say @a ~~ Positional[int]; say @a ~~ Positional[Cool]; say @a ~~ Positional[Str]"#, "True\nTrue\nTrue\nFalse\n"),
		PrintedCase(#"my int @a; say @a ~~ array[int]; say @a ~~ array[int8]; say @a ~~ Array; say @a ~~ List"#, "True\nFalse\nFalse\nTrue\n"),
		PrintedCase(#"sub f(Int @x) { @x.elems }; my int @a = 1, 2; say f(@a)"#, "2\n"),
		PrintedCase(#"my int @a = 1, 2; my int8 @b = 1, 2; say @a ~~ @b; say @a ~~ (1, 2); say @a eqv @b"#, "True\nTrue\nFalse\n"),
		PrintedCase(#"say IntLexRef.raku; say IntAttrRef.raku; say IntPosRef.raku; say IntPosRef.gist"#, "IntLexRef\nIntAttrRef\nIntPosRef\n(IntPosRef)\n"),
		PrintedCase(#"say UIntLexRef.raku; say UIntAttrRef.raku; say UIntPosRef.raku; say NumLexRef.raku; say NumAttrRef.raku; say NumPosRef.raku; say StrLexRef.raku; say StrAttrRef.raku; say StrPosRef.raku"#, "UIntLexRef\nUIntAttrRef\nUIntPosRef\nNumLexRef\nNumAttrRef\nNumPosRef\nStrLexRef\nStrAttrRef\nStrPosRef\n"),
		PrintedCase(#"try { IntPosRef.new }; say $!.^name"#, "X::AdHoc\n"),
		PrintedCase(#"my int @a = 1; say @a[0].VAR.^name; say @a[0].^name"#, "IntPosRef\nInt\n"),
	]

	@Test("a native array is positional of its boxed and native type", arguments: NativeArrayTypeProgramTests.cases)
	func types(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
