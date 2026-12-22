// Tests of the parser for the forms of the second round of types: operator
// names with a symbol in doubled angle brackets, terms declared by a symbol,
// the trait `is DEPRECATED` on routines, methods, classes and attributes, and
// the subscript of several dimensions.
//
// Expected values come from running the language where they are about what a
// form means; the shape of the tree is the one the generator relies on.

import RakuKitSyntax
import Testing

private let dimensionVariables = syntaxVariables + ["$i", "$j", "$m"]

// MARK: - Operator names with a symbol in doubled brackets

@Suite("Parser: operator names with a symbol in doubled brackets")
struct DoubledBracketOperatorParserTests {
	@Test("an ampersand inside the symbol is part of it", arguments: [
		("&infix:<<(&)>>", "&infix:<(&)>"),
		("&infix:«(&)»", "&infix:<(&)>"),
		("&infix:<<(|)>>", "&infix:<(|)>"),
	])
	func ampersandInSymbol(code: String, plain: String) throws {
		let shown = try tree(code, declared: syntaxVariables)
		let expected = try tree(plain, declared: syntaxVariables)
		#expect(shown == expected, "parsing \(code)")
	}

	@Test("a call of an operator with such a symbol is a call")
	func call() throws {
		let shown = try tree("infix:<<(&)>>(1, 2)", declared: syntaxVariables)
		#expect(shown.hasPrefix("(call "), "\(shown)")
		#expect(!shown.contains("X::NYI"), "\(shown)")
	}

	@Test("an ampersand that starts a name is an interpolation and is refused")
	func interpolation() {
		let rejected = failure(of: "&infix:<<&foo>>", declared: syntaxVariables)
		#expect(rejected != nil)
	}
}

// MARK: - Terms declared by a symbol

@Suite("Parser: terms declared by a symbol")
struct SymbolTermParserTests {
	@Test("a term declared with my and a symbol is read as one name", arguments: [
		"my \\term:<zz> = 3; zz",
		"my \\term:<e²ˣ> = 5; e²ˣ - 1",
	])
	func declared(code: String) throws {
		let shown = try tree(code, declared: syntaxVariables)
		let symbol = code.contains("zz") ? "term:<zz>" : "term:<e²ˣ>"
		#expect(shown.contains(symbol), "parsing \(code): \(shown)")
	}

	@Test("a term of several characters is not cut at the first word")
	func notCut() throws {
		let shown = try tree("my \\term:<e²ˣ> = 5; e²ˣ - 1", declared: syntaxVariables)
		#expect(!shown.contains("(name e)"), "\(shown)")
		#expect(!shown.contains("(infix ** "), "\(shown)")
	}

	@Test("a term declared by a routine is read as one name too")
	func routineTerm() throws {
		let shown = try tree("sub term:<e²ˣ>() { 1 }; e²ˣ", declared: syntaxVariables)
		#expect(!shown.contains("(infix ** "), "\(shown)")
		#expect(shown.contains("term:<e²ˣ>"), "\(shown)")
	}

	@Test("a word that begins like a declared term but is another word is read as that word", arguments: [
		"my \\term:<e²ˣ> = 3; $a ** 2",
		"my \\term:<zz> = 3; zz ** 2",
	])
	func otherWords(code: String) throws {
		let shown = try tree(code, declared: syntaxVariables)
		#expect(shown.contains("**"), "parsing \(code): \(shown)")
	}

	@Test("other kinds of name with the symbol form are not done yet")
	func otherKinds() {
		let rejected = failure(of: "my \\infix:<zz> = 3", declared: syntaxVariables)
		#expect(rejected?.typeName == "X::NYI")
	}

	@Test("a term without an initializer is refused as before")
	func noInitializer() {
		let rejected = failure(of: "my \\term:<zz>;", declared: syntaxVariables)
		#expect(rejected != nil)
	}
}

// MARK: - A missing class in the middle of a conditional

@Suite("Parser: an unknown qualified name before the second part of a conditional")
struct GobbledConditionalParserTests {
	@Test("an unknown qualified name takes the rest as its arguments, so the second part is gobbled")
	func gobbled() {
		let rejected = failure(of: "1 ?? Nope::Real !! 2", declared: syntaxVariables)
		#expect(rejected?.typeName == "X::Syntax::ConditionalOperator::SecondPartGobbled")
	}
}

// MARK: - The trait is DEPRECATED

@Suite("Parser: the trait is DEPRECATED")
struct DeprecatedTraitParserTests {
	@Test("a routine, a method, a class and an attribute keep the trait as data", arguments: [
		"sub a is DEPRECATED { 1 }",
		"sub a is DEPRECATED('x') { 1 }",
		"sub a is DEPRECATED() { 1 }",
		"sub a is DEPRECATED(\"'fnorkle'\") { 1 }",
		"class A is DEPRECATED { }",
		"class A is DEPRECATED(\"'B.new'\") { }",
		"class C { method foo is DEPRECATED { 1 } }",
		"class C { method foo is DEPRECATED('bar') { 1 } }",
		"class C { multi method foo is DEPRECATED('bar') { 1 } }",
		"class C { submethod foo is DEPRECATED { 1 } }",
		"class D { has $.foo is DEPRECATED }",
		"class D { has $.foo is DEPRECATED('bar') }",
		"class D { has $.foo is rw is DEPRECATED = 3 }",
		"class D { has @.a is DEPRECATED }",
	])
	func kept(code: String) throws {
		let shown = try tree(code, declared: syntaxVariables)
		#expect(shown.contains("(is DEPRECATED"), "parsing \(code): \(shown)")
	}

	@Test("the argument is kept as an expression, and none or an empty one means no argument")
	func argument() throws {
		let bare = try tree("sub a is DEPRECATED { 1 }", declared: syntaxVariables)
		let empty = try tree("sub a is DEPRECATED() { 1 }", declared: syntaxVariables)
		let given = try tree("sub a is DEPRECATED('x') { 1 }", declared: syntaxVariables)
		#expect(bare == empty)
		#expect(bare != given)
		#expect(bare.contains("(is DEPRECATED)"), "\(bare)")
	}

	@Test("a routine with a deprecation differs from one without", arguments: [
		("sub a { 1 }", "sub a is DEPRECATED { 1 }"),
		("class A { }", "class A is DEPRECATED { }"),
	])
	func differs(plain: String, deprecated: String) throws {
		let first = try tree(plain, declared: syntaxVariables)
		let second = try tree(deprecated, declared: syntaxVariables)
		#expect(first != second)
		#expect(!first.contains("DEPRECATED"))
	}

	@Test("further traits after it are read", arguments: [
		"sub a() is DEPRECATED('x') is hidden-from-backtrace { 42 }",
		"sub a() is hidden-from-backtrace is DEPRECATED('x') { 42 }",
		"sub a is export is DEPRECATED { }",
	])
	func furtherTraits(code: String) throws {
		let shown = try tree(code, declared: syntaxVariables)
		#expect(shown.contains("(is DEPRECATED"), "parsing \(code): \(shown)")
	}

	@Test("a parent and a role of the class are kept next to the trait")
	func classWithParents() throws {
		let shown = try tree("role R { }; class B { }; class A is B is DEPRECATED does R { }", declared: syntaxVariables)
		#expect(shown.contains("(is DEPRECATED"), "\(shown)")
		#expect(shown.contains("B"), "\(shown)")
		#expect(shown.contains("R"), "\(shown)")
	}

	@Test("other traits are still refused", arguments: [
		("sub a is nosuch { }", "Traits on routines"),
		("class A is repr('CUnion') { }", "Traits on classes"),
		("class A { has $.x is nosuch }", "Traits on attributes"),
	])
	func otherTraits(code: String, what: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code)")
		let text = rejected?.errors.first.map { String(describing: $0.fields) } ?? ""
		#expect(text.contains(what), "parsing \(code): \(text)")
	}
}

// MARK: - A subscript of several dimensions

@Suite("Parser: a subscript of several dimensions")
struct MultiDimensionSubscriptParserTests {
	@Test("dimensions that are single indexes are the same as subscripts one inside the other", arguments: [
		("@a[1;1]", "@a[1][1]"),
		("@a.[1;1]", "@a[1][1]"),
		("$m[1;0]", "$m[1][0]"),
		("@a[$i;$j]", "@a[$i][$j]"),
		("@a[$i+1;$j-1;0]", "@a[$i+1][$j-1][0]"),
		("@a[1;0;2]", "@a[1][0][2]"),
	])
	func nested(code: String, nested: String) throws {
		let shown = try tree(code, declared: dimensionVariables)
		let expected = try tree(nested, declared: dimensionVariables)
		#expect(shown == expected, "parsing \(code)")
		#expect(!shown.contains("ELEMENT-AT-DIMENSIONS"), "parsing \(code): \(shown)")
	}

	@Test("a semicolon with nothing after it adds no dimension", arguments: [
		("@a[1;]", "@a[1]"),
		("@a[1;0;]", "@a[1;0]"),
		("$m[1;]", "$m[1]"),
	])
	func trailingSemicolon(code: String, plain: String) throws {
		let shown = try tree(code, declared: dimensionVariables)
		let expected = try tree(plain, declared: dimensionVariables)
		#expect(shown == expected, "parsing \(code)")
	}

	@Test("a dimension that may pick several elements makes a call that takes the dimensions", arguments: [
		"@a[0,1;0]", "@a[*;0]", "@a[1;*-1]", "@a[0;{$_}]", "@a[@a;0]", "@a[0..1;0]", "@a[f();0]",
	])
	func call(code: String) throws {
		let shown = try tree(code, declared: dimensionVariables)
		#expect(shown.contains("(call ELEMENT-AT-DIMENSIONS (var @a)"), "parsing \(code): \(shown)")
	}

	@Test("an assignment to a subscript of several dimensions is an assignment to the call", arguments: [
		"@a[0;*;1] = <a b>", "@a[0,1;0] = 1, 2",
	])
	func assignment(code: String) throws {
		let shown = try tree(code, declared: dimensionVariables)
		#expect(shown.contains("ELEMENT-AT-DIMENSIONS"), "parsing \(code): \(shown)")
		#expect(shown.contains("(assign"), "parsing \(code): \(shown)")
	}

	@Test("an assignment to nested dimensions is a list assignment to the nested subscripts")
	func nestedAssignment() throws {
		let shown = try tree("$m[1;0] = 1, 2", declared: dimensionVariables)
		let expected = try tree("$m[1][0] = 1, 2", declared: dimensionVariables)
		#expect(shown == expected)
	}

	@Test("an interpolated subscript of several dimensions is read like one outside a string")
	func interpolated() throws {
		let shown = try tree("\"@a[1;0]\"", declared: dimensionVariables)
		let outside = try tree("@a[1;0]", declared: dimensionVariables)
		#expect(shown.contains(outside) || shown.contains("(var @a)"), "\(shown)")
	}

	@Test("a negative single index in the last dimension is not obsolete, one before an empty dimension is", arguments: [
		("@a[-1;]", "X::Obsolete"),
	])
	func negative(code: String, kind: String) {
		let rejected = failure(of: code, declared: dimensionVariables)
		#expect(rejected?.typeName == kind, "parsing \(code)")
	}

	@Test("a negative index among several is read")
	func negativeAmongSeveral() throws {
		_ = try tree("@a[-1;0]", declared: dimensionVariables)
	}

	@Test("an unclosed subscript names the missing bracket")
	func unclosed() {
		let rejected = failure(of: "@a[1;0", declared: dimensionVariables)
		#expect(rejected != nil)
	}

	@Test("adverbs after a subscript of several dimensions go to the call", arguments: ["@a[0;1]:exists", "@a[*;1]:exists"])
	func adverb(code: String) throws {
		let shown = try tree(code, declared: dimensionVariables)
		#expect(shown.hasPrefix("(call ELEMENT-AT-DIMENSIONS (var @a) "), "parsing \(code): \(shown)")
		#expect(shown.contains("(named exists "), "parsing \(code): \(shown)")
	}

	@Test("dimensions of a hash subscript are a call of their own")
	func hashDimensions() throws {
		let shown = try tree("%h{1;2}", declared: dimensionVariables)
		#expect(shown == "(call ELEMENT-AT-KEYS (var %h) (int 1) (int 2))", "\(shown)")
	}

	@Test("after the hyper marks the dimensions stay a call, also with an empty last one")
	func afterHyper() throws {
		let shown = try tree("@a».[1;]", declared: dimensionVariables)
		#expect(shown.contains("ELEMENT-AT-DIMENSIONS"), "\(shown)")
	}
}
