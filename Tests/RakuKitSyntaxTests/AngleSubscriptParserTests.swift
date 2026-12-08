// Tests of an angle bracket written right after a term: it opens a subscript
// of words whatever follows it, and when nothing closes the subscript the
// text after the bracket decides between "whitespace required before the
// operator" and the failure of a subscript that cannot be closed, with the
// position behind the bracket.
//
// Expected values come from running the language; the programs that were
// tried are in `t/agents/parser-architect/e12-angle/cases.txt` and
// `cases2.txt`, and the rule is the one those programs show in both
// front-ends of the language.

import RakuKitSyntax
import Testing

/// The variables and routines the programs of this file name without declaring them.
private let angleDeclared = ["$a", "$b", "$x", "$y", "@a", "%h", "&f", "&foo"]

/// A program that cannot be parsed, with the error it is rejected with and
/// the text around the position of the error.
struct AngleFailureCase: Sendable, CustomTestStringConvertible {
	let code: String
	let kind: SyntaxError.Kind
	let pre: String
	let post: String

	init(_ code: String, _ kind: SyntaxError.Kind, pre: String, post: String) {
		self.code = code
		self.kind = kind
		self.pre = pre
		self.post = post
	}

	var testDescription: String {
		code.debugDescription
	}
}

private func unclosed(_ code: String, pre: String, post: String, opener: String = "<", closer: String = ">", line: Int = 1) -> AngleFailureCase {
	AngleFailureCase(code, .quoteWordsMissingCloser(opener: opener, closer: closer, openerLine: line), pre: pre, post: post)
}

private func spaced(_ code: String, _ symbol: String, pre: String, post: String) -> AngleFailureCase {
	AngleFailureCase(code, .adHoc(payload: "Whitespace required before \(symbol) operator"), pre: pre, post: post)
}

@Suite("Parser: an angle bracket right after a term")
struct AngleSubscriptParserTests {
	static let unclosedCases: [AngleFailureCase] = [
		// Words follow the bracket, or something that starts none of the forms of a number or a variable
		unclosed("foo<bar", pre: "foo<", post: "bar"),
		unclosed("$x<bar", pre: "$x<", post: "bar"),
		unclosed("%h<a", pre: "%h<", post: "a"),
		unclosed("1<bar", pre: "1<", post: "bar"),
		unclosed("\"a\"<\"b\"", pre: "\"a\"<", post: "\"b\""),
		unclosed("$x<", pre: "$x<", post: "<EOL>"),
		unclosed("$x< bar", pre: "$x<", post: " bar"),
		unclosed("$x<-1", pre: "$x<", post: "-1"),
		unclosed("$x<(1)", pre: "$x<", post: "(1)"),
		unclosed("$x<foo()", pre: "$x<", post: "foo()"),
		unclosed("$x.<bar", pre: "$x.<", post: "bar"),
		// A bracket inside the subscript that closes nothing is balanced against the first, and an escaped one does not count
		unclosed("$x<a<b>", pre: "$x<", post: "a<b>"),
		unclosed("$x<a\\>b", pre: "$x<", post: "a\\>b"),
		// With a dot before the bracket the failure is at the bracket, the dot is part of what precedes it
		unclosed("$x.<", pre: "$x.<", post: "<EOL>"),
		unclosed("$x.< bar", pre: "$x.<", post: " bar"),
		unclosed("$x.<a<b>", pre: "$x.<", post: "a<b>"),
		unclosed("foo.<bar", pre: "foo.<", post: "bar"),
		// With two brackets
		unclosed("$x<<a", pre: "$x<<", post: "a", opener: "<<", closer: ">>"),
		unclosed("$x.<<bar", pre: "$x.<<", post: "bar", opener: "<<", closer: ">>"),
		// With guillemets, with the dot and without it
		unclosed("$x.«bar", pre: "$x.«", post: "bar", opener: "«", closer: "»"),
		unclosed("$x«bar", pre: "$x«", post: "bar", opener: "«", closer: "»"),
		// The line of the opening bracket is the one the message names
		unclosed("\n\n$x<bar", pre: "$x<", post: "bar", line: 3),
	]

	@Test("a subscript that nothing closes is a failure of the quote-words subscript, at the bracket", arguments: AngleSubscriptParserTests.unclosedCases)
	func rejectedAsUnclosed(_ testCase: AngleFailureCase) {
		let rejected = failure(of: testCase.code, declared: angleDeclared)
		#expect(rejected?.primary.kind == testCase.kind, "parsing \(testCase.code.debugDescription)")
		#expect(rejected?.primary.pre == testCase.pre, "parsing \(testCase.code.debugDescription)")
		#expect(rejected?.primary.post == testCase.post, "parsing \(testCase.code.debugDescription)")
		#expect(rejected?.typeName == "X::QuoteWords::Missing::Closer", "parsing \(testCase.code.debugDescription)")
	}

	static let spacedCases: [AngleFailureCase] = [
		// A digit, a sigil or a colon, after any horizontal white space
		spaced("$x<2", "<", pre: "$x<", post: "2"),
		spaced("1<2", "<", pre: "1<", post: "2"),
		spaced("foo<1", "<", pre: "foo<", post: "1"),
		spaced("foo< 1", "<", pre: "foo<", post: " 1"),
		spaced("$x<$y", "<", pre: "$x<", post: "$y"),
		spaced("$x<@a", "<", pre: "$x<", post: "@a"),
		spaced("$x<%h", "<", pre: "$x<", post: "%h"),
		spaced("$x<&f", "<", pre: "$x<", post: "&f"),
		spaced("$x<:a", "<", pre: "$x<", post: ":a"),
		spaced("$x< :a", "<", pre: "$x<", post: " :a"),
		spaced("$x<1+1", "<", pre: "$x<", post: "1+1"),
		// The equal signs are part of the operator and the position is behind them
		spaced("$x<=3", "<=", pre: "$x<=", post: "3"),
		spaced("$x<==3", "<==", pre: "$x<==", post: "3"),
		// With a dot before the bracket
		spaced("$x.<5", "<", pre: "$x.<", post: "5"),
		spaced("$x.<$y", "<", pre: "$x.<", post: "$y"),
		spaced("$x.<:a", "<", pre: "$x.<", post: ":a"),
		spaced("1.<2", "<", pre: "1.<", post: "2"),
		spaced("$x.<=3", "<=", pre: "$x.<=", post: "3"),
	]

	@Test("a digit, a sigil or a colon after the bracket is a comparison that lacks its space, at the end of the operator", arguments: AngleSubscriptParserTests.spacedCases)
	func rejectedAsSpaced(_ testCase: AngleFailureCase) {
		let rejected = failure(of: testCase.code, declared: angleDeclared)
		#expect(rejected?.primary.kind == testCase.kind, "parsing \(testCase.code.debugDescription)")
		#expect(rejected?.primary.pre == testCase.pre, "parsing \(testCase.code.debugDescription)")
		#expect(rejected?.primary.post == testCase.post, "parsing \(testCase.code.debugDescription)")
		#expect(rejected?.typeName == "X::Comp::AdHoc", "parsing \(testCase.code.debugDescription)")
	}

	@Test("the same rule holds for a subscript inside a string")
	func insideString() {
		let unclosed = failure(of: "\"$x<bar\"", declared: angleDeclared)
		#expect(unclosed?.primary.kind == .quoteWordsMissingCloser(opener: "<", closer: ">", openerLine: 1))
		let spaced = failure(of: "\"$x<5\"", declared: angleDeclared)
		#expect(spaced?.primary.kind == .adHoc(payload: "Whitespace required before < operator"))
	}

	/// The words of the subscript of the only statement, `nil` when it is not an associative subscript of words.
	private func words(of code: String) throws -> [String]? {
		let parsed = try parsedStatements(code, declared: angleDeclared)
		guard case .expression(let expression) = try #require(parsed.first).kind,
			case .subscripted(let node) = expression.kind,
			node.kind == .associative,
			case .wordList(let list)? = node.index?.kind
		else {
			return nil
		}
		return list.words
	}

	@Test("a subscript closed by a bracket balanced with the ones inside it is the key between them")
	func balanced() throws {
		#expect(try words(of: "$x<a<b>>") == ["a<b>"])
		#expect(try words(of: "$x<=bar>") == ["=bar"])
		#expect(try words(of: "$x<a b>") == ["a", "b"])
	}

	@Test("a subscript is closed on a later line")
	func closedOnAnotherLine() throws {
		#expect(try words(of: "$x<bar\n>") == ["bar"])
	}

	static let dottedCases: [(dotted: String, plain: String)] = [
		("$x.<bar>", "$x<bar>"),
		("%h.<a b>", "%h<a b>"),
		("$x.{'bar'}", "$x{'bar'}"),
		("$x.<a>.<c>", "$x<a><c>"),
		("$x.<a><c>", "$x<a><c>"),
		("$x.<a>:exists", "$x<a>:exists"),
		("\"$x.<bar>\"", "\"$x<bar>\""),
		("\"@a.[0]\"", "\"@a[0]\""),
		("\"$x.{'bar'}\"", "\"$x{'bar'}\""),
	]

	@Test("a dot before the bracket of a subscript changes nothing", arguments: AngleSubscriptParserTests.dottedCases)
	func dotBeforeTheBracket(dotted: String, plain: String) throws {
		let dottedTree = try tree(dotted, declared: angleDeclared)
		let plainTree = try tree(plain, declared: angleDeclared)
		#expect(dottedTree == plainTree, "parsing \(dotted.debugDescription)")
	}

	@Test("a dotted subscript is the key of the angle brackets")
	func dottedWords() throws {
		#expect(try words(of: "$x.<=bar>") == ["=bar"])
		#expect(try words(of: "$x.<bar>") == ["bar"])
	}

	static let interpolatingKeyCases: [TreeCase] = [
		TreeCase("$x.«a»", #"(key (var $x) (words "a"))"#),
		TreeCase("$x.<<a>>", #"(key (var $x) (words "a"))"#),
		TreeCase("$x«a»", #"(key (var $x) (words "a"))"#),
		TreeCase("$x<<a b>>", #"(key (var $x) (words "a" "b"))"#),
		TreeCase("$x.«a $y»", #"(key (var $x) (call QUOTEWORDS (name True) (str "a") (call QUOTESPLIT (interp (var $y)))))"#),
		TreeCase("$x.<<'a b'>>", #"(key (var $x) (call QUOTEWORDS (name True) (str "a b")))"#),
	]

	@Test("a dotted subscript whose closing bracket interpolates holds the words as its keys", arguments: AngleSubscriptParserTests.interpolatingKeyCases)
	func dottedInterpolatingKeys(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: angleDeclared)
	}

	@Test("the dotted forms inside a string follow the same rule")
	func dottedInsideString() {
		let unclosed = failure(of: "\"$x.<bar\"", declared: angleDeclared)
		#expect(unclosed?.primary.kind == .quoteWordsMissingCloser(opener: "<", closer: ">", openerLine: 1))
		#expect(unclosed?.primary.post == "bar\"")
		let spaced = failure(of: "\"$x.<5\"", declared: angleDeclared)
		#expect(spaced?.primary.kind == .adHoc(payload: "Whitespace required before < operator"))
	}

	@Test("a dot after a space is still not a subscript", arguments: ["$x .<bar>", "$x. <bar>"])
	func spacedDot(code: String) {
		let rejected = failure(of: code, declared: angleDeclared)
		#expect(rejected != nil, "parsing \(code)")
	}

	@Test("a bracket after a space is still the comparison")
	func spacedComparison() throws {
		try expectParsed(TreeCase("$x <3", "(chain (var $x) < (int 3))"), declared: angleDeclared)
		try expectParsed(TreeCase("1 <2", "(chain (int 1) < (int 2))"), declared: angleDeclared)
	}
}
