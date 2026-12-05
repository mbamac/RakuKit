// The compiler's side of the parser: lexical scopes, declarations and the
// meaning of bare names.

import RakuKitCore
import RakuKitSyntax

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
	}

	/// The name with its sigil, as it is looked up: `$x`, `@a`, `&f`.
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
		// The names among `classNames` that roles were declared under: a
		// second declaration of such a name is one more candidate of the
		// role, not a clash.
		var roleNames: Set<String> = []
		// The names among `classNames` that stand for a type known only
		// when the code runs: the type parameters of a role.
		var typeCaptures: Set<String> = []
		// True when the scope has said that texts may be compiled while
		// the program runs; see `allowsEval(from:)`.
		var allowsEval = false
		// True when that consent reaches the texts compiled from the
		// scope; see `handsEvalConsentOn(from:)`.
		var handsEvalConsentOn = false
	}

	let source: Source
	let types: [String: TypeID]
	let routines: Set<String>
	// The runtime the unit is compiled for, while it is being compiled;
	// nil for an environment that answers from lists.
	let runtime: UnsafeMutablePointer<Runtime>?
	// Where the sources of modules come from; nil when there are none.
	let modules: ModuleProvider?
	var scopes: [ScopeRecord]
	var current = 0
	// The scope around the scope of the unit, when the unit is a text
	// compiled while a program runs: what the code that had it compiled
	// can see. See `adoptContext`.
	var contextScope: Int?
	// The routines of the unit scope that earlier units of the same
	// runtime left behind, by name, until this unit declares its own.
	var sessionRoutines: Set<String> = []
	// The values `BEGIN` constructs gave, in the order they ran, each
	// kept alive by a permanent root. A `CompileTimeValueID` is an index
	// here. The values are kept as they are, next to their roots, because
	// the generator asks for them while it has the runtime to itself.
	var compileTimeValues: [Value] = []
	// Every permanent root slot this environment took, until the
	// compilation is over.
	var compileTimeRoots: [RootIndex] = []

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
		modules = nil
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
	public init(source: Source, liveRuntime runtime: UnsafeMutablePointer<Runtime>, modules: ModuleProvider? = nil) {
		self.source = source
		types = [:]
		routines = []
		self.runtime = runtime
		self.modules = modules
		scopes = [ScopeRecord(parent: -1, kind: nil, variables: [], routines: [:], outerUses: [])]
	}

	// MARK: The parser's questions

	/// Opens a scope nested in the current one.
	public func enterScope(_ kind: ScopeKind) -> ScopeID {
		scopes.append(ScopeRecord(parent: current, kind: kind, variables: [], routines: [:], outerUses: []))
		current = scopes.count - 1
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
			if scopes[current].classNames.contains(name) {
				throw redeclaration("Redeclaration of symbol '\(name)'.", symbol: name, at: symbol.nameRange.upperBound)
			}
			scopes[current].classNames.insert(name)

		case .role(let symbol):
			let name = symbol.name.text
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
		}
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
			if scopes[scope].routines[text] != nil {
				return .routine
			}
			if scopes[scope].classNames.contains(text) {
				return .type
			}
			scope = scopes[scope].parent
		}
		if typeID(named: text) != nil {
			return .type
		}
		if text == "True" || text == "False" || text == "Empty" || text == "Bool::True" || text == "Bool::False" {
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
			if name.text == "lib" {
				// Where modules are looked for: nothing to act on while
				// the only modules are the ones shipped with the library.
				return
			}
			if name.text == "MONKEY-SEE-NO-EVAL" || name.text == "MONKEY" {
				scopes[current].allowsEval = true
				return
			}
			try loadModule(name.text, at: statement.targetRange.lowerBound)
			if name.text == "Test" {
				// A program that tests may compile the texts it tests,
				// and so may those texts.
				scopes[current].allowsEval = true
				scopes[current].handsEvalConsentOn = true
			}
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
			if entry.name.hasPrefix("&") {
				let bare = String(entry.name.dropFirst())
				record.routines[bare] = .single
				record.variables.append(DeclaredVariable(name: entry.name, scope: .my, range: SourceRange(0, 0), role: .routine))
				record.imports.append((name: bare, routine: entry.value))
			} else {
				record.variables.append(DeclaredVariable(name: entry.name, scope: .my, range: SourceRange(0, 0), role: .variable))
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
		var generator = CodeGenerator(source: source, environment: self)
		generator.compileTimeScope = ScopeID(current)
		let code: ObjRef
		do {
			code = try generator.generateCompileTime(phaser, &runtime.pointee)
		} catch let error as CodeBuilderError {
			throw SyntaxError(.adHoc(payload: Compiler.describe(error)), at: position, in: source)
		}
		let value: Value
		do {
			// The code object is called before anything else can
			// allocate, which is all the rooting it needs.
			value = try runtime.pointee.call(.object(code))
		} catch {
			if runtime.pointee.takeExit() {
				throw CompileTimeExit()
			}
			let fault = runtime.pointee.takeFault()
			let typeName = fault?.typeName ?? "X::AdHoc"
			let problem = fault?.message ?? "no description"
			throw SyntaxError(
				.custom(
					typeName: "X::Comp::BeginTime",
					fields: [SyntaxError.Field("use-case", .string("evaluating a BEGIN"))],
					message: "An exception \(typeName)+{X::Comp} occurred while evaluating a BEGIN:\n\(problem)"
				),
				at: position,
				in: source
			)
		}
		let root = runtime.pointee.heap.addPermanentRoot(value)
		compileTimeRoots.append(root)
		compileTimeValues.append(value)
		return CompileTimeValueID(compileTimeValues.count - 1)
	}

	// The one place where a module enters a compilation: by the time this
	// returns, the routines the module exports are names the rest of the
	// scope can call.
	//
	// A module is a unit of its own. The first `use` of it in a runtime
	// compiles it and runs it, right here, while the unit that uses it is
	// still being read: the runtime is free at this moment, because the
	// parser is waiting for this call. What the module's code keeps in its
	// own variables lives on in the closures of its routines; what it
	// queues for the end of the program runs after everything the using
	// unit queues. A later `use`, in this unit or in another, finds the
	// module loaded and only takes its routines.
	func loadModule(_ name: String, at position: Int) throws {
		guard let runtime else {
			throw SyntaxError(.notYetImplemented(feature: "Loading the module '\(name)'"), at: position, in: source)
		}
		if !runtime.pointee.isModuleLoaded(name) {
			guard let module = modules?(name) else {
				throw SyntaxError(.notYetImplemented(feature: "Loading the module '\(name)'"), at: position, in: source)
			}
			let unit: CompiledUnit
			do {
				unit = try Compiler.compile(module.text, name: module.name, asModule: name, in: &runtime.pointee, modules: modules)
			} catch let failure as ParseFailure {
				let problem = failure.primary
				let place = " (\(module.name) line \(problem.line))"
				throw SyntaxError(.adHoc(payload: "The module '\(name)' does not compile\(place): \(problem.message)"), at: position, in: source)
			}
			// Loaded from here on, also when its code fails below: a
			// second attempt would run the part that worked a second time.
			runtime.pointee.beginModule(name)
			do {
				// The code object is called before anything else can
				// allocate, which is all the rooting it needs.
				_ = try runtime.pointee.call(.object(unit.code))
			} catch {
				let fault = runtime.pointee.takeFault()
				let problem = fault?.message ?? "no description"
				throw SyntaxError(.adHoc(payload: "The module '\(name)' failed while it was loaded: \(problem)"), at: position, in: source)
			}
		}
		for export in runtime.pointee.exports(ofModule: name) where scopes[current].routines[export.name] == nil {
			scopes[current].routines[export.name] = .single
			scopes[current].variables.append(DeclaredVariable(
				name: "&" + export.name,
				scope: .my,
				range: SourceRange(position, position),
				role: .routine
			))
			scopes[current].imports.append((name: export.name, routine: export.routine))
		}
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
		for export in runtime.pointee.exports(ofModule: module).reversed() where scopes[0].routines[export.name] == nil {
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
			return runtime.pointee.findRoutine(name) != nil
		}
		return routines.contains(name)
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

	/// The names a scope declares itself, in source order: variables,
	/// parameters, and routines under `&` and their name. A name declared
	/// by several `multi` routines is listed once.
	public func declarations(in scope: ScopeID) -> [DeclaredVariable] {
		scopes[scope.rawValue].variables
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
			next = scopes[next].parent
		}
		var prefix = ""
		for name in names {
			prefix += name + "::"
		}
		return prefix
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

	/// The type of the class a name means when it is used in a scope: that
	/// of the nearest scope, from the scope outwards, that declares a class
	/// of the name. `nil` when no scope does, and for a class the runtime
	/// has not been told about yet.
	public func declaredClass(named name: String, from scope: ScopeID) -> TypeID? {
		var next = scope.rawValue
		while next >= 0 {
			if scopes[next].classNames.contains(name) {
				return scopes[next].classes[name]
			}
			next = scopes[next].parent
		}
		return nil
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
			next = scopes[next].parent
		}
		return nil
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
			return scopes[next].compileTimeStorage[name]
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
			if declared.role == .routine || scopes[next].compileTimeStorage[name] != nil {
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
			} else if name.hasPrefix("$") {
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
		var index = 0
		while index < scopes.count {
			scopes[index].compileTimeStorage = [:]
			index += 1
		}
	}
}
