// Programs about corners of the number types: type objects and subsets,
// `polymod` with fractions, subclasses of `Int`, classes that do `Real` as
// keys, operands and receivers, complex keys of sets and hashes, words in
// angles that are numbers, and the captures of the allomorphs.
//
// Expected values come from running the language, not from the code under
// test. Where the interpreter is meant to differ, the case says so.

import RakuKit
import Testing

@Suite("Programs: number functions, corners")
struct NumberCornerProgramTests {
	static let cases: [PrintedCase] = [
		// A divisor that is no integer takes the remainder and the quotient of
		// fractions, also for the divisors after it; the language itself gives
		// other remainders here.
		PrintedCase("say 100.polymod(7.5, 2).raku; say 100.polymod(7.5, 2, 3).raku", "(2.5, 1.0, 6.0).Seq\n(2.5, 1.0, 0, 2.0).Seq\n"),
		PrintedCase("say '-0'.Num; say '−0'.Num; say '-0'.Num.raku", "-0\n-0\n-0e0\n"),
		PrintedCase("say \"abc\".comb.^name; say \"abc\".comb.WHAT", "Seq\n(Seq)\n"),
		PrintedCase("say Int.Numeric; say Rat.Numeric.raku; say FatRat.Numeric.raku", "0\n0.0\nFatRat.new(0, 1)\n"),
		PrintedCase("class N does Numeric { has $.v = 3; method new() { self.bless } }; say N.Numeric.^name", "N\n"),
		PrintedCase("say UInt ~~ UInt; my $u = UInt; say $u ~~ UInt; say Int ~~ UInt; say 3 ~~ UInt; say -3 ~~ UInt", "True\nTrue\nTrue\nTrue\nFalse\n"),
		PrintedCase("subset P of Int where * > 0; my $p = P; say P ~~ P; say $p ~~ P; say P ~~ Int; say 0 ~~ P; say 2 ~~ P", "True\nTrue\nTrue\nFalse\nTrue\n"),
		PrintedCase("class F is Int {}; my $f = F.new(5); say $f.floor.^name; say $f.round.^name; say $f.narrow.^name; say $f.succ.^name; say $f.raku", "F\nF\nF\nInt\n5\n"),
		PrintedCase("try { say 1.5.floor(0.1); CATCH { default { say 'died' } } }; say 1.5.base-repeating.raku; say 5.0.base-repeating.raku", "died\n(\"1.5\", \"\")\n(\"5\", \"\")\n"),
		PrintedCase("try { say FatRat.new(1,3).Rat('0.1'); CATCH { default { say 'died' } } }", "died\n"),
		PrintedCase("try { say (1+2i) div 2; CATCH { default { say .^name; say .target.^name } } }", "X::Numeric::Real\nInt\n"),
		PrintedCase("try { say (1+2i) gcd 2; CATCH { default { say .^name } } }; say (5+0i) gcd 10", "X::Numeric::Real\n5\n"),
		PrintedCase("say Int.new('12'); try { say Int.new(1,2,3); CATCH { default { say .^name } } }", "12\nX::Multi::NoMatch\n"),
		PrintedCase("say rand.^name; say 5.rand.^name; say (-5).rand <= 0; say <42>.rand < 42; say (Cool).Int; say Nil.Int", "Num\nNum\nTrue\nTrue\n0\n0\n"),
		PrintedCase("try { say Inf mod 2; CATCH { default { say .^name } } }; try { say Inf div 2; CATCH { default { say .^name } } }", "X::Numeric::CannotConvert\nX::Numeric::CannotConvert\n"),
	]

	@Test("type objects, subsets, subclasses of Int and odd arguments", arguments: NumberCornerProgramTests.cases)
	func corners(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let realCases: [PrintedCase] = [
		// What `Bridge` answers counts as a Num, also when it is an Int.
		PrintedCase("class R does Real { method Bridge { 2 } }; say R.new + 1; say R.new * R.new; say R.new / 4; say (R.new + 1).raku", "3\n4\n0.5\n3e0\n"),
		PrintedCase("class R does Real { }; try { say R + 1; CATCH { default { say .^name } } }", "X::Numeric::Uninitialized\n"),
		PrintedCase("class F does Real { method Bridge { -2 }; method a { self.Real::abs } }; say F.new.a", "2\n"),
	]

	@Test("a class that does Real, with an Int for a Bridge, as a type object and qualified", arguments: NumberCornerProgramTests.realCases)
	func real(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let complexCases: [PrintedCase] = [
		PrintedCase("say set(1+2i, 1+2i).elems; say set(Complex.new(0e0,0e0), Complex.new(-0e0,0e0)).elems; say set(Complex.new(NaN,0), Complex.new(NaN,0)).elems", "1\n2\n1\n"),
		PrintedCase("my %h{Any}; %h{1+2i} = 1; %h{1+2i}++; say %h{1+2i}; say %h.elems", "2\n1\n"),
		PrintedCase("say [+] 1+2i; say [*] 1+2i; say [-] 1+2i; say [+] (1+2i, 3)", "1+2i\n1+2i\n1+2i\n4+2i\n"),
		PrintedCase("try { (1+2i) < 1; CATCH { default { say .^name; say .source ~~ Complex; say .message } } }", "X::Numeric::Real\nTrue\nCannot convert 1+2i to Real: imaginary part not zero\n"),
		PrintedCase("say (Complex + 1).raku; say (1+2i).clone === 1+2i", "<1+0i>\nTrue\n"),
		PrintedCase("my $*TOLERANCE = 1e-3; for 1..3 -> $k { say 1+1e-4i < 2; try { say 1+1e-2i < 2; CATCH { default { say .^name } } } }", "True\nX::Numeric::Real\nTrue\nX::Numeric::Real\nTrue\nX::Numeric::Real\n"),
		PrintedCase("my $n = 0; { my $*TOLERANCE = 1e-3; while $n < 3 && 1+1e-4i < 2 { $n++ } }; say $n", "3\n"),
	]

	@Test("complex keys, reductions, the error of a comparison and the tolerance in a loop", arguments: NumberCornerProgramTests.complexCases)
	func complex(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeCases: [PrintedCase] = [
		PrintedCase("my $v = Failure.new('x'); say $v ~~ Failure:D; say $v ~~ Failure:U; say $v.handled; $v.so", "True\nFalse\nFalse\n"),
		PrintedCase("sub d(Any:D $x) { 'D' }; sub u(Any:U $x) { 'U' }; my $f = Failure.new('x'); say d($f); try { u($f); CATCH { default { say 'died' } } }; $f.so", "D\ndied\n"),
		// Both kinds are called twice in turn: the choice remembered for the
		// type object is not the one for the object.
		PrintedCase("multi m(Any:D $x) { 'D' }; multi m(Any:U $x) { 'U' }; my $f = Failure.new('x'); say m($f); say m(Failure); say m($f); say m(Failure); say m(3); say m(Int); $f.so", "D\nU\nD\nU\nD\nU\n"),
		PrintedCase("sub fd(Failure:D $x) { 'FD' }; sub md(Mu:D $x) { 'MD' }; my $f = Failure.new('x'); say fd($f); say md($f); say $f.handled; try { fd(Failure); CATCH { default { say .^name } } }; $f.so", "FD\nMD\nFalse\nX::Parameter::InvalidConcreteness\n"),
		// The type object of a subset belongs to it wherever a type is asked for.
		PrintedCase("subset P of Int where * > 0; sub f(P $x) { 'ok' }; say f(P); my P $v = P; say $v.^name; class C { has P $.a }; say C.new(a => P).a.^name", "ok\nP\nP\n"),
		// A class with a number role: its own `Numeric` comes before `Bridge`,
		// and a class that does `Rational` counts as a `Rat`.
		PrintedCase("class R does Real { multi method Numeric { 7 }; method Bridge { 2e0 } }; say R.new + 1; class Q does Rational[Int,Int] { }; my $q = Q.new(1, 2); say $q.Numeric.^name; say ($q + 1).^name", "8\nRat\nRat\n"),
		PrintedCase("say True.^roles; say Bool.^roles", "()\n()\n"),
		PrintedCase("class Foo is Int { }; say Foo.new(5).abs.^name; say abs(Foo.new(5)).^name; say Foo.new(-5).abs.^name; say abs(Foo.new(2**70)).^name", "Int\nInt\nInt\nInt\n"),
	]

	@Test("smileys and a Failure, subsets as parameter types, number roles of classes, and plain absolute values", arguments: NumberCornerProgramTests.typeCases)
	func types(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let captureCases: [PrintedCase] = [
		PrintedCase("say <1/2>.Capture.raku; my %h = <1+2i>.Capture.hash; say %h.keys.sort; say %h<re>, %h<im>", "\\(:denominator(2), :numerator(1))\n(im re)\n12\n"),
		PrintedCase("my $a = RatStr.new(0.5, 'x'); say $a.Capture.hash<numerator>", "1\n"),
		PrintedCase("try { say <42>.Capture; CATCH { default { say 'died' } } }; try { say <4e0>.Capture; CATCH { default { say 'died' } } }", "died\ndied\n"),
		PrintedCase("say Duration.new(255).base(16); say Duration.new(1.5).base(2)", "FF\n1.1\n"),
	]

	@Test("Capture of an allomorph follows its number, and a Duration has base", arguments: NumberCornerProgramTests.captureCases)
	func captures(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: words in angles that are numbers")
struct NumberWordProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say <1+2i>.^name; say < 1+2i >.^name; say <1+2i >.^name; say <2i>.^name; say <1/2+3i>.^name", "Complex\nComplexStr\nComplexStr\nComplexStr\nComplexStr\n"),
		PrintedCase("say <1+2i>.raku; say <1.5-2.5i>.raku; say <1e3+2i>.raku; say <.5+.5i>.raku; say <0b1+0o7i>.raku", "<1+2i>\n<1.5-2.5i>\n<1000+2i>\n<0.5+0.5i>\n<1+7i>\n"),
		PrintedCase("say <−5−1i> == -5-1i; say <5−1i>.raku; say <−1/2>.raku", "True\n<5-1i>\n-0.5\n"),
		PrintedCase("say <-0-0i>.re.raku, <-0-0i>.im.raku; say <-0-0i> === <+0-0i>", "-0e0-0e0\nFalse\n"),
		PrintedCase(#"say <Inf-Inf\i>.raku; say <1+Inf\i>.raku; say <NaN+1i>.raku"#, "<Inf-Inf\\i>\n<1+Inf\\i>\n<NaN+1i>\n"),
		PrintedCase("say <1+-2i>.raku; say <1+2I>.raku; say <1/2/3>.raku", "\"1+-2i\"\n\"1+2I\"\n\"1/2/3\"\n"),
		PrintedCase("say <1/2>.^name; say < 1/2 >.^name; say <1/2 >.^name; say <0x10/2>.raku; say <1/0>.raku", "Rat\nRatStr\nRatStr\n8.0\n<1/0>\n"),
		PrintedCase("say «1/2».^name; say <<1+2i>>.^name; say (1, <1+2i>)[1].^name", "RatStr\nComplexStr\nComplex\n"),
		// Numbers with an explicit radix; the language makes RatStr of these.
		PrintedCase("say <:13<01>/:13<07>>.^name; say <:12<1a>/:12<7b>>.^name", "Rat\nRat\n"),
		PrintedCase("my Complex $x = <1+2i>; my Rat $y = <1/2>; say 'ok'", "ok\n"),
		PrintedCase("try { EVAL 'my Int $x = <42+0i>'; CATCH { default { say .^name; say .valuetype; say .suggestiontype } } }", "X::Syntax::Number::LiteralType\nComplex\nNumeric\n"),
		PrintedCase("try { EVAL 'my Int $x = <1/2>'; CATCH { default { say .^name; say .valuetype; say .suggestiontype } } }", "X::Syntax::Number::LiteralType\nRat\nReal\n"),
		PrintedCase("try { EVAL 'my int $n; $n = <42+0i>'; CATCH { default { say .^name } } }; try { EVAL 'my num $n; $n = <42+0i>'; CATCH { default { say .^name } } }", "X::Syntax::Number::LiteralType\nX::Syntax::Number::LiteralType\n"),
		PrintedCase("try { my Int $x = < 42+0i >; CATCH { default { say .^name } } }", "X::TypeCheck::Assignment\n"),
	]

	@Test("a word that spells a number is that number, another one an allomorph or a string", arguments: NumberWordProgramTests.cases)
	func words(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
