// The metaoperators `R`, `S`, `X`, `Z`, `!` and the assignment form `op=` of
// each, run as whole programs through the public API: the order of the
// operands and the binding of a reversed operator, the lists that a cross and
// a zip make (several lists, an operator on the elements, an infinite list),
// the negated comparison and its chain, assignment, and the refusals.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: the reversing and sequencing metaoperators")
struct ReversingProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say 3 R- 10; say 1 R/ 4; say 2 R** 3; say 5 R% 3", "7\n4\n9\n3\n"),
		PrintedCase("say 'a' Rcmp 'b'; say 1 R<=> 2; say 1 R< 2", "More\nMore\nFalse\n"),
		PrintedCase("say 1 R~ 2 R~ 3; say 'ab' R~ 'cd'; say 3 Rx 'a'", "321\ncdab\naaa\n"),
		PrintedCase("say 1 R=> 2; say (1,2) R, (3,4)", "2 => 1\n((3 4) (1 2))\n"),
		// A reversed operator binds like its operator and groups the other way round.
		PrintedCase("say 1 + 2 R- 10; say 2 R* 3 + 4; say 5 R- 3 R- 1", "9\n10\n-7\n"),
		PrintedCase("say 1 S+ 2", "3\n"),
		PrintedCase("my $x = 1; $x [R-]= 5; say $x; my $a; $a [R~]= 'bar'; say $a", "4\nbar\n"),
	]

	@Test("the operands of a reversed operator change places", arguments: ReversingProgramTests.cases)
	func reversing(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the cross metaoperator")
struct CrossProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1,2) X (3,4); say 1,2 X 3,4; say <a b> X <c d>", "((1 3) (1 4) (2 3) (2 4))\n((1 3) (1 4) (2 3) (2 4))\n((a c) (a d) (b c) (b d))\n"),
		PrintedCase("say (1,2) X+ (10,20); say <a b> X~ <x y>; say (1,2) X** 2", "(11 21 12 22)\n(ax ay bx by)\n(1 4)\n"),
		PrintedCase("say <a b> X~ <c d> X~ <e f>", "(ace acf ade adf bce bcf bde bdf)\n"),
		PrintedCase("say ((1,2) X (3,4) X (5,6)).elems; say ((1,2) X (3,4)).elems", "8\n4\n"),
		// The first list may be infinite, the cross is read as far as it is asked for.
		PrintedCase("say ((1..*) X <a b>).head(3)", "((1 a) (1 b) (2 a))\n"),
		PrintedCase("say 1 X, 2; say (1,2) X, (3,4)", "((1 2))\n((1 3) (1 4) (2 3) (2 4))\n"),
		PrintedCase("say (1,2) Xcmp (1,2)", "(Same Less More Same)\n"),
	]

	@Test("the cross of lists is every combination of their elements", arguments: CrossProgramTests.cases)
	func crossing(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the zip metaoperator")
struct ZipProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1,2,3) Z (4,5,6); say (1,2,3) Z <a b>; say (1,2) Z+ (10,20)", "((1 4) (2 5) (3 6))\n((1 a) (2 b))\n(11 22)\n"),
		PrintedCase("say (1,2,3) Z (4,5,6) Z (7,8,9); say (1,2) Z~ <a b> Z~ <x y>", "((1 4 7) (2 5 8) (3 6 9))\n(1ax 2by)\n"),
		PrintedCase("say (1,2) Zcmp (1,3); say 1 Z=> 2; say <a b c> Z=> 1..3", "(Same Less)\n(1 => 2)\n(a => 1 b => 2 c => 3)\n"),
		PrintedCase("say (<a b> Z=> 1..2)", "(a => 1 b => 2)\n"),
		PrintedCase("my @z = 1,2 Z 3,4; say @z.elems; say (1,2) Z (3,4) Z (5,6)", "2\n((1 3 5) (2 4 6))\n"),
		// A list that never ends does not make the zip never end.
		PrintedCase("say ((1,2,3) Z (1..*)).elems; say (1..* Z <a b c>).list", "3\n((1 a) (2 b) (3 c))\n"),
		PrintedCase("say ((1..*) Z+ (10,20,30))", "(11 22 33)\n"),
		PrintedCase("my %h = <a b> Z=> 1,2; say %h<b>", "2\n"),
	]

	@Test("the zip of lists pairs their elements up to the shortest list", arguments: ZipProgramTests.cases)
	func zipping(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the negating metaoperator")
struct NegationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say 1 !== 2; say 3 !== 3; say 'a' !eq 'a'; say 1 !< 2", "True\nFalse\nFalse\nFalse\n"),
		PrintedCase("say (1,2) !eqv (1,2); say 1 !eqv 2; say 1 !=== 1; say 2 !<= 1", "False\nTrue\nFalse\nTrue\n"),
		PrintedCase("say 1 !after 2; say 4 !%% 2; say 'a' !lt 'b'", "True\nFalse\nFalse\n"),
		// In a chain each comparison is negated and all must hold.
		PrintedCase("say 1 !== 2 !== 1; say 1 !< 2 !< 3", "True\nFalse\n"),
		PrintedCase("say [!==] 1,2", "True\n"),
	]

	@Test("a negated comparison gives the opposite truth value", arguments: NegationProgramTests.cases)
	func negation(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the assignment form of an operator and of a metaoperator")
struct MetaAssignmentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $x = 3; $x += 2; say $x; my $s = 'a'; $s ~= 'b'; say $s", "5\nab\n"),
		PrintedCase("my @a = 1,2,3; @a »+=» 10; say @a", "[11 12 13]\n"),
		PrintedCase("my @a = 1,2,3; my @b = 4,5,6; @a »+=« @b; say @a", "[5 7 9]\n"),
		PrintedCase("my @a = 1,2; @a Z+= 10,20; say @a", "[11 22]\n"),
		PrintedCase("my $w = 0; $w X+= 2; say $w", "2\n"),
		PrintedCase("my @a = 1,2; @a X*= 10, 100; say @a", "[1000 2000]\n"),
		PrintedCase("my @a = 1,2,3; @a X*= 10; say @a", "[10 20 30]\n"),
	]

	@Test("the result of the operator is assigned to the left operand", arguments: MetaAssignmentProgramTests.cases)
	func assignments(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the errors of metaoperators")
struct MetaoperatorErrorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("try { EVAL '(1,2) X+ (3,4) X* (5,6)' }; say $!.^name", "X::Syntax::NonListAssociative\n"),
		PrintedCase("try { EVAL '1 Rcmp 2 Rcmp 3' }; say $!.^name", "X::Syntax::NonAssociative\n"),
		PrintedCase("try { EVAL '1 !% 2' }; say $!.^name", "X::Syntax::CannotMeta\n"),
		PrintedCase("try { EVAL '1 !+ 2' }; say $!.^name", "X::Syntax::CannotMeta\n"),
		PrintedCase("try { EVAL '1 X:= 2' }; say $!.^name", "X::Syntax::CannotMeta\n"),
		PrintedCase("try { EVAL 'my $a; $a R.= abs' }; say $!.^name", "X::Syntax::CannotMeta\n"),
		PrintedCase(#"try { EVAL '3 R. "foo"' }; say $!.^name"#, "X::Obsolete\n"),
	]

	@Test("a form that cannot be is an error of its own class", arguments: MetaoperatorErrorProgramTests.cases)
	func refusals(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
