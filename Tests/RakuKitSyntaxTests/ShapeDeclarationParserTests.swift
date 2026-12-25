// The shape of a declared array (`my @a[2;3]`) and the initializer `.=` of a
// declaration: the forms that are a shape, the forms that are not, and those
// refused.
//
// Which form is which comes from running the language.

import RakuKitSyntax
import Testing

private let shapeVariables = ["$x", "$dim"]

private func shapeTree(_ code: String) throws -> String {
	return try tree(code, declared: shapeVariables)
}

private func shapeFailure(_ code: String, sourceLocation: SourceLocation = #_sourceLocation) -> ParseFailure? {
	return failure(of: code, declared: shapeVariables, sourceLocation: sourceLocation)
}

@Suite("Parser: the shape of a declared array")
struct ShapeDeclarationParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("my @a[5]", "(my @a (shape (int 5)))"),
		TreeCase("my @a[2;3]", "(my @a (shape (int 2) (int 3)))"),
		// A comma makes one dimension that is a list.
		TreeCase("my @a[3, 3]", "(my @a (shape (list , (int 3) (int 3))))"),
		TreeCase("my @a[*]", "(my @a (shape (term *)))"),
		TreeCase("my @a[$dim]", "(my @a (shape (var $dim)))"),
		TreeCase("my @a[2;]", "(my @a (shape (int 2)))"),
		TreeCase("my @a[]", "(my @a (shape))"),
		TreeCase("my Int @a[5]", "(my Int @a (shape (int 5)))"),
		TreeCase("my int @a[2;2]", "(my int @a (shape (int 2) (int 2)))"),
		TreeCase("state @a[2]", "(state @a (shape (int 2)))"),
		TreeCase("our @a[2]", "(our @a (shape (int 2)))"),
		TreeCase("my @*a[3]", "(my @*a (shape (int 3)))"),
		TreeCase("my @a\\ [7]", "(my @a (shape (int 7)))"),
		TreeCase("my int @[5]", "(my int @ (shape (int 5)))"),
	]

	@Test("square brackets directly after the name are the shape", arguments: ShapeDeclarationParserTests.treeCases)
	func shapes(_ testCase: TreeCase) throws {
		#expect(try shapeTree(testCase.code) == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}

	@Test("a shape stands with a type after of, an initializer and in a class", arguments: [
		("my @a[5] of Int = 1, 2", "(shape (int 5))"),
		("my @a[2;2] = (1,1),(1,1)", "(shape (int 2) (int 2))"),
		("my int @a[2;3] Z= 0..5", "(shape (int 2) (int 3))"),
		("class A { has @.a[3, 3] }", "(shape (list , (int 3) (int 3)))"),
		("class B { has int @!b[2;2] is rw }", "(shape (int 2) (int 2))"),
	])
	func withMore(code: String, shape: String) throws {
		let shown = try shapeTree(code)
		#expect(shown.contains(shape), "parsing \(code.debugDescription): \(shown)")
	}

	@Test("brackets after a dot or after the shape are a subscript", arguments: [
		"my @a.[2] = 42",
		"my @a\\ .[2] = \"x\"",
	])
	func subscriptOfADeclaration(code: String) throws {
		let shown = try shapeTree(code)
		#expect(shown.contains("(index "), "parsing \(code.debugDescription): \(shown)")
		#expect(!shown.contains("(shape"), "parsing \(code.debugDescription): \(shown)")
	}

	@Test("a shape and a subscript after it")
	func shapeThenSubscript() throws {
		let shown = try shapeTree("my @a[2].[0] = 42")
		#expect(shown.contains("(index "), "\(shown)")
		#expect(shown.contains("(shape (int 2))"), "\(shown)")
	}
}

@Suite("Parser: shapes that are refused")
struct ShapeDeclarationErrorParserTests {
	@Test("a shape that is not closed names the missing bracket")
	func unclosed() {
		let rejected = shapeFailure("my @a[2")
		#expect(rejected?.primary.kind == .failGoal(dba: "shape definition", goal: "']'", lineReal: 1))
	}

	@Test("other forms are not yet implemented", arguments: [
		"my @a[2][0]",
		"my %h[2]",
		"my $y[2]",
		"class A { has %.h[2] }",
	])
	func notYetImplemented(code: String) {
		#expect(shapeFailure(code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a value for an attribute with a shape is a compile error", arguments: [
		"class A { has @.a[2] = 5, 6 }",
		"class A { has int @!b[2;2] = (1, 2), (3, 4) }",	])
	func defaultOfAShapedAttribute(code: String) {
		#expect(shapeFailure(code)?.typeName == "X::Comp::NYI", "parsing \(code)")
	}
}

@Suite("Parser: the initializer .= of a declared array or hash")
struct ContainerMethodInitializerParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("my Int @a .= new(1, 2)", "(my Int @a (= (method new (var @a) (int 1) (int 2))))"),
		TreeCase("my Int @a .= new: 1, 2", "(my Int @a (= (method new (var @a) (int 1) (int 2))))"),
		TreeCase("my @a .= new", "(my @a (= (method new (var @a))))"),
		TreeCase("my Int %h .= new", "(my Int %h (= (method new (var %h))))"),
		TreeCase("my %y .= new", "(my %y (= (method new (var %y))))"),
	]

	@Test("the method is called on the new variable and its result assigned", arguments: ContainerMethodInitializerParserTests.treeCases)
	func shapes(_ testCase: TreeCase) throws {
		#expect(try shapeTree(testCase.code) == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}

	@Test("a shaped array takes the initializer and keeps its shape")
	func shaped() throws {
		let shown = try shapeTree("my @c[2;2] .= new(:shape(2, 2), <a b>, <c d>)")
		#expect(shown.contains("(shape (int 2) (int 2))"), "\(shown)")
		#expect(shown.contains("(method new (var @c)"), "\(shown)")
	}

	@Test("without a name, on an attribute and in a list it is not yet implemented", arguments: [
		"my @ .= new",
		"class A { has @.a .= new }",
		"my (@a) .= new",
	])
	func notYetImplemented(code: String) {
		#expect(shapeFailure(code)?.typeName == "X::NYI", "parsing \(code)")
	}
}
