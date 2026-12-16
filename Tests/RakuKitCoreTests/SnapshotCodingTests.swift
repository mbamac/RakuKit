// Tests of writing a snapshot as bytes and reading it back
// (`Runtime.encodeSnapshot(_:)`, `Runtime.decodeSnapshot(_:baseline:)`): a
// runtime that takes a decoded snapshot over has the state of the source,
// section by section of the digest, and what ran in the source runs in it;
// the fields of a code object and of a class that no section of the digest
// reads are compared one by one, because the digest cannot tell when one of
// them was left out of the written form; bytes that are cut short or have a
// tail are no snapshot; a payload that has no written form has no bytes.
//
// Every test that allocates runs with the plain heap and with the stress
// heap, which collects before every allocation; a decoded snapshot is placed
// without a collection, so the tests collect once after comparing the
// digests, as the caller has to, and then go on using the state.
//
// The expected values of the fields are written out from how the code was
// built (a handler was added, a line was set), not computed from the source
// runtime; the comparison with the source covers the rest. What a hash does
// after it was read back from another process, whose seed of hashing is
// another, cannot be tested here: both runtimes of a test share the seed.

import RakuKitCore
import Testing

// MARK: Code with every field

/// The handles of the code objects `populateRichCode` made.
struct RichCodeFixture: Sendable {
	/// Binds five parameters of every kind that is called; returns the
	/// second.
	var routine: Value
	/// Has handlers, a leave action and lines; returns 1.
	var guarded: Value
	/// Never called: marks, registers, parameters of the rarer kinds.
	var marked: Value
}

// The parameters of the routine: two positional, a named one, a slurpy
// array and a slurpy hash, each with several fields set.
private func richParameters(_ runtime: inout Runtime) -> [ParameterInfo] {
	var first = ParameterInfo(name: "$x", type: .int)
	first.shown = "Int $x"
	first.isConstrained = true
	var second = ParameterInfo(name: "$y", type: .any)
	second.isOptional = true
	second.hasDefault = true
	second.absentType = .str
	second.definedness = .defined
	var named = ParameterInfo(name: "$n", type: .any)
	named.kind = .named
	named.names = [runtime.symbols.intern("n"), runtime.symbols.intern("nn")]
	named.isOptional = true
	named.absentType = .int
	named.shown = ":$n"
	named.isRW = true
	var rest = ParameterInfo(name: "@rest")
	rest.kind = .slurpyPositional
	rest.sigil = .array
	rest.slurp = .singleArgument
	var options = ParameterInfo(name: "%options")
	options.kind = .slurpyNamed
	options.sigil = .hash
	return [first, second, named, rest, options]
}

private func makeRichRoutine(_ runtime: inout Runtime) throws -> Value {
	let parameters = richParameters(&runtime)
	var builder = CodeBuilder(name: "rich routine", parameterCount: parameters.count)
	builder.sourceName = "rich/routine.raku"
	builder.bindsSignature = true
	builder.closureType = .routine
	builder.returnType = .int
	for (position, info) in parameters.enumerated() {
		builder.declareParameter(position, info)
	}
	builder.currentLine = 11
	builder.emit(.ret, builder.parameter(1))
	return try assembleCode(&runtime, builder)
}

// Handlers of two kinds, a leave action and instructions on five lines.
private func makeRichGuarded(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "rich guarded", parameterCount: 0)
	builder.sourceName = "rich/guarded.raku"
	let result = builder.newRegister()
	let cell = builder.newRegister()
	let leaver = builder.newRegister()
	let start = builder.newLabel()
	let end = builder.newLabel()
	let caught = builder.newLabel()
	let looped = builder.newLabel()
	builder.currentLine = 3
	builder.emitLoadInt(leaver, 0)
	builder.bind(start)
	builder.currentLine = 4
	builder.emitLoadInt(result, 1)
	builder.bind(end)
	builder.currentLine = 5
	builder.emit(.ret, result)
	builder.bind(caught)
	builder.currentLine = 6
	builder.emitLoadInt(result, 2)
	builder.emit(.ret, result)
	builder.bind(looped)
	builder.currentLine = 7
	builder.emitLoadInt(result, 3)
	builder.emit(.ret, result)
	builder.addHandler(from: start, to: end, target: caught, categories: .catch, storingInto: cell)
	let name = builder.constant(label: "OUTER", line: 2)
	builder.addLoopHandler(from: start, to: end, target: looped, categories: [.next, .last], label: name)
	builder.addLeaveAction(from: start, to: end, running: leaver, passing: cell, outcome: nil, flags: [.onSuccess])
	return try assembleCode(&runtime, builder)
}

// Code that is never run: every mark, both special registers, parameters of
// the rarer kinds, a dynamic variable.
private func makeRichMarked(_ runtime: inout Runtime) throws -> Value {
	var invocant = ParameterInfo(name: "$self", type: .any)
	invocant.isInvocant = true
	var native = ParameterInfo(name: "$count", type: .int)
	native.native = .int
	var literal = ParameterInfo(name: "$literal", type: .int)
	literal.isLiteral = true
	var dynamic = ParameterInfo(name: "$*level", type: .any)
	dynamic.isDynamic = true
	dynamic.subSignature = 3
	dynamic.definedness = .undefined
	var capture = ParameterInfo(name: "|c")
	capture.kind = .capture
	let parameters = [invocant, native, literal, dynamic, capture]
	var builder = CodeBuilder(name: "rich marked", parameterCount: parameters.count)
	builder.sourceName = "rich/marked.raku"
	builder.bindsSignature = true
	builder.ignoresUnexpectedNamed = true
	builder.isDefaultCandidate = true
	builder.closureType = .method
	builder.returnType = .int
	builder.marks = [.exported, .hiddenFromBacktrace]
	for (position, info) in parameters.enumerated() {
		builder.declareParameter(position, info)
	}
	let matched = builder.newRegister()
	builder.matchRegister = matched
	let token = builder.newRegister()
	builder.returnRegister = token
	builder.addDynamicVariable(runtime.symbols.intern("$*level"), in: builder.parameter(3))
	builder.emit(.ret, matched)
	return try assembleCode(&runtime, builder)
}

/// Makes the code objects of `RichCodeFixture`; every one is rooted.
func populateRichCode(_ runtime: inout Runtime) throws -> RichCodeFixture {
	let routine = try makeRichRoutine(&runtime)
	let guarded = try makeRichGuarded(&runtime)
	let marked = try makeRichMarked(&runtime)
	return RichCodeFixture(routine: routine, guarded: guarded, marked: marked)
}

// MARK: Reading the fields

/// What a code object says about itself through the public interface of the
/// core: all of it, because the digest of the state reads none of it.
struct CodeFacts: Equatable, Sendable {
	var name: String
	var sourceName: String
	var registerCount: Int
	var instructionCount: Int
	var constantCount: Int
	var parameterCount: Int
	var requiredParameterCount: Int
	var bindsSignature: Bool
	var marks: RoutineMarks
	var returnRegister: Int?
	var matchRegister: Int?
	var captureCount: Int
	var closureType: TypeID
	var returnType: TypeID
	var parameters: [ParameterInfo]
	var handlers: [HandlerInfo]
	var leaves: [LeaveInfo]
	var lines: [Int?]
}

func codeFacts(_ runtime: inout Runtime, _ callable: Value) -> CodeFacts {
	let code = runtime.heap.code(of: callable.ref)
	let instructionCount = runtime.heap.instructionCount(of: code)
	var lines: [Int?] = []
	var instruction = 0
	while instruction < instructionCount {
		lines.append(runtime.heap.line(ofInstruction: instruction, in: code))
		instruction += 1
	}
	return CodeFacts(
		name: runtime.heap.name(ofCode: code),
		sourceName: runtime.heap.sourceName(ofCode: code),
		registerCount: runtime.heap.registerCount(of: code),
		instructionCount: instructionCount,
		constantCount: runtime.heap.constantCount(of: code),
		parameterCount: runtime.heap.parameterCount(of: code),
		requiredParameterCount: runtime.heap.requiredParameterCount(of: code),
		bindsSignature: runtime.heap.bindsSignature(of: code),
		marks: runtime.heap.marks(ofCode: code),
		returnRegister: runtime.heap.returnRegister(of: code),
		matchRegister: runtime.heap.matchRegister(of: code),
		captureCount: runtime.heap.captureCount(of: code),
		closureType: runtime.heap.closureType(of: code),
		returnType: runtime.heap.returnType(ofCode: code),
		parameters: runtime.heap.parameters(of: code),
		handlers: runtime.heap.handlers(of: code),
		leaves: runtime.heap.leaveActions(of: code),
		lines: lines
	)
}

/// The facts of every code object of the fixtures, and the plans of
/// constructing the objects of the classes of the base fixture.
struct CodingReport: Equatable, Sendable {
	var names: [String]
	var facts: [CodeFacts]
	var plans: [[ConstructionStep]]
}

func codingReport(_ runtime: inout Runtime, _ fixture: SnapshotFixture, _ rich: RichCodeFixture) -> CodingReport {
	let callables = [
		("routine", rich.routine), ("guarded", rich.guarded), ("marked", rich.marked),
		("counter reader", fixture.counterReader), ("counter writer", fixture.counterWriter),
	]
	var names: [String] = []
	var facts: [CodeFacts] = []
	for (name, callable) in callables {
		names.append(name)
		facts.append(codeFacts(&runtime, callable))
	}
	var plans: [[ConstructionStep]] = []
	for type in [fixture.animal, fixture.dog, fixture.circle] {
		plans.append(runtime.constructionPlan(of: type))
	}
	return CodingReport(names: names, facts: facts, plans: plans)
}

// MARK: Sources and copies

/// A snapshot written as bytes, with what is needed to compare a copy to
/// its source; made by a runtime that is gone when the value is returned.
struct CodedSource: Sendable {
	var snapshot: RuntimeSnapshot
	var baseline: RuntimeBaseline
	var fixture: SnapshotFixture
	var rich: RichCodeFixture
	var bytes: [UInt8]
	/// The digest of the source right after the snapshot was taken.
	var digest: StateDigest
	/// What the source said about its code and classes afterwards.
	var report: CodingReport
	/// What the source showed when it was used afterwards.
	var observations: [String]
}

func makeCodedSource(mode: HeapMode) throws -> CodedSource {
	var runtime = try makeVMRuntime(mode)
	let baseline = runtime.captureBaseline()
	let fixture = try populateSnapshotSource(&runtime)
	let rich = try populateRichCode(&runtime)
	let snapshot = try runtime.captureSnapshot(baseline: baseline)
	let encoded = runtime.encodeSnapshot(snapshot)
	let bytes = try #require(encoded, "the snapshot of the source has a written form")
	let digest = runtime.stateDigest()
	let report = codingReport(&runtime, fixture, rich)
	let observations = observeSnapshotState(&runtime, fixture)
	return CodedSource(
		snapshot: snapshot, baseline: baseline, fixture: fixture, rich: rich, bytes: bytes, digest: digest, report: report,
		observations: observations)
}

/// Reads bytes as a snapshot for a runtime. The bytes are copied to memory
/// of a known alignment first, as a file read into memory would be, so that
/// a prefix or a longer run of the bytes starts where the whole did.
func decodeBytes(_ bytes: [UInt8], by runtime: borrowing Runtime, baseline: RuntimeBaseline) -> RuntimeSnapshot? {
	let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: max(bytes.count, 1), alignment: 16)
	defer { buffer.deallocate() }
	bytes.withUnsafeBytes { source in
		if let base = buffer.baseAddress, let from = source.baseAddress {
			base.copyMemory(from: from, byteCount: bytes.count)
		}
	}
	let readable = UnsafeRawBufferPointer(rebasing: buffer[0..<bytes.count])
	return runtime.decodeSnapshot(readable, baseline: baseline)
}

// MARK: Fidelity

@Suite("Snapshot coding: fidelity")
struct SnapshotCodingFidelityTests {
	@Test(arguments: HeapMode.allCases)
	func aDecodedSnapshotGivesTheStateOfItsSource(mode: HeapMode) throws {
		let source = try makeCodedSource(mode: mode)
		var copy = try makeVMRuntime(mode)
		let baseline = copy.captureBaseline()
		let sameBaseline = baseline == source.baseline
		#expect(sameBaseline)
		let decoded = decodeBytes(source.bytes, by: copy, baseline: baseline)
		let snapshot = try #require(decoded, "the bytes of the source are a snapshot")
		try copy.adopt(snapshot, baseline: baseline)
		let digest = copy.stateDigest()
		let differing = digest.differingSections(from: source.digest)
		#expect(differing.isEmpty, "differing sections: \(differing)")
		// A heap that collects as the caller of a stress heap has to, and
		// then the state is used.
		copy.heap.collect()
		let observations = observeSnapshotState(&copy, source.fixture)
		#expect(!source.observations.isEmpty)
		#expect(observations == source.observations)
		let name = copy.types.name(of: source.fixture.dog)
		#expect(name == "Dog")
	}

	@Test("the fields no section of the digest reads are the fields of the source: parameters, handlers, leave actions, lines, marks, registers, plans", arguments: HeapMode.allCases)
	func theFieldsOfCodeAndClassesAreKept(mode: HeapMode) throws {
		let source = try makeCodedSource(mode: mode)
		var copy = try makeVMRuntime(mode)
		let baseline = copy.captureBaseline()
		let decoded = decodeBytes(source.bytes, by: copy, baseline: baseline)
		let snapshot = try #require(decoded, "the bytes of the source are a snapshot")
		try copy.adopt(snapshot, baseline: baseline)
		copy.heap.collect()
		let report = codingReport(&copy, source.fixture, source.rich)
		#expect(report.names == source.report.names)
		for (index, name) in source.report.names.enumerated() {
			#expect(report.facts[index] == source.report.facts[index], "\(name) of the copy: \(report.facts[index])")
		}
		for (index, plan) in source.report.plans.enumerated() {
			#expect(report.plans[index] == plan, "plan \(index)")
		}
		// What was built in is what the copy has, not only what the source
		// says: the same facts written out from the builders above.
		let routine = report.facts[0]
		#expect(routine.name == "rich routine")
		#expect(routine.sourceName == "rich/routine.raku")
		#expect(routine.parameters.count == 5)
		#expect(routine.parameters.map(\.name) == ["$x", "$y", "$n", "@rest", "%options"])
		#expect(routine.parameters.map(\.kind) == [.positional, .positional, .named, .slurpyPositional, .slurpyNamed])
		#expect(routine.parameters[0].shown == "Int $x")
		#expect(routine.parameters[0].isConstrained)
		#expect(routine.parameters[1].hasDefault && routine.parameters[1].isOptional)
		#expect(routine.parameters[1].absentType == .str)
		#expect(routine.parameters[1].definedness == .defined)
		#expect(routine.parameters[2].names.count == 2)
		#expect(routine.parameters[2].isRW)
		#expect(routine.parameters[3].slurp == .singleArgument)
		#expect(routine.parameters[4].sigil == .hash)
		#expect(routine.bindsSignature)
		#expect(routine.returnType == .int)
		#expect(routine.closureType == .routine)

		let guarded = report.facts[1]
		#expect(guarded.handlers.count == 2)
		#expect(guarded.handlers[0].action == .unwindAndStore)
		#expect(guarded.handlers[0].categories == .catch)
		#expect(guarded.handlers[1].categories == [.next, .last])
		#expect(guarded.handlers[1].label != HandlerInfo.noLabel)
		#expect(guarded.leaves.count == 1)
		#expect(guarded.leaves[0].flags & LeaveInfo.Flags.onSuccess.rawValue != 0)
		#expect(Set(guarded.lines.compactMap { $0 }) == [3, 4, 5, 6, 7])

		let marked = report.facts[2]
		#expect(marked.marks == [.exported, .hiddenFromBacktrace])
		#expect(marked.returnRegister != nil)
		#expect(marked.matchRegister != nil)
		#expect(marked.parameters.map(\.kind) == [.positional, .positional, .positional, .positional, .capture])
		#expect(marked.parameters[0].isInvocant)
		#expect(marked.parameters[1].native == .int)
		#expect(marked.parameters[2].isLiteral)
		#expect(marked.parameters[3].isDynamic)
		#expect(marked.parameters[3].subSignature == 3)
		#expect(marked.parameters[3].definedness == .undefined)

		// Closures that capture: the count of captures is the code's.
		#expect(report.facts[3].captureCount == 1)
		#expect(report.facts[4].captureCount == 1)
		// Dog and Animal have a default of an attribute to apply, Circle
		// none.
		#expect(!report.plans[0].isEmpty)
		#expect(report.plans[2].count <= report.plans[0].count)
	}

	@Test(arguments: HeapMode.allCases)
	func theCodeOfTheCopyRuns(mode: HeapMode) throws {
		let source = try makeCodedSource(mode: mode)
		var copy = try makeVMRuntime(mode)
		let baseline = copy.captureBaseline()
		let decoded = decodeBytes(source.bytes, by: copy, baseline: baseline)
		let snapshot = try #require(decoded, "the bytes of the source are a snapshot")
		try copy.adopt(snapshot, baseline: baseline)
		copy.heap.collect()
		// The second parameter of the routine, after the signature was bound.
		let bound = runCode(&copy, source.rich.routine, [.int(1), .int(2)])
		#expect(bound.returned == .int(2), "\(bound)")
		let guarded = runCode(&copy, source.rich.guarded)
		#expect(guarded.returned == .int(1), "\(guarded)")
	}

	@Test("two runtimes that took the same decoded snapshot do not share what they do", arguments: HeapMode.allCases)
	func copiesOfADecodedSnapshotAreIndependent(mode: HeapMode) throws {
		let source = try makeCodedSource(mode: mode)
		var first = try makeVMRuntime(mode)
		let firstBaseline = first.captureBaseline()
		let decoded = decodeBytes(source.bytes, by: first, baseline: firstBaseline)
		let snapshot = try #require(decoded, "the bytes of the source are a snapshot")
		var second = try makeVMRuntime(mode)
		let secondBaseline = second.captureBaseline()
		try first.adopt(snapshot, baseline: firstBaseline)
		try second.adopt(snapshot, baseline: secondBaseline)
		let written = runCode(&first, source.fixture.counterWriter)
		let writtenCell = try #require(written.returned, "\(written)")
		let writtenValue = first.heap.decont(writtenCell)
		#expect(writtenValue == .int(99))
		let read = runCode(&second, source.fixture.counterReader)
		let readCell = try #require(read.returned, "\(read)")
		let readValue = second.heap.decont(readCell)
		#expect(readValue == .int(41))
		let again = runCode(&first, source.fixture.counterReader)
		let againCell = try #require(again.returned, "\(again)")
		let againValue = first.heap.decont(againCell)
		#expect(againValue == .int(99))
	}

	@Test("a hash that was read back finds its keys, takes new ones and forgets deleted ones", arguments: HeapMode.allCases)
	func hashesWorkInTheCopy(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		let hash = source.makeHash()
		keepAlive(&source.heap, hash.ref)
		for index in 0..<300 {
			try source.hashStore(hash.ref, key: "key\(index)", .int(Int64(index)))
		}
		let removed = source.hashDelete(hash.ref, "key7")
		let removedValue = source.heap.decont(removed)
		#expect(removedValue == .int(7))
		let snapshot = try source.captureSnapshot(baseline: baseline)
		let encoded = source.encodeSnapshot(snapshot)
		let bytes = try #require(encoded, "the snapshot has a written form")

		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		let decoded = decodeBytes(bytes, by: copy, baseline: copyBaseline)
		let image = try #require(decoded, "the bytes are a snapshot")
		try copy.adopt(image, baseline: copyBaseline)
		copy.heap.collect()
		let restored = copy.heap.hashCount(hash.ref)
		#expect(restored == 299)
		for index in 0..<300 {
			let found = copy.hashFind(hash.ref, "key\(index)")
			if index == 7 {
				#expect(found.isAbsent, "key7 was deleted")
			} else {
				let foundValue = copy.heap.decont(found)
				#expect(foundValue == .int(Int64(index)), "key\(index)")
			}
		}
		try copy.hashStore(hash.ref, key: "fresh", .int(1000))
		try copy.hashStore(hash.ref, key: "key7", .int(70))
		let grown = copy.heap.hashCount(hash.ref)
		#expect(grown == 301)
		let fresh = copy.hashFind(hash.ref, "fresh")
		let freshValue = copy.heap.decont(fresh)
		#expect(freshValue == .int(1000))
		let again = copy.hashFind(hash.ref, "key7")
		let againValue = copy.heap.decont(again)
		#expect(againValue == .int(70))
		let gone = copy.hashDelete(hash.ref, "key8")
		let goneValue = copy.heap.decont(gone)
		#expect(goneValue == .int(8))
		let missing = copy.hashFind(hash.ref, "key8")
		#expect(missing.isAbsent)
		let shrunk = copy.heap.hashCount(hash.ref)
		#expect(shrunk == 300)
	}
}

// MARK: Bytes that are no snapshot

@Suite("Snapshot coding: bytes that are no snapshot")
struct SnapshotCodingRefusalTests {
	// The lengths a prefix of the bytes is cut at: every one of the first
	// bytes, then evenly all the way, then the last ones.
	private static func cuts(of count: Int) -> [Int] {
		var cuts: [Int] = Array(0..<min(64, count))
		let step = max(1, count / 48)
		var at = 64
		while at < count {
			cuts.append(at)
			at += step
		}
		var back = 1
		while back <= 16 && count - back >= 64 {
			cuts.append(count - back)
			back += 1
		}
		return cuts
	}

	@Test("bytes cut anywhere, a tail behind the end and no bytes at all are no snapshot")
	func cutAndExtendedBytesAreRefused() throws {
		let source = try makeCodedSource(mode: .plain)
		let runtime = try makeVMRuntime(.plain)
		let baseline = runtime.captureBaseline()
		let whole = decodeBytes(source.bytes, by: runtime, baseline: baseline)
		#expect(whole != nil, "the whole bytes are a snapshot")
		let empty = decodeBytes([], by: runtime, baseline: baseline)
		#expect(empty == nil)
		var accepted: [Int] = []
		for cut in Self.cuts(of: source.bytes.count) {
			let prefix = decodeBytes(Array(source.bytes[0..<cut]), by: runtime, baseline: baseline)
			if prefix != nil {
				accepted.append(cut)
			}
		}
		#expect(accepted.isEmpty, "prefixes of these lengths were taken for snapshots: \(accepted)")
		var extended: [Int] = []
		for tail in [1, 7, 8, 9, 64, 1000] {
			let longer = decodeBytes(source.bytes + [UInt8](repeating: 0, count: tail), by: runtime, baseline: baseline)
			if longer != nil {
				extended.append(tail)
			}
		}
		#expect(extended.isEmpty, "bytes with tails of these lengths were taken for snapshots: \(extended)")
	}

	@Test("bytes of the wrong kind of thing, each of one value, are no snapshot")
	func plainWrongBytesAreRefused() throws {
		let runtime = try makeVMRuntime(.plain)
		let baseline = runtime.captureBaseline()
		let zeros = decodeBytes([UInt8](repeating: 0, count: 4096), by: runtime, baseline: baseline)
		#expect(zeros == nil)
		let ones = decodeBytes([UInt8](repeating: 0xFF, count: 4096), by: runtime, baseline: baseline)
		#expect(ones == nil)
		let text = decodeBytes(Array("this is a text, not a snapshot".utf8), by: runtime, baseline: baseline)
		#expect(text == nil)
	}

	@Test("a refused read leaves the runtime as it was and a snapshot of it can still be made", arguments: HeapMode.allCases)
	func aRefusedReadChangesNothing(mode: HeapMode) throws {
		let source = try makeCodedSource(mode: mode)
		var runtime = try makeVMRuntime(mode)
		let baseline = runtime.captureBaseline()
		let before = runtime.stateDigest()
		let refused = decodeBytes(Array(source.bytes[0..<(source.bytes.count / 2)]), by: runtime, baseline: baseline)
		#expect(refused == nil)
		let after = runtime.stateDigest()
		#expect(after == before)
		let decoded = decodeBytes(source.bytes, by: runtime, baseline: baseline)
		let snapshot = try #require(decoded, "the whole bytes are a snapshot after a refused read")
		try runtime.adopt(snapshot, baseline: baseline)
		let adopted = runtime.stateDigest()
		#expect(adopted == source.digest)
	}
}

// MARK: Payloads without a written form

@Suite("Snapshot coding: payloads")
struct SnapshotCodingPayloadTests {
	@Test("a payload of a kind the runtime does not know how to write gives no bytes, and every copy of it is destroyed", arguments: HeapMode.allCases)
	func aPayloadWithoutAWrittenFormHasNoBytes(mode: HeapMode) throws {
		let tally = SnapshotTally()
		do {
			var runtime = try makeVMRuntime(mode)
			let setup = try preparePayloadRuntime(&runtime, tally)
			let baseline = runtime.captureBaseline()
			let ref = runtime.heap.allocateWithPayload(
				type: setup.type, payload: SnapshotTalliedPayload(tally: tally, tag: 5), kind: setup.tallied)
			keepAlive(&runtime.heap, ref)
			// A snapshot of it can be taken: the kind has a copier.
			let snapshot = try runtime.captureSnapshot(baseline: baseline)
			// The payload of the source and the copy of the image.
			#expect(tally.made == 2)
			let encoded = runtime.encodeSnapshot(snapshot)
			#expect(encoded == nil, "bytes were written for a payload that has no written form")
			// Writing makes no payload and loses none.
			#expect(tally.made == 2)
			#expect(tally.destroyed == 0)
		}
		#expect(tally.destroyed == tally.made, "made \(tally.made), destroyed \(tally.destroyed)")
	}

	@Test("the state of the fixture has a written form, and the same snapshot written twice gives the same bytes", arguments: HeapMode.allCases)
	func theStateOfAFixtureHasAWrittenForm(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let baseline = runtime.captureBaseline()
		_ = try populateSnapshotSource(&runtime)
		let snapshot = try runtime.captureSnapshot(baseline: baseline)
		let first = runtime.encodeSnapshot(snapshot)
		let second = runtime.encodeSnapshot(snapshot)
		let bytes = try #require(first, "the snapshot has a written form")
		// The same snapshot, written twice, gives the same bytes.
		#expect(second == bytes)
	}
}
