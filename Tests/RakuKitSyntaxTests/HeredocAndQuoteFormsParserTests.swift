// Tests of the heredoc forms (`q:to/END/`, `qq:to/END/`) and the quotation
// marks that are no ASCII characters.

import RakuKitSyntax
import Testing

// MARK: - Heredocs

@Suite("Parser: heredocs")
struct HeredocParserTests {
	@Test("the text runs from the line after the term to the line that holds the terminator", arguments: [
		TreeCase("say q:to/END/;\nhello\nEND\n", #"(call say (str "hello\n"))"#),
		TreeCase("say q:to/END/;\nhello\nworld\nEND\n", #"(call say (str "hello\nworld\n"))"#),
		TreeCase("say q:to/END/;\na\n\nb\nEND\n", #"(call say (str "a\n\nb\n"))"#),
		TreeCase("say q:to<END>;\nx\nEND\n", #"(call say (str "x\n"))"#),
		TreeCase("say q:to/END/;\nEND\n", #"(call say (str ""))"#),
	])
	func plain(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the indent of the line with the terminator is taken from every line", arguments: [
		TreeCase("say q:to/END/;\n    hello\n      world\n    END\nsay 2", #"(call say (str "hello\n  world\n"))"# + "\n(call say (int 2))"),
		TreeCase("say q:to/END/;\n  a\n    END\n", #"(call say (str "a\n"))"#),
	])
	func indent(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the other forms of the word interpolate or not as their letters say", arguments: [
		TreeCase("say qq:to/END/;\nA $x B\nEND\n", #"(call say (interp "A " (var $x) " B\n"))"#),
		TreeCase("say Q:to/END/;\n$x\nEND\n", #"(call say (str "$x\n"))"#),
		TreeCase("say q:to/END/;\n$x\nEND\n", #"(call say (str "$x\n"))"#),
	])
	func interpolation(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("code after the term on its line goes on, and so does the code after the terminator", arguments: [
		TreeCase("say q:to/END/.raku;\nx\nEND\n", #"(call say (method raku (str "x\n")))"#),
		TreeCase("my $y = q:to/END/;\nx\nEND\nsay 1", #"(my $y (= (str "x\n")))"# + "\n(call say (int 1))"),
		TreeCase("say q:to/A/, q:to/B/;\none\nA\ntwo\nB\n", #"(call say (str "one\n") (str "two\n"))"#),
	])
	func surroundings(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a text without its terminator is an error")
	func missingTerminator() {
		let rejected = failure(of: "say q:to/END/;\nhello\n")
		#expect(rejected?.primary.kind == .adHoc(payload: "Ending delimiter END not found"))
		#expect(rejected?.typeName == "X::Comp::AdHoc")
	}
}

// MARK: - Typographic quotation marks

@Suite("Parser: typographic quotation marks")
struct TypographicQuoteParserTests {
	@Test("double marks quote like the ASCII double quote", arguments: [
		TreeCase("\u{201C}a\u{201D}", #"(str "a")"#),
		TreeCase("\u{201E}a\u{201D}", #"(str "a")"#),
		TreeCase("\u{201D}a\u{201D}", #"(str "a")"#),
		TreeCase("\u{201C}a $x b\u{201D}", #"(interp "a " (var $x) " b")"#),
		TreeCase("\u{201C}a\"b\u{201D}", #"(str "a\"b")"#),
	])
	func double(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("single marks quote like the ASCII apostrophe", arguments: [
		TreeCase("\u{2018}a\u{2019}", #"(str "a")"#),
		TreeCase("\u{201A}a\u{2019}", #"(str "a")"#),
		TreeCase("\u{2019}a\u{2019}", #"(str "a")"#),
		TreeCase("\u{2018}a $x\u{2019}", #"(str "a $x")"#),
		TreeCase("\u{2018}a\\\u{2019}b\u{2019}", "(str \"a\u{2019}b\")"),
	])
	func single(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the corner brackets quote their text as it is", arguments: [
		TreeCase("\u{FF62}a $x\\n\u{FF63}", "(str \"a $x\\\\n\")"),
	])
	func corners(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("marks that differ nest, and the text between is kept", arguments: [
		TreeCase("\u{201C}a\u{201C}b\u{201D}c\u{201D}", "(str \"a\u{201C}b\u{201D}c\")"),
		TreeCase("\u{FF62}a\u{FF62}b\u{FF63}c\u{FF63}", "(str \"a\u{FF62}b\u{FF63}c\")"),
	])
	func nesting(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a text that is never closed is an error", arguments: ["\u{201C}abc", "\u{2018}abc", "\u{FF62}abc"])
	func unclosed(code: String) {
		#expect(failure(of: code) != nil)
	}
}
