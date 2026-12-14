// The hyper operators, run as whole programs through the public API: an
// operator applied to the elements of two lists (the sides that may be
// repeated, the error when the lists differ), the prefix and the postfix forms,
// the method called on every element, the subscripts after the marks, hashes
// and nested lists.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: the infix hyper operator")
struct HyperInfixProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1,2,3) »+« (4,5,6); say (1,2,3) >>+<< (4,5,6); say (1,2,3) »+« (4,5,6) »*« (1,1,1)", "(5 7 9)\n(5 7 9)\n(5 7 9)\n"),
		PrintedCase("say (1,2,3) »+» 1; say (1,2,3) >>+>> 10; say 1 «+« (1,2,3); say 1 «+» (1,2,3)", "(2 3 4)\n(11 12 13)\n(2 3 4)\n(2 3 4)\n"),
		// The shorter side is repeated where the marks point away from the operator.
		PrintedCase("say (1,2,3,4) «+» (10,20); say (1,2) <<+>> (10,20,30,40); say (1,2,3) »+» (10,)", "(11 22 13 24)\n(11 22 31 42)\n(11 12 13)\n"),
		PrintedCase("say (1,2,3) «+» (10,); say (1,2,3) «+« (10,20,30); say (1,2) «~» ('a','b','c')", "(11 12 13)\n(11 22 33)\n(1a 2b 1c)\n"),
		PrintedCase("say <a b> »~« <c d>; say <a b c> »x» 2; say (1,2) »<=>« (2,1)", "(ac bd)\n(aa bb cc)\n(Less More)\n"),
		PrintedCase("say (1,2,3) »==« (1,5,3); say (1,2,3) »min« (3,2,1); say (3,4) »**« (2,2)", "(True False True)\n(1 2 1)\n(9 16)\n"),
		PrintedCase("say (1,2) »&&« (0,3); say (1,2) »//« (0,3); say 'x' «~« (1,2)", "(0 3)\n(1 2)\n(x1 x2)\n"),
		PrintedCase("say <1 2> »+« <3 4>; say (1,2,3).map(* + 1) »+» 1; say (1,2,3).Seq »+» 1", "(4 6)\n(3 4 5)\n(2 3 4)\n"),
		PrintedCase("say [+] (1,2,3) »*« (4,5,6)", "32\n"),
	]

	@Test("an operator is applied to the elements of two lists", arguments: HyperInfixProgramTests.cases)
	func infix(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// The kind of the list on the left is kept.
	static let shapeCases: [PrintedCase] = [
		PrintedCase("say ([1,2] »+« [3,4]).^name; say ((1,2) »+« (3,4)).^name; say ([1,2] »+» 1).^name", "Array\nList\nArray\n"),
		PrintedCase("my @a = 1,2,3; my @b = 4,5,6; say @a »+« @b", "[5 7 9]\n"),
		PrintedCase("say ((1,2,3) »+« (4,5,6)).elems", "3\n"),
		// The operator reaches into nested lists.
		PrintedCase("say (1,(2,3)) »+« (10,(20,30)); say [1,[2,3]] »*» 2", "(11 (22 33))\n[2 [4 6]]\n"),
	]

	@Test("the result keeps the kind of the list and the nesting", arguments: HyperInfixProgramTests.shapeCases)
	func shape(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("two lists of other lengths where neither side may be repeated are an error with the numbers of elements")
	func nonDwim() throws {
		try expectStageOutput(
			PrintedCase(
				"try { (1,2,3) »+« (1,2); CATCH { default { say .^name; say .left-elems; say .right-elems; say .recursing } } }",
				"X::HyperOp::NonDWIM\n3\n2\nTrue\n"))
		try expectStageOutput(
			PrintedCase(
				"try { (1,2) »+« 5; CATCH { default { say .^name; say .left-elems; say .right-elems } } }",
				"X::HyperOp::NonDWIM\n2\n1\n"))
		try expectStageOutput(
			PrintedCase(
				"try { (1,2,3) >>+<< (1,2); CATCH { default { say .^name } } }", "X::HyperOp::NonDWIM\n"))
	}

	@Test("a list that never ends on a side that may not be repeated is an error")
	func infinite() throws {
		try expectStageOutput(
			PrintedCase(
				"try { (1..*) »+« (1,2); CATCH { default { say .^name } } }", "X::HyperOp::Infinite\n"))
	}
}

@Suite("Programs: the prefix, the postfix and the method forms of the hyper operator")
struct HyperUnaryProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say -« (1,2,3); say -<< [1,[2,3]]; say !« (0,1); say ?« (0,5); say ~« (1,2)", "(-1 -2 -3)\n[-1 [-2 -3]]\n(True False)\n(False True)\n(1 2)\n"),
		PrintedCase("say -« [1,2]; say (-« [1,2]).^name", "[-1 -2]\nArray\n"),
		PrintedCase("my @a = 1,2; ++« @a; say @a", "[2 3]\n"),
		PrintedCase("my @a = 1,2; @a»++; say @a; @a>>--; say @a", "[2 3]\n[1 2]\n"),
		PrintedCase("say (1,2,3)».succ; say <a b>».uc; say (1,2,3)>>.succ; say (1,2,3)».Int", "(2 3 4)\n(A B)\n(2 3 4)\n(1 2 3)\n"),
		PrintedCase("say ((1,2),(3,4))».sum; say (1,2,3)».Str.join('|'); say (1,2,3)».join('-')", "(3 7)\n1|2|3\n(1 2 3)\n"),
		PrintedCase("say (1,2)».say", "1\n2\n(True True)\n"),
		PrintedCase("say <a b>».&uc; say (1,2,3)».&{$_ * 2}", "(A B)\n(2 4 6)\n"),
		PrintedCase("say (1,2,3)»²; say [+] (1,2,3)»²", "(1 4 9)\n14\n"),
	]

	@Test("an operator or a method is applied to every element", arguments: HyperUnaryProgramTests.cases)
	func unary(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let subscriptCases: [PrintedCase] = [
		PrintedCase("my @a = 1,2,3; say @a»[0]", "(1 2 3)\n"),
		PrintedCase("my @a = [1,2],[3,4]; say @a»[1]; say ((1,2),(3,4))»[0]", "(2 4)\n(1 3)\n"),
		PrintedCase("my @a = {a => 1},{a => 2}; say @a»<a>", "(1 2)\n"),
	]

	@Test("a subscript after the marks is applied to every element", arguments: HyperUnaryProgramTests.subscriptCases)
	func subscripts(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the hyper operator on hashes")
struct HyperHashProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my %h = a => 1, b => 2; say (%h »+» 10).sort; say (-« %h).sort", "(a => 11 b => 12)\n(a => -1 b => -2)\n"),
		PrintedCase("my %h = a => 1, b => 2; say (%h »+« %h).sort; say (%h »*» 2).^name", "(a => 2 b => 4)\nHash\n"),
		PrintedCase("my %h = a => 1, b => 2; my %g = a => 10, b => 20; say (%h »+« %g).sort", "(a => 11 b => 22)\n"),
		// A side that may be repeated takes the keys of the other side, or the keys both have.
		PrintedCase("my %h = a => 1; my %g = a => 10, b => 20; say (%h «+» %g).sort; say (%h »+« %g).sort", "(a => 11)\n(a => 11 b => 20)\n"),
	]

	@Test("the values of a hash are the elements, the keys are matched", arguments: HyperHashProgramTests.cases)
	func hashes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
