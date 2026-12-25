// Tests of the parser for the forms the list functions and their users need:
// the traits `is rw`, `is pure` and `is assoc` of routines, an invocant
// without a sigil, a role without a name, a block after a colon that follows
// a method name at once, and the substitution constructs, which are read and
// fail only when they run.
//
// Expected values come from running the language; where the parser leaves a
// decision to a later stage, the test says what the tree holds instead.

import RakuKitSyntax
import Testing

private struct UnexpectedNode: Error {}

private func firstKind(_ code: String, environment: TestEnvironment = TestEnvironment(declared: syntaxVariables)) throws -> [ExprKind] {
	var result: [ExprKind] = []
	for statement in try Parser.parse(code, environment: environment).statements {
		guard case .expression(let expression) = statement.kind else {
			Issue.record("not an expression statement: \(statement.treeDescription)")
			throw UnexpectedNode()
		}
		result.append(expression.kind)
	}
	return result
}

private func firstRoutine(_ code: String) throws -> RoutineDeclaration {
	guard case .routine(let declaration)? = try firstKind(code).first else {
		Issue.record("not a routine: \(code)")
		throw UnexpectedNode()
	}
	return declaration
}

private func lastLine(_ code: String) throws -> String {
	return try tree(code, declared: syntaxVariables).components(separatedBy: "\n").last ?? ""
}

// MARK: - Traits of routines

@Suite("Parser: the traits rw, pure and assoc of routines")
struct RoutineBindingTraitParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("sub f is rw { }", "(sub f (is rw) (block))"),
		TreeCase("sub f is pure { }", "(sub f (is pure) (block))"),
		TreeCase("sub f is assoc<right> { }", "(sub f (is assoc right) (block))"),
		TreeCase("sub f is assoc('list') { }", "(sub f (is assoc list) (block))"),
		TreeCase("sub f is pure is assoc<chain> { }", "(sub f (is pure) (is assoc chain) (block))"),
		TreeCase("sub f is assoc<chain> is pure { }", "(sub f (is pure) (is assoc chain) (block))"),
	]

	@Test("the traits are kept on the routine, in any order", arguments: RoutineBindingTraitParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	static let associativityCases: [(String, Associativity)] = [
		("sub f is assoc<left> { }", .left),
		("sub f is assoc<right> { }", .right),
		("sub f is assoc<non> { }", .non),
		("sub infix:<^^^>($a, $b) is assoc<chain> is pure { }", .chain),
		("sub infix:<^^^>($a, $b) is pure is assoc<chain> { }", .chain),
		("sub infix:<^^^>($a, $b) is assoc<right> { }", .right),
	]

	@Test("is equiv gives the precedence, not the grouping", arguments: [
		"sub infix:<^^^>($a, $b) is equiv(&infix:<**>) { }",
		"sub infix:<^^^>($a, $b) is equiv(&infix:<+>) { }",
	])
	func equivWithoutGrouping(code: String) throws {
		#expect(try firstRoutine(code).associativity == nil, "parsing \(code)")
	}

	@Test("the declaration says how a reduction groups the routine", arguments: RoutineBindingTraitParserTests.associativityCases)
	func associativity(code: String, expected: Associativity) throws {
		#expect(try firstRoutine(code).associativity == expected, "parsing \(code)")
	}

	@Test("a routine without the trait says nothing about grouping")
	func noAssociativity() throws {
		#expect(try firstRoutine("sub f($a, $b) { }").associativity == nil)
	}

	@Test("an anonymous routine in an expression takes the traits")
	func anonymousRoutine() throws {
		let shown = try tree("my $f = sub ($p, $q) is assoc<right> { 1 }", declared: syntaxVariables)
		#expect(shown.contains("(is assoc right)"), "\(shown)")
	}

	@Test("rw and raw give the caller the container, pure does not")
	func returnsContainer() throws {
		#expect(try firstRoutine("sub f is rw { }").traits.returnsContainer)
		#expect(try firstRoutine("sub f is raw { }").traits.returnsContainer)
		#expect(try !firstRoutine("sub f is pure { }").traits.returnsContainer)
	}

	@Test("a method takes is rw")
	func methodRw() throws {
		let shown = try tree("class A { method m is rw { } }", declared: syntaxVariables)
		#expect(shown.contains("(is rw)"), "\(shown)")
	}

	@Test("the binding of a new operator still follows the trait next to the others")
	func tableStillChanges() throws {
		#expect(
			try lastLine("sub infix:<^^^>($a, $b) is pure is assoc<right> { 1 }; 1 ^^^ 2 ^^^ 3")
				== "(infix ^^^ (int 1) (infix ^^^ (int 2) (int 3)))")
		#expect(
			try lastLine("sub infix:<⊕>($a, $b) is tighter(&infix:<+>) is pure { 1 }; 1 + 2 ⊕ 3")
				== "(infix + (int 1) (infix ⊕ (int 2) (int 3)))")
	}

	@Test("a routine that is no operator takes the precedence traits", arguments: [
		"sub f is tighter(&infix:<+>) { }",
		"sub f is looser(&infix:<+>) { }",
		"sub f is equiv(&infix:<+>) { }",
	])
	func precedenceOnAPlainRoutine(code: String) throws {
		#expect(try firstRoutine(code).associativity == nil, "parsing \(code)")
	}

	@Test("traits that do not fit a method or take no argument are not yet implemented", arguments: [
		"class A { method m is assoc<left> { } }",
		"sub f is pure(1) { }",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}
}

// MARK: - An invocant without a sigil

@Suite("Parser: an invocant without a sigil")
struct SigillessInvocantParserTests {
	@Test("the invocant is shown with its name", arguments: [
		#"class A { method AT-POS(\SELF: $i) { SELF } }"#,
		#"class A { method m(\me:) { me } }"#,
	])
	func invocant(code: String) throws {
		let shown = try tree(code, declared: syntaxVariables)
		#expect(shown.contains("(invocant \\"), "parsing \(code): \(shown)")
	}

	@Test("the name is declared, so the body may use it as a term")
	func declared() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse(#"class A { method m(\SELF: $i) { SELF } }"#, environment: environment)
		#expect(environment.declaredTerms.contains { $0.symbol.name == "SELF" })
		#expect(!environment.declaredInvocants.contains { $0.text == "SELF" })
	}
}

// MARK: - Roles without a name

@Suite("Parser: roles without a name")
struct AnonymousRoleParserTests {
	private func role(_ code: String) throws -> RoleDeclaration {
		guard case .roleDeclaration(let declaration)? = try firstKind(code).first else {
			Issue.record("not a role: \(code)")
			throw UnexpectedNode()
		}
		return declaration
	}

	@Test("a role without a name is a value that is declared nowhere", arguments: [
		"role { method foo { } }", "role :: { method foo { } }", "role { }", "my role { }",
		"role :: does R { }",
	])
	func anonymous(code: String) throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let source = code.contains("does R") ? "role R { }\n" + code : code
		let statements = try Parser.parse(source, environment: environment).statements
		guard case .expression(let expression)? = statements.last?.kind,
			case .roleDeclaration(let declaration) = expression.kind
		else {
			Issue.record("not a role: \(code)")
			return
		}
		#expect(declaration.isAnonymous, "parsing \(code)")
		#expect(declaration.scope == nil, "parsing \(code)")
		#expect(environment.declaredRoles.count == (code.contains("does R") ? 1 : 0), "parsing \(code)")
	}

	@Test("a named role is not anonymous")
	func named() throws {
		#expect(try !role("role R { }").isAnonymous)
	}

	@Test("two roles without a name in one scope have names of their own")
	func distinct() throws {
		let kinds = try firstKind("role { }\nrole { }")
		var names: [String] = []
		for kind in kinds {
			if case .roleDeclaration(let declaration) = kind {
				names.append(declaration.name.text)
			}
		}
		#expect(names.count == 2)
		#expect(Set(names).count == 2, "\(names)")
	}

	@Test("a role without a name stands where a term does", arguments: [
		"1 but role { method foo { } }", "$x does role { }", "my $r = role { }",
	])
	func inExpression(code: String) throws {
		_ = try tree(code, declared: syntaxVariables)
	}
}

// MARK: - A block after a colon that follows the method name at once

@Suite("Parser: a method name, a colon and a block without a space")
struct AdjacentColonBlockParserTests {
	static let cases: [(String, String)] = [
		("@a.min:{ $^a <=> $^b }", "@a.min: { $^a <=> $^b }"),
		("@a.map:{ $_ }, 1", "@a.map: { $_ }, 1"),
		("say (@a.min:{ abs $^a })", "say (@a.min: { abs $^a })"),
	]

	@Test("the block is an argument, as with a space after the colon", arguments: AdjacentColonBlockParserTests.cases)
	func sameAsWithSpace(tight: String, spaced: String) throws {
		#expect(try tree(tight, declared: syntaxVariables) == tree(spaced, declared: syntaxVariables), "parsing \(tight)")
	}
}

// MARK: - Substitution

@Suite("Parser: substitution constructs, which fail when they run")
struct DeferredSubstitutionParserTests {
	private func thrown(_ keyword: String) -> String {
		return "(method throw (method new (type X::NYI) (named feature (str \"The quoting construct '\(keyword)'\"))))"
	}

	static let cases: [(String, String)] = [
		("s/a/b/", "s"), ("s:g/$old/$new/", "s"), ("s:g:i/a/b/", "s"), ("s!a!b!", "s"), ("s,a,b,", "s"),
		("S/a/b/", "S"), ("ss/a/b/", "ss"), ("Ss/a/b/", "Ss"), (#"s/a\/b/{ 1 / 2 }/"#, "s"),
	]

	@Test("the construct is read to its end and stands for throwing X::NYI", arguments: DeferredSubstitutionParserTests.cases)
	func deferred(code: String, keyword: String) throws {
		#expect(try tree(code, declared: syntaxVariables) == thrown(keyword), "parsing \(code)")
	}

	@Test("the statement after the construct is read")
	func followingStatement() throws {
		#expect(try lastLine("s/a/b/; say 1") == "(call say (int 1))")
	}

	@Test("a replacement without its end is an error of compilation")
	func unterminated() {
		let rejected = failure(of: "s/a/b", declared: syntaxVariables)
		#expect(rejected?.primary.message.contains("replacement part") == true, "\(String(describing: rejected))")
	}

	@Test("an assigned replacement is not yet implemented", arguments: ["s[a] = 1", "s{a} = 'b'"])
	func assigned(code: String) {
		#expect(failure(of: code, declared: syntaxVariables)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a name s declared without a sigil is divided, not read as a substitution")
	func termNamedS() throws {
		let shown = try lastLine(#"my \s = 1; s / 2"#)
		#expect(shown.hasPrefix("(infix / "), "\(shown)")
	}
}
