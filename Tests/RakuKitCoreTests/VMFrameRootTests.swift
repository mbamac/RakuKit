// Tests that the registers of the frames are roots of the collector: values
// held only in a register survive instructions that allocate, calls,
// recursion and native functions that allocate or collect, in both heap
// modes; and objects of frames that have ended are collected.
//
// In the stress mode every allocation collects first, so a register the
// collector did not see would show up as a poisoned or reused string.

import RakuKitCore
import Testing

// (n) -> "xx" repeated n times. Every level makes a fresh string before the
// call and uses it after, so one live string per frame has to survive the
// allocations of all deeper frames.
private func assembleRepeater(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "repeater", parameterCount: 1)
	let n = builder.parameter(0)
	let zero = builder.newRegister()
	let kept = builder.newRegister()
	let callee = builder.newRegisters(2)
	let result = builder.newRegister()
	let piece = builder.newRegister()
	let empty = builder.constant(string: "")
	let letter = builder.constant(string: "x")
	let recurse = builder.newLabel()
	builder.emitLoadInt(zero, 0)
	builder.emitJump(.jumpIfNe, n, zero, to: recurse)
	builder.emit(.loadConst, result, empty)
	builder.emit(.ret, result)
	builder.bind(recurse)
	builder.emit(.loadConst, piece, letter)
	builder.emit(.concat, kept, piece, piece)
	builder.emit(.loadCurrentCode, callee)
	builder.emit(.addImm, callee.advanced(by: 1), n, immediate: -1)
	builder.emitCall(callee, argumentCount: 1)
	builder.emit(.concat, result, callee, kept)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// (s) -> s repeated eight times, by three doublings; each doubling
// allocates.
private func assembleGrower(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "grower", parameterCount: 1)
	let once = builder.newRegister()
	let twice = builder.newRegister()
	let thrice = builder.newRegister()
	builder.emit(.concat, once, builder.parameter(0), builder.parameter(0))
	builder.emit(.concat, twice, once, once)
	builder.emit(.concat, thrice, twice, twice)
	builder.emit(.ret, thrice)
	return try assembleCode(&runtime, builder)
}

@Suite("VM frames as roots")
struct VMFrameRootTests {
	@Test(arguments: HeapMode.allCases)
	func freshStringsAndContainersInRegistersSurviveAllocations(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "fresh", parameterCount: 0)
		let ab = builder.constant(string: "ab")
		let cd = builder.constant(string: "cd")
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$s")
		let block = builder.newRegisters(9)
		let r0 = block
		let r1 = block.advanced(by: 1)
		let r2 = block.advanced(by: 2)
		let r3 = block.advanced(by: 3)
		let r4 = block.advanced(by: 4)
		let r5 = block.advanced(by: 5)
		let r6 = block.advanced(by: 6)
		let r7 = block.advanced(by: 7)
		let r8 = block.advanced(by: 8)
		builder.emit(.loadConst, r0, ab)
		builder.emit(.loadConst, r1, cd)
		builder.emit(.concat, r2, r0, r1)
		builder.emit(.concat, r3, r2, r0)
		builder.emit(.newScalar, r4, descriptor)
		builder.emit(.assign, r4, r3)
		// From here the string "abcdab" is reachable only through the
		// container in r4.
		builder.emit(.concat, r3, r1, r1)
		builder.emit(.concat, r5, r2, r2)
		builder.emit(.concat, r6, r5, r1)
		builder.emit(.decont, r7, r4)
		builder.emit(.concat, r8, r6, r7)
		builder.emit(.concat, r8, r8, r3)
		builder.emit(.ret, r8)
		let code = try assembleCode(&runtime, builder)

		// The same steps on Swift strings.
		let abcd = "ab" + "cd"
		let abcdab = abcd + "ab"
		let abcdabcd = abcd + abcd
		let abcdabcdcd = abcdabcd + "cd"
		let expected = abcdabcdcd + abcdab + "cdcd"

		let outcome = runCode(&runtime, code)
		let text = resultString(outcome, &runtime)
		#expect(text == expected)
	}

	@Test(arguments: HeapMode.allCases)
	func callerRegistersBelowTheCallWindowSurviveACall(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let grower = try assembleGrower(&runtime)
		var builder = CodeBuilder(name: "caller", parameterCount: 0)
		let a = builder.constant(string: "a")
		let b = builder.constant(string: "b")
		let x = builder.constant(string: "x")
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$kept")
		let callee = builder.constant(rooted: grower)
		let piece = builder.newRegister()
		let other = builder.newRegister()
		let fresh = builder.newRegister()
		let container = builder.newRegister()
		let pair = builder.newRegister()
		let window = builder.newRegisters(2)
		let afterCall = builder.newRegister()
		let joined = builder.newRegister()
		let content = builder.newRegister()
		builder.emit(.loadConst, piece, a)
		builder.emit(.loadConst, other, b)
		builder.emit(.concat, fresh, piece, other)
		builder.emit(.newScalar, container, descriptor)
		builder.emit(.assign, container, fresh)
		builder.emit(.loadConst, piece, x)
		builder.emit(.concat, pair, piece, piece)
		// The window starts above everything the caller still needs.
		builder.emit(.loadConst, window, callee)
		builder.emit(.move, window.advanced(by: 1), fresh)
		builder.emitCall(window, argumentCount: 1)
		builder.emit(.concat, afterCall, window, pair)
		builder.emit(.decont, content, container)
		builder.emit(.concat, joined, afterCall, content)
		builder.emit(.ret, joined)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		let text = resultString(outcome, &runtime)
		#expect(text == "abababababababab" + "xx" + "ab")
	}

	@Test(arguments: HeapMode.allCases)
	func eachFrameOfARecursionKeepsItsFreshString(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let repeater = try assembleRepeater(&runtime)
		let depth = mode.isStress ? 60 : 400
		let outcome = runCode(&runtime, repeater, [.int(Int64(depth))])
		let text = resultString(outcome, &runtime)
		#expect(text == String(repeating: "xx", count: depth))
	}

	@Test(arguments: HeapMode.allCases)
	func argumentsOfACallSurviveAllocationsInTheCallee(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let grower = try assembleGrower(&runtime)
		let text = rootedString(&runtime, "ab")
		let outcome = runCode(&runtime, grower, [text])
		let grown = resultString(outcome, &runtime)
		#expect(grown == String(repeating: "ab", count: 8))
	}

	@Test(arguments: HeapMode.allCases)
	func registersSurviveANativeFunctionThatCollects(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let collect = runtime.registerRoutine("test:collect") { inner, _ in
			inner.heap.collect()
			inner.heap.collect()
			return Value.int(0)
		}
		var builder = CodeBuilder(name: "collecting", parameterCount: 0)
		let left = builder.constant(string: "left")
		let right = builder.constant(string: "right")
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$s")
		let piece = builder.newRegister()
		let other = builder.newRegister()
		let fresh = builder.newRegister()
		let container = builder.newRegister()
		let content = builder.newRegister()
		let window = builder.newRegister()
		let joined = builder.newRegister()
		builder.emit(.loadConst, piece, left)
		builder.emit(.loadConst, other, right)
		builder.emit(.concat, fresh, piece, other)
		builder.emit(.newScalar, container, descriptor)
		builder.emit(.assign, container, fresh)
		builder.emit(.concat, fresh, fresh, fresh)
		builder.emitCallNative(collect, window, argumentCount: 0)
		builder.emit(.decont, content, container)
		builder.emit(.concat, joined, fresh, content)
		builder.emit(.ret, joined)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		let text = resultString(outcome, &runtime)
		#expect(text == "leftrightleftright" + "leftright")
	}

	@Test(arguments: HeapMode.allCases)
	func argumentsOfANativeFunctionSurviveItsAllocations(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let join = runtime.registerRoutine("test:join") { inner, arguments in
			// Allocates between reading the first argument and the second:
			// both lie in registers of the caller.
			let first = inner.heap.string(of: inner.heap.decont(arguments[0]))
			let filler = inner.heap.makeStr("filler")
			let second = inner.heap.string(of: inner.heap.decont(arguments[1]))
			let size = inner.heap.string(of: filler).count
			return inner.heap.makeStr(first + second + String(size))
		}
		var builder = CodeBuilder(name: "native allocation", parameterCount: 0)
		let up = builder.constant(string: "up")
		let down = builder.constant(string: "down")
		let piece = builder.newRegister()
		let window = builder.newRegisters(2)
		builder.emit(.loadConst, piece, up)
		builder.emit(.concat, window, piece, piece)
		builder.emit(.loadConst, piece, down)
		builder.emit(.concat, window.advanced(by: 1), piece, piece)
		builder.emitCallNative(join, window, argumentCount: 2)
		builder.emit(.ret, window)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		let text = resultString(outcome, &runtime)
		#expect(text == "upupdowndown6")
	}

	@Test(arguments: HeapMode.allCases)
	func outerFramesSurviveAllocationsInNestedCode(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let grower = try assembleGrower(&runtime)
		let nest = runtime.registerRoutine("test:nest") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try inner.call(arguments[0], [arguments[1]])
		}
		var builder = CodeBuilder(name: "outer", parameterCount: 0)
		let ab = builder.constant(string: "ab")
		let cd = builder.constant(string: "cd")
		let callee = builder.constant(rooted: grower)
		let piece = builder.newRegister()
		let held = builder.newRegister()
		let window = builder.newRegisters(2)
		let joined = builder.newRegister()
		builder.emit(.loadConst, piece, ab)
		builder.emit(.concat, held, piece, piece)
		builder.emit(.loadConst, piece, cd)
		builder.emit(.loadConst, window, callee)
		builder.emit(.concat, window.advanced(by: 1), piece, piece)
		builder.emitCallNative(nest, window, argumentCount: 2)
		builder.emit(.concat, joined, held, window)
		builder.emit(.ret, joined)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		let text = resultString(outcome, &runtime)
		#expect(text == "abab" + String(repeating: "cdcd", count: 8))
	}

	@Test(arguments: HeapMode.allCases)
	func objectsOfFinishedFramesAreCollected(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let record = runtime.registerRoutine("test:record") { inner, arguments in
			let ref = arguments[0].ref
			log.references.append(ref)
			log.flags.append(inner.heap.isLiveObject(ref))
			return Value.int(0)
		}

		// () -> 0; creates a string and a container holding it in a frame
		// of its own and shows both to `record`.
		var calleeBuilder = CodeBuilder(name: "garbage", parameterCount: 0)
		let left = calleeBuilder.constant(string: "garbage ")
		let right = calleeBuilder.constant(string: "text")
		let descriptor = calleeBuilder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$g")
		let piece = calleeBuilder.newRegister()
		let other = calleeBuilder.newRegister()
		let text = calleeBuilder.newRegister()
		let container = calleeBuilder.newRegister()
		let window = calleeBuilder.newRegister()
		let spare = calleeBuilder.newRegister()
		calleeBuilder.emit(.loadConst, piece, left)
		calleeBuilder.emit(.loadConst, other, right)
		calleeBuilder.emit(.concat, text, piece, other)
		calleeBuilder.emit(.newScalar, container, descriptor)
		calleeBuilder.emit(.assign, container, text)
		calleeBuilder.emit(.move, window, text)
		calleeBuilder.emitCallNative(record, window, argumentCount: 1)
		calleeBuilder.emit(.move, window, container)
		calleeBuilder.emitCallNative(record, window, argumentCount: 1)
		calleeBuilder.emitLoadInt(spare, 0)
		calleeBuilder.emit(.ret, spare)
		let garbage = try assembleCode(&runtime, calleeBuilder)

		var callerBuilder = CodeBuilder(name: "caller", parameterCount: 0)
		let callee = callerBuilder.constant(rooted: garbage)
		let callWindow = callerBuilder.newRegister()
		callerBuilder.emit(.loadConst, callWindow, callee)
		callerBuilder.emitCall(callWindow, argumentCount: 0)
		callerBuilder.emit(.ret, callWindow)
		let caller = try assembleCode(&runtime, callerBuilder)

		let outcome = runCode(&runtime, caller)
		runtime.heap.collect()
		var aliveAfter: [Bool] = []
		for ref in log.references {
			aliveAfter.append(runtime.heap.isLiveObject(ref))
		}
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(outcome == .value(.int(0)))
		#expect(log.references.count == 2)
		// Both objects were alive while their frame ran ...
		#expect(log.flags == [true, true])
		// ... and nothing keeps them once the run has ended.
		#expect(aliveAfter == [false, false])
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func objectsCreatedByAFailedRunAreCollected(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let record = runtime.registerRoutine("test:record") { _, arguments in
			log.references.append(arguments[0].ref)
			return Value.int(0)
		}
		var builder = CodeBuilder(name: "fails", parameterCount: 0)
		let left = builder.constant(string: "doomed ")
		let right = builder.constant(string: "text")
		let piece = builder.newRegister()
		let other = builder.newRegister()
		let window = builder.newRegister()
		let number = builder.newRegister()
		builder.emit(.loadConst, piece, left)
		builder.emit(.loadConst, other, right)
		builder.emit(.concat, window, piece, other)
		builder.emitCallNative(record, window, argumentCount: 1)
		let failing = runtime.addMethod("testFailDivision", to: .mu) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			throw inner.fail(.divisionByZero, "Attempt to divide 7 by zero using test")
		}
		builder.emitLoadInt(number, 7)
		builder.emitCallNative(failing, number, argumentCount: 1)
		builder.emit(.ret, number)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		runtime.heap.collect()
		var aliveAfter: [Bool] = []
		for ref in log.references {
			aliveAfter.append(runtime.heap.isLiveObject(ref))
		}
		#expect(outcome.failure?.code == .divisionByZero)
		#expect(log.references.count == 1)
		#expect(aliveAfter == [false])
	}
}
