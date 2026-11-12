// Tests that registers of a caller lying above the frame of a shorter callee
// stay roots of the collector while the callee runs. The register top falls
// to the end of the callee's frame for the duration of the call, so the scan
// has to extend to the end of the longest live frame instead.
//
// A string held only in such a register is freed by a collection during the
// call if the scan misses it; the next collection after the return finds the
// reference to a freed cell and ends the process, so these tests can only
// pass or crash the test process.

import RakuKitCore
import Testing

@Suite("VM long caller frames as roots")
struct VMLongFrameRootTests {
	// (x) -> allocates one container and returns it; the frame has two
	// registers, the parameter and one scratch register.
	private func assembleShortAllocator(_ runtime: inout Runtime) throws -> Value {
		var builder = CodeBuilder(name: "short allocator", parameterCount: 1)
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$s")
		let scratch = builder.newRegister()
		builder.emit(.newScalar, scratch, descriptor)
		builder.emit(.ret, scratch)
		return try assembleCode(&runtime, builder)
	}

	@Test(arguments: HeapMode.allCases)
	func callerRegisterAboveTheCalleeFrameSurvivesAnAllocatingCall(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let shortAllocator = try assembleShortAllocator(&runtime)
		var builder = CodeBuilder(name: "long caller", parameterCount: 0)
		let piece = builder.constant(string: "ab")
		let callee = builder.constant(rooted: shortAllocator)
		let source = builder.newRegister()
		// The window is two registers; the callee frame starts at its
		// second register and covers the next one, so the register after
		// that lies above the callee's frame.
		let window = builder.newRegisters(2)
		let calleeScratch = builder.newRegister()
		let stale = builder.newRegister()
		let fresh = builder.newRegister()
		let joined = builder.newRegister()
		builder.emit(.loadConst, source, piece)
		// A new object reachable only through the register above the window.
		builder.emit(.concat, stale, source, source)
		builder.emit(.loadConst, window, callee)
		builder.emitLoadInt(window.advanced(by: 1), 0)
		builder.emitLoadInt(calleeScratch, 0)
		builder.emitCall(window, argumentCount: 1)
		// Another allocation after the return collects again in the stress
		// mode and marks the register that held the string during the call.
		builder.emit(.concat, fresh, source, source)
		builder.emit(.concat, joined, stale, fresh)
		builder.emit(.ret, joined)
		let code = try assembleCode(&runtime, builder)

		let outcome = runCode(&runtime, code)
		let text = resultString(outcome, &runtime)
		#expect(text == "abab" + "abab")
	}

	@Test(arguments: HeapMode.allCases)
	func callerRegisterAboveTheCalleeFrameSurvivesAnExplicitCollection(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let collect = runtime.registerRoutine("test:collect") { inner, _ in
			inner.heap.collect()
			inner.heap.collect()
			return Value.int(0)
		}
		// () -> 0; collects twice from a frame with no registers of its own
		// beyond the result.
		var calleeBuilder = CodeBuilder(name: "collecting callee", parameterCount: 0)
		let result = calleeBuilder.newRegister()
		calleeBuilder.emitCallNative(collect, result, argumentCount: 0)
		calleeBuilder.emit(.ret, result)
		let collectingCallee = try assembleCode(&runtime, calleeBuilder)

		var builder = CodeBuilder(name: "long caller", parameterCount: 0)
		let piece = builder.constant(string: "xy")
		let callee = builder.constant(rooted: collectingCallee)
		let source = builder.newRegister()
		let window = builder.newRegister()
		// The callee frame starts right after the window and has one
		// register, which this one covers; the next one lies above it.
		let covered = builder.newRegister()
		let stale = builder.newRegister()
		let again = builder.newRegister()
		let joined = builder.newRegister()
		builder.emit(.loadConst, source, piece)
		builder.emit(.concat, stale, source, source)
		builder.emit(.loadConst, window, callee)
		builder.emitLoadInt(covered, 0)
		builder.emitCall(window, argumentCount: 0)
		builder.emit(.concat, again, source, source)
		builder.emit(.concat, joined, stale, again)
		builder.emit(.ret, joined)
		let code = try assembleCode(&runtime, builder)

		let outcome = runCode(&runtime, code)
		let text = resultString(outcome, &runtime)
		#expect(text == "xyxy" + "xyxy")
	}
}
