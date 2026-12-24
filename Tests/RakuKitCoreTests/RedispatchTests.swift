// Tests of calls that go on to the next routine, built by hand from bytecode:
// the candidates of a `multi`, the methods of the classes behind the one that
// declares the running method, and the two questions about candidates,
// `candidateValues` and `acceptingCandidates`.
//
// The expectations are the rules of the language written out by hand. Every
// routine under test returns its own digit and argument times 1000, plus what
// the next one gave, so that the number tells which routines ran. Every test runs with the plain heap and with the stress heap, which
// collects before every allocation.

import RakuKitCore
import Testing

// MARK: Helpers

/// What a routine does with the word it uses.
private enum Going: Sendable {
	/// No word: returns its digit.
	case stop
	/// `callsame`, once.
	case same
	/// `callsame`, twice; returns its digit and what both calls gave.
	case sameTwice
	/// `callwith` with the given argument.
	case with(Int64)
	/// `lastcall`, then `callsame`.
	case last
}

// Asks the runtime what a word answers with and calls it, leaving the result
// in `result`: -1 when there is nothing left. `argument` is what `callwith`
// passes on.
private func emitWord(
	_ runtime: inout Runtime,
	_ builder: inout CodeBuilder,
	_ word: RedispatchWord,
	into result: Register,
	argument: Int64? = nil
) throws {
	let found = runtime.findRoutine(Runtime.redispatchRoutineName)
	let native = try #require(found)
	let window = builder.newRegisters(2)
	builder.emitLoadInt(window, word.rawValue)
	builder.emitCallNative(native, window, argumentCount: 1)
	let next = builder.newLabel()
	let done = builder.newLabel()
	builder.emitJump(.jumpIfDefined, window, to: next)
	builder.emitLoadInt(result, -1)
	builder.emitJump(to: done)
	builder.bind(next)
	if let argument {
		builder.emitLoadInt(window.advanced(by: 1), argument)
		builder.emitCall(window, argumentCount: 1)
	} else {
		builder.emitCall(window, argumentCount: 0)
	}
	builder.emit(.move, result, window)
	builder.bind(done)
}

// The body of a routine: `digit * 100 + argument * 10 + next`, where `next`
// is what the call that goes on gave (0 for none) and `argument` is the
// routine's own first positional after the leading ones.
private func emitBody(
	_ runtime: inout Runtime,
	_ builder: inout CodeBuilder,
	_ going: Going,
	digit: Int64,
	argument: Register
) throws {
	let result = builder.newRegister()
	builder.emit(.mulImm, result, argument, immediate: 10)
	builder.emit(.addImm, result, result, immediate: Int(digit) * 100)
	switch going {
	case .stop:
		break
	case .same:
		let next = builder.newRegister()
		try emitWord(&runtime, &builder, .callsame, into: next)
		builder.emit(.mulImm, result, result, immediate: 1000)
		builder.emit(.add, result, result, next)
	case .sameTwice:
		let first = builder.newRegister()
		let second = builder.newRegister()
		try emitWord(&runtime, &builder, .callsame, into: first)
		try emitWord(&runtime, &builder, .callsame, into: second)
		builder.emit(.mulImm, result, result, immediate: 1000)
		builder.emit(.add, result, result, first)
		builder.emit(.mulImm, result, result, immediate: 1000)
		builder.emit(.add, result, result, second)
	case .with(let value):
		let next = builder.newRegister()
		try emitWord(&runtime, &builder, .callwith, into: next, argument: value)
		builder.emit(.mulImm, result, result, immediate: 1000)
		builder.emit(.add, result, result, next)
	case .last:
		let ignored = builder.newRegister()
		let next = builder.newRegister()
		let found = runtime.findRoutine(Runtime.redispatchRoutineName)
		let native = try #require(found)
		builder.emitLoadInt(ignored, RedispatchWord.lastcall.rawValue)
		builder.emitCallNative(native, ignored, argumentCount: 1)
		try emitWord(&runtime, &builder, .callsame, into: next)
		builder.emit(.mulImm, result, result, immediate: 1000)
		builder.emit(.add, result, result, next)
	}
	builder.emit(.ret, result)
}

// The hidden parameter a routine that uses a word keeps the record of its
// call in.
private func recordParameter() -> ParameterInfo {
	var record = ParameterInfo(name: "", type: .any)
	record.kind = .arguments
	record.isOptional = true
	return record
}

// A `multi` candidate `(Type $x)` with the record of its call.
private func makeCandidate(_ runtime: inout Runtime, _ type: TypeID, digit: Int64, _ going: Going) throws -> Value {
	var builder = CodeBuilder(name: "candidate \(digit)", parameterCount: 2)
	builder.bindsSignature = true
	builder.declareParameter(0, name: "$x", type: type)
	builder.declareParameter(1, recordParameter())
	try emitBody(&runtime, &builder, going, digit: digit, argument: builder.parameter(0))
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A method `(Owner: Int $x)` with the record of its call.
private func makeMethod(_ runtime: inout Runtime, _ owner: TypeID, digit: Int64, _ going: Going) throws -> Value {
	var builder = CodeBuilder(name: "m", parameterCount: 3)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.declareParameter(0, name: "self", type: owner)
	builder.declareParameter(1, name: "$x", type: .int)
	builder.declareParameter(2, recordParameter())
	try emitBody(&runtime, &builder, going, digit: digit, argument: builder.parameter(1))
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

private func makeDispatcher(_ runtime: inout Runtime, _ candidates: [Value]) throws -> Value {
	let dispatcher = runtime.makeDispatcher(name: "f")
	keepAlive(&runtime.heap, dispatcher.ref)
	for candidate in candidates {
		try runtime.addCandidate(candidate, to: dispatcher)
	}
	return dispatcher
}

// Three classes in a line, each with a method `m`, in the order of their
// declaration: the root first.
private func makeChain(_ runtime: inout Runtime, _ goings: [Going]) throws -> Value {
	var parents: [TypeID] = []
	var types: [TypeID] = []
	for (index, going) in goings.enumerated() {
		let type = try runtime.declareClass(name: "C\(index)", parents: parents)
		let method = try makeMethod(&runtime, type, digit: Int64(index + 1), going)
		try runtime.addCodeMethod("m", to: type, method)
		runtime.composeClass(type)
		parents = [type]
		types.append(type)
	}
	let last = try #require(types.last)
	let object = try runtime.makeInstance(of: last)
	_ = runtime.heap.addPermanentRoot(object)
	return object
}

private func callMethodOutcome(_ runtime: inout Runtime, on object: Value, _ argument: Int64) -> RunOutcome {
	let symbol = runtime.symbols.intern("m")
	do throws(Raise) {
		let value = try runtime.callMethod(symbol, on: object, [.int(argument)])
		return .value(value)
	} catch {
		return .fault(runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded"))
	}
}

// MARK: Multi

@Suite("Redispatch along the candidates of a multi")
struct RedispatchMultiTests {
	@Test(arguments: HeapMode.allCases)
	func callsameGoesToTheNextCandidate(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [
			try makeCandidate(&runtime, .any, digit: 2, .stop),
			try makeCandidate(&runtime, .int, digit: 1, .same),
		])
		// 150 is the Int candidate with the argument 5, 250 the Any one.
		let outcome = runCode(&runtime, dispatcher, [.int(5)])
		#expect(outcome == .value(.int(150_250)))
	}

	@Test(arguments: HeapMode.allCases)
	func theLastCandidateFindsNothingLeft(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [try makeCandidate(&runtime, .int, digit: 1, .same)])
		let outcome = runCode(&runtime, dispatcher, [.int(5)])
		#expect(outcome == .value(.int(150 * 1000 - 1)))
	}

	@Test(arguments: HeapMode.allCases)
	func eachCallsameTakesTheNextCandidate(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [
			try makeCandidate(&runtime, .any, digit: 3, .stop),
			try makeCandidate(&runtime, .cool, digit: 2, .stop),
			try makeCandidate(&runtime, .int, digit: 1, .sameTwice),
		])
		let outcome = runCode(&runtime, dispatcher, [.int(5)])
		#expect(outcome == .value(.int(150_250_350)))
	}

	@Test(arguments: HeapMode.allCases)
	func callwithPassesItsOwnArgumentAlongTheSameList(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [
			try makeCandidate(&runtime, .any, digit: 2, .stop),
			try makeCandidate(&runtime, .int, digit: 1, .with(7)),
		])
		let outcome = runCode(&runtime, dispatcher, [.int(5)])
		#expect(outcome == .value(.int(150_270)))
	}

	@Test(arguments: HeapMode.allCases)
	func lastcallLeavesNothing(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [
			try makeCandidate(&runtime, .any, digit: 2, .stop),
			try makeCandidate(&runtime, .int, digit: 1, .last),
		])
		let outcome = runCode(&runtime, dispatcher, [.int(5)])
		#expect(outcome == .value(.int(150 * 1000 - 1)))
	}

	@Test(arguments: HeapMode.allCases)
	func aCandidateThatDoesNotTakeTheCallIsNotInTheList(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeDispatcher(&runtime, [
			try makeCandidate(&runtime, .str, digit: 2, .stop),
			try makeCandidate(&runtime, .int, digit: 1, .same),
		])
		let outcome = runCode(&runtime, dispatcher, [.int(5)])
		#expect(outcome == .value(.int(150 * 1000 - 1)))
	}

	@Test(arguments: HeapMode.allCases)
	func aPlainRoutineHasNoDispatcher(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try makeCandidate(&runtime, .int, digit: 1, .same)
		let outcome = runCode(&runtime, routine, [.int(5)])
		#expect(outcome.failure?.typeName == "X::NoDispatcher", "\(outcome)")
	}
}

// MARK: Methods

@Suite("Redispatch along the classes of a method")
struct RedispatchMethodTests {
	@Test(arguments: HeapMode.allCases)
	func callsameGoesToTheMethodOfTheParentAndOn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let object = try makeChain(&runtime, [.stop, .same, .same])
		let outcome = callMethodOutcome(&runtime, on: object, 5)
		// The method of C1 gives 250 * 1000 + 150 = 250_150; the method of
		// C2 puts its own 350 * 1000 in front, and the two overlap:
		// 350_000 + 250_150 = 600_150.
		#expect(outcome == .value(.int(600_150)))
	}

	@Test(arguments: HeapMode.allCases)
	func theMethodOfTheRootFindsNothingLeft(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let object = try makeChain(&runtime, [.same])
		let outcome = callMethodOutcome(&runtime, on: object, 5)
		#expect(outcome == .value(.int(150 * 1000 - 1)))
	}

	@Test(arguments: HeapMode.allCases)
	func callwithKeepsTheInvocant(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let object = try makeChain(&runtime, [.stop, .with(7)])
		let outcome = callMethodOutcome(&runtime, on: object, 5)
		#expect(outcome == .value(.int(250_170)))
	}

	@Test(arguments: HeapMode.allCases)
	func theSecondCallsameOfAMethodTakesTheClassBehind(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let object = try makeChain(&runtime, [.stop, .stop, .sameTwice])
		let outcome = callMethodOutcome(&runtime, on: object, 5)
		#expect(outcome == .value(.int(350_250_150)))
	}
}

// MARK: Candidates

@Suite("The candidates of a routine")
struct CandidateValueTests {
	@Test(arguments: HeapMode.allCases)
	func aDispatcherGivesItsCandidatesInTheOrderOfDeclaration(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try makeCandidate(&runtime, .any, digit: 1, .stop)
		let second = try makeCandidate(&runtime, .int, digit: 2, .stop)
		let dispatcher = try makeDispatcher(&runtime, [first, second])
		let values = runtime.candidateValues(of: dispatcher)
		#expect(values == [first, second])
	}

	@Test(arguments: HeapMode.allCases)
	func aPlainRoutineIsItsOwnCandidateAndOtherValuesHaveNone(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try makeCandidate(&runtime, .int, digit: 1, .stop)
		let container = try makeContainer(&runtime, holding: routine)
		let ofRoutine = runtime.candidateValues(of: routine)
		let ofContainer = runtime.candidateValues(of: container)
		let ofNumber = runtime.candidateValues(of: .int(1))
		#expect(ofRoutine == [routine])
		#expect(ofContainer == [routine])
		#expect(ofNumber.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func theAcceptingCandidatesComeInTheOrderACallTriesThem(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let ofAny = try makeCandidate(&runtime, .any, digit: 1, .stop)
		let ofInt = try makeCandidate(&runtime, .int, digit: 2, .stop)
		let ofStr = try makeCandidate(&runtime, .str, digit: 3, .stop)
		let dispatcher = try makeDispatcher(&runtime, [ofAny, ofInt, ofStr])
		let forInt = try runtime.acceptingCandidates(of: dispatcher, [.int(1)])
		#expect(forInt == [ofInt, ofAny])
		let text = rootedString(&runtime, "text")
		let forText = try runtime.acceptingCandidates(of: dispatcher, [text])
		#expect(forText == [ofStr, ofAny])
		let forNone = try runtime.acceptingCandidates(of: dispatcher, [])
		#expect(forNone.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func tiedCandidatesAreBothAccepted(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try makeCandidate(&runtime, .int, digit: 1, .stop)
		let second = try makeCandidate(&runtime, .int, digit: 2, .stop)
		let dispatcher = try makeDispatcher(&runtime, [first, second])
		let accepted = try runtime.acceptingCandidates(of: dispatcher, [.int(1)])
		#expect(accepted == [first, second])
	}

	@Test(arguments: HeapMode.allCases)
	func aPlainRoutineAcceptsOrNot(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let routine = try makeCandidate(&runtime, .int, digit: 1, .stop)
		let taken = try runtime.acceptingCandidates(of: routine, [.int(1)])
		let refused = try runtime.acceptingCandidates(of: routine, [.num(1.5)])
		let surplus = try runtime.acceptingCandidates(of: routine, [.int(1), .int(2)])
		#expect(taken == [routine])
		#expect(refused.isEmpty)
		#expect(surplus.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func whatCannotBeCalledIsRefused(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var refused = false
		do throws(Raise) {
			_ = try runtime.acceptingCandidates(of: .int(1), [])
		} catch {
			refused = true
			_ = runtime.takeFault()
		}
		#expect(refused)
	}
}
