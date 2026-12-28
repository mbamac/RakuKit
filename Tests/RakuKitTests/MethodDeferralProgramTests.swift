// The order in which a method defers: wrappers, then the candidates of a multi,
// then mixins, the class and the rest of the MRO; `lastcall`, and what stands
// outside the chain.
//
// Expected values come from running the language; every program records the
// methods it ran in `@l`.

import RakuKit
import Testing

@Suite("Programs: the order of deferral of methods")
struct MethodDeferralProgramTests {
	static let orderCases: [PrintedCase] = [
		PrintedCase(#"my @l; class A { method m { @l.push("A") } }; class B is A { method m { @l.push("B"); callsame } }; role R { method m { @l.push("R"); callsame } }; class C is B does R { }; (C.new but role { method m { @l.push("X"); callsame } }).m; say @l"#, "[X R B A]\n"),
		PrintedCase(#"my @l; class A { method m { @l.push("A") } }; class B is A { method m { @l.push("B"); callsame } }; class C is B { method m { @l.push("C"); callsame } }; class D is C { }; D.m; say @l"#, "[C B A]\n"),
		PrintedCase(#"my @l; class A { method m { @l.push("A") } }; role R { method m { @l.push("R"); callsame } }; role Q { method m { @l.push("Q"); callsame } }; my $o = A.new; $o does R; $o does Q; $o.m; say @l"#, "[Q R A]\n"),
		// The method of the class takes the place of the one of the role.
		PrintedCase(#"my @l; class A { method m { @l.push("A"); 1 } }; role R { method m { @l.push("R"); callsame } }; class B is A does R { method m { @l.push("B"); callsame } }; say B.m; say @l"#, "1\n[B A]\n"),
		PrintedCase(#"my @l; class A { method m { @l.push("A"); 1 } }; role R { method m { @l.push("R"); callsame } }; class B is A does R { method m { @l.push("B"); self.R::m } }; say B.m.raku; say @l"#, "Nil\n[B R]\n"),
		PrintedCase(#"my @l; class A { multi method m(Int) { @l.push("Ai") }; multi method m($) { @l.push("Aa") } }; class B is A { multi method m(Int) { @l.push("Bi"); callsame }; multi method m($) { @l.push("Ba"); callsame } }; B.m(1); say @l"#, "[Bi Ai]\n"),
		PrintedCase(#"my @l; role R { multi method m(Int) { @l.push("Ri"); callsame } }; class A does R { multi method m($) { @l.push("Aa"); callsame } }; A.m(1); say @l"#, "[Ri Aa]\n"),
		// A candidate of the class replaces the one of the role with its signature.
		PrintedCase(#"my @l; role R { multi method m(Int) { @l.push("Ri"); callsame } }; class A does R { multi method m(Int) { @l.push("Ai"); callsame } }; A.m(1); say @l"#, "[Ai]\n"),
		PrintedCase(#"my @l; role R { multi method m(Int) { @l.push("Ri"); callsame } }; class A { multi method m($) { @l.push("Aa") } }; (A.new but R).m(1); say @l"#, "[Ri Aa]\n"),
		PrintedCase(#"class A { multi method m(Int) { "Ai " ~ callsame.raku }; multi method m(Any) { "Aa" } }; my $o = A.new but role { multi method m(Int) { "Ri " ~ callsame } }; say $o.m(1)"#, "Ri Ai \"Aa\"\n"),
		PrintedCase(#"my @l; class A { multi method m(1) { @l.push("one"); callsame }; multi method m(Int) { @l.push("int"); callsame }; multi method m($) { @l.push("any"); callsame } }; A.m(1); A.m(2); say @l"#, "[one int any int any]\n"),
		PrintedCase(#"my @l; class A { method m($x) { @l.push("A$x"); 7 } }; class B is A { multi method m(Int $x) { @l.push("Bi$x"); callwith($x + 1) }; multi method m($x) { @l.push("Ba$x"); callwith($x + 1) } }; say B.m(1); say @l"#, "7\n[Bi1 Ba2 A3]\n"),
		PrintedCase(#"class A { method m { "A" } }; class B is A { } ; class C is A { }; role R { method m { "R" ~ callsame } }; class D is A does R { }; say D.m, " ", B.m"#, "RA A\n"),
		PrintedCase(#"role R { method m { "R" } }; class A { method m { "A" } }; class B is A does R { }; say B.m, " ", B.A::m"#, "R A\n"),
	]

	@Test("callsame takes the next method of one list", arguments: MethodDeferralProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let wrapCases: [PrintedCase] = [
		PrintedCase(#"my @l; class A { method m { @l.push("A") } }; class B is A { method m { @l.push("B"); callsame } }; my $h = B.^find_method("m").wrap(-> |c { @l.push("W"); callsame }); my $g = A.^find_method("m").wrap(-> |c { @l.push("V"); callsame }); B.m; $h.restore; @l.push("|"); B.m; $g.restore; @l.push("|"); B.m; say @l.join(" ")"#, "W B V A | B V A | B A\n"),
		PrintedCase(#"my @l; class A { method m { @l.push("A") } }; class B is A { method m { @l.push("B"); callsame } }; my $h = B.^find_method("m").wrap(-> |c { @l.push("W"); callsame }); B.m; B.^find_method("m").unwrap($h); @l.push("|"); B.m; say @l.join(" ")"#, "W B A | B A\n"),
		PrintedCase(#"my @l; class A { method m { @l.push("A") } }; my $w = A.new but role { method m { @l.push("X"); callsame } }; $w.m; my $h = $w.^find_method("m").wrap(-> |c { @l.push("W"); callsame }); @l.push("|"); $w.m; $h.restore; @l.push("|"); $w.m; say @l.join(" ")"#, "X A | W X A | X A\n"),
		PrintedCase(#"my @l; class A { multi method m(Int) { @l.push("Ai"); callsame }; multi method m($) { @l.push("Aa"); callsame } }; my $h = A.^find_method("m").wrap(-> |c { @l.push("W"); callsame }); A.m(1); $h.restore; @l.push("|"); A.m(1); say @l.join(" ")"#, "W Ai Aa | Ai Aa\n"),
		PrintedCase(#"my @l; class A { multi method m(Int) { @l.push("Ai"); callsame }; multi method m($) { @l.push("Aa"); callsame } }; my $h = A.^find_method("m").candidates[0].wrap(-> |c { @l.push("W"); callsame }); A.m(1); $h.restore; @l.push("|"); A.m(1); say @l.join(" ")"#, "W Ai Aa | Ai Aa\n"),
		PrintedCase(#"my @l; class A { method m($) { @l.push("A") } }; class B is A { multi method m(Int) { @l.push("Bi"); callsame }; multi method m($) { @l.push("Ba"); callsame } }; my $h = B.^find_method("m").wrap(-> |c { @l.push("W"); callsame }); B.m(1); say @l.join(" ")"#, "W Bi Ba A\n"),
	]

	@Test("wrappers come first, and unwrap takes them away", arguments: MethodDeferralProgramTests.wrapCases)
	func wrappers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let outsideCases: [PrintedCase] = [
		PrintedCase(#"class A { method m { "A" } }; class B is A { submethod m { "B" ~ callsame.raku } }; class C is B { method m { "C" ~ callsame.raku } }; say B.m; say C.m"#, "BNil\nC\"A\"\n"),
		PrintedCase(#"class A { submethod m { "A" } }; class B is A { method m { "B" ~ callsame.raku } }; say B.m"#, "BNil\n"),
		PrintedCase(#"class A { method m { "A" } }; my $o = A.new but role { submethod m { "S" ~ callsame.raku } }; say $o.m"#, "SNil\n"),
		PrintedCase(#"class A { method !p { callsame.raku }; method t { self!p } }; say A.t"#, "Nil\n"),
		PrintedCase(#"class A { has $.v = 5 }; class B is A { method v { "B" ~ callsame } }; say B.new.v, " ", B.new.A::v"#, "B5 5\n"),
		// An accessor replaced by a method of its own class is gone.
		PrintedCase(#"class A { has $.v = 5; method v { "own " ~ callsame.raku } }; say A.new.v"#, "own Nil\n"),
		PrintedCase(#"role R { has $.v = 5 }; class A does R { method v { "A" ~ callsame.raku } }; say A.new.v"#, "ANil\n"),
		PrintedCase(#"class A { has $.v is rw = 5 }; class B is A { method v is rw { callsame } }; my $b = B.new; $b.v = 7; say $b.v"#, "7\n"),
		PrintedCase(#"class A { method v { "A" } }; class B is A { has $.v = 5 }; say B.new.v"#, "5\n"),
		PrintedCase(#"class A { has $.v = 5 }; my $o = A.new but role { method v { "R" ~ callsame } }; say $o.v"#, "R5\n"),
		PrintedCase(#"class A { has $.v = 5 }; A.^find_method("v").wrap(-> |c { callsame() + 1 }); say A.new.v"#, "6\n"),
		PrintedCase(#"my @l; class A { method new(|c) { @l.push("new"); callsame }; submethod TWEAK { @l.push("tweak"); @l.push(callsame.raku) } }; A.new; say @l"#, "[new tweak Nil]\n"),
		PrintedCase(#"class A { has $.x; method new($x) { nextwith(:$x) } }; class B is A { }; say B.new(5).x, " ", B.new(5).^name"#, "5 B\n"),
	]

	@Test("submethods, private methods and accessors in the chain", arguments: MethodDeferralProgramTests.outsideCases)
	func outside(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nextcalleeCases: [PrintedCase] = [
		PrintedCase(#"my @l; class A { method m($x) { @l.push("A$x") } }; class B is A { method m($x) { @l.push("B$x"); my &n = nextcallee; n(self, 5); n(self, 6); 1 } }; say B.m(1); say @l"#, "1\n[B1 A5 A6]\n"),
		PrintedCase(#"class A { method m { 1 } }; class B is A { method m { my &n = nextcallee; say &n.^name, " ", &n.name, " ", n(self) } }; B.m"#, "Method m 1\n"),
		PrintedCase(#"class A { method m { nextcallee.raku } }; say A.m"#, "Nil\n"),
		// A multi method of the parent does not see the candidates of the child.
		PrintedCase(#"class A { multi method m(Int $x) { samewith("s$x") }; multi method m(Str $x) { "A$x" } }; class B is A { multi method m(Str $x) { "B$x" } }; say B.m(1)"#, "As1\n"),
	]

	@Test("nextcallee and samewith in methods", arguments: MethodDeferralProgramTests.nextcalleeCases)
	func nextcallee(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let lastcallCases: [PrintedCase] = [
		PrintedCase(#"my @l; class A { method m { @l.push("A"); 1 } }; class B is A { method m { @l.push("B"); lastcall; callsame } }; say B.m.raku; say @l"#, "Nil\n[B]\n"),
		PrintedCase(#"my @l; class A { method m { @l.push("A"); 1 } }; class B is A { method m { @l.push("B"); lastcall; nextsame; @l.push("no") } }; say B.m.raku; say @l"#, "Nil\n[B]\n"),
		PrintedCase(#"class A { method m { 1 } }; class B is A { method m { lastcall; callwith().raku } }; say B.m"#, "Nil\n"),
		PrintedCase(#"class A { method m { 1 } }; class B is A { method m { lastcall; nextcallee.raku } }; say B.m"#, "Nil\n"),
		// `lastcall` answers True and does not end the method.
		PrintedCase(#"class A { method m { 1 } }; class B is A { method m { lastcall } }; say B.m"#, "True\n"),
		PrintedCase(#"my @l; class F { multi method d($) { @l.push("foo") } }; class B is F { multi method d($) { @l.push("bar"); lastcall; callsame; @l.push("ret1"); 1 }; multi method d(Int) { @l.push("barint"); callsame; @l.push("ret2"); 2 } }; say B.d(""), " ", B.d(5); say @l"#, "1 2\n[bar ret1 barint bar ret1 ret2]\n"),
		PrintedCase(#"my @l; class F { multi method d($) { @l.push("foo") } }; class B is F { multi method d($) { @l.push("baz"); nextsame }; multi method d(Int) { @l.push("bazint"); if 1 { lastcall }; nextsame; @l.push("no") } }; B.d(""); say B.d(5).raku; say @l"#, "Nil\n[baz foo bazint]\n"),
		PrintedCase(#"my @l; class A { method m { @l.push("A"); 1 } }; class B is A { method m { @l.push("B"); my $r = callsame; lastcall; say $r, " ", callsame.raku } }; B.m; say @l"#, "1 Nil\n[B A]\n"),
		PrintedCase(#"my @l; class A { method m { @l.push("A"); 1 } }; class B is A { method m { @l.push("B"); sub f { lastcall }; f(); callsame } }; say B.m.raku; say @l"#, "Nil\n[B]\n"),
		// It does not reach a method that called this one.
		PrintedCase(#"my @l; class A { method m { @l.push("A"); 1 } }; class B is A { method m { @l.push("B"); self.o; callsame }; method o { lastcall } }; say B.m; say @l"#, "1\n[B A]\n"),
		PrintedCase(#"my @l; sub f { @l.push("f"); 1 }; &f.wrap({ @l.push("w"); lastcall; callsame }); say f().raku; say @l"#, "Nil\n[w]\n"),
	]

	@Test("lastcall cuts the rest of the list", arguments: MethodDeferralProgramTests.lastcallCases)
	func lastcall(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let endCases: [PrintedCase] = [
		// `callsame` gives Nil and goes on; `nextsame` ends the method with it.
		PrintedCase(#"my @l; class A { method cw($a) { my \r = callwith(42); @l.push("cw"); r }; method cs($a) { my \r = callsame(); @l.push("cs"); r }; method nw($a) { my \r = nextwith(42); @l.push("nw"); r }; method ns($a) { my \r = nextsame(); @l.push("ns"); r } }; say A.cw(1).raku, A.cs(1).raku, A.nw(1).raku, A.ns(1).raku; say @l"#, "NilNilNilNil\n[cw cs]\n"),
		PrintedCase(#"class A { method cw($a) { callwith(1, 2, 3, :x) } }; say A.cw(1).raku"#, "Nil\n"),
		PrintedCase(#"class A { method m(--> Int) { callsame } }; say A.m.raku"#, "Nil\n"),
		PrintedCase(#"class A { method m(--> Int) { nextsame } }; say A.m.raku"#, "Nil\n"),
		PrintedCase(#"class A { method m { my @r; @r.push(callsame); @r.push(callsame); @r } }; class B is A { method m { my @r; @r.push(callsame.elems); @r.push(callsame.raku); @r } }; say B.m.raku"#, "[2, \"Nil\"]\n"),
		PrintedCase(#"class A { method m { given 1 { callsame } } }; say A.m.raku"#, "Nil\n"),
		PrintedCase(#"class P { method m { "P" } }; class A is P { method m { given 1 { callsame } } }; say A.m"#, "P\n"),
		PrintedCase(#"class P { method m(:$x) { "P{$x.raku}" } }; class A is P { method m(:$x) { say callsame, " ", callwith(:x(2)).raku } }; A.m(:x(1))"#, "P1 Nil\n"),
	]

	@Test("the end of the list", arguments: MethodDeferralProgramTests.endCases)
	func end(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let dispatcherCases: [PrintedCase] = [
		// The dispatcher of a candidate is its proto.
		PrintedCase(#"class A { multi method m(Int $x) { &?ROUTINE.dispatcher()(self, "s$x") }; multi method m(Str $x) { $x } }; say A.m(3)"#, "s3\n"),
		PrintedCase(#"class A { method m { &?ROUTINE.dispatcher.raku } }; say A.m"#, "Nil\n"),
	]

	@Test("the dispatcher of a method", arguments: MethodDeferralProgramTests.dispatcherCases)
	func dispatcher(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"lastcall"#, "X::NoDispatcher", "lastcall is not in the dynamic scope of a dispatcher"),
		RaisedCase(#"class A { method m($x) { $x > 2 ?? $x !! samewith($x + 1) } }; A.m(1)"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
	]

	@Test("deferral that cannot happen", arguments: MethodDeferralProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
