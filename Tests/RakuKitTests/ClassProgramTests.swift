// Programs about classes, run through the public API and compared with the
// output (or the class and message of the error) expected for them: several
// parents and the order of the linearization, `BUILD` and `TWEAK`, public
// attributes and their accessors, the names and metaobjects of types, what
// `say` shows, missing methods, definedness, smartmatching with types,
// variables of a class, numifying a type object, `multi` methods, `bless` and
// `clone`.
//
// Expected values come from running the language, not from the code under
// test; `scripts/vectors/program-vectors.pl` writes
// `Tests/Vectors/programs/classes.txt` from
// `scripts/vectors/programs/classes.programs`. Where the first line of an
// error message in the language carries a hint the interpreter does not give
// (a suggestion of a similar name), the line of the list gives the start of
// the message by hand.
//
// An interpreter of its own runs every program: classes and END blocks of one
// program must not reach the next. What a program writes to the standard error
// and the exit code are checked on the command-line tool, with
// `scripts/vectors/programs/classes-uncaught.cli` (see `ToolDeathTests`).

import RakuKit
import Testing

@Suite("Classes: programs")
struct ClassProgramTests {
	@Test("every program prints the expected output, or fails with its class and message")
	func programs() throws {
		let vectors = loadClassifiedVectors("classes")
		#expect(vectors.count >= 60, "classes has only \(vectors.count) programs")
		var failures: [String] = []
		var failed = 0
		for vector in vectors {
			let host = try CollectedInterpreter()
			let result = host.run(vector.program)
			if let reason = problem(of: result, against: vector) {
				failed += 1
				if failures.count < 120 {
					failures.append("line \(vector.line): \(vector.program.debugDescription): \(reason)")
				}
			}
		}
		if failed > 0 {
			Issue.record("\(failed) of \(vectors.count) programs of classes went wrong:\n\(failures.joined(separator: "\n"))")
		}
	}

	@Test("a method of a class sees the class's own variable, and two objects share it")
	func sharedVariable() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("class Counter { my $n = 0; method bump { ++$n } }")
		try host.evaluate("my $a = Counter.new; my $b = Counter.new; $a.bump; $b.bump; say $a.bump")
		#expect(host.output.text == "3\n")
	}

	@Test("a class declared in one evaluation is usable in the next")
	func classAcrossEvaluations() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("class Point { has $.x; has $.y; method sum { $!x + $!y } }")
		try host.evaluate("say Point.new(x => 1, y => 2).sum")
		#expect(host.output.text == "3\n")
	}

	@Test("a missing method is an error of the class X::Method::NotFound with the type of the invocant")
	func missingMethodError() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "class A { }; A.new.zzzqqq")
		#expect(error.typeName == "X::Method::NotFound")
		#expect(error.message == "No such method 'zzzqqq' for invocant of type 'A'")
	}

	@Test("an attribute of a type object cannot be read")
	func attributeOfATypeObject() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "class A { has $!x; method x { $!x } }; A.x")
		#expect(error.typeName == "X::AdHoc")
		#expect(error.message == "Cannot look up attributes in a A type object. Did you forget a '.new'?")
	}

	@Test("a public attribute without is rw cannot be assigned to through its accessor")
	func readOnlyAccessor() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "class A { has $.x }; my $a = A.new(x => 1); $a.x = 2")
		#expect(error.typeName == "X::Assignment::RO")
	}

	@Test("hierarchies that have no linearization are refused when the program is compiled")
	func inconsistentHierarchy() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "class A { }; class B is A { }; class C is A is B { }")
		#expect(error.message.hasPrefix("Could not build C3 linearization: ambiguous hierarchy"))
	}

	@Test("nothing of a class that failed to compile is run")
	func nothingRunsAfterACompileError() throws {
		let host = try CollectedInterpreter()
		_ = try raisedError(host.interpreter, "say 'never'; class A { }; class B is A { }; class C is A is B { }")
		#expect(host.output.text.isEmpty)
	}
}
