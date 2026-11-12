// A stand-in for the compiler's view of scopes, declarations and names, plus
// helpers that parse a piece of code and report the tree or the failure.

import RakuKitSyntax
import Testing

/// A compilation environment that keeps a stack of name sets and classifies
/// a fixed list of names.
final class TestEnvironment: CompilationEnvironment {
	private var scopes: [Set<String>]
	private var nextScope = 1

	/// The identifiers handed out by `enterScope`, in order.
	private(set) var openedScopes: [ScopeID] = []

	/// The routines declared so far, in order.
	private(set) var declaredRoutines: [RoutineSymbol] = []

	/// The kinds handed to `enterScope`, in order.
	private(set) var openedKinds: [ScopeKind] = []

	/// The `use` statements the parser reported, in order.
	private(set) var usedModules: [UseStatement] = []

	/// The number of scopes left open, the outermost one included.
	var depth: Int {
		return scopes.count
	}

	/// - Parameter declared: Variables (with sigil) visible in the outermost scope.
	init(declared: [String] = []) {
		scopes = [Set(declared)]
	}

	func enterScope(_ kind: ScopeKind) -> ScopeID {
		scopes.append([])
		let identifier = ScopeID(nextScope)
		nextScope += 1
		openedScopes.append(identifier)
		openedKinds.append(kind)
		return identifier
	}

	func leaveScope() {
		scopes.removeLast()
	}

	func declare(_ declaration: Declaration) throws {
		switch declaration {
		case .variable(_, let variable):
			scopes[scopes.count - 1].insert(variable.text)
		case .parameter(let variable):
			scopes[scopes.count - 1].insert(variable.text)
		case .routine(let symbol):
			// A routine lives in the scope that encloses it; the `&` prefix
			// keeps routine names apart from variables.
			scopes[scopes.count - 1].insert("&" + symbol.name.text)
			declaredRoutines.append(symbol)
		}
	}

	func use(_ statement: UseStatement) throws {
		usedModules.append(statement)
		guard case .module(let name) = statement.target else {
			return
		}
		if name.text == "Test" {
			// A variable that exists only after the statement was reported:
			// the text that follows can name it only if the parser told the
			// environment before reading on.
			scopes[scopes.count - 1].insert("$brought-by-test")
		}
		if name.text == "Nonesuch" {
			throw SyntaxError(
				.custom(
					typeName: "X::CompUnit::UnsatisfiedDependency", fields: [],
					message: "Could not find Nonesuch"),
				at: 0, in: Source(""))
		}
	}

	func isDeclared(_ variable: Variable) -> Bool {
		// The topic, the match and the exception variable are always there.
		if variable.text == "$_" || variable.text == "$/" || variable.text == "$!" {
			return true
		}
		return scopes.contains { $0.contains(variable.text) }
	}

	func classify(_ name: Name) -> NameKind {
		switch name.text {
		case "Mu", "Any", "Cool", "Int", "Num", "Str", "Bool", "Nil":
			return .type
		case "True", "False":
			return .term
		case "say", "print", "abs", "die", "return", "flat", "defined":
			return .routine
		default:
			if scopes.contains(where: { $0.contains("&" + name.text) }) {
				return .routine
			}
			return .unknown
		}
	}
}

/// The variables most test programs use without declaring them.
let commonVariables = ["$a", "$b", "$x"]

/// The variables the tests of statements, hashes and quoting use without declaring them.
let syntaxVariables = ["$a", "$b", "$x", "$f", "@a", "%h"]

/// Checks that a piece of code parses to the tree of a test case.
func expectParsed(
	_ testCase: TreeCase,
	declared: [String] = syntaxVariables,
	sourceLocation: SourceLocation = #_sourceLocation
) throws {
	let actual = try tree(testCase.code, declared: declared)
	#expect(actual == testCase.tree, "parsing \(testCase.code.debugDescription)", sourceLocation: sourceLocation)
}

/// Parses code and returns its statements.
func parsedStatements(_ code: String, declared: [String] = syntaxVariables) throws -> [Statement] {
	return try Parser.parse(code, environment: TestEnvironment(declared: declared)).statements
}

/// Parses code and returns the tree of the program, one statement per line.
func tree(_ code: String, declared: [String] = commonVariables) throws -> String {
	return try Parser.parse(code, environment: TestEnvironment(declared: declared)).treeDescription
}

/// Parses code that must be rejected.
/// - Returns: The failure, or nil (after recording an issue) when the code parsed.
func failure(
	of code: String,
	declared: [String] = commonVariables,
	operators: OperatorTable = .standard,
	sourceLocation: SourceLocation = #_sourceLocation
) -> ParseFailure? {
	do {
		let program = try Parser.parse(code, environment: TestEnvironment(declared: declared), operators: operators)
		Issue.record("expected a syntax failure, got \(program.treeDescription)", sourceLocation: sourceLocation)
		return nil
	} catch let failure as ParseFailure {
		return failure
	} catch {
		Issue.record("expected a ParseFailure, got \(error)", sourceLocation: sourceLocation)
		return nil
	}
}
