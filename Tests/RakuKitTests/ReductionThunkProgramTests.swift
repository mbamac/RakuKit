// Reductions with an operator that may leave operands uncomputed (`&&`, `||`,
// `//`, `and`, `or`, `xor`, `^^`, `andthen`, `notandthen`, `orelse`) over a
// list that is written out: the operands after the first are computed only
// when the operator asks for them, in the plain form and in the triangle form;
// the triangle of the list operators gives `Nil` where the operator does; the
// reduction of one operand with the minus numifies it.
//
// Expected values come from running the language, and the programs with the
// results are kept in `t/agents/test-writer/runda-G/` (`cases.txt` and the
// logs; `run-lines.sh` runs them). The three cases of `middleOperandCases` are a decision of the
// project, not a value of the language: the language computes the operand in
// the middle once for every prefix of the triangle, here it is computed once.
//
// The programs need the built-in library, so they live here and not with the
// tests of the compiler.

import RakuKit
import Testing

@Suite("Programs: reductions that leave operands uncomputed")
struct ReductionThunkProgramTests {
	static let plainCases: [PrintedCase] = [
		// The operand the operator does not need is not computed.
		PrintedCase(#"my $s = 0; say [&&] 0, ++$s; say $s"#, "0\n0\n"),
		PrintedCase(#"my $s = 0; say [||] 0, ++$s; say $s"#, "1\n1\n"),
		PrintedCase(#"my $s = 0; say [//] Any, 3, ++$s; say $s"#, "3\n0\n"),
		PrintedCase(#"my $s = 0; say [xor] 1, 1, ++$s; say $s"#, "Nil\n0\n"),
		PrintedCase(#"my $s = 0; say [^^] 0, 0, $s++; say $s"#, "0\n1\n"),
		// The negation of a short-circuit operator keeps the short circuit.
		PrintedCase(#"my $s = 0; say [!&&] 0, ++$s; say $s"#, "True\n0\n"),
		// The reversed operator computes the right operand first.
		PrintedCase(#"my $s = 0; say [R&&] 0, ++$s; say $s"#, "0\n1\n"),
		// A topic operator hands the previous result to the code that follows.
		PrintedCase(#"say [andthen] 2, $_ * 10, $_ + 1"#, "21\n"),
		PrintedCase(#"say [orelse] Any, $_.^name"#, "Any\n"),
	]

	@Test("a reduction does not compute the operand that the operator leaves out", arguments: ReductionThunkProgramTests.plainCases)
	func plain(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let listShapeCases: [PrintedCase] = [
		// One list in parentheses is the list written out.
		PrintedCase(#"my $s = 0; say [&&] (0, ++$s); say $s"#, "0\n0\n"),
		// A flattened list is computed where it stands.
		PrintedCase(#"my $s = 0; say [&&] 1, |(0, ++$s); say $s"#, "0\n1\n"),
		PrintedCase(#"my $s = 0; say [&&] |(1,1), ++$s; say $s"#, "1\n1\n"),
		// A block and a code block of a star are values, not called.
		PrintedCase(#"my $s = 0; say ([&&] 1, { ++$s }).WHAT; say $s"#, "(Block)\n0\n"),
		PrintedCase(#"my $s = 0; say ([||] 0, *+1).WHAT; say $s"#, "(WhateverCode)\n0\n"),
		// One array is a list that is computed whole.
		PrintedCase(#"my @a = 1, 0, 3; say [&&] @a; say [||] @a"#, "0\n1\n"),
		// Nothing to reduce gives the identity of the operator.
		PrintedCase(#"say [&&] (); say [||] (); say [xor] (); say [andthen] (); say [orelse] ().raku"#, "True\nFalse\nFalse\nTrue\n()\n"),
	]

	@Test("the shape of the list decides which operands are computed", arguments: ReductionThunkProgramTests.listShapeCases)
	func listShape(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let triangleCases: [PrintedCase] = [
		// A left associative triangle repeats the result once the operator has stopped.
		PrintedCase(#"my $s = 0; say [\&&] 1,1,1,0,++$s; say $s"#, "(1 1 1 0 0)\n0\n"),
		PrintedCase(#"my $s = 0; say [\||] 0,0,0,0,++$s; say $s"#, "(0 0 0 0 1)\n1\n"),
		PrintedCase(#"my $s = 0; say [\||] 0, $s++, 0, ++$s; say $s"#, "(0 0 0 2)\n2\n"),
		// The triangle of the list operators ends at the first empty result.
		PrintedCase(#"my $s = 0; say ([\andthen] Int, ++$s).gist; say $s"#, "((Int))\n0\n"),
		PrintedCase(#"my $s = 0; say ([\orelse] Cool, ++$s).gist; say $s"#, "((Cool) 1)\n1\n"),
		// The results of the exclusive operators that are not a value are `Nil`.
		PrintedCase(#"my $s = 0; say [\xor] 1, 1, ++$s; say $s"#, "(1 Nil Nil)\n0\n"),
		PrintedCase(#"my $s = 0; say ([\^^] 1, 1, $s++).gist; say $s"#, "(1 Nil Nil)\n0\n"),
	]

	@Test("the triangle form computes the operands as the plain form does and keeps Nil as Nil", arguments: ReductionThunkProgramTests.triangleCases)
	func triangle(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let middleOperandCases: [PrintedCase] = [
		// An operand in the middle of a list triangle is computed once, not once
		// for every prefix that reaches it.
		PrintedCase(#"my $s = 0; say [\xor] 0, ++$s, 0; say $s"#, "(0 1 1)\n1\n"),
		PrintedCase(#"my $s = 0; say [\andthen] 1, ++$s, 1, 1; say $s"#, "(1 1 1 1)\n1\n"),
		PrintedCase(#"my $s = 0; say [\orelse] Any, $s++, Any, 5; say $s"#, "((Any) 0 0 0)\n1\n"),
	]

	@Test("the triangle of a list operator computes an operand in the middle only once", arguments: ReductionThunkProgramTests.middleOperandCases)
	func middleOperand(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the reduction of one operand with the minus")
struct SingleOperandMinusProgramTests {
	static let cases: [PrintedCase] = [
		// One operand is numified, not negated; no operand is zero.
		PrintedCase(#"say [-] 5; say [-] '5'; say [-] (); say [-] 10, 3, 2"#, "5\n5\n0\n5\n"),
		// A string that is not a number is a failure of the numification.
		PrintedCase(#"say ([-] 'hello').^name; say ([-] 'hello').exception.^name"#, "Failure\nX::Str::Numeric\n"),
	]

	@Test("the minus of one operand gives the number of the operand", arguments: SingleOperandMinusProgramTests.cases)
	func single(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
