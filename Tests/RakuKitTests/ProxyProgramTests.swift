// `Proxy`: `FETCH` and `STORE`, the value of an assignment, binding and
// passing, `.VAR`, a subclass with attributes and the sets whose elements are
// proxies. How often `FETCH` runs is not part of any test.
//
// Expected values come from running the language; where a read gives the
// current value of the source and a subclass has the defaults of its
// attributes, the program follows its own rule.

import Foundation
import RakuKit
import Testing

@Suite("Programs: Proxy")
struct ProxyProgramTests {
	/// A sub `mk` that returns a new Proxy over `$v`, counting stores in `$s`.
	private static let make = #"my $v = 3; my $s = 0; sub mk is raw { Proxy.new(FETCH => method { $v }, STORE => method ($n) { $s++; $v = $n }) }; "#

	/// A case whose program starts with `make`.
	private static func overProxy(_ body: String, _ printed: String) -> PrintedCase {
		PrintedCase(make + body, printed)
	}

	static let readCases: [PrintedCase] = [
		overProxy(#"my $y := mk(); say $y; $v = 2; say $y"#, "3\n2\n"),
		overProxy(#"my \y = mk(); say y; $v = 2; say y"#, "3\n2\n"),
		overProxy(#"my @a; @a[0] := mk(); say @a[0]; $v = 2; say @a[0]"#, "3\n2\n"),
		overProxy(#"my %h; %h<a> := mk(); say %h<a>; $v = 2; say %h<a>"#, "3\n2\n"),
		overProxy(#"given mk() { say $_; $v = 4; say $_ }"#, "3\n4\n"),
		overProxy(#".say for mk()"#, "3\n"),
		overProxy(#"for mk() { .say; $v = 8; .say }"#, "3\n8\n"),
		overProxy(#"my @a; @a[0] := mk(); for @a { say $_; $v = 4; say $_ }"#, "3\n4\n"),
		overProxy(#"class C { has $.a; method bind($p is raw) { $!a := $p }; method next { $!a + 1 } }; my $c = C.new; $c.bind(mk()); $v = 6; say $c.next"#, "7\n"),
		overProxy(#"my %h := { a => 0 }; %h<b> := mk(); $v = 5; say %h<b>"#, "5\n"),
		overProxy(#"class C { has $.a; method bind($p is raw) { $!a := $p } }; my $c = C.new; $c.bind(mk()); $v = 6; say $c.a"#, "6\n"),
		overProxy(#"my $y := mk(); $v = 2; say $y + 1, " ", $y ~ "x", " ", "<$y>""#, "3 2x <2>\n"),
		overProxy(#"my $x = mk(); $v = 2; say $x, " ", $x.VAR.^name"#, "3 Scalar\n"),
		overProxy(#"sub p is rw { mk() }; say p() + 1, " ", p() == 3, " ", p() ~ "x""#, "4 True 3x\n"),
		overProxy(#"my $y := mk(); say $y.^name, " ", $y.defined, " ", $y ~~ Int"#, "Int True True\n"),
	]

	@Test("a read gives the value of the source at that time", arguments: ProxyProgramTests.readCases)
	func read(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let writeCases: [PrintedCase] = [
		overProxy(#"sub p is rw { mk() }; p() = 1; say $v, " ", $s"#, "1 1\n"),
		overProxy(#"class C { has $.a; method bind($p is raw) { $!a := $p }; method set { $!a = 5 } }; my $c = C.new; $c.bind(mk()); $c.set; say $v, " ", $s"#, "5 1\n"),
		overProxy(#"my $y := mk(); $y = 9; say $v, " ", $s, " ", $y"#, "9 1 9\n"),
		overProxy(#"my \y = mk(); y = 9; say $v, " ", $s"#, "9 1\n"),
		overProxy(#"my @a; @a[0] := mk(); @a[0] = 7; say $v, " ", $s"#, "7 1\n"),
		overProxy(#"my %h; %h<a> := mk(); %h<a> = 7; say $v, " ", $s"#, "7 1\n"),
		overProxy(#"sub p is rw { mk() }; my $r = (p() = 1); say $r, " ", $s"#, "1 1\n"),
		overProxy(#"sub p is rw { mk() }; p() += 2; say $v, " ", $s"#, "5 1\n"),
		overProxy(#"sub p is rw { mk() }; p() ~= "q"; say $v, " ", $s"#, "3q 1\n"),
		overProxy(#"sub p is rw { mk() }; my $r = p()++; say $r, " ", $v, " ", $s"#, "3 4 1\n"),
		overProxy(#"sub p is rw { mk() }; my $r = ++p(); say $r, " ", $v, " ", $s"#, "4 4 1\n"),
		overProxy(#"sub p is rw { mk() }; p()--; say $v, " ", $s"#, "2 1\n"),
		overProxy(#"sub p is rw { mk() }; p() //= 2; p() ||= 2; say $v, " ", $s"#, "3 0\n"),
		overProxy(#"sub p is rw { mk() }; { temp p() = 5; print $v, " " }; say $v, " ", $s"#, "5 3 2\n"),
		overProxy(#"my $y := mk(); { temp $y = 5; print $v, " " }; say $v, " ", $s"#, "5 3 2\n"),
	]

	@Test("an assignment calls STORE once", arguments: ProxyProgramTests.writeCases)
	func write(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let parameterCases: [PrintedCase] = [
		overProxy(#"sub f($x) { say $x, " ", $x.VAR.^name }; f(mk())"#, "3 Scalar\n"),
		overProxy(#"sub f($x is rw) { $x = 8 }; f(mk()); say $v, " ", $s"#, "8 1\n"),
		overProxy(#"sub f($x is raw) { $x = 8 }; f(mk()); say $v, " ", $s"#, "8 1\n"),
		overProxy(#"sub f(\x) { x = 8 }; f(mk()); say $v, " ", $s"#, "8 1\n"),
		overProxy(#"sub f(Int $x is rw) { $x = 8 }; f(mk()); say $v, " ", $s"#, "8 1\n"),
		overProxy(#"sub f($x is copy) { $x = 8 }; f(mk()); say $v, " ", $s"#, "3 0\n"),
		overProxy(#"sub f(|c) { say c[0], " ", c[0].VAR.^name }; f(mk())"#, "3 Proxy\n"),
		overProxy(#"sub f(:$x) { say $x, " ", $x.VAR.^name }; f(x => mk())"#, "3 Scalar\n"),
		overProxy(#"multi f(Int $x) { "Int" }; multi f(Str $x) { "Str" }; say f(mk())"#, "Int\n"),
		overProxy(#"multi f(Int $x is rw) { $x = 5; "rw" }; multi f(Int $x) { "ro" }; say f(mk()), " ", $v"#, "rw 5\n"),
		overProxy(#"sub f { mk() }; my \r = f(); say r.VAR.^name"#, "Int\n"),
		overProxy(#"sub f { 0; return-rw mk() }; f() = 4; say $v, " ", $s"#, "4 1\n"),
		overProxy(#"sub f(--> Int) is rw { mk() }; f() = 4; say $v"#, "4\n"),
		overProxy(#"my @a = mk(); $v = 2; say @a[0]"#, "3\n"),
	]

	@Test("parameters and returns keep or drop the Proxy", arguments: ProxyProgramTests.parameterCases)
	func parameters(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let callbackCases: [PrintedCase] = [
		PrintedCase(#"my @l; my $p := Proxy.new(FETCH => -> |c { @l.push("F{c.elems}"); 1 }, STORE => -> |c { @l.push("S{c.elems}:{c[1]}") }); $p.Str; $p = 5; say ?@l.first("F1"), " ", @l.grep("S2:5").elems"#, "True 1\n"),
		PrintedCase(#"my $q = 5; my $p := Proxy.new(FETCH => { $q }, STORE => -> $, $ { }); say $p.VAR.^name, " ", $p.^name"#, "Proxy Int\n"),
		PrintedCase(#"my $p := Proxy.new(FETCH => { 5 }, STORE => -> $, $ { }); say $p.VAR.raku.^name"#, "Str\n"),
		PrintedCase(#"say Proxy.^name, " ", Proxy.^mro.map(*.^name).join(" "), " ", Proxy.defined"#, "Proxy Proxy Any Mu False\n"),
		PrintedCase(#"my $p := Proxy.new(FETCH => { Nil }, STORE => -> $, $ { }); my $x = $p; say $x.raku"#, "Any\n"),
		PrintedCase(#"my $i := Proxy.new(FETCH => { 1 }, STORE => -> $, $ { }); my $p := Proxy.new(FETCH => { $i }, STORE => -> $, $ { }); say $p, " ", $p + 1"#, "1 2\n"),
		PrintedCase(#"my @l; my $p := Proxy.new(FETCH => { 1 }, STORE => -> $, $n { @l.push: $n }); $p = 1, 2; $p = Nil; $p = (3, 4); $p = my $z = 9; say @l.raku"#, "[1, Any, (3, 4), 9]\n"),
		PrintedCase(#"my @l; sub p is rw { Proxy.new(FETCH => { 1 }, STORE => -> $, $n { @l.push: $n }) }; p() = 1, 2; say @l.raku"#, "[(1, 2),]\n"),
		PrintedCase(#"my @l; my $p := Proxy.new(FETCH => { 1 }, STORE => -> $, \n { @l.push: n.VAR.^name }); my $z = 9; $p = $z; $p = 3; say @l"#, "[Int Int]\n"),
		PrintedCase(#"my $p := Proxy.new(FETCH => sub ($) { fail "bad" }, STORE => -> $, $ { }); my $x = $p; say $x.defined, " ", $x.exception.message"#, "False bad\n"),
	]

	@Test("the callbacks and what they are given", arguments: ProxyProgramTests.callbackCases)
	func callbacks(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let subclassCases: [PrintedCase] = [
		PrintedCase(#"class H is Proxy { has $.n is rw; has @.h; method m { "m" } }; my $p := H.new(FETCH => { 1 }, STORE => -> $, $ { }); say $p, " ", $p.VAR.^name, " ", $p.^name, " ", $p.VAR.m"#, "1 H Int m\n"),
		PrintedCase(#"class H is Proxy { has @.history }; my $v = 0; my $p := H.new(FETCH => { $v }, STORE => method ($n) { self.VAR.history.push($n); $v = $n }); $p = 4; $p = 7; say $p, " ", $p.VAR.history"#, "7 [4 7]\n"),
		PrintedCase(#"class H is Proxy { has $.n is rw }; my $p := H.new(FETCH => { $p.VAR.n }, STORE => -> $, $n { $p.VAR.n = $n }); $p = 11; say $p, " ", $p.VAR.n"#, "11 11\n"),
		PrintedCase(#"class H is Proxy { }; my $p := H.new(FETCH => method { self.VAR.^name }, STORE => -> $, $ { }); say $p"#, "H\n"),
	]

	@Test("a subclass of Proxy has attributes of its own", arguments: ProxyProgramTests.subclassCases)
	func subclass(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let subclassDefaultCases: [PrintedCase] = [
		PrintedCase(#"class H is Proxy { has $.n = 7 }; my $p := H.new(FETCH => { 1 }, STORE => -> $, $ { }); say $p.VAR.n"#, "7\n"),
		PrintedCase(#"class H is Proxy { has $.n = 7; submethod TWEAK { $!n = 12 } }; my $p := H.new(FETCH => { 1 }, STORE => -> $, $ { }); say $p.VAR.n"#, "12\n"),
	]

	@Test("a subclass of Proxy has the defaults of its attributes", arguments: ProxyProgramTests.subclassDefaultCases)
	func subclassDefaults(_ testCase: PrintedCase) {
		withKnownIssue("the construction plan is not run for a subclass of Proxy") {
			try expectListProgram(testCase)
		}
	}

	// The count before is taken after the proxy is made, which asks it once.
	static let variableObjectCases: [PrintedCase] = [
		PrintedCase(#"my $f = 0; class H is Proxy { has $.n }; my $p := H.new(FETCH => method { $f++; 1 }, STORE => method ($v) { }); my $before = $f; my $name = $p.VAR.^name; my $n = $p.VAR.n; say $f - $before, " ", $name"#, "0 H\n")
	]

	@Test(".VAR gives the Proxy itself without asking it", arguments: ProxyProgramTests.variableObjectCases)
	func variableObject(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// Run as a process of its own: a crash would take the tests with it. The
	// runner ends a tool that does not finish in time.
	@Test("a Proxy whose FETCH reads itself ends as a program does, not by a signal")
	func fetchOfItself() throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try ToolSandbox()
		let program = #"my $p; $p := Proxy.new(FETCH => { $p }, STORE => -> $, $v { }); try { say $p + 1 }"#
		guard let result = try runTool(tool, ["-e", program], in: sandbox) else {
			return
		}
		#expect(result.reason == .exit, "status \(result.status): \(result.standardError.prefix(500))")
	}

	static let setCases: [PrintedCase] = [
		PrintedCase(#"my $b = BagHash.new("a", "a", "b"); for $b.values -> $v is rw { $v = 5 }; say $b<a>, " ", $b<b>"#, "5 5\n"),
		PrintedCase(#"my $b = BagHash.new("a"); .value = 7 for $b.pairs; say $b<a>"#, "7\n"),
		PrintedCase(#"my $s = SetHash.new("a", "b"); for $s.values -> $v is rw { $v = False }; say $s.elems"#, "0\n"),
		PrintedCase(#"my $m = MixHash.new("a"); .value = 1.5 for $m.pairs; say $m<a>"#, "1.5\n"),
	]

	@Test("values and pairs of a mutable set can be assigned to", arguments: ProxyProgramTests.setCases)
	func sets(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"Proxy.new"#, "X::AdHoc", "Required named parameter 'FETCH' not passed"),
		RaisedCase(#"Proxy.new(FETCH => { 1 })"#, "X::AdHoc", "Required named parameter 'STORE' not passed"),
		RaisedCase(#"Proxy.new(STORE => { 1 })"#, "X::AdHoc", "Required named parameter 'FETCH' not passed"),
		RaisedCase(#"Proxy.new(FETCH => { 1 }, STORE => { 1 }, :z)"#, "X::AdHoc", "Unexpected named argument 'z' passed"),
		RaisedCase(#"my $p := Proxy.new(FETCH => { die "fetch" }, STORE => -> $, $ { }); say $p"#, "X::AdHoc", "fetch"),
		RaisedCase(#"my $p := Proxy.new(FETCH => { 1 }, STORE => -> $, $ { die "store" }); $p = 1"#, "X::AdHoc", "store"),
		RaisedCase(#"my $p := Proxy.new(FETCH => { 1 }, STORE => { 2 }); $p = 5"#, "X::AdHoc", "Too many positionals passed; expected 0 or 1 arguments but got 2"),
		RaisedCase(#"my $v = 3; sub mk is raw { Proxy.new(FETCH => { $v }, STORE => -> $, $n { $v = $n }) }; sub f { mk() }; f() = 4"#, "X::Assignment::RO", nil),
		RaisedCase(#"sub f(--> Str) is rw { Proxy.new(FETCH => { 3 }, STORE => -> $, $ { }) }; f()"#, "X::TypeCheck::Return", nil),
		RaisedCase(#"class H is Proxy { has $.n }; H.new(FETCH => { 1 }, STORE => -> $, $ { }, n => 9)"#, "X::AdHoc", "Unexpected named argument 'n' passed"),
	]

	@Test("wrong calls of Proxy.new and errors of the callbacks", arguments: ProxyProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
