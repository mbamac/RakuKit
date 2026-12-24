// Signatures as values: `.params`, the methods of `Parameter`, `.arity`,
// `.count`, `.raku`, `.gist`, `eqv`, `~~`, the signatures of blocks and of
// built-in routines, and built-in routines used as values.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: a signature as text")
struct SignatureIntrospectionTextProgramTests {
	static let rakuCases: [PrintedCase] = [
		PrintedCase(#"say :($a, $b).raku; say :($a, $b).gist"#, ":($a, $b)\n($a, $b)\n"),
		PrintedCase(#"say :(Int $a).raku; say :(Int $).gist; say :(Str, Int $).gist"#, ":(Int $a)\n(Int)\n(Str, Int)\n"),
		PrintedCase(#"say :($, $).gist; say :(Array[Int] $).gist; say :(Int:D $).gist"#, "($, $)\n(Array[Int] $)\n(Int:D)\n"),
		PrintedCase(#"say :(Mu $a).raku; say :(Any $a).raku"#, ":($a)\n:(Any $a)\n"),
		PrintedCase(#"say (sub (Mu $a) { }).signature.raku; say (sub (Any $a) { }).signature.raku"#, ":(Mu $a)\n:($a)\n"),
		PrintedCase(#"say (-> Mu $a { }).signature.raku; say (-> $a { }).signature.raku"#, ":($a)\n:($a)\n"),
		PrintedCase(#"sub f($x ($a)) { }; say &f.signature.raku; say (-> $x ($a) { }).signature.raku"#, ":($x (Any $a))\n:($x ($a))\n"),
		PrintedCase(#"say :($a;; $b, :$c).raku; say :(;; $a).raku; say :($a, $b;;).raku"#, ":($a;; $b, :$c)\n:(;; $a)\n:($a, $b)\n"),
		PrintedCase(#"say :($x = 3; $y = 4).raku"#, ":($x = 3, $y = 4)\n"),
		PrintedCase(#"say :(--> Int).raku; say :($a --> Str).raku; say :($a, --> Int).raku"#, ":( --> Int)\n:($a --> Str)\n:($a --> Int)\n"),
		PrintedCase(#"say :(--> Mu).raku; say :(--> 5).raku; say :(--> "x").raku; say :(--> Int()).raku"#, ":()\n:( --> 5)\n:( --> \"x\")\n:( --> Int(Any))\n"),
	]

	@Test("raku and gist of a signature", arguments: SignatureIntrospectionTextProgramTests.rakuCases)
	func signature(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let parameterCases: [PrintedCase] = [
		PrintedCase(#"say :(Int() $a, Int(Str) $b, Int:D(Str) $c).raku"#, ":(Int(Any) $a, Int(Str) $b, Int:D(Str) $c)\n"),
		PrintedCase(#"say :(Int:_ $a, $b!, $c is readonly, $d is required).raku"#, ":(Int $a, $b, $c, $d)\n"),
		PrintedCase(#"say :($a?, :$b?, :$c!).raku; say :(:$d is required).raku"#, ":($a?, :$b, :$c!)\n:(:$d!)\n"),
		PrintedCase(#"say :($a is rw, $b is copy, $c is raw).raku"#, ":($a is rw, $b is copy, $c is raw)\n"),
		PrintedCase(#"say :(Int @a, Array[Int] @b, Int %h, Int &c).raku"#, ":(Int @a, Array[Int] @b, Int %h, Int &c)\n"),
		PrintedCase(#"say :(@a[3]).raku; say :($a where 5).raku; say :(UInt $a).raku"#, ":(@a where { ... })\n:($a where { ... })\n:(Int $a where { ... })\n"),
		PrintedCase(#"say :(&c:(Int --> Str)).raku"#, ":(&c:(Int $ --> Str))\n"),
		PrintedCase(#"say :(\a, +b, |c).raku; say :(*@a, *%h).raku; say :(**@a).raku; say :(+@a).raku"#, ":(\\a, +b, |c)\n:(*@a, *%h)\n:(**@a)\n:(+@a)\n"),
		PrintedCase(#"say :(:x($a)).raku; say :(:x(:$a)!).raku; say :(:x(:y($a))).raku; say :(:a($a)).raku"#, ":(:x($a))\n:(:x(:$a)!)\n:(:x(:y($a)))\n:(:$a)\n"),
		PrintedCase(#"say :(($a, $b)).raku; say :([$a, $b]).raku; say :(@a [$x]).raku; say :(()).raku"#, ":($ ($a, $b))\n:(@ ($a, $b))\n:(@a ($x))\n:($ ())\n"),
		PrintedCase(#"say :(3).raku; say :("x").raku; say :(1e0).raku; say :(-3).raku; say :(True).raku; say :(pi).raku"#, ":(3)\n:(\"x\")\n:(1e0)\n:(-3)\n:(Bool::True)\n:(3.141592653589793e0)\n"),
		PrintedCase(#"say :(::T $a).raku; say :(::T).raku; say :(Int ::T $a).raku"#, ":(::T  $a)\n:(::T  $)\n:(::T Int $a)\n"),
		PrintedCase(#"say (sub (--> Int) { }).signature.params.elems; say :($!).raku"#, "0\n:($)\n"),
		PrintedCase(#"say Int:U.gist; say Int:D.raku; say Int:_.gist; say Proc::Async:D.gist"#, "(Int:U)\nInt:D\n(Int)\n(Async:D)\n"),
	]

	@Test("raku of the kinds of parameters", arguments: SignatureIntrospectionTextProgramTests.parameterCases)
	func parameters(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let defaultTextCases: [PrintedCase] = [
		PrintedCase(#"say :($a = 3).raku; say :($a = "x").raku; say :($a = Int).raku"#, ":($a = 3)\n:($a = \"x\")\n:($a = Int)\n"),
		PrintedCase(#"say :($a = 1/2).raku; say :($a = -1).raku; say :($a = [1,2]).raku"#, ":($a = Code.new)\n:($a = Code.new)\n:($a = Code.new)\n"),
		PrintedCase(#"my $b = 1; say :($a = $b).raku; say :($a = 1 + 2).raku"#, ":($a = Code.new)\n:($a = Code.new)\n"),
	]

	@Test("a default is written as its literal or as Code.new", arguments: SignatureIntrospectionTextProgramTests.defaultTextCases)
	func defaultText(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let methodCases: [PrintedCase] = [
		PrintedCase(#"class C { method m($a, :$b) { } }; say C.^lookup('m').signature.raku"#, ":(C $:: $a, :$b, *%_)\n"),
		PrintedCase(#"class C { method n(C:D: $a) { } }; say C.^lookup('n').signature.gist"#, "(C:D $:: $a, *%_)\n"),
		PrintedCase(#"class C { method o(::?CLASS:U $c: $a) { } }; say C.^lookup('o').signature.raku"#, ":(C:U $c:: $a, *%_)\n"),
		PrintedCase(#"class C { method p(--> Int) { 1 } }; say C.^lookup('p').signature.raku"#, ":(C $:: *%_ --> Int)\n"),
		PrintedCase(#"say (method ($a) { }).signature.raku; say (method { }).signature.raku"#, ":(Mu $:: $a, *%_)\n:(Mu $:: *%_)\n"),
		PrintedCase(#"say :($x:).raku; say :($x: $a).raku; say :(Int $x: $a).raku"#, ":($x:: )\n:($x:: $a)\n:(Int $x:: $a)\n"),
		PrintedCase(#"class C { has $.x; has $!y; method m($!x, :$!y) { } }; say C.^lookup('m').signature.raku"#, ":(C $:: $!x, :$!y, *%_)\n"),
	]

	@Test("the signature of a method has an invocant and the implicit slurpy", arguments: SignatureIntrospectionTextProgramTests.methodCases)
	func methods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let routineCases: [PrintedCase] = [
		PrintedCase(#"sub f($a, Int :$b --> Int) { 1 }; say &f.gist"#, "&f\n"),
		PrintedCase(#"sub f($a, Int :$b --> Int) { 1 }; say &f.raku.subst(/\d+/, 'N')"#, "sub f ($a, Int :$b --> Int) { #`(Sub+{Callable[Int]}|N) ... }\n"),
		PrintedCase(#"say (sub ($a) { }).raku.subst(/\d+/, 'N'); say (-> $a { }).raku.subst(/\d+/, 'N')"#, "sub ($a) { #`(Sub|N) ... }\n-> $a { #`(Block|N) ... }\n"),
		PrintedCase(#"proto p($, $?) {*}; say &p.raku; say &p.signature.raku"#, "proto sub p ($, $?) {*}\n:($, $?)\n"),
		PrintedCase(#"multi m($a) { }; multi m(Int $a, $b) { }; say &m.signature.raku; say &m.arity; say &m.count"#, ":(|)\n0\nInf\n"),
		PrintedCase(#"sub f($a) { }; say &f.signature.^name; say &f.signature.Str.starts-with('Signature<'); say so &f.signature.defined"#, "Signature\nTrue\nTrue\n"),
	]

	@Test("routines and their signatures as text", arguments: SignatureIntrospectionTextProgramTests.routineCases)
	func routines(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: methods of a signature and a parameter")
struct SignatureIntrospectionMethodProgramTests {
	static let arityCases: [PrintedCase] = [
		PrintedCase(#"say :($a, $b?).arity, " ", :($a, $b?).count"#, "1 2\n"),
		PrintedCase(#"say :($a, *@b).count.raku; say :(|c).count; say :(|c).arity"#, "Inf\nInf\n0\n"),
		PrintedCase(#"say :($a, $b?).count.^name; say :(|c).count.^name; say :($a).arity.^name"#, "Int\nNum\nInt\n"),
		PrintedCase(#"say :(:$x!).arity, " ", :(:$x!).count, " ", :(*%h).count"#, "0 0 0\n"),
		PrintedCase(#"say :($x: $a).arity"#, "2\n"),
		PrintedCase(#"sub f(*$a) { }; say &f.arity, " ", &f.count, " ", &f.signature.params[0].slurpy"#, "1 1 False\n"),
	]

	@Test("arity and count", arguments: SignatureIntrospectionMethodProgramTests.arityCases)
	func arity(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let returnsCases: [PrintedCase] = [
		PrintedCase(#"say :($a).returns.raku; say :(--> Int).returns.raku; say :(--> Nil).returns.raku"#, "Mu\nInt\nNil\n"),
		PrintedCase(#"say :(--> 5).returns.raku; sub f(--> 5) { }; say &f.signature.returns.raku; say &f.returns.raku; say &f.of.raku"#, "5\n5\nInt\nInt\n"),
		PrintedCase(#"say (sub (--> Int) { }).returns.raku; say (-> --> Int { }).of.raku; say :(--> Int()).returns.raku"#, "Int\nInt\nInt(Any)\n"),
	]

	@Test("returns and of", arguments: SignatureIntrospectionMethodProgramTests.returnsCases)
	func returns(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let callableCases: [PrintedCase] = [
		PrintedCase(#"sub f($x) returns Int { $x }; say &f ~~ Callable[Int], &f ~~ Callable, &f ~~ Callable[Cool], &f ~~ Callable[Str], &f ~~ Callable[Int:D]"#, "TrueTrueTrueFalseFalse\n"),
		PrintedCase(#"sub f($x --> Int:D) { $x }; say &f ~~ Callable[Int], &f ~~ Callable[Int:D], &f.of =:= Int:D"#, "TrueTrueTrue\n"),
		PrintedCase(#"sub f($x) { $x }; say &f ~~ Callable[Mu], &f.of =:= Mu"#, "FalseTrue\n"),
		PrintedCase(#"sub f(--> 5) { }; say &f.^name"#, "Sub+{Callable[Int]}\n"),
		PrintedCase(#"say Callable[Int].^name; say Callable[Int] ~~ Callable; say Callable[Int].of.raku"#, "Callable[Int]\nTrue\nInt\n"),
	]

	@Test("a routine with a return type does the role Callable of that type", arguments: SignatureIntrospectionMethodProgramTests.callableCases)
	func callableRole(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let paramsCases: [PrintedCase] = [
		PrintedCase(#"say :($a).params.^name; say :($a).params.elems; say :().params.elems"#, "List\n1\n0\n"),
		PrintedCase(#"say :($a).params[0].^name; say :($a).params[0].raku; say :($a).params[0].gist"#, "Parameter\nMu $a\nMu $a\n"),
		PrintedCase(#"say (sub (Int $a) { }).signature.params[0].raku; say (sub ($a) { }).signature.params[0].raku"#, "Int $a\n$a\n"),
		PrintedCase(#"say :($a, @b, %c, &d).params.map(*.name).raku"#, "(\"\\$a\", \"\\@b\", \"\\%c\", \"\\&d\").Seq\n"),
		PrintedCase(#"say :($a, @b, %c, &d).params.map(*.sigil).join(',')"#, "$,@,%,&\n"),
		PrintedCase(#"say :(\a, +b, |c).params.map(*.name).join(','); say :(\a, +b, |c).params.map(*.sigil).join(',')"#, "a,b,c\n\\,\\,|\n"),
		PrintedCase(#"say :($).params[0].name.raku; class C { has $.x; has $.y; method m($*a, $!x, $.y) { } }; say C.^lookup('m').signature.params[1..3].map(*.name).join(',')"#, "\"\"\n$*a,$!x,$.y\n"),
		PrintedCase(#"say :($*a, $!, $/).params.map(*.usage-name).raku"#, "(\"a\", \"\", \"/\").Seq\n"),
		PrintedCase(#"class C { has $.x; has $.y; method m($*a, $!x, $.y) { } }; say C.^lookup('m').signature.params[1..3].map(*.twigil).join(',')"#, "*,!,.\n"),
		PrintedCase(#"say :(*@a, **@b, +@c).params.map(*.prefix).join(',')"#, "*,**,+\n"),
		PrintedCase(#"say :($a?).params[0].suffix; say :(:$b!).params[0].suffix; say :($c = 1).params[0].suffix.raku"#, "?\n!\n\"\"\n"),
		PrintedCase(#"say :(Int:D $a, Int:U $b, Int $c).params.map(*.modifier).join(',')"#, ":D,:U,\n"),
	]

	@Test("the names and marks of parameters", arguments: SignatureIntrospectionMethodProgramTests.paramsCases)
	func names(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeCases: [PrintedCase] = [
		PrintedCase(#"sub f($a, @b, Int @c, %d, &e, Int &g) { }; say &f.signature.params.map(*.type.^name).join(' ')"#, "Any Positional Positional[Int] Associative Callable Callable[Int]\n"),
		PrintedCase(#"sub f(Int() $a, Int:D $b, Int:D() $c, UInt $d) { }; say &f.signature.params.map(*.type.^name).join(' ')"#, "Int(Any) Int Int:D(Any) Int\n"),
		PrintedCase(#"sub f(3, *@a) { }; say &f.signature.params.map(*.type.^name).join(' ')"#, "Int Positional\n"),
		PrintedCase(#"say :($a).params[0].type.raku; sub f($a) { }; say &f.signature.params[0].type.raku"#, "Mu\nAny\n"),
		PrintedCase(#"say :(Int $a).params[0].of.^name; say :(Int() $a).params[0].coerce_type.raku; say :(Int $a).params[0].coerce_type.raku"#, "Int\nInt\nMu\n"),
		PrintedCase(#"say :(::T $x).params[0].type_captures.raku; say :($x).params[0].type_captures.raku"#, "(\"T\",)\n()\n"),
		PrintedCase(#"say :($x where 3).params[0].constraint_list.elems; say :(3).params[0].constraint_list.raku; say :($x).params[0].constraint_list.raku"#, "1\n(3,)\n()\n"),
		PrintedCase(#"say :(3).params[0].constraints.raku; say 7 ~~ :($x).params[0].constraints"#, "all(3)\nTrue\n"),
		PrintedCase(#"subset P of Int; sub f(P $x) { }; say &f.signature.params[0].type.^name; say &f.signature.params[0].constraint_list[0].^name"#, "Int\nP\n"),
		PrintedCase(#"say :($x).params[0].sub_signature.raku; say :($x ($a)).params[0].sub_signature.raku"#, "Signature\n:($a)\n"),
	]

	@Test("the types and constraints of parameters", arguments: SignatureIntrospectionMethodProgramTests.typeCases)
	func types(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let flagCases: [PrintedCase] = [
		PrintedCase(#"say :(:x(:y(:$a))).params[0].named_names.raku; say :(:x($a)).params[0].named_names.raku; say :(:$).params[0].named_names.raku; say :(*%h).params[0].named_names.raku"#, "(\"a\", \"y\", \"x\")\n(\"x\",)\n(\"\",)\n()\n"),
		PrintedCase(#"my @p = :($a, :$b, *%h, |c).params; say @p.map(*.positional).join(' '); say @p.map(*.named).join(' ')"#, "True False False False\nFalse True True False\n"),
		PrintedCase(#"say :(*@a, **@b, +@c, +d, *%e, |f).params.map(*.slurpy).join(' ')"#, "True True True True True False\n"),
		PrintedCase(#"my @p = :($a, $b is rw, $c is copy, $d is raw, \e, +f, |g).params; say @p.map(*.readonly).join(' '); say @p.map(*.rw).join(' '); say @p.map(*.copy).join(' ')"#, "True False False False False False False\nFalse True False False False False False\nFalse False True False False False False\n"),
		PrintedCase(#"my @p = :($a, $b is raw, \c, +d, |e).params; say @p.map(*.raw).join(' ')"#, "False True True True True\n"),
		PrintedCase(#"say :(|c).params[0].capture; say :(+@a).params[0].onearg; say :(+a).params[0].onearg"#, "True\nTrue\nTrue\n"),
		PrintedCase(#"say :($x: $a).params.map(*.invocant).join(' '); say :($a;; $b).params.map(*.multi-invocant).join(' ')"#, "True False\nTrue False\n"),
		PrintedCase(#"my @p = :($a?, $b = 1, *@c, *%d).params; say @p.map(*.optional).join(' ')"#, "True True False False\n"),
		PrintedCase(#"my @p = :(Mu $a, Any $b, $c where 1).params; say @p.map(*.untyped).join(' ')"#, "True False False\n"),
	]

	@Test("the flags of parameters", arguments: SignatureIntrospectionMethodProgramTests.flagCases)
	func flags(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let defaultCases: [PrintedCase] = [
		PrintedCase(#"say :($x).params[0].default.raku; say :($x = 3).params[0].default.^name; say :($x = 3).params[0].default.()"#, "Code\nBlock\n3\n"),
		PrintedCase(#"say :($x = 1 + 2).params[0].default.()"#, "3\n"),
		PrintedCase(#"say :($x = "a").params[0].default.(); say :($x = Nil).params[0].default.().raku"#, "a\nNil\n"),
		PrintedCase(#"sub f($x = [1, 2]) { }; say &f.signature.params[0].default.().raku"#, "[1, 2]\n"),
		PrintedCase(#"sub f(&c = &say) { }; say &f.signature.params[0].default.() === &say"#, "True\n"),
	]

	@Test("the default of a parameter is code that gives the value", arguments: SignatureIntrospectionMethodProgramTests.defaultCases)
	func defaults(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let objectCases: [PrintedCase] = [
		PrintedCase(#"say :($a) === :($a); say :(Int $a).params[0] eqv :(Int $a).params[0]"#, "False\nTrue\n"),
		PrintedCase(#"say :(Int $a).params[0] ~~ :($a).params[0]; say :($a).params[0] ~~ :(Int $a).params[0]"#, "True\nFalse\n"),
	]

	@Test("identity and comparison of signature objects", arguments: SignatureIntrospectionMethodProgramTests.objectCases)
	func objects(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let captureCases: [RaisedCase] = [
		RaisedCase(#":($a).Capture"#, "X::Cannot::Capture", nil),
	]

	@Test("a signature has no capture", arguments: SignatureIntrospectionMethodProgramTests.captureCases)
	func capture(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: comparing signatures")
struct SignatureIntrospectionComparisonProgramTests {
	static let eqvCases: [PrintedCase] = [
		PrintedCase(#"say :($a) eqv :($a); say :($a) eqv :($b); say :(:$a) eqv :(:a($z))"#, "True\nTrue\nTrue\n"),
		PrintedCase(#"say :(Int $a) eqv :($a); say :($a) eqv :($a?); say :($a is rw) eqv :($a)"#, "False\nFalse\nFalse\n"),
		PrintedCase(#"say :($a = 1) eqv :($a = 2); say :($a = 1) eqv :($a)"#, "True\nFalse\n"),
		PrintedCase(#"say :(:$a, :$b) eqv :(:$b, :$a); say :(::T $a) eqv :(::U $a); say :(|a) eqv :(|b)"#, "True\nTrue\nTrue\n"),
		PrintedCase(#"say :($a where 1) eqv :($a where 1); say :($a;; $b) eqv :($a, $b); say :(:$a) eqv :(:$b)"#, "False\nFalse\nFalse\n"),
		PrintedCase(#"say :(3) eqv :(3); say :(3) eqv :(4); say :([]) eqv :(@); say :([]) eqv :([])"#, "True\nFalse\nFalse\nTrue\n"),
		PrintedCase(#"say :(Int) eqv :(Int $x); say :(--> Int) eqv :(--> Int); say :(--> Int) eqv :(--> Str); say :(--> Int) eqv :()"#, "True\nTrue\nFalse\nFalse\n"),
	]

	@Test("eqv ignores the names of variables but not types and marks", arguments: SignatureIntrospectionComparisonProgramTests.eqvCases)
	func eqv(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let smartmatchCases: [PrintedCase] = [
		PrintedCase(#"say :($a) ~~ :($b); say :(Int $a) ~~ :($a); say :($a) ~~ :(Int $a)"#, "True\nTrue\nFalse\n"),
		// A word in angle brackets is no parameter: what holds one is no
		// signature but the value in the parentheses.
		PrintedCase(#"say :(<1.2>).raku; say :(<1.2 3>).elems; say :(<1.2>, ½).elems"#, "RatStr.new(1.2, \"1.2\")\n2\n2\n"),
		PrintedCase(#"say :(<1.2>) ~~ :(½); say :(<1.2>, ½) ~~ :(½, ½); say :(<1.2>, ½) ~~ :(<1.2>, ½)"#, "False\nFalse\nTrue\n"),
		PrintedCase(#"say :(<1+2i>) ~~ :(<1+2i>); say :(<1/2>) ~~ :(½)"#, "True\nTrue\n"),
		PrintedCase(#"say :($a, $b) ~~ :($a); say :($a) ~~ :($a, $b?)"#, "False\nTrue\n"),
		PrintedCase(#"say :(:$a) ~~ :(:$a); say :(:$a) ~~ :(); say :(:$a!) ~~ :()"#, "True\nFalse\nFalse\n"),
		PrintedCase(#"say :($a) ~~ :($a, :$b); say :($a) ~~ :($a, :$b!); say :($a, :$b) ~~ :($a); say :($a) ~~ :($a, *%)"#, "True\nFalse\nFalse\nTrue\n"),
		PrintedCase(#"say :($a = 1) ~~ :($a); say :($a) ~~ :($a = 1)"#, "False\nTrue\n"),
		PrintedCase(#"say :(Int:D $a) ~~ :(Int $a); say :(Int $a) ~~ :(Int:D $a); say :(Int:U $a) ~~ :(Int:D $a)"#, "True\nFalse\nFalse\n"),
		PrintedCase(#"say :($a is rw) ~~ :($a); say :($a) ~~ :($a is rw); say :($a is copy) ~~ :($a)"#, "True\nFalse\nTrue\n"),
		PrintedCase(#"say :($a where 5) ~~ :($a where 5); say :(5) ~~ :(5); say :(3) ~~ :(Int); say :(Int) ~~ :(3); say :(3) ~~ :(Int:D)"#, "False\nTrue\nTrue\nFalse\nFalse\n"),
		PrintedCase(#"say :(|c) ~~ :(|d); say :($a) ~~ :(|d); say :(|c) ~~ :($a); say :(*@a) ~~ :(*@a); say :($a) ~~ :(*@a); say :(*@a) ~~ :($a)"#, "True\nTrue\nFalse\nTrue\nTrue\nFalse\n"),
		PrintedCase(#"say :([$a]) ~~ :(@a); say :(@a) ~~ :([$a])"#, "True\nFalse\n"),
		PrintedCase(#"say :(Int $a) ~~ :(Int() $a); say :(Int() $a) ~~ :(Int $a)"#, "True\nTrue\n"),
		PrintedCase(#"say :(--> Int) ~~ :(); say :() ~~ :(--> Int); say :(--> Int) ~~ :(--> Int); say :(--> Int) ~~ :(--> Cool)"#, "False\nFalse\nTrue\nFalse\n"),
		PrintedCase(#"sub f($x) { }; say &f ~~ :($a); say &f.signature ~~ :($a); say &f.signature ~~ :($a, $b)"#, "False\nTrue\nFalse\n"),
	]

	@Test("a signature matches another when every call of the first fits the second", arguments: SignatureIntrospectionComparisonProgramTests.smartmatchCases)
	func signatures(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let valueCases: [PrintedCase] = [
		PrintedCase(#"say \(1) ~~ :($a); say \(1, 2) ~~ :($a); say \(:a) ~~ :(:$a); say \(:b) ~~ :(:$a)"#, "True\nFalse\nTrue\nFalse\n"),
		PrintedCase(#"say \('x') ~~ :(Int $a); say \(5) ~~ :(Int $a where 5); say \(6) ~~ :(Int $a where 5)"#, "False\nTrue\nFalse\n"),
		PrintedCase(#"say (1, 2) ~~ :($a, $b); say [1, 2] ~~ :($a, $b); say 5 ~~ :($a); say %(a => 1) ~~ :(:$a)"#, "True\nTrue\nFalse\nTrue\n"),
		PrintedCase(#"subset P of Int where * > 0; say (-3,) ~~ :(P $x); say (3,) ~~ :(P $x)"#, "False\nTrue\n"),
		PrintedCase(#"say \([3]) ~~ :([$x]); say \([3]) ~~ :([$x, $y]); say \(1, 2) ~~ :(Int $a, Int $b where { $b > $a })"#, "True\nFalse\nTrue\n"),
		PrintedCase(#"my ($a, $b); say (1, 2) ~~ :($a, $b); say $a.raku"#, "True\nAny\n"),
		PrintedCase(#"given (1, 2) { when :($a, $b) { say "yes" }; default { say "no" } }"#, "yes\n"),
		PrintedCase(#"say (sub ($x where 5) { }).signature.ACCEPTS(\(6)); say (sub ($x where 5) { }).cando(\(6)).elems"#, "False\n0\n"),
	]

	@Test("a capture or a value against a signature", arguments: SignatureIntrospectionComparisonProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let thrownCases: [RaisedCase] = [
		RaisedCase(#"say \(6) ~~ :($x where { die "boom" })"#, "X::AdHoc", "boom"),
	]

	@Test("an exception of a condition comes out of the match", arguments: SignatureIntrospectionComparisonProgramTests.thrownCases)
	func thrown(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: signatures of blocks and whatever code")
struct SignatureIntrospectionBlockProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say { $_ }.signature.raku; say { ; }.signature.gist"#, ":(;; $_? is raw = OUTER::<$_>)\n(;; $_? is raw = OUTER::<$_>)\n"),
		PrintedCase(#"say { $_ }.arity, " ", { $_ }.count, " ", { ; }.arity, " ", { ; }.count"#, "0 1 0 1\n"),
		PrintedCase(#"my $p = { $_ }.signature.params[0]; say $p.type.raku, " ", $p.optional, " ", $p.raw, " ", $p.name, " ", $p.multi-invocant"#, "Mu True True $_ False\n"),
		PrintedCase(#"say { $^a + $^b }.signature.raku; say { @_ }.signature.raku; say { $:n }.signature.raku; say { %_ }.signature.raku"#, ":($a, $b)\n:(*@_)\n:(:$n!)\n:(*%_)\n"),
		PrintedCase(#"my $w = * + 1; say { $^a }.arity, " ", { @_ }.count, " ", $w.arity"#, "1 Inf 1\n"),
		PrintedCase(#"my $v = * + 1; my $w = * + *; say $v.signature.raku; say $w.signature.gist"#,":(\\_whatever_arg_1)\n(\\_whatever_arg_1, \\_whatever_arg_2)\n"),
		PrintedCase(#"my $w = * + 1; say $w.signature.params[0].name, " ", $w.signature.params[0].type.raku"#, "_whatever_arg_1 Mu\n"),
		PrintedCase(#"say (sub { $^a + $:b + @_ + %_ }).signature.raku"#, ":(Mu $a, Mu :$b!, *@_, *%_)\n"),
		PrintedCase(#"say { $^a + $:b; @_; %_ }.signature.raku"#, ":($a, :$b!, *@_, *%_)\n"),
		PrintedCase(#"say (sub { $^a }).signature.params[0].type.raku; say { $^a }.signature.params[0].type.raku"#, "Mu\nMu\n"),
		PrintedCase(#"my &f = -> $x { $x }; say f(Mu).raku"#, "Mu\n"),
	]

	@Test("the signature of a block and of whatever code", arguments: SignatureIntrospectionBlockProgramTests.cases)
	func blocks(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: built-in routines as values")
struct SignatureIntrospectionBuiltinProgramTests {
	static let signatureCases: [PrintedCase] = [
		PrintedCase(#"say &sin.signature.raku; say &abs.signature.raku; say &sqrt.signature.raku"#, ":($, *%)\n:($, *%)\n:($, *%)\n"),
		PrintedCase(#"say &exp.signature.raku; say &atan2.signature.raku; say &log.signature.raku; say &round.signature.raku"#, ":($, $?, *%)\n:($, $?, *%)\n:($, $?, *%)\n:($, $?, *%)\n"),
		PrintedCase(#"say &infix:<+>.signature.raku; say &infix:<+>.arity, " ", &infix:<+>.count"#, ":($?, $?, *%)\n0 2\n"),
		PrintedCase(#"say &uc.signature.raku; say &chars.signature.raku; say &elems.signature.raku; say &keys.signature.raku"#, ":($, *%)\n:($, *%)\n:($, *%)\n:($, *%)\n"),
		PrintedCase(#"say &substr.signature.raku; say &substr.arity, " ", &substr.count"#, ":($, $?, $?, *%)\n1 3\n"),
		PrintedCase(#"say &push.signature.raku; say &join.signature.raku"#, ":($, |)\n:($?, |)\n"),
		PrintedCase(#"say &defined.signature.raku"#, ":(Mu $, *%)\n"),
		PrintedCase(#"for &say, &print, &note, &die, &fail, &return, &take, &warn, &sort, &reverse, &item, &flat { print .signature.raku, ' ' }; say ''"#, ":(|) :(|) :(|) :(|) :(|) :(|) :(|) :(|) :(|) :(|) :(|) :(|) \n"),
		PrintedCase(#"say &next.signature.raku; say &last.signature.raku; say &exit.signature.raku"#, ":($?, *%)\n:($?, *%)\n:($?, *%)\n"),
		PrintedCase(#"say &sin.arity, " ", &sin.count, " ", &exp.arity, " ", &exp.count, " ", &say.arity, " ", &say.count"#, "1 1 1 2 0 Inf\n"),
		PrintedCase(#"say &return.raku; say &return.name, " ", &sin.name"#, "proto sub return (|) {*}\nreturn sin\n"),
	]

	@Test("the signature of a built-in routine", arguments: SignatureIntrospectionBuiltinProgramTests.signatureCases)
	func signatures(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let valueCases: [PrintedCase] = [
		PrintedCase(#"sub f { my &r = &return; r(5); 6 }; say f()"#, "5\n"),
		PrintedCase(#"sub f { &return(5); 6 }; say f()"#, "5\n"),
		PrintedCase(#"sub g(&c) { c(7); 8 }; sub f { g(&return); 9 }; say f()"#, "9\n"),
		PrintedCase(#"my &d = &die; try { d("oops") }; say $!.message"#, "oops\n"),
		PrintedCase(#"sub f { my &x = &fail; x("oops"); return 6 }; say f().defined"#, "False\n"),
		PrintedCase(#"for 1, 2, 3 { my &n = &next; n() if $_ == 2; say $_ }"#, "1\n3\n"),
		PrintedCase(#"for 1, 2, 3 { my &n = &last; n() if $_ == 2; say $_ }"#, "1\n"),
		PrintedCase(#"my &t = &take; say gather { t(1); t(2) }"#, "(1 2)\n"),
		PrintedCase(#"my &s = &say; s("x"); s(1, 2)"#, "x\n12\n"),
		PrintedCase(#"say &die ~~ Callable, &return ~~ Sub, &return ~~ Routine, &sin =:= &sin"#, "TrueTrueTrueTrue\n"),
	]

	@Test("control routines work through a variable", arguments: SignatureIntrospectionBuiltinProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let neverWorksCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sin(1, 2)"#, "X::TypeCheck::Argument", "Calling sin(Int, Int) will never work with signature of the proto ($, *%)"),
		RaisedCase(#"say 'x'; sin()"#, "X::TypeCheck::Argument", "Calling sin() will never work with signature of the proto ($, *%)"),
	]

	@Test("a call of a built-in routine that can never work does not compile", arguments: SignatureIntrospectionBuiltinProgramTests.neverWorksCases)
	func neverWorks(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let hidingCases: [PrintedCase] = [
		PrintedCase(#"sub sin($x) { 'only' }; say sin(0)"#, "only\n"),
	]

	@Test("a sub of the program hides the built-in routine", arguments: SignatureIntrospectionBuiltinProgramTests.hidingCases)
	func hiding(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
