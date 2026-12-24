// Recursion, `&?ROUTINE` and `&?BLOCK`, and where lexical routines are seen.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: recursion, self references and lexical routines")
struct RoutineSelfReferenceProgramTests {
	static let routineCases: [PrintedCase] = [
		PrintedCase(#"sub fact(Int $n) { $n > 1 ?? $n * &?ROUTINE($n - 1) !! 1 }; say fact(5)"#, "120\n"),
		PrintedCase(#"sub f { say &?ROUTINE.name, " ", &?ROUTINE === &f }; f"#, "f True\n"),
		PrintedCase(#"sub r2 { { &?ROUTINE.name }() }; say r2"#, "r2\n"),
		PrintedCase(#"sub r3 { (1..2).map({ &?ROUTINE.name }).join }; say r3"#, "r3r3\n"),
		PrintedCase(#"sub r { if True { &?ROUTINE.name } }; say r"#, "r\n"),
		PrintedCase(#"multi m(Int $x) { say &?ROUTINE.signature.raku, " ", &?ROUTINE.is_dispatcher, " ", &?ROUTINE === &m.candidates[0], " ", &?ROUTINE.dispatcher === &m }; m(1)"#, ":(Int $x) False True True\n"),
		PrintedCase(#"proto p(|) { say &?ROUTINE === &p; {*} }; multi p { }; p"#, "True\n"),
		PrintedCase(#"class C { method n { &?ROUTINE.name ~ " " ~ (&?ROUTINE ~~ Method) } }; say C.n"#, "n True\n"),
		PrintedCase(#"my $f = sub { &?ROUTINE.^name ~ "|" ~ &?ROUTINE.name }; say $f()"#, "Sub|\n"),
		PrintedCase(#"sub mk($n) { my &s; sub g { &?ROUTINE }; &s = &g; s() === &s ?? "$n same" !! "$n other" }; say mk(1); say mk(2)"#, "1 same\n2 same\n"),
		PrintedCase(#"sub count($n) { $n ?? "$n " ~ &?ROUTINE($n - 1) !! "0" }; say count(3)"#, "3 2 1 0\n"),
	]

	@Test("&?ROUTINE is the routine around it", arguments: RoutineSelfReferenceProgramTests.routineCases)
	func routine(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let blockCases: [PrintedCase] = [
		PrintedCase(#"my &fact = -> $n { $n > 1 ?? $n * &?BLOCK($n - 1) !! 1 }; say fact(5)"#, "120\n"),
		PrintedCase(#"say (-> $n { $n ?? &?BLOCK($n - 1) + 1 !! 0 })(4)"#, "4\n"),
		PrintedCase(#"sub f { &?BLOCK.^name }; say f"#, "Sub\n"),
	]

	@Test("&?BLOCK is the block around it", arguments: RoutineSelfReferenceProgramTests.blockCases)
	func block(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let recursionCases: [PrintedCase] = [
		PrintedCase(#"sub fib($n) { $n < 2 ?? $n !! fib($n - 1) + fib($n - 2) }; say fib(15)"#, "610\n"),
		PrintedCase(#"sub odd($n) { $n == 0 ?? False !! even($n - 1) }; sub even($n) { $n == 0 ?? True !! odd($n - 1) }; say odd(9)"#, "True\n"),
		PrintedCase(#"sub deep($n) { $n == 0 ?? 0 !! 1 + deep($n - 1) }; say deep(5000)"#, "5000\n"),
		PrintedCase(#"multi len([]) { 0 }; multi len([$h, *@t]) { 1 + len(@t) }; say len([1, 2, 3])"#, "3\n"),
		PrintedCase(#"sub walk($d) { my $local = $d; if $d < 3 { walk($d + 1) }; print "$local " }; walk(0); say ''"#, "3 2 1 0 \n"),
	]

	@Test("recursion keeps the variables of every call", arguments: RoutineSelfReferenceProgramTests.recursionCases)
	func recursion(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let lexicalCases: [PrintedCase] = [
		PrintedCase(#"sub f { sub g { "g" }; g }; say f"#, "g\n"),
		PrintedCase(#"sub f { "outer" }; { sub f { "inner" }; say f }; say f"#, "inner\nouter\n"),
		PrintedCase(#"{ say g(); sub g { "hoisted" } }"#, "hoisted\n"),
		PrintedCase(#"my $n = 1; sub f { $n }; $n = 2; say f"#, "2\n"),
		PrintedCase(#"sub mk($n) { my sub g { $n }; &g }; my &a = mk(1); my &b = mk(2); say a(), " ", b()"#, "1 2\n"),
		PrintedCase(#"{ our Str sub ourStr() { 'string' }; say ourStr() }; { our &ourStr; say ourStr() }"#, "string\nstring\n"),
		PrintedCase(#"{ our sub ourInt() { 55 } }; { our &ourInt; say ourInt() }"#, "55\n"),
		PrintedCase(#"{ my Int sub n() { 55 }; say n() }"#, "55\n"),
	]

	@Test("lexical routines are seen in their block", arguments: RoutineSelfReferenceProgramTests.lexicalCases)
	func lexical(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; { my sub g { } }; g()"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"say 'x'; &?ROUTINE"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"say 'x'; class Z { &?ROUTINE }"#, "X::Undeclared::Symbols", nil),
	]

	@Test("a lexical routine outside its block and &?ROUTINE outside a routine", arguments: RoutineSelfReferenceProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
