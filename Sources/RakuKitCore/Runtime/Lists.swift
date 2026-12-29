// Positional objects: `List`, `Array`, `Slip`.
//
// All three are one representation (`PayloadKind.list`, `ListLayout`): a
// small object with an element count and a reference to a storage cell whose
// fields are the element slots. They differ in what a slot holds and what
// may be done to it:
//
// - a `List` is immutable. A slot holds whatever the list was built from: a
//   value, or the container of a variable (`($a, $b)`), which is what makes
//   `($a, $b) = 1, 2` an assignment to the variables;
// - an `Array` (`ListFlags.array`) holds one `Scalar` per element, made with
//   the element descriptor of the array. A slot that was never assigned is
//   absent, and reading it gives a container that creates the element when
//   it is assigned to (`VivifierLayout`);
// - a `Slip` (`ListFlags.slip`) is a `List` that gives its elements to the
//   list it is put into. `Empty` is the slip without elements.
//
// "Itemization" is a property of the container, not of the type: a list held
// in a `Scalar` is one item wherever a bare list would be taken apart.

/// The native functions of positional objects, and the pattern for the
/// methods of the built-in library.
///
/// **A method of a positional type** is a native function like any other
/// method (see ``CoreMethods``). It gets at the elements through four
/// functions and never reads the fields itself:
///
/// ```swift
/// // `List.elems`: the number of elements; 1 for the type object.
/// static func listElems(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
/// 	let invocant = arguments[0]
/// 	guard runtime.heap.isList(invocant) else {
/// 		return .int(1)
/// 	}
/// 	// Every element is needed: one still to come is computed here,
/// 	// and a lazy list refuses.
/// 	try runtime.refuseLazy(invocant, ".elems")
/// 	return .int(Int64(runtime.heap.listCount(invocant.ref)))
/// }
///
/// // The texts of the elements, joined by a space.
/// static func listStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
/// 	let invocant = arguments[0]
/// 	try runtime.refuseLazy(invocant, ".Str")
/// 	var parts: [String] = []
/// 	var index = 0
/// 	// The count is read again on every turn: `.Str` of an element is a
/// 	// method call, and it may change the array.
/// 	while runtime.heap.isList(invocant) && index < runtime.heap.listCount(invocant.ref) {
/// 		let element = runtime.listValue(invocant.ref, index)
/// 		parts.append(try runtime.stringify(element))
/// 		index += 1
/// 	}
/// 	return runtime.heap.makeStr(parts.joined(separator: " "))
/// }
/// ```
///
/// - `heap.isList(_:)` tells a positional object from everything else,
///   the type objects `List` and `Array` included; `heap.isArray(_:)` and
///   `heap.isSlip(_:)` tell the kinds apart;
/// - `heap.listCount(_:)` is the number of elements of a list that has
///   them all: a method says first how much of the list it needs
///   (`runtime.refuseLazy`, `forceWhole`, `wholeElements`,
///   `firstElements`; see `LazyLists.swift`), or reads
///   `heap.reifiedCount(_:)`, the number of elements computed so far;
/// - `runtime.listValue(_:_:)` is the value of an element, without its
///   container; an element of an array that was never assigned reads as
///   the default of the array's elements;
/// - `heap.listSlot(_:_:)` is the slot as stored (a container for an array
///   element), for a method that hands the element itself on.
///
/// The invocant and the elements it holds are rooted for the whole call. A
/// value read out of a slot stays alive as long as it stays in the list.
///
/// **A method that returns a new list** builds it under a scoped root:
///
/// ```swift
/// let scope = runtime.heap.openScope()
/// defer { runtime.heap.closeScope(scope) }
/// let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
/// runtime.listPush(result, element)      // as it is: a container stays one
/// ```
///
/// and one that fills an `Array` uses `runtime.makeArray()` with
/// `runtime.arrayPush(_:_:)`, which puts each value into a container of its
/// own. `flat` is the first with a recursion: an element that is a
/// positional object *and not in a container* is taken apart, everything
/// else is pushed.
///
/// Registered by the core, and not to be registered again: the routines
/// `infix:<,>` and `postcircumfix:<[ ]>`.
enum CoreLists {
	// `infix:<,>`: a `List` of the arguments as they are. A `Slip` among
	// them contributes its elements, and a container does not keep it from
	// that: `(1, $s, 3)` has four elements when `$s` holds a `Slip` of
	// two. Only an operand is looked at this way: a container that is an
	// element of the `Slip` goes into the list as it is, whatever it
	// holds.
	static func makeList(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: arguments.count))
		var index = 0
		while index < arguments.count {
			let argument = runtime.withoutSlipHolder(arguments[index])
			if runtime.heap.isSlip(argument) {
				if runtime.isLazyList(argument) {
					// Nothing of a `Slip` with a part still to come is
					// asked for here, lazy or not: it and what stands
					// behind it come when the list is asked for them.
					try runtime.chainRest(of: arguments, from: index, onto: list)
					return list
				}
				var inner = 0
				while inner < runtime.heap.listCount(argument.ref) {
					let slot = runtime.heap.elementValue(argument.ref, Int64(inner))
					runtime.listPush(list, slot.isAbsent ? runtime.nilValue : slot)
					inner += 1
				}
			} else {
				runtime.listPush(list, argument)
			}
			index += 1
		}
		return list
	}

	// The list of the variables of `my ($a, $b)`: a `List` of the
	// containers as they are. Nothing is looked into: a variable that
	// holds a `Slip` is still the one variable to assign to.
	static func variableList(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: arguments.count))
		var index = 0
		while index < arguments.count {
			runtime.listPush(list, arguments[index])
			index += 1
		}
		return list
	}

	// `[…]`: a new `Array` holding what the expression between the
	// brackets gives. One argument follows the rule of assignment to an
	// array: a positional value outside of a container gives its elements,
	// anything else is the one element.
	static func arrayLiteral(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let array = runtime.heap.keep(runtime.makeArray())
		if arguments.count == 1 {
			try runtime.arrayStore(array.ref, from: arguments[0])
		} else if arguments.count > 1 {
			let made = try makeList(&runtime, arguments)
			let list = runtime.heap.keep(made)
			try runtime.arrayStore(array.ref, from: list)
		}
		return array
	}

	/// `r[b][r[c]]` in full: what the `atPos` instruction does when its
	/// inline path does not apply, and what the routine
	/// `postcircumfix:<[ ]>` does.
	///
	/// The result is the element as it is stored: for an array, the
	/// container of the element. An element of an array that does not exist
	/// gives a container that creates it on assignment; one of a list gives
	/// `Nil`. Every element of a container whose content is undefined is
	/// such a creating container too: the assignment makes an array of the
	/// content first. A value that is not positional is a list of itself.
	///
	/// Code as the index is called with the number of elements and gives
	/// the index (`@a[*-1]`). An index that can point at no element, one
	/// below zero or one past the only position of a value that is not
	/// positional, makes the result a `Failure` of class `X::OutOfRange`.
	///
	/// `instruction` is the word of the instruction, when one asks: it
	/// tells an element read to be assigned to (`Instruction.storeMark`)
	/// from any other.
	@inline(never)
	static func atPos(_ runtime: inout Runtime, _ target: Value, _ index: Value, instruction: UInt64 = 0) throws(Raise) -> Value {
		if target.isObject && index.isInt && index.intValue >= 0 && runtime.heap.isGuardedList(target.ref) {
			// An array the inline path of the instruction leaves alone,
			// with a plain index: its short way. An element of full
			// machine words read for its value is read here, in line.
			if instruction & (Instruction.storeMark | Instruction.valueMark) == Instruction.valueMark,
				runtime.heap.aux(of: target.ref) & (ListFlags.packed.rawValue | ListFlags.shaped.rawValue) == ListFlags.packed.rawValue
			{
				let storage = runtime.heap.field(target.ref, ListLayout.storage)
				if storage.isObject, index.intValue < runtime.heap.field(target.ref, ExtendedListLayout.count).intValue {
					let cell = runtime.heap.header(of: storage.ref)
					if cell.fieldCount == 0 {
						let place = (Int(index.intValue) &+ Int(runtime.heap.field(target.ref, ExtendedListLayout.start).intValue)) &<< 3
						if cell.aux == UInt16(ParameterInfo.Native.int.rawValue) {
							return .int(UnsafeRawPointer(runtime.heap.payloadPointer(storage.ref)).load(fromByteOffset: place, as: Int64.self))
						}
						if cell.aux == UInt16(ParameterInfo.Native.num.rawValue) {
							return .num(UnsafeRawPointer(runtime.heap.payloadPointer(storage.ref)).load(fromByteOffset: place, as: Double.self))
						}
					}
				}
			}
			if instruction & (Instruction.storeMark | Instruction.valueMark) == Instruction.storeMark | Instruction.valueMark,
				runtime.heap.aux(of: target.ref) & (ListFlags.packed.rawValue | ListFlags.shaped.rawValue) == ListFlags.packed.rawValue
			{
				// The element is needed only for a moment (the target of
				// an assignment nobody reads the value of, the topic of a
				// turn): the one container the array keeps for that is
				// told its place and what the element is now.
				let kept = runtime.heap.field(target.ref, ExtendedListLayout.reference)
				let storage = runtime.heap.field(target.ref, ListLayout.storage)
				if kept.isContainer, storage.isObject,
					index.intValue < runtime.heap.field(target.ref, ExtendedListLayout.count).intValue
				{
					let cell = runtime.heap.header(of: storage.ref)
					if cell.fieldCount == 0 {
						let place = (Int(index.intValue) &+ Int(runtime.heap.field(target.ref, ExtendedListLayout.start).intValue)) &<< 3
						let bytes = UnsafeRawPointer(runtime.heap.payloadPointer(storage.ref))
						// Whether it stands for the topic of a turn: a
						// store of another type then fails another way.
						runtime.heap.setField(kept.ref, PackedReferenceLayout.isTopic, .bool(instruction & Instruction.turnMark != 0))
						if cell.aux == UInt16(ParameterInfo.Native.int.rawValue) {
							runtime.heap.setField(kept.ref, VivifierLayout.index, index)
							runtime.heap.setField(kept.ref, ScalarLayout.value, .int(bytes.load(fromByteOffset: place, as: Int64.self)))
							return kept
						}
						if cell.aux == UInt16(ParameterInfo.Native.num.rawValue) {
							runtime.heap.setField(kept.ref, VivifierLayout.index, index)
							runtime.heap.setField(kept.ref, ScalarLayout.value, .num(bytes.load(fromByteOffset: place, as: Double.self)))
							return kept
						}
					}
				}
			}
			return try runtime.guardedElement(target.ref, index.intValue, instruction)
		}
		return try atPosOfAnything(&runtime, target, index, instruction: instruction)
	}

	// Everything `atPos` does not decide on its short ways. Kept apart so
	// that those ways run in a small frame: this function needs a large
	// one, which is touched page by page on entry.
	@inline(never)
	static func atPosOfAnything(_ runtime: inout Runtime, _ target: Value, _ index: Value, instruction: UInt64) throws(Raise) -> Value {
		if target.isObject && runtime.heap.typeID(of: target) == .forIterator {
			// The element of a turn of a `for` loop over values produced
			// on demand: the next one, whatever the number of the turn.
			// When there is none, the loop is over, as after `last`.
			let value = try runtime.forIteratorNext(target)
			if value.isAbsent {
				throw runtime.raiseControl(.last, payload: .absent)
			}
			return value
		}
		if runtime.classSupport.subscriptMethodCount != 0 || runtime.holdsRoleItself(target) {
			// An object whose class answers the subscript itself, or a
			// role, whose methods no class has before the role is first
			// used as one.
			let receiver = runtime.heap.decont(target)
			let forStore = instruction & Instruction.storeMark != 0
			if runtime.classMayAnswer(receiver, positional: true),
				let found = try runtime.elementThroughMethod(receiver, index, positional: true, forStore: forStore)
			{
				return found
			}
		}
		if runtime.isTwoStars(runtime.heap.decont(index)) {
			// The two stars, also out of a variable: every leaf.
			return try runtime.leafElements(of: target)
		}
		// Code as the index is run first: it may store into the target.
		let place = try runtime.elementPlace(index, in: target)
		let object = runtime.heap.decont(target)
		if runtime.isFailure(object) {
			// An element of a failure is the failure, as unhandled as it
			// was: whoever uses it finds out what went wrong.
			return object
		}
		if runtime.hasNoSubscript(object) {
			throw runtime.subscriptRefused(object, index, positional: true)
		}
		let holdsNothing = target.isContainer && !runtime.heap.isDefined(object) && object != runtime.nilValue
		if place.position < 0 {
			if holdsNothing && (place.isComputed || instruction & Instruction.storeMark == 0) {
				// A variable that holds nothing has no element at any
				// index: reading one gives nothing, whatever the index.
				// Only an assignment written to the element is told that
				// no array could ever have it.
				return .object(runtime.core.anyObject)
			}
			// There is no such element anywhere. The failure is the
			// result of the subscript, thrown once somebody uses it.
			let isItem = !(runtime.isSeq(object) || runtime.isRange(object) || runtime.heap.isList(object)
				|| runtime.isMatch(object) || holdsNothing)
			throw runtime.indexOutOfRange(place, ofItem: isItem)
		}
		let position = Int(place.position)
		if runtime.isSeq(object) {
			// Produced now, if it has not been yet. The `Seq` lies in the
			// register of the operand, or in the container that does. An
			// index reads the values where they are, so they are kept.
			try runtime.keepSeq(object)
			let value = try runtime.seqValue(object, at: position)
			return value.isAbsent ? runtime.nilValue : value
		}
		if runtime.isRange(object) {
			guard runtime.isIntegerRange(object.ref) else {
				// Walked to the position; the range lies in the register of
				// the operand, or in the container that does.
				let value = try runtime.rangeValue(object, at: position)
				return value.isAbsent ? runtime.nilValue : value
			}
			let first = runtime.rangeFirst(object.ref)
			if let last = runtime.rangeLast(object.ref), first + Int64(position) > last {
				return runtime.nilValue
			}
			return .int(first + Int64(position))
		}
		if runtime.heap.isList(object) {
			if runtime.heap.isGuardedList(object.ref) {
				return try runtime.guardedElement(object.ref, Int64(position), instruction)
			}
			var slot = runtime.heap.listSlot(object.ref, Int64(position))
			if slot.isAbsent && runtime.isLazyList(object) {
				// An element that is not computed yet is computed now, with
				// those before it. The list lies in the register of the
				// operand, or in the container that does.
				_ = try runtime.reifyList(object, toCount: position + 1)
				slot = runtime.heap.listSlot(object.ref, Int64(position))
			}
			if !slot.isAbsent {
				return slot
			}
			if runtime.heap.isArray(object) {
				if runtime.heap.aux(of: object.ref) & ListFlags.shaped.rawValue != 0, position >= runtime.heap.listCount(object.ref) {
					// An array with a fixed shape has no element there
					// and never will.
					throw runtime.dimensionOutOfRange(Int64(position), dimension: 1, size: runtime.heap.listCount(object.ref))
				}
				return runtime.makeVivifier(object.ref, position)
			}
			return runtime.nilValue
		}
		if holdsNothing {
			// A variable that holds nothing yet: assigning to the element
			// makes an array of it. `Nil` is not nothing yet: it is what a
			// failed match left, and its elements are `Nil`.
			return runtime.makeVivifier(owner: target, place: .int(Int64(position)))
		}
		if runtime.isMatch(object) {
			return runtime.matchCapture(of: object, at: position)
		}
		if runtime.isCapture(object) {
			// The positional arguments of a capture; a position past them
			// is `Nil`.
			let positional = runtime.heap.field(object.ref, CaptureObjectLayout.positional)
			guard positional.isObject else {
				return runtime.nilValue
			}
			let slot = runtime.heap.listSlot(positional.ref, Int64(position))
			return slot.isAbsent ? runtime.nilValue : slot
		}
		if object == runtime.nilValue {
			// Every element of `Nil` is `Nil`, at whatever position.
			return object
		}
		guard position == 0 else {
			throw runtime.indexOutOfRange(place, ofItem: true)
		}
		return object
	}

	static func postcircumfixIndex(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 2 && runtime.isTwoStars(runtime.heap.decont(arguments[1])) {
			// The two stars give every leaf, whatever adverbs stand
			// behind the brackets: none of them has a say.
			return try runtime.leafElements(of: arguments[0])
		}
		// With adverbs, or without an index, the library answers; it is
		// handed the arguments as they are, so that it sees those passed by
		// name.
		if arguments.count != 2 || runtime.namedArgumentCount(of: arguments) > 0,
			let adverbs = runtime.findRoutine(Runtime.positionalAdverbsRoutineName)
		{
			return try runtime.natives.function(adverbs)(&runtime, arguments)
		}
		try CoreOperators.expect(2, arguments, "postcircumfix:<[ ]>", &runtime)
		// The index as it is: a list, a range or the star outside of a
		// container asks for a slice.
		return try runtime.elements(of: arguments[0], at: arguments[1], positional: true)
	}
}

extension Heap {
	/// Tells whether a value is a positional object: a `List`, an `Array`,
	/// a `Slip` or an object of a type derived from them. A container
	/// reference is not (read its content first), and neither is a type
	/// object.
	@inlinable @inline(__always)
	public func isList(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.list.raw
	}

	/// Tells whether a value is an array: a positional object whose
	/// elements are containers.
	@inlinable @inline(__always)
	public func isArray(_ value: Value) -> Bool {
		isList(value) && header(of: value.ref).aux & ListFlags.array.rawValue != 0
	}

	/// Tells whether a value is a `Slip` outside of a container.
	@inlinable @inline(__always)
	public func isSlip(_ value: Value) -> Bool {
		isList(value) && header(of: value.ref).aux & ListFlags.slip.rawValue != 0
	}

	/// Tells whether a value can be walked and so needs a container to pass
	/// as one item: a positional object, an associative one, a `Seq`, a
	/// `Range`. A container reference is not (read its content first), and
	/// neither is a type object.
	///
	/// One read of the header and compares, nothing else: the instruction
	/// loop asks this for every value it makes an item of.
	@inlinable @inline(__always)
	public func isIterable(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let cell = header(of: value.ref)
		let kind = cell.payloadKind.raw
		if kind == PayloadKind.list.raw || kind == PayloadKind.hash.raw {
			return true
		}
		let type = cell.typeID.raw
		return (type == TypeID.seq.raw || type == TypeID.range.raw) && !cell.isTypeObject
	}

	/// Number of elements of a positional object that has them all.
	///
	/// Of an object with a part that is not computed yet this is the
	/// number of elements computed so far, and a reader that takes it for
	/// the number of all of them is wrong without knowing: such an object
	/// goes through `Runtime.refuseLazy`, `forceWhole`, `wholeElements`
	/// or `firstElements` first, or the reader asks ``reifiedCount(_:)``.
	/// A debug build ends the process here when the configuration says so
	/// (``HeapConfiguration/trapsPrefixReads``).
	@inlinable @inline(__always)
	public func listCount(_ list: ObjRef) -> Int {
		#if DEBUG
		if configuration.trapsPrefixReads {
			checkWholeList(list)
		}
		#endif
		if isGuardedList(list) {
			return Int(field(list, ExtendedListLayout.count).intValue)
		}
		return Int(field(list, ListLayout.count).intValue)
	}

	/// Number of elements of a positional object that are computed: all of
	/// them, or the ones in front of a part that is still to come. For a
	/// reader that knows of that part.
	@inlinable @inline(__always)
	public func reifiedCount(_ list: ObjRef) -> Int {
		if isGuardedList(list) {
			return Int(field(list, ExtendedListLayout.count).intValue)
		}
		return Int(field(list, ListLayout.count).intValue)
	}

	/// Tells whether an object is a positional one that keeps its number
	/// of elements away from the instruction loop (``ListFlags/guarded``).
	/// The flag is looked at only in a positional object: other objects
	/// use the same bits of their header for something else.
	@inlinable @inline(__always)
	public func isGuardedList(_ object: ObjRef) -> Bool {
		let cell = header(of: object)
		return cell.aux & ListFlags.guarded.rawValue != 0 && cell.payloadKind.raw == PayloadKind.list.raw
	}

	/// Tells whether a value is an array whose elements have no
	/// containers (``ListFlags/packed``). A container reference is not.
	@inlinable @inline(__always)
	public func isPacked(_ value: Value) -> Bool {
		isList(value) && header(of: value.ref).aux & ListFlags.packed.rawValue != 0
	}

	/// Tells whether a value is an array with a fixed shape
	/// (``ListFlags/shaped``). A container reference is not.
	@inlinable @inline(__always)
	public func isShaped(_ value: Value) -> Bool {
		isList(value) && header(of: value.ref).aux & ListFlags.shaped.rawValue != 0
	}

	// Ends the process when a positional object has a part that is not
	// computed yet: see `listCount`.
	@usableFromInline @inline(never)
	func checkWholeList(_ list: ObjRef) {
		let cell = header(of: list)
		guard cell.payloadKind.raw == PayloadKind.list.raw, cell.fieldCount > UInt32(ListLayout.pending) else {
			return
		}
		if field(list, ListLayout.pending).isObject {
			fatalError(
				"listCount of a positional object (type \(cell.typeID.raw), \(field(list, ListLayout.count).intValue) elements computed) "
					+ "whose other elements are still to come: the reader has to ask Runtime.refuseLazy, forceWhole, wholeElements "
					+ "or firstElements first, or Heap.reifiedCount"
			)
		}
	}

	/// The slot of an element as it is stored: a value, or a container.
	///
	/// - Parameters:
	///   - object: Any object.
	///   - index: The position.
	/// - Returns: The slot, or ``Value/absent`` when the object is not
	///   positional, the index is outside it, or the element of an array
	///   was never assigned.
	///
	/// An element of an array whose elements have no containers comes as
	/// its value: storing into it does not reach the array. A debug build
	/// ends the process for such an array when the configuration says so
	/// (``HeapConfiguration/trapsPackedReads``); a reader that only reads
	/// asks ``elementValue(_:_:)``.
	@inlinable @inline(__always)
	public func listSlot(_ object: ObjRef, _ index: Int64) -> Value {
		let cell = header(of: object)
		if cell.payloadKind.raw != PayloadKind.list.raw {
			return .absent
		}
		if cell.aux & ListFlags.guarded.rawValue != 0 {
			#if DEBUG
			if configuration.trapsPackedReads {
				Heap.checkPackedRead(cell)
			}
			#endif
			return Heap.guardedSlot(in: base, object, index)
		}
		// One unsigned comparison rejects a negative index too.
		if UInt64(bitPattern: index) >= UInt64(bitPattern: field(object, ListLayout.count).intValue) {
			return .absent
		}
		return field(field(object, ListLayout.storage).ref, Int(index))
	}

	/// What ``listSlot(_:_:)`` gives, for a reader that never stores into
	/// what it is given: an element without a container is its value.
	@inlinable @inline(__always)
	public func elementValue(_ object: ObjRef, _ index: Int64) -> Value {
		let cell = header(of: object)
		if cell.payloadKind.raw != PayloadKind.list.raw {
			return .absent
		}
		if cell.aux & ListFlags.guarded.rawValue != 0 {
			return Heap.guardedSlot(in: base, object, index)
		}
		if UInt64(bitPattern: index) >= UInt64(bitPattern: field(object, ListLayout.count).intValue) {
			return .absent
		}
		return field(field(object, ListLayout.storage).ref, Int(index))
	}

	/// The slot of an element the way the instruction loop reads it: only
	/// of an object that keeps its number of elements in
	/// ``ListLayout/count``. Every other object gives ``Value/absent``,
	/// which sends the instruction the long way; the test that does so is
	/// the one against the number of elements, so the loop pays nothing
	/// for the objects it does not serve.
	@inlinable @inline(__always)
	public func plainSlot(_ object: ObjRef, _ index: Int64) -> Value {
		if header(of: object).payloadKind.raw != PayloadKind.list.raw {
			return .absent
		}
		// One unsigned comparison rejects a negative index too.
		if UInt64(bitPattern: index) >= UInt64(bitPattern: field(object, ListLayout.count).intValue) {
			return .absent
		}
		return field(field(object, ListLayout.storage).ref, Int(index))
	}

	/// The slot of an element of an object with ``ListFlags/guarded``: the
	/// field of the storage cell, or the number that lies in its bytes.
	///
	/// - Parameters:
	///   - object: A positional object with the flag.
	///   - index: The position.
	/// - Returns: The slot or the number; ``Value/absent`` outside of the
	///   elements.
	@inlinable @inline(__always)
	public func guardedSlot(_ object: ObjRef, _ index: Int64) -> Value {
		Heap.guardedSlot(in: base, object, index)
	}

	// The work of `guardedSlot`, out of line and on the memory of the heap
	// alone. A method of the heap that is not inlined is handed a copy of
	// the whole heap structure by every caller that holds the heap inside
	// a runtime; this one is called from the inlined readers of lists,
	// and so from everywhere, and takes only the address the objects lie
	// at. Nothing here checks the reference, also in a debug build.
	@usableFromInline @inline(never)
	static func guardedSlot(in memory: UnsafeMutableRawPointer, _ object: ObjRef, _ index: Int64) -> Value {
		let fields = memory + ((Int(object.index) &+ 1) &<< 4)
		let count = fields.load(fromByteOffset: ExtendedListLayout.count &<< 4, as: Value.self).intValue
		if UInt64(bitPattern: index) >= UInt64(bitPattern: count) {
			return .absent
		}
		let storage = Int(fields.load(fromByteOffset: ListLayout.storage &<< 4, as: Value.self).ref.index)
		let position = Int(index) &+ Int(fields.load(fromByteOffset: ExtendedListLayout.start &<< 4, as: Value.self).intValue)
		let cell = memory.load(fromByteOffset: storage &<< 4, as: ObjectHeader.self)
		if cell.fieldCount != 0 {
			return memory.load(fromByteOffset: (storage &+ 1 &+ position) &<< 4, as: Value.self)
		}
		// A cell of bytes: its header says what one element is. The
		// bytes follow the header at once, as the cell has no fields.
		let bytes = UnsafeRawPointer(memory + ((storage &+ 1) &<< 4))
		switch cell.aux {
		case UInt16(ParameterInfo.Native.int.rawValue):
			return .int(bytes.load(fromByteOffset: position &<< 3, as: Int64.self))
		case UInt16(ParameterInfo.Native.num.rawValue):
			return .num(bytes.load(fromByteOffset: position &<< 3, as: Double.self))
		case UInt16(ParameterInfo.Native.int8.rawValue):
			return .int(Int64(bytes.load(fromByteOffset: position, as: Int8.self)))
		case UInt16(ParameterInfo.Native.uint8.rawValue):
			return .int(Int64(bytes.load(fromByteOffset: position, as: UInt8.self)))
		case UInt16(ParameterInfo.Native.int16.rawValue):
			return .int(Int64(bytes.load(fromByteOffset: position &<< 1, as: Int16.self)))
		case UInt16(ParameterInfo.Native.uint16.rawValue):
			return .int(Int64(bytes.load(fromByteOffset: position &<< 1, as: UInt16.self)))
		case UInt16(ParameterInfo.Native.int32.rawValue):
			return .int(Int64(bytes.load(fromByteOffset: position &<< 2, as: Int32.self)))
		case UInt16(ParameterInfo.Native.uint32.rawValue):
			return .int(Int64(bytes.load(fromByteOffset: position &<< 2, as: UInt32.self)))
		case UInt16(ParameterInfo.Native.num32.rawValue):
			return .num(Double(bytes.load(fromByteOffset: position &<< 2, as: Float.self)))
		default:
			return .absent
		}
	}

	// Ends the process when an element of an array whose elements have no
	// containers is read through `listSlot`: see there.
	@usableFromInline @inline(never)
	static func checkPackedRead(_ cell: ObjectHeader) {
		if cell.aux & ListFlags.packed.rawValue != 0 {
			fatalError(
				"listSlot of an array whose elements have no containers (type \(cell.typeID.raw)): a reader that only reads has to ask "
					+ "Heap.elementValue, one that hands the element out to be stored into Runtime.elementSlot"
			)
		}
	}
}

extension Runtime {
	// MARK: Building

	/// Makes a positional object without elements.
	///
	/// - Parameters:
	///   - type: `List`, `Array`, `Slip` or a type derived from one of
	///     them; the type decides whether the object is an array or a slip.
	///   - capacity: Number of elements to make room for.
	/// - Returns: The object; not rooted.
	public mutating func makeEmptyList(type: TypeID = .list, capacity: Int = 0) -> Value {
		var flags: ListFlags = []
		if types.isSubtype(type, of: .array) {
			flags.insert(.array)
		}
		if types.isSubtype(type, of: .slip) {
			flags.insert(.slip)
		}
		var fieldCount = ListLayout.fieldCount
		if type != .list && type != .array && type != .slip {
			// An object of a class has room for the attributes behind
			// the fields of the list.
			fieldCount = instanceFieldCount(of: type, atLeast: fieldCount)
		}
		let list = heap.allocate(type: type, fieldCount: fieldCount, payloadKind: .list, aux: flags.rawValue)
		heap.setField(list, ListLayout.count, .int(0))
		if capacity > 0 {
			let scope = heap.openScope()
			heap.protect(.object(list))
			let storage = heap.allocate(type: .storage, fieldCount: capacity)
			heap.setField(list, ListLayout.storage, .object(storage))
			heap.closeScope(scope)
		}
		return .object(list)
	}

	// Makes room for at least `needed` elements. The object is rooted by
	// the caller; growing allocates.
	mutating func reserveList(_ list: ObjRef, _ needed: Int) {
		if heap.aux(of: list) & ListFlags.guarded.rawValue != 0 {
			Runtime.slotWriteRefused("reserveList")
		}
		let storage = heap.field(list, ListLayout.storage)
		let capacity = storage.isObject ? Int(heap.header(of: storage.ref).fieldCount) : 0
		if needed <= capacity {
			return
		}
		// The old storage stays alive through the list while the new one is
		// made; objects do not move, so it can be read afterwards.
		let grown = heap.allocate(type: .storage, fieldCount: max(needed, capacity * 2, 4))
		if storage.isObject {
			let count = heap.reifiedCount(list)
			var index = 0
			while index < count {
				heap.setField(grown, index, heap.field(storage.ref, index))
				index += 1
			}
		}
		heap.setField(list, ListLayout.storage, .object(grown))
	}

	/// Appends a slot to a positional object, as it is: a container stays
	/// a container. This is how native code builds a list, and how the
	/// runtime fills an array with containers it has made.
	///
	/// - Parameters:
	///   - list: The object, in rooted memory.
	///   - element: The value or container to store.
	public mutating func listPush(_ list: Value, _ element: Value) {
		let object = list.ref
		// One test on the header: only positional objects come here, and
		// one that keeps its elements away from the loop has no slots to
		// push into.
		if heap.aux(of: object) & ListFlags.guarded.rawValue != 0 {
			Runtime.slotWriteRefused("listPush")
		}
		// Behind the elements there are: a part still to come stays behind
		// what is pushed.
		let count = Int(heap.field(object, ListLayout.count).intValue)
		let storage = heap.field(object, ListLayout.storage)
		if !storage.isObject || count == Int(heap.header(of: storage.ref).fieldCount) {
			let scope = heap.openScope()
			heap.protect(element)
			reserveList(object, count + 1)
			heap.closeScope(scope)
		}
		heap.setField(heap.field(object, ListLayout.storage).ref, count, element)
		heap.setField(object, ListLayout.count, .int(Int64(count + 1)))
	}

	/// Makes a positional object from values held in Swift memory.
	///
	/// - Parameters:
	///   - elements: The slots, stored as they are.
	///   - type: The type of the object.
	/// - Returns: The object; not rooted.
	public mutating func makeList(_ elements: [Value], type: TypeID = .list) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		for element in elements {
			heap.protect(element)
		}
		let list = heap.keep(makeEmptyList(type: type, capacity: elements.count))
		for element in elements {
			listPush(list, element)
		}
		return list
	}

	/// Makes an `Array` without elements.
	///
	/// - Parameter descriptor: The descriptor of the element containers:
	///   their type constraint and default. Left out, elements are untyped.
	/// - Returns: The array; not rooted.
	@inline(never)
	public mutating func makeArray(descriptor: ObjRef = .null) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if !descriptor.isNull {
			heap.protect(.object(descriptor))
		}
		let array = makeEmptyList(type: .array)
		if !descriptor.isNull {
			heap.setField(array.ref, ListLayout.descriptor, .object(descriptor))
		}
		return array
	}

	// The descriptor the element containers of an array are made with.
	@inline(__always)
	func elementDescriptor(_ array: ObjRef) -> ObjRef {
		let own = heap.field(array, ListLayout.descriptor)
		return own.isObject ? own.ref : core.defaultDescriptor
	}

	/// Appends a value to an array, in a container of its own.
	///
	/// - Parameters:
	///   - array: The array, in rooted memory.
	///   - value: The value; a container is replaced by its content.
	/// - Throws: ``Raise`` when the value fails the type constraint of the
	///   array's elements.
	public mutating func arrayPush(_ array: Value, _ value: Value) throws(Raise) {
		if heap.isShaped(array) {
			throw fixedDimensionRefused("push")
		}
		if heap.isPacked(array) {
			try packedPush(array.ref, value)
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(value)
		let container = heap.keep(makeScalar(descriptor: elementDescriptor(array.ref)))
		try assign(value, to: container)
		listPush(array, container)
	}

	// MARK: Reading

	/// The value of an element, without its container.
	///
	/// - Parameters:
	///   - list: A positional object.
	///   - index: A position below the count.
	/// - Returns: The value. An element of an array that was never
	///   assigned reads as the default of the array's elements.
	public func listValue(_ list: ObjRef, _ index: Int) -> Value {
		let slot = heap.elementValue(list, Int64(index))
		if slot.isAbsent {
			return heap.field(elementDescriptor(list), DescriptorLayout.defaultValue)
		}
		return heap.decont(slot)
	}

	// What a place of a positional object that nothing was stored in gives
	// a reader that takes the values out of it (an assignment, a `Slip`,
	// a collecting parameter, an iterator): for an array the default of
	// its elements, for anything else `other`.
	func holeValue(of list: ObjRef, otherwise other: Value) -> Value {
		heap.isArray(.object(list)) ? heap.field(elementDescriptor(list), DescriptorLayout.defaultValue) : other
	}

	// Where the index of a subscript points.
	struct ElementPlace {
		// The position; below zero when there can be no such element.
		var position: Int64
		// Whether code given as the index worked the position out.
		var isComputed: Bool

		// How many times in a row code given as an index may give code.
		static let nestedCodeLimit = 16
	}

	// The place the index of `target[index]` stands for. Code as the index
	// (`*-1`, a block, a routine) is called with the number of elements of
	// the target, once for every positional parameter it has, and what it
	// gives is the index. Nothing here is on the short path of the
	// subscript instruction, which decides a small `Int` on its own.
	//
	// Both operands lie in rooted memory. The code may run for long and
	// collect; nothing of the target is held across the call.
	@inline(never)
	mutating func elementPlace(_ index: Value, in target: Value) throws(Raise) -> ElementPlace {
		var place = heap.decont(index)
		guard place.isObject && (heap.isInvocable(place) || heap.isDispatcher(place)) else {
			let position = try elementPosition(place)
			return ElementPlace(position: position, isComputed: false)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let count = Value.int(try codeIndexCount(of: target))
		// Code may give code again. The bound keeps code that gives itself
		// from going on for ever: what is left then is no number, and the
		// conversion below says so.
		var turns = 0
		while turns < ElementPlace.nestedCodeLimit && place.isObject && (heap.isInvocable(place) || heap.isDispatcher(place)) {
			var wanted = 1
			if !heap.isDispatcher(place) {
				let code = heap.code(of: place.ref)
				wanted = heap.parameterCount(of: code)
				if wanted == 0 && heap.parameters(of: code).contains(where: { $0.kind == .slurpyPositional || $0.kind == .capture }) {
					wanted = 1
				}
			}
			let answer = try call(place, [Value](repeating: count, count: wanted))
			place = heap.keep(heap.decont(answer))
			turns += 1
		}
		let position = try elementPosition(place)
		return ElementPlace(position: position, isComputed: true)
	}

	// The number of elements code given as an index is called with. A
	// variable that holds nothing yet has no element: `[*-0]` on it is the
	// first one of the array the assignment makes. Every place that calls
	// such code asks here. The target lies in rooted memory.
	mutating func codeIndexCount(of target: Value) throws(Raise) -> Int64 {
		let held = heap.decont(target)
		if target.isContainer && !heap.isDefined(held) && held != nilValue {
			return 0
		}
		if classSupport.subscriptMethodCount != 0, let count = try elementCountThroughMethod(held) {
			// An object whose class answers the subscript itself says
			// how many elements it has.
			return count
		}
		return try positionCount(of: target)
	}

	// The number of elements of what is subscripted: that of a
	// positional object, a `Seq` (produced to its end), a `Range`, the
	// keys of a hash, the groups of a match; anything else is a list of
	// itself. The target lies in rooted memory.
	mutating func positionCount(of target: Value) throws(Raise) -> Int64 {
		let object = heap.decont(target)
		if isSeq(object) {
			// Counted for an index, which leaves the values where they are.
			try keepSeq(object)
			let list = try reify(object)
			return Int64(heap.listCount(list.ref))
		}
		if isRange(object) && !isIntegerRange(object.ref) {
			let count = heap.plainInt(try rangeCount(object))
			guard count.isInt else {
				throw raise(.internalError, "A range of more than 2**63 elements cannot be indexed")
			}
			return count.intValue
		}
		if isRange(object) {
			guard let last = rangeLast(object.ref) else {
				throw raise(
					ExceptionName("X::Cannot::Lazy"),
					"Cannot .elems a lazy list",
					fields: [FaultField("action", .string(".elems"))]
				)
			}
			let first = rangeFirst(object.ref)
			return last < first ? 0 : last - first + 1
		}
		if heap.isList(object) {
			try refuseLazy(object, ".elems")
			return Int64(heap.listCount(object.ref))
		}
		if heap.isHash(object) {
			return Int64(heap.hashCount(object.ref))
		}
		if isMatch(object) {
			let captures = matchPositionalCaptures(of: object)
			return captures.isObject ? Int64(heap.listCount(captures.ref)) : 0
		}
		return 1
	}

	// The failure of a subscript whose index points at no element: of
	// class `X::OutOfRange`, thrown so that the program gets it as a
	// `Failure`, the result of the subscript. A value that is not
	// positional is a list of itself and has the one position.
	@inline(never)
	mutating func indexOutOfRange(_ place: ElementPlace, ofItem: Bool) -> Raise {
		let what = place.isComputed ? "Effective index" : "Index"
		let range = ofItem ? "0..0" : "0..^Inf"
		return asFailure(
			raise(
				.outOfRange,
				"\(what) out of range. Is: \(place.position), should be in \(range)",
				fields: [
					FaultField("what", .string(what)),
					FaultField("got", .integer(Int(place.position))),
					FaultField("range", .string(range)),
				]
			)
		)
	}

	// The position an index value stands for: an `Int` as it is, any other
	// number cut off towards zero, anything else through its numeric value.
	// A position below zero is for the caller to refuse.
	mutating func elementPosition(_ index: Value) throws(Raise) -> Int64 {
		var number = heap.decont(index)
		if !number.isInt {
			if CoreOperators.asksForReal(self, number) {
				number = try ownInt(of: number)
			}
			if !number.isInt {
				// An `Int` object that fits the small form is one a role
				// was mixed into.
				number = heap.plainInt(try numify(number))
			}
		}
		let position: Int64
		if number.isInt {
			position = number.intValue
		} else if heap.isBigInt(number) {
			throw cannotUnbox(number)
		} else {
			let value = number.isNum ? number.numValue : double(ofNumber: number)
			guard let whole = Int64(exactly: value.rounded(.towardZero)) else {
				throw cannotConvertToInt(value)
			}
			position = whole
		}
		return position
	}

	// The index an instance of a class of the program stands for: what
	// its method `Int` gives, or the instance itself when it has none.
	// Not rooted.
	@inline(never)
	mutating func ownInt(of value: Value) throws(Raise) -> Value {
		let name = symbols.intern("Int")
		guard findMethod(name, on: value).isPresent else {
			return value
		}
		return heap.decont(try callMethod(name, on: value))
	}

	// MARK: Elements that do not exist yet

	// The descriptor the element a vivifying container stands for will
	// have: that of the elements of its owner, or the default one when the
	// owner is a container that has nothing to hold elements yet.
	@inline(__always)
	func vivifierDescriptor(_ container: ObjRef) -> ObjRef {
		let owner = heap.field(container, VivifierLayout.array)
		if heap.isList(owner) {
			return elementDescriptor(owner.ref)
		}
		if heap.isHash(owner) {
			return hashElementDescriptor(owner.ref)
		}
		return core.defaultDescriptor
	}

	// The container that stands for an element that does not exist: the
	// element at `place`, an `Int` index or a `Str` key, of `owner`, an
	// array, a hash, or a container with undefined content. It reads as the
	// default of the owner's elements. Both values are protected here.
	mutating func makeVivifier(owner: Value, place: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(owner)
		heap.protect(place)
		let container = heap.allocate(type: .scalar, fieldCount: VivifierLayout.fieldCount)
		heap.setField(container, ScalarLayout.descriptor, .object(core.vivifyDescriptor))
		heap.setField(container, VivifierLayout.array, owner)
		heap.setField(container, VivifierLayout.index, place)
		let initial = heap.field(vivifierDescriptor(container), DescriptorLayout.defaultValue)
		heap.setField(container, ScalarLayout.value, initial)
		return .container(container)
	}

	// The container that stands for element `index` of an array that has no
	// such element.
	mutating func makeVivifier(_ array: ObjRef, _ index: Int) -> Value {
		makeVivifier(owner: .object(array), place: .int(Int64(index)))
	}

	// The container that stands for the element under a key. `original` is
	// the value the program used as the key; when it is a plain string, it
	// is the key object, and no new one is made.
	mutating func makeVivifier(owner: Value, key: String, from original: Value) -> Value {
		let given = heap.decont(original)
		// A hash that keeps its keys as objects stores an element under
		// the identity of its key, never under the key itself.
		let holder = heap.decont(owner)
		let keepsObjects = holder.isObject && heap.isHash(holder) && isObjectHash(holder.ref)
		if !keepsObjects && heap.isStr(given) && heap.typeID(of: given) == .str {
			return makeVivifier(owner: owner, place: given)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(owner)
		let place = heap.keep(heap.makeStr(key))
		return makeVivifier(owner: owner, place: place)
	}

	// Makes a container that stood for a missing element the element: it
	// takes the element descriptor of its owner and its place in the owner.
	// An owner that is a container with nothing in it first gets an array
	// or a hash to hold the element. Called by the first assignment to the
	// container; `value`, what is about to be assigned, has to survive the
	// allocations made here. A failure leaves everything as it was.
	// Returns true when the container has its new content already and the
	// caller must not store `value` into it.
	mutating func attachVivifier(_ container: ObjRef, keeping value: Value) throws(Raise) -> Bool {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.container(container))
		heap.protect(value)
		if isSubscriptProxy(container) {
			// The element of an object whose class stores through a
			// method: the class is told, and the container stays what it
			// is for the next assignment. It reads as what the method
			// answered, which need not be what was assigned: a set
			// answers whether the element is in it now.
			let answer = try storeThroughProxy(container, value)
			heap.setField(container, ScalarLayout.value, heap.decont(answer))
			return true
		}
		let place = heap.field(container, VivifierLayout.index)
		var owner = heap.field(container, VivifierLayout.array)
		// The container may be all that holds its owner (an element of an
		// array nobody named), and it lets go of it below.
		heap.protect(owner)
		heap.protect(place)
		if owner.isContainer {
			var content = heap.decont(owner)
			if !heap.isDefined(content) {
				// Of the type the container is held to, when that is an
				// array or a hash with typed elements.
				content = heap.keep(vivifiedContent(for: owner, positional: place.isInt))
				try assign(content, to: owner)
			}
			// What the container holds stays alive through the container.
			owner = content
		}
		if place.isInt {
			if heap.isPacked(owner) {
				// The element of an array whose elements have no
				// containers: the value goes into the array, and the
				// container stays what it is for the next assignment. It
				// reads as what the array took.
				let stored = try packedStore(value, into: owner.ref, at: Int(place.intValue))
				heap.setField(container, ScalarLayout.value, stored)
				return true
			}
			guard heap.isArray(owner) else {
				if isWritableBuffer(owner) {
					// The element of a buffer in a slice that is assigned
					// to: the byte goes into the buffer, and the container
					// stays what it is.
					try storeBufferElement(value, into: owner.ref, at: Int(place.intValue), through: container)
					return true
				}
				throw raise(.adHoc, "Cannot create an element of \(typeName(of: owner)) by assigning to it")
			}
			let array = owner.ref
			let index = Int(place.intValue)
			if heap.aux(of: array) & ListFlags.shaped.rawValue != 0 {
				// A leaf of an array with a fixed shape: the cell has a
				// place for it, and the array does not grow.
				let leaves = heap.listCount(array)
				guard index >= 0, index < leaves else {
					throw dimensionOutOfRange(Int64(index), dimension: 1, size: leaves)
				}
				heap.setField(container, ScalarLayout.descriptor, .object(elementDescriptor(array)))
				heap.setField(container, VivifierLayout.array, .absent)
				heap.setField(container, VivifierLayout.index, .absent)
				heap.setField(heap.field(array, ListLayout.storage).ref, index, .container(container))
				return false
			}
			heap.setField(container, ScalarLayout.descriptor, .object(elementDescriptor(array)))
			heap.setField(container, VivifierLayout.array, .absent)
			heap.setField(container, VivifierLayout.index, .absent)
			reserveList(array, index + 1)
			heap.setField(heap.field(array, ListLayout.storage).ref, index, .container(container))
			if index >= heap.reifiedCount(array) {
				heap.setField(array, ListLayout.count, .int(Int64(index + 1)))
			}
			return false
		}
		guard heap.isHash(owner) else {
			throw noAssociativeIndexing(owner)
		}
		let hash = owner.ref
		let key = heap.string(of: place)
		heap.setField(container, ScalarLayout.descriptor, .object(hashElementDescriptor(hash)))
		heap.setField(container, VivifierLayout.array, .absent)
		heap.setField(container, VivifierLayout.index, .absent)
		let code = key.hashValue
		let entry = hashLocate(hash, key, code)
		if entry >= 0 {
			// The key was stored by other means in the meantime; this
			// container takes its place.
			heap.setField(heap.field(hash, HashLayout.entries).ref, entry * HashLayout.entryStride + 1, .container(container))
		} else {
			hashInsert(hash, keyValue: place, code: code, slot: .container(container))
		}
		return false
	}

	// MARK: Assignment

	// The elements an assignment takes from its right side, as a list of
	// plain values made before anything is stored: `($a, $b) = ($b, $a)`
	// and `@a = @a[1], @a[0]` read everything first.
	//
	// A positional value outside of a container gives its elements; any
	// other value is the one element. Elements keep their own structure: a
	// list inside the list stays a list.
	mutating func snapshotElements(of source: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(source)
		if !heap.isList(source) {
			let single = heap.keep(makeEmptyList(type: .list, capacity: 1))
			listPush(single, heap.decont(source))
			return single
		}
		let count = heap.listCount(source.ref)
		let values = heap.keep(makeEmptyList(type: .list, capacity: count))
		var index = 0
		while index < count {
			// A missing element of an array is the default of that
			// array's elements; of a list it is `Nil`, which the
			// assignment turns into the default of its target.
			let slot = heap.elementValue(source.ref, Int64(index))
			listPush(values, slot.isAbsent ? holeValue(of: source.ref, otherwise: nilValue) : heap.decont(slot))
			index += 1
		}
		return values
	}

	// `@a = …`: the array gets new containers, one per element of the right
	// side. The array is changed only once every element has been accepted.
	mutating func arrayStore(_ array: ObjRef, from source: Value) throws(Raise) {
		if heap.aux(of: array) & (ListFlags.packed.rawValue | ListFlags.shaped.rawValue) != 0 {
			if heap.aux(of: array) & ListFlags.shaped.rawValue != 0 {
				try shapedStore(array, from: source)
			} else {
				try packedAssign(array, from: source)
			}
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(array))
		heap.protect(source)
		if !source.isContainer && isLazySource(source) {
			// Values that are produced on demand and may have no end are
			// taken when the array is asked for them.
			if source.isObject && source.ref == array {
				return
			}
			if heap.isList(source) {
				// What stands in front of the first lazy part of a list
				// written with parts is computed by the assignment.
				try reifyUntilLazyPart(source)
			}
			// The array is the reader of a sequence.
			try claimSeq(source)
			try setPending(array, from: source)
			heap.setAux(of: array, to: heap.aux(of: array) & ~AttributeMark.unassigned)
			return
		}
		// What is produced on demand is produced now, all of it. A hash
		// outside of a container gives its pairs.
		let whole: Value
		if !source.isContainer && heap.isHash(source) && heap.isDefined(source) {
			whole = heap.keep(hashPairs(source.ref))
		} else {
			whole = heap.keep(try reify(source))
		}
		let values = heap.keep(snapshotElements(of: whole))
		let count = heap.listCount(values.ref)
		let fresh = heap.keep(makeEmptyList(type: .list, capacity: count))
		var index = 0
		while index < count {
			// The container is in `fresh`, and so rooted, before the
			// assignment, which can allocate for its message.
			listPush(fresh, makeScalar(descriptor: elementDescriptor(array)))
			try assign(heap.listSlot(values.ref, Int64(index)), to: heap.listSlot(fresh.ref, Int64(index)))
			index += 1
		}
		heap.setField(array, ListLayout.storage, heap.field(fresh.ref, ListLayout.storage))
		heap.setField(array, ListLayout.count, .int(Int64(count)))
		heap.setField(array, ListLayout.pending, .absent)
		// The array of an attribute has been given a value.
		heap.setAux(of: array, to: heap.aux(of: array) & ~AttributeMark.unassigned)
	}

	// `(…) = …`: the targets take the elements of the right side in order.
	// A container takes one, or `Nil` when none is left; an array or a hash
	// takes all that are left. A list among the targets (the elements of a
	// slice nested in a slice, `($a, ($b, $c))`) hands its own targets on:
	// they take the next values like any other, and the shape is that of
	// the targets only.
	mutating func listAssign(_ targets: ObjRef, from source: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(targets))
		var targets = targets
		if holdsListOfTargets(targets) {
			let flat = heap.keep(makeEmptyList(type: .list, capacity: heap.listCount(targets)))
			appendTargets(of: targets, to: flat, depth: 0)
			targets = flat.ref
		}
		var source = source
		if source.isContainer {
			// The right side is one thing, and when that is a variable
			// holding a list, a sequence or a range, the targets take its
			// elements; a list written with a comma keeps such a variable
			// as one element.
			let content = heap.decont(source)
			if heap.isDefined(content) && (heap.isList(content) || isSeq(content) || isRange(content)) {
				source = content
			}
		}
		heap.protect(source)
		var whole = Value.absent
		// What gives the values that are left to the first array among
		// the targets, when the right side is not read to its end.
		var remainder = Value.absent
		if !source.isContainer, isLazySource(source), let needed = singleTakerCount(of: targets, fedBy: source) {
			// Values without a known end cannot be read to their end, and
			// do not have to be: every target in front takes one value,
			// and an array behind them takes the rest when it is asked.
			// The targets are the reader of a sequence.
			try claimSeq(source)
			let iterator = heap.keep(try makeValueIterator(over: source))
			if iterator.isObject && heap.typeID(of: iterator) == .forIterator {
				whole = heap.keep(makeEmptyList(type: .list, capacity: needed))
				var taken = 0
				var ended = false
				while taken < needed {
					let value = try forIteratorNext(iterator)
					if value.isAbsent {
						ended = true
						break
					}
					listPush(whole, value)
					taken += 1
				}
				if !ended && needed < heap.listCount(targets) {
					remainder = iterator
				}
			}
		}
		if whole.isAbsent {
			whole = heap.keep(try reify(source))
		}
		let values = heap.keep(snapshotElements(of: whole))
		let available = heap.listCount(values.ref)
		var cursor = 0
		var index = 0
		while index < heap.listCount(targets) {
			let target = heap.listSlot(targets, Int64(index))
			if target.isContainer {
				var value = cursor < available ? heap.listSlot(values.ref, Int64(cursor)) : nilValue
				if cursor >= available, let element = packedReferenceTarget(target.ref) {
					// No value left for an element of an array of a native
					// type: it gets what it reads as before anything is
					// stored, zero or the empty string. `Nil` written out
					// is refused like any value of another type.
					value = packedDefault(element.array)
				}
				cursor += 1
				try assign(value, to: target)
			} else if heap.isArray(target) && remainder.isObject && !heap.isGuardedList(target.ref) {
				// The array becomes one without elements whose values are
				// those the right side has not given yet. The iterator is
				// reachable from the array before anything else allocates.
				heap.setField(target.ref, ListLayout.pending, remainder)
				heap.setField(target.ref, ListLayout.storage, .absent)
				heap.setField(target.ref, ListLayout.count, .int(0))
				heap.setAux(of: target.ref, to: heap.aux(of: target.ref) & ~AttributeMark.unassigned)
				remainder = .absent
				cursor = available
			} else if heap.isArray(target) {
				let rest = heap.keep(makeEmptyList(type: .list, capacity: max(available - cursor, 0)))
				while cursor < available {
					listPush(rest, heap.listSlot(values.ref, Int64(cursor)))
					cursor += 1
				}
				try arrayStore(target.ref, from: rest)
			} else if heap.isHash(target) && heap.isDefined(target) {
				if isImmutableMap(target.ref) {
					throw immutableMapAssignment(target)
				}
				// A hash takes all that are left too, by the rule of an
				// assignment to a hash.
				let rest = heap.keep(makeEmptyList(type: .list, capacity: max(available - cursor, 0)))
				while cursor < available {
					listPush(rest, heap.listSlot(values.ref, Int64(cursor)))
					cursor += 1
				}
				try hashAssign(target.ref, from: rest)
			} else if target.isObject && target.ref == core.whateverInstance {
				// `*` among the targets skips a value: `($a, *, $b) = …`.
				cursor += 1
			} else {
				let shown = describeForMessage(target)
				throw fail(.readOnlyAssignment, "Cannot modify an immutable \(shown)")
			}
			index += 1
		}
	}

	// Whether a target of a list assignment is a list of targets itself: a
	// whole `List` outside of a container. An array takes values, and so
	// does everything else. In line, like the walk below: every list
	// assignment comes past both, and a container, which nearly every
	// target is, is settled by its tag.
	@inline(__always)
	func isListOfTargets(_ target: Value) -> Bool {
		!target.isContainer && heap.isList(target) && !heap.isArray(target) && heap.isDefined(target) && !isLazyList(target)
			&& heap.typeID(of: target) == .list
	}

	// Whether any target of a list assignment is a list of targets.
	@inline(__always)
	func holdsListOfTargets(_ targets: ObjRef) -> Bool {
		let count = heap.reifiedCount(targets)
		var index = 0
		while index < count {
			if isListOfTargets(heap.listSlot(targets, Int64(index))) {
				return true
			}
			index += 1
		}
		return false
	}

	// Appends the targets of a list assignment to `flat`, those of a list
	// among them in its place. Both lists lie in rooted memory. The bound
	// on the depth keeps a list that holds itself from going on for ever:
	// what lies deeper stays one target, which the assignment refuses.
	mutating func appendTargets(of targets: ObjRef, to flat: Value, depth: Int) {
		var index = 0
		while index < heap.reifiedCount(targets) {
			let target = heap.listSlot(targets, Int64(index))
			index += 1
			if depth < 64 && isListOfTargets(target) {
				appendTargets(of: target.ref, to: flat, depth: depth + 1)
			} else {
				// A place nothing was ever stored in cannot be a target;
				// `Nil` stands for it and is refused as one.
				listPush(flat, target.isAbsent ? nilValue : target)
			}
		}
	}

	// The number of targets in front of a list assignment that take one
	// value each (a container, or `*`, which skips one), when the values
	// of a lazy right side can be handed out without reading it to its
	// end: every target is such a one, or the first that is not is an
	// array, which takes the rest when it is asked. Nil when the first
	// other target is anything else (a hash needs every value), or is
	// the array the values come from, which cannot be emptied and read
	// at once.
	func singleTakerCount(of targets: ObjRef, fedBy source: Value) -> Int? {
		let count = heap.listCount(targets)
		var index = 0
		while index < count {
			let target = heap.listSlot(targets, Int64(index))
			if !target.isContainer && !(target.isObject && target.ref == core.whateverInstance) {
				guard heap.isArray(target), !comesFrom(source, target.ref) else {
					return nil
				}
				return index
			}
			index += 1
		}
		return count
	}

	// Whether a lazy source is a positional object, or takes its pending
	// values, however many lists away, from it.
	func comesFrom(_ source: Value, _ list: ObjRef) -> Bool {
		var current = source
		var depth = 0
		while current.isObject && depth < 64 {
			if current.ref == list {
				return true
			}
			guard isLazyList(current) else {
				return false
			}
			current = heap.field(heap.field(current.ref, ListLayout.pending).ref, ForIteratorLayout.source)
			depth += 1
		}
		return depth >= 64
	}

	/// Installs the routines of positional objects. Called once, when the
	/// runtime is created. See ``CoreLists`` for the pattern.
	mutating func installCoreLists() {
		registerRoutine("infix:<,>", CoreLists.makeList)
		registerRoutine("postcircumfix:<[ ]>", CoreLists.postcircumfixIndex)
		intrinsics.arrayLiteral = natives.register(name: "array-literal", CoreLists.arrayLiteral)
		intrinsics.variableList = natives.register(name: "variable-list", CoreLists.variableList)
	}
}
