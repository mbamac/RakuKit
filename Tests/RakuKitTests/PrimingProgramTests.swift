// `.assuming` and priming with `*`: which parameters stay, the signature after
// priming, the containers of the values given, multis, built-in routines and
// the errors raised by `.assuming` or later by the call.
//
// Expected values come from running the language; where a `*` given to a
// slurpy keeps a place, a default is computed from the given value and the
// message of a wrong type starts as that of any binding, the program follows
// its own rule.

import RakuKit
import Testing

@Suite("Programs: priming with assuming")
struct PrimingProgramTests {
	private static let three = #"sub f($a, $b, $c) { "$a $b $c" }; "#

	/// Cases whose programs start with `three`.
	private static func overThree(_ body: String, _ printed: String) -> PrintedCase {
		PrintedCase(three + body, printed)
	}

	private static func raisedOverThree(_ body: String, _ typeName: String, _ message: String?, printed: String = "") -> RaisedCase {
		RaisedCase(three + body, typeName, message, printed: printed)
	}

	static let positionalCases: [PrintedCase] = [
		overThree(#"my &g = &f.assuming(1); say &g.signature.raku, " ", &g.arity, " ", &g.count, " ", g(2, 3), " ", &g.name"#, ":($b, $c) 2 2 1 2 3 assumed.f\n"),
		overThree(#"my &g = &f.assuming(*, 2); say &g.signature.raku, " ", g(1, 3)"#, ":($a, $c) 1 2 3\n"),
		overThree(#"my &g = &f.assuming(*, *, 3); say &g.signature.raku, " ", g(1, 2)"#, ":($a, $b) 1 2 3\n"),
		overThree(#"my &g = &f.assuming; say &g.signature.raku, " ", g(1, 2, 3), " ", &g === &f, " ", &g.name"#, ":($a, $b, $c) 1 2 3 False assumed.f\n"),
		overThree(#"my &g = &f.assuming(*); say &g.signature.raku, " ", g(1, 2, 3)"#, ":($a, $b, $c) 1 2 3\n"),
		overThree(#"my &g = &f.assuming(1).assuming(2); say &g.signature.raku, " ", g(3)"#, ":($c) 1 2 3\n"),
		PrintedCase(#"sub f($a, $b) { "$a.raku() $b" }; my &g = &f.assuming(Nil); say &g.signature.raku, " ", g(2)"#, ":($b) Nil 2\n"),
		PrintedCase(#"sub f($a, $b = 9) { "$a $b" }; my &g = &f.assuming(1); say &g.signature.raku, " ", &g.arity, " ", &g.count, " ", g()"#, ":($b = 9) 0 1 1 9\n"),
		PrintedCase(#"sub f($a, $b = 9) { "$a $b" }; say &f.assuming(*, 2)(1)"#, "1 2\n"),
		PrintedCase(#"sub f(Int $a, Str $b --> Str) { "$a$b" }; my &g = &f.assuming(1); say &g.signature.raku, " ", &g.returns.raku, " ", g("x")"#, ":(Str $b) Mu 1x\n"),
		PrintedCase(#"sub f(Int $a where * > 0, $b) { 1 }; say &f.assuming(1).signature.raku"#, ":($b)\n"),
		PrintedCase(#"sub f($a where { True } = 3, $b where { True } = 4) { 1 }; say &f.assuming(1).signature.raku"#, ":($b where { ... } = 4)\n"),
		PrintedCase(#"sub f($a, $b) is rw { my $x }; say &f.assuming(1).rw"#, "True\n"),
		PrintedCase(#"sub f($a, $b? is copy) { $b = 3; "$a $b" }; say &f.assuming(5).signature.raku"#, ":($b? is copy)\n"),
		PrintedCase(#"sub f($, $b) { $b }; say &f.assuming(*, 1).signature.raku"#, ":($)\n"),
		// A default that uses a given value is computed from it.
		PrintedCase(#"sub f($a, $b = $a + 1) { "$a $b" }; say &f.assuming(5)(); say &f.assuming(*, 7)(1)"#, "5 6\n1 7\n"),
	]

	@Test("a given argument leaves the signature, a star keeps its place", arguments: PrimingProgramTests.positionalCases)
	func positional(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeNameCases: [PrintedCase] = [
		overThree(#"my &g = &f.assuming(1); say &g.^name"#, "Sub\n")
	]

	@Test("the name of the type of primed code", arguments: PrimingProgramTests.typeNameCases)
	func typeName(_ testCase: PrintedCase) {
		withKnownIssue("the name shows the role mixed into primed code") {
			try expectListProgram(testCase)
		}
	}

	static let namedCases: [PrintedCase] = [
		PrintedCase(#"sub f($a, :$b, :$c!) { "$a $b $c" }; say &f.assuming(:b(1)).signature.raku"#, ":($a, :$b = 1, :$c!)\n"),
		PrintedCase(#"sub f($a, :$b, :$c!) { "$a $b $c" }; say &f.assuming(:b(1))(5, :c(2))"#, "5 1 2\n"),
		PrintedCase(#"sub f($a, :$b, :$c!) { "$a $b $c" }; say &f.assuming(:b(1))(5, :c(2), :b(7))"#, "5 7 2\n"),
		PrintedCase(#"sub f($a, :$b, :$c!) { "$a $b.raku() $c" }; my &g = &f.assuming(:c(1)); say &g.signature.raku, " ", g(3)"#, ":($a, :$b, :$c = 1) 3 Any 1\n"),
		PrintedCase(#"sub f(*%h) { %h.raku }; say &f.assuming(:a(1)).signature.raku, " ", &f.assuming(:a(1))(:b(2)), " ", &f.assuming(:a(1))(:a(3))"#, ":(*%h) {:a(1), :b(2)} {:a(3)}\n"),
		PrintedCase(#"sub f(:x(:$y)) { $y }; say &f.assuming(:x(1)).signature.raku, " ", &f.assuming(:x(1))(), " ", &f.assuming(:x(1))(:y(2))"#, ":(:x(:$y) = 1) 1 2\n"),
		PrintedCase(#"sub f(:@a, :%h, :$s) { 1 }; say &f.assuming(:a([1, 2]), :h({ :1b }), :s("t")).signature.raku"#, ":(:@a = [1, 2], :%h = {:b(1)}, :$s = \"t\")\n"),
		PrintedCase(#"sub f(:$a!, *%h) { "$a %h.raku()" }; say &f.assuming(:a(1)).signature.raku, " ", &f.assuming(:a(1))(:z(2))"#, ":(:$a = 1, *%h) 1 {:z(2)}\n"),
	]

	@Test("a given named argument stays as an optional with a default", arguments: PrimingProgramTests.namedCases)
	func named(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let containerCases: [PrintedCase] = [
		PrintedCase(#"my $p = 1; sub f($a, $b) { "$a $b" }; my &g = &f.assuming($p); $p = 9; say g(2)"#, "9 2\n"),
		PrintedCase(#"sub f(@a, $b) { "@a[] $b" }; my @z = 1, 2; my &g = &f.assuming(@z); @z.push(3); say g(4)"#, "1 2 3 4\n"),
		PrintedCase(#"sub f(\a, $b is rw) { a = 5; $b = 6 }; my ($p, $q) = 1, 2; my &g = &f.assuming($p); g($q); say "$p $q""#, "5 6\n"),
		PrintedCase(#"sub f(\a, $b is rw) { a = 5; $b = 6 }; my $p = 1; say &f.assuming($p).signature.raku"#, ":($b is rw)\n"),
		PrintedCase(#"sub f($a is rw) { $a = 5 }; my $p = 1; &f.assuming($p)(); say $p"#, "5\n"),
		PrintedCase(#"my $n = 0; sub f($a) { $a }; my &g = &f.assuming($n++); g(); say $n, " ", g()"#, "1 0\n"),
	]

	@Test("values are computed once and containers stay", arguments: PrimingProgramTests.containerCases)
	func containers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let slurpyCases: [PrintedCase] = [
		PrintedCase(#"sub f($a, *@r) { "$a|@r.raku()" }; my &g = &f.assuming(1, 2); say &g.signature.raku, " ", g(3, 4)"#, ":(*@r) 1|[2, 3, 4]\n"),
		PrintedCase(#"sub f(*@r) { @r.raku }; say &f.assuming(1, 2)(3)"#, "[1, 2, 3]\n"),
		// A star given to a slurpy keeps a place for an argument of the call.
		PrintedCase(#"sub f(*@r) { @r.raku }; say &f.assuming(1, *, 3)(2, 4); say &f.assuming(*, 2)(1)"#, "[1, 2, 3, 4]\n[1, 2]\n"),
		PrintedCase(#"sub f(|c) { c.raku }; my &g = &f.assuming(1, :x); say &g.signature.raku, " ", g(2, :y)"#, ":(|c) \\(1, 2, :x, :y)\n"),
		PrintedCase(#"sub f(|c ($a, $b?)) { "$a.raku() $b.raku()" }; say &f.assuming(1)(2)"#, "1 2\n"),
	]

	@Test("slurpy and capture parameters take the given values first", arguments: PrimingProgramTests.slurpyCases)
	func slurpy(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let kindCases: [PrintedCase] = [
		PrintedCase(#"say { $^a + $^b }.assuming(1)(2), " ", { $^a + $^b }.assuming(1).signature.raku"#, "3 :($b)\n"),
		PrintedCase(#"say (-> $x, $y { $x - $y }).assuming(*, 1)(5)"#, "4\n"),
		PrintedCase(#"class A { method m($x) { "$x" } }; say A.^lookup("m").assuming(*, 5)(A)"#, "5\n"),
		PrintedCase(#"my &g = &sprintf.assuming("%s-%s"); say g("a", "b")"#, "a-b\n"),
		PrintedCase(#"my &g = &substr.assuming("abcdef"); say g(1, 2)"#, "bc\n"),
		PrintedCase(#"my &g = &atan2.assuming(1e0); say g(1e0).raku"#, "0.7853981633974483e0\n"),
		PrintedCase(#"my &inc = &infix:<+>.assuming(1); say inc(2)"#, "3\n"),
		PrintedCase(#"sub f($a, $b) { "$a $b" }; my &g = &f.assuming(1); &f.wrap(-> |c { "w" ~ callsame }); say g(2)"#, "w1 2\n"),
		PrintedCase(#"sub f($a) { &?ROUTINE.name }; say &f.assuming(1)()"#, "f\n"),
		PrintedCase(#"sub f(::T $a, T $b) { T.^name }; say &f.assuming(1).signature.raku, " ", &f.assuming(1)(2)"#, ":(Int $b) Int\n"),
		PrintedCase(#"sub f(::T $a, T $b) { T.^name }; say &f.assuming(*, 1)(2)"#, "Int\n"),
	]

	@Test("blocks, methods, operators and built-in routines can be primed", arguments: PrimingProgramTests.kindCases)
	func kinds(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let multiCases: [PrintedCase] = [
		PrintedCase(#"multi f(Int $a, Int $b) { "ii" }; multi f(Int $a, Str $b) { "is" }; my &g = &f.assuming(1); say g(2), " ", g("x")"#, "ii is\n"),
		PrintedCase(#"multi f(Int $a, Int $b) { "$a$b" }; my &g = &f.assuming(*, 1); say g(2)"#, "21\n"),
		PrintedCase(#"proto f($x, $y) {*}; multi f($x, $y) { "$x $y" }; my &g = &f.assuming(1); say &g.signature.raku, " ", g(2)"#, ":($y) 1 2\n"),
		PrintedCase(#"multi f(Int $a) { 1 }; multi f(Int $a, $b) { 2 }; my &g = &f.assuming(1); say &g.signature.raku, " ", &g.arity, " ", &g.count"#, ":(|) 0 Inf\n"),
	]

	@Test("priming a multi chooses the candidate at the call", arguments: PrimingProgramTests.multiCases)
	func multi(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// Errors found by `.assuming` itself.
	static let atPrimingCases: [RaisedCase] = [
		RaisedCase(#"sub f($a) { 1 }; my $g = &f.assuming(1, 2); say 'no'"#, "X::AdHoc", "Too many positionals"),
		RaisedCase(#"sub f($a) { 1 }; my $g = &f.assuming(:a); say 'no'"#, "X::AdHoc", "Unexpected a"),
		RaisedCase(#"sub f(Str $a) { 1 }; my $g = &f.assuming(1); say 'no'"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"sub f(Str $a, $b) { 1 }; &f.assuming(1)"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"sub f(Int(Str) $a) { 1 }; &f.assuming(1.1)"#, "X::TypeCheck::Binding::Parameter", nil),
	]

	@Test("a wrong argument of assuming fails at once", arguments: PrimingProgramTests.atPrimingCases)
	func atPriming(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	@Test("the message of a wrong type starts as that of any binding")
	func wrongTypeMessage() throws {
		let host = try CollectedInterpreter()
		let result = host.run(#"sub f(Str $a) { 1 }; &f.assuming(1)"#)
		#expect(result.error?.message.hasPrefix("Type check failed in binding to parameter '$a'") == true, "\(String(describing: result.error))")
	}

	// Errors found only when the primed code is called.
	static let atCallCases: [RaisedCase] = [
		RaisedCase(#"sub f(Int $a where * > 5) { 1 }; my &g = &f.assuming(1); say 'x'; g()"#, "X::TypeCheck::Binding::Parameter", nil, printed: "x\n"),
		raisedOverThree(#"my &g = &f.assuming(1); say 'x'; g(2)"#, "X::AdHoc", nil, printed: "x\n"),
		raisedOverThree(#"my &g = &f.assuming(1); g(2, 3, 4)"#, "X::AdHoc", nil),
		RaisedCase(#"multi f(Int $a, Int $b) { }; my &g = &f.assuming(1); my $v = "s"; g($v)"#, "X::Multi::NoMatch", nil),
	]

	@Test("a condition or a count that fails does so at the call", arguments: PrimingProgramTests.atCallCases)
	func atCall(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
