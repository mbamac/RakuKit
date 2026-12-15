// The errors of the checks that are made before a program runs: a call that
// no candidate of a routine can take, a literal of one numeric type assigned
// to a variable of another, two types on one variable list, and a type
// before a type.
//
// Expected values come from running the language, not from the code under
// test: each program is a line of `round-b2.txt` or `round-b3.txt` in
// `t/agents/test-writer/e22/`, run one process per line with a time limit
// in both front-ends (the default one is followed).

import RakuKit
import Testing

@Suite("Programs: a call that can never work")
struct NeverWorkingCallProgramTests {
	static let cases: [PrintedCase] = [
		// The call is in the text of an EVAL and the routine in the unit around it
		PrintedCase(#"sub p(Int $i) { }; try EVAL 'p("a")'; say $! ~~ X::TypeCheck::Argument"#, "True\n"),
		PrintedCase("sub p(Int $i) { }; try EVAL 'p()'; say $! ~~ X::TypeCheck::Argument", "True\n"),
		PrintedCase("sub p(Int $i) { }; try EVAL 'p(1, 2)'; say $! ~~ X::TypeCheck::Argument", "True\n"),
		PrintedCase(#"sub p(Int $i where * > 0) { }; try EVAL 'p("a")'; say $! ~~ X::TypeCheck::Argument"#, "True\n"),
		// A call that can work, or whose argument is not known before the run, is no error of this kind
		PrintedCase("sub p(Int $i) { }; try EVAL 'p(1)'; say $!.defined", "False\n"),
		PrintedCase(#"sub p(*@a) { }; try EVAL 'p("a", 2)'; say $!.defined"#, "False\n"),
		PrintedCase(#"sub p(Int $i) { }; my $v = "a"; try p($v); say $!.^name"#, "X::TypeCheck::Binding::Parameter\n"),
	]

	@Test("a call with arguments no candidate takes is an error before the run", arguments: NeverWorkingCallProgramTests.cases)
	func neverWorks(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a literal of the wrong numeric type")
struct NumberLiteralTypeProgramTests {
	static let cases: [PrintedCase] = [
		// Assignment and declaration, with the literal of each other kind
		PrintedCase("try EVAL 'my Int $x; $x = 1.5'; say $!.^name", "X::Syntax::Number::LiteralType\n"),
		PrintedCase("try EVAL 'my Num $x; $x = 1'; say $!.^name", "X::Syntax::Number::LiteralType\n"),
		PrintedCase("try EVAL 'my Rat $x; $x = 1e0'; say $!.^name", "X::Syntax::Number::LiteralType\n"),
		PrintedCase("try EVAL 'my Int $x = 1e0'; say $!.^name", "X::Syntax::Number::LiteralType\n"),
		PrintedCase("try EVAL 'my Num $x = 1.5'; say $!.^name", "X::Syntax::Number::LiteralType\n"),
		PrintedCase("try EVAL 'my Rat $x = 1'; say $!.^name", "X::Syntax::Number::LiteralType\n"),
		PrintedCase("try EVAL 'my int $x; $x = 4.5'; say $!.^name", "X::Syntax::Number::LiteralType\n"),
		PrintedCase("try EVAL 'my num $x; $x = 4'; say $!.^name", "X::Syntax::Number::LiteralType\n"),
		// A negative literal, a division and a definite type are errors of the run
		PrintedCase("try EVAL 'my Int $x; $x = 1/2'; say $!.^name", "X::TypeCheck::Assignment\n"),
		PrintedCase("try EVAL 'my Int $x; $x = -4.5'; say $!.^name", "X::TypeCheck::Assignment\n"),
		PrintedCase("try EVAL 'my Num:D $x = 1'; say $!.^name", "X::TypeCheck::Assignment\n"),
		// A literal of the type of the variable is no error
		PrintedCase("try EVAL 'my Int $x = 5; say $x'; say $!.defined", "5\nFalse\n"),
		PrintedCase("try EVAL 'my Int $x; $x = -4; say $x'; say $!.defined", "-4\nFalse\n"),
	]

	@Test("a literal of one numeric type for a variable of another is an error before the run", arguments: NumberLiteralTypeProgramTests.cases)
	func literals(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let messageCases: [PrintedCase] = [
		// The text goes on a new line before it would pass 72 characters
		PrintedCase(
			"try EVAL 'my Int $x = 1.5'; say $!.message",
			"Cannot assign a literal of type Rat (1.5) to a variable ($x) of type\n"
				+ "Int. You can declare the variable to be of type Real, or try to coerce\n"
				+ "the value with 1.5.Int or Int(1.5), or just write the value as 1.\n"),
		PrintedCase(
			"try EVAL 'my Int $variable_with_a_long_name_for_the_check = 1.5'; say $!.message",
			"Cannot assign a literal of type Rat (1.5) to a variable\n"
				+ "($variable_with_a_long_name_for_the_check) of type Int. You can declare\n"
				+ "the variable to be of type Real, or try to coerce the value with 1.5.Int\n"
				+ "or Int(1.5), or just write the value as 1.\n"),
	]

	@Test("the text of the error is broken into lines as the language does", arguments: NumberLiteralTypeProgramTests.messageCases)
	func messages(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: two types on one variable")
struct ConflictingTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"try EVAL 'my @a is Int is Str'; say $!.^name; say $!.message",
			"X::Syntax::Variable::ConflictingTypes\nStr not allowed here; variable list already declared with type Int\n"),
		// The fields hold the type objects
		PrintedCase(
			"try EVAL 'my %h is Map is Map'; say $!.^name; say $!.outer.^name; say $!.inner.^name",
			"X::Syntax::Variable::ConflictingTypes\nMap\nMap\n"),
		PrintedCase("try EVAL 'my Int Str $x'; say $!.^name", "X::Comp::NYI\n"),
	]

	@Test("a second type on a variable is refused", arguments: ConflictingTypeProgramTests.cases)
	func conflicts(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
