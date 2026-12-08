// Tests of the adverbs of the quoting forms (`:w`, `:ww`, `:x`, `:to`, `:c`, `:s`,
// `:a`, `:h`, `:f`, `:b`, their negations and their long names), of the short
// forms (`qw`, `qqw`, `qx`, `qs`, …) and of heredocs that use them. The trees
// follow the lowering described for the library: a list of words that is
// written out and becomes values is a node of words, every other list is a
// call of `QUOTEWORDS`, with `QUOTESPLIT` for what interpolates, and a command
// is a call of `QX`. Expected values come from running the language where
// the language decides; the lowering itself is a decision of the parser.

import RakuKitSyntax
import Testing

// MARK: - Words

@Suite("Parser: quoting forms that cut their text into words")
struct QuoteWordsParserTests {
	static let writtenCases: [TreeCase] = [
		TreeCase("qw/a b/", #"(call QUOTEWORDS (name False) (str "a") (str "b"))"#),
		TreeCase("qw<a b>", #"(call QUOTEWORDS (name False) (str "a") (str "b"))"#),
		TreeCase("qw{a b}", #"(call QUOTEWORDS (name False) (str "a") (str "b"))"#),
		TreeCase("qw /a b/", #"(call QUOTEWORDS (name False) (str "a") (str "b"))"#),
		TreeCase("qw/1/", #"(call QUOTEWORDS (name False) (str "1"))"#),
		TreeCase("qw//", "(call QUOTEWORDS (name False))"),
		TreeCase("qw/  /", "(call QUOTEWORDS (name False))"),
		TreeCase("q:w/a b/", #"(call QUOTEWORDS (name False) (str "a") (str "b"))"#),
		TreeCase("q :w /a b/", #"(call QUOTEWORDS (name False) (str "a") (str "b"))"#),
		TreeCase("q:words/a b/", #"(call QUOTEWORDS (name False) (str "a") (str "b"))"#),
		TreeCase("Qw/a $x/", #"(call QUOTEWORDS (name False) (str "a") (str "$x"))"#),
		TreeCase("qww/a b/", #"(call QUOTEWORDS (name False) (str "a") (str "b"))"#),
		TreeCase("qw/a\tb\nc/", #"(call QUOTEWORDS (name False) (str "a") (str "b") (str "c"))"#),
	]

	static let valueCases: [TreeCase] = [
		// With `:v` the words that are written out are the node angle brackets make.
		TreeCase("q:w:v/a b/", #"(words "a" "b")"#),
		TreeCase("q:w:val/1 2/", #"(words "1" "2")"#),
		TreeCase("qw:v/1 2/", #"(words "1" "2")"#),
		TreeCase("q:ww:v/a b/", #"(words "a" "b")"#),
		TreeCase("q:w:v//", "(words)"),
	]

	static let quoteWordsCases: [TreeCase] = [
		// Quotes keep what they hold together as one word.
		TreeCase("qww/a 'b c'/", #"(call QUOTEWORDS (name False) (str "a") (str "b c"))"#),
		TreeCase("qww/a \"b c\"/", #"(call QUOTEWORDS (name False) (str "a") (str "b c"))"#),
		TreeCase("q:ww/a 'b c' d/", #"(call QUOTEWORDS (name False) (str "a") (str "b c") (str "d"))"#),
		TreeCase("q:quotewords/a 'b c'/", #"(call QUOTEWORDS (name False) (str "a") (str "b c"))"#),
		// Without the protection of quotes a quote is part of a word.
		TreeCase("qw/a 'b c'/", #"(call QUOTEWORDS (name False) (str "a") (str "'b") (str "c'"))"#),
	]

	static let interpolatingCases: [TreeCase] = [
		// In `:w` the whole text interpolates and is cut afterwards.
		TreeCase("qqw/$x b/", #"(call QUOTEWORDS (name False) (call QUOTESPLIT (interp (var $x) " b")))"#),
		TreeCase("qq:w/$x b/", #"(call QUOTEWORDS (name False) (call QUOTESPLIT (interp (var $x) " b")))"#),
		TreeCase("qq:w/a$x/", #"(call QUOTEWORDS (name False) (call QUOTESPLIT (interp "a" (var $x))))"#),
		TreeCase("q:s:w/$x b/", #"(call QUOTEWORDS (name False) (call QUOTESPLIT (interp (var $x) " b")))"#),
		// In `:ww` every interpolated value is cut on its own, so text next to it is a word of its own.
		TreeCase("qq:ww/$x b/", #"(call QUOTEWORDS (name False) (call QUOTESPLIT (interp (var $x))) (str "b"))"#),
		TreeCase("qqww/a$x/", #"(call QUOTEWORDS (name False) (str "a") (call QUOTESPLIT (interp (var $x))))"#),
		TreeCase("qqww/$x$b/", #"(call QUOTEWORDS (name False) (call QUOTESPLIT (interp (var $x))) (call QUOTESPLIT (interp (var $b))))"#),
		TreeCase("qqww{ $x }", #"(call QUOTEWORDS (name False) (call QUOTESPLIT (interp (var $x))))"#),
		TreeCase("qq:ww/{1} b/", #"(call QUOTEWORDS (name False) (call QUOTESPLIT (interp (block (int 1)))) (str "b"))"#),
	]

	@Test("words that are written out and not values are a call with a flag that is false", arguments: QuoteWordsParserTests.writtenCases)
	func written(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the adverb for values turns written words into a node of words", arguments: QuoteWordsParserTests.valueCases)
	func values(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("quotes inside the text keep their words together when the text is cut with `:ww`", arguments: QuoteWordsParserTests.quoteWordsCases)
	func quoteWords(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("what interpolates goes through the routine that cuts text into words", arguments: QuoteWordsParserTests.interpolatingCases)
	func interpolating(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a list of words is a term that takes a method call and an argument position")
	func inTermPosition() throws {
		try expectParsed(TreeCase("say qw/a b/", #"(call say (call QUOTEWORDS (name False) (str "a") (str "b")))"#))
		try expectParsed(TreeCase("qw/a b/.elems", #"(method elems (call QUOTEWORDS (name False) (str "a") (str "b")))"#))
		try expectParsed(TreeCase("my @w = qw/a b/", #"(my @w (= (call QUOTEWORDS (name False) (str "a") (str "b"))))"#))
	}
}

// MARK: - Commands

@Suite("Parser: quoting forms that run a command")
struct QuoteCommandParserTests {
	@Test("the text of a command form is the argument of QX", arguments: [
		TreeCase("qx/ls/", #"(call QX (str "ls"))"#),
		TreeCase("qx{ls -l}", #"(call QX (str "ls -l"))"#),
		TreeCase("q:x/ls/", #"(call QX (str "ls"))"#),
		TreeCase("q:exec/ls/", #"(call QX (str "ls"))"#),
		TreeCase("Qx/ls $x/", #"(call QX (str "ls $x"))"#),
		TreeCase("qqx/ls $x/", #"(call QX (interp "ls " (var $x)))"#),
		TreeCase("qq:x/ls $x/", #"(call QX (interp "ls " (var $x)))"#),
		TreeCase("qx :to /END/;\nls\nEND\n", #"(call QX (str "ls\n"))"#),
		TreeCase("say qx/ls/", #"(call say (call QX (str "ls")))"#),
	])
	func commands(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - Switches

@Suite("Parser: adverbs that switch single features of a quoting form")
struct QuoteSwitchParserTests {
	static let enablingCases: [TreeCase] = [
		TreeCase("qs/a $x/", #"(interp "a " (var $x))"#),
		TreeCase("qs/a @a[0]/", #"(str "a @a[0]")"#),
		TreeCase("qs/a {1}/", #"(str "a {1}")"#),
		TreeCase("qa/a @a[0]/", #"(interp "a " (index (var @a) (int 0)))"#),
		TreeCase("qa/a $x/", #"(str "a $x")"#),
		TreeCase("qh/a %h<k>/", #"(interp "a " (key (var %h) (words "k")))"#),
		TreeCase("qf/a &a()/", #"(interp "a " (invoke (var &a)))"#),
		TreeCase("qf/a $x/", #"(str "a $x")"#),
		TreeCase("qc/a {1} b/", #"(interp "a " (block (int 1)) " b")"#),
		TreeCase("qc/a $x/", #"(str "a $x")"#),
		TreeCase("qb/a\\tb/", #"(str "a\tb")"#),
		TreeCase("Qb/a\\tb/", #"(str "a\tb")"#),
		TreeCase("Qs/a $x/", #"(interp "a " (var $x))"#),
		TreeCase("Q:b/a\\tb/", #"(str "a\tb")"#),
		TreeCase("Q:s/a $x/", #"(interp "a " (var $x))"#),
		TreeCase("Q:c/{1}/", "(interp (block (int 1)))"),
		TreeCase("q:s/a $x/", #"(interp "a " (var $x))"#),
		TreeCase("q:s:b/a $x\\tb/", #"(interp "a " (var $x) "\tb")"#),
		TreeCase("q:a:h/@a[0]%h<k>/", #"(interp (index (var @a) (int 0)) (key (var %h) (words "k")))"#),
		TreeCase("qqs/a $x/", #"(interp "a " (var $x))"#),
	]

	static let longNameCases: [TreeCase] = [
		TreeCase("q:scalar/a $x/", #"(interp "a " (var $x))"#),
		TreeCase("q:array/@a[0]/", "(interp (index (var @a) (int 0)))"),
		TreeCase("q:hash/%h<k>/", #"(interp (key (var %h) (words "k")))"#),
		TreeCase("q:function/&a()/", "(interp (invoke (var &a)))"),
		TreeCase("q:closure/{1}/", "(interp (block (int 1)))"),
		TreeCase("q:backslash/a\\tb/", #"(str "a\tb")"#),
		TreeCase("Q:qq/a $x/", #"(interp "a " (var $x))"#),
		TreeCase("Q:double/a $x/", #"(interp "a " (var $x))"#),
		TreeCase("Q:q/a/", #"(str "a")"#),
		TreeCase("Q:single/a/", #"(str "a")"#),
	]

	static let negationCases: [TreeCase] = [
		TreeCase("qq:!s/a $x/", #"(str "a $x")"#),
		TreeCase("qq:!c/a {1}/", #"(str "a {1}")"#),
		TreeCase("qq:!b/a\\tb/", #"(str "a\\tb")"#),
		TreeCase("qq:!a/@a[0]/", #"(str "@a[0]")"#),
		TreeCase("qq:!h/%h<k>/", #"(str "%h<k>")"#),
		TreeCase("qq:!f/&a()/", #"(str "&a()")"#),
		TreeCase("qq :!s /$x/", #"(str "$x")"#),
		// A negated switch leaves the others on.
		TreeCase("qq:!s/$x {1}/", #"(interp "$x " (block (int 1)))"#),
		TreeCase("qq:!c/$x {1}/", #"(interp (var $x) " {1}")"#),
	]

	static let spacingCases: [TreeCase] = [
		TreeCase("q :s /a $x/", #"(interp "a " (var $x))"#),
		TreeCase("q :s :b /a $x\\tb/", #"(interp "a " (var $x) "\tb")"#),
		TreeCase("Q :b /a\\tb/", #"(str "a\tb")"#),
		TreeCase("qq :w {a b}", #"(call QUOTEWORDS (name False) (str "a") (str "b"))"#),
		TreeCase("qw :v <1 2>", #"(words "1" "2")"#),
	]

	@Test("a short adverb after the keyword turns a feature on", arguments: QuoteSwitchParserTests.enablingCases)
	func enabling(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the long names of the adverbs do the same", arguments: QuoteSwitchParserTests.longNameCases)
	func longNames(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an adverb with an exclamation mark turns a feature off", arguments: QuoteSwitchParserTests.negationCases)
	func negation(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("space may stand in front of every adverb and in front of the delimiter", arguments: QuoteSwitchParserTests.spacingCases)
	func spacing(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an adverb the form does not know is an error naming it and the form")
	func unknownAdverb() {
		let rejected = failure(of: "q:zz/a/")
		#expect(rejected?.primary.kind == .adHoc(payload: "Unsupported adverb 'zz' on the quoting construct 'q'"))
		#expect(rejected?.typeName == "X::Comp::AdHoc")
		let upper = failure(of: "Q:!zz/a/")
		#expect(upper?.primary.kind == .adHoc(payload: "Unsupported adverb 'zz' on the quoting construct 'Q'"))
	}

	@Test("adverbs without a delimiter after them are a malformed quoting construct", arguments: ["q:w", "qq:s a", "q:to"])
	func missingDelimiter(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .malformed(what: "quoting construct"), "parsing \(code)")
		#expect(rejected?.typeName == "X::Syntax::Malformed", "parsing \(code)")
	}
}

// MARK: - Words the program declared

@Suite("Parser: quoting words and the names the program declares")
struct QuoteWordDeclarationTests {
	@Test("a routine of the program takes the place of a quoting word", arguments: [
		("sub qw($a) { }\nqw 1", "(call qw (int 1))"),
		("sub qq($a) { }\nqq 1", "(call qq (int 1))"),
		("sub qs($a) { }\nqs 1", "(call qs (int 1))"),
		("sub Qx($a) { }\nQx 1", "(call Qx (int 1))"),
	])
	func declaredRoutine(code: String, expected: String) throws {
		let parsed = try parsedStatements(code)
		#expect(parsed.last?.treeDescription == expected, "parsing \(code.debugDescription)")
	}

	@Test("a colon after the word shows that the quoting form is meant", arguments: [
		("sub q($a) { }\nq:w/a b/", #"(call QUOTEWORDS (name False) (str "a") (str "b"))"#),
		("sub qq($a) { }\nqq:s/a $x/", #"(interp "a " (var $x))"#),
	])
	func adverbOverridesDeclaration(code: String, expected: String) throws {
		let parsed = try parsedStatements(code)
		#expect(parsed.last?.treeDescription == expected, "parsing \(code.debugDescription)")
	}

	@Test("a routine may be named like a quoting word", arguments: [
		"sub q { 1 }", "sub qq { 1 }", "sub qw { 1 }", "sub Q { 1 }",
	])
	func declarationOfQuotingNames(code: String) throws {
		_ = try tree(code)
	}

	@Test("a parenthesis directly after a short form makes a call, like after q", arguments: [
		TreeCase("qs(1)", "(call qs (int 1))"),
		TreeCase("qx(1)", "(call qx (int 1))"),
		TreeCase("qw(1)", "(call qw (int 1))"),
		TreeCase("Qb(1)", "(call Qb (int 1))"),
	])
	func callAfterShortForm(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a short form in front of a fat arrow is the key of a pair", arguments: [
		TreeCase("qw => 1", "(pair qw (int 1))"),
		TreeCase("qx => 1", "(pair qx (int 1))"),
		TreeCase("qqw => 1", "(pair qqw (int 1))"),
	])
	func shortFormBeforeFatArrow(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - Heredocs with adverbs

@Suite("Parser: heredocs with adverbs")
struct HeredocAdverbParserTests {
	static let delimiterCases: [TreeCase] = [
		TreeCase("say q :to 'END';\nhello\nEND\n", #"(call say (str "hello\n"))"#),
		TreeCase("say q :to \"END\";\nhello\nEND\n", #"(call say (str "hello\n"))"#),
		TreeCase("say q:heredoc/END/;\nhello\nEND\n", #"(call say (str "hello\n"))"#),
		TreeCase("say q :heredoc 'END';\nhello\nEND\n", #"(call say (str "hello\n"))"#),
		TreeCase("say qq :to 'END';\nA $x\nEND\n", #"(call say (interp "A " (var $x) "\n"))"#),
		TreeCase("say Q :to 'END';\nA $x\nEND\n", #"(call say (str "A $x\n"))"#),
		TreeCase("say qq:to[END];\nA $x\nEND\n", #"(call say (interp "A " (var $x) "\n"))"#),
	]

	static let adverbCases: [TreeCase] = [
		// `:c` lets blocks run in a text that does not interpolate otherwise.
		TreeCase("say q:to:c/END/;\nA {1} B\nEND\n", #"(call say (interp "A " (block (int 1)) " B\n"))"#),
		TreeCase("say q :heredoc :c \"EOF\";\nA {1} B\nEOF\n", #"(call say (interp "A " (block (int 1)) " B\n"))"#),
		TreeCase("say q:to/END/;\nA {1} B\nEND\n", #"(call say (str "A {1} B\n"))"#),
		TreeCase("say q:to:s/END/;\nA $x\nEND\n", #"(call say (interp "A " (var $x) "\n"))"#),
		TreeCase("say qq:to:!s/END/;\nA $x\nEND\n", #"(call say (str "A $x\n"))"#),
		// With `:w` the lines are words.
		TreeCase("say q:to:w/END/;\na b\nc\nEND\n", #"(call say (call QUOTEWORDS (name False) (str "a") (str "b") (str "c")))"#),
		TreeCase("say q:to:w:v/END/;\n1 2\nEND\n", #"(call say (words "1" "2"))"#),
	]

	static let severalCases: [TreeCase] = [
		TreeCase("say q:to/A/, qq:to/B/;\none $x\nA\ntwo $x\nB\n", #"(call say (str "one $x\n") (interp "two " (var $x) "\n"))"#),
		TreeCase("say qq:to/A/, qq:to/B/, 3;\none\nA\ntwo\nB\n", #"(call say (str "one\n") (str "two\n") (int 3))"#),
		TreeCase("my $y = q:to/A/ ~ q:to/B/;\none\nA\ntwo\nB\nsay 1", #"(my $y (= (infix ~ (str "one\n") (str "two\n"))))"# + "\n(call say (int 1))"),
	]

	static let tabCases: [TreeCase] = [
		// A tab counts up to the next multiple of eight; what the closing line takes away is taken from every line.
		TreeCase("say q:to/END/;\n\thello\n\t\tworld\n\tEND\n", #"(call say (str "hello\n\tworld\n"))"#),
		TreeCase("say q:to/END/;\n\thello\n\tEND\n", #"(call say (str "hello\n"))"#),
		// A tab that reaches past the indentation leaves the columns it has too many as spaces.
		TreeCase("say q:to/END/;\n\tx\n    END\n", #"(call say (str "    x\n"))"#),
		TreeCase("say q:to/END/;\n    x\n\tEND\n", #"(call say (str "x\n"))"#),
		TreeCase("say q:to/END/;\n        x\n\tEND\n", #"(call say (str "x\n"))"#),
	]

	@Test("any delimiter can hold the word that ends the text", arguments: HeredocAdverbParserTests.delimiterCases)
	func delimiters(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the other adverbs combine with the heredoc", arguments: HeredocAdverbParserTests.adverbCases)
	func adverbs(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("several heredocs on a line take their texts one after the other", arguments: HeredocAdverbParserTests.severalCases)
	func several(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the indentation is counted in columns, with a tab stop every eight", arguments: HeredocAdverbParserTests.tabCases)
	func tabs(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a heredoc without a closing line is an error that names the word", arguments: [
		"say q:to/END/;\nhello\n", "say qq :to 'STOP';\nhello\nEND\n",
	])
	func missingTerminator(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Comp::AdHoc", "parsing \(code.debugDescription)")
	}

	@Test("the word after :to must be closed on its line")
	func unclosedWord() {
		let rejected = failure(of: "say q:to/END;\nhello\nEND\n")
		#expect(rejected?.typeName == "X::Comp::AdHoc")
	}
}
