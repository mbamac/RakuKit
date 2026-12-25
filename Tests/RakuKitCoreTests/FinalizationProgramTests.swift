// Tests of finalization while compiled code runs: the safepoint of a loop, the
// request for a collection, what a destroyer that fails or leaves does to the
// code around it, emptying put off, suspended producers and snapshots.
//
// Every test runs with the plain heap and with the stress heap. A small
// safepoint interval makes every backward jump a place where the queue is
// emptied.

import RakuKitCore
import Testing

// MARK: Programs

private func registerCollect(_ runtime: inout Runtime) -> NativeID {
	runtime.registerRoutine("test:collect", CoreFinalization.requestCollection)
}

// A native function without arguments that leaves one object nothing reaches.
private func registerDrop(_ runtime: inout Runtime, _ type: TypeID) -> NativeID {
	runtime.registerRoutine("test:drop") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
		_ = try inner.makeInstance(of: type)
		return .int(0)
	}
}

private func drainThrows(_ runtime: inout Runtime) -> Bool {
	do throws(Raise) {
		try runtime.runPendingDestroyers()
		return false
	} catch {
		return true
	}
}

// `() -> count`, after `count` turns of a loop.
private func assembleLoop(_ runtime: inout Runtime, turns: Int64) throws -> Value {
	var builder = CodeBuilder(name: "loop", parameterCount: 0)
	let counter = builder.newRegister()
	let limit = builder.newRegister()
	let loop = builder.newLabel()
	builder.emitLoadInt(counter, 0)
	builder.emitLoadInt(limit, turns)
	builder.bind(loop)
	builder.emit(.addImm, counter, counter, immediate: 1)
	builder.emitJump(.jumpIfLt, counter, limit, to: loop)
	builder.emit(.ret, counter)
	return try assembleCode(&runtime, builder)
}

// A loop with two handlers: the outer one covers the whole loop, the inner
// one the header as well, or only the body. Returns the list of the number of
// the handler that took the exception (0 for none) and `$!`.
private func assembleGuardedLoop(_ runtime: inout Runtime, innerCoversHeader: Bool) throws -> Value {
	let found = runtime.findRoutine("infix:<,>")
	let list = try #require(found, "routine infix:<,>")
	var builder = CodeBuilder(name: "guarded loop", parameterCount: 0)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let error = builder.newRegister()
	let counter = builder.newRegister()
	let limit = builder.newRegister()
	let filler = builder.newRegister()
	let pair = builder.newRegisters(2)
	let loop = builder.newLabel()
	let outerStart = builder.newLabel()
	let innerStart = builder.newLabel()
	let innerEnd = builder.newLabel()
	let outerEnd = builder.newLabel()
	let innerTarget = builder.newLabel()
	let outerTarget = builder.newLabel()
	let done = builder.newLabel()
	builder.emit(.newScalar, error, descriptor)
	builder.emitLoadInt(counter, 0)
	builder.emitLoadInt(limit, 3)
	builder.emitLoadInt(pair, 0)
	builder.bind(outerStart)
	if innerCoversHeader {
		builder.bind(innerStart)
	}
	builder.bind(loop)
	builder.emit(.addImm, counter, counter, immediate: 1)
	if !innerCoversHeader {
		builder.bind(innerStart)
	}
	builder.emitLoadInt(filler, 1)
	builder.emitJump(.jumpIfLt, counter, limit, to: loop)
	builder.bind(innerEnd)
	builder.bind(outerEnd)
	builder.emitJump(to: done)
	builder.bind(innerTarget)
	builder.emitLoadInt(pair, 1)
	builder.emitJump(to: done)
	builder.bind(outerTarget)
	builder.emitLoadInt(pair, 2)
	builder.bind(done)
	builder.emit(.decont, pair.advanced(by: 1), error)
	builder.emitCallNative(list, pair, argumentCount: 2)
	builder.emit(.ret, pair)
	builder.addHandler(from: innerStart, to: innerEnd, target: innerTarget, storingInto: error)
	builder.addHandler(from: outerStart, to: outerEnd, target: outerTarget, storingInto: error)
	return try assembleCode(&runtime, builder)
}

// A loop of three turns with a leave action around it.
private func assembleLoopWithLeave(_ runtime: inout Runtime, action: Value) throws -> Value {
	var builder = CodeBuilder(name: "loop with leave", parameterCount: 0)
	let constant = builder.constant(rooted: action)
	let closure = builder.newRegister()
	let counter = builder.newRegister()
	let limit = builder.newRegister()
	let loop = builder.newLabel()
	let start = builder.newLabel()
	let end = builder.newLabel()
	builder.emit(.closure, closure, constant)
	builder.bind(start)
	builder.emitLoadInt(counter, 0)
	builder.emitLoadInt(limit, 3)
	builder.bind(loop)
	builder.emit(.addImm, counter, counter, immediate: 1)
	builder.emitJump(.jumpIfLt, counter, limit, to: loop)
	builder.bind(end)
	builder.emit(.ret, counter)
	builder.addLeaveAction(from: start, to: end, running: closure)
	return try assembleCode(&runtime, builder)
}

// `() -> native()`, as a block that can be called or run as a leave action.
private func assembleNativeCall(_ runtime: inout Runtime, _ native: NativeID) throws -> Value {
	var builder = CodeBuilder(name: "native call", parameterCount: 0)
	let window = builder.newRegister()
	builder.emitCallNative(native, window, argumentCount: 0)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// `turns` turns, each `try { collect() }`.
private func assembleTryingLoop(_ runtime: inout Runtime, _ collect: NativeID, turns: Int64) throws -> Value {
	var builder = CodeBuilder(name: "trying loop", parameterCount: 0)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
	let error = builder.newRegister()
	let counter = builder.newRegister()
	let limit = builder.newRegister()
	let window = builder.newRegister()
	let loop = builder.newLabel()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let target = builder.newLabel()
	builder.emit(.newScalar, error, descriptor)
	builder.emitLoadInt(counter, 0)
	builder.emitLoadInt(limit, turns)
	builder.bind(loop)
	builder.bind(start)
	builder.emitCallNative(collect, window, argumentCount: 0)
	builder.bind(end)
	builder.bind(target)
	builder.emit(.addImm, counter, counter, immediate: 1)
	builder.emitJump(.jumpIfLt, counter, limit, to: loop)
	builder.emit(.ret, counter)
	builder.addHandler(from: start, to: end, target: target, storingInto: error)
	return try assembleCode(&runtime, builder)
}

// A recursion of `depth` calls that ends by calling `bottom`; with `drop` each
// level leaves an object behind. Parameters: itself and the depth.
private func assembleRecursion(_ runtime: inout Runtime, bottom: NativeID, drop: NativeID? = nil) throws -> Value {
	var builder = CodeBuilder(name: "recursion", parameterCount: 2)
	let window = builder.newRegisters(3)
	let zero = builder.newRegister()
	let step = builder.newRegister()
	let done = builder.newLabel()
	if let drop {
		builder.emitCallNative(drop, window, argumentCount: 0)
	}
	builder.emitLoadInt(zero, 0)
	builder.emitJump(.jumpIfNotGt, builder.parameter(1), zero, to: done)
	builder.emit(.move, window, builder.parameter(0))
	builder.emit(.move, window.advanced(by: 1), builder.parameter(0))
	builder.emitLoadInt(step, -1)
	builder.emit(.add, window.advanced(by: 2), builder.parameter(1), step)
	builder.emitCall(window, argumentCount: 2)
	builder.emit(.ret, window)
	builder.bind(done)
	builder.emitCallNative(bottom, window, argumentCount: 0)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// `() -> probe()` from a frame of many registers.
private func assembleWideCall(_ runtime: inout Runtime, _ native: NativeID, registers: Int) throws -> Value {
	var builder = CodeBuilder(name: "wide frame", parameterCount: 0)
	let window = builder.newRegisters(registers)
	builder.emitCallNative(native, window, argumentCount: 0)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

@Suite("Finalization in running code")
struct FinalizationProgramTests {
	// MARK: The request

	@Test(arguments: HeapMode.allCases)
	func requestingACollectionInALoopFinalizesEveryObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		let machine = try runtime.declareClass(name: "Machine")
		runtime.composeClass(machine)
		runtime.addMethod("request-garbage-collection", to: machine, CoreFinalization.requestCollection)
		let drop = registerDrop(&runtime, type)
		var builder = CodeBuilder(name: "requests", parameterCount: 0)
		let machineObject = builder.constant(typeObject: machine)
		let name = builder.constant(symbol: runtime.symbols.intern("request-garbage-collection"))
		let counter = builder.newRegister()
		let limit = builder.newRegister()
		let window = builder.newRegister()
		let loop = builder.newLabel()
		builder.emitLoadInt(counter, 0)
		builder.emitLoadInt(limit, 20)
		builder.bind(loop)
		builder.emitCallNative(drop, window, argumentCount: 0)
		builder.emit(.loadConst, window, machineObject)
		builder.emitCallMethod(name, window, argumentCount: 1)
		builder.emit(.addImm, counter, counter, immediate: 1)
		builder.emitJump(.jumpIfLt, counter, limit, to: loop)
		builder.emit(.ret, window)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		let result = try #require(outcome.returned, "\(outcome)")
		let isNil = result == runtime.nilValue
		let destroyed = runtime.destroyedObjectTotal
		#expect(isNil)
		#expect(destroyed == 20)
		#expect(destroyers.log.tags.count == 20)
	}

	// MARK: Failing destroyers

	@Test(arguments: HeapMode.allCases)
	func anExceptionOfADestroyerIsThatOfTheRequest(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		let collect = registerCollect(&runtime)
		destroyers.log.action = { (inner: inout Runtime, _: Value, _: Int64) throws(Raise) -> Void in
			throw inner.raise(.adHoc, "x")
		}
		_ = try runtime.makeInstance(of: type)
		let program = try assembleTryNative(&runtime, collect, argumentCount: 0)
		let outcome = runCodeKeepingResult(&runtime, program)
		let error = try #require(outcome.returned, "\(outcome)")
		let name = runtime.typeName(of: error)
		let message = runtime.exceptionMessage(of: error)
		#expect(name == "X::AdHoc")
		#expect(message == "x")
		#expect(destroyers.log.tags == [1])

		// Without a handler it ends the run.
		_ = try runtime.makeInstance(of: type)
		let bare = try assembleNativeForwarder(&runtime, collect, argumentCount: 0)
		let ended = runCode(&runtime, bare)
		#expect(ended.failure?.typeName == "X::AdHoc")
		#expect(ended.failure?.message == "x")
		let depth = runtime.frameDepth
		#expect(depth == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func failingDestroyersDoNotLoseTheRestOfTheQueue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1, attributes: ["id"])
		let collect = registerCollect(&runtime)
		let log = destroyers.log
		log.action = { (inner: inout Runtime, me: Value, _: Int64) throws(Raise) -> Void in
			let value = try inner.attributeValue(of: me, declaredBy: type, index: 0)
			let id = inner.heap.decont(value).intValue
			log.numbers.append(id)
			if id % 10 == 0 {
				throw inner.raise(.adHoc, "every tenth")
			}
		}
		for index in 0..<100 {
			let object = try runtime.makeInstance(of: type)
			try setAttribute(&runtime, object, type, 0, to: .int(Int64(index)))
		}
		let program = try assembleTryingLoop(&runtime, collect, turns: 20)
		let outcome = runCode(&runtime, program)
		#expect(outcome.returned == .int(20))
		#expect(log.numbers.sorted() == (0..<100).map { Int64($0) })
		let pending = runtime.pendingDestroyCount
		#expect(pending == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func theDestroyerOfAParentIsSkippedAfterThatOfTheChildFailed(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let parent = try declareDestroyable(&runtime, destroyers, "Parent", tag: 1)
		let child = try declareDestroyable(&runtime, destroyers, "Child", parents: [parent], tag: 2)
		destroyers.log.action = { (inner: inout Runtime, _: Value, tag: Int64) throws(Raise) -> Void in
			if tag == 2 {
				throw inner.raise(.adHoc, "child")
			}
		}
		let object = try runtime.makeInstance(of: child)
		let ref = object.ref
		runtime.heap.collect()
		let threw = drainThrows(&runtime)
		let fault = runtime.takeFault()
		#expect(threw)
		#expect(fault?.message == "child")
		try finalizeAll(&runtime)
		let pending = runtime.pendingDestroyCount
		let freed = !runtime.heap.isLiveObject(ref)
		#expect(pending == 0)
		#expect(freed)
		#expect(destroyers.log.tags == [2])
	}

	@Test(arguments: HeapMode.allCases)
	func anExitInADestroyerEndsTheProgramAndKeepsTheQueue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1, end: .exits)
		_ = try runtime.makeInstance(of: type)
		_ = try runtime.makeInstance(of: type)
		runtime.heap.collect()
		runtime.exitStatus = nil
		let threw = drainThrows(&runtime)
		let exited = runtime.takeExit()
		let status = runtime.exitStatus
		let pending = runtime.pendingDestroyCount
		#expect(threw)
		#expect(exited)
		#expect(status == 3)
		#expect(pending == 1)
		#expect(destroyers.log.tags == [1])
	}

	// MARK: The safepoint of a loop

	@Test(arguments: HeapMode.allCases, [true, false])
	func anExceptionAtASafepointBelongsToTheHeaderOfTheLoop(mode: HeapMode, innerCoversHeader: Bool) throws {
		var runtime = try makeVMRuntime(mode, safepointInterval: 1)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		destroyers.log.action = { (inner: inout Runtime, _: Value, _: Int64) throws(Raise) -> Void in
			throw inner.raise(.adHoc, "at the safepoint")
		}
		let program = try assembleGuardedLoop(&runtime, innerCoversHeader: innerCoversHeader)
		_ = try runtime.makeInstance(of: type)
		runtime.heap.collect()
		let outcome = runCodeKeepingResult(&runtime, program)
		let list = try #require(outcome.returned, "\(outcome)")
		let handler = runtime.listValue(list.ref, 0)
		let error = runtime.listValue(list.ref, 1)
		let message = runtime.exceptionMessage(of: error)
		#expect(handler == .int(innerCoversHeader ? 1 : 2))
		#expect(message == "at the safepoint")
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func theLeaveActionOfALoopThatADestroyerEndedRunsOnce(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode, safepointInterval: 1)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		destroyers.log.action = { (inner: inout Runtime, _: Value, _: Int64) throws(Raise) -> Void in
			throw inner.raise(.adHoc, "gone")
		}
		let log = CallLog()
		let left = runtime.registerRoutine("test:left") { (_: inout Runtime, _: Arguments) throws(Raise) -> Value in
			log.numbers.append(1)
			return .int(0)
		}
		let action = try assembleNativeCall(&runtime, left)
		let body = try assembleLoopWithLeave(&runtime, action: action)
		let callee = makeRootedClosure(&runtime, of: body.ref)
		let program = try assembleTryCall(&runtime, callee: callee)
		_ = try runtime.makeInstance(of: type)
		runtime.heap.collect()
		let outcome = runCodeKeepingResult(&runtime, program)
		let error = try #require(outcome.returned, "\(outcome)")
		let message = runtime.exceptionMessage(of: error)
		#expect(message == "gone")
		#expect(log.numbers == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func aRecursionWithoutLoopsKeepsTheQueueUntilALoopRuns(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode, safepointInterval: 1)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		let drop = registerDrop(&runtime, type)
		let nothing = runtime.registerRoutine("test:nothing") { (_: inout Runtime, _: Arguments) throws(Raise) -> Value in .int(0) }
		let recursion = try assembleRecursion(&runtime, bottom: nothing, drop: drop)
		let loop = try assembleLoop(&runtime, turns: 3)
		_ = runCode(&runtime, recursion, [recursion, .int(30)])
		#expect(destroyers.log.tags == [])
		runtime.heap.collect()
		let pending = runtime.pendingDestroyCount
		#expect(pending == 31)
		_ = runCode(&runtime, loop)
		let destroyed = runtime.destroyedObjectTotal
		#expect(destroyed == 31)
	}

	// MARK: Emptying put off

	@Test(arguments: HeapMode.allCases)
	func nothingIsCalledWhileAFailureIsPending(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		_ = try runtime.makeInstance(of: type)
		_ = runtime.raise(.adHoc, "boom")
		try runtime.collectAndDestroy()
		let pending = runtime.pendingDestroyCount
		let fault = runtime.takeFault()
		#expect(pending == 1)
		#expect(fault?.message == "boom")
		#expect(destroyers.log.tags == [])
		try runtime.runPendingDestroyers()
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func aCollectionRequestedByAHandlerLeavesTheExceptionResumable(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		let collect = registerCollect(&runtime)
		let thrower = runtime.registerRoutine("test:resumable") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			throw inner.resumable(inner.raise(.adHoc, "resume me"))
		}

		var blockBuilder = CodeBuilder(name: "handler block", parameterCount: 1)
		let resume = blockBuilder.constant(symbol: runtime.symbols.intern("resume"))
		let blockWindow = blockBuilder.newRegister()
		let flag = blockBuilder.newRegister()
		blockBuilder.emitCallNative(collect, blockWindow, argumentCount: 0)
		blockBuilder.emit(.move, blockWindow, blockBuilder.parameter(0))
		blockBuilder.emitCallMethod(resume, blockWindow, argumentCount: 1)
		blockBuilder.emitLoadBool(flag, true)
		blockBuilder.emitEndHandler(flag)
		let block = try assembleCode(&runtime, blockBuilder)

		var builder = CodeBuilder(name: "owner", parameterCount: 0)
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$!")
		let blockConstant = builder.constant(rooted: block)
		let error = builder.newRegister()
		let blockRegister = builder.newRegister()
		let window = builder.newRegister()
		let result = builder.newRegister()
		let start = builder.newLabel()
		let end = builder.newLabel()
		let target = builder.newLabel()
		builder.emit(.newScalar, error, descriptor)
		builder.emit(.closure, blockRegister, blockConstant)
		builder.bind(start)
		builder.emitCallNative(thrower, window, argumentCount: 0)
		builder.emitLoadInt(result, 5)
		builder.emit(.ret, result)
		builder.bind(end)
		builder.bind(target)
		builder.emitLoadInt(result, -2)
		builder.emit(.ret, result)
		builder.addBlockHandler(from: start, to: end, target: target, categories: .catch, block: blockRegister, storingInto: error, group: 1)
		let program = try assembleCode(&runtime, builder)

		_ = try runtime.makeInstance(of: type)
		let outcome = runCode(&runtime, program)
		#expect(outcome.returned == .int(5))
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func aCollectionInALeaveActionLeavesTheExceptionAsItWas(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		let collect = registerCollect(&runtime)
		let action = try assembleNativeCall(&runtime, collect)
		let die = try dieRoutine(&runtime)
		var builder = CodeBuilder(name: "failing scope", parameterCount: 0)
		let constant = builder.constant(rooted: action)
		let text = builder.constant(string: "boom")
		let closure = builder.newRegister()
		let window = builder.newRegister()
		let start = builder.newLabel()
		let end = builder.newLabel()
		builder.emit(.closure, closure, constant)
		builder.bind(start)
		builder.emit(.loadConst, window, text)
		builder.emitCallNative(die, window, argumentCount: 1)
		builder.bind(end)
		builder.emit(.ret, window)
		builder.addLeaveAction(from: start, to: end, running: closure)
		let scope = try assembleCode(&runtime, builder)
		let callee = makeRootedClosure(&runtime, of: scope.ref)
		let program = try assembleTryCall(&runtime, callee: callee)
		_ = try runtime.makeInstance(of: type)
		let outcome = runCodeKeepingResult(&runtime, program)
		let error = try #require(outcome.returned, "\(outcome)")
		let name = runtime.typeName(of: error)
		let message = runtime.exceptionMessage(of: error)
		#expect(name == "X::AdHoc")
		#expect(message == "boom")
		try finalizeAll(&runtime)
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func emptyingIsPutOffNearTheEndOfTheFrameStack(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode, frames: 64)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		let collect = registerCollect(&runtime)
		let recursion = try assembleRecursion(&runtime, bottom: collect)
		_ = try runtime.makeInstance(of: type)
		_ = runCode(&runtime, recursion, [recursion, .int(60)])
		let pending = runtime.pendingDestroyCount
		#expect(pending == 1)
		#expect(destroyers.log.tags == [])
		// At half the depth there is room.
		_ = runCode(&runtime, recursion, [recursion, .int(20)])
		#expect(destroyers.log.tags == [1])
	}

	@Test(arguments: HeapMode.allCases)
	func emptyingIsPutOffNearTheEndOfTheRegisters(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode, registers: 256)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		let collect = registerCollect(&runtime)
		let wide = try assembleWideCall(&runtime, collect, registers: 180)
		let narrow = try assembleWideCall(&runtime, collect, registers: 4)
		_ = try runtime.makeInstance(of: type)
		_ = runCode(&runtime, wide)
		let pending = runtime.pendingDestroyCount
		#expect(pending == 1)
		#expect(destroyers.log.tags == [])
		_ = runCode(&runtime, narrow)
		#expect(destroyers.log.tags == [1])
	}

	// MARK: Control exceptions and producers

	@Test(arguments: HeapMode.allCases)
	func controlExceptionsOfADestroyerDoNotReachTheCodeAround(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode, safepointInterval: 1)
		let destroyers = installDestroyers(&runtime)
		var types: [TypeID] = []
		for (index, end) in [DestroyerEnd.takes, .nexts, .lasts, .warns].enumerated() {
			types.append(try declareDestroyable(&runtime, destroyers, "C\(index)", tag: Int64(index), end: end))
		}
		let found = runtime.findRoutine("take")
		let take = try #require(found, "routine take")
		var builder = CodeBuilder(name: "producer", parameterCount: 0)
		let window = builder.newRegister()
		let counter = builder.newRegister()
		let limit = builder.newRegister()
		let loop = builder.newLabel()
		builder.emitLoadInt(window, 1)
		builder.emitCallNative(take, window, argumentCount: 1)
		builder.emitLoadInt(counter, 0)
		builder.emitLoadInt(limit, 5)
		builder.bind(loop)
		builder.emit(.addImm, counter, counter, immediate: 1)
		builder.emitJump(.jumpIfLt, counter, limit, to: loop)
		builder.emitLoadInt(window, 2)
		builder.emitCallNative(take, window, argumentCount: 1)
		builder.emit(.ret, window)
		let code = try assembleCode(&runtime, builder)
		let body = makeRootedClosure(&runtime, of: code.ref)
		let made = runtime.makeGather(body)
		let sequence = keepValue(&runtime, made)
		for type in types {
			_ = try runtime.makeInstance(of: type)
		}
		runtime.heap.collect()
		let first = try runtime.seqValue(sequence, at: 0)
		let second = try runtime.seqValue(sequence, at: 1)
		let third = try runtime.seqValue(sequence, at: 2)
		#expect(first == .int(1))
		#expect(second == .int(2))
		#expect(third.isAbsent)
		#expect(destroyers.log.tags.sorted() == [0, 1, 2, 3])

		// A plain loop is not ended either.
		for type in types {
			_ = try runtime.makeInstance(of: type)
		}
		runtime.heap.collect()
		let plain = try assembleLoop(&runtime, turns: 5)
		let outcome = runCode(&runtime, plain)
		#expect(outcome.returned == .int(5))
		#expect(destroyers.log.tags.count == 8)
	}

	@Test(arguments: HeapMode.allCases)
	func aSuspendedProducerHeldOnlyByADeadObjectCanStillBeRead(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let type = try declareDestroyable(&runtime, destroyers, "Holder", tag: 1, attributes: ["seq"])
		let fresh = runtime.registerRoutine("test:fresh") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			inner.heap.makeStr("made before the pause")
		}
		let found = runtime.findRoutine("take")
		let take = try #require(found, "routine take")
		var builder = CodeBuilder(name: "producer", parameterCount: 0)
		let window = builder.newRegister()
		let kept = builder.newRegister()
		builder.emitCallNative(fresh, window, argumentCount: 0)
		builder.emit(.move, kept, window)
		builder.emitLoadInt(window, 1)
		builder.emitCallNative(take, window, argumentCount: 1)
		builder.emit(.move, window, kept)
		builder.emitCallNative(take, window, argumentCount: 1)
		builder.emit(.ret, window)
		let code = try assembleCode(&runtime, builder)
		let body = makeRootedClosure(&runtime, of: code.ref)
		let object = try runtime.makeInstance(of: type)
		let objectRoot = runtime.heap.addPermanentRoot(object)
		let made = runtime.makeGather(body)
		try setAttribute(&runtime, object, type, 0, to: made)
		let attribute = try runtime.attributeValue(of: object, declaredBy: type, index: 0)
		let first = try runtime.seqValue(runtime.heap.decont(attribute), at: 0)
		#expect(first == .int(1))
		let log = destroyers.log
		log.action = { (inner: inout Runtime, me: Value, _: Int64) throws(Raise) -> Void in
			let held = try inner.attributeValue(of: me, declaredBy: type, index: 0)
			let value = try inner.seqValue(inner.heap.decont(held), at: 1)
			log.events.append(inner.heap.string(of: inner.heap.decont(value)))
		}
		runtime.heap.removePermanentRoot(objectRoot)
		try finalizeAll(&runtime)
		#expect(log.events == ["made before the pause"])
	}

	// MARK: Snapshots

	@Test(arguments: HeapMode.allCases)
	func aRuntimeThatTookASnapshotFinalizesItsClasses(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let sourceDestroyers = installDestroyers(&source)
		let baseline = source.captureBaseline()
		let parent = try declareDestroyable(&source, sourceDestroyers, "Parent", tag: 1)
		let child = try declareDestroyable(&source, sourceDestroyers, "Child", parents: [parent])
		let plain = try declareDestroyable(&source, sourceDestroyers, "Plain")
		let snapshot = try source.captureSnapshot(baseline: baseline)
		let encoded = source.encodeSnapshot(snapshot)
		let bytes = try #require(encoded, "the snapshot has a written form")

		for decoded in [false, true] {
			var copy = try makeVMRuntime(mode)
			let destroyers = installDestroyers(&copy)
			let copyBaseline = copy.captureBaseline()
			if decoded {
				let read = decodeBytes(bytes, by: copy, baseline: copyBaseline)
				let image = try #require(read, "the bytes are a snapshot")
				try copy.adopt(image, baseline: copyBaseline)
			} else {
				try copy.adopt(snapshot, baseline: copyBaseline)
			}
			let flags = [copy.types.hasDestroyer(parent), copy.types.hasDestroyer(child), copy.types.hasDestroyer(plain)]
			#expect(flags == [true, true, false], "decoded: \(decoded)")
			_ = try copy.makeInstance(of: child)
			_ = try copy.makeInstance(of: plain)
			try finalizeAll(&copy)
			#expect(destroyers.log.tags == [1], "decoded: \(decoded)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aSnapshotWithAWaitingObjectIsRefused(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let destroyers = installDestroyers(&runtime)
		let baseline = runtime.captureBaseline()
		let type = try declareDestroyable(&runtime, destroyers, "A", tag: 1)
		_ = try runtime.makeInstance(of: type)
		let refusal = captureRefusal(&runtime, baseline)
		var field: String?
		if case .notAtRest(let name)? = refusal {
			field = name
		}
		#expect(field == "finalizationQueue")
		try runtime.runPendingDestroyers()
		let after = captureRefusal(&runtime, baseline)
		let accepted = after == nil
		#expect(accepted)
	}
}
