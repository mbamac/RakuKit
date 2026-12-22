// The methods that change a `Buf` and the forms of `Blob`, run as whole
// programs through the public API.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: methods that change a Buf")
struct BufferMutationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $b = Buf.new(1); $b.push(2, 3); say $b.list"#, "(1 2 3)\n"),
		PrintedCase(#"my $b = Buf.new(1); my $f = $b.push((2, 3)); say $f.exception.^name; $f.so; say $b.list"#, "X::TypeCheck\n(1)\n"),
		PrintedCase(#"my $b = Buf.new(1); $b.push(); say $b.list; say $b.push(2) === $b"#, "(1)\nTrue\n"),
		PrintedCase(#"my $b = Buf.new(1); $b.push(300); $b.push(-1); say $b.list"#, "(1 44 255)\n"),
		PrintedCase(#"my $b = Buf.new(1); $b.append((2, 3), (4, 5)); say $b.list"#, "(1 2 3 4 5)\n"),
		PrintedCase(#"my $b = Buf.new(1); $b.append($b); say $b.list"#, "(1 1)\n"),
		PrintedCase(#"my $b = Buf.new(1); $b.unshift(2, 3); say $b.list; $b.prepend((7, 8)); say $b.list"#, "(2 3 1)\n(7 8 2 3 1)\n"),
		PrintedCase(#"my $b = Buf.new(1, 2, 3); say $b.pop; say $b.shift; say $b.list"#, "3\n1\n(2)\n"),
		PrintedCase(#"my $f = Buf.new.push("x"); say $f.exception.^name; say $f.exception.operation; $f.so"#, "X::TypeCheck\npush to Buf\n"),
		PrintedCase(#"my $f = Buf.new.pop; say $f.^name; say $f.exception.^name; $f.so"#, "Failure\nX::Cannot::Empty\n"),
		PrintedCase(#"my $f = Buf.new.shift; say $f.exception.^name; $f.so"#, "X::Cannot::Empty\n"),
		PrintedCase(#"try { Blob.new(1).push(2) }; say $!.^name; try { Blob.new(1).pop }; say $!.^name"#, "X::Multi::NoMatch\nX::Method::NotFound\n"),
		PrintedCase(#"my $b = Buf.new(1, 2, 3); say $b.splice.list; say $b.elems"#, "(1 2 3)\n0\n"),
		PrintedCase(#"my $b = Buf.new(1, 2, 3); say $b.splice(1).list; say $b.list"#, "(2 3)\n(1)\n"),
		PrintedCase(#"my $b = Buf.new(1, 2, 3); say $b.splice(1, 1).list; say $b.list"#, "(2)\n(1 3)\n"),
		PrintedCase(#"my $b = Buf.new(1, 2, 3); say $b.splice(1, 1, (8, 9)).list; say $b.list"#, "(2)\n(1 8 9 3)\n"),
		PrintedCase(#"my $b = Buf.new(1, 2, 3); $b.splice(1, 1, Buf.new(7, 8)); say $b.list"#, "(1 7 8 3)\n"),
		PrintedCase(#"my $b = Buf.new(1, 2, 3); $b.reallocate(5); say $b.list; $b.reallocate(1); say $b.list"#, "(1 2 3 0 0)\n(1)\n"),
		PrintedCase(#"my $b = Buf.new(1, 2); say $b.reallocate(1) === $b"#, "True\n"),
		PrintedCase(#"say Buf.allocate(3).list; say Buf.allocate(5, (1, 2)).list; say Blob.allocate(2, (1, 2, 3)).list"#, "(0 0 0)\n(1 2 1 2 1)\n(1 2)\n"),
		PrintedCase(#"say Buf.new(1, 2, 3).reverse.list; try { Blob.new.chars }; say $!.^name"#, "(3 2 1)\nX::Buf::AsStr\n"),
		PrintedCase(#"say (Buf.new(1, 2) ~ Buf.new(3)).list; say infix:<~>(Buf.new(1, 2)).^name"#, "(1 2 3)\nBuf\n"),
		PrintedCase(#"my $b = Buf.new(1); my $c = $b; $b.push(2); say $c.list"#, "(1 2)\n"),
	]

	@Test("a Buf grows, shrinks and is spliced in place", arguments: BufferMutationProgramTests.cases)
	func mutation(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
