// Operators a program declares (`sub infix:<...>`, `prefix`, `postfix`,
// `circumfix`, `term`), their precedence and associativity traits, pairs
// passed to an operator or a call after its operands, multi candidates for
// a standard operator, and the line of the source (`$?LINE`) and the form
// of `=~`, run as whole programs through the public API.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends. A line end inside a program is
// written \n in the snippet list.

import Foundation
import RakuKit
import Testing

@Suite("Programs: operators declared by a program")
struct UserOperatorProgramTests {
	static let declaredCases: [PrintedCase] = [
		PrintedCase("sub infix:<+++>($a, $b) { $a + $b + 1 }; say 1 +++ 2; say 1 +++ 2 +++ 3; say 2 * 3 +++ 4; say infix:<+++>(1, 2); say &infix:<+++>(1, 2)", "4\n8\n11\n4\n4\n"),
		PrintedCase("sub infix:<+++>($a, $b) { $a + $b + 1 }; my $x = 1; $x +++= 5; say $x", "7\n"),
		PrintedCase("sub infix:<+++>($a, $b) { $a + $b + 1 }; say (1, 2, 3).reduce(&infix:<+++>); say [+++] 1, 2, 3; say [\\+++] 1, 2, 3", "8\n8\n(1 4 8)\n"),
		PrintedCase("sub prefix:<¬>($x) { !$x }; say ¬ 0; say ¬ 1; say prefix:<¬>(0)", "True\nFalse\nTrue\n"),
		PrintedCase("sub postfix:<‼>($n) { [*] 1..$n }; say 5‼; say postfix:<‼>(4)", "120\n24\n"),
		PrintedCase("sub circumfix:<⟦ ⟧>(@a) { @a.elems }; say ⟦1, 2, 3⟧", "3\n"),
		PrintedCase("sub circumfix:<⟦ ⟧>(*@a) { @a.elems }; say ⟦⟧; say ⟦1⟧; say ⟦1, 2, 3⟧", "0\n1\n3\n"),
		PrintedCase("sub term:<zz>() { 42 }; say zz; say zz + 1", "42\n43\n"),
		PrintedCase("multi sub infix:<⊞>(Int $a, Int $b) { 'int' }; multi sub infix:<⊞>(Str $a, Str $b) { 'str' }; say 1 ⊞ 2; say 'a' ⊞ 'b'", "int\nstr\n"),
		PrintedCase("{ sub infix:<+++>($a, $b) { 1 }; say 1 +++ 2 }; say 'ok'", "1\nok\n"),
		PrintedCase("sub infix:<+++>($a, $b) { $a + $b }; sub f { 1 +++ 2 }; say f()", "3\n"),
	]

	@Test("a declared operator is used like a standard one", arguments: UserOperatorProgramTests.declaredCases)
	func declared(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let traitCases: [PrintedCase] = [
		PrintedCase("sub infix:<⊕>($a, $b) is tighter(&infix:<+>) { $a * 10 + $b }; say 1 + 2 ⊕ 3; say 1 ⊕ 2 + 3", "24\n15\n"),
		PrintedCase("sub infix:<⨂>($a, $b) is looser(&infix:<+>) { \"[$a $b]\" }; say 1 ⨂ 2 + 3; say 1 + 2 ⨂ 3", "[1 5]\n[3 3]\n"),
		PrintedCase("sub infix:<^^^>($a, $b) { \"($a $b)\" }; say 1 ^^^ 2 ^^^ 3", "((1 2) 3)\n"),
		PrintedCase("sub infix:<^^^>($a, $b) is assoc<right> { \"($a $b)\" }; say 1 ^^^ 2 ^^^ 3", "(1 (2 3))\n"),
		PrintedCase("sub infix:<^^^>($a, $b) is assoc('right') { \"($a $b)\" }; say 1 ^^^ 2 ^^^ 3", "(1 (2 3))\n"),
		PrintedCase("sub infix:<^^^>($a, $b) is assoc<left> { \"($a $b)\" }; say 1 ^^^ 2 ^^^ 3", "((1 2) 3)\n"),
	]

	@Test("traits give a new operator its precedence and associativity", arguments: UserOperatorProgramTests.traitCases)
	func traits(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// A pair after the operands is an argument by name of the operator or
	// the call.
	static let pairCases: [PrintedCase] = [
		PrintedCase("sub prefix:<blub>($s, :$times = 1) { $s x $times }; say blub \"bar\" :times(2); say blub \"bar\"", "barbar\nbar\n"),
		PrintedCase("sub f($s, :$x, :$y) { \"$s $x $y\" }; say f(\"b\"):x(1):y(2)", "b 1 2\n"),
		PrintedCase("sub f(|c) { c.raku }; say f(:x):y; say f(\"b\"):x(\"a\")", "\\(:x, :y)\n\\(\"b\", :x(\"a\"))\n"),
		PrintedCase("sub infix:<+++>($a, $b, :$n = 0) { $a + $b + $n }; say 1 +++ 2 :n(10)", "13\n"),
	]

	@Test("a pair after the operands is an argument by name", arguments: UserOperatorProgramTests.pairCases)
	func pairs(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// A candidate for a standard operator is used for its own types only.
	static let multiCases: [PrintedCase] = [
		PrintedCase("class Foo {}; multi sub infix:<+>(Foo $a, Foo $b) { 'foo' }; say Foo.new + Foo.new; say 1 + 2", "foo\n3\n"),
		PrintedCase("class Foo {}; multi sub infix:<->(Foo $a, Foo $b) { 'foo' }; say Foo.new - Foo.new; say 5 - 2", "foo\n3\n"),
		PrintedCase("class Foo {}; multi sub prefix:<->(Foo $a) { 'neg' }; say -Foo.new; say -5", "neg\n-5\n"),
	]

	@Test("a candidate for a standard operator leaves the standard one alone", arguments: UserOperatorProgramTests.multiCases)
	func multis(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let lineCases: [PrintedCase] = [
		PrintedCase("say $?LINE;\\nsay $?LINE;\\n\\nsay $?LINE", "1\n2\n4\n"),
		PrintedCase("my $x = 1;\\nmy $y = \"at $?LINE\";\\nsay $y", "at 2\n"),
		PrintedCase("sub f { $?LINE }\\n\\nsay f()", "1\n"),
		PrintedCase("my $l = $?LINE; say $l", "1\n"),
		PrintedCase("my $x = \"line $?LINE\"; say $x", "line 1\n"),
		PrintedCase("say $?LINE + 1", "2\n"),
		PrintedCase("say \"line {$?LINE}\"", "line 1\n"),
		PrintedCase("say qq{$?LINE}", "1\n"),
		PrintedCase("say $?FILE.chars > 0", "True\n"),
	]

	@Test("$?LINE is the line it is written on", arguments: UserOperatorProgramTests.lineCases)
	func lines(_ testCase: PrintedCase) throws {
		// The snippet lists write a line end as \n; here it is a real one.
		let source = testCase.source.replacingOccurrences(of: "\\n", with: "\n")
		try expectStageOutput(PrintedCase(source, testCase.printed))
	}

	// `=~` is not a match in this language.
	static let obsoleteCases: [PrintedCase] = [
		PrintedCase("try { EVAL '1 =~ 2' }; say $!.^name; say $!.message.lines[0]", "X::Obsolete\nUnsupported use of =~ to do pattern matching. In Raku please use: ~~.\n"),
		PrintedCase("try { EVAL '1 !~ 2' }; say $!.^name", "X::Obsolete\n"),
		PrintedCase("try { EVAL 'my $s = \"a\"; $s =~ /a/' }; say $!.^name", "X::Obsolete\n"),
		PrintedCase("say 1 =~= 1; say 1 !~~ 2", "True\nTrue\n"),
	]

	@Test("=~ and !~ are refused", arguments: UserOperatorProgramTests.obsoleteCases)
	func obsolete(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
