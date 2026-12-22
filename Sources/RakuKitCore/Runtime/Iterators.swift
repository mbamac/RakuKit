// Iterator objects: what `.iterator` of a positional object, a `Seq` or a
// `Range` gives, and the methods that take values out of one.
//
// An iterator object is a thin instance of the type `RakuKit::Iterator`
// around the
// iterator object a `for` loop walks its source with (`ForIteratorLayout`):
// everything that knows how to give the next value of a source is there
// already (`Runtime.forIteratorNext`), and the methods here only say how
// many values are taken and where they go.
//
// The end of the values is told by one value that is no value of any
// source: the type object of the type `IterationEnd`. A program compares
// against it by identity (`=:=`), and the name `IterationEnd` in a program
// is that type object.
//
// The names `Iterator` and `PredictiveIterator` belong to two roles the
// core prelude declares, with the methods of the protocol written on top
// of `pull-one`. The types of this file have names of their own and are
// said to do those roles (`ROLE-DONE-BY`), so a test against the role is
// true for the iterators made here without any method being composed
// into them.
//
// A class of the program that is an iterator itself (it has a method
// `pull-one`) is walked the other way round: the iterator object a `for`
// loop walks with can stand in front of such an object
// (`ForIteratorFlags.foreign`, `walker(ofIterator:)`), and then every
// reader of the core takes the values the object gives. The core never
// asks whether the object does the role: the method is what counts.

// The fields of an iterator object.
enum IteratorLayout {
	// The iterator object over the source (`ForIteratorLayout`).
	static var walker: Int { 0 }
	static var fieldCount: Int { 1 }
}

extension Runtime {
	/// The name of the type of iterator objects. The name `Iterator` is
	/// that of the role the type is said to do.
	public static let iteratorTypeName = "RakuKit::Iterator"

	/// The name of the type of the iterator objects that tell how many
	/// values they have left without producing one (`count-only`,
	/// `bool-only`): those over a range of integers or strings with an
	/// end, and over the keys of a range. It inherits from the type of
	/// iterator objects; the name `PredictiveIterator` is that of the
	/// role it is said to do.
	public static let predictiveIteratorTypeName = "RakuKit::PredictiveIterator"

	/// The name of the type whose type object ends an iteration.
	public static let iterationEndTypeName = "IterationEnd"

	/// The value that says an iterator has no more values: no value of
	/// any source is identical to it.
	public var iterationEnd: Value {
		.object(types.typeObject(of: iterationEndType))
	}

	/// Tells whether a value, outside of a container, is an iterator
	/// object made by ``makeIterator(over:)``.
	public func isIterator(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let type = heap.typeID(of: value)
		guard type == iteratorType || type == predictiveIteratorType else {
			return false
		}
		// An instance a program made with `.new` has no walker.
		let cell = heap.header(of: value.ref)
		guard !cell.isTypeObject, cell.fieldCount > UInt32(IteratorLayout.walker) else {
			return false
		}
		return heap.field(value.ref, IteratorLayout.walker).isObject
	}

	/// Makes an iterator object over the values of a source, standing at
	/// the first. None of the values is computed here.
	///
	/// - Parameter source: A positional object (its elements as they are
	///   stored, so those of an array are its containers), a `Seq`, a
	///   `Range` or a hash (its pairs), outside of a container; any other
	///   value is the one value. It does not have to be rooted.
	/// - Returns: The iterator object; not rooted.
	/// - Throws: ``Raise`` for what the first value of a range throws, and
	///   of class `X::Seq::Consumed` for a `Seq` another reader has taken:
	///   the iterator is the reader of a `Seq` (``claimSeq(_:)``).
	public mutating func makeIterator(over source: Value) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var values = heap.keep(source)
		try claimSeq(values)
		var isWalked = values.isObject && !heap.header(of: values.ref).isTypeObject
			&& (heap.isList(values) || isSeq(values) || isRange(values))
		// Asked of the source as it came: a range that is listed below is
		// a list like any other afterwards. One value is one value left;
		// a hash does not say how many pairs it has.
		let isPairs = !isWalked && heap.isHash(values) && heap.isDefined(values)
		let tells = isWalked ? foretellsCount(values) : !isPairs
		let type = tells ? predictiveIteratorType : iteratorType
		if isPairs {
			// The pairs as they are now.
			values = heap.keep(hashPairs(values.ref))
			isWalked = true
		}
		if !isWalked {
			let single = heap.keep(makeEmptyList(type: .list, capacity: 1))
			listPush(single, values)
			values = single
		}
		var walker = heap.keep(try makeValueIterator(over: values))
		if !(walker.isObject && heap.typeID(of: walker) == .forIterator) {
			// A range with an end that is not walked by number came back
			// as the list of its values.
			walker = heap.keep(try makeValueIterator(over: walker))
		}
		let iterator = heap.allocate(type: type, fieldCount: IteratorLayout.fieldCount)
		heap.setField(iterator, IteratorLayout.walker, walker)
		return .object(iterator)
	}

	/// Says of a `Seq` that the iterator over it tells how many values it
	/// has left (`count-only`, `bool-only`): what a built-in does with
	/// the `Seq` it returns when all the values exist already and their
	/// number is part of the answer (a reversed or sorted list), and what
	/// `.Seq` does over a source that tells. A `Seq` that runs code for
	/// its values (`map`) or whose number of values is not known until
	/// they are walked (`flat`) is left unmarked.
	///
	/// The mark is honoured only while the values can be counted without
	/// producing any, so marking a `Seq` over a source that cannot tell
	/// changes nothing.
	///
	/// - Parameter seq: A `Seq` from ``makeSeq(of:)`` or
	///   ``makeSeq(over:lazy:)``, outside of a container; any other value
	///   is left alone. Nothing is allocated.
	public mutating func foretellCount(of seq: Value) {
		guard isSeq(seq) else {
			return
		}
		heap.setAux(of: seq.ref, to: heap.aux(of: seq.ref) | SeqFlags.foretellsCount)
	}

	// Whether the iterator over a source is one that tells how many values
	// it has left (`count-only`, `bool-only`): a range of numbers or of
	// strings with an end, a list that is no array and has all its
	// values, a `Seq` that takes its values from a range
	// of integers with an end, which is what the keys of a range are, and
	// a `Seq` marked so (`SeqFlags.foretellsCount`). The
	// source is outside of a container.
	func foretellsCount(_ source: Value) -> Bool {
		if isRange(source) {
			if isIntegerRange(source.ref) {
				return rangeLast(source.ref) != nil
			}
			let min = heap.field(source.ref, RangeLayout.min)
			let max = heap.field(source.ref, RangeLayout.max)
			if heap.isStr(min) && heap.isStr(max) {
				return true
			}
			// A range of numbers that are not all integers, with an end:
			// it is walked through the list of its values, which is made
			// when the iterator is and knows how many it has.
			return isRealNumber(min) && isRealNumber(max) && !isInfiniteRange(source.ref)
		}
		if heap.isList(source) {
			// A list that has all its values. An array does not tell: it
			// can grow under the iterator.
			return !heap.isArray(source) && reach(of: source) == .whole
		}
		guard isSeq(source) else {
			return false
		}
		let inner = heap.field(source.ref, SeqLayout.source)
		if heap.aux(of: source.ref) & SeqFlags.foretellsCount != 0 {
			// Whoever made the sequence said so (`foretellCount(of:)`).
			// It holds only while the values can be counted without
			// producing any: no code of its own still to run, and a
			// source, if there is one, that can tell.
			guard producer(of: source).state == .done else {
				return false
			}
			guard inner.isObject, heap.typeID(of: inner) == .forIterator else {
				return true
			}
			return valuesLeft(in: inner) != nil
		}
		guard inner.isObject, heap.typeID(of: inner) == .forIterator else {
			return false
		}
		let walked = heap.field(inner.ref, ForIteratorLayout.source)
		return isRange(walked) && isIntegerRange(walked.ref) && rangeLast(walked.ref) != nil
	}

	// The number of values the object a source is walked through has
	// left; `nil` for a source that cannot tell without producing them.
	// Nothing is produced and nothing allocated.
	func valuesLeft(in walker: Value) -> Int64? {
		let source = heap.field(walker.ref, ForIteratorLayout.source)
		let next = heap.field(walker.ref, ForIteratorLayout.next)
		guard source.isObject, next.isInt else {
			return nil
		}
		if isRange(source) {
			// The field is the next number.
			guard isIntegerRange(source.ref), let last = rangeLast(source.ref) else {
				return nil
			}
			return Swift.max(0, last - next.intValue + 1)
		}
		if heap.isList(source) {
			// The field is the number of values handed out.
			guard reach(of: source) == .whole else {
				return nil
			}
			return Swift.max(0, Int64(heap.listCount(source.ref)) - next.intValue)
		}
		guard isSeq(source) else {
			return nil
		}
		// What the sequence has taken from its own source already, and
		// what that has left, less what was handed out from here.
		let produced = heap.field(source.ref, SeqLayout.produced)
		var count = produced.isObject ? Int64(heap.listCount(produced.ref)) : 0
		let inner = heap.field(source.ref, SeqLayout.source)
		if inner.isObject && heap.typeID(of: inner) == .forIterator {
			guard let more = valuesLeft(in: inner) else {
				return nil
			}
			count += more
		}
		return Swift.max(0, count - next.intValue)
	}

	/// Makes a `Seq` of the values an iterator object has left. The
	/// sequence and the iterator take them from the same place: a value
	/// one of them took is gone for the other.
	///
	/// - Parameter iterator: An iterator object (``isIterator(_:)``) or
	///   an object of the program with a method `pull-one`
	///   (``walker(ofIterator:)``); it does not have to be rooted.
	/// - Returns: The `Seq`, lazy when the source of the iterator is, or
	///   when the object of the program says so; not rooted.
	/// - Throws: ``Raise`` for a value that is no iterator, and for what
	///   the method `is-lazy` of an object of the program throws.
	public mutating func makeSeq(overIterator iterator: Value) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(iterator)
		let walked = heap.keep(try walker(ofIterator: iterator))
		let seq = heap.keep(makeSeq(of: nilValue))
		heap.setField(seq.ref, SeqLayout.source, walked)
		let said = heap.aux(of: walked.ref)
		var flags: UInt16 = 0
		if said & ForIteratorFlags.lazy != 0 {
			flags |= SeqFlags.lazy
		}
		if said & ForIteratorFlags.endless != 0 {
			flags |= SeqFlags.lazy | Runtime.endlessSeqFlag
		}
		heap.setAux(of: seq.ref, to: heap.aux(of: seq.ref) | flags)
		return seq
	}

	// MARK: Iterators of the program

	/// Tells whether a value, outside of a container, is an object of the
	/// program that can be walked as an iterator: an instance, not made
	/// here, whose class has a method `pull-one`. Whether the class does
	/// the role `Iterator` is not asked.
	public func isForeignIterator(_ value: Value) -> Bool {
		guard value.isObject, !isIterator(value), !heap.header(of: value.ref).isTypeObject else {
			return false
		}
		guard let name = symbols.lookup("pull-one") else {
			return false
		}
		return findMethod(name, on: value).isPresent
	}

	/// The object the values of an iterator are walked through: what a
	/// `for` loop, a `Seq` and a list with a part still to come take
	/// their values from.
	///
	/// For an iterator object made here it is the one inside it. For an
	/// object of the program it is a new one that stands in front of the
	/// object: each value is what the method `pull-one` gives, as it is
	/// given (a `Slip` is one value), and after the method has answered
	/// `IterationEnd` it is not called again. The object is asked
	/// `is-lazy` here, once, if it has the method; what it answers is
	/// what the values say of themselves from then on.
	///
	/// The method `pull-one` runs under native code: a `take` in it
	/// cannot suspend a `gather` around whatever reads the values.
	///
	/// - Parameter iterator: An iterator object (``isIterator(_:)``) or
	///   an object of the program (``isForeignIterator(_:)``); a
	///   container is read first. It does not have to be rooted.
	/// - Returns: The object; not rooted.
	/// - Throws: ``Raise`` for any other value, and for what `is-lazy`
	///   throws.
	public mutating func walker(ofIterator iterator: Value) throws(Raise) -> Value {
		let object = heap.decont(iterator)
		if isIterator(object) {
			return heap.field(object.ref, IteratorLayout.walker)
		}
		guard isForeignIterator(object) else {
			throw fail(.invalidOperand, "An iterator is needed (an object with a method 'pull-one'), not a value of type \(typeName(of: object))")
		}
		return try foreignWalker(over: object, askingLazy: true)
	}

	// The iterator object in front of an object of the program
	// (`ForIteratorFlags.foreign`): the field of the source holds the
	// object, the field of the next value holds something that is neither
	// a number nor absent until the values have ended. `askingLazy` says
	// whether the object is asked `is-lazy`; a loop that walks every value
	// anyway has no use for the answer. The object does not have to be
	// rooted; the result is not rooted.
	@inline(never)
	mutating func foreignWalker(over object: Value, askingLazy: Bool) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(object)
		var flags = ForIteratorFlags.foreign
		if askingLazy {
			let question = symbols.intern("is-lazy")
			if findMethod(question, on: object).isPresent {
				let said = heap.keep(try callMethod(question, on: object))
				if try truth(of: said) {
					flags |= ForIteratorFlags.lazy
				}
			}
		}
		let made = heap.allocate(type: .forIterator, fieldCount: ForIteratorLayout.fieldCount, aux: flags)
		heap.setField(made, ForIteratorLayout.source, object)
		heap.setField(made, ForIteratorLayout.next, nilValue)
		return .object(made)
	}

	// The iterator object a `for` loop walks an object through whose
	// class has a method `iterator` written in the language: what the
	// method gives, when that is an iterator. Nil for every other value,
	// and for a method that gives something else. The value lies in
	// rooted memory; the result is not rooted.
	@inline(never)
	mutating func walkerThroughMethod(_ source: Value) throws(Raise) -> Value? {
		guard classSupport.iteratorMethodCount != 0, source.isObject, !heap.header(of: source.ref).isTypeObject else {
			return nil
		}
		let type = heap.typeID(of: source)
		guard type != .null, types.findMethod(classSupport.iterator, in: type).kind == .code else {
			return nil
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let made = heap.keep(heap.decont(try callMethod(classSupport.iterator, on: source)))
		if isIterator(made) {
			return heap.field(made.ref, IteratorLayout.walker)
		}
		guard isForeignIterator(made) else {
			return nil
		}
		return try foreignWalker(over: made, askingLazy: false)
	}

	// The object of the program a `Seq` was made over
	// (`makeSeq(overIterator:)`), as long as nothing has been taken from
	// it through the `Seq`: no value produced, the end not seen, and no
	// reader that walks the values has taken the `Seq`. Nil for every
	// other value. Nothing is allocated.
	func unreadForeignIterator(of seq: Value) -> Value? {
		guard isSeq(seq), !isConsumedSeq(seq) else {
			return nil
		}
		let walker = heap.field(seq.ref, SeqLayout.source)
		guard walker.isObject, heap.typeID(of: walker) == .forIterator,
			heap.aux(of: walker.ref) & ForIteratorFlags.foreign != 0,
			!heap.field(walker.ref, ForIteratorLayout.next).isAbsent
		else {
			return nil
		}
		let produced = heap.field(seq.ref, SeqLayout.produced)
		guard !produced.isObject || heap.listCount(produced.ref) == 0 else {
			return nil
		}
		return heap.field(walker.ref, ForIteratorLayout.source)
	}

	// The next value of an iterator object, as its source stores it;
	// absent at the end. The iterator lies in rooted memory; the value is
	// not rooted.
	mutating func iteratorNext(_ iterator: Value) throws(Raise) -> Value {
		let walker = heap.field(iterator.ref, IteratorLayout.walker)
		sourceIsBusy = false
		return try forIteratorNext(walker)
	}

	// The invocant of a method of iterator objects, or the failure of
	// calling the method on anything else (the type object).
	mutating func iteratorInvocant(_ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let invocant = heap.decont(arguments[0])
		guard isIterator(invocant) else {
			throw fail(.invalidOperand, "Cannot call '\(method)' on a type object of type Iterator; an iterator object is needed")
		}
		return invocant
	}

	// Hands a value an iterator gave to what collects it: an array gets
	// it in a container of its own, anything else is asked to `push` it.
	// Both lie in rooted memory.
	mutating func iteratorPush(_ value: Value, onto target: Value) throws(Raise) {
		let collector = heap.decont(target)
		if heap.isArray(collector) && !heap.header(of: collector.ref).isTypeObject && !isLazyList(collector) {
			try arrayPush(collector, value)
			return
		}
		_ = try callMethod(symbols.intern("push"), on: collector, [value])
	}

	// Takes up to `limit` values out of an iterator and hands each to
	// `target`, or to nobody when there is no target. Returns whether the
	// iterator came to its end before `limit` values were taken.
	mutating func iteratorTake(_ iterator: Value, _ limit: Int64, onto target: Value?) throws(Raise) -> Bool {
		var taken: Int64 = 0
		while taken < limit {
			// One scope a value: their number has no bound.
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let next = try iteratorNext(iterator)
			if next.isAbsent {
				return true
			}
			if let target {
				let value = heap.keep(next)
				try iteratorPush(value, onto: target)
			}
			taken += 1
		}
		return false
	}
}

enum CoreIterators {
	// `.iterator` of a positional object, a `Seq`, a `Range` or a hash,
	// and of any other value, which is the one value its iterator gives.
	// A `Seq` over an iterator of the program that nothing has been taken
	// from gives that very object.
	//
	// A junction is one value here, like any other that is not walked:
	// the method belongs to every value, so the call is not one on each
	// value of the junction, and the iterator gives the junction itself.
	static func iterator(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		// The iterator is the reader of a sequence. One whose values are
		// kept gives an iterator over those, never the object under it:
		// what that object gave would be missing from the values kept.
		if !runtime.isKeptSeq(invocant), let foreign = runtime.unreadForeignIterator(of: invocant) {
			try runtime.claimSeq(invocant)
			return foreign
		}
		return try runtime.makeIterator(over: invocant)
	}

	// See `Runtime.roleDoneByRoutineName`.
	static func roleDoneBy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.roleDoneByRoutineName, &runtime)
		let role = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let named = runtime.heap.decont(arguments[1])
		let type: TypeID
		if runtime.heap.isStr(named) {
			type = runtime.findType(named: runtime.heap.string(of: named)) ?? .null
		} else {
			type = runtime.heap.typeID(of: named)
		}
		guard role != .null, runtime.types.isRole(role), type != .null, type != role else {
			throw runtime.fail(.invalidOperand, "\(Runtime.roleDoneByRoutineName) needs a role and a type, or the name of one")
		}
		runtime.types.addConformance([role], to: type)
		return runtime.nilValue
	}

	// See `Runtime.sequencePredictorRoutineName`.
	static func sequencePredictor(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.sequencePredictorRoutineName, &runtime)
		return runtime.unreadForeignIterator(of: runtime.heap.decont(arguments[0])) ?? runtime.nilValue
	}

	// See `Runtime.sequenceForetellsRoutineName`.
	static func sequenceForetells(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.sequenceForetellsRoutineName, &runtime)
		let seq = runtime.heap.decont(arguments[0])
		runtime.foretellCount(of: seq)
		return seq
	}

	// `.iterator` of an iterator: itself.
	static func itself(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.decont(arguments[0])
	}

	// `pull-one`: the next value, or `IterationEnd`.
	static func pullOne(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let iterator = try runtime.iteratorInvocant(arguments, "pull-one")
		let next = try runtime.iteratorNext(iterator)
		return next.isAbsent ? runtime.iterationEnd : next
	}

	// `push-exactly(target, n)` and `push-at-least(target, n)`: up to `n`
	// values go onto the target. `IterationEnd` when the values ended
	// before that, otherwise `n`.
	static func pushExactly(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let iterator = try runtime.iteratorInvocant(arguments, "push-exactly")
		try CoreOperators.expect(3, arguments, "push-exactly", &runtime)
		let count = try runtime.elementPosition(arguments[2])
		if try runtime.iteratorTake(iterator, count, onto: arguments[1]) {
			return runtime.iterationEnd
		}
		return .int(count)
	}

	// `push-all(target)`: every value that is left goes onto the target.
	// A source that says it has no end refuses.
	static func pushAll(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let iterator = try runtime.iteratorInvocant(arguments, "push-all")
		try CoreOperators.expect(2, arguments, "push-all", &runtime)
		try refuseEndless(&runtime, iterator, "push-all")
		_ = try runtime.iteratorTake(iterator, Int64.max, onto: arguments[1])
		return runtime.iterationEnd
	}

	// `push-until-lazy(target)`: like `push-all` for a source that does
	// not say it is lazy; a lazy one is left alone, and the answer is not
	// `IterationEnd`.
	static func pushUntilLazy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let iterator = try runtime.iteratorInvocant(arguments, "push-until-lazy")
		try CoreOperators.expect(2, arguments, "push-until-lazy", &runtime)
		if saysLazy(runtime, iterator) {
			return .object(runtime.types.typeObject(of: .mu))
		}
		_ = try runtime.iteratorTake(iterator, Int64.max, onto: arguments[1])
		return runtime.iterationEnd
	}

	// `sink-all`: every value that is left is produced and dropped.
	static func sinkAll(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let iterator = try runtime.iteratorInvocant(arguments, "sink-all")
		try refuseEndless(&runtime, iterator, "sink-all")
		_ = try runtime.iteratorTake(iterator, Int64.max, onto: nil)
		return runtime.iterationEnd
	}

	// `skip-one`: drops one value; 1 when there was one, 0 at the end.
	// The answer is a number, not a `Bool`.
	static func skipOne(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let iterator = try runtime.iteratorInvocant(arguments, "skip-one")
		return .int(try runtime.iteratorTake(iterator, 1, onto: nil) ? 0 : 1)
	}

	// `skip-at-least(n)`: drops `n` values; 1 when there were that many,
	// 0 otherwise.
	static func skipAtLeast(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let iterator = try runtime.iteratorInvocant(arguments, "skip-at-least")
		try CoreOperators.expect(2, arguments, "skip-at-least", &runtime)
		let count = try runtime.elementPosition(arguments[1])
		return .int(try runtime.iteratorTake(iterator, count, onto: nil) ? 0 : 1)
	}

	// `skip-at-least-pull-one(n)`: drops `n` values and gives the next;
	// `IterationEnd` when the values end on the way.
	static func skipAtLeastPullOne(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let iterator = try runtime.iteratorInvocant(arguments, "skip-at-least-pull-one")
		try CoreOperators.expect(2, arguments, "skip-at-least-pull-one", &runtime)
		let count = try runtime.elementPosition(arguments[1])
		if try runtime.iteratorTake(iterator, count, onto: nil) {
			return runtime.iterationEnd
		}
		let next = try runtime.iteratorNext(iterator)
		return next.isAbsent ? runtime.iterationEnd : next
	}

	// `is-lazy`: whether the source said it is lazy when the iterator
	// was made.
	static func isLazy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let iterator = try runtime.iteratorInvocant(arguments, "is-lazy")
		return .bool(saysLazy(runtime, iterator))
	}

	// `count-only`: how many values are left; none is produced.
	static func countOnly(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let iterator = try runtime.iteratorInvocant(arguments, "count-only")
		return .int(try valuesLeft(&runtime, iterator, "count-only"))
	}

	// `bool-only`: whether a value is left; none is produced.
	static func boolOnly(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let iterator = try runtime.iteratorInvocant(arguments, "bool-only")
		return .bool(try valuesLeft(&runtime, iterator, "bool-only") > 0)
	}

	// What an iterator that tells its count has left. The type promises
	// an answer; an object of it made by other means has none.
	static func valuesLeft(_ runtime: inout Runtime, _ iterator: Value, _ method: String) throws(Raise) -> Int64 {
		let walker = runtime.heap.field(iterator.ref, IteratorLayout.walker)
		guard let left = runtime.valuesLeft(in: walker) else {
			throw runtime.fail(.invalidOperand, "Cannot call '\(method)' on an iterator that does not know its values in advance")
		}
		return left
	}

	// `IterationEnd` shows as its name, however it is asked.
	static func endName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.makeStr(Runtime.iterationEndTypeName)
	}

	static func saysLazy(_ runtime: borrowing Runtime, _ iterator: Value) -> Bool {
		let walker = runtime.heap.field(iterator.ref, IteratorLayout.walker)
		return runtime.heap.aux(of: walker.ref) & ForIteratorFlags.lazy != 0
	}

	// Taking every value of a source that is known to have no end would
	// not return.
	static func refuseEndless(_ runtime: inout Runtime, _ iterator: Value, _ action: String) throws(Raise) {
		let walker = runtime.heap.field(iterator.ref, IteratorLayout.walker)
		if runtime.heap.aux(of: walker.ref) & ForIteratorFlags.endless != 0 {
			throw runtime.lazyListRefused(action)
		}
	}
}

extension Runtime {
	/// Defines the types `Iterator` and `IterationEnd` and installs the
	/// methods of this file. Called once, when the runtime is created,
	/// behind every other type and native function of the core, so that
	/// the numbers of those stay as they are.
	mutating func installCoreIterators() {
		guard let iterator = try? defineType(name: Runtime.iteratorTypeName, parents: [.any]),
			let end = try? defineType(name: Runtime.iterationEndTypeName, parents: [.any])
		else {
			fatalError("RakuKit: the types of iterators cannot be defined")
		}
		iteratorType = iterator
		iterationEndType = end
		for type in [TypeID.list, TypeID.seq, TypeID.range] {
			addMethod("iterator", to: type, CoreIterators.iterator)
		}
		addMethod("iterator", to: iterator, CoreIterators.itself)
		addMethod("pull-one", to: iterator, CoreIterators.pullOne)
		addMethod("push-exactly", to: iterator, CoreIterators.pushExactly)
		addMethod("push-at-least", to: iterator, CoreIterators.pushExactly)
		addMethod("push-all", to: iterator, CoreIterators.pushAll)
		addMethod("push-until-lazy", to: iterator, CoreIterators.pushUntilLazy)
		addMethod("sink-all", to: iterator, CoreIterators.sinkAll)
		addMethod("skip-one", to: iterator, CoreIterators.skipOne)
		addMethod("skip-at-least", to: iterator, CoreIterators.skipAtLeast)
		addMethod("skip-at-least-pull-one", to: iterator, CoreIterators.skipAtLeastPullOne)
		addMethod("is-lazy", to: iterator, CoreIterators.isLazy)
		addMethod("Str", to: end, CoreIterators.endName)
		addMethod("gist", to: end, CoreIterators.endName)
		addMethod("raku", to: end, CoreIterators.endName)
		// Behind everything above, for the same reason: the type and the
		// two native functions take the numbers that follow.
		guard let predictive = try? defineType(name: Runtime.predictiveIteratorTypeName, parents: [iterator]) else {
			fatalError("RakuKit: the types of iterators cannot be defined")
		}
		predictiveIteratorType = predictive
		addMethod("count-only", to: predictive, CoreIterators.countOnly)
		addMethod("bool-only", to: predictive, CoreIterators.boolOnly)
	}

	/// The name of the routine that says of a type that it does a role
	/// without composing anything into it: `ROLE-DONE-BY(Role, Type)`.
	/// Two arguments, the type object of a role and the type object of
	/// the type, or the name of the type as a string. A test of the type,
	/// and of every type that inherits from it now, against the role or a
	/// role that role does is true from then on; the methods of the type
	/// stay what they are. For code of the prelude that declares a role
	/// the types of the core already behave as.
	public static let roleDoneByRoutineName = "ROLE-DONE-BY"

	/// The name of the routine that gives the object of the program a
	/// `Seq` was made over (`Seq.new($iterator)`), as long as nothing has
	/// been taken from it through the `Seq`: `SEQUENCE-PREDICTOR($seq)`.
	/// One argument; `Nil` for any other value. Nothing is taken and the
	/// `Seq` stays as it is. Code of the prelude asks it before it counts
	/// the values of a `Seq`, so that an iterator that tells how many it
	/// has left is asked instead of being walked.
	public static let sequencePredictorRoutineName = "SEQUENCE-PREDICTOR"

	/// The name of the routine that says of a `Seq` that the iterator
	/// over it tells how many values it has left
	/// (``foretellCount(of:)``), and gives the `Seq` back:
	/// `SEQUENCE-FORETELLS($seq)`. One argument; any other value is given
	/// back as it came. For code of the prelude that returns a `Seq` of
	/// values that all exist already.
	public static let sequenceForetellsRoutineName = "SEQUENCE-FORETELLS"

	/// The name of the routine that says of a `Seq` that its values are
	/// kept (``keepSeq(_:)``) and gives its argument back; any other
	/// value comes back as it is. One argument, outside of a container.
	/// No program can write the name: the compiler looks the routine up
	/// and calls it on the operand of `@( )`, which reads a `Seq` through
	/// the values it keeps, in front of the call of `list`.
	public static let keepSequenceRoutineName = "keep sequence"

	/// Installs the routines above, `iterator` for every value, and the
	/// methods of a `Seq` that came with its being read once. Called
	/// once, when the runtime is created, behind every other native
	/// function, so that the numbers of those stay as they are; no type
	/// is defined.
	mutating func installCoreIteratorProtocol() {
		registerRoutine(Runtime.roleDoneByRoutineName, CoreIterators.roleDoneBy)
		registerRoutine(Runtime.sequencePredictorRoutineName, CoreIterators.sequencePredictor)
		registerRoutine(Runtime.sequenceForetellsRoutineName, CoreIterators.sequenceForetells)
		// A method of `Mu` answers for a junction too: as for one value.
		addMethod("iterator", to: .mu, CoreIterators.iterator)
		registerRoutine(Runtime.keepSequenceRoutineName, CoreSequences.keepSequence)
		addMethod("sink", to: .seq, CoreSequences.seqSink)
		// What the prelude builds its sequences and its labelled loops
		// with; behind everything else, as the routines above.
		registerRoutine(Runtime.passesTakeRoutineName, CoreSequences.passesTake)
		registerRoutine(Runtime.produceRoutineName, CoreSequences.produce)
		registerRoutine(Runtime.produceRWRoutineName, CoreSequences.produceRW)
		registerRoutine(CoreControlExceptions.controlLabelRoutineName, CoreControlExceptions.controlLabel)
	}
}
