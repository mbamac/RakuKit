// A subscript whose indices or keys are cut by semicolons, given as a node of
// its own: where it may stand, the adverbs after it and the closure made by a
// star in front of it.
//
// What the forms mean comes from running the language.

import RakuKitSyntax
import Testing

private let dimensionVariables = syntaxVariables + ["$y", "$i", "$j", "$c"]

private func dimensionTree(_ code: String) throws -> String {
	return try tree(code, declared: dimensionVariables)
}

@Suite("Parser: a subscript of several dimensions as a node")
struct DimensionNodeParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("@a[1;2]", "(index-dimensions (var @a) (int 1) (int 2))"),
		TreeCase("@a[$i;$j+1]", "(index-dimensions (var @a) (var $i) (infix + (var $j) (int 1)))"),
		TreeCase("@a[*;0]", "(index-dimensions (var @a) (term *) (int 0))"),
		TreeCase("@a[1,2;3]", "(index-dimensions (var @a) (list , (int 1) (int 2)) (int 3))"),
		TreeCase(
			"@a[0..1;*-1]",
			"(index-dimensions (var @a) (infix .. (int 0) (int 1)) (whatever-code 1 (infix - (whatever-param 0) (int 1))))"),
		TreeCase("@a[0;1;2]", "(index-dimensions (var @a) (int 0) (int 1) (int 2))"),
		TreeCase("%h{'a';'b'}", #"(key-dimensions (var %h) (str "a") (str "b"))"#),
		TreeCase("%h{<a b>;'c'}", #"(key-dimensions (var %h) (words "a" "b") (str "c"))"#),
		TreeCase("@a.[1;2]", "(index-dimensions (var @a) (int 1) (int 2))"),
		TreeCase("@a\\ [1;2]", "(index-dimensions (var @a) (int 1) (int 2))"),
		TreeCase("@a[1;2][3]", "(index (index-dimensions (var @a) (int 1) (int 2)) (int 3))"),
		TreeCase("@a[1;2].foo", "(method foo (index-dimensions (var @a) (int 1) (int 2)))"),
		// A semicolon at the end makes no second dimension.
		TreeCase("@a[1;]", "(index (var @a) (int 1))"),
		TreeCase("%h{'a';}", #"(key (var %h) (str "a"))"#),
	]

	@Test("semicolons in a subscript make one node", arguments: DimensionNodeParserTests.treeCases)
	func shapes(_ testCase: TreeCase) throws {
		#expect(try dimensionTree(testCase.code) == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}

	@Test("the node stands on the left of the operators that write", arguments: [
		("@a[1;2] = 5", "(assign list (index-dimensions (var @a) (int 1) (int 2)) (int 5))"),
		("@a[1;2] += 1", "(op= + (index-dimensions (var @a) (int 1) (int 2)) (int 1))"),
		("@a[1;2]++", "(postfix ++ (index-dimensions (var @a) (int 1) (int 2)))"),
		("@a[1;2] := $x", "(bind (index-dimensions (var @a) (int 1) (int 2)) (var $x))"),
	])
	func writes(code: String, expected: String) throws {
		#expect(try dimensionTree(code) == expected, "parsing \(code.debugDescription)")
	}

	@Test("the node stands in every place where a subscript may", arguments: [
		"$x[1;2] = 1, 2",
		"@a .= [1;2]",
		"[=] @a[0;0], 1",
		"\"@a[1;2]\"",
		"\"%h{'a';'b'}\"",
		"$c.a[2;1] = 1",
		"@a»[1;1]",
	])
	func places(code: String) throws {
		let shown = try dimensionTree(code)
		#expect(shown.contains("-dimensions "), "parsing \(code.debugDescription): \(shown)")	}
}

@Suite("Parser: adverbs after the node of a subscript of several dimensions")
struct DimensionNodeAdverbParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("@a[1;2]:exists", "(index-dimensions (var @a) (int 1) (int 2) (adverb exists (name True)))"),
		TreeCase("@a[1;2]:!exists", "(index-dimensions (var @a) (int 1) (int 2) (adverb exists (name False)))"),
		TreeCase("@a[1;2]:delete", "(index-dimensions (var @a) (int 1) (int 2) (adverb delete (name True)))"),
		TreeCase(
			"%h{'a';'b'}:exists:!v",
			#"(key-dimensions (var %h) (str "a") (str "b") (adverb exists (name True)) (adverb v (name False)))"#),
		TreeCase("@a[1;2] :delete", "(index-dimensions (var @a) (int 1) (int 2) (adverb delete (name True)))"),
		TreeCase(
			"say @a[0;1]:exists, 'x'",
			#"(call say (index-dimensions (var @a) (int 0) (int 1) (adverb exists (name True))) (str "x"))"#),
		TreeCase("!@a[1;2]:exists", "(call prefix:<!> (index-dimensions (var @a) (int 1) (int 2)) (named exists (name True)))"),
	]

	@Test("an adverb belongs to the node", arguments: DimensionNodeAdverbParserTests.treeCases)
	func shapes(_ testCase: TreeCase) throws {
		#expect(try dimensionTree(testCase.code) == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}
}

@Suite("Parser: a star in front of a subscript of several dimensions")
struct DimensionStarParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("*[1;0]", "(whatever-code 1 (index-dimensions (whatever-param 0) (int 1) (int 0)))"),
		TreeCase("*{'a';'b'}", #"(whatever-code 1 (key-dimensions (whatever-param 0) (str "a") (str "b")))"#),
		// The star inside the brackets is a whole dimension and takes no argument.
		TreeCase("*[*;0]", "(whatever-code 1 (index-dimensions (whatever-param 0) (term *) (int 0)))"),
	]

	@Test("the star in front makes a closure of one argument", arguments: DimensionStarParserTests.treeCases)
	func shapes(_ testCase: TreeCase) throws {
		#expect(try dimensionTree(testCase.code) == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}
}
