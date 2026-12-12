// Tests of the parser for signatures with every kind of parameter, named and
// flattened arguments, prototypes, dynamic and package-qualified variables,
// typed declarations, packages, adverbs on subscripts and methods named by a
// string: the shape of the tree, the facts a parameter records, what the
// environment is told, and the errors for a parameter in the wrong place.

import RakuKitSyntax
import Testing

private func firstRoutine(_ code: String) throws -> RoutineDeclaration {
	let program = try Parser.parse(code, environment: TestEnvironment(declared: syntaxVariables))
	let statement = try #require(program.statements.first)
	guard case .expression(let expression) = statement.kind, case .routine(let declaration) = expression.kind else {
		Issue.record("not a routine: \(program.treeDescription)")
		throw SignatureProbeFailure()
	}
	return declaration
}

private struct SignatureProbeFailure: Error {}

private func parameters(_ code: String) throws -> [Parameter] {
	return try #require(firstRoutine(code).signature?.parameters)
}

private func fieldText(_ error: SyntaxError?, _ name: String) -> String? {
	guard let field = error?.fields.first(where: { $0.name == name }) else {
		return nil
	}
	if case .string(let text) = field.value {
		return text
	}
	return nil
}

// MARK: - Parameters

@Suite("Parser: parameters")
struct ParameterParserTests {
	@Test("every kind of parameter has a text form", arguments: [
		TreeCase("sub f($a?) { }", "(sub f (sig (param $a?)) (block))"),
		TreeCase("sub f(Int $a?) { }", "(sub f (sig (param Int $a?)) (block))"),
		TreeCase("sub f($a = 1) { }", "(sub f (sig (param $a (= (int 1)))) (block))"),
		TreeCase("sub f($a, $b = $a) { }", "(sub f (sig (param $a) (param $b (= (var $a)))) (block))"),
		TreeCase("sub f(:$a) { }", "(sub f (sig (param :a $a)) (block))"),
		TreeCase("sub f(:$a!) { }", "(sub f (sig (param :a $a!)) (block))"),
		TreeCase("sub f(int :$arg!) { }", "(sub f (sig (param int :arg $arg!)) (block))"),
		TreeCase("sub f(:y($z)) { }", "(sub f (sig (param :y $z)) (block))"),
		TreeCase("sub f(:a(:$z)) { }", "(sub f (sig (param :a :z $z)) (block))"),
		TreeCase("sub f(*@a) { }", "(sub f (sig (param *@a)) (block))"),
		TreeCase("sub f(*%h) { }", "(sub f (sig (param *%h)) (block))"),
		TreeCase("sub f(**@a) { }", "(sub f (sig (param **@a)) (block))"),
		TreeCase("sub f(+@a) { }", "(sub f (sig (param +@a)) (block))"),
		TreeCase("sub f(|) { }", "(sub f (sig (param |anonymous)) (block))"),
		TreeCase("sub f($a is copy) { }", "(sub f (sig (param $a is copy)) (block))"),
		TreeCase("sub f(@a is copy, %h is copy) { }", "(sub f (sig (param @a is copy) (param %h is copy)) (block))"),
		TreeCase("sub f($*sig) { }", "(sub f (sig (param $*sig)) (block))"),
		TreeCase("sub f(:$*sig) { }", "(sub f (sig (param :sig $*sig)) (block))"),
		TreeCase("sub f($b = 2, $*s = 'x') { }", #"(sub f (sig (param $b (= (int 2))) (param $*s (= (str "x")))) (block))"#),
		TreeCase("sub f(&c) { }", "(sub f (sig (param &c)) (block))"),
		TreeCase("sub f($x, :$y, *%rest) { }", "(sub f (sig (param $x) (param :y $y) (param *%rest)) (block))"),
	])
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a parameter records what was written and what follows from it")
	func recordedFacts() throws {
		let list = try parameters("sub f($a, $b?, $c = 1, :$d, :$e!, *@f, *%g) { }")
		#expect(list.map(\.isOptional) == [false, true, true, true, false, false, false])
		#expect(list.map(\.mark) == [nil, .optional, nil, nil, .required, nil, nil])
		#expect(list[2].defaultValue != nil)
		#expect(list[0].defaultValue == nil)
		#expect(list[3].kind == .named(["d"]))
		#expect(list[5].kind == .slurpy(.flattening))
		#expect(list[5].collectsPositional && !list[5].collectsNamed)
		#expect(list[6].collectsNamed && !list[6].collectsPositional)
	}

	@Test("the external names of a named parameter come in source order", arguments: [
		("sub f(:$y) { }", ["y"]), ("sub f(:y($z)) { }", ["y"]), ("sub f(:a(:b($z))) { }", ["a", "b"]), ("sub f(:a(:$z)) { }", ["a", "z"]),
	])
	func externalNames(code: String, names: [String]) throws {
		let list = try parameters(code)
		#expect(list[0].kind == .named(names), "parsing \(code)")
	}

	@Test("a variable keeps its twigil but a named parameter is passed without it")
	func twigilOfParameter() throws {
		let list = try parameters("sub f($*a, :$*b) { }")
		#expect(list[0].variable?.twigil == .dynamic)
		#expect(list[0].variable?.text == "$*a")
		#expect(list[1].variable?.text == "$*b")
		#expect(list[1].kind == .named(["b"]))
	}

	@Test("the traits of a parameter are kept in source order")
	func traits() throws {
		let list = try parameters("sub f($a is copy, $b is rw, $c is raw) { }")
		#expect(list.map(\.traits) == [[.copy], [.rw], [.raw]])
	}

	@Test("the three native types are known to the parser without the environment", arguments: [
		("sub f(int $a) { }", NativeType.int), ("sub f(num $a) { }", .num), ("sub f(str $a) { }", .str),
	])
	func nativeTypes(code: String, native: NativeType) throws {
		let list = try parameters(code)
		#expect(list[0].type?.native == native, "parsing \(code)")
	}

	@Test("a type that is not native has no native kind")
	func notNative() throws {
		let list = try parameters("sub f(Int $a) { }")
		#expect(list[0].type?.native == nil)
	}

	@Test("a default value sees the parameters in front of it")
	func defaultSeesEarlierParameters() throws {
		let rejected = failure(of: "sub f($y = $x, $x = 1) { }", declared: [])
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$x"))
	}
}

// MARK: - Order of parameters

@Suite("Parser: the order of parameters")
struct ParameterOrderParserTests {
	@Test("a parameter in the wrong zone names itself and the zone it follows", arguments: [
		("sub f($x?, $y) { }", "required", "$y", "optional", "Cannot put required parameter $y after optional parameters"),
		("sub f($x = 1, $y) { }", "required", "$y", "optional", "Cannot put required parameter $y after optional parameters"),
		("sub f(*@a, $x) { }", "required", "$x", "variadic", "Cannot put required parameter $x after variadic parameters"),
		("sub f(*@a, $x?) { }", "optional positional", "$x", "variadic", "Cannot put optional positional parameter $x after variadic parameters"),
		("sub f($a, :$y, $b) { }", "required", "$b", "named", "Cannot put required parameter $b after named parameters"),
	])
	func wrongOrder(code: String, misplaced: String, parameter: String, after: String, message: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Parameter::WrongOrder", "parsing \(code)")
		#expect(fieldText(rejected?.primary, "misplaced") == misplaced, "parsing \(code)")
		#expect(fieldText(rejected?.primary, "parameter") == parameter, "parsing \(code)")
		#expect(fieldText(rejected?.primary, "after") == after, "parsing \(code)")
		#expect(rejected?.primary.message == message, "parsing \(code)")
	}

	@Test("the order is checked in the signature after an arrow as well")
	func orderAfterArrow() {
		let rejected = failure(of: "-> $x?, $y { }")
		#expect(rejected?.typeName == "X::Parameter::WrongOrder")
	}

	@Test("a required parameter may follow an optional one only through a default after it", arguments: [
		"sub f($x, $y = 1) { }", "sub f($x = 1, $y?) { }", "sub f($x!, $y = 1) { }", "sub f($x, *@r, :$n, *%h) { }",
	])
	func allowedOrder(code: String) throws {
		_ = try tree(code)
	}

	@Test("a default on a required or a slurpy parameter is an error", arguments: [
		("sub f($x! = 1) { }", "required", "$x"),
		("sub f(*@a = 1) { }", "slurpy", "@a"),
	])
	func defaultOnWrongParameter(code: String, how: String, parameter: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Parameter::Default", "parsing \(code)")
		#expect(fieldText(rejected?.primary, "how") == how, "parsing \(code)")
		#expect(fieldText(rejected?.primary, "parameter") == parameter, "parsing \(code)")
	}

	@Test("a trait after a default value is an error that names the default")
	func traitAfterDefault() {
		let rejected = failure(of: "sub f($x = 1 is copy) { }")
		#expect(rejected?.typeName == "X::Parameter::AfterDefault")
		#expect(fieldText(rejected?.primary, "type") == "trait")
		#expect(fieldText(rejected?.primary, "modifier") == "is copy")
		#expect(fieldText(rejected?.primary, "default") == "1")
	}

	@Test("is rw on a parameter that may be left out is an error that names the variable", arguments: [
		("sub f($x? is rw) { }", "Cannot use 'is rw' on optional parameter '$x'."),
		("sub f($x is rw = 5) { }", "Cannot use 'is rw' on optional parameter '$x'."),
		("sub f(:$y is rw) { }", "Cannot use 'is rw' on optional parameter '$y'."),
		("sub f(:y($z) is rw) { }", "Cannot use 'is rw' on optional parameter '$z'."),
		("sub f($ is rw = 1) { }", "Cannot use 'is rw' on an anonymous optional parameter."),
		("-> $x? is rw { }", "Cannot use 'is rw' on optional parameter '$x'."),
	])
	func readWriteOnOptional(code: String, message: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Trait::Invalid", "parsing \(code)")
		#expect(rejected?.primary.message == message, "parsing \(code)")
	}

	@Test("the error for is rw does not stop the parse: the next one is reported too, as a group")
	func readWriteIsASorrow() {
		let both = failure(of: "sub f(:$y is rw, :$z is rw) { }")
		#expect(both?.typeName == "X::Comp::Group")
		#expect(both?.sorrows.map(\.message) == ["Cannot use 'is rw' on optional parameter '$y'.", "Cannot use 'is rw' on optional parameter '$z'."])
		let mixed = failure(of: "sub f(:$y is rw) { }\nsub g($a?, $b) { }")
		#expect(mixed?.typeName == "X::Comp::Group")
		// The first error is a sorrow; the wrong order that follows ends the parse.
		#expect(mixed?.sorrows.map(\.typeName) == ["X::Trait::Invalid"])
		#expect(mixed?.panic?.typeName == "X::Parameter::WrongOrder")
		#expect(mixed?.panic?.message == "Cannot put required parameter $b after optional parameters")
	}

	@Test("is rw on a parameter with the sigil @ or % is an error whose first line says it needs no trait", arguments: ["sub f(*@a is rw) { }", "sub f(*%h is rw) { }", "sub f(:@y is rw) { }"])
	func readWriteOnCollection(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::AdHoc", "parsing \(code)")
		#expect(rejected?.primary.message.hasPrefix("For parameter '") == true, "parsing \(code)")
		#expect(rejected?.primary.message.contains("sigil containers don't need 'is rw' to be writable") == true, "parsing \(code)")
	}

	@Test("is rw is allowed on a required parameter, and is raw and is copy on an optional one", arguments: [
		"sub f(:$y! is rw) { }", "sub f($x is rw) { }", "sub f(:$y is raw) { }", "sub f(:$y is copy) { }", "sub f($x? is copy) { }", "sub f($x? is raw) { }", "-> $x is rw { }",
	])
	func readWriteAllowed(code: String) throws {
		_ = try tree(code)
	}

	@Test("a slurpy parameter or a capture cannot be optional", arguments: ["sub f(*@a?) { }", "sub f(|$x) { }"])
	func slurpyMark(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Syntax::Malformed", "parsing \(code)")
	}

	@Test("an anonymous routine cannot be a prototype or a candidate", arguments: [("proto { * }", "proto"), ("multi { }", "multi")])
	func anonymousMulti(code: String, multiness: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Anon::Multi", "parsing \(code)")
		#expect(fieldText(rejected?.primary, "multiness") == multiness, "parsing \(code)")
	}
}

// MARK: - Prototypes

@Suite("Parser: prototypes and the dispatch term")
struct PrototypeParserTests {
	@Test("a prototype is a routine whose body may be only the dispatch", arguments: [
		TreeCase("proto f($x) { * }", "(proto sub f (sig (param $x)) (block (dispatch)))"),
		TreeCase("proto f(|) {*}", "(proto sub f (sig (param |anonymous)) (block (dispatch)))"),
		TreeCase("proto sub f($x) {*}", "(proto sub f (sig (param $x)) (block (dispatch)))"),
		TreeCase("proto f { }", "(proto sub f (block))"),
		TreeCase("proto f($x) { {*} + 1 }", "(proto sub f (sig (param $x)) (block (infix + (dispatch) (int 1))))"),
	])
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the dispatch term may stand in the middle of an expression and more than once")
	func dispatchInExpression() throws {
		try expectParsed(TreeCase("my $r = {*}", "(my $r (= (dispatch)))"))
		try expectParsed(TreeCase("{*} ~ {*}", "(infix ~ (dispatch) (dispatch))"))
	}

	@Test("the environment hears of a prototype as a candidate, and the tree tells the difference")
	func environmentSeesMulti() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		let program = try Parser.parse("proto f($x) {*}\nmulti f(Int $x) { }", environment: environment)
		#expect(environment.declaredRoutines.map(\.multiplicity) == [.multi, .multi])
		guard case .expression(let first) = program.statements[0].kind, case .routine(let declaration) = first.kind else {
			Issue.record("not a routine")
			return
		}
		#expect(declaration.multiplicity == .proto)
	}
}

// MARK: - Variables

@Suite("Parser: variables of other kinds")
struct SpecialVariableParserTests {
	@Test("a dynamic variable needs no lexical declaration", arguments: [
		TreeCase("$*x", "(var $*x)"), TreeCase("@*a", "(var @*a)"), TreeCase("%*h", "(var %*h)"),
		TreeCase("my $*x", "(my $*x)"), TreeCase("my $*x = 1", "(my $*x (= (int 1)))"),
		TreeCase("\"$*OUT\"", "(interp (var $*OUT))"),
	])
	func dynamic(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a variable named with a package needs no declaration and keeps its parts", arguments: [
		TreeCase("$GLOBAL::x", "(var $GLOBAL::x)"), TreeCase("$A::b", "(var $A::b)"),
		TreeCase("@A::y", "(var @A::y)"), TreeCase("@A::y[0]", "(index (var @A::y) (int 0))"),
		TreeCase("%A::h<k>", #"(key (var %A::h) (words "k"))"#),
	])
	func qualified(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("a qualified variable tells its package and its base name")
	func qualifiedParts() throws {
		let program = try Parser.parse("$A::B::c", environment: TestEnvironment())
		guard case .expression(let expression) = try #require(program.statements.first).kind, case .variable(let variable) = expression.kind else {
			Issue.record("not a variable")
			return
		}
		#expect(variable.isQualified)
		#expect(variable.packageParts == ["A", "B"])
		#expect(variable.baseName == "c")
		#expect(variable.text == "$A::B::c")
	}

	@Test("a plain variable is not qualified")
	func notQualified() throws {
		let program = try Parser.parse("$x", environment: TestEnvironment(declared: ["$x"]))
		guard case .expression(let expression) = try #require(program.statements.first).kind, case .variable(let variable) = expression.kind else {
			Issue.record("not a variable")
			return
		}
		#expect(!variable.isQualified)
		#expect(variable.packageParts.isEmpty)
	}

	@Test("a code variable is a variable with the sigil &")
	func codeVariable() throws {
		try expectParsed(TreeCase("&f", "(var &f)"))
	}

	@Test("a declaration may name a type, native or not", arguments: [
		TreeCase("my Int $y", "(my Int $y)"), TreeCase("my int $x", "(my int $x)"),
		TreeCase("my str $s = 'a'", #"(my str $s (= (str "a")))"#), TreeCase("my num $n", "(my num $n)"),
		TreeCase("our int $x", "(our int $x)"), TreeCase("our @a", "(our @a)"), TreeCase("our %h", "(our %h)"),
	])
	func typedDeclarations(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("binding to a variable of a package is a syntax error")
	func bindToQualified() {
		let rejected = failure(of: "$GLOBAL::x := 1")
		#expect(rejected?.typeName == "X::Bind")
		#expect(rejected?.primary.message == "Cannot use bind operator with this left-hand side")
	}

	@Test("a bind that cannot be made points at the start of its left side, not at the operator", arguments: [
		("0 := 1", 0), ("say 1; 0 := 1", 7), ("\"x\" := 1", 0),
	])
	func bindErrorPosition(code: String, position: Int) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Bind", "parsing \(code)")
		#expect(rejected?.primary.position == position, "parsing \(code)")
	}

	@Test("a variable bound by a signature cannot be bound again", arguments: [
		"sub f($x) { $x := 1 }", "my ($a) := (1,); $a := 2", "-> $x { $x := 1 }", "sub f($x) { { $x := 1 } }",
	])
	func rebind(code: String) {
		let rejected = failure(of: code, declared: [])
		#expect(rejected?.typeName == "X::Bind::Rebind", "parsing \(code)")
	}

	@Test("a parameter or a declaration cannot be a qualified name", arguments: ["sub f($A::b) { }"])
	func qualifiedDeclaration(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code)")
	}
}

// MARK: - Packages

@Suite("Parser: packages")
struct PackageParserTests {
	@Test("a package or module declares a block that runs where it stands", arguments: [
		TreeCase("module ABC { our $d }", "(module ABC (block (our $d)))"),
		TreeCase("package P { }", "(package P (block))"),
		TreeCase("my module M { }", "(my module M (block))"),
	])
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the scope of a package carries the name as written")
	func scopeKind() throws {
		let environment = TestEnvironment(declared: syntaxVariables)
		_ = try Parser.parse("module ABC { }", environment: environment)
		#expect(environment.openedKinds == [.package(Name("ABC"))])
	}

	@Test("a package without a name is not handled yet", arguments: ["module { }"])
	func notYetImplemented(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::NYI", "parsing \(code)")
	}
}

// MARK: - Subscripts and methods

@Suite("Parser: adverbs on subscripts and methods named by a string")
struct SubscriptAdverbParserTests {
	@Test("an adverb after a subscript is part of the subscript, with or without a space", arguments: [
		TreeCase("%h<a>:exists", #"(key (var %h) (words "a") (adverb exists (name True)))"#),
		TreeCase("%h<a> :exists", #"(key (var %h) (words "a") (adverb exists (name True)))"#),
		TreeCase("%h<a>:!exists", #"(key (var %h) (words "a") (adverb exists (name False)))"#),
		TreeCase("@a[0]:exists", "(index (var @a) (int 0) (adverb exists (name True)))"),
		TreeCase("%h<a>:delete", #"(key (var %h) (words "a") (adverb delete (name True)))"#),
		TreeCase("%h<a>:exists:delete", #"(key (var %h) (words "a") (adverb exists (name True)) (adverb delete (name True)))"#),
	])
	func adverbs(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an element may be bound to a variable or a value", arguments: [
		TreeCase("%h<a> := 1", #"(bind (key (var %h) (words "a")) (int 1))"#),
		TreeCase("@a[0] := $x", "(bind (index (var @a) (int 0)) (var $x))"),
	])
	func bindElement(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a method named by a string takes arguments in parentheses", arguments: [
		TreeCase(#"@a."push"(1)"#, #"(method-named (str "push") (var @a) (int 1))"#),
		TreeCase("@a.'p'(1)", #"(method-named (str "p") (var @a) (int 1))"#),
		TreeCase(#"@a."$x"(1)"#, "(method-named (interp (var $x)) (var @a) (int 1))"),
	])
	func methodNamed(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a method named by a string without parentheses is an error that says what to write")
	func methodNamedWithoutParentheses() {
		let rejected = failure(of: #"$x."m""#)
		#expect(rejected?.typeName == "X::Comp::AdHoc")
		#expect(rejected?.primary.message == "Quoted method name requires parenthesized arguments. If you meant to concatenate two strings, use '~'.")
	}
}
