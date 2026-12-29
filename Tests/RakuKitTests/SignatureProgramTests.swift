// What a host sees of the features of signatures and variables: variables of
// packages that stay between calls of `evaluate`, procedures and dynamic
// variables of one interpreter that do not reach another, `slurp` on a file
// made for the test, and the line of an error found in a call.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/signatures.programs`,
// `variables.programs` and `elements.programs`.

import Foundation
import RakuKit
import Testing

@Suite("Signatures: what the host sees")
struct SignatureHostTests {
	@Test("a variable of a package stays between calls of evaluate, and one of the lexical scope does not")
	func packageVariablesStay() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("our $kept = 5; my $lost = 6")
		let value = try host.evaluate("$GLOBAL::kept")
		#expect(value.int == 5)
		let again = try host.evaluate("our $kept; $kept++; $kept")
		#expect(again.int == 6)
		let error = try raisedError(host.interpreter, "$lost")
		#expect(error.typeName == "X::Undeclared", "\(error)")
	}

	@Test("a variable named with its package is made by the first call that uses it, and the next sees it")
	func qualifiedVariablesStay() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("$Setting::level = 3")
		#expect(try host.evaluate("$Setting::level + 1").int == 4)
		try host.evaluate("@Setting::list[0] = 7")
		#expect(try host.evaluate("@Setting::list[0]").int == 7)
	}

	@Test("a dynamic variable is gone when its scope ends, so a later call of evaluate does not see it")
	func dynamicVariableDoesNotStay() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("my $*level = 1")
		// The error is thrown where the value is used.
		let error = try raisedError(host.interpreter, "$*level + 1")
		#expect(error.typeName == "X::Dynamic::NotFound", "\(error)")
		#expect(error.message == "Dynamic variable $*level not found", "\(error.message)")
	}

	@Test("a dynamic variable of one interpreter is not seen by another")
	func dynamicVariableIsPrivate() throws {
		let first = try CollectedInterpreter()
		let second = try CollectedInterpreter(sharingSlotWith: first)
		#expect(try first.evaluate("my $*x = 4; sub f { $*x }; f()").int == 4)
		let error = try raisedError(second.interpreter, "sub f { $*x }; f() + 1")
		#expect(error.typeName == "X::Dynamic::NotFound", "\(error)")
	}

	@Test("a call with the wrong number of arguments carries the line of the call")
	func lineOfTheCall() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "sub f($x) { $x }\nmy $v = 1;\n$v;\nf($v, $v)")
		#expect(error.typeName == "X::AdHoc")
		#expect(error.line == 4, "\(error)")
	}

	@Test("a call that can never work is found when compiling, and the error carries its line")
	func lineOfTheCompileError() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "say 'first';\nsub f($x) { $x }\nf(1, 2)")
		#expect(error.typeName == "X::TypeCheck::Argument")
		#expect(error.line == 3, "\(error)")
		#expect(host.output.text.isEmpty, "nothing runs when the compilation fails")
	}

	@Test("a return outside of a routine runs what came before it and reports the line of the return")
	func returnOutsideRoutine() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "say 'before';\nreturn 1")
		#expect(error.typeName == "X::ControlFlow::Return")
		#expect(error.line == 2, "\(error)")
		#expect(host.output.text == "before\n")
	}

	@Test("a block that returns from the routine that made it ends that routine for the host")
	func nestedReturn() throws {
		let host = try CollectedInterpreter()
		#expect(try host.evaluate("sub f { my $b = { return 'early' }; $b(); 'late' }; f()").string == "early")
		#expect(try host.evaluate("sub g { for 1, 2, 3 { return $_ * 10 if $_ == 2 }; 0 }; g()").int == 20)
	}

	@Test("a native variable holds an integer in the range of the machine")
	func nativeVariables() throws {
		let host = try CollectedInterpreter()
		#expect(try host.evaluate("my int $x = 5; $x += 2; $x").int == 7)
		#expect(try host.evaluate("my str $s = 'a'; $s ~= 'b'; $s").string == "ab")
		let error = try raisedError(host.interpreter, "my int $x = 'a'")
		#expect(error.message == "This type cannot unbox to a native integer: P6opaque, Str", "\(error.message)")
	}

	@Test("a multi sub chooses by the arguments, and the choice sees what a prototype passes on")
	func prototypeAndCandidates() throws {
		let host = try CollectedInterpreter()
		let program = "proto f($x) {*}; multi f(Int $x) { 'int' }; multi f(Str $x) { 'str' }; "
		#expect(try host.evaluate(program + "my $n = 1; f($n)").string == "int")
		let error = try raisedError(host.interpreter, program + "my $r = 1.5; f($r)")
		#expect(error.typeName == "X::Multi::NoMatch", "\(error)")
		#expect(error.message.hasPrefix("Cannot resolve caller f(Rat:D); none of these signatures matches:"), "\(error.message)")
	}

	@Test("the initializer of a dynamic variable reads the new, empty variable and not the one it hides")
	func dynamicInitializerReadsTheNewVariable() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("my $*x = 1; sub f { my $*x = $*x + 1; $*x }; f() * 10 + $*x")
		#expect(value.int == 11)
	}

	@Test("a procedure declared by one call of evaluate can be called by the next")
	func procedureStays() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("sub keep($x) { $x * 2 }")
		#expect(try host.evaluate("keep(21)").int == 42)
	}

	@Test("a prototype and its candidates declared by one call of evaluate can be called by the next")
	func prototypeStays() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("proto pick($x) {*}; multi pick(Int $x) { 'int' }; multi pick(Str $x) { 'str' }")
		#expect(try host.evaluate("my $n = 1; pick($n)").string == "int")
	}
}

@Suite("Signatures: reading a file")
struct SlurpProgramTests {
	/// A directory of its own, removed when the value goes away.
	private final class Scratch {
		let url: URL

		init() throws {
			url = FileManager.default.temporaryDirectory.appendingPathComponent("rakukit-program-\(UUID().uuidString)")
			try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		}

		deinit {
			try? FileManager.default.removeItem(at: url)
		}
	}

	@Test("a program reads a file and works on its text")
	func slurpAndMeasure() throws {
		let scratch = try Scratch()
		let file = scratch.url.appendingPathComponent("in.txt")
		try Data("one\r\ntwo\r\n".utf8).write(to: file)
		let host = try CollectedInterpreter(configuration: fullAccessConfiguration())
		let text = try host.evaluate("slurp('\(file.path)')")
		#expect(text.string == "one\ntwo\n")
		let length = try host.evaluate("my $t = slurp('\(file.path)'); $t.chars")
		#expect(length.int == 8)
	}

	@Test("a file that is not there is an error of the program with its whole path")
	func missing() throws {
		let scratch = try Scratch()
		let path = scratch.url.appendingPathComponent("nope.txt").path
		let host = try CollectedInterpreter(configuration: fullAccessConfiguration())
		let error = try raisedError(host.interpreter, "slurp('\(path)')")
		#expect(error.typeName == "X::AdHoc")
		#expect(error.message == "Failed to open file \(path): No such file or directory", "\(error.message)")
	}

	@Test("the error of a file that is not there can be caught, and the program goes on")
	func caught() throws {
		let scratch = try Scratch()
		let path = scratch.url.appendingPathComponent("nope.txt").path
		let host = try CollectedInterpreter(configuration: fullAccessConfiguration())
		try host.evaluate("try slurp('\(path)'); say 'after'")
		#expect(host.output.text == "after\n")
	}
}
