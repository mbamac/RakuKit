// Tests of lexical scopes: the symbol tables the compiler's environment keeps
// while the parser reads a program, and what scoping means for the values of
// running programs.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

/// Parses code with a `CompilerEnvironment` that knows no types and a few
/// routines, and returns the environment with what the parser reported.
private func parseWithEnvironment(_ code: String) throws -> (environment: CompilerEnvironment, worries: [SyntaxError]) {
	let source = Source(code)
	let environment = CompilerEnvironment(source: source, types: [], routines: ["say", "probe"])
	var parser = Parser(source: source, environment: environment)
	_ = try parser.parseProgram()
	return (environment, parser.worries)
}

/// The failure of parsing code with such an environment; fails the test when
/// the code parses.
private func parseFailure(_ code: String) throws -> ParseFailure {
	do {
		_ = try parseWithEnvironment(code)
	} catch let failure as ParseFailure {
		return failure
	}
	Issue.record("\(code.debugDescription) parsed, but an error was expected")
	throw ScopeTestError.parsed
}

private enum ScopeTestError: Error {
	case parsed
}

// MARK: The environment on its own

@Suite("Scopes: the compiler's environment")
struct EnvironmentTests {
	@Test("the scope of the unit exists before anything is parsed and has no parent")
	func unitScope() throws {
		let source = Source("")
		let environment = CompilerEnvironment(source: source, types: [], routines: [])
		#expect(environment.scopeCount == 1)
		#expect(environment.parent(of: environment.unitScope) == nil)
		#expect(environment.declarations(in: environment.unitScope).isEmpty)
		#expect(environment.worries.isEmpty)
	}

	@Test("declaring a variable twice in one scope warns once and keeps one variable")
	func redeclarationWarns() throws {
		let parsed = try parseWithEnvironment("my $x; my $x")
		#expect(parsed.environment.worries.count == 1)
		#expect(parsed.environment.worries.first?.typeName == "X::Redeclaration")
		let declared = parsed.environment.declarations(in: parsed.environment.unitScope)
		#expect(declared.map(\.name) == ["$x"])
	}

	@Test("three declarations of one name warn twice and still keep one variable")
	func repeatedRedeclaration() throws {
		let parsed = try parseWithEnvironment("my $x; my $x; my $x")
		#expect(parsed.environment.worries.count == 2)
		#expect(parsed.environment.declarations(in: parsed.environment.unitScope).count == 1)
	}

	@Test("the same name in two different scopes is two variables and no warning")
	func shadowingDoesNotWarn() throws {
		let parsed = try parseWithEnvironment("my $x; { my $x }")
		#expect(parsed.environment.worries.isEmpty)
		#expect(parsed.environment.declarations(in: parsed.environment.unitScope).map(\.name) == ["$x"])
		#expect(parsed.environment.declarations(in: ScopeID(1)).map(\.name) == ["$x"])
	}

	@Test("using an outer name and then declaring it in the same block is an X::Redeclaration::Outer error")
	func outerUseThenDeclaration() throws {
		let failure = try parseFailure("my $m; { $m; my $m }")
		#expect(failure.primary.typeName == "X::Redeclaration::Outer")
		#expect(failure.primary.message.contains("'$m'"))
		#expect(failure.primary.message.contains("OUTER::<$m>"))
	}

	@Test("assigning an outer variable counts as using it")
	func outerAssignmentThenDeclaration() throws {
		let failure = try parseFailure("my $m = 1; { $m = 2; my $m = 3; }")
		#expect(failure.primary.typeName == "X::Redeclaration::Outer")
	}

	@Test("a use in a nested block commits the enclosing blocks to the outer meaning too")
	func nestedUseThenDeclaration() throws {
		let failure = try parseFailure("my $m; { { $m }; my $m }")
		#expect(failure.primary.typeName == "X::Redeclaration::Outer")
	}

	@Test("an outer name used in one block can be declared in a block next to it")
	func siblingBlockMayDeclare() throws {
		let parsed = try parseWithEnvironment("my $m;\n{ $m };\n{ my $m }")
		#expect(parsed.environment.worries.isEmpty)
		#expect(parsed.environment.scopeCount == 3)
	}

	@Test("declaring a name in a block and then using it there is fine")
	func declareThenUse() throws {
		let parsed = try parseWithEnvironment("my $m; { my $m; $m }")
		#expect(parsed.environment.worries.isEmpty)
	}

	@Test("the topic variable needs no declaration and enters the scope of the unit when first used")
	func topic() throws {
		let source = Source("$_")
		let environment = CompilerEnvironment(source: source, types: [], routines: [])
		#expect(environment.declarations(in: environment.unitScope).isEmpty)
		var parser = Parser(source: source, environment: environment)
		_ = try parser.parseProgram()
		let declared = environment.declarations(in: environment.unitScope)
		#expect(declared.map(\.name) == ["$_"])
		#expect(declared.first?.scope == .my)
	}

	@Test("the topic used in a block is declared in the scope of the unit, not in the block")
	func topicInABlock() throws {
		let parsed = try parseWithEnvironment("{ $_ }")
		#expect(parsed.environment.declarations(in: parsed.environment.unitScope).map(\.name) == ["$_"])
		#expect(parsed.environment.declarations(in: ScopeID(1)).isEmpty)
	}

	@Test("an our variable in a block is a declaration of that block, marked as our")
	func ourInABlock() throws {
		let parsed = try parseWithEnvironment("{ our $x }")
		let declared = parsed.environment.declarations(in: ScopeID(1))
		#expect(declared.map(\.name) == ["$x"])
		#expect(declared.first?.scope == .our)
		#expect(parsed.environment.declarations(in: parsed.environment.unitScope).isEmpty)
	}

	@Test("my and our variables of one scope are listed in source order with their declarators")
	func declarationOrder() throws {
		let parsed = try parseWithEnvironment("my $b; our $a; my $c")
		let declared = parsed.environment.declarations(in: parsed.environment.unitScope)
		#expect(declared.map(\.name) == ["$b", "$a", "$c"])
		#expect(declared.map(\.scope) == [.my, .our, .my])
	}

	@Test("nested blocks are numbered in the order they are opened and know their parents")
	func scopeTree() throws {
		let parsed = try parseWithEnvironment("my $a = 1; { my $b = 2; { my $c = 3 } }; { my $d = 4 }")
		let environment = parsed.environment
		#expect(environment.scopeCount == 4)
		#expect(environment.parent(of: ScopeID(1)) == environment.unitScope)
		#expect(environment.parent(of: ScopeID(2)) == ScopeID(1))
		#expect(environment.parent(of: ScopeID(3)) == environment.unitScope)
		#expect(environment.declarations(in: ScopeID(1)).map(\.name) == ["$b"])
		#expect(environment.declarations(in: ScopeID(2)).map(\.name) == ["$c"])
		#expect(environment.declarations(in: ScopeID(3)).map(\.name) == ["$d"])
	}

	@Test("the declaration records where the variable is written")
	func declarationRange() throws {
		let parsed = try parseWithEnvironment("1; my $x")
		let declared = parsed.environment.declarations(in: parsed.environment.unitScope)
		let range = try #require(declared.first?.range)
		#expect(Source("1; my $x").text(in: range) == "$x")
	}

	@Test("names are classified from the snapshot the environment was made with")
	func classification() throws {
		let source = Source("")
		let environment = CompilerEnvironment(source: source, types: [], routines: ["say"])
		#expect(environment.classify(Name("say")) == .routine)
		#expect(environment.classify(Name("True")) == .term)
		#expect(environment.classify(Name("nothing")) == .unknown)
	}

	@Test("an environment made from a runtime knows the core types and the registered routines")
	func environmentFromRuntime() throws {
		let recorder = CallRecorder()
		let runtime = try makeCompilerRuntime(.plain, recorder: recorder)
		let environment = CompilerEnvironment(source: Source(""), runtime: runtime)
		#expect(environment.classify(Name("Int")) == .type)
		#expect(environment.classify(Name("Any")) == .type)
		#expect(environment.classify(Name("say")) == .routine)
		#expect(environment.typeID(named: "Str") != nil)
		#expect(environment.typeID(named: "NoSuchType") == nil)
	}
}

// MARK: Errors reported by the parser about scopes

@Suite("Scopes: errors about variables")
struct ScopeErrorTests {
	@Test("a variable declared in a block is not visible after it")
	func blockVariableEnds() throws {
		let failure = try parseFailure("{ my $q = 1 };\n$q")
		#expect(failure.primary.typeName == "X::Undeclared")
		#expect(failure.primary.line == 2)
	}

	@Test("a variable used before its declaration is undeclared")
	func useBeforeDeclaration() throws {
		let failure = try parseFailure("$y; my $y = 1")
		#expect(failure.primary.typeName == "X::Undeclared")
	}

	@Test("a variable cannot be used in its own initializer")
	func ownInitializer() throws {
		let failure = try parseFailure("my $x = 1; { my $x = $x + 1 }")
		#expect(failure.primary.typeName == "X::Syntax::Variable::Initializer")
	}

	@Test("an our variable of a block is not visible after the block")
	func ourDoesNotLeak() throws {
		let failure = try parseFailure("{ our $w = 7 };\n$w")
		#expect(failure.primary.typeName == "X::Undeclared")
	}
}

// MARK: Scoping in running programs

@Suite("Scopes: running programs")
struct ScopeSemanticsTests {
	static let values: [ValueCase] = [
		// A variable in a block hides the outer one only inside the block.
		ValueCase("my $x = 5; { my $x = 6 }; $x", 5),
		ValueCase("my $m = 1;\n{ my $m = 3; };\n$m", 1),
		ValueCase("my $x = 5; { my $x = 6; $x }", 6),
		// Without a declaration of its own, the block sees the outer variable.
		ValueCase("my $x = 5; { $x = 7 }; $x", 7),
		ValueCase("my $x = 5; { my $y = $x + 1; $y }", 6),
		ValueCase("my $a = 1; { my $b = 2; { my $c = 3; $a + $b + $c } }", 6),
		ValueCase("my $a = 1; { my $a = 2; { my $a = 3; $a } }", 3),
		ValueCase("my $a = 1; { my $a = 2; { my $a = 3 }; $a }", 2),
		// Declaring twice in one scope is one variable.
		ValueCase("my $x = 1; my $x; $x", 1),
		ValueCase("my $x = 1; my $x = 2; $x", 2),
		// A package variable is the same variable wherever it is named.
		ValueCase("our $x = 5; { our $x = 6 }; $x", 6),
		ValueCase("our $x = 5;\n{ my $x = 999; { our $x; $x + 3 } }", 8),
		ValueCase("our $x = 'a';\n{ our $x = 'b'; };\n$x", "b"),
		ValueCase("our $x = 'a';\n{ our $x; $x = 'c' };\n$x", "c"),
		ValueCase("{ our $p = 1 }; { our $p; $p + 1 }", 2),
		ValueCase("our $x = 1; { { { our $x = 4 } } }; $x", 4),
		// The container of a variable exists before its declaration runs.
		ValueCase("0 && (my $z = 5); $z", .type("Any")),
		ValueCase("my $z; $z", .type("Any")),
		ValueCase("1 && (my $z = 5); $z", 5),
	]

	@Test("a variable means what the nearest scope that declares it says", arguments: HeapMode.allCases, ScopeSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("a block's own variable is made fresh every time the block is entered", arguments: HeapMode.allCases)
	func freshVariablePerBlock(_ mode: HeapMode) throws {
		let run = try runProgram("{ my $x; say $x; $x = 1; say $x };\n{ my $x; say $x }", mode)
		#expect(run.says == [[.type("Any")], [1], [.type("Any")]], "\(run.summary)")
	}

	@Test("output of nested scopes is in the order of the statements", arguments: HeapMode.allCases)
	func nestedOutput(_ mode: HeapMode) throws {
		let run = try runProgram("my $x = 1; { my $x = 2; say 'inner ', $x; }; say 'outer ', $x", mode)
		#expect(run.says == [["inner ", 2], ["outer ", 1]], "\(run.summary)")
	}

	@Test("a package variable outlives the unit that set it, and a lexical variable does not", arguments: HeapMode.allCases)
	func packageVariableAcrossUnits(_ mode: HeapMode) throws {
		let run = try runUnits(["our $p = 7", "our $p; $p + 1"], mode)
		#expect(run.value == 8, "\(run.summary)")
		let lexical = try runUnits(["my $q = 7", "$q"], mode)
		let failure = try #require(lexical.failure, "\(lexical.summary)")
		#expect(failure.primary.typeName == "X::Undeclared")
	}

	@Test("a package variable can be changed by a later unit and read by the one after", arguments: HeapMode.allCases)
	func packageVariableChanges(_ mode: HeapMode) throws {
		let run = try runUnits(["our $c = 0", "our $c; $c++", "our $c; $c++", "our $c; $c"], mode)
		#expect(run.value == 2, "\(run.summary)")
	}

	@Test("an our variable nobody has set is an undefined value", arguments: HeapMode.allCases)
	func untouchedPackageVariable(_ mode: HeapMode) throws {
		let run = try runProgram("our $never; $never", mode)
		#expect(run.value == .type("Any"), "\(run.summary)")
	}
}
