// Associative objects: `Map`, `Hash`, and `Pair`.
//
// A hash is one representation (`PayloadKind.hash`, `HashLayout`): a small
// object with a reference to a cell of entries and a reference to a cell of
// index slots. An entry is three fields: the key, a `Str`; the slot of the
// value, a `Scalar` of its own, as in an array; and the hash code of the key.
// Entries are kept in the order the keys were first stored, and that is the
// order in which a hash is walked: it is the same on every run, so a program
// that prints what it walks prints the same thing twice. The index is an
// open-addressing table over the entries; a slot of it holds the number of
// an entry plus one.
//
// Removing a key empties its entry and leaves it in place, so the numbers of
// the other entries stay what the index says. The gaps go away the next time
// the tables are rebuilt.
//
// Keys are strings. Whatever is used as a key is turned into its text first,
// so `%h{1}` and `%h<1>` are one element.

extension TypeID {
	/// `Map`: the immutable parent of `Hash`.
	@inlinable @inline(__always)
	public static var map: TypeID { TypeID(raw: 26) }

	/// `Hash`: keys with a container each.
	@inlinable @inline(__always)
	public static var hash: TypeID { TypeID(raw: 27) }

	/// `Pair`: a key and a value.
	@inlinable @inline(__always)
	public static var pair: TypeID { TypeID(raw: 28) }
}

extension PayloadKind {
	/// An associative object: `Map`, `Hash` and everything derived from
	/// them. The kind only names the representation.
	@inlinable @inline(__always)
	public static var hash: PayloadKind { PayloadKind(raw: 10) }

	/// A `Pair`. The kind only names the representation.
	@inlinable @inline(__always)
	public static var pair: PayloadKind { PayloadKind(raw: 11) }
}

/// Field indices of an associative object: an object with the
/// representation ``PayloadKind/hash``.
public enum HashLayout {
	/// The cell of entries, ``entryStride`` fields each; absent while the
	/// object has never held a key.
	@inlinable @inline(__always)
	public static var entries: Int { 0 }

	/// The descriptor of the value containers; absent for the default one.
	/// The same field index as in a positional object.
	@inlinable @inline(__always)
	public static var descriptor: Int { 1 }

	/// Number of keys, an `Int`.
	@inlinable @inline(__always)
	public static var count: Int { 2 }

	/// The index: a cell whose fields are absent or the number of an entry
	/// plus one. Its length is a power of two.
	@inlinable @inline(__always)
	public static var index: Int { 3 }

	/// Number of entries in use, the emptied ones included, an `Int`.
	@inlinable @inline(__always)
	public static var used: Int { 4 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 5 }

	/// Only in a hash whose keys are kept as the objects they are
	/// (``objectFieldCount`` fields): an associative object of its own
	/// that holds, under the text each key is stored by, the key itself.
	@inlinable @inline(__always)
	public static var keyObjects: Int { 5 }

	/// Only in such a hash: the type object every key has to be an
	/// instance of, or absent for any.
	@inlinable @inline(__always)
	public static var keyType: Int { 6 }

	/// Number of fields of a hash whose keys are kept as objects. The
	/// number of fields is what tells such a hash from any other.
	@inlinable @inline(__always)
	public static var objectFieldCount: Int { 7 }

	/// Number of fields of one entry: the key, the slot of the value, the
	/// hash code of the key.
	@inlinable @inline(__always)
	public static var entryStride: Int { 3 }
}

/// Field indices of a `Pair`.
public enum PairLayout {
	/// The key, without a container.
	@inlinable @inline(__always)
	public static var key: Int { 0 }

	/// The value as the pair was given it: a pair made from a variable
	/// holds the variable's container, a pair that comes out of a hash the
	/// container of the element.
	@inlinable @inline(__always)
	public static var value: Int { 1 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 2 }
}

extension ExceptionName {
	/// `X::Hash::Store::OddNumber`.
	public static let hashStoreOddNumber = ExceptionName("X::Hash::Store::OddNumber")
}

/// The native functions of associative objects, and the pattern for the
/// methods of the built-in library.
///
/// **A method of `Map` or `Hash`** is a native function like any other
/// method (see ``CoreMethods``). It walks the entries by number and never
/// reads the fields itself. A walk goes from entry 0 up to the entry count,
/// which it reads again on every turn, because whatever the method calls in
/// between may change the hash; an entry whose key is absent is the gap a
/// removed element left, and is passed over. A method that builds its
/// result on the heap keeps it under a scoped root while it walks. The
/// methods of the built-in library are the worked examples.
///
/// - `heap.isHash(_:)` tells an associative object from everything else,
///   the type objects `Map` and `Hash` included;
/// - `heap.hashCount(_:)` is the number of keys;
/// - `heap.hashEntryCount(_:)`, `heap.hashEntryKey(_:_:)` and
///   `heap.hashEntrySlot(_:_:)` walk the entries; the slot is the container
///   of the value, read with `heap.decont`;
/// - `runtime.hashFind(_:_:)` is the slot under a key, absent when there is
///   none; `runtime.hashStore(_:key:_:)` assigns under a key and
///   `runtime.hashDelete(_:_:)` removes one;
/// - `runtime.hashKey(_:)` is the text a value stands for as a key;
/// - `runtime.hashPairs(_:)` is a list of one `Pair` per key, each holding
///   the container of its value: what `.pairs`, `.sort` and a loop over the
///   hash start from;
/// - `heap.isPair(_:)`, `heap.pairKey(_:)` and `heap.pairValue(_:)` read a
///   `Pair`; `runtime.makePair(key:value:)` makes one.
///
/// The texts of a hash (`gist`, `Str`, `raku`) show the keys sorted; the
/// order of the entries is the order `keys`, `values`, `pairs` and a loop
/// give.
///
/// Registered by the core, and not to be registered again: the methods
/// `elems`, `Numeric`, `Int` and `Bool` of `Map`, the methods `key` and
/// `value` of `Pair`, and the routines `infix:«=>»` and `infix:<=:=>`.
enum CoreHashes {
	// A new `Hash` for a variable. An argument is the descriptor of its
	// value containers.
	static func newHash(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 && arguments[0].isObject {
			return runtime.makeHash(descriptor: arguments[0].ref)
		}
		return runtime.makeHash()
	}

	// `{…}`: a new `Hash` holding what the expression between the braces
	// gives. The arguments are flattened the way a collecting parameter
	// flattens its own, and the elements that come out of it are taken by
	// the rule of assignment to a hash: `{ a => 1, <b c> }` has the keys
	// `a` and `b`, where `%h = a => 1, <b c>` has a list for a key.
	static func hashLiteral(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let hash = runtime.heap.keep(runtime.makeHash())
		if arguments.count > 0 {
			let elements = runtime.heap.keep(runtime.makeEmptyList(type: .list))
			var index = 0
			while index < arguments.count {
				let argument = runtime.withoutSlipHolder(arguments[index])
				try runtime.flattenHashElements(argument, heldByArray: false, into: elements)
				index += 1
			}
			try runtime.hashFill(hash.ref, from: elements)
		}
		return hash
	}

	/// `target{key}` in full.
	///
	/// The result is the element as it is stored: the container of the
	/// value. A key that does not exist gives a container that creates the
	/// element on assignment. So does every key of a container whose
	/// content is undefined: the assignment makes a hash of the content
	/// first. A key that is a list, outside of a container, gives the list
	/// of the elements under its keys.
	///
	/// Both values lie in rooted memory. `forStore` says that the element
	/// is the target of an assignment written straight to the subscript,
	/// which only an object whose class answers the subscript itself
	/// cares about (`Runtime.elementThroughMethod`).
	///
	/// The common case is decided here, with nothing called that is not
	/// inlined: a `Hash` of exactly that type that keeps its keys as text,
	/// a key that is a `Str` of exactly that type, and an element that is
	/// there in a plain container. No class answers for such a hash, the
	/// text of such a key is the key, and such an element is the result
	/// for a read and for a store alike. Everything else is left to
	/// `atKeyInFull`.
	static func atKey(_ runtime: inout Runtime, _ target: Value, _ key: Value, forStore: Bool = false) throws(Raise) -> Value {
		let held = runtime.heap.decont(target)
		let name = runtime.heap.decont(key)
		if name.isObject, runtime.heap.isHash(held), runtime.heap.isStr(name) {
			let header = runtime.heap.header(of: held.ref)
			if header.typeID == .hash, Int(header.fieldCount) != HashLayout.objectFieldCount,
				runtime.heap.header(of: name.ref).typeID == .str
			{
				let slot = runtime.hashFindInPlace(held.ref, runtime.heap.string(of: name))
				if slot.isPlainContainer {
					return slot
				}
			}
		}
		return try atKeyInFull(&runtime, target, key, forStore: forStore)
	}

	// `target{key}` for everything the short way above does not decide.
	@inline(never)
	static func atKeyInFull(_ runtime: inout Runtime, _ target: Value, _ key: Value, forStore: Bool) throws(Raise) -> Value {
		if key.isObject && runtime.heap.isDefined(key)
			&& (runtime.isRange(key) || runtime.isSeq(key) || runtime.heap.typeID(of: key) == .whatever)
		{
			// A range or a sequence of keys, and the star for all of
			// them, outside of a container: a slice like a list of keys.
			return try runtime.elements(of: target, at: key, positional: false, forStore: forStore)
		}
		if runtime.heap.isList(key) {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			if runtime.isLazyList(key) {
				// Every key: those still to come are computed here.
				_ = try runtime.reify(key)
			}
			let count = runtime.heap.listCount(key.ref)
			let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
			var index = 0
			while index < runtime.heap.listCount(key.ref) {
				let slot = runtime.heap.elementValue(key.ref, Int64(index))
				let one = slot.isAbsent ? runtime.nilValue : slot
				let element = try atKey(&runtime, target, one, forStore: forStore)
				runtime.listPush(result, element)
				index += 1
			}
			return result
		}
		if runtime.classSupport.subscriptMethodCount != 0 {
			// An object whose class answers the subscript itself.
			var receiver = runtime.heap.decont(target)
			if target.isContainer, receiver.isObject, runtime.heap.header(of: receiver.ref).isTypeObject,
				let made = try runtime.vivifiedKeyedObject(receiver, in: target)
			{
				// The variable held only the type of a set, a bag or a
				// mix; it holds an empty one from here on.
				receiver = made
			}
			// The plain hash first, by what it holds and its type: only a
			// hash of another type can be one of a class a program
			// declared, and only that is asked out of line.
			if !runtime.heap.isHash(receiver)
				|| (runtime.heap.typeID(of: receiver) != .hash && runtime.classMayAnswer(receiver, positional: false)),
				let found = try runtime.elementThroughMethod(receiver, key, positional: false, forStore: forStore)
			{
				return found
			}
		}
		// The text of the key can be the answer of a method, which may
		// change what the target holds: the target is read after it.
		let text = try runtime.hashKey(key, in: target)
		let object = runtime.heap.decont(target)
		if runtime.heap.isHash(object) {
			let slot = runtime.hashFindInPlace(object.ref, text)
			if !slot.isAbsent {
				if forStore, !slot.isContainer {
					if runtime.isImmutableMap(object.ref) {
						// A value a `Map` holds without a container cannot
						// be replaced; one in a container is a variable of
						// its own, and takes the value.
						throw runtime.raise(.adHoc, "Cannot change key '\(text)' in an immutable \(runtime.typeName(of: object))")
					}
					if slot != runtime.nilValue {
						// A hash holds a value without a container where
						// it was handed one that way: an argument a
						// parameter collected, an element bound to a list.
						// Nothing is there to assign to, whatever the
						// value is.
						throw runtime.raise(.adHoc, "Cannot assign to an immutable value")
					}
				}
				// An element bound to a `Proxy` says what it holds now;
				// for anything else this is one test of a tag, and the
				// asking stays out of line.
				if slot.isProxy {
					return try askedProxy(&runtime, slot)
				}
				return slot
			}
			if runtime.isImmutableMap(object.ref) {
				// A `Map` gets no new key: nothing is there to assign
				// to, and a key it lacks reads as `Nil`.
				if forStore {
					throw runtime.raise(.adHoc, "Cannot add key '\(text)' to an immutable \(runtime.typeName(of: object))")
				}
				return runtime.nilValue
			}
			return runtime.makeVivifier(owner: object, key: text, from: key)
		}
		if runtime.isFailure(object) {
			// An element of a failure is the failure itself.
			return object
		}
		if !runtime.heap.isDefined(object) {
			// `Nil` is what a failed match left, not a variable waiting to
			// become a hash: its elements are `Nil`.
			if object == runtime.nilValue {
				return object
			}
			// The type object `Mu` has no subscript at all
			// (`Runtime.hasNoSubscript`, asked here in place).
			if object.isObject, runtime.heap.header(of: object.ref).isTypeObject, runtime.heap.typeID(of: object) == .mu {
				throw runtime.subscriptRefused(object, key, positional: false)
			}
			if target.isContainer {
				return runtime.makeVivifier(owner: target, key: text, from: key)
			}
			return .object(runtime.core.anyObject)
		}
		if runtime.isMatch(object) {
			return runtime.matchCapture(of: object, named: text)
		}
		if runtime.isCapture(object) {
			// The named arguments of a capture; a name it lacks is `Nil`.
			let named = runtime.heap.field(object.ref, CaptureObjectLayout.named)
			if runtime.heap.isHash(named) {
				let slot = runtime.hashFindInPlace(named.ref, text)
				if !slot.isAbsent {
					return slot
				}
			}
			return runtime.nilValue
		}
		if runtime.heap.isPair(object) {
			// A pair is a hash of one key, compared as text; its value is
			// read, not a place to assign to. Any other key is `Nil`.
			let ownKey = try runtime.hashKey(runtime.heap.pairKey(object.ref))
			if ownKey == text {
				return runtime.heap.decont(runtime.heap.pairValue(object.ref))
			}
			return runtime.nilValue
		}
		// The result of the subscript, thrown once somebody uses it.
		throw runtime.asFailure(runtime.noAssociativeIndexing(object))
	}

	// A proxy found as an element, after it was asked what it holds now.
	// The slot of the hash roots it.
	@inline(never)
	static func askedProxy(_ runtime: inout Runtime, _ proxy: Value) throws(Raise) -> Value {
		_ = try runtime.fetchProxy(proxy.ref)
		return proxy
	}

	static func atKeyIntrinsic(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "postcircumfix:<{ }>", &runtime)
		return try atKey(&runtime, arguments[0], arguments[1])
	}

	// `target{key}` as the target of an assignment written straight to
	// the subscript: what `at-key` gives, except that an object whose
	// class has a method `ASSIGN-KEY` is not asked for the element.
	static func atKeyForStore(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "postcircumfix:<{ }>", &runtime)
		return try atKey(&runtime, arguments[0], arguments[1], forStore: true)
	}

	// `key => value`. The value is kept as it is: a pair made from a
	// variable holds the variable.
	static func infixPair(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "infix:«=>»", &runtime)
		return runtime.makePair(key: arguments[0], value: arguments[1])
	}

	// The routine `infix:<=:=>`: whether both arguments are the same
	// container, or, for two things that are not containers, the same
	// object or the same immediate value. A routine is handed values by
	// whoever calls it, so it only compares; the misuse below is one of
	// the operator as it is written.
	static func infixSameContainer(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 {
			// Nothing, or one thing, is the same as itself.
			return .bool(true)
		}
		try CoreOperators.expect(2, arguments, "infix:<=:=>", &runtime)
		return .bool(arguments[0] == arguments[1])
	}

	// `a =:= b` as written: the comparison of the routine, but two things
	// neither of which is a container, one of them a value without an
	// identity of its own (a small number, a `Bool`, a type object), have
	// no container to be the same: asking is a misuse, and the answer is
	// a failure.
	static func writtenSameContainer(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "infix:<=:=>", &runtime)
		let left = arguments[0]
		let right = arguments[1]
		if !left.isContainer && !right.isContainer && (isPlainValue(runtime, left) || isPlainValue(runtime, right)) {
			throw runtime.asFailure(runtime.fail(.invalidOperand, "Cannot use =:= on values that are not in containers"))
		}
		return .bool(left == right)
	}

	// The content of the target of an assignment operator, found
	// undefined: a `Failure` nobody has handled is used by the operator
	// like by any other, and so thrown; every other undefined value lets
	// the operator start from its neutral element.
	static func undefinedOperand(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "undefined-operand", &runtime)
		let value = runtime.heap.decont(arguments[0])
		if runtime.isFailure(value) && !runtime.isHandled(value) {
			throw runtime.raise(failure: value)
		}
		return arguments[0]
	}

	// An immediate value or a type object.
	static func isPlainValue(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		if !value.isObject {
			return !value.isAbsent
		}
		return runtime.heap.header(of: value.ref).isTypeObject
	}

	// Gives a variable that can be bound what it stands for from now on.
	// Two arguments: the cell of the variable and the new content, as it
	// is. Returns the content.
	static func bindVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "bind-variable", &runtime)
		guard arguments[0].isContainer else {
			throw runtime.fail(.invalidOperand, "bind-variable needs the cell of a variable")
		}
		runtime.heap.setField(arguments[0].ref, ScalarLayout.value, arguments[1])
		return arguments[1]
	}

	// Assigns to a variable that may stand for a value instead of a
	// container: a variable bound to a value, the topic of a loop over
	// values. Two arguments: what the variable stands for and the value.
	// The failure is the one of an assignment to a name, which differs
	// from the failure of an assignment to the result of an expression in
	// class and wording. Returns the target.
	static func assignVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "assign-variable", &runtime)
		let target = arguments[0]
		guard target.isContainer || runtime.heap.isList(target) || runtime.heap.isHash(target)
			|| runtime.storesItself(target)
		else {
			throw runtime.raise(.adHoc, "Cannot assign to an immutable value")
		}
		try runtime.assign(arguments[1], to: target)
		return target
	}

	// What a `for` loop walks: a positional object whose slots are the
	// values of the turns. A container is one turn, whatever it holds, and
	// the turn gets the container; a positional value gives its slots; a
	// hash gives its pairs; any other value is one turn. The one thing a
	// container does not keep together is a `Slip`: the one turn would be
	// a list of that container, and a list takes a `Slip` apart, so the
	// turns are its elements, and none when it is empty.
	static func forSource(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "for-source", &runtime)
		let source = runtime.withoutSlipHolder(arguments[0])
		if runtime.heap.isList(source) {
			return source
		}
		if runtime.heap.isHash(source) {
			return runtime.hashPairs(source.ref)
		}
		if !source.isContainer, let walked = try runtime.listThroughMethod(source) {
			// An object whose class says how it is walked.
			return walked
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let single = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: 1))
		runtime.listPush(single, source)
		return single
	}

	// Number of turns of a `for` loop over what `forSource` gave.
	static func forCount(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "for-count", &runtime)
		guard runtime.heap.isList(arguments[0]) else {
			return .int(0)
		}
		return .int(Int64(runtime.heap.listCount(arguments[0].ref)))
	}

	// MARK: Methods

	// `Map.elems`: the number of keys. The type object is one thing, like
	// every value that is no collection.
	static func mapElems(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isHash(invocant) else {
			return .int(1)
		}
		return .int(Int64(runtime.heap.hashCount(invocant.ref)))
	}

	// `Map.Numeric` and `.Int`: the number of keys. The type object is no
	// number: 0, with the warning every type object gives when it is
	// used as one.
	static func mapNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isHash(invocant) else {
			try runtime.warn("Use of uninitialized value of type \(runtime.typeName(of: invocant)) in numeric context")
			return .int(0)
		}
		return .int(Int64(runtime.heap.hashCount(invocant.ref)))
	}

	// `Map.Bool`: whether there is a key.
	static func mapBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		return .bool(runtime.heap.isHash(invocant) && runtime.heap.hashCount(invocant.ref) > 0)
	}

	static func pairKey(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isPair(invocant) else {
			return runtime.nilValue
		}
		return runtime.heap.pairKey(invocant.ref)
	}

	// `Pair.value`: the value as the pair holds it, so that assigning to
	// the result reaches the variable or the hash element behind it.
	static func pairValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isPair(invocant) else {
			return runtime.nilValue
		}
		// A pair that holds a `Proxy` hands out what the proxy says now.
		return try runtime.handOut(runtime.heap.pairValue(invocant.ref))
	}
}

extension Heap {
	/// Tells whether a value is an associative object: a `Map`, a `Hash` or
	/// an object of a type derived from them. A container reference is not
	/// (read its content first), and neither is a type object.
	@inlinable @inline(__always)
	public func isHash(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.hash.raw
	}

	/// Number of keys of an associative object.
	@inlinable @inline(__always)
	public func hashCount(_ hash: ObjRef) -> Int {
		Int(field(hash, HashLayout.count).intValue)
	}

	/// Number of entries of an associative object, the gaps of removed
	/// keys included: the bound of a walk over the entries.
	@inlinable @inline(__always)
	public func hashEntryCount(_ hash: ObjRef) -> Int {
		Int(field(hash, HashLayout.used).intValue)
	}

	/// The key of an entry, a `Str`.
	///
	/// - Parameters:
	///   - hash: An associative object.
	///   - entry: A number below ``hashEntryCount(_:)``.
	/// - Returns: The key, or ``Value/absent`` for the gap a removed key
	///   left.
	@inlinable @inline(__always)
	public func hashEntryKey(_ hash: ObjRef, _ entry: Int) -> Value {
		field(field(hash, HashLayout.entries).ref, entry * HashLayout.entryStride)
	}

	/// The slot of an entry: the container of the value.
	///
	/// - Parameters:
	///   - hash: An associative object.
	///   - entry: A number below ``hashEntryCount(_:)``.
	/// - Returns: The slot, or ``Value/absent`` for the gap a removed key
	///   left.
	@inlinable @inline(__always)
	public func hashEntrySlot(_ hash: ObjRef, _ entry: Int) -> Value {
		field(field(hash, HashLayout.entries).ref, entry * HashLayout.entryStride + 1)
	}

	/// Tells whether a value is a `Pair` outside of a container.
	@inlinable @inline(__always)
	public func isPair(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.pair.raw
	}

	/// The key of a `Pair`.
	@inlinable @inline(__always)
	public func pairKey(_ pair: ObjRef) -> Value {
		field(pair, PairLayout.key)
	}

	/// The value of a `Pair`, as the pair holds it: possibly a container.
	@inlinable @inline(__always)
	public func pairValue(_ pair: ObjRef) -> Value {
		field(pair, PairLayout.value)
	}
}

extension Runtime {
	// MARK: Building

	/// Makes an associative object without keys.
	///
	/// - Parameters:
	///   - type: `Hash`, `Map` or a type derived from one of them.
	///   - descriptor: The descriptor of the value containers: their type
	///     constraint and default. Left out, values are untyped.
	/// - Returns: The object; not rooted.
	public mutating func makeHash(type: TypeID = .hash, descriptor: ObjRef = .null) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if !descriptor.isNull {
			heap.protect(.object(descriptor))
		}
		var fieldCount = HashLayout.fieldCount
		if type != .hash && type != .map {
			// An object of a class has room for the attributes behind
			// the fields of the hash.
			fieldCount = instanceFieldCount(of: type, atLeast: fieldCount)
		}
		let hash = heap.allocate(type: type, fieldCount: fieldCount, payloadKind: .hash)
		heap.setField(hash, HashLayout.count, .int(0))
		heap.setField(hash, HashLayout.used, .int(0))
		if !descriptor.isNull {
			heap.setField(hash, HashLayout.descriptor, .object(descriptor))
		}
		return .object(hash)
	}

	/// Makes a `Pair`.
	///
	/// - Parameters:
	///   - key: The key; a container is replaced by its content.
	///   - value: The value, kept as it is.
	/// - Returns: The pair; not rooted.
	public mutating func makePair(key: Value, value: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(key)
		heap.protect(value)
		let pair = heap.allocate(type: .pair, fieldCount: PairLayout.fieldCount, payloadKind: .pair)
		heap.setField(pair, PairLayout.key, heap.decont(key))
		heap.setField(pair, PairLayout.value, value)
		return .object(pair)
	}

	// The failure of indexing by key something that has no keys. The one
	// place its wording lives.
	mutating func noAssociativeIndexing(_ value: Value) -> Raise {
		if isAssociativeObject(value) {
			// A class that says it has keys and has no method to give
			// their values: what is missing is the method.
			return raise(.adHoc, "Associative indexing implementation missing from type \(typeName(of: value))")
		}
		return raise(.adHoc, "Type \(typeName(of: value)) does not support associative indexing.")
	}

	// The descriptor the value containers of a hash are made with.
	@inline(__always)
	func hashElementDescriptor(_ hash: ObjRef) -> ObjRef {
		let own = heap.field(hash, HashLayout.descriptor)
		return own.isObject ? own.ref : core.defaultDescriptor
	}

	/// The text a value stands for as a key: a string as it is, anything
	/// else through its `.Str` method.
	///
	/// - Throws: ``Raise`` when the value has no usable `.Str`.
	public mutating func hashKey(_ value: Value) throws(Raise) -> String {
		try CoreOperators.string(&self, value)
	}

	// MARK: The tables

	// The number of the entry of a key, or -1.
	func hashLocate(_ hash: ObjRef, _ key: String, _ code: Int) -> Int {
		let index = heap.field(hash, HashLayout.index)
		guard index.isObject else {
			return -1
		}
		let table = index.ref
		let mask = Int(heap.header(of: table).fieldCount) - 1
		let entries = heap.field(hash, HashLayout.entries).ref
		var probe = code & mask
		while true {
			let slot = heap.field(table, probe)
			if slot.isAbsent {
				return -1
			}
			let entry = Int(slot.intValue) - 1
			let base = entry * HashLayout.entryStride
			if heap.field(entries, base + 2).intValue == Int64(code) {
				// The entry of a removed key keeps its place in the index
				// and has no key.
				let stored = heap.field(entries, base)
				if !stored.isAbsent && heap.string(of: stored) == key {
					return entry
				}
			}
			probe = (probe + 1) & mask
		}
	}

	// Enters an entry into an index table that has room for it.
	mutating func hashIndexInsert(_ table: ObjRef, entry: Int, code: Int) {
		let mask = Int(heap.header(of: table).fieldCount) - 1
		var probe = code & mask
		while !heap.field(table, probe).isAbsent {
			probe = (probe + 1) & mask
		}
		heap.setField(table, probe, .int(Int64(entry + 1)))
	}

	// Makes room for `needed` entries, the ones in use included. The index
	// is kept at most two thirds full, so that a search always ends at an
	// empty slot. Growing rebuilds both tables without the gaps of removed
	// keys, which renumbers the entries. The hash is rooted by the caller.
	mutating func hashReserve(_ hash: ObjRef, _ needed: Int) {
		let entries = heap.field(hash, HashLayout.entries)
		let index = heap.field(hash, HashLayout.index)
		let entryCapacity = entries.isObject ? Int(heap.header(of: entries.ref).fieldCount) / HashLayout.entryStride : 0
		let tableCapacity = index.isObject ? Int(heap.header(of: index.ref).fieldCount) : 0
		if needed <= entryCapacity && needed * 3 <= tableCapacity * 2 {
			return
		}
		let live = heap.hashCount(hash)
		let used = heap.hashEntryCount(hash)
		let newEntryCapacity = max(8, (live + 1) * 2)
		var newTableCapacity = 16
		while newTableCapacity < newEntryCapacity * 2 {
			newTableCapacity *= 2
		}
		// The old cells stay alive through the hash while the new ones are
		// made; objects do not move, so they can be read afterwards.
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let newEntries = heap.allocate(type: .storage, fieldCount: newEntryCapacity * HashLayout.entryStride)
		heap.protect(.object(newEntries))
		let newTable = heap.allocate(type: .storage, fieldCount: newTableCapacity)
		var kept = 0
		var entry = 0
		while entry < used {
			let base = entry * HashLayout.entryStride
			let key = heap.field(entries.ref, base)
			if !key.isAbsent {
				let code = heap.field(entries.ref, base + 2)
				let target = kept * HashLayout.entryStride
				heap.setField(newEntries, target, key)
				heap.setField(newEntries, target + 1, heap.field(entries.ref, base + 1))
				heap.setField(newEntries, target + 2, code)
				hashIndexInsert(newTable, entry: kept, code: Int(code.intValue))
				kept += 1
			}
			entry += 1
		}
		heap.setField(hash, HashLayout.entries, .object(newEntries))
		heap.setField(hash, HashLayout.index, .object(newTable))
		heap.setField(hash, HashLayout.used, .int(Int64(kept)))
	}

	// Adds an entry for a key the hash does not have. `keyValue` is the
	// key as a `Str`. The hash is rooted by the caller.
	mutating func hashInsert(_ hash: ObjRef, keyValue: Value, code: Int, slot: Value) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(keyValue)
		heap.protect(slot)
		hashReserve(hash, heap.hashEntryCount(hash) + 1)
		// Read after the tables may have been rebuilt.
		let used = heap.hashEntryCount(hash)
		let entries = heap.field(hash, HashLayout.entries).ref
		let base = used * HashLayout.entryStride
		heap.setField(entries, base, keyValue)
		heap.setField(entries, base + 1, slot)
		heap.setField(entries, base + 2, .int(Int64(code)))
		hashIndexInsert(heap.field(hash, HashLayout.index).ref, entry: used, code: code)
		heap.setField(hash, HashLayout.used, .int(Int64(used + 1)))
		heap.setField(hash, HashLayout.count, .int(Int64(heap.hashCount(hash) + 1)))
	}

	// MARK: Elements

	/// The slot under a key: the container of the value.
	///
	/// - Parameters:
	///   - hash: An associative object.
	///   - key: The key.
	/// - Returns: The slot, or ``Value/absent`` when the hash has no such
	///   key.
	public func hashFind(_ hash: ObjRef, _ key: String) -> Value {
		let entry = hashLocate(hash, key, key.hashValue)
		if entry < 0 {
			return .absent
		}
		return heap.hashEntrySlot(hash, entry)
	}

	// What `hashFind` gives, for code that holds the runtime for writing:
	// called from there, a method that does not change the runtime is
	// handed a copy of the whole structure, and this one reads the tables
	// where they are. The walk is the one of `hashLocate`.
	@inline(__always)
	mutating func hashFindInPlace(_ hash: ObjRef, _ key: String) -> Value {
		let index = heap.field(hash, HashLayout.index)
		guard index.isObject else {
			return .absent
		}
		let code = key.hashValue
		let table = index.ref
		let mask = Int(heap.header(of: table).fieldCount) - 1
		let entries = heap.field(hash, HashLayout.entries).ref
		var probe = code & mask
		while true {
			let slot = heap.field(table, probe)
			if slot.isAbsent {
				return .absent
			}
			let base = (Int(slot.intValue) - 1) * HashLayout.entryStride
			if heap.field(entries, base + 2).intValue == Int64(code) {
				// The entry of a removed key keeps its place in the index
				// and has no key.
				let stored = heap.field(entries, base)
				if !stored.isAbsent && heap.string(of: stored) == key {
					return heap.field(entries, base + 1)
				}
			}
			probe = (probe + 1) & mask
		}
	}

	/// Puts a slot under a key, as it is: a container becomes the element
	/// itself. This is how native code builds a hash out of containers it
	/// has made, and how a pair shares its value with a hash.
	///
	/// - Parameters:
	///   - hash: The object, in rooted memory.
	///   - key: The key.
	///   - slot: The container to store; it replaces the one of an existing
	///     key.
	public mutating func hashBind(_ hash: ObjRef, key: String, _ slot: Value) {
		let code = key.hashValue
		let entry = hashLocate(hash, key, code)
		if entry >= 0 {
			heap.setField(heap.field(hash, HashLayout.entries).ref, entry * HashLayout.entryStride + 1, slot)
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(slot)
		let keyValue = heap.makeStr(key)
		hashInsert(hash, keyValue: keyValue, code: code, slot: slot)
	}

	/// Assigns a value under a key: to the container of the key when the
	/// hash has it, to a new container otherwise.
	///
	/// - Parameters:
	///   - hash: The object, in rooted memory.
	///   - key: The key.
	///   - value: The value; a container is replaced by its content.
	/// - Throws: ``Raise`` when the value fails the type constraint of the
	///   hash's values.
	public mutating func hashStore(_ hash: ObjRef, key: String, _ value: Value) throws(Raise) {
		let existing = hashFind(hash, key)
		if existing.isContainer {
			try assign(value, to: existing)
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(value)
		let container = heap.keep(makeScalar(descriptor: hashElementDescriptor(hash)))
		try assign(value, to: container)
		hashBind(hash, key: key, container)
	}

	/// Removes a key.
	///
	/// - Parameters:
	///   - hash: An associative object.
	///   - key: The key.
	/// - Returns: The slot the key had, or ``Value/absent`` when the hash
	///   has no such key. Not rooted: the hash no longer holds it.
	public mutating func hashDelete(_ hash: ObjRef, _ key: String) -> Value {
		let entry = hashLocate(hash, key, key.hashValue)
		if entry < 0 {
			return .absent
		}
		let entries = heap.field(hash, HashLayout.entries).ref
		let base = entry * HashLayout.entryStride
		let slot = heap.field(entries, base + 1)
		// The hash code stays: the index still leads here, and a search
		// that passes by has to go on.
		heap.setField(entries, base, .absent)
		heap.setField(entries, base + 1, .absent)
		heap.setField(hash, HashLayout.count, .int(Int64(heap.hashCount(hash) - 1)))
		return slot
	}

	/// A list of one `Pair` per key, in the order of the hash. Each pair
	/// holds the container of its value, so assigning to the value of a
	/// pair changes the hash.
	///
	/// - Parameter hash: The object, in rooted memory.
	/// - Returns: The list; not rooted.
	public mutating func hashPairs(_ hash: ObjRef) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let result = heap.keep(makeEmptyList(type: .list, capacity: heap.hashCount(hash)))
		let keepsObjects = isObjectHash(hash)
		var entry = 0
		while entry < heap.hashEntryCount(hash) {
			// A hash that keeps its keys as objects gives them back.
			let key = hashKeyObject(hash, entry)
			if !key.isAbsent {
				let pair = keepsObjects ? entryPair(hash, entry, key) : makePair(key: key, value: heap.hashEntrySlot(hash, entry))
				listPush(result, pair)
			}
			entry += 1
		}
		return result
	}

	// The pair of an entry of a hash that keeps its keys as objects: the
	// same object every time the entry is asked for, for as long as the
	// entry keeps its container, so that two readings of the pairs give
	// pairs that are the same (`===`). The pair is remembered beside the
	// key objects, under a name no identity of a key can be. The hash
	// lies in rooted memory, and so does `key`, through the hash. The
	// result is kept alive by the hash.
	@inline(never)
	mutating func entryPair(_ hash: ObjRef, _ entry: Int, _ key: Value) -> Value {
		let slot = heap.hashEntrySlot(hash, entry)
		let keys = heap.field(hash, HashLayout.keyObjects)
		guard keys.isObject else {
			return makePair(key: key, value: slot)
		}
		let name = "\u{0}pair|" + heap.string(of: heap.hashEntryKey(hash, entry))
		let remembered = hashFind(keys.ref, name)
		if !remembered.isAbsent, heap.isPair(remembered), heap.pairValue(remembered.ref) == slot {
			return remembered
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let pair = heap.keep(makePair(key: key, value: slot))
		hashBind(keys.ref, key: name, pair)
		return pair
	}

	// MARK: Maps

	/// Tells whether an associative object is a `Map` that is no `Hash`:
	/// one that keeps the keys and values it was made with. A `Hash` is
	/// told by the first comparison, so a store into one pays no more
	/// than that.
	///
	/// - Parameter hash: An associative object.
	@inline(__always)
	public func isImmutableMap(_ hash: ObjRef) -> Bool {
		let type = heap.header(of: hash).typeID
		return type != .hash && !types.isSubtype(type, of: .hash)
	}

	// The failure of `map = …`: a `Map` is shown as it would be written.
	// `map` lies in rooted memory.
	@inline(never)
	mutating func immutableMapAssignment(_ map: Value) -> Raise {
		let shown = describeForMessage(map)
		return fail(.readOnlyAssignment, "Cannot modify an immutable \(shown)")
	}

	// MARK: Assignment

	// The failure of a hash given a last element that is a key without a
	// value. `found` counts what the hash was given as keys and values:
	// two for each key stored so far and one for the element left over,
	// `last`, which lies in rooted memory. Both go to the attributes of
	// the exception; the message shows the element as it would be
	// written.
	@inline(never)
	mutating func oddNumberOfElements(found: Int, last: Value) -> Raise {
		let content = heap.decont(last)
		var shown: String
		if content.isObject, heap.header(of: content.ref).isTypeObject, content != nilValue {
			shown = "type object '\(typeName(of: content))'"
		} else {
			shown = writtenForm(of: content)
		}
		if heap.isList(content), !heap.header(of: content.ref).isTypeObject {
			// A list that is one element is an item.
			shown = "$" + shown
		}
		var message = "Odd number of elements found where hash initializer expected:\n"
		message += found == 1 ? "Only saw: \(shown)" : "Found \(found) (implicit) elements:\nLast element seen: \(shown)"
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let made = heap.keep(
			makeException(.hashStoreOddNumber, message: message, fields: [(name: "found", value: .int(Int64(found))), (name: "last", value: content)]))
		return raise(exception: made)
	}

	// Adds one element to the list a hash is filled from. The list holds
	// plain values, with one exception: a hash that stands for one item
	// (it was in a container, or `item` says its holder keeps items) gets
	// a container of its own, because a bare hash in that list gives its
	// keys and values and an item is a key or a value. `slot` lies in
	// rooted memory, `elements` too.
	mutating func pushHashElement(_ slot: Value, item: Bool, into elements: Value) {
		let content = slot.isAbsent ? nilValue : heap.decont(slot)
		if (item || slot.isContainer) && heap.isHash(content) {
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let holder = heap.keep(makeItemHolder(content))
			listPush(elements, holder)
			return
		}
		listPush(elements, content)
	}

	// Flattens an argument of `{…}` into the list the hash is filled from,
	// by the rule of a collecting parameter: a positional value outside of
	// a container gives its elements, each by the same rule; a sequence
	// or a range gives its values, produced to the end here; a hash gives
	// its pairs; everything else is one element, and so is whatever a
	// container or an array holds. Both values lie in rooted memory.
	mutating func flattenHashElements(_ argument: Value, heldByArray: Bool, into elements: Value) throws(Raise) {
		if argument.isContainer || heldByArray || argument.isAbsent {
			pushHashElement(argument, item: heldByArray, into: elements)
			return
		}
		// A list among the elements is flattened by this function
		// calling itself: one level of the native stack for each level
		// of the nesting.
		try requireNativeStack()
		if isSeq(argument) || isRange(argument) {
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			try forceWhole(argument, "initialize", onto: "Hash")
			let produced = heap.keep(try reify(argument))
			var index = 0
			while index < heap.listCount(produced.ref) {
				try flattenHashElements(heap.elementValue(produced.ref, Int64(index)), heldByArray: false, into: elements)
				index += 1
			}
			return
		}
		if heap.isList(argument) {
			// The elements of an array are items even when a slot holds
			// a value without a container.
			let holdsItems = heap.isArray(argument)
			// A hash takes every element, those of a lazy list too.
			try forceWhole(argument, "initialize", onto: "Hash")
			var index = 0
			// Counted every turn: producing a sequence further in runs
			// code, which can change the list.
			while index < heap.listCount(argument.ref) {
				try flattenHashElements(heap.elementValue(argument.ref, Int64(index)), heldByArray: holdsItems, into: elements)
				index += 1
			}
			return
		}
		if heap.isHash(argument) {
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let pairs = heap.keep(hashPairs(argument.ref))
			var index = 0
			while index < heap.listCount(pairs.ref) {
				listPush(elements, heap.elementValue(pairs.ref, Int64(index)))
				index += 1
			}
			return
		}
		listPush(elements, argument)
	}

	// `%h = …`: the hash gets new containers. The right side is taken as a
	// list, one level deep and whether or not it is in a container; a
	// sequence or a range is produced to its end first. A pair gives a key
	// and a value, a hash outside of a container gives all of its own, and
	// anything else, a list included, is a key followed by its value. The
	// elements are read before anything is stored, and the hash is changed
	// only once everything has been accepted, so the right side may read
	// the hash it is assigned to.
	mutating func hashAssign(_ hash: ObjRef, from source: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(hash))
		heap.protect(source)
		let content = heap.keep(heap.decont(source))
		// A hash takes every value, those of a lazy source too; values
		// known to have no end refuse.
		try forceWhole(content, "initialize", onto: "Hash")
		let whole = heap.keep(try reify(content))
		var elements = Value.absent
		if heap.isList(whole) {
			let count = heap.listCount(whole.ref)
			let holdsItems = heap.isArray(whole)
			elements = heap.keep(makeEmptyList(type: .list, capacity: count))
			var index = 0
			while index < count {
				pushHashElement(heap.elementValue(whole.ref, Int64(index)), item: holdsItems, into: elements)
				index += 1
			}
		} else if isAssociativeObject(whole) {
			// An associative object of its own kind (a `Bag`, a `Set`)
			// gives its pairs.
			let pairs = heap.keep(try reify(try callMethod(pairsReader(of: whole), on: whole)))
			let count = heap.isList(pairs) ? heap.listCount(pairs.ref) : 0
			elements = heap.keep(makeEmptyList(type: .list, capacity: count))
			var index = 0
			while index < count {
				pushHashElement(heap.elementValue(pairs.ref, Int64(index)), item: false, into: elements)
				index += 1
			}
		} else {
			elements = heap.keep(makeEmptyList(type: .list, capacity: 1))
			listPush(elements, whole)
		}
		try hashFill(hash, from: elements)
	}

	// An object that does `Associative` and is neither a hash nor a pair:
	// one whose class keeps its keys its own way.
	func isAssociativeObject(_ value: Value) -> Bool {
		guard value.isObject, !heap.header(of: value.ref).isTypeObject, !heap.isHash(value), !heap.isPair(value),
			classSupport.associativeRole != .any
		else {
			return false
		}
		return typeConforms(heap.typeID(of: value), to: classSupport.associativeRole)
	}

	// One value on its way into a hash that is being filled. A `Hash`
	// gets a container of its own with a copy; a `Map` (`asGiven`) holds
	// what it was given: a value without a container lies in it as it
	// is, and nothing can be assigned to it, a value in a container
	// stays that variable. `slot` lies in rooted memory.
	mutating func hashFillStore(_ hash: ObjRef, key: String, _ slot: Value, asGiven: Bool) throws(Raise) {
		if asGiven {
			hashBind(hash, key: key, slot.isAbsent ? nilValue : slot)
		} else {
			try hashStore(hash, key: key, slot)
		}
	}

	// Gives a hash the keys and values of a list made by
	// `pushHashElement`, which nothing else refers to. `hash` and `values`
	// lie in rooted memory.
	mutating func hashFill(_ hash: ObjRef, from values: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let count = heap.listCount(values.ref)
		// A `Map` that is no `Hash` keeps its values as they come.
		let asGiven = isImmutableMap(hash)
		let own = heap.field(hash, HashLayout.descriptor)
		// A hash that keeps its keys as objects is filled as one: the keys
		// are stored under their identity and remembered beside it.
		let keepsObjects = isObjectHash(hash)
		let ownDescriptor = own.isObject ? own.ref : ObjRef.null
		let fresh: Value
		if keepsObjects {
			fresh = heap.keep(makeObjectHash(keyType: heap.field(hash, HashLayout.keyType), descriptor: ownDescriptor))
		} else {
			fresh = heap.keep(makeHash(descriptor: ownDescriptor))
		}
		var index = 0
		while index < count {
			let slot = heap.elementValue(values.ref, Int64(index))
			let element = heap.decont(slot)
			if heap.isPair(element) {
				let key = try hashKey(heap.pairKey(element.ref), in: fresh)
				try hashFillStore(fresh.ref, key: key, heap.pairValue(element.ref), asGiven: asGiven)
				index += 1
				continue
			}
			if !slot.isContainer && heap.isHash(element) {
				var entry = 0
				while entry < heap.hashEntryCount(element.ref) {
					let key = heap.hashEntryKey(element.ref, entry)
					if !key.isAbsent {
						var text = heap.string(of: key)
						if keepsObjects || isObjectHash(element.ref) {
							// The key as the other hash was given it: what
							// a hash that keeps its keys as objects stores
							// them under is their identity, which is no
							// key for a hash of strings.
							let given = heap.keep(hashKeyObject(element.ref, entry))
							text = try hashKey(given, in: fresh)
						}
						try hashFillStore(fresh.ref, key: text, heap.hashEntrySlot(element.ref, entry), asGiven: asGiven)
					}
					entry += 1
				}
				index += 1
				continue
			}
			guard index + 1 < count else {
				if isFailure(element), !isHandled(element) {
					// Nothing can be stored under a failure: its reason
					// is what went wrong.
					throw raise(failure: element)
				}
				// Counted from the keys that are in already: a key given
				// twice is one.
				throw oddNumberOfElements(found: 2 * heap.hashCount(fresh.ref) + 1, last: element)
			}
			let key = try hashKey(element, in: fresh)
			try hashFillStore(fresh.ref, key: key, heap.elementValue(values.ref, Int64(index + 1)), asGiven: asGiven)
			index += 2
		}
		if keepsObjects {
			heap.setField(hash, HashLayout.keyObjects, heap.field(fresh.ref, HashLayout.keyObjects))
		}
		heap.setField(hash, HashLayout.entries, heap.field(fresh.ref, HashLayout.entries))
		heap.setField(hash, HashLayout.index, heap.field(fresh.ref, HashLayout.index))
		heap.setField(hash, HashLayout.used, heap.field(fresh.ref, HashLayout.used))
		heap.setField(hash, HashLayout.count, heap.field(fresh.ref, HashLayout.count))
		// The hash of an attribute has been given a value.
		heap.setAux(of: hash, to: heap.aux(of: hash) & ~AttributeMark.unassigned)
	}

	/// Installs the types' methods and the native functions compiled code
	/// calls for hashes, pairs, binding and `for`. Called once, when the
	/// runtime is created. See ``CoreHashes`` for the pattern.
	mutating func installCoreHashes() {
		defineExceptionType(.hashStoreOddNumber)
		addMethod("elems", to: .map, CoreHashes.mapElems)
		addMethod("Numeric", to: .map, CoreHashes.mapNumeric)
		addMethod("Int", to: .map, CoreHashes.mapNumeric)
		addMethod("Bool", to: .map, CoreHashes.mapBool)
		addMethod("key", to: .pair, CoreHashes.pairKey)
		addMethod("value", to: .pair, CoreHashes.pairValue)
		// A symbol that contains an angle bracket is quoted with « », as
		// the parser derives the name of an operator's routine.
		intrinsics.pair = registerRoutine("infix:«=>»", CoreHashes.infixPair)
		registerRoutine("infix:<=:=>", CoreHashes.infixSameContainer)
		intrinsics.newHash = natives.register(name: "new-hash", CoreHashes.newHash)
		intrinsics.hashLiteral = natives.register(name: "hash-literal", CoreHashes.hashLiteral)
		intrinsics.atKey = natives.register(name: "at-key", CoreHashes.atKeyIntrinsic)
		intrinsics.bindVariable = natives.register(name: "bind-variable", CoreHashes.bindVariable)
		intrinsics.assignVariable = natives.register(name: "assign-variable", CoreHashes.assignVariable)
		intrinsics.forSource = natives.register(name: "for-source", CoreHashes.forSource)
		intrinsics.forCount = natives.register(name: "for-count", CoreHashes.forCount)
		intrinsics.sameContainer = natives.register(name: "same-container", CoreHashes.writtenSameContainer)
		intrinsics.undefinedOperand = natives.register(name: "undefined-operand", CoreHashes.undefinedOperand)
	}
}
