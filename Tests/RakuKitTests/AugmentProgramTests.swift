// `augment` as whole programs: the pragma it needs, what may be augmented, the
// errors, and who sees the methods it adds: existing objects, subclasses
// declared earlier, built-in values, a call made again from the same place,
// also when the augmenting text comes in a later evaluation.
//
// Expected values come from running the language, except that here a call
// site always finds the newest method and `BUILD` and `TWEAK` added by
// augment are called.

import RakuKit
import Testing

@Suite("Programs: augment")
struct AugmentProgramTests {
	static let allowedCases: [PrintedCase] = [
		PrintedCase(#"class A { }; use MONKEY-TYPING; augment class A { method m { 1 } }; say A.m"#, "1\n"),
		PrintedCase(#"class A { }; use MONKEY; augment class A { method m { 1 } }; say A.m"#, "1\n"),
		PrintedCase(#"class A { }; { use MONKEY-TYPING; augment class A { method m { 1 } } }; say A.m"#, "1\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment grammar A { method m { 1 } }; say A.m"#, "1\n"),
		PrintedCase(#"use MONKEY-TYPING; grammar A { token t { a } }; augment grammar A { token TOP { <t> } }; say A.parse('a').Str"#, "a\n"),
		PrintedCase(#"use MONKEY-TYPING; grammar A { token t { a } }; augment class A { token TOP { <t> } }; say A.parse('a').Str"#, "a\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { augment class A { method m { 1 } } }; say A.m"#, "1\n"),
		PrintedCase(#"use MONKEY-TYPING; constant T = Rat; augment class T { method mm { 1 } }; say Rat.mm"#, "1\n"),
		PrintedCase(#"use MONKEY-TYPING; augment class ::("Int") { method mm { 1 } }; say 5.mm"#, "1\n"),
		PrintedCase(#"use MONKEY-TYPING; class A::B { }; augment class A::B { method m { 1 } }; say A::B.m"#, "1\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { class B { } }; augment class A { augment class B { method m { 1 } } }; say A::B.m"#, "1\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { class B { method m { 3 } } }; say A::B.m"#, "3\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { our $x = 3; our sub f { $?CLASS.^name ~ $?PACKAGE.^name } }; say $A::x, ' ', A::f()"#, "3 AA\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; my $r = augment class A { method m { 3 } }; say $r === A"#, "True\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { ... }; say 'ok'"#, "ok\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A:ver<1.0> { method m { 1 } }; say A.m, ' ', A.^ver.^name"#, "1 Mu\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A:api<1> { method m { 1 } }; say A.m"#, "1\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { has $!x = 1 }; augment class A { method m { $!x + 1 } }; say A.new.m"#, "2\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { has $.x = 1 }; augment class A { method m { $!x + 1 } }; say A.new.m"#, "2\n"),
		PrintedCase(#"use MONKEY-TYPING; role R { method r { 5 } }; class A { }; augment class A does R { }; say A.r, ' ', A ~~ R, ' ', A.^roles.raku"#, "5 True (R,)\n"),
		PrintedCase(#"use MONKEY-TYPING; role R { method r { 5 } }; class A { }; augment class A { also does R }; say A.r, ' ', A ~~ R"#, "5 True\n"),
	]

	@Test("what augment accepts", arguments: AugmentProgramTests.allowedCases)
	func allowed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let methodCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-TYPING; class P { method m { 1 } }; class A is P { }; augment class A { method m { 2 ~ callsame } }; say A.m, ' ', P.m"#, "21 1\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { multi method m { 1 } }; augment class A { multi method m($x) { 2 } }; say A.m, ' ', A.m(5)"#, "1 2\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { multi method m($x) { 2 }; multi method m { 3 } }; say A.m, ' ', A.m(1)"#, "3 2\n"),
		PrintedCase(#"use MONKEY-TYPING; class P { multi method m { 1 } }; class A is P { }; augment class A { multi method m($x) { 2 } }; say A.m, ' ', A.m(5)"#, "1 2\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { multi method m { 1 } }; augment class A { multi method m { 2 } }; try A.m; say $!.^name"#, "X::Multi::Ambiguous\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { method m { 1 } }; augment class A { method n { 2 } }; say A.m, ' ', A.n"#, "1 2\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; class B is A { }; augment class A { submethod m { 1 } }; say A.m; try B.m; say $!.^name"#, "1\nX::Method::NotFound\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { method new { 'new' } }; say A.new"#, "new\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { method gist { 'g' }; method Str { 's' } }; say A.new.gist, ' ', ~A.new"#, "g s\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { method Bool { False } }; say ?A.new"#, "False\n"),
		PrintedCase(#"use MONKEY-TYPING; role R { method q { ... } }; class A does R { method q { 4 } }; augment class A { method m { 1 } }; say A.m"#, "1\n"),
		PrintedCase(#"use MONKEY-TYPING; class A is hidden { }; augment class A { method m($a) { 1 } }; try A.m(1, :x); say $!.message"#, "Unexpected named argument 'x' passed\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { submethod BUILD { say 'build' } }; A.new; say 'end'"#, "build\nend\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { submethod TWEAK { say 'tweak' } }; A.new; say 'end'"#, "tweak\nend\n"),
	]

	@Test("the methods augment adds", arguments: AugmentProgramTests.methodCases)
	func methods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let visibleCases: [PrintedCase] = [
		// Methods arrive while compiling, so they are there before the place
		// of the declaration, in code that never runs and in a routine that is
		// never called; the body runs where it stands.
		PrintedCase(#"class A { }; say A.m; use MONKEY-TYPING; augment class A { method m { 1 } }"#, "1\n"),
		PrintedCase(#"class A { }; class B is A { }; say B.m; use MONKEY-TYPING; augment class A { method m { 1 } }"#, "1\n"),
		PrintedCase(#"if False { use MONKEY-TYPING; augment class Int { method never { 1 } } }; say 5.never"#, "1\n"),
		PrintedCase(#"sub f { use MONKEY-TYPING; augment class Int { method inside { 1 } } }; say 5.inside"#, "1\n"),
		PrintedCase(#"use MONKEY-TYPING; say 'a'; class A { say 'class' }; say 'b'; augment class A { say 'augment'; method m { } }; say 'c'"#, "a\nclass\nb\naugment\nc\n"),
		// From a text compiled while the program runs.
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { }; my $o = A.new; try $o.m; say $!.^name; EVAL 'use MONKEY-TYPING; augment class A { method m { 1 } }'; say $o.m, A.m, A.new.m"#, "X::Method::NotFound\n111\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { }; class B is A { }; class C is B { }; my $o = C.new; EVAL 'use MONKEY-TYPING; augment class A { method m { 1 } }'; say $o.m, B.m, C.new.m"#, "111\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { }; class B is A { }; EVAL 'use MONKEY-TYPING; augment class A { method m { 1 } }'; class C is A { }; say B.new.m, C.new.m"#, "11\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class P { method m { 'P' } }; class A is P { }; class B is A { }; my $o = B.new; say $o.m; EVAL 'use MONKEY-TYPING; augment class A { method m { "A" ~ callsame } }'; say $o.m, ' ', B.m, ' ', A.m, ' ', P.m"#, "P\nAP AP AP P\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { }; class B is A { method m { 'B' ~ nextsame } }; EVAL 'use MONKEY-TYPING; augment class A { method m { "A" } }'; say B.m"#, "A\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { }; my $o = A.new but role { method k { 2 } }; EVAL 'use MONKEY-TYPING; augment class A { method m { 1 } }'; say $o.m, $o.k"#, "12\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { }; class B is A { }; say B.^can('m').elems; EVAL 'use MONKEY-TYPING; augment class A { method m { 1 } }'; say B.^can('m').elems, ' ', A.^find_method('m').name"#, "0\n1 m\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { }; my $g = A.new.gist; EVAL 'use MONKEY-TYPING; augment class A { method gist { "G" }; method Str { "S" }; method Numeric { 5 }; method Bool { False } }'; my $o = A.new; say $o.gist, "$o", +$o, ?$o"#, "GS5False\n"),
		// The same call site, run again after augment.
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class P { method m { 'P' } }; class A is P { }; class B is A { }; my $o = B.new; my @r; for ^3 { @r.push($o.m); EVAL('use MONKEY-TYPING; augment class A { method m { "A" ~ callsame } }') if $_ == 1 }; say @r.join(' ')"#, "P P AP\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { multi method m(Int $x) { 'I' } }; my @r; for ^3 { @r.push((try A.m('a')) // 'none'); EVAL('use MONKEY-TYPING; augment class A { multi method m(Str $x) { "S" } }') if $_ == 1 }; say @r.join(' ')"#, "none none S\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { multi method m($x) { 'any' } }; class B is A { }; my @r; for ^3 { @r.push(B.m('a')); EVAL('use MONKEY-TYPING; augment class A { multi method m(Str $x) { "S" } }') if $_ == 1 }; say @r.join(' ')"#, "any any S\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { }; my $o = A.new; my @r; for ^3 { @r.push((try $o.m) // 'nil'); EVAL('use MONKEY-TYPING; augment class A { method m { 1 } }') if $_ == 1 }; say @r.join(' ')"#, "nil nil 1\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; my @r; for ^3 { @r.push(5.uc); EVAL('use MONKEY-TYPING; augment class Int { method uc { "mine" } }') if $_ == 1 }; say @r.join(' ')"#, "5 5 mine\n"),
	]

	@Test("who sees an added method", arguments: AugmentProgramTests.visibleCases)
	func visible(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let builtInCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY; augment class Int { method mi { 1 } }; class MineInt is Int { }; say (5, True, MineInt.new(3), 10**30, Int).map({ .mi }).join; my int $i = 1; say $i.mi"#, "11111\n1\n"),
		PrintedCase(#"use MONKEY; augment class Str { method ms { 1 } }; my str $s = 'a'; say 'a'.ms, <5>.ms, $s.ms, Str.ms"#, "1111\n"),
		PrintedCase(#"use MONKEY; augment class List { method ml { 1 } }; class MA is Array { }; say (1, 2).ml, [1, 2].ml, MA.new.ml; try (1..2).ml; say $!.^name; try (1, 2).Seq.ml; say $!.^name"#, "111\nX::Method::NotFound\nX::Method::NotFound\n"),
		PrintedCase(#"use MONKEY; augment class Array { method ma { 1 } }; my @a = 1; my Int @b = 1; my @d[2]; say @a.ma, @b.ma, @d.ma; my int @c = 1; try @c.ma; say $!.^name; try (1, 2).ma; say $!.^name"#, "111\nX::Method::NotFound\nX::Method::NotFound\n"),
		PrintedCase(#"use MONKEY; augment class Rat { method mr { 1 } }; say 1.5.mr; try 1e0.mr; say $!.^name; try 5.mr; say $!.^name"#, "1\nX::Method::NotFound\nX::Method::NotFound\n"),
		PrintedCase(#"use MONKEY; augment class Map { method mm { 1 } }; augment class Hash { method mh { 1 } }; my %h; say %h.mm, %h.mh, Map.new.mm; try Map.new.mh; say $!.^name"#, "111\nX::Method::NotFound\n"),
		PrintedCase(#"use MONKEY; augment class Any { method mn { 1 } }; class Mine { }; say (5, 'a', { ; }, sub { }, Mine.new, Mine, a => 1, 1.5).map({ .mn }).join; say Nil.mn; try Mu.mn; say $!.^name"#, "11111111\n1\nX::Method::NotFound\n"),
		PrintedCase(#"use MONKEY; augment class Cool { method mc { 1 } }; say 5.mc, 'a'.mc, [1].mc, 1.5.mc, (1..2).mc; class Mine { }; try Mine.new.mc; say $!.^name"#, "11111\nX::Method::NotFound\n"),
		PrintedCase(#"use MONKEY; augment class Block { method mb { 1 } }; say { ; }.mb, (-> $x { }).mb, (sub { }).mb, &say.mb"#, "1111\n"),
		PrintedCase(#"use MONKEY; augment class Code { method mc { 1 } }; say { ; }.mc, &say.mc, (my $w = * + 1).mc"#, "111\n"),
		PrintedCase(#"use MONKEY; augment class Int { method mi { 1 } }; say (1..3).map({ .mi }).join(' ')"#, "1 1 1\n"),
		PrintedCase(#"use MONKEY; augment class Int { method uc { 'UC' } }; say 5.uc, ' ', 'a'.uc"#, "UC A\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; my $i = 7; my $s = 'x'; my @r; @r.push((try $i.late) // 'none'); EVAL 'use MONKEY; augment class Any { method late { "any" } }'; @r.push($i.late); @r.push($s.late); EVAL 'use MONKEY; augment class Int { method late { "int" } }'; @r.push($i.late); @r.push($s.late); say @r.join(' ')"#, "none any any int any\n"),
	]

	@Test("augmenting a built-in type reaches its values", arguments: AugmentProgramTests.builtInCases)
	func builtIn(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let whateverCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY; augment class Block { method mb { 1 } }; try (* + 1).mb; say $!.^name"#, "X::Method::NotFound\n")
	]

	@Test("the code a star makes is no block", arguments: AugmentProgramTests.whateverCases)
	func whatever(_ testCase: PrintedCase) {
		withKnownIssue("the code made of a star has the methods of a block") {
			try expectListProgram(testCase)
		}
	}

	static let enumCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-TYPING; enum A <a b>; augment class A { method m { 1 } }; say a.m"#, "1\n")
	]

	@Test("augmenting an enumeration", arguments: AugmentProgramTests.enumCases)
	func enumeration(_ testCase: PrintedCase) {
		withKnownIssue("an enumeration cannot be augmented as a class") {
			try expectListProgram(testCase)
		}
	}

	// Unlike the refusal the language gives, a method that a built-in type
	// already has in native code is replaced here without an error.
	static let nativeMethodCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-TYPING; augment class List { method elems { 42 } }; say 'ok'"#, "ok\n")
	]

	@Test("augment accepts a method a built-in type has natively", arguments: AugmentProgramTests.nativeMethodCases)
	func nativeMethod(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// What augment added stays when the block or routine holding the class is
	// entered again, and when augment itself stands in a loop.
	static let reentryCases: [PrintedCase] = [
		PrintedCase(#"{ class A { method m { 1 } } }; use MONKEY-TYPING; augment class A { method n { 2 } }; for 1..2 { say A.n, A.m }"#, "21\n21\n"),
		PrintedCase(#"for 1..2 { class A { method m { 1 } }; use MONKEY-TYPING; augment class A { method n { 2 } }; say A.n, A.m }"#, "21\n21\n"),
		PrintedCase(#"sub f { class A { method m { 1 } }; use MONKEY-TYPING; augment class A { method n { 2 } }; say A.n, A.m }; f; f"#, "21\n21\n"),
		PrintedCase(#"sub f { class A { method m { 1 } }; A.n ~ A.m }; use MONKEY-TYPING; augment class A { method n { 2 } }; say f(); say f()"#, "21\n21\n"),
		PrintedCase(#"sub f { class A { submethod m { 1 } }; use MONKEY-TYPING; augment class A { submethod n { 2 } }; say A.n, A.m }; f; f"#, "21\n21\n"),
		PrintedCase(#"sub f { class A { multi method m(Int) { 1 } }; use MONKEY-TYPING; augment class A { multi method m(Str) { 2 } }; say A.m(0), A.m('a') }; f; f"#, "12\n12\n"),
		PrintedCase(#"role R { method r { 5 } }; sub f { class A { method m { 1 } }; use MONKEY-TYPING; augment class A does R { }; say A.r, A.m, ' ', A ~~ R }; f; f"#, "51 True\n51 True\n"),
		PrintedCase(#"sub f { class A { method m { 1 } }; use MONKEY-TYPING; augment class A { has $.x = 3; method n { 2 } }; say A.n, A.m }; f; f"#, "21\n21\n"),
		PrintedCase(#"class A { method m { 1 } }; use MONKEY-TYPING; for 1..3 { augment class A { method n { 2 } }; say A.n, A.m }"#, "21\n21\n21\n"),
		PrintedCase(#"use MONKEY-TYPING; for 1..2 { class A { method m { 1 } }; augment class A { multi method k { 'k' } }; say A.m, A.k }"#, "1k\n1k\n"),
		// Classes of a routine get the values of the call, also through a
		// derived class adding a multi candidate.
		PrintedCase(#"sub f($x) { class P { multi method m(Int) { $x } }; class C is P { multi method m(Str) { "s$x" } }; C.m(1) ~ C.m("a") }; say f(1); say f(5)"#, "1s1\n5s5\n"),
	]

	@Test("augmented classes entered again", arguments: AugmentProgramTests.reentryCases)
	func reentry(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let pragmaCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { }; augment class A { method m { 1 } }"#, "X::Syntax::Augment::WithoutMonkeyTyping", "augment not allowed without 'use MONKEY-TYPING'"),
		RaisedCase(#"class A { }; { use MONKEY-TYPING }; augment class A { }"#, "X::Syntax::Augment::WithoutMonkeyTyping", "augment not allowed without 'use MONKEY-TYPING'"),
		RaisedCase(#"class A { }; use MONKEY-SEE-NO-EVAL; augment class A { }"#, "X::Syntax::Augment::WithoutMonkeyTyping", "augment not allowed without 'use MONKEY-TYPING'"),
		RaisedCase(#"class A { }; use MONKEY-TYPING; no MONKEY-TYPING; augment class A { }"#, "X::Syntax::Augment::WithoutMonkeyTyping", "augment not allowed without 'use MONKEY-TYPING'"),
		RaisedCase(#"use MONKEY-TYPING; use MONKEY-SEE-NO-EVAL; class A { }; EVAL 'augment class A { }'"#, "X::Syntax::Augment::WithoutMonkeyTyping", "augment not allowed without 'use MONKEY-TYPING'"),
		RaisedCase(#"augment class NoSuch { }"#, "X::Syntax::Augment::WithoutMonkeyTyping", "augment not allowed without 'use MONKEY-TYPING'"),
	]

	@Test("augment needs the pragma", arguments: AugmentProgramTests.pragmaCases)
	func pragma(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"use MONKEY-TYPING; augment class NoSuch { method m { 1 } }"#, "X::Augment::NoSuchType", "You tried to augment class NoSuch, but it does not exist"),
		RaisedCase(#"use MONKEY-TYPING; augment role NoSuch { }"#, "X::Augment::NoSuchType", "You tried to augment role NoSuch, but it does not exist"),
		RaisedCase(#"use MONKEY-TYPING; augment class { method m { 1 } }"#, "X::Anon::Augment", "Cannot augment anonymous class"),
		RaisedCase(#"use MONKEY-TYPING; role R { }; augment role R { }"#, "X::Syntax::Augment::Illegal", "Cannot augment R because it is closed"),
		RaisedCase(#"use MONKEY-TYPING; role R { }; augment class R { }"#, "X::Syntax::Augment::Illegal", "Cannot augment R because it is closed"),
		RaisedCase(#"use MONKEY-TYPING; module A { }; augment module A { }"#, "X::Syntax::Augment::Illegal", "Cannot augment A because it is closed"),
		RaisedCase(#"use MONKEY-TYPING; package A { }; augment package A { }"#, "X::Syntax::Augment::Illegal", "Cannot augment A because it is closed"),
		RaisedCase(#"use MONKEY-TYPING; subset A of Int; augment class A { }"#, "X::Syntax::Augment::Illegal", "Cannot augment A because it is closed"),
		RaisedCase(#"use MONKEY-TYPING; class A { }; augment role A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"use MONKEY-TYPING; class A { ... }; augment class A { }; class A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"use MONKEY-TYPING; class A { }; augment class A:D { }"#, "X::Syntax::Augment::Adverb", "Cannot put adverbs on a typename when augmenting"),
		RaisedCase(#"use MONKEY-TYPING; class A { }; augment class A:auth<x> { }"#, "X::Syntax::Augment::Adverb", "Cannot put adverbs on a typename when augmenting"),
		RaisedCase(#"use MONKEY-TYPING; class A { }; augment class A:foo { }"#, "X::Syntax::Augment::Adverb", "Cannot put adverbs on a typename when augmenting"),
		RaisedCase(#"use MONKEY-TYPING; class A { }; augment class A is Int { }"#, "X::Comp::AdHoc", "Parents cannot be added to class 'A' after it has been composed"),
		RaisedCase(#"use MONKEY-TYPING; class A { }; augment class A { also is Int }"#, "X::Comp::AdHoc", "Parents cannot be added to class 'A' after it has been composed"),
		RaisedCase(#"use MONKEY-TYPING; class A { }; augment class A; method m { 1 }"#, "X::UnitScope::TooLate", "Too late for unit-scoped class definition;\nPlease use the block form."),
		RaisedCase(#"use MONKEY-TYPING; class A { }; augment my class A { }"#, "X::Syntax::Malformed", "Malformed augment"),
		RaisedCase(#"use MONKEY-TYPING; augment sub f { }"#, "X::Declaration::Scope", "Cannot use 'augment' with sub declaration"),
		RaisedCase(#"use MONKEY-TYPING; class A { method m { 1 } }; augment class A { method m { 2 } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"use MONKEY-TYPING; class A { has $.m }; augment class A { method m { 2 } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"use MONKEY-TYPING; class A { submethod m { 1 } }; augment class A { method m { 2 } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"use MONKEY-TYPING; class A { method m { 1 } }; augment class A { multi method m($x) { 2 } }"#, "X::Comp::AdHoc", "Cannot have a multi candidate for 'm' when an only method is also in the package 'A'"),
		RaisedCase(#"use MONKEY-TYPING; class A { }; augment class A { method m { $!x + 1 } }"#, "X::Attribute::Undeclared", nil),
		RaisedCase(#"supersede class A { method m { 2 } }"#, "X::NYI", nil),
	]

	@Test("what augment refuses", arguments: AugmentProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{use MONKEY-TYPING; augment class NoSuch { }}; say $!.^name, ' ', $!.package-kind, ' ', $!.package"#, "X::Augment::NoSuchType class NoSuch\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{use MONKEY-TYPING; augment class { }}; say $!.^name, ' ', $!.package-kind"#, "X::Anon::Augment class\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{use MONKEY-TYPING; role R { }; augment role R { }}; say $!.^name, ' ', $!.package"#, "X::Syntax::Augment::Illegal R\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{use MONKEY-TYPING; augment sub f { }}; say $!.scope, ' ', $!.declaration"#, "augment sub\n"),
	]

	@Test("the errors of augment carry their fields", arguments: AugmentProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let classAttributeCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { my $.x = 5 }; say A.x"#, "5\n")
	]

	@Test("augment adds a class attribute", arguments: AugmentProgramTests.classAttributeCases)
	func classAttribute(_ testCase: PrintedCase) {
		withKnownIssue("class attributes declared with my are not supported") {
			try expectListProgram(testCase)
		}
	}

	static let privateMethodCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-TYPING; class A { method !p { 3 } }; augment class A { method m { self!p } }; say A.m"#, "3\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { method m { self!p } }; augment class A { method !p { 3 } }; say A.m"#, "3\n"),
	]

	@Test("private methods across augment", arguments: AugmentProgramTests.privateMethodCases)
	func privateMethods(_ testCase: PrintedCase) {
		withKnownIssue("private methods are not supported") {
			try expectListProgram(testCase)
		}
	}

	static let fallbackCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { method FALLBACK($n) { "f$n" } }; say A.zzz"#, "fzzz\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { method FALLBACK($n) { "fb-$n" } }; my @r; for ^3 { @r.push(A.m); EVAL('use MONKEY-TYPING; augment class A { method m { "real" } }') if $_ == 1 }; say @r.join(' ')"#, "fb-m fb-m real\n"),
	]

	@Test("FALLBACK and augment", arguments: AugmentProgramTests.fallbackCases)
	func fallback(_ testCase: PrintedCase) {
		withKnownIssue("FALLBACK written in the language is not called") {
			try expectListProgram(testCase)
		}
	}

	static let metaMethodCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-TYPING; class A { }; augment class A { method ^mm($x) { 7 } }; say A.^mm"#, "7\n")
	]

	@Test("augment adds a method of the metaobject", arguments: AugmentProgramTests.metaMethodCases)
	func metaMethod(_ testCase: PrintedCase) {
		withKnownIssue("methods of the metaobject, declared with ^, are not supported") {
			try expectListProgram(testCase)
		}
	}

	@Test("augment in a later evaluation is seen by the same call site")
	func augmentInTheNextEvaluation() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("class P { method m { 'P' } }; class A is P { }; sub call($o) { $o.m }; say call(A.new)")
		try host.evaluate("use MONKEY-TYPING; augment class A { method m { 'A' ~ callsame } }; say call(A.new)")
		try host.evaluate("say call(A.new)")
		#expect(host.output.text == "P\nAP\nAP\n")
	}

	@Test("a method missing at a call site is found after augment in a later evaluation")
	func missingThenFoundInTheNextEvaluation() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("class A { }; class B is A { }; sub call($o) { (try $o.m) // 'nil' }; say call(B.new)")
		try host.evaluate("use MONKEY-TYPING; augment class A { method m { 'm' } }")
		try host.evaluate("say call(B.new)")
		#expect(host.output.text == "nil\nm\n")
	}

	@Test("augmenting a built-in type in a later evaluation changes a call made before")
	func builtInInTheNextEvaluation() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("sub up($n) { $n.uc }; say up(5)")
		try host.evaluate("use MONKEY-TYPING; augment class Int { method uc { 'mine' } }")
		try host.evaluate("say up(5), ' ', up('a')")
		#expect(host.output.text == "5\nmine A\n")
	}

	@Test("augmenting a built-in type stays within one interpreter")
	func augmentDoesNotReachAnotherInterpreter() throws {
		let first = try CollectedInterpreter()
		try first.evaluate("use MONKEY-TYPING; augment class Int { method only-here { 1 } }; say 5.only-here")
		let second = try CollectedInterpreter(sharingSlotWith: first)
		let error = try raisedError(second.interpreter, "say 5.only-here")
		#expect(first.output.text == "1\n")
		#expect(error.typeName == "X::Method::NotFound", "\(error.message)")
	}
}
