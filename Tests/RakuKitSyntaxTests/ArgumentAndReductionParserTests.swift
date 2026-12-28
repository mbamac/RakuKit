// Tests of forms that the parser reads in a way of their own: an argument
// list cut by semicolons, an operator routine in brackets, the hyper marks
// with a call, an unspace or a subscript of several dimensions after them, the
// reduction that needs the list after a space, and the reduction with the
// assignment, which becomes assignments one inside the other.
//
// Expected values come from running the language where they are about what a
// form means; the shape of the tree is the one the generator relies on.

import RakuKitSyntax
import Testing

// MARK: - Argument lists cut by semicolons

@Suite("Parser: an argument list cut by semicolons")
struct SemicolonArgumentParserTests {
	@Test("each part between semicolons is one argument that is a list in parentheses", arguments: [
		TreeCase("f(1,2;3)", "(call f (group (list , (int 1) (int 2))) (group (list , (int 3))))"),
		TreeCase("f(1,2;3;4,5)", "(call f (group (list , (int 1) (int 2))) (group (list , (int 3))) (group (list , (int 4) (int 5))))"),
		TreeCase("f(1;2)", "(call f (group (list , (int 1))) (group (list , (int 2))))"),
		TreeCase("f($a; $b)", "(call f (group (list , (var $a))) (group (list , (var $b))))"),
	])
	func parts(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a part that is empty is an empty list, also after the last semicolon", arguments: [
		TreeCase("f(1;)", "(call f (group (list , (int 1))) (group))"),
		TreeCase("f(;)", "(call f (group) (group))"),
		TreeCase("f(1;;2)", "(call f (group (list , (int 1))) (group) (group (list , (int 2))))"),
	])
	func empty(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the other forms of an argument keep their meaning inside a part", arguments: [
		("f(|@a; 5)", "(prefix | (var @a))", "5"), ("f(1..3; 4)", "(infix .. (int 1) (int 3))", "4"),
	])
	func inside(code: String, kept: String, last: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.hasPrefix("(call f (group (list , "), "parsing \(code): \(text)")
		#expect(text.contains(kept), "parsing \(code): \(text)")
		#expect(text.hasSuffix("(group (list , (int \(last)))))"), "parsing \(code): \(text)")
	}

	@Test("the same cut works in the arguments of a method and of a reduction", arguments: [
		"$x.m(1,2;3)", "[Z](1,2; 3,4)", "[X~]($a; $b)",
	])
	func everywhere(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.contains("(group (list , "), "parsing \(code): \(text)")
	}

	@Test("a hyper slip of a list in the arguments is flattened", arguments: ["join |<< <a x y z>", "join |« <a x y z>"])
	func hyperSlip(code: String) throws {
		let text = try tree(code)
		#expect(text.hasPrefix("(call join (flat (call METAOP_HYPER_PREFIX "), "parsing \(code): \(text)")
	}
}

// MARK: - An operator routine in brackets, the unspace after the marks

@Suite("Parser: a routine of an operator in brackets")
struct OperatorRoutineBracketParserTests {
	@Test("the routine of an operator named by its category and symbol is called like any routine in brackets", arguments: [
		TreeCase("1 [&infix:<+>] 2", "(call infix:<+> (int 1) (int 2))"),
		TreeCase("1 [&infix:«+»] 2", "(call infix:<+> (int 1) (int 2))"),
		TreeCase("1 [&infix:<<+>>] 2", "(call infix:<+> (int 1) (int 2))"),
	])
	func forms(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("it is the operator that the hyper marks wrap", arguments: ["@a >>[&infix:<+>]<< @a", "@a »[&infix:<+>]« @a"])
	func underHyper(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.contains("METAOP_HYPER"), "parsing \(code): \(text)")
		#expect(text.contains("infix:<+>"), "parsing \(code): \(text)")
	}

	@Test("an unspace after the marks of a hyper postfix is no break", arguments: ["@a»\\ .++", "@a>>\\ .++", "@a\\ .>>\\ .++"])
	func unspace(code: String) throws {
		let expected = try tree("@a»++", declared: syntaxVariables)
		#expect(try tree(code, declared: syntaxVariables) == expected, "parsing \(code)")
	}
}

// MARK: - Hyper marks with a call or a subscript

@Suite("Parser: the hyper marks with a call, a method name or dimensions")
struct HyperCallParserTests {
	@Test("a call of a routine after the marks is applied to each leaf", arguments: [
		"$x».&f", "$x».&f(1)", "$x».()",
	])
	func leaves(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.hasPrefix("(call METAOP_HYPER_POSTFIX (whatever-code 1 "), "parsing \(code): \(text)")
	}

	@Test("code written after the marks is handed to the library with the call", arguments: ["$x».&{ $_ }", "$x».&($f)"])
	func handedCode(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.hasPrefix("(call METAOP_HYPER_CALLED (var $x) "), "parsing \(code): \(text)")
		#expect(text.contains("(whatever-code 2 "), "parsing \(code): \(text)")
	}

	@Test("a routine the program declares is handed over as a value")
	func declaredRoutine() throws {
		let text = try tree("$x».&f", declared: syntaxVariables + ["&f"])
		#expect(text.hasPrefix("(call METAOP_HYPER_CALLED (var $x) (var &f) (whatever-code 1 "), "\(text)")
	}

	@Test("a call of elems is applied to each node, not to the leaves", arguments: ["@a».&elems", "@a>>.&elems"])
	func nodes(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.hasPrefix("(call METAOP_HYPER_APPLY "), "parsing \(code): \(text)")
	}

	@Test("a subscript of several dimensions after the marks is applied to each node", arguments: [
		"@a».[1;1]", "@a»[0,1; 1]", "@a>>.[1;1;1]",
	])
	func dimensions(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.hasPrefix("(call METAOP_HYPER_APPLY (var @a) (whatever-code 1 "), "parsing \(code): \(text)")
		#expect(text.contains("index-dimensions"), "parsing \(code): \(text)")
	}

	@Test("a subscript of one dimension after the marks is a plain subscript", arguments: ["@a».[1]", "@a»[1]", "@a».[1;]"])
	func oneDimension(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(!text.contains("index-dimensions"), "parsing \(code): \(text)")
	}
}

// MARK: - The list of a reduction

@Suite("Parser: the list after a reduction")
struct ReductionListParserTests {
	@Test("a list that touches the brackets is a second term, not the list of the reduction", arguments: ["[+]@x", "[+]$x", "[+]1"])
	func touching(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.typeName == "X::Syntax::Confused", "parsing \(code)")
	}

	@Test("a list after a space or in parentheses is the list of the reduction", arguments: ["[+] @a", "[+] 1, 2", "[+](1, 2)", "[+] (1, 2)"])
	func spaced(code: String) throws {
		_ = try tree(code, declared: syntaxVariables)
	}

	@Test("a reduction with no list, followed by a comma, is a reduction of nothing and a second item")
	func lonely() throws {
		let text = try tree("([>>+<<], 42)")
		#expect(text.hasPrefix("(group (list , "), "parsing: \(text)")
		#expect(text.hasSuffix("(int 42)))"), "parsing: \(text)")
	}
}

@Suite("Parser: the reduction with the assignment")
struct AssignmentReductionParserTests {
	@Test("variables and then the value become assignments one inside the other, in one pair of parentheses", arguments: [
		TreeCase("[=] $a, $b, 42", "(group (assign item (var $a) (assign item (var $b) (int 42))))"),
		TreeCase("[=] $a, $b, $x, 1", "(group (assign item (var $a) (assign item (var $b) (assign item (var $x) (int 1)))))"),
		TreeCase("[=] $a, $b", "(group (assign item (var $a) (var $b)))"),
		TreeCase("[=] $a, %h<k>, 1", #"(group (assign item (var $a) (assign list (key (var %h) (words "k")) (int 1))))"#),
		TreeCase("[=] $a, $b, $x + 1", "(group (assign item (var $a) (assign item (var $b) (infix + (var $x) (int 1)))))"),
	])
	func assignments(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the reduction in parentheses is one term of a larger expression")
	func asATerm() throws {
		let text = try tree("([=] $a, $b, 1) + 2", declared: syntaxVariables)
		#expect(text.hasPrefix("(infix + (group "), "parsing: \(text)")
		#expect(text.hasSuffix("(int 2))"), "parsing: \(text)")
		#expect(text.contains("(assign item (var $a) (assign item (var $b) (int 1)))"), "parsing: \(text)")
	}

	@Test("a list that is not written out, or that has no variable to assign to, is not done yet", arguments: [
		"[=] @a", "[=] $a", "[=] 1, 2", "[=] 1, $a", "[\\=] $a, 1", "[:=] $a, 1", "[=] @a, 1",
	])
	func refused(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("the text of the refusal says that the list is not written out", arguments: ["[=] @a", "[=] 1, 2"])
	func refusalText(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		guard case .notYetImplemented(let feature)? = rejected?.primary.kind else {
			Issue.record("not an X::NYI: parsing \(code)")
			return
		}
		#expect(feature == "Reduction with the operator = over a list not written out", "parsing \(code)")
	}
}
