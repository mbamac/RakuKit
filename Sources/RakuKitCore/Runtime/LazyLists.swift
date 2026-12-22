// Lists and arrays whose elements are not all computed yet.
//
// A positional object can have a part that is still to come: its field
// `ListLayout.pending` then holds the iterator object a `for` loop walks
// produced values through (`ForIteratorLayout`), standing at the first
// value the list has not taken yet. The elements the list has are ordinary
// elements: the count, the storage and every reader of them stay what they
// are, and the inline path of the subscript instruction never asks. Only a
// reader that wants an element past the count, or all of them, has to: an
// index past the count takes values from the iterator up to that index
// (`reifyList`), and the end of the values makes the list an ordinary one.
//
// **Three states.** A list is whole, or it has a pending part; and a pending
// part either is just not computed yet, or says that it is lazy. The
// difference is what a reader that needs every element does: the first kind
// is computed to its end without a word (the list of a `gather` nobody
// called lazy), the second refuses (`X::Cannot::Lazy`), because the values
// may have no end. Which of the two a pending part is the iterator object
// says, in the free bits of its header (`ForIteratorFlags`), set once from
// what the source said when the iterator was made; the list itself has no
// bit to keep in step. `Runtime.reach(of:)` is the one question every
// reader asks, of a list, a `Seq` or a range alike.
//
// **Readers.** Native code does not read `heap.listCount` of a value that
// came from the program before it has said how much of the value it needs:
//
// ```swift
// // All the elements, computed quietly, or a refusal for a lazy value:
// try runtime.refuseLazy(invocant, ".elems")
// // All the elements even of a lazy value (`eager`); only a value known
// // to have no end refuses:
// try runtime.forceWhole(invocant, ".eager")
// // The same, for any source, as a list that has them all:
// let elements = try runtime.wholeElements(of: invocant, "join")
// // The first `count` elements, as far as there are that many:
// let present = try runtime.firstElements(of: invocant, count)
// // The elements computed so far, knowing there may be more:
// let prefix = runtime.heap.reifiedCount(invocant.ref)
// ```
//
// A debug build can end the process at a `listCount` of a list that is not
// whole (`HeapConfiguration.trapsPrefixReads`): the stress mode of the
// heap and the environment variable `RAKUKIT_LAZY_TRAP` turn that on.
//
// **A producer that reads its own list.** While the code that produces a
// value of a list runs, the list has no pending part: the elements computed
// so far are all it has, for every reader, and an index past them points
// at nothing. The part comes back when the value has been handed over.

/// How much of the values of something is there, and what asking for the
/// rest does. The cases are ordered: each is further from having every
/// value than the one before it.
public enum ValueReach: UInt8, Comparable, Sendable {
	/// Every value is there: a positional object without a pending part,
	/// a range with an end, a `Seq` whose values have all been produced,
	/// and any value that is not walked at all.
	case whole
	/// Values are still to come and nothing says they are lazy: asking for
	/// all of them computes them.
	case unreified
	/// Values are still to come and the source said it is lazy: asking for
	/// all of them politely refuses, asking firmly (`eager`) computes them.
	case lazy
	/// The values are known to have no end: asking for all of them
	/// refuses, however it is asked.
	case endless

	/// Orders the cases as they are declared.
	public static func < (left: ValueReach, right: ValueReach) -> Bool {
		left.rawValue < right.rawValue
	}
}

// What the free bits of the header of an iterator object say about the
// values it gives: what its source said when the iterator was made.
enum ForIteratorFlags {
	// The source said it is lazy.
	static let lazy: UInt16 = 1 << 0
	// The source is known to have no end.
	static let endless: UInt16 = 1 << 1
	// The source is a list of parts that follow one another, not a list
	// of values (`Runtime.chainNext`): what a list written with a lazy
	// `Slip` among its elements has still to come.
	static let chain: UInt16 = 1 << 2
	// On an iterator over parts: the part that is next is one that is
	// walked, and it has been asked for a value, or the list has been
	// asked whether it is lazy (`Runtime.isInsideLazyPart`).
	static let entered: UInt16 = 1 << 3
	// On the pending part of a list that says it is lazy: a value is
	// being produced for the list right now (`Runtime.reifyList`). The
	// part stays where it is, so the list goes on saying it is lazy, and
	// nobody asks it for one more value until the bit is taken back.
	static let busy: UInt16 = 1 << 4
	// The source is an object of the program that is an iterator itself:
	// each value is what its method `pull-one` gives
	// (`Runtime.foreignIteratorNext`).
	static let foreign: UInt16 = 1 << 5
	// On the iterator a `Seq` reads its values through, when the source
	// is a `Seq` too: no reader has taken that `Seq` for this iterator
	// yet. It is taken when the first value is asked for
	// (`Runtime.claimLateSource(of:)`), and until then it is free for
	// any other reader.
	static let claimsLate: UInt16 = 1 << 6

	static func describing(_ reach: ValueReach) -> UInt16 {
		switch reach {
		case .whole, .unreified:
			return 0
		case .lazy:
			return lazy
		case .endless:
			return lazy | endless
		}
	}
}

extension Runtime {
	// MARK: Telling

	/// How much of a value is there: see ``ValueReach``. A container
	/// reference is one thing and whole (read its content first).
	///
	/// - Parameter value: Any value.
	/// - Returns: The reach. Nothing is computed and nothing allocated.
	public func reach(of value: Value) -> ValueReach {
		guard value.isObject else {
			return .whole
		}
		if heap.isList(value) {
			let pending = heap.field(value.ref, ListLayout.pending)
			guard pending.isObject else {
				return .whole
			}
			let flags = heap.aux(of: pending.ref)
			if flags & ForIteratorFlags.endless != 0 {
				return .endless
			}
			return flags & ForIteratorFlags.lazy != 0 ? .lazy : .unreified
		}
		if isSeq(value) {
			let flags = heap.aux(of: value.ref)
			if flags & Runtime.endlessSeqFlag != 0 {
				return .endless
			}
			if flags & SeqFlags.lazy != 0 {
				return .lazy
			}
			if producer(of: value).state == .done && !heap.field(value.ref, SeqLayout.source).isObject {
				return .whole
			}
			return .unreified
		}
		if isRange(value) {
			return isInfiniteRange(value.ref) ? .endless : .whole
		}
		return .whole
	}

	/// Tells whether a value is a positional object with a part that is
	/// not computed yet, lazy or not. A container reference is not (read
	/// its content first), and neither is a type object.
	public func isLazyList(_ value: Value) -> Bool {
		heap.isList(value) && heap.field(value.ref, ListLayout.pending).isObject
	}

	/// Tells whether a value, outside of a container, gives its values on
	/// demand and says so: a `Seq` that is marked lazy or endless, a range
	/// without an end, a positional object whose pending part comes from
	/// such a source. Assigned to an array, or made a list of, such a
	/// value is not read to its end.
	public func isLazySource(_ value: Value) -> Bool {
		reach(of: value) >= .lazy
	}

	/// Tells whether the next element of a positional object would come
	/// from a source that said it is lazy. A list written with a lazy
	/// `Slip` among its elements has that `Slip` still in front of it
	/// until an element of it has been asked for: up to then its values
	/// may be counted like those of any list, and this answers false.
	///
	/// - Parameter list: Any value; a container reference is read first.
	/// - Returns: False for a value that is no positional object, for one
	///   that is whole or merely not computed yet, and for one whose
	///   pending part is a chain of parts standing in front of a plain
	///   value or of a part nothing has been taken from. Nothing is
	///   computed and nothing allocated.
	public func isInsideLazyPart(_ list: Value) -> Bool {
		let value = heap.decont(list)
		guard reach(of: value) >= .lazy, heap.isList(value) else {
			return false
		}
		let pending = heap.field(value.ref, ListLayout.pending)
		guard heap.aux(of: pending.ref) & ForIteratorFlags.chain != 0 else {
			return true
		}
		let parts = heap.field(pending.ref, ForIteratorLayout.source)
		let next = heap.field(pending.ref, ForIteratorLayout.next)
		let position = next.isInt ? next.intValue : 0
		guard parts.isObject, position < Int64(heap.listCount(parts.ref)) else {
			return false
		}
		let part = heap.listSlot(parts.ref, position)
		// A part that is merely not computed yet may be counted like the
		// elements of any list, whatever stands behind it.
		guard part.isObject, heap.typeID(of: part) == .forIterator, heap.aux(of: part.ref) & ForIteratorFlags.lazy != 0 else {
			return false
		}
		return heap.aux(of: pending.ref) & ForIteratorFlags.entered != 0
	}

	// Notes that the list has come to stand in the lazy part its pending
	// part begins with: what asking it whether it is lazy does, without
	// taking a value. A list with any other pending part is left alone.
	mutating func enterLazyPart(_ list: Value) {
		guard isLazyList(list) else {
			return
		}
		let pending = heap.field(list.ref, ListLayout.pending).ref
		let flags = heap.aux(of: pending)
		if flags & ForIteratorFlags.chain != 0 {
			heap.setAux(of: pending, to: flags | ForIteratorFlags.entered)
		}
	}

	// MARK: Making

	// The iterator object over a `Seq`, a `Range` or a positional object,
	// standing at its first value; its header says what the source says of
	// its values now. The source lies in rooted memory; the result is not
	// rooted. A range that is not walked by number and has an end gives
	// the list of its values instead.
	mutating func makeValueIterator(over source: Value) throws(Raise) -> Value {
		let flags = ForIteratorFlags.describing(reach(of: source))
		if isRange(source) && !isIntegerRange(source.ref) {
			let made = try walkedRangeForSource(source)
			if made.isObject && heap.typeID(of: made) == .forIterator {
				heap.setAux(of: made.ref, to: flags)
			}
			return made
		}
		let iterator = heap.allocate(type: .forIterator, fieldCount: ForIteratorLayout.fieldCount, aux: flags)
		heap.setField(iterator, ForIteratorLayout.source, source)
		let first = isRange(source) ? rangeFirst(source.ref) : 0
		heap.setField(iterator, ForIteratorLayout.next, .int(first))
		return .object(iterator)
	}

	// What the field of a pending part holds while the code that produces
	// a value for the list runs: nothing a reader takes for a pending
	// part, and nothing an assignment to the list would have left there.
	static var pendingInUse: Value { .int(0) }

	// Makes a positional object one without elements whose values are
	// those of `source`, taken when they are asked for. Both lie in rooted
	// memory; `source` is a positional object, a `Seq` or a range.
	mutating func setPending(_ list: ObjRef, from source: Value) throws(Raise) {
		let iterator = try makeValueIterator(over: source)
		guard iterator.isObject, heap.typeID(of: iterator) == .forIterator else {
			// A range that turned out to have an end was listed instead.
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let whole = heap.keep(iterator)
			heap.setField(list, ListLayout.pending, .absent)
			if heap.isArray(.object(list)) {
				try arrayStore(list, from: whole)
			}
			return
		}
		// The iterator is reachable from the list before anything else
		// allocates.
		heap.setField(list, ListLayout.pending, iterator)
		heap.setField(list, ListLayout.storage, .absent)
		heap.setField(list, ListLayout.count, .int(0))
	}

	/// Makes a `List` or an `Array` of the values of a source, none of
	/// which is asked for here. The object is lazy when the source is
	/// (``reach(of:)``): the list of a `Seq` nobody called lazy has a
	/// pending part that is computed quietly by whoever needs it all.
	///
	/// - Parameters:
	///   - type: `List`, `Array` or a type derived from one of them.
	///   - source: A positional object, a `Seq` or a range; it does not
	///     have to be rooted. One that is whole gives an object with the
	///     same elements; any other value gives an object without
	///     elements.
	/// - Returns: The object; not rooted.
	/// - Throws: ``Raise`` for what the first value of a range throws, or
	///   an element of a whole source the array does not accept; of class
	///   `X::Seq::Consumed` for a `Seq` another reader has taken: the
	///   object is the reader of a `Seq` (``claimSeq(_:)``).
	public mutating func makeLazyList(type: TypeID = .list, from source: Value) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let values = heap.keep(heap.decont(source))
		try claimSeq(values)
		let list = heap.keep(makeEmptyList(type: type))
		if reach(of: values) != .whole {
			try setPending(list.ref, from: values)
			return list
		}
		guard heap.isList(values) || isSeq(values) || isRange(values) else {
			return list
		}
		let fromList = heap.isList(values)
		// A `Seq` that is whole has every value in its list, and has been
		// taken above.
		let whole: Value
		if isSeq(values) {
			whole = heap.keep(heap.field(values.ref, SeqLayout.produced))
		} else {
			whole = heap.keep(try wholeElements(of: values, "list", onto: "List"))
		}
		if heap.isArray(list) {
			try arrayStore(list.ref, from: whole)
			return list
		}
		var index = 0
		while index < heap.listCount(whole.ref) {
			let slot = heap.listSlot(whole.ref, Int64(index))
			// An element of another list comes without the container that
			// list holds it in.
			listPush(list, slot.isAbsent ? nilValue : (fromList ? heap.decont(slot) : slot))
			index += 1
		}
		return list
	}

	/// Makes a `Seq` that takes its values from another value when they
	/// are asked for. Nothing of the source runs here, and the `Seq` has
	/// no code and no task of its own.
	///
	/// - Parameters:
	///   - source: What gives the values: a positional object (its
	///     elements as they are stored, so those of an array are its
	///     containers), a `Seq`, a range, a hash (its pairs); any other
	///     value is the one value. It does not have to be rooted.
	///   - lazy: Whether the `Seq` says it is lazy whatever the source
	///     says. A source that is lazy or has no end makes the `Seq` so
	///     either way.
	///   - claimingLate: Whether a source that is a `Seq` is left to
	///     other readers until the first value of the new `Seq` is asked
	///     for: making the `Seq` does not touch the source then, and the
	///     failure of a source another reader has taken comes from that
	///     first reading instead of from here.
	/// - Returns: The `Seq`; not rooted.
	/// - Throws: ``Raise`` for what the first value of a range throws, and
	///   of class `X::Seq::Consumed` for a source that is a `Seq` another
	///   reader has taken: the new `Seq` is the reader of that one from
	///   here on (``claimSeq(_:)``), before any value is asked for, unless
	///   `claimingLate` is true.
	public mutating func makeSeq(over source: Value, lazy: Bool = false, claimingLate: Bool = false) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var values = heap.keep(heap.decont(source))
		let claimsLate = claimingLate && isSeq(values)
		if !claimsLate {
			try claimSeq(values)
		}
		if heap.isHash(values) && heap.isDefined(values) {
			values = heap.keep(hashPairs(values.ref))
		} else if !(heap.isList(values) || isSeq(values) || isRange(values)) {
			let single = heap.keep(makeEmptyList(type: .list, capacity: 1))
			listPush(single, values)
			values = single
		}
		var flags: UInt16 = lazy ? SeqFlags.lazy : 0
		switch reach(of: values) {
		case .whole, .unreified:
			break
		case .lazy:
			flags |= SeqFlags.lazy
		case .endless:
			flags |= SeqFlags.lazy | Runtime.endlessSeqFlag
		}
		var iterator = heap.keep(try makeValueIterator(over: values))
		if !(iterator.isObject && heap.typeID(of: iterator) == .forIterator) {
			// A range with an end that is not walked by number came back
			// as the list of its values.
			iterator = heap.keep(try makeValueIterator(over: iterator))
		}
		if claimsLate {
			// The iterator over a `Seq` is an object made here.
			heap.setAux(of: iterator.ref, to: heap.aux(of: iterator.ref) | ForIteratorFlags.claimsLate)
		}
		let seq = heap.keep(makeSeq(of: nilValue))
		heap.setField(seq.ref, SeqLayout.source, iterator)
		heap.setAux(of: seq.ref, to: heap.aux(of: seq.ref) | flags)
		return seq
	}

	/// The list of the values of a `Seq`, the same object every time it
	/// is asked for: what `.cache` gives. None of the values is produced
	/// here; the list has them as a pending part, lazy when the `Seq` is.
	/// From here on the values of the `Seq` are kept (``keepSeq(_:)``):
	/// it can be read any number of times, by any reader.
	///
	/// - Parameter seq: A `Seq`, outside of a container; it does not have
	///   to be rooted.
	/// - Returns: The list, which the `Seq` keeps alive.
	/// - Throws: ``Raise`` as ``makeLazyList(type:from:)`` does, and of
	///   class `X::Seq::Consumed` for a `Seq` a reader has taken.
	public mutating func cachedList(of seq: Value) throws(Raise) -> Value {
		let cached = heap.field(seq.ref, SeqLayout.cache)
		if cached.isObject {
			return cached
		}
		try keepSeq(seq)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(seq)
		let list = heap.keep(try makeLazyList(type: .list, from: seq))
		heap.setField(seq.ref, SeqLayout.cache, list)
		return list
	}

	// MARK: Reading

	/// Computes elements of a positional object with a pending part until
	/// it has `needed` of them or its values have ended; the end makes it
	/// an ordinary object. An array gets a container of its own for each
	/// value, made with the descriptor of its elements.
	///
	/// - Parameters:
	///   - list: A positional object, in rooted memory; one without a
	///     pending part is left as it is.
	///   - needed: The number of elements asked for.
	/// - Returns: Whether the object has at least `needed` elements now.
	/// - Throws: ``Raise`` for what the producer of a value throws, or a
	///   value that fails the type constraint of the array's elements.
	@inline(never)
	public mutating func reifyList(_ list: Value, toCount needed: Int) throws(Raise) -> Bool {
		let isArray = heap.isArray(list)
		// The variable the list was read from may be given another value
		// by the code that produces one.
		let outer = heap.openScope()
		defer { heap.closeScope(outer) }
		heap.protect(list)
		while heap.reifiedCount(list.ref) < needed {
			let pending = heap.field(list.ref, ListLayout.pending)
			guard pending.isObject else {
				return false
			}
			// One scope a value: the number of values has no bound.
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let said = heap.aux(of: pending.ref)
			if said & ForIteratorFlags.busy != 0 {
				// The code that produces a value for this lazy list came
				// to ask here: it gets the elements there are.
				return false
			}
			let iterator = heap.keep(pending)
			let fromList = heap.isList(heap.field(iterator.ref, ForIteratorLayout.source))
				&& said & ForIteratorFlags.chain == 0
			// Code that produces the value may read this list: for as long
			// as it runs the list has no pending part, so that every
			// reader takes the elements computed so far for all of them
			// and none asks the producer, which is busy, for one more. A
			// list that says it is lazy keeps the part, marked, and so
			// goes on saying it: its readers show what is computed and
			// that more is to come.
			if said & (ForIteratorFlags.lazy | ForIteratorFlags.endless) != 0 {
				heap.setAux(of: iterator.ref, to: said | ForIteratorFlags.busy)
			} else {
				heap.setField(list.ref, ListLayout.pending, Runtime.pendingInUse)
			}
			sourceIsBusy = false
			let produced: Value
			do {
				produced = try forIteratorNext(iterator)
			} catch {
				restorePending(list.ref, iterator)
				throw Raise()
			}
			if produced.isAbsent && sourceIsBusy {
				// No value, but not the end: a list further down is being
				// given a value by the code that asked. The part stays,
				// and whoever asked sees the elements there are.
				restorePending(list.ref, iterator)
				return heap.reifiedCount(list.ref) >= needed
			}
			if produced.isAbsent {
				// The end of the values makes the list an ordinary one,
				// unless the code gave it other content in the meantime.
				let left = heap.field(list.ref, ListLayout.pending)
				restorePending(list.ref, iterator)
				if left == Runtime.pendingInUse || left == iterator {
					heap.setField(list.ref, ListLayout.pending, .absent)
				}
				return heap.reifiedCount(list.ref) >= needed
			}
			let value = heap.keep(produced)
			restorePending(list.ref, iterator)
			if chainHasEnded(iterator.ref), heap.field(list.ref, ListLayout.pending) == iterator {
				// The value was the last part of the list as it was
				// written: nothing is left to come, and that is known
				// without asking for one more.
				heap.setField(list.ref, ListLayout.pending, .absent)
			}
			if isArray {
				let container = heap.keep(makeScalar(descriptor: elementDescriptor(list.ref)))
				try assign(value, to: container)
				listPush(list, container)
			} else {
				// An element of another list comes without the container
				// that list holds it in.
				listPush(list, fromList ? heap.decont(value) : value)
			}
		}
		return true
	}

	/// The failure of asking a lazy list for all its elements; `action`
	/// names what was asked (`.elems`, `push to`), `what` the kind of
	/// object the elements were to go onto, when there is one.
	public mutating func lazyListRefused(_ action: String, onto what: String = "") -> Raise {
		cannotBeLazy(action, onto: what)
	}

	// A list is being written and the argument at `start` is a `Slip`
	// with a part still to come: what is left, that `Slip` and every
	// argument behind it, becomes the pending part of the list, each in
	// its place, and nothing is computed. A `Slip` among them gives its
	// elements, one with a part still to come when the list comes to it.
	// The list says it is lazy when one of those parts does. The list
	// lies in rooted memory.
	@inline(never)
	mutating func chainRest(of arguments: Arguments, from start: Int, onto list: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let parts = heap.keep(makeEmptyList(type: .list, capacity: arguments.count - start))
		var flags = ForIteratorFlags.chain
		var index = start
		while index < arguments.count {
			let argument = withoutSlipHolder(arguments[index])
			index += 1
			guard heap.isSlip(argument) else {
				listPush(parts, argument)
				continue
			}
			if isLazyList(argument) {
				flags |= ForIteratorFlags.describing(reach(of: argument))
				// `listPush` holds what it is given while it makes room.
				let walked = try makeValueIterator(over: argument)
				listPush(parts, walked)
				continue
			}
			var inner = 0
			while inner < heap.listCount(argument.ref) {
				let slot = heap.listSlot(argument.ref, Int64(inner))
				listPush(parts, slot.isAbsent ? nilValue : slot)
				inner += 1
			}
		}
		let iterator = heap.allocate(type: .forIterator, fieldCount: ForIteratorLayout.fieldCount, aux: flags)
		heap.setField(iterator, ForIteratorLayout.source, parts)
		heap.setField(iterator, ForIteratorLayout.next, .int(0))
		// Behind the elements the list has.
		heap.setField(list.ref, ListLayout.pending, .object(iterator))
	}

	// Tells whether an iterator object over parts that follow one another
	// (`ForIteratorFlags.chain`) has given its last part. That is only
	// known behind a part that is a value: a part that is walked ends when
	// it is asked for a value and has none. Nothing is computed.
	func chainHasEnded(_ iterator: ObjRef) -> Bool {
		guard heap.aux(of: iterator) & ForIteratorFlags.chain != 0 else {
			return false
		}
		let parts = heap.field(iterator, ForIteratorLayout.source)
		let next = heap.field(iterator, ForIteratorLayout.next)
		guard parts.isObject, next.isInt else {
			return false
		}
		return next.intValue >= Int64(heap.listCount(parts.ref))
	}

	// Computes the elements of a list written with parts
	// (`ForIteratorFlags.chain`) up to the first part that says it is
	// lazy: what an assignment to an array takes at once. A part that is
	// merely not computed yet is computed to its end; nothing of a lazy
	// part is asked for, not even whether it has a value. Any other list
	// is left alone. The list lies in rooted memory.
	@inline(never)
	mutating func reifyUntilLazyPart(_ list: Value) throws(Raise) {
		while true {
			let pending = heap.field(list.ref, ListLayout.pending)
			guard pending.isObject, heap.typeID(of: pending) == .forIterator else {
				return
			}
			let said = heap.aux(of: pending.ref)
			guard said & ForIteratorFlags.chain != 0, said & ForIteratorFlags.busy == 0 else {
				return
			}
			let parts = heap.field(pending.ref, ForIteratorLayout.source)
			let next = heap.field(pending.ref, ForIteratorLayout.next)
			guard parts.isObject, next.isInt, next.intValue < Int64(heap.listCount(parts.ref)) else {
				return
			}
			let part = heap.listSlot(parts.ref, next.intValue)
			let have = heap.reifiedCount(list.ref)
			guard part.isObject, heap.typeID(of: part) == .forIterator else {
				// A value: the one element.
				guard try reifyList(list, toCount: have + 1) else {
					return
				}
				continue
			}
			if heap.aux(of: part.ref) & (ForIteratorFlags.lazy | ForIteratorFlags.endless) != 0 {
				return
			}
			// The part walks a `Slip`, which the list of the parts holds.
			let walked = heap.field(part.ref, ForIteratorLayout.source)
			let given = heap.field(part.ref, ForIteratorLayout.next)
			guard walked.isObject, heap.isList(walked), given.isInt else {
				return
			}
			try computeToEnd(walked)
			guard heap.field(list.ref, ListLayout.pending) == pending else {
				// The code that ran gave the list other content.
				return
			}
			let left = heap.reifiedCount(walked.ref) - Int(given.intValue)
			if left > 0 {
				guard try reifyList(list, toCount: have + left) else {
					return
				}
				continue
			}
			// Nothing is left of the part: the part behind it is next,
			// and has not been asked for anything.
			heap.setField(pending.ref, ForIteratorLayout.next, .int(next.intValue + 1))
			heap.setAux(of: pending.ref, to: said & ~ForIteratorFlags.entered)
		}
	}

	// Gives a list back the pending part `reifyList` took from it for the
	// time a value was produced, unless the code that ran gave the list
	// other content in the meantime.
	mutating func restorePending(_ list: ObjRef, _ iterator: Value) {
		// The mark of a lazy part goes, wherever the part is now.
		let said = heap.aux(of: iterator.ref)
		if said & ForIteratorFlags.busy != 0 {
			heap.setAux(of: iterator.ref, to: said & ~ForIteratorFlags.busy)
		}
		if heap.field(list, ListLayout.pending) == Runtime.pendingInUse {
			heap.setField(list, ListLayout.pending, iterator)
		}
	}

	// Whether a value is being produced for a positional object right
	// now: its pending part is taken away or marked for that time.
	func isBeingProduced(_ list: ObjRef) -> Bool {
		let pending = heap.field(list, ListLayout.pending)
		if pending == Runtime.pendingInUse {
			return true
		}
		return pending.isObject && heap.aux(of: pending.ref) & ForIteratorFlags.busy != 0
	}

	// Computes every value of a positional object or a `Seq` that is
	// still to come, whatever the value says of itself; one without an end
	// keeps this from returning. Any other value is left alone. The value
	// does not have to be rooted.
	mutating func computeToEnd(_ value: Value) throws(Raise) {
		if heap.isList(value) {
			_ = try reifyList(value, toCount: Int.max)
			return
		}
		guard isSeq(value) else {
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(value)
		while true {
			let produced = heap.field(value.ref, SeqLayout.produced)
			if try seqValue(value, at: heap.listCount(produced.ref)).isAbsent {
				return
			}
		}
	}

	/// What native code that needs every element of its operand calls
	/// first: when it returns, the value is whole. A value with a part
	/// that is merely not computed yet is computed to its end here; one
	/// that is lazy or has no end refuses. Any other value passes.
	///
	/// - Parameters:
	///   - value: The value, outside of a container: a positional object
	///     or a `Seq` is looked at, anything else passes. It does not
	///     have to be rooted, and stays alive through the call.
	///   - action: What was asked, for the failure (`.elems`, `join`).
	///   - what: The kind of object the elements were to go onto, if any.
	/// - Throws: ``Raise`` of class `X::Cannot::Lazy`, or what the code
	///   that produces a value throws.
	public mutating func refuseLazy(_ value: Value, _ action: String, onto what: String = "") throws(Raise) {
		switch reach(of: value) {
		case .whole:
			return
		case .unreified:
			try computeToEnd(value)
		case .lazy, .endless:
			throw cannotBeLazy(action, onto: what)
		}
	}

	/// What native code calls that was asked for every element firmly
	/// (`eager`, `.eager`, the values of a hash being initialized): when
	/// it returns, every value is computed, those of a lazy value too.
	/// Only a value known to have no end refuses. A `Seq` that says it is
	/// lazy goes on saying so; its values are all produced.
	///
	/// - Parameters:
	///   - value: The value, outside of a container; it does not have to
	///     be rooted, and stays alive through the call.
	///   - action: What was asked, for the failure (`.eager`).
	///   - what: The kind of object the elements were to go onto, if any.
	/// - Throws: ``Raise`` of class `X::Cannot::Lazy`, or what the code
	///   that produces a value throws.
	public mutating func forceWhole(_ value: Value, _ action: String, onto what: String = "") throws(Raise) {
		switch reach(of: value) {
		case .whole:
			return
		case .unreified, .lazy:
			try computeToEnd(value)
		case .endless:
			throw cannotBeLazy(action, onto: what)
		}
	}

	/// All the elements of a source, as a positional object that has
	/// them: what native code that walks every value of its operand
	/// reads.
	///
	/// - Parameters:
	///   - source: The source, outside of a container. A positional
	///     object gives itself, a `Seq` the list of its values (which it
	///     keeps), a range a new list of its values, a hash a new list of
	///     its pairs; any other value, a container among them, a new list
	///     of itself. It does not have to be rooted.
	///   - action: What was asked, for the failure.
	///   - what: The kind of object the elements were to go onto, if any.
	///   - forcing: Whether a lazy source is computed to its end
	///     (``forceWhole(_:_:onto:)``) instead of refused
	///     (``refuseLazy(_:_:onto:)``).
	/// - Returns: The list; not rooted.
	/// - Throws: ``Raise`` of class `X::Cannot::Lazy`, or what the code
	///   that produces a value throws; of class `X::Seq::Consumed` for a
	///   `Seq` another reader has taken. This is a reader that takes a
	///   `Seq` (``claimSeq(_:)``): the same `Seq` cannot be asked twice
	///   unless its values are kept (``keepSeq(_:)``).
	public mutating func wholeElements(
		of source: Value,
		_ action: String,
		onto what: String = "",
		forcing: Bool = false
	) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(source)
		// Refused before anything runs: the values of a `Seq` belong to
		// the reader that took them.
		if isConsumedSeq(source) {
			throw seqConsumed()
		}
		if forcing {
			try forceWhole(source, action, onto: what)
		} else {
			try refuseLazy(source, action, onto: what)
		}
		if heap.isList(source) {
			return source
		}
		if isSeq(source) {
			// Taken once the values are known to have an end: a `Seq`
			// that refused can still be read by someone else.
			try claimSeq(source)
			return heap.field(source.ref, SeqLayout.produced)
		}
		if isRange(source) {
			return try reify(source)
		}
		if !source.isContainer && heap.isHash(source) && heap.isDefined(source) {
			return hashPairs(source.ref)
		}
		let single = heap.keep(makeEmptyList(type: .list, capacity: 1))
		listPush(single, source)
		return single
	}

	/// Computes elements of a positional object or values of a `Seq`
	/// until there are `count` of them or the values have ended: what
	/// native code that looks at the front of its operand calls first
	/// (`.head`, `.Bool`, the elements `.gist` shows).
	///
	/// - Parameters:
	///   - value: A positional object or a `Seq`, outside of a container;
	///     it does not have to be rooted. Any other value has no front
	///     to compute.
	///   - count: How many are wanted.
	/// - Returns: How many there are now: possibly more than `count`,
	///   fewer when the values ended before; 0 for any other value. Of a
	///   positional object these are the elements
	///   `heap.reifiedCount(_:)` counts, of a `Seq` the first values of
	///   ``seqValue(_:at:)``.
	/// - Throws: ``Raise`` for what the code that produces a value throws,
	///   and of class `X::Seq::Consumed` for a `Seq` a reader has taken.
	///   Looking at the front of a `Seq` leaves the values where they
	///   are, so they are kept from here on (``keepSeq(_:)``), and the
	///   same `Seq` can be asked again.
	public mutating func firstElements(of value: Value, _ count: Int) throws(Raise) -> Int {
		if heap.isList(value) {
			if heap.reifiedCount(value.ref) < count {
				_ = try reifyList(value, toCount: count)
			}
			return heap.reifiedCount(value.ref)
		}
		guard isSeq(value) else {
			return 0
		}
		try keepSeq(value)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(value)
		if count > 0 {
			_ = try seqValue(value, at: count - 1)
		}
		return heap.listCount(heap.field(value.ref, SeqLayout.produced).ref)
	}

	/// Produces ahead, in native code, the values of a `Seq` of the
	/// library (``SeqFlags/passesTake``) that a method of the prelude is
	/// about to read when native code calls it (`.Str`, `.gist`, `.raku`,
	/// `.Numeric`, `.Bool`), and keeps them, as those methods do. A `take`
	/// of the code of the program the sequence runs reaches the `gather`
	/// around the caller only from a read made here: the instruction that
	/// called the native code is carried out again. Under the method call
	/// the read would stand on the native stack, where the `take` cannot
	/// suspend its `gather`. The method then finds the values made.
	///
	/// - Parameters:
	///   - value: Any value, outside of a container; it does not have to
	///     be rooted. Only a `Seq` that passes a `take` on and that no
	///     reader has taken is read; one without an end only when a
	///     single value is wanted.
	///   - count: How many values the method reads: 1 for the truth of
	///     the sequence, `Int.max` for all of them.
	/// - Throws: ``Raise`` for what the code that produces a value throws,
	///   a `take` passing on included.
	public mutating func produceAhead(of value: Value, _ count: Int) throws(Raise) {
		// One a reader has taken is left to the method, which tells what
		// that means for it.
		guard isSeq(value), heap.aux(of: value.ref) & (SeqFlags.passesTake | SeqFlags.consumed) == SeqFlags.passesTake else {
			return
		}
		try readAhead(value, count)
	}

	// The reading of `produceAhead(of:_:)`, apart from its test: every
	// coercion that calls a method comes by the test, and nearly none of
	// them gets here.
	@inline(never)
	mutating func readAhead(_ seq: Value, _ count: Int) throws(Raise) {
		if count > 1 && isLazySource(seq) {
			return
		}
		_ = try firstElements(of: seq, count)
	}
}

enum CoreLazyLists {
	// `.is-lazy` of a positional object: whether a part of it is still to
	// come from a source that said it is lazy. A part that is merely not
	// computed yet is computed here, to its end: nothing else can tell
	// that no lazy source stands further down.
	static func isLazy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let list = runtime.heap.decont(arguments[0])
		if runtime.reach(of: list) == .unreified {
			try runtime.computeToEnd(list)
		}
		guard runtime.reach(of: list) >= .lazy else {
			return .bool(false)
		}
		runtime.enterLazyPart(list)
		return .bool(true)
	}

	// See `Runtime.slipPartRoutineName`.
	static func slipPart(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.slipPartRoutineName, &runtime)
		var content = runtime.heap.decont(arguments[0])
		if runtime.isCapture(content) {
			content = runtime.heap.field(content.ref, CaptureObjectLayout.positional)
		}
		let walked = runtime.heap.isList(content) || runtime.isSeq(content)
		guard walked, !runtime.heap.isSlip(content), runtime.reach(of: content) != .whole else {
			// Nothing is still to come, or the operand is a `Slip`
			// already: what `|` gives everywhere.
			return try CoreCaptures.slipPrefix(&runtime, arguments)
		}
		// The capture, if there was one, holds the list of its arguments.
		return try runtime.makeLazyList(type: .slip, from: content)
	}

	// See `Runtime.lazyLikeRoutineName`.
	static func markLazyLike(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count != 3 {
			try CoreOperators.expect(2, arguments, Runtime.lazyLikeRoutineName, &runtime)
		}
		let seq = runtime.heap.decont(arguments[0])
		guard runtime.isSeq(seq) else {
			return arguments[0]
		}
		// Asked before the source is: this can run a method of the
		// program, and nothing is held across it.
		var endsByCode = false
		if arguments.count == 3 {
			endsByCode = try runtime.truth(of: arguments[2])
		}
		var flags: UInt16 = 0
		switch runtime.reach(of: runtime.heap.decont(arguments[1])) {
		case .whole, .unreified:
			break
		case .lazy:
			flags = SeqFlags.lazy
		case .endless:
			// The code that walks the source still runs when nobody reads
			// the sequence.
			flags = SeqFlags.lazy | Runtime.endlessSeqFlag | SeqFlags.runsUnread
			if endsByCode {
				flags |= SeqFlags.endsByCode
			}
		}
		runtime.heap.setAux(of: seq.ref, to: runtime.heap.aux(of: seq.ref) | flags)
		return seq
	}

	// See `Runtime.reachRoutineName`.
	static func reachOf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.reachRoutineName, &runtime)
		return .int(Int64(runtime.reach(of: runtime.heap.decont(arguments[0])).rawValue))
	}

	// See `Runtime.lazyGatherRoutineName`.
	static func lazyGather(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "lazy-gather", &runtime)
		let seq = runtime.makeGather(arguments[0])
		// Nothing allocates between the making and the mark. The loop
		// hands its turns over by itself (`PRODUCE-RW`); a `take` in its
		// body is for a `gather` around the loop.
		runtime.heap.setAux(of: seq.ref, to: runtime.heap.aux(of: seq.ref) | SeqFlags.lazy | SeqFlags.passesTake)
		return seq
	}

	// See `Runtime.seqOverRoutineName`.
	static func seqOver(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.seqOverRoutineName, &runtime)
		let lazy = try runtime.truth(of: arguments[1])
		return try runtime.makeSeq(over: arguments[0], lazy: lazy)
	}

	// See `Runtime.sameKindHashRoutineName`.
	static func sameKindHash(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.sameKindHashRoutineName, &runtime)
		return runtime.makeHash(like: runtime.heap.decont(arguments[0]))
	}

	// See `Runtime.sameKindArrayRoutineName`.
	static func sameKindArray(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.sameKindArrayRoutineName, &runtime)
		return runtime.makeArray(like: runtime.heap.decont(arguments[0]))
	}

	// See `Runtime.declareRoleRoutineName`.
	static func declareRole(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.declareRoleRoutineName, &runtime)
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let wanted = runtime.heap.typeID(of: runtime.heap.decont(arguments[1]))
		guard type != .null, runtime.declareBuiltinRole(wanted, doneBy: type) else {
			throw runtime.fail(.invalidOperand, "\(Runtime.declareRoleRoutineName) needs a type and one of the built-in roles")
		}
		return runtime.nilValue
	}
}

extension Runtime {
	/// The name of the routine that makes an empty hash of the kind of
	/// another: one argument, an associative object. A hash that keeps its
	/// keys as objects gives one of the same type, with the same type of
	/// keys and the same descriptor of values; any other value gives a
	/// plain `Hash`. For code of the prelude that builds the result of an
	/// operation on a hash key by key.
	public static let sameKindHashRoutineName = "HASH-LIKE"

	/// The name of the routine that says of a type that it does one of
	/// the built-in roles that stand in as types (`Positional`,
	/// `Associative`, `Callable`, `Iterable`, `Numeric`, `Real`, `Stringy`): two
	/// arguments, the type object of a class or a role and the type
	/// object of the built-in role. Every type that is or does the first
	/// passes for the second from then on, in a binding, in the choice of
	/// a `multi` candidate and in a smartmatch. For code of the prelude,
	/// whose classes cannot compose those names.
	public static let declareRoleRoutineName = "DECLARE-BUILTIN-ROLE"

	/// An empty hash of the kind of `model`: for a hash that keeps its
	/// keys as objects one of the same type with the same type of keys
	/// and descriptor of values, for anything else a plain `Hash`.
	///
	/// - Parameter model: The value, outside of a container; it does not
	///   have to be rooted.
	/// - Returns: The hash; not rooted.
	public mutating func makeHash(like model: Value) -> Value {
		guard model.isObject, heap.isHash(model), !heap.header(of: model.ref).isTypeObject else {
			return makeHash()
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(model)
		let own = heap.field(model.ref, HashLayout.descriptor)
		let descriptor = own.isObject ? own.ref : ObjRef.null
		guard isObjectHash(model.ref) else {
			return makeHash(descriptor: descriptor)
		}
		return makeObjectHash(
			keyType: heap.field(model.ref, HashLayout.keyType),
			descriptor: descriptor,
			type: heap.typeID(of: model)
		)
	}

	/// The name of the routine that makes an empty array of the kind of
	/// another: one argument, a positional object. An array gives one of
	/// the same type with the same descriptor of elements (their type
	/// constraint and default); any other value gives a plain `Array`. For
	/// code of the prelude that builds the result of an operation on an
	/// array element by element.
	public static let sameKindArrayRoutineName = "ARRAY-LIKE"

	/// An empty array of the kind of `model`: for an array one of the same
	/// type with the same descriptor of elements, for anything else a
	/// plain `Array`.
	///
	/// - Parameter model: The value, outside of a container; it does not
	///   have to be rooted.
	/// - Returns: The array; not rooted.
	public mutating func makeArray(like model: Value) -> Value {
		guard model.isObject, heap.isArray(model), !heap.header(of: model.ref).isTypeObject else {
			return makeArray()
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(model)
		let array = heap.keep(makeEmptyList(type: heap.typeID(of: model)))
		let descriptor = heap.field(model.ref, ListLayout.descriptor)
		if descriptor.isObject {
			heap.setField(array.ref, ListLayout.descriptor, descriptor)
		}
		// Whether the model is an array of a native type, asked of the
		// flags of its descriptor in line: an ordinary array, which is
		// what nearly every model is, pays for no call.
		if descriptor.isObject && !DescriptorFlags(rawValue: heap.aux(of: descriptor.ref)).isDisjoint(with: .native) {
			// Its type is not below `Array`, so the flag is not there yet,
			// and its descriptor names the array it belongs to.
			heap.setAux(of: array.ref, to: heap.aux(of: array.ref) | ListFlags.array.rawValue)
			heap.setField(array.ref, ListLayout.descriptor, .object(makeNativeElementDescriptor(like: model.ref, of: array.ref)))
		}
		return array
	}

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreLazyLists() {
		addMethod("is-lazy", to: .list, CoreLazyLists.isLazy)
		registerRoutine(Runtime.sameKindHashRoutineName, CoreLazyLists.sameKindHash)
		registerRoutine(Runtime.declareRoleRoutineName, CoreLazyLists.declareRole)
		registerRoutine(Runtime.junctionTurnsRoutineName, CoreAutothreading.junctionTurns)
	}

	/// The name of the routine that makes a sequence say of its values
	/// what another value says of its own, and gives the sequence back:
	/// `SEQUENCE-LAZY-LIKE(gather { … }, @source)`. Two arguments, the
	/// `Seq` and the value its values are made of; a source that is lazy
	/// makes the sequence lazy, one without an end makes it endless too,
	/// any other leaves it as it is. Code of the prelude that makes a
	/// sequence by walking a source calls it, so that the result of a
	/// `map` over a lazy list refuses what the list refuses.
	///
	/// A third argument, when it is true, says that the walk runs a block
	/// of the program, which can end it with `last` whatever the source
	/// is: `SEQUENCE-LAZY-LIKE(gather { … }, @source, True)`. Over a
	/// source without an end such a sequence still says it is lazy, but
	/// `.eager` reads it instead of refusing (``SeqFlags/endsByCode``).
	/// Code that cannot hold a `last` (`* + 1`, a value to match) is not
	/// to be passed as true: `.eager` would never return.
	public static let lazyLikeRoutineName = "SEQUENCE-LAZY-LIKE"

	/// The name of the routine that makes a `Seq` over a value without
	/// running anything: `SEQUENCE-OVER(@source, True)`. Two arguments,
	/// the source and whether the sequence says it is lazy whatever the
	/// source says (``makeSeq(over:lazy:)``).
	public static let seqOverRoutineName = "SEQUENCE-OVER"

	/// The name of the routine that makes the `Seq` of a loop written
	/// after `lazy`: one argument, the closure of the loop, which hands
	/// the value of each turn over. The sequence says it is lazy; nothing
	/// of the loop runs. No program can write the name; the compiler
	/// looks the routine up to emit its call.
	public static let lazyGatherRoutineName = "lazy producer"

	/// Installs the routines above. Called once, when the runtime is
	/// created, behind every other native function, so that the numbers
	/// of those stay as they are.
	mutating func installCoreReach() {
		registerRoutine(Runtime.lazyLikeRoutineName, CoreLazyLists.markLazyLike)
		registerRoutine(Runtime.seqOverRoutineName, CoreLazyLists.seqOver)
		registerRoutine(Runtime.lazyGatherRoutineName, CoreLazyLists.lazyGather)
		registerRoutine(Runtime.reachRoutineName, CoreLazyLists.reachOf)
	}

	/// The name of the routine that tells how far the values of a source
	/// reach, without computing any: `SEQUENCE-REACH(@source)`. One
	/// argument; the answer is the number of the case of ``ValueReach``:
	/// 0 for a source that is all there, 1 for one with values still to
	/// come, 2 for a lazy one, 3 for one without an end. Code of the
	/// prelude that walks several sources at once asks each, and marks
	/// its result by the one that decides (the shortest for a zip).
	public static let reachRoutineName = "SEQUENCE-REACH"

	/// The name of the routine behind `|value` written as an element of a
	/// list (`(0, |$l)`): one argument. It gives what `prefix:<|>` gives,
	/// but of a positional object or a `Seq` with values still to come it
	/// computes none, lazy or not: the `Slip` has them as its pending
	/// part, and the list it is written into takes them when it is asked
	/// (`chainRest`). Only `infix:<,>` is given such a `Slip`; everywhere
	/// else `|` computes the values nobody called lazy. No program can
	/// write the name; the compiler looks the routine up to emit its
	/// call.
	public static let slipPartRoutineName = "slip part"

	/// Installs that routine. Called once, when the runtime is created,
	/// behind every other native function, so that the numbers of those
	/// stay as they are.
	mutating func installCoreSlipParts() {
		registerRoutine(Runtime.slipPartRoutineName, CoreLazyLists.slipPart)
	}

	/// Installs `ARRAY-LIKE`. Called once, when the runtime is created,
	/// behind every other native function, so that the numbers of those
	/// stay as they are.
	mutating func installCoreSameKindArray() {
		registerRoutine(Runtime.sameKindArrayRoutineName, CoreLazyLists.sameKindArray)
	}
}
