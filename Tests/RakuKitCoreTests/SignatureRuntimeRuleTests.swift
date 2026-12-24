// Tests of `return` and `fail` as values, of what the hash that collects named
// arguments holds, of the parameters behind `;;` in the choice among `multi`
// candidates, and of native array parameters, with code assembled by hand.
//
// Expected results come from running the language.

import RakuKitCore
import Testing

private let ruleModes: [HeapMode] = [.plain, .stress, .exact]

// MARK: return and fail as values

// Code that calls `function` with the number and, when that comes back,
// returns 9. As a routine it is what `&return` ends.
private func assembleCalling(_ runtime: inout Runtime, _ function: Value, routine: Bool) throws -> Value {
	var builder = CodeBuilder(name: "calling", parameterCount: 0)
	if routine {
		builder.closureType = .routine
	}
	let window = builder.newRegisters(2)
	let constant = builder.constant(rooted: function)
	builder.emit(.loadConst, window, constant)
	builder.emitLoadInt(window.advanced(by: 1), 5)
	builder.emitCall(window, argumentCount: 1)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 9)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

@Suite("return and fail as values")
struct ControlRoutineValueTests {
	@Test("there is a value for return and for fail, made once, and none for other names", arguments: ruleModes)
	func values(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = runtime.controlRoutineValue(named: "return")
		let first = keepValue(&runtime, try #require(made))
		let again = runtime.controlRoutineValue(named: "return")
		#expect(again == first)
		let invocable = runtime.heap.isInvocable(first)
		#expect(invocable)
		let fail = runtime.controlRoutineValue(named: "fail")
		#expect(fail != nil)
		let other = runtime.controlRoutineValue(named: "next")
		#expect(other == nil)
	}

	@Test("calling the value of return ends the routine around with the argument", arguments: ruleModes)
	func returns(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = runtime.controlRoutineValue(named: "return")
		let value = keepValue(&runtime, try #require(made))
		let routine = try assembleCalling(&runtime, value, routine: true)
		let outcome = runCode(&runtime, routine)
		#expect(outcome.returned == .int(5), "\(outcome)")
	}

	@Test("calling the value of return outside of any routine is an error", arguments: ruleModes)
	func outside(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = runtime.controlRoutineValue(named: "return")
		let value = keepValue(&runtime, try #require(made))
		let block = try assembleCalling(&runtime, value, routine: false)
		let outcome = runCode(&runtime, block)
		#expect(outcome.failure?.message == "Attempt to return outside of any Routine", "\(outcome)")
	}

	@Test("calling the value of fail makes the routine around return a Failure", arguments: ruleModes)
	func fails(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = runtime.controlRoutineValue(named: "fail")
		let value = keepValue(&runtime, try #require(made))
		let routine = try assembleCalling(&runtime, value, routine: true)
		let outcome = runCodeKeepingResult(&runtime, routine)
		let returned = try #require(outcome.returned, "\(outcome)")
		let isFailure = runtime.isFailure(returned)
		#expect(isFailure)
	}
}

// MARK: The hash that collects named arguments

private func assembleCollecting(_ runtime: inout Runtime, copies: Bool) throws -> Value {
	var parameter = ParameterInfo(name: "%h")
	parameter.kind = .slurpyNamed
	parameter.sigil = .hash
	parameter.isCopy = copies
	var builder = CodeBuilder(name: "collecting", parameterCount: 1)
	builder.bindsSignature = true
	builder.declareParameter(0, parameter)
	builder.emit(.ret, builder.parameter(0))
	return try assembleCode(&runtime, builder)
}

@Suite("Binder: what the collecting hash holds")
struct CollectingHashElementTests {
	@Test("a value stays a value and a container of the caller stays that container", arguments: ruleModes)
	func asPassed(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleCollecting(&runtime, copies: false)
		let variable = try makeContainer(&runtime, holding: .int(7))
		let made = try runtime.call(code, [], named: [(name: "a", value: .int(5)), (name: "b", value: variable)])
		let hash = keepValue(&runtime, made)
		let bare = runtime.hashFind(hash.ref, "a")
		#expect(!bare.isContainer)
		#expect(bare == .int(5))
		let shared = runtime.hashFind(hash.ref, "b")
		#expect(shared == variable)
	}

	@Test("a hash declared is copy shares nothing with the caller", arguments: ruleModes)
	func copied(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleCollecting(&runtime, copies: true)
		let variable = try makeContainer(&runtime, holding: .int(7))
		let made = try runtime.call(code, [], named: [(name: "a", value: .int(5)), (name: "b", value: variable)])
		let hash = keepValue(&runtime, made)
		let first = runtime.hashFind(hash.ref, "a")
		#expect(first.isContainer)
		let firstContent = runtime.heap.decont(first)
		#expect(firstContent == .int(5))
		let second = runtime.hashFind(hash.ref, "b")
		#expect(second.isContainer)
		#expect(second != variable)
		let secondContent = runtime.heap.decont(second)
		#expect(secondContent == .int(7))
	}
}

// MARK: Parameters behind `;;`

// A candidate `(first $a;; second $b)` that returns its tag.
private func assembleParted(_ runtime: inout Runtime, _ first: TypeID, _ second: TypeID, tag: Int64) throws -> Value {
	var builder = CodeBuilder(name: "parted \(tag)", parameterCount: 2)
	builder.bindsSignature = true
	builder.declareParameter(0, ParameterInfo(name: "$a", type: first))
	builder.declareParameter(1, ParameterInfo(name: "$b", type: second))
	var notes = SignatureNotes()
	notes.multiInvocantCount = 1
	builder.signatureNotes = notes
	let result = builder.newRegister()
	builder.emitLoadInt(result, tag)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

@Suite("Dispatch: parameters behind the two semicolons")
struct PartedSignatureDispatchTests {
	@Test("candidates that differ only behind them are ambiguous", arguments: ruleModes)
	func ambiguous(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = runtime.makeDispatcher(name: "parted")
		keepAlive(&runtime.heap, dispatcher.ref)
		let ofInt = try assembleParted(&runtime, .int, .int, tag: 1)
		let ofStr = try assembleParted(&runtime, .int, .str, tag: 2)
		try runtime.addCandidate(ofInt, to: dispatcher)
		try runtime.addCandidate(ofStr, to: dispatcher)
		let outcome = runCode(&runtime, dispatcher, [.int(1), .int(2)])
		#expect(outcome.failure?.typeName == "X::Multi::Ambiguous", "\(outcome)")
	}

	@Test("the chosen candidate is bound with all of its parameters", arguments: ruleModes)
	func bound(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = runtime.makeDispatcher(name: "parted")
		keepAlive(&runtime.heap, dispatcher.ref)
		let intFirst = try assembleParted(&runtime, .int, .str, tag: 1)
		let strFirst = try assembleParted(&runtime, .str, .int, tag: 2)
		try runtime.addCandidate(intFirst, to: dispatcher)
		try runtime.addCandidate(strFirst, to: dispatcher)
		let text = rootedString(&runtime, "a")
		let fitting = runCode(&runtime, dispatcher, [.int(1), text])
		#expect(fitting.returned == .int(1), "\(fitting)")
		let unfit = runCode(&runtime, dispatcher, [.int(1), .int(2)])
		#expect(unfit.failure?.message.hasPrefix("Type check failed in binding to parameter '$b'") == true, "\(unfit)")
	}
}

// MARK: Native array parameters

private func assembleNativeArrayParameter(_ runtime: inout Runtime, _ native: ParameterInfo.Native) throws -> Value {
	var parameter = ParameterInfo(name: "@a")
	parameter.sigil = .array
	parameter.native = native
	var builder = CodeBuilder(name: "native array", parameterCount: 1)
	builder.bindsSignature = true
	builder.declareParameter(0, parameter)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 1)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

private func makePacked(_ runtime: inout Runtime, _ native: ParameterInfo.Native) throws -> Value {
	let made = runtime.makePackedArray(element: native, name: "@a")
	let array = keepValue(&runtime, made)
	try runtime.arrayPush(array, .int(1))
	return array
}

@Suite("Binder: native array parameters")
struct NativeArrayParameterTests {
	static let kinds: [ParameterInfo.Native] = [.int, .int8, .int16, .uint8]

	@Test("an array of exactly the type passes, one of another size or kind does not", arguments: NativeArrayParameterTests.kinds)
	func exactType(_ wanted: ParameterInfo.Native) throws {
		for mode in ruleModes {
			var runtime = try makeVMRuntime(mode)
			let code = try assembleNativeArrayParameter(&runtime, wanted)
			for given in NativeArrayParameterTests.kinds {
				let array = try makePacked(&runtime, given)
				let outcome = runCode(&runtime, code, [array])
				if given == wanted {
					#expect(outcome.returned == .int(1), "\(given) to \(wanted), \(mode): \(outcome)")
				} else {
					#expect(
						outcome.failure?.message.hasPrefix("Type check failed in binding to parameter '@a'") == true,
						"\(given) to \(wanted), \(mode): \(outcome)")
				}
			}
		}
	}

	@Test("an array of containers does not pass", arguments: ruleModes)
	func plainArray(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleNativeArrayParameter(&runtime, .int8)
		let made = runtime.makeArray()
		let array = keepValue(&runtime, made)
		let outcome = runCode(&runtime, code, [array])
		#expect(outcome.failure?.message.hasPrefix("Type check failed in binding to parameter '@a'") == true, "\(outcome)")
	}
}
