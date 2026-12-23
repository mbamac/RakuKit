// Programs about the trigonometric and hyperbolic functions of Complex
// numbers, with their branch cuts and signed zeros, and about `atan2`.
//
// Expected values come from running the language, not from the code under
// test. The last digits depend on the system library, so ordinary values are
// compared with a tolerance; signs of zero, infinities, NaN and types are
// compared exactly.

import RakuKit
import Testing

@Suite("Programs: trigonometry of Complex numbers and atan2")
struct ComplexTrigonometryProgramTests {
	// Every function at one ordinary point, as a routine and as a method.
	static let valueCases: [PrintedCase] = [
		PrintedCase("my $z = <1+2i>; say (sin($z) - <3.165778513216168+1.959601041421606i>).abs < 1e-12; say ($z.sin - <3.165778513216168+1.959601041421606i>).abs < 1e-12; say sin($z).^name", "True\nTrue\nComplex\n"),
		PrintedCase("my $z = <1+2i>; say (cos($z) - <2.0327230070196656-3.0518977991517997i>).abs < 1e-12; say ($z.cos - <2.0327230070196656-3.0518977991517997i>).abs < 1e-12; say cos($z).^name", "True\nTrue\nComplex\n"),
		PrintedCase("my $z = <1+2i>; say (tan($z) - <0.03381282607989674+1.0147936161466338i>).abs < 1e-12; say ($z.tan - <0.03381282607989674+1.0147936161466338i>).abs < 1e-12; say tan($z).^name", "True\nTrue\nComplex\n"),
		PrintedCase("my $z = <1+2i>; say (sec($z) - <0.15117629826557727+0.22697367539372162i>).abs < 1e-12; say ($z.sec - <0.15117629826557727+0.22697367539372162i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (cosec($z) - <0.22837506559968657-0.1413630216124078i>).abs < 1e-12; say ($z.cosec - <0.22837506559968657-0.1413630216124078i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (cotan($z) - <0.03279775553375263-0.9843292264581908i>).abs < 1e-12; say ($z.cotan - <0.03279775553375263-0.9843292264581908i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (asin($z) - <0.4270785863924755+1.5285709194809978i>).abs < 1e-12; say ($z.asin - <0.4270785863924755+1.5285709194809978i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (acos($z) - <1.143717740402421-1.5285709194809978i>).abs < 1e-12; say ($z.acos - <1.143717740402421-1.5285709194809978i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (atan($z) - <1.3389725222944935+0.4023594781085251i>).abs < 1e-12; say ($z.atan - <1.3389725222944935+0.4023594781085251i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (asec($z) - <1.3844782726870808+0.39656823011232917i>).abs < 1e-12; say ($z.asec - <1.3844782726870808+0.39656823011232917i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (acosec($z) - <0.18631805410781577-0.39656823011232917i>).abs < 1e-12; say ($z.acosec - <0.18631805410781577-0.39656823011232917i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (acotan($z) - <0.23182380450040307-0.402359478108525i>).abs < 1e-12; say ($z.acotan - <0.23182380450040307-0.402359478108525i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (sinh($z) - <-0.4890562590412937+1.4031192506220405i>).abs < 1e-12; say ($z.sinh - <-0.4890562590412937+1.4031192506220405i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (cosh($z) - <-0.64214812471552+1.0686074213827783i>).abs < 1e-12; say ($z.cosh - <-0.64214812471552+1.0686074213827783i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (tanh($z) - <1.16673625724092-0.24345820118572517i>).abs < 1e-12; say ($z.tanh - <1.16673625724092-0.24345820118572517i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (sech($z) - <-0.41314934426694-0.6875274386554789i>).abs < 1e-12; say ($z.sech - <-0.41314934426694-0.6875274386554789i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (cosech($z) - <-0.22150093085050945-0.6354937992539i>).abs < 1e-12; say ($z.cosech - <-0.22150093085050945-0.6354937992539i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (cotanh($z) - <0.8213297974938517+0.17138361290918497i>).abs < 1e-12; say ($z.cotanh - <0.8213297974938517+0.17138361290918497i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (asinh($z) - <1.4693517443681852+1.0634400235777521i>).abs < 1e-12; say ($z.asinh - <1.4693517443681852+1.0634400235777521i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (acosh($z) - <1.528570919480998+1.1437177404024204i>).abs < 1e-12; say ($z.acosh - <1.528570919480998+1.1437177404024204i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (atanh($z) - <0.17328679513998635+1.1780972450961724i>).abs < 1e-12; say ($z.atanh - <0.17328679513998635+1.1780972450961724i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (asech($z) - <0.39656823011232917-1.3844782726870808i>).abs < 1e-12; say ($z.asech - <0.39656823011232917-1.3844782726870808i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (acosech($z) - <0.21561241855582963-0.401586391667806i>).abs < 1e-12; say ($z.acosech - <0.21561241855582963-0.401586391667806i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <1+2i>; say (acotanh($z) - <0.1732867951399863-0.3926990816987242i>).abs < 1e-12; say ($z.acotanh - <0.1732867951399863-0.3926990816987242i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("my $z = <-0.5+0.3i>; say (sin($z) - <-0.5011619801599462+0.2672416992709515i>).abs < 1e-12; say (atanh($z) - <-0.4822401476853849+0.3689075300602324i>).abs < 1e-12; say (acosh($z) - <-0.3342998177749379-2.063835567380515i>).abs < 1e-12; say (cotanh($z) - <-1.6373519300745882-0.7866895035639896i>).abs < 1e-12", "True\nTrue\nTrue\nTrue\n"),
	]

	@Test("every function of a Complex", arguments: ComplexTrigonometryProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let branchCutCases: [PrintedCase] = [
		PrintedCase("say (asin(<2+0i>) - <1.5707963267948966-1.3169578969248166i>).abs < 1e-12; say (asin(<-2+0i>) - <-1.5707963267948966+1.3169578969248164i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (acos(<2+0i>) - <0+1.3169578969248166i>).abs < 1e-12; say (acos(<-2+0i>) - <3.141592653589793-1.3169578969248164i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (acosh(<-2+0i>) - <-1.3169578969248164+3.141592653589793i>).abs < 1e-12; say (acosh(<2+0i>) - <1.3169578969248166+0i>).abs < 1e-12; say (acosh(<0+0i>) - <0+1.5707963267948966i>).abs < 1e-12", "True\nTrue\nTrue\n"),
		PrintedCase("say (atanh(<2+0i>) - <0.5493061443340549+1.5707963267948966i>).abs < 1e-12; say (atanh(<-2+0i>) - <-0.5493061443340549+1.5707963267948966i>).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (asech(<-1+0i>) - <0+3.141592653589793i>).abs < 1e-12; say (asech(<2+0i>) - <0+1.0471975511965976i>).abs < 1e-12; say (asec(<-2+0i>) - <2.0943951023931957+0i>).abs < 1e-12", "True\nTrue\nTrue\n"),
		PrintedCase("say atanh(<1+0i>).Str; say atanh(<-1+0i>).Str; say atan(<0+1i>).Str; say atan(<0-1i>).Str", "NaN+NaN\\i\n-Inf+0i\n0+Inf\\i\n0-Inf\\i\n"),
	]

	@Test("on which side of a branch cut a value lies", arguments: ComplexTrigonometryProgramTests.branchCutCases)
	func branchCuts(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let specialValueCases: [PrintedCase] = [
		PrintedCase("say <-0+0i>.sin.Str; say <0-0i>.sin.Str; say Complex.new(-0e0, -0e0).sin.Str", "0+0i\n0-0i\n0-0i\n"),
		PrintedCase("say <-0+0i>.cos.Str; say <0-0i>.cos.Str; say Complex.new(-0e0, -0e0).cos.Str", "1+0i\n1+0i\n1-0i\n"),
		PrintedCase("say <-0+0i>.atan.Str; say <0-0i>.atan.Str; say Complex.new(-0e0, -0e0).atan.Str", "-0+0i\n0+0i\n-0+0i\n"),
		PrintedCase("say <-0+0i>.atanh.Str; say <0-0i>.atanh.Str; say Complex.new(-0e0, -0e0).atanh.Str", "0+0i\n0-0i\n0-0i\n"),
		PrintedCase("for <0+0i>, <-0+0i>, <0-0i> -> $z { say $z.sinh.Str, ' ', $z.tanh.Str, ' ', $z.asin.Str, ' ', $z.asinh.Str }", "0-0i 0-0i 0+0i 0+0i\n0-0i 0-0i 0+0i 0+0i\n0-0i 0-0i 0+0i 0+0i\n"),
		// A NaN in either part spoils both.
		PrintedCase("my $z = Complex.new(NaN, 0); say (sin($z), cos($z), tan($z), sec($z), cosec($z), cotan($z), asin($z), acos($z), atan($z), asec($z), acosec($z), acotan($z))».Str.unique", "(NaN+NaN\\i)\n"),
		PrintedCase("my $z = Complex.new(1, NaN); say (sinh($z), cosh($z), tanh($z), sech($z), cosech($z), cotanh($z), asinh($z), acosh($z), atanh($z), asech($z), acosech($z), acotanh($z))».Str.unique", "(NaN+NaN\\i)\n"),
		// Dividing by a zero Complex gives NaN and never dies.
		PrintedCase("my $z = <0+0i>; say (cosec($z), cotan($z), asec($z), acosec($z), acotan($z), cosech($z), cotanh($z), asech($z), acosech($z), acotanh($z))».Str.unique", "(NaN+NaN\\i)\n"),
		PrintedCase("say Complex.new(0, Inf).sin.Str; say Complex.new(0, -Inf).sin.Str; say Complex.new(1, Inf).sin.Str", "NaN+Inf\\i\nNaN-Inf\\i\nInf+Inf\\i\n"),
		PrintedCase("say Complex.new(0, Inf).cos.Str; say Complex.new(1, Inf).cos.Str", "Inf+NaN\\i\nInf-Inf\\i\n"),
		PrintedCase("say Complex.new(Inf, 0).atan.Str.starts-with('1.57079632679'); say Complex.new(-Inf, 0).atan.Str.starts-with('-1.57079632679'); say Complex.new(Inf, 0).atan.im.isNaN; say Complex.new(Inf, 0).tanh.Str", "True\nTrue\nTrue\nNaN+NaN\\i\n"),
		// The square in the formulas overflows.
		PrintedCase("say asin(Complex.new(1e200, 1)).Str; say acosec(Complex.new(1e200, 1)).Str", "NaN+NaN\\i\n0+0i\n"),
	]

	@Test("signed zeros, NaN, infinities and overflow of a Complex", arguments: ComplexTrigonometryProgramTests.specialValueCases)
	func specialValues(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let quadrantCases: [PrintedCase] = [
		PrintedCase("say atan2(1, 1) == pi/4; say atan2(1, -1) == 3*pi/4; say atan2(-1, 1) == -pi/4; say atan2(-1, -1) == -3*pi/4", "True\nTrue\nTrue\nTrue\n"),
		PrintedCase("say atan2(1, 0) == pi/2; say atan2(-1, 0) == -pi/2; say atan2(0, -1) == pi; say atan2(0, 1).raku", "True\nTrue\nTrue\n0e0\n"),
		// Signed zeros.
		PrintedCase("say atan2(0e0, 0e0).raku; say atan2(-0e0, 0e0).raku; say atan2(0e0, -0e0) == pi; say atan2(-0e0, -0e0) == -pi", "0e0\n-0e0\nTrue\nTrue\n"),
		PrintedCase("say atan2(-0e0, 1e0).raku; say atan2(-0e0, -1e0) == -pi; say atan2(-1e0, Inf).raku; say atan2(1e0, Inf).raku", "-0e0\nTrue\n-0e0\n0e0\n"),
		PrintedCase("say atan2(Inf, Inf) == pi/4; say atan2(Inf, -Inf) == 3*pi/4; say atan2(-Inf, 1) == -pi/2; say atan2(1, -Inf) == pi; say atan2(NaN, 1).raku; say atan2(1, NaN).raku", "True\nTrue\nTrue\nTrue\nNaN\nNaN\n"),
		PrintedCase("say atan2(0, 0).raku; say (atan2(1, 2) - 0.4636476090008061e0).abs < 1e-12", "0e0\nTrue\n"),
		// With one argument the second is 1.
		PrintedCase("say (atan2(10) - 1.4711276743037347e0).abs < 1e-12; say atan2(1) == pi/4; say 1.atan2 == pi/4; say (-0e0).atan2.raku", "True\nTrue\nTrue\n-0e0\n"),
		PrintedCase("say atan2(1.5, 2e0).^name; say (1.5.atan2(2) - 0.6435011087932844e0).abs < 1e-12; say atan2(10**400, 10**401) == pi/4", "Num\nTrue\nTrue\n"),
		PrintedCase("say atan2('1', 1) == pi/4; say atan2(<1>, FatRat.new(1, 1)) == pi/4; say atan2(True, <1.0>) == pi/4; say atan2((7,), 1) == pi/4; say '1'.atan2('1') == pi/4", "True\nTrue\nTrue\nTrue\nTrue\n"),
		PrintedCase("class R does Real { method Bridge { 1e0 } }; say atan2(R.new, 1) == pi/4; say atan2(1, R.new) == pi/4; say R.new.atan2(R.new) == pi/4; say 1.atan2(R.new) == pi/4", "True\nTrue\nTrue\nTrue\n"),
		PrintedCase("class R is Real { multi method Bridge() { 1e0 } }; say atan2(R.new, 1) == pi/4; say atan2(1, R.new) == pi/4; say R.new.atan2 == pi/4", "True\nTrue\nTrue\n"),
		PrintedCase("class C is Cool { method Numeric { 1 } }; say atan2(C.new, C.new) == pi/4", "True\n"),
		PrintedCase("class N { method Numeric { 1 } }; say atan2(N.new, 1) == pi/4; say atan2(1, N.new) == pi/4; say '1'.atan2(N.new) == pi/4; try { 1.atan2(N.new).sink; CATCH { default { say .^name } } }", "True\nTrue\nTrue\nX::Multi::NoMatch\n"),
		PrintedCase("try { atan2('a', 1).sink; CATCH { default { say .^name } } }; try { atan2(1, 'a').sink; CATCH { default { say .^name } } }", "X::Str::Numeric\nX::Str::Numeric\n"),
		// A Complex with no imaginary part counts as a real number.
		PrintedCase("say atan2(<1+0i>, 1) == pi/4; say atan2(1, <1+0i>) == pi/4", "True\nTrue\n"),
		PrintedCase("try { atan2(<1+1i>, 1).sink; CATCH { default { say .^name; say .target.^name } } }; try { atan2(1, <1+1i>).sink; CATCH { default { say .^name } } }", "X::Numeric::Real\nReal\nX::Numeric::Real\n"),
	]

	@Test("atan2 by quadrant, with signed zeros, one argument and mixed types", arguments: ComplexTrigonometryProgramTests.quadrantCases)
	func atan2(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
