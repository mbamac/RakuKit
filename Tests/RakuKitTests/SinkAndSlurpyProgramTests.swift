// What a program does with a `Seq` nobody reads (the sink context), the
// parameters `+@a` and `**@a` in procedures, blocks and `for`, `take` with a
// `Slip` or `Empty`, `Code.count` and `Code.arity`, and the list routines
// that take apart a `Seq` or a `Range`, run as whole programs through the
// public API.
//
// Expected output comes from running the language; the programs are in
// `t/agents/test-writer/e12b/cases.txt` and `cases2.txt`, which a driver there
// runs (both front-ends gave the same output). The cases where this program
// differs from the language on purpose are left out; the sink of a `Seq` in
// the body of a statement modifier loop and in `do f()` is not checked.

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

@Suite("Programs: a Seq nobody reads is run")
struct SeqSinkProgramTests {
	static let cases: [PrintedCase] = [
		// A call of map for its effects runs
		PrintedCase("my $n = 0; (1, 2).map({ $n++ }); say $n", "2\n"),
		PrintedCase("my $n = 0; for 1..2 { (1, 2).map({ $n++ }) }; say $n", "4\n"),
		// A gather as a statement runs to its end
		PrintedCase("my $n = 0; gather { $n++; take 1; $n++ }; say $n", "2\n"),
		// A procedure that returns a Seq, called as a statement
		PrintedCase("my $n = 0; sub f { gather { $n += 10; take 1 } }; f(); say $n", "10\n"),
		PrintedCase("my $n = 0; sub f { gather { $n += 10; take 1 } }; f() if True; say $n", "10\n"),
		// As the last statement of the block of a loop or a condition
		PrintedCase("my $n = 0; sub f { gather { $n += 10; take 1 } }; for 1..2 { f() }; say $n", "20\n"),
		PrintedCase("my $n = 0; sub f { gather { $n += 10; take 1 } }; if True { f() }; say $n", "10\n"),
		// A Seq that is kept, or part of a list, is not run
		PrintedCase("my $n = 0; sub f { gather { $n += 10; take 1 } }; f(), f(); say $n", "0\n"),
		PrintedCase("my $n = 0; my $s = gather { $n += 1000; take 1 }; $s; say $n", "0\n"),
		PrintedCase("my $n = 0; $(gather { $n += 10000; take 1 }); say $n", "0\n"),
		// A Seq in a variable runs when it is read, once
		PrintedCase("my $n = 0; my $t = (1, 2).map({ $n++ }); say $n; say $t.elems; say $n", "0\n2\n2\n"),
	]

	@Test("the result of a call or a gather that nobody reads is produced to its end", arguments: SeqSinkProgramTests.cases)
	func sunk(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: slurpy parameters +@a and **@a")
struct SlurpyProgramTests {
	static let cases: [PrintedCase] = [
		// +@a: one argument that can be walked is taken apart, one level
		PrintedCase(
			"sub slurpy(+@a) { @a.raku }; say slurpy((1,2),3); say slurpy((1,2)); say slurpy(1,2); say slurpy([1,2]); say slurpy($(1,2)); say slurpy(1..3); say slurpy()",
			"[(1, 2), 3]\n[1, 2]\n[1, 2]\n[1, 2]\n[(1, 2),]\n[1, 2, 3]\n[]\n"),
		PrintedCase("sub f(+@a) { @a.elems }; say f(1..3); say f(1, 2); say f((1, 2), 3); say f(); say f($(1, 2))", "3\n2\n2\n0\n1\n"),
		PrintedCase("sub f(+@a) { @a.elems }; say f(5)", "1\n"),
		PrintedCase("my %h = a => 1; sub f(+@a) { @a.raku }; say f(%h)", "[:a(1)]\n"),
		// **@a: every argument is one element
		PrintedCase(
			"sub ss(**@a) { @a.raku }; say ss((1,2),3); say ss((1,2)); say ss(1,2); say ss([1,2]); say ss($(1,2)); say ss(1..3); say ss()",
			"[(1, 2), 3]\n[(1, 2),]\n[1, 2]\n[[1, 2],]\n[(1, 2),]\n[1..3,]\n[]\n"),
		// The array is a copy
		PrintedCase(
			"sub h(+@a) { @a[0] = 9; @a.WHAT.say }; my @z = 1,2; h(@z); say @z; h(@z, 1); say @z",
			"(Array)\n[1 2]\n(Array)\n[1 2]\n"),
		// Next to a named parameter and a positional one
		PrintedCase(
			"sub nm(+@a, :$k) { say @a.raku, $k }; nm((1,2), :k(3)); nm(\"x\"); nm(Empty); nm((1,2).Slip, 3); nm(|(1,2))",
			"[1, 2]3\n[\"x\"](Any)\n[](Any)\n[1, 2, 3](Any)\n[1, 2](Any)\n"),
		PrintedCase(
			"sub dflt($x, +@a) { @a.raku }; say dflt(0, (1,2)); say dflt(0, (1,2), 3); say dflt(0)",
			"[1, 2]\n[(1, 2), 3]\n[]\n"),
		// In a block
		PrintedCase("my $pb = -> +@a { @a.raku }; say $pb((1,2)); say $pb(1,(2,3))", "[1, 2]\n[1, (2, 3)]\n"),
		// A Seq as the one argument is produced when the call is made
		PrintedCase(
			"sub slurpy(+@a) { @a.elems }; my $n = 0; say slurpy(gather { $n++; take 1; $n++; take 2 }); say $n",
			"2\n2\n"),
		// What the parameter says about itself
		PrintedCase("sub slurpy(+@a) { @a.raku }; say &slurpy.count; say &slurpy.arity", "Inf\n0\n"),
	]

	@Test("a slurpy parameter takes the arguments the way its form says", arguments: SlurpyProgramTests.cases)
	func slurpy(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let loopCases: [PrintedCase] = [
		PrintedCase("for (1,2),(3,4) -> +@a { say @a.raku }", "[1, 2]\n[3, 4]\n"),
		PrintedCase("for (1,2),(3,4) -> **@a { say @a.raku }", "[(1, 2),]\n[(3, 4),]\n"),
		PrintedCase("for (1,2),3 -> *@a { say @a.raku }", "[1, 2]\n[3]\n"),
		PrintedCase("for (1..2), [3,4], $(5,6) -> +@a { say @a.raku }", "[1, 2]\n[3, 4]\n[(5, 6),]\n"),
		PrintedCase("for (1..2), [3,4], $(5,6) -> **@a { say @a.raku }", "[1..2,]\n[[3, 4],]\n[(5, 6),]\n"),
		// After positional parameters the array is empty and the step is their number
		PrintedCase(#"for 1, 2, 3 -> $a, *@b { say "$a | @b.raku()" }"#, "1 | []\n2 | []\n3 | []\n"),
		PrintedCase(#"for (1,2), 3 -> $a, +@b { say "$a | @b.raku()" }"#, "1 2 | []\n3 | []\n"),
		// The array of the loop is a copy
		PrintedCase("my @x = 1,2; for @x -> *@a { @a[0] = 7 }; say @x", "[1 2]\n"),
	]

	@Test("the last parameter of a for loop may be slurpy", arguments: SlurpyProgramTests.loopCases)
	func loops(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: take with a Slip or Empty")
struct TakeSlipProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say gather { take (3, 4).Slip; take |(1, 2); take Empty; take 5 }", "(3 4 (1 2) 5)\n"),
		PrintedCase("my $sl = (8,9).Slip; say gather { take $sl; take 1 }", "(8 9 1)\n"),
		PrintedCase("say (gather { take Empty; take 1 }).elems", "1\n"),
		PrintedCase("my @a = gather { take Empty; take (1, 2).Slip; take 3 }; say @a.elems; say @a[2]", "3\n3\n"),
		PrintedCase("for gather { take (7, 8).Slip; take 9 } { say $_ }", "7\n8\n9\n"),
	]

	@Test("a Slip taken gives its elements, Empty gives none", arguments: TakeSlipProgramTests.cases)
	func taken(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: count and arity of code")
struct CodeCountProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $c = { 1 }; say $c.count, ' ', $c.arity", "1 0\n"),
		PrintedCase("my $c = { $_ }; say $c.count, ' ', $c.arity", "1 0\n"),
		PrintedCase("my $c = { $^a + $^b }; say $c.count, ' ', $c.arity", "2 2\n"),
		PrintedCase("my $c = -> $a, $b? { }; say $c.count, ' ', $c.arity", "2 1\n"),
		PrintedCase("my $c = -> *@a { }; say $c.count, ' ', $c.arity", "Inf 0\n"),
		PrintedCase("my $c = -> **@a { }; say $c.count, ' ', $c.arity", "Inf 0\n"),
		PrintedCase("my $c = -> |c { }; say $c.count, ' ', $c.arity", "Inf 0\n"),
		PrintedCase("my $c = -> { }; say $c.count, ' ', $c.arity", "0 0\n"),
		PrintedCase("my $c = * + *; say $c.count, ' ', $c.arity", "2 2\n"),
		PrintedCase("my $c = *.abs; say $c.count, ' ', $c.arity", "1 1\n"),
		PrintedCase("my $c = -> $a, :$b! { }; say $c.count, ' ', $c.arity", "1 1\n"),
		// A finite count is an Int, an infinite one a Num
		PrintedCase("my $c = -> $a, $b? { }; say $c.count.^name; my $d = -> *@a { }; say $d.count.^name", "Int\nNum\n"),
		// A set of multis counts like a routine without a proto, a proto like itself
		PrintedCase("multi sub m1($a) { 1 }; multi sub m1($a, $b) { 2 }; say &m1.count, ' ', &m1.arity", "Inf 0\n"),
		PrintedCase("proto sub g($a, $b?) {*}; multi sub g($a, $b?) { 1 }; say &g.count, ' ', &g.arity", "2 1\n"),
	]

	@Test("count and arity come from the signature", arguments: CodeCountProgramTests.cases)
	func counts(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: list routines that take apart a Seq or a Range")
struct ListNativeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (3, 1, 2).sort", "(1 2 3)\n"),
		PrintedCase("my @sorted = (3, 1, 2).sort; say @sorted; say (1..3).reverse", "[1 2 3]\n(3 2 1)\n"),
		PrintedCase(
			"say join(',', 1..3); say flat((1..2), 4); say ((1, 2).map(*+1), 3).flat; say (1..3).reverse",
			"1,2,3\n(1 2 4)\n(2 3 3)\n(3 2 1)\n"),
		PrintedCase("say join(',', $(1..3), 4); say flat($(1..3))", "1 2 3,4\n(1 2 3)\n"),
		PrintedCase(
			"my @a; @a.append(1..3); say @a; my @b; @b.append((1, 2).map(*+1)); say @b", "[1 2 3]\n[2 3]\n"),
		PrintedCase("my @d; @d.push(1..2); say @d; my @e; @e.prepend(1..2); say @e", "[1..2]\n[1 2]\n"),
	]

	@Test("a Seq or a Range outside a container is walked by the routine", arguments: ListNativeProgramTests.cases)
	func natives(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
