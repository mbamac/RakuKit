// The code generator: syntax tree to bytecode. This file holds the
// generator's state, registers, scopes and statements; expressions are in
// `CodeGenerator+Expressions.swift`.
//
// Registers are handed out like a stack. A scope takes one register per
// variable when it is entered and gives them back when it is left; an
// expression takes temporaries above whatever is live and gives them back
// when it is done. The arguments of a call are therefore always the topmost
// registers in use, which is what the call instructions require.

import RakuKitCore
import RakuKitSyntax

struct CodeGenerator {
	let source: Source
	let environment: CompilerEnvironment
	var builder: CodeBuilder
	// The first register not in use.
	var nextRegister = 0
	// The scopes around the code being generated, innermost last.
	var scopeChain: [ScopeID] = []
	var variableRegisters: [ScopeID: [String: Register]] = [:]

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

	// MARK: Scopes

	// Makes the variables of a scope: every container exists from the
	// moment the scope is entered, whether or not its declaration is ever
	// reached.
	mutating func enterScope(_ scope: ScopeID, at position: Int, _ runtime: inout Runtime) throws {
		scopeChain.append(scope)
		var registers: [String: Register] = [:]
		for variable in environment.declarations(in: scope) {
			let register = try allocate(at: position)
			registers[variable.name] = register
			switch variable.scope {
			case .my:
				let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: variable.name)
				builder.emit(.newScalar, register, descriptor)
			case .our:
				// The container belongs to the package and outlives the
				// unit; the scope only gets a name for it.
				let container = runtime.globalVariable(variable.name)
				let pooled = builder.constant(rooted: container)
				builder.emit(.loadConst, register, pooled)
			}
		}
		variableRegisters[scope] = registers
	}

	mutating func leaveScope() {
		if let scope = scopeChain.popLast() {
			variableRegisters[scope] = nil
		}
	}

	func register(of variable: Variable) throws -> Register {
		let name = variable.text
		var index = scopeChain.count - 1
		while index >= 0 {
			if let register = variableRegisters[scopeChain[index]]?[name] {
				return register
			}
			index -= 1
		}
		throw internalError("Variable '\(name)' has no storage", at: variable.range.lowerBound)
	}

	// MARK: The unit

	// Compiles a whole unit to a code object that takes no arguments and
	// returns the value of its last statement.
	mutating func generateUnit(_ program: Program, _ runtime: inout Runtime) throws -> ObjRef {
		let start = program.range.lowerBound
		let result = try allocate(at: start)
		try enterScope(environment.unitScope, at: start, &runtime)
		builder.emit(.loadNil, result)
		try emitStatements(program.statements, into: result, &runtime)
		leaveScope()
		// The caller gets a value, never a variable of a scope that is gone.
		builder.emit(.decont, result, result)
		builder.emit(.ret, result)
		return try builder.finish(&runtime)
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
		try enterScope(block.scope, at: block.range.lowerBound, &runtime)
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
			builder.emit(.loadNil, target)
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
