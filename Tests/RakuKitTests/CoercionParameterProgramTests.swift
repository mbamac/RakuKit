// Coercion types on parameters: `Int()`, `Int(Str)`, `:D`, the refusal of a
// value of another source type, a conversion that fails, subsets, classes of
// the program, traits, defaults, `multi` and arrows.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: a coercion parameter converts")
struct CoercionParameterConversionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f(Int() $x) { say $x.raku }; f('5'); f(5); f(5.7)"#, "5\n5\n5\n"),
		PrintedCase(#"sub f(Int() $x) { say $x.^name }; f('5'); f([1, 2, 3])"#, "Int\nInt\n"),
		PrintedCase(#"sub f(Int() $x) { say $x }; f([1, 2, 3])"#, "3\n"),
		PrintedCase(#"sub f(Str() $x) { say $x.raku }; f(5)"#, "\"5\"\n"),
		PrintedCase(#"sub f(Num() $x) { say $x.raku }; f(5)"#, "5e0\n"),
		PrintedCase(#"sub f(Rat() $x) { say $x.raku }; f('1/2')"#, "0.5\n"),
		PrintedCase(#"sub f(Bool() $x) { say $x.raku }; f(0)"#, "Bool::False\n"),
		PrintedCase(#"sub f(Numeric() $x) { say $x.raku }; f('1e2')"#, "100e0\n"),
		PrintedCase(#"sub f(Real() $x) { say $x.^name }; f('7')"#, "Int\n"),
	]

	@Test("a value of the source type is converted to the target type", arguments: CoercionParameterConversionProgramTests.cases)
	func converted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unchangedCases: [PrintedCase] = [
		PrintedCase(#"sub f(Int() $x) { say $x.raku }; f(<42>); f(True)"#, "IntStr.new(42, \"42\")\nBool::True\n"),
		PrintedCase(#"class B is Int { }; sub f(Int() $x) { say $x.^name }; f(B.new(5))"#, "B\n"),
		PrintedCase(#"sub f(Int() $x) { say $x.raku }; f(Int)"#, "Int\n"),
		PrintedCase(#"sub f(List() $x) { say $x.^name }; f([1, 2])"#, "Array\n"),
		PrintedCase(#"sub f(Int(Str) $x) { say $x.raku }; f('5'); f(5); f(Int)"#, "5\n5\nInt\n"),
	]

	@Test("a value that already fits the target stays as it is", arguments: CoercionParameterConversionProgramTests.unchangedCases)
	func unchanged(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let sourceCases: [PrintedCase] = [
		PrintedCase(#"sub f(Int(Str:D) $x) { say $x }; f('5')"#, "5\n"),
		PrintedCase(#"sub f(Int(Cool) $x) { say $x }; f([1, 2])"#, "2\n"),
		PrintedCase(#"sub f(Int(Mu) $x) { say $x }; f('5')"#, "5\n"),
		PrintedCase(#"subset Big of Str where *.chars > 2; sub f(Int(Big) $x) { say $x }; f('123')"#, "123\n"),
		PrintedCase(#"subset Pos of Int where * > 0; sub f(Int(Pos) $x) { say $x }; f(5)"#, "5\n"),
	]

	@Test("the source type can be named", arguments: CoercionParameterConversionProgramTests.sourceCases)
	func source(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let junctionCases: [PrintedCase] = [
		PrintedCase(#"sub f(Int() $x) { $x }; say f('1'|'2')"#, "any(1, 2)\n"),
	]

	@Test("a junction is threaded", arguments: CoercionParameterConversionProgramTests.junctionCases)
	func junction(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let warningCases: [PrintedCase] = [
		PrintedCase(#"sub f(Int() $x) { say $x }; f(Any)"#, "Use of uninitialized value of type Any in numeric context"),
		PrintedCase(#"sub f(Int() $x) { say $x }; f(Nil)"#, "Use of Nil in numeric context"),
	]

	@Test("an undefined value becomes zero with a warning on the error output", arguments: CoercionParameterConversionProgramTests.warningCases)
	func warning(_ testCase: PrintedCase) throws {
		let host = try CollectedInterpreter()
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "0\n")
		#expect(host.errors.text.contains(testCase.printed), "\(host.errors.text.debugDescription)")
	}
}

@Suite("Programs: a coercion parameter that cannot convert")
struct CoercionParameterRefusalProgramTests {
	static let sourceCases: [RaisedCase] = [
		RaisedCase(#"sub f(Int(Str) $x) { }; f(5.5)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int(Str) but got Rat (5.5)"),
		RaisedCase(#"sub f(Int(Str) $x) { }; f(Any)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int(Str) but got Any (Any)"),
		RaisedCase(#"sub f(Int(Str:D) $x) { }; f(Str)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int(Str:D) but got Str (Str)"),
		RaisedCase(#"sub f(Int(Rat) $x) { }; my $v = '5'; f($v)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int(Rat) but got Str (\"5\")"),
		RaisedCase(#"sub f(Str(Int) $x) { }; f(5.5)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Str(Int) but got Rat (5.5)"),
		RaisedCase(#"sub f(Int() $x) { }; f(Mu)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int(Any) but got Mu (Mu)"),
		RaisedCase(#"subset Big of Str where *.chars > 2; sub f(Int(Big) $x) { }; f('12')"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int(Big) but got Str (\"12\")"),
	]

	@Test("a value outside of the source type is refused", arguments: CoercionParameterRefusalProgramTests.sourceCases)
	func source(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let failureCases: [PrintedCase] = [
		PrintedCase(#"sub f(Int() $x) { say 1 }; f('abc')"#, "1\n"),
		PrintedCase(#"sub f(Int() $x) { say $x.^name; say $x.defined; say $x.exception.^name }; f('abc')"#, "Failure\nFalse\nX::Str::Numeric\n"),
		PrintedCase(#"sub f(Int() $x = 'z') { say $x.defined }; f()"#, "False\n"),
		PrintedCase(#"for 'a' -> Int() $x { say $x.defined }"#, "False\n"),
	]

	@Test("a Failure of the conversion reaches the parameter and nothing is thrown", arguments: CoercionParameterRefusalProgramTests.failureCases)
	func failure(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let thrownCases: [RaisedCase] = [
		RaisedCase(#"sub f(Int() $x) { }; f(Str)"#, "X::AdHoc", "Cannot create an Int from a 'Str' type object"),
		RaisedCase(#"sub f(Int() $x) { }; f(Failure.new('zz'))"#, "X::AdHoc", "zz"),
	]

	@Test("a conversion that throws ends the call", arguments: CoercionParameterRefusalProgramTests.thrownCases)
	func thrown(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let declarationCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f(Int():D $x) { }"#, "X::Parameter::InvalidType", "Invalid typename 'D' in parameter declaration."),
		RaisedCase(#"say 'x'; sub f(Int() *@x) { }"#, "X::Parameter::TypedSlurpy", "Slurpy positional parameters with type constraints are not supported"),
	]

	@Test("a coercion in a place that cannot have one", arguments: CoercionParameterRefusalProgramTests.declarationCases)
	func declaration(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a coercion parameter with a smiley or a subset")
struct CoercionParameterSmileyProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f(Int:D() $x) { say $x.raku }; f('5')"#, "5\n"),
		PrintedCase(#"sub f(Int:D(Str:D) $x) { say $x.raku }; f('7')"#, "7\n"),
		PrintedCase(#"sub f(Int:U() $x) { say $x.raku }; f(Int)"#, "Int\n"),
		PrintedCase(#"sub f(Int:D() $x = '7') { say $x }; f()"#, "7\n"),
		PrintedCase(#"subset Pos of Int where * > 0; sub f(Pos() $x) { say $x }; f('5')"#, "5\n"),
		PrintedCase(#"subset Pos of Int where * > 0; sub f(Pos(Str) $x) { say $x }; f('5'); f(5)"#, "5\n5\n"),
		PrintedCase(#"sub f(UInt() $x) { say $x }; f('5')"#, "5\n"),
	]

	@Test("a smiley and a subset as a target", arguments: CoercionParameterSmileyProgramTests.cases)
	func accepted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(Int:D() $x) { }; f(Int)"#, "X::Coerce::Impossible", "Impossible coercion from 'Int' into 'Int:D': method Int returned a type object Int"),
		RaisedCase(#"sub f(Int:D() $x) { }; f(Nil)"#, "X::Parameter::InvalidConcreteness", nil),
		RaisedCase(#"sub f(Int:U() $x) { }; f('5')"#, "X::Coerce::Impossible", "Impossible coercion from 'Str' into 'Int:U': method Int returned an instance of Int"),
		RaisedCase(#"subset Pos of Int where * > 0; sub f(Pos() $x) { }; f('-5')"#, "X::Coerce::Impossible", "Impossible coercion from 'Str' into 'Pos': method Int returned an instance of Int"),
		RaisedCase(#"subset Pos of Int where * > 0; sub f(Pos() $x) { }; my $v = -5; f($v)"#, "X::Coerce::Impossible", "Impossible coercion from 'Int' into 'Pos': method Int returned an instance of Int"),
		RaisedCase(#"subset Pos of Int where * > 0; sub f(Pos(Str) $x) { }; my $v = -5; f($v)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Pos(Str) but got Int (-5)"),
		RaisedCase(#"sub f(UInt() $x) { }; f('-5')"#, "X::Coerce::Impossible", "Impossible coercion from 'Str' into 'UInt': method Int returned an instance of Int"),
	]

	@Test("a result that does not fit the target is impossible", arguments: CoercionParameterSmileyProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a coercion parameter to a class of the program")
struct CoercionParameterClassProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has $.v; method COERCE(Str $s) { self.new(v => $s) } }; sub f(A() $x) { say $x.v }; f('q')"#, "q\n"),
		PrintedCase(#"class A { has $.v; method new($v) { self.bless(:$v) } }; sub f(A() $x) { say $x.v }; f('q')"#, "q\n"),
		PrintedCase(#"class Target { }; class Source { method Target { Target.new } }; sub f(Target() $x) { say $x.^name }; f(Source.new)"#, "Target\n"),
		PrintedCase(#"class A { method Str { 'nine' } }; sub f(Str() $x) { say $x }; f(A.new)"#, "nine\n"),
		PrintedCase(#"role R { method COERCE($v) { self.new } }; sub f(R() $x) { say $x.^name }; f(5)"#, "R\n"),
	]

	@Test("a class converts with COERCE, new or a method named like the target", arguments: CoercionParameterClassProgramTests.cases)
	func converted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"class A { }; sub f(A() $x) { }; f('q')"#, "X::Coerce::Impossible", "Impossible coercion from 'Str' into 'A': no acceptable coercion method found"),
		RaisedCase(#"class A { method COERCE($x) { 5 } }; sub f(A() $x) { }; f('q')"#, "X::Coerce::Impossible", "Impossible coercion from 'Str' into 'A': method COERCE returned an instance of Int"),
		RaisedCase(#"class Target { }; class Source { method Target { 'conv' } }; sub f(Target() $x) { }; f(Source.new)"#, "X::Coerce::Impossible", "Impossible coercion from 'Source' into 'Target': method Target returned an instance of Str"),
		RaisedCase(#"class A { method COERCE(Int $s) { die "no" } }; sub f(A() $x) { }; f(5)"#, "X::AdHoc", "no"),
	]

	@Test("a class that cannot convert", arguments: CoercionParameterClassProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a coercion parameter with traits, where and defaults")
struct CoercionParameterTraitProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f(Int() $x is copy) { $x++; say $x }; f('5')"#, "6\n"),
		PrintedCase(#"sub f(Int() $x is copy) { $x = '7'; say $x.raku }; f('5')"#, "7\n"),
		PrintedCase(#"sub f(Int() $x is copy) { $x = Nil; say $x.raku }; f('5')"#, "Int(Any)\n"),
		PrintedCase(#"sub f(Int() $x is rw) { $x = 9 }; my $a = 5; f($a); say $a"#, "9\n"),
		PrintedCase(#"sub f(Int() \x) { say x.raku }; my $a = '5'; f($a); say $a.raku"#, "5\n\"5\"\n"),
		PrintedCase(#"sub f(Int() \x) { x = 3 }; my $a = 5; f($a); say $a"#, "3\n"),
		PrintedCase(#"sub f(Int() $x where * > 3) { say $x }; f('5')"#, "5\n"),
		PrintedCase(#"sub f(Int() $x where { print .^name, " "; True }) { say $x }; f('5')"#, "Int 5\n"),
		PrintedCase(#"sub f(Int() $x = '7') { say $x.raku }; f()"#, "7\n"),
		PrintedCase(#"sub f(Int() $x?) { say $x.raku }; f()"#, "Int\n"),
		PrintedCase(#"sub f(Int() :$x) { say $x.raku }; f(); f(x => '5'); f(:x)"#, "Int\n5\nBool::True\n"),
	]

	@Test("the converted value is what the rest of the signature and the body see", arguments: CoercionParameterTraitProgramTests.cases)
	func traits(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(Int() \x) { x = 3 }; my $a = '5'; f($a)"#, "X::Assignment::RO", "Cannot modify an immutable Int (5)"),
		RaisedCase(#"sub f(Int() $x where * > 3) { }; f('2')"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$x'; expected anonymous constraint to be met but got Int (2)"),
		RaisedCase(#"sub f(Int(Str) $x = 5.5) { }; f()"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int(Str) but got Rat (5.5)"),
	]

	@Test("a converted value is not writable, and the constraints apply to it", arguments: CoercionParameterTraitProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let containerCases: [PrintedCase] = [
		PrintedCase(#"sub f(Int() @x) { say @x.^name }; f(Array[Int()].new('1'))"#, "Array[Int(Any)]\n"),
	]

	@Test("a positional parameter of a coercion type takes an array of that type", arguments: CoercionParameterTraitProgramTests.containerCases)
	func container(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let containerRefusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(Int() @x) { }; my &g = &f; g(['1', '2'])"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '@x'; expected Positional[Int(Any)] but got Array ([\"1\", \"2\"]). You have to\npass an explicitly typed array, not one that just might happen to\ncontain elements of the correct type."),
	]

	@Test("elements are not converted", arguments: CoercionParameterTraitProgramTests.containerRefusedCases)
	func containerRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a coercion parameter in multi, arrows and declarations")
struct CoercionParameterDispatchProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"multi m(Int() $x) { "int $x" }; multi m(Str $x) { "str $x" }; say m('5'); say m(5); say m(5.5)"#, "str 5\nint 5\nint 5\n"),
		PrintedCase(#"multi m(Int(Str) $x) { "is" }; multi m(Rat $x) { "r" }; say m('5'), " ", m(5), " ", m(5.5)"#, "is is r\n"),
		PrintedCase(#"say (-> Int() $x { $x })('5').raku"#, "5\n"),
		PrintedCase(#"for <1 2> -> Int() $x { say $x.raku }"#, "IntStr.new(1, \"1\")\nIntStr.new(2, \"2\")\n"),
		PrintedCase(#"my (Int() $x, Str() $y) := ('1', 2); say $x.raku; say $y.raku"#, "1\n\"2\"\n"),
	]

	@Test("conversion in dispatch, arrows and declarations", arguments: CoercionParameterDispatchProgramTests.cases)
	func dispatch(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"multi m(Int(Str) $x) { }; multi m(Rat $x) { }; m([1])"#, "X::Multi::NoMatch", "Cannot resolve caller m(Array:D); none of these signatures matches:\n    (Int(Str) $x)\n    (Rat $x)"),
	]

	@Test("no candidate takes a value outside of the source types", arguments: CoercionParameterDispatchProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
