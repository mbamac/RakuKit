// A regex in a condition matches against `$_`: the literal in every place
// that tests truth, and a regex kept in a variable or returned by `||`.
//
// Expected values come from running the language, not from the code under
// test. In each program `$_` does not match, unless it says otherwise.

import RakuKit
import Testing

@Suite("Programs: a regex literal as a condition")
struct RegexConditionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("$_ = 'xyz'; if /a/ { say 'yes' } else { say 'no' }", "no\n"),
		PrintedCase("$_ = 'abc'; if /a/ { say 'yes', ' ', $/ } else { say 'no' }", "yes ｢a｣\n"),
		PrintedCase("$_ = 'xyz'; if 0 { } elsif /a/ { say 'yes' } else { say 'no' }", "no\n"),
		PrintedCase("$_ = 'xyz'; unless /a/ { say 'no' }", "no\n"),
		PrintedCase("$_ = 'aaa'; my $n = 0; while /a/ { $n++; $_ = $_.substr(1) }; say $n", "3\n"),
		PrintedCase("$_ = 'xyz'; my $n = 0; while /a/ { $n++; last }; say $n", "0\n"),
		PrintedCase("$_ = 'xyz'; my $n = 0; until /a/ { $n++; $_ ~= 'a' }; say $n", "1\n"),
		PrintedCase("$_ = 'xyz'; my $n = 0; repeat { $n++ } while /a/; say $n", "1\n"),
		PrintedCase("$_ = 'xyz'; say 'yes' if /a/; say 'no' unless /a/", "no\n"),
		PrintedCase("$_ = 'xyz'; say so /a/; say so(/a/); say ?/a/; say !/a/; say not /a/; say not(/a/)", "False\nFalse\nFalse\nTrue\nTrue\nTrue\n"),
		PrintedCase("$_ = 'abc'; say so /a/; say so(/b/); say ?/c/; say !/a/", "True\nTrue\nTrue\nFalse\n"),
		PrintedCase("$_ = 'xyz'; say /a/ ?? 1 !! 2; $_ = 'a'; say /a/ ?? 1 !! 2", "2\n1\n"),
		PrintedCase("for <b a> { say so /a/ }", "False\nTrue\n"),
	]

	@Test("a literal in a condition matches the topic", arguments: RegexConditionProgramTests.cases)
	func conditions(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a regex object tested for truth")
struct RegexBoolProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("$_ = 'xyz'; my $r = /a/; say so $r; say ?$r; say !$r; if $r { say 'yes' } else { say 'no' }", "False\nFalse\nTrue\nno\n"),
		PrintedCase("$_ = 'a'; my $r = /a/; say so $r; say $r.Bool; say $/", "True\nTrue\n｢a｣\n"),
		PrintedCase("$_ = 'xyz'; say (/a/ || 5); $_ = 'a'; say (/a/ || 5).^name", "5\nRegex\n"),
		PrintedCase("$_ = 'xyz'; say (/a/ && 5).^name; say so (0 || /a/)", "Regex\nFalse\n"),
		PrintedCase("$_ = 'xyz'; say so (/a/ and 1); say (/a/ or 'other')", "False\nother\n"),
	]

	@Test("Bool of a regex matches the topic of the caller", arguments: RegexBoolProgramTests.cases)
	func objects(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
