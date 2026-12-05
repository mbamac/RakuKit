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
	mutating func emitWhileLoop(_ loop: WhileLoop, label: Value? = nil, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let body = builder.newLabel()
		let test = builder.newLabel()
		let done = builder.newLabel()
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
		// `redo` starts the turn again without asking the condition,
		// `next` goes on to the condition, `last` past it.
		enterLoop(label: label, redo: body, next: test, last: done)
		let inner = nextRegister
		let scratch = try allocate(at: position)
		var placed: [String: Register] = [:]
		if let parameter {
			placed[parameter.variable.text] = parameter.register
		}
		try emitBlock(loop.body, placing: placed, into: scratch, &runtime)
		release(to: inner)

		builder.bind(test)
		leaveLoop(from: body, to: test)
		setLine(loop.condition.range.lowerBound)
		if let parameter {
			let value = try allocate(at: position)
			try emitExpression(loop.condition, into: value, &runtime)
			emitArrowArgument(parameter.variable, from: value, into: parameter.register)
			builder.emitJump(goesOn ? .jumpIfTrue : .jumpIfFalse, value, to: body)
		} else {
			try emitBranch(on: loop.condition, to: body, when: goesOn, &runtime)
		}
		builder.bind(done)
		builder.emit(.loadNil, target)
		release(to: mark)
	}

	// MARK: Loop control

	// Makes a loop the innermost one for the code generated until
	// `leaveLoop`: its body. The labels are the three places loop control
	// continues at.
	mutating func enterLoop(label: Value?, redo: Label, next: Label, last: Label) {
		loops.append(LoopContext(label: label, redo: redo, next: next, last: last, controlHandlers: openControlHandlers))
	}

	// Ends the body of the innermost loop and gives the range of its
	// instructions the handlers of the loop: a `next`, `last` or `redo`
	// thrown from a frame further in, or from under a `CONTROL` block of
	// this frame that let it pass, continues where a jump from the body
	// would have gone. The entries are data of the code object: a loop
	// nobody throws to never looks at them.
	mutating func leaveLoop(from start: Label, to end: Label) {
		guard let loop = loops.popLast() else {
			return
		}
		var label: Constant?
		if let object = loop.label {
			label = builder.constant(rooted: object)
		}
		builder.addLoopHandler(from: start, to: end, target: loop.next, categories: .next, label: label)
		builder.addLoopHandler(from: start, to: end, target: loop.last, categories: .last, label: label)
		builder.addLoopHandler(from: start, to: end, target: loop.redo, categories: .redo, label: label)
	}

	// `next`, `last` and `redo` written in the body of a loop that runs in
	// the same frame are jumps: nothing is thrown and nothing is looked
	// for. The loop meant is the innermost one or, with a label, the one
	// the label names.
	//
	// Returns false, having emitted nothing, when the jump has to be
	// thrown instead, by a call of the routine: the loop is not in this
	// frame (the code is a block used as a value, a routine called from
	// the loop, a handler block), there is none at all, a `CONTROL` block
	// between here and the loop has to see the jump, or the argument is
	// not a label known while compiling.
	mutating func emitLoopJump(_ name: String, _ arguments: [Expr], at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		var wanted: Value?
		if arguments.count == 1 {
			guard case .label(let labelName) = arguments[0].kind,
				let object = labelObject(labelName.text, usedAt: arguments[0].range.lowerBound, &runtime)
			else {
				return false
			}
			wanted = object
		} else if !arguments.isEmpty {
			return false
		}
		var found: LoopContext?
		var index = loops.count - 1
		while index >= 0 {
			if wanted == nil || loops[index].label == wanted {
				found = loops[index]
				break
			}
			index -= 1
		}
		guard let loop = found, loop.controlHandlers == openControlHandlers else {
			return false
		}
		setLine(position)
		switch name {
		case "next":
			builder.emitJump(to: loop.next)
		case "last":
			builder.emitJump(to: loop.last)
		default:
			builder.emitJump(to: loop.redo)
		}
		// Never reached; the register has a value for whatever reads it.
		builder.emit(.loadNil, target)
		return true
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
		// The step to the next element, where a turn that ends early goes
		// on, and the first instruction after the loop.
		let step: Label
		let done: Label
	}

	// The head of a `for` loop: everything up to the point where the slot
	// of the turn is in its register.
	//
	// The loop walks a positional object by index, with the instructions
	// of any other code: no closure is made and nothing is called per
	// turn. The number of turns is read once, before the first.
	//
	// From the head to the tail the loop is the innermost one. A turn
	// that starts again reads its slot again, which is the same slot.
	mutating func emitForHead(_ source: Expr, label: Value? = nil, at position: Int, _ runtime: inout Runtime) throws -> ForLoopState {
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
		let step = builder.newLabel()
		let done = builder.newLabel()
		builder.emitJump(to: test)
		builder.bind(body)
		builder.emit(.atPos, element, list, index)
		enterLoop(label: label, redo: body, next: step, last: done)
		return ForLoopState(mark: mark, list: list, count: count, index: index, element: element, body: body, test: test, step: step, done: done)
	}

	mutating func emitForTail(_ state: ForLoopState, into target: Register) {
		builder.bind(state.step)
		leaveLoop(from: state.body, to: state.step)
		builder.emit(.addImm, state.index, state.index, immediate: 1)
		builder.bind(state.test)
		builder.emitJump(.jumpIfLt, state.index, state.count, to: state.body)
		builder.bind(state.done)
		builder.emit(.loadNil, target)
		release(to: state.mark)
	}

	// `for`. Without an arrow the slot of the turn is `$_` in the body:
	// the element itself, which an assignment changes. With an arrow the
	// parameter gets the value, which cannot be assigned to.
	mutating func emitForLoop(_ loop: ForLoop, label: Value? = nil, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if let signature = loop.signature, !isSinglePlainParameter(signature) {
			try emitForLoopBinding(loop, signature, label: label, at: position, into: target, &runtime)
			return
		}
		let state = try emitForHead(loop.source, label: label, at: position, &runtime)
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

	// Tells whether the signature after an arrow is one variable and
	// nothing else: the case a loop handles with one instruction per turn.
	func isSinglePlainParameter(_ signature: Signature) -> Bool {
		guard signature.parameters.count == 1, let parameter = signature.parameters.first else {
			return false
		}
		return parameter.kind == .positional && !parameter.isOptional && parameter.defaultValue == nil
			&& parameter.traits.isEmpty && parameter.type == nil && parameter.variable != nil
			&& parameter.variable?.twigil == nil
	}

	// `for` with a block that takes several elements a turn, or whose
	// parameters are more than plain variables.
	//
	// The block still runs in the frame of the loop: a turn takes as many
	// slots as the block has parameters and puts each into the register
	// of its parameter, by the rules of a routine's parameters. When the
	// elements run out in the middle of a turn, a parameter that may be
	// left out gets its default, and one that may not ends the loop with
	// the failure of a call with too few arguments. A block that takes
	// nothing cannot be given an element at all.
	//
	// A turn that starts again keeps what its parameters were bound to.
	mutating func emitForLoopBinding(_ loop: ForLoop, _ signature: Signature, label: Value? = nil, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let parameters = signature.parameters
		var required = 0
		for parameter in parameters {
			guard parameter.kind == .positional, parameter.variable?.twigil == nil else {
				throw notYetImplemented("Parameters of a loop's block other than positional ones", at: parameter.range.lowerBound)
			}
			// The loop binds its parameters itself and checks no
			// conditions.
			guard !isConstrained(parameter, runtime), parameter.typeCapture == nil else {
				throw notYetImplemented("A condition on a parameter of a loop's block", at: parameter.range.lowerBound)
			}
			if !parameter.isOptional {
				required += 1
			}
		}
		let mark = nextRegister
		let list = try allocate(at: position)
		let count = try allocate(at: position)
		let index = try allocate(at: position)
		try emitExpression(loop.source, into: list, &runtime)
		setLine(position)
		builder.emitCallNative(runtime.intrinsics.forSource, list, argumentCount: 1)
		builder.emit(.move, count, list)
		builder.emitCallNative(runtime.intrinsics.forCount, count, argumentCount: 1)
		builder.emitLoadInt(index, 0)

		if parameters.isEmpty {
			let done = builder.newLabel()
			builder.emitJump(.jumpIfNotLt, index, count, to: done)
			try emitWrongElementCount(fewest: 0, most: 0, got: 1, at: position, &runtime)
			builder.bind(done)
			builder.emit(.loadNil, target)
			release(to: mark)
			return
		}

		// The registers of the parameters live as long as the loop.
		let homes = try allocate(parameters.count, at: position)
		let place = try allocate(at: position)
		let element = try allocate(at: position)
		let body = builder.newLabel()
		let test = builder.newLabel()
		builder.emitJump(to: test)
		builder.bind(body)

		// The parameters become names of the block's scope one by one, so
		// that a default value sees the ones in front of it.
		let scope = loop.body.scope
		scopeChain.append(scope)
		variableRegisters[scope] = [:]
		for (offset, parameter) in parameters.enumerated() {
			let home = homes.advanced(by: offset)
			setLine(parameter.range.lowerBound)
			if offset == 0 {
				// The test of the loop has made sure there is one.
				builder.emit(.atPos, element, list, index)
			} else {
				let present = builder.newLabel()
				let bind = builder.newLabel()
				builder.emit(.addImm, place, index, immediate: offset)
				builder.emitJump(.jumpIfLt, place, count, to: present)
				if let value = parameter.defaultValue {
					try emitExpression(value, into: element, &runtime)
				} else if parameter.isOptional {
					let type = try parameterType(parameter, runtime) ?? .mu
					let undefined = builder.constant(typeObject: type)
					builder.emit(.loadConst, element, undefined)
				} else {
					try emitWrongElementCount(fewest: required, most: parameters.count, got: offset, at: parameter.range.lowerBound, &runtime)
				}
				builder.emitJump(to: bind)
				builder.bind(present)
				builder.emit(.atPos, element, list, place)
				builder.bind(bind)
			}
			if let type = try parameterType(parameter, runtime) {
				let inner = nextRegister
				let window = try allocate(3, at: parameter.range.lowerBound)
				builder.emit(.move, window, element)
				let wanted = builder.constant(typeObject: type)
				builder.emit(.loadConst, window.advanced(by: 1), wanted)
				let name = builder.constant(string: parameter.variable?.text ?? "")
				builder.emit(.loadConst, window.advanced(by: 2), name)
				builder.emitCallNative(runtime.intrinsics.checkParameterType, window, argumentCount: 3)
				release(to: inner)
			}
			try emitParameterValue(parameter, from: element, into: home, scope: scope, &runtime)
			if let variable = parameter.variable {
				variableRegisters[scope]?[variable.text] = home
			}
		}
		let placed = variableRegisters[scope] ?? [:]
		scopeChain.removeLast()

		let again = builder.newLabel()
		let step = builder.newLabel()
		let done = builder.newLabel()
		builder.bind(again)
		enterLoop(label: label, redo: again, next: step, last: done)
		let scratch = try allocate(at: position)
		try emitBlock(loop.body, placing: placed, into: scratch, &runtime)

		builder.bind(step)
		leaveLoop(from: again, to: step)
		builder.emit(.addImm, index, index, immediate: parameters.count)
		builder.bind(test)
		builder.emitJump(.jumpIfLt, index, count, to: body)
		builder.bind(done)
		builder.emit(.loadNil, target)
		release(to: mark)
	}

	// Emits the failure of a turn that cannot give the block of a loop the
	// elements it takes.
	mutating func emitWrongElementCount(fewest: Int, most: Int, got: Int, at position: Int, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(3, at: position)
		builder.emitLoadInt(window, Int64(fewest))
		builder.emitLoadInt(window.advanced(by: 1), Int64(most))
		builder.emitLoadInt(window.advanced(by: 2), Int64(got))
		builder.emitCallNative(runtime.intrinsics.wrongElementCount, window, argumentCount: 3)
		release(to: mark)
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
			let done = builder.newLabel()
			builder.emitJump(to: test)
			builder.bind(body)
			enterLoop(label: nil, redo: body, next: test, last: done)
			try emitGuardedStatement(modified, &runtime)
			builder.bind(test)
			leaveLoop(from: body, to: test)
			try emitBranch(on: loop.expression, to: body, when: loop.keyword == .while, &runtime)
			builder.bind(done)
			builder.emit(.loadNil, target)
		case .given:
			// One turn, with the value as the topic; the condition sees
			// the topic too. The value of the statement is its own.
			let mark = nextRegister
			let topic = try allocate(at: loop.keywordRange.lowerBound)
			try emitExpression(loop.expression, into: topic, &runtime)
			pushTopic(topic)
			if let condition = modified.condition {
				let skip = builder.newLabel()
				let end = builder.newLabel()
				try emitBranch(on: condition.expression, to: skip, when: condition.keyword == .unless, &runtime)
				try emitStatement(modified.body, into: target, &runtime)
				builder.emitJump(to: end)
				builder.bind(skip)
				let empty = builder.constant(rooted: runtime.emptyValue)
				builder.emit(.loadConst, target, empty)
				builder.bind(end)
			} else {
				try emitStatement(modified.body, into: target, &runtime)
			}
			popTopic()
			release(to: mark)
		case .if, .unless:
			throw internalError("A condition in the place of a loop modifier", at: position)
		}
	}
}
