// Tests of the queue of `END` blocks: the order they run in, what a failing
// block does to the others, a block queued while the queue runs, closures as
// blocks, and the queue as a root of the collector.

import RakuKitCore
import Testing

// () -> log(tag): a block that tells the native function `log` its number.
private func assembleLoggingBlock(_ runtime: inout Runtime, log: NativeID, tag: Int64) throws -> Value {
	var builder = CodeBuilder(name: "end \(tag)", parameterCount: 0)
	let window = builder.newRegister()
	builder.emitLoadInt(window, tag)
	builder.emitCallNative(log, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

// A native function that appends its argument to the numbers of the log.
private func registerLog(_ runtime: inout Runtime, _ log: CallLog) -> NativeID {
	runtime.registerRoutine("test:log") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
		log.numbers.append(Int(inner.heap.decont(arguments[0]).intValue))
		return .int(0)
	}
}

@Suite("END phasers")
struct EndPhaserTests {
	@Test(arguments: HeapMode.allCases)
	func blocksRunInTheReverseOrderOfTheirQueueing(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let native = registerLog(&runtime, log)
		for tag in 1...3 {
			let block = try assembleLoggingBlock(&runtime, log: native, tag: Int64(tag))
			runtime.addEndPhaser(block)
		}
		let queued = runtime.endPhaserCount
		runtime.runEndPhasers()
		let remaining = runtime.endPhaserCount
		#expect(queued == 3)
		#expect(log.numbers == [3, 2, 1])
		#expect(remaining == 0)
	}

	@Test func theQueueIsEmptyAfterTheRunSoASecondRunDoesNothing() throws {
		var runtime = try makeVMRuntime(.plain)
		let log = CallLog()
		let native = registerLog(&runtime, log)
		let block = try assembleLoggingBlock(&runtime, log: native, tag: 1)
		runtime.addEndPhaser(block)
		runtime.runEndPhasers()
		runtime.runEndPhasers()
		#expect(log.numbers == [1])
	}

	@Test func anEmptyQueueRunsNothingAndSaysNothing() throws {
		var runtime = try makeVMRuntime(.plain)
		let log = CallLog()
		runtime.outputHandler = { channel, text in
			log.texts.append(text)
		}
		let before = runtime.endPhaserCount
		runtime.runEndPhasers()
		#expect(before == 0)
		#expect(log.texts.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func aFailingBlockDoesNotStopTheOthersAndIsReportedAfterThem(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		runtime.outputHandler = { channel, text in
			log.texts.append((channel == .standardOutput ? "out:" : "err:") + text)
		}
		let native = registerLog(&runtime, log)
		let first = try assembleLoggingBlock(&runtime, log: native, tag: 1)
		let failing = try assembleThrower(&runtime, message: "in end")
		let last = try assembleLoggingBlock(&runtime, log: native, tag: 3)
		runtime.addEndPhaser(first)
		runtime.addEndPhaser(failing)
		runtime.addEndPhaser(last)
		runtime.runEndPhasers()
		let pending = runtime.takeFault()
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(log.numbers == [3, 1])
		#expect(log.texts == ["err:Some exceptions were thrown in END blocks:\n  X::AdHoc: in end\n"])
		#expect(pending == nil)
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test func everyFailureIsReportedInTheOrderTheBlocksRan() throws {
		var runtime = try makeVMRuntime(.plain)
		let log = CallLog()
		runtime.outputHandler = { channel, text in
			log.texts.append((channel == .standardOutput ? "out:" : "err:") + text)
		}
		let outer = try assembleThrower(&runtime, message: "queued first")
		let inner = try assembleThrower(&runtime, message: "queued last")
		runtime.addEndPhaser(outer)
		runtime.addEndPhaser(inner)
		runtime.runEndPhasers()
		#expect(log.texts == [
			"err:Some exceptions were thrown in END blocks:\n  X::AdHoc: queued last\n  X::AdHoc: queued first\n"
		])
	}

	@Test(arguments: HeapMode.allCases)
	func aBlockQueuedWhileTheQueueRunsRunsToo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let native = registerLog(&runtime, log)
		let later = try assembleLoggingBlock(&runtime, log: native, tag: 2)
		let queueLater = runtime.registerRoutine("test:queue") { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			inner.addEndPhaser(later)
			return .int(0)
		}
		var builder = CodeBuilder(name: "queues another", parameterCount: 0)
		let window = builder.newRegister()
		builder.emitLoadInt(window, 1)
		builder.emitCallNative(native, window, argumentCount: 1)
		builder.emitCallNative(queueLater, window, argumentCount: 0)
		builder.emit(.ret, window)
		let first = try assembleCode(&runtime, builder)
		runtime.addEndPhaser(first)
		runtime.runEndPhasers()
		let remaining = runtime.endPhaserCount
		#expect(log.numbers == [1, 2])
		#expect(remaining == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aClosureCanBeABlockAndKeepsWhatItCapturedAlive(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		// () -> $v = 5, with `$v` the capture 0.
		var builder = CodeBuilder(name: "end sets", parameterCount: 0)
		_ = builder.capture(register: Register(0))
		let cell = builder.newRegister()
		let value = builder.newRegister()
		builder.emitLoadCapture(cell, 0)
		builder.emitLoadInt(value, 5)
		builder.emit(.assign, cell, value)
		builder.emit(.ret, value)
		let code = try assembleCode(&runtime, builder)
		let container = try makeContainer(&runtime)
		let closure = runtime.makeClosure(of: code.ref, capturing: [container])
		// Nothing else holds the closure from here on; the queue does.
		runtime.addEndPhaser(closure)
		runtime.heap.collect()
		runtime.heap.collect()
		let before = runtime.heap.decont(container)
		runtime.runEndPhasers()
		let after = runtime.heap.decont(container)
		let anyObject = Value.object(runtime.core.anyObject)
		#expect(before == anyObject)
		#expect(after == .int(5))
	}

	@Test func aContainerHoldingTheBlockIsQueuedWithoutIt() throws {
		var runtime = try makeVMRuntime(.plain)
		let log = CallLog()
		let native = registerLog(&runtime, log)
		let block = try assembleLoggingBlock(&runtime, log: native, tag: 4)
		let container = try makeContainer(&runtime, holding: block)
		runtime.addEndPhaser(container)
		runtime.runEndPhasers()
		#expect(log.numbers == [4])
	}

	@Test(arguments: HeapMode.allCases)
	func queuedBlocksSurviveCollectionsBeforeTheRun(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let native = registerLog(&runtime, log)
		let closure = try assembleLoggingBlock(&runtime, log: native, tag: 7)
		let made = runtime.makeClosure(of: closure.ref)
		runtime.addEndPhaser(made)
		for _ in 0..<3 {
			runtime.heap.collect()
		}
		runtime.runEndPhasers()
		#expect(log.numbers == [7])
	}
}
