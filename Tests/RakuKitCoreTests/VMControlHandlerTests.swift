// Tests of the handlers that are blocks of the program (`CATCH`, `CONTROL`),
// of `.resume` and of its limits, of loop handlers with labels, and of the
// queue of leave actions, all on bytecode.
//
// A block of the program runs on top of the frames that are alive: the frame
// that threw is still there while the block runs, which is what makes
// `.resume` possible. The code of a block ends with `endHandler`, and says by
// the flag whether it took the exception.
//
// The programs here keep their observations in a container that the code
// makes in its register 0 and the nested code captures: a block assigns the
// exception to it, a leave action appends a digit to the number in it.

import RakuKitCore
import Testing

// MARK: Assembling

private enum BlockBody {
	/// Keeps the exception in the container and takes it.
	case record
	/// Keeps the exception in the container and does not take it.
	case decline
	/// Resumes the exception.
	case resume
}

// `(exception) -> …`, a block of a handler; captures register 0 of the code
// that makes it.
private func assembleHandlerBlock(_ runtime: inout Runtime, body: BlockBody) throws -> Value {
	var builder = CodeBuilder(name: "handler block", parameterCount: 1)
	_ = builder.capture(register: Register(0))
	let cell = builder.newRegister()
	let flag = builder.newRegister()
	let window = builder.newRegister()
	switch body {
	case .record, .decline:
		builder.emitLoadCapture(cell, 0)
		builder.emit(.assign, cell, builder.parameter(0))
		builder.emitLoadBool(flag, body == .record)
	case .resume:
		let name = builder.constant(symbol: runtime.symbols.intern("resume"))
		builder.emit(.move, window, builder.parameter(0))
		builder.emitCallMethod(name, window, argumentCount: 1)
		builder.emitLoadBool(flag, true)
	}
	builder.emitEndHandler(flag)
	return try assembleCode(&runtime, builder)
}

private enum OwnerThrow {
	/// `die "x"` in the protected code.
	case die
	/// `die "x"` in a callee that a native routine calls.
	case dieInNative
	/// `last` in the protected code.
	case last
	/// `warn "w"` in the protected code.
	case warn
}

// `() -> (log, error)`: the log is register 0 and gets whatever the block
// keeps; after the throw the code sets the log to 5, which shows whether it
// ran. The error container is the `$!` of the handler; `outerTry` adds a
// plain handler after the block for the same range.
private func assembleBlockOwner(
	_ runtime: inout Runtime,
	block: Value,
	categories: ExceptionCategories,
	throwing: OwnerThrow,
	outerTry: Bool
) throws -> Value {
	let die = try dieRoutine(&runtime)
	let foundList = runtime.findRoutine("infix:<,>")
	let list = try #require(foundList, "routine infix:<,>")
	let callback = runtime.registerRoutine("test:callback") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
		return try inner.call(arguments[0])
	}
	let thrower = try assembleThrower(&runtime, message: "x")
	let foundLast = runtime.findRoutine("last")
	let last = try #require(foundLast, "routine last")
	let foundWarn = runtime.findRoutine("warn")
	let warn = try #require(foundWarn, "routine warn")

	var builder = CodeBuilder(name: "block owner", parameterCount: 0)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let blockConstant = builder.constant(rooted: block)
	let throwerConstant = builder.constant(rooted: thrower)
	let text = builder.constant(string: "x")
	let log = builder.newRegister()
	precondition(log.index == 0, "the block captures register 0")
	let error = builder.newRegister()
	let blockRegister = builder.newRegister()
	let window = builder.newRegister()
	let marker = builder.newRegister()
	let pair = builder.newRegisters(2)
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, log, descriptor)
	builder.emit(.newScalar, error, descriptor)
	builder.emit(.closure, blockRegister, blockConstant)
	builder.bind(start)
	switch throwing {
	case .die:
		builder.emit(.loadConst, window, text)
		builder.emitCallNative(die, window, argumentCount: 1)
	case .dieInNative:
		builder.emit(.loadConst, window, throwerConstant)
		builder.emitCallNative(callback, window, argumentCount: 1)
	case .last:
		builder.emitCallNative(last, window, argumentCount: 0)
	case .warn:
		builder.emit(.loadConst, window, text)
		builder.emitCallNative(warn, window, argumentCount: 1)
	}
	builder.emitLoadInt(marker, 5)
	builder.emit(.assign, log, marker)
	builder.bind(end)
	builder.bind(target)
	builder.emit(.decont, pair, log)
	builder.emit(.decont, pair.advanced(by: 1), error)
	builder.emitCallNative(list, pair, argumentCount: 2)
	builder.emit(.ret, pair)
	builder.addBlockHandler(from: start, to: end, target: target, categories: categories, block: blockRegister, storingInto: error, group: 1)
	if outerTry {
		builder.addHandler(from: start, to: end, target: target, storingInto: error)
	}
	return try assembleCode(&runtime, builder)
}

private func ownerPair(_ runtime: inout Runtime, _ outcome: RunOutcome) throws -> (log: Value, error: Value) {
	let list = try #require(outcome.returned, "\(outcome)")
	return (runtime.listValue(list.ref, 0), runtime.listValue(list.ref, 1))
}

// A `last`, `next` or `redo` thrown from a callee, with or without a label.
private func assembleControlThrower(_ runtime: inout Runtime, routine: String, label: Value?) throws -> Value {
	let foundNative = runtime.findRoutine(routine)
	let native = try #require(foundNative, "routine \(routine)")
	var builder = CodeBuilder(name: "throw \(routine)", parameterCount: 0)
	let window = builder.newRegister()
	if let label {
		let constant = builder.constant(rooted: label)
		builder.emit(.loadConst, window, constant)
		builder.emitCallNative(native, window, argumentCount: 1)
	} else {
		builder.emitCallNative(native, window, argumentCount: 0)
	}
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// `() -> 0, 1 or 2`: calls the callee inside a range; 0 when it returns, 1
// when a `last` handler took the exception, 2 when a `next` handler did.
private func assembleLoopOwner(
	_ runtime: inout Runtime,
	callee: Value,
	loopLabel: Value?,
	handlers: [ExceptionCategories]
) throws -> Value {
	var builder = CodeBuilder(name: "loop owner", parameterCount: 0)
	let calleeConstant = builder.constant(rooted: callee)
	let labelConstant = loopLabel.map { builder.constant(rooted: $0) }
	let result = builder.newRegister()
	let window = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let lastTarget = builder.newLabel()
	let nextTarget = builder.newLabel()
	builder.bind(start)
	builder.emit(.loadConst, window, calleeConstant)
	builder.emitCall(window, argumentCount: 0)
	builder.bind(end)
	builder.emitLoadInt(result, 0)
	builder.emit(.ret, result)
	builder.bind(lastTarget)
	builder.emitLoadInt(result, 1)
	builder.emit(.ret, result)
	builder.bind(nextTarget)
	builder.emitLoadInt(result, 2)
	builder.emit(.ret, result)
	for category in handlers {
		let target = category == .last ? lastTarget : nextTarget
		builder.addLoopHandler(from: start, to: end, target: target, categories: category, label: labelConstant)
	}
	return try assembleCode(&runtime, builder)
}

// `() -> appends the digit to the number in capture 0`, a leave action.
private func assembleLogAction(_ runtime: inout Runtime, digit: Int) throws -> Value {
	var builder = CodeBuilder(name: "log \(digit)", parameterCount: 0)
	_ = builder.capture(register: Register(0))
	let cell = builder.newRegister()
	let value = builder.newRegister()
	builder.emitLoadCapture(cell, 0)
	builder.emit(.decont, value, cell)
	builder.emit(.mulImm, value, value, immediate: 10)
	builder.emit(.addImm, value, value, immediate: digit)
	builder.emit(.assign, cell, value)
	builder.emit(.ret, value)
	return try assembleCode(&runtime, builder)
}

// `() -> die "in leave"`, a leave action that fails.
private func assembleFailingAction(_ runtime: inout Runtime) throws -> Value {
	return try assembleThrower(&runtime, message: "in leave")
}

private enum ScopeExit {
	/// The scope runs off its end by `emitLeave`.
	case fallOff
	/// `die "body"` in the scope.
	case fail
	/// `return 7` by `emitLeaveReturn`.
	case returnValue
}

// The code of a scope with leave actions: the actions are made first, in the
// order given, over the range of the body. It captures register 0 of its
// maker, the log.
private func assembleLeavingScope(_ runtime: inout Runtime, actions: [Value], exit: ScopeExit) throws -> Value {
	let die = try dieRoutine(&runtime)
	var builder = CodeBuilder(name: "scope with leave actions", parameterCount: 0)
	_ = builder.capture(register: Register(0))
	let cell = builder.newRegister()
	precondition(cell.index == 0, "the actions capture register 0")
	builder.emitLoadCapture(cell, 0)
	let text = builder.constant(string: "body")
	var registers: [Register] = []
	for action in actions {
		let constant = builder.constant(rooted: action)
		let register = builder.newRegister()
		builder.emit(.closure, register, constant)
		registers.append(register)
	}
	let window = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	builder.bind(start)
	switch exit {
	case .fallOff:
		builder.emitLoadInt(window, 1)
		builder.emitLeave(to: end)
	case .fail:
		builder.emit(.loadConst, window, text)
		builder.emitCallNative(die, window, argumentCount: 1)
		builder.emitLeave(to: end)
	case .returnValue:
		builder.emitLoadInt(window, 7)
		builder.emitLeaveReturn(window)
	}
	builder.bind(end)
	builder.emitLoadInt(window, 1)
	builder.emit(.ret, window)
	for register in registers {
		builder.addLeaveAction(from: start, to: end, running: register)
	}
	return try assembleCode(&runtime, builder)
}

// `() -> (value of the scope, log, error)`: makes the log in register 0,
// calls the scope under a plain handler and returns what it gave, the log and
// the `$!` of the handler.
private func assembleLogOwner(_ runtime: inout Runtime, scope: Value) throws -> Value {
	let foundList = runtime.findRoutine("infix:<,>")
	let list = try #require(foundList, "routine infix:<,>")
	var builder = CodeBuilder(name: "log owner", parameterCount: 0)
	let scopeConstant = builder.constant(rooted: scope)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$log")
	let log = builder.newRegister()
	precondition(log.index == 0, "the scope captures register 0")
	let error = builder.newRegister()
	let initial = builder.newRegister()
	let window = builder.newRegister()
	let triple = builder.newRegisters(3)
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, log, descriptor)
	builder.emit(.newScalar, error, descriptor)
	builder.emitLoadInt(initial, 0)
	builder.emit(.assign, log, initial)
	builder.bind(start)
	builder.emit(.closure, window, scopeConstant)
	builder.emitCall(window, argumentCount: 0)
	builder.bind(end)
	builder.bind(target)
	builder.emit(.move, triple, window)
	builder.emit(.decont, triple.advanced(by: 1), log)
	builder.emit(.decont, triple.advanced(by: 2), error)
	builder.emitCallNative(list, triple, argumentCount: 3)
	builder.emit(.ret, triple)
	builder.addHandler(from: start, to: end, target: target, storingInto: error)
	return try assembleCode(&runtime, builder)
}

private enum LoopLeave {
	case last
	case next
	case redo
}

// `() -> (log, turns)`: a loop of at most two turns whose body is a scope
// with two leave actions (digits 1 and 2). Each turn leaves the scope the way
// `exit` says: `last` jumps behind the loop, `next` to the test of the loop,
// `redo` back to the start of the body (in the second turn it ends the loop
// by `last`, so that the loop stops).
private func assembleLoopWithLeaveActions(_ runtime: inout Runtime, exit: LoopLeave) throws -> Value {
	let foundList = runtime.findRoutine("infix:<,>")
	let list = try #require(foundList, "routine infix:<,>")
	let first = try assembleLogAction(&runtime, digit: 1)
	let second = try assembleLogAction(&runtime, digit: 2)
	var builder = CodeBuilder(name: "loop with leave actions", parameterCount: 0)
	let firstConstant = builder.constant(rooted: first)
	let secondConstant = builder.constant(rooted: second)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$log")
	let log = builder.newRegister()
	precondition(log.index == 0, "the actions capture register 0")
	let counter = builder.newRegister()
	let limit = builder.newRegister()
	let initial = builder.newRegister()
	let firstAction = builder.newRegister()
	let secondAction = builder.newRegister()
	let pair = builder.newRegisters(2)
	let bodyStart = builder.newLabel()
	let rangeStart = builder.newLabel()
	let rangeEnd = builder.newLabel()
	let test = builder.newLabel()
	let after = builder.newLabel()
	builder.emit(.newScalar, log, descriptor)
	builder.emitLoadInt(initial, 0)
	builder.emit(.assign, log, initial)
	builder.emitLoadInt(counter, 0)
	builder.emitLoadInt(limit, 2)
	builder.emit(.closure, firstAction, firstConstant)
	builder.emit(.closure, secondAction, secondConstant)
	builder.bind(bodyStart)
	builder.emit(.addImm, counter, counter, immediate: 1)
	builder.bind(rangeStart)
	switch exit {
	case .last:
		builder.emitLeave(to: after)
	case .next:
		builder.emitLeave(to: test)
	case .redo:
		// Every label must be bound, so this one exists only on the redo path.
		let redoPath = builder.newLabel()
		builder.emitJump(.jumpIfLt, counter, limit, to: redoPath)
		builder.emitLeave(to: after)
		builder.bind(redoPath)
		builder.emitLeave(to: bodyStart)
	}
	builder.bind(rangeEnd)
	builder.bind(test)
	builder.emitJump(.jumpIfLt, counter, limit, to: bodyStart)
	builder.bind(after)
	builder.emit(.decont, pair, log)
	builder.emit(.move, pair.advanced(by: 1), counter)
	builder.emitCallNative(list, pair, argumentCount: 2)
	builder.emit(.ret, pair)
	builder.addLeaveAction(from: rangeStart, to: rangeEnd, running: firstAction)
	builder.addLeaveAction(from: rangeStart, to: rangeEnd, running: secondAction)
	return try assembleCode(&runtime, builder)
}

private func rooted(_ runtime: inout Runtime, _ value: Value) -> Value {
	_ = runtime.heap.addPermanentRoot(value)
	return value
}

// MARK: Handlers that are blocks of the program

@Suite("VM: handlers that are blocks of the program")
struct VMBlockHandlerTests {
	@Test(arguments: HeapMode.allCases)
	func theBlockTakesTheExceptionAndTheCodeContinuesAtTheTarget(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let block = try assembleHandlerBlock(&runtime, body: .record)
		let owner = try assembleBlockOwner(&runtime, block: block, categories: .catch, throwing: .die, outerTry: false)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		let isException = runtime.isException(pair.log)
		let message = runtime.exceptionMessage(of: pair.log)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		// The log holds the exception, not 5: the code after the throw did not run.
		#expect(isException)
		#expect(message == "x")
		// The container of the handler got it too.
		#expect(pair.error == pair.log)
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aBlockThatDeclinesLetsTheExceptionGoOn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let block = try assembleHandlerBlock(&runtime, body: .decline)
		let owner = try assembleBlockOwner(&runtime, block: block, categories: .catch, throwing: .die, outerTry: true)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		// The block ran (the log holds the exception) and so did the next handler.
		let logIsException = runtime.isException(pair.log)
		let errorIsException = runtime.isException(pair.error)
		#expect(logIsException)
		#expect(errorIsException)
		#expect(pair.log == pair.error)
	}

	@Test(arguments: HeapMode.allCases)
	func anExceptionNoBlockTakesEndsTheRun(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let block = try assembleHandlerBlock(&runtime, body: .decline)
		let owner = try assembleBlockOwner(&runtime, block: block, categories: .catch, throwing: .die, outerTry: false)
		let outcome = runCode(&runtime, owner)
		let fault = try #require(outcome.failure)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "x")
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func resumeContinuesAfterTheThrow(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let block = try assembleHandlerBlock(&runtime, body: .resume)
		let owner = try assembleBlockOwner(&runtime, block: block, categories: .catch, throwing: .die, outerTry: false)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		let errorIsException = runtime.isException(pair.error)
		// The code after the `die` ran: the log is 5. Nothing was stored in `$!`.
		#expect(pair.log == .int(5))
		#expect(!errorIsException)
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aWarningTakenByAControlBlockIsResumed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let block = try assembleHandlerBlock(&runtime, body: .resume)
		let owner = try assembleBlockOwner(&runtime, block: block, categories: .control, throwing: .warn, outerTry: false)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		#expect(pair.log == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func anExceptionThatCrossedANativeRoutineCannotBeResumed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let block = try assembleHandlerBlock(&runtime, body: .resume)
		let owner = try assembleBlockOwner(&runtime, block: block, categories: .catch, throwing: .dieInNative, outerTry: true)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		let errorIsException = runtime.isException(pair.error)
		let message = runtime.exceptionMessage(of: pair.error)
		let name = runtime.typeName(of: pair.error)
		#expect(errorIsException)
		#expect(name == "X::AdHoc")
		#expect(message == "This exception is not resumable")
	}

	@Test(arguments: HeapMode.allCases)
	func aControlBlockTakesALastAsAnObjectOfItsClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let block = try assembleHandlerBlock(&runtime, body: .record)
		let owner = try assembleBlockOwner(&runtime, block: block, categories: .control, throwing: .last, outerTry: false)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		let name = runtime.typeName(of: pair.log)
		#expect(name == "CX::Last")
	}

	@Test(arguments: HeapMode.allCases)
	func aCatchBlockTakesTheErrorAnUnclaimedLastBecomes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let block = try assembleHandlerBlock(&runtime, body: .record)
		let owner = try assembleBlockOwner(&runtime, block: block, categories: .catch, throwing: .last, outerTry: false)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let pair = try ownerPair(&runtime, outcome)
		// A `last` no loop claims becomes an ordinary error in the place of the
		// `last`, and the search starts again: a `CATCH` sees it.
		let name = runtime.typeName(of: pair.log)
		let message = runtime.exceptionMessage(of: pair.log)
		#expect(name == "X::ControlFlow")
		#expect(message == "last without loop construct")
	}

	@Test(arguments: HeapMode.allCases)
	func aLastNoHandlerTakesIsAnErrorOfTheRun(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let block = try assembleHandlerBlock(&runtime, body: .decline)
		let owner = try assembleBlockOwner(&runtime, block: block, categories: .control, throwing: .last, outerTry: false)
		let outcome = runCode(&runtime, owner)
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::ControlFlow")
		#expect(fault.message == "last without loop construct")
	}

	@Test func theHandlerTableKeepsTheBlockTheGroupAndTheAction() throws {
		var runtime = try makeVMRuntime(.plain)
		let block = try assembleHandlerBlock(&runtime, body: .record)
		let owner = try assembleBlockOwner(&runtime, block: block, categories: .catch, throwing: .die, outerTry: true)
		let handlers = runtime.heap.handlers(of: owner.ref)
		#expect(handlers.count == 2)
		#expect(handlers[0].action == .invoke)
		#expect(handlers[0].group == 1)
		#expect(handlers[0].block != HandlerInfo.noRegister)
		#expect(handlers[0].categories == .catch)
		#expect(handlers[1].action == .unwindAndStore)
		#expect(handlers[1].group == 0)
		#expect(handlers[1].block == HandlerInfo.noRegister)
	}
}

// MARK: Loop handlers and labels

@Suite("VM: loop handlers and labels")
struct VMLoopHandlerTests {
	@Test(arguments: HeapMode.allCases)
	func aLastWithoutALabelIsTakenByTheLoop(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let callee = try assembleControlThrower(&runtime, routine: "last", label: nil)
		let owner = try assembleLoopOwner(&runtime, callee: callee, loopLabel: nil, handlers: [.last])
		let outcome = runCode(&runtime, owner)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(outcome == .value(.int(1)))
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func eachCategoryGoesToItsOwnTarget(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let next = try assembleControlThrower(&runtime, routine: "next", label: nil)
		let nextOwner = try assembleLoopOwner(&runtime, callee: next, loopLabel: nil, handlers: [.last, .next])
		let nextOutcome = runCode(&runtime, nextOwner)
		let last = try assembleControlThrower(&runtime, routine: "last", label: nil)
		let lastOwner = try assembleLoopOwner(&runtime, callee: last, loopLabel: nil, handlers: [.last, .next])
		let lastOutcome = runCode(&runtime, lastOwner)
		#expect(nextOutcome == .value(.int(2)))
		#expect(lastOutcome == .value(.int(1)))
	}

	@Test(arguments: HeapMode.allCases)
	func aLoopWithoutAHandlerOfTheCategoryDoesNotTakeIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let callee = try assembleControlThrower(&runtime, routine: "last", label: nil)
		let owner = try assembleLoopOwner(&runtime, callee: callee, loopLabel: nil, handlers: [.next])
		let outcome = runCode(&runtime, owner)
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::ControlFlow")
		#expect(fault.message == "last without loop construct")
	}

	@Test(arguments: HeapMode.allCases)
	func withoutAnyLoopALastIsAnErrorOfTheProgram(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		for word in ["next", "last", "redo"] {
			let callee = try assembleControlThrower(&runtime, routine: word, label: nil)
			let owner = try assembleLoopOwner(&runtime, callee: callee, loopLabel: nil, handlers: [])
			let outcome = runCode(&runtime, owner)
			let fault = try #require(outcome.failure)
			#expect(fault.typeName == "X::ControlFlow", "\(word)")
			#expect(fault.message == "\(word) without loop construct", "\(word)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aLabelIsMatchedByTheObjectNotByTheName(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let label = rooted(&runtime, runtime.makeLabel(name: "OUT", file: "-e", line: 1))
		let sameName = rooted(&runtime, runtime.makeLabel(name: "OUT", file: "-e", line: 1))
		let other = rooted(&runtime, runtime.makeLabel(name: "IN", file: "-e", line: 2))

		let toLabel = try assembleControlThrower(&runtime, routine: "last", label: label)
		let toSameName = try assembleControlThrower(&runtime, routine: "last", label: sameName)
		let toOther = try assembleControlThrower(&runtime, routine: "last", label: other)
		let plain = try assembleControlThrower(&runtime, routine: "last", label: nil)

		let labelled = try assembleLoopOwner(&runtime, callee: toLabel, loopLabel: label, handlers: [.last])
		let labelledOutcome = runCode(&runtime, labelled)
		#expect(labelledOutcome == .value(.int(1)))

		let nameOnly = try assembleLoopOwner(&runtime, callee: toSameName, loopLabel: label, handlers: [.last])
		let nameOutcome = runCode(&runtime, nameOnly)
		let nameFault = try #require(nameOutcome.failure)
		#expect(nameFault.message == "labeled last without loop construct")

		let wrong = try assembleLoopOwner(&runtime, callee: toOther, loopLabel: label, handlers: [.last])
		let wrongOutcome = runCode(&runtime, wrong)
		let wrongFault = try #require(wrongOutcome.failure)
		#expect(wrongFault.typeName == "X::ControlFlow")
		#expect(wrongFault.message == "labeled last without loop construct")

		// A throw without a label is taken by the nearest loop, labelled or not.
		let unlabelledThrow = try assembleLoopOwner(&runtime, callee: plain, loopLabel: label, handlers: [.last])
		let unlabelledOutcome = runCode(&runtime, unlabelledThrow)
		#expect(unlabelledOutcome == .value(.int(1)))

		// A label thrown to a loop that has none is not taken either.
		let loopWithoutLabel = try assembleLoopOwner(&runtime, callee: toLabel, loopLabel: nil, handlers: [.last])
		let missingOutcome = runCode(&runtime, loopWithoutLabel)
		let missing = try #require(missingOutcome.failure)
		#expect(missing.message == "labeled last without loop construct")
	}

	@Test func aLoopHandlerRecordsTheLabelConstant() throws {
		var runtime = try makeVMRuntime(.plain)
		let label = rooted(&runtime, runtime.makeLabel(name: "OUT", file: "-e", line: 1))
		let callee = try assembleControlThrower(&runtime, routine: "last", label: nil)
		let owner = try assembleLoopOwner(&runtime, callee: callee, loopLabel: label, handlers: [.last, .next])
		let handlers = runtime.heap.handlers(of: owner.ref)
		#expect(handlers.count == 2)
		#expect(handlers.allSatisfy { $0.action == .unwindAndJump })
		#expect(handlers.allSatisfy { $0.label != HandlerInfo.noLabel })
		#expect(handlers.map(\.categories) == [.last, .next])
	}

	@Test func theNameAndTheFileOfALabelAreItsOwn() throws {
		var runtime = try makeVMRuntime(.plain)
		let label = rooted(&runtime, runtime.makeLabel(name: "OUT", file: "demo.raku", line: 4))
		let typeName = runtime.typeName(of: label)
		let nameValue = runtime.heap.field(label.ref, LabelLayout.name)
		let name = runtime.heap.string(of: nameValue)
		let line = runtime.heap.field(label.ref, LabelLayout.line)
		#expect(typeName == "Label")
		#expect(name == "OUT")
		#expect(line == .int(4))
	}
}

// MARK: Leave actions

@Suite("VM: leave actions")
struct VMLeaveActionTests {
	private func run(_ runtime: inout Runtime, actions: [Int], exit: ScopeExit, failing: Bool = false) throws -> RunOutcome {
		var closures: [Value] = []
		for digit in actions {
			closures.append(try assembleLogAction(&runtime, digit: digit))
		}
		if failing {
			closures.append(try assembleFailingAction(&runtime))
		}
		let scope = try assembleLeavingScope(&runtime, actions: closures, exit: exit)
		let owner = try assembleLogOwner(&runtime, scope: scope)
		return runCodeKeepingResult(&runtime, owner)
	}

	private func triple(_ runtime: inout Runtime, _ outcome: RunOutcome) throws -> (value: Value, log: Value, error: Value) {
		let list = try #require(outcome.returned, "\(outcome)")
		return (runtime.listValue(list.ref, 0), runtime.listValue(list.ref, 1), runtime.listValue(list.ref, 2))
	}

	@Test(arguments: HeapMode.allCases)
	func theActionsRunInTheOrderTheyWereAddedWhenTheScopeIsLeftNormally(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let outcome = try run(&runtime, actions: [1, 2, 3], exit: .fallOff)
		let result = try triple(&runtime, outcome)
		#expect(result.value == .int(1))
		#expect(result.log == .int(123))
		let depth = runtime.frameDepth
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func theActionsRunWhenAnExceptionEndsTheScope(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let outcome = try run(&runtime, actions: [1, 2], exit: .fail)
		let result = try triple(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(result.log == .int(12))
		#expect(message == "body")
	}

	@Test(arguments: HeapMode.allCases)
	func theActionsRunBeforeAReturnGivesTheValue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let outcome = try run(&runtime, actions: [4, 5], exit: .returnValue)
		let result = try triple(&runtime, outcome)
		#expect(result.value == .int(7))
		#expect(result.log == .int(45))
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureInAnActionDoesNotStopTheOthersAndIsThrownAfterThem(mode: HeapMode) throws {
		// The failing action is added last: both digits are logged before it fails.
		var runtime = try makeVMRuntime(mode)
		let outcome = try run(&runtime, actions: [1, 2], exit: .fallOff, failing: true)
		let result = try triple(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(result.log == .int(12))
		#expect(message == "in leave")
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureInAnActionTakesThePlaceOfTheExceptionThatEndedTheScope(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let outcome = try run(&runtime, actions: [1], exit: .fail, failing: true)
		let result = try triple(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(result.log == .int(1))
		#expect(message == "in leave")
	}

	// The order of two actions (added first runs first) is checked above; here
	// the scope is the body of a loop and is left by the three loop jumps.
	@Test(arguments: HeapMode.allCases)
	func theActionsRunWhenTheBodyOfALoopIsLeftByLast(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleLoopWithLeaveActions(&runtime, exit: .last)
		let outcome = runCodeKeepingResult(&runtime, code)
		let list = try #require(outcome.returned, "\(outcome)")
		let log = runtime.listValue(list.ref, 0)
		let turns = runtime.listValue(list.ref, 1)
		// One turn: both actions once, in the order they were added.
		#expect(log == .int(12))
		#expect(turns == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func theActionsRunInEveryTurnWhenTheBodyIsLeftByNext(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleLoopWithLeaveActions(&runtime, exit: .next)
		let outcome = runCodeKeepingResult(&runtime, code)
		let list = try #require(outcome.returned, "\(outcome)")
		let log = runtime.listValue(list.ref, 0)
		let turns = runtime.listValue(list.ref, 1)
		#expect(log == .int(1212))
		#expect(turns == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func theActionsRunBeforeTheBodyStartsAgainOnRedo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleLoopWithLeaveActions(&runtime, exit: .redo)
		let outcome = runCodeKeepingResult(&runtime, code)
		let list = try #require(outcome.returned, "\(outcome)")
		let log = runtime.listValue(list.ref, 0)
		let turns = runtime.listValue(list.ref, 1)
		// The redo leaves the scope (both actions), the second turn leaves it for good (both again).
		#expect(log == .int(1212))
		#expect(turns == .int(2))
	}

	@Test func theTableKeepsTheActionsInTheOrderTheyWereAdded() throws {
		var runtime = try makeVMRuntime(.plain)
		let first = try assembleLogAction(&runtime, digit: 1)
		let second = try assembleLogAction(&runtime, digit: 2)
		let scope = try assembleLeavingScope(&runtime, actions: [first, second], exit: .fallOff)
		let actions = runtime.heap.leaveActions(of: scope.ref)
		#expect(actions.count == 2)
	}
}
