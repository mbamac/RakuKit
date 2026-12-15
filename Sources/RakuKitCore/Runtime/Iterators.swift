// Iterator objects: what `.iterator` of a positional object, a `Seq` or a
// `Range` gives, and the methods that take values out of one.
//
// An iterator object is a thin instance of the type `Iterator` around the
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
// This is the part of the protocol a program needs to walk what the
// language gives it. A class of the program that is an iterator itself
// (`does Iterator`, with its own `pull-one`) is not served here.

// The fields of an iterator object.
enum IteratorLayout {
	// The iterator object over the source (`ForIteratorLayout`).
	static var walker: Int { 0 }
	static var fieldCount: Int { 1 }
}

extension Runtime {
	/// The name of the type of iterator objects.
	public static let iteratorTypeName = "Iterator"

	/// The name of the type of the iterator objects that tell how many
	/// values they have left without producing one (`count-only`,
	/// `bool-only`): those over a range of integers or strings with an
	/// end, and over the keys of a range. It inherits from `Iterator`.
	public static let predictiveIteratorTypeName = "PredictiveIterator"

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
	///   stored, so those of an array are its containers), a `Seq` or a
	///   `Range`, outside of a container; any other value is the one
	///   value. It does not have to be rooted.
	/// - Returns: The iterator object; not rooted.
	/// - Throws: ``Raise`` for what the first value of a range throws.
	public mutating func makeIterator(over source: Value) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var values = heap.keep(source)
		let isWalked = values.isObject && !heap.header(of: values.ref).isTypeObject
			&& (heap.isList(values) || isSeq(values) || isRange(values))
		// Asked of the source as it came: a range that is listed below is
		// a list like any other afterwards.
		let type = isWalked && foretellsCount(values) ? predictiveIteratorType : iteratorType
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
	// it has left (`count-only`, `bool-only`): a range of integers or of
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
			return heap.isStr(heap.field(source.ref, RangeLayout.min)) && heap.isStr(heap.field(source.ref, RangeLayout.max))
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
	/// - Parameter iterator: An iterator object
	///   (``isIterator(_:)``), outside of a container; it does not have
	///   to be rooted.
	/// - Returns: The `Seq`, lazy when the source of the iterator is; not
	///   rooted.
	public mutating func makeSeq(overIterator iterator: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(iterator)
		let walker = heap.field(iterator.ref, IteratorLayout.walker)
		let seq = heap.keep(makeSeq(of: nilValue))
		heap.setField(seq.ref, SeqLayout.source, walker)
		let said = heap.aux(of: walker.ref)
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
	// `.iterator` of a positional object, a `Seq` or a `Range`.
	static func iterator(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.makeIterator(over: runtime.heap.decont(arguments[0]))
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
}
