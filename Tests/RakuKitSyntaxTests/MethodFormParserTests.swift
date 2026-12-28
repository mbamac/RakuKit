// Tests of the parser for the forms of method calls: the marks `.?`, `.*`
// and `.+`, calls through lists of candidates, calls of code, calls
// qualified by a type, the same applied to every element, on a star, on the
// topic and in a string, arguments after the parentheses and the questions
// written like calls of routines; and for what a method signature may name.
//
// Classes of errors and their fields come from running the language.

import RakuKitSyntax
import Testing

/// The variables the method forms use without declaring them.
let methodFormVariables = ["$x", "$a", "$b", "$n", "$f", "$t", "@a", "@c", "&f"]

/// The expression of a statement that is an expression.
func methodStatementExpression(_ statement: Statement) throws -> Expr {
	guard case .expression(let expression) = statement.kind else {
		Issue.record("not an expression: \(statement.treeDescription)")
		throw UnexpectedMethodForm()
	}
	return expression
}

/// The expression of the last statement of a program.
func methodFormExpression(_ code: String) throws -> Expr {
	let statements = try parsedStatements(code, declared: methodFormVariables)
	return try methodStatementExpression(try #require(statements.last))
}

struct UnexpectedMethodForm: Error {}

private func dispatchCall(_ code: String) throws -> DispatchCall {
	let expression = try methodFormExpression(code)
	guard case .dispatchCall(let call) = expression.kind else {
		Issue.record("not a dispatch call: \(expression.treeDescription)")
		throw UnexpectedMethodForm()
	}
	return call
}

// MARK: - Calls with a mark

@Suite("Parser: method calls with a mark after the dot")
struct MethodFormParserTests {
	static let namedCases: [TreeCase] = [
		TreeCase("$x.?foo", "(method? foo (var $x))"),
		TreeCase("$x.*foo", "(method* foo (var $x))"),
		TreeCase("$x.+foo", "(method+ foo (var $x))"),
		TreeCase("$x.?foo()", "(method? foo (var $x))"),
		TreeCase("$x.*foo(1)", "(method* foo (var $x) (int 1))"),
		TreeCase("$x.+foo: 1, 2", "(method+ foo (var $x) (int 1) (int 2))"),
		TreeCase("$x.?foo(1): 2", "(method? foo (var $x) (int 1) (int 2))"),
		TreeCase("$x.?foo(:a)", "(method? foo (var $x) (named a (name True)))"),
		TreeCase("$x.?foo:a", "(method? foo (var $x) (named a (name True)))"),
		TreeCase("$x.?WHICH", "(method? WHICH (var $x))"),
		TreeCase("$x.?foo.?bar", "(method? bar (method? foo (var $x)))"),
		TreeCase("$x.*foo.elems", "(method elems (method* foo (var $x)))"),
		TreeCase("$x.*foo[0]", "(index (method* foo (var $x)) (int 0))"),
		TreeCase("-5.?abs", "(prefix - (method? abs (int 5)))"),
		TreeCase("-5.*abs", "(prefix - (method* abs (int 5)))"),
	]

	@Test("a name after the mark, with arguments as after any method name", arguments: MethodFormParserTests.namedCases)
	func named(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	static let qualifiedCases: [TreeCase] = [
		TreeCase("$x.?A::m", "(method? A::m (var $x))"),
		TreeCase("$x.*A::m", "(method* A::m (var $x))"),
		TreeCase("$x.+A::m(1)", "(method+ A::m (var $x) (int 1))"),
		TreeCase("$x.?A::B::m: 1", "(method? A::B::m (var $x) (int 1))"),
	]

	@Test("a name with a type in front of it", arguments: MethodFormParserTests.qualifiedCases)
	func qualified(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	static let quotedCases: [TreeCase] = [
		TreeCase(#"$x.?"$n"()"#, "(method? (interp (var $n)) (var $x))"),
		TreeCase("$x.*'m'(1)", #"(method* (str "m") (var $x) (int 1))"#),
		TreeCase(#"$x.+"m"()"#, #"(method+ (str "m") (var $x))"#),
		TreeCase(#"$x.?"WHAT"()"#, #"(method? (str "WHAT") (var $x))"#),
		TreeCase(#"$x.?""()"#, #"(method? (str "") (var $x))"#),
		TreeCase(#"$x."WHAT"()"#, #"(method-named (str "WHAT") (var $x))"#),
	]

	@Test("a quoted name with parentheses gives the name when the program runs", arguments: MethodFormParserTests.quotedCases)
	func quoted(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	static let codeCases: [TreeCase] = [
		TreeCase("$x.?$n", "(method? (var $n) (var $x))"),
		TreeCase("$x.*$n(1)", "(method* (var $n) (var $x) (int 1))"),
		TreeCase("$x.+$n: 1, 2", "(method+ (var $n) (var $x) (int 1) (int 2))"),
		TreeCase("$x.?&f", "(method? (var &f) (var $x))"),
		TreeCase("$x.*&f(1)", "(method* (var &f) (var $x) (int 1))"),
	]

	@Test("a variable after the mark holds what is called", arguments: MethodFormParserTests.codeCases)
	func code(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	@Test("a block or an expression after the mark is what is called", arguments: ["$x.?&{ $_ }", "$x.?$(&f)", "$x.+&{ $_ }(1)"])
	func codeExpression(code: String) throws {
		let call = try dispatchCall(code)
		guard case .code = call.method else {
			Issue.record("not code: \(call.method)")
			return
		}
	}

	static let listCases: [TreeCase] = [
		TreeCase("$x.@c", "(method (var @c) (var $x))"),
		TreeCase("$x.@c()", "(method (var @c) (var $x))"),
		TreeCase("$x.@c(1, 2)", "(method (var @c) (var $x) (int 1) (int 2))"),
		TreeCase("$x.?@c", "(method? (var @c) (var $x))"),
		TreeCase("$x.*@c(3)", "(method* (var @c) (var $x) (int 3))"),
		TreeCase("$x.+@c: 1", "(method+ (var @c) (var $x) (int 1))"),
	]

	@Test("a variable with @ holds a list of candidates, with and without a mark", arguments: MethodFormParserTests.listCases)
	func candidates(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	@Test("the node keeps the mark, the name, the type and the arguments")
	func node() throws {
		let maybe = try dispatchCall("$x.?foo")
		#expect(maybe.mode == .maybe)
		#expect(maybe.method == .name("foo"))
		#expect(maybe.qualifier == nil)
		#expect(maybe.arguments.arguments.isEmpty)
		#expect(try dispatchCall("$x.*foo").mode == .all)
		#expect(try dispatchCall("$x.+foo").mode == DispatchMode.some)
		#expect(try dispatchCall("$x.@c").mode == .first)
		let qualified = try dispatchCall("$x.+A::B::m")
		#expect(qualified.qualifier?.name.text == "A::B")
		#expect(qualified.method == .name("m"))
	}

	@Test("the source ranges cover the call, the name and the type")
	func ranges() throws {
		let plain = try methodFormExpression("$x.?foo(1, 2)")
		#expect(plain.range == SourceRange(0, 13))
		let call = try dispatchCall("$x.?foo(1, 2)")
		#expect(call.invocant.range == SourceRange(0, 2))
		#expect(call.nameRange == SourceRange(4, 7))

		#expect(try methodFormExpression("$x.+m: 1, 2").range == SourceRange(0, 11))

		let qualified = try dispatchCall("$x.*A::m")
		#expect(qualified.qualifier?.range == SourceRange(4, 5))
		#expect(qualified.nameRange == SourceRange(7, 8))

		let quoted = try methodFormExpression(#"$x.?"$n"()"#)
		#expect(quoted.range == SourceRange(0, 10))
		#expect(try dispatchCall(#"$x.?"$n"()"#).nameRange == SourceRange(4, 8))

		#expect(try methodFormExpression("$x.*@c(3)").range == SourceRange(0, 9))
		#expect(try dispatchCall("$x.*@c(3)").nameRange == SourceRange(4, 6))
	}

	@Test("the result of a marked call may stand on the left of an assignment", arguments: ["$x.?foo = 7", "$x.?$n = 7"])
	func assignable(code: String) throws {
		let shown = try tree(code, declared: methodFormVariables)
		#expect(shown.hasPrefix("(assign "), "parsing \(code): \(shown)")
		#expect(shown.contains("(method? "), "parsing \(code): \(shown)")
	}

	// MARK: The topic

	static let topicCases: [TreeCase] = [
		TreeCase(".?foo", "(method? foo (var $_))"),
		TreeCase(".*foo(1)", "(method* foo (var $_) (int 1))"),
		TreeCase(".+foo: 1", "(method+ foo (var $_) (int 1))"),
		TreeCase(#".?"m"()"#, #"(method? (str "m") (var $_))"#),
		TreeCase(".?A::m", "(method? A::m (var $_))"),
		TreeCase(".R::m", "(method-of R m (var $_))"),
		TreeCase(".&$f", "(invoke (var $f) (var $_))"),
	]

	@Test("a dot with nothing in front applies to the topic", arguments: MethodFormParserTests.topicCases)
	func topic(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	// MARK: Code called like a method

	static let codeCallCases: [TreeCase] = [
		TreeCase("$x.&$f", "(invoke (var $f) (var $x))"),
		TreeCase("$x.&$f()", "(invoke (var $f) (var $x))"),
		TreeCase("$x.&$f(1)", "(invoke (var $f) (var $x) (int 1))"),
		TreeCase("$x.&$f: 1, 2", "(invoke (var $f) (var $x) (int 1) (int 2))"),
	]

	@Test("a variable after .& is called like one after the dot", arguments: MethodFormParserTests.codeCallCases)
	func ampersandVariable(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	// MARK: A type after .::

	static let colonsCases: [TreeCase] = [
		TreeCase("$x.::Int::abs", "(method-of Int abs (var $x))"),
		TreeCase("$x.::Int::abs()", "(method-of Int abs (var $x))"),
		TreeCase("(42).::Int::abs", "(method-of Int abs (group (int 42)))"),
		TreeCase("$x.::A::B::m(1)", "(method-of A::B m (var $x) (int 1))"),
		TreeCase("$x.::A::m: 1", "(method-of A m (var $x) (int 1))"),
		// Without a type the two colons add nothing.
		TreeCase("$x.::abs", "(method abs (var $x))"),
	]

	@Test("a dot, two colons and a type say what the dot and the type say", arguments: MethodFormParserTests.colonsCases)
	func colons(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	@Test("the ranges of a call after .::")
	func colonsRanges() throws {
		let expression = try methodFormExpression("$x.::Int::abs(1)")
		#expect(expression.range == SourceRange(0, 16))
		guard case .qualifiedMethodCall(let call) = expression.kind else {
			Issue.record("not qualified: \(expression.treeDescription)")
			return
		}
		#expect(call.qualifier.range == SourceRange(5, 8))
		#expect(call.nameRange == SourceRange(10, 13))
	}

	// MARK: Arguments after the parentheses

	static let colonArgumentCases: [TreeCase] = [
		TreeCase("$x.m(1): 2, 3", "(method m (var $x) (int 1) (int 2) (int 3))"),
		TreeCase("$x.m(): 1", "(method m (var $x) (int 1))"),
		TreeCase("$x.m(1): :a", "(method m (var $x) (int 1) (named a (name True)))"),
		TreeCase("$x.m(1): 2; 3", "(method m (var $x) (int 1) (int 2))\n(int 3)"),
	]

	@Test("a colon after the parentheses adds further arguments", arguments: MethodFormParserTests.colonArgumentCases)
	func colonArguments(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	// MARK: A colon behind the parentheses of an argument without parentheses

	static let invocantColonCases: [TreeCase] = [
		// The colon belongs to the routine: what stands in front of it is
		// the invocant of a method of its name.
		TreeCase("f $x.m(): 1", "(method f (method m (var $x)) (int 1))"),
		// Without parentheses the colon opens the arguments of the method.
		TreeCase("f $x.m: 1", "(call f (method m (var $x) (int 1)))"),
		// Behind a comma no invocant can stand, so the colon adds to the
		// method.
		TreeCase("f 1, $x.m(): 2", "(call f (int 1) (method m (var $x) (int 2)))"),
		TreeCase("f(1, $x.m(): 2)", "(call f (int 1) (method m (var $x) (int 2)))"),
		// In the first place in parentheses the colon marks the invocant
		// too, with and without arguments after it.
		TreeCase("f($x.m(): 1)", "(method f (method m (var $x)) (int 1))"),
		TreeCase("f($x.m():)", "(method f (method m (var $x)))"),
		TreeCase("f($x.m(1): 2)", "(method f (method m (var $x) (int 1)) (int 2))"),
	]

	@Test("a colon behind the parentheses in the first argument of a routine", arguments: MethodFormParserTests.invocantColonCases)
	func invocantColon(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	// MARK: The metaobject of the invocant

	static let selfMetaCases: [TreeCase] = [
		TreeCase("class A { method m { $.^name } }", "(class A (block (method m (block (meta-method name (self))))))"),
		TreeCase(
			#"class A { method m { $.^can("m") } }"#,
			#"(class A (block (method m (block (meta-method can (self) (str "m"))))))"#),
	]

	@Test("$.^name asks the metaobject of the invocant", arguments: MethodFormParserTests.selfMetaCases)
	func selfMeta(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	@Test("$.^name needs an invocant")
	func selfMetaOutsideMethod() {
		#expect(failure(of: "$.^name")?.typeName == "X::Syntax::NoSelf")
	}

	// MARK: Code in parentheses after a hyper dot

	@Test("what stands in .$( ) is code called on every element", arguments: ["@a».$( * + 1 )", "@a>>.$( * + 1 )"])
	func hyperCodeCall(code: String) throws {
		let shown = try tree(code, declared: methodFormVariables)
		#expect(shown.hasPrefix("(call METAOP_HYPER_CALLED (var @a) "), "parsing \(code): \(shown)")
		#expect(
			shown.hasSuffix("(whatever-code 2 (invoke (whatever-param 1) (whatever-param 0))))"), "parsing \(code): \(shown)")
	}

	// MARK: An arrow after a term

	@Test("an arrow glued to a term is obsolete: a method is called with a dot")
	func arrowAfterTerm() {
		let rejected = failure(of: "$x->new", declared: methodFormVariables)
		#expect(rejected?.typeName == "X::Obsolete")
		let fields = rejected?.primary.fields
		#expect(fields?.first(where: { $0.name == "old" })?.value == .string("-> as postfix"))
		#expect(
			fields?.first(where: { $0.name == "replacement" })?.value
				== .string("either . to call a method, or whitespace to delimit a pointy block"))
		#expect(fields?.first(where: { $0.name == "when" })?.value == .string("in Raku"))
	}

	@Test("an arrow in front of a subscript is obsolete as well", arguments: ["$x->[0]", "$x->{'a'}", "$x->(1)"])
	func arrowBeforeSubscript(code: String) {
		#expect(failure(of: code, declared: methodFormVariables)?.typeName == "X::Obsolete", "parsing \(code)")
	}

	// MARK: An operator after a mark

	@Test("the routine of an operator may be called after a mark")
	func operatorAfterMark() throws {
		try expectParsed(TreeCase("$x.?&infix:<+>(1)", "(method? (var &infix:<+>) (var $x) (int 1))"), declared: methodFormVariables)
	}

	// MARK: Every element

	@Test("a marked call of a routine that asks about the whole list gets the elements as they are", arguments: [
		"@a».?&elems", "@a».*&elems",
	])
	func hyperWholeList(code: String) throws {
		let shown = try tree(code, declared: methodFormVariables)
		#expect(shown.hasPrefix("(call METAOP_HYPER_APPLY (var @a) (whatever-code 1 "), "parsing \(code): \(shown)")
	}

	static let hyperCases: [TreeCase] = [
		// The call hands the library the name or the code, for it to see
		// whether it asks about the whole list.
		TreeCase("@a».?foo", #"(call METAOP_HYPER_CALLED (var @a) (str "foo") (whatever-code 1 (method? foo (whatever-param 0))))"#),
		TreeCase("@a>>.*foo", #"(call METAOP_HYPER_CALLED (var @a) (str "foo") (whatever-code 1 (method* foo (whatever-param 0))))"#),
		TreeCase(
			"@a».+foo(1)", #"(call METAOP_HYPER_CALLED (var @a) (str "foo") (whatever-code 1 (method+ foo (whatever-param 0) (int 1))))"#),
		TreeCase("@a».?elems", #"(call METAOP_HYPER_CALLED (var @a) (str "elems") (whatever-code 1 (method? elems (whatever-param 0))))"#),
		TreeCase("@a».+elems", #"(call METAOP_HYPER_CALLED (var @a) (str "elems") (whatever-code 1 (method+ elems (whatever-param 0))))"#),
		TreeCase(
			#"@a».?"m"()"#, #"(call METAOP_HYPER_CALLED (var @a) (str "m") (whatever-code 2 (method? (whatever-param 1) (whatever-param 0))))"#),
		TreeCase("@a».*$n", "(call METAOP_HYPER_CALLED (var @a) (var $n) (whatever-code 1 (method* (var $n) (whatever-param 0))))"),
		// `&f` is declared here, so it is a routine of the program.
		TreeCase("@a».?&f", "(call METAOP_HYPER_CALLED (var @a) (var &f) (whatever-code 1 (method? (var &f) (whatever-param 0))))"),
		TreeCase("@a».?A::m", #"(call METAOP_HYPER_CALLED (var @a) (str "m") (whatever-code 1 (method? A::m (whatever-param 0))))"#),
		TreeCase("@a».=abs", "(call METAOP_HYPER_APPLY (var @a) (whatever-code 1 (method= abs (whatever-param 0))))"),
	]

	@Test("a marked call applied to every element is code handed to the library", arguments: MethodFormParserTests.hyperCases)
	func hyper(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	@Test("a list of candidates called on every element is not implemented", arguments: ["@a».@c", "@a».@c(1)"])
	func hyperCandidates(code: String) {
		#expect(failure(of: code, declared: methodFormVariables)?.typeName == "X::NYI", "parsing \(code)")
	}

	// MARK: A star

	static let starCases: [TreeCase] = [
		TreeCase("*.?foo", "(whatever-code 1 (method? foo (whatever-param 0)))"),
		TreeCase("*.*foo(1)", "(whatever-code 1 (method* foo (whatever-param 0) (int 1)))"),
		TreeCase("*.+foo", "(whatever-code 1 (method+ foo (whatever-param 0)))"),
		TreeCase(#"*.?"m"()"#, #"(whatever-code 1 (method? (str "m") (whatever-param 0)))"#),
		TreeCase("*.?$n", "(whatever-code 1 (method? (var $n) (whatever-param 0)))"),
		TreeCase("*.@c", "(whatever-code 1 (method (var @c) (whatever-param 0)))"),
	]

	@Test("a star in front of a marked call makes a routine", arguments: MethodFormParserTests.starCases)
	func star(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	// MARK: Strings

	static let stringCases: [TreeCase] = [
		TreeCase(#""$x.?foo()""#, "(interp (method? foo (var $x)))"),
		TreeCase(#""$x.*foo(1)""#, "(interp (method* foo (var $x) (int 1)))"),
		TreeCase(#""$x.+foo()""#, "(interp (method+ foo (var $x)))"),
		TreeCase(#""$x.?foo""#, #"(interp (var $x) ".?foo")"#),
		// In a string a colon behind the parentheses is text.
		TreeCase(#""$x.name(): $b""#, #"(interp (method name (var $x)) ": " (var $b))"#),
	]

	@Test("a marked call is read in a string when it has parentheses", arguments: MethodFormParserTests.stringCases)
	func inString(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	// MARK: Questions written like calls

	static let questionCases: [TreeCase] = [
		TreeCase("WHAT($x)", "(method WHAT (var $x))"),
		TreeCase("HOW($x)", "(method HOW (var $x))"),
		TreeCase("WHO($x)", "(method WHO (var $x))"),
		TreeCase("VAR($x)", "(method VAR (var $x))"),
		TreeCase("WHAT(1)", "(method WHAT (int 1))"),
		TreeCase("WHAT($x).^name", "(meta-method name (method WHAT (var $x)))"),
		TreeCase("WHICH($x)", "(call WHICH (var $x))"),
		TreeCase("WHERE($x)", "(call WHERE (var $x))"),
		TreeCase("WHAT($x, $a)", "(call WHAT (var $x) (var $a))"),
		TreeCase("WHAT(:a)", "(call WHAT (named a (name True)))"),
	]

	@Test("WHAT and its kin with one argument ask the argument", arguments: MethodFormParserTests.questionCases)
	func questions(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	static let declaredQuestionCases: [TreeCase] = [
		TreeCase("sub WHAT($v) { }\nWHAT($x)", "(call WHAT (var $x))"),
		TreeCase("my &HOW;\nHOW($x)", "(call HOW (var $x))"),
	]

	@Test("a program that declares the word calls its own routine", arguments: MethodFormParserTests.declaredQuestionCases)
	func declaredQuestions(_ testCase: TreeCase) throws {
		let shown = try tree(testCase.code, declared: methodFormVariables)
		#expect(shown.hasSuffix(testCase.tree), "parsing \(testCase.code.debugDescription): \(shown)")
	}

	@Test("the node of a question covers the whole call")
	func questionRanges() throws {
		let expression = try methodFormExpression("WHAT($x)")
		#expect(expression.range == SourceRange(0, 8))
		guard case .methodCall(let call) = expression.kind else {
			Issue.record("not a method call: \(expression.treeDescription)")
			return
		}
		#expect(call.nameRange == SourceRange(0, 4))
		#expect(call.invocant.range == SourceRange(5, 7))
		#expect(call.arguments.arguments.isEmpty)
	}
}

// MARK: - Refused forms

@Suite("Parser: refused forms of method calls")
struct MethodFormErrorParserTests {
	static let macroCases: [ClassFormErrorCase] = [
		markedQuestion("1.*WHAT", "*", position: 3),
		markedQuestion("$x.?WHAT", "?", position: 4),
		markedQuestion("1.+HOW", "+", position: 3),
		markedQuestion("$x.?WHO", "?", position: 4),
		markedQuestion("$x.*WHERE", "*", position: 4),
		markedQuestion("$x.+VAR", "+", position: 4),
		markedQuestion("$x.?REPR", "?", position: 4),
		markedQuestion("$x.*DEFINITE", "*", position: 4),
	]

	private static func markedQuestion(_ code: String, _ mark: String, position: Int) -> ClassFormErrorCase {
		let text = "Cannot use .\(mark) on a non-identifier method call"
		return ClassFormErrorCase(code, "X::Comp::AdHoc", ["payload": .string(text)], message: text, position: position)
	}

	@Test("no mark applies to a question the parser answers itself", arguments: MethodFormErrorParserTests.macroCases)
	func macros(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("the same applied to every element")
	func hyperMacro() {
		let rejected = failure(of: "@a».?WHAT", declared: methodFormVariables)
		#expect(rejected?.primary.message == "Cannot use .? on a non-identifier method call")
		#expect(rejected?.primary.position == 5)
	}

	private static let quotedMessage =
		"Quoted method name requires parenthesized arguments. If you meant to concatenate two strings, use '~'."

	static let quotedCases: [ClassFormErrorCase] = [
		quotedName(#"$x.?"m""#, position: 7),
		quotedName("$x.*'m'", position: 7),
		quotedName(#"$x.+"m": 4"#, position: 7),
	]

	private static func quotedName(_ code: String, position: Int) -> ClassFormErrorCase {
		ClassFormErrorCase(
			code, "X::Comp::AdHoc", ["payload": .string(quotedMessage)], message: quotedMessage, position: position)
	}

	@Test("a quoted name needs its parentheses", arguments: MethodFormErrorParserTests.quotedCases)
	func quoted(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	static let malformedCases: [ClassFormErrorCase] = [
		malformed("1.?^name", position: 2),
		malformed("5.? abs", position: 2),
		malformed("$x.?=abs", position: 3),
		malformed("$x.?", position: 3),
		malformed("$x.* ", position: 3),
	]

	private static func malformed(_ code: String, position: Int) -> ClassFormErrorCase {
		ClassFormErrorCase(
			code, "X::Syntax::Malformed", ["what": .string("postfix call")], message: "Malformed postfix call",
			position: position)
	}

	@Test("a name, a quoted name or a variable follows the mark at once", arguments: MethodFormErrorParserTests.malformedCases)
	func malformedCall(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("a marked call is not detached from its term: the message says which calls may be")
	func detached() {
		let rejected = failure(of: "5 .?abs")
		#expect(rejected?.typeName == "X::Syntax::Malformed")
		let what = "postfix call (only basic method calls that exclusively use a dot can be detached)"
		#expect(rejected?.primary.fields.first(where: { $0.name == "what" })?.value == .string(what))
		#expect(rejected?.primary.message == "Malformed \(what)")
	}

	@Test("a question the parser answers itself takes no arguments")
	func macroArguments() {
		let rejected = failure(of: "1.WHAT(1)")
		#expect(rejected?.typeName == "X::Syntax::Argument::MOPMacro")
		#expect(rejected?.primary.fields.first(where: { $0.name == "macro" })?.value == .string("WHAT"))
		#expect(rejected?.primary.message == "Cannot give arguments to WHAT")
		#expect(rejected?.primary.position == 2)
	}

	@Test("an assignment through every element with a mark is a malformed postfix")
	func hyperMarkedAssignment() {
		let rejected = failure(of: "@a».?=abs", declared: methodFormVariables)
		#expect(rejected?.typeName == "X::Syntax::Malformed")
		#expect(rejected?.primary.fields.first(where: { $0.name == "what" })?.value == .string("postfix"))
		#expect(rejected?.primary.message == "Malformed postfix")
	}

	@Test(".= does not take a mark or a private name", arguments: ["$x.=?abs", "$x.=!m"])
	func assigningForms(code: String) {
		#expect(failure(of: code) != nil, "parsing \(code)")
	}

	static let colonsCases: [ClassFormErrorCase] = [
		classQualified("$x.::", position: 3),
		classQualified("$x.::(1)", position: 3),
	]

	private static func classQualified(_ code: String, position: Int) -> ClassFormErrorCase {
		ClassFormErrorCase(
			code, "X::Syntax::Malformed", ["what": .string("class-qualified postfix call")],
			message: "Malformed class-qualified postfix call", position: position)
	}

	@Test("a type and a method follow .::", arguments: MethodFormErrorParserTests.colonsCases)
	func colons(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("a number in front of .:: is a number with a bare point")
	func numberBeforeColons() {
		#expect(failure(of: "5.::Int::abs")?.typeName == "X::Syntax::Number::IllegalDecimal")
	}

	@Test("a quoted name or a subscript does not stand between the type and the call", arguments: [
		#"$x.A::"m"()"#, "$x.R[3]::m",
	])
	func typeAndOther(code: String) {
		#expect(failure(of: code) != nil, "parsing \(code)")
	}

	@Test("a type in front of $. is not implemented")
	func attributeWithType() {
		#expect(failure(of: "class A { has $.x; method m { $.A::x } }")?.typeName == "X::NYI")
	}
}

// MARK: - Signatures of methods

@Suite("Parser: what a method signature may name")
struct MethodSignatureFormParserTests {
	@Test("%_ stands for the named arguments of a method that does not collect them", arguments: [
		"class A { method m { %_ } }", "class A { method m($x) { %_ } }", "class A { method m(*@a) { %_ } }",
		"class A { submethod s($x) { %_ } }", "role R { method m($x) { %_ } }",
	])
	func namedRestFree(code: String) throws {
		_ = try tree(code)
	}

	// Braces around `%_` are a block only where they are what makes the
	// variable; once the method has it, they hold a hash.
	static let namedRestBraceCases: [TreePartCase] = [
		TreePartCase("class A { method m { my $f = { %_ } } }", "(my $f (= (block"),
		TreePartCase("class A { method m { %_; my $f = { %_ } } }", "(my $f (= (hash"),
		TreePartCase("class A { method m(*%_) { my $f = { %_ } } }", "(my $f (= (hash"),
	]

	@Test("braces around %_ in a method", arguments: MethodSignatureFormParserTests.namedRestBraceCases)
	func namedRestBraces(_ testCase: TreePartCase) throws {
		let shown = try tree(testCase.code)
		#expect(shown.contains(testCase.part), "parsing \(testCase.code.debugDescription): \(shown)")
	}

	static let namedRestCases: [ClassFormErrorCase] = [
		namedRest("class A { method m(*%h) { %_ } }"),
		namedRest("class A { method m(*%) { %_ } }"),
		namedRest("class A { method m(|c) { %_ } }"),
		namedRest("class A { submethod s(*%h) { %_ } }"),
		namedRest("class A is hidden { method m($x) { %_ } }"),
	]

	private static func namedRest(_ code: String) -> ClassFormErrorCase {
		ClassFormErrorCase(
			code, "X::Signature::Placeholder", ["placeholder": .string("%_")],
			message: "Placeholder variable '%_' cannot override existing signature")
	}

	@Test("a method that has no %_ cannot name it", arguments: MethodSignatureFormParserTests.namedRestCases)
	func namedRestTaken(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("$. as a parameter of an ordinary method names the attribute")
	func accessorParameter() throws {
		#expect(try tree("class A { has $.x; method m($.x) { } }").contains("(method m "))
	}

	@Test("$. as a parameter needs an attribute of the class")
	func unknownAccessorParameter() {
		#expect(failure(of: "class A { method m($.nosuch) { } }")?.typeName == "X::Attribute::Undeclared")
	}

	static let virtualCallCases: [ClassFormErrorCase] = [
		virtualCall("class A { has $.x; submethod BUILD(:$.x) { } }"),
		virtualCall("class A { has $.x; submethod TWEAK($.x) { } }"),
		virtualCall("class A { has $.x; submethod s($.x) { } }"),
		virtualCall("class A { has $.x; submethod s(:$.x) { } }"),
	]

	private static func virtualCall(_ code: String) -> ClassFormErrorCase {
		ClassFormErrorCase(
			code, "X::Syntax::VirtualCall", ["call": .string("$.x")],
			message: "Virtual method call $.x may not be used on partially constructed object "
				+ "(maybe you mean $!x for direct attribute access here?)")
	}

	@Test("$. as a parameter of a submethod is a call on an object that is not built",
		arguments: MethodSignatureFormParserTests.virtualCallCases)
	func virtualCalls(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("self cannot be declared again as the invocant")
	func selfAsInvocant() {
		let rejected = failure(of: #"class A { method m(\self:) { } }"#)
		#expect(rejected?.typeName == "X::Redeclaration")
		#expect(rejected?.primary.fields.first(where: { $0.name == "symbol" })?.value == .string("self"))
		#expect(rejected?.primary.message == "Redeclaration of symbol 'self'.")
	}

	@Test("a comma may not follow the invocant marker")
	func commaAfterInvocant() {
		let rejected = failure(of: "class A { method m($me:, $x) { } }")
		#expect(rejected?.typeName == "X::Syntax::Malformed")
		#expect(rejected?.primary.fields.first(where: { $0.name == "what" })?.value == .string("parameter"))
		#expect(rejected?.primary.message == "Malformed parameter")
	}
}
