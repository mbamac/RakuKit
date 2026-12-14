// A typed array through the hyper operators and `.clone`: the result keeps the
// type of the elements where the language keeps it (the arithmetic of an
// element with a number, a prefix operator), and is a plain list where the
// values are no longer of that type or the operator is a method call; the clone
// of an array keeps the type and the default of its elements.
//
// Expected values come from running the language, in both front-ends (they
// gave the same); the programs and the results are kept in
// `t/agents/test-writer/runda-G/` (`cases.txt` and the logs). A typed array here is an `Array` with a descriptor of its
// elements, so the programs show the type through what the array refuses.

import RakuKit
import Testing

@Suite("Programs: typed arrays under the hyper operators and clone")
struct TypedArrayHyperAndCloneProgramTests {
	static let hyperCases: [PrintedCase] = [
		// A product of integers is still an array of integers: a fractional element is refused.
		PrintedCase(
			#"my Int @foo = 1,2,3; my \r = @foo >>*>> 4; say r; try { r.push(0.5); say "pushed"; CATCH { default { say .^name } } }"#,
			"[4 8 12]\nX::TypeCheck::Assignment\n"),
		// A quotient is no longer integers: a plain list.
		PrintedCase(#"my Int @foo = 1,2,3; my \r = @foo >>/>> 4; say r; say r.^name"#, "(0.25 0.5 0.75)\nList\n"),
		PrintedCase(
			#"my Int @foo = 1,2,3; my \r = -<< @foo; say r; try { r.push(0.5); say "pushed"; CATCH { default { say .^name } } }"#,
			"[-1 -2 -3]\nX::TypeCheck::Assignment\n"),
		// A method called on every element gives a list.
		PrintedCase(#"my Int @foo = 1,2,3; my \r = @foo>>.Str; say r.^name"#, "List\n"),
		// An empty typed array stays typed.
		PrintedCase(
			#"my Int @e; my \r = @e >>+>> 1; say r.elems; try { r.push(0.5); say "pushed"; CATCH { default { say .^name } } }"#,
			"0\nX::TypeCheck::Assignment\n"),
		// An array of no type takes anything.
		PrintedCase(#"my @foo = 1,2,3; my \r = @foo >>*>> 4; say r.^name; r.push(0.5); say r"#, "Array\n[4 8 12 0.5]\n"),
	]

	@Test("the result of a hyper operator on a typed array is typed when its values are of the type", arguments: TypedArrayHyperAndCloneProgramTests.hyperCases)
	func hyper(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let cloneCases: [PrintedCase] = [
		PrintedCase(
			#"my Int @a = 1,2; my @c := @a.clone; try { @c.push("x"); say "pushed"; CATCH { default { say .^name } } }; say @c"#,
			"X::TypeCheck::Assignment\n[1 2]\n"),
		PrintedCase(
			#"my Int @a = 1,2; my @c := @a.clone; try { @c[0] = 0.5; say "assigned"; CATCH { default { say .^name } } }; say @a, @c"#,
			"X::TypeCheck::Assignment\n[1 2][1 2]\n"),
		// The default of the elements is kept, and the clone of an empty array is empty.
		PrintedCase(#"my @a is default(7); say @a.clone[5]; say @a.clone.elems"#, "7\n0\n"),
		// A plain array is cloned as before, and the clone is a copy.
		PrintedCase(#"my @a = 1,2,3; my @c = @a.clone; @c[0] = 9; say @a; say @c; say @a.clone.^name"#, "[1 2 3]\n[9 2 3]\nArray\n"),
		PrintedCase(#"my $l = (1,2,3); my $c = $l.clone; say $c; say $c.^name"#, "(1 2 3)\nList\n"),
	]

	@Test("the clone of an array keeps the type and the default of its elements", arguments: TypedArrayHyperAndCloneProgramTests.cloneCases)
	func clone(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
