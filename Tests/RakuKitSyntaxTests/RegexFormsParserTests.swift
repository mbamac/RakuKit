// Tests of the parser for the forms of regex syntax beyond a sequence of
// atoms: alternations and conjunctions, groups and captures, counted
// repetitions and separators, how a quantifier backtracks, modifiers, word
// boundaries, character classes, assertions around the position, and the
// errors of each. The trees are compared through their text form; the forms
// the parser accepts and the compiler does not carry out yet (code,
// variables, references to captures) are tested here for their tree only.

import RakuKitSyntax
import Testing

private func expectTree(_ testCase: TreeCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let actual = try tree(testCase.code)
	#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)", sourceLocation: sourceLocation)
}

@Suite("Parser: regex alternatives and conjunctions")
struct RegexBranchParserTests {
	@Test("branches are joined by the separator that binds loosest around them", arguments: [
		TreeCase("/a|b/", #"(regex (alt | (lit "a") (lit "b")))"#),
		TreeCase("/a||b/", #"(regex (alt || (lit "a") (lit "b")))"#),
		TreeCase("/a & b/", #"(regex (conj & (lit "a") (lit "b")))"#),
		TreeCase("/a&&b/", #"(regex (conj && (lit "a") (lit "b")))"#),
		TreeCase("/ab|cd/", #"(regex (alt | (lit "ab") (lit "cd")))"#),
		TreeCase("/a|b|c/", #"(regex (alt | (lit "a") (lit "b") (lit "c")))"#),
		TreeCase("/ a | b /", #"(regex (alt | (lit "a") (lit "b")))"#),
		TreeCase("/a|b & c/", #"(regex (alt | (lit "a") (conj & (lit "b") (lit "c"))))"#),
		TreeCase("/a||b|c/", #"(regex (alt || (lit "a") (alt | (lit "b") (lit "c"))))"#),
		TreeCase("/a&&b||c/", #"(regex (alt || (conj && (lit "a") (lit "b")) (lit "c")))"#),
		TreeCase("/a|b||c/", #"(regex (alt || (alt | (lit "a") (lit "b")) (lit "c")))"#),
	])
	func precedence(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a separator in front of the first branch means nothing", arguments: [
		TreeCase("/|a|b/", #"(regex (alt | (lit "a") (lit "b")))"#),
		TreeCase("/ | a | b /", #"(regex (alt | (lit "a") (lit "b")))"#),
		TreeCase("/||a||b/", #"(regex (alt || (lit "a") (lit "b")))"#),
		TreeCase("/|a/", #"(regex (lit "a"))"#),
	])
	func leadingSeparator(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("two separators with nothing between them leave a branch that never matches", arguments: [
		TreeCase("/a&|b/", #"(regex (alt | (conj & (lit "a") (fail)) (lit "b")))"#),
	])
	func emptyBranch(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a branch holds a whole sequence", arguments: [
		TreeCase("/a b|c d/", #"(regex (alt | (lit "ab") (lit "cd")))"#),
		TreeCase("/^a|b$/", #"(regex (alt | (seq (anchor ^) (lit "a")) (seq (lit "b") (anchor $))))"#),
		TreeCase(#"/\d+|<alpha>/"#, "(regex (alt | (quant + (class digit)) (rule alpha)))"),
	])
	func sequencesInBranches(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}
}

@Suite("Parser: regex groups and captures")
struct RegexGroupParserTests {
	@Test("parentheses capture and square brackets only group", arguments: [
		TreeCase("/(a)/", #"(regex (capture (lit "a")))"#),
		TreeCase("/[a]/", #"(regex (group (lit "a")))"#),
		TreeCase("/(a)(b)/", #"(regex (seq (capture (lit "a")) (capture (lit "b"))))"#),
		TreeCase("/(a[b])/", #"(regex (capture (seq (lit "a") (group (lit "b")))))"#),
		TreeCase("/[a(b)]/", #"(regex (group (seq (lit "a") (capture (lit "b")))))"#),
		TreeCase("/(a|b)/", #"(regex (capture (alt | (lit "a") (lit "b"))))"#),
		TreeCase("/[a|b]+/", #"(regex (quant + (group (alt | (lit "a") (lit "b")))))"#),
		TreeCase("/(a)+/", #"(regex (quant + (capture (lit "a"))))"#),
		TreeCase("/((a)b)/", #"(regex (capture (seq (capture (lit "a")) (lit "b"))))"#),
	])
	func groups(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a name given to a capture, a group or a rule", arguments: [
		TreeCase("/$<x>=(a)/", #"(regex (capture x (lit "a")))"#),
		TreeCase("/$<x>=[ab]/", #"(regex (alias x (group (lit "ab"))))"#),
		TreeCase("/$<x>=a/", #"(regex (alias x (lit "a")))"#),
		TreeCase("/$<x>=(a)+/", #"(regex (quant + (capture x (lit "a"))))"#),
		TreeCase("/$0=(a)/", #"(regex (capture 0 (lit "a")))"#),
		TreeCase("/$2=(a)/", #"(regex (capture 2 (lit "a")))"#),
		TreeCase("/$<x>=<alpha>/", "(regex (rule x=alpha))"),
		TreeCase("/(a) $<n>=(b)/", #"(regex (seq (capture (lit "a")) (capture n (lit "b"))))"#),
	])
	func naming(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a name in front of an equals sign inside angle brackets", arguments: [
		TreeCase("/<a=b>/", "(regex (rule a=b))"),
		TreeCase("/<a=.b>/", "(regex (rule a=b))"),
		TreeCase("/<a=b=c>/", "(regex (rule a=b=c))"),
		TreeCase("/<x=alpha>+/", "(regex (quant + (rule x=alpha)))"),
		TreeCase("/<&foo>/", "(regex (rule .&foo))"),
	])
	func aliases(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a capital letter of an escape is every character but the one the lowercase letter stands for", arguments: [
		TreeCase(#"/\X41/"#, #"(regex (cclass (- "A")))"#),
		TreeCase(#"/\X[41]/"#, #"(regex (cclass (- "A")))"#),
		TreeCase(#"/\O101/"#, #"(regex (cclass (- "A")))"#),
		TreeCase(#"/\O[101]/"#, #"(regex (cclass (- "A")))"#),
		TreeCase(#"/\T/"#, #"(regex (cclass (- "\t")))"#),
	])
	func negatedEscapes(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a reference to a capture", arguments: [
		TreeCase("/(a) $0/", #"(regex (seq (capture (lit "a")) (backref 0)))"#),
		TreeCase("/(a) $1/", #"(regex (seq (capture (lit "a")) (backref 1)))"#),
		TreeCase("/$<x>=(a) $<x>/", #"(regex (seq (capture x (lit "a")) (backref x)))"#),
	])
	func references(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a variable is matched as it is, the same in angle brackets is compiled as a regex", arguments: [
		TreeCase("/$x/", "(regex (interpolate (var $x)))"),
		TreeCase("/<$x>/", "(regex (interpolate-regex (var $x)))"),
	])
	func variables(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("code in a regex is a block in the tree", arguments: [
		("/{ 1 }/", "(regex (code "),
		("/<?{ 1 }>/", "(regex (assert ? "),
		("/<!{ 1 }>/", "(regex (assert ! "),
		("/<{ 1 }>/", "(regex (interpolate-regex "),
	])
	func code(source: String, prefix: String) throws {
		let actual = try tree(source)
		#expect(actual.hasPrefix(prefix), "parsing \(source): \(actual)")
	}
}

@Suite("Parser: regex counted repetitions and separators")
struct RegexQuantifierParserTests {
	@Test("a count, a range or an open range after two asterisks", arguments: [
		TreeCase("/a ** 2/", #"(regex (quant **2..2 (lit "a")))"#),
		TreeCase("/a ** 2..3/", #"(regex (quant **2..3 (lit "a")))"#),
		TreeCase("/a ** 2..*/", #"(regex (quant **2..* (lit "a")))"#),
		TreeCase("/a ** ^3/", #"(regex (quant **0..2 (lit "a")))"#),
		TreeCase("/a ** 1..2/", #"(regex (quant **1..2 (lit "a")))"#),
		TreeCase("/a ** 2^..5/", #"(regex (quant **3..5 (lit "a")))"#),
		TreeCase("/a ** 2..^5/", #"(regex (quant **2..4 (lit "a")))"#),
		TreeCase("/a **? 2..3/", #"(regex (quant **2..3? (lit "a")))"#),
		TreeCase("/a ** 0..1/", #"(regex (quant ? (lit "a")))"#),
		TreeCase("/a ** 1..*/", #"(regex (quant + (lit "a")))"#),
		TreeCase(#"/\d**3/"#, "(regex (quant **3..3 (class digit)))"),
		TreeCase("/[ab] ** 2/", #"(regex (quant **2..2 (group (lit "ab"))))"#),
	])
	func counts(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a colon after a quantifier belongs to it", arguments: [
		TreeCase("/xa?:y/", #"(regex (seq (lit "x") (quant ?: (lit "a")) (lit "y")))"#),
		TreeCase("/xa*:a/", #"(regex (seq (lit "x") (quant *: (lit "a")) (lit "a")))"#),
		TreeCase("/a*:?b/", #"(regex (seq (quant *? (lit "a")) (lit "b")))"#),
		TreeCase("/a*:!b/", #"(regex (seq (quant * (lit "a")) (lit "b")))"#),
		TreeCase("/a **:? 2..4/", #"(regex (quant **2..4? (lit "a")))"#),
	])
	func colonAfterQuantifier(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a block gives the bounds when the match gets there")
	func blockBounds() throws {
		let actual = try tree("/a ** { 1 }/")
		#expect(actual.hasPrefix(#"(regex (quant ** (lit "a") (bounds "#), "\(actual)")
	}

	@Test("a separator between the repetitions, optionally after the last one", arguments: [
		TreeCase("/a+ % ','/", #"(regex (quant + (lit "a") (% (lit ","))))"#),
		TreeCase("/a+ %% ','/", #"(regex (quant + (lit "a") (%% (lit ","))))"#),
		TreeCase("/a* % ','/", #"(regex (quant * (lit "a") (% (lit ","))))"#),
		TreeCase("/a ** 2 % ','/", #"(regex (quant **2..2 (lit "a") (% (lit ","))))"#),
		TreeCase(#"/\d ** 2..3 % ','/"#, #"(regex (quant **2..3 (class digit) (% (lit ","))))"#),
		TreeCase("/a+ % <alpha>/", "(regex (quant + (lit \"a\") (% (rule alpha))))"),
		TreeCase("/a+%','/", #"(regex (quant + (lit "a") (% (lit ","))))"#),
	])
	func separators(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a question mark, an exclamation mark or a colon after a quantifier says how it backtracks", arguments: [
		TreeCase("/a+?/", #"(regex (quant +? (lit "a")))"#),
		TreeCase("/a*?/", #"(regex (quant *? (lit "a")))"#),
		TreeCase("/a??/", #"(regex (quant ?? (lit "a")))"#),
		TreeCase("/a+!/", #"(regex (quant + (lit "a")))"#),
		TreeCase("/a*!/", #"(regex (quant * (lit "a")))"#),
		TreeCase("/a+:/", #"(regex (quant +: (lit "a")))"#),
		TreeCase("/a*:/", #"(regex (quant *: (lit "a")))"#),
		TreeCase("/a?:/", #"(regex (quant ?: (lit "a")))"#),
		TreeCase("/a+: b/", #"(regex (seq (quant +: (lit "a")) (lit "b")))"#),
	])
	func backtrackingMarks(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a colon right after an atom cuts it", arguments: [
		TreeCase("/a:/", #"(regex (cut (lit "a")))"#),
		TreeCase("/[ab]:/", #"(regex (cut (group (lit "ab"))))"#),
		TreeCase("/(a): b/", #"(regex (seq (cut (capture (lit "a"))) (lit "b")))"#),
	])
	func cut(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("under :r quantifiers do not backtrack and groups are cut", arguments: [
		TreeCase("/:r a+/", #"(regex (quant +: (lit "a")))"#),
		TreeCase("/:r a/", #"(regex (lit "a"))"#),
		TreeCase("/:r a+!/", #"(regex (quant + (lit "a")))"#),
		TreeCase("/:r a+?/", #"(regex (quant +? (lit "a")))"#),
		TreeCase("/:r (a)/", #"(regex (cut (capture (lit "a"))))"#),
		TreeCase("/:r [a|b]/", #"(regex (cut (group (alt | (lit "a") (lit "b")))))"#),
		TreeCase("/:r [a||ab] c/", #"(regex (seq (cut (group (alt || (lit "a") (lit "ab")))) (lit "c")))"#),
		TreeCase("/:ratchet a+/", #"(regex (quant +: (lit "a")))"#),
		TreeCase("/[:r a+] a+/", #"(regex (seq (group (quant +: (lit "a"))) (quant + (lit "a"))))"#),
	])
	func ratchet(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}
}

@Suite("Parser: regex modifiers")
struct RegexModifierParserTests {
	@Test("ignoring case and marks wraps the literals and classes that follow", arguments: [
		TreeCase("/:i a/", #"(regex (mod i (lit "a")))"#),
		TreeCase("/:i ab/", #"(regex (mod i (lit "ab")))"#),
		TreeCase("/:m a/", #"(regex (mod m (lit "a")))"#),
		TreeCase("/:i :m a/", #"(regex (mod im (lit "a")))"#),
		TreeCase("/:i:m a/", #"(regex (mod im (lit "a")))"#),
		TreeCase("/:ignorecase a/", #"(regex (mod i (lit "a")))"#),
		TreeCase("/:ignoremark a/", #"(regex (mod m (lit "a")))"#),
		TreeCase("/:i <[a..z]>/", #"(regex (mod i (cclass (+ "a".."z"))))"#),
		TreeCase("/:i 'a b'/", #"(regex (mod i (lit "a b")))"#),
	])
	func caseAndMarks(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a modifier works up to the end of the bracket it stands in", arguments: [
		TreeCase("/a :i b/", #"(regex (seq (lit "a") (mod i (lit "b"))))"#),
		TreeCase("/[:i a] b/", #"(regex (seq (group (mod i (lit "a"))) (lit "b")))"#),
		TreeCase("/(:i a) b/", #"(regex (seq (capture (mod i (lit "a"))) (lit "b")))"#),
		TreeCase("/:i a :!i b/", #"(regex (seq (mod i (lit "a")) (lit "b")))"#),
	])
	func scope(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a number other than zero switches a modifier on, in front of the name or in parentheses", arguments: [
		TreeCase("/:1i a/", #"(regex (mod i (lit "a")))"#),
		TreeCase("/:2i a/", #"(regex (mod i (lit "a")))"#),
		TreeCase("/:999i a/", #"(regex (mod i (lit "a")))"#),
		TreeCase("/:1ignorecase a/", #"(regex (mod i (lit "a")))"#),
		TreeCase("/:i(2) a/", #"(regex (mod i (lit "a")))"#),
		TreeCase("/:0i a/", #"(regex (lit "a"))"#),
		TreeCase("/:i :0i a/", #"(regex (lit "a"))"#),
	])
	func modifierNumbers(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a modifier can be switched off with an exclamation mark or a number", arguments: [
		TreeCase("/:!i a/", #"(regex (lit "a"))"#),
		TreeCase("/:i(0) a/", #"(regex (lit "a"))"#),
		TreeCase("/:i(1) a/", #"(regex (mod i (lit "a")))"#),
		TreeCase("/:!m a/", #"(regex (lit "a"))"#),
	])
	func switchedOff(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("sigspace turns the whitespace between atoms into a call of the rule for whitespace", arguments: [
		TreeCase("/:s a b/", #"(regex (seq (lit "a") (rule .ws) (lit "b")))"#),
		TreeCase("/:sigspace a b/", #"(regex (seq (lit "a") (rule .ws) (lit "b")))"#),
		TreeCase("/:s a/", #"(regex (lit "a"))"#),
		TreeCase("/:s a b c/", #"(regex (seq (lit "a") (rule .ws) (lit "b") (rule .ws) (lit "c")))"#),
		TreeCase("/:s a+ b/", #"(regex (seq (quant + (lit "a")) (rule .ws) (lit "b")))"#),
		TreeCase("/a b/", #"(regex (lit "ab"))"#),
	])
	func sigspace(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a regex quoted with rx takes the adverbs in front of its delimiter", arguments: [
		TreeCase("rx/a/", #"(regex (lit "a"))"#),
		TreeCase("rx:i/a/", #"(regex (mod i (lit "a")))"#),
		TreeCase("rx:s/a b/", #"(regex (seq (lit "a") (rule .ws) (lit "b")))"#),
		TreeCase("rx:r/a+/", #"(regex (quant +: (lit "a")))"#),
		TreeCase("my $r = rx/a|b/", #"(my $r (= (regex (alt | (lit "a") (lit "b")))))"#),
	])
	func quoted(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}
}

@Suite("Parser: regex positions, boundaries and assertions around the position")
struct RegexPositionParserTests {
	@Test("word boundaries in their two spellings", arguments: [
		TreeCase("/<< a/", #"(regex (seq (anchor <<) (lit "a")))"#),
		TreeCase("/a >>/", #"(regex (seq (lit "a") (anchor >>)))"#),
		TreeCase("/<<a>>/", #"(regex (seq (anchor <<) (lit "a") (anchor >>)))"#),
		TreeCase("/\u{AB} a \u{BB}/", #"(regex (seq (anchor <<) (lit "a") (anchor >>)))"#),
		TreeCase("/<|w>/", "(regex (anchor <|w>))"),
		TreeCase("/<!|w>/", "(regex (anchor <!|w>))"),
		TreeCase("/a <|w> b/", #"(regex (seq (lit "a") (anchor <|w>) (lit "b")))"#),
		TreeCase("/^^ a $$/", #"(regex (seq (anchor ^^) (lit "a") (anchor $$)))"#),
	])
	func boundaries(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the markers of where the text of the match starts and ends", arguments: [
		TreeCase("/<( a )>/", #"(regex (seq (from) (lit "a") (to)))"#),
		TreeCase("/a <( b/", #"(regex (seq (lit "a") (from) (lit "b")))"#),
		TreeCase("/a b )>/", #"(regex (seq (lit "ab") (to)))"#),
		TreeCase("/foo <( bar )> baz/", #"(regex (seq (lit "foo") (from) (lit "bar") (to) (lit "baz")))"#),
	])
	func captureMarkers(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a tilde puts what stands between an opening and its closing", arguments: [
		TreeCase("/'(' ~ ')' a/", #"(regex (seq (lit "(") (goal (lit ")") (lit "a"))))"#),
		TreeCase(#"/'[' ~ ']' \w+/"#, #"(regex (seq (lit "[") (goal (lit "]") (quant + (class word)))))"#),
	])
	func goals(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("assertions that look in front of the position or behind it", arguments: [
		TreeCase("/<?before a>/", #"(regex (?before (lit "a")))"#),
		TreeCase("/<!before a>/", #"(regex (!before (lit "a")))"#),
		TreeCase("/<?after a>/", #"(regex (?after (lit "a")))"#),
		TreeCase("/<!after a>/", #"(regex (!after (lit "a")))"#),
		TreeCase("/<before a>/", #"(regex (?before (lit "a")))"#),
		TreeCase("/<after a>/", #"(regex (?after (lit "a")))"#),
		TreeCase("/<?before a|b>/", #"(regex (?before (alt | (lit "a") (lit "b"))))"#),
		TreeCase(#"/<?after \d+>/"#, "(regex (?after (quant + (class digit))))"),
		TreeCase("/a <?before b>/", #"(regex (seq (lit "a") (?before (lit "b"))))"#),
		TreeCase("/<?after a> b/", #"(regex (seq (?after (lit "a")) (lit "b")))"#),
		TreeCase("/[<?before a>]+/", #"(regex (quant + (group (?before (lit "a")))))"#),
	])
	func lookaround(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the assertions that always or never match", arguments: [
		TreeCase("/<?>/", #"(regex (lit ""))"#),
		TreeCase("/<!>/", "(regex (fail))"),
	])
	func trivialAssertions(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a rule that needs a pattern is a plain call when the pattern is missing", arguments: [
		TreeCase("/<before>/", "(regex (rule before))"),
		TreeCase("/<after>/", "(regex (rule after))"),
		TreeCase("/<?before>/", "(regex (rule ?before))"),
		TreeCase("/<commit>/", "(regex (rule commit))"),
	])
	func bareRules(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}
}

@Suite("Parser: regex character classes")
struct RegexClassParserTests {
	@Test("a list of characters and ranges in brackets", arguments: [
		TreeCase("/<[a..z]>/", #"(regex (cclass (+ "a".."z")))"#),
		TreeCase("/<[abc]>/", #"(regex (cclass (+ "a" "b" "c")))"#),
		TreeCase("/<[ a b ]>/", #"(regex (cclass (+ "a" "b")))"#),
		TreeCase("/<[a..c x]>/", #"(regex (cclass (+ "a".."c" "x")))"#),
		TreeCase(#"/<[\d]>/"#, "(regex (cclass (+ digit)))"),
		TreeCase(#"/<[\D a]>/"#, #"(regex (cclass (+ !digit "a")))"#),
		TreeCase(#"/<[\-]>/"#, #"(regex (cclass (+ "-")))"#),
		TreeCase(#"/<[\]]>/"#, #"(regex (cclass (+ "]")))"#),
		TreeCase(#"/<[\t]>/"#, #"(regex (cclass (+ "\t")))"#),
		TreeCase("/<[.]>/", #"(regex (cclass (+ ".")))"#),
		TreeCase("/<[a..z]>+/", #"(regex (quant + (cclass (+ "a".."z"))))"#),
	])
	func lists(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a sign puts a set into the class or takes it away", arguments: [
		TreeCase("/<-[a]>/", #"(regex (cclass (- "a")))"#),
		TreeCase("/<+[a]>/", #"(regex (cclass (+ "a")))"#),
		TreeCase("/<+alpha-[aeiou]>/", #"(regex (cclass (+ alpha) (- "a" "e" "i" "o" "u")))"#),
		TreeCase("/<[a..z]+[0..9]>/", #"(regex (cclass (+ "a".."z") (+ "0".."9")))"#),
		TreeCase("/<[a..c]-[b]>/", #"(regex (cclass (+ "a".."c") (- "b")))"#),
		TreeCase("/<+ alpha - [ a ]>/", #"(regex (cclass (+ alpha) (- "a")))"#),
		TreeCase("/<-alpha>/", "(regex (cclass (- alpha)))"),
	])
	func signs(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a Unicode property in a class", arguments: [
		TreeCase("/<:L>/", "(regex (cclass (+ :L)))"),
		TreeCase("/<:Lu>/", "(regex (cclass (+ :Lu)))"),
		TreeCase("/<:!L>/", "(regex (cclass (+ :!L)))"),
		TreeCase("/<:Alphabetic>/", "(regex (cclass (+ :Alphabetic)))"),
		TreeCase("/<:L+:N>/", "(regex (cclass (+ :L) (+ :N)))"),
		TreeCase("/<:L-:Lu>/", "(regex (cclass (+ :L) (- :Lu)))"),
		TreeCase("/<:Script<Latin>>/", "(regex (cclass (+ :Script=Latin)))"),
		TreeCase("/<+:L-[a]>/", #"(regex (cclass (+ :L) (- "a")))"#),
		TreeCase("/<:L>+/", "(regex (quant + (cclass (+ :L))))"),
	])
	func properties(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a class that looks in front of the position without taking the character", arguments: [
		TreeCase("/<?[a]>/", #"(regex (?before (cclass (+ "a"))))"#),
		TreeCase("/<![a]>/", #"(regex (!before (cclass (+ "a"))))"#),
		TreeCase("/<?[a]> a/", #"(regex (seq (?before (cclass (+ "a"))) (lit "a")))"#),
		TreeCase("/<![a..z]>/", #"(regex (!before (cclass (+ "a".."z"))))"#),
	])
	func lookaheadClasses(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("words in angle brackets are alternatives", arguments: [
		TreeCase("/< a bc >/", #"(regex (alt | (lit "a") (lit "bc")))"#),
		TreeCase("/< abc >/", #"(regex (lit "abc"))"#),
		TreeCase("/< a b c >/", #"(regex (alt | (lit "a") (lit "b") (lit "c")))"#),
	])
	func words(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}
}

@Suite("Parser: regex syntax errors of the forms")
struct RegexFormsErrorTests {
	struct MessageCase: Sendable, CustomTestStringConvertible {
		let code: String
		let typeName: String
		let fragment: String

		init(_ code: String, _ typeName: String, _ fragment: String) {
			self.code = code
			self.typeName = typeName
			self.fragment = fragment
		}

		var testDescription: String { code }
	}

	static let errors: [MessageCase] = [
		// Counts and ranges
		MessageCase("/a **/", "X::Syntax::Regex::SolitaryQuantifier", "Quantifier quantifies nothing"),
		MessageCase("/a ** x/", "X::Syntax::Regex::SolitaryQuantifier", "Quantifier quantifies nothing"),
		MessageCase("/a ** ^x/", "X::Syntax::Regex::SolitaryQuantifier", "Quantifier quantifies nothing"),
		MessageCase("/a ** 3..2/", "X::Syntax::Regex::QuantifierValue", "Cannot use empty Range as quantifier"),
		MessageCase("/a ** ^0/", "X::Syntax::Regex::QuantifierValue", "Cannot use empty Range as quantifier"),
		MessageCase("/a ** 2 .. 3/", "X::Syntax::Regex::SpacesInBareRange", "Spaces not allowed in bare range."),
		MessageCase("/a ** 1..x/", "X::Syntax::Regex::MalformedRange", "Malformed Range"),
		MessageCase("/ : a /", "X::Syntax::Regex::SolitaryBacktrackControl", "Backtrack control ':' does not seem"),
		MessageCase("/a ** 0b10/", "X::Comp::AdHoc", "'0b10' is not a valid number"),
		// A colon in front of a letter after an atom starts a modifier, and there is none of that name
		MessageCase("/xa:!a/", "X::Syntax::Regex::UnrecognizedModifier", "Unrecognized regex modifier :a"),
		// A name after an ampersand is a routine, not a conjunction
		MessageCase("/a&b/", "X::NYI", "Calls of routines in regexes"),
		// A closing `)>` wins over the closing parenthesis
		MessageCase("/<?before (b)>/", "X::Comp::FailGoal", "couldn't find final"),
		// Backtracking controls that are not done
		MessageCase("/a :: b/", "X::Comp::AdHoc", ":: not yet implemented"),
		MessageCase("/a ::: b/", "X::Comp::AdHoc", "::: not yet implemented"),
		MessageCase("/::/", "X::Comp::AdHoc", ":: not yet implemented"),
		// Modifiers
		MessageCase("/:x a/", "X::Syntax::Regex::UnrecognizedModifier", "Unrecognized regex modifier :x"),
		MessageCase("/:perl5 a/", "X::Syntax::Regex::UnrecognizedModifier", "Unrecognized regex modifier :perl5"),
		MessageCase("rx:perl5/a/", "X::Syntax::Regex::UnrecognizedModifier", "Unrecognized regex modifier :perl5"),
		// Classes
		MessageCase("/<[z..a]>/", "X::Comp::AdHoc", "Illegal reversed character range"),
		MessageCase("/<[a-z]>/", "X::Obsolete", "- as character range"),
		// Brackets that are not closed
		MessageCase("/(a/", "X::Comp::FailGoal", "couldn't find final ')'"),
		MessageCase("/[a/", "X::Comp::FailGoal", "couldn't find final ']'"),
		MessageCase("/<alpha/", "X::Comp::FailGoal", "couldn't find final '>'"),
		MessageCase("/<[a/", "X::Syntax::Regex::Unterminated", "Regex not terminated."),
	]

	@Test("the class and the message of the error", arguments: RegexFormsErrorTests.errors)
	func errorMessages(_ testCase: MessageCase) {
		let rejected = failure(of: testCase.code)
		#expect(rejected?.primary.typeName == testCase.typeName, "parsing \(testCase.code): \(String(describing: rejected?.primary.typeName))")
		#expect(
			rejected?.primary.message.contains(testCase.fragment) == true,
			"parsing \(testCase.code): \(String(describing: rejected?.primary.message))")
	}
}
