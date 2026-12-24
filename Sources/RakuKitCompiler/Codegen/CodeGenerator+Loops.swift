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
		try refuseUnsupportedForms(of: signature, runsInPlace: true)
		guard let parameter = signature.parameters.first else {
			return nil
		}
		guard signature.parameters.count == 1 else {
			throw notYetImplemented("Blocks with more than one parameter", at: signature.parameters[1].range.lowerBound)
		}
		// One rule for what a plain variable is, here and in `for`: nothing
		// a parameter can be written with is passed over in silence.
		guard isSinglePlainParameter(signature), let variable = parameter.variable else {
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
	//
	// One plain variable gets the value with one instruction. Any other
	// signature is bound as that of a call is, with the value as the one
	// positional argument; see `emitArrowBlockBinding`. A block that takes
	// nothing is handed nothing.
	mutating func emitArrowBlock(_ block: Block, signature: Signature?, argument: Register, into target: Register, _ runtime: inout Runtime) throws {
		// The placeholder variables of a block without an arrow are its
		// signature.
		let written = signature ?? block.implicitSignature
		if let written, !written.parameters.isEmpty, !isSinglePlainParameter(written) {
			try emitArrowBlockBinding(block, written, argument: argument, into: target, &runtime)
			return
		}
		let mark = nextRegister
		var placed: [String: Register] = [:]
		if let written {
			try refuseUnsupportedForms(of: written)
			if let variable = written.parameters.first?.variable {
				let parameter = try allocate(at: variable.range.lowerBound)
				emitArrowArgument(variable, from: argument, into: parameter)
				placed[variable.text] = parameter
			}
		}
		CodeGenerator.placeWrittenPlaceholders(of: block, in: &placed)
		let outerBlockIsUnread = blockValueIsUnread
		if let written {
			blockValueIsUnread = !readsBodyValue(written, !outerBlockIsUnread)
		}
		try emitBlock(block, placing: placed, into: target, &runtime)
		blockValueIsUnread = outerBlockIsUnread
		if let written {
			try emitInPlaceReturn(written, target, &runtime)
		}
		release(to: mark)
	}

	// A block of a statement whose signature is more than one plain
	// variable (`if $x -> *@a`, `given $p -> (:$key, :$value)`,
	// `with f() -> Int:D $n where * > 0`): the value is bound to the
	// signature the way the one positional argument of a call is, in the
	// running frame, and every parameter is finished as at the start of a
	// routine. The registers of the parameters live as long as the block.
	@inline(never)
	mutating func emitArrowBlockBinding(_ block: Block, _ signature: Signature, argument: Register, into target: Register, _ runtime: inout Runtime) throws {
		let position = signature.range.lowerBound
		try refuseUnsupportedForms(of: signature)
		// The signature is read as what stands in the block.
		scopeChain.append(block.scope)
		let code = try compileSignatureDescriptor(signature, ofBlock: true, &runtime)
		scopeChain.removeLast()
		let descriptor = builder.constant(rooted: .object(code))
		let mark = nextRegister
		let window = try allocate(max(signature.parameters.count, 3), at: position)
		// One value: see `CoreControl.bindInPlace`.
		builder.emitLoadInt(window.advanced(by: 1), -2)
		builder.emit(.move, window.advanced(by: 2), argument)
		let scope = block.scope
		scopeChain.append(scope)
		variableRegisters[scope] = [:]
		try emitWholeBinding(signature, descriptor, window: window, argumentCount: 3, scope: scope, at: position, &runtime)
		var placed = variableRegisters[scope] ?? [:]
		CodeGenerator.placeWrittenPlaceholders(of: block, in: &placed)
		scopeChain.removeLast()
		let outerBlockIsUnread = blockValueIsUnread
		blockValueIsUnread = !readsBodyValue(signature, !outerBlockIsUnread)
		try emitBlock(block, placing: placed, into: target, &runtime)
		blockValueIsUnread = outerBlockIsUnread
		try emitInPlaceReturn(signature, target, &runtime)
		release(to: mark)
	}

	// Binds the values in a window of registers to a signature as a whole
	// and finishes its parameters, in the running frame. The caller has
	// put the number that says how many values there are into the second
	// register of the window and the values behind it; the window is at
	// least as long as the signature has parameters, and afterwards
	// register `i` of it is the home of parameter `i`. The parameters
	// become names of `scope`, which the caller has made the innermost.
	@inline(never)
	mutating func emitWholeBinding(
		_ signature: Signature,
		_ descriptor: Constant,
		window: Register,
		argumentCount: Int,
		scope: ScopeID,
		at position: Int,
		_ runtime: inout Runtime
	) throws {
		builder.emit(.loadConst, window, descriptor)
		setLine(position)
		builder.emitCallNative(runtime.intrinsics.checkParameterType, window, argumentCount: argumentCount)
		for (index, parameter) in signature.parameters.enumerated() {
			try emitBoundParameter(
				parameter,
				window.advanced(by: index),
				scope: scope,
				ofBlock: true,
				isCandidate: false,
				dispatchRecord: nil,
				descriptor: nil,
				startsRoutine: false,
				&runtime
			)
		}
	}

	// Tells whether the value of the body of a block that runs where it
	// stands is read. A block that says what it returns whatever its body
	// does gives the value of its body to nobody; one that says of which
	// type its value is has that value looked at, whoever reads it.
	func readsBodyValue(_ signature: Signature, _ isRead: Bool) -> Bool {
		if signature.returnValue != nil {
			return false
		}
		return isRead || signature.returnType != nil
	}

	// What a block that runs where it stands does with its value when its
	// signature says what it returns: a value written there takes the
	// place of the value of the body, and a type written there is asked of
	// it, as at the end of a routine. `value` holds the value of the body.
	@inline(never)
	mutating func emitInPlaceReturn(_ signature: Signature, _ value: Register, _ runtime: inout Runtime) throws {
		if let returned = signature.returnValue {
			if let variable = returned.variable {
				// The variable belongs to the scope of the block, which
				// has been left by now.
				throw notYetImplemented("The variable '\(variable.text)' as the return value of a block that runs where it stands", at: returned.range.lowerBound)
			}
			try emitReturnValue(returned, into: value, &runtime)
		} else if let type = signature.returnType {
			try emitReturnTypeCheck(value, type, at: signature.range.lowerBound, &runtime)
		}
	}

	// A placeholder variable is known in its block under the name it is
	// written with, twigil included, as well as under the name of the
	// parameter it stands for: both get the register of the parameter.
	static func placeWrittenPlaceholders(of block: Block, in placed: inout [String: Register]) {
		for placeholder in block.placeholders {
			if let plain = placeholder.parameter.variable?.text, let home = placed[plain] {
				placed[placeholder.written.text] = home
			}
		}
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
			if !branch.keyword.testsDefinedness {
				// A test of truth looks at a `Failure` without using
				// it; `with` and its kin use it.
				fatalExemptPosition = branch.condition.range.lowerBound
			}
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
	// statement of a routine it gives `Nil`. Where its value is read
	// (`collecting`) it gives the values of its turns; see
	// `beginLoopValues`.
	mutating func emitWhileLoop(_ loop: WhileLoop, label: Value? = nil, collecting: Bool = false, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let values = try beginLoopValues(collecting, at: position, &runtime)
		let body = builder.newLabel()
		let test = builder.newLabel()
		let done = builder.newLabel()
		// The truth of the condition that keeps the loop going.
		let goesOn = loop.keyword == .while

		// With an arrow the body gets the value of the condition; the
		// register of the parameter lives as long as the loop.
		var parameter: (variable: Variable, register: Register)? = nil
		if let signature = loop.signature ?? loop.body.implicitSignature, let variable = try arrowParameter(signature) {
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
		let scratch = try values?.advanced(by: 1) ?? allocate(at: position)
		var placed: [String: Register] = [:]
		if let parameter {
			placed[parameter.variable.text] = parameter.register
		}
		CodeGenerator.placeWrittenPlaceholders(of: loop.body, in: &placed)
		try emitLoopBody(loop.body, placing: placed, valueIsRead: values != nil, into: scratch, &runtime)
		// A turn that ends early gives no value: `next` goes past this.
		emitCollectTurn(values, asValue: true, at: position, &runtime)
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
		emitLoopValue(values, asSeq: true, at: position, into: target, &runtime)
		release(to: mark)
	}

	// MARK: Loop control

	// Makes a loop the innermost one for the code generated until
	// `leaveLoop`: its body. The labels are the three places loop control
	// continues at.
	mutating func enterLoop(label: Value?, redo: Label, next: Label, last: Label) {
		loops.append(
			LoopContext(
				label: label, redo: redo, next: next, last: last, controlHandlers: openControlHandlers,
				leavingDepth: leavingScopes.count, phaseFlag: pendingLoopFlag))
		pendingLoopFlag = nil
		loopBodyIsNext = true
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
		// A loop whose turns run no block has no body to take the word.
		loopBodyIsNext = false
		if let flag = loop.phaseFlag, let last = loop.lastPhase {
			// The `LAST` phasers of the body wait for the code behind the
			// loop; see `emitFinishedLoopPhases`.
			finishedLoopPhases.append((flag: flag, section: last.section, resume: last.resume, depth: enclosing.count))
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
			if let phase = loop.nextPhase {
				// The `NEXT` phasers of the body come first.
				emitJumpLeaving(to: phase.label, from: phase.leavingDepth)
			} else {
				emitJumpLeaving(to: loop.next, from: loop.leavingDepth)
			}
		case "last":
			emitJumpLeaving(to: loop.last, from: loop.leavingDepth)
		default:
			emitJumpLeaving(to: loop.redo, from: loop.leavingDepth)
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
	// turn. The number of turns is read before the first, and again when
	// they have run out (`emitForRecount`).
	//
	// From the head to the tail the loop is the innermost one. A turn
	// that starts again goes on with the slot it has.
	//
	// `readsValue` says that the body gets the value of the turn and not
	// the slot (one plain parameter): an array whose elements have no
	// containers then gives the value without a container for it.
	// `keepsNoElement` says that the body stores into its topic and keeps
	// it nowhere (`CodeGenerator.topicUse`): such an array then hands out
	// one container for every turn.
	mutating func emitForHead(
		_ source: Expr, label: Value? = nil, readsValue: Bool = false, keepsNoElement: Bool = false, at position: Int,
		_ runtime: inout Runtime
	) throws -> ForLoopState {
		let mark = nextRegister
		let list = try allocate(at: position)
		let count = try allocate(at: position)
		let index = try allocate(at: position)
		let element = try allocate(at: position)
		// As it is: a variable with `$` is one turn, whatever it holds
		// (but a `Slip`, which the native that follows takes apart).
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
		if readsValue {
			builder.markElementReadAsValue(element)
		} else if keepsNoElement {
			builder.markElementOfTurn(element)
		}
		// A turn that starts again keeps its slot: taking it once more
		// would give the next value of a source that produces its values
		// on demand.
		let again = builder.newLabel()
		builder.bind(again)
		enterLoop(label: label, redo: again, next: step, last: done)
		return ForLoopState(mark: mark, list: list, count: count, index: index, element: element, body: body, test: test, step: step, done: done)
	}

	// When the test of a `for` loop finds no slot left, the number of
	// slots is read once more: an array the body added elements to goes
	// on with them. A loop pays for this once, on its way out.
	mutating func emitForRecount(list: Register, count: Register, index: Register, body: Label, _ runtime: inout Runtime) {
		builder.emit(.move, count, list)
		builder.emitCallNative(runtime.intrinsics.forCount, count, argumentCount: 1)
		builder.emitJump(.jumpIfLt, index, count, to: body)
	}

	mutating func emitForTail(_ state: ForLoopState, into target: Register, _ runtime: inout Runtime) {
		builder.bind(state.step)
		leaveLoop(from: state.body, to: state.step)
		builder.emit(.addImm, state.index, state.index, immediate: 1)
		builder.bind(state.test)
		builder.emitJump(.jumpIfLt, state.index, state.count, to: state.body)
		emitForRecount(list: state.list, count: state.count, index: state.index, body: state.body, &runtime)
		builder.bind(state.done)
		emitFinishedLoopPhases()
		builder.emit(.loadNil, target)
		release(to: state.mark)
	}

	// `for`. Without an arrow the slot of the turn is `$_` in the body:
	// the element itself, which an assignment changes. With an arrow the
	// parameter gets the value, which cannot be assigned to.
	mutating func emitForLoop(_ loop: ForLoop, label: Value? = nil, collecting: Bool = false, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		// The placeholder variables of a body without an arrow are its
		// signature.
		let signature = loop.signature ?? loop.body.implicitSignature
		if let signature, !isSinglePlainParameter(signature) {
			try emitForLoopBinding(loop, signature, label: label, collecting: collecting, at: position, into: target, &runtime)
			return
		}
		let mark = nextRegister
		let values = try beginLoopValues(collecting, at: position, &runtime)
		// One plain parameter gets the value of the turn, which cannot be
		// assigned to: the element is read for its value alone.
		var readsValue = signature?.parameters.first?.variable?.sigil == .scalar
		var keepsNoElement = false
		if signature == nil {
			// The topic: what the body does with it decides. A body that
			// only reads it gets the value; one that stores into it and
			// keeps it nowhere, and whose value nobody reads, shares one
			// container among the turns. Anything else gets the slot.
			switch CodeGenerator.topicUse(in: loop.body.statements) {
			case .reads:
				readsValue = true
			case .writes:
				keepsNoElement = values == nil
			case .unknown:
				break
			}
		}
		let state = try emitForHead(
			loop.source, label: label, readsValue: readsValue, keepsNoElement: keepsNoElement, at: position, &runtime)
		let scratch = try values?.advanced(by: 1) ?? allocate(at: position)
		let outerBlockIsUnread = blockValueIsUnread
		if values != nil {
			// The value of the body is read: it is the value of the turn.
			blockValueIsUnread = false
		}
		if let signature {
			try emitArrowBlock(loop.body, signature: signature, argument: state.element, into: scratch, &runtime)
		} else {
			pushTopic(state.element)
			try emitBlock(loop.body, into: scratch, &runtime)
			popTopic()
		}
		blockValueIsUnread = outerBlockIsUnread
		// A turn that ends early gives no value: `next` goes past this.
		emitCollectTurn(values, at: position, &runtime)
		emitForTail(state, into: target, &runtime)
		if values != nil {
			emitLoopValue(values, asSeq: false, at: position, into: target, &runtime)
		}
		release(to: mark)
	}

	// A loop whose block takes one element a turn, in a parameter of a
	// type a junction does not have (`-> Any $x`), runs its block for
	// each value of an element that is a junction: the list the loop
	// walks is made over with those values in place of the junction.
	// Every other loop walks its elements as they are.
	@inline(never)
	mutating func emitJunctionTurns(_ parameters: [Parameter], _ list: Register, _ runtime: inout Runtime) throws {
		guard parameters.count == 1, let only = parameters.first, only.kind == .positional, only.type != nil,
			try refusesJunction(only, ofBlock: true, runtime),
			let native = runtime.findRoutine(Runtime.junctionTurnsRoutineName)
		else {
			return
		}
		builder.emitCallNative(native, list, argumentCount: 1)
	}

	// Tells whether the signature after an arrow is one variable and
	// nothing else: the case a loop handles with one instruction per turn.
	// Whatever else a parameter can be written with has to be asked here:
	// this way passes over it without a word.
	func isSinglePlainParameter(_ signature: Signature) -> Bool {
		guard signature.parameters.count == 1, let parameter = signature.parameters.first else {
			return false
		}
		return parameter.kind == .positional && !parameter.isOptional && parameter.defaultValue == nil
			&& parameter.traits.isEmpty && parameter.type == nil && parameter.variable != nil
			&& parameter.variable?.twigil == nil
			&& parameter.typeCapture == nil && parameter.constraints.isEmpty && parameter.shape.isEmpty
			&& parameter.subSignature == nil && parameter.codeSignature == nil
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
	// A turn that starts again (`redo`) binds its parameters again from what
	// they were bound from: an `is copy` parameter gets a new copy of its
	// element. A default value computed for a missing element is not
	// computed again, and a parameter that collects keeps its array.
	//
	// What a parameter asks of its element is asked by the rules of a
	// call, and by the code of a call: the type, the sigil and whether the
	// value is defined by the row of the block's signature the binding of
	// a call reads (`check-parameter-type`), everything else by what the
	// start of a routine emits for a parameter (`emitBoundParameter`). A
	// parameter that asks nothing costs a turn nothing. A signature with
	// more than positional parameters is bound as a whole instead; see
	// `emitForLoopBindingWhole`.
	mutating func emitForLoopBinding(_ loop: ForLoop, _ signature: Signature, label: Value? = nil, collecting: Bool = false, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		try refuseUnsupportedForms(of: signature)
		guard bindsTurnByRows(signature) else {
			try emitForLoopBindingWhole(loop, signature, label: label, collecting: collecting, at: position, into: target, &runtime)
			return
		}
		let parameters = signature.parameters
		var required = 0
		// The last parameter may collect: alone it takes the element of
		// the turn by its rule, behind others it finds nothing left.
		var taken = parameters.count
		// Which parameters ask something of their element that the row of
		// the signature answers, and the signature as the constant the
		// check reads, made when one of them does.
		var checked: [Bool] = []
		var absentTypes: [TypeID] = []
		// The signature is read as what stands in the block: the scope of
		// the block is the innermost while it is.
		scopeChain.append(loop.body.scope)
		for (offset, parameter) in parameters.enumerated() {
			if case .slurpy = parameter.kind, !CodeGenerator.isScalarStar(parameter) {
				if offset == parameters.count - 1 {
					taken = max(parameters.count - 1, 1)
				}
				checked.append(false)
				absentTypes.append(.mu)
				continue
			}
			let info = try parameterInfo(parameter, ofBlock: true, &runtime)
			checked.append(CodeGenerator.asksOfArgument(info) || parameter.codeSignature != nil)
			absentTypes.append(info.absentType)
			if !parameter.isOptional && parameter.defaultValue == nil {
				required += 1
			}
		}
		var rows: Constant?
		if checked.contains(true) {
			let code = try compileSignatureDescriptor(signature, ofBlock: true, &runtime)
			rows = builder.constant(rooted: .object(code))
		}
		scopeChain.removeLast()
		let mark = nextRegister
		let values = try beginLoopValues(collecting, at: position, &runtime)
		let list = try allocate(at: position)
		let count = try allocate(at: position)
		let index = try allocate(at: position)
		try emitExpression(loop.source, into: list, &runtime)
		setLine(position)
		builder.emitCallNative(runtime.intrinsics.forSource, list, argumentCount: 1)
		try emitJunctionTurns(parameters, list, &runtime)
		builder.emit(.move, count, list)
		builder.emitCallNative(runtime.intrinsics.forCount, count, argumentCount: 1)
		builder.emitLoadInt(index, 0)

		if parameters.isEmpty {
			let done = builder.newLabel()
			builder.emitJump(.jumpIfNotLt, index, count, to: done)
			try emitWrongElementCount(fewest: 0, most: 0, got: 1, at: position, &runtime)
			builder.bind(done)
			emitLoopValue(values, asSeq: false, at: position, into: target, &runtime)
			release(to: mark)
			return
		}

		// The registers of the parameters live as long as the loop.
		let homes = try allocate(parameters.count, at: position)
		// What each parameter was bound from in this turn, for a turn that
		// starts again: a source that produces its values on demand hands
		// each one over only once, so the binding takes them from here then.
		// `fetching` is 1 on the way in from the test, 0 after a `redo`.
		//
		// Only a loop in whose body `redo` is written pays for this, with
		// instructions on every turn. In any other loop a `redo`, which
		// then comes from a routine the body calls, starts the body again
		// with the parameters as they are bound.
		let rebinds = TreeSurvey.calls("redo", in: loop.body.statements)
		let slots = try rebinds ? allocate(parameters.count, at: position) : homes
		let fetching = try rebinds ? allocate(at: position) : homes
		let place = try allocate(at: position)
		let body = builder.newLabel()
		let test = builder.newLabel()
		let done = builder.newLabel()
		var rebind: Label?
		builder.emitJump(to: test)
		if rebinds {
			let start = builder.newLabel()
			let binding = builder.newLabel()
			builder.bind(start)
			builder.emitLoadInt(fetching, 0)
			builder.emitJump(to: binding)
			builder.bind(body)
			builder.emitLoadInt(fetching, 1)
			builder.bind(binding)
			rebind = start
		} else {
			builder.bind(body)
		}

		// The parameters become names of the block's scope one by one, so
		// that a default value sees the ones in front of it.
		//
		// A source that produces its values on demand has no count: the
		// instruction that takes an element finds out that there is none,
		// and says so the way `last` does. Each such instruction has a
		// handler of its own, since the turn is not in the body yet: for
		// the first element of a turn the loop is over, for a later one
		// the element is missing, as it is past the end of a list.
		let scope = loop.body.scope
		scopeChain.append(scope)
		variableRegisters[scope] = [:]
		for (offset, parameter) in parameters.enumerated() {
			let home = homes.advanced(by: offset)
			let slot = slots.advanced(by: offset)
			// The element is taken straight into the register of its
			// parameter, and made there into what the parameter holds.
			let element = home
			var reuse: Label?
			if rebinds {
				reuse = builder.newLabel()
			}
			setLine(parameter.range.lowerBound)
			// The check of the element against the row of the parameter:
			// behind every place that gives the parameter a value that has
			// not been checked yet.
			let row = checked[offset] ? rows : nil
			if case .slurpy(let slurpy) = parameter.kind, !CodeGenerator.isScalarStar(parameter) {
				// After a `redo` the array of the turn is kept as it is.
				if let reuse {
					builder.emitJump(.jumpIfFalse, fetching, to: reuse)
				}
				try emitLoopSlurpy(
					slurpy, parameter, takesElement: offset == 0, list: list, index: index, into: home, scope: scope, exhausted: done, &runtime)
				if let reuse {
					builder.bind(reuse)
				}
				continue
			}
			if let reuse {
				builder.emitJump(.jumpIfFalse, fetching, to: reuse)
			}
			if offset == 0 {
				// The test of the loop has made sure there is one, when
				// the source has a count.
				let fetch = builder.newLabel()
				let fetched = builder.newLabel()
				builder.bind(fetch)
				builder.emit(.atPos, element, list, index)
				builder.bind(fetched)
				builder.addLoopHandler(from: fetch, to: fetched, target: done, categories: .last)
				try emitRowCheck(element, row, offset, at: parameter.range.lowerBound, &runtime)
			} else {
				let present = builder.newLabel()
				let missing = builder.newLabel()
				let fetched = builder.newLabel()
				let bind = builder.newLabel()
				builder.emit(.addImm, place, index, immediate: offset)
				builder.emitJump(.jumpIfLt, place, count, to: present)
				builder.bind(missing)
				if let value = parameter.defaultValue {
					try emitExpression(value, into: element, &runtime)
					// A default value is held to what the parameter asks,
					// like an element.
					try emitRowCheck(element, row, offset, at: parameter.range.lowerBound, &runtime)
				} else if parameter.isOptional {
					try emitMissingElement(parameter, absentTypes[offset], into: element, &runtime)
					if (parameter.variable?.sigil ?? parameter.anonymousSigil ?? .scalar) == .scalar, !parameter.subSignatureInBrackets {
						// The type object a parameter left out holds is
						// refused by one that asks for an instance.
						try emitRowCheck(element, row, offset, at: parameter.range.lowerBound, &runtime)
					}
				} else {
					try emitWrongElementCount(fewest: required, most: taken, got: offset, at: parameter.range.lowerBound, &runtime)
				}
				builder.emitJump(to: bind)
				builder.bind(present)
				builder.emit(.atPos, element, list, place)
				builder.bind(fetched)
				builder.addLoopHandler(from: present, to: fetched, target: missing, categories: .last)
				try emitRowCheck(element, row, offset, at: parameter.range.lowerBound, &runtime)
				builder.bind(bind)
			}
			if let reuse {
				let ready = builder.newLabel()
				builder.emit(.move, slot, element)
				builder.emitJump(to: ready)
				builder.bind(reuse)
				builder.emit(.move, element, slot)
				builder.bind(ready)
			}
			// From here on the parameter is one that has been bound: what
			// it holds, what a signature behind it takes apart, its
			// conditions and its name are those of a parameter at the
			// start of a routine. The registers this takes live as long
			// as the loop. The loop has seen to the default value itself.
			var bound = parameter
			bound.defaultValue = nil
			try emitBoundParameter(
				bound,
				home,
				scope: scope,
				ofBlock: true,
				isCandidate: false,
				dispatchRecord: nil,
				descriptor: nil,
				startsRoutine: false,
				&runtime
			)
		}
		var placed = variableRegisters[scope] ?? [:]
		CodeGenerator.placeWrittenPlaceholders(of: loop.body, in: &placed)
		scopeChain.removeLast()

		let again = builder.newLabel()
		let step = builder.newLabel()
		builder.bind(again)
		enterLoop(label: label, redo: rebind ?? again, next: step, last: done)
		let scratch = try values?.advanced(by: 1) ?? allocate(at: position)
		try emitLoopBody(loop.body, placing: placed, valueIsRead: readsBodyValue(signature, values != nil), into: scratch, &runtime)
		try emitInPlaceReturn(signature, scratch, &runtime)
		// A turn that ends early gives no value: `next` goes past this.
		emitCollectTurn(values, at: position, &runtime)

		builder.bind(step)
		leaveLoop(from: again, to: step)
		builder.emit(.addImm, index, index, immediate: taken)
		builder.bind(test)
		builder.emitJump(.jumpIfLt, index, count, to: body)
		emitForRecount(list: list, count: count, index: index, body: body, &runtime)
		builder.bind(done)
		emitLoopValue(values, asSeq: false, at: position, into: target, &runtime)
		release(to: mark)
	}

	// Tells whether the block of a loop takes its elements one parameter at
	// a time: every parameter takes one element by position, and the last
	// may collect what a turn hands it into a plain array. A parameter
	// passed by name, one that takes the arguments as a whole, a hash that
	// collects, and a collecting parameter that says more about itself make
	// the signature one that is bound as a whole.
	func bindsTurnByRows(_ signature: Signature) -> Bool {
		let parameters = signature.parameters
		for (offset, parameter) in parameters.enumerated() {
			switch parameter.kind {
			case .positional:
				continue
			case .slurpy:
				if CodeGenerator.isScalarStar(parameter) {
					continue
				}
				guard offset == parameters.count - 1, parameter.variable?.sigil == .array, parameter.variable?.twigil == nil,
					parameter.type == nil, parameter.traits.isEmpty, parameter.constraints.isEmpty, parameter.subSignature == nil,
					parameter.shape.isEmpty, parameter.sigilless == nil
				else {
					return false
				}
			case .named, .capture:
				return false
			}
		}
		return true
	}

	// Tells whether the row of a parameter asks anything of an argument:
	// one that takes every value as it comes is bound without a check.
	static func asksOfArgument(_ info: ParameterInfo) -> Bool {
		info.type != .mu || info.definedness != .any || info.sigil != .scalar || info.native != .none || info.checksElements
	}

	// Checks the value in a register against one parameter of a signature
	// the way the binding of a call checks an argument: `rows` is the code
	// that carries the signature, a constant, and `index` the parameter.
	// Without `rows` the parameter asks nothing, and nothing is emitted.
	@inline(never)
	mutating func emitRowCheck(_ value: Register, _ rows: Constant?, _ index: Int, at position: Int, _ runtime: inout Runtime) throws {
		guard let rows else {
			return
		}
		let mark = nextRegister
		let window = try allocate(3, at: position)
		builder.emit(.move, window, value)
		builder.emitLoadInt(window.advanced(by: 1), Int64(index))
		builder.emit(.loadConst, window.advanced(by: 2), rows)
		builder.emitCallNative(runtime.intrinsics.checkParameterType, window, argumentCount: 3)
		release(to: mark)
	}

	// What a parameter of a loop's block that may be left out holds when
	// the elements have run out: a new array or hash for `@` and `%`, as
	// the binding of a call gives one, and the type object of the type the
	// parameter holds without a value for any other.
	@inline(never)
	mutating func emitMissingElement(_ parameter: Parameter, _ absent: TypeID, into element: Register, _ runtime: inout Runtime) throws {
		var sigil = parameter.variable?.sigil ?? parameter.anonymousSigil ?? .scalar
		if parameter.subSignatureInBrackets, sigil == .scalar {
			sigil = .array
		}
		switch sigil {
		case .array:
			let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: parameter.variable?.text ?? "")
			builder.emit(.newArray, element, descriptor)
		case .hash:
			let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: parameter.variable?.text ?? "")
			builder.emit(.loadConst, element, descriptor)
			builder.emitCallNative(runtime.intrinsics.newHash, element, argumentCount: 1)
		case .scalar, .code:
			let undefined = builder.constant(typeObject: absent)
			builder.emit(.loadConst, element, undefined)
		}
	}

	// `for` with a block whose signature is more than positional
	// parameters: one passed by name, one that takes the arguments as a
	// whole (`|c`), a hash that collects, a collecting parameter with a
	// trait, a condition or a signature behind it.
	//
	// The block still runs in the frame of the loop. A turn takes as many
	// elements as the block has positional parameters, at least one, and
	// binds them to the signature as the positional arguments of a call
	// are bound, all at once (`CoreControl.bindInPlace`): too few elements
	// at the end, or an element nobody takes, fail the way such a call
	// fails. The code behind the binding finishes each parameter as the
	// start of a routine does.
	//
	// The elements of the turn stay in registers of their own, with their
	// number: a turn that starts again (`redo`) binds the same elements
	// once more.
	@inline(never)
	mutating func emitForLoopBindingWhole(
		_ loop: ForLoop,
		_ signature: Signature,
		label: Value?,
		collecting: Bool,
		at position: Int,
		into target: Register,
		_ runtime: inout Runtime
	) throws {
		let parameters = signature.parameters
		var positional = 0
		for parameter in parameters where parameter.kind == .positional || CodeGenerator.isScalarStar(parameter) {
			positional += 1
		}
		let taken = max(positional, 1)
		// The signature is read as what stands in the block.
		scopeChain.append(loop.body.scope)
		let code = try compileSignatureDescriptor(signature, ofBlock: true, &runtime)
		scopeChain.removeLast()
		let descriptor = builder.constant(rooted: .object(code))
		let mark = nextRegister
		let values = try beginLoopValues(collecting, at: position, &runtime)
		let list = try allocate(at: position)
		let count = try allocate(at: position)
		let index = try allocate(at: position)
		try emitExpression(loop.source, into: list, &runtime)
		setLine(position)
		builder.emitCallNative(runtime.intrinsics.forSource, list, argumentCount: 1)
		builder.emit(.move, count, list)
		builder.emitCallNative(runtime.intrinsics.forCount, count, argumentCount: 1)
		builder.emitLoadInt(index, 0)

		let elements = try allocate(taken, at: position)
		// How many elements the turn has, as the binding is told: -1 minus
		// their number.
		let have = try allocate(at: position)
		let place = try allocate(at: position)
		// The code that carries the signature, the number, the elements;
		// the homes of the parameters once they are bound.
		let window = try allocate(max(parameters.count, taken + 2), at: position)
		let body = builder.newLabel()
		let test = builder.newLabel()
		let done = builder.newLabel()
		let binding = builder.newLabel()
		builder.emitJump(to: test)
		builder.bind(body)
		// The test of the loop has made sure there is a first element,
		// when the source has a count. A source that produces its values
		// on demand says that there is none the way `last` does: for the
		// first element of a turn the loop is over, for a later one the
		// turn has the elements in front of it.
		let fetch = builder.newLabel()
		let fetched = builder.newLabel()
		builder.bind(fetch)
		builder.emit(.atPos, elements, list, index)
		builder.bind(fetched)
		builder.addLoopHandler(from: fetch, to: fetched, target: done, categories: .last)
		var short: [(label: Label, count: Int)] = []
		var offset = 1
		while offset < taken {
			let missing = builder.newLabel()
			let present = builder.newLabel()
			let got = builder.newLabel()
			builder.emit(.addImm, place, index, immediate: offset)
			builder.emitJump(.jumpIfNotLt, place, count, to: missing)
			builder.bind(present)
			builder.emit(.atPos, elements.advanced(by: offset), list, place)
			builder.bind(got)
			builder.addLoopHandler(from: present, to: got, target: missing, categories: .last)
			short.append((label: missing, count: offset))
			offset += 1
		}
		builder.emitLoadInt(have, Int64(-taken - 1))
		builder.emitJump(to: binding)
		for entry in short {
			builder.bind(entry.label)
			builder.emitLoadInt(have, Int64(-entry.count - 1))
			builder.emitJump(to: binding)
		}
		builder.bind(binding)
		builder.emit(.move, window.advanced(by: 1), have)
		offset = 0
		while offset < taken {
			builder.emit(.move, window.advanced(by: 2 + offset), elements.advanced(by: offset))
			offset += 1
		}
		let scope = loop.body.scope
		scopeChain.append(scope)
		variableRegisters[scope] = [:]
		try emitWholeBinding(signature, descriptor, window: window, argumentCount: taken + 2, scope: scope, at: position, &runtime)
		var placed = variableRegisters[scope] ?? [:]
		CodeGenerator.placeWrittenPlaceholders(of: loop.body, in: &placed)
		scopeChain.removeLast()

		let again = builder.newLabel()
		let step = builder.newLabel()
		builder.bind(again)
		enterLoop(label: label, redo: binding, next: step, last: done)
		let scratch = try values?.advanced(by: 1) ?? allocate(at: position)
		try emitLoopBody(loop.body, placing: placed, valueIsRead: readsBodyValue(signature, values != nil), into: scratch, &runtime)
		try emitInPlaceReturn(signature, scratch, &runtime)
		// A turn that ends early gives no value: `next` goes past this.
		emitCollectTurn(values, at: position, &runtime)

		builder.bind(step)
		leaveLoop(from: again, to: step)
		builder.emit(.addImm, index, index, immediate: taken)
		builder.bind(test)
		builder.emitJump(.jumpIfLt, index, count, to: body)
		emitForRecount(list: list, count: count, index: index, body: body, &runtime)
		builder.bind(done)
		emitLoopValue(values, asSeq: false, at: position, into: target, &runtime)
		release(to: mark)
	}

	// Gives a parameter of a loop's block that collects arguments its
	// array of the turn. The parameter that stands alone takes the element
	// of the turn, by the rule a call applies to a single argument; behind
	// other parameters it is empty. This is the loop's own binding of what
	// a call binds in `Runtime.bind`, and the two follow one rule.
	//
	// `exhausted` is where the loop ends: a source without a count has no
	// element left when the instruction that takes one says so.
	@inline(never)
	mutating func emitLoopSlurpy(
		_ slurpy: SlurpyKind,
		_ parameter: Parameter,
		takesElement: Bool,
		list: Register,
		index: Register,
		into home: Register,
		scope: ScopeID,
		exhausted: Label,
		_ runtime: inout Runtime
	) throws {
		let position = parameter.range.lowerBound
		let how: ParameterInfo.Slurp
		switch slurpy {
		case .flattening:
			how = .flattening
		case .unflattening:
			how = .unflattening
		case .singleArgument:
			how = .singleArgument
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		builder.emitLoadInt(window, Int64(how.rawValue))
		if takesElement {
			// The test of the loop has made sure there is one, when the
			// source has a count.
			let fetch = builder.newLabel()
			let fetched = builder.newLabel()
			builder.bind(fetch)
			builder.emit(.atPos, window.advanced(by: 1), list, index)
			builder.bind(fetched)
			builder.addLoopHandler(from: fetch, to: fetched, target: exhausted, categories: .last)
		}
		builder.emitCallNative(runtime.intrinsics.loopSlurpy, window, argumentCount: takesElement ? 2 : 1)
		builder.emit(.move, home, window)
		release(to: mark)
		if let variable = parameter.variable {
			variableRegisters[scope]?[variable.text] = home
		}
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

	// A statement under a condition modifier. `if` and `unless` test the
	// truth of the expression; `with` and `without` test whether its value
	// is defined, and that value is the topic of the statement; `when`
	// tests whether the topic matches the value of the expression. With
	// `emptyWhenSkipped` the target holds the empty slip when the
	// statement did not run; without it the target is then left alone.
	@inline(never)
	mutating func emitUnderCondition(
		_ condition: StatementModifier,
		_ body: Statement,
		into target: Register,
		emptyWhenSkipped: Bool,
		_ runtime: inout Runtime
	) throws {
		let skip = builder.newLabel()
		switch condition.keyword {
		case .with, .without:
			let mark = nextRegister
			let topic = try allocate(at: condition.keywordRange.lowerBound)
			// As it is: a topic that is a variable can be assigned to.
			// Where a `Failure` counts as thrown, the one asked about
			// here is thrown too: only a test of truth passes it by.
			try emitExpression(condition.expression, into: topic, &runtime)
			setLine(condition.keywordRange.lowerBound)
			if condition.keyword == .with {
				let run = builder.newLabel()
				try emitDefinedJump(topic, to: run, whenDefined: true, at: condition.keywordRange.lowerBound, &runtime)
				// Asked and found undefined: a `Failure` is handled by
				// that, which the test of its truth sees to.
				builder.emit(.toBool, target, topic)
				builder.emitJump(to: skip)
				builder.bind(run)
			} else {
				try emitDefinedJump(topic, to: skip, whenDefined: true, at: condition.keywordRange.lowerBound, &runtime)
				builder.emit(.toBool, target, topic)
			}
			pushTopic(topic)
			try emitStatement(body, into: target, &runtime)
			popTopic()
			release(to: mark)
		case .if, .unless:
			try emitBranch(on: condition.expression, to: skip, when: condition.keyword == .unless, &runtime)
			try emitStatement(body, into: target, &runtime)
		case .when:
			// The test of a `when` statement, and nothing of what such a
			// statement does after its block: the block around goes on.
			try emitTopicTest(condition.expression, at: condition.keywordRange.lowerBound, skippingTo: skip, &runtime)
			try emitStatement(body, into: target, &runtime)
		case .while, .until, .for, .given:
			throw internalError("A loop in the place of a condition modifier", at: condition.keywordRange.lowerBound)
		}
		guard emptyWhenSkipped else {
			builder.bind(skip)
			return
		}
		let end = builder.newLabel()
		builder.emitJump(to: end)
		builder.bind(skip)
		let empty = builder.constant(rooted: runtime.emptyValue)
		builder.emit(.loadConst, target, empty)
		builder.bind(end)
	}

	// `if`, `unless`, `with`, `orwith` and `without` in one statement.
	// The value of the condition tested last stays in one register for
	// the whole statement. A branch that tests whether the value is
	// defined gives it to its block as the topic, or as the parameter
	// after an arrow; the block after `else` gets it the same way when
	// the branch in front of it was one of those.
	@inline(never)
	mutating func emitConditionalTestingDefinedness(_ conditional: Conditional, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let position = conditional.branches.first?.range.lowerBound ?? 0
		let value = try allocate(at: position)
		let end = builder.newLabel()
		var lastHandsValue = false
		for branch in conditional.branches {
			let next = builder.newLabel()
			if !branch.keyword.testsDefinedness {
				// A test of truth looks at a `Failure` without using
				// it; `with` and its kin use it.
				fatalExemptPosition = branch.condition.range.lowerBound
			}
			try emitExpression(branch.condition, into: value, &runtime)
			setLine(branch.range.lowerBound)
			switch branch.keyword {
			case .if, .elsif:
				builder.emitJump(.jumpIfFalse, value, to: next)
			case .unless:
				builder.emitJump(.jumpIfTrue, value, to: next)
			case .with, .orwith:
				let run = builder.newLabel()
				try emitDefinedJump(value, to: run, whenDefined: true, at: branch.range.lowerBound, &runtime)
				// Asked and found undefined: a `Failure` is handled by
				// that, which the test of its truth sees to. The register
				// of the statement's value is written again before it is
				// read.
				builder.emit(.toBool, target, value)
				builder.emitJump(to: next)
				builder.bind(run)
			case .without:
				try emitDefinedJump(value, to: next, whenDefined: true, at: branch.range.lowerBound, &runtime)
				builder.emit(.toBool, target, value)
			}
			lastHandsValue = branch.keyword.testsDefinedness
			if branch.signature != nil || !branch.body.placeholders.isEmpty || !lastHandsValue {
				try emitArrowBlock(branch.body, signature: branch.signature, argument: value, into: target, &runtime)
			} else {
				pushTopic(value)
				try emitBlock(branch.body, into: target, &runtime)
				popTopic()
			}
			builder.emitJump(to: end)
			builder.bind(next)
		}
		if let elseBlock = conditional.elseBlock {
			if conditional.elseSignature != nil || !elseBlock.placeholders.isEmpty || !lastHandsValue {
				try emitArrowBlock(elseBlock, signature: conditional.elseSignature, argument: value, into: target, &runtime)
			} else {
				pushTopic(value)
				try emitBlock(elseBlock, into: target, &runtime)
				popTopic()
			}
		} else {
			let empty = builder.constant(rooted: runtime.emptyValue)
			builder.emit(.loadConst, target, empty)
		}
		builder.bind(end)
		release(to: mark)
	}

	// The statement of a modified statement, under its condition if it has
	// one, for its effect. Nobody reads its value: what a statement of a
	// block would be asked about a value left unread, it is asked too.
	mutating func emitGuardedStatement(_ modified: ModifiedStatement, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let scratch = try allocate(at: modified.body.range.lowerBound)
		let sinks = mayLeaveFailure(modified.body)
		if let condition = modified.condition {
			// A turn the condition skips leaves the empty slip to look
			// at, not what the register held before.
			try emitUnderCondition(condition, modified.body, into: scratch, emptyWhenSkipped: sinks, &runtime)
		} else {
			try emitStatement(modified.body, into: scratch, &runtime)
		}
		if sinks {
			try emitSink(scratch, of: modified.body, &runtime)
		}
		release(to: mark)
	}

	// A statement with modifiers. No scope is opened: what the statement
	// declares belongs to the scope around it. With a condition and a
	// loop, the loop is the outer one. A bare block as the statement runs
	// on every turn, like any block that is a statement.
	//
	// Where the value of a loop is read (`collecting`), it is the values
	// the statement gave in its turns; a turn whose condition kept the
	// statement from running gives none.
	mutating func emitModified(_ modified: ModifiedStatement, collecting: Bool = false, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if let statement = statementRunningBlock(of: modified) {
			// A block is run, or called, by the statement its modifier
			// stands for.
			loopValueIsRead = collecting
			try emitStatement(statement, into: target, &runtime)
			return
		}
		guard let loop = modified.loop else {
			guard let condition = modified.condition else {
				try emitStatement(modified.body, into: target, &runtime)
				return
			}
			// When the statement does not run, the value is the empty
			// slip.
			try emitUnderCondition(condition, modified.body, into: target, emptyWhenSkipped: true, &runtime)
			return
		}
		switch loop.keyword {
		case .for:
			let mark = nextRegister
			let values = try beginLoopValues(collecting, at: position, &runtime)
			// As for a loop with a block: what the statement does with
			// the topic decides how the element is read.
			var readsValue = false
			var keepsNoElement = false
			if modified.condition == nil {
				switch CodeGenerator.topicUse(in: [modified.body]) {
				case .reads:
					readsValue = true
				case .writes:
					keepsNoElement = values == nil
				case .unknown:
					break
				}
			}
			let state = try emitForHead(
				loop.expression, readsValue: readsValue, keepsNoElement: keepsNoElement, at: loop.keywordRange.lowerBound, &runtime)
			// The condition sees the topic of the turn too.
			pushTopic(state.element)
			try emitTurnStatement(modified, values, at: position, &runtime)
			popTopic()
			emitForTail(state, into: target, &runtime)
			if values != nil {
				emitLoopValue(values, asSeq: false, at: position, into: target, &runtime)
			}
			release(to: mark)
		case .while, .until:
			let mark = nextRegister
			let values = try beginLoopValues(collecting, at: position, &runtime)
			let body = builder.newLabel()
			let test = builder.newLabel()
			let done = builder.newLabel()
			builder.emitJump(to: test)
			builder.bind(body)
			enterLoop(label: nil, redo: body, next: test, last: done)
			try emitTurnStatement(modified, values, asValue: true, at: position, &runtime)
			builder.bind(test)
			leaveLoop(from: body, to: test)
			try emitBranch(on: loop.expression, to: body, when: loop.keyword == .while, &runtime)
			builder.bind(done)
			emitLoopValue(values, asSeq: true, at: position, into: target, &runtime)
			release(to: mark)
		case .given:
			// One turn, with the value as the topic; the condition sees
			// the topic too. The value of the statement is its own.
			let mark = nextRegister
			let topic = try allocate(at: loop.keywordRange.lowerBound)
			try emitExpression(loop.expression, into: topic, &runtime)
			pushTopic(topic)
			if let condition = modified.condition {
				try emitUnderCondition(condition, modified.body, into: target, emptyWhenSkipped: true, &runtime)
			} else {
				try emitStatement(modified.body, into: target, &runtime)
			}
			popTopic()
			release(to: mark)
		case .if, .unless, .with, .without, .when:
			throw internalError("A condition in the place of a loop modifier", at: position)
		}
	}
}
