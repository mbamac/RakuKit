// Tests of a prefix operator called like a method (`42.:<->`), pairs with a
// number in front of the name in a chain, the obsolete `<STDIN>`, and heredocs
// whose text is read after the block that closes on the same line.
// Expected values come from running the language.

import RakuKitSyntax
import Testing

@Suite("Parser: a prefix operator called with a dot and a colon")
struct PrefixCallParserTests {
	@Test("a dot, a colon and the name of the operator call it on the term in front", arguments: [
		TreeCase("42.:<->", "(prefix - (int 42))"),
		TreeCase("$x.:<->", "(prefix - (var $x))"),
		TreeCase("42.:«~»", "(prefix ~ (int 42))"),
		TreeCase("42.:<<~>>", "(prefix ~ (int 42))"),
		TreeCase("42.:<<'~'>>", "(prefix ~ (int 42))"),
		TreeCase("42.:[\"~\"]", "(prefix ~ (int 42))"),
		TreeCase("$x.:<->.abs", "(method abs (prefix - (var $x)))"),
	])
	func calls(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an operator that does not exist is an undeclared symbol")
	func unknownOperator() {
		let rejected = failure(of: "42.:<nope>")
		#expect(rejected?.typeName == "X::Undeclared::Symbols")
	}

	@Test("an operator whose name is not known while the program is read is too complex")
	func computedOperator() {
		let rejected = failure(of: "42.:[$x]")
		#expect(rejected?.typeName == "X::Syntax::Extension::TooComplex")
	}

	@Test("a constant and an expression name the operator when their value is known", arguments: [
		(code: "constant $s = \"-\"; 5.:[$s]", value: "-", tree: "(prefix - (int 5))"),
		(code: "5.:['+' ~ '^']", value: "+^", tree: "(prefix +^ (int 5))"),
	])
	func knownValue(code: String, value: String, tree: String) throws {
		let environment = TestEnvironment()
		environment.compileTimeAnswer = value
		let shown = try Parser.parse(code, environment: environment).treeDescription
		#expect(shown.hasSuffix(tree), "\(shown)")
	}

	@Test("a name that is no operator is an undeclared symbol")
	func unknownName() {
		#expect(failure(of: "5.:[\"nope\"]")?.typeName == "X::Undeclared::Symbols")
	}
}

@Suite("Parser: pairs in a chain, one with a number in front of its name")
struct PairChainParserTests {
	@Test("a pair with a number in front of the name is part of the chain", arguments: [
		TreeCase(":a:!b:42c", "(list , (pair a (name True)) (pair b (name False)) (pair c (int 42)))"),
		TreeCase("my @a = :a:!b:42c", "(my @a (= (list , (pair a (name True)) (pair b (name False)) (pair c (int 42)))))"),
		TreeCase(":a :42b", "(list , (pair a (name True)) (pair b (int 42)))"),
	])
	func chain(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

@Suite("Parser: the obsolete reading of lines")
struct ObsoleteReadParserTests {
	@Test("<STDIN> is the obsolete way to read lines")
	func obsolete() {
		let rejected = failure(of: "<STDIN>")
		#expect(rejected?.typeName == "X::Obsolete")
	}

	@Test("with a space or another word inside, the brackets hold plain words", arguments: [
		TreeCase("<STDIN >", #"(words "STDIN")"#),
		TreeCase("< STDIN>", #"(words "STDIN")"#),
		TreeCase("<STDIN x>", #"(words "STDIN" "x")"#),
	])
	func words(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

@Suite("Parser: heredocs and the blocks that close on the line of their form")
struct HeredocScopeParserTests {
	@Test("the text sees a variable from outside the block that closed on the line")
	func outerVariable() throws {
		try expectParsed(TreeCase("{ my $y; qq:to/END/ }\n$x\nEND\n", #"(block (my $y) (interp (var $x) "\n"))"#))
	}

	@Test("the text does not see a variable of the block that closed on the line")
	func closedVariable() {
		let rejected = failure(of: "{ my $y; qq:to/END/ }\n$y\nEND\n")
		#expect(rejected?.typeName == "X::Undeclared")
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$y"))
	}

	@Test("a variable of a block that is still open is seen")
	func openVariable() throws {
		try expectParsed(TreeCase("{ my $y; qq:to/END/;\n$y\nEND\n}", #"(block (my $y) (interp (var $y) "\n"))"#))
	}
}
