// What compiled prototypes and candidates do: the dispatch term anywhere in
// an expression, the signature of a prototype, and the choice among
// candidates that differ in number, type and named parameters. Everything
// that allocates runs in both heap modes.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/dispatch.programs`, and each row below is
// one of their programs or a variation of one with the value of its last
// statement in place of the output. The named arguments of a call that has
// no candidate come in an order the language does not fix, so a message that
// lists them is not compared as a whole.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

@Suite("Compiled programs: prototypes")
struct ProtoSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("proto foo($a, $b?) { * }; multi foo($a) { 1 }; multi foo($a, $b) { 2 }; foo(1) * 10 + foo(1, 2)", 12),
		ValueCase("proto bar($a?) { 'omg' ~ {*} ~ 'bbq' }; multi bar() { 'wtf' }; multi bar($a) { 'lol' }; bar() ~ bar(1)", "omgwtfbbqomglolbbq"),
		ValueCase("proto f(|) {*}; multi f(Int $x) { 'Int' }; multi f(Str $x) { 'Str' }; f(1) ~ f('a')", "IntStr"),
		ValueCase("proto f($x) { {*} + 1 }; multi f(Int $x) { $x * 2 }; f(5)", 11),
		ValueCase("proto f($x) { my $r = {*}; \"<$r>\" }; multi f($x) { $x }; f(5)", "<5>"),
		ValueCase("proto f($x, $y) { {*} }; multi f($x, $y) { $x + $y }; f(1, 2)", 3),
		ValueCase("proto f($x) { 'body' }; multi f($x) { 'cand' }; f(1)", "body"),
		ValueCase("proto f(|) {*}; multi f(:$a!) { 'a' }; multi f(:$b!) { 'b' }; f(:a(1)) ~ f(:b(1))", "ab"),
		ValueCase("proto f(|) {*}; multi f(Int $x, Int $y) { $x + $y }; multi f(Str $x, Str $y) { $x ~ $y }; f(1, 2) ~ f('a', 'b')", "3ab"),
		ValueCase("proto f(|) {*}; multi f($x, :$n) { $n }; f(1, :n(5))", 5),
		ValueCase("proto f($x) {*}; multi f(Int $x) { 'Int' }; multi f(Str $x) { 'Str' }; my $n = 1; my $s = 'a'; f($n) ~ f($s)", "IntStr"),
	]

	@Test("a prototype passes the call on to the candidate, wherever its dispatch term stands", arguments: HeapMode.allCases, ProtoSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("a dispatch term written twice calls the candidate twice", arguments: HeapMode.allCases)
	func twice(_ mode: HeapMode) throws {
		let run = try runProgram("proto f($x) { {*} ~ {*} }; multi f($x) { say 'cand'; $x }; f(1)", mode)
		#expect(run.says == [["cand"], ["cand"]], "\(run.summary)")
		#expect(run.value == "11", "\(run.summary)")
	}

	@Test("a prototype with a body that never dispatches does not run the candidates", arguments: HeapMode.allCases)
	func neverDispatches(_ mode: HeapMode) throws {
		let run = try runProgram("proto f($x) { 'body' }; multi f($x) { say 'cand'; 'cand' }; f(1)", mode)
		#expect(run.says.isEmpty)
		#expect(run.value == "body", "\(run.summary)")
	}

	@Test("the signature of a prototype is checked even when its body is only the dispatch term", arguments: HeapMode.allCases)
	func prototypeSignatureChecked(_ mode: HeapMode) throws {
		let run = try runProgram("proto f(Int $x) {*}; multi f($x) { 'any' }; my $s = 'foo'; f($s)", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::TypeCheck::Binding::Parameter")
		#expect(fault.message == "Type check failed in binding to parameter '$x'; expected Int but got Str (\"foo\")")
	}

	@Test("a literal that the signature of the prototype cannot take is an error found when compiling")
	func prototypeSignatureAtCompileTime() throws {
		let run = try runProgram("say 'first'; proto f(Int $x) {*}; multi f($x) { 'any' }; f('foo')")
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::TypeCheck::Argument")
		#expect(failure.primary.message == "Calling f(Str) will never work with signature of the proto (Int $x)")
		#expect(run.says.isEmpty)
	}

	@Test("a prototype with a body of its own checks its signature too", arguments: HeapMode.allCases)
	func prototypeWithBodyChecked(_ mode: HeapMode) throws {
		let run = try runProgram("proto f(Int $x) { {*} }; multi f($x) { 'any' }; my $s = 'foo'; f($s)", mode)
		#expect(run.fault?.typeName == "X::TypeCheck::Binding::Parameter", "\(run.summary)")
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("proto f($x) {*}; my $v = 1; f($v)", "X::Multi::NoMatch", "Cannot resolve caller f(Int:D); Routine does not have any candidates.  Is only the proto defined?"),
		RuntimeErrorCase("proto f($x) {*}; multi f($x) { 'one' }; my $v = 1; f($v, $v)", "X::AdHoc", "Too many positionals passed; expected 1 argument but got 2"),
		RuntimeErrorCase("sub f { {*} }; f()", "X::NoDispatcher", "f is not in the dynamic scope of a dispatcher"),
	]

	@Test("a prototype without candidates, and a dispatch term outside a prototype, are errors of the running program", arguments: HeapMode.allCases, ProtoSemanticsTests.errors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}
}

@Suite("Compiled programs: the choice among candidates")
struct CandidateChoiceSemanticsTests {
	static let values: [ValueCase] = [
		// By the number of arguments.
		ValueCase("multi f($x) { 'one' }; multi f($x, $y) { 'two' }; multi f($x, $y, $z) { 'three' }; f(1) ~ f(1, 2) ~ f(1, 2, 3)", "onetwothree"),
		ValueCase("multi f() { 'none' }; multi f($x?) { 'opt' }; f()", "none"),
		ValueCase("multi f() { 'none' }; multi f($x?) { 'opt' }; f(1)", "opt"),
		ValueCase("multi f($x) { 'x' }; multi f(*@a) { 'slurpy' }; f(1)", "x"),
		ValueCase("multi f($x) { 'x' }; multi f(*@a) { 'slurpy' }; f(1, 2)", "slurpy"),
		ValueCase("multi f($x) { 'x' }; multi f(*@a) { 'slurpy' }; f()", "slurpy"),
		ValueCase("multi f($x) { 'x' }; multi f($x, $y = 5) { 'default' }; f(1)", "x"),
		ValueCase("multi f($x) { 'x' }; multi f($x, $y = 5) { 'default' }; f(1, 2)", "default"),
		// By type.
		ValueCase("multi f(Any $x) { 'any' }; multi f(Int $x) { 'int' }; f(1)", "int"),
		ValueCase("multi f(Any $x) { 'any' }; multi f(Int $x) { 'int' }; f('a')", "any"),
		ValueCase("multi f(Mu $x) { 'mu' }; multi f(Any $x) { 'any' }; f(1)", "any"),
		ValueCase("multi f(Mu $x) { 'mu' }; multi f(Any $x) { 'any' }; f(Mu)", "mu"),
		ValueCase("multi f(Bool $x) { 'Bool' }; multi f(Int $x) { 'Int' }; f(True)", "Bool"),
		ValueCase("multi f(Bool $x) { 'Bool' }; multi f(Int $x) { 'Int' }; f(1)", "Int"),
		ValueCase("multi f(Int $a, Any $b) { 1 }; multi f(Any $a, Int $b) { 2 }; f(1, 'x')", 1),
		ValueCase("multi f(Int $a, Any $b) { 1 }; multi f(Any $a, Int $b) { 2 }; f('x', 1)", 2),
		ValueCase("multi f(Int $x) { 'Int' }; multi f(Str $x) { 'Str' }; f(Int) ~ f(Str)", "IntStr"),
		// Named arguments only filter: they never make one candidate better than another.
		ValueCase("multi f($a, :$n) { 'a-n' }; multi f($a, :$m) { 'a-m' }; f(1, :m(2))", "a-m"),
		ValueCase("multi f($a, :$n) { 'a-n' }; multi f($a, :$m) { 'a-m' }; f(1, :n(2))", "a-n"),
		ValueCase("multi f($a) { 'plain' }; multi f($a, :$n!) { 'named' }; f(1)", "plain"),
		ValueCase("multi f($a) { 'plain' }; multi f($a, :$n!) { 'named' }; f(1, :n(2))", "named"),
		ValueCase("multi f($a, :$n!) { 'named' }; multi f($a) { 'plain' }; f(1)", "plain"),
		ValueCase("multi f($a, :$n!) { 'named' }; multi f($a) { 'plain' }; f(1, :n(2))", "named"),
		ValueCase("multi f(Int $a) { 'int' }; multi f($a, :$n!) { 'named' }; f(1, :n(2))", "named"),
		ValueCase("multi f(Int $a) { 'int' }; multi f($a, :$n!) { 'named' }; f(1)", "int"),
		ValueCase("multi f(:$named) { 'named' }; multi f(:$x!) { 'x' }; f(:x(1))", "x"),
		ValueCase("multi f(:$named) { 'named' }; multi f(:$x!) { 'x' }; f()", "named"),
		// A candidate added in an inner scope is a candidate there only.
		ValueCase("multi f(Int $a) { 'Int' }; { multi f(Str $a) { 'Str' }; f(1) ~ f('a') }", "IntStr"),
		ValueCase("multi f(Int $a) { 'Int' }; sub g { multi f(Str $a) { 'Str' }; f('a') }; g() ~ f(1)", "StrInt"),
	]

	@Test("the candidate with the narrowest fitting signature is called, and named arguments only filter", arguments: HeapMode.allCases, CandidateChoiceSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("multi f(Int $x) { 'Int' }; multi f(Str $x) { 'Str' }; my $r = 1.5; f($r)", "X::Multi::NoMatch", "Cannot resolve caller f(Rat:D); none of these signatures matches:\n    (Int $x)\n    (Str $x)"),
		RuntimeErrorCase("multi f($x) { 'one' }; multi f($x, $y) { 'two' }; my $v = 1; f($v, $v, $v)", "X::Multi::NoMatch", "Cannot resolve caller f(Int:D, Int:D, Int:D); none of these signatures matches:\n    ($x)\n    ($x, $y)"),
		RuntimeErrorCase("multi f($x) { 'one' }; multi f($x, $y) { 'two' }; my @e; f(|@e)", "X::Multi::NoMatch", "Cannot resolve caller f(...); none of these signatures matches:\n    ($x)\n    ($x, $y)"),
		RuntimeErrorCase("multi f($a) { 'a' }; my $v = 1; f($v, :z($v))", "X::Multi::NoMatch", "Cannot resolve caller f(Int:D, :z(Int)); none of these signatures matches:\n    ($a)"),
		RuntimeErrorCase("multi f(Int $x) { 'Int' }; multi f(Str $x) { 'Str' }; my $v = 1; f($v, :n($v))", "X::Multi::NoMatch", "Cannot resolve caller f(Int:D, :n(Int)); none of these signatures matches:\n    (Int $x)\n    (Str $x)"),
	]

	@Test("a call that no candidate takes is X::Multi::NoMatch and the message lists the candidates in the order of declaration", arguments: HeapMode.allCases, CandidateChoiceSemanticsTests.errors)
	func noMatch(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}

	@Test("two candidates that name different required named parameters take neither call that names both", arguments: HeapMode.allCases)
	func namedBothMissing(_ mode: HeapMode) throws {
		let run = try runProgram("multi f(:$x!) { 'x' }; multi f(:$y!) { 'y' }; f(:x(1), :y(2))", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::Multi::NoMatch")
		#expect(fault.message.hasPrefix("Cannot resolve caller f(:"), "\(fault.message)")
	}

	@Test("two candidates that both fit are X::Multi::Ambiguous", arguments: HeapMode.allCases)
	func ambiguous(_ mode: HeapMode) throws {
		let run = try runProgram("multi f(Int $a, Any $b) { 1 }; multi f(Any $a, Int $b) { 2 }; f(1, 2)", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::Multi::Ambiguous")
		#expect(fault.message.hasPrefix("Ambiguous call to 'f(Int, Int)'; these signatures all match:"), "\(fault.message)")
		let same = try runProgram("multi f(Int $a) { 'a' }; multi f(Int $a) { 'b' }; f(1)", mode)
		#expect(same.fault?.typeName == "X::Multi::Ambiguous", "\(same.summary)")
	}

	@Test("a call that no candidate can take when compiled, with literals, is an error found when compiling", arguments: [
		"multi f(Int $x) { 'Int' }; multi f(Str $x) { 'Str' }; f(1.5)",
		"multi f($x) { 'one' }; multi f($x, $y) { 'two' }; f(1, 2, 3)",
	])
	func compileTimeNoMatch(_ source: String) throws {
		let run = try runProgram("say 'first'; " + source)
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::TypeCheck::Argument")
		#expect(failure.primary.message.hasPrefix("Calling f("), "\(failure.primary.message)")
		#expect(failure.primary.message.contains("will never work with any of these multi signatures:"), "\(failure.primary.message)")
		#expect(run.says.isEmpty)
	}
}
