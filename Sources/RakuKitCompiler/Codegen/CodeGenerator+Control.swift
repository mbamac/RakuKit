// The code generator: `loop`, the value of a loop that is read, `once`,
// `quietly`, and what a `when` block is left by: `proceed` and `succeed`.
//
// **The value of a loop.** A loop gives `Nil` unless somebody reads its
// value: it stands between parentheses or brackets, or behind `do` or
// `try`. Then it gives the values of its turns: a `for` loop a `List`, the
// other loops a `Seq`. The values are gathered in a list that lies in a
// register of the frame for as long as the loop runs; a turn adds what its
// body gave right behind the body, so a turn that `next` ends early adds
// nothing, and so does one that gave an empty `Slip`. A loop nobody reads
// has none of this.
//
// **once.** What `once` governs runs the first time it is reached in a
// closure, and its value is kept for every later time. What is kept
// belongs to the closure: two closures made of the same code keep their
// own. The code declares captures that are taken from nowhere
// (`CodeBuilder.captureFresh`), and every closure made of it gets new
// containers for them. The code of a unit is run once and is no closure of
// anything: there the containers are constants of the code.
//
// **quietly.** A range of instructions with a handler for warnings that
// ends them where they were given (`CodeBuilder.addResumeHandler`).
//
// **proceed and succeed.** Written in the frame of their `when` block they
// are jumps, like `next` and `last` in the frame of their loop. From a
// frame further in they are thrown, by a call of the routine, and arrive
// through the handlers `emitWhen` gives the block.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// The name the containers of `once` are listed under among the
	// captures of a function. It starts like the name of a scalar, so a
	// closure the compiler makes itself gets a container in their place;
	// no variable of a program has a space in its name.
	static let cloneCellName = "$ once"

	// MARK: The value of a loop

	// Starts gathering the values of a loop whose value is read. Returns
	// two registers that live as long as the loop: the list of the values
	// and, above it, where the body leaves the value of a turn. Nil for a
	// loop nobody reads.
	mutating func beginLoopValues(_ collecting: Bool, at position: Int, _ runtime: inout Runtime) throws -> Register? {
		pendingLoopFlag = nil
		// Meant for this loop and for none nested in it.
		let taking = loopTurnsAreTaken
		loopTurnsAreTaken = false
		if loopPhasersAreUsed {
			// Every loop starts here, in front of its first turn: the
			// register that tells whether a turn has started lives as
			// long as the loop does.
			let flag = try allocate(at: position)
			builder.emitLoadBool(flag, false)
			pendingLoopFlag = flag
		}
		guard collecting, let list = runtime.findRoutine("infix:<,>"),
			runtime.findRoutine(Runtime.loopCollectRoutineName) != nil
		else {
			return nil
		}
		let window = try allocate(2, at: position)
		setLine(position)
		builder.emitCallNative(list, window, argumentCount: 0)
		if taking {
			takenLoopWindow = (depth: enclosing.count, register: window)
		}
		return window
	}

	// Tells whether the loop whose values live in `values` hands each of
	// them over instead of keeping them (`loopTurnsAreTaken`).
	func turnsAreTaken(of values: Register) -> Bool {
		guard let taken = takenLoopWindow else {
			return false
		}
		return taken.depth == enclosing.count && taken.register == values
	}

	// Adds the value of the turn, which lies above the list, to the list.
	// A `for` loop adds it as the body left it: a variable stays the
	// variable, and shows what it holds when the values are read. The
	// other loops (`asValue`) add what it holds now.
	mutating func emitCollectTurn(_ values: Register?, asValue: Bool = false, at position: Int, _ runtime: inout Runtime) {
		guard let values, let collect = runtime.findRoutine(Runtime.loopCollectRoutineName) else {
			return
		}
		setLine(position)
		if asValue {
			builder.emit(.decont, values.advanced(by: 1), values.advanced(by: 1))
		}
		if turnsAreTaken(of: values), let take = runtime.findRoutine(Runtime.produceRWRoutineName) {
			// The loop of a lazy sequence stops here until the next value
			// is asked for; a `Slip` gives its elements where the
			// sequence takes the value in. The turn is handed to the
			// sequence of the loop itself: a `take` the body wrote is
			// for the `gather` around the loop, and passes through.
			builder.emitCallNative(take, values.advanced(by: 1), argumentCount: 1)
			return
		}
		builder.emitCallNative(collect, values, argumentCount: 2)
	}

	// The value of a loop that is over: the values of its turns, as a
	// `Seq` or as the list they were gathered in, or `Nil`.
	mutating func emitLoopValue(_ values: Register?, asSeq: Bool, at position: Int, into target: Register, _ runtime: inout Runtime) {
		emitFinishedLoopPhases()
		guard let values else {
			builder.emit(.loadNil, target)
			return
		}
		if turnsAreTaken(of: values) {
			// Every value has been handed over: the loop itself gives
			// nothing.
			takenLoopWindow = nil
			builder.emit(.loadNil, target)
			return
		}
		if asSeq, let seq = runtime.findRoutine(Runtime.loopSeqRoutineName) {
			setLine(position)
			builder.emitCallNative(seq, values, argumentCount: 1)
		}
		builder.emit(.move, target, values)
	}

	// The body of a loop. When the value of the loop is read, so is the
	// value of its body.
	mutating func emitLoopBody(
		_ block: Block,
		placing placed: [String: Register] = [:],
		valueIsRead: Bool,
		into target: Register,
		_ runtime: inout Runtime
	) throws {
		let outerBlockIsUnread = blockValueIsUnread
		if valueIsRead {
			blockValueIsUnread = false
		}
		defer { blockValueIsUnread = outerBlockIsUnread }
		try emitBlock(block, placing: placed, into: target, &runtime)
	}

	// One turn of a statement with a loop modifier: the statement, under
	// its condition if it has one. For a loop whose value is read the
	// statement gives the value of the turn, and the empty slip when its
	// condition kept it from running.
	@inline(never)
	mutating func emitTurnStatement(
		_ modified: ModifiedStatement,
		_ values: Register?,
		asValue: Bool = false,
		at position: Int,
		_ runtime: inout Runtime
	) throws {
		guard let values else {
			try emitGuardedStatement(modified, &runtime)
			return
		}
		let outerBlockIsUnread = blockValueIsUnread
		blockValueIsUnread = false
		defer { blockValueIsUnread = outerBlockIsUnread }
		let value = values.advanced(by: 1)
		if let condition = modified.condition {
			try emitUnderCondition(condition, modified.body, into: value, emptyWhenSkipped: true, &runtime)
		} else {
			try emitStatement(modified.body, into: value, &runtime)
		}
		emitCollectTurn(values, asValue: asValue, at: position, &runtime)
	}

	// MARK: loop

	// `loop`, laid out like every loop, with the third expression in the
	// place of the step:
	//
	//     the first expression
	//     jump test            (only with a condition)
	//   body:
	//     the body
	//   step:
	//     the third expression
	//   test:
	//     the condition; jump back to body
	//
	// `redo` starts the turn again at `body`, `next` goes on at `step`, so
	// the third expression runs before the condition is asked again, and
	// `last` leaves past the test. The three expressions belong to the
	// scope around the statement: nothing is entered for them, and what
	// they declare was made when that scope was entered.
	@inline(never)
	mutating func emitCountedLoop(
		_ loop: CountedLoop,
		label: Value?,
		collecting: Bool,
		at position: Int,
		into target: Register,
		_ runtime: inout Runtime
	) throws {
		let mark = nextRegister
		let values = try beginLoopValues(collecting, at: position, &runtime)
		let scratch = try values?.advanced(by: 1) ?? allocate(at: position)
		let body = builder.newLabel()
		let step = builder.newLabel()
		let test = builder.newLabel()
		let done = builder.newLabel()
		if let initializer = loop.initializer {
			try emitExpression(initializer, into: scratch, &runtime)
		}
		if loop.condition != nil {
			builder.emitJump(to: test)
		}

		builder.bind(body)
		enterLoop(label: label, redo: body, next: step, last: done)
		try emitLoopBody(loop.body, valueIsRead: values != nil, into: scratch, &runtime)
		// A turn that ends early gives no value: `next` goes past this.
		emitCollectTurn(values, asValue: true, at: position, &runtime)

		builder.bind(step)
		leaveLoop(from: body, to: step)
		if let expression = loop.step {
			let inner = nextRegister
			let unused = try allocate(at: expression.range.lowerBound)
			try emitExpression(expression, into: unused, &runtime)
			release(to: inner)
		}
		builder.bind(test)
		if let condition = loop.condition {
			setLine(condition.range.lowerBound)
			try emitBranch(on: condition, to: body, when: true, &runtime)
		} else {
			// Without a condition the loop goes on until something leaves
			// it. The jump backwards is where the machine looks up.
			setLine(loop.keywordRange.lowerBound)
			builder.emitJump(to: body)
		}
		builder.bind(done)
		emitLoopValue(values, asSeq: true, at: position, into: target, &runtime)
		release(to: mark)
	}

	// MARK: when

	// The test of `when`: jumps to `skip` unless the topic matches the
	// value of the expression.
	@inline(never)
	mutating func emitTopicTest(_ condition: Expr, at position: Int, skippingTo skip: Label, _ runtime: inout Runtime) throws {
		guard let topic = locate("$_") else {
			throw internalError("A 'when' statement has no topic", at: position)
		}
		let mark = nextRegister
		let left = try allocate(at: position)
		let right = try allocate(at: position)
		emitLoadVariable("$_", topic, into: left)
		builder.emit(.decont, left, left)
		try emitValue(condition, into: right, &runtime)
		try emitSmartmatch(negated: false, left, right, at: position, into: right, &runtime)
		builder.emitJump(.jumpIfFalse, right, to: skip)
		release(to: mark)
	}

	// `proceed` and `succeed` written in a `when` or `default` block that
	// runs in the same frame are jumps. `proceed` goes on behind the
	// statement. `succeed` ends the block around the statement the way
	// the end of the `when` block does, with its argument as the value:
	// `Nil` without one, the list of them for several.
	//
	// Returns false, having emitted nothing, when the word has to be
	// thrown instead, by a call of the routine: no such block is in this
	// frame, a `CONTROL` block between here and the block has to see it,
	// or an argument is passed by name or flattened.
	@inline(never)
	mutating func emitWhenJump(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard let context = whenContexts.last, context.controlHandlers == openControlHandlers else {
			return false
		}
		var arguments: [Expr] = []
		for argument in call.arguments.arguments {
			guard case .positional(let expression) = argument else {
				return false
			}
			arguments.append(expression)
		}
		if call.name.text == "proceed" {
			guard arguments.isEmpty else {
				return false
			}
			setLine(position)
			emitJumpLeaving(to: context.proceed, from: context.leavingDepth)
		} else {
			let value = context.succeed.register
			if arguments.isEmpty {
				builder.emit(.loadNil, value)
			} else if arguments.count == 1 {
				try emitValue(arguments[0], into: value, &runtime)
			} else {
				guard let list = runtime.findRoutine("infix:<,>") else {
					throw internalError("The list constructor is missing", at: position)
				}
				try emitRoutineCall(list, arguments, at: position, into: value, &runtime)
			}
			setLine(position)
			emitJumpLeaving(to: context.succeed.label, from: context.leavingDepth)
		}
		// Never reached; the register has a value for whatever reads it.
		builder.emit(.loadNil, target)
		return true
	}

	// MARK: The method return

	// `value.return`: returns the value from the routine the call is
	// written in, as `return value` does; `value.return-rw` returns it
	// with its container. No method of the library could:
	// the routine to end is known here, where the call stands, and the
	// value goes as one thing, a junction included.
	//
	// A class that declares a method `return` of its own means that
	// method. Whether the invocant has one is known only when the call
	// runs, so the code asks, and calls the method when there is one.
	@inline(never)
	mutating func emitReturnMethod(_ call: MethodCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let asks = runtime.findRoutine(Runtime.hasCodeMethodRoutineName) else {
			try emitReturn([call.invocant], at: position, into: target, &runtime)
			return
		}
		try emitExpression(call.invocant, into: target, &runtime)
		let symbol = runtime.symbols.intern(call.name)
		let plain = builder.newLabel()
		let end = builder.newLabel()
		let mark = nextRegister
		let window = try allocate(2, at: position)
		setLine(call.nameRange.lowerBound)
		builder.emit(.decont, window, target)
		builder.emitLoadInt(window.advanced(by: 1), Int64(symbol.id))
		builder.emitCallNative(asks, window, argumentCount: 2)
		builder.emitJump(.jumpIfFalse, window, to: plain)
		builder.emit(.decont, window, target)
		let name = builder.constant(symbol: symbol)
		builder.emitCallMethod(name, window, argumentCount: 1)
		builder.emit(.move, target, window)
		builder.emitJump(to: end)
		release(to: mark)
		builder.bind(plain)
		// `.return-rw` hands out the container the invocant sits in.
		try emitReturnOfValue(at: position, into: target, keepingContainer: call.name == "return-rw", &runtime)
		builder.bind(end)
	}

	// MARK: leave

	// `leave`: ends the innermost block the word is written in, with its
	// argument as the value of the block: the empty slip without one, so
	// that the block gives nothing to a list it stands in, and the list
	// of them for several.
	//
	// A block that runs where it stands is left by a jump to its end,
	// like a loop by `last`. When the innermost block is the function
	// being generated, that function returns: a block used as a value
	// hands the value out as it is, a routine as `return` would.
	//
	// Returns false, having emitted nothing, for a call with an argument
	// passed by name or flattened.
	@inline(never)
	mutating func emitLeave(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		var arguments: [Expr] = []
		for argument in call.arguments.arguments {
			guard case .positional(let expression) = argument else {
				return false
			}
			arguments.append(expression)
		}
		let inner = leaveTargets.last
		if inner == nil && functionKind != .block && functionKind != .routine {
			throw notYetImplemented("'leave' outside of a block or a routine", at: position)
		}
		let value = inner?.register ?? target
		if arguments.isEmpty {
			let empty = builder.constant(rooted: runtime.emptyValue)
			builder.emit(.loadConst, value, empty)
		} else if arguments.count == 1 {
			try emitExpression(arguments[0], into: value, &runtime)
		} else {
			guard let list = runtime.findRoutine("infix:<,>") else {
				throw internalError("The list constructor is missing", at: position)
			}
			try emitRoutineCall(list, arguments, at: position, into: value, &runtime)
		}
		setLine(position)
		if let inner {
			emitJumpLeaving(to: inner.label, from: inner.leavingDepth)
			// Never reached; the register has a value for whatever reads
			// it.
			builder.emit(.loadNil, target)
		} else if functionKind == .routine {
			try emitReturnOfValue(at: position, into: target, &runtime)
		} else {
			emitReturnLeaving(target)
		}
		return true
	}

	// MARK: once

	// A container that belongs to one closure of the function being
	// generated: a capture every closure gets anew, or, in the code of a
	// unit, which is no closure of anything, a constant.
	mutating func makeCloneCell(_ runtime: inout Runtime) -> Location {
		if enclosing.isEmpty {
			let cell = runtime.makeScalar(descriptor: runtime.core.defaultDescriptor)
			// Held by the scope of roots of the whole generation.
			runtime.heap.protect(cell)
			return .constant(cell)
		}
		let index = builder.captureFresh()
		// The names are listed in capture order.
		captureNames.append(CodeGenerator.cloneCellName)
		return .capture(index)
	}

	// `once`: what it governs runs the first time the term is reached in
	// a closure, where it stands; the value it gave then, without its
	// container, is the value of the term from then on. Two containers of
	// the closure keep that: one tells whether the code has run, which is
	// set before it runs, so code that reaches itself does not start
	// over; the other holds the value, stored as it is, whatever it is.
	@inline(never)
	mutating func emitOnce(_ prefix: StatementPrefix, into target: Register, _ runtime: inout Runtime) throws {
		let position = prefix.keywordRange.lowerBound
		let ran = makeCloneCell(&runtime)
		let kept = makeCloneCell(&runtime)
		let mark = nextRegister
		// The container of the value and the value: the arguments of the
		// call that stores it.
		let window = try allocate(2, at: position)
		let flag = try allocate(at: position)
		let seen = try allocate(at: position)
		let done = builder.newLabel()
		let end = builder.newLabel()
		setLine(position)
		emitLoad(ran, into: flag)
		builder.emit(.decont, seen, flag)
		builder.emitJump(.jumpIfTrue, seen, to: done)
		builder.emitLoadBool(seen, true)
		builder.emit(.assign, flag, seen)

		// The value of what `once` governs is read: by the `once`.
		let outerBlockIsUnread = blockValueIsUnread
		blockValueIsUnread = false
		defer { blockValueIsUnread = outerBlockIsUnread }
		switch prefix.body {
		case .block(let block):
			try emitBlock(block, into: target, &runtime)
		case .statement(let statement):
			try emitStatement(statement, into: target, &runtime)
		}
		setLine(position)
		builder.emit(.decont, target, target)
		emitLoad(kept, into: window)
		builder.emit(.move, window.advanced(by: 1), target)
		builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
		builder.emitJump(to: end)

		builder.bind(done)
		emitLoad(kept, into: target)
		builder.emit(.decont, target, target)
		builder.bind(end)
		release(to: mark)
	}

	// MARK: quietly

	// `quietly`: what it governs runs once, where it stands, and its
	// value is the value of the term. A warning given while it runs, in
	// this frame or in a frame further in, is over where it was given and
	// nothing is written; the handler is data of the code and costs
	// nothing when there is no warning. Everything else that is thrown
	// passes.
	//
	// A warning of native code is not thrown: the native function asks
	// whether a handler is in force and goes on, and it cannot tell from
	// the range, because it does not know the instruction that called
	// it. A register holds a mark for it while the governed code runs
	// (`openWarningRange`); that costs two instructions per `quietly`.
	@inline(never)
	mutating func emitQuietly(_ prefix: StatementPrefix, into target: Register, _ runtime: inout Runtime) throws {
		// The value of what `quietly` governs is read: by the `quietly`.
		let outerBlockIsUnread = blockValueIsUnread
		blockValueIsUnread = false
		defer { blockValueIsUnread = outerBlockIsUnread }
		let saved = nextRegister
		let start = builder.newLabel()
		let end = builder.newLabel()
		builder.bind(start)
		let mark = try openWarningRange(at: prefix.keywordRange.lowerBound, &runtime)
		switch prefix.body {
		case .block(let block):
			try emitBlock(block, into: target, &runtime)
		case .statement(let statement):
			try emitStatement(statement, into: target, &runtime)
		}
		builder.bind(end)
		closeWarningRange(mark)
		// Added once the governed code is complete, so that the handlers
		// of what stands inside it come first.
		builder.addResumeHandler(from: start, to: end, categories: .warn, mark: mark)
		release(to: saved)
	}
}
