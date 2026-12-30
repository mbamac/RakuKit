// Tests of the declaration forms and the terms that stand for a value of a
// kind of their own: the method assignment, lists of variables, variables
// without a name, `state`, enumerations, captures, definite types, lookups in
// a pseudo-package and the match term.

import RakuKitSyntax
import Testing

// MARK: - Method assignment

@Suite("Parser: the method assignment")
struct MethodAssignmentParserTests {
	@Test("the result of the method is assigned to the invocant", arguments: [
		TreeCase("@a .= sort", "(method= sort (var @a))"),
		TreeCase("$x.=trim", "(method= trim (var $x))"),
		TreeCase("$x .= foo(1, 2)", "(method= foo (var $x) (int 1) (int 2))"),
		TreeCase("$x .= a .= b", "(method= b (method= a (var $x)))"),
		TreeCase("-$x .= abs", "(method= abs (prefix - (var $x)))"),
	])
	func forms(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the assignment of code in a variable is written out")
	func codeInVariable() throws {
		try expectParsed(TreeCase("$x .= $a", "(assign item (var $x) (invoke (var $a) (var $x)))"))
	}

	@Test("the assignment before anything but a method name is not yet implemented", arguments: ["$x .= 1"])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}
}

// MARK: - Lists of variables and variables without a name

@Suite("Parser: lists of variables and variables without a name")
struct VariableListParserTests {
	@Test("a list of variables is declared as a whole", arguments: [
		TreeCase("my ($p, $q) = 1, 2", "(my (vars $p $q) (= (list , (int 1) (int 2))))"),
		TreeCase("my ($p, $q)", "(my (vars $p $q))"),
		TreeCase("my ($p, Int $q, $) = 1, 2, 3", "(my (vars $p Int $q $) (= (list , (int 1) (int 2) (int 3))))"),
		TreeCase("my ($p, @q) = 1, 2", "(my (vars $p @q) (= (list , (int 1) (int 2))))"),
		TreeCase("state ($p, $q) = 1, 2", "(state (vars $p $q) (= (list , (int 1) (int 2))))"),
		TreeCase(
			"my ($p, $q) = 1, 2 if 1",
			"(mod (my (vars $p $q) (= (list , (int 1) (int 2)))) (if (int 1)))"),
	])
	func lists(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("the variables are declared in the order they are written")
	func listDeclares() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("my ($p, $q, $) = 1, 2, 3", environment: environment)
		#expect(environment.declarationLog == ["my $p", "my $q"])
	}

	@Test("a variable without a name is a fresh container and declares nothing", arguments: [
		TreeCase("my $ = 5", "(my $ (= (int 5)))"),
		TreeCase("state $ = 5", "(state $ (= (int 5)))"),
		TreeCase("my @ = 1, 2", "(my @ (= (list , (int 1) (int 2))))"),
		TreeCase("my Int $ = 5", "(my Int $ (= (int 5)))"),
		TreeCase("my $ = do { 1 }", "(my $ (= (do (block (int 1)))))"),
	])
	func anonymous(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
		let environment = TestEnvironment()
		_ = try Parser.parse(testCase.code, environment: environment)
		#expect(environment.declarationLog.isEmpty, "parsing \(testCase.code)")
	}

	@Test("a hash without a name takes the type of its keys in braces that touch the sigil", arguments: [
		TreeCase("my %{Any}", "(my % (keys Any))"),
		TreeCase("my %{ Any }", "(my % (keys Any))"),
		TreeCase("my %{\n\tAny\n}", "(my % (keys Any))"),
		TreeCase("my Int %{Any}", "(my Int % (keys Any))"),
		TreeCase("my %{Int(Str)}", "(my % (keys Int(Str)))"),
		TreeCase("my %{Int:D}", "(my % (keys Int:D))"),
		TreeCase("my %{Any} = 1 => 2", "(my % (keys Any) (= (infix => (int 1) (int 2))))"),
		TreeCase("my Int %{Any} = 1 => 2", "(my Int % (keys Any) (= (infix => (int 1) (int 2))))"),
		TreeCase("state %{Any}", "(state % (keys Any))"),
		TreeCase("my %{Any}.keyof", "(method keyof (my % (keys Any)))"),
	])
	func anonymousKeyType(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
		let environment = TestEnvironment()
		_ = try Parser.parse(testCase.code, environment: environment)
		#expect(environment.declarationLog.isEmpty, "parsing \(testCase.code)")
	}

	@Test("the node of a hash without a name carries the whole type of its keys")
	func anonymousKeyTypeNode() throws {
		let statement = try #require(try parsedStatements("my Int %{Int(Str)}", declared: []).first)
		guard case .expression(let expression) = statement.kind, case .anonymousVariable(let declaration) = expression.kind else {
			Issue.record("expected a variable without a name, got \(statement.treeDescription)")
			return
		}
		#expect(declaration.sigil == .hash)
		#expect(declaration.type?.text == "Int")
		#expect(declaration.keyType?.name.text == "Int")
		#expect(declaration.keyType?.coercionSource?.text == "Str")
	}

	@Test("braces after the sigil that hold no type are an invalid shape", arguments: ["my %{}", "my %{ }", "my %{1}", "my %g{}"])
	func invalidKeyShape(code: String) {
		let rejected = failure(of: code, declared: [])
		#expect(rejected?.typeName == "X::Comp::AdHoc", "parsing \(code)")
		#expect(rejected?.primary.message == "Invalid hash shape; type expected", "parsing \(code)")
	}

	@Test("a name in the braces that no type goes by is not declared", arguments: ["my %{Nope}", "my %g{Nope}"])
	func undeclaredKeyType(code: String) {
		let rejected = failure(of: code, declared: [])
		#expect(rejected?.primary.kind == .undeclared(what: "Type", symbol: "Nope"), "parsing \(code)")
	}

	@Test("braces of a key type that are not closed are an error naming the brace", arguments: ["my %{", "my %{Any", "my %g{Any"])
	func unclosedKeyShape(code: String) {
		let rejected = failure(of: code, declared: [])
		#expect(rejected?.typeName == "X::Comp::FailGoal", "parsing \(code)")
		#expect(rejected?.primary.kind == .failGoal(dba: "shape definition", goal: "'}'", lineReal: 1), "parsing \(code)")
	}

	@Test("a key type on a hash without a name in a list of variables is an error", arguments: [
		"my (%{Any}, $x)", "my ($x, %{Any}) = 1, 2", "my (Int %{Any})",
	])
	func keyTypeInList(code: String) {
		let rejected = failure(of: code, declared: [])
		#expect(rejected?.typeName == "X::Comp::AdHoc", "parsing \(code)")
		#expect(rejected?.primary.message.hasPrefix("Shape declaration is not yet implemented") == true, "parsing \(code)")
	}

	@Test("a block after space behind a term stands where an operator has to", arguments: [
		"my % {Any}", "my % {Any} = 1 => 2", "my %g {Any}", "1 {2}",
	])
	func blockInInfixPosition(code: String) {
		let rejected = failure(of: code, declared: [])
		#expect(rejected?.typeName == "X::Comp::AdHoc", "parsing \(code)")
		#expect(rejected?.primary.message.hasPrefix("Unexpected block in infix position") == true, "parsing \(code)")
	}

	@Test("a list of variables bound to a value is a bind of a signature, whatever the declarator", arguments: [
		"my ($p, $q) := 1, 2", "my ($p, *@r) := (1, 2, 3)", "my ($p, ($q, $r)) := (1, (2, 3))", "my ($p, [$q, $r]) := (1, [2, 3])",
		"my ($p, |c) := (1, 2)", "my (Int $p, :$n) := (1, n => 2)", "our ($p, $q) := (1, 2)", "state ($p, $q) := (1, 2)",
	])
	func signatureBinding(code: String) throws {
		_ = try tree(code, declared: [])
	}
}

// MARK: - state

@Suite("Parser: the state declarator")
struct StateDeclaratorParserTests {
	@Test("a state variable is declared like a lexical one", arguments: [
		TreeCase("state $p = 1", "(state $p (= (int 1)))"),
		TreeCase("state @p", "(state @p)"),
		TreeCase("state Int $p = 1", "(state Int $p (= (int 1)))"),
	])
	func variables(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("the environment hears the declarator")
	func declared() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("state $p = 1; my $q", environment: environment)
		#expect(environment.declarationLog == ["state $p", "my $q"])
	}

	@Test("the declarator in front of something that is no variable is an error of its scope", arguments: [
		("state sub f { }", "sub"), ("state class A { }", "class"), ("state constant X = 1", "constant"),
		("state Int constant X = 1", "constant"),
	])
	func scopeError(code: String, declaration: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Declaration::Scope", "parsing \(code)")
		let fields = rejected?.primary.fields
		#expect(fields?.first { $0.name == "scope" }?.value == .string("state"), "parsing \(code)")
		#expect(fields?.first { $0.name == "declaration" }?.value == .string(declaration), "parsing \(code)")
	}
}

// MARK: - is default

@Suite("Parser: the default value of a variable")
struct DefaultValueParserTests {
	@Test("the trait comes before the initializer", arguments: [
		TreeCase("my $p is default(Nil) = 5", "(my $p (is default (group (type Nil))) (= (int 5)))"),
		TreeCase("my $p is default(3)", "(my $p (is default (group (int 3))))"),
		TreeCase("my @p is default(0)", "(my @p (is default (group (int 0))))"),
	])
	func defaultTrait(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("the trait without a value makes the true value the default", arguments: [
		TreeCase("my $p is default", "(my $p (is default (name True)))"),
		TreeCase("my $p is default = 5", "(my $p (is default (name True)) (= (int 5)))"),
		TreeCase("my @p is default", "(my @p (is default (name True)))"),
	])
	func bareDefaultTrait(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("a trait after a list of variables belongs to the list", arguments: [
		TreeCase("my ($p, $q) is default(7)", "(my (vars $p $q) (is default (group (int 7))))"),
		TreeCase(
			"my ($p, @q) is default(7) = 1, 2",
			"(my (vars $p @q) (is default (group (int 7))) (= (list , (int 1) (int 2))))"),
		TreeCase("my ($p, $q) is default", "(my (vars $p $q) (is default (name True)))"),
	])
	func listDefaultTrait(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("the node of a list carries its traits, and a list without any has none")
	func listTraitsField() throws {
		let withTrait = try #require(try parsedStatements("my ($p, $q) is default(7)", declared: []).first)
		guard case .expression(let first) = withTrait.kind, case .declarationList(let list) = first.kind else {
			Issue.record("expected a declaration list, got \(withTrait.treeDescription)")
			return
		}
		#expect(list.traits.defaultValue != nil)
		#expect(list.traits.phasers.isEmpty)

		let plain = try #require(try parsedStatements("my ($p, $q)", declared: []).first)
		guard case .expression(let second) = plain.kind, case .declarationList(let bare) = second.kind else {
			Issue.record("expected a declaration list, got \(plain.treeDescription)")
			return
		}
		#expect(bare.traits.isEmpty)
	}

	@Test("a block after will on a list is kept in the traits of the list")
	func listPhaser() throws {
		let statement = try #require(try parsedStatements("my ($p, $q) will leave { 1 }", declared: []).first)
		guard case .expression(let expression) = statement.kind, case .declarationList(let list) = expression.kind else {
			Issue.record("expected a declaration list, got \(statement.treeDescription)")
			return
		}
		#expect(list.traits.phasers.map { $0.phase } == [.leave])
	}

	@Test("every phase of a block is taken after a list as after a variable", arguments: [
		VariablePhase.enter, .leave, .keep, .undo, .first, .next, .last, .pre,
	])
	func listBlockPhases(phase: VariablePhase) throws {
		let program = try Parser.parse("my ($p, $q) will \(phase.rawValue) { 1 }", environment: TestEnvironment())
		guard case .expression(let expression) = try #require(program.statements.first).kind,
			case .declarationList(let list) = expression.kind
		else {
			Issue.record("expected a declaration list")
			return
		}
		#expect(list.traits.phasers.map { $0.phase } == [phase])
		// The one block is a phaser of the scope the list is declared in.
		let blockPhase = try #require(phase.blockPhase)
		#expect(program.phases == BlockPhaseSet(blockPhase))
	}

	@Test("a phase that is put off is refused after a list as after a variable", arguments: ["init", "post", "end"])
	func listPhaserNotYet(phase: String) throws {
		#expect(throws: (any Error).self) {
			_ = try parsedStatements("my ($p, $q) will \(phase) { 1 }", declared: [])
		}
	}
}

// MARK: - Enumerations

@Suite("Parser: enumerations")
struct EnumerationParserTests {
	@Test("the keys come in the order they are written, then the values", arguments: [
		TreeCase("my enum A <a b c>", #"(my enum A (keys a b c) (words "a" "b" "c"))"#),
		TreeCase("enum B <x y>", #"(enum B (keys x y) (words "x" "y"))"#),
	])
	func forms(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("a list in parentheses gives the keys of its pairs and strings")
	func parenthesesList() throws {
		let shown = try tree("enum B (x => 3, 'y', :z(9))", declared: [])
		#expect(shown.hasPrefix("(enum B (keys x y z) (group "), "\(shown)")
	}

	@Test("the type and every key are declared, and a key is a term from then on")
	func declared() throws {
		let environment = TestEnvironment()
		let shown = try Parser.parse("my enum A <a b c>; say a", environment: environment).treeDescription
		#expect(environment.declaredTypes.map { $0.symbol.name.text } == ["A"])
		#expect(environment.declaredTerms.map { $0.symbol.name } == ["a", "b", "c"])
		#expect(environment.declaredTerms.allSatisfy { $0.symbol.role == .enumValue })
		#expect(shown.hasSuffix("(call say (name a))"), "\(shown)")
	}

	@Test("a second enumeration of a name is a redeclaration")
	func redeclared() {
		#expect(failure(of: "enum A <a>; enum A <b>")?.typeName == "X::Redeclaration")
	}

	@Test("a trait the program has not declared is taken for an unknown parent")
	func unknownTrait() {
		#expect(failure(of: "enum A is foo <a b>")?.typeName == "X::Inheritance::UnknownParent")
	}

	@Test("is export stands in the tree of an enumeration, with its tags")
	func exportTrees() throws {
		let plain = try tree("enum E is export <F G>", declared: [])
		#expect(plain.hasPrefix("(enum E (is export) (keys F G) "), "\(plain)")
		let tagged = try tree("my enum E is export(:t) (A => 1)", declared: [])
		#expect(tagged.hasPrefix("(my enum E (is export) (tags t) (keys A) "), "\(tagged)")
	}

	@Test("is export written twice is noted once")
	func exportedTwice() throws {
		var parser = Parser(source: Source("enum E is export is export <A>"), environment: TestEnvironment())
		_ = try parser.parseProgram()
		#expect(parser.worries.map { $0.message } == ["Duplicate 'is export' trait"])
	}

	@Test("an exported subset is reported once, without keys")
	func exportedSubset() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("subset S is export of Int; subset T of Int", environment: environment)
		#expect(environment.exportedTypes.map { $0.name } == ["S"])
		#expect(environment.exportedTypes.map { $0.keys } == [[]])
		#expect(environment.exportedTypes.map { $0.tags } == [["DEFAULT"]])
	}

	@Test("an exported enumeration is reported once, with its keys and tags")
	func exportedEnumeration() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("enum E is export(:t) <F G>; enum H <I>", environment: environment)
		#expect(environment.exportedTypes.map { $0.name } == ["E"])
		#expect(environment.exportedTypes.map { $0.keys } == [["F", "G"]])
		#expect(environment.exportedTypes.map { $0.tags } == [["t"]])
	}
}

// MARK: - Words the language defines as traits

@Suite("Parser: the traits of the language")
struct LanguageTraitsTests {
	@Test("listed and unlisted words are known, placeholders are not")
	func knownWords() {
		#expect(LanguageTraits.of(.routine).knows("cached"))
		#expect(LanguageTraits.of(.routine).knows("export"))
		#expect(!LanguageTraits.of(.variable).knows("TypeObject"))
		#expect(!LanguageTraits.of(.routine).knows("nonsense"))
	}

	@Test("a method takes the traits of a routine, a parameter lists eight")
	func lists() {
		#expect(LanguageTraits.of(.method) == LanguageTraits.of(.routine))
		#expect(LanguageTraits.of(.parameter).listedWords.count == 8)
		#expect(LanguageTraits.of(.parameter).declaring == "a parameter")
	}
}

// MARK: - Captures and return types

@Suite("Parser: captures, return types and definite types")
struct CaptureAndTypeParserTests {
	@Test("a backslash before a list of arguments makes a capture", arguments: [
		TreeCase("\\(1, 2)", "(capture (int 1) (int 2))"),
		TreeCase("\\(1, a => 2)", "(capture (int 1) (named a (int 2)))"),
		TreeCase("\\(|@a)", "(capture (flat (var @a)))"),
		TreeCase("\\()", "(capture)"),
		TreeCase("f(\\(1), 2)", "(call f (capture (int 1)) (int 2))"),
	])
	func captures(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a parameter that collects the whole argument list is a capture", arguments: [
		TreeCase("sub f(|c) { }", #"(sub f (sig (param |\c)) (block))"#),
		TreeCase("sub f(Capture |c) { }", #"(sub f (sig (param Capture |\c)) (block))"#),
		TreeCase("sub f($p, |c) { }", #"(sub f (sig (param $p) (param |\c)) (block))"#),
		TreeCase("sub f(|c) { g(|c) }", #"(sub f (sig (param |\c)) (block (call g (flat (name c)))))"#),
	])
	func captureParameter(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the type after an arrow is the type of the value a routine returns", arguments: [
		TreeCase("sub f(--> Int) { }", "(sub f (sig (returns Int)) (block))"),
		TreeCase("sub f($p --> Int) { }", "(sub f (sig (param $p) (returns Int)) (block))"),
		TreeCase("sub f($p, --> Int) { }", "(sub f (sig (param $p) (returns Int)) (block))"),
		TreeCase("sub f(--> Int:D) { }", "(sub f (sig (returns Int:D)) (block))"),
	])
	func returnType(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a type between the declarator and sub is the type of the value the routine returns", arguments: [
		TreeCase("our Int sub f { 1 }", "(our sub f (sig (returns Int)) (block (int 1)))"),
		TreeCase("my Int sub f($p) { }", "(my sub f (sig (param $p) (returns Int)) (block))"),
		TreeCase("my Int:D sub f() { }", "(my sub f (sig (returns Int:D)) (block))"),
		TreeCase("our Int sub f { 1 }\nf()", "(our sub f (sig (returns Int)) (block (int 1)))\n(call f)"),
	])
	func returnTypeInFront(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a second return type of a routine is a redeclaration", arguments: [
		"my Int sub f(--> Str) { }", "sub f(--> Int) returns Str { }",
	])
	func secondReturnType(code: String) {
		let refused = failure(of: code)
		#expect(refused?.typeName == "X::Redeclaration", "parsing \(code)")
		#expect(refused?.message == "Redeclaration of return type for 'f' (previous return type was Int).", "parsing \(code)")
	}

	@Test("a type in front of sub is refused where the routine has placeholders")
	func returnTypeInFrontOfPlaceholders() {
		#expect(failure(of: "my Int sub f { $^a }")?.typeName == "X::NYI")
	}

	@Test("a routine with a type in front is announced to the environment with that type in its signature")
	func returnTypeInFrontAnnounced() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("our Int sub f { 1 }", environment: environment)
		#expect(environment.completedRoutines.first?.signature?.returnType?.text == "Int")
		#expect(environment.completedRoutines.first?.signature?.parameters.isEmpty == true)
	}

	@Test("a value after the arrow is kept as the value of the signature")
	func returnValueAccepted() throws {
		try expectParsed(TreeCase("sub f(--> 42) { }", "(sub f (sig (returns-value (int 42))) (block))"))
	}

	@Test("a type with a colon and a letter in a term is a definite type", arguments: [
		TreeCase("Int:D", "(definite Int:D)"),
		TreeCase("Any:U", "(definite Any:U)"),
		TreeCase("5 ~~ Int:D", "(chain (int 5) ~~ (definite Int:D))"),
		TreeCase("Any:U|Blob", "(list | (definite Any:U) (type Blob))"),
	])
	func definiteType(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a colon pair after a type name is an adverb of the type, which cannot take one")
	func adverbOnType() {
		#expect(failure(of: "f Int :$x") != nil, "parsing f Int :$x")
	}
}

// MARK: - Pseudo-packages

@Suite("Parser: lookups in pseudo-packages and the chain of callers")
struct PseudoPackageParserTests {
	@Test("a symbol in angle brackets after the package is a lookup", arguments: [
		TreeCase("CORE::<&run>", #"(name (step CORE) (key "&run"))"#),
		TreeCase("MY::<$x>", #"(name (step MY) (key "$x"))"#),
		TreeCase("CALLER::<$x>", #"(name (step CALLER) (key "$x"))"#),
	])
	func lookups(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a name of the pseudo-package written several times in a row counts the steps", arguments: [
		TreeCase("CALLER::", "(name (step CALLER) (package))"),
		TreeCase("CALLER::CALLER::", "(name (step CALLER) (step CALLER) (package))"),
		TreeCase("CALLER::CALLER::CALLER::CALLER::", "(name (step CALLER) (step CALLER) (step CALLER) (step CALLER) (package))"),
		TreeCase("sub g() { CALLER::CALLER:: }", "(sub g (sig) (block (name (step CALLER) (step CALLER) (package))))"),
	])
	func callerChain(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the chain of callers marks the routine it stands in")
	func callerChainMarksRoutine() throws {
		let program = try Parser.parse(
			"sub f() { 1 }\nsub g() { CALLER::CALLER:: }", environment: TestEnvironment(declared: commonVariables))
		var flags: [Bool] = []
		for statement in program.statements {
			guard case .expression(let expression) = statement.kind, case .routine(let declaration) = expression.kind else {
				Issue.record("not a routine")
				return
			}
			flags.append(declaration.usesCallerContext)
		}
		#expect(flags == [false, true])
	}
}

// MARK: - The match term

@Suite("Parser: the match term")
struct MatchTermParserTests {
	@Test("m and a delimiter is a match against the topic", arguments: [
		TreeCase("m/x/", #"(match (lit "x"))"#),
		TreeCase("m{x}", #"(match (lit "x"))"#),
		TreeCase("m/^a/", #"(match (seq (anchor ^) (lit "a")))"#),
	])
	func forms(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a regex modifier after m is still a regex, not an adverb of the match")
	func modifierIsNotMatchAdverb() throws {
		let shown = try tree("m:i/X/")
		#expect(shown.hasPrefix("(match"), "\(shown)")
	}

	@Test("a name m of the program is not a regex")
	func shadowed() throws {
		let shown = try tree("my \\m = 1;\nm / 2", declared: [])
		#expect(shown == "(my \\m (= (int 1)))\n(infix / (name m) (int 2))")
	}

	@Test("a match with adverbs is not yet implemented", arguments: [
		"m:g/x/", "m:ov/x/", "m:x(2)/x/", "m:2nd/x/", "m:nth(2)/x/", "m:p(1)/x/", "m:c/x/", "m:ex/x/", "m:i:g/X/",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}
}
