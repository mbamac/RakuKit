// `.wrap`, `.unwrap`, `.restore` and `is-wrapped`: the order of wrappers, what
// a wrapper sees, multis and methods, built-in routines, wrapping while the
// routine runs, and `temp`.
//
// Expected values come from running the language; where `temp` of a wrapping
// is refused, a built-in routine takes a wrapper on direct calls and a wrapper
// of a method reached by `callsame` can use `callwith`, the program follows
// its own rule.

import RakuKit
import Testing

@Suite("Programs: wrapping routines")
struct WrapProgramTests {
	static let orderCases: [PrintedCase] = [
		PrintedCase(#"sub f($x) { "f$x" }; &f.wrap({ "w" ~ callsame }); say f(1)"#, "wf1\n"),
		PrintedCase(#"sub f { "f" }; my $a = &f.wrap({ "a" ~ callsame }); my $b = &f.wrap({ "b" ~ callsame }); my $c = &f.wrap({ "c" ~ callsame }); my @r = f; $b.restore; @r.push(f); &f.unwrap($c); @r.push(f); $a.restore; @r.push(f); say @r, " ", &f.is-wrapped"#, "[cbaf caf af f] False\n"),
		PrintedCase(#"sub f { "f" }; my $a = &f.wrap({ "a" ~ callsame }); say $a.restore, " ", $a.restore"#, "True False\n"),
		PrintedCase(#"sub f { "f" }; my $a = &f.wrap({ "a" ~ callsame }); $a.restore; &f.wrap({ "b" ~ callsame }); say f"#, "bf\n"),
		PrintedCase(#"sub f { "f" }; my &w = { "a" ~ callsame }; my $a = &f.wrap(&w); my $b = &f.wrap(&w); my @r = f; $b.restore; @r.push: f; $b.restore; @r.push: f; say @r, " ", $a.restore"#, "[aaf af f] False\n"),
		// `unwrap` takes off the wrapper of the handle, whatever it is called on.
		PrintedCase(#"sub f { "f" }; sub g { "g" }; my $a = &f.wrap({ "a" ~ callsame }); &g.wrap({ "b" ~ callsame }); &g.unwrap($a); say f, " ", g"#, "f bg\n"),
		PrintedCase(#"sub f { "f" }; say &f.is-wrapped; &f.wrap({ "w" }); say &f.is-wrapped"#, "False\nTrue\n"),
		PrintedCase(#"sub f($x) { "f$x" }; &f.wrap({ "w" ~ callsame }); say &f.name, " ", &f.signature.raku, " ", &f.arity"#, "f :($x) 1\n"),
		PrintedCase(#"sub f($x) { "f$x" }; my $h = &f.wrap({ "w" ~ callsame }); say $h.^name, " ", $h.defined"#, "Routine::WrapHandle True\n"),
		PrintedCase(#"use soft; sub f($x) { "f$x" }; &f.wrap({ "w" ~ callsame }); say f(1)"#, "wf1\n"),
		PrintedCase(#"no soft; sub f($x) { "f$x" }; &f.wrap({ "w" ~ callsame }); say f(1)"#, "wf1\n"),
	]

	@Test("wrappers stack and come off from any place", arguments: WrapProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let identityCases: [PrintedCase] = [
		PrintedCase(#"sub f($x) { "f$x" }; my $g = &f; &f.wrap({ "w" ~ callsame }); say $g(1), " ", $g === &f"#, "wf1 True\n"),
		PrintedCase(#"sub f($x) { "f$x" }; my &g = &f.clone; &f.wrap({ "w" ~ callsame }); say g(1), " ", f(1)"#, "f1 wf1\n"),
		PrintedCase(#"sub f($x) { "f$x" }; &f.wrap({ "w" ~ callsame }); say (1, 2).map(&f).join(" ")"#, "wf1 wf2\n"),
		PrintedCase(#"sub mk($n) { sub g { "g$n" } }; my &a = mk(1); my &b = mk(2); &a.wrap({ "w" ~ callsame }); say a(), " ", b()"#, "wg1 g2\n"),
		PrintedCase(#"sub f { "f" }; sub g { f }; &f.wrap({ "w" ~ callsame }); say g"#, "wf\n"),
		PrintedCase(#"sub f { "f" }; { &f.wrap({ "w" ~ callsame }) }; say f"#, "wf\n"),
		PrintedCase(#"sub f { "f" }; my @r; { my $h = &f.wrap({ "w" }); LEAVE $h.restore; @r.push: f }; @r.push: f; say @r"#, "[w f]\n"),
	]

	@Test("every reference to the routine sees the wrapper", arguments: WrapProgramTests.identityCases)
	func identity(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let wrapperCases: [PrintedCase] = [
		PrintedCase(#"sub f($x) { "f$x" }; &f.wrap(-> $y { "w$y" ~ callwith($y + 1) }); say f(1)"#, "w1f2\n"),
		PrintedCase(#"sub f($x) { "f$x" }; &f.wrap(-> |c { "w{c.raku}" ~ callwith(|c) }); say f(1)"#, "w\\(1)f1\n"),
		PrintedCase(#"sub f($x) { "f$x" }; &f.wrap(sub ($y) { nextsame; 5 }); say f(1)"#, "f1\n"),
		PrintedCase(#"sub f($x) { "f$x" }; &f.wrap(-> $y { callsame; 5 }); say f(1)"#, "5\n"),
		PrintedCase(#"sub f($x) { "f$x" }; &f.wrap(-> $y { my &n = nextcallee; n(7) ~ n(8) }); say f(1)"#, "f7f8\n"),
		PrintedCase(#"sub f($x) { "f$x" }; &f.wrap({ $_ }); say f(1)"#, "1\n"),
		PrintedCase(#"sub f($x) { callsame().raku }; &f.wrap(-> $y { callsame }); say f(1)"#, "Nil\n"),
		PrintedCase(#"sub f($x) { return "f$x" }; &f.wrap(-> $y { "w" ~ callsame }); say f(1)"#, "wf1\n"),
		PrintedCase(#"sub f(--> Int) { 3 }; &f.wrap(-> { "str" }); say f"#, "str\n"),
		PrintedCase(#"sub f($x) { "f$x" }; &f.wrap(*.succ); say f(1)"#, "2\n"),
		PrintedCase(#"sub f($x) { "f$x" }; my method m($x:) { "m" ~ callsame }; &f.wrap(&m); say f(1)"#, "mf1\n"),
		PrintedCase(#"sub f($x) { "f$x" }; &f.wrap(-> $x { "a$x" ~ callwith($x + 1) }); &f.wrap(-> $x { "b$x" ~ callwith($x + 1) }); say f(1)"#, "b1a2f3\n"),
		PrintedCase(#"sub f($x) { "f$x" }; &f.wrap(-> $x { "a$x" ~ callsame() }); &f.wrap(-> $x { "b$x" ~ callwith($x + 1) }); say f(1)"#, "b1a2f2\n"),
	]

	@Test("what a wrapper is given and passes on", arguments: WrapProgramTests.wrapperCases)
	func wrapper(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let containerCases: [PrintedCase] = [
		PrintedCase(#"my $v = 1; sub f is rw { $v }; &f.wrap(-> { callsame }); f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f { $v }; &f.wrap(sub () is rw { $v }); f() = 5; say $v"#, "5\n"),
	]

	@Test("the outer layer decides about the container", arguments: WrapProgramTests.containerCases)
	func containers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let multiCases: [PrintedCase] = [
		PrintedCase(#"multi f(Int $x) { "int$x" }; multi f($x) { "any$x" }; &f.wrap(-> $x { "w" ~ callsame }); say f(1), " ", f("a"), " ", &f.candidates.elems"#, "wint1 wanya 2\n"),
		PrintedCase(#"multi f(Int $x) { "int$x" ~ callsame }; multi f($x) { "any$x" }; &f.candidates[0].wrap(-> $x { "w" ~ callwith($x + 1) }); say f(1), " ", f("a")"#, "wint2any2 anya\n"),
		PrintedCase(#"multi f(Int $x) { "int$x" ~ callsame }; multi f($x) { "any$x" }; &f.candidates[1].wrap(-> $x { "w" ~ callsame }); say f(1), " ", f("a")"#, "int1wany1 wanya\n"),
		// The wrapper of a candidate works after the choice was already made once.
		PrintedCase(#"multi f(Int $x) { "int$x" }; multi f($x) { "any$x" }; my @r = f(1); my $h = &f.candidates[0].wrap(-> $x { "w" ~ callsame }); @r.push: f(1); $h.restore; @r.push: f(1); say @r"#, "[int1 wint1 int1]\n"),
		PrintedCase(#"multi f(Int $x) { "int$x" }; &f.wrap(-> $x { "w" ~ callsame }); multi f(Str $x) { "str" }; say f(1), " ", f("a")"#, "wint1 wstr\n"),
		PrintedCase(#"multi f(Int $x) { "int$x" }; multi f($x) { "any$x" }; &f.candidates[0].wrap(-> $x { my $a = callsame; my $b = callsame; my $c = callsame; "$a $b {$c.raku}" }); say f(1)"#, "int1 any1 Any\n"),
		PrintedCase(#"multi f(Int $x) { samewith("s") }; multi f(Str $x) { "str" }; &f.wrap(-> $x { "w" ~ callsame }); say f(1)"#, "wwstr\n"),
		PrintedCase(#"multi w(Int $x) { "wi" ~ callsame }; multi w($x) { "wa" ~ callsame }; sub f($x) { "f$x" }; &f.wrap(&w); say f(1), " ", f("a")"#, "wiwaf1 wafa\n"),
	]

	@Test("wrapping a proto or a candidate", arguments: WrapProgramTests.multiCases)
	func multis(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let methodCases: [PrintedCase] = [
		PrintedCase(#"class A { method m($x) { "A$x" } }; class B is A { method m($x) { "B" ~ callsame } }; B.^lookup("m").wrap(-> $s, $x { "w" ~ callsame }); say B.m(1), " ", A.m(1)"#, "wBA1 A1\n"),
		PrintedCase(#"class A { method m($x) { "A$x" } }; class B is A { }; B.^find_method("m").wrap(method ($x) { "w" ~ self.^name ~ callwith(self, $x + 1) }); say B.m(1), " ", A.m(1)"#, "wBA2 wAA2\n"),
		PrintedCase(#"class A { has $.x = 3 }; A.^lookup("x").wrap(-> $s { "w" ~ callsame }); say A.new.x, " ", A.new.raku"#, "w3 A.new(x => 3)\n"),
		PrintedCase(#"class A { method m($x) { "A$x" } }; class B is A { method m($x) { "B$x" ~ (callsame() // "nil") } }; B.^lookup("m").wrap(-> $s, $x { "w$x" ~ (callwith($s, 5) // "nil") }); say B.m(1)"#, "w1B5A5\n"),
		PrintedCase(#"class A { method m($x) { "A$x" } }; class B is A { method m($x) { "B$x" ~ (callsame() // "nil") } }; B.^lookup("m").wrap(-> $s, $x { lastcall; "w" ~ (callsame() // "nil") }); say B.m(1)"#, "wnil\n"),
		PrintedCase(#"class A { method m { "A" ~ (callsame() // "nil") } }; class B is A { method m { "B" ~ (callsame() // "nil") } }; A.^lookup("m").wrap(-> $s { "w" ~ (callsame() // "nil") }); say B.m"#, "BwAnil\n"),
		// The wrapper of a method reached by callsame can change the arguments.
		PrintedCase(#"class A { method m($x) { "A$x" } }; class B is A { method m($x) { "B" ~ callsame } }; A.^lookup("m").wrap(-> $s, $x { "w" ~ callwith($s, $x + 1) }); say B.m(1), " ", A.m(1)"#, "BwA2 wA2\n"),
	]

	@Test("wrapping a method", arguments: WrapProgramTests.methodCases)
	func methods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let privateMethodCases: [PrintedCase] = [
		PrintedCase(#"class A { method !p { "p" }; method m { self!p } }; A.^find_private_method("p").wrap(-> $s { "w" ~ callsame }); say A.m"#, "wp\n")
	]

	@Test("wrapping a private method", arguments: WrapProgramTests.privateMethodCases)
	func privateMethod(_ testCase: PrintedCase) {
		withKnownIssue("private methods come with the stage of methods (35)") {
			try expectListProgram(testCase)
		}
	}

	static let builtinCases: [PrintedCase] = [
		PrintedCase(#"my $h = &uc.wrap(-> |c { "w" ~ callsame }); say uc("a"); $h.restore; say uc("a")"#, "wA\nA\n"),
		PrintedCase(#"my $h = &abs.wrap(-> |c { "w" ~ callsame }); say abs(-1); $h.restore; say abs(-1)"#, "w1\n1\n"),
		PrintedCase(#"my $h = Int.^lookup("is-prime").wrap(-> | { "w" ~ callsame }); say 7.is-prime; $h.restore; say 7.is-prime"#, "wTrue\nTrue\n"),
	]

	@Test("wrapping a built-in routine", arguments: WrapProgramTests.builtinCases)
	func builtins(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let runningCases: [PrintedCase] = [
		PrintedCase(#"my $h; sub f($x) { if $x { $h = &f.wrap(-> $y { "w" ~ callsame }); "in " ~ f(0) } else { "f0" } }; say f(1); say f(0)"#, "in wf0\nwf0\n"),
		PrintedCase(#"my $h; sub f { "f" }; $h = &f.wrap({ $h.restore; "w" ~ callsame }); say f; say f"#, "wf\nf\n"),
		PrintedCase(#"my $h; my $k; sub f { "f" }; $h = &f.wrap({ "a" ~ callsame }); $k = &f.wrap({ $h.restore; "b" ~ callsame }); say f; say f"#, "baf\nbf\n"),
		PrintedCase(#"sub f { "f" }; &f.wrap({ &f.wrap({ "n" ~ callsame }); "w" ~ callsame }); say f; say f"#, "wf\nnwf\n"),
		PrintedCase(#"sub f($n) { $n ?? "f$n " ~ f($n - 1) !! "end" }; &f.wrap(-> $n { "w" ~ callsame }); say f(2)"#, "wf2 wf1 wend\n"),
		// Many wrappings and unwrappings, so that collections run in between.
		PrintedCase(#"sub f($x) { "f$x" }; my $out = 0; for ^200 { my $i = $_; my $h = &f.wrap(-> $y { "w$i" ~ callsame }); $out++ if f(1) eq "w{$i}f1"; $h.restore }; say $out, " ", &f.is-wrapped"#, "200 False\n"),
	]

	@Test("a call keeps the wrappers it started with", arguments: WrapProgramTests.runningCases)
	func running(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let tempCases: [PrintedCase] = [
		PrintedCase(#"sub f { "f" }; try { temp &f.wrap({ "w" }) }; say $!.^name; say f()"#, "X::Localizer::NoContainer\nw\n"),
	]

	@Test("temp of a wrapping is refused and the wrapper stays", arguments: WrapProgramTests.tempCases)
	func temporary(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"sub f { "f" }; my $a = &f.wrap({ "a" ~ callsame }); &f.unwrap($a); &f.unwrap($a)"#, "X::Routine::Unwrap", "Cannot unwrap routine: invalid wrap handle"),
		RaisedCase(#"sub f { "f" }; my $a = &f.wrap({ "a" ~ callsame }); &f.unwrap(5)"#, "X::Routine::Unwrap", "Cannot unwrap routine: invalid wrap handle"),
		RaisedCase(#"sub f { "f" }; &f.unwrap(5)"#, "X::Routine::Unwrap", nil),
		RaisedCase(#"sub f { "f" }; &f.wrap(5)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '&wrapper'; expected Callable but got Int (5)"),
		RaisedCase(#"my &b = -> $x { "b" }; &b.wrap({ "w" })"#, "X::Method::NotFound", nil),
		RaisedCase(#"sub f($x) { "f$x" }; &f.wrap(-> { "w" }); f(1)"#, "X::AdHoc", "Too many positionals passed; expected 0 arguments but got 1"),
		RaisedCase(#"my $v = 1; sub f is rw { $v }; &f.wrap(sub { callsame }); f() = 5"#, "X::Assignment::RO", nil),
		RaisedCase(#"my $v = 1; sub f() is rw { $v }; &f.wrap(sub () { $v }); f() = 5"#, "X::Assignment::RO", nil),
	]

	@Test("wrappings that fail", arguments: WrapProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
