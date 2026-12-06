// Tests of the interpreter as a host application uses it: evaluating source,
// reading values, errors, the state that survives between calls, independent
// interpreters and the life of value handles.

import Foundation
import RakuKit
import Testing

/// A program and the single simple value it must give; every accessor but
/// the matching one must report `nil`.
struct SimpleValueCase: Sendable, CustomTestStringConvertible {
	enum Expected: Sendable, Equatable {
		case int(Int)
		case double(Double)
		case string(String)
		case bool(Bool)
		/// Nothing a host can read: `Nil`, a type object, an undefined value.
		case none
	}

	let source: String
	let expected: Expected

	init(_ source: String, _ expected: Expected) {
		self.source = source
		self.expected = expected
	}

	var testDescription: String {
		source.debugDescription
	}
}

@Suite("Interpreter: values")
struct InterpreterValueTests {
	static let cases: [SimpleValueCase] = [
		SimpleValueCase("1 + 2", .int(3)),
		SimpleValueCase("-5", .int(-5)),
		SimpleValueCase("9223372036854775807", .int(Int.max)),
		SimpleValueCase("1; 2; 3", .int(3)),
		SimpleValueCase("my $x = 41; $x + 1", .int(42)),
		SimpleValueCase("1e1", .double(10)),
		SimpleValueCase("2.5e0", .double(2.5)),
		SimpleValueCase("'abc'", .string("abc")),
		SimpleValueCase("'a' ~ 'b'", .string("ab")),
		SimpleValueCase("'zażółć gęślą jaźń'", .string("zażółć gęślą jaźń")),
		SimpleValueCase("my $b = 9; \"ok $b\"", .string("ok 9")),
		SimpleValueCase("''", .string("")),
		SimpleValueCase("'1.0' == '1'", .bool(true)),
		SimpleValueCase("'0.1' + '0.2' == '0.3'", .bool(true)),
		SimpleValueCase("1 < 2", .bool(true)),
		SimpleValueCase("1 > 2", .bool(false)),
		SimpleValueCase("True", .bool(true)),
		SimpleValueCase("False", .bool(false)),
		SimpleValueCase("!0", .bool(true)),
		SimpleValueCase("say ''", .bool(true)),
		// Readings are strict: a big Int and a Rat are neither an Int that
		// fits in 64 bits nor a Num.
		SimpleValueCase("9223372036854775808", .none),
		SimpleValueCase("2 ** 64", .none),
		SimpleValueCase("7 / 2", .none),
		SimpleValueCase("1.5", .none),
		SimpleValueCase("Nil", .none),
		SimpleValueCase("Int", .none),
		SimpleValueCase("Num", .none),
		SimpleValueCase("Str", .none),
		SimpleValueCase("Bool", .none),
		SimpleValueCase("Any", .none),
		SimpleValueCase("my $unset; $unset", .none),
		SimpleValueCase("1 ^^ 1", .none),
	]

	@Test("the matching accessor gives the value and every other one gives nil", arguments: InterpreterValueTests.cases)
	func strictAccessors(_ testCase: SimpleValueCase) throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate(testCase.source)
		let actual: SimpleValueCase.Expected
		let readings = [value.int != nil, value.double != nil, value.string != nil, value.bool != nil]
		#expect(readings.filter { $0 }.count <= 1, "\(testCase.testDescription): more than one accessor answered")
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

	@Test("an empty source gives a handle whose accessors all report nil")
	func emptySource() throws {
		let host = try CollectedInterpreter()
		for source in ["", "   ", "\n\n", "# only a comment"] {
			let value = try host.evaluate(source)
			#expect(value.int == nil, "\(source.debugDescription)")
			#expect(value.double == nil, "\(source.debugDescription)")
			#expect(value.string == nil, "\(source.debugDescription)")
			#expect(value.bool == nil, "\(source.debugDescription)")
		}
		#expect(host.output.text.isEmpty)
	}

	@Test("True is a Bool and nothing else: it is not read as an integer")
	func boolIsNotAnInteger() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("True")
		#expect(value.bool == true)
		#expect(value.int == nil)
		#expect(value.double == nil)
		#expect(value.string == nil)
	}

	@Test("an integer is not read as a floating-point number or as text")
	func intIsStrict() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("7")
		#expect(value.int == 7)
		#expect(value.double == nil)
		#expect(value.string == nil)
		#expect(value.bool == nil)
	}

	@Test("a string of digits is text, not a number")
	func stringIsStrict() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("'42'")
		#expect(value.string == "42")
		#expect(value.int == nil)
		#expect(value.double == nil)
	}

	@Test("evaluate can be called for its effect alone")
	func discardableResult() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.evaluate("say 'effect'")
		#expect(host.output.text == "effect\n")
	}
}

@Suite("Interpreter: built-in operators")
struct BuiltinOperatorValueTests {
	static let cases: [SimpleValueCase] = [
		SimpleValueCase("5 +< 1 + 1", .int(11)),
		SimpleValueCase("7 +& +^1", .int(6)),
		SimpleValueCase("2 ** 3", .int(8)),
		SimpleValueCase("-2 ** 2", .int(-4)),
		SimpleValueCase("2**3**2", .int(512)),
		SimpleValueCase("abs -14", .int(14)),
		SimpleValueCase("abs -14 + 1", .int(13)),
		SimpleValueCase("4 +| 1", .int(5)),
		SimpleValueCase("15 +^ 8", .int(7)),
		SimpleValueCase("20 +> 1", .int(10)),
		SimpleValueCase("-20 +> 1", .int(-10)),
		SimpleValueCase("25 % 13", .int(12)),
		SimpleValueCase("-7 % 3", .int(2)),
		SimpleValueCase("+\"0x0a\"", .int(10)),
		SimpleValueCase("+'0d13'", .int(13)),
		SimpleValueCase("'0b1010' + 1", .int(11)),
		SimpleValueCase("'0o6' * '0b10'", .int(12)),
		SimpleValueCase("my $x = '0'; $x == $x", .bool(true)),
		SimpleValueCase("'a' lt 'b' lt 'c'", .bool(true)),
		SimpleValueCase("'a' lt 'b' lt 'b'", .bool(false)),
		SimpleValueCase("'a' lt 'B'", .bool(false)),
		SimpleValueCase("'10' lt '9'", .bool(true)),
		SimpleValueCase("10 lt 9", .bool(true)),
		SimpleValueCase("'10' < '9'", .bool(false)),
		SimpleValueCase("'a' eq 'a'", .bool(true)),
		SimpleValueCase("'a' ne 'a'", .bool(false)),
		SimpleValueCase("~1 + 2", .int(3)),
		SimpleValueCase("1 ~ 2 + 3", .string("15")),
	]

	@Test("an operator of the built-in library has the value the language gives it", arguments: BuiltinOperatorValueTests.cases)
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
}

// MARK: State between calls

@Suite("Interpreter: state between calls")
struct InterpreterStateTests {
	@Test("an our variable keeps its value from one call to the next")
	func packageVariableSurvives() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("our $x = 5")
		let value = try host.evaluate("our $x; $x + 1")
		#expect(value.int == 6)
	}

	@Test("an our variable changed by a call is changed for later calls")
	func packageVariableAccumulates() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("our $c = 0")
		for _ in 0..<3 {
			try host.evaluate("our $c; $c++")
		}
		let value = try host.evaluate("our $c; $c")
		#expect(value.int == 3)
	}

	@Test("a my variable does not survive the call that declared it")
	func lexicalVariableDoesNot() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("my $y = 1")
		let error = try raisedError(host.interpreter, "$y")
		#expect(error.typeName == "X::Undeclared")
	}

	@Test("a call that failed leaves the interpreter usable and its package variables intact")
	func usableAfterAnError() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("our $keep = 9")
		_ = try raisedError(host.interpreter, "$nope")
		_ = try raisedError(host.interpreter, "7 % 0; 1")
		let value = try host.evaluate("our $keep; $keep")
		#expect(value.int == 9)
	}

	@Test("two interpreters share nothing: not package variables, not output")
	func interpretersAreIndependent() throws {
		let first = try CollectedInterpreter()
		let second = try CollectedInterpreter(sharingSlotWith: first)
		try first.evaluate("our $x = 5; say 'first'")
		try second.evaluate("our $x; say 'second'")
		let seen = try second.evaluate("our $x; $x")
		#expect(seen.int == nil)
		let kept = try first.evaluate("our $x; $x")
		#expect(kept.int == 5)
		#expect(first.output.text == "first\n")
		#expect(second.output.text == "second\n")
	}

	@Test("an interpreter made later is not affected by what an earlier one did")
	func laterInterpreterIsFresh() throws {
		let first = try CollectedInterpreter()
		try first.evaluate("our $x = 5")
		let second = try CollectedInterpreter(sharingSlotWith: first)
		let value = try second.evaluate("our $x; $x")
		#expect(value.int == nil)
	}
}

// MARK: Errors

struct SyntaxErrorCase: Sendable, CustomTestStringConvertible {
	let source: String
	let typeName: String
	let line: Int

	init(_ source: String, _ typeName: String, line: Int) {
		self.source = source
		self.typeName = typeName
		self.line = line
	}

	var testDescription: String {
		"\(source.debugDescription) -> \(typeName) at line \(line)"
	}
}

@Suite("Interpreter: errors")
struct InterpreterErrorTests {
	static let compileErrors: [SyntaxErrorCase] = [
		SyntaxErrorCase("1;\n2;\n$nope", "X::Undeclared", line: 3),
		SyntaxErrorCase("$nope", "X::Undeclared", line: 1),
		SyntaxErrorCase("my $x = 1;\nif 0 { 2 } else if 1 { 3 }", "X::Syntax::Malformed::Elsif", line: 2),
		SyntaxErrorCase("1;\nunless 0 { 2 } else { 3 }", "X::Syntax::UnlessElse", line: 2),
		SyntaxErrorCase("1;\n1 .. 2 .. 3", "X::Syntax::NonAssociative", line: 2),
		SyntaxErrorCase("1;\n2;\nnonesuch(1)", "X::Undeclared::Symbols", line: 3),
		SyntaxErrorCase("1;\n2;\n3.isa(Nonesuch)", "X::Undeclared::Symbols", line: 3),
	]

	@Test("a program that does not compile throws a RakuError with the class of the error and its line", arguments: InterpreterErrorTests.compileErrors)
	func compileError(_ testCase: SyntaxErrorCase) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, testCase.source)
		#expect(error.typeName == testCase.typeName, "\(testCase.testDescription): \(error)")
		#expect(error.line == testCase.line, "\(testCase.testDescription): \(error)")
		#expect(!error.message.isEmpty)
	}

	@Test("the message of an undeclared variable is the language's")
	func undeclaredVariableMessage() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "$nope")
		#expect(error.message.hasPrefix("Variable '$nope' is not declared."), "\(error.message)")
		#expect(error.description == error.message)
	}

	@Test("the message of an unknown routine names it and the line")
	func undeclaredRoutineMessage() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "1;\nnonesuch(1)")
		#expect(error.typeName == "X::Undeclared::Symbols")
		#expect(error.message == "Undeclared routine:\n    nonesuch used at line 2")
	}

	@Test("a program that dies while running throws a RakuError of the class of the exception")
	func runtimeError() throws {
		let host = try CollectedInterpreter()
		// evaluate hands the value of the last statement to the host, so a statement follows the failing one.
		let error = try raisedError(host.interpreter, "7 % 0; 1")
		#expect(error.typeName == "X::Numeric::DivideByZero")
		#expect(error.message == "Attempt to divide 7 by zero using %", "\(error.message)")
	}

	@Test("a failure while running reports the line of the statement that failed")
	func runtimeErrorLine() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "1;\n2;\n7 % 0;\n1")
		#expect(error.line == 3, "\(error)")
	}

	@Test("a method that does not exist is a failure of the program")
	func missingMethod() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "5.nonesuch")
		#expect(error.typeName == "X::Method::NotFound")
		#expect(error.message.contains("nonesuch"), "\(error.message)")
	}

	@Test("a program that fails keeps the output it produced before failing")
	func outputBeforeFailure() throws {
		let host = try CollectedInterpreter()
		_ = try raisedError(host.interpreter, "say 'before'; 7 % 0; 1")
		#expect(host.output.text == "before\n")
	}

	@Test("a program that does not compile produces no output at all")
	func noOutputWhenNotCompiling() throws {
		let host = try CollectedInterpreter()
		_ = try raisedError(host.interpreter, "say 'before'; $nope")
		#expect(host.output.text.isEmpty)
	}

	@Test("a RakuError compares by its type, message, line and kind")
	func errorEquality() throws {
		let host = try CollectedInterpreter()
		let first = try raisedError(host.interpreter, "$nope")
		let second = try raisedError(host.interpreter, "$nope")
		let other = try raisedError(host.interpreter, "$other")
		#expect(first == second)
		#expect(first.kind == second.kind)
		#expect(first != other)
	}

	@Test("two errors that differ in nothing but their kind are not equal")
	func errorEqualityIncludesKind() throws {
		let host = try CollectedInterpreter()
		// The same undeclared variable: refused while the source compiles,
		// and refused while the program runs, when a text it compiles itself
		// holds it.
		let compiled = try raisedError(host.interpreter, "$nope")
		let evaluated = try raisedError(host.interpreter, "EVAL '$nope'")
		#expect(compiled.kind == .compilation)
		#expect(evaluated.kind == .execution)
		#expect(compiled != evaluated)
		// The error is never equal to itself with the other kind, whatever
		// else the two have in common.
		if compiled.typeName == evaluated.typeName, compiled.message == evaluated.message, compiled.line == evaluated.line {
			#expect(compiled != evaluated, "equal in everything but the kind")
		}
	}
}

// MARK: Handles

@Suite("Interpreter: handles of values")
struct ValueHandleTests {
	@Test("a handle keeps its value through later calls and the garbage they make")
	func handleOutlivesCalls() throws {
		let host = try CollectedInterpreter()
		let number = try host.evaluate("40 + 2")
		let text = try host.evaluate("'kept ' ~ 'text'")
		for round in 0..<200 {
			let scratch = try host.evaluate("'garbage ' ~ 'round ' ~ \(round)")
			#expect(scratch.string == "garbage round \(round)")
		}
		#expect(number.int == 42)
		#expect(text.string == "kept text")
	}

	@Test("many handles can be alive at once and be released together")
	func manyHandles() throws {
		let host = try CollectedInterpreter()
		var handles: [RakuValue] = []
		for index in 0..<500 {
			handles.append(try host.evaluate("'value ' ~ \(index)"))
		}
		for (index, handle) in handles.enumerated() {
			#expect(handle.string == "value \(index)")
		}
		handles.removeAll()
		let after = try host.evaluate("1 + 1")
		#expect(after.int == 2)
	}

	@Test("handles released in an order other than the order they were made")
	func releaseOrder() throws {
		let host = try CollectedInterpreter()
		var handles: [RakuValue?] = []
		for index in 0..<100 {
			handles.append(try host.evaluate("'v' ~ \(index)"))
		}
		var index = 0
		while index < handles.count {
			handles[index] = nil
			index += 2
		}
		var rest = 1
		while rest < handles.count {
			#expect(handles[rest]?.string == "v\(rest)")
			handles[rest] = nil
			rest += 2
		}
		let after = try host.evaluate("'still ' ~ 'works'")
		#expect(after.string == "still works")
	}

	@Test("a handle outlives its interpreter without a crash and without losing its value")
	func handleOutlivesInterpreter() throws {
		var handle: RakuValue?
		do {
			let interpreter = try Interpreter()
			handle = try interpreter.evaluate("7")
		}
		#expect(handle?.int == 7)
		handle = nil
		#expect(handle == nil)
	}

	@Test("a text handle outlives its interpreter")
	func textHandleOutlivesInterpreter() throws {
		var handle: RakuValue?
		do {
			let interpreter = try Interpreter()
			handle = try interpreter.evaluate("'still here'")
		}
		#expect(handle?.string == "still here")
		handle = nil
	}

	@Test("handles can be read from another thread")
	func handleReadFromAnotherThread() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("123")
		let box = ThreadResultBox<Int>()
		let done = DispatchSemaphore(value: 0)
		let thread = Thread {
			box.value = value.int
			done.signal()
		}
		thread.start()
		done.wait()
		#expect(box.value == 123)
	}

	@Test("an interpreter that is released while handles are being made does not crash")
	func interpreterReleasedWithHandles() throws {
		for _ in 0..<5 {
			var handles: [RakuValue] = []
			do {
				let interpreter = try Interpreter()
				for index in 0..<20 {
					handles.append(try interpreter.evaluate("\(index) + 1"))
				}
			}
			#expect(handles.map(\.int) == (1...20).map { Optional($0) })
		}
	}
}
