// Tests of calls through a list of methods (`$o.@c` and its marked forms),
// where the list is the chain of what `callsame` goes on to, and of
// `callsame` behind a method found by the name of a class, which follows the
// order of that class.
//
// Every method returns its digit plus ten times what `callsame` gave (nothing
// counts as 0), so the number tells which methods ran and in which order. The
// expected values are the rules of the language written out by hand. Every
// test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

// A method `(self)` of `owner` that keeps the record of its call. With
// `goesOn` it calls `callsame` once.
private func chained(_ runtime: inout Runtime, _ owner: TypeID, _ digit: Int64, goesOn: Bool) throws -> Value {
	var builder = CodeBuilder(name: "m", parameterCount: 2)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.declareParameter(0, name: "self", type: owner)
	var record = ParameterInfo(name: "", type: .any)
	record.kind = .arguments
	record.isOptional = true
	builder.declareParameter(1, record)
	let result = builder.newRegister()
	builder.emitLoadInt(result, digit)
	if goesOn {
		let found = runtime.findRoutine(Runtime.redispatchRoutineName)
		let native = try #require(found)
		let window = builder.newRegisters(2)
		builder.emitLoadInt(window, RedispatchWord.callsame.rawValue)
		builder.emitCallNative(native, window, argumentCount: 1)
		let next = builder.newLabel()
		let done = builder.newLabel()
		builder.emitJump(.jumpIfDefined, window, to: next)
		builder.emitJump(to: done)
		builder.bind(next)
		builder.emitCall(window, argumentCount: 0)
		builder.emit(.mulImm, window, window, immediate: 10)
		builder.emit(.add, result, result, window)
		builder.bind(done)
	}
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// What `.@c` (mark 0), `.?@c` (1), `.*@c` (2) or `.+@c` (3) ends in.
private func listOutcome(
	_ runtime: inout Runtime, mark: Int64, _ methods: [Value], on object: Value, _ arguments: [Value] = []
) throws -> RunOutcome {
	let list = keepValue(&runtime, runtime.makeList(methods))
	return try routineOutcome(&runtime, Runtime.callMethodListRoutineName, [.int(mark), list, object] + arguments)
}

@Suite("Lists of methods and qualified deferral")
struct MethodListCoreTests {
	// MARK: The list as a chain

	@Test(arguments: HeapMode.allCases)
	func theFirstIsCalledAndCallsameTakesTheNextOfTheList(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let first = try chained(&runtime, type, 1, goesOn: true)
		let second = try chained(&runtime, type, 2, goesOn: true)
		let third = try chained(&runtime, type, 3, goesOn: false)
		let object = try madeInstance(&runtime, type)
		let inOrder = try listOutcome(&runtime, mark: 0, [first, second, third], on: object)
		let reversed = try listOutcome(&runtime, mark: 0, [second, first, third], on: object)
		let alone = try listOutcome(&runtime, mark: 0, [first], on: object)
		let stopping = try listOutcome(&runtime, mark: 1, [third, first], on: object)
		#expect(inOrder.returned == .int(321))
		#expect(reversed.returned == .int(312))
		#expect(alone.returned == .int(1))
		#expect(stopping.returned == .int(3))
	}

	@Test(arguments: HeapMode.allCases)
	func everyMethodOfTheListIsCalledAndGivesOneElement(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let first = try chained(&runtime, type, 1, goesOn: false)
		let second = try chained(&runtime, type, 2, goesOn: false)
		let object = try madeInstance(&runtime, type)
		let outcome = try listOutcome(&runtime, mark: 2, [second, first], on: object)
		let list = try #require(outcome.returned, "\(outcome)")
		let elements = listElements(&runtime, list)
		#expect(elements == [.int(2), .int(1)])
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodThatDoesNotTakeTheCallIsPassedOver(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let ofInt = try tagCandidate(&runtime, type, .int, 1)
		let ofStr = try tagCandidate(&runtime, type, .str, 2)
		let object = try madeInstance(&runtime, type)
		let text = rootedString(&runtime, "a")
		let outcome = try listOutcome(&runtime, mark: 0, [ofInt, ofStr], on: object, [text])
		#expect(outcome.returned == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func nothingTakesTheCall(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try composedClass(&runtime, "A")
		let ofInt = try tagCandidate(&runtime, type, .int, 1)
		let object = try madeInstance(&runtime, type)
		let text = rootedString(&runtime, "a")
		let plain = try listOutcome(&runtime, mark: 0, [ofInt], on: object, [text])
		let maybe = try listOutcome(&runtime, mark: 1, [ofInt], on: object, [text])
		let all = try listOutcome(&runtime, mark: 2, [ofInt], on: object, [text])
		let some = try listOutcome(&runtime, mark: 3, [ofInt], on: object, [text])
		let nilValue = runtime.nilValue
		let list = try #require(all.returned, "\(all)")
		let elements = listElements(&runtime, list)
		#expect(plain.failure?.typeName == "X::Multi::NoMatch")
		#expect(maybe.returned == nilValue)
		#expect(elements.isEmpty)
		#expect(some.failure?.typeName == "X::Multi::NoMatch")
	}

	// MARK: Callsame behind a call by the name of a class

	@Test(arguments: HeapMode.allCases)
	func callsameFollowsTheOrderOfTheNamedClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let root = try runtime.declareClass(name: "QP")
		try runtime.addCodeMethod("m", to: root, try chained(&runtime, root, 1, goesOn: false))
		runtime.composeClass(root)
		let named = try runtime.declareClass(name: "Q", parents: [root])
		try runtime.addCodeMethod("m", to: named, try chained(&runtime, named, 2, goesOn: true))
		runtime.composeClass(named)
		let beside = try runtime.declareClass(name: "R", parents: [root])
		try runtime.addCodeMethod("m", to: beside, try chained(&runtime, beside, 3, goesOn: false))
		runtime.composeClass(beside)
		let bottom = try composedClass(&runtime, "X", [named, beside])
		let object = try madeInstance(&runtime, bottom)
		let plain = methodOutcome(&runtime, "m", on: object)
		let found = keepValue(&runtime, try runtime.qualifiedMethod(named: "m", of: named, on: object))
		let qualified = runCode(&runtime, found, [object])
		// The classes of the object go Q, R, QP; those of Q go Q, QP.
		#expect(plain.returned == .int(32))
		#expect(qualified.returned == .int(12))
	}
}
