// Tests of the leave actions that the blocks running at the exit of a scope
// are made of: the flag that gives an action the value its scope ended with,
// the flag of a check made after the scope that gives way to what failed
// before it, the exception that stands for several failed actions, and the
// error variable that already holds the exception when the actions run.
//
// Every action reports through one native function that appends to a log
// kept by the test: a number as `Int(n)`, a text as `Str(t)`, anything else
// as its type name and `D` or `U` for defined or undefined.

import RakuKitCore
import Testing

// MARK: Support

private func registerOutcomeLog(_ runtime: inout Runtime, _ log: CallLog) -> NativeID {
	runtime.registerRoutine("test:outcome") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
		guard arguments.count > 0 else {
			log.texts.append("none")
			return .int(0)
		}
		let value = inner.heap.decont(arguments[0])
		if value.isInt {
			log.texts.append("Int(\(value.intValue))")
		} else if inner.heap.isStr(value) {
			log.texts.append("Str(\(inner.heap.string(of: value)))")
		} else {
			let defined = inner.heap.isDefined(value)
			log.texts.append("\(inner.typeName(of: value)):\(defined ? "D" : "U")")
		}
		return .int(0)
	}
}

private func emitDie(_ runtime: inout Runtime, _ builder: inout CodeBuilder, _ message: String) throws {
	let die = try dieRoutine(&runtime)
	let text = builder.constant(string: message)
	let window = builder.newRegister()
	builder.emit(.loadConst, window, text)
	builder.emitCallNative(die, window, argumentCount: 1)
}

// `() -> report(tag)`.
private func assembleTagAction(_ runtime: inout Runtime, _ log: NativeID, _ tag: String) throws -> Value {
	var builder = CodeBuilder(name: "report \(tag)", parameterCount: 0)
	let text = builder.constant(string: tag)
	let window = builder.newRegister()
	builder.emit(.loadConst, window, text)
	builder.emitCallNative(log, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// `(outcome) -> report(outcome)`, and with `failing` a `die` after the report.
private func assembleOutcomeAction(_ runtime: inout Runtime, _ log: NativeID, failing message: String? = nil) throws -> Value {
	var builder = CodeBuilder(name: "outcome action", parameterCount: 1)
	let window = builder.newRegister()
	builder.emit(.move, window, builder.parameter(0))
	builder.emitCallNative(log, window, argumentCount: 1)
	if let message {
		try emitDie(&runtime, &builder, message)
	}
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// How the code of a scope ends.
private enum ScopeEnd {
	// A jump out of the range; the number, when there is one, is stored in
	// the register of the outcome first.
	case leave(storing: Int64?)
	// A return of a number out of the range, which is the body of the code.
	case leaveReturn(Int64)
	// An exception.
	case die(String)
}

private struct ActionSpec {
	var closure: Value
	var flags: LeaveInfo.Flags = []
}

// A scope with leave actions, declared in the order given. A scope that
// returns is the body of its code (`frameScope`); any other has a register
// for its outcome, cleared at the entry. With `capturesMaker` register 0
// holds register 0 of the code that makes it.
private func assembleScope(
	_ runtime: inout Runtime,
	end: ScopeEnd,
	actions: [ActionSpec],
	capturesMaker: Bool = false
) throws -> Value {
	var builder = CodeBuilder(name: "scope", parameterCount: 0)
	if capturesMaker {
		_ = builder.capture(register: Register(0))
		let held = builder.newRegister()
		precondition(held.index == 0, "the register of the maker is the first one")
		builder.emitLoadCapture(held, 0)
	}
	let outcomeRegister = builder.newRegister()
	builder.emit(.loadNil, outcomeRegister)
	var registers: [Register] = []
	for action in actions {
		let constant = builder.constant(rooted: action.closure)
		let register = builder.newRegister()
		builder.emit(.closure, register, constant)
		registers.append(register)
	}
	let start = builder.newLabel()
	let rangeEnd = builder.newLabel()
	var isFrameScope = false
	builder.bind(start)
	switch end {
	case .leave(let stored):
		if let stored {
			builder.emitLoadInt(outcomeRegister, stored)
		}
		builder.emitLeave(to: rangeEnd)
	case .leaveReturn(let value):
		let register = builder.newRegister()
		builder.emitLoadInt(register, value)
		builder.emitLeaveReturn(register)
		isFrameScope = true
	case .die(let message):
		try emitDie(&runtime, &builder, message)
	}
	builder.bind(rangeEnd)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 1)
	builder.emit(.ret, result)
	for (index, action) in actions.enumerated() {
		var flags = action.flags
		if isFrameScope {
			flags.insert(.frameScope)
		}
		builder.addLeaveAction(
			from: start,
			to: rangeEnd,
			running: registers[index],
			passing: nil,
			outcome: isFrameScope ? nil : outcomeRegister,
			flags: flags
		)
	}
	return try assembleCode(&runtime, builder)
}

// `() -> (value, $!)`: calls a closure of the code under a plain handler.
private func assembleOwner(_ runtime: inout Runtime, callee: Value) throws -> Value {
	let foundList = runtime.findRoutine("infix:<,>")
	let list = try #require(foundList, "routine infix:<,>")
	var builder = CodeBuilder(name: "owner", parameterCount: 0)
	let calleeConstant = builder.constant(rooted: callee)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let error = builder.newRegister()
	precondition(error.index == 0, "the scope captures the error variable as register 0")
	builder.emit(.newScalar, error, descriptor)
	let window = builder.newRegister()
	let pair = builder.newRegisters(2)
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.bind(start)
	builder.emit(.closure, window, calleeConstant)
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

// `(…) -> report(type of $!)`: an action that reads the error variable of the
// code that made the scope, through the scope.
private func assembleErrorReadingAction(_ runtime: inout Runtime, _ log: NativeID) throws -> Value {
	var builder = CodeBuilder(name: "error reading action", parameterCount: 0)
	_ = builder.capture(register: Register(0))
	let cell = builder.newRegister()
	let window = builder.newRegister()
	builder.emitLoadCapture(cell, 0)
	builder.emit(.decont, window, cell)
	builder.emitCallNative(log, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// The exceptions an `X::PhaserExceptions` holds, as their messages. The class
// is declared with the attribute the library gives it.
private func declarePhaserExceptions(_ runtime: inout Runtime) throws -> TypeID {
	let type = try runtime.declareClass(name: ExceptionName.phaserExceptions.name, parents: [.exception])
	runtime.declareAttribute(AttributeDeclaration(name: "exceptions", sigil: .array, isPublic: true), in: type)
	runtime.composeClass(type)
	return type
}

private func heldMessages(_ runtime: inout Runtime, _ exception: Value, of type: TypeID) throws -> [String] {
	for member in runtime.types.mro(of: type) {
		guard let index = runtime.types.attributeIndex(named: "exceptions", sigil: .array, in: member) else {
			continue
		}
		let attribute = try runtime.attribute(of: exception, declaredBy: member, index: index)
		let content = runtime.heap.decont(attribute)
		let list = keepValue(&runtime, content)
		var messages: [String] = []
		for element in listElements(&runtime, list) {
			messages.append(runtime.exceptionMessage(of: element))
		}
		return messages
	}
	Issue.record("the exception has no attribute for the exceptions")
	return []
}

// MARK: The flags

@Suite("Leave actions of phasers: the flags")
struct PhaserLeaveFlagTests {
	@Test func theFlagsAreBitsOfTheirOwn() {
		let all: [LeaveInfo.Flags] = [.frameScope, .onFailure, .onSuccess, .passesOutcome, .isPost]
		#expect(LeaveInfo.Flags.passesOutcome.rawValue == 1 << 3)
		#expect(LeaveInfo.Flags.isPost.rawValue == 1 << 4)
		var seen: UInt8 = 0
		for flag in all {
			#expect(seen & flag.rawValue == 0)
			seen |= flag.rawValue
		}
		let both: LeaveInfo.Flags = [.passesOutcome, .isPost]
		#expect(both.contains(.passesOutcome))
		#expect(both.contains(.isPost))
		#expect(!both.contains(.onFailure))
	}

	@Test(arguments: HeapMode.allCases)
	func theFlagsAreKeptWithTheActionsOfTheCode(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let plain = try assembleOutcomeAction(&runtime, report)
		let actions = [
			ActionSpec(closure: plain, flags: [.passesOutcome]),
			ActionSpec(closure: plain, flags: [.passesOutcome, .isPost]),
			ActionSpec(closure: plain),
		]
		let scope = try assembleScope(&runtime, end: .leave(storing: 1), actions: actions)
		let entries = runtime.heap.leaveActions(of: scope.ref)
		#expect(entries.count == 3)
		#expect(entries.map { $0.flags & LeaveInfo.Flags.passesOutcome.rawValue != 0 } == [true, true, false])
		#expect(entries.map { $0.flags & LeaveInfo.Flags.isPost.rawValue != 0 } == [false, true, false])
	}

	@Test func theCategoryOfControlExceptionsCoversEveryKindAndNothingElse() {
		let kinds: [ExceptionCategories] = [
			.next, .redo, .last, .return, .take, .warn, .succeed, .proceed, .emit, .done, .otherControl,
		]
		for kind in kinds {
			#expect(ExceptionCategories.control.contains(kind))
		}
		#expect(!ExceptionCategories.control.contains(.catch))
		#expect(ExceptionCategories.control.rawValue == 0xFFE)
		#expect(ExceptionCategories.otherControl.rawValue == 1 << 11)
	}
}

// MARK: The value of the scope

@Suite("Leave actions of phasers: the value of the scope")
struct PhaserLeaveOutcomeTests {
	@Test(arguments: HeapMode.allCases)
	func anActionGetsWhatTheCodeStoredInTheRegisterOfTheOutcome(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let action = try assembleOutcomeAction(&runtime, report)
		let scope = try assembleScope(&runtime, end: .leave(storing: 7), actions: [ActionSpec(closure: action, flags: [.passesOutcome])])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		#expect(log.texts == ["Int(7)"])
		#expect(result.value == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func anActionOfTheBodyOfTheCodeGetsTheValueTheFrameReturns(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let action = try assembleOutcomeAction(&runtime, report)
		let scope = try assembleScope(&runtime, end: .leaveReturn(42), actions: [ActionSpec(closure: action, flags: [.passesOutcome])])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		#expect(log.texts == ["Int(42)"])
		#expect(result.value == .int(42))
	}

	@Test(arguments: HeapMode.allCases)
	func aScopeThatStoredNothingPassesNil(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let action = try assembleOutcomeAction(&runtime, report)
		let scope = try assembleScope(&runtime, end: .leave(storing: nil), actions: [ActionSpec(closure: action, flags: [.passesOutcome])])
		let owner = try assembleOwner(&runtime, callee: scope)
		_ = runCodeKeepingResult(&runtime, owner)
		#expect(log.texts == ["Nil:U"])
	}

	@Test(arguments: HeapMode.allCases)
	func aScopeEndedByAnExceptionPassesNilAndTheExceptionGoesOn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let action = try assembleOutcomeAction(&runtime, report)
		let scope = try assembleScope(&runtime, end: .die("body"), actions: [ActionSpec(closure: action, flags: [.passesOutcome])])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(log.texts == ["Nil:U"])
		#expect(message == "body")
	}

	@Test(arguments: HeapMode.allCases)
	func anActionThatDoesNotAskForTheOutcomeIsCalledWithNoArgument(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let action = try assembleTagAction(&runtime, report, "plain")
		let scope = try assembleScope(&runtime, end: .leave(storing: 7), actions: [ActionSpec(closure: action)])
		let owner = try assembleOwner(&runtime, callee: scope)
		_ = runCodeKeepingResult(&runtime, owner)
		#expect(log.texts == ["Str(plain)"])
	}
}

// MARK: Checks made after the scope

@Suite("Leave actions of phasers: checks after the scope")
struct PhaserLeaveCheckTests {
	@Test(arguments: HeapMode.allCases)
	func aCheckRunsWhenNothingBeforeItHasFailed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let first = try assembleTagAction(&runtime, report, "first")
		let check = try assembleOutcomeAction(&runtime, report)
		let actions = [ActionSpec(closure: first), ActionSpec(closure: check, flags: [.passesOutcome, .isPost])]
		let scope = try assembleScope(&runtime, end: .leaveReturn(5), actions: actions)
		let owner = try assembleOwner(&runtime, callee: scope)
		_ = runCodeKeepingResult(&runtime, owner)
		#expect(log.texts == ["Str(first)", "Int(5)"])
	}

	@Test(arguments: HeapMode.allCases)
	func aCheckIsPassedOverOnceAnotherActionHasFailed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let failing = try assembleThrower(&runtime, message: "first")
		let after = try assembleTagAction(&runtime, report, "after")
		let check = try assembleTagAction(&runtime, report, "check")
		let actions = [
			ActionSpec(closure: failing),
			ActionSpec(closure: after),
			ActionSpec(closure: check, flags: [.isPost]),
		]
		let scope = try assembleScope(&runtime, end: .leave(storing: 1), actions: actions)
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		// What is not a check goes on after a failure; the check does not.
		#expect(log.texts == ["Str(after)"])
		#expect(message == "first")
	}

	@Test(arguments: HeapMode.allCases)
	func aCheckThatFailsAfterASuccessfulScopeThrowsItsException(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let check = try assembleOutcomeAction(&runtime, report, failing: "check failed")
		let scope = try assembleScope(&runtime, end: .leave(storing: 1), actions: [ActionSpec(closure: check, flags: [.passesOutcome, .isPost])])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(log.texts == ["Int(1)"])
		#expect(message == "check failed")
	}

	@Test(arguments: HeapMode.allCases)
	func aCheckThatFailsWhileAnExceptionEndsTheScopeSaysNothingMore(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let check = try assembleOutcomeAction(&runtime, report, failing: "check failed")
		let scope = try assembleScope(&runtime, end: .die("body"), actions: [ActionSpec(closure: check, flags: [.passesOutcome, .isPost])])
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		// The check ran, and the exception that ended the scope is the one the
		// caller gets.
		#expect(log.texts == ["Nil:U"])
		#expect(message == "body")
	}

	@Test(arguments: HeapMode.allCases)
	func theChecksRunInTheOrderTheyAreDeclaredAndTheFirstToFailEndsThem(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let first = try assembleOutcomeAction(&runtime, report)
		let failing = try assembleOutcomeAction(&runtime, report, failing: "second failed")
		let third = try assembleOutcomeAction(&runtime, report)
		let flags: LeaveInfo.Flags = [.passesOutcome, .isPost]
		let actions = [
			ActionSpec(closure: first, flags: flags),
			ActionSpec(closure: failing, flags: flags),
			ActionSpec(closure: third, flags: flags),
		]
		let scope = try assembleScope(&runtime, end: .leaveReturn(9), actions: actions)
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(log.texts == ["Int(9)", "Int(9)"])
		#expect(message == "second failed")
	}
}

// MARK: Several failures and the error variable

@Suite("Leave actions of phasers: failures and the error variable")
struct PhaserLeaveFailureTests {
	@Test(arguments: HeapMode.allCases)
	func severalFailedActionsMakeOneExceptionHoldingAllOfThemInTheOrderTheyRan(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let type = try declarePhaserExceptions(&runtime)
		let actions = [
			ActionSpec(closure: try assembleThrower(&runtime, message: "first")),
			ActionSpec(closure: try assembleTagAction(&runtime, report, "between")),
			ActionSpec(closure: try assembleThrower(&runtime, message: "second")),
			ActionSpec(closure: try assembleThrower(&runtime, message: "third")),
		]
		let scope = try assembleScope(&runtime, end: .leave(storing: 1), actions: actions)
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let name = runtime.typeName(of: result.error)
		let messages = try heldMessages(&runtime, result.error, of: type)
		#expect(log.texts == ["Str(between)"])
		#expect(name == "X::PhaserExceptions")
		#expect(messages == ["first", "second", "third"])
	}

	@Test(arguments: HeapMode.allCases)
	func oneFailedActionIsThrownAsItIsWithoutAWrapper(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let actions = [
			ActionSpec(closure: try assembleTagAction(&runtime, report, "before")),
			ActionSpec(closure: try assembleThrower(&runtime, message: "only")),
		]
		let scope = try assembleScope(&runtime, end: .leave(storing: 1), actions: actions)
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let name = runtime.typeName(of: result.error)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(name == "X::AdHoc")
		#expect(message == "only")
	}

	@Test(arguments: HeapMode.allCases)
	func theErrorVariableHoldsTheExceptionBeforeTheActionsOfTheScopeRun(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let reading = try assembleErrorReadingAction(&runtime, report)
		let scope = try assembleScope(&runtime, end: .die("body"), actions: [ActionSpec(closure: reading)], capturesMaker: true)
		let owner = try assembleOwner(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let result = try ownerResult(&runtime, outcome)
		let message = runtime.exceptionMessage(of: result.error)
		#expect(log.texts == ["X::AdHoc:D"])
		#expect(message == "body")
	}

	@Test(arguments: HeapMode.allCases)
	func theErrorVariableHoldsNothingWhenTheScopeEndsWithoutAnException(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let report = registerOutcomeLog(&runtime, log)
		let reading = try assembleErrorReadingAction(&runtime, report)
		let scope = try assembleScope(&runtime, end: .leave(storing: 1), actions: [ActionSpec(closure: reading)], capturesMaker: true)
		let owner = try assembleOwner(&runtime, callee: scope)
		_ = runCodeKeepingResult(&runtime, owner)
		#expect(log.texts == ["Any:U"])
	}
}
