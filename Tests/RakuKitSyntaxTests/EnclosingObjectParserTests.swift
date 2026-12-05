// Text that stands inside a method although it does not show one (text
// compiled while a method runs): what the parser allows there depends on the
// answer of `CompilationEnvironment.enclosingObject()`. Statement prefixes
// that take a whole statement are here as well.

import RakuKitSyntax
import Testing

/// Parses code in an environment that answers `enclosingObject()` with `object`.
private func enclosedTree(_ code: String, in object: EnclosingObject?) throws -> String {
	let environment = TestEnvironment(declared: syntaxVariables)
	environment.enclosing = object
	return try Parser.parse(code, environment: environment).treeDescription
}

/// Parses code that must be rejected, in the same environment.
private func enclosedFailure(
	of code: String, in object: EnclosingObject?, sourceLocation: SourceLocation = #_sourceLocation
) -> ParseFailure? {
	let environment = TestEnvironment(declared: syntaxVariables)
	environment.enclosing = object
	do {
		let program = try Parser.parse(code, environment: environment)
		Issue.record("expected a syntax failure, got \(program.treeDescription)", sourceLocation: sourceLocation)
		return nil
	} catch let failure as ParseFailure {
		return failure
	} catch {
		Issue.record("expected a ParseFailure, got \(error)", sourceLocation: sourceLocation)
		return nil
	}
}

private let classK = EnclosingObject(name: Name("K"))
private let roleR = EnclosingObject(name: Name("R"), isRole: true)

@Suite("Text inside a method: without an answer from the environment")
struct StandaloneTextParserTests {
	@Test("self and the attributes of an object are not available")
	func noObject() {
		#expect(enclosedFailure(of: "self", in: nil)?.typeName == "X::Syntax::Self::WithoutObject")
		#expect(enclosedFailure(of: "$!a", in: nil)?.typeName == "X::Syntax::NoSelf")
		#expect(enclosedFailure(of: "$.a", in: nil)?.typeName == "X::Syntax::NoSelf")
	}
}

@Suite("Text inside a method: the class around it")
struct EnclosedTextParserTests {
	@Test("self, an attribute and an accessor are there", arguments: [
		TreeCase("$!a + self.a", "(infix + (attr $!a) (method a (self)))"),
		TreeCase("$.a", "(method a (self))"),
		TreeCase("$?CLASS", "(current-class K)"),
	])
	func classText(_ testCase: TreeCase) throws {
		#expect(try enclosedTree(testCase.code, in: classK) == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}

	@Test("$?ROLE is not there in a class")
	func roleVariableInClass() {
		#expect(enclosedFailure(of: "$?ROLE", in: classK)?.typeName == "X::Undeclared")
	}

	@Test("a closure and a routine in the text may use self and the attributes", arguments: [
		"$f = { $!a }", "$f = { self }", "sub s() { self }", "sub s() { $!a }",
	])
	func nested(code: String) throws {
		_ = try enclosedTree(code, in: classK)
	}

	@Test("in a role, $?CLASS is the class the role is composed into and $?ROLE is the role", arguments: [
		TreeCase("$?CLASS", "(composing-class R)"),
		TreeCase("$?ROLE", "(current-role R)"),
	])
	func roleText(_ testCase: TreeCase) throws {
		#expect(try enclosedTree(testCase.code, in: roleR) == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}

	@Test("a known set of attributes lets only its members through")
	func knownAttributes() throws {
		let object = EnclosingObject(name: Name("K"), attributes: ["$a"])
		#expect(try enclosedTree("$!a", in: object) == "(attr $!a)")
		let unknown = enclosedFailure(of: "1 + $!nope", in: object)
		#expect(unknown?.typeName == "X::Attribute::Undeclared")
		#expect(unknown?.primary.position == 4)
		// The sigil is part of the name.
		let sigil = enclosedFailure(of: "@!a", in: object)
		#expect(sigil?.typeName == "X::Attribute::Undeclared")
		#expect(sigil?.primary.position == 0)
	}

	@Test("a class the text declares is the class its own methods see")
	func declaredClassWins() throws {
		_ = try enclosedTree("class B { has $.x; method m { $!x } }", in: classK)
		let shown = try enclosedTree("class B { has $.x; method m { $?CLASS } }", in: classK)
		#expect(shown.contains("(current-class B)"), "\(shown)")
		#expect(!shown.contains("(current-class K)"), "\(shown)")
	}

	@Test("a declaration of an attribute at the top of the text is still an error")
	func attributeDeclaration() {
		#expect(enclosedFailure(of: "has $.y", in: classK) != nil)
	}
}

@Suite("Statement prefixes with a statement")
struct PrefixWithStatementParserTests {
	@Test("try and gather take a whole statement", arguments: [
		"try for 1, 2 { }", "try if $x { }", "gather given 5 { take $_ }", "gather for 1, 2 { take $_ }",
	])
	func accepted(code: String) throws {
		_ = try tree(code, declared: syntaxVariables)
	}

	@Test("a prefix with nothing after it is missing a block or statement", arguments: ["gather )"])
	func missing(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.primary.kind == .missing(what: "block or statement"), "parsing \(code)")
	}

	@Test("try needs white space after it")
	func tryWithoutSpace() {
		let rejected = failure(of: "try;", declared: syntaxVariables)
		#expect(rejected?.primary.message == "Whitespace required after keyword 'try'")
	}
}
