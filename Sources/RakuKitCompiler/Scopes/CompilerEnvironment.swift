// The compiler's side of the parser: lexical scopes, declarations and the
// meaning of bare names.

import RakuKitCore
import RakuKitSyntax
import RakuKitUnicode

/// A name a program declares in a lexical scope: a variable, a parameter, or
/// a routine, which is declared under its name with the sigil `&`.
public struct DeclaredVariable: Equatable, Sendable {
	/// What kind of declaration made the name.
	public enum Role: Equatable, Sendable {
		/// A variable declared with a declarator, or one of the variables
		/// that exist without a declaration (`$_`, `$/`, `$!`).
		case variable
		/// A parameter of the routine whose scope this is.
		case parameter
		/// A routine; ``DeclaredVariable/name`` is its name after `&`.
		case routine
		/// A name without a sigil that stands for a value: `my \x`, a
		/// constant, or one a `use` brought in. A parameter written
		/// without a sigil is a ``parameter``.
		case term
	}

	/// The name with its sigil, as it is looked up: `$x`, `@a`, `&f`; a
	/// name declared without a sigil is the bare name.
	public let name: String
	/// The declarator: `my` or `our`.
	public let scope: DeclarationScope
	/// Where the name is written in the declaration.
	public let range: SourceRange
	/// What kind of declaration made the name.
	public let role: Role
}

/// The symbol tables of one compilation unit.
///
/// The parser reports scopes and declarations here while it reads the
/// program and asks here what a name means. The code generator reads the
/// finished tables: every scope is kept, under the identifier the parser
/// stored in the syntax tree, with its declarations in source order.
///
/// Routines a program declares are lexical: they live in these tables, not
/// in the runtime. What the runtime is asked about is what it alone knows:
/// its types and its built-in routines. An environment made for a
/// compilation asks the runtime itself, so it sees what the program has
/// defined in it so far; an environment made from lists of names answers
/// from those.
public final class CompilerEnvironment: CompilationEnvironment {
	struct ScopeRecord {
		var parent: Int
		// Nil for the scope of the unit, which no construct opens.
		var kind: ScopeKind?
		var variables: [DeclaredVariable]
		// The routines declared here, by name without `&`.
		var routines: [String: RoutineMultiplicity]
		// Names this scope, or a scope nested in it, has taken from an
		// enclosing scope. Declaring one of them here afterwards would
		// change the meaning of code already read.
		var outerUses: Set<String>
		// The routines a `use` in this scope brought in: their names
		// without `&`, and the routines themselves, which the runtime
		// keeps alive.
		var imports: [(name: String, routine: Value)] = []
		// The variables and constants a `use` in this scope brought in,
		// by the name they are declared under here: the container of a
		// variable, the value of a constant. The record of the module
		// keeps them alive.
		var importedValues: [String: Value] = [:]
		// The names declared here without a sigil.
		var terms: Set<String> = []
		// The labels declared here, in source order.
		var labels: [StatementLabel] = []
		// The storage code run while the unit was read was given for the
		// variables of this scope, by name with sigil: the container of
		// each, which the environment keeps alive.
		var compileTimeStorage: [String: Value] = [:]
		// The classes declared here, by name as written. The type of each
		// is filled in when the generator declares the class in the
		// runtime; until then the name is known and the type is not.
		var classes: [String: TypeID] = [:]
		var classNames: Set<String> = []
		// The names among `classNames` that a class, a grammar, a subset
		// or an enumeration of the unit was declared under in this scope:
		// no constant of the scope may take one of them.
		var declaredTypeNames: Set<String> = []
		// The names among `classNames` that roles were declared under: a
		// second declaration of such a name is one more candidate of the
		// role, not a clash.
		var roleNames: Set<String> = []
		// The names among `classNames` that stand for a type known only
		// when the code runs: the type parameters of a role.
		var typeCaptures: Set<String> = []
		// The constants declared in the scope with a value written out,
		// by name: what kind of literal each is and how it is shown.
		var constantLiterals: [String: ConstantLiteral] = [:]
		// The constants declared in the scope with a type, named alone,
		// as their value: the name of the type as written.
		var constantTypes: [String: Name] = [:]
		// True when the scope has said that texts may be compiled while
		// the program runs; see `allowsEval(from:)`.
		var allowsEval = false
		// True when that consent reaches the texts compiled from the
		// scope; see `handsEvalConsentOn(from:)`.
		var handsEvalConsentOn = false
		// What a pragma about definedness said in this scope, by the
		// name of the pragma (`variables`).
		var definedness: [String: TypeDefinedness] = [:]
		// Where `use fatal` and `no fatal` were written in this scope,
		// in source order, and which of the two each was.
		var fatal: [(position: Int, isOn: Bool)] = []
		// The same for `use strict` and `no strict`.
		var strict: [(position: Int, isOn: Bool)] = []
		// In the scope of a package, or of the unit: the constants
		// without a sigil declared so far, in this scope or in a block
		// inside it, that belong to the package.
		var packageTerms: Set<String> = []
		// The operators the program declared in this scope or a `use`
		// brought into it, in the order they were announced; of several
		// with one category and symbol only the one announced last.
		var operators: [OperatorEntry] = []
		// The words that declare a package the way a module asked for,
		// which a `use` brought into this scope, in the order they came.
		var declarators: [DeclaratorEntry] = []
		// The routines declared here with `is export`, in source order,
		// by name without `&`, each with the tags of all its declarations.
		var exportedRoutines: [(name: String, tags: [String])] = []
		// In the body of a class: the names of the methods declared there
		// with `is export`, in source order.
		var exportedMethods: [String] = []
		// The routines an `import` in this scope took from the block of a
		// package of the same unit: the name without `&` and the scope of
		// that block, which holds the routine.
		var localImports: [(name: String, package: Int)] = []
		// The routines an `import` in a block nested in this scope took
		// from the block of a package this scope declares: the name
		// without `&`, the scope of that block, and the name, one no
		// program can write, this scope keeps the routine under for
		// those blocks.
		var hoistedImports: [(name: String, package: Int, home: String)] = []
		// The routines an `import` in this scope took from the block of a
		// package declared further out: the name with `&`, and the name
		// the scope that declares the package keeps the routine under.
		var importAliases: [(name: String, source: String)] = []
		// The classes and roles declared here whose declaration has been
		// read to its end, and those among them declared with `is export`,
		// each with its tags.
		var completedTypeNames: Set<String> = []
		var exportedTypes: [(name: String, tags: [String])] = []
		// The keys of the enumerations among the exported types, by the
		// name of the enumeration: exported with it.
		var exportedEnumKeys: [String: [String]] = [:]
		// The keys of enumerations an `import` in this scope took from
		// the block of a package of the same unit, by key: the scope of
		// that block and the name of the enumeration there.
		var localEnumKeys: [String: (package: Int, type: String)] = [:]
		// The names declared here as keys of enumerations: a second
		// enumeration of the scope may declare a key again.
		var enumKeyNames: Set<String> = []
		// The types declared here with `my`.
		var lexicalTypeNames: Set<String> = []
		// The types an `import` in this scope took from the block of a
		// package of the same unit, by name: the scope of that block,
		// which knows the type.
		var localTypeImports: [String: Int] = [:]
		// In the scope of the block of a package, a class or a role: the
		// classes of that package declared in a block or a routine nested
		// in it, by name: the scope each was declared in. The package
		// knows such a class wherever it names it afterwards.
		var blockTypes: [String: Int] = [:]
	}

	let source: Source
	let types: [String: TypeID]
	let routines: Set<String>
	// The runtime the unit is compiled for, while it is being compiled;
	// nil for an environment that answers from lists.
	let runtime: UnsafeMutablePointer<Runtime>?
	// Where the sources of modules come from.
	let modules: ModuleSources
	// The name of the module whose unit this is; nil for any other unit.
	var moduleName: String?
	// The package the scope of the unit became with `unit module`.
	var unitPackage: Name?
	// Whether that package was declared with `module`.
	var unitPackageIsModule = false
	// The blocks of the packages declared with `module`, each with the
	// type that stands for its module: the scope of the block is the key.
	// The code generator fills it in as it meets the declarations.
	var moduleBodies: [Int: TypeID] = [:]
	// Where the names of the modules stand that a `require` made names
	// of their scopes.
	var requiredModulePlaces: Set<Int> = []
	// True once a `require` or a `use` of a computed name has been read:
	// what such a statement brings is known when the program runs, so a
	// name the unit does not know may still come to stand for something.
	var loadsAtRunTime = false
	// The package declarations the code generator has come by, by where
	// their names stand, and the full names of the modules among them
	// that every scope knows.
	// The variables declared with `our` so far, each by its full name
	// with its sigil, as the runtime keeps it (`$A::B::x`; `$x` outside
	// of every package).
	var ourVariableNames: Set<String> = []

	/// Whether the unit, as far as it has been read, declares a variable
	/// of a package with `our`.
	///
	/// - Parameter name: The full name with its sigil, as the runtime
	///   keeps the variable.
	public func declaresPackageVariable(_ name: String) -> Bool {
		ourVariableNames.contains(name)
	}

	/// True once a routine declared with `our` in a block or in another
	/// routine has been read.
	public var declaresNestedPackageRoutines = false
	// Where the names of the packages stand whose body only says that it
	// is still to be written.
	var stubPackagePlaces: Set<Int> = []
	var metPackageDeclarations: Set<Int> = []
	var declaredModuleNames: Set<String> = []
	var scopes: [ScopeRecord]
	var current = 0
	// True once `use fatal` is written anywhere in the unit: only then
	// does the generator ask what the pragma says about a call.
	var usesFatal = false
	// The scope around the scope of the unit, when the unit is a text
	// compiled while a program runs: what the code that had it compiled
	// can see. See `adoptContext`.
	var contextScope: Int?
	// The routines of the unit scope that earlier units of the same
	// runtime left behind, by name, until this unit declares its own.
	var sessionRoutines: Set<String> = []
	// How the operators among those routines bind, for the parser of this
	// unit; see `importSessionRoutines`.
	var sessionOperators: [OperatorEntry] = []
	// The names with a sigil declared as constants anywhere in the unit.
	var constantVariableNames: Set<String> = []
	// The names without a sigil declared anywhere in the unit.
	public private(set) var declaredTermNames: Set<String> = []
	// The values `BEGIN` constructs gave, in the order they ran, each
	// kept alive by a permanent root. A `CompileTimeValueID` is an index
	// here. The values are kept as they are, next to their roots, because
	// the generator asks for them while it has the runtime to itself.
	var compileTimeValues: [Value] = []
	// Every permanent root slot this environment took, until the
	// compilation is over.
	var compileTimeRoots: [RootIndex] = []
	// The `CHECK` constructs read so far, compiled and not yet run: the
	// code of each, kept alive by one of the roots above, where its value
	// goes among `compileTimeValues`, and where it stands.
	var pendingChecks: [(code: ObjRef, value: Int, position: Int)] = []
	// The `BEGIN` constructs that name the class they stand in
	// (`::?CLASS`), read and neither compiled nor run: the class is told
	// to the runtime only when the unit has been read. Each with the scope
	// it stands in, where its value goes among `compileTimeValues`, and
	// where it stands. The generator of the unit runs them once it has
	// declared the classes (`CodeGenerator.runClassBegins`).
	var classBegins: [(phaser: StatementPrefix, scope: ScopeID, value: Int, position: Int)] = []
	// The classes whose body declares `method ^parameterize`, by the
	// number of their type: the method exists only once the body has run,
	// and `Class[…]` written in the same unit is compiled before that.
	var selfParameterizing: Set<UInt32> = []
	// The `END` blocks written in code that ran, or waits to run, while
	// the unit is read: the closure of each, kept alive by one of the
	// roots above, where it stands, and the module it belongs to. The
	// generator of the unit queues them among the unit's own, by where
	// they stand.
	var compileTimeEndPhasers: [(position: Int, closure: Value, module: String?)] = []
	// The routines read to their end so far, by the scope that declares
	// each and by name: what code that runs while the unit is read can
	// call. A name declared more than once in a scope (`multi`) has no
	// entry.
	var completedRoutines: [Int: [String: RoutineDeclaration]] = [:]
	var repeatedRoutines: [Int: Set<String>] = [:]
	// The names, by scope, whose routine read last is only a stub (its
	// whole body is `...`, `!!!` or `???`): such a routine may be declared
	// again, and the new declaration takes its place.
	var stubRoutines: [Int: Set<String>] = [:]
	// The routines among them such code has called: a container that
	// holds the closure made for that code, kept alive by one of the
	// roots above.
	var compileTimeRoutines: [Int: [String: Value]] = [:]
	// The scope each type was declared in, by where its name stands in
	// the declaration: a declaration whose node holds no scope of its own
	// (an enumeration) is placed by it.
	var typeDeclarationScopes: [Int: Int] = [:]
	// The classes of the outermost package that were declared in a
	// block, by name: the scope each was declared in. Such a class is
	// known by its name wherever the unit names it afterwards.
	var packageTypeScopes: [String: Int] = [:]
	// Every name the unit has given a package so far: the full name of
	// each class and role, with the packages around it, and where the name
	// stands in the declaration; and the prefix of each block of a package
	// (`M::`), at place zero. A name that such a name starts with is the
	// name of a package from that place on; see `packageName`. A type
	// declared with `my` makes such a package for the scopes alone, not
	// for the outermost package.
	var packagePlaces: [(name: String, position: Int, isLexical: Bool)] = []
	// What the questions about `packagePlaces` are answered from, so that
	// none of them goes through every type of the unit: the first place
	// each name of a package is given at, and the names the outermost
	// package holds. Both cover the first `indexedPlaceCount` places; the
	// rest is added when a question is asked (`indexPackagePlaces`), so a
	// declaration pays nothing for them.
	var firstPackagePlaces: [String: Int] = [:]
	var globalPackageNames: Set<String> = []
	var indexedPlaceCount = 0
	// The scopes that are the block of a package, a class or a role, by
	// the scope each stands in directly and the name as declared, in the
	// order they were opened. Covers the first `indexedScopeCount` scopes;
	// see `packageBlocks(named:in:)`.
	struct PackageBlockKey: Hashable {
		var parent: Int
		var name: String
	}
	var packageBlockScopes: [PackageBlockKey: [Int]] = [:]
	var indexedScopeCount = 0
	// The names of types, by scope, whose declaration read last only
	// announces the type (its whole body is `...`, `!!!` or `???`): such
	// a name may be declared again in the scope.
	var announcedTypeNames: [Int: Set<String>] = [:]
	// The declarations that only announce a type and stand for no type of
	// their own, by where the name stands: every such class or grammar,
	// and a role once a later declaration of its name has defined it.
	var announcedTypes: Set<Int> = []
	// The classes and grammars announced and not defined so far, in
	// source order: the name as written and where it stands.
	// `scope` is the scope the announcement stands in; `isPackage` tells
	// the block of a module or a package from a class.
	typealias UndefinedType = (name: String, position: Int, scope: Int, isPackage: Bool)
	var undefinedTypes: [UndefinedType] = []
	// How many entries of `undefinedTypes` each name has: a declaration
	// under a name nobody announced does not go through the list.
	var undefinedTypeCounts: [String: Int] = [:]
	// The scope that declared each type a package has, by the name of the
	// type with its packages, and the name it was written with there; see
	// `claimPackageType`.
	var packageTypeHomes: [String: Int] = [:]
	var lastWrittenNames: [String: String] = [:]
	// The roles announced and not defined so far, by name: where the
	// names of the announcements stand.
	var announcedRoles: [String: [Int]] = [:]
	// The operators the statement `use` or `import` carried out last
	// brought into its scope; see `importedOperators(by:)`.
	var lastImportedOperators: [OperatorEntry] = []
	// The same for the words that declare a package; see
	// `importedDeclarators(by:)`.
	var lastImportedDeclarators: [PackageDeclarator] = []
	// False while an `import` is carried out: only `use` brings the
	// declarators of a module.
	var bringsDeclarators = true
	/// True once the unit has declared or imported an operator, or was
	/// handed one by the code it is compiled for: only then does the
	/// generator ask whether a use of an operator means a routine of the
	/// program that is declared further down.
	public private(set) var declaresOperators = false
	// The methods an `import` of a class of the same unit made routines
	// of, by where the name of the class stands in the statement: the
	// name of each without `&`, and the class as the statement names it.
	var methodImports: [Int: [(name: String, type: Name)]] = [:]

	/// Warnings about declarations, in source order.
	public private(set) var worries: [SyntaxError] = []

	/// Creates the environment of a unit from lists of names and opens the
	/// scope of the unit.
	///
	/// - Parameters:
	///   - source: The text being compiled, for the positions of diagnostics.
	///   - types: The types a bare name can stand for.
	///   - routines: The names of the built-in routines that exist.
	public init(source: Source, types: [(name: String, id: TypeID)], routines: [String]) {
		self.source = source
		var typeTable: [String: TypeID] = [:]
		for entry in types {
			typeTable[entry.name] = entry.id
		}
		self.types = typeTable
		self.routines = Set(routines)
		runtime = nil
		modules = ModuleSources()
		scopes = [ScopeRecord(parent: -1, kind: nil, variables: [], routines: [:], outerUses: [])]
	}

	/// Creates the environment of a unit from the types and routines a
	/// runtime has right now.
	public convenience init(source: Source, runtime: borrowing Runtime) {
		self.init(source: source, types: runtime.types.namedTypes, routines: runtime.routineNames)
	}

	/// Creates the environment of a unit that asks a runtime about types
	/// and built-in routines whenever the parser or the generator wants to
	/// know.
	///
	/// - Parameters:
	///   - source: The text being compiled.
	///   - runtime: The runtime. The pointer has to stay valid, and nothing
	///     else may hold the runtime, for as long as the environment is
	///     asked anything; the compilation driver sees to both.
	///   - modules: Where the source of a module named by `use` comes
	///     from; without a provider there are no modules.
	public convenience init(source: Source, liveRuntime runtime: UnsafeMutablePointer<Runtime>, modules: ModuleProvider? = nil) {
		self.init(source: source, liveRuntime: runtime, sources: ModuleSources(bundled: modules))
	}

	/// Creates the environment of a unit that asks a runtime, like
	/// ``init(source:liveRuntime:modules:)``, with modules that come from
	/// directories as well as from a provider.
	public init(source: Source, liveRuntime runtime: UnsafeMutablePointer<Runtime>, sources: ModuleSources) {
		self.source = source
		types = [:]
		routines = []
		self.runtime = runtime
		modules = sources
		scopes = [ScopeRecord(parent: -1, kind: nil, variables: [], routines: [:], outerUses: [])]
	}

	// MARK: The parser's questions

	/// Opens a scope nested in the current one.
	public func enterScope(_ kind: ScopeKind) -> ScopeID {
		scopes.append(ScopeRecord(parent: current, kind: kind, variables: [], routines: [:], outerUses: []))
		current = scopes.count - 1
		if case .package = kind {
			packagePlaces.append((name: packagePrefix(of: ScopeID(current)), position: 0, isLexical: false))
		}
		return ScopeID(current)
	}

	/// Closes the current scope.
	public func leaveScope() {
		let parent = scopes[current].parent
		precondition(parent >= 0, "the scope of the unit cannot be left")
		current = parent
	}

	func redeclaration(_ message: String, symbol: String, at position: Int) -> SyntaxError {
		SyntaxError(
			.custom(
				typeName: "X::Redeclaration",
				fields: [SyntaxError.Field("symbol", .string(symbol))],
				message: message
			),
			at: position,
			in: source
		)
	}

	// Gives the name of a type that is not declared with `my` to the
	// package around the current scope. A package has one type of a name,
	// whatever blocks the declarations stand in: a second one in another
	// scope is a redeclaration, unless the first only announced the type
	// and this one defines it. Declarations that share a scope are judged
	// by that scope.
	func claimPackageType(_ symbol: TypeSymbol, named name: String, prefix: String) throws {
		var full = prefix + name
		if name.hasPrefix(CompilerEnvironment.globalPrefix), name.count > CompilerEnvironment.globalPrefix.count {
			full = String(name.dropFirst(CompilerEnvironment.globalPrefix.count))
		}
		if let home = packageTypeHomes[full], home != current,
			announcedTypeNames[home]?.contains(lastWrittenNames[full] ?? name) != true
		{
			throw redeclaration("Redeclaration of symbol '\(name)'.", symbol: name, at: symbol.nameRange.upperBound)
		}
		packageTypeHomes[full] = current
		lastWrittenNames[full] = name
	}

	/// Records a declaration in the current scope.
	///
	/// Declaring a variable twice in one scope is a warning, and both
	/// declarations mean the same variable. A parameter named twice and a
	/// routine declared twice are errors, except that any number of `multi`
	/// routines may share a name. A label clashes only with another label
	/// of the same scope.
	///
	/// - Throws: ``SyntaxError`` of class `X::Redeclaration::Outer` when the
	///   scope has already used the name with its outer meaning, and of
	///   class `X::Redeclaration` for a second parameter, routine or label
	///   of a name.
	public func declare(_ declaration: Declaration) throws {
		switch declaration {
		case .variable(let scope, let variable):
			let name = variable.text
			if scope == .our, variable.twigil == nil, !name.contains("::") {
				// A variable of the package around: code that names it
				// through the package finds it declared, wherever in the
				// unit the declaration stands.
				ourVariableNames.insert(variable.sigil.rawValue + packagePrefix(of: ScopeID(current)) + variable.name)
			}
			if indexOfVariable(name, in: current) != nil {
				worries.append(redeclaration("Redeclaration of symbol '\(name)'.", symbol: name, at: variable.range.upperBound))
				return
			}
			if scopes[current].outerUses.contains(name) {
				throw SyntaxError(
					.custom(
						typeName: "X::Redeclaration::Outer",
						fields: [SyntaxError.Field("symbol", .string(name))],
						message: "Lexical symbol '\(name)' is already bound to an outer symbol. The implicit\nouter binding must be rewritten as 'OUTER::<\(name)>' before you can\nunambiguously declare a new '\(name)' in this scope."
					),
					at: variable.range.lowerBound,
					in: source
				)
			}
			scopes[current].variables.append(DeclaredVariable(name: name, scope: scope, range: variable.range, role: .variable))

		case .parameter(let variable):
			let name = variable.text
			if indexOfVariable(name, in: current) != nil {
				throw redeclaration("Redeclaration of symbol '\(name)'.", symbol: name, at: variable.range.upperBound)
			}
			scopes[current].variables.append(DeclaredVariable(name: name, scope: .my, range: variable.range, role: .parameter))

		case .routine(let symbol):
			let name = symbol.name.text
			if current == 0 && sessionRoutines.contains(name) {
				// A routine an earlier unit left behind gives way to one
				// this unit declares under its name. The name keeps its
				// place among the declarations of the scope.
				sessionRoutines.remove(name)
				scopes[0].imports.removeAll { $0.name == name }
				scopes[0].routines[name] = symbol.multiplicity
				return
			}
			if let existing = scopes[current].routines[name] {
				// Candidates of one name add up; anything else claims the
				// name alone.
				if existing == .multi && symbol.multiplicity == .multi {
					return
				}
				if existing == .single && symbol.multiplicity == .single && stubRoutines[current]?.contains(name) == true {
					// The routine so far only said that it was still to be
					// written: this one is it.
					return
				}
				throw redeclaration(
					"Redeclaration of routine '\(name)'. Did you mean to declare a multi-sub?",
					symbol: name,
					at: symbol.nameRange.upperBound
				)
			}
			scopes[current].routines[name] = symbol.multiplicity
			scopes[current].variables.append(DeclaredVariable(name: "&" + name, scope: symbol.scope, range: symbol.nameRange, role: .routine))

		case .label(let label):
			// A label shares its name with nothing but another label of
			// the same scope.
			if scopes[current].labels.contains(where: { $0.name == label.name }) {
				throw redeclaration("Redeclaration of symbol '\(label.name)'.", symbol: label.name, at: label.range.upperBound)
			}
			scopes[current].labels.append(label)

		case .type(let symbol):
			let name = symbol.name.text
			let prefix = packagePrefix(of: ScopeID(current))
			packagePlaces.append((
				name: prefix.isEmpty ? name : prefix + name, position: symbol.nameRange.lowerBound, isLexical: symbol.scope == .my
			))
			// Every name declared without a sigil is among the terms of
			// its scope, so the variables are gone through only for a
			// name that is one.
			if scopes[current].terms.contains(name),
				scopes[current].variables.contains(where: { $0.name == name && $0.role == .term })
			{
				// A constant, a key of an enumeration or a name declared
				// without a sigil has the name in this scope.
				throw redeclaration("Redeclaration of symbol '\(name)'.", symbol: name, at: symbol.nameRange.upperBound)
			}
			if symbol.scope != .my {
				try claimPackageType(symbol, named: name, prefix: prefix)
			}
			scopes[current].declaredTypeNames.insert(name)
			if scopes[current].classNames.contains(name) {
				if announcedTypeNames[current]?.contains(name) == true, !scopes[current].roleNames.contains(name) {
					// The class so far was only announced: this
					// declaration is the class, or announces it once more.
					typeDeclarationScopes[symbol.nameRange.lowerBound] = current
					return
				}
				throw redeclaration("Redeclaration of symbol '\(name)'.", symbol: name, at: symbol.nameRange.upperBound)
			}
			scopes[current].classNames.insert(name)
			typeDeclarationScopes[symbol.nameRange.lowerBound] = current
			if symbol.scope == .my {
				scopes[current].lexicalTypeNames.insert(name)
			}
			if symbol.scope != .my && current != 0 {
				if prefix.isEmpty {
					// A class of the outermost package declared in a block:
					// the package knows it when the block is closed.
					packageTypeScopes[name] = current
				} else if let package = packageScope(around: current), package != current {
					// The same for a class declared in a block or a routine
					// inside the block of a package.
					scopes[package].blockTypes[name] = current
				}
			}
			if symbol.scope != .my, name.hasPrefix(CompilerEnvironment.globalPrefix), name.count > CompilerEnvironment.globalPrefix.count {
				// `class GLOBAL::E`: a class of the outermost package
				// wherever it is declared, known there by the rest of its
				// name.
				packageTypeScopes[String(name.dropFirst(CompilerEnvironment.globalPrefix.count))] = current
			}

		case .role(let symbol):
			let name = symbol.name.text
			packagePlaces.append((
				name: packagePrefix(of: ScopeID(current)) + name, position: symbol.nameRange.lowerBound, isLexical: symbol.scope == .my
			))
			if scopes[current].classNames.contains(name) && !scopes[current].roleNames.contains(name) {
				throw redeclaration("Redeclaration of symbol '\(name)'.", symbol: name, at: symbol.nameRange.upperBound)
			}
			scopes[current].classNames.insert(name)
			scopes[current].roleNames.insert(name)

		case .typeCapture(let capture):
			// A type from here to the end of the scope; which type, the
			// code finds out when it runs.
			scopes[current].classNames.insert(capture.name.text)
			scopes[current].typeCaptures.insert(capture.name.text)

		case .attribute:
			// The parser keeps track of the attributes of a class itself,
			// and the generator declares them from the syntax tree.
			break

		case .invocant(let variable):
			// A name of the method's scope like its parameters, in a
			// register the call fills.
			let name = variable.text
			if indexOfVariable(name, in: current) != nil {
				throw redeclaration("Redeclaration of symbol '\(name)'.", symbol: name, at: variable.range.upperBound)
			}
			scopes[current].variables.append(DeclaredVariable(name: name, scope: .my, range: variable.range, role: .parameter))

		case .term(let symbol):
			// A name without a sigil: a declaration among the others of
			// the scope, under the bare name, which no variable has.
			let name = symbol.name
			if symbol.role == .enumValue, scopes[current].enumKeyNames.contains(name) {
				// A key that another enumeration of the scope has
				// already: no second declaration, and no error either.
				// The one name stays; using it bare is what fails, when
				// the program runs.
				break
			}
			if indexOfVariable(name, in: current) != nil {
				throw redeclaration("Redeclaration of symbol '\(name)'.", symbol: name, at: symbol.nameRange.upperBound)
			}
			if symbol.role == .enumValue {
				scopes[current].enumKeyNames.insert(name)
			}
			if symbol.role == .constant || symbol.role == .lexical, scopes[current].declaredTypeNames.contains(name) {
				// A type the unit declared in this scope has the name.
				throw redeclaration("Redeclaration of symbol '\(name)'.", symbol: name, at: symbol.nameRange.upperBound)
			}
			scopes[current].terms.insert(name)
			declaredTermNames.insert(name)
			if symbol.role == .constant && symbol.scope == .our {
				// A constant that is not declared with `my` belongs to
				// the package around it too: from here on the name means
				// it wherever that package reaches, outside of the block
				// the declaration stands in as well.
				var package = current
				while package > 0 {
					switch scopes[package].kind {
					case .package?, .classBody?, .roleBody?:
						break
					default:
						package = scopes[package].parent
						continue
					}
					break
				}
				scopes[max(package, 0)].packageTerms.insert(name)
			}
			scopes[current].variables.append(DeclaredVariable(
				name: name,
				scope: symbol.scope,
				range: symbol.nameRange,
				role: symbol.role == .parameter ? .parameter : .term
			))

		case .unitPackage(let symbol):
			// The scope of the unit is the scope of the package from here
			// on; no scope is opened for it.
			unitPackage = symbol.name
			unitPackageIsModule = symbol.keyword == .module
			packagePlaces.append((name: symbol.name.text + "::", position: 0, isLexical: false))

		case .placeholder(let variable):
			// A parameter of the scope under two names: as written, with
			// its twigil, and without it. Which register it lives in is
			// settled when the scope closes; the generator places both
			// names from the list the block carries.
			let plain = variable.sigil.rawValue + variable.name
			for name in [variable.text, plain] where indexOfVariable(name, in: current) == nil {
				scopes[current].variables.append(DeclaredVariable(name: name, scope: .my, range: variable.range, role: .parameter))
			}

		case .constantVariable(let scope, let variable):
			// A name with a sigil that stands for a value: kept in a cell
			// like a name without one, which the generator fills when the
			// constant is computed and reads without the cell.
			let name = variable.text
			if indexOfVariable(name, in: current) != nil {
				throw redeclaration("Redeclaration of symbol '\(name)'.", symbol: name, at: variable.range.upperBound)
			}
			scopes[current].variables.append(DeclaredVariable(name: name, scope: scope ?? .our, range: variable.range, role: .term))
			constantVariableNames.insert(name)
		}
	}

	/// Tells whether a name with a sigil means a constant where it is
	/// used: the nearest declaration of the name, from the scope
	/// outwards, is one of a constant.
	///
	/// - Parameters:
	///   - name: The name with its sigil.
	///   - scope: The scope the name is used in.
	public func isConstantVariable(_ name: String, from scope: ScopeID) -> Bool {
		// Nearly every unit declares none, and never looks further.
		guard constantVariableNames.contains(name) else {
			return false
		}
		return role(of: name, from: scope) == .term
	}

	// The scope of the package that holds a constant of a name, seen from
	// a scope: the nearest scope around that has the constant among those
	// of its package.
	func packageOfTerm(_ name: String, from scope: Int) -> Int? {
		var next = scope
		while next >= 0 {
			if scopes[next].packageTerms.contains(name) {
				return next
			}
			next = scopes[next].parent
		}
		return nil
	}

	/// The prefix of the names of the package that holds a constant
	/// without a sigil, for a name no scope around its use declares: the
	/// constant was declared in a block that the use stands outside of,
	/// and is found through its package.
	///
	/// - Parameters:
	///   - name: The name of the constant.
	///   - scope: The scope the name is used in.
	/// - Returns: The prefix (`A::`, or nothing for the outermost
	///   package); nil when no package around has such a constant.
	public func packagePrefix(ofTerm name: String, from scope: ScopeID) -> String? {
		guard declaredTermNames.contains(name), let package = packageOfTerm(name, from: scope.rawValue) else {
			return nil
		}
		return packagePrefix(of: ScopeID(package))
	}

	/// The name the runtime keeps a constant without a sigil under, when
	/// a package around a scope, or the outermost package, has been given
	/// one of that name by code that has run: the constant has its value.
	/// Asked by the parser through ``classify(_:)``, while the runtime is
	/// free.
	///
	/// - Parameters:
	///   - name: The name of the constant, one word.
	///   - scope: The scope the name is used in.
	/// - Returns: The name with its packages; nil when there is none.
	public func computedPackageTermKey(_ name: String, from scope: ScopeID) -> String? {
		guard let runtime else {
			return nil
		}
		for key in [packagePrefix(of: scope) + name, name] {
			if let container = runtime.pointee.existingGlobalVariable(key),
				runtime.pointee.heap.isDefined(container)
			{
				return key
			}
		}
		return nil
	}

	/// What `use fatal` and `no fatal` say about a place: the word written
	/// last in front of it, in the scope it stands in or, failing that, in
	/// the nearest scope around that has one. Nil when none says anything.
	///
	/// - Parameters:
	///   - scope: The scope the place stands in.
	///   - position: The place, an offset into the source.
	public func fatalState(from scope: ScopeID, at position: Int) -> Bool? {
		var index = Int(scope.rawValue)
		while index >= 0 && index < scopes.count {
			var said: Bool?
			for entry in scopes[index].fatal where entry.position <= position {
				said = entry.isOn
			}
			if let said {
				return said
			}
			index = scopes[index].parent
		}
		return nil
	}

	/// What a `use` of a pragma about definedness said last, from the
	/// current scope outwards.
	public func defaultDefinedness(of kind: DefinednessPragma) -> TypeDefinedness? {
		var scope = current
		while scope >= 0 {
			if let said = scopes[scope].definedness[kind.rawValue] {
				return said
			}
			scope = scopes[scope].parent
		}
		return nil
	}

	// `use variables :D` and its kin: the scope remembers what a type
	// written without `:D`, `:U` or `:_` means from here on.
	func applyDefinedness(_ kind: DefinednessPragma, _ statement: UseStatement, at place: Place) throws {
		let name = kind.rawValue
		guard statement.keyword == .use else {
			throw SyntaxError(
				.custom(
					typeName: "X::Pragma::CannotWhat",
					fields: [SyntaxError.Field("what", .string("no")), SyntaxError.Field("name", .string(name))],
					message: "'no \(name)' is not an option."),
				at: place.position, in: place.source)
		}
		if let arguments = statement.arguments {
			if case .pair(let pair) = arguments.kind, place.source.text(in: arguments.range).hasPrefix(":") {
				// A word after a colon that says more than itself
				// (`:!D`, `:D(5)`): no way to say `:D`, `:U` or `:_`,
				// whatever the word is.
				throw SyntaxError(
					.custom(
						typeName: "X::InvalidTypeSmiley",
						fields: [SyntaxError.Field("name", .string(pair.key))],
						message: "Invalid type smiley ':\(pair.key)' used, only ':D', ':U' and ':_' are allowed"),
					at: arguments.range.lowerBound, in: place.source)
			}
			// Anything but a word after a colon.
			var written = place.source.text(in: arguments.range)
			if case .string(let text) = arguments.kind {
				written = text
			}
			throw SyntaxError(
				.custom(
					typeName: "X::Pragma::UnknownArg",
					fields: [SyntaxError.Field("name", .string(name)), SyntaxError.Field("arg", .string(written))],
					message: "Unknown argument '\(place.source.text(in: arguments.range))' specified with the '\(name)' pragma."),
				at: place.position, in: place.source)
		}
		guard let tag = statement.tags.first else {
			throw SyntaxError(
				.custom(
					typeName: "X::Pragma::MustOneOf",
					fields: [SyntaxError.Field("name", .string(name)), SyntaxError.Field("alternatives", .string(":D, :U or :_"))],
					message: "'\(name)' pragma expects one parameter out of :D, :U or :_."),
				at: place.position, in: place.source)
		}
		guard statement.tags.count == 1 else {
			throw SyntaxError(
				.custom(
					typeName: "X::Pragma::OnlyOne",
					fields: [SyntaxError.Field("name", .string(name))],
					message: "The '\(name)' pragma only takes one argument."),
				at: place.position, in: place.source)
		}
		guard let said = TypeDefinedness(rawValue: tag.name) else {
			throw SyntaxError(
				.custom(
					typeName: "X::InvalidTypeSmiley",
					fields: [SyntaxError.Field("name", .string(tag.name))],
					message: "Invalid type smiley ':\(tag.name)' used, only ':D', ':U' and ':_' are allowed"),
				at: tag.range.lowerBound, in: place.source)
		}
		scopes[current].definedness[name] = said
	}

	/// Tells whether the unit has said that the rest of it is the body of
	/// a package (`unit module`).
	public var hasUnitPackage: Bool { unitPackage != nil }

	/// Tells whether a name declared in a scope is one declared without a
	/// sigil.
	public func isTerm(_ name: String, in scope: ScopeID) -> Bool {
		scopes[scope.rawValue].terms.contains(name)
	}

	/// What a `use` brought into a scope under a name: the container of a
	/// variable or the value of a constant; `nil` for a name the scope did
	/// not import.
	public func importedValue(named name: String, in scope: ScopeID) -> Value? {
		guard scope.rawValue >= 0, scope.rawValue < scopes.count else {
			return nil
		}
		return scopes[scope.rawValue].importedValues[name]
	}

	// Tells whether a scope is the outermost one of a routine in the wide
	// sense: what has `$_`, `$/` and `$!` of its own.
	func isRoutineScope(_ scope: Int) -> Bool {
		switch scopes[scope].kind {
		case .routine?, .handler?, .method?, .attributeDefault?, .roleBody?, .constraint?:
			// The body of a role is code of its own, run once for every
			// class the role is composed into; a condition has its own
			// topic, the value it is asked about.
			return true
		default:
			return false
		}
	}

	// The scope a variable that exists without a declaration belongs to:
	// `$_`, `$/` and `$!` are variables of the routine they are used in,
	// or of the unit outside of any routine. Blocks share them with the
	// code around, except the block of a handler, which has its own.
	func homeOfImplicitVariable(_ name: String) -> Int? {
		switch name {
		case "$_", "$/", "$!":
			var scope = current
			while scope > 0 && scope != contextScope && !isRoutineScope(scope) {
				scope = scopes[scope].parent
			}
			// A text compiled while a program runs is a block of the code
			// that had it compiled: it shares these variables with that
			// code, when that code has them.
			if scope == 0, let contextScope, indexOfVariable(name, in: contextScope) != nil {
				return contextScope
			}
			return scope
		default:
			return nil
		}
	}

	/// Tells whether a variable may be used at this point of the program.
	///
	/// `$_`, `$/` and `$!` exist without a declaration; the first use of
	/// one declares it in the scope it belongs to. A routine does not see
	/// the ones of the code around it: the search for such a variable ends
	/// at the routine.
	public func isDeclared(_ variable: Variable) -> Bool {
		let name = variable.text
		let home = homeOfImplicitVariable(name)
		var scope = current
		while scope >= 0 {
			if indexOfVariable(name, in: scope) != nil {
				noteOuterUse(of: name, foundIn: scope)
				return true
			}
			if scope == home {
				break
			}
			scope = scopes[scope].parent
		}
		if let home {
			scopes[home].variables.append(DeclaredVariable(name: name, scope: .my, range: variable.range, role: .variable))
			noteOuterUse(of: name, foundIn: home)
			return true
		}
		return false
	}

	/// Tells what a bare name stands for.
	public func classify(_ name: Name) -> NameKind {
		let text = name.text
		// A label or a routine of the program hides everything of the same
		// name further out; in one scope the label goes first.
		var scope = current
		while scope >= 0 {
			if scopes[scope].labels.contains(where: { $0.name == text }) {
				return .label
			}
			if scopes[scope].terms.contains(text) {
				noteOuterUse(of: text, foundIn: scope)
				return .term
			}
			// A type and a routine of one name in one scope: the bare
			// name is the type, with or without parentheses after it;
			// the routine is reached as `&name`.
			if scopes[scope].classNames.contains(text) || scopes[scope].blockTypes[text] != nil {
				return .type
			}
			if scopes[scope].routines[text] != nil {
				return .routine
			}
			scope = scopes[scope].parent
		}
		if packageOfTerm(text, from: current) != nil {
			// A constant of a package around, declared in a block that
			// is closed by now.
			return .term
		}
		if name.parts.count == 1, computedPackageTermKey(text, from: ScopeID(current)) != nil {
			// A constant a package got from code that has run already:
			// what a text compiled while the program runs can name.
			return .term
		}
		if packageTypeScopes[text] != nil {
			// A class the outermost package got in a block that is
			// closed by now.
			return .type
		}
		if typeID(named: text) != nil {
			return .type
		}
		if name.parts.count > 1, homeOfQualifiedType(name.parts, from: current) != nil {
			// A class of the unit named with the packages around it: the
			// runtime is told about it when the unit has been read.
			return .type
		}
		if text == "True" || text == "False" || text == "Empty" || text == "Bool::True" || text == "Bool::False" {
			return .term
		}
		if name.parts.count > 1, let runtime, let home = runtime.pointee.existingGlobalVariable(text),
			runtime.pointee.isEnumerationValue(home)
		{
			// A value of an enumeration named with its package (`E::key`,
			// `P::E::key`, `P::key`), which a module, the prelude or an
			// earlier unit left there: a term, so that what follows it is
			// an operator and not an argument.
			return .term
		}
		if hasBuiltinRoutine(text) {
			return .routine
		}
		return .unknown
	}

	/// Acts on a `use` statement, right after the parser has read it and
	/// before it reads on.
	///
	/// A language version up to the one implemented is accepted and changes
	/// nothing; a later one ends the compilation. A module is loaded, once
	/// per runtime, and the routines it exports become routines of the
	/// scope the statement stands in.
	///
	/// - Throws: ``SyntaxError`` of class `X::Language::Unsupported` for a
	///   language version that is not implemented, of class `X::NYI` for a
	///   module nobody provides, and of class `X::Comp::AdHoc` for a module
	///   that does not compile or fails while it is loaded.
	public func use(_ statement: UseStatement) throws {
		lastImportedOperators = []
		lastImportedDeclarators = []
		bringsDeclarators = statement.keyword == .use
		defer { bringsDeclarators = true }
		if statement.keyword == .require || statement.computedName != nil {
			// Nothing is loaded before the statement is reached; what it
			// brings is declared here, in front of the code that names it.
			loadsAtRunTime = true
			try declareRequired(statement)
			return
		}
		switch statement.target {
		case .version(let version):
			let number = version.hasPrefix("v") ? String(version.dropFirst()) : version
			if number.hasPrefix("6.e") {
				throw SyntaxError(
					.custom(
						typeName: "X::Language::Unsupported",
						fields: [SyntaxError.Field("version", .string(version))],
						message: "No compiler available for Raku \(version)"
					),
					at: statement.targetRange.lowerBound,
					in: source
				)
			}
			return
		case .module(let name):
			let place = Place(position: statement.targetRange.lowerBound, source: source)
			if let pragma = CompilerEnvironment.pragmas[name.text] {
				try apply(pragma, named: name.text, statement, at: place)
				return
			}
			var tags: [String] = []
			for tag in statement.tags {
				tags.append(tag.name)
			}
			switch statement.keyword {
			case .use:
				try loadModule(name.text, at: place)
				try importSymbols(of: name.text, tags: tags, hasArguments: statement.arguments != nil, at: place)
				if CompilerEnvironment.modulesGrantingEval.contains(name.text) {
					// A program that tests may compile the texts it tests,
					// and so may those texts.
					scopes[current].allowsEval = true
					scopes[current].handsEvalConsentOn = true
				}
			case .need:
				try loadModule(name.text, at: place)
			case .import:
				if let runtime, runtime.pointee.moduleState(name.text) == .loaded {
					try importSymbols(of: name.text, tags: tags, hasArguments: statement.arguments != nil, at: place)
				} else if try !importFromUnit(name, tags: tags, at: place) {
					throw SyntaxError(
						.adHoc(payload: "Could not find module \(name.text) to import symbols from"), at: place.position, in: place.source)
				}
			case .no:
				throw SyntaxError(.notYetImplemented(feature: "'no \(name.text)'"), at: place.position, in: place.source)
			case .require:
				// Declared above, before the target is looked at.
				break
			}
		}
	}

	// MARK: Modules loaded when a statement is reached

	/// The names a `require` statement asks its module for, as written
	/// in the list behind the name (`require Foo <&a $b>`), each with its
	/// sigil; empty without a list.
	///
	/// - Throws: ``SyntaxError`` of class `X::NYI` for anything behind the
	///   name that is no list of words.
	public static func requiredSymbols(of statement: UseStatement, in source: Source) throws -> [String] {
		guard let arguments = statement.arguments else {
			return []
		}
		switch arguments.kind {
		case .wordList(let list):
			return list.words
		case .string(let word):
			return [word]
		default:
			throw SyntaxError(
				.notYetImplemented(feature: "'require' with anything but a list of words behind the name"),
				at: arguments.range.lowerBound, in: source)
		}
	}

	/// Whether the `require` statement whose name stands at a place made
	/// the name of its module a name of its scope: the code generated
	/// for the statement then fills it.
	public func requireDeclaresModule(at position: Int) -> Bool {
		requiredModulePlaces.contains(position)
	}

	// Declares what a `require` statement brings into the scope it
	// stands in. Nothing is loaded: the names exist from the entry of the
	// scope, empty, and the statement fills them when it is reached.
	//
	// The name of the module becomes a name without a sigil, unless the
	// place knows a type or a value under it already. Each name of the
	// list becomes a variable, a routine or a name without a sigil,
	// according to how it is written.
	func declareRequired(_ statement: UseStatement) throws {
		let position = statement.targetRange.lowerBound
		let range = SourceRange(position, position)
		if !statement.adverbs.isEmpty {
			// `:file(…)`, `:ver<…>`: which module is meant is told by its
			// name alone.
			throw SyntaxError(.notYetImplemented(feature: "'require' of a module with adverbs"), at: position, in: source)
		}
		if !statement.tags.isEmpty {
			throw SyntaxError(.notYetImplemented(feature: "'require' with tags"), at: position, in: source)
		}
		if statement.computedName == nil, case .module(let name) = statement.target {
			let text = name.text
			switch classify(name) {
			case .type, .term:
				break
			default:
				if indexOfVariable(text, in: current) == nil {
					scopes[current].terms.insert(text)
					scopes[current].variables.append(DeclaredVariable(name: text, scope: .my, range: range, role: .term))
					requiredModulePlaces.insert(position)
				}
			}
		}
		for symbol in try CompilerEnvironment.requiredSymbols(of: statement, in: source) {
			guard let first = symbol.unicodeScalars.first, symbol.unicodeScalars.count > (first == "_" || first.properties.isAlphabetic ? 0 : 1)
			else {
				throw SyntaxError(.notYetImplemented(feature: "'require' with the name '\(symbol)' in its list"), at: position, in: source)
			}
			let bare = String(symbol.dropFirst())
			let isTaken = indexOfVariable(symbol, in: current) != nil
			switch first {
			case "&":
				guard !isTaken, scopes[current].routines[bare] == nil else {
					throw redeclaration("Redeclaration of symbol '\(symbol)'.", symbol: symbol, at: position)
				}
				// A variable that holds the routine: the scope calls it
				// by its name, and the statement stores into it.
				scopes[current].routines[bare] = .single
				scopes[current].variables.append(DeclaredVariable(name: symbol, scope: .my, range: range, role: .variable))
			case "$":
				guard !isTaken else {
					throw redeclaration("Redeclaration of symbol '\(symbol)'.", symbol: symbol, at: position)
				}
				scopes[current].variables.append(DeclaredVariable(name: symbol, scope: .my, range: range, role: .variable))
			case "@", "%":
				throw SyntaxError(
					.notYetImplemented(feature: "'require' with an array or a hash ('\(symbol)') in its list"), at: position, in: source)
			default:
				guard first == "_" || first.properties.isAlphabetic else {
					throw SyntaxError(
						.notYetImplemented(feature: "'require' with the name '\(symbol)' in its list"), at: position, in: source)
				}
				guard !isTaken, !scopes[current].classNames.contains(symbol) else {
					throw redeclaration("Redeclaration of symbol '\(symbol)'.", symbol: symbol, at: position)
				}
				scopes[current].terms.insert(symbol)
				scopes[current].variables.append(DeclaredVariable(name: symbol, scope: .my, range: range, role: .term))
			}
		}
	}

	// Where a statement about a module stands: the errors of loading and
	// importing are reported there. It is not always in the text of the
	// unit: the modules the host has every program import are written
	// nowhere in it.
	struct Place {
		var position: Int
		var source: Source
	}

	// What the names that are no modules mean after `use`.
	enum Pragma {
		// Texts may be compiled while the program runs.
		case allowsEval
		// Accepted, and nothing changes.
		case accepted
		// The directories modules are looked for in.
		case lib
		// Not available here.
		case unsupported
		// `fatal`: switched off with `no`, which is how things are
		// anyway; switching it on is not available.
		case fatal
		// `strict`: the parser acts on it; where it was said is kept
		// for the texts compiled from the code behind it.
		case strict
		// What a type written without `:D`, `:U` or `:_` means.
		case definedness(DefinednessPragma)
	}

	// The pragmas, by name. A name that is not here is a module.
	static let pragmas: [String: Pragma] = [
		"lib": .lib,
		"MONKEY-SEE-NO-EVAL": .allowsEval,
		"MONKEY": .allowsEval,
		"MONKEY-GUTS": .accepted,
		"MONKEY-TYPING": .accepted,
		"strict": .strict,
		"worries": .accepted,
		"nqp": .unsupported,
		"fatal": .fatal,
		"variables": .definedness(.variables),
		"parameters": .definedness(.parameters),
		"attributes": .definedness(.attributes),
		"isms": .accepted,
		// The parser marks the declarations the pragma covers.
		"dynamic-scope": .accepted,
		// Every routine can be wrapped and no unit is compiled ahead of
		// its run, with or without these.
		"soft": .accepted,
		"precompilation": .accepted,
	]

	// The modules whose `use` lets the scope compile texts while the
	// program runs, and the texts compiled from it too.
	static let modulesGrantingEval: Set<String> = ["Test"]

	func apply(_ pragma: Pragma, named name: String, _ statement: UseStatement, at place: Place) throws {
		switch pragma {
		case .allowsEval:
			if statement.keyword == .use {
				scopes[current].allowsEval = true
			}
		case .accepted:
			break
		case .lib:
			guard statement.keyword == .use else {
				throw SyntaxError(.adHoc(payload: "'no lib' is not an option."), at: place.position, in: place.source)
			}
			try useLibraries(statement, at: place)
		case .unsupported:
			throw SyntaxError(.notYetImplemented(feature: "'use \(name)'"), at: place.position, in: place.source)
		case .fatal:
			// A word about the code behind it in this scope, and in the
			// scopes inside it.
			scopes[current].fatal.append((position: place.position, isOn: statement.keyword == .use))
			if statement.keyword == .use {
				usesFatal = true
			}
		case .strict:
			scopes[current].strict.append((position: place.position, isOn: statement.keyword == .use))
		case .definedness(let kind):
			try applyDefinedness(kind, statement, at: place)
		}
	}

	/// Acts as a `use` of a module at the start of the unit: what the
	/// host has every program import. A module that is not there is
	/// reported against a source of its own, named `-M`.
	func preload(_ name: String) throws {
		let place = Place(position: 4, source: Source("use " + name, name: "-M"))
		let outer = current
		current = 0
		defer { current = outer }
		try loadModule(name, at: place)
		try importSymbols(of: name, tags: [], hasArguments: false, at: place)
		if CompilerEnvironment.modulesGrantingEval.contains(name) {
			scopes[0].allowsEval = true
			scopes[0].handsEvalConsentOn = true
		}
	}

	// MARK: MAIN

	// Tells whether the scope of the unit has a routine of a name that
	// the unit declared or imported itself: one an earlier unit of the
	// same runtime left behind does not count.
	func unitHasRoutine(_ name: String) -> Bool {
		if scopes[0].routines[name] != nil && !sessionRoutines.contains(name) {
			return true
		}
		// A constant that holds code is a routine under that name too.
		return constantVariableNames.contains("&" + name)
			&& scopes[0].variables.contains { $0.name == "&" + name && $0.role == .term }
	}

	/// Tells whether the unit declares or imports `MAIN` in its outermost
	/// scope: a script that does enters it when its statements have run.
	public var declaresMain: Bool {
		unitHasRoutine("MAIN")
	}

	/// Tells whether the unit declares or imports the routine that enters
	/// `MAIN` itself, in its outermost scope: then that one is called and
	/// the one of the library is not needed.
	public var declaresOwnMainRunner: Bool {
		unitHasRoutine(CodeGenerator.mainRunnerName)
	}

	/// Loads the unit of the library that enters `MAIN`, unless the
	/// runtime has it already or the program brings its own.
	///
	/// The unit is asked of the provider of the modules shipped with the
	/// library, never of the directories of the program, and kept by the
	/// runtime under a name no program can write. Without a provider, or
	/// without such a unit, nothing happens: the program then runs
	/// without entering `MAIN`.
	///
	/// - Throws: ``SyntaxError`` when the unit does not compile or fails
	///   while it runs.
	public func loadMainSupport() throws {
		guard let runtime, !declaresOwnMainRunner else {
			return
		}
		let place = Place(position: 0, source: source)
		switch runtime.pointee.moduleState(Compiler.mainModule) {
		case .failed(_, let message)?:
			throw SyntaxError(.adHoc(payload: message), at: place.position, in: place.source)
		case nil:
			guard let provider = modules.bundled, let unit = provider(Compiler.mainUnit) else {
				return
			}
			try runModule(Compiler.mainModule, unit, runtime, at: place)
		default:
			return
		}
	}

	// `use lib`: the value after the name is computed now, and every
	// directory it gives goes in front of the places modules are looked
	// for in, for the whole runtime and from now on. A program that may
	// not reach the system names only directories its host named.
	func useLibraries(_ statement: UseStatement, at place: Place) throws {
		guard let runtime, let arguments = statement.arguments else {
			return
		}
		let prefix = StatementPrefix(
			keyword: .begin,
			body: .statement(Statement(kind: .expression(arguments), range: arguments.range)),
			keywordRange: arguments.range
		)
		guard let id = try evaluateAtCompileTime(prefix, range: arguments.range), let value = compileTimeValue(id) else {
			return
		}
		var directories: [String] = []
		do {
			try collectDirectories(of: value, into: &directories, &runtime.pointee)
		} catch {
			let fault = runtime.pointee.takeFault()
			throw SyntaxError(.adHoc(payload: fault?.message ?? "The value after 'use lib' names no directory"), at: place.position, in: place.source)
		}
		for directory in directories {
			if directory.isEmpty {
				throw SyntaxError(
					.custom(
						typeName: "X::LibEmpty", fields: [],
						message: "Repository specification can not be an empty string.  Did you mean 'use lib \".\"' ?"),
					at: place.position, in: place.source)
			}
			var absolute = directory
			if !absolute.hasPrefix("/") {
				let base = runtime.pointee.host.workingDirectory
				absolute = (base.hasSuffix("/") ? base : base + "/") + absolute
			}
			absolute = ModuleSources.normalized(absolute)
			if !runtime.pointee.host.allowsSystemAccess {
				var isAllowed = false
				for allowed in runtime.pointee.host.modulePaths {
					let root = ModuleSources.normalized(allowed)
					if absolute == root || absolute.hasPrefix(root.hasSuffix("/") ? root : root + "/") {
						isAllowed = true
					}
				}
				if !isAllowed {
					throw SyntaxError(
						.custom(
							typeName: ExceptionName.systemAccessDenied.name,
							fields: [SyntaxError.Field("operation", .string("use lib"))],
							message: "The host of this program does not let it use 'use lib' with a directory outside of its module paths"),
						at: place.position, in: place.source)
				}
			}
			runtime.pointee.prependLibrary(absolute)
		}
	}

	// The directories a value after `use lib` names, in order: a string
	// is a path, a list gives those of its elements, and anything else is
	// asked for its absolute path. A relative string is left as it is
	// when nothing in the runtime turns strings into paths.
	func collectDirectories(of value: Value, into directories: inout [String], _ runtime: inout Runtime) throws(Raise) {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let content = runtime.heap.keep(runtime.heap.decont(value))
		if runtime.heap.isList(content) {
			if runtime.isLazyList(content) {
				// Every directory: those still to come are computed here.
				_ = try runtime.reify(content)
			}
			var index = 0
			while index < runtime.heap.listCount(content.ref) {
				try collectDirectories(of: runtime.heap.listSlot(content.ref, Int64(index)), into: &directories, &runtime)
				index += 1
			}
			return
		}
		let absolute = runtime.symbols.intern("absolute")
		if runtime.heap.isStr(content) {
			let text = runtime.heap.string(of: content)
			let toPath = runtime.symbols.intern("IO")
			if text.isEmpty || text.hasPrefix("/") || !runtime.findMethod(toPath, on: content).isPresent {
				directories.append(text)
				return
			}
			// Relative to the directory the program is in right now.
			let path = runtime.heap.keep(try runtime.callMethod(toPath, on: content))
			directories.append(try runtime.stringify(try runtime.callMethod(absolute, on: path)))
			return
		}
		if runtime.findMethod(absolute, on: content).isPresent {
			directories.append(try runtime.stringify(try runtime.callMethod(absolute, on: content)))
		} else {
			directories.append(try runtime.stringify(content))
		}
	}

	// The name the consent of `use Test` travels under in the context of
	// a place; see `handsEvalConsentOn(from:)`.
	static let contextEvalConsentName = "eval consent"

	/// Tells whether code in a scope may have a text compiled that is not
	/// written out in the program: whether the scope, or one around it,
	/// has said so with `use MONKEY-SEE-NO-EVAL`, `use MONKEY` or
	/// `use Test`.
	///
	/// A text compiled while a program runs is asked like any unit: the
	/// pragmas of the code that had it compiled do not reach into it.
	/// What `use Test` gives does, see ``handsEvalConsentOn(from:)``.
	public func allowsEval(from scope: ScopeID) -> Bool {
		var next = scope.rawValue
		while next >= 0 {
			if scopes[next].allowsEval {
				return true
			}
			next = scopes[next].parent
		}
		return handsEvalConsentOn(from: scope)
	}

	/// Tells whether the consent of a scope reaches the texts compiled
	/// from it: `use Test` gives it the way it gives its routines, as
	/// something the scope holds and a text compiled there can see, while
	/// a pragma is a word about the code it is written in and nothing
	/// else. A text hands on what it was handed.
	public func handsEvalConsentOn(from scope: ScopeID) -> Bool {
		var next = scope.rawValue
		while next >= 0 {
			if scopes[next].handsEvalConsentOn {
				return true
			}
			next = scopes[next].parent
		}
		if let contextScope {
			return indexOfVariable(CompilerEnvironment.contextEvalConsentName, in: contextScope) != nil
		}
		return false
	}

	/// Finds the characters a sequence name in `\c[…]` stands for, in the
	/// names of sequences the Unicode layer knows.
	public func unicodeSequence(named name: String) -> String? {
		UnicodeSequences.characters(named: name)
	}

	// The name the context of a place in the code of a module carries to
	// say so.
	static let contextModuleName = "module code"

	/// Tells whether the unit is a text compiled by the code of a module:
	/// the packages of the program that called the module are not what
	/// the text declares its types into.
	public var contextIsModuleCode: Bool {
		guard let contextScope else {
			return false
		}
		return indexOfVariable(CompilerEnvironment.contextModuleName, in: contextScope) != nil
	}

	// The name the context of a place carries to say that the code there
	// keeps a view of each of its scopes for the lookups that step from a
	// calling frame to a scope around it.
	static let contextScopeViewsName = "scope views"

	/// Tells whether the unit is a text compiled by code that keeps views
	/// of its scopes: the text keeps them too, so that a lookup through
	/// one of its frames finds the scopes around that frame.
	public var contextKeepsScopeViews: Bool {
		guard let contextScope else {
			return false
		}
		return indexOfVariable(CompilerEnvironment.contextScopeViewsName, in: contextScope) != nil
	}

	// The name the context of a place carries to say that `no strict`
	// holds there.
	static let contextLaxNamesName = "lax names"

	/// Tells whether the unit is a text compiled where `no strict` holds:
	/// a variable the text does not declare is declared by its first use,
	/// as in the code around.
	public var contextAllowsUndeclaredVariables: Bool {
		guard let contextScope else {
			return false
		}
		return indexOfVariable(CompilerEnvironment.contextLaxNamesName, in: contextScope) != nil
	}

	/// Tells whether `no strict` holds at a place: the word written last
	/// in front of it, in the scope it stands in or, failing that, in the
	/// nearest scope around that has one; what the code that had the unit
	/// compiled said when the unit says nothing.
	///
	/// - Parameters:
	///   - scope: The scope the place stands in.
	///   - position: The place, an offset into the source.
	public func allowsUndeclaredVariables(from scope: ScopeID, at position: Int) -> Bool {
		var index = Int(scope.rawValue)
		while index >= 0 && index < scopes.count && index != contextScope {
			var said: Bool?
			for entry in scopes[index].strict where entry.position <= position {
				said = entry.isOn
			}
			if let said {
				return !said
			}
			index = scopes[index].parent
		}
		return contextAllowsUndeclaredVariables
	}

	/// Tells whether the context of the unit names the class it is
	/// compiled inside of, as opposed to leaving it to the invocant.
	public var contextNamesClass: Bool {
		guard let contextScope else {
			return false
		}
		return scopes[contextScope].compileTimeStorage[CompilerEnvironment.contextClassName] != nil
	}

	// MARK: The code around a text compiled while a program runs

	/// Puts a scope around the scope of the unit that declares what the
	/// code that has the unit compiled can see: its variables, each with
	/// the container (or the value) it stands for right now, and its
	/// routines. The unit is then compiled as a block of that code: a name
	/// it does not declare itself means what it means there, and the code
	/// generated for it holds what the name stands for as a constant.
	///
	/// Call it before anything of the unit is parsed. The values have to
	/// stay alive, by other means, until the unit has compiled.
	///
	/// - Parameter entries: Each name with its sigil (`&` and the name for
	///   a routine) and what it stands for. Of two entries under one name
	///   the first counts.
	public func adoptContext(_ entries: [(name: String, value: Value)]) {
		precondition(scopes.count == 1 && contextScope == nil, "the context of a unit is set before the unit is read, and once")
		var record = ScopeRecord(parent: -1, kind: nil, variables: [], routines: [:], outerUses: [])
		for entry in entries where !record.variables.contains(where: { $0.name == entry.name }) {
			if entry.name == CompilerEnvironment.contextOperatorsName {
				// No name of the calling code: the operators it has, for
				// the parser of the text.
				if let runtime {
					let listed = runtime.pointee.heap.decont(entry.value)
					if runtime.pointee.heap.isStr(listed) {
						record.operators = OperatorRegistry.shared.entries(listedIn: runtime.pointee.heap.string(of: listed))
						declaresOperators = declaresOperators || !record.operators.isEmpty
					}
				}
				continue
			}
			if entry.name.hasPrefix(CompilerEnvironment.contextDeclaratorPrefix) {
				// No name of the calling code: a word that declares a
				// package there, with its metaclass, for the parser of
				// the text.
				let written = Array(entry.name.dropFirst(CompilerEnvironment.contextDeclaratorPrefix.count).unicodeScalars)
				if let runtime, written.count > 2, let origin = DeclaratorEntry.Origin(mark: written[0]) {
					var word = ""
					word.unicodeScalars.append(contentsOf: written[2...])
					let metaclass = runtime.pointee.heap.decont(entry.value)
					// A type object: the table of types keeps it alive.
					compileTimeValues.append(metaclass)
					record.declarators.append(
						DeclaratorEntry(word: word, origin: origin, value: CompileTimeValueID(compileTimeValues.count - 1)))
				}
				continue
			}
			if entry.name.hasPrefix(CompilerEnvironment.contextTypePrefix) {
				// A type the calling code names otherwise than the runtime
				// does: the text names it the same way.
				let short = String(entry.name.dropFirst(CompilerEnvironment.contextTypePrefix.count))
				if let runtime, record.classes[short] == nil {
					record.classes[short] = runtime.pointee.heap.typeID(of: runtime.pointee.heap.decont(entry.value))
					record.classNames.insert(short)
				}
				continue
			}
			if entry.name.hasPrefix("&") {
				let bare = String(entry.name.dropFirst())
				record.routines[bare] = .single
				record.variables.append(DeclaredVariable(name: entry.name, scope: .my, range: SourceRange(0, 0), role: .routine))
				record.imports.append((name: bare, routine: entry.value))
			} else {
				var role = DeclaredVariable.Role.variable
				if let first = entry.name.unicodeScalars.first, first == "_" || first.properties.isAlphabetic {
					// A name the calling code declared without a sigil.
					record.terms.insert(entry.name)
					role = .term
				}
				record.variables.append(DeclaredVariable(name: entry.name, scope: .my, range: SourceRange(0, 0), role: role))
				record.compileTimeStorage[entry.name] = entry.value
			}
		}
		scopes.append(record)
		contextScope = scopes.count - 1
		scopes[0].parent = scopes.count - 1
	}

	/// Tells whether the unit is compiled as a block of code that is
	/// running; see ``adoptContext(_:)``.
	public var hasContext: Bool { contextScope != nil }

	// The names the context of a place carries the invocant and the class
	// of a method under; the generator's names for the same things.
	static let contextSelfName = "self"
	static let contextClassName = "current class"

	/// The class the unit is compiled inside of, when it is a text
	/// compiled by a method while the method runs: the class the method
	/// is written in, which the context names, or else the class of the
	/// invocant, which is what a method of a role runs on. `nil` for any
	/// other unit.
	public var contextClass: TypeID? {
		guard let contextScope, let runtime else {
			return nil
		}
		let storage = scopes[contextScope].compileTimeStorage
		var type: TypeID?
		if let named = storage[CompilerEnvironment.contextClassName] {
			let object = runtime.pointee.heap.decont(named)
			if object.isObject {
				type = runtime.pointee.heap.typeID(of: object)
			}
		} else if let invocant = storage[CompilerEnvironment.contextSelfName] {
			let object = runtime.pointee.heap.decont(invocant)
			if object.isObject {
				type = runtime.pointee.heap.typeID(of: object)
			}
		}
		guard let type, runtime.pointee.types.isClass(type) else {
			return nil
		}
		return type
	}

	/// How deep the parser may go on the native stack: the address the
	/// runtime itself stops native code at, on the thread the unit is
	/// compiled on. The same for a unit compiled inside another (a
	/// module, a `BEGIN`, a text handed to `EVAL`), which starts lower on
	/// the same stack and so has less room. Without a runtime there is
	/// nobody to ask, and no limit.
	public func nestingLimit() -> NestingLimit {
		guard let runtime else {
			return NestingLimit(lowestAddress: 0)
		}
		return NestingLimit(lowestAddress: runtime.pointee.nativeStackFloor() ?? 0)
	}

	/// The class a text is compiled in the body of, by a statement that
	/// stands outside of the methods: the context names the class and has
	/// no invocant.
	public func enclosingClassBody() -> Name? {
		guard let runtime, contextNamesClass, let type = contextClass, let contextScope,
			scopes[contextScope].compileTimeStorage[CompilerEnvironment.contextSelfName] == nil
		else {
			return nil
		}
		var parts: [String] = []
		for part in runtime.pointee.types.name(of: type).split(separator: ":", omittingEmptySubsequences: true) {
			parts.append(String(part))
		}
		return Name(parts: parts)
	}

	/// What the parser is told about a text compiled inside a method: the
	/// class, and the attributes the text may name. The attributes are
	/// those the class declares itself; for a class that roles were
	/// composed into they are left open, because what a role brought is
	/// found by name when the code runs.
	public func enclosingObject() -> EnclosingObject? {
		guard let runtime, let type = contextClass, let contextScope,
			scopes[contextScope].compileTimeStorage[CompilerEnvironment.contextSelfName] != nil
		else {
			return nil
		}
		// The parts of a name are separated by `::`; cutting at every
		// colon gives them.
		var parts: [String] = []
		for part in runtime.pointee.types.name(of: type).split(separator: ":", omittingEmptySubsequences: true) {
			parts.append(String(part))
		}
		let name = Name(parts: parts)
		// Only when the context names the class and no class of its
		// linearization has a role is the set of attributes known for
		// sure. A method of a role runs on whatever class the role went
		// into, or on one that inherits from it.
		var hasRoles = !runtime.pointee.types.conformances(of: type).isEmpty
		for member in runtime.pointee.types.mro(of: type) where !runtime.pointee.types.roles(of: member).isEmpty {
			hasRoles = true
		}
		guard contextNamesClass, !hasRoles else {
			return EnclosingObject(name: name)
		}
		var attributes: Set<String> = []
		for attribute in runtime.pointee.types.attributes(of: type) {
			let sigil: String
			switch attribute.sigil {
			case .scalar:
				sigil = "$"
			case .array:
				sigil = "@"
			case .hash:
				sigil = "%"
			case .code:
				sigil = "&"
			}
			attributes.insert(sigil + attribute.name)
		}
		return EnclosingObject(name: name, attributes: attributes)
	}

	/// Runs a `BEGIN` construct, right after the parser has read it and
	/// before it reads on.
	///
	/// The construct is compiled on its own and called at once: the
	/// runtime is free at this moment, because the parser is waiting for
	/// this call. The value it gives is kept alive until the compilation
	/// is over; by then the code that uses it holds it as a constant.
	///
	/// The code sees the variables declared so far, as storage made here
	/// and now, in which no initializer has stored anything; see
	/// ``compileTimeStorage(of:from:)``.
	///
	/// - Returns: The name of the value; `nil` from an environment that
	///   answers from lists and has no runtime to run code in.
	/// - Throws: ``SyntaxError`` for code that does not compile, and of
	///   class `X::Comp::BeginTime` for code that throws;
	///   ``CompileTimeExit`` for code that calls `exit`.
	public func evaluateAtCompileTime(_ phaser: StatementPrefix, range: SourceRange) throws -> CompileTimeValueID? {
		guard let runtime else {
			return nil
		}
		let position = phaser.keywordRange.lowerBound
		if phaser.keyword == .begin, waitsForClass(phaser) {
			// The class the construct stands in does not exist yet. Its
			// value is `Nil` until the construct has run.
			compileTimeValues.append(runtime.pointee.nilValue)
			classBegins.append((phaser: phaser, scope: ScopeID(current), value: compileTimeValues.count - 1, position: position))
			return CompileTimeValueID(compileTimeValues.count - 1)
		}
		var generator = CodeGenerator(source: source, environment: self)
		generator.compileTimeScope = ScopeID(current)
		// An `END` block written in the code belongs to the module, when
		// this is the unit of one.
		generator.exportingModule = moduleName
		let code: ObjRef
		do {
			code = try generator.generateCompileTime(phaser, &runtime.pointee)
		} catch let error as CodeBuilderError {
			throw SyntaxError(.adHoc(payload: Compiler.describe(error)), at: position, in: source)
		}
		if phaser.keyword == .check {
			// Compiled now, while the scopes around it are open, and run
			// when the unit has been read (`runCheckPhasers`). Until then
			// its value is `Nil`. Nothing has allocated since the code
			// was made.
			compileTimeRoots.append(runtime.pointee.heap.addPermanentRoot(.object(code)))
			compileTimeValues.append(runtime.pointee.nilValue)
			pendingChecks.append((code: code, value: compileTimeValues.count - 1, position: position))
			return CompileTimeValueID(compileTimeValues.count - 1)
		}
		let value = try runCompileTimeCode(code, keyword: phaser.keyword.rawValue, at: position, runtime)
		let root = runtime.pointee.heap.addPermanentRoot(value)
		compileTimeRoots.append(root)
		compileTimeValues.append(value)
		return CompileTimeValueID(compileTimeValues.count - 1)
	}

	// Whether a construct that runs while the unit is read names the class
	// it stands in. A construct that declares classes of its own is taken
	// to mean one of those, which exist when it runs.
	static func namesClassAround(_ phaser: StatementPrefix) -> Bool {
		let statements: [Statement]
		switch phaser.body {
		case .block(let block):
			statements = block.statements
		case .statement(let statement):
			statements = [statement]
		}
		var found = false
		TreeSurvey.visit(statements, reach: .unit) { expression in
			if case .currentClass = expression.kind {
				found = true
			}
		}
		return found && TreeSurvey.typeDeclarations(in: statements).classes.isEmpty
	}

	// Whether a `BEGIN` construct has to wait until the class it stands in
	// is known to the runtime: one that names that class, and one written
	// directly in the body of a class that compiles a text, which may
	// declare an attribute of the class (`BEGIN EVAL q[has $.x]`).
	func waitsForClass(_ phaser: StatementPrefix) -> Bool {
		if CompilerEnvironment.namesClassAround(phaser) {
			return true
		}
		guard current >= 0 else {
			return false
		}
		if namesUnbuiltClassAround(phaser) {
			return true
		}
		guard case .classBody? = scopes[current].kind else {
			return false
		}
		switch phaser.body {
		case .block(let block):
			return TreeSurvey.callsEval(block.statements)
		case .statement(let statement):
			return TreeSurvey.callsEval([statement])
		}
	}

	// Whether a construct that runs while the unit is read spells out the
	// name of a class whose body it stands in, while the runtime has not
	// been told about that class (`class A { BEGIN { A.^name } }`). Only
	// a construct inside the body of a class pays for the look through
	// its statements.
	func namesUnbuiltClassAround(_ phaser: StatementPrefix) -> Bool {
		var unbuilt: Set<String> = []
		var next = current
		while next >= 0 {
			if case .classBody(let declared)? = scopes[next].kind, declaredClass(named: declared.text, from: ScopeID(next)) == nil {
				unbuilt.insert(declared.text)
			}
			next = scopes[next].parent
		}
		guard !unbuilt.isEmpty else {
			return false
		}
		let statements: [Statement]
		switch phaser.body {
		case .block(let block):
			statements = block.statements
		case .statement(let statement):
			statements = [statement]
		}
		var found = false
		TreeSurvey.visit(statements, reach: .unit) { expression in
			if case .typeName(let name) = expression.kind, unbuilt.contains(name.text) {
				found = true
			}
		}
		// A construct that declares classes of its own is taken to mean
		// one of those, as for `::?CLASS`.
		return found && TreeSurvey.typeDeclarations(in: statements).classes.isEmpty
	}

	// Stores what a construct of `classBegins` gave when it ran at last.
	// Nothing has allocated since the value was made.
	func keepClassBeginValue(_ value: Value, at index: Int, _ runtime: inout Runtime) {
		compileTimeRoots.append(runtime.heap.addPermanentRoot(value))
		compileTimeValues[index] = value
	}

	/// The keys of an enumeration whose text does not spell them out:
	/// the expression is computed now, as a `BEGIN` block would compute
	/// it, and what it gave is taken apart into keys and values. The
	/// value the answer names is that list of keys and values, which the
	/// generator gives the enumeration without computing anything again.
	///
	/// - Returns: The keys in order; `nil` from an environment without a
	///   runtime to run code in.
	/// - Throws: ``SyntaxError`` for code that does not compile or throws,
	///   and for a value no key can be made of.
	public func enumKeys(of values: Expr, range: SourceRange) throws -> EvaluatedEnumKeys? {
		guard let runtime else {
			return nil
		}
		let prefix = StatementPrefix(
			keyword: .begin,
			body: .statement(Statement(kind: .expression(values), range: range)),
			keywordRange: range
		)
		guard let id = try evaluateAtCompileTime(prefix, range: range), let value = compileTimeValue(id) else {
			return nil
		}
		let entries: Value
		do {
			entries = try runtime.pointee.enumerationEntries(of: value)
		} catch {
			let fault = runtime.pointee.takeFault()
			throw SyntaxError(
				.adHoc(payload: fault?.message ?? "The keys of the enumeration cannot be computed"), at: range.lowerBound, in: source)
		}
		// Nothing has allocated since the list was made.
		compileTimeRoots.append(runtime.pointee.heap.addPermanentRoot(entries))
		compileTimeValues[id.rawValue] = entries
		var keys: [String] = []
		var slot = 0
		while slot + 1 < runtime.pointee.heap.listCount(entries.ref) {
			keys.append(runtime.pointee.heap.string(of: runtime.pointee.heap.elementValue(entries.ref, Int64(slot))))
			slot += 2
		}
		return EvaluatedEnumKeys(keys: keys, value: id)
	}

	// Calls the code of a `BEGIN` or `CHECK` construct and returns its
	// value, which is not rooted. The code is rooted by the caller, or
	// was made just now with nothing allocated since.
	@inline(never)
	func runCompileTimeCode(_ code: ObjRef, keyword: String, at position: Int, _ runtime: UnsafeMutablePointer<Runtime>) throws -> Value {
		do {
			return try runtime.pointee.call(.object(code))
		} catch {
			if runtime.pointee.takeExit() {
				throw CompileTimeExit()
			}
			// The exception itself stays with the runtime: whoever
			// makes an exception of this error for a running program
			// hands it on as what the error was caused by
			// (`Runtime.takeCompileTimeException`).
			var typeName = "X::AdHoc"
			var problem = "no description"
			if let exception = runtime.pointee.takeException() {
				// Kept, and rooted by that, before anything else can
				// allocate.
				runtime.pointee.keepCompileTimeException(exception)
				typeName = runtime.pointee.typeName(of: exception)
				problem = runtime.pointee.exceptionMessage(of: exception)
			}
			throw SyntaxError(
				.custom(
					typeName: "X::Comp::BeginTime",
					fields: [SyntaxError.Field("use-case", .string("evaluating a \(keyword)"))],
					message: "An exception \(typeName) occurred while evaluating a \(keyword):\n\(problem)"
				),
				at: position,
				in: source
			)
		}
	}

	/// Keeps a routine that has been read to its end, for code that runs
	/// while the rest of the unit is read and calls it.
	public func routineCompleted(_ declaration: RoutineDeclaration) {
		guard let name = declaration.name?.text else {
			return
		}
		let replacesStub = declaration.multiplicity == .single && stubRoutines[current]?.contains(name) == true
		if declaration.multiplicity == .single && CompilerEnvironment.isStub(declaration) {
			stubRoutines[current, default: []].insert(name)
		} else {
			stubRoutines[current]?.remove(name)
		}
		if declaration.scope == .our, current != 0 {
			switch scopes[current].kind {
			case .package?, .classBody?, .roleBody?:
				break
			default:
				// In a block or a routine: its package has it before
				// that code is ever entered, which the code generator
				// sees to only when the unit has such a routine.
				declaresNestedPackageRoutines = true
			}
		}
		if let export = declaration.export {
			// What an `import` of the package this scope is the block of
			// brings along; the candidates of a `multi` add their tags up.
			if let index = scopes[current].exportedRoutines.firstIndex(where: { $0.name == name }) {
				for tag in export.tags where !scopes[current].exportedRoutines[index].tags.contains(tag) {
					scopes[current].exportedRoutines[index].tags.append(tag)
				}
			} else {
				scopes[current].exportedRoutines.append((name: name, tags: export.tags))
			}
		}
		guard runtime != nil else {
			return
		}
		if replacesStub {
			// Code that runs while the rest is read calls the new routine
			// from here on; what ran before has called the stub.
			completedRoutines[current, default: [:]][name] = declaration
			compileTimeRoutines[current]?[name] = nil
			return
		}
		if declaration.multiplicity != .single || completedRoutines[current]?[name] != nil
			|| repeatedRoutines[current]?.contains(name) == true
		{
			// Several declarations share the name: which of them a call
			// means is decided by a dispatcher the program makes when it
			// runs.
			completedRoutines[current]?[name] = nil
			repeatedRoutines[current, default: []].insert(name)
			return
		}
		completedRoutines[current, default: [:]][name] = declaration
	}

	/// Takes a class, a grammar or a role that has been read to its end.
	///
	/// A declaration whose whole body is `...`, `!!!` or `???` only
	/// announces the type: its name may be declared again in the scope,
	/// and the declaration stands for no type of its own. A class or a
	/// grammar that is announced has to be defined before the unit ends
	/// (``checkAnnouncedTypes()``), in whatever scope, under the name as
	/// it was written; a role does not.
	public func typeCompleted(_ declaration: CompletedType) throws {
		let name = declaration.name.text
		let position = declaration.nameRange.lowerBound
		var isRole = false
		if case .roleDeclaration = declaration {
			isRole = true
		}
		if declaration.isStub {
			announcedTypeNames[current, default: []].insert(name)
			if isRole {
				announcedRoles[name, default: []].append(position)
			} else {
				announcedTypes.insert(position)
				undefinedTypes.append((name: name, position: position, scope: current, isPackage: false))
				undefinedTypeCounts[name, default: 0] += 1
			}
			return
		}
		announcedTypeNames[current]?.remove(name)
		var isLexical = false
		switch declaration {
		case .classDeclaration(let written): isLexical = written.scope == .my
		case .roleDeclaration(let written): isLexical = written.scope == .my
		}
		// A type declared with `my` in another scope is another type: what
		// was announced out there is still to be defined.
		let scope = current
		dropUndefinedTypes(named: name) { !isLexical || $0.scope == scope }
		if let earlier = announcedRoles.removeValue(forKey: name), isRole {
			// The announcements are no candidates of the role.
			announcedTypes.formUnion(earlier)
		}
		// What an `import` of the package this scope is the block of
		// brings along.
		scopes[current].completedTypeNames.insert(name)
		var export: ExportTrait?
		switch declaration {
		case .classDeclaration(let written): export = written.export
		case .roleDeclaration(let written): export = written.export
		}
		if let export, !scopes[current].exportedTypes.contains(where: { $0.name == name }) {
			scopes[current].exportedTypes.append((name: name, tags: export.tags))
		}
		if case .classDeclaration(let written) = declaration {
			// What an `import` of the class makes routines of.
			let body = written.body.scope.rawValue
			for statement in written.body.statements {
				guard case .expression(let expression) = statement.kind, case .method(let method) = expression.kind,
					method.traits.contains(.export), let methodName = method.name, body >= 0, body < scopes.count,
					!scopes[body].exportedMethods.contains(methodName)
				else {
					continue
				}
				scopes[body].exportedMethods.append(methodName)
			}
		}
	}

	/// Takes the block of a module or a package, or a class without a
	/// name that is only announced. One that is only announced has to be
	/// defined before the unit ends, like an announced class
	/// (``checkAnnouncedTypes()``); a module or a package with a body
	/// defines the module or package of its name that was announced.
	public func packageRead(_ name: Name, nameRange: SourceRange, isStub: Bool) {
		let text = name.text
		if isStub {
			stubPackagePlaces.insert(nameRange.lowerBound)
			undefinedTypes.append((name: text, position: nameRange.lowerBound, scope: current, isPackage: true))
			undefinedTypeCounts[text, default: 0] += 1
			return
		}
		dropUndefinedTypes(named: text) { $0.isPackage }
	}

	/// Whether the package whose name stands at a place only says that
	/// it is still to be written (`module A { ... }`). The parser hands
	/// such a declaration over with an empty body, which looks like a
	/// package that declares nothing; this is where the difference is
	/// kept.
	public func isStubPackage(at position: Int) -> Bool {
		stubPackagePlaces.contains(position)
	}

	// Takes the announcements under a name that a test picks out of
	// `undefinedTypes`. The list is gone through only when the name has
	// an announcement left.
	func dropUndefinedTypes(named name: String, where isMeant: (UndefinedType) -> Bool) {
		guard let count = undefinedTypeCounts[name] else {
			return
		}
		var dropped = 0
		undefinedTypes.removeAll { entry in
			guard entry.name == name, isMeant(entry) else {
				return false
			}
			dropped += 1
			return true
		}
		undefinedTypeCounts[name] = dropped < count ? count - dropped : nil
	}

	/// Refuses `augment` of a type that cannot be added to, and a method
	/// the type has already.
	///
	/// The parser has refused what the unit itself declares as a role, a
	/// subset, an enumeration or a package. What is left to tell here is
	/// what only the tables and the runtime know: a role or a type
	/// parameter the scopes declare, a role or a subset that came with a
	/// module or an earlier unit, and the methods a class of the runtime
	/// declares itself. A method the class only inherits may be declared
	/// again; a `multi` joins the candidates there are.
	///
	/// - Throws: ``SyntaxError`` of class `X::Syntax::Augment::Illegal`
	///   for a type that is closed, and of class `X::Method::Duplicate`
	///   for a method or submethod the class declares already.
	public func typeAugmented(_ augmentation: TypeAugmentation) throws {
		let name = augmentation.name.text
		let position = augmentation.nameRange.lowerBound
		let closed = SyntaxError(
			.custom(
				typeName: "X::Syntax::Augment::Illegal",
				fields: [SyntaxError.Field("package", .string(name))],
				message: "Cannot augment \(name) because it is closed"
			),
			at: position,
			in: source
		)
		var scope = current
		while scope >= 0 {
			if scopes[scope].classNames.contains(name) {
				if scopes[scope].roleNames.contains(name) || scopes[scope].typeCaptures.contains(name) {
					throw closed
				}
				// A class of the unit: the parser knows its members, and
				// the generator refuses a method declared twice.
				if announcedTypeNames[scope]?.contains(name) == true {
					// A class that was only announced is defined by what is
					// added to it: its name is taken from here on, and the
					// last announcement is the declaration of the class.
					announcedTypeNames[scope]?.remove(name)
					if let last = undefinedTypes.last(where: { $0.name == name && !$0.isPackage && $0.scope == scope }) {
						announcedTypes.remove(last.position)
					}
					dropUndefinedTypes(named: name) { !$0.isPackage && $0.scope == scope }
				}
				return
			}
			scope = scopes[scope].parent
		}
		guard let runtime, let type = runtime.pointee.findType(named: name) else {
			return
		}
		if runtime.pointee.types.isRole(type) || runtime.pointee.types.isSubset(type) {
			throw closed
		}
		guard runtime.pointee.types.isClass(type) else {
			// A type of the runtime itself: which type declares a method
			// there is no part of the language, so nothing is refused.
			return
		}
		let submethods = runtime.pointee.types.submethodNames(of: type)
		for statement in augmentation.body.statements {
			guard case .expression(let expression) = statement.kind, case .method(let method) = expression.kind,
				method.scope == nil, method.multiplicity != .multi, let methodName = method.name,
				let symbol = runtime.pointee.symbols.lookup(methodName)
			else {
				continue
			}
			// A method written in Swift is replaced: which type holds it
			// is no part of the language.
			guard runtime.pointee.types.ownMethod(symbol, of: type).kind == .code || submethods.contains(symbol) else {
				continue
			}
			throw SyntaxError(
				.custom(
					typeName: "X::Method::Duplicate",
					fields: [
						SyntaxError.Field("method-type", .string(method.keyword.rawValue)),
						SyntaxError.Field("method", .string(methodName)),
						SyntaxError.Field("typename", .string(name)),
					],
					message: "Package '\(name)' already has a \(method.keyword.rawValue) '\(methodName)' (did you mean to declare a multi method?)"
				),
				at: method.nameRange?.lowerBound ?? position,
				in: source
			)
		}
	}

	/// Tells whether a declaration of a class, a grammar or a role only
	/// announces a type that another declaration defines, or should have:
	/// the generator makes no type for it and runs no body.
	///
	/// - Parameter position: Where the name stands in the declaration.
	public func isAnnouncedType(at position: Int) -> Bool {
		announcedTypes.contains(position)
	}

	/// Fails when a class or a grammar was announced and never defined.
	/// The compilation driver calls this once, when the whole unit has
	/// been read.
	///
	/// - Throws: ``SyntaxError`` of class `X::Package::Stubbed`, at the
	///   first such announcement, naming them all.
	public func checkAnnouncedTypes() throws {
		guard let first = undefinedTypes.first else {
			return
		}
		var names: [String] = []
		for entry in undefinedTypes where !names.contains(entry.name) {
			names.append(entry.name)
		}
		throw SyntaxError(
			.custom(
				typeName: "X::Package::Stubbed",
				fields: [SyntaxError.Field("packages", .string(names.joined(separator: " ")))],
				message: "The following packages were stubbed but not defined:\n    " + names.joined(separator: "\n    ")
			),
			at: first.position,
			in: source
		)
	}

	/// Tells whether a routine only says that it is still to be written:
	/// its whole body is one of the terms `...`, `!!!` and `???`, with or
	/// without a text.
	static func isStub(_ declaration: RoutineDeclaration) -> Bool {
		guard declaration.body.statements.count == 1, case .expression(let expression) = declaration.body.statements[0].kind else {
			return false
		}
		switch expression.kind {
		case .stub, .stubWithMessage:
			return true
		default:
			return false
		}
	}

	/// The routine a name means for code that runs while the unit is
	/// read, when the program declares it and it has been read to its
	/// end; `nil` for a name no scope around declares as a routine, for a
	/// routine that is still being read or stands further down, and for a
	/// name with several candidates.
	///
	/// - Parameters:
	///   - name: The name without `&`.
	///   - scope: The scope the code stands in.
	/// - Returns: The declaration and the scope that declares it.
	public func completedRoutine(named name: String, from scope: ScopeID) -> (declaration: RoutineDeclaration, scope: ScopeID)? {
		var next = scope.rawValue
		while next >= 0 {
			if indexOfVariable("&" + name, in: next) != nil {
				guard let declaration = completedRoutines[next]?[name] else {
					return nil
				}
				return (declaration, ScopeID(next))
			}
			next = scopes[next].parent
		}
		return nil
	}

	/// The container of the closure made of a routine of a scope for code
	/// that runs while the unit is read; `nil` before one was made.
	public func compileTimeRoutine(named name: String, in scope: ScopeID) -> Value? {
		compileTimeRoutines[scope.rawValue]?[name]
	}

	/// Keeps the container of such a closure, alive until the compilation
	/// is over. The runtime is handed over by whoever holds it.
	public func setCompileTimeRoutine(_ container: Value, named name: String, in scope: ScopeID, _ runtime: inout Runtime) {
		compileTimeRoots.append(runtime.heap.addPermanentRoot(container))
		compileTimeRoutines[scope.rawValue, default: [:]][name] = container
	}

	/// Runs the `CHECK` constructs of the unit, the one read last first,
	/// and keeps the value of each for the code that stands where the
	/// construct is written. The compilation driver calls this once, when
	/// the whole unit has been read without an error and before any of
	/// its code is generated.
	///
	/// - Throws: ``SyntaxError`` of class `X::Comp::BeginTime` for code
	///   that throws; ``CompileTimeExit`` for code that calls `exit`. The
	///   constructs that have not run by then never do.
	public func runCheckPhasers() throws {
		guard let runtime else {
			return
		}
		while let check = pendingChecks.popLast() {
			let value = try runCompileTimeCode(check.code, keyword: "CHECK", at: check.position, runtime)
			compileTimeRoots.append(runtime.pointee.heap.addPermanentRoot(value))
			compileTimeValues[check.value] = value
		}
	}

	/// Takes an `END` block written in code that runs while the unit is
	/// read. The closure is kept alive from here on. The runtime is
	/// handed over by whoever holds it at the moment.
	public func addCompileTimeEndPhaser(_ closure: Value, at position: Int, module: String?, _ runtime: inout Runtime) {
		compileTimeRoots.append(runtime.heap.addPermanentRoot(closure))
		compileTimeEndPhasers.append((position: position, closure: closure, module: module))
	}

	/// Hands over the `END` blocks ``addCompileTimeEndPhaser(_:at:module:_:)``
	/// took and forgets them: whoever queues the `END` blocks of the unit
	/// asks once. They stay alive until the compilation is over.
	public func takeCompileTimeEndPhasers() -> [(position: Int, closure: Value, module: String?)] {
		let taken = compileTimeEndPhasers
		compileTimeEndPhasers = []
		return taken
	}

	/// Queues the `END` blocks of code that ran while the unit was read
	/// when no code of the unit did it: the unit did not compile. What ran
	/// has run, so its blocks belong to the program all the same.
	public func queueLeftEndPhasers() {
		guard let runtime else {
			return
		}
		for phaser in takeCompileTimeEndPhasers().sorted(by: { $0.position < $1.position }) {
			if let module = phaser.module {
				runtime.pointee.addModuleEndPhaser(phaser.closure, module: module)
			} else {
				runtime.pointee.addEndPhaser(phaser.closure)
			}
		}
	}

	// The one place where a module is loaded: by the time this returns,
	// the runtime has the record of the module, with everything the module
	// exports, and the module is part of the program that runs.
	//
	// A module is a unit of its own. The first `use` or `need` of it in a
	// runtime compiles it and runs it, right here, while the unit that
	// names it is still being read: the runtime is free at this moment,
	// because the parser is waiting for this call. What the module's code
	// keeps in its own variables lives on in the closures of its routines.
	// A later statement, in this unit or in another, finds the record.
	//
	// A module that does not compile or fails while it runs is not tried
	// again: every later statement gets the same error. A module that is
	// asked for while it is being loaded closes a circle.
	func loadModule(_ name: String, at place: Place) throws {
		guard let runtime else {
			throw SyntaxError(.notYetImplemented(feature: "Loading the module '\(name)'"), at: place.position, in: place.source)
		}
		switch runtime.pointee.moduleState(name) {
		case .loaded?:
			break
		case .loading?:
			throw SyntaxError(
				.adHoc(payload: "Circular module loading detected while loading '\(name)'"), at: place.position, in: place.source)
		case .failed(let typeName, let message)?:
			// The same failure as the first time, with the same fields.
			if typeName == CompilerEnvironment.moduleFailureTypeName {
				throw SyntaxError(.adHoc(payload: message), at: place.position, in: place.source)
			}
			throw SyntaxError(.custom(typeName: typeName, fields: [], message: message), at: place.position, in: place.source)
		case .parked(let text, let failure)?:
			try loadParkedModule(name, text: text, failure: failure, runtime, at: place)
		case nil:
			try loadNewModule(name, runtime, at: place)
		}
		if let moduleName {
			runtime.pointee.noteDependency(of: moduleName, on: name)
		}
		runtime.pointee.armModule(name)
	}

	// The class a module that does not compile or fails while it loads is
	// recorded with: the class of the failure the `use` then throws.
	static let moduleFailureTypeName = "X::Comp::AdHoc"

	// The class of the error for two exports of a module under one name,
	// which the `use` of the module throws as it is.
	static let exportClashTypeName = "X::Export::NameClash"

	// Finds, compiles and runs a module nothing has tried to load yet.
	@inline(never)
	func loadNewModule(_ name: String, _ runtime: UnsafeMutablePointer<Runtime>, at place: Place) throws {
		let module = try findModule(name, runtime, at: place)
		try runModule(name, module, runtime, at: place)
	}

	// Acts on a `use` of a module that was run ahead of every program. The
	// module is looked for as if nothing had happened: a source with the
	// text the module was parked with means the record is the module, and
	// the unit is not run again. Any other source is a module of the
	// program's own under the same name; the record goes and that source
	// is loaded like every new module.
	@inline(never)
	func loadParkedModule(
		_ name: String, text: TextDigest, failure: String?, _ runtime: UnsafeMutablePointer<Runtime>, at place: Place
	) throws {
		let module = try findModule(name, runtime, at: place)
		guard TextDigest(of: module.text) == text else {
			runtime.pointee.discardParkedModule(name)
			try runModule(name, module, runtime, at: place)
			return
		}
		if let failure {
			// What the first `use` of a module that fails leaves and
			// throws.
			runtime.pointee.failModule(name, typeName: CompilerEnvironment.moduleFailureTypeName, message: failure)
			throw SyntaxError(.adHoc(payload: failure), at: place.position, in: place.source)
		}
		runtime.pointee.adoptParkedModule(name)
	}

	// Finds the source of a module in the places modules are looked for
	// in.
	@inline(never)
	func findModule(_ name: String, _ runtime: UnsafeMutablePointer<Runtime>, at place: Place) throws -> ModuleSource {
		guard runtime.pointee.moduleLoadingDepth < Runtime.maximumModuleDepth else {
			throw SyntaxError(
				.adHoc(payload: "More than \(Runtime.maximumModuleDepth) modules are being loaded one inside the other, at '\(name)'"),
				at: place.position, in: place.source)
		}
		let found = modules.search(name, in: runtime.pointee.librarySearchPath)
		if let failure = found.failure {
			// A directory claims the module and cannot give it, or its
			// description cannot be read: nothing further is asked.
			throw SyntaxError(.adHoc(payload: failure), at: place.position, in: place.source)
		}
		guard let module = found.source else {
			var message = "Could not find \(name) in:"
			for searched in found.searched {
				message += "\n    " + searched
			}
			throw SyntaxError(
				.custom(
					typeName: "X::CompUnit::UnsatisfiedDependency",
					// What was asked for: the name of the module.
					fields: [SyntaxError.Field("specification", .string(name))],
					message: message),
				at: place.position, in: place.source)
		}
		return module
	}

	// Compiles and runs the unit of a module that has no record yet.
	@inline(never)
	func runModule(_ name: String, _ module: ModuleSource, _ runtime: UnsafeMutablePointer<Runtime>, at place: Place) throws {
		// The record exists before the unit is read: a `use` of the same
		// name inside finds the circle, and the unit's `END` blocks have
		// somewhere to go.
		runtime.pointee.beginModule(name, sourceName: module.name)
		let typesBefore = runtime.pointee.types.count
		let unit: CompiledUnit
		do {
			unit = try Compiler.compile(module.text, name: module.name, asModule: name, in: &runtime.pointee, modules: modules)
		} catch let failure as ParseFailure {
			if failure.primary.kind == .nestedTooDeep {
				// The module was read deep on the native stack because
				// of where it is used. The unit that uses it fails with
				// the same error, at the place of the `use`.
				runtime.pointee.failModule(name, typeName: "X::Comp::AdHoc", message: failure.primary.message)
				throw SyntaxError(.nestedTooDeep, at: place.position, in: place.source)
			}
			if case .custom(let typeName, let fields, let text) = failure.primary.kind,
				typeName == CompilerEnvironment.exportClashTypeName
			{
				// Two exports under one name are a fault of what the
				// module gives its user: the `use` fails with that very
				// error, now and every time the module is asked for again.
				runtime.pointee.failModule(name, typeName: typeName, message: text)
				throw SyntaxError(.custom(typeName: typeName, fields: fields, message: text), at: place.position, in: place.source)
			}
			// The whole report of the module, with its heading, is what
			// the unit that uses it fails with.
			let message = failure.report(style: .plain)
			runtime.pointee.failModule(name, typeName: "X::Comp::AdHoc", message: message)
			throw SyntaxError(.adHoc(payload: message), at: place.position, in: place.source)
		} catch {
			runtime.pointee.failModule(name, typeName: "X::Comp::AdHoc", message: "The module '\(name)' ended the program while it was read")
			throw error
		}
		// Kept alive by a root of its own until it has run: nothing here
		// relies on what happens between the two calls.
		let root = runtime.pointee.heap.addPermanentRoot(.object(unit.code))
		defer { runtime.pointee.heap.removePermanentRoot(root) }
		do {
			_ = try runtime.pointee.call(.object(unit.code))
		} catch {
			if runtime.pointee.takeExit() {
				runtime.pointee.failModule(name, typeName: "X::Comp::AdHoc", message: "The module '\(name)' ended the program while it was loaded")
				throw CompileTimeExit()
			}
			let fault = runtime.pointee.takeFault()
			let message = fault?.message ?? "no description"
			runtime.pointee.failModule(name, typeName: "X::Comp::AdHoc", message: message)
			throw SyntaxError(.adHoc(payload: message), at: place.position, in: place.source)
		}
		runtime.pointee.finishModule(name)
		// The metaclasses the unit left in its package of declarators
		// become exports of the module, for this `use` and every later
		// one.
		runtime.pointee.collectDeclaratorExports(
			ofModule: name, prefix: CompilerEnvironment.declaratorExportPrefix, typesBefore: typesBefore)
	}

	// Declares what a loaded module exports under the tags a statement
	// names as names of the current scope. A name the scope has declared
	// itself keeps its meaning.
	func importSymbols(of name: String, tags: [String], hasArguments: Bool, at place: Place) throws {
		guard let runtime else {
			return
		}
		if runtime.pointee.exportRoutine(ofModule: name) != nil {
			throw SyntaxError(
				.notYetImplemented(feature: "Importing from the module '\(name)', which computes its exports with 'sub EXPORT',"),
				at: place.position, in: place.source)
		}
		let known = runtime.pointee.exportTags(ofModule: name)
		for tag in tags where !known.contains(tag) {
			throw SyntaxError(
				.custom(
					typeName: "X::Import::NoSuchTag",
					fields: [SyntaxError.Field("source-package", .string(name)), SyntaxError.Field("tag", .string(tag))],
					message: "Error while importing from '\(name)': no such tag '\(tag)'"),
				at: place.position, in: place.source)
		}
		let range = SourceRange(place.position, place.position)
		for export in runtime.pointee.exports(ofModule: name, tags: tags) {
			switch export.kind {
			case .routine:
				let bare = String(export.name.dropFirst())
				guard scopes[current].routines[bare] == nil else {
					continue
				}
				// A set of candidates stays one the scope may add to:
				// `multi` declarations of the same name join it.
				let isSet = runtime.pointee.heap.isDispatcher(runtime.pointee.heap.decont(export.value))
				scopes[current].routines[bare] = isSet ? .multi : .single
				scopes[current].variables.append(DeclaredVariable(name: export.name, scope: .my, range: range, role: .routine))
				scopes[current].imports.append((name: bare, routine: export.value))
			case .variable:
				guard indexOfVariable(export.name, in: current) == nil else {
					continue
				}
				scopes[current].variables.append(DeclaredVariable(name: export.name, scope: .my, range: range, role: .variable))
				scopes[current].importedValues[export.name] = export.value
			case .constant:
				if export.name.hasPrefix(CompilerEnvironment.declaratorExportPrefix) {
					// A metaclass the module keeps for a word that
					// declares a package: no name of the scope either.
					if bringsDeclarators {
						let written = String(export.name.dropFirst(CompilerEnvironment.declaratorExportPrefix.count))
						try importDeclarator(written, metaclass: runtime.pointee.heap.decont(export.value), at: place)
					}
					continue
				}
				if export.name.hasPrefix(CompilerEnvironment.operatorExportPrefix) {
					// How an operator the module exports binds: no name
					// of the scope, an entry for the parser.
					let number = runtime.pointee.heap.decont(export.value)
					if number.isInt, let entry = OperatorRegistry.shared.entry(numbered: Int(number.intValue)) {
						lastImportedOperators.append(entry)
						addOperator(entry, to: current)
					}
					continue
				}
				guard indexOfVariable(export.name, in: current) == nil else {
					// A key of an enumeration that another module has
					// given the scope with another value: the bare name
					// could mean only one of the two. The same value
					// again is the same module used twice.
					if let earlier = scopes[current].importedValues[export.name],
						runtime.pointee.heap.decont(earlier) != runtime.pointee.heap.decont(export.value),
						runtime.pointee.isEnumerationValue(runtime.pointee.heap.decont(export.value))
					{
						throw SyntaxError(
							.custom(
								typeName: "X::Redeclaration",
								fields: [SyntaxError.Field("symbol", .string(export.name))],
								message: "Redeclaration of symbol '\(export.name)'."),
							at: place.position, in: place.source)
					}
					continue
				}
				scopes[current].terms.insert(export.name)
				scopes[current].variables.append(DeclaredVariable(name: export.name, scope: .my, range: range, role: .term))
				scopes[current].importedValues[export.name] = export.value
			case .type:
				// The runtime knows the type under its name with the
				// packages around it; the importing scope knows it under
				// the short one, like a class it declared itself.
				guard !scopes[current].classNames.contains(export.name) else {
					continue
				}
				setClass(runtime.pointee.heap.typeID(of: export.value), named: export.name, in: ScopeID(current))
			}
		}
	}

	// MARK: Operators of the program

	// What the export that tells how an operator binds is named with, in
	// front of the name of the routine with its `&`. The export is a
	// constant whose value is the number of the entry
	// (`OperatorRegistry`); no constant of a program has a space in its
	// name.
	static let operatorExportPrefix = "operator "

	// The name the operators of a place travel under in its context; see
	// `adoptContext`. No name of a program has a space in it.
	static let contextOperatorsName = "operator entries"

	// What a type of the calling place is named with in its context, in
	// front of the name the place knows it under; see `adoptContext`.
	static let contextTypePrefix = "type "

	func addOperator(_ entry: OperatorEntry, to scope: Int) {
		scopes[scope].operators.removeAll { $0.category == entry.category && $0.symbol == entry.symbol }
		scopes[scope].operators.append(entry)
		declaresOperators = true
	}

	/// Keeps an operator the program declares with the scope it is
	/// declared in.
	public func operatorDeclared(_ entry: OperatorEntry) {
		addOperator(entry, to: current)
	}

	/// The operators a unit starts with: those of the place a text is
	/// compiled at while the program runs, and for a unit of a program
	/// those the units before it left behind with their routines.
	public func visibleOperators() -> [OperatorEntry] {
		guard let contextScope else {
			return sessionOperators
		}
		return scopes[contextScope].operators
	}

	/// The operators the scope of the unit declares through a constant
	/// written with `&` (`constant &infix:<x> = …`): the name of each
	/// routine without `&`, and how the operator binds. An operator an
	/// earlier unit left behind is not among them.
	public func constantOperatorsOfUnit() -> [(name: String, entry: OperatorEntry)] {
		var found: [(name: String, entry: OperatorEntry)] = []
		for entry in scopes[0].operators {
			let name = entry.routineName
			if constantVariableNames.contains("&" + name), !sessionRoutines.contains(name), indexOfVariable("&" + name, in: 0) != nil {
				found.append((name: name, entry: entry))
			}
		}
		return found
	}

	/// Tells whether a routine that judges traits (`trait_mod:<is>`) has
	/// come into sight from outside the text: one a `use` or an `import`
	/// brought in, or one of the place a text is compiled at while the
	/// program runs.
	public func traitModifiersAreVisible() -> Bool {
		var next = current
		while next >= 0 {
			if scopes[next].imports.contains(where: { $0.name == "trait_mod:<is>" }) {
				return true
			}
			next = scopes[next].parent
		}
		return false
	}

	// MARK: Words of modules that declare a package

	// A word that declares a package in a scope, and how it came there.
	struct DeclaratorEntry {
		// What the module said about the word.
		enum Origin {
			// The word is one of the language, and the module takes it
			// over; a second module that does so is refused.
			case supersede
			// The word is new.
			case declare
			// Stored under a plain key in the table of the package: a
			// word of the language taken over without any check.
			case plain

			// The letter the origin travels under in the context of a
			// text compiled while the program runs.
			var mark: Unicode.Scalar {
				switch self {
				case .supersede: return "S"
				case .declare: return "D"
				case .plain: return "P"
				}
			}

			init?(mark: Unicode.Scalar) {
				switch mark {
				case "S": self = .supersede
				case "D": self = .declare
				case "P": self = .plain
				default: return nil
				}
			}
		}

		var word: String
		var origin: Origin
		// The metaclass, among `compileTimeValues`.
		var value: CompileTimeValueID
	}

	// What the export that carries a metaclass is named with, in front of
	// the name of the package inside `EXPORTHOW` (empty for a plain key),
	// `::` and the word. No constant of a program has a space in its
	// name.
	static let declaratorExportPrefix = "declarator "

	// What a declarator of the calling place is named with in its
	// context, in front of the letter of its origin, a space and the
	// word; see `adoptContext`.
	public static let contextDeclaratorPrefix = "declarator "

	// The declarators a scope sees, outermost first: those of the place a
	// text is compiled at, then those of the scopes around and of the
	// scope itself.
	func declaratorEntries(visibleFrom scope: Int) -> [DeclaratorEntry] {
		var chain: [Int] = []
		var next = scope
		while next >= 0 {
			chain.append(next)
			next = scopes[next].parent
		}
		var visible: [DeclaratorEntry] = []
		if let contextScope, !chain.contains(contextScope) {
			visible += scopes[contextScope].declarators
		}
		for index in chain.reversed() {
			visible += scopes[index].declarators
		}
		return visible
	}

	// Takes one metaclass a module exports into the current scope, or
	// refuses it. `written` is the name of the package inside `EXPORTHOW`,
	// `::` and the word.
	func importDeclarator(_ written: String, metaclass: Value, at place: Place) throws {
		var directive = ""
		var word = written
		if let range = written.range(of: "::") {
			directive = String(written[..<range.lowerBound])
			word = String(written[range.upperBound...])
		}
		let visible = declaratorEntries(visibleFrom: current)
		let origin: DeclaratorEntry.Origin
		switch directive {
		case "":
			guard !word.isEmpty, word == word.lowercased() else {
				throw unknownDeclaratorDirective(word, at: place)
			}
			origin = .plain
		case "SUPERSEDE":
			guard PackageDeclarator.languageWords.contains(word) || visible.contains(where: { $0.word == word }) else {
				throw SyntaxError(
					.custom(
						typeName: "X::EXPORTHOW::NothingToSupersede",
						fields: [SyntaxError.Field("declarator", .string(word))],
						message: "There is no package declarator '\(word)' to supersede"),
					at: place.position, in: place.source)
			}
			if visible.contains(where: { $0.word == word && $0.origin != .declare }) {
				throw declaratorConflict(directive, word, at: place)
			}
			origin = .supersede
		case "DECLARE":
			if PackageDeclarator.languageWords.contains(word) || visible.contains(where: { $0.word == word }) {
				throw declaratorConflict(directive, word, at: place)
			}
			if metaclassIsOfRole(metaclass) {
				// The word would declare roles, and what it declares is
				// built as a class.
				throw SyntaxError(
					.notYetImplemented(feature: "The package declarator '\(word)' with a metaclass of roles"),
					at: place.position, in: place.source)
			}
			origin = .declare
		default:
			throw unknownDeclaratorDirective(directive, at: place)
		}
		// A type object: the table of types keeps it alive.
		compileTimeValues.append(metaclass)
		let value = CompileTimeValueID(compileTimeValues.count - 1)
		scopes[current].declarators.append(DeclaratorEntry(word: word, origin: origin, value: value))
		lastImportedDeclarators.append(PackageDeclarator(word: word, metaclass: value))
	}

	// Whether a metaclass is derived from one of the kinds of metaobject
	// a role has.
	func metaclassIsOfRole(_ metaclass: Value) -> Bool {
		guard let runtime else {
			return false
		}
		let type = runtime.pointee.heap.typeID(of: metaclass)
		guard type != .null else {
			return false
		}
		for kind in ["ParametricRoleHOW", "ParametricRoleGroupHOW", "CurriedRoleHOW", "ConcreteRoleHOW"] {
			if let how = runtime.pointee.findType(named: "Perl6::Metamodel::" + kind), runtime.pointee.types.isSubtype(type, of: how) {
				return true
			}
		}
		return false
	}

	func unknownDeclaratorDirective(_ directive: String, at place: Place) -> SyntaxError {
		SyntaxError(
			.custom(
				typeName: "X::EXPORTHOW::InvalidDirective",
				fields: [SyntaxError.Field("directive", .string(directive))],
				message: "Unknown EXPORTHOW directive '\(directive)' encountered during import"),
			at: place.position, in: place.source)
	}

	func declaratorConflict(_ directive: String, _ word: String, at place: Place) -> SyntaxError {
		SyntaxError(
			.custom(
				typeName: "X::EXPORTHOW::Conflict",
				fields: [SyntaxError.Field("directive", .string(directive)), SyntaxError.Field("declarator", .string(word))],
				message: "'EXPORTHOW::\(directive)::\(word)' conflicts with an existing meta-object imported into this lexical scope"),
			at: place.position, in: place.source)
	}

	/// The words that declare a package which the statement carried out
	/// last brought into its scope, each with its metaclass.
	public func importedDeclarators(by statement: UseStatement) -> [PackageDeclarator] {
		lastImportedDeclarators
	}

	/// The words that declare a package a unit starts with: those of the
	/// place a text is compiled at while the program runs.
	public func visibleDeclarators() -> [PackageDeclarator] {
		guard let contextScope else {
			return []
		}
		var visible: [PackageDeclarator] = []
		for entry in scopes[contextScope].declarators {
			visible.append(PackageDeclarator(word: entry.word, metaclass: entry.value))
		}
		return visible
	}

	/// The words that declare a package in a scope and the scopes around
	/// it, outermost first, each as the name it travels under in the
	/// context of a text compiled from that scope
	/// (``contextDeclaratorPrefix``) with its metaclass.
	public func declarators(visibleFrom scope: ScopeID) -> [(name: String, metaclass: Value)] {
		var found: [(name: String, metaclass: Value)] = []
		for entry in declaratorEntries(visibleFrom: scope.rawValue) {
			guard let metaclass = compileTimeValue(entry.value) else {
				continue
			}
			var name = CompilerEnvironment.contextDeclaratorPrefix
			name.unicodeScalars.append(entry.origin.mark)
			name += " " + entry.word
			found.append((name: name, metaclass: metaclass))
		}
		return found
	}

	/// The operators the statement carried out last brought into its
	/// scope.
	public func importedOperators(by statement: UseStatement) -> [OperatorEntry] {
		lastImportedOperators
	}

	/// The operators the program has declared or imported in a scope and
	/// in the scopes around it, outermost scope first: what a text
	/// compiled from that scope starts with.
	public func operators(visibleFrom scope: ScopeID) -> [OperatorEntry] {
		var chain: [Int] = []
		var next = scope.rawValue
		while next >= 0 {
			chain.append(next)
			next = scopes[next].parent
		}
		var visible: [OperatorEntry] = []
		for index in chain.reversed() {
			visible += scopes[index].operators
		}
		return visible
	}

	/// The operator a scope declares a routine of a name for, as the
	/// traits of that routine left it; `nil` for a routine that is not
	/// that of an operator.
	///
	/// - Parameters:
	///   - name: The name of the routine without `&`.
	///   - scope: The scope that declares the routine.
	public func declaredOperator(routineNamed name: String, in scope: ScopeID) -> OperatorEntry? {
		scopes[scope.rawValue].operators.last { $0.routineName == name }
	}

	/// The routines an `import` in a scope took from the block of a
	/// package of the same unit: the name of each without `&`, and the
	/// scope of that block.
	public func localImports(in scope: ScopeID) -> [(name: String, package: ScopeID)] {
		var imports: [(name: String, package: ScopeID)] = []
		for entry in scopes[scope.rawValue].localImports {
			imports.append((name: entry.name, package: ScopeID(entry.package)))
		}
		return imports
	}

	// The name a scope keeps a routine under that a block nested in it
	// imports from the block of a package the scope declares. No program
	// can write it, and no listing of the names of a frame shows it.
	static func hoistedImportName(_ name: String, package: Int) -> String {
		"&anon|import \(name) \(package)"
	}

	/// The routines blocks nested in a scope import from the blocks of
	/// packages the scope declares: the name of each without `&`, the
	/// scope of the block of its package, and the name the scope keeps
	/// the routine under, with `&`.
	public func hoistedImports(in scope: ScopeID) -> [(name: String, package: ScopeID, home: String)] {
		var imports: [(name: String, package: ScopeID, home: String)] = []
		for entry in scopes[scope.rawValue].hoistedImports {
			imports.append((name: entry.name, package: ScopeID(entry.package), home: entry.home))
		}
		return imports
	}

	/// The routines an `import` in a scope took from the block of a
	/// package declared further out: the name of each with `&`, and the
	/// name the scope that declares the package keeps the routine under
	/// (``hoistedImports(in:)``).
	public func importAliases(in scope: ScopeID) -> [(name: String, source: String)] {
		scopes[scope.rawValue].importAliases
	}

	/// The methods an `import` statement made routines of: the name of
	/// each without `&`, and the class as the statement names it. Empty
	/// for any other statement.
	///
	/// - Parameter position: Where the name stands in the statement.
	public func methodsImported(at position: Int) -> [(name: String, type: Name)] {
		methodImports[position] ?? []
	}

	// The operator a method stands for once it is imported as a routine:
	// the operator of the language under that name, with the mark that
	// the program has a routine for it, or else one that binds the way
	// its category does when nothing says otherwise.
	func operatorOfMethod(named name: String) -> OperatorEntry? {
		guard let parts = OperatorEntry.parts(ofRoutineNamed: name) else {
			return nil
		}
		if var standard = OperatorTable.standard.entry(parts.category, parts.symbol) {
			standard.isDeclaredInProgram = true
			return standard
		}
		return OperatorEntry.declared(routineNamed: name)
	}

	// `import` of a package or a class the unit itself declares: what its
	// block exports becomes routines of the current scope, and the
	// operators among them go to the parser.
	//
	// A routine of a package block lives in the frame of the scope the
	// block stands in, so only that scope can take it over; the generator
	// gives both names one register. A method of a class is found on the
	// class when the statement runs, wherever it stands.
	//
	// Returns false, having done nothing, when no scope around declares a
	// package or a class of the name.
	func importFromUnit(_ name: Name, tags: [String], at place: Place) throws -> Bool {
		var found: Int?
		var index = scopes.count - 1
		while index > 0 && found == nil {
			switch scopes[index].kind {
			case .package(let declared)?, .classBody(let declared)?:
				if declared.text == name.text {
					// Visible from here: declared in the current scope or
					// in one around it.
					var around = current
					while around >= 0 {
						if around == scopes[index].parent {
							found = index
							break
						}
						around = scopes[around].parent
					}
				}
			default:
				break
			}
			index -= 1
		}
		guard let package = found else {
			return false
		}
		let range = SourceRange(place.position, place.position)
		// A tag nothing of the package is exported under names nothing.
		var known: Set<String> = ["ALL", ExportTrait.defaultTag, "MANDATORY"]
		for exported in scopes[package].exportedRoutines {
			known.formUnion(exported.tags)
		}
		for exported in scopes[package].exportedTypes {
			known.formUnion(exported.tags)
		}
		for tag in tags where !known.contains(tag) {
			throw SyntaxError(
				.custom(
					typeName: "X::Import::NoSuchTag",
					fields: [SyntaxError.Field("source-package", .string(name.text)), SyntaxError.Field("tag", .string(tag))],
					message: "Error while importing from '\(name.text)': no such tag '\(tag)'"),
				at: place.position, in: place.source)
		}
		// The scope the package is declared in: this one, or one around
		// it.
		let home = scopes[package].parent
		if case .classBody? = scopes[package].kind {
			var methods: [(name: String, type: Name)] = []
			for method in scopes[package].exportedMethods where scopes[current].routines[method] == nil {
				scopes[current].routines[method] = .single
				scopes[current].variables.append(DeclaredVariable(name: "&" + method, scope: .my, range: range, role: .routine))
				methods.append((name: method, type: name))
				if let entry = operatorOfMethod(named: method) {
					lastImportedOperators.append(entry)
					addOperator(entry, to: current)
				}
			}
			methodImports[place.position] = methods
			// The routines the body declares for export come the way
			// those of any package do, below.
		}
		let wanted = tags.isEmpty ? [ExportTrait.defaultTag] : tags
		for exported in scopes[package].exportedRoutines {
			var chosen = wanted.contains("ALL") || exported.tags.contains("MANDATORY")
			for tag in wanted where exported.tags.contains(tag) {
				chosen = true
			}
			guard chosen else {
				continue
			}
			if scopes[current].routines[exported.name] != nil {
				// The same routine once more is the same import twice; a
				// routine a module gave the scope keeps the name, as it
				// always has. One the scope declares itself cannot share
				// its name with what the package brings.
				let hidden = CompilerEnvironment.hoistedImportName(exported.name, package: package)
				let isSameImport = scopes[current].localImports.contains { $0.name == exported.name && $0.package == package }
					|| scopes[current].importAliases.contains { $0.name == "&" + exported.name && $0.source == hidden }
				let isBrought = scopes[current].imports.contains { $0.name == exported.name }
					|| scopes[current].localImports.contains { $0.name == exported.name }
					|| scopes[current].importAliases.contains { $0.name == "&" + exported.name }
				if !isSameImport && !isBrought {
					throw redeclaration("Redeclaration of symbol '&\(exported.name)'.", symbol: "&" + exported.name, at: place.position)
				}
				continue
			}
			scopes[current].routines[exported.name] = .single
			scopes[current].variables.append(DeclaredVariable(name: "&" + exported.name, scope: .my, range: range, role: .routine))
			if home == current {
				scopes[current].localImports.append((name: exported.name, package: package))
			} else {
				// The package is declared further out, and so its routine
				// is made there, at the entry of that scope. That scope
				// keeps it under a name of its own for the blocks that
				// import it, and this block takes it from there: the
				// name as written stays a name of this block alone.
				let hidden = CompilerEnvironment.hoistedImportName(exported.name, package: package)
				if !scopes[home].hoistedImports.contains(where: { $0.home == hidden }) {
					scopes[home].hoistedImports.append((name: exported.name, package: package, home: hidden))
					scopes[home].variables.append(DeclaredVariable(name: hidden, scope: .my, range: range, role: .routine))
				}
				scopes[current].importAliases.append((name: "&" + exported.name, source: hidden))
				noteOuterUse(of: hidden, foundIn: home)
			}
			if let entry = scopes[package].operators.last(where: { $0.routineName == exported.name }) {
				lastImportedOperators.append(entry)
				addOperator(entry, to: current)
			}
		}
		// The types of the block that are declared `is export` under one
		// of the tags asked for: a class or a role says so by the time it
		// has been read, a subset or an enumeration where it is declared
		// (`typeExported`). The keys of an enumeration come with it, as
		// names without a sigil.
		var typeNames: [String] = []
		for exported in scopes[package].exportedTypes {
			var chosen = wanted.contains("ALL") || exported.tags.contains("MANDATORY")
			for tag in wanted where exported.tags.contains(tag) {
				chosen = true
			}
			if chosen {
				typeNames.append(exported.name)
				for key in scopes[package].exportedEnumKeys[exported.name] ?? []
				where indexOfVariable(key, in: current) == nil && !scopes[current].terms.contains(key) {
					scopes[current].terms.insert(key)
					scopes[current].localEnumKeys[key] = (package: package, type: exported.name)
				}
			}
		}
		for typeName in typeNames where !scopes[current].classNames.contains(typeName) {
			scopes[current].classNames.insert(typeName)
			scopes[current].localTypeImports[typeName] = package
		}
		return true
	}

	/// Notes that a subset or an enumeration just declared in the scope
	/// being read is declared `is export`: an `import` of the package the
	/// scope is the block of takes the type, and the keys of an
	/// enumeration with it.
	public func typeExported(_ name: Name, enumKeys: [String], export: ExportTrait) {
		let text = name.text
		if let index = scopes[current].exportedTypes.firstIndex(where: { $0.name == text }) {
			for tag in export.tags where !scopes[current].exportedTypes[index].tags.contains(tag) {
				scopes[current].exportedTypes[index].tags.append(tag)
			}
		} else {
			scopes[current].exportedTypes.append((name: text, tags: export.tags))
		}
		if !enumKeys.isEmpty {
			scopes[current].exportedEnumKeys[text] = enumKeys
		}
	}

	/// The enumeration a name without a sigil is a key of, when an
	/// `import` brought the key into a scope around from the block of a
	/// package of the same unit: the type of the enumeration. `nil` for
	/// any other name, and when a scope on the way declares the name.
	///
	/// - Parameters:
	///   - name: The name as written.
	///   - scope: The scope the name is used in.
	public func enumOfImportedKey(_ name: String, from scope: ScopeID) -> TypeID? {
		var next = scope.rawValue
		while next >= 0 && next < scopes.count {
			if let imported = scopes[next].localEnumKeys[name] {
				return scopes[imported.package].classes[imported.type]
			}
			if indexOfVariable(name, in: next) != nil {
				return nil
			}
			next = scopes[next].parent
		}
		return nil
	}

	// The type a scope knows under a name: one it declares, or one it
	// took from the block of a package of the same unit.
	func knownType(_ name: String, in scope: Int) -> TypeID? {
		if let type = scopes[scope].classes[name] {
			return type
		}
		if let package = scopes[scope].localTypeImports[name] {
			return scopes[package].classes[name]
		}
		return nil
	}

	/// Brings the routines earlier units left in the runtime into the
	/// scope of this unit: the named routines every unit declares in its
	/// outermost scope stay callable in the units compiled after it. Of
	/// several routines left under one name the latest counts, and a
	/// routine this unit declares under the name replaces it.
	///
	/// - Parameter module: The name the runtime keeps those routines
	///   under.
	func importSessionRoutines(from module: String) {
		guard let runtime else {
			return
		}
		// How an operator binds is left behind the routine of the operator,
		// as the number of its entry under the name of the routine with a
		// mark in front; the latest of a name is met first.
		var entries: [String: OperatorEntry] = [:]
		for export in runtime.pointee.exports(ofModule: module).reversed() where scopes[0].routines[export.name] == nil {
			if export.name.hasPrefix(CompilerEnvironment.operatorExportPrefix) {
				let name = String(export.name.dropFirst(CompilerEnvironment.operatorExportPrefix.count + 1))
				let number = runtime.pointee.heap.decont(export.routine)
				if entries[name] == nil, number.isInt, let entry = OperatorRegistry.shared.entry(numbered: Int(number.intValue)) {
					entries[name] = entry
				}
				continue
			}
			if let entry = entries[export.name] {
				// The routine the entry was left with, and no older one
				// of the name: the parser of this unit starts with the
				// operator, and so does a text compiled from the unit.
				entries[export.name] = nil
				sessionOperators.append(entry)
				addOperator(entry, to: 0)
			}
			scopes[0].routines[export.name] = .single
			scopes[0].variables.append(DeclaredVariable(
				name: "&" + export.name,
				scope: .my,
				range: SourceRange(0, 0),
				role: .routine
			))
			scopes[0].imports.append((name: export.name, routine: export.routine))
			sessionRoutines.insert(export.name)
		}
	}

	func indexOfVariable(_ name: String, in scope: Int) -> Int? {
		scopes[scope].variables.firstIndex { $0.name == name }
	}

	// Every scope from the current one up to, but not including, the scope
	// that declares the name has now committed to the outer meaning.
	func noteOuterUse(of name: String, foundIn declaring: Int) {
		var scope = current
		while scope >= 0 && scope != declaring {
			scopes[scope].outerUses.insert(name)
			scope = scopes[scope].parent
		}
	}

	func hasBuiltinRoutine(_ name: String) -> Bool {
		if let runtime {
			return runtime.pointee.findRoutine(name) != nil || coreRoutine(named: name) != nil
		}
		return routines.contains(name)
	}

	/// A routine the core prelude declared: one of the routines of the
	/// library that are written in the language. Every unit can call it
	/// by its name, like a built-in routine, unless the unit declares or
	/// imports a routine of that name itself.
	///
	/// - Parameter name: The name without `&`.
	/// - Returns: The routine, which the runtime keeps alive; `nil` when
	///   the core prelude has none of the name.
	public func coreRoutine(named name: String) -> Value? {
		runtime?.pointee.exportedRoutine(named: name, ofModule: Compiler.coreModule)
	}

	// MARK: The finished tables

	/// The scope of the unit itself, which the parser never opens.
	public var unitScope: ScopeID { ScopeID(0) }

	/// Number of scopes opened so far, the scope of the unit included.
	public var scopeCount: Int { scopes.count }

	/// The scope the parser is in right now.
	public var currentScope: ScopeID { ScopeID(current) }

	/// The scope that encloses a scope; `nil` for the scope of the unit.
	public func parent(of scope: ScopeID) -> ScopeID? {
		let parent = scopes[scope.rawValue].parent
		return parent < 0 ? nil : ScopeID(parent)
	}

	/// What opened a scope; `nil` for the scope of the unit.
	public func kind(of scope: ScopeID) -> ScopeKind? {
		scopes[scope.rawValue].kind
	}

	/// The variables declared with a dot after the sigil in the body of a
	/// class or a role (`my $.x`), each as the variable is named (`$x`),
	/// by the number of the scope of the body. The code generator fills
	/// it when it declares the types of a unit, and asks it where a
	/// method names `$!x`: without an attribute of that name the variable
	/// is meant.
	private var classVariableNames: [Int: Set<String>] = [:]

	/// Whether any body of the unit declares such a variable: nearly none
	/// does, and nothing more is asked then.
	public var hasClassVariables: Bool { !classVariableNames.isEmpty }

	/// Remembers the variables a body declares with a dot.
	public func noteClassVariables(_ names: [String], in scope: ScopeID) {
		guard !names.isEmpty else {
			return
		}
		classVariableNames[scope.rawValue, default: []].formUnion(names)
	}

	/// Tells whether a name is that of a variable the nearest body of a
	/// class or a role around a scope declares with a dot.
	public func isClassVariable(_ name: String, from scope: ScopeID) -> Bool {
		var walked: ScopeID? = scope
		while let inner = walked, inner.rawValue >= 0, inner.rawValue < scopes.count {
			if let names = classVariableNames[inner.rawValue] {
				return names.contains(name)
			}
			switch scopes[inner.rawValue].kind {
			case .some(.classBody), .some(.roleBody):
				return false
			default:
				break
			}
			walked = parent(of: inner)
		}
		return false
	}

	/// The names a scope declares itself, in source order: variables,
	/// parameters, and routines under `&` and their name. A name declared
	/// by several `multi` routines is listed once.
	public func declarations(in scope: ScopeID) -> [DeclaredVariable] {
		scopes[scope.rawValue].variables
	}

	/// The types a scope knows under a name of its own, by name: the
	/// classes it declares and the types it imported, each with the type
	/// the runtime gave it. A type the runtime has not been told about yet
	/// is left out.
	public func typesKnown(in scope: ScopeID) -> [(name: String, type: TypeID)] {
		var known: [(name: String, type: TypeID)] = []
		let record = scopes[scope.rawValue]
		for name in (Array(record.classes.keys) + Array(record.localTypeImports.keys)).sorted() {
			if let type = knownType(name, in: scope.rawValue), !known.contains(where: { $0.name == name }) {
				known.append((name: name, type: type))
			}
		}
		return known
	}

	/// Declares `%_` in the scope of the method around the blocks being
	/// read: a parameter of the method like one a use outside of the
	/// blocks declares.
	public func methodPlaceholderUsed(_ variable: Variable) {
		var index = current
		while index >= 0 {
			if case .method? = scopes[index].kind {
				if indexOfVariable(variable.text, in: index) == nil {
					scopes[index].variables.append(
						DeclaredVariable(name: variable.text, scope: .my, range: variable.range, role: .parameter))
				}
				return
			}
			index = scopes[index].parent
		}
	}

	/// Remembers, in the scope being read, that a constant just declared
	/// there has a value written out as a literal.
	public func constantDeclared(_ name: String, as literal: ConstantLiteral) {
		scopes[current].constantLiterals[name] = literal
	}

	/// Remembers, in the scope being read, that a constant just declared
	/// there is another name of a type.
	public func constantDeclared(_ name: String, asType type: Name) {
		scopes[current].constantTypes[name] = type
	}

	/// The type a constant stands for, seen from the scope being read.
	public func typeNamed(byConstant name: String) -> Name? {
		typeNamed(byConstant: name, from: ScopeID(current))
	}

	/// The type a constant of a name was declared as (`constant C = Date`),
	/// seen from a scope: that of the nearest declaration of the name
	/// around, when that declaration is such a constant. A class of the
	/// name on the way hides the constant.
	///
	/// - Parameters:
	///   - name: The bare name.
	///   - scope: The scope the name is used in.
	/// - Returns: The name of the type as the declaration wrote it.
	public func typeNamed(byConstant name: String, from scope: ScopeID) -> Name? {
		var next = scope.rawValue
		while next >= 0 && next < scopes.count {
			if let type = scopes[next].constantTypes[name] {
				return type
			}
			if scopes[next].classNames.contains(name) {
				return nil
			}
			next = scopes[next].parent
		}
		return nil
	}

	/// The text an expression in the name of an operator stands for.
	///
	/// What is written out, or made of constants declared with a text,
	/// is read off the expression. Anything else is computed now, the way
	/// the code of a `BEGIN` is; only a text, or a list of texts, counts.
	///
	/// - Returns: The text, the texts of a list with one space between
	///   them; `nil` for a value that is no text, and from an environment
	///   that has no runtime to compute in.
	public func compileTimeText(of expression: Expr, range: SourceRange) throws -> String? {
		if let written = writtenText(of: expression) {
			return written
		}
		guard let runtime else {
			return nil
		}
		if namesUncomputedConstant(expression) {
			// A constant of this unit whose value is not written out
			// gets it when the unit runs: computing the name now would
			// read the constant before that, as a value never set.
			return nil
		}
		let prefix = StatementPrefix(
			keyword: .begin,
			body: .statement(Statement(kind: .expression(expression), range: range)),
			keywordRange: range
		)
		guard let id = try evaluateAtCompileTime(prefix, range: range), let value = compileTimeValue(id) else {
			return nil
		}
		return CompilerEnvironment.text(ofComputed: value, &runtime.pointee)
	}

	// The text of an expression that is made of texts written out and of
	// constants declared with one; nil for any other expression.
	func writtenText(of expression: Expr) -> String? {
		switch expression.kind {
		case .string(let text):
			return text
		case .variable(let variable):
			return constantText(named: variable.text)
		case .termName(let name):
			return constantText(named: name.text)
		case .term(let name):
			return constantText(named: name)
		case .interpolated(let segments):
			var text = ""
			for segment in segments {
				switch segment {
				case .literal(let literal):
					text += literal
				case .expression(let inner):
					guard let part = writtenText(of: inner) else {
						return nil
					}
					text += part
				case .block(let block):
					guard let part = writtenText(ofStatements: block.statements) else {
						return nil
					}
					text += part
				}
			}
			return text
		case .parentheses(let statements):
			return writtenText(ofStatements: statements)
		default:
			return nil
		}
	}

	// Tells whether an expression in the name of an operator is, or
	// interpolates, a constant or a name without a sigil that this unit
	// declares with a value that is computed when the unit runs. The
	// expression is looked at the way `writtenText` looks at it.
	func namesUncomputedConstant(_ expression: Expr) -> Bool {
		switch expression.kind {
		case .variable(let variable):
			return isUncomputedConstant(variable.text)
		case .termName(let name):
			return isUncomputedConstant(name.text)
		case .term(let name):
			return isUncomputedConstant(name)
		case .interpolated(let segments):
			for segment in segments {
				switch segment {
				case .literal:
					break
				case .expression(let inner):
					if namesUncomputedConstant(inner) {
						return true
					}
				case .block(let block):
					if block.statements.count == 1, case .expression(let inner) = block.statements[0].kind, namesUncomputedConstant(inner) {
						return true
					}
				}
			}
			return false
		case .parentheses(let statements):
			guard statements.count == 1, case .expression(let inner) = statements[0].kind else {
				return false
			}
			return namesUncomputedConstant(inner)
		default:
			return false
		}
	}

	// Tells whether the nearest declaration of a name, in the scopes of
	// this unit, is a constant or a name without a sigil whose value is
	// not known from its declaration. A name the unit imported has its
	// value already.
	func isUncomputedConstant(_ name: String) -> Bool {
		var next = current
		while next >= 0 && next < scopes.count && next != contextScope {
			if scopes[next].constantLiterals[name] != nil {
				return false
			}
			if let index = indexOfVariable(name, in: next) {
				let isConstant = constantVariableNames.contains(name) || scopes[next].variables[index].role == .term
				return isConstant && scopes[next].importedValues[name] == nil
			}
			next = scopes[next].parent
		}
		return false
	}

	func writtenText(ofStatements statements: [Statement]) -> String? {
		guard statements.count == 1, case .expression(let expression) = statements[0].kind else {
			return nil
		}
		return writtenText(of: expression)
	}

	func constantText(named name: String) -> String? {
		guard let literal = constantLiteral(named: name, from: ScopeID(current)), literal.kind == .string else {
			return nil
		}
		return literal.shown
	}

	// The text of a value computed for the name of an operator: a text
	// itself, or a list of nothing but texts.
	static func text(ofComputed value: Value, _ runtime: inout Runtime) -> String? {
		let content = runtime.heap.decont(value)
		if runtime.heap.isStr(content) {
			return runtime.heap.string(of: content)
		}
		guard runtime.heap.isList(content), !runtime.isLazyList(content) else {
			return nil
		}
		var words: [String] = []
		var index = 0
		while index < runtime.heap.listCount(content.ref) {
			let element = runtime.heap.decont(runtime.heap.listSlot(content.ref, Int64(index)))
			guard runtime.heap.isStr(element) else {
				return nil
			}
			words.append(runtime.heap.string(of: element))
			index += 1
		}
		return words.isEmpty ? nil : words.joined(separator: " ")
	}

	/// The literal a constant of a name was declared with, seen from a
	/// scope: that of the nearest declaration of the name around, when
	/// that declaration is such a constant. Any other declaration of the
	/// name on the way hides the constant.
	///
	/// - Parameters:
	///   - name: The name as written, a variable with its sigil.
	///   - scope: The scope the name is used in.
	public func constantLiteral(named name: String, from scope: ScopeID) -> ConstantLiteral? {
		var next = scope.rawValue
		while next >= 0 && next < scopes.count {
			if let literal = scopes[next].constantLiterals[name] {
				return literal
			}
			if indexOfVariable(name, in: next) != nil || scopes[next].terms.contains(name) || scopes[next].classNames.contains(name) {
				return nil
			}
			next = scopes[next].parent
		}
		return nil
	}

	/// The type parameters declared in a scope (`::T`), by name, in the
	/// order of the names: types the code finds out when it runs.
	public func typeCaptures(in scope: ScopeID) -> [String] {
		guard scope.rawValue >= 0, scope.rawValue < scopes.count else {
			return []
		}
		return scopes[scope.rawValue].typeCaptures.sorted()
	}

	/// The routines a `use` statement brought into a scope: the name of
	/// each without `&`, and the routine itself, a closure or a dispatcher
	/// the runtime keeps alive. Each is also among the declarations of the
	/// scope, under `&` and its name.
	public func importedRoutines(in scope: ScopeID) -> [(name: String, routine: Value)] {
		scopes[scope.rawValue].imports
	}

	/// How a routine a scope declares itself was declared: alone under its
	/// name, or as `multi` candidates. `nil` when the scope declares no
	/// routine of the name.
	public func routineMultiplicity(named name: String, in scope: ScopeID) -> RoutineMultiplicity? {
		scopes[scope.rawValue].routines[name]
	}

	/// What kind of declaration a name means when it is used in a scope:
	/// the role of the nearest declaration of the name, from the scope
	/// outwards. `nil` when no scope declares the name.
	///
	/// - Parameters:
	///   - name: The name with its sigil.
	///   - scope: The scope the name is used in.
	public func role(of name: String, from scope: ScopeID) -> DeclaredVariable.Role? {
		var next = scope.rawValue
		while next >= 0 {
			if let index = indexOfVariable(name, in: next) {
				return scopes[next].variables[index].role
			}
			next = scopes[next].parent
		}
		return nil
	}

	/// The scope whose declaration a name means when it is used in a scope:
	/// the nearest one, from the scope outwards, that declares the name.
	/// `nil` when no scope does.
	///
	/// - Parameters:
	///   - name: The name with its sigil; a routine is `&` and its name.
	///   - scope: The scope the name is used in.
	public func declaringScope(of name: String, from scope: ScopeID) -> ScopeID? {
		var next = scope.rawValue
		while next >= 0 {
			if indexOfVariable(name, in: next) != nil {
				return ScopeID(next)
			}
			next = scopes[next].parent
		}
		return nil
	}

	/// Tells whether a scope, or a scope nested in it, uses a name declared
	/// further out.
	///
	/// - Parameters:
	///   - name: The name with its sigil.
	///   - scope: The scope.
	public func usesOuter(_ name: String, in scope: ScopeID) -> Bool {
		scopes[scope.rawValue].outerUses.contains(name)
	}

	/// The type a bare name stands for, if it is a type.
	public func typeID(named name: String) -> TypeID? {
		let type: TypeID?
		if let runtime {
			type = runtime.pointee.findType(named: name)
		} else {
			type = types[name]
		}
		// The type of the runtime's own data cells has a name, but not one
		// a program can use.
		return type == .storage ? nil : type
	}

	/// The packages around a scope as the prefix of the names of their
	/// variables: `A::B::`, or nothing outside of any package, where a
	/// variable belongs to `GLOBAL`.
	public func packagePrefix(of scope: ScopeID) -> String {
		var names: [String] = []
		var next = scope.rawValue
		while next >= 0 {
			switch scopes[next].kind {
			case .package(let name)?, .classBody(let name)?, .roleBody(let name)?:
				names.insert(name.text, at: 0)
			default:
				break
			}
			if next == 0, let unitPackage {
				// The scope of the unit is the scope of this package.
				names.insert(unitPackage.text, at: 0)
			}
			next = scopes[next].parent
		}
		var prefix = ""
		for name in names {
			prefix += name + "::"
		}
		return prefix
	}

	/// The prefix of the names in a package that is named, where the name
	/// is used, by the last part of its full name: a package declared in
	/// the scope the name is used in or in a scope around that one.
	/// Inside `package A { package B { … } }` the name `B` means `A::B`.
	///
	/// - Parameters:
	///   - name: The name as written, one word.
	///   - scope: The scope the name is used in.
	/// - Returns: The prefix, `A::B::`; nil when no such package is
	///   declared, and the name is a full one.
	public func packagePrefix(ofPackageNamed name: String, from scope: ScopeID) -> String? {
		var next = scope.rawValue
		while next >= 0 {
			if let candidate = packageBlocks(named: name, in: next).first {
				return packagePrefix(of: ScopeID(candidate))
			}
			next = scopes[next].parent
		}
		return nil
	}

	/// The package the first parts of a name mean where the name is used:
	/// the longest run of them, short of the last part, that a package
	/// declared in the scope or around it is written with. Inside
	/// `package P { package A::B { … } }` the name `A::B::f` starts with
	/// the package `P::A::B`.
	///
	/// - Parameters:
	///   - parts: The parts of the name as written; the last one is what
	///     the package is asked for.
	///   - scope: The scope the name is used in.
	/// - Returns: The prefix of the names in that package (`P::A::B::`)
	///   and how many parts name it; nil when no such package is
	///   declared.
	public func packagePrefix(ofPackageLeading parts: [String], from scope: ScopeID) -> (prefix: String, count: Int)? {
		var count = parts.count - 1
		while count >= 1 {
			if let prefix = packagePrefix(ofPackageNamed: parts[..<count].joined(separator: "::"), from: scope) {
				return (prefix: prefix, count: count)
			}
			count -= 1
		}
		return nil
	}

	// The blocks of packages, classes and roles declared under a name
	// that stand directly in a scope, in the order they were opened.
	//
	// The scopes opened since the last question are put into the table
	// first. What a scope is the block of and where it stands never
	// changes, so each scope is looked at once, however many names are
	// asked about.
	func packageBlocks(named name: String, in scope: Int) -> [Int] {
		while indexedScopeCount < scopes.count {
			let candidate = indexedScopeCount
			switch scopes[candidate].kind {
			case .package(let declared)?, .classBody(let declared)?, .roleBody(let declared)?:
				let key = PackageBlockKey(parent: scopes[candidate].parent, name: declared.text)
				packageBlockScopes[key, default: []].append(candidate)
			default:
				break
			}
			indexedScopeCount += 1
		}
		return packageBlockScopes[PackageBlockKey(parent: scope, name: name)] ?? []
	}

	// MARK: Classes

	/// Records the type the runtime gave a class a scope declares.
	///
	/// - Parameters:
	///   - type: The type.
	///   - name: The name of the class as written in its declaration.
	///   - scope: The scope the declaration stands in.
	public func setClass(_ type: TypeID, named name: String, in scope: ScopeID) {
		scopes[scope.rawValue].classes[name] = type
		scopes[scope.rawValue].classNames.insert(name)
	}

	/// The scope a type was declared in, by where its name stands in the
	/// declaration; `nil` when no type was declared there.
	public func scope(ofTypeDeclaredAt position: Int) -> ScopeID? {
		typeDeclarationScopes[position].map { ScopeID($0) }
	}

	/// The type of the class a name means when it is used in a scope: that
	/// of the nearest scope, from the scope outwards, that declares a class
	/// of the name. `nil` when no scope does, and for a class the runtime
	/// has not been told about yet.
	public func declaredClass(named name: String, from scope: ScopeID) -> TypeID? {
		var next = scope.rawValue
		while next >= 0 {
			if scopes[next].classNames.contains(name) {
				return knownType(name, in: next)
			}
			if let home = scopes[next].blockTypes[name] {
				return scopes[home].classes[name]
			}
			next = scopes[next].parent
		}
		if let home = packageTypeScopes[name] {
			return scopes[home].classes[name]
		}
		if name.contains("::"), let found = homeOfQualifiedType(CompilerEnvironment.nameParts(name), from: scope.rawValue) {
			return knownType(found.name, in: found.scope)
		}
		return nil
	}

	// A name cut at every `::`.
	static func nameParts(_ text: String) -> [String] {
		var parts: [String] = []
		var part = String.UnicodeScalarView()
		let scalars = Array(text.unicodeScalars)
		var index = 0
		while index < scalars.count {
			if scalars[index] == ":" && index + 1 < scalars.count && scalars[index + 1] == ":" {
				parts.append(String(part))
				part = String.UnicodeScalarView()
				index += 2
				continue
			}
			part.append(scalars[index])
			index += 1
		}
		parts.append(String(part))
		return parts
	}

	// The scope that declares a type named with the packages around it
	// (`A::B`), and the name the type has there, when the type is one of
	// the unit: the first parts name a package, a class or a role whose
	// block stands in the scope the name is used in or in one around it,
	// the following parts blocks nested in that one, and the rest a type
	// declared there. A type declared with `my` is known by its own name
	// only.
	func homeOfQualifiedType(_ parts: [String], from scope: Int) -> (scope: Int, name: String)? {
		guard parts.count > 1 else {
			return nil
		}
		var next = scope
		while next >= 0 {
			if let found = qualifiedType(parts[...], in: next, isStart: true) {
				return found
			}
			next = scopes[next].parent
		}
		return nil
	}

	// One step of `homeOfQualifiedType`: the parts are looked for among
	// the blocks that stand directly in a scope. A name of a block may
	// itself be written with several parts (`class A::B { … }`), so every
	// length of a first part is tried, the shortest first.
	func qualifiedType(_ parts: ArraySlice<String>, in scope: Int, isStart: Bool) -> (scope: Int, name: String)? {
		guard parts.count > 1 else {
			return nil
		}
		if !isStart {
			// What is left may be the name of a type as it was declared.
			let rest = parts.joined(separator: "::")
			if scopes[scope].classNames.contains(rest), !scopes[scope].lexicalTypeNames.contains(rest),
				!scopes[scope].typeCaptures.contains(rest)
			{
				return (scope: scope, name: rest)
			}
		}
		var length = 1
		while length < parts.count {
			let head = parts[parts.startIndex..<(parts.startIndex + length)].joined(separator: "::")
			let tail = parts[(parts.startIndex + length)...]
			var homes: [Int] = []
			if scope == 0, isStart, let unitPackage, unitPackage.text == head {
				// The scope of the unit is the block of this package.
				homes.append(0)
			}
			homes.append(contentsOf: packageBlocks(named: head, in: scope))
			for home in homes {
				if tail.count == 1 {
					let last = tail[tail.startIndex]
					if scopes[home].classNames.contains(last), !scopes[home].lexicalTypeNames.contains(last),
						!scopes[home].typeCaptures.contains(last)
					{
						return (scope: home, name: last)
					}
					if let block = scopes[home].blockTypes[last] {
						return (scope: block, name: last)
					}
				} else if let found = qualifiedType(tail, in: home, isStart: false) {
					return found
				}
			}
			length += 1
		}
		return nil
	}

	// What a name starts with when it says that it belongs to the
	// outermost package, whatever package it is written in.
	static let globalPrefix = "GLOBAL::"

	// The scope of the block of the package, class or role nearest around
	// a scope, the scope itself included; nil outside of all of them.
	func packageScope(around scope: Int) -> Int? {
		var next = scope
		while next >= 0 {
			switch scopes[next].kind {
			case .package?, .classBody?, .roleBody?:
				return next
			default:
				break
			}
			next = scopes[next].parent
		}
		return nil
	}

	/// The full name of the package a name means where it is used, when the
	/// unit has made the name that of a package in front of that place: a
	/// class or a role declared under a longer name that starts with it
	/// (`class A::B { }` makes `A` a package), or the block of a package.
	/// The name is tried inside every package around the use, the nearest
	/// first, and at last as it is written.
	///
	/// - Parameters:
	///   - name: The name as written, of one part or more.
	///   - position: Where the name is used.
	///   - scope: The scope the name is used in.
	/// - Returns: The name with the packages around it; `nil` when nothing
	///   of the unit has made it a package by then.
	public func packageName(_ name: String, usedAt position: Int, from scope: ScopeID) -> String? {
		guard !packagePlaces.isEmpty else {
			return nil
		}
		var prefixes: [String] = []
		var next = scope.rawValue
		while next >= 0 {
			switch scopes[next].kind {
			case .package?, .classBody?, .roleBody?:
				prefixes.append(packagePrefix(of: ScopeID(next)))
			default:
				break
			}
			next = scopes[next].parent
		}
		if let unitPackage {
			prefixes.append(unitPackage.text + "::")
		}
		prefixes.append("")
		indexPackagePlaces()
		for prefix in prefixes {
			let full = prefix + name
			if let first = firstPackagePlaces[full], first < position {
				return full
			}
		}
		return nil
	}

	// Brings the tables kept beside `packagePlaces` up to date with the
	// places added since they were last asked.
	func indexPackagePlaces() {
		while indexedPlaceCount < packagePlaces.count {
			let place = packagePlaces[indexedPlaceCount]
			indexedPlaceCount += 1
			let packages = CompilerEnvironment.packagesNamed(by: place.name)
			for package in packages {
				if let earlier = firstPackagePlaces[package], earlier <= place.position {
					continue
				}
				firstPackagePlaces[package] = place.position
			}
			guard !place.isLexical else {
				continue
			}
			globalPackageNames.insert(place.name)
			globalPackageNames.formUnion(packages)
			if place.name.hasPrefix(CompilerEnvironment.globalPrefix) {
				// The outermost package knows the name without the prefix
				// that says so.
				let rest = String(place.name.dropFirst(CompilerEnvironment.globalPrefix.count))
				globalPackageNames.insert(rest)
				globalPackageNames.formUnion(CompilerEnvironment.packagesNamed(by: rest))
			}
		}
	}

	// The names of the packages a full name makes: whatever stands in
	// front of a `::` in it (`A` and `A::B` for `A::B::C`).
	static func packagesNamed(by name: String) -> [String] {
		var found: [String] = []
		let bytes = name.utf8
		let colon = UInt8(ascii: ":")
		var index = bytes.startIndex
		while index != bytes.endIndex {
			let next = bytes.index(after: index)
			if bytes[index] == colon, next != bytes.endIndex, bytes[next] == colon {
				found.append(String(name[..<index]))
			}
			index = next
		}
		return found
	}

	/// Tells whether the outermost package of the unit holds a name without
	/// a sigil: a class or a role declared under it without `my`, or a
	/// package such a declaration or the block of a package made.
	///
	/// - Parameter name: The full name, as the outermost package knows it.
	public func globalPackageHolds(_ name: String) -> Bool {
		indexPackagePlaces()
		return globalPackageNames.contains(name)
	}

	/// Tells whether a name is declared, with `my`, as a type in one of
	/// the scopes around a place: such a type belongs to no package.
	public func isLexicalType(named name: String, from scope: ScopeID) -> Bool {
		var next = scope.rawValue
		while next >= 0 {
			if scopes[next].classNames.contains(name) {
				return scopes[next].lexicalTypeNames.contains(name)
			}
			next = scopes[next].parent
		}
		return false
	}

	/// Tells whether a name used in a scope stands for a type parameter of
	/// a role: a type that is known only when the body of the role runs.
	public func isTypeCapture(named name: String, from scope: ScopeID) -> Bool {
		var next = scope.rawValue
		while next >= 0 {
			if scopes[next].classNames.contains(name) {
				return scopes[next].typeCaptures.contains(name)
			}
			next = scopes[next].parent
		}
		return false
	}

	/// The package, class or role whose block is the nearest one around a
	/// scope: its name and what it is. `nil` outside of all of them.
	public func nearestPackage(from scope: ScopeID) -> ScopeKind? {
		var next = scope.rawValue
		while next >= 0 {
			switch scopes[next].kind {
			case .package?, .classBody?, .roleBody?:
				return scopes[next].kind
			default:
				break
			}
			if next == 0, let unitPackage {
				return .package(unitPackage)
			}
			next = scopes[next].parent
		}
		return nil
	}

	/// What the nearest module around a place is known by.
	public enum EnclosingModule {
		/// A module declared with a block, or the module of the code that
		/// had the unit compiled: the type that stands for it.
		case type(TypeID)
		/// The module the scope of the unit became with `unit module`:
		/// its full name.
		case unit(Name)
	}

	/// Tells the environment that the block of a package is that of a
	/// module, and which type stands for the module.
	///
	/// - Parameters:
	///   - type: The type that stands for the module as a value.
	///   - scope: The scope of the block.
	public func noteModule(_ type: TypeID, body scope: ScopeID) {
		moduleBodies[scope.rawValue] = type
	}

	/// Tells whether a package declaration is met for the first time, by
	/// where its name stands, and remembers it: the code generator comes
	/// by one declaration several times, and what is checked once per
	/// declaration is checked the first time.
	public func meetsPackageDeclaration(at position: Int) -> Bool {
		metPackageDeclarations.insert(position).inserted
	}

	/// Remembers that the unit declares a module under a full name.
	public func noteDeclaredModule(named name: String) {
		declaredModuleNames.insert(name)
	}

	/// Whether the unit has declared a module under a full name so far.
	public func declaresModule(named name: String) -> Bool {
		declaredModuleNames.contains(name)
	}

	/// The module whose block is the nearest one around a scope, with
	/// every class, role and plain package in between left out; failing
	/// that, the module of the code that had the unit compiled. `nil`
	/// outside of every module.
	public func nearestModule(from scope: ScopeID) -> EnclosingModule? {
		var next = scope.rawValue
		while next >= 0 && next != contextScope {
			if let type = moduleBodies[next] {
				return .type(type)
			}
			if next == 0, let unitPackage, unitPackageIsModule {
				return .unit(unitPackage)
			}
			next = scopes[next].parent
		}
		if let type = contextModule {
			return .type(type)
		}
		return nil
	}

	// The name the context of a place in a module carries the type of
	// that module under.
	static let contextModuleTypeName = "current module"

	/// The module the unit is compiled inside of, when it is a text
	/// compiled by code that stands in a module. `nil` for any other
	/// unit.
	public var contextModule: TypeID? {
		guard let contextScope, let runtime, let named = scopes[contextScope].compileTimeStorage[CompilerEnvironment.contextModuleTypeName]
		else {
			return nil
		}
		let object = runtime.pointee.heap.decont(named)
		return object.isObject ? runtime.pointee.heap.typeID(of: object) : nil
	}

	/// Whether the text stands in a module it does not show: the code
	/// that had it compiled stands in one.
	public func standsInModule() -> Bool {
		contextModule != nil
	}

	// MARK: Labels

	/// The scope whose label a name means when it is used in a scope: the
	/// nearest one, from the scope outwards, that declares a label of the
	/// name in front of the place of use. `nil` when no scope does.
	///
	/// - Parameters:
	///   - name: The name of the label.
	///   - scope: The scope the name is used in.
	///   - position: Where the name is used. A label declared further down
	///     is not the one meant: when the name was read, it did not exist.
	public func labelScope(of name: String, from scope: ScopeID, before position: Int) -> ScopeID? {
		var next = scope.rawValue
		while next >= 0 {
			if scopes[next].labels.contains(where: { $0.name == name && $0.range.lowerBound < position }) {
				return ScopeID(next)
			}
			next = scopes[next].parent
		}
		return nil
	}

	/// The label of a name a scope declares itself; `nil` when it declares
	/// none.
	public func label(named name: String, in scope: ScopeID) -> StatementLabel? {
		scopes[scope.rawValue].labels.first { $0.name == name }
	}

	// MARK: What ran while the unit was read

	/// The value a `BEGIN` construct gave when it ran; `nil` for an
	/// identifier this environment did not hand out.
	public func compileTimeValue(_ id: CompileTimeValueID) -> Value? {
		guard id.rawValue >= 0, id.rawValue < compileTimeValues.count else {
			return nil
		}
		return compileTimeValues[id.rawValue]
	}

	/// What a name stands for in code that runs while the unit is being
	/// read, when the name is declared by the program around that code.
	///
	/// The variables of the program do not exist yet: their scopes are
	/// entered when the program runs. A variable such code names gets
	/// storage of its own for the time being: a container by its sigil,
	/// in which nothing has been stored. The code generated for the
	/// scope later starts the variable out with what was left in it; see
	/// ``preparedStorage(of:in:)``. A variable declared with `our` is the
	/// package variable itself. A routine is one a `use` brought in; the
	/// routines the program declares have no code yet.
	///
	/// - Parameters:
	///   - name: The name with its sigil; a routine is `&` and its name.
	///   - scope: The scope the code stands in.
	///
	/// The storage has to have been made before: the generator of such
	/// code asks while it has the runtime to itself, so nothing can be
	/// made here. It makes the storage of every name its code uses first,
	/// with ``prepareCompileTimeStorage(of:from:_:)``.
	///
	/// - Returns: The container or the routine; `nil` when no scope
	///   declares the name, for a routine of the program, and for a
	///   variable no storage was made for.
	public func compileTimeStorage(of name: String, from scope: ScopeID) -> Value? {
		var next = scope.rawValue
		while next >= 0 {
			guard let index = indexOfVariable(name, in: next) else {
				next = scopes[next].parent
				continue
			}
			if scopes[next].variables[index].role == .routine {
				let bare = String(name.dropFirst())
				return scopes[next].imports.first(where: { $0.name == bare })?.routine
			}
			// What a `use` brought in exists already, kept by its module.
			return scopes[next].compileTimeStorage[name] ?? scopes[next].importedValues[name]
		}
		return nil
	}

	/// Makes the storage of a variable for code that runs while the unit
	/// is being read, unless it exists already or the name is not a
	/// variable any scope around that code declares.
	///
	/// - Parameters:
	///   - name: The name with its sigil.
	///   - scope: The scope the code stands in.
	///   - runtime: The runtime the unit is compiled for, handed over by
	///     whoever holds it at the moment.
	public func prepareCompileTimeStorage(of name: String, from scope: ScopeID, _ runtime: inout Runtime) {
		var next = scope.rawValue
		while next >= 0 {
			guard let index = indexOfVariable(name, in: next) else {
				next = scopes[next].parent
				continue
			}
			let declared = scopes[next].variables[index]
			if declared.role == .routine || scopes[next].compileTimeStorage[name] != nil || scopes[next].importedValues[name] != nil {
				return
			}
			if declared.role == .variable && declared.scope == .our {
				// The package keeps the variable alive.
				let key = String(name.prefix(1)) + packagePrefix(of: ScopeID(next)) + String(name.dropFirst())
				scopes[next].compileTimeStorage[name] = runtime.globalVariable(key)
				return
			}
			let storage: Value
			if name.hasPrefix("@") {
				storage = runtime.makeArray()
			} else if name.hasPrefix("%") {
				storage = runtime.makeHash()
			} else if name == "$!" || name == "$/" {
				// These hold `Nil` until something is stored.
				let descriptor = runtime.makeDescriptor(constraint: .mu, defaultValue: runtime.nilValue, name: name)
				storage = runtime.makeScalar(descriptor: descriptor)
			} else if name.hasPrefix("$") || name.hasPrefix("&") {
				// A variable with `&` holds code the way one with `$` holds
				// any value: in a container. A routine went another way
				// above.
				storage = runtime.makeScalar(descriptor: runtime.core.defaultDescriptor)
			} else {
				return
			}
			compileTimeRoots.append(runtime.heap.addPermanentRoot(storage))
			scopes[next].compileTimeStorage[name] = storage
			return
		}
	}

	/// The storage a variable of a scope was given for code that ran while
	/// the unit was read; `nil` for a variable no such code named.
	///
	/// - Parameters:
	///   - name: The name with its sigil.
	///   - scope: The scope that declares the variable.
	public func preparedStorage(of name: String, in scope: ScopeID) -> Value? {
		scopes[scope.rawValue].compileTimeStorage[name]
	}

	/// Gives up what this environment kept alive for the compilation: the
	/// values of `BEGIN` constructs and the storage made for them. The
	/// compilation driver calls it when the unit has compiled or failed;
	/// what the code of the unit uses, it holds itself by then.
	public func releaseCompileTimeRoots() {
		guard let runtime else {
			return
		}
		for root in compileTimeRoots {
			runtime.pointee.heap.removePermanentRoot(root)
		}
		compileTimeRoots = []
		compileTimeValues = []
		pendingChecks = []
		classBegins = []
		compileTimeEndPhasers = []
		compileTimeRoutines = [:]
		completedRoutines = [:]
		stubRoutines = [:]
		var index = 0
		while index < scopes.count {
			scopes[index].compileTimeStorage = [:]
			index += 1
		}
	}
}
