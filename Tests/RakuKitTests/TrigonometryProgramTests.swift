// Programs about the trigonometric and hyperbolic functions of real numbers:
// values, inverses, poles and the other edges, the type of the result, the
// forms of a call, and the constants `pi`, `tau` and `e`.
//
// Expected values come from running the language, not from the code under
// test. The last digits of an ordinary value depend on the system library, so
// those are compared with a tolerance; zeros with their sign, infinities, NaN
// and types are compared exactly.

import RakuKit
import Testing

/// Runs a program that must fail, and checks the class of the exception and a
/// piece of its message.
private func expectFailure(_ errorCase: ErrorCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(errorCase.source)
	#expect(
		result.error?.typeName.hasPrefix(errorCase.typeName) == true,
		"\(errorCase.source.debugDescription): \(String(describing: result.error))", sourceLocation: sourceLocation)
	#expect(
		result.error?.message.contains(errorCase.fragment) == true,
		"\(errorCase.source.debugDescription): \(String(describing: result.error?.message))", sourceLocation: sourceLocation)
}

@Suite("Programs: trigonometry of real numbers")
struct TrigonometryProgramTests {
	// Each function as a routine and as a method, at one point.
	static let valueCases: [PrintedCase] = [
		PrintedCase("my $x = 0.5e0; say (sin($x) - 0.479425538604203e0).abs < 1e-12; say ($x.sin - 0.479425538604203e0).abs < 1e-12; say sin($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (cos($x) - 0.8775825618903728e0).abs < 1e-12; say ($x.cos - 0.8775825618903728e0).abs < 1e-12; say cos($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (tan($x) - 0.5463024898437905e0).abs < 1e-12; say ($x.tan - 0.5463024898437905e0).abs < 1e-12; say tan($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (sec($x) - 1.139493927324549e0).abs < 1e-12; say ($x.sec - 1.139493927324549e0).abs < 1e-12; say sec($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (cosec($x) - 2.085829642933488e0).abs < 1e-12; say ($x.cosec - 2.085829642933488e0).abs < 1e-12; say cosec($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (cotan($x) - 1.830487721712452e0).abs < 1e-12; say ($x.cotan - 1.830487721712452e0).abs < 1e-12; say cotan($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (asin($x) - 0.5235987755982988e0).abs < 1e-12; say ($x.asin - 0.5235987755982988e0).abs < 1e-12; say asin($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (acos($x) - 1.0471975511965976e0).abs < 1e-12; say ($x.acos - 1.0471975511965976e0).abs < 1e-12; say acos($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (atan($x) - 0.46364760900080615e0).abs < 1e-12; say ($x.atan - 0.46364760900080615e0).abs < 1e-12; say atan($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 2e0; say (asec($x) - 1.0471975511965976e0).abs < 1e-12; say ($x.asec - 1.0471975511965976e0).abs < 1e-12; say asec($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 2e0; say (acosec($x) - 0.5235987755982988e0).abs < 1e-12; say ($x.acosec - 0.5235987755982988e0).abs < 1e-12; say acosec($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 2e0; say (acotan($x) - 0.46364760900080615e0).abs < 1e-12; say ($x.acotan - 0.46364760900080615e0).abs < 1e-12; say acotan($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (sinh($x) - 0.5210953054937474e0).abs < 1e-12; say ($x.sinh - 0.5210953054937474e0).abs < 1e-12; say sinh($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (cosh($x) - 1.1276259652063807e0).abs < 1e-12; say ($x.cosh - 1.1276259652063807e0).abs < 1e-12; say cosh($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (tanh($x) - 0.46211715726000974e0).abs < 1e-12; say ($x.tanh - 0.46211715726000974e0).abs < 1e-12; say tanh($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (sech($x) - 0.886818883970074e0).abs < 1e-12; say ($x.sech - 0.886818883970074e0).abs < 1e-12; say sech($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (cosech($x) - 1.9190347513349437e0).abs < 1e-12; say ($x.cosech - 1.9190347513349437e0).abs < 1e-12; say cosech($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (cotanh($x) - 2.163953413738653e0).abs < 1e-12; say ($x.cotanh - 2.163953413738653e0).abs < 1e-12; say cotanh($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (asinh($x) - 0.48121182505960347e0).abs < 1e-12; say ($x.asinh - 0.48121182505960347e0).abs < 1e-12; say asinh($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 2e0; say (acosh($x) - 1.3169578969248166e0).abs < 1e-12; say ($x.acosh - 1.3169578969248166e0).abs < 1e-12; say acosh($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (atanh($x) - 0.5493061443340549e0).abs < 1e-12; say ($x.atanh - 0.5493061443340549e0).abs < 1e-12; say atanh($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 0.5e0; say (asech($x) - 1.3169578969248166e0).abs < 1e-12; say ($x.asech - 1.3169578969248166e0).abs < 1e-12; say asech($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 2e0; say (acosech($x) - 0.48121182505960347e0).abs < 1e-12; say ($x.acosech - 0.48121182505960347e0).abs < 1e-12; say acosech($x).^name", "True\nTrue\nNum\n"),
		PrintedCase("my $x = 2e0; say (acotanh($x) - 0.5493061443340549e0).abs < 1e-12; say ($x.acotanh - 0.5493061443340549e0).abs < 1e-12; say acotanh($x).^name", "True\nTrue\nNum\n"),
	]

	@Test("every function as a routine and as a method", arguments: TrigonometryProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let inverseCases: [PrintedCase] = [
		PrintedCase("say (sin(asin(0.3e0)) - 0.3).abs < 1e-12; say (asin(sin(0.3e0)) - 0.3).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (cos(acos(0.3e0)) - 0.3).abs < 1e-12; say (acos(cos(0.3e0)) - 0.3).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (tan(atan(3e0)) - 3).abs < 1e-12; say (atan(tan(0.3e0)) - 0.3).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (sec(asec(3e0)) - 3).abs < 1e-12; say (asec(sec(0.3e0)) - 0.3).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (cosec(acosec(3e0)) - 3).abs < 1e-12; say (acosec(cosec(0.3e0)) - 0.3).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (cotan(acotan(3e0)) - 3).abs < 1e-12; say (acotan(cotan(0.3e0)) - 0.3).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (sinh(asinh(3e0)) - 3).abs < 1e-12; say (asinh(sinh(0.3e0)) - 0.3).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (cosh(acosh(3e0)) - 3).abs < 1e-12; say (acosh(cosh(0.3e0)) - 0.3).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (tanh(atanh(0.3e0)) - 0.3).abs < 1e-12; say (atanh(tanh(0.3e0)) - 0.3).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (sech(asech(0.3e0)) - 0.3).abs < 1e-12; say (asech(sech(0.3e0)) - 0.3).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (cosech(acosech(3e0)) - 3).abs < 1e-12; say (acosech(cosech(0.3e0)) - 0.3).abs < 1e-12", "True\nTrue\n"),
		PrintedCase("say (cotanh(acotanh(3e0)) - 3).abs < 1e-12; say (acotanh(cotanh(0.3e0)) - 0.3).abs < 1e-12", "True\nTrue\n"),
	]

	@Test("an inverse undoes its function", arguments: TrigonometryProgramTests.inverseCases)
	func inverses(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let edgeCases: [PrintedCase] = [
		// Zero keeps its sign where the function is odd.
		PrintedCase("say (sin(0e0), tan(0e0), asin(0e0), atan(0e0), sinh(0e0), tanh(0e0), asinh(0e0), atanh(0e0))».raku.join(' ')", "0e0 0e0 0e0 0e0 0e0 0e0 0e0 0e0\n"),
		PrintedCase("say (sin(-0e0), tan(-0e0), asin(-0e0), atan(-0e0), sinh(-0e0), tanh(-0e0), asinh(-0e0), atanh(-0e0))».raku.join(' ')", "-0e0 -0e0 -0e0 -0e0 -0e0 -0e0 -0e0 -0e0\n"),
		PrintedCase("say (cos(0e0), sec(0e0), cosh(0e0), sech(0e0), cos(-0e0), sec(-0e0), cosh(-0e0), sech(-0e0))».raku.join(' ')", "1e0 1e0 1e0 1e0 1e0 1e0 1e0 1e0\n"),
		PrintedCase("say (cosec(0e0), cotan(0e0), cosech(0e0), cotanh(0e0), cosec(-0e0), cotan(-0e0), cosech(-0e0), cotanh(-0e0))».raku.join(' ')", "Inf Inf Inf Inf -Inf -Inf -Inf -Inf\n"),
		PrintedCase("say (asec(0e0), acosec(0e0), acosh(0e0), asec(-0e0), acosec(-0e0), acosh(-0e0))».raku.join(' ')", "NaN NaN NaN NaN NaN NaN\n"),
		PrintedCase("say acos(0e0) == pi/2; say acos(-0e0) == pi/2; say acotan(0e0) == pi/2; say acotan(-0e0) == -pi/2", "True\nTrue\nTrue\nTrue\n"),
		// The infinities.
		PrintedCase("say (sin(Inf), cos(Inf), tan(Inf), sec(Inf), cosec(Inf), cotan(Inf), asin(Inf), acos(Inf), atanh(Inf), asech(Inf))».raku.join(' ')", "NaN NaN NaN NaN NaN NaN NaN NaN NaN NaN\n"),
		PrintedCase("say (sin(-Inf), cos(-Inf), tan(-Inf), sec(-Inf), cosec(-Inf), cotan(-Inf), asin(-Inf), acos(-Inf), acosh(-Inf), atanh(-Inf), asech(-Inf))».raku.join(' ')", "NaN NaN NaN NaN NaN NaN NaN NaN NaN NaN NaN\n"),
		PrintedCase("say (acosec(Inf), acotan(Inf), sinh(Inf), cosh(Inf), tanh(Inf), sech(Inf), cosech(Inf), cotanh(Inf), asinh(Inf), acosh(Inf), acosech(Inf), acotanh(Inf))».raku.join(' ')", "0e0 0e0 Inf Inf 1e0 0e0 0e0 1e0 Inf Inf 0e0 0e0\n"),
		PrintedCase("say (acosec(-Inf), acotan(-Inf), sinh(-Inf), cosh(-Inf), tanh(-Inf), sech(-Inf), cosech(-Inf), cotanh(-Inf), asinh(-Inf), acosech(-Inf), acotanh(-Inf))».raku.join(' ')", "-0e0 -0e0 -Inf Inf -1e0 0e0 -0e0 -1e0 -Inf -0e0 -0e0\n"),
		PrintedCase("say atan(Inf) == pi/2; say atan(-Inf) == -pi/2; say asec(Inf) == pi/2; say asec(-Inf) == pi/2", "True\nTrue\nTrue\nTrue\n"),
		PrintedCase("say cosech(-Inf).Str; say asinh(-0e0).Str; say (-0e0).asinh.Str", "-0\n-0\n-0\n"),
		// NaN stays NaN.
		PrintedCase("say (sin(NaN), cos(NaN), tan(NaN), sec(NaN), cosec(NaN), cotan(NaN), asin(NaN), acos(NaN), atan(NaN), asec(NaN), acosec(NaN), acotan(NaN)).grep(*.isNaN).elems", "12\n"),
		PrintedCase("say (sinh(NaN), cosh(NaN), tanh(NaN), sech(NaN), cosech(NaN), cotanh(NaN), asinh(NaN), acosh(NaN), atanh(NaN), asech(NaN), acosech(NaN), acotanh(NaN)).grep(*.isNaN).elems", "12\n"),
		// Outside the domain of a real function the result is NaN, never a Complex.
		PrintedCase("say (asin(2), acos(2), asec(0.5), acosec(0.5), acosh(0.5), acosh(-1), atanh(2), atanh(-2), acotanh(0.5), asech(2), asech(-1))».raku.join(' ')", "NaN NaN NaN NaN NaN NaN NaN NaN NaN NaN NaN\n"),
		// Poles.
		PrintedCase("say (atanh(1), atanh(-1), acotanh(1), acotanh(-1), asech(1e-200), acosech(1e-200))».raku.join(' ')", "Inf -Inf Inf -Inf Inf Inf\n"),
		// The inverse hyperbolic functions follow the logarithm formulas, which overflow early and lose small arguments.
		PrintedCase("say (asinh(1e200), asinh(-1e200), acosh(1e200), asinh(1.5e154), sinh(711e0))».raku.join(' ')", "Inf -Inf Inf Inf Inf\n"),
		PrintedCase("say asinh(1e-200).raku; say (atanh(1e-08) - 9.999999950247593e-09).abs < 1e-20; say (asinh(1e-08) - 9.999999889225291e-09).abs < 1e-20", "0e0\nTrue\nTrue\n"),
		PrintedCase("for 1, 2.5, 10**20, 10**40 -> $x { say -$x.asinh == asinh(-$x) }", "True\nTrue\nTrue\nTrue\n"),
		// A native number in a variable follows the same rules.
		PrintedCase("my num $x = -0e0; say cosech($x).raku; say cotanh($x).raku; say sin($x).raku", "-Inf\n-Inf\n-0e0\n"),
		PrintedCase("my num $x = 0e0; say cosech($x).raku; say cotanh($x).raku", "Inf\nInf\n"),
	]

	@Test("poles, the outside of a domain, signed zeros, infinities and NaN", arguments: TrigonometryProgramTests.edgeCases)
	func edges(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let divisionByZeroCases: [PrintedCase] = [
		PrintedCase("for &asech, &acosech, &acotanh -> &f { try { f(0e0).sink; CATCH { default { say .^name; say .message } } } }", "X::Numeric::DivideByZero\nAttempt to divide 1 by zero using /\nX::Numeric::DivideByZero\nAttempt to divide 1 by zero using /\nX::Numeric::DivideByZero\nAttempt to divide 1 by zero using /\n"),
		PrintedCase("for &asech, &acosech, &acotanh -> &f { for -0e0, 0, 0.0, '0' -> $x { try { f($x).sink; CATCH { default { say .^name } } } } }", "X::Numeric::DivideByZero\nX::Numeric::DivideByZero\nX::Numeric::DivideByZero\nX::Numeric::DivideByZero\nX::Numeric::DivideByZero\nX::Numeric::DivideByZero\nX::Numeric::DivideByZero\nX::Numeric::DivideByZero\nX::Numeric::DivideByZero\nX::Numeric::DivideByZero\nX::Numeric::DivideByZero\nX::Numeric::DivideByZero\n"),
		// It is thrown, not returned as a soft failure.
		PrintedCase("say (try asech(0e0)) // 'nothing'; try { 0.acosech.so; CATCH { default { say .^name; say .using } } }", "nothing\nX::Numeric::DivideByZero\n/\n"),
		PrintedCase("my num $x = 0e0; try { asech($x).sink; CATCH { default { say .^name } } }", "X::Numeric::DivideByZero\n"),
	]

	@Test("asech, acosech and acotanh divide by zero at zero", arguments: TrigonometryProgramTests.divisionByZeroCases)
	func divisionByZero(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let resultTypeCases: [PrintedCase] = [
		PrintedCase("my @r = 1.sin, 1.5.sin, FatRat.new(1, 3).sin, 1e0.sin, True.sin, <1>.sin, <1.5>.sin, <1e0>.sin; say @r.map(*.^name).unique", "(Num)\n"),
		PrintedCase("my @r = sin(1), atan(1.5), cosh(FatRat.new(1, 3)), tanh(True), sec(<1>), cosec(<0.5>), asinh(<1e0>); say @r.map(*.^name).unique", "(Num)\n"),
		PrintedCase("enum E <A B>; say sin(B) == sin(1); say B.cos.^name", "True\nNum\n"),
		PrintedCase("say sin('0.5').^name; say '0.5'.sin == sin(0.5); say sin(' 0 ').raku; say ''.cos.raku; say sin('').raku", "Num\nTrue\n0e0\n1e0\n0e0\n"),
		PrintedCase("try { sin('abc').sink; CATCH { default { say .^name } } }; try { 'abc'.tanh.sink; CATCH { default { say .^name } } }", "X::Str::Numeric\nX::Str::Numeric\n"),
		// A list, a hash and a range stand for the number of their elements.
		PrintedCase("say (7, 8).sin == sin(2); say sin([1, 2, 3]) == sin(3); my %h = a => 1; say %h.cos == cos(1); say (1..3).tan == tan(3)", "True\nTrue\nTrue\nTrue\n"),
		// A number too large for a Num is an infinity, one too small is zero.
		PrintedCase("say (asinh(10**400), asinh(-10**400), sin(10**400), acosec(10**400))».raku.join(' ')", "Inf -Inf NaN 0e0\n"),
		PrintedCase("say atan(10**400) == pi/2; say atan(FatRat.new(10**400, 3)) == pi/2; say atan(-10**400) == -pi/2; say sin(1/10**400).raku", "True\nTrue\nTrue\n0e0\n"),
		PrintedCase("say asinh(<1/0>).raku; say atan(<-1/0>) == -pi/2; say sin(<0/0>).raku", "Inf\nTrue\nNaN\n"),
		// A Complex gives a Complex, also with a zero imaginary part.
		PrintedCase("say <0.5+0i>.sin.^name; say asin(<0.5+0i>).^name; say (2+0i).cosh.^name", "Complex\nComplex\nComplex\n"),
	]

	@Test("the type of the result and the conversion of the argument", arguments: TrigonometryProgramTests.resultTypeCases)
	func resultTypes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let constantCases: [PrintedCase] = [
		PrintedCase("say pi.raku; say π.raku; say tau.raku; say τ.raku; say e.raku; say 𝑒.raku", "3.141592653589793e0\n3.141592653589793e0\n6.283185307179586e0\n6.283185307179586e0\n2.718281828459045e0\n2.718281828459045e0\n"),
		PrintedCase("say pi.^name; say tau == 2 * pi; say sin(pi).abs < 1e-12; say (cos(π) + 1).abs < 1e-12; say (e.log - 1).abs < 1e-12", "Num\nTrue\nTrue\nTrue\nTrue\n"),
	]

	@Test("pi, tau and e, also as letters", arguments: TrigonometryProgramTests.constantCases)
	func constants(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let callCases: [PrintedCase] = [
		PrintedCase("say &sin.arity; say &sin.count", "1\n1\n"),
		PrintedCase("say &atan2.arity; say &atan2.count", "1\n2\n"),
		PrintedCase("say &exp.count; say &log.count", "2\n2\n"),
		PrintedCase("my $f = &sin; say $f(0).raku; say 0.&sin.raku; say &sin(0).raku", "0e0\n0e0\n0e0\n"),
		PrintedCase("say (0, 0)».sin.raku; say (0, 0)».&cos.raku; say (0, 0).map(&sin).raku", "(0e0, 0e0)\n(1e0, 1e0)\n(0e0, 0e0).Seq\n"),
		PrintedCase("say (0, 1, 0, 1).map(&atan2).elems; say (0, 1, 0, 1).map(&log).elems", "2\n2\n"),
		PrintedCase("say (1 [&atan2] 1) == pi/4; say ((0, 0) Z[&atan2] (1, 1)).raku", "True\n(0e0, 0e0).Seq\n"),
		PrintedCase("say sin(0 | 1).^name; say (0 | 1).sin.^name; say atan2(1, 0 | 2).^name; say so sin(0 | 1) == 0", "Junction\nJunction\nJunction\nTrue\n"),
		// A call without parentheses takes the whole sum.
		PrintedCase("my $v = cos 0 + 1; say $v == cos(1)", "True\n"),
		// A routine of the program hides the built-in one, the method stays.
		PrintedCase("sub sin($x) { 'mine' }; say sin(0); say 0.sin.raku", "mine\n0e0\n"),
		PrintedCase("my &cos = { 'mine' }; say cos(0); say 0.cos.raku", "mine\n1e0\n"),
		PrintedCase("say 0.sin(:x).raku", "0e0\n"),
	]

	@Test("routine values, maps, hyper operators, junctions and shadowing", arguments: TrigonometryProgramTests.callCases)
	func calls(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let signatureGapCases: [PrintedCase] = [
		PrintedCase("say &sin.signature.raku", ":($, *%)\n"),
		PrintedCase("say &acotanh.signature.raku", ":($, *%)\n"),
		PrintedCase("say &atan2.signature.raku", ":($, $?, *%)\n"),
		PrintedCase("say &exp.signature.raku", ":($, $?, *%)\n"),
	]

	@Test("the signature of a built-in routine", arguments: TrigonometryProgramTests.signatureGapCases)
	func signatureGap(_ testCase: PrintedCase) {
		withKnownIssue("the signature of a built-in routine lacks the slurpy of named arguments and the optional positional") {
			try expectListProgram(testCase)
		}
	}

	// A multi of the program joins the built-in routine.
	static let multiGapCases: [PrintedCase] = [
		PrintedCase("multi sub sin(Str $x) { \"own $x\" }; say sin(0).raku; say sin('a')", "0e0\nown a\n"),
	]

	@Test("a multi of the program beside a built-in routine", arguments: TrigonometryProgramTests.multiGapCases)
	func multiGap(_ testCase: PrintedCase) {
		withKnownIssue("a multi of the program hides the built-in routine of the same name") {
			try expectListProgram(testCase)
		}
	}

	static let arityCases: [PrintedCase] = [
		PrintedCase("my ($a, $b) = 1, 2; try { sin($a, $b).sink; CATCH { default { say .^name; say .message } } }", "X::AdHoc\nToo many positionals passed; expected 1 argument but got 2\n"),
		PrintedCase("my @a = 1, 2; try { sin(|@a).sink; CATCH { default { say .message } } }", "Too many positionals passed; expected 1 argument but got 2\n"),
		PrintedCase("my $f = &sin; try { $f().sink; CATCH { default { say .^name; say .message } } }", "X::AdHoc\nToo few positionals passed; expected 1 argument but got 0\n"),
		PrintedCase("try { sin(:x).sink; CATCH { default { say .message } } }", "Too few positionals passed; expected 1 argument but got 0\n"),
		PrintedCase("for 1, '1', 1+2i -> $x { try { $x.sin(2).sink; CATCH { default { say .message } } } }", "Too many positionals passed; expected 1 argument but got 2\nToo many positionals passed; expected 1 argument but got 2\nToo many positionals passed; expected 1 argument but got 2\n"),
		PrintedCase("try { 1e0.cosec(2).sink; CATCH { default { say .message } } }", "Too many positionals passed; expected 1 argument but got 2\n"),
		PrintedCase("try { 1e0.sin(2).sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\n"),
		PrintedCase("try { sin(1, :x).sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\n"),
		PrintedCase("my $f = &atan2; try { $f(1, 2, 3).sink; CATCH { default { say .message } } }", "Too many positionals passed; expected 1 or 2 arguments but got 3\n"),
		PrintedCase("try { '1'.atan2(2, 3).sink; CATCH { default { say .message } } }", "Too many positionals passed; expected 1 or 2 arguments but got 3\n"),
		PrintedCase("try { 1.atan2(2, 3).sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\n"),
	]

	@Test("a wrong number of arguments at run time", arguments: TrigonometryProgramTests.arityCases)
	func arity(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let compileErrorCases: [ErrorCase] = [
		ErrorCase("say 1; sin()", "X::TypeCheck::Argument", "will never work with signature of the proto ($, *%)"),
		ErrorCase("say 1; tan()", "X::TypeCheck::Argument", "will never work with signature of the proto ($, *%)"),
		ErrorCase("say 1; sinh()", "X::TypeCheck::Argument", "will never work with signature of the proto ($, *%)"),
		ErrorCase("say 1; atan2()", "X::TypeCheck::Argument", "($, $?, *%)"),
		ErrorCase("say 1; sin(1, 2)", "X::TypeCheck::Argument", "Calling sin(Int, Int) will never work"),
		ErrorCase("say 1; atanh 1, 2", "X::TypeCheck::Argument", "Calling atanh(Int, Int) will never work"),
		ErrorCase("say 1; atan2(1, 2, 3)", "X::TypeCheck::Argument", "($, $?, *%)"),
	]

	@Test("a literal call with a wrong number of arguments stops the program before it runs", arguments: TrigonometryProgramTests.compileErrorCases)
	func compileErrors(_ errorCase: ErrorCase) throws {
		try expectFailure(errorCase)
	}
}
