// Tests of `temp` and `let`, of constants with a sigil, a type or no name,
// of the smiley and the traits of declared variables, of the pragma that
// gives variables a smiley, and of the parameters a block takes without a
// signature. Expected values come from running the language; the error
// reports of the same constructs are in `SyntaxErrorFieldTests`.

import RakuKitSyntax
import Testing

// MARK: - Support

private struct UnexpectedNode: Error {}

/// The expression of the first statement.
private func firstExpression(_ code: String, declared: [String] = syntaxVariables) throws -> Expr {
	let statements = try parsedStatements(code, declared: declared)
	guard case .expression(let expression) = try #require(statements.first).kind else {
		Issue.record("not an expression statement: \(code)")
		throw UnexpectedNode()
	}
	return expression
}

private func constantDeclaration(_ code: String) throws -> ConstantDeclaration {
	guard case .constantDeclaration(let declaration) = try firstExpression(code).kind else {
		Issue.record("not a constant declaration: \(code)")
		throw UnexpectedNode()
	}
	return declaration
}

private func variableDeclaration(_ code: String) throws -> VariableDeclaration {
	guard case .declaration(let declaration) = try firstExpression(code, declared: []).kind else {
		Issue.record("not a variable declaration: \(code)")
		throw UnexpectedNode()
	}
	return declaration
}

/// Parses code in an environment that declares nothing and answers the pragma `use variables`
/// with the given value.
private func tree(_ code: String, variables: TypeDefinedness?) throws -> String {
	let environment = TestEnvironment(declared: [])
	environment.variablesDefinedness = variables
	return try Parser.parse(code, environment: environment).treeDescription
}

private func failure(of code: String, variables: TypeDefinedness?) -> ParseFailure? {
	let environment = TestEnvironment(declared: [])
	environment.variablesDefinedness = variables
	do {
		let program = try Parser.parse(code, environment: environment)
		Issue.record("expected a syntax failure, got \(program.treeDescription)")
		return nil
	} catch let failure as ParseFailure {
		return failure
	} catch {
		Issue.record("expected a ParseFailure, got \(error)")
		return nil
	}
}

// MARK: - temp and let

@Suite("Parser: temp and let")
struct LocalizerParserTests {
	@Test("a target of temp and let is shown after the word", arguments: [
		TreeCase("temp $a = 23", "(assign item (temp (var $a)) (int 23))"),
		TreeCase("let $a = 23", "(assign item (let (var $a)) (int 23))"),
		TreeCase("temp $a", "(temp (var $a))"),
		TreeCase("temp @a", "(temp (var @a))"),
		TreeCase("let %h", "(let (var %h))"),
	])
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node names the word and the target", arguments: [("temp $a", "temp"), ("let $a", "let")])
	func node(code: String, word: String) throws {
		guard case .localized(let localized) = try firstExpression(code).kind else {
			Issue.record("not a localized target: \(code)")
			return
		}
		#expect(localized.keyword.rawValue == word)
		#expect(localized.target.treeDescription == "(var $a)")
	}

	@Test("a localized scalar is an item target, so the assignment binds tighter than the comma")
	func itemTarget() throws {
		let shown = try tree("temp $a = 1, 2")
		#expect(shown == "(list , (assign item (temp (var $a)) (int 1)) (int 2))", "\(shown)")
	}
}

// MARK: - Constants

@Suite("Parser: constants")
struct ConstantParserTests {
	@Test("a constant with a sigil, a type or no name", arguments: [
		TreeCase("constant $k = 1", "(constant $k (= (int 1)))"),
		TreeCase("constant @k = 1, 2", "(constant @k (= (list , (int 1) (int 2))))"),
		TreeCase("constant %k = 1", "(constant %k (= (int 1)))"),
		TreeCase("constant @ = 1", "(constant @ (= (int 1)))"),
		TreeCase("constant $ = 5", "(constant $ (= (int 5)))"),
		TreeCase("my constant $k = 1", "(my constant $k (= (int 1)))"),
		TreeCase("our constant $k = 1", "(our constant $k (= (int 1)))"),
		TreeCase("my Num constant k = 1", "(my constant Num \\k (= (int 1)))"),
		TreeCase("my Int constant $k = 1", "(my constant Int $k (= (int 1)))"),
		TreeCase("constant k := 1", "(constant \\k (:= (int 1)))"),
		TreeCase("constant $k := 1", "(constant $k (:= (int 1)))"),
	])
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("the forms that were there before keep their description", arguments: [
		TreeCase("constant X = 1", "(constant \\X (= (int 1)))"),
		TreeCase("my constant \\X = 1", "(my constant \\X (= (int 1)))"),
		TreeCase("constant X is export(:a) = 1", "(constant \\X (is export) (tags a) (= (int 1)))"),
	])
	func earlierTrees(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("the target is a variable, a name or a sigil alone")
	func targets() throws {
		guard case .variable(let variable) = try constantDeclaration("constant $k = 1").target else {
			Issue.record("not a variable")
			return
		}
		#expect(variable.text == "$k")
		guard case .anonymous(let sigil) = try constantDeclaration("constant @ = 1").target else {
			Issue.record("not a sigil alone")
			return
		}
		#expect(sigil == .array)
		let typed = try constantDeclaration("my Num constant k = 1")
		#expect(typed.type?.text == "Num")
		#expect(typed.scope == .my)
	}

	@Test("the environment hears of a constant with a sigil once, after its initializer")
	func declared() throws {
		let bare = TestEnvironment()
		_ = try Parser.parse("constant $k = 1", environment: bare)
		#expect(bare.declarationLog == ["implied constant $k"])
		let lexical = TestEnvironment()
		_ = try Parser.parse("my constant $k = 1", environment: lexical)
		#expect(lexical.declarationLog == ["my constant $k"])
	}

	@Test("a constant that is a sigil alone declares nothing")
	func nothingIsDeclared() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("constant @ = 1, 2", environment: environment)
		#expect(environment.declarationLog.isEmpty)
	}

	@Test("a constant is a variable after its declaration, and cannot be declared twice in a scope")
	func useAndRedeclaration() throws {
		let shown = try tree("constant $k = 1; say $k", declared: [])
		#expect(shown.hasSuffix("(call say (var $k))"), "\(shown)")
		#expect(failure(of: "constant $k = 1; constant $k = 2", declared: [])?.typeName == "X::Redeclaration")
	}

	@Test("a constant that is not at the front of its scope may share a name with one of an inner scope")
	func innerScope() throws {
		_ = try parsedStatements("constant $k = 1; { constant $k = 2 }", declared: [])
	}
}

// MARK: - Variables: smileys, lists and traits

@Suite("Parser: declared variables with smileys and traits")
struct VariableDeclarationParserTests {
	@Test("the smiley of the type is part of the declaration", arguments: [
		TreeCase("my Int:D $q = 5", "(my Int:D $q (= (int 5)))"),
		TreeCase("my Int:U $q", "(my Int:U $q)"),
		TreeCase("my Int:D @q", "(my Int:D @q)"),
		TreeCase("my Int:D $q is default(0)", "(my Int:D $q (is default (group (int 0))))"),
		TreeCase("state Int:D $q = 1", "(state Int:D $q (= (int 1)))"),
		TreeCase("my Int:D $ = 1", "(my Int:D $ (= (int 1)))"),
	])
	func smileys(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("a type in front of a list belongs to each of its elements, which may have a default", arguments: [
		TreeCase("my (Int:D $p, $q) = 1, 2", "(my (vars Int:D $p $q) (= (list , (int 1) (int 2))))"),
		TreeCase("my Int ($p, $q)", "(my (vars Int $p Int $q))"),
		TreeCase("my Int ($p, $q) = 1, 2", "(my (vars Int $p Int $q) (= (list , (int 1) (int 2))))"),
		TreeCase("my ($p = 5, $q)", "(my (vars (= $p (int 5)) $q))"),
	])
	func lists(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("a phaser of a variable is an arrow with the topic as its only parameter, unless the arrow is written", arguments: [
		TreeCase("my $q will leave { 1 }", "(my $q (will leave (arrow (sig (param $_ is raw)) (block (int 1)))))"),
		TreeCase(
			"my $q will leave -> $v { 1 }", "(my $q (will leave (arrow (sig (param $v)) (block (int 1)))))"),
	])
	func phasers(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("the node keeps the phaser, and a variable without traits has none")
	func phaserNode() throws {
		let declaration = try variableDeclaration("my $q will leave { 1 }")
		#expect(declaration.traits.phasers.map { $0.phase } == [.leave])
		#expect(!declaration.traits.isEmpty)
		#expect(declaration.traits.defaultValue == nil)
		let plain = try variableDeclaration("my $q")
		#expect(plain.traits.isEmpty)
		let withDefault = try variableDeclaration("my $q is default(3)")
		#expect(withDefault.traits.defaultValue != nil)
	}

	@Test("the node of a variable with a smiley carries it in the type")
	func smileyNode() throws {
		let declaration = try variableDeclaration("my Int:D $q = 1")
		#expect(declaration.type?.definedness == .defined)
		let undefined = try variableDeclaration("my Int:U $q")
		#expect(undefined.type?.definedness == .undefined)
		let plain = try variableDeclaration("my Int $q")
		#expect(plain.type?.definedness == nil || plain.type?.definedness == .any)
	}

	@Test("the block of begin runs at once, in the environment, and is not kept in the tree")
	func beginPhaser() throws {
		let environment = TestEnvironment(declared: [])
		let program = try Parser.parse("my $q will begin { 1 }", environment: environment)
		#expect(program.treeDescription == "(my $q)")
		#expect(environment.compileTimeCalls.count == 1)
	}

	@Test("a variable declared in a list takes its default from the list only when there is no initializer")
	func listDefaultNode() throws {
		guard case .declarationList(let declaration) = try firstExpression("my ($p = 5, $q)", declared: []).kind else {
			Issue.record("not a declaration list")
			return
		}
		#expect(declaration.elements.count == 2)
		#expect(declaration.elements[0].defaultValue != nil)
		#expect(declaration.elements[1].defaultValue == nil)
	}
}

// MARK: - The pragma of variables

@Suite("Parser: the pragma that gives variables a smiley")
struct VariablesPragmaParserTests {
	@Test("a written type gets the smiley of the pragma", arguments: [
		(TypeDefinedness.defined, "my Int $q = 5", "(my Int:D $q (= (int 5)))"),
		(TypeDefinedness.defined, "my Int @q", "(my Int:D @q)"),
		(TypeDefinedness.undefined, "my Int $q", "(my Int:U $q)"),
	])
	func smileyIsAdded(definedness: TypeDefinedness, code: String, expected: String) throws {
		#expect(try tree(code, variables: definedness) == expected)
	}

	@Test("a smiley that is written wins over the pragma")
	func writtenSmileyWins() throws {
		#expect(try tree("my Int:U $q", variables: .defined) == "(my Int:U $q)")
	}

	@Test("without the pragma nothing is added")
	func noPragma() throws {
		#expect(try tree("my Int $q = 5", variables: nil) == "(my Int $q (= (int 5)))")
	}

	@Test("an array or a hash without a type is left as it is")
	func untypedAggregates() throws {
		#expect(try tree("my @q", variables: .defined) == "(my @q)")
		#expect(try tree("my %q", variables: .defined) == "(my %q)")
	}

	@Test("a variable that has to be defined and has nothing to start with is an error, and says that the pragma asked")
	func implicitInitializer() {
		let rejected = failure(of: "my Int $q", variables: .defined)
		#expect(rejected?.typeName == "X::Syntax::Variable::MissingInitializer")
		let fields = rejected?.primary.kind.fields
		#expect(fields?.first { $0.name == "implicit" }?.value == .string(":D by pragma"))
		#expect(rejected?.primary.message.contains("(implicit :D by pragma)") == true)
	}

	@Test("a default value or an initializer is enough")
	func implicitInitializerGiven() throws {
		_ = try tree("my Int $q = 1", variables: .defined)
		_ = try tree("my Int $q is default(0)", variables: .defined)
	}

	// The pragma also covers a scalar declared without a type: it gets `Any` with the
	// pragma's smiley (see `Parser.pragmaCoversUntypedVariables`).
	@Test("a scalar without a type is covered by the pragma as well")
	func untypedScalarIsCovered() throws {
		#expect(try tree("my $q = 5", variables: .defined) == "(my Any:D $q (= (int 5)))")
		#expect(failure(of: "my $q", variables: .defined)?.typeName == "X::Syntax::Variable::MissingInitializer")
	}
}

// MARK: - Parameters of a block without a signature

@Suite("Parser: the parameters a block takes without a signature")
struct PlaceholderParameterParserTests {
	@Test("the topic arrays and the named placeholders are listed after the positional ones", arguments: [
		TreeCase("{ @_ }", "(block (placeholders @_) (var @_))"),
		TreeCase("{ %_ }", "(block (placeholders %_) (var %_))"),
		TreeCase("{ $:n }", "(block (placeholders $:n) (var $:n))"),
		TreeCase("{ $:n; $^a }", "(block (placeholders $^a $:n) (var $:n) (var $^a))"),
		TreeCase("{ %_; @_ }", "(block (placeholders @_ %_) (var %_) (var @_))"),
		TreeCase(
			"{ $^a; $:n; @_; %_ }",
			"(block (placeholders $^a $:n @_ %_) (var $^a) (var $:n) (var @_) (var %_))"),
		TreeCase("sub f { @_ }", "(sub f (block (placeholders @_) (var @_)))"),
	])
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("the block has a signature made of its placeholders, one parameter for each")
	func implicitSignature() throws {
		guard case .arrayComposer(let inner) = try firstExpression("[{ $^a; $:n; @_; %_ }]", declared: []).kind,
			case .expression(let expression)? = inner.first?.kind, case .block(let block) = expression.kind
		else {
			Issue.record("not a block value")
			return
		}
		#expect(block.placeholders.map { $0.written.text } == ["$^a", "$:n", "@_", "%_"])
		#expect(block.placeholders.count == 4)
		#expect(block.implicitSignature != nil)
	}
}
