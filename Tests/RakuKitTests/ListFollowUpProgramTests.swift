// Where the list functions meet other parts of the language, run as whole
// programs through the public API: `take` and `last` inside the code they are
// given, hyper method calls with a named argument, roles in a loop, `return`
// from an `is rw` routine, enumerations and the pairs of an object hash.
//
// Expected values come from running the language. One differs on purpose:
// `pairup` passes a pair held in a variable through as it is.

import RakuKit
import Testing

@Suite("Programs: take and last inside the code of a list function")
struct ListFunctionControlProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @r = gather { (1,2,3).unique(:as({ take $_ * 10; $_ })).eager }; say @r"#, "[10 20 30]\n"),
		PrintedCase(#"my @r = gather { (1,1,2).squish(:as({ take $_; $_ })).eager }; say @r"#, "[1 1 2]\n"),
		PrintedCase(#"say (1..6).toggle({ last if $_ == 3; True }).raku"#, "(1, 2).Seq\n"),
		PrintedCase(#"say (1..6).toggle(:off, { $_ > 2 }, { last if $_ == 5; True }).raku"#, "(3, 4).Seq\n"),
	]

	@Test("take goes to the gather around the call, last ends the result", arguments: ListFunctionControlProgramTests.cases)
	func control(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: are over values of several types")
struct CommonTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1, 1.5e0).are.^name; say (1, 'a').are.^name; say (Int, 1).are.^name"#, "Real\nCool\nInt\n"),
		PrintedCase(#"say (1, 'a').are(Cool); my $f = (1, 'a').are(Int); say $f.^name; say $f.exception.message; $f.so"#, "True\nFailure\nExpected 'Int' but got 'Str' in element 1\n"),
		PrintedCase(#"my $f = Int.are(Str); say $f.exception.message; $f.so"#, "Expected 'Str' but got 'Int'\n"),
	]

	@Test("are gives the nearest common type", arguments: CommonTypeProgramTests.cases)
	func common(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a named argument of a hyper method call")
struct HyperMethodAdverbProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has $.n; method m(:$x) { "$!n:$x" } }; say (A.new(n => 1), A.new(n => 2))».m(:x(5))"#, "(1:5 2:5)\n"),
		PrintedCase(#"class A { method m($v, :$x = 0) { $v + $x } }; say (A.new, A.new)».m(1, :x)"#, "(2 2)\n"),
		PrintedCase(#"say ((3,1,1), (2,2))».min(:k).raku"#, "((1, 2), (0, 1))\n"),
		PrintedCase(#"say ((1,2,3), (4,5,6))».rotor(2, :partial).raku"#, "(((1, 2), (3,)).Seq, ((4, 5), (6,)).Seq)\n"),
	]

	@Test("the argument reaches the method of every value", arguments: HyperMethodAdverbProgramTests.cases)
	func adverb(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: roles in a loop, return from an is rw routine, enumerations and object pairs")
struct ListFollowUpLanguageProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"for 1..2 -> $i { my role R { method v { $i } }; say (1 but R).v }"#, "1\n2\n"),
		PrintedCase(#"for 1..2 -> $i { say (1 but role { method v { $i } }).v }"#, "1\n2\n"),
		PrintedCase(#"my $x = 1; sub f() is rw { return $x }; say f(); try { f() = 5 }; say $!.defined; say $x"#, "1\nTrue\n1\n"),
		PrintedCase(#"my enum A <a b c>; say A.pick(*).elems"#, "3\n"),
		PrintedCase(#"my %h := :{ a => 1 }; say %h.pairs[0] === %h.pairs[0]"#, "True\n"),
		PrintedCase(#"my $x = 1; my $q = :a($x); my $p = ($q,).pairup.head; say $p.key; say $p.value.^name"#, "a\nInt\n"),
	]

	@Test("each behaves as it does outside the list functions", arguments: ListFollowUpLanguageProgramTests.cases)
	func behaviour(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: return-rw from an is rw routine")
struct ReturnContainerProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $x = 1; sub f() is rw { return-rw $x }; f() = 5; say $x"#, "5\n"),
		PrintedCase(#"my @a = 1,2; sub f($i) is rw { return-rw @a[$i] }; f(1) = 9; say @a"#, "[1 9]\n"),
	]

	@Test(
		"the container that was returned can be assigned to",
		.disabled("the routine return-rw is not there yet"),
		arguments: ReturnContainerProgramTests.cases
	)
	func returned(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the typed values of an enumeration")
struct EnumerationValueProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my enum A <a b c>; say A.WHO.values.map(*.value).sort.raku"#, "(0, 1, 2).Seq\n"),
		PrintedCase(#"my enum A <a b c>; say A.pick(*).sort.raku"#, "(A::a, A::b, A::c).Seq\n"),
	]

	@Test(
		"the values taken from the type are values of the type",
		.disabled("the values of an enumeration are not kept as values of its type yet"),
		arguments: EnumerationValueProgramTests.cases
	)
	func typed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
