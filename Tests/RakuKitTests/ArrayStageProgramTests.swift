// The routines and methods that change an array, given arguments by name;
// `elems` as a routine; semicolons in brackets; `.=` before a subscript; the
// composer routines `circumfix:<[ ]>` and `circumfix:<{ }>`; and `.raku` of
// code.
//
// Expected values come from running the language, not from the code under
// test. The value of `.=` before a subscript is that of the assignment of the
// subscript to the left side.

import RakuKit
import Testing

@Suite("Programs: a named argument to a mutator of an array")
struct ArrayMutatorNamedArgumentProgramTests {
	static let routineCases: [PrintedCase] = [
		PrintedCase("my @a; try { push @a, a => 52 }; say $!.^name; say @a.elems", "X::Multi::NoMatch\n0\n"),
		PrintedCase("my @a; try { append @a, a => 52 }; say $!.^name; say @a.elems", "X::Multi::NoMatch\n0\n"),
		PrintedCase("my @a; try { unshift @a, a => 52 }; say $!.^name; say @a.elems", "X::Multi::NoMatch\n0\n"),
		PrintedCase("my @a; try { prepend @a, a => 52 }; say $!.^name; say @a.elems", "X::Multi::NoMatch\n0\n"),
		PrintedCase("my @a = 1, 2; try { pop @a, :x }; say $!.^name; say @a.elems", "X::Multi::NoMatch\n2\n"),
		PrintedCase("my @a = 1, 2; try { shift @a, :x }; say $!.^name; say @a.elems", "X::Multi::NoMatch\n2\n"),
		PrintedCase("my @a = 1, 2; try { push @a, 3, :x }; say $!.^name; say @a.elems", "X::Multi::NoMatch\n2\n"),
	]

	@Test("a routine refuses it and leaves the array", arguments: ArrayMutatorNamedArgumentProgramTests.routineCases)
	func routines(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let methodCases: [PrintedCase] = [
		PrintedCase("my @a; @a.push(a => 52); say @a.raku; @a.append(a => 52); say @a.raku", "[]\n[]\n"),
		PrintedCase("my @a; @a.unshift(a => 52); say @a.raku; @a.prepend(a => 52); say @a.raku", "[]\n[]\n"),
		PrintedCase("my @a = 1, 2, 3; say @a.pop(:x); say @a.shift(:x); say @a", "3\n1\n[2]\n"),
		PrintedCase("my @a = 1, 2, 3; say @a.splice(0, 1, :x); say @a", "[1]\n[2 3]\n"),
		PrintedCase("my @a = 1, 2, 3; say splice(@a, 0, 1, :x); say @a", "[1]\n[2 3]\n"),
		PrintedCase("my @a = 1, 2; say @a.elems(:x)", "2\n"),
	]

	@Test("a method and splice ignore it", arguments: ArrayMutatorNamedArgumentProgramTests.methodCases)
	func methods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let pairCases: [PrintedCase] = [
		PrintedCase("my @a; push @a, (a => 52); say @a.raku", "[:a(52)]\n"),
		PrintedCase("my @a; push @a, 'a' => 52; say @a.raku", "[:a(52)]\n"),
		PrintedCase("my @a; unshift @a, (a => 52); say @a.raku", "[:a(52)]\n"),
	]

	@Test("a pair in parentheses or with a quoted key is an element", arguments: ArrayMutatorNamedArgumentProgramTests.pairCases)
	func pairs(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let holeCases: [PrintedCase] = [
		PrintedCase("my Int @a; @a[1] = 5; say @a.shift; say @a", "(Int)\n[5]\n"),
		PrintedCase("my @a is default(42); @a[1] = 5; say @a.shift; say @a", "42\n[5]\n"),
	]

	@Test("shift of a hole gives the default of the array", arguments: ArrayMutatorNamedArgumentProgramTests.holeCases)
	func holes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: rotate, and an array that holds itself")
struct RotateAndSelfArrayProgramTests {
	static let rotateCases: [PrintedCase] = [
		PrintedCase("my @a = 1,2,3; say @a.rotate; say @a", "(2 3 1)\n[1 2 3]\n")
	]

	@Test("rotate leaves the array as it is", arguments: RotateAndSelfArrayProgramTests.rotateCases)
	func rotate(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// The name the text gives to the array differs from run to run.
	static let selfCases: [PrintedCase] = [
		PrintedCase("my @a = 1,2; @a.push(@a); say @a.Str.contains('1 2')", "True\n")
	]

	@Test("its Str ends", .timeLimit(.minutes(1)), arguments: RotateAndSelfArrayProgramTests.selfCases)
	func text(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: elems as a routine")
struct ElemsRoutineProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say elems((1, 2, 3)); say elems([]); say elems(%(a => 1))", "3\n0\n1\n"),
		PrintedCase("try EVAL 'elems(1, 2, 3, 4)'; say $! ~~ X::TypeCheck::Argument", "True\n"),
		PrintedCase("try EVAL 'elems()'; say $! ~~ X::TypeCheck::Argument", "True\n"),
		PrintedCase("my @a = 1, 2; try { elems(@a, :x) }; say $!.^name", "X::Multi::NoMatch\n"),
	]

	@Test("it takes one value and nothing by name", arguments: ElemsRoutineProgramTests.cases)
	func elems(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: semicolons in brackets and parentheses")
struct SemicolonBracketProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say [1; 2].raku", "[1, 2]\n"),
		PrintedCase("say (1; 2).raku", "(1, 2)\n"),
		PrintedCase("say [1, 2; 3, 4].raku", "[(1, 2), (3, 4)]\n"),
		PrintedCase("say [1;].raku; say (1;).raku", "[1]\n1\n"),
		PrintedCase("say [1; { 42 }][1].^name", "Block\n"),
		PrintedCase("say [1; { a => 1 }].raku", "[1, {:a(1)}]\n"),
		PrintedCase("say (1; { a => 1 }).raku", "(1, {:a(1)})\n"),
		PrintedCase("say (my $x = 3; $x * 2).raku", "(3, 6)\n"),
		PrintedCase("say (1 if 0; 2).raku", "(2,)\n"),
		PrintedCase("my $x = [1; 2; 3]; say $x.elems", "3\n"),
		PrintedCase("sub f(*@a) { @a.elems }; say f((1, 2; 3))", "3\n"),
	]

	@Test("every statement is an element of the list", arguments: SemicolonBracketProgramTests.cases)
	func elements(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let lastValueCases: [PrintedCase] = [
		PrintedCase("say $(1; 2)", "2\n"),
		PrintedCase("say @(1; 2)", "(2)\n"),
		PrintedCase("say %(a => 1; b => 2)", "{b => 2}\n"),
		PrintedCase(#"say "$(1; 2)""#, "2\n"),
		PrintedCase("say 5.&({ $_ + 1 }; { $_ + 2 })", "7\n"),
	]

	@Test("after a sigil and after .& the value is that of the last statement", arguments: SemicolonBracketProgramTests.lastValueCases)
	func lastValue(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let listCases: [PrintedCase] = [
		PrintedCase("say do (1; 2)", "(1 2)\n"),
		PrintedCase("my $p = :a(1; 2); say $p.raku", ":a((1, 2))\n"),
	]

	@Test("other parentheses keep every value", arguments: SemicolonBracketProgramTests.listCases)
	func list(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: .= before a subscript")
struct SubscriptDotAssignmentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my @a = 42..50; say (@a .= [1,2]).join(' '); say @a", "43 44\n[43 44]\n"),
		PrintedCase("my @a = 1, 2, 3; @a.=[2, 0]; say @a", "[3 1]\n"),
		PrintedCase("my $x = [5, 6, 7]; $x .= [1]; say $x", "6\n"),
		PrintedCase("my $x = %(a => 1); $x .= <a>; say $x", "1\n"),
		PrintedCase("my %h = a => {b => 1}; %h .= {'a'}; say %h", "{b => 1}\n"),
	]

	@Test("the left side becomes its own subscript", arguments: SubscriptDotAssignmentProgramTests.cases)
	func assignment(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the composer routines")
struct ComposerRoutineProgramTests {
	static let arrayCases: [PrintedCase] = [
		PrintedCase("say circumfix:<[ ]>().raku", "[]\n"),
		PrintedCase("say circumfix:<[ ]>((1, 2)).raku", "[1, 2]\n"),
		PrintedCase("say circumfix:<[ ]>($(1, 2)).raku", "[(1, 2),]\n"),
		PrintedCase("say circumfix:<[ ]>(1).raku; say circumfix:<[ ]>(Any).raku; say circumfix:<[ ]>(Nil).raku", "[1]\n[Any]\n[Any]\n"),
		PrintedCase("say circumfix:<[ ]>(1..*).is-lazy", "True\n"),
		PrintedCase("try EVAL 'circumfix:<[ ]>(1, 2)'; say $! ~~ X::TypeCheck::Argument", "True\n"),
		PrintedCase("my &f = &circumfix:<[ ]>; say f(5).raku", "[5]\n"),
	]

	@Test("circumfix:<[ ]> makes the array the brackets make", arguments: ComposerRoutineProgramTests.arrayCases)
	func arrays(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let hashCases: [PrintedCase] = [
		PrintedCase("say circumfix:<{ }>().raku", "{}\n"),
		PrintedCase("say circumfix:<{ }>((a => 1,)).raku", "{:a(1)}\n"),
		PrintedCase("say circumfix:<{ }>('a', 1).raku", "{:a(1)}\n"),
		PrintedCase("try { circumfix:<{ }>(a => 1) }; say $!.^name", "X::Multi::NoMatch\n"),
		PrintedCase("my &f = &circumfix:<{ }>; say f('k', 2).raku", "{:k(2)}\n"),
	]

	@Test("circumfix:<{ }> makes a hash", arguments: ComposerRoutineProgramTests.hashCases)
	func hashes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: .raku of code")
struct CodeRakuFormProgramTests {
	// The identity of a piece of code differs from run to run, so only the
	// text around it is compared.
	static let cases: [PrintedCase] = [
		PrintedCase(
			"""
			my $b = { 1 }; say $b.raku.starts-with('-> ;; $_? is raw = OUTER::<$_> { #`(Block|');
			say $b.raku.ends-with(') ... }'); say $b.raku.contains($b.WHICH.Str)
			""",
			"True\nTrue\nTrue\n"),
		PrintedCase("my $b = -> $x { 1 }; say $b.raku.starts-with('-> $x { #`(Block|'); say $b.raku.ends-with(') ... }')", "True\nTrue\n"),
		PrintedCase("my $b = -> { 1 }; say $b.raku.starts-with('->  { #`(Block|')", "True\n"),
		PrintedCase("sub f($x) { }; say &f.raku.starts-with('sub f ($x) { #`(Sub|'); say &f.raku.ends-with(') ... }')", "True\nTrue\n"),
		PrintedCase("sub f() { }; say &f.raku.starts-with('sub f { #`(Sub|')", "True\n"),
		PrintedCase("my $s = sub ($a, $b) { }; say $s.raku.starts-with('sub ($a, $b) { #`(Sub|')", "True\n"),
		PrintedCase("multi sub m(Int) { }; say &m.raku", "proto sub m (|) {*}\n"),
		PrintedCase(
			"class C { method m($x) { } }; my $r = C.can('m')[0].raku; say $r.starts-with('method m ('); say $r.contains('{ #`(Method|')",
			"True\nTrue\n"),
		PrintedCase("say Block.raku; say Sub.raku", "Block\nSub\n"),
	]

	@Test("a block or a routine shows how it is declared", arguments: CodeRakuFormProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let submethodCases: [PrintedCase] = [
		PrintedCase("class C { submethod s { } }; say C.can('s')[0].raku.starts-with('submethod s ')", "True\n")
	]

	@Test(
		"a submethod shows that it is one",
		.disabled("a submethod is kept as a method, and one outside a class is no value yet"),
		arguments: CodeRakuFormProgramTests.submethodCases
	)
	func submethod(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
