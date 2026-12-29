// Tests of the parser for private methods: the calls with `!`, the
// declarations of `method !name`, the class or role a call stands in, and
// the calls and declarations that are refused.
//
// Classes of errors and their fields come from running the language.

import RakuKitSyntax
import Testing

/// The tree of the last statement of a method of a class, with `code` as its body.
private func treeInMethod(_ code: String) throws -> String {
	let program = "class A { method m { \(code) } }"
	let expression = try methodStatementExpression(try classStatement(program, method: 0))
	return expression.treeDescription
}

/// The last statement of a method of the class or role declared last.
/// - Parameter method: The index of the statement of the body that declares the method.
private func classStatement(_ program: String, method index: Int, enclosing: EnclosingObject? = nil) throws -> Statement {
	let body = try bodyStatements(program, enclosing: enclosing)
	let expression = try methodStatementExpression(body[index])
	guard case .method(let method) = expression.kind else {
		Issue.record("not a method: \(expression.treeDescription)")
		throw UnexpectedMethodForm()
	}
	return try #require(method.body.statements.last)
}

/// The statements of the body of the class or role declared last.
private func bodyStatements(_ program: String, enclosing: EnclosingObject? = nil) throws -> [Statement] {
	let environment = TestEnvironment(declared: methodFormVariables)
	environment.enclosing = enclosing
	let statements = try Parser.parse(program, environment: environment).statements
	let expression = try methodStatementExpression(try #require(statements.last))
	switch expression.kind {
	case .classDeclaration(let declaration):
		return declaration.body.statements
	case .roleDeclaration(let declaration):
		return declaration.body.statements
	default:
		Issue.record("not a class or role: \(expression.treeDescription)")
		throw UnexpectedMethodForm()
	}
}

private func privateCall(_ expression: Expr) throws -> PrivateMethodCall {
	guard case .privateMethodCall(let call) = expression.kind else {
		Issue.record("not a private call: \(expression.treeDescription)")
		throw UnexpectedMethodForm()
	}
	return call
}

/// The method declared by the first statement of the class or role declared last.
private func declaredMethod(_ program: String) throws -> MethodDeclaration {
	let expression = try methodStatementExpression(try #require(try bodyStatements(program).first))
	guard case .method(let method) = expression.kind else {
		Issue.record("not a method: \(expression.treeDescription)")
		throw UnexpectedMethodForm()
	}
	return method
}

// MARK: - Calls

@Suite("Parser: calls of private methods")
struct PrivateMethodParserTests {
	static let callCases: [TreeCase] = [
		TreeCase("self!p", "(method! p (self))"),
		TreeCase("self!p()", "(method! p (self))"),
		TreeCase("self!p(1, 2)", "(method! p (self) (int 1) (int 2))"),
		TreeCase("self!p: 1, 2", "(method! p (self) (int 1) (int 2))"),
		TreeCase("(self!p: 1)", "(group (method! p (self) (int 1)))"),
		TreeCase("self!p(:a)", "(method! p (self) (named a (name True)))"),
		TreeCase("self!p:a", "(method! p (self) (named a (name True)))"),
		TreeCase("$x!p", "(method! p (var $x))"),
		TreeCase(#"self!"b"()"#, #"(method! (str "b") (self))"#),
		TreeCase("my $n; self!\"$n\"(1)", "(method! (interp (var $n)) (self) (int 1))"),
		TreeCase("self!A::p", "(method! A::p (self))"),
		TreeCase("$x!Truster::get()", "(method! Truster::get (var $x))"),
		TreeCase("$x!A::B::p(3)", "(method! A::B::p (var $x) (int 3))"),
		TreeCase("self!p[1]", "(index (method! p (self)) (int 1))"),
		TreeCase("self!p.elems", "(method elems (method! p (self)))"),
		TreeCase("self!p!q", "(method! q (method! p (self)))"),
		TreeCase("my @a; @a»!p", "(call METAOP_HYPER_POSTFIX (whatever-code 1 (method! p (whatever-param 0))) (var @a))"),
		TreeCase(
			"my @a; @a>>!Klasa::p(3)",
			"(call METAOP_HYPER_POSTFIX (whatever-code 1 (method! Klasa::p (whatever-param 0) (int 3))) (var @a))"),
		TreeCase("*!p", "(whatever-code 1 (method! p (whatever-param 0)))"),
	]

	@Test("a mark and a name after a term call a private method", arguments: PrivateMethodParserTests.callCases)
	func calls(_ testCase: TreeCase) throws {
		#expect(try treeInMethod(testCase.code) == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}

	@Test("the result of a private call may stand on the left of an assignment")
	func assignable() throws {
		let shown = try treeInMethod("self!p = 5")
		#expect(shown.hasPrefix("(assign "), "\(shown)")
		#expect(shown.contains("(method! p (self))"), "\(shown)")
	}

	@Test("a type in front of the name is enough outside of every class and role", arguments: [
		TreeCase("$x!A::p", "(method! A::p (var $x))"),
		TreeCase("$x!A::p(1)", "(method! A::p (var $x) (int 1))"),
		TreeCase("$x!Nowhere::p", "(method! Nowhere::p (var $x))"),
	])
	func qualifiedOutside(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
		let expression = try methodFormExpression(testCase.code)
		#expect(try privateCall(expression).site == nil)
	}

	@Test("a private call is not interpolated; a block of the string runs it", arguments: [
		TreeCase(#""$x!p()""#, #"(interp (var $x) "!p()")"#),
		TreeCase(#""$x!p""#, #"(interp (var $x) "!p")"#),
	])
	func inString(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: methodFormVariables)
	}

	@Test("a block in a string holds a private call")
	func blockInString() throws {
		#expect(try treeInMethod(#""{self!p}""#).contains("(method! p (self))"))
	}

	@Test("the source ranges cover the call, the name and the type")
	func ranges() throws {
		let expression = try methodFormExpression("$x!A::m")
		#expect(expression.range == SourceRange(0, 7))
		let call = try privateCall(expression)
		#expect(call.invocant.range == SourceRange(0, 2))
		#expect(call.qualifier?.range == SourceRange(3, 4))
		#expect(call.nameRange == SourceRange(6, 7))
		#expect(call.arguments.arguments.isEmpty)
		let withArguments = try methodFormExpression("$x!A::m(1)")
		#expect(withArguments.range == SourceRange(0, 10))
	}

	// MARK: Where a call stands

	@Test("a call keeps the class it stands in")
	func siteOfClass() throws {
		let statement = try classStatement("class A { method m { self!p } }", method: 0)
		let call = try privateCall(try methodStatementExpression(statement))
		#expect(call.site?.name.text == "A")
		#expect(call.site?.isRole == false)
		#expect(call.method == .name("p"))
		#expect(call.qualifier == nil)
	}

	@Test("a call in a role says that it stands in a role")
	func siteOfRole() throws {
		let statement = try classStatement("role R { method m { self!p } }", method: 0)
		let call = try privateCall(try methodStatementExpression(statement))
		#expect(call.site?.name.text == "R")
		#expect(call.site?.isRole == true)
	}

	@Test("the innermost class is the site")
	func siteOfNestedClass() throws {
		let outer = try bodyStatements("class A { class B { method m { self!p } } }")
		let inner = try methodStatementExpression(try #require(outer.first))
		guard case .classDeclaration(let declaration) = inner.kind else {
			Issue.record("not a class: \(inner.treeDescription)")
			return
		}
		let method = try methodStatementExpression(try #require(declaration.body.statements.first))
		guard case .method(let node) = method.kind else {
			Issue.record("not a method: \(method.treeDescription)")
			return
		}
		let call = try privateCall(try methodStatementExpression(try #require(node.body.statements.last)))
		#expect(call.site?.name.text == "B")
	}

	@Test("a sub and the body of the class have the class as their site")
	func siteOfSubAndBody() throws {
		let body = try bodyStatements("class A { sub f($o) { $o!p }; $x!p }")
		let routine = try methodStatementExpression(try #require(body.first))
		guard case .routine(let declaration) = routine.kind else {
			Issue.record("not a routine: \(routine.treeDescription)")
			return
		}
		let inSub = try privateCall(try methodStatementExpression(try #require(declaration.body.statements.last)))
		#expect(inSub.site?.name.text == "A")
		let inBody = try privateCall(try methodStatementExpression(try #require(body.last)))
		#expect(inBody.site?.name.text == "A")
	}

	@Test("the default value of an attribute has the class as its site")
	func siteOfAttributeDefault() throws {
		let body = try bodyStatements("class A { has $.v = self!p }")
		let expression = try methodStatementExpression(try #require(body.first))
		guard case .attributeDeclaration(let attribute) = expression.kind else {
			Issue.record("not an attribute: \(expression.treeDescription)")
			return
		}
		let value = try #require(attribute.defaultValue)
		#expect(try privateCall(value.expression).site?.name.text == "A")
	}

	@Test("text compiled while a method runs stands in the class of that method", arguments: [false, true])
	func siteOfEnclosingObject(isRole: Bool) throws {
		let environment = TestEnvironment(declared: methodFormVariables)
		environment.enclosing = EnclosingObject(name: Name("K"), isRole: isRole)
		let statements = try Parser.parse("$x!p", environment: environment).statements
		let call = try privateCall(try methodStatementExpression(try #require(statements.last)))
		#expect(call.site?.name.text == "K")
		#expect(call.site?.isRole == isRole)
	}

	// MARK: Refused calls

	static let unqualifiedCases: [ClassFormErrorCase] = [
		unqualified("$x!p", position: 4),
		unqualified("$x!p(1)", position: 4),
		unqualified("$x!p: 1", position: 4),
		unqualified(#"$x!"p"()"#, position: 6),
		unqualified("sub f($o) { $o!p }", position: 16),
		unqualified("module M { $x!p }", position: 15),
		unqualified("{ $x!p }", position: 6),
	]

	private static func unqualified(_ code: String, position: Int) -> ClassFormErrorCase {
		ClassFormErrorCase(
			code, "X::Method::Private::Unqualified", ["method": .string("p")],
			message: "Calling private method 'p' must be fully qualified with the package containing that private method.",
			position: position)
	}

	@Test("outside of every class and role a private call names a type", arguments: PrivateMethodParserTests.unqualifiedCases)
	func unqualifiedCall(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("a private call on the topic is refused as a detached call")
	func withDotOnTheTopic() {
		let rejected = failure(of: "class A { method m { .!p } }")
		#expect(rejected?.typeName == "X::Syntax::Malformed")
		#expect(
			rejected?.primary.message
				== "Malformed postfix call (only basic method calls that exclusively use a dot can be detached)")
	}

	@Test("a private method is not called with a dot", arguments: ["self.!p", "$x.!p"])
	func withDot(code: String) {
		let rejected = failure(of: "class A { method m { \(code) } }")
		#expect(rejected?.typeName == "X::Syntax::Malformed", "parsing \(code)")
		#expect(rejected?.primary.message == "Malformed postfix call", "parsing \(code)")
	}

	@Test("space in front of the mark is no private call")
	func spaceBeforeMark() {
		#expect(failure(of: "class A { method m { self !p } }") != nil)
	}

	@Test("a quoted name of a private method needs parentheses")
	func quotedWithoutParentheses() {
		let message = "Quoted method name requires parenthesized arguments. If you meant to concatenate two strings, use '~'."
		let rejected = failure(of: #"class A { method m { self!"p" } }"#)
		#expect(rejected?.typeName == "X::Comp::AdHoc")
		#expect(rejected?.primary.message == message)
		#expect(rejected?.primary.position == 29)
	}
}

// MARK: - Declarations

@Suite("Parser: declarations of private methods")
struct PrivateMethodDeclarationParserTests {
	static let declarationCases: [TreeCase] = [
		TreeCase("class A { method !p() { } }", "(class A (block (method !p (sig) (block))))"),
		TreeCase("class A { method !p { } }", "(class A (block (method !p (block))))"),
		TreeCase("class A { submethod !p { } }", "(class A (block (submethod !p (block))))"),
		TreeCase("class A { multi method !p { } }", "(class A (block (multi method !p (block))))"),
		TreeCase("class A { only method !p { } }", "(class A (block (method !p (block))))"),
		TreeCase("role R { method !p { } }", "(role R (block (method !p (block))))"),
		TreeCase("class A { my method !p { } }", "(class A (block (my method p (block))))"),
		TreeCase("class A { our method !p { } }", "(class A (block (our method p (block))))"),
		TreeCase("class A { anon method !p { } }", "(class A (block (anon method p (block))))"),
	]

	@Test("the mark stands in front of the name in the tree", arguments: PrivateMethodDeclarationParserTests.declarationCases)
	func declarations(_ testCase: TreeCase) throws {
		#expect(try tree(testCase.code) == testCase.tree, "parsing \(testCase.code.debugDescription)")
	}

	@Test("the node has the name without the mark and a flag of its own")
	func node() throws {
		let method = try declaredMethod("class A { method !p() { } }")
		#expect(method.isPrivate)
		#expect(method.name == "p")
		#expect(method.nameRange == SourceRange(18, 19))
		#expect(try declaredMethod("class A { proto method !p($x) {*} }").isPrivate)
		#expect(try declaredMethod("class A { submethod !p { } }").isPrivate)
		#expect(try declaredMethod("class A { method p { } }").isPrivate == false)
	}

	@Test("a method with a declarator or after anon is not private", arguments: [
		"class A { my method !p { } }", "class A { our method !p { } }", "class A { anon method !p { } }",
	])
	func notPrivate(code: String) throws {
		#expect(try declaredMethod(code).isPrivate == false)
	}

	@Test("my method !name declares a routine of the block")
	func lexicalSymbol() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse("class A { my method !p { } }", environment: environment)
		#expect(environment.declaredRoutines.map { $0.name.text } == ["p"])
	}

	@Test("a private method shares no name with a method, an accessor or an attribute", arguments: [
		"class A { method p { }; method !p { } }",
		"class A { has $.p; method !p { } }",
		"class A { has $!p; method !p { } }",
		"class A { multi method p { }; method !p { } }",
		"class A { method !p { }; method q { }; method !q { } }",
		"class A { method !p { }; class B { method !p { } } }",
	])
	func ownNames(code: String) throws {
		_ = try tree(code)
	}

	@Test("a private method outside of a class is useless but allowed")
	func mainline() throws {
		var parser = Parser(source: Source("method !p { }"), environment: TestEnvironment())
		_ = try parser.parseProgram()
		#expect(parser.worries.count == 1)
	}

	static let duplicateCases: [ClassFormErrorCase] = [
		duplicate("class A { method !p() { }; method !p() { } }", "A", position: 35),
		duplicate("class A { multi method !p { }; multi method !p { } }", "A", position: 45),
		duplicate("class A { multi method !p { }; method !p { } }", "A", position: 39),
		duplicate("class A { method !p { }; submethod !p { } }", "A", position: 36),
		duplicate("role R { method !p { }; method !p { } }", "R", position: 32),
		duplicate("class A { class B { method !p { }; method !p { } } }", "A::B", position: 43),
	]

	private static func duplicate(_ code: String, _ package: String, position: Int) -> ClassFormErrorCase {
		let text = "Private method 'p' already declared in package \(package)"
		return ClassFormErrorCase(code, "X::Comp::AdHoc", ["payload": .string(text)], message: text, position: position)
	}

	@Test("a second private method of a name is refused", arguments: PrivateMethodDeclarationParserTests.duplicateCases)
	func duplicates(_ testCase: ClassFormErrorCase) {
		expectClassFormRefused(testCase)
	}

	@Test("a proto and a candidate of a private method are two declarations", arguments: [
		"class A { proto method !p {*}; multi method !p { } }",
		"class A { multi method !p { }; proto method !p {*} }",
	])
	func protoAndCandidate(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Comp::AdHoc", "parsing \(code)")
		#expect(rejected?.primary.message == "Private method 'p' already declared in package A", "parsing \(code)")
	}

	@Test("augment cannot declare a private method the class has")
	func augmented() {
		let rejected = failure(
			of: "use MONKEY-TYPING; class A { method !p { } }; augment class A { method !p { } }")
		#expect(rejected?.primary.message == "Private method 'p' already declared in package A")
	}

	@Test("the mark of a method of the metaobject is not the mark of a private method")
	func metaobjectMethod() throws {
		#expect(try tree("class A { method ^m($o) { } }") == "(class A (block (method ^m (sig (param $o)) (block))))")
	}
}
