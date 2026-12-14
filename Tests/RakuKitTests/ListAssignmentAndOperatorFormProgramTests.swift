// List assignment from a lazy source, the text of a regex written with a
// declarator, a hyper operator around a reversed one, `,=` on something that
// is not a variable, the reduction operators as routines named by their
// symbol, and the negated and reversed forms of `=:=`.
//
// Expected values come from running the language, not from the code under
// test; the programs and the script that runs them in both front-ends of the
// reference are in `t/agents/test-writer/e21e/` (`cases.txt`, `run.pl`).
// A program that would not end with a lazy source and a `*` among the
// targets is left out on purpose.

import RakuKit
import Testing

@Suite("Programs: list assignment from a lazy source")
struct LazyListAssignmentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my ($a, @b) = 1..*; say $a; say @b[^2]; say @b.is-lazy", "1\n(2 3)\nTrue\n"),
		PrintedCase("my ($a, @b) = 1...*; say $a; say @b[^2]; say @b.is-lazy", "1\n(2 3)\nTrue\n"),
		PrintedCase("my ($a, @b) = (1, 2, 3).lazy; say $a; say @b.is-lazy; say @b[0]; say @b", "1\nTrue\n2\n[...]\n"),
		// A range that is an element of the list is not the source.
		PrintedCase("my ($a, @b) = 5, 1..*; say $a; say @b.elems", "5\n1\n"),
		PrintedCase("my ($a, @b) = 1, 2, 3; say $a; say @b; say @b.is-lazy", "1\n[2 3]\nFalse\n"),
		PrintedCase("my ($c, $d, @e) = 1..*; say $c; say $d; say @e[^3]", "1\n2\n(3 4 5)\n"),
		// A target that only skips a value counts as a place for one.
		PrintedCase("my ($c, $, @d) = 1..5; say $c; say @d", "1\n[3 4 5]\n"),
		PrintedCase("my ($c, @d); ($c, *, @d) = 1..5; say $c; say @d", "1\n[3 4 5]\n"),
	]

	@Test("the array that takes the rest of a lazy source stays lazy", arguments: LazyListAssignmentProgramTests.cases)
	func lazyListAssignment(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the text of a regex")
struct RegexTextProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say regex { a }.gist; say token { a }.gist; say rule { a b }.gist", "regex { a }\ntoken { a }\nrule { a b }\n"),
		PrintedCase(
			"say regex { a }.raku; say (my regex { a }).gist; say rx/a/.gist; say /a b/.gist",
			"regex { a }\nregex { a }\nrx/a/\n/a b/\n"),
		PrintedCase("my regex foo { a+ }; say \"caab\" ~~ /<foo>/; say ~$/", "｢aa｣\n foo => ｢aa｣\naa\n"),
	]

	@Test("the text of a regex starts with the word that declared it", arguments: RegexTextProgramTests.cases)
	func regexText(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: hyper operators around operators with a prefix")
struct HyperAroundMetaoperatorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my @d = <x y>; my @a = <a b>; say @d <<R~<< @a; say @d «R~« @a",
			"[ax by]\n[ax by]\n"),
		PrintedCase("my @d = <x y>; my @a = <a b>; say @d <<~<< @a; say @d «~« @a", "[xa yb]\n[xa yb]\n"),
		// A longer symbol is read first, then a shorter one that ends before the closing signs.
		PrintedCase("my @a = 8, 16; say @a >>+>>> 1; say @a »+>» 1", "[4 8]\n[4 8]\n"),
		PrintedCase("my @a = 1, 2; my @b = 3, 4; say @a >>R+>> @b; say @a <<R+>> @b", "[4 6]\n[4 6]\n"),
		PrintedCase(#"say "ab" R~ "cd""#, "cdab\n"),
	]

	@Test("the closing signs of a hyper operator are found even when the operator ends with them", arguments: HyperAroundMetaoperatorProgramTests.cases)
	func hyperAround(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: comma assignment on the result of a call")
struct CommaAssignmentTargetProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"class C { has %.h = :foo(42); method h() { %!h } }; my $o = C.new; $o.h ,= :bar(100); say $o.h.sort",
			"(bar => 100 foo => 42)\n"),
		PrintedCase("say ([] ,= 42).elems; say ([] ,= 42)[1]", "2\n42\n"),
	]

	@Test(",= adds to the hash or the array that the left side gives", arguments: CommaAssignmentTargetProgramTests.cases)
	func commaAssignment(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: reductions as routines named by their symbol")
struct ReductionRoutineNameProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say &prefix:<[**]>(2, 3, 2); say prefix:<[**]>(2, 3, 2)", "512\n512\n"),
		PrintedCase("say &prefix:<[+]>(1, 2, 3); say &prefix:<[R-]>(1, 2, 3); say &prefix:<[\\+]>(1, 2, 3)", "6\n0\n(1 3 6)\n"),
	]

	@Test("a reduction operator is a routine that takes the list", arguments: ReductionRoutineNameProgramTests.cases)
	func reductionRoutine(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: negated and reversed container identity")
struct ContainerIdentityFormProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $q = 3; say $q !=:= $q; my $r = 3; say $q !=:= $r", "False\nTrue\n"),
		PrintedCase(
			"my $q = 3; my $r = 3; say $q R=:= $r; say $q R=:= $q; say [=:=] $q, $r; say [=:=] $q, $q",
			"False\nTrue\nFalse\nTrue\n"),
		PrintedCase(
			"my $q = 3; my $r = 3; say ($q X!=:= $q); say [!=:=] $q, $q; say [!=:=] $q, $r",
			"(False)\nFalse\nTrue\n"),
		PrintedCase("my @t = 1, 2; say @t[0] !=:= @t[0]; say @t[0] !=:= @t[1]", "False\nTrue\n"),
		// Negation of other operators is not affected.
		PrintedCase("say 9 !%% 3; say 4 !=:= 5", "False\nTrue\n"),
	]

	@Test("the operands keep their containers through the negation, the reversal and the reduction", arguments: ContainerIdentityFormProgramTests.cases)
	func containerIdentity(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
