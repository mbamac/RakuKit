// Coercion types and narrowed types on parameters and variables (`Int()`,
// `Int(Str)`, `Int:D`, `Int:U`), conditions on variables, the container of a
// variable (`.VAR`), the text a container gives for `.raku`, typed arrays and
// hashes (`Array[Int]`, `Hash[Str]`) and the check of `is rw` parameters.
//
// Expected values come from running the language, not from the code under
// test: each program is a line of `round-b.txt` or `round-b2.txt` in
// `t/agents/test-writer/e22/`, run one process per line with a time limit
// in both front-ends. Where the front-ends differ, the default one is
// followed.

import RakuKit
import Testing

@Suite("Programs: coercion types on parameters and variables")
struct CoercionTypeProgramTests {
	static let cases: [PrintedCase] = [
		// A coercion type on a parameter converts the argument before the body
		PrintedCase(#"sub f(Int() $x) { $x.raku }; say f("42"); say f(4.7)"#, "42\n4\n"),
		PrintedCase(#"sub f(Int(Str) $x) { $x.raku }; say f("42")"#, "42\n"),
		PrintedCase(#"sub f(Int:D(Str) $x) { $x }; say f("5").raku"#, "5\n"),
		PrintedCase("sub f(Int() $x) { $x }; say f(5.5).raku", "5\n"),
		PrintedCase(#"sub f(Int() $x) { $x }; try f("abc"); say $!.^name"#, "X::Str::Numeric\n"),
		PrintedCase(#"for "3", "4" -> Int() $x { print $x + 1, " " }; say """#, "4 5 \n"),
		// On a variable it converts what is assigned
		PrintedCase(#"my Int() $x = "7"; say $x.raku; say $x.WHAT.raku"#, "7\nInt\n"),
		PrintedCase("my Int() $x = 7.9; say $x.raku", "7\n"),
	]

	@Test("a coercion type converts the value it is given", arguments: CoercionTypeProgramTests.cases)
	func coercions(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: definiteness and conditions on variables")
struct VariableConditionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my Int:D $x = 5; say $x; try EVAL 'my Int:D $y;'; say $!.^name", "5\nX::Syntax::Variable::MissingInitializer\n"),
		PrintedCase("my Int:U $x; say $x.raku; try EVAL '$x = 5'; say $!.^name", "Int\nX::TypeCheck::Assignment\n"),
		PrintedCase("my $a where * > 3 = 5; say $a; try { $a = 1 }; say $!.^name; say $a", "5\nX::TypeCheck::Assignment\n5\n"),
		PrintedCase("try EVAL 'my Int $n where * > 3 = 1'; say $!.^name", "X::TypeCheck::Assignment\n"),
		PrintedCase("my Int:D @a; say @a.WHAT.raku", "Array[Int:D]\n"),
		PrintedCase("say (my Int:D @a = 1, 2).WHAT.raku", "Array[Int:D]\n"),
		PrintedCase(#"my Int:D @a = 1, 2; try @a.push("x"); say $! ~~ X::TypeCheck"#, "True\n"),
	]

	@Test("a smiley and a where clause on a variable are checked on every assignment", arguments: VariableConditionProgramTests.cases)
	func conditions(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the container of a variable")
struct VariableContainerProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $a = 5; say $a.VAR.WHAT.raku; say $a.VAR.name; say 5.VAR.WHAT.raku", "Scalar\n$a\nInt\n"),
		PrintedCase("my $a = 5; say $a.VAR.default.raku; say $a.VAR.of.raku", "Any\nMu\n"),
		PrintedCase("my @a = 1, 2; say @a.VAR.WHAT.raku; say @a.VAR.name", "Array\n@a\n"),
		PrintedCase("my %h; %h<a> = 1; say %h<a>.VAR.WHAT.raku", "Scalar\n"),
		PrintedCase("my $x = Int; say $x.VAR.of.raku", "Mu\n"),
		PrintedCase("my $p = 3; my $q := $p; say $p =:= $q; say $p =:= 3", "True\nFalse\n"),
		PrintedCase("say infix:<=:=>(42)", "True\n"),
		// A value in a container gets a dollar sign in front when it is a list
		PrintedCase("my $x = (1, 2); say $x.raku; my $y = 5; say $y.raku", "$(1, 2)\n5\n"),
		PrintedCase("say $(1, 2).raku; say $( ).raku; say $[1].raku; say ${a => 1}.raku", "$(1, 2)\n$( )\n$[1]\n${:a(1)}\n"),
		// A sequence and a slip keep their whole text inside the dollar form
		PrintedCase("say $((1, 2).Seq).raku; say $(slip(1, 2)).raku", "$((1, 2).Seq)\n$(slip(1, 2))\n"),
	]

	@Test("the container of a variable, and the text of a value in one", arguments: VariableContainerProgramTests.cases)
	func containers(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: typed arrays and hashes")
struct TypedContainerProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"say Array[Int].new(1, 2).raku; say Array[Int].WHAT.raku; say Hash[Str].WHAT.raku; say Array[Int].new(1, 2).WHAT.raku",
			"Array[Int].new(1, 2)\nArray[Int]\nHash[Str]\nArray[Int]\n"),
		PrintedCase(#"try Array[Int].new(1, "a"); say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase("say Array[Int:D].new(1, 2).WHAT.raku", "Array[Int:D]\n"),
		PrintedCase("say Hash[Int].new(a => 1).WHAT.raku", "Hash[Int]\n"),
	]

	@Test("a typed array or hash makes and names its own type", arguments: TypedContainerProgramTests.cases)
	func typed(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the check of an is rw parameter")
struct ReadWriteParameterProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("sub f($x is rw) { $x = 1 }; try f(5); say $!.^name", "X::Parameter::RW\n"),
		PrintedCase("sub f($x is rw) { $x = 1 }; my $v = 5; f($v); say $v", "1\n"),
	]

	@Test("a value that is not a container is refused by a parameter that is rw", arguments: ReadWriteParameterProgramTests.cases)
	func readWrite(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
