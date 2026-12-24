// Tests of what a parameter with `@`, `%` or `&` asks beyond its sigil, with
// code assembled by hand: what a typed container is held to, what code
// returns and takes, a collecting parameter that keeps what it was given,
// and the choice among `multi` candidates by the type of the elements.
//
// Expected results come from running the language.

import RakuKitCore
import Testing

private func typedParameter(_ name: String, _ sigil: ParameterInfo.Sigil, _ type: TypeID) -> ParameterInfo {
	var info = ParameterInfo(name: name, type: type)
	info.sigil = sigil
	info.checksElements = true
	return info
}

// A routine that binds one parameter and returns `tag`.
private func assembleChecked(_ runtime: inout Runtime, _ parameter: ParameterInfo, tag: Int64 = 1) throws -> Value {
	var builder = CodeBuilder(name: "checked \(tag)", parameterCount: 1)
	builder.bindsSignature = true
	builder.declareParameter(0, parameter)
	let result = builder.newRegister()
	builder.emitLoadInt(result, tag)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// An array held to `constraint`, rooted.
private func makeHeldArray(_ runtime: inout Runtime, _ constraint: TypeID) -> Value {
	let typeObject = Value.object(runtime.types.typeObject(of: constraint))
	let descriptor = runtime.makeDescriptor(constraint: constraint, defaultValue: typeObject, name: "@a")
	keepAlive(&runtime.heap, descriptor)
	let array = runtime.makeArray(descriptor: descriptor)
	keepAlive(&runtime.heap, array.ref)
	return array
}

private func makeHeldHash(_ runtime: inout Runtime, _ constraint: TypeID) -> Value {
	let typeObject = Value.object(runtime.types.typeObject(of: constraint))
	let descriptor = runtime.makeDescriptor(constraint: constraint, defaultValue: typeObject, name: "%h")
	keepAlive(&runtime.heap, descriptor)
	let hash = runtime.makeHash(descriptor: descriptor)
	keepAlive(&runtime.heap, hash.ref)
	return hash
}

// Code of one parameter of `type` that says it returns `returns`; rooted closure.
private func makeTakingCode(_ runtime: inout Runtime, takes type: TypeID, returns: TypeID = .mu) throws -> Value {
	var builder = CodeBuilder(name: "taking", parameterCount: 1)
	builder.bindsSignature = true
	builder.returnType = returns
	builder.declareParameter(0, ParameterInfo(name: "$x", type: type))
	builder.emit(.ret, builder.parameter(0))
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A routine with `&c:(T)`, where `T` is `type`.
private func assembleCodeAsking(_ runtime: inout Runtime, takes type: TypeID, tag: Int64 = 1) throws -> Value {
	var inner = CodeBuilder(name: "asked", parameterCount: 1)
	inner.bindsSignature = true
	inner.declareParameter(0, ParameterInfo(name: "", type: type))
	let nothing = inner.newRegister()
	inner.emit(.loadNil, nothing)
	inner.emit(.ret, nothing)
	let descriptor = try assembleCode(&runtime, inner)

	var builder = CodeBuilder(name: "asking \(tag)", parameterCount: 1)
	builder.bindsSignature = true
	var parameter = ParameterInfo(name: "&c")
	parameter.sigil = .code
	parameter.subSignature = Int32(builder.constant(rooted: descriptor).index)
	builder.declareParameter(0, parameter)
	let result = builder.newRegister()
	builder.emitLoadInt(result, tag)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

private func expectElementRefusal(
	_ outcome: RunOutcome, _ start: String, sourceLocation: SourceLocation = #_sourceLocation
) {
	#expect(outcome.failure?.message.hasPrefix(start) == true, "\(outcome)", sourceLocation: sourceLocation)
}

private let positionalStart = "Type check failed in binding to parameter '@a'; expected Positional[Int] but got "
private let associativeStart = "Type check failed in binding to parameter '%h'; expected Associative[Int] but got "

@Suite("Binder: what a typed container parameter asks")
struct TypedContainerBindingTests {
	@Test("an array held to the type passes, one that takes anything does not", arguments: HeapMode.allCases)
	func arrays(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleChecked(&runtime, typedParameter("@a", .array, .int))
		let held = makeHeldArray(&runtime, .int)
		let passed = runCode(&runtime, code, [held])
		#expect(passed.returned == .int(1), "\(passed)")

		let plain = runtime.makeArray()
		keepAlive(&runtime.heap, plain.ref)
		try runtime.arrayPush(plain, .int(1))
		expectElementRefusal(runCode(&runtime, code, [plain]), positionalStart + "Array")

		let strings = makeHeldArray(&runtime, .str)
		expectElementRefusal(runCode(&runtime, code, [strings]), positionalStart + "Array[Str]")
	}

	@Test("a narrower type passes for a wider one, not the other way", arguments: HeapMode.allCases)
	func narrower(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let cool = try assembleChecked(&runtime, typedParameter("@a", .array, .cool))
		let ints = makeHeldArray(&runtime, .int)
		let passed = runCode(&runtime, cool, [ints])
		#expect(passed.returned == .int(1), "\(passed)")
		let asksInt = try assembleChecked(&runtime, typedParameter("@a", .array, .int))
		let cools = makeHeldArray(&runtime, .cool)
		let refused = runCode(&runtime, asksInt, [cools])
		#expect(refused.failure != nil, "\(refused)")
	}

	@Test("a value that is no array is refused by its sigil", arguments: HeapMode.allCases)
	func sigil(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleChecked(&runtime, typedParameter("@a", .array, .int))
		let outcome = runCode(&runtime, code, [.int(5)])
		expectElementRefusal(outcome, positionalStart + "Int")
	}

	@Test("a list is held to nothing", arguments: HeapMode.allCases)
	func list(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleChecked(&runtime, typedParameter("@a", .array, .int))
		let list = runtime.makeList([.int(1)])
		keepAlive(&runtime.heap, list.ref)
		expectElementRefusal(runCode(&runtime, code, [list]), positionalStart + "List")
	}

	@Test("the type object of Array is taken", arguments: HeapMode.allCases)
	func typeObject(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleChecked(&runtime, typedParameter("@a", .array, .int))
		let arrayType = Value.object(runtime.types.typeObject(of: .array))
		let outcome = runCode(&runtime, code, [arrayType])
		#expect(outcome.returned == .int(1), "\(outcome)")
	}

	@Test("a hash is asked the same", arguments: HeapMode.allCases)
	func hashes(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleChecked(&runtime, typedParameter("%h", .hash, .int))
		let held = makeHeldHash(&runtime, .int)
		let passed = runCode(&runtime, code, [held])
		#expect(passed.returned == .int(1), "\(passed)")
		let plain = runtime.makeHash()
		keepAlive(&runtime.heap, plain.ref)
		expectElementRefusal(runCode(&runtime, code, [plain]), associativeStart + "Hash")
	}

	@Test("a parameter without a written type asks nothing of the elements", arguments: HeapMode.allCases)
	func untyped(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var parameter = ParameterInfo(name: "@a")
		parameter.sigil = .array
		let code = try assembleChecked(&runtime, parameter)
		let plain = runtime.makeArray()
		keepAlive(&runtime.heap, plain.ref)
		let outcome = runCode(&runtime, code, [plain])
		#expect(outcome.returned == .int(1), "\(outcome)")
	}
}

@Suite("Binder: what a code parameter asks")
struct TypedCodeBindingTests {
	@Test("code has to say that it returns the type", arguments: HeapMode.allCases)
	func returns(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleChecked(&runtime, typedParameter("&c", .code, .int))
		let ofInt = try makeTakingCode(&runtime, takes: .any, returns: .int)
		let passed = runCode(&runtime, code, [ofInt])
		#expect(passed.returned == .int(1), "\(passed)")
		let silent = try makeTakingCode(&runtime, takes: .any)
		expectElementRefusal(
			runCode(&runtime, code, [silent]), "Type check failed in binding to parameter '&c'; expected Callable[Int]")
		let ofStr = try makeTakingCode(&runtime, takes: .any, returns: .str)
		expectElementRefusal(
			runCode(&runtime, code, [ofStr]), "Type check failed in binding to parameter '&c'; expected Callable[Int]")
	}

	@Test("code whose signature takes what the signature behind the parameter takes passes", arguments: HeapMode.allCases)
	func matching(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let asking = try assembleCodeAsking(&runtime, takes: .int)
		let taking = try makeTakingCode(&runtime, takes: .int)
		let outcome = runCode(&runtime, asking, [taking])
		#expect(outcome.returned == .int(1), "\(outcome)")
	}

	@Test("code whose signature is wider or different is refused", arguments: HeapMode.allCases)
	func mismatched(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let asking = try assembleCodeAsking(&runtime, takes: .int)
		let ofStr = try makeTakingCode(&runtime, takes: .str)
		let outcome = runCode(&runtime, asking, [ofStr])
		#expect(
			outcome.failure?.message == "Signature constraint check failed in binding to parameter '&c'; expected :(Int $) but got :(Str $x)",
			"\(outcome)")
		let wider = try makeTakingCode(&runtime, takes: .any)
		let refused = runCode(&runtime, asking, [wider])
		#expect(refused.failure != nil, "\(refused)")
	}
}

@Suite("Binder: a collecting parameter that keeps what it was given")
struct KeepingSlurpyBindingTests {
	private static func assemble(_ runtime: inout Runtime) throws -> Value {
		var parameter = ParameterInfo(name: "a")
		parameter.kind = .slurpyPositional
		parameter.slurp = .singleArgument
		parameter.keepsArgument = true
		var builder = CodeBuilder(name: "keeping", parameterCount: 1)
		builder.bindsSignature = true
		builder.declareParameter(0, parameter)
		builder.emit(.ret, builder.parameter(0))
		return try assembleCode(&runtime, builder)
	}

	@Test("one list outside of a container arrives as it is", arguments: HeapMode.allCases)
	func oneList(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try Self.assemble(&runtime)
		let list = runtime.makeList([.int(1), .int(2)])
		keepAlive(&runtime.heap, list.ref)
		let outcome = runCodeKeepingResult(&runtime, code, [list])
		#expect(outcome.returned == list, "\(outcome)")
	}

	@Test("anything else is put into a list", arguments: HeapMode.allCases)
	func several(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try Self.assemble(&runtime)
		let one = runCodeKeepingResult(&runtime, code, [.int(5)])
		let oneList = try #require(one.returned, "\(one)")
		#expect(runtime.typeName(of: oneList) == "List")
		let oneElements = listElements(&runtime, oneList)
		#expect(oneElements == [.int(5)])
		let two = runCodeKeepingResult(&runtime, code, [.int(1), .int(2)])
		let twoList = try #require(two.returned, "\(two)")
		let twoElements = listElements(&runtime, twoList)
		#expect(twoElements == [.int(1), .int(2)])
		let none = runCodeKeepingResult(&runtime, code, [])
		let noneList = try #require(none.returned, "\(none)")
		let noneElements = listElements(&runtime, noneList)
		#expect(noneElements.isEmpty)
	}
}

@Suite("Dispatch: the type of the elements")
struct ElementTypeDispatchTests {
	@Test("candidates are told apart by what a container is held to, on every call", arguments: HeapMode.allCases)
	func elements(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = runtime.makeDispatcher(name: "elements")
		keepAlive(&runtime.heap, dispatcher.ref)
		var untyped = ParameterInfo(name: "@a")
		untyped.sigil = .array
		let candidates = [
			try assembleChecked(&runtime, typedParameter("@a", .array, .int), tag: 1),
			try assembleChecked(&runtime, typedParameter("@a", .array, .str), tag: 2),
			try assembleChecked(&runtime, untyped, tag: 3),
		]
		for candidate in candidates {
			try runtime.addCandidate(candidate, to: dispatcher)
		}
		let ints = makeHeldArray(&runtime, .int)
		let strings = makeHeldArray(&runtime, .str)
		let plain = runtime.makeArray()
		keepAlive(&runtime.heap, plain.ref)
		// The same type of argument in turn: nothing may be remembered.
		let order = [ints, strings, plain, ints, plain, strings]
		let expected: [Int64] = [1, 2, 3, 1, 3, 2]
		for (argument, tag) in zip(order, expected) {
			let outcome = runCode(&runtime, dispatcher, [argument])
			#expect(outcome.returned == .int(tag), "\(outcome)")
		}
	}

	@Test("candidates are told apart by the signature the code has to have", arguments: HeapMode.allCases)
	func codeSignatures(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = runtime.makeDispatcher(name: "codes")
		keepAlive(&runtime.heap, dispatcher.ref)
		let ofInt = try assembleCodeAsking(&runtime, takes: .int, tag: 1)
		let ofStr = try assembleCodeAsking(&runtime, takes: .str, tag: 2)
		try runtime.addCandidate(ofInt, to: dispatcher)
		try runtime.addCandidate(ofStr, to: dispatcher)
		let takingInt = try makeTakingCode(&runtime, takes: .int)
		let takingStr = try makeTakingCode(&runtime, takes: .str)
		let first = runCode(&runtime, dispatcher, [takingInt])
		#expect(first.returned == .int(1), "\(first)")
		let second = runCode(&runtime, dispatcher, [takingStr])
		#expect(second.returned == .int(2), "\(second)")
		let third = runCode(&runtime, dispatcher, [takingInt])
		#expect(third.returned == .int(1), "\(third)")
	}
}
