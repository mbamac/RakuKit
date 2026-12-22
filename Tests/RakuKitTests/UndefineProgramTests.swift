// `undefine` on variables, containers, elements and what cannot be changed, run
// as whole programs through the public API.
//
// Expected values come from running the language. One differs on purpose: a
// scalar that holds an array or a hash goes back to its default.

import RakuKit
import Testing

@Suite("Programs: undefine")
struct UndefineProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $x = 1; undefine $x; say $x.raku; say defined $x"#, "Any\nFalse\n"),
		PrintedCase(#"my Int $x = 1; undefine $x; say $x.raku"#, "Int\n"),
		PrintedCase(#"my $x is default(42) = 1; undefine $x; say $x"#, "42\n"),
		PrintedCase(#"my Int:D $x = 1; try { undefine $x }; say $!.^name; say $x"#, "X::TypeCheck::Assignment\n1\n"),
		PrintedCase(#"my $x = 1; undefine($x) = 5; say $x"#, "5\n"),
		PrintedCase(#"my @a = 1, 2; my \b = @a; undefine @a; say @a.raku; say b.raku; say defined(@a)"#, "[]\n[]\nTrue\n"),
		PrintedCase(#"my %h = a => 1; undefine %h; say %h.raku"#, "{}\n"),
		PrintedCase(#"my Int @a = 1, 2; undefine @a; say @a.raku"#, "Array[Int].new()\n"),
		PrintedCase(#"my @a = 1, 2; undefine @a[0]; say @a.raku; say @a[0]:exists"#, "[Any, 2]\nTrue\n"),
		PrintedCase(#"my %h = a => 1; undefine %h<a>; say %h.raku"#, "{:a(Any)}\n"),
		PrintedCase(#"my ($x, $y) = 1, 2; undefine ($x, $y); say $x.raku; say $y.raku"#, "Any\nAny\n"),
		PrintedCase(#"my $x = [1, 2]; undefine $x; say $x.raku"#, "Any\n"),
		PrintedCase(#"my $x = {a => 1}; undefine $x; say $x.raku"#, "Any\n"),
		PrintedCase(#"my @a = 1, 2; my $x = @a; undefine $x; say @a.raku; say $x.raku"#, "[1, 2]\nAny\n"),
		PrintedCase(#"my Array $x = [1]; undefine $x; say $x.raku"#, "Array\n"),
		PrintedCase(#"try { undefine 5 }; say $!.^name; say $!.message"#, "X::Assignment::RO\nCannot modify an immutable Int (5)\n"),
		PrintedCase(#"constant c = 5; try { undefine c }; say $!.^name"#, "X::Assignment::RO\n"),
		PrintedCase(#"my \s = 5; try { undefine s }; say $!.^name"#, "X::Assignment::RO\n"),
		PrintedCase(#"sub f { }; try { undefine &f }; say $!.^name"#, "X::Assignment::RO\n"),
		PrintedCase(#"sub f($x) { undefine $x }; my $v = 1; try { f($v) }; say $!.defined; say $v"#, "True\n1\n"),
		PrintedCase(#"try { undefine Int }; say $!.^name"#, "X::Assignment::RO\n"),
		PrintedCase(#"try { undefine((1, 2)) }; say $!.^name"#, "X::Assignment::RO\n"),
		PrintedCase(#"try { 5.undefine }; say $!.^name"#, "X::Method::NotFound\n"),
	]

	@Test("undefine puts a container back to its default", arguments: UndefineProgramTests.cases)
	func undefine(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
