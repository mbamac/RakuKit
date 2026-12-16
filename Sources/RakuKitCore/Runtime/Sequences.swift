// Values that are computed when they are asked for: the sequence a
// `gather` gives, and ranges.
//
// **Producers.** `gather` gives a `Seq` at once and runs nothing. The code
// it governs is the producer of the sequence: it runs when the first value
// is asked for, on a task of its own, with its own registers and frames. A
// `take` suspends that task: the loop that runs it returns, its frames stay
// where they are, and the value goes to whoever asked. Asking for the next
// value enters the loop again for the same task, which goes on behind the
// `take`. Nothing of a producer is on the native stack between two values.
//
// Whoever asks is the consumer, and it waits in an ordinary native call
// (`resumeProducer`) for as long as the producer runs. So a producer is a
// callee that can stop halfway, not a peer: a `take` belongs to the
// innermost producer that is running, and a producer inside a producer is
// simply one more level of the same.
//
// A `take` can suspend only the loop its task was entered with. Between
// that loop and a `take` further in there must be frames of the virtual
// machine alone; when native code that called back into the program stands
// in between (a built-in that runs a block), the native stack holds part of
// the producer's state and the task cannot be left. The `take` then fails
// with a message that names the built-in: it is the built-in that has to
// change, into code of the prelude or into an iterator the machine drives.
//
// **What a consumer sees.** A `Seq` keeps what its producer has handed over
// so far in a list, so it can be indexed and walked more than once; values
// beyond that list are produced on demand. `for` walks it through a small
// iterator object (`RakuKit::ForIterator`) that stands where a list would:
// the instruction that reads the element of a turn asks it for the next
// value, and the end of the values ends the loop the way `last` does. A
// range is walked the same way, without ever becoming a list.
//
// **Memory.** The registers of a producer's task are no roots of the heap.
// They are reported to a collection only when the `Seq` that owns the
// producer has been reached (`Heap.addLateRootSource`), so a producer that
// nothing refers to any more goes with its `Seq`, whatever its own frames
// hold, the `Seq` itself included. Its task goes back to a pool.

extension TypeID {
	/// `Seq`: values produced on demand.
	@inlinable @inline(__always)
	public static var seq: TypeID { TypeID(raw: 31) }

	/// `Range`.
	@inlinable @inline(__always)
	public static var range: TypeID { TypeID(raw: 32) }

	/// `Whatever`: what `*` stands for as a value.
	@inlinable @inline(__always)
	public static var whatever: TypeID { TypeID(raw: 33) }

	/// The object a `for` loop walks values produced on demand through.
	/// No program sees one.
	@inlinable @inline(__always)
	public static var forIterator: TypeID { TypeID(raw: 34) }
}

/// Field indices of a `Seq`.
public enum SeqLayout {
	/// The code of the producer, a closure, until the producer has
	/// started; absent afterwards.
	@inlinable @inline(__always)
	public static var body: Int { 0 }

	/// The values produced so far, a `List`.
	@inlinable @inline(__always)
	public static var produced: Int { 1 }

	/// For a sequence that takes its values from another value instead
	/// of from code of its own: the iterator object it takes them
	/// through. Absent in every other sequence, and once those values
	/// have ended.
	@inlinable @inline(__always)
	public static var source: Int { 2 }

	/// The list of the values that `.cache` and `.list` give, once one
	/// of them has been asked for; absent before.
	@inlinable @inline(__always)
	public static var cache: Int { 3 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 4 }
}

/// Field indices of a `Range`. The header's free bits say which ends are
/// left out (``RangeFlags``).
public enum RangeLayout {
	/// The lower end: an `Int` for a range walked by number, any value
	/// otherwise (`Ranges.swift`).
	@inlinable @inline(__always)
	public static var min: Int { 0 }

	/// The upper end: an `Int`, or the type object `Whatever` for a range
	/// of integers without one; any value for another range.
	@inlinable @inline(__always)
	public static var max: Int { 1 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 2 }
}

/// What the free bits of a `Range` header say.
public struct RangeFlags: OptionSet, Sendable {
	/// The raw bits.
	public let rawValue: UInt16

	/// Creates a set from raw bits.
	public init(rawValue: UInt16) {
		self.rawValue = rawValue
	}

	/// The lower end is not part of the range (`^..`).
	public static let excludesMin = RangeFlags(rawValue: 1 << 0)
	/// The upper end is not part of the range (`..^`).
	public static let excludesMax = RangeFlags(rawValue: 1 << 1)
}

// Field indices of the object a `for` loop walks produced values through;
// the pending part of a list and the source of a `Seq` that has no code
// are such objects too. The free bits of the header say what the source
// said of its values when the object was made (`ForIteratorFlags`).
enum ForIteratorLayout {
	// What is walked: a `Seq`, a `Range` or a positional object.
	static var source: Int { 0 }
	// For a `Seq` and a positional object the number of values handed out
	// so far, for a `Range` the next number.
	static var next: Int { 1 }
	static var fieldCount: Int { 2 }
}

// One producer: the state of a `gather` between the values it hands over.
// A class, because the heap object that owns it and the registry that
// reports its task both have to reach it, in whatever order they go away.
final class Producer {
	enum State {
		// Nothing has run yet.
		case fresh
		// Stopped at a `take`.
		case suspended
		// Running right now: its consumer waits for the next value.
		case running
		// Ran to its end, or failed.
		case done
	}

	var state = State.fresh
	// The task the producer runs on, from its first value to its end.
	var task: UnsafeMutablePointer<VMTask>?
	// The `Seq` that owns the producer. Not a root: the producer lives as
	// long as that object does.
	var owner = ObjRef.null
	// Set when the owner has been freed.
	var isOrphaned = false
	// Used by one collection: whether the task has been reported.
	var isReported = false
}

// What the `Seq` of a producer holds of it. When the heap frees the `Seq`
// this goes too, and tells the producer.
final class ProducerLink {
	let producer: Producer

	init(_ producer: Producer) {
		self.producer = producer
	}

	deinit {
		producer.isOrphaned = true
	}
}

// The Swift payload of a `Seq`.
struct ProducerPayload {
	let link: ProducerLink

	// The copier of the payload (`PayloadCopier`). A producer is state
	// that changes, so the copy gets a producer of its own; one that has
	// a task is in the middle of its code and cannot be copied. The
	// owner is the same reference: the copy lies at the same place of
	// another heap.
	static func copy(_ source: UnsafeRawPointer, _ destination: UnsafeMutableRawPointer) -> Bool {
		let original = source.assumingMemoryBound(to: ProducerPayload.self).pointee.link.producer
		guard original.task == nil, original.state == .fresh || original.state == .done else {
			return false
		}
		let producer = Producer()
		producer.state = original.state
		producer.owner = original.owner
		destination.initializeMemory(as: ProducerPayload.self, repeating: ProducerPayload(link: ProducerLink(producer)), count: 1)
		return true
	}
}

// The producers of one runtime that have a task, and the tasks that are
// free to be used again.
final class ProducerRegistry {
	var producers: [Producer] = []
	var pool: [UnsafeMutablePointer<VMTask>] = []
	var kind = PayloadKind.null

	// How many tasks are kept for reuse.
	static let poolLimit = 64

	// The memory of the task of a producer: enough for code that produces
	// values, small enough to have thousands of. The ranges are reserved,
	// and paid for only where they are touched.
	static var taskConfiguration: TaskConfiguration {
		var configuration = TaskConfiguration()
		configuration.registerCapacity = 1 << 16
		configuration.frameCapacity = 1 << 12
		configuration.backtrackCapacity = 1 << 16
		configuration.handlerCapacity = 64
		return configuration
	}

	deinit {
		for task in pool {
			VMTask.destroy(task)
		}
		for producer in producers {
			if let task = producer.task {
				VMTask.destroy(task)
				producer.task = nil
			}
		}
	}
}

extension Runtime {
	/// The name of the routine that makes the `Seq` of a `gather`: one
	/// argument, the closure of the governed code. No program can write
	/// the name; the compiler looks the routine up to emit its call.
	public static let gatherRoutineName = "gather producer"

	/// The name of the routine that makes the `Seq` of `value xx count`
	/// for a left side that is one value: two arguments, the value and
	/// the number of times, a `Whatever` or an infinity for a sequence
	/// without an end. The sequence holds the two and nothing else, however
	/// large the number. No program can write the name; the compiler looks
	/// the routine up to emit its call, and without it compiles the
	/// operator as a call of `infix:<xx>`.
	public static let repeatValueRoutineName = "repeat value"

	/// The name of the routine that adds the value of a turn to the
	/// values of a loop whose value is read: two arguments, the list of
	/// the values so far and the value of the turn. No program can write
	/// the name; the compiler looks the routine up to emit its call.
	public static let loopCollectRoutineName = "loop collect"

	/// The name of the routine that makes the `Seq` of the values of a
	/// loop: one argument, the list of them. No program can write the
	/// name.
	public static let loopSeqRoutineName = "loop seq"

	// The message of a `take` that cannot suspend its producer, until the
	// loop below the native code in between completes it with a name.
	static let blockedTakeMessage = "take cannot suspend its gather through native code"

	// MARK: Telling the values apart

	/// Tells whether a value is a `Seq`. A container reference is not;
	/// read its content first.
	public func isSeq(_ value: Value) -> Bool {
		value.isObject && heap.typeID(of: value) == .seq && !heap.header(of: value.ref).isTypeObject
			&& heap.header(of: value.ref).payloadKind.raw == producers.kind.raw
	}

	/// Tells whether a value is a `Range`. A container reference is not.
	public func isRange(_ value: Value) -> Bool {
		value.isObject && heap.typeID(of: value) == .range && !heap.header(of: value.ref).isTypeObject
	}

	// MARK: Producers

	/// Makes the `Seq` of a producer. Nothing of the code runs.
	///
	/// - Parameter body: A closure that takes no arguments. It does not
	///   have to be rooted.
	/// - Returns: The `Seq`; not rooted.
	public mutating func makeGather(_ body: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(body)
		reclaimProducers()
		let produced = heap.keep(makeEmptyList(type: .list, capacity: 0))
		let producer = Producer()
		let seq = heap.allocateWithPayload(
			type: .seq,
			payload: ProducerPayload(link: ProducerLink(producer)),
			kind: producers.kind,
			fieldCount: SeqLayout.fieldCount
		)
		producer.owner = seq
		heap.setField(seq, SeqLayout.body, heap.decont(body))
		heap.setField(seq, SeqLayout.produced, produced)
		return .object(seq)
	}

	/// Makes a `Seq` of values that exist already: a sequence whose
	/// producer is over, with everything it would have produced. This is
	/// what a built-in returns that has all its values at hand and has to
	/// give a `Seq` (the lines of a file).
	///
	/// - Parameter list: A `List` or an `Array`; its elements are copied
	///   as they are. It does not have to be rooted. Any other value
	///   gives an empty sequence. Of a list with a part still to come
	///   only the elements computed so far are taken: such a list goes
	///   to ``makeSeq(over:lazy:)`` instead.
	/// - Returns: The `Seq`; not rooted.
	public mutating func makeSeq(of list: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let source = heap.keep(heap.decont(list))
		let count = heap.isList(source) ? heap.reifiedCount(source.ref) : 0
		let produced = heap.keep(makeEmptyList(type: .list, capacity: count))
		var index = 0
		while index < count {
			listPush(produced, heap.listSlot(source.ref, Int64(index)))
			index += 1
		}
		let producer = Producer()
		producer.state = .done
		let seq = heap.allocateWithPayload(
			type: .seq,
			payload: ProducerPayload(link: ProducerLink(producer)),
			kind: producers.kind,
			fieldCount: SeqLayout.fieldCount
		)
		producer.owner = seq
		heap.setField(seq, SeqLayout.body, .absent)
		heap.setField(seq, SeqLayout.produced, produced)
		return .object(seq)
	}

	// The producer of a `Seq`.
	func producer(of seq: Value) -> Producer {
		heap.payload(of: seq.ref, as: ProducerPayload.self).pointee.link.producer
	}

	// Gives back the tasks of the producers whose `Seq` has been freed,
	// and forgets those producers.
	mutating func reclaimProducers() {
		let registry = producers
		var index = 0
		while index < registry.producers.count {
			let producer = registry.producers[index]
			if producer.isOrphaned || producer.task == nil {
				if let task = producer.task {
					producer.task = nil
					releaseProducerTask(task)
				}
				registry.producers.remove(at: index)
			} else {
				index += 1
			}
		}
	}

	// A task for a producer: one that was used before, or a new one.
	mutating func acquireProducerTask() -> UnsafeMutablePointer<VMTask>? {
		if let task = producers.pool.popLast() {
			return task
		}
		guard let task = VMTask.create(ProducerRegistry.taskConfiguration, heap: &heap, isRootSource: false) else {
			return nil
		}
		task.pointee.isProducer = true
		return task
	}

	// Takes a task back from a producer that is over. Nothing of what it
	// held is kept.
	mutating func releaseProducerTask(_ task: UnsafeMutablePointer<VMTask>) {
		task.pointee.frameCount = 0
		task.pointee.top = 0
		task.pointee.activationCount = 0
		task.pointee.unwindingCount = 0
		task.pointee.resumePC = nil
		task.pointee.yielded = .absent
		task.pointee.hasYielded = false
		if producers.pool.count < ProducerRegistry.poolLimit {
			producers.pool.append(task)
		} else {
			VMTask.destroy(task)
		}
	}

	// The producer is over: its task goes back, and it has no more values.
	mutating func finishProducer(_ producer: Producer) {
		producer.state = .done
		if let task = producer.task {
			producer.task = nil
			releaseProducerTask(task)
		}
	}

	// Runs the producer of a `Seq` up to its next `take`.
	//
	// The consumer waits here, in native code, while the loop runs the
	// task of the producer; the loop returns when the producer has handed
	// a value over, and then again nothing of the producer is on the
	// native stack. Returns the value, not rooted; absent when the
	// producer has ended. What the producer throws and nothing in it
	// catches is thrown here, to the consumer, and ends the producer.
	//
	// `seq` lies in rooted memory.
	mutating func resumeProducer(_ seq: Value) throws(Raise) -> Value {
		let producer = self.producer(of: seq)
		switch producer.state {
		case .done:
			return .absent
		case .running:
			throw raise(.adHoc, "A gather asked for its own next value while it was producing one")
		case .fresh, .suspended:
			break
		}
		let consumer = task
		if producer.state == .fresh {
			reclaimProducers()
			guard let made = acquireProducerTask() else {
				throw raise(.internalError, "No memory for the task of a gather")
			}
			producer.task = made
			producers.producers.append(producer)
			let body = heap.field(seq.ref, SeqLayout.body)
			// The result slot, then the frame; the closure in the slot is
			// what keeps the code alive from here on.
			made.pointee.registers[0] = body
			made.pointee.top = 1
			heap.setField(seq.ref, SeqLayout.body, .absent)
			task = made
			do {
				_ = try enterFrame(made, body, base: 1, argumentCount: 0, resultSlot: 0, returnPC: nil)
			} catch {
				task = consumer
				finishProducer(producer)
				throw Raise()
			}
		}
		guard let running = producer.task else {
			producer.state = .done
			return .absent
		}
		task = running
		producer.state = .running
		running.pointee.hasYielded = false
		do {
			try execute(running)
		} catch {
			// Nothing in the producer took what was thrown. Its frames go,
			// each after its leave actions, and the consumer gets the
			// failure, which no loop of the consumer has looked at yet.
			abandonFrames(running, to: 0)
			task = consumer
			finishProducer(producer)
			pendingSearchedFloor = -1
			throw Raise()
		}
		task = consumer
		if running.pointee.hasYielded {
			producer.state = .suspended
			let value = running.pointee.yielded
			running.pointee.yielded = .absent
			return value
		}
		finishProducer(producer)
		return .absent
	}

	// A `take` has thrown in the task of `task`, and the loop entered for
	// the frame at `floor` has caught it; `pc` is the position of the
	// topmost frame, right behind the call of `take`.
	//
	// When the task is that of a producer and the loop is the one the
	// task was entered with, the task is suspended: the value is kept for
	// the consumer and is also what the call of `take` returns when the
	// task goes on. The result then tells the loop to return, with every
	// frame in place. Otherwise the result is nil and what is pending is a
	// failure: of the program, when no producer is running at all; of the
	// interpreter, when native code stands between the producer and the
	// `take`.
	mutating func suspendProducer(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>, floor: Int) -> UnsafePointer<UInt64>? {
		guard task.pointee.isProducer else {
			// The failure `take` described stands: there is no gather.
			return nil
		}
		guard floor == 0, task.pointee.frameCount > 0 else {
			_ = raise(.internalError, Runtime.blockedTakeMessage)
			return nil
		}
		let value = heap.permanentRoot(core.pendingLabel)
		clearPendingFailure()
		let frame = task.pointee.frames[task.pointee.frameCount - 1]
		let word = (pc - 1).pointee
		task.pointee.registers[Int(frame.base) + Instruction.a(word)] = value
		task.pointee.yielded = value
		task.pointee.hasYielded = true
		task.pointee.resumePC = pc
		return Runtime.loopEnded
	}

	// A failure has come out of native code into the loop that made the
	// call; `pc` is right behind that call. When the failure is a `take`
	// that could not suspend its producer, its message is completed with
	// what was called: that is the code the native stack was held by.
	mutating func nameBlockedSuspension(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>) {
		guard var fault = pendingFault, fault.message == Runtime.blockedTakeMessage, task.pointee.frameCount > 0 else {
			return
		}
		let word = (pc - 1).pointee
		var called = "a built-in routine"
		switch Instruction.opcode(word) {
		case .callNative:
			called = "the built-in routine '\(natives.name(of: NativeID(raw: UInt32(Instruction.c(word)))))'"
		case .callMethod:
			let record = task.pointee.frames[task.pointee.frameCount - 1]
			let name = Symbol(id: UInt32(truncatingIfNeeded: record.constants[Instruction.c(word)].rawPayload))
			called = "the built-in method '\(symbols.name(of: name))'"
		default:
			break
		}
		fault.message = "take cannot suspend its gather through \(called), which runs code of the program on the native stack; "
			+ "it has to become code of the prelude or an iterator the virtual machine drives"
		pendingFault = fault
	}

	// MARK: Reading a Seq

	/// The value of a `Seq` at an index, produced now if it has not been
	/// produced yet, together with every value before it.
	///
	/// - Parameters:
	///   - seq: A `Seq`, in rooted memory.
	///   - index: The index, from 0.
	/// - Returns: The value, not rooted; absent when the sequence ends
	///   before the index.
	/// - Throws: ``Raise`` for what the producer throws.
	public mutating func seqValue(_ seq: Value, at index: Int) throws(Raise) -> Value {
		let produced = heap.field(seq.ref, SeqLayout.produced)
		while heap.listCount(produced.ref) <= index {
			let value = try resumeProducer(seq)
			if value.isAbsent {
				// No code, or code that is over: a sequence over another
				// value takes the next one from there.
				guard try takeFromSource(seq, into: produced) else {
					return .absent
				}
				continue
			}
			if heap.isSlip(value) {
				// A `Slip` handed over gives its elements, as it does in
				// any list; an empty one gives nothing, and the producer
				// is asked again. One with elements still to come is
				// computed first; one without an end refuses.
				if isLazyList(value) {
					let scope = heap.openScope()
					defer { heap.closeScope(scope) }
					let slip = heap.keep(value)
					try forceWhole(slip, "flatten")
					pushSlip(slip, onto: produced)
					continue
				}
				pushSlip(value, onto: produced)
				continue
			}
			listPush(produced, value)
		}
		return heap.listSlot(produced.ref, Int64(index))
	}

	// Takes the next value of a `Seq` that reads another value
	// (`SeqLayout.source`) and puts it behind the values the `Seq` has.
	// False when the `Seq` has no such source or its values have ended;
	// the end is remembered. `seq` and `produced` lie in rooted memory.
	@inline(never)
	mutating func takeFromSource(_ seq: Value, into produced: Value) throws(Raise) -> Bool {
		let source = heap.field(seq.ref, SeqLayout.source)
		guard source.isObject else {
			return false
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// Code that produces the value may read this `Seq` to its end.
		let iterator = heap.keep(source)
		sourceIsBusy = false
		let value = try forIteratorNext(iterator)
		if value.isAbsent {
			if !sourceIsBusy && heap.field(seq.ref, SeqLayout.source) == iterator {
				heap.setField(seq.ref, SeqLayout.source, .absent)
			}
			return false
		}
		listPush(produced, value)
		return true
	}

	/// Runs the producer of a `Seq` to its end and keeps none of the
	/// values it hands over: what happens to a sequence nobody reads.
	/// The values produced before stay. A sequence marked as endless
	/// (``Runtime/endlessSeqFlag``) is left as it is, except one that
	/// runs code over its source (``SeqFlags/runsUnread``); any other
	/// producer that never ends keeps this from returning.
	///
	/// - Parameter seq: A `Seq`, in rooted memory.
	/// - Throws: ``Raise`` for what the producer throws.
	public mutating func drain(_ seq: Value) throws(Raise) {
		// A producer that never ends has nothing to finish, unless it
		// runs code for each value of its source: that code is what the
		// statement was written for, and it can end the walk.
		if isEndlessSeq(seq) && heap.aux(of: seq.ref) & SeqFlags.runsUnread == 0 {
			return
		}
		while true {
			let value = try resumeProducer(seq)
			if value.isAbsent {
				break
			}
		}
		// A sequence over another value (`.list.Seq`, `.lazy`) has no
		// producer of its own: what it reads is walked to its end, which
		// runs whatever produces that.
		let source = heap.field(seq.ref, SeqLayout.source)
		guard source.isObject else {
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let iterator = heap.keep(source)
		while true {
			sourceIsBusy = false
			let value = try forIteratorNext(iterator)
			if value.isAbsent {
				break
			}
		}
		if !sourceIsBusy && heap.field(seq.ref, SeqLayout.source) == iterator {
			heap.setField(seq.ref, SeqLayout.source, .absent)
		}
	}

	// Puts the elements of a `Slip` a producer handed over at the end of
	// the values of its `Seq`. `produced` lies in rooted memory; the slip
	// does not have to.
	@inline(never)
	mutating func pushSlip(_ slip: Value, onto produced: Value) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let source = heap.keep(slip)
		let count = heap.listCount(source.ref)
		var index = 0
		while index < count {
			let element = heap.listSlot(source.ref, Int64(index))
			listPush(produced, element.isAbsent ? .object(core.anyObject) : element)
			index += 1
		}
	}

	/// Everything a `Seq` or a `Range` holds, as a `List`: the producer of
	/// a `Seq` runs to its end, and so does whatever gives a positional
	/// object the part of it that is still to come, lazy or not. Any
	/// other value is returned as it is.
	///
	/// This asks firmly, the way an assignment to an array does once it
	/// has decided to take every value. A built-in that has to refuse a
	/// lazy operand asks ``refuseLazy(_:_:onto:)`` or
	/// ``wholeElements(of:_:onto:forcing:)`` instead.
	///
	/// - Parameter value: The value, in rooted memory; a container is
	///   returned as it is, because a container is one thing.
	/// - Returns: The list. For a `Seq` it is the list the `Seq` keeps,
	///   which is alive as long as the `Seq` is; for a `Range` it is new
	///   and not rooted; a positional object is itself.
	/// - Throws: ``Raise`` for what a producer throws, and of class
	///   `X::Cannot::Lazy` for values known to have no end.
	public mutating func reify(_ value: Value) throws(Raise) -> Value {
		if isSeq(value) {
			if isEndlessSeq(value) {
				throw cannotBeLazy("list", onto: "List")
			}
			try computeToEnd(value)
			return heap.field(value.ref, SeqLayout.produced)
		}
		if isLazyList(value) {
			try forceWhole(value, "list", onto: "List")
			return value
		}
		guard isRange(value) else {
			return value
		}
		guard isIntegerRange(value.ref) else {
			return try reifyWalkedRange(value)
		}
		guard let last = rangeLast(value.ref) else {
			throw raise(
				ExceptionName("X::Cannot::Lazy"),
				"Cannot list a lazy list onto a List",
				fields: [FaultField("action", .string("list")), FaultField("what", .string("List"))]
			)
		}
		var next = rangeFirst(value.ref)
		// A range this long is a mistake, not a list.
		guard last < next || last - next < 1 << 28 else {
			throw raise(.internalError, "A range of more than \(1 << 28) elements cannot become a list")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let list = heap.keep(makeEmptyList(type: .list, capacity: last < next ? 0 : Int(last - next) + 1))
		while next <= last {
			listPush(list, .int(next))
			next += 1
		}
		return list
	}

	// MARK: Ranges

	/// Makes a `Range` of integers.
	///
	/// - Parameters:
	///   - min: The lower end.
	///   - max: The upper end; `nil` for a range without one.
	///   - flags: Which ends are left out.
	/// - Returns: The range; not rooted.
	public mutating func makeRange(min: Int64, max: Int64?, flags: RangeFlags = []) -> Value {
		let range = heap.allocate(type: .range, fieldCount: RangeLayout.fieldCount, aux: flags.rawValue)
		heap.setField(range, RangeLayout.min, .int(min))
		if let max {
			heap.setField(range, RangeLayout.max, .int(max))
		} else {
			heap.setField(range, RangeLayout.max, .object(types.typeObject(of: .whatever)))
		}
		return .object(range)
	}

	/// What the header of a `Range` says about its ends.
	public func rangeFlags(_ range: ObjRef) -> RangeFlags {
		RangeFlags(rawValue: heap.aux(of: range))
	}

	/// The first number of a `Range`.
	public func rangeFirst(_ range: ObjRef) -> Int64 {
		let min = heap.field(range, RangeLayout.min)
		let first = min.isInt ? min.intValue : 0
		return rangeFlags(range).contains(.excludesMin) ? first + 1 : first
	}

	/// The last number of a `Range`; `nil` for a range without an upper
	/// end. A range whose last number lies below its first is empty.
	public func rangeLast(_ range: ObjRef) -> Int64? {
		let max = heap.field(range, RangeLayout.max)
		guard max.isInt else {
			return nil
		}
		return rangeFlags(range).contains(.excludesMax) ? max.intValue - 1 : max.intValue
	}

	// MARK: The iterator of a for loop

	// The next value of what a `for` loop walks through its iterator
	// object; absent at the end. The iterator lies in rooted memory.
	mutating func forIteratorNext(_ iterator: Value) throws(Raise) -> Value {
		let source = heap.field(iterator.ref, ForIteratorLayout.source)
		let next = heap.field(iterator.ref, ForIteratorLayout.next)
		let position = next.isInt ? next.intValue : 0
		if isSeq(source) {
			let value = try seqValue(source, at: Int(position))
			if !value.isAbsent {
				heap.setField(iterator.ref, ForIteratorLayout.next, .int(position + 1))
				return value
			}
			// The end of a sequence is an end, whatever the code that ran
			// for it found busy on its own way; only a sequence that
			// still has a value to read from was kept from reading it.
			if !heap.field(source.ref, SeqLayout.source).isObject {
				sourceIsBusy = false
			}
			return value
		}
		if heap.isList(source) {
			if heap.aux(of: iterator.ref) & ForIteratorFlags.chain != 0 {
				return try chainNext(iterator, source, Int(position))
			}
			// A list whose elements may not be computed yet: the element
			// as it is stored, computed now if it has to be.
			if position >= Int64(heap.reifiedCount(source.ref)) {
				guard try reifyList(source, toCount: Int(position) + 1) else {
					if isBeingProduced(source.ref) {
						// Not the end: the list is being given a value
						// right now, by code that came to ask here.
						sourceIsBusy = true
					}
					return .absent
				}
			}
			heap.setField(iterator.ref, ForIteratorLayout.next, .int(position + 1))
			let slot = heap.listSlot(source.ref, position)
			return slot.isAbsent ? nilValue : slot
		}
		if !next.isInt {
			// A range without an end that is not walked by number: the
			// iterator holds the value it gives next.
			return try walkedRangeIteratorNext(iterator, next)
		}
		if let last = rangeLast(source.ref), position > last {
			return .absent
		}
		heap.setField(iterator.ref, ForIteratorLayout.next, .int(position &+ 1))
		return .int(position)
	}

	// The next value of an iterator object over parts that follow one
	// another (`ForIteratorFlags.chain`): `parts` is its source, a list
	// whose elements are values, each given once, and iterator objects,
	// each walked to its end; `position` is the part that is next. The
	// iterator lies in rooted memory.
	@inline(never)
	mutating func chainNext(_ iterator: Value, _ parts: Value, _ position: Int) throws(Raise) -> Value {
		var position = position
		while position < heap.listCount(parts.ref) {
			let part = heap.listSlot(parts.ref, Int64(position))
			guard part.isObject, heap.typeID(of: part) == .forIterator else {
				heap.setField(iterator.ref, ForIteratorLayout.next, .int(Int64(position + 1)))
				return part
			}
			// The part is held by the list of the parts, which nothing
			// changes.
			sourceIsBusy = false
			heap.setAux(of: iterator.ref, to: heap.aux(of: iterator.ref) | ForIteratorFlags.entered)
			let value = try forIteratorNext(part)
			if !value.isAbsent {
				return value
			}
			if sourceIsBusy {
				// Not the end of the part: see `forIteratorNext`.
				return .absent
			}
			position += 1
			heap.setField(iterator.ref, ForIteratorLayout.next, .int(Int64(position)))
			// The part that is next has not been asked for anything.
			heap.setAux(of: iterator.ref, to: heap.aux(of: iterator.ref) & ~ForIteratorFlags.entered)
		}
		return .absent
	}

	// MARK: Reporting producers to a collection

	// The scanner of the producers' tasks. It runs after everything the
	// roots reach has been marked: the task of a producer is reported
	// when the `Seq` that owns it is marked, and what the task holds may
	// be the `Seq` of another producer, so the round is repeated until
	// one finds nothing new.
	static func scanProducers(_ context: UnsafeMutableRawPointer?, _ heap: inout Heap) {
		guard let context else {
			return
		}
		let registry = Unmanaged<ProducerRegistry>.fromOpaque(context).takeUnretainedValue()
		for producer in registry.producers {
			producer.isReported = false
		}
		var foundMore = true
		while foundMore {
			foundMore = false
			heap.traceReported()
			for producer in registry.producers where !producer.isReported && !producer.isOrphaned {
				guard let task = producer.task, heap.isMarked(producer.owner) else {
					continue
				}
				producer.isReported = true
				VMTask.scanRoots(UnsafeMutableRawPointer(task), &heap)
				foundMore = true
			}
		}
	}
}

enum CoreSequences {
	// The maker of a `Seq`: one argument, the closure of the producer.
	static func gather(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "gather", &runtime)
		return runtime.makeGather(arguments[0])
	}

	// `take`: hands a value to the consumer of the producer that runs and
	// returns it. One argument is the value, without its container;
	// several are one value, the list of them.
	//
	// Nothing is done here but describing what is thrown: the loop that
	// catches it suspends the task (`suspendProducer`). Where no producer
	// runs, what is thrown is the failure it is described as.
	static func take(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var value = runtime.nilValue
		if arguments.count == 1 {
			value = runtime.heap.decont(arguments[0])
		} else if arguments.count > 1 {
			var elements: [Value] = []
			var index = 0
			while index < arguments.count {
				elements.append(runtime.heap.decont(arguments[index]))
				index += 1
			}
			// The arguments lie in registers until the list holds them.
			value = runtime.makeList(elements)
		}
		_ = runtime.raise(.controlFlow, "take without gather")
		runtime.heap.setPermanentRoot(runtime.core.pendingLabel, to: value)
		runtime.taking = true
		throw Raise()
	}

	// `take-rw`: as `take`, but a container is handed over as it is, so
	// that whoever reads the sequence can assign to it.
	static func takeRW(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var value = runtime.nilValue
		if arguments.count == 1 {
			value = arguments[0]
		} else if arguments.count > 1 {
			var elements: [Value] = []
			var index = 0
			while index < arguments.count {
				elements.append(arguments[index])
				index += 1
			}
			// The arguments lie in registers until the list holds them.
			value = runtime.makeList(elements)
		}
		_ = runtime.raise(.controlFlow, "take-rw without gather")
		runtime.heap.setPermanentRoot(runtime.core.pendingLabel, to: value)
		runtime.taking = true
		throw Raise()
	}

	// What a `for` loop walks. A `Seq` or a `Range` that stands outside
	// of a container is walked through an iterator object; everything
	// else is what it was before there were such values.
	static func forSource(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "for-source", &runtime)
		let source = arguments[0]
		// Walking a `Failure` nobody handled is using it.
		if !source.isContainer {
			try runtime.sink(source)
		}
		guard runtime.isSeq(source) || runtime.isRange(source) else {
			if runtime.isLazyList(source) {
				// Walked through an iterator too: its elements are computed
				// as the loop comes to them.
				return try runtime.makeValueIterator(over: source)
			}
			return try CoreHashes.forSource(&runtime, arguments)
		}
		if runtime.isRange(source) && !runtime.isIntegerRange(source.ref) {
			return try runtime.walkedRangeForSource(source)
		}
		// The source lies in the register of the argument.
		let iterator = runtime.heap.allocate(type: .forIterator, fieldCount: ForIteratorLayout.fieldCount)
		runtime.heap.setField(iterator, ForIteratorLayout.source, source)
		let first = runtime.isRange(source) ? runtime.rangeFirst(source.ref) : 0
		runtime.heap.setField(iterator, ForIteratorLayout.next, .int(first))
		return .object(iterator)
	}

	// Number of turns of a `for` loop. A loop over an iterator object has
	// no number: it ends when the iterator does.
	static func forCount(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "for-count", &runtime)
		let source = arguments[0]
		if source.isObject && runtime.heap.typeID(of: source) == .forIterator {
			return .int(Int64.max)
		}
		return try CoreHashes.forCount(&runtime, arguments)
	}

	// The four range operators.
	static func range(_ runtime: inout Runtime, _ arguments: Arguments, _ flags: RangeFlags, _ name: String) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, name, &runtime)
		return try runtime.makeRange(from: arguments[0], to: arguments[1], flags: flags)
	}

	static func rangeInclusive(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try range(&runtime, arguments, [], "infix:<..>")
	}

	static func rangeExcludingMax(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try range(&runtime, arguments, .excludesMax, "infix:<..^>")
	}

	static func rangeExcludingMin(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try range(&runtime, arguments, .excludesMin, "infix:<^..>")
	}

	static func rangeExcludingBoth(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try range(&runtime, arguments, [.excludesMin, .excludesMax], "infix:<^..^>")
	}

	// `^N`: the numbers from 0 up to, not including, N, which is a number
	// whatever it was given as (`^@a`, `^"5"`, `^5.5`).
	static func upTo(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "prefix:<^>", &runtime)
		let max = runtime.heap.decont(arguments[0])
		if max.isInt {
			return runtime.makeRange(min: 0, max: max.intValue, flags: .excludesMax)
		}
		if runtime.isRange(max) || runtime.isSeq(max) || (max.isObject && runtime.heap.typeID(of: max) == .whatever) {
			return try runtime.makeRange(from: .int(0), to: max, flags: .excludesMax)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = runtime.heap.keep(try runtime.numify(max))
		return try runtime.makeRange(from: .int(0), to: number, flags: .excludesMax)
	}

	// `.list` of a `Range`: a new `List` every time that takes the values
	// of the range when they are asked for. The list of a range without
	// an end says it is lazy. That of a range with an end does not: it
	// is a list with a part still to come, which whoever needs every
	// element computes without a word, and whose iterator does not tell
	// how many values it has left until that has happened.
	static func list(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.isRange(invocant) else {
			return try runtime.reify(invocant)
		}
		if runtime.isInfiniteRange(invocant.ref) {
			return try runtime.makeLazyList(type: .list, from: invocant)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var source = runtime.heap.keep(invocant)
		if !runtime.isIntegerRange(invocant.ref) {
			// A range that is not walked by number is walked through the
			// list of its values.
			source = runtime.heap.keep(try runtime.reify(invocant))
		}
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		try runtime.setPending(list.ref, from: source)
		return list
	}

	// `.eager` of a `Seq` or a `Range`: a list of all its values, every
	// one computed here, those of a lazy sequence too. Values known to
	// have no end refuse.
	static func eager(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		try runtime.forceWhole(invocant, ".eager")
		guard runtime.isSeq(invocant) else {
			return try runtime.reify(invocant)
		}
		// The list the sequence gives everyone, now with every element.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(try runtime.cachedList(of: invocant))
		try runtime.forceWhole(list, ".eager")
		return list
	}

	// `.list` of a `Seq`: the list of its values, none of which is
	// produced here. The elements are computed when they are asked for;
	// whoever needs them all gets them without a word unless the sequence
	// says it is lazy.
	static func seqList(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.isSeq(invocant) else {
			return try runtime.reify(invocant)
		}
		return try runtime.cachedList(of: invocant)
	}

	// Adds the value of one turn to the values of a loop whose value is
	// read. Two arguments: the list of the values so far and the value of
	// the turn, as the body left it. A `Slip` gives its elements, an
	// empty one nothing. Anything else goes in as it is: a container
	// stays the container, and the code of a loop that wants the value
	// it holds reads it before the call. Returns the list.
	static func loopCollect(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "loop-collect", &runtime)
		let list = arguments[0]
		guard runtime.heap.isList(list) else {
			throw runtime.fail(.invalidOperand, "loop-collect needs the list of the values of a loop")
		}
		let value = arguments[1]
		if runtime.heap.isSlip(value) {
			// Elements still to come are computed first; a `Slip` without
			// an end refuses.
			try runtime.forceWhole(value, "flatten")
			runtime.pushSlip(value, onto: list)
			return list
		}
		runtime.listPush(list, value)
		return list
	}

	// The value of a `while`, `until`, `repeat` or `loop` that is read:
	// one argument, the list of the values of its turns; a `Seq` of them.
	static func loopSeq(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "loop-seq", &runtime)
		return runtime.makeSeq(of: arguments[0])
	}

	// `.elems`: how many values there are.
	static func elems(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if runtime.isRange(invocant) {
			return try runtime.rangeCount(invocant)
		}
		guard runtime.isSeq(invocant) else {
			return .int(1)
		}
		if runtime.reach(of: invocant) >= .lazy {
			throw runtime.asFailure(runtime.cannotBeLazy(".elems"))
		}
		let list = try runtime.reify(invocant)
		return .int(Int64(runtime.heap.listCount(list.ref)))
	}

	// `Range.min` and `Range.max`: the ends as written; `Inf` for a range
	// without an upper end.
	static func rangeMin(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard runtime.isRange(arguments[0]) else {
			return runtime.nilValue
		}
		return runtime.heap.field(arguments[0].ref, RangeLayout.min)
	}

	static func rangeMax(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard runtime.isRange(arguments[0]) else {
			return runtime.nilValue
		}
		return runtime.rangeUpperEnd(arguments[0].ref)
	}

	// The star shows as it is written; the type object `Whatever` shows as
	// every type object does.
	static func whateverGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.makeStr(runtime.heap.isDefined(arguments[0]) ? "*" : "(Whatever)")
	}

	static func whateverRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.makeStr(runtime.heap.isDefined(arguments[0]) ? "*" : "Whatever")
	}

	static func whateverStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.makeStr(runtime.heap.isDefined(arguments[0]) ? "*" : "")
	}

	// `.is-lazy`: whether the values have no end that is known.
	static func isLazy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if runtime.isRange(invocant) {
			return .bool(runtime.isInfiniteRange(invocant.ref))
		}
		if runtime.isSeq(invocant) {
			return .bool(runtime.reach(of: invocant) >= .lazy)
		}
		return .bool(false)
	}

	// Says of a sequence that its values have no end, and gives the
	// sequence back: what the code that makes an endless sequence out of
	// a producer does with it. Asking such a sequence for all its values
	// fails instead of producing them without end. One argument; any
	// other value is given back as it came.
	static func markLazy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.lazySequenceRoutineName, &runtime)
		let seq = runtime.heap.decont(arguments[0])
		guard runtime.isSeq(seq) else {
			return arguments[0]
		}
		runtime.heap.setAux(of: seq.ref, to: runtime.heap.aux(of: seq.ref) | SeqFlags.lazy | Runtime.endlessSeqFlag)
		return seq
	}
}

/// The free bits of the header of a `Seq`.
public enum SeqFlags {
	/// The values have no end that is known: `.is-lazy` is true.
	public static let lazy: UInt16 = 1
	// Bit 1 is `Runtime.endlessSeqFlag`.
	/// The sequence runs code for the values of a source (`map`, `grep`):
	/// nobody reading it, that code still runs, even over a source
	/// without an end, where only a `last` in the code stops it.
	public static let runsUnread: UInt16 = 1 << 2
	/// The iterator over the sequence tells how many values it has left:
	/// set through `Runtime.foretellCount(of:)`.
	public static let foretellsCount: UInt16 = 1 << 3
}

extension Runtime {
	/// Installs the routines and methods of this file, and makes the
	/// producers known to the heap. Called once, when the runtime is
	/// created, after the routines of `for` loops are in place.
	mutating func installCoreSequences() {
		producers.kind = heap.registerPayloadKind(ProducerPayload.self, copy: ProducerPayload.copy)
		_ = heap.addLateRootSource(context: Unmanaged.passUnretained(producers).toOpaque(), scan: Runtime.scanProducers)
		registerRoutine(Runtime.gatherRoutineName, CoreSequences.gather)
		registerRoutine(Runtime.loopCollectRoutineName, CoreSequences.loopCollect)
		registerRoutine(Runtime.loopSeqRoutineName, CoreSequences.loopSeq)
		registerRoutine("take", CoreSequences.take)
		registerRoutine("take-rw", CoreSequences.takeRW)
		// A `for` loop asks these in place of the ones it asked before.
		intrinsics.forSource = natives.register(name: "for-source-lazy", CoreSequences.forSource)
		intrinsics.forCount = natives.register(name: "for-count-lazy", CoreSequences.forCount)
		registerRoutine("infix:<..>", CoreSequences.rangeInclusive)
		registerRoutine("infix:<..^>", CoreSequences.rangeExcludingMax)
		registerRoutine("infix:<^..>", CoreSequences.rangeExcludingMin)
		registerRoutine("infix:<^..^>", CoreSequences.rangeExcludingBoth)
		registerRoutine("prefix:<^>", CoreSequences.upTo)
		for type in [TypeID.seq, TypeID.range] {
			if type == .seq {
				addMethod("list", to: type, CoreSequences.seqList)
			} else {
				addMethod("list", to: type, CoreSequences.list)
			}
			addMethod("eager", to: type, CoreSequences.eager)
			addMethod("elems", to: type, CoreSequences.elems)
			addMethod("is-lazy", to: type, CoreSequences.isLazy)
		}
		addMethod("min", to: .range, CoreSequences.rangeMin)
		addMethod("max", to: .range, CoreSequences.rangeMax)
		addMethod("gist", to: .whatever, CoreSequences.whateverGist)
		addMethod("raku", to: .whatever, CoreSequences.whateverRaku)
		addMethod("Str", to: .whatever, CoreSequences.whateverStr)
	}

	/// The name of the routine that marks a sequence as one without a
	/// known end and gives it back: `SEQUENCE-LAZY(gather { … })`. Code
	/// of the prelude that makes such a sequence calls it.
	public static let lazySequenceRoutineName = "SEQUENCE-LAZY"

	/// Installs that routine. Called once, when the runtime is created,
	/// behind everything else, so that the numbers of the native
	/// functions before it stay as they are.
	mutating func installCoreLazySequences() {
		registerRoutine(Runtime.lazySequenceRoutineName, CoreSequences.markLazy)
	}
}
