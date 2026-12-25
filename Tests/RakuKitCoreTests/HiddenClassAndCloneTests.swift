// Tests of hidden classes, which a call handed on passes by, and of clones of
// closures that give a marked capture a new, empty container.
//
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

/// Which classes of a chain of three are hidden, and what a `callsame` from
/// the last class then gives.
struct HiddenCase: Sendable, CustomTestStringConvertible {
	/// The classes declared `is hidden`, by their number (0 is the root).
	var hidden: [Int]
	/// The class of number 1 or 0 the last class hides.
	var hides: [Int]
	/// The digits of the methods that ran, the last one rightmost.
	var expected: Int64
	var name: String

	var testDescription: String { name }
}

// Every method returns ten times what `callsame` gave plus its digit; with
// nothing left, `callsame` counts as 0. The classes are 1, 2 and 3 from the
// root.
private let hiddenCases = [
	HiddenCase(hidden: [], hides: [], expected: 123, name: "nothing hidden"),
	HiddenCase(hidden: [1], hides: [], expected: 13, name: "the middle class is hidden"),
	HiddenCase(hidden: [], hides: [1], expected: 13, name: "the last class hides the middle one"),
	HiddenCase(hidden: [0], hides: [], expected: 23, name: "the root is hidden"),
	HiddenCase(hidden: [0, 1], hides: [], expected: 3, name: "nothing is left"),
	HiddenCase(hidden: [1], hides: [0], expected: 3, name: "both ways together"),
]

// A method `(Owner:)` that hands the call on and adds its digit behind.
private func chainedMethod(_ runtime: inout Runtime, _ owner: TypeID, _ digit: Int64) throws -> Value {
	var builder = CodeBuilder(name: "m", parameterCount: 2)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.declareParameter(0, name: "self", type: owner)
	var record = ParameterInfo(name: "", type: .any)
	record.kind = .arguments
	record.isOptional = true
	builder.declareParameter(1, record)
	let found = runtime.findRoutine(Runtime.redispatchRoutineName)
	let native = try #require(found)
	let window = builder.newRegisters(2)
	let result = builder.newRegister()
	let next = builder.newRegister()
	let hasNext = builder.newLabel()
	let done = builder.newLabel()
	builder.emitLoadInt(window, RedispatchWord.callsame.rawValue)
	builder.emitCallNative(native, window, argumentCount: 1)
	builder.emitJump(.jumpIfDefined, window, to: hasNext)
	builder.emitLoadInt(next, 0)
	builder.emitJump(to: done)
	builder.bind(hasNext)
	builder.emitCall(window, argumentCount: 0)
	builder.emit(.move, next, window)
	builder.bind(done)
	builder.emit(.mulImm, result, next, immediate: 10)
	builder.emit(.addImm, result, result, immediate: Int(digit))
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// Three classes in a line, each with a method `m`.
private func chain(_ runtime: inout Runtime) throws -> [TypeID] {
	var types: [TypeID] = []
	for digit in 1...3 {
		let type = try runtime.declareClass(name: "C\(digit)", parents: types.last.map { [$0] } ?? [])
		try runtime.addCodeMethod("m", to: type, try chainedMethod(&runtime, type, Int64(digit)))
		runtime.composeClass(type)
		types.append(type)
	}
	return types
}

// Code that returns its capture of number `index` out of two.
private func captureReader(_ runtime: inout Runtime, renewed: [Int], _ index: Int) throws -> Value {
	var builder = CodeBuilder(name: "reader \(index)", parameterCount: 0)
	_ = builder.capture(register: Register(0))
	_ = builder.capture(register: Register(1))
	for marked in renewed {
		builder.renewCaptureOnClone(marked)
	}
	let cell = builder.newRegister()
	builder.emitLoadCapture(cell, index)
	builder.emit(.ret, cell)
	return try assembleCode(&runtime, builder)
}

/// The kinds of container a marked capture can hold.
enum CapturedKind: CaseIterable, Sendable {
	case scalar
	case array
	case hash
}

@Suite("Hidden classes and clones with renewed captures")
struct HiddenClassAndCloneTests {
	// MARK: Hidden classes

	@Test(arguments: HeapMode.allCases, hiddenCases)
	func aCallHandedOnPassesHiddenClassesBy(mode: HeapMode, testCase: HiddenCase) throws {
		var runtime = try makeVMRuntime(mode)
		let types = try chain(&runtime)
		for index in testCase.hidden {
			runtime.setClassHidden(types[index])
		}
		for index in testCase.hides {
			runtime.hide(types[index], in: types[2])
		}
		let object = try madeInstance(&runtime, types[2])
		let outcome = methodOutcome(&runtime, "m", on: object)
		#expect(outcome.returned == .int(testCase.expected))
	}

	@Test(arguments: HeapMode.allCases)
	func aPlainCallStillFindsTheMethodsOfAHiddenClass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let types = try chain(&runtime)
		runtime.setClassHidden(types[1])
		let object = try madeInstance(&runtime, types[1])
		let outcome = methodOutcome(&runtime, "m", on: object)
		let hidden = runtime.isClassHidden(types[1])
		let other = runtime.isClassHidden(types[0])
		#expect(hidden)
		#expect(!other)
		// The hidden class runs; it hands on to the root.
		#expect(outcome.returned == .int(12))
	}

	@Test(arguments: HeapMode.allCases)
	func theLinearizationWithoutHiddenClassesLeavesBothKindsOut(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let types = try chain(&runtime)
		let all = runtime.types.unhiddenLinearization(of: types[2])
		runtime.setClassHidden(types[0])
		runtime.hide(types[1], in: types[2])
		let left = runtime.types.unhiddenLinearization(of: types[2])
		let ofParent = runtime.types.unhiddenLinearization(of: types[1])
		#expect(all == [types[2], types[1], types[0], .any, .mu])
		#expect(left == [types[2], .any, .mu])
		// What the last class hides is not hidden from its parents.
		#expect(ofParent == [types[1], .any, .mu])
	}

	// MARK: Renewed captures

	@Test(arguments: HeapMode.allCases, CapturedKind.allCases)
	func aCloneGetsAnEmptyContainerForAMarkedCapture(mode: HeapMode, kind: CapturedKind) throws {
		var runtime = try makeVMRuntime(mode)
		let held: Value
		switch kind {
		case .scalar:
			held = try makeContainer(&runtime, holding: .int(5))
		case .array:
			held = keepValue(&runtime, runtime.makeArray())
			try runtime.arrayPush(held, .int(5))
		case .hash:
			held = keepValue(&runtime, runtime.makeHash())
			try runtime.hashStore(held.ref, key: "k", .int(5))
		}
		let shared = try makeContainer(&runtime, holding: .int(6))
		let first = try captureReader(&runtime, renewed: [0], 0)
		let second = try captureReader(&runtime, renewed: [0], 1)
		let reader = makeRootedClosure(&runtime, of: first.ref, capturing: [held, shared])
		let other = makeRootedClosure(&runtime, of: second.ref, capturing: [held, shared])
		let readerCopy = keepValue(&runtime, runtime.cloneClosure(reader.ref))
		let otherCopy = keepValue(&runtime, runtime.cloneClosure(other.ref))
		let fresh = runtime.heap.capture(0, of: readerCopy.ref)
		let kept = runtime.heap.capture(1, of: otherCopy.ref)
		let original = runtime.heap.capture(0, of: reader.ref)
		#expect(fresh != held)
		#expect(original == held)
		#expect(kept == shared)
		switch kind {
		case .scalar:
			let sameDescriptor =
				runtime.heap.field(fresh.ref, ScalarLayout.descriptor) == runtime.heap.field(held.ref, ScalarLayout.descriptor)
			let value = runtime.heap.decont(fresh)
			let any = typeValue(&runtime, .any)
			let before = runtime.heap.decont(held)
			#expect(sameDescriptor)
			#expect(value == any)
			#expect(before == .int(5))
		case .array:
			let isList = runtime.heap.isList(fresh)
			let count = runtime.heap.listCount(fresh.ref)
			let before = runtime.heap.listCount(held.ref)
			#expect(isList)
			#expect(count == 0)
			#expect(before == 1)
		case .hash:
			let isHash = runtime.heap.isHash(fresh)
			let count = runtime.heap.hashCount(fresh.ref)
			let before = runtime.heap.hashCount(held.ref)
			#expect(isHash)
			#expect(count == 0)
			#expect(before == 1)
		}
	}
}
