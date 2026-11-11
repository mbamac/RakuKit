// Tests of the parser for regex literals: the tree of the pattern, the scope a
// regex opens, the source text it keeps, the warning about spaces and the
// errors. Regex syntax the parser does not build a tree for is refused as not
// yet implemented.

import RakuKitSyntax
import Testing

private func expectTree(_ testCase: TreeCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let actual = try tree(testCase.code)
	#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)", sourceLocation: sourceLocation)
}

@Suite("Parser: regex literals")
struct RegexParserTests {
	@Test("a pattern is a sequence of atoms, each with an optional quantifier", arguments: [
		TreeCase("/abc/", #"(regex (lit "abc"))"#),
		TreeCase(#"/^ \d+ $/"#, "(regex (seq (anchor ^) (quant + (class digit)) (anchor $)))"),
		TreeCase("/ <alpha> /", "(regex (rule alpha))"),
		TreeCase("/ab+/", #"(regex (seq (lit "a") (quant + (lit "b"))))"#),
		TreeCase("/a.*?b/", #"(regex (seq (lit "a") (quant *? (class any)) (lit "b")))"#),
		TreeCase(#"/\D/"#, "(regex (class !digit))"),
		TreeCase("/'a b'+/", #"(regex (quant + (lit "a b")))"#),
		TreeCase(#"/a\.b/"#, #"(regex (lit "a.b"))"#),
		TreeCase("/<.ws> <?alpha> <!digit>/", "(regex (seq (rule .ws) (rule ?alpha) (rule !digit)))"),
	])
	func patterns(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a regex is a term: it can be matched, assigned and used as an argument", arguments: [
		TreeCase("'abc' ~~ /b/", #"(chain (str "abc") ~~ (regex (lit "b")))"#),
		TreeCase("my $r = / <alpha> /", "(my $r (= (regex (rule alpha))))"),
		TreeCase("say /a/", #"(call say (regex (lit "a")))"#),
		TreeCase("$a ~~ /a/ and 1", #"(infix and (chain (var $a) ~~ (regex (lit "a"))) (int 1))"#),
	])
	func regexAsTerm(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a slash after a term is division", arguments: [
		TreeCase("$a / 2", "(infix / (var $a) (int 2))"),
		TreeCase("1 / 2", "(infix / (int 1) (int 2))"),
		TreeCase("$a / $b / 2", "(infix / (infix / (var $a) (var $b)) (int 2))"),
	])
	func division(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a regex opens a scope of its own and the node keeps it")
	func scope() throws {
		let environment = TestEnvironment(declared: commonVariables)
		let program = try Parser.parse("/a/", environment: environment)
		let statement = try #require(program.statements.first)
		guard case .expression(let expression) = statement.kind, case .regex(let literal) = expression.kind else {
			Issue.record("not a regex: \(program.treeDescription)")
			return
		}
		#expect(environment.openedKinds == [.regex])
		#expect(environment.openedScopes == [literal.scope])
		#expect(environment.depth == 1)
	}

	@Test("the source text of a regex is the text between its slashes, slashes included")
	func sourceText() throws {
		let text = "my $r = / <alpha> /"
		let source = Source(text)
		let program = try Parser.parse(text, environment: TestEnvironment(declared: commonVariables))
		let statement = try #require(program.statements.first)
		guard case .expression(let expression) = statement.kind, case .declaration(let declaration) = expression.kind,
			case .assign(let value)? = declaration.initializer, case .regex(let literal) = value.kind
		else {
			Issue.record("not a regex initializer: \(program.treeDescription)")
			return
		}
		#expect(source.text(in: literal.range) == "/ <alpha> /")
	}

	@Test("a space between two word characters is not significant and is reported")
	func insignificantSpace() throws {
		var parser = Parser(source: Source("/a b/"), environment: TestEnvironment(declared: commonVariables))
		_ = try parser.parseProgram()
		#expect(parser.worries.map { $0.kind } == [.regexInsignificantWhitespace])
		#expect(parser.worries.first?.typeName == "X::Syntax::Regex::InsignificantWhitespace")
	}

	@Test("spaces in other places are ignored without a warning", arguments: ["/ a /", "/ a+ /", "/ ^ a $ /", "/ <alpha> <alpha> /"])
	func spacesWithoutWarning(code: String) throws {
		var parser = Parser(source: Source(code), environment: TestEnvironment(declared: commonVariables))
		_ = try parser.parseProgram()
		#expect(parser.worries.isEmpty, "parsing \(code)")
	}

	@Test("a quantifier applies to the last grapheme of a word, not to the last scalar")
	func graphemeQuantifier() throws {
		let actual = try tree("/ae\u{301}+/")
		#expect(actual == "(regex (seq (lit \"a\") (quant + (lit \"e\u{301}\"))))")
	}

	@Test("escapes for control characters and code points are literals", arguments: [
		TreeCase(#"/\t/"#, #"(regex (lit "\t"))"#),
		TreeCase(#"/\x41/"#, #"(regex (lit "A"))"#),
		TreeCase(#"/\x[263a]/"#, "(regex (lit \"\u{263a}\"))"),
		TreeCase(#"/\o101/"#, #"(regex (lit "A"))"#),
	])
	func escapes(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}
}

@Suite("Parser: regex errors")
struct RegexErrorTests {
	@Test("a regex that is never closed")
	func unterminated() {
		let rejected = failure(of: "/abc")
		#expect(rejected?.primary.kind == .regexUnterminated)
		#expect(rejected?.typeName == "X::Syntax::Regex::Unterminated")
	}

	@Test("a regex with nothing in it is an error", arguments: ["//", "/ /"])
	func nullRegex(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .regexNull, "parsing \(code)")
		#expect(rejected?.typeName == "X::Syntax::Regex::NullRegex", "parsing \(code)")
	}

	@Test("a quantifier with nothing to quantify", arguments: ["/+/", "/a ++/", "/*/", "/?/"])
	func solitaryQuantifier(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .regexSolitaryQuantifier, "parsing \(code)")
	}

	@Test("a character that is neither a word character nor regex syntax must be quoted")
	func unrecognizedMetacharacter() {
		let rejected = failure(of: "/a-b/")
		#expect(rejected?.primary.kind == .regexUnrecognizedMetachar(metachar: "-"))
		#expect(rejected?.typeName == "X::Syntax::Regex::UnrecognizedMetachar")
	}

	@Test("a backslash in front of a space is an error")
	func unspace() {
		let rejected = failure(of: #"/a\ b/"#)
		#expect(rejected?.primary.kind == .regexUnspace(char: " "))
		#expect(rejected?.typeName == "X::Syntax::Regex::Unspace")
	}

	@Test("an unknown backslash sequence")
	func unknownBackslash() {
		let rejected = failure(of: #"/a\qb/"#)
		#expect(rejected?.primary.kind == .unrecognizedBackslash(sequence: "q", suggestion: nil))
	}

	@Test("the backslash form of a word boundary from another language is obsolete")
	func obsoleteWordBoundary() {
		let rejected = failure(of: #"/a\bb/"#)
		#expect(rejected?.primary.typeName == "X::Obsolete")
	}

	@Test("a separator modifier without a quantifier on the left is an error")
	func missingQuantifierBeforeSeparator() {
		let rejected = failure(of: "/a %/")
		#expect(rejected?.primary.typeName == "X::Comp::AdHoc")
		#expect(rejected?.primary.message.contains("Missing quantifier on the left argument of %") == true)
	}

	@Test("a closing parenthesis with no opening one leaves the regex unfinished")
	func strayParenthesis() {
		let rejected = failure(of: "/a)/")
		#expect(rejected?.primary.typeName == "X::Comp::AdHoc")
		#expect(rejected?.primary.message.contains("Unable to parse regex; couldn't find final '/'") == true)
	}

	@Test("regex syntax beyond the first subset is not yet implemented", arguments: [
		"/a|b/", "/a&b/", "/[ab]/", "/(a)/", "/{ 1 }/", "/a ** 2/", "/a+ % ','/", "/a+:/", "/:i a/",
		"/<[a..z]>/", "/<:L>/", "/<?{ 1 }>/", "/$x/", "/<$x>/", "/<a=b>/", "/<a: 1>/", "/<?before a>/",
		"/<< a >>/", "/<|w>/", "/\"$a\"/", #"/\T/"#, "/a ~ b c/",
	])
	func notYetImplemented(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("the other quoting forms of a regex are not yet implemented", arguments: ["m/a/", "rx/a/", "s/a/b/"])
	func quotingConstructs(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code)")
	}
}
