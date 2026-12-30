// Tests of the parser: precedence and associativity, strings and
// interpolation, statements, declarations and typed errors. Trees are
// compared through their text form; which operand belongs to which operator
// is fixed by the language's precedence rules, the notation is the tree
// description's own.

import RakuKitSyntax
import Testing

/// A piece of code and the tree it must parse to.
struct TreeCase: Sendable, CustomTestStringConvertible {
	let code: String
	let tree: String

	init(_ code: String, _ tree: String) {
		self.code = code
		self.tree = tree
	}

	var testDescription: String {
		return code
	}
}

private func expectTree(_ testCase: TreeCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let actual = try tree(testCase.code)
	#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)", sourceLocation: sourceLocation)
}

// MARK: - Precedence

@Suite("Parser: precedence examples")
struct PrecedenceExampleTests {
	static let cases: [TreeCase] = [
		TreeCase("5 +< 1 + 1", "(infix + (infix +< (int 5) (int 1)) (int 1))"),
		TreeCase("my $a = 0 or 5", "(infix or (my $a (= (int 0))) (int 5))"),
		TreeCase("(1 xor 1)", "(group (list xor (int 1) (int 1)))"),
		TreeCase("1 < 2 < 2", "(chain (int 1) < (int 2) < (int 2))"),
		TreeCase("-2 ** 2", "(prefix - (infix ** (int 2) (int 2)))"),
		TreeCase("0_0_1_4", "(int 14)"),
	]

	@Test("the examples that show the precedence rules parse as the language groups them", arguments: PrecedenceExampleTests.cases)
	func examples(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("an integer written with underscores has no leading-zero warning")
	func underscoreZeroHasNoWarning() throws {
		var parser = Parser(source: Source("0_0_1_4"), environment: TestEnvironment())
		_ = try parser.parseProgram()
		#expect(parser.worries.isEmpty)
	}

	@Test("a decimal integer with a leading zero parses with a warning")
	func leadingZeroWarns() throws {
		var parser = Parser(source: Source("010"), environment: TestEnvironment())
		let program = try parser.parseProgram()
		#expect(program.treeDescription == "(int 10)")
		#expect(parser.worries.map { $0.kind } == [.leadingZero(value: "10")])
		#expect(parser.worries.first?.typeName == "X::Worry::P5::LeadingZero")
	}
}

@Suite("Parser: operators of different precedence")
struct PrecedenceTests {
	static let unaryAndPowerCases: [TreeCase] = [
		TreeCase("-2 ** -2", "(prefix - (infix ** (int 2) (prefix - (int 2))))"),
		TreeCase("2 ** -1", "(infix ** (int 2) (prefix - (int 1)))"),
		TreeCase("2**3**2", "(infix ** (int 2) (infix ** (int 3) (int 2)))"),
		TreeCase("2 ** 3 * 4", "(infix * (infix ** (int 2) (int 3)) (int 4))"),
		TreeCase("++$x ** 2", "(infix ** (prefix ++ (var $x)) (int 2))"),
		TreeCase("~2**4", "(prefix ~ (infix ** (int 2) (int 4)))"),
		TreeCase("-(-13)", "(prefix - (group (prefix - (int 13))))"),
		TreeCase("1 - -1", "(infix - (int 1) (prefix - (int 1)))"),
		TreeCase("+^1 +& 7", "(infix +& (prefix +^ (int 1)) (int 7))"),
		TreeCase("--$x ** 2", "(infix ** (prefix -- (var $x)) (int 2))"),
	]

	static let notAndComparisonCases: [TreeCase] = [
		TreeCase("!1 == 0", "(chain (prefix ! (int 1)) == (int 0))"),
		TreeCase("!0 * 2 == 2", "(chain (infix * (prefix ! (int 0)) (int 2)) == (int 2))"),
		TreeCase("(not 0 == 1)", "(group (prefix not (chain (int 0) == (int 1))))"),
		TreeCase("(not 0, 0)", "(group (list , (prefix not (int 0)) (int 0)))"),
		TreeCase("not(0) + 1 == 2", "(chain (infix + (call not (int 0)) (int 1)) == (int 2))"),
		TreeCase("so $x = 42", "(prefix so (assign item (var $x) (int 42)))"),
	]

	static let concatenationAndAdditionCases: [TreeCase] = [
		TreeCase("~1 + 2", "(infix + (prefix ~ (int 1)) (int 2))"),
		TreeCase("1 ~ 2 + 3", "(infix ~ (int 1) (infix + (int 2) (int 3)))"),
		TreeCase("1 + 2 ~ 3", "(infix ~ (infix + (int 1) (int 2)) (int 3))"),
		TreeCase("1 + 2 * 3 - 4 / 2", "(infix - (infix + (int 1) (infix * (int 2) (int 3))) (infix / (int 4) (int 2)))"),
		TreeCase("1 + 6 ÷ 2", "(infix + (int 1) (infix ÷ (int 6) (int 2)))"),
		TreeCase("1 + 1 ≠ 3", "(chain (infix + (int 1) (int 1)) ≠ (int 3))"),
		TreeCase("1 + 2 < 4", "(chain (infix + (int 1) (int 2)) < (int 4))"),
		TreeCase("1 + 2 .. 5", "(infix .. (infix + (int 1) (int 2)) (int 5))"),
	]

	static let replicationCases: [TreeCase] = [
		TreeCase(#""a" x 2 * 2"#, #"(infix x (str "a") (infix * (int 2) (int 2)))"#),
		TreeCase("2 * 2 x 2", "(infix x (infix * (int 2) (int 2)) (int 2))"),
		TreeCase("1 + 1 x 2", "(infix x (infix + (int 1) (int 1)) (int 2))"),
		TreeCase("1 ~ 2 x 2", "(infix ~ (int 1) (infix x (int 2) (int 2)))"),
		TreeCase("1 xx 2 xx 2", "(infix xx (infix xx (int 1) (int 2)) (int 2))"),
		TreeCase("$x x 3", "(infix x (var $x) (int 3))"),
	]

	static let logicalCases: [TreeCase] = [
		TreeCase("1 && 2 || 3 && 4", "(infix || (infix && (int 1) (int 2)) (infix && (int 3) (int 4)))"),
		TreeCase("1 // 2 // 3", "(infix // (infix // (int 1) (int 2)) (int 3))"),
		TreeCase(
			"5 and 0 xor 0 || 3",
			"(list xor (infix and (int 5) (int 0)) (infix || (int 0) (int 3)))"),
		TreeCase(
			"0 xor 0 ^^ 42 or 1",
			"(infix or (list xor (int 0) (list ^^ (int 0) (int 42))) (int 1))"),
		TreeCase(
			"1 and 0 xor 1 or 0",
			"(infix or (list xor (infix and (int 1) (int 0)) (int 1)) (int 0))"),
		TreeCase(
			"1 and 0 xor 0 || 1",
			"(list xor (infix and (int 1) (int 0)) (infix || (int 0) (int 1)))"),
		TreeCase("1 | 2 & 3", "(list | (int 1) (list & (int 2) (int 3)))"),
	]

	@Test("prefix operators bind tighter than infix, power tighter than prefix", arguments: PrecedenceTests.unaryAndPowerCases)
	func unaryAndPower(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("negation binds tighter than comparison, loose negation looser", arguments: PrecedenceTests.notAndComparisonCases)
	func notAndComparison(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("arithmetic, concatenation and ranges nest by level", arguments: PrecedenceTests.concatenationAndAdditionCases)
	func concatenationAndAddition(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("replication binds looser than addition and tighter than concatenation", arguments: PrecedenceTests.replicationCases)
	func replication(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("logical operators nest by level and the word forms are the loosest", arguments: PrecedenceTests.logicalCases)
	func logical(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("operators of one level group as their associativity says", arguments: [
		TreeCase("1 - 2 - 3", "(infix - (infix - (int 1) (int 2)) (int 3))"),
		TreeCase("1 ~ 2 ~ 3", "(infix ~ (infix ~ (int 1) (int 2)) (int 3))"),
		TreeCase("1 +< 2 +< 1", "(infix +< (infix +< (int 1) (int 2)) (int 1))"),
		TreeCase("1 && 2 && 3", "(infix && (infix && (int 1) (int 2)) (int 3))"),
		TreeCase("2 ** 3 ** 2", "(infix ** (int 2) (infix ** (int 3) (int 2)))"),
		TreeCase("$x = $a = 1", "(assign item (var $x) (assign item (var $a) (int 1)))"),
		TreeCase("1 xor 1 xor 1", "(list xor (int 1) (int 1) (int 1))"),
		TreeCase("1 ^^ 2 ^^ 3", "(list ^^ (int 1) (int 2) (int 3))"),
		TreeCase("1 min 2 min 3", "(list min (int 1) (int 2) (int 3))"),
		TreeCase("1 | 2 | 3", "(list | (int 1) (int 2) (int 3))"),
		TreeCase("1, 2, 3", "(list , (int 1) (int 2) (int 3))"),
	])
	func associativity(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("other spellings keep their symbol in the tree and resolve to the standard operator")
	func aliasesResolve() throws {
		let program = try Parser.parse("1 × 2", environment: TestEnvironment())
		guard case .expression(let expression) = try #require(program.statements.first).kind,
			case .infix(let reference, _, _) = expression.kind
		else {
			Issue.record("expected an infix expression")
			return
		}
		#expect(reference.symbol == "×")
		#expect(reference.canonicalSymbol == "*")
		#expect(reference.routineName == "infix:<*>")
		#expect(reference.category == .infix)
	}
}

// MARK: - Chains

@Suite("Parser: comparison chains")
struct ChainTests {
	@Test("comparisons form chains, even a single one", arguments: [
		TreeCase("1 < 2", "(chain (int 1) < (int 2))"),
		TreeCase("1 < 2 < 3", "(chain (int 1) < (int 2) < (int 3))"),
		TreeCase("1 == 1 == 1", "(chain (int 1) == (int 1) == (int 1))"),
		TreeCase("1 < 3 == 3", "(chain (int 1) < (int 3) == (int 3))"),
		TreeCase("1 < 2 > 1", "(chain (int 1) < (int 2) > (int 1))"),
		TreeCase("1 < 2 == 2 < 3", "(chain (int 1) < (int 2) == (int 2) < (int 3))"),
		TreeCase("1 != 2 != 3", "(chain (int 1) != (int 2) != (int 3))"),
		TreeCase(#""a" lt "b" eq True"#, #"(chain (str "a") lt (str "b") eq (name True))"#),
		TreeCase("(1 < 2) < 3", "(chain (group (chain (int 1) < (int 2))) < (int 3))"),
		TreeCase("1 < (2 < 3)", "(chain (int 1) < (group (chain (int 2) < (int 3))))"),
	])
	func chains(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a chain collects its operators in order")
	func chainStructure() throws {
		let program = try Parser.parse("1 < 2 <= 3 == 3", environment: TestEnvironment())
		guard case .expression(let expression) = try #require(program.statements.first).kind,
			case .chain(let chain) = expression.kind
		else {
			Issue.record("expected a chain")
			return
		}
		#expect(chain.operands.count == 4)
		#expect(chain.operators.map { $0.symbol } == ["<", "<=", "=="])
	}
}

// MARK: - Terms, calls and methods

@Suite("Parser: terms, calls and method calls")
struct TermTests {
	@Test("methods called on literals and on parenthesized expressions", arguments: [
		TreeCase("5.say", "(method say (int 5))"),
		TreeCase("5 .say", "(method say (int 5))"),
		TreeCase("1.5.say", "(method say (rat 1.5))"),
		TreeCase("1e1.say", "(method say (num 1e1))"),
		TreeCase("0x10.say", "(method say (int 16:10))"),
		TreeCase("1.e1", "(method e1 (int 1))"),
		TreeCase("-5.say", "(prefix - (method say (int 5)))"),
		TreeCase("-5.abs", "(prefix - (method abs (int 5)))"),
		TreeCase("- 5.abs", "(prefix - (method abs (int 5)))"),
		TreeCase("(-5).abs", "(method abs (group (prefix - (int 5))))"),
		TreeCase("(2**4-5).say", "(method say (group (infix - (infix ** (int 2) (int 4)) (int 5))))"),
		TreeCase("'x'.say", #"(method say (str "x"))"#),
		TreeCase("$x.say", "(method say (var $x))"),
		TreeCase("$x.foo(1, 2)", "(method foo (var $x) (int 1) (int 2))"),
		TreeCase(#""ok".uc.lc"#, #"(method lc (method uc (str "ok")))"#),
	])
	func methodCalls(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a prefix operator and a postfix operator on one term: the tighter one applies first", arguments: [
		TreeCase("$x++", "(postfix ++ (var $x))"),
		TreeCase("$x--", "(postfix -- (var $x))"),
		TreeCase("++$x", "(prefix ++ (var $x))"),
		TreeCase("-$x++", "(prefix - (postfix ++ (var $x)))"),
		TreeCase("!$x++", "(prefix ! (postfix ++ (var $x)))"),
		TreeCase("$x++ + 1", "(infix + (postfix ++ (var $x)) (int 1))"),
		TreeCase("$x-- - 1", "(infix - (postfix -- (var $x)) (int 1))"),
	])
	func prefixAndPostfix(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a routine called without parentheses takes everything tighter than a list operator", arguments: [
		TreeCase("abs -14 + 1", "(call abs (infix + (prefix - (int 14)) (int 1)))"),
		TreeCase("abs -14", "(call abs (prefix - (int 14)))"),
		TreeCase("say 1 + 2, 3", "(call say (infix + (int 1) (int 2)) (int 3))"),
		TreeCase("say 1 or 2", "(infix or (call say (int 1)) (int 2))"),
		TreeCase("say 1 and 2", "(infix and (call say (int 1)) (int 2))"),
		TreeCase("say not 1", "(call say (prefix not (int 1)))"),
		TreeCase("say -(-13)", "(call say (prefix - (group (prefix - (int 13)))))"),
		TreeCase("say 'ok ', 10*say 'ok 9'", #"(call say (str "ok ") (infix * (int 10) (call say (str "ok 9"))))"#),
		TreeCase("say 2**4-4", "(call say (infix - (infix ** (int 2) (int 4)) (int 4)))"),
		TreeCase("say 1 < 2", "(call say (chain (int 1) < (int 2)))"),
	])
	func calls(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a call with parentheses takes its arguments from inside them", arguments: [
		TreeCase("say(1, 2)", "(call say (int 1) (int 2))"),
		TreeCase("say()", "(call say)"),
		TreeCase("abs(-14)", "(call abs (prefix - (int 14)))"),
		TreeCase("say(1) + 1", "(infix + (call say (int 1)) (int 1))"),
	])
	func parenthesizedCalls(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("names are types, values or terms of the operator table", arguments: [
		TreeCase("True", "(name True)"),
		TreeCase("False", "(name False)"),
		TreeCase("Int", "(type Int)"),
		TreeCase("Nil", "(type Nil)"),
		TreeCase("now", "(call now)"),
		TreeCase("1 + now", "(infix + (int 1) (call now))"),
	])
	func names(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("numbers keep their form", arguments: [
		TreeCase("42", "(int 42)"),
		TreeCase("0x1F", "(int 16:1f)"),
		TreeCase("0b101", "(int 2:101)"),
		TreeCase("0o17", "(int 8:17)"),
		TreeCase("1.5", "(rat 1.5)"),
		TreeCase(".5", "(rat 0.5)"),
		TreeCase("1e3", "(num 1e3)"),
		TreeCase("99999999999999999999999", "(int 99999999999999999999999)"),
		TreeCase("1..2", "(infix .. (int 1) (int 2))"),
		TreeCase("1 / 2", "(infix / (int 1) (int 2))"),
	])
	func numbers(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}
}

// MARK: - Conditional operator, assignment, lists

@Suite("Parser: conditional operator, assignment and lists")
struct AssignmentTests {
	@Test("the conditional operator is right associative and looser than logical or", arguments: [
		TreeCase("1 ?? 2 !! 3", "(ternary (int 1) (int 2) (int 3))"),
		TreeCase("0 ?? 2 !! 0 ?? 3 !! 4", "(ternary (int 0) (int 2) (ternary (int 0) (int 3) (int 4)))"),
		TreeCase("1 || 0 ?? 5 !! 6", "(ternary (infix || (int 1) (int 0)) (int 5) (int 6))"),
		TreeCase("1 ?? 2 || 3 !! 4", "(ternary (int 1) (infix || (int 2) (int 3)) (int 4))"),
		TreeCase("$x = 1 ?? 2 !! 3", "(assign item (var $x) (ternary (int 1) (int 2) (int 3)))"),
	])
	func conditional(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a scalar target takes one value, a parenthesized target takes the list", arguments: [
		TreeCase("$x = 1", "(assign item (var $x) (int 1))"),
		TreeCase("$x = 1, 2", "(list , (assign item (var $x) (int 1)) (int 2))"),
		TreeCase("($x) = 1, 2", "(assign list (group (var $x)) (list , (int 1) (int 2)))"),
		TreeCase("($x) = 1", "(assign list (group (var $x)) (int 1))"),
		TreeCase("$x = 1 + 2", "(assign item (var $x) (infix + (int 1) (int 2)))"),
		TreeCase("$x = $a = 1", "(assign item (var $x) (assign item (var $a) (int 1)))"),
	])
	func assignment(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a declaration with a scalar initializer takes one value", arguments: [
		TreeCase("my $s = 1, 2, 3", "(list , (my $s (= (int 1))) (int 2) (int 3))"),
		TreeCase("my $x = not 1, 2", "(list , (my $x (= (prefix not (int 1)))) (int 2))"),
		TreeCase("my $a = 1 + 2", "(my $a (= (infix + (int 1) (int 2))))"),
		TreeCase("my $a = 1 ?? 2 !! 3", "(my $a (= (ternary (int 1) (int 2) (int 3))))"),
		TreeCase("my $a = my $b = 1", "(my $a (= (my $b (= (int 1)))))"),
		TreeCase("my $a = 0 and 5", "(infix and (my $a (= (int 0))) (int 5))"),
	])
	func declarationInitializer(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a list may end with a comma", arguments: [
		TreeCase("1,", "(list , (int 1))"),
		TreeCase("1, 2,", "(list , (int 1) (int 2))"),
		TreeCase("(1,)", "(group (list , (int 1)))"),
		TreeCase("say 1, 2,", "(call say (int 1) (int 2))"),
	])
	func trailingComma(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the kind of an assignment is recorded in the node")
	func assignmentKind() throws {
		let item = try Parser.parse("$x = 1", environment: TestEnvironment(declared: ["$x"]))
		let list = try Parser.parse("($x) = 1", environment: TestEnvironment(declared: ["$x"]))
		func assignment(_ program: Program) -> Assignment? {
			guard let statement = program.statements.first,
				case .expression(let expression) = statement.kind,
				case .assignment(let assignment) = expression.kind
			else {
				return nil
			}
			return assignment
		}
		#expect(assignment(item)?.kind == .item)
		#expect(assignment(list)?.kind == .list)
	}
}

// MARK: - Strings

@Suite("Parser: strings and interpolation")
struct StringTests {
	@Test("single-quoted strings take only two escape sequences", arguments: [
		TreeCase(#"'abc'"#, #"(str "abc")"#),
		TreeCase(#"''"#, #"(str "")"#),
		TreeCase(#"'a\\b'"#, #"(str "a\\b")"#),
		TreeCase(#"'it\'s'"#, #"(str "it's")"#),
		TreeCase(#"'\x31'"#, #"(str "\\x31")"#),
		TreeCase(#"'a\nb'"#, #"(str "a\\nb")"#),
		TreeCase(#"'ok $b'"#, #"(str "ok $b")"#),
		TreeCase(#"'a # b'"#, #"(str "a # b")"#),
		TreeCase(#"'two words'"#, #"(str "two words")"#),
	])
	func singleQuoted(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("double-quoted strings without variables are plain strings", arguments: [
		TreeCase(#""""#, #"(str "")"#),
		TreeCase(#""ok 1""#, #"(str "ok 1")"#),
		TreeCase(#""a # b""#, #"(str "a # b")"#),
		TreeCase(#""a\tb""#, #"(str "a\tb")"#),
		TreeCase(#""a\nb""#, #"(str "a\nb")"#),
		TreeCase(#""\$b""#, #"(str "$b")"#),
		TreeCase(#""\\""#, #"(str "\\")"#),
		TreeCase(#""a\"b""#, #"(str "a\"b")"#),
		TreeCase(#""@a""#, #"(str "@a")"#),
		TreeCase(#""email@a.com""#, #"(str "email@a.com")"#),
		TreeCase(#""%h""#, #"(str "%h")"#),
		TreeCase(#""&say""#, #"(str "&say")"#),
		TreeCase(#""100%""#, #"(str "100%")"#),
	])
	func doubleQuoted(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("escape sequences in double-quoted strings are replaced", arguments: [
		TreeCase(#""\x31\x38""#, #"(str "18")"#),
		TreeCase(#""1\x39""#, #"(str "19")"#),
		TreeCase(#""\x32\o60""#, #"(str "20")"#),
		TreeCase(#""\x023""#, ##"(str "#")"##),
		TreeCase(#""\x[32]2""#, #"(str "22")"#),
		TreeCase(#""2\x[33]""#, #"(str "23")"#),
		TreeCase(#""\o[62,064]""#, #"(str "24")"#),
		TreeCase(#""\x41\x[42, 43]""#, #"(str "ABC")"#),
		TreeCase(
			#""\x023 test multiple escapes in string using diag output: \x31\x32\o63""#,
			##"(str "# test multiple escapes in string using diag output: 123")"##),
	])
	func escapes(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a variable in a string is interpolated up to the end of its name", arguments: [
		TreeCase(#""$x""#, "(interp (var $x))"),
		TreeCase(#""ok $x""#, #"(interp "ok " (var $x))"#),
		TreeCase(#""x $b y""#, #"(interp "x " (var $b) " y")"#),
		TreeCase(#""$a$b""#, "(interp (var $a) (var $b))"),
		TreeCase(#""$b, $x""#, #"(interp (var $b) ", " (var $x))"#),
		TreeCase(#""$b!""#, #"(interp (var $b) "!")"#),
		TreeCase(#""$b-1""#, #"(interp (var $b) "-1")"#),
		TreeCase(#""$b-""#, #"(interp (var $b) "-")"#),
		TreeCase(#""$b.""#, #"(interp (var $b) ".")"#),
		TreeCase(#""$b.5""#, #"(interp (var $b) ".5")"#),
		TreeCase(#""$b.foo""#, #"(interp (var $b) ".foo")"#),
		TreeCase(#""$b: x""#, #"(interp (var $b) ": x")"#),
		TreeCase(#""$b\n""#, #"(interp (var $b) "\n")"#),
		TreeCase(#""\$b $b""#, #"(interp "$b " (var $b))"#),
	])
	func interpolation(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a hyphen or apostrophe followed by a letter continues the name of the variable", arguments: [
		(#""$b-x""#, "$b-x"),
		(#""$b'x""#, "$b'x"),
		(#""$b_x""#, "$b_x"),
		(#""$b-x-y""#, "$b-x-y"),
	])
	func interpolatedNameIncludesHyphen(code: String, variable: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: variable))
	}

	@Test("a dollar sign that starts no variable is an error", arguments: [
		#""$ alone""#, #""end $""#, #""$""#, #""cost: $ 5""#,
	])
	func lonelyDollar(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .nonVariableDollar)
		#expect(rejected?.typeName == "X::Backslash::NonVariableDollar")
	}

	@Test("an unknown escape sequence in a string is an error", arguments: [
		(#""\w""#, "w"), (#""a\dz""#, "d"), (#""\x""#, "x"), (#""\o""#, "o"),
	])
	func unrecognizedEscape(code: String, sequence: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .unrecognizedBackslash(sequence: sequence, suggestion: nil))
		#expect(rejected?.typeName == "X::Backslash::UnrecognizedSequence")
	}

	@Test("an octal escape with a digit beyond seven is an error", arguments: [#""\o18""#, #""\o8""#])
	func invalidOctalEscape(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Comp::AdHoc")
		#expect(rejected?.primary.message.hasSuffix("is not a valid number") == true)
	}

	@Test("a string that is never closed reports where it started")
	func unclosedStrings() {
		let single = failure(of: "my $s;\n'abc")
		#expect(single?.primary.kind == .failGoal(dba: "single quotes", goal: "\"'\"", lineReal: 2))
		#expect(single?.typeName == "X::Comp::FailGoal")
		let double = failure(of: "say \"abc")
		#expect(double?.primary.kind == .failGoal(dba: "double quotes", goal: "'\"'", lineReal: 1))
	}

	@Test("a sigil in front of a variable in a string is a contextualizer on that variable", arguments: [
		TreeCase(#""$$x""#, "(interp (context $ (group (var $x))))"),
		TreeCase(#""$@a""#, "(interp (context $ (group (var @a))))"),
		TreeCase(#""$@a[0]""#, "(interp (index (context $ (group (var @a))) (int 0)))"),
		TreeCase(#""@$x[]""#, "(interp (index (context @ (group (var $x)))))"),
		TreeCase(#""%$x{}""#, "(interp (key (context % (group (var $x)))))"),
		// Without a subscript the sigils @ and % in front stay text.
		TreeCase(#""@$x""#, #"(interp "@" (var $x))"#),
	])
	func sigilChains(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a variable that is not declared inside a chain of sigils is reported with its name", arguments: [
		(#""$$nope""#, "$nope"), (#""$@nope""#, "@nope"), (#""@$nope[]""#, "$nope"),
	])
	func undeclaredInSigilChain(code: String, symbol: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: symbol), "parsing \(code)")
		#expect(rejected?.typeName == "X::Undeclared", "parsing \(code)")
	}

	@Test("a contextualizer, a call with the sigil & and an embedded quoting form interpolate", arguments: [
		TreeCase(#""$(1)""#, "(interp (context $ (group (int 1))))"),
		TreeCase(#""&a()""#, "(interp (invoke (var &a)))"),
		TreeCase(#"'a\q[x]b'"#, #"(interp "a" (str "x") "b")"#),
	])
	func interpolationForms(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: commonVariables)
	}

	@Test("an undeclared variable in a string is reported with its name")
	func undeclaredInString() {
		let rejected = failure(of: #""value: $y""#)
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$y"))
	}
}

// MARK: - Statements

@Suite("Parser: statements")
struct StatementTests {
	@Test("conditionals with and without parentheses", arguments: [
		TreeCase("if 1 { say 1 }", "(cond (if (int 1) (block (call say (int 1)))))"),
		TreeCase(
			"if 1 { say 1 } else { say 2 }",
			"(cond (if (int 1) (block (call say (int 1)))) (else (block (call say (int 2)))))"),
		TreeCase("if (1) { say 1 }", "(cond (if (group (int 1)) (block (call say (int 1)))))"),
		TreeCase(
			"if ($x eq $x) { say 1 } else { say 2 }",
			"(cond (if (group (chain (var $x) eq (var $x))) (block (call say (int 1)))) (else (block (call say (int 2)))))"),
		TreeCase("if $x == 1 { }", "(cond (if (chain (var $x) == (int 1)) (block)))"),
		TreeCase(
			"if 0 { } elsif 1 { say 1 }",
			"(cond (if (int 0) (block)) (elsif (int 1) (block (call say (int 1)))))"),
		TreeCase(
			"if 0 { } elsif (1) { say 1 } else { say 2 }",
			"(cond (if (int 0) (block)) (elsif (group (int 1)) (block (call say (int 1)))) (else (block (call say (int 2)))))"),
		TreeCase(
			"if 0 { } elsif 0 { } elsif 1 { }",
			"(cond (if (int 0) (block)) (elsif (int 0) (block)) (elsif (int 1) (block)))"),
		TreeCase("unless 0 { say 1 }", "(cond (unless (int 0) (block (call say (int 1)))))"),
		TreeCase("unless (0) { say 1 }", "(cond (unless (group (int 0)) (block (call say (int 1)))))"),
	])
	func conditionals(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("elsif and else may start on the next line")
	func continuationOnNextLine() throws {
		let code = """
			if    0 { say 1 }
			elsif 1 { say 2 }
			elsif 0 { say 3 }
			else    { say 4 }
			say 5
			"""
		let expected = """
			(cond (if (int 0) (block (call say (int 1)))) (elsif (int 1) (block (call say (int 2)))) \
			(elsif (int 0) (block (call say (int 3)))) (else (block (call say (int 4)))))
			(call say (int 5))
			"""
		#expect(try tree(code) == expected)
	}

	@Test("a conditional records the keyword of every branch")
	func branchKeywords() throws {
		let program = try Parser.parse("if 0 { } elsif 1 { } else { }", environment: TestEnvironment())
		guard case .conditional(let conditional) = try #require(program.statements.first).kind else {
			Issue.record("expected a conditional")
			return
		}
		#expect(conditional.branches.map { $0.keyword } == [.`if`, .elsif])
		#expect(conditional.elseBlock != nil)
		let unless = try Parser.parse("unless 0 { }", environment: TestEnvironment())
		guard case .conditional(let other) = try #require(unless.statements.first).kind else {
			Issue.record("expected a conditional")
			return
		}
		#expect(other.branches.map { $0.keyword } == [.unless])
		#expect(other.elseBlock == nil)
	}

	@Test("a block is a statement of its own", arguments: [
		TreeCase("{ say 1 }", "(block (call say (int 1)))"),
		TreeCase("{;}", "(block)"),
		TreeCase("{ say 1; say 2 }", "(block (call say (int 1)) (call say (int 2)))"),
		TreeCase("{ { say 1 } }", "(block (block (call say (int 1))))"),
		TreeCase("{ my $y = 6; say $y };", "(block (my $y (= (int 6))) (call say (var $y)))"),
	])
	func blocks(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a closing brace at the end of a line ends the statement", arguments: [
		TreeCase("{ say 1 }\nsay 2", "(block (call say (int 1)))\n(call say (int 2))"),
		TreeCase("{ say 1 } # note\nsay 2", "(block (call say (int 1)))\n(call say (int 2))"),
		TreeCase("{ say 1 }   \nsay 2", "(block (call say (int 1)))\n(call say (int 2))"),
		TreeCase("{ say 1 };say 2", "(block (call say (int 1)))\n(call say (int 2))"),
		TreeCase("if 1 { say 1 }\nsay 2", "(cond (if (int 1) (block (call say (int 1)))))\n(call say (int 2))"),
		TreeCase(
			"if 1 { say 1 } else { say 2 }\nsay 3",
			"(cond (if (int 1) (block (call say (int 1)))) (else (block (call say (int 2)))))\n(call say (int 3))"),
		TreeCase("{ say 1 }\n{ say 2 }", "(block (call say (int 1)))\n(block (call say (int 2)))"),
	])
	func statementEndAfterBrace(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("statements are separated by semicolons, blank statements are ignored", arguments: [
		TreeCase("say 1; say 2", "(call say (int 1))\n(call say (int 2))"),
		TreeCase("say 1;; say 2;", "(call say (int 1))\n(call say (int 2))"),
		TreeCase(";;say 1", "(call say (int 1))"),
		TreeCase("say 1\n; say 2", "(call say (int 1))\n(call say (int 2))"),
		TreeCase("say 1 # trailing\n; say 2", "(call say (int 1))\n(call say (int 2))"),
		TreeCase("say #`(inline) 1", "(call say (int 1))"),
		TreeCase("", ""),
		TreeCase("   \n\t ", ""),
		TreeCase("# only a comment", ""),
		TreeCase("# one\n# two\n", ""),
	])
	func separators(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a closing brace belongs to its block: scopes open and close in pairs")
	func scopesAreBalanced() throws {
		let environment = TestEnvironment()
		let program = try Parser.parse("{ { 1 } }\n{ 2 }\nif 1 { 3 } else { 4 }", environment: environment)
		#expect(program.statements.count == 3)
		#expect(environment.depth == 1)
		#expect(environment.openedScopes.count == 5)
		#expect(Set(environment.openedScopes).count == 5)
	}

	@Test("every block carries the scope the environment opened for it")
	func blockScopes() throws {
		let program = try Parser.parse("{ 1 }\n{ 2 }", environment: TestEnvironment())
		let scopes = program.statements.compactMap { statement -> ScopeID? in
			if case .block(let block) = statement.kind {
				return block.scope
			}
			return nil
		}
		#expect(scopes.count == 2)
		#expect(scopes[0] != scopes[1])
	}

	@Test("statements and expressions know the source they cover")
	func ranges() throws {
		let program = try Parser.parse("1 + 2", environment: TestEnvironment())
		#expect(program.range == SourceRange(0, 5))
		#expect(program.statements.first?.range == SourceRange(0, 5))
	}

	@Test("statements can be read one at a time, then the parser reports the end")
	func oneAtATime() throws {
		var parser = Parser(source: Source("say 1; say 2"), environment: TestEnvironment())
		let first = try parser.parseNextStatement()
		#expect(first?.treeDescription == "(call say (int 1))")
		let second = try parser.parseNextStatement()
		#expect(second?.treeDescription == "(call say (int 2))")
		let third = try parser.parseNextStatement()
		#expect(third == nil)
		let fourth = try parser.parseNextStatement()
		#expect(fourth == nil)
	}
}

// MARK: - Declarations and scope

@Suite("Parser: declarations and scope")
struct DeclarationTests {
	@Test("my and our declare a variable, with or without a value", arguments: [
		TreeCase("my $y", "(my $y)"),
		TreeCase("our $y", "(our $y)"),
		TreeCase("my $y = 5", "(my $y (= (int 5)))"),
		TreeCase("our $y = 5", "(our $y (= (int 5)))"),
		TreeCase("my $y; $y = 2", "(my $y)\n(assign item (var $y) (int 2))"),
		TreeCase("my $y = 1; say $y", "(my $y (= (int 1)))\n(call say (var $y))"),
		TreeCase("my $y; my $y", "(my $y)\n(my $y)"),
		TreeCase("my $y = 3; $y++", "(my $y (= (int 3)))\n(postfix ++ (var $y))"),
	])
	func declarations(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("an inner block may declare a variable of the same name as an outer one")
	func shadowing() throws {
		let code = "my $y = 1; { my $y = 2; say $y }; say $y"
		let expected = """
			(my $y (= (int 1)))
			(block (my $y (= (int 2))) (call say (var $y)))
			(call say (var $y))
			"""
		#expect(try tree(code) == expected)
	}

	@Test("a variable of an outer scope is visible in a block, one of a closed block is not")
	func visibility() throws {
		#expect(try tree("my $y = 1; { say $y }") == "(my $y (= (int 1)))\n(block (call say (var $y)))")
		let rejected = failure(of: "{ my $y = 1 }\nsay $y")
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$y"))
		#expect(rejected?.primary.line == 2)
	}

	@Test("a variable used in its own initializer is an error")
	func selfInitialization() {
		for code in ["my $x = $x", "my $x = $x + 1", "my $y = 1 + $y"] {
			let rejected = failure(of: code)
			let name = code.contains("$y") ? "$y" : "$x"
			#expect(rejected?.primary.kind == .variableInitializer(name: name), "parsing \(code)")
			#expect(rejected?.typeName == "X::Syntax::Variable::Initializer", "parsing \(code)")
		}
	}

	@Test("a variable that was never declared is reported with its name and position")
	func undeclared() {
		let rejected = failure(of: "say $y", declared: [])
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$y"))
		#expect(rejected?.typeName == "X::Undeclared")
		#expect(rejected?.primary.line == 1)

		let assigned = failure(of: "$x = 1", declared: [])
		#expect(assigned?.primary.kind == .undeclared(what: "Variable", symbol: "$x"))
	}

	@Test("the topic variable needs no declaration")
	func topic() throws {
		#expect(try tree("say $_", declared: []) == "(call say (var $_))")
	}

	@Test("the declaration is visible to the rest of the statement that makes it")
	func declaredBeforeInitializerEnds() throws {
		#expect(
			try tree("my $y = 1, $y", declared: [])
				== "(list , (my $y (= (int 1))) (var $y))")
	}
}

// MARK: - Errors

@Suite("Parser: typed errors")
struct ErrorTests {
	@Test("non-associative operators in a row", arguments: [
		("1 .. 2 .. 3", "..", ".."),
		("1 <=> 2 <=> 3", "<=>", "<=>"),
		("1 cmp 2 leg 3", "cmp", "leg"),
		("1 .. 2 <=> 3", "..", "<=>"),
		("++$x++", "++", "++"),
	])
	func nonAssociative(code: String, left: String, right: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .nonAssociative(left: left, right: right))
		#expect(rejected?.typeName == "X::Syntax::NonAssociative")
		#expect(rejected?.panic != nil)
		#expect(rejected?.isGroup == false)
	}

	@Test("different list-associative operators of one level in a row", arguments: [
		("3 min 2 max 5", "min", "max"),
		("1 || 2 ^^ 3", "||", "^^"),
		("0 or 1 xor 1", "or", "xor"),
		("1 | 2 ^ 3", "|", "^"),
		("1, 2 Z 3, 4 X 5, 6", "Z", "X"),
	])
	func nonListAssociative(code: String, left: String, right: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .nonListAssociative(left: left, right: right))
		#expect(rejected?.typeName == "X::Syntax::NonListAssociative")
	}

	@Test("the asymmetry of equal precedence: the incoming operator decides", arguments: [
		TreeCase("1 ^^ 2 || 3", "(infix || (list ^^ (int 1) (int 2)) (int 3))"),
		TreeCase("0 xor 1 or 1", "(infix or (list xor (int 0) (int 1)) (int 1))"),
	])
	func asymmetry(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("a loose operator inside the conditional operator is an error")
	func conditionalTooLoose() {
		let rejected = failure(of: "1 ?? 2 = 3 !! 4")
		#expect(rejected?.primary.kind == .conditionalPrecedenceTooLoose(symbol: "="))
		#expect(rejected?.typeName == "X::Syntax::ConditionalOperator::PrecedenceTooLoose")
		#expect(rejected?.primary.message.hasPrefix("Precedence of = is too loose to use inside ?? !!") == true)
	}

	@Test("a keyword directly followed by a parenthesis is a group of errors")
	func keywordAsFunction() {
		let rejected = failure(of: "if(1) { }")
		#expect(rejected?.typeName == "X::Comp::Group")
		#expect(rejected?.isGroup == true)
		#expect(rejected?.sorrows.first?.kind == .keywordAsFunction(word: "if", needParens: false))
		#expect(rejected?.sorrows.first?.typeName == "X::Syntax::KeywordAsFunction")
		#expect(rejected?.panic?.typeName == "X::Comp::AdHoc")
	}

	@Test("else if and unless with else are errors")
	func conditionalMisuse() {
		let elseIf = failure(of: "if 1 { } else if 2 { }")
		#expect(elseIf?.primary.kind == .malformedElsif(what: "else if"))
		#expect(elseIf?.typeName == "X::Syntax::Malformed::Elsif")

		let unlessElse = failure(of: "unless 1 { } else { }")
		#expect(unlessElse?.primary.kind == .unlessElse(keyword: "else"))
		#expect(unlessElse?.typeName == "X::Syntax::UnlessElse")

		let unlessElsif = failure(of: "unless 1 { } elsif 2 { }")
		#expect(unlessElsif?.primary.kind == .unlessElse(keyword: "elsif"))
	}

	@Test("a conditional without a block is an error")
	func missingBlock() {
		let rejected = failure(of: "if 1 say 1")
		#expect(rejected?.typeName == "X::Syntax::Missing")
		#expect(rejected?.primary.kind == .missing(what: "block"))
	}

	@Test("text after a block on the same line is an error")
	func strangeTextAfterBlock() {
		let rejected = failure(of: "{ say 1 } say 2")
		#expect(rejected?.typeName == "X::Syntax::Confused")
		#expect(rejected?.primary.kind == .confused(reason: "Strange text after block (missing semicolon or comma?)"))
	}

	@Test("two terms in a row are an error", arguments: ["say 1 2", "1 2", "$x $a", "1--1", "1 'a'"])
	func twoTermsInARow(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .confused(reason: "Two terms in a row"), "parsing \(code)")
		#expect(rejected?.typeName == "X::Syntax::Confused", "parsing \(code)")
	}

	@Test("an infix operator where a term is needed is an error")
	func infixInTermPosition() {
		let rejected = failure(of: "== 1")
		#expect(rejected?.primary.kind == .infixInTermPosition(infix: "=="))
		#expect(rejected?.typeName == "X::Syntax::InfixInTermPosition")
		let afterOperator = failure(of: "1 + == 2")
		#expect(afterOperator?.primary.kind == .infixInTermPosition(infix: "=="))
	}

	@Test("a doubled prefix that is no prefix operator is an error", arguments: ["~~1", "^^1", "??1"])
	func duplicatedPrefix(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Syntax::DuplicatedPrefix", "parsing \(code)")
	}

	@Test("a decimal point with no digit after an integer is a group of errors")
	func illegalDecimal() {
		let rejected = failure(of: "5.")
		#expect(rejected?.sorrows.map { $0.kind } == [.illegalDecimal])
		#expect(rejected?.typeName == "X::Comp::Group")
		#expect(rejected?.sorrows.first?.typeName == "X::Syntax::Number::IllegalDecimal")
	}

	@Test("a number followed by `i` is an imaginary literal", arguments: ["2i", "1.5i", "1e3i", "0x1Fi"])
	func imaginaryLiteral(code: String) throws {
		_ = try tree(code)
	}

	@Test("a number that runs into a word is an error", arguments: ["2if", "0X11", "0d1f"])
	func numberRunsIntoWord(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .confused(reason: "Confused"), "parsing \(code)")
	}

	@Test("a doubled underscore in a number is reported")
	func doubledUnderscore() {
		let rejected = failure(of: "1__0")
		let messages = (rejected?.sorrows ?? []).map { $0.message }
		#expect(messages.contains { $0.contains("isolated underscores") })
	}

	@Test("a trailing underscore in a number is an error")
	func trailingUnderscore() {
		#expect(failure(of: "1_") != nil)
		#expect(failure(of: "0b1_") != nil)
	}

	@Test("a number with a digit outside its base is an error", arguments: ["0b12", "0o18", "0b2"])
	func digitOutsideBase(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Comp::AdHoc", "parsing \(code)")
		#expect(rejected?.primary.message.hasSuffix("is not a valid number") == true, "parsing \(code)")
	}

	@Test("a call without arguments to a routine that needs some is an error", arguments: ["say;", "print;", "abs;"])
	func bareCall(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.typeName == "X::Obsolete", "parsing \(code)")
		#expect(rejected?.panic == nil)
	}

	@Test("a block that is never closed and brackets that are never opened")
	func unbalancedBrackets() {
		#expect(failure(of: "{ say 1")?.primary.typeName == "X::Syntax::Missing")
		#expect(failure(of: "(1 + 2")?.primary.typeName == "X::Comp::FailGoal")
		#expect(failure(of: ")")?.primary.kind == .confused(reason: "Unexpected closing bracket"))
		#expect(failure(of: "}")?.primary.kind == .confused(reason: "Unexpected closing bracket"))
		#expect(failure(of: "say 1 }")?.primary.kind == .confused(reason: "Unexpected closing bracket"))
	}

	@Test("an error says where it is: line, column and the text around")
	func errorPosition() {
		let rejected = failure(of: "1 .. 2 .. 3")
		let error = rejected?.primary
		#expect(error?.position == 7)
		#expect(error?.line == 1)
		#expect(error?.column == 8)
		#expect(error?.pre == "1 .. 2 ")
		#expect(error?.post == ".. 3")
	}

	@Test("the line of an error counts the lines before it")
	func errorLine() {
		#expect(failure(of: "my $s = 1;\nsay 1 2")?.primary.line == 2)
		#expect(failure(of: "say 1;\nsay 2;\n1 .. 2 .. 3")?.primary.line == 3)
		#expect(failure(of: "say 1;\r\nsay 2;\r\n1 .. 2 .. 3")?.primary.line == 3)
		#expect(failure(of: "# comment\n\n\nsay $y", declared: [])?.primary.line == 4)
	}

	@Test("an error carries the name of the source")
	func errorSourceName() {
		do {
			_ = try Parser.parse("say $y", name: "demo.raku", environment: TestEnvironment())
			Issue.record("expected a failure")
		} catch let failure as ParseFailure {
			#expect(failure.primary.sourceName == "demo.raku")
		} catch {
			Issue.record("unexpected error \(error)")
		}
		#expect(failure(of: "say $y", declared: [])?.primary.sourceName == "-e")
	}

	@Test("constructs that are outside the supported language are reported as not yet implemented", arguments: [
		"my $y ::= 1",
		"QUIT { }",
	])
	func notYetImplemented(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("an array that was never declared is reported with its name")
	func undeclaredArray() {
		let rejected = failure(of: "@a")
		// A variable of the same name with another sigil is suggested.
		#expect(rejected?.primary.message == "Variable '@a' is not declared. Did you mean '$a'?")
		#expect(rejected?.typeName == "X::Undeclared")
	}

	@Test("a routine is not rejected for being unknown: it may be declared later", arguments: [
		TreeCase("frobnicate 1, 2", "(call frobnicate (int 1) (int 2))"),
		TreeCase("frobnicate(1)", "(call frobnicate (int 1))"),
		TreeCase("1 + frobnicate 2", "(infix + (int 1) (call frobnicate (int 2)))"),
	])
	func unknownRoutine(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}
}

// MARK: - Compound assignment

@Suite("Parser: compound assignment operators")
struct CompoundAssignmentParserTests {
	static let cases: [TreeCase] = [
		TreeCase("$a += 1", "(op= + (var $a) (int 1))"),
		TreeCase("$a -= 1", "(op= - (var $a) (int 1))"),
		TreeCase("$a *= 2", "(op= * (var $a) (int 2))"),
		TreeCase("$a /= 2", "(op= / (var $a) (int 2))"),
		TreeCase("$a %= 2", "(op= % (var $a) (int 2))"),
		TreeCase("$a **= 2", "(op= ** (var $a) (int 2))"),
		TreeCase("$a +|= 2", "(op= +| (var $a) (int 2))"),
		TreeCase("$a +&= 2", "(op= +& (var $a) (int 2))"),
		TreeCase("$a +^= 2", "(op= +^ (var $a) (int 2))"),
		TreeCase("$a +<= 3", "(op= +< (var $a) (int 3))"),
		TreeCase("$a +>= 1", "(op= +> (var $a) (int 1))"),
		TreeCase("$a ~= 'x'", "(op= ~ (var $a) (str \"x\"))"),
		TreeCase("$a x= 3", "(op= x (var $a) (int 3))"),
		TreeCase("$a min= 1", "(op= min (var $a) (int 1))"),
		TreeCase("$a ||= 1", "(op= || (var $a) (int 1))"),
		TreeCase("$a &&= 1", "(op= && (var $a) (int 1))"),
		TreeCase("$a //= 1", "(op= // (var $a) (int 1))"),
		TreeCase("$a ~|= 'a'", "(op= ~| (var $a) (str \"a\"))"),
		TreeCase("$a ~&= 'a'", "(op= ~& (var $a) (str \"a\"))"),
		TreeCase("$a ~^= 'a'", "(op= ~^ (var $a) (str \"a\"))"),
		// The comparison operators with the same letters are not assignments.
		TreeCase("$a <= 3", "(chain (var $a) <= (int 3))"),
		TreeCase("$a >= 3", "(chain (var $a) >= (int 3))"),
		// The right side takes what the operator's precedence allows.
		TreeCase("$a += $b += 1", "(op= + (var $a) (op= + (var $b) (int 1)))"),
		TreeCase("$a += 1, 2", "(list , (op= + (var $a) (int 1)) (int 2))"),
		TreeCase("$a ~= 'x' x 2", "(op= ~ (var $a) (infix x (str \"x\") (int 2)))"),
		TreeCase("$a += 1 or 2", "(infix or (op= + (var $a) (int 1)) (int 2))"),
		TreeCase("$a += 1 ?? 10 !! 20", "(op= + (var $a) (ternary (int 1) (int 10) (int 20)))"),
		TreeCase("$a = $b += 2", "(assign item (var $a) (op= + (var $b) (int 2)))"),
		TreeCase("$a += $b = 2", "(op= + (var $a) (assign item (var $b) (int 2)))"),
		TreeCase("$a ,= 1, 2", "(op= , (var $a) (list , (int 1) (int 2)))"),
		TreeCase("$a or= 1, 2", "(op= or (var $a) (list , (int 1) (int 2)))"),
		// Targets that are not plain variables still parse; the failure is
		// a run-time one.
		TreeCase("my $a += 1", "(op= + (my $a) (int 1))"),
		TreeCase("-$a += 2", "(op= + (prefix - (var $a)) (int 2))"),
		TreeCase("so $a += 3", "(prefix so (op= + (var $a) (int 3)))"),
		TreeCase("$a => $b += 3", "(infix => (var $a) (op= + (var $b) (int 3)))"),
		TreeCase("say $a += 1", "(call say (op= + (var $a) (int 1)))"),
		TreeCase("1 += 1", "(op= + (int 1) (int 1))"),
		// Spacing does not matter.
		TreeCase("$a +=1", "(op= + (var $a) (int 1))"),
		TreeCase("$a+=1", "(op= + (var $a) (int 1))"),
		TreeCase("$a +=\n2", "(op= + (var $a) (int 2))"),
		TreeCase("$a x=3", "(op= x (var $a) (int 3))"),
		// The alternative spelling of the minus sign is the same operator.
		TreeCase("$a \u{2212}= 2", "(op= \u{2212} (var $a) (int 2))"),
	]

	@Test("an assignment operator is one node with the operator in front of the equals sign", arguments: CompoundAssignmentParserTests.cases)
	func trees(_ testCase: TreeCase) throws {
		try expectTree(testCase)
	}

	@Test("the node knows the operator with and without its equals sign")
	func ranges() throws {
		let program = try Parser.parse("$a += 1", environment: TestEnvironment(declared: commonVariables))
		let statement = try #require(program.statements.first)
		guard case .expression(let expression) = statement.kind, case .compoundAssignment(let node) = expression.kind else {
			Issue.record("not a compound assignment: \(program.treeDescription)")
			return
		}
		#expect(node.baseOperator.range == SourceRange(3, 4))
		#expect(node.operatorRange == SourceRange(3, 5))
		#expect(node.baseOperator.symbol == "+")
		#expect(node.baseOperator.canonicalSymbol == "+")
		#expect(node.baseOperator.routineName == "infix:<+>")
	}

	@Test("the alternative minus sign names the routine of the ordinary one")
	func alternativeSpelling() throws {
		let program = try Parser.parse("$a \u{2212}= 2", environment: TestEnvironment(declared: commonVariables))
		let statement = try #require(program.statements.first)
		guard case .expression(let expression) = statement.kind, case .compoundAssignment(let node) = expression.kind else {
			Issue.record("not a compound assignment: \(program.treeDescription)")
			return
		}
		#expect(node.baseOperator.symbol == "\u{2212}")
		#expect(node.baseOperator.canonicalSymbol == "-")
		#expect(node.baseOperator.routineName == "infix:<->")
	}

	@Test("an equals sign that does not touch an operator is an infix in term position", arguments: ["$a + = 1", "$a +== 1", "$a += = 9", "$a ??= 9", "$a x = 9"])
	func strayEquals(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .infixInTermPosition(infix: "="), "parsing \(code)")
		#expect(rejected?.primary.typeName == "X::Syntax::InfixInTermPosition", "parsing \(code)")
	}

	@Test("operators that cannot be made into an assignment are refused with the reason", arguments: [
		"$a eq= 2", "6 >== 2", "6 ~~= 2", "$a ..= 9", "$a <=>= 9", "$a ==== 9", "$a :== 9",
	])
	func cannotMeta(code: String) {
		let rejected = failure(of: code)
		let kind = rejected?.primary.kind
		guard case .cannotMeta(let meta, _, _, _)? = kind else {
			Issue.record("expected cannotMeta for \(code), got \(String(describing: kind))")
			return
		}
		#expect(meta == "assign")
		#expect(rejected?.primary.typeName == "X::Syntax::CannotMeta", "parsing \(code)")
		#expect(rejected?.panic == nil, "parsing \(code): a refused operator does not stop the parse")
	}

	@Test("the refusal of an assignment operator carries the operator and the reason")
	func cannotMetaFields() {
		let rejected = failure(of: "$a eq= 2")
		#expect(rejected?.primary.kind == .cannotMeta(meta: "assign", symbol: "eq", dba: "", reason: "too fiddly or diffy"))
		#expect(rejected?.primary.message == "Cannot assign eq because  operators are too fiddly or diffy")
	}

	@Test("an assignment operator inside the conditional operator is too loose")
	func conditionalTooLoose() {
		let plus = failure(of: "1 ?? $a += 1 !! 2")
		#expect(plus?.primary.kind == .conditionalPrecedenceTooLoose(symbol: "+="))
		let comma = failure(of: "1 ?? 2 ,= 3 !! 4")
		#expect(comma?.primary.kind == .conditionalPrecedenceTooLoose(symbol: ",="))
	}

	// A cross or a zip of the assignment is the routine of the metaoperator or the
	// compound assignment of the list operator; both are the one assignment of
	// the language, so the test accepts either reading.
	@Test("the cross, zip, reverse and sequence forms of the assignment parse", arguments: [
		("$a X= 2", ["(invoke (call METAOP_CROSS ", "(op= X "]), ("$a Z= 2", ["(invoke (call METAOP_ZIP ", "(op= Z "]),
		("2 R= $a", ["(assign "]), ("$a S= 2", ["(assign "]),
	])
	func metaAssignments(code: String, heads: [String]) throws {
		let text = try tree(code)
		#expect(heads.contains { text.hasPrefix($0) }, "parsing \(code): \(text)")
	}
}
