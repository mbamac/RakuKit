// `multi sub` as the compiler turns it into code: the candidates of a name
// collected in one dispatcher, the choice by the number of arguments and by
// the nominal type, the narrowest candidate, no candidate, ambiguity, and the
// candidates a block adds. Every test that does not depend on the heap runs
// in both heap modes.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/multi.programs`, and each row below is
// one of their programs or a variation of one.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

@Suite("Compiled programs: multi subs")
struct MultiDispatchTests {
	static let values: [ValueCase] = [
		// The number of arguments
		ValueCase("multi sub f($a) { 'one' }; multi sub f($a, $b) { 'two' }; f(1)", "one"),
		ValueCase("multi sub f($a) { 'one' }; multi sub f($a, $b) { 'two' }; f(1, 2)", "two"),
		ValueCase("multi f() { 'none' }; multi f($a) { 'one' }; f", "none"),
		ValueCase("multi f() { 'none' }; multi f($a) { 'one' }; f 1", "one"),
		ValueCase("multi f() { 'none' }; multi f($a) { 'one' }; multi f($a, $b) { 'two' }; f(1, 2)", "two"),
		ValueCase("multi f($a) { \"one $a\" }; multi f($a, $b) { \"two $a $b\" }; f('x') ~ '|' ~ f('x', 'y')", "one x|two x y"),
		// The nominal type
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Str $a) { 'Str' }; f(1)", "Int"),
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Str $a) { 'Str' }; f('a')", "Str"),
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Str $a) { 'Str' }; my $x = 5; f($x)", "Int"),
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Str $a) { 'Str' }; f(True)", "Int"),
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Bool $a) { 'Bool' }; f(True)", "Bool"),
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Bool $a) { 'Bool' }; f(1)", "Int"),
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Num $a) { 'Num' }; f(1e0)", "Num"),
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Num $a) { 'Num' }; f(1)", "Int"),
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Rat $a) { 'Rat' }; f(1.5)", "Rat"),
		// Type objects as arguments
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Str $a) { 'Str' }; f(Int)", "Int"),
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Str $a) { 'Str' }; f(Str)", "Str"),
		ValueCase("multi f($a) { 'Any' }; multi f(Int $a) { 'Int' }; f(Int)", "Int"),
		// The narrowest candidate wins, whatever the order of the declarations
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Any $a) { 'Any' }; f(1)", "Int"),
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Any $a) { 'Any' }; f('a')", "Any"),
		ValueCase("multi f(Any $a) { 'Any' }; multi f(Int $a) { 'Int' }; f(1)", "Int"),
		ValueCase("multi f(Any $a) { 'Any' }; multi f(Int $a) { 'Int' }; f(1.5)", "Any"),
		ValueCase("multi f(Cool $a) { 'Cool' }; multi f(Int $a) { 'Int' }; f(1)", "Int"),
		ValueCase("multi f(Cool $a) { 'Cool' }; multi f(Int $a) { 'Int' }; f('a')", "Cool"),
		ValueCase("multi f(Int $a) { 'Int' }; multi f(Cool $a) { 'Cool' }; multi f(Any $a) { 'Any' }; f(1) ~ f('x') ~ f(1.5)", "IntCoolCool"),
		ValueCase("multi f(Any $a) { 'Any' }; multi f(Cool $a) { 'Cool' }; multi f(Int $a) { 'Int' }; f(1) ~ f('x') ~ f(1.5)", "IntCoolCool"),
		ValueCase("multi f($a) { 'untyped' }; multi f(Str $a) { 'Str' }; f('a') ~ f(1)", "Struntyped"),
		// Several parameters
		ValueCase("multi f(Int $a, Any $b) { 'IA' }; multi f(Any $a, Int $b) { 'AI' }; f(1, 'x')", "IA"),
		ValueCase("multi f(Int $a, Any $b) { 'IA' }; multi f(Any $a, Int $b) { 'AI' }; f('x', 1)", "AI"),
		ValueCase("multi f(Int $a, Int $b) { 'II' }; multi f(Int $a, Any $b) { 'IA' }; multi f(Any $a, Any $b) { 'AA' }; f(1, 2) ~ f(1, 'x') ~ f('x', 1)", "IIIAAA"),
		// Results flow through
		ValueCase("multi sub f(Int $a) { $a + 1 }; multi sub f(Str $a) { $a ~ '!' }; f(f(1))", 3),
		ValueCase("multi sub f(Int $a) { $a + 1 }; multi sub f(Str $a) { $a ~ '!' }; f(f('a'))", "a!!"),
		ValueCase("multi sub f(Int $a) { $a + 1 }; multi sub f(Str $a) { $a ~ '!' }; f(41)", 42),
		// A block adds candidates in its own scope
		ValueCase("multi f(Int $a) { 'Int' }; { multi f(Str $a) { 'Str' }; f(1) ~ f('a') }", "IntStr"),
		// The same name with a different arity in the same call
		ValueCase("multi f($a) { 'one' }; multi f($a, $b) { 'two' }; my $x = f(1); my $y = f(1, 2); $x ~ $y", "onetwo"),
	]

	@Test("the candidate the language chooses is the one that runs", arguments: HeapMode.allCases, MultiDispatchTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("a choice made once is the choice made again: the answers stay the same over many calls", arguments: HeapMode.allCases)
	func repeatedCalls(_ mode: HeapMode) throws {
		let run = try runProgram("""
			multi f(Int $a) { 'I' }
			multi f(Str $a) { 'S' }
			sub go($n) { $n == 0 ?? '' !! f(1) ~ f('a') ~ go($n - 1) }
			go(50)
			""", mode)
		#expect(run.value == .text(String(repeating: "IS", count: 50)), "\(run.summary)")
	}

	@Test("a candidate declared later in the program is found by a call written before it", arguments: HeapMode.allCases)
	func declaredAfterTheCall(_ mode: HeapMode) throws {
		let run = try runProgram("my $r = f(1) ~ f('a'); multi f(Int $a) { 'Int' }; multi f(Str $a) { 'Str' }; $r", mode)
		#expect(run.value == .text("IntStr"), "\(run.summary)")
	}

	static let noMatch: [RuntimeErrorCase] = [
		RuntimeErrorCase(
			source: "multi f(Int $a) { 'Int' }; multi f(Str $a) { 'Str' }; my $v = 1.5; f($v)",
			typeName: "X::Multi::NoMatch",
			message: "Cannot resolve caller f(Rat:D); none of these signatures matches:\n    (Int $a)\n    (Str $a)"
		),
		RuntimeErrorCase(
			source: "multi f(Int $a) { 'Int' }; multi f(Str $a) { 'Str' }; f(Any)",
			typeName: "X::Multi::NoMatch",
			message: "Cannot resolve caller f(Any:U); none of these signatures matches:\n    (Int $a)\n    (Str $a)"
		),
		RuntimeErrorCase(
			source: "multi f(Int $a) { 'Int' }; multi f(Str $a) { 'Str' }; my $v = 1; f($v, $v)",
			typeName: "X::Multi::NoMatch",
			message: "Cannot resolve caller f(Int:D, Int:D); none of these signatures matches:\n    (Int $a)\n    (Str $a)"
		),
		RuntimeErrorCase(
			source: "multi f(Int $a) { $a }; my $s = '5'; f($s)",
			typeName: "X::Multi::NoMatch",
			message: "Cannot resolve caller f(Str:D); none of these signatures matches:\n    (Int $a)"
		),
	]

	@Test("no candidate that fits is X::Multi::NoMatch, and the message lists the candidates", arguments: HeapMode.allCases, MultiDispatchTests.noMatch)
	func noCandidate(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}

	static let ambiguous: [String] = [
		"multi f($a) { 'a' }; multi f($b) { 'b' }; f(1)",
		"multi f(Int $a, Any $b) { 'IA' }; multi f(Any $a, Int $b) { 'AI' }; f(1, 2)",
		"multi f(Int $a) { 'Int' }; multi f(Int $b) { 'Int2' }; f(1)",
	]

	@Test("two candidates that fit equally well are X::Multi::Ambiguous", arguments: HeapMode.allCases, MultiDispatchTests.ambiguous)
	func ambiguity(_ mode: HeapMode, _ source: String) throws {
		let run = try runProgram(source, mode)
		let fault = try #require(run.fault, "\(source.debugDescription): \(run.summary)")
		#expect(fault.typeName == "X::Multi::Ambiguous", "\(source.debugDescription): \(fault.typeName)")
		#expect(fault.message.hasPrefix("Ambiguous call to 'f("), "\(fault.message)")
		#expect(fault.message.contains("these signatures all match:"), "\(fault.message)")
	}

	@Test("the message of an ambiguity names the call with the types of the arguments")
	func ambiguityMessage() throws {
		let run = try runProgram("multi f(Int $a, Any $b) { 'IA' }; multi f(Any $a, Int $b) { 'AI' }; f(1, 2)")
		let firstLine = run.fault?.message.split(separator: "\n").first.map(String.init)
		#expect(firstLine == "Ambiguous call to 'f(Int, Int)'; these signatures all match:", "\(run.summary)")
	}

	// The class is not looked at: a name used by a multi and by a single
	// routine is reported as a single error, where the language gives a group
	// of errors.
	static let redeclarations: [CompileErrorCase] = [
		CompileErrorCase("multi f($a) { 1 }\n1;\nsub f($a, $b) { 2 }", "", line: 3),
		CompileErrorCase("sub f($a) { 1 }\n1;\nmulti f($a, $b) { 2 }", "", line: 3),
	]

	@Test("a multi and a sub of one name are an error that quotes the language, in either order", arguments: MultiDispatchTests.redeclarations)
	func multiAndSub(_ testCase: CompileErrorCase) throws {
		let run = try runProgram(testCase.source)
		let failure = try #require(run.failure, "\(testCase.testDescription): \(run.summary)")
		#expect(failure.primary.message == "Redeclaration of routine 'f'. Did you mean to declare a multi-sub?", "\(failure.primary.message)")
		#expect(failure.primary.line == testCase.line, "\(testCase.testDescription)")
	}

	@Test("a multi without a name is an error of the declaration")
	func multiWithoutName() throws {
		let run = try runProgram("1;\n2;\nmulti sub (Int $a) { 1 }")
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Anon::Multi")
		#expect(failure.primary.message == "An anonymous routine may not take a multi declarator")
		#expect(failure.primary.line == 3)
	}
}
