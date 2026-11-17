// Methods of the associative types `Map` and `Hash` and of `Pair`: the
// views of the contents (`keys`, `values`, `pairs`, `kv`) and the text forms.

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
	}

	/// Number of pairs `.gist` of a hash shows before it ends with `...`.
	static let gistPairLimit = 100

	// MARK: Views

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
			let key = runtime.heap.hashEntryKey(invocant.ref, entry)
			// An absent key is the gap a removed element left.
			if !key.isAbsent {
				runtime.listPush(result, key)
			}
			entry += 1
		}
		return result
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
		return result
	}

	// `.pairs`: one `Pair` per key, in the order of the hash.
	static func mapPairs(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isHash(invocant) else {
			return runtime.makeEmptyList(type: .list)
		}
		return runtime.hashPairs(invocant.ref)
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
			let key = runtime.heap.hashEntryKey(invocant.ref, entry)
			if !key.isAbsent {
				runtime.listPush(result, key)
				runtime.listPush(result, runtime.heap.hashEntrySlot(invocant.ref, entry))
			}
			entry += 1
		}
		return result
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
		while entry < runtime.heap.hashEntryCount(hash.ref) {
			let key = runtime.heap.hashEntryKey(hash.ref, entry)
			if !key.isAbsent {
				entries.append((runtime.heap.string(of: key), entry))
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
			return TextForms.undefinedStr(&runtime, invocant)
		}
		let result = try sortedTexts(&runtime, invocant, limit: nil) { (runtime: inout Runtime, key: String, slot: Value) throws(Raise) -> String in
			key + "\t" + (try runtime.stringify(slot))
		}
		return runtime.heap.makeStr(result.texts.joined(separator: "\n"))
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
		let body = try gistBody(&runtime, invocant)
		return runtime.heap.makeStr("{" + body + "}")
	}

	// `Map.gist`: unlike a hash, a map shows as the call that makes it.
	static func mapGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isHash(invocant) else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		let body = try gistBody(&runtime, invocant)
		return runtime.heap.makeStr(runtime.typeName(of: invocant) + ".new((" + body + "))")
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
			return TextForms.undefinedStr(&runtime, invocant)
		}
		let key = runtime.heap.pairKey(invocant.ref)
		let value = runtime.heap.pairValue(invocant.ref)
		let keyText = try runtime.stringify(key)
		let valueText = try runtime.stringify(value)
		return runtime.heap.makeStr(keyText + "\t" + valueText)
	}
}
