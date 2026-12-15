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

	// `.keys` of a pair: its one key, so that a pair bound where
	// something associative is asked for (`sub f(%h)`) answers like a
	// hash of one element. Nothing for the type object.
	static func pairKeys(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		guard runtime.heap.isPair(invocant) else {
			return result
		}
		runtime.listPush(result, runtime.heap.pairKey(invocant.ref))
		return result
	}

	// `.pairs` of a pair: the pair itself, as the one element.
	static func pairPairs(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		guard runtime.heap.isPair(invocant) else {
			return result
		}
		runtime.listPush(result, invocant)
		return result
	}

	// `.of`: the type of the values. A hash declared with a type of keys
	// holds `Any`; a hash of `:{…}` and every other hash say `Mu`, unless
	// the hash was declared with a type of values (`my Int %h`), which is
	// the answer then.
	static func mapOf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if let declared = runtime.hashValueType(invocant) {
			return declared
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
		return runtime.makeSeq(of: result)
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
		return runtime.makeSeq(of: result)
	}

	// `.pairs`: one `Pair` per key, in the order of the hash.
	static func mapPairs(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isHash(invocant) else {
			return runtime.makeEmptyList(type: .list)
		}
		// `makeSeq(of:)` holds the list before it allocates.
		return runtime.makeSeq(of: runtime.hashPairs(invocant.ref))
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
		return runtime.makeSeq(of: result)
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
		return runtime.makeSeq(of: result)
	}

	// `.keyof`: the type of the keys; `Str` but for a hash that keeps its
	// keys as objects, whose keys are of the type it was declared with, or
	// of any type.
	static func mapKeyof(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.heap.isHash(invocant) && runtime.isObjectHash(invocant.ref) {
			let type = runtime.hashKeyType(invocant.ref)
			return type.isAbsent ? .object(runtime.types.typeObject(of: .mu)) : type
		}
		return .object(runtime.types.typeObject(of: .str))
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
	// `Map` holds its values without containers.
	//
	// A type derived from one of the two cannot be made this way yet; it
	// gets the answer the constructor of every other type gives.
	static func mapNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		if type == runtime.findType(named: Runtime.stashTypeName) {
			return try stashNew(&runtime, arguments, type: type)
		}
		guard type == .map || type == .hash else {
			// The type of a hash that keeps its keys as objects makes
			// another such hash.
			if let made = try runtime.makeObjectHash(ofType: type, holding: arguments, from: 1) {
				return made
			}
			_ = try runtime.makeInstance(of: type)
			throw runtime.raise(.notYetImplemented, "The default constructor of \(runtime.types.name(of: type)) not yet implemented. Sorry.")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let hash = runtime.heap.keep(try buildHash(&runtime, arguments, from: 1, named: arguments.count == 1))
		guard type == .map else {
			return hash
		}
		let map = runtime.heap.keep(runtime.makeHash(type: .map))
		var entry = 0
		while entry < runtime.heap.hashEntryCount(hash.ref) {
			let key = runtime.heap.hashEntryKey(hash.ref, entry)
			if !key.isAbsent {
				let slot = runtime.heap.hashEntrySlot(hash.ref, entry)
				runtime.hashBind(map.ref, key: runtime.heap.string(of: key), runtime.heap.decont(slot))
			}
			entry += 1
		}
		return map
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

	// The keys of a hash as Swift text in the order of their code points,
	// and the containers of their values in the same order, held by a list
	// so that they stay alive while the texts of the values are made. The
	// texts of a hash show its pairs sorted, whatever the order of the
	// entries.
	//
	// The list is not rooted; the caller roots it before anything else
	// allocates.
	static func sortedEntries(_ runtime: inout Runtime, _ hash: Value) -> (keys: [String], slots: Value) {
		var entries: [(key: String, entry: Int)] = []
		var entry = 0
		let keepsObjects = runtime.isObjectHash(hash.ref)
		while entry < runtime.heap.hashEntryCount(hash.ref) {
			let key = runtime.heap.hashEntryKey(hash.ref, entry)
			if !key.isAbsent {
				var text = runtime.heap.string(of: key)
				if keepsObjects {
					// The entry is stored under the identity of its key;
					// what shows is the key.
					let object = runtime.hashKeyObject(hash.ref, entry)
					if runtime.heap.isStr(object) {
						text = runtime.heap.string(of: object)
					} else if object.isInt {
						text = String(object.intValue)
					} else if object.isBool {
						text = object.boolValue ? "True" : "False"
					}
				}
				entries.append((text, entry))
			}
			entry += 1
		}
		// Keys of a hash differ, so the order is total and needs no
		// stability.
		entries.sort { ListOrdering.compareText($0.key, $1.key) < 0 }
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let slots = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: entries.count))
		for sorted in entries {
			runtime.listPush(slots, runtime.heap.hashEntrySlot(hash.ref, sorted.entry))
		}
		return (entries.map { $0.key }, slots)
	}

	// The text of every pair of a hash, sorted by key, built by `form`
	// from the key and the container of the value. At most `limit` pairs
	// are made; the second result tells whether there were more.
	static func sortedTexts(
		_ runtime: inout Runtime,
		_ hash: Value,
		limit: Int?,
		_ form: (inout Runtime, String, Value) throws(Raise) -> String
	) throws(Raise) -> (texts: [String], truncated: Bool) {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let sorted = sortedEntries(&runtime, hash)
		let slots = runtime.heap.keep(sorted.slots)
		var texts: [String] = []
		var index = 0
		while index < sorted.keys.count {
			if let limit, index == limit {
				return (texts, true)
			}
			let slot = runtime.heap.listSlot(slots.ref, Int64(index))
			texts.append(try form(&runtime, sorted.keys[index], slot))
			index += 1
		}
		return (texts, false)
	}

	// `.Str` of a `Map` or `Hash`: the `.Str` of the pairs, sorted by key,
	// one per line; a key and its value are separated by a tab.
	static func mapStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isHash(invocant) else {
			return try TextForms.undefinedStr(&runtime, invocant)
		}
		let text = try SelfReferenceForms.write(&runtime, invocant, .str) { (runtime: inout Runtime) throws(Raise) -> String in
			let result = try sortedTexts(&runtime, invocant, limit: nil) { (runtime: inout Runtime, key: String, slot: Value) throws(Raise) -> String in
				key + "\t" + (try runtime.stringify(slot))
			}
			return result.texts.joined(separator: "\n")
		}
		return runtime.heap.makeStr(text)
	}

	// The pairs of a hash as `.gist` shows them: sorted by key, at most
	// `gistPairLimit`, separated by a comma and a space, and `...` for what
	// was left out.
	static func gistBody(_ runtime: inout Runtime, _ hash: Value) throws(Raise) -> String {
		let result = try sortedTexts(&runtime, hash, limit: gistPairLimit) { (runtime: inout Runtime, key: String, slot: Value) throws(Raise) -> String in
			key + " => " + (try TextForms.gist(&runtime, slot))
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

	// `Pair.kv`: the key and the value, as a list of two. The value is
	// kept as the pair holds it, so a container stays one.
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
		return result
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
		return runtime.makePair(key: runtime.heap.decont(key), value: value)
	}

	// `Pair.Pair`: the pair itself.
	static func pairPair(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.decont(arguments[0])
	}

	// `Pair.antipair`: the pair with key and value swapped.
	static func pairAntipair(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isPair(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "antipair", "Pair", invocant)
		}
		let key = runtime.heap.decont(runtime.heap.pairKey(invocant.ref))
		let value = runtime.heap.decont(runtime.heap.pairValue(invocant.ref))
		return runtime.makePair(key: value, value: key)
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
		let keyText = try TextForms.gist(&runtime, key)
		let wrapped = runtime.heap.isPair(key) ? "(" + keyText + ")" : keyText
		let value = runtime.heap.pairValue(invocant.ref)
		let valueText = try TextForms.gist(&runtime, value)
		return runtime.heap.makeStr(wrapped + " => " + valueText)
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
