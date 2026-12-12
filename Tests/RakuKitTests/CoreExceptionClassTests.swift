// The exception classes the core declares in Raku (`X::Str::Numeric` and
// `X::Numeric::DivideByZero`) as a program sees them after the library threw
// them from Swift: the name, the class chain, the smartmatch, the message,
// and the attributes.
//
// The places that throw fill the attributes of the classes they throw
// (`X::Str::Numeric`, `X::Numeric::DivideByZero`, `X::TypeCheck::Assignment`
// and `X::Buf::AsStr` among them); what is checked here of the attributes is
// that they exist and that a program can set and read them. What a thrown
// exception holds in them is checked by the tests of the places that throw.
//
// Expected values come from running the language.

import RakuKit
import Testing

// The value of a program as the cases below compare it.
private func expectation(_ host: CollectedInterpreter, _ source: String) throws -> SimpleValueCase.Expected {
	let value = try host.evaluate(source)
	if let int = value.int {
		return .int(int)
	}
	if let double = value.double {
		return .double(double)
	}
	if let string = value.string {
		return .string(string)
	}
	if let bool = value.bool {
		return .bool(bool)
	}
	return .none
}

private let classNames = "sub nm(@l) { my @r; for @l -> $x { @r.push($x.^name) }; @r.join(' ') }; "

@Suite("Core exception classes in programs")
struct CoreExceptionClassTests {
	static let cases: [SimpleValueCase] = [
		// What a thrown exception is.
		SimpleValueCase("try { +'abc' }; $!.^name", .string("X::Str::Numeric")),
		SimpleValueCase("try { +'abc' }; $! ~~ X::Str::Numeric", .bool(true)),
		SimpleValueCase("try { +'abc' }; $! ~~ Exception", .bool(true)),
		SimpleValueCase("try { +'5x' }; $!.^name", .string("X::Str::Numeric")),
		SimpleValueCase("try { 7 div 0 }; $!.^name", .string("X::Numeric::DivideByZero")),
		SimpleValueCase("try { 7 div 0 }; $! ~~ X::Numeric::DivideByZero", .bool(true)),
		SimpleValueCase("try { 7 div 0 }; $! ~~ Exception", .bool(true)),
		SimpleValueCase("try { 7 % 0 }; $!.^name", .string("X::Numeric::DivideByZero")),
		// What it says.
		SimpleValueCase("try { 7 div 0 }; $!.message", .string("Attempt to divide 7 by zero using div")),
		SimpleValueCase("try { 7 % 0 }; $!.message", .string("Attempt to divide 7 by zero using %")),
		SimpleValueCase("try { +'abc' }; $!.message eq $!.Str", .bool(true)),
		SimpleValueCase("try { 7 div 0 }; $!.message eq $!.Str", .bool(true)),
		// The class chain.
		SimpleValueCase(classNames + "try { 7 div 0 }; nm($!.^mro)", .string("X::Numeric::DivideByZero Exception Any Mu")),
		SimpleValueCase(classNames + "try { +'abc' }; nm($!.^mro)", .string("X::Str::Numeric Exception Any Mu")),
		// The attributes are there: a program reads them without an error.
		SimpleValueCase("try { +'abc' }; my $e = $!; my $s = $e.source; my $p = $e.pos; my $r = $e.reason; 1", .int(1)),
		SimpleValueCase("try { 7 div 0 }; my $e = $!; my $u = $e.using; my $d = $e.details; my $n = $e.numerator; 1", .int(1)),
		// A program makes them with the attributes set.
		SimpleValueCase("X::Str::Numeric.new(source => 'x').source", .string("x")),
		SimpleValueCase("X::Str::Numeric.new(source => 'x', pos => 3).pos", .int(3)),
		SimpleValueCase("X::Str::Numeric.new(source => 'x').pos.defined", .bool(false)),
		SimpleValueCase("X::Str::Numeric.new(source => 'x') ~~ Exception", .bool(true)),
		SimpleValueCase("X::Str::Numeric.new(source => 'x').^name", .string("X::Str::Numeric")),
		SimpleValueCase("X::Numeric::DivideByZero.new(using => 'div').using", .string("div")),
		SimpleValueCase("X::Numeric::DivideByZero.new(numerator => 5).numerator", .int(5)),
		SimpleValueCase("X::Numeric::DivideByZero.new(numerator => 5) ~~ X::Numeric::DivideByZero", .bool(true)),
		// A made one is caught by its class, like a thrown one.
		SimpleValueCase("my $m = 'none'; try { X::Numeric::DivideByZero.new(numerator => 5).throw; CATCH { when X::Numeric::DivideByZero { $m = 'caught' } } }; $m", .string("caught")),
		// The classes that stayed with the runtime are not disturbed.
		SimpleValueCase("sub f(Int $x) { }; my $v = 'a'; try { f($v) }; $!.^name", .string("X::TypeCheck::Binding::Parameter")),
		SimpleValueCase("sub f(Int $x) { }; my $v = 'a'; try { f($v) }; $! ~~ X::TypeCheck::Binding", .bool(true)),
		SimpleValueCase("sub f(Int $x) { }; my $v = 'a'; try { f($v) }; $! ~~ X::TypeCheck", .bool(true)),
		SimpleValueCase("my Int $i; try { $i = 'a' }; $!.^name", .string("X::TypeCheck::Assignment")),
		SimpleValueCase("my Int $i; try { $i = 'a' }; $! ~~ X::TypeCheck", .bool(true)),
		// No class of the chain is cut off from its parent.
		SimpleValueCase("X::TypeCheck::Assignment ~~ X::TypeCheck", .bool(true)),
		SimpleValueCase("X::TypeCheck::Binding ~~ X::TypeCheck", .bool(true)),
		SimpleValueCase("X::TypeCheck::Binding::Parameter ~~ X::TypeCheck::Binding", .bool(true)),
		SimpleValueCase("X::TypeCheck::Binding::Parameter ~~ X::TypeCheck", .bool(true)),
		SimpleValueCase("X::TypeCheck::Binding::Parameter ~~ Exception", .bool(true)),
		SimpleValueCase("X::Bind::Slice ~~ Exception", .bool(true)),
		SimpleValueCase("X::Bind::Slice ~~ X::Bind", .bool(false)),
		SimpleValueCase("X::Bind::ZenSlice ~~ X::Bind::Slice", .bool(true)),
		SimpleValueCase("X::Bind::ZenSlice ~~ Exception", .bool(true)),
		SimpleValueCase("X::Bind::Rebind ~~ X::Bind", .bool(true)),
		SimpleValueCase("X::Cannot::Capture ~~ Exception", .bool(true)),
		SimpleValueCase("try { my ($a) := 1 }; $!.^name", .string("X::Cannot::Capture")),
		SimpleValueCase("X::Str::Numeric ~~ Exception", .bool(true)),
		SimpleValueCase("X::Numeric::DivideByZero ~~ Exception", .bool(true)),
	]

	@Test("the classes of the core prelude behave as classes of the language", arguments: CoreExceptionClassTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		let host = try CollectedInterpreter()
		let actual = try expectation(host, testCase.source)
		#expect(actual == testCase.expected, "\(testCase.testDescription)")
	}

	@Test("a message caught is the message the host is told when nothing catches")
	func theCaughtMessageIsTheReportedOne() throws {
		let host = try CollectedInterpreter()
		for (caught, uncaught) in [
			// The value of the last statement is not sunk by evaluate, so a statement follows.
			("try { +'abc' }; $!.message", "+'abc'; 1"),
			("try { +'5x' }; $!.message", "+'5x'; 1"),
			("try { 7 div 0 }; $!.message", "7 div 0; 1"),
		] {
			let error = try raisedError(host.interpreter, uncaught)
			let message = try host.evaluate(caught).string
			#expect(message == error.message, "\(uncaught)")
			#expect(message?.isEmpty == false, "\(uncaught)")
		}
	}

	@Test("the error the host is told of keeps its class name")
	func theReportedClassNameIsKept() throws {
		let host = try CollectedInterpreter()
		let numeric = try raisedError(host.interpreter, "+'abc'; 1")
		let zero = try raisedError(host.interpreter, "7 div 0; 1")
		#expect(numeric.typeName == "X::Str::Numeric")
		#expect(zero.typeName == "X::Numeric::DivideByZero")
	}

	@Test("a class that follows the core classes in the program inherits their attributes")
	func aProgramClassBelowACoreClass() throws {
		let host = try CollectedInterpreter()
		let source = "class X::Mine is X::Str::Numeric { }; my $e = X::Mine.new(source => 'q'); $e.source ~ ($e ~~ X::Str::Numeric ?? '!' !! '?')"
		let value = try host.evaluate(source)
		#expect(value.string == "q!")
	}

	@Test("an interpreter starts with the classes in place every time")
	func everyInterpreterHasTheClasses() throws {
		for _ in 0..<3 {
			let host = try CollectedInterpreter()
			let value = try host.evaluate("try { 7 div 0 }; $!.^name")
			#expect(value.string == "X::Numeric::DivideByZero")
		}
	}
}
