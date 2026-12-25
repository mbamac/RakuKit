// Operators a program declares, run as whole programs: every way of writing
// the name, `postcircumfix`, terms and constants that name an operator,
// precedence and associativity, the errors of names and traits, what `EVAL`
// and a module see, and candidates for a built-in operator.
//
// Expected values come from running the language, not from the code under
// test.

import Foundation
import RakuKit
import Testing

@Suite("Programs: names of declared operators")
struct OperatorNameProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("sub infix:['+++']($a, $b) { $a ~ $b }; say 1 +++ 2", "12\n"),
		PrintedCase(#"sub prefix:["\x[2213]"]($x) { "mp $x" }; say ∓5"#, "mp 5\n"),
		PrintedCase(#"sub infix:<\o/>($a, $b) { 42 }; say 21 \o/ 2"#, "42\n"),
		PrintedCase("sub infix:«<o>»($a, $b) { \"$a$b\" }; say 1 <o> 2; say &infix:['<o>'].name", "12\ninfix:«<o>»\n"),
		PrintedCase("sub circumfix:['@', '@']($a) { \"c$a\" }; say @ 5 @", "c5\n"),
		PrintedCase("constant $s = 'mm'; sub infix:[$s]($a, $b) { \"$a-$b\" }; say 1 mm 2", "1-2\n"),
		PrintedCase("BEGIN my $s = 'nn'; sub infix:[$s]($a, $b) { \"$a+$b\" }; say 1 nn 2", "1+2\n"),
		PrintedCase("sub infix:<×>($a, $b) { $a + $b }; say 5×3; say 5 * 3", "8\n15\n"),
		PrintedCase("sub infix:<@>($a, $b) { 42 }; say 5@5", "42\n"),
		PrintedCase("sub infix:«_<_»($a, $b) { 42 }; say 3 _<_ 5", "42\n"),
		PrintedCase("sub infix:<*+>($a, $b) { $a * $b + $b }; say 2 *+ 5", "15\n"),
		PrintedCase("sub infix:<~eq>($a, $b) { $a.uc eq $b.uc ?? 'A' !! 'B' }; say 'a' ~eq 'A'", "A\n"),
		PrintedCase("sub infix:<;>($a, $b) { die 'not called' }; my @a = 1, 2; say @a; say 'ok'", "[1 2]\nok\n"),
		PrintedCase("sub term:sym<self>() { 12 }; say term:sym<self>()", "12\n"),
		PrintedCase("sub infix:sym<op>($a, $b) { 12 }; say infix:sym<op>(1, 2)", "12\n"),
	]

	@Test("a name in any form declares the operator", arguments: OperatorNameProgramTests.cases)
	func names(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// Another spelling of a standard operator is an operator of its own.
	static let spellingCases: [PrintedCase] = [
		PrintedCase("sub infix:<*>($a, $b) { 42 }; say 2 * 3; say 2 × 3", "42\n6\n"),
		PrintedCase("sub infix:<×>($a, $b) { 42 }; say 2 × 3; say 2 * 3", "42\n6\n"),
		PrintedCase("sub infix:<(|)>($a, $b) { 42 }; say 1 (|) 2; say (1 ∪ 2).^name", "42\nSet\n"),
		PrintedCase("sub infix:<∪>($a, $b) { 42 }; say 1 ∪ 2; say (1 (|) 2).^name", "42\nSet\n"),
		PrintedCase("sub foo { 1 }; say &::('foo')()", "1\n"),
		PrintedCase("my &infix:<times>; BEGIN { &::(\"infix:<times>\") = { $^a * $^b } }; say 2 times 3", "6\n"),
	]

	@Test("one spelling does not replace another, and a routine is found by its name", arguments: OperatorNameProgramTests.spellingCases)
	func spellings(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let constantNameCases: [PrintedCase] = [
		PrintedCase("constant $x = \"µ @\"; sub circumfix:<<$x>>($a) { 42 }; say µ 1 @", "42\n"),
		PrintedCase("constant $x = \"µ @\"; sub circumfix:«$x»($a) { 42 }; say µ 1 @", "42\n"),
		PrintedCase("constant sym = \"⌈ ⌉\"; sub circumfix:<< {sym} >>($a) { \"c$a\" }; say ⌈ 1 ⌉", "c1\n"),
		PrintedCase(
			"try EVAL 'constant $x = \"@ µ .\"; sub circumfix:<<$x>>($a) { }'; say $!.^name",
			"X::Syntax::AddCategorical::TooManyParts\n"),
	]

	@Test("a constant gives the parts of a name, without a warning", arguments: OperatorNameProgramTests.constantNameCases)
	func constantNames(_ testCase: PrintedCase) throws {
		let host = try CollectedInterpreter()
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)")
		#expect(host.errors.text == "", "\(testCase.source.debugDescription)")
	}

	@Test("a constant whose value is computed gives the parts of a name, and writes nothing to standard error")
	func computedConstantName() throws {
		let source = "constant $x = \"a\" ~ \" b\"; sub circumfix:<<$x>>($v) { \"c$v\" }; say a 1 b"
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(host.errors.text == "")
		if let error = result.error {
			#expect(error.typeName == "X::Syntax::Extension::TooComplex")
		}
		withKnownIssue("a symbol from a constant whose value is not a literal is refused as too complex") {
			#expect(result.error == nil)
			#expect(result.printed == "c1\n")
		}
	}

	static let prefixCallCases: [PrintedCase] = [
		PrintedCase("constant $s = \"-\"; say 5.:[$s]", "-5\n"),
		PrintedCase("say 5.:[\"-\"]", "-5\n"),
		PrintedCase("say 5.:['+' ~ '^']", "-6\n"),
	]

	@Test("a prefix operator named after a dot may be a constant or an expression", arguments: OperatorNameProgramTests.prefixCallCases)
	func prefixCalls(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// The fields are read from the exception object.
	static let nameErrorCases: [PrintedCase] = [
		PrintedCase(
			"try EVAL 'sub infix:<a b>($x, $y) { }'; say $!.^name; say $!.category, ' ', $!.needs",
			"X::Syntax::AddCategorical::TooManyParts\ninfix 1\n"),
		PrintedCase(
			"try EVAL 'sub circumfix:<a b c>($x) { }'; say $!.^name; say $!.category, ' ', $!.needs",
			"X::Syntax::AddCategorical::TooManyParts\ncircumfix 2\n"),
		PrintedCase(
			"try EVAL 'sub circumfix:<a>($x) { }'; say $!.^name; say $!.category, ' ', $!.needs",
			"X::Syntax::AddCategorical::TooFewParts\ncircumfix 2\n"),
		PrintedCase(
			"try EVAL 'sub infix:[\"\"]($x, $y) { }'; say $!.^name; say $!.message",
			"X::Syntax::Extension::Null\nNull operator is not allowed\n"),
		PrintedCase(
			"try EVAL 'sub infix:[/./]($x, $y) { }'; say $!.^name; say $!.name",
			"X::Syntax::Extension::TooComplex\n/./\n"),
		PrintedCase(
			"try EVAL 'sub meow:<bar>($x) { }'; say $!.^name; say $!.message",
			"X::Syntax::Extension::Category\nCannot add tokens of category 'meow'\n"),
		PrintedCase(
			"try EVAL 'sub infix:<~~>($x, $y) { }'; say $!.^name; say $!.message.lines.join('|')",
			"X::Syntax::Extension::SpecialForm\nCannot override infix operator '~~', as it is a special form handled directly by the compiler|(consider implementing an ACCEPTS method)\n"),
		PrintedCase(
			"try EVAL 'sub infix:<=>($x, $y) { }'; say $!.^name; say $!.opname",
			"X::Syntax::Extension::SpecialForm\n=\n"),
		PrintedCase("try EVAL 'sub a:sym<b> { }'; say $!.^name", "X::Syntax::Reserved\n"),
	]

	@Test("a name that cannot be declared is refused with its fields", arguments: OperatorNameProgramTests.nameErrorCases)
	func nameErrors(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let unknownCases: [PrintedCase] = [
		PrintedCase("try EVAL '1 ⊞ 2; sub infix:<⊞>($a, $b) { 1 }'; say $!.defined", "True\n"),
		PrintedCase("{ sub infix:<⊞>($a, $b) { 1 } }; try EVAL '1 ⊞ 2'; say $!.^name", "X::Syntax::Confused\n"),
	]

	@Test("an operator is known from its name to the end of its block", arguments: OperatorNameProgramTests.unknownCases)
	func scope(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: postcircumfix, terms and constants naming operators")
struct OperatorFormDeclarationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"sub postcircumfix:<⌊ ⌋>($a, $b) { \"$a|$b.raku()\" }; my $x = 9; say $x⌊1, 2⌋; say $x⌊⌋",
			"9|$(1, 2)\n9|$( )\n"),
		PrintedCase("sub postcircumfix:<⌊ ⌋>($a, $b) { $a + $b }; say 1⌊1⌋", "2\n"),
		PrintedCase("my $n = 0; sub term:<•> { $n++ }; say •; say •", "0\n1\n"),
		PrintedCase("constant \\term:<ℵ₀> = Inf; say ℵ₀", "Inf\n"),
		PrintedCase("constant term:<xx1> = 42; say xx1 + 1", "43\n"),
		PrintedCase("my \\term:<zz> = 5; say zz", "5\n"),
		PrintedCase("constant &infix:<op> = &infix:<**>; say 2 op 3 op 2", "512\n"),
		PrintedCase("constant &infix:<op> = -> $a, $b { \"($a c $b)\" }; say 1 op 2", "(1 c 2)\n"),
		PrintedCase("my &infix:<op> = -> $a, $b { \"($a op $b)\" }; say 1 op 2 op 3", "((1 op 2) op 3)\n"),
		PrintedCase("my &infix:<op> = { $^a ~ 'v' ~ $^b }; say 1 op 2", "1v2\n"),
		PrintedCase("my &prefix:<op> = { \"p$_\" }; say op 3; my &postfix:<pp> = { \"q$_\" }; say 3pp", "p3\nq3\n"),
		PrintedCase("my $f = sub infix:<op>($a, $b) { 'expr' }; say 1 op 2", "expr\n"),
		PrintedCase("package P { constant term:<tt> = 5 }; say P::term:<tt>", "5\n"),
		PrintedCase("class C { sub infix:<op>($a, $b) { 'op' }; method m { 1 op 2 } }; say C.m", "op\n"),
		PrintedCase("sub f(&infix:<op>) { infix:<op>(1, 2) }; say f(-> $a, $b { 'param' })", "param\n"),
		// A candidate added to a constant that names another operator
		PrintedCase(
			"multi sub infix:<☃>(Int $a, Int $b) { $a * $b }; constant &infix:<☄> := &infix:<☃>; multi sub infix:<☄>(Str $a, Int $b) { $a x $b }; say 6 ☄ 6; say 'A' ☄ 5; say 2 ☃ 4",
			"36\nAAAAA\n8\n"),
	]

	@Test("forms that name an operator and are not a plain sub", arguments: OperatorFormDeclarationProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: precedence and associativity of declared operators")
struct OperatorBindingProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("sub infix:<op>($a, $b) { \"($a op $b)\" }; say 1 op 2 * 3; say 1 op 2 ~ 3", "(1 op 6)\n(1 op 2)3\n"),
		PrintedCase("sub prefix:<op>($a) { \"(op $a)\" }; say op 2 ** 2; say op 2 ~ 3", "(op 4)\n(op 2)3\n"),
		PrintedCase("sub postfix:<§>($a) { $a * 10 }; say -2§; say 2**3§", "-20\n1073741824\n"),
		PrintedCase("sub infix:<op>($a, $b) is equiv(&infix:<**>) { \"($a op $b)\" }; say 1 op 2 op 3", "((1 op 2) op 3)\n"),
		PrintedCase("sub infix:<op>($a, $b) is equiv<*> { $a * 10 + $b }; say 2 + 3 op 4", "36\n"),
		PrintedCase("sub infix:<op>($a, $b) is tighter<*> { $a * 10 + $b }; say 2 * 3 op 4", "68\n"),
		PrintedCase("sub infix:<op>($a, $b) is looser<+> { \"($a op $b)\" }; say 1 op 2 + 3", "(1 op 5)\n"),
		PrintedCase("sub infix:<op>($a, $b) is tighter('+') { $a * 10 + $b }; say 1 + 2 op 3", "24\n"),
		PrintedCase("sub prefix:<op>($a) is looser(&infix:<+>) { \"(op $a)\" }; say op 2 + 3", "(op 5)\n"),
		PrintedCase("sub prefix:<!>($x) is tighter(&infix:<**>) { 3 * $x }; say !1**2", "9\n"),
		PrintedCase("my sub infix:<**>($a, $b) { \"($a ** $b)\" }; say 2 ** 3 ** 4", "(2 ** (3 ** 4))\n"),
		PrintedCase("sub infix:<op>(*@a) is assoc<list> { @a.elems }; say 1 op 2 op 3", "3\n"),
		PrintedCase("sub infix:<op>($a, $b) is assoc<chain> { $a <= $b }; say 1 op 2 op 3; say 3 op 2 op 1", "True\nFalse\n"),
		PrintedCase("sub infix:<op>($a, $b) is assoc<right> { \"($a op $b)\" }; say [op] 1, 2, 3", "(1 op (2 op 3))\n"),
		PrintedCase("sub infix:<op>($a, $b) is equiv(&infix:<==>) { $a < $b }; say 1 !op 2", "False\n"),
		PrintedCase("sub postcircumfix:<⟦ ⟧>($a, $b) { $a + $b }; my $x = 5; say -$x⟦1⟧", "-6\n"),
	]

	@Test("traits and categories decide how an operator binds", arguments: OperatorBindingProgramTests.cases)
	func binding(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase("sub infix:<op>($a, $b) is assoc<non> { 1 }; 1 op 2 op 3", "X::Syntax::NonAssociative", nil),
		RaisedCase(
			"sub infix:<op>($a, $b) is tighter<nosuch> { 1 }", "X::NoSuchSymbol", "No such symbol '&infix:<nosuch>'"),
		RaisedCase("sub infix:<op>($a, $b) is assoc<bogus> { 1 }", "X::Comp::Trait::Invalid", nil),
		RaisedCase("sub infix:<op>($a, $b) is tighter(42) { 1 }", "X::Comp::Trait::Invalid", nil),
		RaisedCase("sub infix:<op>($a, $b) is tighter(&uc) { 1 }", "X::AdHoc", nil),
		RaisedCase("sub f is tighter<+> { }", "X::AdHoc", "Operator given to 'is tighter' does not appear to be an operator"),
		RaisedCase("sub infix:<op>($a, $b) { $a }; 1 !op 2", "X::Syntax::CannotMeta", nil),
	]

	@Test("traits that cannot be applied, and negation of an operator that is not a comparison", arguments: OperatorBindingProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: operators seen by EVAL, imported and exported")
struct OperatorExportProgramTests {
	static let evalCases: [PrintedCase] = [
		PrintedCase("sub infix:<op>($a, $b) is assoc<right> { \"($a op $b)\" }; say EVAL '1 op 2 op 3'", "(1 op (2 op 3))\n"),
		PrintedCase("sub infix:<op>($a, $b) is tighter(&infix:<+>) { $a * 10 + $b }; say EVAL '1 + 2 op 3'", "24\n"),
		PrintedCase("sub circumfix:<⟦ ⟧>(*@a) { \"c@a[]\" }; say EVAL '⟦ 1, 2 ⟧'", "c1 2\n"),
		PrintedCase("sub term:<tt> { 'tt' }; say EVAL 'tt'", "tt\n"),
		PrintedCase("sub postfix:<§>($a) { \"($a §)\" }; say EVAL 'EVAL q[5§]'", "(5 §)\n"),
		PrintedCase("sub infix:<op>($a, $b) { 'op' }; say \"x{ 1 op 2 }y\"", "xopy\n"),
		PrintedCase(
			"say EVAL 'sub infix:<zz>($a, $b) { \"in\" }; 1 zz 2'; try EVAL '1 zz 2'; say $!.^name",
			"in\nX::Syntax::Confused\n"),
	]

	@Test("EVAL sees the operators around it and keeps its own", arguments: OperatorExportProgramTests.evalCases)
	func eval(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let importCases: [PrintedCase] = [
		PrintedCase(
			"module m { sub infix:<o>($a, $b) is export is tighter(&infix:<+>) { $a * 10 + $b } }; import m; say 1 + 2 o 3",
			"24\n"),
		PrintedCase(
			"class C { method prefix:<~>($x:) is export { 'hi' } }; import C; say ~C.new", "hi\n"),
	]

	@Test("import brings an operator with its binding", arguments: OperatorExportProgramTests.importCases)
	func imports(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	private static let module = """
		unit module OpMod;
		sub infix:<o>($a, $b) is tighter(&infix:<+>) is export { $a * 10 + $b }
		sub infix:<o1>($a, $b) is export(:ops) { "($a o1 $b)" }
		multi infix:<+>(Str $a, Str $b) is export { "$a$b" }
		sub term:<mterm> is export { 'term' }
		sub postfix:<mpost>($a) is export { "($a mpost)" }
		sub circumfix:<mc cm>($a) is export { "c$a" }
		sub infix:<hidden>($a, $b) { 1 }

		"""

	static let moduleCases: [PrintedCase] = [
		PrintedCase("use OpMod; say 1 + 2 o 3; say 'a' + 'b'; say 1 + 2", "24\nab\n3\n"),
		PrintedCase("use OpMod; say mterm; say 5mpost; say mc 1 cm", "term\n(5 mpost)\nc1\n"),
		PrintedCase("use OpMod :ops; say 1 o1 2", "(1 o1 2)\n"),
		PrintedCase("use OpMod; try EVAL '1 hidden 2'; say $!.defined", "True\n"),
		PrintedCase("{ use OpMod; say 1 o 2 }; try EVAL '1 o 2'; say $!.defined", "12\nTrue\n"),
	]

	@Test("use imports operators of a module file", arguments: OperatorExportProgramTests.moduleCases)
	func modules(_ testCase: PrintedCase) throws {
		let directory = try ModuleDirectory()
		try directory.write("OpMod.rakumod", Self.module)
		var configuration = Interpreter.Configuration()
		configuration.modulePaths = [directory.path]
		let host = try CollectedInterpreter(configuration: configuration)
		let ran = host.run(testCase.source)
		#expect(ran.error == nil, "\(testCase.source): \(String(describing: ran.error))")
		#expect(ran.printed == testCase.printed, "\(testCase.source)")
	}
}

// The library evaluates a unit at a time: what one unit declares stays for
// the next one of the same interpreter.
@Suite("Programs: operators kept from one evaluate to the next")
struct OperatorAcrossUnitsProgramTests {
	static let cases: [(declaration: String, use: String, printed: String)] = [
		(
			"sub infix:<o>($a, $b) is tighter(&infix:<+>) { $a * 10 + $b }", "say 1 + 2 o 3", "24\n"
		),
		("sub postfix:<§>($a) { \"($a §)\" }", "say 5§", "(5 §)\n"),
		("sub circumfix:<⟦ ⟧>(*@a) { \"c@a[]\" }", "say ⟦ 1, 2 ⟧", "c1 2\n"),
		("sub term:<tt> { 'tt' }", "say tt", "tt\n"),
		("constant &infix:<plus> = &infix:<+>;", "say 1 plus 2", "3\n"),
	]

	@Test("an operator declared by one evaluate works in the next", arguments: OperatorAcrossUnitsProgramTests.cases.map(\.declaration))
	func kept(declaration: String) throws {
		let testCase = try #require(OperatorAcrossUnitsProgramTests.cases.first { $0.declaration == declaration })
		let host = try CollectedInterpreter()
		try host.evaluate(testCase.declaration)
		try host.evaluate(testCase.use)
		#expect(host.output.text == testCase.printed)
	}

	@Test("a candidate for a built-in operator declared by one evaluate works in the next")
	func candidateForBuiltIn() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("multi infix:<+>(Str $a, Str $b) { \"p$a$b\" }")
		try host.evaluate("say \"a\" + \"b\"; say 1 + 2")
		#expect(host.output.text == "pab\n3\n")
	}

	@Test("a candidate for a built-in operator on a class of the program works in the next evaluate")
	func candidateForClass() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("class A { }; multi infix:<+>(A $, A $) { \"a\" }")
		try host.evaluate("say A.new + A.new")
		#expect(host.output.text == "a\n")
	}

	@Test("declaring an operator again replaces it for the units that follow")
	func replaced() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("sub infix:<o>($a, $b) { \"first $a$b\" }")
		try host.evaluate("say 1 o 2")
		try host.evaluate("sub infix:<o>($a, $b) { \"second $a$b\" }")
		try host.evaluate("say 1 o 2")
		#expect(host.output.text == "first 12\nsecond 12\n")
	}
}

@Suite("Programs: exported types")
struct ExportedTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("module M { subset S is export of Int }; import M; my S $x = 3; say $x", "3\n"),
		PrintedCase("module M { subset S is export where / 'ok' / }; import M; sub f(S $s) { say $s }; f('ok')", "ok\n"),
		PrintedCase(
			"module M { class K is export {} }; import M; use MONKEY-SEE-NO-EVAL; say K.new.^name; say EVAL('K.new.^name')",
			"M::K\nM::K\n"),
		PrintedCase("enum E is export <F G>; say +F, ' ', G + 0, ' ', E.^name", "0 1 E\n"),
		PrintedCase("module M { enum E is export <F G> }; import M; say +F, ' ', G + 0, ' ', E.defined", "0 1 False\n"),
	]

	@Test("an enum of a package goes by its own name alone, unlike a class")
	func enumNameInPackage() {
		withKnownIssue("the name of an enum declared in a package starts with that of the package") {
			try expectStageOutput(PrintedCase("module M { enum E <F G>; say E.^name }", "E\n"))
		}
	}

	@Test("a value of an exported enum has a key and a value")
	func enumValues() {
		withKnownIssue("a value of an enum of a program is a plain number: it prints as one and has no .value") {
			try expectStageOutput(PrintedCase(
				"module M { enum E is export <F G> }; import M; say F, ' ', G.value", "F 1\n"))
		}
	}

	@Test("import brings a subset, a class and an enum, and EVAL sees them", arguments: ExportedTypeProgramTests.cases)
	func imports(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let fileCases: [PrintedCase] = [
		PrintedCase("use Ty; say +F, ' ', G + 0", "0 1\n"),
		PrintedCase("use Ty; my S $x = 3; say $x", "3\n"),
		PrintedCase("use Ty; try EVAL 'my Hidden $x = 1'; say $!.defined", "True\n"),
	]

	@Test("use imports an exported enum and subset, not a subset without is export", arguments: ExportedTypeProgramTests.fileCases)
	func typesFromFile(_ testCase: PrintedCase) throws {
		let directory = try ModuleDirectory()
		try directory.write(
			"Ty.rakumod", "unit module Ty;\nenum E is export <F G>;\nsubset S of Int is export;\nsubset Hidden of Int;\n")
		var configuration = Interpreter.Configuration()
		configuration.modulePaths = [directory.path]
		let host = try CollectedInterpreter(configuration: configuration)
		let ran = host.run("use MONKEY-SEE-NO-EVAL; " + testCase.source)
		#expect(ran.error == nil, "\(testCase.source): \(String(describing: ran.error))")
		#expect(ran.printed == testCase.printed, "\(testCase.source)")
	}

	@Test("EVAL sees a class that was imported by use from a module file")
	func fromFile() throws {
		let directory = try ModuleDirectory()
		try directory.write("Ex.rakumod", "unit module Ex;\nclass NotA is export { has $.n }\n")
		var configuration = Interpreter.Configuration()
		configuration.modulePaths = [directory.path]
		let host = try CollectedInterpreter(configuration: configuration)
		let ran = host.run("use Ex; use MONKEY-SEE-NO-EVAL; say NotA.new(n=>1).n; say EVAL(\"NotA.new(n=>2).n\")")
		#expect(ran.error == nil, "\(String(describing: ran.error))")
		#expect(ran.printed == "1\n2\n")
	}
}

@Suite("Programs: candidates of a program for a built-in operator")
struct OperatorOverrideProgramTests {
	static let cases: [PrintedCase] = [
		// A candidate counts for the whole scope, also for code written before it.
		PrintedCase(
			"class A { }; sub user { A.new + A.new }; multi infix:<+>(A $a, A $b) { 'mine' }; say user()", "mine\n"),
		PrintedCase(
			"sub user { 5 + 5 }; multi infix:<+>(Int $ where 5, Int $ where 5) { 'w' }; say user(); say 5 + 5; say 1 + 2",
			"w\nw\n3\n"),
		PrintedCase("multi infix:<+>(Str $a, Str $b) { \"s$a$b\" }; say '1' + '2'; say 1 + 2", "s12\n3\n"),
		PrintedCase("multi infix:<+>(Int, Int) { 'user' }; say 1 + 2", "user\n"),
		PrintedCase("sub infix:<+>($a, $b) { 'only' }; say 1 + 2; say 'a' + 'b'", "only\nonly\n"),
		PrintedCase(
			"proto infix:<+>($, $) {*}; multi infix:<+>(Str $a, Str $b) { 'p' }; say 'a' + 'b'; try EVAL '1 + 2'; say $!.^name",
			"p\nX::Multi::NoMatch\n"),
		PrintedCase(
			"{ multi infix:<+>(Int $ where 1, Int $ where 1) { 'in' }; say 1 + 1 }; say 1 + 1", "in\n2\n"),
		PrintedCase(
			"multi infix:<+>(Str $a, Str $b) { \"$a|$b\" }; my $a = '1'; $a += '2'; say $a; say [+] '1', '2'; say '1' R+ '2'",
			"1|2\n1|2\n2|1\n"),
		PrintedCase("class A { }; multi infix:<+>(A $, A $) { 'a' }; say (A.new, A.new) Z+ (A.new, A.new)", "(a a)\n"),
	]

	@Test("a multi adds to the built-in set, a sub replaces it", arguments: OperatorOverrideProgramTests.cases)
	func override(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let assignmentCases: [PrintedCase] = [
		PrintedCase(
			"multi infix:<+=>(Str $a is rw, Str $b) { $a = \"$a&$b\" }; my $s = 'a'; $s += 'b'; say $s", "a&b\n"),
		PrintedCase("sub infix:<+=>($a is rw, $b) { $a = 5 }; my $x = 1; $x += 1; say $x", "5\n"),
	]

	@Test("an operator infix:<+=> takes over the assignment form", arguments: OperatorOverrideProgramTests.assignmentCases)
	func assignment(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let metaCases: [PrintedCase] = [
		PrintedCase("sub infix:<⊕>($a, $b) { \"($a$b)\" }; say [⊕] 1, 2, 3; say [\\⊕] 1, 2, 3", "((12)3)\n(1 (12) ((12)3))\n"),
		PrintedCase("sub infix:<⊕>($a, $b) { \"($a$b)\" }; say (1, 2) »⊕» 3; say 1 R⊕ 2", "((13) (23))\n(21)\n"),
		PrintedCase("sub infix:<⊕>($a, $b) { \"($a$b)\" }; say (1, 2) Z⊕ (3, 4); say (1, 2) X⊕ (3, 4)", "((13) (24))\n((13) (14) (23) (24))\n"),
		PrintedCase("sub infix:<⊕>($a, $b) { \"($a$b)\" }; my $x = 1; $x ⊕= 2; say $x", "(12)\n"),
		PrintedCase("sub infix:<⊕>($a, $b) { $a + $b }; say 2 [&infix:<⊕>] 3 [&infix:<⊕>] 4", "9\n"),
	]

	@Test("metaoperators work on an operator of the program", arguments: OperatorOverrideProgramTests.metaCases)
	func metaoperators(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: operator forms the parser reads later")
struct OperatorLaterFormProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("sub prefix:<[+]>(*@a) { @a.sum * 2 }; say [+] 1, 2, 3", "12\n"),
		PrintedCase("my sub infix:<Z>($a, $b) { $a ** $b }; say (2 Z 1 Z 2)", "4\n"),
		PrintedCase("sub infix:<R>($a, $b) { 'r' }; say 1 R 2", "r\n"),
	]

	@Test("the reduction, Z and R of a program", arguments: OperatorLaterFormProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the role of the class that composes, and native parameters")
struct RoleTypeAndNativeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("role R { method n(::?ROLE $o) { 'ok' } }; class C does R { }; say C.new.n(C.new)", "ok\n"),
		PrintedCase("role R { method m(::?ROLE:U:) { 'u' } }; class C does R { }; say C.m", "u\n"),
	]

	@Test("::?ROLE in a signature", arguments: RoleTypeAndNativeProgramTests.cases)
	func roleType(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
