// `EVAL` in a runtime that has no built-in library and no role of compile
// errors: the exception of a text that does not compile is then an object of
// the bare class, and the process goes on.

import RakuKitCompiler
import RakuKitCore
import Testing

/// Compiles and runs a unit in a runtime with `EVAL` installed.
private func runWithEval(_ source: String) throws -> ProgramRun {
	try onLargeStack {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(.plain, recorder: recorder)
		Compiler.installEval(into: &runtime)
		let outcome = runUnit(source, &runtime)
		return ProgramRun(outcomes: [outcome], says: recorder.says, probes: recorder.probes)
	}
}

@Suite("EVAL without the library: errors of the text")
struct EvalWithoutPreludeTests {
	@Test("a construct not done yet in the text is the exception of the bare class", arguments: [
		("try EVAL 'my $y ::= 1'; $!.^name", "X::NYI"),
		// Two in a row and a program that goes on afterwards
		("try EVAL 'my $y ::= 1'; try EVAL 'my $z ::= 2'; $!.^name", "X::NYI"),
		("try EVAL 'my $y ::= 1'; my $n = 40; 'alive'", "alive"),
	] as [(String, String)])
	func bareClass(_ source: String, _ expected: String) throws {
		let run = try runWithEval(source)
		#expect(run.value == .text(expected), "\(source.debugDescription): \(run.summary)")
	}
}
