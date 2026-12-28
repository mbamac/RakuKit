// Forms written around method calls: `$.^name`, code in `».$( )`, a colon
// behind a call that marks an invocant, and `returns` after a method without
// a signature.
//
// Expected values are those of the rules of the language.

import RakuKit
import Testing

@Suite("Programs: syntax around method calls")
struct MethodSyntaxProgramTests {
	static let formCases: [PrintedCase] = [
		PrintedCase(#"class A { method who { $.^name } }; say A.who, " ", A.new.who"#, "A A\n"),
		PrintedCase(#"say (1, 2, 3)».$( * + 42 )"#, "(43 44 45)\n"),
		PrintedCase(#"my @a = 1, 2; say @a».$( * * 2 )"#, "[2 4]\n"),
		// In the first place the colon makes what stands in front of it the
		// invocant of a method named like the routine.
		PrintedCase(#"class R { method f($x) { "f$x" } }; class O { method m { R.new } }; my $o = O.new; say f($o.m(): 1)"#, "f1\n"),
		PrintedCase(#"class R { method f { "f" } }; class O { method m { R.new } }; my $o = O.new; say f($o.m():)"#, "f\n"),
		PrintedCase(#"class Bar { method baz returns Str { "Baz" } }; say Bar.baz; say Bar.^lookup("baz").returns.raku"#, "Baz\nStr\n"),
		PrintedCase(#"class Bar { method baz of Int { 1 } }; say Bar.baz"#, "1\n"),
		// A built-in method as a value gets the invocant without its container.
		PrintedCase(#"my $x = (1, 2); my $m = ().^lookup("elems"); say $x.$m, $m($x)"#, "22\n"),
		PrintedCase(#"say (1, 2).+elems"#, "(2 2)\n"),
		// `elems` of a list asks about the list as a whole, also as a value.
		PrintedCase(#"my @a = [1, 2], [3]; my $m = ().^lookup("elems"); say @a».$m"#, "(2 1)\n"),
	]

	@Test("the forms run", arguments: MethodSyntaxProgramTests.formCases)
	func forms(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// The text itself is not checked: a test module prints the code it was
	// given as a condition, and that must not raise an error.
	static let starCodeCases: [PrintedCase] = [
		PrintedCase(#"my $c = *.abs; my $d = * + 1; $c.gist; $d.gist; say "printed""#, "printed\n"),
	]

	@Test("the code of a Whatever star can be printed", arguments: MethodSyntaxProgramTests.starCodeCases)
	func starCode(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// Only the first argument of a call can be its invocant: behind a comma
	// the colon belongs to the method call in front of it.
	static let laterColonCases: [PrintedCase] = [
		PrintedCase(#"class O { method n($x) { "n$x" } }; sub f($a, $b) { "$a $b" }; my $o = O.new; say f(1, $o.n(): 2)"#, "1 n2\n"),
	]

	@Test("a colon behind a call after a comma gives the call its arguments", arguments: MethodSyntaxProgramTests.laterColonCases)
	func laterColon(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let returnCases: [RaisedCase] = [
		RaisedCase(#"class A { method m returns Int { "x" } }; A.m"#, "X::TypeCheck::Return", #"Type check failed for return value; expected Int but got Str ("x")"#),
	]

	@Test("the type after returns is checked", arguments: MethodSyntaxProgramTests.returnCases)
	func returnType(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
