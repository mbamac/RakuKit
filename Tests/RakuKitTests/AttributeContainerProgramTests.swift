// The type of the container of an attribute (`has @.a is Buf`), `.return-rw`
// and `.return` on a variable, and the text of structures that hold
// themselves.
//
// Expected values come from running the language, not from the code under
// test: each program is a line of `round-b.txt` in `t/agents/test-writer/e22/`,
// run one process per line with a time limit in both front-ends. The numbers
// the reference puts in the names of structures that hold themselves are
// replaced by `N`.

import RakuKit
import Testing

@Suite("Programs: the container type of an attribute")
struct AttributeContainerTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("class C { has @.a is Buf }; say C.new.a.WHAT.raku", "Buf\n"),
		PrintedCase("class C { has @.a is Buf }; say C.new(a => (1, 2)).a.raku", "Buf.new(1,2)\n"),
		PrintedCase("class C { has %.h is BagHash }; say C.new.h.WHAT.raku", "BagHash\n"),
	]

	@Test("an attribute with a type after is holds an object of that type", arguments: AttributeContainerTypeProgramTests.cases)
	func attributes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: return and return-rw called as methods")
struct ReturnMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("sub f { my $x = 5; $x.return-rw }; say f()", "5\n"),
		// The container comes back, so an assignment to the call changes the variable
		PrintedCase("my $x = 5; sub f { $x.return-rw }; f() = 7; say $x", "7\n"),
		// In a block nested in the routine it still ends the routine
		PrintedCase("sub f { my $x = 5; { $x.return }; 9 }; say f()", "5\n"),
		PrintedCase("my $s = 5; sub ret { $s.return }; say ret()", "5\n"),
	]

	@Test("return and return-rw end the routine with the value or its container", arguments: ReturnMethodProgramTests.cases)
	func returns(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: structures that hold themselves")
struct SelfReferenceProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"my %h; %h<a> = %h; say %h.gist.subst(/\d+/, "N", :g); say %h.raku.subst(/\d+/, "N", :g)"#,
			"(\\Hash_N = {a => Hash_N})\n((my %Hash_N) = {:a(%Hash_N)})\n"),
		PrintedCase(
			#"my @a; @a[0] = @a; say @a.gist.subst(/\d+/, "N", :g); say @a.raku.subst(/\d+/, "N", :g)"#,
			"(\\Array_N = [Array_N])\n((my @Array_N) = [@Array_N,])\n"),
		// A cycle through two objects names the one that is reached again
		PrintedCase(
			#"my %h; my %g; %h<a> = %g; %g<b> = %h; say %h.gist.subst(/\d+/, "N", :g)"#,
			"(\\Hash_N = {a => {b => Hash_N}})\n"),
		PrintedCase(
			#"my %h; %h<a> = %h; say %h.Str.subst(/\d+/, "N", :g)"#,
			"(\\Hash_N = a\tHash_N)\n"),
	]

	@Test("the text of a structure that holds itself ends, and names the object it comes back to", arguments: SelfReferenceProgramTests.cases)
	func cycles(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
