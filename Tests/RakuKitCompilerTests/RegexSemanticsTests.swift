// What compiled regexes do on the core and the compiler alone: the match
// object and `Nil`, `$/` after a success and after a failure, backtracking,
// anchors, the classes, a regex held in a variable, a left side that is not
// a string, and the errors found while compiling a regex. The smartmatch of
// numbers, strings and types needs the built-in library and is tested with
// the whole interpreter (`RegexValueTests`). Every test that does not depend
// on the heap runs in both heap modes.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/regex.programs`, and each row below is
// one of their programs or a variation of one. A match object is
// `.type("Match")`, a match that failed `.nilValue`.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

@Suite("Compiled programs: regexes")
struct RegexSemanticsTests {
	static let values: [ValueCase] = [
		// What a match gives
		ValueCase("'abc' ~~ /b/", .type("Match")),
		ValueCase("'abc' ~~ /x/", .nilValue),
		ValueCase("'abc' ~~ /abc/", .type("Match")),
		ValueCase("'abc' ~~ / a b c /", .type("Match")),
		ValueCase("'a b c' ~~ / a b c /", .nilValue),
		ValueCase("'abc' ~~ /a  b/", .type("Match")),
		ValueCase("'ABC' ~~ /b/", .nilValue),
		ValueCase("'abc' ~~ /b/ ?? 'y' !! 'n'", "y"),
		ValueCase("'abc' ~~ /x/ ?? 'y' !! 'n'", "n"),
		ValueCase("my $m = 'abc' ~~ /b/; $m", .type("Match")),
		ValueCase("my $m = 'abc' ~~ /x/; $m", .type("Any")),
		// $/
		ValueCase("$/", .nilValue),
		ValueCase("'abc' ~~ /b/; $/", .type("Match")),
		ValueCase("'abc' ~~ /x/; $/", .nilValue),
		ValueCase("'abc' ~~ /b/; 'abc' ~~ /x/; $/", .nilValue),
		ValueCase("'abc' ~~ /x/; 'abc' ~~ /b/; $/", .type("Match")),
		ValueCase("'abc' ~~ /b/; $/.WHAT", .type("Match")),
		ValueCase("'abc' ~~ /x/; $/.WHAT", .nilValue),
		ValueCase("'abc' ~~ /b/; my $s = $/; 'q' ~~ /x/; $s", .type("Match")),
		ValueCase("'abc' ~~ /b/; $/.Str", "b"),
		ValueCase("'abc' ~~ /b/; $/.from", 1),
		ValueCase("'abc' ~~ /b/; $/.to", 2),
		ValueCase("'xaaay' ~~ /a+/; $/.from", 1),
		ValueCase("'xaaay' ~~ /a+/; $/.to", 4),
		ValueCase("'xaaay' ~~ /a+/; $/.Str", "aaa"),
		// $/ belongs to a routine: a match in a routine does not change the
		// caller's, and the routine does not see the caller's; a bare block
		// shares the one of the routine or unit around it
		ValueCase("sub f { 'abc' ~~ /b/ }; f(); $/", .nilValue),
		ValueCase("'xyz' ~~ /y/; sub f { $/ }; f()", .nilValue),
		ValueCase("'xyz' ~~ /y/; sub f { 'q' ~~ /q/; $/.Str }; f() ~ $/.Str", "qy"),
		ValueCase("sub f { 'abc' ~~ /b/; $/.Str }; f()", "b"),
		ValueCase("sub f { 'abc' ~~ /b/; { 'abc' ~~ /c/ }; $/.Str }; f()", "c"),
		ValueCase("'abc' ~~ /b/; { 'abc' ~~ /c/ }; $/.Str", "c"),
		ValueCase("sub f { 'abc' ~~ /x/; $/ }; 'abc' ~~ /b/; f()", .nilValue),
		ValueCase("sub f { 'abc' ~~ /x/; $/ }; 'abc' ~~ /b/; f(); $/.Str", "b"),
		ValueCase("sub f($s) { $s ~~ /\\d+/; $/.Str }; f('a12b') ~ f('x345y')", "12345"),
		ValueCase("sub f($s) { $s ~~ /\\d+/ ?? $/.Str !! 'none' }; f('a12b') ~ f('abc')", "12none"),
		ValueCase("sub f { 'a' ~~ /a/; sub g { 'b' ~~ /b/; $/.Str }; g() ~ $/.Str }; f()", "ba"),
		ValueCase("my $c = { 'abc' ~~ /c/ }; $c(); $/.Str", "c"),
		// Anchors, classes, quantifiers, backtracking
		ValueCase("'abc' ~~ /^b/", .nilValue),
		ValueCase("'abc' ~~ /b$/", .nilValue),
		ValueCase("'abc' ~~ /^abc$/", .type("Match")),
		ValueCase("\"abc\\n\" ~~ /^abc$/", .nilValue),
		ValueCase("'aaab' ~~ /a+ab/", .type("Match")),
		ValueCase("'aaab' ~~ /a+ab/; $/.Str", "aaab"),
		ValueCase("'aaab' ~~ /^ a+ b $/; $/.Str", "aaab"),
		ValueCase("'ab' ~~ /^a+$/", .nilValue),
		ValueCase("'aaa' ~~ /a+?/; $/.Str", "a"),
		ValueCase("'a12b' ~~ /\\d+/; $/.Str", "12"),
		ValueCase("'a1' ~~ /\\d/; $/.Str", "1"),
		ValueCase("'abc' ~~ /\\D/; $/.Str", "a"),
		ValueCase("'abc' ~~ /\\w+/; $/.Str", "abc"),
		ValueCase("'ab1' ~~ /^<alpha>+$/", .nilValue),
		ValueCase("'a' ~~ /<alpha>+/; $/.Str", "a"),
		ValueCase("'ab1' ~~ /<alpha>+/; $/.Str", "ab"),
		ValueCase("'a-b' ~~ /a\\-b/; $/.Str", "a-b"),
		ValueCase("'a b' ~~ /'a b'/; $/.Str", "a b"),
		// <alpha> and \d beyond ASCII
		ValueCase("'_' ~~ /<alpha>/", .type("Match")),
		ValueCase("'é' ~~ /<alpha>/", .type("Match")),
		ValueCase("'ß' ~~ /<alpha>/", .type("Match")),
		ValueCase("'Ж' ~~ /<alpha>/", .type("Match")),
		ValueCase("'中' ~~ /<alpha>/", .type("Match")),
		ValueCase("'1' ~~ /<alpha>/", .nilValue),
		ValueCase("'٣' ~~ /\\d/", .type("Match")),
		ValueCase("'５' ~~ /\\d/", .type("Match")),
		ValueCase("'Ⅷ' ~~ /\\d/", .nilValue),
		ValueCase("'²' ~~ /\\d/", .nilValue),
		ValueCase("'3' ~~ /\\d/", .type("Match")),
		ValueCase("'٣' ~~ /^\\d+$/", .type("Match")),
		ValueCase("'x５９y' ~~ /\\d+/; $/.Str", "５９"),
		// A left side that is not a string
		ValueCase("5 ~~ /5/", .type("Match")),
		ValueCase("25 ~~ /5/; $/.Str", "5"),
		ValueCase("25 ~~ /5/; $/.from", 1),
		ValueCase("(25 ~~ /5/).WHAT", .type("Match")),
		ValueCase("12345 ~~ /3\\d/; $/.Str", "34"),
		ValueCase("Int ~~ /5/", .nilValue),
		// A regex in a variable
		ValueCase("my $r = / 5 /; '25' ~~ $r; $/.Str", "5"),
		ValueCase("my $r = / 5 /; my $l = 5; $l ~~ $r; $/.Str", "5"),
		ValueCase("my $r = / <alpha> /; $r.WHAT", .type("Regex")),
		ValueCase("my $r = /\\d+/; '12' ~~ $r; $/.Str", "12"),
		ValueCase("my $r = /\\d+/; 'ab' ~~ $r", .nilValue),
		ValueCase("my $x = 5; $x = /5/; '25' ~~ $x; $/.Str", "5"),
		ValueCase("'25' ~~ /5/; $/.Str", "5"),
	]

	@Test("a regex gives the match object or Nil and sets $/", arguments: HeapMode.allCases, RegexSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("a match against a long text backtracks without running out of stack", arguments: HeapMode.allCases)
	func longText(_ mode: HeapMode) throws {
		// A text of 10 000 letters is made in the program itself, by doubling.
		let run = try runProgram("""
			my $s = 'aaaaaaaaaa';
			$s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s;
			$s ~~ /^a+b/;
			$/
			""", mode)
		#expect(run.value == .nilValue, "\(run.summary)")
		let found = try runProgram("""
			my $s = 'aaaaaaaaaa';
			$s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s; $s = $s ~ $s;
			my $t = $s ~ 'b';
			$t ~~ /^a+b$/;
			$/.to
			""", mode)
		#expect(found.value == 10_241, "\(found.summary)")
	}

	@Test("the regex of a literal is made once: matching in a loop of calls gives the same answers", arguments: HeapMode.allCases)
	func manyMatches(_ mode: HeapMode) throws {
		let run = try runProgram("""
			sub check($n) { $n == 0 ?? 0 !! (('abc' ~~ /b/ ?? 1 !! 0) + check($n - 1)) }
			check(200)
			""", mode)
		#expect(run.value == 200, "\(run.summary)")
	}

	static let compileErrors: [CompileErrorCase] = [
		CompileErrorCase("1;\n'abc' ~~ //", "X::Syntax::Regex::NullRegex", line: 2),
		CompileErrorCase("1;\n'a-b' ~~ /a-b/", "X::Syntax::Regex::UnrecognizedMetachar", line: 2),
		CompileErrorCase("1;\n'+' ~~ /+/", "X::Syntax::Regex::SolitaryQuantifier", line: 2),
	]

	@Test("a regex that cannot be compiled is a compile error with its class and line", arguments: RegexSemanticsTests.compileErrors)
	func compileError(_ testCase: CompileErrorCase) throws {
		let run = try runProgram(testCase.source)
		let failure = try #require(run.failure, "\(testCase.testDescription): \(run.summary)")
		#expect(failure.primary.typeName == testCase.typeName, "\(testCase.testDescription): \(failure.primary.typeName)")
		#expect(failure.primary.line == testCase.line, "\(testCase.testDescription)")
	}

	@Test("the message of a regex that cannot be compiled")
	func compileErrorMessages() throws {
		let metachar = try runProgram("'a-b' ~~ /a-b/")
		#expect(metachar.failure?.primary.message.hasPrefix("Unrecognized regex metacharacter - (must be quoted to match literally)") == true, "\(metachar.summary)")
		let quantifier = try runProgram("'+' ~~ /+/")
		#expect(quantifier.failure?.primary.message.hasPrefix("Quantifier quantifies nothing") == true, "\(quantifier.summary)")
		let empty = try runProgram("'abc' ~~ //")
		#expect(empty.failure?.primary.message.hasPrefix("Null regex not allowed.") == true, "\(empty.summary)")
	}

	@Test("a regex that cannot be compiled stops everything: nothing runs, not even what came before")
	func nothingRunsAfterARegexError() throws {
		let run = try runProgram("say 'first'; 'abc' ~~ //")
		#expect(run.failure != nil)
		#expect(run.says.isEmpty)
	}
}
