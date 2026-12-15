// Reading a missing element, a `Failure` for an index out of range, `.raku` of
// values in containers, `Range` forms and `X::Cannot::Lazy`.
//
// Expected values come from running the language, not from the code under
// test; each program was run in a separate process with a time limit in both
// front-ends, which agree on every line below.

import RakuKit
import Testing

@Suite("Programs: reading does not autovivify, writing does")
struct AutovivificationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my %h; say %h<a><b>.defined; say %h.elems", "False\n0\n"),
		PrintedCase("my %h; my $x = %h<a><b>; say %h.elems; say %h<a>:exists", "0\nFalse\n"),
		PrintedCase("my @a; say @a[5].defined; say @a.elems", "False\n0\n"),
		PrintedCase("my @a; my $x = @a[5]; say @a.elems; say @a[5]:exists", "0\nFalse\n"),
		PrintedCase("my %h; %h<a>; say %h<a>:exists", "False\n"),
		PrintedCase("my %h; %h<a><b> = 1; say %h.elems; say %h<a>.keys; say %h<a><b>", "1\n(b)\n1\n"),
	]

	@Test("a read creates no element and an assignment creates the nested ones", arguments: AutovivificationProgramTests.cases)
	func reads(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a Failure for an index out of range")
struct IndexFailureProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my @a = 1,2; my $x = @a[*-5]; say $x.defined; say $x.^name; say $x.exception.^name",
			"False\nFailure\nX::OutOfRange\n"),
		PrintedCase(
			"my @a = 1,2; my $x = @a[*-5]; try { say $x + 1; CATCH { default { say .^name } } }",
			"X::OutOfRange\n"),
		PrintedCase(
			"my @a = 1,2; try { say @a[*-5] + 1; CATCH { default { say .^name } } }",
			"X::OutOfRange\n"),
		PrintedCase(
			"my @a = 1,2; my $i = -1; my $x = @a[$i]; say $x.^name; say $x.exception.message",
			"Failure\nIndex out of range. Is: -1, should be in 0..^Inf\n"),
	]

	@Test("an index before the start gives a Failure that is thrown on use", arguments: IndexFailureProgramTests.cases)
	func outOfRange(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: .raku of values in containers and typed hashes")
struct ContainerRakuProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $l = (1, 2); say $l.raku", "$(1, 2)\n"),
		PrintedCase("say ().item.raku", "$( )\n"),
		PrintedCase("say Pair.new(Mu, 1).raku", "(Mu) => 1\n"),
		PrintedCase("my Cool %h; say %h.WHAT", "(Hash[Cool])\n"),
	]

	@Test("the code form of an itemized list and a pair with a type object", arguments: ContainerRakuProgramTests.cases)
	func raku(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: Range forms")
struct RangeFormProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1..5).reverse", "(5 4 3 2 1)\n"),
		PrintedCase("say (1..5).reverse.WHAT", "(Seq)\n"),
		PrintedCase("say ^5", "^5\n"),
		PrintedCase("say (1..^5)", "1..^5\n"),
		PrintedCase("say (0^..^3)", "0^..^3\n"),
		PrintedCase("say (1..Inf).is-lazy", "True\n"),
		PrintedCase("say (1..5).is-lazy", "False\n"),
		PrintedCase("say (1..5).minmax", "(1 5)\n"),
		PrintedCase("say (1..^5).minmax", "(1 4)\n"),
		PrintedCase("say (1..5).bounds", "(1 5)\n"),
		PrintedCase("say (0^..^3).bounds", "(0 3)\n"),
	]

	@Test("a range reverses, prints, reports laziness and bounds", arguments: RangeFormProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: X::Cannot::Lazy")
struct CannotLazyProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my @a = 1..*; try @a.push(1); say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("my @a = 1..*; try @a.push(1); say $!.message", "Cannot push to a lazy list onto a Array\n"),
		PrintedCase("try (1..*).List.elems; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("try (1..*).List.elems; say $!.message", "Cannot .elems a lazy list\n"),
		PrintedCase(#"try { (1..*).elems; say "no" }; say $!.^name"#, "X::Cannot::Lazy\n"),
		PrintedCase("my @a = 1..*; try { say @a.elems }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase(
			"my @a = (1..*).map(* * 2); try { say @a.elems }; say $!.^name; say $!.message",
			"X::Cannot::Lazy\nCannot .elems a lazy list\n"),
	]

	@Test("an operation that needs the whole of a lazy list throws X::Cannot::Lazy", arguments: CannotLazyProgramTests.cases)
	func lazy(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
