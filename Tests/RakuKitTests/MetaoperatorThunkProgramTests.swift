// The operands that a cross, a zip or a negation computes only when the
// operator needs them, the cross of an operator that does not associate, the
// power after the hyper marks, a block called with the invocant as its first
// argument, the reversed comma as one value, and an operator named with its
// negation.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: operands computed only when needed under a cross, a zip and a negation")
struct MetaoperatorThunkProgramTests {
	static let cases: [PrintedCase] = [
		// An operand that is not a list in parentheses is computed at once.
		PrintedCase("my $s = 0; $s++ Xxx 0; say $s", "1\n"),
		PrintedCase("my $s = 0; (($s++,),) Xxx 0; say $s; (($s++,),) Xxx 1; say $s; (($s++,),) Xxx 9; say $s", "0\n1\n10\n"),
		PrintedCase("my Mu $s = 0; 0 Xand (($s++,),); say $s; 1 Xand (($s++,),); say $s", "0\n1\n"),
		PrintedCase("my Mu $s = 0; 0 X&& (($s++,),); say $s; 1 X&& (($s++,),); say $s", "0\n1\n"),
		PrintedCase("my Mu $s = 0; 1 Xor (($s++,),); say $s; 0 Xor (($s++,),); say $s", "0\n1\n"),
		PrintedCase("my Mu $s = 0; 1 X|| (($s++,),); say $s; 0 X|| (($s++,),); say $s", "0\n1\n"),
		PrintedCase("my Mu $s = 0; Nil Xandthen (($s++,),); say $s; 1 Xandthen (($s++,),); say $s; 23 Xandthen ($s = $_,); say $s", "0\n1\n23\n"),
		PrintedCase(
			"my Mu $s is default(Nil) = 0; 1 Xorelse (($s++,),); say $s; Nil Xorelse (($s++,),); say $s; Nil Xorelse ($s = $_,); say $s.raku",
			"0\n1\nNil\n"),
		PrintedCase("my $s = 0; say (0,1) Xand ($s++, 7); say $s", "(0 0 0 7)\n1\n"),
		PrintedCase("my $s = 0; say (($s++,),) Xxx 2; say $s", "(((0) (1)))\n2\n"),
		PrintedCase("my $s = 0; say [Z&&] (1,0,1),(1,2,++$s); say $s", "(1 0 1)\n1\n"),
		PrintedCase("my $s = 0; 0 !&& ++$s; say $s; 1 !&& ++$s; say $s", "0\n1\n"),
	]

	@Test("the operand that the operator may leave out is not computed", arguments: MetaoperatorThunkProgramTests.cases)
	func thunks(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: forms added to the metaoperators")
struct MetaoperatorFormsProgramTests {
	@Test("a cross of three lists with an operator that does not associate is an error that counts the lists", arguments: [
		PrintedCase(
			"try { say (1,2) Xcmp (3,4) Xcmp (5,6); CATCH { default { say .message } } }",
			"Incorrect number of elements for non-associative operator: expected 2, got 3\n"),
		PrintedCase(
			"try { say [Xcmp] (1,2),(3,4),(5,6); CATCH { default { say .message } } }",
			"Incorrect number of elements for non-associative operator: expected 2, got 3\n"),
		PrintedCase("say 1,2 Xcmp 3,4", "(Less Less Less Less)\n"),
	])
	func nonAssociative(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("the power after the hyper marks is applied to every element, also in a reduction", arguments: [
		PrintedCase("say (1,2,3)»²; say [+] (1,2,3)»²; say ((1,2),(3,4))»²", "(1 4 9)\n14\n((1 4) (9 16))\n"),
	])
	func hyperPower(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("a block after the ampersand is called with the invocant, also on every element", arguments: [
		PrintedCase(
			#"say <a b>».&{ $_ ~ 'x' }; say (1,2,3)».&{ $_ * 2 }; say "a".&{ $_ ~ "x" }; say 5.&{ $_ + 1 }"#,
			"(ax bx)\n(2 4 6)\nax\n6\n"),
	])
	func blockCall(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("the reversed comma is one value in a list of arguments", arguments: [
		PrintedCase("say (1,2) R, (3,4)", "((3 4) (1 2))\n"),
		PrintedCase("sub f(|c) { c.elems }; say f(1 R, 2); my @a = 1 R, 2 R, 3; say @a", "1\n[3 2 1]\n"),
	])
	func reversedComma(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("an operator named with its negation is the routine of the negated comparison", arguments: [
		PrintedCase("say &infix:<!==>(1, 2); say &infix:<!==>(2, 2); say infix:<!==>(1, 1)", "True\nFalse\nFalse\n"),
	])
	func negatedName(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
