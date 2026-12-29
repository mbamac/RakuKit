// What every enumeration and every value of one answers: the name and the
// value of a key, its neighbours, its texts and its number, the maps and
// lists of the type, random values, the value that stands for something
// else (`E(1)`), the match against a value, and what the metaobject lists.
//
// The methods stand on `Enumeration`, the type the runtime has every
// enumeration derived from, in front of the type of its values: so `.gist`
// or `.succ` is found here and `.chr` or `.elems` with the number or the
// list the value is. The enumerations of a program and those of the library
// (`Order`, `Endian`) are the same to them. `Bool` is none of these: its
// methods are in `LateForms.swift`.

import RakuKitCore

extension ExceptionName {
	/// `X::Enum::NoValue`: a value no key of an enumeration stands for.
	static let enumNoValue = ExceptionName("X::Enum::NoValue")
}

enum Enumerations {
	static let typeName = "Enumeration"

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		guard let general = runtime.findType(named: typeName) else {
			fatalError("RakuKit: the type \(typeName) does not exist")
		}
		runtime.defineExceptionType(.enumNoValue)
		installValueMethods(into: &runtime, general)
		installTypeMethods(into: &runtime, general)
		installKinds(into: &runtime)
		// In the place of the method of the runtime, which knows nothing
		// of what was mixed in.
		runtime.addMethod("does", to: .mu, does)
		if let how = runtime.findType(named: "Perl6::Metamodel::EnumHOW") {
			runtime.addMethod("enum_values", to: how, howValues)
			runtime.addMethod("enum_value_list", to: how, howValueList)
			runtime.addMethod("enum_from_value", to: how, howFromValue)
			runtime.addMethod("elems", to: how, howElems)
		}
	}

	private static func installValueMethods(into runtime: inout Runtime, _ general: TypeID) {
		runtime.addMethod("key", to: general, key)
		runtime.addMethod("value", to: general, value)
		runtime.addMethod("pair", to: general, pair)
		runtime.addMethod("Str", to: general, str)
		runtime.addMethod("gist", to: general, gist)
		runtime.addMethod("raku", to: general, raku)
		runtime.addMethod("succ", to: general) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try neighbour(&runtime, arguments, "succ", by: 1)
		}
		runtime.addMethod("pred", to: general) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try neighbour(&runtime, arguments, "pred", by: -1)
		}
		for name in ["Int", "Numeric", "Real"] {
			let method = runtime.symbols.intern(name)
			runtime.addMethod(name, to: general) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try number(&runtime, arguments, name, method)
			}
		}
		runtime.addMethod("clone", to: general, clone)
		runtime.addMethod("WHICH", to: general, ValueIdentity.muWhich)
		let accepts = runtime.symbols.intern("ACCEPTS")
		runtime.addMethod("ACCEPTS", to: general) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try matches(&runtime, arguments, accepts)
		}
	}

	private static func installTypeMethods(into runtime: inout Runtime, _ general: TypeID) {
		runtime.addMethod("new", to: general, new)
		runtime.addMethod("CALL-ME", to: general, member)
		runtime.addMethod("COERCE", to: general, member)
		runtime.addMethod("enums", to: general, enums)
		for name in ["pick", "roll"] {
			let method = runtime.symbols.intern(name)
			runtime.addMethod(name, to: general) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try choice(&runtime, arguments, method)
			}
		}
		let kv = runtime.symbols.intern("kv")
		runtime.addMethod("kv", to: general) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try keyAndValue(&runtime, arguments, kv)
		}
		for name in ["keys", "values", "pairs", "antipairs", "invert"] {
			let method = runtime.symbols.intern(name)
			runtime.addMethod(name, to: general) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try Support.expect(1, arguments, name, &runtime)
				return try listing(&runtime, arguments[0], method)
			}
		}
	}

	// MARK: Finding the key

	// Where the invocant of a method that needs a value stands in its
	// enumeration. The type object is refused.
	private static func position(
		_ runtime: inout Runtime, _ arguments: Arguments, _ method: String
	) throws(Raise) -> (type: TypeID, index: Int) {
		try Support.expect(1, arguments, method, &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if let place = runtime.enumerationPosition(of: invocant) {
			return place
		}
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, method, "Mu", invocant)
		}
		throw runtime.raise(.adHoc, "This value of the type '\(runtime.typeName(of: invocant))' is no key of an enumeration")
	}

	// MARK: A value

	// `.key`: the name of the key.
	static func key(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let place = try position(&runtime, arguments, "key")
		return runtime.enumerationKey(of: place.type, at: place.index)
	}

	// `.value`: what the key was given, a plain `Int` and no value of the
	// enumeration.
	static func value(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let place = try position(&runtime, arguments, "value")
		return runtime.enumerationPayload(of: place.type, at: place.index)
	}

	// `.pair`: the name and the value as a pair.
	static func pair(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let place = try position(&runtime, arguments, "pair")
		let key = runtime.enumerationKey(of: place.type, at: place.index)
		return runtime.makePair(key: key, value: runtime.enumerationPayload(of: place.type, at: place.index))
	}

	// `.kv`: of a value its name and what it holds; of the type those of
	// all keys in a row.
	static func keyAndValue(_ runtime: inout Runtime, _ arguments: Arguments, _ method: Symbol) throws(Raise) -> Value {
		try Support.expect(1, arguments, "kv", &runtime)
		guard let place = runtime.enumerationPosition(of: arguments[0]) else {
			return try listing(&runtime, arguments[0], method)
		}
		// Both lie in the lists of the enumeration, which root them.
		let key = runtime.enumerationKey(of: place.type, at: place.index)
		return runtime.makeList([key, runtime.enumerationPayload(of: place.type, at: place.index)])
	}

	// `.Str`: the name of the key, except that a key with a text for its
	// value is that text, and one with a list or an object what that gives
	// as a text. A word that is a number too counts as the number.
	static func str(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try TextForms.undefinedStr(&runtime, invocant)
		}
		let place = try position(&runtime, arguments, "Str")
		let payload = runtime.enumerationPayload(of: place.type, at: place.index)
		if isNumber(runtime, payload) {
			return runtime.enumerationKey(of: place.type, at: place.index)
		}
		if runtime.heap.isStr(payload) {
			return payload
		}
		return runtime.heap.makeStr(try runtime.stringify(payload))
	}

	// Whether a payload is a number, a truth value or an allomorph: what
	// shows as the name of its key where a text is asked for.
	private static func isNumber(_ runtime: borrowing Runtime, _ payload: Value) -> Bool {
		payload.isBool || ListOrdering.isNumber(runtime, payload) || Allomorphs.isAllomorph(runtime, payload)
	}

	// `.gist`: the name of the key, whatever it stands for.
	static func gist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		let place = try position(&runtime, arguments, "gist")
		return runtime.enumerationKey(of: place.type, at: place.index)
	}

	// `.raku`: the name of the type and the key, `E::a`, or `E::<a-b>` for
	// a key that is no word.
	static func raku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(runtime.typeName(of: invocant))
		}
		let place = try position(&runtime, arguments, "raku")
		let key = runtime.heap.string(of: runtime.enumerationKey(of: place.type, at: place.index))
		// The type of the enumeration, not that of a copy a role was mixed
		// into.
		let name = runtime.types.name(of: place.type)
		return runtime.heap.makeStr(isWord(key) ? "\(name)::\(key)" : "\(name)::<\(key)>")
	}

	// Whether every character of a key is a letter, a digit or an
	// underscore.
	private static func isWord(_ key: String) -> Bool {
		for character in key {
			guard let scalar = character.unicodeScalars.first else {
				return false
			}
			if scalar != "_" && !ObjectForms.isLetter(scalar) && scalar.properties.generalCategory != .decimalNumber {
				return false
			}
		}
		return true
	}

	// `.Int`, `.Numeric`, `.Real`: what the method gives for the value the
	// key was given, which for a number is that number.
	static func number(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String, _ method: Symbol) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw runtime.raise(
				.numericUninitialized, "Use of uninitialized value of type \(runtime.typeName(of: invocant)) in numeric context")
		}
		let place = try position(&runtime, arguments, name)
		let payload = runtime.enumerationPayload(of: place.type, at: place.index)
		if payload.isInt {
			return payload
		}
		return try runtime.callMethod(method, on: payload)
	}

	// `.succ`, `.pred`: the key next to this one in the order of the
	// declaration, not of the values; the last and the first one stay.
	static func neighbour(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String, by step: Int) throws(Raise) -> Value {
		let place = try position(&runtime, arguments, name)
		let count = runtime.enumerationCount(of: place.type) ?? 1
		return runtime.enumerationValue(of: place.type, at: min(max(place.index + step, 0), count - 1))
	}

	// `.clone`: there is one object for a key, and it stays the one.
	static func clone(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.decont(arguments[0])
	}

	// `~~` with an enumeration or one of its values on the right side. The
	// type takes what is of it. A value takes, of the values of its own
	// enumeration, only itself, also where another key holds the same
	// number; anything else is matched with what the value holds, so that
	// `1 ~~ b` is as true as `1 ~~ 1`.
	static func matches(_ runtime: inout Runtime, _ arguments: Arguments, _ accepts: Symbol) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			// An object the enumeration was mixed into is of it to a
			// match, though no variable of the enumeration takes it.
			if try runtime.mixedEnumerationValue(of: arguments[1], in: runtime.heap.typeID(of: invocant)) != nil {
				return .bool(true)
			}
			return try TypeAndEquivalence.typeAccepts(&runtime, invocant, arguments[1])
		}
		let topic = runtime.heap.decont(arguments[1])
		if runtime.isJunction(topic) {
			// Matched with each value of the junction.
			throw runtime.junctionRefused(topic)
		}
		guard let own = runtime.enumerationPosition(of: invocant) else {
			return .bool(invocant == topic)
		}
		if let held = try runtime.mixedEnumerationValue(of: topic, in: own.type) {
			// The key that was mixed in decides, before the number the
			// object is: `3 but Tue` is no `Wed`, whatever `Wed` holds.
			guard let mixed = runtime.enumerationPosition(of: held) else {
				return .bool(false)
			}
			return .bool(mixed.type == own.type && mixed.index == own.index)
		}
		if let other = runtime.enumerationPosition(of: topic), other.type == own.type {
			return .bool(other.index == own.index)
		}
		let payload = runtime.enumerationPayload(of: own.type, at: own.index)
		if Allomorphs.isAllomorph(runtime, payload), runtime.heap.isStr(topic), !Allomorphs.isAllomorph(runtime, topic) {
			// A word that is a number too is matched with a text by its own
			// text, which for a value of an enumeration is the key.
			return .bool(runtime.heap.string(of: topic) == runtime.heap.string(of: runtime.enumerationKey(of: own.type, at: own.index)))
		}
		return try runtime.callMethod(accepts, on: payload, [topic])
	}

	// `.does(TYPE)` of any value: whether it passes for the type. An object
	// an enumeration was mixed into does that enumeration, and of its
	// values the one it was mixed with, as a match against either says; no
	// variable of the enumeration takes it all the same.
	static func does(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "does", &runtime)
		let own = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let wanted = runtime.heap.decont(arguments[1])
		let type = runtime.heap.typeID(of: wanted)
		guard own != .null, type != .null else {
			return .bool(false)
		}
		if runtime.typeConforms(own, to: type) {
			return .bool(true)
		}
		if Support.isTypeObject(runtime, wanted), try runtime.roleConforms(own, to: type) {
			// A role with arguments does what its body composes
			// (`role R[::T] does T`), which only the body tells.
			return .bool(true)
		}
		if Support.isTypeObject(runtime, wanted), runtime.types.isSubset(type) || runtime.isCoercionType(type) {
			// A subset is done by the values that belong to it, its
			// condition asked; a type that narrows or coerces by what its
			// target or its source takes. The arguments lie in the
			// registers of the caller, which roots them.
			return .bool(try runtime.belongs(arguments[0], to: type))
		}
		guard let held = try runtime.mixedEnumerationValue(of: arguments[0], in: type) else {
			return .bool(false)
		}
		if Support.isTypeObject(runtime, wanted) {
			return .bool(true)
		}
		guard let mixed = runtime.enumerationPosition(of: held), let asked = runtime.enumerationPosition(of: wanted) else {
			return .bool(false)
		}
		return .bool(mixed.type == asked.type && mixed.index == asked.index)
	}

	// MARK: The type

	// `.enums`: a new `Map` from each name to what the key holds.
	static func enums(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "enums", &runtime)
		return runtime.enumerationMap(of: runtime.heap.typeID(of: runtime.heap.decont(arguments[0])))
	}

	// `.keys`, `.values`, `.pairs` and the like: what the method gives for
	// the map of the keys, of a value as of the type. A value that is a
	// list or a hash answers for its own elements.
	private static func listing(_ runtime: inout Runtime, _ operand: Value, _ method: Symbol) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(operand)
		if let place = runtime.enumerationPosition(of: invocant) {
			let payload = runtime.enumerationPayload(of: place.type, at: place.index)
			if runtime.heap.isIterable(payload) {
				return try runtime.callMethod(method, on: payload)
			}
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let map = runtime.heap.keep(runtime.enumerationMap(of: runtime.heap.typeID(of: invocant)))
		return try runtime.callMethod(method, on: map)
	}

	// `.pick`, `.roll`: a random value of the type, or, with a count, what
	// the method of the same name gives for the list of all of them. A
	// value is a list of itself.
	static func choice(_ runtime: inout Runtime, _ arguments: Arguments, _ method: Symbol) throws(Raise) -> Value {
		guard arguments.count <= 2 else {
			throw Support.tooManyPositionals(&runtime, expected: 2, got: arguments.count)
		}
		let invocant = runtime.heap.decont(arguments[0])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let values: Value
		if Support.isTypeObject(runtime, invocant) {
			let type = runtime.heap.typeID(of: invocant)
			if arguments.count == 1 {
				guard let owner = runtime.enumeration(of: type), let count = runtime.enumerationCount(of: owner), count > 0 else {
					return runtime.nilValue
				}
				return runtime.enumerationValue(of: owner, at: Int(runtime.randomBelow(UInt64(count))))
			}
			values = runtime.heap.keep(valueList(&runtime, type))
		} else {
			values = runtime.heap.keep(runtime.makeList([invocant]))
			if arguments.count == 1 {
				return runtime.makeSeq(of: values)
			}
		}
		return try runtime.callMethod(method, on: values, [arguments[1]])
	}

	// All the values of an enumeration in the order of the declaration, a
	// new `List`; not rooted.
	private static func valueList(_ runtime: inout Runtime, _ type: TypeID) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let count = runtime.enumerationCount(of: type) ?? 0
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
		if let owner = runtime.enumeration(of: type) {
			for index in 0..<count {
				// Kept alive by the enumeration.
				let value = runtime.enumerationValue(of: owner, at: index)
				runtime.listPush(list, value)
			}
		}
		return list
	}

	// `.new`: an enumeration has the values it was declared with and no
	// others. The message is wrapped as the language wraps it.
	static func new(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count > 1 {
			throw Support.tooManyPositionals(&runtime, expected: 1, got: arguments.count)
		}
		let own = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let type = runtime.enumeration(of: own) ?? own
		let text = "Enum '\(runtime.types.name(of: type))' is insufficiently type-like to be instantiated. Did you mean 'class'?"
		// Made now, with the type itself: one declared in a package is not
		// found by the name it calls itself.
		let exception = runtime.makeException(
			.constructorBadType, message: Support.wrapWords(text),
			fields: [(name: "type", value: .object(runtime.types.typeObject(of: type)))])
		throw runtime.raise(exception: exception)
	}

	// `E(VALUE)`, `E.COERCE(VALUE)`: the value of the enumeration that
	// stands for another value, found by the text of what the keys hold; a
	// `Failure` when none does. An object an enumeration was mixed into
	// gives the value it was mixed with. A type object, and no argument at
	// all, make the type that coerces from it: `E(Int)`.
	static func member(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count <= 2 else {
			throw Support.tooManyPositionals(&runtime, expected: 2, got: arguments.count)
		}
		let own = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		guard let type = runtime.enumeration(of: own) else {
			throw runtime.raise(.adHoc, "The type '\(runtime.types.name(of: own))' has no values")
		}
		guard arguments.count == 2 else {
			return coercion(&runtime, to: type, from: .any)
		}
		let given = runtime.heap.decont(arguments[1])
		if runtime.isFailure(given) {
			return given
		}
		if runtime.isJunction(given) {
			// Asked for each value of the junction.
			throw runtime.junctionRefused(given)
		}
		if Support.isTypeObject(runtime, given) {
			return coercion(&runtime, to: type, from: runtime.heap.typeID(of: given))
		}
		// The type object is what an object holds that the enumeration was
		// mixed into as a whole and nothing was assigned to yet.
		if let held = try runtime.mixedEnumerationValue(of: given, in: type), !Support.isTypeObject(runtime, held) {
			return held
		}
		if let found = try runtime.enumerationValue(of: type, holding: given) {
			return found
		}
		return try noValue(&runtime, given, in: type)
	}

	private static func coercion(_ runtime: inout Runtime, to type: TypeID, from source: TypeID) -> Value {
		let coercion = runtime.coercionType(target: type, definedness: .any, source: source)
		return .object(runtime.types.typeObject(of: coercion))
	}

	// The `Failure` for a value no key stands for.
	private static func noValue(_ runtime: inout Runtime, _ given: Value, in type: TypeID) throws(Raise) -> Value {
		let shown = try runtime.stringify(given)
		let exception = runtime.makeException(
			.enumNoValue, message: "No value '\(shown)' found in enum \(runtime.types.name(of: type))",
			fields: [(name: "type", value: .object(runtime.types.typeObject(of: type))), (name: "value", value: given)])
		// Returned and not thrown: a parameter that coerces lets a
		// `Failure` through, and would pass a throw on.
		let raised = runtime.raise(exception: exception)
		return runtime.failure(raised)
	}

	// MARK: The kinds of enumerations

	// `NumericEnumeration` and `StringyEnumeration`: what an enumeration of
	// numbers and one of texts are asked for by. Nothing is derived from
	// them; they are types that answer a match by the values of the
	// enumeration.
	private static func installKinds(into runtime: inout Runtime) {
		for (name, holdsText) in [("NumericEnumeration", false), ("StringyEnumeration", true)] {
			guard runtime.findType(named: name) == nil, let kind = try? runtime.defineType(name: name, parents: [.any]) else {
				continue
			}
			runtime.addMethod("ACCEPTS", to: kind) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try Support.expect(2, arguments, "ACCEPTS", &runtime)
				let topic = runtime.heap.decont(arguments[1])
				if runtime.isJunction(topic) {
					throw runtime.junctionRefused(topic)
				}
				let type = runtime.heap.typeID(of: topic)
				if type == kind {
					return .bool(true)
				}
				guard type != .null, let owner = runtime.enumeration(of: type) else {
					return .bool(false)
				}
				if holdsText {
					return .bool(runtime.types.isSubtype(owner, of: .str))
				}
				for number in [TypeID.int, .num, .rat, .fatRat] where runtime.types.isSubtype(owner, of: number) {
					return .bool(true)
				}
				return .bool(false)
			}
		}
	}

	// MARK: The metaobject

	// The type a method of the metaobject is asked about: `E.^elems` passes
	// the metaobject and then `E`, or a value of it.
	private static func subject(_ runtime: borrowing Runtime, _ arguments: Arguments) -> TypeID {
		guard arguments.count > 1 else {
			return .null
		}
		return runtime.heap.typeID(of: runtime.heap.decont(arguments[1]))
	}

	// `.^enum_values`: the names with what the keys hold, as a `Hash`.
	static func howValues(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = subject(runtime, arguments)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let hash = runtime.heap.keep(runtime.makeHash())
		guard let owner = runtime.enumeration(of: type), let count = runtime.enumerationCount(of: owner) else {
			return hash
		}
		for index in 0..<count {
			let key = runtime.heap.string(of: runtime.enumerationKey(of: owner, at: index))
			let payload = runtime.enumerationPayload(of: owner, at: index)
			runtime.hashBind(hash.ref, key: key, payload)
		}
		return hash
	}

	// `.^enum_value_list`: the values in the order of the declaration.
	static func howValueList(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = subject(runtime, arguments)
		return valueList(&runtime, type)
	}

	// `.^enum_from_value(VALUE)`: the value that stands for another one as
	// `E(VALUE)` finds it, or `Mu`.
	static func howFromValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(3, arguments, "enum_from_value", &runtime)
		let type = subject(runtime, arguments)
		if let found = try runtime.enumerationValue(of: type, holding: arguments[2]) {
			return found
		}
		return .object(runtime.types.typeObject(of: .mu))
	}

	// `.^elems`: how many different names the keys have.
	static func howElems(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = subject(runtime, arguments)
		var names: Set<String> = []
		if let owner = runtime.enumeration(of: type), let count = runtime.enumerationCount(of: owner) {
			for index in 0..<count {
				names.insert(runtime.heap.string(of: runtime.enumerationKey(of: owner, at: index)))
			}
		}
		return .int(Int64(names.count))
	}
}
