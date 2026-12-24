// Tests of the instruction `handOut`, built by hand from bytecode: a plain
// value and a plain container pass as they are, and a `Proxy` held as a
// container is asked for its content once.
//
// Every test runs with the plain heap and with the stress heap, which
// collects before every allocation.

import RakuKitCore
import Testing

// Code that loads what it captured, hands it out and returns it.
private func makeHandOut(_ runtime: inout Runtime, _ held: Value) throws -> Value {
	var builder = CodeBuilder(name: "hand out", parameterCount: 0)
	let slot = builder.captureFresh()
	let result = builder.newRegister()
	builder.emitLoadCapture(result, slot)
	builder.emit(.handOut, result)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref, capturing: [held])
}

// A routine of `parameterCount` parameters that returns what `native` gives.
private func makeCallback(_ runtime: inout Runtime, parameterCount: Int, _ native: NativeID) throws -> Value {
	var builder = CodeBuilder(name: "callback", parameterCount: parameterCount)
	let window = builder.newRegister()
	builder.emitCallNative(native, window, argumentCount: 0)
	builder.emit(.ret, window)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

@Suite("Handing a container out")
struct HandOutTests {
	@Test(arguments: HeapMode.allCases)
	func aPlainValueAndAPlainContainerPassAsTheyAre(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let text = rootedString(&runtime, "text")
		let container = try makeContainer(&runtime, holding: .int(5))
		for held in [Value.int(1), text, container] {
			let code = try makeHandOut(&runtime, held)
			let outcome = runCode(&runtime, code)
			#expect(outcome == .value(held))
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aProxyIsAskedOnce(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = CallLog()
		let fetched = runtime.registerRoutine("test fetch") { (_: inout Runtime, _: Arguments) throws(Raise) -> Value in
			log.numbers.append(1)
			return .int(7)
		}
		let stored = runtime.registerRoutine("test store") { _, _ in Value.int(0) }
		let fetch = try makeCallback(&runtime, parameterCount: 1, fetched)
		let store = try makeCallback(&runtime, parameterCount: 2, stored)
		let found = runtime.findType(named: "Proxy")
		let type = try #require(found)
		let typeObject = Value.object(runtime.types.typeObject(of: type))
		let name = runtime.symbols.intern("new")
		let made = try runtime.callMethod(name, on: typeObject, [], named: [(name: "FETCH", value: fetch), (name: "STORE", value: store)])
		let proxy = keepValue(&runtime, made)
		#expect(proxy.isProxy)
		// Making the proxy asked it once already.
		let before = log.numbers.count
		let code = try makeHandOut(&runtime, proxy)
		let outcome = runCode(&runtime, code)
		let asked = log.numbers.count - before
		#expect(outcome == .value(proxy))
		#expect(asked == 1)
	}
}
