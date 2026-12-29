// Tests of braces that compose a hash or make a block, pairs, associative
// subscripts, binding, the defined-or operator and the conditional operator.
// Expected values come from running the language.

import RakuKitSyntax
import Testing

// MARK: - Hash or block

@Suite("Parser: braces that compose a hash and braces that make a block")
struct HashOrBlockParserTests {
	/// Braces as the value of an initializer, which is a place for a term.
	static let termCases: [TreeCase] = [
		TreeCase("my $c = {}", "(my $c (= (hash)))"),
		TreeCase("my $c = { }", "(my $c (= (hash)))"),
		TreeCase("my $c = { a => 1 }", "(my $c (= (hash (pair a (int 1)))))"),
		TreeCase("my $c = {a => 1}", "(my $c (= (hash (pair a (int 1)))))"),
		TreeCase("my $c = { a => 1, }", "(my $c (= (hash (list , (pair a (int 1))))))"),
		TreeCase("my $c = { a => 1; }", "(my $c (= (hash (pair a (int 1)))))"),
		TreeCase("my $c = { a => 1, b => 2 }", "(my $c (= (hash (list , (pair a (int 1)) (pair b (int 2))))))"),
		TreeCase("my $c = { a => 1, 2 => 3 }", "(my $c (= (hash (list , (pair a (int 1)) (infix => (int 2) (int 3))))))"),
		TreeCase("my $c = { a => 1, 2 }", "(my $c (= (hash (list , (pair a (int 1)) (int 2)))))"),
		TreeCase("my $c = { 1 => 2 }", "(my $c (= (hash (infix => (int 1) (int 2)))))"),
		TreeCase(#"my $c = { 'a' => 1 }"#, #"(my $c (= (hash (infix => (str "a") (int 1)))))"#),
		TreeCase("my $c = { $x => 1 }", "(my $c (= (hash (infix => (var $x) (int 1)))))"),
		TreeCase("my $c = { %h }", "(my $c (= (hash (var %h))))"),
		TreeCase("my $c = { %h, b => 2 }", "(my $c (= (hash (list , (var %h) (pair b (int 2))))))"),
		// Anything else is a block.
		TreeCase("my $c = { 1 }", "(my $c (= (block (int 1))))"),
		TreeCase("my $c = { $x }", "(my $c (= (block (var $x))))"),
		TreeCase(#"my $c = { 'a', 1 }"#, #"(my $c (= (block (list , (str "a") (int 1)))))"#),
		TreeCase("my $c = { 1, 2 }", "(my $c (= (block (list , (int 1) (int 2)))))"),
		TreeCase("my $c = { ; }", "(my $c (= (block)))"),
		TreeCase("my $c = {;}", "(my $c (= (block)))"),
		TreeCase("my $c = { (a => 1) }", "(my $c (= (block (group (pair a (int 1))))))"),
		TreeCase("my $c = { a => 1; b => 2 }", "(my $c (= (block (pair a (int 1)) (pair b (int 2)))))"),
		TreeCase("my $c = { say 1 }", "(my $c (= (block (call say (int 1)))))"),
		// The topic and a declaration make braces a block.
		TreeCase("my $c = { $_ => 1 }", "(my $c (= (block (infix => (var $_) (int 1)))))"),
		TreeCase("my $c = { my $q = 1; a => 1 }", "(my $c (= (block (my $q (= (int 1))) (pair a (int 1)))))"),
		TreeCase("my $c = { a => $_ }", "(my $c (= (block (pair a (var $_)))))"),
	]

	/// What a nested block or routine uses or declares does not count for the braces around it.
	static let nestedCases: [TreeCase] = [
		TreeCase("my $c = { a => sub { my $q } }", "(my $c (= (hash (pair a (sub (block (my $q)))))))"),
		TreeCase("my $c = { a => { $_ } }", "(my $c (= (hash (pair a (block (var $_))))))"),
		TreeCase("my $c = { a => { my $q = 1 } }", "(my $c (= (hash (pair a (block (my $q (= (int 1))))))))"),
		TreeCase("my $c = { a => {} }", "(my $c (= (hash (pair a (hash)))))"),
		TreeCase("my $c = { a => { b => 1 } }", "(my $c (= (hash (pair a (hash (pair b (int 1)))))))"),
	]

	/// Braces at the start of a statement.
	static let statementCases: [TreeCase] = [
		TreeCase("{ 1 }", "(block (int 1))"),
		TreeCase("{ say 1 }", "(block (call say (int 1)))"),
		TreeCase("{ $x }", "(block (var $x))"),
		TreeCase("{ a => 1 }", "(hash (pair a (int 1)))"),
		TreeCase("{ a => 1, b => 2 }", "(hash (list , (pair a (int 1)) (pair b (int 2))))"),
		TreeCase("{ %h }", "(hash (var %h))"),
		TreeCase("{ $_ => 1 }", "(block (infix => (var $_) (int 1)))"),
		// Empty braces are a hash, as a statement too; only a semicolon
		// inside makes them a block.
		TreeCase("{}", "(hash)"),
		TreeCase("{ }", "(hash)"),
		TreeCase("{};\nsay 1", "(hash)\n(call say (int 1))"),
		TreeCase("{;}", "(block)"),
		TreeCase("{ a => 1 }; say 1", "(hash (pair a (int 1)))\n(call say (int 1))"),
		TreeCase("{ a => 1 }\n{ b => 2 }", "(hash (pair a (int 1)))\n(hash (pair b (int 2)))"),
		// What follows the closing brace decides the same way as in a term.
		TreeCase("{ a => 1 }.WHAT", "(method WHAT (hash (pair a (int 1))))"),
		TreeCase("{ 1 }.WHAT", "(method WHAT (block (int 1)))"),
		TreeCase("{ a => 1 }<a>", #"(key (hash (pair a (int 1))) (words "a"))"#),
		TreeCase("{ a => 1 }{'a'}", #"(key (hash (pair a (int 1))) (str "a"))"#),
		TreeCase("{ a => 1 } + 1", "(infix + (hash (pair a (int 1))) (int 1))"),
		// A hash that ends its line ends its statement.
		TreeCase("my $h = { a => 1 }\nsay $h<a>", #"(my $h (= (hash (pair a (int 1)))))"# + "\n" + #"(call say (key (var $h) (words "a")))"#),
	]

	@Test("braces where a term is needed compose a hash only for a pair or a hash variable", arguments: HashOrBlockParserTests.termCases)
	func terms(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a nested block or routine does not make the braces around it a block", arguments: HashOrBlockParserTests.nestedCases)
	func nested(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("braces at the start of a statement follow the same rule", arguments: HashOrBlockParserTests.statementCases)
	func statements(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a hash composer opens and closes a scope that declares nothing")
	func hashScope() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("my $c = { a => 1 }", environment: environment)
		#expect(environment.openedScopes.count == 1)
		#expect(environment.depth == 1)
		guard case .expression(let expression) = try #require(program.statements.first).kind,
			case .declaration(let declaration) = expression.kind,
			case .assign(let value)? = declaration.initializer,
			case .hashComposer(let composer) = value.kind
		else {
			Issue.record("expected a declaration that is given a hash: \(program.treeDescription)")
			return
		}
		#expect(composer.scope == environment.openedScopes[0])
		#expect(composer.content != nil)
	}

	@Test("empty braces compose a hash without content")
	func emptyHash() throws {
		let program = try Parser.parse("my $c = {}", environment: TestEnvironment())
		guard case .expression(let expression) = try #require(program.statements.first).kind,
			case .declaration(let declaration) = expression.kind,
			case .assign(let value)? = declaration.initializer,
			case .hashComposer(let composer) = value.kind
		else {
			Issue.record("expected a declaration that is given a hash")
			return
		}
		#expect(composer.content == nil)
	}
}

// MARK: - Pairs

@Suite("Parser: pairs")
struct PairParserTests {
	@Test("a bare word in front of a fat arrow is the key of a pair, anything else is an operator", arguments: [
		TreeCase("a => 1", "(pair a (int 1))"),
		TreeCase("a=>1", "(pair a (int 1))"),
		TreeCase("a => 1 + 2", "(pair a (infix + (int 1) (int 2)))"),
		TreeCase("a => b => 1", "(pair a (pair b (int 1)))"),
		TreeCase("say => 1", "(pair say (int 1))"),
		TreeCase("if => 1", "(pair if (int 1))"),
		TreeCase("while => 1", "(pair while (int 1))"),
		TreeCase(#"'a' => 1"#, #"(infix => (str "a") (int 1))"#),
		TreeCase("$x => 1", "(infix => (var $x) (int 1))"),
		TreeCase("1 => 2", "(infix => (int 1) (int 2))"),
		TreeCase("(a) => 1", "(infix => (group (call a)) (int 1))"),
	])
	func pairs(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("pairs in a list", arguments: [
		TreeCase("my %h = a => 1, 'b', 2", #"(my %h (= (list , (pair a (int 1)) (str "b") (int 2))))"#),
		TreeCase("my %h = a => 1, b => 2", "(my %h (= (list , (pair a (int 1)) (pair b (int 2)))))"),
		TreeCase(#"my %h = 'a', 1, 'b', 2"#, #"(my %h (= (list , (str "a") (int 1) (str "b") (int 2))))"#),
		TreeCase("%h = a => 1", "(assign list (var %h) (pair a (int 1)))"),
		TreeCase("f((a => 1))", "(call f (group (pair a (int 1))))"),
		TreeCase("f 1, (a => 1)", "(call f (int 1) (group (pair a (int 1))))"),
	])
	func lists(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node holds the key as written and its source")
	func node() throws {
		let parsed = try parsedStatements("abc => 1")
		guard case .expression(let expression) = try #require(parsed.first).kind, case .pair(let pair) = expression.kind else {
			Issue.record("expected a pair")
			return
		}
		#expect(pair.key == "abc")
		#expect(pair.keyRange == SourceRange(0, 3))
	}

	@Test("a pair that stands in an argument list is an argument by name", arguments: [
		TreeCase("say a => 1", "(call say (named a (int 1)))"),
		TreeCase("f(a => 1)", "(call f (named a (int 1)))"),
		TreeCase("f 1, a => 2", "(call f (int 1) (named a (int 2)))"),
		TreeCase("f(:y(1))", "(call f (named y (group (int 1))))"),
		TreeCase("f(:y)", "(call f (named y (name True)))"),
		TreeCase("f(:!y)", "(call f (named y (name False)))"),
		TreeCase("f(:$x)", "(call f (named x (var $x)))"),
		TreeCase("say :a", "(call say (named a (name True)))"),
	])
	func namedArguments(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a pair in parentheses of its own is a positional argument", arguments: [
		TreeCase("f((:y(1)))", "(call f (group (pair y (group (int 1)))))"),
		TreeCase("f('y' => 1)", #"(call f (infix => (str "y") (int 1)))"#),
	])
	func positionalPairs(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a pair written with a colon is a pair, whatever follows the name", arguments: [
		TreeCase(":a", "(pair a (name True))"),
		TreeCase(":!a", "(pair a (name False))"),
		TreeCase(":a(1)", "(pair a (group (int 1)))"),
		TreeCase(":a<x>", #"(pair a (words "x"))"#),
		TreeCase(":a[1]", "(pair a (array (int 1)))"),
		TreeCase(":$x", "(pair x (var $x))"),
	])
	func colonPairs(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a pair written with a colon and a bang takes no argument", arguments: ["say :!a(1)", ":!a(1)"])
	func negatedPairWithArgument(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Syntax::NegatedPair", "parsing \(code)")
		#expect(rejected?.primary.message == "Argument not allowed on negated pair with key 'a'", "parsing \(code)")
	}

	@Test("an argument that is flattened is marked in the argument list", arguments: [
		TreeCase("f(|@a)", "(call f (flat (var @a)))"),
		TreeCase("f(|%h)", "(call f (flat (var %h)))"),
		TreeCase("f(|$x)", "(call f (flat (var $x)))"),
		TreeCase("f(|(1, 2))", "(call f (flat (group (list , (int 1) (int 2)))))"),
		TreeCase("f(:y(1), |@a)", "(call f (named y (group (int 1))) (flat (var @a)))"),
	])
	func flattenedArguments(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - Associative subscripts

@Suite("Parser: hashes and associative subscripts")
struct HashSubscriptParserTests {
	@Test("a hash is declared with its sigil", arguments: [
		TreeCase("my %g", "(my %g)"),
		TreeCase("our %g", "(our %g)"),
		TreeCase("my %g = 1, 2", "(my %g (= (list , (int 1) (int 2))))"),
		TreeCase("my %g = {}", "(my %g (= (hash)))"),
	])
	func declarations(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("angle brackets after a term take their words as keys, as written", arguments: [
		TreeCase("%h<a>", #"(key (var %h) (words "a"))"#),
		TreeCase("%h<a b>", #"(key (var %h) (words "a" "b"))"#),
		TreeCase("%h<>", "(key (var %h) (words))"),
		TreeCase("%h<$k>", #"(key (var %h) (words "$k"))"#),
		TreeCase("%h<a><b>", #"(key (key (var %h) (words "a")) (words "b"))"#),
		TreeCase("%h<a>[2]", #"(index (key (var %h) (words "a")) (int 2))"#),
		TreeCase("@a[1]<a>", #"(key (index (var @a) (int 1)) (words "a"))"#),
		TreeCase("$x<a>", #"(key (var $x) (words "a"))"#),
		TreeCase("say %h<a>", #"(call say (key (var %h) (words "a")))"#),
		TreeCase("%h<a> = 1", #"(assign list (key (var %h) (words "a")) (int 1))"#),
		TreeCase("%h<a>++", #"(postfix ++ (key (var %h) (words "a")))"#),
	])
	func angleKeys(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("braces after a term take an expression as the key", arguments: [
		TreeCase("%h{1}", "(key (var %h) (int 1))"),
		TreeCase(#"%h{'a'}"#, #"(key (var %h) (str "a"))"#),
		TreeCase("%h{}", "(key (var %h))"),
		TreeCase("%h{ 1 + 1 }", "(key (var %h) (infix + (int 1) (int 1)))"),
		TreeCase("%h{$x}", "(key (var %h) (var $x))"),
		TreeCase("%h{1}{2}", "(key (key (var %h) (int 1)) (int 2))"),
		TreeCase("%h{1}[2]", "(index (key (var %h) (int 1)) (int 2))"),
		TreeCase(#"$x{'a'}"#, #"(key (var $x) (str "a"))"#),
		TreeCase("%h{1} = 2", "(assign list (key (var %h) (int 1)) (int 2))"),
	])
	func braceKeys(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a hash variable stands for the whole hash", arguments: [
		TreeCase("%h", "(var %h)"),
		TreeCase("+%h", "(prefix + (var %h))"),
		TreeCase("?%h", "(prefix ? (var %h))"),
		TreeCase("+%h == 2", "(chain (prefix + (var %h)) == (int 2))"),
		TreeCase("%h = 1, 2", "(assign list (var %h) (list , (int 1) (int 2)))"),
	])
	func wholeHash(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the kind of a subscript tells the brackets apart, the index of the angle form is a word list")
	func nodes() throws {
		func subscripted(_ code: String) throws -> Subscript {
			let parsed = try parsedStatements(code)
			guard case .expression(let expression) = try #require(parsed.first).kind,
				case .subscripted(let node) = expression.kind
			else {
				throw SubscriptShapeError()
			}
			return node
		}
		let angle = try subscripted("%h<a b>")
		#expect(angle.kind == .associative)
		guard case .wordList(let list)? = angle.index?.kind else {
			Issue.record("expected the index of the angle form to be a word list")
			return
		}
		#expect(list.words == ["a", "b"])
		let brace = try subscripted("%h{1}")
		#expect(brace.kind == .associative)
		#expect(try subscripted("%h{}").index == nil)
		#expect(try subscripted("@a[1]").kind == .positional)
	}

	@Test("an angle bracket directly after a term that nothing closes is a comparison missing its space", arguments: ["$x<5", "$x<5 and 6"])
	func unclosedAngle(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.primary.kind == .adHoc(payload: "Whitespace required before < operator"), "parsing \(code)")
	}

	@Test("an angle bracket directly after a term followed by a word that nothing closes is an unclosed subscript")
	func unclosedAngleWords() {
		let rejected = failure(of: "%h<a", declared: syntaxVariables)
		#expect(rejected?.primary.kind == .quoteWordsMissingCloser(opener: "<", closer: ">", openerLine: 1))
	}

	@Test("an angle bracket after a space is a comparison")
	func spacedAngle() throws {
		try expectParsed(TreeCase("$x < 5", "(chain (var $x) < (int 5))"))
		try expectParsed(TreeCase("%h<a> < 5", #"(chain (key (var %h) (words "a")) < (int 5))"#))
	}

	@Test("a hash that was never declared is reported with its name")
	func undeclaredHash() {
		let rejected = failure(of: "%g", declared: commonVariables)
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "%g"))
		#expect(rejected?.typeName == "X::Undeclared")
		let keyed = failure(of: "%g<a>", declared: commonVariables)
		#expect(keyed?.primary.kind == .undeclared(what: "Variable", symbol: "%g"))
	}

	@Test("keys cut by semicolons are the dimensions of one node")
	func dimensions() throws {
		let shown = try tree("%h{1; 2}", declared: syntaxVariables)
		#expect(shown == "(key-dimensions (var %h) (int 1) (int 2))", "\(shown)")
	}

	@Test("keys in doubled angle brackets or guillemets are words that interpolate", arguments: [
		TreeCase("%h«a»", #"(key (var %h) (words "a"))"#),
		TreeCase("%h<<a>>", #"(key (var %h) (words "a"))"#),
		TreeCase("%h<<a b>>", #"(key (var %h) (words "a" "b"))"#),
		TreeCase("%h«$x b»", #"(key (var %h) (call QUOTEWORDS (name True) (call QUOTESPLIT (interp (var $x))) (str "b")))"#),
		TreeCase("%h«'a b'»", #"(key (var %h) (call QUOTEWORDS (name True) (str "a b")))"#),
		TreeCase("%h.<<a>>", #"(key (var %h) (words "a"))"#),
		TreeCase("%h.«a»", #"(key (var %h) (words "a"))"#),
	])
	func interpolatingKeys(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

private struct SubscriptShapeError: Error {}

// MARK: - Binding

@Suite("Parser: binding")
struct BindingParserTests {
	@Test("binding is an operator of its own with a target and a value", arguments: [
		TreeCase("$a := 1", "(bind (var $a) (int 1))"),
		TreeCase("$a := $b", "(bind (var $a) (var $b))"),
		TreeCase("@a := $b", "(bind (var @a) (var $b))"),
		TreeCase("$a := $b := 1", "(bind (var $a) (bind (var $b) (int 1)))"),
		TreeCase("$a := 1 + 2", "(bind (var $a) (infix + (int 1) (int 2)))"),
		TreeCase("($f := $f + 1) == 1", "(chain (group (bind (var $f) (infix + (var $f) (int 1)))) == (int 1))"),
		TreeCase("$a := @a[1]", "(bind (var $a) (index (var @a) (int 1)))"),
		TreeCase("$a := %h<a>", #"(bind (var $a) (key (var %h) (words "a")))"#),
		TreeCase("@a[5] := $b", "(bind (index (var @a) (int 5)) (var $b))"),
		TreeCase("say $a := 1", "(call say (bind (var $a) (int 1)))"),
	])
	func binding(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a declaration may bind instead of assign, and the sigil does not change how much the value takes", arguments: [
		TreeCase("my $c := 5", "(my $c (:= (int 5)))"),
		TreeCase("our $c := 5", "(our $c (:= (int 5)))"),
		TreeCase("my @c := @a", "(my @c (:= (var @a)))"),
		TreeCase("my %c := %h", "(my %c (:= (var %h)))"),
		TreeCase("my $c := $b", "(my $c (:= (var $b)))"),
		TreeCase("my $c := 1, 2", "(my $c (:= (list , (int 1) (int 2))))"),
		TreeCase("my @c := 1, 2", "(my @c (:= (list , (int 1) (int 2))))"),
	])
	func declarations(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node of a binding knows the operator and the node of a declaration knows how it starts")
	func nodes() throws {
		let parsed = try parsedStatements("$a := 1")
		guard case .expression(let expression) = try #require(parsed.first).kind, case .binding(let binding) = expression.kind else {
			Issue.record("expected a binding")
			return
		}
		#expect(binding.operatorRange == SourceRange(3, 5))
		let declared = try parsedStatements("my $c := 5")
		guard case .expression(let declaration) = try #require(declared.first).kind,
			case .declaration(let node) = declaration.kind
		else {
			Issue.record("expected a declaration")
			return
		}
		guard case .bind(_)? = node.initializer else {
			Issue.record("expected a bound initializer, got \(String(describing: node.initializer))")
			return
		}
	}

	@Test("a variable cannot be used in the value it is bound to")
	func selfBinding() {
		let rejected = failure(of: "my $c := $c")
		#expect(rejected?.primary.kind == .variableInitializer(name: "$c"))
	}

	@Test("the identity operator is a comparison that chains", arguments: [
		TreeCase("$a =:= $b", "(chain (var $a) =:= (var $b))"),
		TreeCase("@a =:= @a", "(chain (var @a) =:= (var @a))"),
		TreeCase("@a[0] =:= @a[0]", "(chain (index (var @a) (int 0)) =:= (index (var @a) (int 0)))"),
		TreeCase("1 =:= 1", "(chain (int 1) =:= (int 1))"),
		TreeCase("(1, 2) =:= (1, 2)", "(chain (group (list , (int 1) (int 2))) =:= (group (list , (int 1) (int 2))))"),
		TreeCase("$a =:= $b === $x", "(chain (var $a) =:= (var $b) === (var $x))"),
	])
	func identity(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the read-only bind is not handled yet; a list of variables bound to a value is a bind of a signature")
	func otherBindings() throws {
		let readOnly = failure(of: "my $c ::= 1")
		#expect(readOnly?.typeName == "X::NYI")
		_ = try tree("my ($c, $d) := (1, 2)")
	}

	@Test("a list that takes parts of a parameter can be assigned to", arguments: [
		TreeCase("my ($a, $b?) = 1, 2", "(my (sig (param $a) (param $b?)) (= (list , (int 1) (int 2))))")
	])
	func signatureWithoutBind(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - // and ?? !!

@Suite("Parser: defined-or and the conditional operator")
struct DefinedOrParserTests {
	@Test("the defined-or operator has the level of ||, left associative", arguments: [
		TreeCase("0 // 5", "(infix // (int 0) (int 5))"),
		TreeCase("$a // 5", "(infix // (var $a) (int 5))"),
		TreeCase("0 || 2 // 3", "(infix // (infix || (int 0) (int 2)) (int 3))"),
		TreeCase("Any // 0 || 7", "(infix || (infix // (type Any) (int 0)) (int 7))"),
		TreeCase("1 && 2 // 3", "(infix // (infix && (int 1) (int 2)) (int 3))"),
		TreeCase("1 // 2 && 3", "(infix // (int 1) (infix && (int 2) (int 3)))"),
		TreeCase("$a // $b // 1", "(infix // (infix // (var $a) (var $b)) (int 1))"),
		TreeCase("1 // 2 == 3", "(infix // (int 1) (chain (int 2) == (int 3)))"),
		TreeCase("$a = $b // 1", "(assign item (var $a) (infix // (var $b) (int 1)))"),
		TreeCase("($a // 5) = 9", "(assign list (group (infix // (var $a) (int 5))) (int 9))"),
		TreeCase("$a //= 5", "(op= // (var $a) (int 5))"),
	])
	func definedOr(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the conditional operator nests in both branches", arguments: [
		TreeCase("1 ?? 0 ?? 1 !! 2 !! 3", "(ternary (int 1) (ternary (int 0) (int 1) (int 2)) (int 3))"),
		TreeCase("0 ?? 1 !! 0 ?? 2 !! 3", "(ternary (int 0) (int 1) (ternary (int 0) (int 2) (int 3)))"),
		TreeCase("$a ?? $b !! $x", "(ternary (var $a) (var $b) (var $x))"),
		TreeCase("($a ?? $b !! 0) = 7", "(assign list (group (ternary (var $a) (var $b) (int 0))) (int 7))"),
		TreeCase("$a // 1 ?? 2 !! 3", "(ternary (infix // (var $a) (int 1)) (int 2) (int 3))"),
		TreeCase("1 ?? $a // 2 !! 3", "(ternary (int 1) (infix // (var $a) (int 2)) (int 3))"),
	])
	func conditional(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a colon pair in place of the second part is an error that says what to write", arguments: [
		("1 ?? 2 :: 3", "::"), ("1 ?? 2 : 3", ":"),
	])
	func wrongSecondPart(code: String, written: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .conditionalSecondPartInvalid(secondPart: written), "parsing \(code)")
		#expect(rejected?.typeName == "X::Syntax::ConditionalOperator::SecondPartInvalid", "parsing \(code)")
		#expect(rejected?.primary.message == "Please use !! rather than \(written)", "parsing \(code)")
	}

	@Test("a conditional operator with no second part is confused")
	func missingSecondPart() {
		let rejected = failure(of: "1 ?? 2")
		#expect(rejected?.primary.kind == .confused(reason: "Confused: Found ?? but no !!"))
		#expect(rejected?.typeName == "X::Syntax::Confused")
	}

	@Test("negation binds looser than the power operator", arguments: [
		TreeCase("-2**2", "(prefix - (infix ** (int 2) (int 2)))"),
		TreeCase("(-2)**2", "(infix ** (group (prefix - (int 2))) (int 2))"),
		TreeCase("-$x**2", "(prefix - (infix ** (var $x) (int 2)))"),
		TreeCase("2 ** 3 ** 2", "(infix ** (int 2) (infix ** (int 3) (int 2)))"),
	])
	func power(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - Identifiers

@Suite("Parser: names with a hyphen or an apostrophe")
struct IdentifierParserTests {
	@Test("a hyphen in front of a digit is a minus", arguments: [
		TreeCase("$a-1", "(infix - (var $a) (int 1))"),
		TreeCase("$a-1-1", "(infix - (infix - (var $a) (int 1)) (int 1))"),
		TreeCase("$a - 1", "(infix - (var $a) (int 1))"),
		TreeCase("$a -1", "(infix - (var $a) (int 1))"),
	])
	func minus(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a hyphen or an apostrophe in front of a letter continues the name", arguments: [
		TreeCase("my $don't = 1", "(my $don't (= (int 1)))"),
		TreeCase("my $foo-bar = 1", "(my $foo-bar (= (int 1)))"),
		TreeCase("my $x'y'z = 1", "(my $x'y'z (= (int 1)))"),
		TreeCase("my $x-_y = 1", "(my $x-_y (= (int 1)))"),
		TreeCase("my $a1-b2 = 1", "(my $a1-b2 (= (int 1)))"),
		TreeCase("my $é-ü = 1", "(my $é-ü (= (int 1)))"),
		TreeCase("my $foo-bar = 1; say $foo-bar", "(my $foo-bar (= (int 1)))\n(call say (var $foo-bar))"),
		TreeCase("sub foo-bar { }\nfoo-bar 1", "(sub foo-bar (block))\n(call foo-bar (int 1))"),
		TreeCase("sub don't { }\ndon't 1", "(sub don't (block))\n(call don't (int 1))"),
	])
	func continued(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the longest name must be declared, so a minus between two names needs spaces")
	func undeclaredLongName() throws {
		let rejected = failure(of: "say $a-b")
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$a-b"))
		#expect(rejected?.typeName == "X::Undeclared")
		#expect(try tree("say $a - $b") == "(call say (infix - (var $a) (var $b)))")
	}
}

// MARK: - Documentation comments

@Suite("Parser: documentation blocks between statements")
struct DocumentationParserTests {
	@Test("a documentation block is not part of the program", arguments: [
		TreeCase("say 1;\n=begin comment\nhidden\n=end comment\nsay 2", "(call say (int 1))\n(call say (int 2))"),
		TreeCase("=begin comment\nhidden\n=end comment\nsay 2", "(call say (int 2))"),
		TreeCase("say 1;\n=for comment\nhidden\nmore\n\nsay 2", "(call say (int 1))\n(call say (int 2))"),
		TreeCase("say 1;\n=comment hidden\n\nsay 2", "(call say (int 1))\n(call say (int 2))"),
		TreeCase("say 1;\n=begin pod\n=head1 Title\ntext\n=end pod\nsay 2", "(call say (int 1))\n(call say (int 2))"),
		TreeCase("say 1;\n=finish\nsay 2\nnot even code (", "(call say (int 1))"),
		TreeCase("say 1;\n  =begin comment\n  hidden\n  =end comment\nsay 2", "(call say (int 1))\n(call say (int 2))"),
		TreeCase("{ say 1 }\n=begin comment\nhidden\n=end comment\n{ say 2 }", "(block (call say (int 1)))\n(block (call say (int 2)))"),
	])
	func skipped(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an equals sign inside a line is an operator, not a documentation block")
	func equalsInLine() throws {
		try expectParsed(TreeCase("$a\n= 1", "(assign item (var $a) (int 1))"))
	}

	@Test("a documentation block with a missing or misplaced end is an error", arguments: [
		"=begin comment\nhidden\n",
		"=begin comment\n  =end comment\n",
		"say 1;\n=end comment\n",
		"=begin comment some text\nhidden\n=end comment\n",
		// The first end marker closes the block; the second one has nothing to close.
		"=begin comment\n=begin comment\n=end comment\n=end comment\n",
	])
	func unbalanced(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.typeName == "X::Syntax::InfixInTermPosition", "parsing \(code.debugDescription)")
	}
}
