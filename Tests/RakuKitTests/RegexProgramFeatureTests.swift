// Regexes that hold code, values of the program and regexes of their own, as a
// host sees the result of the whole program: blocks that see `$/` and the
// captures made so far, assertions of code, counts from code, variables and
// blocks put into a pattern, and `regex`, `token` and `rule` declarations
// called from another regex. The interpreter has its built-in library here;
// these programs use it (`~$/`, `.push`, `$<x>`).
//
// Expected values come from running the language; the programs are in
// `Tests/Vectors/regex-engine/cases-code.txt`, and `run-cases.raku` there
// prints their values.

import RakuKit
import Testing

/// Reads whatever the one matching accessor of a value gives.
private func shown(_ value: RakuValue) -> SimpleValueCase.Expected {
	if let int = value.int {
		return .int(int)
	}
	if let double = value.double {
		return .double(double)
	}
	if let string = value.string {
		return .string(string)
	}
	if let bool = value.bool {
		return .bool(bool)
	}
	return .none
}

@Suite("Regex: code, interpolation and regexes of their own")
struct RegexProgramFeatureTests {
	static let cases: [SimpleValueCase] = [
		// A block sees the match so far, and what it counts shows how often it ran
		SimpleValueCase("my $s = ''; 'abc' ~~ /(a) { $s = ~$0 } b/; $s", .string("a")),
		SimpleValueCase("my $s = ''; 'abc' ~~ /a { $s = ~$/ } b/; $s", .string("a")),
		SimpleValueCase("my $c = 0; 'aaab' ~~ /a+ { $c++ } b/; $c", .int(1)),
		// Backtracking runs the block again, and the block sees the captures after the step back
		SimpleValueCase("my $c = 0; 'aab' ~~ /a* { $c++ } a b/; $c", .int(2)),
		SimpleValueCase("my @s; 'ab' ~~ /(a) { @s.push(~$0) } (b) { @s.push(~$1) }/; @s.join(',')", .string("a,b")),
		// Assertions of code
		SimpleValueCase("'abc' ~~ /<?{ True }> a/; ~$/", .string("a")),
		SimpleValueCase("('abc' ~~ /<?{ 1 == 2 }> a/).defined", .bool(false)),
		SimpleValueCase("'abc' ~~ /<!{ 1 == 2 }> a/; ~$/", .string("a")),
		SimpleValueCase("('abc' ~~ /<!{ 1 == 1 }> a/).defined", .bool(false)),
		SimpleValueCase("'abc' ~~ /a <?{ $/.Str eq 'a' }> b/; ~$/", .string("ab")),
		// A count from code
		SimpleValueCase("my $n = 2; 'aaaa' ~~ /a ** {$n}/; ~$/", .string("aa")),
		SimpleValueCase("'aaaa' ~~ /a ** {1}/; ~$/", .string("a")),
		// A variable is matched as text; in angle brackets as a pattern
		SimpleValueCase("my $v = 'b+'; ('abbc' ~~ /a $v/).defined", .bool(false)),
		SimpleValueCase("my $v = 'b+'; 'ab+c' ~~ /a $v/; ~$/", .string("ab+")),
		SimpleValueCase("my $v = 'b+'; 'abbc' ~~ /a <$v>/; ~$/", .string("abb")),
		SimpleValueCase("'abbc' ~~ /a <{ 'b+' }>/; ~$/", .string("abb")),
		SimpleValueCase("my $r = /b+/; 'abbc' ~~ /a <$r>/; ~$/", .string("abb")),
		SimpleValueCase("my $r = /b+/; 'abbc' ~~ /a $r/; ~$/", .string("abb")),
		SimpleValueCase("my $x = 'b'; 'abbc' ~~ /a $x+/; ~$/", .string("abb")),
		SimpleValueCase("my $x = 'b'; 'abbc' ~~ /a $x ** 2/; ~$/", .string("abb")),
		// An array is the alternatives of its elements, the longest first with `|`
		SimpleValueCase("my @a = 'a', 'ab', 'abc'; 'abcd' ~~ /@a/; ~$/", .string("abc")),
		SimpleValueCase("my @a = 'a', 'ab'; 'abcd' ~~ /<@a>/; ~$/", .string("ab")),
		SimpleValueCase("my @a = 'ab', 'a'; 'abcd' ~~ /@a/; ~$/", .string("ab")),
		SimpleValueCase("my @a = 'a', 'ab'; 'abcd' ~~ /@a c/; ~$/", .string("abc")),
		// Regexes of their own
		SimpleValueCase("my regex x { b+ }; 'abbc' ~~ /a <x>/; ~$/", .string("abb")),
		SimpleValueCase("my regex x { b+ }; 'abbc' ~~ /a <x>/; ~$<x>", .string("bb")),
		SimpleValueCase("my token t { b+ }; 'abbc' ~~ /a <t>/; ~$/", .string("abb")),
		SimpleValueCase("my token t { b+ }; ('abbc' ~~ /a <t> b/).defined", .bool(false)),
		SimpleValueCase("my rule r { a b }; 'a b' ~~ /<r>/; ~$/", .string("a b")),
		SimpleValueCase("my regex x { b+ }; 'abbc' ~~ /a <&x>/; ~$/", .string("abb")),
		SimpleValueCase("my regex x { b+ }; 'abbc' ~~ /a <&x>/; ($/<x>).defined", .bool(false)),
		SimpleValueCase("my regex x { b }; 'abbc' ~~ /a <x>+/; ~$/", .string("abb")),
		SimpleValueCase("my regex x { b }; 'abbc' ~~ /a <x>+/; $/<x>.elems", .int(2)),
		SimpleValueCase("my regex x { (b) }; 'abbc' ~~ /a <x>/; ~$<x>[0]", .string("b")),
		SimpleValueCase("my regex x { b }; my regex y { <x>+ }; 'abbc' ~~ /a <y>/; ~$/", .string("abb")),
		// A regex of the program wins over the built-in rule of the same name
		SimpleValueCase("my regex alpha { x }; 'xa' ~~ /<alpha>/; ~$/", .string("x")),
		// `before` and `after` without a question mark capture, with no width
		SimpleValueCase("'ab' ~~ /a <before b>/; ~$/", .string("a")),
		SimpleValueCase("'ab' ~~ /a <before b>/; ~$<before>", .string("")),
		SimpleValueCase("'ab' ~~ /a <before b>/; $<before>.from", .int(1)),
		SimpleValueCase("'ab' ~~ /<after a> b/; $<after>.defined", .bool(true)),
		// A regex that backtracks into what a regex of its own matched: the ends of the text it
		// took are given back, as the language does
		SimpleValueCase("my regex r { b+ }; 'abbc' ~~ /a <r> b/; ~$/", .string("abb")),
		// The captures of the last match as variables, in a string, and in a block
		SimpleValueCase("'abc' ~~ /(a)(b)/; ~$0", .string("a")),
		SimpleValueCase("'abc' ~~ /(a)(b)/; ~$1", .string("b")),
		SimpleValueCase("'abc' ~~ /(a)(b)/; \"$0-$1\"", .string("a-b")),
		SimpleValueCase("'abc' ~~ /$<x>=(b)/; ~$<x>", .string("b")),
		SimpleValueCase("'abc' ~~ /$<x>=(b)/; \"[$<x>]\"", .string("[b]")),
		SimpleValueCase("'abab' ~~ /[(a)b]+/; ~$0[1]", .string("a")),
		SimpleValueCase("my $s = ''; 'abc' ~~ /(a) { $s = \"<$0>\" } b/; $s", .string("<a>")),
		SimpleValueCase("my $s = ''; 'abc' ~~ /(a) { $s = ~$0 ~ ~$/ } b/; $s", .string("aa")),
		// `$/` in a block of a program that never writes `$/` itself
		SimpleValueCase("my $s = ''; 'abc' ~~ /a { $s = ~$/ } b/; $s", .string("a")),
		SimpleValueCase("my $s = ''; 'abc' ~~ /<?{ $s = 'x'; True }> a/; $s", .string("x")),
		SimpleValueCase("sub f { my $s = ''; 'abc' ~~ /a { $s = ~$/ } b/; $s }; f()", .string("a")),
		SimpleValueCase("sub f { 'abc' ~~ /a { 1 } b/; ~$/ }; f()", .string("ab")),
		// A position in the text
		SimpleValueCase("'abcd' ~~ /a <at(1)> b/; ~$/", .string("ab")),
		SimpleValueCase("('abcd' ~~ /a <at(2)> b/).defined", .bool(false)),
		SimpleValueCase("'abcd' ~~ /a <?at(1)> b/; ~$/", .string("ab")),
		SimpleValueCase("'abcd' ~~ /a <!at(2)> b/; ~$/", .string("ab")),
		SimpleValueCase("('abcd' ~~ /a <!at(1)> b/).defined", .bool(false)),
		SimpleValueCase("'abcd' ~~ /<at(2)> c/; $/.from", .int(2)),
		SimpleValueCase("'abcd' ~~ /<at(0)> a/; ~$/", .string("a")),
		// Going back into a regex of its own, a variable or an array: the match gives up what the rest needs
		SimpleValueCase("my regex r { b+ }; 'abbbc' ~~ /a <r> bb/; ~$/", .string("abbb")),
		SimpleValueCase("my regex r { b+ }; 'abbbbc' ~~ /a <r> bb c/; ~$/", .string("abbbbc")),
		SimpleValueCase("my regex r { b+ }; ('abbc' ~~ /a <r> bb/).defined", .bool(false)),
		SimpleValueCase("my regex r { b+ }; ('abbc' ~~ /a <r> bbb/).defined", .bool(false)),
		SimpleValueCase("my regex r { b* }; 'abbc' ~~ /a <r> b b c/; ~$/", .string("abbc")),
		SimpleValueCase("my regex r { b+ }; 'abbc' ~~ /a [<r> b]/; ~$/", .string("abb")),
		SimpleValueCase("my regex r { b+ }; 'abbbc' ~~ /a <&r> bb/; ~$/", .string("abbb")),
		SimpleValueCase("my regex q { b+ }; my regex r { <q> b }; 'abbbbc' ~~ /a <r> bb c/; ~$/", .string("abbbbc")),
		SimpleValueCase("my regex q { b+ }; my regex r { <q> b }; ('abbbc' ~~ /a <r> bb/).defined", .bool(false)),
		SimpleValueCase("my $v = 'bb'; 'abbbc' ~~ /a $v b/; ~$/", .string("abbb")),
		SimpleValueCase("my @a = 'bb', 'b'; 'abbc' ~~ /a @a b/; ~$/", .string("abb")),
		SimpleValueCase("my @a = 'bb', 'b'; 'abbbc' ~~ /a @a bb/; ~$/", .string("abbb")),
		SimpleValueCase("my @a = 'bb', 'b'; ('abbc' ~~ /a @a bb/).defined", .bool(false)),
		SimpleValueCase("my $v = 'b+'; 'abbbc' ~~ /a <$v> bb/; ~$/", .string("abbb")),
		SimpleValueCase("my $v = 'b+'; 'abbbbc' ~~ /a <$v> bb c/; ~$/", .string("abbbbc")),
		// No going back into a token or a rule, or after a colon, or under :r
		SimpleValueCase("my token t { b+ }; ('abbc' ~~ /a <t> b/).defined", .bool(false)),
		SimpleValueCase("my rule t { b+ }; ('abbc' ~~ /a <t> b/).defined", .bool(false)),
		SimpleValueCase("my regex r { b+ }; ('abbc' ~~ /a <r>: b/).defined", .bool(false)),
		SimpleValueCase("my regex r { b+ }; ('abbc' ~~ /:r a <r> b/).defined", .bool(false)),
	]

	@Test("a regex with code, interpolation or regexes of its own gives what the language gives", arguments: RegexProgramFeatureTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate(testCase.source)
		#expect(shown(value) == testCase.expected, "\(testCase.testDescription)")
	}
}
