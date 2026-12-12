// Smartmatch `~~` as whole programs run through the public API: a type object
// on the right, a regex (and what it leaves in `$/`), a `Range`, a callable,
// a list with `*` and `**`, a hash, a `Pair`, a method on the topic, the topic
// `$_` that is set while the right side is computed, and a `Signature` on the
// right or as the value matched.
//
// Expected values come from running the language, not from the code under
// test; each program is one line, run on its own with a time limit.
//
// Not pinned on purpose: anything with `Junction` (not implemented yet), `Set`,
// `FatRat`, a curried `*` in a parenthesised smartmatch (`(3 ~~ * > 2)` is a
// `WhateverCode`, its text is not the point) and the order of the named
// arguments in a message about unexpected ones.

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

// MARK: A type on the right

@Suite("Programs: smartmatch against a type")
struct SmartmatchTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"class A {}; class B is A {}; say B.new ~~ A; say A.new ~~ B; say B ~~ A; say A ~~ A; say A ~~ B; say B.new ~~ B"#,
			"True\nFalse\nTrue\nTrue\nFalse\nTrue\n"),
		PrintedCase(
			#"say 5 ~~ Int; say 5 ~~ Str; say Int ~~ Numeric; say 5 ~~ Int:D; say Int ~~ Int:D; say Int ~~ Int:U; say Mu ~~ Any; say Any ~~ Mu"#,
			"True\nFalse\nTrue\nTrue\nFalse\nTrue\nFalse\nTrue\n"),
		PrintedCase(
			#"role R {}; class C does R {}; say C.new ~~ R; say C ~~ R; say Int.new ~~ R; say 'x' ~~ Cool; say 5 ~~ Cool"#,
			"True\nTrue\nFalse\nTrue\nTrue\n"),
		PrintedCase(#"subset Pos of Int where * > 0; say 5 ~~ Pos; say -5 ~~ Pos; say 'x' ~~ Pos"#, "True\nFalse\nFalse\n"),
		// The negated form always gives a `Bool`; a plain match against a type does too.
		PrintedCase(#"say 5 !~~ Int; say 5 !~~ Str; say (5 ~~ Int).^name; say (5 !~~ Int).^name"#, "False\nTrue\nBool\nBool\n"),
	]

	@Test("a type object accepts its instances and the instances of its subtypes", arguments: SmartmatchTypeProgramTests.cases)
	func types(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: A regex on the right

@Suite("Programs: smartmatch against a regex")
struct SmartmatchRegexProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"if "foo123bar" ~~ /(\d+)/ { say $0; say $/.from; say $/.to; say $/.Str; say $/.pos }"#,
			"｢123｣\n3\n6\n123\n6\n"),
		PrintedCase(
			#""hello world" ~~ /w(or)ld/; say $/; say $0"#,
			"｢world｣\n 0 => ｢or｣\n｢or｣\n"),
		// A match is the value of the smartmatch, a failure is `Nil`, and `$/` follows.
		PrintedCase(#"say ("abc" ~~ /x/).^name; say $/.^name; say ("abc" ~~ /b/).^name; say ("abc" !~~ /x/).^name"#, "Nil\nNil\nMatch\nBool\n"),
		PrintedCase(
			#"my $rx = /b+/; say ("abbbc" ~~ $rx).Str; say $/.from; say "abc" ~~ /(a)(b)(c)/; say $/[1]; say $/.list.elems"#,
			"bbb\n1\n｢abc｣\n 0 => ｢a｣\n 1 => ｢b｣\n 2 => ｢c｣\n｢b｣\n3\n"),
		PrintedCase(#""abc" ~~ /a/; "xyz" ~~ /q/; say $/.^name"#, "Nil\n"),
		// A failed `m//` gives `False`, a failed plain regex gives `Nil`; the negated form is always a `Bool`.
		PrintedCase(
			#"say ("abc" ~~ m/\d+/) === False; say ("abc" ~~ m/b/).^name; say ("abc" ~~ m/\d+/).^name; say ("abc" ~~ /\d+/).^name; say ("abc" !~~ /b/).^name; say ("abc" !~~ /x/).^name"#,
			"True\nMatch\nBool\nNil\nBool\nBool\n"),
	]

	@Test("a regex matches, gives the match and sets $/", arguments: SmartmatchRegexProgramTests.cases)
	func regexes(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let substitutionCases: [PrintedCase] = [
		// A substitution on the right changes the left variable; a failed one leaves it.
		PrintedCase(#"my $s = "abc"; say $s ~~ s/b/X/; say $s; my $t = "abc"; say $t ~~ s/z/X/; say $t"#, "｢b｣\naXc\nFalse\nabc\n"),
	]

	@Test(
		"a substitution on the right changes the left variable",
		.disabled("the substitution s/// is not implemented yet"),
		arguments: SmartmatchRegexProgramTests.substitutionCases)
	func substitutions(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: A Range, a callable and a value on the right

@Suite("Programs: smartmatch against a range, a callable and a value")
struct SmartmatchRangeAndCodeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"say 3 ~~ 1..5; say 7 ~~ 1..5; say 5 ~~ 1..^5; say 2.5 ~~ 1..3; say 'c' ~~ 'a'..'e'; say 3 ~~ 1..*; say 0 ~~ 1..*; say 5 ~~ -Inf..4"#,
			"True\nFalse\nFalse\nTrue\nTrue\nTrue\nFalse\nFalse\n"),
		// A range matched against a range: the left one must lie inside the right one, an excluded end counts.
		PrintedCase(
			#"say (2..3) ~~ (1..4); say (2..5) ~~ (1..4); say (2..4) ~~ (1..^4); say (2..^4) ~~ (1..4); say (1..4) ~~ (1..4); say 'x' ~~ 1..3"#,
			"True\nFalse\nFalse\nTrue\nTrue\nFalse\n"),
		// A callable is called with the topic, or without arguments when it takes none; the result is read as a `Bool`.
		PrintedCase(
			#"my &f = * > 3; say 5 ~~ &f; say 2 ~~ &f; say 2 ~~ { $_ > 3 }; say 4 ~~ -> $x { $x %% 2 }; sub even($n) { $n %% 2 }; say 4 ~~ &even; say 3 ~~ &even"#,
			"True\nFalse\nFalse\nTrue\nTrue\nFalse\n"),
		PrintedCase(
			#"sub zero() { True }; say 1 ~~ &zero; sub zerof() { False }; say 1 ~~ &zerof; say (5 ~~ { 7 }).^name; say (5 ~~ { Nil }).^name"#,
			"True\nFalse\nBool\nBool\n"),
		PrintedCase(#"my $mul = * * 2; say 2 ~~ $mul; say (2 ~~ $mul).^name; say 0 ~~ $mul"#, "True\nBool\nFalse\n"),
		// A value on the right: strings by `eq`, numbers by `==`, `Nil` matches nothing.
		PrintedCase(
			#"say 4 ~~ '4'; say Mu ~~ ''; say '05' ~~ 5; say 'x' ~~ 5; say NaN ~~ NaN; say 5 ~~ 5.0; say 'a' ~~ 'a'; say 1 ~~ 'a'; say Nil ~~ 5; say 5 ~~ Nil; say (5 ~~ Mu)"#,
			"True\nFalse\nTrue\nFalse\nTrue\nTrue\nTrue\nFalse\nFalse\nFalse\nTrue\n"),
		PrintedCase(#"say 1 ~~ 1 == 1; say 1 + 1 ~~ 2; my $w = *; say 5 ~~ $w"#, "True\nTrue\nTrue\n"),
		PrintedCase(
			#"sub l { print "L "; 1 }; sub r { print "R "; 1 }; say l() ~~ r()"#,
			"L R True\n"),
	]

	@Test("a range, a callable or a plain value accepts the topic by its own rule", arguments: SmartmatchRangeAndCodeProgramTests.cases)
	func values(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: A list on the right

@Suite("Programs: smartmatch against a list")
struct SmartmatchListProgramTests {
	static let cases: [PrintedCase] = [
		// `*` is exactly one element, `**` is any number of them (also none), with backtracking.
		PrintedCase(
			#"say (1,2,3) ~~ (1,*,3); say (1,2,3) ~~ (1,**,3); say (1,3) ~~ (1,**,3); say (1,2,2,3) ~~ (1,**,3); say (1,2) ~~ (1,2,3); say (1,2,3) ~~ (1,2)"#,
			"True\nTrue\nTrue\nTrue\nFalse\nFalse\n"),
		PrintedCase(
			#"say <a b c> ~~ (Str, Str, Str); say (1,2,3) ~~ (**,); say () ~~ (**,); say (1,2,3) ~~ (1, *); say (1,2,3) ~~ (*, *, *); say (1,2,3) ~~ (*, *); say (1,'a') ~~ (Int, Str)"#,
			"True\nTrue\nTrue\nFalse\nTrue\nFalse\nTrue\n"),
		PrintedCase(
			#"say (1,2,3) ~~ (Int, **, Int); say (5,) ~~ (Int, **, Int); say (1,2,3) ~~ (* > 0, **); say (1,-2,3) ~~ (* > 0, **); say (1,2,3) ~~ (**, 3); say (1,2,3) ~~ (**, 4)"#,
			"True\nFalse\nTrue\nTrue\nTrue\nFalse\n"),
		// A list of routines made by `xx` is spliced into the pattern with `|`.
		PrintedCase(#"say (1,2,3,4) ~~ (**,1,|((* > 1) xx 3))"#, "True\n"),
		// A `Seq` matches an equal `Seq`; a lazy one on either side never matches.
		PrintedCase(
			#"my @l = 1,2,3; say @l.Seq ~~ @l.Seq; say @l.Seq.lazy ~~ @l.Seq; say @l.Seq ~~ @l.Seq.lazy; say @l.Seq.lazy ~~ @l.Seq.lazy"#,
			"True\nFalse\nFalse\nFalse\n"),
		// Elements are matched with `~~` themselves; a topic that is not a list matches nothing.
		PrintedCase(
			#"say [1,[2,3]] ~~ [1,(2,3)]; say 1 ~~ (**, 1, **); say "a" ~~ ("a",); say <ab cd> ~~ (/a/, /d/); say <ab cd> ~~ (/a/, /x/)"#,
			"True\nFalse\nFalse\nTrue\nFalse\n"),
	]

	@Test("a list on the right matches element by element, `*` and `**` stand for one and for any number", arguments: SmartmatchListProgramTests.cases)
	func lists(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: A hash on the right

@Suite("Programs: smartmatch against a hash")
struct SmartmatchHashProgramTests {
	static let cases: [PrintedCase] = [
		// A key, a list of keys (any of them), a pair.
		PrintedCase(
			#"my %h = a => 1, b => 2; say 'a' ~~ %h; say 'z' ~~ %h; say <a z> ~~ %h; say <y z> ~~ %h; say (a => 1) ~~ %h; say ('a', 'q') ~~ %h"#,
			"True\nFalse\nTrue\nFalse\nFalse\nTrue\n"),
		// A regex matches against the keys, on either side of the hash.
		PrintedCase(
			#"my %h = a => 1, b => 2; say %h ~~ /a/; say $/; say %h ~~ /z/; say /b/ ~~ %h; say /z/ ~~ %h; say 'a' ~~ %h"#,
			"｢a｣\n｢a｣\nNil\nTrue\nFalse\nTrue\n"),
		// A hash against a hash: the same keys and values, whatever the order; a `Map` is another type.
		PrintedCase(
			#"my %a = a => 1, b => 2; my %b = b => 2, a => 1; say %a ~~ %b; my %c = a => 1; say %a ~~ %c; my %d = a => 1, b => 3; say %a ~~ %d; say %a ~~ %a.clone; say %a ~~ Map.new((a => 1, b => 2)); say Map.new((a => 1)) ~~ Map.new((a => 1))"#,
			"True\nFalse\nFalse\nTrue\nFalse\nTrue\n"),
		PrintedCase(
			#"my %a = a => 1, b => 2.0; my %b = a => 1, b => 2; say %a ~~ %b; my %e; my %f; say %e ~~ %f; say %e ~~ %a"#,
			"False\nTrue\nFalse\n"),
	]

	@Test("a hash on the right accepts keys, lists of keys, regexes and equal hashes", arguments: SmartmatchHashProgramTests.cases)
	func hashes(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: A Pair on the right

@Suite("Programs: smartmatch against a pair")
struct SmartmatchPairProgramTests {
	static let cases: [PrintedCase] = [
		// A hash on the left: the value of the pair is matched against the value stored under the key.
		PrintedCase(
			#"my %h = a => 1, b => 0; say %h ~~ :a(1); say %h ~~ :b(1); say %h ~~ :b(0); say %h ~~ :c(Any); say %h ~~ :c(1); say %h ~~ :a(Int)"#,
			"True\nFalse\nTrue\nTrue\nFalse\nTrue\n"),
		// A pair on the left: key against key, value against value.
		PrintedCase(
			#"say (a => 1) ~~ (a => 1); say (a => 1) ~~ (a => *); say (a => 1) ~~ (b => 1); say (a => 1) ~~ (a => 2); say (a => 1) ~~ (a => Str)"#,
			"True\nTrue\nFalse\nFalse\nFalse\n"),
		// Anything else: the method named by the key is called, and its truth is compared with the truth of the value.
		PrintedCase(
			#"class O { method x { 3 }; method y { 0 }; method z { Mu } }; say O.new ~~ :x(3); say O.new ~~ :x(0); say O.new ~~ :y(5); say O.new ~~ :y(0); say O.new ~~ :z(0); say "abc" ~~ :chars(3); say "abc" ~~ :chars(0)"#,
			"True\nFalse\nFalse\nTrue\nTrue\nTrue\nFalse\n"),
		PrintedCase(
			#"class O { method x { 3 } }; try { say O.new ~~ :nope(1) }; say $!.^name; say $!.method; say $!.typename"#,
			"X::Method::NotFound\nnope\nO\n"),
	]

	@Test("a pair on the right is a test of a key of a hash, of a pair or of a method of the object", arguments: SmartmatchPairProgramTests.cases)
	func pairs(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: The topic

@Suite("Programs: the topic while smartmatch computes its right side")
struct SmartmatchTopicProgramTests {
	static let cases: [PrintedCase] = [
		// `$_` is the left side itself (the container), so an assignment on the right changes the left variable.
		PrintedCase(#"my $x = 1; say $x ~~ ($_ = 5); say $x"#, "True\n5\n"),
		PrintedCase(#"my $x = 1; say $x ~~ { $_ = 7 }; say $x"#, "True\n7\n"),
		PrintedCase(#"my $u = "ab"; $u ~~ .=uc; say $u"#, "AB\n"),
		// A method call on the topic is a test of the result against the topic.
		PrintedCase(#"say 'ab' ~~ .uc; say 'AA' ~~ .uc; say 0 ~~ .so; say 0 ~~ .not; say "foo" ~~ .defined"#, "False\nTrue\nFalse\nTrue\nTrue\n"),
		// A variable on the right is not a reason to rebind the topic; the outer `$_` is not the left side.
		PrintedCase(#"$_ = 5; say 'x' ~~ $_; say 'x' ~~ { $_ eq 'x' }"#, "False\nTrue\n"),
	]

	@Test("$_ is the left side while the right side is computed and the match runs", arguments: SmartmatchTopicProgramTests.cases)
	func topic(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: A Signature

@Suite("Programs: smartmatch with a signature")
struct SmartmatchSignatureProgramTests {
	static let cases: [PrintedCase] = [
		// A `Capture` is matched when it can be bound; any other value goes through its `Capture` or fails.
		PrintedCase(
			#"say 42 ~~ :(Int); say \(1, 2) ~~ :($a, $b); say \(1,2,3) ~~ :($a,$b); say [1,2] ~~ :($a,$b); say \(1, :x) ~~ :($a); say \(1, :x(2)) ~~ :($a, :$x); say \(1) ~~ :(Int); say \('a') ~~ :(Int); say "str" ~~ :($a)"#,
			"False\nTrue\nFalse\nTrue\nFalse\nTrue\nTrue\nFalse\nFalse\n"),
		// A signature against a signature: the left one must accept everything the right one accepts.
		PrintedCase(
			#"say :($a, $b) ~~ :($x, $y); say :(Int $a) ~~ :(Any $a); say :(Any $a) ~~ :(Int $a); say :($a) ~~ :($a, $b); say :($a, $b?) ~~ :($a); say :(Int --> Int) ~~ :(Int)"#,
			"True\nTrue\nFalse\nFalse\nFalse\nFalse\n"),
	]

	@Test("a signature accepts a capture, and a signature accepts a narrower signature", arguments: SmartmatchSignatureProgramTests.cases)
	func signatures(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
