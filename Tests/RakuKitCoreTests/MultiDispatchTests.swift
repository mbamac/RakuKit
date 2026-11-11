// Tests of `multi` dispatch: the dispatcher that owns the candidates, the
// choice by number and types of the arguments, the order of the candidates
// from the narrowest signature to the widest, the failures of the choice, and
// the memory of earlier choices.
//
// Every candidate returns its tag, a small `Int`, so that a test can tell
// which one ran.

import RakuKitCore
import Testing

// MARK: Candidates

struct CandidateSpec: Sendable {
	let types: [TypeID]
	let tag: Int64

	init(_ types: [TypeID], _ tag: Int64) {
		self.types = types
		self.tag = tag
	}
}

/// What an argument of a test call is.
enum ArgumentKind: Sendable, CustomTestStringConvertible {
	case int
	case num
	case string
	case bool
	case nilValue
	case typeObject(TypeID)

	var testDescription: String {
		switch self {
		case .int: return "Int"
		case .num: return "Num"
		case .string: return "Str"
		case .bool: return "Bool"
		case .nilValue: return "Nil"
		case .typeObject(let type): return "type object \(type.raw)"
		}
	}
}

enum MultiOutcome: Sendable, Equatable {
	case tag(Int64)
	case noMatch
	case ambiguous
}

struct MultiCase: Sendable, CustomTestStringConvertible {
	let name: String
	let candidates: [CandidateSpec]
	let arguments: [ArgumentKind]
	let expected: MultiOutcome

	init(_ name: String, _ candidates: [CandidateSpec], _ arguments: [ArgumentKind], _ expected: MultiOutcome) {
		self.name = name
		self.candidates = candidates
		self.arguments = arguments
		self.expected = expected
	}

	var testDescription: String { name }
}

// A candidate of the given parameter types that returns its tag.
private func makeCandidate(_ runtime: inout Runtime, types parameterTypes: [TypeID], tag: Int64) throws -> Value {
	let names = ["$a", "$b", "$c", "$d", "$e", "$f", "$g", "$h"]
	var builder = CodeBuilder(name: "candidate \(tag)", parameterCount: parameterTypes.count)
	for (index, type) in parameterTypes.enumerated() {
		builder.declareParameter(index, name: names[index], type: type)
	}
	let result = builder.newRegister()
	builder.emitLoadInt(result, tag)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// A dispatcher with the candidates added in the order given; rooted.
private func makeDispatcher(_ runtime: inout Runtime, name: String = "foo", _ candidates: [CandidateSpec]) throws -> Value {
	let dispatcher = runtime.makeDispatcher(name: name)
	keepAlive(&runtime.heap, dispatcher.ref)
	for spec in candidates {
		let candidate = try makeCandidate(&runtime, types: spec.types, tag: spec.tag)
		try runtime.addCandidate(candidate, to: dispatcher)
	}
	return dispatcher
}

private func makeArgument(_ kind: ArgumentKind, _ runtime: inout Runtime) -> Value {
	switch kind {
	case .int: return .int(1)
	case .num: return .num(1.5)
	case .string: return rootedString(&runtime, "text")
	case .bool: return .bool(true)
	case .nilValue: return runtime.nilValue
	case .typeObject(let type): return .object(runtime.types.typeObject(of: type))
	}
}

// What choosing a candidate without running it ends in.
private func resolveFault(_ runtime: inout Runtime, _ dispatcher: Value, _ arguments: [Value]) -> InternalFault? {
	do throws(Raise) {
		_ = try runtime.resolveMulti(dispatcher, arguments)
		return nil
	} catch {
		return runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
	}
}

private let multiCases: [MultiCase] = [
	// The number of arguments.
	MultiCase("no arguments", [CandidateSpec([], 0), CandidateSpec([.any], 1), CandidateSpec([.any, .any], 2)], [], .tag(0)),
	MultiCase("one argument", [CandidateSpec([], 0), CandidateSpec([.any], 1), CandidateSpec([.any, .any], 2)], [.int], .tag(1)),
	MultiCase("two arguments", [CandidateSpec([], 0), CandidateSpec([.any], 1), CandidateSpec([.any, .any], 2)], [.int, .string], .tag(2)),
	MultiCase("three arguments fit none", [CandidateSpec([], 0), CandidateSpec([.any], 1), CandidateSpec([.any, .any], 2)], [.int, .int, .int], .noMatch),
	MultiCase("no candidates at all", [], [], .noMatch),

	// The type of an argument.
	MultiCase("Int by its type", [CandidateSpec([.int], 10), CandidateSpec([.str], 20)], [.int], .tag(10)),
	MultiCase("Str by its type", [CandidateSpec([.int], 10), CandidateSpec([.str], 20)], [.string], .tag(20)),
	MultiCase("a Bool is an Int", [CandidateSpec([.int], 10), CandidateSpec([.str], 20)], [.bool], .tag(10)),
	MultiCase("a Num is neither", [CandidateSpec([.int], 10), CandidateSpec([.str], 20)], [.num], .noMatch),
	MultiCase("Nil is neither", [CandidateSpec([.int], 10), CandidateSpec([.str], 20)], [.nilValue], .noMatch),

	// The narrowest candidate wins, whatever the order of declaration.
	MultiCase("Int beats Cool and Any", [CandidateSpec([.any], 1), CandidateSpec([.int], 2), CandidateSpec([.cool], 3)], [.int], .tag(2)),
	MultiCase("a Num takes the narrower of Cool and Any", [CandidateSpec([.any], 1), CandidateSpec([.int], 2), CandidateSpec([.cool], 3)], [.num], .tag(3)),
	MultiCase("a Str takes Cool", [CandidateSpec([.any], 1), CandidateSpec([.int], 2), CandidateSpec([.cool], 3)], [.string], .tag(3)),
	MultiCase("Nil is Cool", [CandidateSpec([.any], 1), CandidateSpec([.int], 2), CandidateSpec([.cool], 3)], [.nilValue], .tag(3)),
	MultiCase("the type object Any takes Any", [CandidateSpec([.any], 1), CandidateSpec([.int], 2), CandidateSpec([.cool], 3)], [.typeObject(.any)], .tag(1)),
	MultiCase("the type object Mu fits none", [CandidateSpec([.any], 1), CandidateSpec([.int], 2), CandidateSpec([.cool], 3)], [.typeObject(.mu)], .noMatch),
	MultiCase("Int beats Cool and Any, narrowest declared first", [CandidateSpec([.cool], 3), CandidateSpec([.int], 2), CandidateSpec([.any], 1)], [.int], .tag(2)),
	MultiCase("a Num takes Cool, narrowest declared first", [CandidateSpec([.cool], 3), CandidateSpec([.int], 2), CandidateSpec([.any], 1)], [.num], .tag(3)),
	MultiCase("the type object Any takes Any, narrowest declared first", [CandidateSpec([.cool], 3), CandidateSpec([.int], 2), CandidateSpec([.any], 1)], [.typeObject(.any)], .tag(1)),
	MultiCase("Bool beats Int", [CandidateSpec([.int], 1), CandidateSpec([.bool], 2)], [.bool], .tag(2)),
	MultiCase("an Int is not a Bool", [CandidateSpec([.int], 1), CandidateSpec([.bool], 2)], [.int], .tag(1)),

	// Type objects pass as their types.
	MultiCase("the type object Int takes Int", [CandidateSpec([.int], 1), CandidateSpec([.str], 2)], [.typeObject(.int)], .tag(1)),
	MultiCase("the type object Str takes Str", [CandidateSpec([.int], 1), CandidateSpec([.str], 2)], [.typeObject(.str)], .tag(2)),
	MultiCase("the type object Any fits neither Int nor Str", [CandidateSpec([.int], 1), CandidateSpec([.str], 2)], [.typeObject(.any)], .noMatch),

	// Several candidates of one rank are ambiguous only when all of them fit.
	MultiCase("two candidates neither narrower than the other", [CandidateSpec([.int, .any], 1), CandidateSpec([.any, .int], 2)], [.int, .int], .ambiguous),
	MultiCase("the first alone fits", [CandidateSpec([.int, .any], 1), CandidateSpec([.any, .int], 2)], [.int, .string], .tag(1)),
	MultiCase("the second alone fits", [CandidateSpec([.int, .any], 1), CandidateSpec([.any, .int], 2)], [.string, .int], .tag(2)),
	MultiCase("a candidate narrower than both settles it", [CandidateSpec([.int, .any], 1), CandidateSpec([.any, .int], 2), CandidateSpec([.int, .int], 3)], [.int, .int], .tag(3)),
	MultiCase("the narrower one is not chosen for other arguments", [CandidateSpec([.int, .any], 1), CandidateSpec([.any, .int], 2), CandidateSpec([.int, .int], 3)], [.int, .string], .tag(1)),
]

@Suite("Multi dispatch")
struct MultiDispatchTests {
	// MARK: The dispatcher

	@Test(arguments: HeapMode.allCases)
	func aDispatcherIsASubThatIsNotCodeItself(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [CandidateSpec([.int], 1)])
		let isDispatcher = runtime.heap.isDispatcher(dispatcher)
		let isInvocable = runtime.heap.isInvocable(dispatcher)
		let isClosure = runtime.heap.isClosure(dispatcher)
		let isCode = runtime.heap.isCode(dispatcher)
		let name = runtime.typeName(of: dispatcher)
		let count = runtime.candidates(of: dispatcher).count
		#expect(isDispatcher)
		#expect(!isInvocable)
		#expect(!isClosure)
		#expect(!isCode)
		#expect(name == "Sub")
		#expect(count == 1)
	}

	@Test func otherValuesAreNoDispatchers() throws {
		var runtime = try makeVMRuntime(.plain)
		let candidate = try makeCandidate(&runtime, types: [.int], tag: 1)
		let text = rootedString(&runtime, "foo")
		let isDispatcherOfCode = runtime.heap.isDispatcher(candidate)
		let isDispatcherOfInt = runtime.heap.isDispatcher(.int(1))
		let isDispatcherOfText = runtime.heap.isDispatcher(text)
		#expect(!isDispatcherOfCode)
		#expect(!isDispatcherOfInt)
		#expect(!isDispatcherOfText)
	}

	@Test(arguments: HeapMode.allCases)
	func candidatesAreKeptInTheOrderTheyWereAdded(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [CandidateSpec([.str], 1), CandidateSpec([.int], 2), CandidateSpec([.any], 3)])
		let candidates = runtime.candidates(of: dispatcher)
		var results: [RunOutcome] = []
		for candidate in candidates {
			// Each candidate takes one parameter; a direct call checks no types.
			results.append(runCode(&runtime, candidate, [.int(0)]))
		}
		#expect(results == [.value(.int(1)), .value(.int(2)), .value(.int(3))])
	}

	@Test func aCandidateHasToBeCodeAndTheTargetADispatcher() throws {
		var runtime = try makeVMRuntime(.plain)
		let dispatcher = try makeDispatcher(&runtime, [])
		let candidate = try makeCandidate(&runtime, types: [.int], tag: 1)
		let text = rootedString(&runtime, "text")
		let number = addCandidateFault(&runtime, .int(5), to: dispatcher)
		let string = addCandidateFault(&runtime, text, to: dispatcher)
		let notDispatcher = addCandidateFault(&runtime, candidate, to: candidate)
		let count = runtime.candidates(of: dispatcher).count
		#expect(number?.code == .invalidOperand)
		#expect(string?.code == .invalidOperand)
		#expect(notDispatcher?.code == .invalidOperand)
		#expect(count == 0)
	}

	@Test func aCandidateInAContainerIsAddedWithoutIt() throws {
		var runtime = try makeVMRuntime(.plain)
		let dispatcher = try makeDispatcher(&runtime, [])
		let candidate = try makeCandidate(&runtime, types: [.int], tag: 1)
		let container = try makeContainer(&runtime, holding: candidate)
		let fault = addCandidateFault(&runtime, container, to: dispatcher)
		let candidates = runtime.candidates(of: dispatcher)
		#expect(fault == nil)
		#expect(candidates == [candidate])
	}

	// MARK: The choice

	@Test(arguments: HeapMode.allCases, multiCases)
	func theChoiceFollowsNumberAndTypesOfTheArguments(mode: HeapMode, testCase: MultiCase) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, testCase.candidates)
		var arguments: [Value] = []
		for kind in testCase.arguments {
			arguments.append(makeArgument(kind, &runtime))
		}
		let first = runCode(&runtime, dispatcher, arguments)
		// The second call is answered from the memory of the first one.
		let second = runCode(&runtime, dispatcher, arguments)
		switch testCase.expected {
		case .tag(let tag):
			#expect(first == .value(.int(tag)))
			#expect(second == .value(.int(tag)))
		case .noMatch:
			#expect(first.failure?.typeName == "X::Multi::NoMatch")
			#expect(second.failure?.typeName == "X::Multi::NoMatch")
		case .ambiguous:
			#expect(first.failure?.typeName == "X::Multi::Ambiguous")
			#expect(second.failure?.typeName == "X::Multi::Ambiguous")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func theCallInstructionChoosesToo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [CandidateSpec([.int], 1), CandidateSpec([.str], 2)])
		let forwarder = try assembleCallForwarder(&runtime, argumentCount: 1)
		let text = rootedString(&runtime, "text")
		let ofInt = runCode(&runtime, forwarder, [dispatcher, .int(3)])
		let ofText = runCode(&runtime, forwarder, [dispatcher, text])
		let ofNum = runCode(&runtime, forwarder, [dispatcher, .num(1.5)])
		#expect(ofInt == .value(.int(1)))
		#expect(ofText == .value(.int(2)))
		#expect(ofNum.failure?.typeName == "X::Multi::NoMatch")
	}

	@Test(arguments: HeapMode.allCases)
	func theContentOfAContainerDecidesNotTheContainer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [CandidateSpec([.int], 1), CandidateSpec([.str], 2)])
		let container = try makeContainer(&runtime, holding: .int(5))
		let outcome = runCode(&runtime, dispatcher, [container])
		#expect(outcome == .value(.int(1)))
	}

	@Test(arguments: HeapMode.allCases)
	func resolveMultiNamesTheCandidateWithoutRunningIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [CandidateSpec([.any], 1), CandidateSpec([.int], 2)])
		let candidates = runtime.candidates(of: dispatcher)
		let ofInt = try runtime.resolveMulti(dispatcher, [.int(1)])
		let ofNum = try runtime.resolveMulti(dispatcher, [.num(1.5)])
		let missing = resolveFault(&runtime, dispatcher, [.int(1), .int(2)])
		#expect(ofInt == candidates[1])
		#expect(ofNum == candidates[0])
		#expect(missing?.typeName == "X::Multi::NoMatch")
	}

	@Test func candidatesAreSortedIntoGroupsOfEqualRank() throws {
		var runtime = try makeVMRuntime(.plain)
		let widthOrder = try makeDispatcher(&runtime, [CandidateSpec([.any], 0), CandidateSpec([.int], 1), CandidateSpec([.cool], 2)])
		let unrelated = try makeDispatcher(&runtime, [CandidateSpec([.int], 0), CandidateSpec([.str], 1)])
		let diamond = try makeDispatcher(&runtime, [CandidateSpec([.int, .any], 0), CandidateSpec([.any, .int], 1), CandidateSpec([.int, .int], 2)])
		let arities = try makeDispatcher(&runtime, [CandidateSpec([], 0), CandidateSpec([.any], 1), CandidateSpec([.any, .any], 2)])
		let byWidth = runtime.candidateGroups(of: widthOrder)
		let byUnrelated = runtime.candidateGroups(of: unrelated)
		let byDiamond = runtime.candidateGroups(of: diamond)
		let byArity = runtime.candidateGroups(of: arities)
		#expect(byWidth == [[1], [2], [0]])
		#expect(byUnrelated == [[0, 1]])
		#expect(byDiamond == [[2], [0, 1]])
		#expect(byArity == [[0, 1, 2]])
	}

	// MARK: Failures

	@Test func noMatchNamesTheArgumentsAndTheSignatures() throws {
		var runtime = try makeVMRuntime(.plain)
		let dispatcher = try makeDispatcher(&runtime, [CandidateSpec([.int], 1), CandidateSpec([.str], 2)])
		let anyObject = Value.object(runtime.types.typeObject(of: .any))
		let ofNum = runCode(&runtime, dispatcher, [.num(1.5)])
		let ofType = runCode(&runtime, dispatcher, [anyObject])
		let two = runCode(&runtime, dispatcher, [.int(1), .int(2)])
		let signatures = "none of these signatures matches:\n    (Int $a)\n    (Str $a)"
		#expect(ofNum.failure?.message == "Cannot resolve caller foo(Num:D); " + signatures)
		#expect(ofType.failure?.message == "Cannot resolve caller foo(Any:U); " + signatures)
		#expect(two.failure?.message == "Cannot resolve caller foo(Int:D, Int:D); " + signatures)
		#expect(ofNum.failure?.typeName == "X::Multi::NoMatch")
	}

	@Test func noMatchWithoutCandidatesListsNone() throws {
		var runtime = try makeVMRuntime(.plain)
		let dispatcher = try makeDispatcher(&runtime, name: "empty", [])
		let outcome = runCode(&runtime, dispatcher, [.int(1)])
		#expect(outcome.failure?.message == "Cannot resolve caller empty(Int:D); none of these signatures matches:")
	}

	@Test func anAmbiguousCallNamesTheCandidatesThatAllFit() throws {
		var runtime = try makeVMRuntime(.plain)
		let dispatcher = try makeDispatcher(&runtime, [CandidateSpec([.int, .any], 1), CandidateSpec([.any, .int], 2)])
		let outcome = runCode(&runtime, dispatcher, [.int(1), .int(2)])
		let fault = try #require(outcome.failure)
		#expect(fault.typeName == "X::Multi::Ambiguous")
		#expect(fault.message.hasPrefix("Ambiguous call to 'foo(Int, Int)'; these signatures all match:"))
		#expect(fault.message.contains("(Int $a, $b)"))
		#expect(fault.message.contains("($a, Int $b)"))
	}

	@Test func aFailureDoesNotLeaveFramesBehind() throws {
		var runtime = try makeVMRuntime(.plain)
		let dispatcher = try makeDispatcher(&runtime, [CandidateSpec([.int], 1)])
		let outcome = runCode(&runtime, dispatcher, [.num(1.5)])
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		let pending = runtime.takeFault()
		#expect(outcome.failure != nil)
		#expect(depth == 0)
		#expect(top == 0)
		#expect(pending == nil)
	}

	// MARK: The memory of earlier choices

	@Test(arguments: HeapMode.allCases)
	func aRepeatedChoiceIsAnsweredFromTheMemory(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [CandidateSpec([.any], 1), CandidateSpec([.int], 2)])
		let text = rootedString(&runtime, "text")
		let start = runtime.vmStatistics
		let first = runCode(&runtime, dispatcher, [.int(1)])
		let afterFirst = runtime.vmStatistics
		let second = runCode(&runtime, dispatcher, [.int(1)])
		let afterSecond = runtime.vmStatistics
		let third = runCode(&runtime, dispatcher, [text])
		let afterThird = runtime.vmStatistics
		let fourth = runCode(&runtime, dispatcher, [text])
		let afterFourth = runtime.vmStatistics
		#expect(first == .value(.int(2)))
		#expect(second == .value(.int(2)))
		#expect(third == .value(.int(1)))
		#expect(fourth == .value(.int(1)))
		#expect(afterFirst.multiCacheMisses - start.multiCacheMisses == 1)
		#expect(afterFirst.multiCacheHits - start.multiCacheHits == 0)
		#expect(afterSecond.multiCacheHits - afterFirst.multiCacheHits == 1)
		#expect(afterSecond.multiCacheMisses - afterFirst.multiCacheMisses == 0)
		// Other types are another choice: found by the walk first, then remembered.
		#expect(afterThird.multiCacheMisses - afterSecond.multiCacheMisses == 1)
		#expect(afterFourth.multiCacheHits - afterThird.multiCacheHits == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func theMemoryKeepsAnInstanceAndItsTypeObjectApart(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [CandidateSpec([.int], 1)])
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		let ofInstance = runCode(&runtime, dispatcher, [.int(1)])
		let afterInstance = runtime.vmStatistics
		let ofTypeObject = runCode(&runtime, dispatcher, [intObject])
		let afterTypeObject = runtime.vmStatistics
		let again = runCode(&runtime, dispatcher, [intObject])
		let afterAgain = runtime.vmStatistics
		#expect(ofInstance == .value(.int(1)))
		#expect(ofTypeObject == .value(.int(1)))
		#expect(again == .value(.int(1)))
		// The type object is not answered by what was remembered for the instance.
		#expect(afterTypeObject.multiCacheMisses - afterInstance.multiCacheMisses == 1)
		#expect(afterAgain.multiCacheHits - afterTypeObject.multiCacheHits == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func addingACandidateForgetsEarlierChoices(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [CandidateSpec([.any], 1)])
		let before = runCode(&runtime, dispatcher, [.int(1)])
		let remembered = runCode(&runtime, dispatcher, [.int(1)])
		let narrower = try makeCandidate(&runtime, types: [.int], tag: 2)
		try runtime.addCandidate(narrower, to: dispatcher)
		let statistics = runtime.vmStatistics
		let after = runCode(&runtime, dispatcher, [.int(1)])
		let missesAfter = runtime.vmStatistics.multiCacheMisses
		let groups = runtime.candidateGroups(of: dispatcher)
		#expect(before == .value(.int(1)))
		#expect(remembered == .value(.int(1)))
		#expect(after == .value(.int(2)))
		#expect(missesAfter - statistics.multiCacheMisses == 1)
		#expect(groups == [[1], [0]])
	}

	@Test(arguments: HeapMode.allCases)
	func theMemoryAndTheOrderSurviveCollections(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [CandidateSpec([.any], 1), CandidateSpec([.int], 2)])
		let first = runCode(&runtime, dispatcher, [.int(1)])
		runtime.heap.collect()
		runtime.heap.collect()
		let hitsBefore = runtime.vmStatistics.multiCacheHits
		let second = runCode(&runtime, dispatcher, [.int(1)])
		let hitsAfter = runtime.vmStatistics.multiCacheHits
		#expect(first == .value(.int(2)))
		#expect(second == .value(.int(2)))
		#expect(hitsAfter - hitsBefore == 1)
	}

	@Test func sixArgumentsAreRememberedAndSevenAreNot() throws {
		var runtime = try makeVMRuntime(.plain)
		let six = try makeDispatcher(&runtime, name: "six", [CandidateSpec([TypeID](repeating: .any, count: 6), 6)])
		let seven = try makeDispatcher(&runtime, name: "seven", [CandidateSpec([TypeID](repeating: .any, count: 7), 7)])
		let sixArguments = [Value](repeating: .int(1), count: 6)
		let sevenArguments = [Value](repeating: .int(1), count: 7)
		let start = runtime.vmStatistics
		let firstSix = runCode(&runtime, six, sixArguments)
		let secondSix = runCode(&runtime, six, sixArguments)
		let afterSix = runtime.vmStatistics
		let firstSeven = runCode(&runtime, seven, sevenArguments)
		let secondSeven = runCode(&runtime, seven, sevenArguments)
		let afterSeven = runtime.vmStatistics
		#expect(firstSix == .value(.int(6)))
		#expect(secondSix == .value(.int(6)))
		#expect(afterSix.multiCacheMisses - start.multiCacheMisses == 1)
		#expect(afterSix.multiCacheHits - start.multiCacheHits == 1)
		#expect(firstSeven == .value(.int(7)))
		#expect(secondSeven == .value(.int(7)))
		#expect(afterSeven.multiCacheMisses == afterSix.multiCacheMisses)
		#expect(afterSeven.multiCacheHits == afterSix.multiCacheHits)
	}

	// MARK: The intrinsics compiled code uses

	@Test(arguments: HeapMode.allCases)
	func aNewDispatcherCanStartFromAnotherOneWithoutChangingIt(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try makeDispatcher(&runtime, name: "base", [CandidateSpec([.int], 1)])
		let extra = try makeCandidate(&runtime, types: [.str], tag: 2)
		let newDispatcher = runtime.intrinsics.newDispatcher
		let addCandidate = runtime.intrinsics.addCandidate

		var builder = CodeBuilder(name: "inner scope", parameterCount: 0)
		let name = builder.constant(string: "derived")
		let baseConstant = builder.constant(rooted: base)
		let extraConstant = builder.constant(rooted: extra)
		let first = builder.newRegisters(2)
		let second = builder.newRegisters(2)
		builder.emit(.loadConst, first, name)
		builder.emit(.loadConst, first.advanced(by: 1), baseConstant)
		builder.emitCallNative(newDispatcher, first, argumentCount: 2)
		builder.emit(.move, second, first)
		builder.emit(.loadConst, second.advanced(by: 1), extraConstant)
		builder.emitCallNative(addCandidate, second, argumentCount: 2)
		builder.emit(.ret, second)
		let program = try assembleCode(&runtime, builder)

		let made = runCodeKeepingResult(&runtime, program)
		let derived = try #require(made.returned)
		let text = rootedString(&runtime, "text")
		let derivedCount = runtime.candidates(of: derived).count
		let baseCount = runtime.candidates(of: base).count
		let derivedName = runtime.heap.string(of: runtime.heap.field(derived.ref, DispatcherLayout.name))
		let derivedOfInt = runCode(&runtime, derived, [.int(1)])
		let derivedOfText = runCode(&runtime, derived, [text])
		let baseOfText = runCode(&runtime, base, [text])
		#expect(derivedCount == 2)
		#expect(baseCount == 1)
		#expect(derivedName == "derived")
		#expect(derivedOfInt == .value(.int(1)))
		#expect(derivedOfText == .value(.int(2)))
		#expect(baseOfText.failure?.typeName == "X::Multi::NoMatch")
	}

	@Test func theIntrinsicsRefuseWhatIsNoDispatcherOrName() throws {
		var runtime = try makeVMRuntime(.plain)
		let newDispatcher = runtime.intrinsics.newDispatcher
		let withoutName = try assembleNativeForwarder(&runtime, newDispatcher, argumentCount: 0)
		let withBoth = try assembleNativeForwarder(&runtime, newDispatcher, argumentCount: 2)
		let text = rootedString(&runtime, "x")
		let none = runCode(&runtime, withoutName)
		let notDispatcher = runCode(&runtime, withBoth, [text, .int(1)])
		#expect(none.failure?.code == .invalidOperand)
		#expect(notDispatcher.failure?.code == .invalidOperand)
	}
}

// Adds a candidate and returns the failure, or nil when it was added.
private func addCandidateFault(_ runtime: inout Runtime, _ candidate: Value, to dispatcher: Value) -> InternalFault? {
	do throws(Raise) {
		try runtime.addCandidate(candidate, to: dispatcher)
		return nil
	} catch {
		return runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
	}
}
