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

	/// The `BEGIN` constructs the parser handed over, in order, with the range given.
	private(set) var compileTimeCalls: [(phaser: StatementPrefix, range: SourceRange)] = []

	/// Whether `evaluateAtCompileTime` answers with a value (the number of the call, from 1) or with nil.
	var answersCompileTimeCalls = false

	/// The labels declared so far, in order, with the depth of the scope each was declared in.
	private(set) var declaredLabels: [(label: StatementLabel, depth: Int)] = []

	/// The types declared so far, in order, with the depth of the scope each was declared in.
	private(set) var declaredTypes: [(symbol: TypeSymbol, depth: Int)] = []

	/// The attributes declared so far, in order, with the depth of the scope each was declared in.
	private(set) var declaredAttributes: [(variable: Variable, depth: Int)] = []

	/// The invocants declared so far, in order.
	private(set) var declaredInvocants: [Variable] = []

	/// The roles declared so far, in order, with the depth of the scope each was declared in.
	private(set) var declaredRoles: [(symbol: TypeSymbol, depth: Int)] = []

	/// The names given to the types of arguments so far, in order.
	private(set) var declaredTypeCaptures: [TypeCapture] = []

	/// The variables, parameters and names without a sigil declared so far, in order, each as the
	/// scope word (`my`, `our`, `param` or `term`) and the name.
	private(set) var declarationLog: [String] = []

	/// The names without a sigil declared so far, in order, with the depth of the scope each was declared in.
	private(set) var declaredTerms: [(symbol: TermSymbol, depth: Int)] = []

	/// The packages `unit module` and its kin declared so far, in order, with the depth of the scope each was declared in.
	private(set) var declaredUnitPackages: [(symbol: PackageSymbol, depth: Int)] = []

	/// The class or role of the method the text stands in, or nil for text that stands on its own.
	var enclosing: EnclosingObject?

	/// Whether a module stands around the text that does not show it.
	var insideModule = false

	func standsInModule() -> Bool {
		return insideModule
	}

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
		case .variable(let scope, let variable):
			scopes[scopes.count - 1].insert(variable.text)
			declarationLog.append("\(scope.rawValue) \(variable.text)")
		case .parameter(let variable):
			scopes[scopes.count - 1].insert(variable.text)
			declarationLog.append("param \(variable.text)")
		case .routine(let symbol):
			// A routine lives in the scope that encloses it; the `&` prefix
			// keeps routine names apart from variables.
			scopes[scopes.count - 1].insert("&" + symbol.name.text)
			declaredRoutines.append(symbol)
		case .label(let label):
			// The prefix keeps labels apart from variables and routines; a
			// second label of the name in the same scope is a redeclaration.
			let key = "label:" + label.name
			if scopes[scopes.count - 1].contains(key) {
				throw SyntaxError(
					.custom(
						typeName: "X::Redeclaration",
						fields: [SyntaxError.Field("symbol", .string(label.name))],
						message: "Redeclaration of symbol '\(label.name)'."),
					at: label.range.upperBound, in: Source(""))
			}
			scopes[scopes.count - 1].insert(key)
			declaredLabels.append((label, scopes.count))
		case .type(let symbol):
			// The prefix keeps types apart from everything else; a second
			// type of the name in the same scope is a redeclaration.
			// A stub of the name is in nobody's way: the declaration after it
			// defines the type, or stubs it again.
			let key = "type:" + symbol.name.text
			let stubKey = "stub:" + symbol.name.text
			if scopes[scopes.count - 1].contains(key) && scopes[scopes.count - 1].remove(stubKey) == nil {
				throw SyntaxError(
					.custom(
						typeName: "X::Redeclaration",
						fields: [SyntaxError.Field("symbol", .string(symbol.name.text))],
						message: "Redeclaration of symbol '\(symbol.name.text)'."),
					at: symbol.nameRange.upperBound, in: Source(""))
			}
			scopes[scopes.count - 1].insert(key)
			declaredTypes.append((symbol, scopes.count))
		case .attribute(let variable):
			declaredAttributes.append((variable, scopes.count))
		case .invocant(let variable):
			scopes[scopes.count - 1].insert(variable.text)
			declaredInvocants.append(variable)
		case .role(let symbol):
			// A role is a type that may be declared again under its name:
			// only a type of the name that is no role is in its way.
			let key = "type:" + symbol.name.text
			let roleKey = "role:" + symbol.name.text
			if scopes[scopes.count - 1].contains(key) && !scopes[scopes.count - 1].contains(roleKey) {
				throw SyntaxError(
					.custom(
						typeName: "X::Redeclaration",
						fields: [SyntaxError.Field("symbol", .string(symbol.name.text))],
						message: "Redeclaration of symbol '\(symbol.name.text)'."),
					at: symbol.nameRange.upperBound, in: Source(""))
			}
			scopes[scopes.count - 1].insert(key)
			scopes[scopes.count - 1].insert(roleKey)
			declaredRoles.append((symbol, scopes.count))
		case .typeCapture(let capture):
			scopes[scopes.count - 1].insert("type:" + capture.name.text)
			declaredTypeCaptures.append(capture)
		case .term(let symbol):
			// The prefix keeps names without a sigil apart from everything
			// else; a second one of the name in the same scope is a
			// redeclaration, reported just past the name.
			let key = "term:" + symbol.name
			if scopes[scopes.count - 1].contains(key) {
				throw SyntaxError(
					.custom(
						typeName: "X::Redeclaration",
						fields: [SyntaxError.Field("symbol", .string(symbol.name))],
						message: "Redeclaration of symbol '\(symbol.name)'."),
					at: symbol.nameRange.upperBound, in: Source(""))
			}
			scopes[scopes.count - 1].insert(key)
			declaredTerms.append((symbol, scopes.count))
			declarationLog.append("term \(symbol.name)")
		case .unitPackage(let symbol):
			// The name stands for the package from here on, like a class.
			scopes[scopes.count - 1].insert("type:" + symbol.name.text)
			declaredUnitPackages.append((symbol, scopes.count))
		case .placeholder(let variable):
			// The name as written and the same name without its twigil are one variable.
			scopes[scopes.count - 1].insert(variable.text)
			scopes[scopes.count - 1].insert(variable.sigil.rawValue + variable.name)
			declarationLog.append("placeholder \(variable.text)")
		case .constantVariable(let scope, let variable):
			// A second constant of the name in the same scope is a
			// redeclaration, reported just past the name.
			let key = "constant:" + variable.text
			if scopes[scopes.count - 1].contains(key) {
				throw SyntaxError(
					.custom(
						typeName: "X::Redeclaration",
						fields: [SyntaxError.Field("symbol", .string(variable.text))],
						message: "Redeclaration of symbol '\(variable.text)'."),
					at: variable.range.upperBound, in: Source(""))
			}
			scopes[scopes.count - 1].insert(key)
			scopes[scopes.count - 1].insert(variable.text)
			declarationLog.append("\(scope?.rawValue ?? "implied") constant \(variable.text)")
		}
	}

	/// The text `compileTimeText` answers with for any expression; nil for a
	/// value that is not known while the program is read.
	var compileTimeAnswer: String?

	func compileTimeText(of expression: Expr, range: SourceRange) throws -> String? {
		return compileTimeAnswer
	}

	/// The exported subsets and enumerations reported so far, in order.
	private(set) var exportedTypes: [(name: String, keys: [String], tags: [String])] = []

	func typeExported(_ name: Name, enumKeys: [String], export: ExportTrait) {
		exportedTypes.append((name.text, enumKeys, export.tags))
	}

	/// What `use variables` says in this environment; nil without the pragma.
	var variablesDefinedness: TypeDefinedness?

	/// What `use parameters` says in this environment; nil without the pragma.
	var parametersDefinedness: TypeDefinedness?

	/// What `use attributes` says in this environment; nil without the pragma.
	var attributesDefinedness: TypeDefinedness?

	func defaultDefinedness(of kind: DefinednessPragma) -> TypeDefinedness? {
		switch kind {
		case .variables:
			return variablesDefinedness
		case .parameters:
			return parametersDefinedness
		case .attributes:
			return attributesDefinedness
		default:
			return nil
		}
	}

	/// What `enumKeys` answers with; nil for an environment that cannot tell the keys.
	var enumKeysAnswer: EvaluatedEnumKeys?

	func enumKeys(of values: Expr, range: SourceRange) throws -> EvaluatedEnumKeys? {
		return enumKeysAnswer
	}

	func evaluateAtCompileTime(_ phaser: StatementPrefix, range: SourceRange) throws -> CompileTimeValueID? {
		compileTimeCalls.append((phaser, range))
		return answersCompileTimeCalls ? CompileTimeValueID(compileTimeCalls.count) : nil
	}

	/// The named routines the parser announced as read to their end, in order.
	private(set) var completedRoutines: [RoutineDeclaration] = []

	func routineCompleted(_ declaration: RoutineDeclaration) {
		completedRoutines.append(declaration)
	}

	/// The classes, grammars and roles the parser announced as read to their end, in order.
	private(set) var completedTypes: [CompletedType] = []

	func typeCompleted(_ declaration: CompletedType) throws {
		completedTypes.append(declaration)
		// The scope the type was declared in is the current one again.
		if declaration.isStub {
			scopes[scopes.count - 1].insert("stub:" + declaration.name.text)
		}
	}

	/// The bodies of `augment` the parser announced as read to their end, in order, each with the
	/// depth of the scope that is current then.
	private(set) var augmentedTypes: [(augmentation: TypeAugmentation, depth: Int)] = []

	func typeAugmented(_ augmentation: TypeAugmentation) throws {
		augmentedTypes.append((augmentation, scopes.count))
	}

	func use(_ statement: UseStatement) throws {
		usedModules.append(statement)
		guard case .module(let name) = statement.target else {
			return
		}
		if statement.keyword == .require {
			declareRequired(statement, module: name)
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

	/// What `require` makes known to the text that follows: the name of the
	/// module, which has no parts when an expression gives it, and the names
	/// listed after it.
	private func declareRequired(_ statement: UseStatement, module: Name) {
		if !module.parts.isEmpty {
			scopes[scopes.count - 1].insert("type:" + module.text)
		}
		var words: [String] = []
		switch statement.arguments?.kind {
		case .wordList(let list)?:
			words = list.words
		case .string(let text)?:
			words = [text]
		default:
			break
		}
		// A routine is kept as `&` and its name, a variable as written.
		scopes[scopes.count - 1].formUnion(words)
	}

	func enclosingObject() -> EnclosingObject? {
		return enclosing
	}

	/// The package declarators each module gives, by the name of the module.
	var declaratorsByModule: [String: [PackageDeclarator]] = [:]

	/// The package declarators in effect where the text is compiled.
	var declaratorsAtStart: [PackageDeclarator] = []

	/// Whether a `trait_mod:<is>` of another unit is in sight.
	var traitModifiers = false

	func visibleDeclarators() -> [PackageDeclarator] {
		return declaratorsAtStart
	}

	func importedDeclarators(by statement: UseStatement) -> [PackageDeclarator] {
		guard case .module(let name) = statement.target else {
			return []
		}
		return declaratorsByModule[name.text] ?? []
	}

	func traitModifiersAreVisible() -> Bool {
		return traitModifiers
	}

	/// The named sequences this environment knows, by name in capitals with single spaces.
	static let namedSequences: [String: String] = [
		"LATIN SMALL LETTER A WITH MACRON AND GRAVE": "\u{101}\u{300}",
		"WOMAN GESTURING OK": "\u{1F646}\u{200D}\u{2640}\u{FE0F}",
	]

	func unicodeSequence(named name: String) -> String? {
		let key = name.split(whereSeparator: { $0 == " " }).joined(separator: " ").uppercased()
		return TestEnvironment.namedSequences[key]
	}

	func isDeclared(_ variable: Variable) -> Bool {
		// The topic, the match and the exception variable are always there.
		if variable.text == "$_" || variable.text == "$/" || variable.text == "$!" {
			return true
		}
		return scopes.contains { $0.contains(variable.text) }
	}

	func classify(_ name: Name) -> NameKind {
		// A label of an open scope hides a routine or a type of its name.
		if scopes.contains(where: { $0.contains("label:" + name.text) }) {
			return .label
		}
		// A name without a sigil: `my \x`, a parameter `\x`, a constant.
		if scopes.contains(where: { $0.contains("term:" + name.text) }) {
			return .term
		}
		// A class of the program, from its declaration to the end of the scope around it.
		if scopes.contains(where: { $0.contains("type:" + name.text) }) {
			return .type
		}
		// The exception classes, which are written with their packages.
		if name.text.contains("::") && (name.text.hasPrefix("X::") || name.text.hasPrefix("CX::")) && !name.text.hasSuffix("::") {
			return .type
		}
		switch name.text {
		case "Mu", "Any", "Cool", "Int", "Num", "Str", "Bool", "Nil", "Pair",
			"Junction", "Callable", "Capture", "UInt", "Blob", "Iterator", "IO::Path", "Distribution", "Map":
			return .type
		case "True", "False", "Bool::True", "Bool::False", "Kept":
			// The values of an enumeration, which are also reached through the name of their type.
			return .term
		case "say", "print", "abs", "die", "return", "flat", "defined", "time", "rand", "now":
			// `time`, `rand` and `now` are terms of the operator table that the program may
			// shadow with a routine of its own; the environment knows them as routines.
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
