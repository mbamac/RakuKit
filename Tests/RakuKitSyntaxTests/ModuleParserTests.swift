// Tests of the statements that load modules (`use`, `need`, `import`, `no`),
// of `unit module`, of the export trait and its tags, of names without a
// sigil (`my \x`, `constant`, the parameter `\x`) and of signatures nested
// in a parameter. Expected values come from running the language.

import RakuKitSyntax
import Testing

private struct UnexpectedShape: Error {}

/// The first statement of the code, which must be a use-like statement.
private func useStatement(_ code: String) throws -> UseStatement {
	let statements = try parsedStatements(code)
	guard case .use(let statement) = try #require(statements.first).kind else {
		Issue.record("not a use statement: \(code)")
		throw UnexpectedShape()
	}
	return statement
}

/// The expression of the first statement.
private func firstExpression(_ code: String) throws -> Expr {
	let statements = try parsedStatements(code)
	guard case .expression(let expression) = try #require(statements.first).kind else {
		Issue.record("not an expression statement: \(code)")
		throw UnexpectedShape()
	}
	return expression
}

/// The routine of the first statement.
private func routine(_ code: String) throws -> RoutineDeclaration {
	guard case .routine(let declaration) = try firstExpression(code).kind else {
		Issue.record("not a routine: \(code)")
		throw UnexpectedShape()
	}
	return declaration
}

/// The term declaration of the first statement.
private func termDeclaration(_ code: String) throws -> TermDeclaration {
	guard case .termDeclaration(let declaration) = try firstExpression(code).kind else {
		Issue.record("not a term declaration: \(code)")
		throw UnexpectedShape()
	}
	return declaration
}

/// The constant declaration of the first statement.
private func constantDeclaration(_ code: String) throws -> ConstantDeclaration {
	guard case .constantDeclaration(let declaration) = try firstExpression(code).kind else {
		Issue.record("not a constant declaration: \(code)")
		throw UnexpectedShape()
	}
	return declaration
}

/// The value of an attribute of the exception a failure describes.
private func field(_ name: String, of failure: ParseFailure?) -> SyntaxError.FieldValue? {
	return failure?.primary.fields.first { $0.name == name }?.value
}

// MARK: - use, need, import, no

@Suite("Parser: statements that load modules")
struct ModuleStatementParserTests {
	@Test("each keyword is kept in the node", arguments: [
		("use M", UseKeyword.use), ("need M", UseKeyword.need), ("import M", UseKeyword.import), ("no M", UseKeyword.no),
	])
	func keywords(code: String, expected: UseKeyword) throws {
		let statement = try useStatement(code)
		#expect(statement.keyword == expected, "parsing \(code)")
		#expect(statement.target == .module(Name("M")), "parsing \(code)")
		#expect(statement.tags.isEmpty)
		#expect(statement.arguments == nil)
	}

	@Test("the keywords show in the description of the tree", arguments: [
		TreeCase("use M", "(use M)"),
		TreeCase("need M", "(need M)"),
		TreeCase("import M", "(import M)"),
		TreeCase("no M", "(no M)"),
		TreeCase("use A::B", "(use A::B)"),
	])
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a colon and a word alone are tags, everything else stays in the arguments")
	func tagsAndArguments() throws {
		let statement = try useStatement("use M :a, 'x', :b")
		#expect(statement.tags.map { $0.name } == ["a", "b"])
		#expect(statement.arguments?.treeDescription == #"(str "x")"#)
		#expect(try tree("use M :a, 'x', :b") == #"(use M :a :b (str "x"))"#)
	}

	@Test("a tag with a value of its own is an argument, not a tag", arguments: ["use M :a(1)", "use M :!a", "use M :a<x>"])
	func notATag(code: String) throws {
		let statement = try useStatement(code)
		#expect(statement.tags.isEmpty, "parsing \(code)")
		#expect(statement.arguments != nil, "parsing \(code)")
	}

	@Test("a tag written twice is listed twice, in the order of the source")
	func repeatedTags() throws {
		let statement = try useStatement("use M :b, :a, :b")
		#expect(statement.tags.map { $0.name } == ["b", "a", "b"])
		#expect(statement.arguments == nil)
	}

	@Test("a tag covers its name without the colon")
	func tagRange() throws {
		let statement = try useStatement("use M :ALL")
		#expect(statement.tags.map { $0.range } == [SourceRange(7, 10)])
	}

	@Test("several arguments make one list, and a list of words one word list")
	func argumentLists() throws {
		#expect(try tree("use M 'x', 'y'") == #"(use M (list , (str "x") (str "y")))"#)
		#expect(try tree("use M <a b>") == #"(use M (words "a" "b"))"#)
		#expect(try tree("use M :a, <b c>") == #"(use M :a (words "b" "c"))"#)
	}

	@Test("the adverbs of the name narrow the module down and are not arguments")
	func nameAdverbs() throws {
		let statement = try useStatement("use M:ver<1>")
		#expect(statement.adverbs.map { $0.key } == ["ver"])
		#expect(statement.tags.isEmpty)
		#expect(statement.arguments == nil)
		#expect(statement.targetRange == SourceRange(4, 5))
		let several = try useStatement("use M:ver<1>:auth<me> :tag")
		#expect(several.adverbs.map { $0.key } == ["ver", "auth"])
		#expect(several.tags.map { $0.name } == ["tag"])
	}

	@Test("import takes tags like use does")
	func importWithTags() throws {
		let statement = try useStatement("import M :a, :b")
		#expect(statement.keyword == .import)
		#expect(statement.tags.map { $0.name } == ["a", "b"])
	}

	@Test("use lib takes any expression, and nothing after lib is a tag")
	func useLibArguments() throws {
		let list = try useStatement("use lib 'a', 'b'")
		#expect(list.tags.isEmpty)
		#expect(list.arguments?.treeDescription == #"(list , (str "a") (str "b"))"#)
		let expression = try useStatement("use lib $*PROGRAM.parent(2).add('packages')")
		#expect(expression.tags.isEmpty)
		#expect(expression.arguments != nil)
		let mixed = try useStatement("use lib 'a', $*PROGRAM.parent")
		#expect(mixed.arguments != nil)
	}

	@Test("no lib reaches the environment, which refuses it")
	func noLib() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse("no lib 'x'", environment: environment)
		#expect(environment.usedModules.map { $0.keyword } == [.no])
		#expect(environment.usedModules.first?.target == .module(Name("lib")))
	}

	@Test("the environment hears of every keyword once, in order")
	func environmentHearsAll() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse("use A;\nneed B;\nimport B;\nno C;\nsay 1", environment: environment)
		#expect(environment.usedModules.map { $0.keyword } == [.use, .need, .import, .no])
	}

	@Test("the text after a use statement already sees what the environment declared")
	func environmentIsToldFirst() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("use Test :ok;\nsay $brought-by-test", environment: environment)
		#expect(program.statements.count == 2)
		#expect(environment.usedModules.first?.tags.map { $0.name } == ["ok"])
	}

	@Test("an error the environment reports for a module with arguments ends the parse")
	func environmentRefusesWithArguments() {
		let rejected = failure(of: "use Nonesuch :a, 'x';\nsay 1")
		#expect(rejected?.typeName == "X::CompUnit::UnsatisfiedDependency")
	}

	@Test("a word after need is confused")
	func confusedAfterNeed() {
		#expect(failure(of: "need M foo")?.typeName == "X::Syntax::Confused")
	}

	@Test("a list of modules in one need statement is not yet implemented")
	func severalModulesInNeed() {
		#expect(failure(of: "need A, B")?.typeName == "X::NYI")
	}

	@Test("a language version with a tag is not yet implemented")
	func versionWithTag() {
		#expect(failure(of: "use v6.d :foo")?.typeName == "X::NYI")
	}
}

// MARK: - unit module

@Suite("Parser: unit module")
struct UnitModuleParserTests {
	@Test("unit module and unit package are statements that hold the name", arguments: [
		("unit module M;", PackageKeyword.module), ("unit package M;", PackageKeyword.package),
	])
	func statement(code: String, expected: PackageKeyword) throws {
		let statements = try parsedStatements(code)
		guard case .unit(let declaration) = try #require(statements.first).kind else {
			Issue.record("not a unit declaration: \(code)")
			return
		}
		#expect(declaration.keyword == expected)
		#expect(declaration.name == Name("M"))
		#expect(declaration.adverbs.isEmpty)
	}

	@Test("the description of the tree", arguments: [
		TreeCase("unit module M;", "(unit module M)"),
		TreeCase("unit module A::B;\nsay 1", "(unit module A::B)\n(call say (int 1))"),
		TreeCase("unit package M;", "(unit package M)"),
	])
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the adverbs of the name are kept")
	func adverbs() throws {
		let statements = try parsedStatements("unit module M:ver<0.0.1>:auth<me>;")
		guard case .unit(let declaration) = try #require(statements.first).kind else {
			Issue.record("not a unit declaration")
			return
		}
		#expect(declaration.adverbs.map { $0.key } == ["ver", "auth"])
	}

	@Test("the environment is told that the outermost scope is the package, and no scope is opened")
	func environmentIsTold() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse("unit module M;\nsub f { }", environment: environment)
		#expect(environment.declaredUnitPackages.map { $0.symbol.name } == [Name("M")])
		#expect(environment.declaredUnitPackages.map { $0.depth } == [1])
		#expect(environment.declaredUnitPackages.first?.symbol.keyword == .module)
		#expect(environment.openedKinds.contains(.package(Name("M"))) == false)
	}

	@Test("a unit declaration inside a block is a unit scope error with its attributes")
	func inASubscope() {
		let rejected = failure(of: "{ unit module M; }")
		#expect(rejected?.typeName == "X::UnitScope::Invalid")
		#expect(field("what", of: rejected) == .string("module"))
		#expect(field("where", of: rejected) == .string("in a subscope"))
		#expect(field("suggestion", of: rejected) == .string("Please use the block form."))
	}

	@Test("a unit declaration after a package, a class or a role is too late", arguments: [
		"module A { }\nunit module B;", "class A { }\nunit module B;", "role R { }\nunit module B;",
		"unit module A;\nunit module B;",
	])
	func tooLate(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::UnitScope::TooLate", "parsing \(code.debugDescription)")
		#expect(field("what", of: rejected) == .string("module"), "parsing \(code.debugDescription)")
	}

	@Test("a package declaration of an earlier parse does not count")
	func eachParserStartsFresh() throws {
		_ = try parsedStatements("class A { }")
		_ = try parsedStatements("unit module B;")
	}

	@Test("the semicolon form of a package without unit is illegal")
	func withoutUnit() {
		let rejected = failure(of: "module M;")
		#expect(rejected?.typeName == "X::UnitScope::MustHaveUnit")
		#expect(field("what", of: rejected) == .string("module"))
	}

	@Test("the block form takes adverbs on the name")
	func blockFormAdverbs() throws {
		let expression = try firstExpression("module M:ver<1> { }")
		guard case .package(let declaration) = expression.kind else {
			Issue.record("not a package")
			return
		}
		#expect(declaration.adverbs.map { $0.key } == ["ver"])
	}

	@Test("unit takes a class, a grammar or a role, and a package written with its block", arguments: [
		("unit class K;", "(class K (block))"),
		("unit role R;", "(role R (block))"),
		("unit grammar G;", "(grammar G (block))"),
	])
	func unitTypes(code: String, expected: String) throws {
		#expect(try tree(code) == expected, "parsing \(code)")
	}

	@Test("unit in front of a package with a block changes nothing")
	func unitBlockPackage() throws {
		#expect(try tree("unit module M { }") == tree("module M { }"))
	}

	@Test("unit followed by a word that names nothing is malformed")
	func malformed() {
		#expect(failure(of: "unit nonsense M;")?.typeName == "X::Syntax::Malformed")
	}

	@Test("a unit declaration without a name asks for whitespace after the keyword")
	func whitespaceAfterKeyword() {
		let rejected = failure(of: "unit module;")
		#expect(rejected?.primary.message.contains("Whitespace required after keyword 'module'") == true)
	}

	@Test("a name glued to the keyword makes the unit malformed")
	func gluedName() {
		#expect(failure(of: "unit module(M);")?.typeName == "X::Syntax::Malformed")
	}
}

// MARK: - is export

@Suite("Parser: the export trait and its tags")
struct ExportTraitParserTests {
	@Test("without the trait there is no export", arguments: ["sub f { }", "our sub f { }", "multi sub f($a) { }"])
	func none(code: String) throws {
		#expect(try routine(code).export == nil, "parsing \(code)")
	}

	@Test("the trait without arguments, and with empty parentheses, exports under the default tag", arguments: [
		"sub f is export { }", "sub f is export() { }", "multi sub f($a) is export { }", "proto sub f($a) is export {*}",
		"our sub f is export { }",
	])
	func defaultTag(code: String) throws {
		let declaration = try routine(code)
		#expect(declaration.export?.tags == ["DEFAULT"], "parsing \(code)")
		#expect(declaration.traits.contains(.export), "parsing \(code)")
	}

	@Test("tags are the words after colons, in order, without the default one unless it is written", arguments: [
		("sub f is export(:a, :b) { }", ["a", "b"]),
		("sub f is export(:a) { }", ["a"]),
		("sub f is export(:DEFAULT, :a) { }", ["DEFAULT", "a"]),
		("sub f is export(:MANDATORY) { }", ["MANDATORY"]),
		("sub f is export(:ALL) { }", ["ALL"]),
		("sub f is export( :a ,:b ) { }", ["a", "b"]),
	])
	func tags(code: String, expected: [String]) throws {
		let declaration = try routine(code)
		#expect(declaration.export?.tags == expected, "parsing \(code)")
		#expect(declaration.traits.contains(.export), "parsing \(code)")
	}

	@Test("the trait written twice adds the tags up, without repeating one")
	func tagsAddUp() throws {
		#expect(try routine("sub f is export(:a) is export(:b) { }").export?.tags == ["a", "b"])
		#expect(try routine("sub f is export is export(:a) { }").export?.tags == ["DEFAULT", "a"])
		#expect(try routine("sub f is export(:a) is export(:a) { }").export?.tags == ["a"])
	}

	@Test("the tags show in the description of the tree", arguments: [
		TreeCase("sub f is export(:a, :b) { }", "(sub f (is export) (tags a b) (block))"),
		TreeCase("sub f is export { }", "(sub f (is export) (block))"),
		TreeCase("sub f is export(:DEFAULT) { }", "(sub f (is export) (block))"),
	])
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an our variable, a class and a constant take the trait")
	func otherDeclarations() throws {
		guard case .declaration(let variable) = try firstExpression("our $y is export = 1").kind else {
			Issue.record("not a variable declaration")
			return
		}
		#expect(variable.export?.tags == ["DEFAULT"])
		guard case .classDeclaration(let type) = try firstExpression("class K is export { }").kind else {
			Issue.record("not a class")
			return
		}
		#expect(type.export?.tags == ["DEFAULT"])
		guard case .classDeclaration(let lexical) = try firstExpression("my class K is export(:a) { }").kind else {
			Issue.record("not a class")
			return
		}
		#expect(lexical.export?.tags == ["a"])
		#expect(try constantDeclaration("constant X is export(:a, :b) = 1").export?.tags == ["a", "b"])
	}

	@Test("the description of the tree for each kind of declaration", arguments: [
		TreeCase("our $y is export = 1", "(our $y (is export) (= (int 1)))"),
		TreeCase("class K is export { }", "(class K (is export) (block))"),
		TreeCase("constant X is export(:a) = 1", "(constant \\X (is export) (tags a) (= (int 1)))"),
	])
	func declarationTrees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a variable that is not an our variable cannot be exported")
	func scopeError() {
		let rejected = failure(of: "my $y is export")
		#expect(rejected?.typeName == "X::Comp::Trait::Scope")
		#expect(field("type", of: rejected) == .string("is"))
		#expect(field("subtype", of: rejected) == .string("export"))
		#expect(field("declaring", of: rejected) == .string("variable"))
		#expect(field("scope", of: rejected) == .string("my"))
		#expect(field("supported", of: rejected) == .string("our"))
	}

	@Test("a role and a subset take the trait, which shows in the description of the tree", arguments: [
		TreeCase("role R is export { }", "(role R (is export) (block))"),
		TreeCase("role R is export(:a) { }", "(role R (is export) (tags a) (block))"),
		TreeCase("subset S of Int is export", "(subset S of Int (is export))"),
		TreeCase("subset S is export(:a) of Int", "(subset S of Int (is export) (tags a))"),
		TreeCase("subset S is export", "(subset S (is export))"),
		TreeCase("my subset S of Int is export", "(my subset S of Int (is export))"),
		TreeCase("my role R is export { }", "(my role R (is export) (block))"),
	])
	func roleAndSubsetTrees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the tags of a role and a subset are kept, and the trait written twice adds them up")
	func roleAndSubsetTags() throws {
		guard case .expression(let roleExpression) = try #require(parsedStatements("role P { }\nrole R does P is export(:a) is export(:b) { }").last).kind,
			case .roleDeclaration(let role) = roleExpression.kind
		else {
			Issue.record("not a role")
			return
		}
		#expect(role.export?.tags == ["a", "b"])
		guard case .subsetDeclaration(let subset) = try firstExpression("subset S of Int is export where { $_ > 0 }").kind else {
			Issue.record("not a subset")
			return
		}
		#expect(subset.export?.tags == ["DEFAULT"])
		#expect(subset.constraint != nil)
	}

	@Test("forms of the trait that are not yet implemented", arguments: [
		"class A { method m is export(:ALL) { } }",
		"sub f is export(1) { }", "sub f is export('a') { }", "sub f is export(:a(1)) { }",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}
}

// MARK: - Names without a sigil

@Suite("Parser: names without a sigil")
struct TermParserTests {
	@Test("my \\x with an assignment or a binding", arguments: [
		TreeCase("my \\x = 1", "(my \\x (= (int 1)))"),
		TreeCase("my \\x := 1", "(my \\x (:= (int 1)))"),
		TreeCase("my \\x = 1, 2", "(my \\x (= (list , (int 1) (int 2))))"),
	])
	func lexical(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the declaration is a term declaration with the name and no backslash")
	func lexicalNode() throws {
		let declaration = try termDeclaration("my \\x = 1")
		#expect(declaration.scope == .my)
		#expect(declaration.name == "x")
		#expect(declaration.type == nil)
	}

	@Test("a type in front of the name is kept")
	func typedLexical() throws {
		let declaration = try termDeclaration("my Int \\x = 1")
		#expect(declaration.type?.text == "Int")
	}

	@Test("the environment declares the name before its initializer is read, and the name is a term after it")
	func declaredEarly() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("my \\x = x;\nsay x", environment: environment)
		#expect(program.statements.count == 2)
		#expect(environment.declaredTerms.map { $0.symbol.name } == ["x"])
		#expect(environment.declaredTerms.first?.symbol.role == .lexical)
		#expect(environment.declaredTerms.first?.symbol.scope == .my)
		#expect(program.treeDescription.contains("(name x)"))
		#expect(program.statements[0].treeDescription.contains("(name x)"))
	}

	@Test("a name without an initializer is an error")
	func missingInitializer() {
		#expect(failure(of: "my \\x;")?.typeName == "X::Syntax::Term::MissingInitializer")
		#expect(failure(of: "my \\x")?.typeName == "X::Syntax::Term::MissingInitializer")
	}

	@Test("the name cannot be declared twice in a scope, but a block may hide it")
	func redeclaration() throws {
		let rejected = failure(of: "my \\x = 1;\nmy \\x = 2")
		#expect(rejected?.typeName == "X::Redeclaration")
		_ = try parsedStatements("my \\x = 1;\n{ my \\x = 2 }")
	}

	@Test("constants with and without a declarator", arguments: [
		TreeCase("constant X = 1", "(constant \\X (= (int 1)))"),
		TreeCase("constant \\X = 1", "(constant \\X (= (int 1)))"),
		TreeCase("my constant X = 1", "(my constant \\X (= (int 1)))"),
		TreeCase("our constant X = 1", "(our constant \\X (= (int 1)))"),
	])
	func constants(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a constant is computed once, and without a declarator it belongs to the package")
	func constantNode() throws {
		let bare = try constantDeclaration("constant X = 1")
		#expect(bare.scope == nil)
		guard case .term(let name, _) = bare.target else {
			Issue.record("not a name without a sigil: \(bare.target)")
			return
		}
		#expect(name == "X")
		let lexical = try constantDeclaration("my constant X = 1")
		#expect(lexical.scope == .my)
	}

	@Test("the environment hears of a constant as an our term, or as the declarator says")
	func constantDeclared() throws {
		let bare = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse("constant X = 1", environment: bare)
		#expect(bare.declaredTerms.map { $0.symbol.role } == [.constant])
		#expect(bare.declaredTerms.map { $0.symbol.scope } == [.our])
		let lexical = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse("my constant X = 1", environment: lexical)
		#expect(lexical.declaredTerms.map { $0.symbol.scope } == [.my])
	}

	@Test("a constant is not visible in its own initializer, and is a term after it")
	func constantAfterInitializer() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("constant X = 1;\nsay X", environment: environment)
		#expect(program.statements[1].treeDescription.contains("(name X)"))
		let own = try tree("constant Y = Y + 1", declared: syntaxVariables)
		#expect(own.contains("(name Y)") == false, "\(own)")
	}

	@Test("a constant without an initializer is missing something")
	func constantWithoutInitializer() {
		#expect(failure(of: "constant X;")?.typeName == "X::Syntax::Missing")
		#expect(failure(of: "constant X")?.typeName == "X::Syntax::Missing")
	}

	@Test("forms of constants and names that are not yet implemented", arguments: [
		"our \\x = 1", "constant X is rw = 1",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}
}

// MARK: - Parameters without a sigil and signatures in parameters

@Suite("Parser: parameters without a sigil and nested signatures")
struct NestedSignatureParserTests {
	private func signature(_ code: String) throws -> Signature {
		return try #require(try routine(code).signature)
	}

	@Test("a parameter written \\x has no variable and the name of a term", arguments: [
		TreeCase("sub f(\\x) { }", "(sub f (sig (param \\x)) (block))"),
		TreeCase("sub f(Int \\x) { }", "(sub f (sig (param Int \\x)) (block))"),
		TreeCase("sub f($a, \\b) { }", "(sub f (sig (param $a) (param \\b)) (block))"),
	])
	func sigilless(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node of a parameter without a sigil")
	func sigillessNode() throws {
		let parameter = try #require(try signature("sub f(Int \\x) { }").parameters.first)
		#expect(parameter.variable == nil)
		#expect(parameter.sigilless?.name == "x")
		#expect(parameter.type?.text == "Int")
		#expect(parameter.kind == .positional)
	}

	@Test("the environment declares the name as a parameter term, among the parameters in order")
	func sigillessDeclared() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse("sub f($p, \\q, $r) { }", environment: environment)
		#expect(environment.declaredTerms.map { $0.symbol.role } == [.parameter])
		#expect(environment.declaredTerms.map { $0.symbol.name } == ["q"])
		#expect(environment.declarationLog == ["param $p", "term q", "param $r"])
	}

	@Test("a signature after a type stands for a parameter without a variable")
	func afterType() throws {
		let parameter = try #require(try signature("sub f(Pair (Int:D :key($plan))) { }").parameters.first)
		#expect(parameter.variable == nil)
		#expect(parameter.type?.text == "Pair")
		let inner = try #require(parameter.subSignature)
		#expect(inner.parameters.count == 1)
		#expect(inner.parameters.first?.variable?.text == "$plan")
		#expect(inner.parameters.first?.kind == .named(["key"]))
	}

	@Test("the description of the tree of a nested signature")
	func nestedTree() throws {
		let shown = try tree("sub f(Pair (Int:D :key($plan))) { }")
		#expect(shown.contains("(param Pair anonymous (sig (param Int:D :key $plan)))"), "\(shown)")
	}

	@Test("a signature after a variable and a space")
	func afterVariable() throws {
		let code = "sub f($p (:$key)) { }"
		let parameter = try #require(try signature(code).parameters.first)
		#expect(parameter.variable?.text == "$p", "parsing \(code)")
		#expect(parameter.subSignature?.parameters.first?.variable?.text == "$key", "parsing \(code)")
	}

	@Test("parentheses attached to a variable are reserved")
	func attachedToVariable() {
		let rejected = failure(of: "sub f($p(:$key)) { }")
		#expect(rejected?.typeName == "X::Comp::AdHoc")
		#expect(rejected?.primary.message.hasPrefix("Shape declaration with () is reserved;") == true)
	}

	@Test("a named parameter without a variable takes a signature in double parentheses")
	func namedWithoutVariable() throws {
		let parameter = try #require(try signature("sub f(:value((Str:D :key($d)))) { }").parameters.first)
		#expect(parameter.variable == nil)
		#expect(parameter.kind == .named(["value"]))
		#expect(parameter.subSignature?.parameters.first?.variable?.text == "$d")
	}

	@Test("signatures nest as deep as they are written")
	func deeplyNested() throws {
		let code = "sub f(Pair (Int:D :key($plan), Pair :value((Str:D :key($desc), :value($tests))))) { }"
		let outer = try #require(try signature(code).parameters.first?.subSignature)
		#expect(outer.parameters.count == 2)
		let nested = try #require(outer.parameters[1].subSignature)
		#expect(nested.parameters.map { $0.variable?.text } == ["$desc", "$tests"])
	}

	@Test("the variables of a nested signature are declared as my variables, after the one of the parameter")
	func nestedDeclarations() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse("sub f($p (:$key), $q) { }", environment: environment)
		#expect(environment.declarationLog == ["param $p", "my $key", "param $q"])
	}

	@Test("the variables of every level are declared in the order of the text")
	func nestedDeclarationsDeep() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse(
			"sub f(Pair (Int:D :key($plan), Pair :value((Str:D :key($desc), :value($tests))))) { }", environment: environment)
		#expect(environment.declarationLog == ["my $plan", "my $desc", "my $tests"])
	}

	@Test("a nested signature may take positional parameters", arguments: [
		"sub f(Pair ($a, $b)) { }", "sub f(Pair (*@a)) { }", "sub f(($a, $b)) { }", "sub f(@a [$b, $c]) { }",
	])
	func positionalNested(code: String) throws {
		_ = try tree(code, declared: [])
	}
}
