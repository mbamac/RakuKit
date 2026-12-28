// Kinds of parameters: `;;`, `is required`, `is raw` and `is rw` on slurpy
// ones, `+a`, `*$f`, `|c`, sigilless ones, attributes, shapes, `::T`, typed
// containers, code with a signature, defaults, `where` and subsets, smileys
// in arrows, the containers of `*%h` and `Map`, and errors of declarations.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: multi invocant, required and slurpy parameters")
struct ParameterKindSlurpyProgramTests {
	static let multiCases: [PrintedCase] = [
		PrintedCase(#"multi m(Int $a;; $b = 0) { "narrow" }; multi m(Int $a;; Int $b) { "typed" }; say m(1)"#, "narrow\n"),
		PrintedCase(#"sub f($a;; $b) { "$a$b" }; say f(1, 2)"#, "12\n"),
		PrintedCase(#"sub f(;; $a) { $a }; say f(3)"#, "3\n"),
		PrintedCase(#"sub f($a; $b) { "$a$b" }; say f(1, 2)"#, "12\n"),
	]

	@Test("parameters after the double semicolon bind as usual", arguments: ParameterKindSlurpyProgramTests.multiCases)
	func multiInvocant(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let dispatchCases: [RaisedCase] = [
		RaisedCase(#"multi m($a;; Int $b) { }; multi m($a;; Str $b) { }; m(1, 2.5)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"multi m(Int $a;; Int $b) { }; multi m(Int $a;; Str $b) { }; my $v = 1; m($v, $v)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"say 'x'; sub f($a;; $b;; $c) { }"#, "X::Comp::AdHoc", "Can only specify ';;' once in a signature"),
	]

	@Test("parameters after the double semicolon do not choose the candidate", arguments: ParameterKindSlurpyProgramTests.dispatchCases)
	func multiChoice(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let requiredCases: [PrintedCase] = [
		PrintedCase(#"sub f(:$a is required) { $a }; say f(a => 1)"#, "1\n"),
		PrintedCase(#"sub f($a is required) { $a }; say f(2)"#, "2\n"),
	]

	static let requiredRefusedCases: [RaisedCase] = [
		RaisedCase(#"my &g = sub (:$x is required) { }; g()"#, "X::AdHoc", "Required named parameter 'x' not passed"),
		RaisedCase(#"my &g = sub (:$x is required, :$y!) { }; g(y => 1)"#, "X::AdHoc", "Required named parameter 'x' not passed"),
		RaisedCase(#"say 'x'; sub f(:$a is required = 5) { }"#, "X::Parameter::Default", "Cannot put default on required parameter $a"),
		RaisedCase(#"say 'x'; sub f($a! = 1) { }"#, "X::Parameter::Default", "Cannot put default on required parameter $a"),
	]

	@Test("a required parameter must be passed", arguments: ParameterKindSlurpyProgramTests.requiredRefusedCases)
	func requiredRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	@Test("a parameter marked is required takes its argument", arguments: ParameterKindSlurpyProgramTests.requiredCases)
	func requiredPassed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let rawSlurpyCases: [PrintedCase] = [
		PrintedCase(#"sub f(*@a is raw) { say @a.^name; @a[0] = 9 }; my $x = 1; f($x, 2); say $x"#, "List\n9\n"),
		PrintedCase(#"sub f(*@a is raw) { say @a.raku }; f(1, [2, [3, 4]], (5, 6), $[7])"#, "(1, 2, $[3, 4], 5, 6, $[7])\n"),
		PrintedCase(#"sub f(*@a is raw) { $_++ for @a }; my @x = 1, 2; my $y = 5; f(@x, $y); say @x; say $y"#, "[2 3]\n6\n"),
		PrintedCase(#"sub f(**@a is raw) { @a[1]++ }; my $y = 5; f([1], $y); say $y"#, "6\n"),
		PrintedCase(#"sub f(+@a is raw) { $_++ for @a }; my @x = 1, 2; f(@x); say @x"#, "[2 3]\n"),
		PrintedCase(#"sub f(*%h is raw) { %h<a> = 9 }; my $x = 5; f(a => $x); say $x"#, "9\n"),
		PrintedCase(#"sub f(*@a is copy) { say @a.^name; @a[0] = 9 }; my $x = 1; f($x, 2); say $x"#, "Array\n1\n"),
		PrintedCase(#"sub f(*%h is copy) { %h<a> = 9; say %h<a> }; my $x = 5; f(a => $x); say $x"#, "9\n5\n"),
	]

	@Test("is raw keeps the containers of the caller, is copy does not", arguments: ParameterKindSlurpyProgramTests.rawSlurpyCases)
	func rawSlurpy(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let slurpyWriteCases: [PrintedCase] = [
		PrintedCase(#"sub f(*@a) { @a[0] = 9; say @a }; f(1, 2)"#, "[9 2]\n"),
		PrintedCase(#"sub f { @_[0] = 9; say @_ }; f(1, 2)"#, "[9 2]\n"),
		PrintedCase(#"class C { method m(*@a) { @a[0] = 9; say @a } }; C.m(1, 2)"#, "[9 2]\n"),
		PrintedCase(#"multi m(*@a) { @a[0] = 9; say @a }; m(1, 2)"#, "[9 2]\n"),
		PrintedCase(#"sub f(*@a) { @a[0] = 9 }; my $x = 1; f($x, 2); say $x"#, "1\n"),
		PrintedCase(#"sub f(**@a) { @a[0] = 9; say @a }; f(1, 2)"#, "[9 2]\n"),
		PrintedCase(#"sub f(+@a) { @a[0] = 9; say @a }; f(1, 2)"#, "[9 2]\n"),
		PrintedCase(#"sub f(*@a) { @a.push(3); @a[5] = 1; say @a.raku }; f(1, 2)"#, "[1, 2, 3, Any, Any, 1]\n"),
	]

	@Test("an element of a slurpy array can always be changed", arguments: ParameterKindSlurpyProgramTests.slurpyWriteCases)
	func slurpyWrite(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let plusCases: [PrintedCase] = [
		PrintedCase(#"sub f(+a) { say a.^name, " ", a.raku }; f([1, 2]); f([1, 2], 3); f(5); f()"#, "List (1, 2)\nList ([1, 2], 3)\nList (5,)\nList ()\n"),
		PrintedCase(#"sub f(+a) { say a.^name }; f(1..3); f((1, 2).Seq); f($(1, 2))"#, "List\nSeq\nList\n"),
		PrintedCase(#"sub f(+a) { $_++ for a }; my @x = 1, 2; f(@x); say @x"#, "[2 3]\n"),
		PrintedCase(#"sub f(+a) { $_++ for a }; my $x = 1; my $y = 2; f($x, $y); say "$x $y""#, "2 3\n"),
		PrintedCase(#"sub f(+@a) { say @a.^name, " ", @a.raku }; f((1, 2).Seq); f($[1, 2])"#, "List (1, 2)\nArray [[1, 2],]\n"),
	]

	@Test("the single argument rule of +a", arguments: ParameterKindSlurpyProgramTests.plusCases)
	func plus(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let oneCases: [PrintedCase] = [
		PrintedCase(#"sub f(*$a) { say $a.raku }; f(1); f([1, 2]); f((1, 2))"#, "1\n$[1, 2]\n$(1, 2)\n"),
		PrintedCase(#"sub f(*$f, *$s, *@r) { say $f.raku, " ", $s.raku, " ", @r.raku }; f(1, 2, 3, 4)"#, "1 2 [3, 4]\n"),
		PrintedCase(#"sub f(*$a) { }; say &f.signature.raku, " ", &f.signature.params[0].prefix.raku, " ", &f.signature.params[0].optional"#, ":($a) \"\" False\n"),
	]

	@Test("a slurpy scalar is a required positional", arguments: ParameterKindSlurpyProgramTests.oneCases)
	func oneScalar(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let oneRefusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(*$f) { }; my &g = &f; g()"#, "X::AdHoc", "Too few positionals passed; expected 1 argument but got 0"),
		RaisedCase(#"say 'x'; sub f(*$f = 5) { }"#, "X::Parameter::Default", nil),
		RaisedCase(#"say 'x'; sub f(*@a, *$f) { }"#, "X::Parameter::WrongOrder", "Cannot put required parameter $f after variadic parameters"),
	]

	@Test("a slurpy scalar without an argument", arguments: ParameterKindSlurpyProgramTests.oneRefusedCases)
	func oneRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let captureCases: [PrintedCase] = [
		PrintedCase(#"sub f(|c) { say c.raku }; f([1, 2], a => [3, 4])"#, "\\([1, 2], :a([3, 4]))\n"),
		PrintedCase(#"sub f(|c) { c[0] = 5 }; my $x = 1; f($x); say $x"#, "5\n"),
		PrintedCase(#"sub f(|c) { c<a> = 5 }; my $x = 1; f(a => $x); say $x"#, "5\n"),
		PrintedCase(#"sub f(|c) { say c.hash.^name, " ", c.list.^name }; f(1, a => 2)"#, "Map List\n"),
		PrintedCase(#"sub f(|c, :$a) { say c.raku; say $a }; f(1, :a(2), :b(3))"#, "\\(1, :a(2), :b(3))\n2\n"),
		PrintedCase(#"sub f(*%h, :$a) { say %h.raku; say $a }; f(:a(2), :b(3))"#, "{:a(2), :b(3)}\n2\n"),
		PrintedCase(#"sub f($a, :$b, |c) { say c.raku }; f(1, :b(2), :d(4), 3)"#, "\\(3, :d(4))\n"),
	]

	@Test("a capture keeps the arguments and their containers", arguments: ParameterKindSlurpyProgramTests.captureCases)
	func capture(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let sigillessCases: [PrintedCase] = [
		PrintedCase(#"sub f(\a, \b = 3) { say a + b }; f(1); f(1, 1)"#, "4\n2\n"),
		PrintedCase(#"sub f(\a) { say a.VAR.^name }; my $v = 5; f(5); f($v)"#, "Int\nScalar\n"),
		PrintedCase(#"sub f(\a) { a = 7 }; my $v = 5; f($v); say $v"#, "7\n"),
		PrintedCase(#"sub f($x is raw) { say $x.VAR.^name }; my $v = 5; f(5); f($v)"#, "Int\nScalar\n"),
	]

	@Test("a sigilless or raw parameter is the argument itself", arguments: ParameterKindSlurpyProgramTests.sigillessCases)
	func sigilless(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let sigillessRefusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(\x) { x = 5 }; f(3)"#, "X::Assignment::RO", "Cannot modify an immutable Int (3)"),
		RaisedCase(#"sub f(Int \x) { }; my $s = 'a'; f($s)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter 'x'; expected Int but got Str (\"a\")"),
	]

	@Test("a sigilless parameter over a value cannot be assigned", arguments: ParameterKindSlurpyProgramTests.sigillessRefusedCases)
	func sigillessRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: attributes, dynamic variables and shapes in signatures")
struct ParameterKindAttributeProgramTests {
	static let attributeCases: [PrintedCase] = [
		PrintedCase(#"class C { has $.z; method s($!z) { self } }; say C.new.s(6).z"#, "6\n"),
		PrintedCase(#"class C { has $!z; submethod BUILD(:$!z) { }; method z { $!z } }; say C.new(z => 5).z"#, "5\n"),
		PrintedCase(#"class C { has @.z; method s(@!z) { self } }; say C.new.s([1, 2]).z"#, "[1 2]\n"),
		PrintedCase(#"class C { has $.z; method s($.z) { } }; my $c = C.new; $c.s(6); say $c.raku"#, "C.new(z => 6)\n"),
		PrintedCase(#"class C { has $!z; method s($.z) { } }; say C.^lookup('s').signature.params[1].twigil"#, ".\n"),
		PrintedCase(#"sub f($*a) { g() }; sub g { $*a }; say f(5)"#, "5\n"),
	]

	@Test("a parameter can be an attribute or a dynamic variable", arguments: ParameterKindAttributeProgramTests.attributeCases)
	func attributes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let attributeRefusedCases: [RaisedCase] = [
		RaisedCase(#"class C { has Int $.z; method s($!z) { self } }; C.new.s('a')"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!z; expected Int but got Str (\"a\")"),
		RaisedCase(#"class C { has $.z; method s($!z where 5) { self } }; C.new.s(6)"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$!z'; expected anonymous constraint to be met but got Int (6)"),
		RaisedCase(#"say 'x'; sub f($!a) { }"#, "X::Syntax::NoSelf", "Variable $!a used where no 'self' is available"),
		RaisedCase(#"say 'x'; class C { method m($!nope) { } }"#, "X::Attribute::Undeclared", "Attribute $!nope not declared in class C"),
		RaisedCase(#"say 'x'; class C { method m($.nope) { } }"#, "X::Attribute::Undeclared", "Attribute $!nope not declared in class C"),
		RaisedCase(#"say 'x'; class C { has $.x; submethod BUILD(:$.x) { } }; C.new(x => 1)"#, "X::Syntax::VirtualCall", nil),
	]

	@Test("an attribute parameter checks the attribute", arguments: ParameterKindAttributeProgramTests.attributeRefusedCases)
	func attributeRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let shapeCases: [PrintedCase] = [
		PrintedCase(#"sub f(@a[3]) { say @a[1] }; my @x[3] = 1, 2, 3; f(@x)"#, "2\n"),
		PrintedCase(#"sub f(@a[2,2]) { say "ok" }; my @x[2;2]; f(@x)"#, "ok\n"),
		PrintedCase(#"sub f(@a[2;2]) { say "ok" }; my @x[2;2]; f(@x)"#, "ok\n"),
		PrintedCase(#"sub f(@a[*]) { say "ok" }; f([]); f([1, 2])"#, "ok\nok\n"),
		PrintedCase(#"sub f(@a[2,*]) { say "ok" }; my @x[2;5]; f(@x)"#, "ok\n"),
		PrintedCase(#"sub f(@a[* > 2]) { say "ok" }; my @x[3]; f(@x)"#, "ok\n"),
		PrintedCase(#"sub f(@a[1 + 2]) { say "ok" }; my @x[3]; f(@x)"#, "ok\n"),
		PrintedCase(#"sub f($n, @a[$n]) { say "ok" }; my @x[3]; f(3, @x); f(*, @x)"#, "ok\nok\n"),
		PrintedCase(#"sub f(@a[3] [$x, *@r]) { say $x; say @r.raku }; my @x[3] = 1, 2, 3; f(@x)"#, "1\n[2, 3]\n"),
		PrintedCase(#"sub f(@a[3] where { @a[0] == 1 }) { say "ok" }; my @x[3] = 1, 2, 3; f(@x)"#, "ok\n"),
		PrintedCase(#"sub f(@a[3] is copy) { say @a.shape.raku }; my @x[3] = 1, 2, 3; f(@x)"#, "(*,)\n"),
		PrintedCase(#"enum D <da db dc>; sub f(@a[D]) { say "ok" }; my @x[3]; f(@x)"#, "ok\n"),
		PrintedCase(#"multi m(@a) { 'any' }; multi m(@a[2]) { 'two' }; multi m(@a[3]) { 'three' }; my @p[2]; my @q[3]; say m(@p), " ", m(@q), " ", m([1, 2])"#, "two three any\n"),
		PrintedCase(#"sub f(@a [$x]) { say $x }; f([7]); sub g(@a [3]) { say "three" }; g([3])"#, "7\nthree\n"),
	]

	@Test("a shape is a condition on the dimensions, a space makes a sub-signature", arguments: ParameterKindAttributeProgramTests.shapeCases)
	func shape(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	private static let shapeRefusal = "Constraint type check failed in binding to parameter '@a'; expected anonymous constraint to be met but got Array ([1, 2])"

	static let shapeRefusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(@a[3]) { }; f([1, 2])"#, "X::TypeCheck::Binding::Parameter", shapeRefusal),
		RaisedCase(#"sub f(@a[2,2]) { }; f([1, 2])"#, "X::TypeCheck::Binding::Parameter", shapeRefusal),
		RaisedCase(#"sub f(@a[*]) { }; f((1, 2))"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"sub f(@a[3]) { }; f((1, 2, 3))"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"say 'x'; sub f(@a[]) { }"#, "X::Syntax::Malformed", nil),
		RaisedCase(#"say 'x'; sub f(@a [*]) { }"#, "X::Syntax::Malformed", "Malformed parameter"),
		RaisedCase(#"say 'x'; sub f(@a($x)) { }"#, "X::Comp::AdHoc", "Shape declaration with () is reserved;\n  please use whitespace if you meant a subsignature for unpacking,\n  or use the :() form if you meant to add signature info to the function's type"),
		RaisedCase(#"say 'x'; sub f(%h{Int}) { }"#, "X::Comp::AdHoc", "Shape declaration is not yet implemented; please use whitespace if you meant something else"),
		RaisedCase(#"say 'x'; sub f(%h{}) { }"#, "X::Comp::AdHoc", "Shape declaration is not yet implemented; please use whitespace if you meant something else"),
		RaisedCase(#"say 'x'; sub f(%h<a>) { }"#, "X::Comp::AdHoc", "Shape declaration is not yet implemented; please use whitespace if you meant something else"),
		RaisedCase(#"say 'x'; sub f(@a[$x]) { }"#, "X::Undeclared", nil),
	]

	@Test("a shape that does not fit or cannot be written", arguments: ParameterKindAttributeProgramTests.shapeRefusedCases)
	func shapeRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: type captures")
struct ParameterKindTypeCaptureProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f(::T $x) { print T.^name, " " }; f(5); f('a'); f(Int); f(True); f([1]); f(1/2); f(Any); f(Nil); say ''"#, "Int Str Int Bool Array Rat Any Nil \n"),
		PrintedCase(#"sub f(::T $x) { say T.raku, " ", T.gist }; f(5)"#, "Int (Int)\n"),
		PrintedCase(#"sub f(::T $x) { say T.^name }; f(<42>); f(Int:D); f(Int:U); f(Rat())"#, "IntStr\nInt:D\nInt:U\nRat(Any)\n"),
		PrintedCase(#"sub f(::T $x) { say T.^name }; f(5 but role R { })"#, "Int+{R}\n"),
		PrintedCase(#"sub f(::T $x, T $y) { say "ok" }; f(5, 6); f(5, True); f(5, Int)"#, "ok\nok\nok\n"),
		PrintedCase(#"sub f(::T $x, T $y = T) { say $y.raku }; f(5)"#, "Int\n"),
		PrintedCase(#"sub f(::T $x, T $y?) { say $y.raku }; f(5)"#, "Int\n"),
		PrintedCase(#"sub f(::T $x, T :$n) { say $n.raku }; f(5)"#, "Int\n"),
		PrintedCase(#"sub f(::T $x, T @y) { say @y.raku }; my Int @a = 1, 2; f(5, @a)"#, "Array[Int].new(1, 2)\n"),
		PrintedCase(#"sub f(::T $x, T() $y) { say $y.raku }; f('a', 5)"#, "\"5\"\n"),
		PrintedCase(#"sub f(::T $x, T(Str) $y) { say $y.raku }; f(1, '5')"#, "5\n"),
		PrintedCase(#"sub f(::T $x, Array[T] $y) { say $y.raku }; my Int @a = 1, 2; f(5, @a)"#, "Array[Int].new(1, 2)\n"),
		PrintedCase(#"sub f(::T $x, :$n where T) { say $n }; f(5, n => 6)"#, "6\n"),
		PrintedCase(#"sub f(::T $x) { my T $y; say $y.raku }; f(5)"#, "Int\n"),
		PrintedCase(#"sub f(::T $x) { my T $y = $x; $y = Nil; say $y.raku }; f(5)"#, "Int\n"),
		PrintedCase(#"sub f(::T $x) { my T @y = $x, $x; say @y.raku }; f(5)"#, "Array[Int].new(5, 5)\n"),
		PrintedCase(#"sub f(::T $x) { say Array[T].new($x).raku; say T.new.raku }; f(5)"#, "Array[Int].new(5)\n0\n"),
		PrintedCase(#"sub f(::T $x) { sub g(T $z) { $z }; say g(5) }; f(5)"#, "5\n"),
		PrintedCase(#"sub f(::T $x --> T) { $x }; say f(5)"#, "5\n"),
		PrintedCase(#"sub f(::T $x) { -> { T } }; my &a = f(5); my &b = f('x'); say a().raku, " ", b().raku"#, "Int Str\n"),
		PrintedCase(#"sub f(::T $x) { say $x ~~ T, " ", 'a' ~~ T, " ", T ~~ Int, " ", T === Int }; f(5)"#, "True False True True\n"),
	]

	@Test("a captured type is the type of the argument and works as a type", arguments: ParameterKindTypeCaptureProgramTests.cases)
	func captured(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let formCases: [PrintedCase] = [
		PrintedCase(#"sub f(::T) { say T.raku }; f(5)"#, "Int\n"),
		PrintedCase(#"sub f(::T $x = 5) { say T.raku }; f()"#, "Int\n"),
		PrintedCase(#"sub f(::T $x?) { say T.raku }; f()"#, "Any\n"),
		PrintedCase(#"sub f(Int ::T $x) { say T.raku }; f(5); f(True)"#, "Int\nBool\n"),
		PrintedCase(#"sub f(::T @x) { say T.^name }; my Int @a = 1; f(@a); f([1]); f((1, 2))"#, "Array[Int]\nArray\nList\n"),
		PrintedCase(#"sub f(::T |c) { say T.^name }; f(5)"#, "Capture\n"),
		PrintedCase(#"sub f(::T *@x) { say T.^name }; f(1, 2)"#, "Array\n"),
		PrintedCase(#"sub f(::T :$n) { say T.raku }; f(n => 5); f()"#, "Int\nAny\n"),
		PrintedCase(#"(-> ::T $x { say T.raku })(5)"#, "Int\n"),
		PrintedCase(#"for 1, 'a' -> ::T $x { say T.raku }"#, "Int\nStr\n"),
		PrintedCase(#"my (::T $x, T $y) := (1, 2); say T.raku, " $x $y""#, "Int 1 2\n"),
		PrintedCase(#"class C { method m(::T: $x) { T } }; say C.m(5).raku, " ", C.new.m(5).raku"#, "C C\n"),
		PrintedCase(#"sub f([::T $x, T $y]) { say T.raku }; f([1, 2])"#, "Int\n"),
		PrintedCase(#"multi m(::T $x, T $y) { 'same' }; multi m($x, $y) { 'diff' }; say m(1, 2), " ", m(1, 'a')"#, "same diff\n"),
	]

	@Test("a type capture in the places a parameter can be", arguments: ParameterKindTypeCaptureProgramTests.formCases)
	func forms(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(::T $x, T $y) { }; f(5, 'a')"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$y'; expected Int but got Str (\"a\")"),
		RaisedCase(#"sub f(::T $x, T:D $y) { }; f(5, Int)"#, "X::Parameter::InvalidConcreteness", "Parameter '$y' of routine 'f' must be an object instance of type 'Int',\nnot a type object of type 'Int'. Did you forget a '.new'?"),
		RaisedCase(#"sub f(::T $x, T:U $y) { }; f(5, 6)"#, "X::Parameter::InvalidConcreteness", "Parameter '$y' of routine 'f' must be a type object of type 'Int', not\nan object instance of type 'Int'. Did you forget a 'multi'?"),
		RaisedCase(#"sub f(::T $x) { my T $y = 'a' }; f(5)"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $y; expected Int but got Str (\"a\")"),
		RaisedCase(#"sub f(::T $x --> T) { 'a' }; f(5)"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int but got Str (\"a\")"),
		RaisedCase(#"say 'x'; sub f(T $y, ::T $x) { }"#, "X::Parameter::InvalidType", "Invalid typename 'T' in parameter declaration."),
		RaisedCase(#"say 'x'; sub f(::T $x, ::T $y) { }"#, "X::Redeclaration", "Redeclaration of symbol 'T'."),
	]

	@Test("a captured type refuses a value of another type", arguments: ParameterKindTypeCaptureProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: typed containers and code in signatures")
struct ParameterKindTypedContainerProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f(Int @a) { say @a.raku }; my Int @x = 1, 2; f(@x); f(Array[Int].new(3))"#, "Array[Int].new(1, 2)\nArray[Int].new(3)\n"),
		PrintedCase(#"sub f(Int @a) { say "ok" }; my UInt @u; my Int:D @d; my Bool @b; my int @n; f(@u); f(@d); f(@b); f(@n)"#, "ok\nok\nok\nok\n"),
		PrintedCase(#"sub f(int @a) { say "ok" }; f(array[int].new(1))"#, "ok\n"),
		PrintedCase(#"sub f(Int:D @a) { say "ok" }; f(Array[Int].new(1))"#, "ok\n"),
		PrintedCase(#"sub f(UInt @a) { say "ok" }; my UInt @x = 1; f(@x)"#, "ok\n"),
		PrintedCase(#"sub f(@a) { say @a.^name }; f((1, 2).Seq); f(1..2)"#, "List\nRange\n"),
		PrintedCase(#"sub f(@a) { @a[0] = 9; @a.push(3) }; my @x = 1, 2; f(@x); say @x"#, "[9 2 3]\n"),
		PrintedCase(#"sub f(@a) { @a = 7, 8 }; my @x = 1, 2; f(@x); say @x"#, "[7 8]\n"),
		PrintedCase(#"sub f(@a is copy) { @a[0] = 9 }; my @x = 1, 2; f(@x); say @x"#, "[1 2]\n"),
		PrintedCase(#"sub f(Int @a is copy) { say @a.^name }; my Int @x = 1; f(@x)"#, "Array[Int]\n"),
		PrintedCase(#"sub f(Int %h is copy) { say %h.^name }; my Int %x = a => 1; f(%x)"#, "Hash[Int]\n"),
		PrintedCase(#"sub f(@a?) { say @a.raku }; f(); sub g(Int @a?) { say @a.raku }; g()"#, "[]\nArray[Int].new()\n"),
		PrintedCase(#"sub f(Int :@a) { say @a.raku }; f(); sub g(int @a?) { say @a.^name }; g()"#, "Array[Int].new()\nArray[int]\n"),
		PrintedCase(#"sub f(%h?) { say %h.raku }; f(); sub g(Int %h?) { say %h.^name }; g()"#, "{}\nHash[Int]\n"),
		PrintedCase(#"sub f(&c?) { say &c.raku }; f(); sub g(Int &c?) { say &c.^name }; g()"#, "Callable\nCallable[Int]\n"),
		PrintedCase(#"sub f(Array[Int] $a?) { say $a.raku }; f()"#, "Array[Int]\n"),
		PrintedCase(#"sub f(%h) { say %h.^name }; f(a => 1) if False; f((a => 1)); f(set(1)); f(bag(1))"#, "Pair\nSet\nBag\n"),
		PrintedCase(#"sub f(Int %h) { say %h.^name }; my Int %x{Str} = a => 1; f(%x); my &g = &f; g(%x)"#, "Hash[Int,Str]\nHash[Int,Str]\n"),
		PrintedCase(#"sub f(Array $a) { say $a.^name }; my Int @x = 1; f(@x)"#, "Array[Int]\n"),
		PrintedCase(#"sub f(Hash $h) { say $h.^name }; my Int %x = a => 1; f(%x)"#, "Hash[Int]\n"),
	]

	static let dispatchCases: [PrintedCase] = [
		PrintedCase(#"multi f(Int @a) { "int" }; multi f(Str @a) { "str" }; multi f(@a) { "any" }; my Int @i; my Str @s; my @p; say f(@i), " ", f(@s), " ", f(@p)"#, "int str any\n"),
		PrintedCase(#"multi f(Int %h) { "int" }; multi f(Str %h) { "str" }; multi f(%h) { "any" }; my Int %i; my Str %s; my %p; say f(%i), " ", f(%s), " ", f(%p)"#, "int str any\n"),
	]

	@Test("multi chooses by the type of the elements", arguments: ParameterKindTypedContainerProgramTests.dispatchCases)
	func dispatch(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	@Test("a typed container parameter takes a container of that type", arguments: ParameterKindTypedContainerProgramTests.cases)
	func accepted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	private static let typedArray = " You have to pass an\nexplicitly typed array, not one that just might happen to contain\nelements of the correct type."

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(Int @a) { }; f([1, 2])"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '@a'; expected Positional[Int] but got Array ([1, 2]).\(typedArray)"),
		RaisedCase(#"sub f(Int @a) { }; f((1, 2))"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '@a'; expected Positional[Int] but got List ((1, 2)). You have to pass an\nexplicitly typed array, not one that just might happen to contain\nelements of the correct type."),
		RaisedCase(#"sub f(Int @a) { }; my &g = &f; my Str @x = 'a'; g(@x)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '@a'; expected Positional[Int] but got Array[Str] (Array[Str].new(\"a\"))"),
		RaisedCase(#"sub f(Int @a) { }; my &g = &f; g(5)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '@a'; expected Positional[Int] but got Int (5)"),
		RaisedCase(#"sub f(int @a) { }; my &g = &f; my int32 @x = 1; g(@x)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '@a'; expected Positional[int] but got array[int32] (array[int32].new(1))"),
		RaisedCase(#"sub f(Any @a) { }; f([1])"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"sub f(Array[Cool] $a) { }; my &g = &f; my Int @x = 1; g(@x)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$a'; expected Array[Cool] but got Array[Int] (Array[Int].new(1))"),
		RaisedCase(#"sub f(Int %h) { }; my &g = &f; my %x{Str} = a => 1; g(%x)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '%h'; expected Associative[Int] but got Hash[Any,Str]"),
		RaisedCase(#"sub f(@a) { }; my &g = &f; g('s')"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"sub f(@a) { @a := [1] }; f([2])"#, "X::Bind::Rebind", nil),
	]

	@Test("a container of another type is refused", arguments: ParameterKindTypedContainerProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let codeCases: [PrintedCase] = [
		PrintedCase(#"sub f(&c:(Int)) { say "ok" }; f(sub (Int $x) { })"#, "ok\n"),
		PrintedCase(#"sub f(&c:($)) { say "ok" }; f(* + 1)"#, "ok\n"),
		PrintedCase(#"sub f(&c:(Int --> Str)) { say "ok" }; f(sub (Int $x --> Str) { "" })"#, "ok\n"),
		PrintedCase(#"sub f(Callable &x) { say "ok" }; f(sub (--> Callable) { })"#, "ok\n"),
		PrintedCase(#"sub f(Int &c) { say c() }; f(sub (--> Int) { 4 })"#, "4\n"),
	]

	@Test("a code parameter can ask for a signature or a return type", arguments: ParameterKindTypedContainerProgramTests.codeCases)
	func code(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let codeRefusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(&c:(Int)) { }; f(sub (Str $x) { })"#, "X::TypeCheck::Binding::Parameter", "Signature constraint check failed in binding to parameter '&c'; expected :(Int $) but got :(Str $x)"),
		RaisedCase(#"sub f(&c:(Int)) { }; f(-> $x { })"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"sub f(&c:(Int)) { }; f(sub (Int $x --> Str) { })"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"sub f(Callable &x) { }; f(sub { })"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"sub f(Int &c) { }; f(sub (--> Str) { 'a' })"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"say 'x'; sub f(Int &b:(--> Bool)) { }"#, "X::Redeclaration", nil),
	]

	@Test("code of another signature is refused", arguments: ParameterKindTypedContainerProgramTests.codeRefusedCases)
	func codeRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: defaults and the order of binding")
struct ParameterKindDefaultProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub p($n) { print "$n "; $n }; sub f($a = p('a'), :$b = p('b'), :$c = p('c')) { say "x" }; f()"#, "a b c x\n"),
		PrintedCase(#"sub p($n) { print "$n "; $n }; sub f(:$c = p('c'), :$b = p('b'), :$a = p('a')) { say "x" }; f(b => 1)"#, "c a x\n"),
		PrintedCase(#"sub f(:$b = 2, :$a = $b * 2) { say "$a $b" }; f(); f(b => 5)"#, "4 2\n10 5\n"),
		PrintedCase(#"sub f($a, $b = $a, $c = $a + $b) { say "$a $b $c" }; f(1)"#, "1 1 2\n"),
		PrintedCase(#"sub f(:$a!, :$b = $a) { say $b }; f(a => 3)"#, "3\n"),
		PrintedCase(#"my $z = 7; sub f($a = $z) { say $a }; $z = 8; f()"#, "8\n"),
		PrintedCase(#"my $n = 0; sub f($a = $n++) { say $a }; f(); f(); say $n"#, "0\n1\n2\n"),
		PrintedCase(#"sub f($a = return 5) { 6 }; say f()"#, "5\n"),
		PrintedCase(#"sub f($a = { 5 }) { say $a() }; f()"#, "5\n"),
		PrintedCase(#"my $a = 7; sub f($a = $a) { say $a.raku }; f()"#, "Any\n"),
		PrintedCase(#"sub f($a is copy = 5) { $a++; say $a }; f(); f()"#, "6\n6\n"),
		PrintedCase(#"sub f($x where { print "w "; True }, $y = do { print "d "; 1 }) { say "b" }; f(1)"#, "w d b\n"),
		PrintedCase(#"sub f(Int $a?) { say $a.raku }; f(); sub g($a?) { say $a.raku }; g()"#, "Int\nAny\n"),
		PrintedCase(#"(-> $a? { say $a.raku })()"#, "Mu\n"),
		PrintedCase(#"sub f(int $a?, str $b?, num $c?) { say $a.raku, " ", $b.raku, " ", $c.raku }; f()"#, "0 \"\" 0e0\n"),
		PrintedCase(#"sub f(UInt $a?) { say $a.raku }; f()"#, "Int\n"),
		PrintedCase(#"sub f(Nil $a?) { say $a.raku }; f()"#, "Nil\n"),
		PrintedCase(#"sub f(:@x) { say @x.raku }; f(:x[1], :x[2])"#, "[2]\n"),
		PrintedCase(#"sub f(:$x) { say $x }; f(:x(1), :x(2))"#, "2\n"),
	]

	@Test("defaults are computed in the order of the parameters, each call", arguments: ParameterKindDefaultProgramTests.cases)
	func defaults(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f(:$a = $b, :$b = 2) { }"#, "X::Undeclared", nil),
		RaisedCase(#"sub f(:x(:$y)) { }; f(:x(1), :y(2))"#, "X::AdHoc", "Unexpected named argument 'x' passed"),
		RaisedCase(#"sub f(:x(:y(:$z))) { }; f(:x(1), :y(2), :z(3))"#, "X::AdHoc", "2  unexpected named arguments passed (x,y)"),
		RaisedCase(#"sub f(:x(:y(:$z))) { }; f(:z(3), :x(1), :y(2))"#, "X::AdHoc", "2  unexpected named arguments passed (x,y)"),
		RaisedCase(#"sub f(:$a) { }; f(:x, :y)"#, "X::AdHoc", "Unexpected named argument 'x' passed"),
		RaisedCase(#"sub f(Int:D $a?) { }; f()"#, "X::Parameter::InvalidConcreteness", "Parameter '$a' of routine 'f' must be an object instance of type 'Int',\nnot a type object of type 'Int'. Did you forget a '.new'?"),
		RaisedCase(#"sub f($a? where * > 3) { }; f()"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$a'; expected anonymous constraint to be met but got Any (Any)\nThe parameter is optional and was not passed an argument, so its\nimplicit default value was checked against the constraint. Give the\nparameter a default value that satisfies the constraint, mark it as\nrequired, or make the constraint accept the implicit default."),
		RaisedCase(#"sub f(Int $a where * > 3 = 2) { }; f()"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$a'; expected anonymous constraint to be met but got Int (2)"),
		RaisedCase(#"sub f(Str $a = 1 + 1) { }; f()"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$a'; expected Str but got Int (2)"),
	]

	@Test("a default or a missing argument that does not fit fails at the call", arguments: ParameterKindDefaultProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	private static func neverBinds(_ value: String, _ type: String) -> String {
		"Default value '\(value)' will never bind to a parameter of type \(type)"
	}

	static let literalCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f(Int $a = "a") { }"#, "X::Parameter::Default::TypeCheck", neverBinds("a", "Int")),
		RaisedCase(#"say 'x'; sub f(Int $a = 1.5) { }"#, "X::Parameter::Default::TypeCheck", neverBinds("1.5", "Int")),
		RaisedCase(#"say 'x'; sub f(Int $a = 1.0) { }"#, "X::Parameter::Default::TypeCheck", neverBinds("1", "Int")),
		RaisedCase(#"say 'x'; sub f(Str $a = 5) { }"#, "X::Parameter::Default::TypeCheck", neverBinds("5", "Str")),
		RaisedCase(#"say 'x'; sub f(Int $a = Str) { }"#, "X::Parameter::Default::TypeCheck", neverBinds("(Str)", "Int")),
		RaisedCase(#"say 'x'; sub f(Int $a = Nil) { }"#, "X::Parameter::Default::TypeCheck", neverBinds("Nil", "Int")),
		RaisedCase(#"say 'x'; sub f(Num $a = 1) { }"#, "X::Parameter::Default::TypeCheck", neverBinds("1", "Num")),
		RaisedCase(#"say 'x'; sub f(int $a = 'x') { }"#, "X::Parameter::Default::TypeCheck", neverBinds("x", "Int")),
		RaisedCase(#"say 'x'; constant K = 'a'; sub f(Int $a = K) { }"#, "X::Parameter::Default::TypeCheck", neverBinds("a", "Int")),
		RaisedCase(#"say 'x'; sub f(Int :$a = 'x') { }"#, "X::Parameter::Default::TypeCheck", neverBinds("x", "Int")),
		RaisedCase(#"say 'x'; -> Int $a = 'x' { }"#, "X::Parameter::Default::TypeCheck", neverBinds("x", "Int")),
		RaisedCase(#"say 'x'; sub f([Int $a = 'x']) { }"#, "X::Parameter::Default::TypeCheck", neverBinds("x", "Int")),
		RaisedCase(#"say 'x'; sub f(Bool $b = sub { False }) { }"#, "X::Parameter::Default::TypeCheck", nil),
	]

	@Test("a literal default of another type does not compile", arguments: ParameterKindDefaultProgramTests.literalCases)
	func literal(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let uncheckedCases: [PrintedCase] = [
		PrintedCase(#"sub f(Int $a = -1.5) { }; say 1"#, "1\n"),
		PrintedCase(#"sub f(Int $a = 1 + 1.5) { }; say 1"#, "1\n"),
		PrintedCase(#"sub f(Int $a = [1]) { }; say 1"#, "1\n"),
		PrintedCase(#"sub f(Int() $a = 'x') { }; say 1"#, "1\n"),
		PrintedCase(#"sub f(Int:D $a = Int) { }; say 1"#, "1\n"),
		PrintedCase(#"sub f(&c = 5) { }; say 1"#, "1\n"),
		PrintedCase(#"sub f(Int $a = <5>) { say $a.raku }; f()"#, "IntStr.new(5, \"5\")\n"),
	]

	@Test("other defaults are checked only when used", arguments: ParameterKindDefaultProgramTests.uncheckedCases)
	func unchecked(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: where and subsets on parameters")
struct ParameterKindConstraintProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"subset P of Int where * > 0; sub f(P $x) { say $x.raku }; f(3); f(P)"#, "3\nP\n"),
		PrintedCase(#"sub f($x where Int|Str) { say $x }; f(1); f('a')"#, "1\na\n"),
		PrintedCase(#"sub f($x where /a/) { say $x }; f('cat')"#, "cat\n"),
		PrintedCase(#"sub f($x where 1..5) { say $x }; f(3)"#, "3\n"),
		PrintedCase(#"sub f($x, $y where $x < $y) { say "ok" }; f(1, 2)"#, "ok\n"),
		PrintedCase(#"sub f(3 $a) { say $a }; f(3)"#, "3\n"),
		PrintedCase(#"my $n = 0; sub f($x where { $n++; True }) { }; f(1); say $n"#, "1\n"),
		PrintedCase(#"sub f($x is rw where 5) { $x = 3 }; my $a = 5; f($a); say $a"#, "3\n"),
		PrintedCase(#"sub f(UInt $x is copy) { $x = -1; say $x }; f(3)"#, "-1\n"),
		PrintedCase(#"sub f($x where { $_ ~~ Int }) { "ok" }; say f(1|2)"#, "any(ok, ok)\n"),
		PrintedCase(#"sub f(Mu $x where { $_ ~~ Junction }) { say "ok" }; f(1|2)"#, "ok\n"),
		PrintedCase(#"class W { has $.k = 5; method m($x where { $x == $!k }) { 'ok' } }; say W.new.m(5)"#, "ok\n"),
		PrintedCase(#"class W { method m($x where { self ~~ W }) { 'ok' } }; say W.new.m(5)"#, "ok\n"),
		PrintedCase(#"sub f($x where &foo) { say $x }; sub foo($z) { $z == 2 }; f(2)"#, "2\n"),
		PrintedCase(#"sub f(*@a where { .elems > 2 }) { say "ok" }; f(1, 2, 3)"#, "ok\n"),
	]

	@Test("a condition is asked about the bound value", arguments: ParameterKindConstraintProgramTests.cases)
	func accepted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	private static func unmet(_ name: String, _ got: String) -> String {
		"Constraint type check failed in binding to parameter '\(name)'; expected anonymous constraint to be met but got \(got)"
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"subset P of Int where * > 0; sub f(P $x) { }; f(-3)"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$x'; expected P but got Int (-3)"),
		RaisedCase(#"subset P of Int where * > 0; sub f(P $x) { }; my $s = 'a'; f($s)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected P but got Str (\"a\")"),
		RaisedCase(#"subset P of Int where * > 0; subset PP of P where * < 10; sub f(PP $x) { }; f(-1)"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$x'; expected PP but got Int (-1)"),
		RaisedCase(#"subset P of Int where * > 0; sub f(P $x) { }; f(Int)"#, "X::Numeric::Uninitialized", nil),
		RaisedCase(#"subset P of Int where * > 0; sub f(P:D $x) { }; f(Int)"#, "X::Parameter::InvalidConcreteness", "Parameter '$x' of routine 'f' must be an object instance of type 'Int',\nnot a type object of type 'Int'. Did you forget a '.new'?"),
		RaisedCase(#"subset Def of Int:D; sub f(Def $x) { }; f(Int)"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$x'; expected Def but got Int (Int)"),
		RaisedCase(#"sub f(UInt $x) { }; my $v = -1; f($v)"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$x'; expected UInt but got Int (-1)"),
		RaisedCase(#"sub f(Int $x where 5) { }; f(6)"#, "X::TypeCheck::Binding::Parameter", unmet("$x", "Int (6)")),
		RaisedCase(#"sub f($x where 1..5) { }; f(6)"#, "X::TypeCheck::Binding::Parameter", unmet("$x", "Int (6)")),
		RaisedCase(#"sub f($x where /a/) { }; f('dog')"#, "X::TypeCheck::Binding::Parameter", unmet("$x", "Str (\"dog\")")),
		RaisedCase(#"sub f($ where 5) { }; f(6)"#, "X::TypeCheck::Binding::Parameter", unmet("<anon>", "Int (6)")),
		RaisedCase(#"sub f(5) { }; f(6)"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '<anon>'; expected 5 but got 6"),
		RaisedCase(#"sub f("a") { }; f("b")"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '<anon>'; expected \"a\" but got \"b\""),
		RaisedCase(#"sub f(*@a where { .elems > 2 }) { }; f(1)"#, "X::TypeCheck::Binding::Parameter", unmet("@a", "Array ([1])")),
		RaisedCase(#"sub f(*%h where { .elems > 2 }) { }; f(a => 1)"#, "X::TypeCheck::Binding::Parameter", unmet("%h", "Hash ({:a(1)})")),
		RaisedCase(#"sub f(|c where { .elems > 2 }) { }; f(1)"#, "X::TypeCheck::Binding::Parameter", unmet("c", "Capture (\\(1))")),
		RaisedCase(#"sub f($x where { die "boom" }) { }; f(5)"#, "X::AdHoc", "boom"),
	]

	@Test("an unmet condition and a wrong type have their own texts", arguments: ParameterKindConstraintProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: the binder of for, arrows and declarations")
struct ParameterKindArrowProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"subset P of Int where * > 0; for 1, 2 -> P $x { say $x }"#, "1\n2\n"),
		PrintedCase(#"for 3, 4 -> Int:D $x { say $x }"#, "3\n4\n"),
		PrintedCase(#"for 1, 2, 3 -> $a, $b? { say "$a ", $b.raku }"#, "1 2\n3 Mu\n"),
		PrintedCase(#"for 1, 2, 3 -> $a, $b = 9 { say "$a$b" }"#, "12\n39\n"),
		PrintedCase(#"for 1, 2 -> $a, *@r { say "$a|@r[]" }"#, "1|\n2|\n"),
		PrintedCase(#"for 1, 2 -> |c { say c.raku }"#, "\\(1)\n\\(2)\n"),
		PrintedCase(#"for 1, 2 -> $x, :$y { say "$x ", $y.raku }"#, "1 Mu\n2 Mu\n"),
		// One parameter that is more than a variable: a loop over a single
		// plain variable goes a way of its own, which asks nothing.
		PrintedCase(#"for 1, 2 -> $x where { print "asked "; $_ < 9 } { say $x }"#, "asked 1\nasked 2\n"),
		PrintedCase(#"for (1, 2), (3, 4) -> $a [$x, $y] { say "$x $y" }"#, "1 2\n3 4\n"),
		PrintedCase(#"for (1, 2), (3, 4) -> [$x, $y] { say "$x $y" }"#, "1 2\n3 4\n"),
		PrintedCase(#"say (1, 2).grep(-> Int $x { $x })"#, "(1 2)\n"),
		PrintedCase(#"my (Int $x, $y) := (3, 4); say "$x $y""#, "3 4\n"),
		PrintedCase(#"my ($x, $y = 7) := (3,); say "$x $y""#, "3 7\n"),
		PrintedCase(#"my ($x, $y?) := (3,); say $y.raku"#, "Mu\n"),
		PrintedCase(#"my $a = 1; my ($x is rw) := ($a,); $x = 5; say $a"#, "5\n"),
		PrintedCase(#"my ($x, :$y) := \(3, y => 4); say "$x $y""#, "3 4\n"),
		PrintedCase(#"my Int ($x, $y) := (1, 2); say "$x $y""#, "1 2\n"),
		PrintedCase(#"my ($f, $o, @a); @a = 2, 3, 4; :($f, $o, $) := @a; say "$f $o""#, "2 3\n"),
		PrintedCase(#"my ($f, $o); my $r = (:($f, $o) := (1, 2)); say $r.raku"#, ":($f, $o)\n"),
		PrintedCase(#"my $f = 5; my $old := $f; :($f) := (1,); say "$f $old""#, "1 5\n"),
		PrintedCase(#"my $f; :($f is copy) := (1,); $f = 9; say $f"#, "9\n"),
	]

	@Test("arrows and declarations bind with every feature of a signature", arguments: ParameterKindArrowProgramTests.cases)
	func accepted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"subset P of Int where * > 0; for 1, -2 -> P $x { say $x }"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$x'; expected P but got Int (-2)", printed: "1\n"),
		RaisedCase(#"subset P of Int where * > 0; for 1, 'a' -> P $x { }"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected P but got Str (\"a\")"),
		RaisedCase(#"for 1, -2 -> $x where * > 0 { say $x }"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$x'; expected anonymous constraint to be met but got Int (-2)", printed: "1\n"),
		RaisedCase(#"for 1, 'a' -> Int $x { }"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int but got Str (\"a\")"),
		RaisedCase(#"for 3 -> Any:U $x { }"#, "X::Parameter::InvalidConcreteness", "Parameter '$x' of routine '<anon>' must be a type object of type 'Any',\nnot an object instance of type 'Int'. Did you forget a 'multi'?"),
		RaisedCase(#"for 3 -> Int:U $x { }"#, "X::Parameter::InvalidConcreteness", "Parameter '$x' of routine '<anon>' must be a type object of type 'Int',\nnot an object instance of type 'Int'. Did you forget a 'multi'?"),
		RaisedCase(#"for Int -> Int:D $x { }"#, "X::Parameter::InvalidConcreteness", "Parameter '$x' of routine '<anon>' must be an object instance of type\n'Int', not a type object of type 'Int'. Did you forget a '.new'?"),
		RaisedCase(#"for 1, 2, 3 -> $a, $b { say $a }"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1", printed: "1\n"),
		RaisedCase(#"for 1, 2 -> :$x { }"#, "X::AdHoc", "Too many positionals passed; expected 0 arguments but got 1"),
		RaisedCase(#"given -3 -> Str $x { }"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Str but got Int (-3)"),
		RaisedCase(#"if 5 -> Str $x { }"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Str but got Int (5)"),
		RaisedCase(#"my ($x, $y where 5) := (3, 4)"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$y'; expected anonymous constraint to be met but got Int (4)"),
		RaisedCase(#"my ($x, $y) := (3, 4); $x = 5"#, "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RaisedCase(#"my ($f, $o); :($f, $o) := (1, 2); $f = 9"#, "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RaisedCase(#"my $f; :(Int $f) := ('a',)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$f'; expected Int but got Str (\"a\")"),
		RaisedCase(#"my Int ($x, $y) := (1, 'a')"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$y'; expected Int but got Str (\"a\")"),
	]

	@Test("arrows and declarations refuse like procedures", arguments: ParameterKindArrowProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: forms of loops, unpacking, bound elements, keyed sets and routine texts")
struct ParameterKindLaterRuleProgramTests {
	// The language takes these; this program does not, and has to say so.
	static let loopCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; my $n = 0; while $n++ < 2 -> $v where * > 0 { }"#, "X::NYI", nil),
		RaisedCase(#"say 'x'; until 1 -> $v where * > 0 { }"#, "X::NYI", nil),
		RaisedCase(#"say 'x'; repeat while False -> $v where * > 0 { }"#, "X::NYI", nil),
		RaisedCase(#"say 'x'; while 0 -> ::T $v { }"#, "X::NYI", nil),
		RaisedCase(#"say 'x'; until 1 -> ::T $v { }"#, "X::NYI", nil),
	]

	@Test("a condition or a type capture on the arrow of while and until is refused, not skipped", arguments: ParameterKindLaterRuleProgramTests.loopCases)
	func loop(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let captureCases: [PrintedCase] = [
		PrintedCase(#"sub h(::T $x, ::U :$y) { say T.raku, U.raku }; h(1, y => "a")"#, "IntStr\n"),
	]

	@Test("a type capture on a named parameter", arguments: ParameterKindLaterRuleProgramTests.captureCases)
	func capture(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let boundElementCases: [RaisedCase] = [
		RaisedCase(#"my %h; %h<a> := [1, 2]; %h<a> = 5"#, "X::AdHoc", "Cannot assign to an immutable value"),
		RaisedCase(#"my %h; %h<a> := 1; %h<a> = 5"#, "X::AdHoc", "Cannot assign to an immutable value"),
	]

	@Test("an element of a hash bound to a value cannot be assigned", arguments: ParameterKindLaterRuleProgramTests.boundElementCases)
	func boundElement(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let accessorCases: [PrintedCase] = [
		PrintedCase(#"my $n = 0; class Q { has $.p = 1; method p { $n++; 3 } }; sub f((:$p)) { say $p }; f(Q.new); say $n"#, "3\n1\n"),
	]

	@Test("unpacking an object asks an accessor once", arguments: ParameterKindLaterRuleProgramTests.accessorCases)
	func accessor(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let keyedSetCases: [PrintedCase] = [
		PrintedCase(#"my $b = Bag[Int()].new('1', '1'); say $b{'1'}; say $b{'1'}:exists; say $b{'2'}:exists"#, "2\nTrue\nFalse\n"),
		PrintedCase(#"my $b = BagHash[Int()].new('1', '1'); say $b{'1'}:delete; say $b{'1'}:exists"#, "2\nFalse\n"),
		PrintedCase(#"my $s = SetHash[Int()].new('1'); say $s{'1'}:delete; say $s{'1'}:exists"#, "True\nFalse\n"),
	]

	@Test("a set keyed by a coercion type takes a string as the key", arguments: ParameterKindLaterRuleProgramTests.keyedSetCases)
	func keyedSet(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let textCases: [PrintedCase] = [
		PrintedCase(#"sub f(--> Int) { 1 }; say &f.raku.subst(/\d+/, 'N')"#, "sub f ( --> Int) { #`(Sub+{Callable[Int]}|N) ... }\n"),
		PrintedCase(#"say (-> () --> Str:D {}).of =:= Str:D"#, "True\n"),
	]

	@Test("the text of a routine and the return type of an arrow", arguments: ParameterKindLaterRuleProgramTests.textCases)
	func text(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: further behaviour that signatures rest on")
struct ParameterKindFurtherRuleProgramTests {
	static let captureCases: [PrintedCase] = [
		PrintedCase(#"sub r(::T \t, $v --> T:D()) { $v }; my $x = r(Int, "12"); say $x; say $x.^name"#, "12\nInt\n"),
		PrintedCase(#"sub t3(::T $v, &fn:(T)) { fn($v) }; sub d(Int $v) { $v*2 }; say t3(12, &d)"#, "24\n"),
		PrintedCase(#"say :(::T T $a, T $b).params.elems"#, "2\n"),
	]

	@Test("a captured type in a coercion, a code signature and a literal", arguments: ParameterKindFurtherRuleProgramTests.captureCases)
	func capture(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let sinkCases: [PrintedCase] = [
		PrintedCase(#"my $g = False; 1, { $g = True; last } ... *; say $g"#, "True\n"),
	]

	@Test("a sequence nobody reads is run", arguments: ParameterKindFurtherRuleProgramTests.sinkCases)
	func sunkSequence(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let stubCases: [PrintedCase] = [
		PrintedCase(#"sub f { ... }; my $r = f(); say $r.^name; say $r.exception.^name"#, "Failure\nX::StubCode\n"),
	]

	@Test("the stub of dots gives a Failure", arguments: ParameterKindFurtherRuleProgramTests.stubCases)
	func failingStub(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let throwingStubCases: [RaisedCase] = [
		RaisedCase(#"sub f { !!! }; f()"#, "X::StubCode", "Stub code executed"),
	]

	@Test("the stub of exclamation marks throws", arguments: ParameterKindFurtherRuleProgramTests.throwingStubCases)
	func throwingStub(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let containerCases: [PrintedCase] = [
		PrintedCase(#"my %s := SetHash.^parameterize(Int()).new; %s{42} = 1; say %s{"42"}"#, "True\n"),
		PrintedCase(#"my %b := BagHash[Int()].new("1", "1"); %b.remove("1"); say %b{1}"#, "1\n"),
		// A class of the program keeps the methods it writes itself, and
		// one that writes none has its keys coerced.
		PrintedCase(#"class My is BagHash { method AT-KEY($k) { "own $k" } }; say My.^parameterize(Str).new("a")<a>"#, "own a\n"),
		PrintedCase(#"class My is BagHash { }; say My.^parameterize(Int()).new("1"){"1"}"#, "1\n"),
	]

	@Test("a set whose keys are coerced", arguments: ParameterKindFurtherRuleProgramTests.containerCases)
	func containers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let callCases: [PrintedCase] = [
		PrintedCase(#"my $n = 0; for 1, 2 { my &r = &redo; r() if ++$n == 1; print $_ }"#, "12"),
		PrintedCase(#"sub f(**@a) { @a.elems }; my @x = 1; my @y = 2; say f(@x; @y)"#, "2\n"),
		PrintedCase(#"sub f(**@a) { @a.raku }; say f(1, 2; 3)"#, "[(1, 2), (3,)]\n"),
	]

	@Test("redo through a variable and lists between semicolons", arguments: ParameterKindFurtherRuleProgramTests.callCases)
	func calls(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let numberCases: [PrintedCase] = [
		PrintedCase(#"try { '1'.atan2(Mu).sink; CATCH { default { say .^name; say .message.contains('$y') } } }"#, "X::TypeCheck::Binding::Parameter\nTrue\n"),
		PrintedCase(#"try { sin(Failure).sink; CATCH { default { say .^name } } }"#, "X::Parameter::InvalidConcreteness\n"),
	]

	@Test("a type object that a numeric routine refuses", arguments: ParameterKindFurtherRuleProgramTests.numberCases)
	func numbers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unpackingCases: [RaisedCase] = [
		RaisedCase(#"for (5, 6) -> @a ($x, $y) { }"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '@a'; expected Positional but got Int (5)"),
	]

	@Test("an arrow with a sigil before a sub-signature asks for that sigil", arguments: ParameterKindFurtherRuleProgramTests.unpackingCases)
	func unpacking(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: the containers of the slurpy hash and of Map")
struct ParameterKindHashContainerProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f(*%h) { say %h.raku }; f(a => [1, 2]); my $x = [1, 2]; f(a => $x)"#, "{:a([1, 2])}\n{:a($[1, 2])}\n"),
		PrintedCase(#"sub f(*%h) { say %h<a>.VAR.^name }; f(a => [1, 2]); f(a => 5); my $x = 5; f(a => $x)"#, "Array\nInt\nScalar\n"),
		PrintedCase(#"sub f(*%h) { my $n = 0; $n++ for %h<a>; say $n }; f(a => [1, 2]); my $x = [1, 2]; f(a => $x)"#, "2\n1\n"),
		PrintedCase(#"sub f(*%h) { say %h<a>.VAR.^name, " ", %h<b>.VAR.^name }; my $x = 1; f(a => 1, b => $x)"#, "Int Scalar\n"),
		PrintedCase(#"sub f(*%h) { %h<a> = 9 }; my $x = 5; f(a => $x); say $x"#, "9\n"),
		PrintedCase(#"sub f(*%h) { %h<a>++ }; my %g = a => 1; f(|%g); say %g<a>"#, "2\n"),
		PrintedCase(#"sub f(*%h) { $_ = 7 for %h.values }; my $x = 5; f(a => $x); say $x"#, "7\n"),
		PrintedCase(#"sub f(*%h) { %h<a>[0] = 9 }; my @a = 1, 2; f(:@a); say @a"#, "[9 2]\n"),
		PrintedCase(#"sub f(*%h) { %h<new> = 9; say %h.raku }; f(a => 5)"#, "{:a(5), :new(9)}\n"),
		PrintedCase(#"sub f(*%h) { %h<a>:delete; %h<a> = 3; say %h.raku }; f(a => 5)"#, "{:a(3)}\n"),
		PrintedCase(#"sub f(*%h) { %h = b => 2; %h<b> = 4; say %h.raku }; f(a => 1)"#, "{:b(4)}\n"),
		PrintedCase(#"sub f(*%h) { %h<a> := 9 }; my $x = 5; f(a => $x); say $x"#, "5\n"),
		PrintedCase(#"sub f(*%h) { g(|%h) }; sub g(*%k) { say %k.raku }; f(a => [1, 2])"#, "{:a([1, 2])}\n"),
		PrintedCase(#"sub f { say %_.raku }; f(a => [1, 2])"#, "{:a([1, 2])}\n"),
	]

	@Test("a value arrives in the slurpy hash as it was passed", arguments: ParameterKindHashContainerProgramTests.cases)
	func asPassed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	private static let immutable = "Cannot assign to an immutable value"

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(*%h) { %h<a> = 9 }; f(a => 5)"#, "X::AdHoc", immutable),
		RaisedCase(#"sub f(*%h) { %h<a> = 9 }; f(a => [1, 2])"#, "X::AdHoc", immutable),
		RaisedCase(#"sub f { %_<a> = 9 }; f(a => 1)"#, "X::AdHoc", immutable),
		RaisedCase(#"class C { method m(*%h) { %h<a> = 9 } }; C.m(a => 1)"#, "X::AdHoc", immutable),
		RaisedCase(#"multi m(*%h) { %h<a> = 9 }; m(a => 1)"#, "X::AdHoc", immutable),
		RaisedCase(#"sub f(*%h) { %h<a> = 9 }; f(|Map.new((a => 1)))"#, "X::AdHoc", immutable),
		RaisedCase(#"sub f(*%h) { %h<a> += 1 }; f(a => 1)"#, "X::Assignment::RO", "Cannot modify an immutable Int (1)"),
		RaisedCase(#"sub f(*%h) { %h<a>++ }; f(a => 1)"#, "X::Multi::NoMatch", nil),
	]

	@Test("a bare value in the slurpy hash cannot be assigned", arguments: ParameterKindHashContainerProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let mapCases: [PrintedCase] = [
		PrintedCase(#"my $x = 5; my $m = Map.new((a => $x)); $m<a> = 7; say $x"#, "7\n"),
		PrintedCase(#"my $x = 5; my $m = Map.new((a => $x)); $x = 6; say $m<a>"#, "6\n"),
		PrintedCase(#"my $x = 5; my $m = Map.new((:$x)); $m<x> = 7; say $x"#, "7\n"),
		PrintedCase(#"my %h = a => 1; my $m = Map.new(%h); $m<a> = 7; say %h<a>"#, "7\n"),
		PrintedCase(#"my $x = 5; my %m is Map = a => $x; %m<a> = 7; say $x"#, "7\n"),
		PrintedCase(#"my $x = [1, 2]; my $m = Map.new((a => $x)); say $m.raku"#, "$(Map.new((:a($[1, 2]))))\n"),
		PrintedCase(#"my $x = 5; my $m = Map.new('a', $x); $m<a> = 7; say $x; say $m<a>"#, "5\n7\n"),
		PrintedCase(#"class M { has %.h is Map }; my $x = 5; my $o = M.new(h => (a => $x)); $o.h<a> = 7; say $x"#, "7\n"),
		PrintedCase(#"class M { has %.h is Map }; say M.new.h.raku"#, "Map.new\n"),
	]

	@Test("a Map keeps the containers it is given", arguments: ParameterKindHashContainerProgramTests.mapCases)
	func map(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let mapRefusedCases: [RaisedCase] = [
		RaisedCase(#"my $m = Map.new((a => 5)); $m<a> = 7"#, "X::AdHoc", "Cannot change key 'a' in an immutable Map"),
		RaisedCase(#"my %h = a => 1; my $m = %h.Map; $m<a> = 7"#, "X::AdHoc", "Cannot change key 'a' in an immutable Map"),
		RaisedCase(#"my %m is Map = a => 5; %m<b> = 7"#, "X::AdHoc", "Cannot add key 'b' to an immutable Map"),
		RaisedCase(#"my %m is Map = a => 5; %m = b => 7"#, "X::Assignment::RO", "Cannot modify an immutable Map (Map.new((a => 5)))"),
	]

	@Test("a bare value of a Map cannot be assigned", arguments: ParameterKindHashContainerProgramTests.mapRefusedCases)
	func mapRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: errors of parameter declarations")
struct ParameterKindDeclarationErrorProgramTests {
	private static func after(_ parameter: String, _ kind: String, what: String = "required") -> String {
		"Cannot put \(what) parameter \(parameter) after \(kind) parameters"
	}

	static let orderCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f($a?, $b) { }"#, "X::Parameter::WrongOrder", after("$b", "optional")),
		RaisedCase(#"say 'x'; sub f(*@a, $b) { }"#, "X::Parameter::WrongOrder", after("$b", "variadic")),
		RaisedCase(#"say 'x'; sub f(*@a, $b?) { }"#, "X::Parameter::WrongOrder", after("$b", "variadic", what: "optional positional")),
		RaisedCase(#"say 'x'; sub f(:$a, $b) { }"#, "X::Parameter::WrongOrder", after("$b", "named")),
		RaisedCase(#"say 'x'; sub f(|c, $a) { }"#, "X::Parameter::WrongOrder", after("$a", "variadic")),
		RaisedCase(#"say 'x'; -> $a = 1, $b { }"#, "X::Parameter::WrongOrder", after("$b", "optional")),
	]

	@Test("parameters in the wrong order", arguments: ParameterKindDeclarationErrorProgramTests.orderCases)
	func order(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let legalCases: [PrintedCase] = [
		PrintedCase(#"sub f(*@a, *@b) { }; sub g(|c, |d) { }; sub h($a? = 1) { }; sub i($a,) { }; sub j($, $) { }; say 1"#, "1\n"),
		PrintedCase(#"sub f(|c, *@a) { }; sub g(|c, :$a) { }; sub h(:$a! is rw) { }; sub i($a is rw is copy) { }; say 1"#, "1\n"),
		PrintedCase(#"sub f(True $x) { }; sub g($a, @a) { }; say 1"#, "1\n"),
	]

	@Test("forms that look odd and are allowed", arguments: ParameterKindDeclarationErrorProgramTests.legalCases)
	func legal(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let defaultCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f(*@a = 1) { }"#, "X::Parameter::Default", "Cannot put default on slurpy parameter @a"),
		RaisedCase(#"say 'x'; sub f(*%h = 1) { }"#, "X::Parameter::Default", "Cannot put default on slurpy parameter %h"),
		RaisedCase(#"say 'x'; sub f(|c = 1) { }"#, "X::Parameter::Default", "Cannot put default on slurpy parameter c"),
		RaisedCase(#"say 'x'; sub f($a = 1 is copy) { }"#, "X::Parameter::AfterDefault", "The trait 'is copy' came after the default value. Did you mean: ...is\ncopy = 1 ?"),
		RaisedCase(#"say 'x'; sub f($a = 1 where 5) { }"#, "X::Parameter::AfterDefault", "The post constraint 'where 5' came after the default value. Did you\nmean: ...where 5 = 1 ?"),
	]

	@Test("a default where it cannot be", arguments: ParameterKindDeclarationErrorProgramTests.defaultCases)
	func defaultPlace(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let typeCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f(Int Str $a) { }"#, "X::Parameter::MultipleTypeConstraints", "Parameter $a may only have one prefix type constraint"),
		RaisedCase(#"say 'x'; sub f(Foo $a) { }"#, "X::Parameter::InvalidType", "Invalid typename 'Foo' in parameter declaration."),
		RaisedCase(#"say 'x'; sub f(Itn $a) { }"#, "X::Parameter::InvalidType", "Invalid typename 'Itn' in parameter declaration. Did you mean 'Int'?"),
		RaisedCase(#"say 'x'; sub f(a) { }"#, "X::Parameter::InvalidType", "Invalid typename 'a' in parameter declaration."),
		RaisedCase(#"say 'x'; module MM { }; sub f(MM $a) { }"#, "X::Parameter::BadType", "Module 'MM' is insufficiently type-like to qualify a parameter. Did you\nmean 'class'?"),
		RaisedCase(#"say 'x'; sub f(Int *@a) { }"#, "X::Parameter::TypedSlurpy", "Slurpy positional parameters with type constraints are not supported"),
		RaisedCase(#"say 'x'; sub f(Int *%h) { }"#, "X::Parameter::TypedSlurpy", "Slurpy named parameters with type constraints are not supported"),
		RaisedCase(#"say 'x'; sub f(Int:foo $a) { }"#, "X::InvalidTypeSmiley", "Invalid type smiley ':foo' used, only ':D', ':U' and ':_' are allowed"),
	]

	@Test("a type that cannot be written there", arguments: ParameterKindDeclarationErrorProgramTests.typeCases)
	func type(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let traitCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f($a is foo) { }"#, "X::Comp::Trait::Unknown", "Can't use unknown trait 'is' -> 'foo' in a parameter declaration."),
		RaisedCase(#"say 'x'; sub f($a? is rw) { }"#, "X::Trait::Invalid", "Cannot use 'is rw' on optional parameter '$a'."),
		RaisedCase(#"say 'x'; sub f(:$a is rw) { }"#, "X::Trait::Invalid", "Cannot use 'is rw' on optional parameter '$a'."),
		RaisedCase(#"say 'x'; sub f(@a is rw) { }"#, "X::AdHoc", "For parameter '@a', '@' sigil containers don't need 'is rw' to be writable\nCan only use 'is rw' on a scalar ('$' sigil) parameter, not '@a'"),
		RaisedCase(#"say 'x'; sub f(*%h is rw) { }"#, "X::AdHoc", "For parameter '%h', '%' sigil containers don't need 'is rw' to be writable\nCan only use 'is rw' on a scalar ('$' sigil) parameter, not '%h'"),
		RaisedCase(#"say 'x'; sub f(\a is rw) { }"#, "X::AdHoc", "Can only use 'is rw' on a scalar ('$' sigil) parameter, not 'a'"),
		RaisedCase(#"say 'x'; sub f(&a is rw) { }"#, "X::AdHoc", "Can only use 'is rw' on a scalar ('$' sigil) parameter, not '&a'"),
	]

	@Test("a trait that cannot be on a parameter", arguments: ParameterKindDeclarationErrorProgramTests.traitCases)
	func trait(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let nameCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f(:$a, :@a) { }"#, "X::Signature::NameClash", "Name a used for more than one named parameter"),
		RaisedCase(#"say 'x'; sub f(:x(:$x)) { }"#, "X::Signature::NameClash", "Name x used for more than one named parameter"),
		RaisedCase(#"say 'x'; sub f($a, $a) { }"#, "X::Redeclaration", "Redeclaration of symbol '$a'."),
		RaisedCase(#"say 'x'; sub f(\a, \a) { }"#, "X::Redeclaration", "Redeclaration of symbol 'a'."),
		RaisedCase(#"say 'x'; :($a, $a)"#, "X::Redeclaration", "Redeclaration of symbol '$a'."),
		RaisedCase(#"say 'x'; sub f($?a) { }"#, "X::Parameter::Twigil", "Parameters with a '?' twigil, like '$?a', are not allowed in\nsignatures."),
		RaisedCase(#"say 'x'; sub f($~a) { }"#, "X::Parameter::Twigil", "Parameters with a '~' twigil, like '$~a', are not allowed in\nsignatures."),
	]

	@Test("a name that cannot be used", arguments: ParameterKindDeclarationErrorProgramTests.nameCases)
	func name(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let invocantCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f($a:) { }"#, "X::Syntax::Signature::InvocantNotAllowed", "Can only use the : invocant marker in the signature for a method"),
		RaisedCase(#"say 'x'; -> $a: { }"#, "X::Syntax::Signature::InvocantNotAllowed", "Can only use the : invocant marker in the signature for a method"),
		RaisedCase(#"say 'x'; method ($a, $b: $c) { }"#, "X::Syntax::Signature::InvocantMarker", "Can only use : as invocant marker in a signature after the first parameter"),
		RaisedCase(#"class K { method m(K:U: ) { } }; K.new.m"#, "X::Parameter::InvalidConcreteness", "Invocant of method 'm' must be a type object of type 'K', not an object\ninstance of type 'K'. Did you forget a 'multi'?"),
		RaisedCase(#"class K { method m(K:D: ) { } }; K.m"#, "X::Parameter::InvalidConcreteness", "Invocant of method 'm' must be an object instance of type 'K', not a\ntype object of type 'K'. Did you forget a '.new'?"),
	]

	@Test("the invocant marker and the invocant type", arguments: ParameterKindDeclarationErrorProgramTests.invocantCases)
	func invocant(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let malformedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f($a $b) { }"#, "X::Syntax::Malformed", "Malformed parameter"),
		RaisedCase(#"say 'x'; sub f(*@a?) { }"#, "X::Syntax::Malformed", "Malformed parameter"),
		RaisedCase(#"say 'x'; sub f(Int|Str $x) { }"#, "X::Syntax::Malformed", "Malformed parameter"),
		RaisedCase(#"say 'x'; sub f($a-) { }"#, "X::Syntax::Malformed", "Malformed parameter"),
		RaisedCase(#"say 'x'; sub f(,) { }"#, "X::Syntax::Missing", "Missing block"),
		RaisedCase(#"say 'x'; sub f(*a) { }"#, "X::Syntax::Missing", "Missing block"),
		RaisedCase(#"say 'x'; sub f(($a) { }"#, "X::Syntax::Missing", "Missing block"),
	]

	@Test("a parameter that cannot be read", arguments: ParameterKindDeclarationErrorProgramTests.malformedCases)
	func malformed(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let warningCases: [PrintedCase] = [
		PrintedCase(#"sub f(True) { 'got' }; say f(False)"#, "Literal values in signatures are smartmatched against and smartmatch with `True` will always succeed. Use the `where` clause instead."),
		PrintedCase(#"sub f(False) { 'got' }; say 'got'"#, "Literal values in signatures are smartmatched against and smartmatch with `False` will always fail. Use the `where` clause instead."),
	]

	@Test("a Bool literal in a signature warns on the error output", arguments: ParameterKindDeclarationErrorProgramTests.warningCases)
	func warning(_ testCase: PrintedCase) throws {
		let host = try CollectedInterpreter()
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "got\n")
		#expect(host.errors.text.contains(testCase.printed), "\(host.errors.text.debugDescription)")
	}
}
