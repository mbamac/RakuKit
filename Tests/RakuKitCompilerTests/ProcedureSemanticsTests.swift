// What compiled procedures do: calls with parentheses, as list operators and
// by bare name, calls before the declaration, the value of a procedure,
// `return`, recursion, the variables of the surrounding scope, closures that
// are independent of each other, and the errors of a call with the wrong
// arguments. Every test that does not depend on the heap runs in both heap
// modes.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/subs.programs`, and each row below is one
// of their programs or a variation of one.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

@Suite("Compiled programs: procedures")
struct ProcedureSemanticsTests {
	static let values: [ValueCase] = [
		// Calls
		ValueCase("sub f($x) { $x * 2 }; f(21)", 42),
		ValueCase("sub f($x) { $x * 2 }; f 21", 42),
		ValueCase("my $r = f(21); sub f($x) { $x * 2 }; $r", 42),
		ValueCase("my $r = f 21; sub f($x) { $x * 2 }; $r", 42),
		ValueCase("sub add($a, $b) { $a + $b }; add(40, 2)", 42),
		ValueCase("sub add($a, $b) { $a + $b }; add 40, 2", 42),
		ValueCase("sub add($a, $b) { $a + $b }; add(add(1, 2), add(3, 4))", 10),
		ValueCase("sub f($x) { $x }; f -1", -1),
		ValueCase("sub f($x) { $x }; f 1 + 1", 2),
		ValueCase("sub f($x) { $x }; f (1)", 1),
		ValueCase("sub f { 10 }; f() - 1", 9),
		ValueCase("sub f { 10 }; f() < 20", true),
		ValueCase("sub f($a) { $a }; f 1 ?? 'y' !! 'n'", "y"),
		ValueCase("sub f($a) { $a }; f 0 ?? 'y' !! 'n'", "n"),
		ValueCase("sub f($a) { \"[$a]\" }; f 'a' ~ 'b'", "[ab]"),
		ValueCase("sub f($a) { \"[$a]\" }; (f 'a') ~ 'b'", "[a]b"),
		ValueCase("sub f($a, $b) { \"$a|$b\" }; f 1, 2 + 3", "1|5"),
		ValueCase("sub f($a) { $a }; f 'a', ; 7", 7),
		ValueCase("sub f() { 1 }; f", 1),
		ValueCase("sub f { 1 }; f", 1),
		ValueCase("sub f($x) { $x + 1 }; f(f(1))", 3),
		ValueCase("sub f($x) { $x }; f(Nil)", .nilValue),
		// The value of a procedure
		ValueCase("sub f { 1; 2; 42 }; f()", 42),
		ValueCase("sub f { return 5; 6 }; f()", 5),
		ValueCase("sub f($x) { return $x + 1 }; f(1)", 2),
		ValueCase("sub f { return }; f()", .nilValue),
		ValueCase("sub f { return; 5 }; f()", .nilValue),
		ValueCase("sub f { }; f()", .nilValue),
		ValueCase("sub f($x) { }; f(1)", .nilValue),
		ValueCase("sub f { return Nil }; f()", .nilValue),
		ValueCase("sub f { return Nil }; my $x = f(); $x", .type("Any")),
		ValueCase("sub f { }; my $x = f(); $x", .type("Any")),
		ValueCase("sub f { my $x = 5 }; f()", 5),
		ValueCase("sub f { return 1, 2 }; f()", .list([1, 2])),
		ValueCase("sub f { 1, 2 }; f()", .list([1, 2])),
		ValueCase("sub f { if 0 { 1 } }; f()", .slip([])),
		ValueCase("sub f { if 1 { 7 } }; f()", 7),
		ValueCase("sub f($x) { if $x { 'yes' } else { 'no' } }; f(0) ~ f(1)", "noyes"),
		ValueCase("sub f($x) { if $x { return 'early' }; 'late' }; f(1) ~ f(0)", "earlylate"),
		// Recursion
		ValueCase("sub fact($n) { $n <= 1 ?? 1 !! $n * fact($n - 1) }; fact(10)", 3628800),
		ValueCase("sub fact($n) { $n <= 1 ?? 1 !! $n * fact($n - 1) }; fact(25)", .bigInt("15511210043330985984000000")),
		ValueCase("sub fib($n) { $n < 2 ?? $n !! fib($n - 1) + fib($n - 2) }; fib(15)", 610),
		ValueCase("sub even($n) { $n == 0 ?? True !! odd($n - 1) }; sub odd($n) { $n == 0 ?? False !! even($n - 1) }; even(10)", true),
		ValueCase("sub even($n) { $n == 0 ?? True !! odd($n - 1) }; sub odd($n) { $n == 0 ?? False !! even($n - 1) }; odd(7)", true),
		ValueCase("my $i = 0; sub r { $i++ < 3 ?? r() !! $i }; r()", 4),
		ValueCase("sub depth($n) { $n == 0 ?? 0 !! depth($n - 1) }; depth(1000)", 0),
		// The surrounding scope
		ValueCase("my $n = 1; sub inc { $n++ }; inc; inc; $n", 3),
		ValueCase("my $x = 1; sub bump { $x = 5 }; bump; $x", 5),
		ValueCase("my $x = 1; sub bump { $x = $x + 1 }; bump(); bump(); $x", 3),
		ValueCase("my $n = 10; sub twice { $n = $n * 2 }; twice(); twice(); $n", 40),
		ValueCase("my $n = 1; sub f { my $n = 2; $n }; f() * 10 + $n", 21),
		ValueCase("sub foo { 1 }; { sub foo { 2 }; foo }; foo", 1),
		// Blocks and closures
		ValueCase("my $c = { 42 }; $c()", 42),
		ValueCase("my $c = { 42 }; $c.()", 42),
		// A scalar parameter holds its argument as one item; an array
		// parameter is the array; the topic of a block is the argument itself
		ValueCase("sub f($a) { my @b = $a; @b }; f([1,2,3])", .array([.array([1, 2, 3])])),
		ValueCase("sub f($a) { my @b = $a; @b }; f((1,2,3))", .array([.list([1, 2, 3])])),
		ValueCase("sub f($a) { my @b = $a; @b }; my @x = 1,2,3; f(@x)", .array([.array([1, 2, 3])])),
		ValueCase("sub g($a) { $a[1] }; g([1,2,3])", 2),
		ValueCase("sub g($a) { my @b = $a, 4; @b }; g([1,2,3])", .array([.array([1, 2, 3]), 4])),
		ValueCase("sub f($a) { [$a] }; f([1,2,3])", .array([.array([1, 2, 3])])),
		ValueCase("sub inner($b) { my @c = $b; @c }; sub outer($a) { inner($a) }; outer([1,2,3])", .array([.array([1, 2, 3])])),
		ValueCase("sub f(@a) { my @b = @a; @b }; f([1,2,3])", .array([1, 2, 3])),
		ValueCase("sub g(@a) { [@a] }; g([1,2,3])", .array([1, 2, 3])),
		ValueCase("my $c = { my @b = $_; @b }; $c([1,2,3])", .array([1, 2, 3])),
		ValueCase("sub g($a) { $a }; my @q = g([1,2,3]); @q", .array([.array([1, 2, 3])])),
		ValueCase("sub f($a) { return $a }; my @r = f([1,2,3]); @r", .array([.array([1, 2, 3])])),
		ValueCase("sub f { my $x = (1,2,3); $x }; my @a = f(); @a", .array([.list([1, 2, 3])])),
		ValueCase("sub g { (1,2,3) }; my @b = g(); @b", .array([1, 2, 3])),
		ValueCase("sub h { my @y = 1,2,3; @y }; my @c = h(); @c", .array([1, 2, 3])),
		// $_ belongs to a routine, and a block shares the one around it
		ValueCase("$_ = 5; sub f { $_ }; f()", .type("Any")),
		ValueCase("$_ = 5; sub g { $_ = 9 }; g(); $_", 5),
		ValueCase("sub g { $_ = 3; $_ }; g()", 3),
		ValueCase("sub g { $_ = 3; $_ }; g(); $_", .type("Any")),
		ValueCase("$_ = 5; my $b = { $_ }; $b()", 5),
		ValueCase("$_ = 5; my $b = { $_ }; $b(7)", 7),
		ValueCase("$_ = 5; my $b = { $_ }; $b(7); $_", 5),
		ValueCase("sub mm { $_ = 1; my $b = { $_ }; $b() }; mm()", 1),
		ValueCase("$_ = 5; sub k { my $c = { $_ }; $c() }; k()", .type("Any")),
		// A block gives its variable, so the result can be written to; a
		// copy of the result is a copy
		ValueCase("my $n = 1; my $f = { $n }; $f() = 5; $n", 5),
		ValueCase("my $n = 1; my $f = { $n }; $f()++; $n", 2),
		ValueCase("my $n = 1; my $f = { $n }; my $m = $f(); $m = 7; $n", 1),
		ValueCase("my $c = { 42 }; $c(1)", 42),
		ValueCase("{ 42 }()", 42),
		ValueCase("my $c = { 40 + 2 }; $c.WHAT", .type("Block")),
		ValueCase("sub mk { my $i = 0; return { $i++ } }; my $a = mk(); my $b = mk(); $a(); $a(); $a() * 10 + $b()", 20),
		ValueCase("sub mk($start) { my $i = $start; return { $i++ } }; my $a = mk(10); $a(); $a(); mk(5)() * 100 + $a()", 512),
		ValueCase("sub counter { my $n = 0; return { $n = $n + 1 } }; my $one = counter(); my $two = counter(); $one(); $one(); $one(); $two() * 10 + $one()", 14),
		ValueCase("sub adder($n) { return { $n + 1 } }; my $f = adder(1); my $g = adder(10); $f() * 100 + $g()", 211),
		ValueCase("my $x = 1; my $f = { $x }; $x = 2; $f()", 2),
		ValueCase("my $c = 0; my $f = { $c = $c + 1 }; $f(); $f(); $c", 2),
		ValueCase("sub apply($f) { $f() }; apply({ 7 })", 7),
		// The block gives its variable, not a copy of its value: both calls
		// read the variable after the second assignment.
		ValueCase("sub twice($f) { $f() + $f() }; my $n = 0; twice({ $n = $n + 1 })", 4),
	]

	@Test("a procedure call has the value the language gives it", arguments: HeapMode.allCases, ProcedureSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let printing: [PrintingCase] = [
		PrintingCase("sub ok($n) { say \"ok $n\" }; ok(1); ok 2", [["ok 1"], ["ok 2"]]),
		PrintingCase("say 'ok ', 10*say 'ok 9'", [["ok 9"], ["ok ", 10]]),
		PrintingCase("my $c = 2; sub ok_auto { ++$c; say \"ok $c\" }; ok_auto(); ok_auto;", [["ok 3"], ["ok 4"]]),
		PrintingCase("foo(1); sub foo($x) { say \"foo $x\" }", [["foo 1"]]),
		PrintingCase("foo 1; sub foo($x) { say \"foo $x\" }", [["foo 1"]]),
		PrintingCase("foo; sub foo { say 'foo' }", [["foo"]]),
		PrintingCase("sub ok($n) { say \"ok $n\" }; ok(1),ok(2)", [["ok 1"], ["ok 2"]]),
		PrintingCase("sub foo { say 'in foo'; 1 }; say foo() + 1", [["in foo"], [2]]),
		PrintingCase("sub foo { say 'x' }; say foo()", [["x"], [true]]),
		PrintingCase("sub foo { 1 }; { sub foo { 2 }; say foo }; say foo", [[2], [1]]),
		PrintingCase("sub f { say 'a'; return; say 'b' }; f(); say 'c'", [["a"], ["c"]]),
	]

	@Test("a procedure writes what the language prescribes, in order", arguments: HeapMode.allCases, ProcedureSemanticsTests.printing)
	func printed(_ mode: HeapMode, _ testCase: PrintingCase) throws {
		let run = try runProgram(testCase.source, mode)
		#expect(run.failure == nil, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(run.says == testCase.says, "\(testCase.source.debugDescription)")
	}

	static let probed: [ProbeCase] = [
		ProbeCase("sub f($a, $b) { $a }; f(probe(1), probe(2))", 1, probes: [1, 2]),
		ProbeCase("sub f($a, $b) { $b }; f(probe(1), probe(2))", 2, probes: [1, 2]),
		ProbeCase("sub f($a) { $a + $a }; f(probe(5))", 10, probes: [5]),
		ProbeCase("sub f($a) { $a }; f(probe(5)); f(probe(6))", 6, probes: [5, 6]),
		ProbeCase("sub f($a) { $a }; f(f(probe(3)))", 3, probes: [3]),
		ProbeCase("sub f($a, $b) { $a + $b }; f probe(1), probe(2)", 3, probes: [1, 2]),
	]

	@Test("the arguments of a call are evaluated once, left to right", arguments: HeapMode.allCases, ProcedureSemanticsTests.probed)
	func argumentsOnce(_ mode: HeapMode, _ testCase: ProbeCase) throws {
		try expectProbes(testCase, mode)
	}

	@Test("a runaway recursion is an error of the program, not a crash", arguments: HeapMode.allCases)
	func runawayRecursion(_ mode: HeapMode) throws {
		let run = try runProgram("sub r($n) { r($n + 1) }; r(0)", mode)
		#expect(run.fault?.code == .stackExhausted, "\(run.summary)")
	}
}

/// A program and the arguments of the `say` calls it makes.
struct PrintingCase: Sendable, CustomTestStringConvertible {
	let source: String
	let says: [[ShownValue]]

	var testDescription: String {
		source.debugDescription
	}
}

extension PrintingCase {
	init(_ source: String, _ says: [[ShownValue]]) {
		self.init(source: source, says: says)
	}
}

// MARK: Errors of calls

@Suite("Compiled programs: errors of procedure calls")
struct ProcedureErrorTests {
	static let compileErrors: [CompileErrorCase] = [
		CompileErrorCase("1;\nnonesuch 1", "X::Undeclared::Symbols", line: 2),
		CompileErrorCase("1;\n2;\nnonesuch(1)", "X::Undeclared::Symbols", line: 3),
	]

	@Test("a call of a routine that does not exist is found when compiling, with its class and line", arguments: ProcedureErrorTests.compileErrors)
	func compileError(_ testCase: CompileErrorCase) throws {
		let run = try runProgram(testCase.source)
		let failure = try #require(run.failure, "\(testCase.testDescription): \(run.summary)")
		#expect(failure.primary.typeName == testCase.typeName, "\(testCase.testDescription): \(failure.primary.typeName)")
		#expect(failure.primary.line == testCase.line, "\(testCase.testDescription)")
	}

	// The class is not looked at: a second routine of one name is reported as
	// a single error, where the language gives a group of errors.
	@Test("a second routine of one name is an error that quotes the language, with the line of the second")
	func redeclaredRoutine() throws {
		let run = try runProgram("1;\nsub f { 1 }\nsub f { 2 }")
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.message == "Redeclaration of routine 'f'. Did you mean to declare a multi-sub?")
		#expect(failure.primary.line == 3)
	}

	@Test("a parameter named twice is an error that quotes the language")
	func redeclaredParameter() throws {
		let run = try runProgram("sub f($x, $x) { 1 }")
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.message.hasPrefix("Redeclaration of symbol '$x'"))
	}

	@Test("an error found when compiling stops everything: nothing runs, not even what came before")
	func nothingRunsAfterACompileError() throws {
		let run = try runProgram("say 'first'; nonesuch(1)")
		#expect(run.failure != nil)
		#expect(run.says.isEmpty)
	}

	static let notImplemented: [String] = [
		"sub f(**%x) { 1 }",
		"sub f(+$x) { 1 }",
		"my $n = 'abs'; 5.\"$n\"(a => 1)",
		"my %h; %h<a>:delete",
		"my $x = &return",
	]

	@Test("a pseudo-package lookup of a routine without a value is an X::NYI error of the running program, with the line of the construct", arguments: HeapMode.allCases)
	func pseudoPackageRoutineIsNotYetImplemented(_ mode: HeapMode) throws {
		let source = "1;\n2;\nmy $x = CORE::<&die>"
		let run = try runProgram(source, mode)
		let fault = try #require(run.fault, "\(source.debugDescription): \(run.summary)")
		#expect(fault.typeName == "X::NYI", "\(fault.typeName)")
		#expect(fault.line == 3, "\(source.debugDescription): \(run.summary)")
	}

	@Test("an array declared with a type of its elements is an empty array, and takes only values of that type", arguments: HeapMode.allCases)
	func typedArrayDeclaration(_ mode: HeapMode) throws {
		let empty = try runProgram("my Int @a; @a", mode)
		#expect(empty.value == .array([]), "\(empty.summary)")
		let filled = try runProgram("my Int @a; @a[1] = 5; @a", mode)
		#expect(filled.value == .array([.type("Any"), 5]), "\(filled.summary)")
		let refused = try runProgram("my Int @a; @a[0] = 'x'", mode)
		#expect(refused.fault?.typeName == "X::TypeCheck::Assignment", "\(refused.summary)")
	}

	@Test("a named argument of a built-in routine is ignored and a flattened list is spread, as in the language", arguments: HeapMode.allCases)
	func namedAndFlattenedArguments(_ mode: HeapMode) throws {
		// Expected values come from running the language: `say(a => 1)` prints an empty line, `say(|(1, 2))` prints 12.
		let named = try runProgram("say(a => 1)", mode)
		#expect(named.failure == nil && named.fault == nil, "\(named.summary)")
		let flattened = try runProgram("say(|(1, 2))", mode)
		#expect(flattened.failure == nil && flattened.fault == nil, "\(flattened.summary)")
		#expect(flattened.says == [[1, 2]], "\(flattened.summary)")
	}

	@Test("what the compiler does not do yet is an X::NYI error with the line of the construct", arguments: ProcedureErrorTests.notImplemented)
	func notYetImplemented(_ source: String) throws {
		let run = try runProgram("1;\n2;\n" + source)
		let failure = try #require(run.failure, "\(source.debugDescription): \(run.summary)")
		#expect(failure.primary.typeName == "X::NYI", "\(source.debugDescription): \(failure.primary.typeName)")
		#expect(failure.primary.line == 3, "\(source.debugDescription)")
	}

	static let runtimeErrors: [RuntimeErrorCase] = [
		RuntimeErrorCase("sub f($x) { $x }; my $y = 1; f($y, $y)", "X::AdHoc", "Too many positionals passed; expected 1 argument but got 2"),
		RuntimeErrorCase("sub f($x, $y) { $x }; my $v = 1; f($v)", "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		RuntimeErrorCase("sub f($x, $y, $z) { $x }; my $v = 1; f($v)", "X::AdHoc", "Too few positionals passed; expected 3 arguments but got 1"),
		RuntimeErrorCase("sub f { 1 }; my $v = 1; f($v)", "X::AdHoc", "Too many positionals passed; expected 0 arguments but got 1"),
		RuntimeErrorCase("sub f($x) { $x = 5 }; my $y = 1; f($y)", "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RuntimeErrorCase("sub g($a) { $a = 1 }; g([1,2])", "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RuntimeErrorCase("sub f($x) { $x }; f(1)(2)","X::Method::NotFound", "No such method 'CALL-ME' for invocant of type 'Int'"),
		RuntimeErrorCase("my $c = { 42 }; my $v = 1; $c($v, $v)", "X::AdHoc", "Too many positionals passed; expected 0 or 1 arguments but got 2"),
		RuntimeErrorCase("return 1", "X::ControlFlow::Return", "Attempt to return outside of any Routine"),
		RuntimeErrorCase("my $c = { return 5 }; $c()", "X::ControlFlow::Return", "Attempt to return outside of any Routine"),
		RuntimeErrorCase("my $c = -> $x { return $x }; $c(1)", "X::ControlFlow::Return", "Attempt to return outside of any Routine"),
	]

	@Test("a call whose arguments are not literals fails while running, with the class and message of the language", arguments: HeapMode.allCases, ProcedureErrorTests.runtimeErrors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}

	@Test("the result of a routine is a value, not the variable it was computed from", arguments: HeapMode.allCases)
	func routineResultIsNotWritable(_ mode: HeapMode) throws {
		let run = try runProgram("my $n = 1; sub f { $n }; f() = 5", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::Assignment::RO", "\(run.summary)")
		let unchanged = try runProgram("my $n = 1; sub f { $n }; try { f() = 5 }; $n", mode)
		#expect(unchanged.value == 1, "\(unchanged.summary)")
	}

	@Test("what a program printed before it failed in a call stays printed", arguments: HeapMode.allCases)
	func outputBeforeTheFailure(_ mode: HeapMode) throws {
		let run = try runProgram("sub f($x) { $x }; my $y = 1; say 'reached'; f($y, $y); say 'never'", mode)
		#expect(run.says == [["reached"]])
		#expect(run.fault?.typeName == "X::AdHoc")
	}

	@Test("the failure of a call carries the line of the call", arguments: HeapMode.allCases)
	func lineOfTheFailure(_ mode: HeapMode) throws {
		let run = try runProgram("sub f($x) { $x }\nmy $y = 1;\n$y;\nf($y, $y)", mode)
		#expect(run.fault?.line == 4, "\(run.summary)")
	}
}

// Checks of a call against a signature: a call whose literal arguments can
// never work is an error found when compiling. Kept in a suite of its own so
// that a missing check fails here and nowhere else.
@Suite("Compiled programs: checks of a call against the signature")
struct DeferredCallCheckTests {
	static let compileErrors: [CompileErrorCase] = [
		CompileErrorCase("1;\n2;\nsub f($x) { $x }; f(1, 2)", "X::TypeCheck::Argument", line: 3),
		CompileErrorCase("sub f($x) { $x }\nf()", "X::TypeCheck::Argument", line: 2),
		CompileErrorCase("sub f { 1 }\n1;\nf(1)", "X::TypeCheck::Argument", line: 3),
		CompileErrorCase("sub f { 1 }\n1;\nf 1", "X::TypeCheck::Argument", line: 3),
		CompileErrorCase("sub f($x, $y) { 1 }\n1;\nf(1)", "X::TypeCheck::Argument", line: 3),
		CompileErrorCase("sub f() { 1 }\n1;\nf 2", "X::TypeCheck::Argument", line: 3),
		CompileErrorCase("multi f(Int $a) { 1 }\nmulti f(Str $a) { 2 }\nf(1.5)", "X::TypeCheck::Argument", line: 3),
		CompileErrorCase("multi f(Int $a) { 1 }\nmulti f(Str $a) { 2 }\nf(1, 2)", "X::TypeCheck::Argument", line: 3),
		CompileErrorCase("multi f(Int $a) { 1 }\nmulti f(Str $a) { 2 }\nf(Nil)", "X::TypeCheck::Argument", line: 3),
	]

	@Test("a call whose literal arguments can never work is found when compiling, with its class and line", arguments: DeferredCallCheckTests.compileErrors)
	func compileError(_ testCase: CompileErrorCase) throws {
		let run = try runProgram(testCase.source)
		let failure = try #require(run.failure, "\(testCase.testDescription): \(run.summary)")
		#expect(failure.primary.typeName == testCase.typeName, "\(testCase.testDescription): \(failure.primary.typeName)")
		#expect(failure.primary.line == testCase.line, "\(testCase.testDescription)")
	}

	@Test("the message of a call with the wrong number of literal arguments names the call and the signature")
	func literalArityMessages() throws {
		let tooMany = try runProgram("sub foo($x) { $x }; foo(1, 2)")
		#expect(tooMany.failure?.primary.message == "Calling foo(Int, Int) will never work with declared signature ($x)")
		let tooFew = try runProgram("sub foo($x, $y) { $x }; foo(1)")
		#expect(tooFew.failure?.primary.message == "Calling foo(Int) will never work with declared signature ($x, $y)")
		let none = try runProgram("sub foo($x) { $x }; foo()")
		#expect(none.failure?.primary.message == "Calling foo() will never work with declared signature ($x)")
		let strings = try runProgram("sub foo { 1 }; foo('a')")
		#expect(strings.failure?.primary.message == "Calling foo(Str) will never work with declared signature ()")
	}

	@Test("the message of literals that fit no candidate lists the candidates")
	func multiMessage() throws {
		let run = try runProgram("multi f(Int $a) { 1 }; multi f(Str $a) { 2 }; f(1.5)")
		let message = run.failure?.primary.message.split(separator: "\n").map(String.init) ?? []
		#expect(message.first == "Calling f(Rat) will never work with any of these multi signatures:", "\(message)")
		#expect(Array(message.dropFirst()) == ["    (Int $a)", "    (Str $a)"], "\(message)")
	}

	@Test("an error found when compiling stops everything: nothing runs, not even what came before")
	func nothingRuns() throws {
		let run = try runProgram("say 'first'; sub f($x) { $x }; f(1, 2)")
		#expect(run.failure != nil)
		#expect(run.says.isEmpty)
	}

	@Test("an argument of the wrong type for a typed parameter is a binding error", arguments: HeapMode.allCases)
	func typedParameter(_ mode: HeapMode) throws {
		let run = try runProgram("sub f(Int $x) { $x }; my $v = 'a'; f($v)", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::TypeCheck::Binding::Parameter")
		#expect(fault.message == "Type check failed in binding to parameter '$x'; expected Int but got Str (\"a\")")
	}
}

/// A program that fails while running, with the class and message of the
/// failure.
struct RuntimeErrorCase: Sendable, CustomTestStringConvertible {
	let source: String
	let typeName: String
	let message: String

	var testDescription: String {
		source.debugDescription
	}
}

extension RuntimeErrorCase {
	init(_ source: String, _ typeName: String, _ message: String) {
		self.init(source: source, typeName: typeName, message: message)
	}
}
