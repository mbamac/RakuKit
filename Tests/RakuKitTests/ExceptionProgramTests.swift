// try, die and END as a host sees them: the class, message and line of the
// error a program ends with, the output that still arrives, the END blocks
// that run after an error, and the interpreter that stays usable.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/exceptions.programs`.

import Foundation
import RakuKit
import Testing

@Suite("Exceptions: the error a program ends with")
struct DieErrorTests {
	static let cases: [(String, String, String)] = [
		("die 'x'", "X::AdHoc", "x"),
		("die", "X::AdHoc", "Died"),
		("die 42", "X::AdHoc", "42"),
		("die 'a', 'b'", "X::AdHoc", "ab"),
		("die 'Here is ', 3", "X::AdHoc", "Here is 3"),
		("die \"x\\n\"", "X::AdHoc", "x\n"),
		("die ''", "X::AdHoc", ""),
		("sub f { die 'in f' }; f()", "X::AdHoc", "in f"),
		("sub f { die 'in f' }; sub g { f() }; g()", "X::AdHoc", "in f"),
		("try { die 'first' }; die", "X::AdHoc", "first"),
		("my $e; try { die 'x' }; $e = $!; die $e", "X::AdHoc", "x"),
		// A Failure ends the program when its statement is sunk; evaluate does not sink the last one.
		("7 % 0; 1", "X::Numeric::DivideByZero", "Attempt to divide 7 by zero using %"),
		("7 div 0; 1", "X::Numeric::DivideByZero", "Attempt to divide 7 by zero using div"),
		("7 mod 0", "X::Numeric::DivideByZero", "Attempt to divide 7 by zero using div"),
		("5.nonesuch", "X::Method::NotFound", "No such method 'nonesuch' for invocant of type 'Int'"),
		("Int.nonesuch", "X::Method::NotFound", "No such method 'nonesuch' for invocant of type 'Int'"),
		("1 += 1", "X::Assignment::RO", "Cannot modify an immutable Int (1)"),
		("Int.succ", "X::Numeric::Uninitialized", "Use of uninitialized value of type Int in numeric context"),
		("'abc' + 1", "X::Str::Numeric", "Cannot convert string to number: base-10 number must begin with valid digits or '.' in '<HERE>abc' (indicated by <HERE>)"),
		("'5x' + 1", "X::Str::Numeric", "Cannot convert string to number: trailing characters after number in '5<HERE>x' (indicated by <HERE>)"),
	]

	@Test("an error the program does not catch reaches the host with its class and message", arguments: DieErrorTests.cases)
	func classAndMessage(_ source: String, _ typeName: String, _ message: String) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, source)
		#expect(error.typeName == typeName, "\(source.debugDescription): \(error)")
		#expect(error.message == message, "\(source.debugDescription): \(error)")
	}

	@Test("the error carries the line of the statement that raised it", arguments: [
		("1;\n2;\ndie 'x'", 3),
		("say 1;\ndie", 2),
		("my $x = 1;\n$x = 2;\n7 % 0;\n1", 3),
		("1;\n2;\n5.nonesuch", 3),
		("1;\ntry { die 'x' };\n3;\ndie 'y'", 4),
	] as [(String, Int)])
	func line(_ source: String, _ line: Int) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, source)
		#expect(error.line == line, "\(source.debugDescription): \(error)")
	}

	@Test("what the program printed before the error stays printed, and what follows the error does not run")
	func outputAroundTheError() throws {
		let host = try CollectedInterpreter()
		_ = try raisedError(host.interpreter, "say 'a'; die 'b'; say 'c'")
		#expect(host.output.text == "a\n")
	}

	@Test("the interpreter is usable after an error, with its package variables")
	func usableAfterDie() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("our $kept = 3")
		_ = try raisedError(host.interpreter, "die 'x'")
		_ = try raisedError(host.interpreter, "sub f { die 'y' }; f()")
		let value = try host.evaluate("our $kept; $kept + 1")
		#expect(value.int == 4)
	}

	@Test("an error does not leave a half-finished state: the next call starts clean")
	func nextCallStartsClean() throws {
		let host = try CollectedInterpreter()
		for round in 0..<20 {
			_ = try raisedError(host.interpreter, "sub f($n) { $n == 0 ?? die 'bottom' !! f($n - 1) }; f(\(round))")
		}
		let value = try host.evaluate("1 + 1")
		#expect(value.int == 2)
	}
}

@Suite("Exceptions: try")
struct TryProgramTests {
	static let cases: [SimpleValueCase] = [
		SimpleValueCase("try { 42 }", .int(42)),
		SimpleValueCase("try 42", .int(42)),
		SimpleValueCase("try 1 + 1", .int(2)),
		SimpleValueCase("try { die 'x' }", .none),
		SimpleValueCase("try die 'x'", .none),
		SimpleValueCase("my $r = try { 40 + 2 }; $r", .int(42)),
		SimpleValueCase("my $r = try { die 'x'; 5 }; defined $r", .bool(false)),
		SimpleValueCase("try { die 'x' }; $!.message", .string("x")),
		SimpleValueCase("try { die }; $!.message", .string("Died")),
		SimpleValueCase("try { die 42 }; $!.message", .string("42")),
		SimpleValueCase("try { die 42 }; $!.payload", .int(42)),
		SimpleValueCase("try { die 'x' }; ?$!", .bool(true)),
		SimpleValueCase("try { 5 }; ?$!", .bool(false)),
		SimpleValueCase("try { 5 }; !$!", .bool(true)),
		SimpleValueCase("try { die 'x' }; try { 5 }; ?$!", .bool(false)),
		SimpleValueCase("try { die 'x' }; try { die 'y' }; $!.message", .string("y")),
		SimpleValueCase("try { die 'first' }; try { die }; $!.message", .string("first")),
		SimpleValueCase("try { try { die 'inner' }; die 'outer' }; $!.message", .string("outer")),
		SimpleValueCase("try { try { die 'inner' }; 5 }; ?$!", .bool(false)),
		SimpleValueCase("sub f { die 'in f' }; try { f() }; $!.message", .string("in f")),
		SimpleValueCase("sub f { die 'in f' }; try f(); $!.message", .string("in f")),
		SimpleValueCase("try { die 'x' }; $! eq 'x'", .bool(true)),
		SimpleValueCase("try { die \"foo\\n\" }; $! eq \"foo\\n\"", .bool(true)),
		SimpleValueCase("try { 7 mod 0 }; $!.message", .string("Attempt to divide 7 by zero using div")),
		SimpleValueCase("try { my $r = 7 % 0; $r.Str }; $!.message", .string("Attempt to divide 7 by zero using %")),
		// The text of a message comes from the text form of the thing that was
		// thrown, which the built-in library provides
		SimpleValueCase("try { die (1, 2) }; $!.message", .string("1 2")),
		SimpleValueCase("try { die 1.5 }; $!.message", .string("1.5")),
		SimpleValueCase("try { 1 += 1 }; $!.message", .string("Cannot modify an immutable Int (1)")),
		SimpleValueCase("try { die 'x' }; try { 5 }; $!.WHAT === Nil", .bool(true)),
		SimpleValueCase("try { 5 }; $!.WHAT === Nil", .bool(true)),
		// $! belongs to a routine
		SimpleValueCase("sub g { try { die 'x' } }; g(); $!", .none),
		SimpleValueCase("sub g { try { die 'x' }; $!.message }; g()", .string("x")),
		SimpleValueCase("sub g { try { die 'x' }; $!.message }; try { die 'y' }; g() ~ $!.message", .string("xy")),
		SimpleValueCase("try { die 'outer' }; sub g { $! }; defined g()", .bool(false)),
		SimpleValueCase("try { die 'outer' }; sub g { 1 }; g(); $!.message", .string("outer")),
		SimpleValueCase("try { die 'first' }; sub g { try { die }; $!.message }; g()", .string("Died")),
		SimpleValueCase("{ try { die 'x' } }; $!.message", .string("x")),
		SimpleValueCase("sub g { { try { die 'x' } }; $!.message }; g()", .string("x")),
		SimpleValueCase("my $c = { try { die 'x' } }; $c(); $!.message", .string("x")),
	]

	@Test("try gives the value of its block, or Nil when the block died, and sets $!", arguments: TryProgramTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate(testCase.source)
		let actual: SimpleValueCase.Expected
		if let int = value.int {
			actual = .int(int)
		} else if let double = value.double {
			actual = .double(double)
		} else if let string = value.string {
			actual = .string(string)
		} else if let bool = value.bool {
			actual = .bool(bool)
		} else {
			actual = .none
		}
		#expect(actual == testCase.expected, "\(testCase.testDescription)")
	}

	@Test("a program that catches its errors writes nothing to the error output")
	func quiet() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("try { die 'x' }; try { 7 mod 0 }; sub f { die 'y' }; try f()")
		#expect(host.errors.text.isEmpty, "\(host.errors.text.debugDescription)")
	}

	/// Whether the garbage collector is told to run before every allocation;
	/// the cost of a test that allocates grows with every allocation then, so
	/// such a test does less.
	private static var underGCStress: Bool {
		guard let setting = ProcessInfo.processInfo.environment["RAKUKIT_GC_STRESS"] else {
			return false
		}
		return !setting.isEmpty && setting != "0"
	}

	@Test("many failures caught one after another leave the frames and handlers as they were: a hundred thousand, three hundred under stress")
	func manyCaughtFailures() throws {
		let repetitions = TryProgramTests.underGCStress ? 300 : 100_000
		let host = try CollectedInterpreter()
		let value = try host.evaluate("""
			our $count = 0;
			sub run($n) {
				try { die 'x' };
				$count = $count + 1;
				return $n == 0 ?? $count !! run($n - 1);
			}
			run(\(repetitions - 1))
			""")
		#expect(value.int == repetitions)
		// The machine is as good as new.
		#expect(try host.evaluate("try { die 'again' }; $!.message").string == "again")
	}

	@Test("a failure thrown from the bottom of a deep recursion is caught at the top")
	func deepRecursionCaught() throws {
		let depth = TryProgramTests.underGCStress ? 500 : 20_000
		let host = try CollectedInterpreter()
		let value = try host.evaluate("""
			sub dive($n) { $n == 0 ?? die 'bottom' !! dive($n - 1) }
			try dive(\(depth));
			$!.message
			""")
		#expect(value.string == "bottom")
		#expect(try host.evaluate("1 + 1").int == 2)
	}
}

@Suite("Exceptions: END")
struct EndProgramTests {
	@Test("END blocks run when the program ends, the last declared first", arguments: [
		("END { say 'first' }; END { say 'second' }; say 'main'", "main\nsecond\nfirst\n"),
		("say 'a'; END { say 'end' }; say 'b'", "a\nb\nend\n"),
		("END { say 'a' }; END { say 'b' }; END { say 'c' }", "c\nb\na\n"),
		("our $o = 1; my $m = 2; END { say \"o=$o m=$m\" }; $o = 10; $m = 20", "o=10 m=20\n"),
		("our $flag = 0; END { say $flag }; END { $flag = 1; say 'set' }", "set\n1\n"),
		("sub f { END { say 'in sub end' } }; say 'main'", "main\nin sub end\n"),
		("if 1 { END { say 'in branch' } }; say 'main'", "main\nin branch\n"),
		("if 0 { END { say 'not reached end' } }; say 'main'", "main\nnot reached end\n"),
		("sub f { say 'f' }; END { f() }; say 'main'", "main\nf\n"),
	] as [(String, String)])
	func order(_ source: String, _ expected: String) throws {
		let host = try CollectedInterpreter()
		try host.evaluate(source)
		#expect(host.output.text == expected, "\(source.debugDescription)")
	}

	@Test("END blocks run after a program that died, and the host still gets the error", arguments: [
		("say 'main'; END { say 'e1' }; die 'boom'; END { say 'e2' }", "main\ne2\ne1\n"),
		("END { say 'e1' }; die 'boom'", "e1\n"),
		("say 'start'; sub f { die 'in f' }; END { say 'cleanup' }; f()", "start\ncleanup\n"),
	] as [(String, String)])
	func afterDie(_ source: String, _ expected: String) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, source)
		#expect(host.output.text == expected, "\(source.debugDescription)")
		#expect(error.typeName == "X::AdHoc", "\(error)")
	}

	@Test("an error in an END block is reported on the error output and is not an error of the program")
	func failureInEnd() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("END { die 'in end' }; say 'main'")
		#expect(host.output.text == "main\n")
		#expect(host.errors.text == "Some exceptions were thrown in END blocks:\n  X::AdHoc: in end\n", "\(host.errors.text.debugDescription)")
	}

	@Test("the other END blocks still run after one failed")
	func othersStillRun() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("END { die 'in end' }; END { say 'other' }; say 'main'")
		#expect(host.output.text == "main\nother\n")
		#expect(host.errors.text.contains("in end"))
	}

	@Test("an END block belongs to the call of evaluate that declared it")
	func endBelongsToItsCall() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("END { say 'once' }; say 'one'")
		try host.evaluate("say 'two'")
		#expect(host.output.text == "one\nonce\ntwo\n")
	}

	@Test("the value of the program is the value of the last statement, not of an END block")
	func valueIsNotEnds() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("END { say 'end' }; 40 + 2")
		#expect(value.int == 42)
	}
}
