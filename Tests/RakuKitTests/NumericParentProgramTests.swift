// Classes derived from `Int`, `Num`, `Rat`, `FatRat`, `Rational[Int,Int]` and
// `Complex`, and classes that are `Real` through `Bridge`, as whole programs:
// `new` and `bless`, own attributes, the types of results, identity,
// overridden methods and native parameters.
//
// Expected values come from running the language, except that here `bless`
// on a `Rat` subclass gives zero.

import RakuKit
import Testing

@Suite("Programs: subclasses of numbers")
struct NumericParentProgramTests {
	static let intCases: [PrintedCase] = [
		PrintedCase(#"class X is Int { method dbl { self * 2 } }; say X.new, ' ', X.new(5), ' ', X.new("42"), ' ', X.new(5.7), ' ', X.new(:value(5)), ' ', X.new(5).dbl"#, "0 5 42 5 0 10\n"),
		// `new` runs no construction plan; `bless` does.
		PrintedCase(#"class X is Int { has $.a = 3; has @.l; has %.h; submethod TWEAK { say 'TWEAK' } }; my $x = X.new(5, :a(1)); say $x.a.raku, $x.l.raku, $x.h.raku; say X.bless(:a(1)).a; say X.bless"#, "Any[]{}\nTWEAK\n1\nTWEAK\n0\n"),
		PrintedCase(#"class X is Int { has $.a is required }; say X.new(1), ' ', X.new(1).a.raku; try X.bless; say $!.^name"#, "1 Any\nX::Attribute::Required\n"),
		PrintedCase(#"class X is Int { has $.a is rw = 3 }; my $x = X.new(5); $x.a = 8; say $x.a, ' ', $x"#, "8 5\n"),
		PrintedCase(#"class X is Int { has $.a is rw; method new($n, :$a) { my $o = callwith($n); $o.a = $a; $o } }; my $x = X.new(1, :a(3)); say $x.a, ' ', $x"#, "3 1\n"),
		PrintedCase(#"class X is Int { has $.x is rw }; my $o = X.new(5); $o.x = 3; my $c = $o.clone(:x(2)); say $c + 0, ' ', $c.x, $o.x, ' ', $c.^name"#, "5 23 X\n"),
		PrintedCase(#"class A is Int { method p { self + 1 } }; class B is A { }; say B.new(3).p, ' ', B.new(3), ' ', B.new(3) ~~ Int"#, "4 3 True\n"),
		PrintedCase(#"class X is Int { method sq { self ** 2 } }; sub f(X $x) { $x.sq }; say f(X.new(4)), ' ', (X.new(3), 2, X.new(1)).sort.join, ' ', (X.new(3), 2).sum, ' ', X.new(3) cmp 4"#, "16 123 5 Less\n"),
		PrintedCase(#"class X is Int { }; multi f(Int $x) { 'Int' }; multi f(X $x) { 'X' }; say f(X.new(1)), f(1), ' ', X.^mro.map(*.^name).join(','), ' ', X.isa(Int)"#, "XInt X,Int,Cool,Any,Mu True\n"),
		PrintedCase(#"class X is Int { }; say X("7").^name, ' ', X(5.5)"#, "X 5\n"),
	]

	@Test("constructing an integer subclass", arguments: NumericParentProgramTests.intCases)
	func integers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let intPrivateCases: [PrintedCase] = [
		PrintedCase(#"class X is Int { has $!a; method new($n, :$a) { callwith($n)!init($a) }; method !init($a) { $!a = $a; self }; method a { $!a } }; say X.new(1, :a(3)).a"#, "3\n")
	]

	@Test("new of an integer subclass calls a private method", arguments: NumericParentProgramTests.intPrivateCases)
	func integerPrivate(_ testCase: PrintedCase) {
		withKnownIssue("private methods are not supported") {
			try expectListProgram(testCase)
		}
	}

	static let intFailureCases: [RaisedCase] = [
		RaisedCase(#"class X is Int { }; X.new(Int)"#, "X::AdHoc", "Cannot create an Int from a 'Int' type object"),
		RaisedCase(#"class X is Int { }; X.new(5, 6)"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class X is Int { }; my X $x .= new(5); $x++"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $x; expected X but got Int (6)"),
	]

	@Test("what does not fit an integer subclass", arguments: NumericParentProgramTests.intFailureCases)
	func integerFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let intFromTextCases: [RaisedCase] = [
		RaisedCase(#"class X is Int { }; X.new("a")"#, "X::Str::Numeric", nil)
	]

	@Test("a text that is no number given to an integer subclass", arguments: NumericParentProgramTests.intFromTextCases)
	func integerFromText(_ testCase: RaisedCase) {
		withKnownIssue("new of a class derived from Int does not refuse a text that is no number") {
			try expectRaised(testCase)
		}
	}

	static let intResultCases: [PrintedCase] = [
		PrintedCase(#"class X is Int { }; my $x = X.new(5); say ($x + 1).^name, ' ', $x.succ.^name, ' ', $x.pred.^name, ' ', (-$x).^name, ' ', $x.abs.^name, ' ', ($x * 1).^name, ' ', ($x / 1).^name, ' ', ($x +| 0).^name"#, "Int Int Int Int Int Int Rat Int\n"),
		PrintedCase(#"class X is Int { }; my $x = X.new(5); say (+$x).^name, $x.Int.^name, $x.Numeric.^name, $x.floor.^name, $x.round.^name, $x.Real.^name, ($x max 3).^name, ([+] $x).^name, ' ', $x.Str.^name"#, "XXXXXXXX Str\n"),
		PrintedCase(#"class X is Int { }; my $x = X.new(5); say $x == 5, ' ', $x eqv 5, ' ', $x === 5, ' ', 5 ~~ $x, ' ', $x ~~ 5, ' ', $x eqv X.new(5), ' ', $x === X.new(5); say $x ~~ Int, ' ', 5 ~~ X, ' ', $x.WHICH.Str, ' ', $x.WHICH.^name"#, "True False False True True True True\nTrue False X|5 ValueObjAt\n"),
		PrintedCase(#"class X is Int { }; my $x = X.new(5); say $x.raku, ' ', $x.gist, ' ', ~$x; say set(X.new(3)){3}"#, "5 5 5\nFalse\n"),
		PrintedCase(#"class X is Int { }; my $x = X.new(5); $x++; say $x, ' ', $x.^name"#, "6 Int\n"),
		PrintedCase(#"class X is Int { }; my $x = X.new(5); say $x + 1.5, ' ', $x ** 2, ' ', $x % 3, ' ', $x <=> 5, ' ', $x gcd 10, ' ', $x.is-prime, ' ', $x.base(2)"#, "6.5 25 2 Same 5 True 101\n"),
		PrintedCase(#"class X is Int { }; my $x = X.new(5); say <a b c d e f>[$x], ' ', (1..$x).elems, ' ', "ab" x $x, ' ', (^$x).elems"#, "f 5 ababababab 5\n"),
		PrintedCase(#"class X is Int { }; my $x = X.new(5); sub f(Int $s) { $s.^name }; sub g(int $s) { $s }; my Int $v = $x; my int $n = $x; say f($x), ' ', g($x), ' ', $v.^name, ' ', $n"#, "X 5 X 5\n"),
		PrintedCase(#"class X is Int { }; my int @a = X.new(5), 2; say @a.join(','), ' ', X.new(5) + 0 === 5, ' ', sub (int8 $i) { $i }(X.new(5))"#, "5,2 True 5\n"),
	]

	@Test("the types of results of integer operations", arguments: NumericParentProgramTests.intResultCases)
	func integerResults(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let intOverrideCases: [PrintedCase] = [
		PrintedCase(#"class X is Int { method Str { "S" } }; my $x = X.new(5); say "$x", ~$x, $x ~ "!", ' ', $x + 1, ' ', $x.gist, $x.raku, ' ', [$x].Str, ' ', sprintf("%d", $x)"#, "SSS! 6 SS S 5\n"),
		PrintedCase(#"class X is Int { method Numeric { 99 } }; my $x = X.new(5); say +$x, ' ', $x + 1, ' ', $x == 5, ' ', $x.Int, ' ', $x * 1.5"#, "99 6 True 5 7.5\n"),
		// `Bridge` is not asked when the other operand is not a `Num`.
		PrintedCase(#"class X is Int { method Bridge { 99e0 } }; my $x = X.new(5); say $x + 1, ' ', $x + 1.5, ' ', $x < 7"#, "6 6.5 True\n"),
		PrintedCase(#"class X is Int { method Int { 99 } }; my $x = X.new(5); my int $n = $x; say $x + 1, ' ', $x.Int, ' ', $x.Str, ' ', Int($x), ' ', $n"#, "6 99 5 5 5\n"),
		PrintedCase(#"class X is Int { method Bool { False } }; my $x = X.new(5); say ?$x, ' ', !$x, ' ', ($x ?? 'T' !! 'F'), ' ', $x && 3"#, "False True F 5\n"),
		PrintedCase(#"class X is Int { method gist { "g" }; method raku { "r" } }; my $x = X.new(5); say [$x, 1].gist, ' ', [$x, 1].raku, ' ', (a => $x).gist, ' ', (a => $x).raku"#, "[g 1] [r, 1] a => g :a(r)\n"),
	]

	@Test("overridden methods of an integer subclass", arguments: NumericParentProgramTests.intOverrideCases)
	func integerOverrides(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let intBridgeCases: [PrintedCase] = [
		PrintedCase(#"class X is Int { method Bridge { 99e0 } }; my $x = X.new(5); say ($x + 1e0).raku, ' ', $x == 5e0"#, "100e0 False\n")
	]

	@Test("arithmetic with a Num asks Bridge of an integer subclass", arguments: NumericParentProgramTests.intBridgeCases)
	func integerBridge(_ testCase: PrintedCase) {
		withKnownIssue("arithmetic does not call Bridge of a class derived from Int") {
			try expectListProgram(testCase)
		}
	}

	static let numCases: [PrintedCase] = [
		PrintedCase(#"class X is Num { has $.a = 7 }; say X.new.raku, ' ', X.new(1.5).raku, ' ', X.new("2.5").raku, ' ', X.new(1.5, :a(1)).a.raku, ' ', X.new(NaN)"#, "0e0 1.5e0 2.5e0 Any NaN\n"),
		PrintedCase(#"class X is Num { }; my $x = X.new(1.5); say ($x + 1).^name, $x.succ.^name, (-$x).^name, $x.abs.^name, ' ', (+$x).^name, $x.Num.^name, $x.Numeric.^name, ' ', $x.sqrt.^name, ' ', $x.Int"#, "NumNumNumNum XXX Num 1\n"),
		PrintedCase(#"class X is Num { }; my $x = X.new(1.5); say $x, ' ', $x.raku, ' ', $x == 1.5, ' ', $x === 1.5e0, ' ', $x eqv 1.5e0, ' ', $x eqv X.new(1.5), ' ', $x === X.new(1.5), ' ', $x.WHICH.Str"#, "1.5 1.5e0 True False False True True X|1.5\n"),
		PrintedCase(#"class X is Num { }; say X.new(NaN) == NaN, ' ', X.new(NaN) === NaN, ' ', X.new(NaN) ~~ NaN, ' ', X.new(NaN).isNaN"#, "False False True True\n"),
		PrintedCase(#"class X is Num { }; my $x = X.new(1.5); sub f(Num $s) { $s.^name }; sub g(num $s) { $s }; my num $n = $x; say f($x), ' ', g($x), ' ', $n"#, "X 1.5 1.5\n"),
	]

	@Test("a subclass of Num", arguments: NumericParentProgramTests.numCases)
	func nums(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let numFailureCases: [RaisedCase] = [
		RaisedCase(#"class X is Num { }; X.new(Num)"#, "X::AdHoc", "Cannot unbox a type object (Num) to a num."),
		RaisedCase(#"class X is Int { }; sub m(num $i) { $i }; m(X.new(5))"#, "X::AdHoc", "This type cannot unbox to a native number: P6opaque, X"),
	]

	@Test("a number that does not unbox", arguments: NumericParentProgramTests.numFailureCases)
	func numFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let ratCases: [PrintedCase] = [
		PrintedCase(#"class X is Rat { has $.a = 7 }; say X.new.raku, ' ', X.new(1,3).raku, ' ', X.new(2,6).nude.raku, ' ', X.new(1,3,:a(1)).a.raku, ' ', X.new(5).Str, ' ', X.new(:numerator(1), :denominator(2)).Str"#, "0.0 <1/3> (1, 3) Any 5 0\n"),
		// A zero denominator gives a plain Rat.
		PrintedCase(#"class X is Rat { }; say X.new(1,0).^name"#, "Rat\n"),
		PrintedCase(#"class X is Rat { submethod TWEAK { say 'TWEAK' }; has $.a = 3 }; say X.new(1,2).a.raku; say X.bless(:a(1)).a"#, "Any\nTWEAK\n1\n"),
		PrintedCase(#"class X is Rat { }; say X.bless.nude.raku"#, "(0, 1)\n"),
		PrintedCase(#"class X is Rat { has $.a is rw; method new($n, $d, :$a) { my $o = callwith($n, $d); $o.a = $a; $o } }; my $x = X.new(1,2,:a(3)); say $x.a, ' ', $x"#, "3 0.5\n"),
		PrintedCase(#"class X is Rat { }; my $x = X.new(1,2); say ($x + 1).^name, ($x + $x).^name, ($x * 2).^name, ' ', $x.succ.^name, (-$x).^name, $x.abs.^name, (+$x).^name, $x.Rat.^name, $x.Numeric.^name, $x.norm.^name, ' ', $x.numerator.^name"#, "RatRatRat XXXXXXX Int\n"),
		PrintedCase(#"class X is Rat { }; my $x = X.new(1,2); say $x, ' ', $x.gist, ' ', $x.FatRat.^name, ' ', $x.Num"#, "0.5 0.5 FatRat 0.5\n"),
		PrintedCase(#"class X is Rat { }; my $x = X.new(1,2); say $x == 0.5, ' ', $x === 0.5, ' ', $x eqv 0.5, ' ', $x eqv X.new(1,2), ' ', $x === X.new(1,2), ' ', $x.WHICH.Str, ' ', 0.5 ~~ $x"#, "True False False True True X|1/2 True\n"),
		PrintedCase(#"class X is Rat { has $.a is rw = 7 }; my $x = X.new(1,2); $x.a = 3; say $x.succ.a.raku, ' ', (-$x).a, ' ', $x.Numeric.a"#, "Any 3 3\n"),
		PrintedCase(#"class X is Rat { }; my $x = X.new(1,2); sub f(Rat $s) { $s.^name }; sub g(Rational $s) { $s.^name }; my Rat $v = $x; say f($x), g($x), $v.^name"#, "XXX\n"),
	]

	@Test("a subclass of Rat", arguments: NumericParentProgramTests.ratCases)
	func rats(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let ratRakuCases: [PrintedCase] = [
		PrintedCase(#"class X is Rat { }; say X.new(1,2).raku"#, "<1/2>\n")
	]

	@Test("the raku form of a Rat subclass", arguments: NumericParentProgramTests.ratRakuCases)
	func ratRaku(_ testCase: PrintedCase) {
		withKnownIssue("raku of a class derived from Rat does not give the form of a Rat") {
			try expectListProgram(testCase)
		}
	}

	static let fatCases: [PrintedCase] = [
		PrintedCase(#"class X is FatRat { has $.a = 7 }; say X.new(1,3).raku, ' ', X.new(1,3).a.raku, ' ', (X.new(1,3) + 1).^name, ' ', (X.new(1,3) + X.new(1,3)).^name; say X.new(1,2) == 0.5, ' ', X.new(1,2) === FatRat.new(1,2), ' ', X.new(1,2).WHICH.Str"#, "X.new(1, 3) Any FatRat FatRat\nTrue False X|1/2\n"),
		PrintedCase(#"class X does Rational[Int,Int] { }; say X.new(1,2).numerator, ' ', X.new(1,2) + 1, ' ', X.new(1,2), ' ', X.new(1,2) == 0.5, ' ', X.new(1,2).WHICH.Str; say X.new(1,2) ~~ Rat, ' ', X.new(1,2) ~~ Real, ' ', X.new(2,4).nude.raku"#, "1 1.5 0.5 True X|1/2\nFalse True (1, 2)\n"),
		PrintedCase(#"class X is Rational[Int,Int] { has $.a = 7 }; say X.new(1,2), ' ', X.new(1,2).a.raku"#, "0.5 Any\n"),
	]

	@Test("subclasses of FatRat and Rational", arguments: NumericParentProgramTests.fatCases)
	func fatRats(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let rationalRoleCases: [PrintedCase] = [
		PrintedCase(#"class X does Rational[Int,Int] { }; say X.new(1,2).raku"#, "Rational.new(1, 2)\n"),
		PrintedCase(#"class X is Rational[Int,Int] { }; say X.new(1,2) + 1, ' ', X.^mro.map(*.^name).join('|'), ' ', X.new(1,0).^name"#, "1.5 X|Rational[Int,Int]|Any|Mu Rat\n"),
	]

	@Test("Rational with arguments as a role and as a parent", arguments: NumericParentProgramTests.rationalRoleCases)
	func rationalRole(_ testCase: PrintedCase) {
		withKnownIssue("Rational with arguments does not work fully as a parent or a role of a class") {
			try expectListProgram(testCase)
		}
	}

	static let complexCases: [PrintedCase] = [
		PrintedCase(#"class X is Complex { has $.a = 7 }; say X.new.raku, ' ', X.new(1,2).raku, ' ', X.new(1,2,:a(1)).a.raku, ' ', X.new(:re(1), :im(2)).raku"#, "<0+0i> <1+2i> Any <0+0i>\n"),
		PrintedCase(#"class X is Complex { }; my $x = X.new(1,2); say $x.^name, ' ', ($x + 1).^name, ' ', (-$x).^name, ' ', $x.conj.^name, ' ', $x, ' ', $x.re, ' ', sprintf("%.4f", $x.abs)"#, "X Complex Complex Complex 1+2i 1 2.2361\n"),
		PrintedCase(#"class X is Complex { }; my $x = X.new(1,2); say $x == 1+2i, ' ', $x === 1+2i, ' ', $x eqv 1+2i, ' ', $x eqv X.new(1,2), ' ', $x === X.new(1,2), ' ', $x.WHICH.Str"#, "True False False True True X|1|2\n"),
	]

	@Test("a subclass of Complex", arguments: NumericParentProgramTests.complexCases)
	func complexes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let complexFailureCases: [RaisedCase] = [
		RaisedCase(#"class X is Complex { }; X.new(1)"#, "X::Multi::NoMatch", nil),
	]

	@Test("one number is not a complex", arguments: NumericParentProgramTests.complexFailureCases)
	func complexFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let bridgeCases: [PrintedCase] = [
		PrintedCase(#"class X is Real { has $.v; method Bridge { $!v.Num } }; my $x = X.new(:v(2)); say $x + 1, ' ', ($x + 1).^name, ' ', $x * $x, ' ', -$x, ' ', $x == 2, ' ', $x < 3, ' ', sprintf("%.4f", $x.sqrt)"#, "3 Num 4 -2 True True 1.4142\n"),
		PrintedCase(#"class X is Real { has $.v; method Bridge { $!v.Num } }; my $x = X.new(:v(2)); say $x.Int, ' ', $x.Num, ' ', $x.Rat, ' ', ~$x, ' ', $x.gist, ' ', $x.raku; say $x.abs.^name, ' ', $x.succ, ' ', $x ~~ Real, ' ', $x ~~ Numeric, ' ', X.^mro.map(*.^name).join(',')"#, "2 2 2 2 2 X.new(v => 2)\nX 3 True True X,Real,Any,Mu\n"),
		PrintedCase(#"class X does Real { has $.v; method Bridge { $!v.Num } }; my $x = X.new(:v(2)); say $x + 1, ' ', $x == 2, ' ', $x.floor, ' ', ?$x, ' ', +$x === $x, ' ', $x <=> 3, ' ', 2 ** $x, ' ', $x ** 2; say $x === X.new(:v(2)), ' ', $x eqv X.new(:v(2)), ' ', X.^mro.map(*.^name).join(',')"#, "3 True 2 True True Less 4 4\nFalse True X,Any,Mu\n"),
		PrintedCase(#"class X is Cool { has $.v; method Str { "42" }; method Numeric { 42 } }; my $x = X.new(:v(1)); say $x + 1, ' ', $x.chars, ' ', $x.Int, ' ', $x.uc, ' ', $x == 42, ' ', $x eq "42", ' ', $x.abs, ' ', sprintf("%s", $x), ' ', $x.gist"#, "43 2 42 42 True True 42 42 X.new(v => 1)\n"),
	]

	@Test("classes that are Real or Cool through their own methods", arguments: NumericParentProgramTests.bridgeCases)
	func bridge(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let coolFailureCases: [RaisedCase] = [
		RaisedCase(#"class X is Cool { }; X.new + 1"#, "X::Multi::NoMatch", nil),
	]

	@Test("Cool without Numeric is no number", arguments: NumericParentProgramTests.coolFailureCases)
	func coolFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
