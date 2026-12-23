// The feed operators `==>` and `<==` as whole programs run through the public
// API: a chain of calls ending in an array, a feed into an existing array
// (it appends), the value of the feed as the last positional argument of a
// call, the stages that are not allowed, and the laziness of the stages.
//
// Expected values come from running the language, not from the code under
// test. The rules shown here: a call stage gets the value of the stage before
// it as one more, last positional argument (not flattened); a variable stage
// receives it by `.append` of the listed value; the sink into a variable is
// eager and dies when the source is lazy.
//
// Not pinned on purpose: `==>>` and `<<==` beyond the fact that they are not
// implemented, the text of the error for a bare `say` as the last stage, and
// a feed inside the argument list of a call.
//
// A program that uses `EVAL` starts with `use MONKEY-SEE-NO-EVAL`; it is the
// way to see an error that the language raises while it reads the text.

import RakuKit
import Testing

private func expectPrinted(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

private func evaluated(_ body: String, _ printed: String) -> PrintedCase {
	PrintedCase("use MONKEY-SEE-NO-EVAL; " + body, printed)
}

// MARK: Chains

@Suite("Programs: feeds into an array")
struct FeedChainProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"(1,2,3) ==> map { $_ * 2 } ==> my @r; say @r; say @r.^name"#, "[2 4 6]\nArray\n"),
		PrintedCase(#"my @a = 1,2,3,4; my @c <== grep { $_ %% 2 } <== @a; say @c"#, "[2 4]\n"),
		PrintedCase(#"my @r <== map { $_ + 1 } <== (1,2,3); say @r"#, "[2 3 4]\n"),
		PrintedCase(#"(1,2,3) ==> map { $_ * 2 } ==> grep { $_ > 2 } ==> my @r; say @r"#, "[4 6]\n"),
		// The source of a chain is computed first, then the stages in the order of the flow.
		PrintedCase(
			#"my @r; sub src { say "src"; (1,2) }; sub mid(*@x) { say "mid"; @x }; src() ==> mid() ==> @r; say @r"#,
			"src\nmid\n[1 2]\n"),
		// The own arguments of a stage are computed before the value that comes in.
		PrintedCase(
			#"sub mid($p, *@x) { say "mid $p"; @x }; my @r <== mid(say "arg") <== do { say "src"; 1 }; say @r"#,
			"arg\nsrc\nmid True\n[1]\n"),
		PrintedCase(#"my @r = (1..5 ==> grep { $_ %% 2 }); say @r; say (1..5 ==> grep { $_ %% 2 }).raku"#, "[2 4]\n(2, 4).Seq\n"),
		// The value of a feed into a variable is the list, not the array.
		PrintedCase(#"say (my @b <== 1,2).raku; say @b"#, "(1, 2)\n[1 2]\n"),
		// A feed binds looser than `or`; the value of the whole is the value of the last stage.
		PrintedCase(#"my @r; my $x = 1 ==> @r; say $x; say @r; my $y = (0 or 5 ==> @r); say @r"#, "1\n[1]\n[1 5]\n"),
	]

	@Test("a feed passes the value of one stage to the next and the last one may be an array", arguments: FeedChainProgramTests.cases)
	func chains(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Appending

@Suite("Programs: a feed into a variable appends")
struct FeedAppendProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @b = 9; (1,2) ==> @b; say @b"#, "[9 1 2]\n"),
		PrintedCase(#"my @a = 1, 2; my @b = 9; @a ==> @b; say @b; @b <== @a; say @b"#, "[9 1 2]\n[9 1 2 1 2]\n"),
		PrintedCase(#"my @a = 1, 2; my @d = (0,); @d <== @a; @d <== @a; say @d"#, "[0 1 2 1 2]\n"),
		// A variable in the middle of a chain gets the values and passes them on.
		PrintedCase(#"my @a = 1, 2; my @b; my @c; @a ==> @b ==> @c; say @b; say @c"#, "[1 2]\n[1 2]\n"),
		// What is appended is the list of the value, so a list in a list stays one element.
		PrintedCase(#"my @a; ((3,4),) ==> @a; say @a; say @a.elems"#, "[(3 4)]\n1\n"),
		PrintedCase(#"my %h; (1, 2) ==> %h; say %h"#, "{1 => 2}\n"),
		PrintedCase(#"my @a = 1,2; my $x = 5; try { @a ==> $x }; say $!.message.starts-with("Cannot resolve caller append")"#, "True\n"),
		PrintedCase(#"my @a = 1,2; my $y; @a ==> $y; say $y"#, "[1 2]\n"),
		PrintedCase(
			#"my @a = 1,2; my $x = 5; try { @a ==> $x }; say $!.^name; say $!.message.starts-with("Cannot resolve caller append(Int:D: Array:D); none of these signatures matches:")"#,
			"X::Multi::NoMatch\nTrue\n"),
	]

	@Test("a variable stage keeps what it had and appends the list it receives", arguments: FeedAppendProgramTests.cases)
	func appends(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let shapedCases: [PrintedCase] = [
		PrintedCase(#"my @a = 1,2; my @b[3]; try { @a ==> @b }; say $!.^name; say $!.operation"#, "X::IllegalOnFixedDimensionArray\nappend\n"),
		PrintedCase(#"my @a = 1,2; my @b[3]; try { @b <== @a }; say $!.^name; say @b.elems"#, "X::IllegalOnFixedDimensionArray\n3\n"),
	]

	@Test("a feed into an array with a shape is an error", arguments: FeedAppendProgramTests.shapedCases)
	func shaped(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: The last argument of a call

@Suite("Programs: a feed into a call")
struct FeedCallProgramTests {
	static let cases: [PrintedCase] = [
		// One more positional argument, after the arguments that are written; the list is not flattened for a plain parameter.
		PrintedCase(#"sub f(|c) { say c.raku }; (1,2) ==> f(); (1,2,3) ==> f(0)"#, "\\((1, 2))\n\\(0, (1, 2, 3))\n"),
		PrintedCase(
			#"sub f(*@x) { say @x.raku }; (1,2,3) ==> f(); 5 ==> f(); my @a = 1, 2; @a ==> f(0)"#,
			"[1, 2, 3]\n[5]\n[0, 1, 2]\n"),
		PrintedCase(#"sub f(+@x) { say @x.raku }; (1,2,3) ==> f()"#, "[1, 2, 3]\n"),
		PrintedCase(#"sub f(**@x) { say @x.raku }; (1,2,3) ==> f()"#, "[(1, 2, 3),]\n"),
		PrintedCase(#"sub f(*@z, :$n) { say @z.raku; say $n }; (1,2,3) ==> f(:n(4))"#, "[1, 2, 3]\n4\n"),
		PrintedCase(#"sub f($a, $b) { say 'ok' }; try { (1,2) ==> f() }; say $!.^name"#, "X::AdHoc\n"),
		// A call of a built-in routine takes it as its last argument too.
		PrintedCase(#"(1,2,3) ==> say(); (1, 2, 3) ==> say 0; ('a', 'b') ==> say 'z'"#, "(1 2 3)\n0(1 2 3)\nz(a b)\n"),
	]

	@Test("a call stage gets the value of the stage before it as its last positional argument", arguments: FeedCallProgramTests.cases)
	func calls(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Lazy sources

@Suite("Programs: feeds and laziness")
struct FeedLazyProgramTests {
	static let cases: [PrintedCase] = [
		// A sink into an array wants every value, so a lazy source dies and nothing is added.
		PrintedCase(#"try { my @a <== 0..Inf }; say $!.^name; say $!.message"#, "X::Cannot::Lazy\nCannot push a lazy list onto a Array\n"),
		PrintedCase(
			#"my @a; try { @a <== 0..Inf }; say $!.^name; my @b; try { 0..Inf ==> @b }; say $!.^name; say @b.elems"#,
			"X::Cannot::Lazy\nX::Cannot::Lazy\n0\n"),
		// The sink into an array is eager: a `gather` is run to its end.
		PrintedCase(#"my $c = 0; my @a <== gather for 1..5 { $c++; take $_ }; say $c; say @a"#, "5\n[1 2 3 4 5]\n"),
		// The stages `map` and `grep` stay lazy: nothing runs until the value is used.
		PrintedCase(#"my $c = 0; my $s = (1..10 ==> map { $c++; $_ }); say $c; say $s.^name"#, "0\nSeq\n"),
		PrintedCase(#"1..10 ==> map { $_ * 2 } ==> grep { $_ %% 4 } ==> say()"#, "(4 8 12 16 20)\n"),
		// A feed that is a statement of its own is sunk, so the `Seq` is run.
		PrintedCase(#"my $c = 0; 1..3 ==> map { $c++; $_ }; say $c"#, "3\n"),
	]

	@Test("the sink into a variable is eager and a lazy source dies, the stages of a call stay lazy", arguments: FeedLazyProgramTests.cases)
	func laziness(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let lazySequenceCases: [PrintedCase] = [
		PrintedCase(#"my @a; try { (1..*).map({ $_ * 2 }) ==> @a }; say $!.^name"#, "X::Cannot::Lazy\n"),
	]

	@Test(
		"a lazy map as the source of a feed into an array dies",
		.disabled("a Seq does not report that it is lazy yet, so the feed tries to take every value and runs the heap out"),
		arguments: FeedLazyProgramTests.lazySequenceCases)
	func lazySequence(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Stages that are not allowed

@Suite("Programs: a stage of a feed that is neither a call nor a variable")
struct FeedStageErrorProgramTests {
	private static let wording = "Only routine calls or variables that can '.append' may appear on either side\nof feed operators.\n"

	static let cases: [PrintedCase] = [
		evaluated(#"try EVAL '(1,2) ==> 5'; say $!.message"#, wording),
		evaluated(#"try EVAL 'my @a; @a ==> "x"'; say $!.message"#, wording),
		evaluated(#"try EVAL 'my @a; @a ==> .say'; say $!.message"#, wording),
		evaluated(#"try EVAL 'my @r; 1 ==> @r ==> 2'; say $!.message"#, wording),
		evaluated(#"try EVAL 'my @a = 1; @a ==> *'; say $!.message"#, wording),
		evaluated(#"try EVAL 'my @a = 1; @a ==> 5'; say $! ~~ X::Comp"#, "True\n"),
		// A code object is not a stage; the message suggests the call.
		evaluated(
			#"try EVAL 'sub c { }; my @a = 1; @a ==> &c'; say $!.message"#,
			"A feed may not sink values into a code object.\nDid you mean a call like 'c()' instead?\n"),
		evaluated(
			#"try EVAL 'my @a = 1; @a ==> &say'; say $!.message"#,
			"A feed may not sink values into a code object.\nDid you mean a call like 'say()' instead?\n"),
		evaluated(#"try EVAL 'my @a = 1; @a ==> my @b = 5'; say $!.message"#, "Cannot feed into shaped arrays, as one cannot '.append' to them.\n"),
		// The two operators that append the other way round are not implemented.
		evaluated(
			#"try EVAL 'my @a = 1; @a ==>> my @b'; say $!.^name; say $!.message"#,
			"X::Comp::NYI\n==>> feed operator not yet implemented. Sorry.\n"),
		evaluated(
			#"try EVAL 'my @a = 1; my @b <<== @a'; say $!.^name; say $!.message"#,
			"X::Comp::NYI\n<<== feed operator not yet implemented. Sorry.\n"),
		// The two directions do not mix in one chain without parentheses.
		evaluated(
			#"try EVAL 'my @r; 1 ==> @r <== 2'; say $!.^name; say $!.message"#,
			"X::Syntax::NonListAssociative\nOnly identical operators may be list associative; since '==>' and '<==' differ, they are non-associative and you need to clarify with parentheses\n"),
	]

	@Test("a stage that is no call and no variable is an error while the text is read", arguments: FeedStageErrorProgramTests.cases)
	func stages(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
