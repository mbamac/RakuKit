// Names of types written with letters outside ASCII, the parts and the forms
// of a `Version`, and the native `str` variable.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit.

import RakuKit
import Testing

@Suite("Programs: names, versions and native strings")
struct NamesVersionsAndStrProgramTests {
	static let nameCases: [PrintedCase] = [
		PrintedCase("class Ünï { }; say Ünï.^name; say Ünï.WHAT; say Ünï.new.^name; sub f(Ünï $x) { $x.^name }; say f(Ünï.new)", "Ünï\n(Ünï)\nÜnï\nÜnï\n"),
		PrintedCase("role Rölé { method m { 5 } }; class Çlass does Rölé { }; say Rölé.^name; say Çlass.new.m; say Çlass.new ~~ Rölé; say Çlass.^name", "Rölé\n5\nTrue\nÇlass\n"),
		PrintedCase("class 日本 { }; say 日本.^name; say 日本.new.WHAT; say 日本.new.raku", "日本\n(日本)\n日本.new\n"),
		PrintedCase("class Ünï { has $.é = 3 }; say Ünï.new.é; say Ünï.new.raku", "3\nÜnï.new(é => 3)\n"),
	]

	@Test("a class or a role named with letters outside ASCII keeps its name everywhere", arguments: NamesVersionsAndStrProgramTests.nameCases)
	func names(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let versionCases: [PrintedCase] = [
		PrintedCase("my $v = v1.2.3; say $v.parts; say $v.Str; say $v.gist; say $v.raku; say $v.plus; say $v.whatever", "(1 2 3)\n1.2.3\nv1.2.3\nv1.2.3\nFalse\nFalse\n"),
		PrintedCase("my $v = v1.2.*; say $v.parts; say $v.Str; say $v.gist; say $v.raku; say $v.plus; say $v.whatever", "(1 2 *)\n1.2.*\nv1.2.*\nv1.2.*\nFalse\nTrue\n"),
		PrintedCase("my $v = v1.2+; say $v.parts; say $v.Str; say $v.gist; say $v.raku; say $v.plus; say $v.whatever", "(1 2)\n1.2+\nv1.2+\nv1.2+\nTrue\nFalse\n"),
		PrintedCase("my $v = v1.0-; say $v.parts; say $v.Str; say $v.raku; say $v.plus; say $v.whatever", "(1 0)\n1.0-\nv1.0-\nFalse\nFalse\n"),
		PrintedCase("my $v = v1.*; say $v.parts; say $v.Str; say $v.raku; say $v.whatever", "(1 *)\n1.*\nv1.*\nTrue\n"),
		PrintedCase("my $v = v1.2.3; say $v.parts.elems; say $v.WHAT; say $v.Str.WHAT; say $v.parts[0].WHAT; my $w = v1.2.a; say $w.parts[2].WHAT; say $w.parts", "3\n(Version)\n(Str)\n(Int)\n(Str)\n(1 2 a)\n"),
		PrintedCase("say v1.2.3 ~~ v1.2+; say v1.2.3 ~~ v1.2.*; say v1.2.3 ~~ v1.3+; say v1.2.3 ~~ v1.3.*; say v1.1 ~~ v1.2-", "True\nTrue\nFalse\nFalse\nTrue\n"),
		PrintedCase("say Version.new(\"1.2.3\").parts; say Version.new(\"1.2.*\").whatever; say Version.new(\"1.2+\").plus; say Version.new(\"1.2.a\").parts; say Version.new(\"1.2.3\").raku", "(1 2 3)\nTrue\nTrue\n(1 2 a)\nv1.2.3\n"),
	]

	@Test("a version is split into parts and has the forms of its text, with the marks of a range", arguments: NamesVersionsAndStrProgramTests.versionCases)
	func versions(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let strCases: [PrintedCase] = [
		PrintedCase("my str $s; say $s; say $s.WHAT; say $s.chars", "\n(Str)\n0\n"),
		PrintedCase("my str $s = \"abc\"; $s = $s ~ \"d\"; say $s; say $s.WHAT; say $s.chars; say $s.uc", "abcd\n(Str)\n4\nABCD\n"),
		PrintedCase("my str $s; $s = \"x\"; $s ~= \"y\"; say $s; say $s eq \"xy\"", "xy\nTrue\n"),
	]

	@Test("a native str variable starts empty, takes a string and has the type Str when read", arguments: NamesVersionsAndStrProgramTests.strCases)
	func nativeStr(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
