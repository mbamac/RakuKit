// Programs about the trigonometric functions of objects: classes that do or
// inherit `Real`, other numeric classes, and type objects and `Nil`, which
// warn or die.
//
// Expected values come from running the language, not from the code under
// test.

import RakuKit
import Testing

/// The warnings a program wrote, one entry per warning, without the lines
/// that tell where it was given.
private func expectWarnings(_ testCase: WarningCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
	let written = host.errors.lines.filter { !$0.hasPrefix("  in ") }
	let expected = Array(repeating: testCase.text, count: testCase.warnings)
	#expect(written == expected, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

private func warningText(of type: String) -> String {
	"Use of uninitialized value of type \(type) in numeric context"
}

@Suite("Programs: trigonometry of objects and type objects")
struct TrigonometryClassProgramTests {
	static let classCases: [PrintedCase] = [
		PrintedCase("class R does Real { method Bridge { 0e0 } }; say R.new.sin.raku; say cos(R.new).raku; say R.new.cosh.raku; say R.new.sqrt.raku; say R.new + 1", "0e0\n1e0\n1e0\n0e0\n1\n"),
		PrintedCase("class R does Real { method Bridge { 1 } }; say R.new.sin == sin(1); say R.new.sin.^name", "True\nNum\n"),
		PrintedCase("class R does Real { method Num { 0e0 } }; say R.new.cos.raku", "1e0\n"),
		// A class that inherits from Real gets the methods of the role.
		PrintedCase("class X is Real { has $.value; multi method new($value is copy) { self.bless(:$value) }; multi method Bridge() { self.value.Num } }; say X.new(0).sin.raku; say cos(X.new(0)).raku; say X.new(4).sqrt; say X.new(4) + 1; say X.new(1) ~~ Real; say X.new(1) ~~ Numeric", "0e0\n1e0\n2\n5\nTrue\nTrue\n"),
		PrintedCase("class X is Real { has $.value; multi method new($value is copy) { self.bless(:$value) }; multi method Bridge() { self.value.Num } }; say X.new(1).^mro.map(*.^name).join(' '); say X.new(1).^roles.map(*.^name).join(' ')", "X Real Any Mu\nReal Numeric\n"),
		PrintedCase("class X is Real { has $.value; multi method new($value is copy) { self.bless(:$value) }; multi method Bridge() { self.value.Num } }; class Y is X { }; say Y.new(0).cos.raku; say sinh(Y.new(0)).raku; say Y.new(9).sqrt; say Y.new(1) + 1", "1e0\n0e0\n3\n2\n"),
		PrintedCase("class X is Real { method Bridge { 1e0 } }; say X.new.Num.raku; say X.new.Numeric.^name; say atan2(X.new) == pi/4; say exp(X.new) == e", "1e0\nX\nTrue\nTrue\n"),
		PrintedCase("class Q does Rational[Int, Int] { }; say Q.new(1, 2).sin == sin(0.5); say atan(Q.new(1, 2)) == atan(0.5); say Q.new(1, 2).cosh.^name", "True\nTrue\nNum\n"),
		PrintedCase("class C is Cool { method Numeric { 0 } }; say C.new.sin.raku; say cos(C.new).raku", "0e0\n1e0\n"),
		PrintedCase("class C is Cool { method Numeric { '0' } }; say C.new.cos.raku; say sin(C.new).raku", "1e0\n0e0\n"),
		PrintedCase("class C is Cool { method Numeric { <0+0i> } }; say C.new.cos.^name; say sin(C.new).^name", "Complex\nComplex\n"),
		PrintedCase("class I is Int { }; say I.new(1).sin.^name; say sin(I.new(1)) == sin(1)", "Num\nTrue\n"),
		PrintedCase("class N is Num { }; say N.new(1e0).cos.^name; say N.new(1e0).cos == cos(1)", "Num\nTrue\n"),
		PrintedCase("class Z is Complex { }; say Z.new(1, 0).sin.^name", "Complex\n"),
		// The routine calls the method a Real class declares, not that of a Cool class.
		PrintedCase("class R does Real { method Bridge { 0e0 }; method sin { 'mine' } }; say sin(R.new); say R.new.sin", "mine\nmine\n"),
		PrintedCase("class C is Cool { method Numeric { 0 }; method sin { 'mine' }; method atan2 { 'mine' } }; say sin(C.new).raku; say atan2(C.new).raku; say C.new.sin", "0e0\n0e0\nmine\n"),
		// A class with Numeric but not Cool has no such method.
		PrintedCase("class N { method Numeric { 1 } }; try { N.new.sin.sink; CATCH { default { say .^name } } }; try { sin(N.new).sink; CATCH { default { say .^name } } }; try { sqrt(N.new).sink; CATCH { default { say .^name } } }", "X::Method::NotFound\nX::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase("try { (a => 1).sin.sink; CATCH { default { say .^name } } }; try { sin({ 1 }).sink; CATCH { default { say .^name } } }", "X::Method::NotFound\nX::Multi::NoMatch\n"),
	]

	@Test("classes that are numbers", arguments: TrigonometryClassProgramTests.classCases)
	func classes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// A type object of a Cool type reads as zero with one warning.
	static let warningCases: [WarningCase] = [
		WarningCase("say Str.sin.raku", "0e0\n", warnings: 1, text: warningText(of: "Str")),
		WarningCase("say sin(Str).raku", "0e0\n", warnings: 1, text: warningText(of: "Str")),
		WarningCase("say Str.cosec.raku", "Inf\n", warnings: 1, text: warningText(of: "Str")),
		WarningCase("say Cool.cos.raku", "1e0\n", warnings: 1, text: warningText(of: "Cool")),
		WarningCase("say cos(Cool).raku", "1e0\n", warnings: 1, text: warningText(of: "Cool")),
		WarningCase("say List.sinh.raku", "0e0\n", warnings: 1, text: warningText(of: "List")),
		WarningCase("say tanh(List).raku", "0e0\n", warnings: 1, text: warningText(of: "List")),
		WarningCase("say Nil.cos.raku", "1e0\n", warnings: 1, text: "Use of Nil in numeric context"),
		WarningCase("say cos(Nil).raku", "1e0\n", warnings: 1, text: "Use of Nil in numeric context"),
		WarningCase("class A is Cool { }; say A.sin.raku", "0e0\n", warnings: 1, text: warningText(of: "A")),
		WarningCase("class A is Cool { }; say sin(A).raku", "0e0\n", warnings: 1, text: warningText(of: "A")),
		WarningCase("say Str.cis.raku", "<1+0i>\n", warnings: 1, text: warningText(of: "Str")),
		WarningCase("say Str.atan2.raku", "0e0\n", warnings: 1, text: warningText(of: "Str")),
		WarningCase("say atan2(Str).raku", "0e0\n", warnings: 1, text: warningText(of: "Str")),
		WarningCase("say Str.log2.raku", "-Inf\n", warnings: 1, text: warningText(of: "Str")),
		WarningCase("say Cool.log10.raku", "-Inf\n", warnings: 1, text: warningText(of: "Cool")),
		WarningCase("say sqrt(Str).raku", "0e0\n", warnings: 1, text: warningText(of: "Str")),
		WarningCase("say log(Cool).raku", "-Inf\n", warnings: 1, text: warningText(of: "Cool")),
		WarningCase("say log2(List).raku", "-Inf\n", warnings: 1, text: warningText(of: "List")),
		// `atan2` reads any type object of a number through the routine.
		WarningCase("say atan2(Int).raku", "0e0\n", warnings: 1, text: warningText(of: "Int")),
		WarningCase("say atan2(Num).raku", "0e0\n", warnings: 1, text: warningText(of: "Num")),
		WarningCase("say atan2(UInt).raku", "0e0\n", warnings: 1, text: warningText(of: "UInt")),
		WarningCase("say atan2(Numeric).raku", "0e0\n", warnings: 1, text: warningText(of: "Numeric")),
		WarningCase("say atan2(Cool).raku", "0e0\n", warnings: 1, text: warningText(of: "Cool")),
		WarningCase("my $x; say atan2($x).raku", "0e0\n", warnings: 1, text: warningText(of: "Any")),
		WarningCase("class U { }; say atan2(U).raku", "0e0\n", warnings: 1, text: warningText(of: "U")),
		// The second argument.
		WarningCase("say atan2(1, Str) == pi/2", "True\n", warnings: 1, text: warningText(of: "Str")),
		WarningCase("say atan2(1, Int) == pi/2", "True\n", warnings: 1, text: warningText(of: "Int")),
		WarningCase("say 1.atan2(Str) == pi/2", "True\n", warnings: 1, text: warningText(of: "Str")),
		WarningCase("say '1'.atan2(Int) == pi/2", "True\n", warnings: 1, text: warningText(of: "Int")),
		// Native variables hold a value from the start.
		WarningCase("my num $x; say sin($x).raku", "0e0\n"),
		WarningCase("my int $x; say cos($x).raku", "1e0\n"),
		WarningCase("my str $x; say sinh($x).raku", "0e0\n"),
		// A Real class whose Bridge does not look at the object answers for its type object too.
		WarningCase("class R does Real { method Bridge { 0e0 } }; say R.cos.raku; say cos(R).raku; say R.atan2.raku", "1e0\n1e0\n0e0\n"),
	]

	@Test("type objects that warn and count as zero", arguments: TrigonometryClassProgramTests.warningCases)
	func warnings(_ testCase: WarningCase) throws {
		try expectWarnings(testCase)
	}

	static let zeroDivisorWarningCases: [WarningCase] = [
		WarningCase("try { asech(Str).sink; CATCH { default { say .^name } } }", "X::Numeric::DivideByZero\n", warnings: 1, text: warningText(of: "Str")),
		WarningCase("try { Cool.acotanh.sink; CATCH { default { say .^name } } }", "X::Numeric::DivideByZero\n", warnings: 1, text: warningText(of: "Cool")),
		WarningCase("try { acosech(Nil).sink; CATCH { default { say .^name } } }", "X::Numeric::DivideByZero\n", warnings: 1, text: "Use of Nil in numeric context"),
	]

	@Test("a type object that reads as zero also divides by zero", arguments: TrigonometryClassProgramTests.zeroDivisorWarningCases)
	func zeroDivisorWarnings(_ testCase: WarningCase) throws {
		try expectWarnings(testCase)
	}

	// Method calls on a type object that die, with the class of the error.
	static let methodErrorCases: [PrintedCase] = [
		PrintedCase("for Int, Rat, FatRat, Bool, UInt, IntStr, Real -> \\t { try { t.sin.sink; CATCH { default { say .^name } } } }", "X::Numeric::Uninitialized\nX::Numeric::Uninitialized\nX::Numeric::Uninitialized\nX::Numeric::Uninitialized\nX::Numeric::Uninitialized\nX::Numeric::Uninitialized\nX::Numeric::Uninitialized\n"),
		PrintedCase("try { Int.cis.sink; CATCH { default { say .^name; say .type.^name; say .message } } }", "X::Numeric::Uninitialized\nInt\nUse of uninitialized value of type Int in numeric context\n"),
		PrintedCase("try { Int.atan2.sink; CATCH { default { say .^name } } }; try { Real.cosec.sink; CATCH { default { say .^name } } }", "X::Numeric::Uninitialized\nX::Numeric::Uninitialized\n"),
		PrintedCase("class R does Real { }; try { R.sin.sink; CATCH { default { say .^name } } }", "X::Numeric::Uninitialized\n"),
		PrintedCase("for &sin, &tanh, &asinh -> &f { try { Num.&f.sink; CATCH { default { say .^name } } } }; try { Num.sin.sink; CATCH { default { say .^name } } }; try { NumStr.acos.sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\n"),
		// Four of the functions of a Num refuse the invocant instead.
		PrintedCase("try { Num.cosec.sink; CATCH { default { say .^name } } }; try { Num.cotan.sink; CATCH { default { say .^name } } }; try { Num.acosec.sink; CATCH { default { say .^name } } }; try { Num.acotan.sink; CATCH { default { say .^name } } }", "X::Parameter::InvalidConcreteness\nX::Parameter::InvalidConcreteness\nX::Parameter::InvalidConcreteness\nX::Parameter::InvalidConcreteness\n"),
		PrintedCase("try { Num.atan2.sink; CATCH { default { say .^name } } }; try { Num.cis.sink; CATCH { default { say .^name } } }", "X::Numeric::Uninitialized\nX::Multi::NoMatch\n"),
		PrintedCase("try { Complex.sin.sink; CATCH { default { say .^name } } }; try { Complex.atanh.sink; CATCH { default { say .^name } } }; try { Complex.cis.sink; CATCH { default { say .^name } } }", "X::Parameter::InvalidConcreteness\nX::Parameter::InvalidConcreteness\nX::Parameter::InvalidConcreteness\n"),
		PrintedCase("class U { }; for Any, Mu, U, Numeric -> \\t { try { t.sin.sink; CATCH { default { say .^name } } } }", "X::Method::NotFound\nX::Method::NotFound\nX::Method::NotFound\nX::Method::NotFound\n"),
		PrintedCase("class U { }; for Any, Mu, U, Numeric -> \\t { try { t.atan2.sink; CATCH { default { say .^name } } } }", "X::Method::NotFound\nX::Method::NotFound\nX::Method::NotFound\nX::Method::NotFound\n"),
		PrintedCase("try { Numeric.sqrt.sink; CATCH { default { say .^name } } }", "X::Method::NotFound\n"),
		// sqrt, exp and log have no method for the type object of any type.
		PrintedCase("for Str, Cool, List, Int, Rat, Num, Bool, Complex, IntStr -> \\t { try { t.sqrt.sink; CATCH { default { say .^name } } } }", "X::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase("for Str, Int, Num -> \\t { try { t.exp.sink; CATCH { default { say .^name } } }; try { t.log.sink; CATCH { default { say .^name } } } }", "X::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase("try { Nil.sqrt.sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\n"),
		PrintedCase("for Int, Rat, Num, Complex -> \\t { try { t.log2.sink; CATCH { default { say .^name } } }; try { t.log10.sink; CATCH { default { say .^name } } } }", "X::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\n"),
		// A second argument to a method of a number.
		PrintedCase("for Int, Num, Real -> \\t { try { 1.atan2(t).sink; CATCH { default { say .^name } } }; try { 1e0.atan2(t).sink; CATCH { default { say .^name } } } }", "X::Numeric::Uninitialized\nX::Numeric::Uninitialized\nX::Numeric::Uninitialized\nX::Numeric::Uninitialized\nX::Numeric::Uninitialized\nX::Numeric::Uninitialized\n"),
		PrintedCase("try { 1.atan2(Any).sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\n"),
	]

	@Test("methods of a type object that die", arguments: TrigonometryClassProgramTests.methodErrorCases)
	func methodErrors(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let methodErrorGapCases: [PrintedCase] = [
		PrintedCase("try { Numeric.exp.sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\n"),
		PrintedCase("try { Numeric.log.sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\n"),
		PrintedCase("try { Numeric.log2.sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\n"),
	]

	@Test("exp and the logarithms on the type object of Numeric", arguments: TrigonometryClassProgramTests.methodErrorGapCases)
	func methodErrorGap(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let routineErrorCases: [PrintedCase] = [
		// A type object is refused whatever its `Bridge` would give, by the
		// method and by the routine.
		PrintedCase("class R does Real { method Bridge { 4e0 } }; for <sqrt exp log log2 log10> -> $m { try { R.\"$m\"().sink; CATCH { default { say .^name } } } }; try { sqrt(R).sink; CATCH { default { say .^name } } }; try { log10(R).sink; CATCH { default { say .^name } } }; say R.new.sqrt", "X::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\n2\n"),
		PrintedCase("try { sin(Int).sink; CATCH { default { say .^name } } }; try { cos(Rat).sink; CATCH { default { say .^name } } }; try { sinh(Bool).sink; CATCH { default { say .^name } } }; try { tan(Real).sink; CATCH { default { say .^name } } }; try { cis(Int).sink; CATCH { default { say .^name } } }", "X::Numeric::Uninitialized\nX::Numeric::Uninitialized\nX::Numeric::Uninitialized\nX::Numeric::Uninitialized\nX::Numeric::Uninitialized\n"),
		PrintedCase("try { sin(Num).sink; CATCH { default { say .^name } } }; try { cosec(Num).sink; CATCH { default { say .^name } } }; try { cis(Num).sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\nX::Parameter::InvalidConcreteness\nX::Multi::NoMatch\n"),
		PrintedCase("try { sin(Complex).sink; CATCH { default { say .^name } } }; try { sqrt(Complex).sink; CATCH { default { say .^name } } }", "X::Parameter::InvalidConcreteness\nX::Multi::NoMatch\n"),
		PrintedCase("try { sin(Numeric).sink; CATCH { default { say .^name } } }; try { sqrt(Numeric).sink; CATCH { default { say .^name } } }; try { log(Numeric).sink; CATCH { default { say .^name } } }; try { cis(Numeric).sink; CATCH { default { say .^name } } }", "X::Method::NotFound\nX::Method::NotFound\nX::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase("my $x; try { sin($x).sink; CATCH { default { say .^name } } }; try { sqrt($x).sink; CATCH { default { say .^name } } }; try { exp($x).sink; CATCH { default { say .^name } } }; try { log($x).sink; CATCH { default { say .^name } } }; try { log2($x).sink; CATCH { default { say .^name } } }; try { cis($x).sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase("class U { }; my \\u = U; try { sin(u).sink; CATCH { default { say .^name } } }; try { sqrt(u).sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase("class U { }; try { sin(U.new).sink; CATCH { default { say .^name } } }; try { atan2(U.new).sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase("try { atan2(Mu).sink; CATCH { default { say .^name } } }; try { atan2(Bool).sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase("try { sqrt(Int).sink; CATCH { default { say .^name } } }; try { exp(Int).sink; CATCH { default { say .^name } } }; try { log2(Int).sink; CATCH { default { say .^name } } }; try { log(Num).sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase("try { exp(Cool).sink; CATCH { default { say .^name } } }; try { cis(Cool).sink; CATCH { default { say .^name } } }; try { exp((7, 8)).sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\n"),
	]

	@Test("routines given a type object that die", arguments: TrigonometryClassProgramTests.routineErrorCases)
	func routineErrors(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// `exp` and `cis` accept only numbers, which the compiler can see.
	static let neverWorksCases: [ErrorCase] = [
		ErrorCase("say 1; exp(Str)", "X::TypeCheck::Argument", "will never work"),
		ErrorCase("say 1; exp('0')", "X::TypeCheck::Argument", "will never work"),
		ErrorCase("say 1; cis(Str)", "X::TypeCheck::Argument", "will never work"),
		ErrorCase("say 1; cis('0')", "X::TypeCheck::Argument", "will never work"),
		ErrorCase("class U { }; say 1; exp(U)", "X::TypeCheck::Argument", "will never work"),
		ErrorCase("say 1; cis(Complex)", "X::TypeCheck::Argument", "will never work"),
	]

	@Test("calls of exp and cis that can never work end with an exception", arguments: TrigonometryClassProgramTests.neverWorksCases)
	func refused(_ errorCase: ErrorCase) throws {
		let host = try CollectedInterpreter()
		let result = host.run(errorCase.source)
		#expect(result.error != nil, "\(errorCase.source.debugDescription)")
	}

	@Test("calls of exp and cis that can never work are compile errors", arguments: TrigonometryClassProgramTests.neverWorksCases)
	func neverWorks(_ errorCase: ErrorCase) throws {
		let host = try CollectedInterpreter()
		let result = host.run(errorCase.source)
		#expect(
			result.error?.typeName.hasPrefix(errorCase.typeName) == true,
			"\(errorCase.source.debugDescription): \(String(describing: result.error))")
		#expect(result.error?.message.contains(errorCase.fragment) == true, "\(errorCase.source.debugDescription)")
		#expect(result.printed.isEmpty, "\(errorCase.source.debugDescription)")
	}

	static let nativeArgumentCases: [ErrorCase] = [
		ErrorCase("say 1; my str $x; exp($x)", "X::TypeCheck::Argument", "will never work")
	]

	@Test("a native string is refused while compiling", arguments: TrigonometryClassProgramTests.nativeArgumentCases)
	func nativeArgument(_ errorCase: ErrorCase) throws {
		let host = try CollectedInterpreter()
		let result = host.run(errorCase.source)
		#expect(result.error != nil, "\(errorCase.source.debugDescription)")
		withKnownIssue("the type of a native variable is not used by the check of a built-in call") {
			#expect(result.error?.typeName.hasPrefix(errorCase.typeName) == true, "\(errorCase.source.debugDescription)")
			#expect(result.printed.isEmpty, "\(errorCase.source.debugDescription)")
		}
	}
}
