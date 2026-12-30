// Tests of `CALLER::` as a value, of names with packages, of the traits of
// routines and methods, and of `use lib`. Expected values come from running
// the language.

import RakuKitSyntax
import Testing

private struct UnexpectedShape: Error {}

/// The first statement of a program, which must be an expression.
private func firstExpression(_ code: String) throws -> Expr {
	let program = try Parser.parse(code, environment: TestEnvironment(declared: commonVariables))
	let statement = try #require(program.statements.first)
	guard case .expression(let expression) = statement.kind else {
		Issue.record("not an expression statement: \(program.treeDescription)")
		throw UnexpectedShape()
	}
	return expression
}

private func routine(_ code: String) throws -> RoutineDeclaration {
	let expression = try firstExpression(code)
	guard case .routine(let declaration) = expression.kind else {
		Issue.record("not a routine: \(expression)")
		throw UnexpectedShape()
	}
	return declaration
}

/// The first method of the class that the code declares.
private func method(_ code: String) throws -> MethodDeclaration {
	let expression = try firstExpression(code)
	guard case .classDeclaration(let declaration) = expression.kind,
		case .expression(let inner)? = declaration.body.statements.first?.kind,
		case .method(let method) = inner.kind
	else {
		Issue.record("not a class with a method: \(expression)")
		throw UnexpectedShape()
	}
	return method
}

// MARK: - CALLER::

@Suite("Parser: CALLER:: as a value")
struct CallerContextParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("CALLER::", "(name (step CALLER) (package))"),
		TreeCase("CALLER::;", "(name (step CALLER) (package))"),
		TreeCase("sub g() { CALLER:: }", "(sub g (sig) (block (name (step CALLER) (package))))"),
		TreeCase("sub g() { CALLER::; 1 }", "(sub g (sig) (block (name (step CALLER) (package)) (int 1)))"),
		TreeCase("CALLER::.keys", "(method keys (name (step CALLER) (package)))"),
		TreeCase(
			"EVAL '1', context => CALLER::",
			#"(call EVAL (str "1") (named context (name (step CALLER) (package))))"#),
		TreeCase(
			"EVAL('1', context => CALLER::)",
			#"(call EVAL (str "1") (named context (name (step CALLER) (package))))"#),
		TreeCase(
			"EVAL '1', :lang<Raku>",
			#"(call EVAL (str "1") (named lang (words "Raku")))"#),
		TreeCase("EVAL('1', :check)", #"(call EVAL (str "1") (named check (name True)))"#),
	]

	@Test("CALLER:: with nothing after the colons is the context of the caller, a term of no width", arguments: CallerContextParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the node covers the name and the colons")
	func range() throws {
		let expression = try firstExpression("CALLER::")
		guard case .pseudoPackage(let term) = expression.kind else {
			Issue.record("not a walked name: \(expression)")
			return
		}
		#expect(term.steps.count == 1)
		if case .name(let step, _)? = term.steps.first {
			#expect(step == "CALLER")
		} else {
			Issue.record("the step is not written out")
		}
		#expect(term.key == nil)
		#expect(term.namesPackage)
		#expect(expression.range == SourceRange(0, 8))
	}

	@Test("a routine that uses CALLER:: says so", arguments: [
		"sub g() { CALLER:: }",
		"sub g() { say 1; CALLER:: }",
		"sub g() { if $x { CALLER:: } }",
		"sub g() { for 1, 2 { CALLER:: } }",
		"sub g() { { { CALLER:: } } }",
		"sub g($p = CALLER::) { }",
		"sub g() { EVAL '1', context => CALLER:: }",
		"multi sub g() { CALLER:: }",
	])
	func routineUses(code: String) throws {
		#expect(try routine(code).usesCallerContext, "parsing \(code)")
	}

	@Test("a routine that does not use CALLER:: says so", arguments: [
		"sub g() { }", "sub g() { 1 }", "sub g() { say 'CALLER::' }", "sub g($a) { $a }", "sub { 1 }",
	])
	func routineDoesNotUse(code: String) throws {
		#expect(try routine(code).usesCallerContext == false, "parsing \(code)")
	}

	@Test("a routine that holds another routine using CALLER:: does not use it itself")
	func nestedRoutine() throws {
		let outer = try routine("sub f() { sub g() { CALLER:: } }")
		#expect(outer.usesCallerContext == false)
		guard case .expression(let inner)? = outer.body.statements.first?.kind, case .routine(let nested) = inner.kind else {
			Issue.record("no nested routine")
			return
		}
		#expect(nested.usesCallerContext)
	}

	@Test("a routine that uses CALLER:: before and after a nested routine keeps its own use")
	func nestedRoutineBetween() throws {
		let outer = try routine("sub f() { CALLER::; sub g() { 1 }; 2 }")
		#expect(outer.usesCallerContext)
		let quiet = try routine("sub f() { sub g() { CALLER:: }; 2 }")
		#expect(quiet.usesCallerContext == false)
	}

	@Test("a method that uses CALLER:: says so, and one that does not says so too")
	func methodUses() throws {
		#expect(try method("class A { method m() { CALLER:: } }").usesCallerContext)
		#expect(try method("class A { method m() { if $x { CALLER:: } } }").usesCallerContext)
		#expect(try method("class A { method m() { 1 } }").usesCallerContext == false)
	}

	@Test("a method with a routine inside does not take over its use")
	func methodWithNestedRoutine() throws {
		#expect(try method("class A { method m() { sub g() { CALLER:: } } }").usesCallerContext == false)
	}

	@Test("CALLER:: outside any routine is a value and marks nothing")
	func outsideRoutine() throws {
		let program = try Parser.parse("CALLER::;\nsub g() { 1 }", environment: TestEnvironment(declared: commonVariables))
		#expect(program.treeDescription == "(name (step CALLER) (package))\n(sub g (sig) (block (int 1)))")
		let later = try routine("sub g() { 1 }")
		#expect(later.usesCallerContext == false)
	}

	@Test("a use in the routine that follows does not leak into the one before")
	func routinesInSequence() throws {
		let program = try Parser.parse(
			"sub f() { 1 }\nsub g() { CALLER:: }\nsub h() { 2 }", environment: TestEnvironment(declared: commonVariables))
		var flags: [Bool] = []
		for statement in program.statements {
			guard case .expression(let expression) = statement.kind, case .routine(let declaration) = expression.kind else {
				Issue.record("not a routine")
				return
			}
			flags.append(declaration.usesCallerContext)
		}
		#expect(flags == [false, true, false])
	}

	static let valueCases: [TreeCase] = [
		TreeCase("MY::", "(name (step MY) (package))"),
		TreeCase("OUTER::", "(name (step OUTER) (package))"),
		TreeCase("OUR::", "(name (step OUR) (package))"),
		TreeCase("CORE::", "(name (step CORE) (package))"),
		TreeCase("CALLERS::", "(name (step CALLERS) (package))"),
		TreeCase("DYNAMIC::", "(name (step DYNAMIC) (package))"),
		TreeCase("CALLER::($x)", "(name (step CALLER) (step-computed (var $x)))"),
	]

	@Test("any other pseudo-package as a value, and a computed lookup in CALLER, are walked names", arguments: CallerContextParserTests.valueCases)
	func values(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an index on CALLER:: is a subscript of the context")
	func indexed() throws {
		#expect(try tree("CALLER::[1]").contains("(name (step CALLER) (package))"))
	}

	@Test("a lookup in the pseudo-package is a name with a key")
	func callerLookup() throws {
		try expectParsed(TreeCase("CALLER::<$x>", #"(name (step CALLER) (key "$x"))"#))
	}
}

// MARK: - Names with packages

@Suite("Parser: names with packages")
struct PackageQualifiedNameParserTests {
	static let treeCases: [TreeCase] = [
		// A value of an enumeration, which the environment knows by its qualified name.
		TreeCase("Bool::True", "(name Bool::True)"),
		TreeCase("Bool::False", "(name Bool::False)"),
		TreeCase("say Bool::True", "(call say (name Bool::True))"),
		TreeCase("Bool::True.so", "(method so (name Bool::True))"),
		TreeCase("my $y = Bool::False", "(my $y (= (name Bool::False)))"),
		// A type.
		TreeCase("X::AdHoc", "(type X::AdHoc)"),
		// A routine of a package, with and without parentheses, or a name nothing knows.
		TreeCase("M::f(3)", "(call M::f (int 3))"),
		TreeCase("M::f 3", "(call M::f (int 3))"),
		TreeCase("M::f", "(call M::f)"),
		TreeCase("M::f()", "(call M::f)"),
		TreeCase("Nope::thing", "(call Nope::thing)"),
		TreeCase("Bool::Nope", "(call Bool::Nope)"),
		TreeCase("Foo::Bar", "(call Foo::Bar)"),
		TreeCase("A::B::c 1, 2", "(call A::B::c (int 1) (int 2))"),
		TreeCase("M::f 3 if 1", "(mod (call M::f (int 3)) (if (int 1)))"),
	]

	@Test("the environment decides whether a name with packages is a type, a value or a routine", arguments: PackageQualifiedNameParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a value is a term name that keeps all the parts of the name")
	func termName() throws {
		let expression = try firstExpression("Bool::True")
		guard case .termName(let name) = expression.kind else {
			Issue.record("not a term name: \(expression)")
			return
		}
		#expect(name.text == "Bool::True")
		#expect(name == Name(parts: ["Bool", "True"]))
		#expect(expression.range == SourceRange(0, 10))
	}

	@Test("a call keeps the name and the range of the name")
	func callName() throws {
		let expression = try firstExpression("M::f 3")
		guard case .call(let call) = expression.kind else {
			Issue.record("not a call: \(expression)")
			return
		}
		#expect(call.name == Name(parts: ["M", "f"]))
		#expect(call.nameRange == SourceRange(0, 4))
		#expect(call.arguments.arguments.count == 1)
	}

	@Test("the environment is asked about the whole name")
	func classifiesWholeName() {
		let environment = TestEnvironment(declared: commonVariables)
		#expect(environment.classify(Name(parts: ["Bool", "True"])) == .term)
		#expect(environment.classify(Name(parts: ["Bool", "False"])) == .term)
		#expect(environment.classify(Name(parts: ["Bool", "Nope"])) == .unknown)
		#expect(environment.classify(Name(parts: ["X", "AdHoc"])) == .type)
	}

	@Test("two colons after a name that is not declared as a package name the package looked for when the program runs")
	func packageAsValue() throws {
		#expect(try tree("Foo::") == "(name (step Foo) (package))")
	}
}

// MARK: - Traits of routines and methods

@Suite("Parser: traits of routines and methods")
struct RoutineTraitsParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("sub f is export { }", "(sub f (is export) (block))"),
		TreeCase("sub f is test-assertion { }", "(sub f (is test-assertion) (block))"),
		TreeCase("sub f is hidden-from-backtrace { }", "(sub f (is hidden-from-backtrace) (block))"),
		TreeCase("sub f is default { }", "(sub f (is default) (block))"),
		TreeCase("sub f() is export { 1 }", "(sub f (sig) (is export) (block (int 1)))"),
		TreeCase("multi sub f($v) is export { }", "(multi sub f (sig (param $v)) (is export) (block))"),
		TreeCase("multi f($v) is test-assertion { }", "(multi sub f (sig (param $v)) (is test-assertion) (block))"),
		TreeCase("our sub f is export { }", "(our sub f (is export) (block))"),
		// Pairs, in either order: the tree always lists the traits in the same order.
		TreeCase("sub f is export is hidden-from-backtrace { }", "(sub f (is export) (is hidden-from-backtrace) (block))"),
		TreeCase("sub f is hidden-from-backtrace is export { }", "(sub f (is export) (is hidden-from-backtrace) (block))"),
		TreeCase("sub f is export is test-assertion { }", "(sub f (is export) (is test-assertion) (block))"),
		TreeCase("sub f is test-assertion is export { }", "(sub f (is export) (is test-assertion) (block))"),
		TreeCase(
			"sub f is test-assertion is hidden-from-backtrace { }",
			"(sub f (is test-assertion) (is hidden-from-backtrace) (block))"),
		TreeCase(
			"sub f is hidden-from-backtrace is test-assertion { }",
			"(sub f (is test-assertion) (is hidden-from-backtrace) (block))"),
		TreeCase("sub f is default is export { }", "(sub f (is default) (is export) (block))"),
		TreeCase("sub f is export is default { }", "(sub f (is default) (is export) (block))"),
		TreeCase(
			"sub f is export is test-assertion is hidden-from-backtrace { }",
			"(sub f (is export) (is test-assertion) (is hidden-from-backtrace) (block))"),
		// The traits may stand on the line after the signature.
		TreeCase("sub f()\n\tis export { }", "(sub f (sig) (is export) (block))"),
		TreeCase("sub f()\n\tis export\n\tis hidden-from-backtrace\n{ }", "(sub f (sig) (is export) (is hidden-from-backtrace) (block))"),
		// Methods take the same traits.
		TreeCase("class A { method m is export { } }", "(class A (block (method m (is export) (block))))"),
		TreeCase(
			"class A { method m() is test-assertion { } }",
			"(class A (block (method m (sig) (is test-assertion) (block))))"),
		TreeCase(
			"class A { multi method m($v) is hidden-from-backtrace is export { } }",
			"(class A (block (multi method m (sig (param $v)) (is export) (is hidden-from-backtrace) (block))))"),
		TreeCase(
			"class A { method m is export is test-assertion { } }",
			"(class A (block (method m (is export) (is test-assertion) (block))))"),
	]

	@Test("the traits of a routine stand between the signature and the body, in any order", arguments: RoutineTraitsParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("each trait is a flag of the node", arguments: [
		("sub f is default { }", RoutineTraits.default),
		("sub f is export { }", RoutineTraits.export),
		("sub f is test-assertion { }", RoutineTraits.testAssertion),
		("sub f is hidden-from-backtrace { }", RoutineTraits.hiddenFromBacktrace),
	])
	func flag(code: String, expected: RoutineTraits) throws {
		#expect(try routine(code).traits == expected, "parsing \(code)")
	}

	@Test("a routine without traits has none")
	func noTraits() throws {
		#expect(try routine("sub f { }").traits.isEmpty)
		#expect(try routine("sub f() { }").traits == [])
		#expect(try method("class A { method m { } }").traits.isEmpty)
	}

	@Test("traits written together are all in the set, whatever the order")
	func combined() throws {
		let both = try routine("sub f is hidden-from-backtrace is export { }")
		#expect(both.traits == [.export, .hiddenFromBacktrace])
		#expect(both.traits.contains(.export))
		#expect(both.traits.contains(.hiddenFromBacktrace))
		#expect(both.traits.contains(.testAssertion) == false)
		#expect(both.traits.contains(.default) == false)
		let all = try routine("sub f is test-assertion is default is hidden-from-backtrace is export { }")
		#expect(all.traits == [.default, .export, .testAssertion, .hiddenFromBacktrace])
		let forward = try routine("sub f is export is test-assertion { }")
		let backward = try routine("sub f is test-assertion is export { }")
		#expect(forward.traits == backward.traits)
	}

	@Test("a method has its traits in the set as well")
	func methodFlags() throws {
		#expect(try method("class A { method m is export { } }").traits == [.export])
		#expect(try method("class A { method m is test-assertion is hidden-from-backtrace { } }").traits == [.testAssertion, .hiddenFromBacktrace])
	}

	@Test("is default is read and written as a property of the set of traits")
	func isDefaultProperty() throws {
		var declaration = try routine("multi sub f($v) is default is export { }")
		#expect(declaration.isDefault)
		#expect(declaration.traits == [.default, .export])
		declaration.isDefault = false
		#expect(declaration.isDefault == false)
		#expect(declaration.traits == [.export])
		declaration.isDefault = true
		#expect(declaration.traits == [.default, .export])
		declaration.isDefault = true
		#expect(declaration.traits == [.default, .export])
		let plain = try routine("sub f { }")
		#expect(plain.isDefault == false)
		var candidate = try method("class A { multi method m($v) is default { } }")
		#expect(candidate.isDefault)
		candidate.isDefault = false
		#expect(candidate.traits.isEmpty)
	}

	@Test("the words of the traits are listed with their flags, each trait once")
	func words() {
		#expect(RoutineTraits.words.map { $0.word } == ["default", "export", "test-assertion", "hidden-from-backtrace", "raw", "rw", "pure"])
		var seen: RoutineTraits = []
		for entry in RoutineTraits.words {
			#expect(seen.contains(entry.trait) == false)
			seen.insert(entry.trait)
		}
		#expect(seen == [.default, .export, .testAssertion, .hiddenFromBacktrace, .raw, .rw, .pure])
	}

	@Test("is default written twice is noted and counts once")
	func duplicateDefault() throws {
		var parser = Parser(
			source: Source("sub f is default is export is default { }"), environment: TestEnvironment(declared: commonVariables))
		let program = try parser.parseProgram()
		#expect(program.treeDescription == "(sub f (is default) (is export) (block))")
		#expect(parser.worries.map { $0.message } == ["Duplicate 'is default' trait"])
	}

	@Test("is export written twice is noted and counts once")
	func duplicateExport() throws {
		var parser = Parser(
			source: Source("sub f is export is export { }"), environment: TestEnvironment(declared: commonVariables))
		let program = try parser.parseProgram()
		#expect(program.treeDescription == "(sub f (is export) (block))")
		#expect(parser.worries.map { $0.message } == ["Duplicate 'is export' trait"])
	}

	@Test("a trait with an argument that is not supported is not yet implemented", arguments: [
		"sub f is test-assertion(1) { }",
		"sub f is default(True) { }",
		"class A { method m is export(:ALL) { } }",
	])
	func notYetImplemented(code: String) {
		#expect(failure(of: code)?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("a trait nobody defines is unknown wherever it stands", arguments: [
		"sub f is nonsense { }", "sub f is export is nonsense { }", "sub f is nonsense is export { }",
	])
	func unknownTrait(code: String) {
		#expect(failure(of: code)?.typeName == "X::Comp::Trait::Unknown", "parsing \(code)")
	}

	@Test("the words returns and of name the type of the value a routine gives, like the arrow", arguments: [
		TreeCase("sub f returns Int { }", "(sub f (sig (returns Int)) (block))"),
		TreeCase("sub f of Int { }", "(sub f (sig (returns Int)) (block))"),
		TreeCase("sub f($a) returns Str:D { }", "(sub f (sig (param $a) (returns Str:D)) (block))"),
	])
	func returnTypeAsTrait(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - use lib

@Suite("Parser: use lib")
struct UseLibParserTests {
	static let treeCases: [TreeCase] = [
		TreeCase("use lib <lib>", #"(use lib (words "lib"))"#),
		TreeCase("use lib <lib>;", #"(use lib (words "lib"))"#),
		TreeCase("use lib <a b>;", #"(use lib (words "a" "b"))"#),
		TreeCase("use lib 'lib'", #"(use lib (str "lib"))"#),
		TreeCase("use lib 'a', 'b'", #"(use lib (list , (str "a") (str "b")))"#),
		TreeCase("use lib 'lib';\nsay 1", #"(use lib (str "lib"))"# + "\n(call say (int 1))"),
		TreeCase("use Test;", "(use Test)"),
	]

	@Test("use lib names the directories to look in and does nothing else", arguments: UseLibParserTests.treeCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the environment hears of the statement once, with the arguments in it")
	func environmentHears() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse("use lib <lib>; say 1", environment: environment)
		#expect(environment.usedModules.count == 1)
		let statement = try #require(environment.usedModules.first)
		#expect(statement.target == .module(Name("lib")))
		#expect(statement.arguments != nil)
		#expect(statement.arguments?.treeDescription == #"(words "lib")"#)
	}

	@Test("a use statement without arguments has none")
	func noArguments() throws {
		let environment = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse("use Test;", environment: environment)
		#expect(environment.usedModules.first?.arguments == nil)
		let version = TestEnvironment(declared: commonVariables)
		_ = try Parser.parse("use v6.d;", environment: version)
		#expect(version.usedModules.first?.arguments == nil)
	}

	@Test("the arguments are read like any expression, so names in them must be known")
	func argumentsAreChecked() throws {
		#expect(try tree("use lib $x", declared: ["$x"]) == "(use lib (var $x))")
		let rejected = failure(of: "use lib $nope", declared: [])
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: "$nope"))
	}

	@Test("use lib without anything after it names a repository that is missing")
	func noRepository() {
		for code in ["use lib;", "use lib", "use lib\n"] {
			let rejected = failure(of: code)
			#expect(rejected?.typeName == "X::LibNone", "parsing \(code.debugDescription)")
			#expect(
				rejected?.primary.message == "Must specify at least one repository.  Did you mean 'use lib \"lib\"' ?",
				"parsing \(code.debugDescription)")
		}
	}

	@Test("the error for a missing repository has no attributes of its own")
	func noRepositoryFields() {
		let rejected = failure(of: "use lib;")
		#expect(rejected?.primary.fields.isEmpty == true)
		#expect(rejected?.primary.exceptionFields.map { $0.name } == ["filename", "line", "column", "pos", "pre", "post", "is-compile-time"])
	}

	@Test("a module other than lib takes arguments, which stay unevaluated in the statement")
	func otherModules() throws {
		for code in ["use Foo 1", "use Test 'x'", "use Foo <a>"] {
			let statements = try parsedStatements(code)
			guard case .use(let statement) = try #require(statements.first).kind else {
				Issue.record("expected a use statement for \(code)")
				continue
			}
			#expect(statement.tags.isEmpty, "parsing \(code)")
			#expect(statement.arguments != nil, "parsing \(code)")
		}
	}

	@Test("the statement before lib is untouched")
	func neighbours() throws {
		#expect(
			try tree("use Test;\nuse lib <lib>;", declared: commonVariables) == "(use Test)\n" + #"(use lib (words "lib"))"#)
	}
}
