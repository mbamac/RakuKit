// Tests of leave actions that run as frames of the loop: what an action can
// do (catch, resume, throw, exit, return, run scopes with actions of its own),
// what ends a frame that has actions (every kind of unwinding), the limit on
// nested unwindings, the instruction that ends an action, and what code in an
// action sees of the frames around it.
//
// Every action and every handler block reports through one native function
// that appends to a log kept by the test, so the order of events survives an
// `exit` or a failure. The code of an action makes an object before it
// reports, so that the run with a collection at every allocation has
// something to check.

import RakuKitCore
import Testing

private typealias ScopeBody = (inout Runtime, inout CodeBuilder, Label, Label) throws -> Void

// MARK: Support

// The native function the code of the tests reports through: a string goes to
// the texts of the log, a small `Int` to its numbers.
private func registerLog(_ runtime: inout Runtime, _ log: CallLog) -> NativeID {
	runtime.registerRoutine("test:log") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
		let value = inner.heap.decont(arguments[0])
		if value.isInt {
			log.numbers.append(Int(value.intValue))
		} else if inner.heap.isStr(value) {
			log.texts.append(inner.heap.string(of: value))
		} else {
			log.texts.append("?")
		}
		return .int(0)
	}
}

private func routineID(_ runtime: inout Runtime, _ name: String) throws -> NativeID {
	let found = runtime.findRoutine(name)
	return try #require(found, "routine \(name)")
}

// Emits a call that reports a text, after making an object. Returns the
// register of the call, which holds its result.
@discardableResult
private func emitLog(_ builder: inout CodeBuilder, _ log: NativeID, _ tag: String) -> Register {
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$scratch")
	let text = builder.constant(string: tag)
	let scratch = builder.newRegister()
	let window = builder.newRegister()
	builder.emit(.newScalar, scratch, descriptor)
	builder.emit(.loadConst, window, text)
	builder.emitCallNative(log, window, argumentCount: 1)
	return window
}

// Emits `die message`.
private func emitDie(_ runtime: inout Runtime, _ builder: inout CodeBuilder, _ message: String) throws {
	let die = try dieRoutine(&runtime)
	let text = builder.constant(string: message)
	let window = builder.newRegister()
	builder.emit(.loadConst, window, text)
	builder.emitCallNative(die, window, argumentCount: 1)
}

// Emits the call of a closure of the code, without arguments. Returns the
// register of the call.
@discardableResult
private func emitCallOfClosure(_ builder: inout CodeBuilder, _ callee: Value) -> Register {
	let constant = builder.constant(rooted: callee)
	let window = builder.newRegister()
	builder.emit(.closure, window, constant)
	builder.emitCall(window, argumentCount: 0)
	return window
}

// A leave action: the body emits the instructions and says which register
// the action returns.
private func assembleAction(
	_ runtime: inout Runtime,
	name: String,
	_ body: (inout Runtime, inout CodeBuilder) throws -> Register
) throws -> Value {
	var builder = CodeBuilder(name: name, parameterCount: 0)
	let result = try body(&runtime, &builder)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// `() -> report(tag)`.
private func assembleTagAction(_ runtime: inout Runtime, _ log: NativeID, _ tag: String) throws -> Value {
	try assembleAction(&runtime, name: "report \(tag)") { runtime, builder in
		emitLog(&builder, log, tag)
	}
}

// `() -> try { callee() }; report(tag)`: an action that keeps what its callee
// throws to itself.
private func assembleTryingAction(_ runtime: inout Runtime, _ log: NativeID, callee: Value, tag: String) throws -> Value {
	try assembleAction(&runtime, name: "trying action") { runtime, builder in
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
		let error = builder.newRegister()
		let start = builder.newLabel()
		let end = builder.newLabel()
		let target = builder.newLabel()
		builder.emit(.newScalar, error, descriptor)
		builder.bind(start)
		emitCallOfClosure(&builder, callee)
		builder.bind(end)
		builder.bind(target)
		builder.addHandler(from: start, to: end, target: target, storingInto: error)
		return emitLog(&builder, log, tag)
	}
}

// A scope with leave actions, made first in the order given and covering the
// instructions the body emits. The scope ends by a jump out of its range
// (`leaveTo`) and gives 1. With `capturesMaker` its first register holds
// register 0 of the code that makes it, which is what a token, an exception
// or a variable reaches the actions by. `leaveLine` is the line of the jump.
private func assembleScope(
	_ runtime: inout Runtime,
	actions: [Value],
	capturesMaker: Bool = false,
	leaveLine: Int = 0,
	body: ScopeBody
) throws -> Value {
	var builder = CodeBuilder(name: "scope", parameterCount: 0)
	if capturesMaker {
		_ = builder.capture(register: Register(0))
		let held = builder.newRegister()
		precondition(held.index == 0, "the register of the maker is the first one")
		builder.emitLoadCapture(held, 0)
	}
	var registers: [Register] = []
	for action in actions {
		let constant = builder.constant(rooted: action)
		let register = builder.newRegister()
		builder.emit(.closure, register, constant)
		registers.append(register)
	}
	let start = builder.newLabel()
	let end = builder.newLabel()
	builder.bind(start)
	try body(&runtime, &builder, start, end)
	builder.currentLine = leaveLine
	builder.emitLeave(to: end)
	builder.bind(end)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 1)
	builder.emit(.ret, result)
	for register in registers {
		builder.addLeaveAction(from: start, to: end, running: register)
	}
	return try assembleCode(&runtime, builder)
}

private func assemblePlainScope(_ runtime: inout Runtime, actions: [Value]) throws -> Value {
	try assembleScope(&runtime, actions: actions) { _, _, _, _ in }
}

// A scope whose body fails with a message.
private func assembleFailingScope(_ runtime: inout Runtime, actions: [Value], message: String) throws -> Value {
	try assembleScope(&runtime, actions: actions) { runtime, builder, _, _ in
		try emitDie(&runtime, &builder, message)
	}
}

// A scope whose body calls another one.
private func assembleCallingScope(_ runtime: inout Runtime, actions: [Value], callee: Value, capturesMaker: Bool = false) throws -> Value {
	try assembleScope(&runtime, actions: actions, capturesMaker: capturesMaker) { runtime, builder, _, _ in
		_ = emitCallOfClosure(&builder, callee)
	}
}

// `() -> (value, $!)`: calls a closure of the code under a plain handler. With
// `dynamic` the code declares that variable, holding "outer", for its whole
// run; `line` is the line of the call.
private func assembleOwner(_ runtime: inout Runtime, callee: Value, line: Int = 0, dynamic: String? = nil) throws -> Value {
	let foundList = runtime.findRoutine("infix:<,>")
	let list = try #require(foundList, "routine infix:<,>")
	var builder = CodeBuilder(name: "owner", parameterCount: 0)
	let calleeConstant = builder.constant(rooted: callee)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let error = builder.newRegister()
	builder.emit(.newScalar, error, descriptor)
	if let dynamic {
		let outer = builder.constant(string: "outer")
		let variable = builder.newRegister()
		let holder = builder.newRegister()
		builder.emit(.newScalar, variable, descriptor)
		builder.emit(.loadConst, holder, outer)
		builder.emit(.assign, variable, holder)
		builder.addDynamicVariable(runtime.symbols.intern(dynamic), in: variable)
	}
	let window = builder.newRegister()
	let pair = builder.newRegisters(2)
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.bind(start)
	builder.emit(.closure, window, calleeConstant)
	builder.currentLine = line
	builder.emitCall(window, argumentCount: 0)
	builder.bind(end)
	builder.bind(target)
	builder.emit(.move, pair, window)
	builder.emit(.decont, pair.advanced(by: 1), error)
	builder.emitCallNative(list, pair, argumentCount: 2)
	builder.emit(.ret, pair)
	builder.addHandler(from: start, to: end, target: target, storingInto: error)
	return try assembleCode(&runtime, builder)
}

private func ownerResult(_ runtime: inout Runtime, _ outcome: RunOutcome) throws -> (value: Value, error: Value) {
	let list = try #require(outcome.returned, "\(outcome)")
	return (runtime.listValue(list.ref, 0), runtime.listValue(list.ref, 1))
}

// `() -> callee()`, with no handler: what the callee throws ends the run.
private func assembleCaller(_ runtime: inout Runtime, callee: Value) throws -> Value {
	var builder = CodeBuilder(name: "caller", parameterCount: 0)
	let window = emitCallOfClosure(&builder, callee)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// Runs code and tells whether the run ended in an `exit`.
private func runCatchingExit(_ runtime: inout Runtime, _ code: Value) -> Bool {
	runtime.exitStatus = nil
	do throws(Raise) {
		_ = try runtime.call(code)
		return false
	} catch {
		let exited = runtime.takeExit()
		if !exited {
			_ = runtime.takeFault()
		}
		return exited
	}
}

/// What an action throws to its own handler block: `die` for a `CATCH`, `warn`
/// for a `CONTROL`.
enum LeaveThrowKind: CaseIterable, Sendable, CustomTestStringConvertible {
	case die
	case warn

	var routine: String {
		self == .die ? "die" : "warn"
	}

	var categories: ExceptionCategories {
		self == .die ? .catch : .control
	}

	var testDescription: String { routine }
}

private enum BlockEnd {
	case take
	case decline
	case resume
}

// `(exception) -> …`, a handler block that reports `tag` and then takes the
// exception, declines it, or resumes it. `actions` are leave actions of the
// block itself.
private func assembleBlock(
	_ runtime: inout Runtime,
	_ log: NativeID,
	tag: String?,
	end: BlockEnd,
	actions: [Value] = []
) throws -> Value {
	var builder = CodeBuilder(name: "handler block", parameterCount: 1)
	var registers: [Register] = []
	for action in actions {
		let constant = builder.constant(rooted: action)
		let register = builder.newRegister()
		builder.emit(.closure, register, constant)
		registers.append(register)
	}
	let start = builder.newLabel()
	let rangeEnd = builder.newLabel()
	builder.bind(start)
	if let tag {
		emitLog(&builder, log, tag)
	}
	let flag = builder.newRegister()
	switch end {
	case .take:
		builder.emitLoadBool(flag, true)
	case .decline:
		builder.emitLoadBool(flag, false)
	case .resume:
		let name = builder.constant(symbol: runtime.symbols.intern("resume"))
		let window = builder.newRegister()
		builder.emit(.move, window, builder.parameter(0))
		builder.emitCallMethod(name, window, argumentCount: 1)
		builder.emitLoadBool(flag, true)
	}
	builder.emitEndHandler(flag)
	builder.bind(rangeEnd)
	let trailer = builder.newRegister()
	builder.emit(.loadNil, trailer)
	builder.emit(.ret, trailer)
	for register in registers {
		builder.addLeaveAction(from: start, to: rangeEnd, running: register)
	}
	return try assembleCode(&runtime, builder)
}

// `() -> report("caught")` after calling a closure of the code under a handler
// block of the given categories, and, with `outerTry`, a plain handler after
// it. The report is made at the target of the handlers, so it shows where the
// code went on.
private func assembleBlockOwner(
	_ runtime: inout Runtime,
	_ log: NativeID,
	block: Value,
	callee: Value,
	categories: ExceptionCategories = .catch,
	outerTry: Bool = false
) throws -> Value {
	var builder = CodeBuilder(name: "block owner", parameterCount: 0)
	let blockConstant = builder.constant(rooted: block)
	let calleeConstant = builder.constant(rooted: callee)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let error = builder.newRegister()
	let blockRegister = builder.newRegister()
	let window = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, error, descriptor)
	builder.emit(.closure, blockRegister, blockConstant)
	builder.bind(start)
	builder.emit(.closure, window, calleeConstant)
	builder.emitCall(window, argumentCount: 0)
	builder.bind(end)
	builder.bind(target)
	let done = emitLog(&builder, log, "caught")
	builder.emit(.ret, done)
	builder.addBlockHandler(from: start, to: end, target: target, categories: categories, block: blockRegister, group: 1)
	if outerTry {
		builder.addHandler(from: start, to: end, target: target, storingInto: error)
	}
	return try assembleCode(&runtime, builder)
}

// `() -> 1` when a handler of `last` took the exception, 0 when the callee
// returned.
private func assembleLoopOwner(_ runtime: inout Runtime, callee: Value) throws -> Value {
	var builder = CodeBuilder(name: "loop owner", parameterCount: 0)
	let calleeConstant = builder.constant(rooted: callee)
	let result = builder.newRegister()
	let window = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let lastTarget = builder.newLabel()
	builder.bind(start)
	builder.emit(.closure, window, calleeConstant)
	builder.emitCall(window, argumentCount: 0)
	builder.bind(end)
	builder.emitLoadInt(result, 0)
	builder.emit(.ret, result)
	builder.bind(lastTarget)
	builder.emitLoadInt(result, 1)
	builder.emit(.ret, result)
	builder.addLoopHandler(from: start, to: end, target: lastTarget, categories: .last)
	return try assembleCode(&runtime, builder)
}

// A routine that holds the token a `return` of nested code names, calls a
// closure of the scope, reports "after scope" and returns 5.
private func assembleRoutine(_ runtime: inout Runtime, _ log: NativeID, scope: Value) throws -> Value {
	var builder = CodeBuilder(name: "routine", parameterCount: 0)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$token")
	let token = builder.newRegister()
	precondition(token.index == 0, "the scope captures the token as register 0")
	builder.returnRegister = token
	builder.emit(.newScalar, token, descriptor)
	emitCallOfClosure(&builder, scope)
	emitLog(&builder, log, "after scope")
	let value = builder.newRegister()
	builder.emitLoadInt(value, 5)
	builder.emit(.ret, value)
	return try assembleCode(&runtime, builder)
}

// `() -> return value` out of the routine whose token is register 0 of the
// scope the action belongs to.
private func assembleReturningAction(_ runtime: inout Runtime) throws -> Value {
	try assembleAction(&runtime, name: "returning action") { runtime, builder in
		_ = builder.capture(register: Register(0))
		let token = builder.newRegister()
		let value = builder.newRegister()
		builder.emitLoadCapture(token, 0)
		builder.emitLoadInt(value, 99)
		builder.emitReturnFrom(value, token: token)
		return value
	}
}

private func makeRuntime(_ mode: HeapMode, handlerCapacity: Int) throws -> Runtime {
	var task = TaskConfiguration()
	task.registerCapacity = 1 << 16
	task.frameCapacity = 1 << 12
	task.safepointInterval = 4096
	task.backtrackCapacity = 1 << 14
	task.handlerCapacity = handlerCapacity
	return try Runtime(configuration: mode.configuration, task: task)
}

// MARK: What an action can do

@Suite("VM: what a leave action can do")
struct VMLeaveActionBehaviourTests {
	@Test(arguments: HeapMode.allCases)
	func anActionWithATryInsideRunsToItsEnd(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let action = try assembleAction(&runtime, name: "action with try") { runtime, builder in
			let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
			let error = builder.newRegister()
			let start = builder.newLabel()
			let end = builder.newLabel()
			let target = builder.newLabel()
			builder.emit(.newScalar, error, descriptor)
			builder.bind(start)
			try emitDie(&runtime, &builder, "inside")
			builder.bind(end)
			builder.bind(target)
			builder.addHandler(from: start, to: end, target: target, storingInto: error)
			return emitLog(&builder, say, "after try")
		}
		let scope = try assemblePlainScope(&runtime, actions: [action])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let errorIsException = runtime.isException(result.error)
		#expect(log.texts == ["after try"])
		#expect(result.value == .int(1))
		#expect(!errorIsException)
	}

	@Test(arguments: HeapMode.allCases)
	func anActionWithATryInsideDoesNotTouchTheExceptionThatEndedTheScope(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let action = try assembleAction(&runtime, name: "action with try") { runtime, builder in
			let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
			let error = builder.newRegister()
			let start = builder.newLabel()
			let end = builder.newLabel()
			let target = builder.newLabel()
			builder.emit(.newScalar, error, descriptor)
			builder.bind(start)
			try emitDie(&runtime, &builder, "inside")
			builder.bind(end)
			builder.bind(target)
			builder.addHandler(from: start, to: end, target: target, storingInto: error)
			return emitLog(&builder, say, "after try")
		}
		let scope = try assembleFailingScope(&runtime, actions: [action], message: "body")
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(log.texts == ["after try"])
		#expect(message == "body")
	}

	@Test(arguments: HeapMode.allCases)
	func aFailingActionBetweenOthersDoesNotStopThem(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let first = try assembleTagAction(&runtime, say, "a")
		let failing = try assembleThrower(&runtime, message: "boom")
		let last = try assembleTagAction(&runtime, say, "b")
		let scope = try assemblePlainScope(&runtime, actions: [first, failing, last])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let name = runtime.typeName(of: result.error)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(log.texts == ["a", "b"])
		#expect(name == "X::AdHoc")
		#expect(message == "boom")
	}

	@Test(arguments: HeapMode.allCases)
	func theFirstOfTwoActionsMayFailAndTheSecondStillRuns(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let failing = try assembleThrower(&runtime, message: "first")
		let second = try assembleTagAction(&runtime, say, "second")
		let scope = try assemblePlainScope(&runtime, actions: [failing, second])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(log.texts == ["second"])
		#expect(message == "first")
	}

	@Test(arguments: HeapMode.allCases)
	func twoFailingActionsMakeOneExceptionThatStandsForBoth(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let actions = [
			try assembleTagAction(&runtime, say, "a"),
			try assembleThrower(&runtime, message: "first"),
			try assembleTagAction(&runtime, say, "b"),
			try assembleThrower(&runtime, message: "second"),
			try assembleTagAction(&runtime, say, "c"),
		]
		let scope = try assemblePlainScope(&runtime, actions: actions)
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let name = runtime.typeName(of: result.error)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(log.texts == ["a", "b", "c"])
		#expect(name == "X::PhaserExceptions")
		#expect(message == "Multiple exceptions were thrown by LEAVE/POST phasers")
	}

	@Test(arguments: HeapMode.allCases)
	func anExitInAnActionEndsTheRunAfterTheOtherActions(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let exit = try routineID(&runtime, "exit")
		let leaving = try assembleAction(&runtime, name: "exit") { runtime, builder in
			let window = builder.newRegister()
			builder.emitLoadInt(window, 3)
			builder.emitCallNative(exit, window, argumentCount: 1)
			return window
		}
		let first = try assembleTagAction(&runtime, say, "a")
		let last = try assembleTagAction(&runtime, say, "b")
		let scope = try assemblePlainScope(&runtime, actions: [first, leaving, last])
		let owner = try assembleOwner(&runtime, callee: scope)
		let exited = runCatchingExit(&runtime, owner)
		let status = runtime.exitStatus
		let depth = runtime.frameDepth
		#expect(exited)
		#expect(status == 3)
		// An exit ends the run at once: the actions after it do not run.
		#expect(log.texts == ["a"])
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func anExitInAnActionComesBeforeTheExceptionThatEndedTheScope(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let exit = try routineID(&runtime, "exit")
		let leaving = try assembleAction(&runtime, name: "exit") { runtime, builder in
			let window = builder.newRegister()
			builder.emitLoadInt(window, 4)
			builder.emitCallNative(exit, window, argumentCount: 1)
			return window
		}
		let after = try assembleTagAction(&runtime, say, "a")
		let scope = try assembleFailingScope(&runtime, actions: [leaving, after], message: "body")
		let owner = try assembleOwner(&runtime, callee: scope)
		let exited = runCatchingExit(&runtime, owner)
		let status = runtime.exitStatus
		#expect(exited)
		#expect(status == 4)
		// The exit comes first, so the closure after it does not run.
		#expect(log.texts == [])
	}

	@Test(arguments: HeapMode.allCases)
	func aReturnToARoutineBelowTheScopeEndsItAndTheNextActionsRun(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let returning = try assembleReturningAction(&runtime)
		let first = try assembleTagAction(&runtime, say, "a")
		let last = try assembleTagAction(&runtime, say, "b")
		let scope = try assembleScope(&runtime, actions: [first, returning, last], capturesMaker: true) { _, _, _, _ in }
		let routine = try assembleRoutine(&runtime, say, scope: scope)
		let owner = try assembleOwner(&runtime, callee: routine)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let errorIsException = runtime.isException(result.error)
		// The return of the action ends the routine: what stands behind the
		// scope does not run, and the value of the `return` comes out.
		#expect(log.texts == ["a", "b"])
		#expect(result.value == .int(99))
		#expect(!errorIsException)
	}

	@Test(arguments: HeapMode.allCases)
	func anActionThatRunsAScopeWithActionsOfItsOwn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let innerFirst = try assembleTagAction(&runtime, say, "i1")
		let innerSecond = try assembleTagAction(&runtime, say, "i2")
		let inner = try assemblePlainScope(&runtime, actions: [innerFirst, innerSecond])
		let nested = try assembleAction(&runtime, name: "nested") { runtime, builder in
			emitCallOfClosure(&builder, inner)
		}
		let outerFirst = try assembleTagAction(&runtime, say, "o1")
		let outerLast = try assembleTagAction(&runtime, say, "o3")
		let scope = try assemblePlainScope(&runtime, actions: [outerFirst, nested, outerLast])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let errorIsException = runtime.isException(result.error)
		#expect(log.texts == ["o1", "i1", "i2", "o3"])
		#expect(result.value == .int(1))
		#expect(!errorIsException)
	}

	@Test(arguments: HeapMode.allCases)
	func theActionsOfANestedScopeRunWhenItsBodyFailsAndTheFailureIsTheActions(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let innerFirst = try assembleTagAction(&runtime, say, "i1")
		let innerSecond = try assembleTagAction(&runtime, say, "i2")
		let inner = try assembleFailingScope(&runtime, actions: [innerFirst, innerSecond], message: "inner")
		let nested = try assembleAction(&runtime, name: "nested") { runtime, builder in
			emitCallOfClosure(&builder, inner)
		}
		let outerFirst = try assembleTagAction(&runtime, say, "o1")
		let outerLast = try assembleTagAction(&runtime, say, "o3")
		let scope = try assemblePlainScope(&runtime, actions: [outerFirst, nested, outerLast])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(log.texts == ["o1", "i1", "i2", "o3"])
		#expect(message == "inner")
	}

	@Test(arguments: HeapMode.allCases)
	func aFailingActionOfANestedScopeFailsTheActionThatRanIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let innerFirst = try assembleTagAction(&runtime, say, "i1")
		let innerFailing = try assembleThrower(&runtime, message: "innerfail")
		let innerLast = try assembleTagAction(&runtime, say, "i2")
		let inner = try assemblePlainScope(&runtime, actions: [innerFirst, innerFailing, innerLast])
		let nested = try assembleAction(&runtime, name: "nested") { runtime, builder in
			emitCallOfClosure(&builder, inner)
		}
		let outerFirst = try assembleTagAction(&runtime, say, "o1")
		let outerLast = try assembleTagAction(&runtime, say, "o3")
		let scope = try assemblePlainScope(&runtime, actions: [outerFirst, nested, outerLast])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(log.texts == ["o1", "i1", "i2", "o3"])
		#expect(message == "innerfail")
	}

	@Test(arguments: LeaveThrowKind.allCases, HeapMode.allCases)
	func anActionWithAHandlerBlockThatResumesGoesOnAfterTheThrow(throwing: LeaveThrowKind, mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let block = try assembleBlock(&runtime, say, tag: nil, end: .resume)
		let throwingRoutine = try routineID(&runtime, throwing.routine)
		let action = try assembleAction(&runtime, name: "action with a handler block") { runtime, builder in
			let blockConstant = builder.constant(rooted: block)
			let text = builder.constant(string: "thrown")
			let blockRegister = builder.newRegister()
			let window = builder.newRegister()
			let start = builder.newLabel()
			let end = builder.newLabel()
			let target = builder.newLabel()
			builder.emit(.closure, blockRegister, blockConstant)
			builder.bind(start)
			builder.emit(.loadConst, window, text)
			builder.emitCallNative(throwingRoutine, window, argumentCount: 1)
			builder.bind(end)
			builder.bind(target)
			builder.addBlockHandler(from: start, to: end, target: target, categories: throwing.categories, block: blockRegister, group: 1)
			return emitLog(&builder, say, "after throw")
		}
		let scope = try assemblePlainScope(&runtime, actions: [action])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let errorIsException = runtime.isException(result.error)
		#expect(log.texts == ["after throw"])
		#expect(result.value == .int(1))
		#expect(!errorIsException)
	}

	// The exception belongs to the code the handler block was called for, and
	// the thrower of it lies below the scope that is ending: the resumption
	// ends the action and goes no further.
	@Test(arguments: HeapMode.allCases)
	func aResumeOfAnExceptionFromOutsideTheActionIsIgnored(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let resuming = try assembleAction(&runtime, name: "resuming action") { runtime, builder in
			_ = builder.capture(register: Register(0))
			let invocant = builder.newRegister()
			builder.emitLoadCapture(invocant, 0)
			let name = builder.constant(symbol: runtime.symbols.intern("resume"))
			builder.emitCallMethod(name, invocant, argumentCount: 1)
			return invocant
		}
		let after = try assembleTagAction(&runtime, say, "b")
		let scope = try assembleScope(&runtime, actions: [resuming, after], capturesMaker: true) { _, _, _, _ in }
		// The block is called with the exception as register 0; the scope it
		// runs captures that register.
		var blockBuilder = CodeBuilder(name: "block with scope", parameterCount: 1)
		_ = emitCallOfClosure(&blockBuilder, scope)
		let flag = blockBuilder.newRegister()
		blockBuilder.emitLoadBool(flag, true)
		blockBuilder.emitEndHandler(flag)
		let block = try assembleCode(&runtime, blockBuilder)
		let thrower = try assembleAction(&runtime, name: "thrower") { runtime, builder in
			try emitDie(&runtime, &builder, "outer")
			return emitLog(&builder, say, "after die")
		}
		let owner = try assembleBlockOwner(&runtime, say, block: block, callee: thrower)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let depth = runtime.frameDepth
		#expect(outcome.returned != nil, "\(outcome)")
		#expect(log.texts == ["b", "caught"])
		#expect(depth == 0)
	}
}

// MARK: Unwinding of every kind through a frame with actions

@Suite("VM: leave actions of the frames an unwinding gives up")
struct VMLeaveUnwindingKindTests {
	// The frame with `a1` and `a2` calls the frame with `b1`, which fails.
	private func assembleChain(_ runtime: inout Runtime, _ say: NativeID, innerBody: ScopeBody) throws -> Value {
		let innerAction = try assembleTagAction(&runtime, say, "b1")
		let inner = try assembleScope(&runtime, actions: [innerAction], body: innerBody)
		let first = try assembleTagAction(&runtime, say, "a1")
		let second = try assembleTagAction(&runtime, say, "a2")
		return try assembleCallingScope(&runtime, actions: [first, second], callee: inner)
	}

	@Test(arguments: HeapMode.allCases)
	func aTryCutsBackThroughTwoFramesWithActionsInnermostFirst(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let outer = try assembleChain(&runtime, say) { runtime, builder, _, _ in
			try emitDie(&runtime, &builder, "body")
		}
		let owner = try assembleOwner(&runtime, callee: outer)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		let depth = runtime.frameDepth
		#expect(log.texts == ["b1", "a1", "a2"])
		#expect(message == "body")
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aLastFromTheInnerFrameLeavesBothFramesThroughTheirActions(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let last = try routineID(&runtime, "last")
		let outer = try assembleChain(&runtime, say) { runtime, builder, _, _ in
			let window = builder.newRegister()
			builder.emitCallNative(last, window, argumentCount: 0)
		}
		let owner = try assembleLoopOwner(&runtime, callee: outer)
		let outcome = runCode(&runtime, owner)
		let depth = runtime.frameDepth
		#expect(outcome == .value(.int(1)))
		#expect(log.texts == ["b1", "a1", "a2"])
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aHandlerBlockThatTakesRunsBeforeTheActionsOfTheFramesItEnds(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let outer = try assembleChain(&runtime, say) { runtime, builder, _, _ in
			try emitDie(&runtime, &builder, "body")
		}
		let block = try assembleBlock(&runtime, say, tag: "block", end: .take)
		let owner = try assembleBlockOwner(&runtime, say, block: block, callee: outer)
		let outcome = runCode(&runtime, owner)
		let depth = runtime.frameDepth
		#expect(outcome.returned != nil, "\(outcome)")
		#expect(log.texts == ["block", "b1", "a1", "a2", "caught"])
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aHandlerBlockThatDeclinesGivesUpItsOwnFrameThroughItsActionsFirst(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let outer = try assembleChain(&runtime, say) { runtime, builder, _, _ in
			try emitDie(&runtime, &builder, "body")
		}
		let blockLeave = try assembleTagAction(&runtime, say, "block-leave")
		let block = try assembleBlock(&runtime, say, tag: "block", end: .decline, actions: [blockLeave])
		let owner = try assembleBlockOwner(&runtime, say, block: block, callee: outer, outerTry: true)
		let outcome = runCode(&runtime, owner)
		let depth = runtime.frameDepth
		#expect(outcome.returned != nil, "\(outcome)")
		#expect(log.texts == ["block", "block-leave", "b1", "a1", "a2", "caught"])
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aResumeGivesUpTheFrameOfTheBlockThroughItsActions(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let thrower = try assembleAction(&runtime, name: "thrower") { runtime, builder in
			try emitDie(&runtime, &builder, "resumable")
			return emitLog(&builder, say, "after die")
		}
		let blockLeave = try assembleTagAction(&runtime, say, "block-leave")
		let block = try assembleBlock(&runtime, say, tag: "block", end: .resume, actions: [blockLeave])
		let owner = try assembleBlockOwner(&runtime, say, block: block, callee: thrower)
		let outcome = runCode(&runtime, owner)
		let depth = runtime.frameDepth
		#expect(outcome.returned != nil, "\(outcome)")
		#expect(log.texts == ["block", "block-leave", "after die", "caught"])
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aReturnThroughTwoFramesRunsTheirActionsInnermostFirst(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let secondAction = try assembleTagAction(&runtime, say, "f2")
		let second = try assembleScope(&runtime, actions: [secondAction], capturesMaker: true) { runtime, builder, _, _ in
			let value = builder.newRegister()
			builder.emitLoadInt(value, 7)
			builder.emitReturnFrom(value, token: Register(0))
		}
		let firstAction = try assembleTagAction(&runtime, say, "f1")
		let first = try assembleCallingScope(&runtime, actions: [firstAction], callee: second, capturesMaker: true)
		let routine = try assembleRoutine(&runtime, say, scope: first)
		let owner = try assembleOwner(&runtime, callee: routine)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let depth = runtime.frameDepth
		// The routine ended with the value of the return; its own end did not run.
		#expect(log.texts == ["f2", "f1"])
		#expect(result.value == .int(7))
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aReturnOutOfTheFrameTheRunBeganWithRunsItsActions(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let first = try assembleTagAction(&runtime, say, "a")
		let second = try assembleTagAction(&runtime, say, "b")
		let scope = try assembleScope(&runtime, actions: [first, second]) { runtime, builder, _, _ in
			let value = builder.newRegister()
			builder.emitLoadInt(value, 7)
			builder.emitLeaveReturn(value)
		}
		let outcome = runCode(&runtime, scope)
		let depth = runtime.frameDepth
		#expect(outcome == .value(.int(7)))
		#expect(log.texts == ["a", "b"])
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aFailingActionTakesThePlaceOfAReturnOutOfTheFrameTheRunBeganWith(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let first = try assembleTagAction(&runtime, say, "a")
		let failing = try assembleThrower(&runtime, message: "in leave")
		let scope = try assembleScope(&runtime, actions: [first, failing]) { runtime, builder, _, _ in
			let value = builder.newRegister()
			builder.emitLoadInt(value, 7)
			builder.emitLeaveReturn(value)
		}
		let outcome = runCode(&runtime, scope)
		let fault = try #require(outcome.failure, "\(outcome)")
		let depth = runtime.frameDepth
		#expect(fault.message == "in leave")
		#expect(log.texts == ["a"])
		#expect(depth == 0)
	}
}

// MARK: Limits and the instruction that ends an action

@Suite("VM: nesting of leave actions and the end of an action")
struct VMLeaveNestingTests {
	@Test(arguments: HeapMode.allCases)
	func anActionBeyondTheNestingLimitCountsAsFailedAndTheRunGoesOn(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode, handlerCapacity: 4)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		// Seven scopes, each running the next one from its action, which keeps
		// what the next one throws. The innermost reports "innermost".
		let innermost = try assembleTagAction(&runtime, say, "innermost")
		var next = try assemblePlainScope(&runtime, actions: [innermost])
		for level in stride(from: 6, through: 1, by: -1) {
			let action = try assembleTryingAction(&runtime, say, callee: next, tag: "done \(level)")
			next = try assemblePlainScope(&runtime, actions: [action])
		}
		let owner = try assembleOwner(&runtime, callee: next)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let depth = runtime.frameDepth
		let errorIsException = runtime.isException(result.error)
		// Three actions fit; the fourth could not be entered and failed.
		#expect(log.texts == ["done 3", "done 2", "done 1"])
		#expect(!errorIsException)
		#expect(depth == 0)
		// What the unwindings held is gone: the same run gives the same.
		let again = runCodeKeepingResult(&runtime, owner)
		#expect(again.returned != nil, "\(again)")
		#expect(log.texts.count == 6)
	}

	@Test func theEndOfAnActionInPlainCodeIsAFailureOfTheRun() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "stray end", parameterCount: 0)
		_ = builder.newRegister()
		builder.emitEndLeave()
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		#expect(outcome.failure?.code == .invalidOperand)
	}

	@Test func theEndOfAnActionInCodeThatACallerRunsIsAFailureOfTheRun() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "stray end", parameterCount: 0)
		_ = builder.newRegister()
		builder.emitEndLeave()
		let code = try assembleCode(&runtime, builder)
		let caller = try assembleCaller(&runtime, callee: code)
		let outcome = runCode(&runtime, caller)
		let depth = runtime.frameDepth
		#expect(outcome.failure?.code == .invalidOperand)
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func anActionThatEndsWithTheEndOfAnActionFailsAndTheOthersRun(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		var builder = CodeBuilder(name: "stray end", parameterCount: 0)
		_ = builder.newRegister()
		builder.emitEndLeave()
		let stray = try assembleCode(&runtime, builder)
		let after = try assembleTagAction(&runtime, say, "b")
		let scope = try assemblePlainScope(&runtime, actions: [stray, after])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let errorIsException = runtime.isException(result.error)
		#expect(log.texts == ["b"])
		#expect(errorIsException)
	}
}

// MARK: What an action sees of the frames around it

@Suite("VM: what a leave action sees of the frames around it")
struct VMLeaveSurroundingsTests {
	private func assembleLookup(_ runtime: inout Runtime, _ log: NativeID, name: String) throws -> Value {
		let symbol = runtime.symbols.intern(name)
		let lookup = runtime.intrinsics.dynamicVariable
		return try assembleAction(&runtime, name: "lookup") { runtime, builder in
			let window = builder.newRegister()
			builder.emitLoadInt(window, Int64(symbol.id))
			builder.emitCallNative(lookup, window, argumentCount: 1)
			builder.emitCallNative(log, window, argumentCount: 1)
			return window
		}
	}

	// Declares `$*x` holding "inside" in the scope: for the whole range when
	// `coversTheJump`, up to the jump out of it when not.
	private func assembleScopeWithVariable(_ runtime: inout Runtime, actions: [Value], coversTheJump: Bool) throws -> Value {
		try assembleScope(&runtime, actions: actions) { runtime, builder, start, end in
			let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$*x")
			let text = builder.constant(string: "inside")
			let variable = builder.newRegister()
			let holder = builder.newRegister()
			builder.emit(.newScalar, variable, descriptor)
			builder.emit(.loadConst, holder, text)
			builder.emit(.assign, variable, holder)
			let name = runtime.symbols.intern("$*x")
			if coversTheJump {
				builder.addDynamicVariable(name, in: variable, from: start, to: end)
			} else {
				let before = builder.newLabel()
				builder.bind(before)
				builder.addDynamicVariable(name, in: variable, from: start, to: before)
			}
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aDynamicVariableOfTheFrameThatIsLeftIsSeenWhereTheFrameStands(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let lookup = try assembleLookup(&runtime, say, name: "$*x")
		let scope = try assembleScopeWithVariable(&runtime, actions: [lookup], coversTheJump: true)
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let errorIsException = runtime.isException(result.error)
		#expect(log.texts == ["inside"])
		#expect(!errorIsException)
	}

	@Test(arguments: HeapMode.allCases)
	func aDynamicVariableWhoseScopeEndedBeforeTheJumpIsNotSeen(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let lookup = try assembleLookup(&runtime, say, name: "$*x")
		let scope = try assembleScopeWithVariable(&runtime, actions: [lookup], coversTheJump: false)
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let errorIsException = runtime.isException(result.error)
		// What is found is no text: a `Failure` stands for a variable that
		// is not there, and nothing is thrown while nobody uses it.
		#expect(log.texts == ["?"])
		#expect(!errorIsException)
	}

	@Test(arguments: HeapMode.allCases)
	func aDynamicVariableOfACallerIsSeenThroughTheFrameThatIsLeft(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let lookup = try assembleLookup(&runtime, say, name: "$*y")
		let scope = try assemblePlainScope(&runtime, actions: [lookup])
		let owner = try assembleOwner(&runtime, callee: scope, dynamic: "$*y")
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let errorIsException = runtime.isException(result.error)
		#expect(log.texts == ["outer"])
		#expect(!errorIsException)
	}

	@Test(arguments: HeapMode.allCases)
	func theCallFramesAboveTheActionAreTheFrameThatIsLeftAndItsCaller(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let callframe = try routineID(&runtime, "callframe")
		let lineName = runtime.symbols.intern("line")
		let action = try assembleAction(&runtime, name: "call frames") { runtime, builder in
			let method = builder.constant(symbol: lineName)
			let own = builder.newRegister()
			builder.emitLoadInt(own, 2)
			builder.emitCallNative(callframe, own, argumentCount: 1)
			builder.emitCallMethod(method, own, argumentCount: 1)
			builder.emitCallNative(say, own, argumentCount: 1)
			let caller = builder.newRegister()
			builder.emitLoadInt(caller, 3)
			builder.emitCallNative(callframe, caller, argumentCount: 1)
			builder.emitCallMethod(method, caller, argumentCount: 1)
			builder.emitCallNative(say, caller, argumentCount: 1)
			return caller
		}
		let scope = try assembleScope(&runtime, actions: [action], leaveLine: 42) { _, _, _, _ in }
		let owner = try assembleOwner(&runtime, callee: scope, line: 7)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let errorIsException = runtime.isException(result.error)
		// Level 1 is the code the action is called through; 2 is the frame
		// that is left, at the jump; 3 is the code that called that frame.
		// The line of a frame is a string.
		#expect(log.texts == ["42", "7"])
		#expect(!errorIsException)
	}
}
