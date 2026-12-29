// A role mixed into the container of a variable or of an attribute, directly
// through `.VAR` or by a trait: the value can still be assigned, the role
// stays, and `.VAR.name` keeps its answer.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let doc = #"role doc { has $.doc is rw }; role Doc[Str:D $d] { has $.doc is rw = $d }; multi trait_mod:<is>(Attribute $a, doc, $arg) { $a.container.VAR does doc($arg) }; multi trait_mod:<is>(Variable:D $v, Str:D :$told!) { $v.var.VAR does Doc[$told] }; "#

@Suite("Programs: a role on the container of a variable")
struct VariableContainerRoleProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role M { method tag { "m" } }; my $a; $a.VAR does M; say $a.VAR.tag, " ", $a.VAR ~~ M, " ", $a.VAR.^name"#, "m True Scalar+{M}\n"),
		// Assigning changes the value and keeps the role.
		PrintedCase(#"role M { method tag { "m" } }; my $a = 1; $a.VAR does M; $a = 2; say $a, " ", $a.VAR.tag, " ", $a.^name"#, "2 m Int\n"),
		PrintedCase(#"role M { has $.n is rw = 5 }; my $a; $a.VAR does M; $a.VAR.n = 6; $a = "x"; say $a.VAR.n, " ", $a"#, "6 x\n"),
		PrintedCase(#"role M { }; my $a; my $b; $a.VAR does M; say $b.VAR ~~ M, " ", $b.VAR.^name"#, "False Scalar\n"),
		PrintedCase(#"role M { }; my $x = 1; $x.VAR does M; say $x.VAR.name"#, "$x\n"),
		PrintedCase(doc + #"my $dog is told("barks"); say $dog.VAR.doc; $dog = 3; say $dog, " ", $dog.VAR.doc"#, "barks\n3 barks\n"),
		PrintedCase(doc + #"my @birds is told("tweet"); my %cows is told("moo"); say @birds.VAR.doc, " ", %cows.VAR.doc; @birds = 1, 2; say @birds.doc, " ", @birds.elems"#, "tweet moo\ntweet 2\n"),
	]

	@Test("the container keeps the role through assignment", arguments: VariableContainerRoleProgramTests.cases)
	func variable(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a role on the container of an attribute")
struct AttributeContainerRoleProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(doc + #"class T { has $.dog is doc("barks"); has @.birds is doc("tweet"); has %.cows is doc("moo") }; my $t = T.new; say $t.dog.VAR.doc, " ", $t.birds.doc, " ", $t.cows.doc"#, "barks tweet moo\n"),
		PrintedCase(#"role M { method tag { "m" } }; class A { has $.x does M is rw }; my $o = A.new; say $o.x.VAR.tag; $o.x = 4; say $o.x, " ", $o.x.VAR.tag"#, "m\n4 m\n"),
		PrintedCase(doc + #"class T { has $.dog is rw is doc("barks") }; my $t = T.new(dog => 1); say $t.dog, " ", $t.dog.VAR.doc; $t.dog = 2; say $t.dog, " ", $t.dog.VAR.doc"#, "1 barks\n2 barks\n"),
		PrintedCase(doc + #"class T { has $.dog is doc("barks") }; say T.new.dog.VAR.doc, " ", T.new.dog.VAR.doc"#, "barks barks\n"),
		// Declared with the role, each object has attributes of the role of
		// its own; mixed in by a trait of the program, they are shared.
		PrintedCase(#"role M { has $.n is rw = 0 }; class A { has $.x does M }; my $a = A.new; my $b = A.new; $a.x.VAR.n = 1; say $a.x.VAR.n, " ", $b.x.VAR.n"#, "1 0\n"),
		PrintedCase(#"role M { has $.n is rw = 0 }; multi trait_mod:<is>(Attribute $a, :$m!) { $a.container.VAR does M }; class A { has $.x is m }; my $a = A.new; my $b = A.new; $a.x.VAR.n = 1; say $a.x.VAR.n, " ", $b.x.VAR.n"#, "1 1\n"),
	]

	@Test("new objects get it, assignment keeps it", arguments: AttributeContainerRoleProgramTests.cases)
	func attribute(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"role R { }; my $a = 1; say $a.VAR but R"#, "X::NYI", nil),
	]

	@Test("a copy of a container with a role is refused", arguments: AttributeContainerRoleProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
