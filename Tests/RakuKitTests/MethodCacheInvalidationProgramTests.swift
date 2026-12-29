// A call sees the state of the moment of the call: a place in the code that has
// already run sees what `does`, `augment`, `wrap` and `unwrap` changed since.
//
// Expected values come from running the language; where a place that has run
// already keeps what it found there, the newer state is expected.

import RakuKit
import Testing

private let augmentPragma = "use MONKEY-TYPING; use MONKEY-SEE-NO-EVAL; "

@Suite("Programs: a place that has run, after does")
struct MethodCacheMixinProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class C { method m { "C" } }; role R { method m { "R" } }; my $o = C.new; my @r; for 1..3 { @r.push($o.m); $o does R if $_ == 1 }; say @r.join(" ")"#, "C R R\n"),
		PrintedCase(#"role R { method m { "R" } }; class C { method m { "C" }; method go { my $before = self.m; self does R; $before ~ self.m } }; say C.new.go"#, "CR\n"),
		PrintedCase(#"class C { }; role R { has $.extra = "x" }; my $o = C.new; sub get($o) { $o.?extra // "-" }; print get($o), " "; $o does R; say get($o), " ", get(C.new)"#, "- x -\n"),
		PrintedCase(#"class C { }; role R { method Str { "R!" } }; my $o = C.new; multi f($x) { "any" }; multi f(R $x) { "role" }; sub probe($o) { ($o ~~ R) ~ " " ~ f($o) }; print probe($o), ", "; $o does R; say probe($o), ", ", ~$o"#, "False any, True role, R!\n"),
		PrintedCase(#"role E { method elems { 99 } }; my @a = 1, 2; sub n(@x) { @x.elems }; print n(@a), " "; @a does E; say n(@a)"#, "2 99\n"),
		PrintedCase(#"class C { method m { "C" } }; role R { method m { "R" } }; my $a = C.new; my $b = C.new; sub m($o) { $o.m }; print m($a), m($b), " "; $a does R; say m($a), m($b)"#, "CC RC\n"),
	]

	@Test("the object answers as its new type", arguments: MethodCacheMixinProgramTests.cases)
	func mixed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a place that has run, after augment")
struct MethodCacheAugmentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(augmentPragma + #"class C { }; sub call($o) { $o.?m // "none" }; print call(C.new), " "; EVAL 'use MONKEY-TYPING; augment class C { method m { "aug" } }'; say call(C.new)"#, "none aug\n"),
		PrintedCase(augmentPragma + #"class C { method m { "C" } }; class D is C { }; sub call($o) { $o.m }; print call(D.new), " "; EVAL 'use MONKEY-TYPING; augment class D { method m { "D" } }'; say call(D.new), call(C.new)"#, "C DC\n"),
		PrintedCase(augmentPragma + #"class C { }; my $o = C.new; sub s($o) { "$o".starts-with("C<") }; print s($o), " "; EVAL 'use MONKEY-TYPING; augment class C { method Str { "new" } }'; say "$o""#, "True new\n"),
		PrintedCase(augmentPragma + #"class C { }; class D is C { }; role R { }; sub is-r($o) { $o ~~ R }; print is-r(C.new), is-r(D.new), " "; EVAL 'use MONKEY-TYPING; augment class C does R { }'; say is-r(C.new), is-r(D.new)"#, "FalseFalse TrueTrue\n"),
	]

	@Test("the method added later is found", arguments: MethodCacheAugmentProgramTests.cases)
	func augmented(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a place that has run, after wrap and unwrap")
struct MethodCacheWrapProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class C { method m { "m" } }; sub call { C.m }; print call(), " "; my $h = C.^lookup("m").wrap(method (|) { "w(" ~ callsame() ~ ")" }); print call(), " "; $h.restore; say call()"#, "m w(m) m\n"),
		PrintedCase(#"class C { method m { "m" } }; sub call { C.m }; print call(), " "; my $h = C.^lookup("m").wrap(method (|) { "w" }); print call(), " "; C.^lookup("m").unwrap($h); say call()"#, "m w m\n"),
		PrintedCase(#"class C { method m { "m" } }; class D is C { }; sub call { D.m }; print call(), " "; C.^lookup("m").wrap(method (|) { "w" }); say call()"#, "m w\n"),
		PrintedCase(#"role R { method m { "r" } }; class K does R { }; class L does R { }; sub both { K.m ~ L.m }; print both(), " "; K.^lookup("m").wrap(method (|) { "w" }); say both()"#, "rr wr\n"),
		PrintedCase(#"class C { method m { "m" } }; my $a = C.^lookup("m").wrap(method (|) { "1" ~ callsame }); my $b = C.^lookup("m").wrap(method (|) { "2" ~ callsame }); sub call { C.m }; print call(), " "; $a.restore; say call()"#, "21m 2m\n"),
		PrintedCase(#"class C { has $.a = 1 }; my $o = C.new; sub get { $o.a }; print get(), " "; C.^lookup("a").wrap(method (|) { "w" }); say get()"#, "1 w\n"),
	]

	@Test("the wrapping is seen at once, and so is its end", arguments: MethodCacheWrapProgramTests.cases)
	func wrapped(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"class C { method m { } }; my $h = C.^lookup("m").wrap(method (|) { }); C.^lookup("m").unwrap($h); C.^lookup("m").unwrap($h)"#, "X::Routine::Unwrap", "Cannot unwrap routine: invalid wrap handle"),
	]

	@Test("a handle unwraps once", arguments: MethodCacheWrapProgramTests.errorCases)
	func twice(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
