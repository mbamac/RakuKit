// Tests of what compiled loops, `for`, statement modifiers and conditionals
// with a pointy block do: the value a program ends with, the order of what
// it prints, the variables a loop leaves behind, and the safepoints a loop
// passes. Every test that does not depend on the heap runs in both heap
// modes.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/control.programs`, and each row below is
// one of their programs or a variation of one. Every loop ends: a counter
// bounds it.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

// MARK: while, until, repeat

@Suite("Compiled programs: while, until and repeat")
struct LoopSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my $i = 0; while $i < 3 { $i++ }; $i", 3),
		ValueCase("my $i = 0; while $i < 0 { $i++ }; $i", 0),
		ValueCase("my $i = 5; until $i == 0 { $i-- }; $i", 0),
		ValueCase("my $i = 10; until $i >= 3 { $i++ }; $i", 10),
		// The four forms of repeat run their body at least once.
		ValueCase("my $i = 0; repeat { $i++ } while $i < 3; $i", 3),
		ValueCase("my $i = 5; repeat { $i++ } while $i < 3; $i", 6),
		ValueCase("my $i = 0; repeat { $i++ } until $i >= 3; $i", 3),
		ValueCase("my $i = 5; repeat { $i++ } until $i >= 3; $i", 6),
		ValueCase("my $i = 0; repeat while $i < 3 { $i++ }; $i", 3),
		ValueCase("my $i = 5; repeat while $i < 3 { $i++ }; $i", 6),
		ValueCase("my $i = 0; repeat until $i >= 3 { $i++ }; $i", 3),
		ValueCase("my $i = 5; repeat until $i >= 3 { $i++ }; $i", 6),
		// A pointy block takes the value of the condition.
		ValueCase("my $s = ''; my $n = 3; while $n -> $v { $s ~= $v; $n-- }; $s", "321"),
		ValueCase("my $s = ''; my $n = 3; until $n == 0 -> $v { $s ~= ($v ?? 'T' !! 'F'); $n-- }; $s", "FFF"),
		// In the first turn of a repeat nothing was checked yet: the
		// parameter is a type object.
		ValueCase("my $s = ''; my $n = 2; repeat while $n -> $x { $s ~= ($x.defined ?? 'D' !! 'U'); $n-- }; $s", "UD"),
		ValueCase("my $s = ''; my $n = 0; repeat until $n >= 2 -> $x { $s ~= ($x.defined ?? 'D' !! 'U'); $n++ }; $s", "UD"),
		ValueCase("my $s = ''; my $n = 2; repeat -> $x { $s ~= ($x.defined ?? 'D' !! 'U'); $n-- } while $n; $s", "UD"),
		// What the body declares is new in every turn.
		ValueCase("my $i = 0; my $s = ''; while $i < 3 { my $v = $i; $s ~= $v; $i++ }; $s", "012"),
		ValueCase("my $i = 0; my @c; while $i < 3 { my $v = $i * 10; @c[$i] = { $v }; $i++ }; my $f = @c[0]; my $g = @c[2]; $f() + $g()", 20),
		// A loop that is the last statement of a procedure gives Nil.
		ValueCase("sub f { my $i = 0; while $i < 2 { $i++ } }; f()", .nilValue),
		ValueCase("sub f { my $i = 0; while 1 { $i++; return $i if $i > 2 } }; f()", 3),
		ValueCase("sub f { my $i = 0; repeat { $i++; return $i if $i > 1 } while $i < 9; 0 }; f()", 2),
	]

	@Test("a loop runs its body as long as its condition says, and leaves the variables as the body did", arguments: HeapMode.allCases, LoopSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let printing: [PrintingCase] = [
		PrintingCase("my $i = 0; while $i < 3 { say $i; $i++ }; say 'after'", [[0], [1], [2], ["after"]]),
		PrintingCase("my $i = 3; until $i == 0 { say $i; $i-- }", [[3], [2], [1]]),
		PrintingCase("my $i = 0; while $i < 0 { say 'never' }; say 'skipped'", [["skipped"]]),
		PrintingCase("my $i = 5; repeat { say $i; $i++ } while $i < 3", [[5]]),
		PrintingCase("my $i = 0; repeat { say $i; $i++ } until $i >= 2", [[0], [1]]),
		PrintingCase("my $i = 9; repeat while $i < 2 { say $i; $i++ }", [[9]]),
		PrintingCase("my $i = 9; repeat until $i >= 2 { say $i; $i++ }", [[9]]),
		PrintingCase("my $n = 3; while $n -> $v { say $v; $n-- }", [[3], [2], [1]]),
		PrintingCase("my $n = 0; until $n >= 2 -> $v { say $v.WHAT; $n++ }", [[.type("Bool")], [.type("Bool")]]),
	]

	@Test("the body of a loop runs the number of times its condition allows, in order", arguments: HeapMode.allCases, LoopSemanticsTests.printing)
	func printed(_ mode: HeapMode, _ testCase: PrintingCase) throws {
		let run = try runProgram(testCase.source, mode)
		#expect(run.failure == nil, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(run.says == testCase.says, "\(testCase.source.debugDescription): \(run.summary)")
	}

	@Test("a repeat without a condition is an error of the syntax", arguments: HeapMode.allCases)
	func repeatWithoutCondition(_ mode: HeapMode) throws {
		let run = try runProgram("1;\nrepeat { 1 }", mode)
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Syntax::Missing")
	}
}

// MARK: for

@Suite("Compiled programs: for")
struct ForSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my @a = 1,2,3; my $s = 0; for @a { $s += $_ }; $s", 6),
		ValueCase("my $s = 0; for 1, 2, 3 { $s += $_ }; $s", 6),
		ValueCase("my $s = 0; for (1, 2, 3) { $s += $_ }; $s", 6),
		ValueCase("my $s = ''; for <a b c> { $s ~= $_ }; $s", "abc"),
		ValueCase("my $c = 0; for () { $c++ }; $c", 0),
		ValueCase("my $c = 0; for 5 { $c = $_ }; $c", 5),
		ValueCase("my $c = 0; for 'a' { $c++ }; $c", 1),
		// The topic is an alias of the element: writing to it writes to the array.
		ValueCase("my @a = 1,2,3; for @a { $_ *= 10 }; @a", .array([10, 20, 30])),
		ValueCase("my @a = 1,2,3; for @a { $_++ }; @a", .array([2, 3, 4])),
		ValueCase("my @a = 1,2,3; for @a { $_ = 0 }; @a", .array([0, 0, 0])),
		// A variable holding a list is one element of the loop.
		ValueCase("my @a = 1,2,3; my $s = @a; my $c = 0; for $s { $c++ }; $c", 1),
		ValueCase("my @a = 1,2,3; my $c = 0; for @a, 3 { $c++ }; $c", 2),
		ValueCase("my $x = 1; for $x { $_ = 2 }; $x", 2),
		// A pointy block takes each element, read-only.
		ValueCase("my $s = 0; for 1, 2, 3 -> $x { $s += $x }; $s", 6),
		ValueCase("my @a = 1,2,3; my $s = 0; for @a -> $x { $s += $x }; $s", 6),
		// The topic of the code around the loop is back after it.
		ValueCase("my $x; for 1, 2 { $x = $_ }; $x", 2),
		ValueCase("$_ = 'outer'; my $x; for 1, 2 { $x = $_ }; $_", "outer"),
		ValueCase("$_ = 'outer'; my $x; for 1, 2 -> $y { $x = $y }; $_", "outer"),
		ValueCase("my $s = ''; for 1, 2 { $s ~= $_; for 5 { $s ~= $_ }; $s ~= $_ }; $s", "151252"),
		ValueCase("my $s = ''; for 1, 2 { my $o = $_; for 5, 6 { $s ~= $o ~ $_ ~ ',' } }; $s", "15,16,25,26,"),
		// The closures made in the body do not share what the body declares,
		// nor the topic.
		ValueCase("my @subs; for 1, 2, 3 { my $v = $_; @subs[$v - 1] = { $v } }; my $f0 = @subs[0]; my $f1 = @subs[1]; my $f2 = @subs[2]; $f0() * 100 + $f1() * 10 + $f2()", 123),
		ValueCase("my @subs; for 1, 2, 3 { @subs[$_ - 1] = { $_ } }; my $f0 = @subs[0]; my $f1 = @subs[1]; my $f2 = @subs[2]; $f0() * 100 + $f1() * 10 + $f2()", 123),
		ValueCase("my @subs; for 1, 2, 3 -> $x { @subs[$x - 1] = { $x } }; my $f0 = @subs[0]; my $f1 = @subs[1]; my $f2 = @subs[2]; $f0() * 100 + $f1() * 10 + $f2()", 123),
		// As the last statement of a procedure a loop gives Nil, and return
		// leaves it at once.
		ValueCase("sub f { for 1, 2 { } }; f()", .nilValue),
		ValueCase("sub f { for 1, 2, 3 { return $_ if $_ > 1 }; 99 }; f()", 2),
	]

	@Test("a for loop gives every element to the body, as an alias in the topic or a read-only parameter", arguments: HeapMode.allCases, ForSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("the elements of a for loop over an array are the elements themselves, in order", arguments: HeapMode.allCases)
	func order(_ mode: HeapMode) throws {
		let run = try runProgram("for 1, 2 { say $_; for 5, 6 { say $_ }; say $_ }", mode)
		#expect(run.says == [[1], [5], [6], [1], [2], [5], [6], [2]], "\(run.summary)")
	}

	@Test("incrementing the topic of a loop over literals fails as incrementing a literal does", arguments: HeapMode.allCases)
	func incrementOfALiteralElement(_ mode: HeapMode) throws {
		let run = try runProgram("for 1, 2 { $_++ }", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::Multi::NoMatch", "\(run.summary)")
		#expect(fault.message.hasPrefix("Cannot resolve caller"), "\(run.summary)")
	}

	// The language says X::AdHoc, "Cannot assign to an immutable value".
	@Test("assigning to the topic of a loop over literals is an error of the program", arguments: HeapMode.allCases)
	func assignmentToALiteralElement(_ mode: HeapMode) throws {
		let run = try runProgram("my $x = 0; for 1, 2 { $_ = 5 }", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::AdHoc", "\(run.summary)")
		#expect(fault.message == "Cannot assign to an immutable value", "\(run.summary)")
	}
}

// MARK: Statement modifiers

@Suite("Compiled programs: statement modifiers")
struct ModifierSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my $x = 0; $x++ if 1; $x", 1),
		ValueCase("my $x = 0; $x++ if 0; $x", 0),
		ValueCase("my $x = 0; $x++ unless 0; $x", 1),
		ValueCase("my $x = 0; $x++ unless 1; $x", 0),
		ValueCase("my $i = 0; $i++ while $i < 3; $i", 3),
		ValueCase("my $i = 0; $i++ until $i >= 3; $i", 3),
		ValueCase("my $s = 0; $s += $_ for 1, 2, 3; $s", 6),
		ValueCase("my @a = 1,2,3; $_ *= 10 for @a; @a", .array([10, 20, 30])),
		ValueCase("my $s = ''; $s ~= $_ for <a b>; $s", "ab"),
		ValueCase("my $s = ''; $s ~= $_ for <1 2 3>; $s", "123"),
		// A condition before a loop: the condition is asked for every element.
		ValueCase("my $s = 0; $s += $_ if $_ > 1 for 1, 2, 3; $s", 5),
		ValueCase("my $s = 0; $s++ unless 0 for 1, 2; $s", 2),
		ValueCase("my $s = 0; $s++ unless 1 for 1, 2; $s", 0),
		ValueCase("my $s = 0; $s++ if 1 while $s < 3; $s", 3),
		ValueCase("my $s = 0; $s++ if 1 while 0; $s", 0),
		// A bare block in front of a modifier is called.
		ValueCase("my $a = 0; { $a++ } for 1, 2, 3; $a", 3),
		ValueCase("my $a = 0; { $a++ } if 1; $a", 1),
		ValueCase("my $a = 0; { $a++ } if 0; $a", 0),
		ValueCase("my $a = 0; { $a++ } unless 0; $a", 1),
		ValueCase("my $i = 0; { $i++ } while $i < 3; $i", 3),
		ValueCase("my $i = 0; { $i++ } until $i >= 3; $i", 3),
		// The topic comes back, and the modifier makes no block of its own.
		ValueCase("$_ = 'outer'; my $x; $x = $_ for 1, 2; $_", "outer"),
		ValueCase("my $x; $x = $_ for 1, 2; $x", 2),
		ValueCase("my $x = 7; my $y = ($x if 1); $y", 7),
		// A condition that is not met leaves an empty slip.
		ValueCase("(1 if 0)", .slip([])),
		ValueCase("my @r = (1 if 0); @r", .array([])),
		ValueCase("my @r = (1 if 1); @r", .array([1])),
	]

	@Test("a modifier repeats or skips the statement before it, and a condition before a loop is asked for each turn", arguments: HeapMode.allCases, ModifierSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let printing: [PrintingCase] = [
		PrintingCase("say $_ for 1, 2", [[1], [2]]),
		PrintingCase("say $_ * 2 for 1, 2, 3", [[2], [4], [6]]),
		PrintingCase("say 'a' if 1", [["a"]]),
		PrintingCase("say 'a' if 0", []),
		PrintingCase("say 'a' unless 0", [["a"]]),
		PrintingCase("say 'a' unless 1", []),
		PrintingCase("my $i = 0; say $i++ while $i < 3", [[0], [1], [2]]),
		PrintingCase("my $i = 0; say $i++ until $i >= 3", [[0], [1], [2]]),
		PrintingCase("say $_ if $_ > 1 for 1, 2, 3", [[2], [3]]),
		PrintingCase("say 'x' unless 0 for 1, 2", [["x"], ["x"]]),
		PrintingCase("{ say 'block' } if 1", [["block"]]),
		PrintingCase("{ say 'block' } if 0", []),
	]

	@Test("a modifier runs the statement before it as often as it says, in order", arguments: HeapMode.allCases, ModifierSemanticsTests.printing)
	func printed(_ mode: HeapMode, _ testCase: PrintingCase) throws {
		let run = try runProgram(testCase.source, mode)
		#expect(run.failure == nil, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(run.says == testCase.says, "\(testCase.source.debugDescription): \(run.summary)")
	}

	static let confused: [String] = [
		"1 for 1, 2 for 3, 4",
		"1 for 1, 2 if 1",
		"1 if 1 if 1",
	]

	@Test("two modifiers in an order the language does not take are a syntax error", arguments: HeapMode.allCases, ModifierSemanticsTests.confused)
	func confusedModifiers(_ mode: HeapMode, _ source: String) throws {
		let run = try runProgram("1;\n" + source, mode)
		let failure = try #require(run.failure, "\(source.debugDescription): \(run.summary)")
		#expect(failure.primary.typeName == "X::Syntax::Confused", "\(source.debugDescription)")
	}
}

// MARK: if with a pointy block

@Suite("Compiled programs: conditionals with a pointy block")
struct PointyConditionalSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("if 0 { 1 } elsif 5 -> $v { $v } else { 3 }", 5),
		ValueCase("if 7 -> $v { $v * 2 }", 14),
		// An else takes the value of the condition that was checked last.
		ValueCase("if 0 { 1 } else -> $v { $v }", 0),
		ValueCase("if 0 { 1 } elsif '' { 2 } else -> $w { $w }", ""),
		ValueCase("if 0 { 1 } elsif Any { 2 } else -> $w { $w }", .type("Any")),
		ValueCase("unless 0 -> $v { $v }", 0),
		ValueCase("if 5 { 1 } else -> $v { 2 }", 1),
		// An if does not set the topic.
		ValueCase("if 'abc' { $_ }", .type("Any")),
		ValueCase("my $v = 0; if 3 -> $x { $v = $x }; $v", 3),
		ValueCase("my $v = 0; if 3 -> $x { $v = $x * 2 } else { $v = 1 }; $v", 6),
		ValueCase("if 0 { 1 } elsif 0 { 2 } elsif 9 -> $z { $z + 1 }", 10),
		ValueCase("if 1 -> { 8 }", 8),
		ValueCase("sub f { if 0 { 5 } }; f()", .slip([])),
		ValueCase("sub f { if 1 { 5 } }; f()", 5),
	]

	@Test("a pointy block after the condition takes the value that was checked", arguments: HeapMode.allCases, PointyConditionalSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("the parameter of a pointy block after a condition is read-only", arguments: HeapMode.allCases)
	func parameterIsReadOnly(_ mode: HeapMode) throws {
		let run = try runProgram("if 1 -> $v { $v = 6 }", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::AdHoc", "\(run.summary)")
		#expect(fault.message == "Cannot assign to a readonly variable or a value", "\(run.summary)")
	}

	@Test("only the branch that is chosen runs, and the condition behind it is not asked", arguments: HeapMode.allCases)
	func onlyTheChosenBranchRuns(_ mode: HeapMode) throws {
		let run = try runProgram("if probe(0) { say 'a' } elsif probe(5) -> $v { say $v } elsif probe(7) { say 'c' }", mode)
		#expect(run.says == [[5]], "\(run.summary)")
		#expect(run.probes == [0, 5], "\(run.summary)")
	}
}

// MARK: Safepoints

@Suite("Compiled programs: loops and safepoints")
struct LoopSafepointTests {
	// A loop turn is a backward jump, which counts towards a safepoint. A
	// source of a thousand turns with a safepoint every ten passes about a
	// hundred; the programs that start the loop make no calls of their own.
	static let loops: [(String, String)] = [
		("while", "my $i = 0; while $i < 1000 { $i = $i + 1 }"),
		("until", "my $i = 0; until $i >= 1000 { $i = $i + 1 }"),
		// The first turn of a repeat is not a jump back, so these take one
		// turn more to make a thousand jumps.
		("repeat while", "my $i = 0; repeat { $i = $i + 1 } while $i < 1001"),
		("repeat until", "my $i = 0; repeat { $i = $i + 1 } until $i >= 1001"),
		("while modifier", "my $i = 0; $i = $i + 1 while $i < 1000"),
		("for", "my @a; @a[999] = 0; my $n = 0; for @a { $n = $n + 1 }"),
	]

	@Test("every turn of a loop counts towards a safepoint", arguments: HeapMode.allCases, LoopSafepointTests.loops.map { $0.0 })
	func turnsCount(_ mode: HeapMode, _ name: String) throws {
		let entry = LoopSafepointTests.loops.first(where: { $0.0 == name })
		let source = try #require(entry?.1)
		let (failed, passed): (Bool, Int) = try onLargeStack {
			let recorder = CallRecorder()
			var runtime = try makeCompilerRuntime(mode, recorder: recorder, safepointInterval: 10)
			let before = runtime.vmStatistics.safepoints
			let outcome = runUnit(source, &runtime)
			let after = runtime.vmStatistics.safepoints
			var failed = true
			if case .value = outcome {
				failed = false
			}
			return (failed, after - before)
		}
		#expect(!failed, "\(name): did not finish")
		#expect(passed >= 100, "\(name): \(passed) safepoints for a thousand turns")
		#expect(passed <= 110, "\(name): \(passed) safepoints for a thousand turns")
	}

	@Test("a loop that never turns passes no safepoint", arguments: HeapMode.allCases)
	func noTurnsNoSafepoints(_ mode: HeapMode) throws {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(mode, recorder: recorder, safepointInterval: 10)
		let before = runtime.vmStatistics.safepoints
		_ = runUnit("my $i = 0; while $i < 0 { $i = $i + 1 }", &runtime)
		let after = runtime.vmStatistics.safepoints
		#expect(after == before)
	}
}
