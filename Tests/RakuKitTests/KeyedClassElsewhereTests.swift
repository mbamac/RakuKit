// A class with its own `ASSIGN-KEY` and `AT-KEY is raw` that is declared
// somewhere else than where it is subscripted: in an earlier evaluation of the
// same interpreter, in the text of an `EVAL`, in a module. Assigning calls
// `ASSIGN-KEY`; incrementing works on the container `AT-KEY` gives.
//
// Expected values come from running the language.

import RakuKit
import Testing

/// The body of the class: every call is noted.
private let keyedBody = #"has @.l; has $!v = 0; method AT-KEY($k) is raw { @!l.push("AT"); $!v }; method ASSIGN-KEY($k, \v) { @!l.push("ASSIGN"); $!v = v }"#

/// Assigns, increments, and prints the calls made and the value kept.
private let keyedUse = #"$o<a> = 1; $o<a>++; say $o.l.raku; say $o<a>"#

private let keyedPrinted = "[\"ASSIGN\", \"AT\"]\n2\n"

@Suite("Programs: a subscripted class declared elsewhere")
struct KeyedClassElsewhereTests {
	@Test("declared in an earlier evaluation")
	func earlierEvaluation() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("class Keyed { " + keyedBody + " }")
		try host.evaluate("my $o = Keyed.new; " + keyedUse)
		#expect(host.output.text == keyedPrinted)
	}

	@Test("declared in the text of an EVAL")
	func evaluatedText() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("my $o = EVAL(q[class Keyed { " + keyedBody + " }; Keyed.new]); " + keyedUse)
		#expect(host.output.text == keyedPrinted)
	}

	@Test("declared in a module")
	func module() throws {
		let directory = try ModuleDirectory()
		try directory.write("Keyed.rakumod", "class Keyed is export { " + keyedBody + " }")
		var configuration = Interpreter.Configuration()
		configuration.modulePaths = [directory.path]
		let host = try CollectedInterpreter(configuration: configuration)
		try host.evaluate("use Keyed; my $o = Keyed.new; " + keyedUse)
		#expect(host.output.text == keyedPrinted)
	}
}
