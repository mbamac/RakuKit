// Calling a value that is not code: an object whose class has a `CALL-ME`
// method (positional and named arguments reach it), a junction of code
// objects (one call for each state, the result is a junction of the same
// kind), and an object without such a method (the error names the method).
//
// Expected values come from running the language, not from the code under
// test; the programs and the script that runs them in both front-ends of the
// reference are in `t/agents/test-writer/e21e/` (`cases.txt`, `run.pl`).

import RakuKit
import Testing

@Suite("Programs: CALL-ME of a class")
struct ClassCallMeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"class A { method CALL-ME($x, :$y) { "A:$x:$y" } }; my $a = A.new; say $a(1, :y(2))"#,
			"A:1:2\n"),
		PrintedCase(
			"class A { method CALL-ME(*@a) { @a.sum } }; my $a = A.new; say $a(1, 2, 3); say $a()",
			"6\n0\n"),
		PrintedCase(
			#"class A { method CALL-ME(:$k, :$m = 7) { "k=$k m=$m" } }; my $a = A.new; say $a(:k(5)); say $a(:k(1), :m(2))"#,
			"k=5 m=7\nk=1 m=2\n"),
		PrintedCase("class A { method CALL-ME($x) { $x * 2 } }; say A.new()(21)", "42\n"),
		PrintedCase(
			"class A { has $.n; method CALL-ME($x) { $!n + $x } }; my $a = A.new(n => 10); my @l = 1, 2; say @l.map({ $a($_) })",
			"(11 12)\n"),
	]

	@Test("an object is called through its CALL-ME method with all the arguments", arguments: ClassCallMeProgramTests.cases)
	func classCallMe(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: calling a junction of code")
struct JunctionCallProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my &f = -> $x { $x + 1 }; my &g = -> $x { $x * 2 }; say any(&f, &g)(5); say all(&f, &g)(5); say one(&f, &g)(5); say none(&f, &g)(5)",
			"any(6, 10)\nall(6, 10)\none(6, 10)\nnone(6, 10)\n"),
		PrintedCase(
			"my &f = -> $x { $x + 1 }; my &g = -> $x { $x * 2 }; my $r = any(&f, &g)(5); say $r ~~ Junction; say so $r == 10; say so $r == 7",
			"True\nTrue\nFalse\n"),
		// A junction inside a junction keeps its shape.
		PrintedCase(
			"my &f = -> $x { $x + 1 }; my &g = -> $x { $x * 2 }; say any(all(&f, &g), &f)(5)",
			"any(all(6, 10), 6)\n"),
		PrintedCase("my @subs = sub { 1 }, sub { 2 }; say any(@subs)(); say all(@subs)()", "any(1, 2)\nall(1, 2)\n"),
		PrintedCase("my &f = -> $x, :$n = 0 { $x + $n }; say any(&f, &f)(1, :n(2))", "any(3, 3)\n"),
	]

	@Test("a junction of code objects is called once for each of them", arguments: JunctionCallProgramTests.cases)
	func junctionCall(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: calling an object that cannot be called")
struct NotCallableProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my $x = 5; try $x(1); say $!.^name; say $!.message",
			"X::Method::NotFound\nNo such method 'CALL-ME' for invocant of type 'Int'\n"),
		PrintedCase(
			"class B { }; my $b = B.new; try $b(1); say $!.^name; say $!.message",
			"X::Method::NotFound\nNo such method 'CALL-ME' for invocant of type 'B'\n"),
		PrintedCase("class B { }; my $b = B.new; try $b(); say $!.message", "No such method 'CALL-ME' for invocant of type 'B'\n"),
	]

	@Test("without a CALL-ME method the error is the missing method", arguments: NotCallableProgramTests.cases)
	func notCallable(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
