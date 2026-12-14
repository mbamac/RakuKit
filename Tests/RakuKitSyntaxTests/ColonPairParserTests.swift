// Tests of colon pairs that follow one another, pairs made of a named capture,
// a routine name with a colon pair stuck to it, an unknown metacharacter in a
// regex whose closing delimiter is missing, and a hyper prefix operator.
// Expected values come from running the language.

import RakuKitSyntax
import Testing

@Suite("Parser: colon pairs one after the other and pairs of captures")
struct ColonPairSequenceParserTests {
	@Test("a pair directly after a pair in colon form is a list of both", arguments: [
		TreeCase(":a :b :c", "(list , (pair a (name True)) (pair b (name True)) (pair c (name True)))"),
		TreeCase(":a:b:c", "(list , (pair a (name True)) (pair b (name True)) (pair c (name True)))"),
		TreeCase(":a :b", "(list , (pair a (name True)) (pair b (name True)))"),
		TreeCase(":a(1) :b(2)", "(list , (pair a (group (int 1))) (pair b (group (int 2))))"),
		TreeCase(":a :!b", "(list , (pair a (name True)) (pair b (name False)))"),
		// In a call the pairs are two named arguments, not a list.
		TreeCase("say :a :b", "(call say (named a (name True)) (named b (name True)))"),
	])
	func sequence(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a named capture under its own name is a pair", arguments: [
		TreeCase(":$<fee>", #"(pair fee (key (var $/) (words "fee")))"#),
		TreeCase(":@<fie>", #"(pair fie (context @ (group (key (var $/) (words "fie")))))"#),
		TreeCase(":%<foe>", #"(pair foe (context % (group (key (var $/) (words "foe")))))"#),
	])
	func captures(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

@Suite("Parser: a colon pair stuck to the name of a routine")
struct RoutineWithPairParserTests {
	@Test("the whole text is the name of a routine nobody declared", arguments: [
		("foo:bar", "foo:bar"), ("foo:bar 1", "foo:bar"), ("foo:bar:baz", "foo:bar:baz"), ("say:bar 1", "say:bar"),
	])
	func undeclared(code: String, routine: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Undeclared::Symbols", "parsing \(code)")
		#expect(rejected?.primary.message == "Undeclared routine:\n    \(routine) used at line 1", "parsing \(code)")
	}
}

@Suite("Parser: errors that are sorrows and operators that are not yet implemented")
struct RoundThreeParserTests {
	@Test("an unknown metacharacter in a regex without a closing delimiter is a group of errors")
	func metacharacterGroup() {
		let rejected = failure(of: "m\u{2603}.\u{2604}")
		#expect(rejected?.typeName == "X::Comp::Group")
	}

	@Test("an unknown metacharacter in a closed regex is one error of its own class")
	func metacharacterSingle() {
		let rejected = failure(of: "m/a\u{2604}/")
		#expect(rejected?.typeName == "X::Syntax::Regex::UnrecognizedMetachar")
	}

	@Test("a hyper operator in front of a list of words applies to the words", arguments: ["|<< <a x y z>", "|\u{00AB} <a x y z>"])
	func hyperPrefix(code: String) throws {
		let text = try tree(code)
		#expect(text.hasPrefix("(call METAOP_HYPER_PREFIX "), "parsing \(code): \(text)")
		#expect(text.contains(#"(words "a" "x" "y" "z")"#), "parsing \(code): \(text)")
	}
}
