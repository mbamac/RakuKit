// `state`, `constant`, type smileys and `use variables`, `is default` with
// `Nil`, and declarations of lists, run as whole programs through the public
// API.
//
// Expected output comes from running the language (default front-end); the
// programs are in `t/agents/raku-oracle/e16/a04…a10` and
// `t/agents/test-writer/e16/spec-decl.txt`, which `gen.pl` there runs. Where
// the output of the language depends on what the library of this
// implementation does not print the same way (the text of a typed `Array`,
// the `.raku` of an itemized list), the program asks for a count or a joined
// text instead; the other differences are named where they are.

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

/// A program that does not compile or does not run, the class of the
/// exception and a piece of its message.
struct ErrorCase: Sendable, CustomTestStringConvertible {
	let source: String
	let typeName: String
	let fragment: String

	init(_ source: String, _ typeName: String, _ fragment: String) {
		self.source = source
		self.typeName = typeName
		self.fragment = fragment
	}

	var testDescription: String { source.debugDescription }
}

private func expectError(_ errorCase: ErrorCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(errorCase.source)
	#expect(
		result.error?.typeName == errorCase.typeName, "\(errorCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(
		result.error?.message.contains(errorCase.fragment) == true,
		"\(errorCase.source.debugDescription): \(String(describing: result.error?.message))", sourceLocation: sourceLocation)
}

// MARK: state

@Suite("Programs: state")
struct StateProgramTests {
	static let cases: [PrintedCase] = [
		// The right side runs once, the first time the declaration is reached in a clone of the code.
		PrintedCase("sub f { state $x = 0; $x++ }; f() for ^3; say f()", "3\n"),
		PrintedCase("sub f { state $x; $x++; $x }; say f(), f()", "12\n"),
		PrintedCase("sub f { state @a; @a.push(1); @a.raku }; f(); say f()", "[1, 1]\n"),
		PrintedCase("sub f { state %h; %h{++$}++; %h.elems }; f(); say f()", "2\n"),
		PrintedCase(
			"sub f { state @a = 1, 2; @a.push(3); @a.raku }; say f(); say f()",
			"[1, 2, 3]\n[1, 2, 3, 3]\n"),
		PrintedCase("sub f { state ($a, $b) = 5, 42; $a++; $b--; \"$a $b\" }; f(); say f()", "7 40\n"),
		// With parentheses around the declarator it is a plain assignment that runs every time.
		PrintedCase("sub f { (state $a, state $b) = 5, 42; $a++; $b--; \"$a $b\" }; f(); say f()", "6 41\n"),
		PrintedCase("sub f { (state $x) = 42; $x++ }; say f(); say f()", "42\n42\n"),
		PrintedCase("sub f { (state @a) = 1, 2; @a.push(3); @a.raku }; say f(); say f()", "[1, 2, 3]\n[1, 2, 3]\n"),
		PrintedCase("sub f { state $x = state $y = 42; $x++; $y--; \"$x $y\" }; say f(); say f()", "43 41\n44 40\n"),
		// One variable for all the activations of a recursive routine.
		PrintedCase(
			"sub f($n) { state $calls = 0; $calls++; f($n - 1) if $n > 0; $calls }; say f(3); say f(0)",
			"4\n5\n"),
		PrintedCase("sub f($x) { return 'early' if $x; state $y = 5; $y++ }; f(1); say f(0); say f(0)", "5\n6\n"),
		// The body of a loop is not cloned between turns; a closure made in a loop is, every time.
		PrintedCase("my @r; for 1..3 { state $s = 10; @r.push($s++) }; say @r.raku", "[10, 11, 12]\n"),
		PrintedCase(
			"my @r; for 1..2 { my $c = { state $n = 0; ++$n }; @r.push($c(), $c()) }; say @r.raku",
			"[1, 2, 1, 2]\n"),
		PrintedCase("my @r; for 1..3 { my $x = sub { state $s++; $s }; @r.push($x()) }; say @r.raku", "[1, 1, 1]\n"),
		PrintedCase(
			"my $i = 0; sub mk { my $c = { state $x = $i++; $x }; $c }; my ($a, $b) = mk(), mk(); say $a(), $b(), $a(), $b()",
			"0101\n"),
		PrintedCase(
			"my $gen = { state $s = 42; -> { $s++ } }; my $a = $gen(); $a(); $a(); my $b = $gen(); say $b()",
			"44\n"),
		PrintedCase(
			"my $gen = { (state $s) = 42; -> { $s++ } }; my $a = $gen(); $a(); $a(); my $b = $gen()(); say $b",
			"42\n"),
		PrintedCase("sub mk { sub { state $n = 0; ++$n } }; my $a = mk(); my $b = mk(); say $a(), $a(), $b()", "121\n"),
		PrintedCase("my @c = (^3).map({ sub { state $n = 0; ++$n } }); say @c[0](), @c[0](), @c[1]()", "121\n"),
		PrintedCase("sub f { for 1..2 { state $s = 0; print $s++ } }; f(); f(); say ''", "0101\n"),
		PrintedCase("sub f { if 1 { state $s = 0; $s++ } }; f(); say f()", "0\n"),
		PrintedCase("sub f { state $n = 0; $n++ }; my @r; for 1..3 { @r.push(f()) }; say @r", "[0 1 2]\n"),
		// Each text compiled by EVAL has a state of its own.
		PrintedCase("sub f { EVAL 'state $x = 0; ++$x' }; say f(), f()", "11\n"),
		PrintedCase("use MONKEY-SEE-NO-EVAL; my $c = 'state $x = 0; ++$x'; say EVAL($c), EVAL($c)", "11\n"),
		// Anonymous state variables.
		PrintedCase("sub f { state $ = 5 }; say f()", "5\n"),
		PrintedCase("my $x = 1; sub foo() { state $ = $x++ }; say foo(), foo()", "11\n"),
		PrintedCase("sub f { $++ }; say f(), f(), f()", "012\n"),
		PrintedCase("sub f { (state $)++ }; say f(), f()", "01\n"),
		PrintedCase("sub f { ++$ + ++$ }; say f(), f()", "24\n"),
		PrintedCase(
			"my @arr; for ^2 { for ^2 { @arr.push(\"{ (state $a)++ }\") } }; say @arr.raku",
			"[\"0\", \"0\", \"0\", \"0\"]\n"),
		PrintedCase("my @arr = do loop { state $x = 0; last if ++$x > 2; $x }; say @arr.raku", "[1, 2]\n"),
		PrintedCase("my multi foo() { state $foo = 42; ++$foo }; say foo(), foo()", "4344\n"),
		PrintedCase("sub f { state $x //= 17; ++$x }; say f(), f()", "1819\n"),
		PrintedCase("state $x = 5; $x++; say $x", "6\n"),
		PrintedCase("say (state $q = 3).raku; say (state $q2).raku", "3\nAny\n"),
		PrintedCase("sub f { state Int $x = 1; $x++ }; f(); say f()", "2\n"),
		PrintedCase("sub f { state $x = 1; $x++; $x }; f(); say f()", "3\n"),
		// A method has one state for all its objects.
		PrintedCase(
			"class C { method m { state $n = 0; ++$n } }; my $o = C.new; my $p = C.new; say $o.m, $p.m, $o.m",
			"123\n"),
	]

	@Test("a state variable keeps its value in a clone of the code that declares it", arguments: StateProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let errorCases: [ErrorCase] = [
		ErrorCase("state sub f { }", "X::Declaration::Scope", "Cannot use 'state' with sub declaration"),
		ErrorCase("state constant x = 1", "X::Declaration::Scope", "Cannot use 'state' with constant declaration"),
		ErrorCase("state Int:D $x", "X::Syntax::Variable::MissingInitializer", "Variable definition of type Int:D"),
	]

	@Test("the declarator in front of something that is no variable, and a definite variable without a value", arguments: StateProgramTests.errorCases)
	func errors(_ errorCase: ErrorCase) throws {
		try expectError(errorCase)
	}
}

// MARK: constant

@Suite("Programs: constant")
struct ConstantProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("constant foo = 42; say foo; say foo.^name", "42\nInt\n"),
		PrintedCase(
			"constant foo = 42; try { foo = 3; CATCH { default { say .^name; say .message } } }",
			"X::Assignment::RO\nCannot modify an immutable Int (42)\n"),
		// What the language does with an assignment to a constant that has a sigil is die; the class differs.
		PrintedCase("constant $b = 42; say (try { $b = 3; 1 }) // 'died'; say $b", "died\n42\n"),
		PrintedCase("constant $b = 42; try { $b++ }; say $b", "42\n"),
		PrintedCase("constant $x = 64522; try { $x += 2 }; say $x", "64522\n"),
		PrintedCase("constant l = 1, 2, 3; say l.raku; say l.^name", "(1, 2, 3)\nList\n"),
		PrintedCase("constant $l = 1, 2, 3; say $l.raku; say $l.^name", "(1, 2, 3)\nList\n"),
		PrintedCase("constant @a = 1, 2, 3; say @a.raku; say @a.^name", "(1, 2, 3)\nList\n"),
		PrintedCase("constant @a = 42; say @a.raku", "(42,)\n"),
		PrintedCase("constant @a = [1, 2]; say @a.raku", "[1, 2]\n"),
		PrintedCase("constant @a = (1, 2).Seq; say @a.raku; say @a.^name", "(1, 2)\nList\n"),
		PrintedCase("constant @a = 0..*; say @a[5]; say @a.^name", "5\nRange\n"),
		PrintedCase("constant %h = a => 1, b => 2; say %h.^name; say %h<b>", "Map\n2\n"),
		PrintedCase("constant %h = 1, 2, 3, 4; say %h.elems; say %h<3>", "2\n4\n"),
		PrintedCase("constant %h = { a => 1 }; say %h.^name", "Hash\n"),
		PrintedCase("constant %h = :42foo; say %h.raku; say %h.^name", ":foo(42)\nPair\n"),
		PrintedCase("constant &f = { 42 }; say f(); say &f.^name", "42\nBlock\n"),
		PrintedCase("my Int constant x = 42; say x", "42\n"),
		PrintedCase("{ constant c1 = 5 }; say c1", "5\n"),
		// The initializer runs once, when the scope of the constant is entered, and its side effects stay.
		PrintedCase("my $c = 0; constant t2 = ++$c; say t2; say $c", "1\n0\n"),
		PrintedCase("sub f { constant x = ++$; x }; say f(); say f()", "1\n1\n"),
		PrintedCase("constant True = 42; say True", "42\n"),
		PrintedCase("sub foo0 { \"OH NOES\" }; constant foo0 = 5; say foo0; say foo0()", "5\nOH NOES\n"),
		PrintedCase("constant λ = 42; say λ", "42\n"),
		PrintedCase(
			"class R { has $.val }; my R constant T .= new(:val(\"dot\")); say T.val; say T.WHAT",
			"dot\n(R)\n"),
		PrintedCase("say (constant @ = 'a', <b c>)[1].raku", "(\"b\", \"c\")\n"),
		PrintedCase("constant iis2 = 1, 2, 3; for iis2 { say $_; last }", "1\n"),
		PrintedCase("constant @a3 = (1, 2, 3); for @a3 { say $_; last }", "1\n"),
		PrintedCase("constant x = 5; say x.^name; say x.raku", "Int\n5\n"),
		// The constant is the binding, not what it holds.
		PrintedCase("constant x = [1,2]; x.push(3); say x", "[1 2 3]\n"),
		PrintedCase("constant @x = [1,2]; @x.push(3); say @x", "[1 2 3]\n"),
		PrintedCase("say (constant q = 7)", "7\n"),
		PrintedCase("constant x = 1; { constant x = 2; say x }; say x", "2\n1\n"),
		PrintedCase("constant $k = 5; say $k; say $k.^name", "5\nInt\n"),
		PrintedCase("constant @k = 1, 2, 3; say @k.elems; say @k[1]", "3\n2\n"),
		PrintedCase("constant %k = a => 1; say %k<a>", "1\n"),
		PrintedCase("constant &k = { 42 }; say k()", "42\n"),
		PrintedCase("constant @ = 1, 2; say 'ok'", "ok\n"),
		PrintedCase("constant $ = 5; say 'ok'", "ok\n"),
		PrintedCase("constant k := 1, 2; say k.raku", "(1, 2)\n"),
		PrintedCase("my Int constant x = 5; say x", "5\n"),
		PrintedCase("try { constant @a = 1, 2; @a = 3; CATCH { default { say .^name } } }; say 'done'", "X::Assignment::RO\ndone\n"),
	]

	@Test("a constant is a value that is computed once, with the coercion its sigil asks for", arguments: ConstantProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let errorCases: [ErrorCase] = [
		ErrorCase("constant (a, b) = (3, 4); say a", "X::Syntax::Missing", "Missing initializer on constant declaration"),
		ErrorCase("constant x", "X::Syntax::Missing", "Missing initializer on constant declaration"),
		ErrorCase(
			"my Int constant x = 'a'", "X::Comp::TypeCheck",
			"Type check failed in constant declaration of x; expected Int but got Str (\"a\")"),
		ErrorCase("my Int constant @x = 42", "X::ParametricConstant", "Parameterization of constants is forbidden"),
		ErrorCase("constant %h = 42", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected"),
		ErrorCase("constant Mouse = Rat; constant Mouse = Rat", "X::Redeclaration", "Redeclaration of symbol 'Mouse'"),
		ErrorCase("constant $b = 42; $b := 3", "X::Bind", "Cannot use bind operator with this left-hand side"),
		ErrorCase("constant $*x = 5", "X::Syntax::Variable::Twigil", "Cannot use a '*' twigil"),
	]

	@Test("a constant that cannot be made is an error while the program is read", arguments: ConstantProgramTests.errorCases)
	func errors(_ errorCase: ErrorCase) throws {
		try expectError(errorCase)
	}
}

// MARK: Smileys

@Suite("Programs: type smileys on variables")
struct SmileyProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my Int:D $x = 5; say $x; try { $x = Int; CATCH { default { say .^name; say .symbol; say .message } } }; say $x",
			"5\nX::TypeCheck::Assignment\n$x\nType check failed in assignment to $x; expected Int:D but got Int (Int) (perhaps Nil was assigned to a :D which had no default?)\n5\n"),
		PrintedCase("my Int:D $x = 5; try { $x = Nil; CATCH { default { say .^name } } }; say $x", "X::TypeCheck::Assignment\n5\n"),
		// The language checks a literal assigned to a `:U` variable while it reads the program; here it is a failure at run time.
		PrintedCase(
			"my Int:U $x; say $x.raku; try { $x = 42; CATCH { default { say .^name } } }; say $x.raku",
			"Int\nX::TypeCheck::Assignment\nInt\n"),
		PrintedCase("my Int:_ $x; say $x.raku; $x = 5; $x = Int; say $x.raku", "Int\nInt\n"),
		PrintedCase(
			"my Int:D @a; say @a.elems; @a.push(1); say @a.elems; try { @a.push(Int); CATCH { default { say .^name } } }; say @a.elems",
			"0\n1\nX::TypeCheck::Assignment\n1\n"),
		PrintedCase(
			"my Int:D @a = 1, 2; try { @a[0] = Int; CATCH { default { say .^name } } }; say @a.join(',')",
			"X::TypeCheck::Assignment\n1,2\n"),
		PrintedCase(
			"my Int:D @a; try { @a = Nil; CATCH { default { say .^name } } }; say @a.elems",
			"X::TypeCheck::Assignment\n0\n"),
		PrintedCase(
			"my Int:D %h; %h<a> = 1; try { %h<b> = Int; CATCH { default { say .^name } } }; say %h.keys.sort.join(',')",
			"X::TypeCheck::Assignment\na\n"),
		PrintedCase("my Int:D $x is default(0); say $x; $x = 5; $x = Nil; say $x", "0\n0\n"),
		PrintedCase("my Int:D @array is default(0); @array[0] = Nil; say @array[0]; say @array.elems", "0\n1\n"),
		PrintedCase("my Int:D ($x = 5); say $x.raku", "5\n"),
		PrintedCase("my Str:D $s = \"a\"; my Int:D $i = 1; say \"$s$i\"", "a1\n"),
		PrintedCase("my Mu:D $x = 1; say $x", "1\n"),
		PrintedCase("my Int:D $x is default(0) = Nil; say $x", "0\n"),
		PrintedCase(
			"sub f(Int:D $x) { $x }; try { f(Int); CATCH { default { say .^name; say .message } } }",
			"X::Parameter::InvalidConcreteness\nParameter '$x' of routine 'f' must be an object instance of type 'Int',\nnot a type object of type 'Int'. Did you forget a '.new'?\n"),
		PrintedCase("sub f(Int:U $x) { $x.raku }; say f(Int)", "Int\n"),
		PrintedCase(
			"use MONKEY-SEE-NO-EVAL; try EVAL 'my Int:D $x'; say $!.^name; say $!.type; say $!.what; say $!.message",
			"X::Syntax::Variable::MissingInitializer\nInt:D\nvariable\nVariable definition of type Int:D needs to be given an initializer\n"),
	]

	@Test(":D and :U on a variable are checked at every assignment", arguments: SmileyProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let errorCases: [ErrorCase] = [
		ErrorCase("my Int:D $x", "X::Syntax::Variable::MissingInitializer", "Variable definition of type Int:D needs to be given an initializer"),
		ErrorCase("our Int:D $x", "X::Syntax::Variable::MissingInitializer", "Variable definition of type Int:D needs to be given an initializer"),
		ErrorCase("my Int:foo $a", "X::InvalidTypeSmiley", "Invalid type smiley ':foo' used, only ':D', ':U' and ':_' are allowed"),
		ErrorCase("my F $x", "X::Comp::Group", "Type 'F' is not declared"),
		ErrorCase("my F ($a, $b)", "X::Comp::Group", "Type 'F' is not declared"),
	]

	@Test("a definite variable that has nothing to start with, and a type that is not there", arguments: SmileyProgramTests.errorCases)
	func errors(_ errorCase: ErrorCase) throws {
		try expectError(errorCase)
	}
}

// MARK: use variables

@Suite("Programs: the pragma use variables")
struct VariablesPragmaProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"{ use variables :D; my Int $a = 5; say $a; try { $a = Int; CATCH { default { say .^name } } }; say $a }",
			"5\nX::TypeCheck::Assignment\n5\n"),
		// A variable without a type is covered as well (the language itself fails to compile this one).
		PrintedCase(
			"{ use variables :D; my $a = 5; say $a; try { $a = Int; CATCH { default { say .^name } } }; say $a }",
			"5\nX::TypeCheck::Assignment\n5\n"),
		PrintedCase(
			"{ use variables :U; my Int $a; say $a.raku; try { $a = 42; CATCH { default { say .^name } } } }",
			"Int\nX::TypeCheck::Assignment\n"),
		PrintedCase("{ use variables :D; my Int:_ $a; $a = Int; say $a.raku }", "Int\n"),
		PrintedCase("{ use variables :D; my Int:U $a; say $a.raku }", "Int\n"),
		PrintedCase("{ use variables :_; my Int $a; say $a.raku }", "Int\n"),
		PrintedCase("{ use variables :D; my Int $a is default(3); say $a }", "3\n"),
		// The pragma is lexical.
		PrintedCase(
			"{ use variables :D; { my Int $a = 1; say $a }; { use variables :_; my Int $b; say $b.raku } }",
			"1\nInt\n"),
		PrintedCase("{ use variables :D; my Int $a = 1 } ; my Int $b; say $b.raku", "Int\n"),
	]

	@Test("the pragma gives the variables of its scope a smiley", arguments: VariablesPragmaProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let errorCases: [ErrorCase] = [
		ErrorCase(
			"{ use variables :D; my Int $a }", "X::Syntax::Variable::MissingInitializer",
			"Variable definition of type Int:D (implicit :D by pragma) needs to be given an initializer"),
		// The language fails here with a different error; the rule of the project is the one of a typed variable.
		ErrorCase(
			"{ use variables :D; my $a }", "X::Syntax::Variable::MissingInitializer",
			"Variable definition of type Any:D (implicit :D by pragma) needs to be given an initializer"),
		ErrorCase("use variables", "X::Pragma::MustOneOf", "'variables' pragma expects one parameter out of :D, :U or :_."),
		ErrorCase("no variables", "X::Pragma::CannotWhat", "'no variables' is not an option."),
		ErrorCase(
			"use variables \"bar\"", "X::Pragma::UnknownArg",
			"Unknown argument '\"bar\"' specified with the 'variables' pragma."),
		ErrorCase("use variables :U, :D", "X::Pragma::OnlyOne", "The 'variables' pragma only takes one argument."),
		ErrorCase(
			"use variables :foo", "X::InvalidTypeSmiley",
			"Invalid type smiley ':foo' used, only ':D', ':U' and ':_' are allowed"),
	]

	@Test("the pragma and the variables it covers can be refused", arguments: VariablesPragmaProgramTests.errorCases)
	func errors(_ errorCase: ErrorCase) throws {
		try expectError(errorCase)
	}
}

// MARK: is default

@Suite("Programs: is default and Nil")
struct DefaultValueProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my $x is default(5); say $x; $x = 1; say $x; $x = Nil; say $x",
			"5\n1\n5\n"),
		PrintedCase("my $x is default(5) = 3; say $x; $x = Nil; say $x", "3\n5\n"),
		PrintedCase("my $x; $x = 1; $x = Nil; say $x.raku", "Any\n"),
		PrintedCase("my Int $x = Nil; say $x.raku", "Int\n"),
		PrintedCase(
			"my Int $x = 3; $x = Nil; say $x.raku",
			"Int\n"),
		PrintedCase("my Str $s; say $s.raku; $s = 'a'; $s = Nil; say $s.raku", "Str\nStr\n"),
		PrintedCase("my Int $x is default(42); say $x; $x = Nil; say $x", "42\n42\n"),
		PrintedCase("my $x is default(Nil); say $x.raku; $x = 1; $x = Nil; say $x.raku", "Nil\nNil\n"),
		PrintedCase("my $x is default(Mu); say $x.raku", "Mu\n"),
		PrintedCase("my @a is default(7); say @a[3]; @a[0] = Nil; say @a.raku", "7\n[7]\n"),
		PrintedCase("my @a is default(7) = 1, Nil, 3; say @a.raku", "[1, 7, 3]\n"),
		PrintedCase(
			"my %h is default(7); say %h<x>; %h<a> = Nil; say %h.raku",
			"7\n{:a(7)}\n"),
		PrintedCase("my Int @a; say @a[0].raku; @a[0] = 5; @a[0] = Nil; say @a[0].raku", "Int\nInt\n"),
		PrintedCase("my Int @a is default(3); @a[1] = Nil; say @a.join(',')", "3,3\n"),
		PrintedCase("my @a is default(Nil) = Nil; say @a.raku; say @a.elems", "[Nil]\n1\n"),
		PrintedCase("my $x is default(5); $x++; say $x", "6\n"),
		PrintedCase("my $x is default(5); say $x.defined", "True\n"),
		PrintedCase("my $x is default(5); my $y := $x; $y = Nil; say $x", "5\n"),
		PrintedCase("sub f($p is copy) { $p = Nil; $p.raku }; say f(3)", "Any\n"),
		PrintedCase("sub f(Int $p is copy) { $p = Nil; $p.raku }; say f(3)", "Int\n"),
		PrintedCase("sub f($p is rw) { $p = Nil }; my $z is default(9) = 1; f($z); say $z", "9\n"),
		PrintedCase("my $x = 1; $x = Empty; say $x.raku", "Empty\n"),
		PrintedCase("my $x = Nil; say $x.raku; my $y = Nil, 1; say $y.raku", "Any\nAny\n"),
		PrintedCase("my ($a, $b) = Nil, 1; say $a.raku", "Any\n"),
		PrintedCase("my @a = Nil; say @a.raku; say @a.elems", "[Any]\n1\n"),
		PrintedCase("my @a = Nil, Nil; say @a.raku", "[Any, Any]\n"),
		PrintedCase("my %h = a => Nil; say %h.raku", "{:a(Any)}\n"),
		PrintedCase("my $x is default(42) = Nil; say $x", "42\n"),
		PrintedCase("my Int:D $x is default(0) = Nil; say $x", "0\n"),
		PrintedCase("my $x is default; say $x.raku", "Bool::True\n"),
	]

	@Test("assigning Nil gives a variable its default, and is default changes what that is", arguments: DefaultValueProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: our and writable arrows

@Suite("Programs: our variables and arrows that write to their arguments")
struct OurAndWritableArrowProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("package P { our $x = 5 }; say $P::x", "5\n"),
		PrintedCase("package Q { our ($a, $b) = 1, 2 }; say $Q::a + $Q::b", "3\n"),
		PrintedCase("our $y = 3; { say $y }", "3\n"),
		// A parameter is read-only unless the arrow says <-> or is rw.
		PrintedCase("my @a = 1, 2; for @a <-> $x { $x *= 2 }; say @a", "[2 4]\n"),
		PrintedCase("my $v = 1; (<-> $x { $x = 5 })($v); say $v", "5\n"),
		PrintedCase(
			"my $v = 1; try { (-> $x { $x = 5 })($v); CATCH { default { say .^name; say .message } } }; say $v",
			"X::AdHoc\nCannot assign to a readonly variable or a value\n1\n"),
	]

	@Test("our makes the variable of a package, and <-> lets an arrow write to what it was given", arguments: OurAndWritableArrowProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Lists of declarations

@Suite("Programs: declarations of lists")
struct DeclarationListProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my ($a, @b) = 1, 2, 3; say $a.raku; say @b.raku", "1\n[2, 3]\n"),
		PrintedCase("my ($a, $b) = 1, 2, 3; say $a, $b", "12\n"),
		PrintedCase("my ($a, $b, $c) = 1, 2; say $c.raku", "Any\n"),
		PrintedCase(
			"my ($a, %h) = 1, a => 2, b => 3; say $a; say %h.sort.map({ .key ~ .value }).join(',')",
			"1\na2,b3\n"),
		PrintedCase("my (@a, $b) = 1, 2, 3; say @a.raku; say $b.raku", "[1, 2, 3]\nAny\n"),
		// The left side decides between assigning an item and assigning a list.
		PrintedCase("my $x = 1, 2; say $x.raku", "1\n"),
		PrintedCase("my $x = (1, 2); say $x.elems", "2\n"),
		PrintedCase("my ($x) = 1, 2; say $x.raku", "1\n"),
		PrintedCase("my @x = 1, 2; say @x.raku", "[1, 2]\n"),
		PrintedCase("my $x; $x = 1, 2; say $x.raku", "1\n"),
		PrintedCase("my $x; ($x) = 1, 2; say $x.elems", "2\n"),
		PrintedCase("my $x; ($x,) = 1, 2; say $x.raku", "1\n"),
		PrintedCase("my @a; (@a) = 1, 2; say @a.raku", "[1, 2]\n"),
		PrintedCase("my ($x) = (1, 2); say $x.raku", "1\n"),
		PrintedCase("my (Int $a, Str $b) = 1, 'x'; say $a.raku, $b.raku", "1\"x\"\n"),
		PrintedCase(
			"my (Int $a) = 1; try { $a = 'x'; CATCH { default { say .^name } } }; say $a",
			"X::TypeCheck::Assignment\n1\n"),
		PrintedCase("(my $a, my $b) = 1, 2; say $a, $b", "12\n"),
		PrintedCase("(my $a, my @b) = 1, 2, 3; say $a, ' ', @b.raku", "1 [2, 3]\n"),
		PrintedCase("package P { our ($pa, $pb) = 1, 2; say $pa, $pb }; say $P::pa, $P::pb", "12\n12\n"),
		PrintedCase("my ($, $b) = 1, 2; say $b", "2\n"),
		PrintedCase("my ($a, $) = 1, 2; say $a", "1\n"),
		PrintedCase("my ($a, $b); ($a, $b) = ($b, $a) = 1, 2; say $a, $b", "12\n"),
		PrintedCase("my ($a, $b) = 1; say $a.raku, $b.raku", "1Any\n"),
		PrintedCase("my ($a, $b) = (); say $a.raku, $b.raku", "AnyAny\n"),
		PrintedCase("my ($a = 5, $b = 6); say $a, $b", "56\n"),
		PrintedCase("my ($a = 5, $b = 6) = 1; say $a, $b", "1(Any)\n"),
		PrintedCase("my ($a = 5, $b); say $a, $b.raku", "5Any\n"),
		PrintedCase("my ($a = 5, $b = 6) = 1, 2; say $a, $b", "12\n"),
		PrintedCase("my ($a, $b) is default(7); say $a, $b", "77\n"),
		PrintedCase("my ($a, $b) = 1..*; say $a, $b", "12\n"),
		PrintedCase("my @a = 3, 4; my ($x, $y) = @a; say $x, $y", "34\n"),
		PrintedCase("my ($x, $y) = [3, 4]; say $x.raku; say $y.raku", "3\n4\n"),
		PrintedCase("my $x = my $y = 5; say $x, $y", "55\n"),
		PrintedCase("my @a = my @b = 1, 2; say @a.raku", "[1, 2]\n"),
		PrintedCase("my ($a, $b) = my ($c, $d) = 1, 2; say $a, $b, $c, $d", "1212\n"),
		PrintedCase("my $x = (my @a = 1, 2); say $x.elems", "2\n"),
		PrintedCase("my %h = (my ($k, $v) = 'a', 1); say %h.raku", "{:a(1)}\n"),
		PrintedCase("my (Int:D $a, $b) = 1, 2; say $a", "1\n"),
		PrintedCase("my ($a, $b) = 1, 2; say ($a, $b).^name", "List\n"),
		PrintedCase("say (my ($a, $b) = 1, 2, 3).raku", "(1, 2)\n"),
		PrintedCase("say (my $a = 1, 2).raku", "(1, 2)\n"),
		PrintedCase("my ($a, @b, $c) = 1, 2, 3; say $c.raku", "Any\n"),
		PrintedCase(
			"my (@a, @b) = (1, 2), (3, 4); say @a.raku; say @b.raku",
			"[(1, 2), (3, 4)]\n[]\n"),
		PrintedCase("my $a = 1; my $b = 2; ($a, $b) = ($b, $a); say $a, $b", "21\n"),
		PrintedCase("my $x = [1, 2]; my ($p, $q) = $x; say $p.raku, $q.raku", "12\n"),
	]

	@Test("a list of declared variables takes the values of the right side in order", arguments: DeclarationListProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	// The forms of a list that are written like a signature (a nested list, names without a sigil) are
	// not supported yet. The language prints 123 for the first and 12 for the second.
	@Test("a list of declarations written like a signature is not yet implemented", arguments: [
		"my ($a, ($b, $c)) = 1, (2, 3); say $a, $b, $c",
		"my (\\a, \\b) = 1, 2; say a, b",
	])
	func signatureForms(_ source: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error?.typeName == "X::NYI", "\(source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == "", "\(source.debugDescription)")
	}
}
