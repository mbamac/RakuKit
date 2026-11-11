// Tests of the fallback method of a type: what answers for a method the type
// and its ancestors do not have. `Nil` has one, so that a method called on
// `Nil` gives `Nil` again.

import RakuKitCore
import Testing

// Calls a method and returns the failure, or nil when it succeeded.
private func methodFault(_ runtime: inout Runtime, _ name: String, on value: Value, _ arguments: [Value] = []) -> InternalFault? {
	let symbol = runtime.symbols.intern(name)
	do throws(Raise) {
		_ = try runtime.callMethod(symbol, on: value, arguments)
		return nil
	} catch {
		return runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
	}
}

// (receiver) -> receiver.name()
private func assembleMethodCall(_ runtime: inout Runtime, method: String) throws -> Value {
	let symbol = runtime.symbols.intern(method)
	var builder = CodeBuilder(name: "call \(method)", parameterCount: 1)
	let name = builder.constant(symbol: symbol)
	let window = builder.newRegister()
	builder.emit(.move, window, builder.parameter(0))
	builder.emitCallMethod(name, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

@Suite("Fallback methods")
struct MethodFallbackTests {
	@Test(arguments: HeapMode.allCases)
	func aMethodCalledOnNilGivesNil(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let nilValue = runtime.nilValue
		let bare = try invokeMethod(&runtime, "nonesuch", on: nilValue)
		let withArguments = try invokeMethod(&runtime, "nonesuch", on: nilValue, [.int(1), .int(2)])
		let chained = try invokeMethod(&runtime, "other", on: bare)
		let symbol = runtime.symbols.intern("nonesuch")
		let entry = runtime.findMethod(symbol, on: nilValue)
		let pending = runtime.takeFault()
		#expect(bare == nilValue)
		#expect(withArguments == nilValue)
		#expect(chained == nilValue)
		#expect(entry.isPresent)
		#expect(pending == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func theCallInstructionFindsTheFallbackToo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let caller = try assembleMethodCall(&runtime, method: "nonesuch")
		let nilValue = runtime.nilValue
		let outcome = runCode(&runtime, caller, [nilValue])
		#expect(outcome == .value(nilValue))
	}

	@Test func aTypeWithoutAFallbackStillLacksTheMethod() throws {
		var runtime = try makeVMRuntime(.plain)
		let fault = methodFault(&runtime, "nonesuch", on: .int(5))
		let symbol = runtime.symbols.intern("nonesuch")
		let entry = runtime.findMethod(symbol, on: .int(5))
		#expect(fault?.code == .methodNotFound)
		#expect(fault?.typeName == "X::Method::NotFound")
		#expect(!entry.isPresent)
	}

	@Test(arguments: HeapMode.allCases)
	func theMethodsNilHasStayTheirOwn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let nilValue = runtime.nilValue
		let defined = try invokeMethod(&runtime, "defined", on: nilValue)
		let what = try invokeMethod(&runtime, "WHAT", on: nilValue)
		#expect(defined == .bool(false))
		#expect(what == nilValue)
	}

	@Test(arguments: HeapMode.allCases)
	func aRealMethodBeatsTheFallback(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		runtime.addMethod("elems", to: .nilType) { (_: inout Runtime, _: Arguments) throws(Raise) -> Value in
			.int(1)
		}
		let nilValue = runtime.nilValue
		let real = try invokeMethod(&runtime, "elems", on: nilValue)
		let other = try invokeMethod(&runtime, "nonesuch", on: nilValue)
		#expect(real == .int(1))
		#expect(other == nilValue)
	}

	@Test(arguments: HeapMode.allCases)
	func aFallbackIsInheritedAndTheNearestOneAnswers(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try runtime.defineType(name: "Parent", parents: [.any])
		let child = try runtime.defineType(name: "Child", parents: [parent])
		let grandchild = try runtime.defineType(name: "Grandchild", parents: [child])
		let unrelated = try runtime.defineType(name: "Unrelated", parents: [.any])
		runtime.setFallbackMethod(of: parent) { (_: inout Runtime, _: Arguments) throws(Raise) -> Value in
			.int(42)
		}
		runtime.setFallbackMethod(of: child) { (_: inout Runtime, _: Arguments) throws(Raise) -> Value in
			.int(43)
		}
		let ofParent = makeInstance(&runtime, of: parent)
		let ofChild = makeInstance(&runtime, of: child)
		let ofGrandchild = makeInstance(&runtime, of: grandchild)
		let ofUnrelated = makeInstance(&runtime, of: unrelated)
		let fromParent = try invokeMethod(&runtime, "nonesuch", on: ofParent)
		let fromChild = try invokeMethod(&runtime, "nonesuch", on: ofChild)
		let fromGrandchild = try invokeMethod(&runtime, "nonesuch", on: ofGrandchild)
		let lacking = methodFault(&runtime, "nonesuch", on: ofUnrelated)
		#expect(fromParent == .int(42))
		#expect(fromChild == .int(43))
		#expect(fromGrandchild == .int(43))
		#expect(lacking?.code == .methodNotFound)
	}

	@Test(arguments: HeapMode.allCases)
	func theFallbackGetsTheInvocantAndTheArgumentsOfTheCall(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let box = try runtime.defineType(name: "Box", parents: [.any])
		runtime.setFallbackMethod(of: box) { (_: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			.int(Int64(arguments.count))
		}
		let instance = makeInstance(&runtime, of: box)
		let none = try invokeMethod(&runtime, "anything", on: instance)
		let two = try invokeMethod(&runtime, "anything", on: instance, [.int(1), .int(2)])
		#expect(none == .int(1))
		#expect(two == .int(3))
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodAddedLaterIsFoundInsteadOfWhatTheCacheRemembered(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let parent = try runtime.defineType(name: "Parent", parents: [.any])
		let child = try runtime.defineType(name: "Child", parents: [parent])
		runtime.setFallbackMethod(of: parent) { (_: inout Runtime, _: Arguments) throws(Raise) -> Value in
			.int(42)
		}
		let instance = makeInstance(&runtime, of: child)
		let first = try invokeMethod(&runtime, "pick", on: instance)
		let again = try invokeMethod(&runtime, "pick", on: instance)
		runtime.addMethod("pick", to: parent) { (_: inout Runtime, _: Arguments) throws(Raise) -> Value in
			.int(7)
		}
		let afterwards = try invokeMethod(&runtime, "pick", on: instance)
		#expect(first == .int(42))
		#expect(again == .int(42))
		#expect(afterwards == .int(7))
	}

	@Test(arguments: HeapMode.allCases)
	func aFallbackSetLaterIsFoundInsteadOfTheMissRememberedByTheCache(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let box = try runtime.defineType(name: "Box", parents: [.any])
		let instance = makeInstance(&runtime, of: box)
		let before = methodFault(&runtime, "pick", on: instance)
		let beforeAgain = methodFault(&runtime, "pick", on: instance)
		runtime.setFallbackMethod(of: box) { (_: inout Runtime, _: Arguments) throws(Raise) -> Value in
			.int(5)
		}
		let after = try invokeMethod(&runtime, "pick", on: instance)
		#expect(before?.code == .methodNotFound)
		#expect(beforeAgain?.code == .methodNotFound)
		#expect(after == .int(5))
	}

	@Test func aFallbackThatFailsFailsTheCall() throws {
		var runtime = try makeVMRuntime(.plain)
		let box = try runtime.defineType(name: "Box", parents: [.any])
		runtime.setFallbackMethod(of: box) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			throw inner.raise(.adHoc, "from the fallback")
		}
		let instance = makeInstance(&runtime, of: box)
		let fault = methodFault(&runtime, "anything", on: instance)
		#expect(fault?.typeName == "X::AdHoc")
		#expect(fault?.message == "from the fallback")
	}

	@Test func theTableTakesAFallbackDirectly() throws {
		var runtime = try makeVMRuntime(.plain)
		let box = try runtime.defineType(name: "Box", parents: [.any])
		let id = runtime.natives.register(name: "Box.FALLBACK") { (_: inout Runtime, _: Arguments) throws(Raise) -> Value in
			.int(11)
		}
		runtime.types.setFallback(.nativeFunction(id), for: box)
		let instance = makeInstance(&runtime, of: box)
		let result = try invokeMethod(&runtime, "anything", on: instance)
		#expect(result == .int(11))
	}
}
