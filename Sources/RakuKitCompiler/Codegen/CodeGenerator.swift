// The code generator: syntax tree to bytecode. This file holds the
// generator's state, registers, scopes and statements; expressions are in
// `CodeGenerator+Expressions.swift`, routines, closures and what else gets a
// frame of its own in `CodeGenerator+Routines.swift`.
//
// Registers are handed out like a stack. A scope takes one register per
// variable when it is entered and gives them back when it is left; an
// expression takes temporaries above whatever is live and gives them back
// when it is done. The arguments of a call are therefore always the topmost
// registers in use, which is what the call instructions require.
//
// One code object is assembled at a time. A routine or a block used as a
// value is a code object of its own: the state of the function around it is
// put aside, the nested function is generated to its end, and the outer one
// is taken up again. A variable of an outer function is reached as a capture;
// see `locate`.

import RakuKitCore
import RakuKitSyntax

struct CodeGenerator {
	/// What a function being generated is.
	enum FunctionKind {
		/// The mainline of the unit.
		case unit
		/// A routine: `return` returns from it, and it has its own `$/`
		/// and `$!`.
		case routine
		/// A block used as a value.
		case block
		/// A block that runs at the end of the program.
		case phaser
	}

	/// Where the function being generated finds a variable.
	enum Location {
		/// In a register of its own frame.
		case register(Register)
		/// Among the values its closure captured.
		case capture(Int)
	}

	// Everything that belongs to one function being generated. The fields
	// of the function at hand are properties of the generator itself; this
	// is the form in which the functions around it wait.
	struct FunctionState {
		var builder: CodeBuilder
		var nextRegister: Int
		var scopeChain: [ScopeID]
		var variableRegisters: [ScopeID: [String: Register]]
		var kind: FunctionKind
		var captureIndices: [String: Int]
		var captureNames: [String]
		var hiddenError: Register?
		var argumentsRegister: Register?
		var functionName: String
	}

	// The name under which the activation token of a routine is found by
	// the blocks nested in it. It is looked up and captured like a variable,
	// and no variable of a program can have this name.
	static let returnTokenName = "return token"

	let source: Source
	let environment: CompilerEnvironment
	var builder: CodeBuilder
	// The first register not in use.
	var nextRegister = 0
	// The scopes around the code being generated, innermost last, as far
	// out as the function being generated reaches.
	var scopeChain: [ScopeID] = []
	var variableRegisters: [ScopeID: [String: Register]] = [:]
	var functionKind = FunctionKind.unit
	// The variables of outer functions this function has captured so far:
	// the capture index of each, and their names in index order.
	var captureIndices: [String: Int] = [:]
	var captureNames: [String] = []
	// The container that stands in for `$!` in a function that catches or
	// rethrows exceptions while the program never names the variable.
	var hiddenError: Register?
	// In a `proto` with a body of its own, the register of the record of
	// the arguments it was called with, which `{*}` dispatches on. Nil in
	// every other function: a `{*}` there has no dispatcher.
	var argumentsRegister: Register?
	// The name of the function being generated, for messages.
	var functionName = ""
	// The functions around the one being generated, outermost first.
	var enclosing: [FunctionState] = []
	// The parameters that can be assigned to and bound (`is copy`,
	// `is rw`), by the scope that declares them. Every other parameter is
	// a value: an assignment to it is refused when it is compiled.
	var writableParameters: [ScopeID: Set<String>] = [:]
	// The named routines each scope entered so far declares, by name, as
	// they are written: what a call by name is checked against while it is
	// compiled.
	var routineDeclarations: [ScopeID: [String: [RoutineDeclaration]]] = [:]
	// The variables declared with a native type, by the scope that
	// declares them: they cannot be bound.
	var nativeVariables: [ScopeID: Set<String>] = [:]
	// Those of them, and the parameters, that are declared `int`: their
	// arithmetic wraps around at 64 bits.
	var nativeIntVariables: [ScopeID: Set<String>] = [:]
	// The dynamic variables of the scopes entered and not yet left: what
	// the code object will say about each once the end of its scope is
	// known.
	var dynamicScopes: [ScopeID: [(name: Symbol, register: Register, start: Label, isBoxed: Bool)]] = [:]
	// The closures of the `END` blocks compiled so far, each with the
	// position of its keyword. They are compiled in the order the generator
	// reaches their scopes, which is not the order they are written in: a
	// routine is compiled when its scope is entered, before the blocks that
	// stand beside it. They are queued in the runtime, in source order,
	// once the whole unit has compiled.
	var endPhasers: [(position: Int, closure: Value)] = []
	// The positions of the `END` keywords already compiled.
	var compiledEndPhasers: Set<Int> = []
	// The names of the variables the unit binds with `:=` anywhere. Only a
	// variable with one of these names can be kept in a cell; a unit that
	// binds nothing never looks further.
	var boundNames: Set<String> = []
	// The variables kept in a cell, by the scope that declares them, for
	// every scope entered and not yet left in any function being generated.
	// See `isBoxed`.
	var boxedVariables: [ScopeID: Set<String>] = [:]
	// Number of scopes made up so far to give `$_` another meaning for a
	// stretch of code. Their identifiers are negative, which no scope of
	// the environment has.
	var topicScopeCount = 0
	// The name of the module whose unit is being generated; nil for the
	// unit of a program. The unit of a module hands the routines it
	// exports to the runtime at its entry.
	var exportingModule: String?

	init(source: Source, environment: CompilerEnvironment) {
		self.source = source
		self.environment = environment
		builder = CodeBuilder(name: source.name, parameterCount: 0)
		builder.sourceName = source.name
	}

	// MARK: Errors

	func notYetImplemented(_ feature: String, at position: Int) -> SyntaxError {
		SyntaxError(.notYetImplemented(feature: feature), at: position, in: source)
	}

	func internalError(_ problem: String, at position: Int) -> SyntaxError {
		SyntaxError(.adHoc(payload: problem), at: position, in: source)
	}

	// MARK: Types

	// The type a name stands for. The generator asks the runtime it was
	// handed, not the environment: while code is generated the runtime is
	// the generator's to use, and nobody else's.
	func typeID(named name: String, _ runtime: borrowing Runtime) -> TypeID? {
		let type = runtime.findType(named: name)
		// The type of the runtime's own data cells has a name, but not one
		// a program can use.
		return type == .storage ? nil : type
	}

	// MARK: Registers

	mutating func allocate(_ count: Int = 1, at position: Int) throws -> Register {
		// The limit of the instruction format, reported here so that a huge
		// program gets an error instead of stopping the process.
		guard nextRegister + count <= Int(UInt16.max) else {
			throw internalError("The program needs more registers than one block of code can have", at: position)
		}
		let first = Register(nextRegister)
		nextRegister += count
		builder.reserveRegisters(nextRegister)
		return first
	}

	mutating func release(to mark: Int) {
		nextRegister = mark
	}

	// MARK: Variables

	static func localRegister(_ name: String, _ chain: [ScopeID], _ registers: [ScopeID: [String: Register]]) -> Register? {
		var index = chain.count - 1
		while index >= 0 {
			if let register = registers[chain[index]]?[name] {
				return register
			}
			index -= 1
		}
		return nil
	}

	// Finds a variable by its name with sigil. The nearest scope that
	// declares the name decides, as in the language.
	//
	// A variable of the function being generated is in one of its
	// registers. A variable of a function around it becomes a capture: the
	// function around says where it has the variable (a register, or a
	// capture of its own, which it then gets on the same way), and that
	// goes into this function's code as the source of a new capture.
	mutating func locate(_ name: String) -> Location? {
		if let register = CodeGenerator.localRegister(name, scopeChain, variableRegisters) {
			return .register(register)
		}
		if let index = captureIndices[name] {
			return .capture(index)
		}
		guard !enclosing.isEmpty, let outer = locateEnclosing(name, level: enclosing.count - 1) else {
			return nil
		}
		let index: Int
		switch outer {
		case .register(let register):
			index = builder.capture(register: register)
		case .capture(let outerIndex):
			index = builder.capture(outerCapture: outerIndex)
		}
		captureIndices[name] = index
		captureNames.append(name)
		return .capture(index)
	}

	mutating func locateEnclosing(_ name: String, level: Int) -> Location? {
		if let register = CodeGenerator.localRegister(name, enclosing[level].scopeChain, enclosing[level].variableRegisters) {
			return .register(register)
		}
		if let index = enclosing[level].captureIndices[name] {
			return .capture(index)
		}
		guard level > 0, let outer = locateEnclosing(name, level: level - 1) else {
			return nil
		}
		let index: Int
		switch outer {
		case .register(let register):
			index = enclosing[level].builder.capture(register: register)
		case .capture(let outerIndex):
			index = enclosing[level].builder.capture(outerCapture: outerIndex)
		}
		enclosing[level].captureIndices[name] = index
		enclosing[level].captureNames.append(name)
		return .capture(index)
	}

	static func declaringScope(_ name: String, _ chain: [ScopeID], _ registers: [ScopeID: [String: Register]]) -> ScopeID? {
		var index = chain.count - 1
		while index >= 0 {
			if registers[chain[index]]?[name] != nil {
				return chain[index]
			}
			index -= 1
		}
		return nil
	}

	// Tells whether a variable is kept in a cell.
	//
	// A variable the program binds with `:=` can come to stand for another
	// container at any time, and every closure that captured it before has
	// to see that. Captures are copies, so such a variable is not the
	// container itself but a cell that holds it: the register and the
	// captures hold the cell, binding replaces what the cell holds, and
	// every use reads the cell first. The cell has the shape of a `Scalar`,
	// so reading it is the instruction that reads a container; it never
	// leaves the code that loads the variable.
	//
	// Variables nobody binds, which is nearly all of them, are not touched
	// by any of this.
	func isBoxed(_ name: String) -> Bool {
		guard boundNames.contains(name) else {
			return false
		}
		if let scope = CodeGenerator.declaringScope(name, scopeChain, variableRegisters) {
			return boxedVariables[scope]?.contains(name) ?? false
		}
		var level = enclosing.count - 1
		while level >= 0 {
			if let scope = CodeGenerator.declaringScope(name, enclosing[level].scopeChain, enclosing[level].variableRegisters) {
				return boxedVariables[scope]?.contains(name) ?? false
			}
			level -= 1
		}
		return false
	}

	// Puts what a located variable stands for into a register: its
	// container, its array, or, for a variable bound to a value, the value.
	mutating func emitLoadVariable(_ name: String, _ location: Location, into target: Register) {
		emitLoad(location, into: target)
		if isBoxed(name) {
			builder.emit(.decont, target, target)
		}
	}

	// The innermost scope of the program around the code being generated;
	// the scopes made up for a topic are passed over.
	var innermostProgramScope: ScopeID? {
		scopeChain.last(where: { $0.rawValue >= 0 })
	}

	// MARK: The topic

	// Gives `$_` another meaning for the code generated until `popTopic`:
	// the value in a register. A loop does this for its turns and a
	// smartmatch for its right side. The variable `$_` of the routine is
	// not touched, so nothing has to be restored, whichever way the code
	// is left; a block made in between captures the new meaning.
	mutating func pushTopic(_ register: Register) {
		topicScopeCount += 1
		let scope = ScopeID(-topicScopeCount)
		scopeChain.append(scope)
		variableRegisters[scope] = ["$_": register]
	}

	mutating func popTopic() {
		leaveScope()
	}

	// The register of a variable the function being generated declares
	// itself.
	func register(of variable: Variable) throws -> Register {
		guard let register = CodeGenerator.localRegister(variable.text, scopeChain, variableRegisters) else {
			throw internalError("Variable '\(variable.text)' has no storage", at: variable.range.lowerBound)
		}
		return register
	}

	// Puts a located variable, as it is, into a register.
	mutating func emitLoad(_ location: Location, into target: Register) {
		switch location {
		case .register(let home):
			builder.emit(.move, target, home)
		case .capture(let index):
			builder.emitLoadCapture(target, index)
		}
	}

	// A register that holds a located variable: its home, or a new
	// register the capture is loaded into, which lives until the caller
	// releases it.
	mutating func materialize(_ location: Location, at position: Int) throws -> Register {
		switch location {
		case .register(let home):
			return home
		case .capture(let index):
			let register = try allocate(at: position)
			builder.emitLoadCapture(register, index)
			return register
		}
	}

	// `$_`, `$/` and `$!` belong to a routine: a routine that does not
	// name one has none, whatever the code around it declares. Blocks share
	// the variables of the routine or unit they stand in, so the search
	// goes outwards through blocks and ends at the first routine, or at
	// the unit.
	mutating func locateRoutineVariable(_ name: String) -> Location? {
		if let register = CodeGenerator.localRegister(name, scopeChain, variableRegisters) {
			return .register(register)
		}
		if functionKind == .routine || functionKind == .unit {
			return nil
		}
		var level = enclosing.count - 1
		while level >= 0 {
			if CodeGenerator.localRegister(name, enclosing[level].scopeChain, enclosing[level].variableRegisters) != nil {
				// Found before a routine ended the search: the ordinary
				// lookup reaches it, and makes the captures on the way.
				return locate(name)
			}
			if enclosing[level].kind == .routine || enclosing[level].kind == .unit {
				return nil
			}
			level -= 1
		}
		return nil
	}

	// The container exceptions are stored into in the function being
	// generated: its `$!`, or the stand-in made at its entry.
	mutating func errorContainer(at position: Int) throws -> Register {
		if let location = locateRoutineVariable("$!") {
			return try materialize(location, at: position)
		}
		guard let hiddenError else {
			throw internalError("The code catches an exception but has nowhere to keep it", at: position)
		}
		return hiddenError
	}

	// MARK: Scopes

	// Makes what a scope declares: every container exists from the moment
	// the scope is entered, whether or not its declaration is ever reached,
	// and so does every routine, so that a call can stand in front of the
	// declaration.
	mutating func enterScope(_ scope: ScopeID, _ statements: [Statement], at position: Int, _ runtime: inout Runtime) throws {
		scopeChain.append(scope)
		// The function prologue may have placed names already: parameters,
		// the topic of a block.
		var registers = variableRegisters[scope] ?? [:]
		// A parameter that the program binds was put in a cell by the
		// function prologue.
		var boxed: Set<String> = boxedVariables[scope] ?? []
		let types = TreeSurvey.declaredTypes(in: statements)
		for variable in environment.declarations(in: scope) where registers[variable.name] == nil {
			switch variable.role {
			case .parameter:
				throw internalError("Parameter '\(variable.name)' has no register", at: position)
			case .routine:
				// Filled in below, once every name of the scope has its
				// register.
				registers[variable.name] = try allocate(at: position)
			case .variable:
				let register = try allocate(at: position)
				registers[variable.name] = register
				// What cannot be made is reported where the variable is
				// declared, not where its scope starts.
				let declared = variable.range.lowerBound
				// `$_`, `$/` and `$!` are never kept in a cell: the machine
				// and the topic of a loop reach them in their registers.
				let isRoutineVariable = variable.name == "$_" || variable.name == "$/" || variable.name == "$!"
				let type = types[variable.name]
				guard boundNames.contains(variable.name), !isRoutineVariable else {
					try emitVariableStorage(variable, type: type, scope: scope, into: register, at: declared, &runtime)
					noteDynamicVariable(variable.name, register, isBoxed: false, scope: scope, &runtime)
					continue
				}
				// A variable that is bound somewhere: the register gets a
				// cell, and the cell the storage the variable starts with.
				boxed.insert(variable.name)
				let cell = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: variable.name)
				builder.emit(.newScalar, register, cell)
				let mark = nextRegister
				let window = try allocate(2, at: declared)
				builder.emit(.move, window, register)
				try emitVariableStorage(variable, type: type, scope: scope, into: window.advanced(by: 1), at: declared, &runtime)
				builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
				release(to: mark)
				noteDynamicVariable(variable.name, register, isBoxed: true, scope: scope, &runtime)
			}
		}
		variableRegisters[scope] = registers
		if !boxed.isEmpty {
			boxedVariables[scope] = boxed
		}
		// The routines a `use` brought into the scope exist already: the
		// runtime keeps them, and the scope gets them as constants.
		for imported in environment.importedRoutines(in: scope) {
			if let register = registers["&" + imported.name] {
				let pooled = builder.constant(rooted: imported.routine)
				builder.emit(.loadConst, register, pooled)
			}
		}
		try emitRoutines(of: scope, statements, at: position, &runtime)
		try emitEndPhasers(statements, at: position, &runtime)
	}

	// Tells whether a name with its sigil has the twigil of a dynamic
	// variable.
	static func isDynamicName(_ name: String) -> Bool {
		name.dropFirst().first == "*"
	}

	// A dynamic variable is in scope, for the code this one calls, from
	// here to the end of its scope; the code object is told when the scope
	// is left.
	mutating func noteDynamicVariable(_ name: String, _ register: Register, isBoxed: Bool, scope: ScopeID, _ runtime: inout Runtime) {
		guard CodeGenerator.isDynamicName(name) else {
			return
		}
		let start = builder.newLabel()
		builder.bind(start)
		dynamicScopes[scope, default: []].append((name: runtime.symbols.intern(name), register: register, start: start, isBoxed: isBoxed))
	}

	// The packages around a scope as the prefix of the names of their
	// variables: `A::B::`, or nothing outside of any package, where a
	// variable belongs to `GLOBAL`.
	func packagePrefix(of scope: ScopeID) -> String {
		var names: [String] = []
		var next: ScopeID? = scope
		while let current = next {
			if case .package(let name)? = environment.kind(of: current) {
				names.insert(name.text, at: 0)
			}
			next = environment.parent(of: current)
		}
		var prefix = ""
		for name in names {
			prefix += name + "::"
		}
		return prefix
	}

	// The name a package variable is kept under: the sigil and the name
	// with its packages, without `GLOBAL`, which is where a name without a
	// package belongs anyway.
	func packageVariableKey(_ variable: Variable) -> String {
		var parts: [String] = []
		for part in variable.name.split(separator: ":", omittingEmptySubsequences: true) {
			parts.append(String(part))
		}
		if parts.count > 1 && parts[0] == "GLOBAL" {
			parts.removeFirst()
		}
		return variable.sigil.rawValue + parts.joined(separator: "::")
	}

	// The storage a declared variable starts with: a container by its
	// sigil and, when it was declared with one, its type.
	mutating func emitVariableStorage(_ variable: DeclaredVariable, type: TypeConstraint?, scope: ScopeID, into register: Register, at position: Int, _ runtime: inout Runtime) throws {
		let isArray = variable.name.hasPrefix("@")
		let isHash = variable.name.hasPrefix("%")
		guard isArray || isHash || variable.name.hasPrefix("$") else {
			throw notYetImplemented("Variables with the sigil of '\(variable.name)'", at: position)
		}
		if let type, variable.scope == .our || isArray || isHash {
			throw notYetImplemented("Variables of this kind declared with the type '\(type.name.text)'", at: type.range.lowerBound)
		}
		switch variable.scope {
		case .my:
			if let type {
				// A typed scalar: a native type has a descriptor of its
				// own kind, any other constrains the container.
				let descriptor: Constant
				if let native = type.native {
					let kind: ParameterInfo.Native
					switch native {
					case .int:
						kind = .int
					case .num:
						kind = .num
					case .str:
						kind = .str
					}
					descriptor = builder.constant(nativeDescriptor: kind, name: variable.name)
					nativeVariables[scope, default: []].insert(variable.name)
					if native == .int {
						nativeIntVariables[scope, default: []].insert(variable.name)
					}
				} else {
					guard let found = typeID(named: type.name.text, runtime) else {
						throw notYetImplemented("The type '\(type.name.text)'", at: type.range.lowerBound)
					}
					descriptor = builder.constant(descriptorWithConstraint: found, defaultType: found, name: variable.name)
				}
				builder.emit(.newScalar, register, descriptor)
			} else if isArray {
				let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: variable.name)
				builder.emit(.newArray, register, descriptor)
			} else if isHash {
				// The descriptor of the values travels as the one argument
				// of the call that makes the hash.
				let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: variable.name)
				builder.emit(.loadConst, register, descriptor)
				builder.emitCallNative(runtime.intrinsics.newHash, register, argumentCount: 1)
			} else {
				// `$/` and `$!` hold `Nil` until something is stored, and
				// again after it is taken back.
				let isRoutineVariable = variable.name == "$/" || variable.name == "$!"
				let descriptor = builder.constant(
					descriptorWithConstraint: .mu,
					defaultType: isRoutineVariable ? .nilType : .any,
					name: variable.name
				)
				builder.emit(.newScalar, register, descriptor)
			}
		case .our:
			// The variable belongs to the package around the declaration
			// and outlives the unit; the scope only gets a name for it.
			// It is the same variable a qualified name reaches.
			let key = String(variable.name.prefix(1)) + packagePrefix(of: scope) + String(variable.name.dropFirst())
			let container = runtime.globalVariable(key)
			let pooled = builder.constant(rooted: container)
			builder.emit(.loadConst, register, pooled)
		}
	}

	mutating func leaveScope() {
		if let scope = scopeChain.popLast() {
			if let dynamics = dynamicScopes.removeValue(forKey: scope) {
				// The scope ends here for the code object too.
				let end = builder.newLabel()
				builder.bind(end)
				for dynamic in dynamics {
					builder.addDynamicVariable(dynamic.name, in: dynamic.register, from: dynamic.start, to: end, isBoxed: dynamic.isBoxed)
				}
			}
			variableRegisters[scope] = nil
			boxedVariables[scope] = nil
		}
	}

	// MARK: The unit

	// Compiles a whole unit to a code object that takes no arguments and
	// returns the value of its last statement.
	//
	// Heap objects made on the way (the code of nested functions, constants
	// computed here, the closures of `END` blocks) are held by builders,
	// which are Swift memory; one scope of roots, open for the whole
	// generation, keeps them alive.
	mutating func generateUnit(_ program: Program, _ runtime: inout Runtime) throws -> ObjRef {
		let roots = runtime.heap.openScope()
		defer { runtime.heap.closeScope(roots) }
		functionKind = .unit
		boundNames = TreeSurvey.boundVariables(in: program.statements)
		let start = program.range.lowerBound
		let result = try allocate(at: start)
		try emitFunctionEntry(program.statements, scope: environment.unitScope, at: start, &runtime)
		if let module = exportingModule {
			try emitExports(of: module, program.statements, onlyOur: true, at: start, &runtime)
		} else {
			// The named routines of a program's unit stay with the runtime
			// for the units compiled after this one.
			try emitExports(of: Compiler.sessionModule, program.statements, onlyOur: false, at: start, &runtime)
		}
		builder.emit(.loadNil, result)
		try emitStatements(program.statements, into: result, &runtime)
		leaveScope()
		// The caller gets a value, never a variable of a scope that is gone.
		builder.emit(.decont, result, result)
		builder.emit(.ret, result)
		let code = try builder.finish(&runtime)
		// The unit compiled, so its `END` blocks belong to the program now:
		// they run at its end whether or not control ever reaches them.
		// The runtime runs them last queued first, so queueing them in the
		// order they are written makes the last one written run first,
		// however deep in routines or blocks each of them stands.
		for phaser in endPhasers.sorted(by: { $0.position < $1.position }) {
			runtime.addEndPhaser(phaser.closure)
		}
		return code
	}

	// Hands the routines a module exports to the runtime: the named
	// routines of the outermost scope of its unit that are declared with
	// `our`. They exist from the entry of the scope on, so this runs before
	// the first statement of the module.
	mutating func emitExports(of module: String, _ statements: [Statement], onlyOur: Bool, at position: Int, _ runtime: inout Runtime) throws {
		var exported: Set<String> = []
		for declaration in TreeSurvey.routines(in: statements) where !onlyOur || declaration.scope == .our {
			// The candidates of a `multi` share one name and one routine.
			guard let name = declaration.name?.text, !exported.contains(name), let routine = locate("&" + name) else {
				continue
			}
			exported.insert(name)
			let mark = nextRegister
			let window = try allocate(3, at: position)
			let moduleName = builder.constant(string: module)
			builder.emit(.loadConst, window, moduleName)
			let routineName = builder.constant(string: name)
			builder.emit(.loadConst, window.advanced(by: 1), routineName)
			emitLoad(routine, into: window.advanced(by: 2))
			builder.emitCallNative(runtime.intrinsics.exportRoutine, window, argumentCount: 3)
			release(to: mark)
		}
	}

	// MARK: Statements

	// Emits statements in order. Only the last one produces the value of
	// the list; the others are evaluated for their effect into a register
	// that is given back at once.
	mutating func emitStatements(_ statements: [Statement], into target: Register, _ runtime: inout Runtime) throws {
		for (index, statement) in statements.enumerated() {
			if index == statements.count - 1 {
				try emitStatement(statement, into: target, &runtime)
			} else {
				let mark = nextRegister
				let scratch = try allocate(at: statement.range.lowerBound)
				try emitStatement(statement, into: scratch, &runtime)
				release(to: mark)
			}
		}
	}

	mutating func emitStatement(_ statement: Statement, into target: Register, _ runtime: inout Runtime) throws {
		builder.currentLine = source.line(at: statement.range.lowerBound)
		switch statement.kind {
		case .expression(let expression):
			try emitExpression(expression, into: target, &runtime)
		case .block(let block):
			try emitBlock(block, into: target, &runtime)
		case .conditional(let conditional):
			try emitConditional(conditional, into: target, &runtime)
		case .whileLoop(let loop):
			try emitWhileLoop(loop, at: statement.range.lowerBound, into: target, &runtime)
		case .forLoop(let loop):
			try emitForLoop(loop, at: statement.range.lowerBound, into: target, &runtime)
		case .modified(let modified):
			try emitModified(modified, at: statement.range.lowerBound, into: target, &runtime)
		case .use:
			// The environment acted on the statement while the program was
			// read; where it stands it has no effect and no value.
			builder.emit(.loadNil, target)
		}
	}

	// A block used as a statement runs once, where it stands, in the frame
	// of the code around it. `placed` are the names the block starts out
	// with in registers the caller has filled: the parameter after an
	// arrow.
	mutating func emitBlock(_ block: Block, placing placed: [String: Register] = [:], into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		if !placed.isEmpty {
			variableRegisters[block.scope] = placed
		}
		try enterScope(block.scope, block.statements, at: block.range.lowerBound, &runtime)
		if block.statements.isEmpty {
			builder.emit(.loadNil, target)
		}
		try emitStatements(block.statements, into: target, &runtime)
		leaveScope()
		release(to: mark)
	}

	mutating func emitConditional(_ conditional: Conditional, into target: Register, _ runtime: inout Runtime) throws {
		if conditional.elseSignature != nil || conditional.branches.contains(where: { $0.signature != nil }) {
			// A block with an arrow takes the value of the condition, so
			// the conditions cannot become fused jumps.
			try emitConditionalPassingValue(conditional, into: target, &runtime)
			return
		}
		let end = builder.newLabel()
		for branch in conditional.branches {
			let next = builder.newLabel()
			// `if` and `elsif` skip their block when the condition is false,
			// `unless` when it is true.
			try emitBranch(on: branch.condition, to: next, when: branch.keyword == .unless, &runtime)
			try emitBlock(branch.body, into: target, &runtime)
			builder.emitJump(to: end)
			builder.bind(next)
		}
		if let elseBlock = conditional.elseBlock {
			try emitBlock(elseBlock, into: target, &runtime)
		} else {
			// No branch ran: the value is the empty slip, which vanishes
			// from a list it is put in.
			let empty = builder.constant(rooted: runtime.emptyValue)
			builder.emit(.loadConst, target, empty)
		}
		builder.bind(end)
	}

	// Emits a jump to `label` taken when the truth of `condition` equals
	// `outcome`, and falling through otherwise. A single comparison becomes
	// one fused instruction.
	mutating func emitBranch(on condition: Expr, to label: Label, when outcome: Bool, _ runtime: inout Runtime) throws {
		switch condition.kind {
		case .parentheses(let statements):
			if statements.count == 1, case .expression(let inner) = statements[0].kind {
				try emitBranch(on: inner, to: label, when: outcome, &runtime)
				return
			}
		case .prefix(let reference, let operand):
			if OperatorLowering.prefix[reference.canonicalSymbol] == .instruction(.not) {
				try emitBranch(on: operand, to: label, when: !outcome, &runtime)
				return
			}
		case .chain(let chain):
			if chain.operators.count == 1, chain.operands.count == 2, let row = OperatorLowering.comparisons[chain.operators[0].canonicalSymbol] {
				builder.currentLine = source.line(at: condition.range.lowerBound)
				let mark = nextRegister
				let left = try allocate(at: condition.range.lowerBound)
				let right = try allocate(at: condition.range.lowerBound)
				try emitValue(chain.operands[0], into: left, &runtime)
				try emitValue(chain.operands[1], into: right, &runtime)
				builder.emitJump(outcome ? row.jumpIf : row.jumpUnless, left, right, to: label)
				release(to: mark)
				return
			}
		default:
			break
		}
		let mark = nextRegister
		let value = try allocate(at: condition.range.lowerBound)
		try emitExpression(condition, into: value, &runtime)
		builder.emitJump(outcome ? .jumpIfTrue : .jumpIfFalse, value, to: label)
		release(to: mark)
	}
}
