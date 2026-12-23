// Tests of the quoting forms (`q`, `qq`, `Q` and their delimiters), blocks and
// subscripts inside strings, and word lists. Expected values come from running
// the language.

import RakuKitSyntax
import Testing

// MARK: - Delimiters

@Suite("Parser: quoting forms and their delimiters")
struct QuoteDelimiterTests {
	static let delimiterCases: [TreeCase] = [
		TreeCase("q{abc}", #"(str "abc")"#),
		TreeCase("q[abc]", #"(str "abc")"#),
		TreeCase("q<abc>", #"(str "abc")"#),
		TreeCase("q/a b/", #"(str "a b")"#),
		TreeCase("q!a!", #"(str "a")"#),
		TreeCase("q,a,", #"(str "a")"#),
		TreeCase("q//", #"(str "")"#),
		TreeCase("q«a b»", #"(str "a b")"#),
		TreeCase("Q{abc}", #"(str "abc")"#),
		TreeCase("qq{abc}", #"(str "abc")"#),
		// Space between the word and the delimiter is allowed; a parenthesis
		// directly after the word is a call (see below).
		TreeCase("q (a b)", #"(str "a b")"#),
		TreeCase("q <a b>", #"(str "a b")"#),
		TreeCase("q {a}", #"(str "a")"#),
		TreeCase("qq {a}", #"(str "a")"#),
	]

	static let nestingCases: [TreeCase] = [
		// Brackets nest; the delimiter that is repeated counts as one.
		TreeCase("q{a {b} c}", #"(str "a {b} c")"#),
		TreeCase("q [a [b] c]", #"(str "a [b] c")"#),
		TreeCase("q<a <b> c>", #"(str "a <b> c")"#),
		TreeCase("Q{a{b}c}", #"(str "a{b}c")"#),
		TreeCase("q{{ab}}", #"(str "ab")"#),
		TreeCase("q[[$foo $bar]]", #"(str "$foo $bar")"#),
		TreeCase("q{{a}b}}", #"(str "a}b")"#),
		TreeCase("q<<a>>", #"(str "a")"#),
	]

	static let singleQuoteEscapeCases: [TreeCase] = [
		// Only the backslash and the delimiters can be escaped; any other
		// backslash stays.
		TreeCase(#"q{a\}b}"#, #"(str "a}b")"#),
		TreeCase(#"q{a\{b}"#, #"(str "a{b")"#),
		TreeCase(#"q[a\[b\]c\\d\e]"#, #"(str "a[b]c\\d\\e")"#),
		TreeCase(#"q{a\\b}"#, #"(str "a\\b")"#),
		TreeCase(#"q{a\nb}"#, #"(str "a\\nb")"#),
		TreeCase(#"q{a\'b}"#, #"(str "a\\'b")"#),
		TreeCase(#"q!a\!b!"#, #"(str "a!b")"#),
		TreeCase(#"'a\'b'"#, #"(str "a'b")"#),
	]

	static let doubleQuoteEscapeCases: [TreeCase] = [
		TreeCase(#"qq{a\tb\n}"#, #"(str "a\tb\n")"#),
		TreeCase(#"qq{a\{b\}c}"#, #"(str "a{b}c")"#),
		TreeCase(#"qq!a\!b!"#, #"(str "a!b")"#),
		TreeCase(#"qq{\$x \@a}"#, #"(str "$x @a")"#),
		TreeCase(#"qq{a\\b}"#, #"(str "a\\b")"#),
		TreeCase(#"qq{\x41\o102}"#, #"(str "AB")"#),
		TreeCase(#"qq{a\eb}"#, #"(str "a\x[1b]b")"#),
	]

	static let verbatimCases: [TreeCase] = [
		// No escape sequence and no interpolation.
		TreeCase(#"Q{a\nb\\c $x}"#, #"(str "a\\nb\\\\c $x")"#),
		TreeCase(#"Q[a\x41]"#, #"(str "a\\x41")"#),
		TreeCase("Q{a {1} $x}", #"(str "a {1} $x")"#),
		// A backslash in front of the closing delimiter does not protect it.
		TreeCase(#"Q{a\}"#, #"(str "a\\")"#),
	]

	@Test("any character after the word, with optional space, delimits the text", arguments: QuoteDelimiterTests.delimiterCases)
	func delimiters(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("paired delimiters nest and a repeated opening delimiter is one delimiter", arguments: QuoteDelimiterTests.nestingCases)
	func nesting(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a text without interpolation takes only the backslash and the delimiters as escapes", arguments: QuoteDelimiterTests.singleQuoteEscapeCases)
	func singleQuoteEscapes(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a text with interpolation replaces its escape sequences", arguments: QuoteDelimiterTests.doubleQuoteEscapeCases)
	func doubleQuoteEscapes(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a text in the big form has no escapes at all", arguments: QuoteDelimiterTests.verbatimCases)
	func verbatim(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a parenthesis directly after the word makes a call, with space it delimits a text", arguments: [
		TreeCase("q(1)", "(call q (int 1))"),
		TreeCase("qq(1)", "(call qq (int 1))"),
		TreeCase("Q(1)", "(call Q (int 1))"),
		TreeCase("q (1)", #"(str "1")"#),
	])
	func parenthesisAfterWord(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a quoting word in front of a fat arrow is the key of a pair", arguments: [
		TreeCase("q => 1", "(pair q (int 1))"),
		TreeCase("qq => 1", "(pair qq (int 1))"),
		TreeCase("Q => 1", "(pair Q (int 1))"),
	])
	func wordBeforeFatArrow(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a word the program declared as its own routine is no quoting form")
	func declaredWordIsNotQuoting() throws {
		let parsed = try parsedStatements("sub q($a) { }\nq 1")
		#expect(parsed.last?.treeDescription == "(call q (int 1))")
	}

	@Test("a hash sign cannot delimit a text")
	func hashDelimiter() {
		let rejected = failure(of: "q #a#")
		#expect(rejected?.primary.kind == .adHoc(payload: "# not allowed as delimiter"))
		#expect(rejected?.typeName == "X::Comp::AdHoc")
	}

	@Test("a closing bracket cannot open a text")
	func closingBracketDelimiter() {
		let rejected = failure(of: "q )")
		#expect(rejected?.primary.kind == .adHoc(payload: "Use of a closing delimiter for an opener is reserved"))
	}

	@Test("a text that never ends names its delimiter and the line it started on", arguments: [
		("q{abc", "}", "{", 1),
		("q{{abc}", "}}", "{{", 1),
		("\n\nqq<abc", ">", "<", 3),
		("q/abc", "/", "/", 1),
	])
	func unterminated(code: String, closing: String, opening: String, line: Int) {
		let rejected = failure(of: code)
		#expect(
			rejected?.primary.kind
				== .adHoc(payload: "Couldn't find terminator \(closing) (corresponding \(opening) was at line \(line))"),
			"parsing \(code.debugDescription)")
	}
}

@Suite("Parser: a declared name that is also a quoting word")
struct QuotingWordNameTests {
	@Test("in front of a closing bracket, or once declared, the word is the name", arguments: [
		"class Box { }; class Q { }; my Box[Q] $p",
		"class Q { }; sub f($t) { }; f(Q)",
		"class Q { }; { Q }",
		"class Q { }; say <a Q>",
	])
	func name(code: String) throws {
		_ = try tree(code, declared: syntaxVariables)
	}

	@Test("a role of that name takes arguments in square brackets")
	func parameterized() throws {
		let shown = try tree("role Q[::T] { }; my Q[Int] $q", declared: syntaxVariables)
		#expect(shown.contains("Q[Int]"), "\(shown)")
	}
}

// MARK: - Interpolation

@Suite("Parser: variables, blocks and subscripts in strings")
struct InterpolationParserTests {
	static let blockCases: [TreeCase] = [
		TreeCase(#""{1 + 1}""#, "(interp (block (infix + (int 1) (int 1))))"),
		TreeCase(#""{$b}x""#, #"(interp (block (var $b)) "x")"#),
		TreeCase(#""{1}""#, "(interp (block (int 1)))"),
		TreeCase(#""$b {1}""#, #"(interp (var $b) " " (block (int 1)))"#),
		TreeCase(#""a{}b""#, #"(interp "a" (block) "b")"#),
		TreeCase(#""x{$b}y{$x}z""#, #"(interp "x" (block (var $b)) "y" (block (var $x)) "z")"#),
		// Braces that delimit the text are no block.
		TreeCase("qq{a {1+1} b}", #"(str "a {1+1} b")"#),
		TreeCase("qq{a{$x}b}", #"(interp "a{" (var $x) "}b")"#),
		TreeCase("qq<a {1+1} b>", #"(interp "a " (block (infix + (int 1) (int 1))) " b")"#),
	]

	static let subscriptCases: [TreeCase] = [
		TreeCase(#""$b[0]""#, "(interp (index (var $b) (int 0)))"),
		TreeCase(#""$b<x>""#, #"(interp (key (var $b) (words "x")))"#),
		TreeCase(#""$b{'x'}""#, #"(interp (key (var $b) (str "x")))"#),
		TreeCase(#""$b()""#, "(interp (invoke (var $b)))"),
		TreeCase(#""$b[0]x""#, #"(interp (index (var $b) (int 0)) "x")"#),
		TreeCase(#""@a[]""#, "(interp (index (var @a)))"),
		TreeCase(#""@a[0]""#, "(interp (index (var @a) (int 0)))"),
		TreeCase(#""%h<a>""#, #"(interp (key (var %h) (words "a")))"#),
		TreeCase(#""%h{'a'}""#, #"(interp (key (var %h) (str "a")))"#),
		// A block followed by a bracket is a block and text.
		TreeCase(#""{$x}[0]""#, #"(interp (block (var $x)) "[0]")"#),
	]

	static let methodCases: [TreeCase] = [
		TreeCase(#""$x.foo()""#, "(interp (method foo (var $x)))"),
		TreeCase(#""$b.uc()""#, "(interp (method uc (var $b)))"),
		TreeCase(#""$x.uc().lc()""#, "(interp (method lc (method uc (var $x))))"),
		TreeCase(#""$x.uc.lc()""#, "(interp (method lc (method uc (var $x))))"),
		TreeCase(#""@a.elems()""#, "(interp (method elems (var @a)))"),
		// A method name that does not end in a call is text.
		TreeCase(#""$x.foo""#, #"(interp (var $x) ".foo")"#),
		TreeCase(#""$x.uc.lc""#, #"(interp (var $x) ".uc.lc")"#),
		TreeCase(#""$x.""#, #"(interp (var $x) ".")"#),
	]

	static let plainTextCases: [TreeCase] = [
		// These sigils interpolate only with a subscript or a call after them.
		TreeCase(#""@a""#, #"(str "@a")"#),
		TreeCase(#""%h""#, #"(str "%h")"#),
		TreeCase(#""a@b.c""#, #"(str "a@b.c")"#),
		TreeCase(#""x@a.y""#, #"(str "x@a.y")"#),
		TreeCase(#""a@""#, #"(str "a@")"#),
	]

	@Test("a block in a string runs in place and its value is the text", arguments: InterpolationParserTests.blockCases)
	func blocks(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a subscript, a call or a key directly after a variable is part of the interpolation", arguments: InterpolationParserTests.subscriptCases)
	func subscripts(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("method calls interpolate only when the chain ends in parentheses", arguments: InterpolationParserTests.methodCases)
	func methods(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an array or hash sign without a subscript is text", arguments: InterpolationParserTests.plainTextCases)
	func plainText(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a block in a string has a scope of its own, opened and closed in pairs")
	func blockScope() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse(#""{ my $z = 3; $z }""#, environment: environment)
		#expect(program.treeDescription == "(interp (block (my $z (= (int 3))) (var $z)))")
		#expect(environment.openedKinds == [.block])
		#expect(environment.depth == 1)
		guard case .expression(let expression) = try #require(program.statements.first).kind,
			case .interpolated(let segments) = expression.kind,
			case .block(let block)? = segments.first
		else {
			Issue.record("expected an interpolated string that starts with a block")
			return
		}
		#expect(block.scope == environment.openedScopes[0])
	}

	@Test("a variable declared in a block in a string is not visible after the string")
	func blockDeclarationIsLocal() {
		let rejected = failure(of: #""{ my $z = 3 }"; say $z"#)
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$z"))
	}

	@Test("a block in a string that is never closed is an error")
	func unclosedBlock() {
		let rejected = failure(of: #""a {1 + 1"#)
		#expect(rejected?.primary.kind == .missing(what: "block"))
		#expect(rejected?.typeName == "X::Syntax::Missing")
	}

	@Test("a variable name in braces is the syntax of another language")
	func bracedVariableName() {
		let rejected = failure(of: #""${x}""#)
		#expect(rejected?.typeName == "X::Obsolete")
		#expect(rejected?.primary.kind == .obsolete(old: "${x}", replacement: "{$x}", when: "in Raku"))
	}

	@Test("an angle bracket directly after a variable is a subscript, and an unclosed one is an error", arguments: [
		#""$x<5""#, #"say "$x<5 and more""#,
	])
	func unclosedAngleSubscript(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .adHoc(payload: "Whitespace required before < operator"), "parsing \(code)")
	}

	@Test("a hyphen or apostrophe inside a name continues it, so the longest name must be declared", arguments: [
		(#""$foo-bar""#, "$foo-bar"), (#""$foo's""#, "$foo's"),
	])
	func longestNameWins(code: String, variable: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: variable), "parsing \(code)")
	}
}

// MARK: - Character names

@Suite("Parser: characters written by number and name")
struct CharacterEscapeParserTests {
	@Test("a character is written by its number or its name", arguments: [
		TreeCase(#""\c111""#, #"(str "o")"#),
		TreeCase(#""\c[111,107]""#, #"(str "ok")"#),
		TreeCase(#""\c[LATIN SMALL LETTER O, LATIN SMALL LETTER K]""#, #"(str "ok")"#),
		TreeCase(#""\c[latin small letter a]""#, #"(str "a")"#),
		TreeCase(#""\c[LF]""#, #"(str "\n")"#),
		TreeCase(#""a\c111b""#, #"(str "aob")"#),
		TreeCase(#"qq{\c[107]}"#, #"(str "k")"#),
		TreeCase(#""\e""#, #"(str "\x[1b]")"#),
	])
	func characters(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a character name that no character has is an error naming it")
	func unknownName() {
		let rejected = failure(of: #""\c[NO SUCH NAME]""#)
		#expect(rejected?.primary.kind == .adHoc(payload: "Unrecognized character name [NO SUCH NAME]"))
		#expect(rejected?.typeName == "X::Comp::AdHoc")
	}

	@Test("a number beyond Unicode is an error")
	func numberBeyondUnicode() {
		let rejected = failure(of: #""\c[1114112]""#)
		#expect(rejected?.primary.typeName == "X::AdHoc")
		#expect(rejected?.primary.message == "chr codepoint 1114112 (0x110000) is out of bounds")
	}
}

// MARK: - Word lists

@Suite("Parser: word lists with spaces inside the brackets")
struct SpacedWordListParserTests {
	@Test("spaces inside the brackets do not make words", arguments: [
		TreeCase("< a >", #"(words "a")"#),
		TreeCase("<  a   b  >", #"(words "a" "b")"#),
		TreeCase("< >", "(words)"),
		TreeCase("<   >", "(words)"),
		TreeCase("+< a b >", #"(prefix + (words "a" "b"))"#),
		TreeCase("say < a >", #"(call say (words "a"))"#),
	])
	func spacing(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a word list holds a single word, several words or none, as written")
	func shape() throws {
		let single = try Parser.parse("<a>", environment: TestEnvironment())
		guard case .expression(let expression) = try #require(single.statements.first).kind,
			case .wordList(let list) = expression.kind
		else {
			Issue.record("expected a word list")
			return
		}
		#expect(list.words == ["a"])
		let empty = try Parser.parse("< >", environment: TestEnvironment())
		guard case .expression(let emptyExpression) = try #require(empty.statements.first).kind,
			case .wordList(let emptyList) = emptyExpression.kind
		else {
			Issue.record("expected a word list")
			return
		}
		#expect(emptyList.words.isEmpty)
	}
}
