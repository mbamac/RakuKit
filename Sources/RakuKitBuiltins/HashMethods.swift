// Methods of the associative types `Map` and `Hash` and of `Pair`: the
// views of the contents (`keys`, `values`, `pairs`, `kv`), the text forms,
// and the making of a hash by `hash(…)` and `.new`.

import RakuKitCore

enum HashMethods {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("keys", to: .map, mapKeys)
		runtime.addMethod("values", to: .map, mapValues)
		runtime.addMethod("pairs", to: .map, mapPairs)
		runtime.addMethod("kv", to: .map, mapKV)
		runtime.addMethod("Str", to: .map, mapStr)
		runtime.addMethod("gist", to: .map, mapGist)
		runtime.addMethod("gist", to: .hash, hashGist)
		runtime.addMethod("gist", to: .pair, pairGist)
		runtime.addMethod("Str", to: .pair, pairStr)
		runtime.addMethod("kv", to: .pair, pairKV)
		runtime.addMethod("new", to: .pair, pairNew)
		runtime.addMethod("antipair", to: .pair, pairAntipair)
		runtime.addMethod("Pair", to: .pair, pairPair)
		runtime.addMethod("new", to: .map, mapNew)
		runtime.registerRoutine("hash", hashRoutine)
	}

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installKeyMethods(into runtime: inout Runtime) {
		runtime.addMethod("antipairs", to: .map, mapAntipairs)
		runtime.addMethod("keyof", to: .map, mapKeyof)
		runtime.addMethod("of", to: .map, mapOf)
		runtime.addMethod("keys", to: .pair, pairKeys)
		runtime.addMethod("pairs", to: .pair, pairPairs)
	}

	// Installed after everything else, for the same reason.
	static func installConversions(into runtime: inout Runtime) {
		runtime.addMethod("Map", to: .map, mapMap)
		runtime.addMethod("Hash", to: .map, mapHash)
	}

	// Installed after everything else, for the same reason.
	//
	// The methods `.Numeric` and `.Int` of the core count the keys. They
	// are asked first whether the hash is of a class that says with a
	// method `elems` of its own how many it has; the functions stay in
	// their places, under their numbers and names.
	static func installDerivedForms(into runtime: inout Runtime) {
		for name in ["Numeric", "Int"] {
			let entry = runtime.types.findMethod(runtime.symbols.intern(name), in: .map)
			guard entry.kind == .native else {
				continue
			}
			let original = runtime.natives.function(entry.native)
			runtime.natives.replace(entry.native) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				if let count = try Support.ownCount(&runtime, runtime.heap.decont(arguments[0])) {
					return count
				}
				return try original(&runtime, arguments)
			}
		}
		runtime.addMethod("STORE", to: .array, storeMethod)
		runtime.addMethod("STORE", to: .hash, storeMethod)
	}

	// `.STORE(VALUES)` of an array and of a hash: what an assignment to it
	// does. The answer is the object. `:INITIALIZE`, with which a
	// declaration calls the method, makes no difference to either.
	static func storeMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if arguments.count != 2 {
			throw runtime.raise(
				.adHoc,
				"Too \(arguments.count < 2 ? "few" : "many") positionals passed; expected 2 arguments but got \(arguments.count)")
		}
		guard runtime.heap.isDefined(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "STORE", runtime.typeName(of: invocant), invocant)
		}
		try runtime.assign(arguments[1], to: invocant)
		return invocant
	}

	// `.keys` of a pair: its one key, so that a pair bound where
	// something associative is asked for (`sub f(%h)`) answers like a
	// hash of one element, with a sequence. The type object gives an
	// empty list.
	static func pairKeys(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		guard runtime.heap.isPair(invocant) else {
			return result
		}
		runtime.listPush(result, runtime.heap.pairKey(invocant.ref))
		return runtime.makeSeq(owning: result)
	}

	// `.pairs` of a pair: the pair itself, as the one value of a
	// sequence.
	static func pairPairs(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		guard runtime.heap.isPair(invocant) else {
			return result
		}
		runtime.listPush(result, invocant)
		return runtime.makeSeq(owning: result)
	}

	// `.of`: the type of the values. A hash declared with a type of values
	// (`my Int %h`) answers that type, and so does a type that names one
	// (`Hash[Int,Str]`, `Hash[Mu,Any]`); a hash declared with a type of
	// keys only holds `Any`; a hash of `:{…}` and every other one say
	// `Mu`.
	static func mapOf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if let declared = runtime.hashValueType(invocant) {
			return declared
		}
		if let named = runtime.containerElementType(of: runtime.heap.typeID(of: invocant)) {
			return .object(runtime.types.typeObject(of: named))
		}
		if runtime.heap.isHash(invocant) && runtime.isObjectHash(invocant.ref) && !runtime.hashKeyType(invocant.ref).isAbsent {
			return .object(runtime.types.typeObject(of: .any))
		}
		return .object(runtime.types.typeObject(of: .mu))
	}

	/// Number of pairs `.gist` of a hash shows before it ends with `...`.
	static let gistPairLimit = 100

	// MARK: Views

	// The views of a hash (`.keys`, `.values`, `.pairs`, `.kv`,
	// `.antipairs`) are sequences over a list made at the call, as their
	// `.raku` shows (`("a", 1).Seq`); a type object gives an empty list.

	// `.keys`: the keys in the order of the hash. A type object has none.
	static func mapKeys(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		guard runtime.heap.isHash(invocant) else {
			return result
		}
		var entry = 0
		// The number of entries is read again on every turn, as the hash
		// can change while the list grows.
		while entry < runtime.heap.hashEntryCount(invocant.ref) {
			// A hash that keeps its keys as objects gives them back.
			let key = runtime.hashKeyObject(invocant.ref, entry)
			// An absent key is the gap a removed element left.
			if !key.isAbsent {
				runtime.listPush(result, key)
			}
			entry += 1
		}
		return runtime.makeSeq(owning: result)
	}

	// `.values`: the containers of the values, in the order of the hash, so
	// that assigning to an element of the result changes the hash.
	static func mapValues(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		guard runtime.heap.isHash(invocant) else {
			return result
		}
		var entry = 0
		while entry < runtime.heap.hashEntryCount(invocant.ref) {
			if !runtime.heap.hashEntryKey(invocant.ref, entry).isAbsent {
				runtime.listPush(result, runtime.heap.hashEntrySlot(invocant.ref, entry))
			}
			entry += 1
		}
		return runtime.makeSeq(owning: result)
	}

	// `.pairs`: one `Pair` per key, in the order of the hash.
	static func mapPairs(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isHash(invocant) else {
			return runtime.makeEmptyList(type: .list)
		}
		// `makeSeq(owning:)` holds the list before it allocates.
		return runtime.makeSeq(owning: runtime.hashPairs(invocant.ref))
	}

	// `.kv`: a key and its value after it, key after key.
	static func mapKV(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		guard runtime.heap.isHash(invocant) else {
			return result
		}
		var entry = 0
		while entry < runtime.heap.hashEntryCount(invocant.ref) {
			let key = runtime.hashKeyObject(invocant.ref, entry)
			if !key.isAbsent {
				runtime.listPush(result, key)
				runtime.listPush(result, runtime.heap.hashEntrySlot(invocant.ref, entry))
			}
			entry += 1
		}
		return runtime.makeSeq(owning: result)
	}

	// `.antipairs`: one `Pair` per key with the value as its key and the
	// key as its value, in the order of the hash.
	static func mapAntipairs(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		guard runtime.heap.isHash(invocant) else {
			return result
		}
		var entry = 0
		while entry < runtime.heap.hashEntryCount(invocant.ref) {
			let key = runtime.hashKeyObject(invocant.ref, entry)
			if !key.isAbsent {
				let value = runtime.heap.decont(runtime.heap.hashEntrySlot(invocant.ref, entry))
				let pair = runtime.heap.keep(runtime.makePair(key: value, value: key))
				runtime.listPush(result, pair)
			}
			entry += 1
		}
		return runtime.makeSeq(owning: result)
	}

	// `.keyof`: the type of the keys. A hash that keeps its keys as
	// objects answers the type it was declared with, or `Mu`; every other
	// hash, and the type object, turns whatever it is given into a string,
	// which is the coercion type `Str(Any)`: the one object that
	// expression gives as a value.
	static func mapKeyof(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.heap.isHash(invocant) && runtime.isObjectHash(invocant.ref) {
			let type = runtime.hashKeyType(invocant.ref)
			return type.isAbsent ? .object(runtime.types.typeObject(of: .mu)) : type
		}
		let keys = runtime.coercionType(target: .str, definedness: .any, source: .any)
		return .object(runtime.types.typeObject(of: keys))
	}

	// MARK: Construction

	// `hash(…)`: a new `Hash` of what the arguments give. The positional
	// arguments are flattened as a collecting parameter flattens its own
	// and taken by the rule of assignment to a hash, which is what braces
	// do with what they hold; each argument passed by name is one more
	// pair after them, so that `hash(a => 1)` and `hash('a' => 1)` give
	// the same hash.
	static func hashRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try buildHash(&runtime, arguments, from: 0, named: true)
	}

	// `Map.new(…)` and `Hash.new(…)`: a new object of the invocant's type.
	// The positional arguments are taken as `hash(…)` takes them; only
	// when there are none, the arguments passed by name are the pairs. A
	// `Map` holds its values as they came (`newMap`). Called on a hash, it
	// makes one with the same types of keys and values, and nothing else
	// of the hash.
	//
	// A class derived from one of the two gets a new object of the class
	// with the same pairs, and no value in the attributes of the class: the
	// names passed are keys. Any other type gets the answer the constructor
	// of every other type gives.
	static func mapNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let type = runtime.heap.typeID(of: invocant)
		if type == runtime.findType(named: Runtime.stashTypeName) {
			return try stashNew(&runtime, arguments, type: type)
		}
		guard type == .map || type == .hash else {
			// The type of a hash that keeps its keys as objects makes
			// another such hash. The names are read before anything is
			// called, which would hide them.
			let named = arguments.count == 1 ? namedArguments(runtime, arguments) : []
			if let made = try runtime.makeObjectHash(ofType: type, holding: arguments, from: 1) {
				return try store(&runtime, named, into: made)
			}
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let made = runtime.heap.keep(try runtime.makeInstance(of: type))
			guard runtime.heap.isHash(made) else {
				throw runtime.raise(.notYetImplemented, "The default constructor of \(runtime.types.name(of: type)) not yet implemented. Sorry.")
			}
			if arguments.count > 1 || !named.isEmpty, runtime.types.isSubtype(type, of: .hash),
				runtime.findMethod(runtime.symbols.intern("STORE"), on: made).kind == .code
			{
				try storeThroughMethod(&runtime, made, arguments, named)
				return made
			}
			return try fill(&runtime, made, from: arguments, mutable: runtime.types.isSubtype(type, of: .hash))
		}
		if type == .hash, let typed = runtime.typedContainerObject(of: invocant) {
			// The type of the values is not part of the type the object
			// has itself: the type that names it makes the new hash.
			return try construct(&runtime, typed, arguments)
		}
		if type == .map {
			return try newMap(&runtime, arguments)
		}
		return try buildHash(&runtime, arguments, from: 1, named: arguments.count == 1)
	}

	// Hands what a new hash is made of to the method `STORE` of its class,
	// as an array with `:INITIALIZE`: the positional arguments, or the
	// pairs passed by name. `made` lies in rooted memory.
	static func storeThroughMethod(
		_ runtime: inout Runtime, _ made: Value, _ arguments: Arguments, _ named: [(name: String, value: Value)]
	) throws(Raise) {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let elements = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		for argument in named {
			let key = runtime.heap.keep(runtime.heap.makeStr(argument.name))
			let pair = runtime.heap.keep(runtime.makePair(key: key, value: argument.value))
			runtime.listPush(elements, pair)
		}
		var index = 1
		while index < arguments.count {
			try gather(&runtime, arguments[index], heldByArray: false, into: elements)
			index += 1
		}
		let array = runtime.heap.keep(runtime.makeArray())
		index = 0
		while index < runtime.heap.listCount(elements.ref) {
			try runtime.arrayPush(array, runtime.listValue(elements.ref, index))
			index += 1
		}
		_ = try runtime.callMethod(
			runtime.symbols.intern("STORE"), on: made, [array], named: [(name: "INITIALIZE", value: .bool(true))])
	}

	// Puts into a new, rooted hash of a derived class what `Hash.new`, or
	// `Map.new` for one that cannot be changed, would hold for the same
	// arguments, and gives the hash.
	static func fill(
		_ runtime: inout Runtime, _ made: Value, from arguments: Arguments, mutable: Bool
	) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let built: Value
		if mutable {
			built = try buildHash(&runtime, arguments, from: 1, named: arguments.count == 1)
		} else {
			built = try newMap(&runtime, arguments)
		}
		let source = runtime.heap.keep(built)
		var entry = 0
		while entry < runtime.heap.hashEntryCount(source.ref) {
			let key = runtime.heap.hashEntryKey(source.ref, entry)
			if !key.isAbsent {
				// The slot stays in the hash just built, which is rooted.
				let slot = runtime.heap.hashEntrySlot(source.ref, entry)
				runtime.hashBind(made.ref, key: runtime.heap.string(of: key), slot)
			}
			entry += 1
		}
		return made
	}

	// `Map.new(…)`. A pair or a hash gives its value as it holds it: a
	// value in a container stays that variable, so that the map and the
	// variable see what is assigned to either, and a value without one
	// cannot be assigned to. A key followed by its value is an argument
	// like that of a collecting parameter: a value that came in a container
	// gets one of its own.
	static func newMap(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// Read before anything is called, which would hide them.
		let named = arguments.count == 1 ? namedArguments(runtime, arguments) : []
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let elements = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		for argument in named {
			let key = runtime.heap.keep(runtime.heap.makeStr(argument.name))
			let pair = runtime.heap.keep(runtime.makePair(key: key, value: argument.value))
			runtime.listPush(elements, pair)
		}
		var index = 1
		while index < arguments.count {
			var argument = arguments[index]
			let content = runtime.heap.decont(argument)
			if argument.isContainer && runtime.heap.isSlip(content) {
				// A slip gives its elements in a container too.
				argument = content
			}
			try gather(&runtime, argument, heldByArray: false, into: elements)
			index += 1
		}
		let pairs = runtime.heap.keep(try pairedUp(&runtime, elements))
		let type = Value.object(runtime.types.typeObject(of: .map))
		// The core fills a `Map` with the values as they are.
		return try runtime.callNative(runtime.bindingIntrinsics.containerOfType, [type, pairs])
	}

	// Adds what an argument gives to a list, by the rule of a collecting
	// parameter: a list, a sequence or a range outside of a container gives
	// its elements, each by the same rule, and a hash its pairs. Whatever a
	// container or an array holds is one element, and is added in a
	// container. Both values lie in rooted memory.
	static func gather(_ runtime: inout Runtime, _ argument: Value, heldByArray: Bool, into elements: Value) throws(Raise) {
		if argument.isAbsent {
			runtime.listPush(elements, runtime.nilValue)
			return
		}
		if argument.isContainer {
			runtime.listPush(elements, argument)
			return
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if heldByArray {
			runtime.listPush(elements, runtime.heap.keep(try variable(&runtime, holding: argument)))
			return
		}
		var list = argument
		if runtime.isSeq(argument) || runtime.isRange(argument) {
			try runtime.forceWhole(argument, "initialize", onto: "Hash")
			list = runtime.heap.keep(try runtime.reify(argument))
		} else if runtime.heap.isList(argument) {
			try runtime.forceWhole(argument, "initialize", onto: "Hash")
		} else if runtime.heap.isHash(argument) {
			list = runtime.heap.keep(runtime.hashPairs(argument.ref))
		} else {
			runtime.listPush(elements, argument)
			return
		}
		try runtime.requireNativeStack()
		let holdsItems = runtime.heap.isArray(list)
		var index = 0
		// Counted on every turn: producing a sequence further in runs code,
		// which can change the list.
		while index < runtime.heap.listCount(list.ref) {
			let turn = runtime.heap.openScope()
			defer { runtime.heap.closeScope(turn) }
			let element = runtime.heap.keep(runtime.heap.elementValue(list.ref, Int64(index)))
			try gather(&runtime, element, heldByArray: holdsItems, into: elements)
			index += 1
		}
	}

	// The elements of a list `gather` has filled as pairs: a pair is itself,
	// any other element is a key followed by its value. A last key without
	// a value is left as it is, for whoever fills the map to refuse. The
	// list lies in rooted memory; the result is not rooted.
	static func pairedUp(_ runtime: inout Runtime, _ elements: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let count = runtime.heap.listCount(elements.ref)
		let pairs = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
		var index = 0
		while index < count {
			let slot = runtime.heap.listSlot(elements.ref, Int64(index))
			let element = runtime.heap.decont(slot)
			if runtime.heap.isPair(element) {
				runtime.listPush(pairs, element)
				index += 1
				continue
			}
			guard index + 1 < count else {
				runtime.listPush(pairs, slot)
				break
			}
			let turn = runtime.heap.openScope()
			defer { runtime.heap.closeScope(turn) }
			var value = runtime.heap.listSlot(elements.ref, Int64(index + 1))
			if value.isContainer {
				value = runtime.heap.keep(try variable(&runtime, holding: runtime.heap.decont(value)))
			}
			let pair = runtime.heap.keep(runtime.makePair(key: element, value: value))
			runtime.listPush(pairs, pair)
			index += 2
		}
		return pairs
	}

	// A new container with a value that lies in rooted memory; not rooted.
	static func variable(_ runtime: inout Runtime, holding value: Value) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let container = runtime.heap.keep(runtime.makeScalar(descriptor: runtime.core.defaultDescriptor))
		try runtime.assign(value, to: container)
		return container
	}

	// `new` of a type object, with the arguments `new` was called with on
	// one of its instances.
	static func construct(_ runtime: inout Runtime, _ type: Value, _ arguments: Arguments) throws(Raise) -> Value {
		var positional: [Value] = []
		var index = 1
		while index < arguments.count {
			positional.append(arguments[index])
			index += 1
		}
		let named = namedArguments(runtime, arguments)
		return try runtime.callMethod(runtime.symbols.intern("new"), on: type, positional, named: named)
	}

	// The arguments passed by name, in their order. The values stay alive
	// in the registers of the call.
	static func namedArguments(_ runtime: borrowing Runtime, _ arguments: Arguments) -> [(name: String, value: Value)] {
		var named: [(name: String, value: Value)] = []
		var index = 0
		while index < runtime.namedArgumentCount(of: arguments) {
			let value = runtime.namedArgumentValue(at: index, of: arguments)
			named.append((name: runtime.namedArgumentName(at: index, of: arguments), value: value))
			index += 1
		}
		return named
	}

	// Stores arguments passed by name into a new hash, each name as a key,
	// and gives the hash. The hash does not have to be rooted, and neither
	// is the result.
	static func store(
		_ runtime: inout Runtime, _ named: [(name: String, value: Value)], into made: Value
	) throws(Raise) -> Value {
		if named.isEmpty {
			return made
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let hash = runtime.heap.keep(made)
		for argument in named {
			let key = runtime.heap.keep(runtime.heap.makeStr(argument.name))
			let text = try runtime.hashKey(key, in: hash)
			try runtime.hashStore(hash.ref, key: text, argument.value)
		}
		return hash
	}

	// `.Map`: a `Map` is its own answer. A hash gives a new map with the
	// values it has now, without their containers, so that neither sees
	// what is assigned to the other; a key kept as an object is the text it
	// has as a key of a map, and of two keys with the same text the later
	// one stays. The type object of any hash gives the type `Map`.
	static func mapMap(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.types.isSubtype(runtime.heap.typeID(of: invocant), of: .hash) else {
			return invocant
		}
		guard runtime.heap.isHash(invocant) else {
			return .object(runtime.types.typeObject(of: .map))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(invocant)
		let map = runtime.heap.keep(runtime.makeHash(type: .map))
		let keepsObjects = runtime.isObjectHash(invocant.ref)
		var entry = 0
		// The text of a key can be the answer of a method that changes the
		// hash: the entries are counted again on every turn, and what a
		// turn needs is held.
		while entry < runtime.heap.hashEntryCount(invocant.ref) {
			let turn = runtime.heap.openScope()
			defer { runtime.heap.closeScope(turn) }
			let key = runtime.heap.keep(runtime.hashKeyObject(invocant.ref, entry))
			if !key.isAbsent {
				let value = runtime.heap.keep(runtime.heap.decont(runtime.heap.hashEntrySlot(invocant.ref, entry)))
				let text = keepsObjects ? try runtime.hashKey(key) : runtime.heap.string(of: key)
				runtime.hashBind(map.ref, key: text, value)
			}
			entry += 1
		}
		return map
	}

	// `.Hash`: a hash is its own answer, whatever types it was declared
	// with. A `Map` gives a new hash with containers of its own. The type
	// object `Map` gives the type `Hash`.
	static func mapHash(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.types.isSubtype(runtime.heap.typeID(of: invocant), of: .hash) {
			return invocant
		}
		guard runtime.heap.isHash(invocant) else {
			return .object(runtime.types.typeObject(of: .hash))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(invocant)
		let hash = runtime.heap.keep(runtime.makeHash())
		var entry = 0
		while entry < runtime.heap.hashEntryCount(invocant.ref) {
			let key = runtime.heap.hashEntryKey(invocant.ref, entry)
			if !key.isAbsent {
				// The map holds the value while it is stored.
				try runtime.hashStore(hash.ref, key: runtime.heap.string(of: key), runtime.heap.hashEntrySlot(invocant.ref, entry))
			}
			entry += 1
		}
		return hash
	}

	// `Stash.new(…)`: a hash of the type `Stash` that belongs to no
	// package, with the pairs `Hash.new` would have.
	static func stashNew(_ runtime: inout Runtime, _ arguments: Arguments, type: TypeID) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let hash = runtime.heap.keep(try buildHash(&runtime, arguments, from: 1, named: arguments.count == 1))
		let stash = runtime.heap.keep(runtime.makeHash(type: type))
		var entry = 0
		while entry < runtime.heap.hashEntryCount(hash.ref) {
			let key = runtime.heap.hashEntryKey(hash.ref, entry)
			if !key.isAbsent {
				let value = runtime.heap.keep(runtime.heap.decont(runtime.heap.hashEntrySlot(hash.ref, entry)))
				try runtime.hashStore(stash.ref, key: runtime.heap.string(of: key), value)
			}
			entry += 1
		}
		return stash
	}

	// A new `Hash` of the positional arguments from `first` on and, when
	// `named` says so, a pair for each argument passed by name after them.
	// The result is not rooted.
	static func buildHash(_ runtime: inout Runtime, _ arguments: Arguments, from first: Int, named: Bool) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var values: [Value] = []
		var index = first
		while index < arguments.count {
			// As passed: an argument in a container is one item.
			values.append(arguments[index])
			index += 1
		}
		if named {
			let count = runtime.namedArgumentCount(of: arguments)
			var entry = 0
			while entry < count {
				let key = runtime.heap.keep(runtime.heap.makeStr(runtime.namedArgumentName(at: entry, of: arguments)))
				let value = runtime.namedArgumentValue(at: entry, of: arguments)
				values.append(runtime.heap.keep(runtime.makePair(key: key, value: value)))
				entry += 1
			}
		}
		return try runtime.callNative(runtime.intrinsics.hashLiteral, values)
	}

	// MARK: Text forms

	/// The order the texts of a hash show its pairs in. The keys of a hash
	/// of strings are ordered as strings either way.
	enum KeyOrder {
		/// By the text of each key, code point by code point: `10` is
		/// before `9`.
		case text
		/// As `cmp` orders the keys: `9` is before `10`.
		case value
	}

	// The keys of a hash and the containers of their values, one after the
	// other, sorted by key: the texts of a hash show its pairs sorted,
	// whatever the order of the entries. They are held by a list, so that
	// they stay alive while the texts are made, whatever the code that
	// makes them does to the hash. `hash` lies in rooted memory; the list is
	// not rooted.
	static func sortedEntries(_ runtime: inout Runtime, _ hash: Value, by order: KeyOrder) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let count = runtime.heap.hashCount(hash.ref)
		let entries = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: 2 * count))
		var entry = 0
		while entry < runtime.heap.hashEntryCount(hash.ref) {
			let key = runtime.hashKeyObject(hash.ref, entry)
			if !key.isAbsent {
				runtime.listPush(entries, key)
				runtime.listPush(entries, runtime.heap.hashEntrySlot(hash.ref, entry))
			}
			entry += 1
		}
		var positions: [Int]
		if order == .value && runtime.isObjectHash(hash.ref) {
			positions = try positionsByValue(&runtime, entries, count: count)
		} else {
			var texts: [String] = []
			texts.reserveCapacity(count)
			var position = 0
			while position < count {
				texts.append(try sortText(&runtime, runtime.heap.listSlot(entries.ref, Int64(2 * position))))
				position += 1
			}
			positions = Array(0..<count)
			// Keys kept as objects can have the same text: those stay in
			// the order of the hash.
			positions.sort { left, right in
				let order = ListOrdering.compareText(texts[left], texts[right])
				return order == 0 ? left < right : order < 0
			}
		}
		let sorted = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: 2 * count))
		for position in positions {
			runtime.listPush(sorted, runtime.heap.listSlot(entries.ref, Int64(2 * position)))
			runtime.listPush(sorted, runtime.heap.listSlot(entries.ref, Int64(2 * position + 1)))
		}
		return sorted
	}

	// The positions of the keys in a list of keys and values, in the order
	// `cmp` gives the keys. The list lies in rooted memory.
	static func positionsByValue(_ runtime: inout Runtime, _ entries: Value, count: Int) throws(Raise) -> [Int] {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let subjects = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: count))
		var positions: [Value] = []
		positions.reserveCapacity(count)
		while positions.count < count {
			let key = runtime.heap.listSlot(entries.ref, Int64(2 * positions.count))
			if hasNoOrder(runtime, key) {
				let text = try sortText(&runtime, key)
				runtime.listPush(subjects, runtime.heap.makeStr(text))
			} else {
				runtime.listPush(subjects, key)
			}
			positions.append(.int(Int64(positions.count)))
		}
		let sorted = try ListOrdering.mergeSort(&runtime, positions) { (runtime: inout Runtime, a: Value, b: Value) throws(Raise) -> Int in
			try ListOrdering.compare(&runtime, runtime.listValue(subjects.ref, Int(a.intValue)), runtime.listValue(subjects.ref, Int(b.intValue)))
		}
		return sorted.map { Int($0.intValue) }
	}

	// Whether `cmp` cannot tell the place of a key: a type object, which it
	// would warn about or refuse, and a junction, which it would compare
	// through each of its values. Such a key is ordered by its gist.
	static func hasNoOrder(_ runtime: borrowing Runtime, _ key: Value) -> Bool {
		Support.isTypeObject(runtime, key) || runtime.heap.isJunction(key)
	}

	// The text a key is ordered by. The key lies in rooted memory.
	static func sortText(_ runtime: inout Runtime, _ key: Value) throws(Raise) -> String {
		if hasNoOrder(runtime, key) {
			return try TextForms.gist(&runtime, key)
		}
		return try runtime.stringify(key)
	}

	// The text of every pair of a hash, sorted by key, built by `form`
	// from the key and the container of the value, which both lie in
	// rooted memory. The key of a hash of strings is a `Str`. At most
	// `limit` pairs are made; the second result tells whether there were
	// more.
	static func sortedTexts(
		_ runtime: inout Runtime,
		_ hash: Value,
		by order: KeyOrder = .text,
		limit: Int?,
		_ form: (inout Runtime, Value, Value) throws(Raise) -> String
	) throws(Raise) -> (texts: [String], truncated: Bool) {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let sorted = runtime.heap.keep(try sortedEntries(&runtime, hash, by: order))
		let count = runtime.heap.listCount(sorted.ref) / 2
		var texts: [String] = []
		var index = 0
		while index < count {
			if let limit, index == limit {
				return (texts, true)
			}
			let key = runtime.heap.listSlot(sorted.ref, Int64(2 * index))
			let slot = runtime.heap.listSlot(sorted.ref, Int64(2 * index + 1))
			texts.append(try form(&runtime, key, slot))
			index += 1
		}
		return (texts, false)
	}

	// `.Str` of a `Map` or `Hash`: the `.Str` of the pairs, sorted by key,
	// one per line; a key and its value are separated by a tab. A junction
	// that is a key has no text of its own and shows as its gist.
	static func mapStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isHash(invocant) else {
			return try TextForms.undefinedStr(&runtime, invocant)
		}
		let text = try SelfReferenceForms.write(&runtime, invocant, .str) { (runtime: inout Runtime) throws(Raise) -> String in
			let result = try sortedTexts(&runtime, invocant, by: .value, limit: nil) { (runtime: inout Runtime, key: Value, slot: Value) throws(Raise) -> String in
				let keyText = try runtime.heap.isJunction(key) ? TextForms.gist(&runtime, key) : runtime.stringify(key)
				let valueText = try runtime.stringify(slot)
				return keyText + "\t" + valueText
			}
			return result.texts.joined(separator: "\n")
		}
		return runtime.heap.makeStr(text)
	}

	// The pairs of a hash as `.gist` shows them: sorted by the text of the
	// key, at most `gistPairLimit`, separated by a comma and a space, and
	// `...` for what was left out.
	static func gistBody(_ runtime: inout Runtime, _ hash: Value) throws(Raise) -> String {
		let result = try sortedTexts(&runtime, hash, limit: gistPairLimit) { (runtime: inout Runtime, key: Value, slot: Value) throws(Raise) -> String in
			let keyText = try keyGist(&runtime, key)
			let valueText = try TextForms.gist(&runtime, slot)
			return keyText + " => " + valueText
		}
		var body = result.texts.joined(separator: ", ")
		if result.truncated {
			body += ", ..."
		}
		return body
	}

	// `Hash.gist`: the pairs between braces.
	static func hashGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isHash(invocant) else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		let text = try SelfReferenceForms.write(&runtime, invocant, .gist) { (runtime: inout Runtime) throws(Raise) -> String in
			"{" + (try gistBody(&runtime, invocant)) + "}"
		}
		return runtime.heap.makeStr(text)
	}

	// `Map.gist`: unlike a hash, a map shows as the call that makes it.
	static func mapGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isHash(invocant) else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		let text = try SelfReferenceForms.write(&runtime, invocant, .gist) { (runtime: inout Runtime) throws(Raise) -> String in
			runtime.typeName(of: invocant) + ".new((" + (try gistBody(&runtime, invocant)) + "))"
		}
		return runtime.heap.makeStr(text)
	}

	// `Pair.kv`: the key and the value, as a sequence of two. The value is
	// kept as the pair holds it, so a container stays one. The type object
	// gives an empty list.
	static func pairKV(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		guard runtime.heap.isPair(invocant) else {
			return result
		}
		runtime.listPush(result, runtime.heap.pairKey(invocant.ref))
		runtime.listPush(result, runtime.heap.pairValue(invocant.ref))
		return runtime.makeSeq(owning: result)
	}

	// `Pair.new(KEY, VALUE)` and `Pair.new(:key(…), :value(…))`; what is
	// not given is `Any`.
	static func pairNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let any = Value.object(runtime.core.anyObject)
		var key = arguments.count > 1 ? arguments[1] : runtime.namedArgument("key", of: arguments)
		var value = arguments.count > 2 ? arguments[2] : runtime.namedArgument("value", of: arguments)
		if key.isAbsent {
			key = any
		}
		if value.isAbsent {
			value = any
		}
		return try Support.asInstance(&runtime, runtime.makePair(key: runtime.heap.decont(key), value: value), of: arguments[0])
	}

	// `Pair.Pair`: the pair itself.
	static func pairPair(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.decont(arguments[0])
	}

	// `Pair.antipair`: the pair with key and value swapped, of the type of
	// the invocant.
	static func pairAntipair(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isPair(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "antipair", "Pair", invocant)
		}
		let key = runtime.heap.decont(runtime.heap.pairKey(invocant.ref))
		let value = runtime.heap.decont(runtime.heap.pairValue(invocant.ref))
		return try Support.asInstance(&runtime, runtime.makePair(key: value, value: key), of: invocant)
	}

	// `Pair.gist`: the gist of the key, an arrow and the gist of the value.
	// A key that is a pair itself is put in parentheses, or the arrow
	// would read as belonging to the inner pair.
	static func pairGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isPair(invocant) else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		let key = runtime.heap.pairKey(invocant.ref)
		let keyText = try keyGist(&runtime, key)
		let value = runtime.heap.pairValue(invocant.ref)
		let valueText = try TextForms.gist(&runtime, value)
		return runtime.heap.makeStr(keyText + " => " + valueText)
	}

	// The gist of a key in front of its arrow. The key lies in rooted
	// memory.
	static func keyGist(_ runtime: inout Runtime, _ key: Value) throws(Raise) -> String {
		let text = try TextForms.gist(&runtime, key)
		return runtime.heap.isPair(key) ? "(" + text + ")" : text
	}

	// `Pair.Str`: the key, a tab and the value, each as a string.
	static func pairStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isPair(invocant) else {
			return try TextForms.undefinedStr(&runtime, invocant)
		}
		let key = runtime.heap.pairKey(invocant.ref)
		let value = runtime.heap.pairValue(invocant.ref)
		let keyText = try runtime.stringify(key)
		let valueText = try runtime.stringify(value)
		return runtime.heap.makeStr(keyText + "\t" + valueText)
	}
}
