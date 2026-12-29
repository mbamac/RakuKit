// Enumerations: what an `enum` declaration makes, and what the library
// reads to answer for it.
//
// An enumeration is a class derived from `Enumeration`, which is how the
// runtime knows one and where the methods of all of them live, and, behind
// it, from the type of its values; `.^mro` and `.^parents` leave
// `Enumeration` out.
// Each value is one object of the class, made once: a copy of what the key
// was given that has the type of the enumeration. For an integer that is an
// `Int` object (the limbs of the number, as an `Int` a role was mixed into
// has them), for a text a string object, for a list, a hash, a rational or
// an object of a class the same form with the other type. Arithmetic,
// comparison and concatenation therefore read a value as what it holds and
// give a plain result, by the paths an instance of any class derived from a
// built-in type goes; nothing in the instruction loop knows about
// enumerations. Only under a declared type without values of its own
// (`Cool`) is a value a row of slots that holds nothing, and what it stands
// for is kept beside it.
//
// What the enumeration consists of lies in its metaobject, the object `.HOW`
// gives, as ordinary objects: three lists of the same length, in the order of
// the declaration.
//
//   keys      the names, each a `Str`
//   values    the objects of the enumeration
//   payloads  what each value was given: a plain `Int`, a `Str`, anything
//
// The type keeps its metaobject alive and the metaobject its lists, so the
// values need no roots of their own, a copy of the state of a runtime carries
// them like any object, and no table of the runtime had to grow for them.
//
// A value does not say which key it is. It is found among the values of its
// enumeration by being the same object, which tells two keys with equal
// payloads apart. `does` changes that one object in place. A copy with a
// role mixed in (`but`) is found by its payload, and where two keys hold the
// same payload the copy is noted with its position when it is made.
//
// The pattern for the library, here for `.key` and `.succ`:
//
//     runtime.addMethod("key", to: enumeration) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
//         guard let place = runtime.enumerationPosition(of: arguments[0]) else {
//             … the type object, or no value of an enumeration …
//         }
//         return runtime.enumerationKey(of: place.type, at: place.index)
//     }
//
//     // `.succ`: the next key, the last one stays.
//     let count = runtime.enumerationCount(of: place.type) ?? 0
//     return runtime.enumerationValue(of: place.type, at: min(place.index + 1, count - 1))
//
// `E(1)` is `enumerationValue(of:holding:)`, `E::<name>` and `.enums` read
// `enumerationValue(of:named:)` and the lists; `.pick` and `.roll` take
// `enumerationValue(of:at:)` at a position from `Runtime.randomBelow(_:)`.
// What the three accessors give lies in the lists and is rooted.

/// Field indices of the metaobject of an enumeration. The first field is
/// that of every metaobject (``MetaObjectLayout``).
public enum EnumerationLayout {
	/// The keys in the order of the declaration, a list of `Str`; absent
	/// in the metaobject of a type that is derived from `Enumeration` and
	/// is no enumeration itself.
	@inlinable @inline(__always)
	public static var keys: Int { 1 }

	/// The values, a list as long as the keys.
	@inlinable @inline(__always)
	public static var values: Int { 2 }

	/// What each value holds, a list as long as the keys.
	@inlinable @inline(__always)
	public static var payloads: Int { 3 }

	/// An `Int` of the bits of ``EnumerationState``.
	@inlinable @inline(__always)
	public static var state: Int { 4 }

	/// The name of the enumeration with the packages around it, a `Str`:
	/// the name its keys are kept under as variables of its package. The
	/// type itself is called by its name alone.
	@inlinable @inline(__always)
	public static var path: Int { 5 }

	/// The role that stands for the enumeration where it is mixed into a
	/// value; absent until one is made.
	@inlinable @inline(__always)
	public static var role: Int { 6 }

	/// The copies of values that have to say which key they are: a list
	/// of two slots per copy, the object and its position. Only a copy of
	/// a value whose payload another key has too is kept here; any other
	/// is found by what it holds.
	@inlinable @inline(__always)
	public static var copies: Int { 7 }

	/// The type object of the type of the values: the parent of the
	/// enumeration in front of `Enumeration`.
	@inlinable @inline(__always)
	public static var base: Int { 8 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 9 }
}

/// What the metaobject of an enumeration says about its declaration.
public struct EnumerationState: OptionSet, Sendable {
	public let rawValue: Int64

	public init(rawValue: Int64) {
		self.rawValue = rawValue
	}

	/// Every key has been given: the enumeration takes no more.
	public static let sealed = EnumerationState(rawValue: 1 << 0)
	/// The type of the values was written in the declaration, so a value
	/// of another type is refused instead of deciding the type.
	public static let fixedBase = EnumerationState(rawValue: 1 << 1)
}

extension Runtime {
	/// The name of the native function that gives the value of one key of
	/// an enumeration, and makes it when the enumeration does not have it
	/// yet. Three or four arguments: the type object, the position of the
	/// key, its name, and the value written for it; without the last the
	/// key gets what follows the value of the key in front of it, the
	/// first one zero. No program can write the name.
	public static let enumerationKeyRoutineName = "key of an enumeration"

	/// The name of the native function that closes an enumeration once
	/// all its keys have been given. One argument: the type object. No
	/// program can write the name.
	public static let enumerationSealRoutineName = "seal an enumeration"

	/// The name of the native function that tells whether an enumeration
	/// has been given all its keys, so that code which declares one
	/// computes the values of its keys only the first time it runs. One
	/// argument: the type object. No program can write the name.
	public static let enumerationSealedRoutineName = "enumeration is sealed"

	/// The name of the native function that gives what an enumeration
	/// written without a name stands for as a term: a `Map` from each key
	/// to what its value holds. One argument: the type object. No program
	/// can write the name.
	public static let enumerationMapRoutineName = "map of an enumeration"

	/// The name of the native function that gives what a key stands for
	/// that several enumerations of one scope declare: a `Failure` that
	/// says so when the key is used. Two arguments: the key and the name
	/// of the last of those enumerations. No program can write the name.
	public static let poisonedAliasRoutineName = "poisoned alias of an enumeration"

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreEnumerations() {
		registerRoutine(Runtime.enumerationKeyRoutineName, CoreEnumerations.key)
		registerRoutine(Runtime.enumerationSealRoutineName, CoreEnumerations.seal)
		registerRoutine(Runtime.enumerationMapRoutineName, CoreEnumerations.map)
		registerRoutine(Runtime.poisonedAliasRoutineName, CoreEnumerations.poisonedAlias)
		registerRoutine(Runtime.enumerationSealedRoutineName, CoreEnumerations.sealed)
		installCoreEnumerationMixins()
		// One type behind every other of a new runtime, that of the
		// metaobjects of coercions, with its methods.
		installCoreCoercionMeta()
	}

	// MARK: The list of a declaration

	/// Takes apart what the expression of an enumeration gave: the keys
	/// with the value each was given.
	///
	/// A hash gives its pairs, a sequence, a range and a list their
	/// elements, anything else is the one element. A pair is a key (the
	/// text of its key) with a value; any other element is a key by its
	/// text and has no value of its own.
	///
	/// - Parameter source: What the expression gave, in rooted memory.
	/// - Returns: A list of two slots per key: the name, a `Str`, and the
	///   value, `Nil` for a key without one. Not rooted.
	/// - Throws: ``Raise`` of class `X::NYI` for a type object as a value,
	///   and whatever computing the elements or their texts throws.
	public mutating func enumerationEntries(of source: Value) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let content = heap.keep(heap.decont(source))
		let entries = heap.keep(makeEmptyList())
		var elements = content
		if heap.isHash(content) {
			elements = heap.keep(hashPairs(content.ref))
		} else if isSeq(content) {
			elements = heap.keep(try cachedList(of: content))
		} else if isRange(content) {
			elements = heap.keep(heap.decont(try callMethod(symbols.intern("list"), on: content)))
		}
		guard heap.isList(elements) else {
			try appendEnumerationEntry(of: elements, to: entries)
			return entries
		}
		if isLazyList(elements) {
			_ = try reify(elements)
		}
		var index = 0
		while index < heap.listCount(elements.ref) {
			try appendEnumerationEntry(of: heap.decont(heap.listSlot(elements.ref, Int64(index))), to: entries)
			index += 1
		}
		return entries
	}

	// One element of the list of a declaration, as two slots of `entries`.
	// Both are rooted by the caller.
	mutating func appendEnumerationEntry(of element: Value, to entries: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var payload = nilValue
		var named = element
		if heap.isPair(element) {
			named = heap.decont(heap.pairKey(element.ref))
			payload = heap.decont(heap.pairValue(element.ref))
			if payload.isObject && heap.header(of: payload.ref).isTypeObject {
				let feature = "Using a type object as a value for an enum"
				throw raise(.notYetImplemented, "\(feature) not yet implemented. Sorry.", fields: [FaultField("feature", .string(feature))])
			}
		}
		let text = try stringify(named)
		let name = heap.keep(heap.makeStr(text))
		listPush(entries, name)
		listPush(entries, payload)
	}

	/// A `Map` from each key of an enumeration to what its value holds.
	///
	/// - Parameter type: A type that belongs to an enumeration.
	/// - Returns: The map, a new one each time; not rooted. Empty for a
	///   type that belongs to no enumeration.
	public mutating func enumerationMap(of type: TypeID) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let map = heap.keep(makeHash(type: .map))
		guard let owner = enumeration(of: type), let record = enumerationRecord(owner) else {
			return map
		}
		let keys = heap.field(record, EnumerationLayout.keys).ref
		let payloads = heap.field(record, EnumerationLayout.payloads).ref
		var index = 0
		while index < heap.listCount(keys) {
			let key = heap.string(of: heap.elementValue(keys, Int64(index)))
			// A key written twice keeps the later value.
			hashBind(map.ref, key: key, heap.elementValue(payloads, Int64(index)))
			index += 1
		}
		return map
	}

	// MARK: Declaring

	/// Declares an enumeration: a class of its own, derived from the type
	/// of its values and from `Enumeration`, whose metaobject says that it
	/// is one and keeps its keys. The keys follow with
	/// ``addEnumerationKey(_:payload:to:)``.
	///
	/// - Parameters:
	///   - name: The name the type calls itself by, without the packages
	///     around the declaration.
	///   - path: The name with those packages: what a lookup by name finds
	///     the type under, and what the keys are kept under as variables.
	///     The same as `name` when nil.
	///   - base: The type of the values as far as the declaration tells;
	///     the enumeration inherits from it. Unless `fixesBase` is true
	///     the first key decides, and the class is given another parent
	///     when the type of its value is another.
	///   - fixesBase: True when the declaration names the type of the
	///     values: every value has to be of that type or of one derived
	///     from it, and need not be of the type of the value before it.
	/// - Returns: The type.
	/// - Throws: ``TypeDefinitionError`` when the type cannot be defined.
	public mutating func declareEnumeration(
		name: String, path: String? = nil, base: TypeID = .int, fixesBase: Bool = false
	) throws -> TypeID {
		let type = try declareClass(name: name, parents: enumerationParents(base: base), isFoundByName: false)
		typeNames[symbols.intern(path ?? name)] = type
		openEnumeration(type, path: path ?? name, base: base, state: fixesBase ? EnumerationState.fixedBase : EnumerationState())
		return type
	}

	/// Makes a type that exists already an enumeration without keys: for a
	/// built-in enumeration, whose type the library defines itself. Its
	/// values follow with ``addEnumerationKey(_:payload:to:)`` or, made by
	/// the library, with ``adoptEnumerationValue(_:key:payload:into:)``.
	///
	/// - Parameters:
	///   - type: A type derived from `Enumeration`. A type that has keys
	///     already loses them.
	///   - base: The type of its values, which it inherits from.
	public mutating func registerEnumeration(_ type: TypeID, base: TypeID = .int) {
		openEnumeration(type, path: types.name(of: type), base: base, state: EnumerationState.fixedBase)
	}

	// The parents of an enumeration whose values have the given type. The
	// type every enumeration is derived from stands in front of it, so
	// that the methods all enumerations share are found before those of
	// the type of the values (`.Str` of a key is its name, not its
	// number). What an instance is made of is told by the types on the
	// way, whatever their order.
	@inline(__always)
	func enumerationParents(base: TypeID) -> [TypeID] {
		if base == .any || base == .mu || base == .null {
			return [classSupport.enumerationType]
		}
		return [classSupport.enumerationType, base]
	}

	// What `.^mro` and `.^parents` show of the ancestors of a type: the
	// type every enumeration is derived from is how the runtime knows an
	// enumeration and finds the methods of all of them, and is no parent
	// a program declared.
	// A match is also a `Capture`, which is no parent in the type tables:
	// it is shown behind `Match`.
	mutating func shownAncestors(_ members: [TypeID], of type: TypeID) -> [TypeID] {
		var members = members
		if let match = members.firstIndex(of: .match), let capture = findType(named: Runtime.captureTypeName) {
			members.insert(capture, at: match + 1)
		}
		let hidden = classSupport.enumerationType
		guard hidden != .null, type != hidden, members.contains(hidden) else {
			return members
		}
		return members.filter { $0 != hidden }
	}

	// Gives the metaobject of a type the lists of an enumeration, empty.
	mutating func openEnumeration(_ type: TypeID, path: String, base: TypeID, state: EnumerationState) {
		var record = metaObject(of: type).ref
		if Int(heap.header(of: record).fieldCount) < EnumerationLayout.fieldCount {
			// A metaobject made before the type was known to be an
			// enumeration: a longer one takes its place. Nothing else is
			// allocated before the type refers to it.
			record = heap.allocate(type: heap.header(of: record).typeID, fieldCount: EnumerationLayout.fieldCount)
			heap.setField(record, MetaObjectLayout.type, .object(types.typeObject(of: type)))
			types.setMetaObject(record, of: type)
		}
		// The type roots the metaobject; each list is stored before the
		// next allocation.
		let keys = makeEmptyList()
		heap.setField(record, EnumerationLayout.keys, keys)
		let values = makeEmptyList()
		heap.setField(record, EnumerationLayout.values, values)
		let payloads = makeEmptyList()
		heap.setField(record, EnumerationLayout.payloads, payloads)
		heap.setField(record, EnumerationLayout.state, .int(state.rawValue))
		let name = heap.makeStr(path)
		heap.setField(record, EnumerationLayout.path, name)
		let copies = makeEmptyList()
		heap.setField(record, EnumerationLayout.copies, copies)
		let shownBase = base == .null ? TypeID.any : base
		heap.setField(record, EnumerationLayout.base, .object(types.typeObject(of: shownBase)))
	}

	/// Gives an enumeration its next key and makes the value for it.
	///
	/// - Parameters:
	///   - key: The name of the key.
	///   - payload: What the value holds, without a container, in rooted
	///     memory: a number, a text, a truth value, a list, a hash or an
	///     object of a class.
	///   - type: The enumeration, not sealed.
	/// - Returns: The value, which the enumeration keeps alive.
	/// - Throws: ``Raise`` for a type that is no open enumeration, of
	///   class `X::Comp::TypeCheck` for a payload of another type than the
	///   values before it, and of class `X::NYI` for a type object and for
	///   a payload no copy with the type of the enumeration can be made of.
	public mutating func addEnumerationKey(_ key: String, payload: Value, to type: TypeID) throws(Raise) -> Value {
		guard let record = enumerationRecord(type), !enumerationState(record).contains(.sealed) else {
			throw fail(.invalidOperand, "The type \(types.name(of: type)) is no enumeration that takes another key")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(payload)
		try settleEnumerationBase(of: type, record, key: key, for: payload)
		let boxes = enumerationState(record).contains(.fixedBase)
		let value = heap.keep(try makeEnumerationValue(of: type, holding: payload, boxes: boxes))
		appendEnumerationEntry(record, key: key, value: value, payload: payload)
		return value
	}

	/// Gives an enumeration its next key with a value made elsewhere: an
	/// object of the type of the enumeration, as
	/// ``Heap/makeIntObject(_:type:)`` makes one.
	///
	/// - Parameters:
	///   - value: The value, in rooted memory.
	///   - key: The name of the key.
	///   - payload: What the value holds, as a plain value, in rooted
	///     memory.
	///   - type: The enumeration, not sealed.
	/// - Throws: ``Raise`` for a type that is no open enumeration.
	public mutating func adoptEnumerationValue(_ value: Value, key: String, payload: Value, into type: TypeID) throws(Raise) {
		guard let record = enumerationRecord(type), !enumerationState(record).contains(.sealed) else {
			throw fail(.invalidOperand, "The type \(types.name(of: type)) is no enumeration that takes another key")
		}
		appendEnumerationEntry(record, key: key, value: heap.decont(value), payload: heap.decont(payload))
	}

	/// Closes an enumeration: it takes no more keys. Closing it again
	/// changes nothing.
	///
	/// - Parameter type: An enumeration; any other type is left alone.
	public mutating func sealEnumeration(_ type: TypeID) {
		guard let record = enumerationRecord(type) else {
			return
		}
		let state = enumerationState(record).union(.sealed)
		heap.setField(record, EnumerationLayout.state, .int(state.rawValue))
	}

	// Appends one entry to the three lists. `value` and `payload` are
	// rooted by the caller.
	mutating func appendEnumerationEntry(_ record: ObjRef, key: String, value: Value, payload: Value) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let name = heap.keep(heap.makeStr(key))
		listPush(heap.field(record, EnumerationLayout.keys), name)
		listPush(heap.field(record, EnumerationLayout.values), value)
		listPush(heap.field(record, EnumerationLayout.payloads), payload)
	}

	// The type of the values of an enumeration: the parent it has in
	// front of the type every enumeration is derived from.
	@inline(__always)
	func enumerationBase(_ record: ObjRef) -> TypeID {
		let base = heap.field(record, EnumerationLayout.base)
		return base.isObject ? heap.header(of: base.ref).typeID : .any
	}

	// The error for a value that is not of the type the values of an
	// enumeration have.
	mutating func enumerationTypeError(_ payload: Value, key: String, in type: TypeID, expected: TypeID) -> Raise {
		let operation = "enum \(types.name(of: type))::\(key) definition"
		var shown = typeName(of: payload)
		if heap.isStr(payload) {
			shown += " (\"\(heap.string(of: payload))\")"
		} else if payload.isInt {
			shown += " (\(payload.intValue))"
		}
		let wanted = types.name(of: expected)
		return raise(
			ExceptionName("X::Comp::TypeCheck"),
			"Type check failed in \(operation); expected \(wanted) but got \(shown)",
			fields: [FaultField("operation", .string(operation)), FaultField("expected", .type(wanted))])
	}

	// Makes sure the values of an enumeration can hold a payload. The
	// first key of an enumeration whose declaration names no type decides
	// what the values are, and every later value has to be of exactly
	// that type. A declared type only has to take each value.
	mutating func settleEnumerationBase(of type: TypeID, _ record: ObjRef, key: String, for payload: Value) throws(Raise) {
		if payload.isObject && heap.header(of: payload.ref).isTypeObject {
			let feature = "Using a type object as a value for an enum"
			throw raise(.notYetImplemented, "\(feature) not yet implemented. Sorry.", fields: [FaultField("feature", .string(feature))])
		}
		let wanted = heap.typeID(of: payload)
		let current = enumerationBase(record)
		if enumerationState(record).contains(.fixedBase) {
			guard wanted == current || types.isSubtype(wanted, of: current) else {
				throw enumerationTypeError(payload, key: key, in: type, expected: current)
			}
			return
		}
		if wanted == current {
			return
		}
		let isFirst = heap.listCount(heap.field(record, EnumerationLayout.values).ref) == 0
		guard isFirst, let info = types.classInfo(type) else {
			throw enumerationTypeError(payload, key: key, in: type, expected: current)
		}
		// No value exists yet, so nothing has the form the old parent
		// gave. What a dispatcher remembers about the type is dropped:
		// the type passes for something else now.
		do {
			try types.setParents(enumerationParents(base: wanted), of: type)
		} catch {
			throw raise(.notYetImplemented, "An enumeration with values of type \(typeName(of: payload)) not yet implemented. Sorry.")
		}
		refreshRepresentation(of: type, info)
		types.classesChanged()
		forgetDispatcherChoices()
		heap.setField(record, EnumerationLayout.base, .object(types.typeObject(of: wanted)))
	}

	// One value of an enumeration that holds a payload its base agrees
	// with: a copy of the payload that has the type of the enumeration, so
	// that everything the payload can do the value can. Not rooted; the
	// payload is rooted by the caller.
	//
	// Under a declared type that has no values of its own (`Cool`) the
	// payloads may be of different forms; the value is then a row of
	// slots that holds nothing, and what it stands for is the payload
	// kept beside it (`boxes`).
	mutating func makeEnumerationValue(of type: TypeID, holding payload: Value, boxes: Bool) throws(Raise) -> Value {
		let form = instanceForm(of: type).kind
		if payload.isBool && form == .int {
			// A truth value is no object: the value holds its number.
			return mixIntoValue(.int(payload.boolValue ? 1 : 0), type)
		}
		switch form {
		case .int where heap.isInteger(payload), .str where heap.isStr(payload):
			return mixIntoValue(payload, type)
		case .list where heap.isList(payload), .hash where heap.isHash(payload):
			// The object made of a list or a hash takes its storage
			// over: a copy is given away, the payload stays whole. The
			// copy is what the method `clone` of the payload makes: the
			// copying of objects of classes knows no lists and hashes.
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let copy = heap.keep(heap.decont(try callMethod(symbols.intern("clone"), on: payload)))
			return try makeInstance(of: type, holding: copy)
		case .rational where heap.isRational(payload), .complex where heap.isComplex(payload), .num where payload.isNum,
			.pair where heap.isPair(payload), .range where isRange(payload):
			return try makeInstance(of: type, holding: payload)
		case .slots:
			if payload.isObject, heap.header(of: payload.ref).payloadKind == .null {
				let given = heap.header(of: payload.ref).typeID
				if types.isClass(given), types.isSubtype(type, of: given), types.slotCount(of: type) == types.slotCount(of: given),
					types.slotsStayInPlace(from: given, to: type)
				{
					// An object of a class: a copy as `clone` makes it,
					// which the enumeration adds no slot to. Nothing is
					// allocated between the copy and its new type.
					let copy = try clone(payload)
					heap.headerPointer(Int(copy.ref.index)).pointee.typeID = type
					return copy
				}
			}
		default:
			break
		}
		guard boxes, form == .slots else {
			throw raise(.notYetImplemented, "An enumeration with values of type \(typeName(of: payload)) not yet implemented. Sorry.")
		}
		// At least one slot, as every object of a class has.
		return .object(heap.allocate(type: type, fieldCount: max(types.slotCount(of: type), 1)))
	}

	// What a key without a value of its own gets: the value after that of
	// the key in front of it. Not rooted.
	mutating func enumerationSuccessor(of previous: Value) throws(Raise) -> Value {
		if previous.isInt && previous.intValue < Int64.max {
			return .int(previous.intValue + 1)
		}
		// A text, a truth value, a big number: what its own `succ` gives.
		return heap.decont(try callMethod(symbols.intern("succ"), on: previous))
	}

	// The value of the key at a position, made when the enumeration does
	// not have it yet. Code that declares an enumeration runs this for
	// every key each time its scope is entered: the first time makes the
	// values, every other time finds them.
	mutating func enumerationKey(_ key: String, at position: Int, payload given: Value, in type: TypeID) throws(Raise) -> Value {
		guard let record = enumerationRecord(type) else {
			throw fail(.invalidOperand, "\(Runtime.enumerationKeyRoutineName) needs an enumeration")
		}
		let count = heap.listCount(heap.field(record, EnumerationLayout.values).ref)
		if position >= 0 && position < count {
			return heap.elementValue(heap.field(record, EnumerationLayout.values).ref, Int64(position))
		}
		guard position == count, !enumerationState(record).contains(.sealed) else {
			throw fail(.invalidOperand, "The enumeration \(types.name(of: type)) has no key at position \(position)")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var payload = given
		if payload.isAbsent {
			payload = .int(0)
			if count > 0 {
				let previous = heap.elementValue(heap.field(record, EnumerationLayout.payloads).ref, Int64(count - 1))
				payload = heap.keep(try enumerationSuccessor(of: previous))
			}
		}
		return try addEnumerationKey(key, payload: payload, to: type)
	}

	// MARK: Reading

	// The metaobject of a type that is an enumeration itself, or nil.
	// Declared as changing the runtime although it only reads it: a
	// function that borrows the runtime, called without being inlined, is
	// handed a copy of all of it.
	mutating func enumerationRecord(_ type: TypeID) -> ObjRef? {
		guard type != .null else {
			return nil
		}
		let record = types.metaObject(of: type)
		guard !record.isNull, Int(heap.header(of: record).fieldCount) >= EnumerationLayout.fieldCount,
			heap.field(record, EnumerationLayout.keys).isObject
		else {
			return nil
		}
		return record
	}

	@inline(__always)
	func enumerationState(_ record: ObjRef) -> EnumerationState {
		let state = heap.field(record, EnumerationLayout.state)
		return EnumerationState(rawValue: state.isInt ? state.intValue : 0)
	}

	/// The enumeration a type belongs to: the type itself when it is one,
	/// else the first one it is derived from (the type of a value a role
	/// was mixed into). `Bool` is none: its two values are no objects.
	///
	/// - Returns: The enumeration, or nil.
	public mutating func enumeration(of type: TypeID) -> TypeID? {
		if enumerationRecord(type) != nil {
			return type
		}
		guard type != .null, classSupport.enumerationType != .null, types.isSubtype(type, of: classSupport.enumerationType) else {
			return nil
		}
		for member in types.mro(of: type) where enumerationRecord(member) != nil {
			return member
		}
		return nil
	}

	/// Number of keys of the enumeration a type belongs to; nil for a
	/// type that belongs to none.
	public mutating func enumerationCount(of type: TypeID) -> Int? {
		guard let owner = enumeration(of: type), let record = enumerationRecord(owner) else {
			return nil
		}
		return heap.listCount(heap.field(record, EnumerationLayout.keys).ref)
	}

	// Number of keys of an enumeration as a declaration that names it for
	// a size counts them; nil for a type that is none.
	mutating func enumerationSize(of type: TypeID) -> Int? {
		enumerationCount(of: type)
	}

	/// Whether every key of an enumeration has been given.
	public mutating func isEnumerationSealed(_ type: TypeID) -> Bool {
		guard let record = enumerationRecord(type) else {
			return false
		}
		return enumerationState(record).contains(.sealed)
	}

	/// The name of an enumeration with the packages around it: its keys
	/// are variables named with it (`A::E::key`). The name of the type for
	/// a type that is no enumeration.
	public mutating func enumerationPath(of type: TypeID) -> String {
		guard let record = enumerationRecord(type) else {
			return types.name(of: type)
		}
		let path = heap.field(record, EnumerationLayout.path)
		return heap.isStr(path) ? heap.string(of: path) : types.name(of: type)
	}

	/// The name of the key at a position, a `Str`.
	///
	/// - Parameters:
	///   - type: An enumeration, as ``enumeration(of:)`` gives it.
	///   - index: A position below ``enumerationCount(of:)``.
	public mutating func enumerationKey(of type: TypeID, at index: Int) -> Value {
		enumerationEntry(of: type, EnumerationLayout.keys, at: index)
	}

	/// The value at a position: the object of the enumeration.
	///
	/// - Parameters:
	///   - type: An enumeration, as ``enumeration(of:)`` gives it.
	///   - index: A position below ``enumerationCount(of:)``.
	public mutating func enumerationValue(of type: TypeID, at index: Int) -> Value {
		enumerationEntry(of: type, EnumerationLayout.values, at: index)
	}

	/// What the value at a position holds: the plain value the key was
	/// given.
	///
	/// - Parameters:
	///   - type: An enumeration, as ``enumeration(of:)`` gives it.
	///   - index: A position below ``enumerationCount(of:)``.
	public mutating func enumerationPayload(of type: TypeID, at index: Int) -> Value {
		enumerationEntry(of: type, EnumerationLayout.payloads, at: index)
	}

	mutating func enumerationEntry(of type: TypeID, _ field: Int, at index: Int) -> Value {
		guard let record = enumerationRecord(type) else {
			preconditionFailure("an entry asked of a type that is no enumeration")
		}
		let list = heap.field(record, field).ref
		precondition(index >= 0 && index < heap.listCount(list), "an enumeration has no entry at that position")
		return heap.elementValue(list, Int64(index))
	}

	/// Where a value stands in its enumeration.
	///
	/// The value is looked for as the object it is, which tells keys with
	/// equal payloads apart. A copy of a number or a text of an
	/// enumeration, as mixing a role into one makes it, is found by what
	/// it holds; where two keys hold the same, the copy was noted with
	/// its position when it was made (``noteEnumerationCopy(_:of:)``).
	///
	/// - Parameter value: Any value; a container is read.
	/// - Returns: The enumeration and the position; nil for a type object
	///   and for a value that belongs to no enumeration.
	public mutating func enumerationPosition(of value: Value) -> (type: TypeID, index: Int)? {
		let subject = heap.decont(value)
		guard subject.isObject, !heap.header(of: subject.ref).isTypeObject,
			let type = enumeration(of: heap.header(of: subject.ref).typeID), let record = enumerationRecord(type)
		else {
			return nil
		}
		let values = heap.field(record, EnumerationLayout.values).ref
		let count = heap.listCount(values)
		var index = 0
		while index < count {
			if heap.elementValue(values, Int64(index)) == subject {
				return (type: type, index: index)
			}
			index += 1
		}
		let copies = heap.field(record, EnumerationLayout.copies)
		if copies.isObject {
			var slot = 0
			while slot + 1 < heap.listCount(copies.ref) {
				if heap.elementValue(copies.ref, Int64(slot)) == subject {
					let noted = heap.elementValue(copies.ref, Int64(slot + 1))
					return (type: type, index: noted.isInt ? Int(noted.intValue) : 0)
				}
				slot += 2
			}
		}
		guard let found = enumerationIndex(record, holding: subject) else {
			return nil
		}
		return (type: type, index: found)
	}

	/// Notes a copy of a value of an enumeration, so that the copy still
	/// says which key it is. Whoever copies such a value and gives the
	/// copy another type calls this; it keeps the copy alive only where
	/// the enumeration has another key with the same payload, which is
	/// the one case in which the copy could not be told from that key.
	///
	/// - Parameters:
	///   - copy: The copy, in rooted memory.
	///   - original: What was copied; anything but a value of an
	///     enumeration is ignored.
	public mutating func noteEnumerationCopy(_ copy: Value, of original: Value) {
		guard copy.isObject, let place = enumerationPosition(of: original), let record = enumerationRecord(place.type) else {
			return
		}
		let payloads = heap.field(record, EnumerationLayout.payloads).ref
		let own = heap.elementValue(payloads, Int64(place.index))
		var twins = 0
		var index = 0
		while index < heap.listCount(payloads) {
			if enumerationPayloadsMatch(own, heap.elementValue(payloads, Int64(index))) {
				twins += 1
			}
			index += 1
		}
		let copies = heap.field(record, EnumerationLayout.copies)
		guard twins > 1, copies.isObject else {
			return
		}
		listPush(copies, copy)
		listPush(copies, .int(Int64(place.index)))
	}

	// Gives a value of an enumeration the type of a mixin in place: the
	// one object of the key changes what it answers to, and every name of
	// the key sees it. Possible while the mixin adds no slot to the
	// object. `value` is such a value, rooted by the caller.
	mutating func mixIntoEnumerationValue(_ value: Value, _ type: TypeID) throws(Raise) -> Value {
		let header = heap.header(of: value.ref)
		guard types.slotCount(of: type) <= Int(header.fieldCount) else {
			throw raise(
				.notYetImplemented,
				"Mixing a role with attributes into a value of the enumeration \(types.name(of: header.typeID)) not yet implemented. Sorry."
			)
		}
		heap.headerPointer(Int(value.ref.index)).pointee.typeID = type
		return value
	}

	// Whether a value is the object of a key of an enumeration, asked on
	// the way of every mixin: one read of the header for anything that is
	// no object of a type declared after the core.
	@inline(__always)
	mutating func isEnumerationKeyObject(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let header = heap.header(of: value.ref)
		guard !header.isTypeObject, header.typeID.raw > CoreOperators.lastFixedTypeNumber else {
			return false
		}
		return isListedEnumerationValue(value)
	}

	// The slow part of the question above: whether the object is among
	// the values of its enumeration.
	@inline(never)
	mutating func isListedEnumerationValue(_ value: Value) -> Bool {
		guard let type = enumeration(of: heap.header(of: value.ref).typeID), let record = enumerationRecord(type) else {
			return false
		}
		let values = heap.field(record, EnumerationLayout.values).ref
		var index = 0
		while index < heap.listCount(values) {
			if heap.elementValue(values, Int64(index)) == value {
				return true
			}
			index += 1
		}
		return false
	}

	/// Whether a value is a value of an enumeration: an object, not the
	/// type object, of a type that belongs to one.
	public mutating func isEnumerationValue(_ value: Value) -> Bool {
		let subject = heap.decont(value)
		guard subject.isObject, !heap.header(of: subject.ref).isTypeObject else {
			return false
		}
		return enumeration(of: heap.header(of: subject.ref).typeID) != nil
	}

	/// The value of an enumeration under a name.
	///
	/// - Parameters:
	///   - type: A type that belongs to an enumeration.
	///   - key: The name of a key.
	/// - Returns: The value, which the enumeration keeps alive; nil when
	///   there is no such key.
	public mutating func enumerationValue(of type: TypeID, named key: String) -> Value? {
		guard let owner = enumeration(of: type), let record = enumerationRecord(owner) else {
			return nil
		}
		let keys = heap.field(record, EnumerationLayout.keys).ref
		let count = heap.listCount(keys)
		var index = 0
		while index < count {
			if heap.string(of: heap.elementValue(keys, Int64(index))) == key {
				return heap.elementValue(heap.field(record, EnumerationLayout.values).ref, Int64(index))
			}
			index += 1
		}
		return nil
	}

	/// The value of an enumeration that stands for a given value: what
	/// calling the enumeration with a value gives.
	///
	/// A value of the enumeration itself is its own answer, and a value
	/// of another enumeration stands for none, whatever it holds. Any
	/// other value is looked for by its text among the texts of the
	/// payloads, so `1`, `"1"` and `1.0` find the key that holds `1` and
	/// `True` does not; of several keys with that text the last one
	/// answers.
	///
	/// - Parameters:
	///   - type: A type that belongs to an enumeration.
	///   - payload: The value looked for, in rooted memory; a container
	///     is read.
	/// - Returns: The value, which the enumeration keeps alive; nil when
	///   no key stands for the value.
	/// - Throws: Whatever the method `Str` of the value or of a payload
	///   throws.
	public mutating func enumerationValue(of type: TypeID, holding payload: Value) throws(Raise) -> Value? {
		guard let owner = enumeration(of: type), let record = enumerationRecord(owner) else {
			return nil
		}
		let wanted = heap.decont(payload)
		if isEnumerationValue(wanted) {
			guard let place = enumerationPosition(of: wanted), place.type == owner else {
				return nil
			}
			return heap.elementValue(heap.field(record, EnumerationLayout.values).ref, Int64(place.index))
		}
		let text = try stringify(wanted)
		var index = heap.listCount(heap.field(record, EnumerationLayout.payloads).ref) - 1
		while index >= 0 {
			// Read anew on every turn: a method `Str` may run code.
			let held = heap.elementValue(heap.field(record, EnumerationLayout.payloads).ref, Int64(index))
			let shown: String
			if held.isInt {
				shown = String(held.intValue)
			} else if heap.isStr(held) {
				shown = heap.string(of: held)
			} else {
				shown = try stringify(held)
			}
			if shown == text {
				return heap.elementValue(heap.field(record, EnumerationLayout.values).ref, Int64(index))
			}
			index -= 1
		}
		return nil
	}

	// Whether two payloads are the same number, the same text or the
	// same value.
	mutating func enumerationPayloadsMatch(_ one: Value, _ other: Value) -> Bool {
		if heap.isInteger(one) {
			return heap.isInteger(other) && intCompare(one, other) == 0
		}
		if heap.isStr(one) {
			return heap.isStr(other) && heap.string(of: one) == heap.string(of: other)
		}
		return one == other
	}

	// The position of the first payload a value holds, or nil: for a
	// copy of a number or a text of the enumeration.
	mutating func enumerationIndex(_ record: ObjRef, holding wanted: Value) -> Int? {
		let payloads = heap.field(record, EnumerationLayout.payloads).ref
		let count = heap.listCount(payloads)
		var index = 0
		while index < count {
			if enumerationPayloadsMatch(wanted, heap.elementValue(payloads, Int64(index))) {
				return index
			}
			index += 1
		}
		return nil
	}
}

enum CoreEnumerations {
	// See `Runtime.enumerationKeyRoutineName`. The arguments stay in
	// their registers, which root them.
	static func key(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 3 || arguments.count == 4 else {
			throw runtime.fail(.wrongArgumentCount, "\(Runtime.enumerationKeyRoutineName) takes a type, a position, a name and at most one value")
		}
		let type = runtime.heap.decont(arguments[0])
		let position = runtime.heap.decont(arguments[1])
		let name = runtime.heap.decont(arguments[2])
		guard type.isObject, position.isInt, runtime.heap.isStr(name) else {
			throw runtime.fail(.invalidOperand, "\(Runtime.enumerationKeyRoutineName) needs a type, a position and a name")
		}
		let payload = arguments.count == 4 ? runtime.heap.decont(arguments[3]) : Value.absent
		return try runtime.enumerationKey(
			runtime.heap.string(of: name), at: Int(position.intValue), payload: payload, in: runtime.heap.header(of: type.ref).typeID)
	}

	// See `Runtime.enumerationMapRoutineName`.
	static func map(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.enumerationMapRoutineName, &runtime)
		let type = runtime.heap.decont(arguments[0])
		guard type.isObject else {
			throw runtime.fail(.invalidOperand, "\(Runtime.enumerationMapRoutineName) needs a type")
		}
		return runtime.enumerationMap(of: runtime.heap.header(of: type.ref).typeID)
	}

	// See `Runtime.enumerationSealedRoutineName`.
	static func sealed(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.enumerationSealedRoutineName, &runtime)
		let type = runtime.heap.decont(arguments[0])
		guard type.isObject else {
			throw runtime.fail(.invalidOperand, "\(Runtime.enumerationSealedRoutineName) needs a type")
		}
		return .bool(runtime.isEnumerationSealed(runtime.heap.header(of: type.ref).typeID))
	}

	// See `Runtime.poisonedAliasRoutineName`. The error becomes a
	// `Failure` in the register of the call: the name may be declared
	// that way, and only using it is wrong.
	static func poisonedAlias(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.poisonedAliasRoutineName, &runtime)
		let alias = try runtime.stringify(arguments[0])
		let package = try runtime.stringify(arguments[1])
		let raise = runtime.raise(
			ExceptionName("X::PoisonedAlias"),
			"Cannot directly use poisoned alias '\(alias)' because it was declared by several enums. "
				+ "Please access it via explicit package name like: '\(package)::\(alias)'",
			fields: [
				FaultField("alias", .string(alias)), FaultField("package-type", .string("enum")),
				FaultField("package-name", .string(package)),
			])
		throw runtime.asFailure(raise)
	}

	// See `Runtime.enumerationSealRoutineName`.
	static func seal(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.enumerationSealRoutineName, &runtime)
		let type = runtime.heap.decont(arguments[0])
		guard type.isObject else {
			throw runtime.fail(.invalidOperand, "\(Runtime.enumerationSealRoutineName) needs a type")
		}
		runtime.sealEnumeration(runtime.heap.header(of: type.ref).typeID)
		return runtime.nilValue
	}
}
