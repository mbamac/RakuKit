// Tests of who may read the values of a `Seq`: the one reader a `Seq` has
// (`claimSeq`), the readers that only look and leave the values where they
// are (`keepSeq`), a `Seq` that was made consumed, and the objects of the
// program that are read as iterators (`isForeignIterator`,
// `walker(ofIterator:)`, `makeSeq(overIterator:)`).
//
// The producers are code assembled here: a closure without parameters in
// which `take` is a call of the native routine of that name. The iterator
// of the program is an instance of a type with a native method
// `pull-one` that counts its calls. Every test runs with the plain heap and
// with the stress heap, which collects before every allocation, so a value
// that is not rooted shows up at once. The runtime is read into a local
// before the expectation, as the macros of the framework take no runtime.

import RakuKitCore
import Testing

// MARK: Helpers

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

/// The `Seq` of a producer, rooted for good.
private func makeGatherSeq(_ runtime: inout Runtime, _ code: Value, capturing captures: [Value] = []) -> Value {
	let closure = makeRootedClosure(&runtime, of: code.ref, capturing: captures)
	let made = runtime.makeGather(closure)
	return keepValue(&runtime, made)
}

/// A range, rooted for good.
private func rootedRange(_ runtime: inout Runtime, _ lower: Int64, _ upper: Int64?) -> Value {
	let made = runtime.makeRange(min: lower, max: upper)
	return keepValue(&runtime, made)
}

/// The `Seq` over an iterator object of the program, rooted for good.
private func rootedIteratorSeq(_ runtime: inout Runtime, _ iterator: Value) throws -> Value {
	let made = try runtime.makeSeq(overIterator: iterator)
	return keepValue(&runtime, made)
}

/// A `Seq` that takes the values 10, 20 and 30, rooted.
private func makeTenTwentyThirty(_ runtime: inout Runtime) throws -> Value {
	let code = try assembleTakes(&runtime, [10, 20, 30])
	return makeGatherSeq(&runtime, code)
}

/// What a call that may refuse came to: it passed, or the class and the
/// text of what it threw.
private enum Refusal: Equatable {
	case passed
	case refused(typeName: String, message: String)
	case other(String)
}

private func attempt(_ runtime: inout Runtime, _ body: (inout Runtime) throws -> Void) -> Refusal {
	do {
		try body(&runtime)
		return .passed
	} catch {
		guard let fault = runtime.takeFault() else {
			return .other("no failure was recorded")
		}
		return .refused(typeName: fault.typeName, message: fault.message)
	}
}

private let consumedRefusal = Refusal.refused(
	typeName: "X::Seq::Consumed",
	message: "The iterator of this Seq is already in use/consumed by another Seq (you\n"
		+ "might solve this by adding .cache on usages of the Seq, or by assigning\n"
		+ "the Seq into an array)")

/// The value of a sequence at an index, or `nil` past its end.
private func seqItem(_ runtime: inout Runtime, _ seq: Value, _ index: Int) throws -> Value? {
	let value = try runtime.seqValue(seq, at: index)
	return value.isAbsent ? nil : value
}

/// What the method `pull-one` of an instance does: counts its calls, gives
/// the numbers from 1 to `limit`, and then the end marker.
private final class Puller {
	var next: Int64 = 1
	let limit: Int64
	var calls = 0
	/// The call, counted from 1, at which the method fails.
	var failsAt: Int? = nil
	/// The call, counted from 1, at which the method gives a slip of two numbers.
	var slipsAt: Int? = nil

	init(limit: Int64) {
		self.limit = limit
	}
}

/// An instance of a new type whose method `pull-one` is the puller's, and
/// whose method `is-lazy`, when `lazy` is given, answers it; rooted.
private func makeCounter(_ runtime: inout Runtime, _ puller: Puller, name: String = "Counter", lazy: Bool? = nil) throws -> Value {
	let type = try runtime.defineType(name: name, parents: [.any])
	runtime.addMethod("pull-one", to: type) { (runtime: inout Runtime, _: Arguments) throws(Raise) -> Value in
		puller.calls += 1
		if puller.failsAt == puller.calls {
			throw runtime.raise(.adHoc, "boom")
		}
		if puller.slipsAt == puller.calls {
			return runtime.makeList([.int(1), .int(2)], type: .slip)
		}
		if puller.next > puller.limit {
			return runtime.iterationEnd
		}
		defer { puller.next += 1 }
		return .int(puller.next)
	}
	if let lazy {
		runtime.addMethod("is-lazy", to: type) { _, _ in .bool(lazy) }
	}
	return makeInstance(&runtime, of: type)
}

/// A routine of the core called by name with the given arguments.
private func callRoutine(_ runtime: inout Runtime, _ name: String, _ arguments: [Value]) throws -> RunOutcome {
	let found = runtime.findRoutine(name)
	let native = try #require(found, "routine \(name)")
	let forwarder = try assembleNativeForwarder(&runtime, native, argumentCount: arguments.count)
	return runCodeKeepingResult(&runtime, forwarder, arguments)
}

// MARK: One reader

@Suite("Seq: the one reader and the readers that only look")
struct SeqReaderTests {
	@Test(arguments: HeapMode.allCases)
	func aSeqIsTakenByItsFirstReaderAndRefusesTheSecond(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seq = try makeTenTwentyThirty(&runtime)
		let before = runtime.isConsumedSeq(seq)
		let first = attempt(&runtime) { try $0.claimSeq(seq) }
		let after = runtime.isConsumedSeq(seq)
		let second = attempt(&runtime) { try $0.claimSeq(seq) }
		#expect(!before)
		#expect(first == .passed)
		#expect(after)
		#expect(second == consumedRefusal)
	}

	@Test(arguments: HeapMode.allCases)
	func aSeqWhoseValuesAreKeptIsTakenAnyNumberOfTimes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seq = try makeTenTwentyThirty(&runtime)
		let kept = attempt(&runtime) { try $0.keepSeq(seq) }
		let isKept = runtime.isKeptSeq(seq)
		let isConsumed = runtime.isConsumedSeq(seq)
		var claims: [Refusal] = []
		for _ in 0..<3 {
			claims.append(attempt(&runtime) { try $0.claimSeq(seq) })
		}
		let keptAgain = attempt(&runtime) { try $0.keepSeq(seq) }
		let stillConsumed = runtime.isConsumedSeq(seq)
		#expect(kept == .passed)
		#expect(isKept)
		#expect(!isConsumed)
		#expect(claims == [.passed, .passed, .passed])
		#expect(keptAgain == .passed)
		#expect(!stillConsumed)
	}

	@Test(arguments: HeapMode.allCases)
	func aSeqThatWasTakenCannotBeKeptAnymore(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seq = try makeTenTwentyThirty(&runtime)
		let claimed = attempt(&runtime) { try $0.claimSeq(seq) }
		let kept = attempt(&runtime) { try $0.keepSeq(seq) }
		let isKept = runtime.isKeptSeq(seq)
		#expect(claimed == .passed)
		#expect(kept == consumedRefusal)
		#expect(!isKept)
	}

	@Test(arguments: HeapMode.allCases)
	func everythingThatIsNoSeqPassesBothCalls(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let range = rootedRange(&runtime, 1, 3)
		var results: [Refusal] = []
		for value in [Value.int(1), .bool(true), runtime.nilValue, range] {
			results.append(attempt(&runtime) { try $0.claimSeq(value) })
			results.append(attempt(&runtime) { try $0.keepSeq(value) })
		}
		var anyConsumed = false
		var anyKept = false
		for value in [Value.int(1), runtime.nilValue, range] {
			anyConsumed = anyConsumed || runtime.isConsumedSeq(value)
			anyKept = anyKept || runtime.isKeptSeq(value)
		}
		#expect(results == Array(repeating: Refusal.passed, count: 8))
		#expect(!anyConsumed)
		#expect(!anyKept)
	}

	@Test(arguments: HeapMode.allCases)
	func reifyTakesTheSeqAndAskingHowFarItReachesDoesNot(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seq = try makeTenTwentyThirty(&runtime)
		let reach = runtime.reach(of: seq)
		let refusedLazy = attempt(&runtime) { try $0.refuseLazy(seq, "list") }
		let consumedByAsking = runtime.isConsumedSeq(seq)
		var reified: Value = .absent
		let first = attempt(&runtime) {
			let made = try $0.reify(seq)
			reified = keepValue(&$0, made)
		}
		let second = attempt(&runtime) { _ = try $0.reify(seq) }
		let elements = listElements(&runtime, reified)
		#expect(reach == .unreified)
		#expect(refusedLazy == .passed)
		#expect(!consumedByAsking)
		#expect(first == .passed)
		#expect(elements == [.int(10), .int(20), .int(30)])
		#expect(second == consumedRefusal)
	}

	@Test(arguments: HeapMode.allCases)
	func theFirstElementsAreLookedAtAnyNumberOfTimes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seq = try makeTenTwentyThirty(&runtime)
		var counts: [Int] = []
		let first = attempt(&runtime) { counts.append(try $0.firstElements(of: seq, 2)) }
		let second = attempt(&runtime) { counts.append(try $0.firstElements(of: seq, 3)) }
		let kept = runtime.isKeptSeq(seq)
		let consumed = runtime.isConsumedSeq(seq)
		#expect(first == .passed)
		#expect(second == .passed)
		#expect(counts == [2, 3])
		#expect(kept)
		#expect(!consumed)
	}

	@Test(arguments: HeapMode.allCases)
	func aSeqThatWasMadeConsumedRefusesEveryReader(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = runtime.makeConsumedSeq()
		let seq = keepValue(&runtime, made)
		let isSeq = runtime.isSeq(seq)
		let isConsumed = runtime.isConsumedSeq(seq)
		let reified = attempt(&runtime) { _ = try $0.reify(seq) }
		let claimed = attempt(&runtime) { try $0.claimSeq(seq) }
		let kept = attempt(&runtime) { try $0.keepSeq(seq) }
		#expect(isSeq)
		#expect(isConsumed)
		#expect(reified == consumedRefusal)
		#expect(claimed == consumedRefusal)
		#expect(kept == consumedRefusal)
	}

	@Test(arguments: HeapMode.allCases)
	func theListOfAKeptSeqIsTheSameObjectEveryTime(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seq = try makeTenTwentyThirty(&runtime)
		try runtime.keepSeq(seq)
		let firstMade = try runtime.consumingList(of: seq)
		let first = keepValue(&runtime, firstMade)
		let secondMade = try runtime.consumingList(of: seq)
		let second = keepValue(&runtime, secondMade)
		let cachedMade = try runtime.cachedList(of: seq)
		let cached = keepValue(&runtime, cachedMade)
		#expect(first == second)
		#expect(first == cached)
	}

	@Test(arguments: HeapMode.allCases)
	func theListOfASeqThatWasNotKeptTakesIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seq = try makeTenTwentyThirty(&runtime)
		var list: Value = .absent
		let first = attempt(&runtime) {
			let made = try $0.consumingList(of: seq)
			list = keepValue(&$0, made)
		}
		let second = attempt(&runtime) { _ = try $0.consumingList(of: seq) }
		try runtime.forceWhole(list, "list")
		let elements = listElements(&runtime, list)
		#expect(first == .passed)
		#expect(second == consumedRefusal)
		#expect(elements == [.int(10), .int(20), .int(30)])
	}

	@Test(arguments: HeapMode.allCases)
	func drainRunsTheProducerOfASeqNobodyTookAndTakesIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let container = try makeContainer(&runtime)
		let code = try assembleTakes(&runtime, [10, 20, 30], marking: true)
		let seq = makeGatherSeq(&runtime, code, capturing: [container])
		let drained = attempt(&runtime) { try $0.drain(seq) }
		let marked = runtime.heap.decont(container)
		let isConsumed = runtime.isConsumedSeq(seq)
		#expect(drained == .passed)
		#expect(marked == .int(3))
		#expect(isConsumed)
	}

	@Test(arguments: HeapMode.allCases)
	func drainLeavesASeqAlonethatAReaderTookOrThatIsKept(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let untouched = Value.object(runtime.core.anyObject)
		let takenContainer = try makeContainer(&runtime)
		let takenCode = try assembleTakes(&runtime, [10, 20, 30], marking: true)
		let taken = makeGatherSeq(&runtime, takenCode, capturing: [takenContainer])
		try runtime.claimSeq(taken)
		let keptContainer = try makeContainer(&runtime)
		let keptCode = try assembleTakes(&runtime, [10, 20, 30], marking: true)
		let kept = makeGatherSeq(&runtime, keptCode, capturing: [keptContainer])
		try runtime.keepSeq(kept)
		let drainedTaken = attempt(&runtime) { try $0.drain(taken) }
		let drainedKept = attempt(&runtime) { try $0.drain(kept) }
		let takenMark = runtime.heap.decont(takenContainer)
		let keptMark = runtime.heap.decont(keptContainer)
		#expect(drainedTaken == .passed)
		#expect(drainedKept == .passed)
		#expect(takenMark == untouched)
		#expect(keptMark == untouched)
	}

	@Test(arguments: HeapMode.allCases)
	func theMessageOfTheFailureIsInThreeLines(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		_ = runtime.seqConsumed()
		let pending = runtime.takeFault()
		let fault = try #require(pending)
		#expect(fault.typeName == "X::Seq::Consumed")
		#expect(fault.message.split(separator: "\n").count == 3)
		#expect(fault.message.hasPrefix("The iterator of this Seq is already in use/consumed by another Seq"))
	}
}

// MARK: How many values a Seq has without producing one

@Suite("Seq: counting without producing")
struct SeqCountWithoutProducingTests {
	@Test(arguments: HeapMode.allCases)
	func aSeqOverARangeWithAnEndKnowsItsCountBeforeAndAfterReading(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let range = rootedRange(&runtime, 1, 5)
		let made = try runtime.makeSeq(over: range)
		let seq = keepValue(&runtime, made)
		let before = runtime.countWithoutProducing(seq)
		_ = try runtime.seqValue(seq, at: 0)
		_ = try runtime.seqValue(seq, at: 1)
		let after = runtime.countWithoutProducing(seq)
		let consumed = runtime.isConsumedSeq(seq)
		#expect(before == 5)
		#expect(after == 5)
		#expect(!consumed)
	}

	@Test(arguments: HeapMode.allCases)
	func aSeqThatRunsCodeAndAnythingThatIsNoSeqHasNoCountToGive(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seq = try makeTenTwentyThirty(&runtime)
		let range = rootedRange(&runtime, 1, 5)
		let ofGather = runtime.countWithoutProducing(seq)
		let ofInt = runtime.countWithoutProducing(.int(3))
		let ofRange = runtime.countWithoutProducing(range)
		#expect(ofGather == nil)
		#expect(ofInt == nil)
		#expect(ofRange == nil)
	}
}

// MARK: Objects of the program as iterators

@Suite("Iterators of the program")
struct ForeignIteratorTests {
	@Test(arguments: HeapMode.allCases)
	func anInstanceWithPullOneIsAnIteratorAndNothingElseIs(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let counter = try makeCounter(&runtime, Puller(limit: 3))
		let other = try runtime.defineType(name: "Plain", parents: [.any])
		let plain = makeInstance(&runtime, of: other)
		let typeObject = Value.object(runtime.types.typeObject(of: other))
		let iterated = rootedRange(&runtime, 1, 3)
		let madeIterator = try runtime.makeIterator(over: iterated)
		let nativeIterator = keepValue(&runtime, madeIterator)
		let isCounter = runtime.isForeignIterator(counter)
		let isPlain = runtime.isForeignIterator(plain)
		let isTypeObject = runtime.isForeignIterator(typeObject)
		let isInt = runtime.isForeignIterator(.int(1))
		let isCoreIterator = runtime.isForeignIterator(nativeIterator)
		let coreIsIterator = runtime.isIterator(nativeIterator)
		#expect(isCounter)
		#expect(!isPlain)
		#expect(!isTypeObject)
		#expect(!isInt)
		#expect(!isCoreIterator)
		#expect(coreIsIterator)
	}

	@Test(arguments: HeapMode.allCases)
	func theValuesComeInOrderAndAfterTheEndTheMethodIsNotCalledAgain(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let puller = Puller(limit: 3)
		let counter = try makeCounter(&runtime, puller)
		let made = try runtime.makeSeq(overIterator: counter)
		let seq = keepValue(&runtime, made)
		var values: [Value?] = []
		for index in 0..<4 {
			values.append(try seqItem(&runtime, seq, index))
		}
		let callsAtTheEnd = puller.calls
		for index in 3..<8 {
			values.append(try seqItem(&runtime, seq, index))
		}
		#expect(Array(values[0..<3]) == [.int(1), .int(2), .int(3)])
		#expect(values[3...].allSatisfy { $0 == nil })
		#expect(callsAtTheEnd == 4)
		#expect(puller.calls == 4)
	}

	@Test(arguments: HeapMode.allCases)
	func theWalkerOfAnIteratorOfTheProgramIsMadeOnlyForAnIterator(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let counter = try makeCounter(&runtime, Puller(limit: 3))
		let other = try runtime.defineType(name: "Plain", parents: [.any])
		let plain = makeInstance(&runtime, of: other)
		let typeObject = Value.object(runtime.types.typeObject(of: other))
		let walked = attempt(&runtime) {
			let made = try $0.walker(ofIterator: counter)
			_ = keepValue(&$0, made)
		}
		let ofPlain = attempt(&runtime) { _ = try $0.walker(ofIterator: plain) }
		let ofTypeObject = attempt(&runtime) { _ = try $0.walker(ofIterator: typeObject) }
		let ofInt = attempt(&runtime) { _ = try $0.walker(ofIterator: .int(1)) }
		#expect(walked == .passed)
		for refusal in [ofPlain, ofTypeObject, ofInt] {
			guard case .refused = refusal else {
				Issue.record("not refused: \(refusal)")
				continue
			}
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aSlipFromPullOneIsOneValue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let puller = Puller(limit: 0)
		puller.slipsAt = 1
		let counter = try makeCounter(&runtime, puller)
		let made = try runtime.makeSeq(overIterator: counter)
		let seq = keepValue(&runtime, made)
		let first = try seqItem(&runtime, seq, 0)
		let second = try seqItem(&runtime, seq, 1)
		let value = try #require(first)
		let isSlip = runtime.heap.isSlip(value)
		let count = runtime.heap.listCount(value.ref)
		#expect(isSlip)
		#expect(count == 2)
		#expect(second == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aFailureOfPullOneComesOutWhereTheValueIsAskedFor(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let puller = Puller(limit: 5)
		puller.failsAt = 2
		let counter = try makeCounter(&runtime, puller)
		let made = try runtime.makeSeq(overIterator: counter)
		let seq = keepValue(&runtime, made)
		let first = try seqItem(&runtime, seq, 0)
		let second = attempt(&runtime) { _ = try $0.seqValue(seq, at: 1) }
		#expect(first == .int(1))
		#expect(second == .refused(typeName: "X::AdHoc", message: "boom"))
	}

	@Test(arguments: HeapMode.allCases)
	func theQuestionIsLazyIsAskedOnceWhenTheSeqIsMade(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let lazyCounter = try makeCounter(&runtime, Puller(limit: 3), name: "LazyCounter", lazy: true)
		let eagerCounter = try makeCounter(&runtime, Puller(limit: 3), name: "EagerCounter", lazy: false)
		let silentCounter = try makeCounter(&runtime, Puller(limit: 3), name: "SilentCounter")
		let lazySeq = try rootedIteratorSeq(&runtime, lazyCounter)
		let eagerSeq = try rootedIteratorSeq(&runtime, eagerCounter)
		let silentSeq = try rootedIteratorSeq(&runtime, silentCounter)
		let lazyReach = runtime.reach(of: lazySeq)
		let eagerReach = runtime.reach(of: eagerSeq)
		let silentReach = runtime.reach(of: silentSeq)
		#expect(lazyReach >= .lazy)
		#expect(eagerReach < .lazy)
		#expect(silentReach < .lazy)
	}

	@Test(arguments: HeapMode.allCases)
	func theRoutineThatNamesTheIteratorUnderASeqAnswersOnlyForASeqNobodyHasReadFrom(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let counter = try makeCounter(&runtime, Puller(limit: 3))
		let seq = try rootedIteratorSeq(&runtime, counter)
		let gather = try makeTenTwentyThirty(&runtime)
		let fresh = try callRoutine(&runtime, Runtime.sequencePredictorRoutineName, [seq])
		let ofGather = try callRoutine(&runtime, Runtime.sequencePredictorRoutineName, [gather])
		let ofInt = try callRoutine(&runtime, Runtime.sequencePredictorRoutineName, [.int(1)])
		_ = try runtime.seqValue(seq, at: 0)
		let afterReading = try callRoutine(&runtime, Runtime.sequencePredictorRoutineName, [seq])
		let nilValue = runtime.nilValue
		#expect(fresh.returned == counter)
		#expect(ofGather.returned == nilValue)
		#expect(ofInt.returned == nilValue)
		#expect(afterReading.returned == nilValue)
	}

	@Test(arguments: HeapMode.allCases)
	func theRoutineThatMarksASeqAsForetellingGivesTheSeqBack(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seq = try makeTenTwentyThirty(&runtime)
		let marked = try callRoutine(&runtime, Runtime.sequenceForetellsRoutineName, [seq])
		let ofInt = try callRoutine(&runtime, Runtime.sequenceForetellsRoutineName, [.int(7)])
		let tooMany = try callRoutine(&runtime, Runtime.sequenceForetellsRoutineName, [seq, seq])
		#expect(marked.returned == seq)
		#expect(ofInt.returned == .int(7))
		#expect(tooMany.failure != nil)
	}

	@Test(arguments: HeapMode.allCases)
	func theRoutineThatKeepsASeqKeepsItAndGivesItBack(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seq = try makeTenTwentyThirty(&runtime)
		let kept = try callRoutine(&runtime, Runtime.keepSequenceRoutineName, [seq])
		let isKept = runtime.isKeptSeq(seq)
		let ofInt = try callRoutine(&runtime, Runtime.keepSequenceRoutineName, [.int(7)])
		#expect(kept.returned == seq)
		#expect(isKept)
		#expect(ofInt.returned == .int(7))
	}
}

// MARK: Marks that the library puts on a Seq

@Suite("Seq: the marks of the library")
struct SeqMarkRoutineTests {
	@Test(arguments: HeapMode.allCases)
	func theCodeEndsTheWalkOnlyOnASourceWithoutAnEndAndOnlyWhenTheThirdArgumentSaysSo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let endless = rootedRange(&runtime, 1, nil)
		let finite = rootedRange(&runtime, 1, 5)
		let plain = try makeTenTwentyThirty(&runtime)
		let withTrue = try makeTenTwentyThirty(&runtime)
		let withFalse = try makeTenTwentyThirty(&runtime)
		let overFinite = try makeTenTwentyThirty(&runtime)
		_ = try callRoutine(&runtime, Runtime.lazyLikeRoutineName, [plain, endless])
		_ = try callRoutine(&runtime, Runtime.lazyLikeRoutineName, [withTrue, endless, .bool(true)])
		_ = try callRoutine(&runtime, Runtime.lazyLikeRoutineName, [withFalse, endless, .bool(false)])
		_ = try callRoutine(&runtime, Runtime.lazyLikeRoutineName, [overFinite, finite, .bool(true)])
		let plainFlags = runtime.heap.aux(of: plain.ref)
		let trueFlags = runtime.heap.aux(of: withTrue.ref)
		let falseFlags = runtime.heap.aux(of: withFalse.ref)
		let finiteFlags = runtime.heap.aux(of: overFinite.ref)
		#expect(plainFlags & SeqFlags.endsByCode == 0)
		#expect(plainFlags & SeqFlags.runsUnread != 0)
		#expect(trueFlags & SeqFlags.endsByCode != 0)
		#expect(falseFlags & SeqFlags.endsByCode == 0)
		#expect(finiteFlags & SeqFlags.endsByCode == 0)
		#expect(finiteFlags & SeqFlags.lazy == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func theRoutineOfLazyLikeTakesTwoOrThreeArguments(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seq = try makeTenTwentyThirty(&runtime)
		let range = rootedRange(&runtime, 1, 5)
		let one = try callRoutine(&runtime, Runtime.lazyLikeRoutineName, [seq])
		let two = try callRoutine(&runtime, Runtime.lazyLikeRoutineName, [seq, range])
		let three = try callRoutine(&runtime, Runtime.lazyLikeRoutineName, [seq, range, .bool(false)])
		let four = try callRoutine(&runtime, Runtime.lazyLikeRoutineName, [seq, range, .bool(false), .bool(false)])
		#expect(one.failure != nil)
		#expect(two.returned == seq)
		#expect(three.returned == seq)
		#expect(four.failure != nil)
	}

	@Test(arguments: HeapMode.allCases)
	func theMarkOfASequenceThatPassesATakeOnIsPutOnASeqOnly(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let seq = try makeTenTwentyThirty(&runtime)
		let before = runtime.heap.aux(of: seq.ref) & SeqFlags.passesTake
		let marked = try callRoutine(&runtime, Runtime.passesTakeRoutineName, [seq])
		let after = runtime.heap.aux(of: seq.ref) & SeqFlags.passesTake
		let ofInt = try callRoutine(&runtime, Runtime.passesTakeRoutineName, [.int(3)])
		#expect(before == 0)
		#expect(marked.returned == seq)
		#expect(after != 0)
		#expect(ofInt.returned == .int(3))
	}

	@Test(arguments: HeapMode.allCases)
	func aValueHandedOverOutsideOfAProducerIsAnErrorThatNamesTheRoutine(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let produce = try callRoutine(&runtime, Runtime.produceRoutineName, [.int(1)])
		let produceRW = try callRoutine(&runtime, Runtime.produceRWRoutineName, [.int(1)])
		let produceFault = try #require(produce.failure)
		let produceRWFault = try #require(produceRW.failure)
		#expect(produceFault.message.contains(Runtime.produceRoutineName))
		#expect(produceRWFault.message.contains(Runtime.produceRWRoutineName))
	}
}

// MARK: The label of a loop control exception

@Suite("CONTROL-LABEL")
struct ControlLabelRoutineTests {
	private static let name = "CONTROL-LABEL"

	@Test(arguments: HeapMode.allCases)
	func whatIsNoLoopControlExceptionHasNoLabel(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let nilValue = runtime.nilValue
		let typeObject = Value.object(runtime.types.typeObject(of: .adHoc))
		let number = try callRoutine(&runtime, Self.name, [.int(3)])
		let nothing = try callRoutine(&runtime, Self.name, [nilValue])
		let type = try callRoutine(&runtime, Self.name, [typeObject])
		#expect(number.returned == nilValue)
		#expect(nothing.returned == nilValue)
		#expect(type.returned == nilValue)
	}

	@Test(arguments: HeapMode.allCases)
	func theRoutineTakesExactlyOneArgument(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let none = try callRoutine(&runtime, Self.name, [])
		let two = try callRoutine(&runtime, Self.name, [.int(1), .int(2)])
		#expect(none.failure != nil)
		#expect(two.failure != nil)
	}
}
