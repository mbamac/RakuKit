// Tests of the parser for the rarer forms of signatures: the semicolons,
// type captures, `is required`, twigils, parameters without a sigil,
// nested signatures, shapes, literals, what follows `-->`, the
// `parameters` pragma, the errors of declarations, warnings and stubs.
//
// Expected trees are written by hand from the description of the text form;
// classes and messages of errors come from running the language.

import RakuKitSyntax
import Testing

private struct SignatureShapeProbeFailure: Error {}

private let signatureFormVariables = syntaxVariables + ["$n"]

private func routineSignature(_ code: String, environment: TestEnvironment? = nil) throws -> Signature {
	let program = try Parser.parse(code, environment: environment ?? TestEnvironment(declared: signatureFormVariables))
	for statement in program.statements {
		if case .expression(let expression) = statement.kind, case .routine(let declaration) = expression.kind,
			let signature = declaration.signature
		{
			return signature
		}
	}
	Issue.record("no routine with a signature: \(program.treeDescription)")
	throw SignatureShapeProbeFailure()
}

private func fieldValue(_ code: String, _ name: String) -> SyntaxError.FieldValue? {
	failure(of: code)?.primary.fields.first(where: { $0.name == name })?.value
}

private func expectError(_ errorCase: SignatureErrorCase, sourceLocation: SourceLocation = #_sourceLocation) {
	let rejected = failure(of: errorCase.code, sourceLocation: sourceLocation)
	#expect(rejected?.typeName == errorCase.typeName, "parsing \(errorCase.code)", sourceLocation: sourceLocation)
	if let message = errorCase.message {
		#expect(rejected?.primary.message == message, "parsing \(errorCase.code)", sourceLocation: sourceLocation)
	}
}

/// Code that is refused, with the class and, when given, the whole message.
struct SignatureErrorCase: Sendable, CustomTestStringConvertible {
	let code: String
	let typeName: String
	let message: String?

	init(_ code: String, _ typeName: String, _ message: String? = nil) {
		self.code = code
		self.typeName = typeName
		self.message = message
	}

	var testDescription: String {
		code.debugDescription
	}
}

/// A default written as a literal of a type the parameter never accepts.
struct LiteralDefaultCase: Sendable, CustomTestStringConvertible {
	let code: String
	let got: SyntaxError.FieldValue
	let expected: String
	/// The value as the message shows it.
	let shown: String

	var testDescription: String {
		code.debugDescription
	}
}

// MARK: - Semicolons

@Suite("Parser: semicolons in a signature")
struct SignatureSemicolonParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("sub f($a;; $b) { }", "(sub f (sig (param $a) ;; (param $b)) (block))"),
		TreeCase("sub f(;; $a) { }", "(sub f (sig ;; (param $a)) (block))"),
		TreeCase("sub f($a, $b;;) { }", "(sub f (sig (param $a) (param $b) ;;) (block))"),
		TreeCase("sub f($a; $b) { }", "(sub f (sig (param $a) (param $b)) (block))"),
		TreeCase("-> $a;; $b { }", "(arrow (sig (param $a) ;; (param $b)) (block))"),
		TreeCase("-> $a; $b { }", "(arrow (sig (param $a) (param $b)) (block))"),
	]

	@Test("two semicolons mark the end of what multi looks at, one is a comma", arguments: SignatureSemicolonParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the count of parameters in front of the two semicolons leaves the invocant out")
	func count() throws {
		#expect(try routineSignature("sub f($a, $b;; $b2) { }").multiInvocantCount == 2)
		#expect(try routineSignature("sub f(;; $a) { }").multiInvocantCount == 0)
		#expect(try routineSignature("sub f($a, $b) { }").multiInvocantCount == nil)
	}

	static let errorCases: [SignatureErrorCase] = [
		SignatureErrorCase("sub f($a;; $b;; $c) { }", "X::Comp::AdHoc", "Can only specify ';;' once in a signature"),
		SignatureErrorCase("-> $a;; $b;; $c { }", "X::Comp::AdHoc", "Can only specify ';;' once in a signature"),
	]

	@Test("the two semicolons are written once", arguments: SignatureSemicolonParserTests.errorCases)
	func twice(_ errorCase: SignatureErrorCase) {
		expectError(errorCase)
	}
}

// MARK: - Type captures

@Suite("Parser: type captures")
struct SignatureCaptureParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("sub f(::T $a) { }", "(sub f (sig (param ::T $a)) (block))"),
		TreeCase("sub f(::T) { }", "(sub f (sig (param ::T anonymous)) (block))"),
		TreeCase("sub f(::T Int $a) { }", "(sub f (sig (param Int ::T $a)) (block))"),
		TreeCase("sub f(Int ::T $a) { }", "(sub f (sig (param Int ::T $a)) (block))"),
		TreeCase("sub f(::T T $a) { }", "(sub f (sig (param T ::T $a)) (block))"),
		TreeCase("sub f(::T $a, T $b) { }", "(sub f (sig (param ::T $a) (param T $b)) (block))"),
		TreeCase("sub f(::T $?) { }", "(sub f (sig (param ::T anonymous?)) (block))"),
		TreeCase("sub f(::T \\a) { }", "(sub f (sig (param ::T \\a)) (block))"),
		TreeCase("-> ::T $x { }", "(arrow (sig (param ::T $x)) (block))"),
	]

	@Test("a captured type stands beside a type and a variable", arguments: SignatureCaptureParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a signature tells the environment the captured name")
	func declared() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse("sub f(::T $a) { }", environment: environment)
		#expect(environment.declaredTypeCaptures.map(\.name.text) == ["T"])
	}

	@Test("the class around stands as ::?CLASS in a method")
	func compileTimeClass() throws {
		let shown = try tree("class C { method m(::?CLASS $x) { } }")
		#expect(shown.contains("(sig (param ::?CLASS $x))"), "\(shown)")
	}

	static let secondCases = ["sub f(::T $a, ::T $b) { }", "sub f(::T, ::T) { }", "-> ::T $a, ::T { }"]

	@Test("a name is captured once in a signature", arguments: SignatureCaptureParserTests.secondCases)
	func second(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Redeclaration", "parsing \(code)")
		#expect(rejected?.primary.message == "Redeclaration of symbol 'T'.", "parsing \(code)")
		#expect(fieldValue(code, "symbol") == .string("T"), "parsing \(code)")
		#expect(fieldValue(code, "what") == .string("symbol"), "parsing \(code)")
	}

	@Test("the same name may be captured again by another signature")
	func otherSignature() throws {
		_ = try Parser.parse("sub f(::T $a) { }; sub g(::T $a) { }", environment: TestEnvironment())
	}
}

// MARK: - Marks, twigils and parameters without a sigil

@Suite("Parser: marks, twigils and parameters without a sigil")
struct SignatureMarkParserTests {
	static let requiredCases: [TreeCase] = [
		TreeCase("sub f(:$a is required) { }", "(sub f (sig (param :a $a!)) (block))"),
		TreeCase("sub f($a is required) { }", "(sub f (sig (param $a!)) (block))"),
		TreeCase("sub f($a? is required) { }", "(sub f (sig (param $a!)) (block))"),
		TreeCase("sub f(:$a is required is copy) { }", "(sub f (sig (param :a $a! is copy)) (block))"),
	]

	@Test("is required says what the mark says and leaves no trait", arguments: SignatureMarkParserTests.requiredCases)
	func required(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	static let twigilCases = [
		"class C { has $!a; method m($!a) { } }",
		"class C { has $!a; method m(:$!a) { } }",
		"class C { has $.a; method m($.a) { } }",
		"class C { has $!a; method m($.a) { } }",
	]

	@Test("an attribute can be a parameter of a method", arguments: SignatureMarkParserTests.twigilCases)
	func attribute(code: String) throws {
		_ = try Parser.parse(code, environment: TestEnvironment())
	}

	@Test("an attribute parameter keeps its twigil and is not a variable of the method")
	func attributeTree() throws {
		let environment = TestEnvironment()
		let program = try Parser.parse("class C { has $!a; method m(:$!a) { } }", environment: environment)
		#expect(program.treeDescription.contains("(sig (param :a $!a))"), "\(program.treeDescription)")
		#expect(!environment.declarationLog.contains("param $!a"))
	}

	static let attributeErrorCases: [SignatureErrorCase] = [
		SignatureErrorCase("sub f($!a) { }", "X::Syntax::NoSelf", "Variable $!a used where no 'self' is available"),
		SignatureErrorCase("sub f($.a) { }", "X::Syntax::NoSelf", "Variable $.a used where no 'self' is available"),
		SignatureErrorCase("class C { method m($!nope) { } }", "X::Attribute::Undeclared", "Attribute $!nope not declared in class C"),
	]

	@Test("an attribute parameter needs the attribute", arguments: SignatureMarkParserTests.attributeErrorCases)
	func attributeErrors(_ errorCase: SignatureErrorCase) {
		expectError(errorCase)
	}

	static let twigilErrorCases: [SignatureErrorCase] = [
		SignatureErrorCase("sub f($:a) { }", "X::Parameter::Placeholder", "Named placeholder variables like '$:a' are not allowed in signatures.\nDid you mean: ':$a' ?"),
		SignatureErrorCase("sub f($^a) { }", "X::Parameter::Placeholder"),
		SignatureErrorCase("sub f(@^a) { }", "X::Parameter::Placeholder"),
		SignatureErrorCase("sub f($?a) { }", "X::Parameter::Twigil", "Parameters with a '?' twigil, like '$?a', are not allowed in\nsignatures."),
		SignatureErrorCase("sub f($=a) { }", "X::Parameter::Twigil", "Parameters with a '=' twigil, like '$=a', are not allowed in\nsignatures."),
		SignatureErrorCase("sub f($~a) { }", "X::Parameter::Twigil", "Parameters with a '~' twigil, like '$~a', are not allowed in\nsignatures."),
	]

	@Test("twigils that do not belong in a signature", arguments: SignatureMarkParserTests.twigilErrorCases)
	func twigilErrors(_ errorCase: SignatureErrorCase) {
		expectError(errorCase)
	}

	@Test("the placeholder and twigil errors name the parameter")
	func twigilFields() {
		#expect(fieldValue("sub f($:a) { }", "type") == .string("named"))
		#expect(fieldValue("sub f($:a) { }", "parameter") == .string("$:a"))
		#expect(fieldValue("sub f($:a) { }", "right") == .string(":$a"))
		#expect(fieldValue("sub f($^a) { }", "type") == .string("positional"))
		#expect(fieldValue("sub f($^a) { }", "parameter") == .string("$^a"))
		#expect(fieldValue("sub f($?a) { }", "twigil") == .string("?"))
		#expect(fieldValue("sub f($?a) { }", "parameter") == .string("$?a"))
	}

	static let sigillessCases: [TreeCase] = [
		TreeCase("sub f(+a) { }", "(sub f (sig (param +\\a)) (block))"),
		TreeCase("sub f(+\\a) { }", "(sub f (sig (param +\\a)) (block))"),
		TreeCase("sub f(*\\a) { }", "(sub f (sig (param *\\a)) (block))"),
		TreeCase("sub f(\\) { }", "(sub f (sig (param \\)) (block))"),
		TreeCase("sub f(*$f) { }", "(sub f (sig (param *$f)) (block))"),
		TreeCase("sub f(*$f, *$s, *@r) { }", "(sub f (sig (param *$f) (param *$s) (param *@r)) (block))"),
		TreeCase("sub f(&:(Int)) { }", "(sub f (sig (param & (accepts (sig (param Int anonymous))))) (block))"),
		TreeCase("sub f(&c:(Int --> Str)) { }", "(sub f (sig (param &c (accepts (sig (param Int anonymous) (returns Str))))) (block))"),
	]

	@Test("parameters without a sigil, scalars that collect and code with a signature", arguments: SignatureMarkParserTests.sigillessCases)
	func sigilless(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	static let orderErrorCases: [SignatureErrorCase] = [
		SignatureErrorCase("sub f(*@a, *$f) { }", "X::Parameter::WrongOrder", "Cannot put required parameter $f after variadic parameters"),
		SignatureErrorCase("sub f($a?, *$f) { }", "X::Parameter::WrongOrder", "Cannot put required parameter $f after optional parameters"),
		SignatureErrorCase("sub f(*$f = 5) { }", "X::Parameter::Default", "Cannot put default on slurpy parameter $f"),
		SignatureErrorCase("sub f(*$f?) { }", "X::Syntax::Malformed", "Malformed parameter"),
	]

	@Test("a scalar that collects stands among the required parameters", arguments: SignatureMarkParserTests.orderErrorCases)
	func scalarCollecting(_ errorCase: SignatureErrorCase) {
		expectError(errorCase)
	}

	static let codeTypeCases: [SignatureErrorCase] = [
		SignatureErrorCase("sub f(Int &b:(--> Bool)) { }", "X::Redeclaration", "Redeclaration of return type for '&b' (previous return type was Int)."),
		SignatureErrorCase("sub f(Int &:(--> Bool)) { }", "X::Redeclaration"),
	]

	@Test("what code gives back is said once", arguments: SignatureMarkParserTests.codeTypeCases)
	func codeType(_ errorCase: SignatureErrorCase) {
		expectError(errorCase)
	}

	@Test("a colon alone says that there is an invocant")
	func markerOnly() throws {
		#expect(try tree(":($:)") == "(signature (sig (invocant anonymous)))")
		let shown = try tree("class C { method m($: $x) { } }")
		#expect(shown.contains("(sig (invocant anonymous) (param $x))"), "\(shown)")
	}
}

// MARK: - Nested signatures and shapes

@Suite("Parser: signatures behind a parameter and shapes")
struct SignatureShapeParserTests {
	static let nestedCases: [TreeCase] = [
		TreeCase("sub f(*@ ($?)) { }", "(sub f (sig (param *@ (sig (param anonymous?)))) (block))"),
		TreeCase("sub f(*@a ($x)) { }", "(sub f (sig (param *@a (sig (param $x)))) (block))"),
		TreeCase("sub f(*%h (:$a)) { }", "(sub f (sig (param *%h (sig (param :a $a)))) (block))"),
		TreeCase("sub f(|c ($a)) { }", "(sub f (sig (param |\\c (sig (param $a)))) (block))"),
		TreeCase("sub f(| ($a)) { }", "(sub f (sig (param |anonymous (sig (param $a)))) (block))"),
	]

	@Test("a signature behind a parameter that collects arguments", arguments: SignatureShapeParserTests.nestedCases)
	func nested(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	static let shapeCases: [TreeCase] = [
		TreeCase("sub f(@a[3]) { }", "(sub f (sig (param @a (shape (int 3)))) (block))"),
		TreeCase("sub f(@a[2,2]) { }", "(sub f (sig (param @a (shape (int 2) (int 2)))) (block))"),
		TreeCase("sub f(@a[2;2]) { }", "(sub f (sig (param @a (shape (int 2) (int 2)))) (block))"),
		TreeCase("sub f(@a[*]) { }", "(sub f (sig (param @a (shape (term *)))) (block))"),
		TreeCase("sub f(@[4,*]) { }", "(sub f (sig (param @ (shape (int 4) (term *)))) (block))"),
		TreeCase("sub f($n, @a[$n]) { }", "(sub f (sig (param $n) (param @a (shape (var $n)))) (block))"),
		TreeCase("sub f(@a[3] [$x]) { }", "(sub f (sig (param @a (shape (int 3)) (unpack-list (sig (param $x))))) (block))"),
		TreeCase("sub f(@a ($x)) { }", "(sub f (sig (param @a (sig (param $x)))) (block))"),
		TreeCase("sub f(@a [3]) { }", "(sub f (sig (param @a (unpack-list (sig (param Int literal (where (int 3))))))) (block))"),
		TreeCase("sub f(@a [$x]) { }", "(sub f (sig (param @a (unpack-list (sig (param $x))))) (block))"),
	]

	@Test("attached brackets give sizes, brackets after space a signature", arguments: SignatureShapeParserTests.shapeCases)
	func shapes(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: signatureFormVariables)
	}

	private static let reserved = "Shape declaration with () is reserved;\n  please use whitespace if you meant a subsignature for unpacking,\n  or use the :() form if you meant to add signature info to the function's type"
	private static let notYet = "Shape declaration is not yet implemented; please use whitespace if you meant something else"

	static let shapeErrorCases: [SignatureErrorCase] = [
		SignatureErrorCase("sub f(@a[]) { }", "X::Syntax::Malformed", "Malformed parameter"),
		SignatureErrorCase("sub f(@a($x)) { }", "X::Comp::AdHoc", reserved),
		SignatureErrorCase("sub f($a($x)) { }", "X::Comp::AdHoc", reserved),
		SignatureErrorCase("sub f(%h{Int}) { }", "X::Comp::AdHoc", notYet),
		SignatureErrorCase("sub f(%h{}) { }", "X::Comp::AdHoc", notYet),
		SignatureErrorCase("sub f(%h<a>) { }", "X::Comp::AdHoc", notYet),
		SignatureErrorCase("sub f(%{Int}) { }", "X::Comp::AdHoc", notYet),
		SignatureErrorCase("sub f(%h {Int}) { }", "X::Syntax::Missing"),
		SignatureErrorCase("sub f(@a [*]) { }", "X::Syntax::Malformed", "Malformed parameter"),
		SignatureErrorCase("sub f(@a [4,*]) { }", "X::Syntax::Malformed", "Malformed parameter"),
		SignatureErrorCase("sub f(@a[$zz]) { }", "X::Undeclared"),
	]

	@Test("shapes that cannot be written", arguments: SignatureShapeParserTests.shapeErrorCases)
	func shapeErrors(_ errorCase: SignatureErrorCase) {
		expectError(errorCase)
	}
}

// MARK: - Literals

@Suite("Parser: literals as parameters")
struct SignatureLiteralParameterParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("sub f(3) { }", "(sub f (sig (param Int literal (where (int 3)))) (block))"),
		TreeCase("sub f(-3) { }", "(sub f (sig (param Int literal (where (prefix - (int 3))))) (block))"),
		TreeCase("sub f(\"x\") { }", "(sub f (sig (param Str literal (where (str \"x\")))) (block))"),
		TreeCase("sub f(1.5) { }", "(sub f (sig (param Rat literal (where (rat 1.5)))) (block))"),
		TreeCase("sub f(1e0) { }", "(sub f (sig (param Num literal (where (num 1e0)))) (block))"),
		TreeCase("sub f(True) { }", "(sub f (sig (param literal (where (name True)))) (block))"),
	]

	@Test("a literal is a parameter without a variable", arguments: SignatureLiteralParameterParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	static let typeCases: [(String, String)] = [
		("sub f(\u{BD}) { }", "Rat"), ("sub f(\u{221E}) { }", "Num"), ("sub f(Inf) { }", "Num"), ("sub f(-Inf) { }", "Num"),
		("sub f(NaN) { }", "Num"), ("sub f(pi) { }", "Num"), ("sub f(\u{3C0}) { }", "Num"), ("sub f(tau) { }", "Num"),
		("sub f(e) { }", "Num"), ("sub f(<1/2>) { }", "Rat"), ("sub f(<1+2i>) { }", "Complex"),
	]

	@Test("the kind of the literal gives the type of the parameter", arguments: SignatureLiteralParameterParserTests.typeCases)
	func types(code: String, type: String) throws {
		let parameter = try #require(try routineSignature(code).parameters.first)
		#expect(parameter.isLiteral, "parsing \(code)")
		#expect(parameter.variable == nil, "parsing \(code)")
		#expect(parameter.type?.text == type, "parsing \(code)")
	}

	@Test("a word in angle brackets that is no fraction and no complex number is no parameter", arguments: [
		"sub f(<1.2>) { }", "sub f(<42>) { }", "sub f(<abc>) { }",
	])
	func quotedWord(code: String) {
		#expect(failure(of: code)?.typeName == "X::Syntax::Missing", "parsing \(code)")
	}
}

// MARK: - Warnings

@Suite("Parser: warnings of signatures")
struct SignatureWarningParserTests {
	private static func text(_ word: String, _ outcome: String) -> String {
		"Literal values in signatures are smartmatched against and smartmatch with `\(word)` will always \(outcome). Use the `where` clause instead."
	}

	static let warningCases: [(String, String)] = [
		("sub f(True) { }", text("True", "succeed")),
		("sub f(False) { }", text("False", "fail")),
		(":(True)", text("True", "succeed")),
		("-> False { }", text("False", "fail")),
	]

	@Test("a Bool value as a parameter warns", arguments: SignatureWarningParserTests.warningCases)
	func warns(code: String, message: String) throws {
		var parser = Parser(source: Source(code), environment: TestEnvironment())
		_ = try parser.parseProgram()
		#expect(parser.worries.map(\.message) == [message], "parsing \(code)")
	}

	static let quietCases = ["sub f(Bool) { }", "-> $x where True { }", "sub f(Bool $x) { }", "sub f(3) { }"]

	@Test("other parameters do not warn", arguments: SignatureWarningParserTests.quietCases)
	func quiet(code: String) throws {
		var parser = Parser(source: Source(code), environment: TestEnvironment())
		_ = try parser.parseProgram()
		#expect(parser.worries.isEmpty, "parsing \(code)")
	}
}

// MARK: - What follows the arrow

@Suite("Parser: the value and the type after the arrow")
struct SignatureReturnValueParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("sub f(--> Int) { }", "(sub f (sig (returns Int)) (block))"),
		TreeCase("sub f(--> 5) { }", "(sub f (sig (returns-value (int 5))) (block))"),
		TreeCase("sub f(--> \"x\") { }", "(sub f (sig (returns-value (str \"x\"))) (block))"),
		TreeCase("sub f(--> 1.5) { }", "(sub f (sig (returns-value (rat 1.5))) (block))"),
		TreeCase("sub f(--> 1e3) { }", "(sub f (sig (returns-value (num 1e3))) (block))"),
		TreeCase("sub f($a = 1 --> Int) { }", "(sub f (sig (param $a (= (int 1))) (returns Int)) (block))"),
		TreeCase("sub f($a where 5 --> 6) { }", "(sub f (sig (param $a (where (int 5))) (returns-value (int 6))) (block))"),
		TreeCase("sub f($a --> Int) { }", "(sub f (sig (param $a) (returns Int)) (block))"),
		TreeCase("-> $a --> Int { }", "(arrow (sig (param $a) (returns Int)) (block))"),
		TreeCase("-> --> 5 { }", "(arrow (sig (returns-value (int 5))) (block))"),
	]

	@Test("a type or a value ends a signature", arguments: SignatureReturnValueParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	static let valueCases = [
		"sub f(--> Nil) { }", "sub f(--> True) { }", "sub f(--> Empty) { }", "sub f(--> pi) { }",
		"sub f(--> Inf) { }", "sub f(--> <1+2i>) { }", "sub f(--> \u{BD}) { }",
	]

	@Test("a name of a value and a word for a number are values, not types", arguments: SignatureReturnValueParserTests.valueCases)
	func values(code: String) throws {
		let signature = try routineSignature(code)
		#expect(signature.returnValue != nil, "parsing \(code)")
		#expect(signature.returnType == nil, "parsing \(code)")
	}

	@Test("a variable after the arrow is declared in the routine")
	func variable() throws {
		let environment = TestEnvironment()
		let signature = try routineSignature("sub f(--> $result) { $result = 1 }", environment: environment)
		#expect(signature.returnValue?.variable?.text == "$result")
		#expect(environment.declarationLog.contains("my $result"))
	}

	private static let malformed = "Malformed return value"
	private static let onlyAtEnd = "Malformed return value (return constraints only allowed at the end of the signature)"

	static let errorCases: [SignatureErrorCase] = [
		SignatureErrorCase("sub f(--> -3) { }", "X::Syntax::Malformed", malformed),
		SignatureErrorCase("sub f(--> <42>) { }", "X::Syntax::Malformed", malformed),
		SignatureErrorCase("sub f(--> <a b>) { }", "X::Syntax::Malformed", malformed),
		SignatureErrorCase("sub f(--> (1,2)) { }", "X::Syntax::Malformed", malformed),
		SignatureErrorCase("sub f(--> [1,2]) { }", "X::Syntax::Malformed", malformed),
		SignatureErrorCase("sub f($a -->) { }", "X::Syntax::Malformed", malformed),
		SignatureErrorCase("sub f(--> Int --> Str) { }", "X::Syntax::Malformed", malformed),
		SignatureErrorCase("sub f(--> 1+2) { }", "X::Syntax::Malformed", onlyAtEnd),
		SignatureErrorCase("sub f(--> Int, $a) { }", "X::Syntax::Malformed", onlyAtEnd),
		SignatureErrorCase("sub f($a --> Int $b) { }", "X::Syntax::Malformed", onlyAtEnd),
		SignatureErrorCase("sub f(--> Foo) { }", "X::Undeclared", "Type 'Foo' is not declared"),
		SignatureErrorCase("sub f(--> Int:foo) { }", "X::InvalidTypeSmiley"),
	]

	@Test("what cannot stand after the arrow", arguments: SignatureReturnValueParserTests.errorCases)
	func errors(_ errorCase: SignatureErrorCase) {
		expectError(errorCase)
	}

	private static func noArguments(_ value: String) -> String {
		"No return arguments allowed when return value \(value) is already specified in the signature"
	}

	static let refusedCases: [SignatureErrorCase] = [
		SignatureErrorCase("sub f(--> 5) { return 3 }", "X::Comp::AdHoc", noArguments("5")),
		SignatureErrorCase("sub f(--> 5) { return(1) }", "X::Comp::AdHoc", noArguments("5")),
		SignatureErrorCase("sub f(--> 5) { return Nil }", "X::Comp::AdHoc", noArguments("5")),
		SignatureErrorCase("sub f(--> 5) { return () }", "X::Comp::AdHoc", noArguments("5")),
		SignatureErrorCase("sub f(--> 5) { return |() }", "X::Comp::AdHoc", noArguments("5")),
		SignatureErrorCase("sub f(--> 5) { if 1 { return 3 } }", "X::Comp::AdHoc", noArguments("5")),
		SignatureErrorCase("sub f(--> 5) { { return 3 } }", "X::Comp::AdHoc", noArguments("5")),
		SignatureErrorCase("sub f(--> \"x\") { return 3 }", "X::Comp::AdHoc", noArguments("\"x\"")),
		SignatureErrorCase("sub f(--> Nil) { return 1 }", "X::Comp::AdHoc", noArguments("Nil")),
		SignatureErrorCase("-> --> 5 { return 3 }", "X::Comp::AdHoc", noArguments("5")),
		SignatureErrorCase("class C { method m(--> 5) { return 3 } }", "X::Comp::AdHoc", noArguments("5")),
	]

	@Test("return with a value beside a value after the arrow is refused", arguments: SignatureReturnValueParserTests.refusedCases)
	func returnRefused(_ errorCase: SignatureErrorCase) {
		expectError(errorCase)
	}

	static let allowedCases = [
		"sub f(--> 5) { return }",
		"sub f(--> 5) { return; }",
		"sub f(--> 5) { sub g { return 3 }; g() }",
		"sub f(--> 5) { -> { return 3 } }",
		"sub f(--> 5) { &return(3) }",
		"sub f(--> Int) { return 3 }",
		"my $s = :(--> 5); sub g { return 3 }",
		"sub f(--> 5) { }; sub g { return 3 }",
	]

	@Test("a return that names no value, and one of another routine, stand", arguments: SignatureReturnValueParserTests.allowedCases)
	func returnAllowed(code: String) throws {
		_ = try Parser.parse(code, environment: TestEnvironment())
	}
}

// MARK: - The parameters pragma

@Suite("Parser: the parameters pragma")
struct SignaturePragmaParserTests {
	private static func environment(_ definedness: TypeDefinedness) -> TestEnvironment {
		let environment = TestEnvironment(declared: syntaxVariables)
		environment.parametersDefinedness = definedness
		return environment
	}

	static let parameterCases: [(String, [String?])] = [
		("sub f(Int $a, Int:U $b, $c) { }", ["Int:D", "Int:U", nil]),
		("sub f(int $a, Int:_ $b) { }", ["int", "Int:_"]),
		("sub f(:$a, Str :$b) { }", [nil, "Str:D"]),
	]

	@Test("only a written type that says nothing about definedness gets it", arguments: SignaturePragmaParserTests.parameterCases)
	func parameterTypes(code: String, types: [String?]) throws {
		let signature = try routineSignature(code, environment: Self.environment(.defined))
		#expect(signature.parameters.map { $0.type?.text } == types, "parsing \(code)")
	}

	static let returnCases = ["sub f(--> Int) { }", "sub f() returns Int { }", "my Int sub f { }", "sub f() of Int { }"]

	@Test("the type of what is returned gets it, however it is written", arguments: SignaturePragmaParserTests.returnCases)
	func returnType(code: String) throws {
		let signature = try routineSignature(code, environment: Self.environment(.defined))
		#expect(signature.returnType?.text == "Int:D", "parsing \(code)")
	}

	@Test("an undefined pragma writes its own letter")
	func undefinedLetter() throws {
		let signature = try routineSignature("sub f(Int $a) { }", environment: Self.environment(.undefined))
		#expect(signature.parameters.first?.type?.text == "Int:U")
	}

	@Test("the invocant is not touched")
	func invocant() throws {
		let environment = Self.environment(.defined)
		let program = try Parser.parse("class C { method m(C $x: Int $a) { } }", environment: environment)
		#expect(program.treeDescription.contains("(invocant C $x)"), "\(program.treeDescription)")
		#expect(program.treeDescription.contains("(param Int:D $a)"), "\(program.treeDescription)")
	}

	@Test("an arrow takes it too")
	func arrow() throws {
		let program = try Parser.parse("-> Int $x { }", environment: Self.environment(.defined))
		#expect(program.treeDescription == "(arrow (sig (param Int:D $x)) (block))")
	}
}

// MARK: - Errors of declarations

@Suite("Parser: errors of parameter declarations")
struct SignatureDeclarationErrorParserTests {
	static let nameCases: [SignatureErrorCase] = [
		SignatureErrorCase("sub f(:$a, :@a) { }", "X::Signature::NameClash", "Name a used for more than one named parameter"),
		SignatureErrorCase("sub f(:x(:$x)) { }", "X::Signature::NameClash", "Name x used for more than one named parameter"),
		SignatureErrorCase("sub f(:x($a), :x($b)) { }", "X::Signature::NameClash", "Name x used for more than one named parameter"),
		SignatureErrorCase("sub f(:$, :$) { }", "X::Signature::NameClash", "Name  used for more than one named parameter"),
	]

	@Test("one name is given to one named parameter", arguments: SignatureDeclarationErrorParserTests.nameCases)
	func names(_ errorCase: SignatureErrorCase) {
		expectError(errorCase)
	}

	@Test("a clash of names names it")
	func nameField() {
		#expect(fieldValue("sub f(:$a, :@a) { }", "name") == .string("a"))
	}

	static let slurpyCases: [(String, String)] = [
		("sub f(Int *@a) { }", "positional"), ("sub f(Int **@a) { }", "positional"), ("sub f(Int +@a) { }", "positional"),
		("sub f(Int *%h) { }", "named"),
	]

	@Test("a parameter that collects arguments takes no type", arguments: SignatureDeclarationErrorParserTests.slurpyCases)
	func typedSlurpy(code: String, kind: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Parameter::TypedSlurpy", "parsing \(code)")
		#expect(rejected?.primary.message == "Slurpy \(kind) parameters with type constraints are not supported", "parsing \(code)")
		#expect(fieldValue(code, "kind") == .string(kind), "parsing \(code)")
	}

	@Test("a placeholder of a name already used as a variable is refused")
	func nonPlaceholder() {
		let inBlock = "my $a = 1; { $a; $^a }"
		#expect(failure(of: inBlock, declared: [])?.typeName == "X::Placeholder::NonPlaceholder")
		#expect(fieldValue(inBlock, "variable_name") == .string("$a"))
		#expect(fieldValue(inBlock, "placeholder") == .string("$^a"))
		#expect(fieldValue(inBlock, "decl") == .string(""))
		let inSub = "my $a = 1; sub f { $a; $^a }"
		#expect(failure(of: inSub, declared: [])?.typeName == "X::Placeholder::NonPlaceholder")
		#expect(fieldValue(inSub, "decl") == .string("sub"))
	}

	static let literalDefaultCases: [LiteralDefaultCase] = [
		LiteralDefaultCase(code: "sub f(Int $a = \"a\") { }", got: .string("a"), expected: "Int", shown: "a"),
		LiteralDefaultCase(code: "sub f(Int $a = 1.5) { }", got: .number("1.5"), expected: "Int", shown: "1.5"),
		LiteralDefaultCase(code: "sub f(Int $a = 1.0) { }", got: .number("1.0"), expected: "Int", shown: "1"),
		LiteralDefaultCase(code: "sub f(Str $a = 5) { }", got: .number("5"), expected: "Str", shown: "5"),
		LiteralDefaultCase(code: "sub f(int $a = 'x') { }", got: .string("x"), expected: "Int", shown: "x"),
	]

	@Test("a literal default of another type is refused", arguments: SignatureDeclarationErrorParserTests.literalDefaultCases)
	func literalDefault(_ testCase: LiteralDefaultCase) {
		let (code, got, expected, shown) = (testCase.code, testCase.got, testCase.expected, testCase.shown)
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Parameter::Default::TypeCheck", "parsing \(code)")
		#expect(rejected?.primary.message == "Default value '\(shown)' will never bind to a parameter of type \(expected)", "parsing \(code)")
		#expect(fieldValue(code, "what") == .string("parameter"), "parsing \(code)")
		#expect(fieldValue(code, "got") == got, "parsing \(code)")
		#expect(fieldValue(code, "expected") == .type(expected), "parsing \(code)")
	}

	static let uncheckedDefaultCases = [
		"sub f(Int $a = -1.5) { }", "sub f(Int $a = 1 + 1.5) { }", "sub f(Int $a = [1]) { }", "sub f(Int() $a = 'x') { }",
		"sub f(Int $a = 5) { }", "sub f(Str $a = 'x') { }",
	]

	@Test("a default the parser cannot judge is let through", arguments: SignatureDeclarationErrorParserTests.uncheckedDefaultCases)
	func uncheckedDefault(code: String) throws {
		_ = try Parser.parse(code, environment: TestEnvironment())
	}

	static let requiredCases: [SignatureErrorCase] = [
		SignatureErrorCase("sub f(:$a is required = 5) { }", "X::Parameter::Default", "Cannot put default on required parameter $a"),
		SignatureErrorCase("sub f(*@a = 1) { }", "X::Parameter::Default", "Cannot put default on slurpy parameter @a"),
		SignatureErrorCase("sub f(|c = 1) { }", "X::Parameter::Default", "Cannot put default on slurpy parameter c"),
		SignatureErrorCase("sub f(:$a = 5 is required) { }", "X::Parameter::AfterDefault"),
	]

	@Test("a default where it cannot be", arguments: SignatureDeclarationErrorParserTests.requiredCases)
	func defaults(_ errorCase: SignatureErrorCase) {
		expectError(errorCase)
	}

	@Test("a second type in front names the parameter")
	func secondType() {
		let rejected = failure(of: "sub f(Int Str $a) { }")
		#expect(rejected?.typeName == "X::Parameter::MultipleTypeConstraints")
		#expect(rejected?.primary.message == "Parameter $a may only have one prefix type constraint")
		#expect(fieldValue("sub f(Int Str $a) { }", "parameter") == .string("$a"))
	}

	private static func readWrite(_ name: String) -> String {
		"Can only use 'is rw' on a scalar ('$' sigil) parameter, not '\(name)'"
	}

	static let readWriteCases: [SignatureErrorCase] = [
		SignatureErrorCase("sub f(&a is rw) { }", "X::AdHoc", readWrite("&a")),
		SignatureErrorCase("sub f(\\a is rw) { }", "X::AdHoc", readWrite("a")),
		SignatureErrorCase("sub f(|c is rw) { }", "X::AdHoc", readWrite("c")),
		SignatureErrorCase("sub f(*%h is rw) { }", "X::AdHoc"),
	]

	@Test("is rw asks for a scalar parameter", arguments: SignatureDeclarationErrorParserTests.readWriteCases)
	func readWriteTrait(_ errorCase: SignatureErrorCase) {
		expectError(errorCase)
	}
}

// MARK: - Stubs

@Suite("Parser: stubs")
struct SignatureStubParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("sub f { ... }", "(sub f (block (stub ...)))"),
		TreeCase("sub f { !!! }", "(sub f (block (stub !!!)))"),
		TreeCase("sub f { ??? }", "(sub f (block (stub ???)))"),
		TreeCase("...", "(stub ...)"),
	]

	@Test("the three stubs are nodes of their own", arguments: SignatureStubParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a method stub is a stub as well")
	func method() throws {
		let shown = try tree("class C { method m { ... } }")
		#expect(shown.contains("(stub ...)"), "\(shown)")
	}
}
