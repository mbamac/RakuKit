// Tests of how much of the values of a list, a `Seq` or a range is there
// (`Runtime.reach(of:)`), and of the calls that native code makes before it
// reads such a value: refusing what is lazy, computing to the end, computing
// the front, and making a `Seq` or a lazy list over a source.
//
// The producers are code assembled here, as in the tests of sequences: a
// closure without parameters in which `take` is a call of the native routine
// of that name. Every test runs with the plain heap and with the stress
// heap, which collects before every allocation, so a value that is made by a
// call and not rooted shows up at once. The runtime is read into a local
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

/// A `Seq` over a source, rooted for good.
private func rootedSeq(_ runtime: inout Runtime, over source: Value, lazy: Bool = false) throws -> Value {
	let made = try runtime.makeSeq(over: source, lazy: lazy)
	return keepValue(&runtime, made)
}

/// The list of a `Seq` (what `.list` gives), rooted for good.
private func rootedCachedList(_ runtime: inout Runtime, of seq: Value) throws -> Value {
	let made = try runtime.cachedList(of: seq)
	return keepValue(&runtime, made)
}

/// A list over a source that nothing has computed, rooted for good.
private func rootedLazyList(_ runtime: inout Runtime, from source: Value) throws -> Value {
	let made = try runtime.makeLazyList(from: source)
	return keepValue(&runtime, made)
}

/// What a call that may refuse came to: it passed, or the class and the
/// text of what it threw.
private enum Refusal: Equatable {
	case passed
	case refused(typeName: String, message: String)
	case other(String)
}

private func attempt(_ runtime: inout Runtime, _ body: (inout Runtime) throws(Raise) -> Void) -> Refusal {
	do throws(Raise) {
		try body(&runtime)
		return .passed
	} catch {
		guard let fault = runtime.takeFault() else {
			return .other("no failure was recorded")
		}
		return .refused(typeName: fault.typeName, message: fault.message)
	}
}

/// The value of a sequence at an index, or `nil` past its end.
private func seqItem(_ runtime: inout Runtime, _ seq: Value, _ index: Int) throws -> Value? {
	let value = try runtime.seqValue(seq, at: index)
	return value.isAbsent ? nil : value
}

// MARK: Reach

@Suite("Reach: how much of the values is there")
struct ValueReachTests {
	@Test(arguments: HeapMode.allCases)
	func aValueThatIsNotWalkedIsWhole(mode: HeapMode) throws {
		let runtime = try makeVMRuntime(mode)
		let nilValue = runtime.nilValue
		let ofInt = runtime.reach(of: .int(1))
		let ofBool = runtime.reach(of: .bool(true))
		let ofNil = runtime.reach(of: nilValue)
		#expect(ofInt == .whole)
		#expect(ofBool == .whole)
		#expect(ofNil == .whole)
	}

	@Test(arguments: HeapMode.allCases)
	func aSequenceWhoseValuesAreNotAllMadeHasAPartToCompute(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [10, 20, 30])
		let seq = makeGatherSeq(&runtime, code)
		let before = runtime.reach(of: seq)
		// Asking for the value past the last one runs the producer to its end.
		let past = try seqItem(&runtime, seq, 3)
		let after = runtime.reach(of: seq)
		#expect(before == .unreified)
		#expect(past == nil)
		#expect(after == .whole)
	}

	@Test(arguments: HeapMode.allCases)
	func aRangeIsWholeWhenItHasAnEndAndEndlessWhenItHasNone(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let finite = rootedRange(&runtime, 1, 5)
		let endless = rootedRange(&runtime, 1, nil)
		let finiteReach = runtime.reach(of: finite)
		let endlessReach = runtime.reach(of: endless)
		let finiteIsLazy = runtime.isLazySource(finite)
		let endlessIsLazy = runtime.isLazySource(endless)
		#expect(finiteReach == .whole)
		#expect(endlessReach == .endless)
		#expect(endlessIsLazy)
		#expect(!finiteIsLazy)
	}

	@Test("the cases are ordered by how far they are from having every value")
	func ordering() {
		#expect(ValueReach.whole < .unreified)
		#expect(ValueReach.unreified < .lazy)
		#expect(ValueReach.lazy < .endless)
	}
}

// MARK: A new sequence over a source

@Suite("Reach: a Seq and a lazy list made over a source")
struct MadeOverSourceTests {
	@Test(arguments: HeapMode.allCases)
	func aLazySequenceOverASequenceIsANewObjectThatNothingHasRun(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let container = try makeContainer(&runtime)
		let code = try assembleTakes(&runtime, [1, 2, 3], marking: true)
		let seq = makeGatherSeq(&runtime, code, capturing: [container])
		let made = try rootedSeq(&runtime, over: seq, lazy: true)
		let madeIsSeq = runtime.isSeq(made)
		let madeReach = runtime.reach(of: made)
		let sourceReach = runtime.reach(of: seq)
		let marked = runtime.heap.decont(container)
		let untouched = Value.object(runtime.core.anyObject)
		#expect(made != seq)
		#expect(madeIsSeq)
		#expect(madeReach == .lazy)
		// The sequence it was made over says what it said before, and no code has run.
		#expect(sourceReach == .unreified)
		#expect(marked == untouched)
	}

	@Test(arguments: HeapMode.allCases)
	func aSequenceOverASequenceKeepsWhatTheSourceSays(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [1, 2, 3])
		let seq = makeGatherSeq(&runtime, code)
		let plain = try rootedSeq(&runtime, over: seq)
		let lazy = try rootedSeq(&runtime, over: plain, lazy: true)
		let lazyAgain = try rootedSeq(&runtime, over: lazy)
		let plainReach = runtime.reach(of: plain)
		let lazyReach = runtime.reach(of: lazy)
		let againReach = runtime.reach(of: lazyAgain)
		#expect(plainReach == .unreified)
		#expect(lazyReach == .lazy)
		#expect(againReach == .lazy)
	}

	@Test(arguments: HeapMode.allCases)
	func aSequenceOverAnEndlessRangeIsEndlessAndLazy(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let endless = rootedRange(&runtime, 1, nil)
		let made = try rootedSeq(&runtime, over: endless)
		let madeReach = runtime.reach(of: made)
		let madeIsLazy = runtime.isLazySource(made)
		#expect(madeReach == .endless)
		#expect(madeIsLazy)
	}

	@Test(arguments: HeapMode.allCases)
	func theListOfASequenceIsTheSameObjectEveryTimeAndHoldsAPendingPart(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [1, 2, 3])
		let seq = makeGatherSeq(&runtime, code)
		let first = try rootedCachedList(&runtime, of: seq)
		let second = try rootedCachedList(&runtime, of: seq)
		let isList = runtime.heap.isList(first)
		let hasPending = runtime.isLazyList(first)
		let listReach = runtime.reach(of: first)
		#expect(first == second)
		#expect(isList)
		#expect(hasPending)
		// A sequence nobody called lazy gives a list that is computed when it is all asked for.
		#expect(listReach == .unreified)
	}

	@Test(arguments: HeapMode.allCases)
	func theListOfALazySequenceIsLazy(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [1, 2, 3])
		let seq = makeGatherSeq(&runtime, code)
		let lazy = try rootedSeq(&runtime, over: seq, lazy: true)
		let list = try rootedCachedList(&runtime, of: lazy)
		let direct = try rootedLazyList(&runtime, from: lazy)
		let listReach = runtime.reach(of: list)
		let directReach = runtime.reach(of: direct)
		#expect(listReach == .lazy)
		#expect(directReach == .lazy)
	}

	@Test(arguments: HeapMode.allCases)
	func aLazyListOfASequenceComputesNothing(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let container = try makeContainer(&runtime)
		let code = try assembleTakes(&runtime, [1, 2, 3], marking: true)
		let seq = makeGatherSeq(&runtime, code, capturing: [container])
		let list = try rootedLazyList(&runtime, from: seq)
		let hasPending = runtime.isLazyList(list)
		let counted = runtime.heap.reifiedCount(list.ref)
		let marked = runtime.heap.decont(container)
		let untouched = Value.object(runtime.core.anyObject)
		#expect(hasPending)
		#expect(counted == 0)
		#expect(marked == untouched)
	}
}

// MARK: What native code asks before it reads

@Suite("Reach: refusing, computing to the end, computing the front")
struct BeforeReadingTests {
	@Test(arguments: HeapMode.allCases)
	func refusingPassesAWholeValueAndComputesOneThatIsNotLazy(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [1, 2, 3])
		let seq = makeGatherSeq(&runtime, code)
		let whole = rootedRange(&runtime, 1, 5)
		let first = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) in try runtime.refuseLazy(whole, ".elems") }
		let second = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) in try runtime.refuseLazy(seq, ".elems") }
		// The values of the sequence were all made, so it is whole now.
		let seqReach = runtime.reach(of: seq)
		#expect(first == .passed)
		#expect(second == .passed)
		#expect(seqReach == .whole)
	}

	@Test(arguments: HeapMode.allCases)
	func refusingRefusesWhatIsLazyAndAnEndlessRange(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [1, 2, 3])
		let seq = makeGatherSeq(&runtime, code)
		let lazy = try rootedSeq(&runtime, over: seq, lazy: true)
		let endless = rootedRange(&runtime, 1, nil)
		let expected = Refusal.refused(typeName: "X::Cannot::Lazy", message: "Cannot .elems a lazy list")
		let first = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) in try runtime.refuseLazy(lazy, ".elems") }
		let second = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) in try runtime.refuseLazy(endless, ".elems") }
		#expect(first == expected)
		#expect(second == expected)
	}

	@Test(arguments: HeapMode.allCases)
	func theMessageNamesWhatTheElementsWereToGoOnto(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let endless = rootedRange(&runtime, 1, nil)
		let refusal = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) in
			try runtime.refuseLazy(endless, "push", onto: "Array")
		}
		#expect(refusal == .refused(typeName: "X::Cannot::Lazy", message: "Cannot push a lazy list onto a Array"))
	}

	@Test(arguments: HeapMode.allCases)
	func forcingComputesALazySequenceAndRefusesOnlyWhatHasNoEnd(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [1, 2, 3])
		let seq = makeGatherSeq(&runtime, code)
		let lazy = try rootedSeq(&runtime, over: seq, lazy: true)
		let endless = rootedRange(&runtime, 1, nil)
		let forced = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) in try runtime.forceWhole(lazy, ".eager") }
		let refused = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) in try runtime.forceWhole(endless, ".eager") }
		// Every value is made, and the sequence still says it is lazy.
		let last = try seqItem(&runtime, lazy, 2)
		let past = try seqItem(&runtime, lazy, 3)
		let stillLazy = runtime.reach(of: lazy)
		#expect(forced == .passed)
		#expect(refused == .refused(typeName: "X::Cannot::Lazy", message: "Cannot .eager a lazy list"))
		#expect(last == .int(3))
		#expect(past == nil)
		#expect(stillLazy == .lazy)
	}

	@Test(arguments: HeapMode.allCases)
	func theFrontIsComputedOnlyAsFarAsAsked(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let container = try makeContainer(&runtime)
		let code = try assembleTakes(&runtime, [10, 20, 30, 40], marking: true)
		let seq = makeGatherSeq(&runtime, code, capturing: [container])
		let list = try rootedLazyList(&runtime, from: seq)
		let counted = try runtime.firstElements(of: list, 2)
		let markedAfterFirst = runtime.heap.decont(container)
		// Asking for what is there computes nothing more.
		let again = try runtime.firstElements(of: list, 1)
		let markedAfterAgain = runtime.heap.decont(container)
		// A value that is not a list or a sequence has no front.
		let noFront = try runtime.firstElements(of: .int(5), 3)
		#expect(counted >= 2)
		#expect(counted < 4)
		#expect(markedAfterFirst == .int(Int64(counted)))
		#expect(again == counted)
		#expect(markedAfterAgain == .int(Int64(counted)))
		#expect(noFront == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func theWholeElementsOfASequenceAreItsValuesAndALazyOneIsRefusedUnlessForced(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTakes(&runtime, [1, 2, 3])
		let seq = makeGatherSeq(&runtime, code)
		let lazy = try rootedSeq(&runtime, over: seq, lazy: true)
		let refused = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) in
			_ = try runtime.wholeElements(of: lazy, ".sum")
		}
		let wholeList = try runtime.wholeElements(of: lazy, ".sum", forcing: true)
		let list = keepValue(&runtime, wholeList)
		let isList = runtime.heap.isList(list)
		let counted = runtime.heap.reifiedCount(list.ref)
		let singleList = try runtime.wholeElements(of: .int(7), ".sum")
		let single = keepValue(&runtime, singleList)
		let singleCount = runtime.heap.reifiedCount(single.ref)
		#expect(refused == .refused(typeName: "X::Cannot::Lazy", message: "Cannot .sum a lazy list"))
		#expect(isList)
		#expect(counted == 3)
		#expect(singleCount == 1)
	}
}
