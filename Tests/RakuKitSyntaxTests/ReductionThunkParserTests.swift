// Tests of the reduction with an operator that may leave its right operand
// uncomputed (`&&`, `||`, `//`, `and`, `or`, `xor`, `^^`, `andthen`,
// `notandthen`, `orelse`, and the negation of one of them) over a list that is
// written out. Every operand after the first becomes a code block that the
// reducer calls only when the operator asks for it, the same way an operator
// written between its operands does.
//
// Expected values for what a form means (which operand is computed, when) come
// from running the language; the shape of the tree is the one the generator
// relies on. Programs that run the forms are in `RakuKitTests`
// (`ReductionThunkProgramTests`).

import RakuKitSyntax
import Testing

private let reductionVariables = ["$a", "$b", "$c", "@a"]

@Suite("Parser: reductions with an operator that leaves operands uncomputed")
struct ReductionThunkParserTests {
	@Test("every operand after the first is a code block, and the reducer gets the thunking form of the operator", arguments: [
		TreeCase(
			"[&&] 0, ++$a",
			"(invoke (call METAOP_REDUCE_LEFT (call METAOP_THUNKED (str \"&&\"))) (int 0) (whatever-code 0 (prefix ++ (var $a))))"),
		TreeCase(
			"[\\or] 0, $a",
			"(invoke (call METAOP_REDUCE_LEFT (call METAOP_THUNKED (str \"or\")) (name True)) (int 0) (whatever-code 0 (var $a)))"),
		TreeCase(
			"[^^] $a, $b, $c",
			"(invoke (call METAOP_REDUCE_LIST (call METAOP_THUNKED (str \"^^\"))) (var $a) (var $b) (whatever-code 0 (var $c)))"),
	])
	func thunkedOperands(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: reductionVariables)
	}

	@Test("the operators that work on the previous result as the topic get a code block of the topic", arguments: [
		TreeCase(
			"[andthen] 1, $a",
			"(invoke (call METAOP_REDUCE_LIST (var &infix:<andthen>)) (int 1) (whatever-code 1 (list andthen (whatever-param 0) (var $a))))"),
	])
	func topicOperators(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: reductionVariables)
	}

	@Test("one list in parentheses is spread into its elements, so the reduction is the same as with the list written out", arguments: [
		TreeCase(
			"[&&] (0, $a)",
			"(invoke (call METAOP_REDUCE_LEFT (call METAOP_THUNKED (str \"&&\"))) (int 0) (whatever-code 0 (var $a)))"),
	])
	func spreadList(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: reductionVariables)
	}

	@Test("the negation of the operator is applied to the thunking form", arguments: [
		TreeCase(
			"[!&&] 0, $a",
			"(invoke (call METAOP_REDUCE_LEFT (call METAOP_NEGATE (call METAOP_THUNKED (str \"&&\")))) (int 0) (whatever-code 0 (var $a)))"),
	])
	func negated(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: reductionVariables)
	}

	@Test("the triangle form is the same reducer with its second argument", arguments: [
		TreeCase(
			"[\\&&] $a, $b",
			"(invoke (call METAOP_REDUCE_LEFT (call METAOP_THUNKED (str \"&&\")) (name True)) (var $a) (whatever-code 0 (var $b)))"),
	])
	func triangle(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: reductionVariables)
	}

	@Test("a reduction that has nothing to leave uncomputed has no code blocks", arguments: [
		// Literals are cheap and stay as they are.
		"[&&] 1, 2",
		// One argument that is not a list in parentheses: the list is computed whole.
		"[&&] @a",
		// A flattened list at the first place is one computed value.
		"[&&] |@a, $b",
		// The operator does not leave an operand out.
		"[+] $a, $b",
		// `xx` computes its left operand once for each copy, with a code block of its own.
		"[xx] $a, 2",
		// The reversed operator computes the right operand first.
		"[R&&] 0, $a",
	])
	func notThunked(code: String) throws {
		let text = try tree(code, declared: reductionVariables)
		#expect(!text.contains("METAOP_THUNKED"), "parsing \(code): \(text)")
		#expect(!text.contains("whatever-code 0 (var $a)"), "parsing \(code): \(text)")
	}

	// Code made of stars is a value of the reduction; the thunked form hands
	// it over as it is, where the routine of the operator would call it.
	@Test("code made of stars sends a reduction through the thunked form", arguments: [
		"[&&] 0, *+1",
		"[||] 0, *+1",
	])
	func starCodeIsHandedOver(code: String) throws {
		let text = try tree(code, declared: reductionVariables)
		#expect(text.contains("METAOP_THUNKED"), "parsing \(code): \(text)")
	}

	@Test("a pair is a value in a reduction and is not made a code block", arguments: ["[&&] 1, foo => $a"])
	func pairIsAValue(code: String) throws {
		let text = try tree(code, declared: reductionVariables)
		#expect(!text.contains("METAOP_THUNKED"), "parsing \(code): \(text)")
	}
}
