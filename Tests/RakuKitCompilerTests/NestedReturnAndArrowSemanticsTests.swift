// What compiled blocks with a signature, loops over several values at a
// time and `return` from a block nested in a routine do. Everything that
// allocates runs in both heap modes.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/arrows.programs`, and each row below is
// one of their programs or a variation of one with the value of its last
// statement in place of the output.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

// MARK: Blocks with a signature

@Suite("Compiled programs: blocks with a signature")
struct ArrowBlockSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my $s = 0; for 1, 2, 3, 4 -> $x, $y { $s += $x * $y }; $s", 14),
		ValueCase("my $s = 0; for 1, 2, 3, 4, 5, 6 -> $a, $b, $c { $s += $a * $b * $c }; $s", 126),
		ValueCase("my @a = 1, 2, 3, 4; my $s = 0; for @a -> $x, $y { $s = $s * 10 + $x + $y }; $s", 37),
		ValueCase("my $s = 0; for () -> { $s = 1 }; $s", 0),
		ValueCase("my $s = ''; for 1, 2, 3 -> $x, $y? { $s ~= $y.defined ?? 'B' !! 'A' }; $s", "BA"),
		ValueCase("my $s = 0; for 1, 2, 3 -> $x, $y = 5 { $s += $y }; $s", 7),
		ValueCase("my $b = -> $x, $y { $x + $y }; $b(1, 2)", 3),
		ValueCase("my $b = -> $x, $y = 5 { $x + $y }; $b(1)", 6),
		ValueCase("my $b = -> $x, $y = 5 { $x + $y }; $b(1, 2)", 3),
		ValueCase("my $b = -> { 1 }; $b()", 1),
		ValueCase("my $b = -> $x { $x * 2 }; $b(4) + $b(5)", 18),
		ValueCase("my $x = 1; my $b = -> $x { $x + 1 }; $b(10) * 10 + $x", 111),
		ValueCase("my $b = -> $x, :$n { $x + $n }; $b(1, :n(2))", 3),
		ValueCase("my $b = -> Int $x { $x }; $b(3)", 3),
		ValueCase("sub run($b) { $b(1, 2) }; run(-> $x, $y { $x - $y })", -1),
		ValueCase("sub twice($b) { $b(); $b() }; my $n = 0; twice({ $n++ }); $n", 2),
		ValueCase("my $s = 0; for (1, 2), (3, 4) -> $x { $s += 1 }; $s", 2),
		ValueCase("my $s = ''; for 1, 2 -> $x is copy { $x++; $s ~= $x }; $s", "23"),
		// Every pass of a loop and every call has closures of its own.
		ValueCase("my @b; for 1, 2, 3 -> $i { @b[$i] = -> { $i * 10 } }; @b[1]() + @b[3]()", 40),
		ValueCase("my @b; for 1, 2 -> $i, $j { @b[0] = -> { $i + $j } }; @b[0]()", 3),
		ValueCase("sub mk($n) { -> $x { $x + $n } }; my $a = mk(1); my $b = mk(10); $a(1) * 100 + $b(1)", 211),
		ValueCase("sub mk { my $i = 0; -> { $i++ } }; my $a = mk(); my $b = mk(); $a(); $a(); $a() + $b()", 2),
		ValueCase("sub counter { my $c = 0; return { $c++ } }; my $x = counter(); $x(); $x(); $x()", 2),
	]

	@Test("a block with a signature takes exactly the arguments it names, and a loop gives it several values at a time", arguments: HeapMode.allCases, ArrowBlockSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("a parameter that is left out of a block takes the type object of Mu, or of its own type", arguments: HeapMode.allCases)
	func missingParameterOfABlock(_ mode: HeapMode) throws {
		let untyped = try runProgram("my $b = -> $x? { $x.WHAT }; $b()", mode)
		#expect(untyped.value == .type("Mu"), "\(untyped.summary)")
		let typed = try runProgram("my $b = -> Int $x? { $x.WHAT }; $b()", mode)
		#expect(typed.value == .type("Int"), "\(typed.summary)")
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("my $b = -> $x, $y { $x + $y }; $b(1)", "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		RuntimeErrorCase("my $b = -> $x, $y { $x + $y }; $b(1, 2, 3)", "X::AdHoc", "Too many positionals passed; expected 2 arguments but got 3"),
		RuntimeErrorCase("my $b = -> { 1 }; $b(1)", "X::AdHoc", "Too many positionals passed; expected 0 arguments but got 1"),
		RuntimeErrorCase("my $b = { $_ }; $b(1, 2)", "X::AdHoc", "Too many positionals passed; expected 0 or 1 arguments but got 2"),
		RuntimeErrorCase("my @a = 1, 2; for @a -> { 1 }", "X::AdHoc", "Too many positionals passed; expected 0 arguments but got 1"),
		RuntimeErrorCase("for 1, 2 -> { 1 }", "X::AdHoc", "Too many positionals passed; expected 0 arguments but got 1"),
		RuntimeErrorCase("my $b = -> $x { $x = 5 }; $b(1)", "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RuntimeErrorCase("my $b = -> Int $x { $x }; my $s = 'a'; $b($s)", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int but got Str (\"a\")"),
	]

	@Test("a block called with the wrong number of arguments fails with the message of the language", arguments: HeapMode.allCases, ArrowBlockSemanticsTests.errors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}

	@Test("a loop that runs out of values in the middle of a pass makes the passes before it, then fails", arguments: HeapMode.allCases)
	func partialPass(_ mode: HeapMode) throws {
		let run = try runProgram("for 1, 2, 3 -> $x, $y { say $x + $y }", mode)
		#expect(run.says == [[3]])
		#expect(run.fault?.typeName == "X::AdHoc")
		#expect(run.fault?.message == "Too few positionals passed; expected 2 arguments but got 1")
	}

	@Test("a loop whose block takes a type checks every value, and the passes before the wrong value are made", arguments: HeapMode.allCases)
	func typedLoop(_ mode: HeapMode) throws {
		let run = try runProgram("for 1, 'a' -> Int $x { say $x }", mode)
		#expect(run.says == [[1]])
		#expect(run.fault?.typeName == "X::TypeCheck::Binding::Parameter")
		#expect(run.fault?.message == "Type check failed in binding to parameter '$x'; expected Int but got Str (\"a\")")
	}

	@Test("a loop over five values and three parameters makes one pass and fails in the second", arguments: HeapMode.allCases)
	func partialSecondPass(_ mode: HeapMode) throws {
		let run = try runProgram("for 1, 2, 3, 4, 5 -> $a, $b, $c { say $a + $b + $c }", mode)
		#expect(run.says == [[6]])
		#expect(run.fault?.message == "Too few positionals passed; expected 3 arguments but got 2")
	}
}

// MARK: return from a nested block

@Suite("Compiled programs: return from a block nested in a routine")
struct NestedReturnSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("sub f { if 1 { return 'a' }; 'b' }; f()", "a"),
		ValueCase("sub f { for 1, 2, 3 { return $_ if $_ == 2 }; 'none' }; f()", 2),
		ValueCase("sub f { my $i = 0; while True { $i++; return $i if $i > 3 } }; f()", 4),
		ValueCase("sub f { my $b = { return 'from block' }; $b(); 'after' }; f()", "from block"),
		ValueCase("sub f { my $b = -> $x { return $x * 2 }; $b(4); 'after' }; f()", 8),
		ValueCase("sub f { { return 'inner' }; 'after' }; f()", "inner"),
		ValueCase("sub g($b) { $b(); 'g after' }; sub f { g({ return 'from-f' }); 'f after' }; f()", "from-f"),
		ValueCase("sub f { try { return 'try' }; 'after' }; f()", "try"),
		ValueCase("sub outer { sub inner { return 'inner' }; inner(); 'outer' }; outer()", "outer"),
		ValueCase("sub f { my $b = { return 'x' }; for 1, 2 { $b() }; 'after' }; f()", "x"),
		ValueCase("sub f { my $n = 0; my $b = { $n++; return $n }; $b(); $b(); 'end' }; f()", 1),
		ValueCase("sub f($n) { my $c = { return $n }; if $n > 0 { $c() }; 'end' }; f(0)", "end"),
		ValueCase("sub f($n) { my $c = { return $n }; if $n > 0 { $c() }; 'end' }; f(5)", 5),
		ValueCase("sub fact($n) { return 1 if $n <= 1; return $n * fact($n - 1) }; fact(10)", 3628800),
		ValueCase("sub f { my $b = { return 1 }; $b() + 100 }; f()", 1),
		// With recursion the return ends the routine whose block it is.
		ValueCase("sub rec($n) { my $c = { return \"from $n\" }; if $n < 2 { rec($n + 1); return \"outer $n\" }; $c(); \"not reached\" }; rec(0)", "outer 0"),
		ValueCase("sub rec($n) { my $c = { return \"from $n\" }; if $n < 2 { return rec($n + 1) }; $c(); \"not reached\" }; rec(0)", "from 2"),
		// What `return` gives back.
		ValueCase("sub f { return }; f()", .nilValue),
		ValueCase("sub f { return Nil }; f()", .nilValue),
		ValueCase("sub f { return 1, 2 }; f()", .list([1, 2])),
		ValueCase("sub f { return (1, 2) }; f()", .list([1, 2])),
		ValueCase("my @a = 1, 2; sub f { return @a }; f()", .array([1, 2])),
		ValueCase("sub f { (return 1) + 2 }; f()", 1),
		ValueCase("sub f { my $x = return 4; 5 }; f()", 4),
		ValueCase("sub f { 1, 2 }; f()", .list([1, 2])),
		ValueCase("sub f { return; 5 }; f()", .nilValue),
	]

	@Test("return leaves the routine in whose text it stands, from however deep a block", arguments: HeapMode.allCases, NestedReturnSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("what is printed before a return stays printed, and what comes after it is not", arguments: HeapMode.allCases)
	func printing(_ mode: HeapMode) throws {
		let run = try runProgram("sub f { say 'a'; my $b = { return 1 }; $b(); say 'b' }; f()", mode)
		#expect(run.says == [["a"]])
		#expect(run.value == 1, "\(run.summary)")
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("sub mk { return { return 1 } }; my $c = mk(); $c()", "X::ControlFlow::Return", "Attempt to return outside of immediately-enclosing Routine (i.e. `return` execution is outside the dynamic scope of the Routine where `return` was used)"),
		RuntimeErrorCase("sub mk { my $c = { return 'x' }; $c }; my $b = mk(); $b()", "X::ControlFlow::Return", "Attempt to return outside of immediately-enclosing Routine (i.e. `return` execution is outside the dynamic scope of the Routine where `return` was used)"),
		RuntimeErrorCase("my $c = -> $x { return $x * 2 }; sub f($c) { $c(2) }; f($c)", "X::ControlFlow::Return", "Attempt to return outside of any Routine"),
		RuntimeErrorCase("my $c = { return 5 }; $c()", "X::ControlFlow::Return", "Attempt to return outside of any Routine"),
	]

	@Test("a return that finds no routine alive is an error of the running program", arguments: HeapMode.allCases, NestedReturnSemanticsTests.errors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}

	@Test("the registers and frames after a return from a nested block are as they were, so a loop of them does not exhaust the stack", arguments: HeapMode.allCases)
	func manyReturns(_ mode: HeapMode) throws {
		let run = try runProgram("sub f($n) { my $b = { return $n }; $b(); 0 }; my $s = 0; my $i = 0; while $i < 400 { $s += f($i); $i++ }; $s", mode)
		#expect(run.value == 79800, "\(run.summary)")
	}
}
