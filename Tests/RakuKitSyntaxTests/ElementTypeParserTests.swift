// Tests of the parser for a type followed by `of` and the type of its
// elements, as in `my Array of Int @box`: it reads as the type with that
// type as its one argument, and has no node of its own, so every tree here
// is compared with the tree of the same declaration written with brackets.
// The forms are the ones the language accepts and refuses
// (`t/agents/test-writer/e22/syntax.txt`).

import RakuKitSyntax
import Testing

private let elementTypes = syntaxVariables + ["type:Array", "type:Hash", "type:Positional"]

private func treesAgree(_ written: String, _ bracketed: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let left = try tree(written, declared: elementTypes)
	let right = try tree(bracketed, declared: elementTypes)
	#expect(left == right, "parsing \(written.debugDescription)", sourceLocation: sourceLocation)
}

@Suite("Parser: a type with the type of its elements after of")
struct ElementTypeParserTests {
	@Test("a type, of and a type read as the type with that type as its argument", arguments: [
		("my Array of Int @a", "my Array[Int] @a"),
		("my Array of Int $x", "my Array[Int] $x"),
		("my Hash of Str %h", "my Hash[Str] %h"),
		("my Positional of Int $x", "my Positional[Int] $x"),
		("my Array of Int:D @a", "my Array[Int:D] @a"),
		("my Array of Int @a = 1, 2", "my Array[Int] @a = 1, 2"),
	])
	func sameAsBrackets(written: String, bracketed: String) throws {
		try treesAgree(written, bracketed)
	}

	@Test("the tree names the type with its argument in brackets", arguments: [
		("my Array of Int @a", "Array[Int]"),
		("my Array of Array of Int @a", "Array[Array[Int]]"),
	])
	func text(code: String, name: String) throws {
		let text = try tree(code, declared: elementTypes)
		#expect(text.contains(name), "parsing \(code.debugDescription): \(text)")
	}

	@Test("of binds to the right: each type is the argument of the one in front", arguments: [
		("my Array of Array of Int @a", "my Array[Array[Int]] @a"),
		("my Array of Array of Array of Int @a", "my Array[Array[Array[Int]]] @a"),
	])
	func nested(written: String, bracketed: String) throws {
		try treesAgree(written, bracketed)
	}

	@Test("the form is read where a parameter takes its type")
	func parameter() throws {
		try treesAgree("sub f(Array of Int $a) { }", "sub f(Array[Int] $a) { }")
	}

	@Test("a type that cannot be parameterized is parsed, and refused later by the generator")
	func notParametricIsLeftToTheGenerator() throws {
		try treesAgree("my Int of Str $x", "my Int[Str] $x")
	}

	@Test("no name after of is a malformed trait")
	func missingName() {
		let rejected = failure(of: "my Array of @a", declared: elementTypes)
		#expect(rejected?.primary.kind == .malformed(what: "trait"))
		#expect(rejected?.typeName == "X::Syntax::Malformed")
	}

	@Test("a name after of that is not a type is refused as an invalid type")
	func notAType() {
		#expect(failure(of: "my Array of Nope @a", declared: elementTypes) != nil)
	}

	@Test("a word that only starts with of is not the word of", arguments: [
		"my Int offset",
	])
	func prefixOfWord(code: String) {
		let rejected = failure(of: code, declared: elementTypes)
		#expect(rejected != nil, "parsing \(code.debugDescription)")
		#expect(rejected?.primary.kind != .malformed(what: "trait"), "parsing \(code.debugDescription)")
	}
}
