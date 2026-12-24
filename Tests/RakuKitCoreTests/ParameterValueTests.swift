// Tests of parameters as values: the view `Parameter` of a description in a
// code object, the list of the parameters of a signature, the constants a
// description points at, and signatures made of descriptions alone.
//
// Expected values are written out from how the code was assembled.

import RakuKitCore
import Testing

private let parameterModes: [HeapMode] = [.plain, .stress, .exact]

private func scalarInfo(_ name: String, type: TypeID = .any) -> ParameterInfo {
	ParameterInfo(name: name, type: type)
}

// A routine of two parameters, the second with a constant for its default,
// a constant for its constraint and a signature behind it; rooted.
private func makeDescribedRoutine(_ runtime: inout Runtime) throws -> Value {
	var inner = CodeBuilder(name: "inner", parameterCount: 1)
	inner.bindsSignature = true
	inner.declareParameter(0, scalarInfo("$y", type: .int))
	inner.emit(.ret, inner.parameter(0))
	let nested = try assembleCode(&runtime, inner)

	var thunk = CodeBuilder(name: "default", parameterCount: 0)
	let seven = thunk.newRegister()
	thunk.emitLoadInt(seven, 7)
	thunk.emit(.ret, seven)
	let code = try assembleCode(&runtime, thunk)

	var builder = CodeBuilder(name: "described", parameterCount: 2)
	builder.bindsSignature = true
	builder.declareParameter(0, scalarInfo("$a", type: .int))
	var second = scalarInfo("$b")
	second.subSignature = Int32(builder.constant(rooted: nested).index)
	second.defaultCode = Int32(builder.constant(rooted: code).index)
	second.constraint = Int32(builder.constant(int: 3).index)
	builder.declareParameter(1, second)
	builder.emit(.ret, builder.parameter(0))
	return try assembleCode(&runtime, builder)
}

// Makes a value and roots it; the two steps cannot be one expression, since
// each takes the runtime for itself.
private func kept(_ runtime: inout Runtime, _ make: (inout Runtime) -> Value) -> Value {
	let value = make(&runtime)
	return keepValue(&runtime, value)
}

private func makeSignatureValue(_ runtime: inout Runtime, of code: Value) -> Value {
	kept(&runtime) { $0.makeSignature(of: code, flags: 0) }
}

@Suite("Parameters as values")
struct ParameterViewTests {
	@Test("the type Parameter is defined once, when it is first asked for", arguments: parameterModes)
	func type(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = runtime.parameterType()
		let second = runtime.parameterType()
		#expect(first == second)
	}

	@Test("a parameter is a view of one description of its code", arguments: parameterModes)
	func view(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try makeDescribedRoutine(&runtime)
		let parameter = kept(&runtime) { $0.makeParameter(of: code, index: 1) }
		runtime.heap.collect()
		let isOne = runtime.isParameter(parameter)
		#expect(isOne)
		let description = runtime.parameterDescription(of: parameter)
		#expect(description?.name == "$b")
		#expect(description?.type == .any)
		let number = runtime.isParameter(.int(1))
		#expect(!number)
		let nothing = runtime.parameterDescription(of: .int(1))
		#expect(nothing == nil)
	}

	@Test("a parameter outside of the descriptions of its code describes nothing", arguments: parameterModes)
	func outOfRange(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try makeDescribedRoutine(&runtime)
		let parameter = kept(&runtime) { $0.makeParameter(of: code, index: 2) }
		let description = runtime.parameterDescription(of: parameter)
		#expect(description == nil)
	}

	@Test("the list of a signature holds one view for each parameter", arguments: parameterModes)
	func list(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try makeDescribedRoutine(&runtime)
		let signature = makeSignatureValue(&runtime, of: code)
		let list = kept(&runtime) { $0.parameterList(of: signature) }
		runtime.heap.collect()
		let elements = listElements(&runtime, list)
		#expect(elements.count == 2)
		var names: [String] = []
		for element in elements {
			let description = runtime.parameterDescription(of: element)
			names.append(description?.name ?? "?")
		}
		#expect(names == ["$a", "$b"])
	}

	@Test("the record of the arguments of a call is in no signature", arguments: parameterModes)
	func callRecord(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "proto", parameterCount: 2)
		builder.bindsSignature = true
		builder.declareParameter(0, scalarInfo("$a"))
		var record = ParameterInfo(name: "")
		record.kind = .arguments
		builder.declareParameter(1, record)
		builder.emit(.ret, builder.parameter(0))
		let code = try assembleCode(&runtime, builder)
		let descriptions = runtime.signatureParameters(of: code)
		#expect(descriptions.map(\.name) == ["$a"])
		let list = kept(&runtime) { $0.parameterList(of: code) }
		let elements = listElements(&runtime, list)
		#expect(elements.count == 1)
	}

	@Test("a value that carries no signature has no parameters", arguments: parameterModes)
	func noCarrier(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let carrier = runtime.signatureCarrier(of: .int(1))
		#expect(carrier == nil)
		let descriptions = runtime.signatureParameters(of: .int(1))
		#expect(descriptions.isEmpty)
		let list = kept(&runtime) { $0.parameterList(of: .int(1)) }
		let elements = listElements(&runtime, list)
		#expect(elements.isEmpty)
	}

	@Test("a signature and its code are carried by the same code", arguments: parameterModes)
	func carrier(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try makeDescribedRoutine(&runtime)
		let signature = makeSignatureValue(&runtime, of: code)
		let ofSignature = runtime.signatureCarrier(of: signature)
		#expect(ofSignature == code)
		let ofCode = runtime.signatureCarrier(of: code)
		#expect(ofCode == code)
	}

	@Test("the type a parameter asks for is a type object", arguments: parameterModes)
	func typeObject(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try makeDescribedRoutine(&runtime)
		let parameter = kept(&runtime) { $0.makeParameter(of: code, index: 0) }
		let type = runtime.parameterTypeObject(of: parameter)
		let expected = Value.object(runtime.types.typeObject(of: .int))
		#expect(type == expected)
	}

	@Test("a signature behind a parameter is a signature of its own", arguments: parameterModes)
	func subSignature(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try makeDescribedRoutine(&runtime)
		let second = kept(&runtime) { $0.makeParameter(of: code, index: 1) }
		let behind = runtime.parameterSubSignature(of: second)
		let inner = keepValue(&runtime, try #require(behind))
		let isSignature = runtime.isSignature(inner)
		#expect(isSignature)
		let names = runtime.signatureParameters(of: inner).map(\.name)
		#expect(names == ["$y"])
		let first = kept(&runtime) { $0.makeParameter(of: code, index: 0) }
		let none = runtime.parameterSubSignature(of: first)
		#expect(none == nil)
	}

	@Test("a literal constant is handed out as it is, code as a closure that runs", arguments: parameterModes)
	func constants(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try makeDescribedRoutine(&runtime)
		let second = kept(&runtime) { $0.makeParameter(of: code, index: 1) }
		let constraint = runtime.parameterConstant(of: second, .constraint)
		#expect(constraint == .int(3))
		let made = runtime.parameterConstant(of: second, .defaultCode)
		let closure = keepValue(&runtime, try #require(made))
		runtime.heap.collect()
		let outcome = runCode(&runtime, closure)
		#expect(outcome.returned == .int(7))
		let first = kept(&runtime) { $0.makeParameter(of: code, index: 0) }
		let noDefault = runtime.parameterConstant(of: first, .defaultCode)
		#expect(noDefault == nil)
		let noConstraint = runtime.parameterConstant(of: first, .constraint)
		#expect(noConstraint == nil)
	}
}

@Suite("Signatures made of descriptions")
struct SignatureDescriptorTests {
	@Test("the descriptions are kept, without what points at constants", arguments: parameterModes)
	func descriptionsKept(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var first = scalarInfo("$x", type: .int)
		first.subSignature = 4
		first.defaultCode = 5
		first.constraint = 6
		first.isRaw = true
		var second = scalarInfo("@r")
		second.kind = .slurpyPositional
		second.sigil = .array
		let made = runtime.makeSignatureDescriptor(name: "made", parameters: [first, second], returnType: .int)
		let object = try #require(made)
		keepAlive(&runtime.heap, object)
		var expected = first
		expected.subSignature = -1
		expected.defaultCode = -1
		expected.constraint = -1
		let parameters = runtime.heap.parameters(of: object)
		#expect(parameters == [expected, second])
		let returnType = runtime.heap.returnType(ofCode: object)
		#expect(returnType == .int)
		let name = runtime.heap.name(ofCode: object)
		#expect(name == "made")
		let binds = runtime.heap.bindsSignature(of: object)
		#expect(binds)
	}

	@Test("the code of a descriptor returns at once", arguments: parameterModes)
	func runs(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = runtime.makeSignatureDescriptor(name: "made", parameters: [scalarInfo("$x")])
		let object = try #require(made)
		keepAlive(&runtime.heap, object)
		let outcome = runCode(&runtime, .object(object), [.int(1)])
		#expect(outcome.failure == nil, "\(outcome)")
	}

	@Test("a built-in routine with described parameters has a signature", arguments: parameterModes)
	func builtin(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let described = runtime.registerRoutine("described-routine") { _, _ in Value.int(1) }
		let bare = runtime.registerRoutine("bare-routine") { _, _ in Value.int(1) }
		runtime.declareSignature(
			of: "described-routine", RoutineSignature("($, $)", required: 2, most: 2, parameters: [scalarInfo("$a"), scalarInfo("$b")]))
		runtime.declareSignature(of: "bare-routine", RoutineSignature("($)", required: 1, most: 1))
		let made = runtime.makeSignature(ofRoutine: described, name: "described-routine")
		let signature = keepValue(&runtime, try #require(made))
		let isSignature = runtime.isSignature(signature)
		#expect(isSignature)
		let names = runtime.signatureParameters(of: signature).map(\.name)
		#expect(names == ["$a", "$b"])
		let none = runtime.makeSignature(ofRoutine: bare, name: "bare-routine")
		#expect(none == nil)
	}

	@Test("a code object says what its signature notes")
	func notes() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "noted", parameterCount: 0)
		var notes = SignatureNotes()
		notes.multiInvocantCount = 1
		notes.returnsValue = true
		notes.returnShown = "5"
		notes.returnConstraint = Int32(builder.constant(int: 5).index)
		builder.signatureNotes = notes
		let result = builder.newRegister()
		builder.emit(.loadNil, result)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let read = runtime.heap.signatureNotes(ofCode: code.ref)
		#expect(read == notes)
		#expect(SignatureNotes().multiInvocantCount == -1)
		#expect(SignatureNotes().returnConstraint == -1)
	}
}
