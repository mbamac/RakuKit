// What statement modifiers give as values, blocks and arrows under a
// modifier, declarations under a modifier, and the parameters a block takes
// without a signature (`$^a`, `$:n`, `@_`, `%_`), run as whole programs
// through the public API.
//
// Expected output comes from running the language (default front-end); the
// programs are in `t/agents/raku-oracle/e16/a01`, `a02`, `a07`, `a13` and
// `t/agents/test-writer/e16/spec-mod.txt`, which `gen.pl` there runs. One place
// differs from what the language does: a declaration under a loop modifier in
// the main scope of a program keeps its value there as everywhere else. An
// arrow under `given` or `while` is left out, because the language does not
// run it (it makes it a value); a block under them is run, as it is under the
// other modifiers.

import RakuKit
import Testing

private func expectPrinted(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

// MARK: Values

@Suite("Programs: the value of a statement with a modifier")
struct ModifierValueProgramTests {
	static let cases: [PrintedCase] = [
		// A condition that is false gives Empty, a true one the value of the statement.
		PrintedCase("say (1 if 0).raku; say (1 if 0).^name", "Empty\nSlip\n"),
		PrintedCase("say (1 if 1).raku; say (1 if 1).^name", "1\nInt\n"),
		PrintedCase("say (1 unless 1).raku; say (1 unless 0).raku", "Empty\n1\n"),
		PrintedCase("my $x = (3 if 0); say $x.raku", "Empty\n"),
		PrintedCase("my @a = 1, (2 if 0), 3; say @a.raku", "[1, 3]\n"),
		PrintedCase("say (1,2, if 0).raku; say (1,2, if 1).raku", "Empty\n(1, 2)\n"),
		PrintedCase("sub f { 1 if 0 }; say f().raku; say f().^name", "Empty\nSlip\n"),
		PrintedCase("sub g { 1 if 1 }; say g().raku", "1\n"),
		PrintedCase("sub h { 1 unless 1 }; say h().raku", "Empty\n"),
		PrintedCase("say (do { 1 if 0 }).raku; say (do { 1 if 1 }).raku", "Empty\n1\n"),
		PrintedCase("say { 1 if 0 }().raku", "Empty\n"),
		PrintedCase("say (1 if 0).elems; say [1 if 0].raku; say [(1 if 0)].raku", "0\n[]\n[]\n"),
		PrintedCase("my $y = (1 if 0); say $y.^name", "Slip\n"),
		PrintedCase("my @z = (1 if 0); say @z.raku", "[]\n"),
		PrintedCase("my $v = 1 if 0; say $v.raku", "Any\n"),
		PrintedCase("say (if 0 { 1 }).raku; say (if 1 { 1 }).raku", "Empty\n1\n"),
		PrintedCase("say (1 if 0) === Empty; say (1 if 0).WHICH eq Empty.WHICH", "True\nTrue\n"),
		PrintedCase("say (1, 2 if 1).raku; say (1, 2 for 1..2).raku", "(1, 2)\n((1, 2), (1, 2))\n"),
		PrintedCase("say (1,2, for 3,4).raku", "((1, 2), (1, 2))\n"),
		PrintedCase(
			"say (1,2, given 3).raku; say (1,2, with 3).raku; say (1,2, unless 0).raku",
			"(1, 2)\n(1, 2)\n(1, 2)\n"),
		PrintedCase("say ((1, 2) if 1).raku; say ((1, 2) for 1).raku", "(1, 2)\n((1, 2),)\n"),
		PrintedCase("say (my $z = 5 if 1); say $z", "5\n5\n"),
		// with and without ask whether the value is defined.
		PrintedCase(
			"say (42 with 5).raku; say (42 with Nil).raku; say (42 with Int).raku; say (42 with Nil).^name",
			"42\nEmpty\nEmpty\nSlip\n"),
		PrintedCase(
			"say (42 without 5).raku; say (42 without Nil).raku; say ($_ without Int).raku",
			"Empty\n42\nInt\n"),
		PrintedCase("sub n { 42 with Nil }; say n().raku; sub o { 42 with 1 }; say o().raku", "Empty\n42\n"),
		PrintedCase("sub p { 42 without Nil }; say p().raku; sub q { 42 without 1 }; say q().raku", "42\nEmpty\n"),
		PrintedCase("my $ok = 0; my @a = 1; $ok = 1 with @a; say $ok; my @e; $ok = 2 with @e; say $ok", "1\n2\n"),
		// given gives the value of the statement, with the topic set.
		PrintedCase("say ($_ * 2 given 5).raku; say ($_ given Nil).raku", "10\nNil\n"),
		PrintedCase("sub m { $_ * 2 given 5 }; say m().raku", "10\n"),
		// for gives a List of the values of its turns, containers included.
		PrintedCase("say ($_ * 2 for 1..3).raku; say ($_ * 2 for 1..3).^name", "(2, 4, 6)\nList\n"),
		PrintedCase("say ($_ for ()).raku; say ($_ for ()).^name", "()\nList\n"),
		PrintedCase("my $s; say ($s += $_ for 1..3).raku", "(6, 6, 6)\n"),
		PrintedCase("say ($_ for $[1,2,3]).elems", "1\n"),
		PrintedCase("say ($_ * 2 for 1..3).elems", "3\n"),
		PrintedCase("say (Nil if 1).raku; say (Nil for 1..2).raku", "Nil\n(Nil, Nil)\n"),
		PrintedCase("say (Empty for 1..2).raku", "()\n"),
		PrintedCase("say ($_ for 1..3).WHAT.raku; say (($_ for 1..3),).raku", "List\n((1, 2, 3),)\n"),
		PrintedCase("sub k { $_ for 1..3 }; say k().raku; say k().^name", "Nil\nNil\n"),
		PrintedCase("my $b = { $_ for 1..3 }; say $b().raku", "Nil\n"),
		PrintedCase("say (sink 1 for 1..2).raku", "Nil\n"),
		// while and until give a Seq in parentheses, and Nil as the last statement of a routine.
		PrintedCase("my $i = 0; my $r = ($i++ while $i < 3); say $r.^name; say $r.join(',')", "Seq\n0,1,2\n"),
		PrintedCase("my $i = 0; my $r = ($i++ until $i >= 3); say $r.^name; say $r.join(',')", "Seq\n0,1,2\n"),
		PrintedCase("my $i = 0; sub r { $i++ while $i < 3 }; say r().raku", "Nil\n"),
		PrintedCase("my $k = 0; my @r = ($k++ while $k < 3); say @r; say @r.^name", "[0 1 2]\nArray\n"),
		// One condition in front of one loop.
		PrintedCase("say ($_ * 2 if !($_ % 2) for 1..6).raku", "(4, 8, 12)\n"),
		PrintedCase("say ($_ * 2 if !($_ % 2) for 1..6).^name", "List\n"),
		PrintedCase("say ($_ with $_ for 1, Int, 3).raku", "(1, 3)\n"),
		PrintedCase("my @r = ($_ if 1 for 1..3); say @r", "[1 2 3]\n"),
		PrintedCase("my @r = ($_ with $_ for 1..3); say @r", "[1 2 3]\n"),
		PrintedCase("my @r = (($_ for 1..3) if 1); say @r", "[1 2 3]\n"),
		PrintedCase("my @r; (@r.push($_) if $_ > 1) for 1..3; say @r", "[2 3]\n"),
		PrintedCase("my @r = (.say for 1..2); say @r", "1\n2\n[True True]\n"),
		PrintedCase(
			"my @x; try (push @x, .abs with 12 div $_) for 0..4; say @x.raku",
			"[12, 6, 4, 3]\n"),
		PrintedCase(
			"my @x; try push @x, .abs with 12 div $_ for 0..4; say @x.raku",
			"[12, 6, 4, 3]\n"),
		PrintedCase(
			"my @x; try (push @x, .WHAT.gist without 12 div $_) for 0..4; say @x.raku",
			"[\"(Failure)\"]\n"),
		PrintedCase("sub foo() { return () if 1; 123 }; say foo().raku", "()\n"),
		PrintedCase("my $n = 0; $n++, last if $_ == 2 for 1..5; say $n", "1\n"),
		PrintedCase("my @r; for 1..5 { @r.push($_); last if $_ == 3 }; say @r", "[1 2 3]\n"),
		PrintedCase("my @r; for 1..3 { @r.push($_) unless $_ == 2 }; say @r", "[1 3]\n"),
	]

	@Test("a modifier gives Empty when its condition fails, and the values of the turns of a loop", arguments: ModifierValueProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Blocks and declarations under a modifier

@Suite("Programs: blocks, arrows and declarations under a modifier")
struct ModifierBlockProgramTests {
	static let cases: [PrintedCase] = [
		// A block in front of a modifier is run where it stands, not made a value.
		PrintedCase("my $a; { $a = $^x } if 100; say $a.raku", "100\n"),
		PrintedCase("my $a; { $a = $^x } unless 0; say $a.raku", "0\n"),
		PrintedCase("my $a; { $a = $^x } with 42; say $a.raku", "42\n"),
		PrintedCase("my $a; { $a = $_ } if 100; say $a.raku", "Any\n"),
		PrintedCase("$_ = 'outer'; my $a; { $a = $_ } if 100; say $a.raku", "\"outer\"\n"),
		PrintedCase("$_ = 'outer'; my $a; { $a = $_ } with 7; say $a.raku", "7\n"),
		PrintedCase("$_ = 'outer'; my $a; { $a = $_ } given 7; say $a.raku", "7\n"),
		PrintedCase("my $a; { $a = $_ } given 9; say $a", "9\n"),
		PrintedCase("my $a; -> $x { $a = $x } if 5; say $a", "5\n"),
		PrintedCase("-> $x { say $x } with 5", "5\n"),
		PrintedCase("-> $x { say $x } unless 0", "0\n"),
		PrintedCase("{ say $_ } given 7", "7\n"),
		PrintedCase("my $a = 0; { $a++ } for 1..3; say $a", "3\n"),
		PrintedCase("my $a = 0; -> $i { $a += $i } for 1..3; say $a", "6\n"),
		PrintedCase("my $a = 0; { $a += $^i } for 1..3; say $a", "6\n"),
		PrintedCase("my $a = 0; sub f { { $a += $_ } for 1..3; $a }; say f()", "6\n"),
		PrintedCase("my $res; for 1..3 { { $res = $_; last } if $_ == 2 }; say $res", "2\n"),
		PrintedCase("my $c = 0; { $c++ } if 1 for 1..3; say $c", "3\n"),
		PrintedCase("my $a = 0; { $a++ } while $a < 3; say $a", "3\n"),
		PrintedCase("my $i = 0; { $i++ } while $i < 0; say $i", "0\n"),
		PrintedCase("$_ = 'out'; my $i = 0; my $t; { $t = $_; $i++ } while $i < 1; say $t", "out\n"),
		PrintedCase("my $n = 0; { say 'tick' } until $n++ > 1", "tick\ntick\n"),
		// The topic of the surroundings is not touched by the statement.
		PrintedCase("$_ = 10; my $i = 0; $i += $_ for 1..3; say $_; say $i", "10\n6\n"),
		PrintedCase("$_ = 10; my $i = 0; $i += $_ given $_ + 3; say $_; say $i", "10\n13\n"),
		PrintedCase("my @x = <x x x>; $_ = 'foo' for @x; say @x.raku", "[\"foo\", \"foo\", \"foo\"]\n"),
		PrintedCase("my $a = ''; try { $a ~= $_ } for <1 2>; say $a", "12\n"),
		PrintedCase("say ((sub r { \"OH HAI\" })() for 5).raku", "(\"OH HAI\",)\n"),
		PrintedCase("my $i = 0; sub foo($?) { ^2 .map: { $i++ } }; .&foo() for 1; say $i", "2\n"),
		PrintedCase(
			"my $f = Failure.new; my @x; try @x = 41, (42 with $f), 43; say @x.raku; say $!.^name",
			"[41, 43]\nNil\n"),
		PrintedCase(
			"my $f = Failure.new; my @x; try @x = 41, (42 without $f), 43; say @x.raku",
			"[41, 42, 43]\n"),
		// A declaration under a modifier does not make a block: the variable is the one of the surroundings.
		PrintedCase("{ my $w = 5 for 1..3; say $w.raku }", "5\n"),
		PrintedCase("sub t { my $w = 5 for 1..3; $w }; say t().raku", "5\n"),
		PrintedCase(
			"{ my $x = 1 for ^3; say $x; (my @a).push: $_ for ^3; say @a.raku }",
			"1\n[0, 1, 2]\n"),
		PrintedCase("{ my $w = 5 if 1; say $w.raku }", "5\n"),
		PrintedCase("{ my $w = 5 while !$++; say $w.raku }", "5\n"),
		PrintedCase("{ my $w = 5 given 7; say $w.raku; my $u = $_ with 8; say $u.raku }", "5\n8\n"),
		// In the main scope of a program the language leaves `Any` in the variable of a loop modifier, which is a
		// flaw; here it is 5, as it is in a block.
		PrintedCase("my $w = 5 for 1..3; say $w", "5\n"),
		PrintedCase("my $r = 66622 for 1, 2, 3; say $r", "66622\n"),
	]

	@Test("a block or an arrow in front of a modifier runs where it stands", arguments: ModifierBlockProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Placeholder parameters

/// A program that does not compile and the class of its error.
struct PlaceholderErrorCase: Sendable, CustomTestStringConvertible {
	let source: String
	let typeName: String

	init(_ source: String, _ typeName: String) {
		self.source = source
		self.typeName = typeName
	}

	var testDescription: String { source.debugDescription }
}

@Suite("Programs: placeholder parameters and @_")
struct PlaceholderProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say { $^b - $^a }(10, 3)", "-7\n"),
		PrintedCase("say { $^zz ~ $^aa }(1, 2)", "21\n"),
		PrintedCase("say { $:x - $:y }(:y(1), :x(5))", "4\n"),
		PrintedCase("say { $:n ~ $^a }(1, :n(2))", "21\n"),
		PrintedCase("say { @_.raku }(1, 2, 3)", "[1, 2, 3]\n"),
		PrintedCase("say { %_.raku }(:a(1))", "{:a(1)}\n"),
		PrintedCase("say { $^a ~ @_.raku }(1, 2, 3)", "1[2, 3]\n"),
		PrintedCase("sub f { @_.raku }; say f(1, 2)", "[1, 2]\n"),
		PrintedCase("sub f { %_.raku }; say f(:a(1))", "{:a(1)}\n"),
		PrintedCase("sub f { @_.elems ~ %_.elems }; say f(1, :a(2))", "11\n"),
		PrintedCase("sub f { @_.elems }; say f(1, 2, 3)", "3\n"),
		PrintedCase("sub f { $^a + $^b }; say f(1, 2)", "3\n"),
		PrintedCase("say { $^a; $a }(5)", "5\n"),
		PrintedCase("{ $^a; $^a }(5).say", "5\n"),
		PrintedCase("say { $^a ~ { $^b }(2) }(1)", "12\n"),
		PrintedCase("say { $^a ~ { $a }() }(1)", "11\n"),
		PrintedCase("say { $^a + { $^a }(10) }(1)", "11\n"),
		PrintedCase("say { $^a; $_ }(5).raku", "Any\n"),
		PrintedCase("say { $^α + $^b }(1, 2)", "3\n"),
		PrintedCase("say { $^a.raku }(Nil); say { $^a.raku }(Mu)", "Nil\nMu\n"),
		PrintedCase("my $x = { $^a + $^b }; say $x.arity", "2\n"),
		PrintedCase("my $f = { $^a + $^b }; say $f.arity; say $f(2, 3)", "2\n5\n"),
		// The block of a statement takes them too: one for if, with, given, while; one or more for for.
		PrintedCase("if 5 { say $^a }", "5\n"),
		PrintedCase("given 5 { say $^a }", "5\n"),
		PrintedCase("with 5 { say $^a }", "5\n"),
		PrintedCase("unless 0 { say $^a }", "0\n"),
		PrintedCase("without Int { say $^a.raku }", "Int\n"),
		PrintedCase("for 1, 2 { say $^a }", "1\n2\n"),
		PrintedCase("for 1, 2, 3, 4 { say $^a + $^b }", "3\n7\n"),
		PrintedCase("my @r; for 1..4 { @r.push($^a + $^b) }; say @r", "[3 7]\n"),
		PrintedCase("for 1, 2, 3 { say @_.raku }", "[1]\n[2]\n[3]\n"),
	]

	@Test("a block without a signature takes what it names with $^, $: and @_", arguments: PlaceholderProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let errorCases: [PlaceholderErrorCase] = [
		PlaceholderErrorCase("say @_", "X::Placeholder::Mainline"),
		PlaceholderErrorCase("say %_", "X::Placeholder::Mainline"),
		PlaceholderErrorCase("say $:a", "X::Placeholder::Mainline"),
		PlaceholderErrorCase("sub f() { $^a }", "X::Signature::Placeholder"),
		PlaceholderErrorCase("sub f($x) { $^a }", "X::Signature::Placeholder"),
		PlaceholderErrorCase("sub f($x) { @_ }", "X::Signature::Placeholder"),
		PlaceholderErrorCase("sub f($x) { %_ }", "X::Signature::Placeholder"),
		PlaceholderErrorCase("-> $x { $^a }", "X::Signature::Placeholder"),
		PlaceholderErrorCase("-> { $^a }", "X::Signature::Placeholder"),
		PlaceholderErrorCase("{ my $a; $^a }", "X::Redeclaration"),
		PlaceholderErrorCase("{YOU_ARE_HERE}", "X::Syntax::Reserved"),
	]

	@Test("a placeholder where it cannot be a parameter is an error while the program is read", arguments: PlaceholderProgramTests.errorCases)
	func errors(_ errorCase: PlaceholderErrorCase) throws {
		let host = try CollectedInterpreter()
		let result = host.run(errorCase.source)
		#expect(result.error?.typeName == errorCase.typeName, "\(errorCase.source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == "", "\(errorCase.source.debugDescription)")
	}

	@Test("the wrong number of arguments for a block with placeholders is an error", arguments: [
		("say { $^a }()", "Too few positionals passed; expected 1 argument but got 0"),
		("say { $^a }(1, 2)", "Too many positionals passed; expected 1 argument but got 2"),
	])
	func arity(source: String, message: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error?.message.contains(message) == true, "\(source.debugDescription): \(String(describing: result.error))")
	}
}
