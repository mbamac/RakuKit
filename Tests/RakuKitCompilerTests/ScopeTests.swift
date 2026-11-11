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
	// The classes a parameter may be declared with, as the runtime has them.
	let types: [(name: String, id: TypeID)] = [
		(name: "Mu", id: .mu), (name: "Any", id: .any), (name: "Cool", id: .cool),
		(name: "Int", id: .int), (name: "Num", id: .num), (name: "Str", id: .str),
	]
	let environment = CompilerEnvironment(source: source, types: types, routines: ["say", "probe"])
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

// MARK: Routines, parameters and the variables of a routine

@Suite("Scopes: routines")
struct RoutineScopeTests {
	@Test("a routine is declared in the scope around it, under its name with the sigil &")
	func routineDeclaration() throws {
		let parsed = try parseWithEnvironment("my $v; sub f { 1 }")
		let declared = parsed.environment.declarations(in: parsed.environment.unitScope)
		#expect(declared.map(\.name) == ["$v", "&f"])
		#expect(declared.map(\.role) == [.variable, .routine])
		#expect(declared.map(\.scope) == [.my, .my])
	}

	@Test("the scope of a routine holds its parameters and is of the kind routine")
	func parameters() throws {
		let parsed = try parseWithEnvironment("sub f($x, @y) { my $z }")
		let environment = parsed.environment
		#expect(environment.scopeCount == 2)
		#expect(environment.kind(of: environment.unitScope) == nil)
		#expect(environment.kind(of: ScopeID(1)) == .routine)
		#expect(environment.parent(of: ScopeID(1)) == environment.unitScope)
		let declared = environment.declarations(in: ScopeID(1))
		#expect(declared.map(\.name) == ["$x", "@y", "$z"])
		#expect(declared.map(\.role) == [.parameter, .parameter, .variable])
	}

	@Test("a block that is not the body of a routine is of the kind block")
	func blockKind() throws {
		let parsed = try parseWithEnvironment("{ 1 }; sub f { { 2 } }")
		let environment = parsed.environment
		#expect(environment.kind(of: ScopeID(1)) == .block)
		#expect(environment.kind(of: ScopeID(2)) == .routine)
		#expect(environment.kind(of: ScopeID(3)) == .block)
		#expect(environment.parent(of: ScopeID(3)) == ScopeID(2))
	}

	@Test("a routine inside a routine is declared in the scope of the outer one")
	func nestedRoutine() throws {
		let parsed = try parseWithEnvironment("sub outer { sub inner { 1 } }")
		let environment = parsed.environment
		#expect(environment.declarations(in: environment.unitScope).map(\.name) == ["&outer"])
		#expect(environment.declarations(in: ScopeID(1)).map(\.name) == ["&inner"])
		#expect(environment.parent(of: ScopeID(2)) == ScopeID(1))
	}

	@Test("a routine tells whether it was declared alone or as a multi candidate")
	func multiplicity() throws {
		let single = try parseWithEnvironment("sub f { 1 }").environment
		#expect(single.routineMultiplicity(named: "f", in: single.unitScope) == .single)
		#expect(single.routineMultiplicity(named: "g", in: single.unitScope) == nil)
		let multi = try parseWithEnvironment("multi f($a) { 1 }; multi f($a, $b) { 2 }").environment
		#expect(multi.routineMultiplicity(named: "f", in: multi.unitScope) == .multi)
	}

	@Test("the candidates of a multi are one name in the scope, with a scope for each")
	func multiCandidates() throws {
		let environment = try parseWithEnvironment("multi f($a) { 1 }; multi f($a, $b) { 2 }; multi f(Int $a, Int $b, Int $c) { 3 }").environment
		#expect(environment.declarations(in: environment.unitScope).map(\.name) == ["&f"])
		#expect(environment.scopeCount == 4)
		#expect(environment.declarations(in: ScopeID(2)).map(\.name) == ["$a", "$b"])
	}

	@Test("a multi may be declared again in an inner scope and the inner scope has its own record")
	func multiInABlock() throws {
		let environment = try parseWithEnvironment("multi f($a) { 1 }; { multi f($a, $b) { 2 } }").environment
		#expect(environment.routineMultiplicity(named: "f", in: environment.unitScope) == .multi)
		#expect(environment.routineMultiplicity(named: "f", in: ScopeID(2)) == .multi)
	}

	@Test("a routine declared in a block is not known after the block")
	func routineEndsWithItsBlock() throws {
		let parsed = try parseWithEnvironment("{ sub inner { 1 } }")
		#expect(parsed.environment.classify(Name("inner")) == .unknown)
		#expect(parsed.environment.routineMultiplicity(named: "inner", in: ScopeID(1)) == .single)
	}

	@Test("a routine of the program is classified as a routine, also when it has the name of a built-in")
	func classification() throws {
		let source = Source("sub say { 1 }; sub mine { 3 }")
		let environment = CompilerEnvironment(source: source, types: [(name: "Int", id: .int)], routines: ["say"])
		var parser = Parser(source: source, environment: environment)
		_ = try parser.parseProgram()
		#expect(environment.classify(Name("mine")) == .routine)
		#expect(environment.classify(Name("say")) == .routine)
		#expect(environment.classify(Name("Int")) == .type)
	}

	@Test("a routine can be called in front of its declaration")
	func callBeforeDeclaration() throws {
		let parsed = try parseWithEnvironment("later(1); sub later($x) { $x }")
		#expect(parsed.environment.declarations(in: parsed.environment.unitScope).map(\.name) == ["&later"])
	}

	@Test("a second routine of one name is an X::Redeclaration error with the text of the language")
	func routineRedeclared() throws {
		let failure = try parseFailure("sub f { 1 }; sub f { 2 }")
		#expect(failure.primary.message == "Redeclaration of routine 'f'. Did you mean to declare a multi-sub?")
	}

	@Test("a multi and a sub of one name, in either order, are the same error")
	func multiAndSub() throws {
		let first = try parseFailure("multi f($a) { 1 }; sub f($a, $b) { 2 }")
		#expect(first.primary.message.hasPrefix("Redeclaration of routine 'f'"))
		let second = try parseFailure("sub f($a) { 1 }; multi f($a, $b) { 2 }")
		#expect(second.primary.message.hasPrefix("Redeclaration of routine 'f'"))
	}

	@Test("a parameter named twice is an X::Redeclaration error")
	func parameterTwice() throws {
		let failure = try parseFailure("sub f($x, $x) { 1 }")
		#expect(failure.primary.message.hasPrefix("Redeclaration of symbol '$x'"))
	}

	@Test("the same routine name in two scopes is allowed")
	func sameNameInTwoScopes() throws {
		let parsed = try parseWithEnvironment("sub f { 1 }; { sub f { 2 } }")
		#expect(parsed.environment.worries.isEmpty)
	}

	@Test("a parameter and a variable of the body of one name: the body may not declare it again quietly")
	func parameterAndVariable() throws {
		let parsed = try parseWithEnvironment("sub f($x) { my $x }")
		#expect(parsed.environment.worries.count == 1)
		#expect(parsed.environment.worries.first?.typeName == "X::Redeclaration")
	}
}

@Suite("Scopes: what a scope takes from outside")
struct OuterUseTests {
	@Test("a routine that names a variable of the unit uses an outer name; the unit does not")
	func routineUsesOuter() throws {
		let environment = try parseWithEnvironment("my $x = 1; sub f { $x }").environment
		#expect(environment.usesOuter("$x", in: ScopeID(1)))
		#expect(!environment.usesOuter("$x", in: environment.unitScope))
	}

	@Test("a routine that declares the name itself uses nothing from outside")
	func ownNameIsNotOuter() throws {
		let environment = try parseWithEnvironment("my $x = 1; sub f { my $x = 2; $x }").environment
		#expect(!environment.usesOuter("$x", in: ScopeID(1)))
	}

	@Test("a parameter is not an outer name")
	func parameterIsNotOuter() throws {
		let environment = try parseWithEnvironment("sub f($x) { $x }").environment
		#expect(!environment.usesOuter("$x", in: ScopeID(1)))
	}

	@Test("every scope between the use and the declaration takes the name from outside, a level in between included")
	func intermediateLevel() throws {
		let environment = try parseWithEnvironment("my $x = 1; sub a { sub b { sub c { $x } } }").environment
		#expect(environment.usesOuter("$x", in: ScopeID(1)))
		#expect(environment.usesOuter("$x", in: ScopeID(2)))
		#expect(environment.usesOuter("$x", in: ScopeID(3)))
		#expect(!environment.usesOuter("$x", in: environment.unitScope))
	}

	@Test("a scope that only declares a name used by its inner scopes does not take it from outside")
	func declaringScopeIsNotMarked() throws {
		let environment = try parseWithEnvironment("sub a { my $y = 1; sub b { $y } }").environment
		#expect(!environment.usesOuter("$y", in: ScopeID(1)))
		#expect(environment.usesOuter("$y", in: ScopeID(2)))
	}

	@Test("a block that uses the topic takes it from outside")
	func blockUsesTopic() throws {
		let environment = try parseWithEnvironment("{ $_ }; { 1 }").environment
		#expect(environment.usesOuter("$_", in: ScopeID(1)))
		#expect(!environment.usesOuter("$_", in: ScopeID(2)))
	}
}

@Suite("Scopes: $/ and $! belong to a routine")
struct RoutineVariableTests {
	@Test("$/ and $! used in the unit are variables of the unit")
	func inTheUnit() throws {
		let environment = try parseWithEnvironment("$/; $!").environment
		let declared = environment.declarations(in: environment.unitScope)
		#expect(declared.map(\.name) == ["$/", "$!"])
		#expect(declared.map(\.role) == [.variable, .variable])
		#expect(declared.map(\.scope) == [.my, .my])
	}

	@Test("$/ and $! used in a routine are variables of that routine, not of the unit")
	func inARoutine() throws {
		let environment = try parseWithEnvironment("sub f { $/; $! }").environment
		#expect(environment.declarations(in: environment.unitScope).map(\.name) == ["&f"])
		#expect(environment.declarations(in: ScopeID(1)).map(\.name) == ["$/", "$!"])
	}

	@Test("a bare block shares the variable of the routine or unit around it")
	func inABlock() throws {
		let inUnit = try parseWithEnvironment("{ $/ }").environment
		#expect(inUnit.declarations(in: inUnit.unitScope).map(\.name) == ["$/"])
		#expect(inUnit.declarations(in: ScopeID(1)).isEmpty)
		let inRoutine = try parseWithEnvironment("sub f { { $! } }").environment
		#expect(inRoutine.declarations(in: ScopeID(1)).map(\.name) == ["$!"])
		#expect(inRoutine.declarations(in: ScopeID(2)).isEmpty)
	}

	@Test("a routine that never names them declares neither")
	func neverNamed() throws {
		let environment = try parseWithEnvironment("sub f { 1 }; $/").environment
		#expect(environment.declarations(in: ScopeID(1)).isEmpty)
	}

	@Test("two routines have a variable each, and the unit its own, whichever names it first")
	func oneEach() throws {
		let environment = try parseWithEnvironment("$!; sub f { $! }; sub g { $! }").environment
		#expect(environment.declarations(in: environment.unitScope).map(\.name) == ["$!", "&f", "&g"])
		#expect(environment.declarations(in: ScopeID(1)).map(\.name) == ["$!"])
		#expect(environment.declarations(in: ScopeID(2)).map(\.name) == ["$!"])
	}

	@Test("the topic is a variable of the routine that uses it, and of the unit outside any routine", arguments: ["$_", "$/", "$!"])
	func implicitVariablesHaveTheSameHome(_ name: String) throws {
		let inRoutine = try parseWithEnvironment("sub f { \(name) }").environment
		#expect(inRoutine.declarations(in: inRoutine.unitScope).map(\.name) == ["&f"])
		#expect(inRoutine.declarations(in: ScopeID(1)).map(\.name) == [name])
		let inBlockInRoutine = try parseWithEnvironment("sub f { { \(name) } }").environment
		#expect(inBlockInRoutine.declarations(in: ScopeID(1)).map(\.name) == [name])
		#expect(inBlockInRoutine.declarations(in: ScopeID(2)).isEmpty)
		let inUnitBlock = try parseWithEnvironment("{ \(name) }").environment
		#expect(inUnitBlock.declarations(in: inUnitBlock.unitScope).map(\.name) == [name])
		#expect(inUnitBlock.declarations(in: ScopeID(1)).isEmpty)
	}

	@Test("a routine declares its own variable even when the unit named it first", arguments: ["$_", "$/", "$!"])
	func routineDoesNotTakeTheVariableOfTheUnit(_ name: String) throws {
		let environment = try parseWithEnvironment("\(name); sub f { \(name) }").environment
		#expect(environment.declarations(in: environment.unitScope).map(\.name) == [name, "&f"])
		#expect(environment.declarations(in: ScopeID(1)).map(\.name) == [name])
		#expect(!environment.usesOuter(name, in: ScopeID(1)))
	}

	@Test("a nested routine declares its own variable too, and a block between shares the routine's")
	func nestedRoutineHasItsOwn() throws {
		let environment = try parseWithEnvironment("sub f { $_; { sub g { $_ } } }").environment
		#expect(environment.declarations(in: ScopeID(1)).map(\.name) == ["$_"])
		#expect(environment.declarations(in: ScopeID(2)).map(\.name) == ["&g"])
		let inner = environment.declarations(in: ScopeID(3)).map(\.name)
		#expect(inner == ["$_"], "\(inner)")
	}

	@Test("using one twice in a routine declares it once")
	func declaredOnce() throws {
		let environment = try parseWithEnvironment("sub f { $/; $/; $/ }").environment
		#expect(environment.declarations(in: ScopeID(1)).map(\.name) == ["$/"])
	}
}

@Suite("Scopes: an environment that asks the runtime")
struct LiveEnvironmentTests {
	@Test("an environment made on a live runtime sees a type defined after it was made")
	func typeDefinedLater() throws {
		var runtime = try makeCompilerRuntime(.plain, recorder: CallRecorder())
		try withUnsafeMutablePointer(to: &runtime) { pointer in
			let environment = CompilerEnvironment(source: Source(""), liveRuntime: pointer)
			#expect(environment.classify(Name("Int")) == .type)
			#expect(environment.classify(Name("Widget")) == .unknown)
			_ = try pointer.pointee.defineType(name: "Widget", parents: [.any])
			#expect(environment.classify(Name("Widget")) == .type)
			#expect(environment.typeID(named: "Widget") != nil)
		}
	}

	@Test("an environment made on a live runtime sees a built-in routine registered after it was made")
	func routineRegisteredLater() throws {
		var runtime = try makeCompilerRuntime(.plain, recorder: CallRecorder())
		withUnsafeMutablePointer(to: &runtime) { pointer in
			let environment = CompilerEnvironment(source: Source(""), liveRuntime: pointer)
			#expect(environment.classify(Name("say")) == .routine)
			#expect(environment.classify(Name("late")) == .unknown)
			pointer.pointee.registerRoutine("late") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				.int(1)
			}
			#expect(environment.classify(Name("late")) == .routine)
		}
	}

	@Test("the type of the runtime's own data cells is not a name a program can use")
	func storageIsHidden() throws {
		var runtime = try makeCompilerRuntime(.plain, recorder: CallRecorder())
		withUnsafeMutablePointer(to: &runtime) { pointer in
			let environment = CompilerEnvironment(source: Source(""), liveRuntime: pointer)
			#expect(environment.typeID(named: "RakuKit::Storage") == nil)
			#expect(environment.classify(Name("RakuKit::Storage")) == .unknown)
		}
	}
}

@Suite("Scopes: variables of the surrounding routines in running programs")
struct CaptureSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my $x = 1; sub f { $x }; f()", 1),
		ValueCase("my $x = 1; sub f { sub g { $x }; g() }; f()", 1),
		ValueCase("my $x = 7; sub a { my $f = { my $g = { $x }; $g() }; $f() }; a()", 7),
		ValueCase("my $x = 1; sub a { my $f = { my $g = { $x = $x + 1 }; $g() }; $f() }; a(); $x", 2),
		ValueCase("sub a { my $y = 5; sub b { $y + 1 }; b() }; a()", 6),
		ValueCase("my $x = 1; sub f { my $x = 2; sub g { $x }; g() }; f() * 10 + $x", 21),
		ValueCase("my $x = 1; sub f($x) { $x }; f(2) * 10 + $x", 21),
		ValueCase("sub f($n) { my $m = $n + 1; sub g { $m * 2 }; g() }; f(4)", 10),
		ValueCase("sub outer { my $n = 0; sub step { $n = $n + 1 }; step(); step(); $n }; outer()", 2),
		ValueCase("sub outer($k) { sub twice { $k * 2 }; sub thrice { $k * 3 }; twice() + thrice() }; outer(2)", 10),
		ValueCase("sub mk($k) { return { helper($k) } }; sub helper($v) { $v + 1 }; mk(5)()", 6),
		ValueCase("sub a { my $y = 1; return { my $z = 2; { $y + $z } } }; a()()", 3),
	]

	@Test("a variable of an outer routine is the same variable in an inner one, through any number of levels", arguments: HeapMode.allCases, CaptureSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}
