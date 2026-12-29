// Subsets: the forms of a declaration, the forms of a condition, when and how
// often the condition is asked, its exceptions, the type object, and what is
// refused.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let positive = "subset P of Int where * > 0; "
/// A subset that counts the questions of its condition in `$n`.
private let counted = "my $n = 0; subset S of Int where { $n++; True }; "

@Suite("Programs: declaring a subset")
struct SubsetDeclarationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"subset S of Int; say 5 ~~ S, " ", "a" ~~ S"#, "True False\n"),
		PrintedCase(#"subset S where "a" | "b"; say "a" ~~ S, " ", "c" ~~ S"#, "True False\n"),
		PrintedCase(#"subset S; say 5 ~~ S, " ", Mu.new ~~ S"#, "True False\n"),
		PrintedCase(#"my Int subset S where * > 0; say 5 ~~ S, " ", -1 ~~ S, " ", "a" ~~ S"#, "True False False\n"),
		PrintedCase(#"my $t = subset :: of Int where * > 0; say 5 ~~ $t, " ", -1 ~~ $t"#, "True False\n"),
		PrintedCase(#"class F::B { }; subset F where 5; say 5 ~~ F, " ", F::B.^name"#, "True F::B\n"),
		PrintedCase(#"my subset P::F of Int; say 1 ~~ P::F"#, "True\n"),
		PrintedCase(#"module M { subset S of Int }; say M::S.^name, " ", 1 ~~ M::S"#, "M::S True\n"),
		PrintedCase(#"role R { my subset S of Int where * > 0; method m { 3 ~~ S } }; class C does R { }; say C.m"#, "True\n"),
	]

	@Test("every form of the declaration", arguments: SubsetDeclarationProgramTests.cases)
	func declared(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let conditionCases: [PrintedCase] = [
		PrintedCase(#"subset S of Int where 1..5; say 3 ~~ S, " ", 7 ~~ S"#, "True False\n"),
		PrintedCase(#"subset S of Str where /^a/; say "ab" ~~ S, " ", "ba" ~~ S"#, "True False\n"),
		PrintedCase(#"subset S where Str; say "a" ~~ S, " ", 1 ~~ S"#, "True False\n"),
		PrintedCase(#"subset S of Int where 1 | 3; say 3 ~~ S, " ", 2 ~~ S"#, "True False\n"),
		PrintedCase(#"enum E <a b>; subset S of E where b; say b ~~ S, " ", a ~~ S"#, "True False\n"),
		PrintedCase(#"subset S of Int where { $_ %% 2 }; say 4 ~~ S, " ", 3 ~~ S"#, "True False\n"),
		PrintedCase(#"subset S of Int where -> $v { $v > 2 }; say 3 ~~ S, " ", 1 ~~ S"#, "True False\n"),
		PrintedCase(#"subset S of Int where { $^x > 2 }; say 3 ~~ S, " ", 1 ~~ S"#, "True False\n"),
		PrintedCase(#"sub f($v) { $v eq "y" }; subset S of Str where &f; say "y" ~~ S, " ", "n" ~~ S"#, "True False\n"),
		PrintedCase(#"subset S of Int where .is-prime; say 7 ~~ S, " ", 8 ~~ S"#, "True False\n"),
		PrintedCase(#"subset S of Str where { .chars > 1 }; say "ab" ~~ S, " ", "a" ~~ S"#, "True False\n"),
		PrintedCase(#"my $max = 5; subset S of Int where * < $max; say 4 ~~ S; $max = 3; say 4 ~~ S"#, "True\nFalse\n"),
		// Two expressions with a star joined by && are two codes, and the second one is asked.
		PrintedCase(#"subset S of Int where * > 5 && * < 9; say 1 ~~ S, " ", 20 ~~ S"#, "True False\n"),
		PrintedCase(#"sub f($n) { subset S of Int where * == $n; $n ~~ S }; say f(1), f(2)"#, "TrueTrue\n"),
	]

	@Test("every form of the condition", arguments: SubsetDeclarationProgramTests.conditionCases)
	func conditions(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let orderCases: [PrintedCase] = [
		PrintedCase(#"subset S of Int where { say "asked"; True }; say "a" ~~ S"#, "False\n"),
		PrintedCase(#"subset A of Int where { say "A"; $_ > 0 }; subset B of A where { say "B"; True }; say 1 ~~ B; say -1 ~~ B"#, "A\nB\nTrue\nA\nFalse\n"),
	]

	@Test("the base type comes first, then the conditions from the deepest", arguments: SubsetDeclarationProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: how often a subset asks its condition")
struct SubsetAskingProgramTests {
	static let containerCases: [PrintedCase] = [
		PrintedCase(counted + #"my S $x; $x = Nil; say $n, " ", $x.raku"#, "0 S\n"),
		PrintedCase(counted + #"my S $x = 5; $x = 6; $x++; $x += 2; say $n"#, "4\n"),
		PrintedCase(counted + #"my S $x := 5; say $n"#, "1\n"),
		PrintedCase(counted + #"my S @a = 1, 2, 3; @a.push(4); @a[6] = 5; say $n, " ", @a[5].raku"#, "5 S\n"),
		PrintedCase(counted + #"my S %h = a => 1; %h<b> = 2; say $n"#, "2\n"),
		PrintedCase(counted + #"class C { has S $.v is rw }; my $c = C.new(v => 1); say $n; $c.v = 2; say $n; C.new; say $n"#, "1\n2\n2\n"),
		PrintedCase(counted + #"class C { has S $.v = 3 }; C.new; say $n"#, "1\n"),
	]

	@Test("once for each write", arguments: SubsetAskingProgramTests.containerCases)
	func containers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let callCases: [PrintedCase] = [
		PrintedCase(counted + #"sub f(S $x) { }; f(1); f(2); say $n"#, "2\n"),
		PrintedCase(counted + #"sub f(S $x = 4) { }; f(); say $n"#, "1\n"),
		PrintedCase(counted + #"for 1, 2, 3 -> S $x { }; say $n"#, "3\n"),
		// A copy is checked when it is bound, not when it is written later.
		PrintedCase(positive + #"sub f(P $x is copy) { $x = -1; $x }; say f(1)"#, "-1\n"),
		PrintedCase(positive + #"sub f(P $x is rw) { $x = -1 }; my $v = 1; f($v); say $v"#, "-1\n"),
		PrintedCase(#"subset S of Int where { say .raku; True }; sub f(S :$x) { say $x.raku }; f()"#, "Int\nInt\n"),
		PrintedCase(#"subset S of Int where { say .raku; True }; sub f(S $x?) { say $x.raku }; f()"#, "Int\nInt\n"),
		PrintedCase(counted + #"sub f(--> S) { 1 }; f(); say $n; sub g(--> S) { Nil }; g(); say $n"#, "1\n1\n"),
		PrintedCase(counted + #"my $r = 1 ~~ S; given 2 { when S { } }; say $n"#, "2\n"),
		PrintedCase(counted + #"say (1, 2, 3).grep(S).elems, " ", $n; $n = 0; say (1, 2).first(S), " ", $n"#, "3 3\n1 1\n"),
		PrintedCase(#"sub f(*@a where { say "asked " ~ .elems; True }) { }; f(1, 2, 3)"#, "asked 3\n"),
	]

	@Test("once for each binding, return and match", arguments: SubsetAskingProgramTests.callCases)
	func calls(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let whereCases: [PrintedCase] = [
		PrintedCase(#"my Int $x where * > 0 = 1; say $x.VAR.of.^name; $x = Nil; say $x.^name"#, "<anon>\n<anon>\n"),
		PrintedCase(#"my @a where * > 0 = 1, 2; try { @a.push(-1) }; say $!.^name; say @a"#, "X::TypeCheck::Assignment\n[1 2]\n"),
		PrintedCase(#"my Int %h where * > 0; try { %h<a> = -1 }; say $!.^name; %h<b> = 1; say %h.elems"#, "X::TypeCheck::Assignment\n1\n"),
		PrintedCase(#"class C { has @.x where * > 0 }; try { C.new(x => [-1]) }; say $!.^name"#, "X::TypeCheck::Assignment\n"),
	]

	@Test("a where on a declaration constrains the elements", arguments: SubsetAskingProgramTests.whereCases)
	func whereOfVariable(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a condition that throws")
struct SubsetExceptionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"subset S of Int where { fail "no way" }; my S $x; try { $x = 1 }; say $!.message"#, "no way\n"),
		PrintedCase(#"subset S of Int where { fail "no way" }; sub f(S $x) { }; try { f(1) }; say $!.message"#, "no way\n"),
		PrintedCase(#"subset S of Int where { die "boom" }; try { 1 ~~ S }; say $!.message"#, "boom\n"),
		PrintedCase(#"subset S of Int where { die "boom" }; multi f(S $x) { }; multi f(Int $x) { }; try { f(1) }; say $!.message"#, "boom\n"),
		PrintedCase(#"subset S of Int where { return True }; try { 1 ~~ S }; say $!.^name"#, "X::ControlFlow::Return\n"),
	]

	@Test("the exception reaches the caller", arguments: SubsetExceptionProgramTests.cases)
	func thrown(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the type object of a subset")
struct SubsetTypeObjectProgramTests {
	static let introspectionCases: [PrintedCase] = [
		PrintedCase(positive + #"say P.gist, " ", P.raku, " ", P.defined, " ", P.^name"#, "(P) P False P\n"),
		PrintedCase(positive + #"say P.HOW.^name"#, "Perl6::Metamodel::SubsetHOW\n"),
		PrintedCase(positive + #"subset Q of P; say Q.^refinee.^name, " ", Q.^nominalize.^name, " ", P.^refinee.^name"#, "P Int Int\n"),
		PrintedCase(positive + #"say P.^refinement ~~ Code; subset Q of Int; say Q.^refinement.raku"#, "True\nMu\n"),
		PrintedCase(positive + #"say P.^mro.raku"#, "(P, Int, Cool, Any, Mu)\n"),
		PrintedCase(positive + #"say P.Range"#, "-Inf^..^Inf\n"),
	]

	@Test("what a subset says about itself", arguments: SubsetTypeObjectProgramTests.introspectionCases)
	func introspection(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let relationCases: [PrintedCase] = [
		PrintedCase(positive + #"subset Q of Int; say join " ", P === P, P === Q, P.isa(Int), 5.isa(P), 5.does(P), (-5).does(P)"#, "True False True False True False\n"),
		PrintedCase(#"enum E <a b>; subset S of E; say a ~~ S, " ", 1 ~~ S"#, "True False\n"),
		PrintedCase(#"role R { }; subset S of R; class C does R { }; say C.new ~~ S, " ", 1 ~~ S"#, "True False\n"),
		PrintedCase(#"role R[::T] { }; subset S of R[Int]; say R[Int].new ~~ S, " ", R[Str].new ~~ S"#, "True False\n"),
		PrintedCase(#"subset S of Array[Int]; my Int @a; my @b; say @a ~~ S, " ", @b ~~ S"#, "True False\n"),
		PrintedCase(#"subset S of Positional; say [1] ~~ S, " ", 1 ~~ S"#, "True False\n"),
		PrintedCase(#"subset S of Code; say { 1 } ~~ S, " ", 1 ~~ S"#, "True False\n"),
		PrintedCase(#"subset S of Int:D; say 1 ~~ S, " ", Int ~~ S"#, "True False\n"),
		PrintedCase(#"subset S of Int(); say 5 ~~ S, " ", "5" ~~ S"#, "True True\n"),
	]

	@Test("how a subset relates to other types", arguments: SubsetTypeObjectProgramTests.relationCases)
	func relations(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let definedCases: [PrintedCase] = [
		PrintedCase(positive + #"say (P:D).^name, " ", 1 ~~ P:D, " ", -1 ~~ P:D"#, "P:D True False\n"),
		PrintedCase(positive + #"say P("5"), " ", P("5").^name; try { P(-5) }; say $!.^name"#, "5 Int\nX::Coerce::Impossible\n"),
	]

	@Test("a smiley and a coercion", arguments: SubsetTypeObjectProgramTests.definedCases)
	func defined(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a typed array or hash of a subset as a parameter")
struct SubsetContainerParameterProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(positive + #"sub f(P @a) { @a.elems }; my P @x = 1, 2; say f(@x)"#, "2\n"),
		PrintedCase(positive + #"subset Q of P where * < 10; sub f(P @a) { @a.elems }; my Q @x = 1; say f(@x)"#, "1\n"),
		PrintedCase(positive + #"sub f(Int @a) { @a.elems }; my P @x = 1; say f(@x)"#, "1\n"),
		PrintedCase(positive + #"sub f(P %h) { %h.elems }; my P %x = a => 1; say f(%x)"#, "1\n"),
		PrintedCase(#"subset D of Int where { $_ > 0 }; sub f(D:D @a) { @a.elems }; my D:D @x = 1; say f(@x)"#, "1\n"),
		PrintedCase(positive + #"multi f(P @x) { "P" }; multi f(@x) { "any" }; my P @p = 1; my @o = 1; say f(@p), " ", f(@o)"#, "P any\n"),
	]

	@Test("a container of the subset is accepted", arguments: SubsetContainerParameterProgramTests.cases)
	func accepted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(positive + #"sub f(P @a) { }; my Int @b = 1; f(@b)"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(positive + #"sub f(P @a) { }; my @b = 2, 3; f(@b)"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(positive + #"sub f(P %h) { }; my Int %b = a => 1; f(%b)"#, "X::TypeCheck::Binding::Parameter", nil),
	]

	@Test("another container is refused", arguments: SubsetContainerParameterProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: subsets that are refused")
struct SubsetRefusalProgramTests {
	static let checkCases: [RaisedCase] = [
		RaisedCase(positive + #"my P $x; my $v = -5; $x = $v"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $x; expected P but got Int (-5)"),
		RaisedCase(positive + #"my P @a; my $v = -1; @a[0] = $v"#, "X::TypeCheck::Assignment", "Type check failed for an element of @a; expected P but got Int (-1)"),
		RaisedCase(positive + #"class C { has P $.v }; C.new(v => -1)"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!v; expected P but got Int (-1)"),
		RaisedCase(positive + #"my $v = -5; my P $x := $v"#, "X::TypeCheck::Binding", "Type check failed in binding; expected P but got Int (-5)"),
		// With a condition the literal is refused when the program runs.
		RaisedCase(positive + #"say "a"; my P $x = -5"#, "X::TypeCheck::Assignment", nil, printed: "a\n"),
		RaisedCase(#"say "a"; subset M of Int; my M $f = 5.0"#, "X::Syntax::Number::LiteralType", nil),
	]

	@Test("a value that does not meet the subset", arguments: SubsetRefusalProgramTests.checkCases)
	func checks(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let typeCases: [RaisedCase] = [
		RaisedCase(positive + #"P.new"#, "X::AdHoc", "You cannot create an instance of this type (P)"),
		RaisedCase(#"say "x"; "# + positive + #"class C does P { }"#, "X::Composition::NotComposable", "P is not composable, so C cannot compose it"),
		RaisedCase(positive + #"my $v = 5 but P"#, "X::Mixin::NotComposable", "Cannot mix in non-composable type P into object of type Int"),
		RaisedCase(positive + #"my P:D $x"#, "X::Syntax::Variable::MissingInitializer", nil),
		RaisedCase(positive + #"sub f(P:D $x) { }; f(P)"#, "X::Parameter::InvalidConcreteness", nil),
	]

	@Test("what cannot be done with the type", arguments: SubsetRefusalProgramTests.typeCases)
	func types(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let declarationCases: [RaisedCase] = [
		RaisedCase(#"say "x"; subset S of int"#, "X::NYI", "Subsets of native types not yet implemented. Sorry."),
		RaisedCase(#"say "x"; role R { subset S of Int }"#, "X::Declaration::OurScopeInRole", nil),
		RaisedCase(#"say "x"; subset S is Int"#, "X::Inheritance::Unsupported", nil),
		RaisedCase(#"say "x"; role R { }; subset S does R"#, "X::Composition::NotComposable", nil),
		RaisedCase(#"say "x"; subset S; subset S"#, "X::Redeclaration", "Redeclaration of symbol 'S'."),
	]

	@Test("a declaration that does not compile", arguments: SubsetRefusalProgramTests.declarationCases)
	func declarations(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let notCompiledCases: [String] = [
		"subset of Int",
		"my Str subset S of Int",
		"anon subset A of Int; say A",
	]

	@Test("programs that do not compile", arguments: SubsetRefusalProgramTests.notCompiledCases)
	func notCompiled(_ source: String) throws {
		try expectNotCompiled(source)
	}
}
