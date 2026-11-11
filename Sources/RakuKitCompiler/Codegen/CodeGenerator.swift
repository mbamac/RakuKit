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
	}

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
	// The functions around the one being generated, outermost first.
	var enclosing: [FunctionState] = []
	// The closures of the `END` blocks compiled so far, each with the
	// position of its keyword. They are compiled in the order the generator
	// reaches their scopes, which is not the order they are written in: a
	// routine is compiled when its scope is entered, before the blocks that
	// stand beside it. They are queued in the runtime, in source order,
	// once the whole unit has compiled.
	var endPhasers: [(position: Int, closure: Value)] = []
	// The positions of the `END` keywords already compiled.
	var compiledEndPhasers: Set<Int> = []

	init(source: Source, environment: CompilerEnvironment) {
		self.source = source
		self.environment = environment
		builder = CodeBuilder(name: source.name, parameterCount: 0)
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
				try emitVariableStorage(variable, into: register, at: variable.range.lowerBound, &runtime)
			}
		}
		variableRegisters[scope] = registers
		try emitRoutines(of: scope, statements, at: position, &runtime)
		try emitEndPhasers(statements, at: position, &runtime)
	}

	// The storage a declared variable starts with: a container by its
	// sigil.
	mutating func emitVariableStorage(_ variable: DeclaredVariable, into register: Register, at position: Int, _ runtime: inout Runtime) throws {
		let isArray = variable.name.hasPrefix("@")
		guard isArray || variable.name.hasPrefix("$") else {
			throw notYetImplemented("Variables with the sigil of '\(variable.name)'", at: position)
		}
		switch variable.scope {
		case .my:
			if isArray {
				let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: variable.name)
				builder.emit(.newArray, register, descriptor)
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
			guard !isArray else {
				throw notYetImplemented("Package variables with the sigil @", at: position)
			}
			// The container belongs to the package and outlives the
			// unit; the scope only gets a name for it.
			let container = runtime.globalVariable(variable.name)
			let pooled = builder.constant(rooted: container)
			builder.emit(.loadConst, register, pooled)
		}
	}

	mutating func leaveScope() {
		if let scope = scopeChain.popLast() {
			variableRegisters[scope] = nil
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
		let start = program.range.lowerBound
		let result = try allocate(at: start)
		try emitFunctionEntry(program.statements, scope: environment.unitScope, at: start, &runtime)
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
		}
	}

	// A block used as a statement runs once, where it stands, in the frame
	// of the code around it.
	mutating func emitBlock(_ block: Block, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		try enterScope(block.scope, block.statements, at: block.range.lowerBound, &runtime)
		if block.statements.isEmpty {
			builder.emit(.loadNil, target)
		}
		try emitStatements(block.statements, into: target, &runtime)
		leaveScope()
		release(to: mark)
	}

	mutating func emitConditional(_ conditional: Conditional, into target: Register, _ runtime: inout Runtime) throws {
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
