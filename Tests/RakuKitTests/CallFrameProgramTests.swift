// `callframe` and `CallFrame`: the frame of a level, its code, its line, its
// variables, its texts, and a level outside the stack.
//
// Expected values come from running the language; where a variable that is not
// `is dynamic` cannot be written, a native variable can be read and a negative
// level is outside the stack, the program follows its own rule.

import RakuKit
import Testing

@Suite("Programs: callframe")
struct CallFrameProgramTests {
	static let codeCases: [PrintedCase] = [
		PrintedCase(#"sub f { callframe().code.name }; say f"#, "f\n"),
		PrintedCase(#"sub f { say callframe(0).code ~~ Sub, " ", callframe(1).code ~~ Sub, " ", callframe(0).code.name, " ", callframe(1).code.name }; sub g { f }; g"#, "True True f g\n"),
		PrintedCase(#"class C { method m { callframe.code.^name ~ " " ~ callframe.code.name } }; say C.m"#, "Method m\n"),
		PrintedCase(#"my &b = -> { callframe.code.^name }; say b()"#, "Block\n"),
		PrintedCase(#"say callframe.code.^name"#, "Block\n"),
		PrintedCase(#"say callframe().^name, " ", callframe.defined, " ", ?callframe"#, "CallFrame True True\n"),
		PrintedCase(#"say CallFrame.new(0).^name"#, "CallFrame\n"),
		PrintedCase(#"sub depth { my $n = 0; for ^50 { last unless callframe($_); $n++ }; $n }; sub g { depth }; say g() > depth()"#, "True\n"),
	]

	@Test("a frame and its code", arguments: CallFrameProgramTests.codeCases)
	func code(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let lineCases: [PrintedCase] = [
		PrintedCase(
			#"""
			sub f {
				say callframe.line;
				say callframe(1).line;
			}
			f();
			"""#, "2\n5\n"),
		PrintedCase(
			#"""
			sub f {
				say callframe.annotations.keys.sort.join(" ");
				say callframe.annotations<line>;
				say callframe.annotations.^name, " ", callframe.line.^name;
			}
			f();
			"""#, "file line\n3\nMap Str\n"),
		PrintedCase(
			#"""
			say callframe.gist.ends-with(" at line 1");
			say callframe.raku.starts-with("CallFrame.new(");
			sub f { callframe.raku.substr(0, 14) }
			say f()
			"""#, "True\nTrue\nCallFrame.new(\n"),
		PrintedCase(#"say callframe.file.defined, " ", callframe.file ~~ Str"#, "True True\n"),
		PrintedCase(#"for ^200 { callframe.gist }; say "ok""#, "ok\n"),
		PrintedCase(#"sub foo { callframe(1).file.defined }; my $n = 0; for ^300 { $n++ if foo() }; say $n"#, "300\n"),
	]

	@Test("the line, the annotations and the texts of a frame", arguments: CallFrameProgramTests.lineCases)
	func line(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// The closure `&keep` only makes sure that the variables stay in their
	// frame.
	static let variableCases: [PrintedCase] = [
		PrintedCase(#"sub f($param) { my $local = 1; my &keep = { $local, $param }; say callframe.my<$local>, " ", callframe.my<$param> }; f(3)"#, "1 3\n"),
		PrintedCase(#"sub f($param) { my $local = 1; say callframe.my<$local>:exists, " ", callframe.my<$zz>:exists }; f(3)"#, "True False\n"),
		PrintedCase(#"my $x is dynamic = 42; my $y = 353; my &keep = { $y }; sub f { say callframe(1).my<$x>, " ", callframe(1).my<$y> }; f"#, "42 353\n"),
		PrintedCase(#"my @arr = 1, 2; my &keep = { @arr }; sub f { say callframe(1).my<@arr> }; f"#, "[1 2]\n"),
		PrintedCase(#"my $x = 1; sub f { say callframe(1).my.EXISTS-KEY('$x') }; f"#, "True\n"),
		PrintedCase(#"my int $nat = 5; sub f { say callframe(1).my<$nat> }; f"#, "5\n"),
		PrintedCase(#"my $x is dynamic = 42; sub f { callframe(1).my.<$x> = 23 }; f; say $x"#, "23\n"),
		// A variable that is not dynamic cannot be written through the frame.
		PrintedCase(#"my $y = 353; my &keep = { $y }; sub f { try { callframe(1).my.<$y> = 768 }; say $!.defined }; f; say $y"#, "True\n353\n"),
	]

	@Test("the variables of a frame", arguments: CallFrameProgramTests.variableCases)
	func variables(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let stashCases: [PrintedCase] = [
		PrintedCase(#"sub f { callframe.my.^name }; say f"#, "Stash\n"),
		PrintedCase(#"sub f { callframe.my<$nosuch>.raku }; say f"#, "Any\n"),
		// A Stash kept after the call shows the variables as they are now.
		PrintedCase(#"sub f { my $local = 1; my &keep = { $local }; my $m = callframe.my; $local = 2; $m<$local> }; say f"#, "2\n"),
	]

	@Test("the variables of a frame are a Stash", arguments: CallFrameProgramTests.stashCases)
	func stash(_ testCase: PrintedCase) {
		withKnownIssue("the variables are a Map until the stage of names (38)") {
			try expectListProgram(testCase)
		}
	}

	static let outsideCases: [PrintedCase] = [
		PrintedCase(#"my $f = callframe(100); say $f.^name, " ", $f.defined, " ", ?$f"#, "Failure False False\n"),
		PrintedCase(#"my $f = callframe(-1); say $f.^name, " ", $f.defined"#, "Failure False\n"),
		PrintedCase(#"my $n = 0; for ^200 { if callframe($_) -> $c { $n++ } else { last } }; say $n > 0, " ", $n < 200"#, "True True\n"),
		PrintedCase(#"sub f { callframe(100) // "none" }; say f"#, "none\n"),
	]

	@Test("a level outside the stack is a Failure", arguments: CallFrameProgramTests.outsideCases)
	func outside(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"callframe(100).line"#, "X::AdHoc", "No callframe at level 100"),
		RaisedCase(#"my $s = "1"; callframe($s)"#, "X::TypeCheck::Binding::Parameter", nil),
	]

	@Test("wrong uses of callframe", arguments: CallFrameProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
