// `MAIN` and the usage message, through the built tool: when `MAIN` is called
// and what runs around it, the exit code, how the command line becomes its
// arguments, every setting of `%*SUB-MAIN-OPTS`, the text of the usage
// message character by character, and the hooks a program can replace.
//
// Each run of the tool is a process, so command lines are grouped: a program
// that replaces `ARGS-TO-CAPTURE` reads many of them with the default reader,
// and a `MAIN` with many candidates shows many usage lines with one `--help`.
//
// Expected values come from running the language, not from the code under
// test.

import Foundation
import RakuKit
import Testing

/// One run of the tool: a program given with `-e` (or as a file), the command
/// line after it, and what must come out of it.
struct MainRunCase: Sendable, CustomTestStringConvertible {
	let name: String
	let program: String
	let arguments: [String]
	let output: String
	/// The whole standard error; `nil` when only `errorParts` are compared.
	let errors: String?
	let errorParts: [String]
	let status: Int32
	/// Files written in the working directory before the run.
	let files: [String: String]
	/// Options of the tool, before `-e`.
	let options: [String]
	/// The name of a file of `files` that is run instead of `-e`.
	let file: String?

	init(
		_ name: String, _ program: String, _ arguments: [String] = [], output: String = "", errors: String? = "",
		errorParts: [String] = [], status: Int32 = 0, files: [String: String] = [:], options: [String] = [], file: String? = nil
	) {
		self.name = name
		self.program = program
		self.arguments = arguments
		self.output = output
		self.errors = errorParts.isEmpty ? errors : nil
		self.errorParts = errorParts
		self.status = status
		self.files = files
		self.options = options
		self.file = file
	}

	var testDescription: String {
		name
	}
}

/// Runs the tool for a case and returns the result, or `nil` when the tool is
/// not built.
private func result(of testCase: MainRunCase) throws -> ToolResult? {
	guard let tool = locateTool() else {
		return nil
	}
	let sandbox = try ToolSandbox()
	for (name, text) in testCase.files {
		try sandbox.write(name, text)
	}
	var command = testCase.options
	if let file = testCase.file {
		command.append(file)
	} else {
		command += ["-e", testCase.program]
	}
	command += testCase.arguments
	return try runTool(tool, command, in: sandbox)
}

private func expectRun(_ testCase: MainRunCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	guard let ran = try result(of: testCase) else {
		return
	}
	#expect(ran.standardOutput == testCase.output, "\(testCase.name): standard output", sourceLocation: sourceLocation)
	if let errors = testCase.errors {
		#expect(ran.standardError == errors, "\(testCase.name): standard error", sourceLocation: sourceLocation)
	}
	for part in testCase.errorParts {
		#expect(
			ran.standardError.contains(part), "\(testCase.name): \(ran.standardError.debugDescription)",
			sourceLocation: sourceLocation)
	}
	#expect(ran.status == testCase.status, "\(testCase.name): exit status", sourceLocation: sourceLocation)
}

// MARK: - When MAIN is called

@Suite("The command-line tool: when MAIN is called")
struct MainCallProgramTests {
	static let cases: [MainRunCase] = [
		MainRunCase(
			"the command line arrives as it was split", #"sub MAIN($a, $b, $c) { say "$a|$b|$c" }"#, ["a", "b", "c d e"],
			output: "a|b|c d e\n"),
		MainRunCase(
			"mainline, MAIN, its LEAVE, the LEAVE of the unit, END",
			#"say "main 1"; sub MAIN() { say "MAIN"; LEAVE say "leave" }; say "main 2"; END { say "end" }; LEAVE say "unit leave";"#,
			output: "main 1\nmain 2\nMAIN\nleave\nunit leave\nend\n"),
		MainRunCase("exit in the mainline", #"say "a"; exit; sub MAIN() { say "MAIN" }"#, output: "a\n"),
		MainRunCase(
			"the mainline dies", #"die "early"; sub MAIN() { say "MAIN" }"#, errors: nil, errorParts: ["early"], status: 1),
		MainRunCase("exit in MAIN", #"sub MAIN() { exit 3 }; END { say "end" }"#, output: "end\n", status: 3),
		MainRunCase(
			"die in MAIN", #"sub MAIN() { die "oops" }; END { say "end" }"#, output: "end\n", errorParts: ["oops"], status: 1),
		MainRunCase("a Failure returned by MAIN", #"sub MAIN() { fail "bad" }"#, errorParts: ["bad"], status: 1),
		MainRunCase(
			"the value of MAIN is ignored but sunk", #"sub MAIN() { say "in"; map { print "ha" }, ^3 }"#, output: "in\nhahaha"),
		MainRunCase("return in MAIN", #"sub MAIN() { return 5; say "no" }; END { say "end" }"#, output: "end\n"),
		MainRunCase(
			"arguments no candidate takes", #"sub MAIN() { }; END { say "end" }; say "mainline""#, ["x"],
			output: "mainline\nend\n", errors: "Usage:\n  -e '...'\n", status: 2),
		MainRunCase(
			"unit sub MAIN", #"unit sub MAIN($x); say "got $x"; say &?ROUTINE.name"#, ["a"], output: "got a\nMAIN\n"),
		MainRunCase("the semicolon form without unit", #"sub MAIN($x); say "got $x""#, ["a"], output: "got a\n"),
		MainRunCase(
			"MAIN in a block, a class, a module or EVAL is not called",
			#"{ sub MAIN() { say "block" } }; class C { method MAIN() { say "class" } }; module M { our sub MAIN() { say "module" } }; EVAL 'sub MAIN() { say "eval" }'; say "x""#,
			output: "x\n"),
		MainRunCase(
			"an imported MAIN", #"module M { sub MAIN() is export { say "MAIN" } }; import M; say "x""#, output: "x\nMAIN\n"),
		MainRunCase(
			"our MAIN called by hand and again", #"our sub MAIN($x = 0) { say "MAIN $x" }; MAIN(5);"#,
			output: "MAIN 5\nMAIN 0\n"),
		MainRunCase(
			"a RUN-MAIN of the program replaces the default",
			#"sub RUN-MAIN(&main, $mainline, :$in-as-argsfiles) { say &main.name, " ", $mainline.raku, " ", $in-as-argsfiles; 5 }; sub MAIN($a) { say $a }"#,
			["a", "--x"], output: "MAIN Nil True\n"),
		MainRunCase(
			"MAIN from a module that was used", #"use MainMod; say "x""#, output: "module mainline\nx\nMAIN of the module\n",
			files: ["MainMod.rakumod": "unit module MainMod;\nsay \"module mainline\";\nsub MAIN() is export { say \"MAIN of the module\" }\n"],
			options: ["-I."]),
	]

	@Test("MAIN runs after the mainline of a program, and only there", arguments: MainCallProgramTests.cases)
	func called(_ testCase: MainRunCase) throws {
		try expectRun(testCase)
	}

	@Test("evaluate does not call MAIN, run does")
	func evaluateDoesNotCall() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("sub MAIN { say 'main' }; say 'line'")
		#expect(host.output.text == "line\n")
		let ran = host.interpreter.run("sub MAIN { say 'main' }; say 'line'")
		#expect(ran.error == nil)
		#expect(host.output.text == "line\nline\nmain\n")
		let next = host.interpreter.run("say 'other'")
		#expect(next.error == nil)
		#expect(host.output.text == "line\nline\nmain\nother\n")
	}
}

@Suite("Programs: unit-scoped sub definitions")
struct UnitSubProgramTests {
	static let cases: [RaisedCase] = [
		RaisedCase(
			"class C { }; unit sub MAIN($x); say $x", "X::UnitScope::TooLate",
			"Too late for unit-scoped sub definition;\nPlease use the block form."),
		RaisedCase(
			"unit sub MAIN($x); unit sub MAIN($y); say 5", "X::UnitScope::TooLate",
			"Too late for unit-scoped sub definition;\nPlease use the block form."),
		RaisedCase(
			"unit sub foo($x); say $x", "X::UnitScope::Invalid",
			"A unit-scoped sub definition is not allowed except on a MAIN sub;\nPlease use the block form. If you did not mean to declare a unit-scoped sub,\nperhaps you accidentally placed a semicolon after routine's definition?"),
		RaisedCase(
			"unit multi sub MAIN($x); say $x", "X::UnitScope::Invalid",
			"A unit-scoped sub definition is not allowed on a multi sub;\nPlease use the block form."),
		RaisedCase(
			"proto sub MAIN; say 5", "X::UnitScope::Invalid",
			"A unit-scoped sub definition is not allowed on a proto sub;\nPlease use the block form."),
		RaisedCase(
			"{ sub MAIN; }", "X::UnitScope::Invalid",
			"A unit-scoped sub definition is not allowed in a subscope;\nPlease use the block form."),
		RaisedCase(
			"multi foo;", "X::UnitScope::Invalid",
			"A unit-scoped sub definition is not allowed except on a MAIN sub;\nPlease use the block form. If you did not mean to declare a unit-scoped sub,\nperhaps you accidentally placed a semicolon after routine's definition?"),
		RaisedCase(
			"proto foo;", "X::UnitScope::Invalid",
			"A unit-scoped sub definition is not allowed except on a MAIN sub;\nPlease use the block form. If you did not mean to declare a unit-scoped sub,\nperhaps you accidentally placed a semicolon after routine's definition?"),
		RaisedCase(
			"multi sub MAIN;", "X::UnitScope::Invalid",
			"A unit-scoped sub definition is not allowed on a multi sub;\nPlease use the block form."),
		RaisedCase(
			"class A { sub MAIN; }", "X::UnitScope::TooLate",
			"Too late for unit-scoped sub definition;\nPlease use the block form."),
	]

	@Test("only a single MAIN at the start of a unit may take the rest of it", arguments: UnitSubProgramTests.cases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

// MARK: - Reading the command line

/// The program that reads each argument as one command line (words separated
/// by `|`) with the default reader, and prints the capture.
private let argumentReader = """
constant K = 5; enum E <a b>; my $x = 5; class Foo { }; sub foo { }
sub p-str(Str :$n, Bool :$m) { }; sub p-int(Int :$n, *@r) { }; sub p-any(:$n, *@r) { }
sub p-list(:@f) { }; sub p-alias(Str :o($output)) { }; sub p-bool(Bool :$flag) { }
sub ARGS-TO-CAPTURE(&main, @lines) {
	my %probes = str => &p-str, int => &p-int, any => &p-any, list => &p-list, alias => &p-alias, bool => &p-bool, c => &main;
	for @lines -> $line {
		my @words = $line.split('|');
		my $probe = @words.shift;
		say &*ARGS-TO-CAPTURE(%probes{$probe}, @words).raku;
	}
	exit 0
}
sub MAIN(|c) { }
"""

private let argumentLines: [(line: String, capture: String)] = [
	("c|--x|--y=1|--z=a b|--/w|--u=|pos", #"\("pos", :u(IntStr.new(0, "")), :w(Bool::False), :x(Bool::True), :y(IntStr.new(1, "1")), :z("a b"))"#),
	("c|-x|-y=1|-abc|-abc=5|-/w|-u=|pos", #"\("pos", :abc($[Bool::True, IntStr.new(5, "5")]), :u(IntStr.new(0, "")), :w(Bool::False), :x(Bool::True), :y(IntStr.new(1, "1")))"#),
	("c|:x|:y=1|:/w|:foo<bar>|:!z|pos", #"\("pos", "!z" => Bool::True, "foo<bar>" => Bool::True, :w(Bool::False), :x(Bool::True), :y(IntStr.new(1, "1")))"#),
	(
		"c|1|1.5|1e3|-5|0x1f|1/2|abc|0b11|1_000|Inf|:16<ff>",
		#"\(IntStr.new(1, "1"), RatStr.new(1.5, "1.5"), NumStr.new(1000e0, "1e3"), IntStr.new(-5, "-5"), IntStr.new(31, "0x1f"), RatStr.new(0.5, "1/2"), "abc", IntStr.new(3, "0b11"), IntStr.new(1000, "1_000"), NumStr.new(Inf, "Inf"), IntStr.new(255, ":16<ff>"))"#
	),
	(
		"c|--a=1|--b=1.5|--c=x=y|--d=-5|--e=True|--f=0x10|--g==",
		#"\(:a(IntStr.new(1, "1")), :b(RatStr.new(1.5, "1.5")), :c("x=y"), :d(IntStr.new(-5, "-5")), :e(Bool::True), :f(IntStr.new(16, "0x10")), :g("="))"#
	),
	(
		"c|True|False|Bool|Int|Less|Order|pi|Nil|Any|self|e|now",
		#"\(Bool::True, Bool::False, "Bool", "Int", Order::Less, "Order", "pi", "Nil", "Any", "self", "e", "now")"#
	),
	("c|K|E", #"\("K", "E")"#),
	("c|Order::Less|IO::Path", #"\(Order::Less, "IO::Path")"#),
	("c|foo|$x|&say|Foo", #"\("foo", "\$x", "\&say", "Foo")"#),
	("c|-|--x|-", #"\("-", "--x", "-")"#),
	("c|w|--x|-y|--|z", #"\("w", "--x", "-y", "--", "z")"#),
	("c|--x|--|--y|-z|--|5", #"\("--y", "-z", "--", IntStr.new(5, "5"), :x(Bool::True))"#),
	("c|--x=1|--x=2|--x|--/x", #"\(:x($[IntStr.new(1, "1"), IntStr.new(2, "2"), Bool::True, Bool::False]))"#),
	("c|-5|3", #"\(IntStr.new(3, "3"), "5" => Bool::True)"#),
	// An option whose parameter does not take True takes the next argument.
	("str|--n|--m", #"\(:n("--m"))"#),
	("str|--n", #"\(:n(IntStr.new(0, "")))"#),
	("str|--n=|5", #"\(:n(IntStr.new(5, "5")))"#),
	("int|--n|5", #"\(IntStr.new(5, "5"), :n(Bool::True))"#),
	("int|--n", #"\(:n(Bool::True))"#),
	("any|--n|5", #"\(IntStr.new(5, "5"), :n(Bool::True))"#),
	("bool|--flag|x", #"\("x", :flag(Bool::True))"#),
	("list|--f|w", #"\(:f("w"))"#),
	("list|--f=w|--f=2", #"\(:f($["w", IntStr.new(2, "2")]))"#),
	("alias|-o|x", #"\(:o("x"))"#),
]

/// The names of values of an enum of the program, read by the same reader.
private let enumArgumentLines: [(line: String, capture: String)] = [
	("c|b", #"\(E::b)"#),
	("c|E::a", #"\(E::a)"#),
]

private let settingsReader = """
my %*SUB-MAIN-OPTS;
sub ARGS-TO-CAPTURE(&main, @lines) {
	my %types = Str => Str, Int => Int, Numeric => Numeric, Bool => Bool;
	for @lines -> $line {
		my @words = $line.split('|');
		my @setting = @words.shift.split('=');
		%*SUB-MAIN-OPTS = @setting[0] => (@setting.elems > 1 ?? %types{@setting[1]} !! True);
		try { say &*ARGS-TO-CAPTURE(&main, @words).raku };
		say $!.message if $!;
	}
	exit 0
}
sub MAIN(|c) { }
"""

private let settingsLines: [(line: String, capture: String)] = [
	("named-anywhere|a|--x|b|--y=1|--|--z", #"\("a", "b", "--z", :x(Bool::True), :y(IntStr.new(1, "1")))"#),
	("named-anywhere|a|:x|-5", #"\("a", "5" => Bool::True, :x(Bool::True))"#),
	("bundling|-ab|-c|--long", #"\(:a(Bool::True), :b(Bool::True), :c(Bool::True), :long(Bool::True))"#),
	("bundling|-a=1|-/b", #"\(:a(IntStr.new(1, "1")), :b(Bool::False))"#),
	("bundling|-vv", #"\(:v($[Bool::True, Bool::True]))"#),
	("bundling|-ab=1", "Can't combine bundling with explicit arguments"),
	("bundling|-/ab", "Can't combine bundling with explicit negation"),
	("coerce-allomorphs-to=Str|42|--n=1.5|abc", #"\("42", "--n=1.5", "abc")"#),
	("coerce-allomorphs-to=Int|42.7|abc", #"\(42, "abc")"#),
	("coerce-allomorphs-to=Numeric|42.7|abc", #"\(42.7, "abc")"#),
	("coerce-allomorphs-to=Bool|42", "Unsupported allomorph coercion: Bool"),
	("nosuch|a|--x", #"\("a", "--x")"#),
	("named-anywhere|a|--x", #"\("a", :x(Bool::True))"#),
]

/// Runs a reader program with the lines as arguments and compares the line
/// each of them printed.
private func expectLines(_ program: String, _ lines: [(line: String, capture: String)], sourceLocation: SourceLocation = #_sourceLocation) throws {
	guard let ran = try result(of: MainRunCase("reader", program, lines.map(\.line))) else {
		return
	}
	#expect(ran.standardError == "", sourceLocation: sourceLocation)
	#expect(ran.status == 0, sourceLocation: sourceLocation)
	let printed = ran.standardOutput.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
	for (index, expected) in lines.enumerated() {
		let actual = index < printed.count ? printed[index] : "<nothing>"
		#expect(actual == expected.capture, "command line \(expected.line.debugDescription)", sourceLocation: sourceLocation)
	}
}

@Suite("The command-line tool: the arguments of MAIN")
struct MainArgumentProgramTests {
	@Test("the default reader makes a capture of the command line")
	func captures() throws {
		try expectLines(argumentReader, argumentLines)
	}

	@Test("the reader makes values of the names of an enum of the program")
	func enumCaptures() {
		withKnownIssue("a value of an enum of the program arrives as a string") {
			try expectLines(argumentReader, enumArgumentLines)
		}
	}

	@Test("MAIN takes a value of an enum of the program by its key")
	func enumKey() {
		withKnownIssue("the key of an enum value of the program does not bind to the enum") {
			try expectRun(MainRunCase(
				"the key of an enum value", "enum Hand <Rock Paper>; sub MAIN(Hand $h) { say $h.raku }", ["Rock"],
				output: "Hand::Rock\n"))
		}
	}

	@Test("the settings of %*SUB-MAIN-OPTS change the reading")
	func settings() throws {
		try expectLines(settingsReader, settingsLines)
	}

	static let cases: [MainRunCase] = [
		MainRunCase(
			"@*ARGS is not changed by reading it", "sub MAIN(*@a, *%h) { say @*ARGS.raku }", ["--x", "a", "b"],
			output: "[\"--x\", \"a\", \"b\"]\n"),
		MainRunCase(
			"allow-no and numeric-suffix-as-value rewrite the arguments",
			"my %*SUB-MAIN-OPTS = :allow-no, :numeric-suffix-as-value; sub MAIN(|c) { say c.raku }",
			["--no-foo", "--no", "-j2", "--k3"],
			output: #"\(:foo(Bool::False), :j(IntStr.new(2, "2")), :k3(Bool::True), :no(Bool::True))"# + "\n"),
		MainRunCase(
			"a negated option with a value is false", #"sub MAIN(:$n) { say $n, ' ', ?$n }"#, ["--/n=5"],
			output: "5 False\n"),
		MainRunCase(
			"a literal chooses the candidate",
			#"multi MAIN('add', Int $x) { say "add $x" }; multi MAIN('del', Int $x) { say "del $x" }"#, ["add", "5"],
			output: "add 5\n"),
		MainRunCase("a built-in enum value by its name", "sub MAIN($e) { say $e.raku }", ["BigEndian"], output: "Endian::BigEndian\n"),
		MainRunCase("a number is an allomorph", "sub MAIN(Int :$n) { say $n + 1 }", ["--n=5"], output: "6\n"),
		MainRunCase("an array option given once", "sub MAIN(:@f) { say @f.raku }", ["--f=a"], output: "(\"a\",)\n"),
		MainRunCase(
			"a repeated option goes to the list candidate",
			#"multi MAIN(:$foo!) { say "scalar $foo.raku()" }; multi MAIN(:@foo!) { say "list @foo[]" }"#,
			["--foo=bar", "--foo=baz"], output: "list bar baz\n"),
		MainRunCase(
			"a where that says no is a usage error", "sub MAIN(Int $x where * < 10) { say $x }", ["50"],
			errors: "Usage:\n  -e '...' <x>\n", status: 2),
		MainRunCase(
			"a default that dies is an error of the program", #"sub MAIN($a = die("in default")) { }"#,
			errorParts: ["in default"], status: 1),
		MainRunCase(
			"a where that dies is an error of the program", #"sub MAIN($a where { die "in where" }) { }"#, ["5"],
			errorParts: ["in where"], status: 1),
		MainRunCase(
			"the narrower candidate of several", #"multi MAIN(Str $x) { say "str" }; multi MAIN($x) { say "any" }"#, ["a"],
			output: "str\n"),
	]

	@Test("MAIN receives the values of the command line", arguments: MainArgumentProgramTests.cases)
	func values(_ testCase: MainRunCase) throws {
		try expectRun(testCase)
	}
}

// MARK: - The usage message and the hooks

@Suite("The command-line tool: the usage message and the hooks")
struct MainUsageProgramTests {
	static let cases: [MainRunCase] = [
		MainRunCase("--help writes to standard output", "sub MAIN($a) { }", ["--help"], output: "Usage:\n  -e '...' <a>\n"),
		MainRunCase(
			"types of a module: a subset by its short name, a class by the full one",
			"use M; sub MAIN($a, S :$b, C :$c) { }", ["--help"], output: "Usage:\n  -e '...' [-b[=S]] [-c=<M::C>] <a>\n",
			files: ["M.rakumod": "unit module M;\nsubset S is export;\nclass C is export { }\n"], options: ["-I."]),
		MainRunCase("bad arguments write to standard error", "sub MAIN($a) { }", errors: "Usage:\n  -e '...' <a>\n", status: 2),
		MainRunCase("-h is no help", "sub MAIN($a) { }", ["-h"], errors: "Usage:\n  -e '...' <a>\n", status: 2),
		MainRunCase(
			"--help among other arguments", "sub MAIN($a) { }", ["--help", "a", "b"], output: "Usage:\n  -e '...' <a>\n"),
		MainRunCase(
			"a MAIN that takes :help is called", #"sub MAIN(Bool :$help) { say "my help $help" }"#, ["--help"],
			output: "my help True\n"),
		MainRunCase(
			"GENERATE-USAGE of the program gets the arguments",
			#"sub GENERATE-USAGE(&main, |c) { "usage for &main.name() " ~ c.raku }; sub MAIN($a) { say $a }"#, ["a", "b", "--z"],
			errors: "usage for MAIN \\(\"a\", \"b\", \"--z\")\n", status: 2),
		MainRunCase(
			"GENERATE-USAGE may call the default",
			#"sub GENERATE-USAGE(&main, |c) { "Hi.\n" ~ &*GENERATE-USAGE(&main, |c) }; sub MAIN($a) { say $a }"#, ["a", "b"],
			errors: "Hi.\nUsage:\n  -e '...' <a>\n", status: 2),
		MainRunCase(
			"GENERATE-USAGE with --help writes to standard output", #"sub GENERATE-USAGE(&main, |c) { "Hi." }; sub MAIN($a) { }"#,
			["--help"], output: "Hi.\n"),
		MainRunCase(
			"the old sub USAGE prints itself", #"sub USAGE() { say "old usage" }; sub MAIN($a) { say $a }"#, ["a", "b"],
			output: "old usage\n", status: 2),
		MainRunCase(
			"the old sub USAGE with --help", #"sub USAGE() { say "old usage" }; sub MAIN($a) { say $a }"#, ["--help"],
			output: "old usage\n"),
		MainRunCase(
			"GENERATE-USAGE replaces the old sub USAGE",
			#"sub USAGE() { say "old usage" }; sub GENERATE-USAGE(|) { "new" }; sub MAIN($a) { say $a }"#, ["a", "b"],
			errors: "new\n", status: 2),
		MainRunCase(
			"ARGS-TO-CAPTURE of the program reads the arguments",
			#"sub ARGS-TO-CAPTURE(&main, @args) { say &main.name, @args.raku; \(1, y => 2) }; sub MAIN($a, :$y) { say $a, $y }"#,
			["a", "--x"], output: "MAIN[\"a\", \"--x\"]\n12\n"),
		MainRunCase(
			"a file is named as it was run", "", ["--help"], output: "Usage:\n  p.raku <a>\n",
			files: ["p.raku": "sub MAIN($a) { }\n"], file: "p.raku"),
	]

	@Test("the usage message goes to the right stream with the right status", arguments: MainUsageProgramTests.cases)
	func usage(_ testCase: MainRunCase) throws {
		try expectRun(testCase)
	}

	/// Candidates of one `MAIN` and, for each, the lines after `Usage:`
	/// without the leading "  -e '...' ". All candidates are listed by one
	/// `--help`, so the lines come in the order of the declarations.
	static let formats: [(declaration: String, lines: [String])] = [
		("multi MAIN($req, Int $typed, $opt?, $def = 5, *@rest) { }", ["<req> <typed> [<opt>] [<def>] [<rest> ...]"]),
		("multi MAIN($, Int $, Str $?, *@) { }", ["<Any> <Int> [<Str>] [<Positional> ...]"]),
		("multi MAIN(@a, %h, &c, \\raw, $kebab-name) { }", ["<a> <h> <c> <raw> <kebab-name>"]),
		(
			#"multi MAIN(:$plain, :$req!, Bool :$flag, Bool :$reqflag!, Str :$s, Int :$n, Int :$rn!, :$def = 5, Str :$sdef = "x", :@list, Str :@slist, :%hash, Any :$any, Cool :$cool, Mu :$mu, Rat :$r, :$o, UInt :$u, Int() :$co) { }"#,
			["--req[=Any] --reqflag --rn[=Int] [--plain[=Any]] [--flag] [-s=<Str>] [-n[=Int]] [--def[=Any]] [--sdef=<Str>] [--list=<Any> ...] [--slist=<Any> ...] [--hash=<Associative>] [--any[=Any]] [--cool[=Cool]] [--mu[=Mu]] [-r=<Rat>] [-o[=Any]] [-u[=UInt]] [--co[=Int(Any)]]"]
		),
		(
			"multi MAIN(Bool :v(:$verbose), :foo(:bar(:$baz)), Str :o($output), Int :n(:number(:$x))!) { }",
			["-n|--number|-x[=Int] [-v|--verbose] [--foo|--bar|--baz[=Any]] [-o=<Str>]"]
		),
		(#"multi MAIN($a where 5, Int $b where * > 3, $c where { True }, Str $d where "x" | "y", $e where Int) { }"#, ["<a> <b> <c> <d> <e>"]),
		(
			#"multi MAIN(:$a where 5, Int :$b where * > 3, Str :$c where "x"|"y", :$d where Int, Int :$e! where * > 1) { }"#,
			["-e[=Int where { ... }] [-a[=Any where { ... }]] [-b[=Int where { ... }]] [-c=<Str where { ... }>] [-d[=Any where { ... }]]"]
		),
		(
			#"multi MAIN("add", $x) { }; multi MAIN("two words", $x) { }; multi MAIN("it's", 5) { }; multi MAIN("", "a\"b") { }"#,
			["add <x>", "'two words' <x>", #"'it'"'"'s' 5"#, #"<Str> 'a"b'"#]
		),
		(#"multi MAIN(Int $ where * > 3, $ where { True }, $ where "a"|"b") { }"#, ["<Int where { ... }> <Any where { ... }> <Any where { ... }>"]),
		(
			"subset Small of Int where * < 10; subset Any1 where 1; enum Hand <Rock Paper Scissors>; multi MAIN(Small $s, Any1 $w, Hand $h, Small :$ns, Hand :$nh, Any1 :$nw, Hand :$rh!) { }",
			["--rh=<Hand> (Paper Rock Scissors) [--ns[=Small]] [--nh=<Hand> (Paper Rock Scissors)] [--nw[=Any1]] <s> <w> <h>"]
		),
		(
			"enum Big <alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho>; multi MAIN(Big :$b) { }",
			["[-b=<Big> (alpha beta delta epsilon eta gamma iota kappa lamb...]"]
		),
		("multi MAIN(Int:D $, Int:D $a, Int:D :$b = 5, Str:D :$c!, Str:_ :$d) { }", ["-c=<Str> [-b[=Int]] [-d=<Str>] <Int> <a>"]),
		("class Foo::Bar { }; multi MAIN(Foo::Bar $, Foo::Bar :$b) { }", ["[-b=<Foo::Bar>] <Foo::Bar>"]),
		("multi MAIN(num $, str $s, int :$n, str :$t) { }", ["[-n=<int>] [-t=<str>] <num> <s>"]),
		("multi MAIN($p, :$o1, :$r1!, :$o2, :$r2!) { }", ["--r1[=Any] --r2[=Any] [--o1[=Any]] [--o2[=Any]] <p>"]),
		("multi MAIN(Int() $a, Int(Str) $, Int() :$n) { }", ["[-n[=Int(Any)]] <a> <Int(Str)>"]),
	]

	@Test("each parameter is written in the usage message the same way")
	func format() throws {
		let program = Self.formats.map(\.declaration).joined(separator: "\n")
		guard let ran = try result(of: MainRunCase("usage format", program, ["--help"])) else {
			return
		}
		#expect(ran.status == 0)
		let printed = ran.standardOutput.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
		#expect(printed.first == "Usage:")
		var index = 1
		for expected in Self.formats {
			for line in expected.lines {
				let actual = index < printed.count ? printed[index] : "<nothing>"
				#expect(actual == "  -e '...' \(line)", "\(expected.declaration)")
				index += 1
			}
		}
		#expect(printed.count == index + 1 && printed.last == "", "\(ran.standardOutput)")
	}
}

// MARK: - $*USAGE, proxies, built-in values and hidden candidates

@Suite("The command-line tool: $*USAGE in MAIN")
struct MainUsageVariableProgramTests {
	static let cases: [MainRunCase] = [
		MainRunCase(
			"the default text", "sub MAIN($a, :$b) { say $*USAGE.raku }", ["a"],
			output: "\"Usage:\\n  -e '...' [-b[=Any]] <a>\"\n"),
		MainRunCase(
			"assigning is refused", "sub MAIN($a) { $*USAGE = 5 }", ["a"],
			errorParts: ["Cannot assign to $*USAGE. Please create a `sub GENERATE-USAGE {}` to generate custom usage message"],
			status: 1),
		MainRunCase("a method called right on it", "sub MAIN() { say $*USAGE.uc }", output: "USAGE:\n  -E '...'\n"),
		MainRunCase(
			"the old sub USAGE reads it", "sub USAGE() { say $*USAGE }; sub MAIN($a) { }", ["--help"],
			output: "Usage:\n  -e '...' <a>\n"),
		// `print` of the variable works as `say` does.
		MainRunCase(
			"the old sub USAGE prints it", "sub USAGE() { print $*USAGE; say '' }; sub MAIN($a) { }", ["--help"],
			output: "Usage:\n  -e '...' <a>\n"),
	]

	@Test("$*USAGE is the text of the usage message and read-only", arguments: MainUsageVariableProgramTests.cases)
	func usageVariable(_ testCase: MainRunCase) throws {
		try expectRun(testCase)
	}
}

@Suite("Programs: a dynamic variable bound to a Proxy")
struct DynamicProxyProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my $v = 'a'; my $*V := Proxy.new(FETCH => method () { $v }, STORE => method ($n) {}); sub g { say $*V; say $*V.uc }; g; $v = 'b'; g",
			"a\nA\nb\nB\n")
	]

	@Test("every read in a called routine fetches anew", arguments: DynamicProxyProgramTests.cases)
	func fetches(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: values of Endian and a value mixed with False")
struct EndianAndMixinProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say BigEndian.raku; say Endian::LittleEndian.Int", "Endian::BigEndian\n1\n"),
		PrintedCase("my $v = val('5') but False; say $v + 1; say ?$v", "6\nFalse\n"),
	]

	@Test("built-in enum values and a number made false", arguments: EndianAndMixinProgramTests.cases)
	func values(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("The command-line tool: is hidden-from-USAGE")
struct MainHiddenFromUsageProgramTests {
	static let cases: [MainRunCase] = [
		MainRunCase(
			"the hidden candidate is left out of the text but still chosen",
			#"multi MAIN("a") { }; multi MAIN("b") is hidden-from-USAGE { say "b" }; multi MAIN("c") { }"#, ["b"], output: "b\n"),
		MainRunCase(
			"the text without the hidden candidate",
			#"multi MAIN("a") { }; multi MAIN("b") is hidden-from-USAGE { }; multi MAIN("c") { }"#, ["--help"],
			output: "Usage:\n  -e '...' a\n  -e '...' c\n"),
		MainRunCase(
			"every candidate hidden", #"sub MAIN("a") is hidden-from-USAGE { }"#, ["--help"],
			output: "No usage information could be determined\n"),
	]

	@Test("a hidden candidate is not in the usage message", arguments: MainHiddenFromUsageProgramTests.cases)
	func hidden(_ testCase: MainRunCase) throws {
		try expectRun(testCase)
	}
}
