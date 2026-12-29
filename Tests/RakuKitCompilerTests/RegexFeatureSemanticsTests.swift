// What compiled regexes do with the forms beyond a sequence of atoms:
// alternatives that take the longest match or the first, conjunctions,
// captures by position and by name, captures made in repetitions, greedy,
// frugal and ratchet backtracking, counted repetitions and separators,
// modifiers, word boundaries, the markers of the text of a match, lookaround,
// character classes, and the forms that are refused. Every test that runs a
// program runs it in both heap modes, so the match objects are built while
// the collector runs before every allocation too.
//
// Expected values come from running the language; the programs are in
// `Tests/Vectors/regex-engine/cases.txt` and `run-cases.raku` there prints
// their values. The cases that differ on purpose are named in the comments.
// A match object is read through `.Str`, `.from`, `.to` or `.gist`; a match
// that failed is `.nilValue`.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

@Suite("Compiled programs: regex alternatives and conjunctions")
struct RegexAlternativeSemanticsTests {
	static let values: [ValueCase] = [
		// `|` takes the longest start, `||` the first branch that matches
		ValueCase(#"'abc' ~~ /a|ab/; $/.Str"#, "ab"),
		ValueCase(#"'abc' ~~ /a||ab/; $/.Str"#, "a"),
		ValueCase(#"'abcd' ~~ /ab|abc|a/; $/.Str"#, "abc"),
		ValueCase(#"'abc' ~~ /| a | ab/; $/.Str"#, "ab"),
		ValueCase(#"'abc' ~~ /x|abc/; $/.Str"#, "abc"),
		ValueCase(#"'abc' ~~ /x||y/"#, .nilValue),
		ValueCase(#"'foobar' ~~ /foo|foobar/; $/.Str"#, "foobar"),
		ValueCase(#"'abd' ~~ /ab[c|d]/; $/.Str"#, "abd"),
		ValueCase(#"'abcd' ~~ /a [b|bc] d/; $/.Str"#, "abcd"),
		ValueCase(#"'abc' ~~ /a [b|bc] c/; $/.Str"#, "abc"),
		ValueCase(#"'abc' ~~ /a [b || bc] c/; $/.Str"#, "abc"),
		ValueCase(#"'abab' ~~ /[a|b]+/; $/.Str"#, "abab"),
		ValueCase(#"'abcab' ~~ /[ab|abc]+ $/; $/.Str"#, "abcab"),
		ValueCase(#"'aab' ~~ /a* | a+ b/; $/.Str"#, "aab"),
		// What is tried first decides the match when the second branch could match too
		ValueCase(#"'abc' ~~ /[a||ab] c/; $/.Str"#, "abc"),
		// Conjunctions: every branch matches the same text
		ValueCase(#"'ab' ~~ /a & b/"#, .nilValue),
		ValueCase(#"'abc' ~~ /<alpha>+ & ab/; $/.Str"#, "ab"),
		ValueCase(#"'abc' ~~ /\w+ && ab/; $/.Str"#, "ab"),
		ValueCase(#"'abc' ~~ /a & a/; $/.Str"#, "a"),
		// A branch that is empty between two separators never matches
		ValueCase(#"'a' ~~ /a&|b/"#, .nilValue),
		ValueCase(#"'b' ~~ /a&|b/; $/.Str"#, "b"),
		// Captures follow the branch that matched; both branches number from the same place
		ValueCase(#"'ab' ~~ /(a)|(b)/; $/.gist"#, "｢a｣\n 0 => ｢a｣"),
		ValueCase(#"'b' ~~ /(a)|(b)/; $/.gist"#, "｢b｣\n 0 => ｢b｣"),
		ValueCase(#"'abc' ~~ /(a)|(ab)/; $/.gist"#, "｢ab｣\n 0 => ｢ab｣"),
		// A capture made in a branch that failed is not in the match
		ValueCase(#"'ab' ~~ /[(a)x]|(a)b/; $/.gist"#, "｢ab｣\n 0 => ｢a｣"),
		ValueCase(#"'ab' ~~ /[(a)|(b)]+/; $/.gist"#, "｢ab｣\n 0 => ｢a｣\n 0 => ｢b｣"),
	]

	@Test("a regex with alternatives gives the match of the branch the rules pick", arguments: HeapMode.allCases, RegexAlternativeSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

@Suite("Compiled programs: regex captures")
struct RegexCaptureSemanticsTests {
	static let values: [ValueCase] = [
		// By position
		ValueCase(#"'abc' ~~ /(a)(b)/; $/.gist"#, "｢ab｣\n 0 => ｢a｣\n 1 => ｢b｣"),
		ValueCase(#"'abc' ~~ /((a)(b))c/; $/.gist"#, "｢abc｣\n 0 => ｢ab｣\n  0 => ｢a｣\n  1 => ｢b｣"),
		ValueCase(#"'aab' ~~ /(a+)(a)b/; $/.gist"#, "｢aab｣\n 0 => ｢a｣\n 1 => ｢a｣"),
		ValueCase(#"'ab' ~~ /$1=(a)(b)/; $/.gist"#, "｢ab｣\n 1 => ｢a｣\n 2 => ｢b｣"),
		// By name
		ValueCase(#"'abc' ~~ /$<x>=(a)b/; $/.gist"#, "｢ab｣\n x => ｢a｣"),
		ValueCase(#"'abc' ~~ /<x=.alpha>/; $/.gist"#, "｢a｣\n x => ｢a｣"),
		ValueCase(#"'abc' ~~ /<alpha>/; $/.gist"#, "｢a｣\n alpha => ｢a｣"),
		ValueCase(#"'ab' ~~ /$<x>=[a]b/; $/.gist"#, "｢ab｣\n x => ｢a｣"),
		ValueCase(#"'aXb' ~~ /(a) $<n>=(X) (b)/; $/.gist"#, "｢aXb｣\n 0 => ｢a｣\n n => ｢X｣\n 1 => ｢b｣"),
		ValueCase(#"'foo=1' ~~ /$<k>=\w+ '=' $<v>=\d+/; $/.gist"#, "｢foo=1｣\n k => ｢foo｣\n v => ｢1｣"),
		ValueCase(#"'foo=1' ~~ /$<k>=[\w+] '=' $<v>=[\d+]/; $/.gist"#, "｢foo=1｣\n k => ｢foo｣\n v => ｢1｣"),
		// Under a quantifier that allows more than one turn a capture is a list
		ValueCase(#"'ab' ~~ /<alpha> <alpha>/; $/.gist"#, "｢ab｣\n alpha => ｢a｣\n alpha => ｢b｣"),
		ValueCase(#"'aaa' ~~ /(a)+/; $/.gist"#, "｢aaa｣\n 0 => ｢a｣\n 0 => ｢a｣\n 0 => ｢a｣"),
		ValueCase(#"'aaa' ~~ /(a)*/; $/.gist"#, "｢aaa｣\n 0 => ｢a｣\n 0 => ｢a｣\n 0 => ｢a｣"),
		ValueCase(#"'aa' ~~ /$<x>=(a)+/; $/.gist"#, "｢aa｣\n x => ｢a｣\n x => ｢a｣"),
		ValueCase(#"'ab' ~~ /<alpha> ** 2/; $/.gist"#, "｢ab｣\n alpha => ｢a｣\n alpha => ｢b｣"),
		ValueCase(#"'aaa' ~~ /(a) ** 2/; $/.gist"#, "｢aa｣\n 0 => ｢a｣\n 0 => ｢a｣"),
		ValueCase(#"'abc' ~~ /(<[a..c]>) ** 2/; $/.gist"#, "｢ab｣\n 0 => ｢a｣\n 0 => ｢b｣"),
		ValueCase(#"'abab' ~~ /(a(b))+/; $/.gist"#, "｢abab｣\n 0 => ｢ab｣\n  0 => ｢b｣\n 0 => ｢ab｣\n  0 => ｢b｣"),
		ValueCase(#"'a1b2' ~~ /[<alpha> (\d)]+/; $/.gist"#, "｢a1b2｣\n alpha => ｢a｣\n 0 => ｢1｣\n alpha => ｢b｣\n 0 => ｢2｣"),
		ValueCase(#"'1,2,3' ~~ /(\d)+ % ','/; $/.gist"#, "｢1,2,3｣\n 0 => ｢1｣\n 0 => ｢2｣\n 0 => ｢3｣"),
		// A quantifier that takes no turn leaves no capture
		ValueCase(#"'b' ~~ /(a)*b/; $/.gist"#, "｢b｣"),
		ValueCase(#"'ab' ~~ /(a)?b/; $/.gist"#, "｢ab｣\n 0 => ｢a｣"),
		ValueCase(#"'b' ~~ /(a)?b/; $/.gist"#, "｢b｣"),
		ValueCase(#"'ab' ~~ /(a)+ (b)/; $/.gist"#, "｢ab｣\n 0 => ｢a｣\n 1 => ｢b｣"),
		// Backtracking takes back the captures of the turns it gives up
		ValueCase(#"'aab' ~~ /(a)* a b/; $/.gist"#, "｢aab｣\n 0 => ｢a｣"),
		// A capture marker moves the start and the end of the match
		ValueCase(#"'foobar' ~~ /foo <( bar )>/; $/.Str"#, "bar"),
		ValueCase(#"'foobar' ~~ /foo <( bar )>/; $/.from"#, 3),
		ValueCase(#"'foobar' ~~ /foo <( bar )>/; $/.gist"#, "｢bar｣"),
		ValueCase(#"'abcd' ~~ /a <( b )> c/; $/.to"#, 2),
		ValueCase(#"'xay' ~~ /<( a )>/; $/.from"#, 1),
		ValueCase(#"'xay' ~~ /<( a )>/; $/.to"#, 2),
		ValueCase(#"'foobar' ~~ /fo(o) <( bar )>/; $/.gist"#, "｢bar｣\n 0 => ｢o｣"),
		// What stands between an opening and its closing
		ValueCase(#"'(abc)' ~~ /'(' ~ ')' \w+/; $/.Str"#, "(abc)"),
	]

	@Test("a regex with captures gives the match with them in its place", arguments: HeapMode.allCases, RegexCaptureSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

@Suite("Compiled programs: regex repetitions")
struct RegexRepetitionSemanticsTests {
	static let values: [ValueCase] = [
		// Counts and ranges
		ValueCase(#"'aaaa' ~~ /a ** 2/; $/.Str"#, "aa"),
		ValueCase(#"'aaaa' ~~ /a ** 2..3/; $/.Str"#, "aaa"),
		ValueCase(#"'aaaa' ~~ /a ** 2..*/; $/.Str"#, "aaaa"),
		ValueCase(#"'a' ~~ /a ** 2/"#, .nilValue),
		ValueCase(#"'aaaa' ~~ /a ** ^3/; $/.Str"#, "aa"),
		ValueCase(#"'aaaa' ~~ /a **? 2..3/; $/.Str"#, "aa"),
		ValueCase(#"'aaaa' ~~ /a ** 0..2 a/; $/.Str"#, "aaa"),
		ValueCase(#"'aaaa' ~~ /^ a ** 4 $/; $/.Str"#, "aaaa"),
		ValueCase(#"'aaaa' ~~ /a ** 2^..5/; $/.Str"#, "aaaa"),
		ValueCase(#"'aaaa' ~~ /a ** 2..^4/; $/.Str"#, "aaa"),
		ValueCase(#"'aaa' ~~ /^ a ** 2..3 $/; $/.Str"#, "aaa"),
		ValueCase(#"'aaaa' ~~ /^ a ** 2..3 $/"#, .nilValue),
		ValueCase(#"'aaa' ~~ /a ** 2 a/; $/.Str"#, "aaa"),
		ValueCase(#"'aaaa' ~~ /^ [a ** 1..2]+ $/; $/.Str"#, "aaaa"),
		ValueCase(#"'abc' ~~ /<[a..c]> ** 2/; $/.Str"#, "ab"),
		ValueCase(#"'ab' ~~ /<:Ll> ** 2/; $/.Str"#, "ab"),
		// Separators
		ValueCase(#"'1,2,3' ~~ /\d+ % ','/; $/.Str"#, "1,2,3"),
		ValueCase(#"'1,2,3,' ~~ /\d+ % ','/; $/.Str"#, "1,2,3"),
		ValueCase(#"'1,2,3,' ~~ /\d+ %% ','/; $/.Str"#, "1,2,3,"),
		ValueCase(#"'1,,2' ~~ /\d+ % ','/; $/.Str"#, "1"),
		ValueCase(#"'x' ~~ /\d* % ','/; $/.Str"#, ""),
		ValueCase(#"'a,b,c' ~~ /<alpha> ** 2..3 % ','/; $/.Str"#, "a,b,c"),
		ValueCase(#"'1,2,3' ~~ /^ \d+ % ',' $/; $/.Str"#, "1,2,3"),
		ValueCase(#"'1, 2' ~~ /\d+ % [',' \s*]/; $/.Str"#, "1, 2"),
		// Greedy, frugal and ratchet
		ValueCase(#"'aaa' ~~ /a+?/; $/.Str"#, "a"),
		ValueCase(#"'aaab' ~~ /a*?b/; $/.Str"#, "aaab"),
		ValueCase(#"'aab' ~~ /a+: ab/"#, .nilValue),
		ValueCase(#"'aab' ~~ /a+ ab/; $/.Str"#, "aab"),
		ValueCase(#"'aab' ~~ /:r a+ ab/"#, .nilValue),
		ValueCase(#"'aab' ~~ /:r a+! ab/; $/.Str"#, "aab"),
		ValueCase(#"'aab' ~~ /:r a+? ab/; $/.Str"#, "aab"),
		ValueCase(#"'aab' ~~ /:r (a+) ab/"#, .nilValue),
		ValueCase(#"'abc' ~~ /:r [a||ab] c/"#, .nilValue),
		ValueCase(#"'abc' ~~ /[a||ab] c/; $/.Str"#, "abc"),
		ValueCase(#"'aab' ~~ /[a+] ab/; $/.Str"#, "aab"),
		// An atom that matches the empty text does not repeat for ever
		ValueCase(#"'' ~~ /a*/; $/.Str"#, ""),
		ValueCase(#"'b' ~~ /a*/; $/.from"#, 0),
		ValueCase(#"'baaa' ~~ /a+/; $/.from"#, 1),
		ValueCase(#"'a' ~~ /[<?before a>]**2 a/; $/.Str"#, "a"),
		// These three loop in the language this one follows; here the first turn that takes
		// no text is the last one.
		ValueCase(#"'a' ~~ /[<?before a>]* a/; $/.Str"#, "a"),
		ValueCase(#"'a' ~~ /[<?before a>]+ a/; $/.Str"#, "a"),
		ValueCase(#"'b' ~~ /[<!before a>]* b/; $/.Str"#, "b"),
	]

	@Test("a repetition takes as many turns as its bounds and its way of backtracking allow", arguments: HeapMode.allCases, RegexRepetitionSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

@Suite("Compiled programs: regex modifiers, boundaries and lookaround")
struct RegexPositionSemanticsTests {
	static let values: [ValueCase] = [
		// :i, :m and :s
		ValueCase(#"'ABC' ~~ /:i abc/; $/.Str"#, "ABC"),
		ValueCase(#"'aB' ~~ /a :i b/; $/.Str"#, "aB"),
		ValueCase(#"'Ab' ~~ /[:i a] b/; $/.Str"#, "Ab"),
		ValueCase(#"'AB' ~~ /[:i a] b/"#, .nilValue),
		ValueCase(#"'Ab' ~~ /:i a :!i b/; $/.Str"#, "Ab"),
		ValueCase(#"'AB' ~~ /:i a :!i b/"#, .nilValue),
		ValueCase(#"'ABC' ~~ rx:i/abc/; $/.Str"#, "ABC"),
		ValueCase(#"'ABC' ~~ /:i <[a..c]>+/; $/.Str"#, "ABC"),
		ValueCase("'\u{E9}' ~~ /:m e/; $/.Str", "\u{E9}"),
		ValueCase(#"'a  b' ~~ /:s a b/; $/.Str"#, "a  b"),
		ValueCase(#"'ab' ~~ /:s a b/"#, .nilValue),
		ValueCase(#"'a b c' ~~ /:s a b c/; $/.Str"#, "a b c"),
		// Word boundaries
		ValueCase(#"'foo bar' ~~ /<< bar/; $/.from"#, 4),
		ValueCase(#"'foo bar' ~~ /foo >>/; $/.Str"#, "foo"),
		ValueCase(#"'foobar' ~~ /foo >>/"#, .nilValue),
		ValueCase("'foo bar' ~~ /\u{AB} bar \u{BB}/; $/.Str", "bar"),
		ValueCase(#"'a b' ~~ /<|w> b/; $/.from"#, 2),
		ValueCase(#"'ab' ~~ /a <!|w> b/; $/.Str"#, "ab"),
		// Looking in front of the position
		ValueCase(#"'ab' ~~ /a <?before b>/; $/.Str"#, "a"),
		ValueCase(#"'ac' ~~ /a <?before b>/"#, .nilValue),
		ValueCase(#"'ab ac' ~~ /a <!before b>/; $/.from"#, 3),
		ValueCase(#"'aaa' ~~ /a <!before a>/; $/.from"#, 2),
		ValueCase(#"'ab' ~~ /<!before b> a/; $/.Str"#, "a"),
		ValueCase(#"'a' ~~ /^ <?before a> a $/; $/.Str"#, "a"),
		ValueCase(#"'ab' ~~ /<?before a><?before ab> \w+/; $/.Str"#, "ab"),
		ValueCase(#"'ab' ~~ /<![a]> b/; $/.from"#, 1),
		ValueCase(#"'ab' ~~ /<?[a]> a/; $/.Str"#, "a"),
		ValueCase(#"'a' ~~ /<?> a/; $/.Str"#, "a"),
		ValueCase(#"'a' ~~ /<!> a/"#, .nilValue),
		// Looking behind it: the pattern is matched forwards from every start that could end there
		ValueCase(#"'ab' ~~ /<?after a> b/; $/.from"#, 1),
		ValueCase(#"'xb ab' ~~ /<?after a> b/; $/.from"#, 4),
		ValueCase(#"'ab' ~~ /<!after a> b/"#, .nilValue),
		ValueCase(#"'abbc' ~~ /<?after a b+> c/; $/.from"#, 3),
		ValueCase(#"'foo.bar' ~~ /<?after '.'> \w+/; $/.Str"#, "bar"),
		ValueCase(#"'xyz1' ~~ /<?after x|xy|xyz> 1/; $/.from"#, 3),
		ValueCase(#"'abc' ~~ /<?after a> b <?before c>/; $/.from"#, 1),
	]

	@Test("modifiers, boundaries and lookaround decide where a match is and what it is", arguments: HeapMode.allCases, RegexPositionSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

// Known differences from the language, kept as they are on purpose until they are
// decided: `\h` does not take U+180E (the language takes it, though `\s`,
// `<space>` and `<blank>` do not), and a literal that is compared with case folded
// in full matches the whole text it covers, so `'st' ~~ /:i X/` with the ligature
// for X matches both letters where the language matches one, and the ligature in
// the text matches whole where the pattern is `st`.
@Suite("Compiled programs: regex differences kept on purpose")
struct RegexKnownDifferenceTests {
	static let values: [ValueCase] = [
		ValueCase("\"\\x[180E]\" ~~ /\\h/", .nilValue),
		ValueCase("\"\\x[180E]\" ~~ /\\s/", .nilValue),
		ValueCase("\"\\x[180E]\" ~~ /<space>/", .nilValue),
		ValueCase("\"\\x[180E]\" ~~ /<blank>/", .nilValue),
		ValueCase("'st' ~~ /:i \u{FB06}/; $/.Str", "st"),
		ValueCase("'\u{FB06}' ~~ /:i st/; $/.Str", "\u{FB06}"),
	]

	@Test("the differences that are kept", arguments: HeapMode.allCases, RegexKnownDifferenceTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

@Suite("Compiled programs: regex character classes")
struct RegexClassSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase(#"'xabcd' ~~ /<[a..c]>+/; $/.Str"#, "abc"),
		ValueCase(#"'abc' ~~ /<-[a]>+/; $/.Str"#, "bc"),
		ValueCase(#"'XaY' ~~ /<-[a]>+/; $/.Str"#, "X"),
		ValueCase(#"'abcde' ~~ /<+alpha-[aeiou]>+/; $/.Str"#, "bcd"),
		ValueCase(#"'ab12' ~~ /<[a..z]+[0..9]>+/; $/.Str"#, "ab12"),
		ValueCase(#"'a-b' ~~ /<[a..z]>+ '-' <[a..z]>+/; $/.Str"#, "a-b"),
		ValueCase(#"'aB' ~~ /<:Lu>/; $/.Str"#, "B"),
		ValueCase(#"'aB1' ~~ /<:L>+/; $/.Str"#, "aB"),
		ValueCase(#"'abc' ~~ /<:Ll>+/; $/.Str"#, "abc"),
		ValueCase(#"'a1' ~~ /<:!L>/; $/.Str"#, "1"),
		ValueCase(#"'a1' ~~ /<:Alphabetic>+/; $/.Str"#, "a"),
		ValueCase(#"'a-b' ~~ /<[\-]>/; $/.from"#, 1),
		ValueCase(#"'ab' ~~ /<[ a b ]>+/; $/.Str"#, "ab"),
		ValueCase(#"'b' ~~ /<[a..c]-[b]>/"#, .nilValue),
		ValueCase(#"'a5' ~~ /<[\d]>/; $/.Str"#, "5"),
		ValueCase(#"'a5' ~~ /<-[\d]>/; $/.Str"#, "a"),
		ValueCase(#"'a.b' ~~ /<[.]>/; $/.from"#, 1),
	]

	@Test("a class put together from lists, ranges, properties and rules", arguments: HeapMode.allCases, RegexClassSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

@Suite("Compiled programs: regex references to captures, backtrack controls and escapes")
struct RegexSecondRoundSemanticsTests {
	static let values: [ValueCase] = [
		// A reference to a capture matches the text the capture matched last
		ValueCase(#"'abcabc' ~~ /(abc) $0/; $/.Str"#, "abcabc"),
		ValueCase(#"'abcab' ~~ /(abc) $0/"#, .nilValue),
		ValueCase(#"'abAB' ~~ /(ab) $0/"#, .nilValue),
		ValueCase(#"'aabb' ~~ /[(.) $0]+/; $/.Str"#, "aabb"),
		ValueCase(#"'aabbc' ~~ /[(.) $0]+/; $/.gist"#, "｢aabb｣\n 0 => ｢a｣\n 0 => ｢b｣"),
		ValueCase(#"'abab' ~~ /$<x>=(ab) $<x>/; $/.Str"#, "abab"),
		ValueCase(#"'abab' ~~ /$<x>=[ab] $<x>/; $/.Str"#, "abab"),
		ValueCase(#"'abab' ~~ /(a) b $0 b/; $/.Str"#, "abab"),
		ValueCase(#"'xyyy' ~~ /(x)(y) $1/; $/.Str"#, "xyy"),
		ValueCase(#"'abba' ~~ /(a)(b) $1 $0/; $/.Str"#, "abba"),
		ValueCase(#"'xyxy' ~~ /(x)(y) $1 /"#, .nilValue),
		// A reference to a capture that was never made does not match (the language does not match empty text here)
		ValueCase(#"'ab' ~~ /$0/"#, .nilValue),
		ValueCase(#"'ab' ~~ /a $0 b/"#, .nilValue),
		ValueCase(#"'ab' ~~ /a $<x> b/"#, .nilValue),
		ValueCase(#"'ab' ~~ /(x)? a $0 b/"#, .nilValue),
		ValueCase(#"'ab' ~~ /[(x)|a] $0 b/"#, .nilValue),
		// A colon after an atom or a quantifier
		ValueCase(#"'a' ~~ /a :/; $/.Str"#, "a"),
		ValueCase(#"'xay' ~~ /xa?:y/; $/.Str"#, "xay"),
		ValueCase(#"'xaay' ~~ /xa*:a/"#, .nilValue),
		ValueCase(#"'xaay' ~~ /xa*:ay/"#, .nilValue),
		ValueCase(#"'aaab' ~~ /a*:?b/; $/.Str"#, "aaab"),
		ValueCase(#"'aaab' ~~ /a*:!b/; $/.Str"#, "aaab"),
		ValueCase(#"'aaab' ~~ /a **:? 2..4/; $/.Str"#, "aa"),
		// Numbers with a modifier
		ValueCase(#"'ABC' ~~ /:1i abc/; $/.Str"#, "ABC"),
		ValueCase(#"'ABC' ~~ /:999i abc/; $/.Str"#, "ABC"),
		ValueCase(#"'ABC' ~~ /:i(2) abc/; $/.Str"#, "ABC"),
		ValueCase(#"'ABC' ~~ /:1ignorecase abc/; $/.Str"#, "ABC"),
		ValueCase(#"'ABC' ~~ /:0i abc/"#, .nilValue),
		ValueCase(#"'ABC' ~~ /:i :0i abc/"#, .nilValue),
		// Capital escapes: every character but one
		ValueCase(#"'ABA' ~~ /\X41/; $/.from"#, 1),
		ValueCase(#"'AAA' ~~ /\X41/"#, .nilValue),
		ValueCase(#"'ABA' ~~ /\X[41]/; $/.from"#, 1),
		ValueCase(#"'ABA' ~~ /\O101/; $/.from"#, 1),
		ValueCase(#"'AAA' ~~ /\O101/"#, .nilValue),
		ValueCase(#"'ABA' ~~ /\O[101]/; $/.from"#, 1),
		ValueCase(#"'xay' ~~ /x\X61y/"#, .nilValue),
		ValueCase(#"'xby' ~~ /x\X61y/; $/.Str"#, "xby"),
		ValueCase(#""a b" ~~ /a\Tb/; $/.Str"#, "a b"),
		// Numbers follow the order of writing
		ValueCase(#"'abc' ~~ /(a) ~ (c) (b)/; $/.gist"#, "｢abc｣\n 0 => ｢a｣\n 2 => ｢b｣\n 1 => ｢c｣"),
		// The end of a line is not after a final line end
		ValueCase(#""a\n" ~~ /\n $$/"#, .nilValue),
		ValueCase(#""a\n" ~~ /a $$/; $/.Str"#, "a"),
		ValueCase(#""a\n" ~~ /$$/; $/.from"#, 1),
		ValueCase(#""a\nb" ~~ /$$/; $/.from"#, 1),
		ValueCase(#""a" ~~ /$$/; $/.from"#, 1),
		ValueCase(#""a\r\nb" ~~ /$$/; $/.from"#, 1),
		// Case is folded in full on both sides
		ValueCase("'\u{FB06}' ~~ /:i st/; $/.Str", "\u{FB06}"),
		// A class entry matches a whole grapheme or none of it
		ValueCase("\"b\\x[308]\" ~~ /<[b]>/", .nilValue),
		ValueCase("\"b\\x[308]\" ~~ /<[a..c]>/", .nilValue),
		ValueCase("\"b\\x[308]\" ~~ /<[b\\x[308]]>/; $/.to", 1),
	]

	@Test("references to captures, backtrack controls, number modifiers and escapes", arguments: HeapMode.allCases, RegexSecondRoundSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

@Suite("Compiled programs: regex forms that are refused")
struct RegexRefusedFormsTests {
	struct RefusedCase: Sendable, CustomTestStringConvertible {
		let source: String
		let typeName: String
		let fragment: String

		init(_ source: String, _ typeName: String, _ fragment: String) {
			self.source = source
			self.typeName = typeName
			self.fragment = fragment
		}

		var testDescription: String { source.debugDescription }
	}

	static let refused: [RefusedCase] = [
		// Controls of backtracking that are not done: an error of the compiler, as in the language
		RefusedCase("1;\n'ab' ~~ /a :: b/", "X::Comp::AdHoc", ":: not yet implemented"),
		RefusedCase("1;\n'ab' ~~ /a ::: b/", "X::Comp::AdHoc", "::: not yet implemented"),
		// Modifiers that do not exist
		RefusedCase("1;\n'ab' ~~ /:perl5 a/", "X::Syntax::Regex::UnrecognizedModifier", "Unrecognized regex modifier :perl5"),
		RefusedCase("1;\n'ab' ~~ /:x a/", "X::Syntax::Regex::UnrecognizedModifier", "Unrecognized regex modifier :x"),
		// A rule that looks around needs its pattern
		RefusedCase("1;\n'ab' ~~ /a <before> b/", "X::Comp::AdHoc", "needs a pattern"),
		RefusedCase("1;\n'ab' ~~ /a <after> b/", "X::Comp::AdHoc", "needs a pattern"),
		RefusedCase("1;\n'ab' ~~ /<:Latin>/", "X::NYI", "The Unicode property Latin in regexes"),
	]

	@Test("a rule nobody declares is a method call on the match, which fails when it is reached", arguments: [
		"1;\n'ab' ~~ /a <commit> b/",
		"1;\n'ab' ~~ /<?nosuch>/",
		"1;\n'ab' ~~ /<.nosuch>/",
		"1;\n'ab' ~~ /<nosuch>+/",
	])
	func unknownRule(source: String) throws {
		let run = try runProgram(source)
		let fault = try #require(run.fault, "\(source.debugDescription): \(run.summary)")
		#expect(fault.typeName == "X::Method::NotFound", "\(source.debugDescription): \(fault.typeName)")
		#expect(fault.message.contains("No such method '"), "\(source.debugDescription): \(fault.message)")
		#expect(fault.line == 2, "\(source.debugDescription)")
	}

	@Test("a form that is not done yet or is wrong is a compile error with its class, its message and its line", arguments: RegexRefusedFormsTests.refused)
	func refusedForm(_ testCase: RefusedCase) throws {
		let run = try runProgram(testCase.source)
		let failure = try #require(run.failure, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(failure.primary.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(failure.primary.typeName)")
		#expect(failure.primary.message.contains(testCase.fragment), "\(testCase.source.debugDescription): \(failure.primary.message)")
		#expect(failure.primary.line == 2, "\(testCase.source.debugDescription)")
	}
}
