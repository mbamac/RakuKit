// Tests of the values that are produced when they are asked for: the `Seq`
// a `gather` makes, the producer behind it and its `take`s, and ranges.
//
// The producers are code assembled here: a closure without parameters in
// which `take` is a call of the native routine of that name. Every test runs
// with the plain heap and with the stress heap, which collects before every
// allocation, so a producer that is not kept alive by its sequence, or a
// value that is not rooted, shows up at once.

import RakuKitCore
import Testing

// MARK: Helpers

/// What asking a sequence for a value came to.
private enum Fetched: Equatable {
	case value(Value)
	case end
	case fault(InternalFault)
}

private func fetch(_ runtime: inout Runtime, _ seq: Value, _ index: Int) -> Fetched {
	do throws(Raise) {
		let value = try runtime.seqValue(seq, at: index)
		return value.isAbsent ? .end : .value(value)
	} catch {
		return .fault(runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded"))
	}
}

private func takeRoutine(_ runtime: inout Runtime) throws -> NativeID {
	let found = runtime.findRoutine("take")
	return try #require(found, "routine take")
}

/// A producer that takes the values in turn. With `marking`, the capture 0
/// of its closure is a container that holds 1 before the first `take`, 2
/// before the second, and so on, so a test can see how far the code has run.
private func assembleTakes(_ runtime: inout Runtime, _ values: [Int64], marking: Bool = false) throws -> Value {
	let take = try takeRoutine(&runtime)
	var builder = CodeBuilder(name: "producer", parameterCount: 0)
	if marking {
		_ = builder.capture(register: Register(0))
	}
	let cell = builder.newRegister()
	let mark = builder.newRegister()
	let window = builder.newRegister()
	for (index, value) in values.enumerated() {
		if marking {
			builder.emitLoadCapture(cell, 0)
			builder.emitLoadInt(mark, Int64(index + 1))
			builder.emit(.assign, cell, mark)
		}
		builder.emitLoadInt(window, value)
		builder.emitCallNative(take, window, argumentCount: 1)
	}
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

/// A producer that takes 7 and then takes what the first `take` gave back.
private func assembleTakeOfTheResult(_ runtime: inout Runtime) throws -> Value {
	let take = try takeRoutine(&runtime)
	var builder = CodeBuilder(name: "producer", parameterCount: 0)
	let window = builder.newRegister()
	builder.emitLoadInt(window, 7)
	builder.emitCallNative(take, window, argumentCount: 1)
	builder.emitCallNative(take, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

/// A routine without parameters that takes one value.
private func assembleTakingRoutine(_ runtime: inout Runtime, value: Int64) throws -> Value {
	let code = try assembleTakes(&runtime, [value])
	return makeRootedClosure(&runtime, of: code.ref)
}

/// A producer that calls a routine, which takes, and then takes a value of its own.
private func assembleProducerCalling(_ runtime: inout Runtime, routine: Value, then value: Int64) throws -> Value {
	let take = try takeRoutine(&runtime)
	var builder = CodeBuilder(name: "producer", parameterCount: 0)
	let callee = builder.constant(rooted: routine)
	let window = builder.newRegister()
	builder.emit(.loadConst, window, callee)
	builder.emitCall(window, argumentCount: 0)
	builder.emitLoadInt(window, value)
	builder.emitCallNative(take, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

/// A producer that makes a sequence of its own from `inner`, takes that
/// sequence as a value, and then takes a value.
private func assembleProducerOfASequence(_ runtime: inout Runtime, inner: Value, then value: Int64) throws -> Value {
	let take = try takeRoutine(&runtime)
	let gather = runtime.findRoutine(Runtime.gatherRoutineName)
	let maker = try #require(gather, "routine \(Runtime.gatherRoutineName)")
	var builder = CodeBuilder(name: "outer producer", parameterCount: 0)
	let body = builder.constant(rooted: inner)
	let window = builder.newRegister()
	builder.emit(.loadConst, window, body)
	builder.emitCallNative(maker, window, argumentCount: 1)
	builder.emitCallNative(take, window, argumentCount: 1)
	builder.emitLoadInt(window, value)
	builder.emitCallNative(take, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

/// A producer that takes a value and then dies.
private func assembleProducerThatDies(_ runtime: inout Runtime, after value: Int64) throws -> Value {
	let take = try takeRoutine(&runtime)
	let die = try dieRoutine(&runtime)
	var builder = CodeBuilder(name: "producer", parameterCount: 0)
	let text = builder.constant(string: "boom")
	let window = builder.newRegister()
	builder.emitLoadInt(window, value)
	builder.emitCallNative(take, window, argumentCount: 1)
	builder.emit(.loadConst, window, text)
	builder.emitCallNative(die, window, argumentCount: 1)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

/// The `Seq` of a producer, rooted for good.
private func makeSeq(_ runtime: inout Runtime, _ code: Value, capturing captures: [Value] = []) -> Value {
	let closure = makeRootedClosure(&runtime, of: code.ref, capturing: captures)
	let made = runtime.makeGather(closure)
	return keepValue(&runtime, made)
}

// MARK: Producers

@Suite("Sequences: producers")
struct ProducerTests {
	@Test(arguments: HeapMode.allCases)
	func theValuesComeInTheOrderOfTheTakesAndThenTheSequenceEnds(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [10, 20, 30])
		let seq = makeSeq(&runtime, code)
		let isSeq = runtime.isSeq(seq)
		let first = fetch(&runtime, seq, 0)
		let second = fetch(&runtime, seq, 1)
		let third = fetch(&runtime, seq, 2)
		let past = fetch(&runtime, seq, 3)
		// What was produced is remembered.
		let again = fetch(&runtime, seq, 0)
		#expect(isSeq)
		#expect(first == .value(.int(10)))
		#expect(second == .value(.int(20)))
		#expect(third == .value(.int(30)))
		#expect(past == .end)
		#expect(again == .value(.int(10)))
	}

	@Test(arguments: HeapMode.allCases)
	func theCodeBetweenTakesRunsOnlyWhenTheNextValueIsAskedFor(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [10, 20, 30], marking: true)
		let container = try makeContainer(&runtime)
		let seq = makeSeq(&runtime, code, capturing: [container])
		let anyObject = Value.object(runtime.core.anyObject)
		let untouched = runtime.heap.decont(container)
		_ = fetch(&runtime, seq, 0)
		let afterFirst = runtime.heap.decont(container)
		_ = fetch(&runtime, seq, 1)
		let afterSecond = runtime.heap.decont(container)
		// Asking again for what exists does not run the producer.
		_ = fetch(&runtime, seq, 0)
		let afterRepeat = runtime.heap.decont(container)
		_ = fetch(&runtime, seq, 2)
		let afterThird = runtime.heap.decont(container)
		#expect(untouched == anyObject)
		#expect(afterFirst == .int(1))
		#expect(afterSecond == .int(2))
		#expect(afterRepeat == .int(2))
		#expect(afterThird == .int(3))
	}

	@Test(arguments: HeapMode.allCases)
	func takeGivesBackItsArgument(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakeOfTheResult(&runtime)
		let seq = makeSeq(&runtime, code)
		let first = fetch(&runtime, seq, 0)
		let second = fetch(&runtime, seq, 1)
		let past = fetch(&runtime, seq, 2)
		#expect(first == .value(.int(7)))
		#expect(second == .value(.int(7)))
		#expect(past == .end)
	}

	@Test(arguments: HeapMode.allCases)
	func aTakeInARoutineTheProducerCallsIsATakeOfTheProducer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try assembleTakingRoutine(&runtime, value: 5)
		let code = try assembleProducerCalling(&runtime, routine: routine, then: 6)
		let seq = makeSeq(&runtime, code)
		let first = fetch(&runtime, seq, 0)
		let second = fetch(&runtime, seq, 1)
		let past = fetch(&runtime, seq, 2)
		#expect(first == .value(.int(5)))
		#expect(second == .value(.int(6)))
		#expect(past == .end)
	}

	@Test(arguments: HeapMode.allCases)
	func aProducerInAProducerTakesForItself(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let innerCode = try assembleTakes(&runtime, [2, 3])
		let inner = makeRootedClosure(&runtime, of: innerCode.ref)
		let outerCode = try assembleProducerOfASequence(&runtime, inner: inner, then: 99)
		let outer = makeSeq(&runtime, outerCode)
		let firstOuter = fetch(&runtime, outer, 0)
		guard case .value(let innerSeq) = firstOuter else {
			Issue.record("the first value of the outer sequence is \(firstOuter)")
			return
		}
		let isSeq = runtime.isSeq(innerSeq)
		let innerFirst = fetch(&runtime, innerSeq, 0)
		let innerSecond = fetch(&runtime, innerSeq, 1)
		let innerPast = fetch(&runtime, innerSeq, 2)
		let outerSecond = fetch(&runtime, outer, 1)
		let outerPast = fetch(&runtime, outer, 2)
		#expect(isSeq)
		#expect(innerFirst == .value(.int(2)))
		#expect(innerSecond == .value(.int(3)))
		#expect(innerPast == .end)
		#expect(outerSecond == .value(.int(99)))
		#expect(outerPast == .end)
	}

	@Test(arguments: HeapMode.allCases)
	func anErrorOfTheProducerComesOutWhereTheValueThatNeedsItIsAskedFor(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleProducerThatDies(&runtime, after: 1)
		let seq = makeSeq(&runtime, code)
		let first = fetch(&runtime, seq, 0)
		let second = fetch(&runtime, seq, 1)
		#expect(first == .value(.int(1)))
		guard case .fault(let fault) = second else {
			Issue.record("the second value is \(second)")
			return
		}
		#expect(fault.typeName == "X::AdHoc")
		#expect(fault.message == "boom")
	}

	@Test(arguments: HeapMode.allCases)
	func aTakeOutsideAnyProducerIsAControlFlowError(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let take = try takeRoutine(&runtime)
		let forwarder = try assembleNativeForwarder(&runtime, take, argumentCount: 1)
		let outcome = runCode(&runtime, forwarder, [.int(1)])
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::ControlFlow")
		#expect(fault.message == "take without gather")
	}

	@Test(arguments: HeapMode.allCases)
	func manyProducersOneAfterAnotherAllWork(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [1, 2])
		let closure = makeRootedClosure(&runtime, of: code.ref)
		var count = 0
		while count < 200 {
			let scope = runtime.heap.openScope()
			let made = runtime.makeGather(closure)
			let seq = runtime.heap.keep(made)
			let first = fetch(&runtime, seq, 0)
			let second = fetch(&runtime, seq, 1)
			let past = fetch(&runtime, seq, 2)
			runtime.heap.closeScope(scope)
			#expect(first == .value(.int(1)))
			#expect(second == .value(.int(2)))
			#expect(past == .end)
			count += 1
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aSequenceThatIsLeftHalfWalkedAndForgottenIsCollected(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [10, 20, 30])
		let closure = makeRootedClosure(&runtime, of: code.ref)
		let scope = runtime.heap.openScope()
		let made = runtime.makeGather(closure)
		let seq = runtime.heap.keep(made)
		let first = fetch(&runtime, seq, 0)
		runtime.heap.closeScope(scope)
		let before = runtime.heap.statistics.finalizedPayloads
		runtime.heap.collect()
		runtime.heap.collect()
		let after = runtime.heap.statistics.finalizedPayloads
		#expect(first == .value(.int(10)))
		#expect(after >= before + 1)
	}

	@Test(arguments: HeapMode.allCases)
	func aSequenceThatIsKeptSurvivesCollectionsBetweenValues(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [10, 20, 30])
		let seq = makeSeq(&runtime, code)
		let first = fetch(&runtime, seq, 0)
		runtime.heap.collect()
		let second = fetch(&runtime, seq, 1)
		runtime.heap.collect()
		let third = fetch(&runtime, seq, 2)
		#expect(first == .value(.int(10)))
		#expect(second == .value(.int(20)))
		#expect(third == .value(.int(30)))
	}
}

// MARK: Ranges

struct RangeOperatorCase: Sendable, CustomTestStringConvertible {
	let routine: String
	let arguments: [Int64]
	let first: Int64
	let last: Int64

	var testDescription: String { "\(routine) \(arguments)" }
}

private let rangeOperatorCases: [RangeOperatorCase] = [
	RangeOperatorCase(routine: "infix:<..>", arguments: [1, 3], first: 1, last: 3),
	RangeOperatorCase(routine: "infix:<..^>", arguments: [1, 3], first: 1, last: 2),
	RangeOperatorCase(routine: "infix:<^..>", arguments: [1, 3], first: 2, last: 3),
	RangeOperatorCase(routine: "infix:<^..^>", arguments: [1, 4], first: 2, last: 3),
	RangeOperatorCase(routine: "prefix:<^>", arguments: [3], first: 0, last: 2),
]

/// The elements of a list value, read as numbers.
private func numbers(_ runtime: inout Runtime, _ list: Value) -> [Int64] {
	var result: [Int64] = []
	let count = runtime.heap.listCount(list.ref)
	var index = 0
	while index < count {
		let slot = runtime.heap.listSlot(list.ref, Int64(index))
		result.append(runtime.heap.decont(slot).intValue)
		index += 1
	}
	return result
}

@Suite("Sequences: ranges")
struct RangeTests {
	@Test(arguments: rangeOperatorCases, HeapMode.allCases)
	func anOperatorMakesARangeWithTheEndsItLeavesIn(testCase: RangeOperatorCase, mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.findRoutine(testCase.routine)
		let routine = try #require(found, "\(testCase.routine)")
		let forwarder = try assembleNativeForwarder(&runtime, routine, argumentCount: testCase.arguments.count)
		let outcome = runCodeKeepingResult(&runtime, forwarder, testCase.arguments.map { Value.int($0) })
		let range = try #require(outcome.returned, "\(testCase)")
		let isRange = runtime.isRange(range)
		let first = runtime.rangeFirst(range.ref)
		let last = runtime.rangeLast(range.ref)
		#expect(isRange)
		#expect(first == testCase.first)
		#expect(last == testCase.last)
	}

	@Test(arguments: HeapMode.allCases)
	func aRangeMadeFromSwiftKeepsItsEndsAndFlags(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let plain = runtime.makeRange(min: 1, max: 3)
		keepValue(&runtime, plain)
		let both = runtime.makeRange(min: 1, max: 3, flags: [.excludesMin, .excludesMax])
		keepValue(&runtime, both)
		let open = runtime.makeRange(min: 5, max: nil)
		keepValue(&runtime, open)
		let plainFirst = runtime.rangeFirst(plain.ref)
		let plainLast = runtime.rangeLast(plain.ref)
		let plainFlags = runtime.rangeFlags(plain.ref)
		let bothFirst = runtime.rangeFirst(both.ref)
		let bothLast = runtime.rangeLast(both.ref)
		let bothFlags = runtime.rangeFlags(both.ref)
		let openFirst = runtime.rangeFirst(open.ref)
		let openLast = runtime.rangeLast(open.ref)
		#expect(plainFirst == 1)
		#expect(plainLast == 3)
		#expect(plainFlags == [])
		#expect(bothFirst == 2)
		#expect(bothLast == 2)
		#expect(bothFlags == [.excludesMin, .excludesMax])
		#expect(openFirst == 5)
		#expect(openLast == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func reifyGivesTheNumbersOfARangeAndNothingForAnEmptyOne(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let range = runtime.makeRange(min: 1, max: 3)
		keepValue(&runtime, range)
		let empty = runtime.makeRange(min: 3, max: 1)
		keepValue(&runtime, empty)
		let listed = try runtime.reify(range)
		keepValue(&runtime, listed)
		let none = try runtime.reify(empty)
		keepValue(&runtime, none)
		let listedNumbers = numbers(&runtime, listed)
		let noneNumbers = numbers(&runtime, none)
		#expect(listedNumbers == [1, 2, 3])
		#expect(noneNumbers == [])
	}

	@Test(arguments: HeapMode.allCases)
	func reifyOfARangeWithoutAnEndIsALazyListError(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let open = runtime.makeRange(min: 1, max: nil)
		keepValue(&runtime, open)
		do throws(Raise) {
			_ = try runtime.reify(open)
			Issue.record("reifying a range without an end did not fail")
		} catch {
			let fault = runtime.takeFault()
			#expect(fault?.typeName == "X::Cannot::Lazy")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func reifyOfASequenceRunsTheProducerToTheEnd(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [4, 5, 6])
		let seq = makeSeq(&runtime, code)
		let listed = try runtime.reify(seq)
		keepValue(&runtime, listed)
		let listedNumbers = numbers(&runtime, listed)
		#expect(listedNumbers == [4, 5, 6])
	}

	@Test(arguments: HeapMode.allCases)
	func twoStringsGiveARangeThatListsTheStringsBetweenThemAndFractionsKeepTheirEnds(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.findRoutine("infix:<..>")
		let routine = try #require(found)
		let forwarder = try assembleNativeForwarder(&runtime, routine, argumentCount: 2)
		let low = rootedString(&runtime, "a")
		let high = rootedString(&runtime, "e")
		let text = runCodeKeepingResult(&runtime, forwarder, [low, high])
		let fraction = runCodeKeepingResult(&runtime, forwarder, [.num(1.5), .int(3)])
		let range = try #require(text.returned)
		// The value is a range that keeps its ends as they were given; the
		// strings between them are what reifying it gives.
		let isRange = runtime.isRange(range)
		let isIntegerRange = runtime.isIntegerRange(range.ref)
		let lowerEnd = runtime.heap.string(of: runtime.heap.decont(runtime.rangeLowerEnd(range.ref)))
		let upperEnd = runtime.heap.string(of: runtime.heap.decont(runtime.rangeUpperEnd(range.ref)))
		#expect(isRange)
		#expect(!isIntegerRange)
		#expect(lowerEnd == "a")
		#expect(upperEnd == "e")
		let list = try runtime.reify(range)
		keepValue(&runtime, list)
		var strings: [String] = []
		let count = runtime.heap.listCount(list.ref)
		var index = 0
		while index < count {
			let slot = runtime.heap.listSlot(list.ref, Int64(index))
			strings.append(runtime.heap.string(of: runtime.heap.decont(slot)))
			index += 1
		}
		#expect(text.failure == nil)
		#expect(strings == ["a", "b", "c", "d", "e"])
		#expect(fraction.failure == nil)
		let fractionRange = try #require(fraction.returned)
		let fractionIsRange = runtime.isRange(fractionRange)
		let fractionIsIntegerRange = runtime.isIntegerRange(fractionRange.ref)
		#expect(fractionIsRange)
		#expect(!fractionIsIntegerRange)
	}

	@Test(arguments: HeapMode.allCases)
	func aRangeToWhateverHasNoLastNumber(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let found = runtime.findRoutine("infix:<..>")
		let routine = try #require(found)
		let forwarder = try assembleNativeForwarder(&runtime, routine, argumentCount: 2)
		let whatever = Value.object(runtime.types.typeObject(of: .whatever))
		let outcome = runCodeKeepingResult(&runtime, forwarder, [.int(1), whatever])
		let range = try #require(outcome.returned)
		let isRange = runtime.isRange(range)
		let last = runtime.rangeLast(range.ref)
		#expect(isRange)
		#expect(last == nil)
	}
}
