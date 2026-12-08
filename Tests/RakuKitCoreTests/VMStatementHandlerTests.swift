// Tests of the pieces that `succeed`, `proceed`, `quietly` and `once` stand
// on, all on bytecode: a handler that delivers a value, a handler that
// resumes where the exception was thrown, the two control routines with no
// handler around them, and a capture that every closure of one code gets
// anew.

import RakuKitCore
import Testing

private func rooted(_ runtime: inout Runtime, _ value: Value) -> Value {
	_ = runtime.heap.addPermanentRoot(value)
	return value
}

// `() -> routine()`: calls a control routine with no argument and returns what it gives.
private func assembleBareControl(_ runtime: inout Runtime, routine: String) throws -> Value {
	let found = runtime.findRoutine(routine)
	let native = try #require(found, "routine \(routine)")
	var builder = CodeBuilder(name: "bare \(routine)", parameterCount: 0)
	let window = builder.newRegister()
	builder.emitCallNative(native, window, argumentCount: 0)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// `() -> value`: calls `succeed value` inside a range that has a value handler
// for the category; the handler delivers the value into the register that the
// code returns after the range.
private func assembleValueOwner(_ runtime: inout Runtime, routine: String, value: Int64) throws -> Value {
	let found = runtime.findRoutine(routine)
	let native = try #require(found, "routine \(routine)")
	var builder = CodeBuilder(name: "value owner", parameterCount: 0)
	let result = builder.newRegister()
	let window = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emitLoadInt(result, -1)
	builder.bind(start)
	builder.emitLoadInt(window, value)
	builder.emitCallNative(native, window, argumentCount: 1)
	// Not reached when the handler takes the exception.
	builder.emitLoadInt(result, -2)
	builder.bind(end)
	builder.bind(target)
	builder.emit(.ret, result)
	let category: ExceptionCategories = routine == "succeed" ? .succeed : .proceed
	builder.addValueHandler(from: start, to: end, target: target, categories: category, deliveringInto: result)
	return try assembleCode(&runtime, builder)
}

// `() -> what warn gives`: a warning thrown inside a range with a resume
// handler goes on at the place it was thrown.
private func assembleResumeOwner(_ runtime: inout Runtime) throws -> Value {
	let found = runtime.findRoutine("warn")
	let warn = try #require(found, "routine warn")
	var builder = CodeBuilder(name: "resume owner", parameterCount: 0)
	let window = builder.newRegister()
	let text = builder.constant(string: "w")
	let start = builder.newLabel()
	let end = builder.newLabel()
	builder.bind(start)
	builder.emit(.loadConst, window, text)
	builder.emitCallNative(warn, window, argumentCount: 1)
	builder.bind(end)
	builder.emit(.ret, window)
	builder.addResumeHandler(from: start, to: end, categories: .warn)
	return try assembleCode(&runtime, builder)
}

// `(p) -> the value the container held`, then holds p; the container is a
// capture of its own for every closure of this code.
private func assembleFreshCellBody(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "fresh cell", parameterCount: 1)
	_ = builder.captureFresh()
	let cell = builder.newRegister()
	let old = builder.newRegister()
	builder.emitLoadCapture(cell, 0)
	builder.emit(.decont, old, cell)
	builder.emit(.assign, cell, builder.parameter(0))
	builder.emit(.ret, old)
	return try assembleCode(&runtime, builder)
}

// `() -> (a, b, c)`: makes two closures of `body`; the first is called with
// 5 and with 6, the second with 9; the list holds the three answers.
private func assembleTwoClosures(_ runtime: inout Runtime, body: Value) throws -> Value {
	let foundList = runtime.findRoutine("infix:<,>")
	let list = try #require(foundList, "routine infix:<,>")
	var builder = CodeBuilder(name: "two closures", parameterCount: 0)
	let bodyConstant = builder.constant(rooted: body)
	let first = builder.newRegister()
	let second = builder.newRegister()
	let answers = builder.newRegisters(3)
	let window = builder.newRegisters(2)
	builder.emit(.closure, first, bodyConstant)
	builder.emit(.closure, second, bodyConstant)
	let calls: [(closure: Register, argument: Int64)] = [(first, 5), (first, 6), (second, 9)]
	for (index, call) in calls.enumerated() {
		builder.emit(.move, window, call.closure)
		builder.emitLoadInt(window.advanced(by: 1), call.argument)
		builder.emitCall(window, argumentCount: 1)
		builder.emit(.move, answers.advanced(by: index), window)
	}
	builder.emitCallNative(list, answers, argumentCount: 3)
	builder.emit(.ret, answers)
	return try assembleCode(&runtime, builder)
}

@Suite("VM: handlers and captures of the statement forms")
struct VMStatementHandlerTests {
	@Test(arguments: HeapMode.allCases, ["succeed", "proceed"])
	func aControlRoutineWithoutAHandlerIsAnError(mode: HeapMode, routine: String) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleBareControl(&runtime, routine: routine)
		let outcome = runCode(&runtime, code)
		let fault = try #require(outcome.failure, "\(routine)")
		#expect(fault.typeName == "X::ControlFlow", "\(routine)")
		#expect(fault.message == "\(routine) without when clause", "\(routine)")
	}

	@Test(arguments: HeapMode.allCases)
	func aValueHandlerDeliversTheValueOfSucceed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let owner = try assembleValueOwner(&runtime, routine: "succeed", value: 42)
		let outcome = runCode(&runtime, owner)
		#expect(outcome == .value(.int(42)))
	}

	@Test func aValueHandlerIsRecordedWithItsAction() throws {
		var runtime = try makeVMRuntime(.plain)
		let owner = try assembleValueOwner(&runtime, routine: "succeed", value: 1)
		let handlers = runtime.heap.handlers(of: owner.ref)
		#expect(handlers.count == 1)
		#expect(handlers.first?.action == .unwindAndDeliver)
		#expect(handlers.first?.categories == .succeed)
	}

	@Test(arguments: HeapMode.allCases)
	func aResumeHandlerLetsAWarningGoOn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let owner = try assembleResumeOwner(&runtime)
		let outcome = runCode(&runtime, owner)
		// The code after the warning ran, and the answer of the warning is 0.
		#expect(outcome == .value(.int(0)))
	}

	@Test func aResumeHandlerIsRecordedWithItsAction() throws {
		var runtime = try makeVMRuntime(.plain)
		let owner = try assembleResumeOwner(&runtime)
		let handlers = runtime.heap.handlers(of: owner.ref)
		#expect(handlers.count == 1)
		#expect(handlers.first?.action == .resume)
		#expect(handlers.first?.categories == .warn)
	}

	@Test(arguments: HeapMode.allCases)
	func everyClosureGetsAFreshContainerForAFreshCapture(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let body = try assembleFreshCellBody(&runtime)
		let owner = try assembleTwoClosures(&runtime, body: body)
		let outcome = runCodeKeepingResult(&runtime, owner)
		let list = try #require(outcome.returned, "\(outcome)")
		// The first closure sees what it held before: nothing, then 5. The
		// second closure starts with nothing as well, not with 6.
		let firstAnswer = runtime.listValue(list.ref, 0)
		let secondAnswer = runtime.listValue(list.ref, 1)
		let thirdAnswer = runtime.listValue(list.ref, 2)
		#expect(firstAnswer != .int(5))
		#expect(secondAnswer == .int(5))
		#expect(thirdAnswer != .int(5))
		#expect(thirdAnswer != .int(6))
	}
}
