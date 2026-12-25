// Variables with the sigil `&`: their declarations, the twigil `*` on them,
// calls through them, and the names of operators written as routines
// (`&infix:<+>`).

import RakuKitSyntax
import Testing

private struct UnexpectedShape: Error {}

/// Parses a program and reports whether the environment knows the variable afterwards.
private func declares(_ code: String, _ sigil: Sigil, _ twigil: Twigil?, _ name: String) throws -> Bool {
	let environment = TestEnvironment(declared: syntaxVariables)
	_ = try Parser.parse(code, environment: environment)
	return environment.isDeclared(Variable(sigil: sigil, twigil: twigil, name: name, range: SourceRange(0, 0)))
}

/// The variable a program that is one variable is made of.
private func singleVariable(_ code: String) throws -> Variable {
	let statements = try parsedStatements(code)
	guard case .expression(let expression) = try #require(statements.first).kind,
		case .variable(let variable) = expression.kind
	else {
		throw UnexpectedShape()
	}
	return variable
}

@Suite("Variables with the sigil &: declarations")
struct CodeVariableDeclarationTests {
	@Test("a code variable is declared like any other variable and reported to the environment", arguments: [
		"my &x = { 1 }", "my &x;", "our &x = { 1 }", "my &x := { 1 }", "my &x = { 1 }, 2",
	])
	func declared(code: String) throws {
		let shown = try tree(code, declared: syntaxVariables)
		#expect(shown.hasPrefix("(my &x") || shown.hasPrefix("(our &x"), "\(shown)")
		#expect(try declares(code, .code, nil, "x"), "\(code)")
	}

	@Test("a declaration with an initializer that is a list keeps the whole list")
	func listInitializer() throws {
		let shown = try tree("my &f = { 1 }, 2", declared: syntaxVariables)
		#expect(shown.contains("(list ,"), "\(shown)")
	}

	@Test("a dynamic code variable is declared with its twigil")
	func dynamic() throws {
		let code = "my &*EXIT = -> $s { 7 }"
		#expect(try declares(code, .code, .dynamic, "EXIT"))
		#expect(try tree(code, declared: syntaxVariables).hasPrefix("(my &*EXIT"))
	}
}

@Suite("Variables with the sigil &: use")
struct CodeVariableUseTests {
	@Test("a declared code variable is read and called by its name, with a dot, or with the sigil", arguments: [
		("my &x = { 1 }; &x", "(var &x)"),
		("my &x = { 1 }; &x(5)", "(invoke (var &x)"),
		("my &x = { 1 }; &x.(5)", "(invoke (var &x)"),
		("my &x = { 1 }; x(4)", "(call x (int 4))"),
		("my &x = { 1 }; x 4", "(call x (int 4))"),
	] as [(String, String)])
	func use(code: String, last: String) throws {
		let shown = try tree(code, declared: syntaxVariables)
		let lastLine = String(shown.split(separator: "\n").last ?? "")
		#expect(lastLine.hasPrefix(last), "\(shown)")
	}

	@Test("a dynamic code variable needs no declaration")
	func dynamicWithoutDeclaration() throws {
		let shown = try tree("&*D()", declared: syntaxVariables)
		#expect(shown.hasPrefix("(invoke (var &*D)"), "\(shown)")
		let plain = try tree("&*D", declared: syntaxVariables)
		#expect(plain == "(var &*D)")
	}

	@Test("a package variable is qualified and is not the name of an operator")
	func qualified() throws {
		let variable = try singleVariable("$GLOBAL::x")
		#expect(variable.isQualified)
		#expect(!variable.isOperatorName)
	}
}

struct OperatorNameCase: Sendable, CustomTestStringConvertible {
	let code: String
	let text: String

	var testDescription: String { code }
}

@Suite("Variables with the sigil &: the names of operators")
struct OperatorNameParserTests {
	static let cases: [OperatorNameCase] = [
		OperatorNameCase(code: "&infix:<==>", text: "&infix:<==>"),
		OperatorNameCase(code: "&infix:< + >", text: "&infix:<+>"),
		OperatorNameCase(code: "&infix:«<=»", text: "&infix:«<=»"),
		OperatorNameCase(code: "&infix:<< <= >>", text: "&infix:«<=»"),
		OperatorNameCase(code: "&infix:<<+>>", text: "&infix:<+>"),
		OperatorNameCase(code: "&prefix:<->", text: "&prefix:<->"),
		OperatorNameCase(code: "&postfix:<++>", text: "&postfix:<++>"),
	]

	@Test("an operator written as a routine is a code variable whose name is the name of the operator", arguments: OperatorNameParserTests.cases)
	func name(testCase: OperatorNameCase) throws {
		let variable = try singleVariable(testCase.code)
		#expect(variable.sigil == .code)
		#expect(variable.text == testCase.text, "\(variable.text)")
		#expect(variable.isOperatorName)
		#expect(!variable.isQualified)
		#expect(variable.packageParts.isEmpty)
		#expect(variable.baseName == variable.name)
	}

	@Test("the range of the variable ends after the closing bracket")
	func range() throws {
		let variable = try singleVariable("&infix:<==>")
		#expect(variable.range == SourceRange(0, 11))
	}

	@Test("the bracket that closes the name is the first one, and the rest is more text")
	func firstClosingBracket() throws {
		let shown = try tree("&infix:<+>(2, 3)", declared: syntaxVariables)
		#expect(shown.hasPrefix("(invoke (var &infix:<+>)"), "\(shown)")
	}

	@Test("a symbol given as quoted text in brackets is known when the text is read")
	func quotedInBrackets() throws {
		let shown = try tree("&infix:['+']", declared: syntaxVariables)
		#expect(shown == "(var &infix:<+>)", "\(shown)")
	}

	// The environment of these tests runs no code, so it cannot tell what a
	// variable holds while the text is read.
	@Test("a symbol that interpolates a variable nobody can tell is too complex", arguments: [
		"&infix:<<$op>>", "&infix:«$op»",
	])
	func unknownValue(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables + ["$op"])
		#expect(rejected?.typeName == "X::Syntax::Extension::TooComplex", "parsing \(code)")
	}

	@Test("a category that is no operator category is not implemented yet", arguments: ["&nope:<+>", "&x:<y>"])
	func notImplemented(code: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a variable with the name of an operator declares that operator to the end of its block")
	func declaredOperator() throws {
		let known = try tree("my &infix:<+> = { }", declared: syntaxVariables)
		#expect(known == "(my &infix:<+> (= (hash)))", "\(known)")
		let inside = try tree("{ my &infix:<@@> = -> $a, $b { 5 }; 1 @@ 2 }", declared: syntaxVariables)
		#expect(inside.contains("(infix @@ (int 1) (int 2))"), "\(inside)")
		let after = failure(of: "{ my &infix:<@@> = -> $a, $b { 5 }; }; 1 @@ 2", declared: syntaxVariables)
		#expect(after?.primary.kind == .confused(reason: "Two terms in a row"))
	}
}
