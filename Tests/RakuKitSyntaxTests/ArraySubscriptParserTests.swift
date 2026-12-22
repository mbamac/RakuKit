// Subscripts of several dimensions on hashes, the adverbs after a subscript of
// several dimensions, binding to such a subscript, `.=` followed by a
// subscript, and semicolons in square brackets and in parentheses.
//
// The shape of the tree is the one the generator relies on; what the forms
// mean comes from running the language.

import RakuKitSyntax
import Testing

private let subscriptVariables = syntaxVariables + ["$y"]

// MARK: - A hash subscript of several dimensions

@Suite("Parser: a hash subscript of several dimensions")
struct HashDimensionParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("%h{1;2}", "(call ELEMENT-AT-KEYS (var %h) (int 1) (int 2))"),
		TreeCase("%h{'a';'b';'c'}", #"(call ELEMENT-AT-KEYS (var %h) (str "a") (str "b") (str "c"))"#),
		TreeCase(
			"%h{<a b>; 'x', 'y'}",
			#"(call ELEMENT-AT-KEYS (var %h) (words "a" "b") (group (list , (str "x") (str "y"))))"#),
		TreeCase("$x{1;2}", "(call ELEMENT-AT-KEYS (var $x) (int 1) (int 2))"),
		TreeCase("@a[0]{1;2}", "(call ELEMENT-AT-KEYS (index (var @a) (int 0)) (int 1) (int 2))"),
		TreeCase("%h{1;}", "(key (var %h) (int 1))"),
	]

	@Test("keys cut by semicolons make a call that takes one argument for each dimension", arguments: HashDimensionParserTests.treeCases)
	func shapes(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: subscriptVariables)
	}

	@Test("an assignment to several dimensions of a hash is an assignment to the call")
	func assignment() throws {
		let shown = try tree("%h{1;2} = 5, 6", declared: subscriptVariables)
		#expect(shown.hasPrefix("(assign list (call ELEMENT-AT-KEYS (var %h) (int 1) (int 2)) "), "\(shown)")
	}

	@Test("after the hyper marks the dimensions of a hash stay a call")
	func afterHyper() throws {
		let shown = try tree("@a».{1;2}", declared: subscriptVariables)
		#expect(shown.hasPrefix("(call METAOP_HYPER_APPLY (var @a) "), "\(shown)")
		#expect(shown.contains("ELEMENT-AT-KEYS"), "\(shown)")
	}

	@Test("a subscript that is not closed names the missing brace")
	func unclosed() {
		let rejected = failure(of: "%h{1;2", declared: subscriptVariables)
		guard case .failGoal(_, let goal, _)? = rejected?.primary.kind else {
			Issue.record("not a missing closer: \(String(describing: rejected?.typeName))")
			return
		}
		#expect(goal == "'}'")
	}
}

// MARK: - Adverbs after several dimensions

@Suite("Parser: adverbs after a subscript of several dimensions")
struct DimensionAdverbParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("@a[0;1]:exists", "(call ELEMENT-AT-DIMENSIONS (var @a) (int 0) (int 1) (named exists (name True)))"),
		TreeCase("@a[*;1]:exists", "(call ELEMENT-AT-DIMENSIONS (var @a) (term *) (int 1) (named exists (name True)))"),
		TreeCase("@a[0;1] :delete", "(call ELEMENT-AT-DIMENSIONS (var @a) (int 0) (int 1) (named delete (name True)))"),
		TreeCase(
			"%h{1;2}:exists:!v",
			"(call ELEMENT-AT-KEYS (var %h) (int 1) (int 2) (named exists (name True)) (named v (name False)))"),
		TreeCase("%h{1;2}:delete($x)", "(call ELEMENT-AT-KEYS (var %h) (int 1) (int 2) (named delete (group (var $x))))"),
	]

	@Test("each adverb is an argument passed by name to the call", arguments: DimensionAdverbParserTests.treeCases)
	func shapes(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: subscriptVariables)
	}

	@Test("an adverb after one dimension stays an adverb of the subscript")
	func oneDimension() throws {
		let shown = try tree("@a[1]:exists", declared: subscriptVariables)
		#expect(shown == "(index (var @a) (int 1) (adverb exists (name True)))", "\(shown)")
	}
}

// MARK: - Binding to several dimensions

@Suite("Parser: binding to a subscript of several dimensions")
struct DimensionBindingParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("@a[0;*] := 1", "(bind (index (var @a) (term *)) (int 1))"),
		TreeCase("@a[0,1;0] := 1", "(bind (index (var @a) (term *)) (int 1))"),
		TreeCase("%h{1;2} := 1", "(bind (key (var %h) (term *)) (int 1))"),
		TreeCase("@a[1;1] := 1", "(bind (index (index (var @a) (int 1)) (int 1)) (int 1))"),
	]

	@Test("a slice of several dimensions is bound like a slice, single indices like nested elements", arguments: DimensionBindingParserTests.treeCases)
	func shapes(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: subscriptVariables)
	}
}

// MARK: - The right side of binding

@Suite("Parser: the right side of binding takes a list")
struct BindingListParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("$y := 3, 4", "(bind (var $y) (list , (int 3) (int 4)))"),
		TreeCase("@a[1] := 7, 8", "(bind (index (var @a) (int 1)) (list , (int 7) (int 8)))"),
		TreeCase("%h<a> := 1, 2", #"(bind (key (var %h) (words "a")) (list , (int 1) (int 2)))"#),
		TreeCase("$y := $x = 3, 4", "(bind (var $y) (list , (assign item (var $x) (int 3)) (int 4)))"),
		TreeCase("$a := $b := 3", "(bind (var $a) (bind (var $b) (int 3)))"),
		TreeCase("f($a := 1, 2)", "(call f (bind (var $a) (list , (int 1) (int 2))))"),
		TreeCase("(0, $a := 1, 2)", "(group (list , (int 0) (bind (var $a) (list , (int 1) (int 2)))))"),
		TreeCase("$a := 1, 2 if 1", "(mod (bind (var $a) (list , (int 1) (int 2))) (if (int 1)))"),
	]

	@Test("the commas behind := belong to the value", arguments: BindingListParserTests.treeCases)
	func shapes(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: subscriptVariables)
	}

	@Test("a looser operator ends the value")
	func looser() throws {
		let shown = try tree("$a := 1, 2 or die", declared: subscriptVariables)
		#expect(shown.hasPrefix("(infix or (bind (var $a) (list , (int 1) (int 2))) "), "\(shown)")
	}

	@Test("in the initializer of a declaration the value ends at the comma")
	func initializer() throws {
		let shown = try tree("my $z = $a := 2, 3", declared: subscriptVariables)
		#expect(shown.contains("(= (bind (var $a) (int 2)))"), "\(shown)")
	}

	@Test("a sequence behind := is bound whole")
	func sequence() throws {
		let shown = try tree(#"@a[1..*] := "a"...*"#, declared: subscriptVariables)
		#expect(shown.hasPrefix("(bind (index (var @a) "), "\(shown)")
	}
}

// MARK: - `.=` with a subscript

@Suite("Parser: the .= operator before a subscript")
struct SubscriptDotAssignmentParserTests {
	static let equivalentCases: [EquivalentCode] = [
		EquivalentCode("@a .= [1,2]", "@a = @a[1,2]"),
		EquivalentCode("@a.=[1,2]", "@a = @a[1,2]"),
		EquivalentCode("$x .= [1]", "$x = $x[1]"),
		EquivalentCode("$x .= <a>", "$x = $x<a>"),
		EquivalentCode("$x .= «a»", "$x = $x«a»"),
		EquivalentCode("%h .= {'a'}", "%h = %h{'a'}"),
		EquivalentCode("%h.={'a'}", "%h = %h{'a'}"),
	]

	@Test("it is the assignment of the subscript of the left side", arguments: SubscriptDotAssignmentParserTests.equivalentCases)
	func assignment(_ testCase: EquivalentCode) throws {
		let shown = try tree(testCase.code, declared: subscriptVariables)
		let expected = try tree(testCase.written, declared: subscriptVariables)
		#expect(shown == expected, "parsing \(testCase.code)")
		#expect(shown.hasPrefix("(assign "), "parsing \(testCase.code): \(shown)")
	}

	@Test("before anything else that is no method name it is still not done")
	func notDone() {
		let rejected = failure(of: "$x .= 1", declared: subscriptVariables)
		#expect(rejected?.typeName == "X::NYI")
	}
}

// MARK: - Semicolons in brackets and parentheses

@Suite("Parser: semicolons in square brackets and parentheses")
struct SemicolonBracketParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("[1; 2]", "(array (list , (group (int 1)) (group (int 2))))"),
		TreeCase("(1; 2)", "(group (list , (group (int 1)) (group (int 2))))"),
		TreeCase(
			"[1, 2; 3, 4]",
			"(array (list , (group (list , (int 1) (int 2))) (group (list , (int 3) (int 4)))))"),
		TreeCase("{ 1; 2 }", "(block (int 1) (int 2))"),
	]

	@Test("every statement is an element of its own", arguments: SemicolonBracketParserTests.treeCases)
	func shapes(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: subscriptVariables)
	}

	@Test("a semicolon with nothing after it changes nothing", arguments: [
		EquivalentCode("[1;]", "[1]"), EquivalentCode("(1;)", "(1)"),
	])
	func trailing(_ testCase: EquivalentCode) throws {
		let shown = try tree(testCase.code, declared: subscriptVariables)
		let expected = try tree(testCase.written, declared: subscriptVariables)
		#expect(shown == expected, "parsing \(testCase.code)")
	}

	@Test("statements that declare or are modified are elements too", arguments: [
		"(my $z = 3; $z * 2)", "(1 if 0; 2)",
	])
	func statements(code: String) throws {
		let shown = try tree(code, declared: subscriptVariables)
		#expect(shown.hasPrefix("(group (list , (group "), "parsing \(code): \(shown)")
	}

	static let runningCases: [TreeCase] = [
		TreeCase("$(1; 2)", "(context $ (group (int 1) (int 2)))"),
		TreeCase("@(1; 2)", "(context @ (group (int 1) (int 2)))"),
		TreeCase("%(a => 1; b => 2)", "(context % (group (pair a (int 1)) (pair b (int 2))))"),
		TreeCase(#""$(1; 2)""#, "(interp (context $ (group (int 1) (int 2))))"),
	]

	@Test("after a sigil the statements still run one after the other", arguments: SemicolonBracketParserTests.runningCases)
	func contextualizers(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: subscriptVariables)
	}

	@Test("the code after .& still runs the statements one after the other")
	func codeCall() throws {
		let shown = try tree("5.&({ $_ + 1 }; { $_ + 2 })", declared: subscriptVariables)
		#expect(!shown.contains("(list , "), "\(shown)")
	}

	@Test("parentheses that are no contextualizer hold a list", arguments: ["do (1; 2)", ":a(1; 2)"])
	func listElsewhere(code: String) throws {
		let shown = try tree(code, declared: subscriptVariables)
		#expect(shown.contains("(list , (group (int 1)) (group (int 2)))"), "parsing \(code): \(shown)")
	}

	@Test("the composer routines are named like any routine", arguments: [
		"circumfix:<[ ]>(1)", "&circumfix:<[ ]>", "circumfix:<{ }>(1)", "&circumfix:<{ }>",
	])
	func composers(code: String) throws {
		let shown = try tree(code, declared: subscriptVariables)
		#expect(shown.contains("circumfix:<"), "parsing \(code): \(shown)")
	}
}

/// Two ways of writing the same thing.
struct EquivalentCode: Sendable, CustomTestStringConvertible {
	let code: String
	let written: String

	init(_ code: String, _ written: String) {
		self.code = code
		self.written = written
	}

	var testDescription: String {
		code.debugDescription
	}
}
