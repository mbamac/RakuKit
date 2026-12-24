// Choosing a candidate of a multi: `is default`, conditions in the order of
// declaration, literals, `;;`, type captures, element and return types, native
// parameters, lexical scopes, built-in routines, `proto` and introspection.
//
// Expected values come from running the language; where `.multi` and
// `.is_dispatcher` are always a Bool and the return type of a proto is always
// checked, the program follows its own rule.

import RakuKit
import Testing

@Suite("Programs: rules of multi dispatch")
struct MultiRuleProgramTests {
	static let defaultCases: [PrintedCase] = [
		PrintedCase(#"multi f(Int $x) { 1 }; multi f(Int $y) is default { 2 }; say f(1)"#, "2\n"),
		PrintedCase(#"multi f(Int $x, Any $y) is default { 1 }; multi f(Any $x, Int $y) { 2 }; say f(1, 1)"#, "1\n"),
		// `is default` does not beat a narrower type.
		PrintedCase(#"multi f($x) is default { "def" }; multi f(Int $x) { "int" }; say f(1)"#, "int\n"),
		// Among candidates with conditions the first declared one wins.
		PrintedCase(#"multi f(Int $x where * > 0) { "w1" }; multi f(Int $x where * > 0) is default { "w2" }; say f(1)"#, "w1\n"),
		PrintedCase(#"multi f(Int $x) is default { "p" }; multi f(Int $x where * > 0) { "w" }; say f(1)"#, "w\n"),
		PrintedCase(#"multi f($x) { "one" }; multi f($x, $y?) { "opt" }; say f(1), " ", f(1, 2)"#, "one opt\n"),
		PrintedCase(#"multi f($x) { "one" }; multi f(*@x) { "slurpy" }; say f(1), " ", f(1, 2), " ", f()"#, "one slurpy slurpy\n"),
		PrintedCase(#"multi f($x) { "one" }; multi f(|c) { "cap" }; say f(1), " ", f(1, 2)"#, "one cap\n"),
	]

	@Test("a default candidate and the arity break ties", arguments: MultiRuleProgramTests.defaultCases)
	func defaults(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let whereCases: [PrintedCase] = [
		PrintedCase(#"multi f(Int $x where * > 0) { "w1" }; multi f(Int $x where * > 0) { "w2" }; say f(1)"#, "w1\n"),
		PrintedCase(#"multi f(Int $x) { "p" }; multi f(Int $x where * > 0) { "w" }; say f(1), " ", f(-1)"#, "w p\n"),
		PrintedCase(#"my @l; multi f($x where { @l.push("a"); False }) { 1 }; multi f($x where { @l.push("b"); True }) { 2 }; multi f($x where { @l.push("c"); True }) { 3 }; f(1); f(1); say @l"#, "[a b a b]\n"),
		PrintedCase(#"subset Ev of Int where * %% 2; multi f(Ev $x) { "even" }; multi f(Int $x) { "int" }; say f(2), " ", f(3)"#, "even int\n"),
		PrintedCase(#"multi f("a") { "a" }; multi f(Str $x) { "str" }; say f("a"), " ", f("b")"#, "a str\n"),
		PrintedCase(#"multi f(0) { "zero" }; multi f(Int $x) { "int" }; say f(0), " ", f(1), " ", f(0)"#, "zero int zero\n"),
	]

	@Test("conditions and literals are tried in the order of declaration", arguments: MultiRuleProgramTests.whereCases)
	func conditions(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let namedCases: [PrintedCase] = [
		PrintedCase(#"multi f(Int $x) { "pos" }; multi f(Int $x, :$n) { "n" }; say f(1), " ", f(1, :n)"#, "n n\n"),
		PrintedCase(#"multi f(Int $x) { "pos" }; multi f(Int $x, :$n!) { "n!" }; say f(1), " ", f(1, :n)"#, "pos n!\n"),
		PrintedCase(#"multi f(Int $x, :$a!) { "a" }; multi f(Int $x, :$b!) { "b" }; say f(1, :a), " ", f(1, :b)"#, "a b\n"),
		PrintedCase(#"multi f(:$a!, *%) { "a" }; multi f(:$b!, *%) { "b" }; say f(:a, :b)"#, "a\n"),
		PrintedCase(#"multi f(Int $x, :$a) { "a" }; multi f(Int $x, :$b) { "b" }; say f(1), " ", f(1, :b)"#, "a b\n"),
		PrintedCase(#"multi f(*%h) { "h" }; multi f(:$a) { "a" }; say f(:a), " ", f(:z), " ", f()"#, "a h a\n"),
	]

	@Test("required and optional named parameters", arguments: MultiRuleProgramTests.namedCases)
	func named(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeCases: [PrintedCase] = [
		PrintedCase(#"multi f(Int:D $x) { "D" }; multi f(Int:U $x) { "U" }; say f(1), " ", f(Int)"#, "D U\n"),
		PrintedCase(#"multi f(Int:D $x) { "D" }; multi f(Any $x) { "Any" }; say f(1), " ", f(Int)"#, "D Any\n"),
		PrintedCase(#"multi f(::T $x, T $y) { "same" }; multi f($x, $y) { "any" }; say f(1, 2), " ", f(1, "a")"#, "same any\n"),
		PrintedCase(#"multi f(Int $x; Int $y) { "ii" }; say f(1, 2)"#, "ii\n"),
		PrintedCase(#"multi f(Int $x;; Int $y) { "a" }; multi f(Str $x;; Int $y) { "b" }; say f(1, 2), " ", f("q", 2)"#, "a b\n"),
		PrintedCase(#"multi f(Int @a) { "Int@" }; multi f(Str @a) { "Str@" }; multi f(@a) { "@" }; my Int @i; my Str @s; my Cool @c; say f(@i), " ", f(@s), " ", f(@c), " ", f([]), " ", f(Array[Int].new)"#, "Int@ Str@ @ @ Int@\n"),
		// The same call again, so that a remembered choice is exercised.
		PrintedCase(#"multi f(Int @a) { "Int@" }; multi f(Str @a) { "Str@" }; my Int @i = 1; my Str @s = "a"; for 1..3 { print f(@i), f(@s), " " }; say ''"#, "Int@Str@ Int@Str@ Int@Str@ \n"),
		PrintedCase(#"multi f(Cool @a) { "Cool@" }; multi f(@a) { "@" }; my Int @i; say f(@i)"#, "Cool@\n"),
		PrintedCase(#"multi f(Int %h) { "Int%" }; multi f(%h) { "%" }; my Int %i; say f(%i), " ", f(%(a => 1)), " ", f({}), " ", f((a => 1))"#, "Int% % % %\n"),
		PrintedCase(#"multi f(int @a) { "int@" }; multi f(Int @a) { "Int@" }; multi f(@a) { "@" }; my int @n = 1, 2; my Int @o = 1, 2; say f(@n), " ", f(@o), " ", f([1, 2]), " ", f((1, 2))"#, "int@ Int@ @ @\n"),
		PrintedCase(#"multi f(Int &c) { "Int&" }; multi f(&c) { "&" }; sub i(--> Int) { 1 }; sub s(--> Str) { "" }; sub n { }; say f(&i), " ", f(&s), " ", f(&n)"#, "Int& & &\n"),
		PrintedCase(#"multi f(Cool &c) { "Cool&" }; multi f(&c) { "&" }; sub i(--> Int) { 1 }; say f(&i)"#, "Cool&\n"),
		PrintedCase(#"multi f(Array[Int] $a) { "AI" }; multi f(Array $a) { "A" }; multi f(Positional $a) { "P" }; my Int @i; say f(@i), " ", f([1]), " ", f((1, 2))"#, "AI A P\n"),
		PrintedCase(#"multi f(Int() $x) { "c" }; multi f(Int $x) { "i" }; say f("3")"#, "c\n"),
		PrintedCase(#"multi f(True) { "t" }; multi f(Int $x) { "i" }; say f(1)"#, "i\n"),
	]

	@Test("types of elements, of code and definedness", arguments: MultiRuleProgramTests.typeCases)
	func types(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nativeCases: [PrintedCase] = [
		PrintedCase(#"multi f(int $x) { "int" }; multi f(Int $x) { "Int" }; my int $n = 1; my Int $o = 1; say f(1), " ", f($n), " ", f($o), " ", f(1 + 0), " ", f($n + 1)"#, "Int int Int Int int\n"),
		PrintedCase(#"multi f(int $x is rw) { "int rw" }; multi f(Int $x) { "Int" }; my int $n = 1; my $o = 1; say f(1), " ", f($n), " ", f($o)"#, "Int int rw Int\n"),
		PrintedCase(#"multi f(Int $x is rw) { "rw" }; multi f(Int $x) { "ro" }; my $o = 1; my Int $t = 1; constant c = 1; say f($o), " ", f($t), " ", f(1), " ", f(c), " ", f($o + 0)"#, "rw rw ro ro ro\n"),
		PrintedCase(#"multi f(uint $x) { "uint" }; multi f(int $x) { "int" }; my uint $n = 1; my int $m = 1; say f($n), " ", f($m)"#, "uint int\n"),
		PrintedCase(#"multi f(num $x) { "num" }; multi f(str $x) { "str" }; my num $n = 1e0; my str $s = "a"; say f($n), " ", f($s)"#, "num str\n"),
		PrintedCase(#"multi f(int $x) { "int" }; my int @a = 1, 2; say f(@a[0])"#, "int\n"),
		PrintedCase(#"multi f(Int $x) { "Int" }; multi f(Any $x) { "Any" }; my int $n = 1; my num $m = 1e0; say f($n), " ", f($m)"#, "Int Any\n"),
		PrintedCase(#"class A { multi method m(int $x) { "int" }; multi method m(Int $x) { "Int" } }; my int $n = 1; say A.m($n), " ", A.m(1)"#, "int Int\n"),
		PrintedCase(#"sub f(int $x) { "int" }; my $o = 1; say f($o)"#, "int\n"),
	]

	@Test("native parameters take only native arguments", arguments: MultiRuleProgramTests.nativeCases)
	func natives(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let scopeCases: [PrintedCase] = [
		PrintedCase(#"multi f(Int $x) { "outer int" }; { my multi f(Any $x) { "inner any" }; say f(1) }"#, "outer int\n"),
		PrintedCase(#"multi f(Int $x) { "outer int" }; { my multi f(Str $x) { "inner" }; say f(1), " ", f("a"), " ", &f.candidates.elems }"#, "outer int inner 2\n"),
		PrintedCase(#"multi f(Int $x) { "outer" }; { sub f($x) { "only" }; say f(1) }"#, "only\n"),
		PrintedCase(#"sub f($x) { "only" }; { multi f(Int $x) { "inner" }; say f(1) }"#, "inner\n"),
		PrintedCase(#"{ say f(1) }; multi f(Int $x) { "later" }"#, "later\n"),
		PrintedCase(#"multi f(Int $x) { "outer int" }; sub g { f(1) }; { my multi f(Int $x) is default { "inner" }; say f(1), " ", g() }"#, "inner outer int\n"),
	]

	@Test("an inner multi adds to the outer ones", arguments: MultiRuleProgramTests.scopeCases)
	func scopes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let coercionCases: [PrintedCase] = [
		PrintedCase(#"multi m(Int(Str) $x) { "is" }; multi m(Rat $x) { "r" }; say m("5"), " ", m(5), " ", m(5.5)"#, "is is r\n"),
		PrintedCase(#"multi m(Int(Str) $x) { "is" }; multi m(Any $x) { "a" }; say m("5"), " ", m(5), " ", m(5.5)"#, "is is a\n"),
		PrintedCase(#"multi m(Int(Str) $x) { "is " ~ $x.^name }; multi m(Rat $x) { "r" }; say m("5")"#, "is Int\n"),
		PrintedCase(#"multi m(Int(Str) $x) { "is" }; multi m(Int $x) { "i" }; my $v = 5; say m("5"); try m($v); say $!.^name"#, "is\nX::Multi::Ambiguous\n"),
		PrintedCase(#"multi m(Int(Str) $x) { "is" }; multi m(Str $x) { "s" }; my $v = "5"; say m(5); try m($v); say $!.^name"#, "is\nX::Multi::Ambiguous\n"),
		PrintedCase(#"multi m(Int(Str) $x) { "is" }; multi m(Int $x) { "i" }; my $v = 5.5; try m($v); say $!.^name"#, "X::Multi::NoMatch\n"),
		PrintedCase(#"multi m(Int(Str) $x) { "is" }; multi m(Str $x) { "s" }; my $v = 5.5; try m($v); say $!.^name"#, "X::Multi::NoMatch\n"),
	]

	@Test("a coercion beside the types it takes and gives", arguments: MultiRuleProgramTests.coercionCases)
	func coercions(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nativeElementCases: [PrintedCase] = [
		PrintedCase(#"sub f($x is rw) { $x = 9 }; my int @a = 1, 2; f(@a[0]); say @a"#, "[9 2]\n"),
		PrintedCase(#"sub f($x is raw) { $x = 9 }; my int @a = 1, 2; f(@a[0]); say @a"#, "[9 2]\n"),
		PrintedCase(#"sub f(\x) { x = 9 }; my int @a = 1, 2; f(@a[0]); say @a"#, "[9 2]\n"),
		PrintedCase(#"sub f($x is rw) { $x++ }; my int @a = 1, 2; f(@a[1]); say @a"#, "[1 3]\n"),
		PrintedCase(#"multi f(int $x is rw) { $x = 9 }; my int @a = 1, 2; f(@a[0]); say @a"#, "[9 2]\n"),
		PrintedCase(#"multi f($x is raw) { $x = 9 }; my int @a = 1, 2; f(@a[0]); say @a"#, "[9 2]\n"),
		PrintedCase(#"multi f(\x) { x = 9 }; my int @a = 1, 2; f(@a[0]); say @a"#, "[9 2]\n"),
		PrintedCase(#"multi f(Int $x is rw) { $x = 9; "rw" }; multi f(Int $x) { "ro" }; my int @a = 1, 2; say f(@a[0]); say @a"#, "rw\n[9 2]\n"),
	]

	@Test("an element of a native array is written through the parameter", arguments: MultiRuleProgramTests.nativeElementCases)
	func nativeElements(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let hidingCases: [PrintedCase] = [
		// A proto of an inner block hides the multis around it.
		PrintedCase(#"multi f(Int $x) { "outer" }; { proto f($) {*}; multi f(Any $x) { "inner" }; say f(1) }; say f(1)"#, "inner\nouter\n"),
		PrintedCase(#"multi f(Int $x) { "outer" }; { proto f($) {*}; multi f(Str $x) { "inner" }; my $v = 1; try { f($v) }; say $!.^name }"#, "X::Multi::NoMatch\n"),
		// A type object of `Cool` may still be a number at run time.
		PrintedCase(#"try { exp(Cool); CATCH { default { say .^name } } }"#, "X::Multi::NoMatch\n"),
	]

	@Test("an inner proto, and a call that can only fail when it runs", arguments: MultiRuleProgramTests.hidingCases)
	func hiding(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let builtinCases: [PrintedCase] = [
		PrintedCase(#"multi sub sin(Str $x) { "own $x" }; say sin("a"), " ", sin(0).raku"#, "own a 0e0\n"),
		PrintedCase(#"multi sub sin(Int $x) { "own $x" }; say sin(1), " ", sin(0e0).raku"#, "own 1 0e0\n"),
		PrintedCase(#"multi sub sin(Int:D $x) { "own $x" }; say sin(1), " ", sin(0e0).raku"#, "own 1 0e0\n"),
		PrintedCase(#"multi sub atan2(Int:D $x) { "own $x" }; say atan2(1), " ", atan2(1e0).raku"#, "own 1 0.7853981633974483e0\n"),
		PrintedCase(#"multi sub exp(Str $x) { "own $x" }; say exp("a"), " ", exp(0).raku"#, "own a 1e0\n"),
		PrintedCase(#"multi sub abs(Str $x) { "own $x" }; say abs("a"), " ", abs(-3)"#, "own a 3\n"),
		PrintedCase(#"multi sub uc(Int $x) { "own $x" }; say uc(3), " ", uc("a")"#, "own 3 A\n"),
		PrintedCase(#"multi sub elems(Int $x) { "own $x" }; say elems(3), " ", elems([1, 2])"#, "own 3 2\n"),
		PrintedCase(#"multi sub max(Str $a) { "own" }; say max("a"), " ", max(1, 2)"#, "own 2\n"),
		PrintedCase(#"multi max(Int $a, Int $b, Int $c) { 9 }; say max(1, 2, 3); say max(1, 5)"#, "9\n5\n"),
		PrintedCase(#"multi sub substr(Int $a) { "own" }; say substr(5), " ", substr("abc", 1)"#, "own bc\n"),
		PrintedCase(#"multi sub join(Int $a, Int $b) { "own" }; say join(1, 2), " ", join(",", 1, 2)"#, "own 1,2\n"),
		PrintedCase(#"multi sub infix:<+>(Str $a, Str $b) { "$a+$b" }; say "a" + "b", " ", 1 + 2"#, "a+b 3\n"),
		PrintedCase(#"class V { }; multi sub infix:<+>(V $a, V $b) { "VV" }; say V.new + V.new, " ", 1 + 2, " ", [+](V.new, V.new)"#, "VV 3 VV\n"),
		PrintedCase(#"sub sin($x) { "own $x" }; say sin("a"), " ", sin(0)"#, "own a own 0\n"),
		PrintedCase(#"multi sub sin(Str $x) { "own $x" }; say 0.sin.raku, " ", "0".sin.raku"#, "0e0 0e0\n"),
		PrintedCase(#"{ multi sub sin(Str $x) { "own $x" } }; say sin(0).raku"#, "0e0\n"),
		PrintedCase(#"sub callframe($x) { "own" }; say callframe(1)"#, "own\n"),
		PrintedCase(#"multi sub callsame(Int $x) { "own" }; say callsame(1)"#, "own\n"),
	]

	@Test("a multi of the program joins a built-in routine", arguments: MultiRuleProgramTests.builtinCases)
	func builtins(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let protoCases: [PrintedCase] = [
		PrintedCase(#"proto f(|) { * }; multi f(Int $x) { "int" }; say f(1)"#, "int\n"),
		PrintedCase(#"proto f(|c) { "p{c.elems}" ~ {*} }; multi f(*@a) { "s@a[]" }; say f(1, 2)"#, "p2s1 2\n"),
		PrintedCase(#"proto f($x) { "[" ~ {*} ~ {*} ~ "]" }; multi f($x) { $x }; say f(7)"#, "[77]\n"),
		PrintedCase(#"my $n = 0; proto f($x) { my %seen; $n++; do { {*} } }; multi f($x) { $x + 1 }; say f(1), " ", f(2), " ", $n"#, "2 3 2\n"),
		PrintedCase(#"proto f($x) { state %cache; %cache{$x} //= {*} }; my $n = 0; multi f($x) { $n++; $x * 2 }; say f(2), " ", f(2), " ", f(3), " ", $n"#, "4 4 6 2\n"),
		PrintedCase(#"proto f($x) { 42 }; multi f($x) { 1 }; say f(0)"#, "42\n"),
		PrintedCase(#"proto f(Int $x) {*}; multi f($x) { "any" }; my $v = 1; say f($v)"#, "any\n"),
		PrintedCase(#"class A { proto method m($) {*}; multi method m(Int $x) { "int $x" }; multi method m(Str $x) { "str $x" } }; say A.m(1), " ", A.m("a")"#, "int 1 str a\n"),
		PrintedCase(#"class A { proto method m(|) { "<" ~ {*} ~ ">" }; multi method m(Int $x) { $x } }; say A.new.m(3)"#, "<3>\n"),
		PrintedCase(#"proto f(|) {*}; multi f(Int $x) { 1 }; say &f.candidates.elems, " ", &f.is_dispatcher, " ", &f.name"#, "1 True f\n"),
		PrintedCase(#"proto f(|) {*}; multi f(Int $x) { 1 }; say &f.multi.raku; sub g { }; say &g.multi.raku, " ", &g.is_dispatcher.raku; say &g.dispatcher.defined"#, "Bool::False\nBool::False Bool::False\nFalse\n"),
	]

	@Test("a proto with a body and {*}", arguments: MultiRuleProgramTests.protoCases)
	func proto(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let introspectionCases: [PrintedCase] = [
		PrintedCase(#"multi f(Int $x) { 1 }; multi f(Str $x) { 2 }; say &f.candidates.^name, " ", &f.candidates.map(*.signature.raku).join(" "), " ", &f.is_dispatcher, " ", &f.signature.raku"#, "List :(Int $x) :(Str $x) True :(|)\n"),
		PrintedCase(#"multi f(Int $x) { 1 }; multi f($x) { 2 }; multi f(Str $x) { 3 }; say &f.cando(\(1)).map(*.signature.raku).join(" "), "|", &f.cando(1).elems, "|", &f.cando(\("a", 2)).elems"#, ":(Int $x) :($x)|2|0\n"),
		PrintedCase(#"multi f(Int $x where * > 5) { 1 }; multi f($x) { 2 }; say &f.cando(\(1)).elems, " ", &f.cando(\(9)).elems"#, "1 2\n"),
		PrintedCase(#"sub f(Int $x) { 1 }; say &f.cando(\(1)).elems, " ", &f.cando(\("a")).elems, " ", &f.candidates.elems"#, "1 0 1\n"),
		PrintedCase(#"multi f(Int $x) { 1 }; my $c = &f.candidates[0]; say $c.multi, " ", $c.is_dispatcher, " ", $c.dispatcher === &f, " ", $c(3)"#, "True False True 1\n"),
		PrintedCase(#"my $m = multi sub f(Int $x) { 1 }; say $m.candidates.elems, " ", $m.is_dispatcher, " ", $m.multi"#, "1 False True\n"),
		PrintedCase(#"my &b = { 1 }; say &b.cando(\()).elems"#, "1\n"),
		PrintedCase(#"class A { multi method m(Int $x) { 1 }; multi method m(Str $x) { 2 } }; say A.^lookup("m").candidates.elems, " ", A.^lookup("m").cando(\(A, 1)).elems, " ", A.^lookup("m").is_dispatcher"#, "2 1 True\n"),
		PrintedCase(#"say &sin.candidates.elems > 1, " ", &sin.is_dispatcher"#, "True True\n"),
	]

	@Test("candidates, cando and the dispatcher", arguments: MultiRuleProgramTests.introspectionCases)
	func introspection(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let ambiguousCases: [RaisedCase] = [
		RaisedCase(#"multi f(Int $x) { 1 }; multi f(Int $y) { 2 }; f(1)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"multi f(Int $x) is default { 1 }; multi f(Int $y) is default { 2 }; f(1)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"multi f(Int $x, Any $y) { 1 }; multi f(Any $x, Int $y) { 2 }; f(1, 1)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"multi f(|c) { "cap" }; multi f(*@x) { "slurpy" }; f(1)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"multi f(Int $x) { "I" }; multi f(Int:D $x) { "D" }; f(1)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"multi f(Int:D $x) { "D" }; multi f(Int $x) { "I" }; multi f(Int:U $x) { "U" }; f(1)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"multi f(int8 $x) { "int8" }; multi f(int $x) { "int" }; my int8 $n = 1; f($n)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"multi f(\x) { "raw" }; multi f($x) { "ro" }; f(1)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"multi f(Int() $x) { "c" }; multi f(Int $x) { "i" }; f(3)"#, "X::Multi::Ambiguous", nil),
		RaisedCase(#"multi f(Int $x;; Int $y) { "a" }; multi f(Int $x;; Str $y) { "b" }; my $v = 1; f($v, "x")"#, "X::Multi::Ambiguous", nil),
	]

	@Test("candidates that tie are ambiguous", arguments: MultiRuleProgramTests.ambiguousCases)
	func ambiguous(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"multi f(Int $x) { 1 }; multi f(Str $x, :$n) { 2 }; my $a = 1.5; f($a)"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"multi f(int $x) { "int" }; my &g = &f; g(1)"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"multi f(num $x) { "num" }; multi f(Int $x) { "Int" }; my &g = &f; g(1e0)"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"multi f(Int $x where * > 5) { 1 }; my &g = &f; g(1)"#, "X::Multi::NoMatch", nil),
		// A condition that dies ends the choice.
		RaisedCase(#"multi f($x where { die "boom" }) { 1 }; multi f($x) { 2 }; f(1)"#, "X::AdHoc", "boom"),
		// A generated proto and one that is written both bind their signature.
		RaisedCase(#"proto f($x, :$k) {*}; multi f($x, :$k) { "k" }; my &g = &f; g(1, :z)"#, "X::AdHoc", "Unexpected named argument 'z' passed"),
		RaisedCase(#"proto f($x where * > 0) {*}; multi f($x) { "any" }; my $v = -1; f($v)"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"proto f($x --> Int) { {*} }; multi f($x) { "s" }; f(1)"#, "X::TypeCheck::Return", nil),
		// The return type of a proto is checked even when it only says {*}.
		RaisedCase(#"proto f($x --> Int) {*}; multi f($x) { "s" }; f(1)"#, "X::TypeCheck::Return", nil),
		RaisedCase(#"class A { multi method m(Int $x) { 1 } }; my $a = "s"; A.m($a)"#, "X::Multi::NoMatch", nil),
	]

	@Test("a call no candidate takes", arguments: MultiRuleProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let compileCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; only sub { }"#, "X::Anon::Multi", nil),
		RaisedCase(#"say 'x'; our multi sub f($x) { }"#, "X::Declaration::Scope::Multi", nil),
		RaisedCase(#"say 'x'; proto f($) {*}; proto f($) {*}"#, "X::Redeclaration", nil),
		RaisedCase(#"say 'x'; my &x; sub x { }"#, "X::Redeclaration", nil),
	]

	@Test("declarations of multis that do not compile", arguments: MultiRuleProgramTests.compileCases)
	func compile(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
