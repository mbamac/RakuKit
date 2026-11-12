// The code generator: loops, statement modifiers and blocks that take the
// value of a condition.
//
// A loop runs in the frame of the code around it: its body is a block
// compiled where it stands, and a turn costs the jumps and nothing else. The
// scope of the body is entered inside the loop, once per turn, so the
// variables the body declares are new containers on every turn and closures
// made in different turns share nothing.
//
// Every loop is laid out the same way:
//
//     jump test            (not for `repeat`)
//   body:
//     the body
//     the step of `for`
//   test:
//     the condition; jump back to body
//
// The test stands below the body, so a turn takes one jump, the backward one
// that also counts towards the next safepoint. The layout has one place
// each for what loop control needs: a turn starts again at `body`, ends
// early right after the body (at the step of `for`, at `test` otherwise),
// and the loop is left right after the test. Code in the body reaches them
// with a jump; code in a frame further in through handler entries that
// cover the body and have these places as targets.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: Blocks with an arrow

	// The parameter of a block written with an arrow, where the block is
	// part of a statement and runs in the frame around it. Nil for a block
	// that takes nothing (`-> { }`).
	func arrowParameter(_ signature: Signature) throws -> Variable? {
		guard let parameter = signature.parameters.first else {
			return nil
		}
		guard signature.parameters.count == 1 else {
			throw notYetImplemented("Blocks with more than one parameter", at: signature.parameters[1].range.lowerBound)
		}
		guard parameter.kind == .positional, !parameter.isOptional, parameter.defaultValue == nil,
			parameter.traits.isEmpty, parameter.type == nil, let variable = parameter.variable
		else {
			throw notYetImplemented("Parameters of a block other than one plain variable", at: parameter.range.lowerBound)
		}
		return variable
	}

	// Puts the argument of a block with an arrow into the register of its
	// parameter, by the rule of a routine's parameters: the value without
	// its container, and a list as one item unless the parameter is an
	// array.
	mutating func emitArrowArgument(_ variable: Variable, from argument: Register, into parameter: Register) {
		if variable.sigil == .scalar {
			builder.emit(.item, parameter, argument, immediate: 0)
		} else {
			builder.emit(.decont, parameter, argument)
		}
	}

	// A block of a statement, run where it stands, with the value in
	// `argument` as its parameter if it has one.
	mutating func emitArrowBlock(_ block: Block, signature: Signature?, argument: Register, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		var placed: [String: Register] = [:]
		if let signature, let variable = try arrowParameter(signature) {
			let parameter = try allocate(at: variable.range.lowerBound)
			emitArrowArgument(variable, from: argument, into: parameter)
			placed[variable.text] = parameter
		}
		try emitBlock(block, placing: placed, into: target, &runtime)
		release(to: mark)
	}

	// `if`/`elsif`/`unless`/`else` where a block takes the value of the
	// condition. The value of the condition tested last stays in one
	// register for the whole statement: the block of the branch gets it,
	// and so does the block after `else`.
	mutating func emitConditionalPassingValue(_ conditional: Conditional, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let position = conditional.branches.first?.range.lowerBound ?? 0
		let value = try allocate(at: position)
		let end = builder.newLabel()
		for branch in conditional.branches {
			let next = builder.newLabel()
			try emitExpression(branch.condition, into: value, &runtime)
			builder.emitJump(branch.keyword == .unless ? .jumpIfTrue : .jumpIfFalse, value, to: next)
			try emitArrowBlock(branch.body, signature: branch.signature, argument: value, into: target, &runtime)
			builder.emitJump(to: end)
			builder.bind(next)
		}
		if let elseBlock = conditional.elseBlock {
			try emitArrowBlock(elseBlock, signature: conditional.elseSignature, argument: value, into: target, &runtime)
		} else {
			let empty = builder.constant(rooted: runtime.emptyValue)
			builder.emit(.loadConst, target, empty)
		}
		builder.bind(end)
		release(to: mark)
	}

	// MARK: while, until, repeat

	// A loop is a statement without a value of its own: as the last
	// statement of a routine it gives `Nil`.
	mutating func emitWhileLoop(_ loop: WhileLoop, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let body = builder.newLabel()
		let test = builder.newLabel()
		// The truth of the condition that keeps the loop going.
		let goesOn = loop.keyword == .while

		// With an arrow the body gets the value of the condition; the
		// register of the parameter lives as long as the loop.
		var parameter: (variable: Variable, register: Register)? = nil
		if let signature = loop.signature, let variable = try arrowParameter(signature) {
			parameter = (variable: variable, register: try allocate(at: variable.range.lowerBound))
		}
		if loop.testsAfterBody {
			if let parameter {
				// The first turn runs before any condition has a value.
				let undefined = builder.constant(typeObject: .mu)
				builder.emit(.loadConst, parameter.register, undefined)
			}
		} else {
			builder.emitJump(to: test)
		}

		builder.bind(body)
		let inner = nextRegister
		let scratch = try allocate(at: position)
		var placed: [String: Register] = [:]
		if let parameter {
			placed[parameter.variable.text] = parameter.register
		}
		try emitBlock(loop.body, placing: placed, into: scratch, &runtime)
		release(to: inner)

		builder.bind(test)
		setLine(loop.condition.range.lowerBound)
		if let parameter {
			let value = try allocate(at: position)
			try emitExpression(loop.condition, into: value, &runtime)
			emitArrowArgument(parameter.variable, from: value, into: parameter.register)
			builder.emitJump(goesOn ? .jumpIfTrue : .jumpIfFalse, value, to: body)
		} else {
			try emitBranch(on: loop.condition, to: body, when: goesOn, &runtime)
		}
		builder.emit(.loadNil, target)
		release(to: mark)
	}

	// MARK: for

	// The registers and labels of a `for` loop between its head and its
	// tail.
	struct ForLoopState {
		let mark: Int
		// The positional object the loop walks, the number of its slots
		// and the number of the turn.
		let list: Register
		let count: Register
		let index: Register
		// The slot of the turn as it is stored: the container of an array
		// element, so that the body can assign to it.
		let element: Register
		let body: Label
		let test: Label
	}

	// The head of a `for` loop: everything up to the point where the slot
	// of the turn is in its register.
	//
	// The loop walks a positional object by index, with the instructions
	// of any other code: no closure is made and nothing is called per
	// turn. The number of turns is read once, before the first.
	mutating func emitForHead(_ source: Expr, at position: Int, _ runtime: inout Runtime) throws -> ForLoopState {
		let mark = nextRegister
		let list = try allocate(at: position)
		let count = try allocate(at: position)
		let index = try allocate(at: position)
		let element = try allocate(at: position)
		// As it is: a variable with `$` is one turn, whatever it holds.
		try emitExpression(source, into: list, &runtime)
		setLine(position)
		builder.emitCallNative(runtime.intrinsics.forSource, list, argumentCount: 1)
		builder.emit(.move, count, list)
		builder.emitCallNative(runtime.intrinsics.forCount, count, argumentCount: 1)
		builder.emitLoadInt(index, 0)
		let body = builder.newLabel()
		let test = builder.newLabel()
		builder.emitJump(to: test)
		builder.bind(body)
		builder.emit(.atPos, element, list, index)
		return ForLoopState(mark: mark, list: list, count: count, index: index, element: element, body: body, test: test)
	}

	mutating func emitForTail(_ state: ForLoopState, into target: Register) {
		builder.emit(.addImm, state.index, state.index, immediate: 1)
		builder.bind(state.test)
		builder.emitJump(.jumpIfLt, state.index, state.count, to: state.body)
		builder.emit(.loadNil, target)
		release(to: state.mark)
	}

	// `for`. Without an arrow the slot of the turn is `$_` in the body:
	// the element itself, which an assignment changes. With an arrow the
	// parameter gets the value, which cannot be assigned to.
	mutating func emitForLoop(_ loop: ForLoop, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let state = try emitForHead(loop.source, at: position, &runtime)
		let scratch = try allocate(at: position)
		if let signature = loop.signature {
			try emitArrowBlock(loop.body, signature: signature, argument: state.element, into: scratch, &runtime)
		} else {
			pushTopic(state.element)
			try emitBlock(loop.body, into: scratch, &runtime)
			popTopic()
		}
		emitForTail(state, into: target)
	}

	// MARK: Statement modifiers

	// The statement of a modified statement, under its condition if it has
	// one, for its effect.
	mutating func emitGuardedStatement(_ modified: ModifiedStatement, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let scratch = try allocate(at: modified.body.range.lowerBound)
		if let condition = modified.condition {
			let skip = builder.newLabel()
			try emitBranch(on: condition.expression, to: skip, when: condition.keyword == .unless, &runtime)
			try emitStatement(modified.body, into: scratch, &runtime)
			builder.bind(skip)
		} else {
			try emitStatement(modified.body, into: scratch, &runtime)
		}
		release(to: mark)
	}

	// A statement with modifiers. No scope is opened: what the statement
	// declares belongs to the scope around it. With a condition and a
	// loop, the loop is the outer one. A bare block as the statement runs
	// on every turn, like any block that is a statement.
	mutating func emitModified(_ modified: ModifiedStatement, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let loop = modified.loop else {
			guard let condition = modified.condition else {
				try emitStatement(modified.body, into: target, &runtime)
				return
			}
			let skip = builder.newLabel()
			let end = builder.newLabel()
			try emitBranch(on: condition.expression, to: skip, when: condition.keyword == .unless, &runtime)
			try emitStatement(modified.body, into: target, &runtime)
			builder.emitJump(to: end)
			builder.bind(skip)
			// The statement did not run: the value is the empty slip.
			let empty = builder.constant(rooted: runtime.emptyValue)
			builder.emit(.loadConst, target, empty)
			builder.bind(end)
			return
		}
		switch loop.keyword {
		case .for:
			let state = try emitForHead(loop.expression, at: loop.keywordRange.lowerBound, &runtime)
			// The condition sees the topic of the turn too.
			pushTopic(state.element)
			try emitGuardedStatement(modified, &runtime)
			popTopic()
			emitForTail(state, into: target)
		case .while, .until:
			let body = builder.newLabel()
			let test = builder.newLabel()
			builder.emitJump(to: test)
			builder.bind(body)
			try emitGuardedStatement(modified, &runtime)
			builder.bind(test)
			try emitBranch(on: loop.expression, to: body, when: loop.keyword == .while, &runtime)
			builder.emit(.loadNil, target)
		case .if, .unless:
			throw internalError("A condition in the place of a loop modifier", at: position)
		}
	}
}
