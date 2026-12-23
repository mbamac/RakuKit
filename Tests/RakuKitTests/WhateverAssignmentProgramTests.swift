// A star under an assignment with an operator (`* *= 2`), run as whole
// programs through the public API: the code changes its argument and gives
// the new value, and the operators that keep the star make no code.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: the star under an assignment with an operator")
struct WhateverAssignmentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a = 1, 2; say @a.map(* *= 2); say @a"#, "(2 4)\n[2 4]\n"),
		PrintedCase(#"my $f = * += 1; my $x = 5; say $f($x); say $x"#, "6\n6\n"),
		PrintedCase(#"my $f = * += *; my $x = 5; say $f($x, 3); say $x; say $f.arity"#, "8\n8\n2\n"),
		PrintedCase(#"my $x = 1; my $f = $x += *; say $f(4); say $x"#, "5\n5\n"),
		PrintedCase(#"my @a = "a", "b"; @a.map(* ~= "x").eager; say @a"#, "[ax bx]\n"),
		PrintedCase(#"my @a = 1, 5; @a.map(* max= 3).eager; say @a"#, "[3 5]\n"),
		PrintedCase(#"say (* //= 2).^name; say (* ||= 2).^name"#, "Whatever\nWhatever\n"),
		PrintedCase(#"try { * = 5 }; say $!.^name; say $!.message"#, "X::Assignment::RO\nCannot modify an immutable Whatever (*)\n"),
		PrintedCase(#"my $x = *; say $x.^name"#, "Whatever\n"),
		PrintedCase(#"try { * .= foo }; say $!.^name"#, "X::Method::NotFound\n"),
		PrintedCase(#"my @r = (* += 1, 2); say @r.elems; say @r[0].^name; say @r[1]"#, "2\nWhateverCode\n2\n"),
		PrintedCase(#"my @a; @a[0;0] = 1; my &f = * *= 3; f(@a[0;0]); say @a[0;0]"#, "3\n"),
	]

	@Test("the code assigns to its argument, or the star is a value", arguments: WhateverAssignmentProgramTests.cases)
	func assigns(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
