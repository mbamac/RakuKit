// Tests of the `selfItem` instruction: what a method called as `$.name` gave,
// taken as one item. A container stays the one it was, so that the result of
// an accessor declared `is rw` can still be assigned to; a value that can be
// walked and has no container gets one that cannot be assigned to; every other
// value is its own item.

import RakuKitCore
import Testing

// (x) -> selfItem x, written to a register of its own or back to `x`
private func assembleSelfItem(_ runtime: inout Runtime, inPlace: Bool = false) throws -> Value {
	var builder = CodeBuilder(name: "self item", parameterCount: 1)
	let value = builder.parameter(0)
	let result = inPlace ? value : builder.newRegister()
	builder.emitSelfItem(result, of: value)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

@Suite("The self item instruction")
struct SelfItemInstructionTests {
	@Test(arguments: HeapMode.allCases, [false, true])
	func aListWithoutAContainerBecomesAnItem(mode: HeapMode, inPlace: Bool) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleSelfItem(&runtime, inPlace: inPlace)
		let list = keepValue(&runtime, runtime.makeList([.int(1), .int(2), .int(3)]))
		let outcome = runCodeKeepingResult(&runtime, code, [list])
		let item = try #require(outcome.returned)
		let content = runtime.heap.decont(item)
		#expect(item.isContainer)
		#expect(content == list)
		let fault = assignFault(&runtime, .int(9), to: item)
		#expect(fault?.typeName == "X::AdHoc")
		#expect(runtime.heap.decont(item) == list)
	}

	@Test(arguments: HeapMode.allCases)
	func anythingElseThatCanBeWalkedBecomesAnItem(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleSelfItem(&runtime)
		let array = keepValue(&runtime, runtime.makeArray())
		let hash = keepValue(&runtime, runtime.makeHash())
		let range = keepValue(&runtime, runtime.makeRange(min: 1, max: 3))
		for value in [array, hash, range] {
			let outcome = runCodeKeepingResult(&runtime, code, [value])
			let item = try #require(outcome.returned)
			let content = runtime.heap.decont(item)
			#expect(item.isContainer)
			#expect(content == value)
		}
	}

	@Test(arguments: HeapMode.allCases)
	func theContainerOfAnAccessorStaysTheSame(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleSelfItem(&runtime)
		let list = keepValue(&runtime, runtime.makeList([.int(1), .int(2)]))
		let withList = try makeContainer(&runtime, holding: list)
		let withInt = try makeContainer(&runtime, holding: .int(7))
		let ofList = runCode(&runtime, code, [withList])
		let ofInt = runCode(&runtime, code, [withInt])
		#expect(ofList == .value(withList))
		#expect(ofInt == .value(withInt))
		let fault = assignFault(&runtime, .int(9), to: withInt)
		#expect(fault == nil)
		#expect(runtime.heap.decont(withInt) == .int(9))
	}

	@Test(arguments: HeapMode.allCases)
	func aValueThatCannotBeWalkedIsItsOwnItem(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleSelfItem(&runtime)
		let text = rootedString(&runtime, "text")
		let rangeType = Value.object(runtime.types.typeObject(of: .range))
		for value in [Value.int(5), .num(1.5), text, runtime.nilValue, rangeType] {
			let outcome = runCode(&runtime, code, [value])
			#expect(outcome == .value(value))
		}
	}

	@Test(arguments: HeapMode.allCases)
	func theItemKeepsItsListAlive(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleSelfItem(&runtime, inPlace: true)
		let list = runtime.makeList([.int(1), .int(2), .int(3)])
		let listRoot = keepAlive(&runtime.heap, list.ref)
		let outcome = runCodeKeepingResult(&runtime, code, [list])
		let item = try #require(outcome.returned)
		// Only the container holds the list from here on.
		runtime.heap.removePermanentRoot(listRoot)
		runtime.heap.collect()
		let alive = runtime.heap.isLiveObject(list.ref)
		let content = runtime.heap.decont(item)
		let elements = listElements(&runtime, content)
		#expect(alive)
		#expect(elements == [.int(1), .int(2), .int(3)])
	}
}
