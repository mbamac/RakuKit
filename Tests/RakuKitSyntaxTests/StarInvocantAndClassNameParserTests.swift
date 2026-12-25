// Parser tests of the forms that came with the last rounds of the type
// stage: a star as the invocant of `.&`, `**` under an operator, a block of
// only star code called in place, colon pairs of variables one after
// another, a class named by two colons, and a second type on a variable.
//
// Expected values come from running the language: a form that the language
// takes is parsed, one that it refuses is a failure of the class it names.

import RakuKitSyntax
import Testing

@Suite("Parser: a star in front of .&")
struct StarInvocantParserTests {
	@Test("a star before .& is taken as the invocant, and the call is code", arguments: [
		"*.&f", "*.&f(3)", "*.&f + 1", "* + *.&f", "*.&f.chars", "*.&f: 4",
	])
	func isCode(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.hasPrefix("(whatever-code "), "parsing \(code): \(text)")
	}

	@Test("the number of parameters counts every star taken as an invocant", arguments: [
		TreeCase("*.&f", "(whatever-code 1 (call f (whatever-param 0)))"),
		TreeCase("*.&f(3)", "(whatever-code 1 (call f (whatever-param 0) (int 3)))"),
	])
	func shape(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a star in the arguments in parentheses stays a value", arguments: ["5.&g(*)", "$x.&g(*)"])
	func argumentStar(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(!text.contains("whatever-code"), "parsing \(code): \(text)")
	}

	@Test("a star before a subscript of several dimensions is one parameter")
	func dimensions() throws {
		try expectParsed(TreeCase("*[0;1]", "(whatever-code 1 (index-dimensions (whatever-param 0) (int 0) (int 1)))"))
	}

	@Test("two stars in one expression make code of two parameters")
	func twoStars() throws {
		let text = try tree("* + *.&f", declared: syntaxVariables)
		#expect(text.hasPrefix("(whatever-code 2 "), "parsing: \(text)")
	}
}

@Suite("Parser: a ** under an operator")
struct HyperWhateverOperatorParserTests {
	@Test("an operator or a method on ** is a call of the routine that makes the code", arguments: ["** + 1", "**.abs", "1 + **"])
	func isCall(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.contains("HYPERWHATEVER-CODE"), "parsing \(code): \(text)")
	}

	@Test("a ** with a star or with another ** under one operator is refused", arguments: ["** + *", "** + **", "* + **"])
	func multiple(code: String) {
		#expect(failure(of: code, declared: syntaxVariables)?.typeName == "X::HyperWhatever::Multiple", "parsing \(code)")
	}

	@Test("a ** as a value stays a value", arguments: ["**", "(1, **)", "f(**)"])
	func value(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(!text.contains("HYPERWHATEVER-CODE"), "parsing \(code): \(text)")
	}
}

@Suite("Parser: a block of star code called in place")
struct DoubleClosureParserTests {
	@Test("a block of only star code, called in place, is a malformed closure", arguments: ["{*.abs}()", "{*.abs}.()"])
	func refused(code: String) {
		#expect(failure(of: code, declared: syntaxVariables)?.typeName == "X::Syntax::Malformed", "parsing \(code)")
	}

	@Test("a block that is more than the star code, or is not called in place, is fine", arguments: [
		"{; *.abs }()", "{ (*.abs) }()", "{ 2, *.abs }()", "{ 1 .. * }()", "my &g = {*.abs}; g()",
	])
	func accepted(code: String) throws {
		_ = try tree(code, declared: syntaxVariables)
	}
}

@Suite("Parser: colon pairs of variables and an empty statement in braces")
struct ColonPairParserTests {
	@Test("colon pairs of variables one after another make a list", arguments: ["{:$x :$x}", "(:$a :$b)", "my @l = :$a :$b", "f(:$a :$b)"])
	func pairs(code: String) throws {
		_ = try tree(code, declared: syntaxVariables)
	}

	@Test("braces that begin with an empty statement are a block")
	func emptyStatementFirst() throws {
		let text = try tree("my $b = {; :a }", declared: syntaxVariables)
		#expect(!text.contains("hash"), "parsing: \(text)")
	}
}

@Suite("Parser: a class with two colons for its name")
struct ClassTwoColonsParserTests {
	@Test("two colons with no name make a class without a name", arguments: [
		"class :: { }", "class :: is Int { }", "class :: { method m { 3 } }",
	])
	func anonymous(code: String) throws {
		let statements = try parsedStatements(code, declared: syntaxVariables)
		#expect(!statements.isEmpty, "parsing \(code)")
	}

	@Test("a name after two colons is the name of the class", arguments: ["class ::Foo { }"])
	func named(code: String) throws {
		let shown = try tree(code, declared: syntaxVariables)
		#expect(shown == "(class Foo (block))", "parsing \(code)")
		#expect(shown == (try tree("class Foo { }", declared: syntaxVariables)), "parsing \(code)")
	}
}

@Suite("Parser: more than one type on a variable or a parameter")
struct SecondTypeParserTests {
	@Test("a second type after is on an array or a hash is a conflict of types", arguments: [
		"my @a is Int is Str", "my %h is Map is Map", "my (@a is Int is Str)",
	])
	func conflict(code: String) {
		#expect(failure(of: code, declared: syntaxVariables)?.typeName == "X::Syntax::Variable::ConflictingTypes", "parsing \(code)")
	}

	@Test("the fields of the conflict are the two types", arguments: ["my @a is Int is Str"])
	func fields(code: String) {
		let fields = failure(of: code, declared: syntaxVariables)?.errors.first?.fields ?? []
		#expect(fields.contains { $0.name == "outer" && $0.value == .type("Int") }, "parsing \(code)")
		#expect(fields.contains { $0.name == "inner" && $0.value == .type("Str") }, "parsing \(code)")
	}

	@Test("a type before a type on a variable is not yet implemented", arguments: ["my Int Str $x", "our Int Str sub foo { }"])
	func prefixTypes(code: String) {
		let names = failure(of: code, declared: syntaxVariables)?.errors.map(\.typeName) ?? []
		#expect(names.contains("X::Comp::NYI"), "parsing \(code)")
	}

	@Test("a type before a type on a parameter is refused", arguments: ["sub foo(Int Str $x) { }"])
	func parameterTypes(code: String) {
		let names = failure(of: code, declared: syntaxVariables)?.errors.map(\.typeName) ?? []
		#expect(names.contains("X::Parameter::MultipleTypeConstraints"), "parsing \(code)")
	}
}

@Suite("Parser: the scope of the default of an attribute")
struct AttributeTraitDefaultParserTests {
	@Test("is default on an attribute holds an expression", arguments: [
		"class A { has $.z is default(42) }", "class A { has $.z is default(42) where * > 0 }",
	])
	func parses(code: String) throws {
		let statements = try parsedStatements(code, declared: syntaxVariables)
		#expect(statements.count == 1, "parsing \(code)")
	}

	@Test("self in the expression of is default is refused", arguments: ["class A { has $.z is default(self.m) }"])
	func selfRefused(code: String) {
		#expect(failure(of: code, declared: syntaxVariables) != nil, "parsing \(code)")
	}
}
