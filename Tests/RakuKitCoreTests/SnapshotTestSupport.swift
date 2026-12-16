// Shared pieces of the snapshot tests: a runtime with a state worth copying
// (classes, roles, subsets, closures with captures, `multi`, strings, big
// numbers, hashes, lists, sequences), a list of what that state does when
// it is used, a report of where two runtimes differ, and threads that run
// at the same time.
//
// A snapshot keeps the numbers of its source (types, symbols, roots,
// granules), so every `Value` and `TypeID` the source handed out is right
// in a runtime that took the snapshot over; the fixture below relies on
// that.
//
// Everything is built through the public interface of the core.

import Foundation
import RakuKitCore
import Testing

// MARK: Fixture

/// The handles of what `populateSnapshotSource` made. All of them are
/// rooted in the runtime they were made in.
struct SnapshotFixture: Sendable {
	var animal: TypeID
	var dog: TypeID
	var shape: TypeID
	var circle: TypeID
	var shapeOfInt: TypeID
	var positive: TypeID
	var dogObject: Value
	var counter: Value
	var counterReader: Value
	var counterWriter: Value
	var dispatcher: Value
	var shortText: Value
	var longText: Value
	var bigNumber: Value
	var fraction: Value
	var hash: Value
	var longList: Value
	var seqOfList: Value
	var pendingGather: Value
	var drainedGather: Value
}

/// The length of the long string of the fixture, in characters.
let snapshotLongTextLength = 5000

/// The number of elements of the long list of the fixture; with 16 bytes
/// to a slot the list is a large object.
let snapshotLongListCount = 3000

// A method of a class that returns its tag.
private func snapshotMethod(_ runtime: inout Runtime, owner: TypeID, tag: Int64) throws -> Value {
	var builder = CodeBuilder(name: "method \(tag)", parameterCount: 1)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.ignoresUnexpectedNamed = true
	builder.declareParameter(0, name: "self", type: owner)
	let result = builder.newRegister()
	builder.emitLoadInt(result, tag)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// The code of a default value: takes the object and returns a number.
private func snapshotThunk(_ runtime: inout Runtime, value: Int64) throws -> Value {
	var builder = CodeBuilder(name: "default \(value)", parameterCount: 1)
	let result = builder.newRegister()
	builder.emitLoadInt(result, value)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// The body of a role: takes the class and returns its tag.
private func snapshotRoleBody(_ runtime: inout Runtime, tag: Int64) throws -> Value {
	var builder = CodeBuilder(name: "role body \(tag)", parameterCount: 1)
	builder.declareParameter(0, name: "$class", type: .any)
	let result = builder.newRegister()
	builder.emitLoadInt(result, tag)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// The condition of a subset: takes the value and returns 1.
private func snapshotCondition(_ runtime: inout Runtime) throws -> Value {
	var builder = CodeBuilder(name: "condition", parameterCount: 1)
	builder.declareParameter(0, name: "$_", type: .any)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 1)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A candidate of the given parameter types that returns its tag.
private func snapshotCandidate(_ runtime: inout Runtime, types parameterTypes: [TypeID], tag: Int64) throws -> Value {
	let names = ["$a", "$b", "$c"]
	var builder = CodeBuilder(name: "candidate \(tag)", parameterCount: parameterTypes.count)
	for (index, type) in parameterTypes.enumerated() {
		builder.declareParameter(index, name: names[index], type: type)
	}
	let result = builder.newRegister()
	builder.emitLoadInt(result, tag)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

// Code with one capture, a container: the reader returns it, the writer
// stores 99 in it first.
private func snapshotCounterCode(_ runtime: inout Runtime, writing: Bool) throws -> Value {
	var builder = CodeBuilder(name: writing ? "counter writer" : "counter reader", parameterCount: 0)
	_ = builder.capture(register: Register(0))
	let cell = builder.newRegister()
	builder.emitLoadCapture(cell, 0)
	if writing {
		let mark = builder.newRegister()
		builder.emitLoadInt(mark, 99)
		builder.emit(.assign, cell, mark)
	}
	builder.emit(.ret, cell)
	return try assembleCode(&runtime, builder)
}

// A producer that takes the values in turn.
private func snapshotTakes(_ runtime: inout Runtime, _ values: [Int64]) throws -> Value {
	let found = runtime.findRoutine("take")
	let take = try #require(found, "routine take")
	var builder = CodeBuilder(name: "producer", parameterCount: 0)
	let window = builder.newRegister()
	for value in values {
		builder.emitLoadInt(window, value)
		builder.emitCallNative(take, window, argumentCount: 1)
	}
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

/// A producer that takes the values in turn, as a `Seq` that has not
/// started; rooted.
func makeSnapshotGather(_ runtime: inout Runtime, _ values: [Int64]) throws -> Value {
	let code = try snapshotTakes(&runtime, values)
	let closure = makeRootedClosure(&runtime, of: code.ref)
	let made = runtime.makeGather(closure)
	return keepValue(&runtime, made)
}

/// Gives a fresh runtime a state that has most of what a program leaves
/// behind: classes with attributes, defaults and methods, a role composed
/// into a class and a parameterization of it, a subset, closures that
/// share a captured container, a `multi` that was called, short and long
/// strings, a big `Int`, a `Rat`, a hash, a long list, the variables of
/// the global package, a `Seq` of a list and two producers, one that has
/// not started and one that is over.
///
/// - Returns: The handles of the state.
func populateSnapshotSource(_ runtime: inout Runtime) throws -> SnapshotFixture {
	// Classes.
	let animal = try runtime.declareClass(name: "Animal")
	runtime.declareAttribute(AttributeDeclaration(name: "legs", isPublic: true), in: animal)
	let legsThunk = try snapshotThunk(&runtime, value: 4)
	try runtime.setAttributeDefault(legsThunk, forAttribute: 0, of: animal)
	let animalSpeak = try snapshotMethod(&runtime, owner: animal, tag: 1)
	try runtime.addCodeMethod("speak", to: animal, animalSpeak)
	runtime.composeClass(animal)
	let dog = try runtime.declareClass(name: "Dog", parents: [animal])
	let dogSpeak = try snapshotMethod(&runtime, owner: dog, tag: 2)
	try runtime.addCodeMethod("speak", to: dog, dogSpeak)
	runtime.composeClass(dog)
	let madeDog = try runtime.instantiate(dog)
	let dogObject = keepValue(&runtime, madeDog)

	// A role, a class it is composed into, and a parameterization.
	let shape = runtime.declareRole(name: "Shape")
	let shapeBody = try snapshotRoleBody(&runtime, tag: 7)
	try runtime.addRoleCandidate(shapeBody, to: shape)
	let circle = try runtime.declareClass(name: "Circle")
	_ = try runtime.beginComposition(of: shape, into: circle)
	runtime.composeClass(circle)
	let intObject = Value.object(runtime.types.typeObject(of: .int))
	let shapeOfInt = try runtime.parameterizeRole(shape, [intObject])

	// A subset.
	let positive = runtime.declareSubset(name: "Pos", base: .int)
	let condition = try snapshotCondition(&runtime)
	try runtime.setSubsetRefinement(condition, of: positive)

	// Closures over one container.
	let counter = try makeContainer(&runtime, holding: .int(41))
	let readerCode = try snapshotCounterCode(&runtime, writing: false)
	let writerCode = try snapshotCounterCode(&runtime, writing: true)
	let counterReader = makeRootedClosure(&runtime, of: readerCode.ref, capturing: [counter])
	let counterWriter = makeRootedClosure(&runtime, of: writerCode.ref, capturing: [counter])

	// A `multi` whose table of choices has been filled.
	let dispatcher = runtime.makeDispatcher(name: "pick")
	keepAlive(&runtime.heap, dispatcher.ref)
	let forInt = try snapshotCandidate(&runtime, types: [.int], tag: 10)
	try runtime.addCandidate(forInt, to: dispatcher)
	let forStr = try snapshotCandidate(&runtime, types: [.str], tag: 20)
	try runtime.addCandidate(forStr, to: dispatcher)
	let word = rootedString(&runtime, "word")
	_ = runCode(&runtime, dispatcher, [.int(1)])
	_ = runCode(&runtime, dispatcher, [word])

	// Strings, a big number, a fraction.
	let shortText = rootedString(&runtime, "short")
	let longText = rootedString(&runtime, String(repeating: "xyz", count: snapshotLongTextLength / 3) + "ab")
	let madeBig = runtime.makeInt(decimal: "123456789012345678901234567890123456789")
	let bigNumber = try #require(madeBig, "a big number")
	keepValue(&runtime, bigNumber)
	let madeFraction = runtime.makeRational(numerator: .int(3), denominator: .int(7), fat: false)
	let fraction = keepValue(&runtime, madeFraction)

	// A hash with values of several kinds.
	let hash = runtime.makeHash()
	keepAlive(&runtime.heap, hash.ref)
	try runtime.hashStore(hash.ref, key: "a", .int(1))
	let two = rootedString(&runtime, "two")
	try runtime.hashStore(hash.ref, key: "b", two)
	try runtime.hashStore(hash.ref, key: "c", bigNumber)

	// A list in the large space, and a `Seq` made of it.
	var elements: [Value] = []
	elements.reserveCapacity(snapshotLongListCount)
	for index in 0..<snapshotLongListCount {
		elements.append(.int(Int64(index)))
	}
	let longList = runtime.makeList(elements)
	keepAlive(&runtime.heap, longList.ref)
	let madeSeq = runtime.makeSeq(of: longList)
	let seqOfList = keepValue(&runtime, madeSeq)

	// Two producers: one waiting to start, one that has run to its end.
	let pendingGather = try makeSnapshotGather(&runtime, [1, 2, 3])
	let drainedGather = try makeSnapshotGather(&runtime, [10, 20])
	try runtime.drain(drainedGather)

	// Variables of the global package.
	let answer = runtime.globalVariable("$answer")
	try runtime.assign(.int(42), to: answer)
	let items = runtime.globalVariable("@items")
	runtime.listPush(items, .int(5))
	runtime.listPush(items, .int(6))

	return SnapshotFixture(
		animal: animal,
		dog: dog,
		shape: shape,
		circle: circle,
		shapeOfInt: shapeOfInt,
		positive: positive,
		dogObject: dogObject,
		counter: counter,
		counterReader: counterReader,
		counterWriter: counterWriter,
		dispatcher: dispatcher,
		shortText: shortText,
		longText: longText,
		bigNumber: bigNumber,
		fraction: fraction,
		hash: hash,
		longList: longList,
		seqOfList: seqOfList,
		pendingGather: pendingGather,
		drainedGather: drainedGather
	)
}

// MARK: Observing

/// A short, stable description of a value: the content of a string or of a
/// big number, the number itself, the numerator and denominator of a
/// fraction.
func describeSnapshotValue(_ runtime: inout Runtime, _ value: Value) -> String {
	let content = runtime.heap.decont(value)
	if content.isInt {
		return "int \(content.intValue)"
	}
	if content.isBool {
		return "bool \(content.boolValue)"
	}
	if runtime.heap.isStr(content) {
		let text = runtime.heap.string(of: content)
		return text.count > 16 ? "str of \(text.count) characters ending \(text.suffix(4))" : "str \(text)"
	}
	if runtime.heap.isBigInt(content) {
		return "big \(runtime.heap.intDecimalString(content))"
	}
	if content.isObject, runtime.heap.isRational(content) {
		let numerator = runtime.heap.intDecimalString(runtime.heap.numerator(of: content))
		let denominator = runtime.heap.intDecimalString(runtime.heap.denominator(of: content))
		return "rational \(numerator)/\(denominator)"
	}
	return "other"
}

private func snapshotFaultText(_ runtime: inout Runtime) -> String {
	let fault = runtime.takeFault()
	if let fault {
		return "fault \(fault.code)"
	}
	return "fault without a record"
}

// What calling code ends in, as text.
private func snapshotCallText(_ runtime: inout Runtime, _ callee: Value, _ arguments: [Value] = []) -> String {
	let outcome = runCode(&runtime, callee, arguments)
	switch outcome {
	case .value(let value):
		return describeSnapshotValue(&runtime, value)
	case .fault(let fault):
		return "fault \(fault.code)"
	}
}

// What calling a method by name ends in, as text.
private func snapshotMethodText(_ runtime: inout Runtime, _ name: String, on invocant: Value) -> String {
	let symbol = runtime.symbols.intern(name)
	do throws(Raise) {
		let value = try runtime.callMethod(symbol, on: invocant)
		return describeSnapshotValue(&runtime, value)
	} catch {
		return snapshotFaultText(&runtime)
	}
}

// What the value of a sequence at an index is, as text.
private func snapshotSeqText(_ runtime: inout Runtime, _ seq: Value, at index: Int) -> String {
	do throws(Raise) {
		let value = try runtime.seqValue(seq, at: index)
		return value.isAbsent ? "end" : describeSnapshotValue(&runtime, value)
	} catch {
		return snapshotFaultText(&runtime)
	}
}

/// Uses the state of the fixture and says what it found, line by line. A
/// runtime that took the state over from the runtime the fixture was made
/// in gives the same lines. The runtime is changed (objects are made,
/// producers run).
func observeSnapshotState(_ runtime: inout Runtime, _ fixture: SnapshotFixture) -> [String] {
	var lines: [String] = []

	// Classes: methods, defaults, construction.
	lines.append("dog speaks " + snapshotMethodText(&runtime, "speak", on: fixture.dogObject))
	do throws(Raise) {
		let made = try runtime.instantiate(fixture.dog)
		let another = keepValue(&runtime, made)
		lines.append("new dog speaks " + snapshotMethodText(&runtime, "speak", on: another))
		let legs = try runtime.attributeValue(of: another, declaredBy: fixture.animal, index: 0)
		lines.append("new dog has legs " + describeSnapshotValue(&runtime, legs))
		let plain = try runtime.instantiate(fixture.animal)
		let animal = keepValue(&runtime, plain)
		lines.append("new animal speaks " + snapshotMethodText(&runtime, "speak", on: animal))
	} catch {
		lines.append("construction " + snapshotFaultText(&runtime))
	}

	// Roles and subsets.
	let roles = runtime.types.roles(of: fixture.circle).map { runtime.types.name(of: $0) }
	lines.append("circle composes \(roles)")
	lines.append("circle is a shape \(runtime.types.isSubtype(fixture.circle, of: fixture.shape))")
	lines.append("parameterization is called \(runtime.types.name(of: fixture.shapeOfInt))")
	do throws(Raise) {
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		let again = try runtime.parameterizeRole(fixture.shape, [intObject])
		lines.append("parameterization is the same type \(again == fixture.shapeOfInt)")
	} catch {
		lines.append("parameterization " + snapshotFaultText(&runtime))
	}
	let refinement = runtime.subsetRefinement(of: fixture.positive)
	lines.append("subset condition " + snapshotCallText(&runtime, refinement, [.int(5)]))
	lines.append("subset is called \(runtime.types.name(of: fixture.positive)) of \(runtime.types.name(of: runtime.types.subsetBase(of: fixture.positive)))")

	// Closures and the container they share.
	lines.append("counter read " + snapshotCallText(&runtime, fixture.counterReader))
	lines.append("counter write " + snapshotCallText(&runtime, fixture.counterWriter))
	lines.append("counter read after the write " + snapshotCallText(&runtime, fixture.counterReader))

	// The `multi`.
	lines.append("multi with an Int " + snapshotCallText(&runtime, fixture.dispatcher, [.int(1)]))
	let word = rootedString(&runtime, "other word")
	lines.append("multi with a Str " + snapshotCallText(&runtime, fixture.dispatcher, [word]))

	// Strings, numbers.
	lines.append("short " + describeSnapshotValue(&runtime, fixture.shortText))
	lines.append("long " + describeSnapshotValue(&runtime, fixture.longText))
	lines.append("big " + describeSnapshotValue(&runtime, fixture.bigNumber))
	lines.append("fraction " + describeSnapshotValue(&runtime, fixture.fraction))

	// The hash.
	let hashCount = runtime.heap.hashCount(fixture.hash.ref)
	lines.append("hash has \(hashCount)")
	for key in ["a", "b", "c", "d"] {
		let slot = runtime.hashFind(fixture.hash.ref, key)
		lines.append("hash \(key) " + (slot.isAbsent ? "absent" : describeSnapshotValue(&runtime, slot)))
	}

	// The lists.
	let listCount = runtime.heap.listCount(fixture.longList.ref)
	let last = runtime.heap.listSlot(fixture.longList.ref, Int64(snapshotLongListCount - 1))
	lines.append("long list has \(listCount) and ends in " + describeSnapshotValue(&runtime, last))
	lines.append("seq of the list at 5: " + snapshotSeqText(&runtime, fixture.seqOfList, at: 5))
	lines.append("seq of the list at the end: " + snapshotSeqText(&runtime, fixture.seqOfList, at: snapshotLongListCount))

	// The producers.
	lines.append("pending gather at 2: " + snapshotSeqText(&runtime, fixture.pendingGather, at: 2))
	lines.append("pending gather at 3: " + snapshotSeqText(&runtime, fixture.pendingGather, at: 3))
	lines.append("drained gather at 1: " + snapshotSeqText(&runtime, fixture.drainedGather, at: 1))

	// The package variables.
	let answer = runtime.globalVariable("$answer")
	lines.append("$answer " + describeSnapshotValue(&runtime, answer))
	let items = runtime.globalVariable("@items")
	lines.append("@items has \(runtime.heap.listCount(items.ref))")
	return lines
}

// MARK: Comparing states

/// Says where the states of two runtimes differ: the parts of the digest,
/// the first heap cell, the first name of a part that is a list of names.
///
/// - Returns: The empty string when the digests are equal.
func snapshotDifferenceReport(_ first: borrowing Runtime, _ second: borrowing Runtime) -> String {
	let firstDigest = first.stateDigest()
	let secondDigest = second.stateDigest()
	let sections = firstDigest.differingSections(from: secondDigest)
	if sections.isEmpty {
		return ""
	}
	var lines = ["differing sections: \(sections.joined(separator: ", "))"]
	if let difference = first.firstHeapDifference(from: second) {
		lines.append(
			"first differing heap cell at granule \(difference.granule): "
				+ "\(difference.typeName) \(difference.text ?? "-") against \(difference.otherTypeName) \(difference.otherText ?? "-")"
		)
	}
	if sections.contains("symbols") {
		let common = min(first.symbols.count, second.symbols.count)
		var index = 1
		while index <= common {
			let left = first.symbols.name(of: Symbol(id: UInt32(index)))
			let right = second.symbols.name(of: Symbol(id: UInt32(index)))
			if left != right {
				lines.append("first differing symbol \(index): \(left) against \(right)")
				break
			}
			index += 1
		}
		if first.symbols.count != second.symbols.count {
			lines.append("symbol counts \(first.symbols.count) against \(second.symbols.count)")
		}
	}
	if sections.contains("natives") {
		let common = min(first.natives.count, second.natives.count)
		var index = 0
		while index < common {
			let left = first.natives.name(of: NativeID(raw: UInt32(index)))
			let right = second.natives.name(of: NativeID(raw: UInt32(index)))
			if left != right {
				lines.append("first differing native \(index): \(left) against \(right)")
				break
			}
			index += 1
		}
		if first.natives.count != second.natives.count {
			lines.append("native counts \(first.natives.count) against \(second.natives.count)")
		}
	}
	if sections.contains("types") {
		let left = first.types.namedTypes
		let right = second.types.namedTypes
		var index = 0
		while index < min(left.count, right.count) {
			if left[index].name != right[index].name {
				lines.append("first differing type \(index): \(left[index].name) against \(right[index].name)")
				break
			}
			index += 1
		}
		if left.count != right.count {
			lines.append("type counts \(left.count) against \(right.count)")
		}
	}
	lines.append("digest of the first:\n\(firstDigest.description)")
	lines.append("digest of the second:\n\(secondDigest.description)")
	return lines.joined(separator: "\n")
}

// MARK: Copies

/// What one copy of a snapshot showed.
struct SnapshotCopyReport: Sendable {
	var digest: StateDigest
	var observations: [String]
}

/// A runtime of the shape `makeVMRuntime` gives, brought to the state of
/// a snapshot, looked at and used.
///
/// The digest is taken before anything runs; the heap is collected right
/// after it, as whoever places a snapshot into a heap that collects on
/// every allocation has to, and then the state is used.
func copyAndObserve(_ snapshot: RuntimeSnapshot, _ fixture: SnapshotFixture, mode: HeapMode) throws -> SnapshotCopyReport {
	var runtime = try makeVMRuntime(mode)
	let baseline = runtime.captureBaseline()
	try runtime.adopt(snapshot, baseline: baseline)
	let digest = runtime.stateDigest()
	runtime.heap.collect()
	let observations = observeSnapshotState(&runtime, fixture)
	return SnapshotCopyReport(digest: digest, observations: observations)
}

/// A snapshot with what is needed to look at it, made by a runtime that
/// is gone by the time the value is returned.
struct SnapshotSource: Sendable {
	var snapshot: RuntimeSnapshot
	var baseline: RuntimeBaseline
	var fixture: SnapshotFixture
	/// The digest of the source right after the snapshot was taken.
	var digest: StateDigest
	/// What the source showed when it was used afterwards.
	var observations: [String]
}

/// Makes a runtime, fills it, takes a snapshot, uses the runtime once more
/// and lets it go.
func makeSnapshotSource(mode: HeapMode) throws -> SnapshotSource {
	var runtime = try makeVMRuntime(mode)
	let baseline = runtime.captureBaseline()
	let fixture = try populateSnapshotSource(&runtime)
	let snapshot = try runtime.captureSnapshot(baseline: baseline)
	let digest = runtime.stateDigest()
	let observations = observeSnapshotState(&runtime, fixture)
	return SnapshotSource(snapshot: snapshot, baseline: baseline, fixture: fixture, digest: digest, observations: observations)
}

// MARK: Refusals

/// Why taking a snapshot is refused; `nil` when it is not.
func captureRefusal(_ runtime: inout Runtime, _ baseline: RuntimeBaseline) -> SnapshotRefusal? {
	do throws(SnapshotRefusal) {
		_ = try runtime.captureSnapshot(baseline: baseline)
		return nil
	} catch {
		return error
	}
}

/// Why placing a snapshot is refused; `nil` when it is not.
func adoptRefusal(_ runtime: inout Runtime, _ snapshot: RuntimeSnapshot, _ baseline: RuntimeBaseline) -> SnapshotRefusal? {
	do throws(SnapshotRefusal) {
		try runtime.adopt(snapshot, baseline: baseline)
		return nil
	} catch {
		return error
	}
}

/// The names of the parts of the digest a refusal says differ; `nil` when
/// the refusal is not a mismatch of baselines.
func mismatchedSections(_ refusal: SnapshotRefusal?) -> [String]? {
	if case .baselineMismatch(let sections)? = refusal {
		return sections
	}
	return nil
}

// MARK: Threads

private final class ThreadResults<Output: Sendable>: @unchecked Sendable {
	private let lock = NSLock()
	private var slots: [Result<Output, any Error>?]

	init(count: Int) {
		slots = Array(repeating: nil, count: count)
	}

	func store(_ result: Result<Output, any Error>, at index: Int) {
		lock.lock()
		slots[index] = result
		lock.unlock()
	}

	func values() throws -> [Output] {
		lock.lock()
		let taken = slots
		lock.unlock()
		var values: [Output] = []
		for slot in taken {
			guard let slot else {
				fatalError("a thread of the test ended without a result")
			}
			values.append(try slot.get())
		}
		return values
	}
}

/// Runs a body on several threads that are all started before any of them
/// begins, and waits for them.
///
/// - Parameters:
///   - count: The number of threads; the body gets the index of its thread.
///   - body: What each thread does. A runtime it needs is made inside it.
/// - Returns: What the bodies returned, in the order of the indexes.
func runOnThreads<Output: Sendable>(count: Int, _ body: @escaping @Sendable (Int) throws -> Output) throws -> [Output] {
	let results = ThreadResults<Output>(count: count)
	let ready = DispatchSemaphore(value: 0)
	let start = DispatchSemaphore(value: 0)
	let finished = DispatchSemaphore(value: 0)
	for index in 0..<count {
		let thread = Thread {
			ready.signal()
			start.wait()
			results.store(Result { try body(index) }, at: index)
			finished.signal()
		}
		// A runtime runs code and compiles on the stack of its thread.
		thread.stackSize = 64 << 20
		thread.start()
	}
	for _ in 0..<count {
		ready.wait()
	}
	for _ in 0..<count {
		start.signal()
	}
	for _ in 0..<count {
		finished.wait()
	}
	return try results.values()
}
