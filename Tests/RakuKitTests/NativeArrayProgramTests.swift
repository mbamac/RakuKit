// `array[int8]`, `array[num]` and `array[str]`, run as whole programs through
// the public API: the name of the type, writing past the end, wrapping and
// what a natively typed array refuses.
//
// Expected values come from running the language. One differs on purpose: a
// missing element of `array[str]` is the empty string.

import RakuKit
import Testing

@Suite("Programs: natively typed arrays")
struct NativeArrayProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say array[int8].^name; say array[num].^name; say array[str].^name"#, "array[int8]\narray[num]\narray[str]\n"),
		PrintedCase(#"say array[int8].raku; say array[int8].gist"#, "array[int8]\n(array[int8])\n"),
		PrintedCase(#"say array[int8].new(4, 2).raku; say array[num].new(4e0, 2e0).raku; say array[str].new("d", "b").raku"#, "array[int8].new(4, 2)\narray[num].new(4e0, 2e0)\narray[str].new(\"d\", \"b\")\n"),
		PrintedCase(#"say array[int8].new.raku; say array[int8].new.gist; say array[num].new.elems"#, "array[int8].new()\n[]\n0\n"),
		PrintedCase(#"my @a := array[int8].new(4, 2); say @a; say @a.Str; say @a.of.raku; my $s = @a; say $s.raku"#, "[4 2]\n4 2\nint8\narray[int8].new(4, 2)\n"),
		PrintedCase(#"my @a := array[int8].new(1); say @a ~~ Positional; say @a ~~ Iterable; say @a ~~ array; say @a ~~ Array"#, "True\nTrue\nTrue\nFalse\n"),
		PrintedCase(#"my @a := array[int8].new; say @a.AT-POS(9); say @a[5]; say @a.elems"#, "0\n0\n0\n"),
		PrintedCase(#"my @a := array[num].new; say @a.AT-POS(3).raku; my @s := array[str].new; say @s.AT-POS(3).raku; say @s[2].raku"#, "0e0\n\"\"\n\"\"\n"),
		PrintedCase(#"my @a := array[int8].new; @a[3] = 7; say @a.raku; say @a.elems"#, "array[int8].new(0, 0, 0, 7)\n4\n"),
		PrintedCase(#"my @a := array[int8].new; @a.ASSIGN-POS(3, 7); say @a.raku"#, "array[int8].new(0, 0, 0, 7)\n"),
		PrintedCase(#"my @a := array[int8].new; @a.AT-POS(2) = 7; say @a.raku"#, "array[int8].new(0, 0, 7)\n"),
		PrintedCase(#"my @a := array[num].new; @a[2] = 7e0; say @a.raku"#, "array[num].new(0e0, 0e0, 7e0)\n"),
		PrintedCase(#"my @a := array[str].new; @a.ASSIGN-POS(2, "x"); say @a.raku"#, "array[str].new(\"\", \"\", \"x\")\n"),
		PrintedCase(#"my @a := array[int8].new; @a[0] = 200; say @a[0]; @a[1] = -129; say @a[1]"#, "-56\n127\n"),
		PrintedCase(#"my @a := array[int8].new; say @a.ASSIGN-POS(0, 200); say @a[0]"#, "200\n-56\n"),
		PrintedCase(#"say array[int8].new(300, -200).raku; say array[uint8].new(-1, 256).raku"#, "array[int8].new(44, 56)\narray[uint8].new(255, 0)\n"),
		PrintedCase(#"my @a := array[int8].new(1, 2); say @a[*-1]; say @a[0..3].raku"#, "2\narray[int8].new(1, 2, 0, 0)\n"),
		PrintedCase(#"my @a := array[int8].new(1, 2); @a.push(3); @a.unshift(0); say @a.raku; say @a.pop; say @a.shift; say @a.raku"#, "array[int8].new(0, 1, 2, 3)\n3\n0\narray[int8].new(1, 2)\n"),
		PrintedCase(#"my @a := array[int8].new(3, 1, 2); say @a.sort.raku; say @a.reverse.raku; say @a.sum; say @a.join("|")"#, "array[int8].new(1, 2, 3)\narray[int8].new(2, 1, 3)\n6\n3|1|2\n"),
		PrintedCase(#"my @a := array[int8].new(1, 2); $_++ for @a; say @a.raku"#, "array[int8].new(2, 3)\n"),
		PrintedCase(#"my @a := array[int8].new(1, 2); @a = 4, 5; say @a.raku; say @a.^name"#, "array[int8].new(4, 5)\narray[int8]\n"),
		PrintedCase(#"say array[int8].new(1..3).raku; say array[num].new(1e0, 2e0).deepmap(* + 1).raku"#, "array[int8].new(1, 2, 3)\narray[num].new(2e0, 3e0)\n"),
		PrintedCase(#"say array[int8].new(1, 2) eqv (1, 2); say array[int8].new(1) eqv array[int8].new(1)"#, "False\nTrue\n"),
		PrintedCase(#"say array[int8].new(1, 2).Array.raku; say array[int8].new(1, 2).List.raku"#, "[1, 2]\n(1, 2)\n"),
		PrintedCase(#"say array[uint64].new(18446744073709551615).raku; say array[int16].new(40000).raku"#, "array[uint64].new(18446744073709551615)\narray[int16].new(-25536)\n"),
		PrintedCase(#"my @a := array[int].new(1, 2); try { @a = lazy 1..3 }; say $!.^name; say @a.raku"#, "X::Cannot::Lazy\narray[int].new(1, 2)\n"),
	]

	@Test("a natively typed array reads, writes and grows", arguments: NativeArrayProgramTests.cases)
	func arrays(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: what a natively typed array refuses")
struct NativeArrayErrorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a := array[int8].new(1); try { @a.BIND-POS(0, 2) }; say $!.^name; say $!.message"#, "X::Bind\nCannot bind to a natively typed array\n"),
		PrintedCase(#"my @a := array[num].new(1e0); try { @a.DELETE-POS(0) }; say $!.^name; say $!.message"#, "X::Delete\nCannot delete from a natively typed array\n"),
		PrintedCase(#"my @a := array[str].new("a"); try { @a[0] := "b" }; say $!.^name; say $!.message"#, "X::Bind\nCannot bind to a native str array\n"),
		PrintedCase(#"my @a := array[int8].new(1); try { @a[0]:delete }; say $!.^name; say $!.message"#, "X::Delete\nCannot delete from a native int array\n"),
		PrintedCase(#"my @a := array[int8].new(1); my $i = -1; try { @a[$i] }; say $!.^name; say $!.got; say $!.range"#, "X::OutOfRange\n-1\n0..^Inf\n"),
		PrintedCase(#"my @a := array[int8].new(1); try { @a.ASSIGN-POS(-5, 1) }; say $!.^name; say $!.got"#, "X::OutOfRange\n-5\n"),
		PrintedCase(#"my @a := array[str].new("a"); try { @a[*-9] }; say $!.got"#, "-8\n"),
		PrintedCase(#"my @a := array[num].new(1e0); try { @a[0] = 2 }; say $!.^name; say $!.message"#, "X::TypeCheck\nType check failed in assignment to num array element #0; expected num but got Int (2)\n"),
		PrintedCase(#"my @a := array[str].new("a"); try { @a.ASSIGN-POS(0, 5) }; say $!.^name"#, "X::TypeCheck\n"),
		PrintedCase(#"my @a := array[int8].new(1); try { @a[0] = "x" }; say $!.^name; say @a.raku"#, "X::TypeCheck\narray[int8].new(1)\n"),
		PrintedCase(#"my @a := array[int8].new(1); try { @a.push("x") }; say $!.^name; say $!.operation"#, "X::TypeCheck\npush to int array\n"),
		PrintedCase(#"try { array[int8].new("x") }; say $!.defined; try { array[num].new(1) }; say $!.defined"#, "True\nTrue\n"),
		PrintedCase(#"my @a := array[int8].new; try { @a.pop }; say $!.^name; say $!.message"#, "X::Cannot::Empty\nCannot pop from an empty array[int8]\n"),
		PrintedCase(#"my @a := array[str].new; try { @a.shift }; say $!.^name"#, "X::Cannot::Empty\n"),
		PrintedCase(#"try { array.new(1) }; say $!.^name"#, "X::MustBeParametric\n"),
		PrintedCase(#"try { array[int].new(1, "x") }; say $!.^name; say $!.message"#, "X::AdHoc\nThis type cannot unbox to a native integer: P6opaque, Str\n"),
		PrintedCase(#"try { array[int].new(1..*) }; say $!.^name"#, "X::Cannot::Lazy\n"),
	]

	@Test("binding, deleting and values of another type are refused", arguments: NativeArrayErrorProgramTests.cases)
	func refused(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
