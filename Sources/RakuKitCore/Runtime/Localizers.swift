// Localized variables: what `temp` and `let` note about a variable or an
// element, and how it is put back when the scope is left.
//
// A scope that localizes anything keeps a list in a register of its frame
// (`CoreIntrinsics.restoreList`), which its code clears when the scope is
// entered. Every `temp` and `let` that runs adds an entry: what was
// localized and what it held. The code object names the register in a leave
// action of the kind `restore` (`CodeBuilder.addRestoreAction`), so the
// machine finds the list whichever way the scope is left, and puts back
// what it names, the entry made last first. That order makes two entries
// for one variable come out right without looking for the first: the value
// from before the first is stored last.
//
// Putting back runs no code of the program and cannot fail: a value goes
// straight into the container it came out of, which has held it before. So
// it needs no frame and no record of its own in an unwinding.
//
// An entry is one of four things:
//
// - a container and the value it held;
// - an array or a hash and a twin object that holds the elements it had.
//   The array goes on with copies of its elements in containers of their
//   own, so nothing done to it meanwhile reaches the old ones, and gets the
//   old ones back as they are: a container bound to an element before is
//   the element again;
// - a hash and a key it did not have: the key is removed;
// - an array and a position it had no element at: the element is removed,
//   and the array is as long as it was.
//
// An entry made by `let` is put back only when its scope has failed.

extension ExceptionName {
	/// `X::Localizer::NoContainer`.
	public static let localizerNoContainer = ExceptionName("X::Localizer::NoContainer")
}

// The slots of one entry of a restore list.
enum LocalizedLayout {
	// What the entry is, an `Int`: one of `LocalizedKind`, with
	// `LocalizedKind.untilSuccess` added for an entry of `let`.
	static let kind = 0
	// The container, the array or the hash.
	static let target = 1
	// The key, a `Str`, or the position, an `Int`; absent otherwise.
	static let place = 2
	// The value the container held; the twin of an array or a hash; the
	// number of elements an array had.
	static let saved = 3
	// Number of slots.
	static let stride = 4
}

enum LocalizedKind {
	static let scalar: Int64 = 0
	static let collection: Int64 = 1
	static let missingKey: Int64 = 2
	static let missingPosition: Int64 = 3
	// Added to the kind: the entry is put back only when the scope fails.
	static let untilSuccess: Int64 = 1 << 4
}

// What happens to an element that did not exist when it was localized.
// `temp` on a key a hash does not have always removes the key again.
enum LocalizerRules {
	// Whether `let` removes such a key too when its scope fails. When
	// false, the key stays, with the default of the hash's values.
	static let letRemovesMissingKey = true
	// Whether a position an array had no element at is treated like such
	// a key, by `temp` and, under the rule above, by `let`. When false,
	// the element stays, with the default of the array's elements.
	static let removesMissingPosition = true
}

/// The native functions `temp` and `let` compile to.
enum CoreLocalizers {
	static func restoreList(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "restore-list", &runtime)
		if runtime.isRestoreList(arguments[0]) {
			return arguments[0]
		}
		return runtime.makeEmptyList(type: .list, capacity: LocalizedLayout.stride * 2)
	}

	static func localize(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "localize", &runtime)
		try runtime.localize(arguments[1], in: arguments[0], untilSuccess: arguments[2] == .bool(true))
		return arguments[1]
	}

	static func localizeAtPosition(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(4, arguments, "localize-at-position", &runtime)
		return try runtime.localizeElement(
			of: arguments[1], at: arguments[2], isKey: false, in: arguments[0], untilSuccess: arguments[3] == .bool(true))
	}

	static func localizeAtKey(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(4, arguments, "localize-at-key", &runtime)
		return try runtime.localizeElement(
			of: arguments[1], at: arguments[2], isKey: true, in: arguments[0], untilSuccess: arguments[3] == .bool(true))
	}
}

extension Runtime {
	// MARK: Noting

	// Tells whether a value is what a scope keeps its entries in: a list
	// outside of a container. The register of a scope that has localized
	// nothing yet holds `Nil`.
	func isRestoreList(_ value: Value) -> Bool {
		heap.isList(value) && !heap.isArray(value) && heap.isDefined(value)
	}

	// Adds an entry to a restore list. The list lies in rooted memory;
	// the other values are kept alive by their owners.
	mutating func appendLocalized(_ list: Value, kind: Int64, target: Value, place: Value, saved: Value) {
		listPush(list, .int(kind))
		listPush(list, target)
		listPush(list, place)
		listPush(list, saved)
	}

	// `temp target`, `let target`: notes what the target holds. Both
	// values lie in rooted memory.
	mutating func localize(_ target: Value, in list: Value, untilSuccess: Bool) throws(Raise) {
		guard isRestoreList(list) else {
			throw fail(.invalidOperand, "localize needs the list of its scope")
		}
		let mark = untilSuccess ? LocalizedKind.untilSuccess : 0
		if target.isContainer {
			let held = heap.field(target.ref, ScalarLayout.value)
			appendLocalized(list, kind: LocalizedKind.scalar | mark, target: target, place: .absent, saved: held)
			return
		}
		if (heap.isArray(target) || heap.isHash(target)) && heap.isDefined(target) {
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let twin = heap.keep(detachElements(of: target))
			appendLocalized(list, kind: LocalizedKind.collection | mark, target: target, place: .absent, saved: twin)
			return
		}
		if isFailure(target) && !isHandled(target) {
			// What was to be localized could not be found: the reason is
			// worth more than "not a container".
			throw raise(failure: target)
		}
		let word = untilSuccess ? "let" : "temp"
		throw raise(
			.localizerNoContainer,
			"Can only use '\(word)' on a container",
			fields: [FaultField("localizer", .string(word))]
		)
	}

	// `temp owner[index]`, `temp owner{index}` and the same with `let`:
	// notes what the element holds, or that there is none, and returns
	// the container of the element, as the subscript would. All three
	// values lie in rooted memory.
	//
	// Only an element of an array at a position that is a plain `Int`,
	// and one of a hash under one key, is known as an element here.
	// Everything else a subscript can give is localized as what it is: a
	// container is, and a list of elements or a value is not one.
	mutating func localizeElement(
		of owner: Value,
		at index: Value,
		isKey: Bool,
		in list: Value,
		untilSuccess: Bool
	) throws(Raise) -> Value {
		guard isRestoreList(list) else {
			throw fail(.invalidOperand, "localize needs the list of its scope")
		}
		let mark = untilSuccess ? LocalizedKind.untilSuccess : 0
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if isKey {
			if !heap.isList(index) {
				// The text of the key can be the answer of a method, which
				// may change what the owner holds: the owner is read after
				// it.
				let text = try hashKey(index, in: owner)
				let object = heap.decont(owner)
				if heap.isHash(object) && heap.isDefined(object) {
					let slot = hashFind(object.ref, text)
					if slot.isContainer {
						let held = heap.field(slot.ref, ScalarLayout.value)
						appendLocalized(list, kind: LocalizedKind.scalar | mark, target: slot, place: .absent, saved: held)
						return slot
					}
					if slot.isAbsent && (!untilSuccess || LocalizerRules.letRemovesMissingKey) {
						let place = heap.keep(heap.makeStr(text))
						appendLocalized(list, kind: LocalizedKind.missingKey | mark, target: object, place: place, saved: .absent)
						return makeVivifier(owner: object, key: text, from: index)
					}
				}
			}
		} else {
			let position = heap.decont(index)
			let object = heap.decont(owner)
			if position.isInt && position.intValue >= 0 && heap.isArray(object) && heap.isDefined(object) {
				let slot = heap.listSlot(object.ref, position.intValue)
				if slot.isContainer {
					let held = heap.field(slot.ref, ScalarLayout.value)
					appendLocalized(list, kind: LocalizedKind.scalar | mark, target: slot, place: .absent, saved: held)
					return slot
				}
				if slot.isAbsent && LocalizerRules.removesMissingPosition && (!untilSuccess || LocalizerRules.letRemovesMissingKey) {
					let count = Value.int(Int64(heap.reifiedCount(object.ref)))
					appendLocalized(list, kind: LocalizedKind.missingPosition | mark, target: object, place: position, saved: count)
					return makeVivifier(object.ref, Int(position.intValue))
				}
			}
		}
		let element: Value
		do {
			if isKey {
				element = try CoreHashes.atKey(&self, owner, index)
			} else {
				element = try CoreLists.atPos(&self, owner, index)
			}
		} catch {
			// A subscript that fails gives a `Failure` to whoever reads
			// its result. Here nobody does: it is thrown.
			failureIsPending = false
			throw Raise()
		}
		heap.protect(element)
		try localize(element, in: list, untilSuccess: untilSuccess)
		return element
	}

	// Makes an array or a hash go on with copies of its elements, each in
	// a container of its own, and returns a twin object that holds the
	// elements it had: the storage itself, so the containers are the
	// same ones. The object lies in rooted memory; the twin is not rooted.
	mutating func detachElements(of target: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let object = target.ref
		if heap.isHash(target) {
			let twin = heap.keep(makeHash(type: heap.typeID(of: target)))
			copyHashFields(from: object, to: twin.ref)
			let fresh = heap.keep(makeHash())
			var entry = 0
			while entry < heap.hashEntryCount(twin.ref) {
				let key = heap.hashEntryKey(twin.ref, entry)
				if !key.isAbsent {
					let code = heap.field(heap.field(twin.ref, HashLayout.entries).ref, entry * HashLayout.entryStride + 2)
					let slot = copyOfSlot(heap.hashEntrySlot(twin.ref, entry))
					hashInsert(fresh.ref, keyValue: key, code: Int(code.intValue), slot: slot)
				}
				entry += 1
			}
			heap.setField(object, HashLayout.entries, heap.field(fresh.ref, HashLayout.entries))
			heap.setField(object, HashLayout.count, heap.field(fresh.ref, HashLayout.count))
			heap.setField(object, HashLayout.index, heap.field(fresh.ref, HashLayout.index))
			heap.setField(object, HashLayout.used, heap.field(fresh.ref, HashLayout.used))
			return twin
		}
		if heap.isPacked(target) {
			// The elements are plain numbers or values: the twin is a copy
			// of them, and the array goes on with those it has.
			return packedCopy(of: object)
		}
		let twin = heap.keep(makeEmptyList(type: heap.typeID(of: target)))
		copyListFields(from: object, to: twin.ref)
		// The elements there are; a part still to come is shared by the
		// two objects, and whichever is read first takes its values.
		let count = heap.reifiedCount(twin.ref)
		let fresh = heap.keep(makeEmptyList(type: .list, capacity: count))
		var index = 0
		while index < count {
			listPush(fresh, copyOfSlot(heap.listSlot(twin.ref, Int64(index))))
			index += 1
		}
		heap.setField(object, ListLayout.storage, heap.field(fresh.ref, ListLayout.storage))
		return twin
	}

	// A slot for a copy of an array or a hash: a new container with the
	// descriptor and the content of the one given, stored as it is, so
	// that `Nil` held as a default stays `Nil`. A slot that is no
	// container is its own copy. The result is not rooted.
	mutating func copyOfSlot(_ slot: Value) -> Value {
		guard slot.isContainer else {
			return slot
		}
		// The slot stays alive through the twin that holds it.
		let copy = makeScalar(descriptor: heap.field(slot.ref, ScalarLayout.descriptor).ref)
		heap.setField(copy.ref, ScalarLayout.value, heap.field(slot.ref, ScalarLayout.value))
		return copy
	}

	// Makes one positional object hold what another holds: the same
	// storage, not a copy of it.
	mutating func copyListFields(from source: ObjRef, to target: ObjRef) {
		heap.setField(target, ListLayout.storage, heap.field(source, ListLayout.storage))
		heap.setField(target, ListLayout.descriptor, heap.field(source, ListLayout.descriptor))
		heap.setField(target, ListLayout.count, heap.field(source, ListLayout.count))
		heap.setField(target, ListLayout.pending, heap.field(source, ListLayout.pending))
		if heap.isGuardedList(source) && heap.isGuardedList(target) {
			heap.setField(target, ExtendedListLayout.count, heap.field(source, ExtendedListLayout.count))
			heap.setField(target, ExtendedListLayout.start, heap.field(source, ExtendedListLayout.start))
			heap.setField(target, ExtendedListLayout.shape, heap.field(source, ExtendedListLayout.shape))
		}
	}

	// The same for an associative object.
	mutating func copyHashFields(from source: ObjRef, to target: ObjRef) {
		heap.setField(target, HashLayout.entries, heap.field(source, HashLayout.entries))
		heap.setField(target, HashLayout.descriptor, heap.field(source, HashLayout.descriptor))
		heap.setField(target, HashLayout.count, heap.field(source, HashLayout.count))
		heap.setField(target, HashLayout.index, heap.field(source, HashLayout.index))
		heap.setField(target, HashLayout.used, heap.field(source, HashLayout.used))
	}

	// MARK: Putting back

	// Tells whether a scope that ended with a value has succeeded: the
	// value is defined. A type object, `Nil`, a `Failure` and an empty
	// `Slip` are not; no method is asked. Whoever asks for a closure of
	// the program marks a `Failure` as handled (`settleLeaveAction`).
	func scopeSucceeded(with value: Value) -> Bool {
		let content = heap.decont(value)
		guard heap.isDefined(content), content != nilValue else {
			return false
		}
		if isFailure(content) {
			return false
		}
		if heap.isSlip(content) && heap.reifiedCount(content.ref) == 0 && !isLazyList(content) {
			return false
		}
		return true
	}

	// Puts back what a restore list names, the entry made last first, and
	// empties the list, so that a scope that is left twice puts nothing
	// back twice. `succeeded` is how the scope ended: the entries of `let`
	// are passed over when it is true. A value that is no restore list
	// names nothing. Nothing is allocated here and nothing is thrown.
	mutating func restoreLocalized(_ list: Value, succeeded: Bool) {
		guard isRestoreList(list) else {
			return
		}
		let entries = list.ref
		var base = heap.listCount(entries) - LocalizedLayout.stride
		while base >= 0 {
			let word = heap.listSlot(entries, Int64(base + LocalizedLayout.kind)).intValue
			let target = heap.listSlot(entries, Int64(base + LocalizedLayout.target))
			let place = heap.listSlot(entries, Int64(base + LocalizedLayout.place))
			let saved = heap.listSlot(entries, Int64(base + LocalizedLayout.saved))
			base -= LocalizedLayout.stride
			if succeeded && word & LocalizedKind.untilSuccess != 0 {
				continue
			}
			switch word & ~LocalizedKind.untilSuccess {
			case LocalizedKind.scalar:
				if target.isProxy {
					// The one container whose content is not its own to
					// put back: the code of the proxy is given the value
					// it gave before. That code runs and may fail; a
					// failure here has nobody to go to.
					//
					// The scope may be ending because the native stack
					// ran short: like a leave action, the code gets part
					// of what is kept back there, or the variable would
					// silently keep the value it was given meanwhile.
					let lends = nativeStack.lend()
					do {
						try storeProxy(target.ref, saved)
					} catch {
						clearPendingFailure()
					}
					if lends {
						nativeStack.endLending()
					}
					continue
				}
				// Not an assignment: the container held this value before.
				heap.setField(target.ref, ScalarLayout.value, saved)
			case LocalizedKind.collection:
				if heap.isHash(target) {
					copyHashFields(from: saved.ref, to: target.ref)
				} else {
					copyListFields(from: saved.ref, to: target.ref)
				}
			case LocalizedKind.missingKey:
				_ = hashDelete(target.ref, heap.string(of: place))
			case LocalizedKind.missingPosition:
				removeLocalizedElement(of: target.ref, at: Int(place.intValue), countBefore: Int(saved.intValue))
			default:
				break
			}
		}
		heap.setField(entries, ListLayout.count, .int(0))
	}

	// Takes the element at a position out of an array that had none there
	// when the position was localized, and makes the array no longer than
	// it has to be: as long as it was then, unless it holds elements
	// further on.
	mutating func removeLocalizedElement(of array: ObjRef, at position: Int, countBefore: Int) {
		if heap.isGuardedList(array) {
			// Every place up to the end has a value: the array is only
			// made as short as it was.
			if heap.isPacked(.object(array)) {
				packedTruncate(array, to: countBefore)
			}
			return
		}
		var count = heap.reifiedCount(array)
		if position < count {
			heap.setField(heap.field(array, ListLayout.storage).ref, position, .absent)
		}
		while count > countBefore && heap.listSlot(array, Int64(count - 1)).isAbsent {
			count -= 1
		}
		heap.setField(array, ListLayout.count, .int(Int64(count)))
	}

	/// Installs the native functions of `temp` and `let`. Called once,
	/// when the runtime is created.
	mutating func installCoreLocalizers() {
		intrinsics.restoreList = natives.register(name: "restore-list", CoreLocalizers.restoreList)
		intrinsics.localize = natives.register(name: "localize", CoreLocalizers.localize)
		intrinsics.localizeAtPosition = natives.register(name: "localize-at-position", CoreLocalizers.localizeAtPosition)
		intrinsics.localizeAtKey = natives.register(name: "localize-at-key", CoreLocalizers.localizeAtKey)
	}
}
