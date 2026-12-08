// Tests of localized variables: what the natives `restoreList`, `localize`,
// `localizeAtPosition` and `localizeAtKey` note, and how the machine puts it
// back through a leave action of the kind `restore` however the scope ends.
//
// The code of the tests has the shape the compiler gives a scope with `temp`
// and `let`: a register for the list of the scope, cleared when the scope is
// entered, native calls that note what is about to change, and one restore
// action over the range of the scope. Everything the scope does that the
// tests look at is reported through one native function that appends to a log
// kept by the test.

import RakuKitCore
import Testing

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

// A native function without arguments that does what the test needs done in
// the middle of a scope.
private func registerSideEffect(
	_ runtime: inout Runtime,
	_ name: String,
	_ body: @escaping (inout Runtime) throws(Raise) -> Void
) -> NativeID {
	runtime.registerRoutine(name) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
		try body(&inner)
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

// What the code of a scope does between entering it and leaving it.
private enum Step {
	// `temp`/`let` of a container, an array or a hash as it is.
	case localize(Value, untilSuccess: Bool = false)
	// The same, followed by the assignment of an `Int` to the container.
	case localizeAndAssign(Value, Int64, untilSuccess: Bool = false)
	// An assignment of an `Int` to a container, without noting it.
	case store(Value, Int64)
	// `temp owner{key} = number`.
	case localizeKey(owner: Value, key: String, assigning: Int64)
	// `temp owner[index] = number`.
	case localizePosition(owner: Value, index: Int64, assigning: Int64)
	// Reports what a container holds.
	case report(Value)
	// Calls a native function without arguments.
	case call(NativeID)
	// Asks for the list of the scope again, as the code does at every
	// `temp` or `let`.
	case refreshList
	// Calls a closure of the code.
	case callClosure(Value)
}

// How the code of a scope ends.
private enum ScopeEnd {
	// A jump out of the range, which runs the actions.
	case leave
	// A return of a constant out of the range.
	case leaveReturn(Value)
	// An exception.
	case die(String)
}

// A closure that runs when the scope is left, in the order given after the
// restore action.
private struct ActionSpec {
	var closure: Value
	// A container the closure is called with, as it is.
	var argument: Value?
	var flags: LeaveInfo.Flags = []
}

// Asks for the list of the scope and keeps the answer in its register: what
// the code does before every `temp` and `let`.
private func emitRefresh(_ builder: inout CodeBuilder, _ native: NativeID, _ list: Register) {
	let window = builder.newRegister()
	builder.emit(.move, window, list)
	builder.emitCallNative(native, window, argumentCount: 1)
	builder.emit(.move, list, window)
}

private func emitLocalize(_ builder: inout CodeBuilder, _ native: NativeID, _ list: Register, _ target: Value, _ untilSuccess: Bool) {
	let window = builder.newRegisters(3)
	builder.emit(.move, window, list)
	let constant = builder.constant(rooted: target)
	builder.emit(.loadConst, window.advanced(by: 1), constant)
	builder.emitLoadBool(window.advanced(by: 2), untilSuccess)
	builder.emitCallNative(native, window, argumentCount: 3)
}

private func emitStore(_ builder: inout CodeBuilder, _ target: Value, _ number: Int64) {
	let container = builder.newRegister()
	let value = builder.newRegister()
	let constant = builder.constant(rooted: target)
	builder.emit(.loadConst, container, constant)
	builder.emitLoadInt(value, number)
	builder.emit(.assign, container, value)
}

private func emitLocalizeElement(
	_ builder: inout CodeBuilder,
	_ native: NativeID,
	_ list: Register,
	owner: Value,
	assigning number: Int64,
	index: (inout CodeBuilder, Register) -> Void
) {
	let window = builder.newRegisters(4)
	builder.emit(.move, window, list)
	let constant = builder.constant(rooted: owner)
	builder.emit(.loadConst, window.advanced(by: 1), constant)
	index(&builder, window.advanced(by: 2))
	builder.emitLoadBool(window.advanced(by: 3), false)
	builder.emitCallNative(native, window, argumentCount: 4)
	let value = builder.newRegister()
	builder.emitLoadInt(value, number)
	builder.emit(.assign, window, value)
}

private func emitStep(
	_ step: Step,
	_ runtime: inout Runtime,
	_ builder: inout CodeBuilder,
	list: Register,
	log: NativeID
) {
	let intrinsics = runtime.intrinsics
	switch step {
	case .localize(let target, let untilSuccess):
		emitRefresh(&builder, intrinsics.restoreList, list)
		emitLocalize(&builder, intrinsics.localize, list, target, untilSuccess)
	case .localizeAndAssign(let target, let number, let untilSuccess):
		emitRefresh(&builder, intrinsics.restoreList, list)
		emitLocalize(&builder, intrinsics.localize, list, target, untilSuccess)
		emitStore(&builder, target, number)
	case .store(let target, let number):
		emitStore(&builder, target, number)
	case .localizeKey(let owner, let key, let number):
		emitRefresh(&builder, intrinsics.restoreList, list)
		emitLocalizeElement(&builder, intrinsics.localizeAtKey, list, owner: owner, assigning: number) { builder, register in
			let constant = builder.constant(string: key)
			builder.emit(.loadConst, register, constant)
		}
	case .localizePosition(let owner, let index, let number):
		emitRefresh(&builder, intrinsics.restoreList, list)
		emitLocalizeElement(&builder, intrinsics.localizeAtPosition, list, owner: owner, assigning: number) { builder, register in
			builder.emitLoadInt(register, index)
		}
	case .report(let target):
		let window = builder.newRegister()
		let constant = builder.constant(rooted: target)
		builder.emit(.loadConst, window, constant)
		builder.emitCallNative(log, window, argumentCount: 1)
	case .call(let native):
		let window = builder.newRegister()
		builder.emitCallNative(native, window, argumentCount: 0)
	case .refreshList:
		emitRefresh(&builder, intrinsics.restoreList, list)
	case .callClosure(let closure):
		let window = builder.newRegister()
		let constant = builder.constant(rooted: closure)
		builder.emit(.closure, window, constant)
		builder.emitCall(window, argumentCount: 0)
	}
}

// A scope with a restore action over its range. The list register and the
// register of the outcome are cleared at the entry.
//
// - `outcome`: a value the code stores in the register of the outcome right
//   before it leaves by a jump; only for a scope inside a frame.
// - `frameScope`: the range is the body of the code, whose outcome is what
//   the frame returns.
// - `restores`: whether the restore action is declared at all; it comes
//   before the closures of `actions`.
// - `capturesMaker`: register 0 holds register 0 of the code that makes it.
private func assembleScope(
	_ runtime: inout Runtime,
	log: NativeID,
	steps: [Step] = [],
	end: ScopeEnd,
	outcome: Value? = nil,
	frameScope: Bool = false,
	restores: Bool = true,
	actions: [ActionSpec] = [],
	capturesMaker: Bool = false
) throws -> Value {
	var builder = CodeBuilder(name: "localizing scope", parameterCount: 0)
	if capturesMaker {
		_ = builder.capture(register: Register(0))
		let held = builder.newRegister()
		precondition(held.index == 0, "the register of the maker is the first one")
		builder.emitLoadCapture(held, 0)
	}
	let list = builder.newRegister()
	let outcomeRegister = builder.newRegister()
	builder.emit(.loadNil, list)
	builder.emit(.loadNil, outcomeRegister)
	var closures: [Register] = []
	var arguments: [Register?] = []
	for action in actions {
		let constant = builder.constant(rooted: action.closure)
		let register = builder.newRegister()
		builder.emit(.closure, register, constant)
		closures.append(register)
		if let argument = action.argument {
			let argumentRegister = builder.newRegister()
			let argumentConstant = builder.constant(rooted: argument)
			builder.emit(.loadConst, argumentRegister, argumentConstant)
			arguments.append(argumentRegister)
		} else {
			arguments.append(nil)
		}
	}
	let start = builder.newLabel()
	let rangeEnd = builder.newLabel()
	builder.bind(start)
	for step in steps {
		emitStep(step, &runtime, &builder, list: list, log: log)
	}
	switch end {
	case .leave:
		if let outcome {
			let constant = builder.constant(rooted: outcome)
			builder.emit(.loadConst, outcomeRegister, constant)
		}
		builder.emitLeave(to: rangeEnd)
	case .leaveReturn(let value):
		let register = builder.newRegister()
		let constant = builder.constant(rooted: value)
		builder.emit(.loadConst, register, constant)
		builder.emitLeaveReturn(register)
	case .die(let message):
		try emitDie(&runtime, &builder, message)
	}
	builder.bind(rangeEnd)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 1)
	builder.emit(.ret, result)
	let usesOutcome = outcome != nil && !frameScope
	if restores {
		builder.addRestoreAction(
			from: start,
			to: rangeEnd,
			list: list,
			outcome: usesOutcome ? outcomeRegister : nil,
			isFrameScope: frameScope
		)
	}
	for (index, action) in actions.enumerated() {
		var flags = action.flags
		if frameScope {
			flags.insert(.frameScope)
		}
		builder.addLeaveAction(
			from: start,
			to: rangeEnd,
			running: closures[index],
			passing: arguments[index],
			outcome: usesOutcome ? outcomeRegister : nil,
			flags: flags
		)
	}
	return try assembleCode(&runtime, builder)
}

// `() -> $!` after `try { callee() }`.
private func assembleCatcher(_ runtime: inout Runtime, callee: Value) throws -> Value {
	var builder = CodeBuilder(name: "catcher", parameterCount: 0)
	let calleeConstant = builder.constant(rooted: callee)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let error = builder.newRegister()
	let window = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, error, descriptor)
	builder.bind(start)
	builder.emit(.closure, window, calleeConstant)
	builder.emitCall(window, argumentCount: 0)
	builder.bind(end)
	builder.bind(target)
	builder.emit(.ret, error)
	builder.addHandler(from: start, to: end, target: target, storingInto: error)
	return try assembleCode(&runtime, builder)
}

// A routine that holds the token a `return` of nested code names, calls a
// closure of the scope and returns 5 when the scope comes back.
private func assembleRoutine(_ runtime: inout Runtime, scope: Value) throws -> Value {
	var builder = CodeBuilder(name: "routine", parameterCount: 0)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$token")
	let token = builder.newRegister()
	precondition(token.index == 0, "the scope captures the token as register 0")
	builder.returnRegister = token
	builder.emit(.newScalar, token, descriptor)
	let window = builder.newRegister()
	let constant = builder.constant(rooted: scope)
	builder.emit(.closure, window, constant)
	builder.emitCall(window, argumentCount: 0)
	let value = builder.newRegister()
	builder.emitLoadInt(value, 5)
	builder.emit(.ret, value)
	return try assembleCode(&runtime, builder)
}

// `() -> return 99` out of the routine whose token is register 0 of the
// scope the closure is made in.
private func assembleReturningClosure(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "returning closure", parameterCount: 0)
	_ = builder.capture(register: Register(0))
	let token = builder.newRegister()
	let value = builder.newRegister()
	builder.emitLoadCapture(token, 0)
	builder.emitLoadInt(value, 99)
	builder.emitReturnFrom(value, token: token)
	builder.emit(.ret, value)
	return try assembleCode(&runtime, builder)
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

// `() -> report(container)`.
private func assembleContentAction(_ runtime: inout Runtime, _ log: NativeID, _ container: Value) throws -> Value {
	var builder = CodeBuilder(name: "report content", parameterCount: 0)
	let constant = builder.constant(rooted: container)
	let window = builder.newRegister()
	builder.emit(.loadConst, window, constant)
	builder.emitCallNative(log, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// `(container) -> container = 42; report(container)`: what a closure that is
// called with a variable can do to it.
private func assembleAssigningAction(_ runtime: inout Runtime, _ log: NativeID) throws -> Value {
	var builder = CodeBuilder(name: "assigning action", parameterCount: 1)
	let value = builder.newRegister()
	builder.emitLoadInt(value, 42)
	builder.emit(.assign, builder.parameter(0), value)
	let window = builder.newRegister()
	builder.emit(.move, window, builder.parameter(0))
	builder.emitCallNative(log, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// How a scope that fails or goes on is left, as seen from the code that runs
// it.
enum ExitPath: CaseIterable, Sendable, CustomTestStringConvertible {
	// A jump out of the range.
	case jump
	// An exception that a handler of the caller takes.
	case thrownAndCaught
	// An exception that nothing takes: the run fails.
	case thrownToTheHost

	var testDescription: String {
		switch self {
		case .jump: return "jump"
		case .thrownAndCaught: return "thrown and caught"
		case .thrownToTheHost: return "thrown to the host"
		}
	}
}

private func runScope(
	_ runtime: inout Runtime,
	path: ExitPath,
	make: (inout Runtime, ScopeEnd) throws -> Value
) throws -> RunOutcome {
	switch path {
	case .jump:
		let scope = try make(&runtime, .leave)
		return runCodeKeepingResult(&runtime, scope)
	case .thrownAndCaught:
		let scope = try make(&runtime, .die("boom"))
		let catcher = try assembleCatcher(&runtime, callee: scope)
		return runCodeKeepingResult(&runtime, catcher)
	case .thrownToTheHost:
		let scope = try make(&runtime, .die("boom"))
		return runCodeKeepingResult(&runtime, scope)
	}
}

// What a scope ended with, for the tests of `let`.
enum ScopeResult: CaseIterable, Sendable, CustomTestStringConvertible {
	case number
	case zero
	case emptyString
	case falseValue
	case emptyList
	case nothing
	case typeObject
	case failure
	case emptySlip

	// Whether the scope has succeeded: the value is defined, and is neither
	// `Nil`, a `Failure` nor an empty `Slip`.
	var succeeds: Bool {
		switch self {
		case .number, .zero, .emptyString, .falseValue, .emptyList: return true
		case .nothing, .typeObject, .failure, .emptySlip: return false
		}
	}

	var testDescription: String {
		switch self {
		case .number: return "5"
		case .zero: return "0"
		case .emptyString: return "empty string"
		case .falseValue: return "False"
		case .emptyList: return "empty list"
		case .nothing: return "Nil"
		case .typeObject: return "type object"
		case .failure: return "Failure"
		case .emptySlip: return "empty Slip"
		}
	}

	func value(_ runtime: inout Runtime) -> Value {
		switch self {
		case .number:
			return .int(5)
		case .zero:
			return .int(0)
		case .emptyString:
			return rootedString(&runtime, "")
		case .falseValue:
			return .bool(false)
		case .emptyList:
			let list = runtime.makeEmptyList(type: .list)
			return keepValue(&runtime, list)
		case .nothing:
			return runtime.nilValue
		case .typeObject:
			return .object(runtime.types.typeObject(of: .int))
		case .failure:
			let exception = runtime.makeException(.adHoc, message: "lost")
			keepValue(&runtime, exception)
			let made = runtime.makeFailure(exception)
			return keepValue(&runtime, made)
		case .emptySlip:
			let slip = runtime.makeEmptyList(type: .slip)
			return keepValue(&runtime, slip)
		}
	}
}

// MARK: Scalars

@Suite("Localizing: containers")
struct LocalizerScalarTests {
	@Test(arguments: HeapMode.allCases, ExitPath.allCases)
	func aContainerHasItsValueBackWhateverWayTheScopeIsLeft(mode: HeapMode, path: ExitPath) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let outcome = try runScope(&runtime, path: path) { runtime, end in
			try assembleScope(
				&runtime, log: say, steps: [.localizeAndAssign(variable, 20), .report(variable)], end: end)
		}
		let content = runtime.heap.decont(variable)
		#expect(log.numbers == [20])
		#expect(content == .int(10))
		#expect(variable.isContainer)
		switch path {
		case .jump:
			#expect(outcome.returned == .int(1))
		case .thrownAndCaught:
			let error = try #require(outcome.returned)
			let exception = runtime.heap.decont(error)
			let message = runtime.exceptionMessage(of: exception)
			#expect(message == "boom")
		case .thrownToTheHost:
			#expect(outcome.failure?.message == "boom")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aContainerHasItsValueBackWhenTheScopeReturns(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let scope = try assembleScope(
			&runtime, log: say, steps: [.localizeAndAssign(variable, 20), .report(variable)], end: .leaveReturn(.int(7)))
		let outcome = runCodeKeepingResult(&runtime, scope)
		let content = runtime.heap.decont(variable)
		#expect(outcome.returned == .int(7))
		#expect(log.numbers == [20])
		#expect(content == .int(10))
	}

	@Test(arguments: HeapMode.allCases)
	func aContainerHasItsValueBackWhenAnExceptionComesFromADeeperFrame(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let thrower = try assembleThrower(&runtime, message: "deep")
		let scope = try assembleScope(
			&runtime, log: say, steps: [.localizeAndAssign(variable, 20), .callClosure(thrower)], end: .leave)
		let catcher = try assembleCatcher(&runtime, callee: scope)
		let outcome = runCodeKeepingResult(&runtime, catcher)
		let error = try #require(outcome.returned)
		let exception = runtime.heap.decont(error)
		let message = runtime.exceptionMessage(of: exception)
		let content = runtime.heap.decont(variable)
		#expect(message == "deep")
		#expect(content == .int(10))
	}

	@Test(arguments: HeapMode.allCases)
	func aContainerHasItsValueBackWhenANestedFrameReturnsFromTheRoutine(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let returning = try assembleReturningClosure(&runtime)
		let scope = try assembleScope(
			&runtime, log: say, steps: [.localizeAndAssign(variable, 20), .callClosure(returning)], end: .leave,
			capturesMaker: true)
		let routine = try assembleRoutine(&runtime, scope: scope)
		let outcome = runCodeKeepingResult(&runtime, routine)
		let content = runtime.heap.decont(variable)
		#expect(outcome.returned == .int(99))
		#expect(content == .int(10))
	}

	@Test(arguments: HeapMode.allCases, ExitPath.allCases)
	func twoEntriesForOneContainerRestoreTheValueFromBeforeTheFirst(mode: HeapMode, path: ExitPath) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		_ = try runScope(&runtime, path: path) { runtime, end in
			try assembleScope(
				&runtime,
				log: say,
				steps: [.localizeAndAssign(variable, 20), .localizeAndAssign(variable, 30), .report(variable)],
				end: end
			)
		}
		let content = runtime.heap.decont(variable)
		#expect(log.numbers == [30])
		#expect(content == .int(10))
	}

	@Test(arguments: HeapMode.allCases)
	func askingForTheListAgainKeepsTheEntriesAlreadyMade(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let scope = try assembleScope(
			&runtime,
			log: say,
			steps: [.refreshList, .localizeAndAssign(variable, 20), .refreshList, .refreshList],
			end: .leave
		)
		_ = runCodeKeepingResult(&runtime, scope)
		let content = runtime.heap.decont(variable)
		#expect(content == .int(10))
	}

	@Test(arguments: HeapMode.allCases)
	func aScopeThatIsEnteredAgainStartsWithAnEmptyList(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let scope = try assembleScope(&runtime, log: say, steps: [.localizeAndAssign(variable, 20)], end: .leave)
		_ = runCodeKeepingResult(&runtime, scope)
		try runtime.assign(.int(11), to: variable)
		_ = runCodeKeepingResult(&runtime, scope)
		let content = runtime.heap.decont(variable)
		#expect(content == .int(11))
	}
}

// MARK: Arrays, hashes and their elements

@Suite("Localizing: arrays, hashes and elements")
struct LocalizerCollectionTests {
	@Test(arguments: HeapMode.allCases, ExitPath.allCases)
	func anArrayGoesOnWithCopiesAndGetsItsOwnElementsBack(mode: HeapMode, path: ExitPath) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		var originals: [Value] = []
		for number: Int64 in [1, 2, 3] {
			try runtime.arrayPush(array, .int(number))
			originals.append(runtime.heap.listSlot(array.ref, Int64(originals.count)))
		}
		let kept = originals
		let change = registerSideEffect(&runtime, "test:change") { (inner: inout Runtime) throws(Raise) in
			let first = inner.heap.listSlot(array.ref, 0)
			try inner.assign(.int(99), to: first)
		}
		let observe = registerSideEffect(&runtime, "test:observe") { inner in
			log.numbers.append(Int(inner.heap.decont(kept[0]).intValue))
			log.numbers.append(Int(inner.heap.decont(inner.heap.listSlot(array.ref, 0)).intValue))
		}
		_ = try runScope(&runtime, path: path) { runtime, end in
			try assembleScope(&runtime, log: say, steps: [.localize(array), .call(change), .call(observe)], end: end)
		}
		// While localized, the old containers were out of reach of the change.
		#expect(log.numbers == [1, 99])
		let count = runtime.heap.listCount(array.ref)
		#expect(count == 3)
		var position = 0
		while position < 3 {
			let slot = runtime.heap.listSlot(array.ref, Int64(position))
			let content = runtime.heap.decont(slot)
			#expect(slot == kept[position])
			#expect(content == .int(Int64(position + 1)))
			position += 1
		}
	}

	@Test(arguments: HeapMode.allCases, ExitPath.allCases)
	func aHashGoesOnWithCopiesAndGetsItsOwnEntriesBack(mode: HeapMode, path: ExitPath) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let hash = runtime.makeHash()
		keepAlive(&runtime.heap, hash.ref)
		try runtime.hashStore(hash.ref, key: "a", .int(1))
		try runtime.hashStore(hash.ref, key: "b", .int(2))
		let slotOfA = runtime.hashFind(hash.ref, "a")
		let slotOfB = runtime.hashFind(hash.ref, "b")
		let change = registerSideEffect(&runtime, "test:change") { (inner: inout Runtime) throws(Raise) in
			try inner.hashStore(hash.ref, key: "a", .int(99))
			try inner.hashStore(hash.ref, key: "c", .int(5))
		}
		let observe = registerSideEffect(&runtime, "test:observe") { inner in
			log.numbers.append(Int(inner.heap.decont(slotOfA).intValue))
			log.numbers.append(Int(inner.heap.decont(inner.hashFind(hash.ref, "a")).intValue))
			log.numbers.append(inner.heap.hashCount(hash.ref))
		}
		_ = try runScope(&runtime, path: path) { runtime, end in
			try assembleScope(&runtime, log: say, steps: [.localize(hash), .call(change), .call(observe)], end: end)
		}
		#expect(log.numbers == [1, 99, 3])
		let count = runtime.heap.hashCount(hash.ref)
		let foundA = runtime.hashFind(hash.ref, "a")
		let foundB = runtime.hashFind(hash.ref, "b")
		let foundC = runtime.hashFind(hash.ref, "c")
		let contentA = runtime.heap.decont(foundA)
		let contentB = runtime.heap.decont(foundB)
		#expect(count == 2)
		#expect(foundA == slotOfA)
		#expect(foundB == slotOfB)
		#expect(contentA == .int(1))
		#expect(contentB == .int(2))
		#expect(foundC.isAbsent)
	}

	@Test(arguments: HeapMode.allCases)
	func anElementBoundBeforeTheLocalizingIsTheElementAgainAfterIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		try runtime.arrayPush(array, .int(1))
		let bound = runtime.heap.listSlot(array.ref, 0)
		let scope = try assembleScope(&runtime, log: say, steps: [.localize(array)], end: .leave)
		_ = runCodeKeepingResult(&runtime, scope)
		try runtime.assign(.int(5), to: bound)
		let element = runtime.heap.listSlot(array.ref, 0)
		let content = runtime.heap.decont(element)
		#expect(element == bound)
		#expect(content == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func nilHeldByAnArrayElementWithANilDefaultStaysNil(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		let nothing = runtime.nilValue
		try runtime.setDefault(of: array, to: nothing)
		try runtime.arrayPush(array, nothing)
		let scope = try assembleScope(&runtime, log: say, steps: [.localize(array)], end: .leave)
		_ = runCodeKeepingResult(&runtime, scope)
		let count = runtime.heap.listCount(array.ref)
		let content = runtime.heap.decont(runtime.heap.listSlot(array.ref, 0))
		#expect(count == 1)
		#expect(content == nothing)
	}

	@Test(arguments: HeapMode.allCases)
	func nilHeldByAHashValueWithANilDefaultStaysNil(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let hash = runtime.makeHash()
		keepAlive(&runtime.heap, hash.ref)
		let nothing = runtime.nilValue
		try runtime.setDefault(of: hash, to: nothing)
		try runtime.hashStore(hash.ref, key: "k", nothing)
		let scope = try assembleScope(&runtime, log: say, steps: [.localize(hash)], end: .leave)
		_ = runCodeKeepingResult(&runtime, scope)
		let count = runtime.heap.hashCount(hash.ref)
		let found = runtime.hashFind(hash.ref, "k")
		let content = runtime.heap.decont(found)
		#expect(count == 1)
		#expect(content == nothing)
	}

	@Test(arguments: HeapMode.allCases, ExitPath.allCases)
	func aKeyTheHashDidNotHaveIsRemovedAgain(mode: HeapMode, path: ExitPath) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let hash = runtime.makeHash()
		keepAlive(&runtime.heap, hash.ref)
		try runtime.hashStore(hash.ref, key: "a", .int(1))
		let observe = registerSideEffect(&runtime, "test:observe") { inner in
			log.numbers.append(inner.heap.hashCount(hash.ref))
			log.numbers.append(Int(inner.heap.decont(inner.hashFind(hash.ref, "zz")).intValue))
		}
		_ = try runScope(&runtime, path: path) { runtime, end in
			try assembleScope(
				&runtime, log: say, steps: [.localizeKey(owner: hash, key: "zz", assigning: 5), .call(observe)], end: end)
		}
		#expect(log.numbers == [2, 5])
		let count = runtime.heap.hashCount(hash.ref)
		let missing = runtime.hashFind(hash.ref, "zz")
		let kept = runtime.heap.decont(runtime.hashFind(hash.ref, "a"))
		#expect(count == 1)
		#expect(missing.isAbsent)
		#expect(kept == .int(1))
	}

	@Test(arguments: HeapMode.allCases, ExitPath.allCases)
	func aKeyTheHashHadGetsItsValueBackInTheSameContainer(mode: HeapMode, path: ExitPath) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let hash = runtime.makeHash()
		keepAlive(&runtime.heap, hash.ref)
		try runtime.hashStore(hash.ref, key: "a", .int(1))
		let slot = runtime.hashFind(hash.ref, "a")
		let observe = registerSideEffect(&runtime, "test:observe") { inner in
			log.numbers.append(Int(inner.heap.decont(slot).intValue))
		}
		_ = try runScope(&runtime, path: path) { runtime, end in
			try assembleScope(
				&runtime, log: say, steps: [.localizeKey(owner: hash, key: "a", assigning: 5), .call(observe)], end: end)
		}
		let found = runtime.hashFind(hash.ref, "a")
		let content = runtime.heap.decont(found)
		#expect(log.numbers == [5])
		#expect(found == slot)
		#expect(content == .int(1))
	}

	@Test(arguments: HeapMode.allCases, ExitPath.allCases)
	func aPositionBeyondTheEndOfAnArrayGoesBack(mode: HeapMode, path: ExitPath) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		try runtime.arrayPush(array, .int(1))
		try runtime.arrayPush(array, .int(2))
		let observe = registerSideEffect(&runtime, "test:observe") { inner in
			log.numbers.append(inner.heap.listCount(array.ref))
		}
		_ = try runScope(&runtime, path: path) { runtime, end in
			try assembleScope(
				&runtime, log: say, steps: [.localizePosition(owner: array, index: 5, assigning: 7), .call(observe)],
				end: end)
		}
		#expect(log.numbers == [6])
		let count = runtime.heap.listCount(array.ref)
		let first = runtime.heap.decont(runtime.heap.listSlot(array.ref, 0))
		let second = runtime.heap.decont(runtime.heap.listSlot(array.ref, 1))
		#expect(count == 2)
		#expect(first == .int(1))
		#expect(second == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func aPositionTheArrayHadGetsItsValueBackInTheSameContainer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		try runtime.arrayPush(array, .int(1))
		try runtime.arrayPush(array, .int(2))
		let slot = runtime.heap.listSlot(array.ref, 1)
		let scope = try assembleScope(
			&runtime, log: say, steps: [.localizePosition(owner: array, index: 1, assigning: 7)], end: .leave)
		_ = runCodeKeepingResult(&runtime, scope)
		let found = runtime.heap.listSlot(array.ref, 1)
		let content = runtime.heap.decont(found)
		#expect(found == slot)
		#expect(content == .int(2))
	}
}

// MARK: let

@Suite("Localizing: what is put back only when the scope fails")
struct LocalizerLetTests {
	@Test(arguments: HeapMode.allCases, ScopeResult.allCases)
	func aScopeInsideAFrameKeepsWhatItNotedOnlyWhenItsValueIsDefined(mode: HeapMode, result: ScopeResult) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let value = result.value(&runtime)
		let scope = try assembleScope(
			&runtime, log: say, steps: [.localizeAndAssign(variable, 20, untilSuccess: true)], end: .leave, outcome: value)
		_ = runCodeKeepingResult(&runtime, scope)
		let content = runtime.heap.decont(variable)
		#expect(content == (result.succeeds ? .int(20) : .int(10)))
	}

	@Test(arguments: HeapMode.allCases, ScopeResult.allCases)
	func theBodyOfACodeKeepsWhatItNotedOnlyWhenItReturnsADefinedValue(mode: HeapMode, result: ScopeResult) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let value = result.value(&runtime)
		let scope = try assembleScope(
			&runtime,
			log: say,
			steps: [.localizeAndAssign(variable, 20, untilSuccess: true)],
			end: .leaveReturn(value),
			frameScope: true
		)
		_ = runCodeKeepingResult(&runtime, scope)
		let content = runtime.heap.decont(variable)
		#expect(content == (result.succeeds ? .int(20) : .int(10)))
	}

	@Test(arguments: HeapMode.allCases, ScopeResult.allCases)
	func whatIsNotedForTheBodyOnlyUntilSuccessAndWhatIsNotedForAlwaysDifferByTheValue(mode: HeapMode, result: ScopeResult) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let temporary = try makeContainer(&runtime, holding: .int(1))
		let conditional = try makeContainer(&runtime, holding: .int(2))
		let value = result.value(&runtime)
		let scope = try assembleScope(
			&runtime,
			log: say,
			steps: [
				.localizeAndAssign(temporary, 10),
				.localizeAndAssign(conditional, 20, untilSuccess: true),
			],
			end: .leaveReturn(value),
			frameScope: true
		)
		_ = runCodeKeepingResult(&runtime, scope)
		let temporaryContent = runtime.heap.decont(temporary)
		let conditionalContent = runtime.heap.decont(conditional)
		#expect(temporaryContent == .int(1))
		#expect(conditionalContent == (result.succeeds ? .int(20) : .int(2)))
	}

	@Test(arguments: HeapMode.allCases, ScopeResult.allCases)
	func anInnerScopeThatNotedForAlwaysIsPutBackWhateverItsValueIs(mode: HeapMode, result: ScopeResult) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let value = result.value(&runtime)
		let scope = try assembleScope(
			&runtime, log: say, steps: [.localizeAndAssign(variable, 20)], end: .leave, outcome: value)
		_ = runCodeKeepingResult(&runtime, scope)
		let content = runtime.heap.decont(variable)
		#expect(content == .int(10))
	}

	@Test(arguments: HeapMode.allCases)
	func anExceptionInTheBodyPutsBackWhatWasNotedUntilSuccess(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let scope = try assembleScope(
			&runtime,
			log: say,
			steps: [.localizeAndAssign(variable, 20, untilSuccess: true)],
			end: .die("boom"),
			frameScope: true
		)
		let outcome = runCodeKeepingResult(&runtime, scope)
		let content = runtime.heap.decont(variable)
		#expect(outcome.failure?.message == "boom")
		#expect(content == .int(10))
	}

	@Test(arguments: HeapMode.allCases)
	func anExceptionInAnInnerScopePutsBackWhatWasNotedUntilSuccess(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let scope = try assembleScope(
			&runtime,
			log: say,
			steps: [.localizeAndAssign(variable, 20, untilSuccess: true)],
			end: .die("boom"),
			outcome: .int(5)
		)
		let catcher = try assembleCatcher(&runtime, callee: scope)
		_ = runCodeKeepingResult(&runtime, catcher)
		let content = runtime.heap.decont(variable)
		#expect(content == .int(10))
	}

	@Test(arguments: HeapMode.allCases)
	func aFrameLeftByAReturnFromADeeperFrameIsPutBackLikeAFailedOne(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let returning = try assembleReturningClosure(&runtime)
		let scope = try assembleScope(
			&runtime,
			log: say,
			steps: [.localizeAndAssign(variable, 20, untilSuccess: true), .callClosure(returning)],
			end: .leave,
			frameScope: true,
			capturesMaker: true
		)
		let routine = try assembleRoutine(&runtime, scope: scope)
		let outcome = runCodeKeepingResult(&runtime, routine)
		let content = runtime.heap.decont(variable)
		#expect(outcome.returned == .int(99))
		#expect(content == .int(10))
	}
}

// MARK: Order, arguments and conditions of actions

@Suite("Leave actions: order, arguments and conditions")
struct LeaveActionOptionTests {
	@Test(arguments: HeapMode.allCases, ExitPath.allCases)
	func theRestoreActionDeclaredFirstRunsBeforeTheClosuresOfTheSameRange(mode: HeapMode, path: ExitPath) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let action = try assembleContentAction(&runtime, say, variable)
		_ = try runScope(&runtime, path: path) { runtime, end in
			try assembleScope(
				&runtime,
				log: say,
				steps: [.localizeAndAssign(variable, 20), .report(variable)],
				end: end,
				actions: [ActionSpec(closure: action)]
			)
		}
		// The closure sees the value from before the scope.
		#expect(log.numbers == [20, 10])
	}

	@Test(arguments: HeapMode.allCases, ExitPath.allCases)
	func aClosureIsCalledWithTheContentOfARegisterAsItIs(mode: HeapMode, path: ExitPath) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let variable = try makeContainer(&runtime, holding: .int(10))
		let action = try assembleAssigningAction(&runtime, say)
		_ = try runScope(&runtime, path: path) { runtime, end in
			try assembleScope(
				&runtime,
				log: say,
				end: end,
				restores: false,
				actions: [ActionSpec(closure: action, argument: variable)]
			)
		}
		// What the closure assigned to its parameter reached the variable.
		let content = runtime.heap.decont(variable)
		#expect(log.numbers == [42])
		#expect(content == .int(42))
	}

	@Test(arguments: HeapMode.allCases, ScopeResult.allCases)
	func aClosureOfAScopeInsideAFrameRunsOnlyWhenTheScopeEndedAsItIsMeantFor(mode: HeapMode, result: ScopeResult) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let onSuccess = try assembleTagAction(&runtime, say, "success")
		let onFailure = try assembleTagAction(&runtime, say, "failure")
		let value = result.value(&runtime)
		let scope = try assembleScope(
			&runtime,
			log: say,
			end: .leave,
			outcome: value,
			restores: false,
			actions: [
				ActionSpec(closure: onSuccess, flags: [.onSuccess]),
				ActionSpec(closure: onFailure, flags: [.onFailure]),
			]
		)
		_ = runCodeKeepingResult(&runtime, scope)
		#expect(log.texts == [result.succeeds ? "success" : "failure"])
	}

	@Test(arguments: HeapMode.allCases, ScopeResult.allCases)
	func aClosureOfTheBodyOfACodeRunsOnlyWhenTheValueItReturnsIsAsItIsMeantFor(mode: HeapMode, result: ScopeResult) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let onSuccess = try assembleTagAction(&runtime, say, "success")
		let onFailure = try assembleTagAction(&runtime, say, "failure")
		let value = result.value(&runtime)
		let scope = try assembleScope(
			&runtime,
			log: say,
			end: .leaveReturn(value),
			frameScope: true,
			restores: false,
			actions: [
				ActionSpec(closure: onSuccess, flags: [.onSuccess]),
				ActionSpec(closure: onFailure, flags: [.onFailure]),
			]
		)
		_ = runCodeKeepingResult(&runtime, scope)
		#expect(log.texts == [result.succeeds ? "success" : "failure"])
	}

	@Test(arguments: HeapMode.allCases, ExitPath.allCases.filter { $0 != .jump })
	func aClosureForFailureRunsWhenTheBodyOfACodeEndsInAnException(mode: HeapMode, path: ExitPath) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let onSuccess = try assembleTagAction(&runtime, say, "success")
		let onFailure = try assembleTagAction(&runtime, say, "failure")
		_ = try runScope(&runtime, path: path) { runtime, end in
			try assembleScope(
				&runtime,
				log: say,
				end: end,
				frameScope: true,
				restores: false,
				actions: [
					ActionSpec(closure: onSuccess, flags: [.onSuccess]),
					ActionSpec(closure: onFailure, flags: [.onFailure]),
				]
			)
		}
		#expect(log.texts == ["failure"])
	}

	@Test(arguments: HeapMode.allCases, ScopeResult.allCases)
	func aClosureWithoutAConditionRunsWhateverTheValueIs(mode: HeapMode, result: ScopeResult) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let always = try assembleTagAction(&runtime, say, "always")
		let value = result.value(&runtime)
		let scope = try assembleScope(
			&runtime,
			log: say,
			end: .leave,
			outcome: value,
			restores: false,
			actions: [ActionSpec(closure: always)]
		)
		_ = runCodeKeepingResult(&runtime, scope)
		#expect(log.texts == ["always"])
	}
}

// MARK: What cannot be localized

@Suite("Localizing: targets that are not containers")
struct LocalizerErrorTests {
	@Test(arguments: HeapMode.allCases, [false, true])
	func somethingThatIsNoContainerCannotBeLocalized(mode: HeapMode, untilSuccess: Bool) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let scope = try assembleScope(
			&runtime, log: say, steps: [.localize(.int(5), untilSuccess: untilSuccess)], end: .leave)
		let outcome = runCodeKeepingResult(&runtime, scope)
		let word = untilSuccess ? "let" : "temp"
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::Localizer::NoContainer")
		#expect(fault.message == "Can only use '\(word)' on a container")
		#expect(fault.fields == [FaultField("localizer", .string(word))])
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureThatCouldNotFindTheTargetIsThrownInsteadOfBeingReportedAsNoContainer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let say = registerLog(&runtime, log)
		let value = ScopeResult.failure.value(&runtime)
		let scope = try assembleScope(&runtime, log: say, steps: [.localize(value)], end: .leave)
		let outcome = runCodeKeepingResult(&runtime, scope)
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "lost")
	}
}
