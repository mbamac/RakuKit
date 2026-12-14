// Tests of the operator forms of the first operator stage: an operator called
// by the name of its routine, the exponent written in raised digits, the
// operator brackets in the place of an infix, the initializer `.=` in
// declarations and after a variable, a type name with two colons, the
// refusal of a metaoperator, the pair written after the middle of `?? !!` or
// after a literal, and the warning about a literal that nothing reads.
//
// Expected values come from running the language; where the language's
// default front-end differs from what the Roast files require, the parser
// follows the files and the test says so.

import RakuKitSyntax
import Testing

// MARK: - Operators called by name

@Suite("Parser: an operator called by the name of its routine")
struct OperatorCallParserTests {
	static let cases: [TreeCase] = [
		TreeCase("infix:<+>(1, 2)", "(call infix:<+> (int 1) (int 2))"),
		TreeCase("infix:<->(42)", "(call infix:<-> (int 42))"),
		TreeCase("infix:<==>()", "(call infix:<==>)"),
		TreeCase("infix:<=>(1, 2)", "(call infix:<=> (int 1) (int 2))"),
		TreeCase("infix:<and>(1, 2)", "(call infix:<and> (int 1) (int 2))"),
		TreeCase("infix:<%%>(5)", "(call infix:<%%> (int 5))"),
		TreeCase("prefix:<->(5)", "(call prefix:<-> (int 5))"),
		TreeCase("postfix:<++>(1)", "(call postfix:<++> (int 1))"),
		// A symbol with an angle bracket in it is quoted with the French marks.
		TreeCase("infix:«<=>»(1, 2)", "(call infix:«<=>» (int 1) (int 2))"),
		// Without parentheses the arguments follow after a space, as for any routine.
		TreeCase("infix:<+> 1, 2", "(call infix:<+> (int 1) (int 2))"),
		TreeCase("1 + infix:<*>(2, 3)", "(infix + (int 1) (call infix:<*> (int 2) (int 3)))"),
	]

	@Test("the call is a call of the routine behind the operator", arguments: OperatorCallParserTests.cases)
	func calls(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("another spelling of a standard operator names the same routine", arguments: [
		TreeCase("infix:<\u{2212}>(42)", "(call infix:<-> (int 42))"),
		TreeCase("infix:<\u{2212}>(10, 4)", "(call infix:<-> (int 10) (int 4))"),
	])
	func aliases(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - Operator brackets

@Suite("Parser: an operator in square brackets in the place of an infix")
struct OperatorBracketParserTests {
	@Test("the bracketed operator is that operator with its precedence", arguments: [
		TreeCase("$a [+] 1", "(infix + (var $a) (int 1))"),
		TreeCase("2 [*] 3 [+] 4", "(infix + (infix * (int 2) (int 3)) (int 4))"),
		TreeCase("1 [+] 2 [*] 3", "(infix + (int 1) (infix * (int 2) (int 3)))"),
		TreeCase("$a [[+]] 1", "(infix + (var $a) (int 1))"),
		TreeCase("$a [+]= 1", "(op= + (var $a) (int 1))"),
	])
	func brackets(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a routine in the brackets is a call of it with the two operands, binding like +", arguments: [
		TreeCase("$a [&f] 1", "(call f (var $a) (int 1))"),
		TreeCase("$a [&f] $b [&f] 1", "(call f (call f (var $a) (var $b)) (int 1))"),
		TreeCase("1 [&f] 2 * 3", "(call f (int 1) (infix * (int 2) (int 3)))"),
		TreeCase("1 + 2 [&f] 3", "(call f (infix + (int 1) (int 2)) (int 3))"),
		TreeCase("$a [&Foo::bar] 1", "(call Foo::bar (var $a) (int 1))"),
	])
	func routineInBrackets(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - Raised exponent

@Suite("Parser: the exponent written in raised digits")
struct RaisedExponentParserTests {
	static let cases: [TreeCase] = [
		TreeCase("2²", "(infix ** (int 2) (int 2))"),
		TreeCase("2¹⁰", "(infix ** (int 2) (int 10))"),
		TreeCase("2²³", "(infix ** (int 2) (int 23))"),
		// Leading zeros do not count.
		TreeCase("2⁰⁰²", "(infix ** (int 2) (int 2))"),
		TreeCase("2⁺³", "(infix ** (int 2) (int 3))"),
		TreeCase("2⁻²", "(infix ** (int 2) (prefix - (int 2)))"),
		TreeCase("2¯²", "(infix ** (int 2) (prefix - (int 2)))"),
		TreeCase("$a²", "(infix ** (var $a) (int 2))"),
		TreeCase("$a²²", "(infix ** (var $a) (int 22))"),
		// The power binds tighter than the operators around it, and the minus in front takes the whole power.
		TreeCase("1 + 2³", "(infix + (int 1) (infix ** (int 2) (int 3)))"),
		TreeCase("2³ * 2", "(infix * (infix ** (int 2) (int 3)) (int 2))"),
		TreeCase("-2²", "(prefix - (infix ** (int 2) (int 2)))"),
		// A written ** after raised digits groups from the right: the files require 2²**3 to be 256.
		TreeCase("2²**3", "(infix ** (int 2) (infix ** (int 2) (int 3)))"),
		// An increment in front binds tighter than the power.
		TreeCase("++$a²", "(infix ** (prefix ++ (var $a)) (int 2))"),
		// What follows the digits applies to the power.
		TreeCase("2².abs", "(method abs (infix ** (int 2) (int 2)))"),
	]

	@Test("the digits are a power: ** with the number they spell on its right", arguments: RaisedExponentParserTests.cases)
	func exponents(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("raised digits with a space in front are no exponent")
	func spaced() {
		#expect(failure(of: "2 ²") != nil)
	}
}

// MARK: - The minus sign U+2212

@Suite("Parser: the minus sign U+2212 in a literal parameter")
struct MinusSignParserTests {
	@Test("a literal parameter with the typographic minus is the same as with the hyphen")
	func parameter() throws {
		let hyphen = try tree("multi f(-1) { }")
		let minus = try tree("multi f(\u{2212}1) { }")
		#expect(minus == hyphen)
		#expect(minus == "(multi sub f (sig (param Int literal (where (prefix - (int 1))))) (block))")
	}
}

// MARK: - The initializer .=

@Suite("Parser: the initializer .= of a declaration")
struct TypeMethodInitializerParserTests {
	@Test("the method is called on the type of the declaration", arguments: [
		TreeCase("my Int $x .= new", "(my Int $x (= (method new (type Int))))"),
		TreeCase("my Pair $p .= new(1, 2)", "(my Pair $p (= (method new (type Pair) (int 1) (int 2))))"),
		// Without a type the variable is called on Any.
		TreeCase("my $x .= new", "(my $x (= (method new (type Any))))"),
		// A pair after the call is an argument by name.
		TreeCase("my Int $x .= new :flag", "(my Int $x (= (method new (type Int) (named flag (name True)))))"),
	])
	func variables(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("a name without a sigil and a constant call the method on its type, or on Mu without one", arguments: [
		TreeCase("my \\x .= new", "(my \\x (= (method new (type Mu))))"),
		TreeCase("my Int \\x .= new", "(my Int \\x (= (method new (type Int))))"),
		TreeCase("constant C .= new", "(constant \\C (= (method new (type Mu))))"),
	])
	func terms(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("the declared variable is known to the environment as with =")
	func declares() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("my Int $x .= new", environment: environment)
		#expect(environment.declarationLog == ["my $x"])
	}

	@Test("an array or hash declaration with .= is not yet implemented", arguments: ["my @y .= new", "my %y .= new"])
	func notYetImplemented(code: String) {
		#expect(failure(of: code, declared: [])?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a pair after the call of the assignment of a variable is an argument by name")
	func assignmentWithPair() throws {
		try expectParsed(TreeCase("$x .= new :flag", "(method= new (var $x) (named flag (name True)))"))
	}
}

@Suite("Parser: the assignment of a method with a quoted name")
struct QuotedMethodAssignmentParserTests {
	@Test("the quoted name makes the assignment of a call by name on the variable", arguments: [
		TreeCase(#"$x .= "foo"(1)"#, #"(assign item (var $x) (method-named (str "foo") (var $x) (int 1)))"#),
		TreeCase(#"$x.="foo"()"#, #"(assign item (var $x) (method-named (str "foo") (var $x)))"#),
		TreeCase("$x .= 'foo'(1)", #"(assign item (var $x) (method-named (str "foo") (var $x) (int 1)))"#),
	])
	func forms(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a quoted name without parentheses is refused with the advice for strings")
	func withoutParentheses() {
		let rejected = failure(of: #"$x .= "foo""#)
		#expect(
			rejected?.primary.message
				== "Quoted method name requires parenthesized arguments. If you meant to concatenate two strings, use '~'.")
	}
}

// MARK: - Type names and lists of variables

@Suite("Parser: a type name with two colons and a star in a list of variables")
struct TypeNameAndStarParserTests {
	@Test("two colons in front of the name of a declared type make the type a term")
	func declaredType() throws {
		let text = try tree("class A { }; ::A", declared: [])
		#expect(text.hasSuffix("(type A)"), "\(text)")
	}

	@Test("two colons in front of a name that no type carries are not yet implemented")
	func unknownType() {
		#expect(failure(of: "::Zzz", declared: [])?.typeName == "X::NYI")
	}

	@Test("a star before an array in a list of variables is left out like the sigil alone")
	func starInList() throws {
		let star = try tree("my ($a, *@) = 1, 2", declared: [])
		let plain = try tree("my ($a, @) = 1, 2", declared: [])
		#expect(star == plain)
	}
}

// MARK: - Metaoperators that an operator can never take

@Suite("Parser: a metaoperator the operator refuses")
struct CannotMetaParserTests {
	@Test("an operator that gives no truth value cannot be negated", arguments: [
		("3 !+ 4", "+"), ("9 !% 0", "%"),
	])
	func notIffy(code: String, symbol: String) {
		let rejected = failure(of: code)
		guard case .cannotMeta(let meta, let operatorSymbol, _, let reason)? = rejected?.primary.kind else {
			Issue.record("expected cannotMeta for \(code), got \(String(describing: rejected?.primary.kind))")
			return
		}
		#expect(meta == "negate", "parsing \(code)")
		#expect(operatorSymbol == symbol, "parsing \(code)")
		#expect(reason == "not iffy enough", "parsing \(code)")
		#expect(rejected?.typeName == "X::Syntax::CannotMeta", "parsing \(code)")
	}

	@Test("an operator with syntax of its own takes no reversing, sequencing, crossing or zipping", arguments: [
		("1 R?? 2 !! 3", "reverse the args of"), ("1 S?? 2 !! 3", "sequence the args of"),
		("1 X?? 2 !! 3", "cross with"), ("1 Z?? 2 !! 3", "zip with"),
	])
	func tooFiddly(code: String, meta: String) {
		let rejected = failure(of: code)
		guard case .cannotMeta(let reportedMeta, let symbol, _, let reason)? = rejected?.primary.kind else {
			Issue.record("expected cannotMeta for \(code), got \(String(describing: rejected?.primary.kind))")
			return
		}
		#expect(reportedMeta == meta, "parsing \(code)")
		#expect(symbol == "??", "parsing \(code)")
		#expect(reason == "too fiddly", "parsing \(code)")
		let operatorField = rejected?.primary.exceptionFields.first { $0.name == "operator" }
		#expect(operatorField?.value == .string("??"), "parsing \(code)")
	}

	@Test("binding and the method assignment take no crossing or reversing", arguments: [
		("$a X:= 2", "cross with", ":="), ("$a R:= 2", "reverse the args of", ":="),
		("$a R.= abs", "reverse the args of", ".="), ("$a X.= abs", "cross with", ".="),
	])
	func fiddlyAssignments(code: String, meta: String, symbol: String) {
		let rejected = failure(of: code)
		guard case .cannotMeta(let reportedMeta, let operatorSymbol, _, let reason)? = rejected?.primary.kind else {
			Issue.record("expected cannotMeta for \(code), got \(String(describing: rejected?.primary.kind))")
			return
		}
		#expect(reportedMeta == meta, "parsing \(code)")
		#expect(operatorSymbol == symbol, "parsing \(code)")
		#expect(reason == "too fiddly", "parsing \(code)")
		#expect(rejected?.typeName == "X::Syntax::CannotMeta", "parsing \(code)")
	}

	@Test("an operator that can be negated is the routine of its negation", arguments: [
		TreeCase("1 !eq 2", "(invoke (call METAOP_NEGATE (var &infix:<eq>)) (int 1) (int 2))"),
		TreeCase("9 !%% 0", "(invoke (call METAOP_NEGATE (var &infix:<%%>)) (int 9) (int 0))"),
		TreeCase("1 !== 2", "(invoke (call METAOP_NEGATE (var &infix:<==>)) (int 1) (int 2))"),
	])
	func negated(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("min and max do not mix without parentheses")
	func minAndMax() {
		let rejected = failure(of: "1 min 2 max 3")
		#expect(rejected?.primary.kind == .nonListAssociative(left: "min", right: "max"))
	}

	@Test("the same list operator chains")
	func minChain() throws {
		_ = try parsedStatements("1 min 2 min 3")
	}
}

// MARK: - A pair in the second part of ?? !!

@Suite("Parser: the pair after the middle of the conditional operator and after a literal")
struct ConditionalAdverbParserTests {
	@Test("a pair written with a colon in the middle is too loose for it, and the error names the pair", arguments: [
		("1 ?? 3 :foo :: 2", ":foo"), ("1 ?? 3 :foo !! 2", ":foo"), ("1 ?? 3 :foo(5) !! 2", ":foo(5)"),
		("1 ?? 3 :5foo !! 2", ":5foo"), ("1 ?? 3 := 4 !! 2", ":="),
	])
	func tooLoose(code: String, operatorText: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .conditionalPrecedenceTooLoose(symbol: operatorText), "parsing \(code)")
		#expect(rejected?.typeName == "X::Syntax::ConditionalOperator::PrecedenceTooLoose", "parsing \(code)")
		let field = rejected?.primary.exceptionFields.first { $0.name == "operator" }
		#expect(field?.value == .string(operatorText), "parsing \(code)")
	}

	@Test("the adverb of a subscript is too loose in the middle too")
	func subscriptAdverb() {
		let rejected = failure(of: "my @z = @y ?? @x[@y] :v !! @x", declared: ["@x", "@y"])
		#expect(rejected?.primary.kind == .conditionalPrecedenceTooLoose(symbol: ":v"))
		let spaced = failure(of: "@y ?? @x[@y]:v !! @x", declared: ["@x", "@y"])
		#expect(spaced?.primary.kind == .conditionalPrecedenceTooLoose(symbol: ":v"))
	}

	@Test("a colon that starts no pair is a wrong second part", arguments: [("1 ?? 3 :!foo !! 2", ":")])
	func secondPartInvalid(code: String, written: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .conditionalSecondPartInvalid(secondPart: written), "parsing \(code)")
	}

	@Test("a pair stuck to a term in the middle is too loose, and the error names the pair", arguments: [
		("1 ?? 3:foo !! 2", ":foo"), ("1 ?? %h<a>:exists !! 2", ":exists"), ("1 ?? @x[0]:v !! 2", ":v"),
	])
	func stuckPair(code: String, operatorText: String) {
		let rejected = failure(of: code, declared: ["@x", "%h"])
		#expect(rejected?.primary.kind == .conditionalPrecedenceTooLoose(symbol: operatorText), "parsing \(code)")
		#expect(rejected?.typeName == "X::Syntax::ConditionalOperator::PrecedenceTooLoose", "parsing \(code)")
	}

	@Test("a negated pair stuck to a subscript is a wrong second part")
	func stuckNegatedPair() {
		let rejected = failure(of: "1 ?? @x[0]:!v !! 2", declared: ["@x"])
		#expect(rejected?.primary.kind == .conditionalSecondPartInvalid(secondPart: ":"))
		#expect(rejected?.typeName == "X::Syntax::ConditionalOperator::SecondPartInvalid")
	}

	@Test("the pair in parentheses is a term of its own and works")
	func parenthesized() throws {
		_ = try parsedStatements("@y ?? (@x[@y] :v) !! @x", declared: ["@x", "@y"])
		_ = try parsedStatements("@y ?? (@x[1] :exists) !! @x", declared: ["@x", "@y"])
	}

	@Test("a pair after a lone literal is an adverb of nothing, and the error says what was adverbed", arguments: [
		("1 ?? (3 :foo) !! 2", "3"), ("(3 :foo)", "3"), ("3 :foo", "3"), ("('a' :foo)", "'a'"), ("(1.5 :foo)", "1.5"),
	])
	func adverbOfLiteral(code: String, what: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Syntax::Adverb", "parsing \(code)")
		#expect(rejected?.primary.message == "You can't adverb \(what)", "parsing \(code)")
		let field = rejected?.primary.exceptionFields.first { $0.name == "what" }
		#expect(field?.value == .string(what), "parsing \(code)")
	}
}

// MARK: - The middle of ?? !! that swallowed the !!, and a missing !!

@Suite("Parser: the second part of the conditional operator")
struct ConditionalSecondPartParserTests {
	@Test("a !! taken into the middle is gobbled, and the error says so", arguments: [
		"sub f { 2 }; 1 ?? f !! 3", "1 ?? \"a !! b\"", "1 ?? 5 # !!",
	])
	func gobbled(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Syntax::ConditionalOperator::SecondPartGobbled", "parsing \(code.debugDescription)")
		#expect(rejected?.primary.message == "Your !! was gobbled by the expression in the middle; please parenthesize", "parsing \(code.debugDescription)")
	}

	@Test("a call with parentheses keeps its arguments and leaves the !! alone")
	func parenthesizedCall() throws {
		_ = try parsedStatements("sub f { 2 }; 1 ?? f() !! 3")
	}

	@Test("a conditional operator with no second part is confused")
	func missingSecondPart() {
		let rejected = failure(of: "1 ?? 2")
		#expect(rejected?.typeName == "X::Syntax::Confused")
		#expect(rejected?.primary.message.contains("Found ?? but no !!") == true, "\(String(describing: rejected?.primary.message))")
	}
}

// MARK: - Literals that nothing reads

@Suite("Parser: the warning about a literal operand whose value nothing reads")
struct UselessUseParserTests {
	private func messages(of code: String, sinksFinalStatement: Bool = false) throws -> [String] {
		var parser = Parser(source: Source(code), environment: TestEnvironment(declared: commonVariables))
		parser.sinksFinalStatement = sinksFinalStatement
		_ = try parser.parseProgram()
		return parser.worries.map { $0.message }
	}

	@Test("the last operand of a short-circuit operator in a statement that another follows is reported", arguments: [
		("1 or 2; 3", "Useless use of constant integer 2 in sink context"),
		("1 and 2; 3", "Useless use of constant integer 2 in sink context"),
		("1 || 2; 3", "Useless use of constant integer 2 in sink context"),
		("1 && 2; 3", "Useless use of constant integer 2 in sink context"),
		("$a // 2; 3", "Useless use of constant integer 2 in sink context"),
		("$a orelse 2; 3", "Useless use of constant integer 2 in sink context"),
		("$a andthen 2; 3", "Useless use of constant integer 2 in sink context"),
		("1 or 2.5; 3", "Useless use of constant value 2.5 in sink context"),
		("1 or 2e0; 3", "Useless use of constant floating-point number 2e0 in sink context"),
		("1 or 'b♥ar'; 3", "Useless use of constant string 'b♥ar' in sink context"),
	])
	func reported(code: String, message: String) throws {
		#expect(try messages(of: code) == [message], "parsing \(code)")
	}

	@Test("a program of one statement says nothing unless the host says nothing reads its value")
	func finalStatement() throws {
		#expect(try messages(of: "1 or 2").isEmpty)
		#expect(try messages(of: "1 or 2", sinksFinalStatement: true) == ["Useless use of constant integer 2 in sink context"])
	}

	@Test("xor reports every operand but the first")
	func xorOperands() throws {
		#expect(
			try messages(of: "uc 'f♥oo' xor 'b♥ar'", sinksFinalStatement: true)
				== ["Useless use of constant string 'b♥ar' in sink context"])
		#expect(
			try messages(of: "uc 'f♥oo' xor 'b♥ar' xor 'b♥er' xor 'b♥az'", sinksFinalStatement: true) == [
				"Useless use of constant string 'b♥ar' in sink context",
				"Useless use of constant string 'b♥er' in sink context",
				"Useless use of constant string 'b♥az' in sink context",
			])
	}

	@Test("an operand that is a call or in parentheses is wanted and is not reported")
	func wantedOperands() throws {
		#expect(
			try messages(of: "uc 'f♥oo' xor 'b♥ar'.uc xor 'b♥er'.uc xor 'b♥az'", sinksFinalStatement: true)
				== ["Useless use of constant string 'b♥az' in sink context"])
		#expect(
			try messages(of: "1 xor (2) xor 3.5 xor 1e0; 1") == [
				"Useless use of constant value 3.5 in sink context",
				"Useless use of constant floating-point number 1e0 in sink context",
			])
	}

	@Test("a statement in a block that another follows is reported, the last one of the block is not")
	func inBlock() throws {
		#expect(try messages(of: "sub f { 4 or 5; 6 }") == ["Useless use of constant integer 5 in sink context"])
		#expect(try messages(of: "sub f { 4 or 5 }").isEmpty)
	}

	@Test("the statements between parentheses or brackets give their last value and are not looked at")
	func inParenthesesAndBrackets() throws {
		#expect(try messages(of: "(1 xor 2; 3); 4", sinksFinalStatement: true).isEmpty)
		#expect(try messages(of: "[1 xor 2; 3]; 4", sinksFinalStatement: true).isEmpty)
	}

	@Test("the exclusive or of two values reports nothing for a plain operand that is no literal")
	func notLiterals() throws {
		#expect(try messages(of: "$a or $b; 3").isEmpty)
		#expect(try messages(of: "$a ^^ 2; 3").isEmpty)
	}
}
