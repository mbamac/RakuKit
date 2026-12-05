// Tests of calls and frames: calling code, native functions and methods,
// returning, recursion, the limits of the task, the line of a failure, the
// safepoint counter, program output, re-entering the loop from a native
// function and independence of runtimes.
//
// Frames as roots of the collector are in `VMFrameRootTests`.

import RakuKitCore
import Testing

// MARK: Blocks

// (x) -> x + x
private func assembleDouble(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "double", parameterCount: 1)
	let result = builder.newRegister()
	builder.emit(.add, result, builder.parameter(0), builder.parameter(0))
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// (a, b) -> a - b
private func assembleSubtract(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "subtract", parameterCount: 2)
	let result = builder.newRegister()
	builder.emit(.sub, result, builder.parameter(0), builder.parameter(1))
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// () -> 42
private func assembleAnswer(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "answer", parameterCount: 0)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 42)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// (callee, a0, a1, …) -> callee(a0, a1, …): passes its other parameters on.
private func assembleForwarder(_ runtime: inout Runtime, argumentCount: Int) throws -> Value {
	var builder = CodeBuilder(name: "forward", parameterCount: argumentCount + 1)
	let window = builder.newRegisters(argumentCount + 1)
	var index = 0
	while index <= argumentCount {
		builder.emit(.move, window.advanced(by: index), builder.parameter(index))
		index += 1
	}
	builder.emitCall(window, argumentCount: argumentCount)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// (n) -> n + (n - 1) + … + 0, by recursion.
private func assembleSumTo(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "sumTo", parameterCount: 1)
	let n = builder.parameter(0)
	let zero = builder.newRegister()
	let callee = builder.newRegisters(2)
	let total = builder.newRegister()
	let recurse = builder.newLabel()
	builder.emitLoadInt(zero, 0)
	builder.emitJump(.jumpIfNe, n, zero, to: recurse)
	builder.emit(.ret, zero)
	builder.bind(recurse)
	builder.emit(.loadCurrentCode, callee)
	builder.emit(.addImm, callee.advanced(by: 1), n, immediate: -1)
	builder.emitCall(callee, argumentCount: 1)
	builder.emit(.add, total, callee, n)
	builder.emit(.ret, total)
	return try assembleCode(&runtime, builder)
}

// (n) -> what the native function `probe` returns at the bottom of n nested
// calls.
private func assembleDepthProbe(_ runtime: inout Runtime, probe: NativeID) throws -> Value {
	var builder = CodeBuilder(name: "depthProbe", parameterCount: 1)
	let n = builder.parameter(0)
	let zero = builder.newRegister()
	let callee = builder.newRegisters(2)
	let result = builder.newRegister()
	let recurse = builder.newLabel()
	builder.emitLoadInt(zero, 0)
	builder.emitJump(.jumpIfNe, n, zero, to: recurse)
	builder.emitCallNative(probe, result, argumentCount: 0)
	builder.emit(.ret, result)
	builder.bind(recurse)
	builder.emit(.loadCurrentCode, callee)
	builder.emit(.addImm, callee.advanced(by: 1), n, immediate: -1)
	builder.emitCall(callee, argumentCount: 1)
	builder.emit(.ret, callee)
	return try assembleCode(&runtime, builder)
}

// () -> a call of itself, without end. `extraRegisters` makes each frame
// longer than it needs to be.
private func assembleRunaway(_ runtime: inout Runtime, extraRegisters: Int = 0) throws -> Value {
	var builder = CodeBuilder(name: "runaway", parameterCount: 0)
	let callee = builder.newRegister()
	builder.reserveRegisters(max(extraRegisters, 1))
	builder.emit(.loadCurrentCode, callee)
	builder.emitCall(callee, argumentCount: 0)
	builder.emit(.ret, callee)
	return try assembleCode(&runtime, builder)
}

// (n) -> n, after a loop of n turns: n backward jumps.
private func assembleCountdown(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "countdown", parameterCount: 1)
	let counter = builder.newRegister()
	let body = builder.newLabel()
	let test = builder.newLabel()
	builder.emitLoadInt(counter, 0)
	builder.emitJump(to: test)
	builder.bind(body)
	builder.emit(.addImm, counter, counter, immediate: 1)
	builder.bind(test)
	builder.emitJump(.jumpIfLt, counter, builder.parameter(0), to: body)
	builder.emit(.ret, counter)
	return try assembleCode(&runtime, builder)
}

// () -> a call of a native function that fails with the code of a division by
// zero. With `lined`, the instructions are on the lines 10, 11 and 12; the
// failing one is on 11. The failure is thrown by a native function, so these
// tests keep to what a failure carries and do not depend on the meaning of any
// operator.
private func assembleDivisionByZero(_ runtime: inout Runtime, lined: Bool) throws -> Value {
	let failing = runtime.addMethod("testFailDivision", to: .mu) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
		throw inner.fail(.divisionByZero, "Attempt to divide 7 by zero using test")
	}
	var builder = CodeBuilder(name: "failing call", parameterCount: 0)
	let result = builder.newRegister()
	builder.currentLine = lined ? 10 : 0
	builder.emitLoadInt(result, 7)
	builder.currentLine = lined ? 11 : 0
	builder.emitCallNative(failing, result, argumentCount: 1)
	builder.currentLine = lined ? 12 : 0
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// (receiver, a0, …) -> receiver.name(a0, …)
private func assembleMethodCaller(_ runtime: inout Runtime, method: String, extraArguments: Int = 0) throws -> Value {
	let symbol = runtime.symbols.intern(method)
	var builder = CodeBuilder(name: "call \(method)", parameterCount: 1 + extraArguments)
	let name = builder.constant(symbol: symbol)
	let window = builder.newRegisters(1 + extraArguments)
	var index = 0
	while index < 1 + extraArguments {
		builder.emit(.move, window.advanced(by: index), builder.parameter(index))
		index += 1
	}
	builder.emitCallMethod(name, window, argumentCount: 1 + extraArguments)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

struct LimitCase: Sendable, CustomTestStringConvertible {
	let name: String
	let registers: Int
	let frames: Int
	let extraRegisters: Int

	var testDescription: String { name }
}

private let limitCases: [LimitCase] = [
	LimitCase(name: "frame stack", registers: 1 << 16, frames: 32, extraRegisters: 0),
	LimitCase(name: "register segment", registers: 256, frames: 1 << 12, extraRegisters: 40),
]

@Suite("VM calls")
struct VMCallTests {
	// MARK: Calling code

	@Test(arguments: HeapMode.allCases)
	func callPassesArgumentsAndReturnsTheResult(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let double = try assembleDouble(&runtime)
		let subtract = try assembleSubtract(&runtime)
		let answer = try assembleAnswer(&runtime)
		let forwardOne = try assembleForwarder(&runtime, argumentCount: 1)
		let forwardTwo = try assembleForwarder(&runtime, argumentCount: 2)
		let forwardNone = try assembleForwarder(&runtime, argumentCount: 0)
		let doubled = runCode(&runtime, forwardOne, [double, .int(21)])
		let difference = runCode(&runtime, forwardTwo, [subtract, .int(10), .int(3)])
		let reversed = runCode(&runtime, forwardTwo, [subtract, .int(3), .int(10)])
		let constant = runCode(&runtime, forwardNone, [answer])
		#expect(doubled == .value(.int(42)))
		#expect(difference == .value(.int(7)))
		#expect(reversed == .value(.int(-7)))
		#expect(constant == .value(.int(42)))
	}

	@Test func callFromSwiftPassesArgumentsAndReturnsTheResult() throws {
		var runtime = try makeVMRuntime(.plain)
		let double = try assembleDouble(&runtime)
		let subtract = try assembleSubtract(&runtime)
		let first = runCode(&runtime, double, [.int(4)])
		let second = runCode(&runtime, subtract, [.num(2.5), .int(1)])
		#expect(first == .value(.int(8)))
		#expect(second == .value(.num(1.5)))
	}

	@Test func calleeCanComeFromAContainer() throws {
		var runtime = try makeVMRuntime(.plain)
		let double = try assembleDouble(&runtime)
		let container = try makeContainer(&runtime, holding: double)
		let forward = try assembleForwarder(&runtime, argumentCount: 1)
		let fromSwift = runCode(&runtime, container, [.int(5)])
		let fromCode = runCode(&runtime, forward, [container, .int(6)])
		#expect(fromSwift == .value(.int(10)))
		#expect(fromCode == .value(.int(12)))
	}

	@Test(arguments: HeapMode.allCases)
	func calleeCanComeFromTheConstantPool(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let double = try assembleDouble(&runtime)
		var builder = CodeBuilder(name: "pooled callee", parameterCount: 1)
		let callee = builder.constant(rooted: double)
		let window = builder.newRegisters(2)
		builder.emit(.loadConst, window, callee)
		builder.emit(.move, window.advanced(by: 1), builder.parameter(0))
		builder.emitCall(window, argumentCount: 1)
		builder.emit(.ret, window)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code, [.int(8)])
		#expect(outcome == .value(.int(16)))
	}

	@Test(arguments: [
		(0, "Too few positionals passed; expected 1 argument but got 0"),
		(2, "Too many positionals passed; expected 1 argument but got 2"),
		(3, "Too many positionals passed; expected 1 argument but got 3"),
	])
	func callWithTheWrongNumberOfArgumentsFails(argumentCount: Int, message: String) throws {
		var runtime = try makeVMRuntime(.plain)
		let double = try assembleDouble(&runtime)
		let forward = try assembleForwarder(&runtime, argumentCount: argumentCount)
		var arguments: [Value] = [double]
		for index in 0..<argumentCount {
			arguments.append(.int(Int64(index)))
		}
		let outcome = runCode(&runtime, forward, arguments)
		let direct = runCode(&runtime, double, Array(arguments.dropFirst()))
		let fault = try #require(outcome.failure)
		#expect(fault.code == .wrongArgumentCount)
		#expect(fault.message == message)
		#expect(direct.failure?.code == .wrongArgumentCount)
	}

	@Test(arguments: HeapMode.allCases)
	func callOfAValueThatIsNotCodeFails(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let text = rootedString(&runtime, "text")
		let nilValue = runtime.nilValue
		let intType = Value.object(runtime.types.typeObject(of: .int))
		let codeType = Value.object(runtime.types.typeObject(of: .code))
		let forward = try assembleForwarder(&runtime, argumentCount: 0)
		let values: [Value] = [.int(5), .num(1.5), .bool(true), text, nilValue, intType, codeType, .absent]
		for value in values {
			let fromCode = runCode(&runtime, forward, [value])
			let fromSwift = runCode(&runtime, value)
			#expect(fromCode.failure?.code == .notCallable, "\(describeScalar(value))")
			#expect(fromSwift.failure?.code == .notCallable, "\(describeScalar(value))")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func returnRestoresTheCallersConstantsAndCode(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		// Both blocks have their string at index 0; after the return the
		// caller must read its own pool again.
		var calleeBuilder = CodeBuilder(name: "callee", parameterCount: 0)
		let calleeText = calleeBuilder.constant(string: "from callee,")
		let calleeResult = calleeBuilder.newRegister()
		calleeBuilder.emit(.loadConst, calleeResult, calleeText)
		calleeBuilder.emit(.ret, calleeResult)
		let callee = try assembleCode(&runtime, calleeBuilder)

		var callerBuilder = CodeBuilder(name: "caller", parameterCount: 0)
		let callerText = callerBuilder.constant(string: " from caller")
		let calleeConstant = callerBuilder.constant(rooted: callee)
		let window = callerBuilder.newRegister()
		let own = callerBuilder.newRegister()
		let joined = callerBuilder.newRegister()
		callerBuilder.emit(.loadConst, window, calleeConstant)
		callerBuilder.emitCall(window, argumentCount: 0)
		callerBuilder.emit(.loadConst, own, callerText)
		callerBuilder.emit(.concat, joined, window, own)
		callerBuilder.emit(.ret, joined)
		let caller = try assembleCode(&runtime, callerBuilder)
		let outcome = runCode(&runtime, caller)
		let text = resultString(outcome, &runtime)
		#expect(text == "from callee, from caller")
	}

	@Test func loadCurrentCodeGivesTheRunningBlock() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "self", parameterCount: 0)
		let result = builder.newRegister()
		builder.emit(.loadCurrentCode, result)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)

		// After a call returns, the caller is the running block again.
		var callerBuilder = CodeBuilder(name: "caller", parameterCount: 0)
		let callee = callerBuilder.constant(rooted: code)
		let window = callerBuilder.newRegister()
		let me = callerBuilder.newRegister()
		callerBuilder.emit(.loadConst, window, callee)
		callerBuilder.emitCall(window, argumentCount: 0)
		callerBuilder.emit(.loadCurrentCode, me)
		callerBuilder.emit(.ret, me)
		let caller = try assembleCode(&runtime, callerBuilder)

		let own = runCode(&runtime, code)
		let afterCall = runCode(&runtime, caller)
		#expect(own == .value(code))
		#expect(afterCall == .value(caller))
	}

	// MARK: Native functions

	@Test(arguments: HeapMode.allCases)
	func nativeCallPassesArgumentsFromConsecutiveRegisters(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let sum = runtime.registerRoutine("test:sum") { inner, arguments in
			var total: Int64 = 0
			var index = 0
			while index < arguments.count {
				total += inner.heap.decont(arguments[index]).intValue
				index += 1
			}
			return Value.int(total)
		}
		let count = runtime.registerRoutine("test:count") { _, arguments in
			Value.int(Int64(arguments.count))
		}
		let container = try makeContainer(&runtime, holding: .int(40))

		var builder = CodeBuilder(name: "natives", parameterCount: 3)
		let window = builder.newRegisters(3)
		builder.emit(.move, window, builder.parameter(0))
		builder.emit(.move, window.advanced(by: 1), builder.parameter(1))
		builder.emit(.move, window.advanced(by: 2), builder.parameter(2))
		builder.emitCallNative(sum, window, argumentCount: 3)
		builder.emit(.ret, window)
		let code = try assembleCode(&runtime, builder)

		var countBuilder = CodeBuilder(name: "count", parameterCount: 2)
		let countWindow = countBuilder.newRegisters(2)
		countBuilder.emit(.move, countWindow, countBuilder.parameter(0))
		countBuilder.emit(.move, countWindow.advanced(by: 1), countBuilder.parameter(1))
		countBuilder.emitCallNative(count, countWindow, argumentCount: 2)
		countBuilder.emit(.ret, countWindow)
		let countCode = try assembleCode(&runtime, countBuilder)

		var emptyBuilder = CodeBuilder(name: "count none", parameterCount: 0)
		let emptyWindow = emptyBuilder.newRegister()
		emptyBuilder.emitCallNative(count, emptyWindow, argumentCount: 0)
		emptyBuilder.emit(.ret, emptyWindow)
		let emptyCode = try assembleCode(&runtime, emptyBuilder)

		let plain = runCode(&runtime, code, [.int(1), .int(2), .int(3)])
		let withContainer = runCode(&runtime, code, [.int(1), container, .int(3)])
		let counts = runCode(&runtime, countCode, [.int(0), .int(0)])
		let noArguments = runCode(&runtime, emptyCode)
		#expect(plain == .value(.int(6)))
		#expect(withContainer == .value(.int(44)))
		#expect(counts == .value(.int(2)))
		#expect(noArguments == .value(.int(0)))
	}

	@Test func nativeFailureEndsTheRunAndDropsTheFrames() throws {
		var runtime = try makeVMRuntime(.plain)
		let failing = runtime.registerRoutine("test:fail") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			throw inner.fail(.unsupported, "native failure")
		}
		var builder = CodeBuilder(name: "failing", parameterCount: 0)
		let result = builder.newRegister()
		builder.emitCallNative(failing, result, argumentCount: 0)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		let fault = try #require(outcome.failure)
		#expect(fault.code == .unsupported)
		#expect(fault.message == "native failure")
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test func registeredRoutinesAreFoundByName() throws {
		var runtime = try makeVMRuntime(.plain)
		let before = runtime.findRoutine("test:late")
		let registered = runtime.registerRoutine("test:late") { _, _ in Value.int(1) }
		let after = runtime.findRoutine("test:late")
		let missing = runtime.findRoutine("test:never registered")
		let plus = runtime.findRoutine("infix:<+>")
		#expect(before == nil)
		#expect(after == registered)
		#expect(missing == nil)
		#expect(plus != nil)
	}

	// MARK: Methods

	@Test(arguments: HeapMode.allCases)
	func methodCallRunsANativeMethodOnTheContentOfAContainer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let toText = try assembleMethodCaller(&runtime, method: "Str")
		let isDefined = try assembleMethodCaller(&runtime, method: "defined")
		let container = try makeContainer(&runtime, holding: .int(5))
		let intType = Value.object(runtime.types.typeObject(of: .int))
		let fromInt = runCodeKeepingResult(&runtime, toText, [.int(123)])
		let fromContainer = runCodeKeepingResult(&runtime, toText, [container])
		let definedInt = runCode(&runtime, isDefined, [.int(1)])
		let definedType = runCode(&runtime, isDefined, [intType])
		let definedContainer = runCode(&runtime, isDefined, [container])
		let firstText = resultString(fromInt, &runtime)
		let secondText = resultString(fromContainer, &runtime)
		#expect(firstText == "123")
		#expect(secondText == "5")
		#expect(definedInt == .value(.bool(true)))
		#expect(definedType == .value(.bool(false)))
		#expect(definedContainer == .value(.bool(true)))
	}

	@Test(arguments: HeapMode.allCases)
	func methodCallRunsAMethodWrittenAsCode(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let box = try runtime.defineType(name: "Box", parents: [.any])
		let instance = makeInstance(&runtime, of: box)

		// bump(self, y) -> y + 1
		var bumpBuilder = CodeBuilder(name: "bump", parameterCount: 2)
		let bumped = bumpBuilder.newRegister()
		bumpBuilder.emit(.addImm, bumped, bumpBuilder.parameter(1), immediate: 1)
		bumpBuilder.emit(.ret, bumped)
		let bump = try assembleCode(&runtime, bumpBuilder)

		// me(self) -> self
		var meBuilder = CodeBuilder(name: "me", parameterCount: 1)
		meBuilder.emit(.ret, meBuilder.parameter(0))
		let me = try assembleCode(&runtime, meBuilder)

		let bumpName = runtime.symbols.intern("bump")
		let meName = runtime.symbols.intern("me")
		runtime.types.addMethod(.codeObject(bump.ref), named: bumpName, to: box)
		runtime.types.addMethod(.codeObject(me.ref), named: meName, to: box)

		let callBump = try assembleMethodCaller(&runtime, method: "bump", extraArguments: 1)
		let callMe = try assembleMethodCaller(&runtime, method: "me")
		// `bump` takes two arguments; this caller passes only the invocant.
		let callBumpWithoutArgument = try assembleMethodCaller(&runtime, method: "bump")
		let bumpOutcome = runCode(&runtime, callBump, [instance, .int(41)])
		let meOutcome = runCode(&runtime, callMe, [instance])
		let wrongCount = runCode(&runtime, callBumpWithoutArgument, [instance])
		#expect(bumpOutcome == .value(.int(42)))
		#expect(meOutcome == .value(instance))
		#expect(wrongCount.failure?.code == .wrongArgumentCount)
	}

	@Test func methodWrittenAsCodeIsInheritedAndCalledFromSwift() throws {
		var runtime = try makeVMRuntime(.plain)
		let base = try runtime.defineType(name: "Base", parents: [.any])
		let derived = try runtime.defineType(name: "Derived", parents: [base])
		let instance = makeInstance(&runtime, of: derived)

		// twice(self, y) -> y + y
		var builder = CodeBuilder(name: "twice", parameterCount: 2)
		let result = builder.newRegister()
		builder.emit(.add, result, builder.parameter(1), builder.parameter(1))
		builder.emit(.ret, result)
		let twice = try assembleCode(&runtime, builder)
		let name = runtime.symbols.intern("twice")
		runtime.types.addMethod(.codeObject(twice.ref), named: name, to: base)

		let callTwice = try assembleMethodCaller(&runtime, method: "twice", extraArguments: 1)
		let fromCode = runCode(&runtime, callTwice, [instance, .int(21)])
		var fromSwift: Value?
		do throws(Raise) {
			fromSwift = try runtime.callMethod(name, on: instance, [.int(5)])
		} catch {
			fromSwift = nil
		}
		#expect(fromCode == .value(.int(42)))
		#expect(fromSwift == .int(10))
	}

	@Test func methodCallOfAMissingMethodFails() throws {
		var runtime = try makeVMRuntime(.plain)
		let caller = try assembleMethodCaller(&runtime, method: "noSuchMethod")
		let onInt = runCode(&runtime, caller, [.int(1)])
		let onAbsent = runCode(&runtime, caller, [.absent])
		let fault = try #require(onInt.failure)
		#expect(fault.code == .methodNotFound)
		#expect(fault.message == "No such method 'noSuchMethod' for invocant of type 'Int'")
		#expect(onAbsent.failure?.code == .methodNotFound)
	}

	@Test(arguments: HeapMode.allCases)
	func aMissingMethodOfADefinedStringNamesTheText(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let caller = try assembleMethodCaller(&runtime, method: "foo")
		let text = rootedString(&runtime, "abc")
		let empty = rootedString(&runtime, "")
		let typeObject = Value.object(runtime.types.typeObject(of: .str))
		let onText = runCode(&runtime, caller, [text])
		let onEmpty = runCode(&runtime, caller, [empty])
		let onNum = runCode(&runtime, caller, [.num(1.5)])
		let onTypeObject = runCode(&runtime, caller, [typeObject])
		#expect(onText.failure?.message == "No such method 'foo' for string 'abc'")
		#expect(onEmpty.failure?.message == "No such method 'foo' for string ''")
		#expect(onNum.failure?.message == "No such method 'foo' for invocant of type 'Num'")
		// A type object is named by its type, even the one of `Str`.
		#expect(onTypeObject.failure?.message == "No such method 'foo' for invocant of type 'Str'")
		#expect(onText.failure?.typeName == "X::Method::NotFound")
	}

	// MARK: Recursion

	@Test(arguments: [0, 1, 10, 1000])
	func recursionReachesTheDepthOfItsCalls(depth: Int) throws {
		var runtime = try makeVMRuntime(.plain)
		let probe = runtime.registerRoutine("test:depth") { inner, _ in
			Value.int(Int64(inner.frameDepth))
		}
		let code = try assembleDepthProbe(&runtime, probe: probe)
		let outcome = runCode(&runtime, code, [.int(Int64(depth))])
		let after = runtime.frameDepth
		// One frame for the call from Swift, one for each nested call.
		#expect(outcome == .value(.int(Int64(depth + 1))))
		#expect(after == 0)
	}

	@Test(arguments: [0, 1, 10, 1000, 2000])
	func recursiveSumReturnsThroughEveryFrame(n: Int) throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleSumTo(&runtime)
		let outcome = runCode(&runtime, code, [.int(Int64(n))])
		// The sum of 0 ... n, written out as n * (n + 1) / 2.
		#expect(outcome == .value(.int(Int64(n * (n + 1) / 2))))
	}

	// MARK: Limits of the task

	@Test(arguments: limitCases)
	func runawayRecursionFailsInsteadOfOverrunning(testCase: LimitCase) throws {
		var runtime = try makeVMRuntime(.plain, registers: testCase.registers, frames: testCase.frames)
		let runaway = try assembleRunaway(&runtime, extraRegisters: testCase.extraRegisters)
		let outcome = runCode(&runtime, runaway)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(outcome.failure?.code == .stackExhausted)
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test func frameLimitIsReportedWithTheFrameCount() throws {
		var runtime = try makeVMRuntime(.plain, frames: 32)
		let runaway = try assembleRunaway(&runtime)
		let outcome = runCode(&runtime, runaway)
		let fault = try #require(outcome.failure)
		#expect(fault.message.contains("32 frames"))
	}

	@Test(arguments: limitCases)
	func exhaustionInsideANativeCallRestoresTheStateBeforeTheCall(testCase: LimitCase) throws {
		var runtime = try makeVMRuntime(.plain, registers: testCase.registers, frames: testCase.frames)
		let runaway = try assembleRunaway(&runtime, extraRegisters: testCase.extraRegisters)
		let log = CallLog()
		let attempt = runtime.registerRoutine("test:attempt") { inner, _ in
			log.numbers.append(inner.frameDepth)
			log.numbers.append(inner.registerTop)
			do throws(Raise) {
				_ = try inner.call(runaway)
			} catch {
				if let fault = inner.takeFault() {
					log.faults.append(fault)
				}
			}
			log.numbers.append(inner.frameDepth)
			log.numbers.append(inner.registerTop)
			return Value.int(0)
		}
		var builder = CodeBuilder(name: "entry", parameterCount: 0)
		let result = builder.newRegister()
		builder.emitCallNative(attempt, result, argumentCount: 0)
		builder.emit(.ret, result)
		let entry = try assembleCode(&runtime, builder)

		let outcome = runCode(&runtime, entry)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(outcome == .value(.int(0)))
		#expect(log.numbers.count == 4)
		#expect(log.numbers.first == 1)
		#expect(log.numbers[2] == log.numbers[0])
		#expect(log.numbers[3] == log.numbers[1])
		#expect(log.faults.map(\.code) == [.stackExhausted])
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test(arguments: limitCases)
	func runtimeWorksAgainAfterExhaustion(testCase: LimitCase) throws {
		var runtime = try makeVMRuntime(.plain, registers: testCase.registers, frames: testCase.frames)
		let runaway = try assembleRunaway(&runtime, extraRegisters: testCase.extraRegisters)
		let double = try assembleDouble(&runtime)
		let sumTo = try assembleSumTo(&runtime)
		let failed = runCode(&runtime, runaway)
		let again = runCode(&runtime, runaway)
		let doubled = runCode(&runtime, double, [.int(21)])
		let summed = runCode(&runtime, sumTo, [.int(10)])
		let leftover = runtime.takeFault()
		#expect(failed.failure?.code == .stackExhausted)
		#expect(again.failure?.code == .stackExhausted)
		#expect(doubled == .value(.int(42)))
		#expect(summed == .value(.int(55)))
		#expect(leftover == nil)
	}

	@Test func recursionBelowTheLimitsSucceeds() throws {
		var runtime = try makeVMRuntime(.plain, registers: 256, frames: 64)
		let sumTo = try assembleSumTo(&runtime)
		let outcome = runCode(&runtime, sumTo, [.int(40)])
		#expect(outcome == .value(.int(820)))
	}

	// MARK: Failures carry the line

	@Test func failureCarriesTheLineOfTheFailingInstruction() throws {
		var runtime = try makeVMRuntime(.plain)
		let lined = try assembleDivisionByZero(&runtime, lined: true)
		let unlined = try assembleDivisionByZero(&runtime, lined: false)
		let linedOutcome = runCode(&runtime, lined)
		let unlinedOutcome = runCode(&runtime, unlined)
		#expect(linedOutcome.failure?.line == 11)
		#expect(unlinedOutcome.failure?.line == nil)
		#expect(linedOutcome.failure?.code == .divisionByZero)
	}

	@Test func failureInACalleeCarriesTheLineInTheCallee() throws {
		var runtime = try makeVMRuntime(.plain)
		let failing = try assembleDivisionByZero(&runtime, lined: true)
		var builder = CodeBuilder(name: "caller", parameterCount: 0)
		let window = builder.newRegister()
		let callee = builder.constant(rooted: failing)
		builder.currentLine = 20
		builder.emit(.loadConst, window, callee)
		builder.currentLine = 21
		builder.emitCall(window, argumentCount: 0)
		builder.currentLine = 22
		builder.emit(.ret, window)
		let caller = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, caller)
		#expect(outcome.failure?.line == 11)
	}

	@Test func failureOfACallCarriesTheLineOfTheCall() throws {
		var runtime = try makeVMRuntime(.plain)
		let double = try assembleDouble(&runtime)
		var builder = CodeBuilder(name: "wrong call", parameterCount: 0)
		let window = builder.newRegisters(2)
		let callee = builder.constant(rooted: double)
		builder.currentLine = 30
		builder.emit(.loadConst, window, callee)
		builder.currentLine = 31
		builder.emitCall(window, argumentCount: 0)
		builder.currentLine = 32
		builder.emit(.ret, window)
		let wrongCount = try assembleCode(&runtime, builder)

		var notCodeBuilder = CodeBuilder(name: "not code", parameterCount: 0)
		let target = notCodeBuilder.newRegister()
		notCodeBuilder.currentLine = 40
		notCodeBuilder.emitLoadInt(target, 5)
		notCodeBuilder.currentLine = 41
		notCodeBuilder.emitCall(target, argumentCount: 0)
		notCodeBuilder.currentLine = 42
		notCodeBuilder.emit(.ret, target)
		let notCode = try assembleCode(&runtime, notCodeBuilder)

		let wrongCountOutcome = runCode(&runtime, wrongCount)
		let notCodeOutcome = runCode(&runtime, notCode)
		#expect(wrongCountOutcome.failure?.code == .wrongArgumentCount)
		#expect(wrongCountOutcome.failure?.line == 31)
		#expect(notCodeOutcome.failure?.code == .notCallable)
		#expect(notCodeOutcome.failure?.line == 41)
	}

	@Test func failureOfANativeFunctionCarriesTheLineOfItsCall() throws {
		var runtime = try makeVMRuntime(.plain)
		let failing = runtime.registerRoutine("test:fail") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			throw inner.fail(.unsupported, "native failure")
		}
		var builder = CodeBuilder(name: "native line", parameterCount: 0)
		let result = builder.newRegister()
		builder.currentLine = 50
		builder.emitCallNative(failing, result, argumentCount: 0)
		builder.currentLine = 51
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		#expect(outcome.failure?.line == 50)
	}

	// MARK: Safepoints

	@Test(arguments: [(1000, 10), (1000, 7), (999, 10), (5, 10), (0, 3)])
	func backwardJumpsAreCountedTowardsSafepoints(iterations: Int, interval: Int) throws {
		var runtime = try makeVMRuntime(.plain, safepointInterval: interval)
		let countdown = try assembleCountdown(&runtime)
		let before = runtime.vmStatistics.safepoints
		let outcome = runCode(&runtime, countdown, [.int(Int64(iterations))])
		let after = runtime.vmStatistics.safepoints
		#expect(outcome == .value(.int(Int64(iterations))))
		// Every turn ends with one backward jump; every `interval` of them
		// make a safepoint.
		#expect(after - before == iterations / interval)
	}

	@Test(arguments: [(10, 1), (10, 5), (20, 4), (3, 100)])
	func callsAreCountedTowardsSafepoints(depth: Int, interval: Int) throws {
		var runtime = try makeVMRuntime(.plain, safepointInterval: interval)
		let sumTo = try assembleSumTo(&runtime)
		let before = runtime.vmStatistics.safepoints
		let outcome = runCode(&runtime, sumTo, [.int(Int64(depth))])
		let after = runtime.vmStatistics.safepoints
		#expect(outcome.returned != nil)
		// `sumTo(n)` makes n calls from bytecode; the call from Swift is not
		// counted.
		#expect(after - before == depth / interval)
	}

	@Test func codeWithoutLoopsOrCallsHasNoSafepoints() throws {
		var runtime = try makeVMRuntime(.plain, safepointInterval: 1)
		let double = try assembleDouble(&runtime)
		let answer = try assembleAnswer(&runtime)
		let before = runtime.vmStatistics.safepoints
		_ = runCode(&runtime, double, [.int(1)])
		_ = runCode(&runtime, answer)
		let after = runtime.vmStatistics.safepoints
		#expect(after == before)
	}

	@Test func defaultIntervalLeavesShortRunsWithoutSafepoints() throws {
		var runtime = try makeVMRuntime(.plain)
		let countdown = try assembleCountdown(&runtime)
		_ = runCode(&runtime, countdown, [.int(100)])
		let safepoints = runtime.vmStatistics.safepoints
		#expect(safepoints == 0)
	}

	// MARK: Output

	@Test func textWrittenByANativeFunctionReachesTheHandler() throws {
		var runtime = try makeVMRuntime(.plain)
		let log = CallLog()
		runtime.outputHandler = { channel, text in
			log.texts.append((channel == .standardOutput ? "out:" : "err:") + text)
		}
		let write = runtime.registerRoutine("test:write") { inner, _ in
			inner.write("hello ", to: .standardOutput)
			inner.write("oops\n", to: .standardError)
			inner.write("world\n", to: .standardOutput)
			return Value.int(0)
		}
		var builder = CodeBuilder(name: "output", parameterCount: 0)
		let result = builder.newRegister()
		builder.emitCallNative(write, result, argumentCount: 0)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		#expect(outcome == .value(.int(0)))
		#expect(log.texts == ["out:hello ", "err:oops\n", "out:world\n"])
	}

	@Test func textIsDroppedWithoutAHandler() throws {
		var runtime = try makeVMRuntime(.plain)
		let write = runtime.registerRoutine("test:write") { inner, _ in
			inner.write("nobody listens\n", to: .standardOutput)
			return Value.int(1)
		}
		var builder = CodeBuilder(name: "silent", parameterCount: 0)
		let result = builder.newRegister()
		builder.emitCallNative(write, result, argumentCount: 0)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		#expect(outcome == .value(.int(1)))
	}

	// MARK: Entering the loop again

	@Test(arguments: HeapMode.allCases)
	func nativeFunctionCanCallCodeAboveTheRunningFrames(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let probe = runtime.registerRoutine("test:depth") { inner, _ in
			Value.int(Int64(inner.frameDepth))
		}
		let nest = runtime.registerRoutine("test:nest") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			log.numbers.append(inner.frameDepth)
			let result = try inner.call(arguments[0], [arguments[1]])
			log.numbers.append(inner.frameDepth)
			return result
		}
		let depthProbe = try assembleDepthProbe(&runtime, probe: probe)

		// (callee, x) -> nest(callee, x)
		var builder = CodeBuilder(name: "outer", parameterCount: 2)
		let window = builder.newRegisters(2)
		builder.emit(.move, window, builder.parameter(0))
		builder.emit(.move, window.advanced(by: 1), builder.parameter(1))
		builder.emitCallNative(nest, window, argumentCount: 2)
		builder.emit(.ret, window)
		let outer = try assembleCode(&runtime, builder)

		let outcome = runCode(&runtime, outer, [depthProbe, .int(3)])
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		// The outer frame, then four frames for the nested chain 3, 2, 1, 0.
		#expect(outcome == .value(.int(5)))
		#expect(log.numbers == [1, 1])
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test func failureInNestedCodeReachesTheOuterRun() throws {
		var runtime = try makeVMRuntime(.plain)
		let nest = runtime.registerRoutine("test:nest") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try inner.call(arguments[0], [])
		}
		let failing = try assembleDivisionByZero(&runtime, lined: true)
		var builder = CodeBuilder(name: "outer", parameterCount: 0)
		let window = builder.newRegister()
		let callee = builder.constant(rooted: failing)
		builder.currentLine = 60
		builder.emit(.loadConst, window, callee)
		builder.currentLine = 61
		builder.emitCallNative(nest, window, argumentCount: 1)
		builder.currentLine = 62
		builder.emit(.ret, window)
		let outer = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, outer)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		let fault = try #require(outcome.failure)
		#expect(fault.code == .divisionByZero)
		// The line of the failing instruction stays; the outer frame does
		// not overwrite it.
		#expect(fault.line == 11)
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test func swiftCanCallTheSameCodeRepeatedly() throws {
		var runtime = try makeVMRuntime(.plain)
		let double = try assembleDouble(&runtime)
		var results: [Value] = []
		for index in 0..<50 {
			let outcome = runCode(&runtime, double, [.int(Int64(index))])
			if let value = outcome.returned {
				results.append(value)
			}
		}
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		let expected = (0..<50).map { Value.int(Int64($0 * 2)) }
		#expect(results == expected)
		#expect(depth == 0)
		#expect(top == 0)
	}

	// MARK: Independence

	@Test func twoRuntimesRunCodeIndependently() throws {
		var first = try makeVMRuntime(.plain, safepointInterval: 10)
		var second = try makeVMRuntime(.plain)
		first.registerRoutine("test:onlyInFirst") { _, _ in Value.int(1) }
		let firstCountdown = try assembleCountdown(&first)
		let secondCountdown = try assembleCountdown(&second)
		let firstDouble = try assembleDouble(&first)
		let secondDouble = try assembleDouble(&second)

		let firstOutcome = runCode(&first, firstCountdown, [.int(1000)])
		let secondOutcome = runCode(&second, secondCountdown, [.int(1000)])
		let firstDoubled = runCode(&first, firstDouble, [.int(3)])
		let secondDoubled = runCode(&second, secondDouble, [.int(4)])
		let firstSafepoints = first.vmStatistics.safepoints
		let secondSafepoints = second.vmStatistics.safepoints
		let inFirst = first.findRoutine("test:onlyInFirst")
		let inSecond = second.findRoutine("test:onlyInFirst")
		#expect(firstOutcome == .value(.int(1000)))
		#expect(secondOutcome == .value(.int(1000)))
		#expect(firstDoubled == .value(.int(6)))
		#expect(secondDoubled == .value(.int(8)))
		#expect(firstSafepoints == 100)
		#expect(secondSafepoints == 0)
		#expect(inFirst != nil)
		#expect(inSecond == nil)
	}

	@Test func faultOfOneRuntimeIsNotSeenByTheOther() throws {
		var first = try makeVMRuntime(.plain)
		var second = try makeVMRuntime(.plain)
		let failing = try assembleDivisionByZero(&first, lined: true)
		let double = try assembleDouble(&second)
		let failed = runCode(&first, failing)
		let succeeded = runCode(&second, double, [.int(2)])
		let secondFault = second.takeFault()
		#expect(failed.failure?.code == .divisionByZero)
		#expect(succeeded == .value(.int(4)))
		#expect(secondFault == nil)
	}
}
