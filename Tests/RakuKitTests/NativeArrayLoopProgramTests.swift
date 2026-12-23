// Loops over natively typed arrays that write the elements, the limits of the
// size of an array and a shape of an attribute given by a constant, run as
// whole programs through the public API.
//
// Expected values come from running the language; the limits on the size of an
// array and of a shape are this interpreter's own.

import RakuKit
import Testing

@Suite("Programs: native array loops")
struct NativeArrayLoopProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my int8 @a = 1, 2; for @a { $_ = 300; say $_ }; say @a"#, "44\n44\n[44 44]\n"),
		PrintedCase(#"my str @a = "a", "b"; for @a { $_ ~= "x"; say $_ }; say @a"#, "ax\nbx\n[ax bx]\n"),
		PrintedCase(#"my uint64 @a = 1, 2; for @a { $_ = 18446744073709551615; say $_ }; say @a"#, "18446744073709551615\n18446744073709551615\n[18446744073709551615 18446744073709551615]\n"),
		PrintedCase(#"my int @a = 1, 2, 3, 4; for @a { if $_ %% 2 { $_ = 0 } else { $_++ } }; say @a"#, "[2 0 4 0]\n"),
		PrintedCase(#"my int @a = 0, 5; $_ = 7 unless $_ for @a; say @a"#, "[7 5]\n"),
		PrintedCase(#"my int @a = 1, 2; my @k; for @a { @k.push($_); $_++ }; say @k; say @a"#, "[1 2]\n[2 3]\n"),
		PrintedCase(#"my int @a = 1, 2, 3; my @c; for @a { @c.push({ $_ }) }; say @c.map({ $_() })"#, "(1 2 3)\n"),
		PrintedCase(#"my int @a = 1, 2; my @r = do for @a { $_++ }; say @r; say @a"#, "[1 2]\n[2 3]\n"),
		PrintedCase(#"my int @a = 1, 2, 3; for @a { $_ *= 10; next; say "no" }; say @a"#, "[10 20 30]\n"),
		PrintedCase(#"my int @a = 1, 2; try { for @a { $_ = "x" } }; say $!.^name; say @a"#, "X::AdHoc\n[1 2]\n"),
		PrintedCase(#"my int @a = 1, 2; my $n = 0; try { for @a { $n++; $_ = "x" } }; say $!.^name; say $n; say @a"#, "X::AdHoc\n1\n[1 2]\n"),
		PrintedCase(#"my int @a = 1, 2, 3; try { for @a { $_ = $_ == 1 ?? 9 !! "x" } }; say $!.^name; say @a"#, "X::AdHoc\n[9 2 3]\n"),
	]

	@Test("a loop writes the elements of a native array", arguments: NativeArrayLoopProgramTests.cases)
	func loops(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the limits of the size of an array")
struct ArraySizeLimitProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my int @a; try { @a[2**40] = 1 }; say $!.message; say @a.elems; say "on""#, "Cannot have more than 2147483648 elements in a native array\n0\non\n"),
		PrintedCase(#"try { my int @a[2**20;2**20] }; say $!.^name; say "on""#, "X::IllegalDimensionInShape\non\n"),
		PrintedCase(#"try { my @a[2**40;2**40] }; say $!.^name; say "on""#, "X::IllegalDimensionInShape\non\n"),
	]

	@Test("an array too large for the memory is an error the program can catch", arguments: ArraySizeLimitProgramTests.cases)
	func limits(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the shape of an attribute given by a constant")
struct ConstantShapeAttributeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"constant n = 3; class D { has @.a[n] }; say D.new.a.shape"#, "(3)\n"),
		PrintedCase(#"constant n = 3; class D { has @.a[n + 1; 2] }; say D.new.a.shape"#, "(4 2)\n"),
		PrintedCase(#"constant n = 3; role R { has @.a[n] }; class E does R { }; say E.new.a.shape"#, "(3)\n"),
	]

	@Test("a constant in the shape of an attribute is read", arguments: ConstantShapeAttributeProgramTests.cases)
	func shapes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
