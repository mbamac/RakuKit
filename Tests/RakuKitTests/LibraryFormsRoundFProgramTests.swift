// The forms of type objects (`gist`, `raku`, `Str`) and the `Capture` of
// several library types: `Failure`, `Seq`, an object hash, `IO::Path` and
// `Proc`, and the `Hash` of a `Capture`.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of `roundF.txt` in `t/agents/test-writer/e22/`,
// run one process per line with a time limit in both front-ends (`run.pl`).
// The programs that start a process or read the working directory run in an
// interpreter that may reach the system.

import RakuKit
import Testing

@Suite("Programs: type object forms and Capture of library types")
struct LibraryFormsRoundFProgramTests {
	static let typeObjectCases: [PrintedCase] = [
		PrintedCase("say Attribute.gist", "(Attribute)\n"),
		// `Str` of a type object warns on the error output and gives an empty string.
		PrintedCase("say Attribute.Str.raku", "\"\"\n"),
		PrintedCase("say Backtrace::Frame.gist", "(Frame)\n"),
		PrintedCase("say X::AdHoc.gist", "(AdHoc)\n"),
		PrintedCase("say Raku.gist", "(Raku)\n"),
		PrintedCase("say Raku.raku", "Raku\n"),
		PrintedCase("say Variable.raku", "Variable\n"),
		PrintedCase("say Variable.gist", "(Variable)\n"),
	]

	@Test("a type object gives its name in the form the language gives", arguments: LibraryFormsRoundFProgramTests.typeObjectCases)
	func typeObjects(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let captureCases: [PrintedCase] = [
		// A failure that nobody handled throws its own exception; a type object cannot be made a Capture.
		PrintedCase(#"sub f { fail "boom" }; try f().Capture; say $!.message"#, "boom\n"),
		PrintedCase("try Failure.Capture; say $!.^name", "X::Cannot::Capture\n"),
		PrintedCase("say (42, :42a).Seq.Capture.raku", "\\(42, :a(42))\n"),
		PrintedCase("say :{42 => 70}.Capture.raku", "\\(\"42\" => 70)\n"),
		PrintedCase("say \\(1, :a(2)).Hash.raku", "{:a(2)}\n"),
		PrintedCase(
			"try IO::Path.Capture; say $!.message",
			"Cannot look up attributes in a IO::Path type object. Did you forget a '.new'?\n"),
	]

	@Test("Capture of a library type holds what the language puts in it", arguments: LibraryFormsRoundFProgramTests.captureCases)
	func captures(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("the Capture of an IO::Path names its path and its working directory")
	func pathCapture() throws {
		let host = try CollectedInterpreter(configuration: fullAccessConfiguration())
		let result = host.run(#"my $c = "foo".IO.Capture; say $c<path>; say $c<CWD> eq $*CWD.Str"#)
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "foo\nTrue\n")
	}

	@Test("the Capture of a Proc names its exit code and its signal")
	func processCapture() throws {
		let host = try CollectedInterpreter(configuration: fullAccessConfiguration())
		let result = host.run(#"my $p = run "true"; my $c = $p.Capture; say $c<exitcode>; say $c<signal>"#)
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "0\n0\n")
	}
}
