// Tests of the forms of the second operator stage: operators a program
// declares (the routine name, the table entry and the flag on a use, the
// traits), `term` and `circumfix` declarations, the reduction metaoperator
// written as a call, a pair after the operands, the hash with a colon in front
// of its braces, a hash declared with the type of its keys, `$?LINE` and
// `$?FILE`, a sigil in front of a variable, and the old forms that are errors.
//
// Expected values come from running the language; where the parser leaves a
// decision to a later stage, the test says what the tree holds instead.

import RakuKitSyntax
import Testing

/// The tree of the last statement of a program, for programs whose first
/// statements only declare something.
private func lastTree(_ code: String, declared: [String] = syntaxVariables) throws -> String {
	let shown = try tree(code, declared: declared)
	return shown.components(separatedBy: "\n").last ?? ""
}

/// The expression of the last statement of a program.
private func lastExpression(_ code: String, declared: [String] = syntaxVariables) throws -> Expr {
	let statements = try parsedStatements(code, declared: declared)
	guard case .expression(let expression)? = statements.last?.kind else {
		Issue.record("the last statement is no expression: \(code)")
		return Expr(kind: .term("*"), range: SourceRange(0, 0))
	}
	return expression
}

// MARK: - Declared operators

@Suite("Parser: operators declared by a program")
struct DeclaredOperatorParserTests {
	@Test("the routine is named the way a use of the operator looks for it", arguments: [
		("sub infix:<+++>($a, $b) { 1 }", "infix:<+++>"),
		("sub infix:<<+++>>($a, $b) { 1 }", "infix:<+++>"),
		("sub infix:«+++»($a, $b) { 1 }", "infix:<+++>"),
		("multi sub infix:<< - >>($a, $b) { 1 }", "infix:<->"),
		("multi infix:<->($a, $b) { 1 }", "infix:<->"),
		("sub prefix:<¬>($x) { 1 }", "prefix:<¬>"),
		("sub postfix:<‼>($x) { 1 }", "postfix:<‼>"),
		("sub term:<zz>() { 1 }", "term:<zz>"),
		("sub circumfix:<⟦ ⟧>(*@a) { 1 }", "circumfix:<⟦ ⟧>"),
		// Another spelling of a standard operator is a routine of its own
		("sub infix:<∪>($a, $b) { 1 }", "infix:<∪>"),
		("multi sub infix:<<(<=)>>($a, $b) { 1 }", "infix:«(<=)»"),
	])
	func names(code: String, name: String) throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse(code, environment: environment)
		#expect(environment.declaredRoutines.map { $0.name.text } == [name], "parsing \(code)")
	}

	@Test("a use of a declared operator is a use of the table entry, flagged as declared")
	func flagOnUse() throws {
		let used = try lastExpression("sub infix:<+++>($a, $b) { 1 }; 1 +++ 2")
		guard case .infix(let reference, _, _) = used.kind else {
			Issue.record("not an infix: \(used.treeDescription)")
			return
		}
		#expect(reference.isDeclaredInProgram)
		#expect(reference.routineName == "infix:<+++>")
		#expect(reference.category == .infix)
	}

	@Test("a standard operator with a routine of its own is flagged, and one without is not")
	func flagOnStandard() throws {
		let declared = try lastExpression("multi sub infix:<->($a, $b) { 1 }; 3 - 1")
		guard case .infix(let reference, _, _) = declared.kind else {
			Issue.record("not an infix: \(declared.treeDescription)")
			return
		}
		#expect(reference.isDeclaredInProgram)
		let plain = try lastExpression("3 - 1")
		guard case .infix(let plainReference, _, _) = plain.kind else {
			Issue.record("not an infix: \(plain.treeDescription)")
			return
		}
		#expect(!plainReference.isDeclaredInProgram)
	}

	@Test("a standard operator keeps its precedence when a routine is declared for it")
	func standardPrecedenceStays() throws {
		let shown = try lastTree("multi sub infix:<+>($a, $b) { 1 }; 1 + 2 * 3")
		#expect(shown == "(infix + (int 1) (infix * (int 2) (int 3)))")
	}

	@Test("a new infix operator binds like + and leans left", arguments: [
		TreeCase("sub infix:<+++>($a, $b) { 1 }; 1 +++ 2 * 3", "(infix +++ (int 1) (infix * (int 2) (int 3)))"),
		TreeCase("sub infix:<+++>($a, $b) { 1 }; 1 * 2 +++ 3", "(infix +++ (infix * (int 1) (int 2)) (int 3))"),
		TreeCase("sub infix:<+++>($a, $b) { 1 }; 1 +++ 2 +++ 3", "(infix +++ (infix +++ (int 1) (int 2)) (int 3))"),
		TreeCase("sub infix:<+++>($a, $b) { 1 }; 1 +++ 2 + 3", "(infix + (infix +++ (int 1) (int 2)) (int 3))"),
	])
	func newInfix(_ testCase: TreeCase) throws {
		#expect(try lastTree(testCase.code) == testCase.tree, "parsing \(testCase.code)")
	}

	@Test("a new prefix operator binds like the prefix minus, a new postfix like ++", arguments: [
		TreeCase("sub prefix:<¬>($x) { 1 }; ¬ $x", "(prefix ¬ (var $x))"),
		TreeCase("sub prefix:<¬>($x) { 1 }; ¬ $x + 1", "(infix + (prefix ¬ (var $x)) (int 1))"),
		TreeCase("sub postfix:<‼>($x) { 1 }; $x‼", "(postfix ‼ (var $x))"),
		TreeCase("sub postfix:<‼>($x) { 1 }; $x‼ + 1", "(infix + (postfix ‼ (var $x)) (int 1))"),
	])
	func newUnary(_ testCase: TreeCase) throws {
		#expect(try lastTree(testCase.code) == testCase.tree, "parsing \(testCase.code)")
	}

	@Test("the traits tighter, looser, equiv and assoc set the precedence and associativity", arguments: [
		TreeCase(
			"sub infix:<⊕>($a, $b) is tighter(&infix:<+>) { 1 }; 1 + 2 ⊕ 3", "(infix + (int 1) (infix ⊕ (int 2) (int 3)))"),
		TreeCase(
			"sub infix:<⊕>($a, $b) is tighter(&infix:<+>) { 1 }; 1 ⊕ 2 + 3", "(infix + (infix ⊕ (int 1) (int 2)) (int 3))"),
		TreeCase(
			"sub infix:<⨂>($a, $b) is looser(&infix:<+>) { 1 }; 1 ⨂ 2 + 3", "(infix ⨂ (int 1) (infix + (int 2) (int 3)))"),
		TreeCase(
			"sub infix:<⨂>($a, $b) is looser(&infix:<+>) { 1 }; 1 + 2 ⨂ 3", "(infix ⨂ (infix + (int 1) (int 2)) (int 3))"),
		TreeCase(
			"sub infix:<⊗>($a, $b) is equiv(&infix:<+>) { 1 }; 1 ⊗ 2 + 3", "(infix + (infix ⊗ (int 1) (int 2)) (int 3))"),
		TreeCase(
			"sub infix:<⊗>($a, $b) is equiv(&[+]) { 1 }; 1 + 2 ⊗ 3", "(infix ⊗ (infix + (int 1) (int 2)) (int 3))"),
		TreeCase(
			"sub infix:<^^^>($a, $b) is assoc<right> { 1 }; 1 ^^^ 2 ^^^ 3", "(infix ^^^ (int 1) (infix ^^^ (int 2) (int 3)))"),
		TreeCase(
			"sub infix:<^^^>($a, $b) is assoc('right') { 1 }; 1 ^^^ 2 ^^^ 3", "(infix ^^^ (int 1) (infix ^^^ (int 2) (int 3)))"),
		TreeCase(
			"sub infix:<^^^>($a, $b) is assoc<left> { 1 }; 1 ^^^ 2 ^^^ 3", "(infix ^^^ (infix ^^^ (int 1) (int 2)) (int 3))"),
	])
	func traits(_ testCase: TreeCase) throws {
		#expect(try lastTree(testCase.code) == testCase.tree, "parsing \(testCase.code)")
	}

	@Test("a term of the program is a call without arguments, a circumfix a call with the list between the delimiters", arguments: [
		TreeCase("sub term:<zz>() { 1 }; zz", "(call term:<zz>)"),
		TreeCase("sub term:<zz>() { 1 }; zz + 1", "(infix + (call term:<zz>) (int 1))"),
		TreeCase(
			"sub circumfix:<⟦ ⟧>(*@a) { 1 }; ⟦1, 2⟧", "(call circumfix:<⟦ ⟧> (group (list , (int 1) (int 2))))"),
		TreeCase("sub circumfix:<⟦ ⟧>(*@a) { 1 }; ⟦1⟧", "(call circumfix:<⟦ ⟧> (group (int 1)))"),
		TreeCase("sub circumfix:<⟦ ⟧>(*@a) { 1 }; ⟦⟧", "(call circumfix:<⟦ ⟧> (group))"),
	])
	func termsAndCircumfixes(_ testCase: TreeCase) throws {
		#expect(try lastTree(testCase.code) == testCase.tree, "parsing \(testCase.code)")
	}

	@Test("a declared postcircumfix is a call of its routine with the operand and the inside", arguments: [
		"sub postcircumfix:<⌊ ⌋>($a, $b) { 1 }; $a⌊1⌋",
		"sub postcircumfix:<⌊ ⌋>($a, $b) { 1 }; 1⌊1⌋",
		"sub postcircumfix:<⌊ ⌋>($a, $b) { 1 }; $a⌊1, 2⌋",
		"sub postcircumfix:<⌊ ⌋>($a, $b) { 1 }; $a⌊⌋",
	])
	func postcircumfix(code: String) throws {
		let shown = try lastTree(code)
		#expect(shown.contains("postcircumfix:<⌊ ⌋>"), "parsing \(code): \(shown)")
	}

	@Test("a standard postcircumfix may be declared again")
	func standardPostcircumfix() throws {
		let shown = try tree("sub postcircumfix:<[ ]>($a, $b) { 1 }", declared: syntaxVariables)
		#expect(shown.contains("postcircumfix:<[ ]>"), "\(shown)")
	}

	@Test("an operator declared in a block is used inside that block")
	func inBlock() throws {
		let shown = try lastTree("{ sub infix:<+++>($a, $b) { 1 }; 1 +++ 2 }")
		#expect(shown.contains("(infix +++ (int 1) (int 2))"), "\(shown)")
	}
}

// MARK: - Reduction

@Suite("Parser: the reduction metaoperator")
struct ReductionParserTests {
	@Test("a reduction is a call of the routine that makes the reducer, with the list", arguments: [
		TreeCase("[+] 1, 2, 3", "(invoke (call METAOP_REDUCE_LEFT (var &infix:<+>)) (int 1) (int 2) (int 3))"),
		TreeCase("[+](1, 2)", "(invoke (call METAOP_REDUCE_LEFT (var &infix:<+>)) (int 1) (int 2))"),
		TreeCase("([+])", "(group (invoke (call METAOP_REDUCE_LEFT (var &infix:<+>))))"),
		TreeCase("[**] 2, 3", "(invoke (call METAOP_REDUCE_RIGHT (var &infix:<**>)) (int 2) (int 3))"),
		TreeCase("[<] 1, 2", "(invoke (call METAOP_REDUCE_CHAIN (var &infix:«<»)) (int 1) (int 2))"),
		TreeCase("[~] @a", "(invoke (call METAOP_REDUCE_LEFT (var &infix:<~>)) (var @a))"),
		TreeCase("[Z] @a, @a", "(invoke (call METAOP_REDUCE_LISTINFIX (var &infix:<Z>)) (var @a) (var @a))"),
	])
	func plain(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a backslash passes True for the triangle, an exclamation mark wraps the routine of the operator", arguments: [
		TreeCase("[\\+] 1, 2", "(invoke (call METAOP_REDUCE_LEFT (var &infix:<+>) (name True)) (int 1) (int 2))"),
		TreeCase(
			"[!==] 1, 2",
			"(invoke (call METAOP_REDUCE_CHAIN (call METAOP_NEGATE (var &infix:<==>))) (int 1) (int 2))"),
		TreeCase(
			"[\\!==] 1, 2",
			"(invoke (call METAOP_REDUCE_CHAIN (call METAOP_NEGATE (var &infix:<==>)) (name True)) (int 1) (int 2))"),
	])
	func triangleAndNegation(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the reduction takes the list up to the loose list prefix, not the whole statement", arguments: [
		TreeCase("say [+] 1, 2", "(call say (invoke (call METAOP_REDUCE_LEFT (var &infix:<+>)) (int 1) (int 2)))"),
		TreeCase(
			"my $c = [+] 1, 2",
			"(my $c (= (invoke (call METAOP_REDUCE_LEFT (var &infix:<+>)) (int 1) (int 2))))"),
	])
	func extent(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an operator that no list can be reduced with is refused with its reason", arguments: [
		("[cmp] 1, 2", "cmp", "diffy and not chaining"),
		("[<=>] 1, 2", "<=>", "diffy and not chaining"),
	])
	func refused(code: String, symbol: String, reason: String) {
		let rejected = failure(of: code)
		guard case .cannotMeta(_, let operatorSymbol, _, let reportedReason)? = rejected?.primary.kind else {
			Issue.record("expected cannotMeta for \(code), got \(String(describing: rejected?.primary.kind))")
			return
		}
		#expect(operatorSymbol == symbol, "parsing \(code)")
		#expect(reportedReason == reason, "parsing \(code)")
		#expect(rejected?.typeName == "X::Syntax::CannotMeta", "parsing \(code)")
	}

	@Test("a negated operator that is no comparison is refused")
	func negatedRefused() {
		#expect(failure(of: "[!+] 1, 2")?.typeName == "X::Syntax::CannotMeta")
	}

	@Test("an assignment cannot be reduced with yet", arguments: ["[=] 1, 2", "[:=] 1, 2"])
	func assignmentNotYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("brackets that hold no operator still compose an array", arguments: [
		TreeCase("[1, 2]", "(array (list , (int 1) (int 2)))"),
		TreeCase("[$a]", "(array (var $a))"),
	])
	func arrays(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - A pair after the operands

@Suite("Parser: a pair after an operand")
struct OperandAdverbParserTests {
	@Test("a pair after a call is one more argument by name of that call", arguments: [
		TreeCase("f(\"b\"):x(\"a\")", "(call f (str \"b\") (named x (group (str \"a\"))))"),
		TreeCase("f(:x):y", "(call f (named x (name True)) (named y (name True)))"),
		TreeCase("f(1):!y", "(call f (int 1) (named y (name False)))"),
	])
	func onCalls(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a pair after an operation turns the operator into a call of its routine", arguments: [
		TreeCase("$a + $b :x", "(call infix:<+> (var $a) (var $b) (named x (name True)))"),
		TreeCase("$a + $b :x(1)", "(call infix:<+> (var $a) (var $b) (named x (group (int 1))))"),
	])
	func onOperators(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a pair after a subscript is one more adverb of the subscript", arguments: [
		TreeCase("@a[0,1]:k", "(index (var @a) (list , (int 0) (int 1)) (adverb k (name True)))"),
		TreeCase("@a[0,1]:!k", "(index (var @a) (list , (int 0) (int 1)) (adverb k (name False)))"),
		TreeCase("%h<a b>:kv", #"(key (var %h) (words "a" "b") (adverb kv (name True)))"#),
		TreeCase("%h<a>:p", #"(key (var %h) (words "a") (adverb p (name True)))"#),
		TreeCase("%h<a>:v", #"(key (var %h) (words "a") (adverb v (name True)))"#),
		TreeCase("%h<a>:delete:kv", #"(key (var %h) (words "a") (adverb delete (name True)) (adverb kv (name True)))"#),
		TreeCase("%h<a>:exists(False)", #"(key (var %h) (words "a") (adverb exists (group (name False))))"#),
		TreeCase("@a[1]:exists($x)", "(index (var @a) (int 1) (adverb exists (group (var $x))))"),
	])
	func onSubscripts(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a pair after something that takes no pair is an error")
	func refused() {
		let rejected = failure(of: "$a :x")
		#expect(rejected?.typeName == "X::Syntax::Adverb")
	}
}

// MARK: - Hashes with typed keys, source positions, contextualizers

@Suite("Parser: object hashes, source positions and sigils in front of a variable")
struct ObjectHashParserTests {
	@Test("braces with a colon in front are a hash that keeps the objects of its keys", arguments: [
		TreeCase(":{ 1 => 2 }", "(object-hash (infix => (int 1) (int 2)))"),
		TreeCase(":{1 => 2, 3 => 4}", "(object-hash (list , (infix => (int 1) (int 2)) (infix => (int 3) (int 4))))"),
		TreeCase(":{ 'a' => 1 }", #"(object-hash (infix => (str "a") (int 1)))"#),
		TreeCase(":{}", "(object-hash)"),
		TreeCase("my $h = :{ 1 => 2 }", "(my $h (= (object-hash (infix => (int 1) (int 2)))))"),
		TreeCase(":{ 1 => 2 }{1}", "(key (object-hash (infix => (int 1) (int 2))) (int 1))"),
	])
	func literals(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("braces with a colon that would be a block are an error")
	func notAHash() {
		let rejected = failure(of: ":{ 1 + 2 }")
		// A compile-time error of the language: the class of its exception is the compiler's.
		#expect(rejected?.typeName == "X::Comp::AdHoc")
		#expect(rejected?.primary.message.contains("colon prefix") == true)
	}

	@Test("a hash declared with a type in braces keeps the type of its keys", arguments: [
		TreeCase("my %g{Any}", "(my %g (keys Any))"),
		TreeCase("my %g{Int}", "(my %g (keys Int))"),
		TreeCase("my %g{Any} = 1 => 2", "(my %g (keys Any) (= (infix => (int 1) (int 2))))"),
	])
	func keyType(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the key type is in the traits of the declaration")
	func keyTypeField() throws {
		let expression = try lastExpression("my %g{Any}", declared: [])
		guard case .declaration(let declaration) = expression.kind else {
			Issue.record("not a declaration: \(expression.treeDescription)")
			return
		}
		#expect(declaration.traits.keyType?.text == "Any")
		#expect(!declaration.traits.isEmpty)
	}

	@Test("other shapes in a declaration are not yet implemented", arguments: ["my $g{Any}", "my %g{Any, Int}"])
	func otherShapes(code: String) {
		#expect(failure(of: code, declared: [])?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("$?LINE is the number of the line, $?FILE the name of the source", arguments: [
		TreeCase("$?LINE", "(int 1)"),
		TreeCase("\n\n$?LINE", "(int 3)"),
		TreeCase("1 + $?LINE", "(infix + (int 1) (int 1))"),
		TreeCase("$?FILE", #"(str "-e")"#),
	])
	func sourcePosition(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the file name is the name of the source the parser was given")
	func sourceName() throws {
		let program = try Parser.parse("$?FILE", name: "demo.raku", environment: TestEnvironment())
		#expect(program.treeDescription == #"(str "demo.raku")"#)
	}

	@Test("a sigil in front of a variable applies to that variable alone", arguments: [
		TreeCase("@$x", "(context @ (var $x))"),
		TreeCase("%$x", "(context % (var $x))"),
		TreeCase("$@a", "(context $ (var @a))"),
		TreeCase("@$x.elems", "(method elems (context @ (var $x)))"),
		TreeCase("%$x.keys", "(method keys (context % (var $x)))"),
		TreeCase("@$x[1]", "(index (context @ (var $x)) (int 1))"),
		TreeCase("%$x<a>", #"(key (context % (var $x)) (words "a"))"#),
	])
	func contextualizers(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a sigil in front of a variable that is not declared names the variable", arguments: ["@$nope", "%$nope"])
	func undeclared(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$nope"), "parsing \(code)")
	}

	@Test("a reference written with braces after a sigil is obsolete", arguments: [
		"${$x}", "@{$x}", "\"${$x}\"", "\"@{$x}\"",
	])
	func obsoleteReferences(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Obsolete", "parsing \(code)")
	}

	@Test("braces after a sigil that make a hash are no reference", arguments: ["%{ a => 1 }", "${ a => 1 }", "$%h", "%{ :a }"])
	func hashesAfterSigils(code: String) throws {
		_ = try tree(code, declared: syntaxVariables)
	}

	@Test("=~ and !~ with a space are obsolete and name the operator to use", arguments: [
		("$a =~ $b", "=~", "~~"), ("$a !~ $b", "!~", "!~~"),
	])
	func obsoleteMatch(code: String, old: String, replacement: String) {
		let rejected = failure(of: code)
		guard case .obsolete(let writtenOld, let writtenReplacement, _)? = rejected?.primary.kind else {
			Issue.record("expected obsolete for \(code), got \(String(describing: rejected?.primary.kind))")
			return
		}
		#expect(writtenOld.contains(old), "parsing \(code)")
		#expect(writtenReplacement.contains(replacement), "parsing \(code)")
		#expect(rejected?.typeName == "X::Obsolete", "parsing \(code)")
	}

	@Test("=~= and !~~ are operators", arguments: [
		TreeCase("$a =~= $b", "(chain (var $a) =~= (var $b))"),
		TreeCase("$a !~~ $b", "(chain (var $a) !~~ (var $b))"),
	])
	func matchOperators(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}
