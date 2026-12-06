// Forms of the language that a program uses every day, run as whole programs
// through the public API: `.=`, `with`/`orwith`/`without`, `state`, lists of
// variables in a declaration, placeholder parameters, captures, the return
// type, `is default`, `m//`, `my enum`, `do`, WhateverCode, heredocs,
// `.&name`, anonymous classes, `andthen`/`orelse`, ranges of strings, the
// result of `~~`, `EVAL` of a string and the smallest junctions.
//
// Expected output comes from running the language; the programs are in
// `t/agents/test-writer/e12b/cases.txt` and `cases2.txt`, which a driver there
// runs (both front-ends gave the same output). The cases where this program
// differs from the language on purpose are left out: the text of an
// enumeration value, the type of a missing `andthen` operand, autothreading.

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

@Suite("Programs: method call assignment")
struct MethodCallAssignmentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $a = -5; $a .= abs; say $a", "5\n"),
		PrintedCase("my $s = 'abc'; $s .= uc; say $s", "ABC\n"),
		PrintedCase("my @a = 3, 1, 2; @a .= sort; say @a", "[1 2 3]\n"),
	]

	@Test("a method call with an equals sign stores the result in the invocant", arguments: MethodCallAssignmentProgramTests.cases)
	func assignment(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: with, orwith and without")
struct DefinednessConditionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"with 5 { say "with $_" }"#, "with 5\n"),
		PrintedCase("with Any { say 'no' } else { say 'else' }", "else\n"),
		PrintedCase(#"with Any { say 'no' } orwith 7 { say "orwith $_" }"#, "orwith 7\n"),
		PrintedCase("without Any { say 'without' }", "without\n"),
		PrintedCase("my $x = Any; say 'mod' with 3; say 'skip' with $x", "mod\n"),
		PrintedCase(
			#"sub f($x) { with $x { "got $_" } orwith 1 { 'one' } else { 'none' } }; say f(5); say f(Any)"#,
			"got 5\none\n"),
	]

	@Test("the condition asks whether the value is defined, and the topic is that value", arguments: DefinednessConditionProgramTests.cases)
	func conditions(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: state variables and lists of declarations")
struct StateAndDeclarationListProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("sub c { state $n = 0; ++$n }; c(); c(); say c()", "3\n"),
		PrintedCase("for 1..3 { state $s = 10; say $s++ }", "10\n11\n12\n"),
		PrintedCase("my ($a, $b) = 1, 2; say $a + $b", "3\n"),
		PrintedCase("my ($a, $b) = 7; say $a; say $b.defined", "7\nFalse\n"),
		PrintedCase("my ($a, $b, $c) = 1, 2; say $c.defined; say ($a, $b).join(',')", "False\n1,2\n"),
		PrintedCase(#"my $x = 5; my ($p, $q) = $x, $x * 2; say "$p $q""#, "5 10\n"),
	]

	@Test("a state variable keeps its value, a list of variables is assigned from a list", arguments: StateAndDeclarationListProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: placeholders, captures, return types and defaults")
struct SignatureFormProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $f = { $^a ~ $^b }; say $f('x', 'y')", "xy\n"),
		PrintedCase("my $c = \\(1, 2, a => 3); sub f(|c) { c.elems }; say f(|$c)", "2\n"),
		PrintedCase("sub f(|c) { c.list.elems ~ ',' ~ c.hash.elems }; say f(1, 2, a => 3)", "2,1\n"),
		PrintedCase("sub f($x, |c) { $x ~ c.list.join('') }; say f(1, 2, 3)", "123\n"),
		PrintedCase("sub f(Int $x --> Str) { $x.Str }; say f(5)", "5\n"),
		PrintedCase("sub f(Int $x --> Int) { 'a' }; try f(1); say $!.^name", "X::TypeCheck::Return\n"),
		PrintedCase("sub f(--> Int) { return 5 }; say f()", "5\n"),
		PrintedCase("my $x is default(7); say $x; $x = 3; say $x; $x = Nil; say $x", "7\n3\n7\n"),
		PrintedCase("my $x is default(7) = 2; say $x", "2\n"),
	]

	@Test("a placeholder, a capture, a return type and a default are part of the signature", arguments: SignatureFormProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: matching, enumerations, do and WhateverCode")
struct ExpressionFormProgramTests {
	static let cases: [PrintedCase] = [
		// m// matches the topic, and is a regex on the right of ~~
		PrintedCase("say 'abc' ~~ m/b/; say ('abc' ~~ m/b/).Str", "｢b｣\nb\n"),
		PrintedCase("$_ = 'hello'; say m/ell/", "｢ell｣\n"),
		PrintedCase("say 'abc' ~~ /x/", "Nil\n"),
		PrintedCase("say 'ab' ~~ m/a/", "｢a｣\n"),
		PrintedCase(#"my $s = 'hello world'; say ($s ~~ m/ w \w+ /).Str"#, "world\n"),
		// ~~ with something that is not a regex gives a Bool
		PrintedCase("say 5 ~~ Int", "True\n"),
		PrintedCase("say (5 ~~ Int).WHAT", "(Bool)\n"),
		PrintedCase("say ('a' ~~ Int).WHAT", "(Bool)\n"),
		PrintedCase("say 5 ~~ { $_ > 3 }", "True\n"),
		// Enumerations, by the numbers of their values
		PrintedCase("my enum E <a b c>; say a + 0; say c + 0", "0\n2\n"),
		PrintedCase("my enum F (x => 5, y => 7, z => 9); say x + 0; say z + 0; say y + 0", "5\n9\n7\n"),
		// do
		PrintedCase("say do { 1; 2 }", "2\n"),
		PrintedCase("my $v = do if True { 'yes' } else { 'no' }; say $v", "yes\n"),
		// WhateverCode
		PrintedCase("my $f = * + 10; say $f(5)", "15\n"),
		PrintedCase("say (* + 1)(2)", "3\n"),
		PrintedCase("say (1, 2, 3).map(* * 2)", "(2 4 6)\n"),
		PrintedCase("say (1, 2, 3).grep(* > 1).elems", "2\n"),
		PrintedCase(
			"sub f(Int $x where * > 0) { $x }; say f(3); try f(-1); say $!.^name",
			"3\nX::TypeCheck::Binding::Parameter\n"),
	]

	@Test("a match, an enumeration, do and a whatever star give what the language gives", arguments: ExpressionFormProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: heredocs, method forms of routines, anonymous classes, ranges of strings")
struct TextAndCallFormProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $t = 'x'; say qq:to/END/;\n  hello $t\n    world\n  END\n", "hello x\n  world\n\n"),
		PrintedCase("sub double($n) { $n * 2 }; say 5.&double", "10\n"),
		PrintedCase("sub add($a, $b) { $a + $b }; say 5.&add(3)", "8\n"),
		PrintedCase("my $o = class { method hi { 'hi' } }.new; say $o.hi", "hi\n"),
		PrintedCase("my $c = class { method hi { 'hi' } }; say $c.new.hi; say $c.new.hi", "hi\nhi\n"),
		PrintedCase(
			"my $a = class { method m { 'a' } }; my $b = class { method m { 'b' } }; say $a.new.m ~ $b.new.m", "ab\n"),
		PrintedCase("say ('a'..'e').list", "(a b c d e)\n"),
		PrintedCase("say ('a'..'e').elems", "5\n"),
		PrintedCase("say ('1'..'4').list", "(1 2 3 4)\n"),
	]

	@Test("a heredoc, a call as a method, a class without a name and a range of strings", arguments: TextAndCallFormProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: andthen, orelse, EVAL and junctions")
struct ChainAndJunctionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1 andthen 2)", "2\n"),
		PrintedCase("say (Any orelse 3)", "3\n"),
		PrintedCase("say (0 orelse 3)", "0\n"),
		PrintedCase("say (5 andthen $_ + 1)", "6\n"),
		PrintedCase("say (Nil orelse 'fallback')", "fallback\n"),
		PrintedCase("say 'my $x = 20; $x + 1'.EVAL", "21\n"),
		PrintedCase("say '(1, 2, 3).map(* * 2)'.EVAL", "(2 4 6)\n"),
		// Junctions: the form, the truth, and what they accept
		PrintedCase(
			"say any(1, 2); say (1 | 2); say (1 & 2); say (1 ^ 2); say all(1, 2); say one(1, 2); say none(1, 2)",
			"any(1, 2)\nany(1, 2)\nall(1, 2)\none(1, 2)\nall(1, 2)\none(1, 2)\nnone(1, 2)\n"),
		PrintedCase("say ?any(0, 1); say ?all(1, 0); say ?one(1, 1); say ?none(0, 0)", "True\nFalse\nFalse\nTrue\n"),
		PrintedCase("say 2 ~~ any(1, 2)", "True\n"),
		PrintedCase("say 3 ~~ any(1, 2)", "False\n"),
		PrintedCase("say 3 ~~ (1 | 3)", "True\n"),
		PrintedCase("say (1, 2).any", "any(1, 2)\n"),
		PrintedCase("say any(1, 2).WHAT", "(Junction)\n"),
	]

	@Test("a chain of definedness tests, a string run as code and a junction", arguments: ChainAndJunctionProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
